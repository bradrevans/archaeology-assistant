-- ui/tables.lua
-- Virtualized table builders, row pool managers, inline numeric inputs, and
-- row data population for the Collections, Artefacts, and Materials tabs.

local Utils            = require("core/utils")
local Theme            = require("ui/theme")
local Widgets          = require("ui/widgets")
local LocateController = require("ui/locate_controller")

local Tables = {}

local canLocateArtefact = LocateController.canLocateArtefact

function Tables.buildCollectionsTable(self, container, _bindRowHover, forwardScrollWheel)
    local colLayer = ui.Layer.new(container)
    colLayer.clickthrough = false
    colLayer:SetPos(0, 120)
    colLayer:SetSize(0, 26, 1.0, 0)
    colLayer.hidden = false
    self.collectionsTableLayer = colLayer
    self:bindTableInteractions(colLayer, "collections", function(_, x, y)
        if type(x) ~= "number" or type(y) ~= "number" or y < 24 then return end
        local rowIdx = math.floor((y - 24) / Theme.ROW_HEIGHT) + 1
        if rowIdx < 1 or rowIdx > (self.visibleColRowCount or 0) then return end
        if x >= 8 and x <= 40 then
            self:commitCollectionTargetInput(false)
            self:onToggleCollectionTarget(rowIdx)
        elseif x >= 41 and x <= 59 then
            self:commitCollectionTargetInput(false)
            self:onStepCollectionTarget(rowIdx, -1)
        elseif x >= 60 and x <= 110 then
            self:openCollectionTargetInput(rowIdx)
        elseif x >= 111 and x <= 129 then
            self:commitCollectionTargetInput(false)
            self:onStepCollectionTarget(rowIdx, 1)
        else
            self:commitCollectionTargetInput(true)
        end
    end)

    local colHeaderBg = ui.Rectangle.new(colLayer)
    colHeaderBg.colour = Theme.COL_BG_HEADER
    colHeaderBg.fill = true
    colHeaderBg.clickthrough = false
    colHeaderBg:SetPos(8, 0)
    colHeaderBg:SetSize(-16, 22, 1.0, 0)
    forwardScrollWheel(colHeaderBg)

    self.colHTrack   = Widgets.createText(colLayer, Theme.COL_GOLD, 8,   2, 44,  20, "Track")
    self.colHTarget  = Widgets.createText(colLayer, Theme.COL_GOLD, 42,  2, 86,  20, "Target")
    if ui.AlignMode then
        pcall(function()
            self.colHTarget.alignHorizontal = ui.AlignMode.CENTRE
        end)
    end
    self.colHLvl     = Widgets.createText(colLayer, Theme.COL_GOLD, 132, 2, 26,  20, "Lvl")
    if ui.AlignMode then
        pcall(function()
            self.colHLvl.alignHorizontal = ui.AlignMode.CENTRE
        end)
    end
    self.colHColName = Widgets.createText(colLayer, Theme.COL_GOLD, 162, 2, 60,  20, "Collection", 0, 0, 0, 0)
    self.colHReward  = Widgets.createText(colLayer, Theme.COL_GOLD, -156, 2, 88,   20, "Reward",     1.0, 0, 0, 0)
    self.colHReady   = Widgets.createText(colLayer, Theme.COL_GOLD, -62,  2, 54,   20, "Ready",      1.0, 0, 0, 0)

    self._prevColSlotCount = 0
end

function Tables.ensureCollectionRow(self, i)
    if self.collectionRows[i] then
        return self.collectionRows[i]
    end
    if not self.collectionsTableLayer then
        return nil
    end
    local startY = 24
    local rowY = startY + (i - 1) * Theme.ROW_HEIGHT
    local row = Widgets.buildCollectionRow(self.collectionsTableLayer, i, rowY)
    self.collectionRows[i] = row
    self._lastColAvailW = nil
    return row
end

function Tables.buildArtefactsTable(self, container, _bindRowHover, forwardScrollWheel)
    local artLayer = ui.Layer.new(container)
    artLayer.clickthrough = false
    artLayer:SetPos(0, 120)
    artLayer:SetSize(0, 26, 1.0, 0)
    self.artefactTableLayer = artLayer
    self:bindTableInteractions(artLayer, "artefacts", function(comp, x, y)
        if type(x) ~= "number" or type(y) ~= "number" or y < 24 then return end
        local rowIdx = math.floor((y - 24) / Theme.ROW_HEIGHT) + 1
        if rowIdx < 1 or rowIdx > (self.visibleArtRowCount or 0) then return end
        local w = (comp and comp.width and comp.width > 0) and comp.width or ((self:getAvailableContentWidth() or 480) + 16)
        local locX = self._artLocX or 202
        if self._artLocVisible ~= false and x >= (locX - 1) and x <= (locX + 23) then
            self:commitArtefactQtyInput(true)
            local item = self.currentArtefacts and self.currentArtefacts[rowIdx]
            if item then self:toggleLocateTarget("artefact", item) end
            return
        end
        local qtyOffset = self._artQtyOffset or 264
        local delta = nil
        if x >= (w - qtyOffset - 2) and x <= (w - qtyOffset + 18) then
            self:commitArtefactQtyInput(false)
            delta = -1
        elseif x >= (w - qtyOffset + 19) and x <= (w - qtyOffset + 69) then
            self:openArtefactQtyInput(rowIdx)
            return
        elseif x >= (w - qtyOffset + 70) and x <= (w - qtyOffset + 88) then
            self:commitArtefactQtyInput(false)
            delta = 1
        else
            self:commitArtefactQtyInput(true)
        end
        if delta then
            local item = self.currentArtefacts and self.currentArtefacts[rowIdx]
            if item and item.artefact and self.tracker then
                self.tracker:adjustArtefactCount(item.artefact.damagedName, delta, item.rawCount)
                self:refresh()
                self:onHoverArtefactRow(rowIdx)
            end
        end
    end)

    local artHeaderBg = ui.Rectangle.new(artLayer)
    artHeaderBg.colour = Theme.COL_BG_HEADER
    artHeaderBg.fill = true
    artHeaderBg.clickthrough = false
    artHeaderBg:SetPos(8, 0)
    artHeaderBg:SetSize(-16, 22, 1.0, 0)
    forwardScrollWheel(artHeaderBg)

    self.colArtName   = Widgets.createText(artLayer, Theme.COL_GOLD, 36,  2, 132, 20, "Artefact")
    self.colArtLvl    = Widgets.createText(artLayer, Theme.COL_GOLD, 170, 2, 30,  20, "Lvl")
    self.colArtLoc    = Widgets.createText(artLayer, Theme.COL_GOLD, 202, 2, 100, 20, "Location", 0, 0, 0, 0)
    self.colArtOwned  = Widgets.createText(artLayer, Theme.COL_GOLD, -330, 2, 82,   20, "Dmg / Rst", 1.0, 0, 0, 0)
    self.colArtQty    = Widgets.createText(artLayer, Theme.COL_GOLD, -242, 2, 64,   20, "Include",  1.0, 0, 0, 0)
    if ui.AlignMode then
        pcall(function()
            self.colArtQty.alignHorizontal = ui.AlignMode.CENTRE
        end)
    end
    self.colArtStatus = Widgets.createText(artLayer, Theme.COL_GOLD, -143, 2, 135,  20, "Status",   1.0, 0, 0, 0)

    self._prevArtSlotCount = 0
end

function Tables.ensureArtefactRow(self, i)
    if self.artefactRows[i] then
        return self.artefactRows[i]
    end
    if not self.artefactTableLayer then
        return nil
    end
    local startY = 24
    local rowY = startY + (i - 1) * Theme.ROW_HEIGHT
    local row = Widgets.buildArtefactRow(self.artefactTableLayer, i, rowY)
    self.artefactRows[i] = row
    self._lastArtAvailW = nil
    return row
end

function Tables.buildMaterialsTable(self, container, _bindRowHover, forwardScrollWheel)
    local tableLayer = ui.Layer.new(container)
    tableLayer.clickthrough = false
    tableLayer:SetPos(0, 172)
    tableLayer:SetSize(0, 26, 1.0, 0)
    tableLayer.hidden = true
    self.tableLayer = tableLayer
    self:bindTableInteractions(tableLayer, "materials", function(_comp, x, y)
        if type(x) ~= "number" or type(y) ~= "number" or y < 24 then return end
        local rowIdx = math.floor((y - 24) / Theme.ROW_HEIGHT) + 1
        if rowIdx < 1 or rowIdx > (self.visibleRowCount or 0) then return end
        if x >= 208 and x <= 232 then
            local item = self.currentMaterials and self.currentMaterials[rowIdx]
            if item then self:toggleLocateTarget("material", item) end
        end
    end)

    local tableHeaderBg = ui.Rectangle.new(tableLayer)
    tableHeaderBg.colour = Theme.COL_BG_HEADER
    tableHeaderBg.fill = true
    tableHeaderBg.clickthrough = false
    tableHeaderBg:SetPos(8, 0)
    tableHeaderBg:SetSize(-16, 22, 1.0, 0)
    self.tableHeaderBg = tableHeaderBg
    forwardScrollWheel(tableHeaderBg)

    self.colHeaderMat   = Widgets.createText(tableLayer, Theme.COL_GOLD, 38,   2, 131,  20, "Material")
    self.colHeaderLvl   = Widgets.createText(tableLayer, Theme.COL_GOLD, 173,  2, 32,   20, "Lvl")
    self.colHeaderLoc   = Widgets.createText(tableLayer, Theme.COL_GOLD, 209,  2, -390, 20, "Location",    0, 0, 1.0, 0)
    self.colHeaderProg  = Widgets.createText(tableLayer, Theme.COL_GOLD, -175, 2, 100,  20, "Owned / Req", 1.0, 0, 0, 0)
    self.colHeaderShort = Widgets.createText(tableLayer, Theme.COL_GOLD, -71,  2, 63,   20, "Short",       1.0, 0, 0, 0)

    self._prevMatSlotCount = 0
end

function Tables.ensureMaterialRow(self, i)
    if self.materialRows[i] then
        return self.materialRows[i]
    end
    if not self.tableLayer then
        return nil
    end
    local startY = 24
    local rowY = startY + (i - 1) * Theme.ROW_HEIGHT
    local row = Widgets.buildMaterialRow(self.tableLayer, i, rowY)
    self.materialRows[i] = row
    return row
end

function Tables.commitCollectionTargetInput(self, applyValue)
    local colName = self._editingColName
    local field = self.colTargetInput
    self._editingColName = nil
    if field and field.root then
        field.root.hidden = true
    end
    if applyValue and colName and field and field.GetText and self.tracker then
        local val = tonumber(Utils.trim(field:GetText() or ""))
        if val and val >= 1 then
            self.tracker:setCollectionTargetCount(colName, math.floor(val))
            self:refresh()
        end
    end
end

function Tables.openCollectionTargetInput(self, rowIdx)
    local item = self.currentCollections and self.currentCollections[rowIdx]
    if not item or not item.data or not item.data.name or not self.collectionsTableLayer then return end
    if not prettyui or not prettyui.TextField then return end

    local colName = item.data.name
    local current = self.tracker and (self.tracker:isCollectionTargeted(colName)
        and self.tracker:getCollectionTargetCount(colName)
        or self.tracker:getCollectionRememberedCount(colName)) or 1
    local rowY = 24 + (rowIdx - 1) * Theme.ROW_HEIGHT

    if not self.colTargetInput then
        local ok, field = pcall(function()
            return prettyui.TextField.new(self.collectionsTableLayer, {
                categoryID = "auto",
                x = 63,
                y = rowY - 1,
                width = 48,
                height = Theme.ROW_HEIGHT,
                text = tostring(current),
                filterMode = ui and ui.InputFieldFilterMode and ui.InputFieldFilterMode.NUMBERS or nil,
                onSubmit = function()
                    self:commitCollectionTargetInput(true)
                end,
            })
        end)
        if not ok or not field then return end
        self.colTargetInput = field
        if field.root and ui and ui.AlignMode then
            pcall(function()
                field.root.alignHorizontal = ui.AlignMode.CENTRE
                field.root.alignVertical = ui.AlignMode.CENTRE
            end)
        end
    end

    self._editingColName = colName
    local f = self.colTargetInput
    if f.SetText then f:SetText(tostring(current), false) end
    if f.root then
        f.root:SetPos(63, rowY - 1, 0, 0)
        f.root:SetSize(48, Theme.ROW_HEIGHT, 0, 0)
        f.root.hidden = false
        f.root:MoveToFront()
        if f.root.SetFocus then
            pcall(function() f.root:SetFocus() end)
        elseif f.root.Focus then
            pcall(function() f.root:Focus() end)
        end
    end
end

function Tables.onStepCollectionTarget(self, rowIdx, delta)
    local item = self.currentCollections and self.currentCollections[rowIdx]
    if item and item.data and item.data.name and self.tracker then
        self.tracker:adjustCollectionTargetCount(item.data.name, delta)
        self:refresh()
        self:onHoverCollectionRow(rowIdx)
    end
end

function Tables.onSetCollectionTargetMax(self, rowIdx)
    local item = self.currentCollections and self.currentCollections[rowIdx]
    if item and item.data and item.data.name and self.tracker then
        self.tracker:setCollectionTargetToMax(item.data.name)
        self:refresh()
        self:onHoverCollectionRow(rowIdx)
    end
end

function Tables.onResetCollectionTarget(self, rowIdx)
    local item = self.currentCollections and self.currentCollections[rowIdx]
    if item and item.data and item.data.name and self.tracker then
        self.tracker:resetCollectionTarget(item.data.name)
        self:refresh()
        self:onHoverCollectionRow(rowIdx)
    end
end

function Tables.commitArtefactQtyInput(self, applyValue)
    local damagedName = self._editingArtName
    local rawCount = self._editingArtRawCount
    local field = self.artQtyInput
    self._editingArtName = nil
    self._editingArtRawCount = nil
    if field and field.root then
        field.root.hidden = true
    end
    if applyValue and damagedName and field and field.GetText and self.tracker then
        local val = tonumber(Utils.trim(field:GetText() or ""))
        if val and val >= 0 then
            self.tracker:setArtefactCount(damagedName, math.floor(val), rawCount)
            self:refresh()
        end
    end
end

function Tables.openArtefactQtyInput(self, rowIdx)
    local item = self.currentArtefacts and self.currentArtefacts[rowIdx]
    if not item or not item.artefact or not item.artefact.damagedName or not self.artefactTableLayer then return end
    if not prettyui or not prettyui.TextField then return end

    local damagedName = item.artefact.damagedName
    local current = item.effectiveCount or 0
    local rowY = 24 + (rowIdx - 1) * Theme.ROW_HEIGHT
    local qtyOffset = self._artQtyOffset or 264
    local xPos = -qtyOffset + 21

    if not self.artQtyInput then
        local ok, field = pcall(function()
            return prettyui.TextField.new(self.artefactTableLayer, {
                categoryID = "auto",
                x = xPos,
                y = rowY - 1,
                xAnchor = 1.0,
                width = 48,
                height = Theme.ROW_HEIGHT,
                text = tostring(current),
                filterMode = ui and ui.InputFieldFilterMode and ui.InputFieldFilterMode.NUMBERS or nil,
                onSubmit = function()
                    self:commitArtefactQtyInput(true)
                end,
            })
        end)
        if not ok or not field then return end
        self.artQtyInput = field
        if field.root and ui and ui.AlignMode then
            pcall(function()
                field.root.alignHorizontal = ui.AlignMode.CENTRE
                field.root.alignVertical = ui.AlignMode.CENTRE
            end)
        end
    end

    self._editingArtName = damagedName
    self._editingArtRawCount = item.rawCount
    local f = self.artQtyInput
    if f.SetText then f:SetText(tostring(current), false) end
    if f.root then
        f.root:SetPos(xPos, rowY - 1, 1.0, 0)
        f.root:SetSize(48, Theme.ROW_HEIGHT, 0, 0)
        f.root.hidden = false
        f.root:MoveToFront()
        if f.root.SetFocus then
            pcall(function() f.root:SetFocus() end)
        elseif f.root.Focus then
            pcall(function() f.root:Focus() end)
        end
    end
end

function Tables.populateCollectionRows(self, colList)
    local totalCount = #colList
    self.visibleColRowCount = totalCount
    if not self.collectionsTableLayer then return end

    if self._lastColLayerCount ~= totalCount then
        self._lastColLayerCount = totalCount
        self.collectionsTableLayer:SetSize(0, 26 + (totalCount * Theme.ROW_HEIGHT), 1.0, 0)
    end

    local firstIdx, slotCount = self:computeViewportWindow(totalCount)
    self._lastColFirstIdx = firstIdx
    local maxTouchSlot = math.max(slotCount, self._prevColSlotCount or 0)
    self._prevColSlotCount = slotCount

    self._inVirtualPopulate = true
    for slotIdx = 1, maxTouchSlot do
        local dataIdx = firstIdx + slotIdx - 1
        local rowUI = self.collectionRows[slotIdx] or (slotIdx <= slotCount and self:ensureCollectionRow(slotIdx))
        if rowUI then
            if slotIdx <= slotCount and dataIdx <= totalCount then
                local item = colList[dataIdx]
                local col = item.data
                local prog = item.progress

                rowUI._hasItem = true
                rowUI.setRowY(24 + (dataIdx - 1) * Theme.ROW_HEIGHT)
                rowUI.setRowHidden(false)
                rowUI.setTargetState(prog.isTargeted)

                local playerLvl = self.tracker and self.tracker:getPlayerArchLevel() or 120
                local canCompleteByLvl = ((col.level or 1) <= playerLvl)

                if prog.isTargeted then
                    rowUI.bg.colour = Theme.COL_BG_TRACKED
                    rowUI.accentBar.colour = Theme.COL_GOLD
                    rowUI.accentBar.hidden = false
                    rowUI.nameTxt.colour = Theme.COL_GOLD
                    rowUI.lvlTxt.colour = canCompleteByLvl and Theme.COL_GOLD or Theme.COL_RED
                elseif prog.isCompleted then
                    rowUI.bg.colour = Theme.COL_BG_DONE
                    rowUI.accentBar.colour = Theme.COL_GREEN
                    rowUI.accentBar.hidden = false
                    rowUI.nameTxt.colour = Theme.COL_GREEN
                    rowUI.lvlTxt.colour = Theme.COL_CREAM
                else
                    rowUI.bg.colour = (dataIdx % 2 == 1) and Theme.COL_BG_ROW or Theme.COL_BG_ALT
                    rowUI.accentBar.hidden = true
                    rowUI.nameTxt.colour = canCompleteByLvl and Theme.COL_WHITE or Theme.COL_CREAM
                    rowUI.lvlTxt.colour = canCompleteByLvl and Theme.COL_MUTED or Theme.COL_RED
                end

                rowUI.lvlTxt.content = tostring(col.level)
                rowUI.nameTxt.content = col.name

                local isTetra = string.find(string.lower(col.recurringReward or ""), "tetra", 1, true)
                    or string.find(string.lower(col.specialBenefit or ""), "tetra", 1, true)
                if col.benefitType == "relic" then
                    rowUI.rewardTxt.colour = Theme.COL_CYAN
                    local raw = (col.specialBenefit ~= "" and col.specialBenefit or col.oneTimeReward)
                    rowUI.rewardTxt.content = Utils.getShortReward(raw)
                elseif col.benefitType == "weapon" then
                    rowUI.rewardTxt.colour = Theme.COL_GOLD
                    local raw = (col.specialBenefit ~= "" and col.specialBenefit or col.oneTimeReward)
                    rowUI.rewardTxt.content = Utils.getShortReward(raw)
                elseif col.benefitType == "mystery" then
                    rowUI.rewardTxt.colour = Theme.COL_AMBER
                    local raw = (col.specialBenefit ~= "" and col.specialBenefit or col.oneTimeReward)
                    rowUI.rewardTxt.content = Utils.getShortReward(raw)
                elseif isTetra or col.benefitType == "tetra" then
                    rowUI.rewardTxt.colour = Theme.COL_CREAM
                    rowUI.rewardTxt.content = "Tetracompass piece"
                else
                    rowUI.rewardTxt.colour = Theme.COL_MUTED
                    local raw = (col.specialBenefit ~= "" and col.specialBenefit)
                        or (col.chronotes ~= "" and col.chronotes)
                        or (col.oneTimeReward ~= "" and col.oneTimeReward)
                        or col.recurringReward
                    rowUI.rewardTxt.content = Utils.getShortReward(raw)
                end

                local isTargeted = prog.isTargeted
                local targetCount = (prog.targetCount and prog.targetCount > 0) and prog.targetCount or (prog.effectiveTarget or 1)
                if rowUI.targetTxt then
                    rowUI.targetTxt.content = tostring(targetCount)
                    rowUI.targetTxt.colour = isTargeted and Theme.COL_GOLD or Theme.COL_MUTED
                end


                if prog.targetCount and prog.targetCount > 1 then
                    local sets = prog.setsReady or 0
                    local target = prog.targetCount
                    if prog.isReady or sets >= target then
                        rowUI.readyTxt.colour = Theme.COL_GREEN
                        rowUI.readyTxt.content = string.format("%d / %d", sets, target)
                    elseif sets > 0 then
                        rowUI.readyTxt.colour = Theme.COL_GOLD
                        rowUI.readyTxt.content = string.format("%d / %d", sets, target)
                    else
                        rowUI.readyTxt.colour = Theme.COL_MUTED
                        rowUI.readyTxt.content = string.format("0 / %d", target)
                    end
                else
                    local have = prog.haveCount or (prog.readyCount + (prog.damagedCount or 0))
                    local total = prog.totalCount or 0
                    if prog.isReady then
                        rowUI.readyTxt.colour = Theme.COL_GREEN
                        rowUI.readyTxt.content = string.format("%d / %d", total, total)
                    elseif have == total and total > 0 then
                        rowUI.readyTxt.colour = Theme.COL_GOLD
                        rowUI.readyTxt.content = string.format("%d / %d", have, total)
                    elseif have > 0 then
                        rowUI.readyTxt.colour = (prog.readyCount > 0) and Theme.COL_CREAM or Theme.COL_AMBER
                        rowUI.readyTxt.content = string.format("%d / %d", have, total)
                    else
                        rowUI.readyTxt.colour = Theme.COL_MUTED
                        rowUI.readyTxt.content = string.format("0 / %d", total)
                    end
                end
            else
                rowUI._hasItem = false
                rowUI.setRowHidden(true)
            end
        end
    end
    self._inVirtualPopulate = false
end

function Tables.populateArtefactRows(self, artList)
    local totalCount = #artList
    self.visibleArtRowCount = totalCount
    if not self.artefactTableLayer then return end

    if self._lastArtLayerCount ~= totalCount then
        self._lastArtLayerCount = totalCount
        self.artefactTableLayer:SetSize(0, 26 + (totalCount * Theme.ROW_HEIGHT), 1.0, 0)
    end

    local firstIdx, slotCount = self:computeViewportWindow(totalCount)
    self._lastArtFirstIdx = firstIdx
    local maxTouchSlot = math.max(slotCount, self._prevArtSlotCount or 0)
    self._prevArtSlotCount = slotCount

    self._inVirtualPopulate = true
    for slotIdx = 1, maxTouchSlot do
        local dataIdx = firstIdx + slotIdx - 1
        local item = (slotIdx <= slotCount) and artList[dataIdx] or nil
        local rowUI = self.artefactRows[slotIdx] or (item and self:ensureArtefactRow(slotIdx))

        if item and rowUI then
            rowUI._hasItem = true
            rowUI.setRowY(24 + (dataIdx - 1) * Theme.ROW_HEIGHT)
            rowUI.bg.colour = (dataIdx % 2 == 1) and Theme.COL_BG_ROW or Theme.COL_BG_ALT
            Theme.bindItemSprite(rowUI.icon, item.artefact and (item.artefact.restoredId or item.artefact.id), 1)

            rowUI.bg.hidden = false
            rowUI.nameTxt.hidden = false
            rowUI.lvlTxt.hidden = false
            rowUI.locTxt.hidden = (self._artLocVisible == false)
            local canLoc = canLocateArtefact(item.artefact)
            rowUI._canLocate = canLoc
            if rowUI.locateIcon then
                rowUI.locateIcon.setHidden((self._artLocVisible == false) or (not canLoc))
                rowUI.locateIcon.setActive(canLoc and self._activeLocateKey ~= nil and self._activeLocateKey == (item.artefact and item.artefact.name))
                rowUI.locateIcon.setHovered(canLoc and self._hoveredOnLocateBtn == true and self._hoveredTableTab == "artefacts" and self._hoveredTableRow == dataIdx)
            end
            rowUI.ownedTxt.hidden = false
            rowUI.minusBg.hidden = false
            if rowUI.minusTxt then rowUI.minusTxt.hidden = false end
            rowUI.qtyTxt.hidden = false
            rowUI.plusBg.hidden = false
            if rowUI.plusTxt then rowUI.plusTxt.hidden = false end
            rowUI.statusTxt.hidden = false

            rowUI.nameTxt.content = item.artefact.name
            rowUI.lvlTxt.content = tostring(item.artefact.level or 1)
            rowUI.locTxt.content = item.artefact.location or "Archaeology"
            rowUI.locTxt.colour = Theme.COL_MUTED

            local inBag = item.inBag or 0
            local inBank = item.inBank or 0
            local inBench = item.inBench or 0
            local inBob = item.inBob or 0
            local ownedDamaged = item.ownedDamaged or (inBag + inBank + inBench + inBob)
            local bagRestored = item.bagRestored or 0
            local bankRestored = item.bankRestored or 0
            local totalRestored = bagRestored + bankRestored
            local locTag = ""
            if totalRestored > 0 then
                if bagRestored > 0 then
                    locTag = " (Bag)"
                elseif bankRestored > 0 then
                    locTag = " (Bank)"
                end
            elseif ownedDamaged > 0 then
                local locs = (inBag > 0 and 1 or 0) + (inBob > 0 and 1 or 0) + (inBench > 0 and 1 or 0) + (inBank > 0 and 1 or 0)
                if locs > 1 then
                    locTag = " (Multi)"
                elseif inBag > 0 then
                    locTag = " (Bag)"
                elseif inBob > 0 then
                    locTag = " (BoB)"
                elseif inBench > 0 then
                    locTag = " (Bench)"
                elseif inBank > 0 then
                    locTag = " (Bank)"
                end
            end
            rowUI.ownedTxt.content = string.format("%d / %d%s", ownedDamaged, totalRestored, locTag)
            if totalRestored > 0 then
                rowUI.ownedTxt.colour = Theme.COL_GREEN
            elseif ownedDamaged > 0 then
                rowUI.ownedTxt.colour = Theme.COL_WHITE
            else
                rowUI.ownedTxt.colour = Theme.COL_MUTED
            end
            rowUI.qtyTxt.content = tostring(item.effectiveCount)

            local playerLvl = (self.tracker and self.tracker.getPlayerArchLevel and self.tracker:getPlayerArchLevel()) or 120
            local artLvl = (item.artefact and item.artefact.level) or 1
            local artLocked = (artLvl > playerLvl)

            if item.excluded or item.effectiveCount == 0 then
                rowUI.qtyTxt.colour = Theme.COL_MUTED
                if item.isSubmitted then
                    rowUI.statusTxt.content = "Submitted"
                    rowUI.statusTxt.colour = Theme.COL_GREEN
                    rowUI.nameTxt.colour = Theme.COL_GREEN
                    rowUI.lvlTxt.colour = Theme.COL_GREEN
                elseif (item.ownedRestored or 0) > 0 then
                    rowUI.statusTxt.content = "Ready (Restored)"
                    rowUI.statusTxt.colour = Theme.COL_GREEN
                    rowUI.nameTxt.colour = Theme.COL_GREEN
                    rowUI.lvlTxt.colour = Theme.COL_GREEN
                elseif item.maxPossibleNow >= 1 then
                    rowUI.statusTxt.content = "0 (Can Repair)"
                    rowUI.statusTxt.colour = Theme.COL_MUTED
                    rowUI.nameTxt.colour = Theme.COL_MUTED
                    rowUI.lvlTxt.colour = Theme.COL_MUTED
                else
                    rowUI.statusTxt.content = "Excluded"
                    rowUI.statusTxt.colour = Theme.COL_MUTED
                    rowUI.nameTxt.colour = Theme.COL_MUTED
                    rowUI.lvlTxt.colour = Theme.COL_MUTED
                end
            else
                rowUI.qtyTxt.colour = Theme.COL_WHITE
                local toRestore = (item.toRestoreCount ~= nil) and item.toRestoreCount or item.effectiveCount
                local restoredUsed = math.max(0, item.effectiveCount - toRestore)
                local readyNow = math.min(item.effectiveCount, restoredUsed + math.min(item.maxPossibleNow or 0, toRestore))
                if toRestore == 0 then
                    rowUI.statusTxt.content = "Ready (Restored)"
                    rowUI.nameTxt.colour = Theme.COL_GREEN
                    rowUI.lvlTxt.colour = Theme.COL_GREEN
                    rowUI.statusTxt.colour = Theme.COL_GREEN
                else
                    if readyNow >= item.effectiveCount then
                        rowUI.statusTxt.content = string.format("%d/%d Ready", readyNow, item.effectiveCount)
                        rowUI.nameTxt.colour = Theme.COL_GREEN
                        rowUI.lvlTxt.colour = Theme.COL_GREEN
                        rowUI.statusTxt.colour = Theme.COL_GREEN
                    elseif (restoredUsed + ownedDamaged) < item.effectiveCount then
                        rowUI.nameTxt.colour = Theme.COL_WHITE
                        if artLocked then
                            rowUI.lvlTxt.colour = Theme.COL_RED
                            rowUI.statusTxt.content = (readyNow > 0)
                                and string.format("%d/%d (Need Lv %d)", readyNow, item.effectiveCount, artLvl)
                                or string.format("Need Lv %d", artLvl)
                        else
                            rowUI.lvlTxt.colour = Theme.COL_CREAM
                            rowUI.statusTxt.content = string.format("%d/%d Ready", readyNow, item.effectiveCount)
                        end
                        rowUI.statusTxt.colour = Theme.COL_RED
                    else
                        rowUI.statusTxt.content = string.format("%d/%d Ready", readyNow, item.effectiveCount)
                        rowUI.nameTxt.colour = Theme.COL_WHITE
                        rowUI.lvlTxt.colour = Theme.COL_CREAM
                        rowUI.statusTxt.colour = Theme.COL_AMBER
                    end
                end
            end
            item.statusText = rowUI.statusTxt.content
        elseif rowUI then
            rowUI._hasItem = false
            if rowUI.icon then rowUI.icon.hidden = true end
            rowUI.bg.hidden = true
            rowUI.nameTxt.hidden = true
            rowUI.lvlTxt.hidden = true
            rowUI.locTxt.hidden = true
            if rowUI.locateIcon then rowUI.locateIcon.setHidden(true) end
            rowUI.ownedTxt.hidden = true
            rowUI.minusBg.hidden = true
            if rowUI.minusTxt then rowUI.minusTxt.hidden = true end
            rowUI.qtyTxt.hidden = true
            rowUI.plusBg.hidden = true
            if rowUI.plusTxt then rowUI.plusTxt.hidden = true end
            rowUI.statusTxt.hidden = true
        end
    end
    self._inVirtualPopulate = false
end

function Tables.populateMaterialRows(self, matList)
    local totalCount = #matList
    self.visibleRowCount = totalCount
    if not self.tableLayer then return end

    if self._lastMatLayerCount ~= totalCount then
        self._lastMatLayerCount = totalCount
        self.tableLayer:SetSize(0, 26 + (totalCount * Theme.ROW_HEIGHT), 1.0, 0)
    end

    local firstIdx, slotCount = self:computeViewportWindow(totalCount)
    self._lastMatFirstIdx = firstIdx
    local maxTouchSlot = math.max(slotCount, self._prevMatSlotCount or 0)
    self._prevMatSlotCount = slotCount

    self._inVirtualPopulate = true
    for slotIdx = 1, maxTouchSlot do
        local dataIdx = firstIdx + slotIdx - 1
        local item = (slotIdx <= slotCount) and matList[dataIdx] or nil
        local rowUI = self.materialRows[slotIdx] or (item and self:ensureMaterialRow(slotIdx))

        if item and rowUI then
            rowUI._hasItem = true
            rowUI.setRowY(24 + (dataIdx - 1) * Theme.ROW_HEIGHT)
            rowUI.bg.colour = (dataIdx % 2 == 1) and Theme.COL_BG_ROW or Theme.COL_BG_ALT
            local mat = item.material
            Theme.bindItemSprite(rowUI.icon, mat and mat.id, 1)

            if mat and not mat._cachedLoc then
                mat._cachedLoc = (mat.caches and #mat.caches > 0) and table.concat(mat.caches, ", ") or "-"
            end

            rowUI.bg.hidden = false
            rowUI.nameTxt.hidden = false
            rowUI.lvlTxt.hidden = false
            rowUI.locTxt.hidden = false
            local canLoc = not (mat and mat.isArchMaterial == false)
            if rowUI.locateIcon then
                rowUI.locateIcon.setHidden(not canLoc)
                rowUI.locateIcon.setActive(canLoc and self._activeLocateKey ~= nil and self._activeLocateKey == item.name)
                rowUI.locateIcon.setHovered(canLoc and self._hoveredOnLocateBtn == true and self._hoveredTableTab == "materials" and self._hoveredTableRow == dataIdx)
            end
            local locX = canLoc and 235 or 209
            if rowUI.locX ~= locX then
                rowUI.locX = locX
                rowUI.locTxt:SetPos(locX, rowUI.rowY + 2, 0, 0)
            end
            rowUI.progTxt.hidden = false
            rowUI.statusTxt.hidden = false

            rowUI.nameTxt.content = item.name
            rowUI.lvlTxt.content = canLoc and tostring((mat and mat.level) or 1) or "-"
            rowUI.locTxt.content = canLoc and ((mat and mat._cachedLoc) or "-") or "Secondary"
            rowUI.progTxt.content = string.format("%s / %s", Utils.formatInt(item.owned), Utils.formatInt(item.required))

            if item.short > 0 then
                rowUI.statusTxt.content = Utils.formatInt(item.short)
                rowUI.nameTxt.colour = Theme.COL_WHITE
                rowUI.lvlTxt.colour = Theme.COL_CREAM
                rowUI.locTxt.colour = Theme.COL_MUTED
                rowUI.progTxt.colour = (item.owned > 0) and Theme.COL_AMBER or Theme.COL_RED
                rowUI.statusTxt.colour = (item.owned > 0) and Theme.COL_AMBER or Theme.COL_RED
            elseif item.needsWithdraw then
                local hasBank = (item.ownedBank or 0) > 0
                local hasBob  = (item.ownedBob or 0) > 0
                local srcLabel = (hasBank and hasBob and "Bank/BoB") or (hasBob and "In BoB") or "In Bank"
                rowUI.statusTxt.content = srcLabel
                rowUI.nameTxt.colour = Theme.COL_WHITE
                rowUI.lvlTxt.colour = Theme.COL_CREAM
                rowUI.locTxt.colour = Theme.COL_MUTED
                rowUI.progTxt.colour = Theme.COL_CYAN
                rowUI.statusTxt.colour = Theme.COL_CYAN
            else
                rowUI.statusTxt.content = "Ready"
                rowUI.nameTxt.colour = Theme.COL_GREEN
                rowUI.lvlTxt.colour = Theme.COL_GREEN
                rowUI.locTxt.colour = Theme.COL_MUTED
                rowUI.progTxt.colour = Theme.COL_GREEN
                rowUI.statusTxt.colour = Theme.COL_GREEN
            end
        elseif rowUI then
            rowUI._hasItem = false
            if rowUI.icon then rowUI.icon.hidden = true end
            rowUI.bg.hidden = true
            rowUI.nameTxt.hidden = true
            rowUI.lvlTxt.hidden = true
            rowUI.locTxt.hidden = true
            if rowUI.locateIcon then rowUI.locateIcon.setHidden(true) end
            rowUI.progTxt.hidden = true
            rowUI.statusTxt.hidden = true
        end
    end
    self._inVirtualPopulate = false
end

return Tables
