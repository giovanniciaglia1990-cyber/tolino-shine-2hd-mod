-- engine.lua: Logica pura Sudoku "Carta e Penna Pura" (zero aiuti automatici)
local Engine = {}

Engine.DIFFS = { "hard", "very_hard", "extreme" }

Engine.DIFF_LABEL = {
    hard = "DIFFICILE",
    very_hard = "M. DIFFICILE",
    extreme = "ESTREMO",
}

Engine.DIFF_LABEL_LONG = {
    hard = "DIFFICILE",
    very_hard = "MOLTO DIFFICILE",
    extreme = "ESTREMO",
}

Engine.DIFF_SHORT = {
    hard = "DIFF.",
    very_hard = "M.DIFF.",
    extreme = "ESTR.",
}

Engine.DIFF_SUB = {
    hard = "Coppie nude / nascoste",
    very_hard = "Triple, X-Wing, XY-Wing, Swordfish",
    extreme = "Archivio curato offline (SE 7+)",
}

-- Parametri curva log-normale globale (usati se partite vinte locali < 3)
local LOGN_PARAMS = {
    hard      = { mu = 6.65929, sigma = 0.42 }, -- ~13m
    very_hard = { mu = 7.22984, sigma = 0.45 }, -- ~23m
    extreme   = { mu = 7.78322, sigma = 0.48 }, -- ~40m
}

-- Bit helper compatibile LuaJIT / Lua 5.1 (senza operatori & | ~)
local bit = require("bit")
local band, bor, bxor, lshift = bit.band, bit.bor, bit.bxor, bit.lshift

function Engine.has_note(mask, digit)
    return band(mask or 0, lshift(1, digit - 1)) ~= 0
end

function Engine.toggle_note(mask, digit)
    return bxor(mask or 0, lshift(1, digit - 1))
end

-- Normalizza diff legacy
function Engine.norm_diff(d)
    if d == "easy" then return "hard" end
    if d == "medium" then return "very_hard" end
    if d == "hard" or d == "very_hard" or d == "extreme" then return d end
    return "hard"
end

-- Seeded PRNG deterministico (LCG 32-bit)
local function make_rng(seed)
    local s = math.floor(tonumber(seed) or os.time()) % 2147483647
    if s <= 0 then s = 1234567 end
    return function(n)
        s = (s * 48271) % 2147483647
        if n then return (s % n) + 1 end
        return s
    end
end

local function shuffle(t, rng)
    for i = #t, 2, -1 do
        local j = rng(i)
        t[i], t[j] = t[j], t[i]
    end
end

-- Converte stringa 81 char ('0'-'9') <-> array 1..81 di interi 0..9
function Engine.str_to_grid(s)
    local g = {}
    s = tostring(s or "")
    for i = 1, 81 do
        local ch = s:sub(i, i)
        local n = tonumber(ch)
        g[i] = (n and n >= 1 and n <= 9) and n or 0
    end
    return g
end

function Engine.grid_to_str(g)
    local t = {}
    for i = 1, 81 do
        local v = g and g[i] or 0
        t[i] = (v >= 1 and v <= 9) and tostring(v) or "0"
    end
    return table.concat(t)
end

-- Bitmask candidati validi per una cella
local function candidates_mask(g, idx)
    local r = math.floor((idx - 1) / 9)
    local c = (idx - 1) % 9
    local used = 0
    local row_base = r * 9
    for i = 1, 9 do
        local v = g[row_base + i]
        if v > 0 then used = bor(used, lshift(1, v - 1)) end
        local v2 = g[(i - 1) * 9 + c + 1]
        if v2 > 0 then used = bor(used, lshift(1, v2 - 1)) end
    end
    local br = math.floor(r / 3) * 3
    local bc = math.floor(c / 3) * 3
    for dr = 0, 2 do
        for dc = 0, 2 do
            local v = g[(br + dr) * 9 + bc + dc + 1]
            if v > 0 then used = bor(used, lshift(1, v - 1)) end
        end
    end
    return bxor(511, used)
end

local function popcount9(m)
    local n = 0
    for d = 1, 9 do
        if band(m, lshift(1, d - 1)) ~= 0 then n = n + 1 end
    end
    return n
end

-- Solver MRV backtracking (ritorna soluzione o nil). Se limit > 1 conta fino a limit soluzioni.
function Engine.solve_grid(input_grid, limit, rng)
    limit = limit or 1
    local g = {}
    for i = 1, 81 do g[i] = input_grid[i] or 0 end
    local count = 0
    local first_sol = nil

    local function backtrack()
        if count >= limit then return end
        local best_idx, best_mask, best_cnt = nil, 0, 10
        for i = 1, 81 do
            if g[i] == 0 then
                local m = candidates_mask(g, i)
                if m == 0 then return end
                local cnt = popcount9(m)
                if cnt < best_cnt then
                    best_cnt = cnt
                    best_idx = i
                    best_mask = m
                    if cnt == 1 then break end
                end
            end
        end
        if not best_idx then
            count = count + 1
            if not first_sol then
                first_sol = {}
                for i = 1, 81 do first_sol[i] = g[i] end
            end
            return
        end
        local digits = {}
        for d = 1, 9 do
            if band(best_mask, lshift(1, d - 1)) ~= 0 then
                digits[#digits + 1] = d
            end
        end
        if rng and #digits > 1 then shuffle(digits, rng) end
        for i = 1, #digits do
            g[best_idx] = digits[i]
            backtrack()
            if count >= limit then
                g[best_idx] = 0
                return
            end
        end
        g[best_idx] = 0
    end

    backtrack()
    return first_sol, count
end

-- Archivio curato offline di puzzle ESTREMO / base (tutti con soluzione unica)
local EXTREME_SEEDS = {
    "800000000003600000070090200050007000000045700000100030001000068008500010090000400",
    "000000907000420180000705026100904000050000040000507009920108000034059000507000000",
    "005300000800000020070010500400005300010070006003200080060500009004000030000009700",
    "100007090030020008009600500005300900010080002600004000300000010040000007007000300",
    "020000000000600003074080000000003002080040010600500000000010780500009000000000040",
}

-- Genera un nuovo puzzle deterministico dato seed e difficoltà (hard / very_hard / extreme)
function Engine.generate_puzzle(diff, seed)
    diff = Engine.norm_diff(diff)
    seed = math.floor(tonumber(seed) or (os.time() % 2000000000))
    if seed <= 0 then seed = 1234567 end
    local rng = make_rng(seed)

    if diff == "extreme" then
        -- Usa puzzle curato e applica permutazione valida (cifre / bande / pile)
        local base = Engine.str_to_grid(EXTREME_SEEDS[(seed % #EXTREME_SEEDS) + 1])
        local dmap = { 1, 2, 3, 4, 5, 6, 7, 8, 9 }
        shuffle(dmap, rng)
        local band_order = { 0, 1, 2 }
        local stack_order = { 0, 1, 2 }
        shuffle(band_order, rng)
        shuffle(stack_order, rng)
        local rows, cols = {}, {}
        for _, b in ipairs(band_order) do
            local rr = { 1, 2, 3 }; shuffle(rr, rng)
            for _, dr in ipairs(rr) do rows[#rows + 1] = b * 3 + dr end
        end
        for _, s in ipairs(stack_order) do
            local cc = { 1, 2, 3 }; shuffle(cc, rng)
            for _, dc in ipairs(cc) do cols[#cols + 1] = s * 3 + dc end
        end
        local init = {}
        for r = 1, 9 do
            for c = 1, 9 do
                local v = base[(rows[r] - 1) * 9 + cols[c]]
                init[(r - 1) * 9 + c] = v > 0 and dmap[v] or 0
            end
        end
        local sol = Engine.solve_grid(init, 1)
        return {
            seed = seed,
            difficulty = diff,
            initial_grid = Engine.grid_to_str(init),
            current_grid = Engine.grid_to_str(init),
            solution_grid = sol and Engine.grid_to_str(sol) or "",
            notes_mask = Engine.empty_notes(),
            elapsed_seconds = 0,
            status = "playing",
            active = true,
        }
    end

    -- Genera griglia completa randomica e rimuove celle preservando unicità
    local empty = {}
    for i = 1, 81 do empty[i] = 0 end
    local sol = Engine.solve_grid(empty, 1, rng)
    local init = {}
    for i = 1, 81 do init[i] = sol[i] end

    local target_clues = (diff == "hard") and 32 or 26
    local order = {}
    for i = 1, 81 do order[i] = i end
    shuffle(order, rng)

    local clues = 81
    for i = 1, 81 do
        if clues <= target_clues then break end
        local idx = order[i]
        local backup = init[idx]
        init[idx] = 0
        local _, nsol = Engine.solve_grid(init, 2)
        if nsol ~= 1 then
            init[idx] = backup
        else
            clues = clues - 1
        end
    end

    return {
        seed = seed,
        difficulty = diff,
        initial_grid = Engine.grid_to_str(init),
        current_grid = Engine.grid_to_str(init),
        solution_grid = Engine.grid_to_str(sol),
        notes_mask = Engine.empty_notes(),
        elapsed_seconds = 0,
        status = "playing",
        active = true,
    }
end

function Engine.empty_notes()
    local n = {}
    for i = 1, 81 do n[i] = 0 end
    return n
end

-- Controllo vittoria puro: tutte le 81 celle piene e ogni riga/colonna/box contiene esattamente 1..9
function Engine.is_solved(grid_str)
    local g = type(grid_str) == "table" and grid_str or Engine.str_to_grid(grid_str)
    for r = 0, 8 do
        local rm, cm = 0, 0
        for c = 0, 8 do
            local vr = g[r * 9 + c + 1]
            local vc = g[c * 9 + r + 1]
            if vr < 1 or vr > 9 or vc < 1 or vc > 9 then return false end
            rm = bor(rm, lshift(1, vr - 1))
            cm = bor(cm, lshift(1, vc - 1))
        end
        if rm ~= 511 or cm ~= 511 then return false end
    end
    for br = 0, 2 do
        for bc = 0, 2 do
            local bm = 0
            for dr = 0, 2 do
                for dc = 0, 2 do
                    local v = g[(br * 3 + dr) * 9 + bc * 3 + dc + 1]
                    bm = bor(bm, lshift(1, v - 1))
                end
            end
            if bm ~= 511 then return false end
        end
    end
    return true
end

-- Approssimazione CDF normale standard (Abramowitz & Stegun 7.1.26)
local function norm_cdf(z)
    local t = 1.0 / (1.0 + 0.2316419 * math.abs(z))
    local d = 0.39894228 * math.exp(-0.5 * z * z)
    local p = d * t * (0.31938153 + t * (-0.356563782 + t * (1.781477937 + t * (-1.821255978 + t * 1.330274429))))
    if z > 0 then return 1.0 - p else return p end
end

-- Calcolo percentile (identico a specifica §2.4)
function Engine.compute_percentile(sec, diff, history_list)
    diff = Engine.norm_diff(diff)
    sec = math.max(1, math.floor(tonumber(sec) or 1))
    history_list = history_list or {}
    local p, label
    if #history_list >= 3 then
        local ge = 0
        for i = 1, #history_list do
            if (tonumber(history_list[i]) or 0) >= sec then
                ge = ge + 1
            end
        end
        p = math.floor((ge / #history_list) * 100 + 0.5)
        label = string.format("SU %d TUE PARTITE", #history_list)
    else
        local params = LOGN_PARAMS[diff] or LOGN_PARAMS.hard
        local z = (math.log(sec) - params.mu) / params.sigma
        -- Più tempo = percentile più basso, quindi 1 - CDF(z)
        p = math.floor((1.0 - norm_cdf(z)) * 100 + 0.5)
        label = "STIMA CURVA GLOBALE"
    end
    if p < 1 then p = 1 end
    if p > 99 then p = 99 end
    local top = math.max(1, 100 - p)
    return p, top, label
end

function Engine.format_time(sec)
    if not sec or sec <= 0 then return "--:--" end
    sec = math.floor(sec)
    local m = math.floor(sec / 60)
    local s = sec % 60
    return string.format("%02d:%02d", m, s)
end

-- Top 10 ordinati crescente + media
function Engine.top10(history_list)
    local sorted = {}
    for _, v in ipairs(history_list or {}) do
        local n = tonumber(v) or 0
        if n > 0 then sorted[#sorted + 1] = n end
    end
    table.sort(sorted)
    local out = {}
    local sum = 0
    for i = 1, math.min(10, #sorted) do
        out[i] = sorted[i]
    end
    for i = 1, #sorted do sum = sum + sorted[i] end
    local avg = (#sorted > 0) and math.floor(sum / #sorted + 0.5) or 0
    return out, avg
end

return Engine
