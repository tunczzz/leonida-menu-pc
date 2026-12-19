--!strict
-- Leonida Menu (PC) - section "fun": shared helpers for fun.luau, fun_spooner.luau,
-- fun_guards.luau and fun_menu.luau (entity scans, spawning with a handle, blips,
-- forces, camera aim). Loading this module calls no native; every function below is
-- for the script tick (main tick, a job or a timer), as CORE_API.md section 2 says.
--
-- Where the native patterns come from (all for GTA VI 1.0.2.1):
--   * nearby peds / vehicles: PED::GET_PED_NEARBY_PEDS / _VEHICLES write a pointer to the game's
--     own managed array into the first cell of the buffer; the array holds the count at +0x08 (VISE; +0x10 Kerosene fallback)
--     and 16-byte entity handles from +0x28 (Kerosene src/game.cpp scanManaged, MIT; VISE Menu
--     scarlett_runtime.cpp scan_managed_entity_array). Read here with vise.memory.read.
--   * VISE::_CREATE_PED / _CREATE_OBJECT / _CREATE_VEHICLE give no handle: the new entity is
--     found by model near the point asked for (luau-cookbook.md "Putting a Vehicle in the World",
--     section 10; scripts/lib/body_prop.luau finds objects with OBJECT::GET_CLOSEST_OBJECT_OF_TYPE).
--   * the game's async create leaves a new ped invisible until a script shows it (Kerosene game.cpp).
--   * blips: MAP::BLIP_ADD_FOR_ENTITY / REMOVE_BLIP as scripts/lib/game_ui.luau calls them.
--   * camera ray: SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE + GET_SHAPE_TEST_RESULT
--     with four 16-byte out cells (Kerosene engine_vicehook.cpp, VISE Menu trainer.cpp).

local F = {}

F.L = nil :: any -- the core API table, set by fun.luau's init

F.ZERO_H = string.rep("\0", 16)
F.TWO_PI = math.pi * 2

-- explosion tags (VISE Menu explosion_catalog.hpp, binary-verified eExplosionTag of 1.0.2.1)
F.EXP_GRENADE = 0
F.EXP_CAR = 5
F.EXP_FIREWORK = 21
F.EXP_LIGHTNING = 33
F.EXP_ROCKET = 38

-- blip style and colours (scripts/lib/game_ui.luau, VISE Menu natives.hpp blip_const)
F.BLIP_STYLE = 0x85C4987B -- BLIP_STYLE_WAYPOINT, the style this build draws for script blips
F.COLOR_WHITE = 0x41DD2EAF
F.COLOR_YELLOW = 0x96085F9C
F.COLOR_RED = 0x333FC632

F.WALLET = 0x96F2DE61 -- PATHSET_PLAYER_CURRENCY (luau-cookbook.md "Money")

-- entities other parts of the section own (bodyguards, the UFO, zombies ...): kept out of
-- the "nearby" actions. handle -> reason
F.protected = {} :: { [string]: string }

----------------------------------------------------------------------------- small helpers

function F.now(): number
    return F.L.time()
end

-- Delayed calls of this section. VISE allows 64 timers per script and every Leonida section
-- shares one script, so a per-ped L.after (64 peds knocked down) would use them all up and the
-- other sections' timers would fail. This queue runs on the section's tick (F.run_later from
-- fun.luau's on_tick; natives allowed there). At most 512 waiting calls: the oldest go first.
local later_q = {} :: { { at: number, fn: () -> () } }

function F.later(delay_s: number, fn: () -> ())
    if #later_q >= 512 then
        table.remove(later_q, 1)
    end
    table.insert(later_q, { at = F.now() + math.max(0, delay_s), fn = fn })
end

function F.run_later()
    if #later_q == 0 then
        return
    end
    local now = F.now()
    local due = {}
    for i = #later_q, 1, -1 do
        if later_q[i].at <= now then
            table.insert(due, later_q[i].fn)
            table.remove(later_q, i)
        end
    end
    for i = #due, 1, -1 do
        local ok, err = pcall(due[i])
        if not ok then
            F.L.log_once("fun-later", "fun: delayed call failed: " .. F.L.err_text(err))
        end
    end
end

function F.clear_later()
    table.clear(later_q)
end

function F.finite(v: any): boolean
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

function F.rand(a: number, b: number): number
    return a + math.random() * (b - a)
end

function F.dist(ax: number, ay: number, az: number, bx: number, by: number, bz: number): number
    local dx, dy, dz = ax - bx, ay - by, az - bz
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function F.dist2(ax: number, ay: number, bx: number, by: number): number
    local dx, dy = ax - bx, ay - by
    return math.sqrt(dx * dx + dy * dy)
end

-- "0x0123..." in upper case (u64 returns and vise.mm3_64 can differ in case)
function F.norm_hash(h: any): string
    if type(h) ~= "string" then
        return ""
    end
    return string.upper(string.sub(h, 3))
end

-- a joaat value as a signed 32-bit number (for i32 cells)
function F.signed32(v: number): number
    if v >= 2147483648 then
        return v - 4294967296
    end
    return v
end

function F.joaat(s: string): number
    local ok, h = pcall(vise.joaat, s)
    if ok and type(h) == "number" then
        return h
    end
    return 0
end

-- expands the data files' "~" prefix
function F.expand(name: string): string
    if string.sub(name, 1, 1) == "~" then
        return "prop_am_" .. string.sub(name, 2)
    end
    return name
end

-- whitespace-separated words of a data string
function F.words(s: string): { string }
    local out = {}
    for w in string.gmatch(s, "%S+") do
        table.insert(out, w)
    end
    return out
end

function F.handle_ok(h: any): boolean
    return type(h) == "string" and #h == 16 and h ~= F.ZERO_H and F.L.handle_ok(h)
end

function F.exists(h: any): boolean
    return F.handle_ok(h) and F.L.exists(h)
end

----------------------------------------------------------------------------- entity natives

function F.model_of(e: string): string
    local ok, m = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", e)
    if ok and type(m) == "string" then
        return F.norm_hash(m)
    end
    return ""
end

function F.is_ped(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_PED", "h->b", e)
    return ok and yes == true
end

function F.is_vehicle(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_VEHICLE", "h->b", e)
    return ok and yes == true
end

function F.is_object(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_AN_OBJECT", "h->b", e)
    return ok and yes == true
end

function F.is_player(e: string): boolean
    local ok, yes = pcall(vise.native.call, "PED::IS_PED_A_PLAYER", "h->b", e)
    return ok and yes == true
end

function F.is_dead(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_DEAD", "h->b", e)
    return ok and yes == true
end

function F.is_human(e: string): boolean
    local ok, yes = pcall(vise.native.call, "PED::IS_PED_HUMAN", "h->b", e)
    return ok and yes == true
end

function F.is_mission(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", e)
    return ok and yes == true
end

function F.keep(e: string)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", e, true, true)
end

function F.set_coords(e: string, x: number, y: number, z: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", e, x, y, z, false, false, false, -1.0)
end

function F.set_heading(e: string, rad: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", e, rad)
end

function F.set_velocity(e: string, x: number, y: number, z: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VELOCITY", "h,v3->", e, x, y, z)
end

function F.velocity(e: string): (number, number, number)
    -- cell 2 is the component index: -1 = the entity's root (VISE Menu trainer.cpp, binary-verified)
    local ok, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", e, -1)
    if ok and F.finite(x) and F.finite(y) and F.finite(z) then
        return x, y, z
    end
    return 0, 0, 0
end

function F.speed(e: string): number
    local ok, s = pcall(vise.native.call, "ENTITY::GET_ENTITY_SPEED", "h->f32", e)
    if ok and F.finite(s) then
        return s
    end
    return 0
end

function F.freeze(e: string, on: boolean)
    pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", e, on)
end

function F.visible(e: string, on: boolean)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", e, on)
end

function F.collision(e: string, on: boolean)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", e, on, true, false)
end

function F.invincible(e: string, on: boolean)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", e, on)
end

function F.gravity(e: string, on: boolean)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HAS_GRAVITY", "h,b->", e, on)
    if F.is_vehicle(e) then
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_GRAVITY", "h,b->", e, on)
    end
end

-- wakes a physics body up (objects made static, vehicles at rest) - Kerosene sandbox.cpp startBoost
function F.wake(e: string)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_DYNAMIC", "h,b->", e, true)
    pcall(vise.native.call, "PHYSICS::ACTIVATE_PHYSICS", "h->", e)
end

function F.health(e: string): number
    local ok, hp = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEALTH", "h->i32", e)
    if ok and type(hp) == "number" then
        return hp
    end
    return 0
end

function F.set_health(e: string, hp: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HEALTH", "h,i32,h,b,b->", e, math.floor(hp), F.ZERO_H, false, false)
end

function F.max_health(e: string): number
    local ok, hp = pcall(vise.native.call, "ENTITY::GET_ENTITY_MAX_HEALTH", "h->i32", e)
    if ok and type(hp) == "number" and hp > 0 then
        return hp
    end
    return 200
end

function F.explode(x: number, y: number, z: number, tag: number, scale: number, shake: number?)
    pcall(vise.native.call, "FIRE::ADD_EXPLOSION", "v3,i32,f32,b,b,f32->", x, y, z, tag, scale, true, false, shake or 0.5)
end

-- impulse-style push (Kerosene sandbox.cpp push: force type 1, no offset, world direction)
function F.push(e: string, fx: number, fy: number, fz: number)
    pcall(vise.native.call, "ENTITY::APPLY_FORCE_TO_ENTITY", "h,i32,v3,v3,i32,b,b,b,b,b->",
        e, 1, fx, fy, fz, 0, 0, 0, 0, false, true, true, false, true)
end

-- knocks a standing ped over. TASK_KNOCKED_OUT drops its health to 10, so the health it had is
-- given back a moment later (Kerosene sandbox.cpp, super punch). The knockout lasts until the
-- ped's tasks are cleared: with `get_up_s` the ped stands up again after that many seconds
-- (Kerosene sandbox.cpp downedTick: CLEAR_PED_TASKS at Down Time).
function F.knock_down(p: string, keep_alive: boolean, get_up_s: number?)
    pcall(vise.native.call, "PED::SET_PED_CAN_RAGDOLL", "h,b->", p, true)
    local hp = F.health(p)
    pcall(vise.native.call, "TASK::TASK_KNOCKED_OUT", "h,i32,b->", p, 0, false)
    if keep_alive and hp > 10 then
        F.later(0.4, function()
            if F.exists(p) and not F.is_dead(p) and F.health(p) < hp then
                F.set_health(p, hp)
            end
        end)
    end
    if get_up_s ~= nil and get_up_s > 0 then
        F.later(get_up_s, function()
            if F.exists(p) and not F.is_dead(p) then
                pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", p, false)
            end
        end)
    end
end

function F.clear_tasks(p: string)
    pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", p, false)
end

function F.clear_tasks_now(p: string)
    pcall(vise.native.call, "TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", p, false, false)
end

function F.block_events(p: string, on: boolean)
    pcall(vise.native.call, "PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", p, on)
end

function F.combat(p: string, target: string)
    pcall(vise.native.call, "TASK::TASK_COMBAT_PED", "h,h,u32,i32,i32,i32->", p, target, 0, 0, 0, 0)
end

function F.in_combat_with(p: string, target: string): boolean
    local ok, yes = pcall(vise.native.call, "PED::IS_PED_IN_COMBAT", "h,h->b", p, target)
    return ok and yes == true
end

-- always fights, fights armed peds with its fists, never flees (Kerosene sandbox.cpp zombies)
function F.fighter(p: string)
    pcall(vise.native.call, "PED::SET_PED_COMBAT_ATTRIBUTES", "h,i32,b->", p, 46, true)
    pcall(vise.native.call, "PED::SET_PED_COMBAT_ATTRIBUTES", "h,i32,b->", p, 5, true)
    pcall(vise.native.call, "PED::SET_PED_FLEE_ATTRIBUTES", "h,i32,b->", p, 0, false)
end

function F.give_weapon(p: string, weapon: number): boolean
    local ok, r = pcall(vise.native.call, "VISE::_GIVE_ITEM_TO_PED", "h,u32,i32->i32", p, weapon, 1)
    return ok and r == 1
end

function F.equip(p: string, weapon: number)
    pcall(vise.native.call, "WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", p, weapon, true, 0, false, false, 0)
end

function F.fists(p: string)
    local ok, w = pcall(vise.native.call, "WEAPON::_GET_DEFAULT_UNARMED_WEAPON_HASH", "h->u32", p)
    if ok and type(w) == "number" and w ~= 0 then
        F.equip(p, w)
    end
end

-- the vehicle the player sits in (nil on foot)
function F.my_vehicle(): string?
    return F.L.vehicle()
end

-- the vehicle the player used last (nil when none); kept out of anything that deletes vehicles
function F.last_vehicle(): string?
    local ok, v = pcall(vise.native.call, "PLAYER::GET_PLAYERS_LAST_VEHICLE", "->h")
    if ok and F.handle_ok(v) and F.L.exists(v) then
        return v
    end
    return nil
end

-- the driver of a vehicle (nil when empty)
function F.driver(v: string): string?
    local ok, p = pcall(vise.native.call, "VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", v, -1)
    if ok and F.handle_ok(p) and F.L.exists(p) then
        return p
    end
    return nil
end

----------------------------------------------------------------------------- deleting

local function handle_buffer(h: string): buffer
    local b = buffer.create(16)
    buffer.writestring(b, 0, h, 16)
    return b
end

-- deletes any entity (claims it as a mission entity first; the core's helper)
function F.delete(e: string): boolean
    if not F.exists(e) then
        F.protected[e] = nil
        return true
    end
    if e == F.L.ped() then
        -- the ped you control (a Spooner ped after Edit entity > Possess this ped): never deleted
        F.protected[e] = nil
        return false
    end
    local gone = F.L.delete(e)
    if not gone and F.is_object(e) then
        pcall(vise.native.call, "OBJECT::DELETE_OBJECT", "buf->", handle_buffer(e))
        gone = not F.L.exists(e)
    end
    F.L.untrack(e)
    F.protected[e] = nil
    return gone
end

----------------------------------------------------------------------------- nearby scans

local NEAR_BUF = buffer.create(64)

-- Reads one of the game's nearby lists of ped `who` into `out` (new handles only).
-- false when the list could not be read at all.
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
    if not ok then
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
    -- VISE's in-game layout (re-deep world-time-density section 6): count at +0x08, element
    -- size 16 at +0x10; Kerosene's reading (count at +0x10) only as the fallback.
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
        if h ~= F.ZERO_H and not seen[h] and vise.native.handle_valid(h) then
            seen[h] = true
            table.insert(out, h)
            if #out >= cap then
                break
            end
        end
    end
    return true
end
F.read_list = read_list

local cache = { t = -100, peds = {} :: { string }, vehs = {} :: { string } }

-- Every ped and vehicle the game knows near the player: the player's own lists plus the
-- lists of a few peds found there (each ped has one; they reach past the player's own, about
-- 16 entries - Kerosene game.cpp pedsNear). Refreshed at most every 0.3 s.
function F.scan(): ({ string }, { string })
    local t = F.now()
    if t - cache.t < 0.3 then
        return cache.peds, cache.vehs
    end
    cache.t = t
    local peds, vehs = {}, {}
    local seenp, seenv = {}, {}
    local me = F.L.ped()
    if me ~= nil then
        seenp[me] = true
        read_list(true, me, peds, seenp, 160)
        read_list(false, me, vehs, seenv, 120)
        local i, hops = 1, 0
        while i <= #peds and hops < 10 do
            local p = peds[i]
            if i % 2 == 1 and F.L.exists(p) then
                read_list(true, p, peds, seenp, 160)
                read_list(false, p, vehs, seenv, 120)
                hops += 1
            end
            i += 1
        end
    end
    cache.peds, cache.vehs = peds, vehs
    return peds, vehs
end

function F.forget_scan()
    cache.t = -100
end

export type Near = { h: string, x: number, y: number, z: number, d: number }

-- Peds (kind "peds") or vehicles ("vehs") within `radius` m of the player (or of x, y, z),
-- nearest first, at most `cap`. Never the player, the player's vehicle or a protected entity.
-- opts: { alive = true (peds that are not dead), humans = true, include_protected = true,
--         no_mission = true (leave mission / story entities out) }
function F.nearby(kind: string, radius: number, cap: number, opts: any?, cx: number?, cy: number?, cz: number?): { Near }
    local o = opts or {}
    local peds, vehs = F.scan()
    local list = if kind == "peds" then peds else vehs
    local x0, y0, z0 = cx, cy, cz
    if x0 == nil then
        x0, y0, z0 = F.L.coords()
    end
    local out = {}
    if x0 == nil or y0 == nil or z0 == nil then
        return out
    end
    local me = F.L.ped()
    local mine = F.my_vehicle()
    for _, h in ipairs(list) do
        if h ~= me and h ~= mine and (o.include_protected or F.protected[h] == nil) and F.L.exists(h) then
            local x, y, z = F.L.coords(h)
            if x ~= nil and y ~= nil and z ~= nil then
                local d = F.dist(x, y, z, x0 :: number, y0 :: number, z0 :: number)
                if d <= radius then
                    local ok = true
                    if kind == "peds" then
                        if F.is_player(h) then
                            ok = false
                        elseif o.alive and F.is_dead(h) then
                            ok = false
                        elseif o.humans and not F.is_human(h) then
                            ok = false
                        end
                    end
                    if ok and o.no_mission and F.is_mission(h) then
                        ok = false -- a story / mission character (tasking it can break the mission)
                    end
                    if ok then
                        table.insert(out, { h = h, x = x, y = y, z = z, d = d })
                    end
                end
            end
        end
    end
    table.sort(out, function(a: Near, b: Near): boolean
        return a.d < b.d
    end)
    while #out > cap do
        table.remove(out)
    end
    return out
end

----------------------------------------------------------------------------- camera aim

-- unit direction of a gameplay camera rotation (radians in 1.0.2.1)
function F.cam_dir(): (number, number, number)
    local ok, rx, _ry, rz = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if not ok or not F.finite(rx) or not F.finite(rz) then
        local fx, fy, fz = F.L.forward()
        return fx or 0, fy or 1, fz or 0
    end
    local cp = math.cos(rx)
    return -math.sin(rz) * cp, math.cos(rz) * cp, math.sin(rx)
end

function F.cam_pos(): (number?, number?, number?)
    local ok, x, y, z = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_COORD", "->v3")
    if ok and F.finite(x) and F.finite(y) and F.finite(z) then
        return x, y, z
    end
    return F.L.coords()
end

local RAY_HIT = buffer.create(16)
local RAY_END = buffer.create(16)
local RAY_NORMAL = buffer.create(16)
local RAY_ENT = buffer.create(16)

-- A line-of-sight probe; returns hit, x, y, z, entity handle
function F.ray(x1: number, y1: number, z1: number, x2: number, y2: number, z2: number, ignore: string?): (boolean, number, number, number, string?)
    local ok, h = pcall(vise.native.call, "SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE", "v3,v3,i32,h,i32->i32",
        x1, y1, z1, x2, y2, z2, -1, ignore or F.ZERO_H, 7)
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
    if not F.finite(hx) or not F.finite(hy) or not F.finite(hz) then
        return false, x2, y2, z2, nil
    end
    local ent = buffer.readstring(RAY_ENT, 0, 16)
    return true, hx, hy, hz, if ent ~= F.ZERO_H then ent else nil
end

-- Where the camera looks: the first thing hit within `range` m, else the point at `range`.
function F.aim_point(range: number): (number?, number?, number?, string?)
    local cx, cy, cz = F.cam_pos()
    if cx == nil or cy == nil or cz == nil then
        return nil, nil, nil, nil
    end
    local dx, dy, dz = F.cam_dir()
    local hit, x, y, z, ent = F.ray(cx, cy, cz, cx + dx * range, cy + dy * range, cz + dz * range, F.L.ped())
    if hit then
        return x, y, z, ent
    end
    return cx + dx * range, cy + dy * range, cz + dz * range, nil
end

local GZ = buffer.create(16)
local GN = buffer.create(16)

-- ground height under x, y (probe from 1000 m like Kerosene groundZ); nil when unknown
function F.ground_z(x: number, y: number): number?
    buffer.fill(GZ, 0, 0)
    buffer.fill(GN, 0, 0)
    local ok, found = pcall(vise.native.call, "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", x, y, 1000.0, GZ, GN)
    if ok and found == true then
        local z = buffer.readf32(GZ, 0)
        if F.finite(z) then
            return z
        end
    end
    return nil
end

----------------------------------------------------------------------------- blips

function F.add_blip(e: string, colour: number?): number?
    local ok, id = pcall(vise.native.call, "MAP::BLIP_ADD_FOR_ENTITY", "u32,h,u32,i32,v3,b->i32",
        F.BLIP_STYLE, e, 0, 0, 0, 0, 0, false)
    if not ok or type(id) ~= "number" or id == 0 then
        return nil
    end
    pcall(vise.native.call, "MAP::_BLIP_OVERRIDE_COLOUR", "i32,b,u32->b", id, true, colour or F.COLOR_WHITE)
    return id
end

function F.remove_blip(id: number?)
    if type(id) ~= "number" or id == 0 then
        return
    end
    local b = buffer.create(4)
    buffer.writei32(b, 0, id)
    pcall(vise.native.call, "MAP::REMOVE_BLIP", "buf->", b)
end

function F.blip_pos(id: number): (number?, number?, number?)
    local ok, x, y, z = pcall(vise.native.call, "MAP::GET_BLIP_COORDS", "i32->v3", id)
    if ok and F.finite(x) and F.finite(y) and F.finite(z) then
        return x, y, z
    end
    return nil, nil, nil
end

----------------------------------------------------------------------------- spawning (jobs only)

local CLOSEST = buffer.create(16)

local function ped_candidate(h: string, model: string, known: { [string]: boolean }): boolean
    if h == F.ZERO_H or known[h] or not F.L.handle_ok(h) or not F.L.exists(h) then
        return false
    end
    if h == F.L.ped() or F.is_player(h) then
        return false
    end
    return F.model_of(h) == model
end

-- a ped of `model` near x, y, z that is not in `known` (nil when none yet)
local function find_ped(model: string, x: number, y: number, z: number, r: number, known: { [string]: boolean }, mark: boolean): string?
    buffer.fill(CLOSEST, 0, 0)
    local ok, got = pcall(vise.native.call, "PED::GET_CLOSEST_PED", "v3,f32,b,b,buf,b,b,b,b->b",
        x, y, z, r, true, true, CLOSEST, false, false, false, false)
    if ok and got == true then
        local h = buffer.readstring(CLOSEST, 0, 16)
        if ped_candidate(h, model, known) then
            if mark then
                known[h] = true
            else
                return h
            end
        end
    end
    local me = F.L.ped()
    if me ~= nil then
        local list, seen = {}, {}
        read_list(true, me, list, seen, 200)
        for _, h in ipairs(list) do
            if ped_candidate(h, model, known) then
                local px, py, pz = F.L.coords(h)
                if px ~= nil and py ~= nil and pz ~= nil and F.dist2(px, py, x, y) <= r + 2 and math.abs(pz - z) < r + 40 then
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

-- Spawns a ped (or animal) and returns its handle. Job only (it waits). The model name or
-- "0x..." hash; heading in radians. Returns nil, reason on failure.
function F.spawn_ped(model: string, x: number, y: number, z: number, heading: number, timeout_ms: number?): (string?, string?)
    local L = F.L
    if not L.can_wait() then
        return nil, "Not possible right now"
    end
    local ok, hash = L.request_model(model, 8000)
    if not ok then
        return nil, hash
    end
    local want = F.norm_hash(hash)
    local known = {}
    find_ped(want, x, y, z, 6, known, true)
    local taken = 0
    for _ = 1, 40 do
        local okc, r = pcall(vise.native.call, "VISE::_CREATE_PED", "u64,v3,f32->i32", hash, x, y, z, heading)
        if not okc then
            L.release_model(hash)
            return nil, "The game refused it (" .. L.err_text(r) .. ")"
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
    local limit = timeout_ms or 10000
    while waited < limit do
        L.wait(50)
        waited += 50
        found = find_ped(want, x, y, z, 6, known, false)
        if found ~= nil then
            break
        end
    end
    L.release_model(hash)
    if found == nil then
        return nil, "Not loaded in 10 s"
    end
    F.keep(found)
    F.visible(found, true)
    return found, nil
end

local function object_candidate(h: any, model: string, known: { [string]: boolean }): boolean
    return type(h) == "string" and h ~= F.ZERO_H and not known[h] and F.L.handle_ok(h) and F.L.exists(h)
        and F.model_of(h) == model
end

local function find_object(hash: string, x: number, y: number, z: number, r: number, known: { [string]: boolean }, mark: boolean): string?
    local want = F.norm_hash(hash)
    for _, mission in ipairs({ true, false }) do
        local ok, h = pcall(vise.native.call, "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", x, y, z, r, hash, 0, mission)
        if ok and object_candidate(h, want, known) then
            if mark then
                known[h] = true
            else
                return h
            end
        end
    end
    return nil
end

-- Spawns a prop and returns its handle. Job only. It is asked for as a static prop (the game
-- puts its origin exactly at the point asked for, scripts/lib/body_prop.luau); `physics`
-- wakes it up afterwards so it falls and can be pushed.
function F.spawn_object(model: string, x: number, y: number, z: number, physics: boolean, timeout_ms: number?): (string?, string?)
    local L = F.L
    if not L.can_wait() then
        return nil, "Not possible right now"
    end
    local ok, hash = L.request_model(model, 8000)
    if not ok then
        return nil, hash
    end
    local known = {}
    find_object(hash, x, y, z, 3, known, true)
    local taken = 0
    for _ = 1, 40 do
        local okc, r = pcall(vise.native.call, "VISE::_CREATE_OBJECT", "u64,v3,b->i32", hash, x, y, z, false)
        if not okc then
            L.release_model(hash)
            return nil, "The game refused it (" .. L.err_text(r) .. ")"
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
    local limit = timeout_ms or 10000
    while waited < limit do
        L.wait(50)
        waited += 50
        found = find_object(hash, x, y, z, 3, known, false)
        if found ~= nil then
            break
        end
    end
    L.release_model(hash)
    if found == nil then
        return nil, "Not loaded in 10 s"
    end
    F.keep(found)
    if physics then
        F.wake(found)
    end
    return found, nil
end

local function vehicle_candidate(h: any, model: string, known: { [string]: boolean }): boolean
    return type(h) == "string" and h ~= F.ZERO_H and not known[h] and F.L.handle_ok(h) and F.L.exists(h)
        and F.model_of(h) == model
end

local function find_vehicle(hash: string, x: number, y: number, z: number, r: number, known: { [string]: boolean }, mark: boolean): string?
    local want = F.norm_hash(hash)
    local me = F.L.ped()
    if me ~= nil then
        local list, seen = {}, {}
        read_list(false, me, list, seen, 200)
        for _, h in ipairs(list) do
            if vehicle_candidate(h, want, known) then
                local vx, vy, vz = F.L.coords(h)
                if vx ~= nil and vy ~= nil and vz ~= nil and F.dist(vx, vy, vz, x, y, z) <= r then
                    if mark then
                        known[h] = true
                    else
                        return h
                    end
                end
            end
        end
    end
    -- the flags VISE Menu passes (Kerosene game.cpp, tested in game 2026-11-30)
    local ok, h = pcall(vise.native.call, "VEHICLE::GET_CLOSEST_VEHICLE", "v3,f32,u64,i32->h", x, y, z, r, hash, 70)
    if ok and vehicle_candidate(h, want, known) then
        if mark then
            known[h] = true
        else
            return h
        end
    end
    return nil
end

-- Spawns a vehicle with VISE::_CREATE_VEHICLE and finds it. Job only.
function F.spawn_vehicle(model: string, x: number, y: number, z: number, heading: number): (string?, string?)
    local L = F.L
    if not L.can_wait() then
        return nil, "Not possible right now"
    end
    local ok, hash = L.request_model(model, 8000)
    if not ok then
        return nil, hash
    end
    local known = {}
    find_vehicle(hash, x, y, z, 12, known, true)
    local taken = 0
    for _ = 1, 40 do
        local okc, r = pcall(vise.native.call, "VISE::_CREATE_VEHICLE", "u64,v3,f32->i32", hash, x, y, z, heading)
        if not okc then
            L.release_model(hash)
            return nil, "The game refused it (" .. L.err_text(r) .. ")"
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
    L.wait(500)
    L.release_model(hash)
    if found == nil then
        return nil, "Not loaded in 10 s"
    end
    F.keep(found)
    return found, nil
end

----------------------------------------------------------------------------- outfits

-- Clothing tags removed by the strip rows (VISE Menu object_ped_catalog.hpp kWardrobeStripTags).
local STRIP_TAGS = { "outfits", "hats", "eyewear", "masks", "shirts_full", "coats", "pants", "boots", "accessories", "jewelry" }

local strip_colls = {} :: { [number]: boolean } -- collections applied, released 2 s later

-- Takes a ped's clothes off through an outfit collection: copy the ped's outfit, remove the
-- clothing tags, force the collection back onto the ped (VISE Menu trainer.cpp / scarlett_runtime.cpp
-- strip path). The collection is released 2 s later, never on the same tick as the apply.
function F.strip(p: string): boolean
    pcall(vise.native.call, "PED::KNOCK_OFF_PED_PROP", "h,b,b,b,b->", p, false, true, true, true)
    local ok, coll = pcall(vise.native.call, "MISC::_REQUEST_OUTFIT_COLLECTION", "->u32")
    if not ok or type(coll) ~= "number" or bit32.band(coll, 0xFFFF) == 0xFFFF then
        return false
    end
    local c = F.signed32(coll)
    local okc, copied = pcall(vise.native.call, "MISC::_COPY_PED_OUTFIT_TO_COLLECTION", "h,i32->b", p, c)
    local removed = 0
    if okc and copied == true then
        for _, tag in ipairs(STRIP_TAGS) do
            -- one item per call, false once none with the tag is left (model_anim's coll_remove_tag)
            local th = F.signed32(F.joaat(tag))
            for _ = 1, 16 do
                local okr, r = pcall(vise.native.call, "MISC::_REMOVE_OUTFIT_COLLECTION_ITEMS_WITH_TAG", "i32,i32->b", c, th)
                if not okr or r ~= true then
                    break
                end
                removed += 1
            end
        end
    end
    local applied = false
    if removed > 0 then
        local oka, a = pcall(vise.native.call, "MISC::_FORCE_APPLY_OUTFIT_AND_OVERRIDES_FROM_COLLECTION_TO_PED", "i32,u64,h,u64,u64,i32->b",
            c, 0, p, 0, 0, 0)
        applied = oka and a == true
        if not applied then
            local okb, b = pcall(vise.native.call, "MISC::_FORCE_APPLY_OUTFIT_FROM_COLLECTION_TO_PED", "i32,u64,h,i32->b", c, 0, p, 0)
            applied = okb and b == true
        end
    end
    if removed == 0 then
        pcall(vise.native.call, "MISC::_RELEASE_OUTFIT_COLLECTION", "i32->", c)
        return false
    end
    strip_colls[c] = true
    F.later(2, function()
        if strip_colls[c] then
            strip_colls[c] = nil
            pcall(vise.native.call, "MISC::_RELEASE_OUTFIT_COLLECTION", "i32->", c)
        end
    end)
    return applied
end

-- section unload: every collection still waiting for its release goes now
function F.release_strips()
    for c, _ in pairs(strip_colls) do
        pcall(vise.native.call, "MISC::_RELEASE_OUTFIT_COLLECTION", "i32->", c)
    end
    table.clear(strip_colls)
end

----------------------------------------------------------------------------- v0.7 helpers

-- Row icon of the v0.7 spec (a 32-bit icon hash such as "0xe698271c"). The rows keep the hash in
-- opts.icon_hash; opts.icon (the glyph the drawing code shows) is only set when the core offers a
-- mapping, L.icon_glyph(hash) -> string?, so an unmapped hash is never drawn as text.
function F.icon(hash: string): string?
    local L = F.L
    if L ~= nil and type(L.icon_glyph) == "function" then
        local ok, g = pcall(L.icon_glyph, hash)
        if ok and type(g) == "string" and g ~= "" then
            return g
        end
    end
    return nil
end

-- the map waypoint (nil when none is set); z is 0 when the game gives none
function F.waypoint(): (number?, number?, number?)
    local ok, active = pcall(vise.native.call, "MAP::IS_WAYPOINT_ACTIVE", "->b")
    if not ok or active ~= true then
        return nil, nil, nil
    end
    local okc, x, y, z = pcall(vise.native.call, "MAP::_GET_WAYPOINT_COORDS", "->v3")
    if okc and F.finite(x) and F.finite(y) then
        return x, y, if F.finite(z) then z else 0
    end
    return nil, nil, nil
end

-- explosion with the audible / invisible choice (Chaos > Waypoint blasts "Invisible")
function F.explode_ex(x: number, y: number, z: number, tag: number, scale: number, invisible: boolean, shake: number?)
    pcall(vise.native.call, "FIRE::ADD_EXPLOSION", "v3,i32,f32,b,b,f32->", x, y, z, tag, scale, true, invisible, shake or 0.5)
end

local DIM_MIN = buffer.create(16)
local DIM_MAX = buffer.create(16)

-- Model bounding box: min x, y, z, max x, y, z in metres (MISC::GET_MODEL_DIMENSIONS, verified
-- x64 ABI: the model key is a full 64-bit cell, two Vector3 out-pointers). nil when unknown.
function F.model_dims(model_hash: string): (number?, number?, number?, number?, number?, number?)
    buffer.fill(DIM_MIN, 0, 0)
    buffer.fill(DIM_MAX, 0, 0)
    local ok = pcall(vise.native.call, "MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", model_hash, DIM_MIN, DIM_MAX)
    if not ok then
        return nil, nil, nil, nil, nil, nil
    end
    local x1, y1, z1 = buffer.readf32(DIM_MIN, 0), buffer.readf32(DIM_MIN, 4), buffer.readf32(DIM_MIN, 8)
    local x2, y2, z2 = buffer.readf32(DIM_MAX, 0), buffer.readf32(DIM_MAX, 4), buffer.readf32(DIM_MAX, 8)
    for _, v in ipairs({ x1, y1, z1, x2, y2, z2 }) do
        if not F.finite(v) or math.abs(v) > 500 then
            return nil, nil, nil, nil, nil, nil
        end
    end
    if x2 - x1 <= 0 and y2 - y1 <= 0 and z2 - z1 <= 0 then
        return nil, nil, nil, nil, nil, nil
    end
    return x1, y1, z1, x2, y2, z2
end

-- Trailer models of the v0.7 vehicle table (class "Trailers", docs/v07/data/vehicle_models.json):
-- 64-bit model keys in the upper-case form F.model_of returns.
F.TRAILERS = {
    ["812159B63354BDF5"] = "Advert Trailer", ["95419D130DB9CFC8"] = "Baggage Trailer 1",
    ["5206C866C9A12887"] = "Baggage Trailer 2", ["36A5593334CF0B3A"] = "Bale Trailer",
    ["C6046E50D9AAB079"] = "Boat Trailer 1", ["B237161F01B3A9AD"] = "Boat Trailer 2",
    ["3D4C96A3B2BD14FE"] = "Boat Trailer 3", ["5E5E5958D4AD69D2"] = "Boat Trailer 4",
    ["E9C20F736C4ECA84"] = "Boat Trailer 5", ["8AB3B730A31FA764"] = "Box Trailer",
    ["1AE7FB9402B19C09"] = "Car Trailer", ["C7D11853C8F8DDBD"] = "Food Trailer",
    ["1D8B67FC5923E749"] = "Freight Trailer", ["4B07DB8965F39AB4"] = "Fuel Trailer",
    ["482842F930E9CB85"] = "Generator Trailer", ["524EE43F28963650"] = "Gooseneck Trailer",
    ["E629C6719A92536F"] = "Grain Trailer", ["DB8CB92A4CBA3353"] = "Jet Fuel Trailer",
    ["590D9A862B150F3B"] = "Livestock Trailer", ["DDAEB6DEB3F0CBDA"] = "Motorbike Trailer",
    ["2E6077A8514A5F6C"] = "Quad Trailer", ["FE29572E616C25AD"] = "Semi Trailer",
    ["7D26ACDBD3BCB481"] = "Small Trailer", ["FD51227D82ADB62F"] = "Smoker Trailer",
    ["8FFF5E427EB5B1CE"] = "Tipper Trailer", ["8970C692A0DAE75C"] = "ULD Trailer 1",
    ["15A062E3FD993486"] = "ULD Trailer 2", ["7B4E1D9F1CB85552"] = "Wyman Trailer",
} :: { [string]: string }

function F.is_trailer(v: string): boolean
    return F.TRAILERS[F.model_of(v)] ~= nil
end

-- attached to anything at all (a parent deleted or detached elsewhere leaves it loose)
function F.is_attached(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_ATTACHED", "h->b", e)
    return ok and yes == true
end

-- The nearest trailer within `r` m of x, y, z (default: the player); `skip` is left out. `deep`
-- (an action, not a tick) also asks the game for the closest vehicle of each trailer model, for
-- trailers the nearby lists do not reach (28 calls).
function F.nearest_trailer(r: number, skip: string?, deep: boolean?, cx: number?, cy: number?, cz: number?): string?
    for _, v in ipairs(F.nearby("vehs", r, 48, nil, cx, cy, cz)) do
        if v.h ~= skip and F.is_trailer(v.h) then
            return v.h
        end
    end
    if not deep then
        return nil
    end
    local x0, y0, z0 = cx, cy, cz
    if x0 == nil then
        x0, y0, z0 = F.L.coords()
    end
    if x0 == nil or y0 == nil or z0 == nil then
        return nil
    end
    local best, best_d = nil, math.huge
    for key, _ in pairs(F.TRAILERS) do
        local ok, h = pcall(vise.native.call, "VEHICLE::GET_CLOSEST_VEHICLE", "v3,f32,u64,i32->h", x0, y0, z0, r, "0x" .. key, 70)
        if ok and F.handle_ok(h) and h ~= skip and F.L.exists(h) then
            local x, y, z = F.L.coords(h)
            if x ~= nil and y ~= nil and z ~= nil then
                local d = F.dist(x, y, z, x0 :: number, y0 :: number, z0 :: number)
                if d < best_d then
                    best, best_d = h, d
                end
            end
        end
    end
    return best
end

return F
