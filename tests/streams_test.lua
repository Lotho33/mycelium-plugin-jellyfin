-- Run: scripts/test.sh
plugintest.route("/Users$", mycelium.json.stringify({ { Id = "u1", Policy = { IsAdministrator = true } } }))
plugintest.route("/Users/u1/Items/abc", mycelium.json.stringify({
  Id = "abc", Container = "mkv",
  MediaSources = { {
    Id = "ms1", Container = "matroska,webm",
    MediaStreams = {
      { Type = "Video", Index = 0, Codec = "hevc" },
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

-- Originale (lingua dell'audio predefinito) + una conversione per lingua,
-- senza codec e senza il commento.
local s = get_streams({ media_id = "abc" })
check(#s == 3, "originale + 2 lingue, non " .. #s)
check(s[1].id == "abc:jf" and s[1].label == "Originale · Inglese", "originale: " .. s[1].label)
check(s[1].quality == "Qualità piena · EN, IT", "lingue del file nella qualità: " .. s[1].quality)
check(s[2].id == "abc:jfhls:a1" and s[2].label == "Convertito · Inglese", "predefinita per prima: " .. s[2].label)
check(s[3].id == "abc:jfhls:a2" and s[3].label == "Convertito · Italiano", "italiano: " .. s[3].label)
for _, x in ipairs(s) do
  check(not x.label:find("DTS") and not x.label:find("AC3") and not x.label:find("Commento"), "niente codec: " .. x.label)
end

-- Audio italiano: forzati italiani predefiniti, PGS escluso, italiano prima.
local r = resolve_stream({ stream_id = "abc:jfhls:a2" })
check(r.proxy == true, "la conversione passa dal proxy")
check(r.url:find("AudioStreamIndex=2", 1, true) and r.url:find("MediaSourceId=ms1", 1, true), "audio scelto")
check(#r.subtitles == 3, "3 sottotitoli testuali, non " .. #r.subtitles)
check(r.subtitles[1].name == "Italiano" and r.subtitles[2].name == "Italiano (forzati)", "ordine: " .. r.subtitles[1].name .. ", " .. r.subtitles[2].name)
check(r.subtitles[2].default == true and not r.subtitles[1].default, "forzati predefiniti con l'audio italiano")
check(r.subtitles[1].lang == "it" and r.subtitles[1].url:find("/Videos/abc/ms1/Subtitles/6/0/Stream.srt", 1, true), "url sottotitoli")

-- Audio inglese: sottotitoli italiani normali predefiniti.
r = resolve_stream({ stream_id = "abc:jfhls:a1" })
check(r.subtitles[1].default == true and r.subtitles[1].name == "Italiano", "italiani con audio straniero")

-- Id delle versioni precedenti e file originale.
r = resolve_stream({ stream_id = "abc:jfhls" })
check(r.url:find("master.m3u8", 1, true) and not r.url:find("AudioStreamIndex", 1, true), "vecchio id: audio predefinito")
r = resolve_stream({ stream_id = "abc:jf" })
check(r.url:find("/Videos/abc/stream.mkv?static=true", 1, true) and not r.proxy, "file originale diretto")
check(jf_item_id("abc:jfhls:a2") == "abc" and jf_item_id("abc:jf") == "abc", "id dell'item dallo stream")

-- Una sola lingua: originale senza elenco lingue, una conversione.
plugintest.route("/Users/u1/Items/one", mycelium.json.stringify({
  Id = "one", MediaSources = { { Id = "m", Container = "mp4", MediaStreams = {
    { Type = "Audio", Index = 1, Language = "ita", Codec = "aac", IsDefault = true } } } },
}))
s = get_streams({ media_id = "one" })
check(#s == 2 and s[1].label == "Originale · Italiano" and s[1].quality == "Qualità piena", "una lingua: " .. s[1].label .. " / " .. s[1].quality)

-- Server giù: errore leggibile, non una lista vuota.
plugintest.route("/Users/u1/Items/down", { status = 502, body = "" })
local none, err = get_streams({ media_id = "down" })
check(none == nil and type(err) == "string" and err ~= "", "errore se Jellyfin non risponde")
