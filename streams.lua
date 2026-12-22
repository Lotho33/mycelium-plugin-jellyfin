-- streams.lua — sorgenti e resolve del plugin jellyfin
--
-- id degli stream:
--   <item>:jf            file intero, nessuna conversione (direct play)
--   <item>:jfhls:a<N>    conversione HLS di Jellyfin con la traccia audio
--                        di indice N (MediaStreams[].Index)
--   <item>:jfhls         come sopra con l'audio predefinito (id delle
--                        versioni ≤ 1.0.5, ancora nei Continua a guardare)
--
-- Perché una sorgente per traccia audio: sulle TV/telefoni Android il player
-- sceglie audio e sottotitoli solo fra le tracce della playlist HLS. Il file
-- intero non ne espone nessuna, e la conversione di Jellyfin porta una sola
-- traccia audio: l'unico modo di scegliere la lingua è chiederla a Jellyfin
-- (AudioStreamIndex). I sottotitoli testuali del file li aggiunge il proxy
-- di mycelium come tracce vere della playlist (`subtitles` + `proxy = true`,
-- perché il plugin è direct_stream).

local PROGRESSIVE_EXT = { mp4 = true, mkv = true, webm = true, mov = true, avi = true, m4v = true }

-- Nomi delle lingue (codici ISO 639-2 usati da Jellyfin) e codice ISO 639-1
-- per i sottotitoli. I nomi italiani servono anche alla scelta automatica di
-- Pileus, che riconosce la lingua dall'etichetta ("Italiano", "Inglese"…).
local LANGS = {
  ita = { "Italiano", "it" },   eng = { "Inglese", "en" },
  jpn = { "Giapponese", "ja" }, fre = { "Francese", "fr" }, fra = { "Francese", "fr" },
  ger = { "Tedesco", "de" },    deu = { "Tedesco", "de" },  spa = { "Spagnolo", "es" },
  por = { "Portoghese", "pt" }, rus = { "Russo", "ru" },    kor = { "Coreano", "ko" },
  chi = { "Cinese", "zh" },     zho = { "Cinese", "zh" },   dut = { "Olandese", "nl" },
  nld = { "Olandese", "nl" },   pol = { "Polacco", "pl" },  swe = { "Svedese", "sv" },
  hin = { "Hindi", "hi" },      ara = { "Arabo", "ar" },    tur = { "Turco", "tr" },
}

local CODECS = {
  ac3 = "AC3", eac3 = "E-AC3", dts = "DTS", truehd = "TrueHD", aac = "AAC",
  mp3 = "MP3", flac = "FLAC", opus = "Opus", vorbis = "Vorbis", pcm_s16le = "PCM",
}

local function lang_name(code, fallback)
  local l = LANGS[string.lower(code or "")]
  return l and l[1] or fallback
end

local function lang_iso1(code)
  local l = LANGS[string.lower(code or "")]
  return l and l[2] or ""
end

-- jf_media(item_id) → MediaSource principale (con MediaStreams) | nil.
-- In cache 10 minuti: get_streams e resolve lo chiedono a pochi secondi.
local function jf_media(item_id)
  local key = "jf:media:" .. item_id
  local cached, found = mycelium.cache.get(key)
  if found and cached ~= "" then
    local t = mycelium.json.parse(cached)
    if type(t) == "table" then return t end
  end
  local url = string.format("%s/Users/%s/Items/%s?Fields=MediaSources", jf_base(), jf_user_id(), item_id)
  local resp = mycelium.network.get(url, jf_headers())
  if resp.status_code ~= 200 then return nil end
  local data, err = mycelium.json.parse(resp.body)
  if err or type(data) ~= "table" then return nil end
  local ms = type(data.MediaSources) == "table" and data.MediaSources[1] or nil
  if type(ms) ~= "table" then
    ms = { Id = item_id, Container = data.Container or "", MediaStreams = {} }
  end
  local slim = { Id = ms.Id or item_id, Container = ms.Container or data.Container or "", MediaStreams = {} }
  for _, s in ipairs(type(ms.MediaStreams) == "table" and ms.MediaStreams or {}) do
    if s.Type == "Audio" or s.Type == "Subtitle" then
      slim.MediaStreams[#slim.MediaStreams + 1] = {
        Type = s.Type, Index = s.Index, Language = s.Language, Title = s.Title,
        Codec = s.Codec, Channels = s.Channels, ChannelLayout = s.ChannelLayout,
        IsDefault = s.IsDefault, IsForced = s.IsForced,
        IsTextSubtitleStream = s.IsTextSubtitleStream,
      }
    end
  end
  mycelium.cache.set(key, mycelium.json.stringify(slim), 600)
  return slim
end

local function audio_tracks(ms)
  local out = {}
  for _, s in ipairs(ms and ms.MediaStreams or {}) do
    if s.Type == "Audio" and s.Index then out[#out + 1] = s end
  end
  return out
end

-- "Italiano · AC3 5.1", "Inglese · DTS 5.1 · Commento"
local function audio_label(s, n)
  local parts = { lang_name(s.Language, "Audio " .. n) }
  local codec = CODECS[string.lower(s.Codec or "")] or string.upper(s.Codec or "")
  local layout = s.ChannelLayout or ""
  if layout == "" and tonumber(s.Channels) then
    local ch = tonumber(s.Channels)
    layout = ch == 6 and "5.1" or (ch == 8 and "7.1" or (ch == 2 and "stereo" or (ch == 1 and "mono" or tostring(ch) .. "ch")))
  end
  local tech = (codec .. " " .. layout):gsub("^%s+", ""):gsub("%s+$", "")
  if tech ~= "" then parts[#parts + 1] = tech end
  local title = s.Title or ""
  -- Il titolo della traccia solo se dice qualcosa in più (commento, AD…).
  if title ~= "" and not title:lower():find((s.Language or "~~"):lower(), 1, true)
      and not title:lower():find(codec:lower(), 1, true) and #title <= 30 then
    parts[#parts + 1] = title
  end
  return table.concat(parts, " · ")
end

-- Il file intero porta nell'etichetta la lingua del suo audio predefinito
-- ("File intero · Italiano"): Pileus sceglie da solo la prima sorgente nella
-- lingua preferita del profilo, quindi un file già in italiano parte in
-- qualità piena e uno in inglese passa alla conversione con l'audio italiano.
function get_streams(args)
  local media_id = jf_item_id(args.media_id)
  local tracks = audio_tracks(jf_media(media_id))
  -- La traccia predefinita del file per prima, poi le altre nel loro ordine.
  table.sort(tracks, function(a, b)
    if (a.IsDefault == true) ~= (b.IsDefault == true) then return a.IsDefault == true end
    return a.Index < b.Index
  end)
  local whole = "File intero"
  local default_lang = tracks[1] and lang_name(tracks[1].Language, nil)
  if default_lang then whole = whole .. " · " .. default_lang end
  local out = {
    { id = media_id .. ":jf", label = whole, quality = "Qualità piena", is_live = false },
  }
  if #tracks == 0 then
    out[#out + 1] = { id = media_id .. ":jfhls", label = "Convertito", quality = "1080p", is_live = false }
    return out
  end
  local seen = {}
  for n, s in ipairs(tracks) do
    local label = audio_label(s, n)
    if seen[label] then label = label .. " (" .. n .. ")" end
    seen[label] = true
    out[#out + 1] = {
      id = string.format("%s:jfhls:a%d", media_id, s.Index),
      label = label, quality = "1080p", is_live = false,
    }
  end
  return out
end

-- Estensione per l'URL del file intero: Pileus sceglie la pipeline di
-- ExoPlayer dall'estensione e, senza una tra mp4/mkv/webm/mov/avi/m4v, lo
-- apre come HLS ("Source error" immediato). Con static=true Jellyfin serve
-- comunque il file originale, l'estensione fa solo da hint.
local function stream_ext(ms)
  for tok in string.gmatch(string.lower(ms and ms.Container or ""), "[^,%s]+") do
    if tok == "matroska" then tok = "mkv" end
    if PROGRESSIVE_EXT[tok] then return tok end
  end
  return "mkv"
end

-- Sottotitoli testuali del file (i PGS/VobSub sono immagini: non diventano
-- WebVTT), al massimo 4 — il limite del proxy. Prima l'italiano (normali,
-- poi forzati), poi la lingua dell'audio scelto, poi l'inglese, poi il resto.
-- Predefiniti: i forzati italiani con l'audio italiano (traducono le parti
-- in altra lingua), i normali italiani con un audio straniero.
local function subtitle_tracks(item_id, ms, audio_lang)
  local subs = {}
  for _, s in ipairs(ms and ms.MediaStreams or {}) do
    if s.Type == "Subtitle" and s.IsTextSubtitleStream and s.Index then subs[#subs + 1] = s end
  end
  local function rank(s)
    local l = string.lower(s.Language or "")
    local r = (l == "ita" and 0) or (l == audio_lang and 2) or ((l == "eng") and 4) or 6
    if s.IsForced then r = r + 1 end
    return r
  end
  table.sort(subs, function(a, b)
    local ra, rb = rank(a), rank(b)
    if ra ~= rb then return ra < rb end
    return a.Index < b.Index
  end)
  local italian_audio = audio_lang == "ita"
  local out, default_set = {}, false
  for i = 1, math.min(4, #subs) do
    local s = subs[i]
    local name = lang_name(s.Language, "Sottotitoli " .. i)
    if s.IsForced then name = name .. " (forzati)" end
    local is_ita = string.lower(s.Language or "") == "ita"
    local default = not default_set and is_ita and ((italian_audio and s.IsForced) or (not italian_audio and not s.IsForced))
    if default then default_set = true end
    out[#out + 1] = {
      url = string.format("%s/Videos/%s/%s/Subtitles/%d/0/Stream.srt?ApiKey=%s",
        jf_base(), item_id, ms.Id or item_id, s.Index, jf_key()),
      lang = lang_iso1(s.Language),
      name = name,
      default = default or nil,
    }
  end
  return out
end

-- Conversione HLS di Jellyfin: H.264 + AAC stereo, al massimo 1080p e
-- 10 Mbps (l'HDR viene convertito in SDR se il server ha il tone mapping).
-- Un file già H.264 viene solo rimpacchettato. L'URL finisce in .m3u8,
-- quindi ogni client lo apre come HLS.
local function hls_url(item_id, ms, audio_index)
  local session = string.format("pileus-%s-%d", item_id, os.time())
  local url = string.format(
    "%s/Videos/%s/master.m3u8?ApiKey=%s&MediaSourceId=%s&DeviceId=pileus&PlaySessionId=%s"
      .. "&VideoCodec=h264&AudioCodec=aac&MaxAudioChannels=2&TranscodingMaxAudioChannels=2"
      .. "&MaxWidth=1920&MaxHeight=1080&VideoBitrate=10000000&AudioBitrate=192000"
      .. "&SegmentContainer=ts&BreakOnNonKeyFrames=false",
    jf_base(), item_id, jf_key(), (ms and ms.Id) or item_id, session)
  if audio_index then url = url .. "&AudioStreamIndex=" .. audio_index end
  return url
end

function resolve_stream(args)
  local stream_id = args.stream_id or ""
  local item_id, rest = stream_id:match("^(.-):jfhls(.*)$")
  if item_id and item_id ~= "" then
    local ms = jf_media(item_id)
    local audio_index = tonumber(rest:match("^:a(%d+)$") or "")
    local audio_lang = ""
    for _, s in ipairs(audio_tracks(ms)) do
      if (audio_index and s.Index == audio_index) or (not audio_index and s.IsDefault) then
        audio_lang = string.lower(s.Language or "")
      end
    end
    return {
      url = hls_url(item_id, ms, audio_index),
      is_live = false,
      -- Il proxy inietta i sottotitoli nella playlist: il plugin è
      -- direct_stream, questa sorgente no.
      proxy = true,
      subtitles = subtitle_tracks(item_id, ms, audio_lang),
    }
  end

  item_id = stream_id:gsub(":jf$", "")
  if item_id == "" then return nil end
  return {
    url = string.format("%s/Videos/%s/stream.%s?static=true&ApiKey=%s",
      jf_base(), item_id, stream_ext(jf_media(item_id)), jf_key()),
    is_live = false,
  }
end
