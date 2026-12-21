-- Leonida Menu (PC) - section "self": Abilities (PS5 page 0x50), Walk on water / air,
-- flight (0x70) and Body, look, sound (0x6f). Built by self.luau (M.build), ticked by its
-- on_tick (M.tick). Row notes: docs/sections_v07/self.md.
-- No natives at load time or in build (CORE_API.md section 9 rule 2).

local C = require("leonida/sections/self_core")

local M = {}

local L: any = nil
local st = C.st
local rows = C.rows
local every, clamp, now = C.every, C.clamp, C.now

-- set by self.luau: the Super jump code, shared with Hulk
M.jump_tick = nil :: any
M.jump_end = nil :: any

-- "Explode myself (deadly)": list index - 1 -> GTA VI 1.0.2.1 eExplosionTag, read from the v0.7
-- menu image (u8 table at menu file offset 0x1508d2, stride 2, 58 entries; tags as in VISE
-- Menu explosion_catalog.hpp / vise_game.hpp ExplosionTag).
local EXPLODE_TAGS = {
    0, 1, 2, 3, 4, 5, 6, 7, 17, 39, 45, 56, 11, 38, 22, 25, 26, 33, 21, 15, 24, 13, 14, 8, 9, 10, 16, 20, 53, 54,
    64, 55, 40, 43, 42, 44, 27, 31, 41, 58, 35, 61, 50, 51, 28, 52, 66, 65, 18, 32, 37, 59, 46, 47, 48, 49, 62, 23,
}
local EXPLODE_ITEMS = {
    "Off", "Grenade", "Sticky bomb", "Molotov", "Big fire", "Hi-octane", "Car", "Plane", "Petrol pump", "Train",
    "Tanker", "Truck", "Helicopter", "Boat", "Rocket", "Torpedo", "Dynamite", "Dynamite stack", "Lightning",
    "Firework", "Gas canister", "Lantern", "Smoke", "Tear gas", "Steam", "Flame jet", "Water jet", "Extinguisher",
    "Bird crap", "Flashbang", "Proximity mine", "Tannerite", "Barrel", "Mega blast", "Large canister", "Canister",
    "Fuel", "Dynamite (volatile)", "Dynamite arrow", "Breach charge", "Small breach", "Motorbike", "Electric car",
    "Small boat", "Big boat", "Air tank", "Air blast", "Oil container", "Inflatable pop", "Flame burst",
    "Phosphorus", "Flare", "Rocket trail", "Foam", "Powder", "Water spray", "Spray paint", "Hydrant (side)",
    "Underwater torpedo",
}
-- Flames you can see: a looped `core` effect the game always has loaded (world_ipl.luau "Fire" and
-- weapon_modes.luau flamethrower play it on PC). START_ENTITY_FIRE alone showed nothing on the player
-- (reported 2026-12-20, issue #5), so Burn mode and Ghost rider wear this effect too.
local CORE_ASSET = 0xC27BFEA1 -- joaat("core")
local FIRE_FX = "ent_amb_fire_torch"
local TWO32 = 4294967296
-- Ghost rider trail: script fires (Kerosene sandbox.cpp Fire Trail call), each put out after a while.
local TRAIL_MAX = 12
local TRAIL_LIFE = 6
local EXP_AIR = 52 -- EXP_TAG_DIR_AIR (Smash shock wave)

-- Damage pack names for "Damage pack #". The PS5 slider indexes the game's own table of
-- 1,067 packs, which the PC build cannot list; these GTA-family pack names are hashed with
-- joaat and the slider value picks one (value modulo the list).
local DAMAGE_PACKS = {
    "BigHitByVehicle", "BigRunOverByVehicle", "Car_Crash_Heavy", "Car_Crash_Light", "Explosion_Large",
    "Explosion_Med", "Fall", "Fall_Low", "HitByVehicle", "SCR_Cougar", "SCR_Dumpster", "SCR_Shark",
    "SCR_Torture", "SCR_TracySplash", "SCR_TrevorTreeBang", "Skin_Melee_0", "TD_KNIFE_FRONT", "TD_KNIFE_FRONT_VA",
    "TD_KNIFE_FRONT_VB", "TD_KNIFE_REAR", "TD_KNIFE_REAR_VA", "TD_KNIFE_REAR_VB", "TD_KNIFE_STEALTH",
    "TD_MELEE_FRONT", "TD_MELEE_REAR", "TD_MELEE_STEALTH", "TD_MELEE_BATWAIST", "TD_melee_face_l",
    "MTD_melee_face_r", "MTD_melee_face_jaw", "TD_PISTOL_FRONT", "TD_PISTOL_FRONT_KILL", "TD_PISTOL_REAR",
    "TD_PISTOL_REAR_KILL", "TD_RIFLE_FRONT_KILL", "TD_RIFLE_NONLETHAL_FRONT", "TD_RIFLE_NONLETHAL_REAR",
    "TD_SHOTGUN_FRONT_KILL", "TD_SHOTGUN_REAR_KILL", "HOSPITAL_0", "HOSPITAL_1", "HOSPITAL_2", "HOSPITAL_3",
    "HOSPITAL_4", "HOSPITAL_5", "HOSPITAL_6", "HOSPITAL_7", "HOSPITAL_8", "HOSPITAL_9",
}

local CARPET_MODEL = "prop_am_rug_ky35_01a" -- a rug of the game's prop list (docs/v07/data/spooner_props.json)

local MAX_FLOAT_CARS = 8

----------------------------------------------------------------------------- flights (Superman, Jetpack)

-- Puts the entity's own coordinates (what GET_ENTITY_COORDS reads) at x, y, z. C.teleport uses
-- SET_ENTITY_COORDS, which adds a height offset for peds: reading the position back each tick and
-- placing it again made Walk on air / Magic carpet climb by themselves (found 2026-12-21).
local function place(ent: string, x: number, y: number, z: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", ent, x, y, z, false, false, false, 0.0)
end

local function flight_end(ped: string?)
    local f = st.flying
    st.flying = nil
    C.hold_invincible("flight", false)
    if f == nil then
        return
    end
    local p = f.ped
    if p ~= nil and L.exists(p) then
        if st.walk_on == nil and st.walls == nil then
            C.gravity(p, true)
        end
        C.land_protect(p, 3)
        C.maybe_let_go(p)
    end
end

-- kind "superman": flies along the camera (pitch too); "jetpack": upright, stick moves
-- along the ground plane, R1 / L1 (E / Q) up and down.
local function flight_tick(dt: number, kind: string)
    local ped = L.ped()
    if ped == nil then
        return
    end
    local f = st.flying
    if f ~= nil and (f.ped ~= ped or f.kind ~= kind) then
        flight_end(f.ped)
        f = nil
    end
    if C.in_vehicle(ped) or st.noclip ~= nil then
        if f ~= nil then
            flight_end(ped)
        end
        return
    end
    if f == nil then
        f = { ped = ped, kind = kind }
        st.flying = f
        C.gravity(ped, false)
        C.hold_up(ped)
        C.hold_invincible("flight", true)
        C.set_invincible(ped, true)
    end
    if every("flight.keep", 0.5) then
        C.gravity(ped, false)
        C.hold_up(ped)
    end
    local fwd, side, up, fast = C.fly_input()
    local pitch, yaw = C.cam_rot()
    local fx, fy = -math.sin(yaw), math.cos(yaw)
    local sx, sy = math.cos(yaw), math.sin(yaw)
    local vx, vy, vz
    if kind == "superman" then
        local speed = if fast then 55 else 18
        local cp = math.cos(pitch)
        vx = (fx * cp * fwd + sx * side) * speed
        vy = (fy * cp * fwd + sy * side) * speed
        vz = (math.sin(pitch) * fwd + up * 0.7) * speed
    else
        local speed = if fast then 20 else 9
        vx = (fx * fwd + sx * side) * speed
        vy = (fy * fwd + sy * side) * speed
        vz = up * (if fast then 12 else 6)
    end
    -- The ped's own movement overrides a velocity set on it (Superman rose 1.5 m and crept forward,
    -- reported 2026-12-20, issue #5), so the position is moved by velocity * dt as No clip does; the
    -- velocity is set too, for the fall pose and the speed the game reads.
    local ax, ay, az = C.coords(ped)
    if ax ~= nil then
        if f.x == nil or (ax - f.x) ^ 2 + (ay - f.y) ^ 2 + (az - f.z) ^ 2 > 16 then
            f.x, f.y, f.z = ax, ay, az -- pushed or teleported away: carry on from where you are
        end
        local d = clamp(dt, 0, 0.1)
        f.x += vx * d
        f.y += vy * d
        f.z += vz * d
        if vx ~= 0 or vy ~= 0 or vz ~= 0 then
            pcall(vise.native.call, "STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", f.x, f.y, f.z)
        end
        -- never below the ground you are over (flying down would otherwise go through the map)
        if vz <= 0 then
            local gz = C.ground_z(f.x, f.y, f.z + 2.0)
            if gz ~= nil and f.z < gz + 1.0 then
                f.z = gz + 1.0
            end
        end
        -- also while idle: the ped would otherwise fall (its own physics ignores "no gravity")
        place(ped, f.x, f.y, f.z)
    end
    C.set_velocity(ped, vx, vy, vz)
    if fwd ~= 0 or side ~= 0 then
        pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", ped, yaw)
    end
end

----------------------------------------------------------------------------- walk on water / air, magic carpet

local function walk_mode(): string?
    if C.on(rows.carpet) then
        return "air"
    end
    local v = C.val(rows.walk_on, 1)
    if v == 2 then
        return "water"
    elseif v == 3 then
        return "air"
    end
    return nil
end

local function walk_end()
    local w = st.walk_on
    st.walk_on = nil
    if w == nil then
        return
    end
    if L.exists(w.ped) then
        if st.flying == nil and st.walls == nil then
            C.gravity(w.ped, true)
        end
        if w.mode == "air" then
            C.land_protect(w.ped, 3)
        end
        C.maybe_let_go(w.ped)
    end
end

local function walk_tick(dt: number)
    local mode = walk_mode()
    local ped = L.ped()
    if mode == nil or ped == nil or C.in_vehicle(ped) or st.noclip ~= nil or st.flying ~= nil then
        if st.walk_on ~= nil then
            walk_end()
        end
        return
    end
    local x, y, z = C.coords(ped)
    if x == nil then
        return
    end
    local w = st.walk_on
    if w ~= nil and (w.ped ~= ped or w.mode ~= mode) then
        walk_end()
        w = nil
    end
    if w == nil then
        w = { ped = ped, mode = mode, target = z, holding = false }
        st.walk_on = w
    end
    dt = clamp(dt, 0, 0.1)
    if mode == "air" then
        if math.abs(z - w.target) > 6 then
            w.target = z -- teleported / pushed far: carry on from there
        end
        local _, _, up = C.fly_input()
        w.target += up * 4.0 * dt
    else
        local wh = C.water_height(x, y, z)
        if wh == nil or z > wh + 3.0 then
            -- over land (or high above the water): the game walks you
            if w.holding then
                w.holding = false
                if st.walls == nil then
                    C.gravity(ped, true)
                end
            end
            return
        end
        w.target = wh + 1.0
    end
    if not w.holding or every("walkon.keep", 0.5) then
        w.holding = true
        C.gravity(ped, false)
        C.hold_up(ped)
    end
    local vx, vy, _ = C.velocity(ped)
    local vz = clamp((w.target - z) * 6.0, -8, 8)
    -- the height is moved by position (a velocity set on the ped is overridden by its own movement:
    -- Magic carpet and Walk on air barely lifted, reported 2026-12-20, issue #5); sideways it is the
    -- game's walking, read from where the ped is now
    local nx, ny = x, y
    if mode == "air" then
        -- the game does not walk a ped that stands on nothing: stick / W A S D carry you along the camera
        local fwd, side, _, fast = C.fly_input()
        if fwd ~= 0 or side ~= 0 then
            local _, yaw = C.cam_rot()
            local sp = (if fast then 20 else 8) * dt
            nx += (-math.sin(yaw) * fwd + math.cos(yaw) * side) * sp
            ny += (math.cos(yaw) * fwd + math.sin(yaw) * side) * sp
            pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", ped, yaw)
        end
    end
    if nx ~= x or ny ~= y or math.abs(w.target - z) > 0.05 then
        place(ped, nx, ny, z + vz * dt)
    end
    if mode == "air" then
        C.set_velocity(ped, 0, 0, 0) -- all of the movement is the position above
    else
        C.set_velocity(ped, vx, vy, vz)
    end
end

local function carpet_remove()
    local rug = st.carpet_prop
    st.carpet_prop = nil
    if rug ~= nil and L.exists(rug) then
        pcall(vise.native.call, "ENTITY::DETACH_ENTITY", "h,b,b->", rug, false, false)
        L.delete(rug)
    end
    L.cleanup("self.carpet")
end

-- Job: the rug under your feet (VISE::_CREATE_OBJECT gives no handle: found by model).
local function carpet_spawn()
    local ped = L.ped()
    if ped == nil then
        return
    end
    local x, y, z = C.coords(ped)
    if x == nil then
        return
    end
    local ok, hash = L.request_model(CARPET_MODEL, 8000)
    if not ok then
        L.notify("Magic carpet: the rug model did not load")
        return
    end
    local want = string.lower(hash)
    local accepted = false
    for _ = 1, 40 do
        local okc, r = pcall(vise.native.call, "VISE::_CREATE_OBJECT", "u64,v3,b->i32", hash, x, y, z - 1.0, false)
        if okc and r == 1 then
            accepted = true
            break
        end
        L.wait(0)
    end
    local rug = nil
    if accepted then
        for _ = 1, 100 do
            L.wait(50)
            for _, mission in ipairs({ true, false }) do
                local okf, h = pcall(vise.native.call, "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", x, y, z - 1.0, 3.0, hash, 0, mission)
                if okf and L.handle_ok(h) and L.exists(h) and C.model_of(h) == want then
                    rug = h
                    break
                end
            end
            if rug ~= nil then
                break
            end
        end
    end
    L.release_model(hash)
    if rug == nil then
        L.notify("Magic carpet: the rug did not appear (walking on air without it)")
        return
    end
    if not C.on(rows.carpet) then
        L.delete(rug)
        return
    end
    pcall(vise.native.call, "ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", rug, true, true)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", rug, false, false, false)
    local cur = L.ped() or ped
    pcall(vise.native.call, "ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->",
        rug, cur, 0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, false, false, false, false, 2)
    L.track(rug, "self.carpet", true)
    st.carpet_prop = rug
end

----------------------------------------------------------------------------- psychokinesis

local function float_release(throw: boolean)
    local list = st.floating
    st.floating = nil
    if list == nil then
        return 0
    end
    local n = 0
    local dx, dy, dz = C.cam_dir()
    for _, v in ipairs(list) do
        if L.exists(v) then
            C.gravity(v, true)
            if throw then
                C.set_velocity(v, dx * 60, dy * 60, dz * 60 + 4)
            end
            n += 1
        end
    end
    return n
end

local function float_tick()
    local me = L.ped()
    if me == nil then
        return
    end
    if st.float_pause ~= nil and now() < st.float_pause then
        return
    end
    local mx, my, mz = C.coords(me)
    if mx == nil then
        return
    end
    st.floating = st.floating or {}
    local list = st.floating
    -- drop gone / far ones, then fill up (every 1.5 s, capped)
    if every("float.pick", 1.5) then
        local keep = {}
        local seen = {}
        for _, v in ipairs(list) do
            local x, y, z = C.coords(v)
            if x ~= nil and (x - mx) ^ 2 + (y - my) ^ 2 + (z - mz) ^ 2 < 60 * 60 then
                table.insert(keep, v)
                seen[v] = true
            elseif L.exists(v) then
                C.gravity(v, true)
            end
        end
        if #keep < MAX_FLOAT_CARS then
            local mine = L.vehicle(me)
            for _, v in ipairs(C.nearby_vehicles(me, 32)) do
                if #keep >= MAX_FLOAT_CARS then
                    break
                end
                if v ~= mine and not seen[v] then
                    local x, y, z = C.coords(v)
                    if x ~= nil and (x - mx) ^ 2 + (y - my) ^ 2 + (z - mz) ^ 2 < 40 * 40 then
                        table.insert(keep, v)
                        seen[v] = true
                        C.gravity(v, false)
                    end
                end
            end
        end
        st.floating = keep
        list = keep
    end
    local t = now()
    for i, v in ipairs(list) do
        local x, y, z = C.coords(v)
        if x ~= nil then
            local a = t * 0.8 + i * (2 * math.pi / MAX_FLOAT_CARS)
            local r = 9 + (i % 2) * 3
            local tx, ty, tz = mx + math.cos(a) * r, my + math.sin(a) * r, mz + 4 + (i % 3) * 1.5
            local vx = clamp((tx - x) * 2.0, -25, 25)
            local vy = clamp((ty - y) * 2.0, -25, 25)
            local vz = clamp((tz - z) * 2.0, -25, 25)
            C.set_velocity(v, vx, vy, vz)
        end
    end
end

----------------------------------------------------------------------------- hulk

local function hulk_punch_tick()
    local me = L.ped()
    if me == nil or not every("hulk.punch", 0.1) then
        return
    end
    local okm, melee = pcall(vise.native.call, "PED::IS_PED_IN_MELEE_COMBAT", "h->b", me)
    if not okm or melee ~= true then
        return
    end
    local mx, my, mz = C.coords(me)
    if mx == nil then
        return
    end
    local friends = C.friends()
    for _, p in ipairs(C.nearby_peds(me, 16)) do
        if p ~= me and not friends[p] then
            local okd, hit = pcall(vise.native.call, "ENTITY::HAS_ENTITY_BEEN_DAMAGED_BY_ENTITY", "h,h,b,b->b", p, me, true, false)
            if okd and hit == true then
                pcall(vise.native.call, "ENTITY::CLEAR_ENTITY_LAST_DAMAGE_ENTITY", "h->", p)
                local x, y, z = C.coords(p)
                if x ~= nil and (x - mx) ^ 2 + (y - my) ^ 2 + (z - mz) ^ 2 < 25 then
                    local dx, dy = x - mx, y - my
                    local d = math.max(0.1, math.sqrt(dx * dx + dy * dy))
                    pcall(vise.native.call, "TASK::TASK_KNOCKED_OUT", "h,i32,b->", p, 0, false)
                    C.set_velocity(p, dx / d * 28, dy / d * 28, 9)
                end
            end
        end
    end
end

----------------------------------------------------------------------------- light aura

local function hsv(h: number): (number, number, number)
    local i = math.floor(h * 6) % 6
    local f = h * 6 - math.floor(h * 6)
    local q, t = 1 - f, f
    local r, g, b = 1, t, 0
    if i == 1 then
        r, g, b = q, 1, 0
    elseif i == 2 then
        r, g, b = 0, 1, t
    elseif i == 3 then
        r, g, b = 0, q, 1
    elseif i == 4 then
        r, g, b = t, 0, 1
    elseif i == 5 then
        r, g, b = 1, 0, q
    end
    return math.floor(r * 255), math.floor(g * 255), math.floor(b * 255)
end

local function aura_tick()
    local mode = C.val(rows.aura, 1)
    if mode <= 1 then
        return
    end
    local ped = L.ped()
    if ped == nil then
        return
    end
    local x, y, z = C.coords(ped)
    if x == nil then
        return
    end
    local t = now()
    local r, g, b = 255, 255, 255
    if mode == 3 then
        r, g, b = 255, 30, 30
    elseif mode == 4 then
        r, g, b = 40, 90, 255
    elseif mode == 5 then
        r, g, b = 40, 255, 60
    elseif mode == 6 then
        r, g, b = hsv((t * 0.25) % 1)
    elseif mode == 7 then
        if math.floor(t * 10) % 2 == 1 then
            return
        end
    elseif mode == 8 then
        if math.floor(t * 4) % 2 == 0 then
            r, g, b = 255, 20, 20
        else
            r, g, b = 30, 60, 255
        end
    end
    local range = C.val(rows.aura_range, 6) + 0.0
    C.light(x, y, z + 1.0, r, g, b, range, 70.0 + range * 2)
end

----------------------------------------------------------------------------- fast swim

local SWIM_MULT = { 1, 2, 3, 4 }

local function swim_tick(dt: number)
    local mult = SWIM_MULT[C.val(rows.fast_swim, 1)] or 1
    if mult <= 1 then
        return
    end
    local ped = L.ped()
    if ped == nil or not C.swimming(ped) then
        return
    end
    local vx, vy, vz = C.velocity(ped)
    local hs = math.sqrt(vx * vx + vy * vy)
    if hs < 0.4 then
        return
    end
    local target = math.max(hs, 1.6) * mult
    if hs < target - 0.1 then
        local k = math.min(target, hs + 1.5) / hs
        C.set_velocity(ped, vx * k, vy * k, vz)
    end
    -- the swimming ped keeps its own speed whatever velocity is set (reported 2026-12-20, issue #5):
    -- the extra distance is added to the position, sideways only
    local x, y, z = C.coords(ped)
    if x ~= nil then
        local extra = (mult - 1) * hs * clamp(dt, 0.01, 0.1)
        place(ped, x + vx / hs * extra, y + vy / hs * extra, z)
    end
end

----------------------------------------------------------------------------- fire (burn mode, ghost rider)

local function s32(h: number): number
    if h >= 2147483648 then
        return h - TWO32
    end
    return h
end

-- Looped flames on an entity: on a ped one at the hips and one at the chest, on a vehicle one at each
-- wheel. Started again when the entity changes (on foot / in a car / new ped).
local function body_fx_stop()
    local b = st.body_fx
    st.body_fx = nil
    if b == nil then
        return
    end
    for _, h in ipairs(b.fx) do
        pcall(vise.native.call, "GRAPHICS::STOP_PARTICLE_FX_LOOPED", "i32->", h)
        pcall(vise.native.call, "GRAPHICS::REMOVE_PARTICLE_FX", "i32->", h)
    end
end

local function body_fx_tick(ent: string, is_vehicle: boolean)
    local b = st.body_fx
    if b ~= nil and b.ent == ent then
        if not every("bodyfx.check", 2.0) then
            return
        end
        -- the game can drop a looped effect (cutscene, streaming): start them again
        local alive = #b.fx > 0
        for _, h in ipairs(b.fx) do
            local ok, e = pcall(vise.native.call, "GRAPHICS::DOES_PARTICLE_FX_LOOPED_EXIST", "i32->b", h)
            if ok and e ~= true then
                alive = false
            end
        end
        if alive then
            return
        end
    end
    body_fx_stop()
    local okl, loaded = pcall(vise.native.call, "STREAMING::HAS_NAMED_PTFX_ASSET_LOADED", "u32->b", CORE_ASSET)
    if not okl or loaded ~= true then
        pcall(vise.native.call, "STREAMING::REQUEST_NAMED_PTFX_ASSET", "u32->", CORE_ASSET)
        return
    end
    local spots = if is_vehicle
        then {
            { -0.85, 1.3, -0.3, 2.2 }, { 0.85, 1.3, -0.3, 2.2 }, { -0.85, -1.3, -0.3, 2.2 }, { 0.85, -1.3, -0.3, 2.2 },
            { 0.0, 0.0, 0.2, 2.0 },
        }
        else { { 0.0, 0.0, -0.75, 1.8 }, { 0.0, 0.0, -0.2, 2.0 }, { 0.0, 0.0, 0.35, 1.8 }, { 0.0, 0.0, 0.75, 1.4 } }
    local list = {}
    for _, o in ipairs(spots) do
        pcall(vise.native.call, "GRAPHICS::USE_PARTICLE_FX_ASSET", "u32->", CORE_ASSET)
        local ok, h = pcall(vise.native.call, "GRAPHICS::_START_PTFX_LOOPED_ON_ENTITY", "i32,h,v3,v3,f32,b,b,b,b,i32->i32",
            s32(vise.joaat(FIRE_FX)), ent, o[1], o[2], o[3], 0.0, 0.0, 0.0, o[4], false, false, false, false, 0)
        if ok and type(h) == "number" and h > 0 then
            table.insert(list, h)
        end
    end
    st.body_fx = { ent = ent, fx = list }
    if L.ped_changed() or (st.body_fx_logged or 0) < 3 then
        st.body_fx_logged = (st.body_fx_logged or 0) + 1
        L.log(string.format("burn fx: %d flames on the %s", #list, if is_vehicle then "vehicle" else "ped"))
    end
end

local function trail_out(all: boolean)
    local list = st.trail
    if list == nil then
        return
    end
    local t = now()
    while #list > 0 and (all or #list > TRAIL_MAX or t - list[1].at > TRAIL_LIFE) do
        local f = table.remove(list, 1)
        if f ~= nil then
            pcall(vise.native.call, "FIRE::STOP_FIRE_IN_RANGE", "v3,f32->", f.x, f.y, f.z, 1.5)
        end
    end
end

local function keep_burning(ped: string)
    local ok, burning = pcall(vise.native.call, "FIRE::IS_ENTITY_ON_FIRE", "h->b", ped)
    if not ok or burning ~= true then
        pcall(vise.native.call, "FIRE::START_ENTITY_FIRE", "h,f32,i32,i32->", ped, 0.0, 0, 0)
    end
end

local function stop_burning()
    if C.on(rows.burn) or C.on(rows.ghost) then
        return
    end
    body_fx_stop()
    trail_out(true)
    for _, p in ipairs(C.peds_to_reset()) do
        pcall(vise.native.call, "FIRE::STOP_ENTITY_FIRE", "h,b,b->", p, false, false)
    end
end

local function ghost_trail()
    local ped = L.ped()
    if ped == nil or not every("ghost.trail", 0.3) then
        return
    end
    local ent = L.vehicle(ped) or ped
    local vx, vy, _ = C.velocity(ent)
    local hs = math.sqrt(vx * vx + vy * vy)
    if hs < 2.5 then
        return
    end
    local x, y, z = C.coords(ent)
    if x == nil then
        return
    end
    local back = if ent == ped then 1.5 else 3.5
    -- a script fire on the road behind you (the old zero-damage flame explosion showed nothing on PC)
    local fx, fy, fz = x - vx / hs * back, y - vy / hs * back, z - (if ent == ped then 0.9 else 0.5)
    local ok = pcall(vise.native.call, "FIRE::START_SCRIPT_FIRE", "v3,f32,u64,f32,i32->i32", fx, fy, fz, 25.0, 0, 1.0, 0)
    if ok then
        st.trail = st.trail or {}
        table.insert(st.trail, { x = fx, y = fy, z = fz, at = now() })
    end
    trail_out(false)
end

----------------------------------------------------------------------------- body, look, sound

local NOISE = { nil, 0.0, 0.25, 0.5, 0.75 } -- Off, Silent, 25 %, 50 %, 75 %

local function apply_noise(force: boolean)
    local idx = C.val(rows.noise, 1)
    local m = NOISE[idx]
    local pid = C.player_idx()
    if m == nil then
        if force then
            pcall(vise.native.call, "PLAYER::SET_PLAYER_NOISE_MULTIPLIER", "i32,f32->", pid, 1.0)
            pcall(vise.native.call, "PLAYER::_RESET_SNEAK_NOISE_MULTIPLIERS", "i32->", pid)
        end
        return
    end
    pcall(vise.native.call, "PLAYER::SET_PLAYER_NOISE_MULTIPLIER", "i32,f32->", pid, m)
    pcall(vise.native.call, "PLAYER::_SET_SNEAK_NOISE_MULTIPLIERS", "i32,f32,f32->", pid, m, m)
end

local function apply_stance(ped: string, idx: number)
    if idx == 2 then
        pcall(vise.native.call, "TASK::TASK_SET_CROUCH_MOVEMENT", "h,i32,b->", ped, 0, true)
    elseif idx == 3 then
        pcall(vise.native.call, "PED::SET_PED_USING_ACTION_MODE", "h,b,i32->", ped, true, -1)
    end
end

local function clear_stance(ped: string, idx: number)
    if idx == 2 then
        pcall(vise.native.call, "TASK::TASK_SET_CROUCH_MOVEMENT", "h,i32,b->", ped, 0, false)
    elseif idx == 3 then
        pcall(vise.native.call, "PED::SET_PED_USING_ACTION_MODE", "h,b,i32->", ped, false, -1)
    end
end

local function keep_model_tick()
    local ped = L.ped()
    if ped == nil then
        return
    end
    local ma = if type(L.shared) == "table" then L.shared.model_anim else nil
    if not every("keepmodel", 0.5) then
        return
    end
    -- alive again after a death: a new ped (respawn) or the same one revived, so this does not
    -- wait for L.ped_changed (true for one tick only, and never when the handle is kept)
    if st.km_dead and st.km_model ~= nil then
        if C.is_dead(ped) then
            return
        end
        local want = st.km_model
        st.km_dead = false
        if C.model_of(ped) ~= want and type(ma) == "table" and type(ma.change_model) == "function" then
            L.log("keep model after death: putting the model back")
            L.run("Keep model after death", function(m)
                -- the respawn fade / switch first (change_model refuses during them), at most 20 s
                for _ = 1, 80 do
                    local okf, faded = pcall(vise.native.call, "CAMERA::IS_SCREEN_FADED_OUT", "->b")
                    local oks, switching = pcall(vise.native.call, "STREAMING::IS_PLAYER_SWITCH_IN_PROGRESS", "->b")
                    if not (okf and faded == true) and not (oks and switching == true) then
                        break
                    end
                    L.wait(250)
                end
                L.wait(1500)
                ma.change_model(m)
            end, want)
        end
        return
    end
    if C.is_dead(ped) then
        st.km_dead = st.km_model ~= nil
        return
    end
    local swapped = type(ma) == "table" and type(ma.is_swapped) == "function" and ma.is_swapped()
    st.km_model = if swapped then C.model_of(ped) else nil
end

----------------------------------------------------------------------------- page builders

local function build_abilities()
    local page = L.page("self_abilities", "Abilities")

    rows.superman = page:toggle({
        label = "Superman (R1 up, L1 down, L3 fast)",
        help = "Fly like Superman (menu closed): left stick (W/A/S/D) along the camera, R1 up / L1 down (E / Q), L3 (Shift) faster.",
        on_enable = function(_row)
            if C.on(rows.jetpack) then
                L.set(rows.jetpack, false)
            end
        end,
        on_tick = function(dt, _row)
            flight_tick(dt, "superman")
        end,
        on_disable = function(_row)
            if st.flying ~= nil and st.flying.kind == "superman" then
                flight_end(L.ped())
            end
        end,
    })

    rows.freeze_pos = page:toggle({
        label = "Freeze position",
        help = "Freezes you in place.",
        on_enable = function(_row)
            local ped = L.ped()
            if ped ~= nil then
                C.freeze(ped, true)
                st.frozen = ped
            end
        end,
        on_tick = function(_dt, _row)
            if L.ped_changed() then
                local ped = L.ped()
                -- never your hidden character after a possess: unfrozen without collision it falls through the map
                if st.frozen ~= nil and st.frozen ~= ped and L.exists(st.frozen) and not C.hidden_orig(st.frozen) then
                    C.freeze(st.frozen, false)
                end
                if ped ~= nil then
                    C.freeze(ped, true)
                    st.frozen = ped
                end
            end
        end,
        on_disable = function(_row)
            local p = st.frozen
            st.frozen = nil
            if p ~= nil and L.exists(p) and not C.hidden_orig(p) then
                C.freeze(p, false)
            end
        end,
    })

    rows.fast_swim = page:list({
        label = "Fast swim",
        items = { "Off", "x2", "x3", "x4" },
        default = 1,
        help = "Swim speed multiplier.",
    })

    page:action({
        label = "Ragdoll now",
        help = "Knocks you into ragdoll once.",
        on_select = function(_row)
            local ped = L.ped()
            if ped == nil or C.in_vehicle(ped) then
                C.notice("Not possible right now")
                return
            end
            C.let_go(ped)
            pcall(vise.native.call, "TASK::TASK_KNOCKED_OUT", "h,i32,b->", ped, 0, false)
            local fx, fy = L.forward(ped)
            if fx ~= nil then
                C.set_velocity(ped, fx * 3, fy * 3, 2)
            end
            L.wait(2500)
            local cur = L.ped()
            if cur ~= nil and not C.is_dead(cur) then
                pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", cur, false)
                if C.no_ragdoll_on() or st.flying ~= nil then
                    C.hold_up(cur)
                end
            end
        end,
    })

    local function belt(ped: string, on: boolean)
        -- PCF_DisableExitThroughWindscreen (6): true = seatbelt on (VISE Menu natives.hpp)
        pcall(vise.native.call, "PED::SET_PED_CONFIG_FLAG", "h,i32,b->", ped, 6, on)
        pcall(vise.native.call, "PED::SET_PED_CAN_BE_KNOCKED_OFF_VEHICLE", "h,i32->", ped, if on then 1 else 0)
    end

    rows.seatbelt = page:toggle({
        label = "Seatbelt",
        help = "You are never thrown out of a vehicle in a crash (or knocked off a bike).",
        on_enable = function(_row)
            local ped = L.ped()
            if ped ~= nil then
                belt(ped, true)
            end
        end,
        on_tick = function(_dt, _row)
            if L.ped_changed() or every("seatbelt", 2.0) then
                local ped = L.ped()
                if ped ~= nil then
                    belt(ped, true)
                end
            end
        end,
        on_disable = function(_row)
            for _, p in ipairs(C.peds_to_reset()) do
                belt(p, false)
            end
        end,
    })

    rows.burn = page:toggle({
        label = "Burn mode (fire-proof)",
        help = "You burn without taking fire damage.",
        on_enable = function(_row)
            C.want_proofs("burn", C.PROOF_FIRE)
        end,
        on_tick = function(_dt, _row)
            local ped = L.ped()
            if ped == nil then
                return
            end
            if not C.on(rows.ghost) then
                local v = L.vehicle(ped)
                body_fx_tick(v or ped, v ~= nil)
            end
            if (L.ped_changed() or every("burn.keep", 1.0)) and not C.in_vehicle(ped) then
                keep_burning(ped)
            end
        end,
        on_disable = function(_row)
            stop_burning()
            C.want_proofs("burn", 0)
        end,
    })

    page:submenu("Walk on water / air, flight", "self_walk_flight")
    page:submenu("Body, look, sound", "self_body_look")

    page:separator("Powers")

    rows.ghost = page:toggle({
        label = "Ghost rider",
        help = "You burn without harm and leave a fire trail behind you (on foot and in vehicles).",
        on_enable = function(_row)
            C.want_proofs("ghost", C.PROOF_FIRE)
        end,
        on_tick = function(_dt, _row)
            local ped = L.ped()
            if ped == nil then
                return
            end
            local v = L.vehicle(ped)
            body_fx_tick(v or ped, v ~= nil)
            if (L.ped_changed() or every("ghost.fire", 1.0)) and v == nil then
                keep_burning(ped)
            end
            ghost_trail()
        end,
        on_disable = function(_row)
            stop_burning()
            C.want_proofs("ghost", 0)
        end,
    })

    rows.explode = page:list({
        label = "Explode myself (deadly)",
        items = EXPLODE_ITEMS,
        default = 1,
        help = "Press: sets off the chosen explosion where you stand (deadly unless God mode is on).",
        on_select = function(idx, _item, _row)
            if idx <= 1 then
                L.menu_notice("Pick an explosion first", 2)
                return
            end
            local ped = L.ped()
            if ped == nil then
                C.notice("Not possible right now")
                return
            end
            local x, y, z = C.coords(ped)
            if x == nil then
                return
            end
            local tag = EXPLODE_TAGS[idx - 1] or 0
            C.explode(x, y, z, tag, 1.0, true, false, 1.0)
            L.log(string.format("explode myself: tag %d", tag))
        end,
    })

    rows.hulk = page:toggle({
        label = "Hulk: god, jump, punch",
        help = "God mode, super jump and super punch (people you hit fly away).",
        on_enable = function(_row)
            C.hold_invincible("hulk", true)
            local ped = L.ped()
            if ped ~= nil then
                C.set_invincible(ped, true)
            end
        end,
        on_tick = function(dt, _row)
            local ped = L.ped()
            if ped == nil then
                return
            end
            if L.ped_changed() or every("hulk.god", 1.0) then
                C.set_invincible(ped, true)
                C.top_up_health(ped)
            end
            if not C.on(rows.super_jump) and M.jump_tick ~= nil then
                M.jump_tick(dt, 6)
            end
            hulk_punch_tick()
        end,
        on_disable = function(_row)
            C.hold_invincible("hulk", false)
            if not C.on(rows.super_jump) and M.jump_end ~= nil then
                M.jump_end()
            end
            C.release_invincible(L.ped())
        end,
    })

    rows.aura = page:list({
        label = "Light aura",
        items = { "Off", "White", "Red", "Blue", "Green", "Rainbow", "Strobe", "Police" },
        default = 1,
        help = "A coloured light around you.",
    })

    rows.aura_range = page:slider({
        label = "Aura range m",
        min = 1,
        max = 30,
        step = 1,
        default = 6,
        help = "Radius of the light aura.",
    })
end

local function build_walk_flight()
    local page = L.page("self_walk_flight", "Walk on water / air, flight")

    rows.walk_on = page:list({
        label = "Walk on",
        items = { "Off", "Water", "Air (R1 up, L1 down)" },
        default = 1,
        help = "Walk on the water surface, or on air (R1 / E up, L1 / Q down, menu closed).",
        on_change = function(_idx, _item, _row)
            if walk_mode() == nil then
                walk_end()
            end
        end,
    })

    rows.carpet = page:toggle({
        label = "Magic carpet (air + board)",
        help = "Walk on air standing on a rug (R1 / E up, L1 / Q down).",
        on_enable = function(_row)
            L.run("Magic carpet", carpet_spawn)
        end,
        on_disable = function(_row)
            carpet_remove()
            if walk_mode() == nil then
                walk_end()
            end
        end,
    })

    rows.jetpack = page:toggle({
        label = "Jetpack (Superman keys)",
        help = "Upright jetpack flight with the Superman keys: stick (W/A/S/D) moves, R1 / L1 (E / Q) up and down, L3 (Shift) faster.",
        on_enable = function(_row)
            if C.on(rows.superman) then
                L.set(rows.superman, false)
            end
        end,
        on_tick = function(dt, _row)
            flight_tick(dt, "jetpack")
        end,
        on_disable = function(_row)
            if st.flying ~= nil and st.flying.kind == "jetpack" then
                flight_end(L.ped())
            end
        end,
    })

    page:action({
        label = "Smash (lift, then slam)",
        help = "Lifts you up and slams down, throwing everything around.",
        on_select = function(_row)
            local ped = L.ped()
            if ped == nil or C.in_vehicle(ped) or st.flying ~= nil then
                C.notice("Not possible right now")
                return
            end
            C.hold_invincible("smash", true)
            C.set_invincible(ped, true)
            C.hold_up(ped)
            local vx, vy, _ = C.velocity(ped)
            C.set_velocity(ped, vx * 0.3, vy * 0.3, 22)
            -- up until the top (at most 2.5 s), then down hard until the ground (at most 4 s)
            local t = 0
            L.wait(200)
            while t < 2500 do
                local _, _, vz = C.velocity(ped)
                if vz <= 0 then
                    break
                end
                L.wait(50)
                t += 50
            end
            t = 0
            while t < 4000 and L.exists(ped) do
                C.set_velocity(ped, 0, 0, -45)
                L.wait(0)
                t += 16
                if t > 150 and not C.in_air(ped) then
                    break
                end
            end
            local x, y, z = C.coords(ped)
            if x ~= nil then
                C.explode(x, y, z - 0.9, EXP_AIR, 0.0, true, true, 1.5)
                local friends = C.friends()
                -- your own character, hidden while you possess someone, is never thrown
                local hidden = if st.possess ~= nil then st.possess.orig else nil
                local n = 0
                for _, p in ipairs(C.nearby_peds(ped, 40)) do
                    if n >= 24 then
                        break
                    end
                    if p ~= ped and p ~= hidden and not friends[p] then
                        local px, py, pz = C.coords(p)
                        if px ~= nil then
                            local dx, dy = px - x, py - y
                            local d = math.sqrt(dx * dx + dy * dy)
                            if d < 15 and d > 0.1 and math.abs(pz - z) < 6 then
                                pcall(vise.native.call, "TASK::TASK_KNOCKED_OUT", "h,i32,b->", p, 0, false)
                                C.set_velocity(p, dx / d * 18, dy / d * 18, 8)
                                n += 1
                            end
                        end
                    end
                end
                for _, v in ipairs(C.nearby_vehicles(ped, 32)) do
                    if n >= 40 then
                        break
                    end
                    local px, py, pz = C.coords(v)
                    if px ~= nil then
                        local dx, dy = px - x, py - y
                        local d = math.sqrt(dx * dx + dy * dy)
                        if d < 18 and d > 0.1 and math.abs(pz - z) < 6 then
                            C.set_velocity(v, dx / d * 14, dy / d * 14, 10)
                            n += 1
                        end
                    end
                end
                L.log(string.format("smash: %d thrown", n))
            end
            C.hold_invincible("smash", false)
            C.land_protect(ped, 2)
            C.maybe_let_go(ped)
        end,
    })

    rows.psycho = page:toggle({
        label = "Psychokinesis (cars float round me)",
        help = "Up to 8 cars within 40 m float in a ring around you.",
        on_tick = function(_dt, _row)
            float_tick()
        end,
        on_disable = function(_row)
            float_release(false)
            st.float_pause = nil
        end,
    })

    page:action({
        label = "Throw the floating cars",
        instant = true,
        help = "Throws the floating cars where you look (Psychokinesis picks new ones after 3 s).",
        on_select = function(_row)
            local n = float_release(true)
            if n == 0 then
                L.menu_notice("No floating cars (turn on Psychokinesis)", 3)
                return
            end
            st.float_pause = now() + 3
            L.notify(string.format("%d car%s thrown", n, if n == 1 then "" else "s"))
        end,
    })

    rows.sink = page:toggle({
        label = "Sink in water (infinite breath)",
        help = "In water you sink to the bottom, with infinite breath.",
        on_enable = function(_row)
            C.hold_breath("sink", true)
        end,
        on_tick = function(_dt, _row)
            local ped = L.ped()
            if ped == nil or not C.in_water(ped) or st.flying ~= nil or st.walk_on ~= nil then
                return
            end
            local vx, vy, vz = C.velocity(ped)
            if vz > -2.5 then
                C.set_velocity(ped, vx * 0.6, vy * 0.6, -2.5)
            end
        end,
        on_disable = function(_row)
            C.hold_breath("sink", false)
        end,
    })
end

local function build_body_look()
    local page = L.page("self_body_look", "Body, look, sound")

    rows.flash = page:toggle({
        label = "Flash invisibility",
        help = "You blink visible / invisible.",
        on_tick = function(_dt, _row)
            if not every("flash", 0.25) then
                return
            end
            local ped = L.ped()
            if ped == nil then
                return
            end
            st.flash_vis = not st.flash_vis
            C.visible(ped, st.flash_vis == true)
        end,
        on_disable = function(_row)
            st.flash_vis = nil
            local ped = L.ped()
            if ped ~= nil then
                C.visible(ped, true)
                if type(M.reapply_invisible) == "function" then
                    M.reapply_invisible()
                end
            end
        end,
    })

    rows.stance = page:list({
        label = "Stance",
        items = { "Off", "Crouch", "Action mode" },
        default = 1,
        help = "Movement stance: off, crouch, action mode.",
        on_change = function(idx, _item, _row)
            local ped = L.ped()
            if ped == nil then
                return
            end
            local was = st.stance_applied or 1
            if was ~= idx then
                clear_stance(ped, was)
            end
            st.stance_applied = idx
            apply_stance(ped, idx)
        end,
    })

    rows.thin = page:toggle({
        label = "Thin body (squeeze through gaps)",
        help = "A thinner collision capsule: you squeeze through gaps.",
        on_tick = function(_dt, _row)
            local ped = L.ped()
            if ped ~= nil and C.on_foot(ped) then
                -- per-frame override (cleared by the game the frame it is not set)
                pcall(vise.native.call, "PED::SET_PED_CAPSULE", "h,f32,b->", ped, 0.001, false)
            end
        end,
    })

    rows.mute_pain = page:toggle({
        label = "Mute pain sounds",
        help = "Your character makes no pain sounds.",
        on_enable = function(_row)
            local ped = L.ped()
            if ped ~= nil then
                pcall(vise.native.call, "AUDIO::DISABLE_PED_PAIN_AUDIO", "h,b->", ped, true)
            end
        end,
        on_tick = function(_dt, _row)
            if L.ped_changed() or every("pain", 3.0) then
                local ped = L.ped()
                if ped ~= nil then
                    pcall(vise.native.call, "AUDIO::DISABLE_PED_PAIN_AUDIO", "h,b->", ped, true)
                end
            end
        end,
        on_disable = function(_row)
            for _, p in ipairs(C.peds_to_reset()) do
                pcall(vise.native.call, "AUDIO::DISABLE_PED_PAIN_AUDIO", "h,b->", p, false)
            end
        end,
    })

    rows.noise = page:list({
        label = "Noise (?)",
        items = { "Off", "Silent", "25 %", "50 %", "75 %" },
        default = 1,
        help = "How much noise you make for the AI's hearing (Off = the game's own).",
        on_change = function(_idx, _item, _row)
            apply_noise(true)
        end,
    })

    rows.keep_model = page:toggle({
        label = "Keep model after death",
        help = "A model you changed to (Player Model Menu) comes back after you die and respawn.",
        on_tick = function(_dt, _row)
            keep_model_tick()
        end,
        on_disable = function(_row)
            st.km_model = nil
            st.km_dead = false
        end,
    })

    rows.damage_pack = page:slider({
        label = "Damage pack #",
        min = 0,
        max = 1066,
        step = 1,
        default = 0,
        fast_step = 25,
        help = "Blood / damage decal pack (0-1066). PC picks from the pack names it knows.",
    })

    page:action({
        label = "Apply damage pack",
        instant = true,
        help = "Applies the chosen damage pack to you.",
        on_select = function(_row)
            local ped = L.ped()
            if ped == nil then
                C.notice("Not possible right now")
                return
            end
            local n = C.val(rows.damage_pack, 0)
            local name = DAMAGE_PACKS[(n % #DAMAGE_PACKS) + 1]
            pcall(vise.native.call, "PED::APPLY_PED_DAMAGE_PACK", "h,u32,f32,f32->", ped, vise.joaat(string.lower(name)), 0.0, 1.0)
            L.log(string.format("damage pack %d: %s", n, name))
            L.notify(string.format("Damage pack %d applied", n))
        end,
    })

    page:action({
        label = "Clear blood",
        instant = true,
        help = "Removes blood and damage decals.",
        on_select = function(_row)
            local ped = L.ped()
            if ped == nil then
                C.notice("Not possible right now")
                return
            end
            pcall(vise.native.call, "PED::CLEAR_PED_BLOOD_DAMAGE", "h->", ped)
            for zone = 0, 5 do
                pcall(vise.native.call, "PED::CLEAR_PED_BLOOD_DAMAGE_BY_ZONE", "h,i32->", ped, zone)
            end
            L.notify("Blood cleared")
        end,
    })
end

----------------------------------------------------------------------------- module API

function M.build(Lapi: any)
    L = Lapi
    build_abilities()
    build_walk_flight()
    build_body_look()
end

function M.hulk_on(): boolean
    return C.on(rows.hulk)
end

-- set by self_possess (Invisible toggle) so Flash invisibility can hand the look back
M.reapply_invisible = nil :: any

function M.tick(dt: number)
    swim_tick(dt)
    aura_tick()
    walk_tick(dt)
    local idx = C.val(rows.stance, 1)
    -- crouch is set once per ped (a repeated request would restart its enter animation);
    -- action mode is refreshed every 3 s because the game drops it after combat
    if idx > 1 and (L.ped_changed() or (idx == 3 and every("stance", 3.0))) then
        local ped = L.ped()
        if ped ~= nil then
            apply_stance(ped, idx)
        end
    end
    if C.val(rows.noise, 1) > 1 and (L.ped_changed() or every("noise", 0.5)) then
        apply_noise(false)
    end
end

function M.disable_all()
    for _, r in ipairs({ rows.fast_swim, rows.walk_on, rows.aura, rows.stance, rows.noise, rows.explode }) do
        if r ~= nil and r.value ~= 1 then
            L.set(r, 1)
        end
    end
end

function M.unload(_reason: string)
    local ped = L.ped()
    if st.flying ~= nil then
        local f = st.flying
        st.flying = nil
        C.hold_invincible("flight", false)
        if L.exists(f.ped) then
            C.gravity(f.ped, true)
        end
    end
    if st.walk_on ~= nil then
        local w = st.walk_on
        st.walk_on = nil
        if L.exists(w.ped) then
            C.gravity(w.ped, true)
            C.maybe_let_go(w.ped)
        end
    end
    st.glide = nil
    float_release(false)
    carpet_remove()
    body_fx_stop()
    trail_out(true)
    if ped ~= nil then
        local idx = st.stance_applied or 1
        if idx > 1 then
            clear_stance(ped, idx)
        end
        if C.val(rows.noise, 1) > 1 then
            pcall(vise.native.call, "PLAYER::SET_PLAYER_NOISE_MULTIPLIER", "i32,f32->", C.player_idx(), 1.0)
            pcall(vise.native.call, "PLAYER::_RESET_SNEAK_NOISE_MULTIPLIERS", "i32->", C.player_idx())
        end
    end
end

return M
