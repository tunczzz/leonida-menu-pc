-- Leonida Menu (PC) - section "world": Teleport, World Menu (Weather, Time, Water, Traffic, Ped god mode,
-- Clear area) and their sub pages, as in Leonida v0.7. Contract: docs/CORE_API.md. Rows, labels, defaults,
-- ranges and icons: docs/v07/spec_v07.json (section `world`). Per-row notes: docs/sections_v07/world.md.
-- The Particles pages are world_ipl.luau's; IPL Menu, Inspector, Sky & Physics, Chaos & Zombies,
-- Alien & UFO and Saved locations are other sections' pages linked from here.
--
-- Proven PC usage this file follows (natives and argument patterns):
--   * Teleport landing (hold over the spot, stream collision, probe the ground from 1000 m,
--     water surface, put back where you were if no ground came): Kerosene src/teleport.cpp (MIT)
--     and VISE scripts/examples/leonida_tour.luau, vise_trainer.luau (waypoint pair).
--   * Nearby peds / vehicles: the game's managed array behind PED::GET_PED_NEARBY_PEDS /
--     _VEHICLES (first cell = pointer, count at +0x08 (VISE; +0x10 Kerosene fallback), 16-byte handles from +0x28), read with
--     vise.memory.read: Kerosene src/game.cpp (scanManaged), src/world.cpp (Clear Area hops).
--   * Live map blips: MAP::_GET_RADAR_BLIPS_BY_CATEGORY gives the same managed arrays (8 cells, zeroed
--     slots; disassembled 1.0.2.1, tmp/world_blips/NOTES.txt), positions from MAP::GET_BLIP_COORDS.
--   * Weather: MISC::SET_WEATHER_TYPE(hash, now, persist, overTime, s, flags, p6) with
--     (1,1,0,0,2,0) and _SET_WEATHER_TYPE_FROZEN: Kerosene src/weather.cpp + research/weather/NOTES.md.
--     Falling snow: a precipitating weather + the W_MOD_misc_Hail timecycle module (Kerosene snowOn).
--   * Water: WATER::_SET_GLOBAL_WATER_HEIGHT_OFFSET, _OVERRIDE_OCEAN_BEAUFORT_SCALE,
--     SET_CALMED_WAVE_HEIGHT_SCALER: VISE plugins/vise-menu/src/trainer.cpp (build_water_page).
--   * Population: the per-frame density multipliers after the persistent vehicle density cap, and
--     INSTANTLY_FILL_*_POPULATION: VISE trainer.cpp apply_population_tick / "Instantly Repopulate World".
--   * Clock speed: CLOCK::_SET_MILLISECONDS_PER_GAME_MINUTE / _RESET_ (VISE re-deep weather-time-water).
--   * Doors: _GET_DOOR_FROM_ENTITY, _IS_LOCKED_DOOR, _REQUEST_SET_DOOR_FLAGS(id, true, 1, 0, 0)
--     (VISE re-deep world-doors, unlock seen in game).
--   * Reveal map (exposed for the Misc Menu): MAP::SET_MINIMAP_FOW_REVEAL_COORDINATE on fog map 0x36548962
--     every 25 m, then _SET_MINIMAP_FOW_SHOULD_UPDATE: Kerosene src/world.cpp (revealMap).
--   * Blackout: the PS5 menu applies timecycle modifier 0xD6BE6A12 (menu-image.elf 0x23553,
--     "blackout: modifier %x missing"); applied here with SET_TRANSITION_TIMECYCLE_MODIFIER +
--     strength the way Kerosene applies its weather modules, plus GRAPHICS::DISABLE_LODLIGHTS.
--
-- Nothing here saves the game or writes save data.

local S = {}

local L: any = nil -- the core API, set in init

-- Constants, buffers and page builders live in tables: Luau allows 200 locals per function and the
-- main chunk counts too (keep this file's top-level locals well under that).
local K: any = {} -- constants
local BUF: any = {} -- native out-buffers
local PB: any = {} -- page builders

----------------------------------------------------------------------------- small helpers

K.TWO32 = 4294967296

local function finite(v: any): boolean
    return type(v) == "number" and v == v and v > -1e9 and v < 1e9
end

local function dist2d(ax: number, ay: number, bx: number, by: number): number
    local dx, dy = ax - bx, ay - by
    return math.sqrt(dx * dx + dy * dy)
end

local function dist_text(d: number): string
    if d < 1000 then
        return string.format("%d m", math.floor(d + 0.5))
    end
    return string.format("%.1f km", d / 1000)
end

local function now(): number
    return L.time()
end

-- v0.7 row icon: the hash stays in opts.icon_hash; opts.icon (the drawn glyph) only when the core maps
-- the hash (L.icon_glyph), so an unmapped hash is never drawn as text (same as fun_lib / world_ipl).
local function ic(o: any): any
    local h = o.icon_hash
    if h ~= nil and o.icon == nil and type(L.icon_glyph) == "function" then
        local ok, g = pcall(L.icon_glyph, h)
        if ok and type(g) == "string" and g ~= "" then
            o.icon = g
        end
    end
    return o
end

----------------------------------------------------------------------------- entity helpers (natives)

local function is_dead(e: string): boolean
    local ok, dead = pcall(vise.native.call, "ENTITY::IS_ENTITY_DEAD", "h->b", e)
    return ok and dead == true
end

local function freeze(e: string, on: boolean)
    pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", e, on)
end

local function put(e: string, x: number, y: number, z: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", e, x, y, z, false, false, false, 0.0)
end

local function stop_moving(e: string)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VELOCITY", "h,v3->", e, 0.0, 0.0, 0.0)
end

local function set_heading(e: string, h: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", e, h)
end

local function request_collision(x: number, y: number, z: number)
    pcall(vise.native.call, "STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", x, y, z)
end

local function collision_loaded(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::HAS_COLLISION_LOADED_AROUND_ENTITY", "h->b", e)
    return ok and yes == true
end

BUF.gz = buffer.create(16)
BUF.gn = buffer.create(16)
-- The highest solid surface under (x, y, from_z), or nil (only where collision is loaded).
local function ground_z(x: number, y: number, from_z: number): number?
    buffer.fill(BUF.gz, 0, 0)
    local ok, hit = pcall(vise.native.call, "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", x, y, from_z, BUF.gz, BUF.gn)
    if ok and hit == true then
        local z = buffer.readf32(BUF.gz, 0)
        if finite(z) and z > -200 and z < 3000 then
            return z
        end
    end
    return nil
end

BUF.wh = buffer.create(16)
-- The water surface at (x, y) above `ground`, if the game reports one (a river, a canal, the sea).
local function water_above(x: number, y: number, ground: number): number?
    for _, ref in ipairs({ ground + 3, math.max(ground, 0) + 40 }) do
        buffer.fill(BUF.wh, 0, 0)
        local ok, yes = pcall(vise.native.call, "WATER::GET_WATER_HEIGHT_NO_WAVES", "v3,buf->b", x, y, ref, BUF.wh)
        if ok and yes == true then
            local w = buffer.readf32(BUF.wh, 0)
            if finite(w) and w > ground + 0.3 and w < ground + 80 and w > -20 and w < 300 then
                return w
            end
        end
    end
    return nil
end

local function ped_in_seat(veh: string, seat: number): string?
    local ok, p = pcall(vise.native.call, "VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", veh, seat)
    if ok and L.exists(p) then
        return p
    end
    return nil
end

local function is_player_ped(p: string): boolean
    local ok, yes = pcall(vise.native.call, "PED::IS_PED_A_PLAYER", "h->b", p)
    return ok and yes == true
end

local function passenger_seats(veh: string): number
    local ok, n = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_MAX_NUMBER_OF_PASSENGERS", "h->i32", veh)
    if ok and type(n) == "number" and n >= 0 and n <= 16 then
        return n
    end
    return 1
end

-- The seat to take: -1 (driver) or the first free passenger seat; nil when none is free.
local function free_seat(veh: string, driver: boolean): number?
    if driver then
        if ped_in_seat(veh, -1) == nil then
            return -1
        end
        return nil
    end
    for seat = 0, passenger_seats(veh) - 1 do
        if ped_in_seat(veh, seat) == nil then
            return seat
        end
    end
    return nil
end

local function into_vehicle(ped: string, veh: string, seat: number): boolean
    pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", ped, veh, seat)
    if ped_in_seat(veh, seat) == ped then
        return true
    end
    pcall(vise.native.call, "TASK::TASK_WARP_PED_INTO_VEHICLE", "h,h,i32->", ped, veh, seat)
    return true
end

local function population_type(e: string): number
    local ok, t = pcall(vise.native.call, "ENTITY::GET_ENTITY_POPULATION_TYPE", "h->u32", e)
    if ok and type(t) == "number" then
        return t
    end
    return 0
end

local function model_of(e: string): string?
    local ok, m = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", e)
    if ok and type(m) == "string" then
        return m
    end
    return nil
end

-- "Cars" "Bikes" "Aircraft" "Boats" "Trains" "Other" for a vehicle's model.
local function vehicle_kind(veh: string): string
    local m = model_of(veh)
    if m == nil then
        return "Other"
    end
    local function is(ok: boolean, yes: any): boolean
        return ok and yes == true
    end
    if is(pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_TRAIN", "u64->b", m)) then
        return "Trains"
    end
    if is(pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_CAR", "u64->b", m)) then
        return "Cars"
    end
    if is(pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_BIKE", "u64->b", m))
        or is(pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_BICYCLE", "u64->b", m))
        or is(pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_QUADBIKE", "u64->b", m))
    then
        return "Bikes"
    end
    if is(pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_HELI", "u64->b", m))
        or is(pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_PLANE", "u64->b", m))
    then
        return "Aircraft"
    end
    if is(pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_BOAT", "u64->b", m))
        or is(pcall(vise.native.call, "VEHICLE::_IS_THIS_MODEL_A_JETSKI", "u64->b", m))
    then
        return "Boats"
    end
    return "Other"
end

-- The game's name for a vehicle's model ("Vehicle" when it has none).
BUF.label = buffer.create(256)
local function vehicle_name(veh: string): string
    local m = model_of(veh)
    if m ~= nil then
        local ok, lab = pcall(vise.native.call, "VEHICLE::GET_DISPLAY_NAME_FROM_VEHICLE_MODEL", "u64->u32", m)
        if ok and type(lab) == "number" and lab ~= 0 then
            local okt, n = pcall(vise.native.call, "VISE::_GET_TEXT_LABEL", "u32,buf,i32->i32", lab, BUF.label, 256)
            if okt and type(n) == "number" and n > 0 and n < 256 then
                return buffer.readstring(BUF.label, 0, n)
            end
        end
    end
    return "Vehicle"
end

----------------------------------------------------------------------------- nearby lists

-- PED::GET_PED_NEARBY_PEDS / _VEHICLES write a pointer to the game's own managed array into
-- the first cell: count at +0x08 and element size 16 at +0x10 (VISE), handles from +0x28
-- (Kerosene src/game.cpp scanManaged, seen in game 2026-12-02). Every handle is still
-- checked with DOES_ENTITY_EXIST by the callers.
BUF.list = buffer.create(64)

local function read_managed(into: { string }, seen: { [string]: boolean })
    local lo = buffer.readu32(BUF.list, 0)
    local hi = buffer.readu32(BUF.list, 4)
    local addr = hi * K.TWO32 + lo
    if addr < 65536 or hi > 0x7FFF then
        return
    end
    local okh, hdr = pcall(vise.memory.read, addr, 0x28)
    if not okh or hdr == nil then
        return
    end
    -- VISE's in-game layout (re-deep world-time-density section 6): count at +0x08, element
    -- size 16 at +0x10; Kerosene's reading (count at +0x10) only as the fallback.
    local n08 = buffer.readu32(hdr, 0x08)
    local count = buffer.readu32(hdr, 0x10)
    if count == 16 and n08 <= 64 then
        count = n08
    end
    if buffer.readu32(hdr, 0x14) ~= 0 or count == 0 or count > 512 then
        return
    end
    count = math.min(count, 256) -- vise.memory.read: at most 4096 bytes
    local okd, data = pcall(vise.memory.read, addr + 0x28, count * 16)
    if not okd or data == nil then
        return
    end
    for i = 0, count - 1 do
        local h = buffer.readstring(data, i * 16, 16)
        if not seen[h] and vise.native.handle_valid(h) then
            seen[h] = true
            table.insert(into, h)
        end
    end
end

local function nearby_peds_of(ped: string, into: { string }, seen: { [string]: boolean })
    buffer.fill(BUF.list, 0, 0)
    if pcall(vise.native.call, "PED::GET_PED_NEARBY_PEDS", "h,buf,i32->", ped, BUF.list, -1) then
        read_managed(into, seen)
    end
end

local function nearby_vehicles_of(ped: string, into: { string }, seen: { [string]: boolean })
    buffer.fill(BUF.list, 0, 0)
    if pcall(vise.native.call, "PED::GET_PED_NEARBY_VEHICLES", "h,buf->", ped, BUF.list) then
        read_managed(into, seen)
    end
end

-- Peds and vehicles around the player: the player's lists, then the lists of up to `hops`
-- peds found (each ped knows its own surroundings), then (unless `no_riders`) the people in the
-- vehicles found: four seat reads a vehicle, skipped by the callers that only use the vehicles and by
-- the once-a-second main-tick scan. Job only when `can_wait` (it pauses a tick every few hops).
local function gather(hops: number, can_wait: boolean, no_riders: boolean?): ({ string }, { string })
    local me = L.ped()
    local peds, vehs = {}, {}
    if me == nil then
        return peds, vehs
    end
    local seen_p: { [string]: boolean } = { [me] = true }
    local seen_v: { [string]: boolean } = {}
    nearby_peds_of(me, peds, seen_p)
    nearby_vehicles_of(me, vehs, seen_v)
    local i = 1
    while i <= #peds and hops > 0 and #peds < 400 do
        local src = peds[i]
        if L.exists(src) then
            nearby_peds_of(src, peds, seen_p)
            nearby_vehicles_of(src, vehs, seen_v)
            hops -= 1
            if can_wait and hops % 6 == 0 then
                L.wait(0)
            end
        end
        i += 1
    end
    for vi, v in ipairs(vehs) do
        if no_riders then
            break
        end
        if can_wait and vi % 32 == 0 then
            L.wait(0)
        end
        if L.exists(v) then
            for seat = -1, 2 do
                local p = ped_in_seat(v, seat)
                if p ~= nil and not seen_p[p] then
                    seen_p[p] = true
                    table.insert(peds, p)
                end
            end
        end
    end
    return peds, vehs
end

----------------------------------------------------------------------------- teleport engine

local tp = {
    busy = false,
    saved = nil :: any, -- { x, y, z, h }
    last_waypoint = nil :: any,
    home = nil :: any, -- { e, x, y, z } while a teleport holds you away from where it started
}

-- What moves: your vehicle when you sit in one, else you.
local function mover(): (string?, boolean)
    local ped = L.ped()
    if ped == nil then
        return nil, false
    end
    local veh = L.vehicle(ped)
    if veh ~= nil then
        return veh, true
    end
    return ped, false
end

local function lift_for(is_veh: boolean): number
    return if is_veh then 1.2 else 1.0
end

local function settle(e: string, is_veh: boolean)
    stop_moving(e)
    if is_veh then
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,b,i32,b->b", e, true, 0, true)
    end
end

-- After landing: for 2.5 s, if the mover sinks through ground that was still streaming,
-- put it back on top (twice at most). Job only.
local function watch_landing(e: string, x: number, y: number, z: number, is_veh: boolean)
    local floor = z - 3
    local rescues = 0
    local t_end = vise.time.clock() + 2.5
    while vise.time.clock() < t_end do
        L.wait(100)
        if not L.exists(e) then
            return
        end
        local _, _, cz = L.coords(e)
        if cz ~= nil and cz < floor then
            rescues += 1
            if rescues > 2 then
                return
            end
            freeze(e, true)
            put(e, x, y, z + lift_for(is_veh))
            for _ = 1, 20 do
                L.wait(50)
                request_collision(x, y, z)
                if collision_loaded(e) then
                    break
                end
            end
            freeze(e, false)
            settle(e, is_veh)
        end
    end
end

K.HOLD_STEPS = { { 40, 1400 }, { 140, 700 }, { 8, 700 }, { 280, 600 }, { 450, 600 }, { 650, 600 }, { 850, 600 } }

-- Teleports you (and your vehicle) to (x, y). `hint`: a height the place is known to have
-- (you are held there first while the collision streams in); `exact`: put you at (x, y, hint)
-- as it is (a saved position); `floor_hint`: the hint comes from place data, so the ground is
-- probed from just above it (a shop door, not its roof). Without it the probe starts at 1000 m
-- (the highest surface, a roof counts), as Kerosene does for waypoints: a waypoint's height can
-- be stale, and a probe started inside a hill could answer a tunnel. Job only. Returns ok, reason.
local function teleport_to(x: number, y: number, hint: number?, exact: boolean?, heading: number?, floor_hint: boolean?): (boolean, string?)
    if not (finite(x) and finite(y)) then
        return false, "Not possible right now"
    end
    if tp.busy then
        return false, "busy, try again"
    end
    local e, is_veh = mover()
    if e == nil then
        return false, "No player"
    end
    tp.busy = true
    local sx, sy, sz = L.coords(e)
    local sh = L.heading(e)
    -- where it started: an unload in the middle (held high over the spot) puts it back there
    tp.home = if sx ~= nil then { e = e, x = sx, y = sy, z = sz } else nil
    local ok, landed, why = pcall(function(): (boolean, string?)
        freeze(e, true)
        if exact and hint ~= nil then
            -- a spot with a height: held there until its collision has loaded
            put(e, x, y, hint + 0.3)
            if heading ~= nil then
                set_heading(e, heading)
            end
            local t_end = vise.time.clock() + 3.0
            local t_min = vise.time.clock() + 0.25
            while vise.time.clock() < t_end do
                L.wait(0)
                if not L.exists(e) then
                    return false, "Not possible right now"
                end
                request_collision(x, y, hint)
                put(e, x, y, hint + 0.3)
                if vise.time.clock() >= t_min and collision_loaded(e) then
                    break
                end
            end
            freeze(e, false)
            settle(e, is_veh)
            tp.home = nil -- landed
            watch_landing(e, x, y, hint, is_veh)
            return true, nil
        end
        -- find the ground: held low over the spot while its collision streams in
        local steps = {}
        if hint ~= nil and hint > 1 then
            table.insert(steps, { hint + 30, 900 })
        end
        for _, s in ipairs(K.HOLD_STEPS) do
            table.insert(steps, s)
        end
        local found: number? = nil
        local budget_end = vise.time.clock() + 10.0
        local si = 1
        while found == nil and vise.time.clock() < budget_end do
            local step = steps[((si - 1) % #steps) + 1]
            si += 1
            local h = step[1]
            put(e, x, y, h)
            local step_end = vise.time.clock() + step[2] / 1000
            local last_g: number? = nil
            local same_since = 0
            while vise.time.clock() < step_end do
                L.wait(0)
                if not L.exists(e) then
                    return false, "Not possible right now"
                end
                request_collision(x, y, h)
                put(e, x, y, h)
                local probe_from = 1000
                if floor_hint and hint ~= nil and hint > 1 then
                    probe_from = hint + 5 -- a place's known height: the floor there, not a roof above it
                end
                local g = ground_z(x, y, probe_from)
                if g == nil and probe_from ~= 1000 then
                    g = ground_z(x, y, 1000)
                end
                if g ~= nil then
                    if last_g ~= nil and math.abs(g - last_g) < 0.5 then
                        if vise.time.clock() - same_since >= 0.2 then
                            found = g
                            break
                        end
                    else
                        last_g = g
                        same_since = vise.time.clock()
                    end
                else
                    last_g = nil
                end
            end
        end
        if found == nil then
            -- nothing solid streamed in: open sea with no bed counts when the game reports water
            -- there (Kerosene findGround)
            local sea = water_above(x, y, -30)
            if sea ~= nil then
                put(e, x, y, sea + lift_for(is_veh))
                if heading ~= nil then
                    set_heading(e, heading)
                elseif sh ~= nil then
                    set_heading(e, sh)
                end
                freeze(e, false)
                settle(e, is_veh)
                tp.home = nil -- landed
                return true, nil
            end
            -- off the map, or the game did not stream it: back where you were
            if sx ~= nil then
                put(e, sx :: number, sy :: number, sz :: number)
            end
            freeze(e, false)
            stop_moving(e)
            return false, "Not possible right now"
        end
        local land: number = found :: number
        local w = water_above(x, y, land)
        if w ~= nil then
            land = w
        elseif land < -1 then
            land = math.max(land, 0) -- below sea level with no water reported: the sea
        end
        put(e, x, y, land + lift_for(is_veh))
        if heading ~= nil then
            set_heading(e, heading)
        elseif sh ~= nil then
            set_heading(e, sh)
        end
        -- held a moment more until the game says the collision around you is loaded
        local t_end = vise.time.clock() + 1.5
        while vise.time.clock() < t_end do
            L.wait(0)
            request_collision(x, y, land)
            if collision_loaded(e) then
                break
            end
        end
        put(e, x, y, land + lift_for(is_veh))
        freeze(e, false)
        settle(e, is_veh)
        tp.home = nil -- landed
        watch_landing(e, x, y, land, is_veh)
        return true, nil
    end)
    tp.busy = false
    tp.home = nil
    if not ok then
        if L.exists(e) then
            freeze(e, false)
        end
        L.log("teleport failed: " .. L.err_text(landed))
        return false, "Not possible right now"
    end
    return landed == true, why
end

-- Runs a teleport from an action row (already a job) and shows why it did not happen.
local function tp_or_notice(x: number, y: number, hint: number?, exact: boolean?, heading: number?, floor_hint: boolean?): boolean
    local ok, why = teleport_to(x, y, hint, exact, heading, floor_hint)
    if not ok and why ~= nil then
        L.notify(why)
    end
    return ok
end

local function waypoint(): (number?, number?, number?)
    local ok, active = pcall(vise.native.call, "MAP::IS_WAYPOINT_ACTIVE", "->b")
    if not ok or active ~= true then
        return nil, nil, nil
    end
    local okc, x, y, z = pcall(vise.native.call, "MAP::_GET_WAYPOINT_COORDS", "->v3")
    if okc and finite(x) and finite(y) then
        return x, y, if finite(z) then z else 0
    end
    return nil, nil, nil
end

local function teleport_to_waypoint()
    local x, y, z = waypoint()
    if x == nil then
        L.notify("Set a waypoint first")
        return
    end
    local hint: number? = nil
    if z ~= nil and z > 1 then
        hint = z
    end
    tp.last_waypoint = { x = x, y = y }
    L.log(string.format("tp to %d %d probe %d hold %d", math.floor(x :: number), math.floor(y :: number), 1000, if hint then 1 else 0))
    tp_or_notice(x :: number, y :: number, hint, false, nil)
end

----------------------------------------------------------------------------- place data

-- Loaded the first time a place page opens, never at menu start:
--   data/places_main    v0.7 Places (50 categories, 1,563 teleports with heights and headings)
--   data/places_secrets v0.7 Secrets (26 categories, 566 collectibles)
--   world_maploc        Map locations (the game's map location table, see docs/sections_v07/world.md)
-- PD.places / PD.secrets / PD.maploc: the modules once required; PD.parsed: finished lists by key;
-- PD.parsing: lists being parsed a slice at a time (the warm-up below).
local PD: any = { places = nil, secrets = nil, maploc = nil, parsed = {}, parsing = {}, warm = { done = false } }

-- The result of `pcall(require, "<literal path>")`, or `empty` (logged) when the module is missing.
local function load_data(name: string, empty: any, ok: boolean, d: any): any
    if ok and type(d) == "table" then
        return d
    end
    L.log("world: data missing (" .. name .. "): " .. L.err_text(d))
    return empty
end

local function places_data(): any
    if PD.places == nil then
        PD.places = load_data("data/places_main", { cats = {} }, pcall(require, "leonida/sections/data/places_main"))
    end
    return PD.places
end

local function secrets_data(): any
    if PD.secrets == nil then
        PD.secrets = load_data("data/places_secrets", { cats = {} }, pcall(require, "leonida/sections/data/places_secrets"))
    end
    return PD.secrets
end

local function maploc_data(): any
    if PD.maploc == nil then
        PD.maploc = load_data("world_maploc", { maploc = {} }, pcall(require, "leonida/sections/world_maploc"))
    end
    return PD.maploc
end

-- "label|x|y|z|heading;..." (v0.7 data) or "label|x|y|z;..." (map locations); empty z / heading = none.
-- Parses at most `max_n` more entries of list `key`; returns the list when it is complete, else nil,
-- and the number of entries read this call.
local function parse_some(key: string, s: string?, max_n: number): ({ any }?, number)
    local done = PD.parsed[key]
    if done ~= nil then
        return done, 0
    end
    local text = if type(s) == "string" then s else ""
    local st = PD.parsing[key]
    if st == nil then
        st = { out = {}, pos = 1 }
        PD.parsing[key] = st
    end
    local len = #text
    local n = 0
    while st.pos <= len and n < max_n do
        local e = string.find(text, ";", st.pos, true) or (len + 1)
        if e > st.pos then
            local f = string.split(string.sub(text, st.pos, e - 1), "|")
            local x, y = tonumber(f[2]), tonumber(f[3])
            if f[1] ~= nil and f[1] ~= "" and finite(x) and finite(y) then
                local z = tonumber(f[4] or "")
                local h = tonumber(f[5] or "")
                table.insert(st.out, {
                    label = f[1],
                    x = x,
                    y = y,
                    z = if finite(z) then z else nil,
                    h = if finite(h) then h else nil,
                })
            end
        end
        st.pos = e + 1
        n += 1
    end
    if st.pos > len then
        PD.parsed[key] = st.out
        PD.parsing[key] = nil
        return st.out, n
    end
    return nil, n
end

-- The whole list now (what the warm-up has not parsed yet is parsed here).
local function parse_list(key: string, s: string?): { any }
    local out = parse_some(key, s, math.huge)
    return out or {}
end

-- kind "places" / "secrets": `cat` is the category's index in the v0.7 data; "maploc": its name.
local function place_list(kind: string, cat: any): { any }
    if kind == "maploc" then
        local t = maploc_data().maploc or {}
        return parse_list("maploc|" .. tostring(cat), t[cat])
    end
    local d = if kind == "secrets" then secrets_data() else places_data()
    local c = if type(d.cats) == "table" then d.cats[cat] else nil
    if c == nil then
        return {}
    end
    return parse_list(kind .. "|" .. tostring(cat), c.s)
end

local function place_cat_index(name: string): number?
    local d = places_data()
    for i, c in ipairs(d.cats or {}) do
        if c.name == name then
            return i
        end
    end
    return nil
end

K.MAPLOC_CATS = { "Clubs & bars", "Missions", "Stores", "Activities", "All map icons" }

-- Warm-up: while a Teleport page is open, the place data is required one module a tick and its lists
-- (about 4,400 entries) are parsed 150 entries a tick, so opening a list later costs no parse at all.
-- Nothing runs before the Teleport menu is first opened, and it stops for good once everything is parsed.
local WARM_PAGES = { teleport = true, tp_places = true, tp_clubs = true, tp_map_locations = true, tp_secrets = true, tp_place_list = true }

local function warm_tick()
    local w = PD.warm
    if w.done or not L.is_open() or not WARM_PAGES[L.current_page() or ""] then
        return
    end
    if w.queue == nil then
        if PD.places == nil then
            places_data()
            return
        end
        if PD.secrets == nil then
            secrets_data()
            return
        end
        if PD.maploc == nil then
            maploc_data()
            return
        end
        local q = {}
        for i, c in ipairs(PD.places.cats or {}) do
            table.insert(q, { "places|" .. tostring(i), c.s })
        end
        for i, c in ipairs(PD.secrets.cats or {}) do
            table.insert(q, { "secrets|" .. tostring(i), c.s })
        end
        local ml = PD.maploc.maploc or {}
        for _, name in ipairs(K.MAPLOC_CATS) do
            table.insert(q, { "maploc|" .. name, ml[name] })
        end
        w.queue, w.i = q, 1
        return
    end
    local budget = 150
    while budget > 0 and w.i <= #w.queue do
        local item = w.queue[w.i]
        local list, n = parse_some(item[1], item[2], budget)
        budget -= math.max(n, 1)
        if list ~= nil then
            w.i += 1
        end
    end
    if w.i > #w.queue then
        w.done = true
        w.queue = nil
    end
end

K.MAX_LIST_ROWS = 300

-- Rows for a list of places, each showing its distance; pressing one teleports there (your vehicle
-- comes along). `nearest_first`: sorted by distance (map locations); else the v0.7 order.
local function fill_place_rows(page: any, list: { any }, empty_text: string, nearest_first: boolean)
    page:clear()
    if #list == 0 then
        page:info({ label = empty_text, id = "empty" })
        return
    end
    local px, py = L.coords()
    -- sort keys "distance * 8192 + index" as plain numbers: the sort runs in C
    local keys = {}
    for i, p in ipairs(list) do
        if i >= 8192 then
            break
        end
        local d = if px ~= nil then dist2d(px :: number, py :: number, p.x, p.y) else 0
        table.insert(keys, math.floor(d) * 8192 + i)
    end
    if nearest_first then
        table.sort(keys)
    end
    local shown = math.min(#keys, K.MAX_LIST_ROWS)
    for k = 1, shown do
        local i = keys[k] % 8192
        local d = (keys[k] - i) / 8192
        local p = list[i]
        local dtext = if px ~= nil then dist_text(d) else nil
        page:action({
            id = "p" .. tostring(i),
            label = p.label,
            value_text = function(_row: any): string?
                return dtext
            end,
            on_select = function(_row: any)
                -- a live map blip's height is no floor (often 0): probed from above like a waypoint
                local ok = tp_or_notice(p.x, p.y, p.z, false, p.h, not p.blip)
                if ok then
                    L.log(string.format("tp land %d %d", math.floor(p.x), math.floor(p.y)))
                end
            end,
        })
    end
    if #keys > shown then
        page:info({
            id = "more",
            label = "+" .. tostring(#keys - shown),
            value_text = function(_row: any): string?
                return "..."
            end,
        })
    end
end

----------------------------------------------------------------------------- live map blips

-- MAP::_GET_RADAR_BLIPS_BY_CATEGORY (1.0.2.1, disassembled: stub 0x1444BF400, impl 0x1444F5130) has
-- 8 out cells, radar categories 0-6 and 12 in this order. Each cell is the address of an 8-byte slot
-- holding a pointer to a managed script array, the same object PED::GET_PED_NEARBY_VEHICLES gives
-- (same allocator 0x140AEB590, read the same way above): count u32 at +0x08, capacity at +0x0C,
-- element size at +0x10 (4), u32 blip ids from +0x28. A zero slot makes the game allocate the array;
-- a non-zero slot is REUSED (the game writes into what it points to), so every call gets fresh zeroed
-- buffers. An empty category leaves its slot 0. MAP::GET_BLIP_COORDS gives (0, 0, 0) for a stale id.
-- Notes and the probe: tmp/world_blips/ (NOTES.txt, probe_blips.luau).
K.BLIP_CATS = { 0, 1, 2, 3, 4, 5, 6, 12 }
-- Master switch: false = the native is never called (map location table only, as before live blips).
K.BLIPS_LIVE = true
-- The radar category of the mission objective blip and of the personal-vehicle blip: false until the
-- probe has shown which category holds them. While false, Teleport to objective uses the map location
-- table and Personal vehicles lists the vehicles you drove (the behaviour before live blips).
K.BLIP_ROLE = { objective = false, pv = false }
K.BLIP_MAX = 600 -- blips read per call, all categories
K.BLIP_NAME_R = 40 -- a live blip this close to a map location table entry is shown with its name

-- failed: the call failed once (not tried again this session); grid: map location names by 64 m cell.
local BL: any = { failed = not K.BLIPS_LIVE, grid = nil }

-- Live blip ids { { id, cat } } of all 8 categories, or nil when they cannot be read.
function BL.ids(): { any }?
    if BL.failed or type(vise.memory) ~= "table" or type(vise.memory.read) ~= "function" then
        return nil
    end
    local c = {}
    for i = 1, 8 do
        c[i] = buffer.create(8)
    end
    local ok, err = pcall(
        vise.native.call,
        "MAP::_GET_RADAR_BLIPS_BY_CATEGORY", -- vise-validate: ignore (avx2 flag = the stub copying cells 4-7; the impl takes 8 pointers)
        "buf,buf,buf,buf,buf,buf,buf,buf->",
        c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8]
    )
    if not ok then
        BL.failed = true
        L.log("world: radar blips unavailable: " .. L.err_text(err))
        return nil
    end
    local out = {}
    local seen = {}
    for i = 1, 8 do
        local addr = buffer.readu32(c[i], 4) * K.TWO32 + buffer.readu32(c[i], 0)
        if addr >= 65536 then
            local okh, head = pcall(vise.memory.read, addr, 40)
            if okh and head ~= nil then
                local h = head :: buffer
                local n = buffer.readu32(h, 8)
                if n > 0 and n <= 1024 and n <= buffer.readu32(h, 12) and buffer.readu32(h, 16) == 4 then
                    local okb, body = pcall(vise.memory.read, addr + 40, n * 4)
                    if okb and body ~= nil then
                        for j = 0, n - 1 do
                            local id = buffer.readi32(body :: buffer, j * 4)
                            if id ~= 0 and not seen[id] and #out < K.BLIP_MAX then
                                seen[id] = true
                                table.insert(out, { id = id, cat = K.BLIP_CATS[i] })
                            end
                        end
                    end
                end
            end
        end
    end
    return out
end

-- Live blips with positions { { id, cat, x, y, z } } (only category `cat` when it is a number), or nil
-- when they cannot be read. `can_wait` (a job): the positions are read 64 a tick.
function BL.collect(cat: any, can_wait: boolean): { any }?
    local ids = BL.ids()
    if ids == nil then
        return nil
    end
    local out = {}
    for i, b in ipairs(ids) do
        if type(cat) ~= "number" or b.cat == cat then
            local ok, x, y, z = pcall(vise.native.call, "MAP::GET_BLIP_COORDS", "i32->v3", b.id)
            if ok and finite(x) and finite(y) and (x ~= 0 or y ~= 0) then
                b.x, b.y = x, y
                -- a height only when the blip has one (most map icons are flat: z 0)
                b.z = if finite(z) and z > 1 then z else nil
                table.insert(out, b)
            end
        end
        if can_wait and i % 64 == 0 then
            L.wait(0)
        end
    end
    return out
end

local function grid_key(x: number, y: number): number
    return (math.floor(x / 64) + 4096) * 8192 + (math.floor(y / 64) + 4096)
end

-- The name of the map location table entry nearest to (x, y) within K.BLIP_NAME_R. Builds the grid
-- the first time (a job: 400 entries a tick).
function BL.name_at(x: number, y: number, can_wait: boolean): string?
    if BL.grid == nil then
        local g = {}
        for i, p in ipairs(place_list("maploc", "All map icons")) do
            local k = grid_key(p.x, p.y)
            local cell = g[k]
            if cell == nil then
                cell = {}
                g[k] = cell
            end
            table.insert(cell, p)
            if can_wait and i % 400 == 0 then
                L.wait(0)
            end
        end
        BL.grid = g
    end
    local best: string? = nil
    local bd = K.BLIP_NAME_R
    for dx = -1, 1 do
        for dy = -1, 1 do
            local cell = BL.grid[grid_key(x + dx * 64, y + dy * 64)]
            if cell ~= nil then
                for _, p in ipairs(cell) do
                    local d = dist2d(x, y, p.x, p.y)
                    if d < bd then
                        best, bd = p.label, d
                    end
                end
            end
        end
    end
    return best
end

-- All map icons: the live radar blips, named after the map location table where one is that close,
-- nearest first. The table itself when the blips cannot be read. Job; fills `page` only while it
-- still shows this list (`param`).
function BL.fill_all_icons(page: any, param: any)
    local list = BL.collect(nil, true)
    local rows = {}
    if list ~= nil and #list > 0 then
        for i, b in ipairs(list) do
            table.insert(rows, { label = BL.name_at(b.x, b.y, true) or "Map icon", x = b.x, y = b.y, z = b.z, blip = true })
            if i % 128 == 0 then
                L.wait(0)
            end
        end
        L.log(string.format("map icons: %d live blips", #rows))
    else
        rows = place_list("maploc", "All map icons")
    end
    if L.page_param("tp_place_list") == param then
        fill_place_rows(page, rows, "None on the map", true)
    end
end

-- The vehicle nearest to (x, y) within `r` m (a personal vehicle at its blip), or nil. Job.
function BL.vehicle_at(x: number, y: number, r: number): string?
    local _, vehs = gather(10, true, true)
    local best: string? = nil
    local bd = r
    for i, v in ipairs(vehs) do
        local vx, vy = L.coords(v)
        if vx ~= nil and not is_dead(v) then
            local d = dist2d(x, y, vx :: number, vy :: number)
            if d < bd then
                best, bd = v, d
            end
        end
        if i % 32 == 0 then
            L.wait(0)
        end
    end
    return best
end

----------------------------------------------------------------------------- vehicles (teleport to vehicles)

local pv = {
    list = {} :: { string }, -- vehicles you drove this session (newest last), at most 8
    next_check = 0,
}

local function remember_vehicle(veh: string)
    for i, v in ipairs(pv.list) do
        if v == veh then
            table.remove(pv.list, i)
            break
        end
    end
    table.insert(pv.list, veh)
    while #pv.list > 8 do
        table.remove(pv.list, 1)
    end
end

local function enter_vehicle(veh: string, driver: boolean): boolean
    local ped = L.ped()
    if ped == nil then
        return false
    end
    if not L.exists(veh) or is_dead(veh) then
        L.notify("Not possible right now")
        return false
    end
    local seat = free_seat(veh, driver)
    if seat == nil then
        L.notify("No free seat")
        return false
    end
    into_vehicle(ped, veh, seat :: number)
    return true
end

-- The nearest vehicle of the picked type, at least `min_dist` away, with the wanted seat free
-- (driver, or any passenger seat). Trains and wrecks are skipped. Job only.
local function nearest_vehicle(kind_filter: string, min_dist: number, driver: boolean): (string?, boolean)
    local px, py = L.coords()
    if px == nil then
        return nil, false
    end
    local hops = if min_dist >= 200 then 40 elseif min_dist >= 50 then 20 else 10
    local _, vehs = gather(hops, true, true)
    local mine = L.vehicle()
    local keys = {}
    for i, v in ipairs(vehs) do
        if v ~= mine and i < 4096 then
            local vx, vy = L.coords(v)
            if vx ~= nil then
                local d = dist2d(px :: number, py :: number, vx :: number, vy :: number)
                if d >= min_dist then
                    table.insert(keys, math.floor(d) * 4096 + i)
                end
            end
        end
        if i % 32 == 0 then
            L.wait(0)
        end
    end
    table.sort(keys)
    local any_of_type = false
    for k = 1, math.min(#keys, 40) do
        local v = vehs[keys[k] % 4096]
        if L.exists(v) and not is_dead(v) then
            local kind = vehicle_kind(v)
            if kind ~= "Trains" and (kind_filter == "All" or kind == kind_filter) then
                any_of_type = true
                if free_seat(v, driver) ~= nil then
                    return v, true
                end
            end
        end
        if k % 8 == 0 then
            L.wait(0)
        end
    end
    return nil, any_of_type
end


----------------------------------------------------------------------------- weather

local WEATHERS = {
    { label = "Sunny", name = "am_sunny" },
    { label = "Clear", name = "am_clear" },
    { label = "Clouds", name = "am_clouds", id = "w.clouds" },
    { label = "Overcast", name = "am_overcast" },
    { label = "Dark overcast", name = "overcastdark" }, -- the game remaps it to AM_Mixed_Heavy
    { label = "Misty", name = "am_misty" },
    { label = "Fog", name = "am_fog" },
    { label = "Drizzle", name = "am_drizzle" },
    { label = "Shower", name = "am_shower" },
    { label = "Rain", name = "am_rain" },
    { label = "Thunder", name = "am_thunder" },
    { label = "Thunderstorm", name = "am_thunder_storm" },
    { label = "Hurricane", name = "am_hurricane" },
    { label = "Sandstorm", name = "sandstorm" },
}

-- Waves & wind: Beaufort scale (-1 = the weather's) and wind speed floor (-1 = the weather's).
local WAVES = {
    { label = "Game", beaufort = -1, wind = -1.0 },
    { label = "Calm", beaufort = 0, wind = 0.0 },
    { label = "Light", beaufort = 2, wind = 3.0 },
    { label = "Medium", beaufort = 4, wind = 6.0 },
    { label = "Strong", beaufort = 6, wind = 9.0 },
    { label = "Storm", beaufort = 9, wind = 12.0 },
    { label = "Hurricane", beaufort = 12, wind = 16.0 },
}

local weather = {
    hold_row = nil :: any,
    hash = nil :: number?, -- what we picked (nil: the game's own)
    seen = nil :: number?, -- the type the game reports for it (remapped names)
    game_hash = nil :: number?, -- the game's weather before we took over
    next_check = 0,
    waves = false, -- Waves & wind is not "Game"
    wind_value = -1.0, -- the wind speed Waves & wind asked for (-1: the weather's)
}

local function weather_frozen(on: boolean)
    pcall(vise.native.call, "MISC::_SET_WEATHER_TYPE_FROZEN", "b->", on)
end

local function weather_force(hash: number, keep: boolean?)
    -- now + persistent; flags 2: the clouds switch over at once, for a pick. Putting a held
    -- weather back does not snap the clouds (Kerosene weather.cpp force(true) / force(false)).
    pcall(vise.native.call, "MISC::SET_WEATHER_TYPE", "u32,b,b,b,f32,i32,b->", hash, true, true, false, 0.0, if keep then 0 else 2, false)
end

local function weather_now(): (number?, number?)
    local okp, prev = pcall(vise.native.call, "MISC::GET_PREV_WEATHER_TYPE_HASH_NAME", "->u32")
    local okn, nxt = pcall(vise.native.call, "MISC::GET_NEXT_WEATHER_TYPE_HASH_NAME", "->u32")
    return (if okp then prev else nil), (if okn then nxt else nil)
end

local function hold_on(): boolean
    return weather.hold_row ~= nil and weather.hold_row.value == true
end

local weather_release: () -> () = nil :: any

local function weather_pick(entry: any)
    local hash = vise.joaat(entry.name)
    local before_prev, before = weather_now()
    local had_pick, had_hash, had_seen = weather.hash ~= nil, weather.hash, weather.seen
    if not had_pick then
        weather.game_hash = before
    end
    weather.hash = hash
    weather.seen = nil
    weather_force(hash)
    weather_frozen(hold_on())
    local prev, nxt = weather_now()
    if prev ~= nil and prev == nxt and nxt ~= 0 then
        weather.seen = nxt
    end
    if nxt ~= hash and nxt == before and prev == before_prev and before ~= hash then
        L.log(string.format("weather %s (0x%08X) not taken: game still 0x%08X", entry.name, hash, nxt or 0))
        L.notify("The game refused it")
        -- the call above left the weather persistent (and frozen with Hold on): put back what was
        if had_pick then
            weather.hash, weather.seen = had_hash, had_seen
            weather_force(had_hash :: number)
            weather_frozen(hold_on())
        else
            weather_release()
        end
        return
    end
    weather.next_check = now() + 0.5
    L.log(string.format("weather %s (0x%08X): game now 0x%08X -> 0x%08X", entry.name, hash, prev or 0, nxt or 0))
end

local function persist_left(): boolean
    local a = buffer.create(8)
    local b = buffer.create(8)
    local ok = pcall(vise.native.call, "MISC::_GET_WEATHER_OVERRIDE", "buf,buf->", a, b)
    return ok and buffer.readu32(a, 0) ~= 0
end

-- Hands the weather back to the game (Kerosene releaseWeather).
weather_release = function()
    weather_frozen(false)
    pcall(vise.native.call, "MISC::CLEAR_OVERRIDE_WEATHER", "->")
    pcall(vise.native.call, "MISC::CLEAR_WEATHER_TYPE_PERSIST", "->")
    -- a forced weather outside the cycle stays persistent after the clear: setting one that is
    -- in the cycle the cycle's way (now, not persistent) ends it
    local _, nxt = weather_now()
    for _, h in ipairs({ weather.game_hash or 0, nxt or 0 }) do
        if not persist_left() then
            break
        end
        if h ~= 0 then
            pcall(vise.native.call, "MISC::SET_WEATHER_TYPE", "u32,b,b,b,f32,i32,b->", h, true, false, false, 0.0, 0, false)
        end
    end
    if persist_left() then
        -- still: a random weather of the cycle, then that one the cycle's way (Kerosene)
        pcall(vise.native.call, "MISC::SET_RANDOM_WEATHER_TYPE", "b->", false)
        local _, h = weather_now()
        if h ~= nil and h ~= 0 then
            pcall(vise.native.call, "MISC::SET_WEATHER_TYPE", "u32,b,b,b,f32,i32,b->", h, true, false, false, 0.0, 0, false)
        end
    end
    weather.hash = nil
    weather.seen = nil
    weather.game_hash = nil
end

local function weather_tick()
    if weather.hash == nil or not hold_on() then
        return
    end
    local t = now()
    if t < weather.next_check then
        return
    end
    weather.next_check = t + 0.5
    local prev, nxt = weather_now()
    if weather.seen == nil and prev ~= nil and prev == nxt and nxt ~= 0 then
        weather.seen = nxt
    end
    local want = weather.seen or weather.hash
    if prev == want and nxt == want then
        return
    end
    weather_force(weather.hash :: number, true)
    weather_frozen(true)
end

local function waves_apply(entry: any)
    pcall(vise.native.call, "WATER::_OVERRIDE_OCEAN_BEAUFORT_SCALE", "i32,b->", entry.beaufort, entry.beaufort >= 0)
    pcall(vise.native.call, "MISC::SET_WIND_SPEED", "f32->", entry.wind)
    weather.waves = entry.beaufort >= 0
    weather.wind_value = entry.wind
end

----------------------------------------------------------------------------- time

local clock = {
    freeze_row = nil :: any,
    sync_row = nil :: any,
    hour_row = nil :: any,
    minute_row = nil :: any,
    frozen_h = 0,
    frozen_m = 0,
    next_sync = 0,
    next_freeze_check = 0,
    touched = -100, -- when Hour / Minute were last changed by hand
    next_slider_sync = 0,
}

local function clock_get(): (number?, number?)
    local okh, h = pcall(vise.native.call, "CLOCK::GET_CLOCK_HOURS", "->i32")
    local okm, m = pcall(vise.native.call, "CLOCK::GET_CLOCK_MINUTES", "->i32")
    if okh and okm and type(h) == "number" and type(m) == "number" then
        return h, m
    end
    return nil, nil
end

local function clock_set(h: number, m: number, s: number?)
    h = ((math.floor(h) % 24) + 24) % 24
    m = math.clamp(math.floor(m), 0, 59)
    pcall(vise.native.call, "CLOCK::SET_CLOCK_TIME", "i32,i32,i32,b->", h, m, math.floor(s or 0), false)
    clock.frozen_h, clock.frozen_m = h, m
end

local function sliders_from_clock()
    local h, m = clock_get()
    if h ~= nil then
        if clock.hour_row ~= nil then
            clock.hour_row.value = h
        end
        if clock.minute_row ~= nil then
            clock.minute_row.value = m
        end
    end
end

local function console_time(): any
    local ok, t = pcall(vise.time.date, "*t")
    if ok and type(t) == "table" then
        return t
    end
    return nil
end

----------------------------------------------------------------------------- blackout

K.BLACKOUT_MODIFIER = 0xD6BE6A12 -- the PS5 menu's blackout timecycle modifier

local blackout = {
    level = 1, -- 1 Off, 2 City, 3 Everything
    tc_index = -1,
    next_check = 0,
    lights_off = {} :: { [string]: boolean }, -- vehicles we switched the lights off on
    next_lights = 0,
    warned = false,
    misses = 0, -- applies in a row that gave no modifier index (the game may not have it)
    paused = false, -- Snow holds the one script modifier slot: not put back over it
}

local function blackout_modifier_on()
    pcall(vise.native.call, "GRAPHICS::SET_TRANSITION_TIMECYCLE_MODIFIER", "u32,f32->", K.BLACKOUT_MODIFIER, 1.0)
    pcall(vise.native.call, "GRAPHICS::SET_TIMECYCLE_MODIFIER_STRENGTH", "f32->", 1.0)
    local ok, idx = pcall(vise.native.call, "GRAPHICS::GET_TIMECYCLE_MODIFIER_INDEX", "->i32")
    blackout.tc_index = if ok and type(idx) == "number" then idx else -1
    if blackout.tc_index >= 0 then
        blackout.misses = 0
    else
        blackout.misses += 1
        if blackout.misses >= 3 and not blackout.warned then
            blackout.warned = true
            L.log(string.format("blackout: modifier %x missing", K.BLACKOUT_MODIFIER))
        end
    end
end

-- 1.0.2.1 SET_VEHICLE_LIGHTS acts on 1 (off) and 2 (on) only and ignores 0, so it cannot hand the
-- lights back: forced-off is used and released, and the headlight groups are given back to the
-- game's own control (the vehicle section's "Lights: Auto", VISE re-deep vehicle docs).
K.LIGHT_GROUPS = { 0xC6A2C4F2, 0x3EDD8F5C }

local function vehicle_lights_off(v: string)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_LIGHTS", "h,i32->", v, 1)
    pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_LIGHTS_FORCED_OFF", "h,b->", v, true)
end

local function vehicle_lights_to_game(v: string)
    pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_LIGHTS_FORCED_OFF", "h,b->", v, false)
    for _, grp in ipairs(K.LIGHT_GROUPS) do
        pcall(vise.native.call, "VEHICLE::_SET_LIGHTS_TO_CONTROL_INPUT_STATE", "h,u32,b,i32,i32->", v, grp, false, 0, 0)
    end
end

local function blackout_vehicle_lights(off: boolean)
    if off then
        local me = L.ped()
        if me == nil then
            return
        end
        local count = 0
        for _ in pairs(blackout.lights_off) do
            count += 1
        end
        if count > 200 then
            for v in pairs(blackout.lights_off) do
                if not L.exists(v) then
                    blackout.lights_off[v] = nil
                end
            end
        end
        -- your own nearby vehicle list only (no hops, no seat reads): once a second on the main tick
        local vehs: { string } = {}
        nearby_vehicles_of(me, vehs, {})
        local mine = L.vehicle()
        if mine ~= nil then
            -- yours every time (you can switch your lights back on)
            vehicle_lights_off(mine)
            blackout.lights_off[mine] = true
        end
        local n = 0
        for _, v in ipairs(vehs) do
            if n >= 64 then
                break
            end
            -- forced off stays: only vehicles not done yet
            if not blackout.lights_off[v] and L.exists(v) then
                vehicle_lights_off(v)
                blackout.lights_off[v] = true
                n += 1
            end
        end
    else
        for v in pairs(blackout.lights_off) do
            if L.exists(v) then
                vehicle_lights_to_game(v)
            end
        end
        blackout.lights_off = {}
    end
end

local function blackout_set(level: number)
    blackout.level = level
    if level == 1 then
        local ok, idx = pcall(vise.native.call, "GRAPHICS::GET_TIMECYCLE_MODIFIER_INDEX", "->i32")
        -- only ours: another script's modifier (a mission's) is left alone
        if blackout.tc_index >= 0 and ok and idx == blackout.tc_index then
            pcall(vise.native.call, "GRAPHICS::CLEAR_TIMECYCLE_MODIFIER", "->")
        end
        blackout.tc_index = -1
        pcall(vise.native.call, "GRAPHICS::DISABLE_LODLIGHTS", "b->", false)
        blackout_vehicle_lights(false)
        return
    end
    pcall(vise.native.call, "GRAPHICS::DISABLE_LODLIGHTS", "b->", true)
    blackout.misses = 0 -- a new pick: try the modifier again
    blackout_modifier_on()
    blackout.next_check = now() + 2
    if level == 3 then
        blackout_vehicle_lights(true)
        blackout.next_lights = now() + 1
    else
        blackout_vehicle_lights(false)
    end
end

local function blackout_tick()
    if blackout.level == 1 then
        return
    end
    local t = now()
    if t >= blackout.next_check then
        blackout.next_check = t + 2
        local ok, idx = pcall(vise.native.call, "GRAPHICS::GET_TIMECYCLE_MODIFIER_INDEX", "->i32")
        -- put back when a weather change or a cutscene dropped it; not when the game has no such
        -- modifier (3 tries gave no index): then a mission's own modifier is left alone
        if ok and idx ~= blackout.tc_index and blackout.misses < 3 and not blackout.paused then
            blackout_modifier_on()
        end
        pcall(vise.native.call, "GRAPHICS::DISABLE_LODLIGHTS", "b->", true)
    end
    if blackout.level == 3 and t >= blackout.next_lights then
        blackout.next_lights = t + 1
        blackout_vehicle_lights(true)
    end
end

----------------------------------------------------------------------------- water

local water = {
    level = 0,
    wave = 0,
}

local function water_level_set(v: number)
    water.level = v
    pcall(vise.native.call, "WATER::_SET_GLOBAL_WATER_HEIGHT_OFFSET", "f32->", v + 0.0)
end

-- 0 = the game's (1.0). Else the slider spread over the scaler range VISE Menu uses and checked
-- (0.1..5.0, "strictly > 0"): 120 = 5x, 25 = about the game's own.
local function wave_height_set(v: number)
    water.wave = v
    local scaler = if v <= 0 then 1.0 else math.clamp(v / 24, 0.1, 5.0)
    pcall(vise.native.call, "WATER::SET_CALMED_WAVE_HEIGHT_SCALER", "f32->", scaler)
end

----------------------------------------------------------------------------- reveal map

K.FOG_MAP = 0x36548962 -- the single fog map of 1.0.2.1 (Kerosene world.cpp)

local function reveal_map()
    L.notify("Revealing map fog ...")
    local sent = 0
    local last_yield = 0
    local slice_end = vise.time.clock() + 0.004
    local give_up = vise.time.clock() + 120
    local y = -8700
    while y <= 9600 do
        local x = -10500
        while x <= 3800 do
            pcall(vise.native.call, "MAP::SET_MINIMAP_FOW_REVEAL_COORDINATE", "v3,u32->", x + 0.0, y + 0.0, 0.0, K.FOG_MAP)
            sent += 1
            -- a few milliseconds of calls a tick, and never more than 2048 (the VM step budget)
            if sent % 64 == 0 and (vise.time.clock() >= slice_end or sent - last_yield >= 2048) then
                last_yield = sent
                L.wait(0)
                if vise.time.clock() > give_up then
                    -- what was revealed so far still shows
                    pcall(vise.native.call, "MAP::_SET_MINIMAP_FOW_SHOULD_UPDATE", "b,u32->", true, K.FOG_MAP)
                    L.log("reveal map: stopped after 120 s (" .. tostring(sent) .. " points)")
                    return
                end
                slice_end = vise.time.clock() + 0.004
            end
            x += 25
        end
        y += 25
    end
    pcall(vise.native.call, "MAP::_SET_MINIMAP_FOW_SHOULD_UPDATE", "b,u32->", true, K.FOG_MAP)
    L.log("reveal map: " .. tostring(sent) .. " points")
    L.notify("Map fog revealed")
end

----------------------------------------------------------------------------- clear area

local clear = {
    radius = nil :: any,
    vehicles = nil :: any,
    peds = nil :: any,
    animals = nil :: any,
    objects = nil :: any,
}

-- MISC::CLEAR_AREA flag mask (VISE trainer.cpp kClearAreaAllFlagsMask, binary-checked bits).
K.CLEAR_AREA_FLAGS = 34351340855 -- 0x7FF7FDD37

local function clear_area_run()
    local me = L.ped()
    if me == nil then
        return
    end
    local cx, cy, cz = L.coords(me)
    if cx == nil then
        return
    end
    local r = clear.radius.value
    local want_veh = clear.vehicles.value == true
    local want_peds = clear.peds.value == true
    local want_animals = clear.animals.value == true
    local want_objects = clear.objects.value == true
    local hops = if r <= 30 then 4 elseif r <= 60 then 10 elseif r <= 120 then 20 else 40
    local peds, vehs = gather(hops, true)
    local mine = L.vehicle(me)
    local okl, last = pcall(vise.native.call, "PLAYER::GET_PLAYERS_LAST_VEHICLE", "->h")
    -- kept: you, other players, the story's own people and cars (population type 7), what the
    -- menu spawned for other features (bodyguards, spooner ...), your current, last and
    -- personal vehicles, and anyone riding in a kept vehicle
    local keep: { [string]: boolean } = { [me] = true }
    for _, h in ipairs(L.tracked()) do
        keep[h] = true
    end
    if mine ~= nil then
        keep[mine] = true
    end
    if okl and L.exists(last) then
        keep[last] = true
    end
    for _, v in ipairs(pv.list) do
        keep[v] = true
    end
    local function within(e: string): boolean
        local x, y, z = L.coords(e)
        if x == nil then
            return false
        end
        local dx, dy, dz = x - cx, y - cy, z - cz
        return dx * dx + dy * dy + dz * dz <= r * r
    end
    local function kept_ped(p: string): boolean
        return keep[p] == true or is_player_ped(p) or population_type(p) == 7
    end
    local removed_p, removed_v, kept_n = 0, 0, 0
    local kept_veh: { [string]: boolean } = {}
    local riders: { [string]: boolean } = {} -- people in kept vehicles
    for vi, v in ipairs(vehs) do
        if L.exists(v) then
            local k = keep[v] == true or population_type(v) == 7
            local occs = {}
            for seat = -1, 2 do
                local occ = ped_in_seat(v, seat)
                if occ ~= nil then
                    table.insert(occs, occ)
                    if not k and kept_ped(occ) then
                        k = true
                    end
                end
            end
            if k then
                kept_veh[v] = true
                for _, occ in ipairs(occs) do
                    riders[occ] = true
                end
            end
        end
        if vi % 16 == 0 then
            L.wait(0)
        end
    end
    local function in_kept_vehicle(p: string): boolean
        return riders[p] == true
    end
    local work = 0
    if want_peds or want_animals then
        for _, p in ipairs(peds) do
            if L.exists(p) and within(p) then
                local okh, human = pcall(vise.native.call, "PED::IS_PED_HUMAN", "h->b", p)
                local is_human = not okh or human ~= false
                if (is_human and want_peds) or (not is_human and want_animals) then
                    if kept_ped(p) or in_kept_vehicle(p) then
                        kept_n += 1
                    elseif L.delete(p) then
                        removed_p += 1
                    end
                end
            end
            work += 1
            if work % 24 == 0 then
                L.wait(0)
            end
        end
    end
    if want_veh then
        for _, v in ipairs(vehs) do
            if L.exists(v) and within(v) then
                if kept_veh[v] then
                    kept_n += 1
                else
                    -- its driver and passengers go with it, so nobody is left standing in the road
                    for seat = -1, 2 do
                        local occ = ped_in_seat(v, seat)
                        if occ ~= nil and not is_player_ped(occ) then
                            L.delete(occ)
                        end
                    end
                    if L.delete(v) then
                        removed_v += 1
                    end
                end
            end
            work += 1
            if work % 24 == 0 then
                L.wait(0)
            end
        end
    end
    if want_objects then
        pcall(vise.native.call, "MISC::CLEAR_AREA", "v3,f32,u64->", cx, cy, cz, r + 0.0, K.CLEAR_AREA_FLAGS)
    end
    L.log(string.format("clear area %d m: %d peds, %d vehicles removed, %d kept", r, removed_p, removed_v, kept_n))
    L.notify(string.format("Clear area: %d peds, %d vehicles", removed_p, removed_v))
end

----------------------------------------------------------------------------- rows other features read

local R: any = {} -- rows by name (filled while the pages are built)

-- A row of another page (shared variables, e.g. Self > Movement > Slow motion).
local function find_row(page_id: string, label: string, kind: string): any
    local p = L.get_page(page_id)
    if p == nil then
        return nil
    end
    for _, r in ipairs(p:rows_list()) do
        if r.kind == kind and r.label == label then
            return r
        end
    end
    return nil
end

----------------------------------------------------------------------------- shared nearby scan

-- One scan a second at most, shared by every feature that needs it (Traffic toggles, EMP, Ped god
-- mode): your nearby lists plus those of two peds found, no waits (main tick).
local scan = {
    at = -10,
    peds = {} :: { string },
    vehs = {} :: { string },
    classified = -20,
    keep = {} :: { [string]: boolean },
    traffic = {} :: { string }, -- vehicles driven by ambient people
    parked = {} :: { string }, -- vehicles nobody drives
}

local function nearby_now(): ({ string }, { string })
    local t = now()
    if t - scan.at >= 1.0 then
        scan.at = t
        scan.peds, scan.vehs = gather(2, false, true)
    end
    return scan.peds, scan.vehs
end

-- Never touched by these features: you, your partner, your current, last and session vehicles and
-- everything other features spawned (bodyguards, Spooner ...).
local function kept_set(): { [string]: boolean }
    local keep: { [string]: boolean } = {}
    local me = L.ped()
    if me ~= nil then
        keep[me] = true
    end
    local mine = L.vehicle()
    if mine ~= nil then
        keep[mine] = true
    end
    local okl, last = pcall(vise.native.call, "PLAYER::GET_PLAYERS_LAST_VEHICLE", "->h")
    if okl and L.exists(last) then
        keep[last] = true
    end
    local okp, partner = pcall(vise.native.call, "PLAYER::_GET_PARTNER_PED", "->h")
    if okp and L.handle_ok(partner) then
        keep[partner] = true
    end
    for _, v in ipairs(pv.list) do
        keep[v] = true
    end
    for _, h in ipairs(L.tracked()) do
        keep[h] = true
    end
    return keep
end

-- Sorts the scanned vehicles into traffic (an ambient driver) and parked (no driver); story mission
-- vehicles (population type 7), players' and kept ones are left out. At most 64 of each.
local function classify()
    nearby_now()
    if scan.classified == scan.at then
        return
    end
    scan.classified = scan.at
    local keep = kept_set()
    scan.keep = keep
    local traffic, parked = {}, {}
    for _, v in ipairs(scan.vehs) do
        if #traffic >= 64 and #parked >= 64 then
            break
        end
        if not keep[v] and L.exists(v) and population_type(v) ~= 7 then
            local d = ped_in_seat(v, -1)
            if d == nil then
                if #parked < 64 then
                    table.insert(parked, v)
                end
            elseif not keep[d] and not is_player_ped(d) and population_type(d) ~= 7 then
                if #traffic < 64 then
                    table.insert(traffic, v)
                end
            end
        end
    end
    scan.traffic, scan.parked = traffic, parked
end

-- Drops handles that no longer exist once a set grows past `max`.
local function prune(set: { [string]: any }, max: number)
    local n = 0
    for _ in pairs(set) do
        n += 1
    end
    if n <= max then
        return
    end
    for e in pairs(set) do
        if not L.exists(e) then
            set[e] = nil
        end
    end
end

local function due(row: any, every_s: number): boolean
    local t = now()
    if (row.next_run or 0) > t then
        return false
    end
    row.next_run = t + every_s
    return true
end

----------------------------------------------------------------------------- population (Ghost town, Traffic, Packed streets)

local dens = {
    cap = nil :: number?, -- the vehicle density cap we set (nil: the game's 1.0)
}

-- Applied every tick: Ghost town (all 0) wins over Packed streets (Extra traffic / Extra peds), which
-- wins over Traffic density. The per-frame multipliers alone move no vehicle global on 1.0.2.1, so the
-- persistent cap is set first (VISE trainer.cpp apply_population_tick, world-time-density section 4);
-- it goes back to 1.0 as soon as none of them is in use, and on unload.
local function density_tick()
    local ghost = R.ghost ~= nil and R.ghost.value == true
    local packed = R.packed ~= nil and R.packed.value == true
    local d = if R.density ~= nil then R.density.value else 100
    local veh: number? = nil
    local ped: number? = nil
    if ghost then
        veh, ped = 0, 0
    elseif packed then
        veh = (if R.extra_traffic ~= nil then R.extra_traffic.value else 1000) / 100
        ped = (if R.extra_peds ~= nil then R.extra_peds.value else 1000) / 100
    elseif d ~= 100 then
        veh = d / 100
    end
    if veh ~= nil then
        local m: number = veh
        if dens.cap ~= m then
            dens.cap = m
            pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_DENSITY_MULTIPLIER_CAP", "f32->", m)
        end
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", m)
        pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_DENSITY_MULTIPLIER_ON_ROADS_THIS_FRAME", "f32->", m)
        pcall(vise.native.call, "VEHICLE::SET_RANDOM_VEHICLE_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", m)
        pcall(vise.native.call, "VEHICLE::SET_PARKED_VEHICLE_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", m)
    elseif dens.cap ~= nil then
        dens.cap = nil
        pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_DENSITY_MULTIPLIER_CAP", "f32->", 1.0)
    end
    if ped ~= nil and math.abs(ped - 1) > 0.01 then
        local p: number = ped
        -- the ped multiplier is unclamped; scenario / wandering ones only lower (VISE)
        pcall(vise.native.call, "PED::SET_PED_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", p)
        if p < 1 then
            pcall(vise.native.call, "PED::SET_SCENARIO_PED_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", p)
            pcall(vise.native.call, "PED::_SET_WANDERING_PED_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", p)
        end
    end
end

local function density_reset()
    if dens.cap ~= nil then
        dens.cap = nil
        pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_DENSITY_MULTIPLIER_CAP", "f32->", 1.0)
    end
end

----------------------------------------------------------------------------- traffic toggles

local frozen_traffic: { [string]: boolean } = {}
local hidden_traffic: { [string]: boolean } = {}
local opened_parked: { [string]: boolean } = {}
local crazy_drivers: { [string]: string } = {} -- driver -> vehicle

K.RUSHED = 1074528293 + 256 + 512 + 2097152 -- GTA V "rushed" driving-style bits (Kerosene autodrive.cpp)
K.CALM = 786603

local function traffic_each(list: { string }, set: { [string]: any }, fn: (string) -> ())
    local n = 0
    for _, v in ipairs(list) do
        if n >= 48 then
            break
        end
        if set[v] == nil and L.exists(v) then
            fn(v)
            n += 1
        end
    end
    prune(set, 256)
end

local function crazy_tick()
    classify()
    local n = 0
    for _, v in ipairs(scan.traffic) do
        if n >= 24 then
            break
        end
        local d = ped_in_seat(v, -1)
        if d ~= nil and crazy_drivers[d] == nil then
            crazy_drivers[d] = v
            n += 1
            pcall(vise.native.call, "PED::SET_DRIVER_ABILITY", "h,f32->", d, 1.0)
            pcall(vise.native.call, "PED::SET_DRIVER_AGGRESSIVENESS", "h,f32->", d, 1.0)
            pcall(vise.native.call, "TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", d, v, 40.0, K.RUSHED, false)
            pcall(vise.native.call, "TASK::SET_DRIVE_TASK_CRUISE_SPEED", "h,f32->", d, 40.0)
        end
    end
    prune(crazy_drivers, 128)
end

local function crazy_off()
    for d, v in pairs(crazy_drivers) do
        -- only a driver still at the wheel of that car (a wander task on one who left it, or whose car
        -- you took, would send them back to it)
        if L.exists(d) and L.exists(v) and not is_dead(d) and ped_in_seat(v, -1) == d then
            pcall(vise.native.call, "PED::SET_DRIVER_AGGRESSIVENESS", "h,f32->", d, 0.5)
            pcall(vise.native.call, "TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", d, v, 15.0, K.CALM, false)
            pcall(vise.native.call, "TASK::SET_DRIVE_TASK_CRUISE_SPEED", "h,f32->", d, 15.0)
        end
    end
    table.clear(crazy_drivers)
end

-- Push cars away: nearby vehicles within 60 m (not yours or kept ones) thrown outward. Job.
local function push_cars_away()
    local me = L.ped()
    if me == nil then
        return
    end
    local px, py = L.coords(me)
    if px == nil then
        return
    end
    local _, vehs = gather(6, true, true)
    local keep = kept_set()
    local n = 0
    for _, v in ipairs(vehs) do
        if n >= 48 then
            break
        end
        if not keep[v] and L.exists(v) then
            local vx, vy = L.coords(v)
            if vx ~= nil then
                local dx, dy = (vx :: number) - (px :: number), (vy :: number) - (py :: number)
                local d = math.sqrt(dx * dx + dy * dy)
                if d <= 60 then
                    if d < 0.5 then
                        dx, dy, d = 1, 0, 1
                    end
                    local speed = 30 * math.clamp(1.4 - d / 60, 0.5, 1.4)
                    pcall(vise.native.call, "ENTITY::SET_ENTITY_VELOCITY", "h,v3->", v, dx / d * speed, dy / d * speed, 6.0)
                    n += 1
                end
            end
        end
    end
    L.notify(string.format("Pushed %d cars", n))
end

----------------------------------------------------------------------------- EMP mode

local emp_set: { [string]: boolean } = {}

local function emp_tick()
    classify()
    local me = L.ped()
    local px, py = L.coords(me)
    if px == nil then
        return
    end
    local n = 0
    local function hit(v: string)
        if n >= 32 or emp_set[v] then
            return
        end
        local vx, vy = L.coords(v)
        if vx ~= nil and dist2d(px :: number, py :: number, vx :: number, vy :: number) <= 80 then
            emp_set[v] = true
            n += 1
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", v, false, true, true)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_UNDRIVEABLE", "h,b->", v, true)
            vehicle_lights_off(v)
        end
    end
    for _, v in ipairs(scan.traffic) do
        hit(v)
    end
    for _, v in ipairs(scan.parked) do
        hit(v)
    end
    prune(emp_set, 256)
end

local function emp_off()
    for v in pairs(emp_set) do
        if L.exists(v) then
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_UNDRIVEABLE", "h,b->", v, false)
            if not blackout.lights_off[v] then
                vehicle_lights_to_game(v)
            end
            if ped_in_seat(v, -1) ~= nil then
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", v, true, true, false)
            end
        end
    end
    table.clear(emp_set)
end

-- A car you get into is yours from then on (the scans skip it): what Freeze traffic, Ghost traffic,
-- Open doors or EMP did to it is undone, so you are never stuck in a frozen, invisible, open or dead
-- car. Once a second.
local function release_mine()
    local mine = L.vehicle()
    if mine == nil then
        return
    end
    if frozen_traffic[mine] then
        frozen_traffic[mine] = nil
        freeze(mine, false)
    end
    if hidden_traffic[mine] then
        hidden_traffic[mine] = nil
        pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", mine, true)
    end
    -- doors only once you sit in it (shutting them while you climb in would fight the entry)
    local me = L.ped()
    if opened_parked[mine] and me ~= nil and (ped_in_seat(mine, -1) == me or ped_in_seat(mine, 0) == me) then
        opened_parked[mine] = nil
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOORS_SHUT", "h,b->", mine, false)
    end
    if emp_set[mine] then
        emp_set[mine] = nil
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_UNDRIVEABLE", "h,b->", mine, false)
        if not blackout.lights_off[mine] then
            vehicle_lights_to_game(mine)
        end
        -- EMP switched it off with auto-start disabled: start it for you
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", mine, true, true, false)
    end
end

----------------------------------------------------------------------------- ped god mode

-- Every ped this menu made invincible, with the reasons ("allies", "all", "pick"): a ped is handed
-- back (SET_ENTITY_INVINCIBLE false) only when no reason is left. You and other features' peds
-- (bodyguards, Spooner) are never touched: they have their own switches.
local god = { by = {} :: { [string]: { [string]: boolean } }, reassert = 0 }

local function set_invincible(p: string, on: boolean)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", p, on)
end

local function god_add(p: string, why: string)
    local r = god.by[p]
    if r == nil then
        r = {}
        god.by[p] = r
        set_invincible(p, true)
    end
    r[why] = true
end

local function god_remove(p: string, why: string)
    local r = god.by[p]
    if r == nil or not r[why] then
        return
    end
    r[why] = nil
    if next(r) == nil then
        god.by[p] = nil
        if L.exists(p) then
            set_invincible(p, false)
        end
    end
end

local function god_clear(why: string)
    local list = {}
    for p, r in pairs(god.by) do
        if r[why] then
            table.insert(list, p)
        end
    end
    for _, p in ipairs(list) do
        god_remove(p, why)
    end
end

local function god_count(why: string): number
    local n = 0
    for _, r in pairs(god.by) do
        if r[why] then
            n += 1
        end
    end
    return n
end

-- Once every 3 s the peds still on the list are made invincible again (a mission script may reset it)
-- and the ones that are gone are forgotten.
local function god_tick()
    local t = now()
    if t < god.reassert or next(god.by) == nil then
        return
    end
    god.reassert = t + 3
    local n = 0
    for p in pairs(god.by) do
        if not L.exists(p) then
            god.by[p] = nil
        elseif n < 64 then
            set_invincible(p, true)
            n += 1
        end
    end
end

local function ally_of_player(p: string, me: string): boolean
    local ok, rel = pcall(vise.native.call, "PED::GET_RELATIONSHIP_BETWEEN_PEDS", "h,h->i32", p, me)
    if not ok or type(rel) ~= "number" or rel < 0 then
        return false
    end
    if rel <= 1 then
        return true -- companion / respect
    end
    -- "like" counts for the story's own people (mission allies)
    return rel == 2 and population_type(p) == 7
end

local function tracked_set(): { [string]: boolean }
    local tracked: { [string]: boolean } = {}
    for _, h in ipairs(L.tracked()) do
        tracked[h] = true
    end
    return tracked
end

-- Partner and mission allies: at most 48 at a time and 64 peds checked a pass (if the game ever
-- answered "companion" for everybody, this still stays small).
local function allies_tick()
    local me = L.ped()
    if me == nil then
        return
    end
    local okp, partner = pcall(vise.native.call, "PLAYER::_GET_PARTNER_PED", "->h")
    local tracked = tracked_set()
    if okp and L.exists(partner) and partner ~= me then
        god_add(partner, "allies")
    end
    local have = god_count("allies")
    local peds = nearby_now()
    local n, checked = 0, 0
    for _, p in ipairs(peds) do
        if n >= 32 or checked >= 64 or have >= 48 then
            break
        end
        if p ~= me and not tracked[p] and (god.by[p] == nil or not god.by[p].allies) and L.exists(p) then
            checked += 1
            if not is_player_ped(p) and ally_of_player(p, me) then
                god_add(p, "allies")
                n += 1
                have += 1
            end
        end
    end
end

-- All nearby peds (100 m): 48 new a pass, 192 at most; when full, the ones left more than 150 m
-- behind are handed back so the peds around you are covered again.
local function all_peds_tick()
    local me = L.ped()
    if me == nil then
        return
    end
    local px, py = L.coords(me)
    if px == nil then
        return
    end
    local have = god_count("all")
    if have >= 192 then
        local far = {}
        for p, r in pairs(god.by) do
            if r.all then
                local x, y = L.coords(p)
                if x == nil or dist2d(px :: number, py :: number, x :: number, y :: number) > 150 then
                    table.insert(far, p)
                end
            end
        end
        for _, p in ipairs(far) do
            god_remove(p, "all")
        end
        have -= #far
    end
    local tracked = tracked_set()
    local peds = nearby_now()
    local n = 0
    for _, p in ipairs(peds) do
        if n >= 48 or have >= 192 then
            break
        end
        if p ~= me and not tracked[p] and (god.by[p] == nil or not god.by[p].all) and L.exists(p) and not is_player_ped(p) then
            local x, y = L.coords(p)
            if x ~= nil and dist2d(px :: number, py :: number, x :: number, y :: number) <= 100 then
                god_add(p, "all")
                n += 1
                have += 1
            end
        end
    end
end

----------------------------------------------------------------------------- master key

-- PC has no door list: the door registry is walked with memory reads on PS5, and VISE cannot find the
-- game image here. Instead the door leaves of the v0.7 prop catalogue (data/places_doors) are looked
-- up near you, 24 models a tick (GET_CLOSEST_OBJECT_OF_TYPE, 20 m), each door object found is turned
-- into its door id, and a locked one is unlocked the scripts' way (_REQUEST_SET_DOOR_FLAGS(id, true,
-- 1, 0, 0), VISE world-doors section 5, seen working in game). Off locks again exactly the doors this
-- unlocked (mask 1, value 1). Door ids are never looped over in bulk (that faulted in VISE's tests).
-- _GET_DOOR_FROM_ENTITY was never called in VISE's tests and reads the object's map-door data (a
-- non-door object would fault), so it is only asked about map objects of door-leaf models: never a
-- mission / script-created object (a Spooner prop, a mission's door prop) or anything this menu
-- spawned, at most 4 new objects a tick, and once per object (the answer is kept per handle).
local mkey = {
    models = nil :: { string }?,
    i = 1,
    pause_until = 0,
    ids = {} :: { [string]: any }, -- object handle -> its door id, or false (not a door to touch)
    id_count = 0,
    unlocked = {} :: { [string]: { x: number, y: number } }, -- door ids this unlocked, where
    count = 0,
    full_warned = false,
}

K.MKEY_MAX = 128

local function mkey_models(): { string }
    if mkey.models == nil then
        local d = load_data("data/places_doors", { doors = "" }, pcall(require, "leonida/sections/data/places_doors"))
        local list = {}
        for k in string.gmatch(tostring(d.doors or ""), "[^,]+") do
            table.insert(list, "0x" .. k)
        end
        mkey.models = list
    end
    return mkey.models :: { string }
end

local function door_id_ok(id: any): boolean
    return type(id) == "string" and string.match(id, "^0[xX]0*$") == nil
end

local function mkey_lock(id: string)
    pcall(vise.native.call, "OBJECT::_REQUEST_SET_DOOR_FLAGS", "u64,b,i32,i32,i32->", id, true, 1, 1, 0)
end

-- All K.MKEY_MAX slots used: doors left far behind (> 150 m) are locked again, which frees their slots.
local function mkey_free_far(px: number, py: number)
    local far = {}
    for id, at in pairs(mkey.unlocked) do
        if dist2d(px, py, at.x, at.y) > 150 then
            table.insert(far, id)
        end
    end
    for _, id in ipairs(far) do
        mkey_lock(id)
        mkey.unlocked[id] = nil
        mkey.count -= 1
    end
    if #far == 0 and not mkey.full_warned then
        mkey.full_warned = true
        L.log(string.format("master key: %d doors unlocked nearby, no more until you move on", K.MKEY_MAX))
    end
end

-- The door id of a found object (resolved once per handle), or nil.
local function mkey_door_id(h: string, tracked: { [string]: boolean }): string?
    local known = mkey.ids[h]
    if known ~= nil then
        return if known == false then nil else known
    end
    local id: any = false
    local okm, mission = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", h)
    if okm and mission == false and not tracked[h] then
        local okd, r = pcall(vise.native.call, "OBJECT::_GET_DOOR_FROM_ENTITY", "h->u64", h)
        if okd and door_id_ok(r) then
            id = r
        end
    end
    if mkey.id_count >= 512 then
        -- forget objects that are gone; start over when that is not enough
        for k in pairs(mkey.ids) do
            if not L.exists(k) then
                mkey.ids[k] = nil
                mkey.id_count -= 1
            end
        end
        if mkey.id_count >= 512 then
            table.clear(mkey.ids)
            mkey.id_count = 0
        end
    end
    mkey.ids[h] = id
    mkey.id_count += 1
    return if id == false then nil else id
end

local function mkey_tick()
    local t = now()
    if t < mkey.pause_until then
        return
    end
    local models = mkey_models()
    if #models == 0 then
        return
    end
    local x, y, z = L.coords()
    if x == nil then
        return
    end
    local tracked: { [string]: boolean }? = nil
    local resolved = 0
    for _ = 1, 24 do
        local m = models[mkey.i]
        mkey.i += 1
        if mkey.i > #models then
            mkey.i = 1
            mkey.pause_until = t + 2.5
            if mkey.count >= K.MKEY_MAX then
                mkey_free_far(x :: number, y :: number)
            end
        end
        local ok, h = pcall(vise.native.call, "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", x, y, z, 20.0, m, 0, false)
        if ok and L.handle_ok(h) and L.exists(h) then
            if mkey.ids[h] == nil then
                resolved += 1
                if tracked == nil then
                    local set: { [string]: boolean } = {}
                    for _, th in ipairs(L.tracked()) do
                        set[th] = true
                    end
                    tracked = set
                end
            end
            local id = mkey_door_id(h, tracked or {})
            if id ~= nil and mkey.unlocked[id] == nil and mkey.count < K.MKEY_MAX then
                local okl, locked = pcall(vise.native.call, "OBJECT::_IS_LOCKED_DOOR", "u64->b", id)
                if okl and locked == true then
                    pcall(vise.native.call, "OBJECT::_REQUEST_SET_DOOR_FLAGS", "u64,b,i32,i32,i32->", id, true, 1, 0, 0)
                    local dx, dy = L.coords(h)
                    mkey.unlocked[id] = { x = dx or x, y = dy or y }
                    mkey.count += 1
                    L.log("master key: unlocked door " .. tostring(id))
                end
            end
        end
        if mkey.pause_until > t or resolved >= 4 then
            break
        end
    end
end

local function mkey_off()
    local n = 0
    for id in pairs(mkey.unlocked) do
        mkey_lock(id)
        n += 1
    end
    if n > 0 then
        L.log(string.format("master key: %d doors locked again", n))
    end
    table.clear(mkey.unlocked)
    table.clear(mkey.ids)
    mkey.id_count = 0
    mkey.count = 0
    mkey.i = 1
    mkey.pause_until = 0
    mkey.full_warned = false
end

----------------------------------------------------------------------------- snow

-- No PC native writes the snow level or the ground cover (Kerosene research/weather/NOTES.md: the
-- override is a game variable no native sets, and VISE scripts cannot write memory). What PC can do is
-- the falling part, the way Kerosene does it: a precipitating weather with the hail module
-- (W_MOD_misc_Hail: white pellets) as the script timecycle modifier, plus gale wind for Blizzard.
local SNOWFALL = {
    { label = "Off" },
    { label = "Light", weather = "am_drizzle", hail = 1.0, wind = -1.0 },
    { label = "Heavy", weather = "am_heavyrain", hail = 1.0, wind = -1.0 },
    { label = "Blizzard", weather = "am_heavyrain", hail = 1.0, wind = 12.0 },
}

local snow = {
    active = false, -- falling snow applied
    tc_index = -1,
    strength = 1.0,
    before = nil :: any, -- the weather pick before snow took over
    wind = false,
    next_check = 0,
}

local function snow_tc_on(strength: number)
    snow.strength = strength
    pcall(vise.native.call, "GRAPHICS::SET_TRANSITION_TIMECYCLE_MODIFIER", "u32,f32->", vise.joaat("w_mod_misc_hail"), 1.0)
    pcall(vise.native.call, "GRAPHICS::SET_TIMECYCLE_MODIFIER_STRENGTH", "f32->", strength)
    local ok, idx = pcall(vise.native.call, "GRAPHICS::GET_TIMECYCLE_MODIFIER_INDEX", "->i32")
    snow.tc_index = if ok and type(idx) == "number" then idx else -1
end

local function snow_tc_off()
    if snow.tc_index >= 0 then
        local ok, idx = pcall(vise.native.call, "GRAPHICS::GET_TIMECYCLE_MODIFIER_INDEX", "->i32")
        -- only ours: another script's modifier (a mission's) is left alone
        if ok and idx == snow.tc_index then
            pcall(vise.native.call, "GRAPHICS::CLEAR_TIMECYCLE_MODIFIER", "->")
        end
    end
    snow.tc_index = -1
    if blackout.level ~= 1 then
        blackout_modifier_on()
    end
end

local function wind_back()
    pcall(vise.native.call, "MISC::SET_WIND_SPEED", "f32->", weather.wind_value or -1.0)
end

-- Snow on with a Snowfall level: falling snow; Snow off (or Snowfall Off): the weather from before.
-- `on` comes from the caller (at unload the core calls on_disable with the row still on).
local function snow_apply(on: boolean)
    local level = if R.snowfall ~= nil then R.snowfall.value else 4
    local s = SNOWFALL[level]
    if on and s ~= nil and s.weather ~= nil then
        if not snow.active then
            snow.before = if weather.hash ~= nil then { hash = weather.hash, seen = weather.seen, game = weather.game_hash } else nil
        end
        snow.active = true
        blackout.paused = true
        weather_pick({ name = s.weather, label = "Snow" })
        snow_tc_on(s.hail)
        snow.next_check = now() + 2
        if s.wind >= 0 then
            pcall(vise.native.call, "MISC::SET_WIND_SPEED", "f32->", s.wind)
            snow.wind = true
        elseif snow.wind then
            wind_back()
            snow.wind = false
        end
        return
    end
    if snow.active then
        snow.active = false
        blackout.paused = false
        snow_tc_off()
        if snow.wind then
            wind_back()
            snow.wind = false
        end
        local b = snow.before
        snow.before = nil
        if b ~= nil then
            weather.hash, weather.seen, weather.game_hash = b.hash, b.seen, b.game
            weather_force(b.hash, true)
            weather_frozen(hold_on())
        else
            weather_release()
        end
    end
end

-- The modifier comes back when a cutscene or a weather change dropped it (not over a Blackout pick).
local function snow_tick()
    if not snow.active or blackout.level ~= 1 then
        return
    end
    local t = now()
    if t < snow.next_check then
        return
    end
    snow.next_check = t + 2
    local ok, idx = pcall(vise.native.call, "GRAPHICS::GET_TIMECYCLE_MODIFIER_INDEX", "->i32")
    if ok and idx ~= snow.tc_index then
        snow_tc_on(snow.strength)
    end
end

----------------------------------------------------------------------------- clouds

-- 1.0.2.1 removed the cloud hat natives; the clouds come with the weather type. Each preset sets the
-- weather type that has those clouds (Kerosene's list of the 168 loaded types); Game hands back.
local CLOUDS = {
    { label = "Game" },
    { label = "Cloudless", weather = "am_highpressure" },
    { label = "Clear", weather = "am_clear" },
    { label = "Scattered", weather = "am_scattered_clouds" },
    { label = "Thin layer", weather = "am_overcast_light" },
    { label = "Thick layer", weather = "am_overcast" },
    { label = "Hurricane", weather = "am_hurricane" },
    { label = "Mixed", weather = "am_mixed" },
    { label = "Mixed heavy", weather = "am_mixed_heavy" },
    { label = "Tropical storm", weather = "am_tropical_storm" },
}

local clouds = { hash = nil :: number? }

local function clouds_apply(item: any)
    if item ~= nil and item.weather ~= nil then
        weather_pick({ name = item.weather, label = item.label })
        clouds.hash = vise.joaat(item.weather)
    elseif clouds.hash ~= nil then
        if weather.hash == clouds.hash then
            weather_release()
        end
        clouds.hash = nil
    end
end

----------------------------------------------------------------------------- clock speed, slow motion

K.CLOCK_SPEEDS = { 0, -1, 0.5, 2, 10 } -- 0 = the game's, -1 = real time (one game minute a minute)

local clockspeed = { game_ms = nil :: number?, set = false }

local function clock_speed_set(idx: number)
    local f = K.CLOCK_SPEEDS[idx] or 0
    if f == 0 then
        if clockspeed.set then
            pcall(vise.native.call, "CLOCK::_RESET_MILLISECONDS_PER_GAME_MINUTE", "->")
            clockspeed.set = false
        end
        return
    end
    if not clockspeed.set or clockspeed.game_ms == nil then
        local ok, ms = pcall(vise.native.call, "CLOCK::GET_MILLISECONDS_PER_GAME_MINUTE", "->i32")
        clockspeed.game_ms = if ok and type(ms) == "number" and ms > 0 and ms < 600000 then ms else 2000
    end
    local ms = if f < 0 then 60000 else (clockspeed.game_ms :: number) / f
    ms = math.clamp(math.floor(ms + 0.5), 1, 600000)
    pcall(vise.native.call, "CLOCK::_SET_MILLISECONDS_PER_GAME_MINUTE", "i32->", ms)
    clockspeed.set = true
end

K.SLOWMO = { 1.0, 0.75, 0.5, 0.25 }
local slowmo = { applied = false, next_keep = 0 }

-- Time > Slow motion and Self > Movement > Slow motion are one variable: the Self row applies it
-- when it exists (it keeps the scale and waits for "Time while menu is open"); else this one does.
local function slowmo_self_row(): any
    return find_row("self_movement", "Slow motion", "list")
end

local function slowmo_apply(idx: number)
    local s = K.SLOWMO[idx] or 1.0
    if s ~= 1.0 then
        slowmo.applied = true
        pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", s)
    elseif slowmo.applied then
        slowmo.applied = false
        pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", 1.0)
    end
end

local function slowmo_tick()
    if not slowmo.applied or R.slowmo == nil then
        return
    end
    local t = now()
    if t < slowmo.next_keep then
        return
    end
    slowmo.next_keep = t + 2
    if type(L.shared) == "table" and L.shared.menu_time_scale == true then
        return
    end
    pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", K.SLOWMO[R.slowmo.value] or 1.0)
end

----------------------------------------------------------------------------- pages

K.NOT_ON_PC = "Not available on PC"

function PB.build_teleport(page: any)
    page:action({
        label = "Teleport to waypoint",
        help = "Teleports you (and your vehicle) to the map waypoint, on the ground.",
        on_select = function(_row: any)
            teleport_to_waypoint()
        end,
    })
    page:toggle({
        label = "Auto teleport to waypoint",
        default = false,
        help = "Teleports you whenever you place a waypoint.",
        on_enable = function(_row: any)
            -- a waypoint already on the map counts as placed now
            local x, y = waypoint()
            tp.last_waypoint = if x ~= nil then { x = x, y = y } else nil
        end,
        on_tick = function(_dt: number, row: any)
            if not due(row, 0.5) then
                return
            end
            local x, y = waypoint()
            if x == nil then
                tp.last_waypoint = nil
                return
            end
            local lw = tp.last_waypoint
            if lw ~= nil and dist2d(lw.x, lw.y, x :: number, y :: number) < 5 then
                return
            end
            if not tp.busy and not L.job_running("Auto teleport to waypoint") then
                tp.last_waypoint = { x = x, y = y }
                L.log(string.format("auto waypoint %d %d", math.floor(x :: number), math.floor(y :: number)))
                L.run("Auto teleport to waypoint", teleport_to_waypoint)
            end
        end,
    })
    page:action({
        label = "Teleport to objective",
        help = "PC: goes to the nearest mission marker on the map (the live objective blip cannot be read yet). Use Teleport to waypoint for an exact spot.",
        on_select = function(_row: any)
            local px, py = L.coords()
            if px == nil then
                return
            end
            local best: any = nil
            local bd = math.huge
            -- the live objective blip (its radar category in K.BLIP_ROLE); the nearest mission marker
            -- of the map location table when that category is not known or the blips cannot be read
            local cat = K.BLIP_ROLE.objective
            local live = if type(cat) == "number" then BL.collect(cat, true) else nil
            if live ~= nil then
                for _, b in ipairs(live) do
                    local d = dist2d(px :: number, py :: number, b.x, b.y)
                    if d > 25 and d < bd then
                        best, bd = b, d
                    end
                end
                if best == nil then
                    L.notify("None on the map")
                    return
                end
                L.log(string.format("objective blip %d at %d %d", best.id, math.floor(best.x), math.floor(best.y)))
                tp_or_notice(best.x, best.y, best.z, false, nil, false)
                return
            end
            for _, p in ipairs(place_list("maploc", "Missions")) do
                local d = dist2d(px :: number, py :: number, p.x, p.y)
                if d > 25 and d < bd then
                    best, bd = p, d
                end
            end
            if best == nil then
                L.notify("None on the map")
                return
            end
            if tp_or_notice(best.x, best.y, best.z, false, nil, true) then
                -- the live objective blip cannot be told apart from other blips on PC yet: this is the
                -- nearest mission marker of the map table, not the mission's current objective
                L.notify("Nearest mission marker: " .. tostring(best.label) .. " (the live objective cannot be read on PC)")
            end
        end,
    })
    page:submenu("Teleport to vehicles", "tp_vehicles")
    page:submenu("Movement & height", "tp_movement")
    page:separator("Locations")
    page:submenu("Places", "tp_places")
    page:submenu("Strip clubs", "tp_clubs", ic({ id = "strip_clubs", param = 0, icon_hash = "0x4e19bc13" }))
    page:submenu("Nightclubs", "tp_clubs", ic({ id = "nightclubs", param = 65536, icon_hash = "0xb33783b6" }))
    page:submenu("Map locations (clubs, stores ...)", "tp_map_locations", ic({ icon_hash = "0x5c2569ac" }))
    page:submenu("Secrets", "tp_secrets")
    page:separator("Saved position")
    page:action({
        label = "Save current position",
        instant = true,
        help = "Stores your current position (kept after a restart).",
        on_select = function(_row: any)
            local e = mover()
            if e == nil then
                return
            end
            local x, y, z = L.coords(e)
            if x == nil then
                return
            end
            tp.saved = { x = x, y = y, z = z, h = L.heading(e) or 0 }
            L.store_set("worldSavedPos", tp.saved)
            L.notify("Saved position")
        end,
        value_text = function(_row: any): string?
            if tp.saved ~= nil then
                return string.format("%d, %d", math.floor(tp.saved.x), math.floor(tp.saved.y))
            end
            return nil
        end,
    })
    page:action({
        label = "Teleport to saved position",
        help = "Teleports to the stored position.",
        on_select = function(_row: any)
            local s = tp.saved
            if s == nil then
                L.notify("Not possible right now")
                return
            end
            tp_or_notice(s.x, s.y, s.z, true, s.h)
        end,
    })
    page:submenu("Saved locations", "xml_locations", ic({
        icon_hash = "0xda8ec24d",
        help = "Named positions in the XML folder: save the current position, teleport, delete, reload.",
    }))
end

function PB.build_tp_vehicles(page: any)
    local type_row: any = nil
    local min_row: any = nil
    page:list({
        label = "Nearest vehicle",
        items = { "Driver", "Passenger" },
        default = 1,
        help = "Press: teleport into the nearest vehicle as driver or passenger.",
        on_select = function(index: number, _item: any, _row: any)
            local filter = L.list_item(type_row) or "All"
            local veh, any = nearest_vehicle(filter, min_row.value, index == 1)
            if veh == nil then
                L.notify(if any then "No free seat" else "No cars nearby")
                return
            end
            enter_vehicle(veh :: string, index == 1)
        end,
    })
    type_row = page:list({
        label = "Nearest: type",
        items = { "All", "Cars", "Bikes", "Aircraft", "Boats" },
        default = 1,
        help = "Vehicle type filter for Nearest vehicle.",
    })
    min_row = page:slider({
        label = "Nearest: not closer than (m)",
        min = 0,
        max = 500,
        step = 10,
        default = 0,
        unit = " m",
        help = "Skip vehicles closer than this.",
    })
    page:list({
        label = "Last used vehicle",
        items = { "Driver", "Passenger" },
        default = 1,
        help = "Press: teleport into your last vehicle as driver or passenger.",
        on_select = function(index: number, _item: any, _row: any)
            local ok, veh = pcall(vise.native.call, "PLAYER::GET_PLAYERS_LAST_VEHICLE", "->h")
            if not ok or not L.exists(veh) then
                if #pv.list > 0 then
                    veh = pv.list[#pv.list]
                end
            end
            if veh == nil or not L.exists(veh) then
                L.notify("No personal vehicles")
                return
            end
            enter_vehicle(veh, index == 1)
        end,
    })
    page:submenu("Personal vehicles", "tp_personal_vehicles")
    page:action({
        label = "Launch vehicle up",
        instant = true,
        help = "Launches your vehicle straight up.",
        on_select = function(_row: any)
            local veh = L.vehicle()
            if veh == nil then
                L.notify("Sit in a vehicle first")
                return
            end
            -- third cell = bone index: -1 is the entity's own velocity, 0 would read bone 0 (VISE trainer.cpp
            -- get_entity_root_velocity, law-peds-world notes)
            local ok, vx, vy = pcall(vise.native.call, "ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", veh, -1)
            if not ok or not finite(vx) then
                vx, vy = 0, 0
            end
            pcall(vise.native.call, "ENTITY::SET_ENTITY_VELOCITY", "h,v3->", veh, vx, vy, 45.0)
        end,
    })
end

function PB.build_tp_movement(page: any)
    local fwd_row: any = nil
    local up_row: any = nil
    page:action({
        label = "Teleport forward",
        help = "Teleports you forward by Forward distance.",
        on_select = function(_row: any)
            local e = mover()
            if e == nil then
                return
            end
            local d = fwd_row.value
            local x, y, z = L.front(d, e, 0)
            if x == nil then
                return
            end
            tp_or_notice(x :: number, y :: number, z, false, nil)
        end,
    })
    fwd_row = page:slider({
        label = "Forward distance (m)",
        min = 5,
        max = 500,
        step = 5,
        default = 25,
        unit = " m",
        fast_step = 25,
        help = "Distance for Teleport forward.",
    })
    page:action({
        label = "Teleport up",
        instant = true,
        help = "Teleports you up by the altitude below.",
        on_select = function(_row: any)
            local e = mover()
            if e == nil then
                return
            end
            local x, y, z = L.coords(e)
            if x == nil then
                return
            end
            put(e, x :: number, y :: number, (z :: number) + up_row.value)
        end,
    })
    up_row = page:slider({
        label = "Teleport up altitude (m)",
        min = 200,
        max = 3000,
        step = 100,
        default = 1000,
        unit = " m",
        help = "Height for Teleport up.",
    })
    page:action({
        label = "Teleport to space (4 km)",
        instant = true,
        help = "Teleports you 4 km up.",
        on_select = function(_row: any)
            local e = mover()
            if e == nil then
                return
            end
            local x, y, z = L.coords(e)
            if x == nil then
                return
            end
            put(e, x :: number, y :: number, (z :: number) + 4000)
            L.notify("Space! Turn on God mode or Infinite parachutes before you drop")
        end,
    })
end

function PB.build_world(page: any)
    page:submenu("Inspector Menu", "inspector", ic({
        icon_hash = "0xd0346e16",
        help = "Nearby peds, vehicles and objects with markers and per-target actions.",
    }))
    page:separator("Environment")
    page:submenu("Weather Menu", "weather", ic({ icon_hash = "0x6f6326bb" }))
    page:submenu("Time Menu", "time", ic({ icon_hash = "0xfcb21626" }))
    page:submenu("Water Menu", "water", ic({ icon_hash = "0xc2e82c2c" }))
    page:submenu("Sky & Physics", "fun_world", ic({
        icon_hash = "0x4a9bc367",
        help = "No gravity, meteors, fireworks, money rain, black hole, bouncy mode.",
    }))
    R.blackout = page:list({
        label = "Blackout",
        items = { "Off", "City", "Everything" },
        default = 1,
        help = "Turns off the city lights (City) or every light, cars too (Everything).",
        on_change = function(index: number, _item: any, _row: any)
            blackout_set(index)
        end,
    })
    page:separator("People & traffic")
    page:submenu("Traffic", "traffic", ic({ icon_hash = "0x682549aa", help = "Density, freeze, ghost and crazy traffic, packed streets." }))
    page:submenu("Ped god mode", "ped_god_mode", ic({ icon_hash = "0x4f4d22fa", help = "Make your partner, mission allies or nearby peds invincible." }))
    R.ghost = page:toggle({
        label = "Ghost town",
        default = false,
        help = "No ambient peds or traffic spawn; off gives the game its population back.",
    })
    page:action({
        label = "Fill the streets now",
        instant = true,
        help = "Adds ambient traffic and pedestrians at once.",
        on_select = function(_row: any)
            pcall(vise.native.call, "VEHICLE::INSTANTLY_FILL_VEHICLE_POPULATION", "->")
            pcall(vise.native.call, "PED::INSTANTLY_FILL_PED_POPULATION", "->")
            L.notify("Fill the streets now")
        end,
    })
    page:toggle({
        label = "EMP mode",
        default = false,
        help = "Vehicles around you lose engine and lights; off lets them run again.",
        on_tick = function(_dt: number, row: any)
            if due(row, 1.0) then
                emp_tick()
            end
        end,
        on_disable = function(_row: any)
            emp_off()
        end,
    })
    page:submenu("Clear area", "clear_area", ic({ icon_hash = "0xec2090b1" }))
    page:separator("Locations & access")
    page:submenu("IPL Menu", "ipl", ic({ icon_hash = "0x21eb8bdf", help = "Interiors, minigame maps, secret and story map sets, All IPLs." }))
    page:toggle({
        label = "Master key (unlock doors)",
        default = false,
        help = "Nearby locked doors are unlocked; off locks those doors again.",
        on_tick = function(_dt: number, _row: any)
            mkey_tick()
        end,
        on_disable = function(_row: any)
            mkey_off()
        end,
    })
    page:action({
        label = "Unlock this safe's code",
        enabled = false,
        disabled_text = K.NOT_ON_PC,
        help = "Not on PC: the game's safe-code discovery natives have no known PC signature, and they change story progress that a save keeps.",
    })
    page:action({
        label = "Unlock all safe codes",
        enabled = false,
        disabled_text = K.NOT_ON_PC,
        help = "Not on PC: the game's safe-code discovery natives have no known PC signature, and they change story progress that a save keeps.",
    })
    page:separator("Special events")
    page:submenu("Chaos & Zombies", "fun_chaos", ic({ icon_hash = "0x9fce4b73" }))
    page:submenu("Alien & UFO", "fun_ufo", ic({ icon_hash = "0x241541b7" }))
end

function PB.build_traffic(page: any)
    R.density = page:slider({
        label = "Traffic density (%)",
        min = 0,
        max = 100,
        step = 10,
        default = 100,
        unit = " %",
        help = "Ambient traffic and parked cars, 100 = game, 0 = empty roads.",
    })
    page:toggle({
        label = "Freeze traffic",
        default = false,
        help = "Traffic stops in place.",
        on_tick = function(_dt: number, row: any)
            if due(row, 1.0) then
                classify()
                traffic_each(scan.traffic, frozen_traffic, function(v: string)
                    frozen_traffic[v] = true
                    freeze(v, true)
                end)
            end
        end,
        on_disable = function(_row: any)
            for v in pairs(frozen_traffic) do
                if L.exists(v) then
                    freeze(v, false)
                end
            end
            table.clear(frozen_traffic)
        end,
    })
    page:toggle({
        label = "Ghost traffic (hidden cars)",
        default = false,
        help = "Traffic cars are invisible.",
        on_tick = function(_dt: number, row: any)
            if due(row, 1.0) then
                classify()
                traffic_each(scan.traffic, hidden_traffic, function(v: string)
                    hidden_traffic[v] = true
                    pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", v, false)
                end)
            end
        end,
        on_disable = function(_row: any)
            for v in pairs(hidden_traffic) do
                if L.exists(v) then
                    pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", v, true)
                end
            end
            table.clear(hidden_traffic)
        end,
    })
    page:toggle({
        label = "Open doors (parked cars)",
        default = false,
        help = "Parked cars have their doors open.",
        on_tick = function(_dt: number, row: any)
            if due(row, 1.0) then
                classify()
                traffic_each(scan.parked, opened_parked, function(v: string)
                    opened_parked[v] = true
                    for door = 0, 5 do
                        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", v, door, false, false)
                    end
                end)
            end
        end,
        on_disable = function(_row: any)
            for v in pairs(opened_parked) do
                if L.exists(v) then
                    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOORS_SHUT", "h,b->", v, false)
                end
            end
            table.clear(opened_parked)
        end,
    })
    page:action({
        label = "Push cars away",
        help = "Pushes the cars around you away.",
        on_select = function(_row: any)
            push_cars_away()
        end,
    })
    page:toggle({
        label = "Crazy traffic",
        default = false,
        help = "Traffic drives recklessly at high speed.",
        on_tick = function(_dt: number, row: any)
            if due(row, 1.0) then
                crazy_tick()
            end
        end,
        on_disable = function(_row: any)
            crazy_off()
        end,
    })
    page:separator("Population")
    R.packed = page:toggle(ic({
        label = "Packed streets",
        default = false,
        icon_hash = "0xdd7c69a9",
        help = "Many more cars and pedestrians (Extra traffic / Extra peds).",
    }))
    R.extra_traffic = page:slider(ic({
        label = "Extra traffic (%)",
        min = 0,
        max = 1000,
        step = 100,
        default = 1000,
        unit = " %",
        icon_hash = "0x682549aa",
        help = "Traffic density for Packed streets.",
    }))
    R.extra_peds = page:slider(ic({
        label = "Extra peds (%)",
        min = 0,
        max = 1000,
        step = 100,
        default = 1000,
        unit = " %",
        icon_hash = "0xaee1aee3",
        help = "Pedestrian density for Packed streets.",
    }))
end

function PB.build_ped_god_mode(page: any)
    page:toggle({
        label = "Partner & mission allies",
        default = false,
        help = "Your partner and mission allies are invincible.",
        on_tick = function(_dt: number, row: any)
            if due(row, 1.0) then
                allies_tick()
            end
        end,
        on_disable = function(_row: any)
            god_clear("allies")
        end,
    })
    page:toggle({
        label = "All nearby peds",
        default = false,
        help = "Every ped around you (100 m) is invincible.",
        on_tick = function(_dt: number, row: any)
            if due(row, 1.0) then
                all_peds_tick()
            end
        end,
        on_disable = function(_row: any)
            god_clear("all")
        end,
    })
    page:submenu("Pick nearby peds", "ped_god_pick", ic({ icon_hash = "0xbc57ccc5", help = "Nearby peds to make invincible one by one." }))
end

local pick = { rebuilding = false }

-- Nearby peds, nearest first (at most 40, 100 m), one toggle each. Main tick (page on_open).
local function fill_ped_pick(page: any)
    pick.rebuilding = true
    page:clear()
    pick.rebuilding = false
    local me = L.ped()
    local px, py = L.coords(me)
    if me == nil or px == nil then
        page:info({ label = "No peds nearby", id = "empty" })
        return
    end
    local peds = gather(4, false)
    local okp, partner = pcall(vise.native.call, "PLAYER::_GET_PARTNER_PED", "->h")
    -- bodyguards and Spooner peds have their own switches: not listed here
    local tracked = tracked_set()
    local keys = {}
    for i, p in ipairs(peds) do
        if i >= 4096 then
            break
        end
        if p ~= me and not tracked[p] and L.exists(p) and not is_player_ped(p) then
            local x, y = L.coords(p)
            if x ~= nil then
                local d = dist2d(px :: number, py :: number, x :: number, y :: number)
                if d <= 100 then
                    table.insert(keys, math.floor(d) * 4096 + i)
                end
            end
        end
    end
    table.sort(keys)
    if #keys == 0 then
        page:info({ label = "No peds nearby", id = "empty" })
        return
    end
    for k = 1, math.min(#keys, 40) do
        local i = keys[k] % 4096
        local d = (keys[k] - i) / 4096
        local p = peds[i]
        local kind = "Ped"
        if okp and p == partner then
            kind = "Partner"
        else
            local okh, human = pcall(vise.native.call, "PED::IS_PED_HUMAN", "h->b", p)
            if okh and human == false then
                kind = "Animal"
            else
                local okm, male = pcall(vise.native.call, "PED::IS_PED_MALE", "h->b", p)
                if okm and male == true then
                    kind = "Man"
                elseif okm and male == false then
                    kind = "Woman"
                end
            end
        end
        local on = god.by[p] ~= nil and god.by[p].pick == true
        page:toggle({
            id = "ped" .. tostring(k),
            label = string.format("%s (%s)", kind, dist_text(d)),
            default = on,
            on_change = function(v: boolean, _row: any)
                if pick.rebuilding then
                    return
                end
                if v then
                    if L.exists(p) then
                        god_add(p, "pick")
                    end
                else
                    god_remove(p, "pick")
                end
            end,
        })
    end
end

function PB.build_weather(page: any)
    page:action({
        label = "Natural weather",
        instant = true,
        help = "Hands the weather back to the game.",
        on_select = function(_row: any)
            if R.snow ~= nil and R.snow.value == true then
                L.set(R.snow, false)
            end
            weather_release()
            clouds.hash = nil
            if R.clouds ~= nil then
                R.clouds.value = 1 -- shown as "Game" again (the weather is already handed back)
            end
            L.notify("Natural weather")
        end,
    })
    weather.hold_row = page:toggle({
        label = "Hold the picked weather",
        default = true,
        keep_on_disable_all = true, -- an option of the weather rows, not a mod
        help = "Keeps the picked weather (no transitions).",
        on_enable = function(_row: any)
            if weather.hash ~= nil then
                weather_force(weather.hash :: number)
                weather_frozen(true)
            end
        end,
        on_disable = function(_row: any)
            weather_frozen(false)
        end,
    })
    R.snow = page:toggle({
        label = "Snow",
        default = false,
        help = "Falling snow (Snowfall). PC cannot lay snow on the ground: no native sets the snow level.",
        on_enable = function(_row: any)
            if R.snowfall ~= nil and R.snowfall.value == 1 then
                L.notify("Snow on the ground is not available on PC")
            end
            snow_apply(true)
        end,
        on_disable = function(_row: any)
            snow_apply(false)
        end,
    })
    R.snowfall = page:list(ic({
        label = "Snowfall",
        items = { "Off", "Light", "Heavy", "Blizzard" },
        default = 4,
        icon_hash = "0x6f6326bb",
        help = "Falling snow while Snow is on (Off: none).",
        on_change = function(_index: number, _item: any, _row: any)
            if R.snow ~= nil and R.snow.value == true then
                snow_apply(true)
            end
        end,
    }))
    R.waves = page:list({
        label = "Waves & wind",
        items = WAVES,
        default = 1,
        help = "Wind and wave strength.",
        on_change = function(_index: number, item: any, _row: any)
            waves_apply(item)
        end,
    })
    R.clouds = page:list({
        id = "clouds_list",
        label = "Clouds",
        items = CLOUDS,
        default = 1,
        help = "Sets the weather type that has these clouds (1.0.2.1 has no separate cloud natives); Game hands back.",
        on_change = function(_index: number, item: any, _row: any)
            clouds_apply(item)
        end,
    })
    page:separator("Weather")
    for _, w in ipairs(WEATHERS) do
        page:action({
            id = w.id or ("w." .. w.label),
            label = w.label,
            instant = true,
            help = "Sets the weather now; kept while Hold the picked weather is on.",
            on_select = function(_row: any)
                -- a picked weather ends Snow first: else Snow stayed On over another weather, kept its hail
                -- modifier, and switching it off later put the pre-snow weather back over this pick
                if R.snow ~= nil and R.snow.value == true then
                    L.set(R.snow, false)
                end
                weather_pick(w)
                -- a weather of its own: the Clouds preset no longer applies (shown as "Game")
                if R.clouds ~= nil and R.clouds.value ~= 1 then
                    R.clouds.value = 1
                    clouds.hash = nil
                end
            end,
        })
    end
end

local function time_page_open(): boolean
    return L.is_open() and L.current_page() == "time"
end

function PB.build_time(page: any)
    clock.sync_row = page:toggle({
        label = "Sync with console clock",
        default = false,
        help = "In-game time follows the Windows clock.",
        on_tick = function(_dt: number, _row: any)
            local t = now()
            if t < clock.next_sync then
                return
            end
            clock.next_sync = t + 1
            local c = console_time()
            if c ~= nil then
                clock_set(c.hour or 0, c.min or 0, c.sec or 0)
            end
        end,
        on_disable = function(_row: any)
            clock.next_sync = 0
        end,
    })
    page:info({
        label = "Console time",
        value_text = function(_row: any): string?
            local ok, s = pcall(vise.time.date, "%H:%M:%S")
            return if ok then s else nil
        end,
    })
    clock.hour_row = page:slider({
        label = "Hour",
        min = 0,
        max = 23,
        step = 1,
        default = 0,
        help = "Sets the in-game hour.",
        on_change = function(v: number, _row: any)
            -- only a change made on the open page: a hot reload hands these values back through
            -- L.set, and the slider only mirrors the clock, so it must not set an old time
            if not time_page_open() then
                return
            end
            clock.touched = now()
            local _, m = clock_get()
            clock_set(v, m or 0, 0)
        end,
    })
    clock.minute_row = page:slider({
        label = "Minute",
        min = 0,
        max = 59,
        step = 1,
        default = 0,
        help = "Sets the in-game minute.",
        on_change = function(v: number, _row: any)
            if not time_page_open() then
                return
            end
            clock.touched = now()
            local h = clock_get()
            clock_set(h or 0, v, 0)
        end,
    })
    clock.freeze_row = page:toggle({
        label = "Freeze time",
        default = false,
        help = "Stops the in-game clock.",
        on_enable = function(_row: any)
            local h, m = clock_get()
            clock.frozen_h, clock.frozen_m = h or 12, m or 0
            pcall(vise.native.call, "CLOCK::PAUSE_CLOCK", "b->", true)
        end,
        on_tick = function(_dt: number, _row: any)
            local t = now()
            if t < clock.next_freeze_check then
                return
            end
            clock.next_freeze_check = t + 1
            if clock.sync_row ~= nil and clock.sync_row.value == true then
                return
            end
            local h, m = clock_get()
            if h ~= nil and (h ~= clock.frozen_h or m ~= clock.frozen_m) then
                -- the game moved it anyway (a cutscene, sleeping): back to the frozen time
                pcall(vise.native.call, "CLOCK::SET_CLOCK_TIME", "i32,i32,i32,b->", clock.frozen_h, clock.frozen_m, 0, false)
                pcall(vise.native.call, "CLOCK::PAUSE_CLOCK", "b->", true)
            end
        end,
        on_disable = function(_row: any)
            pcall(vise.native.call, "CLOCK::PAUSE_CLOCK", "b->", false)
        end,
    })
    R.clock_speed = page:list({
        label = "Clock speed",
        items = { "Game", "Real time", "Slow x0.5", "Fast x2", "Very fast x10" },
        default = 1,
        help = "How fast the in-game clock runs.",
        on_change = function(index: number, _item: any, _row: any)
            clock_speed_set(index)
        end,
    })
    page:action({
        label = "+1 hour",
        instant = true,
        help = "Adds one hour.",
        on_select = function(_row: any)
            local h, m = clock_get()
            if h ~= nil then
                clock_set((h :: number) + 1, m :: number, 0)
                sliders_from_clock()
            end
        end,
    })
    page:action({
        label = "-1 hour",
        instant = true,
        help = "Subtracts one hour.",
        on_select = function(_row: any)
            local h, m = clock_get()
            if h ~= nil then
                clock_set((h :: number) - 1, m :: number, 0)
                sliders_from_clock()
            end
        end,
    })
    R.slowmo = page:list({
        label = "Slow motion",
        items = { "Off", "75%", "50%", "25%" },
        default = 1,
        help = "Slows the whole game down.",
        on_change = function(index: number, _item: any, _row: any)
            local other = slowmo_self_row()
            if other ~= nil then
                if slowmo.applied then
                    slowmo.applied = false -- the Self row applies it from now on
                end
                L.set(other, index)
            else
                slowmo_apply(index)
            end
        end,
    })
    page:separator("Presets")
    local presets = {
        { "Midnight 00:00", 0 },
        { "Dawn 05:00", 5 },
        { "Morning 08:00", 8 },
        { "Noon 12:00", 12 },
        { "Afternoon 16:00", 16 },
        { "Sunset 19:00", 19 },
        { "Night 22:00", 22 },
    }
    for _, p in ipairs(presets) do
        page:action({
            label = p[1],
            instant = true,
            help = "Sets the in-game time.",
            on_select = function(_row: any)
                clock_set(p[2], 0, 0)
                sliders_from_clock()
            end,
        })
    end
end

function PB.build_water(page: any)
    R.water_level = page:slider({
        label = "Water level (m)",
        min = -50,
        max = 300,
        step = 1,
        default = 0,
        unit = " m",
        fast_step = 10,
        help = "Raises or lowers the sea level, 0 = game.",
        on_change = function(v: number, _row: any)
            water_level_set(v)
        end,
    })
    page:toggle({
        label = "Water force field",
        default = false,
        enabled = false,
        disabled_text = K.NOT_ON_PC,
        help = "Not on PC: 1.0.2.1 removed the water calming quads and has no native that pushes water away.",
    })
    page:slider({
        label = "Force field size (m)",
        min = 8,
        max = 40,
        step = 2,
        default = 16,
        unit = " m",
        enabled = false,
        disabled_text = K.NOT_ON_PC,
        help = "Radius of the water force field (not on PC).",
    })
    page:list({
        label = "Water look",
        items = { "Game", "Crystal clear", "Muddy brown", "Blood red", "Tropical turquoise", "Deep blue", "Murky", "Swamp green", "Toxic green", "Black oil", "Milk white" },
        default = 1,
        enabled = false,
        disabled_text = K.NOT_ON_PC,
        help = "Not on PC: no 1.0.2.1 native or known timecycle modifier sets the water colour.",
    })
    R.wave_height = page:slider({
        label = "Wave height",
        min = 0,
        max = 120,
        step = 5,
        default = 0,
        fmt = function(v: number, _row: any): string
            return string.format("%.1f", v / 10)
        end,
        help = "Wave height, 0 = game.",
        on_change = function(v: number, _row: any)
            wave_height_set(v)
        end,
    })
end

function PB.build_clear_area(page: any)
    clear.radius = page:slider({ label = "Radius (m)", min = 10, max = 200, step = 10, default = 50, unit = " m", help = "Radius for Clear area." })
    clear.vehicles = page:toggle({ label = "Vehicles", default = true, keep_on_disable_all = true, help = "Clear area removes vehicles." })
    clear.peds = page:toggle({ label = "Peds", default = true, keep_on_disable_all = true, help = "Clear area removes peds." })
    clear.animals = page:toggle({ label = "Animals", default = false, keep_on_disable_all = true, help = "Clear area removes animals." })
    clear.objects = page:toggle({ label = "Objects", default = false, keep_on_disable_all = true, help = "Clear area removes loose objects." })
    page:action({
        id = "clear_now",
        label = "Clear area",
        help = "Removes the ticked kinds within the radius (never you, your partner or mission people and cars).",
        on_select = function(_row: any)
            clear_area_run()
        end,
    })
end

function PB.build_personal_vehicles(page: any)
    page:clear()
    local list = {}
    local ok, last = pcall(vise.native.call, "PLAYER::GET_PLAYERS_LAST_VEHICLE", "->h")
    local seen: { [string]: boolean } = {}
    for i = #pv.list, 1, -1 do
        local v = pv.list[i]
        if L.exists(v) and not seen[v] then
            seen[v] = true
            table.insert(list, v)
        end
    end
    if ok and L.exists(last) and not seen[last] then
        table.insert(list, last)
    end
    -- personal-vehicle blips (their radar category in K.BLIP_ROLE) of vehicles not listed above
    local blips = {}
    local cat = K.BLIP_ROLE.pv
    local live = if type(cat) == "number" then BL.collect(cat, false) else nil
    for _, b in ipairs(live or {}) do
        local known = false
        for _, v in ipairs(list) do
            local vx, vy = L.coords(v)
            if vx ~= nil and dist2d(b.x, b.y, vx :: number, vy :: number) < 8 then
                known = true
                break
            end
        end
        if not known then
            table.insert(blips, b)
        end
    end
    if #list == 0 and #blips == 0 then
        page:info({ label = "No personal vehicles", id = "empty" })
        return
    end
    local px, py = L.coords()
    for i, b in ipairs(blips) do
        local d = if px ~= nil then dist_text(dist2d(px :: number, py :: number, b.x, b.y)) else nil
        page:action({
            id = "pvb" .. tostring(i),
            label = "Personal vehicle",
            value_text = function(_row: any): string?
                return d
            end,
            on_select = function(_row: any)
                -- next to the blip (the vehicle streams in), then into the vehicle standing there
                if not tp_or_notice(b.x + 3, b.y, b.z, false, nil, false) then
                    return
                end
                local v = BL.vehicle_at(b.x, b.y, 12)
                if v == nil then
                    L.notify("No personal vehicles")
                    return
                end
                enter_vehicle(v :: string, true)
            end,
        })
    end
    for i, v in ipairs(list) do
        local vx, vy = L.coords(v)
        local d = if px ~= nil and vx ~= nil then dist_text(dist2d(px :: number, py :: number, vx :: number, vy :: number)) else nil
        page:action({
            id = "pv" .. tostring(i),
            label = vehicle_name(v),
            value_text = function(_row: any): string?
                return d
            end,
            on_select = function(_row: any)
                if not L.exists(v) then
                    L.notify("No personal vehicles")
                    return
                end
                local ped = L.ped()
                if ped == nil then
                    return
                end
                if free_seat(v, true) ~= nil then
                    -- close enough to stream it in, then the driver seat
                    local x, y, z = L.coords(v)
                    if x ~= nil and L.vehicle(ped) == nil then
                        local qx, qy = L.coords(ped)
                        if qx ~= nil and dist2d(qx :: number, qy :: number, x :: number, y :: number) > 150 then
                            teleport_to(x :: number, y :: number, z, false, nil, true)
                        end
                    end
                    enter_vehicle(v, true)
                else
                    local x, y, z = L.front(3, v, 0)
                    if x ~= nil then
                        tp_or_notice(x :: number, y :: number, z, false, nil, true)
                    end
                end
            end,
        })
    end
end

-- Category rows of Places / Secrets, built from the v0.7 data the first time the page opens.
local function fill_categories(page: any, kind: string)
    if page.built then
        return
    end
    local d = if kind == "secrets" then secrets_data() else places_data()
    page:clear()
    for i, c in ipairs(d.cats or {}) do
        page:submenu(c.name, "tp_place_list", ic({
            id = "cat." .. c.name,
            param = { kind = kind, cat = i, title = c.name },
            icon_hash = c.icon,
        }))
    end
    if #page:rows_list() == 0 then
        page:info({ label = "None on the map", id = "empty" })
        return
    end
    page.built = true
end

----------------------------------------------------------------------------- init

function S.init(core: any)
    L = core
    local saved = L.store_get("worldSavedPos")
    if type(saved) == "table" and finite(saved.x) and finite(saved.y) and finite(saved.z) then
        tp.saved = { x = saved.x, y = saved.y, z = saved.z, h = if finite(saved.h) then saved.h else 0 }
    end

    -- Main Menu rows (v0.7: "Teleport", "World Menu")
    L.main_entry("Teleport", "teleport", L.ORDER.teleport, ic({ icon_hash = "0x9d9cbba2" }))
    L.main_entry("World Menu", "world", L.ORDER.world, ic({ icon_hash = "0x6f6326bb" }))

    PB.build_teleport(L.page("teleport", "Teleport"))
    PB.build_tp_vehicles(L.page("tp_vehicles", "Teleport to vehicles"))
    PB.build_tp_movement(L.page("tp_movement", "Movement & height"))

    L.page("tp_places", "Places", {
        on_open = function(page: any, _param: any)
            fill_categories(page, "places")
        end,
    })

    L.page("tp_clubs", "Strip clubs / Nightclubs", {
        on_open = function(page: any, param: any)
            local night = param == 65536 or param == 1
            local name = if night then "Nightclubs" else "Strip Clubs"
            page.title = if night then "Nightclubs" else "Strip clubs"
            local idx = place_cat_index(name)
            fill_place_rows(page, if idx ~= nil then place_list("places", idx) else {}, "None on the map", false)
        end,
    })

    local maploc = L.page("tp_map_locations", "Map locations")
    for _, c in ipairs(K.MAPLOC_CATS) do
        maploc:submenu(c, "tp_place_list", { id = "cat." .. c, param = { kind = "maploc", cat = c, title = c } })
    end

    L.page("tp_secrets", "Secrets", {
        on_open = function(page: any, _param: any)
            fill_categories(page, "secrets")
        end,
    })

    L.page("tp_place_list", "Place list", {
        on_open = function(page: any, param: any)
            if type(param) ~= "table" then
                page:clear()
                page:info({ label = "None on the map", id = "empty" })
                return
            end
            page.title = tostring(param.title or param.cat)
            if param.kind == "maploc" and param.cat == "All map icons" and not BL.failed then
                -- the live radar blips, read in a job (the table when they cannot be read)
                page:clear()
                page:info({ label = "Loading", id = "empty" })
                if L.run("Map icons", BL.fill_all_icons, page, param) then
                    return
                end
            end
            fill_place_rows(page, place_list(param.kind, param.cat), "None on the map", param.kind == "maploc")
        end,
    })

    L.page("tp_personal_vehicles", "Personal vehicles", {
        on_open = function(page: any, _param: any)
            PB.build_personal_vehicles(page)
        end,
    })

    PB.build_world(L.page("world", "World Menu"))
    PB.build_traffic(L.page("traffic", "Traffic"))
    PB.build_ped_god_mode(L.page("ped_god_mode", "Ped god mode"))
    L.page("ped_god_pick", "Pick nearby peds", {
        on_open = function(page: any, _param: any)
            fill_ped_pick(page)
        end,
    })
    PB.build_weather(L.page("weather", "Weather Menu"))
    PB.build_time(L.page("time", "Time Menu", {
        on_open = function(_page: any, _param: any)
            sliders_from_clock()
        end,
        on_tick = function(_dt: number, _page: any)
            local t = now()
            if t < clock.next_slider_sync or t - clock.touched < 1.5 then
                return
            end
            clock.next_slider_sync = t + 1
            sliders_from_clock()
        end,
    }))
    PB.build_water(L.page("water", "Water Menu"))
    PB.build_clear_area(L.page("clear_area", "Clear area"))

    -- for other sections: the teleport engine (jobs only) and the map reveal (Misc Menu)
    L.world = {
        teleport = function(x: number, y: number, z: number?, heading: number?): boolean
            return tp_or_notice(x, y, z, false, heading, z ~= nil)
        end,
        reveal_map = reveal_map,
    }
    -- The same functions for sections that look in L.shared (Inspector: learn_safe_code is not
    -- offered, safe codes are "Not available on PC"). teleport_to is the exact saved-spot teleport
    -- XML Community uses (job only): returns ok, reason.
    if type(L.shared) ~= "table" then
        L.shared = {}
    end
    L.shared.world = L.world
    L.shared.teleport_to = function(x: number, y: number, z: number, heading: number?): (boolean, string?)
        return teleport_to(x, y, z, true, heading, false)
    end

    -- "Disable all mods": everything here that is not a toggle back to the game's
    L.on_disable_all(function()
        S.restore_world()
    end)
end

-- Lists and sliders that change the world, back to their defaults (their on_change restores the
-- game), plus the weather. Script tick only.
function S.restore_world()
    for _, k in ipairs({ "blackout", "waves", "clouds", "water_level", "wave_height", "density", "clock_speed", "slowmo" }) do
        local r = R[k]
        if r ~= nil then
            L.set(r, r.default)
        end
    end
    if snow.active then
        snow_apply(false)
    end
    if weather.hash ~= nil then
        weather_release()
    end
end

----------------------------------------------------------------------------- tick and unload

function S.on_tick(_dt: number)
    local t = now()
    -- vehicles you drive this session (Personal vehicles, kept by Clear area and Traffic)
    if t >= pv.next_check then
        pv.next_check = t + 1
        local ped = L.ped()
        if ped ~= nil then
            local veh = L.vehicle(ped)
            if veh ~= nil and ped_in_seat(veh, -1) == ped and pv.list[#pv.list] ~= veh then
                remember_vehicle(veh)
            end
        end
        release_mine()
    end
    density_tick()
    warm_tick()
    weather_tick()
    blackout_tick()
    snow_tick()
    god_tick()
    slowmo_tick()
end

function S.on_unload(_reason: string)
    -- toggles are switched off by the core; the rest goes back to the game here
    if snow.active then
        snow.active = false
        snow_tc_off()
        if snow.wind then
            wind_back()
            snow.wind = false
        end
    end
    if blackout.level ~= 1 then
        blackout_set(1)
    end
    if water.level ~= 0 then
        water_level_set(0)
    end
    if water.wave ~= 0 then
        wave_height_set(0)
    end
    if weather.waves then
        waves_apply(WAVES[1])
    end
    if weather.hash ~= nil then
        weather_release()
    end
    density_reset()
    if clockspeed.set then
        clock_speed_set(1)
    end
    if slowmo.applied then
        slowmo_apply(1)
    end
    for p in pairs(god.by) do
        if L.exists(p) then
            set_invincible(p, false)
        end
    end
    table.clear(god.by)
    if tp.busy then
        -- a teleport job ends with the script: never leave you frozen, nor held high in the air
        local home = tp.home
        if home ~= nil and L.exists(home.e) then
            put(home.e, home.x, home.y, home.z)
            stop_moving(home.e)
            freeze(home.e, false)
        end
        local e = mover()
        if e ~= nil then
            freeze(e, false)
        end
        tp.busy = false
        tp.home = nil
    end
end

return S
