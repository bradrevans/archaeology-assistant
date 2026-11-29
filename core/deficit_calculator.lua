-- core/deficit_calculator.lua
-- Material ownership aggregation and artefact/material deficit calculation (recalculate).

local Materials   = require("data/materials")
local Artefacts   = require("data/artefacts")
local Collections = require("data/collections")

local DeficitCalculator = {}

function DeficitCalculator:getOwnedMaterialCount(matName, mode)
    local owned = 0
    if self.srcBag ~= false then owned = owned + (self.backpackMaterials[matName] or 0) end
    if self.srcStorage ~= false then owned = owned + (self.storageMaterials[matName] or 0) end
    if self.srcBank ~= false then owned = owned + (self.bankMaterials[matName] or 0) end
    if self.srcBob ~= false then owned = owned + ((self.bobMaterials and self.bobMaterials[matName]) or 0) end
    return owned
end

--- Builds the combined damaged artefact map across Backpack, Bank, Workbench storage, BoB, and Targeted Collections.
local function buildCombinedArtefactsMap(self)
    local combinedArts = {}
    local benchArts = self.workbenchArtefacts or {}
    local bobArts = self.bobArtefacts or {}

    local function addOwned(map, field)
        for damagedName, count in pairs(map or {}) do
            if count and count > 0 and damagedName ~= "Tetracompass (unpowered)" then
                local entry = combinedArts[damagedName]
                if not entry then
                    entry = { inBag = 0, inBank = 0, inBench = 0, inBob = 0, rawCount = 0 }
                    combinedArts[damagedName] = entry
                end
                entry[field]   = count
                entry.rawCount = entry.rawCount + count
            end
        end
    end
    if self.srcBag ~= false then addOwned(self.backpackArtefacts, "inBag") end
    if self.srcBank ~= false then addOwned(self.bankArtefacts, "inBank") end
    if self.srcWorkbench ~= false then addOwned(benchArts, "inBench") end
    if self.srcBob ~= false then addOwned(bobArts, "inBob") end

    local tetraArt = Artefacts and Artefacts.findRestoredByName and Artefacts.findRestoredByName("Tetracompass (unpowered)")
    if tetraArt and tetraArt.damagedName then
        local pieces = {
            "Tetracompass piece (left)",
            "Tetracompass piece (right)",
            "Tetracompass piece (dial)",
            "Tetracompass piece (needle)",
        }
        local function minSetsIn(map)
            if not map then return 0 end
            local m = 999999
            for _, p in ipairs(pieces) do
                local c = map[p] or 0
                if c < m then m = c end
            end
            return (m == 999999) and 0 or m
        end
        local totalMin = 999999
        for _, p in ipairs(pieces) do
            local c = 0
            if self.srcBag ~= false then c = c + ((self.backpackMaterials and self.backpackMaterials[p]) or 0) end
            if self.srcBank ~= false then c = c + ((self.bankMaterials and self.bankMaterials[p]) or 0) end
            if self.srcBob ~= false then c = c + ((self.bobMaterials and self.bobMaterials[p]) or 0) end
            if c < totalMin then totalMin = c end
        end
        if totalMin == 999999 then totalMin = 0 end
        if totalMin > 0 then
            local bagSets  = (self.srcBag ~= false) and minSetsIn(self.backpackMaterials) or 0
            local bankSets = (self.srcBank ~= false) and minSetsIn(self.bankMaterials) or 0
            local bobSets  = (self.srcBob ~= false) and minSetsIn(self.bobMaterials) or 0
            local accounted = bagSets + bankSets + bobSets
            if totalMin > accounted then
                if self.srcBank ~= false and countMapEntries(self.bankMaterials) > 0 then
                    bankSets = bankSets + (totalMin - accounted)
                else
                    bagSets = bagSets + (totalMin - accounted)
                end
            end
            combinedArts[tetraArt.damagedName] = {
                inBag    = bagSets,
                inBank   = bankSets,
                inBench  = 0,
                inBob    = bobSets,
                rawCount = totalMin,
            }
        end
    end

    local colTargets = self:getTargetedArtefactRequirements()
    for damagedName, targetInfo in pairs(colTargets) do
        local entry = combinedArts[damagedName]
        if entry then
            entry.colTarget       = targetInfo.count
            entry.colNames        = targetInfo.collections
            entry.ownedRestored   = targetInfo.ownedRestored
            entry.neededToRestore = targetInfo.neededToRestore
            entry.isSubmitted     = targetInfo.isSubmitted
            entry.isTargetedCol   = true
            entry.rawCount = targetInfo.neededToRestore or 0
        else
            combinedArts[damagedName] = {
                inBag           = (self.srcBag ~= false) and (self.backpackArtefacts[damagedName] or 0) or 0,
                inBank          = (self.srcBank ~= false) and (self.bankArtefacts[damagedName] or 0) or 0,
                inBench         = (self.srcWorkbench ~= false) and (benchArts[damagedName] or 0) or 0,
                inBob           = (self.srcBob ~= false) and (bobArts[damagedName] or 0) or 0,
                rawCount        = targetInfo.neededToRestore or 0,
                colTarget       = targetInfo.count or 0,
                colNames        = targetInfo.collections,
                ownedRestored   = targetInfo.ownedRestored,
                neededToRestore = targetInfo.neededToRestore or 0,
                isSubmitted     = targetInfo.isSubmitted,
                isTargetedCol   = true,
            }
        end
    end

    local function addRestoredMap(restMap)
        for artName, count in pairs(restMap or {}) do
            if count and count > 0 and artName ~= "Tetracompass (unpowered)" and artName ~= "Tetracompass (powered)" then
                local art = Artefacts and Artefacts.findRestoredByName and Artefacts.findRestoredByName(artName)
                if art and art.damagedName and not combinedArts[art.damagedName] then
                    combinedArts[art.damagedName] = {
                        inBag         = 0,
                        inBank        = 0,
                        inBench       = 0,
                        inBob         = 0,
                        rawCount      = 0,
                        ownedRestored = count,
                    }
                end
            end
        end
    end
    if self.srcBag ~= false then addRestoredMap(self.backpackRestored) end
    if self.srcBank ~= false then addRestoredMap(self.bankRestored) end

    return combinedArts
end

--- Determines the default included quantity for a damaged artefact row.
local function resolveDefaultArtefactQty(self, art, info, rawCount, minTarget)
    if self.customArtefactCounts[art.damagedName] ~= nil then
        return self.customArtefactCounts[art.damagedName]
    elseif info.isTargetedCol then
        if info.isSubmitted then
            return 0
        elseif (info.colTarget or 0) > 0 then
            return info.colTarget
        else
            return 0
        end
    elseif minTarget > 0 then
        return minTarget
    elseif rawCount <= 0 then
        return 0
    elseif self.includeMode == "ZERO" then
        return 0
    elseif self.includeMode == "ONE" or not self.includeDuplicates then
        return 1
    end
    return math.max(1, rawCount)
end

--- Builds the sorted material requirement rows from `requiredByMat`.
local function buildMaterialRows(self, requiredByMat, mode)
    local materialsList             = {}
    local filteredMaterials         = {}
    local distinctMaterialsRequired = 0
    local distinctMaterialsShort    = 0
    local totalMaterialsShort       = 0
    local playerLvl                 = self:getPlayerArchLevel()

    for matName, reqCount in pairs(requiredByMat) do
        if reqCount > 0 then
            local matDef = Materials.get(matName) or {
                name           = matName,
                level          = 1,
                isArchMaterial = false,
                caches         = {},
                order          = 999,
            }
            if not self.filterByLevel or matDef.isArchMaterial == false or (matDef.level or 1) <= playerLvl then
                distinctMaterialsRequired = distinctMaterialsRequired + 1

                local inBag     = (self.srcBag ~= false) and (self.backpackMaterials[matName] or 0) or 0
                local inStorage = (self.srcStorage ~= false) and (self.storageMaterials[matName] or 0) or 0
                local inBank    = (self.srcBank ~= false) and (self.bankMaterials[matName] or 0) or 0
                local inBob     = (self.srcBob ~= false) and ((self.bobMaterials and self.bobMaterials[matName]) or 0) or 0
                local owned     = self:getOwnedMaterialCount(matName, mode)

                local short   = math.max(0, reqCount - owned)
                local surplus = math.max(0, owned - reqCount)
                local usableNow = inBag + inStorage
                local withdrawNeeded = (short == 0) and math.max(0, reqCount - usableNow) or 0
                local needsWithdraw = (withdrawNeeded > 0)
                if short > 0 then
                    distinctMaterialsShort = distinctMaterialsShort + 1
                    totalMaterialsShort    = totalMaterialsShort + short
                end

                local row = {
                    name           = matName,
                    material       = matDef,
                    required       = reqCount,
                    owned          = owned,
                    ownedBag       = inBag,
                    ownedStorage   = inStorage,
                    ownedBank      = inBank,
                    ownedBob       = inBob,
                    usableNow      = usableNow,
                    withdrawNeeded = withdrawNeeded,
                    needsWithdraw  = needsWithdraw,
                    short          = short,
                    surplus        = surplus,
                    isReady        = (short == 0),
                }

                table.insert(materialsList, row)
                local matFilter = self.matFilter or (self.shortOnly and "short" or "all")
                if matFilter == "all"
                    or (matFilter == "short" and short > 0)
                    or (matFilter == "actionable" and (short > 0 or needsWithdraw)) then
                    table.insert(filteredMaterials, row)
                end
            end
        end
    end

    local function sortMats(a, b)
        local aRank = (a.short > 0 and 0) or (a.needsWithdraw and 1) or 2
        local bRank = (b.short > 0 and 0) or (b.needsWithdraw and 1) or 2
        if aRank ~= bRank then
            return aRank < bRank
        end
        if a.material.level ~= b.material.level then
            return a.material.level < b.material.level
        end
        return a.name < b.name
    end

    table.sort(materialsList, sortMats)
    table.sort(filteredMaterials, sortMats)

    return materialsList, filteredMaterials, distinctMaterialsRequired, distinctMaterialsShort, totalMaterialsShort
end

--- Simulates sequential restoration across `artefactsList` using the player's owned material pool.
local function computeSequentialRestorableCounts(artefactsList, materialsList)
    local pool = {}
    for _, row in ipairs(materialsList) do
        pool[row.name] = row.owned
    end

    local restorableArtefacts = 0
    for _, item in ipairs(artefactsList) do
        local toRestore = (item.toRestoreCount ~= nil) and item.toRestoreCount or item.effectiveCount
        if not item.excluded and toRestore > 0 then
            local canMake    = 0
            local maxCanMake = math.min(toRestore, item.ownedDamaged or 0)
            for _ = 1, maxCanMake do
                local enough = true
                for _, req in ipairs(item.artefact.materials) do
                    if (pool[req.name] or 0) < req.count then
                        enough = false
                        break
                    end
                end
                if enough then
                    for _, req in ipairs(item.artefact.materials) do
                        pool[req.name] = (pool[req.name] or 0) - req.count
                    end
                    canMake = canMake + 1
                    restorableArtefacts = restorableArtefacts + 1
                else
                    break
                end
            end
            item.restorableCount = canMake
        else
            item.restorableCount = 0
        end
    end
    return restorableArtefacts
end

function DeficitCalculator:recalculate(triggerInvType)
    self:scanAllInventories(triggerInvType)

    self._recalcSeq = (self._recalcSeq or 0) + 1
    self._cachedColTargets = nil
    self._cachedNeededCounts = {}
    self._cachedArtByDamaged = {}

    local mode         = self:getSourceMode()
    local combinedArts = buildCombinedArtefactsMap(self)
    local hasTargeted  = self:hasAnyTargetedCollections()
    local playerLvl    = self:getPlayerArchLevel()

    local artefactsList   = {}
    local requiredByMat   = {}
    local totalArtefacts  = 0
    local uniqueArtefacts = 0
    local totalXp         = 0
    local totalChronotes  = 0

    for damagedName, info in pairs(combinedArts) do
        local art = Artefacts.findByName(damagedName)
        if art then
            local rawCount  = info.rawCount or 0
            local minTarget = (info.neededToRestore and info.neededToRestore > 0) and info.neededToRestore or 0

            local ownedDamagedInfo = (info.inBag or 0) + (info.inBank or 0) + (info.inBench or 0) + (info.inBob or 0)
            local bagRestored   = (self.srcBag ~= false) and ((self.backpackRestored and self.backpackRestored[art.name]) or 0) or 0
            local bankRestored  = (self.srcBank ~= false) and ((self.bankRestored and self.bankRestored[art.name]) or 0) or 0
            local ownedRestored = math.max(info.ownedRestored or 0, bagRestored + bankRestored)

            local keep = true
            if self.artefactFilter == "TARGETED" then
                keep = info.isTargetedCol or (info.colTarget and info.colTarget > 0)
            elseif self.artefactFilter == "OWNED" then
                keep = (ownedDamagedInfo > 0) or (ownedRestored > 0)
            elseif hasTargeted then
                keep = info.isTargetedCol or (ownedDamagedInfo > 0) or (ownedRestored > 0)
            end

            if keep and (info.isTargetedCol or rawCount > 0 or minTarget > 0 or ownedRestored > 0)
                and (self.levelFilterMode ~= "complete" or (art.level or 1) <= playerLvl) then
                uniqueArtefacts = uniqueArtefacts + 1
                local isExcluded     = (self.excludedArtefacts[art.damagedName] ~= nil)
                local defaultQty     = resolveDefaultArtefactQty(self, art, info, rawCount, minTarget)
                local targetCount    = self.customArtefactCounts[art.damagedName] or defaultQty
                local effectiveCount = isExcluded and 0 or targetCount

                local toRestoreCount = (info.isTargetedCol and self.customArtefactCounts[art.damagedName] == nil)
                    and math.max(0, effectiveCount - ownedRestored)
                    or effectiveCount

                totalArtefacts = totalArtefacts + toRestoreCount
                totalXp        = totalXp + (art.xp * toRestoreCount)
                totalChronotes = totalChronotes + (art.chronotes * effectiveCount)

                local ownedDamaged    = ownedDamagedInfo
                local matPossibleNow  = 999999
                local missingMatTypes = 0
                for _, req in ipairs(art.materials) do
                    if toRestoreCount > 0 then
                        requiredByMat[req.name] = (requiredByMat[req.name] or 0) + (req.count * toRestoreCount)
                    end
                    local ownedMat     = self:getOwnedMaterialCount(req.name, mode)
                    local copiesForMat = (req.count > 0) and math.floor(ownedMat / req.count) or 999999
                    if copiesForMat < matPossibleNow then
                        matPossibleNow = copiesForMat
                    end
                    if ownedMat < (req.count * math.max(1, toRestoreCount)) then
                        missingMatTypes = missingMatTypes + 1
                    end
                end
                if matPossibleNow == 999999 then matPossibleNow = 0 end
                local maxPossibleNow = math.min(ownedDamaged, matPossibleNow)

                local itemEntry = {
                    artefact        = art,
                    inBag           = info.inBag or 0,
                    inBank          = info.inBank or 0,
                    inBench         = info.inBench or 0,
                    inBob           = info.inBob or 0,
                    ownedDamaged    = ownedDamaged,
                    bagRestored     = bagRestored,
                    bankRestored    = bankRestored,
                    rawCount        = rawCount,
                    targetCount     = targetCount,
                    effectiveCount  = effectiveCount,
                    toRestoreCount  = toRestoreCount,
                    excluded        = isExcluded,
                    maxPossibleNow  = maxPossibleNow,
                    matPossibleNow  = matPossibleNow,
                    missingMatTypes = missingMatTypes,
                    colTarget       = info.colTarget or 0,
                    colNames        = info.colNames,
                    ownedRestored   = ownedRestored,
                    neededToRestore = info.neededToRestore or 0,
                    isSubmitted     = info.isSubmitted or false,
                    isTargetedCol   = info.isTargetedCol or false,
                }
                self._cachedArtByDamaged[art.damagedName] = itemEntry
                table.insert(artefactsList, itemEntry)
            end
        end
    end

    table.sort(artefactsList, function(a, b)
        local aSub = a.isSubmitted and 1 or 0
        local bSub = b.isSubmitted and 1 or 0
        if aSub ~= bSub then return aSub < bSub end
        if a.artefact.level ~= b.artefact.level then return a.artefact.level < b.artefact.level end
        return (a.artefact.order or 0) < (b.artefact.order or 0)
    end)

    local materialsList, filteredMaterials, distinctMaterialsRequired, distinctMaterialsShort, totalMaterialsShort =
        buildMaterialRows(self, requiredByMat, mode)
    local restorableArtefacts = computeSequentialRestorableCounts(artefactsList, materialsList)
    local readyRestoredArtefacts = 0
    for _, item in ipairs(artefactsList) do
        if not item.excluded and not item.isSubmitted and (item.ownedRestored or 0) > 0 then
            local cap = (item.effectiveCount > 0) and item.effectiveCount or math.max(1, item.colTarget or 1)
            readyRestoredArtefacts = readyRestoredArtefacts + math.min(cap, item.ownedRestored)
        end
    end

    self.lastResult = {
        artefacts                 = artefactsList,
        materials                 = materialsList,
        filteredMaterials         = filteredMaterials,
        totalArtefacts            = totalArtefacts,
        uniqueArtefacts           = uniqueArtefacts,
        restorableArtefacts       = restorableArtefacts,
        readyRestoredArtefacts    = readyRestoredArtefacts,
        totalXp                   = totalXp,
        totalChronotes            = totalChronotes,
        distinctMaterialsRequired = distinctMaterialsRequired,
        distinctMaterialsShort    = distinctMaterialsShort,
        totalMaterialsShort       = totalMaterialsShort,
    }

    return self.lastResult
end

function DeficitCalculator.attach(Tracker)
    for k, v in pairs(DeficitCalculator) do
        if k ~= "attach" and type(v) == "function" then
            Tracker[k] = v
        end
    end
end

return DeficitCalculator
