-- Leonida Menu (PC) - section "weapon", part 2: Weapon Menu > Gun modes and aim (weap_gun_modes, v0.7 PS5
-- page 0x52) and the drawn extras (Crosshair style, Laser sight, Tether line).
-- Required by weapon.luau, which passes the core API (L) and its helper table (W) to M.build. Row by row
-- status: docs/sections_v07/weapon.md.
--
-- Rules kept here (docs/CORE_API.md): no natives at module level or in M.build; every native literal and
-- inside pcall; natives only on the script tick (M.on_shot / M.tick run from the weapon section's tick,
-- jobs from L.run); waits only in jobs, every loop has a limit; every toggle / list undoes what it did when
-- switched off; spawns are tracked and capped; nothing here saves the game.
--
-- Proven PC 1.0.2.1 usage this file follows:
--   particle effects: GRAPHICS::_START_PTFX_LOOPED_AT_COORD / _TRIGGER_PARTICLE_FX_NON_LOOPED_AT_COORD with
--     joaat effect names of the always-loaded `core` asset, only the names Kerosene saw working
--     (research/sandbox/NOTES.md), stop-only release (world.luau does the same);
--   SET_PARTICLE_FX_LOOPED_COLOUR "i32,f32,f32,f32->" (ragetools-pr-patches verified signature);
--   GET_SCREEN_COORD_FROM_WORLD_COORD "v3,buf,buf->b" (misc_settings.luau ESP);
--   START_SCRIPT_FIRE "v3,f32,u64,f32,i32->i32" (25, 0, 1, 0) and STOP_FIRE_IN_RANGE "v3,f32->":
--     Kerosene src/sandbox.cpp (Fire Trail) and src/weapons.cpp (Incendiary), VISE combat-weapons-law doc;
--   MISC::SET_TIME_SCALE (never 0), GRAPHICS::SET_NIGHTVISION, ENTITY::SET_ENTITY_VISIBLE on the weapon
--     object (GET_CURRENT_PED_WEAPON_ENTITY_INDEX), WEAPON::_GET_PROJECTILE_LAUNCHED_BY_PED "h->h"
--     (VISE docs/re-shards/combat-weapons-law-1.0.2.1.md);
--   VISE::_CREATE_VEHICLE / _CREATE_PED / _CREATE_OBJECT, then the handle found by model near the spot
--     (VISE cookbook section 10, fun_lib.luau spawn_object with OBJECT::GET_CLOSEST_OBJECT_OF_TYPE).

local M = {}

local L: any = nil
local W: any = nil
local R: any = nil

----------------------------------------------------------------------------- data

local CORE_ASSET = 0xC27BFEA1 -- joaat("core"), always loaded by the game
local TWO32 = 4294967296

-- Gun modes and aim > Gun mode (v0.7 order)
local GUN_MODES = {
    "Off", "Delete", "Force", "Revive", "Repair", "Info", "Grapple", "Paint", "Open doors", "Duplicate",
    "Objects", "Magnet", "Tether", "Speed (aim)",
}
local MODE = {
    off = 1, delete = 2, force = 3, revive = 4, repair = 5, info = 6, grapple = 7, paint = 8, doors = 9,
    duplicate = 10, objects = 11, magnet = 12, tether = 13, speed = 14,
}

local PULLS = { "Everything", "Vehicles", "People", "Animals", "Objects" }

-- Objects gun mode: prop # 1..49 (0 = random). The PS5 table is not in the menu image as names, so these are
-- loose props of docs/v07/data/spooner_props.json (the game's own model list, mm3 keys checked there).
local PROPS = {
    "prop_am_beachball_01a", "prop_am_crate_wood_01a", "prop_am_box_cardboard_01a", "prop_am_rub_tyre_01a",
    "prop_am_dumpster_01a", "prop_am_toilet_portable_01a", "prop_am_keg_01a", "prop_am_haybale_01a",
    "prop_am_rub_mattress_01a", "prop_am_rub_sofa_01a", "prop_am_rub_tv_01a", "prop_am_piano_01a",
    "prop_am_jerrycan_01a", "prop_am_extinguisher_01a", "prop_am_rubber_duck_01a", "prop_am_table_picnic_01a",
    "prop_am_beach_cone_01a", "prop_am_barrel_biohazard_01a", "prop_am_ammo_crate_01a", "prop_am_bin_01a",
    "prop_am_chair_arm_01a", "prop_am_com_cash_trolley_01a", "prop_am_gym_vending_machine_01a", "prop_am_gnome_01a",
    "prop_am_beer_disp_pallet_01a", "prop_am_beach_bbq_01a", "prop_am_conv_fridge_01a",
    "prop_am_scrap_bicycle_scorcher_01a", "prop_am_toy_teddy_01a", "prop_am_excon_halloween_skull_xl_01a",
    "prop_am_barbell_01a", "prop_am_bench_01a", "prop_am_pumpkin_01a", "prop_am_coke_flamingo_01a",
    "prop_am_bk04_statue_soldier_01a", "prop_am_light_floor_lamp_01a", "prop_am_parasol_01a", "prop_am_lifering_01a",
    "prop_am_boat_covered_kayak_01a", "prop_am_boat_row_01a", "prop_am_cement_mixer_01a", "prop_am_wheelbarrow_01a",
    "prop_am_atm_03a", "prop_am_mailbox_01a", "prop_am_firehydrant_01a", "prop_am_bollard_01a",
    "prop_am_stepladder_02a", "prop_am_excon_oversizedtire_01a", "prop_am_beach_bucket_01a",
}

-- Laser colour (0..1 RGB)
local LASER_COLOURS = {
    { "Red", 1, 0.1, 0.1 }, { "Green", 0.1, 1, 0.2 }, { "Blue", 0.2, 0.45, 1 }, { "White", 1, 1, 1 },
    { "Yellow", 1, 0.9, 0.1 }, { "Pink", 1, 0.35, 0.8 }, { "Cyan", 0.1, 0.95, 1 }, { "Orange", 1, 0.55, 0.1 },
}

-- Impact FX: v0.7 labels on the `core` effects that play on PC. once = a real one-shot; else a looped one
-- played as a short burst; rgb tints it (SET_PARTICLE_FX_LOOPED_COLOUR).
local IMPACT_FX = {
    { label = "Off" },
    { label = "Firework", fx = "ent_amb_fire_sparkler", ms = 600, scale = 1.4 },
    { label = "Flashbang", fx = "ent_amb_fire_flare", ms = 250, scale = 2.0, rgb = { 1, 1, 1 } },
    { label = "RPG blast", fx = "exp_air_grenade", once = true, scale = 1.0 },
    { label = "Sparks", fx = "ent_amb_electric_sparks_lrg", ms = 500 },
    { label = "Electric", fx = "ent_amb_electric_crackle", ms = 600 },
    { label = "Embers", fx = "ent_amb_scrape_sparks_loop", ms = 600 },
    { label = "Blood burst", fx = "ent_amb_fire_flare", ms = 300, scale = 0.8, rgb = { 0.55, 0, 0 } },
    { label = "Glass", fx = "ent_amb_electric_sparks_lrg", ms = 350, rgb = { 0.75, 0.9, 1 } },
    { label = "Dust", fx = "ent_amb_wind_dust_lrg", ms = 700 },
    { label = "Sand", fx = "veh_air_downwash_dirt", ms = 500 },
    { label = "Water", fx = "ent_amb_wind_dust_lrg", ms = 500, rgb = { 0.35, 0.6, 1 } },
}

-- Crosshair style (row on the Weapon Menu, built by weapon.luau): 1 Game, 2 None, 3 Dot, 4 Simple, 5 Pistol,
-- 6 Auto, 7 Shotgun, 8 Sniper, 9 Rocket launcher, 10 Grenade launcher, 11 Centre dot.
local XH = { game = 1, none = 2, dot = 3, simple = 4, pistol = 5, auto = 6, shotgun = 7, sniper = 8, rocket = 9, grenade = 10, centre = 11 }

local LAUNCHER_HAT = 0x1FEF3CBD -- Hauners H-AT (Airstrike gun rockets)
local EXP_ROCKET = 38
local EXP_FLAME = 9 -- EXP_TAG_DIR_FLAME

local MAX_DUPES = 8
local MAX_PROPS = 12
local MAX_TETHERS = 4
local MAX_MAGNET = 12
local MAX_BURSTS = 16

----------------------------------------------------------------------------- state

local st = {
    -- drawing data (written on the tick, read by the HUD callback)
    xh_show = false,
    xh_style = 1,
    laser = nil :: { number }?, -- { x1, y1, x2, y2 } screen 0..1
    laser_rgb = { 1, 0.1, 0.1 },
    tether_lines = {} :: { { number } },
    -- aim features
    aiming_was = false,
    slowmo_on = false,
    slow_until = 0, -- Slow-mo aim "While shooting": held this long after the last shot
    nv_on = false,
    hidden_weapons = {} :: { string },
    hide_at = 0,
    trig_at = 0,
    laser_at = 0,
    laser_hit = nil :: any,
    -- gun modes
    grapple = nil :: any,
    magnet = {} :: { string },
    magnet_at = 0,
    anchor = nil :: { number }?,
    tethers = {} :: { any },
    dupes = {} :: { string },
    props = {} :: { string },
    rockets = {} :: { any },
    -- fx / fire
    bursts = {} :: { any }, -- { h, stop_at }
    fires = {} :: { any }, -- { x, y, z, at }
    flame_at = 0,
    tenfold_at = 0, -- Tenfold bullets with a launcher: the next time 9 extra rockets may go
    logs = {},
}

----------------------------------------------------------------------------- small helpers

local function s32(h: number): number
    if h >= 2147483648 then
        return h - TWO32
    end
    return h
end

local function now(): number
    return L.time()
end

local function finite(v: any): boolean
    return type(v) == "number" and v == v and v > -1e9 and v < 1e9
end

local function is_vehicle(e: string): boolean
    local ok, r = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_VEHICLE", "h->b", e)
    return ok and r == true
end

local function is_object(e: string): boolean
    local ok, r = pcall(vise.native.call, "ENTITY::IS_ENTITY_AN_OBJECT", "h->b", e)
    return ok and r == true
end

local function is_human(e: string): boolean
    local ok, r = pcall(vise.native.call, "PED::IS_PED_HUMAN", "h->b", e)
    return not ok or r ~= false
end

local function model_of(e: string): string?
    local ok, m = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", e)
    if ok and type(m) == "string" then
        return m
    end
    return nil
end

-- Does entity e pass a "pulls" filter (1 Everything, 2 Vehicles, 3 People, 4 Animals, 5 Objects)?
local function passes(e: string, filter: number): boolean
    if filter == 1 then
        return true
    end
    if filter == 2 then
        return is_vehicle(e)
    end
    if filter == 5 then
        return is_object(e)
    end
    if not W.is_ped(e) then
        return false
    end
    local human = is_human(e)
    if filter == 3 then
        return human
    end
    return not human
end

-- Never touched by a gun mode: you, your vehicle, your partner, other players.
local function protected(e: string?, me: string): boolean
    if e == nil or e == me then
        return true
    end
    if e == L.vehicle(me) then
        return true
    end
    if e == W.partner() then
        return true
    end
    local okp, pl = pcall(vise.native.call, "PED::IS_PED_A_PLAYER", "h->b", e)
    return okp and pl == true
end

local function log_every(key: string, seconds: number, text: string)
    local t = now()
    local nxt = st.logs[key]
    if nxt == nil or t >= nxt then
        st.logs[key] = t + seconds
        L.log(text)
    end
end

----------------------------------------------------------------------------- particle effects

local function fx_ready(): boolean
    local ok, loaded = pcall(vise.native.call, "STREAMING::HAS_NAMED_PTFX_ASSET_LOADED", "u32->b", CORE_ASSET)
    if ok and loaded == true then
        return true
    end
    pcall(vise.native.call, "STREAMING::REQUEST_NAMED_PTFX_ASSET", "u32->", CORE_ASSET)
    return false
end

local function fx_once(name: string, x: number, y: number, z: number, scale: number)
    if not fx_ready() then
        return
    end
    pcall(vise.native.call, "GRAPHICS::USE_PARTICLE_FX_ASSET", "u32->", CORE_ASSET)
    -- The validator calls this a "noop-stub": its stub calls the effect code and returns a constant 0 (patch
    -- note); the return is not used. Seen playing in game by Kerosene (research/sandbox/NOTES.md).
    pcall(vise.native.call, "GRAPHICS::_TRIGGER_PARTICLE_FX_NON_LOOPED_AT_COORD", "i32,v3,v3,f32,b,b,b,b,i32->i32", -- vise-validate: ignore
        s32(vise.joaat(name)), x, y, z, 0.0, 0.0, 0.0, scale, false, false, false, false, 0)
end

-- A looped effect that stops making particles after ms (the made ones fade on their own; stop only, no
-- later REMOVE on a handle the game may reuse). At most MAX_BURSTS at a time.
local function fx_burst(name: string, x: number, y: number, z: number, scale: number, ms: number, rgb: { number }?)
    if #st.bursts >= MAX_BURSTS or not fx_ready() then
        return
    end
    pcall(vise.native.call, "GRAPHICS::USE_PARTICLE_FX_ASSET", "u32->", CORE_ASSET)
    local ok, h = pcall(vise.native.call, "GRAPHICS::_START_PTFX_LOOPED_AT_COORD", "i32,v3,v3,f32,b,b,b,b,i32->i32",
        s32(vise.joaat(name)), x, y, z, 0.0, 0.0, 0.0, scale, false, false, false, false, 0)
    if ok and type(h) == "number" and h > 0 then
        if rgb ~= nil then
            pcall(vise.native.call, "GRAPHICS::SET_PARTICLE_FX_LOOPED_COLOUR", "i32,f32,f32,f32->", h, rgb[1], rgb[2], rgb[3])
        end
        table.insert(st.bursts, { h = h, stop_at = now() + ms / 1000 })
    end
end

local function fx_play(entry: any, x: number, y: number, z: number)
    if entry == nil or entry.fx == nil then
        return
    end
    if entry.once then
        fx_once(entry.fx, x, y, z, entry.scale or 1)
    else
        fx_burst(entry.fx, x, y, z, entry.scale or 1, entry.ms or 500, entry.rgb)
    end
end

local function fx_tick(t: number)
    for i = #st.bursts, 1, -1 do
        local b = st.bursts[i]
        if t >= b.stop_at then
            pcall(vise.native.call, "GRAPHICS::STOP_PARTICLE_FX_LOOPED", "i32->", b.h)
            table.remove(st.bursts, i)
        end
    end
end

local function fx_stop_all()
    for _, b in ipairs(st.bursts) do
        pcall(vise.native.call, "GRAPHICS::STOP_PARTICLE_FX_LOOPED", "i32->", b.h)
    end
    table.clear(st.bursts)
end

----------------------------------------------------------------------------- script fires (shared with Bullets > Fire ammo)

local MAX_FIRES = 10
local FIRE_LIFE = 20

-- A script fire at a point; the oldest is put out when there are too many (Kerosene sandbox.cpp).
function M.fire_at(x: number, y: number, z: number)
    while #st.fires >= MAX_FIRES do
        local f = table.remove(st.fires, 1)
        if f ~= nil then
            pcall(vise.native.call, "FIRE::STOP_FIRE_IN_RANGE", "v3,f32->", f.x, f.y, f.z, 1.2)
        end
    end
    local ok = pcall(vise.native.call, "FIRE::START_SCRIPT_FIRE", "v3,f32,u64,f32,i32->i32", x, y, z, 25.0, 0, 1.0, 0)
    if ok then
        table.insert(st.fires, { x = x, y = y, z = z, at = now() })
    end
end

local function fires_tick(t: number)
    while #st.fires > 0 and t - st.fires[1].at > FIRE_LIFE do
        local f = table.remove(st.fires, 1)
        if f ~= nil then
            pcall(vise.native.call, "FIRE::STOP_FIRE_IN_RANGE", "v3,f32->", f.x, f.y, f.z, 1.2)
        end
    end
end

function M.fires_out()
    for _, f in ipairs(st.fires) do
        pcall(vise.native.call, "FIRE::STOP_FIRE_IN_RANGE", "v3,f32->", f.x, f.y, f.z, 1.2)
    end
    table.clear(st.fires)
end

----------------------------------------------------------------------------- screen projection

local proj_x, proj_y = buffer.create(8), buffer.create(8)
local function to_screen(x: number, y: number, z: number): (number?, number?)
    buffer.fill(proj_x, 0, 0)
    buffer.fill(proj_y, 0, 0)
    local ok, on = pcall(vise.native.call, "GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD", "v3,buf,buf->b", x, y, z, proj_x, proj_y)
    if not ok or on ~= true then
        return nil, nil
    end
    local sx, sy = buffer.readf32(proj_x, 0), buffer.readf32(proj_y, 0)
    if sx ~= sx or sy ~= sy or sx < -0.5 or sx > 1.5 or sy < -0.5 or sy > 1.5 then
        return nil, nil
    end
    return sx, sy
end

----------------------------------------------------------------------------- spawning (jobs)

-- Spawns a model at a point and returns the handle (job only). kind: "veh", "ped" or "obj". The spawn returns
-- no handle, so it is found by model near the point: what was already there (`exclude`, the entity a Duplicate
-- copies, and the nearby ones of that kind) is never taken for it, so it is never tracked and later deleted.
local function spawn_job(kind: string, model: string, x: number, y: number, z: number, heading: number, exclude: string?): string?
    local ok, hash = L.request_model(model, 4000)
    if not ok then
        L.log_once("weap.spawn." .. model, "gun modes: " .. tostring(hash))
        return nil
    end
    local want = W.norm64(hash)
    local known: { [string]: boolean } = {}
    if exclude ~= nil then
        known[exclude] = true
    end
    local me0 = L.ped()
    if kind == "veh" and me0 ~= nil then
        for _, v in ipairs(W.nearby_vehicles(me0, true)) do
            known[v] = true
        end
    elseif kind == "ped" and me0 ~= nil then
        for _, e in ipairs(W.nearby_peds(me0)) do
            known[e] = true
        end
    end
    if kind == "obj" then
        for _, mission in ipairs({ true, false }) do
            local okf, h = pcall(vise.native.call, "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", x, y, z, 3.0, hash, 0, mission)
            if okf and L.handle_ok(h) then
                known[h] = true
            end
        end
    end
    local taken = 0
    for _ = 1, 30 do
        local okc, r
        if kind == "veh" then
            okc, r = pcall(vise.native.call, "VISE::_CREATE_VEHICLE", "u64,v3,f32->i32", hash, x, y, z, heading)
        elseif kind == "ped" then
            okc, r = pcall(vise.native.call, "VISE::_CREATE_PED", "u64,v3,f32->i32", hash, x, y, z, heading)
        else
            okc, r = pcall(vise.native.call, "VISE::_CREATE_OBJECT", "u64,v3,b->i32", hash, x, y, z, false)
        end
        if not okc then
            break
        end
        taken = r
        if taken ~= 0 then
            break
        end
        L.wait(0)
    end
    if taken ~= 1 then
        L.release_model(hash)
        return nil
    end
    local me = L.ped()
    local found = nil
    for _ = 1, 50 do
        L.wait(50)
        if kind == "veh" and me ~= nil then
            for _, v in ipairs(W.nearby_vehicles(me, true)) do
                local m = model_of(v)
                local vx, vy, vz = L.coords(v)
                if not known[v] and m ~= nil and W.norm64(m) == want and vx ~= nil and W.dist3(vx, vy, vz, x, y, z) < 8 then
                    found = v
                    break
                end
            end
        elseif kind == "ped" then
            local out = buffer.create(16)
            local okc, got = pcall(vise.native.call, "PED::GET_CLOSEST_PED", "v3,f32,b,b,buf,b,b,b,b->b",
                x, y, z, 5.0, true, true, out, false, false, false, false)
            if okc and got == true then
                local h = buffer.readstring(out, 0, 16)
                local m = if L.handle_ok(h) and h ~= me then model_of(h) else nil
                if m ~= nil and W.norm64(m) == want and not known[h] then
                    found = h
                end
            end
        else
            for _, mission in ipairs({ true, false }) do
                local okf, h = pcall(vise.native.call, "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", x, y, z, 3.0, hash, 0, mission)
                if okf and L.handle_ok(h) and not known[h] and L.exists(h) then
                    found = h
                    break
                end
            end
        end
        if found ~= nil then
            break
        end
    end
    L.wait(300)
    L.release_model(hash)
    if found ~= nil and kind == "obj" then
        pcall(vise.native.call, "ENTITY::SET_ENTITY_DYNAMIC", "h,b->", found, true)
        pcall(vise.native.call, "PHYSICS::ACTIVATE_PHYSICS", "h->", found)
    end
    return found
end

local function keep_capped(list: { string }, max: number)
    for i = #list, 1, -1 do
        if not L.exists(list[i]) then
            table.remove(list, i)
        end
    end
    while #list > max do
        local old = table.remove(list, 1)
        if old ~= nil then
            L.delete(old)
            L.untrack(old)
        end
    end
end

local function delete_list(list: { string })
    for _, e in ipairs(list) do
        L.delete(e)
        L.untrack(e)
    end
    table.clear(list)
end

----------------------------------------------------------------------------- gun modes on a shot

local function mode(): number
    return if R.gun_mode ~= nil then R.gun_mode.value else 1
end

local function heal_ped(e: string)
    pcall(vise.native.call, "PED::RESURRECT_PED", "h->", e)
    pcall(vise.native.call, "PED::REVIVE_INJURED_PED", "h->", e)
    local okm, mx = pcall(vise.native.call, "ENTITY::GET_ENTITY_MAX_HEALTH", "h->i32", e)
    local hp = if okm and type(mx) == "number" and mx > 0 then mx else 200
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HEALTH", "h,i32,h,b,b->", e, hp, W.ZERO_H, false, false)
    pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", e, false)
end

local function info_text(e: string, me: string): string
    local kind = if W.is_ped(e) then (if is_human(e) then "Ped" else "Animal") elseif is_vehicle(e) then "Vehicle" elseif is_object(e) then "Object" else "Entity"
    local m = model_of(e) or "?"
    local okh, hp = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEALTH", "h->i32", e)
    local x, y, z = L.coords(e)
    local px, py, pz = L.coords(me)
    local d = if x ~= nil and px ~= nil then W.dist3(x, y, z, px, py, pz) else 0
    return string.format("%s %s  health %s  %d m  id %s", kind, m, if okh then tostring(hp) else "?", math.floor(d + 0.5), W.handle_id(e))
end

local function duplicate_job(e: string, x: number, y: number, z: number, heading: number)
    local m = model_of(e)
    if m == nil then
        return
    end
    local kind = if is_vehicle(e) then "veh" elseif W.is_ped(e) then "ped" else "obj"
    local h = spawn_job(kind, m, x, y, z + (if kind == "veh" then 0.5 else 0.2), heading, e)
    if h == nil then
        L.notify(L.tr("Duplicate: the game refused it"))
        return
    end
    if mode() ~= MODE.duplicate then
        L.delete(h) -- mode changed while it was on its way
        return
    end
    L.track(h, "weap_dup", true)
    table.insert(st.dupes, h)
    keep_capped(st.dupes, MAX_DUPES)
end

local function objects_job(x: number, y: number, z: number)
    local idx = if R.obj_prop ~= nil then R.obj_prop.value else 0
    if idx <= 0 or idx > #PROPS then
        idx = math.random(1, #PROPS)
    end
    local h = spawn_job("obj", PROPS[idx], x, y, z + 0.4, 0)
    if h == nil then
        return
    end
    if mode() ~= MODE.objects then
        L.delete(h)
        return
    end
    L.track(h, "weap_prop", true)
    table.insert(st.props, h)
    keep_capped(st.props, MAX_PROPS)
end

local function airstrike_job(x: number, y: number, z: number)
    local me = L.ped()
    if me == nil then
        return
    end
    local has_launcher = W.weapon_valid(LAUNCHER_HAT)
    for i = 1, 3 do
        local ox, oy = math.random(-30, 30) / 10, math.random(-30, 30) / 10
        if has_launcher then
            pcall(vise.native.call, "MISC::SHOOT_SINGLE_BULLET_BETWEEN_COORDS", "v3,v3,i32,b,u32,h,b,f32,b->",
                x + ox * 4, y + oy * 4, z + 70, x + ox, y + oy, z, 250, true, LAUNCHER_HAT, me, true, 400.0, false)
        end
        L.wait(350)
        -- the rocket's own blast may not come (a bullet of a launcher does not always become a rocket on PC):
        -- the strike's blast at the point
        W.explode(x + ox, y + oy, z, EXP_ROCKET, 1.0)
        if i < 3 then
            L.wait(150)
        end
    end
    log_every("air", 3, string.format("gun modes: airstrike at %d, %d", math.floor(x), math.floor(y)))
end

-- Extra bullets of one shot, from the muzzle to the aim point with a small spread.
local function extra_bullets(me: string, weapon: number, n: number, tx: number, ty: number, tz: number)
    local sx, sy, sz = W.muzzle(me)
    if sx == nil then
        return
    end
    local dx, dy, dz = tx - sx, ty - sy, tz - sz
    local len = math.max(0.001, math.sqrt(dx * dx + dy * dy + dz * dz))
    sx, sy, sz = sx + dx / len * 0.6, sy + dy / len * 0.6, sz + dz / len * 0.6
    local spread = math.max(0.15, len * 0.025)
    for _ = 1, n do
        local ex = tx + (math.random() - 0.5) * spread
        local ey = ty + (math.random() - 0.5) * spread
        local ez = tz + (math.random() - 0.5) * spread
        pcall(vise.native.call, "MISC::SHOOT_SINGLE_BULLET_BETWEEN_COORDS", "v3,v3,i32,b,u32,h,b,f32,b->",
            sx, sy, sz, ex, ey, ez, 30, true, weapon, me, true, 300.0, false)
    end
end

-- Does any shot feature of this page need the aim point?
function M.wants_hit(): boolean
    if R.gun_mode == nil then
        return false
    end
    return mode() ~= MODE.off or R.airstrike.value == true or R.tenfold.value == true or R.impact_fx.value ~= 1
end

-- One shot of your own gun (weapon.luau's shot detection). hit: the aim probe ({ x, y, z, entity, hit }) or nil.
function M.on_shot(me: string, weapon: number, hit: any)
    if R.gun_mode == nil then
        return
    end
    local t = now()
    if R.firework_muzzle.value == true then
        local mx, my, mz = W.muzzle(me)
        if mx ~= nil then
            fx_burst("ent_amb_fire_sparkler", mx, my, mz, 0.6, 250, nil)
        end
    end
    if R.guided.value == true then
        table.insert(st.rockets, { until_t = t + 0.5, found = nil :: string?, life = t + 6 })
        while #st.rockets > 3 do
            table.remove(st.rockets, 1)
        end
    end
    local _cx, _cy, _cz, fx, fy, fz = W.cam_ray()
    -- Tenfold: only for a shot you fire yourself (the extra bullets never count as a new shot)
    local tenfold = R.tenfold.value == true and W.is_gun(weapon) and W.trigger_down()
    if tenfold and W.is_launcher ~= nil and W.is_launcher(weapon) then
        -- 9 extra rockets at most twice a second (with Rapid fire the shots come faster than that), so the
        -- game's explosion and projectile pools are never flooded
        if t < st.tenfold_at then
            tenfold = false
        else
            st.tenfold_at = t + 0.5
        end
    end
    if hit == nil or not hit.hit then
        if tenfold and _cx ~= nil then
            extra_bullets(me, weapon, 9, _cx + fx * 300, _cy + fy * 300, _cz + fz * 300)
        end
        if mode() == MODE.tether then
            L.menu_notice(L.tr("Tether: shoot something closer"), 2)
        end
        return
    end
    local px, py, pz = L.coords(me)
    local far = if px ~= nil then W.dist3(px, py, pz, hit.x, hit.y, hit.z) else 0
    if tenfold then
        extra_bullets(me, weapon, 9, hit.x, hit.y, hit.z)
    end
    local fx_pick = IMPACT_FX[R.impact_fx.value or 1]
    if fx_pick ~= nil and fx_pick.fx ~= nil then
        fx_play(fx_pick, hit.x, hit.y, hit.z)
    end
    if R.airstrike.value == true and far > 10 and not L.job_running("Airstrike gun") then
        L.run("Airstrike gun", airstrike_job, hit.x, hit.y, hit.z)
    end
    -- 1 m back toward you along the aim line (spawns and grapple never end inside a wall)
    local bx, by, bz = hit.x, hit.y, hit.z
    if _cx ~= nil then
        bx, by, bz = hit.x - fx, hit.y - fy, hit.z - fz
    end
    local m = mode()
    local e = hit.entity
    if m == MODE.off or m == MODE.magnet then
        return
    end
    if m == MODE.grapple then
        if far > 3 and L.vehicle(me) == nil then
            st.grapple = { x = bx, y = by, z = bz + 0.5, until_t = t + 2.5 }
        end
        return
    end
    if m == MODE.objects then
        if not L.job_running("Objects gun") then
            L.run("Objects gun", objects_job, bx, by, bz)
        end
        return
    end
    if m == MODE.tether then
        if st.anchor == nil then
            st.anchor = { hit.x, hit.y, hit.z }
            L.menu_notice(L.tr("Tether: anchor set. Now shoot a car, a ped on foot or a loose prop"), 4)
        elseif e ~= nil and not protected(e, me) and (is_vehicle(e) or is_object(e) or (W.is_ped(e) and L.vehicle(e) == nil)) then
            local a = st.anchor :: { number }
            local x, y, z = L.coords(e)
            if x ~= nil then
                local len = math.clamp(W.dist3(a[1], a[2], a[3], x, y, z), 2, 40)
                table.insert(st.tethers, { e = e, ax = a[1], ay = a[2], az = a[3], len = len })
                while #st.tethers > MAX_TETHERS do
                    table.remove(st.tethers, 1)
                end
                st.anchor = nil
                L.menu_notice(L.tr("Tether: tied (red line). The next shot sets a new anchor"), 4)
            end
        else
            st.anchor = { hit.x, hit.y, hit.z }
            L.menu_notice(L.tr("Tether: anchor set. Now shoot a car, a ped on foot or a loose prop"), 4)
        end
        return
    end
    if e == nil or protected(e, me) then
        return
    end
    if m == MODE.delete then
        L.delete(e)
        L.untrack(e)
        log_every("del", 2, "gun modes: deleted " .. W.handle_id(e))
    elseif m == MODE.force then
        if _cx ~= nil then
            W.set_velocity(e, fx * 40, fy * 40, fz * 40 + 6)
            W.push(e, fx * 30, fy * 30, fz * 30 + 8)
        end
    elseif m == MODE.revive then
        if W.is_ped(e) then
            heal_ped(e)
        end
    elseif m == MODE.repair then
        if is_vehicle(e) then
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_FIXED", "h->", e)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DIRT_LEVEL", "h,f32->", e, 0.0)
        elseif W.is_ped(e) then
            heal_ped(e)
        end
    elseif m == MODE.info then
        L.notify(info_text(e, me))
    elseif m == MODE.paint then
        if is_vehicle(e) then
            local paint = if type(L.shared) == "table" then L.shared.vehicle_paint else nil
            if type(paint) == "function" then
                local okp, res = pcall(paint, e, math.random(0, 140))
                if not okp or res == false then
                    L.menu_notice(L.tr("Paint: this vehicle has no paints to pick"), 2)
                end
            else
                L.menu_notice(L.tr("Paint: needs the Vehicle Menu's paint shop"), 3)
            end
        end
    elseif m == MODE.doors then
        if is_vehicle(e) then
            for door = 0, 5 do
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", e, door, false, false)
            end
        end
    elseif m == MODE.duplicate then
        if not L.job_running("Duplicate gun") then
            local heading = L.heading(e) or 0
            L.run("Duplicate gun", duplicate_job, e, bx, by, bz, heading)
        end
    elseif m == MODE.speed then
        if is_vehicle(e) then
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_FORWARD_SPEED", "h,f32,b->", e, 45.0, false)
        else
            local hx, hy = W.forward(e)
            if hx ~= nil then
                W.set_velocity(e, hx * 25, hy * 25, 3)
            end
        end
    end
end

----------------------------------------------------------------------------- per-tick parts

local function grapple_tick(me: string)
    local g = st.grapple
    if g == nil then
        return
    end
    local x, y, z = L.coords(me)
    if x == nil or now() > g.until_t or L.vehicle(me) ~= nil then
        st.grapple = nil
        return
    end
    local dx, dy, dz = g.x - x, g.y - y, g.z - z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if d < 1.6 then
        W.set_velocity(me, 0, 0, 0)
        st.grapple = nil
        return
    end
    local sp = math.min(24, d * 4) / d
    W.set_velocity(me, dx * sp, dy * sp, dz * sp + 0.4)
end

local function magnet_tick(me: string, aiming: boolean, firing: boolean)
    local t = now()
    if not aiming and not firing then
        if #st.magnet > 0 then
            table.clear(st.magnet)
        end
        return
    end
    local cx, cy, cz, fx, fy, fz = W.cam_ray()
    if cx == nil then
        return
    end
    if firing then
        -- throw the group along the aim, then let go
        for _, e in ipairs(st.magnet) do
            if L.exists(e) then
                W.set_velocity(e, fx * 45, fy * 45, fz * 45 + 4)
            end
        end
        table.clear(st.magnet)
        st.magnet_at = t + 0.6
        return
    end
    local filter = if R.magnet_pulls ~= nil then R.magnet_pulls.value else 1
    if t >= st.magnet_at then
        st.magnet_at = t + 0.4
        local px, py, pz = L.coords(me)
        if px ~= nil then
            local my_veh = L.vehicle(me)
            local function consider(e: string)
                if #st.magnet < MAX_MAGNET and table.find(st.magnet, e) == nil and not protected(e, me) and e ~= my_veh then
                    local x, y, z = L.coords(e)
                    if x ~= nil and W.dist3(px, py, pz, x, y, z) < 45 and passes(e, filter) and not W.menu_entity(e) then
                        table.insert(st.magnet, e)
                    end
                end
            end
            if filter ~= 5 then
                if filter ~= 2 then
                    for _, e in ipairs(W.nearby_peds(me)) do
                        consider(e)
                    end
                end
                if filter == 1 or filter == 2 then
                    for _, v in ipairs(W.nearby_vehicles(me)) do
                        consider(v)
                    end
                end
            end
            -- loose objects have no nearby list: the one in the crosshair joins
            if filter == 1 or filter == 5 then
                local h = W.aim_hit(60, my_veh or me)
                if h ~= nil and h.entity ~= nil and is_object(h.entity) then
                    consider(h.entity)
                end
            end
        end
    end
    -- pull everyone to a point 9 m along the aim, spread a little so they group
    local gx, gy, gz = cx + fx * 9, cy + fy * 9, cz + fz * 9
    for i = #st.magnet, 1, -1 do
        local e = st.magnet[i]
        local x, y, z = L.coords(e)
        if x == nil or not L.exists(e) then
            table.remove(st.magnet, i)
        else
            local ox = math.cos(i * 1.3) * 1.5
            local oy = math.sin(i * 1.3) * 1.5
            local dx, dy, dz = gx + ox - x, gy + oy - y, gz - z
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            local sp = math.min(18, d * 3)
            if d > 0.3 then
                W.set_velocity(e, dx / d * sp, dy / d * sp, dz / d * sp + 0.3)
            else
                W.set_velocity(e, 0, 0, 0.3)
            end
        end
    end
end

local function tether_tick()
    table.clear(st.tether_lines)
    for i = #st.tethers, 1, -1 do
        local tt = st.tethers[i]
        local x, y, z = L.coords(tt.e)
        if x == nil or not L.exists(tt.e) then
            table.remove(st.tethers, i)
        else
            local dx, dy, dz = tt.ax - x, tt.ay - y, tt.az - z
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            if d > tt.len then
                local k = math.min(25, (d - tt.len) * 6) / d
                W.set_velocity(tt.e, dx * k, dy * k, dz * k)
            end
            local ax, ay = to_screen(tt.ax, tt.ay, tt.az)
            local bx, by = to_screen(x, y, z)
            if ax ~= nil and bx ~= nil then
                table.insert(st.tether_lines, { ax :: number, ay :: number, bx :: number, by :: number })
            end
        end
    end
end

local proj_at: { [string]: number } = {}
local function guided_tick(me: string)
    if #st.rockets == 0 then
        return
    end
    local t = now()
    local cx, cy, cz, fx, fy, fz = W.cam_ray()
    for i = #st.rockets, 1, -1 do
        local r = st.rockets[i]
        if t > r.life then
            table.remove(st.rockets, i)
        else
            if r.found == nil then
                local ok, p = pcall(vise.native.call, "WEAPON::_GET_PROJECTILE_LAUNCHED_BY_PED", "h->h", me)
                if ok and L.handle_ok(p) and L.exists(p) and proj_at[p] == nil then
                    r.found = p
                    proj_at[p] = t
                elseif t > r.until_t then
                    table.remove(st.rockets, i)
                end
            end
            local p = r.found
            if p ~= nil then
                local x, y, z = L.coords(p)
                if x == nil or not L.exists(p) then
                    proj_at[p] = nil
                    table.remove(st.rockets, i)
                elseif cx ~= nil then
                    -- toward the point 300 m along your aim, at rocket speed
                    local tx, ty, tz = cx + fx * 300, cy + fy * 300, cz + fz * 300
                    local dx, dy, dz = tx - x, ty - y, tz - z
                    local d = math.max(0.01, math.sqrt(dx * dx + dy * dy + dz * dz))
                    W.set_velocity(p, dx / d * 55, dy / d * 55, dz / d * 55)
                end
            end
        end
    end
    if next(proj_at) ~= nil then
        for p, at in pairs(proj_at) do
            if t - at > 10 then
                proj_at[p] = nil
            end
        end
    end
end

local function slowmo_tick(aiming: boolean, firing: boolean)
    local pick = R.slowmo.value
    -- IS_PED_SHOOTING is true on the shot's tick only: "While shooting" holds the slow motion 0.4 s after
    -- each shot (automatic fire keeps it on), so the time scale does not flip every frame
    local t = now()
    if firing then
        st.slow_until = t + 0.4
    end
    local shooting = firing or t < st.slow_until
    local want = (pick == 2 and aiming) or (pick == 3 and shooting)
    local menu_slow = type(L.shared) == "table" and L.shared.menu_time_scale == true
    if want and not menu_slow then
        if not st.slowmo_on then
            st.slowmo_on = true
            pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", 0.35)
        end
    elseif st.slowmo_on then
        st.slowmo_on = false
        if not menu_slow then
            pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", 1.0)
        end
    end
end

local function slowmo_off()
    if st.slowmo_on then
        st.slowmo_on = false
        pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", 1.0)
    end
end

local function nv_set(on: boolean)
    if on ~= st.nv_on then
        st.nv_on = on
        pcall(vise.native.call, "GRAPHICS::SET_NIGHTVISION", "b->", on)
    end
end

local function hide_weapon_tick(me: string)
    local t = now()
    if t < st.hide_at then
        return
    end
    st.hide_at = t + 0.25
    local ok, w = pcall(vise.native.call, "WEAPON::GET_CURRENT_PED_WEAPON_ENTITY_INDEX", "h,i32->h", me, 0)
    if ok and L.handle_ok(w) and L.exists(w) then
        pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", w, false)
        if table.find(st.hidden_weapons, w) == nil then
            table.insert(st.hidden_weapons, w)
            if #st.hidden_weapons > 16 then
                table.remove(st.hidden_weapons, 1)
            end
        end
    end
end

local function show_weapons()
    for _, w in ipairs(st.hidden_weapons) do
        if L.exists(w) then
            pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", w, true)
        end
    end
    table.clear(st.hidden_weapons)
end

local function triggerbot_tick(me: string, weapon: number)
    local t = now()
    if t < st.trig_at then
        return
    end
    st.trig_at = t + 0.12
    local range = W.aim_range()
    local h = W.aim_hit(range, L.vehicle(me) or me)
    local e = h and h.entity
    if e == nil or not W.is_ped(e) or protected(e, me) or W.entity_dead(e) or W.menu_entity(e) then
        return
    end
    local sx, sy, sz = W.muzzle(me)
    if sx == nil then
        return
    end
    local dx, dy, dz = h.x - sx, h.y - sy, h.z - sz
    local len = math.max(0.001, math.sqrt(dx * dx + dy * dy + dz * dz))
    sx, sy, sz = sx + dx / len * 0.6, sy + dy / len * 0.6, sz + dz / len * 0.6
    pcall(vise.native.call, "MISC::SHOOT_SINGLE_BULLET_BETWEEN_COORDS", "v3,v3,i32,b,u32,h,b,f32,b->",
        sx, sy, sz, h.x + dx / len, h.y + dy / len, h.z + dz / len, 40, true, weapon, me, true, 300.0, false)
    log_every("trig", 5, "gun modes: triggerbot shot at " .. W.handle_id(e))
end

local function laser_tick(me: string)
    local t = now()
    if t >= st.laser_at then
        st.laser_at = t + 0.05
        st.laser_hit = W.aim_hit(300, L.vehicle(me) or me)
    end
    local sx, sy, sz = W.muzzle(me)
    local cx, cy, cz, fx, fy, fz = W.cam_ray()
    if sx == nil or cx == nil then
        st.laser = nil
        return
    end
    local h = st.laser_hit
    local tx, ty, tz = cx + fx * 300, cy + fy * 300, cz + fz * 300
    if h ~= nil and h.hit then
        tx, ty, tz = h.x, h.y, h.z
    end
    local ax, ay = to_screen(sx, sy, sz)
    local bx, by = to_screen(tx, ty, tz)
    if ax ~= nil and bx ~= nil then
        st.laser = { ax :: number, ay :: number, bx :: number, by :: number }
    else
        st.laser = nil
    end
    local c = LASER_COLOURS[R.laser_colour.value or 1] or LASER_COLOURS[1]
    st.laser_rgb = { c[2], c[3], c[4] }
end

local function flamethrower_tick(me: string)
    local t = now()
    if t < st.flame_at then
        return
    end
    st.flame_at = t + 0.12
    local sx, sy, sz = W.muzzle(me)
    local cx, cy, cz, fx, fy, fz = W.cam_ray()
    if sx == nil or cx == nil then
        return
    end
    local h = W.aim_hit(14, L.vehicle(me) or me)
    local reach = 14
    if h ~= nil and h.hit then
        reach = math.max(2, W.dist3(sx, sy, sz, h.x, h.y, h.z))
    end
    -- flames along the aim from 2 m out; a flame jet and a fire at the end, never within 3 m of you
    for _, d in ipairs({ 2.5, 5, 8 }) do
        if d < reach then
            fx_burst("ent_amb_fire_torch", sx + fx * d, sy + fy * d, sz + fz * d, 0.8 + d * 0.08, 300, nil)
        end
    end
    local ex, ey, ez = sx + fx * reach, sy + fy * reach, sz + fz * reach
    if reach >= 3.5 then
        W.explode(ex, ey, ez, EXP_FLAME, 0.4, 0.0) -- 8 a second: no camera shake from these
        if math.random() < 0.35 then
            M.fire_at(ex, ey, ez)
        end
    end
end

-- Every tick of the weapon section while something here is on. aiming: L2 / aim control on foot;
-- firing: IS_PED_SHOOTING this tick.
function M.tick(me: string, weapon: number, foot: boolean, aiming: boolean, firing: boolean)
    if R.gun_mode == nil then
        return
    end
    local t = now()
    local open = L.is_open()
    local gun = W.is_gun(weapon)
    fx_tick(t)
    fires_tick(t)
    -- crosshair (drawn by M.draw)
    local style = if R.crosshair ~= nil then R.crosshair.value else 1
    st.xh_style = style
    st.xh_show = style > XH.none and gun and foot and (aiming or style == XH.centre)
    -- aim
    if R.slowmo.value ~= 1 or st.slowmo_on then
        slowmo_tick(aiming and gun and not open, firing and not open)
    end
    if R.night_vision.value == true then
        nv_set(aiming and not open)
    end
    if R.invisible.value == true then
        hide_weapon_tick(me)
    end
    if R.triggerbot.value == true and aiming and gun and not open then
        triggerbot_tick(me, weapon)
    end
    if R.aim_snap.value == true then
        if aiming and not st.aiming_was and gun and not open then
            W.snap_to_nearest(math.rad(35))
        end
    end
    st.aiming_was = aiming
    if R.laser.value == true and aiming and gun and not open then
        laser_tick(me)
    else
        st.laser = nil
    end
    -- effects
    if R.flamethrower.value == true and gun and foot and not open and W.r2_held() then
        flamethrower_tick(me)
    end
    -- gun modes
    local m = mode()
    if m == MODE.grapple then
        grapple_tick(me)
    end
    if m == MODE.magnet then
        magnet_tick(me, aiming and not open, firing)
    elseif #st.magnet > 0 then
        table.clear(st.magnet)
    end
    if #st.tethers > 0 then
        tether_tick()
    else
        table.clear(st.tether_lines)
    end
    if R.guided.value == true then
        guided_tick(me)
    end
end

-- Anything to run each tick?
function M.active(): boolean
    if R.gun_mode == nil then
        return false
    end
    return R.gun_mode.value ~= 1 or R.slowmo.value ~= 1 or st.slowmo_on or R.night_vision.value == true
        or R.invisible.value == true or R.triggerbot.value == true or R.aim_snap.value == true
        or R.laser.value == true or R.flamethrower.value == true or R.guided.value == true
        or R.airstrike.value == true or R.tenfold.value == true or R.firework_muzzle.value == true
        or R.impact_fx.value ~= 1 or (R.crosshair ~= nil and R.crosshair.value ~= 1)
        or #st.bursts > 0 or #st.fires > 0 or #st.tethers > 0 or st.grapple ~= nil
end

-- Weapon Menu > Crosshair style changed: Game / None draw nothing (the tick may stop running).
function M.crosshair_changed(idx: number)
    st.xh_style = idx
    if idx <= XH.none then
        st.xh_show = false
    end
end

-- No player ped: drop the aim-only state.
function M.idle()
    st.xh_show = false
    st.laser = nil
    table.clear(st.tether_lines)
    st.grapple = nil
    table.clear(st.magnet)
    slowmo_off()
    nv_set(false)
end

----------------------------------------------------------------------------- drawing (render thread, no natives)

local function line(x1: number, y1: number, x2: number, y2: number, r: number, g: number, b: number, a: number, th: number)
    pcall(vise.ui.draw_line, x1, y1, x2, y2, r, g, b, a, th)
end

local function rect(x: number, y: number, w: number, h: number, r: number, g: number, b: number, a: number)
    pcall(vise.ui.draw_rect, x, y, w, h, r, g, b, a, 0)
end

local function circle(cx: number, cy: number, rad: number, th: number, a: number)
    local n = 20
    for i = 0, n - 1 do
        local a1, a2 = i / n * math.pi * 2, (i + 1) / n * math.pi * 2
        line(cx + math.cos(a1) * rad, cy + math.sin(a1) * rad, cx + math.cos(a2) * rad, cy + math.sin(a2) * rad, 1, 1, 1, a, th)
    end
end

local function draw_crosshair(vw: number, vh: number)
    local s = vh / 1080
    local cx, cy = vw / 2, vh / 2
    local style = st.xh_style
    local a = 0.9
    local th = math.max(1, 2 * s)
    local function shadowed_plus(gap: number, len: number)
        for _, sh in ipairs({ { 1, 0, 0, 0, 0.5 }, { 0, 1, 1, 1, a } }) do
            local o = sh[1] * s
            line(cx - gap - len + o, cy + o, cx - gap + o, cy + o, sh[2], sh[3], sh[4], sh[5], th)
            line(cx + gap + o, cy + o, cx + gap + len + o, cy + o, sh[2], sh[3], sh[4], sh[5], th)
            line(cx + o, cy - gap - len + o, cx + o, cy - gap + o, sh[2], sh[3], sh[4], sh[5], th)
            line(cx + o, cy + gap + o, cx + o, cy + gap + len + o, sh[2], sh[3], sh[4], sh[5], th)
        end
    end
    local function dot(size: number)
        local d = size * s
        rect(cx - d / 2 - s, cy - d / 2 - s, d + 2 * s, d + 2 * s, 0, 0, 0, 0.5)
        rect(cx - d / 2, cy - d / 2, d, d, 1, 1, 1, a)
    end
    if style == XH.dot or style == XH.centre then
        dot(if style == XH.dot then 5 else 3)
    elseif style == XH.simple then
        shadowed_plus(4 * s, 9 * s)
    elseif style == XH.pistol then
        shadowed_plus(6 * s, 6 * s)
        dot(2)
    elseif style == XH.auto then
        shadowed_plus(10 * s, 10 * s)
        dot(2)
    elseif style == XH.shotgun then
        circle(cx, cy, 22 * s, th, a)
        dot(3)
    elseif style == XH.sniper then
        local L1 = vh * 0.22
        line(cx - L1, cy, cx - 6 * s, cy, 0, 0, 0, 0.85, th)
        line(cx + 6 * s, cy, cx + L1, cy, 0, 0, 0, 0.85, th)
        line(cx, cy - L1, cx, cy - 6 * s, 0, 0, 0, 0.85, th)
        line(cx, cy + 6 * s, cx, cy + L1, 0, 0, 0, 0.85, th)
        dot(2)
    elseif style == XH.rocket then
        local b, k = 18 * s, 7 * s
        for _, sx in ipairs({ -1, 1 }) do
            for _, sy in ipairs({ -1, 1 }) do
                line(cx + sx * b, cy + sy * b, cx + sx * (b - k), cy + sy * b, 1, 1, 1, a, th)
                line(cx + sx * b, cy + sy * b, cx + sx * b, cy + sy * (b - k), 1, 1, 1, a, th)
            end
        end
        dot(3)
    elseif style == XH.grenade then
        circle(cx, cy, 14 * s, th, a)
        for i = 1, 3 do
            local y = cy + (8 + i * 9) * s
            line(cx - (10 - i * 2) * s, y, cx + (10 - i * 2) * s, y, 1, 1, 1, a, th)
        end
    end
end

function M.draw()
    if st.laser == nil and not st.xh_show and #st.tether_lines == 0 then
        return
    end
    local ok, vw, vh = pcall(vise.ui.viewport_size)
    if not ok or type(vw) ~= "number" or type(vh) ~= "number" or vw < 64 or vh < 64 or vw > 20000 or vh > 20000 then
        return
    end
    local s = vh / 1080
    for _, ln in ipairs(st.tether_lines) do
        line(ln[1] * vw, ln[2] * vh, ln[3] * vw, ln[4] * vh, 1, 0.1, 0.1, 0.9, math.max(1.5, 2.5 * s))
    end
    local lz = st.laser
    if lz ~= nil then
        local c = st.laser_rgb
        line(lz[1] * vw, lz[2] * vh, lz[3] * vw, lz[4] * vh, c[1], c[2], c[3], 0.85, math.max(1, 1.6 * s))
        local d = 4 * s
        rect(lz[3] * vw - d / 2, lz[4] * vh - d / 2, d, d, c[1], c[2], c[3], 1)
    end
    if st.xh_show then
        draw_crosshair(vw, vh)
    end
end

----------------------------------------------------------------------------- page

local function clear_mode_state()
    st.grapple = nil
    table.clear(st.magnet)
    st.anchor = nil
    table.clear(st.tethers)
    table.clear(st.tether_lines)
end

function M.build(l: any, w: any)
    L = l
    W = w
    R = w.R
    local p = L.page("weap_gun_modes", "Gun modes and aim")
    p:separator("Bullets")
    R.airstrike = p:toggle({
        label = "Airstrike gun (shoot > 10 m)",
        default = false,
        help = "Shots hitting further than 10 m call an airstrike on the hit point.",
    })
    R.tenfold = p:toggle({ label = "Tenfold bullets", default = false, help = "Each shot fires ten bullets." })
    R.guided = p:toggle({
        label = "Guided rocket",
        default = false,
        help = "Rockets you fire follow your aim.",
        on_disable = function(_row: any)
            table.clear(st.rockets)
        end,
    })
    p:separator("Gun modes")
    R.gun_mode = p:list({
        label = "Gun mode",
        items = GUN_MODES,
        default = 1,
        help = "What your shots do: Delete, Force, Revive, Repair, Info, Grapple, Paint, Open doors, Duplicate, Objects (spawn props), Magnet, Tether, Speed (aim).",
        on_change = function(idx: number, _item: any, _row: any)
            clear_mode_state()
            if idx ~= MODE.duplicate then
                delete_list(st.dupes)
            end
            if idx ~= MODE.objects then
                delete_list(st.props)
            end
        end,
    })
    R.magnet_pulls = p:list({
        label = "Magnet pulls",
        items = PULLS,
        default = 1,
        help = "Targets of the Magnet gun mode. Magnet pulls targets into a group while aiming and throws them on firing.",
    })
    R.obj_prop = p:slider({
        label = "Objects: prop # (0 random)",
        min = 0,
        max = 49,
        step = 1,
        default = 0,
        help = "Prop spawned by the Objects gun mode (0 = random).",
    })
    p:separator("Aim")
    R.slowmo = p:list({
        label = "Slow-mo aim",
        items = { "Off", "While aiming", "While shooting" },
        default = 1,
        help = "Slow motion while aiming or while shooting.",
        on_change = function(idx: number, _item: any, _row: any)
            if idx == 1 then
                slowmo_off()
            end
        end,
    })
    R.night_vision = p:toggle({
        label = "Night vision on aim (L2)",
        default = false,
        help = "Night vision while aiming.",
        on_disable = function(_row: any)
            nv_set(false)
        end,
    })
    R.invisible = p:toggle({
        label = "Invisible weapon",
        default = false,
        help = "Hides the weapon model in your hands.",
        on_disable = function(_row: any)
            show_weapons()
        end,
    })
    R.triggerbot = p:toggle({ label = "Triggerbot (aim)", default = false, help = "Fires automatically when the crosshair is on a target." })
    R.aim_snap = p:toggle({ label = "Aim snap", default = false, help = "Aim snaps to the nearest target." })
    R.laser = p:toggle({
        label = "Laser sight (L2)",
        default = false,
        help = "Draws a laser line from the gun while aiming.",
        on_disable = function(_row: any)
            st.laser = nil
        end,
    })
    local colour_items = {}
    for _, c in ipairs(LASER_COLOURS) do
        table.insert(colour_items, c[1])
    end
    R.laser_colour = p:list({ label = "Laser colour", items = colour_items, default = 1, help = "Colour of the laser sight." })
    p:separator("Effects")
    local fx_items = {}
    for _, e in ipairs(IMPACT_FX) do
        table.insert(fx_items, e.label)
    end
    R.impact_fx = p:list({ label = "Impact FX", items = fx_items, default = 1, help = "Particle effect played where your bullets hit." })
    R.flamethrower = p:toggle({
        label = "Flamethrower (R2)",
        default = false,
        help = "R2 sprays fire in front of the gun.",
        on_disable = function(_row: any)
            M.fires_out()
        end,
    })
    R.firework_muzzle = p:toggle({ label = "Firework muzzle", default = false, help = "Firework effect at the muzzle on every shot." })
end

-- Disable all mods: lists back to Off and the leftovers gone (toggles are switched off by the core).
function M.disable_all()
    if R == nil or R.gun_mode == nil then
        return
    end
    L.set(R.gun_mode, 1)
    L.set(R.slowmo, 1)
    L.set(R.impact_fx, 1)
    clear_mode_state()
    delete_list(st.dupes)
    delete_list(st.props)
    slowmo_off()
    nv_set(false)
    show_weapons()
    M.fires_out()
    fx_stop_all()
end

-- After a hot reload the core keeps tracked spawns: take them back under the caps.
function M.restore()
    st.dupes = L.tracked("weap_dup")
    st.props = L.tracked("weap_prop")
end

function M.unload(reason: string)
    if L == nil then
        return
    end
    slowmo_off()
    nv_set(false)
    show_weapons()
    M.fires_out()
    fx_stop_all()
    clear_mode_state()
    table.clear(st.rockets)
    st.laser = nil
    st.xh_show = false
    if reason == "removed" then
        table.clear(st.dupes)
        table.clear(st.props)
    end
end

return M
