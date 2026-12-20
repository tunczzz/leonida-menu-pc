--!strict
-- Leonida Menu (PC) - input: menu actions from the controller and the keyboard, the
-- open/close combo, key repeat, blocking the game's own controls while the menu is
-- open, and raw key reads for text entry.
--
-- Sources (VISE 0.9.0, docs/luau-cookbook.md "Gamepad" and scripts/lib/ui_kit_input.luau):
--   * vise.input.pad_is_down(name): the controller through SDL3 (DualSense included) or
--     XInput; names "A","B","DPAD_UP",...,"RS" (= R3). No native call, any thread.
--   * vise.input.is_down(key): the keyboard while the game window has focus.
--   * PAD::IS_CONTROL_PRESSED: the game's own menu actions, read only when VISE sees no
--     pad (hash lists from scripts/lib/ui_kit_game.luau, VISE's UI kit).
-- Blocking: PAD::DISABLE_CONTROL_ACTION on pad 0, every tick while open, for the
-- gameplay actions VISE's UI kit switches off (ui_kit_game.luau BLOCK list) minus
-- walking, so the player can still walk with the left stick like on PS5.
--
-- The keyboard is read first: VODKA's keyboard-to-pad mapper (bindings.ini) also
-- presses pad buttons for keys (arrows = D-pad, Enter/Shift = A, Backspace/R = B),
-- so while a mapped key is held the pad is ignored and one key press is one action.

local I = {}

-- The keyboard key that opens / closes the menu. F9 is free on this setup: VISE Menu
-- uses Insert/F4, Protagonist Swap F2, VODKA F10 (and F5/F6/F8/[ ] in its mapper),
-- ViceHook Scroll Lock, Custom Radio F8/PgUp/PgDn/Home/End.
I.OPEN_KEY = "F9"
-- Controller combo, as on PS5: R3 + D-pad Right (R3 = "RS" in VISE's names).
-- { modifier, button }: while the modifier is held the menu ignores its own buttons,
-- so opening / closing never changes a value (PS5: "the D-pad button waits 0.1 s").
-- Protagonist Swap uses RB + D-pad Right: ours always needs R3, never RB.
I.OPEN_PAD = { "RS", "DPAD_RIGHT" }

-- up/down/left/right: D-pad / arrows; accept: A (Cross) / Enter; back: B (Circle) /
-- Backspace; alt: X (Square) / Space; lb, rb: LB / RB (L1 / R1) / Q, E.
local ACTIONS = { "up", "down", "left", "right", "accept", "back", "alt", "lb", "rb" }

local KEYS: { [string]: { string } } = {
    up = { "UP" },
    down = { "DOWN" },
    left = { "LEFT" },
    right = { "RIGHT" },
    accept = { "RETURN" },
    back = { "BACK" },
    alt = { "SPACE" },
    lb = { "Q" },
    rb = { "E" },
}

local PAD: { [string]: string } = {
    up = "DPAD_UP",
    down = "DPAD_DOWN",
    left = "DPAD_LEFT",
    right = "DPAD_RIGHT",
    accept = "A",
    back = "B",
    alt = "X",
    lb = "LB",
    rb = "RB",
}

-- Game menu actions (GAME_MENU_*, SCRIPT_PAD_*, FRONTEND_* families) from
-- scripts/lib/ui_kit_game.luau READ table, used only when no pad is seen by VISE.
local GAME_READ: { [string]: { number } } = {
    -- In a car (live 2026-12-19) the GAME_MENU up/down actions fire once the phone action is
    -- not disabled (see BLOCK); D-pad Right there also reads as headlight / context.
    up = { 0x911CB09E, 0x0DC15ADD, 0x6319DB71 },
    down = { 0x4403F97F, 0xB1DA5574, 0x05CA7C52 },
    left = { 0xAD7FCC5B, 0x1AF81D9E, 0xA65EBAB4 },
    right = { 0x65F9EC5B, 0x82A9B758, 0xDEB34313, 0xF1301666, 0xB73BCA77 },
    accept = { 0x43DBF61F, 0x37933367, 0xC7B5340A },
    back = { 0x308588E6, 0x22A3B800, 0x156F7119 },
    alt = { 0xFBD7B3E6, 0xA4DB0458, 0x6DB8C62F },
    lb = { 0xCBD5B26E, 0xE624C062, 0xE885EF16 },
    rb = { 0x110AD1D2, 0x91E9231C, 0x17BEC168 },
}

-- Gameplay actions switched off while the menu is open (ui_kit_game.luau BLOCK list,
-- without the two "move" actions).
local BLOCK: { number } = {
    0x0F39B3D4, -- radar mode
    0x972F8D1E, -- character wheel
    0xE8342FF2, -- multiplayer info
    0x580C4473, -- HUD special
    0xAC4BD4F1, -- wheel menu
    0xD9D0E1C0, -- jump
    0x8FFC75D6, -- sprint
    0xCEFD9220, -- enter vehicle
    0x07CE1E61, -- attack
    0xF84FA74F, -- aim
    0xB2F377E8, -- melee
    0xE30CD707, -- reload
    0xDE794E3E, -- cover
    0xDB096B85, -- duck
    0x06052D11, -- dive
    0x7DCA9C75, -- talk
    0xB73BCA77, -- context
    0xF19BE385, -- context secondary
    0x9469BE68, -- draw weapon
    0xCEE12B50, -- special ability
    0xD0842EDF, -- next weapon
    0xF78D7337, -- previous weapon
    0x7F8D09B8, -- next camera
    0xF63A17F9,
    0x26A18F47,
    0x09A92B8B, -- lock-on options
    0xF6BB7378,
    0x424BD2D2, -- interact
    0xFEFAB9B4, -- vehicle exit
    0x63A0D258, -- horn
    0x65D24C98, -- handbrake
    0x22E0F7E7,
    0x9785CE13, -- radio
    0x889A626F, -- vehicle weapon
    0x733901F3, -- weapon special (D-pad Up held opens a game menu, live 2026-12-20)
    0x50BA1A77, -- weapon special two
    0xC1989F95, -- quick use item (D-pad Right)
    0x73846677, -- detonate (D-pad Right)
    0xE6360A8E, -- pickup
    0x7ABC6A66, -- sniper zoom
    0xB5EEEFB7, -- melee block
    0xCDC4E4E9, -- skip cutscene (Cross)
    0x27D1C284, -- loot
    0xCF8A4ECA, -- reveal HUD (a D-pad Down tap flashes the health / status display, live 2026-12-20)
    0x7DBCD016, -- drop weapon (D-pad Down held)
    0x7A9093DE, -- cinematic slowmo (hold D-pad Down: the game's cinematic camera menu, live 2026-12-20)
    0xD3D76761, -- veh cin cam
    0x643B8F29, -- veh cinematic up only
    0x7D4F3EC3, -- veh cinematic down only
    0x92A0331C, -- veh cinematic ud
    0x299E7EC1, -- veh cinematic lr
}

-- Keys that VODKA's mapper turns into pad presses (bindings.ini); while one is held
-- the pad is not read, so a key never counts twice.
local MAPPED_KEYS = {
    "UP", "DOWN", "LEFT", "RIGHT", "RETURN", "BACK", "SHIFT", "R", "SPACE", "X", "E",
    "C", "TAB", "Q", "F", "V", "CTRL", "W", "A", "S", "D",
}

local REPEAT_FIRST = 0.38
local REPEAT_NEXT = 0.085
local REPEAT_FAST = 0.045
local FAST_AFTER = 1.6
local REPEATS = { up = true, down = true, left = true, right = true }
local KEY_GRACE = 0.3

local held_time: { [string]: number } = {}
local next_repeat: { [string]: number } = {}
local pressed: { [string]: boolean } = {}
local from_key: { [string]: boolean } = {}
local since_key = math.huge
local combo_was = false
I.device = "pad" -- "pad" or "keyboard": last used, for hints

local function key_down(k: string): boolean
    local ok, d = pcall(vise.input.is_down, k)
    return ok and d == true
end

local function pad_connected(): boolean
    local ok, c = pcall(vise.input.pad_connected)
    return ok and c == true
end

-- VODKA reads the DualSense itself (LARP_DUALSENSE=1), so VISE sees no XInput pad and
-- vise.input.pad_is_down is always false. Then the combo buttons are read from the
-- game's own control actions (live-traced 2026-12-19: D-pad Right fires the GAME_MENU
-- and FRONTEND right actions, R3 fires "look behind").
local GAME_PAD: { [string]: { number } } = {
    -- in a car D-pad Right fires headlight (0xF1301666) and context, not the menu-right actions
    DPAD_RIGHT = { 0x65F9EC5B, 0x82A9B758, 0xDEB34313, 0xF1301666, 0xB73BCA77 },
    DPAD_LEFT = { 0xAD7FCC5B, 0x1AF81D9E, 0xA65EBAB4 },
    DPAD_UP = { 0x911CB09E, 0x0DC15ADD, 0x6319DB71 },
    DPAD_DOWN = { 0x4403F97F, 0xB1DA5574, 0x05CA7C52 },
    RS = { 0x9959A6F0 },
    LB = { 0xCBD5B26E, 0xE624C062, 0xE885EF16 },
    RB = { 0x110AD1D2, 0x91E9231C, 0x17BEC168 },
    X = { 0xFBD7B3E6, 0xA4DB0458, 0x6DB8C62F },
    LT = { 0xF84FA74F },
}

-- Helper block: plugins/wheel-input.asi (0.4+) reads a DualSense as raw HID next to the
-- game and publishes its buttons in a memory block (layout: its lib.rs). With it the menu
-- reads the real buttons, so every game control (the phone too) can be switched off while
-- the menu is open. Optional: without the plugin nothing here is used.
local HELPER_ADDRS = { 0x057570000000, 0x057571000000, 0x057572000000 }
local HELPER_MAGIC = 0x4C454857
local HELPER_BIT: { [string]: number } = {
    DPAD_UP = 0x1, DPAD_DOWN = 0x2, DPAD_LEFT = 0x4, DPAD_RIGHT = 0x8,
    A = 0x10, B = 0x20, X = 0x40, Y = 0x80,
    LB = 0x100, RB = 0x200, LT = 0x400, RT = 0x800,
    BACK = 0x1000, START = 0x2000, LS = 0x4000, RS = 0x8000,
}
local helper = { addr = nil :: number?, buttons = 0, seq = -1, seen = -1.0, read_at = -1.0, scan_at = -10.0, said = false }

local function now_s(): number
    local ok, ms = pcall(vise.perf.now_ms)
    if ok and type(ms) == "number" and ms >= 0 then
        return ms / 1000
    end
    return -1
end

local function helper_read(a: number): boolean
    local ok, b = pcall(vise.memory.read, a, 80)
    if not ok or b == nil or buffer.readu32(b, 0) ~= HELPER_MAGIC or buffer.readu32(b, 48) < 4 then
        return false
    end
    local seq = buffer.readu32(b, 64)
    if seq ~= helper.seq then
        helper.seq = seq
        helper.seen = helper.read_at
        helper.buttons = buffer.readu32(b, 68)
    end
    return true
end

-- True while the helper publishes fresh DualSense reports (one read per ~4 ms at most).
local HELPER_ON = true
local function helper_live(): boolean
    if not HELPER_ON then
        return false
    end
    local t = now_s()
    if t < 0 then
        return false
    end
    if t - helper.read_at >= 0.004 then
        helper.read_at = t
        local a = helper.addr
        if a ~= nil then
            if not helper_read(a) then
                helper.addr = nil
            end
        elseif t - helper.scan_at >= 2 then
            helper.scan_at = t
            for _, cand in ipairs(HELPER_ADDRS) do
                if helper_read(cand) then
                    helper.addr = cand
                    if not helper.said then
                        helper.said = true
                        vise.log("leonida: controller helper found: reading the DualSense buttons directly")
                    end
                    break
                end
            end
        end
    end
    return helper.addr ~= nil and helper.seq > 0 and t - helper.seen < 0.5
end

local function pad_down(b: string): boolean
    local ok, d = pcall(vise.input.pad_is_down, b)
    if ok and d == true then
        return true
    end
    if pad_connected() then
        return false
    end
    if helper_live() then
        local bit = HELPER_BIT[b]
        return bit ~= nil and bit32.band(helper.buttons, bit) ~= 0
    end
    local list = GAME_PAD[b]
    if list == nil then
        return false
    end
    for _, h in ipairs(list) do
        local okn, r = pcall(vise.native.call, "PAD::IS_CONTROL_PRESSED", "i32,u32->b", 0, h)
        if okn and r == true then
            return true
        end
    end
    return false
end

local function game_down(action: string): boolean
    local list = GAME_READ[action]
    if list == nil then
        return false
    end
    for _, h in ipairs(list) do
        local ok, r = pcall(vise.native.call, "PAD::IS_CONTROL_PRESSED", "i32,u32->b", 0, h)
        if ok and r == true then
            return true
        end
    end
    return false
end

-- True while a key that VODKA maps to a pad button is held (or was, < 0.3 s ago).
function I.keyboard_busy(): boolean
    if since_key < KEY_GRACE then
        return true
    end
    for _, k in ipairs(MAPPED_KEYS) do
        if key_down(k) then
            return true
        end
    end
    return false
end

-- Reads every menu action once per tick. `use_game` = may call PAD natives (script
-- tick with natives available).
function I.poll(dt: number, use_game: boolean)
    table.clear(pressed)
    table.clear(from_key)
    since_key += dt
    local kb_busy = I.keyboard_busy()
    local have_pad = pad_connected() or helper_live()
    local any_key = false
    for _, action in ipairs(ACTIONS) do
        local down = false
        for _, k in ipairs(KEYS[action]) do
            if key_down(k) then
                down = true
                any_key = true
                from_key[action] = true
                I.device = "keyboard"
            end
        end
        if not down and not kb_busy then
            if have_pad then
                down = pad_down(PAD[action])
            elseif use_game then
                down = game_down(action)
            end
            if down then
                I.device = "pad"
            end
        end
        if down then
            local t = held_time[action]
            if t == nil then
                held_time[action] = 0
                pressed[action] = true
                next_repeat[action] = REPEAT_FIRST
            else
                t += dt
                held_time[action] = t
                if REPEATS[action] and t >= next_repeat[action] then
                    pressed[action] = true
                    next_repeat[action] = t + (if t > FAST_AFTER then REPEAT_FAST else REPEAT_NEXT)
                end
            end
        else
            held_time[action] = nil
            next_repeat[action] = nil
        end
    end
    if any_key then
        since_key = 0
    end
end

-- What is held now counts as already pressed (the menu that just opened must not see
-- the press that opened it; a closed text box must not hand its Enter to the menu).
function I.settle()
    table.clear(pressed)
    for action in pairs(held_time) do
        next_repeat[action] = math.huge
    end
end

function I.pressed(action: string): boolean
    return pressed[action] == true
end

-- Pressed this tick by the controller (not by a key): text boxes read keys themselves.
function I.pressed_pad(action: string): boolean
    return pressed[action] == true and from_key[action] ~= true
end

function I.held(action: string): boolean
    return held_time[action] ~= nil
end

-- Seconds an action has been held (0 when not held).
function I.held_for(action: string): number
    return held_time[action] or 0
end

function I.any_held(): boolean
    return next(held_time) ~= nil
end

-- Rising edge of the open/close combo (F9, or R3 + D-pad Right).
function I.combo(): boolean
    local down = key_down(I.OPEN_KEY)
    if down then
        I.device = "keyboard"
    else
        local all = #I.OPEN_PAD > 0
        for _, b in ipairs(I.OPEN_PAD) do
            if not pad_down(b) then
                all = false
                break
            end
        end
        if all then
            down = true
            I.device = "pad"
        end
    end
    local rising = down and not combo_was
    combo_was = down
    return rising
end

-- True while the combo's modifier (R3 by default) is held on the pad.
function I.combo_mod_held(): boolean
    local m = I.OPEN_PAD[1]
    return m ~= nil and pad_down(m)
end

-- Changes the controller combo: modifier first ("RS", "RB", "RT", "X"), then the
-- button ("DPAD_RIGHT", "DPAD_LEFT", "DPAD_UP", "DPAD_DOWN", "LB", "LT").
function I.set_open_pad(modifier: string, button: string)
    I.OPEN_PAD = { modifier, button }
end

-- The controller combo as PS5 button names ("R3 + D-pad Right"), for notices and About.
local PAD_NAME: { [string]: string } = {
    RS = "R3", RB = "R1", RT = "R2", X = "Square", LB = "L1", LT = "L2",
    DPAD_RIGHT = "D-pad Right", DPAD_LEFT = "D-pad Left", DPAD_UP = "D-pad Up", DPAD_DOWN = "D-pad Down",
}
function I.open_pad_text(): string
    local parts = {}
    for _, b in ipairs(I.OPEN_PAD) do
        table.insert(parts, PAD_NAME[b] or tostring(b))
    end
    return table.concat(parts, " + ")
end

-- True while any button of the combo is still held (after a close).
function I.combo_held(): boolean
    if key_down(I.OPEN_KEY) then
        return true
    end
    for _, b in ipairs(I.OPEN_PAD) do
        if pad_down(b) then
            return true
        end
    end
    return false
end

-- Switches the game's own use of the menu buttons off for this frame (pad 0).
-- Script tick only. Call every tick while the menu is open.
-- Actions the menu itself has to read when VISE sees no pad (VODKA reading a DualSense
-- directly): disabling phone stops the GAME_MENU up/down actions in a car, look behind is
-- R3, headlight is D-pad Right in a car, lock-on is D-pad Down in a car (live 2026-12-19).
-- With a pad VISE can read, or on the keyboard, the menu reads the buttons / keys itself,
-- so these are switched off too and the game does not react behind the menu.
local BLOCK_SHARED: { number } = {
    0x4CF871D0, -- phone
    0x9959A6F0, -- look behind
    0xF1301666, -- vehicle headlight
    0xF8982F00, -- lock-on
}

-- Full block: BLOCK_SHARED plus every game menu / D-pad action the menu would otherwise read
-- (GAME_READ, GAME_PAD), so a held D-pad or a press does nothing in the game behind the menu.
local BLOCK_FULL: { number } = {}
do
    local seen: { [number]: boolean } = {}
    local function add(h: number)
        if not seen[h] then
            seen[h] = true
            table.insert(BLOCK_FULL, h)
        end
    end
    for _, h in ipairs(BLOCK) do
        seen[h] = true
    end
    for _, h in ipairs(BLOCK_SHARED) do
        add(h)
    end
    for _, list in pairs(GAME_READ) do
        for _, h in ipairs(list) do
            add(h)
        end
    end
    for _, list in pairs(GAME_PAD) do
        for _, h in ipairs(list) do
            add(h)
        end
    end
end

-- FRONTEND up, down, left, right, accept, cancel, X, LB, RB
local EXCLUSIVE: { number } = { 0x6319DB71, 0x05CA7C52, 0xA65EBAB4, 0xDEB34313, 0xC7B5340A, 0x156F7119, 0x6DB8C62F, 0xE885EF16, 0x17BEC168 }
local EXCLUSIVE_SET: { [number]: boolean } = {}
for _, h in ipairs(EXCLUSIVE) do
    EXCLUSIVE_SET[h] = true
end

function I.block_game()
    for _, h in ipairs(BLOCK) do
        pcall(vise.native.call, "PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, h, false)
    end
    if pad_connected() or helper_live() or I.device == "keyboard" then
        for _, h in ipairs(BLOCK_FULL) do
            if not EXCLUSIVE_SET[h] then
                pcall(vise.native.call, "PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, h, false)
            end
        end
        -- the FRONTEND actions of the menu's buttons are made exclusive: whatever else the game
        -- has on the same button (hold D-pad Up = a phone app shortcut, ...) is ignored this frame
        for _, h in ipairs(EXCLUSIVE) do
            pcall(vise.native.call, "PAD::SET_INPUT_EXCLUSIVE", "i32,u32->", 0, h)
        end
    end
end

----------------------------------------------------------------------------- text entry

local TYPE_KEYS = {
    "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P", "Q", "R",
    "S", "T", "U", "V", "W", "X", "Y", "Z", "0", "1", "2", "3", "4", "5", "6", "7", "8", "9",
    "SPACE", "MINUS", "PERIOD", "COMMA",
    "NUMPAD0", "NUMPAD1", "NUMPAD2", "NUMPAD3", "NUMPAD4", "NUMPAD5", "NUMPAD6", "NUMPAD7",
    "NUMPAD8", "NUMPAD9",
}
local TYPE_CHAR: { [string]: string } = {
    SPACE = " ", MINUS = "-", PERIOD = ".", COMMA = ",",
    NUMPAD0 = "0", NUMPAD1 = "1", NUMPAD2 = "2", NUMPAD3 = "3", NUMPAD4 = "4",
    NUMPAD5 = "5", NUMPAD6 = "6", NUMPAD7 = "7", NUMPAD8 = "8", NUMPAD9 = "9",
}
local SHIFTED: { [string]: string } = { MINUS = "_" }

local text_prev: { [string]: boolean } = {}

-- Keyboard typing for a text box, once per tick: returns the characters typed this
-- tick ("" when none), and whether Backspace / Enter went down this tick.
function I.read_typing(): (string, boolean, boolean)
    local out = ""
    local shift = key_down("SHIFT")
    for _, k in ipairs(TYPE_KEYS) do
        local d = key_down(k)
        if d and not text_prev[k] then
            local ch = TYPE_CHAR[k]
            if shift and SHIFTED[k] ~= nil then
                ch = SHIFTED[k]
            end
            if ch == nil then
                ch = if shift then k else string.lower(k)
            end
            out ..= ch
            since_key = 0
            I.device = "keyboard"
        end
        text_prev[k] = d
    end
    local bk = key_down("BACK")
    local back = bk and not text_prev.BACK
    text_prev.BACK = bk
    local en = key_down("RETURN")
    local enter = en and not text_prev.RETURN
    text_prev.RETURN = en
    if back or enter then
        since_key = 0
        I.device = "keyboard"
    end
    return out, back, enter
end

-- Takes what is held now as already seen by read_typing.
function I.settle_typing()
    for _, k in ipairs(TYPE_KEYS) do
        text_prev[k] = key_down(k)
    end
    text_prev.BACK = key_down("BACK")
    text_prev.RETURN = key_down("RETURN")
end

-- Button names for hints, for the device used last.
function I.name(action: string): string
    if I.device == "keyboard" then
        local k = {
            accept = "Enter", back = "Backspace", up = "Up", down = "Down", left = "Left",
            right = "Right", alt = "Space", lb = "Q", rb = "E", open = I.OPEN_KEY,
        }
        return k[action] or action
    end
    local p = {
        accept = "Cross", back = "Circle", up = "Up", down = "Down", left = "Left",
        right = "Right", alt = "Square", lb = "L1", rb = "R1", open = "R3 + Right",
    }
    return p[action] or action
end

return I
