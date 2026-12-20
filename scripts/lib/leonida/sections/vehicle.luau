-- Leonida Menu (PC) v0.7 - section "vehicle": Vehicle Menu, Spawn Options Menu, Vehicle Controls, Driving,
-- Protection, Extras, Funny car, Handling, Copy handling, Change engine sound, Stance & wheels
-- (docs/v07/spec_v07.json). GTA VI 1.0.2.1 on VODKA + VISE 0.9.0.
-- Row table, natives, approximations and config keys: docs/sections_v07/vehicle_core.md.
--
-- Spawn Vehicle / class lists / favourites / Game Ready Vehicles / Garage (vehicle_spawn.luau) and Paint /
-- Customize / License plate (vehicle_custom) are other modules now; this one links to their page ids.
-- Shared helpers (current vehicle, mod kit, spawning with the Spawn Options): vehicle_shared.luau.
--
-- Sources (all MIT): letilav0/VISE docs/re-deep/vehicle-physics-controls (doors 0..5, windows 0..11, sirens,
-- indicators, keep engine on, max speed, gravity, repairs), vehicles-driving-traffic (rotation + velocity
-- recipe, seats, drive tasks), entity-lifecycle (visibility), scripts/lib/body_prop.luau (objects found with
-- GET_CLOSEST_OBJECT_OF_TYPE, ATTACH_ENTITY_TO_ENTITY layout), the VISE examples (SET_TIME_SCALE never 0,
-- SET_VEHICLE_INDICATOR_LIGHTS (veh, left, on)); ACDevkit/Kerosene src/vehcustom.cpp, src/autodrive.cpp,
-- engine_vicehook.cpp (APPLY_FORCE push); the PS5 menu's weapon table for the car weapons.

local S = {}
local L: any = nil
local V = require("leonida/sections/vehicle_shared")

local ZERO_H = V.ZERO_H
local SLOT = V.SLOT
local cur_veh, need_veh = V.cur_veh, V.need_veh
local get_speed, get_velocity, set_velocity = V.get_speed, V.get_velocity, V.set_velocity
local set_gravity, in_air, on_all_wheels = V.set_gravity, V.in_air, V.on_all_wheels
local height_above_ground, forward_speed, level_heading = V.height_above_ground, V.forward_speed, V.level_heading
local is_driver, is_aircraft, drive_input = V.is_driver, V.is_aircraft, V.drive_input
local pad_down, pad_pressed, pad_axis = V.pad_down, V.pad_pressed, V.pad_axis
local slot_item, slot_items, set_slot, restore_slot = V.slot_item, V.slot_items, V.set_slot, V.restore_slot
local hex, joaat = V.hex, V.joaat

----------------------------------------------------------------------------- data

-- Stance rows: { label, min, max, front slot name, rear slot name } (slot names from the PS5 menu's strings;
-- the game's front / rear slots are <name>_front / <name>_rear, rim size is wheel_rim_size_*).
local STANCE = {
    { "Ride height", -30, 30, "suspension_front", "suspension_rear" },
    { "Camber", -10, 10, "wheel_camber_front", "wheel_camber_rear" },
    { "Track width", -8, 30, "wheel_spacing_front", "wheel_spacing_rear" },
    { "Rim size", -15, 20, "wheel_rim_size_front", "wheel_rim_size_rear" },
    { "Wheel size", -8, 15, "wheel_size_front", "wheel_size_rear" },
    { "Wheel width", -6, 10, "wheel_width_front", "wheel_width_rear" },
}

local TINT_OPTIONS = {
    "Stock", "None", "Red", "Smoked 30%", "Smoked 50%", "Smoked 70%", "Smoked 90%", "Blue", "Cyan", "Green",
    "Orange", "Pink", "Purple", "Yellow", "Smoked 10%",
}
-- item name suffix per option (index 2..15): light_tint_front_<suffix> / light_tint_rear_<suffix>
local TINT_SUFFIX = {
    nil, "none", "red_01", "black_30", "black_50", "black_70", "black_90", "blue_01", "cyan_01", "green_01",
    "orange_01", "pink_01", "purple_01", "yellow_01", "black_10",
}

local NEON = {
    { "Off" }, { "Red", 255, 0, 0 }, { "Green", 0, 255, 0 }, { "Blue", 0, 60, 255 }, { "Pink", 255, 40, 160 },
    { "Purple", 150, 0, 255 }, { "White", 255, 255, 255 }, { "Cyan", 0, 255, 255 }, { "Yellow", 255, 230, 0 },
    { "Orange", 255, 110, 0 }, { "Rainbow" },
}

-- Funny car disguises: v0.7 list -> the closest prop model of the game (docs/v07/data/spooner_props.json).
local DISGUISES = {
    { "Bike ramp", "prop_am_bike_ramp_01a" },
    { "Bowling ramp", "prop_am_bowling_ramp_01a" },
    { "Shipping container", "prop_am_container_01a" },
    { "Giant tyre", "prop_am_excon_oversizedtire_01a" },
    { "Hay bale", "prop_am_haybale_01a" },
    { "Dumpster", "prop_am_dumpster_01a" },
    { "Sofa", "prop_am_sofa_01a_3s" },
    { "Piano", "prop_am_piano_01a" },
    { "Portable toilet", "prop_am_toilet_portable_01a" },
    { "Coffin", "prop_am_excon_coffin_01a" },
    { "Shopping cart", "prop_am_cart_shopping_01a" },
    { "Dinghy", "prop_am_boat_dinghy_01a" },
}

-- Copy handling: the six drift cars of the v0.7 table at 0x14f8b0 (joaat 0bba2261, 3c4e2113, 63171d46,
-- 56d42971, a6a7128a, cb84df29). PC has no handling-data copy: each is a low-grip / more-power profile.
local DRIFT_CARS = {
    { "'90 Elegy", "elegy", 1.5, 0.55 },
    { "'64 Coquette", "coquette2", 1.3, 0.6 },
    { "'64 Mamba GT", "mambagt", 1.4, 0.6 },
    { "'72 Tulip", "tulip", 1.2, 0.65 },
    { "'68 Stallion", "stallion", 1.5, 0.6 },
    { "'70 Ganado", "ganado", 1.3, 0.65 },
}

-- Car weapons (hold R3): weapon hash from the PS5 menu's weapon table, cooldown s, damage, bullet speed.
local CAR_WEAPONS = {
    nil,
    { 0xF2FB85F4, 0.09, 40, 1000.0 }, -- MG: Goodwin LMG 6
    { 0x7115D13A, 0.8, 150, 80.0 }, -- Grenade: Deever Tech GLR40
    { 0x1FEF3CBD, 0.8, 250, 400.0 }, -- Rocket: Hauners H-AT
    { 0xCECD88AB, 0.6, 1, 150.0 }, -- Flare: Arras Flasher
    { 0x7115D13A, 0.6, 250, 60.0 }, -- Bombs (aircraft): launcher rounds dropped straight down
}

local SPEED_LIMITS = { nil, 30, 50, 80, 120, 160 } -- km/h
local SEE_THROUGH = { nil, 191, 128, 64, 26 } -- alpha for 25 / 50 / 75 / 90 % see-through
local CARRY = { nil, { 0, -6.5, 0.1 }, { 0, 0, 1.6 }, { 0, 3.6, 0.7 } } -- tow behind, roof, forks
local CAR_GRAVITY = { 9.8, 1.62, 3.71, 4.9, 19.6 } -- Normal, Moon, Mars, Low, Heavy (m/s2)

----------------------------------------------------------------------------- state

local rows: any = V.rows
local fly = { veh = nil :: string?, mode = 0, speed = 0, last_r1 = -10 }
local air = { veh = nil :: string?, on = false }
local lift = { veh = nil :: string?, speed = 0 }
local nitro = { veh = nil :: string?, fitted = false, overridden = false, fit_t = 0 }
local autodrive = { started = 0, moving = false, active = false, tasked = false, x = 0, y = 0, z = 0 }
local speedo = { t = 0, text = nil :: string?, pos = 1, height = 0 }
local stance_state = { veh = nil :: string?, t = 0 }
local lights_veh: string? = nil
local lights_forced: string? = nil -- the car whose headlights the Lights row forced (Off / On)
local ind = { veh = nil :: string?, mode = 1, dirty = false }
local alpha = { veh = nil :: string?, mode = 1, dirty = false }
local speedcap = { veh = nil :: string?, applied = false, dirty = false }
local carry = { veh = nil :: string?, other = nil :: string? }
local weap_t = 0
local neon_t = 0
local tracker_t = 0
local trk = { veh = nil :: string?, step = 0 }
local tracker_logged: string? = nil
local maxperf_were: { [number]: boolean } = {}

-- Switches a row back on the next timer tick (not while the core walks its tick list).
local function switch_off(row: any)
    L.after(0, function()
        L.set(row, false)
    end)
end
local function set_later(row: any, v: any)
    L.after(0, function()
        L.set(row, v)
    end)
end

-- A toggle that applies to the vehicle the player is in, moves to the next vehicle and undoes itself on the
-- one left behind. o.keep_on_exit: getting out keeps it on the car you left (Keep engine on is about the
-- moment you leave); it is undone when you sit in another car or switch the row off.
local function veh_toggle(page: any, o: any): any
    local applied: string? = nil
    local function drop()
        if applied ~= nil and L.exists(applied) and o.apply ~= nil then
            o.apply(applied, false)
        end
        applied = nil
    end
    return page:toggle({
        label = o.label,
        key = o.key,
        default = o.default,
        help = o.help,
        icon_hash = o.icon_hash,
        on_enable = function(_row)
            applied = nil
        end,
        on_tick = function(dt, row)
            local v = cur_veh()
            if v == nil and o.keep_on_exit and applied ~= nil then
                if not L.exists(applied) then
                    applied = nil
                end
                return
            end
            if v ~= applied then
                drop()
                applied = v
                if v ~= nil and o.apply ~= nil then
                    o.apply(v, true)
                end
            end
            if v ~= nil and o.tick ~= nil then
                o.tick(v, dt, row)
            end
        end,
        on_disable = function(_row)
            drop()
            if o.off ~= nil then
                o.off()
            end
        end,
    })
end

-- Spawning goes through vehicle_spawn's published API when it is installed (one spawn flow for the whole
-- menu), else through vehicle_shared's.
local function spawn(model: string, name: string?)
    local api = L.veh_spawn
    if type(api) == "table" and type(api.spawn) == "function" then
        local ok, err = pcall(api.spawn, model, name or V.display_name(model))
        if not ok then
            L.log("veh spawn FAILED: " .. L.err_text(err))
            L.notify("That object can't be spawned here")
        end
        return
    end
    V.spawn_vehicle(model, name)
end

----------------------------------------------------------------------------- flying car / air / lift

local function fly_land(v: string?, why: string)
    if v ~= nil and L.exists(v) then
        set_gravity(v, true)
    end
    if fly.mode ~= 0 then
        L.log(string.format("vfly off: mode %d air %d, car %d", fly.mode, if v ~= nil and in_air(v) then 1 else 0,
            if v ~= nil then 1 else 0) .. " (" .. why .. ")")
    end
    fly.mode = 0
    fly.veh = nil
end

local function fly_tick(v: string, dt: number)
    if fly.veh ~= v then
        if fly.veh ~= nil then
            fly_land(fly.veh, "vehicle changed")
        end
        fly.veh = v
        fly.mode = 0
    end
    local now = L.time()
    -- R1 on the controller, E on the keyboard
    local r1 = not L.is_open() and is_driver(v) and not is_aircraft(v) and (pad_pressed("RB") or V.key_pressed("E"))
    if r1 then
        if fly.mode == 0 then
            fly.mode = 1
            fly.speed = get_speed(v)
            set_gravity(v, false)
            L.log(string.format("vfly lift off: height %d cm", math.floor(height_above_ground(v) * 100)))
        elseif now - fly.last_r1 < 0.35 then
            fly.mode = 2
        elseif fly.mode == 2 then
            fly.mode = 1
        end
        fly.last_r1 = now
    end
    if fly.mode == 0 then
        return
    end
    local lx, rt, lt = drive_input(v)
    local top = (L.get(rows.fly_top) or 200) / 3.6
    local h = L.heading(v) or 0
    h -= lx * 1.6 * dt
    fly.speed += (rt * 14 - lt * 20) * dt
    if rt == 0 and lt == 0 then
        fly.speed -= fly.speed * 0.25 * dt
    end
    fly.speed = math.clamp(fly.speed, 0, top)
    local vz = 0
    if fly.mode == 1 then
        if not L.is_open() and is_driver(v) and (pad_down("RB") or V.key_down("E")) then
            vz = 9
        end
    else
        vz = -5
        -- fixed for v0.7 "no crash on ramps": land as soon as the wheels touch, not only below 0.7 m
        if not in_air(v) or height_above_ground(v) < 0.7 or on_all_wheels(v) then
            L.log(string.format("vfly landed: height %d cm", math.floor(height_above_ground(v) * 100)))
            set_gravity(v, true)
            fly.mode = 0
            return
        end
    end
    set_gravity(v, false)
    level_heading(v, h)
    set_velocity(v, -math.sin(h) * fly.speed, math.cos(h) * fly.speed, vz)
end

local function air_tick(v: string, dt: number)
    if air.veh ~= v then
        if air.veh ~= nil and L.exists(air.veh) then
            set_gravity(air.veh, true)
        end
        air.veh = v
        air.on = false
    end
    if fly.mode ~= 0 or is_aircraft(v) or (L.get(rows.lift) or 0) > 0 then
        return -- the flying car / Lift car have the vehicle; aircraft fly by themselves
    end
    local up = in_air(v) and height_above_ground(v) > 0.8
    if not up then
        if air.on then
            set_gravity(v, true)
            air.on = false
        end
        return
    end
    air.on = true
    local lx, rt, lt = drive_input(v)
    local vx, vy = get_velocity(v)
    local speed = math.sqrt(vx * vx + vy * vy)
    speed = math.max(0, speed + (rt * 10 - lt * 15) * dt)
    local h = (L.heading(v) or 0) - lx * 1.2 * dt
    set_gravity(v, false)
    level_heading(v, h)
    set_velocity(v, -math.sin(h) * speed, math.cos(h) * speed, 0)
end

local function lift_off(why: string)
    if lift.veh ~= nil and L.exists(lift.veh) then
        set_gravity(lift.veh, true)
        L.log("lift car off (" .. why .. ")")
    end
    lift.veh = nil
end

-- Lift car (m): the driven car floats this many metres above the ground and keeps driving (steer with the
-- stick, R2 / L2 speed), like Drive in air at a set height.
local function lift_tick(v: string, dt: number, target: number)
    if lift.veh ~= v then
        lift_off("vehicle changed")
        lift.veh = v
        lift.speed = get_speed(v)
    end
    local lx, rt, lt = drive_input(v)
    lift.speed = math.clamp(lift.speed + (rt * 12 - lt * 18) * dt, 0, 90)
    if rt == 0 and lt == 0 then
        lift.speed -= lift.speed * 0.15 * dt
    end
    local h = (L.heading(v) or 0) - lx * 1.4 * dt
    local vz = math.clamp((target - height_above_ground(v)) * 1.5, -8, 8)
    set_gravity(v, false)
    level_heading(v, h)
    set_velocity(v, -math.sin(h) * lift.speed, math.cos(h) * lift.speed, vz)
end

----------------------------------------------------------------------------- handling

local handling_rows: any = {}
local handling_veh: string? = nil

local function handling_apply(v: string)
    -- VISE Menu apply_vehicle_top_speed_mult: MODIFY_VEHICLE_TOP_SPEED clamps to -99..+100 %
    local power = L.get(handling_rows.power) or 1
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE", "h,f32->", v, power)
    local top = L.get(handling_rows.top) or 100
    pcall(vise.native.call, "VEHICLE::MODIFY_VEHICLE_TOP_SPEED", "h,f32->", v, math.clamp(top - 100, -99, 100))
    local grip = L.get(handling_rows.grip) or 1
    local drift = rows.drift ~= nil and L.get(rows.drift) == true
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_REDUCE_GRIP", "h,b->", v, grip < 0.95 or drift)
    handling_veh = v
end

local function handling_stock(): boolean
    for _, r in pairs(handling_rows) do
        if r.value ~= r.default then
            return false
        end
    end
    return true
end

-- Stock handling on the car the page last changed, sliders to stock (Reset handling, Car's own handling,
-- Disable all mods, another car).
local function handling_reset()
    for _, r in pairs(handling_rows) do
        r.value = r.default
    end
    local old = handling_veh
    if old ~= nil and L.exists(old) then
        handling_apply(old)
    end
    handling_veh = nil
end

-- A handling profile (Copy handling): { n = name, p = engine power, g = grip, t = top speed %, mps = the car's
-- estimated top speed or nil }. Applied to the current car through the Handling page's sliders.
local function estimated_mps(v: string): number?
    local ok, s = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_ESTIMATED_MAX_SPEED", "h->f32", v)
    if ok and V.sane(s) and s > 1 then
        return s
    end
    return nil
end

local function capture_profile(v: string): any
    local m = V.model_of(v)
    local name = if m ~= nil then V.display_name(m) else "Vehicle"
    local own = handling_veh == v
    return {
        n = name,
        p = if own then (L.get(handling_rows.power) or 1) else 1,
        g = if own then (L.get(handling_rows.grip) or 1) else 1,
        t = if own then (L.get(handling_rows.top) or 100) else 100,
        mps = estimated_mps(v),
    }
end

local function apply_profile(v: string, prof: any)
    if handling_veh ~= nil and handling_veh ~= v then
        handling_reset()
    end
    local ratio = 1
    local own = estimated_mps(v)
    if type(prof.mps) == "number" and own ~= nil then
        ratio = prof.mps / own
    end
    handling_rows.power.value = math.clamp(math.floor((prof.p or 1) * ratio * 10 + 0.5) / 10, 0.1, 5.0)
    handling_rows.grip.value = math.clamp(math.floor((prof.g or 1) * 10 + 0.5) / 10, 0.3, 3.0)
    handling_rows.top.value = math.clamp(math.floor((prof.t or 100) * ratio / 10 + 0.5) * 10, 50, 300)
    handling_apply(v)
    L.log(string.format("copy handling: %s (power %.1f grip %.1f top %d%%)", tostring(prof.n),
        handling_rows.power.value, handling_rows.grip.value, handling_rows.top.value))
    L.notify("Handling: " .. tostring(prof.n))
end

local remembered: any = nil
local handling_favs: { any } = {}

local function load_handling_favs()
    handling_favs = {}
    local t = L.store_get("vehHandlingFavs")
    if type(t) == "table" then
        for _, f in ipairs(t) do
            if type(f) == "table" and type(f.n) == "string" then
                table.insert(handling_favs, { n = f.n, p = tonumber(f.p) or 1, g = tonumber(f.g) or 1,
                    t = tonumber(f.t) or 100, mps = tonumber(f.mps) })
            end
            if #handling_favs >= 20 then
                break
            end
        end
    end
end

local function add_handling_fav(prof: any): boolean
    if #handling_favs >= 20 then
        L.menu_notice("Favorites are full (20)", 2)
        return false
    end
    table.insert(handling_favs, prof)
    L.store_set("vehHandlingFavs", handling_favs)
    L.menu_notice("Added to Favorites", 2)
    return true
end

----------------------------------------------------------------------------- stance

local stance_rows: { any } = {}
local stance_both_rows: { any } = {} -- the plain "Ride height", "Camber" ... rows (front + rear)
local tint_rows: { any } = {}

local function stance_apply(v: string, srow: any)
    local val = L.get(srow.row)
    local items = slot_items(v, srow.slot)
    local before = slot_item(v, srow.slot)
    if val == 0 then
        restore_slot(v, srow.slot)
    elseif #items > 0 then
        local k = 1 + math.floor((val - srow.min) / (srow.max - srow.min) * (#items - 1) + 0.5)
        set_slot(v, srow.slot, items[math.clamp(k, 1, #items)])
    else
        return
    end
    L.log(string.format("stance %d %d: %s -> %s", val, srow.index, hex(before or 0), hex(slot_item(v, srow.slot) or 0)))
end

-- Fits the picked tint item. An item the game's catalogue does not know (or that belongs to another slot) is
-- never fitted, so the car keeps the tint it has instead of losing it.
local function tint_apply(v: string, t: any, quiet: boolean?)
    local idx = L.get(t.row)
    if idx == 1 then
        restore_slot(v, t.slot)
        return
    end
    local suffix = TINT_SUFFIX[idx]
    if suffix == nil then
        return
    end
    local item = joaat(t.prefix .. suffix)
    if V.item_slot(item) ~= t.slot then
        if not quiet then
            L.menu_notice("Nothing for this vehicle", 2)
        end
        return
    end
    set_slot(v, t.slot, item)
end

local function stance_reset()
    for _, s in ipairs(stance_rows) do
        L.set(s.row, 0)
    end
    for _, t in ipairs(tint_rows) do
        L.set(t.row, 1)
    end
    for _, r in ipairs(stance_both_rows) do
        r.value = 0
    end
end

----------------------------------------------------------------------------- funny car

local disguise = { veh = nil :: string?, prop = nil :: string?, idx = 0, retry = false }

local function disguise_attach()
    local v, p = disguise.veh, disguise.prop
    if v == nil or p == nil or not L.exists(v) or not L.exists(p) then
        return
    end
    local hgt = L.get(rows.disguise_height) or 0.5
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", p, false, false, false)
    pcall(vise.native.call, "ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->",
        p, v, 0, 0.0, 0.0, hgt, 0.0, 0.0, 0.0, false, false, false, false, 2)
end

local function disguise_clear(why: string)
    if disguise.prop ~= nil then
        L.delete(disguise.prop)
        L.untrack(disguise.prop)
    end
    if disguise.veh ~= nil and L.exists(disguise.veh) then
        pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", disguise.veh, true)
        pcall(vise.native.call, "ENTITY::RESET_ENTITY_ALPHA", "h->", disguise.veh)
        alpha.dirty = true -- See-through puts its own alpha back on the car
    end
    if disguise.prop ~= nil or disguise.veh ~= nil then
        L.log("disguise off (" .. why .. ")")
    end
    disguise.prop = nil
    disguise.veh = nil
end

-- Job: the prop is asked for as a static object above the car and found by model near that spot
-- (scripts/lib/body_prop.luau), then pinned to the car with its collision off; the car body is hidden.
local function disguise_job()
    local v = L.vehicle()
    if v == nil then
        L.notify("Get in a vehicle first")
        switch_off(rows.disguise)
        return
    end
    local idx = L.get(rows.disguise_list) or 1
    local d = DISGUISES[idx]
    disguise_clear("new prop")
    local okm, hash = L.request_model(d[2], 8000)
    if not okm then
        L.notify(hash)
        switch_off(rows.disguise)
        return
    end
    local x, y, z = L.coords(v)
    if x == nil then
        L.release_model(hash)
        return
    end
    z += 6
    local function find(): string?
        for _, mission in ipairs({ true, false }) do
            local ok, h = pcall(vise.native.call, "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", x, y, z, 3.0, hash, 0, mission)
            if ok and type(h) == "string" and h ~= ZERO_H and L.exists(h) then
                local m = V.model_of(h)
                if m ~= nil and V.same_model(m, hash) then
                    return h
                end
            end
        end
        return nil
    end
    local before = find()
    local taken = 0
    for _ = 1, 40 do
        local okc, r = pcall(vise.native.call, "VISE::_CREATE_OBJECT", "u64,v3,b->i32", hash, x, y, z, false)
        if not okc then
            break
        end
        taken = r
        if taken == 1 then
            break
        end
        L.wait(0)
    end
    local prop: string? = nil
    if taken == 1 then
        for _ = 1, 100 do
            L.wait(50)
            local h = find()
            if h ~= nil and h ~= before then
                prop = h
                break
            end
        end
    end
    L.release_model(hash)
    if prop == nil then
        L.notify("Spawn queue busy: try again")
        switch_off(rows.disguise)
        return
    end
    if L.get(rows.disguise) ~= true or not L.exists(v) then
        L.delete(prop)
        return
    end
    L.track(prop, "veh_disguise", true)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", prop, true, true)
    disguise.veh, disguise.prop, disguise.idx = v, prop, idx
    disguise_attach()
    -- The car is hidden with alpha 0, not SET_ENTITY_VISIBLE false: a hidden car hides what is
    -- attached to it too (live 2026-12-19: the prop showed for a moment, then the car and prop
    -- were both gone).
    pcall(vise.native.call, "ENTITY::SET_ENTITY_ALPHA", "h,i32,b->", v, 0, false)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", prop, true)
    pcall(vise.native.call, "ENTITY::RESET_ENTITY_ALPHA", "h->", prop)
    L.log("disguise on: " .. d[1])
end

----------------------------------------------------------------------------- pages

local function build_vehicle_menu()
    local page = L.page("vehicle", "Vehicle Menu")
    L.main_entry("Vehicle Menu", "vehicle", L.ORDER.vehicle, { icon_hash = 0x682549aa })

    page:submenu("Spawn Vehicle", "veh_spawn", { help = "Pick a class, then a vehicle. Square adds a favourite." })
    page:input({
        label = "Spawn by name (type it)",
        max = 32,
        placeholder = "Vehicle name (or a part of it)",
        help = "Type a vehicle model name (or part of it) and spawn it.",
        on_submit = function(text, _row)
            local api = L.veh_spawn
            if type(api) == "table" and type(api.find) == "function" then
                local okf, model, name = pcall(api.find, text)
                if okf and type(model) == "string" then
                    spawn(model, name)
                    return
                end
            end
            local e = V.find_model(text)
            if e ~= nil then
                spawn(e.model, e.name)
                return
            end
            local q = string.lower((string.gsub(text, "%s", "")))
            if #q > 0 and L.model_valid(q) then
                spawn(q, q)
            else
                L.notify("That object can't be spawned here")
            end
        end,
    })
    page:submenu("Spawn Options Menu", "veh_spawn_options")
    page:submenu("Garage Menu", "garage", { icon_hash = 0x79b23f08,
        help = "10 banks x 10 slots (100 saved cars) plus XML garage files." })
    page:submenu("Paint", "veh_paint")
    page:submenu("Customize", "veh_customize")
    page:submenu("Handling", "veh_handling")
    page:submenu("Copy handling (drift cars)", "veh_copy_handling", { icon_hash = 0xbe6be285,
        help = "Apply another car's handling to this car, favourite setups, restore the car's own handling." })
    page:submenu("Change engine sound", "veh_engine_sound", { icon_hash = 0x4ed1c639,
        help = "Give the current car the engine sound of another vehicle model." })
    page:submenu("Stance & wheels", "veh_stance")
    page:submenu("Vehicle Controls", "veh_controls", { icon_hash = 0x4e30fbc1,
        help = "Doors, windows, lights, neon, engine, alarm, siren." })
    page:submenu("Driving", "veh_driving", { icon_hash = 0x483bbfab,
        help = "Boost, nitro, jump, flying car, drive on water / underwater, speedometer." })
    page:submenu("Protection", "veh_protection", { icon_hash = 0x27bfd3e2,
        help = "Vehicle god mode, no damage, forcefield, tyres, fuel, auto flip, trackers." })
    page:submenu("Extras", "veh_extras")
    page:submenu("Funny car", "veh_funny_car", { help = "Disguise your car as a prop." })

    page:separator("Quick fixes")
    page:action({
        label = "Repair vehicle",
        instant = true,
        help = "Fixes the current vehicle fully (body, engine, glass).",
        on_select = function()
            local v = need_veh()
            if v ~= nil then
                V.repair_full(v)
                V.wash(v)
                L.notify("Vehicle repaired")
            end
        end,
    })
    page:action({
        label = "Repair car (doors, glass)",
        instant = true,
        help = "Repairs body panels, doors and glass without resetting the engine state.",
        on_select = function()
            local v = need_veh()
            if v ~= nil then
                V.repair_body(v)
                L.notify("Body repaired")
            end
        end,
    })
    page:action({
        label = "Fix engine",
        instant = true,
        help = "Restores engine health only.",
        on_select = function()
            local v = need_veh()
            if v ~= nil then
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", v, 1.0)
                L.notify("Engine fixed")
            end
        end,
    })
    page:action({
        label = "Refill fuel & charger",
        instant = true,
        help = "Fills the fuel tank / EV charge.",
        on_select = function()
            local v = need_veh()
            if v ~= nil then
                pcall(vise.native.call, "VEHICLE::_SET_PETROL_LEVEL_FRACTION", "h,f32->", v, 1.0)
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_PETROL_TANK_HEALTH", "h,f32->", v, 1.0)
                L.notify("Tank full")
            end
        end,
    })
    page:action({
        label = "Flip upright",
        instant = true,
        help = "Puts the current vehicle back on its wheels (also your last car after you got out).",
        on_select = function()
            local v = V.last_veh()
            if v == nil then
                L.notify("Sit in a vehicle first")
                return
            end
            V.flip_upright(v)
        end,
    })
    page:action({
        label = "Wash",
        instant = true,
        help = "Removes dirt from the vehicle (dirt level 0).",
        on_select = function()
            local v = need_veh()
            if v ~= nil then
                V.wash(v)
                L.set(rows.dirt, 0)
            end
        end,
    })
    rows.dirt = page:slider({
        label = "Dirt (%)",
        min = 0,
        max = 100,
        step = 10,
        default = 0,
        unit = " %",
        help = "Sets the vehicle dirt level.",
        on_change = function(val)
            local veh = L.vehicle()
            if veh ~= nil then
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DIRT_LEVEL", "h,f32->", veh, math.clamp(val / 100, 0, 1))
            end
        end,
    })

    page:separator("Tuning & look")
    -- A big kit is read over a few main ticks (V.kit_of answers nil, "pending"): Max performance and All parts
    -- fit their parts on the tick the kit is complete.
    local function kit_pending(v: string): boolean
        local kit, why = V.kit_of(v)
        return kit == nil and why == "pending"
    end
    local maxperf_wait: string? = nil
    local function maxperf_on(v: string)
        if kit_pending(v) then
            maxperf_wait = v
            return
        end
        maxperf_wait = nil
        local were = V.max_performance(v)
        maxperf_were = {}
        for s in pairs(were) do
            maxperf_were[s] = true
        end
        L.log(string.format("max performance %d: brakes %s induction %s gearbox %s boost %s (were)",
            #V.PERF_SLOTS, hex(were[SLOT.brakes] or 0), hex(were[SLOT.induction] or 0),
            hex(were[SLOT.gearbox] or 0), hex(were[SLOT.boost] or 0)))
    end
    veh_toggle(page, {
        label = "Max performance",
        help = "Engine, brakes, gearbox, suspension, armour, turbo at max on the current vehicle.",
        apply = function(v, on)
            if on then
                maxperf_on(v)
            else
                maxperf_wait = nil
                for s in pairs(maxperf_were) do
                    restore_slot(v, s)
                end
                maxperf_were = {}
            end
        end,
        tick = function(v, _dt)
            if maxperf_wait == v then
                maxperf_on(v)
            end
        end,
    })
    page:action({
        label = "Max out nearby cars (chrome)",
        help = "Every car within 60 m gets the best parts, top wheels, the Max out look and max performance.",
        on_select = function()
            local list = {}
            local mine = L.vehicle()
            if mine ~= nil then
                table.insert(list, mine)
            end
            local mx, my = L.coords()
            for _, v in ipairs(V.nearby_vehicles(true)) do
                if v ~= mine then
                    local x, y = L.coords(v)
                    if x ~= nil and mx ~= nil and (x - mx) ^ 2 + (y - my) ^ 2 <= 60 * 60 then
                        table.insert(list, v)
                    end
                end
            end
            if #list == 0 then
                L.notify("No cars nearby")
                return
            end
            local look = L.get(rows.maxout_look) or 1
            local n = 0
            for _, v in ipairs(list) do
                if L.exists(v) then
                    -- kit and palette first: they may wait a tick, which they must not do inside
                    -- with_memory_off (its flag is global while it runs)
                    V.kit_of(v)
                    if look ~= 2 then
                        V.palette(v, SLOT.paint1)
                    end
                    local ok
                    if v == mine then
                        ok = pcall(V.max_out, v, look)
                    else
                        -- only your own car's old parts are remembered (Reset look / switching off)
                        ok = V.with_memory_off(function()
                            V.max_out(v, look)
                        end)
                    end
                    if ok then
                        n += 1
                    end
                end
                L.wait(0) -- one car per tick
            end
            L.log(string.format("max out nearby: %d cars", n))
            L.notify("Maxed out: " .. tostring(n) .. " cars")
        end,
    })
    rows.maxout_look = page:list({
        label = "Max out look",
        items = { "Chrome paint", "Chrome (shop)", "Chrome wrap", "Gold wrap" },
        default = 1,
        help = "Look used by Max out nearby cars: chrome paint, chrome (shop paint), chrome wrap or gold wrap.",
    })
    V.max_out_look = function(): number?
        return L.get(rows.maxout_look)
    end
    local parts_slots: { number } = {}
    local parts_wait: string? = nil
    local function parts_on(v: string)
        if kit_pending(v) then
            parts_wait = v
            return
        end
        parts_wait = nil
        parts_slots = V.all_parts(v)
    end
    veh_toggle(page, {
        label = "All parts (modded)",
        help = "Applies every available visual mod part to the current vehicle.",
        apply = function(v, on)
            if on then
                parts_on(v)
            else
                parts_wait = nil
                V.restore_slots(v, parts_slots)
                parts_slots = {}
            end
        end,
        tick = function(v, _dt)
            if parts_wait == v then
                parts_on(v)
            end
        end,
    })
end

local function build_spawn_options()
    local page = L.page("veh_spawn_options", "Spawn Options Menu")
    -- Preferences for how spawning works, not running mods: "Disable all mods" leaves them.
    V.spawn_rows.inside = page:toggle({
        label = "Spawn inside",
        key = "spawnInside",
        default = true,
        keep_on_disable_all = true,
        help = "Put the player in the driver seat of spawned vehicles.",
    })
    V.spawn_rows.air = page:toggle({
        label = "Aircraft spawn in the air",
        keep_on_disable_all = true,
        help = "On: planes and helicopters spawn airborne with speed instead of on the ground.",
    })
    V.spawn_rows.delete_prev = page:toggle({
        label = "Delete previous spawn",
        key = "deletePreviousSpawn",
        default = true,
        keep_on_disable_all = true,
        help = "Deletes the previously spawned vehicle when a new one spawns.",
    })
    V.spawn_rows.random = page:toggle({
        label = "Random style",
        key = "randomStyle",
        keep_on_disable_all = true,
        help = "Spawned vehicles get a random colour/style.",
    })
    V.spawn_rows.customized = page:toggle({
        label = "Spawn customized",
        key = "spawnCustomized",
        keep_on_disable_all = true,
        help = "The paint, wheel look and plate of the car you are in go onto the new one (maxed out when you are on foot).",
    })
    page:action({
        label = "Delete last spawned",
        instant = true,
        help = "Deletes the last vehicle the menu spawned.",
        on_select = function()
            V.delete_last_spawned()
        end,
    })
end

local function build_controls()
    local page = L.page("veh_controls", "Vehicle Controls")
    page:separator("Doors")
    veh_toggle(page, {
        label = "Open doors",
        help = "Opens all doors of the current vehicle (off closes them).",
        apply = function(v, on)
            if on then
                for door = 0, 5 do
                    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", v, door, false, false)
                end
            else
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOORS_SHUT", "h,b->", v, false)
            end
        end,
    })
    rows.door_index = page:slider({
        label = "Door (0 = all)",
        min = 0,
        max = 8,
        step = 1,
        default = 0,
        help = "Door used by the Door row: 0 = every door, 1 front left, 2 front right, 3 rear left, 4 rear right, 5 bonnet, 6 boot.",
    })
    page:list({
        label = "Door",
        items = { "Open", "Shut", "Break off" },
        default = 1,
        instant = true,
        help = "Cross: open, shut or break off the door chosen above.",
        on_select = function(idx)
            local v = need_veh()
            if v == nil then
                return
            end
            local n = L.get(rows.door_index) or 0
            local doors = {}
            if n == 0 then
                doors = { 0, 1, 2, 3, 4, 5 }
            else
                doors = { n - 1 }
            end
            for _, d in ipairs(doors) do
                if idx == 1 then
                    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", v, d, false, false)
                elseif idx == 2 then
                    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOOR_SHUT", "h,i32,b->", v, d, false)
                else
                    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOOR_BROKEN", "h,i32,b->", v, d, false)
                end
            end
        end,
    })
    rows.lock = veh_toggle(page, {
        label = "Lock doors",
        help = "Locks the current vehicle's doors.",
        apply = function(v, on)
            V.lock_doors(v, on)
        end,
    })
    page:separator("Windows")
    page:list({
        label = "All windows",
        items = { "Roll down", "Roll up", "Smash", "Remove glass" },
        default = 1,
        instant = true,
        help = "Cross: roll down, roll up, smash or remove the glass of every window.",
        on_select = function(idx)
            local v = need_veh()
            if v == nil then
                return
            end
            if idx == 1 then
                pcall(vise.native.call, "VEHICLE::ROLL_DOWN_WINDOWS", "h->", v)
                return
            end
            for w = 0, 11 do
                if idx == 2 then
                    pcall(vise.native.call, "VEHICLE::ROLL_UP_WINDOW", "h,i32->", v, w)
                elseif idx == 3 then
                    pcall(vise.native.call, "VEHICLE::SMASH_VEHICLE_WINDOW", "h,i32->", v, w)
                else
                    pcall(vise.native.call, "VEHICLE::REMOVE_VEHICLE_WINDOW", "h,i32->", v, w)
                end
            end
        end,
    })
    page:separator("Lights")
    rows.lights = page:list({
        label = "Lights",
        items = { "Auto", "Off", "On" },
        default = 1,
        help = "Headlights: game auto, forced off, forced on.",
        on_change = function(_idx)
            lights_veh = nil -- the section tick applies it
        end,
    })
    rows.indicators = page:list({
        label = "Indicators",
        items = { "Off", "Hazards", "Left", "Right" },
        default = 1,
        help = "Indicator lights: off, hazards, left, right.",
        on_change = function(_idx)
            ind.dirty = true
        end,
    })
    local neon_items = {}
    for _, n in ipairs(NEON) do
        table.insert(neon_items, n[1])
    end
    rows.neon = page:list({
        label = "Neon underglow",
        items = neon_items,
        default = 1,
        help = "Neon underglow light under the car in the picked colour (Rainbow cycles).",
    })
    page:separator("Engine, alarm, siren")
    veh_toggle(page, {
        label = "Keep engine on",
        help = "Engine keeps running when you leave the car.",
        keep_on_exit = true,
        apply = function(v, on)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_KEEP_ENGINE_ON_WHEN_ABANDONED", "h,b->", v, on)
        end,
    })
    rows.alarm = veh_toggle(page, {
        label = "Alarm",
        help = "Sounds the vehicle alarm.",
        apply = function(v, on)
            V.set_alarm(v, on)
        end,
    })
    veh_toggle(page, {
        label = "Siren",
        help = "Siren on (emergency vehicles).",
        apply = function(v, on)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_SIREN", "h,b->", v, on)
        end,
    })
    veh_toggle(page, {
        label = "Mute siren",
        help = "Lights without siren sound.",
        apply = function(v, on)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_HAS_MUTED_SIRENS", "h,b->", v, on)
        end,
    })
end

local slowmo = { on = false }
local function slowmo_off()
    if slowmo.on then
        local menu_scale = type(L.shared) == "table" and L.shared.menu_time_scale == true
        if not menu_scale then
            pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", 1.0)
        end
        slowmo.on = false
    end
end

local function build_driving()
    local page = L.page("veh_driving", "Driving")
    page:separator("Boost, jump, fly")
    veh_toggle(page, {
        label = "Nitro (fire with L3)",
        help = "Adds nitro: press L3 in the car for a burst.",
        apply = function(v, on)
            if on then
                nitro.veh, nitro.fitted, nitro.overridden, nitro.fit_t = v, false, false, L.time()
                if not V.has_nitrous(v) then
                    -- the shop's part first (the game's own nitrous, fired with L3), else a capacity
                    local cur = slot_item(v, SLOT.boost)
                    if cur == 0 then
                        V.add_item(v, V.NITROUS_BASIC)
                        nitro.fitted = true
                    end
                    if not V.has_nitrous(v) then
                        pcall(vise.native.call, "VEHICLE::_OVERRIDE_NITROUS_CAPACITY", "h,f32->", v, 100.0)
                        nitro.overridden = true
                    end
                end
                pcall(vise.native.call, "VEHICLE::_SET_NITROUS_LEVEL", "h,f32->", v, 1.0)
            elseif nitro.veh == v then
                if nitro.overridden then
                    pcall(vise.native.call, "VEHICLE::_OVERRIDE_NITROUS_CAPACITY", "h,f32->", v, 0.0)
                end
                if nitro.fitted and slot_item(v, SLOT.boost) == V.NITROUS_BASIC then
                    V.remove_item(v, V.NITROUS_BASIC)
                end
                nitro.veh = nil
            end
        end,
        tick = function(v, _dt)
            if nitro.fitted and not nitro.overridden and L.time() - nitro.fit_t > 1.0 and not V.has_nitrous(v) then
                pcall(vise.native.call, "VEHICLE::_OVERRIDE_NITROUS_CAPACITY", "h,f32->", v, 100.0)
                nitro.overridden = true
            end
        end,
    })
    local nitro_t = 0
    veh_toggle(page, {
        label = "Infinite nitro",
        help = "Nitro never runs out.",
        tick = function(v, _dt)
            if L.time() - nitro_t > 0.25 then
                nitro_t = L.time()
                if V.has_nitrous(v) then
                    pcall(vise.native.call, "VEHICLE::_SET_NITROUS_LEVEL", "h,f32->", v, 1.0)
                end
            end
        end,
    })
    rows.boost = page:action({
        label = "Boost now",
        instant = true,
        help = "Applies a forward speed boost to the current vehicle once (hotkey 'Vehicle boost').",
        on_select = function()
            local v = need_veh()
            if v ~= nil then
                V.boost_now(v)
            end
        end,
    })
    veh_toggle(page, {
        label = "Jump (L3)",
        help = "L3 in a car makes it jump.",
        tick = function(v, _dt)
            if not L.is_open() and pad_pressed("LS") and is_driver(v) and not is_aircraft(v) and not in_air(v) then
                local x, y, z = get_velocity(v)
                set_velocity(v, x, y, z + 8)
            end
        end,
    })
    rows.fly = veh_toggle(page, {
        label = "Flying car (R1 up, R1 twice glides down)",
        help = "R1 lifts off and climbs, R1 twice glides down; steer with the stick, R2 / L2 speed. Keyboard: E for R1, A / D steer, W / S speed.",
        apply = function(v, on)
            if on then
                L.log("vfly on: fly (R1 lifts off)")
            else
                fly_land(v, "switched off")
            end
        end,
        tick = function(v, dt)
            fly_tick(v, dt)
        end,
        off = function()
            fly_land(fly.veh, "switched off")
        end,
    })
    rows.fly_top = page:slider({
        label = "Flying top speed",
        min = 50,
        max = 500,
        step = 25,
        default = 200,
        help = "Top speed of the flying car (km/h).",
    })
    rows.nocap = page:toggle({
        label = "No speed cap (over 335 mph)",
        help = "Lifts the game's vehicle speed cap.",
        on_change = function(on)
            speedcap.dirty = true
            if on then
                L.log("speed cap lifted: was 150 m/s")
            else
                L.log("speed cap back")
            end
        end,
    })
    rows.r2boost = page:slider({
        label = "R2 boost to (km/h, 0 = off)",
        min = 0,
        max = 2000,
        step = 50,
        default = 0,
        unit = " km/h",
        zero_text = "Off",
        fast_step = 200,
        help = "While R2 is held, accelerates the car up to this speed. 0 = off.",
    })

    page:separator("Ground, air, water")
    veh_toggle(page, {
        label = "Stick to ground",
        help = "Pushes the car down so it doesn't flip or take off.",
        tick = function(v, dt)
            if fly.mode ~= 0 or is_aircraft(v) or on_all_wheels(v) or (L.get(rows.lift) or 0) > 0 then
                return
            end
            local x, y, z = get_velocity(v)
            if z > -40 then
                set_velocity(v, x, y, z - 20 * dt)
            end
        end,
    })
    veh_toggle(page, {
        label = "Drive in air",
        help = "Car keeps driving in the air (invisible road).",
        apply = function(v, on)
            if not on then
                set_gravity(v, true)
                air.on = false
            end
        end,
        tick = function(v, dt)
            air_tick(v, dt)
        end,
        off = function()
            if air.veh ~= nil and L.exists(air.veh) then
                set_gravity(air.veh, true)
            end
            air.veh = nil
            air.on = false
        end,
    })
    rows.lift = page:slider({
        label = "Lift car (m)",
        min = 0,
        max = 100,
        step = 5,
        default = 0,
        unit = " m",
        zero_text = "Off",
        help = "Raises the driven car this many metres above the ground while driving (0 = off).",
        on_change = function(val)
            if val == 0 then
                lift_off("set to 0")
            end
        end,
    })
    local water_buf = buffer.create(16)
    veh_toggle(page, {
        label = "Drive on water",
        help = "Car drives on the water surface.",
        tick = function(v, _dt)
            local x, y, z = L.coords(v)
            if x == nil or fly.mode ~= 0 or is_aircraft(v) then
                return
            end
            local ok, yes = pcall(vise.native.call, "WATER::GET_WATER_HEIGHT_NO_WAVES", "v3,buf->b", x, y, z + 2, water_buf)
            if not ok or yes ~= true then
                return
            end
            local wh = buffer.readf32(water_buf, 0)
            if wh == wh and z < wh + 0.9 and z > wh - 6 then
                local vx, vy, vz = get_velocity(v)
                set_velocity(v, vx, vy, math.max(vz, (wh + 0.9 - z) * 6))
            end
        end,
    })
    local uw_t = 0
    veh_toggle(page, {
        label = "Drive underwater",
        help = "Keeps the vehicle running on the sea or lake bed.",
        tick = function(v, _dt)
            if L.time() - uw_t < 0.5 then
                return
            end
            uw_t = L.time()
            local ok, wet = pcall(vise.native.call, "ENTITY::IS_ENTITY_IN_WATER", "h->b", v)
            if not ok or wet ~= true then
                return
            end
            -- water kills the engine and marks the car undriveable: undo both twice a second
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_UNDRIVEABLE", "h,b->", v, false)
            local oke, eh = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_ENGINE_HEALTH", "h->f32", v)
            if oke and type(eh) == "number" and eh < 0.9 then
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", v, 1.0)
            end
            local okr, running = pcall(vise.native.call, "VEHICLE::GET_IS_VEHICLE_ENGINE_RUNNING", "h->b", v)
            if not okr or running ~= true then
                V.engine_on(v)
            end
        end,
    })

    page:separator("Fun")
    rows.slowmo = page:toggle({
        label = "Slow-mo jumps",
        help = "Slow motion while the car is airborne.",
        on_tick = function(_dt, _row)
            local v = cur_veh()
            local menu_scale = type(L.shared) == "table" and L.shared.menu_time_scale == true
            local up = v ~= nil and not is_aircraft(v) and fly.mode == 0 and in_air(v) and height_above_ground(v) > 1.5
            if up and not menu_scale then
                if not slowmo.on then
                    -- never 0 on 1.0.2.1 (the 0.0 time-scale lock trap)
                    pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", 0.35)
                    slowmo.on = true
                end
            elseif slowmo.on then
                slowmo_off()
            end
        end,
        on_disable = function(_row)
            slowmo_off()
        end,
    })
    local magnet_t = 0
    page:toggle({
        label = "Magnet mode",
        help = "Nearby vehicles are pulled toward you (up to 12 cars within 50 m).",
        on_tick = function(_dt, _row)
            local now = L.time()
            if now - magnet_t < 0.1 then
                return
            end
            magnet_t = now
            local mine = cur_veh()
            local mx, my, mz = L.coords(mine)
            if mx == nil then
                return
            end
            local n = 0
            for _, o in ipairs(V.nearby_vehicles()) do
                if n >= 12 then
                    break
                end
                if o ~= mine and o ~= carry.other then
                    local x, y, z = L.coords(o)
                    if x ~= nil then
                        local dx, dy, dz = mx - x, my - y, mz - z
                        local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                        if d > 6 and d < 50 then
                            local s = math.min(20, d) / d
                            local _, _, vz = get_velocity(o)
                            set_velocity(o, dx * s, dy * s, math.max(vz, dz * s))
                            n += 1
                        end
                    end
                end
            end
        end,
    })
    local pin_t = 0
    local pin_hit: { [string]: number } = {}
    local pin_count = 0
    page:toggle({
        label = "Pinball mode",
        help = "Vehicles bounce off you / your car like a pinball.",
        on_tick = function(_dt, _row)
            local now = L.time()
            if now - pin_t < 0.05 then
                return
            end
            pin_t = now
            local mine = cur_veh()
            local mx, my, mz = L.coords(mine)
            if mx == nil then
                return
            end
            if pin_count > 64 then
                pin_hit = {}
                pin_count = 0
            end
            for _, o in ipairs(V.nearby_vehicles()) do
                if o ~= mine and o ~= carry.other and (pin_hit[o] == nil or now - pin_hit[o] > 0.7) then
                    local x, y, z = L.coords(o)
                    if x ~= nil then
                        local dx, dy = x - mx, y - my
                        local d = math.sqrt(dx * dx + dy * dy)
                        if d < 7 and math.abs(z - mz) < 4 then
                            local s = 25 / math.max(d, 0.5)
                            set_velocity(o, dx * s, dy * s, 6)
                            if pin_hit[o] == nil then
                                pin_count += 1
                            end
                            pin_hit[o] = now
                        end
                    end
                end
            end
        end,
        on_disable = function(_row)
            pin_hit = {}
            pin_count = 0
        end,
    })
    rows.gravity = page:list({
        label = "Car gravity",
        items = { "Normal", "Moon", "Mars", "Low", "Heavy" },
        default = 1,
        help = "Gravity for your car while it is in the air: Normal, Moon, Mars, Low, Heavy.",
    })

    page:separator("Speedometer")
    rows.speedo = page:list({
        label = "Speedometer",
        key = "speedometer",
        items = { "Off", "km/h", "mph" },
        default = 1,
        help = "On-screen speed readout in km/h or mph while in a vehicle.",
        on_change = function(idx)
            if idx == 1 then
                speedo.text = nil
            end
        end,
    })
    rows.speedo_pos = page:list({
        label = "Speedometer position",
        items = { "Bottom right", "Bottom centre", "Right, middle", "Top right", "Left, above the map" },
        default = 1,
        help = "Speedometer screen position (five places).",
        on_change = function(idx)
            speedo.pos = idx
        end,
    })
    rows.speedo_height = page:slider({
        label = "Speedometer height",
        min = -10,
        max = 10,
        step = 1,
        default = 0,
        help = "Moves the speedometer up / down.",
        on_change = function(val)
            speedo.height = val
        end,
    })
end

local function build_protection()
    local page = L.page("veh_protection", "Protection")
    rows.godmode = veh_toggle(page, {
        label = "God mode",
        key = "vehicleGodMode",
        help = "Current vehicle can't be damaged or destroyed.",
        apply = function(v, on)
            -- VISE Menu apply_vehicle_godmode_flags (_SHIELD_VEHICLE_PROOFS takes an inverted BOOL)
            pcall(vise.native.call, "ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", v, on)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_STRONG", "h,b->", v, on)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_CAN_BE_VISIBLY_DAMAGED", "h,b->", v, not on)
            pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_DEFORMATION_DISABLED", "h,b->", v, on)
            pcall(vise.native.call, "VEHICLE::_SHIELD_VEHICLE_PROOFS", "h,b->", v, not on)
            if on then
                V.repair_full(v)
            elseif L.get(rows.novisual) == true and v == cur_veh() then
                -- switched off in this car while No visual damage stays on: keep that one's flags
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_CAN_BE_VISIBLY_DAMAGED", "h,b->", v, false)
                pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_DEFORMATION_DISABLED", "h,b->", v, true)
            end
        end,
        tick = function(v, _dt)
            -- keep the engine alive (fire, bullets into the bonnet)
            local ok, eh = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_ENGINE_HEALTH", "h->f32", v)
            if ok and type(eh) == "number" and eh < 0.9 then
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", v, 1.0)
            end
        end,
    })
    rows.novisual = veh_toggle(page, {
        label = "No visual damage",
        key = "noVisualDamage",
        help = "Vehicle keeps a clean body (no deformation).",
        apply = function(v, on)
            if not on and L.get(rows.godmode) == true and v == cur_veh() then
                return -- God mode still keeps this car clean
            end
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_CAN_BE_VISIBLY_DAMAGED", "h,b->", v, not on)
            pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_DEFORMATION_DISABLED", "h,b->", v, on)
            if on then
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_FIXED", "h->", v)
            end
        end,
    })
    veh_toggle(page, {
        label = "No contact (pass through cars)",
        help = "Your vehicle passes through other vehicles (no collision with cars).",
        tick = function(v, _dt)
            for _, other in ipairs(V.nearby_vehicles()) do
                if other ~= v then
                    -- third argument: this frame only, so collisions come back by themselves when off
                    pcall(vise.native.call, "ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", v, other, true)
                    pcall(vise.native.call, "ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", other, v, true)
                end
            end
        end,
    })
    local ff = { veh = nil :: string?, t = 0, vx = 0, vy = 0, vz = 0, speed = 0 }
    veh_toggle(page, {
        label = "Car forcefield (keep speed)",
        help = "Throws nearby cars away from your car while it keeps its speed.",
        tick = function(v, _dt)
            if ff.veh ~= v then
                -- another car: never give it the last car's velocity
                ff.veh, ff.speed = v, 0
            end
            -- keep speed: a hit that took more than a third of the speed is undone with last tick's velocity,
            -- once (speed 0 afterwards, so a wall cannot make it push the car into the wall every tick)
            local speed = get_speed(v)
            if ff.speed > 5 and speed < ff.speed * 0.66 and not in_air(v) then
                set_velocity(v, ff.vx, ff.vy, ff.vz)
                ff.speed = 0
            else
                ff.vx, ff.vy, ff.vz = get_velocity(v)
                ff.speed = speed
            end
            local now = L.time()
            if now - ff.t < 0.1 then
                return
            end
            ff.t = now
            local mx, my, mz = L.coords(v)
            if mx == nil then
                return
            end
            for _, o in ipairs(V.nearby_vehicles()) do
                if o ~= v and o ~= carry.other then
                    local x, y, z = L.coords(o)
                    if x ~= nil then
                        local dx, dy = x - mx, y - my
                        local d = math.sqrt(dx * dx + dy * dy)
                        if d < 10 and math.abs(z - mz) < 5 then
                            local s = 22 / math.max(d, 0.5)
                            pcall(vise.native.call, "ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", v, o, true)
                            set_velocity(o, dx * s, dy * s, 5)
                        end
                    end
                end
            end
        end,
        off = function()
            ff.speed = 0
            ff.veh = nil
        end,
    })
    rows.bulletproof = veh_toggle(page, {
        label = "Bulletproof tyres",
        key = "bulletproofTyres",
        help = "Tyres can't burst.",
        apply = function(v, on)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_TYRES_CAN_BURST", "h,b->", v, not on)
            if on then
                for tyre = 0, 7 do
                    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_TYRE_FIXED", "h,i32->", v, tyre)
                end
            end
        end,
    })
    rows.fuel = veh_toggle(page, {
        label = "Infinite fuel",
        key = "infiniteFuel",
        help = "Fuel never drops.",
        apply = function(v, on)
            -- Kerosene NOTES "Fuel": min level fraction 1.0 keeps every tank full, 0.0 is the game's
            if on then
                pcall(vise.native.call, "VEHICLE::_SET_PETROL_LEVEL_FRACTION", "h,f32->", v, 1.0)
            end
            pcall(vise.native.call, "VEHICLE::_SET_MIN_PETROL_LEVEL_FRACTION", "h,f32->", v, if on then 1.0 else 0.0)
        end,
    })
    local flip_since = -1
    rows.autoflip = veh_toggle(page, {
        label = "Auto flip",
        key = "autoFlip",
        help = "Vehicle flips itself upright when it lands on its roof/side.",
        tick = function(v, _dt)
            local ok, up = pcall(vise.native.call, "ENTITY::GET_ENTITY_UPRIGHT_VALUE", "h->f32", v)
            local tipped = ok and type(up) == "number" and up < 0.35
            if tipped and get_speed(v) < 3 and not in_air(v) then
                if flip_since < 0 then
                    flip_since = L.time()
                elseif L.time() - flip_since > 1.0 then
                    V.flip_upright(v)
                    flip_since = -1
                end
            else
                flip_since = -1
            end
        end,
    })
    rows.tracker = page:toggle({
        label = "Remove tracker (no police)",
        default = true,
        help = "Removes the police tracker from your current vehicle continuously.",
        -- the work runs in the section tick while the row is on (it starts On)
    })
    page:action({
        label = "Remove trackers on nearby cars",
        instant = true,
        help = "Removes trackers from your car and the cars around you.",
        on_select = function()
            local n = 0
            local mine = L.vehicle()
            if mine ~= nil and V.remove_trackers(mine) then
                n += 1
            end
            for _, v in ipairs(V.nearby_vehicles(true)) do
                if v ~= mine and V.remove_trackers(v) then
                    n += 1
                end
            end
            L.log(string.format("trackers removed: %d", n))
            L.notify("Trackers removed: " .. tostring(n))
        end,
    })
    -- Steal locked cars: parked cars within 6 m are unlocked (keys and the never-unlock flag cleared); their
    -- lock status is remembered and put back when the row goes off (not on the car you are in).
    local stolen: { [string]: number } = {}
    local stolen_n = 0
    local steal_t = 0
    page:toggle({
        label = "Steal locked cars (motels, hideouts)",
        help = "Lets you enter and drive parked cars the game normally blocks; off restores the lock.",
        on_tick = function(_dt, _row)
            local now = L.time()
            if now - steal_t < 0.25 then
                return
            end
            steal_t = now
            local px, py, pz = L.coords()
            if px == nil then
                return
            end
            if stolen_n >= 32 then
                -- forget cars that are gone so the cap never stops the feature for good
                for v in pairs(stolen) do
                    if not L.exists(v) then
                        stolen[v] = nil
                        stolen_n -= 1
                    end
                end
            end
            for _, v in ipairs(V.nearby_vehicles()) do
                if stolen[v] == nil and stolen_n < 32 then
                    local x, y, z = L.coords(v)
                    if x ~= nil and (x - px) ^ 2 + (y - py) ^ 2 + (z - pz) ^ 2 < 36 then
                        local ok, st = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_DOOR_LOCK_STATUS", "h->i32", v)
                        if ok and type(st) == "number" and st > 1 then
                            stolen[v] = st
                            stolen_n += 1
                            V.unlock_vehicle(v)
                            L.log(string.format("steal: unlocked a car (lock %d)", st))
                        end
                    end
                end
            end
        end,
        on_disable = function(_row)
            local mine = L.vehicle()
            for v, st in pairs(stolen) do
                if v ~= mine and L.exists(v) then
                    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOORS_LOCKED", "h,i32->", v, st)
                end
            end
            stolen = {}
            stolen_n = 0
        end,
    })
end

local function carry_release(why: string)
    if carry.other ~= nil and L.exists(carry.other) then
        pcall(vise.native.call, "ENTITY::DETACH_ENTITY", "h,b,b->", carry.other, false, false)
        L.log("carry: released (" .. why .. ")")
    end
    carry.other = nil
    carry.veh = nil
end

local function carry_apply(idx: number)
    carry_release("changed")
    local spec = CARRY[idx]
    if spec == nil then
        return
    end
    local mine = L.vehicle()
    if mine == nil then
        L.menu_notice("Sit in a vehicle first", 2)
        set_later(rows.carry, 1)
        return
    end
    local mx, my, mz = L.coords(mine)
    local best, best_d = nil, 20 * 20
    for _, o in ipairs(V.nearby_vehicles(true)) do
        if o ~= mine then
            local x, y, z = L.coords(o)
            if x ~= nil and mx ~= nil then
                local d = (x - mx) ^ 2 + (y - my) ^ 2 + (z - mz) ^ 2
                if d < best_d then
                    best, best_d = o, d
                end
            end
        end
    end
    if best == nil then
        L.menu_notice("No cars nearby", 2)
        set_later(rows.carry, 1)
        return
    end
    pcall(vise.native.call, "ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->",
        best, mine, 0, spec[1], spec[2], spec[3], 0.0, 0.0, 0.0, false, false, false, false, 2)
    carry.veh, carry.other = mine, best
end

local function build_extras()
    local page = L.page("veh_extras", "Extras")
    page:separator("Car")
    veh_toggle(page, {
        label = "Freeze vehicle",
        help = "Freezes the current vehicle in place.",
        apply = function(v, on)
            pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", v, on)
        end,
    })
    local fire_t = 0
    veh_toggle(page, {
        label = "Car on fire",
        help = "Sets the current car on fire (kept burning without exploding while on).",
        apply = function(v, on)
            if on then
                pcall(vise.native.call, "FIRE::START_ENTITY_FIRE", "h,f32,i32,i32->", v, 0.0, 0, 0)
                fire_t = L.time()
            else
                -- 1.0.2.1: (entity, BOOL, BOOL) (natives-verified: +0x10 b, +0x18 b; Kerosene TRUE, TRUE)
                pcall(vise.native.call, "FIRE::STOP_ENTITY_FIRE", "h,b,b->", v, true, true)
            end
        end,
        tick = function(v, _dt)
            local now = L.time()
            if now - fire_t < 0.5 then
                return
            end
            fire_t = now
            -- keep the tank and engine from blowing up, light it again when the fire went out
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_PETROL_TANK_HEALTH", "h,f32->", v, 1.0)
            local oke, eh = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_ENGINE_HEALTH", "h->f32", v)
            if oke and type(eh) == "number" and eh < 0.5 then
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", v, 0.8)
            end
            local okb, bh = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_BODY_HEALTH", "h->f32", v)
            if okb and type(bh) == "number" and bh < 0.5 then
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_BODY_HEALTH", "h,f32->", v, 0.8)
            end
            local okf, burning = pcall(vise.native.call, "FIRE::IS_ENTITY_ON_FIRE", "h->b", v)
            if okf and burning == false then
                pcall(vise.native.call, "FIRE::START_ENTITY_FIRE", "h,f32,i32,i32->", v, 0.0, 0, 0)
            end
        end,
    })
    rows.drift = veh_toggle(page, {
        label = "Drift mode (low tyre grip)",
        help = "Low tyre grip for drifting.",
        apply = function(v, on)
            local keep = handling_veh == v and (L.get(handling_rows.grip) or 1) < 0.95
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_REDUCE_GRIP", "h,b->", v, on or keep)
        end,
    })

    page:separator("Driving")
    page:toggle({
        label = "Instant stop (L2+X)",
        help = "L2 + X (Cross) stops the car dead.",
        on_tick = function(_dt, _row)
            local v = cur_veh()
            if v == nil or L.is_open() or not is_driver(v) then
                return
            end
            if pad_axis("LT") > 0.5 and pad_pressed("A") then
                set_velocity(v, 0, 0, 0)
                forward_speed(v, 0)
            end
        end,
    })
    rows.car_weapons = page:list({
        label = "Car weapons (hold R3)",
        items = { "Off", "MG", "Grenade", "Rocket", "Flare", "Bombs (aircraft)" },
        default = 1,
        help = "Hold R3 in a vehicle to fire: MG, grenade, rocket, flare or bombs (aircraft).",
    })
    local hyd_t = 0
    page:toggle({
        label = "Hydraulics (L1 + stick)",
        help = "Hold L1: stick up / down bounces the car, left / right tilts it on its suspension.",
        on_tick = function(dt, _row)
            local v = cur_veh()
            if v == nil or L.is_open() or not is_driver(v) or is_aircraft(v) or not pad_down("LB") then
                return
            end
            local lx, ly = pad_axis("LX"), pad_axis("LY")
            local now = L.time()
            if math.abs(ly) > 0.6 and now - hyd_t > 0.35 and on_all_wheels(v) then
                hyd_t = now
                local x, y, z = get_velocity(v)
                set_velocity(v, x, y, z + 4.5)
            end
            if math.abs(lx) > 0.3 and not in_air(v) then
                local p, r, h = V.get_rotation(v)
                local want = lx * 0.3
                V.set_rotation_keep_speed(v, p, r + (want - r) * math.min(1, 6 * dt), h)
            end
        end,
    })
    local bombed: { [string]: boolean } = {}
    local bombed_n = 0
    local bomb_t = 0
    page:toggle({
        label = "Collision bomb",
        help = "Cars you hit explode.",
        on_tick = function(_dt, _row)
            local v = cur_veh()
            local now = L.time()
            if v == nil or now - bomb_t < 0.1 then
                return
            end
            bomb_t = now
            local mx, my = L.coords(v)
            if mx == nil then
                return
            end
            if bombed_n > 64 then
                bombed, bombed_n = {}, 0
            end
            for _, o in ipairs(V.nearby_vehicles()) do
                -- never the car Carry nearest car holds (it touches yours all the time)
                if o ~= v and o ~= carry.other and not bombed[o] then
                    local x, y = L.coords(o)
                    if x ~= nil and (x - mx) ^ 2 + (y - my) ^ 2 < 81 then
                        local ok, touch = pcall(vise.native.call, "ENTITY::IS_ENTITY_TOUCHING_ENTITY", "h,h->b", v, o)
                        if ok and touch == true then
                            bombed[o] = true
                            bombed_n += 1
                            V.explode(o)
                        end
                    end
                end
            end
        end,
        on_disable = function(_row)
            bombed, bombed_n = {}, 0
        end,
    })
    page:list({
        label = "Trick (in a car, X runs it)",
        items = { "Kickflip", "Backflip", "Bunny hop", "360 spin", "Launch", "Front flip", "Slingshot" },
        default = 1,
        instant = true,
        help = "Pick a trick; Cross runs it in a car.",
        on_select = function(idx)
            local v = need_veh()
            if v == nil then
                return
            end
            if not is_driver(v) then
                L.menu_notice("Sit in the driver seat", 2)
                return
            end
            local x, y, z = get_velocity(v)
            local h = L.heading(v) or 0
            local fx, fy = -math.sin(h), math.cos(h) -- forward
            local rx, ry = math.cos(h), math.sin(h) -- right
            local function spin(ax: number, ay: number, az: number)
                pcall(vise.native.call, "ENTITY::SET_ENTITY_ANGULAR_VELOCITY", "h,v3->", v, ax, ay, az)
            end
            if idx == 1 then -- kickflip: roll around the forward axis
                set_velocity(v, x, y, z + 7)
                spin(fx * 7, fy * 7, 0)
            elseif idx == 2 then -- backflip: nose up around the right axis
                set_velocity(v, x, y, z + 9)
                spin(rx * 6.5, ry * 6.5, 0)
            elseif idx == 3 then -- bunny hop
                set_velocity(v, x, y, z + 6)
            elseif idx == 4 then -- 360 spin
                set_velocity(v, x, y, z + 3)
                spin(0, 0, 7)
            elseif idx == 5 then -- launch
                set_velocity(v, x + fx * 8, y + fy * 8, z + 16)
            elseif idx == 6 then -- front flip
                set_velocity(v, x, y, z + 9)
                spin(-rx * 6.5, -ry * 6.5, 0)
            else -- slingshot
                forward_speed(v, get_speed(v) + 45)
            end
        end,
    })
    rows.limiter = page:list({
        label = "Speed limiter (my car)",
        items = { "Off", "30 km/h", "50 km/h", "80 km/h", "120 km/h", "160 km/h" },
        default = 1,
        help = "Caps your car's top speed (30-160 km/h).",
        on_change = function(_idx)
            speedcap.dirty = true
        end,
    })
    rows.autodrive = page:toggle({
        label = "Auto-drive to waypoint (driver)",
        help = "The game AI drives your car to the waypoint, stops there and turns itself off.",
        on_enable = function(row)
            autodrive.active = false
            autodrive.tasked = false
            local ped = L.ped()
            local v = L.vehicle()
            if v == nil or ped == nil or not is_driver(v) then
                -- the drive task needs the driver seat (Kerosene autodrive.cpp driving())
                L.notify("Get in a vehicle first")
                switch_off(row)
                return
            end
            local okw, active = pcall(vise.native.call, "MAP::IS_WAYPOINT_ACTIVE", "->b")
            local okc, wx, wy, wz = pcall(vise.native.call, "MAP::_GET_WAYPOINT_COORDS", "->v3")
            if not okw or active ~= true or not okc or type(wx) ~= "number" then
                L.notify("Set a waypoint first")
                switch_off(row)
                return
            end
            autodrive.x, autodrive.y, autodrive.z = wx, wy, wz
            autodrive.started = L.time()
            autodrive.moving = false
            autodrive.active = true
            autodrive.tasked = true
            -- Kerosene autodrive.cpp: (ped, veh, point, speed, 1, 0, style 786603 "Calm", stop range, -1)
            pcall(vise.native.call, "TASK::TASK_VEHICLE_DRIVE_TO_COORD", "h,h,v3,f32,i32,u64,i32,f32,f32->",
                ped, v, wx, wy, wz, 22.0, 1, "0x0000000000000000", 786603, 7.5, -1.0)
            L.notify("Auto-drive on: hands off, it stops at the waypoint")
        end,
        on_tick = function(_dt, row)
            if not autodrive.active then
                return
            end
            local v = cur_veh()
            if v == nil then
                autodrive.active = false
                switch_off(row)
                return
            end
            local x, y = L.coords(v)
            if x == nil then
                return
            end
            if get_speed(v) > 2 then
                autodrive.moving = true
            end
            if (x - autodrive.x) ^ 2 + (y - autodrive.y) ^ 2 < 15 * 15 then
                autodrive.active = false
                local ped = L.ped()
                if ped ~= nil then
                    -- the brake task replaces the drive task; switching off must not clear it
                    pcall(vise.native.call, "TASK::TASK_VEHICLE_TEMP_ACTION", "h,h,i32,i32->", ped, v, 27, 2000)
                    autodrive.tasked = false
                end
                L.notify("Auto-drive: arrived")
                switch_off(row)
            elseif not autodrive.moving and L.time() - autodrive.started > 4 then
                autodrive.active = false
                L.notify("Auto-drive: the game did not start driving. Hands off R2 / L2 and the stick, try again")
                switch_off(row)
            end
        end,
        on_disable = function(_row)
            local ped = L.ped()
            if ped ~= nil and autodrive.tasked then
                -- not _IMMEDIATELY: that would pull you out of the seat (Kerosene)
                pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", ped, false)
            end
            autodrive.active = false
            autodrive.tasked = false
        end,
    })
    rows.stunt = page:list({
        label = "R1 stunt (hold R1)",
        items = { "Off", "Wheelie", "Stoppie", "Two wheels L", "Two wheels R" },
        default = 1,
        help = "Hold R1 in a car: wheelie, stoppie or two wheels left / right.",
    })
    veh_toggle(page, {
        label = "Spin",
        help = "Spins the current car around its vertical axis while on.",
        tick = function(v, dt)
            local h = L.heading(v) or 0
            -- SET_ENTITY_HEADING leaves the velocity alone (VISE vehicles-driving-traffic §3)
            pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", v, h + 4 * dt)
        end,
    })

    page:separator("Look")
    rows.see_through = page:list({
        label = "See-through",
        items = { "Off", "25 %", "50 %", "75 %", "90 %" },
        default = 1,
        help = "Makes the current car partly transparent (25-90 %).",
        on_change = function(_idx)
            alpha.dirty = true
        end,
    })

    page:separator("Seats")
    page:action({
        label = "Next seat",
        instant = true,
        help = "Moves you to the next free seat of the vehicle.",
        on_select = function()
            local v = need_veh()
            local ped = L.ped()
            if v == nil or ped == nil then
                return
            end
            local okn, n = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_MAX_NUMBER_OF_PASSENGERS", "h->i32", v)
            local last = if okn and type(n) == "number" then math.clamp(n - 1, -1, 14) else 2
            local mine = -1
            for s = -1, last do
                local ok, p = pcall(vise.native.call, "VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", v, s)
                if ok and p == ped then
                    mine = s
                    break
                end
            end
            local count = last + 2
            for k = 1, count - 1 do
                local s = (mine + 1 + k) % count - 1
                local okf, free = pcall(vise.native.call, "VEHICLE::IS_VEHICLE_SEAT_FREE", "h,i32->b", v, s)
                if okf and free == true then
                    pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", ped, v, s)
                    return
                end
            end
            L.menu_notice("No free seat", 2)
        end,
    })
    page:action({
        label = "Shuffle seat (animated)",
        instant = true,
        help = "Shuffles to the next seat with the game's animation.",
        on_select = function()
            local v = need_veh()
            local ped = L.ped()
            if v ~= nil and ped ~= nil then
                -- (ped, vehicle, int) (Kerosene natives.h)
                pcall(vise.native.call, "TASK::TASK_SHUFFLE_TO_NEXT_VEHICLE_SEAT", "h,h,i32->", ped, v, 0)
            end
        end,
    })

    page:separator("Last car")
    rows.carry = page:list({
        label = "Carry nearest car",
        items = { "Off", "Tow behind", "On my roof", "On the forks" },
        default = 1,
        help = "Carries the nearest car (20 m): tow behind, on my roof, on the forks.",
        on_change = function(idx)
            carry_apply(idx)
        end,
    })
    page:action({
        label = "Last car: come to me",
        help = "Your last used car comes to you (driven by its driver, else brought next to you).",
        on_select = function()
            if L.vehicle() ~= nil then
                L.notify("Get out of the car first")
                return
            end
            local v = V.last_veh()
            local ped = L.ped()
            if v == nil or ped == nil then
                L.notify("No last car")
                return
            end
            local px, py, pz = L.coords()
            if px == nil then
                return
            end
            local okd, drv = pcall(vise.native.call, "VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", v, -1)
            if okd and type(drv) == "string" and drv ~= ZERO_H and L.exists(drv) and drv ~= ped then
                pcall(vise.native.call, "TASK::TASK_VEHICLE_DRIVE_TO_COORD", "h,h,v3,f32,i32,u64,i32,f32,f32->",
                    drv, v, px, py, pz, 15.0, 1, "0x0000000000000000", 786603, 6.0, -1.0)
                L.notify("Your last car is on its way")
                return
            end
            -- nobody to drive it: it is brought to a spot in front of you (the closest the PC build can do
            -- without spawning a driver into it)
            local x, y, z = L.front(7, nil, 0.5)
            if x == nil then
                return
            end
            pcall(vise.native.call, "STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", x, y, z)
            pcall(vise.native.call, "ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", v, x, y, z, false, false, false, 0.0)
            pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", v, L.heading() or 0)
            L.wait(0)
            V.flip_upright(v)
            L.notify("Your last car is here")
        end,
    })
    page:action({
        label = "Clone last car (model)",
        help = "Spawns another car of your last car's model.",
        on_select = function()
            local v = V.last_veh()
            local m = if v ~= nil then V.model_of(v) else nil
            if m == nil then
                L.notify("No last car")
                return
            end
            spawn(m, V.display_name(m))
        end,
    })

    page:separator("Destruction")
    -- A protection toggle that is on would undo the damage at once or be silently broken by it: say so.
    local function blocked(...: any): boolean
        for _, r in ipairs({ ... }) do
            if L.get(r) == true then
                L.menu_notice("In use by another feature: turn that off first", 3)
                return true
            end
        end
        return false
    end
    page:action({
        label = "Kill engine",
        instant = true,
        help = "Destroys the engine (engine health to failure).",
        on_select = function()
            local v = need_veh()
            if v ~= nil and not blocked(rows.godmode) then
                V.kill_engine(v)
            end
        end,
    })
    page:action({
        label = "Empty fuel",
        instant = true,
        help = "Empties the fuel tank.",
        on_select = function()
            local v = need_veh()
            if v ~= nil and not blocked(rows.fuel) then
                V.empty_fuel(v)
            end
        end,
    })
    page:action({
        label = "Burst tyres",
        instant = true,
        help = "Bursts every tyre of the current vehicle.",
        on_select = function()
            local v = need_veh()
            if v ~= nil and not blocked(rows.bulletproof) then
                V.burst_tyres(v)
            end
        end,
    })
    page:action({
        label = "Destroy body",
        instant = true,
        help = "Heavy visual damage to the body.",
        on_select = function()
            local v = need_veh()
            if v ~= nil and not blocked(rows.godmode, rows.novisual) then
                V.destroy_body(v)
            end
        end,
    })
    page:action({
        label = "Explode vehicle",
        instant = true,
        help = "Explodes the current/last vehicle.",
        on_select = function()
            local v = V.last_veh()
            if v == nil then
                L.notify("Sit in a vehicle first")
                return
            end
            V.explode(v)
        end,
    })
end

local function build_funny_car()
    local page = L.page("veh_funny_car", "Funny car")
    local names = {}
    for _, d in ipairs(DISGUISES) do
        table.insert(names, d[1])
    end
    rows.disguise_list = page:list({
        label = "Disguise",
        items = names,
        default = 1,
        help = "Prop the car is disguised as.",
        on_change = function(_idx)
            if L.get(rows.disguise) == true and not L.run("veh_disguise", disguise_job) then
                disguise.retry = true -- the running job ends first, then the new prop is made (on_tick)
            end
        end,
    })
    rows.disguise_height = page:slider({
        label = "Height (m)",
        min = -1.0,
        max = 3.0,
        step = 0.1,
        default = 0.5,
        fmt = "%.2f",
        unit = " m",
        help = "Height offset of the disguise prop.",
        on_change = function(_v)
            disguise_attach()
        end,
    })
    rows.disguise = page:toggle({
        label = "Disguise my car",
        help = "On: attaches the chosen prop over your car and hides the car body.",
        on_enable = function(_row)
            disguise.retry = not L.run("veh_disguise", disguise_job)
        end,
        on_tick = function(_dt, _row)
            if disguise.retry and not L.job_running("veh_disguise") then
                -- one retry after a busy job (never a loop: a failed job switches the row off)
                disguise.retry = false
                L.run("veh_disguise", disguise_job)
            end
            if disguise.veh ~= nil and (not L.exists(disguise.veh) or (disguise.prop ~= nil and not L.exists(disguise.prop))) then
                disguise_clear("car or prop gone")
            end
        end,
        on_disable = function(_row)
            disguise.retry = false
            disguise_clear("switched off")
        end,
    })
end

local function build_handling()
    local page = L.page("veh_handling", "Handling", {
        on_open = function(_p)
            local v = L.vehicle()
            if v ~= nil and v ~= handling_veh then
                -- another car: the last one gets its stock handling back, this one starts from stock
                handling_reset()
            end
        end,
    })
    local function apply_now()
        local v = L.vehicle()
        if v ~= nil then
            handling_apply(v)
        else
            L.menu_notice("Sit in a vehicle first", 2)
        end
    end
    local NO_NATIVE = "Not available on PC: no handling native for this value in GTA VI 1.0.2.1"
    local function slider(label: string, min: number, max: number, step: number, default: number, key: string?, unit: string?)
        local r = page:slider({
            label = label,
            min = min,
            max = max,
            step = step,
            default = default,
            unit = unit,
            fmt = if step >= 1 then nil elseif (step * 10) % 1 ~= 0 then "%.2f" else "%.1f",
            enabled = key ~= nil,
            disabled_text = NO_NATIVE,
            on_change = function()
                apply_now()
            end,
        })
        if key ~= nil then
            handling_rows[key] = r
        end
        return r
    end
    slider("Engine power", 0.1, 5.0, 0.1, 1.0, "power")
    slider("Brake force", 0.1, 5.0, 0.1, 1.0, nil)
    slider("Handbrake", 0.1, 5.0, 0.1, 1.0, nil)
    slider("Grip", 0.3, 3.0, 0.1, 1.0, "grip")
    slider("Slide grip", 0.3, 3.0, 0.1, 1.0, nil)
    slider("Mass", 0.25, 5.0, 0.25, 1.0, nil)
    slider("Ride height", -0.1, 0.4, 0.01, 0.0, nil)
    slider("Steering lock", 0.2, 1.5, 0.1, 1.0, nil)
    slider("Top speed (%)", 50, 300, 10, 100, "top", " %")
    page:action({
        label = "Reset handling",
        instant = true,
        help = "Restores the stock handling values of this vehicle.",
        on_select = function()
            handling_reset()
            local v = L.vehicle()
            if v ~= nil then
                handling_apply(v)
                L.notify("Handling back to stock")
            end
        end,
    })
end

local function build_copy_handling()
    local build: (p: any) -> ()
    -- rebuilt on the next timer tick, not from inside one of the page's own row callbacks
    local function rebuild(p: any)
        L.after(0, function()
            if L.current_page() == "veh_copy_handling" then
                build(p)
            end
        end)
    end
    build = function(p: any)
        p:clear()
        p:action({
            label = "Car's own handling",
            instant = true,
            icon_hash = 0x4c61354b,
            help = "Restores this vehicle's original handling in one action ('On' while it uses its own).",
            value_text = function()
                if handling_veh == nil or handling_stock() then
                    return "On"
                end
                return nil
            end,
            on_select = function()
                local v = need_veh()
                if v == nil then
                    return
                end
                handling_reset()
                handling_apply(v)
                L.notify("Handling back to stock")
            end,
        })
        p:action({
            label = "Remember this car's handling",
            instant = true,
            icon_hash = 0x00df3c93,
            help = "Stores the current car's handling (top speed and the menu's handling values).",
            on_select = function()
                local v = need_veh()
                if v ~= nil then
                    remembered = capture_profile(v)
                    L.notify("Remembered: " .. tostring(remembered.n))
                end
            end,
        })
        p:action({
            label = "Use remembered handling",
            instant = true,
            help = "Applies the remembered handling to the current car.",
            value_text = function()
                if remembered == nil then
                    return "none"
                end
                return remembered.n
            end,
            on_select = function()
                if remembered == nil then
                    L.notify("Remember a car's handling first")
                    return
                end
                local v = need_veh()
                if v ~= nil then
                    apply_profile(v, remembered)
                end
            end,
        })
        p:action({
            label = "Favorite this car's handling",
            instant = true,
            icon_hash = 0x00df3c93,
            help = "Adds the current car's handling to Favorites.",
            on_select = function()
                local v = need_veh()
                if v ~= nil and add_handling_fav(capture_profile(v)) then
                    rebuild(p)
                end
            end,
        })
        p:separator("Favorites")
        if #handling_favs == 0 then
            p:info({ label = "None yet: Square on a drift car" })
        end
        for i, f in ipairs(handling_favs) do
            p:action({
                label = f.n,
                id = "fav" .. tostring(i),
                instant = true,
                icon_hash = 0x00df3c93,
                help = "Cross applies this setup. Square removes it from Favorites.",
                on_select = function()
                    local v = need_veh()
                    if v ~= nil then
                        apply_profile(v, f)
                    end
                end,
                on_alt = function()
                    local k = table.find(handling_favs, f)
                    if k ~= nil then
                        table.remove(handling_favs, k)
                        L.store_set("vehHandlingFavs", handling_favs)
                        L.menu_notice("Removed from Favorites", 2)
                        rebuild(p)
                    end
                end,
            })
        end
        p:separator("Drift cars")
        for _, d in ipairs(DRIFT_CARS) do
            local prof = { n = d[1], p = d[3], g = d[4], t = 100 }
            p:action({
                label = d[1],
                id = "drift_" .. d[2],
                instant = true,
                help = "Cross copies this drift setup to your car (low grip, more power). Square favourites it.",
                on_select = function()
                    local v = need_veh()
                    if v ~= nil then
                        apply_profile(v, prof)
                    end
                end,
                on_alt = function()
                    if add_handling_fav({ n = prof.n, p = prof.p, g = prof.g, t = prof.t }) then
                        rebuild(p)
                    end
                end,
            })
        end
    end
    L.page("veh_copy_handling", "Copy handling", {
        on_open = function(p, _param)
            build(p)
        end,
    })
end

local function build_engine_sound()
    local NO_AUDIO = "Not available on PC: GTA VI 1.0.2.1 has no native that changes a vehicle's engine sound"
    local built = false -- the 327 rows never change: built on the first open only, not on every open
    L.page("veh_engine_sound", "Change engine sound", {
        on_open = function(p, _param)
            if built and #p:rows_list() > 1 then
                return
            end
            p:clear()
            p:action({
                label = "Restore engine sound",
                instant = true,
                icon_hash = 0xc01281e5,
                help = "Puts the car's original sound back.",
                on_select = function()
                    L.notify("Nothing to restore: the engine sound was not changed")
                end,
            })
            local list: { any } = {}
            local api = L.veh_spawn
            if type(api) == "table" and type(api.models) == "function" then
                local ok, l = pcall(api.models)
                if ok and type(l) == "table" then
                    list = l
                end
            end
            if #list == 0 then
                list = V.models().list
            end
            if #list == 0 then
                p:info({ label = "No engine sounds found" })
                return
            end
            for _, e in ipairs(list) do
                p:action({
                    label = e.name,
                    id = e.model,
                    enabled = false,
                    disabled_text = NO_AUDIO,
                    help = e.model,
                    on_select = function() end,
                })
            end
            built = true
        end,
    })
end

local function build_stance()
    local page = L.page("veh_stance", "Stance & wheels")
    local function stance_slider(label: string, min: number, max: number, slot_name_: string?, both: { any }?)
        local entry: any = { min = min, max = max, index = #stance_rows + 1 }
        entry.row = page:slider({
            label = label,
            min = min,
            max = max,
            step = 1,
            default = 0,
            help = "0 = stock.",
            on_change = function(val)
                if both ~= nil then
                    for _, r in ipairs(both) do
                        L.set(r, val)
                    end
                    return
                end
                local v = L.vehicle()
                entry.refits = 0
                if v ~= nil and entry.slot ~= nil then
                    stance_apply(v, entry)
                end
            end,
        })
        if slot_name_ ~= nil then
            entry.slot = joaat(slot_name_)
            V.STANCE_SLOT_SET[entry.slot] = true
            table.insert(stance_rows, entry)
        end
        return entry.row
    end
    local function group(spec: any)
        local both = {}
        local lbl, min, max = spec[1], spec[2], spec[3]
        local row_both = stance_slider(lbl, min, max, nil, both)
        table.insert(both, stance_slider(lbl .. " front", min, max, spec[4]))
        table.insert(both, stance_slider(lbl .. " rear", min, max, spec[5]))
        table.insert(stance_both_rows, row_both)
        return row_both
    end
    page:separator("Suspension")
    group(STANCE[1])
    group(STANCE[2])
    page:separator("Wheels")
    group(STANCE[3])
    group(STANCE[4])
    group(STANCE[5])
    group(STANCE[6])
    page:submenu("Wheel design (Customize)", "veh_customize", { param = "wheels", help = "Opens Customize on the wheel categories." })
    page:separator("Lights")
    for _, t in ipairs({
        { "Tail light tint", SLOT.tint_rear, "light_tint_rear_" },
        { "Headlight tint", SLOT.tint_front, "light_tint_front_" },
    }) do
        local entry: any = { slot = t[2], prefix = t[3] }
        entry.row = page:list({
            label = t[1],
            items = TINT_OPTIONS,
            default = 1,
            help = "Lens tint (a tint the car's kit does not sell is skipped).",
            on_change = function()
                local v = L.vehicle()
                if v ~= nil then
                    tint_apply(v, entry)
                end
            end,
        })
        table.insert(tint_rows, entry)
    end
    page:action({
        label = "Reset to stock",
        instant = true,
        help = "Sets every Stance & wheels value back to 0 (stock).",
        on_select = function()
            stance_reset()
        end,
    })
end

----------------------------------------------------------------------------- speedometer (overlay)

-- Render thread (inside the menu's HUD callback): no natives here. The text is made on the script tick.
local SPEEDO_POS = {
    { 0.955, 0.86, 1 }, -- bottom right (x, y, align: 1 right, 0.5 centre, 0 left)
    { 0.5, 0.90, 0.5 }, -- bottom centre
    { 0.965, 0.50, 1 }, -- right, middle
    { 0.955, 0.06, 1 }, -- top right
    { 0.02, 0.70, 0 }, -- left, above the map
}

local function draw_speedo()
    local t = speedo.text
    if t == nil then
        return
    end
    local ok, vw, vh = pcall(vise.ui.viewport_size)
    if not ok or type(vw) ~= "number" or type(vh) ~= "number" or vw < 100 or vh < 100 or vw ~= vw then
        return
    end
    local p = SPEEDO_POS[speedo.pos] or SPEEDO_POS[1]
    local w, h = #t * 8, 16
    local okm, mw, mh = pcall(vise.ui.measure_text, t)
    if okm and type(mw) == "number" and type(mh) == "number" and mh > 0 then
        w, h = mw, mh
    end
    local s = vh / 1080
    local x = vw * p[1] - w * p[3]
    local y = vh * p[2] - (speedo.height or 0) * vh * 0.01
    pcall(vise.ui.draw_rect, x - 10 * s, y - 5 * s, w + 20 * s, h + 10 * s, 0, 0, 0, 0.55, 5 * s)
    pcall(vise.ui.draw_text, x, y, t, 1, 1, 1, 1)
end

local speedo_wrapper: any = nil

local function install_draw_hook()
    local UI = L.ui
    if type(UI) ~= "table" or type(UI.draw) ~= "function" or UI.__vehicle_speedo_draw ~= nil then
        return
    end
    local orig = UI.draw
    UI.__vehicle_speedo_draw = orig
    speedo_wrapper = function(view: any, toasts: any)
        pcall(draw_speedo)
        return orig(view, toasts)
    end
    UI.draw = speedo_wrapper
end

-- Takes the wrap off again when it is still the outermost one (misc_settings / inspector wrap after it;
-- then only the text goes, so their chain stays intact).
local function uninstall_draw_hook()
    speedo.text = nil
    local UI = L.ui
    if type(UI) == "table" and speedo_wrapper ~= nil and UI.draw == speedo_wrapper and UI.__vehicle_speedo_draw ~= nil then
        UI.draw = UI.__vehicle_speedo_draw
        UI.__vehicle_speedo_draw = nil
    end
    speedo_wrapper = nil
end

----------------------------------------------------------------------------- section tick

local function hsv(h: number): (number, number, number)
    local i = math.floor(h * 6) % 6
    local f = h * 6 - math.floor(h * 6)
    local q, t = math.floor(255 * (1 - f)), math.floor(255 * f)
    if i == 0 then
        return 255, t, 0
    elseif i == 1 then
        return q, 255, 0
    elseif i == 2 then
        return 0, 255, t
    elseif i == 3 then
        return 0, q, 255
    elseif i == 4 then
        return t, 0, 255
    end
    return 255, 0, q
end

-- Hands a car's headlights back to the game after the Lights row forced them.
local function lights_release(v: string)
    if not L.exists(v) then
        return
    end
    pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_LIGHTS_FORCED_OFF", "h,b->", v, false)
    for _, grp in ipairs({ 0xC6A2C4F2, 0x3EDD8F5C }) do
        pcall(vise.native.call, "VEHICLE::_SET_LIGHTS_TO_CONTROL_INPUT_STATE", "h,u32,b,i32,i32->", v, grp, false, 0, 0)
    end
end

local function indicators_set(v: string, mode: number)
    if not L.exists(v) then
        return
    end
    -- (vehicle, is_left, on) (VISE examples/stunt_vehicle_plus.luau)
    local left = mode == 2 or mode == 3
    local right = mode == 2 or mode == 4
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_INDICATOR_LIGHTS", "h,b,b->", v, true, left)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_INDICATOR_LIGHTS", "h,b,b->", v, false, right)
end

local function alpha_reset(v: string?)
    if v ~= nil and L.exists(v) then
        pcall(vise.native.call, "ENTITY::RESET_ENTITY_ALPHA", "h->", v)
    end
end

local function speedcap_set(v: string, mps: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_MAX_SPEED", "h,f32->", v, mps)
end

-- Max speed of the car: Speed limiter wins, then No speed cap, else the game's 150 m/s (about 335 mph).
local function speedcap_tick(v: string?)
    if v == speedcap.veh and not speedcap.dirty then
        return
    end
    speedcap.dirty = false
    if speedcap.veh ~= nil and speedcap.veh ~= v and speedcap.applied and L.exists(speedcap.veh) then
        speedcap_set(speedcap.veh, 150.0)
    end
    if speedcap.veh ~= v then
        speedcap.applied = false
    end
    speedcap.veh = v
    if v == nil then
        return
    end
    local lim = SPEED_LIMITS[L.get(rows.limiter) or 1]
    if lim ~= nil then
        speedcap_set(v, lim / 3.6)
        speedcap.applied = true
    elseif L.get(rows.nocap) == true then
        speedcap_set(v, 1000.0)
        speedcap.applied = true
    elseif speedcap.applied then
        speedcap_set(v, 150.0)
        speedcap.applied = false
    end
end

local function car_weapons_tick(v: string, idx: number)
    local spec = CAR_WEAPONS[idx]
    if spec == nil or L.is_open() or not pad_down("RS") or not is_driver(v) then
        return
    end
    local now = L.time()
    if now - weap_t < spec[2] then
        return
    end
    weap_t = now
    local ped = L.ped()
    local x, y, z = L.coords(v)
    if ped == nil or x == nil then
        return
    end
    local h = L.heading(v) or 0
    local fx, fy = -math.sin(h), math.cos(h)
    local rx, ry = math.cos(h), math.sin(h)
    local shots = {}
    if idx == 6 then
        -- bombs: straight down from under the vehicle
        table.insert(shots, { x, y, z - 2.5, x + fx * 4, y + fy * 4, z - 80 })
    elseif idx == 2 then
        for _, side in ipairs({ -1.0, 1.0 }) do
            local sx, sy = x + fx * 3.5 + rx * side, y + fy * 3.5 + ry * side
            table.insert(shots, { sx, sy, z + 0.4, sx + fx * 200, sy + fy * 200, z + 0.4 })
        end
    else
        local sx, sy = x + fx * 4, y + fy * 4
        table.insert(shots, { sx, sy, z + 0.6, sx + fx * 200, sy + fy * 200, z + 1.5 })
    end
    for _, s in ipairs(shots) do
        pcall(vise.native.call, "MISC::SHOOT_SINGLE_BULLET_BETWEEN_COORDS", "v3,v3,i32,b,u32,h,b,f32,b->",
            s[1], s[2], s[3], s[4], s[5], s[6], spec[3], true, spec[1], ped, true, spec[4], false)
    end
end

local function stunt_tick(v: string, idx: number, dt: number)
    if idx <= 1 or L.is_open() or not pad_down("RB") or not is_driver(v) or is_aircraft(v) then
        return
    end
    if L.get(rows.fly) == true then
        return -- R1 flies the car while Flying car is on
    end
    local p, r, h = V.get_rotation(v)
    local tp, tr = 0.0, 0.0
    if idx == 2 then
        tp = 0.45
    elseif idx == 3 then
        tp = -0.35
    elseif idx == 4 then
        tr = -0.45
    else
        tr = 0.45
    end
    local k = math.min(1, 5 * dt)
    V.set_rotation_keep_speed(v, p + (tp - p) * k, r + (tr - r) * k, h)
end

function S.on_tick(dt: number)
    local v = cur_veh()
    local now = L.time()

    -- Remove tracker (no police): default On, so it is driven from here. The mod-item
    -- natives can take ~0.25 s each (live 2026-12-19: 0.2-0.33 s hitches every second while
    -- driving), so a car is checked when you get in and then every 10 minutes, one native per
    -- tick: the slot first, then each tracker item.
    if rows.tracker ~= nil and rows.tracker.value == true and v ~= nil then
        if trk.veh ~= v then
            trk.veh = v
            trk.step = 1
        elseif trk.step == 0 and now - tracker_t > 600 then
            trk.step = 1
        end
        if trk.step > 0 then
            local removed = false
            if trk.step == 1 then
                local cur = V.slot_item(v, V.SLOT.tracker)
                if cur ~= nil and cur ~= 0 then
                    V.remove_item(v, cur)
                    removed = true
                end
            else
                local it = V.TRACKER_ITEMS[trk.step - 1]
                if it ~= nil and V.item_installed(v, it) then
                    V.remove_item(v, it)
                    removed = true
                end
            end
            if removed and tracker_logged ~= v then
                tracker_logged = v
                L.log("tracker removed from the current vehicle")
            end
            trk.step += 1
            if trk.step > #V.TRACKER_ITEMS + 1 then
                trk.step = 0
                tracker_t = now
            end
        end
    elseif v == nil then
        trk.veh = nil
    end

    speedcap_tick(v)

    -- See-through: put on the car you sit in, taken off the one left behind
    if alpha.veh ~= v or alpha.dirty then
        alpha.dirty = false
        if alpha.veh ~= v then
            alpha_reset(alpha.veh)
        end
        alpha.veh = v
        local a = SEE_THROUGH[L.get(rows.see_through) or 1]
        if v ~= nil then
            if a ~= nil then
                pcall(vise.native.call, "ENTITY::SET_ENTITY_ALPHA", "h,i32,b->", v, a, false)
            else
                alpha_reset(v)
            end
        end
    end

    -- Indicators: the car you sit in; the one left behind is switched off
    if ind.veh ~= v or ind.dirty then
        ind.dirty = false
        local mode = L.get(rows.indicators) or 1
        if ind.veh ~= nil and ind.veh ~= v and ind.mode ~= 1 then
            indicators_set(ind.veh, 1)
        end
        ind.veh = v
        if v ~= nil and (mode ~= 1 or ind.mode ~= 1) then
            indicators_set(v, mode)
        end
        ind.mode = mode
    end

    -- Carry nearest car: released when you leave the car or the carried car is gone
    if carry.other ~= nil and (carry.veh ~= v or not L.exists(carry.other)) then
        carry_release("vehicle changed")
        set_later(rows.carry, 1)
    end

    if v == nil then
        speedo.text = nil
        lights_veh = nil
        if lift.veh ~= nil then
            lift_off("left the car")
        end
        return
    end

    -- Lift car (m)
    local lift_m = L.get(rows.lift) or 0
    if lift_m > 0 and fly.mode == 0 and not is_aircraft(v) and is_driver(v) then
        lift_tick(v, dt, lift_m)
    elseif lift.veh ~= nil then
        lift_off("off")
    end

    -- Car gravity (only while the car is in the air, so driving on the ground stays the game's)
    local g = CAR_GRAVITY[L.get(rows.gravity) or 1] or 9.8
    if g ~= 9.8 and fly.mode == 0 and not air.on and lift.veh == nil and not is_aircraft(v) and in_air(v) then
        local x, y, z = get_velocity(v)
        set_velocity(v, x, y, z + (9.8 - g) * dt)
    end

    -- R2 boost to (km/h)
    local target = (L.get(rows.r2boost) or 0) / 3.6
    if target > 0 and fly.mode == 0 and not is_aircraft(v) then
        local _lx, rt = drive_input(v)
        if rt > 0.3 then
            local s = get_speed(v)
            if s < target then
                forward_speed(v, math.min(target, s + 18 * rt * dt))
            end
        end
    end

    -- Car weapons (hold R3) and R1 stunt (hold R1)
    local wi = L.get(rows.car_weapons) or 1
    if wi > 1 then
        car_weapons_tick(v, wi)
    end
    stunt_tick(v, L.get(rows.stunt) or 1, dt)

    -- Speedometer text, drawn by the overlay (10 times a second)
    local sp = L.get(rows.speedo) or 1
    if sp > 1 then
        if now - speedo.t > 0.1 then
            speedo.t = now
            -- read here too: a hot reload or Load saved settings may set the rows without on_change
            speedo.pos = L.get(rows.speedo_pos) or 1
            speedo.height = L.get(rows.speedo_height) or 0
            local mps = get_speed(v)
            speedo.text = if sp == 2 then string.format("%d km/h", math.floor(mps * 3.6 + 0.5))
                else string.format("%d mph", math.floor(mps * 2.23694 + 0.5))
        end
    else
        speedo.text = nil
    end

    -- Neon underglow: coloured light under the car, every frame
    local neon = L.get(rows.neon) or 1
    if neon > 1 then
        local r, gg, b
        if neon == #NEON then
            neon_t = (neon_t + dt * 0.25) % 1
            r, gg, b = hsv(neon_t)
        else
            r, gg, b = NEON[neon][2], NEON[neon][3], NEON[neon][4]
        end
        local x, y, z = L.coords(v)
        if x ~= nil then
            pcall(vise.native.call, "GRAPHICS::DRAW_LIGHT_WITH_RANGE", "v3,i32,i32,i32,f32,f32->", x, y, z - 0.45, r, gg, b, 4.0, 6.0)
        end
    end

    -- Lights list: re-applied when the vehicle changes; only a car the row forced is ever handed back
    if lights_veh ~= v then
        lights_veh = v
        local mode = L.get(rows.lights) or 1
        if lights_forced ~= nil and (lights_forced ~= v or mode == 1) then
            lights_release(lights_forced)
            lights_forced = nil
        end
        if mode == 2 then
            -- 1.0.2.1 SET_VEHICLE_LIGHTS takes only 1 (off) and 2 (on) (VISE vehicle-physics-controls)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_LIGHTS", "h,i32->", v, 1)
            pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_LIGHTS_FORCED_OFF", "h,b->", v, true)
            lights_forced = v
        elseif mode == 3 then
            pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_LIGHTS_FORCED_OFF", "h,b->", v, false)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_LIGHTS", "h,i32->", v, 2)
            lights_forced = v
        end
    end

    -- Stance & tints: put on a new vehicle once, then checked every 2 s
    if stance_state.veh ~= v or now - stance_state.t > 2.0 then
        local changed = stance_state.veh ~= v
        stance_state.veh = v
        stance_state.t = now
        for _, s in ipairs(stance_rows) do
            if changed then
                s.refits = 0
            end
            if L.get(s.row) ~= 0 then
                local items = slot_items(v, s.slot)
                if #items > 0 then
                    local k = 1 + math.floor((L.get(s.row) - s.min) / (s.max - s.min) * (#items - 1) + 0.5)
                    local want = items[math.clamp(k, 1, #items)]
                    if changed then
                        stance_apply(v, s)
                    else
                        -- the game took it off again: put it back, at most 3 times per car
                        local cur = slot_item(v, s.slot)
                        if cur ~= nil and cur ~= want and (s.refits or 0) < 3 then
                            s.refits = (s.refits or 0) + 1
                            stance_apply(v, s)
                        end
                    end
                end
            end
        end
        if changed then
            for _, t in ipairs(tint_rows) do
                if L.get(t.row) ~= 1 then
                    tint_apply(v, t, true)
                end
            end
        end
    end
end

function S.on_unload(_reason: string)
    speedo.text = nil
    if fly.veh ~= nil and L.exists(fly.veh) then
        set_gravity(fly.veh, true)
    end
    if air.veh ~= nil and L.exists(air.veh) then
        set_gravity(air.veh, true)
    end
    lift_off("unload")
    if handling_veh ~= nil and L.exists(handling_veh) then
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE", "h,f32->", handling_veh, 1.0)
        pcall(vise.native.call, "VEHICLE::MODIFY_VEHICLE_TOP_SPEED", "h,f32->", handling_veh, 0.0)
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_REDUCE_GRIP", "h,b->", handling_veh, false)
    end
    if lights_forced ~= nil then
        lights_release(lights_forced)
        lights_forced = nil
    end
    if ind.veh ~= nil and ind.mode ~= 1 then
        indicators_set(ind.veh, 1)
    end
    alpha_reset(alpha.veh)
    if speedcap.applied and speedcap.veh ~= nil and L.exists(speedcap.veh) then
        speedcap_set(speedcap.veh, 150.0)
    end
    carry_release("unload")
    slowmo_off()
    disguise_clear("unload")
    uninstall_draw_hook()
end

function S.init(l: any)
    L = l
    V.bind(l)
    load_handling_favs()
    build_vehicle_menu()
    build_spawn_options()
    build_controls()
    build_driving()
    build_protection()
    build_extras()
    build_funny_car()
    build_handling()
    build_copy_handling()
    build_engine_sound()
    build_stance()
    install_draw_hook()
    L.on_disable_all(function()
        -- not toggles: back to the game's values
        L.set(rows.r2boost, 0)
        L.set(rows.lift, 0)
        L.set(rows.neon, 1)
        L.set(rows.lights, 1)
        L.set(rows.indicators, 1)
        L.set(rows.gravity, 1)
        L.set(rows.car_weapons, 1)
        L.set(rows.limiter, 1)
        L.set(rows.stunt, 1)
        L.set(rows.see_through, 1)
        L.set(rows.carry, 1)
        stance_reset()
        handling_reset()
    end)
end

return S
