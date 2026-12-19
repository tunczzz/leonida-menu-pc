-- Leonida Menu (PC) - section "self" (v0.7 pages): Self Menu, Health & body, Movement.
-- The other self pages live in helper modules required from here (each under 200 KB):
--   self_core.luau       shared state and helpers
--   self_abilities.luau  Abilities, Walk on water / air, flight, Body, look, sound
--   self_possess.luau    Stealth & invisibility, Possess, clone, forcefield
--   self_stats.luau      Stats Menu, Lucia, Jason, Wanted Level Menu
--   self_cons.luau       Consumables Menu, Food, Drinks, Medical & armor, Other
--
-- Row labels, order, defaults, ranges, config keys and icon hashes follow
-- docs/v07/spec_v07.json (PS5 pages 0x31 self, 0xcd self_health, 0xce self_movement ...).
-- What each row does on PC, and what is approximated, is in docs/sections_v07/self.md.
-- Rows with a v0.7 row icon carry it as `icon_hash` (the 32-bit hash of the PS5 image);
-- the engine draws only `icon` (a text glyph), so the integrator maps hashes to glyphs.
--
-- Native sources (1.0.2.1, every call written literally so validate-luau-scripts.py checks it):
--   * VISE 0.9.0 scripts and the VISE Menu source (letilav0/VISE plugins/vise-menu:
--     natives.hpp cell counts and ped config flags, explosion_catalog.hpp, trainer.cpp,
--     training_levels.hpp, protagonist_stats.hpp, vise_game.hpp class Law / Fire).
--   * Kerosene (ACDevkit/Kerosene, MIT): src/player.cpp (heal / vitals, no ragdoll flags,
--     wanted cap and clear, run boost, super jump push), src/game.cpp, src/noclip.cpp,
--     src/items.cpp, natives.h (argument types). Logic adapted, see docs/CREDITS.md.
--   * The PS5 v0.7 menu image (tmp/v07/menu07.elf): explosion table of "Explode myself"
--     (u8 table at file offset 0x1508d2, stride 2), consumable item hashes.
-- Rules: no natives in init or at module level; never a native that saves the game.

local C = require("leonida/sections/self_core")
local AB = require("leonida/sections/self_abilities")
local PO = require("leonida/sections/self_possess")
local STS = require("leonida/sections/self_stats")
local CO = require("leonida/sections/self_cons")

local S = {}

local L: any = nil
local st = C.st
local rows = C.rows

local every, clamp, now = C.every, C.clamp, C.now

----------------------------------------------------------------------------- first person (script camera)

local function fp_destroy()
    local cam = st.fp_cam
    st.fp_cam = nil
    if cam ~= nil then
        pcall(vise.native.call, "CAMERA::RENDER_SCRIPT_CAMS", "b,b,i32,b,b,i32->", false, true, 200, true, false, 0)
        local ok_ex, exists = pcall(vise.native.call, "CAMERA::DOES_CAM_EXIST", "i32->b", cam)
        if ok_ex and exists then
            pcall(vise.native.call, "CAMERA::SET_CAM_ACTIVE", "i32,b->", cam, false)
            pcall(vise.native.call, "CAMERA::DESTROY_CAM", "i32,b->", cam, false)
        end
    end
end

local function fp_eye(ped: string): (number?, number?, number?)
    local ok, x, y, z = pcall(vise.native.call, "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", ped, 0.0, 0.2, 0.66)
    if ok and type(x) == "number" then
        return x, y, z
    end
    return nil, nil, nil
end

local function fp_update(ped: string)
    if C.in_vehicle(ped) then
        if st.fp_cam ~= nil then
            fp_destroy()
        end
        return
    end
    local okr, rx, ry, rz = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", C.ROT_ORDER_ZYX)
    if not okr or type(rx) ~= "number" then
        return
    end
    local x, y, z = fp_eye(ped)
    if x == nil then
        return
    end
    if st.fp_cam == nil then
        if st.fp_retry_at ~= nil and now() < st.fp_retry_at then
            return
        end
        st.fp_retry_at = nil
        local okf, fov = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_FOV", "->f32")
        local f = if okf and type(fov) == "number" and fov >= 20 and fov <= 110 then fov else 60.0
        local okc, cam = pcall(
            vise.native.call,
            "CAMERA::CREATE_CAMERA_WITH_PARAMS",
            "u32,v3,v3,f32,b,i32->i32",
            vise.joaat("DEFAULT_SCRIPTED_CAMERA"),
            x,
            y,
            z,
            rx,
            ry,
            rz,
            f,
            true,
            C.ROT_ORDER_ZYX
        )
        if not okc or type(cam) ~= "number" or cam == 0 then
            L.log_once("self.fp", "first person: camera could not be created")
            st.fp_retry_at = now() + 5
            return
        end
        st.fp_cam = cam
        pcall(vise.native.call, "CAMERA::SET_CAM_ACTIVE", "i32,b->", cam, true)
        pcall(vise.native.call, "CAMERA::RENDER_SCRIPT_CAMS", "b,b,i32,b,b,i32->", true, true, 200, true, false, 0)
        L.log("first person on (script camera)")
        return
    end
    local cam = st.fp_cam
    if every("fp.exists", 1.0) then
        local ok_ex, exists = pcall(vise.native.call, "CAMERA::DOES_CAM_EXIST", "i32->b", cam)
        if ok_ex and exists ~= true then
            st.fp_cam = nil
            st.fp_retry_at = now() + 5
            L.log("first person: camera was gone, new one in 5 s")
            return
        end
    end
    pcall(vise.native.call, "CAMERA::SET_CAM_COORD", "i32,v3,b->", cam, x, y, z, false)
    pcall(vise.native.call, "CAMERA::SET_CAM_ROT", "i32,v3,i32,b->", cam, rx, ry, rz, C.ROT_ORDER_ZYX, false)
end

----------------------------------------------------------------------------- super jump

local PUSH_P, PUSH_I, PUSH_MAX = 0.8, 2.0, 20.0
local LIFT_TIME = 0.12

local function jump_end()
    local j = st.jump
    st.jump = nil
    if j == nil then
        return
    end
    if L.exists(j.ped) then
        C.release_invincible(j.ped)
        C.maybe_let_go(j.ped)
    end
end

-- Super jump, and the Hulk's jump (level from AB.hulk_jump_level when Hulk is on).
local function jump_tick(dt: number, level: number)
    local ped = L.ped()
    if ped == nil then
        return
    end
    dt = clamp(dt, 0, 0.1)
    local j = st.jump
    if j ~= nil and j.ped ~= ped then
        jump_end()
        j = nil
    end
    if j == nil then
        local okj, jumping = pcall(vise.native.call, "PED::IS_PED_JUMPING", "h->b", ped)
        if not okj or jumping ~= true or st.noclip ~= nil or st.flying ~= nil then
            return
        end
        if not C.on_foot(ped) then
            return
        end
        local _, _, z = C.coords(ped)
        j = { ped = ped, lifted = false, in_air = 0, flight = 0, iz = 0, up = 0, top = z or 0, landed = 0, touched = false }
        st.jump = j
        C.set_invincible(ped, true)
        C.hold_up(ped)
    end
    local in_air = C.in_air(ped)
    if not j.lifted then
        if not in_air then
            local _, still = pcall(vise.native.call, "PED::IS_PED_JUMPING", "h->b", ped)
            j.ground = (j.ground or 0) + dt
            if still ~= true or j.ground > 1.0 then
                jump_end()
            end
            return
        end
        j.in_air += dt
        local height = level * 3.0
        local up = math.sqrt(2 * C.GRAVITY * height)
        local vx, vy, vz = C.velocity(ped)
        if vz < up then
            -- v0.7: the jump carries you forward through the flight for a longer arc
            local hs = math.sqrt(vx * vx + vy * vy)
            local carry = if hs > 1 then math.min(1 + level * 0.12, 2.2) else 1
            C.set_velocity(ped, vx * carry, vy * carry, up)
        end
        if j.in_air >= LIFT_TIME then
            j.lifted = true
            j.up = up
            j.flight = 0
        end
        return
    end
    local _, _, z = C.coords(ped)
    if in_air and not j.touched then
        j.flight += dt
        if z ~= nil and z > j.top then
            j.top = z
        end
        local _, _, vz = C.velocity(ped)
        local ez = if vz < -15 then 0 else (j.up - C.GRAVITY * j.flight) - vz
        j.iz = clamp(j.iz + ez * dt, -PUSH_MAX, PUSH_MAX)
        local fz = clamp(PUSH_P * ez + PUSH_I * j.iz, -PUSH_MAX, PUSH_MAX)
        C.push_world(ped, 0, 0, fz)
        if j.flight > 12 then
            jump_end()
        end
        return
    end
    j.touched = true
    j.landed += dt
    if j.landed < dt * 1.5 and z ~= nil and j.top - z >= 3.5 then
        pcall(vise.native.call, "TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", ped, false, false)
        C.set_velocity(ped, 0, 0, 0)
    end
    if j.landed >= 1.0 then
        jump_end()
    end
end

----------------------------------------------------------------------------- super run

local RUN_MULT = { 2, 3, 4, 5 }

local function run_reset(ped: string?)
    st.run = nil
    if ped ~= nil then
        pcall(vise.native.call, "PED::SET_PED_MOVE_RATE_OVERRIDE", "h,f32->", ped, 1.0)
        pcall(vise.native.call, "PED::_CLEAR_PED_MOVE_RATE_OVERRIDE", "h->", ped)
    end
end

-- Kerosene src/player.cpp runBoost (PI controller on a push along the way you move).
local function run_tick(dt: number)
    local ped = L.ped()
    if ped == nil then
        return
    end
    dt = clamp(dt, 0, 0.1)
    local r = st.run
    if r == nil or r.ped ~= ped then
        r = { ped = ped, integ = 0, ramp = 0 }
        st.run = r
    end
    local mult = RUN_MULT[C.val(rows.run_speed, 2)] or 3
    pcall(vise.native.call, "PED::SET_PED_MOVE_RATE_OVERRIDE", "h,f32->", ped, 1.15)
    if st.noclip ~= nil or st.jump ~= nil or st.flying ~= nil then
        r.integ, r.ramp = 0, 0
        return
    end
    if not C.on_foot(ped) or C.in_air(ped) then
        r.integ, r.ramp = 0, 0
        return
    end
    local vx, vy, _ = C.velocity(ped)
    local hs = math.sqrt(vx * vx + vy * vy)
    local base = 0
    local oks, sprint = pcall(vise.native.call, "TASK::IS_PED_SPRINTING", "h->b", ped)
    if oks and sprint == true then
        base = 7.0
    else
        local okr, running = pcall(vise.native.call, "TASK::IS_PED_RUNNING", "h->b", ped)
        if okr and running == true then
            base = 4.5
        else
            local okw, walking = pcall(vise.native.call, "TASK::IS_PED_WALKING", "h->b", ped)
            if okw and walking == true then
                base = 1.6
            end
        end
    end
    if base <= 0 or hs < 0.5 * base then
        r.integ, r.ramp = 0, 0
        return
    end
    local target = base * mult
    local per_unit, max_force = 0.8, 70.0
    local ff = (target - base) / per_unit
    r.integ = clamp(r.integ + 2.5 * (target - hs) * dt / per_unit, -ff, max_force)
    r.ramp = math.min(1, r.ramp + dt / 0.3)
    local force = clamp((ff + r.integ) * r.ramp, 0, max_force)
    if force <= 0 then
        return
    end
    C.push_world(ped, vx / hs * force, vy / hs * force, 0)
end

----------------------------------------------------------------------------- slow motion

local SLOWMO = { 1.0, 0.75, 0.5, 0.25 }

local function apply_slowmo()
    local scale = SLOWMO[C.val(rows.slowmo, 1)] or 1.0
    pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", scale)
    st.slowmo_applied = scale
end

----------------------------------------------------------------------------- no clip

local NOCLIP_SPEED = { 3.0, 10.0, 25.0, 60.0, 150.0 }

local function noclip_release(n: any)
    if n == nil or not L.exists(n.ent) then
        return
    end
    if n.ent == n.ped and C.hidden_orig(n.ped) then
        return -- you possessed someone during no clip: your hidden character stays as Possess left it
    end
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", n.ent, true, true, false)
    -- Freeze position keeps you frozen
    if not (C.on(rows.freeze_pos) and n.ent == st.frozen) then
        C.freeze(n.ent, false)
    end
    C.set_velocity(n.ent, 0, 0, 0)
    -- the vehicle is handed back unless Vehicle Menu > Protection > God mode holds it
    if n.ent ~= n.ped and L.exists(n.ent) then
        local vgod = C.find_row("veh_protection", "God mode", "toggle")
        if not C.on(vgod) then
            pcall(vise.native.call, "ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", n.ent, false)
        end
    end
    -- keep protecting for a moment so the drop to the ground does not hurt (Kerosene g_landUntil)
    C.land_protect(n.ped, 3)
end

local function noclip_grab(ped: string)
    local veh = L.vehicle(ped)
    local ent = veh or ped
    local x, y, z = C.coords(ent)
    if x == nil then
        return nil
    end
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", ent, false, false, false)
    C.freeze(ent, true)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", ent, true)
    if ent ~= ped then
        pcall(vise.native.call, "ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", ped, true)
    end
    return { ped = ped, ent = ent, x = x, y = y, z = z, lx = x, ly = y, lz = z }
end

local function noclip_tick(dt: number)
    local ped = L.ped()
    if ped == nil then
        return
    end
    dt = clamp(dt, 0, 0.1)
    local n = st.noclip
    local veh = L.vehicle(ped)
    local want_ent = veh or ped
    if n == nil or n.ped ~= ped or n.ent ~= want_ent or not L.exists(n.ent) then
        noclip_release(n)
        n = noclip_grab(ped)
        st.noclip = n
        if n == nil then
            return
        end
    end
    local ax, ay, az = C.coords(n.ent)
    if ax ~= nil then
        local dx, dy, dz = ax - n.lx, ay - n.ly, az - n.lz
        if dx * dx + dy * dy + dz * dz > 9 then
            n.x, n.y, n.z = ax, ay, az
        end
    end
    local pitch, yaw = C.cam_rot()
    local fwd, side, up, fast = 0, 0, 0, false
    if not C.typing() then
        -- the menu stays usable: no clip reads its keys even while the menu is open (as before)
        local kw, ks, ka, kd = C.key_down("W"), C.key_down("S"), C.key_down("A"), C.key_down("D")
        local ke, kq, kshift = C.key_down("E"), C.key_down("Q"), C.key_down("SHIFT")
        if kw or ks or ka or kd or ke or kq or kshift then
            fwd = (if kw then 1 else 0) - (if ks then 1 else 0)
            side = (if kd then 1 else 0) - (if ka then 1 else 0)
            up = (if ke then 1 else 0) - (if kq then 1 else 0)
            fast = kshift
        else
            local ly, lx = C.pad_axis("LY"), C.pad_axis("LX")
            fwd = if math.abs(ly) > 0.15 then ly else 0
            side = if math.abs(lx) > 0.15 then lx else 0
            up = (if C.pad_down("RB") then 1 else 0) - (if C.pad_down("LB") then 1 else 0)
            fast = C.pad_down("LS")
        end
    end
    fwd, side, up = clamp(fwd, -1, 1), clamp(side, -1, 1), clamp(up, -1, 1)
    local speed = NOCLIP_SPEED[C.val(rows.noclip_speed, 2)] or 10
    if fast then
        speed *= 3
    end
    local v = speed * dt
    local cp = math.cos(pitch)
    local fx, fy, fz = -math.sin(yaw) * cp, math.cos(yaw) * cp, math.sin(pitch)
    local sx, sy = math.cos(yaw), math.sin(yaw)
    n.x += (fx * fwd + sx * side) * v
    n.y += (fy * fwd + sy * side) * v
    n.z += (fz * fwd + up) * v
    if every("noclip.keep", 0.5) then
        pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", n.ent, false, false, false)
        C.freeze(n.ent, true)
        pcall(vise.native.call, "STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", n.x, n.y, n.z)
    end
    C.teleport(n.ent, n.x, n.y, n.z)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", n.ent, yaw)
    n.lx, n.ly, n.lz = n.x, n.y, n.z
    local bx, by, bz = C.coords(n.ent)
    if bx ~= nil then
        n.lx, n.ly, n.lz = bx, by, bz
    end
end

----------------------------------------------------------------------------- walk through walls

local function walls_off(ped: string?)
    st.walls_gap, st.walls_target = nil, nil
    if ped == nil or not L.exists(ped) or C.hidden_orig(ped) then
        return
    end
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", ped, true, true, false)
    if st.flying == nil and st.walk_on == nil then
        C.gravity(ped, true)
    end
end

-- Collision off, gravity off, and the height follows the ground under you (PS5: "stays on the
-- ground"): the gap between your position and the ground is measured when it starts, then the
-- ground is probed every 0.1 s from just above you, so floors behind a wall, slopes and stairs
-- are followed. Where no ground is found (collision not loaded) the height is held.
local function walls_tick()
    local ped = L.ped()
    if ped == nil or st.noclip ~= nil then
        return
    end
    if st.walls ~= nil and st.walls ~= ped then
        walls_off(st.walls)
        st.walls = nil
    end
    if C.in_vehicle(ped) then
        if st.walls ~= nil then
            walls_off(ped)
            st.walls = nil
        end
        return
    end
    local x, y, z = C.coords(ped)
    if st.walls == nil or every("walls.keep", 0.5) then
        if st.walls == nil and x ~= nil then
            local gz = C.ground_z(x, y, z + 0.5)
            local gap = if gz ~= nil then z - gz else nil
            st.walls_gap = if gap ~= nil and gap > 0.3 and gap < 2.0 then gap else 1.0
        end
        pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", ped, false, true, false)
        C.gravity(ped, false)
        st.walls = ped
    end
    if st.flying ~= nil or st.walk_on ~= nil or st.jump ~= nil or x == nil then
        return
    end
    if every("walls.ground", 0.1) then
        local gz = C.ground_z(x, y, z + 0.6)
        st.walls_target = if gz ~= nil and z - gz < 15 then gz + (st.walls_gap or 1.0) else nil
    end
    local vx, vy, _ = C.velocity(ped)
    local t = st.walls_target
    C.set_velocity(ped, vx, vy, if t ~= nil then clamp((t - z) * 6.0, -6, 6) else 0)
end

----------------------------------------------------------------------------- in the air: multi jump, air dash, wingsuit

local function airborne_ok(ped: string): boolean
    return st.noclip == nil and st.flying == nil and st.walk_on == nil and C.on_foot(ped) and not C.swimming(ped)
end

local function air_end(ped: string?)
    local a = st.air
    st.air = nil
    if a ~= nil and a.used and ped ~= nil and L.exists(ped) then
        C.land_protect(ped, 2)
        C.maybe_let_go(ped)
    end
end

-- Multi jump and Air dash share one airtime record.
local function air_tick()
    local ped = L.ped()
    if ped == nil then
        return
    end
    local extra = C.val(rows.multi_jump, 1) - 1 -- Off 0, Double 1, Triple 2
    local dash = C.on(rows.air_dash)
    if (extra <= 0 and not dash) or not airborne_ok(ped) then
        air_end(ped)
        return
    end
    local up = C.in_air(ped)
    local a = st.air
    if not up then
        if a ~= nil then
            air_end(ped)
        end
        return
    end
    if a == nil or a.ped ~= ped then
        a = { ped = ped, jumps = 0, dash_at = -10, used = false }
        st.air = a
    end
    if L.is_open() or C.typing() then
        return
    end
    -- jump again: Cross (A) / Space
    if extra > 0 and a.jumps < extra and (C.pad_pressed("A") or C.key_pressed("SPACE")) then
        a.jumps += 1
        a.used = true
        C.hold_up(ped)
        local vx, vy, _ = C.velocity(ped)
        C.set_velocity(ped, vx, vy, 9.0)
    end
    -- air dash: Square (X) / V, along the camera
    if dash and now() - a.dash_at > 0.5 and (C.pad_pressed("X") or C.key_pressed("V")) then
        a.dash_at = now()
        a.used = true
        C.hold_up(ped)
        local _, yaw = C.cam_rot()
        local p = C.val(rows.air_dash_power, 15)
        local _, _, vz = C.velocity(ped)
        C.set_velocity(ped, -math.sin(yaw) * p, math.cos(yaw) * p, math.max(vz, 1.5))
    end
end

local function glide_end(ped: string?)
    local g = st.glide
    st.glide = nil
    if g ~= nil and ped ~= nil and L.exists(ped) then
        C.land_protect(ped, 2)
        C.maybe_let_go(ped)
    end
end

local function glide_tick()
    local ped = L.ped()
    if ped == nil then
        return
    end
    if not airborne_ok(ped) or st.jump ~= nil then
        glide_end(ped)
        return
    end
    local okp, chute = pcall(vise.native.call, "PED::GET_PED_PARACHUTE_STATE", "h->i32", ped)
    if okp and type(chute) == "number" and chute >= 1 and chute <= 3 then
        glide_end(ped) -- the parachute is out: the game flies it
        return
    end
    local _, _, vz = C.velocity(ped)
    local okh, hag = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEIGHT_ABOVE_GROUND", "h,b->f32", ped, true)
    local high = okh and C.finite(hag) and hag > 4
    if st.glide == nil then
        if not (C.in_air(ped) and vz < -4 and high) then
            return
        end
        st.glide = { ped = ped }
        C.hold_up(ped)
    end
    if not C.in_air(ped) or not high then
        glide_end(ped)
        return
    end
    local fwd = 0
    if not L.is_open() then
        fwd = C.fly_input()
    end
    local _, yaw = C.cam_rot()
    local speed = 24 + 12 * math.max(fwd, 0)
    C.set_velocity(ped, -math.sin(yaw) * speed, math.cos(yaw) * speed, math.max(vz, -5.0))
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", ped, yaw)
end

----------------------------------------------------------------------------- walk underwater

local function underwater_tick()
    local ped = L.ped()
    if ped == nil or not C.in_water(ped) then
        return
    end
    if C.swimming(ped) and st.flying == nil and st.walk_on == nil then
        -- down to the sea bed and keep going: the collision of the bottom stops the sinking
        local vx, vy, vz = C.velocity(ped)
        if vz > -3 then
            C.set_velocity(ped, vx, vy, -3.0)
        end
    end
    if every("uw.stamina", 0.5) then
        pcall(vise.native.call, "PED::_RESTORE_PED_STAMINA", "h,f32->", ped, 1.0)
    end
end

----------------------------------------------------------------------------- page builders

local function build_self()
    local page = L.page("self", "Self Menu")
    L.main_entry("Self Menu", "self", L.ORDER.self, { icon_hash = "0x30615b8" })

    rows.god = page:toggle({
        label = "God mode",
        key = "godMode",
        help = "You take no damage; health stays full.",
        on_enable = function(_row)
            local ped = L.ped()
            if ped ~= nil then
                C.set_invincible(ped, true)
                C.top_up_health(ped)
            end
        end,
        on_tick = function(_dt, _row)
            local ped = L.ped()
            if ped == nil then
                return
            end
            if L.ped_changed() or every("god.keep", 1.0) then
                C.set_invincible(ped, true)
            end
            if every("god.health", 0.5) then
                C.top_up_health(ped)
            end
        end,
        on_disable = function(_row)
            C.release_invincible(L.ped())
        end,
    })

    page:action({
        label = "Full heal",
        instant = true,
        help = "Health and armour back to full.",
        on_select = function(_row)
            local ped = L.ped()
            if ped == nil then
                C.notice("Not possible right now")
                return
            end
            C.full_heal(ped)
            L.notify("Health refilled")
        end,
    })

    page:action({
        label = "Refill armour",
        instant = true,
        help = "Body armour back to its max (needs a vest on).",
        on_select = function(_row)
            local ped = L.ped()
            if ped == nil then
                C.notice("Not possible right now")
                return
            end
            if C.refill_armour(ped) then
                L.notify("Armour refilled")
            else
                L.notify("No armour to refill (wear a vest first)")
            end
        end,
    })

    rows.first_person = page:toggle({
        label = "First person (on foot)",
        help = "First-person view on foot. Off returns the game's view.",
        on_enable = function(_row)
            st.fp_retry_at = nil
            L.log("first person on (was 0)")
        end,
        on_tick = function(_dt, _row)
            local ped = L.ped()
            if ped ~= nil then
                fp_update(ped)
            end
        end,
        on_disable = function(_row)
            fp_destroy()
        end,
        on_change = function(on, _row)
            C.mirror("vi_patches", "First person", "toggle", on)
        end,
    })

    page:separator("Menus")
    page:submenu("Health & body", "self_health", { icon_hash = "0x4f4d22fa" })
    page:submenu("Consumables Menu", "consumables", { icon_hash = "0x881d1193", help = "Food, drinks, medical and other items." })
    page:submenu("Movement", "self_movement", { icon_hash = "0x670ee0b" })
    page:submenu("Abilities", "self_abilities", { help = "Superman, fast swim, ghost rider, hulk, light aura ..." })
    page:submenu("Stealth & invisibility", "self_stealth", { icon_hash = "0xad5bdf4f" })
    page:submenu("Possess, clone, forcefield", "self_possess", { icon_hash = "0x93613f69" })
end

local WET_HEIGHT = { 0, 0.45, 0.9, 1.35, 1.8 } -- Off, 25, 50, 75, 100 % of the body (metres)

local function apply_wet(ped: string)
    local idx = C.val(rows.wet, 1)
    if idx <= 1 then
        return
    end
    pcall(vise.native.call, "PED::SET_PED_WETNESS_HEIGHT", "h,f32->", ped, WET_HEIGHT[idx] or 0)
    pcall(vise.native.call, "PED::_SET_OUTFIT_WETNESS_LEVEL", "h,f32->", ped, (idx - 1) * 0.25)
end

local function clean_body(ped: string, wet_too: boolean)
    -- VISE Menu clean_character_all
    pcall(vise.native.call, "PED::CLEAR_PED_BLOOD_DAMAGE", "h->", ped)
    pcall(vise.native.call, "PED::CLEAR_PED_ENV_DIRT", "h->", ped)
    pcall(vise.native.call, "PED::_SET_OUTFIT_DIRT_LEVEL", "h,f32->", ped, 0.0)
    if wet_too and C.val(rows.wet, 1) <= 1 then
        pcall(vise.native.call, "PED::CLEAR_PED_WETNESS", "h->", ped)
        pcall(vise.native.call, "PED::_SET_OUTFIT_WETNESS_LEVEL", "h,f32->", ped, 0.0)
        pcall(vise.native.call, "PED::_SET_PED_HAIR_WETNESS", "h,f32->", ped, 0.0)
    end
end

local function build_health()
    local page = L.page("self_health", "Health & body")
    page:separator("Health")

    rows.inf_health = page:toggle({
        label = "Infinite health (ragdoll)",
        key = "infiniteHealth",
        help = "Health is topped up all the time, but you still fall and ragdoll.",
        on_tick = function(_dt, _row)
            -- every tick (v0.7: every frame), two reads and at most one write
            local ped = L.ped()
            if ped ~= nil then
                C.top_up_health(ped)
            end
        end,
    })

    rows.no_ragdoll = page:toggle({
        label = "No ragdoll",
        key = "noRagdoll",
        help = "You can't be knocked over.",
        on_enable = function(_row)
            local ped = L.ped()
            if ped ~= nil then
                C.hold_up(ped)
            end
        end,
        on_tick = function(_dt, _row)
            if L.ped_changed() or every("noragdoll", 1.0) then
                local ped = L.ped()
                if ped ~= nil then
                    C.hold_up(ped)
                end
            end
        end,
        on_disable = function(_row)
            for _, p in ipairs(C.peds_to_reset()) do
                C.maybe_let_go(p)
            end
        end,
    })

    rows.inf_breath = page:toggle({
        label = "Infinite breath",
        key = "infiniteBreath",
        help = "You never drown.",
        on_enable = function(_row)
            C.hold_breath("infinite breath", true)
        end,
        on_disable = function(_row)
            C.hold_breath("infinite breath", false)
        end,
    })

    rows.walk_uw = page:toggle({
        label = "Walk underwater",
        help = "In water you go down to the sea bed and keep going there, with an air supply (never drown).",
        on_enable = function(_row)
            C.hold_breath("walk underwater", true)
        end,
        on_tick = function(_dt, _row)
            underwater_tick()
        end,
        on_disable = function(_row)
            C.hold_breath("walk underwater", false)
        end,
    })

    rows.health_pct = page:slider({
        label = "Health (%)",
        min = 5,
        max = 100,
        step = 5,
        default = 50,
        unit = " %",
        help = "Health used by 'Set health'.",
    })

    page:action({
        label = "Set health",
        instant = true,
        help = "Sets your health to the chosen %.",
        on_select = function(_row)
            local ped = L.ped()
            if ped == nil then
                C.notice("Not possible right now")
                return
            end
            local mx = C.max_health(ped)
            if mx == nil then
                C.notice("Not possible right now")
                return
            end
            local pct = C.val(rows.health_pct, 50)
            C.set_health(ped, math.max(1, math.floor(mx * pct / 100 + 0.5)))
            if C.god_on() or C.on(rows.inf_health) then
                L.notify(string.format("Health set to %d %% (God mode / Infinite health refill it)", pct))
            else
                L.notify(string.format("Health set to %d %%", pct))
            end
        end,
    })

    page:action({
        label = "Suicide",
        instant = true,
        help = "Kills your character.",
        on_select = function(_row)
            local ped = L.ped()
            if ped == nil then
                C.notice("Not possible right now")
                return
            end
            if C.wants_invincible() or C.on(rows.inf_health) then
                L.menu_notice("In use by another feature: turn that off first", 3)
                return
            end
            C.set_invincible(ped, false)
            C.set_health(ped, 0)
            L.log(string.format("suicide: state %d", if C.is_dead(ped) then 1 else 0))
        end,
    })

    page:separator("Stamina")

    rows.inf_stamina = page:toggle({
        label = "Infinite stamina",
        key = "infiniteStamina",
        help = "Sprint and swim stamina never drain.",
        on_enable = function(_row)
            local ped = L.ped()
            if ped ~= nil then
                -- PCF_InfiniteStamina (540) + no depletion (VISE Menu infinite stamina)
                pcall(vise.native.call, "PED::SET_PED_CONFIG_FLAG", "h,i32,b->", ped, 540, true)
                pcall(vise.native.call, "PED::_SET_STAMINA_DEPLETION_MULTIPLIER", "h,f32->", ped, 0.0)
            end
        end,
        on_tick = function(_dt, _row)
            local ped = L.ped()
            if ped == nil then
                return
            end
            if L.ped_changed() then
                pcall(vise.native.call, "PED::SET_PED_CONFIG_FLAG", "h,i32,b->", ped, 540, true)
                pcall(vise.native.call, "PED::_SET_STAMINA_DEPLETION_MULTIPLIER", "h,f32->", ped, 0.0)
            end
            if every("stamina", 0.25) then
                pcall(vise.native.call, "PED::_RESTORE_PED_STAMINA", "h,f32->", ped, 1.0)
            end
        end,
        on_disable = function(_row)
            for _, p in ipairs(C.peds_to_reset()) do
                pcall(vise.native.call, "PED::SET_PED_CONFIG_FLAG", "h,i32,b->", p, 540, false)
                pcall(vise.native.call, "PED::_SET_STAMINA_DEPLETION_MULTIPLIER", "h,f32->", p, 1.0)
            end
            STS.reapply_condition()
        end,
    })

    rows.inf_focus = page:toggle({
        label = "Infinite focus",
        key = "infiniteFocus",
        help = "The Focus meter (slow aim) never drains.",
        on_enable = function(_row)
            st.focus_best = 0
        end,
        on_tick = function(_dt, _row)
            if L.ped_changed() then
                st.focus_best = 0
            end
            if not every("focus", 0.2) then
                return
            end
            local ped = L.ped()
            if ped == nil then
                return
            end
            local oke, enabled = pcall(vise.native.call, "PLAYER::IS_SPECIAL_ABILITY_ENABLED", "h,i32->b", ped, 0)
            if not oke or enabled ~= true then
                return
            end
            local okm, meter = pcall(vise.native.call, "PLAYER::_GET_PLAYER_SPECIAL_ABILITY_METER", "h,i32->f32", ped, 0)
            local was = if okm and C.finite(meter) then meter else 0
            if was > (st.focus_best or 0) then
                st.focus_best = was
            end
            if st.focus_best > 0 and was >= st.focus_best - 0.01 then
                return
            end
            -- each charge is capped by the game: charge until it stops rising (Kerosene refillFocus)
            for _ = 1, 12 do
                pcall(vise.native.call, "PLAYER::_CHANGE_PED_SPECIAL_ABILITY_METER", "h,i32,f32,b,b->", ped, 0, 100.0, true, false)
                local okn, nowm = pcall(vise.native.call, "PLAYER::_GET_PLAYER_SPECIAL_ABILITY_METER", "h,i32->f32", ped, 0)
                local n = if okn and C.finite(nowm) then nowm else was
                if n <= was + 0.01 then
                    break
                end
                was = n
            end
            if was > st.focus_best then
                st.focus_best = was
            end
        end,
    })

    rows.focus_any = page:toggle({
        label = "Focus on any model",
        help = "The Focus ability (slow aim) also works when you play another model, not only Jason / Lucia.",
        on_tick = function(_dt, _row)
            if not (L.ped_changed() or every("focus.any", 1.0)) then
                return
            end
            local ped = L.ped()
            if ped == nil or C.is_story_ped(ped) then
                return
            end
            local oke, enabled = pcall(vise.native.call, "PLAYER::IS_SPECIAL_ABILITY_ENABLED", "h,i32->b", ped, 0)
            if oke and enabled == true then
                return
            end
            -- Kerosene names 0x0E8B... _SPECIAL_ABILITY_SET_DISABLED(ped, slot, disabled)
            pcall(vise.native.call, "PLAYER::_SPECIAL_ABILITY_DEACTIVATE", "h,i32,b->", ped, 0, false)
            pcall(vise.native.call, "PLAYER::_SET_PLAYER_SPECIAL_ABILITY_METER", "h,i32,f32->", ped, 0, 100.0)
            st.focus_enabled_on = ped
            L.log_once("self.focusany", "focus on any model: ability switched on for a non-story model")
        end,
        on_disable = function(_row)
            local p = st.focus_enabled_on
            st.focus_enabled_on = nil
            if p ~= nil and L.exists(p) and not C.is_story_ped(p) then
                pcall(vise.native.call, "PLAYER::_SPECIAL_ABILITY_DEACTIVATE", "h,i32,b->", p, 0, true)
            end
        end,
    })

    page:separator("Body")

    page:action({
        label = "Clean player",
        instant = true,
        help = "Removes blood, dirt and wetness.",
        on_select = function(_row)
            local ped = L.ped()
            if ped == nil then
                C.notice("Not possible right now")
                return
            end
            clean_body(ped, true)
            if not C.on(rows.lock_sweat) then
                pcall(vise.native.call, "PED::_CLEAR_PED_SWEAT", "h->", ped)
            end
            L.notify("Player cleaned")
        end,
    })

    local function apply_sweat()
        local ped = L.ped()
        if ped == nil then
            return
        end
        local pct = C.val(rows.sweat, 0)
        if pct <= 0 then
            pcall(vise.native.call, "PED::_CLEAR_PED_SWEAT", "h->", ped)
        else
            pcall(vise.native.call, "PED::SET_PED_SWEAT", "h,f32->", ped, pct + 0.0)
        end
    end

    rows.lock_sweat = page:toggle({
        label = "Lock sweat",
        help = "Keeps the sweat at the 'Sweat (%)' value.",
        on_enable = function(_row)
            apply_sweat()
        end,
        on_tick = function(_dt, _row)
            if L.ped_changed() or every("sweat", 0.5) then
                apply_sweat()
            end
        end,
    })

    rows.sweat = page:slider({
        label = "Sweat (%)",
        min = 0,
        max = 100,
        step = 10,
        default = 0,
        unit = " %",
        help = "Sweat used by Lock sweat.",
        on_change = function(_v, _row)
            if C.on(rows.lock_sweat) then
                apply_sweat()
            end
        end,
    })

    rows.wet = page:list({
        label = "Wet clothes up to (% of body)",
        items = { "Off", "25", "50", "75", "100" },
        default = 1,
        help = "Makes your clothes wet up to this part of the body (kept wet while not Off).",
        on_change = function(idx, _item, _row)
            local ped = L.ped()
            if ped == nil then
                return
            end
            if idx <= 1 then
                pcall(vise.native.call, "PED::CLEAR_PED_WETNESS", "h->", ped)
                pcall(vise.native.call, "PED::_SET_OUTFIT_WETNESS_LEVEL", "h,f32->", ped, 0.0)
            else
                apply_wet(ped)
            end
        end,
    })

    rows.auto_clean = page:toggle({
        label = "Auto-clean",
        help = "Keeps you clean: blood and dirt are removed automatically.",
        on_tick = function(_dt, _row)
            if L.ped_changed() or every("autoclean", 1.0) then
                local ped = L.ped()
                if ped ~= nil then
                    clean_body(ped, false)
                end
            end
        end,
    })
end

local function build_movement()
    local page = L.page("self_movement", "Movement")

    rows.super_jump = page:toggle({
        label = "Super jump",
        help = "Very high jumps (Jump height) with a longer forward arc.",
        on_tick = function(dt, _row)
            jump_tick(dt, C.val(rows.jump_height, 5))
        end,
        on_disable = function(_row)
            if not AB.hulk_on() then
                jump_end()
            end
        end,
    })

    rows.jump_height = page:slider({
        label = "Jump height",
        min = 1,
        max = 10,
        step = 1,
        default = 5,
        help = "Strength of Super jump.",
    })

    rows.super_run = page:toggle({
        label = "Super run",
        help = "Run faster on foot (Run speed).",
        on_tick = function(dt, _row)
            run_tick(dt)
        end,
        on_disable = function(_row)
            run_reset(L.ped())
        end,
    })

    rows.run_speed = page:list({
        label = "Run speed",
        items = { "x2", "x3", "x4", "x5" },
        default = 2,
        help = "Super run multiplier.",
    })

    rows.slowmo = page:list({
        label = "Slow motion",
        items = { "Off", "75%", "50%", "25%" },
        default = 1,
        help = "Slows the whole game down (same setting as World Menu > Time > Slow motion).",
        on_change = function(idx, _item, _row)
            apply_slowmo()
            C.mirror("time", "Slow motion", "list", idx)
        end,
    })

    page:separator("No clip")

    rows.noclip = page:toggle({
        label = "No clip (L1/R1 down/up, L3 fast)",
        help = "Fly through everything: left stick (or W/A/S/D) along the camera, L1 down / R1 up (Q / E), L3 (Shift) fast.",
        on_enable = function(_row)
            local ped = L.ped()
            if ped ~= nil then
                st.noclip = noclip_grab(ped)
            end
        end,
        on_tick = function(dt, _row)
            noclip_tick(dt)
        end,
        on_disable = function(_row)
            noclip_release(st.noclip)
            st.noclip = nil
        end,
    })

    rows.noclip_speed = page:list({
        label = "No clip speed",
        items = { "Slow", "Normal", "Fast", "Very fast", "Max" },
        default = 2,
        help = "No clip move speed.",
    })

    rows.walls = page:toggle({
        label = "Walk through walls",
        help = "No collision while walking; you keep your height.",
        on_tick = function(_dt, _row)
            walls_tick()
        end,
        on_disable = function(_row)
            local w = st.walls
            st.walls = nil
            walls_off(w)
        end,
    })

    page:separator("In the air")

    rows.multi_jump = page:list({
        label = "Multi jump (jump in air)",
        items = { "Off", "Double", "Triple" },
        default = 1,
        help = "Jump again in the air: Cross (A) or Space once (Double) or twice (Triple) per jump.",
        on_change = function(idx, _item, _row)
            if idx <= 1 and not C.on(rows.air_dash) then
                air_end(L.ped())
            end
        end,
    })

    rows.air_dash = page:toggle({
        label = "Air dash (Square in air)",
        help = "In the air, Square (X on the Xbox pad) or V dashes the way the camera looks.",
        on_disable = function(_row)
            if C.val(rows.multi_jump, 1) <= 1 then
                air_end(L.ped())
            end
        end,
    })

    rows.air_dash_power = page:slider({
        label = "Air dash power (m/s)",
        min = 5,
        max = 60,
        step = 5,
        default = 15,
        unit = " m/s",
        help = "Air dash speed.",
    })

    rows.wingsuit = page:toggle({
        label = "Wingsuit glide",
        help = "Falling from high up, you glide the way the camera looks (stick forward / W: faster).",
        on_tick = function(_dt, _row)
            glide_tick()
        end,
        on_disable = function(_row)
            glide_end(L.ped())
        end,
    })

    page:action({
        label = "Sky drop",
        instant = true,
        help = "Teleports you high above your position to sky dive.",
        on_select = function(_row)
            local ped = L.ped()
            if ped == nil then
                C.notice("Not possible right now")
                return
            end
            local ent = L.vehicle(ped) or ped
            local x, y, z = C.coords(ent)
            if x == nil then
                return
            end
            local tz = math.min(z + 1500, 2600)
            C.teleport(ent, x, y, tz)
            L.notify("Space! Turn on God mode or Infinite parachutes before you drop")
        end,
    })
end

----------------------------------------------------------------------------- section API

-- The core stops a section's on_tick for good after one error, so every part runs in its
-- own pcall: one failing part logs once and the others keep running.
local function part(name: string, fn: (...any) -> (), ...: any)
    local ok, err = pcall(fn, ...)
    if not ok then
        L.log_once("self-tick-" .. name, "self: " .. name .. " failed: " .. L.err_text(err))
    end
end

function S.init(core: any)
    L = core
    C.L = core
    -- Hulk's super jump uses the same jump code as Super jump
    AB.jump_tick = jump_tick
    AB.jump_end = jump_end
    build_self()
    STS.build(L)
    build_health()
    build_movement()
    AB.build(L)
    PO.build(L)
    CO.build(L)

    if type(L.shared) == "table" then
        PO.publish(L.shared)
    end

    -- "Disable all mods": lists that change the game go back to their defaults too.
    L.on_disable_all(function()
        if rows.slowmo.value ~= 1 then
            L.set(rows.slowmo, 1)
        end
        if rows.wet.value ~= 1 then
            L.set(rows.wet, 1)
        end
        if rows.multi_jump.value ~= 1 then
            L.set(rows.multi_jump, 1)
        end
        part("disable abilities", AB.disable_all)
        part("disable possess", PO.disable_all)
        part("disable stats", STS.disable_all)
    end)
end

function S.on_tick(dt: number)
    -- slow motion: put it back if something else reset the time scale
    local want = SLOWMO[rows.slowmo.value] or 1.0
    local menu_slow = type(L.shared) == "table" and L.shared.menu_time_scale == true
    if want ~= 1.0 and not menu_slow and every("slowmo.keep", 2.0) then
        pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", want)
    end
    if rows.wet.value > 1 and (L.ped_changed() or every("wet.keep", 1.0)) then
        local ped = L.ped()
        if ped ~= nil then
            part("wet", apply_wet, ped)
        end
    end
    part("breath", C.breath_tick)
    part("landing", C.land_tick)
    part("air", air_tick)
    part("proofs", function()
        if next(st.proofs) ~= nil and (L.ped_changed() or every("proofs.keep", 2.0)) then
            C.apply_proofs(L.ped_changed())
        end
    end)
    part("abilities", AB.tick, dt)
    part("possess", PO.tick, dt)
    part("stats", STS.tick, dt)
    part("consumables", CO.tick, dt)
end

function S.on_unload(reason: string)
    -- time scale back to normal
    if (SLOWMO[rows.slowmo.value] or 1.0) ~= 1.0 then
        pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", 1.0)
    end
    fp_destroy()
    local ped = L.ped()
    -- a multi jump / air dash in progress (lists, not toggles: the core does not switch them off)
    part("unload air", air_end, ped)
    part("unload abilities", AB.unload, reason)
    part("unload stats", STS.unload, reason)
    -- Toggles are off by now, so whatever still holds you invincible is the landing protection
    -- (held by the section tick, which stops now) or a job that was cut off (Smash): nothing
    -- of this section may leave you invincible. The possessed-away character is handled by
    -- PO.unload (hide_ped hands it back with C.wants_invincible(), false from here on).
    local held = next(st.invinc) ~= nil or st.land_until ~= nil
    table.clear(st.invinc)
    st.land_until, st.land_ped = nil, nil
    if held then
        local hidden = if st.possess ~= nil then st.possess.orig else nil
        for _, p in ipairs(C.peds_to_reset()) do
            if p ~= hidden and not C.god_on() then
                C.set_invincible(p, false)
            end
        end
    end
    part("unload possess", PO.unload, reason)
    if ped ~= nil and st.walls ~= nil then
        walls_off(st.walls)
        st.walls = nil
    end
    -- ragdoll back if anything of this section blocked it (Walk on, Multi jump, flights ...)
    if ped ~= nil and st.held_up and not C.no_ragdoll_on() then
        C.let_go(ped)
    end
    st.held_up = nil
    if ped ~= nil and next(st.proofs) ~= nil then
        table.clear(st.proofs)
        C.apply_proofs(true)
    end
end

return S
