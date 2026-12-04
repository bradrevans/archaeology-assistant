-- ui/guidance_renderer.lua
-- 3D world route line, directional arrow, and top-of-screen hotkey toast renderer.

local Locations   = require("data/locations")
local NavMemory   = require("core/nav_memory")
local SpotScanner = require("core/spot_scanner")
local Theme       = require("ui/theme")

local GuidanceRenderer = {}

local CLOSE_OVERHEAD_RADIUS = 5
local MAX_LINE_RADIUS       = 30
local LINE_SEGMENTS         = 24
local ARROW_PIXELS          = 17

local COL_GOLD       = Theme.COL_GOLD
local COL_CYAN       = Theme.COL_CYAN
local COL_BG_PILL    = Theme.makeColour(0.06, 0.09, 0.14, 0.90)
local COL_ROUTE_LINE = Theme.makeColour(0.0, 1.0, 0.95, 0.95)
local COL_ROUTE_EDGE = Theme.makeColour(0.0, 0.0, 0.0, 0.85)
local COL_WHITE      = Theme.makeColour(0.95, 0.97, 1.0, 1.0)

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

function GuidanceRenderer.applyOpacity(self)
    local op = (self.guidanceOpacityPct or 100) / 100.0
    local lineCol = Theme.makeColour(0.0, 1.0, 0.95, 0.95 * op)
    local edgeCol = Theme.makeColour(0.0, 0.0, 0.0, 0.85 * op)
    local bgCol   = Theme.makeColour(0.06, 0.09, 0.14, 0.90 * op)
    local txtCol  = Theme.makeColour(0.38, 0.86, 1.00, op)

    if self.focusLine then
        for _, s in ipairs(self.focusLine.segs or {}) do
            s.edge.colour = edgeCol
            s.core.colour = lineCol
        end
        if self.focusLine.tDark then self.focusLine.tDark.colour = edgeCol end
        if self.focusLine.tOut  then self.focusLine.tOut.colour  = lineCol end
        if self.focusLine.tIn   then self.focusLine.tIn.colour   = bgCol end
    end
    if self.focusArrow then
        for _, p in ipairs(self.focusArrow.pts or {}) do
            if p.edge then p.edge.colour = edgeCol end
            if p.core then p.core.colour = lineCol end
        end
        if self.focusArrow.lblBg then self.focusArrow.lblBg.colour = bgCol end
        if self.focusArrow.lbl   then self.focusArrow.lbl.colour   = txtCol end
    end
end


local function ensureToastWidget(self)
    if self.toastRoot then return self.toastRoot end
    if not self.mounted and not self:tryMount() then return nil end

    local parent = (Theme.resolveParent and Theme.resolveParent()) or self.parent or self.overlayRoot
    local root = ui.Layer.new(parent)
    root.clickthrough = true
    root.hidden = true
    root:SetPos(-150, 56, 0.5, 0)
    root:SetSize(300, 28)

    local bg = ui.Rectangle.new(root)
    bg.colour = Theme.makeColour(0.06, 0.08, 0.11, 0.94)
    bg.fill = true
    bg.clickthrough = true
    bg:SetPos(0, 0)
    bg:SetSize(0, 0, 1.0, 1.0)

    local border = ui.Rectangle.new(root)
    border.colour = COL_GOLD
    border.fill = false
    border.clickthrough = true
    border:SetPos(0, 0)
    border:SetSize(0, 0, 1.0, 1.0)

    local txt = ui.Text.new(root)
    txt.font = self.fontQ or (id and id.Font and id.Font.MUSEO_SANS_15PT_REGULAR)
    txt.colour = Theme.COL_WHITE
    txt.maxLines = 1
    txt.clickthrough = true
    if ui.AlignMode then
        pcall(function()
            txt.alignHorizontal = ui.AlignMode.CENTRE
            txt.alignVertical = ui.AlignMode.CENTRE
        end)
    end
    txt:SetPos(8, 3)
    txt:SetSize(-16, 22, 1.0, 0)

    self.toastRoot = root
    self.toastBg = bg
    self.toastBorder = border
    self.toastTxt = txt
    return root
end

function GuidanceRenderer.showToast(self, text, state)
    local root = ensureToastWidget(self)
    if not root or not self.toastTxt then return end
    local msg = tostring(text or "")
    local col = COL_GOLD
    if state == "on" then
        col = Theme.COL_GREEN or COL_CYAN
    elseif state == "off" then
        col = Theme.COL_AMBER or COL_GOLD
    elseif state == "info" then
        col = COL_CYAN
    end

    local w = math.max(190, math.min(440, measureTextWidth(msg, self.toastTxt.font, 8.2) + 28))
    root:SetPos(-math.floor(w / 2), 56, 0.5, 0)
    root:SetSize(w, 28)
    self.toastBorder.colour = col
    self.toastTxt.colour = col
    self.toastTxt.content = msg
    root.hidden = false
    if root.MoveToFront then pcall(function() root:MoveToFront() end) end
    self._toastTicks = 85
end


local function makeCoordGridUserdata(c)
    if not c or type(c) ~= "table" then return c end
    if CoordGrid and CoordGrid.new and c.x and c.z then
        local ok, cg = pcall(CoordGrid.new, c.level or 0, math.floor(c.x / 64), math.floor(c.z / 64), c.x % 64, c.z % 64)
        if ok and cg then return cg end
    end
    return nil
end

local function projectVerifiedWorldPoint(entity, coordTableOrUd, height)
    local cg = (type(coordTableOrUd) == "table") and makeCoordGridUserdata(coordTableOrUd) or coordTableOrUd
    local pt = projectToScreen(entity, cg, height or 0)
    if not pt or not pt.x or not pt.y then return nil end
    if pt.x ~= pt.x or pt.y ~= pt.y then return nil end
    -- Front-of-camera check: raising world height must move screen Y upward (smaller Y)
    if cg and ScreenConvert and ScreenConvert.CoordGridToScreen then
        local okUp, up = pcall(ScreenConvert.CoordGridToScreen, cg, (height or 0) + 512)
        if okUp and up and up.y and up.y >= pt.y then
            return nil
        end
    end
    return pt
end

local function computeScreenDirection(pCoord, targetCoord)
    local dxW = targetCoord.x - pCoord.x
    local dzW = targetCoord.z - pCoord.z
    local lenW = math.sqrt(dxW * dxW + dzW * dzW)
    if lenW < 0.01 then return nil, nil end
    local ux, uz = dxW / lenW, dzW / lenW

    -- 1. Camera basis vector (smooth, unquantized, immune to terrain height / chasm spikes)
    if Camera and Camera.GetPosition and Camera.GetFocusPosition then
        local okCam, sx, sy = pcall(function()
            local cam = Camera.GetPosition()
            local foc = Camera.GetFocusPosition()
            if not cam or not foc then return nil, nil end
            local fx, fz = foc.x - cam.x, foc.z - cam.z
            local horiz = math.sqrt(fx * fx + fz * fz)
            if horiz < 1e-6 then return nil, nil end
            fx, fz = fx / horiz, fz / horiz
            local rx, rz = fz, -fx
            local right = dxW * rx + dzW * rz
            local fwd   = dxW * fx + dzW * fz
            local drop  = math.abs((cam.y or 0) - (foc.y or 0))
            local sinPitch = math.max(0.25, drop / math.sqrt(drop * drop + horiz * horiz))
            return right, -fwd * sinPitch
        end)
        if okCam and sx and sy then
            local sl = math.sqrt(sx * sx + sy * sy)
            if sl > 1e-4 then return sx / sl, sy / sl end
        end
    end

    -- 2. Fallback: nearby tile tangent if Camera API is unavailable
    local p0 = projectVerifiedWorldPoint(nil, pCoord, 0)
    if p0 then
        local nx = math.floor(pCoord.x + ux * 6 + 0.5)
        local nz = math.floor(pCoord.z + uz * 6 + 0.5)
        if nx ~= pCoord.x or nz ~= pCoord.z then
            local p1 = projectVerifiedWorldPoint(nil, { level = pCoord.level or 0, x = nx, z = nz }, 0)
            if p1 then
                local sx, sy = p1.x - p0.x, p1.y - p0.y
                local sl = math.sqrt(sx * sx + sy * sy)
                if sl > 0.5 then return sx / sl, sy / sl end
            end
        end
    end

    return nil, nil
end

local function ensureFocusLine(self)
    if self.focusLine then return self.focusLine end
    local segs = {}
    for i = 1, LINE_SEGMENTS do
        local edge = ui.Rectangle.new(self.overlayRoot)
        edge.colour = COL_ROUTE_EDGE
        edge.fill = true
        edge.clickthrough = true
        edge:SetSize(7, 7)
        edge.hidden = true

        local core = ui.Rectangle.new(self.overlayRoot)
        core.colour = COL_ROUTE_LINE
        core.fill = true
        core.clickthrough = true
        core:SetSize(5, 5)
        core.hidden = true

        segs[i] = { edge = edge, core = core }
    end

    local tDark = ui.Rectangle.new(self.overlayRoot)
    tDark.colour = COL_ROUTE_EDGE
    tDark.fill = true
    tDark.clickthrough = true
    tDark:SetSize(13, 13)
    tDark.hidden = true

    local tOut = ui.Rectangle.new(self.overlayRoot)
    tOut.colour = COL_ROUTE_LINE
    tOut.fill = true
    tOut.clickthrough = true
    tOut:SetSize(9, 9)
    tOut.hidden = true

    local tIn = ui.Rectangle.new(self.overlayRoot)
    tIn.colour = COL_BG_PILL
    tIn.fill = true
    tIn.clickthrough = true
    tIn:SetSize(5, 5)
    tIn.hidden = true

    self.focusLine = { segs = segs, tDark = tDark, tOut = tOut, tIn = tIn }
    return self.focusLine
end

local function hideFocusLine(self)
    local fl = self.focusLine
    if not fl then return end
    for _, s in ipairs(fl.segs) do
        if not s.edge.hidden then s.edge.hidden = true end
        if not s.core.hidden then s.core.hidden = true end
    end
    if not fl.tDark.hidden then fl.tDark.hidden = true end
    if not fl.tOut.hidden then fl.tOut.hidden = true end
    if not fl.tIn.hidden then fl.tIn.hidden = true end
end

local function ensureFocusArrow(self)
    if self.focusArrow then return self.focusArrow end
    local pts = {}
    for i = 1, ARROW_PIXELS do
        local edge = ui.Rectangle.new(self.overlayRoot)
        edge.colour = COL_ROUTE_EDGE
        edge.fill = true
        edge.clickthrough = true
        edge:SetSize(7, 7)
        edge.hidden = true
        pts[i] = { edge = edge }
    end
    for i = 1, ARROW_PIXELS do
        local core = ui.Rectangle.new(self.overlayRoot)
        core.colour = COL_ROUTE_LINE
        core.fill = true
        core.clickthrough = true
        core:SetSize(5, 5)
        core.hidden = true
        pts[i].core = core
    end

    local lblBg = ui.Rectangle.new(self.overlayRoot)
    lblBg.colour = COL_BG_PILL
    lblBg.fill = true
    lblBg.clickthrough = true
    lblBg:SetSize(74, 20)
    lblBg.hidden = true

    local lbl = ui.Text.new(self.overlayRoot)
    lbl.font = self.fontQ
    lbl.colour = COL_CYAN
    lbl.maxLines = 1
    lbl.clickthrough = true
    lbl:SetSize(84, 18)
    lbl.hidden = true

    self.focusArrow = { pts = pts, lblBg = lblBg, lbl = lbl, lastDistStr = nil }
    return self.focusArrow
end

local function hideFocusArrow(self)
    local fa = self.focusArrow
    if not fa then return end
    for _, p in ipairs(fa.pts) do
        if p.edge and not p.edge.hidden then p.edge.hidden = true end
        if p.core and not p.core.hidden then p.core.hidden = true end
    end
    if fa.lblBg and not fa.lblBg.hidden then fa.lblBg.hidden = true end
    if fa.lbl and not fa.lbl.hidden then fa.lbl.hidden = true end
end

function GuidanceRenderer.ensureBuilt(self)
    if not self.mounted and not self:tryMount() then return false end
    ensureFocusLine(self)
    ensureFocusArrow(self)
    GuidanceRenderer.applyOpacity(self)
    return true
end

function GuidanceRenderer.hideAll(self)
    hideFocusLine(self)
    hideFocusArrow(self)
end

function GuidanceRenderer.getSnapshot(self)
    if not self.focusTarget then
        return nil, nil, CLOSE_OVERHEAD_RADIUS
    end
    local pCoord = SpotScanner.getPlayerCoordGrid()
    local step = self._currentGuidanceStep
    if not step and pCoord and pCoord.x and pCoord.z then
        local learned = NavMemory.getSpotsForKeys(self.focusTarget.focusKeys)
        step = Locations.resolveGuidanceStep(self.focusTarget, pCoord, learned)
        self._currentGuidanceStep = step
    end
    local chebDist = nil
    local tc = step and step.targetCoord
    if pCoord and pCoord.x and pCoord.z and tc and tc.x and tc.z then
        chebDist = math.max(math.abs(tc.x - pCoord.x), math.abs(tc.z - pCoord.z))
    end
    return step, chebDist, CLOSE_OVERHEAD_RADIUS
end

local COS_WING = 0.819152 -- cos(35 deg)
local SIN_WING = 0.573576 -- sin(35 deg)

function GuidanceRenderer.draw(self, parentW, parentH)
    if (not self.guidanceEnabled) or not self.focusTarget or not self.overlayRoot or not self.focusLine or not self.focusArrow then
        GuidanceRenderer.hideAll(self)
        return
    end

    local pCoord = SpotScanner.getPlayerCoordGrid()
    if not pCoord or not pCoord.x or not pCoord.z then
        GuidanceRenderer.hideAll(self)
        return
    end

    local step = self._currentGuidanceStep
    if not step then
        local learned = NavMemory.getSpotsForKeys(self.focusTarget.focusKeys)
        step = Locations.resolveGuidanceStep(self.focusTarget, pCoord, learned)
        self._currentGuidanceStep = step
    end
    if not step then
        GuidanceRenderer.hideAll(self)
        return
    end

    local stage       = step.stage
    local targetCoord = step.targetCoord
    local targetEnt   = step.targetEntity
    local chebDist    = nil
    if targetCoord and targetCoord.x and targetCoord.z then
        chebDist = math.max(math.abs(targetCoord.x - pCoord.x), math.abs(targetCoord.z - pCoord.z))
    end

    -- Tier 1: Right next to the final spot (<= 5 tiles) -> Overheads ONLY (no 3D line/arrow)!
    if stage == "onsite" and chebDist and chebDist <= CLOSE_OVERHEAD_RADIUS then
        GuidanceRenderer.hideAll(self)
        return
    end

    -- Off-site stage: LocateWindow + item/UI highlights only (no cross-world arrow/line)
    if stage == "offsite" or not targetCoord or not chebDist or chebDist <= 1 then
        hideFocusLine(self)
        hideFocusArrow(self)
        return
    end

    local pPos = projectVerifiedWorldPoint(nil, pCoord, 0)
    local px = (pPos and pPos.x) or (parentW * 0.5)
    local py = (pPos and pPos.y) or (parentH * 0.5)

    -- Tier 2: Direct World Line when within loaded range (<= 42 tiles) and target projects cleanly on-screen
    if chebDist <= MAX_LINE_RADIUS and pPos then
        local h = step.targetHeight or 40
        local tPos = projectVerifiedWorldPoint(targetEnt, targetCoord, h)
        if tPos and step.targetSubZ and step.targetSubZ ~= 0 then
            local tPos1 = projectVerifiedWorldPoint(targetEnt, { level = targetCoord.level or 0, x = targetCoord.x, z = targetCoord.z + 1 }, h)
            if tPos1 then
                tPos = {
                    x = tPos.x + (tPos1.x - tPos.x) * step.targetSubZ,
                    y = tPos.y + (tPos1.y - tPos.y) * step.targetSubZ,
                }
            end
        end
        if tPos and tPos.x >= 24 and tPos.x <= (parentW - 24) and tPos.y >= 24 and tPos.y <= (parentH - 24) then
            local dx, dy = tPos.x - px, tPos.y - py
            local sLen = math.sqrt(dx * dx + dy * dy)
            if sLen >= 14 then
                hideFocusArrow(self)
                local fl = ensureFocusLine(self)
                local nSeg = math.max(5, math.min(LINE_SEGMENTS, math.floor(sLen / 11)))
                for i = 1, LINE_SEGMENTS do
                    local seg = fl.segs[i]
                    if i <= nSeg then
                        local t = (i / (nSeg + 1))
                        local sx = math.floor(px + dx * t + 0.5)
                        local sy = math.floor(py + dy * t + 0.5)
                        seg.edge:SetPos(sx - 3, sy - 3)
                        seg.core:SetPos(sx - 2, sy - 2)
                        seg.edge.hidden = false
                        seg.core.hidden = false
                    else
                        if not seg.edge.hidden then seg.edge.hidden = true end
                        if not seg.core.hidden then seg.core.hidden = true end
                    end
                end
                local tx, ty = math.floor(tPos.x + 0.5), math.floor(tPos.y + 0.5)
                fl.tDark:SetPos(tx - 6, ty - 6)
                fl.tOut:SetPos(tx - 4, ty - 4)
                fl.tIn:SetPos(tx - 2, ty - 2)
                fl.tDark.hidden = false
                fl.tOut.hidden  = false
                fl.tIn.hidden   = false
                return
            end
        end
    end

    -- Tier 3: QuestHelper-inspired Directional Arrow when too far (> 42 tiles) or off-screen
    hideFocusLine(self)
    local dirX, dirY = computeScreenDirection(pCoord, targetCoord)
    if not dirX or not dirY then
        hideFocusArrow(self)
        return
    end

    local fa = ensureFocusArrow(self)
    local orbitR = 92
    local ax = math.max(70, math.min(parentW - 70, px + dirX * orbitR))
    local ay = math.max(82, math.min(parentH - 70, py + dirY * orbitR))
    local tipX = ax + dirX * 12
    local tipY = ay + dirY * 12

    local function placeArrowPt(idx, x, y)
        local pt = fa.pts[idx]
        if not pt then return end
        local ix, iy = math.floor(x + 0.5), math.floor(y + 0.5)
        pt.edge:SetPos(ix - 3, iy - 3)
        pt.core:SetPos(ix - 2, iy - 2)
        pt.edge.hidden = false
        pt.core.hidden = false
    end

    -- 1..5: tip + shaft
    for s = 0, 4 do
        placeArrowPt(s + 1, tipX - dirX * (s * 4.5), tipY - dirY * (s * 4.5))
    end
    -- 6..11: left chevron wing; 12..17: right chevron wing
    local lwx = -dirX * COS_WING + dirY * SIN_WING
    local lwy = -dirY * COS_WING - dirX * SIN_WING
    local rwx = -dirX * COS_WING - dirY * SIN_WING
    local rwy = -dirY * COS_WING + dirX * SIN_WING
    for w = 1, 6 do
        local dist = w * 2.7
        placeArrowPt(5 + w, tipX + lwx * dist, tipY + lwy * dist)
        placeArrowPt(11 + w, tipX + rwx * dist, tipY + rwy * dist)
    end

    local distStr = string.format("%d tiles", chebDist)
    if fa.lastDistStr ~= distStr then
        fa.lastDistStr = distStr
        fa.lbl.content = distStr
        local tw = measureTextWidth(distStr, fa.lbl.font, 7.6)
        fa.lblW = math.max(54, tw + 12)
        fa.lblBg:SetSize(fa.lblW, 20)
        fa.lbl:SetSize(fa.lblW, 18)
    end
    local lw = fa.lblW or 68
    local lx = math.floor(ax - lw * 0.5)
    local ly = (dirY > 0.25) and math.floor(tipY + 12) or math.floor(ay + 20)
    lx = math.max(8, math.min(parentW - lw - 8, lx))
    ly = math.max(8, math.min(parentH - 26, ly))
    fa.lblBg:SetPos(lx, ly)
    fa.lbl:SetPos(lx + 6, ly + 2)
    fa.lblBg.hidden = false
    fa.lbl.hidden   = false
end


return GuidanceRenderer
