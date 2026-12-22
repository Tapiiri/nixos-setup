{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  fetchurl,
  linkFarm,
  makeWrapper,
  python3,
  piper-tts,
}:
# ipod-shuffle-4g: builds the iTunesSD database for the 4th-generation iPod
# shuffle (USB 05ac:1303) without iTunes. Music copied onto the device is not
# playable until this database is rebuilt.
#
# Upstream has been dormant since 2021 and has no releases; the package pins a
# commit. Treat bumps as manual.
#
# VoiceOver uses Piper with a pinned voice (piper-tts.patch adds it as the
# preferred engine). nixpkgs' picotts (pico2wave) is deliberately not used: on
# this system it produces garbled, mostly unintelligible audio. The wrapper
# sets IPOD_SHUFFLE_4G_PIPER_MODEL with --set-default, so another .onnx voice
# can be swapped in from the environment.
let
  python = python3.withPackages (ps: [ps.mutagen]);

  # Only runtime synthesis is needed; the default extras (training, HTTP
  # server, alignment, Japanese) grow the closure from ~1 GiB to ~4 GiB.
  piper = piper-tts.override {
    withAlignment = false;
    withHTTP = false;
    withJapanese = false;
    withTrain = false;
  };

  # https://huggingface.co/rhasspy/piper-voices (voice data CC0)
  voicesRev = "97f2183611472245675bc257b5849a85ad0e853e";
  voice = linkFarm "piper-voice-fi_FI-harri-medium" {
    "fi_FI-harri-medium.onnx" = fetchurl {
      url = "https://huggingface.co/rhasspy/piper-voices/resolve/${voicesRev}/fi/fi_FI/harri/medium/fi_FI-harri-medium.onnx";
      hash = "sha256-MVzZcPxePbrpiZjL6ZJlJxlsCj69x+AuIb2ecyX9CFs=";
    };
    "fi_FI-harri-medium.onnx.json" = fetchurl {
      url = "https://huggingface.co/rhasspy/piper-voices/resolve/${voicesRev}/fi/fi_FI/harri/medium/fi_FI-harri-medium.onnx.json";
      hash = "sha256-cWrW/YytzfL5Judtb1znV6k6P+VeeAdzGQBuon5gd38=";
    };
  };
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

    patches = [./piper-tts.patch];

    nativeBuildInputs = [makeWrapper];

    dontBuild = true;

    installPhase = ''
      runHook preInstall
      install -Dm644 ipod-shuffle-4g.py $out/share/ipod-shuffle-4g/ipod-shuffle-4g.py
      makeWrapper ${python.interpreter} $out/bin/ipod-shuffle-4g \
        --add-flags $out/share/ipod-shuffle-4g/ipod-shuffle-4g.py \
        --prefix PATH : ${lib.makeBinPath [piper]} \
        --set-default IPOD_SHUFFLE_4G_PIPER_MODEL ${voice}/fi_FI-harri-medium.onnx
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
