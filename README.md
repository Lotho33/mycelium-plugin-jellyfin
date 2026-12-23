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
| URL server Jellyfin in casa | e.g. `http://192.168.1.10:8096` |
| API Key | Jellyfin dashboard → API Keys → + |
| URL da fuori casa (optional) | the address devices outside home reach Jellyfin at, e.g. `https://jellyfin.<tailnet>.ts.net` |
| Bitrate massimo in casa | Mbit/s for devices at home that don't say what they can play (older apps); default `0` = original |
| Bitrate massimo fuori casa | Mbit/s for devices outside home, default 8; `0` = original quality |

### Tailored to each device

Pileus tells Mycelium what each device can show (`x-client-caps`: HDR
screen, hardware HEVC, screen height), and the plugin reads it
(`mycelium.context.client_caps()`). The original file is copied only where
it can be shown; otherwise Jellyfin re-encodes it for that device: HDR to
SDR with tone mapping, down to the screen's height, H.264 where HEVC isn't
decoded in hardware, at a bitrate fit for the resulting resolution. A 4K HDR
TV keeps the original, a PC with an ordinary screen gets 1080p SDR. The
source's quality label says so ("2160p HDR · per questo schermo 1080p SDR").
Devices that say nothing get the original, or the *Bitrate massimo in casa*
cap if set.

### Outside home

With Mycelium's remote access (Tailscale) a device outside home reaches
Mycelium through the tailnet, and Mycelium tells the plugin so
(`mycelium.context.client_remote()`, Mycelium 2.2 or later). For such a
device the plugin hands the player the *outside* address and caps the
bitrate: a file under the cap is still copied as it is, one above it is
re-encoded by Jellyfin to H.264 with stereo audio (Jellyfin needs working
hardware transcoding for this to be smooth). The plugin's own requests to
Jellyfin and the posters always use the home address, since they start from
the server.

One way to give Jellyfin an outside address without opening anything to the
internet: a Tailscale container next to Jellyfin in userspace mode with
`tailscale serve` pointing at it, so only Jellyfin joins the tailnet:

```yaml
  tailscale-jellyfin:
    image: tailscale/tailscale:stable
    hostname: jellyfin
    environment:
      - TS_HOSTNAME=jellyfin
      - TS_STATE_DIR=/var/lib/tailscale
      - TS_USERSPACE=true
      - TS_SERVE_CONFIG=/config/serve.json   # {"TCP":{"443":{"HTTPS":true}},"Web":{"${TS_CERT_DOMAIN}:443":{"Handlers":{"/":{"Proxy":"http://jellyfin:8096"}}}}}
    volumes:
      - ./tailscale-jellyfin:/var/lib/tailscale
      - ./serve.json:/config/serve.json:ro
```

## How playback works

One source per audio language of the file (`Italiano`, `Inglese`…), all in
original quality. Jellyfin repackages the file as HLS with that audio track,
copying video and audio as they are (HEVC/H.264, AAC/AC3/E-AC3/MP3): nothing
is re-encoded unless a codec is outside that list, and then Jellyfin converts
just that one. Text subtitles of the file are in the playlist; Italian ones
are on by default with a foreign-language audio, forced Italian ones with
Italian audio.

The player talks to Jellyfin directly: Mycelium only hands it the address,
nothing goes through Mycelium's proxy or relay. Players pick the source in
the profile's preferred language. Titles with a trailer in Jellyfin's
metadata show it in the details page.

### Behind a reverse proxy

Playback works through a reverse proxy as it is. For Jellyfin's own apps
(and any client playing the whole file) nginx should pass range requests
untouched. With Nginx Proxy Manager, in the host's *Advanced* tab:

```nginx
proxy_buffering off;
proxy_request_buffering off;
proxy_max_temp_file_size 0;
```

Without it nginx buffers the file to disk: seeking far ahead in a whole
file hangs and playback stalls after a few seconds.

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
