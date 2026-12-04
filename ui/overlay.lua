-- ui/overlay.lua
-- World entity spot highlighter and overhead deficit indicator for Archaeology materials and artefacts.
-- Highlights active Material Caches and Excavation Hotspots providing needed items,
-- displaying live deficit quantities directly above the spots in-game.

local Hotspots      = require("data/hotspots")
local Artefacts     = require("data/artefacts")
local Locations     = require("data/locations")
local Utils         = require("core/utils")
local DB            = require("core/db")
local NavMemory     = require("core/nav_memory")
local Theme         = require("ui/theme")
local ItemHighlight    = require("ui/item_highlight")
local SpotScanner      = require("core/spot_scanner")
local GuidanceRenderer = require("ui/guidance_renderer")

local Overlay = {}
Overlay.__index = Overlay

local MAX_INDICATORS          = 8
local MAX_SLOTS_PER_INDICATOR = 9
local SCAN_INTERVAL_TICKS     = 15 -- ~0.3-0.6s between background spot checks
local DEFAULT_PILL_W          = 110
local ROW_H                   = 22
local PILL_H                  = 30

local COL_GOLD    = Theme.COL_GOLD
local COL_CYAN    = Theme.COL_CYAN
local COL_BG_PILL = Theme.makeColour(0.06, 0.09, 0.14, 0.90)

local bestTierBySpotKey       = SpotScanner.bestTierBySpotKey
local getLocConfigSignature   = SpotScanner.getLocConfigSignature
local isExcavatableLoc        = SpotScanner.isExcavatableLoc
local getEntityCoordGrid      = SpotScanner.getEntityCoordGrid
local getEntityDisplayName    = SpotScanner.getEntityDisplayName
local classifyRawSpotName     = SpotScanner.classifyRawSpotName
local classifyFromConfigSig   = SpotScanner.classifyFromConfigSig
local getHotspotArtefactsMap  = SpotScanner.getHotspotArtefactsMap
local checkEntityValid        = SpotScanner.checkEntityValid
local isEntityAlive           = SpotScanner.isEntityAlive
local resolveParent           = SpotScanner.resolveParent
local getPlayerCoordGrid      = SpotScanner.getPlayerCoordGrid
local getPlayerExcavateState  = SpotScanner.getPlayerExcavateState
local queryNearbyLocations    = SpotScanner.queryNearbyLocations
local iterateEntities         = SpotScanner.iterateEntities
local computeDistSq           = SpotScanner.computeDistSq
local function projectToScreen(entity, coordGrid, height)
    if coordGrid then
        local ok, pos = pcall(ScreenConvert.CoordGridToScreen, coordGrid, height)
        if ok and pos then return pos end
    end
    if entity then
        local ok, pos = pcall(ScreenConvert.CoordGridToScreen, entity, height)
        if ok and pos then return pos end
        if ScreenConvert.CoordFineToScreen then
            local okF, posF = pcall(ScreenConvert.CoordFineToScreen, entity, height)
            if okF and posF then return posF end
        end
    end
    return nil
end

--- Measures string width in pixels using font metrics or character width fallback.
local function measureTextWidth(str, font, fallbackCharW)
    if not str or str == "" then return 0 end
    if (type(font) == "table" or type(font) == "userdata") and font.GetStringWidth then
        local ok, measured = pcall(function() return font:GetStringWidth(str, false) end)
        if ok and measured and measured > 0 then
            return measured
        end
    end
    return #str * (fallbackCharW or 8.5)
end

--- Creates a single pre-allocated indicator widget in the overlay pool.
local function createIndicatorWidget(root, fontQ)
    local node = ui.Layer.new(root)
    node.clickthrough = true
    node.hidden = true
    node:SetPos(0, 0)
    node:SetSize(0, 0, 1.0, 1.0)

    local pill = ui.Layer.new(node)
    pill.clickthrough = true
    pill:SetPos(0, 0)
    pill:SetSize(DEFAULT_PILL_W, PILL_H)

    local pillBorder = ui.Rectangle.new(pill)
    pillBorder.colour = COL_GOLD
    pillBorder.fill = false
    pillBorder.clickthrough = true
    pillBorder:SetPos(0, 0)
    pillBorder:SetSize(DEFAULT_PILL_W, PILL_H)

    local pillBg = ui.Rectangle.new(pill)
    pillBg.colour = COL_BG_PILL
    pillBg.fill = true
    pillBg.clickthrough = true
    pillBg:SetPos(1, 1)
    pillBg:SetSize(DEFAULT_PILL_W - 2, PILL_H - 2)

    local pinGroup = ui.Layer.new(node)
    pinGroup.clickthrough = true
    pinGroup:SetPos(0, 0)
    pinGroup:SetSize(0, 0, 1.0, 1.0)

    local function createPinBar(w)
        local bar = ui.Rectangle.new(pinGroup)
        bar.colour = COL_GOLD
        bar.fill = true
        bar.clickthrough = true
        bar:SetSize(w, 2)
        return bar
    end

    local p1 = createPinBar(12)
    local p2 = createPinBar(8)
    local p3 = createPinBar(4)
    local p4 = createPinBar(2)

    local slots = {}
    for s = 1, MAX_SLOTS_PER_INDICATOR do
        local icon = ui.Sprite.new(pill)
        icon.clickthrough = true
        icon:SetPos(0, 5)
        icon:SetSize(20, 20)
        icon.hidden = true
        if ui.ObjectQuantityDisplayMode then
            pcall(function() icon.associatedObjectQuantityMode = ui.ObjectQuantityDisplayMode.NEVER end)
        end

        local text = ui.Text.new(pill)
        text.font = fontQ
        text.colour = COL_GOLD
        text.maxLines = 1
        text.clickthrough = true
        text:SetPos(0, 6)
        text:SetSize(60, 18)
        text.hidden = true

        slots[s] = { icon = icon, text = text, currentObjId = nil }
    end

    return {
        root       = node,
        pill       = pill,
        pillBorder = pillBorder,
        pillBg     = pillBg,
        pinP1      = p1,
        pinP2      = p2,
        pinP3      = p3,
        pinP4      = p4,
        slots      = slots,
        lastPillW  = DEFAULT_PILL_W,
        lastPillH  = PILL_H,
    }
end

local function normalizeOverheadSize(val)
    if val == "compact" then return 80 end
    if val == "normal" then return 100 end
    if val == "large" then return 125 end
    local n = tonumber(val) or 100
    if n <= 3.0 then n = math.floor(n * 100 + 0.5) end
    n = math.max(50, math.min(150, math.floor(n + 0.5)))
    return n
end

local function normalizeOverheadOpacity(val, minPct)
    local floorPct = minPct or 0
    local n = tonumber(val) or 100
    if n > 0 and n <= 1.0 then n = math.floor(n * 100 + 0.5) end
    n = math.max(floorPct, math.min(100, math.floor(n + 0.5)))
    return n
end

function Overlay:getOverheadSizePreset()
    local pct = self.overheadSizePct or 100
    local scale = pct / 100.0
    local iconSize = math.max(10, math.floor(20 * scale + 0.5))
    local padX = math.max(4, math.floor(4 + 2 * scale + 0.5))
    local padY = math.max(2, math.floor(2 + 1.5 * scale + 0.5))
    local iconGap = math.max(3, math.floor(3 + 1 * scale + 0.5))
    local rowPad = math.max(2, math.floor(3.5 - 1.0 * scale + 0.5))
    local rowH = iconSize + rowPad
    local textH = (pct <= 85 and 15) or (pct >= 115 and 19) or 18
    local charW = (pct <= 85 and 6.9) or (pct >= 115 and 8.8) or 8.0
    return {
        pct      = pct,
        scale    = scale,
        rowH     = rowH,
        iconSize = iconSize,
        padX     = padX,
        padY     = padY,
        rightPad = padX,
        textGap  = padX + iconSize + iconGap,
        minW     = math.floor(105 * scale + 0.5),
        maxW     = math.floor(250 * scale + 0.5),
        textH    = textH,
        charW    = charW,
    }
end

function Overlay:invalidateWidgetLayouts()
    for _, widget in pairs(self.widgets or {}) do
        widget.lastRenderKey = nil
    end
end

function Overlay:setOverheadSize(pct)
    local nextPct = normalizeOverheadSize(pct)
    self.overheadSizePct = nextPct
    DB.set("arch_overhead_size", nextPct)
    self:invalidateWidgetLayouts()
    return nextPct
end

function Overlay:setOverheadBgOpacity(pct)
    local nextPct = normalizeOverheadOpacity(pct, 0)
    self.overheadBgOpacityPct = nextPct
    DB.set("arch_overhead_bg_opacity", nextPct)
    self:invalidateWidgetLayouts()
    return nextPct
end

function Overlay:setOverheadTextOpacity(pct)
    local nextPct = normalizeOverheadOpacity(pct, 20)
    self.overheadTextOpacityPct = nextPct
    DB.set("arch_overhead_text_opacity", nextPct)
    self:invalidateWidgetLayouts()
    return nextPct
end

function Overlay:setOverheadCompact(enabled)
    local nextVal = (enabled == true)
    self.overheadCompact = nextVal
    DB.setBool("arch_overhead_compact", nextVal)
    return nextVal
end

function Overlay:toggleOverheadCompact()
    return self:setOverheadCompact(not self.overheadCompact)
end

function Overlay:setItemHighlightsEnabled(enabled)
    local nextVal = (enabled == true)
    self.itemHighlightsEnabled = nextVal
    DB.setBool("arch_item_highlights_enabled", nextVal)
    if not nextVal then
        if self.itemHighlight then self.itemHighlight:hideAll() end
        self._hadFocusHighlight = false
    elseif self.focusTarget then
        self._forceInvHlScan = true
    end
    return nextVal
end

function Overlay:toggleItemHighlights()
    return self:setItemHighlightsEnabled(not self.itemHighlightsEnabled)
end

function Overlay:setGuidanceEnabled(enabled)
    local nextVal = (enabled == true)
    self.guidanceEnabled = nextVal
    DB.setBool("arch_guidance_enabled", nextVal)
    if not nextVal then
        self:hideFocusWidgets()
    end
    return nextVal
end

function Overlay:toggleGuidance()
    return self:setGuidanceEnabled(not self.guidanceEnabled)
end

function Overlay:setGuidanceOpacity(pct)
    local nextPct = normalizeOverheadOpacity(pct, 20)
    self.guidanceOpacityPct = nextPct
    DB.set("arch_guidance_opacity", nextPct)
    GuidanceRenderer.applyOpacity(self)
    return nextPct
end

function Overlay.new(tracker)
    local self = setmetatable({}, Overlay)
    self.tracker       = tracker
    self.mounted       = false
    self.activeSpots   = {}
    self.widgets       = {}
    self.scanCooldown  = SCAN_INTERVAL_TICKS
    self.itemHighlight = ItemHighlight.new()
    self.focusTarget   = nil

    local savedEnabled = DB.get("arch_spots_enabled", 1)
    self.enabled = (savedEnabled ~= 0 and savedEnabled ~= false)
    self.overheadCompact = DB.getBool("arch_overhead_compact", false)
    self.overheadSizePct = normalizeOverheadSize(DB.get("arch_overhead_size", 100))
    local legacyOp = DB.get("arch_overhead_opacity", 100)
    self.overheadBgOpacityPct = normalizeOverheadOpacity(DB.get("arch_overhead_bg_opacity", legacyOp), 0)
    self.overheadTextOpacityPct = normalizeOverheadOpacity(DB.get("arch_overhead_text_opacity", legacyOp), 20)
    self.itemHighlightsEnabled = DB.getBool("arch_item_highlights_enabled", true)
    self.guidanceEnabled = DB.getBool("arch_guidance_enabled", true)
    self.guidanceOpacityPct = normalizeOverheadOpacity(DB.get("arch_guidance_opacity", 100), 20)

    self:tryMount()

    if Event and Event.Draw and Event.Draw.Subscribe then
        Event.Draw.Subscribe("arch_spot_draw", function()
            self:onDraw()
        end)
    end

    if Event and Event.Logic and Event.Logic.Subscribe then
        Event.Logic.Subscribe("arch_spot_logic", function()
            self:onLogic()
        end)
    end

    return self
end

function Overlay:tryMount()
    if self.mounted then return true end

    local parent = resolveParent()
    if not parent then return false end
    self.parent = parent

    local okRoot, root = pcall(function()
        local r = ui.Layer.new(parent)
        r.clickthrough = true
        r:SetPos(0, 0)
        r:SetSize(0, 0, 1.0, 1.0)
        if r.MoveToBack then pcall(function() r:MoveToBack() end) end
        return r
    end)
    if not okRoot or not root then
        return false
    end
    self.overlayRoot = root
    self.fontQ = (id and id.Font and (id.Font.MUSEO_SANS_13PT_BOLD or id.Font.MUSEO_SANS_15PT_REGULAR))
    self.fontSmall = (id and id.Font and (id.Font.MUSEO_SANS_11PT_REGULAR or self.fontQ))
    self.fontLarge = (id and id.Font and (id.Font.MUSEO_SANS_15PT_BOLD or id.Font.MUSEO_SANS_15PT_REGULAR or self.fontQ))

    self.mounted = true
    return true
end

--- Computes squared tile distance between two coordinate grids.


local function isSpotMatchingFocus(spotKey, spotClass, focusTarget)
    if not focusTarget then return false end
    if focusTarget.cacheOnly and spotClass and not spotClass.isCache then
        return false
    end
    if spotKey and focusTarget.focusKeys and focusTarget.focusKeys[spotKey] then
        return true
    end
    if spotClass then
        if spotClass.isCache and focusTarget.materialName then
            return spotClass.cacheMatLower == string.lower(focusTarget.materialName)
        elseif not spotClass.isCache and not focusTarget.cacheOnly then
            local disp = spotClass.matchedName or spotClass.clean or ""
            if focusTarget.hotspotName and disp ~= "" then
                local tn = Hotspots.normalizeKey(focusTarget.hotspotName)
                local sn = Hotspots.normalizeKey(disp)
                if tn ~= "" and (sn == tn or string.find(sn, tn, 1, true)) then
                    return true
                end
            end
            if focusTarget.materialName and spotClass.hotspotDef and spotClass.hotspotDef.materials then
                local ml = string.lower(focusTarget.materialName)
                for _, m in ipairs(spotClass.hotspotDef.materials) do
                    if string.lower(m) == ml then return true end
                end
            end
        end
    end
    return false
end

local SITE_DIALOG_ALIASES = {
    ["Stormguard Citadel"] = { "stormguard citadel", "stormguard" },
    ["Infernal Source"]    = { "infernal source", "infernal" },
    ["Kharid-et"]          = { "kharid-et", "kharidet" },
    ["Archaeology Campus"] = { "archaeology campus", "archaeology guild", "varrock dig site", "campus" },
    ["Senntisten"]         = { "senntisten", "senntisten temple" },
}

local function buildDialogTerms(focusTarget, step)
    local terms = {}
    local seen = {}
    local function add(s)
        if not s or s == "" then return end
        local low = string.lower(s)
        if not seen[low] then
            seen[low] = true
            terms[#terms + 1] = low
        end
    end

    -- Intra-dig-site transitions use ONLY the transition's explicit ordered option terms,
    -- avoiding false matches against site-name headers or sibling sub-zones.
    if step and step.stage == "transition" then
        for _, dt in ipairs(step.dialogTerms or {}) do
            add(dt)
        end
        return terms
    end

    local function addSiteWithAliases(siteName)
        if not siteName or siteName == "" then return end
        add(siteName)
        local aliases = SITE_DIALOG_ALIASES[siteName]
        if aliases then
            for _, a in ipairs(aliases) do add(a) end
        end
    end

    addSiteWithAliases(focusTarget.siteKey)
    addSiteWithAliases(focusTarget.siteLabel)
    if focusTarget.allSites then
        for sk in pairs(focusTarget.allSites) do
            addSiteWithAliases(sk)
        end
    end

    -- Lower-priority fallbacks for two-step outfit menus ("Dig sites" -> site) or Campus relay teleports
    if step and step.stage == "offsite" and focusTarget.siteKey ~= "Archaeology Campus" then
        add("dig sites")
        add("digsites")
        add("archaeology campus")
        add("varrock dig site")
    end
    return terms
end

local function scanFocusScene(self, pCoord)
    self._liveFocusSpot        = nil
    self._nearbyFocusSpots     = nil
    self._liveTransitionEntity = nil
    if not self.focusTarget or not pCoord or not pCoord.x or not pCoord.z then return end

    local learned = NavMemory.getSpotsForKeys(self.focusTarget.focusKeys)
    local preStep = Locations.resolveGuidanceStep(self.focusTarget, pCoord, learned)
    local wantCfg = preStep and preStep.cfgPattern and string.lower(preStep.cfgPattern) or nil
    local wantObjMap = nil
    if preStep and preStep.objIds then
        wantObjMap = {}
        for _, oid in ipairs(preStep.objIds) do
            wantObjMap[oid] = true
        end
    end

    local locs = queryNearbyLocations(pCoord)
    if not locs then return end

    local px, pz, pl = pCoord.x, pCoord.z, pCoord.level or 0
    local bestSpotDist  = 999999999
    local bestTransScore = 999999999
    local nearbyFocus   = {}

    iterateEntities(locs, function(loc)
        if not isEntityAlive(loc) then return end
        local okC, cg = pcall(getEntityCoordGrid, loc)
        if not okC or not cg or not cg.x or not cg.z then return end
        if (cg.level or 0) ~= pl then return end
        local cheb = math.max(math.abs(cg.x - px), math.abs(cg.z - pz))
        if cheb > 32 then return end
        local d2 = computeDistSq(cg, pCoord)

        if (wantObjMap or wantCfg) and preStep.targetCoord then
            local targetDistSq = computeDistSq(cg, preStep.targetCoord)
            if targetDistSq <= 144 then
                local sig = getLocConfigSignature(loc)
                local idMatch = wantObjMap and sig and (
                    (sig.cfgId and wantObjMap[sig.cfgId]) or (sig.pCfgId and wantObjMap[sig.pCfgId])
                )
                local cfgMatch = false
                if not idMatch and wantCfg and targetDistSq <= 36 and sig then
                    local okDN, dispN = pcall(getEntityDisplayName, loc)
                    local combined = string.lower(
                        tostring(sig.cfgName or "") .. " " .. tostring(sig.pCfgName or "")
                        .. " " .. tostring(sig.pName or "") .. " " .. tostring((okDN and dispN) or "")
                    )
                    cfgMatch = (combined ~= "" and string.find(combined, wantCfg, 1, true) ~= nil)
                end
                if idMatch or cfgMatch then
                    local score = (idMatch and 0 or 1000) + targetDistSq
                    if score < bestTransScore then
                        bestTransScore = score
                        self._liveTransitionEntity = { entity = loc, coordGrid = cg, distSq = d2 }
                    end
                end
            end
        end

        local canExcavate, locTier, locSig = isExcavatableLoc(loc)
        if not canExcavate then return end

        local okN, rawName = pcall(getEntityDisplayName, loc)
        local spotClass = (okN and rawName and rawName ~= "") and classifyRawSpotName(rawName) or false
        if not spotClass then
            spotClass = classifyFromConfigSig(locSig)
            if not spotClass then return end
        end

        local spotKey, dispName
        if spotClass.isCache then
            dispName = spotClass.cacheMatLower
            spotKey  = "cache:" .. dispName
        else
            dispName = spotClass.matchedName or spotClass.clean or ""
            spotKey  = "spot:" .. Hotspots.normalizeKey(dispName)
        end

        NavMemory.rememberSpot(spotKey, cg.x, cg.z, cg.level or 0)

        if isSpotMatchingFocus(spotKey, spotClass, self.focusTarget) then
            if d2 < bestSpotDist then
                bestSpotDist = d2
                self._liveFocusSpot = {
                    entity      = loc,
                    coordGrid   = cg,
                    distSq      = d2,
                    displayName = dispName,
                    spotKey     = spotKey,
                    tier        = locTier,
                    isCache     = spotClass.isCache,
                    hotspotDef  = spotClass.hotspotDef,
                }
            end
            if cheb <= 32 then
                nearbyFocus[#nearbyFocus + 1] = {
                    entity      = loc,
                    coordGrid   = cg,
                    distSq      = d2,
                    displayName = dispName,
                    spotKey     = spotKey,
                    tier        = locTier,
                    isCache     = spotClass.isCache,
                    hotspotDef  = spotClass.hotspotDef,
                }
            end
        end
    end)

    self._nearbyFocusSpots = (#nearbyFocus > 0) and nearbyFocus or nil
end

function Overlay:updateFocusLogic(forceScan)
    if not self.focusTarget then
        if self._hadFocusHighlight then
            self.itemHighlight:hideAll()
            self._hadFocusHighlight = false
        end
        return
    end

    local pCoord = getPlayerCoordGrid()
    if not pCoord then return end

    self._focusScanTick = (self._focusScanTick or 0) + 1
    local movedFar = (not self._lastFocusCoord)
        or (pCoord.level ~= self._lastFocusCoord.level)
        or computeDistSq(pCoord, self._lastFocusCoord) >= 36

    if forceScan or movedFar or self._focusScanTick >= SCAN_INTERVAL_TICKS then
        self._focusScanTick = 0
        self._lastFocusCoord = { x = pCoord.x, z = pCoord.z, level = pCoord.level }
        scanFocusScene(self, pCoord)
        if NavMemory.isDirty() then
            NavMemory.flush()
        end
    end

    local learned = NavMemory.getSpotsForKeys(self.focusTarget.focusKeys)
    local step = nil
    local liveSameZone = false
    if self._liveFocusSpot and isEntityAlive(self._liveFocusSpot.entity)
        and self._liveFocusSpot.coordGrid
        and (self._liveFocusSpot.coordGrid.level or 0) == (pCoord.level or 0) then
        local pSite, pSub = Locations.findZoneAt(pCoord)
        local sSite, sSub = Locations.findZoneAt(self._liveFocusSpot.coordGrid)
        liveSameZone = (not pSub or not sSub) or (pSite == sSite and pSub == sSub)
    end
    if liveSameZone then
        step = {
            stage        = "onsite",
            targetCoord  = self._liveFocusSpot.coordGrid,
            targetEntity = self._liveFocusSpot.entity,
            label        = self.focusTarget.label,
        }
    else
        step = Locations.resolveGuidanceStep(self.focusTarget, pCoord, learned)
        if step and (step.cfgPattern or step.objIds) and self._liveTransitionEntity and isEntityAlive(self._liveTransitionEntity.entity) then
            step.targetCoord  = self._liveTransitionEntity.coordGrid
            step.targetEntity = self._liveTransitionEntity.entity
        end
        if step and step.targetCoord then
            local tc = step.targetCoord
            if step.cfgPattern == "teleportation device" or step.cfgPattern == "arch_orthen_moksha" then
                step.targetCoord = { level = tc.level or 0, x = tc.x + 1, z = tc.z + 1 }
            elseif step.cfgPattern == "arch_planning_map" then
                step.targetCoord = { level = tc.level or 0, x = tc.x, z = tc.z }
                step.targetSubZ = 0.5
                step.targetHeight = 220
            elseif step.label and string.find(step.label, "Infernal Source lift", 1, true) then
                step.targetCoord = { level = tc.level or 0, x = tc.x + 1, z = tc.z + 1 }
                step.targetHeight = -1474
            elseif step.cfgPattern == "arch_kharidet_entrance" then
                step.targetCoord = { level = tc.level or 0, x = tc.x + 1, z = tc.z }
                step.targetHeight = -2000
            end
        end
    end
    self._currentGuidanceStep = step

    local stage = step and step.stage or "offsite"
    local stageChanged = (self._lastHlStage ~= stage)
    local invChanged = (self._forceInvHlScan == true)
    if invChanged then self._forceInvHlScan = false end
    self._hlTick = (self._hlTick or 0) + 1
    self._invHlTick = (self._invHlTick or 0) + 1
    local hlDue = forceScan or stageChanged or (self._hlTick >= 8)
    local runInvScan = forceScan or stageChanged or invChanged or (self._invHlTick >= 25)
    if hlDue or runInvScan then
        if hlDue then self._hlTick = 0 end
        if runInvScan then self._invHlTick = 0 end
        self._lastHlStage = stage
        local itemPats = nil
        local dlgTerms = nil
        if stage == "offsite" then
            itemPats = self.focusTarget.travelItems
            dlgTerms = buildDialogTerms(self.focusTarget, step)
        elseif stage == "campus" then
            itemPats = {}
            for _, p in ipairs(self.focusTarget.travelItems or {}) do
                if p ~= "archaeology journal" then
                    itemPats[#itemPats + 1] = p
                end
            end
            dlgTerms = buildDialogTerms(self.focusTarget, step)
        elseif stage == "transition" then
            dlgTerms = buildDialogTerms(self.focusTarget, step)
        end
        if not self.itemHighlightsEnabled then
            if self._hadFocusHighlight and self.itemHighlight then
                self.itemHighlight:hideAll()
                self._hadFocusHighlight = false
            end
        else
            self.itemHighlight:update(itemPats, dlgTerms, self.focusTarget.mapDynIds, runInvScan)
            self._hadFocusHighlight = true
        end
    end
end

function Overlay:onInventoryChanged()
    if self.focusTarget then
        self._forceInvHlScan = true
    end
end

function Overlay:setFocusTarget(spec)
    self.focusTarget           = spec
    self._liveFocusSpot        = nil
    self._nearbyFocusSpots     = nil
    self._liveTransitionEntity = nil
    self._currentGuidanceStep  = nil
    self._lastFocusCoord       = nil
    self._lastScanCoord        = nil
    self._hlTick               = 0
    self._invHlTick            = 0
    self._lastHlStage          = nil
    self._forceFocusUpdate     = true
    if not spec then
        self:hideFocusWidgets()
    end
end

function Overlay:showToast(text, state)
    GuidanceRenderer.showToast(self, text, state)
end
function Overlay:onLogic()
    if self._toastTicks and self._toastTicks > 0 then
        self._toastTicks = self._toastTicks - 1
        if self._toastTicks <= 0 and self.toastRoot and not self.toastRoot.hidden then
            self.toastRoot.hidden = true
        elseif self.toastRoot and not self.toastRoot.hidden and self.toastRoot.MoveToFront then
            pcall(function() self.toastRoot:MoveToFront() end)
        end
    end

    local forcedFocus = (self._forceFocusUpdate == true)
    if forcedFocus then
        self._forceFocusUpdate = false
        if self.focusTarget then
            self:ensureFocusWidgetsBuilt()
            self:updateFocusLogic(true)
            self.scanCooldown = SCAN_INTERVAL_TICKS - 1
            return
        else
            if self.itemHighlight then self.itemHighlight:hideAll() end
            self._hadFocusHighlight = false
            self:hideFocusWidgets()
            if self.enabled then
                self:triggerScan()
            else
                self.activeSpots = {}
            end
            return
        end
    end

    if self.focusTarget or self._hadFocusHighlight then
        if self.focusTarget then
            self:ensureFocusWidgetsBuilt()
        end
        self:updateFocusLogic(false)
        if self.focusTarget and self.itemHighlightsEnabled ~= false and self.itemHighlight and self.itemHighlight.tickPulse then
            self.itemHighlight:tickPulse()
        end
    end
    if not self.enabled and not self.focusTarget then
        if #self.activeSpots > 0 then
            self.activeSpots = {}
        end
        return
    end

    self.scanCooldown = (self.scanCooldown or 0) + 1
    local movedFar = false
    if self.scanCooldown < SCAN_INTERVAL_TICKS then
        local pCoord = getPlayerCoordGrid()
        if pCoord and ((not self._lastScanCoord)
            or (pCoord.level ~= nil and pCoord.level ~= self._lastScanCoord.level)
            or computeDistSq(pCoord, self._lastScanCoord) >= 36) then
            movedFar = true
        end
        if not movedFar then
            return
        end
    end
    self.scanCooldown = 0

    self:scanWorldSpots(movedFar)
end

function Overlay:triggerScan()
    if not self.enabled then return end
    self.scanCooldown = SCAN_INTERVAL_TICKS
    self:scanWorldSpots(true)
end

--- Fast in-place updater for an existing active spot's display items and counts.
local function updateSpotDisplayItems(spot, deficits, spotArtsMap, tracker, focusTarget)
    if not isEntityAlive(spot.entity) then
        return false
    end
    local allow, curTier = isExcavatableLoc(spot.entity)
    if not allow then
        return false
    end
    spot.tier = curTier
    if spot.spotKey then
        local best = bestTierBySpotKey[spot.spotKey]
        if best == nil or curTier > best then
            bestTierBySpotKey[spot.spotKey] = curTier
            best = curTier
        end
        if curTier < best then
            return false
        end
    end

    if spot.isCache then
        local def = deficits[string.lower(spot.displayName)]
        if def and def.short > 0 then
            spot.materials    = { def }
            spot.hasArtefacts = false
            spot.isFocusOnly  = false
            return true
        end
        if focusTarget and spot.isFocusOnly and spot.spotKey and focusTarget.focusKeys and focusTarget.focusKeys[spot.spotKey] then
            local isArt = (focusTarget.kind == "artefact")
            spot.hasArtefacts = isArt
            spot.materials = { {
                isFocusOnly = true,
                isArtefact  = isArt,
                name        = focusTarget.itemName or focusTarget.label or "Target",
                id          = focusTarget.itemId,
                short       = 1,
            } }
            return true
        end
        return false
    end

    local neededMats = {}
    local hotspotDef = spot.hotspotDef or Hotspots.findMatch(spot.displayName)
    if hotspotDef then
        for _, matName in ipairs(hotspotDef.materials or {}) do
            local def = deficits[string.lower(matName)]
            if def and def.short > 0 then
                table.insert(neededMats, def)
            end
        end
    end

    local neededArts = {}
    local hKey = string.lower(spot.displayName)
    local spotArts = spotArtsMap[hKey] or spotArtsMap[Hotspots.normalizeKey(spot.displayName)]
    if (not spotArts) and hotspotDef and hotspotDef.name then
        spotArts = spotArtsMap[string.lower(hotspotDef.name)] or spotArtsMap[Hotspots.normalizeKey(hotspotDef.name)]
    end
    if spotArts and tracker and tracker.getArtefactNeededCount then
        for _, art in ipairs(spotArts) do
            local neededQty = tracker:getArtefactNeededCount(art.damagedName, art.name)
            if neededQty > 0 then
                table.insert(neededArts, {
                    isArtefact = true,
                    name       = art.name,
                    id         = art.restoredId or art.id,
                    short      = neededQty,
                })
            end
        end
    end

    if #neededMats == 0 and #neededArts == 0 then
        if focusTarget and spot.isFocusOnly and spot.spotKey and focusTarget.focusKeys and focusTarget.focusKeys[spot.spotKey] then
            local isArt = (focusTarget.kind == "artefact")
            spot.hasArtefacts = isArt
            spot.materials = { {
                isFocusOnly = true,
                isArtefact  = isArt,
                name        = focusTarget.itemName or focusTarget.label or "Target",
                id          = focusTarget.itemId,
                short       = 1,
            } }
            return true
        end
        return false
    end

    local displayItems = {}
    for _, artItem in ipairs(neededArts) do table.insert(displayItems, artItem) end
    for _, matItem in ipairs(neededMats) do table.insert(displayItems, matItem) end

    spot.materials    = displayItems
    spot.hasArtefacts = (#neededArts > 0)
    spot.isFocusOnly  = false
    return true
end

local function compareSpots(a, b)
    if (a.isExcavating == true) ~= (b.isExcavating == true) then
        return a.isExcavating == true
    end
    if (a.distSq or 999999) ~= (b.distSq or 999999) then
        return (a.distSq or 999999) < (b.distSq or 999999)
    end
    local ax = (a.coordGrid and a.coordGrid.x) or 0
    local bx = (b.coordGrid and b.coordGrid.x) or 0
    if ax ~= bx then return ax < bx end
    return ((a.coordGrid and a.coordGrid.z) or 0) < ((b.coordGrid and b.coordGrid.z) or 0)
end

local function updateExcavateStateAndSort(self, spots)
    if not spots or #spots == 0 then return end
    local _, isAnimating, interacting = getPlayerExcavateState()
    local lastExcavateTarget = self.tracker and self.tracker.lastExcavateTarget and string.lower(self.tracker.lastExcavateTarget) or nil
    local targetNorm = lastExcavateTarget and Hotspots.normalizeKey(lastExcavateTarget) or ""
    local hasDirectExcavate = false
    for _, spot in ipairs(spots) do
        spot.isExcavating = false
        if interacting and spot.entity then
            local sameEntity = (spot.entity == interacting)
            if not sameEntity and interacting.coordGrid and spot.coordGrid then
                sameEntity = (interacting.coordGrid.x == spot.coordGrid.x and interacting.coordGrid.z == spot.coordGrid.z)
            end
            if sameEntity then
                spot.isExcavating = true
                hasDirectExcavate = true
            end
        end
    end

    if not hasDirectExcavate then
        local bestTargetSpot = nil
        local bestAnimSpot = nil
        for _, spot in ipairs(spots) do
            local d = spot.distSq or 999999
            if not spot.isCache and lastExcavateTarget and lastExcavateTarget ~= "" and d <= 9 then
                local spotNameLower = string.lower(spot.displayName or "")
                local spotNameNorm  = Hotspots.normalizeKey(spot.displayName or "")
                if spotNameLower == lastExcavateTarget
                    or string.find(lastExcavateTarget, spotNameLower, 1, true)
                    or (spotNameNorm ~= "" and (spotNameNorm == targetNorm or string.find(targetNorm, spotNameNorm, 1, true))) then
                    if not bestTargetSpot or d < (bestTargetSpot.distSq or 999999) then
                        bestTargetSpot = spot
                    end
                end
            end
            if not spot.isCache and isAnimating and d <= 6 then
                if not bestAnimSpot or d < (bestAnimSpot.distSq or 999999) then
                    bestAnimSpot = spot
                end
            end
        end
        local chosen = bestTargetSpot or bestAnimSpot
        if chosen then
            chosen.isExcavating = true
        end
    end

    table.sort(spots, compareSpots)
end

function Overlay:scanWorldSpots(force)
    local spotArtsMap, spotArtsList = getHotspotArtefactsMap()
    local trackerSeq = self.tracker and self.tracker._recalcSeq

    if (not trackerSeq) or self._lastRecalcSeq ~= trackerSeq or not self._cachedDeficits then
        local deficits     = {}
        local anyShort     = false
        local deficitCount = 0

        if self.tracker and self.tracker.lastResult and self.tracker.lastResult.materials then
            for _, row in ipairs(self.tracker.lastResult.materials) do
                if row.short and row.short > 0 then
                    deficits[string.lower(row.name)] = {
                        name       = row.name,
                        short      = row.short,
                        id         = row.material and row.material.id,
                        isArtefact = false,
                    }
                    anyShort     = true
                    deficitCount = deficitCount + row.short
                end
            end
        end

        local neededArtCount = 0
        if self.tracker and self.tracker.getArtefactNeededCount then
            for _, art in ipairs(spotArtsList or {}) do
                local n = self.tracker:getArtefactNeededCount(art.damagedName, art.name)
                if n > 0 then
                    neededArtCount = neededArtCount + n
                end
            end
        end

        self._cachedDeficits       = deficits
        self._cachedAnyShort       = anyShort
        self._cachedDeficitCount   = deficitCount
        self._cachedNeededArtCount = neededArtCount
        self._cachedAnyArts        = (neededArtCount > 0)
        self._lastRecalcSeq        = trackerSeq
    end

    local deficits       = self._cachedDeficits
    local anyShort       = self._cachedAnyShort
    local deficitCount   = self._cachedDeficitCount
    local neededArtCount = self._cachedNeededArtCount
    local anyArts        = self._cachedAnyArts

    local function appendFocusOnlySpots(list, pCoord)
        if not self.focusTarget or not self._nearbyFocusSpots or not pCoord then return end
        local seen = {}
        for _, s in ipairs(list) do
            if s.coordGrid and s.coordGrid.x and s.coordGrid.z then
                seen[s.coordGrid.x * 65536 + s.coordGrid.z] = true
            end
        end
        local isArt = (self.focusTarget.kind == "artefact")
        local fName = self.focusTarget.itemName or self.focusTarget.label or "Target"
        local fId   = self.focusTarget.itemId
        for _, fs in ipairs(self._nearbyFocusSpots) do
            if isEntityAlive(fs.entity) and fs.coordGrid and fs.coordGrid.x and fs.coordGrid.z then
                local ck = fs.coordGrid.x * 65536 + fs.coordGrid.z
                if not seen[ck] then
                    seen[ck] = true
                    table.insert(list, {
                        entity        = fs.entity,
                        coordGrid     = fs.coordGrid,
                        distSq        = computeDistSq(fs.coordGrid, pCoord),
                        displayName   = fs.displayName,
                        spotKey       = fs.spotKey,
                        tier          = fs.tier or 0,
                        isCache       = fs.isCache,
                        hotspotDef    = fs.hotspotDef,
                        hasArtefacts  = isArt,
                        isFocusOnly   = true,
                        totalPossible = 1,
                        materials     = { {
                            isFocusOnly = true,
                            isArtefact  = isArt,
                            name        = fName,
                            id          = fId,
                            short       = 1,
                        } },
                    })
                end
            end
        end
    end

    if (not self.enabled) or (not anyShort and not anyArts) then
        if self.focusTarget and self._nearbyFocusSpots then
            local pCoordF = getPlayerCoordGrid()
            local focusList = {}
            appendFocusOnlySpots(focusList, pCoordF)
            updateExcavateStateAndSort(self, focusList)
            self.activeSpots = focusList
        else
            self.activeSpots = {}
        end
        self._lastScanCoord = nil
        return
    end

    local pCoord = getPlayerCoordGrid()
    if not pCoord then
        if #self.activeSpots > 0 then
            local kept = {}
            for _, spot in ipairs(self.activeSpots) do
                if updateSpotDisplayItems(spot, deficits, spotArtsMap, self.tracker, self.focusTarget) then
                    table.insert(kept, spot)
                end
            end
            updateExcavateStateAndSort(self, kept)
            self.activeSpots = kept
        end
        return
    end

    local withinScanRadius = (not force)
        and self._lastScanCoord
        and (pCoord.level == nil or pCoord.level == self._lastScanCoord.level)
        and computeDistSq(pCoord, self._lastScanCoord) < 36
        and (self._fullScanSkipCount or 0) < 8
        and self._lastDeficitCount == deficitCount
        and self._lastNeededArtCount == neededArtCount
        and (trackerSeq == nil or self._lastScanRecalcSeq == trackerSeq)

    if withinScanRadius then
        self._fullScanSkipCount = (self._fullScanSkipCount or 0) + 1
        local spotDespawned = false
        if #self.activeSpots > 0 then
            local kept = {}
            for _, spot in ipairs(self.activeSpots) do
                if updateSpotDisplayItems(spot, deficits, spotArtsMap, self.tracker, self.focusTarget) then
                    spot.distSq = computeDistSq(spot.coordGrid, pCoord)
                    table.insert(kept, spot)
                else
                    spotDespawned = true
                end
            end
            appendFocusOnlySpots(kept, pCoord)
            updateExcavateStateAndSort(self, kept)
            self.activeSpots = kept
        end
        if not spotDespawned then
            return
        end
    end

    self._fullScanSkipCount  = 0
    self._lastScanCoord      = { x = pCoord.x, z = pCoord.z, level = pCoord.level }
    self._lastDeficitCount   = deficitCount
    self._lastNeededArtCount = neededArtCount
    self._lastScanRecalcSeq  = trackerSeq

    local locs = queryNearbyLocations(pCoord)
    if not locs then
        self.activeSpots = {}
        return
    end

    local px, pz, pl        = pCoord.x, pCoord.z, pCoord.level or 0
    local matched           = {}
    local seenCoords        = {}

    iterateEntities(locs, function(loc)
        if not isEntityAlive(loc) then return end
        local okC, cg = pcall(getEntityCoordGrid, loc)
        if not okC or not cg then return end
        if (cg.level or 0) ~= pl then return end
        local lx, lz = cg.x, cg.z
        if not lx or not lz then return end
        if px and pz and (math.abs(lx - px) > 32 or math.abs(lz - pz) > 32) then
            return
        end

        local coordKey = lx * 65536 + lz
        if seenCoords[coordKey] then return end

        local okN, rawName = pcall(getEntityDisplayName, loc)
        local spotClass = (okN and rawName and rawName ~= "") and classifyRawSpotName(rawName) or false

        local canExcavate, locTier, locSig = isExcavatableLoc(loc)
        if not canExcavate then return end

        if not spotClass then
            spotClass = classifyFromConfigSig(locSig)
            if not spotClass then return end
        end

        if spotClass.isCache then
            local def = deficits[spotClass.cacheMatLower]
            if def then
                seenCoords[coordKey] = true
                local spotKey = "cache:" .. def.name
                if bestTierBySpotKey[spotKey] == nil or locTier > bestTierBySpotKey[spotKey] then
                    bestTierBySpotKey[spotKey] = locTier
                end
                table.insert(matched, {
                    entity        = loc,
                    coordGrid     = cg,
                    distSq        = computeDistSq(cg, pCoord),
                    displayName   = def.name,
                    spotKey       = spotKey,
                    tier          = locTier,
                    isCache       = true,
                    hasArtefacts  = false,
                    totalPossible = 1,
                    materials     = { def },
                })
            end
            return
        end

        local hotspotDef  = spotClass.hotspotDef
        local matchedName = spotClass.matchedName
        local clean       = spotClass.clean

        local neededMats = {}
        for _, matName in ipairs(hotspotDef.materials or {}) do
            local def = deficits[string.lower(matName)]
            if def then table.insert(neededMats, def) end
        end

        local neededArts = {}
        local hKey       = string.lower(matchedName or clean)
        local spotArts   = spotArtsMap[hKey]
            or spotArtsMap[Hotspots.normalizeKey(matchedName or clean)]
            or (hotspotDef.name and (spotArtsMap[string.lower(hotspotDef.name)] or spotArtsMap[Hotspots.normalizeKey(hotspotDef.name)]))
        if spotArts and self.tracker and self.tracker.getArtefactNeededCount then
            for _, art in ipairs(spotArts) do
                local neededQty = self.tracker:getArtefactNeededCount(art.damagedName, art.name)
                if neededQty > 0 then
                    table.insert(neededArts, {
                        isArtefact = true,
                        name       = art.name,
                        id         = art.restoredId or art.id,
                        short      = neededQty,
                    })
                end
            end
        end

        if #neededMats > 0 or #neededArts > 0 then
            seenCoords[coordKey] = true
            local displayItems = {}
            for _, artItem in ipairs(neededArts) do table.insert(displayItems, artItem) end
            for _, matItem in ipairs(neededMats) do table.insert(displayItems, matItem) end

            local spotDisplayName = matchedName or clean
            local spotKey = "spot:" .. Hotspots.normalizeKey(spotDisplayName)
            if bestTierBySpotKey[spotKey] == nil or locTier > bestTierBySpotKey[spotKey] then
                bestTierBySpotKey[spotKey] = locTier
            end

            table.insert(matched, {
                entity        = loc,
                coordGrid     = cg,
                distSq        = computeDistSq(cg, pCoord),
                displayName   = spotDisplayName,
                spotKey       = spotKey,
                tier          = locTier,
                isCache       = false,
                hotspotDef    = hotspotDef,
                hasArtefacts  = (#neededArts > 0),
                totalPossible = (#(hotspotDef.materials or {}) > 0) and #hotspotDef.materials or 1,
                materials     = displayItems,
            })
        end
    end)

    if #matched > 0 then
        local filtered = {}
        for _, spot in ipairs(matched) do
            local bestTier = bestTierBySpotKey[spot.spotKey]
            if bestTier == nil or spot.tier >= (bestTier - 20) then
                table.insert(filtered, spot)
            end
        end
        matched = filtered
    end

    appendFocusOnlySpots(matched, pCoord)
    updateExcavateStateAndSort(self, matched)
    self.activeSpots = matched
end

function Overlay:ensureFocusWidgetsBuilt()
    return GuidanceRenderer.ensureBuilt(self)
end

function Overlay:hideFocusWidgets()
    GuidanceRenderer.hideAll(self)
end

function Overlay:getGuidanceSnapshot()
    return GuidanceRenderer.getSnapshot(self)
end
function Overlay:onDraw()
    local hasFocus = (self.focusTarget ~= nil)
    local showSpots = (self.enabled or hasFocus) and (#self.activeSpots > 0)
    if not showSpots and not hasFocus then
        if self.mounted then self:hideAllWidgets() end
        return
    end
    if not self.mounted and not self:tryMount() then return end
    if not ScreenConvert or not ScreenConvert.CoordGridToScreen then
        self:hideAllWidgets()
        return
    end

    local parentW = (self.parent and self.parent.width and self.parent.width > 0) and self.parent.width or 3840
    local parentH = (self.parent and self.parent.height and self.parent.height > 0) and self.parent.height or 2160

    if not showSpots then
        for _, w in ipairs(self.widgets) do
            if w.root and not w.root.hidden then w.root.hidden = true end
        end
        GuidanceRenderer.draw(self, parentW, parentH)
        return
    end

    local spotsToDraw = self.activeSpots
    if self.overheadCompact and #self.activeSpots > 1 then
        local grouped = {}
        for _, spot in ipairs(self.activeSpots) do
            local isDup = false
            if not spot.isCache then
                local key = spot.spotKey or spot.name or ""
                local cg = spot.coordGrid
                for _, kept in ipairs(grouped) do
                    if not kept.isCache then
                        local kKey = kept.spotKey or kept.name or ""
                        if kKey == key and cg and kept.coordGrid
                            and (cg.level == nil or kept.coordGrid.level == nil or cg.level == kept.coordGrid.level)
                            and computeDistSq(cg, kept.coordGrid) <= 196 then
                            isDup = true
                            break
                        end
                    end
                end
            end
            if not isDup then
                table.insert(grouped, spot)
                if #grouped >= MAX_INDICATORS then
                    break
                end
            end
        end
        spotsToDraw = grouped
    end

    local drawCount = math.min(MAX_INDICATORS, #spotsToDraw)
    for i = drawCount + 1, #self.widgets do
        if self.widgets[i] and self.widgets[i].root then
            self.widgets[i].root.hidden = true
        end
    end

    for i = drawCount, 1, -1 do
        local widget = self.widgets[i]
        local spot   = spotsToDraw[i]

        if spot and spot.coordGrid and isEntityAlive(spot.entity) then
            local overheadPos = projectToScreen(spot.entity, spot.coordGrid, 850)
            if overheadPos and overheadPos.x and overheadPos.y then
                local sx, sy = overheadPos.x, overheadPos.y
                if sx >= -100 and sx <= parentW + 100 and sy >= -50 and sy <= parentH + 100 then
                    if not widget then
                        widget = createIndicatorWidget(self.overlayRoot, self.fontQ)
                        self.widgets[i] = widget
                    end
                    local totalPossible = spot.totalPossible or 1
                    local numItems      = math.min(#spot.materials, MAX_SLOTS_PER_INDICATOR)
                    local hasArts       = (spot.hasArtefacts == true)

                    -- Build lightweight key so slot text/layout only updates when spot data changes
                    local firstItem = spot.materials[1]
                    local sizePct = self.overheadSizePct or 100
                    local bgOpPct = self.overheadBgOpacityPct or 100
                    local fgOpPct = self.overheadTextOpacityPct or 100
                    local renderKey = string.format("%s|%d|%d|%d|%s|%s|%s|%d|%d|%d",
                        tostring(spot.coordGrid.x or 0) .. "_" .. tostring(spot.coordGrid.z or 0),
                        numItems,
                        firstItem and (firstItem.short or 0) or 0,
                        firstItem and (firstItem.id or 0) or 0,
                        tostring(firstItem and firstItem.isFocusOnly == true),
                        tostring(hasArts),
                        tostring(totalPossible),
                        sizePct,
                        bgOpPct,
                        fgOpPct
                    )

                    local pillW = widget.lastPillW or 105
                    local pillH = widget.lastPillH or 28
                    local sizeChanged = false

                    if widget.lastRenderKey ~= renderKey or widget.lastSpotRef ~= spot then
                        widget.lastRenderKey = renderKey
                        widget.lastSpotRef   = spot

                        local sz = self:getOverheadSizePreset()
                        local bgOp = bgOpPct / 100.0
                        local fgOp = fgOpPct / 100.0
                        local slotFont = (sizePct <= 85 and self.fontSmall)
                            or (sizePct >= 115 and self.fontLarge)
                            or self.fontQ
                        local goldCol = Theme.makeColour(1.00, 0.82, 0.28, fgOp)
                        local cyanCol = Theme.makeColour(0.38, 0.86, 1.00, fgOp)
                        local bgCol   = Theme.makeColour(0.06, 0.09, 0.14, bgOp)

                        local pct      = math.floor((100 / totalPossible) + 0.5)
                        local maxTextW = math.floor(60 * sz.scale + 0.5)
                        pillH = math.max(sz.rowH + (sz.padY * 2), (numItems * sz.rowH) + (sz.padY * 2))

                        for s = 1, MAX_SLOTS_PER_INDICATOR do
                            local slot = widget.slots[s]
                            local item = spot.materials[s]

                            if item then
                                local str
                                if item.isFocusOnly then
                                    str = tostring(item.name)
                                    slot.text.colour = item.isArtefact and cyanCol or goldCol
                                elseif item.isArtefact then
                                    str = string.format("x%d %s", item.short, item.name)
                                    slot.text.colour = cyanCol
                                else
                                    str = string.format("x%d (%d%%)", item.short, pct)
                                    slot.text.colour = goldCol
                                end
                                if slotFont and slot.text.font ~= slotFont then
                                    slot.text.font = slotFont
                                end
                                slot.text.content = str

                                local textW = measureTextWidth(str, slot.text.font, sz.charW)
                                if textW > maxTextW then maxTextW = textW end

                                local rowY = sz.padY + (s - 1) * sz.rowH
                                local iconY = rowY + math.max(0, math.floor((sz.rowH - sz.iconSize) / 2))
                                local textY = rowY + math.max(0, math.floor((sz.rowH - sz.textH) / 2))
                                slot.icon:SetPos(sz.padX, iconY)
                                slot.icon:SetSize(sz.iconSize, sz.iconSize)
                                pcall(function() slot.icon.colour = Theme.makeColour(1, 1, 1, fgOp) end)
                                slot.text:SetPos(sz.textGap, textY)

                                if item.id and item.id > 0 and slot.currentObjId ~= item.id then
                                    pcall(function() slot.icon:SetAssociatedObject(item.id) end)
                                    slot.currentObjId = item.id
                                end

                                slot.icon.hidden = false
                                slot.text.hidden = false
                            else
                                slot.icon.hidden = true
                                slot.text.hidden = true
                            end
                        end

                        pillW = math.max(sz.minW, math.min(sz.maxW, maxTextW + sz.textGap + sz.rightPad))
                        for s = 1, numItems do
                            widget.slots[s].text:SetSize(pillW - sz.textGap - sz.rightPad, sz.textH)
                        end

                        sizeChanged = (widget.lastPillW ~= pillW or widget.lastPillH ~= pillH)
                        if sizeChanged then
                            widget.lastPillW = pillW
                            widget.lastPillH = pillH
                            widget.pill:SetSize(pillW, pillH)
                            widget.pillBorder:SetSize(pillW, pillH)
                            widget.pillBg:SetSize(pillW - 2, pillH - 2)
                        end

                        local hideBox = (bgOpPct <= 0)
                        local boxAccentCol = hasArts
                            and Theme.makeColour(0.38, 0.86, 1.00, bgOp)
                            or Theme.makeColour(1.00, 0.82, 0.28, bgOp)
                        widget.pillBg.hidden     = hideBox
                        widget.pillBorder.hidden = hideBox
                        widget.pinP1.hidden      = hideBox
                        widget.pinP2.hidden      = hideBox
                        widget.pinP3.hidden      = hideBox
                        widget.pinP4.hidden      = hideBox
                        widget.pillBg.colour     = bgCol
                        widget.pillBorder.colour = boxAccentCol
                        widget.pinP1.colour      = boxAccentCol
                        widget.pinP2.colour      = boxAccentCol
                        widget.pinP3.colour      = boxAccentCol
                        widget.pinP4.colour      = boxAccentCol
                    end

                    local pillX = sx - (pillW / 2)
                    local pillY = sy - pillH - 44
                    if pillX ~= widget.lastPillX or pillY ~= widget.lastPillY or sizeChanged or widget.root.hidden then
                        widget.lastPillX = pillX
                        widget.lastPillY = pillY
                        local centerX = pillX + (pillW / 2)
                        local topY    = pillY + pillH

                        widget.pill:SetPos(pillX, pillY)
                        widget.pinP1:SetPos(centerX - 6, topY)
                        widget.pinP2:SetPos(centerX - 4, topY + 2)
                        widget.pinP3:SetPos(centerX - 2, topY + 4)
                        widget.pinP4:SetPos(centerX - 1, topY + 6)
                    end

                    widget.root.hidden = false
                    local shouldFront = (spot.isExcavating == true) or (i == 1)
                    if shouldFront and not widget.lastFront then
                        pcall(function() widget.root:MoveToFront() end)
                    end
                    widget.lastFront = shouldFront
                elseif widget and widget.root then
                    widget.root.hidden = true
                end
            elseif widget and widget.root then
                widget.root.hidden = true
            end
        elseif widget and widget.root then
            widget.root.hidden = true
        end
    end

    GuidanceRenderer.draw(self, parentW, parentH)
end

function Overlay:hideAllWidgets()
    for _, w in ipairs(self.widgets) do
        if w.root and not w.root.hidden then
            w.root.hidden = true
        end
    end
    self:hideFocusWidgets()
end

function Overlay:toggleEnabled()
    self.enabled = not self.enabled
    DB.set("arch_spots_enabled", self.enabled and 1 or 0)
    if not self.enabled then
        for _, w in ipairs(self.widgets) do
            if w.root and not w.root.hidden then w.root.hidden = true end
        end
        self.activeSpots = {}
        if self.focusTarget then
            self:scanWorldSpots(true)
        end
    else
        self:triggerScan()
    end
    return self.enabled
end

function Overlay:destroy()
    if Event and Event.Draw and Event.Draw.Unsubscribe then
        pcall(function() Event.Draw.Unsubscribe("arch_spot_draw") end)
    end
    if Event and Event.Logic and Event.Logic.Unsubscribe then
        pcall(function() Event.Logic.Unsubscribe("arch_spot_logic") end)
    end
    if self.itemHighlight then
        pcall(function() self.itemHighlight:destroy() end)
        self.itemHighlight = nil
    end
    self.focusBanner = nil
    self.focusLine   = nil
    self.focusArrow  = nil
    if self.toastRoot then
        pcall(function()
            self.toastRoot.hidden = true
            if self.toastRoot.Destroy then
                self.toastRoot:Destroy()
            end
        end)
        self.toastRoot = nil
        self.toastBg = nil
        self.toastBorder = nil
        self.toastTxt = nil
    end
    if self.overlayRoot then
        pcall(function()
            self.overlayRoot.hidden = true
            if self.overlayRoot.Destroy then
                self.overlayRoot:Destroy()
            end
        end)
        self.overlayRoot = nil
    end
    self.widgets = {}
    self.mounted = false
end

return Overlay
