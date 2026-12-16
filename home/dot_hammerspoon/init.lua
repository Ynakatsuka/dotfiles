-- Hammerspoon Configuration for Window Management
-- Manages different layouts for external and built-in displays

-- Enable Spotlight for better application name matching
hs.application.enableSpotlightForNameSearches(true)

-- Enable external reload via `hs` CLI and AppleScript
require("hs.ipc")
hs.allowAppleScript(true)

-- Hotkey modifier
local hyper = {"alt", "ctrl"}

-- ============================================================================
-- LAYOUT CONFIGURATION
-- ============================================================================

-- External Display Layout (3-pane configuration)
-- Left: 50% | Right: 50%
-- Left side: Top 20% | Bottom 80%
-- Right side: Orca full height
local externalLayout = {
    -- Split ratios
    leftWidth = 0.5,   -- Left side: 50%
    rightWidth = 0.5,  -- Right side: 50%
    leftTopHeight = 0.2,     -- Left top area: 20%
    leftBottomHeight = 0.8,  -- Left bottom area: 80%

    -- Application assignments
    leftTop = "Sublime Text",    -- Left top (45% x 20%)
    leftBottom = "Google Chrome", -- Left bottom (45% x 80%)
    right = "Orca"                -- Right full height
}

-- Built-in Display Layout
-- Most apps: fullscreen
local builtInLayout = {
    topHeight = 0.8,

    topApps = {
        "Sublime Text"
    },

    fullscreenApps = {
        "Google Chrome",
        "Orca"
    }
}

-- ============================================================================
-- APPLICATION NAMES
-- ============================================================================

-- Application names as they appear in the system
local apps = {
    chrome = "Google Chrome",
    sublime = "Sublime Text",
    orca = "Orca"
}

-- Check if external display is connected
local function isExternalDisplayConnected()
    local screens = hs.screen.allScreens()

    -- If more than 1 screen, we have external display
    if #screens > 1 then
        return true
    end

    -- If only 1 screen, check if it's an external display (Studio Display, etc.)
    if #screens == 1 then
        local screen = screens[1]
        local name = screen:name()
        -- Check if the screen name indicates it's an external display
        if name and (string.find(name, "Studio Display") or
                     string.find(name, "LG") or
                     string.find(name, "Dell") or
                     string.find(name, "ASUS")) then
            return true
        end
    end

    return false
end

-- Get the built-in screen
local function getBuiltInScreen()
    local screens = hs.screen.allScreens()

    -- If multiple screens, find the one that's built-in
    if #screens > 1 then
        for _, screen in ipairs(screens) do
            local name = screen:name()
            if name and string.find(name, "Built%-in") then
                return screen
            end
        end
        -- If no "Built-in" found, return the smallest screen
        local smallest = nil
        local minPixels = math.huge
        for _, screen in ipairs(screens) do
            local mode = screen:currentMode()
            local pixels = mode.w * mode.h
            if pixels < minPixels then
                minPixels = pixels
                smallest = screen
            end
        end
        return smallest
    end

    -- If only one screen, return it
    return hs.screen.primaryScreen()
end

-- Get the external screen (largest non-built-in screen, or Studio Display in clamshell mode)
local function getExternalScreen()
    local screens = hs.screen.allScreens()

    -- If only 1 screen and it's an external display (clamshell mode)
    if #screens == 1 then
        local screen = screens[1]
        local name = screen:name()
        if name and (string.find(name, "Studio Display") or
                     string.find(name, "LG") or
                     string.find(name, "Dell") or
                     string.find(name, "ASUS")) then
            return screen
        end
        return nil
    end

    -- If multiple screens, find the largest non-built-in screen
    if #screens > 1 then
        local builtIn = getBuiltInScreen()
        local external = nil
        local maxPixels = 0

        for _, screen in ipairs(screens) do
            if screen ~= builtIn then
                local mode = screen:currentMode()
                local pixels = mode.w * mode.h
                if pixels > maxPixels then
                    maxPixels = pixels
                    external = screen
                end
            end
        end
        return external
    end

    return nil
end

-- Get all visible (non-minimized) windows for an application
local function getAppWindows(app)
    if not app then
        return {}
    end

    -- Use visibleWindows() to get only non-minimized, non-hidden windows
    local windows = app:visibleWindows()

    -- Filter to standard windows only (exclude panels, sheets, etc.)
    local usableWindows = {}
    for _, win in ipairs(windows) do
        if win:isStandard() then
            table.insert(usableWindows, win)
        end
    end

    return usableWindows
end

-- Layout configuration for external display (3-pane)
-- Only affects windows currently on the external display
local function layoutExternalDisplay()
    local externalScreen = getExternalScreen()
    if not externalScreen then
        return
    end

    local frame = externalScreen:frame()

    -- Calculate dimensions based on configuration
    local leftWidth = frame.w * externalLayout.leftWidth
    local rightWidth = frame.w * externalLayout.rightWidth
    local leftTopHeight = frame.h * externalLayout.leftTopHeight
    local leftBottomHeight = frame.h * externalLayout.leftBottomHeight

    -- Define layout positions for external display
    local layouts = {
        -- Left top: Sublime Text
        [externalLayout.leftTop] = {
            x = frame.x,
            y = frame.y,
            w = leftWidth,
            h = leftTopHeight
        },
        -- Left bottom: Chrome
        [externalLayout.leftBottom] = {
            x = frame.x,
            y = frame.y + leftTopHeight,
            w = leftWidth,
            h = leftBottomHeight
        },
        -- Right: Orca (full height)
        [externalLayout.right] = {
            x = frame.x + leftWidth,
            y = frame.y,
            w = rightWidth,
            h = frame.h
        }
    }

    -- Apply layouts only to windows on the external display
    for appName, rect in pairs(layouts) do
        local app = hs.application.get(appName)
        if app then
            local windows = getAppWindows(app)
            for _, window in ipairs(windows) do
                if window:screen() == externalScreen then
                    window:setFrame(rect, 0)
                end
            end
        end
    end
end

-- Layout configuration for built-in display
local function layoutBuiltInDisplay()
    local builtInScreen = getBuiltInScreen()
    local frame = builtInScreen:frame()
    local topHeight = frame.h * builtInLayout.topHeight

    -- Position apps that use the top area (Sublime Text)
    for _, appName in ipairs(builtInLayout.topApps) do
        local app = hs.application.get(appName)
        if app then
            local windows = getAppWindows(app)
            for _, window in ipairs(windows) do
                window:setFrame({
                    x = frame.x,
                    y = frame.y,
                    w = frame.w,
                    h = topHeight
                }, 0)
            end
        end
    end

    -- Position apps that use fullscreen (Chrome, Orca)
    for _, appName in ipairs(builtInLayout.fullscreenApps) do
        local app = hs.application.get(appName)
        if app then
            local windows = getAppWindows(app)
            for _, window in ipairs(windows) do
                if window:screen() == builtInScreen then
                    window:setFrame({
                        x = frame.x,
                        y = frame.y,
                        w = frame.w,
                        h = frame.h
                    }, 0)
                end
            end
        end
    end
end

-- Maximize Orca when only the built-in display is in use
local function maximizeOrcaOnBuiltInDisplay()
    if isExternalDisplayConnected() then
        return
    end

    local builtInScreen = getBuiltInScreen()
    local app = hs.application.get(apps.orca)
    if not builtInScreen or not app then
        return
    end

    local frame = builtInScreen:frame()
    for _, window in ipairs(getAppWindows(app)) do
        window:setFrame(frame, 0)
    end
end

-- Smart layout: applies the correct layout based on display configuration
local function smartLayout()
    if isExternalDisplayConnected() then
        layoutExternalDisplay()
    else
        layoutBuiltInDisplay()
    end
end

-- Use bundle ID so Cmd+Space targets Antigravity App instead of Antigravity IDE.
local antigravityBundleID = "com.google.antigravity"

local function toggleAntigravity()
    local app = hs.application.get(antigravityBundleID)
    if app and app:isFrontmost() then
        app:hide()
        return
    end

    hs.application.launchOrFocusByBundleID(antigravityBundleID)
end

-- Bind hotkeys
-- Prefer hs.hotkey (Carbon RegisterEventHotKey), which keeps working when
-- macOS Secure Event Input is active (e.g. password fields or an app such as
-- Chrome failing to release it), whereas hs.eventtap receives no key events.
-- Fall back to an event tap only if another process already holds Cmd+Space
-- (RegisterEventHotKey -9878). Keep the active binding global to prevent GC.
antigravityHotkey = hs.hotkey.new({"cmd"}, "space", toggleAntigravity)
if not antigravityHotkey:enable() then
    antigravityHotkey:delete()
    antigravityHotkey = nil
    print("Cmd+Space hs.hotkey unavailable; falling back to hs.eventtap")
    antigravityHotkeyTap = hs.eventtap.new({hs.eventtap.event.types.keyDown}, function(event)
        if event:getKeyCode() ~= hs.keycodes.map.space or not event:getFlags():containExactly({"cmd"}) then
            return false
        end
        if event:getProperty(hs.eventtap.event.properties.keyboardEventAutorepeat) == 0 then
            -- Return quickly; macOS disables taps whose callbacks block.
            hs.timer.doAfter(0, toggleAntigravity)
        end
        return true
    end):start()
end

hs.hotkey.bind(hyper, "H", function()
    smartLayout()
end)

hs.hotkey.bind(hyper, "E", function()
    layoutExternalDisplay()
end)

hs.hotkey.bind(hyper, "I", function()
    layoutBuiltInDisplay()
end)

-- Track pending display-toggle retry timers per window so rapid toggles do not
-- fight each other.
local toggleDisplayTimers = {}

local function framesCloseEnough(a, b)
    return math.abs(a.x - b.x) <= 2
        and math.abs(a.y - b.y) <= 2
        and math.abs(a.w - b.w) <= 2
        and math.abs(a.h - b.h) <= 2
end

-- Move a window to targetScreen and fill its frame.
-- Across displays with different aspect ratios or scale factors (e.g. a wide
-- Retina display and a portrait 1x display), a single setFrame() can clamp
-- the move back to the source screen while still applying the resize,
-- especially for heavy Chrome windows like Google Meet.
local function moveWindowToScreenMaximized(window, targetScreen)
    local winId = window:id()
    if winId and toggleDisplayTimers[winId] then
        toggleDisplayTimers[winId]:stop()
        toggleDisplayTimers[winId] = nil
    end

    local targetFrame = targetScreen:frame()
    local targetId = targetScreen:id()
    window:setFrame(targetFrame, 0)

    if not winId then
        return
    end

    local attempts = 0
    local function verifyAndRetry()
        toggleDisplayTimers[winId] = nil
        attempts = attempts + 1

        if not window:id() or not window:isVisible() then
            return
        end

        local winScreen = window:screen()
        local onTarget = winScreen and winScreen:id() == targetId
        if onTarget and framesCloseEnough(window:frame(), targetFrame) then
            return
        end

        if not onTarget then
            -- Step inside targetScreen away from the shared screen edge so
            -- macOS does not clamp the window back onto the source display.
            local inset = 20
            local insetFrame = {
                x = targetFrame.x + inset,
                y = targetFrame.y + inset,
                w = math.max(200, targetFrame.w - inset * 2),
                h = math.max(200, targetFrame.h - inset * 2)
            }
            window:setFrame(insetFrame, 0)
        else
            window:setFrame(targetFrame, 0)
        end

        if attempts < 3 then
            toggleDisplayTimers[winId] = hs.timer.doAfter(0.05, verifyAndRetry)
        end
    end

    toggleDisplayTimers[winId] = hs.timer.doAfter(0.05, verifyAndRetry)
end

-- Toggle active window between external and built-in display (maximized).
-- Cmd+Alt+J on purpose: the global hotkey takes it before Chrome, which would
-- otherwise open the DevTools console.
hs.hotkey.bind({"cmd", "alt"}, "J", function()
    local window = hs.window.focusedWindow()
    if not window then
        return
    end

    local externalScreen = getExternalScreen()
    local builtInScreen = getBuiltInScreen()

    if not externalScreen or not builtInScreen then
        return
    end

    local currentScreen = window:screen()
    local targetScreen

    if currentScreen == externalScreen then
        targetScreen = builtInScreen
    else
        targetScreen = externalScreen
    end

    moveWindowToScreenMaximized(window, targetScreen)
end)

hs.hotkey.bind(hyper, "L", function()
    maximizeOrcaOnBuiltInDisplay()
end)
