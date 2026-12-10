# NixOS module: nightly pg_dump of remote (cloud) PostgreSQL databases
#
# Provides, per configured database:
#   - A systemd timer that runs daily, catching up after sleep (Persistent)
#   - Custom-format dumps in /var/backup/pg-remote/<name>/, pruned by age
#
# The connection URL is read from a file owned by `user`, and handed to
# pg_dump through PG* environment variables, never on the command line,
# where other local users could read it.
#
# Usage in host config:
#   my.pgRemoteBackup.finances = {
#     urlFile = "/home/tapiiri/.config/finances-db-url";
#     user = "tapiiri";
#   };
{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mapAttrs' mkIf mkOption nameValuePair types;
  cfg = config.my.pgRemoteBackup;
  backupRoot = "/var/backup/pg-remote";
in {
  options.my.pgRemoteBackup = mkOption {
    default = {};
    description = "Remote PostgreSQL databases to back up nightly with pg_dump.";
    type = types.attrsOf (types.submodule {
      options = {
        urlFile = mkOption {
          type = types.str;
          example = "/home/tapiiri/.config/finances-db-url";
          description = ''
            File holding a `postgres://user:password@host[:port]/db[?params]`
            URL, readable by `user`. Supported params: `sslmode`,
            `channel_binding`.
          '';
        };

        user = mkOption {
          type = types.str;
          description = "User that reads `urlFile` and owns the dumps.";
        };

        package = mkOption {
          type = types.package;
          default = pkgs.postgresql_18;
          defaultText = lib.literalExpression "pkgs.postgresql_18";
          description = "PostgreSQL client; pg_dump must be at least the server's major version.";
        };

        keepDays = mkOption {
          type = types.ints.positive;
          default = 30;
          description = "Delete dumps older than this many days.";
        };
      };
    });
  };

  config = mkIf (cfg != {}) {
    systemd.tmpfiles.rules =
      ["d ${backupRoot} 0755 root root - -"]
      ++ lib.mapAttrsToList (name: db: "d ${backupRoot}/${name} 0700 ${db.user} root - -") cfg;

    systemd.services = mapAttrs' (name: db:
      nameValuePair "pg-remote-backup-${name}" {
        description = "pg_dump of remote PostgreSQL database ${name}";
        wants = ["network-online.target"];
        after = ["network-online.target"];
        serviceConfig = {
          Type = "oneshot";
          User = db.user;
          UMask = "0077";
        };
        path = [db.package pkgs.coreutils pkgs.findutils];
        script = ''
          set -euo pipefail
          url="$(cat ${lib.escapeShellArg db.urlFile})"
          re='^postgres(ql)?://([^:]+):([^@]+)@([^:/?]+)(:([0-9]+))?/([^?]+)(\?(.*))?$'
          if [[ ! "$url" =~ $re ]]; then
            echo "Unrecognised connection URL format in ${db.urlFile}" >&2
            exit 1
          fi
          export PGUSER="''${BASH_REMATCH[2]}" PGPASSWORD="''${BASH_REMATCH[3]}"
          export PGHOST="''${BASH_REMATCH[4]}" PGPORT="''${BASH_REMATCH[6]:-5432}"
          export PGDATABASE="''${BASH_REMATCH[7]}" PGSSLMODE=require
          IFS='&' read -ra params <<< "''${BASH_REMATCH[9]}"
          for param in "''${params[@]}"; do
            case "$param" in
              sslmode=*) PGSSLMODE="''${param#*=}" ;;
              channel_binding=*) export PGCHANNELBINDING="''${param#*=}" ;;
              "") ;;
              *) echo "Unsupported connection URL parameter: ''${param%%=*}" >&2; exit 1 ;;
            esac
          done

          out=${backupRoot}/${name}/${name}-$(date +%F).dump
          pg_dump --format=custom --no-owner --no-privileges --file="$out.tmp"
          mv "$out.tmp" "$out"
          find ${backupRoot}/${name} -name '*.dump' -mtime +${toString db.keepDays} -delete
        '';
      })
    cfg;

    systemd.timers = mapAttrs' (name: _db:
      nameValuePair "pg-remote-backup-${name}" {
        wantedBy = ["timers.target"];
        timerConfig = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "30m";
        };
      })
    cfg;
  };
}
