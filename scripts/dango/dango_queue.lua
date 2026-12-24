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
        and a.season == b.season
        and a.episode == b.episode
end

function M.enqueue(queue_path, state, file_path, payload, force, deps)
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
    local reset = 0
    for _, item in ipairs(state.queue) do
        if item.rejected then
            item.rejected = nil
            item.last_error = nil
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
        if body and body ~= "" and json_decode then
            local ok, decoded = pcall(json_decode, body)
            if ok and type(decoded) == "table" then
                if decoded.status == "queued" or decoded.ok == true or decoded.accepted == true then
                    return "success", nil
                end
                if decoded.status and decoded.status ~= "queued" then
                    return "rejected", "Unexpected status: " .. tostring(decoded.status)
                end
            end
        end
        return "success", nil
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
        M.save(queue_path, state, deps)
        return false
    end

    -- transient or auth_error: keep item in queue and back off.
    state.retry_count = math.min((state.retry_count or 0) + 1, 6)
    local backoff = math.min(300, 5 * (2 ^ state.retry_count))
    state.next_retry_at = now + backoff
    M.save(queue_path, state, deps)
    return false
end

return M
