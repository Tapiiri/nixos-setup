{
  config,
  lib,
  pkgs,
  flakeRoot,
  ...
}: let
  inherit (lib) mkEnableOption mkIf;
in {
  options.my.ipod-shuffle.enable = mkEnableOption "iPod shuffle (4th gen) database builder";

  config = mkIf config.my.ipod-shuffle.enable {
    home.packages = [
      (pkgs.callPackage (flakeRoot + "/pkgs/apps/ipod-shuffle-4g.nix") {})
    ];
  };
}
