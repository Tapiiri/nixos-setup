{
  inputs,
  lib,
  pkgs,
  ...
}: let
  # nixpkgs' llama.cpp (0.7.0, upstream build 11669 at the time of writing)
  # predates Qwen4 support, which landed upstream in b12969. Pin a newer Vulkan
  # build until nixpkgs catches up, then drop this override.
  #
  # The recipe hardcodes buildNumber/buildCommit as informational strings, so
  # `llama-server --version` keeps reporting "build 11669" even with this
  # override; the binary is really built from the pinned source.
  #
  # `npmRoot` is overridden because upstream moved the web UI from tools/ui to
  # a monorepo under ui/apps/chat, which the nixpkgs recipe doesn't know about.
  #
  # The extra disabledTests are newer Python tests for the HF->GGUF conversion
  # scripts; they import torch, which the recipe's check env doesn't provide.
  llamaCppVulkan = pkgs.llama-cpp-vulkan.overrideAttrs (old: {
    version = "13098";
    src = pkgs.fetchFromGitHub {
      owner = "ggml-org";
      repo = "llama.cpp";
      tag = "b13098";
      hash = "sha256-gGHYYTPuSYNwS0qtsl5Ma8LoUtFVhJ86uC+vld0pQu0=";
      leaveDotGit = true;
      postFetch = ''
        git -C "$out" rev-parse --short HEAD > $out/COMMIT
        find "$out" -name .git -print0 | xargs -0 rm -rf
      '';
    };
    npmRoot = "ui/apps/chat";
    npmDepsHash = "sha256-ogXf1Ay3TnCLbkMcXVHdZhxL3PzJdlMT+RyXpcy/Qrw=";
    disabledTests =
      (old.disabledTests or [])
      ++ [
        "test-conversion-fp8"
        "test-kv-cache-scales"
      ];
  });
in {
  imports =
    [
      inputs.nixos-hardware.nixosModules.framework-16-7040-amd
      # The enclosure also boots the Framework 12 (Intel 13th gen). The two
      # hardware modules compose: the fw12 one only adds Intel microcode, i915
      # and pinctrl_tigerlake in the initrd, and the Intel VA-API drivers, all
      # of which sit idle on the AMD machine (and vice versa for amdgpu).
      inputs.nixos-hardware.nixosModules.framework-12-13th-gen-intel
      inputs.disko.nixosModules.disko
      inputs.lanzaboote.nixosModules.lanzaboote
      ../common/system.nix
      ./disk-config.nix
      ./hardware-configuration.nix
    ]
    # Optional install-time override: the installer's fw16-install script
    # writes hosts/fw16/local-device.nix with a non-default disk device when
    # the NVMe enclosure enumerates as something other than /dev/nvme0n1.
    ++ lib.optional (builtins.pathExists ./local-device.nix) ./local-device.nix;

  # Lanzaboote takes over from systemd-boot to sign EFI binaries so
  # Secure Boot works alongside Windows (Microsoft keys are kept when
  # enrolling via `sbctl enroll-keys --microsoft`).
  boot.loader.systemd-boot.enable = lib.mkForce false;
  boot.lanzaboote = {
    enable = true;
    pkiBundle = "/var/lib/sbctl";
    # The ESP is only 512M; without a limit every generation's kernel and
    # initrd stays on it until installs fail with ENOSPC.
    configurationLimit = 5;
  };
  boot.loader.efi.canTouchEfiVariables = true;

  # Boot the enclosure by default instead of the internal Windows disk.
  #
  # The firmware has never created a "Linux Boot Manager" NVRAM entry for this
  # machine — it boots through its own auto-generated "EFI Hard Drive (...)"
  # entry via the ESP's \EFI\BOOT\BOOTX64.EFI fallback — so both labels are
  # listed, most specific first, and matched as regexes at boot time.
  #
  # Windows stays in BootOrder behind this entry, which is what makes pulling
  # the enclosure fall back to Windows automatically.
  my.efiBootOrder = {
    enable = true;
    preferMatching = ["Linux Boot Manager" "Corsair MP600 ELITE"];
    # When the enclosure boots the fw12, "Linux Boot Manager" there is the
    # fw12's own internal NixOS, so leave that machine's NVRAM alone.
    productName = "Laptop 16 (AMD Ryzen 7040 Series)";
  };

  # Work around USB4/Thunderbolt PCIe tunneling I/O errors with the HYPER
  # enclosure — prevents the host from resetting the Thunderbolt controller,
  # which can drop NVMe transactions mid-flight.
  boot.kernelParams = ["thunderbolt.host_reset=0"];

  environment.systemPackages = [
    pkgs.sbctl
    # Local LLM inference (llama-server, llama-cli, llama-bench) on the RX 7700S
    # via Vulkan/RADV. Large MoE models are run with expert tensors offloaded to
    # system RAM (--n-cpu-moe), so RAM headroom matters.
    llamaCppVulkan
  ];

  # The machine has no swap, so a model that overshoots RAM gets OOM-killed.
  # Compressed RAM swap gives some slack and costs nothing when unused.
  zramSwap.enable = true;

  # Disable USB autosuspend for the HYPER USB4 NVMe enclosure (339a:1701).
  # Linux's aggressive USB power management can suspend the enclosure mid-mount,
  # causing dirty-unmount EXT4 journal corruption identical to a hot-unplug.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="339a", ATTR{idProduct}=="1701", ATTR{power/autosuspend_delay_ms}="-1"
  '';

  # Fingerprint reader (Goodix 27c6:609c on the Framework 16 power button).
  # Driven by libfprint's goodixmoc driver — no TOD blob needed.
  #
  # Enabling fprintd is enough for GDM: services/display-managers/gdm.nix
  # defines a `gdm-fingerprint` PAM stack whenever fprintd is on, and GDM runs
  # it in parallel with `gdm-password`, so the greeter and the GNOME lock
  # screen both accept a finger or the password. (The same module forces
  # `login.fprintAuth = false` on purpose — pam_fprintd inside `login` would
  # block the password prompt that `gdm-password` substacks.)
  #
  # sudo/polkit are pinned explicitly below. They only inherit fingerprint auth
  # from `security.pam.services.<name>.fprintAuth`, whose default happens to be
  # `services.fprintd.enable`; stating it here keeps the behaviour deliberate
  # rather than a side effect of an upstream default. Safe on this host because
  # fw16 runs no sshd, so there is no remote session for pam_fprintd to stall.
  #
  # Enrollment is per-user and inherently imperative (templates live in
  # /var/lib/fprint/<user>) — see docs/site/guides/fingerprint.md.
  services.fprintd.enable = true;
  security.pam.services.sudo.fprintAuth = true;
  security.pam.services.polkit-1.fprintAuth = true;

  # Expose Ollama to the tailnet so other devices can use it as a remote LLM
  # backend. Listening on 0.0.0.0 is safe here because the firewall only opens
  # port 11434 on the tailscale0 interface — it stays closed on Wi-Fi/ethernet.
  services.ollama.host = "0.0.0.0";
  networking.firewall.interfaces."tailscale0".allowedTCPPorts = [11434];

  # Rootless Docker for Offeri development. Each user gets their own daemon
  # under their systemd user session. The rootful daemon's `docker` group would
  # be root-equivalent and give the non-wheel work account a way into the
  # personal account, which is why it isn't used here.
  virtualisation.docker.rootless = {
    enable = true;
    setSocketVariable = true;
  };
  # Keep the user daemon (and its containers) running after logout.
  users.users.ilmari-offeri.linger = true;

  networking.hostName = "fw16";

  # Set to the NixOS version used for the initial install.
  system.stateVersion = "25.05";
}
