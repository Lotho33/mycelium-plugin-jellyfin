-- http.lua — header factory, config e utente corrente per il plugin jellyfin

function jf_base()
  local url = mycelium.context.get_global_setting("jellyfin_url") or ""
  -- Rimuove uno slash finale, se presente: evita "//" quando componiamo i path sotto.
  return (string.gsub(url, "/+$", ""))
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
