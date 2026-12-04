-- core/spot_scanner.lua
-- World LocList scanner, config signature classifier, and player/entity coordinate helpers.

local Hotspots  = require("data/hotspots")
local Artefacts = require("data/artefacts")
local Utils     = require("core/utils")

local SpotScanner = {}

local hotspotArtefacts     = nil
local hotspotArtefactsList = nil
local rawNameSpotCache     = {}
local rawNameSpotCacheSize = 0
local locSigCache          = {}
local locSigCacheSize      = 0
local bestTierBySpotKey    = {}
local cachedLocQueryMode   = nil

local NEGATIVE_LOC_NAME_TOKENS = {
    "DECOR", "SCENERY", "PROP", "DEPLETED", "EMPTY", "INACTIVE",
    "INSCRIPTION", "EPITAPH", "PLAQUE", "TRANSLAT", "LORE", "MYSTERY", "STATIC",
    "NO_OP", "NOOP",
}

local NEGATIVE_CURSOR_TOKENS = {
    "INSPECT", "SEARCH", "INVESTIGATE", "READ", "STUDY",
    "TALK", "LISTEN", "OPEN", "CLOSE", "ENTER", "EXIT", "CLIMB",
    "UNLOCK", "LOCK", "PICKLOCK",
}

local function containsAnyToken(upperStr, tokens)
    if not upperStr or upperStr == "" then return false end
    for _, tok in ipairs(tokens) do
        if string.find(upperStr, tok, 1, true) then
            return true
        end
    end
    return false
end

local function inspectOp1Cursor(locCfg)
    if not locCfg then return nil, nil end
    local okFn, fn = pcall(function() return locCfg.GetOpCursor end)
    if not okFn or not fn then
        return nil, nil
    end
    local okCur, cur = pcall(locCfg.GetOpCursor, locCfg, 1)
    if not okCur or not cur then
        return nil, nil
    end
    local cName = nil
    pcall(function() cName = cur.configName or cur.name end)
    if not cName or cName == "" then
        cName = tostring(cur)
    end
    return cur, cName and tostring(cName) or nil
end

local function getLocConfigSignature(loc)
    if not loc then return { allow = true, tier = 0, op1 = "nil" } end

    local cfg, pCfg, cfgId, pCfgId
    pcall(function()
        cfg    = loc.config
        pCfg   = loc.parentConfig
        cfgId  = (cfg and cfg.id) or loc.configID
        pCfgId = pCfg and pCfg.id
    end)

    local cNum = tonumber(cfgId)
    local pNum = tonumber(pCfgId)
    local cacheKey = (cNum or pNum) and ((pNum or 0) * 1048576 + (cNum or 0)) or nil
    if cacheKey then
        local cached = locSigCache[cacheKey]
        if cached ~= nil then
            return cached
        end
    end

    local cfgName, pCfgName, pName = nil, nil, nil
    pcall(function()
        if cfg then
            cfgName = cfg.configName
        end
    end)
    pcall(function()
        if pCfg then
            pCfgName = pCfg.configName
            pName    = pCfg.name
        end
    end)

    local upperCfg      = cfgName and string.upper(tostring(cfgName)) or ""
    local upperPCfg     = pCfgName and string.upper(tostring(pCfgName)) or ""
    local combinedUpper = upperCfg .. " " .. upperPCfg

    local op1Cursor, op1Name = inspectOp1Cursor(cfg)
    if not op1Cursor and pCfg then
        local pOp1, pOp1Name = inspectOp1Cursor(pCfg)
        op1Cursor = pOp1
        op1Name   = pOp1Name
    end

    local tier = 0
    if string.find(combinedUpper, "EXCAVAT", 1, true)
        or string.find(combinedUpper, "HOTSPOT", 1, true)
        or string.find(combinedUpper, "CACHE", 1, true)
        or string.find(combinedUpper, "ARCH_", 1, true) then
        tier = tier + 16
    end
    if containsAnyToken(combinedUpper, NEGATIVE_LOC_NAME_TOKENS) then
        tier = tier - 16
    end

    local op1Upper = op1Name and string.upper(op1Name) or ""
    local hasArchNameSignal = string.find(combinedUpper, "ARCH", 1, true) ~= nil
        or string.find(combinedUpper, "EXCAVAT", 1, true) ~= nil
        or string.find(combinedUpper, "HOTSPOT", 1, true) ~= nil
        or string.find(combinedUpper, "CACHE", 1, true) ~= nil
    local hasArchCursorSignal = string.find(op1Upper, "ARCH", 1, true) ~= nil
        or string.find(op1Upper, "EXCAVAT", 1, true) ~= nil
        or string.find(op1Upper, "MATTOCK", 1, true) ~= nil
        or string.find(op1Upper, "DIG", 1, true) ~= nil

    if op1Cursor ~= nil then
        if containsAnyToken(op1Upper, NEGATIVE_CURSOR_TOKENS) then
            tier = tier - 8
        else
            tier = tier + 8
            if hasArchCursorSignal then
                tier = tier + 4
            end
        end
    end

    if pCfg ~= nil then
        tier = tier + 2
    end
    if string.sub(upperCfg, 1, 5) == "ARCH_" or string.sub(upperPCfg, 1, 5) == "ARCH_" then
        tier = tier + 1
    end

    local hasAnyMetadata = (cfgName ~= nil and cfgName ~= "")
        or (pCfgName ~= nil and pCfgName ~= "")
        or (op1Name ~= nil and op1Name ~= "")
    local allow = (tier >= 0) and (not hasAnyMetadata or hasArchNameSignal or hasArchCursorSignal)

    local sig = {
        allow    = allow,
        tier     = tier,
        sigKey   = cacheKey,
        cfgId    = cfgId,
        cfgName  = cfgName,
        pCfgId   = pCfgId,
        pCfgName = pCfgName,
        pName    = pName,
        op1      = op1Name or "nil",
    }

    if cacheKey then
        if locSigCacheSize >= 4096 then
            locSigCache = {}
            locSigCacheSize = 0
        end
        locSigCache[cacheKey] = sig
        locSigCacheSize = locSigCacheSize + 1
    end
    return sig
end

local function isExcavatableLoc(loc)
    local sig = getLocConfigSignature(loc)
    return sig.allow, sig.tier, sig
end

local function getEntityCoordGrid(entity)
    return entity.coordGrid
end

local function getEntityDisplayName(entity)
    return entity.displayName
end

local function classifyRawSpotName(rawName)
    local cached = rawNameSpotCache[rawName]
    if cached ~= nil then
        return cached
    end
    local clean = Utils.cleanText(rawName)
    if clean == "" then
        if rawNameSpotCacheSize >= 4096 then
            rawNameSpotCache = {}
            rawNameSpotCacheSize = 0
        end
        rawNameSpotCache[rawName] = false
        rawNameSpotCacheSize = rawNameSpotCacheSize + 1
        return false
    end

    local cacheMat = string.match(clean, "^[Mm]aterial [Cc]ache %((.+)%)")
        or string.match(clean, "^[Mm]aterial [Cc]ache%s*[:%-]%s*(.+)")
        or string.match(clean, "^(.+)%s+[Cc]ache$")
    local entry
    if cacheMat then
        entry = {
            isCache       = true,
            cacheMatLower = string.lower(cacheMat),
            clean         = clean,
        }
    else
        local hotspotDef, matchedName = Hotspots.findMatch(clean)
        if not hotspotDef then
            entry = false
        else
            entry = {
                isCache     = false,
                hotspotDef  = hotspotDef,
                matchedName = matchedName,
                clean       = clean,
            }
        end
    end

    if rawNameSpotCacheSize >= 4096 then
        rawNameSpotCache = {}
        rawNameSpotCacheSize = 0
    end
    rawNameSpotCache[rawName] = entry
    rawNameSpotCacheSize = rawNameSpotCacheSize + 1
    return entry
end

local function classifyFromConfigSig(sig)
    if not sig then return false end
    if sig.pName and sig.pName ~= "" then
        local c = classifyRawSpotName(sig.pName)
        if c then return c end
    end
    local cfgStr = sig.pCfgName or sig.cfgName
    if type(cfgStr) == "string" and cfgStr ~= "" then
        local upper = string.upper(cfgStr)
        if string.sub(upper, 1, 16) == "ARCH_EXCAVATION_" or string.sub(upper, 1, 5) == "ARCH_" then
            local body = (string.sub(upper, 1, 16) == "ARCH_EXCAVATION_")
                and string.sub(cfgStr, 17)
                or string.sub(cfgStr, 6)
            body = string.gsub(body, "_[Uu][Nn][Cc][Oo][Vv][Ee][Rr][Ee][Dd]$", "")
            body = string.gsub(body, "_[Cc][Oo][Vv][Ee][Rr][Ee][Dd]$", "")
            body = string.gsub(body, "_[Mm][Uu][Ll][Tt][Ii]$", "")
            body = string.gsub(body, "_%d+$", "")
            body = string.gsub(body, "_", " ")
            local c = classifyRawSpotName(body)
            if c then return c end
        end
    end
    return false
end

--- Builds and caches a lowercase hotspot name -> yielded artefacts lookup map and flat deduplicated list.
local function getHotspotArtefactsMap()
    if hotspotArtefacts then return hotspotArtefacts, hotspotArtefactsList end
    local map  = {}
    local list = {}
    for _, art in ipairs((Artefacts and Artefacts.LIST) or {}) do
        if art.location and art.location ~= "" then
            local locClean = Utils.cleanText(art.location)
            local _, matchedName = Hotspots.findMatch(locClean)
            local baseName = matchedName or Utils.trim(string.match(locClean, "^(.-)%s*%b()") or locClean)
            if baseName and baseName ~= "" then
                table.insert(list, art)
                local lowerKey = string.lower(baseName)
                map[lowerKey] = map[lowerKey] or {}
                table.insert(map[lowerKey], art)
                local normKey = Hotspots.normalizeKey(baseName)
                if normKey ~= "" and normKey ~= lowerKey then
                    map[normKey] = map[normKey] or {}
                    table.insert(map[normKey], art)
                end
            end
        end
    end
    hotspotArtefacts     = map
    hotspotArtefactsList = list
    return map, list
end

local function checkEntityValid(entity)
    if type(entity.isValid) == "function" then
        return entity:isValid()
    elseif entity.isValid ~= nil then
        return entity.isValid
    end
    return true
end

--- Checks if an RS3 world entity handle is still valid/alive.
local function isEntityAlive(entity)
    if not entity then return false end
    local ok, valid = pcall(checkEntityValid, entity)
    return ok and (valid == true or valid ~= false)
end

--- Resolves the bottom background UI layer to mount the clickthrough world overlay onto.
--- Mounting onto TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM places world overheads behind all
--- RuneScape UI interfaces (inventory, bank, chat, action bars, dialogs, assistant window).
local function resolveParent()
    if not ui or not ui.Interfaces or not id or not id.Component then
        return nil
    end
    if id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM then
        local ok, res = pcall(function() return ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM) end)
        if ok and res then return res end
    end
    if id.Component.TOPLEVEL_V2__GAME_AREA then
        local ok, res = pcall(function() return ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA) end)
        if ok and res then return res end
    end
    if id.Component.TOPLEVEL_V2__ROOT then
        local ok, res = pcall(function() return ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__ROOT) end)
        if ok and res then return res end
    end
    return nil
end

--- Returns the player's current world grid coordinates (`x`, `z`, `level`).
local function getPlayerCoordGrid()
    local pCoord = nil
    pcall(function()
        local p = (Player and Player.GetEntity and Player.GetEntity())
            or (PlayerList and PlayerList.Self and PlayerList.Self())
        pCoord = p and p.coordGrid
    end)
    return pCoord
end

local function getPlayerExcavateState()
    local pEntity, isAnimating, interacting = nil, false, nil
    pcall(function()
        pEntity = (Player and Player.GetEntity and Player.GetEntity())
            or (PlayerList and PlayerList.Self and PlayerList.Self())
        if Player and Player.IsAnimating then
            isAnimating = Player.IsAnimating() == true
        end
        if not isAnimating and pEntity then
            isAnimating = (pEntity.isAnimating == true) or (type(pEntity.animation) == "number" and pEntity.animation ~= -1)
        end
        if Player and Player.GetInteracting then
            interacting = Player.GetInteracting()
        elseif pEntity and pEntity.interacting then
            interacting = pEntity.interacting
        end
    end)
    return pEntity, isAnimating, interacting
end

local function callLocByDistance(pCoord)
    return LocList.ByDistance(pCoord, 32)
end

local function callLocFilter(pCoord)
    return LocList.Filter({ coordGrid = pCoord, range = 32 })
end

local function callLocAll()
    return LocList.All()
end

--- Queries nearby world location entities within 32 tiles of `pCoord`.
local function queryNearbyLocations(pCoord)
    if not LocList then return nil end
    if cachedLocQueryMode == "ByDistance" and pCoord and LocList.ByDistance then
        local ok, locs = pcall(callLocByDistance, pCoord)
        if ok and locs then return locs end
    elseif cachedLocQueryMode == "Filter" and pCoord and LocList.Filter then
        local ok, locs = pcall(callLocFilter, pCoord)
        if ok and locs then return locs end
    elseif cachedLocQueryMode == "All" and LocList.All then
        local ok, locs = pcall(callLocAll)
        if ok and locs then return locs end
    end

    if pCoord and LocList.ByDistance then
        local ok, locs = pcall(callLocByDistance, pCoord)
        if ok and locs then
            cachedLocQueryMode = "ByDistance"
            return locs
        end
    end
    if pCoord and LocList.Filter then
        local ok, locs = pcall(callLocFilter, pCoord)
        if ok and locs then
            cachedLocQueryMode = "Filter"
            return locs
        end
    end
    if LocList.All then
        local ok, locs = pcall(callLocAll)
        if ok and locs then
            cachedLocQueryMode = "All"
            return locs
        end
    end
    return nil
end

--- Iterates an RS3 entity list safely whether indexed numerically or via `pairs`.
local function iterateEntities(list, callback)
    if not list then return end
    local count = #list
    if count and count > 0 then
        for i = 1, count do
            local item = list[i]
            if item then callback(item) end
        end
        return
    end
    for _, item in pairs(list) do
        if item then callback(item) end
    end
end

--- Projects a 3D world coordinate grid (or entity fallback) to 2D screen coordinates via `ScreenConvert`.

local function computeDistSq(coordA, coordB)
    if coordA and coordB and coordA.x and coordA.z and coordB.x and coordB.z then
        local dx = coordA.x - coordB.x
        local dz = coordA.z - coordB.z
        return (dx * dx) + (dz * dz)
    end
    return 999999
end

SpotScanner.bestTierBySpotKey    = bestTierBySpotKey
SpotScanner.getLocConfigSignature = getLocConfigSignature
SpotScanner.isExcavatableLoc      = isExcavatableLoc
SpotScanner.getEntityCoordGrid    = getEntityCoordGrid
SpotScanner.getEntityDisplayName  = getEntityDisplayName
SpotScanner.classifyRawSpotName   = classifyRawSpotName
SpotScanner.classifyFromConfigSig = classifyFromConfigSig
SpotScanner.getHotspotArtefactsMap = getHotspotArtefactsMap
SpotScanner.checkEntityValid      = checkEntityValid
SpotScanner.isEntityAlive         = isEntityAlive
SpotScanner.resolveParent         = resolveParent
SpotScanner.getPlayerCoordGrid    = getPlayerCoordGrid
SpotScanner.getPlayerExcavateState = getPlayerExcavateState
SpotScanner.queryNearbyLocations  = queryNearbyLocations
SpotScanner.iterateEntities       = iterateEntities
SpotScanner.computeDistSq         = computeDistSq

return SpotScanner
