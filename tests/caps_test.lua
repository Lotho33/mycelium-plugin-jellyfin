-- Run: scripts/test.sh
-- Copia dell'originale solo dove si può vedere: client_caps decide.
plugintest.route("/Users$", mycelium.json.stringify({ { Id = "u1", Policy = { IsAdministrator = true } } }))
plugintest.route("/Users/u1/Items/dune", mycelium.json.stringify({
  Id = "dune", MediaSources = { { Id = "ms", Container = "mkv", MediaStreams = {
    { Type = "Video", Index = 0, Codec = "hevc", Width = 3840, Height = 1600, VideoRangeType = "HDR10" },
    { Type = "Audio", Index = 1, Language = "ita", Codec = "eac3", IsDefault = true },
  } } },
}))
plugintest.route("/Users/u1/Items/sdr", mycelium.json.stringify({
  Id = "sdr", MediaSources = { { Id = "ms2", Container = "mkv", MediaStreams = {
    { Type = "Video", Index = 0, Codec = "h264", Width = 1920, Height = 800, VideoRangeType = "SDR" },
    { Type = "Audio", Index = 1, Language = "ita", Codec = "aac", IsDefault = true },
  } } },
}))

local caps, settings = nil, {}
mycelium.context.client_caps = function() return caps end
mycelium.context.client_remote = function() return false end
local orig = mycelium.context.get_global_setting
mycelium.context.get_global_setting = function(k)
  if settings[k] ~= nil then return settings[k] end
  return orig(k)
end
local function play(id)
  local s = get_streams({ media_id = id })
  return s[1], resolve_stream({ stream_id = s[1].id }).url
end
local function has(u, x) return u:find(x, 1, true) ~= nil end

-- TV 4K HDR con HEVC: originale copiato, nessuna nota.
caps = { hdr = true, hevc = true, max_height = 2160 }
local s, u = play("dune")
check(s.quality == "2160p HDR", "TV: " .. s.quality)
check(has(u, "VideoCodec=hevc,h264") and has(u, "VideoBitrate=200000000") and has(u, "hevc-videorangetype=SDR,HDR10"), "TV: copia")
check(has(u, "MaxHeight=2160"), "TV: altezza dello schermo")

-- PC: schermo SDR 1080p, HEVC sì: Jellyfin scala e converte in SDR.
caps = { hdr = false, hevc = true, max_height = 1080 }
s, u = play("dune")
check(s.quality == "2160p HDR · per questo schermo 1080p SDR", "PC: " .. s.quality)
check(has(u, "hevc-videorangetype=SDR&") and has(u, "MaxHeight=1080"), "PC: SDR e 1080p: " .. u)
check(has(u, "VideoBitrate=20000000&"), "PC: bitrate da 1080p, non 200 Mbit/s")
check(has(u, "h264-profile=high,main"), "H.264 dichiarato High, non Baseline")

-- Senza HEVC in hardware: H.264.
caps = { hdr = false, hevc = false, max_height = 1080 }
s, u = play("dune")
check(has(u, "VideoCodec=h264&"), "niente HEVC: H.264")
check(s.quality:find("1080p SDR", 1, true), "niente HEVC: " .. s.quality)

-- Un file SDR 1080p su quel PC: nessuna nota (copiato com'è).
caps = { hdr = false, hevc = true, max_height = 1080 }
s = play("sdr")
check(s.quality == "1080p", "SDR già adatto: " .. s.quality)

-- App vecchia (nessuna capacità): originale, salvo il tetto "in casa".
caps = nil
s, u = play("dune")
check(s.quality == "2160p HDR" and has(u, "VideoBitrate=200000000") and not has(u, "MaxHeight"), "senza caps: originale")
settings.home_max_mbps = "20"
s, u = play("dune")
check(s.quality == "2160p HDR · max 20 Mbit/s" and has(u, "VideoBitrate=20000000"), "tetto in casa: " .. s.quality)
-- Il tetto in casa non tocca i dispositivi che dicono cosa sanno fare.
caps = { hdr = true, hevc = true, max_height = 2160 }
s, u = play("dune")
check(has(u, "VideoBitrate=200000000"), "caps note: niente tetto in casa")

-- Fuori casa: tetto remoto più adattamento allo schermo.
mycelium.context.client_remote = function() return true end
caps = { hdr = false, hevc = true, max_height = 1080 }
s = play("dune")
check(s.quality == "2160p HDR · per questo schermo 1080p SDR · fuori casa max 8 Mbit/s", "fuori casa: " .. s.quality)

-- Audio: il dispositivo dice cosa decodifica; il resto Jellyfin lo converte in AAC.
mycelium.context.client_remote = function() return false end
caps = { hdr = false, hevc = true, max_height = 1080, audio = "aac,mp3" }
s, u = play("dune")
check(has(u, "AudioCodec=aac,mp3&"), "audio dichiarato: " .. u)
caps = { hdr = false, hevc = true, max_height = 1080, audio = "aac,ac3,eac3" }
s, u = play("dune")
check(has(u, "AudioCodec=aac,ac3,eac3&"), "AC3/E-AC3 dichiarati")
caps = { hdr = false, hevc = true, max_height = 1080 }
s, u = play("dune")
check(has(u, "AudioCodec=aac,ac3,eac3,mp3&"), "audio non dichiarato: tutti")
