-- renderer.lua: Rendering E-Ink 480x800 fedele a StickyHomeLayout.h (20% / 60% / 20%)
local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local RenderText = require("ui/rendertext")
local Screen = require("device").screen

local Renderer = {}

local BASE_W, BASE_H = 480, 800
local BLACK = Blitbuffer.COLOR_BLACK
local WHITE = Blitbuffer.COLOR_WHITE
local GRAY_DARK = Blitbuffer.COLOR_GRAY_4
local GRAY_LIGHT = Blitbuffer.COLOR_GRAY_D

local DAYS_IT = { [0] = "Dom", "Lun", "Mar", "Mer", "Gio", "Ven", "Sab" }
local MONTHS_IT = { "Gen", "Feb", "Mar", "Apr", "Mag", "Giu", "Lug", "Ago", "Set", "Ott", "Nov", "Dic" }

function Renderer.layout(screen_w, screen_h)
    local scale = math.min(screen_w / BASE_W, screen_h / BASE_H)
    local lw = math.floor(BASE_W * scale)
    local lh = math.floor(BASE_H * scale)
    local ox = math.floor((screen_w - lw) / 2)
    local oy = math.floor((screen_h - lh) / 2)
    return { scale = scale, ox = ox, oy = oy, w = lw, h = lh, sw = screen_w, sh = screen_h }
end

local function sx(L, x) return L.ox + math.floor(x * L.scale + 0.5) end
local function sy(L, y) return L.oy + math.floor(y * L.scale + 0.5) end

local function rect(bb, L, x, y, w, h, color)
    bb:paintRect(sx(L, x), sy(L, y), math.max(1, math.floor(w * L.scale + 0.5)), math.max(1, math.floor(h * L.scale + 0.5)), color)
end

local function border(bb, L, x, y, w, h, thick, color)
    local t = math.max(1, math.floor(thick * L.scale + 0.5))
    local px, py = sx(L, x), sy(L, y)
    local pw = math.max(1, math.floor(w * L.scale + 0.5))
    local ph = math.max(1, math.floor(h * L.scale + 0.5))
    color = color or BLACK
    bb:paintRect(px, py, pw, t, color)
    bb:paintRect(px, py + ph - t, pw, t, color)
    bb:paintRect(px, py, t, ph, color)
    bb:paintRect(px + pw - t, py, t, ph, color)
end

local UI_REGULAR = { "noto/NotoSans-Regular.ttf", "cfont", "ffont" }
local UI_BOLD    = { "noto/NotoSans-Bold.ttf", "tfont", "cfont" }

local function resolve_face(candidates, size_arg)
    for _, name in ipairs(candidates) do
        local ok, face = pcall(function() return Font:getFace(name, size_arg) end)
        if ok and face and face.ftface then return face end
    end
    return Font:getFace("cfont", size_arg)
end

local function get_face(L, role, base_px)
    local target_px = math.max(8, base_px * L.scale)
    local dpi_scale = 1
    if Screen and type(Screen.scaleBySize) == "function" then
        local ok_s, s100 = pcall(function() return Screen:scaleBySize(100) end)
        if ok_s and type(s100) == "number" and s100 > 0 then dpi_scale = s100 / 100 end
    end
    local unscaled = math.max(6, math.floor((target_px / dpi_scale) + 0.5))
    local face = resolve_face(role == "bold" and UI_BOLD or UI_REGULAR, unscaled)
    return { face = face, px = target_px }
end

local function cap_off(fw)
    return math.floor(((fw and fw.px) or 14) * 0.36 + 0.5)
end

local function draw_left(bb, L, x, yc, str, fw, color)
    RenderText:renderUtf8Text(bb, sx(L, x), sy(L, yc) + cap_off(fw), fw.face, str, false, false, color or BLACK)
end

local function draw_right(bb, L, xr, yc, str, fw, color)
    local m = RenderText:sizeUtf8Text(0, 2000, fw.face, str, false, false)
    RenderText:renderUtf8Text(bb, sx(L, xr) - m.x, sy(L, yc) + cap_off(fw), fw.face, str, false, false, color or BLACK)
end

local function draw_center(bb, L, x, y, w, h, str, fw, color)
    local m = RenderText:sizeUtf8Text(0, 2000, fw.face, str, false, false)
    local pw = math.floor(w * L.scale + 0.5)
    local ph = math.floor(h * L.scale + 0.5)
    local tx = sx(L, x) + math.floor((pw - m.x) / 2 + 0.5)
    local ty = sy(L, y) + math.floor(ph / 2) + cap_off(fw)
    RenderText:renderUtf8Text(bb, tx, ty, fw.face, str, false, false, color or BLACK)
end

local function truncate_text(fw, str, max_px_base, L)
    str = tostring(str or "")
    local limit = max_px_base * L.scale
    local m = RenderText:sizeUtf8Text(0, 2000, fw.face, str, false, false)
    if m.x <= limit then return str end
    local out = str
    while #out > 3 do
        out = out:sub(1, #out - 1)
        local m2 = RenderText:sizeUtf8Text(0, 2000, fw.face, out .. "...", false, false)
        if m2.x <= limit then return out .. "..." end
    end
    return out
end

-- Settimana ISO 8601 (identica a StickyHomeLayout.h)
local function iso_week_number(t)
    local yday = (t.yday or 1) - 1
    local wday_sun0 = (t.wday or 1) - 1
    local wday = (wday_sun0 + 6) % 7
    local thursday = yday - wday + 3
    local year = t.year
    local function is_leap(y) return (y % 4 == 0 and y % 100 ~= 0) or (y % 400 == 0) end
    if thursday < 0 then
        local days_prev = is_leap(year - 1) and 366 or 365
        return math.floor((thursday + days_prev) / 7) + 1
    end
    local days_yr = is_leap(year) and 366 or 365
    if thursday >= days_yr then return 1 end
    return math.floor(thursday / 7) + 1
end

local function format_italian_date(t)
    local d = DAYS_IT[(t.wday or 1) - 1] or "Lun"
    local m = MONTHS_IT[t.month or 1] or "Gen"
    return string.format("%s %d %s %d", d, t.day or 1, m, t.year or 2026)
end

local function draw_battery_icon(bb, L, x, y, pct)
    border(bb, L, x, y, 32, 16, 2, BLACK)
    rect(bb, L, x + 32, y + 4, 4, 8, BLACK)
    local fill = math.max(0, math.min(26, math.floor((pct or 0) * 26 / 100 + 0.5)))
    if fill > 0 then
        rect(bb, L, x + 3, y + 3, fill, 10, BLACK)
    end
end

-- ============================================================
-- 1. HOME 20% / 60% / 20% (StickyHomeLayout.h)
-- ============================================================
function Renderer.draw_home(bb, L, info)
    bb:paintRect(0, 0, L.sw, L.sh, WHITE)
    local now = os.date("*t")
    local time_str = string.format("%02d:%02d", now.hour, now.min)
    local date_str = format_italian_date(now)
    local week_str = string.format("W%02d", iso_week_number(now))

    local f_clock = get_face(L, "bold", 54)
    local f_date  = get_face(L, "regular", 19)
    local f_meta  = get_face(L, "regular", 15)
    local f_btn   = get_face(L, "bold", 26)
    local f_card_t = get_face(L, "bold", 20)
    local f_card_s = get_face(L, "regular", 14)

    -- Fascia Superiore 20% (0..160, solo informativa)
    draw_left(bb, L, 16, 52, time_str, f_clock, BLACK)

    local batt = info.battery or 0
    draw_right(bb, L, 422, 38, tostring(batt) .. "%", f_date, BLACK)
    draw_battery_icon(bb, L, 428, 30, batt)

    local net_str = info.net_status or "Offline"
    draw_right(bb, L, 464, 72, net_str, f_meta, GRAY_DARK)

    -- Data italiana + Wxx sulla stessa riga, stesso font, senza bordo
    draw_left(bb, L, 16, 126, date_str, f_date, BLACK)
    draw_right(bb, L, 464, 126, week_str, f_date, BLACK)
    rect(bb, L, 16, 158, 448, 1.5, BLACK)

    -- Fascia Centrale 60% (160..640): 4 pulsanti verticali neutri (bianchi con bordo)
    local labels = { "E-Reader", "Applicazioni", "Giochi", "Impostazioni" }
    for i = 1, 4 do
        local by = 180 + (i - 1) * (98 + 16)
        local is_sel = (info.focused_btn == i)
        if is_sel then
            rect(bb, L, 16, by, 448, 98, BLACK)
            draw_center(bb, L, 16, by, 448, 98, labels[i], f_btn, WHITE)
        else
            rect(bb, L, 16, by, 448, 98, WHITE)
            border(bb, L, 16, by, 448, 98, 3, BLACK)
            draw_center(bb, L, 16, by, 448, 98, labels[i], f_btn, BLACK)
        end
    end

    -- Fascia Inferiore 20% (640..800): Card "Riprendi Lettura"
    rect(bb, L, 16, 642, 448, 1.5, BLACK)
    border(bb, L, 16, 656, 448, 128, 2, BLACK)

    local book = info.last_book
    if book and book.file then
        -- Mini copertina stilizzata
        rect(bb, L, 30, 670, 68, 100, GRAY_LIGHT)
        border(bb, L, 30, 670, 68, 100, 1.5, BLACK)
        draw_center(bb, L, 30, 670, 68, 100, book.ext or "BOOK", f_card_s, GRAY_DARK)

        draw_left(bb, L, 114, 680, "RIPRENDI LETTURA", f_card_s, GRAY_DARK)
        local title = truncate_text(f_card_t, book.title or "Libro", 332, L)
        draw_left(bb, L, 114, 708, title, f_card_t, BLACK)

        -- Barra progresso
        local pct = math.max(0, math.min(100, math.floor((book.percent or 0) * 100 + 0.5)))
        border(bb, L, 114, 732, 266, 12, 1.5, BLACK)
        local fw = math.floor(262 * pct / 100 + 0.5)
        if fw > 0 then rect(bb, L, 116, 734, fw, 8, BLACK) end
        draw_right(bb, L, 450, 738, tostring(pct) .. "%", f_card_s, BLACK)

        local sync_lbl = book.sync_label or "Tocca per aprire"
        draw_left(bb, L, 114, 762, sync_lbl, f_card_s, GRAY_DARK)
    else
        draw_center(bb, L, 16, 678, 448, 44, "Nessun libro aperto", f_card_t, BLACK)
        draw_center(bb, L, 16, 722, 448, 36, "Tocca per aprire la Libreria", f_card_s, GRAY_DARK)
    end
end

-- ============================================================
-- 2. SOTTO-MENU (Giochi / Applicazioni / Impostazioni)
-- ============================================================
function Renderer.draw_submenu(bb, L, title, items, status_msg)
    bb:paintRect(0, 0, L.sw, L.sh, WHITE)
    local f_title = get_face(L, "bold", 24)
    local f_btn   = get_face(L, "bold", 22)
    local f_sub   = get_face(L, "regular", 14)

    -- Header nero (0, 0, 480, 60) con tasto < / X
    rect(bb, L, 0, 0, 480, 60, BLACK)
    draw_left(bb, L, 20, 30, title, f_title, WHITE)
    border(bb, L, 424, 10, 44, 40, 2, WHITE)
    draw_center(bb, L, 424, 10, 44, 40, "X", f_btn, WHITE)

    for i, item in ipairs(items) do
        local by = 86 + (i - 1) * (82 + 16)
        border(bb, L, 16, by, 448, 82, 3, BLACK)
        if item.sub and item.sub ~= "" then
            draw_left(bb, L, 32, by + 28, item.label, f_btn, BLACK)
            draw_left(bb, L, 32, by + 58, item.sub, f_sub, GRAY_DARK)
        else
            draw_center(bb, L, 16, by, 448, 82, item.label, f_btn, BLACK)
        end
    end

    if status_msg and status_msg ~= "" then
        draw_center(bb, L, 16, 720, 448, 44, status_msg, f_sub, BLACK)
    end
end

-- ============================================================
-- 3. CENTRO DI CONTROLLO (Overlay 5 azioni, swipe dall'alto)
-- ============================================================
function Renderer.draw_control_center(bb, L, cc_items)
    -- Pannello alto pulito 1-bit con bordo inferiore spesso
    rect(bb, L, 0, 0, 480, 420, WHITE)
    rect(bb, L, 0, 0, 480, 56, BLACK)
    local f_hdr = get_face(L, "bold", 19)
    local f_btn = get_face(L, "bold", 20)
    draw_left(bb, L, 20, 28, "CENTRO DI CONTROLLO", f_hdr, WHITE)
    border(bb, L, 424, 8, 44, 40, 2, WHITE)
    draw_center(bb, L, 424, 8, 44, 40, "X", f_btn, WHITE)

    for i, item in ipairs(cc_items) do
        local cy = 72 + (i - 1) * (56 + 12)
        if item.active then
            rect(bb, L, 16, cy, 448, 56, BLACK)
            draw_center(bb, L, 16, cy, 448, 56, item.label, f_btn, WHITE)
        else
            rect(bb, L, 16, cy, 448, 56, WHITE)
            border(bb, L, 16, cy, 448, 56, 2.5, BLACK)
            draw_center(bb, L, 16, cy, 448, 56, item.label, f_btn, BLACK)
        end
    end
    rect(bb, L, 0, 418, 480, 4, BLACK)
end

-- ============================================================
-- 4. STANDBY MINIMALE (core-system.md §5)
-- ============================================================
function Renderer.draw_standby(bb, L)
    bb:paintRect(0, 0, L.sw, L.sh, WHITE)
    local f_big = get_face(L, "bold", 30)
    local f_sub = get_face(L, "regular", 15)
    border(bb, L, 110, 358, 260, 84, 3, BLACK)
    draw_center(bb, L, 110, 358, 260, 84, "STANDBY", f_big, BLACK)
    draw_center(bb, L, 0, 462, 480, 36, "Tocca lo schermo per tornare alla Home", f_sub, GRAY_DARK)
end

return Renderer
