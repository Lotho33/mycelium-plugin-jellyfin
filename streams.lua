-- streams.lua — sorgenti e resolve del plugin jellyfin
--
-- Una sorgente per lingua audio del file ("Italiano", "Inglese"), tutte in
-- qualità originale: Jellyfin rimpacchetta il file in HLS copiando video e
-- audio (nessuna ricodifica se il dispositivo li legge: HEVC/H.264, AAC/AC3/
-- E-AC3/MP3) con la sola traccia audio scelta. Se un codec non è tra
-- quelli, Jellyfin converte da sé solo quello.
--
-- Perché HLS e non il file intero: su Android Pileus cambia audio solo fra le
-- tracce di una playlist HLS, e con un file intero il seek dipende da come il
-- reverse proxy davanti a Jellyfin tratta le richieste Range (nginx con
-- proxy_buffering acceso non risponde più a metà file). Con HLS il player
-- chiede segmenti piccoli e Jellyfin riparte dal punto giusto.
--
-- Lo stream va diretto a Jellyfin, non dal proxy di mycelium: il server è
-- sulla rete di casa e il relay di mycelium (cobweb) rifiuta per sicurezza
-- gli indirizzi privati. I sottotitoli testuali del file li mette Jellyfin
-- nella playlist (SubtitleMethod=Hls).
--
-- id degli stream:
--   <item>:jfhls:a<N>    HLS con la traccia audio di indice N
--   <item>:jfhls, <item>:jf   id delle versioni precedenti (Continua a
--                        guardare): HLS con l'audio predefinito

-- Nomi delle lingue (codici ISO 639-2 usati da Jellyfin). I nomi italiani
-- servono anche alla scelta automatica di Pileus, che riconosce la lingua
-- dall'etichetta ("Italiano", "Inglese"…).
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

-- jf_media(item_id) → MediaSource principale (con MediaStreams) | nil.
-- In cache 10 minuti: get_streams e resolve lo chiedono a pochi secondi.
local function jf_media(item_id)
  local key = "jf:media:v2:" .. item_id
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
    if s.Type == "Video" and not slim.Video then
      slim.Video = { Width = s.Width, Height = s.Height, VideoRangeType = s.VideoRangeType,
        VideoRange = s.VideoRange, Codec = s.Codec }
    elseif s.Type == "Audio" or s.Type == "Subtitle" then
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

-- "2160p HDR", "1080p": dalla larghezza, così un 1920×800 (2.40:1) resta
-- 1080p e non diventa "800p".
local function video_quality(ms)
  local v = ms and ms.Video
  if type(v) ~= "table" then return "Qualità originale" end
  local w, h = tonumber(v.Width) or 0, tonumber(v.Height) or 0
  local res
  if w >= 3200 or h >= 1800 then res = "2160p"
  elseif w >= 1800 or h >= 1000 then res = "1080p"
  elseif w >= 1200 or h >= 700 then res = "720p"
  elseif h > 0 then res = h .. "p" end
  if not res then return "Qualità originale" end
  local range = tostring(v.VideoRangeType or v.VideoRange or "")
  if range:find("DOVI", 1, true) then res = res .. " Dolby Vision"
  elseif range == "HDR10Plus" then res = res .. " HDR10+"
  elseif range == "HDR10" or range == "HDR" or range == "HLG" then res = res .. " " .. (range == "HLG" and "HLG" or "HDR") end
  return res
end

-- Altezza "nominale" del video (2160/1080/720…) dalla larghezza, come
-- video_quality.
local function nominal_height(v)
  local w, h = tonumber(v.Width) or 0, tonumber(v.Height) or 0
  if w >= 3200 or h >= 1800 then return 2160 end
  if w >= 1800 or h >= 1000 then return 1080 end
  if w >= 1200 or h >= 700 then return 720 end
  return h
end

local function is_hdr(v)
  local r = tostring(v.VideoRangeType or v.VideoRange or "")
  return r ~= "" and r ~= "SDR" and r ~= "Unknown"
end

-- stream_plan(ms) → come chiedere il video a Jellyfin per QUESTO dispositivo:
--   { bitrate, codecs, ranges, max_height, channels, note }
-- In casa, a un dispositivo che dice cosa sa riprodurre (jf_caps), il file
-- va copiato solo se lo regge: HDR solo su schermi HDR, HEVC solo con il
-- decoder hardware, mai più alto dello schermo. Altrimenti Jellyfin lo
-- ricodifica su misura (tone mapping HDR→SDR, scala, H.264). Fuori casa in
-- più il tetto di bitrate. note: cosa cambia rispetto al file, per
-- l'etichetta ("" = copiato com'è).
function stream_plan(ms)
  local v = type(ms) == "table" and type(ms.Video) == "table" and ms.Video or {}
  local caps = jf_caps()
  local limit = jf_remote_max_bps()
  if limit == 0 then limit = jf_home_max_bps() end
  local plan = {
    bitrate = limit > 0 and limit or MAX_BITRATE,
    codecs = limit > 0 and "h264,hevc" or "hevc,h264",
    ranges = "SDR,HDR10,HDR10Plus,HLG,DOVIWithHDR10,DOVIWithHLG,DOVIWithSDR",
    max_height = nil,
    channels = limit > 0 and 2 or 6,
    audio = "aac,ac3,eac3,mp3",
  }
  local changes = {}
  if caps then
    local src_h = nominal_height(v)
    local cap_h = tonumber(caps.max_height) or 0
    if cap_h > 0 then
      plan.max_height = cap_h
      if src_h > cap_h + 100 then changes[#changes + 1] = (cap_h >= 2000 and "2160p" or cap_h >= 1000 and "1080p" or cap_h .. "p") end
    end
    if not caps.hevc then
      plan.codecs = "h264"
      if string.lower(tostring(v.Codec or "")) == "hevc" and #changes == 0 then changes[#changes + 1] = "H.264" end
    end
    -- Audio: solo i codec che il dispositivo dichiara; un audio fuori lista
    -- Jellyfin lo converte nel primo (AAC), il video resta com'è.
    if type(caps.audio) == "string" and caps.audio ~= "" then
      local ok = {}
      for name in caps.audio:gmatch("[^,]+") do ok[name] = true end
      local list = { "aac" }
      for _, name in ipairs({ "ac3", "eac3", "mp3" }) do
        if ok[name] then list[#list + 1] = name end
      end
      plan.audio = table.concat(list, ",")
    end
    if not caps.hdr then
      plan.ranges = "SDR"
      if is_hdr(v) then changes[#changes + 1] = "SDR" end
    end
  end
  local note = ""
  if #changes > 0 then
    note = "per questo schermo " .. table.concat(changes, " ")
    -- Ricodifica su misura senza un tetto: un bitrate da Blu-ray per la
    -- risoluzione d'arrivo, non i 200 Mbit/s pensati per la copia.
    if limit == 0 then
      local out_h = nominal_height(v)
      local cap_h = tonumber(caps.max_height) or 0
      if cap_h > 0 and cap_h < out_h then out_h = cap_h end
      plan.bitrate = out_h >= 2000 and 40000000 or out_h >= 1000 and 20000000 or 8000000
    end
  end
  if limit > 0 then
    local where = jf_client_remote() and "fuori casa " or ""
    note = (note ~= "" and note .. " · " or "") .. string.format("%smax %g Mbit/s", where, limit / 1000000)
  end
  plan.note = note
  return plan
end

local function audio_tracks(ms)
  local out = {}
  for _, s in ipairs(ms and ms.MediaStreams or {}) do
    if s.Type == "Audio" and s.Index then out[#out + 1] = s end
  end
  return out
end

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

function get_streams(args)
  local media_id = jf_item_id(args.media_id)
  if media_id == "" then return {} end
  local ms = jf_media(media_id)
  if not ms then return nil, "Jellyfin non risponde: titolo non disponibile" end
  local langs = language_tracks(audio_tracks(ms))
  if #langs == 0 then
    return { { id = media_id .. ":jfhls", label = "Originale", quality = video_quality(ms), is_live = false } }
  end
  local quality = video_quality(ms)
  local note = stream_plan(ms).note
  if note ~= "" then quality = quality .. " · " .. note end
  local out, seen = {}, {}
  for n, s in ipairs(langs) do
    local label = lang_name(s.Language, "Audio " .. n)
    if seen[label] then label = label .. " (" .. n .. ")" end
    seen[label] = true
    out[#out + 1] = {
      id = string.format("%s:jfhls:a%d", media_id, s.Index),
      label = label, quality = quality, is_live = false,
    }
  end
  return out
end

-- Sottotitolo predefinito (indice Jellyfin) per l'audio scelto: con l'audio
-- italiano i forzati italiani (traducono le parti in altra lingua), con un
-- audio straniero i sottotitoli italiani normali. Solo testuali: quelli a
-- immagine (PGS/VobSub) Jellyfin li dovrebbe imprimere nel video.
local function default_subtitle(ms, audio_lang)
  local want_forced = audio_lang == "ita"
  local best
  for _, s in ipairs(ms and ms.MediaStreams or {}) do
    if s.Type == "Subtitle" and s.IsTextSubtitleStream and s.Index
        and string.lower(s.Language or "") == "ita" and (s.IsForced == true) == want_forced then
      if not best or (s.IsDefault and not best.IsDefault) or (s.IsDefault == best.IsDefault and s.Index < best.Index) then
        best = s
      end
    end
  end
  return best and best.Index or nil
end

-- Tetto del bitrate chiesto a Jellyfin: sopra qualunque Blu-ray UHD, quindi
-- il file viene sempre copiato e mai ridotto.
MAX_BITRATE = 200000000

local function hls_url(item_id, ms, audio_index, sub_index)
  -- Un id per sessione anche come DeviceId: Jellyfin ferma le conversioni
  -- precedenti dello stesso dispositivo, e due persone sullo stesso titolo
  -- non devono interrompersi a vicenda.
  local session = string.format("pileus-%s-%d-%d", item_id, os.time(), math.random(100000, 999999))
  -- Cosa chiedere a Jellyfin per questo dispositivo (stream_plan): con un
  -- tetto di bitrate un file sotto il tetto resta copiato, uno sopra viene
  -- ricodificato in H.264 (primo della lista) con audio stereo.
  local plan = stream_plan(ms)
  local url = string.format(
    "%s/Videos/%s/master.m3u8?ApiKey=%s&MediaSourceId=%s&DeviceId=%s&PlaySessionId=%s"
      .. "&VideoCodec=" .. plan.codecs .. "&AudioCodec=" .. plan.audio
      .. "&AllowVideoStreamCopy=true&AllowAudioStreamCopy=true"
      -- Senza un bitrate Jellyfin ne assume uno minimo: dichiarava 256 kbit/s
      -- e, quando doveva convertire, scalava un 4K a 416×234.
      .. "&VideoBitrate=" .. plan.bitrate .. "&MaxStreamingBitrate=" .. plan.bitrate
      .. "&TranscodingMaxAudioChannels=" .. plan.channels
      -- HDR copiato com'è: senza, Jellyfin converte ogni HDR in SDR (tone
      -- mapping), il lavoro più pesante che possa fare.
      .. "&hevc-videorangetype=" .. plan.ranges
      -- Profilo H.264 dichiarato nella playlist: senza, Jellyfin scrive
      -- Baseline (avc1.424029) anche per quello che la GPU codifica in High,
      -- e il lettore di Vega scarta la variante (Shaka 4032).
      .. "&h264-profile=high,main"
      .. "&SegmentContainer=mp4&BreakOnNonKeyFrames=false&SubtitleMethod=Hls",
    jf_play_base(), item_id, jf_key(), (ms and ms.Id) or item_id, session, session)
  if plan.max_height then url = url .. "&MaxHeight=" .. math.floor(plan.max_height) end
  if audio_index then url = url .. "&AudioStreamIndex=" .. audio_index end
  if sub_index then url = url .. "&SubtitleStreamIndex=" .. sub_index end
  return url
end

function resolve_stream(args)
  local stream_id = args.stream_id or ""
  local item_id, rest = stream_id:match("^(.-):jfhls(.*)$")
  if not item_id then item_id, rest = stream_id:match("^(.-):jf$"), "" end
  if not item_id or item_id == "" then return nil end
  local ms = jf_media(item_id)
  if not ms then return nil, "Jellyfin non risponde: titolo non disponibile" end
  local audio_index = tonumber((rest or ""):match("^:a(%d+)$") or "")
  local audio_lang = ""
  for _, s in ipairs(audio_tracks(ms)) do
    if (audio_index and s.Index == audio_index) or (not audio_index and s.IsDefault) then
      audio_lang = string.lower(s.Language or "")
    end
  end
  return {
    url = hls_url(item_id, ms, audio_index, default_subtitle(ms, audio_lang)),
    is_live = false,
  }
end
