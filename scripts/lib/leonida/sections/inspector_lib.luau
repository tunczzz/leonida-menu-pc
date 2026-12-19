-- Leonida Menu (PC) - section "inspector": shared state and helpers for inspector.luau and
-- inspector_peds / _vehs / _objs / _outfit.luau. Loading this module calls no native; every
-- function below runs on the script tick (main tick, a job or a timer), as CORE_API.md section 2 says.
--
-- What it holds:
--   * the three target kinds (peds, vehs, objs): selection, the nearby list, "Apply to all";
--   * the nearby scans: peds / vehicles from the game's own nearby arrays (PED::GET_PED_NEARBY_PEDS /
--     _VEHICLES write a pointer to a managed array: count at +0x08, 16-byte handles from +0x28 -
--     VISE re-deep world-time-density section 6, Kerosene game.cpp scanManaged, the same reader as
--     fun_lib.luau); objects have no nearby list on PC, so a throttled ray sweep around the player
--     (SHAPETEST LOS probes, 8 per tick, only while an object page is open) plus the camera ray
--     collect the objects it touches (the closest faithful version of the PS5 object list);
--   * readable names: lazily built hash -> name maps from the v0.7 catalogues (characters,
--     spooner props, vehicle models), a few hundred vise.mm3_64 calls per tick, first open only;
--   * target markers and labels over the selected / listed targets (projected on the tick with
--     GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD, drawn on the overlay by wrapping ui.luau's draw,
--     the way misc_settings draws its ESP);
--   * row helpers: switch (toggle on the targets, undone when off or when a target leaves),
--     action (runs on every target), and the spawn helpers used by Duplicate / Change model.

local IL = {}

local L: any = nil
IL.L = nil :: any

IL.ZERO_H = string.rep("\0", 16)
IL.TWO_PI = math.pi * 2

-- explosion tags (VISE Menu explosion_catalog.hpp, as fun_lib.luau)
IL.EXP_GRENADE = 0
IL.EXP_CAR = 5

-- the game's own weapon remove reason (weapon.luau, Kerosene research/weapons/NOTES.md)
IL.REMOVE_REASON = 0x8F86DE4F

function IL.bind(Lapi: any)
    L = Lapi
    IL.L = Lapi
end

----------------------------------------------------------------------------- small helpers

function IL.now(): number
    return L.time()
end

function IL.finite(v: any): boolean
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

function IL.rand(a: number, b: number): number
    return a + math.random() * (b - a)
end

function IL.dist(ax: number, ay: number, az: number, bx: number, by: number, bz: number): number
    local dx, dy, dz = ax - bx, ay - by, az - bz
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function IL.joaat(s: string): number
    local ok, h = pcall(vise.joaat, s)
    if ok and type(h) == "number" then
        return h
    end
    return 0
end

function IL.signed32(v: number): number
    if v >= 2147483648 then
        return v - 4294967296
    end
    return v
end

-- the low 32 bits of a "0x..." 64-bit hash as a number (the key of the name maps)
function IL.low32(h: any): number?
    if type(h) ~= "string" then
        return nil
    end
    local digits = string.gsub(h, "^0[xX]", "")
    if #digits == 0 then
        return nil
    end
    return tonumber(string.sub(digits, -8), 16)
end

function IL.mm3(name: string): string?
    local ok, h = pcall(vise.mm3_64, string.lower(name))
    if ok and type(h) == "string" then
        return h
    end
    return nil
end

function IL.short_hash(model: string?): string
    local n = IL.low32(model)
    if n == nil then
        return "0x00000000"
    end
    return string.format("0x%08X", n)
end

function IL.handle_ok(h: any): boolean
    return type(h) == "string" and #h == 16 and h ~= IL.ZERO_H and L.handle_ok(h)
end

function IL.exists(h: any): boolean
    return IL.handle_ok(h) and L.exists(h)
end

function IL.icon(hex: string): string?
    -- the PS5 rows carry icon hashes; the PC look draws a row icon only when the engine maps the
    -- hash to a glyph (L.icon_glyph, if a later core offers it). The hash stays on the row as icon_hash.
    if type(L.icon_glyph) == "function" then
        local ok, g = pcall(L.icon_glyph, hex)
        if ok and type(g) == "string" then
            return g
        end
    end
    return nil
end

----------------------------------------------------------------------------- delayed calls / held velocities

-- This section's own delay queue (VISE timers are shared by every Leonida section).
-- `flush` = true: the call must not be lost (a collection release): it runs at once when the queue
-- overflows or the section unloads.
local later_q = {} :: { { at: number, fn: () -> (), flush: boolean? } }

local function run_now(fn: () -> ())
    local ok, err = pcall(fn)
    if not ok then
        L.log_once("insp-later", "inspector: delayed call failed: " .. L.err_text(err))
    end
end

function IL.later(delay_s: number, fn: () -> (), flush: boolean?)
    if #later_q >= 256 then
        local old = table.remove(later_q, 1)
        if old ~= nil and old.flush then
            run_now(old.fn)
        end
    end
    table.insert(later_q, { at = IL.now() + math.max(0, delay_s), fn = fn, flush = flush })
end

local boosts = {} :: { { e: string, vx: number, vy: number, vz: number, from: number, to: number } }

-- sends e at (vx, vy, vz) for `secs` from `delay` s on (a velocity set once is often eaten by the
-- game's own physics; Kerosene holds it 0.3 s - fun_menu.luau boost)
function IL.boost(e: string, vx: number, vy: number, vz: number, delay: number, secs: number)
    if #boosts >= 128 then
        table.remove(boosts, 1)
    end
    local now = IL.now()
    table.insert(boosts, { e = e, vx = vx, vy = vy, vz = vz, from = now + delay, to = now + delay + secs })
end

function IL.run_later()
    local now = IL.now()
    if #later_q > 0 then
        local due = {}
        for i = #later_q, 1, -1 do
            if later_q[i].at <= now then
                table.insert(due, later_q[i].fn)
                table.remove(later_q, i)
            end
        end
        for i = #due, 1, -1 do
            run_now(due[i])
        end
    end
    for i = #boosts, 1, -1 do
        local b = boosts[i]
        if now > b.to or not IL.exists(b.e) then
            table.remove(boosts, i)
        elseif now >= b.from then
            IL.set_velocity(b.e, b.vx, b.vy, b.vz)
        end
    end
end

-- Unload: the calls that must not be lost run now, the rest are dropped.
function IL.clear_later()
    local q = later_q
    later_q = {}
    for _, e in ipairs(q) do
        if e.flush then
            run_now(e.fn)
        end
    end
    table.clear(boosts)
end

----------------------------------------------------------------------------- entity natives

function IL.model_of(e: string): string?
    local ok, m = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", e)
    if ok and type(m) == "string" and m ~= "0x0000000000000000" then
        local digits = string.gsub(m, "^0[xX]", "")
        return "0x" .. string.upper(digits)
    end
    return nil
end

function IL.is_ped(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_PED", "h->b", e)
    return ok and yes == true
end

function IL.is_vehicle(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_VEHICLE", "h->b", e)
    return ok and yes == true
end

function IL.is_object(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_AN_OBJECT", "h->b", e)
    return ok and yes == true
end

function IL.is_player(e: string): boolean
    local ok, yes = pcall(vise.native.call, "PED::IS_PED_A_PLAYER", "h->b", e)
    return ok and yes == true
end

function IL.is_dead(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_DEAD", "h->b", e)
    return ok and yes == true
end

function IL.is_human(e: string): boolean
    local ok, yes = pcall(vise.native.call, "PED::IS_PED_HUMAN", "h->b", e)
    return ok and yes == true
end

function IL.is_mission(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", e)
    return ok and yes == true
end

function IL.keep(e: string)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", e, true, true)
end

function IL.set_coords(e: string, x: number, y: number, z: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", e, x, y, z, false, false, false, -1.0)
end

function IL.set_heading(e: string, rad: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", e, rad)
end

-- rotation in radians, order 2 (vehicle.luau level_heading, VISE vehicles-driving-traffic section 3)
function IL.set_rotation(e: string, rx: number, ry: number, rz: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_ROTATION", "h,v3,i32,b->", e, rx, ry, rz, 2, false)
end

function IL.set_velocity(e: string, x: number, y: number, z: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VELOCITY", "h,v3->", e, x, y, z)
end

function IL.velocity(e: string): (number, number, number)
    local ok, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", e, -1)
    if ok and IL.finite(x) and IL.finite(y) and IL.finite(z) then
        return x, y, z
    end
    return 0, 0, 0
end

function IL.spin_velocity(e: string, x: number, y: number, z: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_ANGULAR_VELOCITY", "h,v3->", e, x, y, z)
end

function IL.freeze(e: string, on: boolean)
    pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", e, on)
end

function IL.visible(e: string, on: boolean)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", e, on)
end

function IL.alpha(e: string, a: number?)
    if a == nil then
        pcall(vise.native.call, "ENTITY::RESET_ENTITY_ALPHA", "h->", e)
    else
        pcall(vise.native.call, "ENTITY::SET_ENTITY_ALPHA", "h,i32,b->", e, a, false)
    end
end

function IL.collision(e: string, on: boolean)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", e, on, true, false)
end

function IL.invincible(e: string, on: boolean)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", e, on)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_CAN_BE_DAMAGED", "h,b->", e, not on)
end

function IL.gravity(e: string, on: boolean)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HAS_GRAVITY", "h,b->", e, on)
    if IL.is_vehicle(e) then
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_GRAVITY", "h,b->", e, on)
    end
end

-- wakes a physics body up (objects made static, vehicles at rest) - Kerosene sandbox.cpp startBoost
function IL.wake(e: string)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_DYNAMIC", "h,b->", e, true)
    pcall(vise.native.call, "PHYSICS::ACTIVATE_PHYSICS", "h->", e)
end

function IL.health(e: string): number
    local ok, hp = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEALTH", "h->i32", e)
    if ok and type(hp) == "number" then
        return hp
    end
    return 0
end

function IL.max_health(e: string): number
    local ok, hp = pcall(vise.native.call, "ENTITY::GET_ENTITY_MAX_HEALTH", "h->i32", e)
    if ok and type(hp) == "number" and hp > 0 then
        return hp
    end
    return 200
end

function IL.set_health(e: string, hp: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HEALTH", "h,i32,h,b,b->", e, math.floor(hp), IL.ZERO_H, false, false)
end

function IL.explode(x: number, y: number, z: number, tag: number, scale: number)
    pcall(vise.native.call, "FIRE::ADD_EXPLOSION", "v3,i32,f32,b,b,f32->", x, y, z, tag, scale, true, false, 0.5)
end

function IL.fire(e: string)
    pcall(vise.native.call, "FIRE::START_ENTITY_FIRE", "h,f32,i32,i32->", e, 0.0, 0, 0)
end

function IL.put_out(e: string)
    pcall(vise.native.call, "FIRE::STOP_ENTITY_FIRE", "h,b,b->", e, true, true)
    local x, y, z = L.coords(e)
    if x ~= nil then
        pcall(vise.native.call, "FIRE::STOP_FIRE_IN_RANGE", "v3,f32->", x, y, z, 4.0)
    end
end

function IL.clear_tasks(p: string)
    pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", p, false)
end

function IL.clear_tasks_now(p: string)
    pcall(vise.native.call, "TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", p, false, false)
end

function IL.keep_task(p: string, on: boolean)
    pcall(vise.native.call, "PED::SET_PED_KEEP_TASK", "h,b->", p, on)
    pcall(vise.native.call, "PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", p, on)
end

-- knocks a ped over; it stands up again after `get_up_s` (fun_lib.luau knock_down, Kerosene sandbox.cpp)
function IL.knock_down(p: string, get_up_s: number?)
    pcall(vise.native.call, "PED::SET_PED_CAN_RAGDOLL", "h,b->", p, true)
    local hp = IL.health(p)
    pcall(vise.native.call, "TASK::TASK_KNOCKED_OUT", "h,i32,b->", p, 0, false)
    if hp > 10 then
        IL.later(0.4, function()
            if IL.exists(p) and not IL.is_dead(p) and IL.health(p) < hp then
                IL.set_health(p, hp)
            end
        end)
    end
    if get_up_s ~= nil and get_up_s > 0 then
        IL.later(get_up_s, function()
            if IL.exists(p) and not IL.is_dead(p) then
                IL.clear_tasks(p)
            end
        end)
    end
end

-- the vehicle a ped sits in (nil on foot)
function IL.vehicle_of(p: string): string?
    local ok, v = pcall(vise.native.call, "PED::GET_VEHICLE_PED_IS_USING", "h,b->h", p, false)
    if ok and IL.exists(v) then
        return v
    end
    return nil
end

function IL.seat_ped(v: string, seat: number): string?
    local ok, p = pcall(vise.native.call, "VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", v, seat)
    if ok and IL.exists(p) then
        return p
    end
    return nil
end

function IL.driver(v: string): string?
    return IL.seat_ped(v, -1)
end

function IL.max_passengers(v: string): number
    local ok, n = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_MAX_NUMBER_OF_PASSENGERS", "h->i32", v)
    if ok and type(n) == "number" and n >= 0 and n < 16 then
        return n
    end
    return 3
end

-- { { seat, ped } } of everyone inside
function IL.occupants(v: string): { { seat: number, ped: string } }
    local out = {}
    for seat = -1, IL.max_passengers(v) - 1 do
        local p = IL.seat_ped(v, seat)
        if p ~= nil then
            table.insert(out, { seat = seat, ped = p })
        end
    end
    return out
end

local function handle_buffer(h: string): buffer
    local b = buffer.create(16)
    buffer.writestring(b, 0, h, 16)
    return b
end

-- deletes any entity (claims it first; objects get DELETE_OBJECT as the fallback - fun_lib.luau)
function IL.delete(e: string): boolean
    if not IL.exists(e) then
        return true
    end
    pcall(vise.native.call, "ENTITY::DETACH_ENTITY", "h,b,b->", e, false, false)
    local gone = L.delete(e)
    if not gone and IL.is_object(e) then
        pcall(vise.native.call, "OBJECT::DELETE_OBJECT", "buf->", handle_buffer(e))
        gone = not L.exists(e)
    end
    L.untrack(e)
    IL.mine[e] = nil
    return gone
end

-- entities this section spawned (Duplicate, Change model); they are mission entities too
IL.mine = {} :: { [string]: boolean }
local mine_n = 0

function IL.track(h: string, tag: string, delete_on_unload: boolean)
    L.track(h, tag, delete_on_unload)
    if mine_n >= 256 then
        table.clear(IL.mine)
        mine_n = 0
    end
    IL.mine[h] = true
    mine_n += 1
end

-- "Apply to all" never deletes story / mission entities (other scripts' or the game's): deleting
-- them can break a mission. A target picked one by one is deleted as asked.
function IL.spare(k: string, h: string): boolean
    return IL.apply_all(k) and not IL.mine[h] and IL.is_mission(h)
end

-- objects the player carries (Attach to me), kept in the object list although attached to a ped
IL.carried = {} :: { [string]: boolean }

----------------------------------------------------------------------------- camera ray

function IL.cam_dir(): (number, number, number)
    local ok, rx, _ry, rz = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if not ok or not IL.finite(rx) or not IL.finite(rz) then
        local fx, fy, fz = L.forward()
        return fx or 0, fy or 1, fz or 0
    end
    local cp = math.cos(rx)
    return -math.sin(rz) * cp, math.cos(rz) * cp, math.sin(rx)
end

function IL.cam_pos(): (number?, number?, number?)
    local ok, x, y, z = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_COORD", "->v3")
    if ok and IL.finite(x) and IL.finite(y) and IL.finite(z) then
        return x, y, z
    end
    return L.coords()
end

local RAY_HIT = buffer.create(16)
local RAY_END = buffer.create(16)
local RAY_NORMAL = buffer.create(16)
local RAY_ENT = buffer.create(16)

-- A line-of-sight probe (Kerosene engine_vicehook.cpp, VISE Menu trainer.cpp); hit, x, y, z, entity
function IL.ray(x1: number, y1: number, z1: number, x2: number, y2: number, z2: number, ignore: string?): (boolean, number, number, number, string?)
    local ok, h = pcall(vise.native.call, "SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE", "v3,v3,i32,h,i32->i32",
        x1, y1, z1, x2, y2, z2, -1, ignore or IL.ZERO_H, 7)
    if not ok or type(h) ~= "number" or h <= 0 then
        return false, x2, y2, z2, nil
    end
    buffer.fill(RAY_HIT, 0, 0)
    buffer.fill(RAY_END, 0, 0)
    buffer.fill(RAY_NORMAL, 0, 0)
    buffer.fill(RAY_ENT, 0, 0)
    local ok2, st = pcall(vise.native.call, "SHAPETEST::GET_SHAPE_TEST_RESULT", "i32,buf,buf,buf,buf,b->i32",
        h, RAY_HIT, RAY_END, RAY_NORMAL, RAY_ENT, false)
    if not ok2 or st ~= 2 or buffer.readu8(RAY_HIT, 0) == 0 then
        return false, x2, y2, z2, nil
    end
    local hx, hy, hz = buffer.readf32(RAY_END, 0), buffer.readf32(RAY_END, 4), buffer.readf32(RAY_END, 8)
    if not IL.finite(hx) or not IL.finite(hy) or not IL.finite(hz) then
        return false, x2, y2, z2, nil
    end
    local ent = buffer.readstring(RAY_ENT, 0, 16)
    return true, hx, hy, hz, if ent ~= IL.ZERO_H then ent else nil
end

-- What the rays must pass through: your vehicle when you sit in one (a ray from the camera or from
-- you would hit it first), else you.
function IL.ray_ignore(): string?
    local v = L.vehicle()
    if v ~= nil then
        return v
    end
    return L.ped()
end

-- the entity the camera looks at within `range` m (nil when none)
function IL.aimed(range: number): string?
    local cx, cy, cz = IL.cam_pos()
    if cx == nil or cy == nil or cz == nil then
        return nil
    end
    local dx, dy, dz = IL.cam_dir()
    local hit, _x, _y, _z, ent = IL.ray(cx, cy, cz, cx + dx * range, cy + dy * range, cz + dz * range, IL.ray_ignore())
    if hit and ent ~= nil and IL.exists(ent) then
        return ent
    end
    return nil
end

local GZ = buffer.create(16)
local GN = buffer.create(16)

function IL.ground_z(x: number, y: number, from_z: number?): number?
    buffer.fill(GZ, 0, 0)
    buffer.fill(GN, 0, 0)
    local ok, found = pcall(vise.native.call, "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", x, y, from_z or 1000.0, GZ, GN)
    if ok and found == true then
        local z = buffer.readf32(GZ, 0)
        if IL.finite(z) then
            return z
        end
    end
    return nil
end

----------------------------------------------------------------------------- nearby arrays

local NEAR_BUF = buffer.create(64)

-- Reads one of the game's nearby lists of ped `who` into `out` (fun_lib.luau read_list).
local function read_list(peds: boolean, who: string, out: { string }, seen: { [string]: boolean }, cap: number): boolean
    if #out >= cap then
        return true
    end
    buffer.fill(NEAR_BUF, 0, 0)
    local ok
    if peds then
        ok = pcall(vise.native.call, "PED::GET_PED_NEARBY_PEDS", "h,buf,i32->", who, NEAR_BUF, -1)
    else
        ok = pcall(vise.native.call, "PED::GET_PED_NEARBY_VEHICLES", "h,buf->", who, NEAR_BUF)
    end
    if not ok or type(vise.memory) ~= "table" then
        return false
    end
    local addr = buffer.readu32(NEAR_BUF, 4) * 4294967296 + buffer.readu32(NEAR_BUF, 0)
    if addr < 65536 then
        return false
    end
    local okh, head = pcall(vise.memory.read, addr, 48)
    if not okh or head == nil then
        return false
    end
    local n08 = buffer.readu32(head :: buffer, 8)
    local count = buffer.readu32(head :: buffer, 16)
    if count == 16 and n08 <= 64 then
        count = n08
    end
    if buffer.readu32(head :: buffer, 20) ~= 0 or count > 512 then
        return false
    end
    local n = math.min(count, 256)
    if n == 0 then
        return true
    end
    local okb, body = pcall(vise.memory.read, addr + 40, n * 16)
    if not okb or body == nil then
        return false
    end
    for i = 0, n - 1 do
        local h = buffer.readstring(body :: buffer, i * 16, 16)
        if h ~= IL.ZERO_H and not seen[h] and vise.native.handle_valid(h) then
            seen[h] = true
            table.insert(out, h)
            if #out >= cap then
                break
            end
        end
    end
    return true
end
IL.read_list = read_list

-- every ped and vehicle the game lists near the player: the player's own lists plus the lists of a
-- few peds found there (each reaches about 16 entries further; Kerosene game.cpp pedsNear)
local function scan_world(): ({ string }, { string })
    local peds, vehs = {}, {}
    local me = L.ped()
    if me == nil then
        return peds, vehs
    end
    local seenp, seenv = { [me] = true }, {}
    read_list(true, me, peds, seenp, 160)
    read_list(false, me, vehs, seenv, 120)
    local i, hops = 1, 0
    while i <= #peds and hops < 10 do
        local p = peds[i]
        if i % 2 == 1 and L.exists(p) then
            read_list(true, p, peds, seenp, 160)
            read_list(false, p, vehs, seenv, 120)
            hops += 1
        end
        i += 1
    end
    return peds, vehs
end

----------------------------------------------------------------------------- the three kinds

export type Near = { h: string, d: number, dead: boolean }

local function new_kind(key: string, one: string, many: string, page: string): any
    return {
        key = key,
        one = one,
        many = many,
        page = page,
        sel = {} :: { [string]: boolean },
        order = {} :: { string },
        list = {} :: { Near },
        list_t = -100,
        rows = {} :: any,
        dyn = {} :: { [string]: any },
        dyn_n = 0,
        empty_row = nil :: any,
        opened_at = -100,
        found = {} :: { [string]: number },
    }
end

local K: any = {
    peds = new_kind("peds", "ped", "peds", "insp_peds"),
    vehs = new_kind("vehs", "vehicle", "vehicles", "insp_vehicles"),
    objs = new_kind("objs", "object", "objects", "insp_objects"),
}
IL.K = K

K.peds.select_text = "Select peds in the Peds Menu"
K.vehs.select_text = "Select vehicles in the Vehicle Menu"
K.objs.select_text = "Select objects in the Objects Menu"
K.peds.empty_text = "No peds nearby"
K.vehs.empty_text = "No vehicles nearby"
K.objs.empty_text = "No objects nearby"
K.peds.looking_text = "Looking for peds..."
K.vehs.looking_text = "Looking for vehicles..."
K.objs.looking_text = "Looking for objects..."
K.peds.cap = 60
K.vehs.cap = 40
K.objs.cap = 60

-- which kind a page belongs to (markers, scans, Square)
IL.PAGE_KIND = {
    insp_peds = "peds",
    insp_ped_options = "peds",
    insp_wardrobe = "peds",
    insp_ped_presets = "peds",
    insp_change_model = "peds",
    insp_model_list = "peds",
    insp_their_outfits = "peds",
    insp_vehicles = "vehs",
    insp_vehicle_options = "vehs",
    insp_veh_model = "vehs",
    insp_veh_model_list = "vehs",
    insp_objects = "objs",
    insp_object_options = "objs",
} :: { [string]: string }

function IL.current_kind(): string?
    if not L.is_open() then
        return nil
    end
    local p = L.current_page()
    if p == nil then
        return nil
    end
    return IL.PAGE_KIND[p]
end

local function row_on(r: any, default: any): any
    if r == nil then
        return default
    end
    return r.value
end

function IL.apply_all(k: string): boolean
    return row_on(K[k].rows.all, false) == true
end

function IL.distance(k: string): number
    return tonumber(row_on(K[k].rows.dist, 30)) or 30
end

function IL.show_names(k: string): boolean
    return row_on(K[k].rows.names, true) == true
end

function IL.show_hashes(k: string): boolean
    return row_on(K[k].rows.hashes, false) == true
end

function IL.include_dead(): boolean
    return row_on(K.peds.rows.dead, true) == true
end

----------------------------------------------------------------------------- selection

function IL.is_selected(k: string, h: string): boolean
    return K[k].sel[h] == true
end

-- the selected handles that still exist (the gone ones are dropped)
function IL.selected(k: string): { string }
    local s = K[k]
    local out = {}
    for i = #s.order, 1, -1 do
        local h = s.order[i]
        if not IL.exists(h) then
            table.remove(s.order, i)
            s.sel[h] = nil
        end
    end
    for _, h in ipairs(s.order) do
        table.insert(out, h)
    end
    return out
end

function IL.select(k: string, h: string, on: boolean)
    local s = K[k]
    if on and not s.sel[h] then
        if #s.order >= 64 then
            local old = table.remove(s.order, 1)
            if old ~= nil then
                s.sel[old] = nil
            end
        end
        s.sel[h] = true
        table.insert(s.order, h)
    elseif not on and s.sel[h] then
        s.sel[h] = nil
        local i = table.find(s.order, h)
        if i ~= nil then
            table.remove(s.order, i)
        end
    end
end

function IL.toggle_select(k: string, h: string)
    IL.select(k, h, not IL.is_selected(k, h))
end

function IL.clear_selection(k: string)
    table.clear(K[k].sel)
    table.clear(K[k].order)
end

----------------------------------------------------------------------------- objects: ray sweep

local sweep_i = 0
local HEIGHTS = { 0.0, -0.7, 0.9, -0.35 }
local PITCH = { -0.04, 0.0, -0.12, 0.06, -0.22, 0.02 }

local function note_object(e: string?)
    if e == nil or not IL.handle_ok(e) then
        return
    end
    local s = K.objs
    if s.found[e] ~= nil then
        s.found[e] = IL.now()
        return
    end
    if not IL.is_object(e) then
        return
    end
    local n = 0
    local oldest, oldest_t = nil, math.huge
    for h, t in pairs(s.found) do
        n += 1
        if t < oldest_t then
            oldest, oldest_t = h, t
        end
    end
    if n >= 160 and oldest ~= nil then
        s.found[oldest] = nil
    end
    s.found[e] = IL.now()
end
IL.note_object = note_object

-- casts `n` rays around the player (golden-angle spiral, a few heights) plus the camera ray
function IL.object_sweep(n: number)
    local me = L.ped()
    local x, y, z = L.coords()
    if me == nil or x == nil or y == nil or z == nil then
        return
    end
    local r = IL.distance("objs")
    local ignore = IL.ray_ignore() or me
    for _ = 1, n do
        sweep_i += 1
        local az = sweep_i * 2.39996323
        local el = PITCH[sweep_i % #PITCH + 1]
        local sz = z + HEIGHTS[math.floor(sweep_i / 7) % #HEIGHTS + 1]
        local ce = math.cos(el)
        local dx, dy, dz = math.cos(az) * ce, math.sin(az) * ce, math.sin(el)
        local hit, _hx, _hy, _hz, ent = IL.ray(x, y, sz, x + dx * r, y + dy * r, sz + dz * r, ignore)
        if hit and ent ~= nil then
            note_object(ent)
        end
    end
    note_object(IL.aimed(r + 10))
end

----------------------------------------------------------------------------- nearby lists

local world_t = -100
local world_peds: { string } = {}
local world_vehs: { string } = {}

local function world(force: boolean?): ({ string }, { string })
    local t = IL.now()
    if force or t - world_t >= 0.4 then
        world_t = t
        world_peds, world_vehs = scan_world()
    end
    return world_peds, world_vehs
end

-- Rebuilds the nearby list of a kind (nearest first, within its distance, capped).
function IL.refresh(k: string, force: boolean?): { Near }
    local s = K[k]
    local t = IL.now()
    if not force and t - s.list_t < 0.5 then
        return s.list
    end
    s.list_t = t
    local out: { Near } = {}
    local me = L.ped()
    local x0, y0, z0 = L.coords()
    if me == nil or x0 == nil or y0 == nil or z0 == nil then
        s.list = out
        return out
    end
    local r = IL.distance(k)
    local handles: { string }
    if k == "peds" then
        handles = (world(force))
    elseif k == "vehs" then
        local _p, v = world(force)
        handles = v
    else
        handles = {}
        for h, _ in pairs(s.found) do
            table.insert(handles, h)
        end
    end
    local dead_ok = IL.include_dead()
    for _, h in ipairs(handles) do
        if h ~= me and L.exists(h) then
            local x, y, z = L.coords(h)
            if x ~= nil and y ~= nil and z ~= nil then
                local d = IL.dist(x, y, z, x0 :: number, y0 :: number, z0 :: number)
                if d <= r then
                    local ok = true
                    local dead = false
                    if k == "peds" then
                        if IL.is_player(h) then
                            ok = false
                        else
                            dead = IL.is_dead(h)
                            if dead and not dead_ok then
                                ok = false
                            end
                        end
                    elseif k == "objs" and not IL.carried[h] then
                        -- weapons, phones and props held by a ped (yours included) are not listed,
                        -- so "Apply to all" never deletes or throws what someone holds
                        local oka, held = pcall(vise.native.call, "ENTITY::IS_ENTITY_ATTACHED_TO_ANY_PED", "h->b", h)
                        if oka and held == true then
                            ok = false
                        end
                    end
                    if ok then
                        table.insert(out, { h = h, d = d, dead = dead })
                    end
                end
            end
        elseif k == "objs" and not L.exists(h) then
            s.found[h] = nil
        end
    end
    table.sort(out, function(a: Near, b: Near): boolean
        return a.d < b.d
    end)
    while #out > s.cap do
        table.remove(out)
    end
    s.list = out
    return out
end

-- The handles an action works on: every listed one with "Apply to all", else the selection.
function IL.targets(k: string, cap: number?): { string }
    local out = {}
    local c = cap or 64
    if IL.apply_all(k) then
        for _, e in ipairs(IL.refresh(k)) do
            if IL.exists(e.h) then
                table.insert(out, e.h)
                if #out >= c then
                    break
                end
            end
        end
        return out
    end
    for _, h in ipairs(IL.selected(k)) do
        table.insert(out, h)
        if #out >= c then
            break
        end
    end
    return out
end

function IL.no_targets(k: string)
    if IL.apply_all(k) then
        L.menu_notice(K[k].empty_text)
    else
        L.menu_notice(K[k].select_text)
    end
end

----------------------------------------------------------------------------- names (lazy catalogues)

local DATA: any = {
    chars = { want = false, done = false, mod = nil, i = 0, j = 0, pairs = nil, map = {} :: { [number]: string }, cats = nil },
    props = { want = false, done = false, mod = nil, i = 0, j = 0, models = nil, map = {} :: { [number]: number } },
    vehs = { want = false, done = false, mod = nil, list = nil, j = 0, map = {} :: { [number]: number } },
    outfits = { want = false, done = false, map = {} :: { [number]: string } },
}
IL.DATA = DATA

local function load_mod(name: string): any
    local ok, m
    if name == "chars" then
        ok, m = pcall(require, "leonida/sections/inspector_data_chars")
    elseif name == "props" then
        ok, m = pcall(require, "leonida/sections/inspector_data_props")
    elseif name == "vehs" then
        ok, m = pcall(require, "leonida/sections/inspector_data_vehs")
    else
        ok, m = pcall(require, "leonida/sections/inspector_data_outfits")
    end
    if ok and type(m) ~= "nil" then
        return m
    end
    L.log_once("insp-data-" .. name, "inspector: data module inspector_data_" .. name .. " not loaded: " .. L.err_text(m))
    return nil
end

function IL.want(name: string)
    local d = DATA[name]
    if d ~= nil then
        d.want = true
    end
end

-- "Name|model;Name|model" -> { { name, model } }
function IL.split_pairs(s: string): { { string } }
    local out = {}
    for item in string.gmatch(s, "[^;]+") do
        local a, b = string.match(item, "^(.-)|(.+)$")
        if a ~= nil and b ~= nil then
            table.insert(out, { a, b })
        end
    end
    return out
end

-- the character categories (Change Model): { { name, "pairs" } }
function IL.char_cats(): { any }?
    local d = DATA.chars
    if d.mod == nil then
        d.mod = load_mod("chars")
    end
    return d.mod
end

-- prop line -> its model names
local function prop_line_models(line: string): { string }
    local out = {}
    local first: string? = nil
    for seg in string.gmatch(line, "[^|]+") do
        if first == nil then
            first = seg
        else
            local mid, lasts = string.match(seg, "^(.-):(.*)$")
            if mid ~= nil and lasts ~= nil then
                local pre = "prop_am_" .. (first :: string) .. "_" .. (if #mid > 0 then mid .. "_" else "")
                for last in string.gmatch(lasts, "[^,]+") do
                    table.insert(out, pre .. last)
                end
            end
        end
    end
    return out
end

function IL.readable_prop(model: string): string
    local s = string.gsub(model, "^prop_am_", "")
    if s == model then
        s = string.gsub(model, "^prop_", "")
    end
    s = string.gsub(s, "_", " ")
    return string.upper(string.sub(s, 1, 1)) .. string.sub(s, 2)
end

function IL.vehicle_list(): { any }?
    local d = DATA.vehs
    if d.list ~= nil then
        return d.list
    end
    if d.mod == nil then
        d.mod = load_mod("vehs")
    end
    if d.mod == nil then
        return nil
    end
    local list = {}
    for item in string.gmatch(d.mod.list, "[^;]+") do
        local m, n, c = string.match(item, "^(.-)|(.-)|(%d+)$")
        if m ~= nil then
            table.insert(list, { model = m, name = n, class = (tonumber(c) or 0) + 1 })
        end
    end
    d.list = list
    return list
end

function IL.vehicle_classes(): { string }
    local d = DATA.vehs
    if d.mod == nil then
        d.mod = load_mod("vehs")
    end
    if d.mod == nil then
        return {}
    end
    return d.mod.classes
end

function IL.outfit_name(hash: number): string?
    local d = DATA.outfits
    if not d.done then
        d.done = true
        local s = load_mod("outfits")
        if type(s) == "string" then
            for item in string.gmatch(s, "[^;]+") do
                local h, n = string.match(item, "^(%x+)|(.+)$")
                local num = h and tonumber(h, 16)
                if num ~= nil and n ~= nil then
                    d.map[num] = n
                end
            end
        end
    end
    return d.map[hash]
end

-- Builds the hash maps a little per tick (only the ones a page asked for). Budgets are counted in
-- model names, not catalogue lines: one prop line holds up to 800 models and one character category
-- 389, and the whole main tick shares VISE's 120,000-safepoint budget per resume.
local CHAR_BUDGET = 150
local PROP_BUDGET = 200
local VEH_BUDGET = 120

function IL.data_tick()
    local c = DATA.chars
    if c.want and not c.done then
        local cats = IL.char_cats()
        if cats == nil then
            c.done = true
        else
            local budget = CHAR_BUDGET
            while budget > 0 and not c.done do
                if c.pairs == nil or c.j >= #c.pairs then
                    c.i += 1
                    local cat = cats[c.i]
                    if cat == nil then
                        c.done = true
                        c.pairs = nil
                        break
                    end
                    c.pairs = IL.split_pairs(cat[2])
                    c.j = 0
                    budget -= 10
                else
                    c.j += 1
                    local pr = c.pairs[c.j]
                    local key = IL.low32(IL.mm3(pr[2]))
                    if key ~= nil then
                        c.map[key] = pr[1]
                    end
                    budget -= 1
                end
            end
        end
    end
    local p = DATA.props
    if p.want and not p.done then
        if p.mod == nil then
            p.mod = load_mod("props")
            if p.mod == nil then
                p.done = true
                return
            end
            for j, m in ipairs(p.mod.odd) do
                local key = IL.low32(IL.mm3(m))
                if key ~= nil then
                    p.map[key] = -j
                end
            end
            return
        end
        local budget = PROP_BUDGET
        while budget > 0 and not p.done do
            if p.models == nil or p.j >= #p.models then
                p.i += 1
                local line = p.mod.lines[p.i]
                if line == nil then
                    p.done = true
                    p.models = nil
                    break
                end
                p.models = prop_line_models(line)
                p.j = 0
                budget -= 10
            else
                p.j += 1
                local key = IL.low32(IL.mm3(p.models[p.j]))
                if key ~= nil then
                    p.map[key] = p.i * 4096 + p.j
                end
                budget -= 1
            end
        end
    end
    local v = DATA.vehs
    if v.want and not v.done then
        local list = IL.vehicle_list()
        if list == nil then
            v.done = true
        else
            for _ = 1, VEH_BUDGET do
                v.j += 1
                local e = list[v.j]
                if e == nil then
                    v.done = true
                    break
                end
                local key = IL.low32(IL.mm3(e.model))
                if key ~= nil then
                    v.map[key] = v.j
                end
            end
        end
    end
end

local name_cache: { [string]: string } = {}
local name_cache_n = 0

-- parsed prop lines (a line holds up to 800 models; parsing one per lookup would be heavy)
local line_cache: { [number]: { string } } = {}
local line_cache_n = 0

local function prop_model_of_key(code: number): string?
    local p = DATA.props
    if p.mod == nil then
        return nil
    end
    if code < 0 then
        return p.mod.odd[-code]
    end
    local li, j = math.floor(code / 4096), code % 4096
    local models = line_cache[li]
    if models == nil then
        local line = p.mod.lines[li]
        if line == nil then
            return nil
        end
        models = prop_line_models(line)
        if line_cache_n >= 16 then
            table.clear(line_cache)
            line_cache_n = 0
        end
        line_cache[li] = models
        line_cache_n += 1
    end
    return models[j]
end

-- the model name of an object model hash (nil when not in the catalogue)
function IL.prop_model(model: string?): string?
    local key = IL.low32(model)
    if key == nil then
        return nil
    end
    local code = DATA.props.map[key]
    if code == nil then
        return nil
    end
    return prop_model_of_key(code)
end

local WORD = { peds = "Ped", vehs = "Vehicle", objs = "Object" }

-- A readable name for an entity of kind k (catalogue name, else "Ped 0x1234ABCD").
function IL.name_of(k: string, h: string): string
    local model = IL.model_of(h)
    if model == nil then
        return WORD[k] or "?"
    end
    local ck = k .. model
    local c = name_cache[ck]
    if c ~= nil then
        return c
    end
    local key = IL.low32(model)
    local name: string? = nil
    local final = false
    if key ~= nil then
        if k == "peds" then
            IL.want("chars")
            name = DATA.chars.map[key]
            final = DATA.chars.done
        elseif k == "vehs" then
            IL.want("vehs")
            local i = DATA.vehs.map[key]
            local list = DATA.vehs.list
            if i ~= nil and list ~= nil and list[i] ~= nil then
                name = list[i].name
            end
            final = DATA.vehs.done
        else
            IL.want("props")
            local m = IL.prop_model(model)
            if m ~= nil then
                name = IL.readable_prop(m)
            end
            final = DATA.props.done
        end
    end
    local out = name or ((WORD[k] or "?") .. " " .. IL.short_hash(model))
    if name ~= nil or final then
        if name_cache_n > 4000 then
            table.clear(name_cache)
            name_cache_n = 0
        end
        name_cache[ck] = out
        name_cache_n += 1
    end
    return out
end

-- a model name for a ped / vehicle model hash (Duplicate and swaps need the name for requests)
function IL.label_text(k: string, h: string): string
    local parts = {}
    if IL.show_names(k) then
        table.insert(parts, IL.name_of(k, h))
    end
    if IL.show_hashes(k) then
        table.insert(parts, IL.short_hash(IL.model_of(h)))
    end
    if #parts == 0 then
        table.insert(parts, WORD[k] or "?")
    end
    return table.concat(parts, "  ")
end

----------------------------------------------------------------------------- list rows

-- the row text "<name> (12 m)" / "(12 m, dead)"
function IL.row_text(k: string, h: string): string
    local name = IL.name_of(k, h)
    if IL.show_hashes(k) then
        name = name .. "  " .. IL.short_hash(IL.model_of(h))
    end
    local x, y, z = L.coords(h)
    local mx, my, mz = L.coords()
    local d = 0
    if x ~= nil and mx ~= nil then
        d = IL.dist(x :: number, y :: number, z :: number, mx :: number, my :: number, mz :: number)
    end
    if k == "peds" and IL.is_dead(h) then
        return string.format("%s (%d m, dead)", name, math.floor(d + 0.5))
    end
    return string.format("%s (%d m)", name, math.floor(d + 0.5))
end

-- Square on a row of an inspector page: select / unselect what the camera aims at.
function IL.aim_select(k: string)
    local ent = IL.aimed(300)
    if ent == nil then
        L.menu_notice("Nothing under the crosshair")
        return
    end
    local me = L.ped()
    local pick: string? = nil
    if k == "peds" then
        if IL.is_ped(ent) and ent ~= me and not IL.is_player(ent) then
            pick = ent
        end
    elseif k == "vehs" then
        if IL.is_vehicle(ent) then
            pick = ent
        elseif IL.is_ped(ent) then
            pick = IL.vehicle_of(ent)
        end
    else
        if IL.is_object(ent) then
            pick = ent
            note_object(ent)
        end
    end
    if pick == nil then
        L.menu_notice("Aim at " .. (if k == "vehs" then "a car" elseif k == "peds" then "a ped" else "an object") .. " first")
        return
    end
    IL.toggle_select(k, pick)
    L.menu_notice((if IL.is_selected(k, pick) then "Selected: " else "Unselected: ") .. IL.name_of(k, pick))
    if K[k].page_ref ~= nil then
        IL.list_sync(k, false)
    end
end

function IL.alt(k: string): (any) -> ()
    return function(_row: any)
        IL.aim_select(k)
    end
end

local function make_entity_row(k: string, page: any, h: string): any
    local s = K[k]
    s.dyn_n += 1
    return page:action({
        id = "near" .. tostring(s.dyn_n),
        label = function(_r: any): string
            return IL.row_text(k, h)
        end,
        value_text = function(_r: any): string?
            if s.sel[h] then
                return "on"
            end
            return nil
        end,
        instant = true,
        help = "Cross: select / unselect. Square: select what you aim at.",
        on_select = function(_r: any)
            if not IL.exists(h) then
                L.menu_notice("It is gone")
                return
            end
            IL.toggle_select(k, h)
        end,
        on_alt = IL.alt(k),
    })
end

-- Keeps the entity rows at the end of the list page in step with the nearby list. `reset`
-- rebuilds them in distance order (page opened); otherwise gone ones go and new ones are appended.
function IL.list_sync(k: string, reset: boolean)
    local s = K[k]
    local page = s.page_ref
    if page == nil then
        return
    end
    local list = IL.refresh(k, reset)
    local inlist: { [string]: boolean } = {}
    for _, e in ipairs(list) do
        inlist[e.h] = true
    end
    for h, row in pairs(s.dyn) do
        if reset or not inlist[h] then
            page:remove(row)
            s.dyn[h] = nil
        end
    end
    local any = #list > 0
    if any and s.empty_row ~= nil then
        page:remove(s.empty_row)
        s.empty_row = nil
    end
    for _, e in ipairs(list) do
        if s.dyn[e.h] == nil then
            s.dyn[e.h] = make_entity_row(k, page, e.h)
        end
    end
    if not any and s.empty_row == nil then
        s.empty_row = page:info({
            id = "empty",
            label = function(_r: any): string
                if k == "objs" and IL.now() - s.opened_at < 2.0 then
                    return s.looking_text
                end
                return s.empty_text
            end,
        })
    end
end

-- A list setting changed (distance, dead peds): the list is filtered again at once, rows kept.
function IL.list_changed(k: string)
    K[k].list_t = -100
    IL.list_sync(k, false)
end

function IL.list_open(k: string)
    local s = K[k]
    s.opened_at = IL.now()
    if k == "objs" then
        IL.object_sweep(16)
    end
    IL.list_sync(k, true)
end

local list_tick_t = { peds = -100, vehs = -100, objs = -100 }

function IL.list_tick(k: string)
    local t = IL.now()
    if t - list_tick_t[k] >= 1.0 then
        list_tick_t[k] = t
        IL.list_sync(k, false)
    end
end

----------------------------------------------------------------------------- row helpers

local function add_icon(o: any, hex: string?)
    if hex ~= nil then
        o.icon_hash = hex
        o.icon = IL.icon(hex)
    end
end
IL.add_icon = add_icon

-- An action on every target of kind k. o: { label, icon, help, each = fn(h, i, list),
-- all = fn(list), job = bool (waits allowed), batch = n (job: wait a tick after every n targets,
-- so heavy per-target work never piles up in one script resume), cap, confirm, enabled,
-- disabled_text }
function IL.action(page: any, k: string, o: any): any
    local opts: any = {
        label = o.label,
        id = o.id,
        help = o.help,
        instant = not o.job,
        confirm = o.confirm,
        enabled = o.enabled,
        disabled_text = o.disabled_text,
        on_alt = IL.alt(k),
        on_select = function(_row: any)
            local list = IL.targets(k, o.cap or 48)
            if #list == 0 then
                IL.no_targets(k)
                return
            end
            if o.all ~= nil then
                o.all(list)
                return
            end
            local fails = 0
            local batch = if o.job and type(o.batch) == "number" and o.batch > 0 then o.batch else nil
            for i, h in ipairs(list) do
                if batch ~= nil and i > 1 and (i - 1) % batch == 0 then
                    L.wait(0)
                end
                if IL.exists(h) then
                    local ok, err = pcall(o.each, h, i, list)
                    if not ok then
                        fails += 1
                        L.log_once("insp-act-" .. tostring(o.label), "inspector: " .. tostring(o.label) .. ": " .. L.err_text(err))
                    end
                end
            end
            if fails > 0 then
                L.menu_notice(tostring(o.label) .. ": " .. tostring(fails) .. " failed (see vise.log)")
            end
        end,
    }
    add_icon(opts, o.icon)
    return page:action(opts)
end

-- A switch on the targets of kind k: apply(h) when a target joins (switch on, newly selected),
-- undo(h) when it leaves or the switch goes off; tick(h, dt) every tick for each target,
-- reapply(h) every `every` s (now = true: also right after apply). o: { label, icon, help, apply,
-- undo, tick, reapply, every, now, cap }
function IL.switch(page: any, k: string, o: any): any
    local on: { [string]: boolean } = {}
    local t = -100
    local function undo_one(h: string)
        if o.undo ~= nil and IL.exists(h) then
            local ok, err = pcall(o.undo, h)
            if not ok then
                L.log_once("insp-undo-" .. tostring(o.label), "inspector: " .. tostring(o.label) .. " undo: " .. L.err_text(err))
            end
        end
    end
    local function sync()
        local cur = IL.targets(k, o.cap or 32)
        local want: { [string]: boolean } = {}
        for _, h in ipairs(cur) do
            want[h] = true
            if not on[h] then
                on[h] = true
                if o.apply ~= nil then
                    local ok, err = pcall(o.apply, h)
                    if not ok then
                        L.log_once("insp-apply-" .. tostring(o.label), "inspector: " .. tostring(o.label) .. ": " .. L.err_text(err))
                    end
                end
                if o.now and o.reapply ~= nil then
                    -- the repeated task starts at once, not `every` s later
                    pcall(o.reapply, h)
                end
            end
        end
        for h, _ in pairs(on) do
            if not want[h] then
                on[h] = nil
                undo_one(h)
            end
        end
    end
    local opts: any = {
        label = o.label,
        id = o.id,
        default = false,
        help = o.help,
        on_alt = IL.alt(k),
        on_enable = function(_row: any)
            table.clear(on)
            t = IL.now()
            sync()
            if next(on) == nil then
                IL.no_targets(k)
            end
        end,
        on_tick = function(dt: number, _row: any)
            local now = IL.now()
            if now - t >= (o.every or 0.5) then
                t = now
                sync()
                if o.reapply ~= nil then
                    for h, _ in pairs(on) do
                        if IL.exists(h) then
                            pcall(o.reapply, h)
                        end
                    end
                end
            end
            if o.tick ~= nil then
                for h, _ in pairs(on) do
                    local ok, err = pcall(o.tick, h, dt)
                    if not ok then
                        L.log_once("insp-tick-" .. tostring(o.label), "inspector: " .. tostring(o.label) .. " tick: " .. L.err_text(err))
                    end
                end
            end
        end,
        on_disable = function(_row: any)
            for h, _ in pairs(on) do
                undo_one(h)
            end
            table.clear(on)
        end,
    }
    add_icon(opts, o.icon)
    return page:toggle(opts)
end

-- The settings rows every list page starts with (Apply to all, Nearby distance (m), Show names,
-- Show hashes). dmin / dmax / dstep / ddef from the spec.
function IL.settings_rows(page: any, k: string, dmin: number, dmax: number, dstep: number, ddef: number)
    local s = K[k]
    s.page_ref = page
    s.rows.all = page:toggle({
        label = "Apply to all",
        keep_on_disable_all = true,
        default = false,
        help = "Actions apply to every listed " .. s.one .. " instead of the selection.",
        on_alt = IL.alt(k),
    })
    s.rows.dist = page:slider({
        label = "Nearby distance (m)",
        min = dmin,
        max = dmax,
        step = dstep,
        default = ddef,
        unit = " m",
        help = "Range of the nearby list.",
        on_alt = IL.alt(k),
        on_change = function(_v: number, _r: any)
            IL.list_changed(k)
        end,
    })
    s.rows.names = page:toggle({
        label = "Show names",
        keep_on_disable_all = true,
        default = true,
        help = "Labels over targets show names.",
        on_alt = IL.alt(k),
    })
    s.rows.hashes = page:toggle({
        label = "Show hashes",
        keep_on_disable_all = true,
        default = false,
        help = "Labels show model hashes.",
        on_alt = IL.alt(k),
    })
end

----------------------------------------------------------------------------- spawning (jobs only)

local CLOSEST = buffer.create(16)

local function find_ped(model: string, x: number, y: number, z: number, r: number, known: { [string]: boolean }, mark: boolean): string?
    local want = IL.low32(model)
    local function cand(h: any): boolean
        return type(h) == "string" and h ~= IL.ZERO_H and not known[h] and L.handle_ok(h) and L.exists(h)
            and h ~= L.ped() and not IL.is_player(h) and IL.low32(IL.model_of(h)) == want
    end
    buffer.fill(CLOSEST, 0, 0)
    local ok, got = pcall(vise.native.call, "PED::GET_CLOSEST_PED", "v3,f32,b,b,buf,b,b,b,b->b",
        x, y, z, r, true, true, CLOSEST, false, false, false, false)
    if ok and got == true then
        local h = buffer.readstring(CLOSEST, 0, 16)
        if cand(h) then
            if mark then
                known[h] = true
            else
                return h
            end
        end
    end
    local me = L.ped()
    if me ~= nil then
        local list, seen = {}, {}
        read_list(true, me, list, seen, 200)
        for _, h in ipairs(list) do
            if cand(h) then
                local px, py, pz = L.coords(h)
                if px ~= nil and IL.dist(px :: number, py :: number, pz :: number, x, y, z) <= r + 2 then
                    if mark then
                        known[h] = true
                    else
                        return h
                    end
                end
            end
        end
    end
    return nil
end

-- Spawns a ped and returns its handle (job only; fun_lib.luau spawn_ped). heading in radians.
function IL.spawn_ped(model: string, x: number, y: number, z: number, heading: number): (string?, string?)
    if not L.can_wait() then
        return nil, "Not possible right now"
    end
    local ok, hash = L.request_model(model, 8000)
    if not ok then
        return nil, tostring(hash)
    end
    local known = {}
    find_ped(hash, x, y, z, 6, known, true)
    local taken = 0
    for _ = 1, 40 do
        local okc, r = pcall(vise.native.call, "VISE::_CREATE_PED", "u64,v3,f32->i32", hash, x, y, z, heading)
        if not okc then
            L.release_model(hash)
            return nil, "The game refused it"
        end
        taken = r
        if taken == 1 then
            break
        end
        L.wait(0)
    end
    if taken ~= 1 then
        L.release_model(hash)
        return nil, "busy, try again"
    end
    local found = nil
    local waited = 0
    while waited < 10000 do
        L.wait(50)
        waited += 50
        found = find_ped(hash, x, y, z, 6, known, false)
        if found ~= nil then
            break
        end
    end
    L.release_model(hash)
    if found == nil then
        return nil, "Not loaded in 10 s"
    end
    IL.keep(found)
    IL.visible(found, true)
    return found, nil
end

local function find_vehicle(hash: string, x: number, y: number, z: number, r: number, known: { [string]: boolean }, mark: boolean): string?
    local want = IL.low32(hash)
    local function cand(h: any): boolean
        return type(h) == "string" and h ~= IL.ZERO_H and not known[h] and L.handle_ok(h) and L.exists(h)
            and IL.low32(IL.model_of(h)) == want
    end
    local me = L.ped()
    if me ~= nil then
        local list, seen = {}, {}
        read_list(false, me, list, seen, 200)
        for _, h in ipairs(list) do
            if cand(h) then
                local vx, vy, vz = L.coords(h)
                if vx ~= nil and IL.dist(vx :: number, vy :: number, vz :: number, x, y, z) <= r then
                    if mark then
                        known[h] = true
                    else
                        return h
                    end
                end
            end
        end
    end
    local ok, h = pcall(vise.native.call, "VEHICLE::GET_CLOSEST_VEHICLE", "v3,f32,u64,i32->h", x, y, z, r, hash, 70)
    if ok and cand(h) then
        if mark then
            known[h] = true
        else
            return h
        end
    end
    return nil
end

-- Spawns a vehicle (VISE::_CREATE_VEHICLE gives no handle: found by model near the point). Job only.
function IL.spawn_vehicle(model: string, x: number, y: number, z: number, heading: number): (string?, string?)
    if not L.can_wait() then
        return nil, "Not possible right now"
    end
    local ok, hash = L.request_model(model, 8000)
    if not ok then
        return nil, tostring(hash)
    end
    local known = {}
    find_vehicle(hash, x, y, z, 12, known, true)
    local taken = 0
    for _ = 1, 40 do
        local okc, r = pcall(vise.native.call, "VISE::_CREATE_VEHICLE", "u64,v3,f32->i32", hash, x, y, z, heading)
        if not okc then
            L.release_model(hash)
            return nil, "The game refused it"
        end
        taken = r
        if taken ~= 0 then
            break
        end
        L.wait(0)
    end
    if taken ~= 1 then
        L.release_model(hash)
        return nil, if taken == -1 then "The game refused it" else "busy, try again"
    end
    local found = nil
    local waited = 0
    while waited < 8000 do
        L.wait(100)
        waited += 100
        found = find_vehicle(hash, x, y, z, 12, known, false)
        if found ~= nil then
            break
        end
    end
    L.wait(300)
    L.release_model(hash)
    if found == nil then
        return nil, "Not loaded in 10 s"
    end
    IL.keep(found)
    return found, nil
end

-- Spawns a prop (static, origin exactly at the point; fun_lib.luau spawn_object). Job only.
function IL.spawn_object(model: string, x: number, y: number, z: number): (string?, string?)
    if not L.can_wait() then
        return nil, "Not possible right now"
    end
    local ok, hash = L.request_model(model, 8000)
    if not ok then
        return nil, tostring(hash)
    end
    local want = IL.low32(hash)
    local known: { [string]: boolean } = {}
    local function look(mark: boolean): string?
        for _, mission in ipairs({ true, false }) do
            local okc, h = pcall(vise.native.call, "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", x, y, z, 3.0, hash, 0, mission)
            if okc and type(h) == "string" and h ~= IL.ZERO_H and not known[h] and L.handle_ok(h) and L.exists(h)
                and IL.low32(IL.model_of(h)) == want then
                if mark then
                    known[h] = true
                else
                    return h
                end
            end
        end
        return nil
    end
    look(true)
    local taken = 0
    for _ = 1, 40 do
        local okc, r = pcall(vise.native.call, "VISE::_CREATE_OBJECT", "u64,v3,b->i32", hash, x, y, z, false)
        if not okc then
            L.release_model(hash)
            return nil, "The game refused it"
        end
        taken = r
        if taken == 1 then
            break
        end
        L.wait(0)
    end
    if taken ~= 1 then
        L.release_model(hash)
        return nil, "busy, try again"
    end
    local found = nil
    local waited = 0
    while waited < 10000 do
        L.wait(50)
        waited += 50
        found = look(false)
        if found ~= nil then
            break
        end
    end
    L.release_model(hash)
    if found == nil then
        return nil, "Not loaded in 10 s"
    end
    IL.keep(found)
    return found, nil
end

----------------------------------------------------------------------------- markers and labels

local PX = buffer.create(16)
local PY = buffer.create(16)

local function w2s(x: number, y: number, z: number): (number?, number?)
    local ok, on = pcall(vise.native.call, "GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD", "v3,buf,buf->b", x, y, z, PX, PY)
    if not ok or on ~= true then
        return nil, nil
    end
    local sx, sy = buffer.readf32(PX, 0), buffer.readf32(PY, 0)
    if sx ~= sx or sy ~= sy or sx < 0 or sx > 1 or sy < 0 or sy > 1 then
        return nil, nil
    end
    return sx, sy
end

local LIFT = { peds = 1.15, vehs = 1.6, objs = 0.7 }

IL.frame = nil :: any

-- label text per handle, refreshed once a second (names need a native each)
local mark_lab: { [string]: { t: number, s: string } } = {}
local mark_lab_n = 0

local function marker_label(k: string, h: string): string
    local now = IL.now()
    local c = mark_lab[h]
    if c ~= nil and now - c.t < 1.0 then
        return c.s
    end
    if c == nil then
        mark_lab_n += 1
        if mark_lab_n > 200 then
            table.clear(mark_lab)
            mark_lab_n = 1
        end
    end
    local s = IL.label_text(k, h)
    mark_lab[h] = { t = now, s = s }
    return s
end

-- Projects the markers of the open kind on the tick (natives); the overlay draws IL.frame.
function IL.markers_tick()
    local k = IL.current_kind()
    if k == nil then
        IL.frame = nil
        return
    end
    local items = {}
    local mx, my, mz = L.coords()
    if mx == nil then
        IL.frame = nil
        return
    end
    local done: { [string]: boolean } = {}
    local function add(h: string, sel: boolean)
        if done[h] or #items >= 20 then
            return
        end
        done[h] = true
        local x, y, z = L.coords(h)
        if x == nil or y == nil or z == nil then
            return
        end
        local d = IL.dist(x, y, z, mx :: number, my :: number, mz :: number)
        if not sel and d > 80 then
            return
        end
        local sx, sy = w2s(x, y, z + LIFT[k])
        if sx == nil then
            return
        end
        table.insert(items, { sx, sy, marker_label(k, h) .. string.format("  %d m", math.floor(d + 0.5)), sel })
    end
    for _, h in ipairs(IL.selected(k)) do
        add(h, true)
    end
    -- the list is sorted nearest first; look at its first 30 only (two natives each, every tick)
    for i, e in ipairs(K[k].list) do
        if i > 30 or #items >= 20 then
            break
        end
        add(e.h, IL.is_selected(k, e.h))
    end
    IL.frame = { items = items }
end

local function draw_markers()
    local f = IL.frame
    if f == nil or #f.items == 0 then
        return
    end
    local ok, vw, vh = pcall(vise.ui.viewport_size)
    if not ok or type(vw) ~= "number" or type(vh) ~= "number" or vw < 100 or vh < 100 then
        return
    end
    local s = vh / 1080
    for _, it in ipairs(f.items) do
        local x, y = it[1] * vw, it[2] * vh
        local text = it[3]
        local w = 0
        local okm, mw = pcall(vise.ui.measure_text, text)
        if okm and type(mw) == "number" then
            w = mw
        end
        if it[4] then
            -- the target arrow: a blue downward triangle above the target
            local a, b = 9 * s, 14 * s
            pcall(vise.ui.draw_line, x - a, y - b, x + a, y - b, 0.18, 0.36, 1.0, 0.95, 3 * s)
            pcall(vise.ui.draw_line, x - a, y - b, x, y, 0.18, 0.36, 1.0, 0.95, 3 * s)
            pcall(vise.ui.draw_line, x + a, y - b, x, y, 0.18, 0.36, 1.0, 0.95, 3 * s)
            pcall(vise.ui.draw_rect, x - w / 2 - 4 * s, y - b - 26 * s, w + 8 * s, 22 * s, 0.05, 0.09, 0.36, 0.8, 4 * s)
            pcall(vise.ui.draw_text, x - w / 2, y - b - 24 * s, text, 1, 1, 1, 1)
        else
            pcall(vise.ui.draw_rect, x - 3 * s, y - 3 * s, 6 * s, 6 * s, 1, 1, 1, 0.8, 3 * s)
            pcall(vise.ui.draw_text, x - w / 2, y - 26 * s, text, 0.85, 0.87, 0.95, 0.85)
        end
    end
end

local wrapper: any = nil

-- wraps ui.luau's draw (render thread) like misc_settings does for its ESP
function IL.install_draw()
    local UI = L.ui
    if type(UI) ~= "table" or UI.__inspector_draw ~= nil or type(UI.draw) ~= "function" then
        return
    end
    local orig = UI.draw
    UI.__inspector_draw = orig
    wrapper = function(view: any, toasts: any)
        pcall(draw_markers)
        return orig(view, toasts)
    end
    UI.draw = wrapper
end

function IL.uninstall_draw()
    local UI = L.ui
    if type(UI) ~= "table" then
        return
    end
    if wrapper ~= nil and UI.draw == wrapper and UI.__inspector_draw ~= nil then
        UI.draw = UI.__inspector_draw
        UI.__inspector_draw = nil
    end
    IL.frame = nil
end

return IL
