-- Run: scripts/test.sh
-- Fuori casa: indirizzo della tailnet e tetto di bitrate; in casa niente cambia.
plugintest.route("/Users$", mycelium.json.stringify({ { Id = "u1", Policy = { IsAdministrator = true } } }))
plugintest.route("/Users/u1/Items/abc", mycelium.json.stringify({
  Id = "abc", MediaSources = { { Id = "ms1", Container = "mkv", MediaStreams = {
    { Type = "Video", Index = 0, Codec = "hevc", Width = 3840, Height = 2160, VideoRangeType = "HDR10" },
    { Type = "Audio", Index = 1, Language = "ita", Codec = "ac3", IsDefault = true },
  } } },
}))

local remote, settings = false, { jellyfin_remote_url = "https://jellyfin.example.ts.net/ " }
mycelium.context.client_remote = function() return remote end
local orig = mycelium.context.get_global_setting
mycelium.context.get_global_setting = function(k)
  if settings[k] ~= nil then return settings[k] end
  return orig(k)
end

-- In casa: indirizzo di casa, qualità originale, nessun tetto.
local s = get_streams({ media_id = "abc" })
check(s[1].quality == "2160p HDR", "in casa: " .. s[1].quality)
local r = resolve_stream({ stream_id = s[1].id })
check(r.url:find("http://jf.test/Videos/abc/master.m3u8", 1, true), "in casa: URL di casa")
check(r.url:find("VideoBitrate=200000000", 1, true) and r.url:find("VideoCodec=hevc,h264", 1, true), "in casa: copia")

-- Fuori casa, tetto predefinito (8 Mbit/s): indirizzo tailnet, H.264 per primo, stereo.
remote = true
s = get_streams({ media_id = "abc" })
check(s[1].quality == "2160p HDR · fuori casa max 8 Mbit/s", "fuori casa: " .. s[1].quality)
r = resolve_stream({ stream_id = s[1].id })
check(r.url:find("https://jellyfin.example.ts.net/Videos/abc/master.m3u8", 1, true), "fuori casa: URL tailnet: " .. r.url)
check(r.url:find("VideoBitrate=8000000&MaxStreamingBitrate=8000000", 1, true), "tetto 8 Mbit/s")
check(r.url:find("VideoCodec=h264,hevc", 1, true) and r.url:find("TranscodingMaxAudioChannels=2", 1, true), "ricodifica H.264 stereo")

-- Tetto a 0: qualità originale anche fuori casa, ma sempre dalla tailnet.
settings.remote_max_mbps = "0"
r = resolve_stream({ stream_id = s[1].id })
check(r.url:find("https://jellyfin.example.ts.net/", 1, true) and r.url:find("VideoBitrate=200000000", 1, true), "0 = originale")
settings.remote_max_mbps = "4,5"
r = resolve_stream({ stream_id = s[1].id })
check(r.url:find("VideoBitrate=4500000", 1, true), "decimali con la virgola")

-- Nessun indirizzo da fuori casa impostato: resta quello di casa.
settings.jellyfin_remote_url = ""
r = resolve_stream({ stream_id = s[1].id })
check(r.url:find("http://jf.test/", 1, true), "senza URL remoto: casa")

-- Le copertine (prese dal server) restano sull'indirizzo di casa.
plugintest.route("/Users/u1/Items/M1$", mycelium.json.stringify({ Id = "M1", Type = "Movie", Name = "Film" }))
settings.jellyfin_remote_url = "https://jellyfin.example.ts.net"
check(get_details({ media_id = "M1" }).poster_url:find("http://jf.test/", 1, true), "copertine dal server di casa")
