-- browse.lua — libreria → show → stagione → episodi

local FIELDS = "Overview,Genres,CommunityRating,ProductionYear,BackdropImageTags,OfficialRating,ChildCount"
PAGE_SIZE = 25

function jf_libraries()
  local data, err = jf_json(string.format("/Users/%s/Views", jf_user_id()))
  if not data then return nil, err end
  -- Solo film e serie: stesso ambito contenuti (VOD) del resto di mycelium,
  -- musica/altre collezioni Jellyfin restano fuori.
  local libs = {}
  for _, v in ipairs(type(data.Items) == "table" and data.Items or {}) do
    if v.CollectionType == "movies" or v.CollectionType == "tvshows" then
      table.insert(libs, { id = v.Id, title = v.Name })
    end
  end
  return libs
end

function jf_library_items(lib_id, page)
  local start = (page - 1) * PAGE_SIZE
  return jf_items(string.format(
    "/Users/%s/Items?ParentId=%s&Recursive=false&SortBy=SortName&IncludeItemTypes=Movie,Series&Fields=%s&StartIndex=%d&Limit=%d",
    jf_user_id(), lib_id, FIELDS, start, PAGE_SIZE), start)
end

function jf_seasons(series_id)
  local data, err = jf_json(string.format("/Shows/%s/Seasons?userId=%s&Fields=Overview,ProductionYear,ChildCount", series_id, jf_user_id()))
  if not data then return nil, err end
  local items = {}
  for _, it in ipairs(type(data.Items) == "table" and data.Items or {}) do
    local m = map_item(it)
    if m then table.insert(items, m) end
  end
  return items
end

function jf_episodes(series_id, season_id)
  local data, err = jf_json(string.format("/Shows/%s/Episodes?seasonId=%s&userId=%s&Fields=Overview", series_id, season_id, jf_user_id()))
  if not data then return nil, err end
  local items = {}
  for _, it in ipairs(type(data.Items) == "table" and data.Items or {}) do
    local m = map_item(it)
    if m then table.insert(items, m) end
  end
  return items
end
