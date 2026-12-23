-- http.lua — header factory, config e utente corrente per il plugin jellyfin

function jf_base()
  local url = mycelium.context.get_global_setting("jellyfin_url") or ""
  -- Rimuove uno slash finale, se presente: evita "//" quando componiamo i path sotto.
  return (string.gsub(url, "/+$", ""))
end

-- jf_client_remote() → true se il dispositivo di questa chiamata è fuori
-- casa (raggiunge mycelium dalla tailnet). Con un core che non lo sa dire,
-- sempre false: tutto come in casa.
function jf_client_remote()
  local f = mycelium.context.client_remote
  return type(f) == "function" and f() == true
end

-- jf_play_base() → indirizzo di Jellyfin da dare al player: quello da fuori
-- casa (impostazione jellyfin_remote_url) se il dispositivo è fuori casa e
-- l'indirizzo c'è, altrimenti quello di casa. Le chiamate API del plugin e
-- le copertine partono dal server e usano sempre jf_base().
function jf_play_base()
  if jf_client_remote() then
    local remote = mycelium.context.get_global_setting("jellyfin_remote_url") or ""
    remote = string.gsub(remote, "%s+", "")
    remote = string.gsub(remote, "/+$", "")
    if remote ~= "" then return remote end
  end
  return jf_base()
end

-- Impostazione in Mbit/s → bit/s; "" = predefinito, <= 0 = nessun tetto.
local function setting_bps(key, default_mbps)
  local raw = mycelium.context.get_global_setting(key) or ""
  local mbps = raw == "" and default_mbps or tonumber((raw:gsub(",", ".")))
  if not mbps or mbps <= 0 then return 0 end
  return math.floor(mbps * 1000000)
end

-- jf_remote_max_bps() → bitrate massimo per un dispositivo fuori casa, 0 se
-- nessun limite (in casa, o impostazione a 0).
function jf_remote_max_bps()
  if not jf_client_remote() then return 0 end
  return setting_bps("remote_max_mbps", 8)
end

-- jf_home_max_bps() → tetto in casa per i dispositivi che non dicono cosa
-- sanno riprodurre (jf_caps() nil); 0 = qualità originale.
function jf_home_max_bps()
  if jf_client_remote() or jf_caps() then return 0 end
  return setting_bps("home_max_mbps", 0)
end

-- jf_caps() → { hdr, hevc, max_height } del dispositivo, nil se non lo dice
-- (app vecchie, core senza client_caps).
function jf_caps()
  local f = mycelium.context.client_caps
  if type(f) ~= "function" then return nil end
  local c = f()
  return type(c) == "table" and c or nil
end

function jf_key()
  return mycelium.context.get_global_setting("jellyfin_api_key")
end

function jf_url_encode(s)
  return (s:gsub(" ", "%%20"):gsub("[^%w%%%-_%.~]", function(c)
    return string.format("%%%02X", string.byte(c))
  end))
end

-- Authorization "MediaBrowser Token=…" è il formato attuale: dalla 10.11
-- Jellyfin spegne di default quelli legacy (X-Emby-Token, ?api_key=) e
-- risponde 401. X-Emby-Token resta per i server più vecchi; insieme non
-- danno fastidio (verificato su 12.4).
function jf_headers()
  local key = jf_key() or ""
  return {
    ["Authorization"] = 'MediaBrowser Token="' .. key .. '"',
    ["X-Emby-Token"]  = key,
    ["Accept"]        = "application/json",
  }
end

-- jf_json(path) → dati | nil, messaggio. path relativo al server
-- ("/Users/…"). Il messaggio è quello da restituire a Pileus: una lista
-- vuota direbbe "non c'è niente" anche quando il server non risponde.
function jf_json(path)
  local base = jf_base()
  if base == "" then return nil, "Jellyfin: URL del server non configurato" end
  if path:find("[Uu]ser[Ii]d=&") or path:find("[Uu]ser[Ii]d=$") or path:find("/Users//", 1, true) then
    return nil, "Jellyfin: nessun utente leggibile con questa API key"
  end
  local resp = mycelium.network.get(base .. path, jf_headers())
  local code = resp.status_code or 0
  if code == 401 or code == 403 then return nil, "Jellyfin: API key rifiutata dal server" end
  if code ~= 200 then return nil, "Jellyfin non risponde (status " .. tostring(code) .. ")" end
  local data, err = mycelium.json.parse(resp.body)
  if err or type(data) ~= "table" then return nil, "Jellyfin: risposta non valida" end
  return data
end

-- jf_items(path) → { items, has_more } | nil, messaggio, per le liste
-- paginate di /Items (TotalRecordCount + StartIndex).
function jf_items(path, start)
  local data, err = jf_json(path)
  if not data then return nil, err end
  local items = {}
  for _, it in ipairs(type(data.Items) == "table" and data.Items or {}) do
    local m = map_item(it)
    if m then items[#items + 1] = m end
  end
  local total = tonumber(data.TotalRecordCount) or 0
  return { items = items, has_more = #items > 0 and (start + #(data.Items or {})) < total }
end

-- jf_user_id()
-- Le API di navigazione Jellyfin sono scoped a un utente (/Users/{id}/Items) —
-- con una API key server-wide non c'è un utente "corrente" implicito. Qui si
-- prende il primo utente amministratore (o il primo in assoluto se nessuno è
-- admin) e lo si cachia: sufficiente per un server personale a singolo
-- utente, che è il caso d'uso di questo plugin.
function jf_user_id()
  local cached, found = mycelium.cache.get("jf:user_id")
  if found and cached ~= "" then return cached end

  local resp = mycelium.network.get(jf_base() .. "/Users", jf_headers())
  if resp.status_code ~= 200 then
    mycelium.log("[jellyfin] /Users fallita status=" .. tostring(resp.status_code))
    return ""
  end
  local users, err = mycelium.json.parse(resp.body)
  if err or type(users) ~= "table" or #users == 0 then return "" end

  local chosen = users[1].Id
  for _, u in ipairs(users) do
    if u.Policy and u.Policy.IsAdministrator then
      chosen = u.Id
      break
    end
  end
  mycelium.cache.set("jf:user_id", chosen, 86400)
  return chosen
end
