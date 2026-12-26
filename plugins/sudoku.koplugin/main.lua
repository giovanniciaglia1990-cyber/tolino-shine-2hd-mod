-- main.lua: Plugin KOReader "Sudoku" (Sticky/Tolino Port v78a4a47a)
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local NetworkMgr = require("ui/network/manager")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

local plugin_dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/")
local Engine = dofile(plugin_dir .. "/engine.lua")
local Store = dofile(plugin_dir .. "/store.lua")
local Renderer = dofile(plugin_dir .. "/renderer.lua")

-- Widget modale full-screen Sudoku
local SudokuScreen = InputContainer:extend{
    name = "sudoku_screen",
    modal = true,
    covers_fullscreen = true,
}

function SudokuScreen:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.L = Renderer.layout(self.dimen.w, self.dimen.h)
    self.state = Store.load_state()
    self.ui_state = {
        view = "menu",      -- menu | board | top10 | result | paused
        selected_cell = -1,
        active_num = -1,
        pencil_mode = false,
        show_clock = false,
        top10_page = 1,
        syncing = false,
        status_msg = "",
        last_result = nil,
    }
    self.fast_count = 0
    self.timer_tick_at = nil
    self.clock_task = function() self:onClockTick() end

    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    self.key_events = {
        GoHome = { { Device.input.group.Back } },
        PrevPage = { { Device.input.group.PgBack } },
        NextPage = { { Device.input.group.PgFwd } },
    }
end

function SudokuScreen:paintTo(bb)
    self.L = Renderer.layout(Screen:getWidth(), Screen:getHeight())
    local v = self.ui_state.view
    if v == "board" then
        Renderer.draw_board(bb, self.L, self.state, self.ui_state)
    elseif v == "top10" then
        Renderer.draw_top10(bb, self.L, self.state, self.ui_state)
    elseif v == "result" then
        Renderer.draw_result(bb, self.L, self.state, self.ui_state)
    elseif v == "paused" then
        Renderer.draw_paused(bb, self.L)
    else
        Renderer.draw_menu(bb, self.L, self.state, self.ui_state)
    end
end

function SudokuScreen:refresh(force_full)
    if force_full then
        self.fast_count = 0
        UIManager:setDirty(self, "full")
    else
        self.fast_count = self.fast_count + 1
        if self.fast_count >= 12 then
            self.fast_count = 0
            UIManager:setDirty(self, "full")
        else
            UIManager:setDirty(self, "fast")
        end
    end
end

function SudokuScreen:to_base(x, y)
    local L = self.L
    return (x - L.ox) / L.scale, (y - L.oy) / L.scale
end

local function in_rect(x, y, rx, ry, rw, rh)
    return x >= rx and x <= (rx + rw) and y >= ry and y <= (ry + rh)
end

-- Timer gestione (§7.2: refresh schermo SOLO quando show_clock == true)
function SudokuScreen:flush_timer()
    if self.timer_tick_at and self.ui_state.view == "board" then
        local now = os.time()
        local dt = now - self.timer_tick_at
        if dt > 0 then
            local slot = self.state.slots[self.state.difficulty]
            if slot and slot.active and slot.status == "playing" then
                slot.elapsed_seconds = (slot.elapsed_seconds or 0) + dt
                self.state.elapsed_seconds = slot.elapsed_seconds
            end
        end
        self.timer_tick_at = now
    end
end

function SudokuScreen:start_timer()
    self.timer_tick_at = os.time()
    self:schedule_clock_tick()
end

function SudokuScreen:stop_timer()
    self:flush_timer()
    self.timer_tick_at = nil
    UIManager:unschedule(self.clock_task)
end

function SudokuScreen:schedule_clock_tick()
    UIManager:unschedule(self.clock_task)
    if self.ui_state.view == "board" and self.ui_state.show_clock then
        UIManager:scheduleIn(1, self.clock_task)
    end
end

function SudokuScreen:onClockTick()
    if self.ui_state.view == "board" and self.ui_state.show_clock then
        self:flush_timer()
        self:refresh(false)
        self:schedule_clock_tick()
    end
end

function SudokuScreen:save_current(touch)
    self:flush_timer()
    Store.sync_top_level_from_slot(self.state, self.state.difficulty)
    Store.save_state(self.state, touch ~= false)
end

function SudokuScreen:start_new_game(diff)
    diff = Engine.norm_diff(diff or self.state.menu_diff or self.state.difficulty)
    self.ui_state.status_msg = "Generazione puzzle..."
    local seed = (os.time() * 31 + math.random(1, 99999)) % 2000000000
    local puzzle = Engine.generate_puzzle(diff, seed)
    self.state.slots[diff] = {
        active = true,
        status = "playing",
        seed = puzzle.seed,
        elapsed_seconds = 0,
        initial_grid = puzzle.initial_grid,
        current_grid = puzzle.current_grid,
        solution_grid = puzzle.solution_grid,
        notes_mask = puzzle.notes_mask,
    }
    self.state.difficulty = diff
    self.state.menu_diff = diff
    self.ui_state.selected_cell = -1
    self.ui_state.active_num = -1
    self.ui_state.pencil_mode = false
    self.ui_state.show_clock = false
    self.ui_state.status_msg = ""
    self.ui_state.view = "board"
    self:save_current(true)
    self:start_timer()
    self:refresh(true)
end

function SudokuScreen:resume_game(diff)
    diff = Engine.norm_diff(diff or self.state.menu_diff or self.state.difficulty)
    local slot = self.state.slots[diff]
    if not slot or not slot.active or slot.status == "won" then return end
    slot.status = "playing"
    self.state.difficulty = diff
    self.state.menu_diff = diff
    self.ui_state.selected_cell = -1
    self.ui_state.active_num = -1
    self.ui_state.pencil_mode = false
    self.ui_state.show_clock = false
    self.ui_state.status_msg = ""
    self.ui_state.view = "board"
    self:start_timer()
    self:refresh(true)
end

function SudokuScreen:apply_write(cell_idx, num, pencil)
    local diff = self.state.difficulty
    local slot = self.state.slots[diff]
    local init_g = Engine.str_to_grid(slot.initial_grid)
    if init_g[cell_idx] > 0 then return end

    local curr_g = Engine.str_to_grid(slot.current_grid)
    if num == 0 then
        -- Cancella
        if curr_g[cell_idx] > 0 then
            curr_g[cell_idx] = 0
        else
            slot.notes_mask[cell_idx] = 0
        end
    elseif pencil then
        -- Note a matita: solo su cella vuota (o svuota cifra? lascia cifra intatta come carta e penna)
        if curr_g[cell_idx] == 0 then
            slot.notes_mask[cell_idx] = Engine.toggle_note(slot.notes_mask[cell_idx] or 0, num)
        end
    else
        -- Cifra definitiva (toggle se stessa cifra)
        if curr_g[cell_idx] == num then
            curr_g[cell_idx] = 0
        else
            curr_g[cell_idx] = num
            slot.notes_mask[cell_idx] = 0
        end
    end
    slot.current_grid = Engine.grid_to_str(curr_g)

    -- Verifica vittoria
    if Engine.is_solved(curr_g) then
        self:stop_timer()
        slot.status = "won"
        slot.active = false
        local sec = math.max(1, slot.elapsed_seconds or 1)
        local prev_best = self.state.best_times[diff] or 0
        local is_new = (prev_best == 0 or sec < prev_best)
        if is_new then self.state.best_times[diff] = sec end
        self.state.solved_counts[diff] = (self.state.solved_counts[diff] or 0) + 1
        local h = self.state.history[diff] or {}
        h[#h + 1] = sec
        if #h > 100 then table.remove(h, 1) end
        self.state.history[diff] = h
        local pct, top_pct, lbl = Engine.compute_percentile(sec, diff, h)
        self.ui_state.last_result = {
            difficulty = diff,
            elapsed_seconds = sec,
            percentile = pct,
            top_percent = top_pct,
            label = lbl,
            is_new_record = is_new,
        }
        self.ui_state.view = "result"
        self:save_current(true)
        self:refresh(true)
    else
        self:save_current(true)
        self:refresh(false)
    end
end

function SudokuScreen:trigger_sync()
    if self.ui_state.syncing then return end
    self.ui_state.syncing = true
    self.ui_state.status_msg = "Sincronizzazione in corso..."
    self:refresh(false)
    UIManager:nextTick(function()
        Store.sync_top_level_from_slot(self.state, self.state.difficulty)
        local ok, new_state, msg = Store.sync_with_cloud(self.state)
        self.ui_state.syncing = false
        if new_state then self.state = new_state end
        local final_msg = tostring(msg or (ok and "Sync completato!" or "Errore sync"))
        self.ui_state.status_msg = final_msg:gsub("\n", " | ")
        self:refresh(true)
        UIManager:show(InfoMessage:new{
            text = final_msg,
            timeout = ok and 4 or nil,
        })
    end)
end

-- Gestione Tap per tutte le schermate
function SudokuScreen:onTap(_, ges)
    if not ges or not ges.pos then return true end
    local x, y = self:to_base(ges.pos.x, ges.pos.y)
    local v = self.ui_state.view

    if v == "paused" then
        self.ui_state.view = "board"
        self:start_timer()
        self:refresh(true)
        return true
    end

    if v == "menu" then
        local sel_diff = Engine.norm_diff(self.state.menu_diff or self.state.difficulty)
        local slot = self.state.slots[sel_diff]
        local can_resume = slot and slot.active and slot.status ~= "won"

        if can_resume and in_rect(x, y, 424, 10, 44, 40) then
            self:resume_game(sel_diff)
            return true
        end
        for i, d in ipairs(Engine.DIFFS) do
            local dy = 94 + (i - 1) * 72
            if in_rect(x, y, 16, dy, 448, 64) then
                self.state.menu_diff = d
                Store.save_state(self.state, false)
                self:refresh(false)
                return true
            end
        end
        if in_rect(x, y, 16, 320, 448, 156) then
            for i, d in ipairs(Engine.DIFFS) do
                if d == sel_diff then self.ui_state.top10_page = i end
            end
            self.ui_state.view = "top10"
            self:refresh(true)
            return true
        end
        if in_rect(x, y, 16, 488, 310, 48) then
            self.state.digit_font = ((self.state.digit_font or 0) + 1) % 4
            Store.save_state(self.state, true)
            self:refresh(false)
            return true
        end
        if in_rect(x, y, 336, 488, 128, 48) then
            self:trigger_sync()
            return true
        end
        if can_resume and in_rect(x, y, 16, 558, 448, 52) then
            self:resume_game(sel_diff)
            return true
        end
        if in_rect(x, y, 16, 622, 448, 52) then
            self:start_new_game(sel_diff)
            return true
        end
        return true
    end

    if v == "top10" then
        if in_rect(x, y, 424, 10, 44, 40) then
            self.ui_state.view = "menu"
            self:refresh(true)
            return true
        end
        for i = 1, 3 do
            local tx = 16 + (i - 1) * (144 + 8)
            if in_rect(x, y, tx, 72, 144, 42) then
                self.ui_state.top10_page = i
                self:refresh(false)
                return true
            end
        end
        if in_rect(x, y, 16, 634, 140, 48) and self.ui_state.top10_page > 1 then
            self.ui_state.top10_page = self.ui_state.top10_page - 1
            self:refresh(false)
            return true
        end
        if in_rect(x, y, 324, 634, 140, 48) and self.ui_state.top10_page < 3 then
            self.ui_state.top10_page = self.ui_state.top10_page + 1
            self:refresh(false)
            return true
        end
        return true
    end

    if v == "result" then
        if in_rect(x, y, 16, 608, 216, 58) then
            self.ui_state.view = "menu"
            self:refresh(true)
            return true
        end
        if in_rect(x, y, 248, 608, 216, 58) then
            self:start_new_game(self.state.difficulty)
            return true
        end
        return true
    end

    -- Board (doppio flusso ibrido §2.2)
    if in_rect(x, y, 15, 10, 152, 42) then
        self:stop_timer()
        self.ui_state.show_clock = false
        self.state.menu_diff = self.state.difficulty
        self:save_current(true)
        self.ui_state.view = "menu"
        self:refresh(true)
        return true
    end
    if in_rect(x, y, 361, 10, 104, 42) then
        self:flush_timer()
        self.ui_state.show_clock = not self.ui_state.show_clock
        self:schedule_clock_tick()
        self:refresh(false)
        return true
    end
    if in_rect(x, y, 15, 528, 450, 46) then
        self.ui_state.pencil_mode = not self.ui_state.pencil_mode
        if self.ui_state.pencil_mode then
            self.ui_state.selected_cell = -1
        end
        self:refresh(false)
        return true
    end
    -- Tastierino 2x5
    for row = 0, 1 do
        for col = 0, 4 do
            local kx = 16 + col * (84 + 7)
            local ky = 588 + row * (66 + 8)
            if in_rect(x, y, kx, ky, 84, 66) then
                local key_val = row * 5 + col + 1
                local num = (key_val == 10) and 0 or key_val
                if self.ui_state.selected_cell and self.ui_state.selected_cell >= 1 then
                    self:apply_write(self.ui_state.selected_cell, num, self.ui_state.pencil_mode)
                else
                    self.ui_state.active_num = (self.ui_state.active_num == num) and -1 or num
                    self:refresh(false)
                end
                return true
            end
        end
    end
    -- Griglia 9x9
    if in_rect(x, y, 15, 60, 450, 450) then
        local col = math.min(8, math.max(0, math.floor((x - 15) / 50)))
        local row = math.min(8, math.max(0, math.floor((y - 60) / 50)))
        local idx = row * 9 + col + 1
        if self.ui_state.active_num ~= -1 then
            self:apply_write(idx, self.ui_state.active_num, self.ui_state.pencil_mode)
        else
            self.ui_state.selected_cell = (self.ui_state.selected_cell == idx) and -1 or idx
            self:refresh(false)
        end
        return true
    end

    -- Tap fuori griglia/tasti -> deseleziona
    self.ui_state.selected_cell = -1
    self.ui_state.active_num = -1
    self:refresh(false)
    return true
end

function SudokuScreen:onSwipe(_, ges)
    if not ges or not ges.pos then return true end
    local _, y = self:to_base(ges.pos.x, ges.pos.y)
    -- In Top 10: swipe orizzontale cambia pagina tra DIFF. / M.DIFF. / ESTR.
    if self.ui_state.view == "top10" then
        if ges.direction == "west" and self.ui_state.top10_page < 3 then
            self.ui_state.top10_page = self.ui_state.top10_page + 1
            self:refresh(false)
            return true
        elseif ges.direction == "east" and self.ui_state.top10_page > 1 then
            self.ui_state.top10_page = self.ui_state.top10_page - 1
            self:refresh(false)
            return true
        elseif ges.direction == "east" and self.ui_state.top10_page == 1 then
            -- Pagina 1 di Top 10: swipe back torna al Menu Sudoku
            self:onClose()
            return true
        end
        return true
    end
    -- Swipe SX->DX (east): vero Back (Board/Result -> Menu Sudoku, Menu Sudoku -> Giochi)
    if ges.direction == "east" then
        self:onClose()
        return true
    end
    -- Swipe dal bordo inferiore verso l'alto: chiude Sudoku
    if ges.direction == "north" and y >= 680 then
        self:stop_timer()
        self.ui_state.show_clock = false
        self:save_current(true)
        UIManager:close(self)
        return true
    end
    return true
end

function SudokuScreen:onPrevPage()
    if self.ui_state.view == "top10" and self.ui_state.top10_page > 1 then
        self.ui_state.top10_page = self.ui_state.top10_page - 1
        self:refresh(false)
    end
    return true
end

function SudokuScreen:onNextPage()
    if self.ui_state.view == "top10" and self.ui_state.top10_page < 3 then
        self.ui_state.top10_page = self.ui_state.top10_page + 1
        self:refresh(false)
    end
    return true
end

function SudokuScreen:onClose()
    if self.ui_state.view == "board" then
        self:stop_timer()
        self.ui_state.show_clock = false
        self.state.menu_diff = self.state.difficulty
        self:save_current(true)
        self.ui_state.view = "menu"
        self:refresh(true)
        return true
    elseif self.ui_state.view == "top10" or self.ui_state.view == "result" then
        self.ui_state.view = "menu"
        self:refresh(true)
        return true
    end
    self:stop_timer()
    Store.save_state(self.state, false)
    UIManager:close(self)
    return true
end

function SudokuScreen:onSuspend()
    if self.ui_state.view == "board" then
        self:stop_timer()
        self.ui_state.show_clock = false
        self:save_current(true)
        self.ui_state.view = "paused"
        self:refresh(true)
    end
end

function SudokuScreen:onGoHome()
    -- Tasto fisico centrale del Tolino: salva partita/timer, chiude Sudoku e torna subito alla Sticky Home
    self:stop_timer()
    self.ui_state.show_clock = false
    self:save_current(true)
    UIManager:close(self)
    local Event = require("ui/event")
    UIManager:nextTick(function()
        UIManager:broadcastEvent(Event:new("OpenStickyHome"))
    end)
    return true
end

function SudokuScreen:onCloseSudokuToHome()
    self:stop_timer()
    self.ui_state.show_clock = false
    self:save_current(true)
    UIManager:close(self)
    return true
end

function SudokuScreen:onResume()
    local DataStorage = require("datastorage")
    local tf = DataStorage:getSettingsDir() .. "/.stickyhome_trigger"
    local f = io.open(tf, "r")
    if f then
        f:close()
        os.remove(tf)
        self:stop_timer()
        self.ui_state.show_clock = false
        self:save_current(true)
        UIManager:close(self)
        local Event = require("ui/event")
        UIManager:nextTick(function()
            UIManager:broadcastEvent(Event:new("OpenStickyHome"))
        end)
    end
end

-- Plugin wrapper registrato in 🔧 Strumenti
local SudokuPlugin = WidgetContainer:extend{
    name = "sudoku",
}

function SudokuPlugin:init()
    self.ui.menu:registerToMainMenu(self)
end

function SudokuPlugin:openSudoku()
    local screen = SudokuScreen:new{}
    UIManager:show(screen)
    screen:refresh(true)
end

function SudokuPlugin:openSyncConfig()
    local cfg = Store.load_config() or { url = "", token = "" }
    local dialog
    dialog = MultiInputDialog:new{
        title = _("Sudoku Cloud Sync"),
        fields = {
            { text = cfg.url, hint = _("https://<tuo-worker>.workers.dev/api/sudoku/state") },
            { text = cfg.token, hint = _("Bearer Token"), text_type = "password" },
        },
        buttons = {{
            { text = _("Annulla"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Salva"), callback = function()
                local f = dialog:getFields()
                Store.save_config(f[1], f[2])
                UIManager:close(dialog)
                UIManager:show(InfoMessage:new{ text = _("Configurazione Sudoku Sync salvata.") })
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function SudokuPlugin:onOpenSudokuSticky()
    self:openSudoku()
    return true
end

function SudokuPlugin:onConfigureSudokuSync()
    self:openSyncConfig()
    return true
end

function SudokuPlugin:addToMainMenu(menu_items)
    menu_items.sudoku_sticky = {
        text = _("Sudoku"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = _("Apri Sudoku"),
                callback = function() self:openSudoku() end,
            },
            {
                text = _("Sync Sudoku ora"),
                callback = function()
                    local st = Store.load_state()
                    local _, _, msg = Store.sync_with_cloud(st)
                    UIManager:show(InfoMessage:new{ text = tostring(msg) })
                end,
            },
            {
                text = _("Configura Sync (Worker URL & Token)"),
                callback = function() self:openSyncConfig() end,
            },
        },
    }
end

return SudokuPlugin
