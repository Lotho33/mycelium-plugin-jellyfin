# Jellyfin plugin for Mycelium

Your own [Jellyfin](https://jellyfin.org) library inside
[Mycelium](https://github.com/Lotho33/mycelium) and its players: movies and
series, "Recently added" plus one row per genre, browsing by library, search,
and playback either of the original file or of a Jellyfin conversion with the
audio language you pick.

It talks to your server through the official API with an API key. Nothing is
scraped and nothing leaves your network.

## Install

In the Mycelium dashboard: **Plugin → Installa → oppure da un indirizzo**,
type `Lotho33/mycelium-plugin-jellyfin` and leave **Aggiornamento automatico**
on. Mycelium installs `jellyfin.zip` from the latest release and checks for a
new one every few hours. You can also download that zip from the
[releases](https://github.com/Lotho33/mycelium-plugin-jellyfin/releases) and
upload it by hand.

Then, in the plugin's settings:

| Setting | Value |
|---|---|
| URL server Jellyfin | e.g. `http://192.168.1.10:8096` |
| API Key | Jellyfin dashboard → API Keys → + |

## How playback works

For each title the plugin offers:

- **Originale · \<language\>**: the original file, untouched (full quality,
  every codec your player supports). The label names the language of the
  file's default audio track; the other languages of the file are listed in
  the quality field (`Qualità piena · IT, EN`).
- **Convertito · \<language\>**, one per audio language: Jellyfin's HLS
  conversion (H.264 + AAC stereo, up to 1080p) with that language. Android
  TVs and phones only switch audio between the tracks of an HLS playlist, so
  this is how you pick another language there, and the fallback for devices
  that can't decode the original video. Text subtitles of the file (up to 4)
  are added to the playlist by Mycelium's proxy; image subtitles (PGS,
  VobSub) are not.

Players pick the first source in the profile's preferred language. Titles
with a trailer in Jellyfin's metadata show it in the details page.

### Behind a reverse proxy

Seeking in the original file needs range requests to reach Jellyfin
untouched. With nginx (Nginx Proxy Manager: the host's *Advanced* tab) add:

```nginx
proxy_buffering off;
proxy_request_buffering off;
proxy_max_temp_file_size 0;
```

Without it nginx buffers the file to disk: seeking far ahead hangs and
playback stalls after a few seconds.

## Development

The plugin is plain Lua on Mycelium's plugin SDK (see
[docs/plugin-sdk.md](https://github.com/Lotho33/mycelium/blob/main/docs/plugin-sdk.md)).

```sh
scripts/test.sh            # tests/*.lua with mycelium's plugintest (needs Go)
scripts/build-zip.py       # dist/jellyfin.zip
```

`scripts/test.sh` clones Mycelium to get `plugintest`; point
`MYCELIUM_CORE` at a local checkout to skip that. Tests answer the network
with canned routes, so no Jellyfin server is needed.

### Release

1. Bump `version` in `manifest.yaml` (a new number for every release: Mycelium
   keys its catalog cache on it).
2. Commit, then tag and push: `git tag v1.2.3 && git push origin main v1.2.3`.

The release workflow checks that the tag matches the manifest, runs the tests
and publishes `jellyfin.zip`. Servers with automatic updates on pick it up
at their next check.

## License

MIT
