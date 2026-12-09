"""Push a system's runtime closure to Cachix, minus large repackaged apps.

The cache has a 5 GiB quota.  cachix-action's own push uploads every path a
job builds (build-only intermediates included) and always pushes whole
closures, so its `pushFilter` cannot keep out a package that a pushed profile
references.  Instead this pushes the runtime closure of the given roots,
leaving out the excluded packages *and every path that references them*:
then no pushed path's closure contains an excluded package, by construction.

The referrers left out are profiles, the toplevel, activation scripts and the
like: cheap symlink-farm builds that a local rebuild redoes in seconds.  The
excluded apps themselves are vendor binaries repackaged for Nix, so a local
build mostly re-downloads the vendor archive.
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from dataclasses import dataclass
from typing import Protocol, Sequence

from scripts_py.lib.utils import log_info

# Package names (without version) kept out of the cache.  Together they were
# ~2.7 GiB of the cache's 5 GiB quota.
EXCLUDED_PACKAGES: tuple[str, ...] = (
    "1password",
    "1password-cli",
    "claude-code",
    "claude-desktop",
    "cursor",
    "google-chrome",
    "grok-bot",
    "notion-app-enhanced",
    "outlook-for-linux",
    "posthog-desktop",
    "slack",
    "vscode",
    "vscode-extension-anthropic-claude-code",
    "vscode-extension-github-copilot",
    "vscode-extension-MS-python-vscode-pylance",
)

# Store path basename: 32-char hash, '-', name, '-', version starting with a digit.
_EXCLUDED_RE = re.compile(
    r"^[0-9a-z]{32}-(?:" + "|".join(re.escape(p) for p in EXCLUDED_PACKAGES) + r")-[0-9]"
)


class Runner(Protocol):
    def capture(self, argv: Sequence[str]) -> str:
        raise NotImplementedError

    def run_with_stdin(self, argv: Sequence[str], stdin: str) -> None:
        raise NotImplementedError


class SubprocessRunner:
    def capture(self, argv: Sequence[str]) -> str:
        return subprocess.run(list(argv), check=True, text=True, capture_output=True).stdout

    def run_with_stdin(self, argv: Sequence[str], stdin: str) -> None:
        subprocess.run(list(argv), check=True, text=True, input=stdin)


@dataclass(frozen=True)
class PushPlan:
    push: list[str]
    excluded: list[str]


def is_excluded(store_path: str) -> bool:
    return _EXCLUDED_RE.match(os.path.basename(store_path)) is not None


def plan_push(*, runner: Runner, roots: Sequence[str]) -> PushPlan:
    closure = set(runner.capture(["nix-store", "--query", "--requisites", *roots]).split())
    seeds = sorted(p for p in closure if is_excluded(p))
    excluded: set[str] = set()
    if seeds:
        referrers = runner.capture(["nix-store", "--query", "--referrers-closure", *seeds])
        # The local store may hold referrers outside this closure; ignore them.
        excluded = set(referrers.split()) & closure
    return PushPlan(push=sorted(closure - excluded), excluded=sorted(excluded))


def parse_args(argv: Sequence[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="cachix-push-runtime",
        description="Push the runtime closure of ROOTS to Cachix, minus excluded apps.",
    )
    parser.add_argument("--cache", required=True, help="Cachix cache name")
    parser.add_argument("--dry-run", action="store_true", help="Print the plan, push nothing")
    parser.add_argument("roots", nargs="+", help="Store paths or out-links to push")
    return parser.parse_args(list(argv))


def main(argv: Sequence[str] | None = None, *, runner: Runner | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    runner = runner or SubprocessRunner()

    plan = plan_push(runner=runner, roots=[os.path.realpath(r) for r in args.roots])
    log_info(
        f"pushing {len(plan.push)} paths; leaving out {len(plan.excluded)} "
        "excluded packages and their referrers",
        out=sys.stdout,
    )
    for path in plan.excluded:
        print(f"  skip {path}")

    if not args.dry_run:
        # cachix reads paths from stdin when none are given as arguments.
        runner.run_with_stdin(["cachix", "push", args.cache], "\n".join(plan.push) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
