-- Leonida Menu (PC) - section "self", shared helpers and state.
--
-- Required by self.luau and the self_*.luau page modules (VISE caches modules per script VM,
-- so every module sees the same table). No natives at load time: C.L is set by self.luau's
-- init, and every helper below is only called from the script tick or a job.
--
-- Native sources: see the header of self.luau (VISE 0.9.0 scripts and VISE Menu source,
-- Kerosene src/player.cpp / src/game.cpp, the project's proven calls in fun_lib.luau).

local PADX = require("leonida/pad") -- controller reads with the helper fallback
local C = {}

C.L = nil :: any

-- 16 zero bytes: an empty entity handle for "h" arguments that take "no entity".
C.NOH = string.rep("\0", 16)
C.ROT_ORDER_ZYX = 2
C.GRAVITY = 9.81

-- Story character keys (joaat32), as the PS5 menu and VISE / Kerosene use them.
C.KEY_LUCIA = 0x2FE5AF54 -- joaat("lucia"): temperament (criminal profile) key
C.KEY_JASON = 0x257E5BAC -- joaat("jason")
C.PERSCHAR_LUCIA = 0xD058819F -- joaat("player_lucia")
C.PERSCHAR_JASON = 0x072B3FF4 -- joaat("player_jason")

-- Money buckets for VISE::_ADD_CASH (luau-cookbook.md "Money").
C.WALLET = 0x96F2DE61 -- PATHSET_PLAYER_CURRENCY
C.BANK = 0x545AA73A -- PATHSET_PLAYER_CURRENCY_BANK

-- ENTITY::SET_ENTITY_PROOFS bits (VISE Menu trainer.cpp kProof*).
C.PROOF_FIRE = 0x02

-- Blip style and colours (fun_lib.luau, VISE Menu natives.hpp blip_const).
C.BLIP_STYLE = 0x85C4987B
C.COLOR_RED = 0x333FC632

-- Shared run-time state of the section (one table for every module).
C.st = {
    last = {}, -- throttle clocks
    proofs = {}, -- reason -> proof bits wanted by a toggle (burn mode, ghost rider ...)
    proofs_applied = 0,
    proofs_ped = nil,
    invinc = {}, -- reason -> true: something of this section holds the player invincible
} :: any

-- Rows other modules read (filled by the page builders).
C.rows = {} :: any

----------------------------------------------------------------------------- small helpers

function C.now(): number
    return C.L.time()
end

-- True at most once every `secs` seconds for `key`.
function C.every(key: string, secs: number): boolean
    local t = C.now()
    local last = C.st.last[key]
    if last == nil or t - last >= secs or t < last then
        C.st.last[key] = t
        return true
    end
    return false
end

function C.clamp(v: number, lo: number, hi: number): number
    if v < lo then
        return lo
    elseif v > hi then
        return hi
    end
    return v
end

function C.finite(v: any): boolean
    return type(v) == "number" and v == v and v > -1e9 and v < 1e9
end

function C.commas(n: number): string
    local s = tostring(math.floor(math.abs(n)))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    if string.sub(out, 1, 1) == "," then
        out = string.sub(out, 2)
    end
    return (if n < 0 then "-$" else "$") .. out
end

function C.notice(text: string)
    C.L.notify(text)
end

function C.on(row: any): boolean
    return row ~= nil and row.value == true
end

function C.val(row: any, default: any): any
    if row == nil then
        return default
    end
    return row.value
end

-- The player's ped read straight from the game (not the per-tick cache).
function C.fresh_ped(): string?
    local ok, ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if ok and C.L.handle_ok(ped) then
        return ped
    end
    return nil
end

-- "lo:hi" hex of a 16-byte handle, for the log.
function C.hex_handle(h: string): string
    if type(h) ~= "string" or #h ~= 16 then
        return "?"
    end
    local parts = {}
    for i = 16, 1, -1 do
        table.insert(parts, string.format("%02x", string.byte(h, i)))
        if i == 9 then
            table.insert(parts, ":")
        end
    end
    return table.concat(parts)
end

-- The player's ped and, while you possess someone, your hidden story character too.
function C.peds_to_reset(): { string }
    local L = C.L
    local out = {}
    local ped = L.ped()
    if ped ~= nil then
        table.insert(out, ped)
    end
    local ps = C.st.possess
    if ps ~= nil and ps.orig ~= ped and L.exists(ps.orig) then
        table.insert(out, ps.orig)
    end
    return out
end

function C.player_idx(): number
    return C.L.player_index() or 0
end

function C.in_vehicle(ped: string): boolean
    local ok, yes = pcall(vise.native.call, "PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false)
    return ok and yes == true
end

function C.is_dead(ent: string): boolean
    local ok, dead = pcall(vise.native.call, "ENTITY::IS_ENTITY_DEAD", "h->b", ent)
    return ok and dead == true
end

function C.on_foot(ped: string): boolean
    local ok, foot = pcall(vise.native.call, "PED::IS_PED_ON_FOOT", "h->b", ped)
    return ok and foot == true
end

function C.in_air(ped: string): boolean
    local oka, air = pcall(vise.native.call, "ENTITY::IS_ENTITY_IN_AIR", "h->b", ped)
    if oka and air == true then
        return true
    end
    local okf, falling = pcall(vise.native.call, "PED::IS_PED_FALLING", "h->b", ped)
    return okf and falling == true
end

function C.in_water(ent: string): boolean
    local ok, w = pcall(vise.native.call, "ENTITY::IS_ENTITY_IN_WATER", "h->b", ent)
    return ok and w == true
end

function C.swimming(ped: string): boolean
    local ok, s = pcall(vise.native.call, "PED::IS_PED_SWIMMING", "h->b", ped)
    return ok and s == true
end

function C.coords(ent: string): (number?, number?, number?)
    local ok, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", ent, true)
    if ok and C.finite(x) and C.finite(y) and C.finite(z) then
        return x, y, z
    end
    return nil, nil, nil
end

-- World-space velocity (ENTITY::GET_ENTITY_SPEED_VECTOR, audited "h,b->v3", false = world).
function C.velocity(ent: string): (number, number, number)
    local ok, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_SPEED_VECTOR", "h,b->v3", ent, false)
    if ok and C.finite(x) and C.finite(y) and C.finite(z) then
        return x, y, z
    end
    return 0, 0, 0
end

function C.set_velocity(ent: string, x: number, y: number, z: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VELOCITY", "h,v3->", ent, x, y, z)
end

-- World-direction push (Kerosene src/player.cpp super jump: type 1, world directions).
function C.push_world(ent: string, fx: number, fy: number, fz: number)
    pcall(
        vise.native.call,
        "ENTITY::APPLY_FORCE_TO_ENTITY",
        "h,i32,v3,v3,i32,b,b,b,b,b->",
        ent,
        1,
        fx,
        fy,
        fz,
        0.0,
        0.0,
        0.0,
        0,
        false,
        true,
        true,
        false,
        true
    )
end

function C.teleport(ent: string, x: number, y: number, z: number)
    -- Kerosene game::teleport: SET_ENTITY_COORDS(e, p, FALSE, FALSE, FALSE, FALSE, -1.0f)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COORDS", "h,v3,b,b,b,b,f32->", ent, x, y, z, false, false, false, false, -1.0)
end

function C.gravity(ent: string, on: boolean)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HAS_GRAVITY", "h,b->", ent, on)
end

function C.freeze(ent: string, on: boolean)
    pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", ent, on)
end

function C.visible(ent: string, on: boolean)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", ent, on)
end

-- Gameplay camera rotation (radians on 1.0.2.1): pitch, yaw.
function C.cam_rot(): (number, number)
    local ok, rx, _, rz = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", C.ROT_ORDER_ZYX)
    local pitch = if ok and C.finite(rx) then rx else 0
    local yaw = if ok and C.finite(rz) then rz else 0
    return pitch, yaw
end

-- Unit vector the camera looks along.
function C.cam_dir(): (number, number, number)
    local pitch, yaw = C.cam_rot()
    local cp = math.cos(pitch)
    return -math.sin(yaw) * cp, math.cos(yaw) * cp, math.sin(pitch)
end

-- Finds a row of a page by its English label (shared variables with other sections).
function C.find_row(page_id: string, label: string, kind: string): any
    local L = C.L
    local p = L.get_page(page_id)
    if p == nil then
        return nil
    end
    for _, r in ipairs(p:rows_list()) do
        if r.kind == kind and L.row_label(r) == label then
            return r
        end
    end
    return nil
end

function C.mirror(page_id: string, label: string, kind: string, value: any)
    local r = C.find_row(page_id, label, kind)
    if r ~= nil then
        C.L.set(r, value)
    end
end

----------------------------------------------------------------------------- input (menu closed only)

function C.key_down(k: string): boolean
    local ok, d = pcall(vise.input.is_down, k)
    return ok and d == true
end

function C.key_pressed(k: string): boolean
    local ok, d = pcall(vise.input.just_pressed, k)
    return ok and d == true
end

function C.pad_down(b: string): boolean
    local ok, d = pcall(PADX.is_down, b)
    return ok and d == true
end

function C.pad_pressed(b: string): boolean
    local ok, d = pcall(PADX.just_pressed, b)
    return ok and d == true
end

function C.pad_axis(a: string): number
    local ok, v = pcall(PADX.axis, a)
    if ok and type(v) == "number" then
        return v
    end
    return 0
end

-- True while a text box of the menu is open. (It used to ask input.keyboard_busy, which is true while any
-- key VODKA maps to the pad is held: W, A, S, D, E, Q, Shift ... so holding a flight key switched the
-- keyboard flight off, live 2026-12-20.)
function C.typing(): boolean
    local ok, busy = pcall(C.L.typing)
    return ok and busy == true
end

-- Movement input for flights: forward, side, up (-1..1) and fast. Keyboard (W/A/S/D, E/Q,
-- Shift) wins over the pad, because VODKA's mapper also turns these keys into pad presses.
-- Nothing while the menu is open (its buttons must not fly you around).
function C.fly_input(): (number, number, number, boolean)
    if C.L.is_open() or C.typing() then
        return 0, 0, 0, false
    end
    local kw, ks, ka, kd = C.key_down("W"), C.key_down("S"), C.key_down("A"), C.key_down("D")
    local ke, kq, kshift = C.key_down("E"), C.key_down("Q"), C.key_down("SHIFT")
    if kw or ks or ka or kd or ke or kq or kshift then
        return (if kw then 1 else 0) - (if ks then 1 else 0),
            (if kd then 1 else 0) - (if ka then 1 else 0),
            (if ke then 1 else 0) - (if kq then 1 else 0),
            kshift
    end
    local ly, lx = C.pad_axis("LY"), C.pad_axis("LX")
    local fwd = if math.abs(ly) > 0.15 then ly else 0
    local side = if math.abs(lx) > 0.15 then lx else 0
    local up = (if C.pad_down("RB") then 1 else 0) - (if C.pad_down("LB") then 1 else 0)
    return C.clamp(fwd, -1, 1), C.clamp(side, -1, 1), up, C.pad_down("LS")
end

----------------------------------------------------------------------------- health / armour

function C.max_health(ped: string): number?
    local ok, mx = pcall(vise.native.call, "ENTITY::GET_ENTITY_MAX_HEALTH", "h->i32", ped)
    if ok and type(mx) == "number" and mx > 0 then
        return mx
    end
    local ok2, m2 = pcall(vise.native.call, "PED::GET_PED_MAX_HEALTH", "h->i32", ped)
    if ok2 and type(m2) == "number" and m2 > 0 then
        return m2
    end
    return nil
end

function C.health(ped: string): number?
    local ok, hp = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEALTH", "h->i32", ped)
    if ok and type(hp) == "number" then
        return hp
    end
    return nil
end

function C.set_health(ped: string, hp: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HEALTH", "h,i32,h,b,b->", ped, math.floor(hp), C.NOH, false, false)
end

function C.top_up_health(ped: string)
    local mx = C.max_health(ped)
    local hp = C.health(ped)
    if mx ~= nil and hp ~= nil and hp > 0 and hp < mx then
        C.set_health(ped, mx)
    end
end

-- The six per-ped vitals {current, max}; 1 is the armour, which has a max only with a vest
-- on (Kerosene src/player.cpp fillVitals; VISE natives.hpp GET_PED_MAX_ARMOUR_BODY_PART).
function C.vital_max(ped: string, i: number): number
    local ok, mx = pcall(vise.native.call, "PED::_GET_PED_MAX_ARMOUR_ON_BODY_PART", "h,i32->f32", ped, i)
    if ok and C.finite(mx) and mx > 0 and mx < 100000 then
        return mx
    end
    return 0
end

function C.fill_vital(ped: string, i: number): boolean
    local mx = C.vital_max(ped, i)
    if mx > 0 then
        pcall(vise.native.call, "PED::_SET_PED_ARMOUR_ZONE_HEALTH", "h,f32,i32->", ped, mx, i)
        return true
    end
    return false
end

function C.refill_armour(ped: string): boolean
    C.L.log("cons armour: refill only")
    return C.fill_vital(ped, 1)
end

function C.full_heal(ped: string)
    local mx = C.max_health(ped)
    if mx ~= nil then
        C.set_health(ped, mx)
    end
    for i = 0, 5 do
        C.fill_vital(ped, i)
    end
end

----------------------------------------------------------------------------- god mode / proofs / ragdoll

function C.god_on(): boolean
    return C.on(C.rows.god)
end

function C.set_invincible(ped: string, on: boolean)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", ped, on)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_CAN_BE_DAMAGED", "h,b->", ped, not on)
end

-- Something of this section keeps the player invincible (God mode, Hulk, a flight's
-- landing protection): switching one of them off must not take it away from the others.
function C.hold_invincible(reason: string, on: boolean)
    C.st.invinc[reason] = if on then true else nil
end

function C.wants_invincible(): boolean
    if C.god_on() then
        return true
    end
    return next(C.st.invinc) ~= nil
end

-- Your own character while you possess someone (hidden, frozen, collision off, invincible
-- until Return to my character): releases of a jump / flight / freeze / walls / no clip that
-- started on it before the possess must leave it as hide_ped set it.
function C.hidden_orig(p: string?): boolean
    local ps = C.st.possess
    return p ~= nil and ps ~= nil and p == ps.orig
end

-- Called after a holder let go: invincibility goes only if nobody wants it any more.
function C.release_invincible(ped: string?)
    if C.hidden_orig(ped) then
        return
    end
    if ped ~= nil and not C.wants_invincible() and C.st.jump == nil and C.st.noclip == nil then
        C.set_invincible(ped, false)
    end
end

-- Proof bits (fire proof) wanted by several toggles: the union is applied.
function C.want_proofs(reason: string, bits: number)
    if bits == 0 then
        C.st.proofs[reason] = nil
    else
        C.st.proofs[reason] = bits
    end
    C.apply_proofs(true)
end

function C.apply_proofs(force: boolean)
    local L = C.L
    local ped = L.ped()
    local mask = 0
    for _, b in pairs(C.st.proofs) do
        mask = bit32.bor(mask, b)
    end
    local old = C.st.proofs_ped
    if old ~= nil and old ~= ped and L.exists(old) and C.st.proofs_applied ~= 0 then
        pcall(vise.native.call, "ENTITY::SET_ENTITY_PROOFS", "h,u32,b->", old, 0, false)
    end
    if ped == nil then
        return
    end
    if force or old ~= ped or mask ~= C.st.proofs_applied then
        pcall(vise.native.call, "ENTITY::SET_ENTITY_PROOFS", "h,u32,b->", ped, mask, false)
        C.st.proofs_applied = mask
        C.st.proofs_ped = ped
    end
end

-- Kerosene src/player.cpp holdUp / letGo: 0x3FFFF minus bit 12.
C.RAGDOLL_BLOCK = 0x3FFFF - 0x1000

function C.hold_up(ped: string)
    -- remembered so the section's unload hands ragdoll back even when a list (Walk on,
    -- Multi jump) or an interrupted job still held it
    C.st.held_up = true
    pcall(vise.native.call, "PED::SET_PED_CAN_RAGDOLL", "h,b->", ped, false)
    pcall(vise.native.call, "PED::SET_PED_CAN_RAGDOLL_FROM_PLAYER_IMPACT", "h,b->", ped, false)
    pcall(vise.native.call, "PED::SET_RAGDOLL_BLOCKING_FLAGS", "h,i32->", ped, C.RAGDOLL_BLOCK)
end

function C.let_go(ped: string)
    pcall(vise.native.call, "PED::SET_PED_CAN_RAGDOLL", "h,b->", ped, true)
    pcall(vise.native.call, "PED::SET_PED_CAN_RAGDOLL_FROM_PLAYER_IMPACT", "h,b->", ped, true)
    pcall(vise.native.call, "PED::CLEAR_RAGDOLL_BLOCKING_FLAGS", "h,u32->", ped, C.RAGDOLL_BLOCK)
end

function C.no_ragdoll_on(): boolean
    return C.on(C.rows.no_ragdoll)
end

-- Ragdoll back only when nothing of the section still holds the ped up.
function C.maybe_let_go(ped: string?)
    if ped == nil or not C.L.exists(ped) then
        return
    end
    if C.no_ragdoll_on() or C.st.jump ~= nil or C.st.flying ~= nil then
        return
    end
    C.let_go(ped)
end

-- After a flight or a slam: a few seconds of invincibility so the landing does not hurt.
-- Runs on the section tick (no VISE timer: the 64 timers are shared by every section).
function C.land_protect(ped: string, secs: number)
    C.set_invincible(ped, true)
    C.hold_invincible("landing", true)
    C.st.land_until = C.now() + secs
    C.st.land_ped = ped
end

function C.land_tick()
    local u = C.st.land_until
    if u ~= nil and C.now() >= u then
        C.st.land_until = nil
        C.hold_invincible("landing", false)
        local p = C.st.land_ped
        C.st.land_ped = nil
        local hidden = C.st.possess ~= nil and p == C.st.possess.orig
        if p ~= nil and C.L.exists(p) and not hidden then
            C.release_invincible(p)
        end
    end
end

-- Breath: the first holder switches infinite breath on, the last one off (Infinite breath,
-- Walk underwater, Sink in water).
function C.hold_breath(reason: string, on: boolean)
    local L = C.L
    C.st.breath = C.st.breath or {}
    local before = next(C.st.breath) ~= nil
    C.st.breath[reason] = if on then true else nil
    local after = next(C.st.breath) ~= nil
    if after and not before then
        pcall(vise.native.call, "PLAYER::_PLAYER_SET_INFINITE_BREATH", "i32,b->", C.player_idx(), true)
        local ped = L.ped()
        if ped ~= nil then
            -- PCF_DrownsInWater (211): false = never drown (VISE Menu "Never Drown")
            pcall(vise.native.call, "PED::SET_PED_CONFIG_FLAG", "h,i32,b->", ped, 211, false)
        end
    elseif before and not after then
        pcall(vise.native.call, "PLAYER::_PLAYER_SET_INFINITE_BREATH", "i32,b->", C.player_idx(), false)
        for _, p in ipairs(C.peds_to_reset()) do
            pcall(vise.native.call, "PED::SET_PED_CONFIG_FLAG", "h,i32,b->", p, 211, true)
        end
    end
end

function C.breath_tick()
    if C.st.breath == nil or next(C.st.breath) == nil then
        return
    end
    local L = C.L
    if L.ped_changed() then
        local ped = L.ped()
        if ped ~= nil then
            pcall(vise.native.call, "PED::SET_PED_CONFIG_FLAG", "h,i32,b->", ped, 211, false)
            pcall(vise.native.call, "PLAYER::_PLAYER_SET_INFINITE_BREATH", "i32,b->", C.player_idx(), true)
        end
    end
    if C.every("breath", 0.25) then
        -- VISE Menu infinite breath: REFILL_BREATH(false, 100) every 0.25 s
        pcall(vise.native.call, "PLAYER::_PLAYER_SET_BREATH_PERCENT_REMAINING", "b,f32->", false, 100.0)
    end
end

----------------------------------------------------------------------------- police (Wanted Level Menu, Incognito mode)

function C.police_ignore(ped: string, on: boolean)
    pcall(vise.native.call, "PLAYER::SET_POLICE_IGNORE_PLAYER", "h,b->", ped, on)
    pcall(vise.native.call, "LAW::_SET_ALL_POLICE_IGNORE_PED", "h,b->", ped, on)
end

function C.crimes_no_stars(ped: string, on: boolean)
    pcall(vise.native.call, "LAW::_SET_ALL_PEDS_IGNORE_PED_CRIMES", "h,b->", ped, on)
    pcall(vise.native.call, "LAW::_SUPPRESS_WITNESS_REPORTS_FOR_PED", "h,b->", ped, on)
end

function C.wanted_ignored(ped: string, on: boolean)
    pcall(vise.native.call, "LAW::_SET_WANTED_ACTION_IGNORED_FOR_PED", "h,b->", ped, on)
end

function C.wanted_level(ped: string): number
    local ok, lv = pcall(vise.native.call, "PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", ped)
    if ok and type(lv) == "number" then
        return lv
    end
    return 0
end

----------------------------------------------------------------------------- nearby entities

-- GET_PED_NEARBY_PEDS / _VEHICLES write a pointer to the game's own managed array into the
-- first cell of the buffer (Kerosene src/game.cpp scanManaged, VISE scarlett_runtime.cpp
-- scan_managed_entity_array). Read with the checked vise.memory.read.
local function read_managed(out: buffer, cap: number): { string }
    local L = C.L
    local res = {}
    local lo = buffer.readu32(out, 0)
    local hi = buffer.readu32(out, 4)
    local addr = hi * 4294967296 + lo
    if addr < 65536 then
        return res
    end
    local okh, hdr = pcall(vise.memory.read, addr, 48)
    if not okh or hdr == nil then
        return res
    end
    local n08 = buffer.readu32(hdr, 8)
    local count = buffer.readu32(hdr, 16)
    local count_hi = buffer.readu32(hdr, 20)
    if count == 16 and n08 <= 64 then
        count = n08
    end
    if count_hi ~= 0 or count <= 0 or count > 512 then
        return res
    end
    count = math.min(count, cap, 256)
    local okd, data = pcall(vise.memory.read, addr + 40, count * 16)
    if not okd or data == nil then
        return res
    end
    for i = 0, count - 1 do
        local h = buffer.readstring(data, i * 16, 16)
        if L.handle_ok(h) then
            table.insert(res, h)
        end
    end
    return res
end

function C.nearby_peds(ped: string, cap: number): { string }
    local out = buffer.create(64)
    local ok = pcall(vise.native.call, "PED::GET_PED_NEARBY_PEDS", "h,buf,i32->", ped, out, -1)
    if not ok then
        return {}
    end
    return read_managed(out, cap)
end

function C.nearby_vehicles(ped: string, cap: number): { string }
    local out = buffer.create(64)
    local ok = pcall(vise.native.call, "PED::GET_PED_NEARBY_VEHICLES", "h,buf->", ped, out)
    if not ok then
        return {}
    end
    return read_managed(out, cap)
end

function C.is_story_ped(p: string): boolean
    local ok, pc = pcall(vise.native.call, "PERSCHAR::_GET_PERSCHAR_INDEX_FROM_PED_INDEX", "h->h", p)
    if ok and C.L.handle_ok(pc) then
        local okh, info = pcall(vise.native.call, "PERSCHAR::_GET_PERSCHAR_INFO_HASH", "h->u32", pc)
        if okh and type(info) == "number" and info ~= 0 then
            return true
        end
    end
    return false
end

-- Bodyguards of the fun section (never pushed, killed or deleted by self rows).
function C.friends(): { [string]: boolean }
    local L = C.L
    local out = {}
    for _, g in ipairs(L.tracked("fun.guard")) do
        out[g] = true
    end
    local fun = L.fun
    if type(fun) == "table" and type(fun.bodyguards) == "function" then
        local ok, list = pcall(fun.bodyguards)
        if ok and type(list) == "table" then
            for _, g in ipairs(list) do
                out[g] = true
            end
        end
    end
    return out
end

function C.model_of(ent: string): string?
    local ok, m = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", ent)
    if ok and type(m) == "string" then
        return string.lower(m)
    end
    return nil
end

----------------------------------------------------------------------------- explosions, blips, lights

-- FIRE::ADD_EXPLOSION: 7 cells (packed Vec3, tag, damage scale, audible, invisible, shake).
function C.explode(x: number, y: number, z: number, tag: number, scale: number, audible: boolean, invisible: boolean, shake: number)
    pcall(vise.native.call, "FIRE::ADD_EXPLOSION", "v3,i32,f32,b,b,f32->", x, y, z, tag, scale, audible, invisible, shake)
end

function C.add_blip(e: string, colour: number): number?
    local ok, id = pcall(vise.native.call, "MAP::BLIP_ADD_FOR_ENTITY", "u32,h,u32,i32,v3,b->i32", C.BLIP_STYLE, e, 0, 0, 0, 0, 0, false)
    if not ok or type(id) ~= "number" or id == 0 then
        return nil
    end
    pcall(vise.native.call, "MAP::_BLIP_OVERRIDE_COLOUR", "i32,b,u32->b", id, true, colour)
    return id
end

function C.blip_colour(id: number, colour: number)
    pcall(vise.native.call, "MAP::_BLIP_OVERRIDE_COLOUR", "i32,b,u32->b", id, true, colour)
end

function C.remove_blip(id: number?)
    if type(id) ~= "number" or id == 0 then
        return
    end
    local b = buffer.create(4)
    buffer.writei32(b, 0, id)
    pcall(vise.native.call, "MAP::REMOVE_BLIP", "buf->", b)
end

function C.light(x: number, y: number, z: number, r: number, g: number, b: number, range: number, intensity: number)
    pcall(vise.native.call, "GRAPHICS::DRAW_LIGHT_WITH_RANGE", "v3,i32,i32,i32,f32,f32->", x, y, z, r, g, b, range, intensity)
end

-- Out-pointer buffers are 16 bytes (as world.luau / fun_lib.luau): some 1.0.2.1 natives store
-- a whole aligned vector through their f32* (VISE natives.hpp AlignedVec3 note).
local WATER_BUF = buffer.create(16)
local GZ_BUF = buffer.create(16)
local GN_BUF = buffer.create(16)

-- Water surface height at a point (nil: no water there).
function C.water_height(x: number, y: number, z: number): number?
    buffer.fill(WATER_BUF, 0, 0)
    local ok, found = pcall(vise.native.call, "WATER::GET_WATER_HEIGHT_NO_WAVES", "v3,buf->b", x, y, z, WATER_BUF)
    if ok and found == true then
        local h = buffer.readf32(WATER_BUF, 0)
        if C.finite(h) then
            return h
        end
    end
    return nil
end

-- The highest solid surface under (x, y, from_z), or nil (only where collision is loaded).
-- Same call as world.luau ground_z (MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD, two out-pointers).
function C.ground_z(x: number, y: number, from_z: number): number?
    buffer.fill(GZ_BUF, 0, 0)
    local ok, hit = pcall(vise.native.call, "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", x, y, from_z, GZ_BUF, GN_BUF)
    if ok and hit == true then
        local z = buffer.readf32(GZ_BUF, 0)
        if C.finite(z) and z > -200 and z < 3000 then
            return z
        end
    end
    return nil
end

-- Story character hash of the lead being played (0 = none).
function C.current_char(): number
    local ok, h = pcall(vise.native.call, "PLAYER::_GET_PLAYER_CHARACTER_HASH", "i32->u32", 0)
    if ok and type(h) == "number" then
        return h
    end
    return 0
end

return C
