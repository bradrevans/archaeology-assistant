-- ui/window.lua
-- In-game movable, resizable, scrollable UI controller for the Archaeology Assistant plugin.
-- Built on PrettyUI (dependency 6398181) with RS3 Ribbon Bar hub integration.
-- Delegates theme/text metrics to ui/theme, floating tooltips to ui/tooltip, and widget construction to ui/widgets.

local Utils = require("core/utils")
local DB = require("core/db")
local Artefacts = require("data/artefacts")
local Materials = require("data/materials")
local Locations = require("data/locations")
local Theme = require("ui/theme")
local Tooltip = require("ui/tooltip")
local Widgets = require("ui/widgets")
local LocateWindow = require("ui/locate_window")

local okOverlay, Overlay = xpcall(function()
    return require("ui/overlay")
end, function(err)
    print("[ArchAssistant ERROR] Failed to require('ui/overlay'): " .. tostring(err))
end)

local Window = {}
Window.__index = Window

local COL_FILTER_MODES = {
    { id = "all",        label = "Show: All",     menuLabel = "All",           tooltip = "Show all Archaeology collections (respecting your Level Req setting)." },
    { id = "incomplete", label = "Incomplete",    menuLabel = "Incomplete",    tooltip = "Show only collections you have not yet completed or submitted." },
    { id = "targeted",   label = "Targeted",      menuLabel = "Targeted",      tooltip = "Show only collections you have targeted/tracked (Target > 0)." },
    { id = "tetra",      label = "Tetra Pieces",  menuLabel = "Tetra Pieces",  tooltip = "Show only collections that reward Tetracompass pieces." },
    { id = "powers",     label = "Powers/Relics", menuLabel = "Powers/Relics", tooltip = "Show only collections that unlock Relic powers, weapons, or mysteries." }
}

local ART_FILTER_MODES = {
    { id = "ALL",      label = "Show: All",     menuLabel = "All",     tooltip = "Show all damaged artefacts in your containers plus any artefacts needed for tracked collections." },
    { id = "TARGETED", label = "Show: Tracked", menuLabel = "Tracked", tooltip = "Show only artefacts required for your currently tracked collections." },
    { id = "OWNED",    label = "Show: Owned",   menuLabel = "Owned",   tooltip = "Show only artefacts you currently own in your active containers (Backpack, Bank, Workbench, BoB)." }
}

local ART_STATUS_FILTERS = {
    { id = "all",           label = "Status: All", menuLabel = "All",        tooltip = "Show all artefacts regardless of repair or submission status." },
    { id = "short_art",     label = "Short Art",   menuLabel = "Short Art",  tooltip = "Show artefacts where you still need to excavate more damaged artefacts to meet your target." },
    { id = "short_mats",    label = "Short Mats",  menuLabel = "Short Mats", tooltip = "Show included artefacts that are missing one or more required materials to restore." },
    { id = "ready_restore", label = "Ready",       menuLabel = "Ready",      tooltip = "Show artefacts where you have at least 1 damaged artefact and enough materials to restore it now." },
    { id = "ready_submit",  label = "To Submit",   menuLabel = "To Submit",  tooltip = "Show restored artefacts ready to hand in to a collector (or already restored for your target)." },
    { id = "submitted",     label = "Submitted",   menuLabel = "Submitted",  tooltip = "Show artefacts that have already been submitted for their tracked collection." },
}

local DUPES_MODES = {
    { id = "ALL",  label = "Dupes: All", menuLabel = "All", tooltip = "Include all damaged duplicates you own (calculates materials for every damaged copy)." },
    { id = "ONE",  label = "Dupes: 1x",  menuLabel = "1x",  tooltip = "Include at most 1 of each non-targeted damaged artefact (ignores extra duplicates)." },
    { id = "ZERO", label = "Include: 0", menuLabel = "0",   tooltip = "Set all non-targeted artefacts to 0 included so you can manually '+' only the ones you want to repair." }
}

local MAT_FILTER_MODES = {
    { id = "all",        label = "Show: All",                menuLabel = "All",                tooltip = "Show all materials required for your currently included artefacts." },
    { id = "short",      label = "Show: Short Only",         menuLabel = "Short Only",         tooltip = "Show only materials where your total owned count is short of what is required." },
    { id = "actionable", label = "Show: Short / Bank / BoB", menuLabel = "Short / Bank / BoB", tooltip = "Show materials you are short of or still need to withdraw from your Bank / BoB." }
}

local LEVEL_FILTER_MODES = {
    { id = "partial",  label = "Level: Can Start",    menuLabel = "Can Start",    tooltip = "Show collections where you have the level to gather at least one artefact (default)." },
    { id = "complete", label = "Level: Can Complete", menuLabel = "Can Complete", tooltip = "Show only collections where you meet the level to gather every artefact and finish." },
    { id = "all",      label = "Level: Show All",     menuLabel = "Show All",     tooltip = "Show all Archaeology collections regardless of your current Archaeology level." }
}

local LOCATE_MATS_MODES = {
    { id = "caches", label = "Locate Mats: Caches Only",        menuLabel = "Caches Only",        tooltip = "Guide only to Material Caches (100% gather chance) when locating a material." },
    { id = "both",   label = "Locate Mats: Caches + Hotspots",  menuLabel = "Caches + Hotspots",  tooltip = "Include excavation hotspots as well as Material Caches when locating a material." }
}

local HOTKEY_CONFIG = {
    window       = { dbKey = "arch_hotkey_window",        defaultSpec = "ctrl+alt+A", label = "Window" },
    overheads    = { dbKey = "arch_hotkey_overheads",     defaultSpec = "ctrl+alt+O", label = "Overheads" },
    guidance     = { dbKey = "arch_hotkey_guidance",      defaultSpec = "ctrl+alt+R", label = "Guidance" },
    locateWindow = { dbKey = "arch_hotkey_locate_window", defaultSpec = "ctrl+alt+L", label = "Locate Window" },
}

local LEGACY_HOTKEY_MAP = {
    ctrl_alt_a   = "ctrl+alt+A",
    ctrl_shift_a = "ctrl+shift+A",
    alt_shift_a  = "alt+shift+A",
    ctrl_alt_w   = "ctrl+alt+W",
    ctrl_alt_o   = "ctrl+alt+O",
    ctrl_shift_o = "ctrl+shift+O",
    alt_shift_o  = "alt+shift+O",
    ctrl_alt_h   = "ctrl+alt+H",
    ctrl_alt_g   = "ctrl+alt+R",
    ctrl_shift_g = "ctrl+shift+G",
    alt_shift_g  = "alt+shift+G",
    ctrl_alt_l   = "ctrl+alt+L",
    off          = "off",
}

local MODIFIER_GAMEKEYS = {
    LCTRL = true, RCTRL = true, CTRL = true, CONTROL = true, LCONTROL = true, RCONTROL = true,
    LALT = true, RALT = true, ALT = true,
    LSHIFT = true, RSHIFT = true, SHIFT = true,
    LMETA = true, RMETA = true, META = true,
}

local GAMEKEY_CANDIDATES = {
    "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M",
    "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z",
    "ZERO", "ONE", "TWO", "THREE", "FOUR", "FIVE", "SIX", "SEVEN", "EIGHT", "NINE",
    "NUM_0", "NUM_1", "NUM_2", "NUM_3", "NUM_4", "NUM_5", "NUM_6", "NUM_7", "NUM_8", "NUM_9",
    "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
    "SPACE", "TAB", "MINUS", "EQUALS", "LEFT_BRACKET", "RIGHT_BRACKET",
    "SEMICOLON", "APOSTROPHE", "COMMA", "PERIOD", "SLASH", "BACKSLASH", "GRAVE", "TILDE",
    "INSERT", "HOME", "END", "PAGE_UP", "PAGE_DOWN",
    "ESCAPE", "ESC", "BACKSPACE", "DELETE", "DEL",
}

local function resolveGameKeyName(gkVal)
    if not GameKey or gkVal == nil then return nil end
    for _, name in ipairs(GAMEKEY_CANDIDATES) do
        local ok, v = pcall(function() return GameKey[name] end)
        if ok and v ~= nil and v == gkVal then
            return name
        end
    end
    local found = nil
    pcall(function()
        for k, v in pairs(GameKey) do
            if type(k) == "string" and v == gkVal then
                found = k
                break
            end
        end
    end)
    return found
end

local function parseHotkeySpec(specStr)
    if not specStr or specStr == "" or specStr == "off" then
        return nil
    end
    local ctrl, alt, shift, keyName = false, false, false, nil
    for part in string.gmatch(tostring(specStr), "[^+]+") do
        local low = string.lower(part)
        if low == "ctrl" then
            ctrl = true
        elseif low == "alt" then
            alt = true
        elseif low == "shift" then
            shift = true
        else
            keyName = part
        end
    end
    if not keyName or keyName == "" then return nil end
    return { ctrl = ctrl, alt = alt, shift = shift, key = keyName }
end

local function formatHotkeySpec(specStr)
    if not specStr or specStr == "" or specStr == "off" then
        return "Disabled"
    end
    local p = parseHotkeySpec(specStr)
    if not p then return "Disabled" end
    local parts = {}
    if p.ctrl then table.insert(parts, "Ctrl") end
    if p.alt then table.insert(parts, "Alt") end
    if p.shift then table.insert(parts, "Shift") end
    table.insert(parts, p.key)
    return table.concat(parts, " + ")
end

local COL_TARGET_ACTIONS = {
    { id = "max",   label = "Target Max", menuLabel = "Target Max", tooltip = "Set all tracked collections to the maximum possible completions from your owned artefacts." },
    { id = "min",   label = "Target Min", menuLabel = "Target Min", tooltip = "Set all tracked collections to how many complete sets you have both the artefacts and materials to restore right now (min 1)." },
    { id = "reset", label = "Reset",      menuLabel = "Reset",      tooltip = "Reset all tracked collections' target quantities back to 1." }
}

local function matchesArtefactStatusFilter(item, modeId)
    if not item or modeId == "all" then return true end
    local eff = item.effectiveCount or 0
    local toRestore = (item.toRestoreCount ~= nil) and item.toRestoreCount or eff
    local restoredUsed = math.max(0, eff - toRestore)
    local maxNow = item.maxPossibleNow or 0
    local readyNow = math.min(eff, restoredUsed + math.min(maxNow, toRestore))

    if modeId == "submitted" then
        return item.isSubmitted == true
    elseif modeId == "ready_submit" then
        return (not item.isSubmitted) and ((eff > 0 and toRestore == 0) or (item.ownedRestored or 0) > 0)
    elseif modeId == "ready_restore" then
        return (not item.excluded or eff == 0) and maxNow >= 1 and (eff == 0 or toRestore > 0)
    elseif modeId == "short_art" then
        return (not item.excluded) and eff > 0 and toRestore > 0 and (restoredUsed + (item.ownedDamaged or 0)) < eff
    elseif modeId == "short_mats" then
        return (not item.excluded) and eff > 0 and toRestore > 0 and (item.missingMatTypes or 0) > 0
    end
    return true
end

local HUB_EVENT_ID = "arch_assistant_hub"
local MOUNT_EVENT_ID = "arch_assistant_mount"

local function canLocateArtefact(art)
    if not art then return false end
    if art.isTetracompass then return false end
    local lowerName = string.lower(tostring(art.name or ""))
    if string.find(lowerName, "tetracompass", 1, true) then
        return false
    end
    return true
end
local RESIZE_EVENT_ID = "arch_assistant_resize"
local VIEWPORT_ROW_SLOTS = 18

function Window.new(tracker)
    local self = setmetatable({}, Window)
    self.tracker = tracker
    self.mounted = false
    self.activeTab = DB.get("arch_active_tab", "collections")
    self.colFilterIndex = 1
    self.artStatusFilterIndex = 1
    self.collectionRows = {}
    self.currentCollections = {}
    self.materialRows = {}
    self.artefactRows = {}
    self.currentArtefacts = {}
    self.currentMaterials = {}
    self.colSearchQuery = ""
    self.artSearchQuery = ""
    self.matSearchQuery = ""
    self.searchField = nil
    self.btnSearchClear = nil
    self.hubParent = nil
    self.hubToggleBtn = nil
    self.overlay = nil
    self.locateWindowEnabled = DB.getBool("arch_locate_window_enabled", true)
    self.tooltip = nil
    self.previousTab = "collections"

    if okOverlay and Overlay then
        local okO, oInstance = xpcall(function()
            return Overlay.new(tracker)
        end, function(err)
            print("[ArchAssistant ERROR] Failed to instantiate Overlay: " .. tostring(err))
        end)
        if okO and oInstance then
            self.overlay = oInstance
        end
    end

    self.locateWindow = LocateWindow.new(function()
        if self:clearLocateTarget() then
            self:refresh()
        end
    end)

    self.isVisible = DB.getBool("arch_win_visible", true)
    self.prioritiseCaches = DB.getBool("arch_prioritise_caches", true)

    if Event and Event.ContentLayerReady and Event.ContentLayerReady.Subscribe then
        Event.ContentLayerReady.Subscribe(HUB_EVENT_ID, function(event)
            if event and event.component then
                self:populateRibbonHub(event.component)
            end
        end)
    end

    if not self:tryMount() then
        if Event and Event.Logic and Event.Logic.Subscribe then
            Event.Logic.Subscribe(MOUNT_EVENT_ID, function()
                if self:tryMount() then
                    Event.Logic.Unsubscribe(MOUNT_EVENT_ID)
                    self:refresh()
                end
            end)
        end
    end

    return self
end

-- ============================================================================
-- Window Mounting & Construction
-- ============================================================================

function Window:tryMount()
    if self.mounted then return true end

    local parent = Theme.resolveParent()
    if not parent then return false end
    self.parent = parent

    local savedX = tonumber(DB.get("arch_win_x", Theme.DEFAULT_X)) or Theme.DEFAULT_X
    local savedY = tonumber(DB.get("arch_win_y", Theme.DEFAULT_Y)) or Theme.DEFAULT_Y
    local savedW = math.max(Theme.MIN_W, tonumber(DB.get("arch_win_w", Theme.DEFAULT_W)) or Theme.DEFAULT_W)
    local savedH = math.max(Theme.MIN_H, tonumber(DB.get("arch_win_h", Theme.DEFAULT_H)) or Theme.DEFAULT_H)

    if parent.width and parent.width > 100 then
        savedW = math.min(savedW, parent.width)
        savedX = Utils.clamp(savedX, 0, math.max(0, parent.width - savedW))
    end
    if parent.height and parent.height > 100 then
        savedH = math.min(savedH, parent.height)
        savedY = Utils.clamp(savedY, 0, math.max(0, parent.height - savedH))
    end

    if prettyui and prettyui.Window then
        self:buildPrettyWindow(parent, savedX, savedY, savedW, savedH)
    else
        self:buildFallbackWindow(parent, savedX, savedY, savedW, savedH)
    end

    self.mounted = true
    return true
end

function Window:handleScrollWheel(comp, delta)
    self._hoveredTableTab = nil
    self._hoveredTableRow = nil
    self:hideRowTooltip()
    local onWheel = (self.win and self.win._onScrollWheel)
        or (self.win and self.win._scroll and self.win._scroll._onScrollWheel)
    if onWheel then
        return onWheel(comp, delta)
    elseif self.win and self.win.ScrollBy then
        self.win:ScrollBy(delta * (self.win.scrollStep or 28))
        return false
    end
    return false
end

function Window:getScaledMousePosForWindow()
    if self._calibratedMouseScale and Mouse and Mouse.GetPosition then
        local okR, raw = pcall(Mouse.GetPosition)
        if okR and raw and type(raw.x) == "number" and type(raw.y) == "number" then
            return raw.x / self._calibratedMouseScale, raw.y / self._calibratedMouseScale
        end
    end
    if Theme.getScaledMousePos then
        return Theme.getScaledMousePos()
    end
    return nil, nil
end

function Window:getTableLayerGeometry(tblLayer)
    if not tblLayer or not self.root then return nil end
    local scrollRoot = self.win and self.win._scroll and self.win._scroll.root
    local scrollY = (self.win and self.win._scroll and self.win._scroll.scrollY) or 0
    local rx = self.root.x or 0
    local ry = self.root.y or 0
    local sx = (scrollRoot and scrollRoot.x) or 0
    local sy = (scrollRoot and scrollRoot.y) or 0
    local tblX = rx + sx + (tblLayer.x or 0)
    local tblY = ry + sy + (tblLayer.y or 0) - scrollY
    local viewTop = ry + sy
    local viewBottom = viewTop + ((scrollRoot and scrollRoot.height) or self.root.height or 0)
    local tblW = (tblLayer.width and tblLayer.width > 0 and tblLayer.width) or self.root.width or 480
    return tblX, tblY, tblW, viewTop, viewBottom
end

function Window:clearHoveredLocateBtn()
    if self._hoveredLocateIcon and self._hoveredLocateIcon.setHovered then
        self._hoveredLocateIcon.setHovered(false)
    end
    self._hoveredLocateIcon = nil
    self._hoveredOnLocateBtn = false
end

function Window:updateTableHover()
    if not self.isVisible or self._isResizing or not self._tableMouseInside or self._tableMouseInside ~= self.activeTab then
        self:clearHoveredLocateBtn()
        return
    end
    local tblLayer, visibleCount
    if self.activeTab == "collections" then
        tblLayer = self.collectionsTableLayer
        visibleCount = self.visibleColRowCount or 0
    elseif self.activeTab == "artefacts" then
        tblLayer = self.artefactTableLayer
        visibleCount = self.visibleArtRowCount or 0
    else
        tblLayer = self.tableLayer
        visibleCount = self.visibleRowCount or 0
    end
    if not tblLayer or tblLayer.hidden or visibleCount <= 0 then
        self:clearHoveredLocateBtn()
        if self._hoveredTableRow ~= nil then
            self._hoveredTableTab = nil
            self._hoveredTableRow = nil
            self:hideRowTooltip()
        end
        return
    end

    local mx, my = self:getScaledMousePosForWindow()
    local tblX, tblY, tblW, viewTop, viewBottom = self:getTableLayerGeometry(tblLayer)
    if not tblX or not mx or not my then return end

    if my < viewTop or my > viewBottom or mx < (tblX + 8) or mx > (tblX + tblW - 8) then
        self:clearHoveredLocateBtn()
        if self._hoveredTableRow ~= nil then
            self._hoveredTableTab = nil
            self._hoveredTableRow = nil
            self:hideRowTooltip()
        end
        return
    end

    local localX = mx - tblX
    local localY = my - tblY
    local rowIdx = math.floor((localY - 24) / Theme.ROW_HEIGHT) + 1
    if rowIdx < 1 or rowIdx > visibleCount or localY < 24 then
        self:clearHoveredLocateBtn()
        if self._hoveredTableRow ~= nil then
            self._hoveredTableTab = nil
            self._hoveredTableRow = nil
            self:hideRowTooltip()
        end
        return
    end

    local overLocateBtn = false
    local hoveredIcon = nil
    if self.activeTab == "artefacts" and self._artLocVisible ~= false then
        local locX = self._artLocX or 202
        if localX >= (locX - 1) and localX <= (locX + 23) then
            local item = self.currentArtefacts and self.currentArtefacts[rowIdx]
            if item and canLocateArtefact(item.artefact) then
                overLocateBtn = true
                local slotIdx = rowIdx - (self._lastArtFirstIdx or 1) + 1
                local rowUI = self.artefactRows and self.artefactRows[slotIdx]
                hoveredIcon = rowUI and rowUI.locateIcon or nil
            end
        end
    elseif self.activeTab == "materials" then
        if localX >= 208 and localX <= 232 then
            local item = self.currentMaterials and self.currentMaterials[rowIdx]
            local mat = item and item.material
            if item and not (mat and mat.isArchMaterial == false) then
                overLocateBtn = true
                local slotIdx = rowIdx - (self._lastMatFirstIdx or 1) + 1
                local rowUI = self.materialRows and self.materialRows[slotIdx]
                hoveredIcon = rowUI and rowUI.locateIcon or nil
            end
        end
    end

    if self._hoveredLocateIcon ~= hoveredIcon then
        if self._hoveredLocateIcon and self._hoveredLocateIcon.setHovered then
            self._hoveredLocateIcon.setHovered(false)
        end
        self._hoveredLocateIcon = hoveredIcon
        if hoveredIcon and hoveredIcon.setHovered then
            hoveredIcon.setHovered(true)
        end
    end

    if self._hoveredTableTab ~= self.activeTab
        or self._hoveredTableRow ~= rowIdx
        or self._hoveredOnLocateBtn ~= overLocateBtn then
        self._hoveredTableTab = self.activeTab
        self._hoveredTableRow = rowIdx
        self._hoveredOnLocateBtn = overLocateBtn
        if overLocateBtn then
            if self.activeTab == "artefacts" then
                local item = self.currentArtefacts and self.currentArtefacts[rowIdx]
                local art = item and item.artefact
                if art then
                    local active = (self._activeLocateKey ~= nil and self._activeLocateKey == art.name)
                    local title = active and ("Stop Locating: " .. art.name) or ("Locate: " .. art.name)
                    self:showRowTooltip(title, "Click to toggle step-by-step navigation & world highlights.", nil, Theme.COL_CYAN, art.restoredId or art.id)
                end
            else
                local item = self.currentMaterials and self.currentMaterials[rowIdx]
                local mat = item and item.material
                if item then
                    local active = (self._activeLocateKey ~= nil and self._activeLocateKey == item.name)
                    local title = active and ("Stop Locating: " .. item.name) or ("Locate: " .. item.name)
                    self:showRowTooltip(title, "Click to toggle step-by-step navigation & world highlights.", nil, Theme.COL_GOLD, mat and mat.id)
                end
            end
        elseif self.activeTab == "collections" then
            self:onHoverCollectionRow(rowIdx)
        elseif self.activeTab == "artefacts" then
            self:onHoverArtefactRow(rowIdx)
        else
            self:onHoverMaterialRow(rowIdx)
        end
    end
end

function Window:onLogicTick()
    if self._activeLocateSpec and self.locateWindow then
        self._locWinTick = (self._locWinTick or 0) + 1
        if self._locWinTick >= 4 then
            self._locWinTick = 0
            self:updateLocateWindow()
        end
    end

    local isHubTip = (self._pendingHeaderTip and self._pendingHeaderTip.isHubTip == true)
    if self.tooltip and self.tooltip.root and not self.tooltip.root.hidden then
        if isHubTip then
            if self.hubParent and self.hubParent.hidden then
                self:hideRowTooltip()
                self._pendingHeaderTip = nil
                return
            end
        else
            if not self.isVisible or self._isResizing then
                self._hoveredTableTab = nil
                self._hoveredTableRow = nil
                self:hideRowTooltip()
                self._pendingHeaderTip = nil
                return
            end
            if self.root then
                local mx, my = self:getScaledMousePosForWindow()
                local wx, wy, ww, wh = self.root.x, self.root.y, self.root.width, self.root.height
                if mx and my and wx and wy and ww and wh and ww > 0 and wh > 0 then
                    if mx < wx or mx > (wx + ww) or my < wy or my > (wy + wh) then
                        self._hoveredTableTab = nil
                        self._hoveredTableRow = nil
                        self:hideRowTooltip()
                        self._pendingHeaderTip = nil
                        return
                    end
                end
            end
        end
    end

    self:updateTableHover()

    local tip = self._pendingHeaderTip
    if not tip then return end
    if (tip.isHubTip and self.hubParent and self.hubParent.hidden)
        or (not tip.isHubTip and (not self.isVisible or self._isResizing)) then
        if tip.shown then self:hideRowTooltip() end
        self._pendingHeaderTip = nil
        return
    end
    local pos = Mouse and Mouse.GetPosition and Mouse.GetPosition()
    if pos then
        if tip.lastX == nil then
            tip.lastX, tip.lastY = pos.x, pos.y
        elseif math.abs(pos.x - tip.lastX) > 1 or math.abs(pos.y - tip.lastY) > 1 then
            tip.lastX, tip.lastY = pos.x, pos.y
            tip.ticks = 0
            if tip.shown then
                tip.shown = false
                self:hideRowTooltip()
            end
            return
        end
    end
    tip.ticks = tip.ticks + 1
    if not tip.shown and tip.ticks >= 50 then
        tip.shown = true
        local bodyStr = (type(tip.body) == "function") and tip.body() or tip.body
        self:showRowTooltip(bodyStr or "", "", nil, Theme.COL_WHITE, nil, tip.isHubTip)
    end
end

function Window:bindDelayedTooltip(btn, titleText, tooltipText, isHubTip)
    if not btn or not btn.root then return nil end
    if btn.widget and btn.widget.SetHoverCursor then
        btn.widget:SetHoverCursor(nil)
    end
    if not tooltipText or tooltipText == "" then return nil end
    local function clearTip()
        local tip = self._pendingHeaderTip
        if tip and tip.btn == btn then
            if tip.shown then
                self:hideRowTooltip()
            end
            self._pendingHeaderTip = nil
        end
    end
    local function resetAfterClick()
        local tip = self._pendingHeaderTip
        if tip and tip.btn == btn then
            if tip.shown then
                self:hideRowTooltip()
            end
            local pos = Mouse and Mouse.GetPosition and Mouse.GetPosition()
            tip.ticks = 0
            tip.shown = false
            tip.lastX = pos and pos.x or tip.lastX
            tip.lastY = pos and pos.y or tip.lastY
        end
    end
    btn.root:Subscribe(ui.Hook.ONMOUSEOVER, "arch_delayed_tip", function()
        local pos = Mouse and Mouse.GetPosition and Mouse.GetPosition()
        self._pendingHeaderTip = {
            btn = btn,
            title = titleText,
            body = tooltipText,
            isHubTip = (isHubTip == true),
            ticks = 0,
            lastX = pos and pos.x or nil,
            lastY = pos and pos.y or nil,
            shown = false,
        }
        return true
    end)
    btn.root:Subscribe(ui.Hook.ONMOUSELEAVE, "arch_delayed_tip", function()
        clearTip()
        return true
    end)
    return resetAfterClick
end

function Window:createToolbarButton(parent, label, tooltipText, toggleable, onClick)
    local resetTip
    local btn = Widgets.createToolbarButton(parent, label, nil, toggleable, function()
        if resetTip then resetTip() end
        if onClick then onClick() end
    end, function(comp, delta)
        return self:handleScrollWheel(comp, delta)
    end)
    resetTip = self:bindDelayedTooltip(btn, label, tooltipText)
    return btn
end

function Window:createDropdownButton(parent, label, tooltipText, onClick)
    local btn = self:createToolbarButton(parent, label, tooltipText, false, onClick)
    if btn and btn.root then
        if btn.isPretty and btn.widget and btn.widget.content and btn.widget.content.SetSize then
            local c = btn.widget.content
            c:SetPos(2, c.y or 0)
            c:SetSize(-18, c.height or 0, 1.0, (c.height and c.height > 0) and 0 or 1.0)
        end
        local triCol = Theme.COL_CREAM
        local widths = { 7, 5, 3, 1 }
        for i, w in ipairs(widths) do
            local bar = ui.Rectangle.new(btn.root)
            bar.colour = triCol
            bar.fill = true
            bar.clickthrough = true
            bar:SetPos(-9 - math.floor(w / 2), 11 + (i - 1), 1.0, 0)
            bar:SetSize(w, 1)
        end
    end
    return btn
end

function Window:buildPrettyWindow(parent, x, y, w, h)
    local win = prettyui.Window.new(parent, {
        title = "Archaeology Assistant",
        categoryID = "auto",
        x = x,
        y = y,
        width = w,
        height = h,
        minWidth = Theme.MIN_W,
        minHeight = Theme.MIN_H,
        resizable = true,
        scrollable = true,
        scrollStep = 28,
        respectInterfaceLock = false,
        onClose = function()
            self.isVisible = false
            self:hideRowTooltip()
            DB.setBool("arch_win_visible", false)
            self:refreshHub()
        end
    })

    self.win = win
    self.root = win.root
    self.contentParent = win.content

    local HEADER_H = 68
    local scrollRoot = win._scroll and win._scroll.root
    local baseX = (scrollRoot and scrollRoot.x) or 0
    local baseY = (scrollRoot and scrollRoot.y) or 0
    self.stickyHeaderBaseX = baseX
    self.stickyHeaderBaseY = baseY
    self.stickyHeaderH = HEADER_H

    if scrollRoot then
        scrollRoot:SetPos(baseX, baseY + HEADER_H)
        scrollRoot:SetSize(-baseX * 2, -(baseY + HEADER_H) - baseX, 1.0, 1.0)
        if win._scroll.Refresh then win._scroll:Refresh() end
    end

    local headerW = math.max(100, ((win.root and win.root.width) or w) - baseX * 2)
    local stickyHeader = ui.Layer.new(win.root)
    stickyHeader:SetPos(baseX, baseY)
    stickyHeader:SetSize(headerW, HEADER_H)
    local stickyBg = ui.Rectangle.new(stickyHeader)
    stickyBg.colour = Theme.COL_BG_SOLID
    stickyBg.fill = true
    stickyBg:SetPos(0, 0)
    stickyBg:SetSize(headerW, HEADER_H)
    local stickyDiv = ui.Rectangle.new(stickyHeader)
    stickyDiv.colour = Theme.makeColour(0.32, 0.28, 0.22, 0.90)
    stickyDiv.fill = true
    stickyDiv:SetPos(0, HEADER_H - 1)
    stickyDiv:SetSize(headerW, 1)
    self.stickyHeaderDiv = stickyDiv
    self.stickyHeader = stickyHeader
    self.stickyHeaderBg = stickyBg

    self:buildContentComponents(win.content, stickyHeader)
    self:buildDropdownMenu(win.root)
    self.tooltip = Tooltip.new(parent, function(comp, delta)
        return self:handleScrollWheel(comp, delta)
    end)
    Widgets.addCornerResizeGrip(win.root)

    -- Expand PrettyUI's south-east ('se') corner resize handle to a generous 26x26 click box
    if win.resize and win.resize._Refresh then
        local origRefresh = win.resize._Refresh
        win.resize._Refresh = function(resSelf, raise)
            origRefresh(resSelf, raise)
            local drag = resSelf.dragState
            local wasResizing = (self._isResizing == true)
            self._isResizing = (drag ~= nil)
            local expanded = drag and drag.captureExpanded
            local se = resSelf.handles and resSelf.handles.se
            if se and not expanded and resSelf.root and not se.hidden then
                local cornerSize = 26
                local rx = resSelf.root.x or 0
                local ry = resSelf.root.y or 0
                local rw = resSelf.root.width or 0
                local rh = resSelf.root.height or 0
                se:SetPos(rx + rw - cornerSize + 4, ry + rh - cornerSize + 4)
                se:SetSize(cornerSize, cornerSize)
                se:MoveToFront()
            end
            if wasResizing and not self._isResizing then
                self._lastGeomW = nil
                self:onWindowGeometryChanged()
            end
        end
        win.resize:Refresh()
    end

    self:updateToolbarLayout(true)

    if win._onScrollWheel then
        local origOnWheel = win._onScrollWheel
        win._onScrollWheel = function(component, delta)
            self:hideRowTooltip()
            return origOnWheel(component, delta)
        end
    end



    local anchor = ui.Layer.new(win.root)
    anchor:SetSize(0, 0)
    win:_RegisterOverlay(anchor, function() return false end, function()
        self:onWindowGeometryChanged()
    end)
    win.root:Subscribe(ui.Hook.ONRESIZE, RESIZE_EVENT_ID, function()
        self:onWindowGeometryChanged()
    end)
    parent:Subscribe(ui.Hook.ONRESIZE, RESIZE_EVENT_ID, function()
        self:onWindowGeometryChanged()
    end)

    if win._scroll and win._scroll.SetScrollPosition then
        local origSetScroll = win._scroll.SetScrollPosition
        win._scroll.SetScrollPosition = function(scrollSelf, position)
            origSetScroll(scrollSelf, position)
            self:onScrollPositionChanged()
        end
    end

    if not self.isVisible then
        win:Close()
    end
end

function Window:buildFallbackWindow(parent, x, y, w, h)
    local root = ui.GroupBox.new(parent)
    root.stylesheetID = id.StyleSheet.DEFAULT
    root:SetHeaderLayout(0, 0, 0, 0, 0)
    root:SetPos(x, y)
    root:SetSize(w, h)
    self.root = root
    self.contentParent = root

    self:buildContentComponents(root, root)
    self:buildDropdownMenu(root)
    self.tooltip = Tooltip.new(parent, function(comp, delta)
        return self:handleScrollWheel(comp, delta)
    end)
    self:updateToolbarLayout(true)
end

function Window:getActiveSearchQuery()
    if self.activeTab == "collections" then
        return self.colSearchQuery or ""
    elseif self.activeTab == "artefacts" then
        return self.artSearchQuery or ""
    else
        return self.matSearchQuery or ""
    end
end

function Window:setActiveSearchQuery(query)
    query = query or ""
    if self.activeTab == "collections" then
        self.colSearchQuery = query
    elseif self.activeTab == "artefacts" then
        self.artSearchQuery = query
    else
        self.matSearchQuery = query
    end
end

function Window:getSearchPlaceholder()
    if self.activeTab == "collections" then
        return "Search collections, collectors, artefacts..."
    elseif self.activeTab == "artefacts" then
        return "Search artefacts, locations, levels..."
    else
        return "Search materials, caches, locations..."
    end
end

function Window:switchTab(tabName)
    if tabName ~= "collections" and tabName ~= "artefacts" and tabName ~= "materials" then
        return
    end

    self:closeDropdown()
    self:hideRowTooltip()
    local changed = (self.activeTab ~= tabName)
    self.activeTab = tabName
    DB.set("arch_active_tab", tabName)

    if self.searchField then
        if self.searchField.SetPlaceholder then
            self.searchField:SetPlaceholder(self:getSearchPlaceholder())
        end
        if self.searchField.SetText then
            self.searchField:SetText(self:getActiveSearchQuery(), false)
        end
        if self.searchField.SetVisible then
            self.searchField:SetVisible(true)
        end
    end
    if self.btnSearchClear then
        self.btnSearchClear.setHidden(self:getActiveSearchQuery() == "")
    end

    if self.btnTabCollections then self.btnTabCollections.setActive(self.activeTab == "collections") end
    if self.btnTabArtefacts   then self.btnTabArtefacts.setActive(self.activeTab == "artefacts") end
    if self.btnTabMaterials   then self.btnTabMaterials.setActive(self.activeTab == "materials") end

    if not changed then return end
    self._tableMouseInside = nil
    if self.win and self.win.SetScrollPosition then
        pcall(function() self.win:SetScrollPosition(0) end)
    end
    self:ensureActiveTabBuilt()
    self:refresh()
end

-- ============================================================================
-- Component Tree Construction
-- ============================================================================

function Window:buildContentComponents(container, tabsContainer)
    tabsContainer = tabsContainer or container
    local function forwardScrollWheel(comp)
        if not comp or not comp.Subscribe or not ui or not ui.Hook or not ui.Hook.ONSCROLLWHEEL then return end
        pcall(function()
            comp:Subscribe(ui.Hook.ONSCROLLWHEEL, function(component, delta)
                return self:handleScrollWheel(component, delta)
            end)
        end)
    end

    local function bindRowHover(comp, onOver)
        if not comp or not comp.Subscribe or not ui or not ui.Hook then return end
        pcall(function()
            if ui.Hook.ONMOUSEOVER then
                comp:Subscribe(ui.Hook.ONMOUSEOVER, function()
                    onOver()
                    return false
                end)
            end
            if ui.Hook.ONMOUSELEAVE then
                comp:Subscribe(ui.Hook.ONMOUSELEAVE, function()
                    self:hideRowTooltip()
                    return false
                end)
            end
        end)
        forwardScrollWheel(comp)
    end

    -- 1. Top View Tabs (PrettyUI RS3 TEXT_TAB 3-slice tabs + Divider)
    local onWheelPassthrough = function(comp, delta)
        return self:handleScrollWheel(comp, delta)
    end

    local resetColTabTip
    self.btnTabCollections = Widgets.createTabButton(
        tabsContainer,
        "Collections",
        nil,
        function()
            if resetColTabTip then resetColTabTip() end
            self:switchTab("collections")
        end,
        onWheelPassthrough
    )
    resetColTabTip = self:bindDelayedTooltip(
        self.btnTabCollections,
        "Collections",
        "View Archaeology collections, rewards, relic powers, turn-in readiness, and target collections for farming."
    )

    local resetArtTabTip
    self.btnTabArtefacts = Widgets.createTabButton(
        tabsContainer,
        "Artefacts",
        nil,
        function()
            if resetArtTabTip then resetArtTabTip() end
            self:switchTab("artefacts")
        end,
        onWheelPassthrough
    )
    resetArtTabTip = self:bindDelayedTooltip(
        self.btnTabArtefacts,
        "Artefacts",
        "View damaged artefacts in your Backpack & Bank, toggle which ones to track, and set quantities."
    )

    local resetMatTabTip
    self.btnTabMaterials = Widgets.createTabButton(
        tabsContainer,
        "Materials",
        nil,
        function()
            if resetMatTabTip then resetMatTabTip() end
            self:switchTab("materials")
        end,
        onWheelPassthrough
    )
    resetMatTabTip = self:bindDelayedTooltip(
        self.btnTabMaterials,
        "Materials",
        "View required materials, levels, locations, owned counts, and remaining deficits."
    )

    self.btnMaterialsTab = self.btnTabMaterials


    -- 2. Contextual Control Toolbar
    self.btnSource = self:createToolbarButton(
        tabsContainer,
        "Src: All",
        "Cycle which containers are counted (Backpack, Material Storage, Bank).",
        false,
        function()
            self.tracker:cycleSourceMode()
            self:refresh()
        end
    )

    self.btnColFilter = self:createDropdownButton(
        tabsContainer,
        "Show: All",
        "Choose which collections to display.",
        function()
            local activeMode = COL_FILTER_MODES[self.colFilterIndex] and COL_FILTER_MODES[self.colFilterIndex].id or "all"
            self:openDropdown(self.btnColFilter, COL_FILTER_MODES, activeMode, function(opt, idx)
                self.colFilterIndex = idx
                self:refresh()
            end)
        end
    )

    self.btnTargetMax = self:createDropdownButton(
        tabsContainer,
        "Targets",
        "Bulk-set target quantities for all currently tracked collections.",
        function()
            self:openDropdown(self.btnTargetMax, COL_TARGET_ACTIONS, nil, function(opt)
                if self.tracker then
                    if opt.id == "max" then
                        self.tracker:setAllTrackedToMax()
                    elseif opt.id == "min" then
                        self.tracker:setAllTrackedToMin()
                    elseif opt.id == "reset" then
                        self.tracker:resetAllTrackedToOne()
                    end
                    self:refresh()
                end
            end)
        end
    )

    self.btnClearTargets = self:createToolbarButton(
        tabsContainer,
        "Clear",
        "Untrack all collections and reset target quantities to 1.",
        false,
        function()
            self:hideRowTooltip()
            if self.tracker then
                self.tracker:clearTargetedCollections()
                self:refresh()
            end
        end
    )

    self.btnArtFilter = self:createDropdownButton(
        tabsContainer,
        "Show: All",
        "Choose which artefacts are shown in the list.",
        function()
            self:openDropdown(self.btnArtFilter, ART_FILTER_MODES, self.tracker.artefactFilter, function(opt)
                self.tracker:setArtefactFilter(opt.id)
                self:refresh()
            end)
        end
    )

    self.btnArtStatus = self:createDropdownButton(
        tabsContainer,
        "Status: All",
        "Filter artefacts by repair or submission status.",
        function()
            local activeMode = ART_STATUS_FILTERS[self.artStatusFilterIndex] and ART_STATUS_FILTERS[self.artStatusFilterIndex].id or "all"
            self:openDropdown(self.btnArtStatus, ART_STATUS_FILTERS, activeMode, function(opt, idx)
                self.artStatusFilterIndex = idx
                self:refresh()
            end)
        end
    )

    self.btnDupes = self:createDropdownButton(
        tabsContainer,
        "Dupes: All",
        "Choose how many duplicate damaged artefacts to include by default.",
        function()
            local activeMode = self.tracker:hasCustomCounts() and "__custom__" or self.tracker.includeMode
            self:openDropdown(self.btnDupes, DUPES_MODES, activeMode, function(opt)
                self.tracker:setIncludeMode(opt.id)
                self:refresh()
            end)
        end
    )

    self.btnFilter = self:createDropdownButton(
        tabsContainer,
        "Show: All",
        "Choose which materials to display.",
        function()
            local activeMode = self.tracker.matFilter or (self.tracker.shortOnly and "short" or "all")
            self:openDropdown(self.btnFilter, MAT_FILTER_MODES, activeMode, function(opt)
                self.tracker:setMaterialFilter(opt.id)
                self:refresh()
            end)
        end
    )

    self.btnSpots = self:createToolbarButton(
        tabsContainer,
        (self.overlay and self.overlay.enabled) and "Spots: On" or "Spots: Off",
        "Toggle in-game world highlighting and overhead deficit indicators for excavation spots.",
        true,
        function()
            if self.overlay then
                local on = self.overlay:toggleEnabled()
                self.btnSpots.setLabel(on and "Spots: On" or "Spots: Off")
                self.btnSpots.setActive(on)
            end
        end
    )
    if self.overlay then
        self.btnSpots.setActive(self.overlay.enabled)
    end

    -- 3. Sync Status Indicators (Word status badge for Collectors + Icon badges for Storage & Bank)
    self.badgeBoard = Widgets.createCollectorSyncPill(
        tabsContainer,
        bindRowHover,
        function() self:onHoverCollectorsStatus() end,
        onWheelPassthrough
    )

    self.badgeWorkbench = Widgets.createSyncBadge(tabsContainer, "Bench", Theme.WORKBENCH_ICON_OBJ_ID, bindRowHover, function()
        self:onHoverSyncBadge("workbench")
    end)

    self.badgeStorage = Widgets.createSyncBadge(tabsContainer, "Stor", Theme.STORAGE_ICON_OBJ_ID, bindRowHover, function()
        self:onHoverSyncBadge("storage")
    end)

    self.badgeBank = Widgets.createSyncBadge(tabsContainer, "Bank", Theme.BANK_ICON_OBJ_ID, bindRowHover, function()
        self:onHoverSyncBadge("bank")
    end)

    -- 4. Prominent Unsynced Notice Banner + KPI Stat Tiles + Page Context Strip
    self.syncNotice = Widgets.createSyncNoticeBanner(container, forwardScrollWheel)
    self.statTiles = {
        Widgets.createStatTile(container, forwardScrollWheel),
        Widgets.createStatTile(container, forwardScrollWheel),
        Widgets.createStatTile(container, forwardScrollWheel),
        Widgets.createStatTile(container, forwardScrollWheel),
    }
    self.pageDescStrip = Widgets.createPageDescStrip(container, forwardScrollWheel)

    -- 5. Search Bar & Clear Button
    self:buildSearchBar(container, forwardScrollWheel)

    -- 6. Empty Table Notice (replaces table rows when 0 items match)
    self.emptyTableNotice = Widgets.createEmptyTableNotice(container, forwardScrollWheel)

    -- 7. Lazily build only the active Tab Table Layer (18-slot virtual pool)
    self._tableContainer = container
    self._bindRowHover = bindRowHover
    self._forwardScrollWheel = forwardScrollWheel
    self:ensureActiveTabBuilt()
end

function Window:unloadTabLayer(tabName)
    if self._tableMouseInside == tabName then
        self._tableMouseInside = nil
    end
    if self._hoveredTableTab == tabName then
        self:hideRowTooltip()
    end
    if tabName == "collections" and self.collectionsTableLayer then
        if self.colTargetInput and self.colTargetInput.Destroy then
            pcall(function() self.colTargetInput:Destroy() end)
        end
        self.colTargetInput = nil
        self._editingColName = nil
        pcall(function() self.collectionsTableLayer:Destroy() end)
        self.collectionsTableLayer = nil
        self.collectionRows = {}
        self.colHTrack = nil
        self.colHTarget = nil
        self.colHLvl = nil
        self.colHColName = nil
        self.colHReward = nil
        self.colHReady = nil
        self._prevColSlotCount = 0
        self._lastColAvailW = nil
        self._lastColLayerCount = nil
        self._lastColFirstIdx = nil
    elseif tabName == "artefacts" and self.artefactTableLayer then
        self._hoveredLocateIcon = nil
        self._hoveredOnLocateBtn = false
        if self.artQtyInput and self.artQtyInput.Destroy then
            pcall(function() self.artQtyInput:Destroy() end)
        end
        self.artQtyInput = nil
        self._editingArtName = nil
        self._editingArtRawCount = nil
        pcall(function() self.artefactTableLayer:Destroy() end)
        self.artefactTableLayer = nil
        self.artefactRows = {}
        self.colArtName = nil
        self.colArtLvl = nil
        self.colArtLoc = nil
        self.colArtOwned = nil
        self.colArtQty = nil
        self.colArtStatus = nil
        self._prevArtSlotCount = 0
        self._lastArtAvailW = nil
        self._lastArtLayerCount = nil
        self._lastArtFirstIdx = nil
    elseif tabName == "materials" and self.tableLayer then
        self._hoveredLocateIcon = nil
        self._hoveredOnLocateBtn = false
        pcall(function() self.tableLayer:Destroy() end)
        self.tableLayer = nil
        self.materialRows = {}
        self.colHeaderMat = nil
        self.colHeaderLvl = nil
        self.colHeaderLoc = nil
        self.colHeaderProg = nil
        self.colHeaderShort = nil
        self._prevMatSlotCount = 0
        self._lastMatLayerCount = nil
        self._lastMatFirstIdx = nil
    end
end

function Window:ensureActiveTabBuilt()
    if not self._tableContainer then return false end
    local built = false
    if self.activeTab ~= "collections" then self:unloadTabLayer("collections") end
    if self.activeTab ~= "artefacts"   then self:unloadTabLayer("artefacts") end
    if self.activeTab ~= "materials"   then self:unloadTabLayer("materials") end

    if self.activeTab == "collections" and not self.collectionsTableLayer then
        self:buildCollectionsTable(self._tableContainer, self._bindRowHover, self._forwardScrollWheel)
        built = true
    elseif self.activeTab == "artefacts" and not self.artefactTableLayer then
        self:buildArtefactsTable(self._tableContainer, self._bindRowHover, self._forwardScrollWheel)
        built = true
    elseif self.activeTab == "materials" and not self.tableLayer then
        self:buildMaterialsTable(self._tableContainer, self._bindRowHover, self._forwardScrollWheel)
        built = true
    end
    if built then
        self._lastReflowAvailW = nil
    end
    return built
end

function Window:getViewportRowSlotCount()
    local viewH = (self.win and self.win._scroll and self.win._scroll.height and self.win._scroll.height > 100 and self.win._scroll.height)
        or (self.root and self.root.height and self.root.height > 100 and (self.root.height - 100))
        or 480
    return math.max(VIEWPORT_ROW_SLOTS, math.ceil(viewH / Theme.ROW_HEIGHT) + 3)
end

function Window:computeViewportWindow(totalCount)
    if not totalCount or totalCount <= 0 then
        return 1, 0
    end
    local maxSlots = self:getViewportRowSlotCount()
    self._lastViewportSlots = maxSlots
    local scrollY = (self.win and self.win._scroll and self.win._scroll.scrollY) or 0
    local headerY = self._lastTableHeaderY or 120
    local rawFirst = math.floor((scrollY - headerY - 24) / Theme.ROW_HEIGHT) + 1
    local maxFirst = math.max(1, totalCount - maxSlots + 1)
    local firstIdx = math.max(1, math.min(rawFirst, maxFirst))
    local slotCount = math.min(maxSlots, totalCount - firstIdx + 1)
    return firstIdx, slotCount
end

function Window:onScrollPositionChanged()
    if self._inVirtualPopulate or not self.mounted then return end
    if self.activeTab == "collections" and self.collectionsTableLayer and self.currentCollections then
        local firstIdx = self:computeViewportWindow(#self.currentCollections)
        if firstIdx ~= self._lastColFirstIdx then
            self:populateCollectionRows(self.currentCollections)
        end
    elseif self.activeTab == "artefacts" and self.artefactTableLayer and self.currentArtefacts then
        local firstIdx = self:computeViewportWindow(#self.currentArtefacts)
        if firstIdx ~= self._lastArtFirstIdx then
            self:populateArtefactRows(self.currentArtefacts)
        end
    elseif self.activeTab == "materials" and self.tableLayer and self.currentMaterials then
        local firstIdx = self:computeViewportWindow(#self.currentMaterials)
        if firstIdx ~= self._lastMatFirstIdx then
            self:populateMaterialRows(self.currentMaterials)
        end
    end
end

function Window:buildSearchBar(container, forwardScrollWheel)
    if not prettyui or not prettyui.TextField then return end

    local ok, field = pcall(function()
        return prettyui.TextField.new(container, {
            categoryID = "auto",
            x = 8,
            y = 0,
            width = 240,
            height = 24,
            placeholder = self:getSearchPlaceholder(),
            text = self:getActiveSearchQuery(),
            _onScrollWheel = function(comp, delta) return self:handleScrollWheel(comp, delta) end,
            onChange = function(_, _, newText)
                local curr = tostring(newText or "")
                local prev = self:getActiveSearchQuery()
                if curr ~= prev then
                    self:setActiveSearchQuery(curr)
                    self:refresh()
                end
            end,
        })
    end)
    if ok and field then
        self.searchField = field
    end

    self.btnSearchClear = Widgets.createSearchClearButton(container, function()
        self:setActiveSearchQuery("")
        if self.searchField and self.searchField.SetText then
            self.searchField:SetText("", false)
        end
        self:refresh()
    end)
    if self.btnSearchClear then
        self.btnSearchClear.setHidden(false)
    end
end

function Window:bindTableInteractions(tblLayer, tabName, onClickFn)
    if not tblLayer then return end
    tblLayer.clickthrough = false
    if tblLayer.Subscribe and ui and ui.Hook then
        if ui.Hook.ONSCROLLWHEEL then
            tblLayer:Subscribe(ui.Hook.ONSCROLLWHEEL, function(comp, delta)
                return self:handleScrollWheel(comp, delta)
            end)
        end
        if ui.Hook.ONMOUSEOVER then
            tblLayer:Subscribe(ui.Hook.ONMOUSEOVER, function(_, x, y)
                self._tableMouseInside = tabName
                if type(x) == "number" and type(y) == "number" and Mouse and Mouse.GetPosition then
                    local okR, raw = pcall(Mouse.GetPosition)
                    local tblX, tblY = self:getTableLayerGeometry(tblLayer)
                    if okR and raw and tblX and tblY and (tblX + x) >= 32 and (tblY + y) >= 32 then
                        local sx = raw.x / (tblX + x)
                        local sy = raw.y / (tblY + y)
                        if sx >= 0.5 and sx <= 4.0 and sy >= 0.5 and sy <= 4.0 and math.abs(sx - sy) <= sx * 0.15 then
                            self._calibratedMouseScale = (sx + sy) / 2
                        end
                    end
                end
                return false
            end)
        end
        if ui.Hook.ONMOUSELEAVE then
            tblLayer:Subscribe(ui.Hook.ONMOUSELEAVE, function()
                if self._tableMouseInside == tabName then
                    self._tableMouseInside = nil
                end
                if self._hoveredTableTab == tabName then
                    self._hoveredTableTab = nil
                    self._hoveredTableRow = nil
                    self:hideRowTooltip()
                end
                return false
            end)
        end
        if onClickFn and ui.Hook.ONCLICK then
            tblLayer:Subscribe(ui.Hook.ONCLICK, function(comp, x, y)
                onClickFn(comp, x, y)
                return false
            end)
        end
    end
end

function Window:buildCollectionsTable(container, _bindRowHover, forwardScrollWheel)
    local colLayer = ui.Layer.new(container)
    colLayer.clickthrough = false
    colLayer:SetPos(0, 120)
    colLayer:SetSize(0, 26, 1.0, 0)
    colLayer.hidden = false
    self.collectionsTableLayer = colLayer
    self:bindTableInteractions(colLayer, "collections", function(_, x, y)
        if type(x) ~= "number" or type(y) ~= "number" or y < 24 then return end
        local rowIdx = math.floor((y - 24) / Theme.ROW_HEIGHT) + 1
        if rowIdx < 1 or rowIdx > (self.visibleColRowCount or 0) then return end
        if x >= 8 and x <= 40 then
            self:commitCollectionTargetInput(false)
            self:onToggleCollectionTarget(rowIdx)
        elseif x >= 41 and x <= 59 then
            self:commitCollectionTargetInput(false)
            self:onStepCollectionTarget(rowIdx, -1)
        elseif x >= 60 and x <= 110 then
            self:openCollectionTargetInput(rowIdx)
        elseif x >= 111 and x <= 129 then
            self:commitCollectionTargetInput(false)
            self:onStepCollectionTarget(rowIdx, 1)
        else
            self:commitCollectionTargetInput(true)
        end
    end)

    local colHeaderBg = ui.Rectangle.new(colLayer)
    colHeaderBg.colour = Theme.COL_BG_HEADER
    colHeaderBg.fill = true
    colHeaderBg.clickthrough = false
    colHeaderBg:SetPos(8, 0)
    colHeaderBg:SetSize(-16, 22, 1.0, 0)
    forwardScrollWheel(colHeaderBg)

    self.colHTrack   = Widgets.createText(colLayer, Theme.COL_GOLD, 8,   2, 44,  20, "Track")
    self.colHTarget  = Widgets.createText(colLayer, Theme.COL_GOLD, 42,  2, 86,  20, "Target")
    if ui.AlignMode then
        pcall(function()
            self.colHTarget.alignHorizontal = ui.AlignMode.CENTRE
        end)
    end
    self.colHLvl     = Widgets.createText(colLayer, Theme.COL_GOLD, 132, 2, 26,  20, "Lvl")
    if ui.AlignMode then
        pcall(function()
            self.colHLvl.alignHorizontal = ui.AlignMode.CENTRE
        end)
    end
    self.colHColName = Widgets.createText(colLayer, Theme.COL_GOLD, 162, 2, 60,  20, "Collection", 0, 0, 0, 0)
    self.colHReward  = Widgets.createText(colLayer, Theme.COL_GOLD, -156, 2, 88,   20, "Reward",     1.0, 0, 0, 0)
    self.colHReady   = Widgets.createText(colLayer, Theme.COL_GOLD, -62,  2, 54,   20, "Ready",      1.0, 0, 0, 0)

    self._prevColSlotCount = 0
end

function Window:ensureCollectionRow(i)
    if self.collectionRows[i] then
        return self.collectionRows[i]
    end
    if not self.collectionsTableLayer then
        return nil
    end
    local startY = 24
    local rowY = startY + (i - 1) * Theme.ROW_HEIGHT
    local row = Widgets.buildCollectionRow(self.collectionsTableLayer, i, rowY)
    self.collectionRows[i] = row
    self._lastColAvailW = nil
    return row
end

function Window:getLocateNeededQty(spec, res)
    if not spec or not self.tracker then return 0 end
    if spec.kind == "artefact" then
        if self.tracker.getArtefactNeededCount then
            return self.tracker:getArtefactNeededCount(spec.damagedName, spec.itemName) or 0
        end
        return 0
    end
    local mats = (res and res.materials) or (self.tracker.lastResult and self.tracker.lastResult.materials) or {}
    local targetLower = string.lower(spec.key or "")
    for _, row in ipairs(mats) do
        if row.name and string.lower(row.name) == targetLower then
            return row.short or 0
        end
    end
    return 0
end

function Window:saveLocateTargetToDB()
    local spec = self._activeLocateSpec
    if spec and spec.kind and spec.key then
        local autoFlag = spec.autoClearOnComplete and 1 or 0
        DB.set("arch_locate_target", string.format("%s|%s|%d", tostring(spec.kind), tostring(spec.key), autoFlag))
    else
        DB.set("arch_locate_target", "")
    end
end

function Window:syncLocateTargetFromDB()
    local curAcct = DB.getActiveAccount and DB.getActiveAccount() or nil
    if not curAcct or curAcct == self._loadedLocateAcct then
        return
    end
    self._loadedLocateAcct = curAcct
    local raw = DB.get("arch_locate_target", "")
    local spec = nil
    if type(raw) == "string" and raw ~= "" then
        local kind, key, autoFlag = string.match(raw, "^([^|]+)|([^|]+)|([01])$")
        if not kind then
            kind, key = string.match(raw, "^([^|]+)|(.+)$")
            autoFlag = "0"
        end
        if kind == "artefact" and key and key ~= "" then
            local art = Artefacts.findRestoredByName(key) or Artefacts.findByName(key)
            if art and canLocateArtefact(art) then
                spec = Locations.getArtefactFocusSpec({ artefact = art })
            end
        elseif kind == "material" and key and key ~= "" then
            local mat = Materials.get(key)
            if mat and mat.isArchMaterial ~= false then
                spec = Locations.getMaterialFocusSpec({ material = mat, name = mat.name }, self.prioritiseCaches)
            end
        end
        if spec and spec.key then
            spec.autoClearOnComplete = (autoFlag == "1")
        else
            spec = nil
        end
    end

    if spec then
        self._activeLocateKey  = spec.key
        self._activeLocateSpec = spec
        if self.overlay and self.overlay.setFocusTarget then
            self.overlay:setFocusTarget(spec)
        end
    else
        self._activeLocateKey  = nil
        self._activeLocateSpec = nil
        if self.overlay and self.overlay.setFocusTarget then
            self.overlay:setFocusTarget(nil)
        end
    end
end

function Window:updateLocateWindow()
    if not self.locateWindow then return end
    local spec = self._activeLocateSpec
    if not spec or self.locateWindowEnabled == false then
        self.locateWindow:closeProgrammatic()
        return
    end
    local step, chebDist, closeRadius = nil, nil, 5
    if self.overlay and self.overlay.getGuidanceSnapshot then
        step, chebDist, closeRadius = self.overlay:getGuidanceSnapshot()
    end
    self.locateWindow:updateState(spec, step, chebDist, closeRadius)
end

function Window:setLocateWindowEnabled(enabled)
    local nextVal = (enabled == true)
    self.locateWindowEnabled = nextVal
    DB.setBool("arch_locate_window_enabled", nextVal)
    self:updateLocateWindow()
    return nextVal
end

function Window:toggleLocateWindowEnabled()
    return self:setLocateWindowEnabled(self.locateWindowEnabled == false)
end

function Window:clearLocateTarget()
    if not self._activeLocateKey and not self._activeLocateSpec then
        return false
    end
    self._activeLocateKey  = nil
    self._activeLocateSpec = nil
    self:saveLocateTargetToDB()
    if self.overlay and self.overlay.setFocusTarget then
        self.overlay:setFocusTarget(nil)
    end
    if self.locateWindow then
        self.locateWindow:closeProgrammatic()
    end
    return true
end

function Window:toggleLocateTarget(kind, item)
    if not item then return end
    local spec
    if kind == "artefact" then
        if not canLocateArtefact(item.artefact) then
            return
        end
        spec = Locations.getArtefactFocusSpec(item)
    else
        local mat = item.material
        if mat and mat.isArchMaterial == false then
            return
        end
        spec = Locations.getMaterialFocusSpec(item, self.prioritiseCaches)
    end
    if not spec or not spec.key then return end

    if self._activeLocateKey == spec.key then
        self:clearLocateTarget()
    else
        local curNeeded = self:getLocateNeededQty(spec, self.tracker and self.tracker.lastResult)
        spec.autoClearOnComplete = (curNeeded > 0)
        self._activeLocateKey  = spec.key
        self._activeLocateSpec = spec
        self:saveLocateTargetToDB()
        if self.overlay and self.overlay.setFocusTarget then
            self.overlay:setFocusTarget(spec)
        end
    end
    self:refresh()
end

function Window:getHotkeyId(which)
    local cfg = HOTKEY_CONFIG[which]
    if not cfg then return "off" end
    local saved = DB.get(cfg.dbKey, cfg.defaultSpec)
    if LEGACY_HOTKEY_MAP[saved] then
        saved = LEGACY_HOTKEY_MAP[saved]
        DB.set(cfg.dbKey, saved)
    end
    if saved == "off" or parseHotkeySpec(saved) then
        return saved
    end
    return cfg.defaultSpec
end

function Window:setHotkeyId(which, specStr)
    local cfg = HOTKEY_CONFIG[which]
    if not cfg then return "off" end
    local val = (specStr == "off") and "off" or (parseHotkeySpec(specStr) and specStr or cfg.defaultSpec)
    DB.set(cfg.dbKey, val)
    return val
end

function Window:handleKeyDown(ev)
    if not ev or ev.isRepeat then return false end
    if Keyboard then
        if Keyboard.IsAvailable and not Keyboard.IsAvailable() then return false end
        if Keyboard.IsBlocked and Keyboard.IsBlocked() then return false end
    end
    if not GameKey or ev.gameKey == nil then return false end

    local ctrl  = Keyboard and Keyboard.IsControlDown and (Keyboard.IsControlDown() == true) or false
    local alt   = Keyboard and Keyboard.IsAltDown and (Keyboard.IsAltDown() == true) or false
    local shift = Keyboard and Keyboard.IsShiftDown and (Keyboard.IsShiftDown() == true) or false

    if self._capturingHotkey then
        local which = self._capturingHotkey
        local cfg = HOTKEY_CONFIG[which]
        local keyName = resolveGameKeyName(ev.gameKey)
        if not keyName then return true end
        local upper = string.upper(keyName)
        if MODIFIER_GAMEKEYS[upper] then
            return true
        end
        if upper == "ESCAPE" or upper == "ESC" then
            self._capturingHotkey = nil
            self:refreshHub()
            if self.overlay and self.overlay.showToast then
                self.overlay:showToast("Hotkey capture cancelled", "info")
            end
            return true
        end
        if upper == "BACKSPACE" or upper == "DELETE" or upper == "DEL" then
            self:setHotkeyId(which, "off")
            self._capturingHotkey = nil
            self:refreshHub()
            if self.overlay and self.overlay.showToast then
                self.overlay:showToast(string.format("%s Hotkey: Disabled", cfg and cfg.label or "Hotkey"), "off")
            end
            return true
        end
        local isFuncKey = (string.match(upper, "^F%d+$") ~= nil)
        if (not ctrl) and (not alt) and (not shift) and (not isFuncKey) then
            if self.overlay and self.overlay.showToast then
                self.overlay:showToast("Hold Ctrl, Alt, or Shift + Key (Backspace = disable)", "info")
            end
            return true
        end
        local parts = {}
        if ctrl then table.insert(parts, "ctrl") end
        if alt then table.insert(parts, "alt") end
        if shift then table.insert(parts, "shift") end
        table.insert(parts, keyName)
        local newSpec = table.concat(parts, "+")
        self:setHotkeyId(which, newSpec)
        self._capturingHotkey = nil
        self:refreshHub()
        if self.overlay and self.overlay.showToast then
            self.overlay:showToast(string.format("%s Hotkey: %s", cfg and cfg.label or "Hotkey", formatHotkeySpec(newSpec)), "on")
        end
        return true
    end

    local function matchesHotkey(which)
        local spec = parseHotkeySpec(self:getHotkeyId(which))
        if not spec then return false end
        if spec.ctrl ~= ctrl or spec.alt ~= alt or spec.shift ~= shift then
            return false
        end
        local ok, gk = pcall(function() return GameKey[spec.key] end)
        return ok and gk ~= nil and ev.gameKey == gk
    end

    if matchesHotkey("window") then
        if self:tryMount() then
            self:setWindowVisible(not self.isVisible)
            self:refreshHub()
            if self.overlay and self.overlay.showToast then
                self.overlay:showToast(
                    self.isVisible and "Archaeology Assistant: Window Shown" or "Archaeology Assistant: Window Hidden",
                    self.isVisible and "on" or "off"
                )
            end
        end
        return true
    elseif matchesHotkey("overheads") then
        if self.overlay and self.overlay.toggleEnabled then
            local on = self.overlay:toggleEnabled()
            self:refreshHub()
            if self.overlay.showToast then
                self.overlay:showToast(
                    on and "Archaeology Assistant: Overheads ON" or "Archaeology Assistant: Overheads OFF",
                    on and "on" or "off"
                )
            end
        end
        return true
    elseif matchesHotkey("guidance") then
        if self.overlay and self.overlay.toggleGuidance then
            local on = self.overlay:toggleGuidance()
            self:refreshHub()
            if self.overlay.showToast then
                self.overlay:showToast(
                    on and "Archaeology Assistant: World Guidance ON" or "Archaeology Assistant: World Guidance OFF",
                    on and "on" or "off"
                )
            end
        end
        return true
    elseif matchesHotkey("locateWindow") then
        local on = self:toggleLocateWindowEnabled()
        self:refreshHub()
        if self.overlay and self.overlay.showToast then
            self.overlay:showToast(
                on and "Archaeology Assistant: Locate Window ON" or "Archaeology Assistant: Locate Window OFF",
                on and "on" or "off"
            )
        end
        return true
    end
    return false
end

function Window:setPrioritiseCaches(cachesOnly)
    local nextVal = (cachesOnly ~= false)
    self.prioritiseCaches = nextVal
    DB.setBool("arch_prioritise_caches", nextVal)
    local cur = self._activeLocateSpec
    if cur and cur.kind == "material" and cur.key then
        local mat = Materials.get(cur.key)
        if mat and mat.isArchMaterial ~= false then
            local newSpec = Locations.getMaterialFocusSpec({ material = mat, name = mat.name }, self.prioritiseCaches)
            if newSpec and newSpec.key then
                newSpec.autoClearOnComplete = cur.autoClearOnComplete
                self._activeLocateSpec = newSpec
                if self.overlay and self.overlay.setFocusTarget then
                    self.overlay:setFocusTarget(newSpec)
                end
                self:updateLocateWindow()
            end
        end
    end
end

function Window:togglePrioritiseCaches()
    self:setPrioritiseCaches(not self.prioritiseCaches)
end

function Window:checkAutoClearLocate(res)
    local spec = self._activeLocateSpec
    if not spec then return end
    local needed = self:getLocateNeededQty(spec, res)
    if needed > 0 then
        if not spec.autoClearOnComplete then
            spec.autoClearOnComplete = true
            self:saveLocateTargetToDB()
        end
    elseif spec.autoClearOnComplete then
        self:clearLocateTarget()
    end
end

function Window:buildArtefactsTable(container, _bindRowHover, forwardScrollWheel)
    local artLayer = ui.Layer.new(container)
    artLayer.clickthrough = false
    artLayer:SetPos(0, 120)
    artLayer:SetSize(0, 26, 1.0, 0)
    self.artefactTableLayer = artLayer
    self:bindTableInteractions(artLayer, "artefacts", function(comp, x, y)
        if type(x) ~= "number" or type(y) ~= "number" or y < 24 then return end
        local rowIdx = math.floor((y - 24) / Theme.ROW_HEIGHT) + 1
        if rowIdx < 1 or rowIdx > (self.visibleArtRowCount or 0) then return end
        local w = (comp and comp.width and comp.width > 0) and comp.width or ((self:getAvailableContentWidth() or 480) + 16)
        local locX = self._artLocX or 202
        if self._artLocVisible ~= false and x >= (locX - 1) and x <= (locX + 23) then
            self:commitArtefactQtyInput(true)
            local item = self.currentArtefacts and self.currentArtefacts[rowIdx]
            if item then self:toggleLocateTarget("artefact", item) end
            return
        end
        local qtyOffset = self._artQtyOffset or 264
        local delta = nil
        if x >= (w - qtyOffset - 2) and x <= (w - qtyOffset + 18) then
            self:commitArtefactQtyInput(false)
            delta = -1
        elseif x >= (w - qtyOffset + 19) and x <= (w - qtyOffset + 69) then
            self:openArtefactQtyInput(rowIdx)
            return
        elseif x >= (w - qtyOffset + 70) and x <= (w - qtyOffset + 88) then
            self:commitArtefactQtyInput(false)
            delta = 1
        else
            self:commitArtefactQtyInput(true)
        end
        if delta then
            local item = self.currentArtefacts and self.currentArtefacts[rowIdx]
            if item and item.artefact and self.tracker then
                self.tracker:adjustArtefactCount(item.artefact.damagedName, delta, item.rawCount)
                self:refresh()
                self:onHoverArtefactRow(rowIdx)
            end
        end
    end)

    local artHeaderBg = ui.Rectangle.new(artLayer)
    artHeaderBg.colour = Theme.COL_BG_HEADER
    artHeaderBg.fill = true
    artHeaderBg.clickthrough = false
    artHeaderBg:SetPos(8, 0)
    artHeaderBg:SetSize(-16, 22, 1.0, 0)
    forwardScrollWheel(artHeaderBg)

    self.colArtName   = Widgets.createText(artLayer, Theme.COL_GOLD, 36,  2, 132, 20, "Artefact")
    self.colArtLvl    = Widgets.createText(artLayer, Theme.COL_GOLD, 170, 2, 30,  20, "Lvl")
    self.colArtLoc    = Widgets.createText(artLayer, Theme.COL_GOLD, 202, 2, 100, 20, "Location", 0, 0, 0, 0)
    self.colArtOwned  = Widgets.createText(artLayer, Theme.COL_GOLD, -330, 2, 82,   20, "Dmg / Rst", 1.0, 0, 0, 0)
    self.colArtQty    = Widgets.createText(artLayer, Theme.COL_GOLD, -242, 2, 64,   20, "Include",  1.0, 0, 0, 0)
    if ui.AlignMode then
        pcall(function()
            self.colArtQty.alignHorizontal = ui.AlignMode.CENTRE
        end)
    end
    self.colArtStatus = Widgets.createText(artLayer, Theme.COL_GOLD, -143, 2, 135,  20, "Status",   1.0, 0, 0, 0)

    self._prevArtSlotCount = 0
end

function Window:ensureArtefactRow(i)
    if self.artefactRows[i] then
        return self.artefactRows[i]
    end
    if not self.artefactTableLayer then
        return nil
    end
    local startY = 24
    local rowY = startY + (i - 1) * Theme.ROW_HEIGHT
    local row = Widgets.buildArtefactRow(self.artefactTableLayer, i, rowY)
    self.artefactRows[i] = row
    self._lastArtAvailW = nil
    return row
end

function Window:buildMaterialsTable(container, _bindRowHover, forwardScrollWheel)
    local tableLayer = ui.Layer.new(container)
    tableLayer.clickthrough = false
    tableLayer:SetPos(0, 172)
    tableLayer:SetSize(0, 26, 1.0, 0)
    tableLayer.hidden = true
    self.tableLayer = tableLayer
    self:bindTableInteractions(tableLayer, "materials", function(_comp, x, y)
        if type(x) ~= "number" or type(y) ~= "number" or y < 24 then return end
        local rowIdx = math.floor((y - 24) / Theme.ROW_HEIGHT) + 1
        if rowIdx < 1 or rowIdx > (self.visibleRowCount or 0) then return end
        if x >= 208 and x <= 232 then
            local item = self.currentMaterials and self.currentMaterials[rowIdx]
            if item then self:toggleLocateTarget("material", item) end
        end
    end)

    local tableHeaderBg = ui.Rectangle.new(tableLayer)
    tableHeaderBg.colour = Theme.COL_BG_HEADER
    tableHeaderBg.fill = true
    tableHeaderBg.clickthrough = false
    tableHeaderBg:SetPos(8, 0)
    tableHeaderBg:SetSize(-16, 22, 1.0, 0)
    self.tableHeaderBg = tableHeaderBg
    forwardScrollWheel(tableHeaderBg)

    self.colHeaderMat   = Widgets.createText(tableLayer, Theme.COL_GOLD, 38,   2, 131,  20, "Material")
    self.colHeaderLvl   = Widgets.createText(tableLayer, Theme.COL_GOLD, 173,  2, 32,   20, "Lvl")
    self.colHeaderLoc   = Widgets.createText(tableLayer, Theme.COL_GOLD, 209,  2, -390, 20, "Location",    0, 0, 1.0, 0)
    self.colHeaderProg  = Widgets.createText(tableLayer, Theme.COL_GOLD, -175, 2, 100,  20, "Owned / Req", 1.0, 0, 0, 0)
    self.colHeaderShort = Widgets.createText(tableLayer, Theme.COL_GOLD, -71,  2, 63,   20, "Short",       1.0, 0, 0, 0)

    self._prevMatSlotCount = 0
end

function Window:ensureMaterialRow(i)
    if self.materialRows[i] then
        return self.materialRows[i]
    end
    if not self.tableLayer then
        return nil
    end
    local startY = 24
    local rowY = startY + (i - 1) * Theme.ROW_HEIGHT
    local row = Widgets.buildMaterialRow(self.tableLayer, i, rowY)
    self.materialRows[i] = row
    return row
end

-- ============================================================================
-- Hover & Tooltip Handlers
-- ============================================================================

function Window:showRowTooltip(titleText, subText, detailText, titleCol, objId, ignoreVisibility)
    if self.tooltip then
        local mx, my = self:getScaledMousePosForWindow()
        self.tooltip:show(self.root, self.isVisible or (ignoreVisibility == true), titleText, subText, detailText, titleCol, objId, mx, my)
    end
end

function Window:hideRowTooltip()
    self:clearHoveredLocateBtn()
    self._hoveredTableTab = nil
    self._hoveredTableRow = nil
    if self.tooltip then
        self.tooltip:hide()
    end
end

local MAX_DROPDOWN_ITEMS = 8
local DROPDOWN_ROW_H = 24
local DROPDOWN_BG_NORMAL = Theme.makeColour(0.11, 0.10, 0.09, 0.98)
local DROPDOWN_BG_ACTIVE = Theme.makeColour(0.19, 0.16, 0.11, 0.98)
local DROPDOWN_BG_HOVER  = Theme.makeColour(0.30, 0.25, 0.16, 0.98)
local DROPDOWN_BORDER    = Theme.makeColour(0.55, 0.45, 0.28, 0.95)

function Window:buildDropdownMenu(parentRoot)
    if not parentRoot then return end
    local ddRoot = ui.Layer.new(parentRoot)
    ddRoot.clickthrough = false
    ddRoot:SetPos(0, 0)
    ddRoot:SetSize(0, 0, 1.0, 1.0)
    ddRoot.hidden = true

    local backdrop = ui.Rectangle.new(ddRoot)
    backdrop.colour = Theme.makeColour(0, 0, 0, 0.01)
    backdrop.fill = true
    backdrop.clickthrough = false
    backdrop:SetPos(0, 0)
    backdrop:SetSize(0, 0, 1.0, 1.0)
    if ui.Hook and ui.Hook.ONCLICK then
        backdrop:Subscribe(ui.Hook.ONCLICK, function()
            self:closeDropdown()
            return false
        end)
    end
    if ui.Hook and ui.Hook.ONSCROLLWHEEL then
        backdrop:Subscribe(ui.Hook.ONSCROLLWHEEL, function()
            self:closeDropdown()
            return false
        end)
    end

    local panel = ui.Layer.new(ddRoot)
    panel.clickthrough = false
    panel:SetPos(0, 0)
    panel:SetSize(140, 60)

    local panelBg = ui.Rectangle.new(panel)
    panelBg.colour = DROPDOWN_BG_NORMAL
    panelBg.fill = true
    panelBg.clickthrough = true
    panelBg:SetPos(0, 0)
    panelBg:SetSize(0, 0, 1.0, 1.0)

    local border = ui.Rectangle.new(panel)
    border.colour = DROPDOWN_BORDER
    border.fill = false
    border.clickthrough = true
    border:SetPos(0, 0)
    border:SetSize(0, 0, 1.0, 1.0)

    local rows = {}
    for i = 1, MAX_DROPDOWN_ITEMS do
        local rowLayer = ui.Layer.new(panel)
        rowLayer.clickthrough = false
        rowLayer:SetPos(2, 2 + (i - 1) * DROPDOWN_ROW_H)
        rowLayer:SetSize(-4, DROPDOWN_ROW_H, 1.0, 0)
        rowLayer.hidden = true

        local bg = ui.Rectangle.new(rowLayer)
        bg.colour = DROPDOWN_BG_NORMAL
        bg.fill = true
        bg.clickthrough = true
        bg:SetPos(0, 0)
        bg:SetSize(0, 0, 1.0, 1.0)

        local marker = ui.Rectangle.new(rowLayer)
        marker.colour = Theme.COL_GOLD
        marker.fill = true
        marker.clickthrough = true
        marker:SetPos(2, 4)
        marker:SetSize(3, DROPDOWN_ROW_H - 8)

        local txt = ui.Text.new(rowLayer)
        txt.font = id.Font.MUSEO_SANS_15PT_REGULAR
        txt.colour = Theme.COL_WHITE
        txt.content = ""
        txt.clickthrough = true
        txt:SetPos(10, 4)
        txt:SetSize(-14, DROPDOWN_ROW_H - 6, 1.0, 0)

        local rowData = {
            layer = rowLayer,
            bg = bg,
            marker = marker,
            text = txt,
            opt = nil,
            idx = i,
            isSelected = false,
        }

        if ui.Hook and ui.Hook.ONMOUSEOVER then
            rowLayer:Subscribe(ui.Hook.ONMOUSEOVER, function()
                rowData.bg.colour = DROPDOWN_BG_HOVER
                local opt = rowData.opt
                if opt then
                    local sub = rowData.isSelected and "Currently selected" or "Click to select"
                    self:showRowTooltip(opt.label or "", sub, opt.tooltip or "", Theme.COL_GOLD)
                end
                return true
            end)
        end
        if ui.Hook and ui.Hook.ONMOUSELEAVE then
            rowLayer:Subscribe(ui.Hook.ONMOUSELEAVE, function()
                rowData.bg.colour = rowData.isSelected and DROPDOWN_BG_ACTIVE or DROPDOWN_BG_NORMAL
                self:hideRowTooltip()
                return true
            end)
        end
        if ui.Hook and ui.Hook.ONCLICK then
            rowLayer:Subscribe(ui.Hook.ONCLICK, function()
                local dd = self.dropdownOverlay
                local opt = rowData.opt
                local onSelect = dd and dd.onSelect
                self:closeDropdown()
                if opt and onSelect then
                    onSelect(opt, rowData.idx)
                end
                return true
            end)
        end

        rows[i] = rowData
    end

    self.dropdownOverlay = {
        root = ddRoot,
        panel = panel,
        border = border,
        rows = rows,
        onSelect = nil,
    }
    self._openDropdownBtn = nil
end

function Window:closeDropdown()
    if self.dropdownOverlay and self.dropdownOverlay.root and not self.dropdownOverlay.root.hidden then
        self.dropdownOverlay.root.hidden = true
        self.dropdownOverlay.onSelect = nil
    end
    self._openDropdownBtn = nil
    self:hideRowTooltip()
end

function Window:openDropdown(anchorBtn, options, activeId, onSelect)
    local dd = self.dropdownOverlay
    if not dd or not dd.root or not anchorBtn or not anchorBtn.root or not options or #options == 0 then
        return
    end
    if self._openDropdownBtn == anchorBtn and not dd.root.hidden then
        self:closeDropdown()
        return
    end

    self._pendingHeaderTip = nil
    self:hideRowTooltip()
    self._openDropdownBtn = anchorBtn
    dd.onSelect = onSelect

    local maxLabelW = 0
    for i = 1, math.min(#options, MAX_DROPDOWN_ITEMS) do
        local opt = options[i]
        local w = Theme.getStringPxWidth(opt.menuLabel or opt.label or "")
        if w > maxLabelW then maxLabelW = w end
    end

    local anchorW = anchorBtn.root.width or 100
    local winW = (self.root and self.root.width) or 360
    local menuW = math.max(anchorW, math.min(winW - 12, math.ceil(maxLabelW + 26)))
    local count = math.min(#options, MAX_DROPDOWN_ITEMS)
    local menuH = (count * DROPDOWN_ROW_H) + 4

    local baseX = self.stickyHeaderBaseX or 0
    local baseY = self.stickyHeaderBaseY or 0
    local btnX = anchorBtn.root.x or 8
    local btnY = anchorBtn.root.y or 36
    local btnH = anchorBtn.root.height or 26

    local menuX = baseX + btnX
    if menuX + menuW > winW - 6 then
        menuX = math.max(6, winW - menuW - 6)
    end
    local menuY = baseY + btnY + btnH + 2

    dd.panel:SetPos(menuX, menuY)
    dd.panel:SetSize(menuW, menuH)

    for i = 1, MAX_DROPDOWN_ITEMS do
        local row = dd.rows[i]
        local opt = options[i]
        if opt then
            local isSel = (opt.id == activeId)
            row.opt = opt
            row.idx = i
            row.isSelected = isSel
            row.bg.colour = isSel and DROPDOWN_BG_ACTIVE or DROPDOWN_BG_NORMAL
            row.marker.hidden = not isSel
            row.text.colour = isSel and Theme.COL_GOLD or Theme.COL_WHITE
            row.text.content = opt.menuLabel or opt.label or ""
            row.layer.hidden = false
        else
            row.opt = nil
            row.isSelected = false
            row.layer.hidden = true
        end
    end

    dd.root.hidden = false
    if dd.root.MoveToFront then
        dd.root:MoveToFront()
    end
end

function Window:onHoverSyncBadge(badgeKind)
    if self._isResizing then return end
    self:showRowTooltip(Tooltip.buildSyncBadgeTooltip(self.tracker, badgeKind))
end

function Window:onHoverCollectorsStatus()
    if self._isResizing or not self.tracker then return end
    self:showRowTooltip(Tooltip.buildCollectorsStatusTooltip(self.tracker))
end

function Window:onToggleCollectionTarget(rowIdx)
    local item = self.currentCollections and self.currentCollections[rowIdx]
    if item and item.data and item.data.name then
        self.tracker:toggleCollectionTargeted(item.data.name)
        self:refresh()
    end
end

function Window:commitCollectionTargetInput(applyValue)
    local colName = self._editingColName
    local field = self.colTargetInput
    self._editingColName = nil
    if field and field.root then
        field.root.hidden = true
    end
    if applyValue and colName and field and field.GetText and self.tracker then
        local val = tonumber(Utils.trim(field:GetText() or ""))
        if val and val >= 1 then
            self.tracker:setCollectionTargetCount(colName, math.floor(val))
            self:refresh()
        end
    end
end

function Window:openCollectionTargetInput(rowIdx)
    local item = self.currentCollections and self.currentCollections[rowIdx]
    if not item or not item.data or not item.data.name or not self.collectionsTableLayer then return end
    if not prettyui or not prettyui.TextField then return end

    local colName = item.data.name
    local current = self.tracker and (self.tracker:isCollectionTargeted(colName)
        and self.tracker:getCollectionTargetCount(colName)
        or self.tracker:getCollectionRememberedCount(colName)) or 1
    local rowY = 24 + (rowIdx - 1) * Theme.ROW_HEIGHT

    if not self.colTargetInput then
        local ok, field = pcall(function()
            return prettyui.TextField.new(self.collectionsTableLayer, {
                categoryID = "auto",
                x = 63,
                y = rowY - 1,
                width = 48,
                height = Theme.ROW_HEIGHT,
                text = tostring(current),
                filterMode = ui and ui.InputFieldFilterMode and ui.InputFieldFilterMode.NUMBERS or nil,
                onSubmit = function()
                    self:commitCollectionTargetInput(true)
                end,
            })
        end)
        if not ok or not field then return end
        self.colTargetInput = field
        if field.root and ui and ui.AlignMode then
            pcall(function()
                field.root.alignHorizontal = ui.AlignMode.CENTRE
                field.root.alignVertical = ui.AlignMode.CENTRE
            end)
        end
    end

    self._editingColName = colName
    local f = self.colTargetInput
    if f.SetText then f:SetText(tostring(current), false) end
    if f.root then
        f.root:SetPos(63, rowY - 1, 0, 0)
        f.root:SetSize(48, Theme.ROW_HEIGHT, 0, 0)
        f.root.hidden = false
        f.root:MoveToFront()
        if f.root.SetFocus then
            pcall(function() f.root:SetFocus() end)
        elseif f.root.Focus then
            pcall(function() f.root:Focus() end)
        end
    end
end

function Window:onStepCollectionTarget(rowIdx, delta)
    local item = self.currentCollections and self.currentCollections[rowIdx]
    if item and item.data and item.data.name and self.tracker then
        self.tracker:adjustCollectionTargetCount(item.data.name, delta)
        self:refresh()
        self:onHoverCollectionRow(rowIdx)
    end
end

function Window:onSetCollectionTargetMax(rowIdx)
    local item = self.currentCollections and self.currentCollections[rowIdx]
    if item and item.data and item.data.name and self.tracker then
        self.tracker:setCollectionTargetToMax(item.data.name)
        self:refresh()
        self:onHoverCollectionRow(rowIdx)
    end
end

function Window:onResetCollectionTarget(rowIdx)
    local item = self.currentCollections and self.currentCollections[rowIdx]
    if item and item.data and item.data.name and self.tracker then
        self.tracker:resetCollectionTarget(item.data.name)
        self:refresh()
        self:onHoverCollectionRow(rowIdx)
    end
end

function Window:commitArtefactQtyInput(applyValue)
    local damagedName = self._editingArtName
    local rawCount = self._editingArtRawCount
    local field = self.artQtyInput
    self._editingArtName = nil
    self._editingArtRawCount = nil
    if field and field.root then
        field.root.hidden = true
    end
    if applyValue and damagedName and field and field.GetText and self.tracker then
        local val = tonumber(Utils.trim(field:GetText() or ""))
        if val and val >= 0 then
            self.tracker:setArtefactCount(damagedName, math.floor(val), rawCount)
            self:refresh()
        end
    end
end

function Window:openArtefactQtyInput(rowIdx)
    local item = self.currentArtefacts and self.currentArtefacts[rowIdx]
    if not item or not item.artefact or not item.artefact.damagedName or not self.artefactTableLayer then return end
    if not prettyui or not prettyui.TextField then return end

    local damagedName = item.artefact.damagedName
    local current = item.effectiveCount or 0
    local rowY = 24 + (rowIdx - 1) * Theme.ROW_HEIGHT
    local qtyOffset = self._artQtyOffset or 264
    local xPos = -qtyOffset + 21

    if not self.artQtyInput then
        local ok, field = pcall(function()
            return prettyui.TextField.new(self.artefactTableLayer, {
                categoryID = "auto",
                x = xPos,
                y = rowY - 1,
                xAnchor = 1.0,
                width = 48,
                height = Theme.ROW_HEIGHT,
                text = tostring(current),
                filterMode = ui and ui.InputFieldFilterMode and ui.InputFieldFilterMode.NUMBERS or nil,
                onSubmit = function()
                    self:commitArtefactQtyInput(true)
                end,
            })
        end)
        if not ok or not field then return end
        self.artQtyInput = field
        if field.root and ui and ui.AlignMode then
            pcall(function()
                field.root.alignHorizontal = ui.AlignMode.CENTRE
                field.root.alignVertical = ui.AlignMode.CENTRE
            end)
        end
    end

    self._editingArtName = damagedName
    self._editingArtRawCount = item.rawCount
    local f = self.artQtyInput
    if f.SetText then f:SetText(tostring(current), false) end
    if f.root then
        f.root:SetPos(xPos, rowY - 1, 1.0, 0)
        f.root:SetSize(48, Theme.ROW_HEIGHT, 0, 0)
        f.root.hidden = false
        f.root:MoveToFront()
        if f.root.SetFocus then
            pcall(function() f.root:SetFocus() end)
        elseif f.root.Focus then
            pcall(function() f.root:Focus() end)
        end
    end
end

function Window:onHoverCollectionRow(rowIdx)
    if self._isResizing then return end
    local item = self.currentCollections and self.currentCollections[rowIdx]
    if not item or not item.data then
        self:hideRowTooltip()
        return
    end
    self:showRowTooltip(Tooltip.buildCollectionRowTooltip(self.tracker, item))
end

function Window:onHoverArtefactRow(rowIdx)
    if self._isResizing then return end
    local item = self.currentArtefacts and self.currentArtefacts[rowIdx]
    if not item or not item.artefact then
        self:hideRowTooltip()
        return
    end
    self:showRowTooltip(Tooltip.buildArtefactRowTooltip(self.tracker, item))
end

function Window:onHoverMaterialRow(rowIdx)
    if self._isResizing then return end
    local item = self.currentMaterials and self.currentMaterials[rowIdx]
    if not item then
        self:hideRowTooltip()
        return
    end
    self:showRowTooltip(Tooltip.buildMaterialRowTooltip(item))
end

-- ============================================================================
-- Responsive Layout & Reflow
-- ============================================================================

function Window:getAvailableContentWidth()
    local cw = nil
    if self.win and self.win._scroll and self.win._scroll.contentWidth and self.win._scroll.contentWidth > 100 then
        cw = self.win._scroll.contentWidth - 16
    elseif self.contentParent and self.contentParent.width and self.contentParent.width > 100 then
        cw = self.contentParent.width - 16
    elseif self.root and self.root.width and self.root.width > 100 then
        cw = self.root.width - 28
    end
    local availW = math.max(360, math.floor(cw or 480))
    if self._isResizing then
        availW = math.floor(availW / 8) * 8
    end
    return availW
end

function Window:updateStickyHeaderBounds()
    if not self.stickyHeader then return end
    local hx = self.stickyHeaderBaseX or 0
    local hy = self.stickyHeaderBaseY or 0
    local hh = self.stickyHeaderH or 68
    local hw = (self.root and self.root.width and (self.root.width - hx * 2))
        or (self:getAvailableContentWidth() + 16)
    hw = math.max(100, math.floor(hw))
    self.stickyHeader:SetPos(hx, hy)
    self.stickyHeader:SetSize(hw, hh)
    if self.stickyHeaderBg then
        self.stickyHeaderBg:SetPos(0, 0)
        self.stickyHeaderBg:SetSize(hw, hh)
    end
    if self.stickyHeaderDiv then
        self.stickyHeaderDiv:SetPos(0, hh - 1)
        self.stickyHeaderDiv:SetSize(hw, 1)
    end
end

function Window:updateToolbarLayout(forceReflow)
    if self._inLayout or not self.root or not self.btnSource then
        return
    end
    self:updateStickyHeaderBounds()

    self._inLayout = true

    local availW = self:getAvailableContentWidth()
    self.btnTabCollections.setHidden(false)
    self.btnTabArtefacts.setHidden(false)
    self.btnTabMaterials.setHidden(false)
    if self.badgeBoard     then if self.badgeBoard.setHidden then self.badgeBoard.setHidden(false) elseif self.badgeBoard.root then self.badgeBoard.root.hidden = false end end
    if self.badgeWorkbench then if self.badgeWorkbench.setHidden then self.badgeWorkbench.setHidden(false) elseif self.badgeWorkbench.root then self.badgeWorkbench.root.hidden = false end end
    if self.badgeStorage   then if self.badgeStorage.setHidden then self.badgeStorage.setHidden(false) elseif self.badgeStorage.root then self.badgeStorage.root.hidden = false end end
    if self.badgeBank      then if self.badgeBank.setHidden then self.badgeBank.setHidden(false) elseif self.badgeBank.root then self.badgeBank.root.hidden = false end end

    local isColTab = (self.activeTab == "collections")
    local isArtTab = (self.activeTab == "artefacts")
    local isMatTab = (self.activeTab == "materials")
    local tabKey = self.activeTab

    local headerAvailW = math.max(availW, ((self.stickyHeader and self.stickyHeader.width) or (availW + 16)) - 16)

    if not forceReflow and self._lastAvailW == availW and self._lastHeaderAvailW == headerAvailW and self._lastTabLayout == tabKey then
        self._inLayout = false
        return
    end

    self:reflowDynamicContent(availW, forceReflow)

    local updatedAvailW = self:getAvailableContentWidth()
    if updatedAvailW ~= availW then
        availW = updatedAvailW
        self:reflowDynamicContent(availW, true)
    end
    headerAvailW = math.max(availW, ((self.stickyHeader and self.stickyHeader.width) or (availW + 16)) - 16)

    if forceReflow or self._lastAvailW ~= availW or self._lastHeaderAvailW ~= headerAvailW or self._lastTabLayout ~= tabKey then
        self._lastAvailW = availW
        self._lastHeaderAvailW = headerAvailW
        self._lastTabLayout = tabKey
        local gap = 6

        -- Top row (y = 5): [ Collections ] [ Artefacts ] [ Materials ] (full header width)
        local tabW = math.floor((headerAvailW - (gap * 2)) / 3)
        self.btnTabCollections.setBounds(8, 5, tabW, 26)
        self.btnTabArtefacts.setBounds(8 + tabW + gap, 5, tabW, 26)
        self.btnTabMaterials.setBounds(8 + (tabW * 2) + (gap * 2), 5, headerAvailW - (tabW * 2) - (gap * 2), 26)

        -- Second row (y = 36):
        -- Right side: [Collectors: 13/13] [Bench] [Stor] [Bank]
        local xBank  = 8 + headerAvailW - Theme.BADGE_W
        local xStor  = xBank - gap - Theme.BADGE_W
        local xBench = xStor - gap - Theme.BADGE_W
        local pillW  = 142
        local xCol   = xBench - gap - pillW
        local totalBtnsW = math.max(120, xCol - 8 - gap)

        if self.badgeBank then self.badgeBank.setBounds(xBank, 36, Theme.BADGE_W, 26) end
        if self.badgeStorage then self.badgeStorage.setBounds(xStor, 36, Theme.BADGE_W, 26) end
        if self.badgeWorkbench then self.badgeWorkbench.setBounds(xBench, 36, Theme.BADGE_W, 26) end
        if self.badgeBoard then self.badgeBoard.setBounds(xCol, 36, pillW, 26) end

        -- Left side buttons per tab: (PROPORTIONALLY SCALED - ALL BUTTONS RESIZE TOGETHER)
        self.btnSource.setHidden(true)
        if isColTab then
            local availForBtns = totalBtnsW - (gap * 2)
            local w1 = math.floor(availForBtns * 0.34)
            local w2 = math.floor(availForBtns * 0.38)
            local w3 = availForBtns - (w1 + w2)
            self.btnColFilter.setHidden(false)
            self.btnColFilter.setBounds(8, 36, w1, 26)
            if self.btnTargetMax then
                self.btnTargetMax.setHidden(false)
                self.btnTargetMax.setBounds(8 + w1 + gap, 36, w2, 26)
            end
            self.btnClearTargets.setHidden(false)
            self.btnClearTargets.setBounds(8 + w1 + gap + w2 + gap, 36, w3, 26)

            self.btnArtFilter.setHidden(true)
            if self.btnArtStatus then self.btnArtStatus.setHidden(true) end
            self.btnDupes.setHidden(true)
            self.btnFilter.setHidden(true)
            if self.btnSpots then self.btnSpots.setHidden(true) end
        elseif isArtTab then
            local availForBtns = totalBtnsW - (gap * 2)
            local w1 = math.floor(availForBtns * 0.34)
            local w2 = math.floor(availForBtns * 0.36)
            local w3 = availForBtns - (w1 + w2)
            self.btnArtFilter.setHidden(false)
            self.btnArtFilter.setBounds(8, 36, w1, 26)
            if self.btnArtStatus then
                self.btnArtStatus.setHidden(false)
                self.btnArtStatus.setBounds(8 + w1 + gap, 36, w2, 26)
            end
            self.btnDupes.setHidden(false)
            self.btnDupes.setBounds(8 + w1 + gap + w2 + gap, 36, w3, 26)

            self.btnColFilter.setHidden(true)
            if self.btnTargetMax then self.btnTargetMax.setHidden(true) end
            self.btnClearTargets.setHidden(true)
            self.btnFilter.setHidden(true)
            if self.btnSpots then self.btnSpots.setHidden(true) end
        else
            self.btnFilter.setHidden(false)
            self.btnFilter.setBounds(8, 36, totalBtnsW, 26)

            self.btnColFilter.setHidden(true)
            if self.btnTargetMax then self.btnTargetMax.setHidden(true) end
            self.btnClearTargets.setHidden(true)
            self.btnArtFilter.setHidden(true)
            if self.btnArtStatus then self.btnArtStatus.setHidden(true) end
            self.btnDupes.setHidden(true)
            if self.btnSpots then self.btnSpots.setHidden(true) end
        end
    end

    self._inLayout = false
end

function Window:reflowDynamicContent(availW, forceReflow)
    if not self.pageDescStrip or not self.statTiles then
        return
    end

    local curY = 7
    local noticeVisible = self.syncNotice and not self.syncNotice.root.hidden
    local noticeH = 0
    local hNoticeBody = 0
    if noticeVisible then
        local noticeWrapW = math.max(160, (availW or 480) - 24)
        hNoticeBody = Theme.measureWrappedTextHeight(self.syncNotice.body.content, noticeWrapW)
        noticeH = 24 + hNoticeBody + 5
        curY = curY + noticeH + 5
    end

    local tilesY = curY
    local tileH = 44
    curY = curY + tileH + 5

    local descY = curY
    local descWrapW = math.max(160, (availW or 480) - 20)
    local hDesc = Theme.measureWrappedTextHeight(self.pageDescStrip.text.content, descWrapW)
    local descH = hDesc + 6
    curY = curY + descH + 5

    local searchY = curY
    local searchH = (self.searchField ~= nil) and 24 or 0
    if searchH > 0 then
        curY = curY + searchH + 5
    end

    local tableHeaderY = curY
    local numTiles = (self.activeTab == "collections") and 4 or 2

    if forceReflow
        or self._lastReflowAvailW ~= availW
        or self._lastNumTiles ~= numTiles
        or self._lastNoticeH ~= noticeH
        or self._lastDescH ~= descH
        or self._lastSearchH ~= searchH
        or self._lastTableHeaderY ~= tableHeaderY then
        self._lastReflowAvailW = availW
        self._lastNumTiles = numTiles
        self._lastNoticeH = noticeH
        self._lastDescH = descH
        self._lastSearchH = searchH
        self._lastTableHeaderY = tableHeaderY

        if noticeVisible and self.syncNotice then
            self.syncNotice.root:SetPos(8, 7)
            self.syncNotice.root:SetSize(-16, noticeH, 1.0, 0)
            self.syncNotice.body:SetPos(12, 24)
            self.syncNotice.body:SetSize(-20, hNoticeBody, 1.0, 0)
        end

        local gap = 6
        local totalGap = gap * (numTiles - 1)
        local tileW = math.floor(((availW or 480) - totalGap) / numTiles)
        for i = 1, #self.statTiles do
            local tile = self.statTiles[i]
            if tile then
                if i <= numTiles then
                    tile.setHidden(false)
                    local tx = 8 + (i - 1) * (tileW + gap)
                    local tw = (i == numTiles) and ((availW or 480) - (tileW * (numTiles - 1)) - totalGap) or tileW
                    tile.setBounds(tx, tilesY, tw, tileH)
                else
                    tile.setHidden(true)
                end
            end
        end

        self.pageDescStrip.root:SetPos(8, descY)
        self.pageDescStrip.root:SetSize(-16, descH, 1.0, 0)
        self.pageDescStrip.text:SetPos(10, 3)
        self.pageDescStrip.text:SetSize(-16, hDesc, 1.0, 0)

        if self.searchField and self.searchField.root then
            local clearW = 20
            local sGap = 4
            local inputW = (availW or 480) - clearW - sGap
            self.searchField.root:SetPos(8, searchY)
            self.searchField.root:SetSize(inputW, searchH)
            if self.btnSearchClear then
                self.btnSearchClear.setHidden(false)
                self.btnSearchClear.setBounds(8 + inputW + sGap, searchY + 2, clearW, 20)
            end
        end

        if self.emptyTableNotice then
            local noticeW = math.max(120, (availW or 480) - 16)
            self.emptyTableNotice.setBounds(8, tableHeaderY, noticeW, 52)
        end

        if self.collectionsTableLayer then
            self.collectionsTableLayer:SetPos(0, tableHeaderY)
        end
        if self.artefactTableLayer then
            self.artefactTableLayer:SetPos(0, tableHeaderY)
        end
        if self.tableLayer then
            self.tableLayer:SetPos(0, tableHeaderY)
        end
    end

    local locW = 88
    if self.colArtStatus and self.colArtQty and self.colArtOwned and self.colArtLoc then
        local wAvail = availW or 480
        local statusW = math.min(175, math.max(82, math.floor(100 + (wAvail - 500) * 0.15)))
        local ownedW = math.min(115, math.max(82, math.floor(88 + (wAvail - 500) * 0.10)))
        local lvlW = 26

        local statusOffset = statusW + 6
        local qtyGap = 14
        local qtyOffset = statusOffset + 86 + qtyGap
        local ownedOffset = qtyOffset + ownedW + 6
        self._artQtyOffset = qtyOffset

        -- Share remaining flexible width proportionally so both Artefact and Location shrink & grow together
        local flexW = math.max(100, (wAvail - ownedOffset - 6) - (36 + 2 + lvlW + 4))
        local nameW = math.max(60, math.floor(flexW * 0.55))
        local lvlX = 36 + nameW + 2
        local locX = lvlX + lvlW + 4
        local availableLocW = (wAvail - ownedOffset - 6) - locX
        local locVisible = availableLocW >= 36
        locW = locVisible and math.floor(availableLocW) or 40
        self._artLocVisible = locVisible
        self._artLocX = locX

        if forceReflow or self._lastArtAvailW ~= wAvail then
            self._lastArtAvailW = wAvail
            self._lastStatusW = statusW
            self._lastOwnedW = ownedW

            if self.colArtName then self.colArtName:SetSize(nameW, 20, 0, 0) end
            if self.colArtLvl then self.colArtLvl:SetPos(lvlX, 2, 0, 0) end

            self.colArtStatus:SetPos(-statusOffset, 2, 1.0, 0)
            self.colArtStatus:SetSize(statusW, 20, 0, 0)
            self.colArtQty:SetPos(-qtyOffset, 2, 1.0, 0)
            self.colArtQty:SetSize(86, 20, 0, 0)
            self.colArtOwned:SetPos(-ownedOffset, 2, 1.0, 0)
            self.colArtOwned:SetSize(ownedW, 20, 0, 0)

            if locVisible then
                self.colArtLoc.hidden = false
                self.colArtLoc:SetPos(locX, 2, 0, 0)
                self.colArtLoc:SetSize(locW, 20, 0, 0)
            else
                self.colArtLoc.hidden = true
            end

            if self.artefactRows then
                local artStartY = 24
                for i = 1, #self.artefactRows do
                    local row = self.artefactRows[i]
                    if row then
                        local rY = row.rowY or (artStartY + (i - 1) * Theme.ROW_HEIGHT)
                        row.lvlX = lvlX
                        row.locX = locX
                        row.statusOffset = statusOffset
                        row.qtyOffset = qtyOffset
                        row.ownedOffset = ownedOffset

                        row.nameTxt:SetSize(nameW, Theme.ROW_HEIGHT - 2, 0, 0)
                        row.lvlTxt:SetPos(lvlX, rY + 2, 0, 0)

                        row.statusTxt:SetPos(-statusOffset, rY + 2, 1.0, 0)
                        row.statusTxt:SetSize(statusW, Theme.ROW_HEIGHT - 2, 0, 0)
                        local isSprite = (row.plusTxt == nil)
                        local btnY = isSprite and (rY + 4) or (rY + 2)
                        row.plusBg:SetPos(-qtyOffset + 70, btnY, 1.0, 0)
                        if row.plusTxt then row.plusTxt:SetPos(-qtyOffset + 70, rY + 2, 1.0, 0) end
                        row.qtyTxt:SetPos(-qtyOffset + 18, rY + 2, 1.0, 0)
                        row.minusBg:SetPos(-qtyOffset, btnY, 1.0, 0)
                        if row.minusTxt then row.minusTxt:SetPos(-qtyOffset, rY + 2, 1.0, 0) end
                        row.ownedTxt:SetPos(-ownedOffset, rY + 2, 1.0, 0)
                        row.ownedTxt:SetSize(ownedW, Theme.ROW_HEIGHT - 2, 0, 0)

                        if row.locateIcon then
                            row.locateIcon.setPos(locX, rY + 2)
                            row.locateIcon.setHidden((not locVisible) or (not row._hasItem) or (row._canLocate == false))
                        end
                        row.locTxt:SetPos(locX + 26, rY + 2, 0, 0)
                        row.locTxt:SetSize(math.max(16, locW - 26), Theme.ROW_HEIGHT - 2, 0, 0)
                        if not locVisible then
                            row.locTxt.hidden = true
                        elseif row._hasItem then
                            row.locTxt.hidden = false
                        end
                    end
                end
            end
        end
    end

    if self.colHReward and self.colHTarget and self.colHReady and self.colHColName then
        local wAvail = availW or 480
        local flexColW = math.max(120, (wAvail - 74) - 162)
        local rewW = math.min(260, math.max(75, math.floor(flexColW * 0.45)))
        local rewNegOffset = 68 + rewW
        local nameW = math.max(60, (wAvail - rewNegOffset - 6) - 162)

        if forceReflow or self._lastColAvailW ~= wAvail then
            self._lastColAvailW = wAvail
            self.colHReward:SetPos(-rewNegOffset, 2, 1.0, 0)
            self.colHReward:SetSize(rewW, 20, 0, 0)
            self.colHColName:SetPos(162, 2, 0, 0)
            self.colHColName:SetSize(nameW, 20, 0, 0)

            if self.collectionRows then
                for i = 1, #self.collectionRows do
                    local row = self.collectionRows[i]
                    if row then
                        local rY = row.rowY or (24 + (i - 1) * Theme.ROW_HEIGHT)
                        row.rewNegOffset = rewNegOffset
                        row.rewardTxt:SetPos(-rewNegOffset, rY + 2, 1.0, 0)
                        row.rewardTxt:SetSize(rewW, Theme.ROW_HEIGHT - 2, 0, 0)
                        row.nameTxt:SetPos(162, rY + 2, 0, 0)
                        row.nameTxt:SetSize(nameW, Theme.ROW_HEIGHT - 2, 0, 0)
                    end
                end
            end
        end
    end

    local activeRows = 0
    if self.activeTab == "collections" then
        activeRows = self.visibleColRowCount or 0
    elseif self.activeTab == "artefacts" then
        activeRows = self.visibleArtRowCount or 0
    else
        activeRows = self.visibleRowCount or 0
    end

    local totalContentHeight = (activeRows <= 0)
        and (tableHeaderY + 60)
        or (tableHeaderY + 24 + (activeRows * Theme.ROW_HEIGHT) + 10)

    if self._lastContentHeight ~= totalContentHeight then
        self._lastContentHeight = totalContentHeight
        if self.win and self.win.SetContentHeight then
            self.win:SetContentHeight(totalContentHeight)
        end
    end
end

function Window:onWindowGeometryChanged()
    if self._inLayout or not self.root then return end

    local rx = math.floor(self.root.x or Theme.DEFAULT_X)
    local ry = math.floor(self.root.y or Theme.DEFAULT_Y)
    local rw = math.floor(self.root.width or Theme.DEFAULT_W)
    local rh = math.floor(self.root.height or Theme.DEFAULT_H)

    if rx == self._lastGeomX and ry == self._lastGeomY
        and rw == self._lastGeomW and rh == self._lastGeomH then
        return
    end
    self._lastGeomX, self._lastGeomY, self._lastGeomW, self._lastGeomH = rx, ry, rw, rh
    self:closeDropdown()

    self:updateStickyHeaderBounds()

    if self.parent and self.parent.width and self.parent.height and self.parent.width > 100 then
        local maxX = math.max(0, self.parent.width - rw)
        local maxY = math.max(0, self.parent.height - rh)
        local clampedX = Utils.clamp(rx, 0, maxX)
        local clampedY = Utils.clamp(ry, 0, maxY)
        if clampedX ~= rx or clampedY ~= ry then
            rx, ry = clampedX, clampedY
            self.root:SetPos(rx, ry)
        end
    end

    if not self._isResizing then
        if rx ~= self._savedX or ry ~= self._savedY or rw ~= self._savedW or rh ~= self._savedH then
            self._savedX, self._savedY, self._savedW, self._savedH = rx, ry, rw, rh
            DB.set("arch_win_x", rx)
            DB.set("arch_win_y", ry)
            DB.set("arch_win_w", rw)
            DB.set("arch_win_h", rh)
        end
    end

    self:updateToolbarLayout(false)

    local prevSlots = self._lastViewportSlots
    local curSlots = self:getViewportRowSlotCount()
    if curSlots ~= prevSlots then
        self._lastViewportSlots = curSlots
        if self.mounted then
            local populated = false
            if self.activeTab == "collections" and self.collectionsTableLayer and self.currentCollections then
                self:populateCollectionRows(self.currentCollections)
                populated = true
            elseif self.activeTab == "artefacts" and self.artefactTableLayer and self.currentArtefacts then
                self:populateArtefactRows(self.currentArtefacts)
                populated = true
            elseif self.activeTab == "materials" and self.tableLayer and self.currentMaterials then
                self:populateMaterialRows(self.currentMaterials)
                populated = true
            end
            if populated and curSlots > (prevSlots or 0) then
                self:updateToolbarLayout(false)
            end
        end
    end
end

function Window:setWindowVisible(visible)
    self.isVisible = (visible == true)
    if not self.isVisible then
        self:hideRowTooltip()
    end
    DB.setBool("arch_win_visible", self.isVisible)
    if self.win then
        if self.isVisible then
            self.win:Show()
            self:updateToolbarLayout(true)
            self:refresh()
        else
            self.win:Close()
        end
    elseif self.root then
        Theme.setComponentHidden(self.root, not self.isVisible)
    end
    self:refreshHub()
end

function Window:resetWindowGeometry()
    DB.set("arch_win_x", Theme.DEFAULT_X)
    DB.set("arch_win_y", Theme.DEFAULT_Y)
    DB.set("arch_win_w", Theme.DEFAULT_W)
    DB.set("arch_win_h", Theme.DEFAULT_H)
    if self.win then
        self.win.root:SetPos(Theme.DEFAULT_X, Theme.DEFAULT_Y)
        self.win:SetSize(Theme.DEFAULT_W, Theme.DEFAULT_H)
        self:setWindowVisible(true)
    elseif self.root then
        self.root:SetPos(Theme.DEFAULT_X, Theme.DEFAULT_Y)
        self.root:SetSize(Theme.DEFAULT_W, Theme.DEFAULT_H)
    end
    self:updateToolbarLayout(true)
end

-- ============================================================================
-- Ribbon Bar Hub Integration
-- ============================================================================

function Window:populateRibbonHub(parent)
    self.hubParent = parent
    self.hubDropdown = nil
    if self.hubScrollView and self.hubScrollView.Destroy then
        pcall(function() self.hubScrollView:Destroy() end)
        self.hubScrollView = nil
    end
    pcall(function() parent:DeleteAll() end)

    local targetContent = parent
    local scrollHost = nil

    if prettyui and prettyui.SimpleView then
        local ok, view = pcall(function()
            return prettyui.SimpleView.new(parent, {
                categoryID = "auto",
                x = 0,
                y = 0,
                width = 0,
                height = 0,
                widthAnchor = 1.0,
                heightAnchor = 1.0,
                scrollable = true,
                contentHeight = 460,
                scrollStep = 28,
            })
        end)
        if ok and view and view.content then
            targetContent = view.content
            scrollHost = view
            self.hubScrollView = view
        end
    end

    if parent.Subscribe and ui and ui.Hook and ui.Hook.ONRESIZE then
        pcall(function()
            parent:Subscribe(ui.Hook.ONRESIZE, "arch_hub_resize", function()
                if self.hubScrollView and self.hubScrollView.Refresh then
                    self.hubScrollView:Refresh()
                end
            end)
        end)
    end

    local curY = 10
    local t = self.tracker

    local function forwardHubWheel(comp, delta)
        if scrollHost and scrollHost.ScrollBy then
            scrollHost:ScrollBy(delta * (scrollHost.scrollStep or 28))
            return false
        end
        return false
    end

    local function createHubButton(label, tipText, onClick)
        local resetTip
        local btn = Widgets.createToolbarButton(targetContent, label, nil, false, function()
            if resetTip then resetTip() end
            if onClick then onClick() end
        end, forwardHubWheel)
        resetTip = self:bindDelayedTooltip(btn, label, tipText, true)
        return btn
    end

    -- Create all PrettyUI SimpleButtons first (before any raw ui.Text / ui.Rectangle / ui.Layer calls)
    -- so PrettyUI's internal component ID allocator never collides with raw C++ component allocations.
    local sectionHeaders = {}
    local function queueHeader(yPos, title)
        sectionHeaders[#sectionHeaders + 1] = { y = yPos, title = title }
    end

    -- 1. Window Visibility
    local toggleLabel = self.isVisible and "Hide Assistant Window" or "Show Assistant Window"
    self.hubBtnWinToggle = createHubButton(toggleLabel, "Show or hide the main Archaeology Assistant window.", function()
        if self:tryMount() then
            self:setWindowVisible(not self.isVisible)
            self:refreshHub()
        end
    end)
    self.hubBtnWinToggle.setBounds(12, curY, -24, 28, 0, 0, 1.0, 0)
    curY = curY + 36

    -- 2. Section: HOTKEYS
    queueHeader(curY, "HOTKEYS")
    curY = curY + 22

    local function createHotkeyCaptureBtn(which, yPos)
        local cfg = HOTKEY_CONFIG[which]
        local specStr = self:getHotkeyId(which)
        local btn = createHubButton(
            string.format("%s: %s", cfg.label, formatHotkeySpec(specStr)),
            "Click, then press your custom key combo (Ctrl/Alt/Shift + Key, or F1-F12). Press Backspace to disable, or Esc to cancel.",
            function()
                if self._capturingHotkey == which then
                    self._capturingHotkey = nil
                else
                    self._capturingHotkey = which
                end
                self:refreshHub()
            end
        )
        btn.setBounds(12, yPos, -24, 26, 0, 0, 1.0, 0)
        btn.setActive(specStr ~= "off")
        return btn
    end

    self.hubBtnHotkeyWindow = createHotkeyCaptureBtn("window", curY)
    curY = curY + 30

    self.hubBtnHotkeyOverheads = createHotkeyCaptureBtn("overheads", curY)
    curY = curY + 30

    self.hubBtnHotkeyGuidance = createHotkeyCaptureBtn("guidance", curY)
    curY = curY + 30

    self.hubBtnHotkeyLocateWindow = createHotkeyCaptureBtn("locateWindow", curY)
    curY = curY + 38

    -- 3. Section: INVENTORY SOURCES
    queueHeader(curY, "INVENTORY SOURCES")
    curY = curY + 22

    -- Backpack toggle
    local isBag = t and t:isSourceEnabled("bag")
    self.hubBtnSrcBag = createHubButton(isBag and "Backpack: ON" or "Backpack: OFF", "Include materials & artefacts in backpack.", function()
        if self.tracker then
            self.tracker:toggleSource("bag")
            self:refresh()
            self:refreshHub()
        end
    end)
    self.hubBtnSrcBag.setBounds(12, curY, -24, 26, 0, 0, 1.0, 0)
    self.hubBtnSrcBag.setActive(isBag)
    curY = curY + 30

    -- Material Storage toggle
    local isStor = t and t:isSourceEnabled("storage")
    self.hubBtnSrcStorage = createHubButton(isStor and "Material Storage: ON" or "Material Storage: OFF", "Include materials in Material Storage.", function()
        if self.tracker then
            self.tracker:toggleSource("storage")
            self:refresh()
            self:refreshHub()
        end
    end)
    self.hubBtnSrcStorage.setBounds(12, curY, -24, 26, 0, 0, 1.0, 0)
    self.hubBtnSrcStorage.setActive(isStor)
    curY = curY + 30

    -- Bank toggle
    local isBank = t and t:isSourceEnabled("bank")
    self.hubBtnSrcBank = createHubButton(isBank and "Bank: ON" or "Bank: OFF", "Include materials & artefacts in your Bank.", function()
        if self.tracker then
            self.tracker:toggleSource("bank")
            self:refresh()
            self:refreshHub()
        end
    end)
    self.hubBtnSrcBank.setBounds(12, curY, -24, 26, 0, 0, 1.0, 0)
    self.hubBtnSrcBank.setActive(isBank)
    curY = curY + 30

    -- Workbench toggle
    local isBench = t and t:isSourceEnabled("workbench")
    self.hubBtnSrcWorkbench = createHubButton(isBench and "Workbench Storage: ON" or "Workbench Storage: OFF", "Include damaged artefacts stored in the Archaeologist's workbench.", function()
        if self.tracker then
            self.tracker:toggleSource("workbench")
            self:refresh()
            self:refreshHub()
        end
    end)
    self.hubBtnSrcWorkbench.setBounds(12, curY, -24, 26, 0, 0, 1.0, 0)
    self.hubBtnSrcWorkbench.setActive(isBench)
    curY = curY + 30

    -- Beast of Burden (Familiar) toggle
    local isBob = t and t:isSourceEnabled("bob")
    self.hubBtnSrcBob = createHubButton(isBob and "Beast of Burden (BoB): ON" or "Beast of Burden (BoB): OFF", "Include materials & artefacts stored in your Waterfiend / familiar BoB.", function()
        if self.tracker then
            self.tracker:toggleSource("bob")
            self:refresh()
            self:refreshHub()
        end
    end)
    self.hubBtnSrcBob.setBounds(12, curY, -24, 26, 0, 0, 1.0, 0)
    self.hubBtnSrcBob.setActive(isBob)
    curY = curY + 38

    -- 3. Section: COLLECTIONS FILTER
    queueHeader(curY, "COLLECTIONS FILTER")
    curY = curY + 22

    local function findModeEntry(modes, modeId)
        for _, opt in ipairs(modes) do
            if opt.id == modeId then return opt end
        end
        return modes[1]
    end

    local hubDropdowns = {}
    local function closeAllHubDropdowns(exceptDd)
        for _, dd in ipairs(hubDropdowns) do
            if dd ~= exceptDd and dd.close then
                dd.close()
            end
        end
    end

    local lvlDropdown = nil
    local curLvlMode = (t and t.levelFilterMode) or "partial"
    local curLvlEntry = findModeEntry(LEVEL_FILTER_MODES, curLvlMode)
    local lvlBtnY = curY
    self.hubBtnLevelFilter = createHubButton(curLvlEntry.label, "Choose which collections to show based on your Archaeology level.", function()
        if lvlDropdown then lvlDropdown.toggle() end
    end)
    self.hubBtnLevelFilter.setBounds(12, lvlBtnY, -24, 26, 0, 0, 1.0, 0)
    self.hubBtnLevelFilter.setActive(curLvlMode ~= "all")
    curY = curY + 38

    -- 4. Section: OVERHEAD SETTINGS
    queueHeader(curY, "OVERHEAD SETTINGS")
    curY = curY + 22

    local spotsOn = self.overlay and self.overlay.enabled
    self.hubBtnSpots = createHubButton(spotsOn and "Overheads: ON" or "Overheads: OFF", "Toggle world overhead indicators and excavation spot highlights.", function()
        if self.overlay and self.overlay.toggleEnabled then
            self.overlay:toggleEnabled()
            self:refreshHub()
        end
    end)
    self.hubBtnSpots.setBounds(12, curY, -24, 26, 0, 0, 1.0, 0)
    self.hubBtnSpots.setActive(spotsOn)
    curY = curY + 30

    local compactOn = self.overlay and self.overlay.overheadCompact == true
    self.hubBtnOverheadCompact = createHubButton(
        compactOn and "Compact Overheads: ON" or "Compact Overheads: OFF",
        "When ON, shows only one overhead card per nearby excavation hotspot group (material caches remain shown individually so you can see which are active).",
        function()
            if self.overlay and self.overlay.toggleOverheadCompact then
                self.overlay:toggleOverheadCompact()
                self:refreshHub()
            end
        end
    )
    self.hubBtnOverheadCompact.setBounds(12, curY, -24, 26, 0, 0, 1.0, 0)
    self.hubBtnOverheadCompact.setActive(compactOn)
    curY = curY + 34

    local ohSizeSliderY = curY
    curY = curY + 42

    local ohBgOpacitySliderY = curY
    curY = curY + 42

    local ohTextOpacitySliderY = curY
    curY = curY + 46

    -- 5. Section: LOCATE SETTINGS
    queueHeader(curY, "LOCATE SETTINGS")
    curY = curY + 22

    local locateMatsDropdown = nil
    local curLocateMatsId = (self.prioritiseCaches ~= false) and "caches" or "both"
    local curLocateMatsEntry = findModeEntry(LOCATE_MATS_MODES, curLocateMatsId)
    local locateMatsBtnY = curY
    self.hubBtnPrioritiseCaches = createHubButton(
        curLocateMatsEntry.label,
        "Choose whether locating a material guides only to Material Caches (100% gather chance) or includes excavation hotspots.",
        function()
            if locateMatsDropdown then locateMatsDropdown.toggle() end
        end
    )
    self.hubBtnPrioritiseCaches.setBounds(12, locateMatsBtnY, -24, 26, 0, 0, 1.0, 0)
    self.hubBtnPrioritiseCaches.setActive(curLocateMatsId == "caches")
    curY = curY + 30

    local locateWinOn = (self.locateWindowEnabled ~= false)
    self.hubBtnLocateWindow = createHubButton(
        locateWinOn and "Locate Window: ON" or "Locate Window: OFF",
        "Show or hide the floating step-by-step Locating window when actively locating a spot.",
        function()
            self:toggleLocateWindowEnabled()
            self:refreshHub()
        end
    )
    self.hubBtnLocateWindow.setBounds(12, curY, -24, 26, 0, 0, 1.0, 0)
    self.hubBtnLocateWindow.setActive(locateWinOn)
    curY = curY + 30

    local itemHlOn = (not self.overlay) or (self.overlay.itemHighlightsEnabled ~= false)
    self.hubBtnItemHighlights = createHubButton(
        itemHlOn and "Item Highlights: ON" or "Item Highlights: OFF",
        "Highlight teleport items, Dig Sites map targets, and dialog options while locating.",
        function()
            if self.overlay and self.overlay.toggleItemHighlights then
                self.overlay:toggleItemHighlights()
                self:refreshHub()
            end
        end
    )
    self.hubBtnItemHighlights.setBounds(12, curY, -24, 26, 0, 0, 1.0, 0)
    self.hubBtnItemHighlights.setActive(itemHlOn)
    curY = curY + 30

    local guidanceOn = (not self.overlay) or (self.overlay.guidanceEnabled ~= false)
    self.hubBtnGuidance = createHubButton(
        guidanceOn and "World Guidance: ON" or "World Guidance: OFF",
        "Show the world route line and directional arrow while locating.",
        function()
            if self.overlay and self.overlay.toggleGuidance then
                self.overlay:toggleGuidance()
                self:refreshHub()
            end
        end
    )
    self.hubBtnGuidance.setBounds(12, curY, -24, 26, 0, 0, 1.0, 0)
    self.hubBtnGuidance.setActive(guidanceOn)
    curY = curY + 34

    local guidanceOpacitySliderY = curY
    curY = curY + 46

    -- 7. Section: CACHE & RESET
    queueHeader(curY, "CACHE & RESET")
    curY = curY + 22

    self.hubBtnClearCache = createHubButton("Clear All Cache & Saved Data", "Erase all saved collector, bank, and storage data and restart fresh.", function()
        if self.tracker then
            self.tracker:clearAllCache()
            self:refresh()
            self:refreshHub()
        end
    end)
    self.hubBtnClearCache.setBounds(12, curY, -24, 26, 0, 0, 1.0, 0)
    curY = curY + 46

    -- Now create raw ui.Text headers, dropdown triangle bars, and the dropdown menu panels
    for _, h in ipairs(sectionHeaders) do
        Widgets.createText(targetContent, Theme.COL_GOLD, 12, h.y, 240, 18, h.title)
    end

    local function buildHubDropdown(btn, btnY, options, getActiveId, onSelect)
        if btn and btn.root then
            if btn.widget and btn.widget.content then
                local c = btn.widget.content
                c:SetPos(2, c.y or 0)
                c:SetSize(-18, c.height or 0, 1.0, (c.height and c.height > 0) and 0 or 1.0)
            end
            for i, w in ipairs({ 7, 5, 3, 1 }) do
                local bar = ui.Rectangle.new(btn.root)
                bar.colour = Theme.COL_CREAM
                bar.fill = true
                bar.clickthrough = true
                bar:SetPos(-9 - math.floor(w / 2), 11 + (i - 1), 1.0, 0)
                bar:SetSize(w, 1)
            end
        end

        local menuH = (#options * 24) + 4
        local menuPanel = Widgets.createContentFrame(targetContent, 12, btnY + 28, -24, menuH, 1.0, 0, false)
        menuPanel.hidden = true
        local menuBg = ui.Rectangle.new(menuPanel)
        menuBg.colour = Theme.COL_BG_SOLID
        menuBg.fill = true
        menuBg.clickthrough = true
        menuBg:SetPos(1, 1)
        menuBg:SetSize(-2, -2, 1.0, 1.0)

        local menuRows = {}
        local dd = { panel = menuPanel }
        function dd.close()
            if menuPanel and not menuPanel.hidden then
                menuPanel.hidden = true
            end
        end
        function dd.toggle()
            if not menuPanel then return end
            local opening = menuPanel.hidden
            if opening then
                closeAllHubDropdowns(dd)
                local activeId = getActiveId()
                for _, row in ipairs(menuRows) do
                    local isSel = (row.opt.id == activeId)
                    row.bg.colour = isSel and Theme.makeColour(0.24, 0.20, 0.12, 0.96) or Theme.makeColour(0.12, 0.11, 0.09, 0.98)
                    row.marker.hidden = not isSel
                    row.text.colour = isSel and Theme.COL_GOLD or Theme.COL_WHITE
                end
                menuPanel.hidden = false
                if menuPanel.MoveToFront then menuPanel:MoveToFront() end
            else
                dd.close()
            end
        end

        for idx, opt in ipairs(options) do
            local rowLayer = ui.Layer.new(menuPanel)
            rowLayer.clickthrough = false
            rowLayer:SetPos(2, 2 + (idx - 1) * 24)
            rowLayer:SetSize(-4, 24, 1.0, 0)

            local rBg = ui.Rectangle.new(rowLayer)
            rBg.colour = Theme.makeColour(0.12, 0.11, 0.09, 0.98)
            rBg.fill = true
            rBg.clickthrough = true
            rBg:SetPos(0, 0)
            rBg:SetSize(0, 0, 1.0, 1.0)

            local rMarker = ui.Rectangle.new(rowLayer)
            rMarker.colour = Theme.COL_GOLD
            rMarker.fill = true
            rMarker.clickthrough = true
            rMarker:SetPos(0, 2)
            rMarker:SetSize(3, 20)
            rMarker.hidden = true

            local rTxt = Widgets.createText(rowLayer, Theme.COL_WHITE, 8, 2, -12, 20, opt.menuLabel or opt.label, 0, 0, 1.0, 0)
            local rowObj = { root = rowLayer, bg = rBg, marker = rMarker, text = rTxt, opt = opt }
            local resetOptTip = self:bindDelayedTooltip({ root = rowLayer }, opt.menuLabel, opt.tooltip, true)

            if rowLayer.Subscribe and ui and ui.Hook then
                if ui.Hook.ONCLICK then
                    rowLayer:Subscribe(ui.Hook.ONCLICK, function()
                        if resetOptTip then resetOptTip() end
                        dd.close()
                        onSelect(opt)
                        return false
                    end)
                end
                if ui.Hook.ONMOUSEOVER then
                    rowLayer:Subscribe(ui.Hook.ONMOUSEOVER, "hub_dd_hover", function()
                        rBg.colour = Theme.makeColour(0.26, 0.22, 0.14, 0.98)
                        return false
                    end)
                end
                if ui.Hook.ONMOUSELEAVE then
                    rowLayer:Subscribe(ui.Hook.ONMOUSELEAVE, "hub_dd_hover", function()
                        local activeId = getActiveId()
                        rBg.colour = (opt.id == activeId) and Theme.makeColour(0.24, 0.20, 0.12, 0.96) or Theme.makeColour(0.12, 0.11, 0.09, 0.98)
                        return false
                    end)
                end
            end
            menuRows[idx] = rowObj
        end

        table.insert(hubDropdowns, dd)
        return dd
    end

    lvlDropdown = buildHubDropdown(
        self.hubBtnLevelFilter,
        lvlBtnY,
        LEVEL_FILTER_MODES,
        function() return (self.tracker and self.tracker.levelFilterMode) or "partial" end,
        function(opt)
            if self.tracker and self.tracker.setLevelFilterMode then
                self.tracker:setLevelFilterMode(opt.id)
                self:refresh()
                self:refreshHub()
            end
        end
    )

    locateMatsDropdown = buildHubDropdown(
        self.hubBtnPrioritiseCaches,
        locateMatsBtnY,
        LOCATE_MATS_MODES,
        function() return (self.prioritiseCaches ~= false) and "caches" or "both" end,
        function(opt)
            self:setPrioritiseCaches(opt.id == "caches")
            self:refresh()
            self:refreshHub()
        end
    )

    local function buildHubSlider(yPos, labelPrefix, minVal, maxVal, stepVal, defaultVal, tooltipText, getVal, onChange)
        local row = ui.Layer.new(targetContent)
        row.clickthrough = false
        row:SetPos(12, yPos)
        row:SetSize(-24, 38, 1.0, 0)

        local titleTxt = Widgets.createText(row, Theme.COL_CREAM, 0, 0, 0, 18, "", 0, 0, 1.0, 0)
        local pui = prettyui or Theme.prettyui
        local Sprites = pui and pui.Sprites or Theme.Sprites
        local sliderSprites = Sprites and Sprites.SLIDER

        local function makeArrowBtn(xPos, relX, spriteSet, fallbackChar, delta)
            local hit = ui.Layer.new(row)
            hit.clickthrough = false
            hit:SetPos(xPos, 19, relX, 0)
            hit:SetSize(18, 18)
            if spriteSet and spriteSet.normal then
                local sp = ui.Sprite.new(hit)
                sp.spriteID = spriteSet.normal
                sp.clickthrough = true
                sp:SetPos(1, 1)
                sp:SetSize(16, 16)
            else
                local bg = ui.Rectangle.new(hit)
                bg.colour = Theme.COL_BTN_STEP
                bg.fill = true
                bg.clickthrough = true
                bg:SetPos(0, 0)
                bg:SetSize(18, 18)
                Widgets.createText(hit, Theme.COL_GOLD, 5, 0, 12, 18, fallbackChar)
            end
            if hit.Subscribe and ui and ui.Hook then
                if ui.Hook.ONCLICK then
                    hit:Subscribe(ui.Hook.ONCLICK, function()
                        local nextVal = math.max(minVal, math.min(maxVal, getVal() + delta))
                        onChange(nextVal)
                        return false
                    end)
                end
                if ui.Hook.ONSCROLLWHEEL then
                    hit:Subscribe(ui.Hook.ONSCROLLWHEEL, forwardHubWheel)
                end
            end
            return hit
        end

        makeArrowBtn(0, 0, sliderSprites and sliderSprites.decrease, "-", -stepVal)
        makeArrowBtn(-18, 1.0, sliderSprites and sliderSprites.increase, "+", stepVal)

        local track = ui.Layer.new(row)
        track.clickthrough = false
        track:SetPos(22, 21)
        track:SetSize(-44, 14, 1.0, 0)

        local trackBg = ui.Rectangle.new(track)
        trackBg.colour = Theme.makeColour(0.08, 0.07, 0.06, 0.96)
        trackBg.fill = true
        trackBg.clickthrough = true
        trackBg:SetPos(0, 3)
        trackBg:SetSize(0, 8, 1.0, 0)

        local trackBorder = ui.Rectangle.new(track)
        trackBorder.colour = Theme.makeColour(0.42, 0.35, 0.22, 0.90)
        trackBorder.fill = false
        trackBorder.clickthrough = true
        trackBorder:SetPos(0, 3)
        trackBorder:SetSize(0, 8, 1.0, 0)

        local fillBar = ui.Rectangle.new(track)
        fillBar.colour = Theme.COL_GOLD
        fillBar.fill = true
        fillBar.clickthrough = true
        fillBar:SetPos(1, 4)
        fillBar:SetSize(0, 6, 0.5, 0)

        local thumb = ui.Rectangle.new(track)
        thumb.colour = Theme.COL_CREAM
        thumb.fill = true
        thumb.clickthrough = true
        thumb:SetPos(-3, 0, 0.5, 0)
        thumb:SetSize(6, 14)

        local function applyFromX(comp, x)
            local w = (comp and comp.width and comp.width > 0) and comp.width or 140
            local frac = math.max(0, math.min(1, (tonumber(x) or 0) / w))
            local raw = minVal + frac * (maxVal - minVal)
            local snapped = math.floor((raw / stepVal) + 0.5) * stepVal
            snapped = math.max(minVal, math.min(maxVal, snapped))
            onChange(snapped)
        end

        if track.Subscribe and ui and ui.Hook then
            if ui.Hook.ONCLICK then
                track:Subscribe(ui.Hook.ONCLICK, function(comp, x)
                    applyFromX(comp, x)
                    return false
                end)
            end
            if ui.Hook.ONSCROLLWHEEL then
                track:Subscribe(ui.Hook.ONSCROLLWHEEL, forwardHubWheel)
                row:Subscribe(ui.Hook.ONSCROLLWHEEL, forwardHubWheel)
            end
        end

        self:bindDelayedTooltip({ root = row }, labelPrefix, tooltipText, true)

        local ctrl = {}
        function ctrl.sync()
            local cur = math.max(minVal, math.min(maxVal, getVal()))
            local frac = (cur - minVal) / math.max(1, maxVal - minVal)
            titleTxt.content = string.format("%s: %d%%", labelPrefix, cur)
            titleTxt.colour = (cur ~= defaultVal) and Theme.COL_GOLD or Theme.COL_CREAM
            fillBar:SetSize(0, 6, frac, 0)
            thumb:SetPos(-3, 0, frac, 0)
        end
        ctrl.sync()
        return ctrl
    end

    self.hubSliderOverheadSize = buildHubSlider(
        ohSizeSliderY,
        "Overhead Size",
        50, 150, 5, 100,
        "Click anywhere along the bar or use - / + to resize world overhead cards (50% - 150%).",
        function() return (self.overlay and self.overlay.overheadSizePct) or 100 end,
        function(val)
            if self.overlay and self.overlay.setOverheadSize then
                self.overlay:setOverheadSize(val)
                self:refreshHub()
            end
        end
    )

    self.hubSliderOverheadBgOpacity = buildHubSlider(
        ohBgOpacitySliderY,
        "Overhead Background",
        0, 100, 5, 100,
        "Click anywhere along the bar or use - / + to adjust background opacity (0% - 100%).",
        function() return (self.overlay and self.overlay.overheadBgOpacityPct) or 100 end,
        function(val)
            if self.overlay and self.overlay.setOverheadBgOpacity then
                self.overlay:setOverheadBgOpacity(val)
                self:refreshHub()
            end
        end
    )

    self.hubSliderOverheadTextOpacity = buildHubSlider(
        ohTextOpacitySliderY,
        "Overhead Text",
        20, 100, 5, 100,
        "Click anywhere along the bar or use - / + to adjust text and icon opacity (20% - 100%).",
        function() return (self.overlay and self.overlay.overheadTextOpacityPct) or 100 end,
        function(val)
            if self.overlay and self.overlay.setOverheadTextOpacity then
                self.overlay:setOverheadTextOpacity(val)
                self:refreshHub()
            end
        end
    )

    self.hubSliderGuidanceOpacity = buildHubSlider(
        guidanceOpacitySliderY,
        "Guidance Opacity",
        20, 100, 5, 100,
        "Click anywhere along the bar or use - / + to adjust world route line and arrow opacity (20% - 100%).",
        function() return (self.overlay and self.overlay.guidanceOpacityPct) or 100 end,
        function(val)
            if self.overlay and self.overlay.setGuidanceOpacity then
                self.overlay:setGuidanceOpacity(val)
                self:refreshHub()
            end
        end
    )

    self.hubDropdown = lvlDropdown and lvlDropdown.panel or nil

    if scrollHost and scrollHost.SetContentHeight then
        scrollHost:SetContentHeight(curY)
        if scrollHost.Refresh then scrollHost:Refresh() end
    end

    self:refreshHub()
end

function Window:refreshHub()
    local t = self.tracker
    if self.hubBtnWinToggle then
        self.hubBtnWinToggle.setLabel(self.isVisible and "Hide Assistant Window" or "Show Assistant Window")
    end
    if t then
        if self.hubBtnSrcBag then
            local isBag = t:isSourceEnabled("bag")
            self.hubBtnSrcBag.setLabel(isBag and "Backpack: ON" or "Backpack: OFF")
            self.hubBtnSrcBag.setActive(isBag)
        end
        if self.hubBtnSrcStorage then
            local isStor = t:isSourceEnabled("storage")
            self.hubBtnSrcStorage.setLabel(isStor and "Material Storage: ON" or "Material Storage: OFF")
            self.hubBtnSrcStorage.setActive(isStor)
        end
        if self.hubBtnSrcBank then
            local isBank = t:isSourceEnabled("bank")
            self.hubBtnSrcBank.setLabel(isBank and "Bank: ON" or "Bank: OFF")
            self.hubBtnSrcBank.setActive(isBank)
        end
        if self.hubBtnSrcWorkbench then
            local isBench = t:isSourceEnabled("workbench")
            self.hubBtnSrcWorkbench.setLabel(isBench and "Workbench Storage: ON" or "Workbench Storage: OFF")
            self.hubBtnSrcWorkbench.setActive(isBench)
        end
        if self.hubBtnSrcBob then
            local isBob = t:isSourceEnabled("bob")
            self.hubBtnSrcBob.setLabel(isBob and "Beast of Burden (BoB): ON" or "Beast of Burden (BoB): OFF")
            self.hubBtnSrcBob.setActive(isBob)
        end
        if self.hubBtnLevelFilter then
            local modeId = t.levelFilterMode or (t.filterByLevel and "partial" or "all")
            local lbl = "Level: Can Start"
            for _, opt in ipairs(LEVEL_FILTER_MODES) do
                if opt.id == modeId then
                    lbl = opt.label
                    break
                end
            end
            self.hubBtnLevelFilter.setLabel(lbl)
            self.hubBtnLevelFilter.setActive(modeId ~= "all")
        end
    end
    if self.hubBtnSpots and self.overlay then
        local on = self.overlay.enabled
        self.hubBtnSpots.setLabel(on and "Overheads: ON" or "Overheads: OFF")
        self.hubBtnSpots.setActive(on)
    end
    if self.hubBtnOverheadCompact and self.overlay then
        local cOn = (self.overlay.overheadCompact == true)
        self.hubBtnOverheadCompact.setLabel(cOn and "Compact Overheads: ON" or "Compact Overheads: OFF")
        self.hubBtnOverheadCompact.setActive(cOn)
    end
    if self.hubBtnPrioritiseCaches then
        local cOnly = (self.prioritiseCaches ~= false)
        local modeId = cOnly and "caches" or "both"
        local lbl = LOCATE_MATS_MODES[1].label
        for _, opt in ipairs(LOCATE_MATS_MODES) do
            if opt.id == modeId then
                lbl = opt.label
                break
            end
        end
        self.hubBtnPrioritiseCaches.setLabel(lbl)
        self.hubBtnPrioritiseCaches.setActive(cOnly)
    end
    if self.hubBtnItemHighlights and self.overlay then
        local hlOn = (self.overlay.itemHighlightsEnabled ~= false)
        self.hubBtnItemHighlights.setLabel(hlOn and "Item Highlights: ON" or "Item Highlights: OFF")
        self.hubBtnItemHighlights.setActive(hlOn)
    end
    if self.hubBtnLocateWindow then
        local lwOn = (self.locateWindowEnabled ~= false)
        self.hubBtnLocateWindow.setLabel(lwOn and "Locate Window: ON" or "Locate Window: OFF")
        self.hubBtnLocateWindow.setActive(lwOn)
    end
    if self.hubBtnGuidance and self.overlay then
        local gOn = (self.overlay.guidanceEnabled ~= false)
        self.hubBtnGuidance.setLabel(gOn and "World Guidance: ON" or "World Guidance: OFF")
        self.hubBtnGuidance.setActive(gOn)
    end
    if self.hubSliderOverheadSize and self.hubSliderOverheadSize.sync then
        self.hubSliderOverheadSize.sync()
    end
    if self.hubSliderOverheadBgOpacity and self.hubSliderOverheadBgOpacity.sync then
        self.hubSliderOverheadBgOpacity.sync()
    end
    if self.hubSliderOverheadTextOpacity and self.hubSliderOverheadTextOpacity.sync then
        self.hubSliderOverheadTextOpacity.sync()
    end
    if self.hubSliderGuidanceOpacity and self.hubSliderGuidanceOpacity.sync then
        self.hubSliderGuidanceOpacity.sync()
    end
    local function syncHotkeyBtn(btn, which)
        if not btn then return end
        local cfg = HOTKEY_CONFIG[which]
        if self._capturingHotkey == which then
            btn.setLabel(string.format("%s: Press Key Combo...", cfg.label))
            btn.setActive(true)
        else
            local specStr = self:getHotkeyId(which)
            btn.setLabel(string.format("%s: %s", cfg.label, formatHotkeySpec(specStr)))
            btn.setActive(specStr ~= "off")
        end
    end
    syncHotkeyBtn(self.hubBtnHotkeyWindow, "window")
    syncHotkeyBtn(self.hubBtnHotkeyOverheads, "overheads")
    syncHotkeyBtn(self.hubBtnHotkeyGuidance, "guidance")
    syncHotkeyBtn(self.hubBtnHotkeyLocateWindow, "locateWindow")
    if self.hubScrollView and self.hubScrollView.Refresh then
        self.hubScrollView:Refresh()
    end
end

-- ============================================================================
-- Data Refresh & Table Population
-- ============================================================================

function Window:updateSummaryCard(isColTab, isArtTab, res, mode, totalCols, completedCols, targetedCols, readyCols, chronoteTotal, syncStatus, syncedCount, totalCount)
    -- 1. Prominent In-UI Unsynced Notice Banner
    if self.syncNotice then
        if isColTab then
            if (totalCount or 0) > 0 and (syncedCount or 0) == 0 then
                self.syncNotice.update(
                    true,
                    "red",
                    string.format("COLLECTORS NOT SYNCED (0 / %d)", totalCount),
                    "Carry or equip your Archaeology Journal, or walk near the Guild Noticeboard to sync all collectors automatically."
                )
            elseif (totalCount or 0) > 0 and (syncedCount or 0) < totalCount then
                self.syncNotice.update(
                    true,
                    "amber",
                    string.format("%d OF %d COLLECTORS UNSYNCED", totalCount - syncedCount, totalCount),
                    "Carry your Archaeology Journal or walk near the Guild Noticeboard to sync remaining collectors automatically."
                )
            else
                self.syncNotice.update(false)
            end
        else
            local needStor = syncStatus and syncStatus.storage and syncStatus.storage.enabled
                and not syncStatus.storage.synced and not syncStatus.storage.cached
            local needBank = syncStatus and syncStatus.bank and syncStatus.bank.enabled
                and not syncStatus.bank.synced and not syncStatus.bank.cached
            if needStor and needBank then
                self.syncNotice.update(
                    true,
                    "red",
                    "MATERIAL STORAGE & BANK NOT SYNCED",
                    "Open Material Storage (or via Archaeology Journal) and your Bank in-game so stored items are included."
                )
            elseif needStor then
                self.syncNotice.update(
                    true,
                    "red",
                    "MATERIAL STORAGE NOT SYNCED",
                    "Open Material Storage (or check 'Material storage' in your Archaeology Journal) to include stored materials."
                )
            elseif needBank then
                self.syncNotice.update(
                    true,
                    "red",
                    "BANK NOT SYNCED",
                    "Open your Bank in-game so banked artefacts and materials are included in calculations."
                )
            else
                self.syncNotice.update(false)
            end
        end
    end

    -- 2. KPI Stat Tiles + Page Description Strip
    if isColTab then
        local doneCol = (completedCols == totalCols and totalCols > 0) and Theme.COL_GREEN or Theme.COL_GOLD
        local trackCol = (targetedCols > 0) and Theme.COL_GOLD or Theme.COL_MUTED
        local readyCol = (readyCols > 0) and Theme.COL_GREEN or Theme.COL_MUTED
        local chronoVal = (targetedCols > 0 and (chronoteTotal or 0) > 0) and ("+" .. Utils.formatInt(chronoteTotal)) or "0"
        local chronoCol = ((chronoteTotal or 0) > 0) and Theme.COL_GOLD or Theme.COL_MUTED

        self.statTiles[1].setData("COMPLETED", string.format("%d / %d", completedCols, totalCols), doneCol, doneCol)
        self.statTiles[2].setData("TRACKED", tostring(targetedCols), trackCol, trackCol)
        self.statTiles[3].setData("READY", tostring(readyCols), readyCol, readyCol)
        self.statTiles[4].setData("CHRONOTES LEFT", chronoVal, chronoCol, chronoCol)

        if readyCols > 0 then
            self.pageDescStrip.setContent(
                string.format(
                    "%d %scollection(s) have all artefacts restored and ready to hand in.",
                    readyCols,
                    (targetedCols > 0) and "tracked " or ""
                ),
                Theme.COL_GREEN,
                Theme.COL_GREEN
            )
        else
            self.pageDescStrip.setContent(
                "Check 'Track' on collections you want to complete to automatically include their missing artefacts & materials.",
                Theme.COL_CREAM,
                Theme.COL_GOLD
            )
        end
    elseif isArtTab then
        local waitingToRestore = res.totalArtefacts or 0
        local readyRestored = res.readyRestoredArtefacts or 0
        local readyToRepairNow = res.restorableArtefacts or 0
        local totalInc = waitingToRestore + readyRestored
        local totalReady = readyToRepairNow + readyRestored

        local readyCol = (totalInc > 0 and totalReady == totalInc) and Theme.COL_GREEN
            or ((totalReady > 0) and Theme.COL_GOLD or Theme.COL_MUTED)
        local xpVal = Utils.formatInt(res.totalXp or 0) .. " XP"
        local xpCol = ((res.totalXp or 0) > 0) and Theme.COL_CREAM or Theme.COL_MUTED

        self.statTiles[1].setData("READY", string.format("%d / %d", totalReady, totalInc), readyCol, readyCol)
        self.statTiles[2].setData("RESTORE XP", xpVal, xpCol, xpCol)

        if #self.currentArtefacts == 0 then
            self.pageDescStrip.setContent(
                "No damaged artefacts in Backpack/Bank or Tracked Collections. Track a collection or carry damaged artefacts.",
                Theme.COL_MUTED,
                Theme.COL_MUTED
            )
        elseif totalInc == 0 then
            self.pageDescStrip.setContent(
                "All artefacts are set to 0. Click '+' on any row or change 'Dupes' above to include artefacts in your plan.",
                Theme.COL_AMBER,
                Theme.COL_AMBER
            )
        else
            self.pageDescStrip.setContent(
                "Adjust 'Include' quantities (+/-) below to choose which damaged artefacts to calculate restoration materials for.",
                Theme.COL_CREAM,
                Theme.COL_GOLD
            )
        end
    else
        local reqTypes = res.distinctMaterialsRequired or 0
        local shortTypes = res.distinctMaterialsShort or 0
        local readyTypes = math.max(0, reqTypes - shortTypes)
        local totalShort = res.totalMaterialsShort or 0

        local readyCol = (reqTypes > 0 and shortTypes == 0) and Theme.COL_GREEN
            or ((reqTypes > 0) and Theme.COL_GOLD or Theme.COL_MUTED)
        local missCol = (totalShort == 0) and ((reqTypes > 0) and Theme.COL_GREEN or Theme.COL_MUTED) or Theme.COL_RED

        self.statTiles[1].setData("READY", string.format("%d / %d", readyTypes, reqTypes), readyCol, readyCol)
        self.statTiles[2].setData("MISSING MATS", Utils.formatInt(totalShort), missCol, missCol)

        if (res.totalArtefacts or 0) == 0 then
            self.pageDescStrip.setContent(
                "No active artefacts selected. Track a collection or include damaged artefacts to calculate required materials.",
                Theme.COL_MUTED,
                Theme.COL_MUTED
            )
        elseif shortTypes == 0 then
            self.pageDescStrip.setContent(
                string.format("All %d required material types are ready to restore your %d selected artefact(s)!", reqTypes, res.totalArtefacts),
                Theme.COL_GREEN,
                Theme.COL_GREEN
            )
        else
            self.pageDescStrip.setContent(
                "Materials needed to restore your included artefacts and tracked collections. Hover any row for cache locations.",
                Theme.COL_CREAM,
                Theme.COL_GOLD
            )
        end
    end
end

function Window:populateCollectionRows(colList)
    local totalCount = #colList
    self.visibleColRowCount = totalCount
    if not self.collectionsTableLayer then return end

    if self._lastColLayerCount ~= totalCount then
        self._lastColLayerCount = totalCount
        self.collectionsTableLayer:SetSize(0, 26 + (totalCount * Theme.ROW_HEIGHT), 1.0, 0)
    end

    local firstIdx, slotCount = self:computeViewportWindow(totalCount)
    self._lastColFirstIdx = firstIdx
    local maxTouchSlot = math.max(slotCount, self._prevColSlotCount or 0)
    self._prevColSlotCount = slotCount

    self._inVirtualPopulate = true
    for slotIdx = 1, maxTouchSlot do
        local dataIdx = firstIdx + slotIdx - 1
        local rowUI = self.collectionRows[slotIdx] or (slotIdx <= slotCount and self:ensureCollectionRow(slotIdx))
        if rowUI then
            if slotIdx <= slotCount and dataIdx <= totalCount then
                local item = colList[dataIdx]
                local col = item.data
                local prog = item.progress

                rowUI._hasItem = true
                rowUI.setRowY(24 + (dataIdx - 1) * Theme.ROW_HEIGHT)
                rowUI.setRowHidden(false)
                rowUI.setTargetState(prog.isTargeted)

                local playerLvl = self.tracker and self.tracker:getPlayerArchLevel() or 120
                local canCompleteByLvl = ((col.level or 1) <= playerLvl)

                if prog.isTargeted then
                    rowUI.bg.colour = Theme.COL_BG_TRACKED
                    rowUI.accentBar.colour = Theme.COL_GOLD
                    rowUI.accentBar.hidden = false
                    rowUI.nameTxt.colour = Theme.COL_GOLD
                    rowUI.lvlTxt.colour = canCompleteByLvl and Theme.COL_GOLD or Theme.COL_RED
                elseif prog.isCompleted then
                    rowUI.bg.colour = Theme.COL_BG_DONE
                    rowUI.accentBar.colour = Theme.COL_GREEN
                    rowUI.accentBar.hidden = false
                    rowUI.nameTxt.colour = Theme.COL_GREEN
                    rowUI.lvlTxt.colour = Theme.COL_CREAM
                else
                    rowUI.bg.colour = (dataIdx % 2 == 1) and Theme.COL_BG_ROW or Theme.COL_BG_ALT
                    rowUI.accentBar.hidden = true
                    rowUI.nameTxt.colour = canCompleteByLvl and Theme.COL_WHITE or Theme.COL_CREAM
                    rowUI.lvlTxt.colour = canCompleteByLvl and Theme.COL_MUTED or Theme.COL_RED
                end

                rowUI.lvlTxt.content = tostring(col.level)
                rowUI.nameTxt.content = col.name

                local isTetra = string.find(string.lower(col.recurringReward or ""), "tetra", 1, true)
                    or string.find(string.lower(col.specialBenefit or ""), "tetra", 1, true)
                if col.benefitType == "relic" then
                    rowUI.rewardTxt.colour = Theme.COL_CYAN
                    local raw = (col.specialBenefit ~= "" and col.specialBenefit or col.oneTimeReward)
                    rowUI.rewardTxt.content = Utils.getShortReward(raw)
                elseif col.benefitType == "weapon" then
                    rowUI.rewardTxt.colour = Theme.COL_GOLD
                    local raw = (col.specialBenefit ~= "" and col.specialBenefit or col.oneTimeReward)
                    rowUI.rewardTxt.content = Utils.getShortReward(raw)
                elseif col.benefitType == "mystery" then
                    rowUI.rewardTxt.colour = Theme.COL_AMBER
                    local raw = (col.specialBenefit ~= "" and col.specialBenefit or col.oneTimeReward)
                    rowUI.rewardTxt.content = Utils.getShortReward(raw)
                elseif isTetra or col.benefitType == "tetra" then
                    rowUI.rewardTxt.colour = Theme.COL_CREAM
                    rowUI.rewardTxt.content = "Tetracompass piece"
                else
                    rowUI.rewardTxt.colour = Theme.COL_MUTED
                    local raw = (col.specialBenefit ~= "" and col.specialBenefit)
                        or (col.chronotes ~= "" and col.chronotes)
                        or (col.oneTimeReward ~= "" and col.oneTimeReward)
                        or col.recurringReward
                    rowUI.rewardTxt.content = Utils.getShortReward(raw)
                end

                local isTargeted = prog.isTargeted
                local targetCount = (prog.targetCount and prog.targetCount > 0) and prog.targetCount or (prog.effectiveTarget or 1)
                if rowUI.targetTxt then
                    rowUI.targetTxt.content = tostring(targetCount)
                    rowUI.targetTxt.colour = isTargeted and Theme.COL_GOLD or Theme.COL_MUTED
                end


                if prog.targetCount and prog.targetCount > 1 then
                    local sets = prog.setsReady or 0
                    local target = prog.targetCount
                    if prog.isReady or sets >= target then
                        rowUI.readyTxt.colour = Theme.COL_GREEN
                        rowUI.readyTxt.content = string.format("%d / %d", sets, target)
                    elseif sets > 0 then
                        rowUI.readyTxt.colour = Theme.COL_GOLD
                        rowUI.readyTxt.content = string.format("%d / %d", sets, target)
                    else
                        rowUI.readyTxt.colour = Theme.COL_MUTED
                        rowUI.readyTxt.content = string.format("0 / %d", target)
                    end
                else
                    local have = prog.haveCount or (prog.readyCount + (prog.damagedCount or 0))
                    local total = prog.totalCount or 0
                    if prog.isReady then
                        rowUI.readyTxt.colour = Theme.COL_GREEN
                        rowUI.readyTxt.content = string.format("%d / %d", total, total)
                    elseif have == total and total > 0 then
                        rowUI.readyTxt.colour = Theme.COL_GOLD
                        rowUI.readyTxt.content = string.format("%d / %d", have, total)
                    elseif have > 0 then
                        rowUI.readyTxt.colour = (prog.readyCount > 0) and Theme.COL_CREAM or Theme.COL_AMBER
                        rowUI.readyTxt.content = string.format("%d / %d", have, total)
                    else
                        rowUI.readyTxt.colour = Theme.COL_MUTED
                        rowUI.readyTxt.content = string.format("0 / %d", total)
                    end
                end
            else
                rowUI._hasItem = false
                rowUI.setRowHidden(true)
            end
        end
    end
    self._inVirtualPopulate = false
end

function Window:populateArtefactRows(artList)
    local totalCount = #artList
    self.visibleArtRowCount = totalCount
    if not self.artefactTableLayer then return end

    if self._lastArtLayerCount ~= totalCount then
        self._lastArtLayerCount = totalCount
        self.artefactTableLayer:SetSize(0, 26 + (totalCount * Theme.ROW_HEIGHT), 1.0, 0)
    end

    local firstIdx, slotCount = self:computeViewportWindow(totalCount)
    self._lastArtFirstIdx = firstIdx
    local maxTouchSlot = math.max(slotCount, self._prevArtSlotCount or 0)
    self._prevArtSlotCount = slotCount

    self._inVirtualPopulate = true
    for slotIdx = 1, maxTouchSlot do
        local dataIdx = firstIdx + slotIdx - 1
        local item = (slotIdx <= slotCount) and artList[dataIdx] or nil
        local rowUI = self.artefactRows[slotIdx] or (item and self:ensureArtefactRow(slotIdx))

        if item and rowUI then
            rowUI._hasItem = true
            rowUI.setRowY(24 + (dataIdx - 1) * Theme.ROW_HEIGHT)
            rowUI.bg.colour = (dataIdx % 2 == 1) and Theme.COL_BG_ROW or Theme.COL_BG_ALT
            Theme.bindItemSprite(rowUI.icon, item.artefact and (item.artefact.restoredId or item.artefact.id), 1)

            rowUI.bg.hidden = false
            rowUI.nameTxt.hidden = false
            rowUI.lvlTxt.hidden = false
            rowUI.locTxt.hidden = (self._artLocVisible == false)
            local canLoc = canLocateArtefact(item.artefact)
            rowUI._canLocate = canLoc
            if rowUI.locateIcon then
                rowUI.locateIcon.setHidden((self._artLocVisible == false) or (not canLoc))
                rowUI.locateIcon.setActive(canLoc and self._activeLocateKey ~= nil and self._activeLocateKey == (item.artefact and item.artefact.name))
                rowUI.locateIcon.setHovered(canLoc and self._hoveredOnLocateBtn == true and self._hoveredTableTab == "artefacts" and self._hoveredTableRow == dataIdx)
            end
            rowUI.ownedTxt.hidden = false
            rowUI.minusBg.hidden = false
            if rowUI.minusTxt then rowUI.minusTxt.hidden = false end
            rowUI.qtyTxt.hidden = false
            rowUI.plusBg.hidden = false
            if rowUI.plusTxt then rowUI.plusTxt.hidden = false end
            rowUI.statusTxt.hidden = false

            rowUI.nameTxt.content = item.artefact.name
            rowUI.lvlTxt.content = tostring(item.artefact.level or 1)
            rowUI.locTxt.content = item.artefact.location or "Archaeology"
            rowUI.locTxt.colour = Theme.COL_MUTED

            local inBag = item.inBag or 0
            local inBank = item.inBank or 0
            local inBench = item.inBench or 0
            local inBob = item.inBob or 0
            local ownedDamaged = item.ownedDamaged or (inBag + inBank + inBench + inBob)
            local bagRestored = item.bagRestored or 0
            local bankRestored = item.bankRestored or 0
            local totalRestored = bagRestored + bankRestored
            local locTag = ""
            if totalRestored > 0 then
                if bagRestored > 0 then
                    locTag = " (Bag)"
                elseif bankRestored > 0 then
                    locTag = " (Bank)"
                end
            elseif ownedDamaged > 0 then
                local locs = (inBag > 0 and 1 or 0) + (inBob > 0 and 1 or 0) + (inBench > 0 and 1 or 0) + (inBank > 0 and 1 or 0)
                if locs > 1 then
                    locTag = " (Multi)"
                elseif inBag > 0 then
                    locTag = " (Bag)"
                elseif inBob > 0 then
                    locTag = " (BoB)"
                elseif inBench > 0 then
                    locTag = " (Bench)"
                elseif inBank > 0 then
                    locTag = " (Bank)"
                end
            end
            rowUI.ownedTxt.content = string.format("%d / %d%s", ownedDamaged, totalRestored, locTag)
            if totalRestored > 0 then
                rowUI.ownedTxt.colour = Theme.COL_GREEN
            elseif ownedDamaged > 0 then
                rowUI.ownedTxt.colour = Theme.COL_WHITE
            else
                rowUI.ownedTxt.colour = Theme.COL_MUTED
            end
            rowUI.qtyTxt.content = tostring(item.effectiveCount)

            local playerLvl = (self.tracker and self.tracker.getPlayerArchLevel and self.tracker:getPlayerArchLevel()) or 120
            local artLvl = (item.artefact and item.artefact.level) or 1
            local artLocked = (artLvl > playerLvl)

            if item.excluded or item.effectiveCount == 0 then
                rowUI.qtyTxt.colour = Theme.COL_MUTED
                if item.isSubmitted then
                    rowUI.statusTxt.content = "Submitted"
                    rowUI.statusTxt.colour = Theme.COL_GREEN
                    rowUI.nameTxt.colour = Theme.COL_GREEN
                    rowUI.lvlTxt.colour = Theme.COL_GREEN
                elseif (item.ownedRestored or 0) > 0 then
                    rowUI.statusTxt.content = "Ready (Restored)"
                    rowUI.statusTxt.colour = Theme.COL_GREEN
                    rowUI.nameTxt.colour = Theme.COL_GREEN
                    rowUI.lvlTxt.colour = Theme.COL_GREEN
                elseif item.maxPossibleNow >= 1 then
                    rowUI.statusTxt.content = "0 (Can Repair)"
                    rowUI.statusTxt.colour = Theme.COL_MUTED
                    rowUI.nameTxt.colour = Theme.COL_MUTED
                    rowUI.lvlTxt.colour = Theme.COL_MUTED
                else
                    rowUI.statusTxt.content = "Excluded"
                    rowUI.statusTxt.colour = Theme.COL_MUTED
                    rowUI.nameTxt.colour = Theme.COL_MUTED
                    rowUI.lvlTxt.colour = Theme.COL_MUTED
                end
            else
                rowUI.qtyTxt.colour = Theme.COL_WHITE
                local toRestore = (item.toRestoreCount ~= nil) and item.toRestoreCount or item.effectiveCount
                local restoredUsed = math.max(0, item.effectiveCount - toRestore)
                local readyNow = math.min(item.effectiveCount, restoredUsed + math.min(item.maxPossibleNow or 0, toRestore))
                if toRestore == 0 then
                    rowUI.statusTxt.content = "Ready (Restored)"
                    rowUI.nameTxt.colour = Theme.COL_GREEN
                    rowUI.lvlTxt.colour = Theme.COL_GREEN
                    rowUI.statusTxt.colour = Theme.COL_GREEN
                else
                    if readyNow >= item.effectiveCount then
                        rowUI.statusTxt.content = string.format("%d/%d Ready", readyNow, item.effectiveCount)
                        rowUI.nameTxt.colour = Theme.COL_GREEN
                        rowUI.lvlTxt.colour = Theme.COL_GREEN
                        rowUI.statusTxt.colour = Theme.COL_GREEN
                    elseif (restoredUsed + ownedDamaged) < item.effectiveCount then
                        rowUI.nameTxt.colour = Theme.COL_WHITE
                        if artLocked then
                            rowUI.lvlTxt.colour = Theme.COL_RED
                            rowUI.statusTxt.content = (readyNow > 0)
                                and string.format("%d/%d (Need Lv %d)", readyNow, item.effectiveCount, artLvl)
                                or string.format("Need Lv %d", artLvl)
                        else
                            rowUI.lvlTxt.colour = Theme.COL_CREAM
                            rowUI.statusTxt.content = string.format("%d/%d Ready", readyNow, item.effectiveCount)
                        end
                        rowUI.statusTxt.colour = Theme.COL_RED
                    else
                        rowUI.statusTxt.content = string.format("%d/%d Ready", readyNow, item.effectiveCount)
                        rowUI.nameTxt.colour = Theme.COL_WHITE
                        rowUI.lvlTxt.colour = Theme.COL_CREAM
                        rowUI.statusTxt.colour = Theme.COL_AMBER
                    end
                end
            end
            item.statusText = rowUI.statusTxt.content
        elseif rowUI then
            rowUI._hasItem = false
            if rowUI.icon then rowUI.icon.hidden = true end
            rowUI.bg.hidden = true
            rowUI.nameTxt.hidden = true
            rowUI.lvlTxt.hidden = true
            rowUI.locTxt.hidden = true
            if rowUI.locateIcon then rowUI.locateIcon.setHidden(true) end
            rowUI.ownedTxt.hidden = true
            rowUI.minusBg.hidden = true
            if rowUI.minusTxt then rowUI.minusTxt.hidden = true end
            rowUI.qtyTxt.hidden = true
            rowUI.plusBg.hidden = true
            if rowUI.plusTxt then rowUI.plusTxt.hidden = true end
            rowUI.statusTxt.hidden = true
        end
    end
    self._inVirtualPopulate = false
end

function Window:populateMaterialRows(matList)
    local totalCount = #matList
    self.visibleRowCount = totalCount
    if not self.tableLayer then return end

    if self._lastMatLayerCount ~= totalCount then
        self._lastMatLayerCount = totalCount
        self.tableLayer:SetSize(0, 26 + (totalCount * Theme.ROW_HEIGHT), 1.0, 0)
    end

    local firstIdx, slotCount = self:computeViewportWindow(totalCount)
    self._lastMatFirstIdx = firstIdx
    local maxTouchSlot = math.max(slotCount, self._prevMatSlotCount or 0)
    self._prevMatSlotCount = slotCount

    self._inVirtualPopulate = true
    for slotIdx = 1, maxTouchSlot do
        local dataIdx = firstIdx + slotIdx - 1
        local item = (slotIdx <= slotCount) and matList[dataIdx] or nil
        local rowUI = self.materialRows[slotIdx] or (item and self:ensureMaterialRow(slotIdx))

        if item and rowUI then
            rowUI._hasItem = true
            rowUI.setRowY(24 + (dataIdx - 1) * Theme.ROW_HEIGHT)
            rowUI.bg.colour = (dataIdx % 2 == 1) and Theme.COL_BG_ROW or Theme.COL_BG_ALT
            local mat = item.material
            Theme.bindItemSprite(rowUI.icon, mat and mat.id, 1)

            if mat and not mat._cachedLoc then
                mat._cachedLoc = (mat.caches and #mat.caches > 0) and table.concat(mat.caches, ", ") or "-"
            end

            rowUI.bg.hidden = false
            rowUI.nameTxt.hidden = false
            rowUI.lvlTxt.hidden = false
            rowUI.locTxt.hidden = false
            local canLoc = not (mat and mat.isArchMaterial == false)
            if rowUI.locateIcon then
                rowUI.locateIcon.setHidden(not canLoc)
                rowUI.locateIcon.setActive(canLoc and self._activeLocateKey ~= nil and self._activeLocateKey == item.name)
                rowUI.locateIcon.setHovered(canLoc and self._hoveredOnLocateBtn == true and self._hoveredTableTab == "materials" and self._hoveredTableRow == dataIdx)
            end
            local locX = canLoc and 235 or 209
            if rowUI.locX ~= locX then
                rowUI.locX = locX
                rowUI.locTxt:SetPos(locX, rowUI.rowY + 2, 0, 0)
            end
            rowUI.progTxt.hidden = false
            rowUI.statusTxt.hidden = false

            rowUI.nameTxt.content = item.name
            rowUI.lvlTxt.content = canLoc and tostring((mat and mat.level) or 1) or "-"
            rowUI.locTxt.content = canLoc and ((mat and mat._cachedLoc) or "-") or "Secondary"
            rowUI.progTxt.content = string.format("%s / %s", Utils.formatInt(item.owned), Utils.formatInt(item.required))

            if item.short > 0 then
                rowUI.statusTxt.content = Utils.formatInt(item.short)
                rowUI.nameTxt.colour = Theme.COL_WHITE
                rowUI.lvlTxt.colour = Theme.COL_CREAM
                rowUI.locTxt.colour = Theme.COL_MUTED
                rowUI.progTxt.colour = (item.owned > 0) and Theme.COL_AMBER or Theme.COL_RED
                rowUI.statusTxt.colour = (item.owned > 0) and Theme.COL_AMBER or Theme.COL_RED
            elseif item.needsWithdraw then
                local hasBank = (item.ownedBank or 0) > 0
                local hasBob  = (item.ownedBob or 0) > 0
                local srcLabel = (hasBank and hasBob and "Bank/BoB") or (hasBob and "In BoB") or "In Bank"
                rowUI.statusTxt.content = srcLabel
                rowUI.nameTxt.colour = Theme.COL_WHITE
                rowUI.lvlTxt.colour = Theme.COL_CREAM
                rowUI.locTxt.colour = Theme.COL_MUTED
                rowUI.progTxt.colour = Theme.COL_CYAN
                rowUI.statusTxt.colour = Theme.COL_CYAN
            else
                rowUI.statusTxt.content = "Ready"
                rowUI.nameTxt.colour = Theme.COL_GREEN
                rowUI.lvlTxt.colour = Theme.COL_GREEN
                rowUI.locTxt.colour = Theme.COL_MUTED
                rowUI.progTxt.colour = Theme.COL_GREEN
                rowUI.statusTxt.colour = Theme.COL_GREEN
            end
        elseif rowUI then
            rowUI._hasItem = false
            if rowUI.icon then rowUI.icon.hidden = true end
            rowUI.bg.hidden = true
            rowUI.nameTxt.hidden = true
            rowUI.lvlTxt.hidden = true
            rowUI.locTxt.hidden = true
            if rowUI.locateIcon then rowUI.locateIcon.setHidden(true) end
            rowUI.progTxt.hidden = true
            rowUI.statusTxt.hidden = true
        end
    end
    self._inVirtualPopulate = false
end

function Window:refresh()
    if not self.mounted and not self:tryMount() then
        return
    end
    self:ensureActiveTabBuilt()

    local t = self.tracker
    local res = t.lastResult or t:recalculate()
    self:syncLocateTargetFromDB()
    self:checkAutoClearLocate(res)
    self:updateLocateWindow()
    local mode = t:getSourceMode()

    local artList = res.artefacts or {}
    local matList = res.filteredMaterials or {}
    self.currentArtefacts = artList
    self.currentMaterials = matList

    if self.win and self.win.SetTitle then
        self.win:SetTitle("Archaeology Assistant")
    end

    local isColTab = (self.activeTab == "collections")
    local isArtTab = (self.activeTab == "artefacts")
    local isMatTab = (self.activeTab == "materials")

    local colFilterMode = COL_FILTER_MODES[self.colFilterIndex] and COL_FILTER_MODES[self.colFilterIndex].id or "all"
    local colList, totalCols, completedCols, targetedCols, readyCols = t:getCollectionsForDisplay(colFilterMode)

    -- Apply Search Filtering per Tab
    local colQuery = string.lower(Utils.trim(self.colSearchQuery or ""))
    if colQuery ~= "" then
        local filteredCols = {}
        for _, item in ipairs(colList) do
            local matched = false
            local d = item.data
            if d then
                if d.name and string.find(string.lower(d.name), colQuery, 1, true) then
                    matched = true
                elseif d.collector and string.find(string.lower(d.collector), colQuery, 1, true) then
                    matched = true
                elseif d.specialBenefit and string.find(string.lower(d.specialBenefit), colQuery, 1, true) then
                    matched = true
                elseif d.oneTimeReward and string.find(string.lower(d.oneTimeReward), colQuery, 1, true) then
                    matched = true
                elseif d.recurringReward and string.find(string.lower(d.recurringReward), colQuery, 1, true) then
                    matched = true
                elseif d.artefacts then
                    for _, artName in ipairs(d.artefacts) do
                        if string.find(string.lower(artName), colQuery, 1, true) then
                            matched = true
                            break
                        end
                    end
                end
            end
            if matched then
                table.insert(filteredCols, item)
            end
        end
        colList = filteredCols
    end

    local artQuery = string.lower(Utils.trim(self.artSearchQuery or ""))
    if artQuery ~= "" then
        local filteredArts = {}
        for _, item in ipairs(artList) do
            local matched = false
            local a = item.artefact
            if a then
                if a.name and string.find(string.lower(a.name), artQuery, 1, true) then
                    matched = true
                elseif a.damagedName and string.find(string.lower(a.damagedName), artQuery, 1, true) then
                    matched = true
                elseif a.location and string.find(string.lower(a.location), artQuery, 1, true) then
                    matched = true
                elseif tostring(a.level or "") == artQuery then
                    matched = true
                end
            end
            if matched then
                table.insert(filteredArts, item)
            end
        end
        artList = filteredArts
    end

    local artStatusMode = ART_STATUS_FILTERS[self.artStatusFilterIndex] and ART_STATUS_FILTERS[self.artStatusFilterIndex].id or "all"
    if artStatusMode ~= "all" then
        local statusFiltered = {}
        for _, item in ipairs(artList) do
            if matchesArtefactStatusFilter(item, artStatusMode) then
                table.insert(statusFiltered, item)
            end
        end
        artList = statusFiltered
    end

    local matQuery = string.lower(Utils.trim(self.matSearchQuery or ""))
    if matQuery ~= "" then
        local filteredMats = {}
        for _, item in ipairs(matList) do
            local matched = false
            local m = item.material
            if m then
                if m.name and string.find(string.lower(m.name), matQuery, 1, true) then
                    matched = true
                elseif m.caches then
                    for _, cName in ipairs(m.caches) do
                        if string.find(string.lower(cName), matQuery, 1, true) then
                            matched = true
                            break
                        end
                    end
                end
            end
            if matched then
                table.insert(filteredMats, item)
            end
        end
        matList = filteredMats
    end

    self.currentCollections = colList
    self.currentArtefacts = artList
    self.currentMaterials = matList

    local chronoteTotal = (t.getTargetedChronotesTotal and t:getTargetedChronotesTotal()) or 0
    self.btnTabCollections.setLabel(string.format("Collections (%d)", #colList))
    self.btnTabCollections.setActive(isColTab)
    self.btnTabArtefacts.setLabel(string.format("Artefacts (%d)", #artList))
    self.btnTabArtefacts.setActive(isArtTab)
    self.btnTabMaterials.setLabel(string.format("Materials (%d)", #matList))
    self.btnTabMaterials.setActive(isMatTab)

    local isColEmpty = (#colList == 0)
    local isArtEmpty = (#artList == 0)
    local isMatEmpty = (#matList == 0)

    if self.collectionsTableLayer then
        self.collectionsTableLayer.hidden = (not isColTab) or isColEmpty
    end
    if self.artefactTableLayer then
        self.artefactTableLayer.hidden    = (not isArtTab) or isArtEmpty
    end
    if self.tableLayer then
        self.tableLayer.hidden            = (not isMatTab) or isMatEmpty
    end

    local isCurrentEmpty = (isColTab and isColEmpty) or (isArtTab and isArtEmpty) or (isMatTab and isMatEmpty)
    if self.emptyTableNotice then
        self.emptyTableNotice.setHidden(not isCurrentEmpty)
        if isCurrentEmpty then
            local emptyMsg = ""
            if isColTab then
                if colQuery ~= "" then
                    emptyMsg = string.format("No collections found matching '%s'.", self.colSearchQuery)
                else
                    emptyMsg = "No collections found matching current filter."
                end
            elseif isArtTab then
                if artQuery ~= "" then
                    emptyMsg = string.format("No artefacts found matching '%s'.", self.artSearchQuery)
                else
                    emptyMsg = "No damaged artefacts in Backpack, Bank, or Tracked Collections."
                end
            else
                if matQuery ~= "" then
                    emptyMsg = string.format("No materials found matching '%s'.", self.matSearchQuery)
                else
                    emptyMsg = "No materials needed. Track a collection or include artefacts to calculate requirements."
                end
            end
            local col = (self:getActiveSearchQuery() ~= "") and Theme.COL_AMBER or Theme.COL_MUTED
            self.emptyTableNotice.setMessage(emptyMsg, col)
        end
    end

    self.btnSource.setLabel(mode.shortLabel)
    if self.btnColFilter then
        self.btnColFilter.setLabel(COL_FILTER_MODES[self.colFilterIndex].label or "Show: All")
    end
    if self.btnTargetMax then
        self.btnTargetMax.setHidden(not isColTab)
    end
    if self.btnClearTargets then
        self.btnClearTargets.setHidden(not isColTab)
        self.btnClearTargets.setLabel(targetedCols > 0 and string.format("Clear (%d)", targetedCols) or "Clear")
        self.btnClearTargets.setActive(targetedCols > 0)
    end
    if self.colHReward then
        self.colHReward.content = "Reward"
    end
    if self.btnArtFilter then
        self.btnArtFilter.setLabel(t:getArtefactFilterLabel() or "Show: All")
    end
    if self.btnArtStatus then
        local statusMode = ART_STATUS_FILTERS[self.artStatusFilterIndex] or ART_STATUS_FILTERS[1]
        self.btnArtStatus.setLabel(statusMode.label or "Status: All")
        self.btnArtStatus.setHidden(not isArtTab)
    end
    if self.btnDupes then
        self.btnDupes.setLabel(t:getDuplicatesLabel() or "Dupes: All")
    end
    local matFilterMode = t.matFilter or (t.shortOnly and "short" or "all")
    local matFilterLabel = "Show: All"
    for _, opt in ipairs(MAT_FILTER_MODES) do
        if opt.id == matFilterMode then
            matFilterLabel = opt.label
            break
        end
    end
    self.btnFilter.setLabel(matFilterLabel)
    if self.btnSpots and self.overlay then
        self.btnSpots.setLabel(self.overlay.enabled and "Spots: On" or "Spots: Off")
        self.btnSpots.setActive(self.overlay.enabled)
    end

    -- Update Sync Badges
    local syncStatus = t:getSyncStatus()
    local function getBadgeState(s)
        if not s.enabled then return "ignored" end
        if s.synced then return "synced" end
        if s.cached then return "cached" end
        return "missing"
    end
    if self.badgeWorkbench then
        self.badgeWorkbench.setState(getBadgeState(syncStatus.workbench))
        self.badgeWorkbench.setIcon(Theme.WORKBENCH_ICON_OBJ_ID)
    end
    if self.badgeStorage then
        self.badgeStorage.setState(getBadgeState(syncStatus.storage))
        self.badgeStorage.setIcon(Theme.STORAGE_ICON_OBJ_ID)
    end
    if self.badgeBank then
        self.badgeBank.setState(getBadgeState(syncStatus.bank))
        self.badgeBank.setIcon(Theme.BANK_ICON_OBJ_ID)
    end
    local syncedCount, totalCount, liveCount = 0, 0, 0
    if t.getCollectorSyncStatuses then
        _, syncedCount, totalCount, liveCount = t:getCollectorSyncStatuses()
    end
    if self.badgeBoard and self.badgeBoard.setStatus then
        self.badgeBoard.setStatus(syncedCount, totalCount, liveCount)
    end
    if self.pageDescStrip and self.pageDescStrip.root then
        self.pageDescStrip.root.hidden = false
    end

    self:updateSummaryCard(isColTab, isArtTab, res, mode, totalCols, completedCols, targetedCols, readyCols, chronoteTotal, syncStatus, syncedCount, totalCount)
    self.visibleColRowCount = #colList
    self.visibleArtRowCount = #artList
    self.visibleRowCount = #matList
    if isColTab and self.collectionsTableLayer then
        self:populateCollectionRows(colList)
    elseif isArtTab and self.artefactTableLayer then
        self:populateArtefactRows(artList)
    elseif isMatTab and self.tableLayer then
        self:populateMaterialRows(matList)
    end

    self:updateToolbarLayout(true)
    self:refreshHub()
    if self.overlay and self.overlay.triggerScan then
        pcall(function() self.overlay:triggerScan() end)
    end
end

function Window:shutdown()
    self:unloadTabLayer("collections")
    self:unloadTabLayer("artefacts")
    self:unloadTabLayer("materials")
    if self.hubScrollView and self.hubScrollView.Destroy then
        pcall(function() self.hubScrollView:Destroy() end)
        self.hubScrollView = nil
    end
    if Event and Event.ContentLayerReady and Event.ContentLayerReady.Unsubscribe then
        pcall(function() Event.ContentLayerReady.Unsubscribe(HUB_EVENT_ID) end)
    end
    if Event and Event.Logic and Event.Logic.Unsubscribe then
        pcall(function() Event.Logic.Unsubscribe(MOUNT_EVENT_ID) end)
    end
    if self.parent and self.parent.Unsubscribe and ui and ui.Hook and ui.Hook.ONRESIZE then
        pcall(function() self.parent:Unsubscribe(ui.Hook.ONRESIZE, RESIZE_EVENT_ID) end)
    end
    if self.hubParent and self.hubParent.Unsubscribe and ui and ui.Hook and ui.Hook.ONRESIZE then
        pcall(function() self.hubParent:Unsubscribe(ui.Hook.ONRESIZE, "arch_hub_resize") end)
    end
    if self.tooltip then
        pcall(function() self.tooltip:destroy() end)
        self.tooltip = nil
    end
    if self.locateWindow and self.locateWindow.destroy then
        pcall(function() self.locateWindow:destroy() end)
        self.locateWindow = nil
    end
    if self.overlay and self.overlay.destroy then
        pcall(function() self.overlay:destroy() end)
        self.overlay = nil
    end
    if self.searchField and self.searchField.Destroy then
        pcall(function() self.searchField:Destroy() end)
        self.searchField = nil
    end
    if self.win and self.win.Destroy then
        self.dropdownOverlay = nil
        pcall(function() self.win:Destroy() end)
        self.win = nil
    elseif self.dropdownOverlay and self.dropdownOverlay.root and self.dropdownOverlay.root.Destroy then
        pcall(function() self.dropdownOverlay.root:Destroy() end)
        self.dropdownOverlay = nil
    end
end

return Window
