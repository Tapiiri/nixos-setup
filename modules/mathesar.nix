# NixOS module: Mathesar spreadsheet UI on a local PostgreSQL
#
# Provides:
#   - Native PostgreSQL holding Mathesar's internal DB and the data DBs
#   - Mathesar's official image as an OCI container (not in nixpkgs), reachable
#     only at http://127.0.0.1:<port> and talking to Postgres over the socket
#   - A generated password for the `mathesar` role in /var/lib/secrets
#   - Peer-auth access for listed OS users, with Mathesar's privileges, for
#     psql or a Postgres MCP server
#   - Nightly pg_dump backups to /var/backup/postgresql
#
# Usage in host config:
#   my.mathesar.enable = true;
#   my.mathesar.users = [ "tapiiri" ];
{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) concatMapStrings concatStringsSep escapeShellArg mkEnableOption mkIf mkOption types;
  cfg = config.my.mathesar;

  role = "mathesar";
  internalDb = "mathesar_django";
  allDbs = [internalDb] ++ cfg.databases;
  stateDir = "/var/lib/mathesar";
  socketDir = "/run/postgresql";
  psql = "${config.services.postgresql.finalPackage}/bin/psql";
in {
  options.my.mathesar = {
    enable = mkEnableOption "Mathesar spreadsheet UI on a local PostgreSQL";

    image = mkOption {
      type = types.str;
      default = "docker.io/mathesar/mathesar:0.12.0";
      description = "Mathesar container image. Pin a release tag, never `latest`.";
    };

    port = mkOption {
      type = types.port;
      default = 8000;
      description = "Port on 127.0.0.1 where the Mathesar web UI listens.";
    };

    databases = mkOption {
      type = types.listOf types.str;
      default = ["business"];
      description = ''
        Data databases to create, owned by the `mathesar` role. Connect them in
        Mathesar's UI using the socket host `${socketDir}`.
      '';
    };

    users = mkOption {
      type = types.listOf types.str;
      default = [];
      description = ''
        OS users who get a same-named Postgres role that is a member of
        `mathesar`, so they can reach the data over the local socket with peer
        auth (no password), e.g. from psql or a Postgres MCP server. Their
        sessions in the data databases default to the `mathesar` role, so
        tables they create stay visible to Mathesar.
      '';
    };

    envFile = mkOption {
      type = types.str;
      default = "/var/lib/secrets/mathesar.env";
      description = ''
        Root-readable env file holding POSTGRES_PASSWORD for the `mathesar`
        role. Generated on first activation if missing.
      '';
    };
  };

  config = mkIf cfg.enable {
    services.postgresql = {
      enable = true;
      ensureDatabases = allDbs;
      ensureUsers =
        [
          {
            name = role;
            ensureClauses = {
              login = true;
              createdb = true;
            };
          }
        ]
        ++ map (name: {inherit name;}) cfg.users;
      # Password auth for the container (it connects as root, so peer would
      # not map). Placed before the default `local all all peer` line.
      authentication = ''
        local ${concatStringsSep "," allDbs} ${role} scram-sha-256
      '';
    };

    services.postgresqlBackup = {
      enable = true;
      databases = allDbs;
    };

    # Sets the role password from the env file, hands the databases to the
    # role, grants it to the listed users and makes it their default role in
    # the data databases. Idempotent; runs on every boot.
    systemd.services.mathesar-db-setup = {
      description = "Mathesar PostgreSQL role setup";
      requires = ["postgresql-setup.service"];
      after = ["postgresql-setup.service"];
      wantedBy = ["multi-user.target"];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        set -euo pipefail
        password="$(${pkgs.gnused}/bin/sed -n 's/^POSTGRES_PASSWORD=//p' ${escapeShellArg cfg.envFile})"
        ${pkgs.util-linux}/bin/runuser -u postgres -- ${psql} -v ON_ERROR_STOP=1 -d postgres \
          -v pw="$password" <<'EOF'
        ALTER ROLE ${role} WITH PASSWORD :'pw';
        ${concatMapStrings (db: "ALTER DATABASE \"${db}\" OWNER TO ${role};\n") allDbs}
        ${concatMapStrings (user: "GRANT ${role} TO \"${user}\";\n") cfg.users}
        ${concatMapStrings (user: concatMapStrings (db: "ALTER ROLE \"${user}\" IN DATABASE \"${db}\" SET role = '${role}';\n") cfg.databases) cfg.users}
        EOF
      '';
    };

    virtualisation.oci-containers.containers.mathesar = {
      inherit (cfg) image;
      ports = ["127.0.0.1:${toString cfg.port}:8000"];
      environment = {
        DJANGO_SETTINGS_MODULE = "config.settings.production";
        DOMAIN_NAME = "http://localhost";
        ALLOWED_HOSTS = "localhost,127.0.0.1";
        POSTGRES_HOST = socketDir;
        POSTGRES_PORT = toString config.services.postgresql.settings.port;
        POSTGRES_DB = internalDb;
        POSTGRES_USER = role;
        # An empty key makes Mathesar generate one into /code/.secrets.
        SECRET_KEY = "";
      };
      environmentFiles = [cfg.envFile];
      volumes = [
        "${socketDir}:${socketDir}"
        "${stateDir}/static:/code/static"
        "${stateDir}/media:/code/.media"
        "${stateDir}/secrets:/code/.secrets"
      ];
    };

    systemd.services."${config.virtualisation.oci-containers.backend}-mathesar" = {
      requires = ["mathesar-db-setup.service"];
      after = ["mathesar-db-setup.service"];
    };

    systemd.tmpfiles.rules = [
      "d /var/lib/secrets 0700 root root - -"
      "d ${stateDir} 0700 root root - -"
      "d ${stateDir}/static 0755 root root - -"
      "d ${stateDir}/media 0700 root root - -"
      "d ${stateDir}/secrets 0700 root root - -"
    ];

    system.activationScripts.mathesarEnvFile = lib.stringAfter ["etc"] ''
      env_file=${escapeShellArg cfg.envFile}

      if [ ! -f "$env_file" ]; then
        dir="$(${pkgs.coreutils}/bin/dirname "$env_file")"
        ${pkgs.coreutils}/bin/install -d -m 700 "$dir"

        tmp="$(${pkgs.coreutils}/bin/mktemp)"
        trap '${pkgs.coreutils}/bin/rm -f "$tmp"' EXIT
        printf 'POSTGRES_PASSWORD=%s\n' \
          "$(${pkgs.coreutils}/bin/head -c 32 /dev/urandom | ${pkgs.coreutils}/bin/base64 | ${pkgs.coreutils}/bin/tr -d '/+=')" > "$tmp"
        ${pkgs.coreutils}/bin/install -m 600 "$tmp" "$env_file"
      fi
    '';
  };
}
