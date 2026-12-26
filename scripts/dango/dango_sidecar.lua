-- Sidecar (dango.json / <file>.json) and local folder match cache for mpv-dango.
-- Targets LuaJIT / Lua 5.1+ with injectable JSON/filesystem helpers for testing.

local Parser = require("dango_parser")

local M = {}

local function trim(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function parse_id(val)
    if type(val) == "number" then
        local n = math.floor(val)
        if n > 0 and n == val then
            return n
        end
        return nil
    end
    if type(val) == "string" then
        local s = trim(val)
        if s == "" then
            return nil
        end
        if s:match("^%d+$") then
            local n = tonumber(s)
            if n and n > 0 then
                return n
            end
            return nil
        end
        return s
    end
    return nil
end

local function parse_int(val)
    if type(val) == "number" then
        local n = math.floor(val)
        if n == val then
            return n
        end
        return nil
    end
    if type(val) == "string" then
        local s = trim(val)
        if s:match("^%-?%d+$") then
            return tonumber(s)
        end
    end
    return nil
end

function M.has_identifiers(ids)
    if type(ids) ~= "table" then
        return false
    end
    for _, key in ipairs({ "anilist_id", "mal_id", "tvdb_id", "tmdb_id", "imdb_id" }) do
        local v = ids[key]
        if v ~= nil and v ~= "" and v ~= 0 then
            return true
        end
    end
    return false
end

local function merge_identifiers(target, src)
    if type(src) ~= "table" then
        return target
    end
    target = target or {}

    local al = parse_id(src.anilist_id or src.al_id or src.anilist)
    local mal = parse_id(src.mal_id or src.myanimelist or src.mal)
    local tvdb = parse_id(src.tvdb_id or src.tvdb)
    local tmdb = parse_id(src.tmdb_id or src.tmdb)
    local imdb = parse_id(src.imdb_id or src.imdb)

    if al then target.anilist_id = al end
    if mal then target.mal_id = mal end
    if tvdb then target.tvdb_id = tvdb end
    if tmdb then target.tmdb_id = tmdb end
    if imdb then target.imdb_id = tostring(imdb) end

    return target
end

local function apply_sidecar_table(ctx, data, season_hint)
    if type(data) ~= "table" then
        return
    end
    if data.ignore == true then
        ctx.ignore = true
    end
    if type(data.title) == "string" and trim(data.title) ~= "" then
        ctx.title = trim(data.title)
    end
    local mt = Parser.normalize_media_type(data.media_type)
    if mt then
        ctx.media_type = mt
    end
    local vf = Parser.normalize_video_format(data.video_format)
    if vf then
        ctx.video_format = vf
    end
    local season = parse_int(data.season)
    if season and season >= 0 then
        ctx.season = season
    end
    local offset = parse_int(data.episode_offset)
    if offset then
        ctx.episode_offset = offset
    end

    ctx.identifiers = ctx.identifiers or {}
    merge_identifiers(ctx.identifiers, data.identifiers)
    merge_identifiers(ctx.identifiers, data)

    -- Optional per-season override map inside show-root dango.json:
    -- "seasons": { "2": { "anilist_id": 182255, "episode_offset": -28 } }
    local active_season = season_hint or ctx.season
    if active_season ~= nil and type(data.seasons) == "table" then
        local override = data.seasons[tostring(active_season)] or data.seasons[active_season]
        if type(override) == "table" then
            apply_sidecar_table(ctx, override, nil)
        end
    end
end

local function read_json_file(path, deps)
    if not path or path == "" then
        return nil
    end
    local raw = deps.read_file(path)
    if not raw or raw == "" then
        return nil
    end
    local ok, decoded = pcall(deps.json_decode, raw)
    if not ok or type(decoded) ~= "table" then
        return nil
    end
    return decoded
end

function M.resolve_for_file(file_path, parsed_season, deps)
    local dir, parent_name, _ = Parser.folder_names(file_path or "")
    local stem = (file_path or ""):gsub("%.[^%./\\]+$", "")
    local season_hint = parsed_season or Parser.is_season_folder(parent_name)

    local ctx = {
        identifiers = {},
        sources = {},
    }

    -- 1. Show root dango.json (when inside Season X / Temporada X folder)
    if dir ~= "" and Parser.is_season_folder(parent_name) ~= nil then
        local parent_dir = dir:match("^(.*)/[^/]+$") or ""
        if parent_dir ~= "" then
            local root_data = read_json_file(parent_dir .. "/dango.json", deps)
            if root_data then
                apply_sidecar_table(ctx, root_data, season_hint)
                ctx.sources[#ctx.sources + 1] = parent_dir .. "/dango.json"
            end
        end
    end

    -- 2. Folder dango.json
    if dir ~= "" then
        local folder_data = read_json_file(dir .. "/dango.json", deps)
        if folder_data then
            apply_sidecar_table(ctx, folder_data, season_hint)
            ctx.sources[#ctx.sources + 1] = dir .. "/dango.json"
        end
    end

    -- 3. Per-episode <stem>.json
    if stem ~= "" and stem ~= file_path then
        local file_data = read_json_file(stem .. ".json", deps)
        if file_data then
            apply_sidecar_table(ctx, file_data, season_hint)
            ctx.sources[#ctx.sources + 1] = stem .. ".json"
        end
    end

    return ctx
end

function M.load_matches(cache_path, deps)
    local data = read_json_file(cache_path, deps)
    if type(data) == "table" and type(data.folders) == "table" then
        return data
    end
    return { version = 1, folders = {} }
end

function M.lookup_match(cache, dir)
    if type(cache) ~= "table" or type(cache.folders) ~= "table" or not dir or dir == "" then
        return nil
    end
    return cache.folders[dir]
end

function M.save_match(cache_path, cache, dir, match, deps)
    if not cache_path or cache_path == "" or not dir or dir == "" or type(match) ~= "table" then
        return false
    end
    cache = type(cache) == "table" and cache or { version = 1, folders = {} }
    cache.version = 1
    cache.folders = type(cache.folders) == "table" and cache.folders or {}
    cache.folders[dir] = match
    local ok, encoded = pcall(deps.json_encode, cache)
    if not ok or not encoded then
        return false
    end
    return deps.write_file(cache_path, encoded)
end

function M.write_folder_sidecar(dir, entry, deps)
    if not dir or dir == "" or type(entry) ~= "table" then
        return false, "invalid_args"
    end
    local out = {
        title = entry.title,
        media_type = entry.media_type,
        identifiers = entry.identifiers or {},
    }
    if entry.video_format ~= nil and entry.video_format ~= "" then
        out.video_format = entry.video_format
    end
    if entry.season ~= nil then
        out.season = entry.season
    end
    if entry.episode_offset ~= nil and entry.episode_offset ~= 0 then
        out.episode_offset = entry.episode_offset
    end
    local ok, encoded = pcall(deps.json_encode, out)
    if not ok or not encoded then
        return false, "encode_failed"
    end
    local path = dir .. "/dango.json"
    local wrote = deps.write_file(path, encoded)
    return wrote, path
end

return M
