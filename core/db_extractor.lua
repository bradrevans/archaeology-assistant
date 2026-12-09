-- core/db_extractor.lua
-- Dynamically extracts and supplements Archaeology materials, artefacts, collections,
-- and excavation hotspots from the RS3 client's config.DBTable / config.DBRow APIs.
-- Falls back seamlessly to static data/* tables when running outside the RS3 client.

local Utils = require("core/utils")

local DBExtractor = {}

local function getCol(row, colIdx)
    if not row or not row.GetColumnValues then return {} end
    local ok, vals = pcall(function() return row:GetColumnValues(colIdx) end)
    if not ok or not vals then return {} end
    local out = {}
    pcall(function()
        for _, v in pairs(vals) do
            table.insert(out, v)
        end
    end)
    return out
end

local function getFirst(row, colIdx)
    local vals = getCol(row, colIdx)
    return vals[1]
end

local function getParamVal(obj, paramObj)
    if not obj or not paramObj or not obj.GetParamValue then return nil end
    local ok, val = pcall(function() return obj:GetParamValue(paramObj) end)
    if ok then return val end
    return nil
end

local function safeObjInfo(obj)
    if not obj then return nil, nil end
    local oid, oname = nil, nil
    pcall(function() oid = obj.id end)
    pcall(function() oname = obj.name end)
    return oid, oname
end

local function extractRecipeMaterials(restoredObj, damagedId)
    local mats = {}
    if not config or not config.Param then return mats end
    for i = 1, 10 do
        local pType = config.Param["RECIPE_INGREDIENT_TYPE_" .. i]
        local pNum  = config.Param["RECIPE_INGREDIENT_NUMBER_" .. i]
        if pType and pNum then
            local ingObj = getParamVal(restoredObj, pType)
            local ingNum = tonumber(getParamVal(restoredObj, pNum))
            if ingObj and ingNum and ingNum > 0 then
                local ingId, ingName = safeObjInfo(ingObj)
                if ingName and ingName ~= "" and ingId ~= damagedId then
                    table.insert(mats, {
                        id    = ingId,
                        name  = ingName,
                        count = ingNum,
                    })
                end
            end
        end
    end
    return mats
end

local function extractRecipeXp(restoredObj)
    if not config or not config.Param or not config.Param.RECIPE_XP_VALUE_1 then return nil end
    local raw = tonumber(getParamVal(restoredObj, config.Param.RECIPE_XP_VALUE_1))
    if raw and raw > 0 then
        return raw / 10
    end
    return nil
end

local function ensureMaterial(Materials, matId, matName, matLevel, isArch)
    if not matName or matName == "" then return nil end
    local existing = (matId and Materials.BY_ID[matId]) or Materials.get(matName)
    if existing then
        if matId and not existing.id then existing.id = matId end
        if matLevel and matLevel > 0 and (not existing.level or existing.level <= 1) then
            existing.level = matLevel
        end
        return existing
    end
    local entry = {
        id             = matId,
        name           = matName,
        level          = matLevel or 1,
        isArchMaterial = isArch == true,
        caches         = {},
    }
    table.insert(Materials.LIST, entry)
    Materials.BY_NAME[matName] = entry
    Materials.BY_LOWER[Utils.normalizeName(matName)] = entry
    if matId then Materials.BY_ID[matId] = entry end
    return entry
end

local function addUniqueString(list, val)
    if not val or val == "" then return end
    for _, existing in ipairs(list) do
        if existing == val then return end
    end
    table.insert(list, val)
end

local function rebuildMaterialIndices(Materials)
    table.sort(Materials.LIST, function(a, b)
        local aArch = a.isArchMaterial ~= false
        local bArch = b.isArchMaterial ~= false
        if aArch ~= bArch then return aArch end
        local aLvl = a.level or 1
        local bLvl = b.level or 1
        if aLvl ~= bLvl then return aLvl < bLvl end
        return (a.name or "") < (b.name or "")
    end)
    Materials.BY_NAME  = {}
    Materials.BY_LOWER = {}
    Materials.BY_ID    = {}
    for idx, mat in ipairs(Materials.LIST) do
        mat.order = idx
        Materials.BY_NAME[mat.name] = mat
        Materials.BY_LOWER[Utils.normalizeName(mat.name)] = mat
        if mat.id then
            Materials.BY_ID[mat.id] = mat
        end
    end
end

local function rebuildArtefactIndices(Artefacts)
    table.sort(Artefacts.LIST, function(a, b)
        local aLvl = a.level or 1
        local bLvl = b.level or 1
        if aLvl ~= bLvl then return aLvl < bLvl end
        return (a.name or "") < (b.name or "")
    end)
    Artefacts.BY_DAMAGED_LOWER = {}
    Artefacts.BY_BASE_LOWER    = {}
    Artefacts.BY_ID            = {}
    for idx, art in ipairs(Artefacts.LIST) do
        art.order = idx
        if art.damagedName then
            Artefacts.BY_DAMAGED_LOWER[Utils.normalizeName(art.damagedName)] = art
        end
        if art.name then
            Artefacts.BY_BASE_LOWER[Utils.normalizeName(art.name)] = art
        end
        if art.isTetracompass then
            Artefacts.BY_BASE_LOWER["tetracompass (powered)"] = art
        end
        if art.id then Artefacts.BY_ID[art.id] = art end
        if art.damagedId then Artefacts.BY_ID[art.damagedId] = art end
        if art.restoredId then Artefacts.BY_ID[art.restoredId] = art end
    end
end

local function rebuildCollectionIndices(Collections)
    table.sort(Collections.LIST, function(a, b)
        local aLvl = a.level or 1
        local bLvl = b.level or 1
        if aLvl ~= bLvl then return aLvl < bLvl end
        return (a.name or "") < (b.name or "")
    end)
    Collections.BY_NAME           = {}
    Collections.BY_LOWER          = {}
    Collections.BY_ARTEFACT_LOWER = {}
    for idx, col in ipairs(Collections.LIST) do
        col.order = idx
        col.location = Collections.getCollectorLocation(col.collector)
        Collections.BY_NAME[col.name] = col
        Collections.BY_LOWER[Utils.normalizeName(col.name)] = col
        for _, artName in ipairs(col.artefacts or {}) do
            local key = Utils.normalizeName(artName)
            if not Collections.BY_ARTEFACT_LOWER[key] then
                Collections.BY_ARTEFACT_LOWER[key] = {}
            end
            table.insert(Collections.BY_ARTEFACT_LOWER[key], col)
        end
    end
end

local function rebuildHotspotIndices(Hotspots)
    Hotspots.BY_LOWER = {}
    Hotspots._matchCache = {}
    for name, data in pairs(Hotspots.BY_NAME) do
        Hotspots.BY_LOWER[Utils.normalizeName(name)] = data
    end
    if Hotspots.normalizeKey then
        for name, data in pairs(Hotspots.BY_NAME) do
            local normKey = Hotspots.normalizeKey(name)
            if not Hotspots.BY_LOWER[normKey] then
                Hotspots.BY_LOWER[normKey] = data
            end
        end
    end
end

function DBExtractor.syncAll(Materials, Artefacts, Collections, Hotspots)
    if not config or not config.DBRow or not id or not id.DBTable then
        return false
    end

    local TID_COLLECTOR   = id.DBTable.COLLECTOR
    local TID_SITE        = id.DBTable.ARCH_SITE
    local TID_EXCAVATION  = id.DBTable.ARCH_EXCAVATION
    local TID_RESTORATION = id.DBTable.ARCH_RESTORATION

    local collectorRows = {}
    local siteRows      = {}
    local excRowsById   = {}
    local restRowsById  = {}

    for _, row in pairs(config.DBRow) do
        local okT, tid = pcall(function() return row.ownerDBTable and row.ownerDBTable.id end)
        if okT and tid then
            if tid == TID_COLLECTOR then
                table.insert(collectorRows, row)
            elseif tid == TID_SITE then
                table.insert(siteRows, row)
            elseif tid == TID_EXCAVATION then
                excRowsById[row.id] = row
            elseif tid == TID_RESTORATION then
                restRowsById[row.id] = row
            end
        end
    end

    local stats = { arts = 0, mats = 0, spots = 0, cols = 0 }

    -- 1. Extract / update Artefacts & Recipe Materials from ARCH_RESTORATION
    local artByRestRowId = {}
    for rowId, row in pairs(restRowsById) do
        local level       = tonumber(getFirst(row, 5))
        local damagedObj  = getFirst(row, 6)
        local restoredObj = getFirst(row, 7)
        local damagedId, damagedName   = safeObjInfo(damagedObj)
        local restoredId, restoredName = safeObjInfo(restoredObj)

        if restoredName and restoredName ~= "" and (damagedId or restoredId) then
            local primaryId = damagedId or restoredId
            local recipeMats = extractRecipeMaterials(restoredObj, damagedId)
            local recipeXp   = extractRecipeXp(restoredObj)

            for _, m in ipairs(recipeMats) do
                ensureMaterial(Materials, m.id, m.name, nil, false)
            end

            local art = Artefacts.findById(primaryId)
                or (restoredId and Artefacts.findById(restoredId))
                or Artefacts.findRestoredByName(restoredName)

            local isTetracompass = (not damagedId) and (string.find(string.lower(restoredName), "^tetracompass") ~= nil)
            local resolvedDamagedName = damagedName
                or (isTetracompass and "Tetracompass (unassembled)")
                or (damagedId and (restoredName .. " (damaged)") or restoredName)

            if art then
                art.id          = primaryId
                art.damagedId   = damagedId
                art.restoredId  = restoredId or art.restoredId
                art.name        = restoredName
                art.isTetracompass = isTetracompass or art.isTetracompass
                art.damagedName = resolvedDamagedName or art.damagedName
                if level and level > 0 then art.level = level end
                if recipeXp and recipeXp > 0 then art.xp = recipeXp end
                if #recipeMats > 0 then
                    art.materials = {}
                    for _, m in ipairs(recipeMats) do
                        table.insert(art.materials, { name = m.name, count = m.count })
                    end
                end
            else
                local cleanMats = {}
                for _, m in ipairs(recipeMats) do
                    table.insert(cleanMats, { name = m.name, count = m.count })
                end
                art = {
                    id          = primaryId,
                    damagedId   = damagedId,
                    restoredId  = restoredId,
                    name        = restoredName,
                    isTetracompass = isTetracompass,
                    damagedName = resolvedDamagedName,
                    level       = level or 1,
                    location    = "Archaeology Dig Site",
                    xp          = recipeXp or 0,
                    chronotes   = (Artefacts.CHRONOTES and (Artefacts.CHRONOTES[restoredName] or Artefacts.CHRONOTES[Utils.normalizeName(restoredName)])) or 0,
                    materials   = cleanMats,
                }
                table.insert(Artefacts.LIST, art)
                stats.arts = stats.arts + 1
            end
            artByRestRowId[rowId] = art
        end
    end
    rebuildArtefactIndices(Artefacts)

    -- 2. Map ARCH_SITE -> section rows -> hotspots & caches
    Hotspots.DIG_SITES = Hotspots.DIG_SITES or {}
    local excSiteName = {}
    local excSubSiteName = {}
    local function mapSiteSubRow(sub, parentSiteName, subName, depth)
        if (type(sub) ~= "table" and type(sub) ~= "userdata") or not sub.id then return end
        if parentSiteName and parentSiteName ~= "" then
            excSiteName[sub.id] = parentSiteName
        elseif not excSiteName[sub.id] and subName and subName ~= "" then
            excSiteName[sub.id] = subName
        end
        if subName and subName ~= "" then
            excSubSiteName[sub.id] = subName
        end
        if depth >= 2 then return end
        local rowLabel = getFirst(sub, 3)
        local nextSubName = (depth == 1 and rowLabel and rowLabel ~= "") and rowLabel or subName
        for _, child in ipairs(getCol(sub, 17)) do
            mapSiteSubRow(child, parentSiteName, nextSubName, depth + 1)
        end
        for _, child in ipairs(getCol(sub, 18)) do
            mapSiteSubRow(child, parentSiteName, nextSubName, depth + 1)
        end
    end
    -- Pass 1: Parent dig sites (c2 == 1)
    for _, sRow in ipairs(siteRows) do
        local sKind = tonumber(getFirst(sRow, 2))
        local sIdx  = tonumber(getFirst(sRow, 1))
        local sName = getFirst(sRow, 3)
        if sKind == 1 and sName and sName ~= "" then
            local info = {
                name     = sName,
                index    = sIdx,
                mapDynId = (sIdx and sIdx >= 1) and (sIdx - 1) or nil,
            }
            Hotspots.DIG_SITES[sName] = info
            Hotspots.DIG_SITES[string.lower(sName)] = info
            for _, sub in ipairs(getCol(sRow, 17)) do
                mapSiteSubRow(sub, sName, nil, 1)
            end
            for _, sub in ipairs(getCol(sRow, 18)) do
                mapSiteSubRow(sub, sName, nil, 1)
            end
        end
    end
    -- Pass 2: Standalone sub-sites (c2 ~= 1) not attached to a parent dig site
    for _, sRow in ipairs(siteRows) do
        local sKind = tonumber(getFirst(sRow, 2))
        local sName = getFirst(sRow, 3)
        if sKind ~= 1 and sName and sName ~= "" then
            for _, sub in ipairs(getCol(sRow, 18)) do
                if (type(sub) == "table" or type(sub) == "userdata") and sub.id then
                    if not excSiteName[sub.id] then excSiteName[sub.id] = sName end
                    if not excSubSiteName[sub.id] then excSubSiteName[sub.id] = sName end
                end
            end
        end
    end

    -- 3. Extract / update Material Caches & Hotspots from ARCH_EXCAVATION
    local hotspotSitesByMat = {}
    for rowId, row in pairs(excRowsById) do
        local kind  = tonumber(getFirst(row, 2))
        local hName = getFirst(row, 3)
        local hLvl  = tonumber(getFirst(row, 5))
        local c16   = getCol(row, 16)
        local c18   = getCol(row, 18)

        if kind == 2 and #c16 > 0 then
            -- Material Cache
            local matObj = c16[1]
            local mId, mName = safeObjInfo(matObj)
            if mName and mName ~= "" then
                local matEntry = ensureMaterial(Materials, mId, mName, hLvl, true)
                if matEntry then
                    matEntry.isArchMaterial = true
                    if hLvl and hLvl > 0 then matEntry.level = hLvl end
                    local sName = excSiteName[rowId]
                    if sName then
                        matEntry.caches = matEntry.caches or {}
                        addUniqueString(matEntry.caches, sName)
                    end
                    stats.mats = stats.mats + 1
                end
            end
        elseif kind == 1 and hName and hName ~= "" then
            -- Excavation Hotspot
            local sName = excSiteName[rowId]
            local spotMats = {}
            for _, entry in ipairs(c16) do
                if type(entry) ~= "number" then
                    local mId, mName = safeObjInfo(entry)
                    if mName and mName ~= "" then
                        ensureMaterial(Materials, mId, mName, nil, true)
                        addUniqueString(spotMats, mName)
                        if sName then
                            hotspotSitesByMat[mName] = hotspotSitesByMat[mName] or {}
                            addUniqueString(hotspotSitesByMat[mName], sName)
                        end
                    end
                end
            end
            if #spotMats > 0 then
                local existingSpot = Hotspots.BY_NAME[hName]
                Hotspots.BY_NAME[hName] = {
                    level     = hLvl or (existingSpot and existingSpot.level) or 1,
                    materials = spotMats,
                    digSite   = sName or (existingSpot and existingSpot.digSite),
                    subSite   = excSubSiteName[rowId] or (existingSpot and existingSpot.subSite),
                }
                stats.spots = stats.spots + 1
            end

            for _, item in ipairs(c18) do
                if type(item) ~= "number" and item.id and artByRestRowId[item.id] then
                    local art = artByRestRowId[item.id]
                    if sName and sName ~= "" and (not art.digSite or art.digSite == "") then
                        art.digSite = sName
                    end
                    if (not art.location or art.location == "" or art.location == "Archaeology Dig Site") then
                        art.location = sName and string.format("%s (%s)", hName, sName) or hName
                    end
                end
            end
        end
    end

    for _, matEntry in ipairs(Materials.LIST) do
        if matEntry.isArchMaterial then
            local hotspotSites = hotspotSitesByMat[matEntry.name]
            if hotspotSites and #hotspotSites > 0 then
                matEntry.caches = matEntry.caches or {}
                for _, sName in ipairs(hotspotSites) do
                    addUniqueString(matEntry.caches, sName)
                end
            end
        end
        if matEntry.caches and #matEntry.caches > 1 then
            table.sort(matEntry.caches)
        end
    end
    rebuildMaterialIndices(Materials)
    rebuildHotspotIndices(Hotspots)

    -- 4. Extract / update Collectors & Collections from COLLECTOR -> COLLECTION_LOG -> COLLECTION
    local seenColRows = {}
    local function processCollectionRow(colRow, collectorName)
        if not colRow or (colRow.id and seenColRows[colRow.id]) then return end
        if tonumber(getFirst(colRow, 3)) ~= 2 then return end
        local colName = getFirst(colRow, 5)
        if not colName or colName == "" then return end
        if colRow.id then seenColRows[colRow.id] = true end

        local flags = getCol(colRow, 6)
        local isRepeatable = (flags[2] == true)
        local oneTimeNote = getFirst(colRow, 7)
        local recurringText = getFirst(colRow, 8)
        local achObj = getFirst(colRow, 10)
        local achId = nil
        pcall(function() achId = achObj and achObj.id end)

        local artNames = {}
        local artObjConfigs = {}
        local maxArtLvl = 1
        local minArtLvl = nil
        for _, artObj in ipairs(getCol(colRow, 14)) do
            local aId, aName = safeObjInfo(artObj)
            if aName and aName ~= "" then
                table.insert(artNames, aName)
                local okCfg, aCfg = pcall(function() return artObj.configName end)
                if okCfg and aCfg and aCfg ~= "" then
                    artObjConfigs[aName] = aCfg
                end
                local artDef = (aId and Artefacts.findById(aId)) or Artefacts.findRestoredByName(aName)
                if artDef and artDef.level then
                    if artDef.level > maxArtLvl then
                        maxArtLvl = artDef.level
                    end
                    if not minArtLvl or artDef.level < minArtLvl then
                        minArtLvl = artDef.level
                    end
                end
            end
        end
        minArtLvl = minArtLvl or maxArtLvl

        local colCfgName = nil
        pcall(function() colCfgName = colRow.configName end)

        local resolvedCollector = collectorName
        if not resolvedCollector or resolvedCollector == "" then
            resolvedCollector = string.find(colName, "^Museum %-") and "Velucia" or "Unknown"
        end

        local col = Collections.BY_NAME[colName] or Collections.BY_LOWER[Utils.normalizeName(colName)]
        if col then
            if colCfgName and colCfgName ~= "" then col.configName = colCfgName end
            if next(artObjConfigs) ~= nil then col.artObjConfigs = artObjConfigs end
            if resolvedCollector ~= "Unknown" then col.collector = resolvedCollector end
            col.isRepeatable = isRepeatable
            if oneTimeNote and oneTimeNote ~= "" and (not col.oneTimeReward or col.oneTimeReward == "") then
                col.oneTimeReward = oneTimeNote
            end
            if recurringText and recurringText ~= "" and (not col.recurringReward or col.recurringReward == "") then
                col.recurringReward = recurringText
            end
            if achId then col.achievementId = achId end
            if #artNames > 0 then col.artefacts = artNames end
            if maxArtLvl > 1 and (not col.level or col.level <= 1) then
                col.level = maxArtLvl
            end
            col.minLevel = minArtLvl
        else
            local extra = Collections.EXTRAS and (Collections.EXTRAS[colName] or Collections.EXTRAS[Utils.normalizeName(colName)])
            local hasExtraOneTime = (extra and extra.oneTimeReward ~= nil)
            local hasExtraRecurring = (extra and extra.recurringReward ~= nil)
            table.insert(Collections.LIST, {
                order           = #Collections.LIST + 1,
                name            = colName,
                configName      = colCfgName,
                artObjConfigs   = artObjConfigs,
                level           = maxArtLvl,
                minLevel        = minArtLvl,
                collector       = resolvedCollector,
                oneTimeReward   = hasExtraOneTime and extra.oneTimeReward or (oneTimeNote or ""),
                recurringReward = hasExtraRecurring and extra.recurringReward or (recurringText or ""),
                chronotes       = (extra and extra.chronotes) or "",
                isRepeatable    = isRepeatable,
                achievementId   = achId,
                benefitType     = (extra and extra.benefitType) or "",
                specialBenefit  = (extra and extra.specialBenefit) or "",
                artefacts       = artNames,
            })
            Collections.BY_NAME[colName] = Collections.LIST[#Collections.LIST]
            Collections.BY_LOWER[Utils.normalizeName(colName)] = Collections.LIST[#Collections.LIST]
            stats.cols = stats.cols + 1
        end
    end

    for _, cRow in ipairs(collectorRows) do
        local collectorName = getFirst(cRow, 2)
        local collectorLoc  = getFirst(cRow, 6)
        if collectorName and collectorName ~= "" and collectorLoc and collectorLoc ~= "" then
            if not Collections.COLLECTOR_LOCATIONS[collectorName] then
                Collections.COLLECTOR_LOCATIONS[collectorName] = collectorLoc
            end
        end
        local logRow = getFirst(cRow, 8)
        if logRow then
            for _, colRow in ipairs(getCol(logRow, 8)) do
                processCollectionRow(colRow, collectorName)
            end
        end
    end

    -- Also pick up permanent collections in ARCH_COLLECTOR_COLLECTION_LIST not attached to a collector log (e.g. Museum - Training Weapons),
    -- while excluding limited-time seasonal event collections (Bounty of Bones, Horrible Hollow Histories).
    if config.Enum and config.Enum.ARCH_COLLECTOR_COLLECTION_LIST then
        pcall(function()
            local e = config.Enum.ARCH_COLLECTOR_COLLECTION_LIST
            local count = e.valueCount or 0
            for i = 0, count - 1 do
                local colRow = e:GetOutputValue(i)
                if colRow then
                    processCollectionRow(colRow, nil)
                end
            end
        end)
    end
    rebuildCollectionIndices(Collections)

    print(string.format(
        "[Archaeology Assistant] Synced game DBTables (%d materials, %d artefacts, %d collections, %d hotspots).",
        #Materials.LIST, #Artefacts.LIST, #Collections.LIST, stats.spots
    ))
    return true
end

return DBExtractor
