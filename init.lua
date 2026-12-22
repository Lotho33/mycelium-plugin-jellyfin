-- jellyfin — Libreria personale da un server Jellyfin (API key, no scraping)
-- Richiede: jellyfin_url, jellyfin_api_key (global setting)

require("http")
require("catalog")
require("browse")
require("genres")
require("streams")

-- ─────────────────────────────────────────────────────────────────────────────
-- check_connection (task periodico)
-- ─────────────────────────────────────────────────────────────────────────────

function check_connection()
  local url = jf_base()
  if url == "" then
    mycelium.context.set_plugin_status("error", "jellyfin_url non configurato")
    error("[jellyfin] check_connection: url mancante")
  end
  if jf_key() == "" then
    mycelium.context.set_plugin_status("error", "jellyfin_api_key non configurata")
    error("[jellyfin] check_connection: api key mancante")
  end
  -- Endpoint pubblico: il server è raggiungibile?
  local resp = mycelium.network.get(url .. "/System/Info/Public", { ["Accept"] = "application/json" })
  if resp.status_code ~= 200 then
    mycelium.context.set_plugin_status("error", "server non raggiungibile (status=" .. tostring(resp.status_code) .. ")")
    error("[jellyfin] check_connection: server non raggiungibile")
  end
  -- Endpoint autenticato: la chiave è accettata?
  resp = mycelium.network.get(url .. "/System/Info", jf_headers())
  if resp.status_code == 401 or resp.status_code == 403 then
    mycelium.context.set_plugin_status("error", "API key rifiutata dal server (status=" .. tostring(resp.status_code) .. ")")
    error("[jellyfin] check_connection: API key rifiutata")
  end
  if resp.status_code ~= 200 then
    mycelium.context.set_plugin_status("error", "server non risponde alle API (status=" .. tostring(resp.status_code) .. ")")
    error("[jellyfin] check_connection: /System/Info status=" .. tostring(resp.status_code))
  end
  mycelium.context.set_plugin_status("ready", "")
end

-- ─────────────────────────────────────────────────────────────────────────────
-- get_catalog / browse
-- ─────────────────────────────────────────────────────────────────────────────

function get_catalog(args)
  local cid = args.catalog_id or "latest"

  if string.sub(cid, 1, 7) == "genre::" then
    return jf_genre_items(string.sub(cid, 8), args.page or 1)
  end
  if cid ~= "latest" then return {} end

  local uid = jf_user_id()
  local url = string.format(
    "%s/Users/%s/Items/Latest?Limit=25&Fields=Overview,Genres,CommunityRating,ProductionYear,BackdropImageTags,OfficialRating",
    jf_base(), uid)
  local resp = mycelium.network.get(url, jf_headers())
  if resp.status_code ~= 200 then return {} end
  local data, err = mycelium.json.parse(resp.body)
  if err or type(data) ~= "table" then return {} end

  local items = {}
  for _, it in ipairs(data) do
    local m = map_item(it)
    if m then table.insert(items, m) end
  end
  return items
end

function browse(args)
  local dir_id = args.directory_id or "__browser__"
  local page   = args.page or 1

  if dir_id == "__browser__" then
    local libs = {}
    for _, l in ipairs(jf_libraries()) do
      table.insert(libs, { id = "lib_" .. l.id, title = l.title, is_dir = true })
    end
    return libs
  elseif string.sub(dir_id, 1, 4) == "lib_" then
    local lib_id = string.sub(dir_id, 5)
    return jf_library_items(lib_id, page)
  end

  -- dir_id è un Id Jellyfin "grezzo": può essere una Series (→ stagioni) o
  -- una Season (→ episodi) — un fetch dell'item decide quale.
  local item = fetch_item(dir_id)
  if not item then return {} end
  if item.Type == "Series" then
    return jf_seasons(dir_id)
  elseif item.Type == "Season" then
    return jf_episodes(item.SeriesId, dir_id)
  end
  return {}
end

-- ─────────────────────────────────────────────────────────────────────────────
-- search_items
-- ─────────────────────────────────────────────────────────────────────────────

function search_items(args)
  local query = args.query or ""
  local page  = args.page or 1
  if query == "" then return {} end

  local uid = jf_user_id()
  local page_size = 25
  local start = (page - 1) * page_size
  local encoded = string.gsub(query, " ", "%%20")
  local url = string.format(
    "%s/Users/%s/Items?searchTerm=%s&Recursive=true&IncludeItemTypes=Movie,Series&Fields=Overview,Genres,CommunityRating,ProductionYear,BackdropImageTags,OfficialRating&StartIndex=%d&Limit=%d",
    jf_base(), uid, encoded, start, page_size)
  local resp = mycelium.network.get(url, jf_headers())
  if resp.status_code ~= 200 then return {} end
  local data, err = mycelium.json.parse(resp.body)
  if err or not data or not data.Items then return {} end

  local items = {}
  for _, it in ipairs(data.Items) do
    local m = map_item(it)
    if m then table.insert(items, m) end
  end
  local total = data.TotalRecordCount or #items
  return { items = items, has_more = (start + #items) < total }
end

-- ─────────────────────────────────────────────────────────────────────────────
-- get_details
-- ─────────────────────────────────────────────────────────────────────────────

-- jf_item_id(id) → id dell'item Jellyfin. Il continue watching di Pileus salva
-- e poi interroga l'id dello STREAM ("<id>:jf", "<id>:jfhls:a2"…, vedi streams.lua), non quello
-- dell'item: senza togliere il suffisso get_details cercava un item
-- inesistente e la riga ripresa restava senza logo né trama.
function jf_item_id(id)
  -- ":jf", ":jfhls", ":jfhls:a<N>" (vedi streams.lua); gli id Jellyfin non
  -- contengono ":".
  return (tostring(id or ""):gsub(":jf.*$", ""))
end

function get_details(args)
  local media_id = jf_item_id(args.media_id)
  if media_id == "" then return nil end

  local item = fetch_item(media_id)
  if not item then return nil end
  local mapped = map_item(item)
  if not mapped then return nil end

  if item.Type == "Series" then
    local seasons = jf_seasons(media_id)
    mapped.seasons = {}
    for _, s in ipairs(seasons) do
      table.insert(mapped.seasons, {
        number        = s.season_number,
        label         = s.title,
        directory_id  = s.id,
        id            = s.id,
        poster_url    = s.poster_url,
        year          = s.year,
        episode_count = 0,
        overview      = "",
        air_date      = "",
      })
    end
  end

  return mapped
end

-- get_streams / resolve_stream: streams.lua
