{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  makeWrapper,
  python3,
  picotts,
}:
# ipod-shuffle-4g: builds the iTunesSD database for the 4th-generation iPod
# shuffle (USB 05ac:1303) without iTunes. Music copied onto the device is not
# playable until this database is rebuilt.
#
# Upstream has been dormant since 2021 and has no releases; the package pins a
# commit. Treat bumps as manual.
#
# pico2wave (picotts) is on PATH so --track-voiceover / --playlist-voiceover
# work. espeak is deliberately not added: upstream calls it with the legacy
# `english_rp` voice name, which espeak-ng does not ship.
let
  python = python3.withPackages (ps: [ps.mutagen]);
in
  stdenvNoCC.mkDerivation {
    pname = "ipod-shuffle-4g";
    version = "0-unstable-2021-10-02";

    src = fetchFromGitHub {
      owner = "nims11";
      repo = "IPod-Shuffle-4g";
      rev = "a97a99ab8623f0eccc5adcb8ebbdb2e626c6c703";
      hash = "sha256-OQcazbf0aJ3VUaBbMGzGAWUDjq++qOvobDqHGnDLy0I=";
    };

    nativeBuildInputs = [makeWrapper];

    dontBuild = true;

    installPhase = ''
      runHook preInstall
      install -Dm644 ipod-shuffle-4g.py $out/share/ipod-shuffle-4g/ipod-shuffle-4g.py
      makeWrapper ${python.interpreter} $out/bin/ipod-shuffle-4g \
        --add-flags $out/share/ipod-shuffle-4g/ipod-shuffle-4g.py \
        --prefix PATH : ${lib.makeBinPath [picotts]}
      runHook postInstall
    '';

    meta = {
      description = "Build the iTunesSD database for the iPod shuffle 4th generation";
      homepage = "https://github.com/nims11/IPod-Shuffle-4g";
      license = lib.licenses.gpl2Only;
      mainProgram = "ipod-shuffle-4g";
      platforms = lib.platforms.linux;
    };
  }
