-- mpv-dango: Scrobble local video playback in mpv to Dango (/api/v1/scrobble).
-- Mirrors kodango's durable chronological offline queue and sidecar conventions.

local mp = require("mp")
local msg = require("mp.msg")
local utils = require("mp.utils")
local options = require("mp.options")

local script_dir = mp.get_script_directory()
if not script_dir or script_dir == "" then
    local info = debug and debug.getinfo(1, "S")
    local src = info and info.source
    if type(src) == "string" and src:sub(1, 1) == "@" then
        script_dir = src:sub(2):gsub("\\", "/"):match("^(.*)/[^/]+$")
    end
end
if script_dir and script_dir ~= "" then
    package.path = script_dir .. "/?.lua;" .. package.path
end

local Parser = require("dango_parser")
local Sidecar = require("dango_sidecar")
local Queue = require("dango_queue")

local USER_AGENT = "mpv-dango/0.1.1"
local HTTP_MARKER = "__DANGO_HTTP_STATUS__:"

local opts = {
    server_url = "http://localhost:8787",
    api_key = "",
    watch_threshold = 80,
    min_watched_ratio = 0.50,
    min_duration = 180,
    ignore_streams = true,
    osd_messages = true,
    retry_interval = 60,
    state_dir = "",
    curl_bin = "curl",
}

options.read_options(opts, "dango")

local function trim(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function normalize_server_url(url)
    local cleaned = trim(url):gsub("/+$", "")
    cleaned = cleaned:gsub("/api/v1/scrobble/reading$", "")
    cleaned = cleaned:gsub("/api/v1/webhooks/reading$", "")
    cleaned = cleaned:gsub("/api/v1/webhook/reading$", "")
    cleaned = cleaned:gsub("/api/v1/scrobble$", "")
    return cleaned
end

local function build_scrobble_endpoint(server_url)
    local cleaned = trim(server_url):gsub("/+$", "")
    local lower = cleaned:lower()
    if lower:match("/api/v1/scrobble$") or lower:match("/api/v1/scrobble/reading$") then
        return cleaned
    end
    return cleaned .. "/api/v1/scrobble"
end

local function build_auth_me_endpoint(server_url)
    return normalize_server_url(server_url) .. "/api/v1/auth/me"
end

local function read_file_text(path)
    local f = io.open(path, "rb")
    if not f then
        return nil
    end
    local content = f:read("*a")
    f:close()
    return content
end

math.randomseed(os.time() + math.floor(os.clock() * 1000))

local function write_file_text(path, content)
    local tmp = string.format("%s.tmp.%d.%d", path, os.time(), math.random(100000, 999999))
    local f, err = io.open(tmp, "wb")
    if not f then
        msg.warn("Failed to write temp file " .. tostring(tmp) .. ": " .. tostring(err))
        return false
    end
    local ok_w, write_err = f:write(content)
    local ok_c, close_err = f:close()
    if not ok_w or not ok_c then
        os.remove(tmp)
        msg.warn("Failed to write file " .. tostring(path) .. ": " .. tostring(write_err or close_err))
        return false
    end
    local ok_r = os.rename(tmp, path)
    if not ok_r then
        os.remove(path)
        ok_r = os.rename(tmp, path)
    end
    if not ok_r then
        os.remove(tmp)
        msg.warn("Failed to rename temp file to " .. tostring(path))
        return false
    end
    return true
end

local function escape_curl_config_value(val)
    local s = tostring(val or "")
    s = s:gsub("\\", "\\\\")
    s = s:gsub('"', '\\"')
    s = s:gsub("\r", "\\r")
    s = s:gsub("\n", "\\n")
    s = s:gsub("\t", "\\t")
    return s
end

local function build_curl_config(api_key, body)
    local lines = {
        'header = "Authorization: Bearer ' .. escape_curl_config_value(trim(api_key)) .. '"',
    }
    if body ~= nil then
        lines[#lines + 1] = 'data-raw = "' .. escape_curl_config_value(body) .. '"'
    end
    return table.concat(lines, "\n") .. "\n"
end

local function ensure_dir(dir)
    if not dir or dir == "" then
        return
    end
    local info = utils.file_info(dir)
    if info and info.is_dir then
        return
    end
    local is_windows = package.config:sub(1, 1) == "\\"
    if is_windows then
        mp.command_native({
            name = "subprocess",
            playback_only = false,
            args = { "cmd", "/C", "mkdir", dir:gsub("/", "\\") },
        })
    else
        mp.command_native({
            name = "subprocess",
            playback_only = false,
            args = { "mkdir", "-p", dir },
        })
    end
end

local function resolve_state_paths()
    local base = trim(opts.state_dir)
    if base == "" then
        base = trim(mp.command_native({ "expand-path", "~~state/" }) or "")
    end
    if base == "" then
        base = trim(mp.command_native({ "expand-path", "~~home/" }) or "")
    end
    if base == "" then
        base = trim(os.getenv("XDG_STATE_HOME") or os.getenv("APPDATA") or "")
    end
    if base == "" then
        local home = os.getenv("HOME")
        if home and home ~= "" then
            base = home .. "/.local/state/mpv"
        else
            base = trim(script_dir) ~= "" and script_dir or "."
        end
    end
    base = base:gsub("[/\\]+$", "")
    local state_dir = base .. "/dango"
    ensure_dir(state_dir)
    return state_dir .. "/dango_queue.json", state_dir .. "/dango_matches.json"
end

local function osd(text, duration)
    if opts.osd_messages then
        mp.osd_message("[Dango] " .. text, duration or 3)
    end
end

local deps = {
    read_file = read_file_text,
    write_file = write_file_text,
    json_decode = function(s)
        local res = utils.parse_json(s)
        if res == nil then
            error("invalid json")
        end
        return res
    end,
    json_encode = function(t)
        local res, err = utils.format_json(t)
        if not res then
            error(err or "json encode failed")
        end
        return res
    end,
    now = os.time,
}

local queue_path, matches_path = resolve_state_paths()
local queue_state = Queue.load(queue_path, deps)
local matches_cache = Sidecar.load_matches(matches_path, deps)

local session = {
    active = false,
    path = "",
    dir = "",
    duration = 0,
    watched_seconds = 0,
    paused = false,
    scrobbled = false,
    ignored = false,
    ignore_reason = nil,
    ctx = nil,
}

local is_flushing = false
local flush_timer = nil

local GENERIC_PARENT_FOLDERS = {
    downloads = true,
    descargas = true,
    videos = true,
    movies = true,
    films = true,
    peliculas = true,
    ["películas"] = true,
    anime = true,
    series = true,
    tv = true,
    shows = true,
    desktop = true,
    escritorio = true,
    tmp = true,
    temp = true,
}

local function is_generic_folder(name)
    if type(name) ~= "string" or name == "" then
        return true
    end
    return GENERIC_PARENT_FOLDERS[trim(name):lower()] == true
end

local function has_per_file_sidecar(sources, file_path)
    if type(sources) ~= "table" or not file_path then
        return false
    end
    local stem = file_path:gsub("%.[^%./\\]+$", "")
    local expected = stem .. ".json"
    for _, src in ipairs(sources) do
        if src == expected then
            return true
        end
    end
    return false
end

local function build_current_context()
    local path = mp.get_property("path") or ""
    if path == "" then
        return nil, "no_file"
    end
    if opts.ignore_streams and Parser.is_stream_path(path) then
        return nil, "stream_ignored"
    end

    local filename = mp.get_property("filename") or ""
    local duration = mp.get_property_number("duration", 0) or 0
    local extra, reason = Parser.is_extra_or_ignored(filename, path, duration, opts.min_duration)
    if extra then
        return nil, reason
    end

    local parsed = Parser.parse_media(path, filename, duration)
    local sidecar = Sidecar.resolve_for_file(path, parsed.season, deps)
    if sidecar.ignore then
        return nil, "sidecar_ignored"
    end

    local dir, parent_name = Parser.folder_names(path)
    local cached = nil
    if parsed.media_type ~= "movie" and parsed.video_format ~= "movie" and not is_generic_folder(parent_name) then
        cached = Sidecar.lookup_match(matches_cache, dir)
        if cached and (cached.media_type == "movie" or cached.video_format == "movie") then
            cached = nil
        end
    end

    local title = sidecar.title or (cached and cached.title) or parsed.title
    local media_type = sidecar.media_type or (cached and cached.media_type) or parsed.media_type
    local season = sidecar.season or parsed.season or (cached and cached.season)
    local episode = parsed.episode
    if episode and sidecar.episode_offset then
        episode = episode + sidecar.episode_offset
    elseif episode and cached and cached.episode_offset then
        episode = episode + cached.episode_offset
    end

    local ids = {}
    if Sidecar.has_identifiers(sidecar.identifiers) then
        -- When dango.json explicitly declares identifiers (e.g. Specials/dango.json),
        -- do not mix in stale tvdb/tmdb/imdb IDs from filename tags or folder cache.
        for k, v in pairs(sidecar.identifiers) do
            ids[k] = v
        end
    else
        for k, v in pairs(parsed.identifiers or {}) do
            ids[k] = v
        end
        if cached and type(cached.identifiers) == "table" then
            for k, v in pairs(cached.identifiers) do
                ids[k] = v
            end
        end
    end

    if media_type == "movie" and not sidecar.media_type and (ids.anilist_id or ids.mal_id) then
        media_type = "anime"
    end
    local video_format = Parser.resolve_video_format(media_type, sidecar.video_format, parsed.video_format, episode)

    if parsed.fractional_episode and not sidecar.episode_offset and video_format ~= "movie" then
        return nil, "fractional_episode"
    end

    return {
        path = path,
        dir = dir,
        parent_name = parent_name,
        filename = parsed.filename,
        parent_folder = parsed.parent_folder,
        title = title,
        year = parsed.year,
        media_type = media_type,
        video_format = video_format,
        season = season,
        episode = episode,
        identifiers = ids,
        duration = duration,
        has_sidecar = #sidecar.sources > 0,
        per_file_sidecar = has_per_file_sidecar(sidecar.sources, path),
    }, nil
end

local function build_scrobble_payload(ctx)
    local now = os.time()
    local payload = {
        title = ctx.title,
        media_type = ctx.media_type,
        occurrence_id = Queue.build_occurrence_id(now, ctx.filename or ctx.title),
    }
    if ctx.year and ctx.year > 0 then
        payload.year = ctx.year
    end
    if ctx.media_type == "movie" or ctx.video_format == "movie" then
        payload.video_format = "movie"
        payload.season = 1
        payload.episode = 1
    else
        if ctx.video_format == "series" then
            payload.video_format = "series"
        end
        if ctx.season and ctx.season >= 0 then
            payload.season = ctx.season
        end
        if ctx.episode and ctx.episode > 0 then
            payload.episode = ctx.episode
        end
    end
    if Sidecar.has_identifiers(ctx.identifiers) then
        payload.identifiers = ctx.identifiers
    end
    return payload
end

local function parse_curl_output(stdout)
    if type(stdout) ~= "string" then
        return nil, ""
    end
    local body, code = stdout:match("^(.*)\n" .. HTTP_MARKER .. "(%d+)%s*$")
    if not code then
        body, code = stdout:match("^(.*)" .. HTTP_MARKER .. "(%d+)%s*$")
    end
    if not code then
        return nil, stdout
    end
    return tonumber(code), trim(body)
end

local function is_configured()
    return trim(opts.server_url) ~= "" and trim(opts.api_key) ~= ""
end

local flush_queue -- forward declaration

local function schedule_flush(delay)
    if flush_timer then
        flush_timer:kill()
        flush_timer = nil
    end
    flush_timer = mp.add_timeout(delay, function()
        flush_timer = nil
        flush_queue(true)
    end)
end

flush_queue = function(silent)
    if is_flushing then
        return
    end
    Queue.reload_into(queue_path, queue_state, deps)
    local _, sendable, rejected = Queue.count_pending(queue_state)
    if sendable == 0 then
        if not silent then
            if rejected > 0 then
                osd(string.format("%d item(s) rejected (check dango.json/logs). Alt+d for details", rejected), 4)
            else
                osd("Queue is empty", 2)
            end
        end
        return
    end

    if not is_configured() then
        if not silent then
            osd("Configure server_url and api_key in script-opts/dango.conf", 4)
        end
        return
    end

    local now = os.time()
    if silent and queue_state.next_retry_at > now then
        schedule_flush(math.max(1, queue_state.next_retry_at - now))
        return
    end

    local entry_idx, entry = Queue.next_sendable(queue_state)
    if not entry then
        return
    end

    -- Refresh metadata and identifiers from dango.json / path on retry or when IDs are missing
    if entry.file_path and entry.payload and (entry.refresh_sidecar or not Sidecar.has_identifiers(entry.payload.identifiers)) then
        local refreshed_sidecar = Sidecar.resolve_for_file(entry.file_path, entry.payload.season, deps)
        local path_ids = Parser.extract_ids_from_text(entry.file_path, {})
        local merged_ids = {}
        if type(entry.payload.identifiers) == "table" then
            for k, v in pairs(entry.payload.identifiers) do merged_ids[k] = v end
        end
        for k, v in pairs(path_ids) do merged_ids[k] = v end
        for k, v in pairs(refreshed_sidecar.identifiers or {}) do merged_ids[k] = v end
        local modified = false
        if entry.refresh_sidecar then
            entry.refresh_sidecar = nil
            modified = true
        end
        if Sidecar.has_identifiers(merged_ids) then
            entry.payload.identifiers = merged_ids
            modified = true
        end
        if refreshed_sidecar.title then
            entry.payload.title = refreshed_sidecar.title
            modified = true
        end
        if refreshed_sidecar.media_type then
            entry.payload.media_type = refreshed_sidecar.media_type
            modified = true
        end
        if refreshed_sidecar.video_format == "movie" then
            entry.payload.video_format = "movie"
            entry.payload.season = 1
            entry.payload.episode = 1
            modified = true
        elseif refreshed_sidecar.video_format == "series" then
            entry.payload.video_format = "series"
            modified = true
        end
        local is_movie = (entry.payload.media_type == "movie" or entry.payload.video_format == "movie")
        if not is_movie then
            if refreshed_sidecar.season and refreshed_sidecar.season >= 0 then
                entry.payload.season = refreshed_sidecar.season
                modified = true
            end
            if refreshed_sidecar.episode_offset then
                local reparsed = Parser.parse_media(entry.file_path, nil, 0)
                if reparsed and reparsed.episode then
                    local next_ep = reparsed.episode + refreshed_sidecar.episode_offset
                    if next_ep > 0 then
                        entry.payload.episode = next_ep
                        modified = true
                    end
                end
            end
        end
        if modified then
            Queue.save(queue_path, queue_state, deps)
        end
    end

    local encoded_body, err = utils.format_json(entry.payload)
    if not encoded_body then
        Queue.apply_result(queue_path, queue_state, entry_idx, "rejected", err or "encode error", deps)
        return
    end

    is_flushing = true
    local endpoint = build_scrobble_endpoint(opts.server_url)

    mp.command_native_async({
        name = "subprocess",
        playback_only = false,
        capture_stdout = true,
        capture_stderr = true,
        stdin_data = build_curl_config(opts.api_key, encoded_body),
        args = {
            opts.curl_bin,
            "-sS",
            "-m", "10",
            "-X", "POST",
            "-K", "-",
            "-H", "Accept: application/json",
            "-H", "Content-Type: application/json",
            "-H", "User-Agent: " .. USER_AGENT,
            "-w", "\n" .. HTTP_MARKER .. "%{http_code}",
            endpoint,
        },
    }, function(success, result, cb_err)
        is_flushing = false

        local http_code, body
        if success and result and result.status == 0 then
            http_code, body = parse_curl_output(result.stdout)
        else
            local stderr = result and result.stderr or cb_err or "curl failed"
            http_code, body = 0, stderr
        end

        local kind, detail = Queue.classify_response(http_code, body, deps.json_decode)
        local ok = Queue.apply_result(queue_path, queue_state, entry_idx, kind, detail, deps)

        if ok then
            local p = entry.payload
            local label = p.title or "item"
            if p.media_type == "movie" or p.video_format == "movie" then
                label = label .. " (Movie)"
            elseif p.episode then
                label = string.format("%s S%02dE%02d", label, p.season or 1, p.episode)
            end
            msg.info("Synced: " .. label)
            if not silent or opts.osd_messages then
                osd("Synced: " .. label, 3)
            end
            -- Cache successful folder match only for dedicated series/anime folders (never movies or generic roots like Downloads).
            if entry.file_path and p.media_type ~= "movie" and p.video_format ~= "movie" and type(p.identifiers) == "table" and Sidecar.has_identifiers(p.identifiers) then
                local dir, parent_name = Parser.folder_names(entry.file_path)
                local sidecar_check = Sidecar.resolve_for_file(entry.file_path, p.season, deps)
                if dir ~= "" and not is_generic_folder(parent_name) and not has_per_file_sidecar(sidecar_check.sources, entry.file_path) then
                    matches_cache = Sidecar.load_matches(matches_path, deps)
                    Sidecar.save_match(matches_path, matches_cache, dir, {
                        title = p.title,
                        media_type = p.media_type,
                        season = p.season,
                        identifiers = p.identifiers,
                    }, deps)
                end
            end
            local _, rem_sendable = Queue.count_pending(queue_state)
            if rem_sendable > 0 then
                schedule_flush(0.25)
            end
        elseif kind == "rejected" then
            msg.warn("Dango rejected scrobble: " .. tostring(detail))
            osd("Rejected (" .. tostring(http_code) .. "): check IDs / Routing", 4)
            local _, rem_sendable = Queue.count_pending(queue_state)
            if rem_sendable > 0 then
                schedule_flush(0.25)
            end
        elseif kind == "auth_error" then
            msg.error("Dango auth error: " .. tostring(detail))
            osd("Invalid API key or permission denied (" .. tostring(http_code) .. ")", 4)
        else
            msg.info("Dango offline/deferred (" .. tostring(detail) .. "), queued: " .. tostring(#queue_state.queue))
            if not silent then
                osd("Queued offline (" .. tostring(#queue_state.queue) .. " pending)", 3)
            end
            schedule_flush(math.max(5, opts.retry_interval))
        end
    end)
end

local function enqueue_current(force, reason)
    if not session.active then
        return false
    end
    local live_duration = mp.get_property_number("duration", 0) or 0
    if force or not session.ctx or ((session.ctx.duration or 0) <= 0 and live_duration > 0) then
        local ctx, err_reason = build_current_context()
        if not ctx then
            if force then
                osd("Cannot scrobble: " .. tostring(err_reason), 3)
            end
            return false
        end
        session.ctx = ctx
        session.ignored = false
        session.ignore_reason = nil
    end

    local ctx = session.ctx
    if not ctx.title or ctx.title == "" then
        if force then
            osd("Missing media title", 3)
        end
        return false
    end
    local is_movie_playback = (ctx.media_type == "movie" or ctx.video_format == "movie")
    if not is_movie_playback and (not ctx.episode or ctx.episode <= 0) then
        if force then
            osd("Could not detect episode number", 3)
        end
        return false
    end

    local payload = build_scrobble_payload(ctx)
    local added, status = Queue.enqueue(queue_path, queue_state, ctx.path, payload, force, deps)
    if added then
        session.scrobbled = true
        msg.info(string.format("Queued (%s): %s (%s)", tostring(reason), ctx.title, is_movie_playback and "movie" or tostring(ctx.episode)))
        flush_queue(not force)
        return true
    elseif force then
        osd("Already queued (" .. tostring(status) .. ")", 2)
    end
    return false
end

local function check_watch_progress()
    if not session.active or session.ignored or session.scrobbled then
        return
    end
    if not session.ctx then
        return
    end
    local duration = session.duration
    if not duration or duration <= 0 then
        duration = mp.get_property_number("duration", 0) or 0
        session.duration = duration
    end
    if duration < opts.min_duration then
        return
    end

    local pct = mp.get_property_number("percent-pos", 0) or 0
    local ratio = session.watched_seconds / duration
    if pct >= opts.watch_threshold and ratio >= opts.min_watched_ratio then
        enqueue_current(false, "threshold")
    end
end

mp.add_periodic_timer(2, function()
    if not session.active or session.ignored or session.paused then
        return
    end
    local spd = mp.get_property_number("speed", 1) or 1
    if spd < 0 then
        spd = 0
    elseif spd > 2.5 then
        spd = 2.5
    end
    session.watched_seconds = session.watched_seconds + (2 * spd)
    check_watch_progress()
end)

mp.observe_property("pause", "bool", function(_, val)
    session.paused = (val == true)
end)

mp.register_event("file-loaded", function()
    session = {
        active = true,
        path = mp.get_property("path") or "",
        dir = "",
        duration = mp.get_property_number("duration", 0) or 0,
        watched_seconds = 0,
        paused = mp.get_property_bool("pause", false),
        scrobbled = false,
        ignored = false,
        ignore_reason = nil,
        ctx = nil,
    }

    local ctx, reason = build_current_context()
    if not ctx then
        session.ignored = true
        session.ignore_reason = reason
        msg.debug("Skipping file (" .. tostring(reason) .. "): " .. tostring(session.path))
    else
        session.ctx = ctx
        session.dir = ctx.dir
        local ep_label = (ctx.media_type == "movie" or ctx.video_format == "movie") and "Movie"
            or string.format("S%sE%s", tostring(ctx.season or "-"), tostring(ctx.episode or "-"))
        msg.info(string.format(
            "Detected: %s | type=%s | %s | sidecar=%s",
            tostring(ctx.title),
            tostring(ctx.media_type),
            ep_label,
            tostring(ctx.has_sidecar)
        ))
    end

    local _, sendable = Queue.count_pending(queue_state)
    if sendable > 0 then
        schedule_flush(1.0)
    end
end)

mp.register_event("end-file", function(ev)
    if session.active and not session.ignored and not session.scrobbled then
        if ev and ev.reason == "eof" and session.duration >= opts.min_duration then
            local ratio = session.watched_seconds / session.duration
            if ratio >= opts.min_watched_ratio then
                enqueue_current(false, "eof")
            end
        else
            check_watch_progress()
        end
    end
    session.active = false
end)

mp.add_key_binding("Ctrl+u", "dango-scrobble-now", function()
    enqueue_current(true, "manual")
end)

mp.add_key_binding("Ctrl+Alt+u", "dango-sync-queue", function()
    Queue.reload_into(queue_path, queue_state, deps)
    local reset = Queue.retry_rejected(queue_path, queue_state, deps)
    if reset > 0 then
        osd("Retrying " .. tostring(reset) .. " rejected item(s)...", 2)
    end
    queue_state.next_retry_at = 0
    flush_queue(false)
end)

mp.add_key_binding("Alt+d", "dango-show-status", function()
    local total, sendable, rejected = Queue.count_pending(queue_state)
    if not session.active then
        osd(string.format("Idle | Queue: %d (%d pending, %d rejected)", total, sendable, rejected), 4)
        return
    end
    local fresh_ctx, fresh_err = build_current_context()
    if fresh_ctx then
        session.ctx = fresh_ctx
        session.ignored = false
        session.ignore_reason = nil
    elseif fresh_err then
        session.ignored = true
        session.ignore_reason = fresh_err
    end
    if session.ignored then
        osd(string.format("Ignored (%s) | Queue: %d", tostring(session.ignore_reason), total), 4)
        return
    end
    local ctx = session.ctx or {}
    local ids = ctx.identifiers or {}
    local id_parts = {}
    for _, k in ipairs({ "anilist_id", "mal_id", "tvdb_id", "tmdb_id", "imdb_id" }) do
        if ids[k] then
            id_parts[#id_parts + 1] = k .. "=" .. tostring(ids[k])
        end
    end
    local id_str = #id_parts > 0 and table.concat(id_parts, ", ") or "none (add dango.json if needed)"
    local ep_str = (ctx.media_type == "movie" or ctx.video_format == "movie") and "Movie"
        or string.format("S%02dE%02d", ctx.season or 1, ctx.episode or 0)
    local line = string.format(
        "%s (%s) [%s]\nIDs: %s\nScrobbled: %s | Queue: %d (%d rejected)",
        tostring(ctx.title or "?"),
        tostring(ctx.media_type or "?"),
        ep_str,
        id_str,
        tostring(session.scrobbled),
        total,
        rejected
    )
    mp.osd_message("[Dango]\n" .. line, 5)
end)

mp.add_key_binding("Ctrl+Alt+t", "dango-test-connection", function()
    if not is_configured() then
        osd("Configure server_url and api_key in script-opts/dango.conf", 4)
        return
    end
    local url = build_auth_me_endpoint(opts.server_url)
    mp.command_native_async({
        name = "subprocess",
        playback_only = false,
        capture_stdout = true,
        capture_stderr = true,
        stdin_data = build_curl_config(opts.api_key, nil),
        args = {
            opts.curl_bin,
            "-sS",
            "-m", "8",
            "-K", "-",
            "-H", "Accept: application/json",
            "-H", "User-Agent: " .. USER_AGENT,
            "-w", "\n" .. HTTP_MARKER .. "%{http_code}",
            url,
        },
    }, function(success, result, cb_err)
        if not success or not result or result.status ~= 0 then
            osd("Connection failed: " .. tostring(result and result.stderr or cb_err), 4)
            return
        end
        local code, body = parse_curl_output(result.stdout)
        if code and code >= 200 and code < 300 then
            osd("Connected to Dango (HTTP " .. tostring(code) .. ")", 3)
        else
            osd("Connection error HTTP " .. tostring(code) .. ": " .. tostring(body):sub(1, 120), 4)
        end
    end)
end)
