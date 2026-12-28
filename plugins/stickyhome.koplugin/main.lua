-- main.lua: Homepage 20/60/20 stile reTerminal Sticky Mod per KOReader (Tolino Shine 2 HD)
local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local DocSettings = require("docsettings")
local Event = require("ui/event")
local FileManager = require("apps/filemanager/filemanager")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local NetworkMgr = require("ui/network/manager")
local ReadHistory = require("readhistory")
local ReaderUI = require("apps/reader/readerui")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")

local plugin_dir = debug.getinfo(1, "S").source:sub(2):match("^(.*)/")
local Renderer = dofile(plugin_dir .. "/renderer.lua")

-- Stato modulo dichiarato SEMPRE in cima (evita bug di scoping!)
local AUTO_LAUNCHED_ONCE = false
local ACTIVE_HOME_SCREEN = nil

local function trigger_file_path()
    return DataStorage:getSettingsDir() .. "/.stickyhome_trigger"
end

local function consume_home_trigger()
    local path = trigger_file_path()
    local f = io.open(path, "r")
    if f then
        f:close()
        os.remove(path)
        return true
    end
    return false
end

local function get_battery_pct()
    local ok, pct = pcall(function()
        local powerd = Device:getPowerDevice()
        if powerd and powerd.getCapacity then return powerd:getCapacity() end
        return 0
    end)
    return (ok and tonumber(pct)) or 0
end

local function get_net_status()
    local ok, online = pcall(function() return NetworkMgr:isWifiOn() end)
    if ok and online then return "Wi-Fi OK" end
    return "Offline"
end

local function get_frontlight_pct()
    local ok, pct = pcall(function()
        local powerd = Device:getPowerDevice()
        if not powerd then return 0 end
        if powerd.isFrontlightOn and not powerd:isFrontlightOn() then return 0 end
        local cur = powerd.frontlightIntensity and powerd:frontlightIntensity() or 0
        local maxv = powerd.fl_max or 100
        if maxv <= 0 then maxv = 100 end
        return math.floor((cur * 100 / maxv) + 0.5)
    end)
    return (ok and tonumber(pct)) or 0
end

local function cycle_frontlight()
    pcall(function()
        local powerd = Device:getPowerDevice()
        if not powerd then return end
        local pct = get_frontlight_pct()
        local next_pct = 0
        if pct < 10 then next_pct = 20
        elseif pct < 40 then next_pct = 50
        elseif pct < 75 then next_pct = 85
        else next_pct = 0 end

        if next_pct == 0 then
            if powerd.turnOffFrontlight then powerd:turnOffFrontlight()
            elseif powerd.setIntensity then powerd:setIntensity(0) end
        else
            local maxv = powerd.fl_max or 100
            local val = math.max(1, math.floor(maxv * next_pct / 100 + 0.5))
            if powerd.setIntensity then powerd:setIntensity(val) end
            if powerd.turnOnFrontlight then powerd:turnOnFrontlight() end
        end
    end)
end

local function find_books_dir()
    local candidates = {
        "/mnt/media_rw/sdcard1/Books",
        "/storage/sdcard1/Books",
        "/sdcard/Books",
    }
    for _, p in ipairs(candidates) do
        local attr = lfs.attributes(p, "mode")
        if attr == "directory" then return p end
    end
    return nil
end

local function get_last_book()
    local ok, result = pcall(function()
        if ReadHistory and ReadHistory.reload then ReadHistory:reload() end
        local hist = ReadHistory and ReadHistory.hist or {}
        for _, entry in ipairs(hist) do
            if entry and entry.file and not entry.dim then
                -- Ignora la guida quickstart interna di KOReader se ci sono libri reali
                local is_help = entry.file:find("/koreader/help/", 1, true) ~= nil
                local exists = (lfs.attributes(entry.file, "mode") == "file")
                if exists and not is_help then
                    local fname = entry.file:match("([^/\\]+)$") or entry.file
                    local ext = (fname:match("%.([^%.]+)$") or "BOOK"):upper()
                    local title = fname:gsub("%.[^%.]+$", "")
                    local pct = 0
                    local ok_ds, ds = pcall(DocSettings.open, DocSettings, entry.file)
                    if ok_ds and ds then
                        local props = ds:readSetting("doc_props")
                        if props and props.title and props.title ~= "" then
                            title = props.title
                        end
                        pct = tonumber(ds:readSetting("percent_finished")) or 0
                    end
                    return {
                        file = entry.file,
                        title = title,
                        ext = ext,
                        percent = pct,
                        sync_label = (get_net_status() == "Wi-Fi OK") and "Wi-Fi pronto - Tocca per aprire" or "Tocca per aprire",
                    }
                end
            end
        end
        return nil
    end)
    return ok and result or nil
end

-- ============================================================
-- Widget modale full-screen StickyHome
-- ============================================================
local StickyHomeScreen = InputContainer:extend{
    name = "sticky_home_screen",
    modal = true,
    covers_fullscreen = true,
}

function StickyHomeScreen:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.L = Renderer.layout(self.dimen.w, self.dimen.h)
    self.view = "home"          -- home | apps | games | settings | standby
    self.show_cc = false        -- overlay Centro di Controllo
    self.focused_btn = nil      -- regola selezione neutra: sempre nil al rientro
    self.status_msg = ""
    self.clock_task = function() self:onMinuteTick() end

    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    self.key_events = {
        Close = { { Device.input.group.Back } },
    }
    self:schedule_minute_tick()
end

function StickyHomeScreen:schedule_minute_tick()
    UIManager:unschedule(self.clock_task)
    local sec = tonumber(os.date("%S")) or 0
    local wait = math.max(1, 61 - sec)
    UIManager:scheduleIn(wait, self.clock_task)
end

function StickyHomeScreen:onMinuteTick()
    if self.view == "home" and not self.show_cc then
        UIManager:setDirty(self, "fast")
    end
    self:schedule_minute_tick()
end

function StickyHomeScreen:build_cc_items()
    local night = false
    pcall(function() night = G_reader_settings:isTrue("night_mode") end)
    local wifi_on = (get_net_status() == "Wi-Fi OK")
    local fl = get_frontlight_pct()
    return {
        { id = "night", label = night and "Notte: ON" or "Notte: OFF", active = night },
        { id = "clean", label = "Pulisci (Full Refresh)", active = false },
        { id = "wifi",  label = wifi_on and "Wi-Fi: ON" or "Wi-Fi: OFF", active = wifi_on },
        { id = "light", label = (fl > 0) and ("Luce Frontale: " .. tostring(fl) .. "%") or "Luce Frontale: OFF", active = (fl > 0) },
        { id = "sleep", label = "Standby", active = false },
    }
end

function StickyHomeScreen:build_submenu_items(which)
    if which == "games" then
        return {
            { id = "sudoku", label = "Sudoku", sub = "Carta e Penna Pura - Sync Cloudflare" },
        }
    elseif which == "apps" then
        return {
            { id = "stats", label = "Statistiche di Lettura", sub = "Calendario e tempi KOReader" },
            { id = "crosspoint", label = "CrossPoint Sync", sub = "Stato e sincronizzazione" },
        }
    elseif which == "settings" then
        local fl = get_frontlight_pct()
        local wifi_on = (get_net_status() == "Wi-Fi OK")
        return {
            { id = "light", label = (fl > 0) and ("Luce Frontale: " .. tostring(fl) .. "%") or "Luce Frontale: OFF", sub = "Tocca per cambiare intensita" },
            { id = "wifi", label = wifi_on and "Wi-Fi: ON" or "Wi-Fi: OFF", sub = "Impostazioni Wi-Fi Android" },
            { id = "sudoku_cfg", label = "Configura Sync Sudoku", sub = "Worker URL e Token" },
            { id = "koreader_ui", label = "Libreria / Menu KOReader", sub = "Torna all'interfaccia KOReader" },
        }
    end
    return {}
end

function StickyHomeScreen:paintTo(bb)
    self.L = Renderer.layout(Screen:getWidth(), Screen:getHeight())
    if self.view == "standby" then
        Renderer.draw_standby(bb, self.L)
        return
    end
    if self.view == "home" then
        local info = {
            battery = get_battery_pct(),
            net_status = get_net_status(),
            focused_btn = self.focused_btn,
            last_book = get_last_book(),
        }
        Renderer.draw_home(bb, self.L, info)
    elseif self.view == "games" then
        Renderer.draw_submenu(bb, self.L, "GIOCHI", self:build_submenu_items("games"), self.status_msg)
    elseif self.view == "apps" then
        Renderer.draw_submenu(bb, self.L, "APPLICAZIONI", self:build_submenu_items("apps"), self.status_msg)
    elseif self.view == "settings" then
        Renderer.draw_submenu(bb, self.L, "IMPOSTAZIONI", self:build_submenu_items("settings"), self.status_msg)
    end

    if self.show_cc then
        Renderer.draw_control_center(bb, self.L, self:build_cc_items())
    end
end

function StickyHomeScreen:to_base(x, y)
    return (x - self.L.ox) / self.L.scale, (y - self.L.oy) / self.L.scale
end

local function in_rect(x, y, rx, ry, rw, rh)
    return x >= rx and x <= (rx + rw) and y >= ry and y <= (ry + rh)
end

function StickyHomeScreen:close_to_koreader()
    UIManager:unschedule(self.clock_task)
    if ACTIVE_HOME_SCREEN == self then ACTIVE_HOME_SCREEN = nil end
    UIManager:close(self)
    UIManager:setDirty("all", "full")
end

function StickyHomeScreen:open_books_library()
    local books_dir = find_books_dir()
    self:close_to_koreader()
    UIManager:scheduleIn(0.1, function()
        -- Chiude correttamente ReaderUI tramite UIManager (mai chiamare onClose() direttamente!)
        if ReaderUI.instance then
            pcall(function() UIManager:close(ReaderUI.instance) end)
        end
        if books_dir then
            pcall(function() G_reader_settings:saveSetting("home_dir", books_dir) end)
            if FileManager.instance and FileManager.instance.file_chooser then
                pcall(function() FileManager.instance.file_chooser:changeToPath(books_dir) end)
            else
                pcall(function() FileManager:showFiles(books_dir) end)
            end
        elseif not FileManager.instance then
            pcall(function() FileManager:showFiles() end)
        end
    end)
end

function StickyHomeScreen:open_book_direct(filepath)
    self:close_to_koreader()
    UIManager:scheduleIn(0.1, function()
        -- Se questo libro e' gia' il documento aperto sotto StickyHome, basta mostrarlo!
        if ReaderUI.instance and ReaderUI.instance.document and ReaderUI.instance.document.file == filepath then
            UIManager:setDirty("all", "full")
            return
        end
        -- Percorso nativo ufficiale protetto con pcall per evitare crash/ANR al rientro dal tap
        local ok, err = pcall(function()
            ReaderUI:showReader(filepath)
        end)
        if not ok then
            UIManager:show(InfoMessage:new{
                text = _("Impossibile aprire il libro:\n") .. tostring(err),
                timeout = 5,
            })
        end
    end)
end

function StickyHomeScreen:go_home()
    self.show_cc = false
    self.focused_btn = nil
    self.status_msg = ""
    self.view = "home"
    UIManager:setDirty(self, "full")
end

function StickyHomeScreen:handle_cc_action(id)
    if id == "night" then
        pcall(function()
            Screen:toggleNightMode()
            G_reader_settings:flipNilOrFalse("night_mode")
        end)
        UIManager:setDirty("all", "full")
    elseif id == "clean" then
        self.show_cc = false
        UIManager:setDirty("all", "full")
    elseif id == "wifi" then
        pcall(function()
            if NetworkMgr:isWifiOn() then NetworkMgr:disableWifi() else NetworkMgr:enableWifi() end
        end)
        UIManager:scheduleIn(1, function() UIManager:setDirty(self, "fast") end)
    elseif id == "light" then
        cycle_frontlight()
        UIManager:setDirty(self, "fast")
    elseif id == "sleep" then
        self.show_cc = false
        self.view = "standby"
        UIManager:setDirty(self, "full")
    end
end

function StickyHomeScreen:handle_submenu_action(id)
    if id == "sudoku" then
        self.focused_btn = nil
        UIManager:broadcastEvent(Event:new("OpenSudokuSticky"))
    elseif id == "stats" then
        self:close_to_koreader()
        UIManager:nextTick(function()
            UIManager:broadcastEvent(Event:new("ShowCalendarView"))
        end)
    elseif id == "crosspoint" then
        self:close_to_koreader()
        UIManager:nextTick(function()
            UIManager:show(InfoMessage:new{ text = _("Apri un libro e usa Progress sync per sincronizzare con CrossPoint.") })
        end)
    elseif id == "light" then
        cycle_frontlight()
        UIManager:setDirty(self, "fast")
    elseif id == "wifi" then
        pcall(function()
            if NetworkMgr:isWifiOn() then NetworkMgr:disableWifi() else NetworkMgr:enableWifi() end
        end)
        UIManager:scheduleIn(1, function() UIManager:setDirty(self, "fast") end)
    elseif id == "sudoku_cfg" then
        UIManager:broadcastEvent(Event:new("ConfigureSudokuSync"))
    elseif id == "koreader_ui" then
        self:close_to_koreader()
    end
end

function StickyHomeScreen:onTap(_, ges)
    if not ges or not ges.pos then return true end
    local x, y = self:to_base(ges.pos.x, ges.pos.y)

    if self.view == "standby" then
        self:go_home()
        return true
    end

    if self.show_cc then
        if in_rect(x, y, 424, 8, 44, 40) or y > 420 then
            self.show_cc = false
            UIManager:setDirty(self, "full")
            return true
        end
        local cc_items = self:build_cc_items()
        for i, item in ipairs(cc_items) do
            local cy = 72 + (i - 1) * (56 + 12)
            if in_rect(x, y, 16, cy, 448, 56) then
                self:handle_cc_action(item.id)
                return true
            end
        end
        return true
    end

    if self.view == "home" then
        -- Fascia centrale 60%: 4 pulsanti
        for i = 1, 4 do
            local by = 180 + (i - 1) * (98 + 16)
            if in_rect(x, y, 16, by, 448, 98) then
                self.focused_btn = nil
                if i == 1 then
                    self:open_books_library()
                elseif i == 2 then
                    self.view = "apps"
                    UIManager:setDirty(self, "full")
                elseif i == 3 then
                    self.view = "games"
                    UIManager:setDirty(self, "full")
                elseif i == 4 then
                    self.view = "settings"
                    UIManager:setDirty(self, "full")
                end
                return true
            end
        end

        -- Fascia inferiore 20%: Card "Riprendi Lettura"
        if in_rect(x, y, 16, 656, 448, 128) then
            local book = get_last_book()
            if book and book.file then
                self:open_book_direct(book.file)
            else
                self:open_books_library()
            end
            return true
        end
        return true
    end

    -- Sotto-menu (apps / games / settings)
    if in_rect(x, y, 424, 10, 44, 40) then
        self:go_home()
        return true
    end
    local items = self:build_submenu_items(self.view)
    for i, item in ipairs(items) do
        local by = 86 + (i - 1) * (82 + 16)
        if in_rect(x, y, 16, by, 448, 82) then
            self:handle_submenu_action(item.id)
            return true
        end
    end
    return true
end

function StickyHomeScreen:onSwipe(_, ges)
    if not ges or not ges.pos then return true end
    local _, y = self:to_base(ges.pos.x, ges.pos.y)
    -- Centro di Controllo: swipe dall'alto verso il basso
    if ges.direction == "south" and y < 180 and self.view ~= "standby" then
        self.show_cc = true
        UIManager:setDirty(self, "fast")
        return true
    end
    -- Chiudi Centro di Controllo con swipe verso l'alto
    if self.show_cc and ges.direction == "north" then
        self.show_cc = false
        UIManager:setDirty(self, "full")
        return true
    end
    -- Indietro nei sotto-menu: swipe SX->DX (east) torna un passo indietro (Home)
    if ges.direction == "east" and self.view ~= "home" and self.view ~= "standby" then
        self:go_home()
        return true
    end
    -- Home globale: swipe dal bordo inferiore verso l'alto
    if ges.direction == "north" and y >= 640 and self.view ~= "home" then
        self:go_home()
        return true
    end
    return true
end

function StickyHomeScreen:onClose()
    if self.show_cc then
        self.show_cc = false
        UIManager:setDirty(self, "full")
        return true
    end
    if self.view ~= "home" then
        self:go_home()
        return true
    end
    -- Gia in Sticky Home: resta in Home senza chiedere uscita da KOReader
    return true
end

function StickyHomeScreen:onSuspend()
    if self.view == "home" then
        self.show_cc = false
        self.view = "standby"
        UIManager:setDirty(self, "full")
    end
end

-- ============================================================
-- Plugin KOReader StickyHome (ZERO override di FileManager/ReaderUI onClose!)
-- ============================================================
local StickyHomePlugin = WidgetContainer:extend{
    name = "stickyhome",
}

function StickyHomePlugin:init()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)

    -- Disabilita nativamente il popup "Vuoi uscire da KOReader?" sul tasto Back/fisico
    pcall(function()
        G_reader_settings:saveSetting("back_to_exit", "disable")
        G_reader_settings:saveSetting("auto_disable_wifi", true)
        G_reader_settings:flush()
    end)

    -- Imposta Books/ come cartella predefinita della libreria
    local books_dir = find_books_dir()
    if books_dir then
        pcall(function() G_reader_settings:saveSetting("home_dir", books_dir) end)
    end

    -- 1) DENTRO UN LIBRO (ReaderUI):
    -- Il tasto fisico centrale del Tolino invia KEYCODE_BACK ("Back") -> gestito da self.ui.back:onBack().
    -- Sostituiamo SOLO onBack (MAI onClose!) cosi' riporta istantaneamente alla Sticky Home 20/60/20,
    -- senza mai mostrare "Location history is empty" e lasciando il libro pronto sotto per "Riprendi Lettura".
    if self.ui and self.ui.document and self.ui.back then
        self.ui.back.onBack = function()
            self:openHome()
            return true
        end
    end

    -- 2) NELLA LIBRERIA E-READER (FileManager, MAI dentro un libro aperto!):
    -- a) Tasto fisico centrale (file_chooser.onBack) -> torna istantaneamente alla Sticky Home
    -- b) Swipe SX->DX (onSwipeFM): se pag > 1 sfoglia; se pag 1 risale alla cartella padre o torna in Sticky Home
    if self.ui and not self.ui.document then
        if self.ui.file_chooser then
            self.ui.file_chooser.onBack = function()
                self:openHome()
                return true
            end
        end
        if type(self.ui.onSwipeFM) == "function" then
            local orig_swipe_fm = self.ui.onSwipeFM
            self.ui.onSwipeFM = function(fm, ges)
                if ges and ges.direction == "east" then
                    local fc = fm.file_chooser
                    if fc and (fc.page or 1) <= 1 then
                        local cur = fc.path or ""
                        local bdir = find_books_dir() or ""
                        if bdir ~= "" and #cur > #bdir and cur:sub(1, #bdir) == bdir then
                            local parent = cur:match("^(.*)/[^/]+$")
                            if parent and #parent >= #bdir then
                                pcall(function() fc:changeToPath(parent) end)
                                return true
                            end
                        end
                        self:openHome()
                        return true
                    end
                end
                return orig_swipe_fm(fm, ges)
            end
        end
    end

    -- 3) Avvio automatico sulla Home 20/60/20 all'apertura di KOReader (FileManager)
    if not AUTO_LAUNCHED_ONCE and self.ui and not self.ui.document then
        AUTO_LAUNCHED_ONCE = true
        consume_home_trigger()
        UIManager:nextTick(function()
            self:openHome()
        end)
    end
end

function StickyHomePlugin:onResume()
    if consume_home_trigger() then
        UIManager:nextTick(function()
            UIManager:broadcastEvent(Event:new("CloseSudokuToHome"))
            self:openHome()
        end)
    end
end

function StickyHomePlugin:onDispatcherRegisterActions()
    Dispatcher:registerAction("stickyhome_open", {
        category = "none",
        event = "OpenStickyHome",
        title = _("Sticky Home"),
        general = true,
    })
end

function StickyHomePlugin:openHome()
    if ACTIVE_HOME_SCREEN then
        pcall(function()
            UIManager:unschedule(ACTIVE_HOME_SCREEN.clock_task)
            UIManager:close(ACTIVE_HOME_SCREEN)
        end)
        ACTIVE_HOME_SCREEN = nil
    end
    local screen = StickyHomeScreen:new{}
    ACTIVE_HOME_SCREEN = screen
    UIManager:show(screen)
    UIManager:setDirty(screen, "full")
end

function StickyHomePlugin:onOpenStickyHome()
    self:openHome()
    return true
end

function StickyHomePlugin:addToMainMenu(menu_items)
    menu_items.sticky_home = {
        text = _("Sticky Home"),
        sorting_hint = "tools",
        callback = function()
            self:openHome()
        end,
    }
end

return StickyHomePlugin
