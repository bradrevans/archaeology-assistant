-- ui/hotkeys.lua
-- Single-responsibility hotkey registry, keybind capture, and Event.KeyDown dispatcher.

local DB = require("core/db")

local Hotkeys = {}

Hotkeys.CONFIG = {
    window       = { dbKey = "arch_hotkey_window",        defaultSpec = "ctrl+alt+A", label = "Window" },
    overheads    = { dbKey = "arch_hotkey_overheads",     defaultSpec = "ctrl+alt+O", label = "Overheads" },
    guidance     = { dbKey = "arch_hotkey_guidance",      defaultSpec = "ctrl+alt+R", label = "Guidance" },
    locateWindow = { dbKey = "arch_hotkey_locate_window", defaultSpec = "ctrl+alt+L", label = "Locate Window" },
}

local LEGACY_HOTKEY_MAP = {
    ctrl_alt_a   = "ctrl+alt+A",
    ctrl_shift_a = "ctrl+shift+A",
    alt_shift_a  = "alt+shift+A",
    ctrl_alt_w   = "ctrl+alt+W",
    ctrl_alt_o   = "ctrl+alt+O",
    ctrl_shift_o = "ctrl+shift+O",
    alt_shift_o  = "alt+shift+O",
    ctrl_alt_h   = "ctrl+alt+H",
    ctrl_alt_g   = "ctrl+alt+R",
    ctrl_shift_g = "ctrl+shift+G",
    alt_shift_g  = "alt+shift+G",
    ctrl_alt_l   = "ctrl+alt+L",
    off          = "off",
}

local MODIFIER_GAMEKEYS = {
    LCTRL = true, RCTRL = true, CTRL = true, CONTROL = true, LCONTROL = true, RCONTROL = true,
    LALT = true, RALT = true, ALT = true,
    LSHIFT = true, RSHIFT = true, SHIFT = true,
    LMETA = true, RMETA = true, META = true,
}

local GAMEKEY_CANDIDATES = {
    "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M",
    "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z",
    "ZERO", "ONE", "TWO", "THREE", "FOUR", "FIVE", "SIX", "SEVEN", "EIGHT", "NINE",
    "NUM_0", "NUM_1", "NUM_2", "NUM_3", "NUM_4", "NUM_5", "NUM_6", "NUM_7", "NUM_8", "NUM_9",
    "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
    "SPACE", "TAB", "MINUS", "EQUALS", "LEFT_BRACKET", "RIGHT_BRACKET",
    "SEMICOLON", "APOSTROPHE", "COMMA", "PERIOD", "SLASH", "BACKSLASH", "GRAVE", "TILDE",
    "INSERT", "HOME", "END", "PAGE_UP", "PAGE_DOWN",
    "ESCAPE", "ESC", "BACKSPACE", "DELETE", "DEL",
}

local function resolveGameKeyName(gkVal)
    if not GameKey or gkVal == nil then return nil end
    for _, name in ipairs(GAMEKEY_CANDIDATES) do
        local ok, v = pcall(function() return GameKey[name] end)
        if ok and v ~= nil and v == gkVal then
            return name
        end
    end
    local found = nil
    pcall(function()
        for k, v in pairs(GameKey) do
            if type(k) == "string" and v == gkVal then
                found = k
                break
            end
        end
    end)
    return found
end

function Hotkeys.parseSpec(specStr)
    if not specStr or specStr == "" or specStr == "off" then
        return nil
    end
    local ctrl, alt, shift, keyName = false, false, false, nil
    for part in string.gmatch(tostring(specStr), "[^+]+") do
        local low = string.lower(part)
        if low == "ctrl" then
            ctrl = true
        elseif low == "alt" then
            alt = true
        elseif low == "shift" then
            shift = true
        else
            keyName = part
        end
    end
    if not keyName or keyName == "" then return nil end
    return { ctrl = ctrl, alt = alt, shift = shift, key = keyName }
end

function Hotkeys.formatSpec(specStr)
    if not specStr or specStr == "" or specStr == "off" then
        return "Disabled"
    end
    local p = Hotkeys.parseSpec(specStr)
    if not p then return "Disabled" end
    local parts = {}
    if p.ctrl then table.insert(parts, "Ctrl") end
    if p.alt then table.insert(parts, "Alt") end
    if p.shift then table.insert(parts, "Shift") end
    table.insert(parts, p.key)
    return table.concat(parts, " + ")
end

function Hotkeys.getId(which)
    local cfg = Hotkeys.CONFIG[which]
    if not cfg then return "off" end
    local saved = DB.get(cfg.dbKey, cfg.defaultSpec)
    if LEGACY_HOTKEY_MAP[saved] then
        saved = LEGACY_HOTKEY_MAP[saved]
        DB.set(cfg.dbKey, saved)
    end
    if saved == "off" or Hotkeys.parseSpec(saved) then
        return saved
    end
    return cfg.defaultSpec
end

function Hotkeys.setId(which, specStr)
    local cfg = Hotkeys.CONFIG[which]
    if not cfg then return "off" end
    local val = (specStr == "off") and "off" or (Hotkeys.parseSpec(specStr) and specStr or cfg.defaultSpec)
    DB.set(cfg.dbKey, val)
    return val
end

function Hotkeys.handleKeyDown(window, ev)
    if not window or not ev or ev.isRepeat then return false end
    if Keyboard then
        if Keyboard.IsAvailable and not Keyboard.IsAvailable() then return false end
        if Keyboard.IsBlocked and Keyboard.IsBlocked() then return false end
    end
    if not GameKey or ev.gameKey == nil then return false end

    local ctrl  = Keyboard and Keyboard.IsControlDown and (Keyboard.IsControlDown() == true) or false
    local alt   = Keyboard and Keyboard.IsAltDown and (Keyboard.IsAltDown() == true) or false
    local shift = Keyboard and Keyboard.IsShiftDown and (Keyboard.IsShiftDown() == true) or false

    if window._capturingHotkey then
        local which = window._capturingHotkey
        local cfg = Hotkeys.CONFIG[which]
        local keyName = resolveGameKeyName(ev.gameKey)
        if not keyName then return true end
        local upper = string.upper(keyName)
        if MODIFIER_GAMEKEYS[upper] then
            return true
        end
        if upper == "ESCAPE" or upper == "ESC" then
            window._capturingHotkey = nil
            window:refreshHub()
            if window.overlay and window.overlay.showToast then
                window.overlay:showToast("Hotkey capture cancelled", "info")
            end
            return true
        end
        if upper == "BACKSPACE" or upper == "DELETE" or upper == "DEL" then
            Hotkeys.setId(which, "off")
            window._capturingHotkey = nil
            window:refreshHub()
            if window.overlay and window.overlay.showToast then
                window.overlay:showToast(string.format("%s Hotkey: Disabled", cfg and cfg.label or "Hotkey"), "off")
            end
            return true
        end
        local isFuncKey = (string.match(upper, "^F%d+$") ~= nil)
        if (not ctrl) and (not alt) and (not shift) and (not isFuncKey) then
            if window.overlay and window.overlay.showToast then
                window.overlay:showToast("Hold Ctrl, Alt, or Shift + Key (Backspace = disable)", "info")
            end
            return true
        end
        local parts = {}
        if ctrl then table.insert(parts, "ctrl") end
        if alt then table.insert(parts, "alt") end
        if shift then table.insert(parts, "shift") end
        table.insert(parts, keyName)
        local newSpec = table.concat(parts, "+")
        Hotkeys.setId(which, newSpec)
        window._capturingHotkey = nil
        window:refreshHub()
        if window.overlay and window.overlay.showToast then
            window.overlay:showToast(string.format("%s Hotkey: %s", cfg and cfg.label or "Hotkey", Hotkeys.formatSpec(newSpec)), "on")
        end
        return true
    end

    local function matchesHotkey(which)
        local spec = Hotkeys.parseSpec(Hotkeys.getId(which))
        if not spec then return false end
        if spec.ctrl ~= ctrl or spec.alt ~= alt or spec.shift ~= shift then
            return false
        end
        local ok, gk = pcall(function() return GameKey[spec.key] end)
        return ok and gk ~= nil and ev.gameKey == gk
    end

    if matchesHotkey("window") then
        if window:tryMount() then
            window:setWindowVisible(not window.isVisible)
            window:refreshHub()
            if window.overlay and window.overlay.showToast then
                window.overlay:showToast(
                    window.isVisible and "Archaeology Assistant: Window Shown" or "Archaeology Assistant: Window Hidden",
                    window.isVisible and "on" or "off"
                )
            end
        end
        return true
    elseif matchesHotkey("overheads") then
        if window.overlay and window.overlay.toggleEnabled then
            local on = window.overlay:toggleEnabled()
            window:refreshHub()
            if window.overlay.showToast then
                window.overlay:showToast(
                    on and "Archaeology Assistant: Overheads ON" or "Archaeology Assistant: Overheads OFF",
                    on and "on" or "off"
                )
            end
        end
        return true
    elseif matchesHotkey("guidance") then
        if window.overlay and window.overlay.toggleGuidance then
            local on = window.overlay:toggleGuidance()
            window:refreshHub()
            if window.overlay.showToast then
                window.overlay:showToast(
                    on and "Archaeology Assistant: World Guidance ON" or "Archaeology Assistant: World Guidance OFF",
                    on and "on" or "off"
                )
            end
        end
        return true
    elseif matchesHotkey("locateWindow") then
        local on = window:toggleLocateWindowEnabled()
        window:refreshHub()
        if window.overlay and window.overlay.showToast then
            window.overlay:showToast(
                on and "Archaeology Assistant: Locate Window ON" or "Archaeology Assistant: Locate Window OFF",
                on and "on" or "off"
            )
        end
        return true
    end
    return false
end

return Hotkeys
