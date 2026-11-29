-- ui/hub.lua
-- Ribbon Bar Plugin Hub settings panel: window toggle, hotkeys, inventory sources,
-- collections level filter, overhead settings, locate settings, and cache reset.

local Theme   = require("ui/theme")
local Widgets = require("ui/widgets")
local Hotkeys = require("ui/hotkeys")

local Hub = {}

local LEVEL_FILTER_MODES = {
    { id = "partial",  label = "Level: Can Start",    menuLabel = "Can Start",    tooltip = "Show collections where you have the level to gather at least one artefact (default)." },
    { id = "complete", label = "Level: Can Complete", menuLabel = "Can Complete", tooltip = "Show only collections where you meet the level to gather every artefact and finish." },
    { id = "all",      label = "Level: Show All",     menuLabel = "Show All",     tooltip = "Show all Archaeology collections regardless of your current Archaeology level." }
}

local LOCATE_MATS_MODES = {
    { id = "caches", label = "Locate Mats: Caches Only",        menuLabel = "Caches Only",        tooltip = "Guide only to Material Caches (100% gather chance) when locating a material." },
    { id = "both",   label = "Locate Mats: Caches + Hotspots",  menuLabel = "Caches + Hotspots",  tooltip = "Include excavation hotspots as well as Material Caches when locating a material." }
}


function Hub.populate(self, parent)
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
        local cfg = Hotkeys.CONFIG[which]
        local specStr = Hotkeys.getId(which)
        local btn = createHubButton(
            string.format("%s: %s", cfg.label, Hotkeys.formatSpec(specStr)),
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
        itemHlOn and "UI Highlights: ON" or "UI Highlights: OFF",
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

function Hub.refresh(self)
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
        self.hubBtnItemHighlights.setLabel(hlOn and "UI Highlights: ON" or "UI Highlights: OFF")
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
        local cfg = Hotkeys.CONFIG[which]
        if self._capturingHotkey == which then
            btn.setLabel(string.format("%s: Press Key Combo...", cfg.label))
            btn.setActive(true)
        else
            local specStr = Hotkeys.getId(which)
            btn.setLabel(string.format("%s: %s", cfg.label, Hotkeys.formatSpec(specStr)))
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

return Hub
