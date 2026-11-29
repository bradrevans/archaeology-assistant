-- tracker.lua
-- Core state coordinator for Archaeology Assistant.
-- Delegates persistence, inventory scanning, Interface 657 noticeboard scanning, and chat parsing
-- to single-responsibility modules under core/.

local Materials          = require("data/materials")
local Artefacts          = require("data/artefacts")
local Collections        = require("data/collections")
local DB                 = require("core/db")
local Utils              = require("core/utils")
local InventoryScanner   = require("core/inventory_scanner")
local NoticeboardScanner = require("core/noticeboard_scanner")
local ChatParser         = require("core/chat_parser")
local CollectionTracker  = require("core/collection_tracker")
local DeficitCalculator  = require("core/deficit_calculator")

local Tracker = {}
Tracker.__index = Tracker

Tracker.SOURCE_MODES = {
    { id = "ALL",        label = "All (Bag + Storage + Bank)", shortLabel = "Src: All",      useBag = true,  useStorage = true,  useBank = true  },
    { id = "BAG_STOR",   label = "Backpack + Storage",         shortLabel = "Src: Bag+Stor", useBag = true,  useStorage = true,  useBank = false },
    { id = "STOR_ONLY",  label = "Material Storage Only",      shortLabel = "Src: Storage",  useBag = false, useStorage = true,  useBank = false },
    { id = "BAG_ONLY",   label = "Backpack Only",              shortLabel = "Src: Backpack", useBag = true,  useStorage = false, useBank = false },
}

local countMapEntries = InventoryScanner.countMapEntries

--- Resolves the canonical damaged item name for a restored artefact name.
local function resolveDamagedKey(artName)
    if not artName then return "" end
    local art = Artefacts and Artefacts.findByName and Artefacts.findByName(artName)
    return (art and art.damagedName) or (artName .. " (damaged)")
end

function Tracker:loadPersistedState()
    self.activeAccountKey = DB.refreshAccount()

    self.sourceModeIndex = 1
    self.includeMode = DB.get("arch_include_mode", "ALL") -- "ALL" | "ONE" | "ZERO"
    self.includeDuplicates = (self.includeMode == "ALL")
    self.artefactFilter = DB.get("arch_art_filter", "ALL") -- "ALL" | "TARGETED" | "OWNED"
    self.matFilter = DB.get("arch_mat_filter", nil)
    if self.matFilter ~= "all" and self.matFilter ~= "short" and self.matFilter ~= "actionable" then
        self.matFilter = ((tonumber(DB.get("arch_short_only", 0)) or 0) == 1) and "short" or "all"
    end
    self.shortOnly = (self.matFilter == "short")

    -- Individual container source toggles
    self.srcBag       = DB.getBool("arch_src_bag", true)
    self.srcStorage   = DB.getBool("arch_src_storage", true)
    self.srcBank      = DB.getBool("arch_src_bank", true)
    self.srcWorkbench = DB.getBool("arch_src_workbench", true)
    self.srcBob       = DB.getBool("arch_src_bob", true)

    -- Level requirement filtering ("partial" = can gather >=1 artefact [default], "complete" = full collection level met, "all" = show all)
    local savedLevelMode = DB.get("arch_level_filter_mode", nil)
    if savedLevelMode == "partial" or savedLevelMode == "complete" or savedLevelMode == "all" then
        self.levelFilterMode = savedLevelMode
    elseif self.activeAccountKey and DB.get("arch_filter_by_level_init", nil) == nil then
        self.levelFilterMode = "partial"
        DB.set("arch_level_filter_mode", "partial")
        DB.setBool("arch_filter_by_level", true)
        DB.set("arch_filter_by_level_init", 1)
    else
        local legacyBool = DB.getBool("arch_filter_by_level", true)
        self.levelFilterMode = legacyBool and "partial" or "all"
        DB.set("arch_level_filter_mode", self.levelFilterMode)
    end
    self.filterByLevel = (self.levelFilterMode ~= "all")
    self.playerArchLevel = tonumber(DB.get("arch_player_level", 0)) or 0

    self.excludedArtefacts    = DB.deserializeCountMap(DB.get("arch_excluded_artefacts", ""))
    self.customArtefactCounts = DB.deserializeCountMap(DB.get("arch_custom_art_counts", ""))

    self.backpackArtefacts = {}
    self.bankArtefacts     = DB.deserializeCountMap(DB.get("arch_bank_artefacts", ""))

    -- Archaeologist's workbench damaged artefact storage
    self.workbenchArtefacts  = DB.deserializeCountMap(DB.get("arch_workbench_artefacts", ""))
    self.workbenchInvId      = tonumber(DB.get("arch_workbench_inv_id", -1)) or -1
    self.workbenchSyncedLive = false
    self.workbenchHasCache   = countMapEntries(self.workbenchArtefacts) > 0
        or (tonumber(DB.get("arch_workbench_synced", 0)) or 0) == 1

    self.backpackRestored = {}
    self.bankRestored     = DB.deserializeCountMap(DB.get("arch_bank_restored", ""))

    if self.bankArtefacts and (self.bankArtefacts["Tetracompass (unpowered)"] or 0) > 0 then
        local legacyTetra = self.bankArtefacts["Tetracompass (unpowered)"]
        self.bankArtefacts["Tetracompass (unpowered)"] = nil
        self.bankRestored["Tetracompass (unpowered)"] = math.max(self.bankRestored["Tetracompass (unpowered)"] or 0, legacyTetra)
        DB.set("arch_bank_artefacts", DB.serializeCountMap(self.bankArtefacts))
        DB.set("arch_bank_restored", DB.serializeCountMap(self.bankRestored))
    end

    self.completedCollections        = DB.deserializeCountMap(DB.get("arch_completed_collections", ""))
    self.targetedCollections         = DB.deserializeCountMap(DB.get("arch_targeted_collections", ""))
    self.collectionRememberedCounts  = DB.deserializeCountMap(DB.get("arch_col_remembered_counts", ""))
    self.submittedArtefacts          = DB.deserializeSubmittedMap(DB.get("arch_submitted_artefacts", ""))
    self.scannedCollectors     = DB.deserializeCountMap(DB.get("arch_scanned_collectors", ""))
    self.liveScannedCollectors = {}

    self.backpackMaterials = {}
    self.storageMaterials  = DB.deserializeCountMap(DB.get("arch_storage_materials", ""))
    self.bankMaterials     = DB.deserializeCountMap(DB.get("arch_bank_materials", ""))
    self.bobMaterials      = DB.deserializeCountMap(DB.get("arch_bob_materials", ""))
    self.bobArtefacts      = DB.deserializeCountMap(DB.get("arch_bob_artefacts", ""))
    self.bobInvId          = tonumber(DB.get("arch_bob_inv_id", -1)) or -1
    self.bobInvLive        = false

    local storEntries = countMapEntries(self.storageMaterials)
    local bankEntries = countMapEntries(self.bankMaterials) + countMapEntries(self.bankArtefacts)

    self.storageInvId = tonumber(DB.get("arch_storage_inv_id", -1)) or -1
    self.bankInvId    = tonumber(DB.get("arch_bank_inv_id", -1)) or -1
    self.storageActionTicks        = 0
    self.pendingJournalStorageScan = false
    self.workbenchActionTicks      = 0
    self.pendingWorkbenchScan      = false

    -- Guard against cached storage corruption caused by inspecting a damaged artefact in an older session
    if storEntries > 0 and storEntries <= 5 then
        if InventoryScanner.isArtefactRecipeContainer(self.storageMaterials, storEntries)
            or (DB.get("arch_storage_synced", 0) == 0 and bankEntries > 0) then
            self.storageMaterials = {}
            storEntries = 0
            DB.set("arch_storage_materials", "")
            DB.set("arch_storage_synced", 0)
        end
    end

    local itemTbl = id and (id.Item or id.Obj or id.Object)
    self.storageIconObjId  = itemTbl and itemTbl.ARCH_JOURNAL or nil
    self.bankIconObjId     = itemTbl and itemTbl.COINS or nil
    self.storageSyncedLive = false
    self.bankSyncedLive    = false
    self.boardSyncedLive   = false

    -- Purge storage if it was falsely populated with an exact duplicate copy of Bank
    local isBankDuplicate = (storEntries > 0 and bankEntries > 0)
    if isBankDuplicate then
        for matName, storCount in pairs(self.storageMaterials) do
            if (self.bankMaterials[matName] or 0) ~= storCount then
                isBankDuplicate = false
                break
            end
        end
    end
    if isBankDuplicate then
        self.storageMaterials = {}
        storEntries = 0
        DB.set("arch_storage_materials", "")
        DB.set("arch_storage_synced", 0)
    end

    self.storageHasCache = (storEntries > 0)
    self.bankHasCache    = (bankEntries > 0)

    local hasSubmissions = false
    for _, colSub in pairs(self.submittedArtefacts or {}) do
        for _, v in pairs(colSub or {}) do
            if v then hasSubmissions = true; break end
        end
        if hasSubmissions then break end
    end
    local savedBoardCache = (tonumber(DB.get("arch_board_has_cache", 0)) or 0) == 1
    self.boardHasCache = savedBoardCache or hasSubmissions
    self.lastAction    = nil
    self.lastCollectorNpc = nil
    self._cachedColTargets = nil
    self._cachedNeededCounts = nil
    self._cachedArtByDamaged = nil
    self.prevBackpackMaterials = nil
    self.prevBackpackArtefacts = nil
    self.prevBackpackRestored = nil

    self.lastResult = {
        artefacts                 = {},
        materials                 = {},
        filteredMaterials         = {},
        totalArtefacts            = 0,
        uniqueArtefacts           = 0,
        restorableArtefacts       = 0,
        totalXp                   = 0,
        totalChronotes            = 0,
        distinctMaterialsRequired = 0,
        distinctMaterialsShort    = 0,
        totalMaterialsShort       = 0,
    }
end

function Tracker.new()
    local self = setmetatable({}, Tracker)
    self:loadPersistedState()
    pcall(function() self:syncCollectionsDoneStatus() end)
    return self
end

-- =========================================================================
-- Source Modes, Filters, Exclusions, and Custom Quantities
-- =========================================================================

function Tracker:getSourceMode()
    local b = self.srcBag ~= false
    local s = self.srcStorage ~= false
    local k = self.srcBank ~= false
    if b and s and k then
        return { id = "ALL", label = "All (Bag + Storage + Bank)", shortLabel = "Src: All", useBag = true, useStorage = true, useBank = true }
    elseif b and s and not k then
        return { id = "BAG_STOR", label = "Backpack + Storage", shortLabel = "Src: Bag+Stor", useBag = true, useStorage = true, useBank = false }
    elseif not b and s and not k then
        return { id = "STOR_ONLY", label = "Material Storage Only", shortLabel = "Src: Storage", useBag = false, useStorage = true, useBank = false }
    elseif b and not s and not k then
        return { id = "BAG_ONLY", label = "Backpack Only", shortLabel = "Src: Backpack", useBag = true, useStorage = false, useBank = false }
    else
        local parts = {}
        if b then table.insert(parts, "Bag") end
        if s then table.insert(parts, "Stor") end
        if k then table.insert(parts, "Bank") end
        local shortStr = #parts > 0 and ("Src: " .. table.concat(parts, "+")) or "Src: None"
        return { id = "CUSTOM", label = shortStr, shortLabel = shortStr, useBag = b, useStorage = s, useBank = k }
    end
end

function Tracker:getWorkbenchArtefactTotal()
    local total = 0
    for _, v in pairs(self.workbenchArtefacts or {}) do
        total = total + (tonumber(v) or 0)
    end
    return total
end

function Tracker:getSyncStatus()
    local mode           = self:getSourceMode()
    local storEntries    = countMapEntries(self.storageMaterials)
    local bankMatEntries = countMapEntries(self.bankMaterials)
    local bankArtEntries = countMapEntries(self.bankArtefacts)

    local submittedCount = 0
    for _, colSub in pairs(self.submittedArtefacts or {}) do
        for _, v in pairs(colSub or {}) do
            if v then submittedCount = submittedCount + 1 end
        end
    end
    local completedCount = countMapEntries(self.completedCollections)

    return {
        storage = {
            synced   = self.storageSyncedLive == true,
            cached   = (not self.storageSyncedLive) and (self.storageHasCache or storEntries > 0),
            enabled  = self.srcStorage ~= false,
            matTypes = storEntries,
        },
        bank = {
            synced   = self.bankSyncedLive == true,
            cached   = (not self.bankSyncedLive) and (self.bankHasCache or (bankMatEntries + bankArtEntries) > 0),
            enabled  = self.srcBank ~= false,
            matTypes = bankMatEntries,
            artTypes = bankArtEntries,
        },
        workbench = {
            synced   = self.workbenchSyncedLive == true,
            cached   = (not self.workbenchSyncedLive) and (self.workbenchHasCache == true),
            enabled  = self.srcWorkbench ~= false,
            artTypes = countMapEntries(self.workbenchArtefacts),
            artTotal = self:getWorkbenchArtefactTotal(),
        },
        board = {
            synced         = self.boardSyncedLive == true,
            cached         = (not self.boardSyncedLive) and (self.boardHasCache == true),
            enabled        = true,
            completedCount = completedCount,
            submittedCount = submittedCount,
        },
    }
end

function Tracker:toggleSource(sourceName)
    local s = string.lower(tostring(sourceName or ""))
    if s == "bag" or s == "backpack" then
        self.srcBag = not self.srcBag
        DB.setBool("arch_src_bag", self.srcBag)
    elseif s == "storage" or s == "material_storage" then
        self.srcStorage = not self.srcStorage
        DB.setBool("arch_src_storage", self.srcStorage)
    elseif s == "bank" then
        self.srcBank = not self.srcBank
        DB.setBool("arch_src_bank", self.srcBank)
    elseif s == "workbench" or s == "bench" then
        self.srcWorkbench = not self.srcWorkbench
        DB.setBool("arch_src_workbench", self.srcWorkbench)
    elseif s == "bob" or s == "familiar" then
        self.srcBob = not self.srcBob
        DB.setBool("arch_src_bob", self.srcBob)
    end
    return self:recalculate()
end

function Tracker:isSourceEnabled(sourceName)
    local s = string.lower(tostring(sourceName or ""))
    if s == "bag" or s == "backpack" then return self.srcBag ~= false end
    if s == "storage" or s == "material_storage" then return self.srcStorage ~= false end
    if s == "bank" then return self.srcBank ~= false end
    if s == "workbench" or s == "bench" then return self.srcWorkbench ~= false end
    if s == "bob" or s == "familiar" then return self.srcBob ~= false end
    return true
end

function Tracker:setLevelFilterMode(modeId)
    if modeId ~= "partial" and modeId ~= "complete" and modeId ~= "all" then
        modeId = "partial"
    end
    self.levelFilterMode = modeId
    self.filterByLevel = (modeId ~= "all")
    DB.set("arch_level_filter_mode", modeId)
    DB.setBool("arch_filter_by_level", self.filterByLevel)
    return self:recalculate()
end

function Tracker:toggleFilterByLevel()
    local nextMode = (self.levelFilterMode == "partial" and "complete")
        or (self.levelFilterMode == "complete" and "all")
        or "partial"
    return self:setLevelFilterMode(nextMode)
end

function Tracker:detectPlayerArchLevel()
    local detected = nil
    local saved = tonumber(DB.get("arch_player_level", 0)) or 0
    local inGame = false

    -- 1. Direct RS3 Engine native player skill level API
    pcall(function()
        if Player and Player.GetLevelGameplay then
            if Player.GetEntity and Player.GetEntity() then
                inGame = true
            elseif PlayerList and PlayerList.Self and PlayerList.Self() then
                inGame = true
            end
            local archSkill = (SkillType and (SkillType.ARCHAEOLOGY or SkillType.Archaeology))
                or (SkillType and SkillType.FromID and SkillType.FromID(27))
                or 27
            local lvl = Player.GetLevelGameplay(archSkill)
            if type(lvl) == "number" and lvl >= 1 and lvl <= 120 then
                if lvl > 1 or saved <= 1 or inGame then
                    detected = lvl
                else
                    -- Ignore transient level 1 during lobby/login when a higher level is already saved
                    detected = saved
                end
            end
        end
    end)

    if detected and detected >= 1 and detected <= 120 then
        if self.playerArchLevel ~= detected then
            self.playerArchLevel = detected
            if detected > 1 or saved <= 1 or inGame then
                DB.set("arch_player_level", detected)
            end
            print(string.format("[Archaeology Assistant] Synced player Archaeology level: %d", detected))
        end
        return detected
    end

    -- 2. Fallback: Scan Artefacts across all containers and history
    local maxArtLvl = 1
    local function checkArt(artName)
        if not artName then return end
        local art = Artefacts and Artefacts.findByName and Artefacts.findByName(artName)
        if art and art.level and art.level > maxArtLvl then
            maxArtLvl = art.level
        end
    end

    for artName, count in pairs(self.backpackRestored or {}) do if count > 0 then checkArt(artName) end end
    for artName, count in pairs(self.bankRestored or {}) do if count > 0 then checkArt(artName) end end
    for damagedName, count in pairs(self.backpackArtefacts or {}) do
        if count > 0 then
            local baseName = string.gsub(damagedName, "%s*%(damaged%)", "")
            checkArt(baseName)
        end
    end
    for damagedName, count in pairs(self.bankArtefacts or {}) do
        if count > 0 then
            local baseName = string.gsub(damagedName, "%s*%(damaged%)", "")
            checkArt(baseName)
        end
    end
    for damagedName, count in pairs(self.benchArtefacts or {}) do
        if count > 0 then
            local baseName = string.gsub(damagedName, "%s*%(damaged%)", "")
            checkArt(baseName)
        end
    end

    -- Check submitted artefacts (all 13 collectors)
    for colName, artMap in pairs(self.submittedArtefacts or {}) do
        if type(artMap) == "table" then
            for artName, subbed in pairs(artMap) do
                if subbed then checkArt(artName) end
            end
        end
    end

    -- Check completed collections
    for colName, count in pairs(self.completedCollections or {}) do
        if count and count > 0 then
            local col = Collections and Collections.findByName and Collections.findByName(colName)
            if col and col.level and col.level > maxArtLvl then
                maxArtLvl = col.level
            end
        end
    end

    -- Check material storage materials (excavation level)
    local maxMatLvl = 1
    for matName, count in pairs(self.storageMaterials or {}) do
        if count and count > 0 then
            local mat = Materials and Materials.get and Materials.get(matName)
            if mat and mat.isArchMaterial and mat.level and mat.level > maxMatLvl then
                maxMatLvl = mat.level
            end
        end
    end

    local baseline = math.max(maxArtLvl, maxMatLvl)
    local saved = tonumber(DB.get("arch_player_level", 0)) or 0
    if saved == 120 and baseline < 120 then
        saved = 0
    end

    local finalLvl = math.max(baseline, saved, 1)
    if finalLvl > saved then
        DB.set("arch_player_level", finalLvl)
    end
    self.playerArchLevel = finalLvl
    return finalLvl
end

function Tracker:getPlayerArchLevel()
    if Player and Player.GetLevelGameplay then
        return self:detectPlayerArchLevel()
    end
    if not self.playerArchLevel or self.playerArchLevel <= 1 then
        return self:detectPlayerArchLevel()
    end
    return self.playerArchLevel
end

function Tracker:setPlayerArchLevel(lvl)
    local n = math.max(1, math.min(120, tonumber(lvl) or 1))
    self.playerArchLevel = n
    DB.set("arch_player_level", n)
    return self:recalculate()
end

function Tracker:setSourceMode(modeId)
    local targetId = string.upper(tostring(modeId or ""))
    for idx, mode in ipairs(Tracker.SOURCE_MODES) do
        if string.upper(mode.id) == targetId then
            self.sourceModeIndex = idx
            self.srcBag = mode.useBag
            self.srcStorage = mode.useStorage
            self.srcBank = mode.useBank
            DB.setBool("arch_src_bag", self.srcBag)
            DB.setBool("arch_src_storage", self.srcStorage)
            DB.setBool("arch_src_bank", self.srcBank)
            DB.set("arch_source_mode_idx", self.sourceModeIndex)
            return self:recalculate()
        end
    end
    if targetId == "ALL" then
        self.sourceModeIndex = 1
    elseif targetId == "STORAGE" or targetId == "BAG_STOR" or targetId == "STOR" or targetId == "BANK" then
        self.sourceModeIndex = 2
    elseif targetId == "STOR_ONLY" then
        self.sourceModeIndex = 3
    elseif targetId == "BAG" or targetId == "BAG_ONLY" then
        self.sourceModeIndex = 4
    end
    local mode = Tracker.SOURCE_MODES[self.sourceModeIndex]
    if mode then
        self.srcBag = mode.useBag
        self.srcStorage = mode.useStorage
        self.srcBank = mode.useBank
        DB.setBool("arch_src_bag", self.srcBag)
        DB.setBool("arch_src_storage", self.srcStorage)
        DB.setBool("arch_src_bank", self.srcBank)
    end
    DB.set("arch_source_mode_idx", self.sourceModeIndex)
    return self:recalculate()
end

function Tracker:cycleSourceMode()
    self.sourceModeIndex = (self.sourceModeIndex % #Tracker.SOURCE_MODES) + 1
    local mode = Tracker.SOURCE_MODES[self.sourceModeIndex]
    if mode then
        self.srcBag = mode.useBag
        self.srcStorage = mode.useStorage
        self.srcBank = mode.useBank
        DB.setBool("arch_src_bag", self.srcBag)
        DB.setBool("arch_src_storage", self.srcStorage)
        DB.setBool("arch_src_bank", self.srcBank)
    end
    DB.set("arch_source_mode_idx", self.sourceModeIndex)
    return self:recalculate()
end

function Tracker:hasCustomCounts()
    return countMapEntries(self.customArtefactCounts) > 0
end

function Tracker:setIncludeMode(mode)
    if mode ~= "ALL" and mode ~= "ONE" and mode ~= "ZERO" then
        mode = "ALL"
    end
    self.includeMode = mode
    self.includeDuplicates = (mode == "ALL")
    self.excludedArtefacts = {}
    self.customArtefactCounts = {}

    DB.set("arch_include_mode", self.includeMode)
    DB.set("arch_include_dupes", self.includeDuplicates and 1 or 0)
    DB.set("arch_excluded_artefacts", "")
    DB.set("arch_custom_art_counts", "")
    return self:recalculate()
end

function Tracker:cycleDuplicates()
    local nextMode = "ALL"
    if not (self:hasCustomCounts() or countMapEntries(self.excludedArtefacts) > 0) then
        if self.includeMode == "ALL" then
            nextMode = "ONE"
        elseif self.includeMode == "ONE" then
            nextMode = "ZERO"
        end
    end
    return self:setIncludeMode(nextMode)
end

function Tracker:toggleDuplicates()
    return self:cycleDuplicates()
end

function Tracker:cycleDuplicatesThreshold()
    return self:cycleDuplicates()
end

function Tracker:setArtefactFilter(mode)
    if mode ~= "ALL" and mode ~= "TARGETED" and mode ~= "OWNED" then
        mode = "ALL"
    end
    self.artefactFilter = mode
    DB.set("arch_art_filter", self.artefactFilter)
    return self:recalculate()
end

function Tracker:cycleArtefactFilter()
    local nextMode = "ALL"
    if self.artefactFilter == "ALL" then
        nextMode = "TARGETED"
    elseif self.artefactFilter == "TARGETED" then
        nextMode = "OWNED"
    end
    return self:setArtefactFilter(nextMode)
end

function Tracker:getArtefactFilterLabel()
    if self.artefactFilter == "TARGETED" then
        return "Show: Tracked"
    elseif self.artefactFilter == "OWNED" then
        return "Show: Owned"
    end
    return "Show: All"
end

function Tracker:getDuplicatesLabel()
    if self:hasCustomCounts() then
        return "Dupes: Custom"
    elseif self.includeMode == "ZERO" then
        return "Include: 0"
    elseif self.includeMode == "ONE" or not self.includeDuplicates then
        return "Dupes: 1x"
    end
    return "Dupes: All"
end

function Tracker:setMaterialFilter(modeId)
    if modeId ~= "all" and modeId ~= "short" and modeId ~= "actionable" then
        modeId = "all"
    end
    self.matFilter = modeId
    self.shortOnly = (modeId == "short")
    DB.set("arch_mat_filter", modeId)
    DB.set("arch_short_only", self.shortOnly and 1 or 0)
    return self:recalculate()
end

function Tracker:setShortOnly(isShort)
    return self:setMaterialFilter(isShort and "short" or "all")
end

function Tracker:toggleShortOnly()
    return self:setMaterialFilter(self.shortOnly and "all" or "short")
end

function Tracker:toggleArtefactExcluded(damagedName)
    if not damagedName then return self.lastResult end
    if self.excludedArtefacts[damagedName] then
        self.excludedArtefacts[damagedName] = nil
        if (self.customArtefactCounts[damagedName] or 0) <= 0 then
            self.customArtefactCounts[damagedName] = nil
            DB.set("arch_custom_art_counts", DB.serializeCountMap(self.customArtefactCounts))
        end
    else
        self.excludedArtefacts[damagedName] = 1
    end
    DB.set("arch_excluded_artefacts", DB.serializeCountMap(self.excludedArtefacts))
    return self:recalculate()
end

local function getDefaultArtefactQty(self, damagedName, rawCount)
    local colTargets = self:getTargetedArtefactRequirements()
    local targetInfo = colTargets and colTargets[damagedName]
    local minTarget  = (targetInfo and targetInfo.count) or 0

    if targetInfo and targetInfo.isSubmitted then
        return 0
    elseif minTarget > 0 then
        return minTarget
    elseif rawCount <= 0 then
        return 0
    elseif self.includeMode == "ZERO" then
        return 0
    elseif self.includeMode == "ONE" or not self.includeDuplicates then
        return 1
    end
    return math.max(1, tonumber(rawCount) or 1)
end

function Tracker:setArtefactCount(damagedName, count, rawCount)
    if not damagedName then return self.lastResult end
    local defaultQty = getDefaultArtefactQty(self, damagedName, rawCount)
    local newQty     = math.max(0, math.floor(tonumber(count) or 0))

    if newQty <= 0 then
        self.excludedArtefacts[damagedName] = 1
        self.customArtefactCounts[damagedName] = nil
    else
        self.excludedArtefacts[damagedName] = nil
        if newQty == defaultQty then
            self.customArtefactCounts[damagedName] = nil
        else
            self.customArtefactCounts[damagedName] = newQty
        end
    end

    DB.set("arch_excluded_artefacts", DB.serializeCountMap(self.excludedArtefacts))
    DB.set("arch_custom_art_counts", DB.serializeCountMap(self.customArtefactCounts))
    return self:recalculate()
end

function Tracker:adjustArtefactCount(damagedName, delta, rawCount)
    if not damagedName then return self.lastResult end
    local defaultQty = getDefaultArtefactQty(self, damagedName, rawCount)
    local currentQty = self.excludedArtefacts[damagedName] and 0 or (self.customArtefactCounts[damagedName] or defaultQty)
    return self:setArtefactCount(damagedName, currentQty + (tonumber(delta) or 0), rawCount)
end

function Tracker:clearAllCache()
    print("[Archaeology Assistant] Clearing all cached and saved data...")
    self.storageMaterials         = {}
    self.bankMaterials            = {}
    self.bankArtefacts            = {}
    self.bankRestored             = {}
    self.bobMaterials             = {}
    self.bobArtefacts             = {}
    self.bobInvId                 = -1
    self.bobInvLive               = false
    self.workbenchArtefacts       = {}
    self.workbenchSyncedLive      = false
    self.workbenchHasCache        = false
    self.targetedCollections      = {}
    self.collectionRememberedCounts = {}
    self.excludedArtefacts        = {}
    self.customArtefactCounts     = {}
    self.storageSyncedLive        = false
    self.bankSyncedLive           = false
    self.storageHasCache          = false
    self.bankHasCache             = false
    self.boardSyncedLive          = false
    self.boardHasCache            = false
    self.submittedArtefacts       = {}
    self.completedCollections     = {}
    self.scannedCollectors        = {}
    self.liveScannedCollectors    = {}
    if self.storageInvId and self.storageInvId >= 0 then
        self._knownStorageInvId = self.storageInvId
    end
    self.storageInvId             = -1
    self.bankInvId                = -1
    self.workbenchInvId           = -1
    self.lastAction               = nil
    self.storageActionTicks       = 0
    self.workbenchActionTicks     = 0
    self.pendingJournalStorageScan = false
    self.pendingWorkbenchScan     = false
    self.cacheCleared             = true
    self.bankCacheCleared         = true
    self.storageCacheCleared      = true
    self.workbenchCacheCleared    = true

    DB.set("arch_storage_materials", "")
    DB.set("arch_storage_synced", 0)
    DB.set("arch_storage_inv_id", -1)
    DB.set("arch_bank_materials", "")
    DB.set("arch_bank_artefacts", "")
    DB.set("arch_bank_restored", "")
    DB.set("arch_bank_inv_id", -1)
    DB.set("arch_bob_materials", "")
    DB.set("arch_bob_artefacts", "")
    DB.set("arch_bob_inv_id", -1)
    DB.set("arch_workbench_artefacts", "")
    DB.set("arch_workbench_synced", 0)
    DB.set("arch_workbench_inv_id", -1)
    DB.set("arch_targeted_collections", "")
    DB.set("arch_col_remembered_counts", "")
    DB.set("arch_excluded_artefacts", "")
    DB.set("arch_custom_art_counts", "")
    DB.set("arch_submitted_artefacts", "")
    DB.set("arch_board_has_cache", 0)
    DB.set("arch_completed_collections", "")
    DB.set("arch_scanned_collectors", "")

    self:syncCollectionsDoneStatus(false)
    self._skipExternalContainerScan = true
    local res = self:recalculate()
    self._skipExternalContainerScan = false
    return res
end

-- =========================================================================
-- Collections Management (Completion, Targeting, Progress)
-- =========================================================================

function Tracker:savePersistentState()
    DB.set("arch_source_mode_idx", self.sourceModeIndex)
    DB.set("arch_include_dupes", self.includeDuplicates and 1 or 0)
    DB.set("arch_short_only", self.shortOnly and 1 or 0)
    DB.set("arch_excluded_artefacts", DB.serializeCountMap(self.excludedArtefacts))
    DB.set("arch_custom_art_counts", DB.serializeCountMap(self.customArtefactCounts))
    DB.set("arch_bank_artefacts", DB.serializeCountMap(self.bankArtefacts))
    DB.set("arch_bank_restored", DB.serializeCountMap(self.bankRestored))
    DB.set("arch_workbench_artefacts", DB.serializeCountMap(self.workbenchArtefacts))
    if self.workbenchInvId and self.workbenchInvId >= 0 then
        DB.set("arch_workbench_inv_id", self.workbenchInvId)
    end
    DB.set("arch_completed_collections", DB.serializeCountMap(self.completedCollections))
    DB.set("arch_targeted_collections", DB.serializeCountMap(self.targetedCollections))
    DB.set("arch_submitted_artefacts", DB.serializeSubmittedMap(self.submittedArtefacts))
    DB.set("arch_scanned_collectors", DB.serializeCountMap(self.scannedCollectors))
    DB.set("arch_storage_materials", DB.serializeCountMap(self.storageMaterials))
    DB.set("arch_bank_materials", DB.serializeCountMap(self.bankMaterials))
    DB.set("arch_storage_synced", self.storageSyncedLive and 1 or 0)
    DB.set("arch_bank_synced", self.bankSyncedLive and 1 or 0)
    DB.set("arch_workbench_synced", self.workbenchSyncedLive and 1 or 0)
    if self.storageInvId and self.storageInvId >= 0 then
        DB.set("arch_storage_inv_id", self.storageInvId)
    end
    if self.bankInvId and self.bankInvId >= 0 then
        DB.set("arch_bank_inv_id", self.bankInvId)
    end
    DB.set("arch_bob_materials", DB.serializeCountMap(self.bobMaterials))
    DB.set("arch_bob_artefacts", DB.serializeCountMap(self.bobArtefacts))
    if self.bobInvId and self.bobInvId >= 0 then
        DB.set("arch_bob_inv_id", self.bobInvId)
    end
end

function Tracker:transferBobToBank()
    local moved = false
    for matName, count in pairs(self.bobMaterials or {}) do
        if count and count > 0 then
            self.bankMaterials[matName] = (self.bankMaterials[matName] or 0) + count
            moved = true
        end
    end
    for artName, count in pairs(self.bobArtefacts or {}) do
        if count and count > 0 then
            self.bankArtefacts[artName] = (self.bankArtefacts[artName] or 0) + count
            moved = true
        end
    end
    if moved then
        self.bobMaterials = {}
        self.bobArtefacts = {}
        DB.set("arch_bob_materials", "")
        DB.set("arch_bob_artefacts", "")
        DB.set("arch_bank_materials", DB.serializeCountMap(self.bankMaterials))
        DB.set("arch_bank_artefacts", DB.serializeCountMap(self.bankArtefacts))
    end
    return moved
end

-- =========================================================================
-- Delegated Inventory, Noticeboard, Achievement, MiniMenu & Chat Handlers
-- =========================================================================

function Tracker:extractMaterialsFromInv(inv)
    return InventoryScanner.extractMaterialsFromInv(inv)
end

function Tracker:scanAllInventories(triggerInvType)
    return InventoryScanner.scanAllInventories(self, triggerInvType)
end

function Tracker:checkBackpackChanged()
    return InventoryScanner.checkBackpackChanged(self)
end

function Tracker:syncCollectionsDoneStatus(forceLog)
    return NoticeboardScanner.syncCollectionsDoneStatus(self, forceLog)
end

function Tracker:onLogicTick()
    self._logicTicks = (self._logicTicks or 0) + 1
    local updated = false

    if (self.storageActionTicks or 0) > 0 then
        self.storageActionTicks = self.storageActionTicks - 1
        if self.storageActionTicks == 0 then
            self.pendingJournalStorageScan = false
            if self.lastAction == "storage" then
                self.lastAction = nil
            end
        elseif self.pendingJournalStorageScan and (self.storageActionTicks % 4 == 2) then
            local wasSynced = self.storageSyncedLive
            local prevCount = countMapEntries(self.storageMaterials)
            self:recalculate()
            if (not wasSynced and self.storageSyncedLive) or countMapEntries(self.storageMaterials) ~= prevCount then
                updated = true
            end
        end
    end

    if (self.workbenchActionTicks or 0) > 0 then
        self.workbenchActionTicks = self.workbenchActionTicks - 1
        if self.workbenchActionTicks == 0 then
            self.pendingWorkbenchScan = false
            if self.lastAction == "workbench_storage" then
                self.lastAction = nil
            end
        elseif self.pendingWorkbenchScan and (self.workbenchActionTicks % 6 == 0) then
            local wasSynced = self.workbenchSyncedLive
            local prevTotal = self:getWorkbenchArtefactTotal()
            self:recalculate()
            if (not wasSynced and self.workbenchSyncedLive) or self:getWorkbenchArtefactTotal() ~= prevTotal then
                updated = true
            end
        end
    end

    self._bagCheckTicks = (self._bagCheckTicks or 0) + 1
    if self._bagCheckTicks >= 2 then
        self._bagCheckTicks = 0
        if self:checkBackpackChanged() then
            updated = true
        end
    end

    if (self._logicTicks % 20) ~= 0 and self.activeAccountKey ~= nil then
        return updated
    end

    local curAcct = DB.detectAccountKey()
    if curAcct and curAcct ~= self.activeAccountKey then
        DB.setActiveAccount(curAcct)
        self:loadPersistedState()
        self:detectPlayerArchLevel()
        self:syncCollectionsDoneStatus()
        self:recalculate()
        updated = true
    end

    if (self._collectorSyncDelay or 0) > 0 then
        self._collectorSyncDelay = self._collectorSyncDelay - 1
        if self._collectorSyncDelay == 0 then
            if self:syncCollectionsDoneStatus() > 0 then
                updated = true
            end
        end
    end

    if (self._logicTicks % 20) ~= 0 then
        return updated
    end

    local prevLvl = self.playerArchLevel
    local curLvl = self:detectPlayerArchLevel()
    if curLvl ~= prevLvl then
        self:recalculate()
        updated = true
    end

    if not self.boardSyncedLive then
        self._achCheckTicks = (self._achCheckTicks or 0) + 1
        if self._achCheckTicks >= 5 then
            self._achCheckTicks = 0
            local synced = self:syncCollectionsDoneStatus()
            if synced > 0 or self.boardSyncedLive then
                updated = true
            end
        end
    end

    return updated
end

function Tracker:onRestoredArtefactSubmitted(artName, _countHandedIn)
    if not artName or not Collections or not Collections.LIST then return end
    self._cachedColTargets = nil
    self._cachedNeededCounts = nil
    local lowerTarget = string.lower(artName)

    local targetCollector = self.lastCollectorNpc
    if not targetCollector then
        local matchingCollectors = {}
        local count = 0
        for _, col in ipairs(Collections.LIST) do
            if col.collector and col.artefacts then
                for _, cArt in ipairs(col.artefacts) do
                    if string.lower(cArt) == lowerTarget then
                        if not matchingCollectors[col.collector] then
                            matchingCollectors[col.collector] = true
                            count = count + 1
                            targetCollector = col.collector
                        end
                        break
                    end
                end
            end
        end
        if count ~= 1 then
            targetCollector = nil
        end
    end

    if not targetCollector then
        return
    end

    for _, col in ipairs(Collections.LIST) do
        if col.collector == targetCollector and col.artefacts then
            for _, cArt in ipairs(col.artefacts) do
                if string.lower(cArt) == lowerTarget then
                    if not col.isRepeatable and self:isCollectionCompleted(col.name) then
                        break
                    end
                    self.submittedArtefacts[col.name] = self.submittedArtefacts[col.name] or {}
                    self.submittedArtefacts[col.name][cArt] = true

                    local allSub = true
                    for _, reqArt in ipairs(col.artefacts) do
                        if not self:isArtefactSubmitted(col.name, reqArt, true) then
                            allSub = false
                            break
                        end
                    end

                    if allSub then
                        self.completedCollections[col.name] = (self.completedCollections[col.name] or 0) + 1
                        self.submittedArtefacts[col.name] = nil
                        DB.set("arch_completed_collections", DB.serializeCountMap(self.completedCollections))
                        DB.set("arch_submitted_artefacts", DB.serializeSubmittedMap(self.submittedArtefacts))
                        self:onCollectionCompleted(col.name)
                    else
                        DB.set("arch_submitted_artefacts", DB.serializeSubmittedMap(self.submittedArtefacts))
                    end
                end
            end
        end
    end
end

function Tracker:onMiniMenuAction(verb, full)
    local vLower = string.lower(verb or "")
    local fLower = string.lower(full or "")
    if Collections and Collections.LIST then
        for _, col in ipairs(Collections.LIST) do
            if col.collector and col.collector ~= "" and col.collector ~= "Unknown" then
                local cLower = Utils.escapePattern(string.lower(col.collector))
                if string.find(fLower, "%f[%a]" .. cLower .. "%f[%A]") then
                    self.lastCollectorNpc = col.collector
                    break
                end
            end
        end
    end
    if vLower == "drop" or string.find(fLower, "drop") then
        self.lastAction = "drop"
        self.lastCollectorNpc = nil
    elseif string.find(fLower, "material storage") or string.find(fLower, "material cart") then
        self.lastAction = "storage"
        self.lastCollectorNpc = nil
        self.storageActionTicks = 750
        self.pendingJournalStorageScan = true
        self.storageCacheCleared = false
        self.workbenchActionTicks = 0
        self.pendingWorkbenchScan = false
    elseif string.find(fLower, "bank") or string.find(fLower, "chest") or string.find(fLower, "booth") or string.find(fLower, "deposit box")
        or string.find(fLower, "deposit carried") or string.find(fLower, "deposit worn") or string.find(fLower, "deposit beast") or string.find(fLower, "deposit familiar")
        or (string.find(fLower, "deposit") and not string.find(fLower, "material") and not string.find(fLower, "cart") and not string.find(fLower, "workbench")
            and config and config.Inv and config.Inv.BANK and InventoryScanner.findInventory(config.Inv.BANK) ~= nil) then
        self.lastAction = "bank"
        self.lastCollectorNpc = nil
        if string.find(fLower, "deposit familiar") or string.find(fLower, "deposit beast") or string.find(fLower, "deposit bob") then
            self._pendingBankFamiliarDeposit = true
        end
        self.bankCacheCleared = false
        self.storageActionTicks = 0
        self.pendingJournalStorageScan = false
        self.workbenchActionTicks = 0
        self.pendingWorkbenchScan = false
    elseif string.find(fLower, "straight flush") or string.find(vLower, "straight flush")
        or string.find(fLower, "waterfiend scroll") then
        self.lastAction = "bob_bank"
    elseif string.find(fLower, "material storage") or string.find(vLower, "material storage") then
        self.lastAction = "storage"
        self.lastCollectorNpc = nil
        self.storageActionTicks = 750
        self.pendingJournalStorageScan = true
        self.storageCacheCleared = false
        self.workbenchActionTicks = 0
        self.pendingWorkbenchScan = false
    elseif string.find(vLower, "restore") or string.find(fLower, "restore") then
        self.lastAction = "restore"
        self.lastCollectorNpc = nil
        self.workbenchActionTicks = 750
        self.pendingWorkbenchScan = true
        self.workbenchCacheCleared = false
    elseif string.find(fLower, "artefact storage") or string.find(fLower, "artifact storage")
        or string.find(fLower, "damaged artefact") or string.find(fLower, "damaged artifact")
        or (string.find(vLower, "store") and string.find(fLower, "workbench")) then
        self.lastAction = "workbench_storage"
        self.workbenchActionTicks = 750
        self.pendingWorkbenchScan = true
        self.workbenchCacheCleared = false
    elseif string.find(fLower, "workbench") or string.find(vLower, "workbench") then
        -- Interacting with the archaeologist's workbench itself defaults to restoration crafting
        self.lastAction = "restore"
        self.lastCollectorNpc = nil
        self.workbenchActionTicks = 750
        self.pendingWorkbenchScan = true
        self.workbenchCacheCleared = false
    elseif string.find(fLower, "storage") then
        self.lastAction = "storage"
        self.lastCollectorNpc = nil
        self.storageActionTicks = 750
        self.pendingJournalStorageScan = true
        self.storageCacheCleared = false
    elseif string.find(vLower, "excavate", 1, true) then
        self.lastAction = "excavate"
        self.lastCollectorNpc = nil
        self.lastExcavateTarget = Utils.cleanText(string.gsub(full or "", "^[Ee]xcavate%s*", ""))
    elseif string.find(fLower, "withdraw") or string.find(vLower, "withdraw")
        or string.find(fLower, "take bob") or string.find(fLower, "take beast") or string.find(fLower, "take familiar")
        or string.find(fLower, "beast of burden") or string.find(fLower, "familiar") or string.find(fLower, "waterfiend") or string.find(fLower, "bob")
        or (InventoryScanner.isBobUiOpen and InventoryScanner.isBobUiOpen() and (string.find(vLower, "take") or string.find(vLower, "store") or string.find(vLower, "give"))) then
        self.lastAction = "bob"
    elseif string.find(fLower, "cart") or string.find(fLower, "deposit") or string.find(vLower, "store") then
        self.lastAction = "storage"
        self.lastCollectorNpc = nil
        self.storageActionTicks = 750
        self.pendingJournalStorageScan = true
        self.storageCacheCleared = false
    elseif string.find(vLower, "loot") or string.find(fLower, "loot")
        or string.find(vLower, "take") or string.find(fLower, "take")
        or string.find(vLower, "pick") or string.find(fLower, "pick") then
        self.lastAction = "loot"
    elseif string.find(fLower, "archaeology journal") and (string.find(vLower, "information") or string.find(vLower, "read")) then
        self.pendingJournalStorageScan = true
        self.storageActionTicks = 750
    elseif string.find(vLower, "restore") or string.find(fLower, "restore") or string.find(fLower, "workbench") then
        self.lastAction = "restore"
        self.lastCollectorNpc = nil
    end
end

function Tracker:onChatMessage(text)
    return ChatParser.onChatMessage(self, text)
end

CollectionTracker.attach(Tracker)
DeficitCalculator.attach(Tracker)


return Tracker
