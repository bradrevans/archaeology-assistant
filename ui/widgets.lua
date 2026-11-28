-- ui/widgets.lua
-- Reusable UI component factories (PrettyUI 9-slice content frames, RS3 tab buttons,
-- toolbar buttons, sync badges, and table row builders) extracted from ui/window.lua
-- to keep UI modules modular, DRY, and strictly powered by PrettyUI's component/sprite system.

local Utils = require("core/utils")
local Theme = require("ui/theme")

local Widgets = {}

local function getPrettyUI()
    return prettyui or Theme.prettyui
end

local function getSprites()
    local p = getPrettyUI()
    return (p and p.Sprites) or Theme.Sprites
end

--- Creates a single-line or multi-line UI text component with standard Museo Sans 15pt styling.
function Widgets.createText(parent, colour, x, y, w, h, content, relX, relY, relW, relH)
    local txt = ui.Text.new(parent)
    txt.font = id.Font.MUSEO_SANS_15PT_REGULAR
    txt.colour = colour or Theme.COL_WHITE
    txt.maxLines = 1
    txt.clickthrough = true
    if content then
        txt.content = content
    end
    txt:SetPos(x or 0, y or 0, relX or 0, relY or 0)
    txt:SetSize(w or 50, h or 20, relW or 0, relH or 0)
    return txt
end

--- Creates a wrapping multi-line text component for summary banners.
function Widgets.createWrappingText(parent, colour, x, y)
    local txt = ui.Text.new(parent)
    txt.font = id.Font.MUSEO_SANS_15PT_REGULAR
    txt.colour = colour
    txt.maxLines = 0
    if ui.AlignMode then
        pcall(function()
            txt.alignHorizontal = ui.AlignMode.TOPLEFT
            txt.alignVertical = ui.AlignMode.CENTRE
        end)
    end
    txt:SetPos(x, y)
    txt:SetSize(-28, 20, 1.0, 0)
    return txt
end

--- Creates a PrettyUI 9-slice RS3 content frame (`Sprites.CONTENT_FRAME` = `RS3_CONTENT_FRAME_0..8`)
--- with relative sizing so calling `frame:SetPos` / `frame:SetSize` automatically scales all 9 slices.
function Widgets.createContentFrame(parent, x, y, w, h, relW, relH, clickthrough)
    local root = ui.Layer.new(parent)
    root.clickthrough = (clickthrough == true)
    root:SetPos(x or 0, y or 0)
    root:SetSize(w or 100, h or 40, relW or 0, relH or 0)

    local Sprites = getSprites()
    local cf = Sprites and Sprites.CONTENT_FRAME
    local centreSprite = cf and (cf.centre or cf.center)
    if cf and centreSprite then
        local b = cf.BORDER_SIZE or 10
        local function slice(spriteId, sx, sy, sw, sh, rx, ry, rw, rh, tiled)
            local s = ui.Sprite.new(root)
            s.spriteID = spriteId
            s.isTiling = (tiled == true)
            s.clickthrough = true
            s:SetPos(sx, sy, rx or 0, ry or 0)
            s:SetSize(sw, sh, rw or 0, rh or 0)
            return s
        end

        slice(centreSprite,   b,  b, -b * 2, -b * 2, 0,   0,   1.0, 1.0, true)
        slice(cf.top,         b,  0, -b * 2,  b,     0,   0,   1.0, 0,   true)
        slice(cf.bottom,      b, -b, -b * 2,  b,     0,   1.0, 1.0, 0,   true)
        slice(cf.left,        0,  b,  b,     -b * 2, 0,   0,   0,   1.0, true)
        slice(cf.right,      -b,  b,  b,     -b * 2, 1.0, 0,   0,   1.0, true)
        slice(cf.topLeft,     0,  0,  b,      b,     0,   0,   0,   0,   false)
        slice(cf.topRight,   -b,  0,  b,      b,     1.0, 0,   0,   0,   false)
        slice(cf.bottomLeft,  0, -b,  b,      b,     0,   1.0, 0,   0,   false)
        slice(cf.bottomRight,-b, -b,  b,      b,     1.0, 1.0, 0,   0,   false)

        return root
    end

    local fallback = ui.Rectangle.new(root)
    fallback.colour = Theme.COL_BG_CARD
    fallback.fill = true
    fallback.clickthrough = true
    fallback:SetPos(0, 0)
    fallback:SetSize(0, 0, 1.0, 1.0)
    return root
end

--- Creates a PrettyUI horizontal divider (`prettyui.Divider` or `Sprites.DIVIDER`).
function Widgets.createDivider(parent, x, y, w, relW)
    local pui = getPrettyUI()
    local Sprites = getSprites()
    if pui and pui.Divider and pui.Divider.new then
        local ok, div = pcall(function()
            return pui.Divider.new(parent, {
                x = x or 8,
                y = y or 32,
                width = w or -16,
                widthAnchor = relW or 1.0
            })
        end)
        if ok and div and div.root then
            return div.root
        end
    end
    if Sprites and Sprites.DIVIDER then
        local s = ui.Sprite.new(parent)
        s.spriteID = Sprites.DIVIDER
        s.isTiling = true
        s.clickthrough = true
        s:SetPos(x or 8, y or 32)
        s:SetSize(w or -16, 4, relW or 1.0, 0)
        return s
    end
    local r = ui.Rectangle.new(parent)
    r.colour = Theme.COL_GOLD
    r.fill = true
    r.clickthrough = true
    r:SetPos(x or 8, y or 32)
    r:SetSize(w or -16, 1, relW or 1.0, 0)
    return r
end

--- Creates a PrettyUI `SimpleButton` (`RS3_BTN_ICON_RESIZABLE_*`) for top view tabs (`Collections`, `Artefacts`, `Materials`).
function Widgets.createTabButton(parent, label, tooltipText, onClick, onWheelFn)
    local btn = Widgets.createToolbarButton(parent, label, tooltipText, true, onClick, onWheelFn)
    local origSetActive = btn.setActive
    local currentActive = nil
    btn.setActive = function(active)
        local bActive = (active == true)
        if currentActive == bActive then return end
        currentActive = bActive
        origSetActive(bActive)
        if btn.widget and btn.widget.content then
            btn.widget.content.colour = bActive and Theme.COL_GOLD or Theme.COL_CREAM
        end
    end
    return btn
end

--- Creates a PrettyUI `SimpleButton` (`RS3_BTN_ICON_RESIZABLE_*`) or native fallback toolbar button.
function Widgets.createToolbarButton(parent, label, tooltipText, toggleable, onClick, onWheelFn, width, height)
    local pui = getPrettyUI()
    local btnW = width or 90
    local btnH = height or 26
    if pui and pui.SimpleButton then
        local btn = pui.SimpleButton.new(parent, tostring(label or ""), function()
            if onClick then onClick() end
        end, {
            categoryID = "auto",
            x = 0,
            y = 6,
            width = btnW,
            height = btnH,
            toggleable = toggleable == true,
            tooltip = tooltipText,
            _onScrollWheel = onWheelFn
        })
        return {
            isPretty = true,
            widget = btn,
            root = btn.root,
            setLabel = function(newText)
                local safeText = tostring(newText or "")
                if btn.content and btn.content.content ~= safeText then
                    btn.content.content = safeText
                end
            end,
            setActive = function(active)
                local bActive = (active == true)
                if btn.SetActive and btn.active ~= bActive then
                    btn:SetActive(bActive)
                end
            end,
            setDisabled = function(disabled)
                if btn.SetDisabled then
                    btn:SetDisabled(disabled == true)
                end
            end,
            setHidden = function(hidden)
                if btn.root then
                    btn.root.hidden = (hidden == true)
                end
            end,
            setBounds = function(x, y, w, h, relX, relY, relW, relH)
                btn.root:SetPos(x, y, relX or 0, relY or 0)
                btn.root:SetSize(w, h, relW or 0, relH or 0)
            end
        }
    end

    local btn = ui.Button.new(parent)
    btn.stylesheetID = id.StyleSheet.BUTTON_DEFAULT
    btn:SetPos(0, 6)
    btn:SetSize(btnW, btnH)
    btn.label = label
    if onClick then
        btn:Subscribe(ui.Hook.ONBUTTONPRESSED, onClick)
    end
    if onWheelFn and ui and ui.Hook and ui.Hook.ONSCROLLWHEEL then
        btn:Subscribe(ui.Hook.ONSCROLLWHEEL, onWheelFn)
    end
    return {
        isPretty = false,
        widget = btn,
        root = btn,
        setLabel = function(newText)
            btn.label = newText
        end,
        setActive = function() end,
        setDisabled = function(disabled)
            btn.enabled = not (disabled == true)
        end,
        setHidden = function(hidden)
            btn.hidden = (hidden == true)
        end,
        setBounds = function(x, y, w, h, relX, relY, relW, relH)
            btn:SetPos(x, y, relX or 0, relY or 0)
            btn:SetSize(w, h, relW or 0, relH or 0)
        end
    }
end

--- Creates a compact, authentic RS3 Search Clear button using the red modal close sprite (`Sprites.CLOSE`)
--- or the native cross icon sprite (`Sprites.SPRITE_BUTTONS.CROSS`).
function Widgets.createSearchClearButton(parent, onClickFn)
    local Sprites = getSprites()
    local btnW = 20
    local btnH = 20

    local closeSprite = Sprites and Sprites.CLOSE
    local closeHoverSprite = Sprites and (Sprites.CLOSE_ACTIVE or Sprites.CLOSE)

    if closeSprite then
        local btn = ui.Sprite.new(parent)
        btn.spriteID = closeSprite
        btn.clickthrough = false
        btn:SetPos(0, 0)
        btn:SetSize(btnW, btnH)

        if ui and ui.Hook then
            if ui.Hook.ONMOUSEOVER then
                btn:Subscribe(ui.Hook.ONMOUSEOVER, function()
                    btn.spriteID = closeHoverSprite
                    return false
                end)
            end
            if ui.Hook.ONMOUSELEAVE then
                btn:Subscribe(ui.Hook.ONMOUSELEAVE, function()
                    btn.spriteID = closeSprite
                    return false
                end)
            end
            if ui.Hook.ONCLICK then
                btn:Subscribe(ui.Hook.ONCLICK, function()
                    if onClickFn then onClickFn() end
                    return false
                end)
            end
        end

        return {
            root = btn,
            setHidden = function(h) btn.hidden = (h == true) end,
            setBounds = function(x, y, w, h)
                btn:SetPos(x or 0, y or 0)
                btn:SetSize(w or btnW, h or btnH)
            end,
        }
    end

    local btnRoot = ui.Layer.new(parent)
    btnRoot.clickthrough = false
    btnRoot:SetPos(0, 0)
    btnRoot:SetSize(btnW, btnH)

    local bg = ui.Rectangle.new(btnRoot)
    bg.colour = Theme.makeColour(0.22, 0.12, 0.12, 0.95)
    bg.fill = true
    bg.clickthrough = true
    bg:SetPos(0, 0)
    bg:SetSize(btnW, btnH)

    local txt = Widgets.createText(btnRoot, Theme.COL_RED, 0, 0, btnW, btnH, "X")
    if ui.AlignMode then
        pcall(function()
            txt.alignHorizontal = ui.AlignMode.CENTRE
            txt.alignVertical = ui.AlignMode.CENTRE
        end)
    end
    txt.clickthrough = true

    if ui and ui.Hook and ui.Hook.ONCLICK then
        btnRoot:Subscribe(ui.Hook.ONCLICK, function()
            if onClickFn then onClickFn() end
            return false
        end)
    end

    return {
        root = btnRoot,
        setHidden = function(h) btnRoot.hidden = (h == true) end,
        setBounds = function(x, y, w, h)
            btnRoot:SetPos(x or 0, y or 0)
            btnRoot:SetSize(w or btnW, h or btnH)
        end,
    }
end

--- Creates a compact Storage or Bank sync status badge framed with PrettyUI's item slot sprite (`RS3_ICON_SLOT_40PX_0`).
function Widgets.createSyncBadge(container, fallbackLabel, iconObjId, bindRowHover, onHoverFn, onClickFn)
    local Sprites = getSprites()
    local root = ui.Layer.new(container)
    root.clickthrough = false
    root:SetPos(0, 36)
    root:SetSize(Theme.BADGE_W, 26)

    local slotBg = nil
    if Sprites and Sprites.ITEM_SLOT_BACKGROUND then
        slotBg = ui.Sprite.new(root)
        slotBg.spriteID = Sprites.ITEM_SLOT_BACKGROUND
        slotBg.clickthrough = (onClickFn == nil)
        slotBg:SetPos(0, 0)
        slotBg:SetSize(0, 0, 1.0, 1.0)
    else
        slotBg = Widgets.createContentFrame(root, 0, 0, 0, 0, 1.0, 1.0, onClickFn == nil)
    end

    local statusBar = ui.Rectangle.new(root)
    statusBar.colour = Theme.COL_RED
    statusBar.fill = true
    statusBar.clickthrough = true
    statusBar:SetPos(2, -3, 0, 1.0)
    statusBar:SetSize(-4, 2, 1.0, 0)

    if onClickFn and ui and ui.Hook and ui.Hook.ONCLICK then
        root:Subscribe(ui.Hook.ONCLICK, function()
            onClickFn()
            return false
        end)
    end

    local icon = ui.Sprite.new(root)
    icon.clickthrough = true
    icon:SetPos(4, 1)
    icon:SetSize(28, 22)
    icon.hidden = true

    local txt = Widgets.createText(root, Theme.COL_WHITE, 2, 0, -12, 0, fallbackLabel, 0, 0, 1.0, 1.0)
    if ui.AlignMode then
        pcall(function()
            txt.alignHorizontal = ui.AlignMode.CENTRE
            txt.alignVertical = ui.AlignMode.CENTRE
        end)
    end

    local dotOutline = ui.Rectangle.new(root)
    dotOutline.colour = Theme.makeColour(0, 0, 0, 0.9)
    dotOutline.fill = true
    dotOutline.clickthrough = true
    dotOutline:SetPos(-11, 2, 1.0, 0)
    dotOutline:SetSize(9, 9)

    local dot = ui.Rectangle.new(root)
    dot.colour = Theme.COL_RED
    dot.fill = true
    dot.clickthrough = true
    dot:SetPos(-10, 3, 1.0, 0)
    dot:SetSize(7, 7)

    bindRowHover(root, onHoverFn)

    local currentObjId = nil
    local function setIcon(objId)
        objId = tonumber(objId)
        if objId == currentObjId then return end
        local ok = Theme.bindItemSprite(icon, objId, 10000)
        currentObjId = ok and objId or nil
        txt.hidden = ok
    end
    setIcon(iconObjId)

    return {
        root = root,
        bg = slotBg,
        setIcon = setIcon,
        setHidden = function(hidden)
            root.hidden = (hidden == true)
        end,
        setBounds = function(x, y, w, h)
            root:SetPos(x, y)
            root:SetSize(w, h)
        end,
        setState = function(state)
            local alpha = 1.0
            if state == "ignored" then
                statusBar.colour = Theme.COL_MUTED
                dot.colour = Theme.COL_MUTED
                txt.colour = Theme.COL_MUTED
                alpha = 0.4
            elseif state == "synced" then
                statusBar.colour = Theme.COL_GREEN
                dot.colour = Theme.COL_GREEN
                txt.colour = Theme.COL_GREEN
            elseif state == "cached" then
                statusBar.colour = Theme.COL_AMBER
                dot.colour = Theme.COL_AMBER
                txt.colour = Theme.COL_AMBER
            else
                statusBar.colour = Theme.COL_RED
                dot.colour = Theme.COL_RED
                txt.colour = Theme.COL_RED
            end
            pcall(function() icon.alpha = alpha end)
        end
    }
end

--- Creates the Collections-tab Collector Sync status badge with words (`Collectors: X/13`).
--- Styled identically to the sync badges (slot frame, status bar, dot) but with text instead of an icon.
--- NOT an interactive button.
function Widgets.createCollectorSyncPill(container, bindRowHover, onHoverFn, onWheelFn)
    local root = ui.Layer.new(container)
    root.clickthrough = false
    root:SetPos(0, 36)
    root:SetSize(142, 26)

    -- Item slot background matching the sync badges exactly
    local Sprites = getSprites()
    local slotBg = nil
    if Sprites and Sprites.ITEM_SLOT_BACKGROUND then
        slotBg = ui.Sprite.new(root)
        slotBg.spriteID = Sprites.ITEM_SLOT_BACKGROUND
        slotBg.clickthrough = true
        slotBg:SetPos(0, 0)
        slotBg:SetSize(0, 0, 1.0, 1.0)
    end

    -- Bottom status line (matches createSyncBadge)
    local statusBar = ui.Rectangle.new(root)
    statusBar.colour = Theme.COL_RED
    statusBar.fill = true
    statusBar.clickthrough = true
    statusBar:SetPos(2, -3, 0, 1.0)
    statusBar:SetSize(-4, 2, 1.0, 0)

    -- Text label displaying "Collectors: X/13"
    local txt = Widgets.createText(root, Theme.COL_WHITE, 6, 0, -18, 0, "Collectors: 0/13", 0, 0, 1.0, 1.0)
    if ui.AlignMode then
        pcall(function()
            txt.alignHorizontal = ui.AlignMode.CENTRE
            txt.alignVertical = ui.AlignMode.CENTRE
        end)
    end

    -- Top-right status dot (matches createSyncBadge)
    local dotOutline = ui.Rectangle.new(root)
    dotOutline.colour = Theme.makeColour(0, 0, 0, 0.9)
    dotOutline.fill = true
    dotOutline.clickthrough = true
    dotOutline:SetPos(-11, 2, 1.0, 0)
    dotOutline:SetSize(9, 9)

    local dot = ui.Rectangle.new(root)
    dot.colour = Theme.COL_RED
    dot.fill = true
    dot.clickthrough = true
    dot:SetPos(-10, 3, 1.0, 0)
    dot:SetSize(7, 7)

    bindRowHover(root, onHoverFn)

    if onWheelFn and root.Subscribe and ui and ui.Hook and ui.Hook.ONSCROLLWHEEL then
        pcall(function() root:Subscribe(ui.Hook.ONSCROLLWHEEL, onWheelFn) end)
    end

    return {
        root = root,
        dot = dot,
        setBounds = function(x, y, w, h)
            root:SetPos(x, y)
            root:SetSize(w, h)
        end,
        setHidden = function(hidden)
            root.hidden = (hidden == true)
        end,
        setStatus = function(syncedCount, totalCount, liveCount)
            local s = syncedCount or 0
            local t = totalCount or 13
            local l = liveCount or 0
            txt.content = string.format("Collectors: %d/%d", s, t)

            if l == t and t > 0 then
                statusBar.colour = Theme.COL_GREEN
                dot.colour = Theme.COL_GREEN
                txt.colour = Theme.COL_GREEN
            elseif s > 0 then
                statusBar.colour = Theme.COL_AMBER
                dot.colour = Theme.COL_AMBER
                txt.colour = Theme.COL_AMBER
            else
                statusBar.colour = Theme.COL_RED
                dot.colour = Theme.COL_RED
                txt.colour = Theme.COL_RED
            end
        end,
        setState = function(state)
            if state == "synced" then
                statusBar.colour = Theme.COL_GREEN
                dot.colour = Theme.COL_GREEN
                txt.colour = Theme.COL_GREEN
            elseif state == "cached" then
                statusBar.colour = Theme.COL_AMBER
                dot.colour = Theme.COL_AMBER
                txt.colour = Theme.COL_AMBER
            else
                statusBar.colour = Theme.COL_RED
                dot.colour = Theme.COL_RED
                txt.colour = Theme.COL_RED
            end
        end
    }
end

--- Creates a prominent in-UI alert banner for unsynced collectors, Material Storage, or Bank.
function Widgets.createSyncNoticeBanner(container, forwardScrollWheel)
    local root = ui.Layer.new(container)
    root.clickthrough = false
    root:SetPos(8, 66)
    root:SetSize(-16, 48, 1.0, 0)
    root.hidden = true
    if forwardScrollWheel then forwardScrollWheel(root) end

    local bg = ui.Rectangle.new(root)
    bg.colour = Theme.COL_SYNC_MISSING
    bg.fill = true
    bg.clickthrough = true
    bg:SetPos(0, 0)
    bg:SetSize(0, 0, 1.0, 1.0)

    local frame = Widgets.createContentFrame(root, 0, 0, 0, 0, 1.0, 1.0, true)
    if forwardScrollWheel then forwardScrollWheel(frame) end

    local accent = ui.Rectangle.new(root)
    accent.colour = Theme.COL_RED
    accent.fill = true
    accent.clickthrough = true
    accent:SetPos(2, 2)
    accent:SetSize(4, -4, 0, 1.0)

    local title = Widgets.createText(root, Theme.COL_RED, 12, 5, -20, 18, "", 0, 0, 1.0, 0)
    local body = Widgets.createWrappingText(root, Theme.COL_CREAM, 12, 24)
    body.clickthrough = true

    return {
        root = root,
        bg = bg,
        accent = accent,
        title = title,
        body = body,
        update = function(isVisible, severity, titleText, bodyText)
            root.hidden = not isVisible
            if not isVisible then return end
            if severity == "amber" then
                bg.colour = Theme.COL_SYNC_CACHED
                accent.colour = Theme.COL_AMBER
                title.colour = Theme.COL_AMBER
            else
                bg.colour = Theme.COL_SYNC_MISSING
                accent.colour = Theme.COL_RED
                title.colour = Theme.COL_RED
            end
            title.content = titleText or ""
            body.content = bodyText or ""
        end
    }
end

--- Creates a structured KPI stat tile with a 9-slice stone frame, top accent strip, centered label, and value.
function Widgets.createStatTile(container, forwardScrollWheel)
    local root = ui.Layer.new(container)
    root.clickthrough = false
    root:SetPos(8, 66)
    root:SetSize(160, 44)
    if forwardScrollWheel then forwardScrollWheel(root) end

    local bg = ui.Rectangle.new(root)
    bg.colour = Theme.COL_BG_CARD
    bg.fill = true
    bg.clickthrough = true
    bg:SetPos(0, 0)
    bg:SetSize(0, 0, 1.0, 1.0)

    local frame = Widgets.createContentFrame(root, 0, 0, 0, 0, 1.0, 1.0, true)
    if forwardScrollWheel then forwardScrollWheel(frame) end

    local accent = ui.Rectangle.new(root)
    accent.colour = Theme.COL_GOLD
    accent.fill = true
    accent.clickthrough = true
    accent:SetPos(3, 2)
    accent:SetSize(-6, 2, 1.0, 0)

    local label = Widgets.createText(root, Theme.COL_MUTED, 4, 5, -8, 16, "", 0, 0, 1.0, 0)
    local value = Widgets.createText(root, Theme.COL_GOLD, 4, 22, -8, 18, "", 0, 0, 1.0, 0)
    if ui.AlignMode then
        pcall(function()
            label.alignHorizontal = ui.AlignMode.CENTRE
            label.alignVertical = ui.AlignMode.CENTRE
            value.alignHorizontal = ui.AlignMode.CENTRE
            value.alignVertical = ui.AlignMode.CENTRE
        end)
    end

    return {
        root = root,
        accent = accent,
        label = label,
        value = value,
        setHidden = function(hidden)
            root.hidden = (hidden == true)
        end,
        setBounds = function(x, y, w, h)
            root:SetPos(x, y)
            root:SetSize(w, h)
        end,
        setData = function(lblText, valText, valColour, accentColour)
            label.content = lblText or ""
            value.content = valText or ""
            value.colour = valColour or Theme.COL_WHITE
            accent.colour = accentColour or valColour or Theme.COL_GOLD
        end
    }
end

--- Creates the subtle page subtitle/context strip shown directly above the table header.
function Widgets.createPageDescStrip(container, forwardScrollWheel)
    local root = ui.Layer.new(container)
    root.clickthrough = false
    root:SetPos(8, 114)
    root:SetSize(-16, 26, 1.0, 0)
    if forwardScrollWheel then forwardScrollWheel(root) end

    local bg = ui.Rectangle.new(root)
    bg.colour = Theme.COL_BG_ALT
    bg.fill = true
    bg.clickthrough = true
    bg:SetPos(0, 0)
    bg:SetSize(0, 0, 1.0, 1.0)

    local accent = ui.Rectangle.new(root)
    accent.colour = Theme.COL_GOLD
    accent.fill = true
    accent.clickthrough = true
    accent:SetPos(0, 0)
    accent:SetSize(3, 0, 0, 1.0)

    local text = Widgets.createWrappingText(root, Theme.COL_CREAM, 10, 3)
    text.clickthrough = true

    return {
        root = root,
        bg = bg,
        accent = accent,
        text = text,
        setContent = function(descText, textCol, accentCol)
            text.content = descText or ""
            text.colour = textCol or Theme.COL_CREAM
            accent.colour = accentCol or textCol or Theme.COL_GOLD
        end
    }
end

--- Builds a single row in the Collections table using `prettyui.Sprites.CHECKBOX_BUTTON` for `Track`
--- and a read-only `Done` status indicator, plus a left accent bar for tracked/completed rows.
function Widgets.buildCollectionRow(colLayer, rowIdx, rowY)
    local Sprites = getSprites()
    local rowH = Theme.ROW_HEIGHT
    local isHidden = (rowIdx > 1)

    local bg = ui.Rectangle.new(colLayer)
    bg.colour = (rowIdx % 2 == 1) and Theme.COL_BG_ROW or Theme.COL_BG_ALT
    bg.fill = true
    bg.clickthrough = true
    bg:SetPos(8, rowY)
    bg:SetSize(-16, rowH - 2, 1.0, 0)
    bg.hidden = isHidden

    local accentBar = ui.Rectangle.new(colLayer)
    accentBar.colour = Theme.COL_GOLD
    accentBar.fill = true
    accentBar.clickthrough = true
    accentBar:SetPos(8, rowY)
    accentBar:SetSize(3, rowH - 2, 0, 0)
    accentBar.hidden = true

    local trackCheckbox = nil
    local trackFallbackBtn = nil
    local isTrackSelected = false
    local isTrackHovered = false
    local cbSprites = Sprites and Sprites.CHECKBOX_BUTTON

    local FALLBACK_SIMPLE_BUTTON = nil
    if id and id.Sprite and id.Sprite.RS3_BTN_ICON_RESIZABLE_18 then
        FALLBACK_SIMPLE_BUTTON = {
            neutral = {
                topRight = id.Sprite.RS3_BTN_ICON_RESIZABLE_20, topLeft = id.Sprite.RS3_BTN_ICON_RESIZABLE_18, top = id.Sprite.RS3_BTN_ICON_RESIZABLE_19,
                left = id.Sprite.RS3_BTN_ICON_RESIZABLE_21, centre = id.Sprite.RS3_BTN_ICON_RESIZABLE_22, right = id.Sprite.RS3_BTN_ICON_RESIZABLE_23,
                bottomLeft = id.Sprite.RS3_BTN_ICON_RESIZABLE_24, bottom = id.Sprite.RS3_BTN_ICON_RESIZABLE_25, bottomRight = id.Sprite.RS3_BTN_ICON_RESIZABLE_26,
            },
            hovered = {
                topRight = id.Sprite.RS3_BTN_ICON_RESIZABLE_11, topLeft = id.Sprite.RS3_BTN_ICON_RESIZABLE_9, top = id.Sprite.RS3_BTN_ICON_RESIZABLE_10,
                left = id.Sprite.RS3_BTN_ICON_RESIZABLE_12, centre = id.Sprite.RS3_BTN_ICON_RESIZABLE_13, right = id.Sprite.RS3_BTN_ICON_RESIZABLE_14,
                bottomLeft = id.Sprite.RS3_BTN_ICON_RESIZABLE_15, bottom = id.Sprite.RS3_BTN_ICON_RESIZABLE_16, bottomRight = id.Sprite.RS3_BTN_ICON_RESIZABLE_17,
            },
            active = {
                topRight = id.Sprite.RS3_BTN_ICON_RESIZABLE_29, topLeft = id.Sprite.RS3_BTN_ICON_RESIZABLE_27, top = id.Sprite.RS3_BTN_ICON_RESIZABLE_28,
                left = id.Sprite.RS3_BTN_ICON_RESIZABLE_30, centre = id.Sprite.RS3_BTN_ICON_RESIZABLE_31, right = id.Sprite.RS3_BTN_ICON_RESIZABLE_32,
                bottomLeft = id.Sprite.RS3_BTN_ICON_RESIZABLE_33, bottom = id.Sprite.RS3_BTN_ICON_RESIZABLE_34, bottomRight = id.Sprite.RS3_BTN_ICON_RESIZABLE_35,
            },
        }
    end

    if cbSprites and cbSprites.selected and cbSprites.empty then
        trackCheckbox = ui.Sprite.new(colLayer)
        trackCheckbox.spriteID = cbSprites.empty
        trackCheckbox.clickthrough = true
        trackCheckbox:SetPos(18, rowY + 4)
        trackCheckbox:SetSize(16, 16)
        trackCheckbox.hidden = isHidden
    else
        trackFallbackBtn = Widgets.createToolbarButton(
            colLayer,
            "Track",
            nil,
            true,
            function() end,
            nil,
            40,
            20
        )
        trackFallbackBtn.setBounds(10, rowY + 2, 40, 20)
        trackFallbackBtn.setHidden(isHidden)
        trackFallbackBtn.root.clickthrough = true
    end

    local sliderSprites = Sprites and Sprites.SLIDER
    local function makeStepBtn(xOffset, spriteSet, symbol)
        if spriteSet and spriteSet.normal then
            local btnSprite = ui.Sprite.new(colLayer)
            btnSprite.spriteID = spriteSet.normal
            btnSprite.clickthrough = true
            btnSprite:SetPos(xOffset, rowY + 4, 0, 0)
            btnSprite:SetSize(16, 16, 0, 0)
            btnSprite.hidden = isHidden
            return btnSprite, nil
        end

        local btnBg = ui.Rectangle.new(colLayer)
        btnBg.colour = Theme.COL_BTN_STEP
        btnBg.fill = true
        btnBg.clickthrough = true
        btnBg:SetPos(xOffset, rowY + 2, 0, 0)
        btnBg:SetSize(16, rowH - 4, 0, 0)
        btnBg.hidden = isHidden

        local btnTxt = Widgets.createText(colLayer, Theme.COL_GOLD, xOffset, rowY + 2, 16, rowH - 4, symbol, 0, 0, 0, 0)
        if ui.AlignMode then
            pcall(function()
                btnTxt.alignHorizontal = ui.AlignMode.CENTRE
                btnTxt.alignVertical = ui.AlignMode.CENTRE
            end)
        end
        btnTxt.hidden = isHidden
        return btnBg, btnTxt
    end

    local minusBg, minusTxt = makeStepBtn(42, sliderSprites and sliderSprites.decrease, "-")

    local targetTxt = Widgets.createText(colLayer, Theme.COL_WHITE, 60, rowY + 2, 50, rowH - 2, "1", 0, 0, 0, 0)
    if ui.AlignMode then
        pcall(function()
            targetTxt.alignHorizontal = ui.AlignMode.CENTRE
            targetTxt.alignVertical = ui.AlignMode.CENTRE
        end)
    end
    targetTxt.hidden = isHidden

    local plusBg, plusTxt = makeStepBtn(112, sliderSprites and sliderSprites.increase, "+")

    local lvlTxt = Widgets.createText(colLayer, Theme.COL_MUTED, 132, rowY + 2, 26, rowH - 2)
    if ui.AlignMode then
        pcall(function()
            lvlTxt.alignHorizontal = ui.AlignMode.CENTRE
            lvlTxt.alignVertical = ui.AlignMode.CENTRE
        end)
    end
    lvlTxt.hidden = isHidden

    local nameTxt = Widgets.createText(colLayer, Theme.COL_WHITE, 162, rowY + 2, 60, rowH - 2, nil, 0, 0, 0, 0)
    nameTxt.hidden = isHidden

    local rewardTxt = Widgets.createText(colLayer, Theme.COL_MUTED, -156, rowY + 2, 88, rowH - 2, nil, 1.0, 0, 0, 0)
    rewardTxt.hidden = isHidden

    local readyTxt = Widgets.createText(colLayer, Theme.COL_MUTED, -62, rowY + 2, 54, rowH - 2, nil, 1.0, 0, 0, 0)
    readyTxt.hidden = isHidden

    local rowTbl
    rowTbl = {
        rowY = rowY,
        bg = bg,
        accentBar = accentBar,
        trackCheckbox = trackCheckbox,
        trackFallbackBtn = trackFallbackBtn,
        lvlTxt = lvlTxt,
        nameTxt = nameTxt,
        rewardTxt = rewardTxt,
        minusBg = minusBg,
        minusTxt = minusTxt,
        targetTxt = targetTxt,
        plusBg = plusBg,
        plusTxt = plusTxt,
        readyTxt = readyTxt,
        setRowY = function(newY)
            if rowTbl.rowY == newY then return end
            rowTbl.rowY = newY
            bg:SetPos(8, newY)
            accentBar:SetPos(8, newY)
            if trackCheckbox then
                trackCheckbox:SetPos(18, newY + 4)
            elseif trackFallbackBtn then
                trackFallbackBtn.setBounds(10, newY + 2, 40, 20)
            end
            local stepY = (minusTxt == nil) and (newY + 4) or (newY + 2)
            minusBg:SetPos(42, stepY, 0, 0)
            if minusTxt then minusTxt:SetPos(42, newY + 2, 0, 0) end
            targetTxt:SetPos(60, newY + 2, 0, 0)
            local plusY = (plusTxt == nil) and (newY + 4) or (newY + 2)
            plusBg:SetPos(112, plusY, 0, 0)
            if plusTxt then plusTxt:SetPos(112, newY + 2, 0, 0) end
            lvlTxt:SetPos(132, newY + 2)
            nameTxt:SetPos(162, newY + 2, 0, 0)
            rewardTxt:SetPos(-(rowTbl.rewNegOffset or 156), newY + 2, 1.0, 0)
            readyTxt:SetPos(-62, newY + 2, 1.0, 0)
        end,
        setTargetState = function(isTargeted)
            isTrackSelected = (isTargeted == true)
            if trackCheckbox and cbSprites then
                if isTrackSelected then
                    trackCheckbox.spriteID = isTrackHovered and (cbSprites.selectedHovered or cbSprites.selected) or cbSprites.selected
                else
                    trackCheckbox.spriteID = isTrackHovered and (cbSprites.emptyHovered or cbSprites.empty) or cbSprites.empty
                end
            elseif trackFallbackBtn then
                trackFallbackBtn.setActive(isTrackSelected)
                trackFallbackBtn.setLabel(isTrackSelected and "On" or "Off")
            end
        end,
        setRowHidden = function(hidden)
            local h = (hidden == true)
            bg.hidden = h
            if h then accentBar.hidden = true end
            if trackCheckbox then
                trackCheckbox.hidden = h
            elseif trackFallbackBtn then
                trackFallbackBtn.setHidden(h)
            end
            lvlTxt.hidden = h
            nameTxt.hidden = h
            rewardTxt.hidden = h
            if minusBg then minusBg.hidden = h end
            if minusTxt then minusTxt.hidden = h end
            if targetTxt then targetTxt.hidden = h end
            if plusBg then plusBg.hidden = h end
            if plusTxt then plusTxt.hidden = h end
            readyTxt.hidden = h
        end
    }
    return rowTbl
end

--- Creates a 22x18 bevelled RS3 push-button with a centered crosshair glyph for row "Locate" actions.
function Widgets.createLocateIcon(parent, x, y, hidden, kind)
    local layer = ui.Layer.new(parent)
    layer.clickthrough = true
    layer:SetPos(x or 0, y or 0, 0, 0)
    layer:SetSize(22, 18, 0, 0)
    layer.hidden = (hidden == true)

    local COL_ACCENT      = Theme.COL_CYAN
    local COL_BORDER_IDLE = Theme.makeColour(0.58, 0.50, 0.35, 0.96)
    local COL_BG_IDLE     = Theme.makeColour(0.24, 0.22, 0.18, 0.98)
    local COL_BG_HOVER    = Theme.makeColour(0.36, 0.31, 0.23, 1.00)
    local COL_BG_ACTIVE   = Theme.makeColour(0.08, 0.30, 0.38, 0.98)
    local COL_BEVEL_IDLE  = Theme.makeColour(1.00, 0.94, 0.78, 0.22)
    local COL_BEVEL_LIT   = Theme.makeColour(1.00, 0.96, 0.85, 0.44)
    local COL_SHADOW      = Theme.makeColour(0.00, 0.00, 0.00, 0.55)
    local COL_GLYPH_IDLE  = Theme.COL_GOLD
    local COL_GLYPH_HOVER = Theme.COL_WHITE

    local border = ui.Rectangle.new(layer)
    border.colour = COL_BORDER_IDLE
    border.fill = true
    border.clickthrough = true
    border:SetPos(0, 0)
    border:SetSize(22, 18)

    local bg = ui.Rectangle.new(layer)
    bg.colour = COL_BG_IDLE
    bg.fill = true
    bg.clickthrough = true
    bg:SetPos(1, 1)
    bg:SetSize(20, 16)

    local bevelTop = ui.Rectangle.new(layer)
    bevelTop.colour = COL_BEVEL_IDLE
    bevelTop.fill = true
    bevelTop.clickthrough = true
    bevelTop:SetPos(1, 1)
    bevelTop:SetSize(20, 1)

    local bevelBot = ui.Rectangle.new(layer)
    bevelBot.colour = COL_SHADOW
    bevelBot.fill = true
    bevelBot.clickthrough = true
    bevelBot:SetPos(1, 16)
    bevelBot:SetSize(20, 1)

    local ring = ui.Rectangle.new(layer)
    ring.colour = COL_GLYPH_IDLE
    ring.fill = false
    ring.clickthrough = true
    ring:SetPos(7, 5)
    ring:SetSize(8, 8)

    local tickTop = ui.Rectangle.new(layer)
    tickTop.colour = COL_GLYPH_IDLE
    tickTop.fill = true
    tickTop.clickthrough = true
    tickTop:SetPos(10, 2)
    tickTop:SetSize(2, 3)

    local tickBot = ui.Rectangle.new(layer)
    tickBot.colour = COL_GLYPH_IDLE
    tickBot.fill = true
    tickBot.clickthrough = true
    tickBot:SetPos(10, 13)
    tickBot:SetSize(2, 3)

    local tickLeft = ui.Rectangle.new(layer)
    tickLeft.colour = COL_GLYPH_IDLE
    tickLeft.fill = true
    tickLeft.clickthrough = true
    tickLeft:SetPos(4, 8)
    tickLeft:SetSize(3, 2)

    local tickRight = ui.Rectangle.new(layer)
    tickRight.colour = COL_GLYPH_IDLE
    tickRight.fill = true
    tickRight.clickthrough = true
    tickRight:SetPos(15, 8)
    tickRight:SetSize(3, 2)

    local dot = ui.Rectangle.new(layer)
    dot.colour = COL_GLYPH_IDLE
    dot.fill = true
    dot.clickthrough = true
    dot:SetPos(10, 8)
    dot:SetSize(2, 2)

    local curActive = false
    local curHovered = false

    local function syncVisuals()
        local bCol, bgCol, bevCol, gCol
        if curActive then
            bCol   = COL_ACCENT
            bgCol  = COL_BG_ACTIVE
            bevCol = COL_BEVEL_LIT
            gCol   = curHovered and COL_GLYPH_HOVER or COL_ACCENT
        elseif curHovered then
            bCol   = COL_ACCENT
            bgCol  = COL_BG_HOVER
            bevCol = COL_BEVEL_LIT
            gCol   = COL_GLYPH_HOVER
        else
            bCol   = COL_BORDER_IDLE
            bgCol  = COL_BG_IDLE
            bevCol = COL_BEVEL_IDLE
            gCol   = COL_GLYPH_IDLE
        end
        border.colour    = bCol
        bg.colour        = bgCol
        bevelTop.colour  = bevCol
        ring.colour      = gCol
        tickTop.colour   = gCol
        tickBot.colour   = gCol
        tickLeft.colour  = gCol
        tickRight.colour = gCol
        dot.colour       = gCol
    end

    return {
        layer = layer,
        setPos = function(nx, ny)
            layer:SetPos(nx, ny, 0, 0)
        end,
        setHidden = function(h)
            local hide = (h == true)
            if layer.hidden ~= hide then
                layer.hidden = hide
            end
        end,
        setActive = function(active)
            local a = (active == true)
            if curActive == a then return end
            curActive = a
            syncVisuals()
        end,
        setHovered = function(hovered)
            local hv = (hovered == true)
            if curHovered == hv then return end
            curHovered = hv
            syncVisuals()
        end,
    }
end

--- Builds a single row in the Artefacts table using `prettyui.Sprites.SLIDER.decrease` and `increase`
--- official RS3 stepper buttons instead of custom rectangles.
function Widgets.buildArtefactRow(artLayer, rowIdx, rowY)
    local Sprites = getSprites()
    local rowH = Theme.ROW_HEIGHT
    local isHidden = (rowIdx > 1)

    local bg = ui.Rectangle.new(artLayer)
    bg.colour = (rowIdx % 2 == 1) and Theme.COL_BG_ROW or Theme.COL_BG_ALT
    bg.fill = true
    bg.clickthrough = true
    bg:SetPos(8, rowY)
    bg:SetSize(-16, rowH - 2, 1.0, 0)
    bg.hidden = isHidden

    local icon = ui.Sprite.new(artLayer)
    icon.clickthrough = true
    icon:SetPos(14, rowY + 2, 0, 0)
    icon:SetSize(18, 18)
    icon.hidden = true

    local nameTxt = Widgets.createText(artLayer, Theme.COL_WHITE, 36, rowY + 2, 132, rowH - 2)
    nameTxt.hidden = isHidden

    local lvlTxt = Widgets.createText(artLayer, Theme.COL_CREAM, 170, rowY + 2, 30, rowH - 2)
    lvlTxt.hidden = isHidden

    local locateIcon = Widgets.createLocateIcon(artLayer, 202, rowY + 2, isHidden, "artefact")

    local locTxt = Widgets.createText(artLayer, Theme.COL_MUTED, 228, rowY + 2, 74, rowH - 2, nil, 0, 0, 0, 0)
    locTxt.hidden = isHidden

    local ownedTxt = Widgets.createText(artLayer, Theme.COL_MUTED, -316, rowY + 2, 82, rowH - 2, nil, 1.0, 0, 0, 0)
    ownedTxt.hidden = isHidden

    local sliderSprites = Sprites and Sprites.SLIDER
    local function makeStepBtn(xOffset, spriteSet, symbol)
        if spriteSet and spriteSet.normal then
            local btnSprite = ui.Sprite.new(artLayer)
            btnSprite.spriteID = spriteSet.normal
            btnSprite.clickthrough = true
            btnSprite:SetPos(xOffset, rowY + 4, 1.0, 0)
            btnSprite:SetSize(16, 16, 0, 0)
            btnSprite.hidden = true
            return btnSprite, nil
        end

        local btnBg = ui.Rectangle.new(artLayer)
        btnBg.colour = Theme.COL_BTN_STEP
        btnBg.fill = true
        btnBg.clickthrough = true
        btnBg:SetPos(xOffset, rowY + 2, 1.0, 0)
        btnBg:SetSize(16, rowH - 4, 0, 0)
        btnBg.hidden = true

        local btnTxt = Widgets.createText(artLayer, Theme.COL_GOLD, xOffset, rowY + 2, 16, rowH - 4, symbol, 1.0, 0, 0, 0)
        if ui.AlignMode then
            pcall(function()
                btnTxt.alignHorizontal = ui.AlignMode.CENTRE
                btnTxt.alignVertical = ui.AlignMode.CENTRE
            end)
        end
        btnTxt.hidden = true
        return btnBg, btnTxt
    end

    local minusBg, minusTxt = makeStepBtn(-264, sliderSprites and sliderSprites.decrease, "-")

    local qtyTxt = Widgets.createText(artLayer, Theme.COL_WHITE, -246, rowY + 2, 50, rowH - 2, nil, 1.0, 0, 0, 0)
    if ui.AlignMode then
        pcall(function()
            qtyTxt.alignHorizontal = ui.AlignMode.CENTRE
            qtyTxt.alignVertical = ui.AlignMode.CENTRE
        end)
    end
    qtyTxt.hidden = isHidden

    local plusBg, plusTxt = makeStepBtn(-194, sliderSprites and sliderSprites.increase, "+")

    local statusTxt = Widgets.createText(artLayer, Theme.COL_WHITE, -143, rowY + 2, 135, rowH - 2, nil, 1.0, 0, 0, 0)
    statusTxt.hidden = isHidden

    local rowTbl
    rowTbl = {
        rowY = rowY,
        bg = bg,
        icon = icon,
        nameTxt = nameTxt,
        lvlTxt = lvlTxt,
        locateIcon = locateIcon,
        locTxt = locTxt,
        ownedTxt = ownedTxt,
        minusBg = minusBg,
        minusTxt = minusTxt,
        qtyTxt = qtyTxt,
        plusBg = plusBg,
        plusTxt = plusTxt,
        statusTxt = statusTxt,
        setRowY = function(newY)
            if rowTbl.rowY == newY then return end
            rowTbl.rowY = newY
            bg:SetPos(8, newY)
            icon:SetPos(14, newY + 2, 0, 0)
            nameTxt:SetPos(36, newY + 2)
            lvlTxt:SetPos(rowTbl.lvlX or 170, newY + 2, 0, 0)
            local lx = rowTbl.locX or 202
            locateIcon.setPos(lx, newY + 2)
            locTxt:SetPos(lx + 26, newY + 2, 0, 0)
            local ownedOff = rowTbl.ownedOffset or 316
            ownedTxt:SetPos(-ownedOff, newY + 2, 1.0, 0)
            local qtyOff = rowTbl.qtyOffset or 264
            local mY = (minusTxt == nil) and (newY + 4) or (newY + 2)
            minusBg:SetPos(-qtyOff, mY, 1.0, 0)
            if minusTxt then minusTxt:SetPos(-qtyOff, newY + 2, 1.0, 0) end
            qtyTxt:SetPos(-qtyOff + 18, newY + 2, 1.0, 0)
            local pY = (plusTxt == nil) and (newY + 4) or (newY + 2)
            plusBg:SetPos(-qtyOff + 70, pY, 1.0, 0)
            if plusTxt then plusTxt:SetPos(-qtyOff + 70, newY + 2, 1.0, 0) end
            statusTxt:SetPos(-(rowTbl.statusOffset or 143), newY + 2, 1.0, 0)
        end,
    }
    return rowTbl
end

--- Builds a single row in the Materials table.
function Widgets.buildMaterialRow(tableLayer, rowIdx, rowY)
    local rowH = Theme.ROW_HEIGHT
    local isHidden = (rowIdx > 1)

    local bg = ui.Rectangle.new(tableLayer)
    bg.colour = (rowIdx % 2 == 1) and Theme.COL_BG_ROW or Theme.COL_BG_ALT
    bg.fill = true
    bg.clickthrough = true
    bg:SetPos(8, rowY)
    bg:SetSize(-16, rowH - 2, 1.0, 0)
    bg.hidden = isHidden

    local icon = ui.Sprite.new(tableLayer)
    icon.clickthrough = true
    icon:SetPos(14, rowY + 2, 0, 0)
    icon:SetSize(20, 20)
    icon.hidden = true

    local nameTxt = Widgets.createText(tableLayer, Theme.COL_WHITE, 38, rowY + 2, 131, rowH - 2)
    nameTxt.hidden = isHidden

    local lvlTxt = Widgets.createText(tableLayer, Theme.COL_CREAM, 173, rowY + 2, 32, rowH - 2)
    lvlTxt.hidden = isHidden

    local locateIcon = Widgets.createLocateIcon(tableLayer, 209, rowY + 2, isHidden, "material")

    local locTxt = Widgets.createText(tableLayer, Theme.COL_MUTED, 235, rowY + 2, -416, rowH - 2, nil, 0, 0, 1.0, 0)
    locTxt.hidden = isHidden

    local progTxt = Widgets.createText(tableLayer, Theme.COL_WHITE, -175, rowY + 2, 100, rowH - 2, nil, 1.0, 0, 0, 0)
    progTxt.hidden = isHidden

    local statusTxt = Widgets.createText(tableLayer, Theme.COL_WHITE, -71, rowY + 2, 63, rowH - 2, nil, 1.0, 0, 0, 0)
    statusTxt.hidden = isHidden

    local rowTbl
    rowTbl = {
        rowY = rowY,
        bg = bg,
        icon = icon,
        nameTxt = nameTxt,
        lvlTxt = lvlTxt,
        locateIcon = locateIcon,
        locTxt = locTxt,
        progTxt = progTxt,
        statusTxt = statusTxt,
        setRowY = function(newY)
            if rowTbl.rowY == newY then return end
            rowTbl.rowY = newY
            bg:SetPos(8, newY)
            icon:SetPos(14, newY + 2, 0, 0)
            nameTxt:SetPos(38, newY + 2)
            lvlTxt:SetPos(173, newY + 2)
            locateIcon.setPos(209, newY + 2)
            locTxt:SetPos(rowTbl.locX or 235, newY + 2, 0, 0)
            progTxt:SetPos(-175, newY + 2, 1.0, 0)
            statusTxt:SetPos(-71, newY + 2, 1.0, 0)
        end,
    }
    return rowTbl
end

--- Creates a styled empty-state container that replaces table rows when no results match.
function Widgets.createEmptyTableNotice(parent, forwardScrollWheel)
    local root = ui.Layer.new(parent)
    root.clickthrough = false
    root:SetPos(8, 0, 0, 0)
    root:SetSize(-16, 56, 1.0, 0)
    root.hidden = true
    if forwardScrollWheel then forwardScrollWheel(root) end

    local bg = ui.Rectangle.new(root)
    bg.colour = Theme.COL_BG_ROW
    bg.fill = true
    bg.clickthrough = true
    bg:SetPos(0, 0)
    bg:SetSize(0, 0, 1.0, 1.0)
    if forwardScrollWheel then forwardScrollWheel(bg) end

    local accent = ui.Rectangle.new(root)
    accent.colour = Theme.COL_GOLD
    accent.fill = true
    accent.clickthrough = true
    accent:SetPos(0, 0)
    accent:SetSize(3, 0, 0, 1.0)

    local txt = ui.Text.new(root)
    txt.font = id.Font.MUSEO_SANS_15PT_REGULAR
    txt.colour = Theme.COL_MUTED
    txt.maxLines = 0
    pcall(function() txt.wrap = true end)
    txt.clickthrough = true
    txt:SetPos(16, 6, 0, 0)
    txt:SetSize(-32, 40, 1.0, 0)
    if ui.AlignMode then
        pcall(function()
            txt.alignHorizontal = ui.AlignMode.CENTRE
            txt.alignVertical = ui.AlignMode.CENTRE
        end)
    end
    if forwardScrollWheel then forwardScrollWheel(txt) end

    return {
        root = root,
        txt = txt,
        accent = accent,
        setMessage = function(msg, colour)
            txt.content = msg or ""
            txt.colour = colour or Theme.COL_MUTED
        end,
        setHidden = function(hidden)
            root.hidden = (hidden == true)
        end,
        setBounds = function(x, y, w, h)
            local finalW = (w and w > 0) and w or 460
            local finalH = h or 56
            root:SetPos(x or 8, y or 0, 0, 0)
            root:SetSize(finalW, finalH, 0, 0)
            txt:SetPos(16, 8, 0, 0)
            txt:SetSize(math.max(120, finalW - 32), math.max(36, finalH - 16), 0, 0)
        end
    }
end

--- Renders the bottom-right corner resize grip visual indicator on the window root.
function Widgets.addCornerResizeGrip(winRoot)
    if not winRoot then return end
    local function makeGripBar(x, y, w, h)
        local bar = ui.Rectangle.new(winRoot)
        bar.colour = Theme.COL_GOLD
        bar.fill = true
        bar.clickthrough = true
        bar:SetPos(x, y, 1.0, 1.0)
        bar:SetSize(w, h)
        bar:MoveToFront()
    end
    makeGripBar(-16, -6, 12, 2)
    makeGripBar(-6, -16, 2, 12)
    makeGripBar(-12, -10, 6, 2)
    makeGripBar(-10, -12, 2, 6)
end

return Widgets
