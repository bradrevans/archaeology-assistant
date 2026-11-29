-- ui/tooltip.lua
-- Single-responsibility floating tooltip component and rich tooltip content builders
-- for collections, artefacts, materials, storage/bank sync badges, and collector status.

local Utils = require("core/utils")
local Theme = require("ui/theme")
local Widgets = require("ui/widgets")
local Collections = require("data/collections")
local Artefacts = require("data/artefacts")

local Tooltip = {}
Tooltip.__index = Tooltip

local MAX_TOOLTIP_LINES = 35

--- Resolves the highlight colour for a single detail line inside the tooltip.
local function getDetailLineColour(text)
    if string.find(text, "Power/Benefit") then
        return Theme.COL_CYAN
    elseif string.find(text, "Weapon") then
        return Theme.COL_GOLD
    elseif string.find(text, "Mystery") then
        return Theme.COL_AMBER
    elseif string.find(text, "Tetracompass") then
        return Theme.COL_CREAM
    elseif string.find(text, ": Handed in") or string.find(text, "Handed in to collector") then
        return Theme.COL_CYAN
    elseif string.find(text, ": Restored") or string.find(text, ": Ready") then
        return Theme.COL_GREEN
    elseif string.find(text, "%- Synced") or string.find(text, "%[✓%]") then
        return Theme.COL_GREEN
    elseif string.find(text, "%- Not synced") or string.find(text, "%[!%]") then
        return Theme.COL_RED
    elseif string.find(text, "COLLECTORS:") or string.find(text, "HOW TO SYNC") then
        return Theme.COL_GOLD
    elseif string.find(text, ": Damaged") then
        return Theme.COL_AMBER
    elseif string.find(text, ": Missing") or string.find(text, "Level Requirement:") then
        return Theme.COL_RED
    elseif string.find(text, "Required Artefacts") then
        return Theme.COL_GOLD
    end
    return Theme.COL_CREAM
end

function Tooltip.new(parent, onScrollWheel)
    local self = setmetatable({}, Tooltip)
    self.parent = parent

    local tipRoot = Widgets.createContentFrame(parent, 0, 0, 400, 90, 0, 0, true)
    tipRoot.hidden = true

    local iconSlot = nil
    local Sprites = (prettyui and prettyui.Sprites) or Theme.Sprites
    if Sprites and Sprites.ITEM_SLOT_BACKGROUND then
        iconSlot = ui.Sprite.new(tipRoot)
        iconSlot.spriteID = Sprites.ITEM_SLOT_BACKGROUND
        iconSlot.clickthrough = true
        iconSlot.hidden = true
        iconSlot:SetPos(8, 8)
        iconSlot:SetSize(36, 36)
    end

    local tipIcon = ui.Sprite.new(tipRoot)
    tipIcon.clickthrough = true
    tipIcon.hidden = true
    tipIcon:SetPos(10, 10)
    tipIcon:SetSize(32, 32)

    local function makeTipText(colour, yPos)
        local txt = ui.Text.new(tipRoot)
        txt.font = id.Font.MUSEO_SANS_15PT_REGULAR
        txt.colour = colour
        txt.maxLines = 0
        txt.clickthrough = true
        if ui.AlignMode then
            pcall(function()
                txt.alignHorizontal = ui.AlignMode.TOPLEFT
                txt.alignVertical = ui.AlignMode.TOPLEFT
            end)
        end
        txt:SetPos(10, yPos)
        txt:SetSize(-20, 18, 1.0, 0)
        return txt
    end

    if onScrollWheel and ui and ui.Hook and ui.Hook.ONSCROLLWHEEL then
        tipRoot:Subscribe(ui.Hook.ONSCROLLWHEEL, onScrollWheel)
    end

    self.root = tipRoot
    self.iconSlot = iconSlot
    self.icon = tipIcon
    self.title = makeTipText(Theme.COL_GOLD, 8)
    self.sub = makeTipText(Theme.COL_WHITE, 28)
    self.lines = {}
    self._makeTipText = makeTipText

    return self
end

function Tooltip:show(windowRoot, isWindowVisible, titleText, subText, detailText, titleCol, objId, mouseX, mouseY)
    if not self.root or not isWindowVisible then
        return
    end

    local tipW = 460
    local itemTbl = id and (id.Item or id.Obj or id.Object)
    local isCoins = itemTbl and itemTbl.COINS and (tonumber(objId) == itemTbl.COINS)
    local hasIcon = Theme.bindItemSprite(self.icon, objId, isCoins and 10000 or 1)
    if self.iconSlot then
        self.iconSlot.hidden = not hasIcon
    end

    local textX = hasIcon and 50 or 10
    local hasSub = (subText ~= nil and subText ~= "")

    local lines = {}
    if type(detailText) == "table" then
        lines = detailText
    elseif detailText ~= nil and detailText ~= "" then
        for line in string.gmatch(detailText .. "\n", "(.-)[\r\n]") do
            table.insert(lines, line)
        end
    end

    local function measureLineW(str)
        if not str or str == "" then return 0 end
        return Theme.getStringPxWidth(str)
    end

    local maxTextW = measureLineW(titleText)
    if hasSub then
        maxTextW = math.max(maxTextW, measureLineW(subText))
    end
    local numLines = math.min(#lines, MAX_TOOLTIP_LINES)
    local hasDetails = false
    for i = 1, numLines do
        local entry = lines[i]
        local text = type(entry) == "table" and entry.text or entry
        if text ~= nil and text ~= "" then
            hasDetails = true
            maxTextW = math.max(maxTextW, measureLineW(text))
        end
    end

    local tipW = math.max(hasIcon and 64 or 40, math.min(460, math.ceil(textX + maxTextW + 16)))
    local availTxtW = math.max(20, tipW - textX - 10)
    local hTitle = Theme.measureWrappedTextHeight(titleText, availTxtW)

    self.title.colour = titleCol or Theme.COL_GOLD
    self.title.content = titleText
    self.title:SetPos(textX, 8)
    self.title:SetSize(-(textX + 10), hTitle, 1.0, 0)

    local currentY = 8 + hTitle
    if hasSub then
        local hSub = Theme.measureWrappedTextHeight(subText, availTxtW)
        self.sub.hidden = false
        self.sub.content = subText
        self.sub:SetPos(textX, currentY + 3)
        self.sub:SetSize(-(textX + 10), hSub, 1.0, 0)
        currentY = currentY + 3 + hSub
    else
        self.sub.hidden = true
        self.sub.content = ""
    end

    if hasDetails then
        currentY = currentY + 4
    end

    local totalPool = math.max(numLines, #self.lines)
    for i = 1, totalPool do
        local entry = (i <= numLines) and lines[i] or nil
        local text = type(entry) == "table" and entry.text or entry
        local explicitCol = type(entry) == "table" and entry.colour or nil
        local lineTxt = self.lines[i]
        if text ~= nil and text ~= "" then
            if not lineTxt and self._makeTipText then
                lineTxt = self._makeTipText(Theme.COL_CREAM, 48)
                self.lines[i] = lineTxt
            end
            if lineTxt then
                lineTxt.hidden = false
                lineTxt.content = text
                lineTxt.colour = explicitCol or getDetailLineColour(text)

                local hLine = Theme.measureWrappedTextHeight(text, availTxtW)
                lineTxt:SetPos(textX, currentY)
                lineTxt:SetSize(-(textX + 10), hLine, 1.0, 0)
                currentY = currentY + hLine + 2
            end
        elseif hasDetails and text == "" then
            if lineTxt then lineTxt.hidden = true end
            currentY = currentY + 4
        elseif lineTxt then
            lineTxt.hidden = true
        end
    end

    local minH = hasIcon and 52 or 24
    local tipH = math.max(minH, currentY + 8)

    local mx, my = mouseX, mouseY
    if type(mx) ~= "number" or type(my) ~= "number" then
        local fallbackX = (windowRoot and windowRoot.x or 100) + 120
        local fallbackY = (windowRoot and windowRoot.y or 100) + 120
        mx, my = Theme.getScaledMousePos(fallbackX, fallbackY)
    end
    local tx = math.floor(mx + 16)
    local ty = math.floor(my + 14)

    if self.parent and self.parent.width and self.parent.height and self.parent.width > 100 then
        if tx + tipW > self.parent.width - 8 then
            tx = math.max(8, math.floor(mx - tipW - 12))
        end
        if ty + tipH > self.parent.height - 8 then
            ty = math.max(8, math.floor(my - tipH - 10))
        end
    end

    self.root:SetPos(tx, ty)
    self.root:SetSize(tipW, tipH)
    self.root.hidden = false
    self.root:MoveToFront()
end

function Tooltip:hide()
    if self.root and not self.root.hidden then
        self.root.hidden = true
    end
    if self.iconSlot and not self.iconSlot.hidden then
        self.iconSlot.hidden = true
    end
    if self.icon and not self.icon.hidden then
        self.icon.hidden = true
    end
    if self.lines then
        for _, line in ipairs(self.lines) do
            line.hidden = true
        end
    end
end

function Tooltip:destroy()
    if self.root and self.root.Destroy then
        pcall(function() self.root:Destroy() end)
        self.root = nil
    end
end

-- ============================================================================
-- Domain-Specific Tooltip Builders
-- ============================================================================

function Tooltip.buildSyncBadgeTooltip(tracker, badgeKind)
    local status = tracker:getSyncStatus()
    local mode = tracker:getSourceMode()

    local s, name, iconObjId, openHint, contents, ignoreHint
    if badgeKind == "storage" then
        s = status.storage
        name = "Material Storage"
        iconObjId = Theme.STORAGE_ICON_OBJ_ID
        openHint = "Open Material Storage (at a workbench) or check Material storage information in your Archaeology journal to sync."
        contents = string.format("%d material types stored.", s.matTypes or 0)
        ignoreHint = "Click the Src button to include " .. name .. " in calculations."
    elseif badgeKind == "workbench" then
        s = status.workbench
        name = "Workbench Storage"
        iconObjId = Theme.WORKBENCH_ICON_OBJ_ID
        openHint = "Inspect Damaged artefact storage at an Archaeologist's workbench to sync."
        contents = string.format("%d damaged artefact types (%d total).", s.artTypes or 0, s.artTotal or 0)
        ignoreHint = "Toggle Workbench Storage in Settings to include it in calculations."
    else
        s = status.bank
        name = "Bank"
        iconObjId = Theme.BANK_ICON_OBJ_ID
        openHint = "Open your Bank to sync."
        contents = string.format("%d material types, %d damaged artefact types.", s.matTypes or 0, s.artTypes or 0)
        ignoreHint = "Click the Src button to include " .. name .. " in calculations."
    end

    if not s.enabled then
        return name .. ": Ignored",
            "Current source mode: " .. mode.label .. ".",
            ignoreHint,
            Theme.COL_MUTED,
            iconObjId
    elseif s.synced then
        return name .. ": Synced",
            "Read live this session. " .. contents,
            "Updates automatically while open. Changes made elsewhere (e.g. another device) need a resync.",
            Theme.COL_GREEN,
            iconObjId
    elseif s.cached then
        return name .. ": Cached",
            "Using data saved from a previous session. " .. contents,
            openHint .. " Counts may be out of date if changed on another device.",
            Theme.COL_AMBER,
            iconObjId
    else
        return name .. ": Not synced",
            "No data yet - " .. name .. " contents are not being counted.",
            openHint,
            Theme.COL_RED,
            iconObjId
    end
end

function Tooltip.buildCollectorsStatusTooltip(tracker)
    local list, syncedCount, totalCount, liveCount = tracker:getCollectorSyncStatuses()
    liveCount = liveCount or 0

    local titleText = string.format("Collector Sync Status (%d / %d)", syncedCount, totalCount)
    local titleCol = (liveCount == totalCount and totalCount > 0) and Theme.COL_GREEN
        or ((syncedCount > 0) and Theme.COL_AMBER or Theme.COL_RED)

    local subText
    if liveCount == totalCount and totalCount > 0 then
        subText = "All collectors synced live this session!"
    elseif syncedCount == totalCount and totalCount > 0 then
        subText = "Using cached collector data from a previous session. Carry your Archaeology journal or visit the Guild noticeboard to refresh."
    else
        subText = "Carry your Archaeology journal or visit the Guild noticeboard to automatically sync all collectors."
    end

    local lines = { "COLLECTORS:" }
    for _, c in ipairs(list or {}) do
        local col = c.synced and Theme.COL_GREEN or (c.cached and Theme.COL_AMBER or Theme.COL_RED)
        table.insert(lines, {
            text   = "  • " .. tostring(c.name),
            colour = col,
        })
    end

    table.insert(lines, "")
    table.insert(lines, "HOW TO SYNC:")
    table.insert(lines, "• Carry or equip your Archaeology Journal (syncs automatically), OR")
    table.insert(lines, "• Walk near the Collector Information Noticeboard at the Arch Guild.")
    table.insert(lines, "• All 13 collectors and turned-in artefacts sync at once!")

    return titleText, subText, lines, titleCol, Theme.BOARD_ICON_OBJ_ID
end

function Tooltip.buildCollectionRowTooltip(tracker, item)
    local col = item.data
    local prog = item.progress

    local title = string.format("%s (Level %d)", col.name, col.level)
    local targetN = (prog.targetCount and prog.targetCount > 0) and prog.targetCount or 1
    local isMultiTarget = targetN > 1

    local statusStr
    if prog.isReady then
        if isMultiTarget then
            statusStr = string.format("All %d Sets Ready to Turn In! (%d/%d)", targetN, prog.setsReady or targetN, targetN)
        else
            statusStr = string.format("All %d Ready to Turn In!", prog.totalCount)
        end
    else
        local parts = {}
        if (prog.submittedCount or 0) > 0 then
            table.insert(parts, string.format("%d In", prog.submittedCount))
        end
        if (prog.restoredOnlyCount or 0) > 0 then
            table.insert(parts, string.format("%d Restored", prog.restoredOnlyCount))
        end
        if (prog.damagedOnlyCount or 0) > 0 then
            table.insert(parts, string.format("%d Dmg", prog.damagedOnlyCount))
        end
        local missing = (prog.totalCount or 0) - (prog.haveCount or 0)
        if missing > 0 then
            table.insert(parts, string.format("%d Missing", missing))
        end
        statusStr = string.format("%d/%d possessed (%s)", prog.haveCount or 0, prog.totalCount or 0, table.concat(parts, ", "))
    end
    if prog.isCompleted then
        statusStr = statusStr .. " [Completed]"
    end

    local playerLvl = (tracker and tracker.getPlayerArchLevel and tracker:getPlayerArchLevel()) or 120
    local colMaxLvl = col.level or 1
    local canCompleteByLevel = (colMaxLvl <= playerLvl)
    local gatherableCount = 0
    for _, a in ipairs(prog.artefacts or {}) do
        local artDef = Artefacts and Artefacts.findRestoredByName and Artefacts.findRestoredByName(a.name)
        if not artDef or (artDef.level or 1) <= playerLvl then
            gatherableCount = gatherableCount + 1
        end
    end

    local sub = string.format("Collector: %s | %s", col.collector, statusStr)
    if not canCompleteByLevel then
        sub = string.format("%s | Can gather %d/%d (Lv %d to finish)", sub, gatherableCount, prog.totalCount or 0, colMaxLvl)
    end

    local details = {}
    local colLoc = col.location or (Collections and Collections.getCollectorLocation and Collections.getCollectorLocation(col.collector)) or "Archaeology Guild"
    table.insert(details, string.format("Hand-In Location: %s", colLoc))
    if not canCompleteByLevel then
        table.insert(details, string.format("Level Status: Partial (%d/%d artefacts gatherable at Lv %d; Lv %d required to complete)",
            gatherableCount, prog.totalCount or 0, playerLvl, colMaxLvl))
    end
    table.insert(details, string.format("Collection Status: %s", statusStr))

    if isMultiTarget then
        table.insert(details, string.format("Planned Completions: %d target | %d sets ready to turn in", targetN, prog.setsReady or 0))
        table.insert(details, string.format("Max Owned Piece: %d (damaged + restored)", prog.maxOwned or 0))
    elseif (prog.maxOwned or 0) > 1 then
        if prog.isTargeted then
            table.insert(details, string.format("Max Owned Piece: %d (use 'Target Max' in toolbar to max)", prog.maxOwned))
        else
            table.insert(details, string.format("Max Owned Piece: %d (track & use 'Target Max' in toolbar)", prog.maxOwned))
        end
    end
    table.insert(details, "")

    local isTetra = string.find(string.lower(col.recurringReward or ""), "tetra", 1, true)
        or string.find(string.lower(col.oneTimeReward or ""), "tetra", 1, true)
        or string.find(string.lower(col.specialBenefit or ""), "tetra", 1, true)
    if isTetra then
        if isMultiTarget then
            table.insert(details, string.format("Tetracompass: Awards %d Tetracompass Pieces (%d per completion)!", targetN, 1))
        else
            table.insert(details, "Tetracompass: Awards a Tetracompass Piece on completion!")
        end
    end
    if col.specialBenefit and col.specialBenefit ~= "" then
        table.insert(details, string.format("Power/Benefit: %s", col.specialBenefit))
    end
    if col.oneTimeReward and col.oneTimeReward ~= "" then
        table.insert(details, string.format("One-Time: %s", col.oneTimeReward))
    end
    if col.recurringReward and col.recurringReward ~= "" then
        table.insert(details, string.format("Recurring: %s", col.recurringReward))
    end
    if col.chronotes and col.chronotes ~= "" then
        table.insert(details, string.format("Chronotes: %s", col.chronotes))
    end

    table.insert(details, "")
    table.insert(details, string.format("Required Artefacts (%d):", prog.totalCount))

    for _, a in ipairs(prog.artefacts or {}) do
        local artDef = (Artefacts and Artefacts.findRestoredByName and Artefacts.findRestoredByName(a.name))
            or (Artefacts and Artefacts.findByName and Artefacts.findByName(a.name))
        local reqArtLvl = (artDef and artDef.level) or 1
        local lvlLockTag = (reqArtLvl > playerLvl) and string.format(" [Locked - Need Lv %d]", reqArtLvl) or ""
        local totalOwned = (a.damagedCount or 0) + (a.restoredCount or 0)
        local locParts = {}
        if (a.bagRestored or 0) > 0 then table.insert(locParts, string.format("%d restored bag", a.bagRestored)) end
        if (a.bankRestored or 0) > 0 then table.insert(locParts, string.format("%d restored bank", a.bankRestored)) end
        if (a.bagDamaged or 0) > 0 then table.insert(locParts, string.format("%d dmg bag", a.bagDamaged)) end
        if (a.bobDamaged or 0) > 0 then table.insert(locParts, string.format("%d dmg bob", a.bobDamaged)) end
        if (a.bankDamaged or 0) > 0 then table.insert(locParts, string.format("%d dmg bank", a.bankDamaged)) end
        if (a.benchDamaged or 0) > 0 then table.insert(locParts, string.format("%d dmg bench", a.benchDamaged)) end

        local breakdown = (#locParts > 0) and (" (" .. table.concat(locParts, ", ") .. ")") or ""

        if isMultiTarget then
            local targetNeeded = targetN - (a.isSubmitted and 1 or 0)
            local stillNeed = math.max(0, targetNeeded - totalOwned)
            local subTag = a.isSubmitted and " [1 turned in]" or ""

            if stillNeed == 0 then
                table.insert(details, string.format("  • %s%s: %d owned%s%s -> Target met!", a.name, lvlLockTag, totalOwned, subTag, breakdown))
            else
                table.insert(details, string.format("  • %s%s: %d owned%s%s -> Need %d more", a.name, lvlLockTag, totalOwned, subTag, breakdown, stillNeed))
            end
        else
            if a.isSubmitted then
                table.insert(details, string.format("  %s%s: Handed in to collector%s", a.name, lvlLockTag, breakdown))
            elseif a.restoredCount and a.restoredCount > 0 then
                local locStr
                if (a.bagRestored or 0) > 0 and (a.bankRestored or 0) > 0 then
                    locStr = string.format("%d in Bag, %d in Bank", a.bagRestored, a.bankRestored)
                elseif (a.bagRestored or 0) > 0 then
                    locStr = string.format("%d in Bag", a.bagRestored)
                else
                    locStr = string.format("%d in Bank", a.bankRestored or a.restoredCount)
                end
                table.insert(details, string.format("  %s%s: Restored (%s)", a.name, lvlLockTag, locStr))
            elseif a.damagedCount and a.damagedCount > 0 then
                local parts = {}
                if (a.bagDamaged or 0) > 0 then table.insert(parts, string.format("%d in Bag", a.bagDamaged)) end
                if (a.bankDamaged or 0) > 0 then table.insert(parts, string.format("%d in Bank", a.bankDamaged)) end
                if (a.benchDamaged or 0) > 0 then table.insert(parts, string.format("%d in Workbench", a.benchDamaged)) end
                local locStr = (#parts > 0) and table.concat(parts, ", ") or string.format("%d in Bank", a.damagedCount)
                table.insert(details, string.format("  %s%s: Damaged (%s)", a.name, lvlLockTag, locStr))
            else
                table.insert(details, string.format("  %s%s: Missing", a.name, lvlLockTag))
            end
        end
    end

    local titleCol = Theme.COL_GOLD
    if col.benefitType == "relic" then
        titleCol = Theme.COL_CYAN
    elseif col.benefitType == "weapon" then
        titleCol = Theme.COL_GOLD
    elseif col.benefitType == "mystery" then
        titleCol = Theme.COL_AMBER
    end

    return title, sub, table.concat(details, "\n"), titleCol, Theme.STORAGE_ICON_OBJ_ID
end

function Tooltip.buildArtefactRowTooltip(tracker, item)
    local art = item.artefact
    local objId = art and (art.restoredId or art.id)
    local title = string.format("%s (Lv %d) | %s XP | %s Chronotes",
        art.name, art.level or 1, Utils.formatInt(art.xp), Utils.formatInt(art.chronotes))
    local locStr = art.location or "Archaeology"
    local ownedDamaged = item.ownedDamaged or ((item.inBag or 0) + (item.inBob or 0) + (item.inBank or 0) + (item.inBench or 0))
    local bagRestored = item.bagRestored or (tracker and tracker.backpackRestored and tracker.backpackRestored[art.name]) or 0
    local bankRestored = item.bankRestored or (tracker and tracker.bankRestored and tracker.bankRestored[art.name]) or 0
    local totalRestored = bagRestored + bankRestored
    local statusStr = item.statusText or (item.excluded and "Excluded" or "Ready")

    local damagedStr = (item.inBob or 0) > 0
        and string.format("Damaged: %d (Bag: %d, BoB: %d, Bench: %d, Bank: %d)",
            ownedDamaged, item.inBag or 0, item.inBob or 0, item.inBench or 0, item.inBank or 0)
        or string.format("Damaged: %d (Bag: %d, Bench: %d, Bank: %d)",
            ownedDamaged, item.inBag or 0, item.inBench or 0, item.inBank or 0)
    local ownedBreakdown
    if totalRestored > 0 and ownedDamaged > 0 then
        ownedBreakdown = string.format(
            "Restored: %d (Bag: %d, Bank: %d) | %s",
            totalRestored, bagRestored, bankRestored, damagedStr
        )
    elseif totalRestored > 0 then
        ownedBreakdown = string.format(
            "Restored: %d (Bag: %d, Bank: %d)",
            totalRestored, bagRestored, bankRestored
        )
    else
        ownedBreakdown = damagedStr
    end

    local sub = string.format(
        "Status: %s | Location: %s | %s",
        statusStr, locStr, ownedBreakdown
    )
    local reqParts = {}
    local restoreMult = (item.toRestoreCount ~= nil) and item.toRestoreCount or item.effectiveCount
    local detail
    if restoreMult <= 0 and item.effectiveCount > 0 then
        detail = "Materials: None needed (already restored)"
    else
        local mult = math.max(1, restoreMult > 0 and restoreMult or 1)
        for _, req in ipairs(art.materials or {}) do
            local owned = tracker:getOwnedMaterialCount(req.name)
            local needed = req.count * mult
            table.insert(reqParts, string.format("%s (%s/%s)", req.name, Utils.formatInt(owned), Utils.formatInt(needed)))
        end
        detail = string.format("Materials (%dx): %s", mult, table.concat(reqParts, ", "))
    end
    local playerLvl = (tracker and tracker.getPlayerArchLevel and tracker:getPlayerArchLevel()) or 120
    local artLvl = art.level or 1
    local categoryStr = Artefacts and Artefacts.getCategory and Artefacts.getCategory(art) or "Miscellaneous"
    local lvlWarnLine = (artLvl > playerLvl)
        and string.format("\nLevel Requirement: Lv %d required (Your Lv %d - Cannot gather yet)", artLvl, playerLvl)
        or ""
    if item.colNames and #item.colNames > 0 then
        detail = string.format("Category: %s | Status: %s%s\nTargeted by: %s\n%s", categoryStr, statusStr, lvlWarnLine, table.concat(item.colNames, ", "), detail)
    else
        detail = string.format("Category: %s | Status: %s%s\n%s", categoryStr, statusStr, lvlWarnLine, detail)
    end
    return title, sub, detail, Theme.COL_GOLD, objId
end

function Tooltip.buildMaterialRowTooltip(item)
    local mat = item.material
    local objId = mat and mat.id
    local lvlStr = (mat and mat.isArchMaterial == false) and "Secondary" or ("Lv " .. tostring((mat and mat.level) or 1))
    local title = string.format("%s (%s)", item.name, lvlStr)
    local locStr = (mat and mat._cachedLoc and mat._cachedLoc ~= "-") and mat._cachedLoc or "None / Secondary"
    local remText = "Ready"
    if item.short > 0 then
        remText = Utils.formatInt(item.short)
    elseif item.needsWithdraw and (item.withdrawNeeded or 0) > 0 then
        local hasBank = (item.ownedBank or 0) > 0
        local hasBob  = (item.ownedBob or 0) > 0
        local srcStr  = (hasBank and hasBob and "Bank/BoB") or (hasBob and "BoB") or "Bank"
        remText = string.format("Withdraw %s from %s", Utils.formatInt(item.withdrawNeeded), srcStr)
    end
    local sub = string.format(
        "Owned: %s (Bag: %s, BoB: %s, Storage: %s, Bank: %s) | Req: %s | Remaining: %s",
        Utils.formatInt(item.owned),
        Utils.formatInt(item.ownedBag or 0),
        Utils.formatInt(item.ownedBob or 0),
        Utils.formatInt(item.ownedStorage or 0),
        Utils.formatInt(item.ownedBank or 0),
        Utils.formatInt(item.required),
        remText
    )
    local detail = string.format("Locations: %s", locStr)
    return title, sub, detail, Theme.COL_GOLD, objId
end

return Tooltip
