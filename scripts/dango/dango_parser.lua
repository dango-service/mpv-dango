-- Filename, folder, and catalog ID parser for mpv-dango.
-- Targets LuaJIT / Lua 5.1+ without external dependencies.

local M = {}

local function trim(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function parse_int(val)
    if type(val) == "number" then
        local n = math.floor(val)
        if n > 0 and n == val then
            return n
        end
        return nil
    end
    if type(val) == "string" then
        local digits = trim(val):match("^(%d+)$")
        if digits then
            local n = tonumber(digits)
            if n and n > 0 then
                return n
            end
        end
    end
    return nil
end

function M.normalize_media_type(raw)
    if type(raw) ~= "string" then
        return nil
    end
    local lower = trim(raw):lower()
    if lower == "anime" then
        return "anime"
    elseif lower == "tv" or lower == "series" or lower == "show" or lower == "episode" then
        return "show"
    elseif lower == "movie" or lower == "film" then
        return "movie"
    end
    return nil
end

function M.normalize_video_format(raw)
    if type(raw) ~= "string" then
        return nil
    end
    local lower = trim(raw):lower()
    if lower == "movie" or lower == "film" then
        return "movie"
    elseif lower == "series" or lower == "tv" or lower == "show" then
        return "series"
    end
    return nil
end

function M.resolve_video_format(media_type, explicit_format, parsed_format, episode)
    if media_type == "movie" then
        return "movie"
    elseif media_type == "show" then
        return "series"
    elseif media_type == "anime" then
        if explicit_format == "movie" or explicit_format == "series" then
            return explicit_format
        end
        if not episode then
            return "movie"
        end
        if parsed_format == "movie" or parsed_format == "series" then
            return parsed_format
        end
        return "series"
    end
    return explicit_format or parsed_format
end

function M.is_stream_path(path)
    if type(path) ~= "string" or path == "" then
        return false
    end
    local lower = path:lower()
    return lower:match("^https?://") ~= nil
        or lower:match("^ytdl://") ~= nil
        or lower:match("^rtmps?://") ~= nil
        or lower:match("^rtsp://") ~= nil
        or lower:match("^mms://") ~= nil
        or lower:match("^edl://") ~= nil
        or lower:match("^dvd://") ~= nil
        or lower:match("^bd://") ~= nil
        or lower:match("^bluray://") ~= nil
end

function M.split_path(path)
    if type(path) ~= "string" or path == "" then
        return "", ""
    end
    local normalized = path:gsub("\\", "/")
    local dir, file = normalized:match("^(.*)/([^/]+)$")
    if not dir then
        return "", normalized
    end
    return dir, file
end

function M.folder_names(path)
    local dir, filename = M.split_path(path)
    if dir == "" then
        return "", "", "", filename
    end
    local parent = dir:match("([^/]+)$") or ""
    local parent_dir = dir:match("^(.*)/[^/]+$") or ""
    local grandparent = parent_dir:match("([^/]+)$") or ""
    return dir, parent, grandparent, filename
end

function M.is_season_folder(name)
    if type(name) ~= "string" or name == "" then
        return nil
    end
    local lower = trim(name):lower()
    local s = lower:match("^season[%s%.%-_]*(%d+)$")
        or lower:match("^temporada[%s%.%-_]*(%d+)$")
        or lower:match("^s(%d+)$")
    if s then
        return tonumber(s)
    end
    if lower == "specials" or lower == "ovas" or lower == "ova" then
        return 0
    end
    return nil
end

function M.extract_ids_from_text(text, ids)
    if type(text) ~= "string" or text == "" then
        return ids or {}
    end
    ids = ids or {}
    local lower = text:lower()

    if not ids.anilist_id then
        local al = lower:match("anilist%.co/anime/(%d+)")
            or lower:match("anilist%.co/manga/(%d+)")
            or lower:match("%f[%w_]anilist_id%s*[:=%-]%s*(%d+)")
            or lower:match("%f[%w_]anilistid%s*[:=%-]%s*(%d+)")
            or lower:match("%f[%w_]al_id%s*[:=%-]%s*(%d+)")
            or lower:match("%f[%w_]anilist%s*[:=%-]%s*(%d+)")
            or lower:match("%[al%s*[:=%-]%s*(%d+)%]")
            or lower:match("%{anilist%-(%d+)%}")
        local n = parse_int(al)
        if n then
            ids.anilist_id = n
        end
    end

    if not ids.mal_id then
        local mal = lower:match("myanimelist%.net/anime/(%d+)")
            or lower:match("myanimelist%.net/manga/(%d+)")
            or lower:match("%f[%w_]mal_id%s*[:=%-]%s*(%d+)")
            or lower:match("%f[%w_]malid%s*[:=%-]%s*(%d+)")
            or lower:match("%f[%w_]myanimelist%s*[:=%-]%s*(%d+)")
            or lower:match("%[mal%s*[:=%-]%s*(%d+)%]")
            or lower:match("%{mal%-(%d+)%}")
        local n = parse_int(mal)
        if n then
            ids.mal_id = n
        end
    end

    if not ids.tvdb_id then
        local tvdb = lower:match("thetvdb%.com/[^%s]*/(%d+)")
            or lower:match("%f[%w_]tvdb_id%s*[:=%-]%s*(%d+)")
            or lower:match("%f[%w_]tvdbid%s*[:=%-]%s*(%d+)")
            or lower:match("%[tvdb%s*[:=%-]%s*(%d+)%]")
            or lower:match("%{tvdb%-(%d+)%}")
        local n = parse_int(tvdb)
        if n then
            ids.tvdb_id = n
        end
    end

    if not ids.tmdb_id then
        local tmdb = lower:match("themoviedb%.org/[tvmovie]+/(%d+)")
            or lower:match("%f[%w_]tmdb_id%s*[:=%-]%s*(%d+)")
            or lower:match("%f[%w_]tmdbid%s*[:=%-]%s*(%d+)")
            or lower:match("%[tmdb%s*[:=%-]%s*(%d+)%]")
            or lower:match("%{tmdb%-(%d+)%}")
        local n = parse_int(tmdb)
        if n then
            ids.tmdb_id = n
        end
    end

    if not ids.imdb_id then
        local imdb = lower:match("%f[%w_]imdb_id%s*[:=%-]%s*(tt%d+)")
            or lower:match("%f[%w_]imdbid%s*[:=%-]%s*(tt%d+)")
            or lower:match("%{imdb%-(tt%d+)%}")
            or lower:match("%[imdb%s*[:=%-]%s*(tt%d+)%]")
            or lower:match("%f[%w_](tt%d%d%d%d%d+)%f[%W]")
        if imdb then
            ids.imdb_id = imdb
        end
    end

    return ids
end

function M.is_extra_or_ignored(filename, path, duration, min_duration)
    if duration and min_duration and min_duration > 0 and duration > 0 and duration < min_duration then
        return true, "shorter_than_min_duration"
    end

    local stem = (filename or ""):gsub("%.[^%.]+$", "")
    local cleaned = stem:gsub("%b[]", " "):gsub("%b()", " ")
    local lower = " " .. cleaned:lower() .. " "

    local extra_patterns = {
        "%f[%w]ncop%d*%f[%W]",
        "%f[%w]nced%d*%f[%W]",
        "%f[%w]s%d+op%d*%f[%W]",
        "%f[%w]s%d+ed%d*%f[%W]",
        "%f[%w]op%d+%f[%W]",
        "%f[%w]ed%d+%f[%W]",
        "%f[%w]creditless%f[%W]",
        "%f[%w]textless%f[%W]",
        "%f[%w]bdmenu%f[%W]",
        "%f[%w]trailer%d*%f[%W]",
        "%f[%w]teaser%d*%f[%W]",
        "%f[%w]sample%f[%W]",
        "%f[%w]preview%f[%W]",
        "%f[%w]pv%d*%f[%W]",
        "%f[%w]featurettes%f[%W]",
        "%f[%w]bonus[%s%.%-_]+disc%f[%W]",
        "%f[%w]s%d+[%s%.%-_]+extras%f[%W]",
        "%f[%w]s0+[%s%.%-_]+interviews%f[%W]",
        "%f[%w]s0+[%s%.%-_]+making[%s%.%-_]+of%f[%W]",
        "^%s*op%d*%s*$",
        "^%s*ed%d*%s*$",
        "%s+op%d+%s+",
        "%s+ed%d+%s+",
    }
    for _, pat in ipairs(extra_patterns) do
        if lower:match(pat) then
            return true, "extra_or_credit"
        end
    end

    local _, parent = M.folder_names(path or "")
    local p_lower = trim(parent):lower()
    if p_lower == "extras"
        or p_lower == "featurettes"
        or p_lower == "bonus disc"
        or p_lower == "interviews"
        or p_lower == "ncop"
        or p_lower == "nced"
        or p_lower == "trailers"
    then
        return true, "extras_folder"
    end

    return false, nil
end

local STREAMING_TAGS = {
    nf = true, netflix = true, amzn = true, dsnp = true, atvp = true, aptv = true,
    hmax = true, max = true, pmtp = true, roku = true, hulu = true, pcok = true,
    crav = true, cr = true, hidive = true, funi = true, bili = true, abema = true,
    adn = true, stan = true, viki = true, mubi = true, shud = true, crit = true,
    it = true, yt = true, bbc = true, itv = true, ctv = true, cbc = true, waka = true,
}

local DISC_REGIONS = {
    USA = true, CEE = true, EUR = true, GBR = true, JPN = true, FRA = true,
    GER = true, AUS = true, CAN = true, ESP = true, ITA = true, KOR = true,
    CHN = true, TWN = true, HKG = true, NLD = true, SWE = true, NOR = true,
}

local SINGLE_PRE_MODIFIERS = {
    ["3d"] = true, hybrid = true, imax = true, mar = true, widescreen = true,
    uncut = true, unrated = true, extended = true, extras = true,
    dnr = true, reconstructed = true, recut = true, reedit = true,
    regrade = true, rescan = true, restored = true, upscaled = true,
    dubbed = true, ["dual-audio"] = true,
}

local DOUBLE_PRE_MODIFIERS = {
    ["director's cut"] = true,
    ["directors cut"] = true,
    ["extended cut"] = true,
    ["international cut"] = true,
    ["theatrical cut"] = true,
    ["super duper cut"] = true,
    ["open matte"] = true,
    ["full frame"] = true,
    ["dual audio"] = true,
    ["bonus disc"] = true,
}

local function normalize_codec_tokens(s)
    -- Keep H.264/H.265 intact before scene dots are converted into spaces.
    local out = s:gsub("[Hh]%.(26[45])", "H%1")
    return out
end

local SOURCE_ANCHORS = {
    remux = true, ["web-dl"] = true, webdl = true, ["web-rip"] = true, webrip = true,
    bluray = true, ["blu-ray"] = true, bdrip = true, brrip = true, dvdrip = true,
    hdrip = true, vhsrip = true, betarip = true, sdtv = true, hdtv = true,
    uhdtv = true, ntsc = true, pal = true, hddvd = true, dvd5 = true, dvd9 = true,
}

local CODEC_ANCHORS = {
    x264 = true, x265 = true, hevc = true, h264 = true, h265 = true,
    av1 = true, xvid = true, divx = true, vc1 = true, ["vc-1"] = true,
    mpeg2 = true, ["mpeg-2"] = true,
}

local AUDIO_ANCHORS = {
    truehd = true, ["dts-hd"] = true, ["dts-es"] = true, ["dts:x"] = true,
    lpcm = true, ddp = true, ["dd+"] = true, flac = true, aac = true,
    opus = true, ac3 = true, eac3 = true, atmos = true, auro3d = true,
}

local CHANNEL_TAG_ANCHORS = {
    ["1.0"] = true, ["2.0"] = true, ["2.1"] = true, ["4.0"] = true,
    ["5.1"] = true, ["6.1"] = true, ["7.1"] = true, ["9.1"] = true, ["11.1"] = true,
}

local FLAG_ANCHORS = {
    hi10p = true, hi10 = true, ["10bit"] = true, ["10-bit"] = true,
    ["8bit"] = true, ["8-bit"] = true, hdr10 = true, ["hdr10+"] = true,
    hlg = true, pq10 = true,
}

local function is_release_anchor(lw, next_lw)
    if lw:match("^480[pi]$") or lw:match("^576[pi]$") or lw:match("^720[pi]$")
        or lw:match("^1080[pi]$") or lw:match("^2160[pi]$") or lw:match("^4320[pi]$")
        or lw == "4k" or lw == "8k" or lw == "uhd"
    then
        return true, "res"
    end
    local stem = lw:match("^(.+)%-[^%-]+$")
    if SOURCE_ANCHORS[lw] or (stem and SOURCE_ANCHORS[stem]) or lw:match("^%d+xdvd[59]$") then
        return true, "source"
    end
    if lw == "dvd" and next_lw and (SOURCE_ANCHORS[next_lw] or AUDIO_ANCHORS[next_lw] or CODEC_ANCHORS[next_lw] or next_lw == "dd" or next_lw == "dts") then
        return true, "source"
    end
    if CODEC_ANCHORS[lw] or (stem and CODEC_ANCHORS[stem]) then
        return true, "codec"
    end
    if FLAG_ANCHORS[lw]
        or lw:match("^repack%d*$") or lw:match("^proper%d*$") or lw:match("^rerip%d*$")
    then
        return true, "flag"
    end
    if AUDIO_ANCHORS[lw] or (stem and (AUDIO_ANCHORS[stem] or CHANNEL_TAG_ANCHORS[stem])) then
        return true, "audio"
    end
    if lw:match("%-nogroup$") then
        return true, "tag"
    end
    return false, nil
end

local RESOLUTION_DOTS = { "480", "576", "720", "1080", "2160", "4320" }

local function normalize_scene_separators(s)
    local out = s:gsub("_+", " ")
    if not out:match("%s") or (out:match("%.") and not out:match("%.%s")) then
        for _, res in ipairs(RESOLUTION_DOTS) do
            out = out:gsub("(%d+)%.(" .. res .. "[piPI]%f[%W])", "%1 %2")
        end
        out = out:gsub("(%d+)%.(%d%d%d%d%f[%W])", "%1 %2")
        out = out:gsub("(%D)%.(%D)", "%1 %2"):gsub("(%d)%.(%D)", "%1 %2"):gsub("(%D)%.(%d)", "%1 %2")
    end
    return out
end

local function strip_release_noise(s)
    if type(s) ~= "string" then
        return ""
    end
    local out = normalize_codec_tokens(s)
    out = out:gsub("%b[]", " ")
    out = out:gsub("%b{}", " ")

    -- Keep year and explicit season labels in parentheses, strip codec/resolution parentheses.
    out = out:gsub("%(([^%)]*)%)", function(inner)
        local t = trim(inner)
        if t:match("^%d%d%d%d$") then
            return " (" .. t .. ") "
        end
        if t:lower():match("^season%s+%d+$")
            or t:lower():match("^temporada%s+%d+$")
            or t:lower():match("^%d+[snrt][tdh]%s+season$")
        then
            return " (" .. t .. ") "
        end
        return " "
    end)

    out = normalize_scene_separators(out)

    local words = {}
    for word in out:gmatch("%S+") do
        words[#words + 1] = word
    end

    -- Truncate at the first unambiguous release metadata boundary (keeping at least 1 title word).
    local anchor_idx, anchor_kind
    for i = 2, #words do
        local lw = words[i]:lower()
        local next_lw = words[i + 1] and words[i + 1]:lower() or nil
        local hit, kind = is_release_anchor(lw, next_lw)
        if hit then
            anchor_idx = i
            anchor_kind = kind
            break
        end
    end

    if anchor_idx then
        local trimmed_words = {}
        for i = 1, anchor_idx - 1 do
            trimmed_words[i] = words[i]
        end
        -- Peel LST.gg pre-resolution modifiers immediately preceding the anchor.
        local changed = true
        while changed and #trimmed_words >= 2 do
            changed = false
            local last_w = trimmed_words[#trimmed_words]
            local last_l = last_w:lower()
            if #trimmed_words >= 3 then
                local pair = trimmed_words[#trimmed_words - 1]:lower() .. " " .. last_l
                if DOUBLE_PRE_MODIFIERS[pair] then
                    trimmed_words[#trimmed_words] = nil
                    trimmed_words[#trimmed_words] = nil
                    changed = true
                end
            end
            if not changed then
                if SINGLE_PRE_MODIFIERS[last_l]
                    or ((anchor_kind == "res" or anchor_kind == "source") and STREAMING_TAGS[last_l])
                    or ((anchor_kind == "res" or anchor_kind == "source") and DISC_REGIONS[last_w])
                then
                    trimmed_words[#trimmed_words] = nil
                    changed = true
                end
            end
        end
        words = trimmed_words
    end

    local noise_tokens = {
        "2160p", "1080p", "720p", "480p", "4k", "uhd",
        "x264", "x265", "h264", "h265", "hevc", "av1", "xvid",
        "10bit", "8bit", "hi10p", "hdr", "hdr10", "hdr10%+", "dv", "dolby",
        "web%-dl", "webrip", "bluray", "blu%-ray", "bdrip", "brrip", "dvdrip", "hdrip", "hdtv",
        "aac", "ac3", "eac3", "dts", "flac", "opus", "ddp", "dd%+", "ddp5%.1", "dd5%.1",
        "dual%-audio", "dubbed", "vose", "vostfr", "repack", "proper", "rerip",
    }
    local lower_words = {}
    for _, word in ipairs(words) do
        local lw = word:lower()
        local is_noise = false
        for _, tok in ipairs(noise_tokens) do
            if lw:match("^" .. tok .. "$") then
                is_noise = true
                break
            end
        end
        if not is_noise then
            lower_words[#lower_words + 1] = word
        end
    end

    out = table.concat(lower_words, " ")
    out = out:gsub("[%s%-%._:]+$", "")
    out = out:gsub("^%s+", ""):gsub("%s+$", "")
    return out
end

local function extract_season_from_title(title)
    if type(title) ~= "string" or title == "" then
        return title, nil
    end

    local season_num
    local cleaned = title

    local patterns = {
        { "^(.-)%s+%([Ss]eason%s+(%d+)%)%s*$", true },
        { "^(.-)%s+%([Tt]emporada%s+(%d+)%)%s*$", true },
        { "^(.-)%s+%((%d+)[Nn][Dd]%s+[Ss]eason%)%s*$", true },
        { "^(.-)%s+%((%d+)[Rr][Dd]%s+[Ss]eason%)%s*$", true },
        { "^(.-)%s+%((%d+)[Tt][Hh]%s+[Ss]eason%)%s*$", true },
        { "^(.-)%s+[Ss]eason%s+(%d+)%s*$", true },
        { "^(.-)%s+[Tt]emporada%s+(%d+)%s*$", true },
        { "^(.-)%s+(%d+)[Nn][Dd]%s+[Ss]eason%s*$", true },
        { "^(.-)%s+(%d+)[Rr][Dd]%s+[Ss]eason%s*$", true },
        { "^(.-)%s+(%d+)[Tt][Hh]%s+[Ss]eason%s*$", true },
        { "^(.-)%s+[Ss](%d+)%s*$", true },
    }

    for _, item in ipairs(patterns) do
        local pat = item[1]
        local base, s = cleaned:match(pat)
        if base and s then
            local n = tonumber(s)
            if n and n > 0 and trim(base) ~= "" then
                cleaned = trim(base)
                season_num = n
                break
            end
        end
    end

    return cleaned, season_num
end

local function has_anime_catalog_id(ids)
    return type(ids) == "table" and (ids.anilist_id ~= nil or ids.mal_id ~= nil)
end

local function detect_strong_anime_hint(filename, path, has_fansub_tag, ids)
    if has_fansub_tag or has_anime_catalog_id(ids) then
        return true
    end
    local lower_path = (path or ""):lower()
    if lower_path:match("/anime/") or lower_path:match("\\anime\\") or lower_path:match("^anime/") then
        return true
    end
    local lower_file = (filename or ""):lower()
    if lower_file:match("%f[%w]vose%f[%W]")
        or lower_file:match("%f[%w]vostfr%f[%W]")
        or lower_file:match("%f[%w]fansub%f[%W]")
    then
        return true
    end
    return false
end

local function detect_anime_hint(filename, path, has_fansub_tag, ids)
    if detect_strong_anime_hint(filename, path, has_fansub_tag, ids) then
        return true
    end
    local lower_file = (filename or ""):lower()
    if lower_file:match("%f[%w]dual[%s%.%-_]?audio%f[%W]") then
        return true
    end
    return false
end

function M.parse_media(path, filename, duration)
    local _, parent_folder, grandparent_folder, parsed_filename = M.folder_names(path or "")
    if filename and filename ~= "" then
        parsed_filename = filename
    end

    local stem = (parsed_filename or ""):gsub("%.[^%./\\]+$", "")
    local has_fansub_tag = stem:match("^%s*%[[^%]]+%]") ~= nil
    local ids = M.extract_ids_from_text(path or "", {})

    local pre = stem:gsub("^%s*%b[]%s*", ""):gsub("%b[]", " "):gsub("%b{}", " ")
    pre = normalize_codec_tokens(pre)
    -- Normalize scene separators only when there are no spaces, preserving decimal episodes/audio.
    local work = pre:match("%s") and pre:gsub("_+", " ") or normalize_scene_separators(pre)
    work = work:gsub("%s+", " ")
    work = trim(work)

    local season, episode
    local fractional_episode = false
    local raw_title = ""
    local pattern_kind = nil

    -- 1. S02E05 / S02E05E06 / S02E05-E06 / S02E05-06 / S02E05.5 / S2 E5 / 2x05
    local b1, s1, e1, rest1 = work:match("^(.-)[%s%.%-]*[Ss](%d+)[%s%.%-]*[Ee](%d+)(.*)$")
    if s1 and e1 then
        local valid_sxe = false
        local picked_ep = tonumber(e1)
        if rest1 == "" or rest1:match("^%W") or rest1:match("^[vV]%d+%f[%W]") then
            valid_sxe = true
            local frac1 = rest1:match("^(%.%d+)")
            if frac1 then
                fractional_episode = true
            else
                local e_range = rest1:match("^%-?[Ee](%d+)%f[%W]") or rest1:match("^%-(%d+)%f[%W]")
                if e_range then
                    local n_range = tonumber(e_range)
                    if n_range and n_range > picked_ep and n_range <= picked_ep + 25 then
                        picked_ep = n_range
                    end
                end
            end
        elseif rest1:match("^[Ee](%d+)%f[%W]") then
            valid_sxe = true
            local e_double = rest1:match("^[Ee](%d+)%f[%W]")
            local n_double = tonumber(e_double)
            if n_double and n_double > picked_ep and n_double <= picked_ep + 25 then
                picked_ep = n_double
            end
        end
        if valid_sxe then
            season = tonumber(s1)
            episode = picked_ep
            raw_title = trim(b1)
            pattern_kind = "sxe"
        end
    end

    if not episode then
        local b2, s2, e2 = work:match("^(.-)[%s%.%-]+(%d+)[Xx](%d+)%f[%W]")
        if not s2 then
            b2, s2, e2 = work:match("^(.-)(%d+)[Xx](%d+)%f[%W]")
        end
        if s2 and e2 then
            season = tonumber(s2)
            episode = tonumber(e2)
            raw_title = trim(b2)
            pattern_kind = "sxe"
        end
    end

    -- 2. Explicit Episode keyword: Ep 07 / Episode 07 / Episodio 07 / Cap 07 / OVA 01
    if not episode then
        local b3, e3, frac3 = work:match("^(.-)[%s%.%-]+[Ee][Pp]?[Ii]?[Ss]?[Oo]?[Dd]?[Ii]?[Oo]?[%s%.%-]*(%d+)(%.%d+)")
        if not e3 then
            b3, e3 = work:match("^(.-)[%s%.%-]+[Ee][Pp][%s%.%-]*(%d+)%f[%W]")
        end
        if not e3 then
            b3, e3 = work:match("^(.-)[%s%.%-]+[Ee]pisod[eio][%s%.%-]*(%d+)%f[%W]")
        end
        if not e3 then
            b3, e3 = work:match("^(.-)[%s%.%-]+[Cc]ap[ií]?t?u?l?o?[%s%.%-]*(%d+)%f[%W]")
        end
        if not e3 then
            b3, e3 = work:match("^(.-)[%s%.%-]+[Oo][Vv][Aa][%s%.%-]+(%d+)%f[%W]")
        end
        if e3 then
            episode = tonumber(e3)
            raw_title = trim(b3)
            pattern_kind = "ep_word"
            if frac3 then
                fractional_episode = true
            end
        end
    end

    -- 3. Anime dash numbering: "Title - 07" or "Title - 07v2" or "Title - 05.5"
    if not episode then
        local b4, e4, frac4 = work:match("^(.-)%s+%-%s+(%d+)(%.%d+)")
        if not e4 then
            b4, e4 = work:match("^(.-)%s+%-%s+(%d+)[vV]?%d*%f[%W]")
        end
        if e4 then
            local num = tonumber(e4)
            -- Avoid treating trailing year after dash as episode unless < 1900.
            if num and num < 1900 then
                episode = num
                raw_title = trim(b4)
                pattern_kind = "anime_dash"
                if frac4 then
                    fractional_episode = true
                end
            end
        end
    end

    -- 4. Pure numeric file name like "07.mkv" or "07 - Episode Title.mkv"
    if not episode then
        local e5, frac5 = work:match("^(%d+)(%.%d+)")
        if not e5 then
            e5 = work:match("^(%d+)[vV]?%d*%s*%-") or work:match("^(%d+)[vV]?%d*$")
        end
        if e5 then
            local num = tonumber(e5)
            if num and num < 1900 then
                episode = num
                raw_title = ""
                pattern_kind = "bare_number"
                if frac5 then
                    fractional_episode = true
                end
            end
        end
    end

    local folder_season = M.is_season_folder(parent_folder)
    local strong_anime = detect_strong_anime_hint(parsed_filename, path, has_fansub_tag, ids)
    local is_anime = detect_anime_hint(parsed_filename, path, has_fansub_tag, ids)

    -- 5. Fallback trailing episode number: "Dandadan 07 (1080p)" (avoid movie sequels like "Big Hero 6" or "Toy Story 3")
    if not episode then
        local stripped = strip_release_noise(work)
        local b6, e6 = stripped:match("^(.-)%s+(%d+)[vV]?%d*$")
        if b6 and e6 then
            local num = tonumber(e6)
            local is_padded = (#e6 >= 2)
            local has_series_context = has_fansub_tag or is_anime or (folder_season ~= nil)
            local is_long_movie = duration and duration >= 3900
            if num and (num > 0 or (num == 0 and is_padded and has_series_context)) and num < 1900 and not stripped:match("%(" .. e6 .. "%)$") then
                if (is_padded and not (is_long_movie and not has_series_context))
                    or (has_series_context and (not is_long_movie or num >= 10))
                    or (duration and duration > 0 and duration < 3900 and num >= 10)
                then
                    episode = num
                    raw_title = trim(b6)
                    pattern_kind = "trailing_num"
                end
            end
        end
    end

    if raw_title == "" then
        if episode then
            if folder_season ~= nil and grandparent_folder ~= "" then
                raw_title = grandparent_folder
            elseif parent_folder ~= "" then
                raw_title = parent_folder
            else
                raw_title = work
            end
        else
            raw_title = work ~= "" and work or parent_folder
        end
    end

    local title = strip_release_noise(raw_title)
    local title_season
    title, title_season = extract_season_from_title(title)

    local year
    local title_no_year, y = title:match("^(.-)%s*%((%d%d%d%d)%)%s*$")
    if title_no_year and y then
        year = tonumber(y)
        title = trim(title_no_year)
    else
        local base_t, bare_y = title:match("^(.-)%s+(%d%d%d%d)%s*$")
        local yn = bare_y and tonumber(bare_y)
        if base_t and trim(base_t) ~= "" and yn and yn >= 1900 and yn <= 2099 then
            year = yn
            title = trim(base_t)
        end
    end

    -- LST.gg "Name AKA Original" -> keep primary internationally-recognized Name.
    local aka_primary = title:match("^(.-)%s+AKA%s+.+$")
    if aka_primary and trim(aka_primary) ~= "" then
        title = trim(aka_primary)
    end

    if not season then
        season = title_season or folder_season
    end

    local media_type
    local video_format
    if episode then
        if is_anime or pattern_kind == "anime_dash" then
            media_type = "anime"
        else
            media_type = "show"
        end
        video_format = "series"
        if not season then
            season = 1
        end
    else
        video_format = "movie"
        if strong_anime or (duration and duration > 0 and duration < 2400 and is_anime) then
            media_type = "anime"
        else
            media_type = "movie"
        end
    end

    return {
        title = title,
        year = year,
        media_type = media_type,
        video_format = video_format,
        season = season,
        episode = episode,
        fractional_episode = fractional_episode,
        filename = parsed_filename,
        parent_folder = parent_folder,
        grandparent_folder = grandparent_folder,
        identifiers = ids,
    }
end

return M
