{
  description = "Nixos config flake";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-dokploy = {
      url = "github:el-kurto/nix-dokploy";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    affinity-nix.url = "github:mrshmllow/affinity-nix";

    claude-desktop = {
      url = "github:poeck/claude-desktop-nix-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-hardware.url = "github:NixOS/nixos-hardware/master";

    lanzaboote = {
      url = "github:nix-community/lanzaboote";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = {
    self,
    nixpkgs,
    ...
  } @ inputs: let
    lib = nixpkgs.lib;

    # ── Repo identity (fork-friendly: change this one line) ────────
    githubOwnerRepo = "Tapiiri/nixos-setup";

    # ── Cachix binary caches (single source of truth) ────────────
    cachixCaches = import ./cachix-caches.nix;

    mkPkgs = system:
      import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };
    mkHomeConfiguration = {
      system,
      module,
    }:
      inputs.home-manager.lib.homeManagerConfiguration {
        pkgs = mkPkgs system;
        extraSpecialArgs = {
          inherit inputs cachixCaches;
          flakeRoot = self;
        };
        modules = [module];
      };
    systems = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    forAllSystems = f: lib.genAttrs systems (system: f system);

    mkNixosSystem = hostModule:
      nixpkgs.lib.nixosSystem {
        specialArgs = {inherit inputs cachixCaches;};
        modules = [
          inputs.nix-dokploy.nixosModules.default
          ./modules/dokploy.nix
          ./modules/tailscale.nix
          ./modules/rebuild.nix
          ./modules/esp32-dev.nix
          ./modules/mathesar.nix
          ./modules/pg-remote-backup.nix
          ./modules/qemu-test-host.nix
          ./modules/efi-boot-order.nix
          inputs.home-manager.nixosModules.default
          hostModule
        ];
      };
  in {
    nixosConfigurations = {
      base = mkNixosSystem ./hosts/base/configuration.nix;
      fw12 = mkNixosSystem ./hosts/fw12/configuration.nix;
      fw16 = mkNixosSystem ./hosts/fw16/configuration.nix;
    };

    homeConfigurations = let
      userRegistry = import ./users.nix;
      allStandalone = lib.concatMapAttrs (_: entry: entry.standalone) userRegistry;
    in
      lib.mapAttrs (_: cfg: mkHomeConfiguration {inherit (cfg) system module;}) allStandalone;

    packages = forAllSystems (system: let
      pkgs = mkPkgs system;
      hmPkg = inputs.home-manager.packages.${system}.home-manager;

      upstreamDefault = "git@github.com:${githubOwnerRepo}.git";
      flakeUri = "github:${githubOwnerRepo}";
      wrapperExtraArgs = " --set-default NIXOS_SETUP_REBUILD_UPSTREAM_URL ${lib.escapeShellArg upstreamDefault}";

      nixosRebuildPkg =
        if builtins.hasAttr "nixos-rebuild" pkgs
        then pkgs."nixos-rebuild"
        else if builtins.hasAttr "nixos-rebuild-ng" pkgs
        then pkgs."nixos-rebuild-ng"
        else null;

      runtimeInputs =
        [
          pkgs.git
        ]
        ++ lib.optional (nixosRebuildPkg != null) nixosRebuildPkg;

      # ── Script package specifications ──────────────────────────────
      # Each entry defines a user-facing script to package.
      # To add a new script:
      #   1. Add an entry here (packages it as a Nix derivation)
      #   2. Add a matching entry in home/modules/scripts.nix (HM option)
      scriptSpecs = {
        rebuild = {
          pname = "nixos-setup-rebuild";
          description = "nixos-setup rebuild helper";
          scripts = ["rebuild" "rebuild-inner"];
          runtimeDeps = runtimeInputs;
          wrapperArgs = wrapperExtraArgs;
          extraSrc = ["flake.nix"];
          mainProgram = "rebuild";
        };
        "hm-switch" = {
          pname = "nixos-setup-hm-switch";
          description = "nixos-setup standalone Home Manager switch helper";
          scripts = ["hm-switch"];
          runtimeDeps = [
            pkgs.git
            hmPkg
          ];
          wrapperArgs = " --set-default NIXOS_SETUP_FLAKE_URI ${lib.escapeShellArg flakeUri}";
          extraSrc = [];
          mainProgram = "hm-switch";
        };
        "setup-wsl-ssh" = {
          pname = "nixos-setup-setup-wsl-ssh";
          description = "Ubuntu WSL OpenSSH setup helper for Tailscale deploy access";
          scripts = ["setup-wsl-ssh"];
          runtimeDeps = [];
          wrapperArgs = "";
          extraSrc = [];
          mainProgram = "setup-wsl-ssh";
        };
        "setup-wsl-nix" = {
          pname = "nixos-setup-setup-wsl-nix";
          description = "Ubuntu WSL Nix daemon setup helper (trusted-users)";
          scripts = ["setup-wsl-nix"];
          runtimeDeps = [pkgs.systemd];
          wrapperArgs = "";
          extraSrc = [];
          mainProgram = "setup-wsl-nix";
        };
        "switch-user" = {
          pname = "nixos-setup-switch-user";
          description = "nixos-setup user switch helper (GDM session switcher)";
          scripts = ["switch-user"];
          runtimeDeps = [pkgs.systemd];
          wrapperArgs = "";
          extraSrc = [];
          mainProgram = "switch-user";
        };
        "switch-specialisation" = {
          pname = "nixos-setup-switch-specialisation";
          description = "nixos-setup NixOS specialisation switcher";
          scripts = ["switch-specialisation"];
          runtimeDeps = [];
          wrapperArgs = "";
          extraSrc = [];
          mainProgram = "switch-specialisation";
        };
        "ts-connect" = {
          pname = "nixos-setup-ts-connect";
          description = "Tailscale connect helper for remote NixOS installs";
          scripts = ["ts-connect"];
          runtimeDeps = [pkgs._1password-cli pkgs.tailscale];
          wrapperArgs = "";
          extraSrc = [];
          mainProgram = "ts-connect";
        };
      };

      mkScriptPackage = _name: spec:
        pkgs.stdenvNoCC.mkDerivation {
          inherit (spec) pname;
          version = "0.1.0";
          src = ./.;

          nativeBuildInputs = [pkgs.makeWrapper];

          installPhase = let
            installBase = "$out/share/nixos-setup/${spec.mainProgram}";
            copySrc =
              lib.concatMapStringsSep "\n" (
                f: ''cp -R "${f}" "${installBase}/"''
              )
              spec.extraSrc;
            copyScripts =
              lib.concatMapStringsSep "\n" (s: ''cp "scripts/${s}" "${installBase}/scripts/${s}"'')
              spec.scripts;
            installScripts =
              lib.concatMapStringsSep "\n" (s: ''
                chmod +x "${installBase}/scripts/${s}"
                makeWrapper "${pkgs.python3}/bin/python3" "$out/bin/${s}" \
                  --add-flags "${installBase}/scripts/${s}" \
                  --prefix PATH : "${lib.makeBinPath spec.runtimeDeps}"${spec.wrapperArgs}
              '')
              spec.scripts;
          in ''
            runHook preInstall
            mkdir -p "${installBase}/scripts"
            cp -R scripts_py "${installBase}/"
            ${copyScripts}
            ${copySrc}
            mkdir -p "$out/bin"
            ${installScripts}
            runHook postInstall
          '';

          meta = {
            inherit (spec) mainProgram description;
            platforms = lib.platforms.linux;
          };
        };

      scriptPackages = lib.mapAttrs mkScriptPackage scriptSpecs;
    in
      scriptPackages
      // {
        default = scriptPackages.rebuild;
        # The devenv CLI that home/modules/devtools.nix installs locally,
        # pinned by this flake.lock.  CI runs `.#devenv` so it never drifts
        # ahead of the local CLI.  devenv.yaml pins the modules to this
        # version's release tag; keep the two in step.
        inherit (pkgs) devenv;
      });

    # installer-iso lives here rather than in `packages` because `nix flake
    # check` deeply evaluates every packages.* derivation and the full ISO
    # NixOS config evaluation exceeds available RAM on development machines.
    # legacyPackages is intentionally skipped by `nix flake check`.
    # Build with: nix build .#legacyPackages.x86_64-linux.installer-iso
    legacyPackages.x86_64-linux.installer-iso =
      (nixpkgs.lib.nixosSystem {
        specialArgs = {inherit inputs;};
        modules = [
          {nixpkgs.hostPlatform = "x86_64-linux";}
          ./hosts/installer/configuration.nix
        ];
      }).config.system.build.isoImage;

    apps = forAllSystems (system: {
      rebuild = {
        type = "app";
        program = "${self.packages.${system}.rebuild}/bin/rebuild";
      };
      "hm-switch" = {
        type = "app";
        program = "${self.packages.${system}.hm-switch}/bin/hm-switch";
      };
      "rebuild-inner" = {
        type = "app";
        program = "${self.packages.${system}.rebuild}/bin/rebuild-inner";
      };
      default = self.apps.${system}.rebuild;
    });
  };
}
