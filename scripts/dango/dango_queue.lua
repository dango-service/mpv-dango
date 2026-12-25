-- Durable chronological offline scrobble queue for mpv-dango.
-- Preserves all queued episodes in chronological order so Dango can apply
-- per-tracker policies (latest-only for AniList/MAL, full history for Trakt/Simkl).

local M = {}

local function new_empty_state()
    return {
        version = 1,
        queue = {},
        retry_count = 0,
        next_retry_at = 0,
        last_error = "",
        last_sync_at = 0,
    }
end

local function fnv1a_32_hex(s)
    local h = 2166136261
    for i = 1, #s do
        local b = s:byte(i)
        -- Pure Lua bitwise XOR (Lua 5.1 / LuaJIT compatible without bit32)
        local x, p = 0, 1
        local a, c = h, b
        for _ = 1, 32 do
            local ra, rc = a % 2, c % 2
            if ra ~= rc then x = x + p end
            a = (a - ra) / 2
            c = (c - rc) / 2
            p = p * 2
        end
        -- Multiply mod 2^32 using split 16-bit limbs to keep exact IEEE-754 double precision
        local lo = x % 65536
        local hi = (x - lo) / 65536
        local mul_lo = lo * 16777619
        local mul_hi = (hi * 16777619) % 65536
        h = (mul_lo + mul_hi * 65536) % 4294967296
    end
    return string.format("%08x", h)
end

local function utf8_truncate(s, max_bytes)
    if #s <= max_bytes then
        return s
    end
    local cut = max_bytes
    -- Walk back while landing on a UTF-8 continuation byte (10xxxxxx = 128..191)
    while cut > 0 do
        local b = s:byte(cut)
        if not b or b < 128 or b >= 192 then
            break
        end
        cut = cut - 1
    end
    -- If the byte at cut starts a multi-byte sequence that exceeds max_bytes, step before it
    if cut > 0 then
        local b = s:byte(cut)
        local seq_len = 1
        if b >= 240 then
            seq_len = 4
        elseif b >= 224 then
            seq_len = 3
        elseif b >= 192 then
            seq_len = 2
        end
        if cut + seq_len - 1 > max_bytes then
            cut = cut - 1
        end
    end
    return s:sub(1, cut)
end

function M.build_occurrence_id(now, label)
    local clean = tostring(label or "item"):gsub("[%z\1-\31\127]", " ")
    local prefix = string.format("mpv:%d:", tonumber(now) or 0)
    local full = prefix .. clean
    if #full <= 256 then
        return full
    end
    local hash = fnv1a_32_hex(clean)
    local budget = 256 - #prefix - 9 -- ":" + 8 hex chars
    if budget <= 0 then
        return string.sub(prefix .. hash, 1, 256)
    end
    return prefix .. utf8_truncate(clean, budget) .. ":" .. hash
end

local function read_valid_disk_state(queue_path, deps)
    if not queue_path or queue_path == "" or not deps or type(deps.read_file) ~= "function" then
        return nil
    end
    local raw = deps.read_file(queue_path)
    if not raw or raw == "" then
        return nil
    end
    local ok, decoded = pcall(deps.json_decode, raw)
    if not ok or type(decoded) ~= "table" or type(decoded.queue) ~= "table" then
        return nil
    end
    return decoded
end

function M.reload_into(queue_path, state, deps)
    local disk = read_valid_disk_state(queue_path, deps)
    if not disk then
        return false
    end
    state.version = disk.version or 1
    state.queue = disk.queue
    state.retry_count = tonumber(disk.retry_count) or 0
    state.next_retry_at = tonumber(disk.next_retry_at) or 0
    state.last_error = type(disk.last_error) == "string" and disk.last_error or ""
    state.last_sync_at = tonumber(disk.last_sync_at) or 0
    return true
end

function M.load(queue_path, deps)
    if not queue_path or queue_path == "" then
        return new_empty_state()
    end
    local raw = deps.read_file(queue_path)
    if not raw or raw == "" then
        return new_empty_state()
    end
    local ok, decoded = pcall(deps.json_decode, raw)
    if not ok or type(decoded) ~= "table" then
        return new_empty_state()
    end
    if type(decoded.queue) ~= "table" then
        decoded.queue = {}
    end
    decoded.version = decoded.version or 1
    decoded.retry_count = tonumber(decoded.retry_count) or 0
    decoded.next_retry_at = tonumber(decoded.next_retry_at) or 0
    decoded.last_error = type(decoded.last_error) == "string" and decoded.last_error or ""
    decoded.last_sync_at = tonumber(decoded.last_sync_at) or 0
    return decoded
end

function M.save(queue_path, state, deps)
    if not queue_path or queue_path == "" then
        return false
    end
    local ok, encoded = pcall(deps.json_encode, state)
    if not ok or not encoded then
        return false
    end
    return deps.write_file(queue_path, encoded)
end

local function same_media_payload(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        return false
    end
    return a.title == b.title
        and a.media_type == b.media_type
        and a.video_format == b.video_format
        and a.season == b.season
        and a.episode == b.episode
end

local function same_queue_entry(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        return false
    end
    local a_occ = a.payload and a.payload.occurrence_id
    local b_occ = b.payload and b.payload.occurrence_id
    if a_occ and b_occ and a_occ == b_occ then
        return true
    end
    local same_file = (a.file_path and b.file_path and a.file_path == b.file_path)
        or (not a.file_path and not b.file_path)
    return same_file and same_media_payload(a.payload, b.payload)
end

local function merge_disk_entries(state, queue_path, deps, skip_entry)
    local disk = read_valid_disk_state(queue_path, deps)
    if not disk then
        return
    end
    for _, disk_item in ipairs(disk.queue) do
        if not (skip_entry and same_queue_entry(disk_item, skip_entry)) then
            local found = false
            for _, mem_item in ipairs(state.queue) do
                if same_queue_entry(mem_item, disk_item) then
                    found = true
                    break
                end
            end
            if not found then
                table.insert(state.queue, disk_item)
            end
        end
    end
    table.sort(state.queue, function(a, b)
        return (tonumber(a.queued_at) or 0) < (tonumber(b.queued_at) or 0)
    end)
end

function M.enqueue(queue_path, state, file_path, payload, force, deps)
    merge_disk_entries(state, queue_path, deps, nil)
    local now = deps.now()
    local replacement_idx
    for idx, item in ipairs(state.queue) do
        local same_file = (item.file_path and file_path and item.file_path == file_path)
            or (not item.file_path and same_media_payload(item.payload, payload))
        if same_file and (same_media_payload(item.payload, payload) or (force and item.rejected)) then
            if force then
                replacement_idx = idx
                break
            end
            return false, "duplicate"
        end
    end

    local entry = {
        payload = payload,
        queued_at = now,
        file_path = file_path,
    }
    if replacement_idx then
        state.queue[replacement_idx] = entry
    else
        table.insert(state.queue, entry)
    end

    local saved = M.save(queue_path, state, deps)
    return true, saved and "saved" or "save_failed"
end

function M.next_sendable(state)
    for idx, item in ipairs(state.queue) do
        if not item.rejected then
            return idx, item
        end
    end
    return nil, nil
end

function M.first_rejected(state)
    for idx, item in ipairs(state.queue) do
        if item.rejected then
            return idx, item
        end
    end
    return nil, nil
end

function M.count_pending(state)
    local sendable, rejected = 0, 0
    for _, item in ipairs(state.queue) do
        if item.rejected then
            rejected = rejected + 1
        else
            sendable = sendable + 1
        end
    end
    return #state.queue, sendable, rejected
end

function M.retry_rejected(queue_path, state, deps)
    merge_disk_entries(state, queue_path, deps, nil)
    local reset = 0
    for _, item in ipairs(state.queue) do
        if item.rejected then
            item.rejected = nil
            item.last_error = nil
            item.refresh_sidecar = true
            reset = reset + 1
        end
    end
    if reset > 0 then
        state.next_retry_at = 0
        state.retry_count = 0
        state.last_error = ""
        M.save(queue_path, state, deps)
    end
    return reset
end

function M.classify_response(http_code, body, json_decode)
    local code = tonumber(http_code)
    if code and code >= 200 and code < 300 then
        if not body or body == "" then
            return "transient", string.format("HTTP %d: empty response body", code)
        end
        if type(json_decode) ~= "function" then
            return "transient", string.format("HTTP %d: missing JSON decoder", code)
        end
        local ok, decoded = pcall(json_decode, body)
        if not ok or type(decoded) ~= "table" then
            return "transient", string.format("HTTP %d: non-JSON response: %s", code, tostring(body))
        end
        if decoded.status == "queued" or decoded.status == "unchanged" or decoded.ok == true or decoded.accepted == true then
            return "success", nil
        end
        if decoded.status == "partial" then
            return "transient", string.format("HTTP %d: partial queue acceptance: %s", code, tostring(body))
        end
        if decoded.status and decoded.status ~= "queued" then
            return "rejected", "Unexpected status: " .. tostring(decoded.status)
        end
        return "transient", string.format("HTTP %d: unconfirmed response: %s", code, tostring(body))
    end

    if code == 401 or code == 403 then
        return "auth_error", string.format("HTTP %d: %s", code, tostring(body or ""))
    end

    if code == 400 or code == 409 or code == 422 then
        return "rejected", string.format("HTTP %d: %s", code, tostring(body or ""))
    end

    if code and code > 0 then
        return "transient", string.format("HTTP %d: %s", code, tostring(body or ""))
    end

    return "transient", tostring(body or "network error")
end

function M.apply_result(queue_path, state, entry_index, kind, detail, deps)
    local now = deps.now()
    local entry = state.queue[entry_index]

    if kind == "success" then
        if entry then
            table.remove(state.queue, entry_index)
        end
        merge_disk_entries(state, queue_path, deps, entry)
        state.retry_count = 0
        state.next_retry_at = 0
        state.last_error = ""
        state.last_sync_at = now
        M.save(queue_path, state, deps)
        return true
    end

    local msg = tostring(detail or kind):sub(1, 1024)
    state.last_error = msg

    if kind == "rejected" then
        if entry then
            entry.rejected = true
            entry.last_error = msg
        end
        merge_disk_entries(state, queue_path, deps, entry)
        M.save(queue_path, state, deps)
        return false
    end

    -- transient or auth_error: keep item in queue and back off.
    merge_disk_entries(state, queue_path, deps, nil)
    state.retry_count = math.min((state.retry_count or 0) + 1, 6)
    local backoff = math.min(300, 5 * (2 ^ state.retry_count))
    state.next_retry_at = now + backoff
    M.save(queue_path, state, deps)
    return false
end

return M
