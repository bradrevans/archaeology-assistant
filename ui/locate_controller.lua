-- ui/locate_controller.lua
-- Single-responsibility coordinator for active Locate targets, DB persistence,
-- auto-clear checks, and LocateWindow synchronization.

local DB        = require("core/db")
local Artefacts = require("data/artefacts")
local Materials = require("data/materials")
local Locations = require("data/locations")

local LocateController = {}

function LocateController.canLocateArtefact(art)
    if not art then return false end
    if art.isTetracompass then return false end
    local lowerName = string.lower(tostring(art.name or ""))
    if string.find(lowerName, "tetracompass", 1, true) then
        return false
    end
    return true
end

function LocateController.getNeededQty(window, spec, res)
    if not window or not spec or not window.tracker then return 0 end
    if spec.kind == "artefact" then
        if window.tracker.getArtefactNeededCount then
            return window.tracker:getArtefactNeededCount(spec.damagedName, spec.itemName) or 0
        end
        return 0
    end
    local mats = (res and res.materials) or (window.tracker.lastResult and window.tracker.lastResult.materials) or {}
    local targetLower = string.lower(spec.key or "")
    for _, row in ipairs(mats) do
        if row.name and string.lower(row.name) == targetLower then
            return row.short or 0
        end
    end
    return 0
end

function LocateController.saveTargetToDB(window)
    local spec = window and window._activeLocateSpec
    if spec and spec.kind and spec.key then
        local autoFlag = spec.autoClearOnComplete and 1 or 0
        DB.set("arch_locate_target", string.format("%s|%s|%d", tostring(spec.kind), tostring(spec.key), autoFlag))
    else
        DB.set("arch_locate_target", "")
    end
end

function LocateController.syncTargetFromDB(window)
    local curAcct = DB.getActiveAccount and DB.getActiveAccount() or nil
    if not curAcct or curAcct == window._loadedLocateAcct then
        return
    end
    window._loadedLocateAcct = curAcct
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
            if art and LocateController.canLocateArtefact(art) then
                spec = Locations.getArtefactFocusSpec({ artefact = art })
            end
        elseif kind == "material" and key and key ~= "" then
            local mat = Materials.get(key)
            if mat and mat.isArchMaterial ~= false then
                spec = Locations.getMaterialFocusSpec({ material = mat, name = mat.name }, window.prioritiseCaches)
            end
        end
        if spec and spec.key then
            spec.autoClearOnComplete = (autoFlag == "1")
        else
            spec = nil
        end
    end

    if spec then
        window._activeLocateKey  = spec.key
        window._activeLocateSpec = spec
        if window.overlay and window.overlay.setFocusTarget then
            window.overlay:setFocusTarget(spec)
        end
    else
        window._activeLocateKey  = nil
        window._activeLocateSpec = nil
        if window.overlay and window.overlay.setFocusTarget then
            window.overlay:setFocusTarget(nil)
        end
    end
end

function LocateController.updateWindow(window)
    if not window or not window.locateWindow then return end
    local spec = window._activeLocateSpec
    if not spec or window.locateWindowEnabled == false then
        window.locateWindow:closeProgrammatic()
        return
    end
    local step, chebDist, closeRadius = nil, nil, 5
    if window.overlay and window.overlay.getGuidanceSnapshot then
        step, chebDist, closeRadius = window.overlay:getGuidanceSnapshot()
    end
    window.locateWindow:updateState(spec, step, chebDist, closeRadius)
end

function LocateController.setWindowEnabled(window, enabled)
    local nextVal = (enabled == true)
    window.locateWindowEnabled = nextVal
    DB.setBool("arch_locate_window_enabled", nextVal)
    LocateController.updateWindow(window)
    return nextVal
end

function LocateController.clearTarget(window)
    if not window._activeLocateKey and not window._activeLocateSpec then
        return false
    end
    window._activeLocateKey  = nil
    window._activeLocateSpec = nil
    LocateController.saveTargetToDB(window)
    if window.overlay and window.overlay.setFocusTarget then
        window.overlay:setFocusTarget(nil)
    end
    if window.locateWindow then
        window.locateWindow:closeProgrammatic()
    end
    return true
end

function LocateController.toggleTarget(window, kind, item)
    if not item then return end
    local spec
    if kind == "artefact" then
        if not LocateController.canLocateArtefact(item.artefact) then
            return
        end
        spec = Locations.getArtefactFocusSpec(item)
    else
        local mat = item.material
        if mat and mat.isArchMaterial == false then
            return
        end
        spec = Locations.getMaterialFocusSpec(item, window.prioritiseCaches)
    end
    if not spec or not spec.key then return end

    if window._activeLocateKey == spec.key then
        LocateController.clearTarget(window)
    else
        local curNeeded = LocateController.getNeededQty(window, spec, window.tracker and window.tracker.lastResult)
        spec.autoClearOnComplete = (curNeeded > 0)
        window._activeLocateKey  = spec.key
        window._activeLocateSpec = spec
        LocateController.saveTargetToDB(window)
        if window.overlay and window.overlay.setFocusTarget then
            window.overlay:setFocusTarget(spec)
        end
    end
    window:refresh()
end

function LocateController.setPrioritiseCaches(window, cachesOnly)
    local nextVal = (cachesOnly ~= false)
    window.prioritiseCaches = nextVal
    DB.setBool("arch_prioritise_caches", nextVal)
    local cur = window._activeLocateSpec
    if cur and cur.kind == "material" and cur.key then
        local mat = Materials.get(cur.key)
        if mat and mat.isArchMaterial ~= false then
            local newSpec = Locations.getMaterialFocusSpec({ material = mat, name = mat.name }, window.prioritiseCaches)
            if newSpec and newSpec.key then
                newSpec.autoClearOnComplete = cur.autoClearOnComplete
                window._activeLocateSpec = newSpec
                if window.overlay and window.overlay.setFocusTarget then
                    window.overlay:setFocusTarget(newSpec)
                end
                LocateController.updateWindow(window)
            end
        end
    end
end

function LocateController.checkAutoClear(window, res)
    local spec = window._activeLocateSpec
    if not spec then return end
    local needed = LocateController.getNeededQty(window, spec, res)
    if needed > 0 then
        if not spec.autoClearOnComplete then
            spec.autoClearOnComplete = true
            LocateController.saveTargetToDB(window)
        end
    elseif spec.autoClearOnComplete then
        LocateController.clearTarget(window)
    end
end

return LocateController
