local root = assert(arg[1], "plugin directory argument required")
package.path = root .. "/?.lua;" .. package.path

local Queue = require("dango_queue")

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

-- Minimal deterministic JSON codec for standalone unit tests
local function serialize(v)
    local t = type(v)
    if t == "string" then
        return string.format("%q", v)
    elseif t == "number" or t == "boolean" then
        return tostring(v)
    elseif t == "table" then
        local is_arr = (#v > 0)
        local parts = {}
        if is_arr then
            for i = 1, #v do
                parts[#parts + 1] = serialize(v[i])
            end
            return "[" .. table.concat(parts, ",") .. "]"
        else
            for k, item in pairs(v) do
                parts[#parts + 1] = string.format("%q:%s", tostring(k), serialize(item))
            end
            return "{" .. table.concat(parts, ",") .. "}"
        end
    end
    return "null"
end

local function make_deps(initial_now)
    local files = {}
    local now_val = initial_now or 1700000000
    return {
        files = files,
        set_now = function(v) now_val = v end,
        read_file = function(p) return files[p] end,
        write_file = function(p, c) files[p] = c; return true end,
        json_decode = function(s)
            if type(s) ~= "string" or not s:match("^%s*{") then
                error("invalid json")
            end
            if s:match('"status"%s*:%s*"queued"') then return { status = "queued" } end
            if s:match('"status"%s*:%s*"unchanged"') then return { status = "unchanged" } end
            if s:match('"status"%s*:%s*"partial"') then return { status = "partial" } end
            if s:match('"status"%s*:%s*"error"') then return { status = "error" } end
            return {}
        end,
        json_encode = serialize,
        now = function() return now_val end,
    }
end

test("preserves chronological order for multiple episodes", function()
    local deps = make_deps(1000)
    local state = Queue.load("/q.json", deps)

    local ok1 = Queue.enqueue("/q.json", state, "/a/ep05.mkv", { title = "Show", media_type = "anime", season = 1, episode = 5 }, false, deps)
    deps.set_now(1010)
    local ok2 = Queue.enqueue("/q.json", state, "/a/ep06.mkv", { title = "Show", media_type = "anime", season = 1, episode = 6 }, false, deps)
    check(ok1 and ok2, "both episodes must stay queued chronologically")
    check(#state.queue == 2, "expected 2 queued items")
    check(deps.files["/q.json"] ~= nil, "queue must be persisted to disk")

    local idx, first = Queue.next_sendable(state)
    check(idx == 1 and first.payload.episode == 5, "oldest episode must be sent first")
end)

test("deduplicates identical episode unless forced", function()
    local deps = make_deps(1000)
    local state = Queue.load("/q.json", deps)

    Queue.enqueue("/q.json", state, "/a/ep05.mkv", { title = "Show", media_type = "anime", season = 1, episode = 5 }, false, deps)
    local dup, reason = Queue.enqueue("/q.json", state, "/a/ep05.mkv", { title = "Show", media_type = "anime", season = 1, episode = 5 }, false, deps)
    check(dup == false and reason == "duplicate", "expected duplicate skip")

    local forced = Queue.enqueue("/q.json", state, "/a/ep05.mkv", { title = "Show", media_type = "anime", season = 1, episode = 5 }, true, deps)
    check(forced == true and #state.queue == 1, "expected forced replacement without duplicating")
end)

test("classifies 202 queued, 400/409/422 rejected, 401 auth, 500/0 transient", function()
    local deps = make_deps(1000)
    check(Queue.classify_response(202, '{"status":"queued"}', deps.json_decode) == "success")
    check(Queue.classify_response(400, "missing id", deps.json_decode) == "rejected")
    check(Queue.classify_response(409, "routing disabled", deps.json_decode) == "rejected")
    check(Queue.classify_response(422, "fractional", deps.json_decode) == "rejected")
    check(Queue.classify_response(401, "unauthorized", deps.json_decode) == "auth_error")
    check(Queue.classify_response(503, "down", deps.json_decode) == "transient")
    check(Queue.classify_response(0, "connection refused", deps.json_decode) == "transient")
end)

test("rejected item does not block next item and can be retried", function()
    local deps = make_deps(1000)
    local state = Queue.load("/q.json", deps)

    Queue.enqueue("/q.json", state, "/a/ep01.mkv", { title = "Bad", media_type = "anime", season = 1, episode = 1 }, false, deps)
    Queue.enqueue("/q.json", state, "/b/ep02.mkv", { title = "Good", media_type = "anime", season = 1, episode = 2 }, false, deps)

    Queue.apply_result("/q.json", state, 1, "rejected", "HTTP 400: missing id", deps)
    local total, sendable, rejected = Queue.count_pending(state)
    check(total == 2 and sendable == 1 and rejected == 1, "expected 1 sendable and 1 rejected")

    local next_idx, next_item = Queue.next_sendable(state)
    check(next_idx == 2 and next_item.payload.title == "Good", "next sendable must skip rejected item")

    local reset = Queue.retry_rejected("/q.json", state, deps)
    check(reset == 1, "expected 1 item reset")
    local _, sendable_after, rejected_after = Queue.count_pending(state)
    check(sendable_after == 2 and rejected_after == 0, "expected rejected item re-enabled")
end)

test("transient failure backs off and preserves item", function()
    local deps = make_deps(1000)
    local state = Queue.load("/q.json", deps)
    Queue.enqueue("/q.json", state, "/a/ep01.mkv", { title = "Show", media_type = "anime", season = 1, episode = 1 }, false, deps)

    Queue.apply_result("/q.json", state, 1, "transient", "timeout", deps)
    check(#state.queue == 1, "item must remain queued on transient error")
    check(state.retry_count == 1 and state.next_retry_at == 1010, "expected 10s backoff")

    Queue.apply_result("/q.json", state, 1, "success", nil, deps)
    check(#state.queue == 0 and state.retry_count == 0, "expected queue cleared and retry reset")
end)

test("force re-enqueue replaces rejected entry for same file even if title changed", function()
    local deps = make_deps(1000)
    local state = Queue.load("/q.json", deps)

    Queue.enqueue("/q.json", state, "/descargas/file.mkv", { title = "Bad Name", media_type = "movie", season = 1, episode = 1 }, false, deps)
    Queue.apply_result("/q.json", state, 1, "rejected", "HTTP 400: missing_identifiers", deps)

    local ok = Queue.enqueue("/q.json", state, "/descargas/file.mkv", { title = "Dune", media_type = "movie", season = 1, episode = 1 }, true, deps)
    check(ok == true and #state.queue == 1, "expected rejected entry replaced instead of leaving stale entry")
    check(state.queue[1].payload.title == "Dune" and not state.queue[1].rejected, "expected clean refreshed entry")
end)

test("2xx empty, non-JSON, missing decoder, or unconfirmed body is transient and keeps queue item", function()
    local deps = make_deps(1000)
    local state = Queue.load("/q.json", deps)
    Queue.enqueue("/q.json", state, "/a/ep01.mkv", { title = "Show", media_type = "anime", season = 1, episode = 1 }, false, deps)

    local kind, detail = Queue.classify_response(200, "<html>login</html>", deps.json_decode)
    check(kind == "transient", "HTML 200 must be transient")
    local applied = Queue.apply_result("/q.json", state, 1, kind, detail, deps)
    check(applied == false and #state.queue == 1 and not state.queue[1].rejected, "item must remain queued on non-JSON 200")

    check(Queue.classify_response(200, "", deps.json_decode) == "transient", "empty 200 must be transient")
    check(Queue.classify_response(200, "{}", deps.json_decode) == "transient", "unconfirmed JSON 200 must be transient")
    check(Queue.classify_response(200, '{"status":"queued"}', nil) == "transient", "missing decoder must be transient")
    check(Queue.classify_response(202, '{"status":"queued"}', deps.json_decode) == "success", "202 queued must remain success")
    check(Queue.classify_response(200, '{"status":"error"}', deps.json_decode) == "rejected", "200 status error must remain rejected")
end)

test("classifies 202 unchanged as success and 202 partial as transient", function()
    local deps = make_deps(1000)
    local state = Queue.load("/q.json", deps)

    Queue.enqueue("/q.json", state, "/a/ep01.mkv", { title = "Show", media_type = "anime", season = 1, episode = 1 }, false, deps)
    local kind_unchanged, detail_unchanged = Queue.classify_response(202, '{"status":"unchanged"}', deps.json_decode)
    check(kind_unchanged == "success", "202 unchanged must be success")
    local applied_unchanged = Queue.apply_result("/q.json", state, 1, kind_unchanged, detail_unchanged, deps)
    check(applied_unchanged == true and #state.queue == 0, "unchanged item must be removed from queue")

    Queue.enqueue("/q.json", state, "/a/ep02.mkv", { title = "Show", media_type = "anime", season = 1, episode = 2 }, false, deps)
    local kind_partial, detail_partial = Queue.classify_response(202, '{"status":"partial"}', deps.json_decode)
    check(kind_partial == "transient", "202 partial must be transient")
    local applied_partial = Queue.apply_result("/q.json", state, 1, kind_partial, detail_partial, deps)
    check(applied_partial == false and #state.queue == 1 and not state.queue[1].rejected and state.next_retry_at > 1000, "partial item must stay queued with backoff")
end)

test("does not deduplicate anime movie against anime series episode 1", function()
    local deps = make_deps(1000)
    local state = Queue.load("/q.json", deps)

    local ok_movie = Queue.enqueue("/q.json", state, "/Anime/Look Back (2024).mkv", {
        title = "Look Back",
        media_type = "anime",
        video_format = "movie",
        season = 1,
        episode = 1,
    }, false, deps)
    local ok_series = Queue.enqueue("/q.json", state, "/Anime/Look Back - 01.mkv", {
        title = "Look Back",
        media_type = "anime",
        video_format = "series",
        season = 1,
        episode = 1,
    }, false, deps)

    check(ok_movie == true and ok_series == true and #state.queue == 2, "movie and series S01E01 must remain distinct")
end)

test("build_occurrence_id enforces 256-byte UTF-8 bound and strips control chars", function()
    local cjk = string.rep("あ", 110) -- 330 UTF-8 bytes
    local id1 = Queue.build_occurrence_id(1700000000, cjk .. "\n\t[GroupA].mkv")
    local id2 = Queue.build_occurrence_id(1700000000, cjk .. "\n\t[GroupB].mkv")
    check(#id1 <= 256 and #id2 <= 256, "occurrence_id must be <= 256 bytes, got " .. tostring(#id1))
    check(not id1:find("[%z\1-\31\127]"), "occurrence_id must not contain control characters")
    check(id1 ~= id2, "distinct long filenames sharing prefix must produce distinct hashed IDs")

    -- Ensure truncated prefix does not end with a dangling UTF-8 continuation or incomplete lead byte
    local prefix_part = id1:match("^mpv:%d+:(.-):%x%x%x%x%x%x%x%x$")
    check(prefix_part ~= nil, "expected hashed suffix format, got " .. id1)
    check(#prefix_part % 3 == 0, "expected truncation on clean 3-byte UTF-8 boundary, got len " .. tostring(#prefix_part))
end)

test("merges concurrent multi-instance queue entries without losing items", function()
    local files = {}
    local now_val = 1000
    local function decode_lua(s)
        local fn = assert(loadstring or load)("return " .. s)
        return fn()
    end
    local function encode_lua(v)
        local t = type(v)
        if t == "string" then
            return string.format("%q", v)
        elseif t == "number" or t == "boolean" then
            return tostring(v)
        elseif t == "table" then
            local is_arr = (#v > 0)
            local parts = {}
            if is_arr then
                for i = 1, #v do parts[#parts + 1] = encode_lua(v[i]) end
                return "{" .. table.concat(parts, ",") .. "}"
            else
                for k, item in pairs(v) do
                    parts[#parts + 1] = "[" .. encode_lua(tostring(k)) .. "]=" .. encode_lua(item)
                end
                return "{" .. table.concat(parts, ",") .. "}"
            end
        end
        return "nil"
    end
    local deps = {
        read_file = function(p) return files[p] end,
        write_file = function(p, c) files[p] = c; return true end,
        json_decode = decode_lua,
        json_encode = encode_lua,
        now = function() return now_val end,
    }

    local inst_a = Queue.load("/q.json", deps)
    local inst_b = Queue.load("/q.json", deps)

    Queue.enqueue("/q.json", inst_a, "/Anime/Show - 01.mkv", {
        title = "Show", media_type = "anime", video_format = "series", season = 1, episode = 1,
        occurrence_id = "mpv:1000:ep01",
    }, false, deps)
    now_val = 1005
    Queue.enqueue("/q.json", inst_b, "/Anime/Show - 02.mkv", {
        title = "Show", media_type = "anime", video_format = "series", season = 1, episode = 2,
        occurrence_id = "mpv:1005:ep02",
    }, false, deps)

    -- Instance A finishes Ep 1 using its stale in-memory state; Ep 2 from Instance B must survive!
    Queue.apply_result("/q.json", inst_a, 1, "success", nil, deps)
    local reloaded = Queue.load("/q.json", deps)
    check(#reloaded.queue == 1, "expected Instance B entry preserved, got " .. tostring(#reloaded.queue))
    check(reloaded.queue[1].payload.episode == 2, "expected Ep 2 preserved")
end)

print(string.format("All %d queue tests passed.", count))
