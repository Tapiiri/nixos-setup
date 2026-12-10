{pkgs, ...}: {
  imports = [
    ../common/system.nix
    ../common/offeri-docker.nix
    ./hardware-configuration.nix
  ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "fw12";

  services.libinput.touchpad.disableWhileTyping = false;

  environment.systemPackages = [pkgs.sonic-pi];

  # Mathesar UI at http://127.0.0.1:8000 for personal finances planning.
  my.mathesar = {
    enable = true;
    databases = ["finances"];
    users = ["tapiiri"];
  };

  # The finances data itself lives in Neon (Free plan keeps only 6 hours
  # of restore history), so keep nightly dumps locally.
  my.pgRemoteBackup.finances = {
    urlFile = "/home/tapiiri/.config/finances-db-url";
    user = "tapiiri";
  };

  system.stateVersion = "25.05";
}
