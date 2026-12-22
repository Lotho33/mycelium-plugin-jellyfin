-- Run: scripts/test.sh
-- has_more nella home e nella navigazione, errori leggibili, trailer.
plugintest.route("/Users$", mycelium.json.stringify({ { Id = "u1", Policy = { IsAdministrator = true } } }))
local function movies(n, from)
  local t = {}
  for i = 1, n do t[i] = { Id = "m" .. (from + i), Type = "Movie", Name = "Film " .. (from + i) } end
  return t
end

-- Genere: pagine da 25 su 30 titoli.
plugintest.route("Genres=Azione.*StartIndex=0&", mycelium.json.stringify({ Items = movies(25, 0), TotalRecordCount = 30 }))
plugintest.route("Genres=Azione.*StartIndex=25&", mycelium.json.stringify({ Items = movies(5, 25), TotalRecordCount = 30 }))
local p1 = get_catalog({ catalog_id = "genre::Azione", page = 1 })
check(#p1.items == 25 and p1.has_more == true, "genere p1: has_more true")
local p2 = get_catalog({ catalog_id = "genre::Azione", page = 2 })
check(#p2.items == 5 and p2.has_more == false, "genere p2: ultima pagina")

-- Aggiunti di recente: una pagina sola.
plugintest.route("/Items/Latest", mycelium.json.stringify(movies(3, 100)))
local l = get_catalog({ catalog_id = "latest", page = 1 })
check(#l.items == 3 and l.has_more == false, "latest: una pagina")
check(#get_catalog({ catalog_id = "latest", page = 2 }).items == 0, "latest p2 vuota")

-- Navigazione: librerie una pagina, titoli paginati.
plugintest.route("/Users/u1/Views", mycelium.json.stringify({ Items = {
  { Id = "L1", Name = "Film", CollectionType = "movies" },
  { Id = "L2", Name = "Musica", CollectionType = "music" },
} }))
local libs = browse({ directory_id = "__browser__", page = 1 })
check(#libs.items == 1 and libs.has_more == false, "librerie: solo film/serie, una pagina")
plugintest.route("ParentId=L1.*StartIndex=0&", mycelium.json.stringify({ Items = movies(25, 0), TotalRecordCount = 40 }))
local lp = browse({ directory_id = "lib_L1", page = 1 })
check(#lp.items == 25 and lp.has_more == true, "libreria p1: has_more true")

-- Stagioni ed episodi: una pagina, con il numero di episodi.
plugintest.route("/Users/u1/Items/S1$", mycelium.json.stringify({ Id = "S1", Type = "Series", Name = "Serie" }))
plugintest.route("/Shows/S1/Seasons", mycelium.json.stringify({ Items = {
  { Id = "SE1", Type = "Season", Name = "Stagione 1", IndexNumber = 1, SeriesId = "S1", ChildCount = 8 } } }))
local seas = browse({ directory_id = "S1", page = 1 })
check(#seas.items == 1 and seas.has_more == false, "stagioni: una pagina")
local d = get_details({ media_id = "S1" })
check(d.seasons and d.seasons[1].episode_count == 8, "numero episodi della stagione")

-- Trailer dai metadati di Jellyfin.
plugintest.route("/Users/u1/Items/M9$", mycelium.json.stringify({ Id = "M9", Type = "Movie", Name = "Film",
  RemoteTrailers = { { Url = "https://www.youtube.com/watch?v=abc_DEF-123" } } }))
check(get_details({ media_id = "M9" }).trailer_url == "https://www.youtube.com/watch?v=abc_DEF-123", "trailer")
plugintest.route("/Users/u1/Items/M8$", mycelium.json.stringify({ Id = "M8", Type = "Movie", Name = "Film" }))
check(get_details({ media_id = "M8" }).trailer_url == nil, "niente trailer se manca")

-- Ricerca: query codificata e has_more.
plugintest.route("searchTerm=", mycelium.json.stringify({ Items = movies(2, 0), TotalRecordCount = 2 }))
local sr = search_items({ query = "l'ultimo film", page = 1 })
check(#sr.items == 2 and sr.has_more == false, "ricerca")
local enc = false
for _, q in ipairs(plugintest.requests()) do if q.url:find("searchTerm=l%27ultimo%20film", 1, true) then enc = true end end
check(enc, "query codificata")

-- Server giù: errore, non lista vuota.
plugintest.route("Genres=Rotto", { status = 500, body = "" })
local none, err = get_catalog({ catalog_id = "genre::Rotto", page = 1 })
check(none == nil and type(err) == "string" and err:find("Jellyfin", 1, true), "errore leggibile: " .. tostring(err))
