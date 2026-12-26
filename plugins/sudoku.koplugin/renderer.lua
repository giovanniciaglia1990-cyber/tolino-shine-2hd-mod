-- renderer.lua: Rendering E-Ink 480x800 fedele alla specifica Sticky/Tolino (commit 78a4a47a)
local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local RenderText = require("ui/rendertext")
local Screen = require("device").screen
local Engine = dofile((debug.getinfo(1, "S").source:sub(2):match("^(.*)/")) .. "/engine.lua")

local Renderer = {}

local BASE_W, BASE_H = 480, 800
local BLACK = Blitbuffer.COLOR_BLACK
local WHITE = Blitbuffer.COLOR_WHITE
local GRAY_DARK = Blitbuffer.COLOR_GRAY_4
local GRAY_LIGHT = Blitbuffer.COLOR_GRAY_D

Renderer.FONT_NAMES = { [0] = "SANS", [1] = "SERIF", [2] = "CLASSICO", [3] = "MINIMAL" }

-- Calcola fattore di scala uniforme 3:5 centrato sullo schermo del dispositivo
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
local function sd(L, v) return math.max(1, math.floor(v * L.scale + 0.5)) end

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

-- Dither 25% E-Ink leggero (sfondo indizi fissi)
local function dither_box(bb, L, x, y, w, h)
    local px, py = sx(L, x), sy(L, y)
    local pw = math.max(1, math.floor(w * L.scale + 0.5))
    local ph = math.max(1, math.floor(h * L.scale + 0.5))
    bb:paintRect(px, py, pw, ph, GRAY_LIGHT)
end

-- Risolve un font in base al nome file reale (fallback sicuri su KOReader v2023.10)
local function resolve_face(font_candidates, size_arg)
    for _, name in ipairs(font_candidates) do
        local ok, face = pcall(function() return Font:getFace(name, size_arg) end)
        if ok and face and face.ftface then return face end
    end
    return Font:getFace("cfont", size_arg)
end

-- Unico scaling 1:1 in pixel fisici (evita il doppio scaling DPI di Font:getFace)
local function get_face_candidates(L, candidates, base_px)
    local target_px = math.max(8, base_px * L.scale)
    local dpi_scale = 1
    if Screen and type(Screen.scaleBySize) == "function" then
        local ok_s, scaled100 = pcall(function() return Screen:scaleBySize(100) end)
        if ok_s and type(scaled100) == "number" and scaled100 > 0 then
            dpi_scale = scaled100 / 100
        end
    end
    local unscaled = math.max(6, math.floor((target_px / dpi_scale) + 0.5))
    local face = resolve_face(candidates, unscaled)
    return { face = face, px = target_px }
end

local UI_REGULAR = { "noto/NotoSans-Regular.ttf", "cfont", "ffont" }
local UI_BOLD    = { "noto/NotoSans-Bold.ttf", "tfont", "cfont" }

local function digit_candidates(digit_font, bold_override)
    if digit_font == 1 then
        return { "noto/NotoSerif-Bold.ttf", "noto/NotoSerif-Regular.ttf", "infont", "cfont" }
    elseif digit_font == 2 then
        return { "noto/NotoSerif-Regular.ttf", "infont", "cfont" }
    elseif bold_override then
        return UI_BOLD
    end
    return UI_REGULAR
end

local function get_face(L, font_role, base_px)
    if font_role == "bold" then
        return get_face_candidates(L, UI_BOLD, base_px)
    end
    return get_face_candidates(L, UI_REGULAR, base_px)
end

-- Altezza ottica reale in pixel del glifo (usa solo numeri Lua, mai face.ftsize cdata!)
local function glyph_cap_offset(fwrap)
    local px = (type(fwrap) == "table" and tonumber(fwrap.px)) or 14
    return math.floor(px * 0.36 + 0.5)
end

local function unwrap_face(fwrap)
    return (type(fwrap) == "table" and fwrap.face) or fwrap
end

local function draw_text_left(bb, L, x, y_center, str, fwrap, color)
    local face = unwrap_face(fwrap)
    local metrics = RenderText:sizeUtf8Text(0, 2000, face, str, false, false)
    local baseline = sy(L, y_center) + glyph_cap_offset(fwrap)
    RenderText:renderUtf8Text(bb, sx(L, x), baseline, face, str, false, false, color or BLACK)
    return metrics.x
end

local function draw_text_right(bb, L, x_right, y_center, str, fwrap, color)
    local face = unwrap_face(fwrap)
    local metrics = RenderText:sizeUtf8Text(0, 2000, face, str, false, false)
    local baseline = sy(L, y_center) + glyph_cap_offset(fwrap)
    RenderText:renderUtf8Text(bb, sx(L, x_right) - metrics.x, baseline, face, str, false, false, color or BLACK)
end

local function draw_text_center(bb, L, x, y, w, h, str, fwrap, color)
    local face = unwrap_face(fwrap)
    local metrics = RenderText:sizeUtf8Text(0, 2000, face, str, false, false)
    local pw = math.floor(w * L.scale + 0.5)
    local ph = math.floor(h * L.scale + 0.5)
    local tx = sx(L, x) + math.floor((pw - metrics.x) / 2 + 0.5)
    local ty = sy(L, y) + math.floor(ph / 2) + glyph_cap_offset(fwrap)
    RenderText:renderUtf8Text(bb, tx, ty, face, str, false, false, color or BLACK)
end

-- Font vettoriale MINIMAL 1-bit ortogonale (fedele a 06_font_comparison.png)
local function draw_light_digit(bb, L, cx, cy, w, h, digit, s, color)
    color = color or BLACK
    local x0 = cx - w / 2
    local y0 = cy - h / 2
    local x1 = x0 + w
    local y1 = y0 + h
    local xm = x0 + w / 2
    local ym = y0 + h / 2
    local function hseg(xa, xb, y) rect(bb, L, xa, y - s / 2, xb - xa + s / 2, s, color) end
    local function vseg(x, ya, yb) rect(bb, L, x - s / 2, ya, s, yb - ya + s / 2, color) end
    local function diag(xa, ya, xb, yb, steps)
        for i = 0, steps do
            local t = i / steps
            rect(bb, L, xa + (xb - xa) * t - s / 2, ya + (yb - ya) * t - s / 2, s, s, color)
        end
    end

    if digit == 1 then
        vseg(xm + 1, y0, y1)
        hseg(x0 + w * 0.20, x1 - w * 0.14, y1)
        diag(xm + 1, y0, x0 + w * 0.22, y0 + h * 0.22, 8)
    elseif digit == 2 then
        hseg(x0, x1, y0)
        vseg(x1, y0, ym)
        hseg(x0, x1, ym)
        vseg(x0, ym, y1)
        hseg(x0, x1, y1)
    elseif digit == 3 then
        hseg(x0, x1, y0)
        vseg(x1, y0, y1)
        hseg(x0 + w * 0.22, x1, ym)
        hseg(x0, x1, y1)
    elseif digit == 4 then
        vseg(x0, y0, ym)
        hseg(x0, x1, ym)
        vseg(x1 - w * 0.15, y0, y1)
    elseif digit == 5 then
        hseg(x0, x1, y0)
        vseg(x0, y0, ym)
        hseg(x0, x1, ym)
        vseg(x1, ym, y1)
        hseg(x0, x1, y1)
    elseif digit == 6 then
        hseg(x0, x1, y0)
        vseg(x0, y0, y1)
        hseg(x0, x1, ym)
        vseg(x1, ym, y1)
        hseg(x0, x1, y1)
    elseif digit == 7 then
        hseg(x0, x1, y0)
        diag(x1, y0, x0 + w * 0.28, y1, 16)
        hseg(x0 + w * 0.32, x0 + w * 0.85, ym)
    elseif digit == 8 then
        hseg(x0, x1, y0)
        hseg(x0, x1, ym)
        hseg(x0, x1, y1)
        vseg(x0, y0, y1)
        vseg(x1, y0, y1)
    elseif digit == 9 then
        hseg(x0, x1, y0)
        vseg(x0, y0, ym)
        hseg(x0, x1, ym)
        vseg(x1, y0, y1)
        hseg(x0, x1, y1)
    end
end

local function draw_digit(bb, L, x, y, w, h, digit, digit_font, face, color)
    if digit_font == 3 then
        draw_light_digit(bb, L, x + w / 2, y + h / 2, 18, 28, digit, 2.3, color or BLACK)
    else
        draw_text_center(bb, L, x, y, w, h, tostring(digit), face, color or BLACK)
    end
end

-- Icona vettoriale Backspace (⌫) per il tastierino
local function draw_erase_icon(bb, L, x, y, w, h, color)
    color = color or BLACK
    local cx = x + w / 2
    local cy = y + h / 2
    local xL = cx - 18
    local xM = cx - 7
    local xR = cx + 19
    local yT = cy - 11
    local yB = cy + 11
    local s = 2.4
    -- Bordi corpo freccia
    rect(bb, L, xM, yT, xR - xM, s, color)
    rect(bb, L, xM, yB - s, xR - xM, s, color)
    rect(bb, L, xR - s, yT, s, yB - yT, color)
    for i = 0, 10 do
        local t = i / 10
        rect(bb, L, xL + (xM - xL) * t, cy - (cy - yT) * t, s, s, color)
        rect(bb, L, xL + (xM - xL) * t, cy + (yB - cy) * t - s, s, s, color)
    end
    -- Croce X interna
    local xa, xb = cx - 1, cx + 11
    local ya, yb = cy - 6, cy + 6
    for i = 0, 12 do
        local t = i / 12
        rect(bb, L, xa + (xb - xa) * t - 1, ya + (yb - ya) * t - 1, s, s, color)
        rect(bb, L, xa + (xb - xa) * t - 1, yb - (yb - ya) * t - 1, s, s, color)
    end
end

local function draw_close_x(bb, L, x, y, w, h, color)
    color = color or WHITE
    border(bb, L, x, y, w, h, 2, color)
    local f = get_face(L, "bold", 18)
    draw_text_center(bb, L, x, y, w, h, "X", f, color)
end

local function draw_clock_icon(bb, L, cx, cy, r)
    local px, py = sx(L, cx), sy(L, cy)
    local pr = math.max(4, math.floor(r * L.scale + 0.5))
    local t = math.max(1, math.floor(2 * L.scale + 0.5))
    -- Cerchio approssimato con ottagono/cornice nitida per e-ink
    bb:paintRect(px - pr, py - pr, pr * 2, t, BLACK)
    bb:paintRect(px - pr, py + pr - t, pr * 2, t, BLACK)
    bb:paintRect(px - pr, py - pr, t, pr * 2, BLACK)
    bb:paintRect(px + pr - t, py - pr, t, pr * 2, BLACK)
    -- Lancette (ore 12 -> 3)
    bb:paintRect(px - math.floor(t / 2), py - pr + t + 2, t, pr - t - 1, BLACK)
    bb:paintRect(px, py - math.floor(t / 2), pr - t - 2, t, BLACK)
end

-- ============================================================
-- 1. BOARD (specifica §3.1)
-- ============================================================
function Renderer.draw_board(bb, L, state, ui)
    bb:paintRect(0, 0, L.sw, L.sh, WHITE)
    local diff = state.difficulty or "hard"
    local slot = state.slots[diff]
    local init_g = Engine.str_to_grid(slot.initial_grid)
    local curr_g = Engine.str_to_grid(slot.current_grid)
    local notes = slot.notes_mask or {}
    local digit_font = state.digit_font or 0

    local face_hdr = get_face(L, "bold", 16)
    local face_cell = get_face_candidates(L, digit_candidates(digit_font, false), digit_font == 2 and 31 or 29)
    local face_note = get_face_candidates(L, digit_candidates(digit_font, false), 11)
    local face_btn = get_face(L, "bold", 19)
    local face_key = get_face_candidates(L, digit_candidates(digit_font, false), 27)

    -- Tasto Menu (≡ DIFF.) at (15, 10, 152, 42)
    for i = 0, 2 do
        rect(bb, L, 18, 22 + i * 7, 20, 3, BLACK)
    end
    draw_text_left(bb, L, 46, 31, Engine.DIFF_SHORT[diff] or "DIFF.", face_hdr, BLACK)

    -- Tasto Orologino at (361, 10, 104, 42)
    if ui.show_clock then
        border(bb, L, 361, 10, 104, 42, 1.5, BLACK)
        draw_text_center(bb, L, 361, 10, 104, 42, Engine.format_time(slot.elapsed_seconds), face_hdr, BLACK)
    else
        draw_clock_icon(bb, L, 450, 31, 11)
    end

    -- Cornice esterna griglia (11, 56, 458, 458) spessore 4px
    rect(bb, L, 11, 56, 458, 458, BLACK)
    rect(bb, L, 15, 60, 450, 450, WHITE)

    -- Celle 9x9 (50x50 ciascuna)
    for idx = 1, 81 do
        local r = math.floor((idx - 1) / 9)
        local c = (idx - 1) % 9
        local cx = 15 + c * 50
        local cy = 60 + r * 50
        local is_given = init_g[idx] > 0
        local val = curr_g[idx]

        if is_given then
            dither_box(bb, L, cx, cy, 50, 50)
            rect(bb, L, cx + 8, cy + 5, 34, 40, WHITE)
        end

        if val > 0 then
            draw_digit(bb, L, cx, cy, 50, 50, val, digit_font, face_cell, BLACK)
        elseif not is_given then
            -- Note a matita 3x3
            local mask = notes[idx] or 0
            if mask > 0 then
                for d = 1, 9 do
                    if Engine.has_note(mask, d) then
                        local nr = math.floor((d - 1) / 3)
                        local nc = (d - 1) % 3
                        local nx = cx + 3 + nc * 15
                        local ny = cy + 2 + nr * 15
                        if digit_font == 3 then
                            draw_light_digit(bb, L, nx + 7, ny + 7, 7, 10, d, 1.1, BLACK)
                        else
                            draw_text_center(bb, L, nx, ny, 14, 15, tostring(d), face_note, BLACK)
                        end
                    end
                end
            end
        end
    end

    -- Linee interne griglia (1px) e box 3x3 (4px ben nitidi)
    for i = 1, 8 do
        local thick = (i % 3 == 0) and 4 or 1
        local offset = (thick == 4) and -2 or 0
        rect(bb, L, 15 + i * 50 + offset, 60, thick, 450, BLACK)
        rect(bb, L, 15, 60 + i * 50 + offset, 450, thick, BLACK)
    end

    -- Cella selezionata (passaggio finale: nero 3px + bianco 2px + nero 2px)
    if ui.selected_cell and ui.selected_cell >= 1 and ui.selected_cell <= 81 then
        local idx = ui.selected_cell
        local r = math.floor((idx - 1) / 9)
        local c = (idx - 1) % 9
        local cx = 15 + c * 50
        local cy = 60 + r * 50
        border(bb, L, cx, cy, 50, 50, 3, BLACK)
        border(bb, L, cx + 3, cy + 3, 44, 44, 2, WHITE)
        border(bb, L, cx + 5, cy + 5, 40, 40, 2, BLACK)
    end

    -- Tasto MATITA (15, 528, 450, 46)
    if ui.pencil_mode then
        rect(bb, L, 15, 528, 450, 46, BLACK)
        draw_text_center(bb, L, 15, 528, 450, 46, "MATITA ATTIVA", face_btn, WHITE)
    else
        rect(bb, L, 15, 528, 450, 46, WHITE)
        border(bb, L, 15, 528, 450, 46, 3, BLACK)
        draw_text_center(bb, L, 15, 528, 450, 46, "MATITA", face_btn, BLACK)
    end

    -- Tastierino 2x5 (x=16, y=588, tasti 84x66, gap 7x8)
    for row = 0, 1 do
        for col = 0, 4 do
            local kx = 16 + col * (84 + 7)
            local ky = 588 + row * (66 + 8)
            local key_val = row * 5 + col + 1
            local is_erase = (key_val == 10)
            local num = is_erase and 0 or key_val
            local is_active = (ui.active_num == num)

            if is_active then
                rect(bb, L, kx, ky, 84, 66, BLACK)
                if is_erase then
                    draw_erase_icon(bb, L, kx, ky, 84, 66, WHITE)
                else
                    draw_digit(bb, L, kx, ky, 84, 66, num, digit_font, face_key, WHITE)
                end
            else
                rect(bb, L, kx, ky, 84, 66, WHITE)
                border(bb, L, kx, ky, 84, 66, 2.5, BLACK)
                if is_erase then
                    draw_erase_icon(bb, L, kx, ky, 84, 66, BLACK)
                else
                    draw_digit(bb, L, kx, ky, 84, 66, num, digit_font, face_key, BLACK)
                end
            end
        end
    end
end

-- ============================================================
-- 2. MENU (specifica §3.2)
-- ============================================================
function Renderer.draw_menu(bb, L, state, ui)
    bb:paintRect(0, 0, L.sw, L.sh, WHITE)
    local sel_diff = Engine.norm_diff(state.menu_diff or state.difficulty)
    local active_slot = state.slots[sel_diff]
    local can_resume = active_slot and active_slot.active and active_slot.status ~= "won"

    local f_title = get_face(L, "bold", 24)
    local f_sec = get_face(L, "bold", 11)
    local f_diff = get_face(L, "bold", 17)
    local f_sub = get_face(L, "regular", 11)
    local f_btn = get_face(L, "bold", 17)
    local f_small = get_face(L, "regular", 13)
    local f_badge = get_face(L, "bold", 10)

    -- Header nero (0, 0, 480, 60)
    rect(bb, L, 0, 0, 480, 60, BLACK)
    draw_text_left(bb, L, 20, 30, "SUDOKU", f_title, WHITE)
    if can_resume then
        draw_close_x(bb, L, 424, 10, 44, 40, WHITE)
    end

    draw_text_left(bb, L, 16, 78, "DIFFICOLTA", f_sec, BLACK)

    -- 3 selettori difficoltà (y=94, 166, 238, w=448, h=64)
    for i, d in ipairs(Engine.DIFFS) do
        local y = 94 + (i - 1) * 72
        local is_sel = (d == sel_diff)
        local slot_open = state.slots[d] and state.slots[d].active and state.slots[d].status ~= "won"
        if is_sel then
            rect(bb, L, 16, y, 448, 64, BLACK)
            draw_text_left(bb, L, 30, y + 23, Engine.DIFF_LABEL_LONG[d], f_diff, WHITE)
            draw_text_left(bb, L, 30, y + 46, Engine.DIFF_SUB[d], f_sub, WHITE)
            if slot_open then
                border(bb, L, 330, y + 21, 88, 22, 1.5, WHITE)
                draw_text_center(bb, L, 330, y + 21, 88, 22, "IN CORSO", f_badge, WHITE)
            end
            border(bb, L, 430, y + 22, 20, 20, 2, WHITE)
            rect(bb, L, 435, y + 27, 10, 10, WHITE)
        else
            rect(bb, L, 16, y, 448, 64, WHITE)
            border(bb, L, 16, y, 448, 64, 2, BLACK)
            draw_text_left(bb, L, 30, y + 23, Engine.DIFF_LABEL_LONG[d], f_diff, BLACK)
            draw_text_left(bb, L, 30, y + 46, Engine.DIFF_SUB[d], f_sub, GRAY_DARK)
            if slot_open then
                border(bb, L, 330, y + 21, 88, 22, 1.5, BLACK)
                draw_text_center(bb, L, 330, y + 21, 88, 22, "IN CORSO", f_badge, BLACK)
            end
            border(bb, L, 430, y + 22, 20, 20, 2, BLACK)
        end
    end

    -- Area cliccabile RECORD TOP 10 > (16, 320, 448, 156)
    local total_won = (state.solved_counts.hard or 0) + (state.solved_counts.very_hard or 0) + (state.solved_counts.extreme or 0)
    draw_text_left(bb, L, 16, 334, "RECORD  TOP 10 >", f_small, BLACK)
    draw_text_right(bb, L, 464, 334, "TOTALE: " .. tostring(total_won), f_small, BLACK)

    border(bb, L, 16, 348, 448, 122, 2, BLACK)
    rect(bb, L, 16, 348, 448, 26, BLACK)
    draw_text_left(bb, L, 26, 361, "LIVELLO", f_sec, WHITE)
    draw_text_right(bb, L, 330, 361, "VINTI", f_sec, WHITE)
    draw_text_right(bb, L, 452, 361, "BEST", f_sec, WHITE)
    for i, d in ipairs(Engine.DIFFS) do
        local ry = 374 + (i - 1) * 32
        if i > 1 then rect(bb, L, 16, ry, 448, 1, GRAY_LIGHT) end
        draw_text_left(bb, L, 26, ry + 16, Engine.DIFF_LABEL_LONG[d], f_small, BLACK)
        draw_text_right(bb, L, 330, ry + 16, tostring(state.solved_counts[d] or 0), f_small, BLACK)
        draw_text_right(bb, L, 452, ry + 16, Engine.format_time(state.best_times[d]), f_small, BLACK)
    end

    -- Selettore FONT (16, 488, 310, 48) + Pulsante SYNC (336, 488, 128, 48)
    border(bb, L, 16, 488, 310, 48, 2, BLACK)
    draw_text_left(bb, L, 28, 512, "FONT", f_small, BLACK)
    draw_text_right(bb, L, 314, 512, (Renderer.FONT_NAMES[state.digit_font or 0] or "SANS") .. " >", f_small, BLACK)

    border(bb, L, 336, 488, 128, 48, 3, BLACK)
    draw_text_center(bb, L, 336, 488, 128, 48, ui.syncing and "..." or "SYNC", f_btn, BLACK)

    -- RIPRENDI PARTITA (16, 558, 448, 52)
    if can_resume then
        rect(bb, L, 16, 558, 448, 52, BLACK)
        draw_text_center(bb, L, 16, 558, 448, 52, "RIPRENDI PARTITA", f_btn, WHITE)
        border(bb, L, 16, 622, 448, 52, 3, BLACK)
        draw_text_center(bb, L, 16, 622, 448, 52, "NUOVA PARTITA", f_btn, BLACK)
    else
        rect(bb, L, 16, 622, 448, 52, BLACK)
        draw_text_center(bb, L, 16, 622, 448, 52, "AVVIA " .. Engine.DIFF_LABEL[sel_diff], f_btn, WHITE)
    end

    if ui.status_msg and ui.status_msg ~= "" then
        draw_text_center(bb, L, 16, 686, 448, 36, ui.status_msg, f_sub, BLACK)
    end
end

-- ============================================================
-- 3. TOP 10 TEMPI (specifica §3.3)
-- ============================================================
function Renderer.draw_top10(bb, L, state, ui)
    bb:paintRect(0, 0, L.sw, L.sh, WHITE)
    local page = ui.top10_page or 1
    local d = Engine.DIFFS[page] or "hard"
    local top, avg = Engine.top10(state.history[d])
    local won = state.solved_counts[d] or 0

    local f_title = get_face(L, "bold", 23)
    local f_tab = get_face(L, "bold", 15)
    local f_hdr = get_face(L, "bold", 13)
    local f_row = get_face(L, "regular", 17)
    local f_badge = get_face(L, "bold", 10)
    local f_btn = get_face(L, "bold", 15)

    -- Header nero (0, 0, 480, 60)
    rect(bb, L, 0, 0, 480, 60, BLACK)
    draw_text_left(bb, L, 20, 30, "TOP 10 TEMPI", f_title, WHITE)
    draw_close_x(bb, L, 424, 10, 44, 40, WHITE)

    -- 3 Tab difficoltà (y=72, h=42, gap 8px)
    local tab_w = 144
    for i, td in ipairs(Engine.DIFFS) do
        local tx = 16 + (i - 1) * (tab_w + 8)
        if i == page then
            rect(bb, L, tx, 72, tab_w, 42, BLACK)
            draw_text_center(bb, L, tx, 72, tab_w, 42, Engine.DIFF_SHORT[td], f_tab, WHITE)
        else
            border(bb, L, tx, 72, tab_w, 42, 2, BLACK)
            draw_text_center(bb, L, tx, 72, tab_w, 42, Engine.DIFF_SHORT[td], f_tab, BLACK)
        end
    end

    -- Box elenco Top 10 (16, 124, 448, 460)
    border(bb, L, 16, 124, 448, 460, 2, BLACK)
    rect(bb, L, 16, 124, 448, 30, BLACK)
    draw_text_left(bb, L, 26, 139, Engine.DIFF_LABEL_LONG[d], f_hdr, WHITE)
    draw_text_right(bb, L, 452, 139, "TEMPO", f_hdr, WHITE)

    for i = 1, 10 do
        local ry = 154 + (i - 1) * 43
        if i > 1 then rect(bb, L, 16, ry, 448, 1, GRAY_LIGHT) end
        draw_text_left(bb, L, 26, ry + 21, "#" .. tostring(i), f_row, BLACK)
        if i == 1 and top[1] then
            rect(bb, L, 84, ry + 11, 56, 20, BLACK)
            draw_text_center(bb, L, 84, ry + 11, 56, 20, "BEST", f_badge, WHITE)
        end
        draw_text_right(bb, L, 452, ry + 21, top[i] and Engine.format_time(top[i]) or "--:--", f_row, BLACK)
    end

    -- Riepilogo inferiore (y=594, h=28)
    draw_text_left(bb, L, 16, 608, "VINTI: " .. tostring(won), f_hdr, BLACK)
    draw_text_right(bb, L, 464, 608, "MEDIA: " .. Engine.format_time(avg), f_hdr, BLACK)

    -- Navigazione pagina (y=634, h=48)
    if page > 1 then
        border(bb, L, 16, 634, 140, 48, 2, BLACK)
        draw_text_center(bb, L, 16, 634, 140, 48, "< PREC.", f_btn, BLACK)
    else
        border(bb, L, 16, 634, 140, 48, 1, GRAY_LIGHT)
        draw_text_center(bb, L, 16, 634, 140, 48, "-", f_btn, GRAY_LIGHT)
    end
    draw_text_center(bb, L, 156, 634, 168, 48, tostring(page) .. " / 3", f_btn, BLACK)
    if page < 3 then
        border(bb, L, 324, 634, 140, 48, 2, BLACK)
        draw_text_center(bb, L, 324, 634, 140, 48, "SUCC. >", f_btn, BLACK)
    else
        border(bb, L, 324, 634, 140, 48, 1, GRAY_LIGHT)
        draw_text_center(bb, L, 324, 634, 140, 48, "-", f_btn, GRAY_LIGHT)
    end
end

-- ============================================================
-- 4. COMPLETATO (specifica §3.4)
-- ============================================================
function Renderer.draw_result(bb, L, state, ui)
    bb:paintRect(0, 0, L.sw, L.sh, WHITE)
    local res = ui.last_result or {}
    local diff = Engine.norm_diff(res.difficulty or state.difficulty)
    local f_title = get_face(L, "bold", 23)
    local f_lvl = get_face(L, "bold", 19)
    local f_big = get_face(L, "bold", 48)
    local f_small = get_face(L, "regular", 13)
    local f_btn = get_face(L, "bold", 17)

    rect(bb, L, 0, 0, 480, 60, BLACK)
    draw_text_left(bb, L, 20, 30, "COMPLETATO", f_title, WHITE)
    draw_text_right(bb, L, 462, 30, Engine.DIFF_SHORT[diff], f_small, WHITE)

    draw_text_center(bb, L, 0, 108, 480, 40, Engine.DIFF_LABEL_LONG[diff], f_lvl, BLACK)
    draw_text_center(bb, L, 0, 170, 480, 80, Engine.format_time(res.elapsed_seconds), f_big, BLACK)

    -- Box percentile (36, 304, 408, 128)
    border(bb, L, 36, 304, 408, 128, 2, BLACK)
    local p = res.percentile or 50
    local top_pct = res.top_percent or 50
    draw_text_left(bb, L, 54, 330, "PERCENTILE", f_small, BLACK)
    draw_text_right(bb, L, 426, 330, string.format("P%d  TOP %d%%", p, top_pct), f_small, BLACK)
    border(bb, L, 54, 356, 372, 22, 2, BLACK)
    local fill_w = math.max(4, math.floor(368 * (p / 100) + 0.5))
    rect(bb, L, 56, 358, fill_w, 18, BLACK)
    draw_text_center(bb, L, 36, 392, 408, 28, tostring(res.label or "STIMA CURVA GLOBALE"), f_small, BLACK)

    if res.is_new_record then
        border(bb, L, 124, 464, 232, 42, 2, BLACK)
        draw_text_center(bb, L, 124, 464, 232, 42, "* NUOVO RECORD *", f_small, BLACK)
    end

    border(bb, L, 16, 608, 216, 58, 3, BLACK)
    draw_text_center(bb, L, 16, 608, 216, 58, "RECORD", f_btn, BLACK)
    rect(bb, L, 248, 608, 216, 58, BLACK)
    draw_text_center(bb, L, 248, 608, 216, 58, "NUOVA", f_btn, WHITE)
end

-- ============================================================
-- 5. IN PAUSA (anti-spoiler, specifica §3.4)
-- ============================================================
function Renderer.draw_paused(bb, L)
    bb:paintRect(0, 0, L.sw, L.sh, WHITE)
    local f_title = get_face(L, "regular", 16)
    local f_big = get_face(L, "bold", 24)
    local f_sub = get_face(L, "regular", 14)
    draw_text_center(bb, L, 0, 316, 480, 36, "SUDOKU", f_title, BLACK)
    border(bb, L, 130, 364, 220, 72, 3, BLACK)
    draw_text_center(bb, L, 130, 364, 220, 72, "IN PAUSA", f_big, BLACK)
    draw_text_center(bb, L, 0, 456, 480, 36, "Griglia nascosta - Timer fermo", f_sub, GRAY_DARK)
end

return Renderer
