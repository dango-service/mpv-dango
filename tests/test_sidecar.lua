local root = assert(arg[1], "plugin directory argument required")
package.path = root .. "/?.lua;" .. package.path

local Sidecar = require("dango_sidecar")

local count = 0
local function check(cond, msg)
    if not cond then
        error(msg or "assertion failed", 2)
    end
end

local function test(name, fn)
    local ok, err = pcall(fn)
    if not ok then
        error("FAIL " .. name .. ": " .. tostring(err), 0)
    end
    count = count + 1
    print("PASS " .. name)
end

-- Fixture-based mini JSON decoder for sidecar tests (production uses mp.utils.parse_json)
local fixtures = {}
local deps = {
    read_file = function(p) return fixtures[p] end,
    write_file = function(p, c) fixtures[p] = c; return true end,
    json_decode = function(s)
        local fn = assert(loadstring or load)("return " .. s)
        return fn()
    end,
    json_encode = function(t) return "{}" end,
}

test("resolves show-root dango.json with per-season override and offset", function()
    fixtures["/Anime/Frieren/dango.json"] = [[{
        title = "Frieren: Beyond Journey's End",
        media_type = "anime",
        season = 1,
        identifiers = { anilist_id = 154587, tvdb_id = 424536 },
        seasons = {
            ["2"] = {
                episode_offset = -28,
                identifiers = { anilist_id = 182255, mal_id = 59978 }
            }
        }
    }]]

    local ctx = Sidecar.resolve_for_file("/Anime/Frieren/Season 2/Frieren - 29.mkv", 2, deps)
    check(ctx.title == "Frieren: Beyond Journey's End", "expected title from root dango.json")
    check(ctx.media_type == "anime", "expected anime")
    check(ctx.episode_offset == -28, "expected -28 offset from season 2 override")
    check(ctx.identifiers.anilist_id == 182255, "expected season 2 anilist_id")
    check(ctx.identifiers.mal_id == 59978, "expected season 2 mal_id")
    check(ctx.identifiers.tvdb_id == 424536, "expected inherited tvdb_id")
end)

test("per-file json overrides folder dango.json", function()
    fixtures["/Anime/Show/dango.json"] = [[{
        title = "Show",
        media_type = "anime",
        identifiers = { anilist_id = 100 }
    }]]
    fixtures["/Anime/Show/OVA01.json"] = [[{
        title = "Show OVA",
        identifiers = { anilist_id = 200 }
    }]]

    local ctx = Sidecar.resolve_for_file("/Anime/Show/OVA01.mkv", 1, deps)
    check(ctx.title == "Show OVA", "expected OVA title override")
    check(ctx.identifiers.anilist_id == 200, "expected OVA anilist_id override")
end)

test("normalizes video_format in folder and per-file sidecars", function()
    fixtures["/Anime/Movies/dango.json"] = [[{
        title = "Default Movie",
        media_type = "anime",
        video_format = "film",
        identifiers = { anilist_id = 300 }
    }]]
    fixtures["/Anime/Movies/Special.json"] = [[{
        title = "Special Series",
        video_format = "series",
        identifiers = { anilist_id = 301 }
    }]]

    local movie_ctx = Sidecar.resolve_for_file("/Anime/Movies/Movie.mkv", nil, deps)
    check(movie_ctx.video_format == "movie" and movie_ctx.media_type == "anime", "expected film normalized to movie")

    local override_ctx = Sidecar.resolve_for_file("/Anime/Movies/Special.mkv", nil, deps)
    check(override_ctx.video_format == "series" and override_ctx.identifiers.anilist_id == 301, "expected per-file video_format=series override")
end)

test("extensionless file inside dotted directory does not load parent json", function()
    fixtures["/media/Show.json"] = [[{
        title = "WRONG PARENT MATCH",
        media_type = "movie",
        identifiers = { tmdb_id = 999 }
    }]]

    local ctx = Sidecar.resolve_for_file("/media/Show.2024/episode01", nil, deps)
    check(ctx.title == nil and ctx.identifiers.tmdb_id == nil, "must not strip directory extension across /")
    check(#ctx.sources == 0, "expected no sidecar sources matched")
end)

print(string.format("All %d sidecar tests passed.", count))
