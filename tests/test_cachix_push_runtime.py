from __future__ import annotations

from typing import Sequence
from unittest import TestCase

from scripts_py.ci import cachix_push_runtime


def _p(name: str) -> str:
    return f"/nix/store/{'a' * 32}-{name}"


class FakeRunner:
    """Answers nix-store queries from a fixed reference graph."""

    def __init__(self, closure: list[str], referrers: dict[str, list[str]]) -> None:
        self.closure = closure
        self.referrers = referrers
        self.pushed: tuple[list[str], str] | None = None

    def capture(self, argv: Sequence[str]) -> str:
        if "--requisites" in argv:
            return "\n".join(self.closure) + "\n"
        if "--referrers-closure" in argv:
            seeds = [a for a in argv if a.startswith("/nix/store/")]
            out: set[str] = set(seeds)
            for s in seeds:
                out.update(self.referrers.get(s, []))
            return "\n".join(sorted(out)) + "\n"
        raise AssertionError(f"unexpected command: {argv}")

    def run_with_stdin(self, argv: Sequence[str], stdin: str) -> None:
        self.pushed = (list(argv), stdin)


class TestIsExcluded(TestCase):
    def test_matches_versioned_app_and_its_versioned_subpaths(self) -> None:
        self.assertTrue(cachix_push_runtime.is_excluded(_p("vscode-1.144.0")))
        self.assertTrue(cachix_push_runtime.is_excluded(_p("cursor-3.25.9-extracted")))
        self.assertTrue(cachix_push_runtime.is_excluded(_p("1password-cli-2.41.1")))

    def test_does_not_match_prefix_sharing_packages(self) -> None:
        # vscode itself is excluded, but not every vscode-extension-*.
        self.assertFalse(cachix_push_runtime.is_excluded(_p("vscode-extension-foo-bar-1.0")))
        self.assertFalse(cachix_push_runtime.is_excluded(_p("slackware-tools-1.0")))
        self.assertFalse(cachix_push_runtime.is_excluded(_p("affinity-prefix-final")))


class TestPlanPush(TestCase):
    def test_excludes_apps_and_their_referrers_within_closure(self) -> None:
        app, lib, profile, top = (
            _p("vscode-1.144.0"),
            _p("glibc-2.44"),
            _p("home-manager-path"),
            _p("nixos-system-base"),
        )
        outside = _p("some-other-profile")
        runner = FakeRunner(
            closure=[app, lib, profile, top],
            referrers={app: [profile, top, outside]},
        )

        plan = cachix_push_runtime.plan_push(runner=runner, roots=[top])

        self.assertEqual(plan.push, [lib])
        self.assertEqual(plan.excluded, sorted([app, profile, top]))

    def test_pushes_whole_closure_when_nothing_is_excluded(self) -> None:
        paths = [_p("glibc-2.44"), _p("nixos-system-base")]
        runner = FakeRunner(closure=paths, referrers={})

        plan = cachix_push_runtime.plan_push(runner=runner, roots=[paths[1]])

        self.assertEqual(plan.push, sorted(paths))
        self.assertEqual(plan.excluded, [])


class TestMain(TestCase):
    def test_pushes_plan_via_stdin(self) -> None:
        lib, top = _p("glibc-2.44"), _p("nixos-system-base")
        runner = FakeRunner(closure=[lib, top], referrers={})

        rc = cachix_push_runtime.main(["--cache", "c", top], runner=runner)

        self.assertEqual(rc, 0)
        assert runner.pushed is not None
        self.assertEqual(runner.pushed[0], ["cachix", "push", "c"])
        self.assertEqual(runner.pushed[1].split(), sorted([lib, top]))

    def test_dry_run_pushes_nothing(self) -> None:
        top = _p("nixos-system-base")
        runner = FakeRunner(closure=[top], referrers={})

        cachix_push_runtime.main(["--cache", "c", "--dry-run", top], runner=runner)

        self.assertIsNone(runner.pushed)
