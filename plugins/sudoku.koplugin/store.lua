-- store.lua: Persistenza locale JSON + Sync Cloudflare Worker (LuaSec TLS 1.2+/SNI, diagnostica reale)
local DataStorage = require("datastorage")
local json = require("json")
local Engine = dofile((debug.getinfo(1, "S").source:sub(2):match("^(.*)/")) .. "/engine.lua")

local Store = {}

function Store.state_path()
    return DataStorage:getSettingsDir() .. "/sudoku_sync_state.json"
end

function Store.config_path()
    return DataStorage:getSettingsDir() .. "/sudoku_sync_config.json"
end

function Store.diag_path()
    return DataStorage:getSettingsDir() .. "/sudoku_sync_last.log"
end

function Store.default_state()
    return {
        schema_version = 1,
        updated_at = 0,
        device_id = "tolino",
        status = "idle",
        seed = 0,
        difficulty = "hard",
        elapsed_seconds = 0,
        initial_grid = string.rep("0", 81),
        current_grid = string.rep("0", 81),
        solution_grid = "",
        notes_mask = Engine.empty_notes(),
        best_times = { hard = 0, very_hard = 0, extreme = 0 },
        solved_counts = { hard = 0, very_hard = 0, extreme = 0 },
        history = { hard = {}, very_hard = {}, extreme = {} },
        slots = {
            hard = { active = false, status = "idle", seed = 0, elapsed_seconds = 0, initial_grid = string.rep("0", 81), current_grid = string.rep("0", 81), solution_grid = "", notes_mask = Engine.empty_notes() },
            very_hard = { active = false, status = "idle", seed = 0, elapsed_seconds = 0, initial_grid = string.rep("0", 81), current_grid = string.rep("0", 81), solution_grid = "", notes_mask = Engine.empty_notes() },
            extreme = { active = false, status = "idle", seed = 0, elapsed_seconds = 0, initial_grid = string.rep("0", 81), current_grid = string.rep("0", 81), solution_grid = "", notes_mask = Engine.empty_notes() },
        },
        digit_font = 0,
        menu_diff = "hard",
    }
end

local function normalize_slot(s)
    if type(s) ~= "table" then
        return { active = false, status = "idle", seed = 0, elapsed_seconds = 0, initial_grid = string.rep("0", 81), current_grid = string.rep("0", 81), solution_grid = "", notes_mask = Engine.empty_notes() }
    end
    local nm = {}
    local src_nm = type(s.notes_mask) == "table" and s.notes_mask or {}
    for i = 1, 81 do nm[i] = math.floor(tonumber(src_nm[i]) or 0) end
    local init_s = tostring(s.initial_grid or string.rep("0", 81))
    local curr_s = tostring(s.current_grid or init_s)
    if #init_s ~= 81 then init_s = string.rep("0", 81) end
    if #curr_s ~= 81 then curr_s = init_s end
    local active = (s.active == true) or (s.status == "playing" or s.status == "paused")
    if s.status == "won" then active = false end
    return {
        active = active,
        status = s.status or (active and "playing" or "idle"),
        seed = math.floor(tonumber(s.seed) or 0),
        elapsed_seconds = math.max(0, math.floor(tonumber(s.elapsed_seconds) or 0)),
        initial_grid = init_s,
        current_grid = curr_s,
        solution_grid = tostring(s.solution_grid or ""),
        notes_mask = nm,
    }
end

function Store.normalize(raw)
    local st = Store.default_state()
    if type(raw) ~= "table" then return st end
    st.schema_version = 1
    st.updated_at = math.floor(tonumber(raw.updated_at) or 0)
    st.device_id = tostring(raw.device_id or "tolino")
    st.difficulty = Engine.norm_diff(raw.difficulty)
    st.menu_diff = Engine.norm_diff(raw.menu_diff or st.difficulty)
    st.digit_font = math.floor(tonumber(raw.digit_font) or 0) % 4
    st.status = tostring(raw.status or "idle")
    st.seed = math.floor(tonumber(raw.seed) or 0)
    st.elapsed_seconds = math.max(0, math.floor(tonumber(raw.elapsed_seconds) or 0))
    st.initial_grid = (type(raw.initial_grid) == "string" and #raw.initial_grid == 81) and raw.initial_grid or string.rep("0", 81)
    st.current_grid = (type(raw.current_grid) == "string" and #raw.current_grid == 81) and raw.current_grid or st.initial_grid
    st.solution_grid = tostring(raw.solution_grid or "")

    local nm = type(raw.notes_mask) == "table" and raw.notes_mask or {}
    for i = 1, 81 do st.notes_mask[i] = math.floor(tonumber(nm[i]) or 0) end

    local map_best = type(raw.best_times) == "table" and raw.best_times or {}
    local map_cnt = type(raw.solved_counts) == "table" and raw.solved_counts or {}
    local map_hist = type(raw.history) == "table" and raw.history or {}

    for k, v in pairs(map_best) do
        local nk = Engine.norm_diff(k)
        local n = math.floor(tonumber(v) or 0)
        if n > 0 and (st.best_times[nk] == 0 or n < st.best_times[nk]) then
            st.best_times[nk] = n
        end
    end
    for k, v in pairs(map_cnt) do
        local nk = Engine.norm_diff(k)
        local n = math.floor(tonumber(v) or 0)
        if n > st.solved_counts[nk] then st.solved_counts[nk] = n end
    end
    for k, v in pairs(map_hist) do
        if type(v) == "table" then
            local nk = Engine.norm_diff(k)
            local arr = {}
            for i = 1, math.min(100, #v) do
                local n = math.floor(tonumber(v[i]) or 0)
                if n > 0 then arr[#arr + 1] = n end
            end
            if #arr > #st.history[nk] then
                st.history[nk] = arr
            end
        end
    end

    if type(raw.slots) == "table" then
        for _, d in ipairs(Engine.DIFFS) do
            st.slots[d] = normalize_slot(raw.slots[d])
        end
    elseif st.initial_grid ~= string.rep("0", 81) and (st.status == "playing" or st.status == "paused") then
        st.slots[st.difficulty] = normalize_slot({
            active = true,
            status = st.status,
            seed = st.seed,
            elapsed_seconds = st.elapsed_seconds,
            initial_grid = st.initial_grid,
            current_grid = st.current_grid,
            solution_grid = st.solution_grid,
            notes_mask = st.notes_mask,
        })
    end

    return st
end

function Store.sync_top_level_from_slot(st, diff)
    diff = Engine.norm_diff(diff or st.difficulty)
    local slot = st.slots[diff]
    if not slot then return end
    st.difficulty = diff
    st.seed = slot.seed
    st.elapsed_seconds = slot.elapsed_seconds
    st.initial_grid = slot.initial_grid
    st.current_grid = slot.current_grid
    st.solution_grid = slot.solution_grid
    st.status = slot.status
    st.notes_mask = {}
    for i = 1, 81 do st.notes_mask[i] = slot.notes_mask[i] or 0 end
end

local function read_file(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

local function write_file_atomic(path, data)
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "w")
    if not f then
        local f2 = io.open(path, "w")
        if not f2 then return false end
        f2:write(data)
        f2:close()
        return true
    end
    f:write(data)
    f:close()
    os.remove(path)
    local ok = os.rename(tmp, path)
    if not ok then
        local f2 = io.open(path, "w")
        if f2 then f2:write(data); f2:close(); os.remove(tmp); return true end
        return false
    end
    return true
end

local function write_diag(line)
    pcall(function()
        local f = io.open(Store.diag_path(), "w")
        if f then
            f:write(os.date("%Y-%m-%d %H:%M:%S ") .. tostring(line) .. "\n")
            f:close()
        end
    end)
end

function Store.load_state()
    local raw = read_file(Store.state_path())
    if not raw or raw == "" then return Store.default_state() end
    local ok, decoded = pcall(json.decode, raw)
    if not ok or type(decoded) ~= "table" then return Store.default_state() end
    return Store.normalize(decoded)
end

function Store.save_state(st, touch_timestamp)
    if touch_timestamp ~= false then
        st.updated_at = os.time()
        st.device_id = "tolino"
    end
    local ok, encoded = pcall(json.encode, st)
    if not ok or not encoded then return false end
    return write_file_atomic(Store.state_path(), encoded)
end

function Store.load_config()
    local raw = read_file(Store.config_path())
    if not raw or raw == "" then return nil end
    local ok, decoded = pcall(json.decode, raw)
    if not ok or type(decoded) ~= "table" then return nil end
    local url = tostring(decoded.url or ""):match("^%s*(.-)%s*$")
    local token = tostring(decoded.token or ""):match("^%s*(.-)%s*$")
    if url == "" or url:find("<tuo%-worker>", 1) then return nil end
    return { url = url, token = token }
end

function Store.save_config(url, token)
    local data = json.encode({ url = tostring(url or ""), token = tostring(token or "") })
    return write_file_atomic(Store.config_path(), data)
end

-- Unione monotonica di due array di tempi (multiset union: mantiene il massimo conteggio per ogni tempo, max 100)
local function merge_histories(a, b)
    local cnt_a, cnt_b = {}, {}
    local order = {}
    local seen = {}
    local function add_list(list, cnt)
        for _, v in ipairs(list or {}) do
            local n = math.floor(tonumber(v) or 0)
            if n > 0 then
                cnt[n] = (cnt[n] or 0) + 1
                if not seen[n] then
                    seen[n] = true
                    order[#order + 1] = n
                end
            end
        end
    end
    add_list(a, cnt_a)
    add_list(b, cnt_b)

    -- Mantiene l'ordine base della lista piu' lunga e aggiunge in coda i tempi extra dell'altra
    local base = (#(a or {}) >= #(b or {})) and (a or {}) or (b or {})
    local out = {}
    local used = {}
    for _, v in ipairs(base) do
        local n = math.floor(tonumber(v) or 0)
        if n > 0 then
            out[#out + 1] = n
            used[n] = (used[n] or 0) + 1
        end
    end
    for _, n in ipairs(order) do
        local target = math.max(cnt_a[n] or 0, cnt_b[n] or 0)
        while (used[n] or 0) < target do
            out[#out + 1] = n
            used[n] = (used[n] or 0) + 1
        end
    end
    while #out > 100 do
        table.remove(out, 1)
    end
    return out
end

local function records_differ(a, b)
    for _, d in ipairs(Engine.DIFFS) do
        if (a.best_times[d] or 0) ~= (b.best_times[d] or 0) then return true end
        if (a.solved_counts[d] or 0) ~= (b.solved_counts[d] or 0) then return true end
        local ha, hb = a.history[d] or {}, b.history[d] or {}
        if #ha ~= #hb then return true end
        for i = 1, #ha do
            if ha[i] ~= hb[i] then return true end
        end
    end
    return false
end

-- Merge monotonico record + LWW su slot/stato top-level
function Store.merge(local_st, remote_st)
    local loc = Store.normalize(local_st)
    local rem = Store.normalize(remote_st)

    local remote_newer = (rem.updated_at > loc.updated_at)
    local winner = remote_newer and rem or loc
    local merged = Store.normalize(winner)

    for _, d in ipairs(Engine.DIFFS) do
        local mh = merge_histories(loc.history[d], rem.history[d])
        merged.history[d] = mh

        local min_h = 0
        for _, v in ipairs(mh) do
            if v > 0 and (min_h == 0 or v < min_h) then min_h = v end
        end

        local best = 0
        for _, cand in ipairs({ loc.best_times[d] or 0, rem.best_times[d] or 0, min_h }) do
            if cand > 0 and (best == 0 or cand < best) then best = cand end
        end
        merged.best_times[d] = best
        merged.solved_counts[d] = math.max(loc.solved_counts[d] or 0, rem.solved_counts[d] or 0, #mh)
    end

    return merged, remote_newer
end

-- Richiesta HTTP/HTTPS con LuaSec (OpenSSL 1.1.1 -> TLS 1.2/1.3 + SNI nativo) e diagnostica errori reale
local function http_request(method, url, token, body)
    local ok_su, socketutil = pcall(require, "socketutil")
    local ok_ltn, ltn12 = pcall(require, "ltn12")
    if not ok_ltn then return nil, "ltn12 non disponibile" end

    local is_https = url:sub(1, 8):lower() == "https://"
    local ok_mod, mod = pcall(require, is_https and "ssl.https" or "socket.http")
    if not ok_mod then return nil, "Modulo HTTP/TLS non disponibile" end

    local resp_chunks = {}
    -- Chiavi header lowercase (richieste da LuaSocket http.lua per headers["content-length"])
    local headers = {
        ["accept"] = "application/json",
        ["connection"] = "close",
        ["user-agent"] = "SudokuTolino/1.1 (KOReader)",
    }
    if token and token ~= "" then
        headers["authorization"] = "Bearer " .. token
    end
    local req = {
        url = url,
        method = method,
        headers = headers,
        sink = ltn12.sink.table(resp_chunks),
    }
    if is_https then
        -- Stessa config di common/ssl/https.lua (OpenSSL 1.1.1 -> TLS 1.2/1.3 + sni(host) automatico)
        req.protocol = "any"
        req.options = { "all", "no_sslv2", "no_sslv3", "no_tlsv1" }
        req.verify = "none"
    end
    if body then
        headers["content-type"] = "application/json"
        headers["content-length"] = #body
        req.source = ltn12.source.string(body)
    end

    if ok_su and socketutil and socketutil.set_timeout then
        socketutil:set_timeout(10, 20)
    elseif mod.TIMEOUT then
        mod.TIMEOUT = 15
    end

    local ok_req, res, code, _, status_line = pcall(mod.request, req)

    if ok_su and socketutil and socketutil.reset_timeout then
        socketutil:reset_timeout()
    end

    if not ok_req then
        return nil, "Lua error: " .. tostring(res)
    end
    if not res then
        -- Restituisce l'errore TLS/socket REALE (es. timeout, wantread, closed, host not found, tls alert)
        return nil, tostring(code or "errore socket/TLS sconosciuto")
    end
    local status = tonumber(code)
    if not status then
        return nil, tostring(code or status_line or "risposta HTTP non valida")
    end
    return status, table.concat(resp_chunks), tostring(status_line or "")
end

-- Protocollo completo GET -> Merge monotonico -> PUT (con retry su 409 Conflict e codici HTTP reali)
function Store.sync_with_cloud(local_st)
    local cfg = Store.load_config()
    if not cfg then
        local m = "Sync non configurato.\nManca URL/token in sudoku_sync_config.json"
        write_diag(m)
        return false, local_st, m
    end

    local loc = Store.normalize(local_st)

    -- 1. GET sempre prima di decidere se fare PUT
    local gstatus, gbody = http_request("GET", cfg.url, cfg.token, nil)
    if not gstatus then
        local m = "GET ERRORE TLS/RETE:\n" .. tostring(gbody)
        write_diag(m)
        return false, loc, m
    end
    if gstatus == 401 or gstatus == 403 then
        local m = "GET HTTP " .. tostring(gstatus) .. ": token non valido"
        write_diag(m)
        return false, loc, m
    end

    local remote_st = nil
    if gstatus == 200 then
        if gbody and gbody ~= "" then
            local ok_dec, dec = pcall(json.decode, gbody)
            if ok_dec and type(dec) == "table" then
                remote_st = Store.normalize(dec)
            else
                local m = "GET HTTP 200 ma JSON remoto non valido"
                write_diag(m)
                return false, loc, m
            end
        end
    elseif gstatus ~= 404 then
        local m = "GET HTTP " .. tostring(gstatus) .. " inatteso"
        write_diag(m)
        return false, loc, m
    end

    -- 2. Merge monotonico dei record + LWW su slot/partita
    local merged = remote_st and select(1, Store.merge(loc, remote_st)) or Store.normalize(loc)
    local need_push = false
    if not remote_st then
        need_push = true
    elseif (loc.updated_at or 0) > (remote_st.updated_at or 0) then
        need_push = true
    elseif records_differ(merged, remote_st) then
        need_push = true
    end

    if not need_push then
        -- Remoto ha gia' stato piu' recente e tutti i record: aggiorna locale e segnala GET 200
        Store.save_state(merged, false)
        local m = string.format("GET %d OK - Nessun invio necessario\n(Stato da %s)", gstatus, tostring(remote_st.device_id or "cloud"))
        write_diag(m)
        return true, merged, m
    end

    -- 3. PUT con updated_at strettamente >= max(os.time(), remote.updated_at + 1)
    local function do_put(st_to_send, min_remote_ts)
        st_to_send.device_id = "tolino"
        local now_ts = os.time()
        local base_ts = math.max(now_ts, (st_to_send.updated_at or 0), (min_remote_ts or 0) + 1)
        st_to_send.updated_at = base_ts
        local ok_enc, payload = pcall(json.encode, st_to_send)
        if not ok_enc or not payload then
            return nil, "Errore encode JSON locale"
        end
        return http_request("PUT", cfg.url, cfg.token, payload)
    end

    local pstatus, pbody = do_put(merged, remote_st and remote_st.updated_at or 0)
    if not pstatus then
        local m = string.format("GET %d -> PUT ERRORE TLS/RETE:\n%s", gstatus, tostring(pbody))
        write_diag(m)
        return false, merged, m
    end

    -- 4. Gestione 409 Conflict: merge con il payload remoto restituito dal 409 e 1 retry automatico
    if pstatus == 409 then
        local ok_dec, dec = pcall(json.decode, pbody or "")
        if ok_dec and type(dec) == "table" then
            local conflict_rem = Store.normalize(dec)
            local merged2 = Store.merge(merged, conflict_rem)
            if records_differ(merged2, conflict_rem) or (loc.updated_at or 0) > (conflict_rem.updated_at or 0) then
                local rstatus, rbody = do_put(merged2, conflict_rem.updated_at)
                if rstatus == 200 or rstatus == 204 then
                    Store.save_state(merged2, false)
                    local m = string.format("GET %d -> PUT 409 -> RETRY %d OK\n(Salvato su Cloudflare KV)", gstatus, rstatus)
                    write_diag(m)
                    return true, merged2, m
                else
                    Store.save_state(merged2, false)
                    local m = string.format("GET %d -> PUT 409 -> RETRY ERR (%s)", gstatus, tostring(rstatus or rbody))
                    write_diag(m)
                    return false, merged2, m
                end
            else
                Store.save_state(merged2, false)
                local m = string.format("GET %d -> PUT 409 (scaricato da %s)", gstatus, tostring(conflict_rem.device_id or "cloud"))
                write_diag(m)
                return true, merged2, m
            end
        end
        local m = string.format("GET %d -> PUT 409 (payload remoto illeggibile)", gstatus)
        write_diag(m)
        return false, merged, m
    end

    if pstatus == 200 or pstatus == 204 then
        Store.save_state(merged, false)
        local m = string.format("GET %d -> PUT %d OK\n(Salvato su Cloudflare KV)", gstatus, pstatus)
        write_diag(m)
        return true, merged, m
    end

    local err_snippet = tostring(pbody or ""):sub(1, 80)
    local m = string.format("GET %d -> PUT HTTP %s ERR\n%s", gstatus, tostring(pstatus), err_snippet)
    write_diag(m)
    return false, merged, m
end

return Store
