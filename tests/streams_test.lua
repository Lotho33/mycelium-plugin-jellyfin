-- Run: scripts/test.sh
plugintest.route("/Users$", mycelium.json.stringify({ { Id = "u1", Policy = { IsAdministrator = true } } }))
plugintest.route("/Users/u1/Items/abc", mycelium.json.stringify({
  Id = "abc", Container = "mkv",
  MediaSources = { {
    Id = "ms1", Container = "matroska,webm",
    MediaStreams = {
      { Type = "Video", Index = 0, Codec = "hevc", Width = 3840, Height = 1600, VideoRangeType = "HDR10" },
      { Type = "Audio", Index = 1, Language = "eng", Codec = "dts", ChannelLayout = "5.1", IsDefault = true },
      { Type = "Audio", Index = 2, Language = "ita", Codec = "ac3", Channels = 6 },
      { Type = "Audio", Index = 3, Language = "eng", Codec = "aac", Channels = 2, Title = "Commento del regista" },
      { Type = "Subtitle", Index = 4, Language = "eng", Codec = "subrip", IsTextSubtitleStream = true },
      { Type = "Subtitle", Index = 5, Language = "ita", Codec = "subrip", IsTextSubtitleStream = true, IsForced = true },
      { Type = "Subtitle", Index = 6, Language = "ita", Codec = "subrip", IsTextSubtitleStream = true },
      { Type = "Subtitle", Index = 7, Language = "ita", Codec = "PGSSUB", IsTextSubtitleStream = false },
    },
  } },
}))

-- Una sorgente per lingua, solo il nome della lingua, predefinita per prima.
local s = get_streams({ media_id = "abc" })
check(#s == 2, "2 lingue, non " .. #s)
check(s[1].id == "abc:jfhls:a1" and s[1].label == "Inglese", "predefinita per prima: " .. s[1].label)
check(s[2].id == "abc:jfhls:a2" and s[2].label == "Italiano", "italiano: " .. s[2].label)
check(s[1].quality == "2160p HDR", "qualità dal video: " .. s[1].quality)

-- Italiano: HLS diretto a Jellyfin, video/audio copiati, forzati italiani predefiniti.
local r = resolve_stream({ stream_id = "abc:jfhls:a2" })
check(not r.proxy, "niente proxy di mycelium")
check(r.url:find("http://jf.test/Videos/abc/master.m3u8?", 1, true), "HLS di Jellyfin: " .. r.url)
check(r.url:find("AudioStreamIndex=2", 1, true) and r.url:find("MediaSourceId=ms1", 1, true), "audio scelto")
check(r.url:find("AllowVideoStreamCopy=true", 1, true) and r.url:find("VideoCodec=hevc,h264", 1, true), "video copiato")
check(r.url:find("VideoBitrate=200000000", 1, true) and r.url:find("MaxStreamingBitrate=200000000", 1, true), "bitrate alto: niente riduzione")
check(r.url:find("hevc-videorangetype=SDR,HDR10", 1, true), "HDR copiato, non convertito")
check(r.url:find("SubtitleMethod=Hls", 1, true) and r.url:find("SubtitleStreamIndex=5", 1, true), "forzati italiani con audio italiano")
local dev = r.url:match("DeviceId=([^&]+)")
check(dev and dev:find("pileus-abc-", 1, true), "DeviceId per sessione: " .. tostring(dev))

-- Inglese: sottotitoli italiani normali predefiniti.
r = resolve_stream({ stream_id = "abc:jfhls:a1" })
check(r.url:find("SubtitleStreamIndex=6", 1, true), "italiani con audio straniero")

-- Id delle versioni precedenti: HLS con l'audio predefinito.
for _, old in ipairs({ "abc:jfhls", "abc:jf" }) do
  r = resolve_stream({ stream_id = old })
  check(r and r.url:find("master.m3u8", 1, true) and not r.url:find("AudioStreamIndex", 1, true), "vecchio id " .. old)
end
check(jf_item_id("abc:jfhls:a2") == "abc" and jf_item_id("abc:jf") == "abc", "id dell'item dallo stream")

-- Una sola lingua senza sottotitoli: una sorgente, nessun predefinito.
plugintest.route("/Users/u1/Items/one", mycelium.json.stringify({
  Id = "one", MediaSources = { { Id = "m", Container = "mp4", MediaStreams = {
    { Type = "Audio", Index = 1, Language = "ita", Codec = "aac", IsDefault = true } } } },
}))
s = get_streams({ media_id = "one" })
check(#s == 1 and s[1].label == "Italiano", "una lingua: " .. tostring(s[1] and s[1].label))
check(s[1].quality == "Qualità originale", "senza info video: " .. s[1].quality)
r = resolve_stream({ stream_id = s[1].id })
check(not r.url:find("SubtitleStreamIndex", 1, true), "nessun sottotitolo predefinito")

-- Server giù: errore leggibile, non una lista vuota.
plugintest.route("/Users/u1/Items/down", { status = 502, body = "" })
local none, err = get_streams({ media_id = "down" })
check(none == nil and type(err) == "string" and err ~= "", "errore se Jellyfin non risponde")
