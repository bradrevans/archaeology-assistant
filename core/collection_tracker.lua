-- core/collection_tracker.lua
-- Collection completion, targeting, progress calculation, collector sync status,
-- and repeatable submission tracking.

local Artefacts   = require("data/artefacts")
local Collections = require("data/collections")
local DB          = require("core/db")
local Utils       = require("core/utils")

local CollectionTracker = {}

local function resolveDamagedKey(artName)
    if not artName then return "" end
    local art = Artefacts and Artefacts.findByName and Artefacts.findByName(artName)
    return (art and art.damagedName) or (artName .. " (damaged)")
end

function CollectionTracker:isCollectionCompleted(colName)
    if not colName then return false end
    local isComp = (self.completedCollections[colName] or 0) > 0

    local col = Collections and Collections.BY_NAME and Collections.BY_NAME[colName]
    if col and col.artefacts and #col.artefacts > 0 and self.submittedArtefacts and self.submittedArtefacts[colName] then
        local allSub = true
        for _, artName in ipairs(col.artefacts) do
            if not self:isArtefactSubmitted(colName, artName, true) then
                allSub = false
                break
            end
        end
        if allSub then
            self.completedCollections[colName] = math.max(1, (self.completedCollections[colName] or 0) + 1)
            DB.set("arch_completed_collections", DB.serializeCountMap(self.completedCollections))
            self.submittedArtefacts[colName] = nil
            DB.set("arch_submitted_artefacts", DB.serializeSubmittedMap(self.submittedArtefacts))
            self:onCollectionCompleted(colName)
            return true
        end
    end

    if isComp and col and not col.isRepeatable and self.submittedArtefacts and self.submittedArtefacts[colName] then
        self.submittedArtefacts[colName] = nil
        DB.set("arch_submitted_artefacts", DB.serializeSubmittedMap(self.submittedArtefacts))
    end

    return isComp
end

function CollectionTracker:toggleCollectionCompleted(colName)
    if not colName then return self.lastResult end
    if self:isCollectionCompleted(colName) then
        self.completedCollections[colName] = nil
    else
        self.completedCollections[colName] = 1
        if self.submittedArtefacts and self.submittedArtefacts[colName] then
            self.submittedArtefacts[colName] = nil
            DB.set("arch_submitted_artefacts", DB.serializeSubmittedMap(self.submittedArtefacts))
        end
    end
    DB.set("arch_completed_collections", DB.serializeCountMap(self.completedCollections))
    return self:recalculate()
end

function CollectionTracker:isCollectionTargeted(colName)
    if not colName then return false end
    return (self.targetedCollections[colName] or 0) > 0
end

function CollectionTracker:getCollectionTargetCount(colName)
    if not colName then return 0 end
    return tonumber(self.targetedCollections[colName]) or 0
end

function CollectionTracker:getCollectionRememberedCount(colName)
    if not colName then return 1 end
    local rem = self.collectionRememberedCounts and self.collectionRememberedCounts[colName]
    return math.max(1, tonumber(rem) or 1)
end

function CollectionTracker:getCollectionMaxOwned(colName)
    if not colName or not Collections or not Collections.BY_NAME then return 1 end
    local col = Collections.BY_NAME[colName]
    if not col or not col.artefacts then return 1 end
    local maxOwned = 0
    for _, artName in ipairs(col.artefacts) do
        local damagedName = resolveDamagedKey(artName)
        local bagDamaged = (self.srcBag ~= false) and ((self.backpackArtefacts and self.backpackArtefacts[damagedName]) or 0) or 0
        local bankDamaged = (self.srcBank ~= false) and ((self.bankArtefacts and self.bankArtefacts[damagedName]) or 0) or 0
        local benchDamaged = (self.srcWorkbench ~= false) and ((self.workbenchArtefacts and self.workbenchArtefacts[damagedName]) or 0) or 0
        local totalDamaged = bagDamaged + bankDamaged + benchDamaged

        local bagRestored = (self.srcBag ~= false) and ((self.backpackRestored and self.backpackRestored[artName]) or 0) or 0
        local bankRestored = (self.srcBank ~= false) and ((self.bankRestored and self.bankRestored[artName]) or 0) or 0
        local totalRestored = bagRestored + bankRestored

        local total = totalDamaged + totalRestored
        if total > maxOwned then
            maxOwned = total
        end
    end
    return math.max(1, maxOwned)
end

function CollectionTracker:setCollectionTargetCount(colName, count)
    if not colName then return self.lastResult end
    count = math.max(1, math.floor(tonumber(count) or 1))
    self.collectionRememberedCounts = self.collectionRememberedCounts or {}
    self.collectionRememberedCounts[colName] = count
    DB.set("arch_col_remembered_counts", DB.serializeCountMap(self.collectionRememberedCounts))

    -- Max, Reset, and Stepper do not activate tracking; only update targetedCollections if already tracked
    if self:isCollectionTargeted(colName) then
        self.targetedCollections[colName] = count
        DB.set("arch_targeted_collections", DB.serializeCountMap(self.targetedCollections))
    end
    return self:recalculate()
end

function CollectionTracker:adjustCollectionTargetCount(colName, delta)
    if not colName then return self.lastResult end
    local current = self.targetedCollections[colName]
    if not current or current <= 0 then
        current = self:getCollectionRememberedCount(colName)
    end
    local newCount = math.max(1, current + (delta or 1))
    return self:setCollectionTargetCount(colName, newCount)
end

function CollectionTracker:setCollectionTargetToMax(colName)
    local maxCount = self:getCollectionMaxOwned(colName)
    return self:setCollectionTargetCount(colName, maxCount)
end

function CollectionTracker:resetCollectionTarget(colName)
    return self:setCollectionTargetCount(colName, 1)
end

function CollectionTracker:onCollectionCompleted(colName)
    if not colName or not self:isCollectionTargeted(colName) then
        return false
    end
    local nowTick = self._logicTicks or 0
    self._lastCompletedTick = self._lastCompletedTick or {}
    if (nowTick - (self._lastCompletedTick[colName] or -999)) < 50 then
        return false
    end
    self._lastCompletedTick[colName] = nowTick

    local current = self:getCollectionTargetCount(colName)
    if current <= 1 then
        self.targetedCollections[colName] = nil
        DB.set("arch_targeted_collections", DB.serializeCountMap(self.targetedCollections))
    else
        local newCount = current - 1
        self.targetedCollections[colName] = newCount
        DB.set("arch_targeted_collections", DB.serializeCountMap(self.targetedCollections))
        self.collectionRememberedCounts = self.collectionRememberedCounts or {}
        self.collectionRememberedCounts[colName] = newCount
        DB.set("arch_col_remembered_counts", DB.serializeCountMap(self.collectionRememberedCounts))
    end
    self._cachedColTargets = nil
    self._cachedNeededCounts = nil
    return true
end

function CollectionTracker:toggleCollectionTargeted(colName)
    if not colName then return self.lastResult end
    if self:isCollectionTargeted(colName) then
        self.targetedCollections[colName] = nil
        DB.set("arch_targeted_collections", DB.serializeCountMap(self.targetedCollections))
        return self:recalculate()
    else
        local count = self:getCollectionRememberedCount(colName)
        self.targetedCollections[colName] = count
        DB.set("arch_targeted_collections", DB.serializeCountMap(self.targetedCollections))
        return self:recalculate()
    end
end

function CollectionTracker:setAllTrackedToMax()
    local changed = false
    local hasAny = self:hasTargetedCollections()
    if hasAny then
        for colName, _ in pairs(self.targetedCollections) do
            local maxCount = self:getCollectionMaxOwned(colName)
            if maxCount and maxCount > 0 and self.targetedCollections[colName] ~= maxCount then
                self.targetedCollections[colName] = maxCount
                self.collectionRememberedCounts[colName] = maxCount
                changed = true
            end
        end
    end
    if changed then
        DB.set("arch_targeted_collections", DB.serializeCountMap(self.targetedCollections))
        DB.set("arch_col_remembered_counts", DB.serializeCountMap(self.collectionRememberedCounts))
        return self:recalculate()
    end
    return self.lastResult
end

function CollectionTracker:setAllTrackedToMin()
    if not self:hasTargetedCollections() then
        return self.lastResult
    end

    local remMats = {}
    local function getMat(matName)
        if remMats[matName] == nil then
            remMats[matName] = self:getOwnedMaterialCount(matName)
        end
        return remMats[matName]
    end

    local remRestored = {}
    local function getRestored(artName)
        if remRestored[artName] == nil then
            local c = 0
            if self.srcBag ~= false and self.backpackRestored then c = c + (self.backpackRestored[artName] or 0) end
            if self.srcBank ~= false and self.bankRestored then c = c + (self.bankRestored[artName] or 0) end
            remRestored[artName] = c
        end
        return remRestored[artName]
    end

    local remDamaged = {}
    local function getDamaged(damagedName)
        if remDamaged[damagedName] == nil then
            local c = 0
            if self.srcBag ~= false and self.backpackArtefacts then c = c + (self.backpackArtefacts[damagedName] or 0) end
            if self.srcBank ~= false and self.bankArtefacts then c = c + (self.bankArtefacts[damagedName] or 0) end
            if self.srcWorkbench ~= false and self.workbenchArtefacts then c = c + (self.workbenchArtefacts[damagedName] or 0) end
            if self.srcBob ~= false and self.bobArtefacts then c = c + (self.bobArtefacts[damagedName] or 0) end
            remDamaged[damagedName] = c
        end
        return remDamaged[damagedName]
    end

    local colNames = {}
    for colName, _ in pairs(self.targetedCollections) do
        table.insert(colNames, colName)
    end
    table.sort(colNames)

    local changed = false
    for _, colName in ipairs(colNames) do
        local col = Collections and Collections.BY_NAME and Collections.BY_NAME[colName]
        local sets = 0
        if col and col.artefacts and #col.artefacts > 0 then
            for setIdx = 1, 999 do
                local matSpend = {}
                local restSpend = {}
                local dmgSpend = {}
                local canComplete = true

                for _, artName in ipairs(col.artefacts) do
                    local usedSubmitted = (setIdx == 1) and self:isArtefactSubmitted(colName, artName)
                    if not usedSubmitted then
                        local rAvail = getRestored(artName) - (restSpend[artName] or 0)
                        if rAvail > 0 then
                            restSpend[artName] = (restSpend[artName] or 0) + 1
                        else
                            local damagedName = resolveDamagedKey(artName)
                            local dAvail = getDamaged(damagedName) - (dmgSpend[damagedName] or 0)
                            if dAvail <= 0 then
                                canComplete = false
                                break
                            end
                            dmgSpend[damagedName] = (dmgSpend[damagedName] or 0) + 1

                            local artDef = Artefacts and Artefacts.findByName and Artefacts.findByName(artName)
                            if artDef and artDef.materials then
                                for _, req in ipairs(artDef.materials) do
                                    local need = (matSpend[req.name] or 0) + (req.count or 0)
                                    if getMat(req.name) < need then
                                        canComplete = false
                                        break
                                    end
                                    matSpend[req.name] = need
                                end
                            end
                            if not canComplete then break end
                        end
                    end
                end

                if not canComplete then break end
                sets = sets + 1
                for k, v in pairs(restSpend) do remRestored[k] = getRestored(k) - v end
                for k, v in pairs(dmgSpend) do remDamaged[k] = getDamaged(k) - v end
                for k, v in pairs(matSpend) do remMats[k] = getMat(k) - v end
            end
        end

        local newTarget = math.max(1, sets)
        if self.targetedCollections[colName] ~= newTarget then
            self.targetedCollections[colName] = newTarget
            self.collectionRememberedCounts[colName] = newTarget
            changed = true
        end
    end

    if changed then
        DB.set("arch_targeted_collections", DB.serializeCountMap(self.targetedCollections))
        DB.set("arch_col_remembered_counts", DB.serializeCountMap(self.collectionRememberedCounts))
        return self:recalculate()
    end
    return self.lastResult
end

function CollectionTracker:resetAllTrackedToOne()
    local changed = false
    if self:hasTargetedCollections() then
        for colName, count in pairs(self.targetedCollections) do
            if count ~= 1 then
                self.targetedCollections[colName] = 1
                self.collectionRememberedCounts[colName] = 1
                changed = true
            end
        end
    end
    if changed then
        DB.set("arch_targeted_collections", DB.serializeCountMap(self.targetedCollections))
        DB.set("arch_col_remembered_counts", DB.serializeCountMap(self.collectionRememberedCounts))
        return self:recalculate()
    end
    return self.lastResult
end

function CollectionTracker:clearTargetedCollections()
    self.targetedCollections = {}
    self.collectionRememberedCounts = {}
    DB.set("arch_targeted_collections", "")
    DB.set("arch_col_remembered_counts", "")
    return self:recalculate()
end

function CollectionTracker:getTargetedCount()
    return countMapEntries(self.targetedCollections)
end

function CollectionTracker:hasTargetedCollections()
    return self:getTargetedCount() > 0
end

function CollectionTracker:hasAnyTargetedCollections()
    if not self.targetedCollections then return false end
    for colName, _ in pairs(self.targetedCollections) do
        if self:isCollectionTargeted(colName) then
            return true
        end
    end
    return false
end

function CollectionTracker:isArtefactSubmitted(colName, artName, _skipColCheck)
    if not colName or not artName then return false end
    if self.submittedArtefacts and self.submittedArtefacts[colName] then
        if self.submittedArtefacts[colName][artName] then
            return true
        end
        local lowerTarget = string.lower(artName)
        for sArt, sVal in pairs(self.submittedArtefacts[colName]) do
            if sVal and string.lower(sArt) == lowerTarget then
                return true
            end
        end
    end
    return false
end

function CollectionTracker:toggleArtefactSubmitted(colName, artName)
    if not colName or not artName then return self.lastResult end
    self.submittedArtefacts = self.submittedArtefacts or {}
    self.submittedArtefacts[colName] = self.submittedArtefacts[colName] or {}
    if self.submittedArtefacts[colName][artName] then
        self.submittedArtefacts[colName][artName] = nil
    else
        self.submittedArtefacts[colName][artName] = true
    end
    DB.set("arch_submitted_artefacts", DB.serializeSubmittedMap(self.submittedArtefacts))
    return self:recalculate()
end

function CollectionTracker:clearRepeatableSubmissions(colName)
    if colName then
        if self.submittedArtefacts then
            self.submittedArtefacts[colName] = nil
        end
    else
        for _, col in ipairs((Collections and Collections.LIST) or {}) do
            if col.isRepeatable and self.submittedArtefacts then
                self.submittedArtefacts[col.name] = nil
            end
        end
    end
    DB.set("arch_submitted_artefacts", DB.serializeSubmittedMap(self.submittedArtefacts))
    return self:recalculate()
end

function CollectionTracker:getCollectionProgress(col)
    if not col or not col.artefacts then
        return {
            readyCount        = 0,
            damagedCount      = 0,
            submittedCount    = 0,
            restoredOnlyCount = 0,
            damagedOnlyCount  = 0,
            haveCount         = 0,
            totalCount        = 0,
            isReady           = false,
            isCompleted       = false,
            isTargeted        = false,
            artefacts         = {},
        }
    end

    local total             = #col.artefacts
    local isCompleted       = self:isCollectionCompleted(col.name)
    local completedCount    = (self.completedCollections and self.completedCollections[col.name]) or (isCompleted and 1 or 0)
    local readyCount        = 0
    local damagedCount      = 0
    local submittedCount    = 0
    local restoredOnlyCount = 0
    local damagedOnlyCount  = 0
    local haveCount         = 0
    local artStatuses       = {}

    for _, artName in ipairs(col.artefacts) do
        local isSubmitted   = self:isArtefactSubmitted(col.name, artName)
        if isSubmitted then submittedCount = submittedCount + 1 end

        local bagRestored   = (self.srcBag ~= false) and (self.backpackRestored[artName] or 0) or 0
        local bankRestored  = (self.srcBank ~= false) and (self.bankRestored[artName] or 0) or 0
        local totalRestored = bagRestored + bankRestored

        local damagedName   = resolveDamagedKey(artName)
        local bagDamaged    = (self.srcBag ~= false) and (self.backpackArtefacts[damagedName] or 0) or 0
        local bankDamaged   = (self.srcBank ~= false) and (self.bankArtefacts[damagedName] or 0) or 0
        local benchDamaged  = (self.srcWorkbench ~= false) and ((self.workbenchArtefacts and self.workbenchArtefacts[damagedName]) or 0) or 0
        local bobDamaged    = (self.srcBob ~= false) and ((self.bobArtefacts and self.bobArtefacts[damagedName]) or 0) or 0
        local totalDamaged  = bagDamaged + bankDamaged + benchDamaged + bobDamaged

        local isReady = isSubmitted or (totalRestored > 0)
        if isReady then
            readyCount = readyCount + 1
        elseif totalDamaged > 0 then
            damagedCount = damagedCount + 1
        end

        if isSubmitted then
            haveCount = haveCount + 1
        elseif totalRestored > 0 then
            haveCount = haveCount + 1
            restoredOnlyCount = restoredOnlyCount + 1
        elseif totalDamaged > 0 then
            haveCount = haveCount + 1
            damagedOnlyCount = damagedOnlyCount + 1
        end

        table.insert(artStatuses, {
            name          = artName,
            isSubmitted   = isSubmitted,
            restoredCount = totalRestored,
            bagRestored   = bagRestored,
            bankRestored  = bankRestored,
            damagedCount  = totalDamaged,
            bagDamaged    = bagDamaged,
            bankDamaged   = bankDamaged,
            benchDamaged  = benchDamaged,
            bobDamaged    = bobDamaged,
            isReady       = isReady,
        })
    end

    local maxOwned = 0
    local setsReady = 999999
    for _, art in ipairs(artStatuses) do
        local totalOwned = (art.damagedCount or 0) + (art.restoredCount or 0)
        if totalOwned > maxOwned then maxOwned = totalOwned end
        local readyCountForArt = (art.restoredCount or 0) + (art.isSubmitted and 1 or 0)
        if readyCountForArt < setsReady then setsReady = readyCountForArt end
    end
    if #artStatuses == 0 or setsReady == 999999 then setsReady = 0 end
    if maxOwned == 0 then maxOwned = 1 end

    local targetCount = self:getCollectionTargetCount(col.name)
    local isTargeted = targetCount > 0
    local effectiveTarget = isTargeted and targetCount or self:getCollectionRememberedCount(col.name)

    return {
        readyCount        = readyCount,
        damagedCount      = damagedCount,
        submittedCount    = submittedCount,
        restoredOnlyCount = restoredOnlyCount,
        damagedOnlyCount  = damagedOnlyCount,
        haveCount         = haveCount,
        totalCount        = total,
        isReady           = (targetCount > 1) and (setsReady >= targetCount) or (readyCount >= total and total > 0),
        isCompleted       = isCompleted,
        completedCount    = completedCount,
        isTargeted        = isTargeted,
        targetCount       = targetCount,
        effectiveTarget   = effectiveTarget,
        setsReady         = setsReady,
        maxOwned          = maxOwned,
        artefacts         = artStatuses,
    }
end

function CollectionTracker:getTargetedArtefactRequirements()
    if self._cachedColTargets then
        return self._cachedColTargets
    end
    local requirements = {}
    if not Collections or not Collections.BY_NAME then
        self._cachedColTargets = requirements
        return requirements
    end

    for colName, targetMultiplier in pairs(self.targetedCollections) do
        if self:isCollectionTargeted(colName) then
            local multiplier = math.max(1, tonumber(targetMultiplier) or 1)
            local col = Collections.BY_NAME[colName]
            if col and col.artefacts then
                for _, artName in ipairs(col.artefacts) do
                    local isSubmitted = self:isArtefactSubmitted(col.name, artName)
                    local damagedName = resolveDamagedKey(artName)
                    local neededForThisCol = isSubmitted and math.max(0, multiplier - 1) or multiplier
                    local isFullySubmitted = (isSubmitted and multiplier == 1)

                    if not requirements[damagedName] then
                        requirements[damagedName] = {
                            artName         = artName,
                            damagedName     = damagedName,
                            count           = neededForThisCol,
                            neededToRestore = neededForThisCol,
                            isSubmitted     = isFullySubmitted,
                            collections     = { col.name },
                        }
                    else
                        requirements[damagedName].count           = requirements[damagedName].count + neededForThisCol
                        requirements[damagedName].neededToRestore = requirements[damagedName].neededToRestore + neededForThisCol
                        if not isFullySubmitted then
                            requirements[damagedName].isSubmitted = false
                        end
                        table.insert(requirements[damagedName].collections, col.name)
                    end
                end
            end
        end
    end

    for _, req in pairs(requirements) do
        local bagRestored   = (self.srcBag ~= false) and ((self.backpackRestored and self.backpackRestored[req.artName]) or 0) or 0
        local bankRestored  = (self.srcBank ~= false) and ((self.bankRestored and self.bankRestored[req.artName]) or 0) or 0
        local totalRestored = bagRestored + bankRestored
        req.ownedRestored   = totalRestored
        req.neededToRestore = (not req.isSubmitted) and math.max(0, req.count - totalRestored) or 0
    end

    self._cachedColTargets = requirements
    return requirements
end

function CollectionTracker:getArtefactNeededCount(damagedName, artName)
    if not damagedName then return 0 end
    if self._cachedNeededCounts and self._cachedNeededCounts[damagedName] ~= nil then
        return self._cachedNeededCounts[damagedName]
    end
    artName = artName or string.gsub(damagedName, "%s*%(damaged%)", "")

    if self.excludedArtefacts and self.excludedArtefacts[damagedName] then
        if self._cachedNeededCounts then self._cachedNeededCounts[damagedName] = 0 end
        return 0
    end

    local targetQty = nil
    if self.customArtefactCounts and self.customArtefactCounts[damagedName] ~= nil then
        targetQty = tonumber(self.customArtefactCounts[damagedName]) or 0
    end
    if not targetQty then
        local colTargets = self:getTargetedArtefactRequirements()
        local targetInfo = colTargets and colTargets[damagedName]
        if targetInfo and targetInfo.count then
            targetQty = targetInfo.count
        end
    end
    if not targetQty then
        if self._cachedArtByDamaged then
            local item = self._cachedArtByDamaged[damagedName]
            if item and not item.excluded and (item.effectiveCount or 0) > 0 then
                targetQty = item.effectiveCount
            end
        elseif self.lastResult and self.lastResult.artefacts then
            for _, item in ipairs(self.lastResult.artefacts) do
                if item.artefact and item.artefact.damagedName == damagedName then
                    if not item.excluded and (item.effectiveCount or 0) > 0 then
                        targetQty = item.effectiveCount
                    end
                    break
                end
            end
        end
    end

    targetQty = targetQty or 0
    if targetQty <= 0 then
        if self._cachedNeededCounts then self._cachedNeededCounts[damagedName] = 0 end
        return 0
    end

    local inBagDamaged   = (self.srcBag ~= false) and ((self.backpackArtefacts and self.backpackArtefacts[damagedName]) or 0) or 0
    local inBankDamaged  = (self.srcBank ~= false) and ((self.bankArtefacts and self.bankArtefacts[damagedName]) or 0) or 0
    local inBenchDamaged = (self.srcWorkbench ~= false) and ((self.workbenchArtefacts and self.workbenchArtefacts[damagedName]) or 0) or 0
    local inBobDamaged   = (self.srcBob ~= false) and ((self.bobArtefacts and self.bobArtefacts[damagedName]) or 0) or 0
    local inBagRestored  = (self.srcBag ~= false) and ((self.backpackRestored and self.backpackRestored[artName]) or 0) or 0
    local inBankRestored = (self.srcBank ~= false) and ((self.bankRestored and self.bankRestored[artName]) or 0) or 0
    local totalOwned     = inBagDamaged + inBankDamaged + inBenchDamaged + inBobDamaged + inBagRestored + inBankRestored

    local needed = math.max(0, targetQty - totalOwned)
    if self._cachedNeededCounts then
        self._cachedNeededCounts[damagedName] = needed
    end
    return needed
end

function CollectionTracker:hasAnyNeededArtefacts()
    local colTargets = self:getTargetedArtefactRequirements()
    for damagedName, targetInfo in pairs(colTargets) do
        if self:getArtefactNeededCount(damagedName, targetInfo.artName) > 0 then
            return true
        end
    end
    if self.lastResult and self.lastResult.artefacts then
        for _, item in ipairs(self.lastResult.artefacts) do
            if not item.excluded and (item.effectiveCount or 0) > 0 then
                if self:getArtefactNeededCount(item.artefact.damagedName, item.artefact.name) > 0 then
                    return true
                end
            end
        end
    end
    return false
end

function CollectionTracker:getCollectionsForDisplay(filterMode)
    local list = {}
    if not Collections or not Collections.LIST then
        return list, 0, 0, 0, 0
    end

    local totalCount         = #Collections.LIST
    local completedTotal     = 0
    local readyAllTotal      = 0
    local readyTargetedTotal = 0
    local targetedTotal      = 0

    for _, col in ipairs(Collections.LIST) do
        local progress = self:getCollectionProgress(col)
        if progress.isCompleted then completedTotal = completedTotal + 1 end
        if progress.isReady then readyAllTotal = readyAllTotal + 1 end
        if progress.isTargeted then
            targetedTotal = targetedTotal + 1
            if progress.isReady then
                readyTargetedTotal = readyTargetedTotal + 1
            end
        end

        local include = true
        local playerLvl = self:getPlayerArchLevel()

        local lvlMode = self.levelFilterMode or (self.filterByLevel and "partial" or "all")
        local minColLvl = col.minLevel or col.level or 1
        local maxColLvl = col.level or 1
        if lvlMode == "partial" and minColLvl > playerLvl then
            include = false
        elseif lvlMode == "complete" and maxColLvl > playerLvl then
            include = false
        elseif filterMode == "incomplete" then
            include = not progress.isCompleted
        elseif filterMode == "targeted" then
            include = progress.isTargeted
        elseif filterMode == "powers" then
            include = (col.benefitType == "relic" or col.benefitType == "weapon" or col.benefitType == "mystery")
        elseif filterMode == "tetra" then
            local rec = string.lower(col.recurringReward or "")
            local one = string.lower(col.oneTimeReward or "")
            local ben = string.lower(col.specialBenefit or "")
            include = (string.find(rec, "tetra", 1, true) ~= nil
                or string.find(one, "tetra", 1, true) ~= nil
                or string.find(ben, "tetra", 1, true) ~= nil)
        end

        if include then
            table.insert(list, { data = col, progress = progress })
        end
    end

    local readyTotal = (targetedTotal > 0) and readyTargetedTotal or readyAllTotal
    return list, totalCount, completedTotal, targetedTotal, readyTotal
end

function CollectionTracker:getTargetedChronotesTotal()
    local total = 0
    if not Collections or not Collections.BY_NAME then return 0 end
    for colName, _ in pairs(self.targetedCollections or {}) do
        if self:isCollectionTargeted(colName) then
            local multiplier = math.max(1, tonumber(self.targetedCollections[colName]) or 1)
            local col = Collections.BY_NAME[colName]
            if col and col.chronotes then
                local numStr = string.gsub(string.match(col.chronotes, "[%d,]+") or "0", ",", "")
                local colTotal = tonumber(numStr) or 0
                local submittedChronotes = 0
                local unsubmittedCount = 0
                for _, artName in ipairs(col.artefacts or {}) do
                    if self:isArtefactSubmitted(col.name, artName) then
                        local art = Artefacts and Artefacts.findByName and Artefacts.findByName(artName)
                        if art and art.chronotes then
                            submittedChronotes = submittedChronotes + art.chronotes
                        end
                    else
                        unsubmittedCount = unsubmittedCount + 1
                    end
                end
                local firstPassChronotes = (unsubmittedCount > 0) and math.max(0, colTotal - submittedChronotes) or 0
                local extraPasses = math.max(0, multiplier - 1)
                total = total + firstPassChronotes + (extraPasses * colTotal)
            end
        end
    end
    return total
end

function CollectionTracker:isCollectorSynced(collectorName)
    if not collectorName or collectorName == "" then return true end
    if collectorName == "Giles" then
        return self.scannedCollectors ~= nil and next(self.scannedCollectors) ~= nil
    end
    if self.scannedCollectors and (self.scannedCollectors[collectorName] or 0) > 0 then
        return true
    end
    if self.submittedArtefacts and Collections and Collections.LIST then
        for _, col in ipairs(Collections.LIST) do
            if col.collector == collectorName and self.submittedArtefacts[col.name] then
                for _, done in pairs(self.submittedArtefacts[col.name]) do
                    if done then
                        self.scannedCollectors[collectorName] = 1
                        DB.set("arch_scanned_collectors", DB.serializeCountMap(self.scannedCollectors))
                        return true
                    end
                end
            end
        end
    end
    return false
end

function CollectionTracker:getCollectorSyncStatuses()
    local map   = {}
    local order = {}
    if Collections and Collections.LIST then
        for _, col in ipairs(Collections.LIST) do
            local cName = col.collector or "Unknown"
            if cName ~= "Giles" then
                if not map[cName] then
                    map[cName] = {
                        name                      = cName,
                        collectionsCount          = 0,
                        completedCollectionsCount = 0,
                        submittedCount            = 0,
                        totalArtefacts            = 0,
                        synced                    = false,
                    }
                    table.insert(order, cName)
                end
                local ent = map[cName]
                ent.collectionsCount = ent.collectionsCount + 1
                if self.completedCollections and self.completedCollections[col.name] then
                    ent.completedCollectionsCount = ent.completedCollectionsCount + 1
                end
                if col.artefacts then
                    ent.totalArtefacts = ent.totalArtefacts + #col.artefacts
                    for _, artName in ipairs(col.artefacts) do
                        if self.submittedArtefacts and self.submittedArtefacts[col.name] and self.submittedArtefacts[col.name][artName] then
                            ent.submittedCount = ent.submittedCount + 1
                        end
                    end
                end
            end
        end
    end

    local list              = {}
    local totalCollectors   = #order
    local syncedCollectors  = 0
    local liveCollectors    = 0
    local cachedCollectors  = 0

    for _, cName in ipairs(order) do
        local ent = map[cName]
        local hasAnyData = self:isCollectorSynced(cName)
        local isLive = self.liveScannedCollectors and (self.liveScannedCollectors[cName] or 0) > 0
        ent.synced = isLive
        ent.cached = (not isLive) and hasAnyData
        if hasAnyData then syncedCollectors = syncedCollectors + 1 end
        if isLive then
            liveCollectors = liveCollectors + 1
        elseif ent.cached then
            cachedCollectors = cachedCollectors + 1
        end
        table.insert(list, ent)
    end

    table.sort(list, function(a, b)
        local aState = a.synced and 2 or (a.cached and 1 or 0)
        local bState = b.synced and 2 or (b.cached and 1 or 0)
        if aState ~= bState then
            return aState > bState
        end
        return a.name < b.name
    end)

    return list, syncedCollectors, totalCollectors, liveCollectors, cachedCollectors
end


function CollectionTracker.attach(Tracker)
    for k, v in pairs(CollectionTracker) do
        if k ~= "attach" and type(v) == "function" then
            Tracker[k] = v
        end
    end
end

return CollectionTracker
