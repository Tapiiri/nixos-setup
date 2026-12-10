# Keep a preferred EFI boot entry at the front of the firmware BootOrder.
#
# On the fw16 the root filesystem lives on a USB4/Thunderbolt NVMe enclosure,
# while the internal disk carries Windows. The firmware ships BootOrder with
# Windows Boot Manager first and the enclosure last, so every boot needs a
# manual override in the boot menu — easy to fat-finger straight into Windows.
#
# Putting the enclosure first gives the behaviour we actually want for free:
# UEFI skips boot entries whose device is absent, so the enclosure boots when
# it is plugged in and Windows boots when it is not. No fallback logic needed.
#
# This runs on every boot rather than once at install time because Windows
# Update and the firmware's own boot-entry housekeeping both rewrite BootOrder
# behind our back. Entries are matched by label, not by Boot#### number, since
# firmware-generated "EFI Hard Drive (...)" entries get renumbered whenever the
# device is re-enumerated.
{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) concatStringsSep escapeShellArg mkEnableOption mkIf mkOption types;
  cfg = config.my.efiBootOrder;
in {
  options.my.efiBootOrder = {
    enable = mkEnableOption "asserting a preferred EFI boot entry at boot";

    preferMatching = mkOption {
      type = types.listOf types.str;
      default = [];
      example = ["Linux Boot Manager" "Corsair MP600 ELITE"];
      description = ''
        Boot entry labels to promote to the front of BootOrder, as POSIX
        extended regular expressions matched against `efibootmgr` output.

        Patterns are tried in order and the first one that matches an existing
        entry wins, so list the most specific preference first. If nothing
        matches, BootOrder is left untouched.
      '';
    };

    productName = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "Laptop 16 (AMD Ryzen 7040 Series)";
      description = ''
        Only touch BootOrder when booted on a machine whose DMI product name
        (/sys/class/dmi/id/product_name) is exactly this string.

        Needed when the same disk boots several machines: each has its own
        NVRAM, and labels like "Linux Boot Manager" match unrelated entries on
        the other machine. `null` applies everywhere.
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.preferMatching != [];
        message = "my.efiBootOrder.enable requires at least one pattern in my.efiBootOrder.preferMatching.";
      }
    ];

    systemd.services.efi-boot-order = {
      description = "Assert preferred EFI boot entry order";
      wantedBy = ["multi-user.target"];

      # efivarfs is mounted by systemd well before multi-user.target, but guard
      # anyway so a legacy-boot or container build degrades to a no-op.
      unitConfig.ConditionPathExists = "/sys/firmware/efi/efivars";

      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };

      script = let
        patterns = concatStringsSep " " (map escapeShellArg cfg.preferMatching);
      in ''
        set -euo pipefail

        # $EFIBOOTMGR lets the script be exercised against a stub that records
        # calls instead of writing NVRAM. systemd units get no ambient
        # environment, so this is never set in production.
        efibootmgr=''${EFIBOOTMGR:-${lib.getExe' pkgs.efibootmgr "efibootmgr"}}
        ${lib.optionalString (cfg.productName != null) ''

          product=$(cat /sys/class/dmi/id/product_name 2>/dev/null || true)
          if [ "$product" != ${escapeShellArg cfg.productName} ]; then
            echo "running on '$product', not ${escapeShellArg cfg.productName}; leaving BootOrder alone"
            exit 0
          fi
        ''}

        if ! listing=$("$efibootmgr" 2>&1); then
          echo "efibootmgr failed to read the boot entries:" >&2
          printf '%s\n' "$listing" >&2
          exit 1
        fi

        current=$(printf '%s\n' "$listing" | sed -n 's/^BootOrder: //p')
        if [ -z "$current" ]; then
          echo "no BootOrder variable present; leaving firmware boot order alone"
          exit 0
        fi

        # Real entry lines only (e.g. "Boot0000* Label"), never the BootOrder or
        # BootCurrent header lines. Trailing `|| true` throughout: a pattern that
        # matches nothing is an expected outcome, not an error, and grep's exit 1
        # would otherwise trip `set -e` via `pipefail`.
        entries=$(printf '%s\n' "$listing" | grep -E "^Boot[0-9A-Fa-f]{4}\*?[[:space:]]" || true)

        target=""
        for pattern in ${patterns}; do
          match=$(printf '%s\n' "$entries" | grep -E -- "$pattern" | head -n1 || true)
          if [ -n "$match" ]; then
            target=$(printf '%s\n' "$match" | sed -E 's/^Boot([0-9A-Fa-f]{4}).*/\1/')
            echo "matched boot entry Boot$target via pattern: $pattern"
            break
          fi
        done

        if [ -z "$target" ]; then
          echo "no boot entry matched; leaving BootOrder as $current"
          exit 0
        fi

        if [ "''${current%%,*}" = "$target" ]; then
          echo "Boot$target already first in BootOrder; nothing to do"
          exit 0
        fi

        # Rebuild the order with the target first, preserving every other entry
        # in its existing relative position.
        rest=$(printf '%s' "$current" \
          | tr ',' '\n' \
          | grep -v -x -- "$target" \
          | paste -sd, - || true)

        if [ -n "$rest" ]; then
          new="$target,$rest"
        else
          new="$target"
        fi

        echo "setting BootOrder: $current -> $new"
        "$efibootmgr" -o "$new" >/dev/null
      '';
    };
  };
}
