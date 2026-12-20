--!strict
-- Leonida Menu (PC) - controller reads for the menu and every section.
--
-- vise.input.pad_is_down / pad_just_pressed / pad_axis only work when VISE itself sees a controller
-- (XInput or SDL3). When VODKA reads a DualSense directly (LARP_DUALSENSE=1) VISE sees none, and every
-- feature driven by a button (Flying car, No clip, Superman, hotkeys ...) got no input (live 2026-12-20).
-- The functions here have the same names and meaning as VISE's and fall back to the controller helper:
-- plugins/wheel-input.asi reads the DualSense as raw HID next to the game and publishes its buttons
-- (layout 4+) and its sticks and triggers (layout 5+) in a memory block (layout: the plugin's lib.rs).
-- Optional: without the plugin these are exactly VISE's reads.

local P = {}

local ADDRS = { 0x057570000000, 0x057571000000, 0x057572000000 }
local MAGIC = 0x4C454857
local DEADZONE = 0.12

-- button name (upper case, Xbox or PlayStation) -> bit of the block's button word
local BIT: { [string]: number } = {
    DPAD_UP = 0x1, DPAD_DOWN = 0x2, DPAD_LEFT = 0x4, DPAD_RIGHT = 0x8,
    A = 0x10, CROSS = 0x10, B = 0x20, CIRCLE = 0x20, X = 0x40, SQUARE = 0x40, Y = 0x80, TRIANGLE = 0x80,
    LB = 0x100, L1 = 0x100, LEFT_SHOULDER = 0x100, RB = 0x200, R1 = 0x200, RIGHT_SHOULDER = 0x200,
    LT = 0x400, L2 = 0x400, LEFT_TRIGGER = 0x400, RT = 0x800, R2 = 0x800, RIGHT_TRIGGER = 0x800,
    BACK = 0x1000, VIEW = 0x1000, SELECT = 0x1000, SHARE = 0x1000, CREATE = 0x1000,
    START = 0x2000, OPTIONS = 0x2000, MENU = 0x2000,
    LS = 0x4000, L3 = 0x4000, LEFT_STICK = 0x4000, RS = 0x8000, R3 = 0x8000, RIGHT_STICK = 0x8000,
    GUIDE = 0x10000, PS = 0x10000, HOME = 0x10000, TOUCHPAD = 0x20000,
}
-- axis name -> index of the block's axis bytes (0-based from offset 80), sign, and whether it is a trigger
local AXIS: { [string]: { any } } = {
    LX = { 0, 1, false }, LY = { 1, -1, false }, RX = { 2, 1, false }, RY = { 3, -1, false },
    LT = { 4, 1, true }, L2 = { 4, 1, true }, RT = { 5, 1, true }, R2 = { 5, 1, true },
}

local st = {
    addr = nil :: number?,
    ver = 0,
    buttons = 0,
    axes = buffer.create(8),
    seq = -1,
    seen = -1.0,
    read_at = -1.0,
    scan_at = -10.0,
    said = false,
}
buffer.writeu32(st.axes, 0, 0x80808080)

local function now_s(): number
    local ok, ms = pcall(vise.perf.now_ms)
    if ok and type(ms) == "number" and ms >= 0 then
        return ms / 1000
    end
    return -1
end

-- The layout version of the block at a (0: no helper block there).
local function version_at(a: number): number
    local ok, b = pcall(vise.memory.read, a, 52)
    if not ok or b == nil or buffer.readu32(b, 0) ~= MAGIC then
        return 0
    end
    return buffer.readu32(b, 48)
end

local function read(a: number): boolean
    local ok, b = pcall(vise.memory.read, a, 88)
    if not ok or b == nil or buffer.readu32(b, 0) ~= MAGIC or buffer.readu32(b, 48) < 4 then
        return false
    end
    local seq = buffer.readu32(b, 64)
    if seq ~= st.seq then
        st.seq = seq
        st.seen = st.read_at
        st.buttons = buffer.readu32(b, 68)
        if st.ver >= 5 then
            buffer.copy(st.axes, 0, b, 80, 6)
        end
    end
    return true
end

-- True while the helper publishes fresh controller reports (the block is read at most every ~4 ms; the
-- newest helper is looked for every 5 s, so a helper loaded later is picked up).
function P.helper_live(): boolean
    local t = now_s()
    if t < 0 then
        return false
    end
    if t - st.read_at >= 0.004 then
        st.read_at = t
        if t - st.scan_at >= (if st.addr ~= nil then 5 else 2) then
            st.scan_at = t
            local best, best_ver = nil :: number?, 0
            for _, cand in ipairs(ADDRS) do
                local v = version_at(cand)
                if v >= 4 and v > best_ver then
                    best, best_ver = cand, v
                end
            end
            if best ~= st.addr then
                st.seq = -1
            end
            st.addr, st.ver = best, best_ver
            if best ~= nil and not st.said then
                st.said = true
                vise.log(string.format("leonida: controller helper found (layout %d): reading the DualSense directly", best_ver))
            end
        end
        local a = st.addr
        if a ~= nil and not read(a) then
            st.addr = nil
        end
    end
    return st.addr ~= nil and st.seq > 0 and t - st.seen < 0.5
end

-- True when VISE itself sees a controller.
function P.vise_connected(): boolean
    local ok, c = pcall(vise.input.pad_connected)
    return ok and c == true
end

-- True when a controller can be read at all (through VISE or through the helper).
function P.connected(): boolean
    return P.vise_connected() or P.helper_live()
end

-- vise.input.pad_is_down with the helper as a fallback.
function P.is_down(b: string): boolean
    local ok, d = pcall(vise.input.pad_is_down, b)
    if ok and d == true then
        return true
    end
    if P.vise_connected() or not P.helper_live() then
        return false
    end
    local bit = BIT[string.upper(b)]
    return bit ~= nil and bit32.band(st.buttons, bit) ~= 0
end

-- vise.input.pad_just_pressed with the helper as a fallback: true during the tick a button goes down
-- (every call within 8 ms of the press, so several readers in one tick all see it).
local edge: { [string]: { any } } = {}
function P.just_pressed(b: string): boolean
    local ok, d = pcall(vise.input.pad_just_pressed, b)
    if ok and d == true then
        return true
    end
    if P.vise_connected() or not P.helper_live() then
        return false
    end
    local key = string.upper(b)
    local bit = BIT[key]
    if bit == nil then
        return false
    end
    local down = bit32.band(st.buttons, bit) ~= 0
    local e = edge[key]
    if e == nil then
        e = { down, -1.0 }
        edge[key] = e
        return false
    end
    local t = now_s()
    if down and not e[1] then
        e[2] = t
    end
    e[1] = down
    return down and t - e[2] < 0.008
end

-- vise.input.pad_axis with the helper as a fallback: sticks -1..1 with the dead zone removed (up and
-- right positive), triggers 0..1.
function P.axis(a: string): number
    local ok, v = pcall(vise.input.pad_axis, a)
    if ok and type(v) == "number" and v == v and v ~= 0 then
        return v
    end
    if P.vise_connected() or not P.helper_live() or st.ver < 5 then
        return 0
    end
    local spec = AXIS[string.upper(a)]
    if spec == nil then
        return 0
    end
    local raw = buffer.readu8(st.axes, spec[1])
    if spec[3] then
        return raw / 255
    end
    local x = (raw - 128) / 127 * spec[2]
    local m = math.abs(x)
    if m < DEADZONE then
        return 0
    end
    return math.clamp((m - DEADZONE) / (1 - DEADZONE), 0, 1) * (if x < 0 then -1 else 1)
end

return P
