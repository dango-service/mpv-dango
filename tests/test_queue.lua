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
            if s:match('"status"%s*:%s*"queued"') then return { status = "queued" } end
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

print(string.format("All %d queue tests passed.", count))
