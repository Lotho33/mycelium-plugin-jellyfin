-- streams.lua — sorgenti e resolve del plugin jellyfin
--
-- id degli stream:
--   <item>:jf            file originale, nessuna conversione (direct play)
--   <item>:jfhls:a<N>    conversione HLS di Jellyfin con la traccia audio
--                        di indice N (MediaStreams[].Index)
--   <item>:jfhls         come sopra con l'audio predefinito (id delle
--                        versioni ≤ 1.0.5, ancora nei Continua a guardare)
--
-- Perché una conversione per lingua: sulle TV/telefoni Android Pileus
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

-- Sorgenti di un titolo:
--   1. "Originale · <lingua dell'audio predefinito>": il file com'è, qualità
--      piena. Le altre lingue del file stanno nel campo qualità
--      ("Qualità piena · ITA, ENG"), non nell'etichetta: Pileus sceglie da
--      solo la prima sorgente la cui etichetta è nella lingua preferita del
--      profilo, e un "Originale · Inglese, Italiano" verrebbe preso per
--      italiano anche se parte in inglese.
--   2. "Convertito · <lingua>": una conversione HLS di Jellyfin per ogni
--      lingua audio (non per ogni traccia: i commenti e i doppioni della
--      stessa lingua restano fuori). Serve per cambiare lingua dove il
--      player non lo sa fare sul file intero e per i dispositivi che non
--      decodificano il video originale.
-- Niente codec nelle etichette: non aiutano a scegliere.

-- Tracce da proporre: una per lingua, nell'ordine predefinita → indice.
-- Per ogni lingua vince la traccia predefinita, poi una che non sia un
-- commento, poi quella con l'indice più basso.
local function is_commentary(s)
  local t = string.lower(s.Title or "")
  return t:find("comment", 1, true) or t:find("director", 1, true) or t:find("regist", 1, true)
end

local function language_tracks(tracks)
  table.sort(tracks, function(a, b)
    if (a.IsDefault == true) ~= (b.IsDefault == true) then return a.IsDefault == true end
    return a.Index < b.Index
  end)
  local by_lang, order = {}, {}
  for _, s in ipairs(tracks) do
    local lang = string.lower(s.Language or "")
    if lang == "" or lang == "und" then lang = "und:" .. s.Index end
    local cur = by_lang[lang]
    if not cur then
      by_lang[lang] = s
      order[#order + 1] = lang
    elseif is_commentary(cur) and not is_commentary(s) and cur.IsDefault ~= true then
      by_lang[lang] = s
    end
  end
  local out = {}
  for _, l in ipairs(order) do out[#out + 1] = by_lang[l] end
  return out
end

local function short_lang(s, n)
  local code = string.lower(s.Language or "")
  if code == "" or code == "und" then return "Audio " .. n end
  local iso1 = lang_iso1(code)
  return string.upper(iso1 ~= "" and iso1 or code)
end

function get_streams(args)
  local media_id = jf_item_id(args.media_id)
  if media_id == "" then return {} end
  local ms = jf_media(media_id)
  if not ms then return nil, "Jellyfin non risponde: titolo non disponibile" end
  local langs = language_tracks(audio_tracks(ms))

  local whole = "Originale"
  local first = langs[1] and lang_name(langs[1].Language, nil)
  if first then whole = whole .. " · " .. first end
  local quality = "Qualità piena"
  if #langs > 1 then
    local codes = {}
    for n, s in ipairs(langs) do codes[#codes + 1] = short_lang(s, n) end
    quality = quality .. " · " .. table.concat(codes, ", ")
  end
  local out = { { id = media_id .. ":jf", label = whole, quality = quality, is_live = false } }

  if #langs == 0 then
    out[#out + 1] = { id = media_id .. ":jfhls", label = "Convertito", quality = "1080p", is_live = false }
    return out
  end
  local seen = {}
  for n, s in ipairs(langs) do
    local label = "Convertito · " .. lang_name(s.Language, "Audio " .. n)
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
