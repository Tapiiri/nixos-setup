# iPod shuffle (4th generation)

The 4th-generation iPod shuffle (USB `05ac:1303`, the clip-on model with
buttons) mounts as a plain FAT32 drive labelled `IPOD`. Copying files onto it
is not enough: the device only plays tracks listed in its binary database,
`iPod_Control/iTunes/iTunesSD`, which iTunes normally writes.

On Linux, [ipod-shuffle-4g](https://github.com/nims11/IPod-Shuffle-4g) builds
that database from whatever is in the music folder.

## What is declarative

`pkgs/apps/ipod-shuffle-4g/` packages the upstream script at a pinned
commit, with `mutagen` for tag reading. `home/modules/ipod-shuffle.nix`
exposes it as an opt-in option:

```nix
my.ipod-shuffle.enable = true;
```

## VoiceOver voice

Spoken track and playlist names are generated with
[Piper](https://github.com/OHF-Voice/piper1-gpl) using the Finnish
`fi_FI-harri-medium` voice. `piper-tts.patch` adds Piper as the preferred
engine; the voice model is pinned in the package.

- One voice is used for everything, so English titles get Finnish
  pronunciation.
- "All songs" keeps the iPod's built-in English recording.
- The spoken text is `title - artist` from the tags (filename as a
  fallback). Albums whose title tag already contains the artist will have it
  read twice.
- To try another [Piper voice](https://huggingface.co/rhasspy/piper-voices),
  point `IPOD_SHUFFLE_4G_PIPER_MODEL` at its `.onnx` file (with the matching
  `.onnx.json` next to it).

nixpkgs' `pico2wave` (picotts), which upstream prefers, produced garbled
audio here and is not included.

It is enabled for the personal profile (`hosts/common/home.nix`) only.

## Adding music

1. Plug the iPod in. GNOME automounts it at `/run/media/$USER/IPOD`.
2. Copy music into `iPod_Control/Music/`. Subdirectories are fine.
3. Rebuild the database:

    ```bash
    ipod-shuffle-4g --track-voiceover --playlist-voiceover /run/media/$USER/IPOD --auto-dir-playlists
    ```

    Put the path *before* `--auto-dir-playlists` / `--auto-id3-playlists`:
    both take an optional value and will otherwise swallow the path.

    - `--track-voiceover` / `--playlist-voiceover` generate spoken names for
      the VoiceOver button.
    - `--auto-dir-playlists` turns each directory into a playlist.
    - `--auto-id3-playlists` (optionally with a template, default
      `{artist}`) builds playlists from tags instead.

4. Eject before unplugging: `udisksctl unmount -b /dev/sdX && udisksctl power-off -b /dev/sdX`,
   or the eject button in Files. Pulling it out mid-write can corrupt the
   database.

Rerun step 3 after every change to the music folder.

## Gotchas

- **Formats:** MP3, AAC (`.m4a`), WAV and AIFF play. FLAC and Ogg do not;
  convert with `ffmpeg -i in.flac -c:a aac -b:a 256k out.m4a`.
- **Do not reformat.** The factory FAT32 layout (no partition table, 4096-byte
  sectors) is what the firmware expects. Restoring it requires iTunes.
- **Firmware updates** are only possible via iTunes; the device works without
  them.
- **Long-stored devices:** charge for a few hours before first use. A battery
  that never shows a green light, or dies immediately when unplugged, has
  likely degraded from deep discharge.
