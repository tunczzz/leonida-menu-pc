--!strict
-- Leonida Menu (PC) - section "fun": the v0.7 fun pages reached from the World Menu
-- (fun_chaos "Chaos & Zombies", fun_world "Sky & Physics", fun_ufo "Alien & UFO").
-- v0.7 removed the Fun Menu and its Nearby / Insanity pages; their rows live on other sections'
-- pages now (Inspector, Traffic, Driving, Screen Effects, Time). No natives while loading or in
-- build(). Row-by-row notes: docs/sections_v07/spooner_fun.md.
--
-- Mechanisms and their sources (GTA VI 1.0.2.1):
--   * pushes / launches: APPLY_FORCE_TO_ENTITY and a velocity held for a moment after
--     SET_ENTITY_DYNAMIC + ACTIVATE_PHYSICS (Kerosene sandbox.cpp push / startBoost, MIT)
--   * knock down: TASK_KNOCKED_OUT, health given back after (Kerosene sandbox.cpp)
--   * zombies / riot / massacre: TASK_COMBAT_PED with "always fight" combat attributes (Kerosene sandbox.cpp)
--   * jump-around: TASK_JUMP (Kerosene npc.cpp / animals.cpp; audited 1.0.2.1 ABI: the BOOL is unread)
--   * fans: TASK_FOLLOW_TO_OFFSET_OF_ENTITY around you (as the Bodyguard Menu formation)
--   * waypoint blasts / nuke: ADD_EXPLOSION at MAP::_GET_WAYPOINT_COORDS (the World Menu's waypoint read)
--   * black hole: PED::CREATE_GRAVITY_WELL (scripts/examples/gravity_sandbox.luau) plus a pull
--     like Kerosene sandbox.cpp holeTick
--   * the PS5 menu's own models: UFO = prop_am_light_ufo_01a on a buzzard heli, meteors =
--     prop_am_excon_stonestack_lrg / prop_am_rub_debris_01a, money rain = the duffle bag,
--     zombies = ag_beuz_m_00 / ag_beuz_m_01 / ag_beuz_f_00 (64-bit keys in menu-image.elf,
--     names matched with MurmurHash3; docs/sections/fun.md)

local F = require("leonida/sections/fun_lib")

local M = {}

local L: any = nil
local R: any = {}
local SP: any = nil -- fun_spooner (bags, animals)
local G: any = nil -- fun_guards

local UFO_MODEL = "0x0FE0916FD0A26A71" -- prop_am_light_ufo_01a; vise-validate: model-hash
local HELI_MODEL = "buzzard"
local COW_MODEL = "crm_cattle_ufoabduction_f_00"
local METEORS = { "prop_am_excon_stonestack_lrg", "prop_am_rub_debris_01a" }
local ZOMBIES = { "ag_beuz_m_00", "ag_beuz_m_01", "ag_beuz_f_00" }
local ARM_GUNS = { 0x362C337E, 0x78F78BAD, 0x298D4E30, 0xF238661C, 0x5DD5E66D, 0x63701876 }

----------------------------------------------------------------------------- held velocities

local boosts = {} :: { { e: string, vx: number, vy: number, vz: number, from: number, to: number } }

-- sends e at (vx, vy, vz) for `secs` from `delay` s on (a velocity set once is often eaten by
-- the game's own physics; Kerosene holds it 0.3 s)
local function boost(e: string, vx: number, vy: number, vz: number, delay: number, secs: number)
    if #boosts >= 160 then
        table.remove(boosts, 1)
    end
    local now = F.now()
    table.insert(boosts, { e = e, vx = vx, vy = vy, vz = vz, from = now + delay, to = now + delay + secs })
end

local function boost_tick()
    if #boosts == 0 then
        return
    end
    local now = F.now()
    for i = #boosts, 1, -1 do
        local b = boosts[i]
        if now > b.to or not F.exists(b.e) then
            table.remove(boosts, i)
        elseif now >= b.from then
            F.set_velocity(b.e, b.vx, b.vy, b.vz)
        end
    end
end

-- launches one entity up (peds are knocked over first)
local function launch(e: string, up: number)
    local vx, vy = F.rand(-3, 3), F.rand(-3, 3)
    if F.is_ped(e) then
        F.knock_down(e, false, 6) -- a survivor stands up again
        boost(e, vx, vy, up, 0.1, 0.35)
    else
        F.wake(e)
        boost(e, vx, vy, up, 0, 0.3)
    end
end

----------------------------------------------------------------------------- nearby helpers


local function peds_near(r: number, cap: number, opts: any?): { any }
    return F.nearby("peds", r, cap, opts or { alive = true })
end

local function vehs_near(r: number, cap: number): { any }
    return F.nearby("vehs", r, cap, nil)
end

local function spooner_objects_near(r: number): { string }
    local out = {}
    local x0, y0, z0 = L.coords()
    if x0 == nil or y0 == nil or z0 == nil then
        return out
    end
    for _, e in ipairs(SP.list) do
        if e.kind == "prop" and F.exists(e.h) then
            local x, y, z = L.coords(e.h)
            if x ~= nil and y ~= nil and z ~= nil and F.dist(x, y, z, x0 :: number, y0 :: number, z0 :: number) <= r then
                table.insert(out, e.h)
            end
        end
    end
    for _, b in ipairs(SP.bags) do
        if F.exists(b.h) then
            local x, y, z = L.coords(b.h)
            if x ~= nil and y ~= nil and z ~= nil and F.dist(x, y, z, x0 :: number, y0 :: number, z0 :: number) <= r then
                table.insert(out, b.h)
            end
        end
    end
    return out
end

-- a set of ped handles that only grows while a mode is on: the gone ones are dropped once it is big
local function prune_set(set: { [string]: boolean })
    local n = 0
    for _ in pairs(set) do
        n += 1
        if n > 128 then
            break
        end
    end
    if n <= 128 then
        return
    end
    for h, _ in pairs(set) do
        if not F.exists(h) or F.is_dead(h) then
            set[h] = nil
        end
    end
end

local function launch_everything(r: number): number
    local n = 0
    for _, p in ipairs(peds_near(r, 40)) do
        launch(p.h, F.rand(18, 28))
        n += 1
    end
    for _, v in ipairs(vehs_near(r, 40)) do
        launch(v.h, F.rand(20, 32))
        n += 1
    end
    for _, o in ipairs(spooner_objects_near(r)) do
        F.freeze(o, false)
        launch(o, F.rand(15, 25))
        n += 1
    end
    return n
end

local function strike(x: number, y: number, z: number)
    F.explode(x, y, z, F.EXP_LIGHTNING, 1.0, 0.6)
    pcall(vise.native.call, "MISC::FORCE_LIGHTNING_FLASH", "->")
end

-- a random ground point a..b m from the player
local function ring_point(a: number, b: number): (number?, number?, number?)
    local x0, y0, z0 = L.coords()
    if x0 == nil or y0 == nil or z0 == nil then
        return nil, nil, nil
    end
    local ang, d = F.rand(0, F.TWO_PI), F.rand(a, b)
    local x, y = x0 + math.cos(ang) * d, y0 + math.sin(ang) * d
    local gz = F.ground_z(x, y)
    local z = if gz ~= nil and math.abs(gz - z0) < 40 then gz else z0
    return x, y, z
end

----------------------------------------------------------------------------- nearby actions (Chaos mode events)

local function peds_to_sky(r: number): number
    local n = 0
    for _, p in ipairs(peds_near(r, 48)) do
        launch(p.h, F.rand(22, 30))
        n += 1
    end
    return n
end

local function knock_peds(r: number): number
    local n = 0
    for _, p in ipairs(peds_near(r, 64)) do
        F.knock_down(p.h, true, 3) -- they stand up again after 3 s
        n += 1
    end
    return n
end

local function fire_peds(r: number, cap: number): number
    local n = 0
    for _, p in ipairs(peds_near(r, cap)) do
        pcall(vise.native.call, "FIRE::START_ENTITY_FIRE", "h,f32,i32,i32->", p.h, 0.0, 0, 0)
        n += 1
    end
    return n
end

local function launch_vehicles(r: number): number
    local n = 0
    for _, v in ipairs(vehs_near(r, 48)) do
        launch(v.h, F.rand(20, 32))
        n += 1
    end
    return n
end

local function kill_engines(r: number): number
    local n = 0
    for _, v in ipairs(vehs_near(r, 64)) do
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", v.h, 0.0)
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", v.h, false, true, true)
        n += 1
    end
    return n
end

local function burst_tyres(r: number): number
    local n = 0
    for _, v in ipairs(vehs_near(r, 64)) do
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_TYRES_CAN_BURST", "h,b->", v.h, true)
        for w = 0, 7 do
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_TYRE_BURST", "h,i32,b,f32->", v.h, w, true, 1000.0)
        end
        n += 1
    end
    return n
end

local function car_alarms(r: number): number
    local n = 0
    for _, v in ipairs(vehs_near(r, 64)) do
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ALARM", "h,b->", v.h, true)
        pcall(vise.native.call, "VEHICLE::START_VEHICLE_ALARM", "h->", v.h)
        n += 1
    end
    return n
end

----------------------------------------------------------------------------- riot / ped chaos

local chaos_peds = {} :: { [string]: boolean }
local ped_chaos_at = 0
local ped_chaos_prune_at = 0

local function ped_chaos_tick()
    local mode = R.ped_chaos.value
    if mode <= 1 then
        return
    end
    local now = F.now()
    if now < ped_chaos_at then
        return
    end
    ped_chaos_at = now + 1
    local me = L.ped()
    if me == nil then
        return
    end
    if now >= ped_chaos_prune_at then
        ped_chaos_prune_at = now + 30
        prune_set(chaos_peds)
    end
    local list = peds_near(60, 32, { alive = true, humans = true, no_mission = true })
    for i, p in ipairs(list) do
        if not chaos_peds[p.h] then
            chaos_peds[p.h] = true
            F.block_events(p.h, true)
            F.fighter(p.h)
            if mode == 4 and math.random() < 0.5 then
                F.give_weapon(p.h, ARM_GUNS[math.random(1, #ARM_GUNS)])
            end
        end
        local target: string? = nil
        if mode == 3 then -- Aggressive: everyone goes for you
            target = me
        elseif mode == 2 then -- Riot: they fight each other
            local other = list[(i % #list) + 1]
            if other ~= nil and other.h ~= p.h then
                target = other.h
            end
        else -- Purge: everyone fights everyone, you included
            local pick = math.random(0, #list)
            target = if pick == 0 then me else list[pick].h
            if target == p.h then
                target = me
            end
        end
        if target ~= nil and not F.in_combat_with(p.h, target :: string) then
            F.combat(p.h, target :: string)
        end
    end
end

local function ped_chaos_off()
    for h, _ in pairs(chaos_peds) do
        if F.exists(h) and not F.is_dead(h) then
            F.block_events(h, false)
            F.clear_tasks(h)
        end
    end
    table.clear(chaos_peds)
end

----------------------------------------------------------------------------- zero gravity (Chaos event and World & sky)

local floating = {} :: { [string]: boolean }
local float_at = 0

local function float_tick(r: number)
    local now = F.now()
    if now < float_at then
        return
    end
    float_at = now + 0.5
    local n = 0
    for h, _ in pairs(floating) do
        n += 1
        if not F.exists(h) then
            floating[h] = nil
        end
    end
    local function lift(h: string, is_ped: boolean)
        if floating[h] or n >= 64 then
            return
        end
        floating[h] = true
        n += 1
        if is_ped then
            F.knock_down(h, true)
        else
            F.wake(h)
        end
        F.gravity(h, false)
        boost(h, 0, 0, F.rand(0.8, 2.0), if is_ped then 0.2 else 0, 0.2)
    end
    for _, p in ipairs(peds_near(r, 32)) do
        lift(p.h, true)
    end
    for _, v in ipairs(vehs_near(r, 32)) do
        lift(v.h, false)
    end
end

local function float_off()
    for h, _ in pairs(floating) do
        if F.exists(h) then
            F.gravity(h, true)
            if F.is_ped(h) then
                -- they were knocked out to float: once down again they stand up
                local p = h
                F.later(2.5, function()
                    if F.exists(p) and not F.is_dead(p) then
                        F.clear_tasks(p)
                    end
                end)
            end
        end
    end
    table.clear(floating)
end

----------------------------------------------------------------------------- chaos mode

local chaos_next = 0

local CHAOS: { { any } } = {
    { "vehicles launched", function()
        launch_vehicles(50)
    end },
    { "explosion", function()
        -- never the car you used last (it may be your own parked car)
        local last = F.last_vehicle()
        local v = {}
        for _, c in ipairs(vehs_near(60, 8)) do
            if c.h ~= last then
                table.insert(v, c)
            end
        end
        if #v > 0 then
            local pick = v[math.random(1, #v)]
            pcall(vise.native.call, "VEHICLE::EXPLODE_VEHICLE", "h,b,b,h->", pick.h, true, false, F.ZERO_H)
        else
            local x, y, z = ring_point(12, 40)
            if x ~= nil and y ~= nil and z ~= nil then
                F.explode(x, y, z, F.EXP_ROCKET, 1.0, 0.5)
            end
        end
    end },
    { "lightning", function()
        for _ = 1, 3 do
            local x, y, z = ring_point(10, 50)
            if x ~= nil and y ~= nil and z ~= nil then
                strike(x, y, z)
            end
        end
    end },
    { "riot", function()
        -- no mission characters (a combat task can break the mission), as Ped chaos and Massacre
        local list = peds_near(50, 16, { alive = true, humans = true, no_mission = true })
        for i, p in ipairs(list) do
            local other = list[(i % #list) + 1]
            if other ~= nil and other.h ~= p.h then
                F.fighter(p.h)
                F.combat(p.h, other.h)
            end
        end
    end },
    { "everyone falls", function()
        knock_peds(40)
    end },
    { "tyres burst", function()
        burst_tyres(60)
    end },
    { "car alarms", function()
        car_alarms(60)
    end },
    { "fireworks", function()
        for _ = 1, 8 do
            local x, y, z = ring_point(10, 40)
            if x ~= nil and y ~= nil and z ~= nil then
                F.explode(x, y, z + F.rand(15, 35), F.EXP_FIREWORK, 1.0, 0)
            end
        end
    end },
    { "peds fly", function()
        peds_to_sky(30)
    end },
    { "zero gravity", function()
        float_at = 0
        float_tick(30)
        F.later(6, function()
            if R.no_gravity == nil or R.no_gravity.value ~= true then
                float_off()
            end
        end)
    end },
    { "fire", function()
        fire_peds(40, 3)
    end },
    { "engines dead", function()
        kill_engines(60)
    end },
}

local function chaos_tick()
    local now = F.now()
    if now < chaos_next then
        return
    end
    chaos_next = now + R.chaos_every.value
    local ev = CHAOS[math.random(1, #CHAOS)]
    local ok, err = pcall(ev[2])
    if not ok then
        L.log("chaos event failed: " .. L.err_text(err))
    end
    L.notify("Chaos: " .. ev[1], { seconds = 3 })
end

----------------------------------------------------------------------------- lightning storm

local storm_next = 0

local function storm_tick()
    local now = F.now()
    if now < storm_next then
        return
    end
    storm_next = now + F.rand(1.5, 4.0)
    local x, y, z = ring_point(15, 80)
    if x ~= nil and y ~= nil and z ~= nil then
        strike(x, y, z)
    end
end

----------------------------------------------------------------------------- zombies

local zombies = {} :: { { h: string, dead_at: number? } }
local zombie_at = 0

local function zombie_tick()
    local now = F.now()
    if now < zombie_at then
        return
    end
    zombie_at = now + 1
    local me = L.ped()
    if me == nil then
        return
    end
    local x0, y0, z0 = L.coords(me)
    if x0 == nil or y0 == nil or z0 == nil then
        return
    end
    local removed = 0
    for i = #zombies, 1, -1 do
        local z = zombies[i]
        local gone = not F.exists(z.h)
        if not gone then
            if F.is_dead(z.h) then
                z.dead_at = z.dead_at or now
                gone = now - (z.dead_at :: number) > 8
            else
                local x, y, zz = L.coords(z.h)
                gone = x ~= nil and y ~= nil and zz ~= nil and F.dist(x, y, zz, x0 :: number, y0 :: number, z0 :: number) > 120
                if gone then
                    L.log("zombie left (pool " .. tostring(#zombies) .. "): engine delete")
                end
            end
        end
        if gone then
            F.delete(z.h)
            table.remove(zombies, i)
            removed += 1
        end
    end
    if removed > 0 then
        L.log(string.format("zombie sweep: %d removed", removed))
    end
    local alive = 0
    for _, z in ipairs(zombies) do
        if z.dead_at == nil then
            alive += 1
            if not F.in_combat_with(z.h, me) then
                F.combat(z.h, me)
            end
        end
    end
    if alive < R.zombies.value then
        L.run("fun.zombie", function()
            local x, y, z = ring_point(22, 34)
            if x == nil or y == nil or z == nil or R.zombie.value ~= true then
                return
            end
            local h = F.spawn_ped(ZOMBIES[math.random(1, #ZOMBIES)], x, y, z + 0.3, F.rand(-math.pi, math.pi), 8000)
            if h == nil then
                return
            end
            if R.zombie.value ~= true then
                F.delete(h)
                return
            end
            F.protected[h] = "zombie"
            L.track(h, "fun.zombie", true)
            F.block_events(h, true)
            F.fighter(h)
            F.fists(h)
            local cur = L.ped()
            if cur ~= nil then
                F.combat(h, cur)
            end
            table.insert(zombies, { h = h, dead_at = nil })
        end)
    end
end

local function zombies_off()
    for _, z in ipairs(zombies) do
        F.delete(z.h)
    end
    table.clear(zombies)
end

local launch_loop_at = 0

----------------------------------------------------------------------------- v0.7 chaos rows

-- Massacre: nearby peds armed and set on each other (never on you)
local massacre = { peds = {} :: { [string]: boolean }, at = 0, prune_at = 0 }

local function massacre_tick()
    local now = F.now()
    if now < massacre.at then
        return
    end
    massacre.at = now + 1.5
    if now >= massacre.prune_at then
        massacre.prune_at = now + 30
        prune_set(massacre.peds)
    end
    local list = peds_near(60, 24, { alive = true, humans = true, no_mission = true })
    if #list < 2 then
        return
    end
    for i, p in ipairs(list) do
        if not massacre.peds[p.h] then
            massacre.peds[p.h] = true
            F.block_events(p.h, true)
            F.fighter(p.h)
            F.give_weapon(p.h, ARM_GUNS[math.random(1, #ARM_GUNS)])
        end
        local other = list[((i + math.random(0, #list - 2)) % #list) + 1]
        if other ~= nil and other.h ~= p.h and not F.in_combat_with(p.h, other.h) then
            F.combat(p.h, other.h)
        end
    end
end

local function massacre_off()
    for h, _ in pairs(massacre.peds) do
        if F.exists(h) and not F.is_dead(h) then
            F.block_events(h, false)
            F.clear_tasks(h)
        end
    end
    table.clear(massacre.peds)
end

-- Jump-around: nearby peds on foot keep jumping (one jump per ped every ~1.2 s)
local jump_at = 0

local function jump_tick()
    local now = F.now()
    if now < jump_at then
        return
    end
    jump_at = now + 1.2
    for _, p in ipairs(peds_near(40, 16, { alive = true, humans = true, no_mission = true })) do
        local ok, foot = pcall(vise.native.call, "PED::IS_PED_ON_FOOT", "h->b", p.h)
        if ok and foot == true then
            pcall(vise.native.call, "TASK::TASK_JUMP", "h,b->", p.h, true)
        end
    end
end

-- Waypoint blasts: 2 Visible, 3 Invisible
local blast_at = 0

local function blasts_tick()
    local mode = R.blasts.value
    if mode <= 1 then
        return
    end
    local now = F.now()
    if now < blast_at then
        return
    end
    blast_at = now + 1.2
    local x, y, z = F.waypoint()
    if x == nil or y == nil or z == nil then
        return
    end
    local a, d = F.rand(0, F.TWO_PI), F.rand(0, 8)
    local bx, by = x + math.cos(a) * d, y + math.sin(a) * d
    local gz = F.ground_z(bx, by)
    F.explode_ex(bx, by, gz or z, F.EXP_ROCKET, 1.0, mode == 3, 0.2)
end

-- Fans around me: up to 8 peds walk to a ring around you and stay there
local fans = { list = {} :: { string }, at = 0, sent = {} :: { [string]: boolean } }

local function fans_tick()
    local now = F.now()
    if now < fans.at then
        return
    end
    fans.at = now + 1
    local me = L.ped()
    if me == nil then
        return
    end
    for i = #fans.list, 1, -1 do
        local h = fans.list[i]
        if not F.exists(h) or F.is_dead(h) then
            table.remove(fans.list, i)
            fans.sent[h] = nil
        end
    end
    if #fans.list < 8 then
        for _, p in ipairs(peds_near(50, 12, { alive = true, humans = true, no_mission = true })) do
            if #fans.list >= 8 then
                break
            end
            local ok, foot = pcall(vise.native.call, "PED::IS_PED_ON_FOOT", "h->b", p.h)
            if table.find(fans.list, p.h) == nil and ok and foot == true then
                table.insert(fans.list, p.h)
                F.block_events(p.h, true)
            end
        end
    end
    -- the ring is re-sent every 8 s (a ped that lost its task walks back)
    local resend = now % 8 < 1
    for i, h in ipairs(fans.list) do
        local ang = (i - 1) / 8 * F.TWO_PI
        local ox, oy = math.cos(ang) * 3.2, math.sin(ang) * 3.2
        if resend or not fans.sent[h] then
            fans.sent[h] = true
            pcall(vise.native.call, "TASK::TASK_FOLLOW_TO_OFFSET_OF_ENTITY", "h,h,v3,f32,i32,f32,b,b,b,b,b->",
                h, me, ox, oy, 0.0, 1.2, -1, 0.6, true, false, false, false, false)
        end
    end
end

local function fans_off()
    for _, h in ipairs(fans.list) do
        if F.exists(h) and not F.is_dead(h) then
            F.block_events(h, false)
            F.clear_tasks(h)
        end
    end
    table.clear(fans.list)
    table.clear(fans.sent)
end

-- job: Nuke the waypoint (rings of explosions, then one big blast and a shock wave)
local function nuke_waypoint()
    local x, y, z = F.waypoint()
    if x == nil or y == nil or z == nil then
        L.notify("Set a waypoint first")
        return
    end
    local cx, cy = x :: number, y :: number
    pcall(vise.native.call, "STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", cx, cy, z)
    -- a distant waypoint has no ground loaded yet: ask again for up to 1 s
    local gz = F.ground_z(cx, cy)
    for _ = 1, 5 do
        if gz ~= nil then
            break
        end
        L.wait(200)
        pcall(vise.native.call, "STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", cx, cy, z)
        gz = F.ground_z(cx, cy)
    end
    local cz = gz or (z :: number)
    L.log(string.format("nuke at %d %d %d", math.floor(cx), math.floor(cy), math.floor(cz)))
    local rings = { { 6, 6 }, { 14, 10 }, { 24, 14 }, { 36, 18 } }
    for _, ring in ipairs(rings) do
        local r, n = ring[1], ring[2]
        for k = 1, n do
            local a = (k / n) * F.TWO_PI
            local ex, ey = cx + math.cos(a) * r, cy + math.sin(a) * r
            local ez = F.ground_z(ex, ey) or cz
            F.explode(ex, ey, ez, F.EXP_ROCKET, 1.5, 0.3)
        end
        L.wait(250)
    end
    L.wait(400)
    F.explode(cx, cy, cz, F.EXP_ROCKET, 5.0, 1.5)
    F.explode(cx, cy, cz + 8, F.EXP_ROCKET, 4.0, 1.0)
    pcall(vise.native.call, "MISC::FORCE_LIGHTNING_FLASH", "->")
    -- the shock wave: everything near the centre is thrown outward
    local function throw(h: string, hx: number, hy: number, k: number)
        local dx, dy = hx - cx, hy - cy
        local d = math.max(1, math.sqrt(dx * dx + dy * dy))
        local s = k * (1 - math.min(1, d / 80)) + 6
        if F.is_ped(h) then
            F.knock_down(h, false)
        else
            F.wake(h)
        end
        boost(h, dx / d * s, dy / d * s, s * 0.5, 0.05, 0.3)
    end
    for _, p in ipairs(F.nearby("peds", 80, 32, {}, cx, cy, cz)) do
        throw(p.h, p.x, p.y, 25)
    end
    for _, v in ipairs(F.nearby("vehs", 80, 32, nil, cx, cy, cz)) do
        throw(v.h, v.x, v.y, 30)
    end
    L.notify("Nuke the waypoint: done")
end

----------------------------------------------------------------------------- Bouncy mode

-- On PS5 the entities stretch on the beat. The PC build has no scale for peds and vehicles
-- (OBJECT::_SET_OBJECT_SCALE is props only), so they hop on a 120 BPM beat instead.
local bouncy = { at = 0, beat = 0 }

local function bouncy_tick()
    local now = F.now()
    if now < bouncy.at then
        return
    end
    bouncy.at = now + 0.5
    bouncy.beat += 1
    local k = (R.bouncy_strength.value or 60) / 100
    local up = if bouncy.beat % 2 == 0 then 1.0 else 0.6 -- strong / weak beat
    for _, v in ipairs(vehs_near(40, 12)) do
        local vx, vy, vz = F.velocity(v.h)
        F.wake(v.h)
        F.set_velocity(v.h, vx, vy, math.max(vz, 0) + (2 + 6 * k) * up)
    end
    for _, p in ipairs(peds_near(25, 10, { alive = true, no_mission = true })) do
        local ok, foot = pcall(vise.native.call, "PED::IS_PED_ON_FOOT", "h->b", p.h)
        if ok and foot == true then
            local vx, vy, _vz = F.velocity(p.h)
            F.set_velocity(p.h, vx, vy, (1.5 + 3.5 * k) * up)
        end
    end
end

-- Blood & gore
local blood = { at = 0, decals_at = 0, n = 0, off = {} :: { [string]: boolean }, gored = {} :: { [string]: boolean } }

local function blood_tick()
    local mode = R.gore.value
    if mode <= 1 then
        return
    end
    local now = F.now()
    if now < blood.at then
        return
    end
    blood.at = now + 0.5
    if blood.n > 512 then
        -- forget gone peds (both tables only grow while a mode is on)
        blood.n = 0
        for h, _ in pairs(blood.off) do
            if F.exists(h) then
                blood.n += 1
            else
                blood.off[h] = nil
            end
        end
        for h, _ in pairs(blood.gored) do
            if F.exists(h) then
                blood.n += 1
            else
                blood.gored[h] = nil
            end
        end
    end
    local me = L.ped()
    local list = peds_near(50, 32, {})
    if mode == 2 then
        if me ~= nil then
            table.insert(list, { h = me })
        end
        for _, p in ipairs(list) do
            pcall(vise.native.call, "PED::CLEAR_PED_BLOOD_DAMAGE", "h->", p.h)
            if not blood.off[p.h] then
                blood.off[p.h] = true
                blood.n += 1
                pcall(vise.native.call, "PED::_SET_BLOOD_POOLS_ENABLED_FOR_PED", "h,b->", p.h, false)
            end
        end
        if now >= blood.decals_at then
            blood.decals_at = now + 2
            local x, y, z = L.coords()
            if x ~= nil and y ~= nil and z ~= nil then
                pcall(vise.native.call, "GRAPHICS::REMOVE_DECALS_IN_RANGE", "v3,f32->", x, y, z, 30.0)
            end
        end
    else
        for _, p in ipairs(list) do
            if not blood.gored[p.h] and F.is_dead(p.h) then
                blood.gored[p.h] = true
                blood.n += 1
                pcall(vise.native.call, "GRAPHICS::_ADD_BLOOD_POOLS_FOR_PED", "h->", p.h)
                pcall(vise.native.call, "PED::APPLY_PED_DAMAGE_PACK", "h,u32,f32,f32->", p.h, F.joaat("BigHitByVehicle"), 0.0, 1.0)
                pcall(vise.native.call, "PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE", "h,f32,f32,f32,f32->", p.h, 0.0, 0.5, 0.5, 1.0)
            end
        end
    end
end

local function blood_reset()
    for h, _ in pairs(blood.off) do
        if F.exists(h) then
            pcall(vise.native.call, "PED::_SET_BLOOD_POOLS_ENABLED_FOR_PED", "h,b->", h, true)
        end
    end
    table.clear(blood.off)
    table.clear(blood.gored)
    blood.n = 0
end

----------------------------------------------------------------------------- world & sky loops

local meteors = {} :: { { h: string, t: number } }
local meteor_next = 0

local function meteor_tick()
    local now = F.now()
    for i = #meteors, 1, -1 do
        local m = meteors[i]
        if not F.exists(m.h) then
            table.remove(meteors, i)
        else
            local age = now - m.t
            local ok, hag = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEIGHT_ABOVE_GROUND", "h,b->f32", m.h, false)
            local landed = (ok and F.finite(hag) and hag < 1.5 and age > 0.3) or (age > 1.0 and F.speed(m.h) < 2) or age > 9
            if landed then
                local x, y, z = L.coords(m.h)
                if x ~= nil and y ~= nil and z ~= nil then
                    F.explode(x, y, z, F.EXP_ROCKET, 1.5, 0.6)
                end
                F.delete(m.h)
                table.remove(meteors, i)
            end
        end
    end
    if now < meteor_next or #meteors >= 6 then
        return
    end
    meteor_next = now + F.rand(0.8, 1.8)
    L.run("fun.meteor", function()
        local x, y, z = ring_point(10, 60)
        if x == nil or y == nil or z == nil or R.meteor.value ~= true then
            return
        end
        local top = z + 45
        local h = F.spawn_object(METEORS[math.random(1, #METEORS)], x + F.rand(-8, 8), y + F.rand(-8, 8), top, true, 6000)
        if h == nil then
            -- no prop: the strike alone
            F.explode(x, y, z, F.EXP_ROCKET, 1.5, 0.6)
            return
        end
        if R.meteor.value ~= true then
            F.delete(h)
            return
        end
        L.track(h, "fun.meteor", true)
        pcall(vise.native.call, "FIRE::START_ENTITY_FIRE", "h,f32,i32,i32->", h, 0.0, 0, 0)
        boost(h, F.rand(-4, 4), F.rand(-4, 4), -35, 0, 0.3)
        table.insert(meteors, { h = h, t = F.now() })
    end)
end

local function meteors_off()
    for _, m in ipairs(meteors) do
        F.delete(m.h)
    end
    table.clear(meteors)
end

local firework_next = 0

local function firework_tick()
    local now = F.now()
    if now < firework_next then
        return
    end
    firework_next = now + F.rand(0.3, 1.1)
    local x, y, z = ring_point(10, 50)
    if x ~= nil and y ~= nil and z ~= nil then
        F.explode(x, y, z + F.rand(15, 35), F.EXP_FIREWORK, 1.0, 0)
    end
end

local money_next = 0

local function money_tick()
    local now = F.now()
    if now < money_next then
        return
    end
    money_next = now + 0.6
    local n = 0
    for _, b in ipairs(SP.bags) do
        if b.kind == "rain" then
            n += 1
        end
    end
    if n >= 12 then
        return
    end
    L.run("fun.money", function()
        local x0, y0, z0 = L.coords()
        if x0 == nil or y0 == nil or z0 == nil or R.money.value ~= true then
            return
        end
        local a, d = F.rand(0, F.TWO_PI), F.rand(2, 18)
        local h = F.spawn_object(SP.BAG_MODEL, x0 + math.cos(a) * d, y0 + math.sin(a) * d, z0 + 18, true, 6000)
        if h == nil then
            return
        end
        if R.money.value ~= true then
            F.delete(h)
            return
        end
        L.track(h, "fun.money", true)
        table.insert(SP.bags, { h = h, value = 500, t = F.now(), kind = "rain" })
    end)
end

local function money_off()
    for i = #SP.bags, 1, -1 do
        local b = SP.bags[i]
        if b.kind == "rain" then
            F.delete(b.h)
            table.remove(SP.bags, i)
        end
    end
end

-- Black hole
local hole = { on = false, x = 0, y = 0, z = 0, caught = {} :: { [string]: number }, scan_at = 0, aim_at = 0,
    wells = {} :: { number }, well_at = 0, keep = nil :: string? }

local function hole_distance(): number
    return if R.hole_dist ~= nil then R.hole_dist.value else 25
end

-- in front of you at Black hole distance, or where you aim (the aim ray reaches that far)
local function place_hole()
    local d = hole_distance()
    local x, y, z
    if R.hole_aim ~= nil and R.hole_aim.value == true then
        x, y, z = F.aim_point(d)
    end
    if x == nil or y == nil or z == nil then
        x, y, z = L.front(d)
    end
    if x ~= nil and y ~= nil and z ~= nil then
        hole.x, hole.y, hole.z = x, y, z + 6
    end
end

local function hole_strength(): number
    return if R.hole_strength ~= nil then R.hole_strength.value else 5
end

-- Black hole pulls: 1 Everything, 2 Vehicles, 3 People, 4 Animals, 5 Objects
local function hole_pulls(): number
    return if R.hole_pulls ~= nil then R.hole_pulls.value else 1
end

local function hole_tick()
    local now = F.now()
    local s = hole_strength()
    local pulls = hole_pulls()
    local reach = 15 + s * 3
    if R.hole_aim.value == true and now >= hole.aim_at then
        hole.aim_at = now + 0.2
        place_hole()
    end
    local me = L.ped()
    -- the game's own pull (a gravity well) renewed every 2 s; it only moves peds and vehicles
    if me ~= nil and now >= hole.well_at and pulls ~= 5 then
        hole.well_at = now + 2
        local ok, id = pcall(vise.native.call, "PED::CREATE_GRAVITY_WELL", "i32,h,f32,f32,f32,f32,f32,f32,b->i32",
            0, me, hole.x, hole.y, hole.z, reach, 30 + s * 10, 2.5, true)
        if ok and type(id) == "number" and id >= 0 then
            table.insert(hole.wells, id)
            while #hole.wells > 3 do
                local old = table.remove(hole.wells, 1)
                pcall(vise.native.call, "PED::_DELETE_GRAVITY_WELL", "i32,i32->", 0, old)
            end
        end
    end
    pcall(vise.native.call, "GRAPHICS::DRAW_LIGHT_WITH_RANGE", "v3,i32,i32,i32,f32,f32->", hole.x, hole.y, hole.z, 120, 0, 220, 10.0, 8.0)
    if now >= hole.scan_at then
        hole.scan_at = now + 0.3
        -- the car you used last is never swallowed (it may be your own car)
        hole.keep = F.last_vehicle()
        local n = 0
        for _, _v in pairs(hole.caught) do
            n += 1
        end
        local function catch(h: string)
            if hole.caught[h] == nil and n < 40 and not SP.is_spooner(h) then
                hole.caught[h] = 0
                n += 1
            end
        end
        if pulls == 1 or pulls == 3 or pulls == 4 then
            for _, p in ipairs(F.nearby("peds", reach, 24, { alive = false }, hole.x, hole.y, hole.z)) do
                if pulls == 1 or (pulls == 3) == F.is_human(p.h) then
                    catch(p.h)
                end
            end
        end
        if pulls == 1 or pulls == 2 then
            for _, v in ipairs(F.nearby("vehs", reach, 24, nil, hole.x, hole.y, hole.z)) do
                catch(v.h)
            end
        end
        if pulls == 1 or pulls == 5 then
            for _, o in ipairs(spooner_objects_near(80)) do
                local x, y, z = L.coords(o)
                if x ~= nil and y ~= nil and z ~= nil and F.dist(x, y, z, hole.x, hole.y, hole.z) <= reach and hole.caught[o] == nil then
                    F.freeze(o, false)
                    hole.caught[o] = 0
                end
            end
        end
    end
    local speed_k = 3 + s * 2.5
    for h, kicked in pairs(hole.caught) do
        if not F.exists(h) then
            hole.caught[h] = nil
        else
            local x, y, z = L.coords(h)
            if x ~= nil and y ~= nil and z ~= nil then
                local dx, dy, dz = hole.x - x, hole.y - y, hole.z - z
                local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                if d > reach * 1.4 then
                    F.gravity(h, true)
                    hole.caught[h] = nil
                elseif d < 2.5 then
                    if not F.is_mission(h) and F.protected[h] == nil and not SP.is_spooner(h) and h ~= hole.keep then
                        F.delete(h) -- swallowed
                        hole.caught[h] = nil
                    else
                        F.gravity(h, false)
                        F.set_velocity(h, dx, dy, dz)
                    end
                else
                    local ux, uy, uz = dx / d, dy / d, dz / d
                    local sp = speed_k * (0.4 + 0.6 * (1 - math.min(1, d / reach))) + 2
                    local sw = sp * 0.3
                    if F.is_ped(h) and now - kicked > 0.6 then
                        local okr, rag = pcall(vise.native.call, "PED::IS_PED_RAGDOLL", "h->b", h)
                        if not (okr and rag == true) then
                            hole.caught[h] = now
                            F.push(h, ux * sp * 0.3, uy * sp * 0.3, 6)
                        end
                    end
                    F.set_velocity(h, ux * sp - uy * sw, uy * sp + ux * sw, uz * sp)
                end
            end
        end
    end
end

local function hole_release()
    for h, _ in pairs(hole.caught) do
        if F.exists(h) then
            F.gravity(h, true)
        end
    end
    table.clear(hole.caught)
end

local function hole_off()
    hole_release()
    for _, id in ipairs(hole.wells) do
        pcall(vise.native.call, "PED::_DELETE_GRAVITY_WELL", "i32,i32->", 0, id)
    end
    table.clear(hole.wells)
end

-- the other row of a shared variable (docs/SPEC.md section 2)
local function sibling(page_id: string, label: string, kind: string): any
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

local function clear_screen_effect()
    pcall(vise.native.call, "GRAPHICS::ANIMPOSTFX_STOP_ALL", "->")
    pcall(vise.native.call, "GRAPHICS::CLEAR_TIMECYCLE_MODIFIER", "->")
end

----------------------------------------------------------------------------- model swap (Alien & UFO > Models)

-- Own swap state: the story ped stays hidden where it was until "Back to my character".
local swap = { orig = nil :: string?, body = nil :: string? }

local function change_to(p: string, fresh: boolean): boolean
    local ok, done = pcall(vise.native.call, "PLAYER::_CHANGE_PLAYER_TO_PED", "i32,h,b,b,b->b", L.player_index() or 0, p, fresh, false, false)
    if not ok or done ~= true then
        return false
    end
    -- at least one tick before anything else touches either ped: moving or clearing a ped on the
    -- same tick as _CHANGE_PLAYER_TO_PED crashes on the next tick (VISE Menu trainer.cpp)
    L.wait(0)
    for _ = 1, 30 do
        L.util.forget_ped()
        if L.ped() == p then
            return true
        end
        L.wait(50)
    end
    L.util.forget_ped()
    return L.ped() == p
end

local function hide_story_ped(p: string, on: boolean)
    F.visible(p, not on)
    F.collision(p, not on)
    F.freeze(p, on)
    F.invincible(p, on)
end

-- a row of another section's page (the model_anim section owns the player model rows)
local function other_row(page_id: string, label: string, kind: string): any
    return sibling(page_id, label, kind)
end

-- job: become a model. The Player Model Menu's own "Type model name" does it when that section
-- is installed (one owner of the swap state); else this section swaps by itself.
local function become(model: string)
    local ma = if type(L.shared) == "table" then L.shared.model_anim else nil
    if swap.orig == nil and type(ma) == "table" and type(ma.change_model) == "function" then
        ma.change_model(model)
        return
    end
    local row = other_row("player_model", "Type model name", "input")
    if row ~= nil and type(row.opts.on_submit) == "function" and swap.orig == nil then
        row.opts.on_submit(model, row)
        return
    end
    local me = L.ped()
    if me == nil then
        L.notify("Not possible right now")
        return
    end
    local x, y, z = L.coords(me)
    local hd = L.heading(me) or 0
    if x == nil or y == nil or z == nil then
        L.notify("Not possible right now")
        return
    end
    local p, why = F.spawn_ped(model, x, y, z + 0.5, hd)
    if p == nil then
        L.notify(tostring(why))
        return
    end
    local prev = me
    if not change_to(p, true) then
        F.delete(p)
        L.notify("The game refused it")
        return
    end
    if swap.orig == nil then
        swap.orig = prev
        hide_story_ped(prev, true)
        L.track(prev, "fun.orig", false)
    elseif prev ~= swap.orig then
        F.delete(prev)
    end
    swap.body = p
    L.track(p, "fun.body", false)
    F.set_coords(p, x, y, z)
    F.set_heading(p, hd)
    F.visible(p, true)
    L.log(string.format("model state kept: orig kept hidden, made %s", model))
end

-- job: back to the story character
local function back_home()
    if swap.orig ~= nil and F.exists(swap.orig :: string) then
        local orig = swap.orig :: string
        local cur = L.ped()
        local x, y, z = L.coords(cur)
        local hd = L.heading(cur) or 0
        hide_story_ped(orig, false)
        if x ~= nil and y ~= nil and z ~= nil then
            F.set_coords(orig, x, y, z)
            F.set_heading(orig, hd)
        end
        L.wait(300) -- never the same frame as the switch (Kerosene game.cpp)
        if not change_to(orig, true) then
            hide_story_ped(orig, true)
            L.notify("The game didn't hand control back")
            return
        end
        if cur ~= nil and cur ~= orig then
            F.delete(cur)
        end
        L.untrack(orig)
        swap.orig, swap.body = nil, nil
        F.visible(orig, true)
        L.log("back to my character: body restored")
        return
    end
    local ma = if type(L.shared) == "table" then L.shared.model_anim else nil
    if type(ma) == "table" and type(ma.back_to_character) == "function" then
        ma.back_to_character()
        return
    end
    local row = other_row("player_model", "Back to my character", "action")
    if row ~= nil and type(row.opts.on_select) == "function" then
        row.opts.on_select(row)
        return
    end
    L.notify("You are your own character")
end

function M.rebuild_from_tracked()
    for _, t in ipairs(L.util.tracked) do
        if t.tag == "fun.orig" and F.exists(t.handle) then
            swap.orig = t.handle
        elseif t.tag == "fun.body" and F.exists(t.handle) then
            swap.body = t.handle
        elseif t.tag == "fun.zombie" and F.exists(t.handle) then
            F.protected[t.handle] = "zombie"
            table.insert(zombies, { h = t.handle, dead_at = nil })
        end
    end
end

----------------------------------------------------------------------------- Fly UFO

local ufo = { heli = nil :: string?, prop = nil :: string?, at = 0 }

local function ufo_clear(reason: string)
    local me = L.ped()
    local heli = ufo.heli
    if me ~= nil then
        F.visible(me, true)
    end
    if heli ~= nil and F.exists(heli :: string) and me ~= nil and L.vehicle(me) == heli then
        local x, y, z = L.coords(heli :: string)
        F.clear_tasks_now(me)
        if x ~= nil and y ~= nil and z ~= nil then
            local gz = F.ground_z(x, y)
            F.set_coords(me, x, y, (gz or z) + 1.0)
        end
    end
    if ufo.prop ~= nil then
        pcall(vise.native.call, "ENTITY::DETACH_ENTITY", "h,b,b->", ufo.prop, false, false)
        F.delete(ufo.prop :: string)
    end
    if heli ~= nil then
        F.delete(heli :: string)
    end
    L.log("ufo off (" .. reason .. ")")
    ufo.heli, ufo.prop = nil, nil
end

local function ufo_start()
    local me = L.ped()
    if me == nil then
        L.notify("Not possible right now")
        L.set(R.ufo, false)
        return
    end
    local x, y, z = L.front(7)
    local hd = L.heading(me) or 0
    if x == nil or y == nil or z == nil then
        L.set(R.ufo, false)
        return
    end
    local gz = F.ground_z(x, y)
    if gz ~= nil and math.abs(gz - z) < 6 then
        z = gz
    end
    local heli, why = F.spawn_vehicle(HELI_MODEL, x, y, z + 1.0, hd)
    if heli == nil then
        L.notify("Fly UFO: " .. tostring(why))
        L.set(R.ufo, false)
        return
    end
    F.protected[heli] = "ufo"
    L.track(heli, "fun.ufo", true)
    if R.ufo.value ~= true then
        F.delete(heli)
        return
    end
    ufo.heli = heli
    local hx, hy, hz = L.coords(heli)
    if hx ~= nil and hy ~= nil and hz ~= nil then
        local prop = F.spawn_object(UFO_MODEL, hx, hy, hz + 4, false, 8000)
        if prop ~= nil then
            F.protected[prop] = "ufo"
            L.track(prop, "fun.ufo", true)
            ufo.prop = prop
            F.collision(prop, false)
            pcall(vise.native.call, "ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->",
                prop, heli, 0, 0.0, 0.0, 0.6, 0.0, 0.0, 0.0, false, false, false, false, 2)
            L.log("ufo attached to heli")
        else
            L.log("ufo: the UFO model did not come, flying the heli")
        end
    end
    if R.ufo.value ~= true then
        ufo_clear("switched off while spawning")
        return
    end
    F.visible(heli, false)
    pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", me, heli, -1)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", heli, true, true, false)
    F.visible(me, false)
    L.log("ufo on")
end

local function ufo_tick()
    local now = F.now()
    if now < ufo.at then
        return
    end
    ufo.at = now + 0.5
    if ufo.heli == nil then
        return
    end
    local heli = ufo.heli :: string
    if not F.exists(heli) or F.is_dead(heli) then
        L.set(R.ufo, false)
        return
    end
    F.visible(heli, false)
    local me = L.ped()
    if me ~= nil then
        F.visible(me, L.vehicle(me) ~= heli)
    end
end

----------------------------------------------------------------------------- build

function M.build(Lapi: any, rows: any, sp: any, guards: any)
    L = Lapi
    R = rows
    SP = sp
    G = guards

    -- Chaos & Zombies (World Menu > Chaos & Zombies)
    local ch = L.page("fun_chaos", "Chaos & Zombies")
    R.chaos = ch:toggle({
        label = "Chaos mode",
        default = false,
        help = "A random chaos event every 'Chaos every (s)' seconds.",
        on_enable = function(_row: any)
            chaos_next = F.now() + 1
        end,
        on_tick = function(_dt: number, _row: any)
            chaos_tick()
        end,
        on_disable = function(_row: any)
            if R.no_gravity.value ~= true then
                float_off()
            end
        end,
    })
    R.chaos_every = ch:slider({
        label = "Chaos every (s)",
        min = 5,
        max = 120,
        step = 5,
        default = 20,
        unit = " s",
        help = "Time between chaos events.",
    })
    R.ped_chaos = ch:list({
        label = "Ped chaos",
        items = { "Off", "Riot", "Aggressive", "Purge" },
        default = 1,
        help = "Nearby peds riot, turn aggressive or purge (fight everyone).",
        on_change = function(idx: number, _item: any, _row: any)
            ped_chaos_at = 0
            if idx == 1 then
                ped_chaos_off()
            end
        end,
    })
    ch:action({
        label = "Arm nearby peds",
        help = "Gives weapons to nearby peds.",
        on_select = function(_row: any)
            local n = 0
            local list = peds_near(40, 24, { alive = true, humans = true })
            for _, p in ipairs(list) do
                if F.give_weapon(p.h, ARM_GUNS[math.random(1, #ARM_GUNS)]) then
                    n += 1
                end
            end
            L.wait(600)
            for _, p in ipairs(list) do
                if F.exists(p.h) then
                    pcall(vise.native.call, "WEAPON::_SET_PED_INFINITE_AMMO_ALL", "h,b->", p.h, true)
                end
            end
            L.notify("Arm nearby peds: " .. tostring(n))
        end,
    })
    R.massacre = ch:toggle({
        label = "Massacre",
        default = false,
        help = "Nearby peds are armed and kill each other.",
        on_tick = function(_dt: number, _row: any)
            massacre_tick()
        end,
        on_disable = function(_row: any)
            massacre_off()
        end,
    })
    R.jump = ch:toggle({
        label = "Jump-around",
        default = false,
        help = "Nearby peds keep jumping.",
        on_tick = function(_dt: number, _row: any)
            jump_tick()
        end,
    })
    R.blasts = ch:list({
        label = "Waypoint blasts",
        items = { "Off", "Visible", "Invisible" },
        default = 1,
        help = "Explosions keep going off at the map waypoint: visible or invisible.",
        on_change = function(_idx: number, _item: any, _row: any)
            blast_at = 0
        end,
    })
    R.gore = ch:list({
        label = "Blood & gore",
        items = { "Game", "No blood", "Extra gore" },
        default = 1,
        help = "No blood (no blood marks) or extra gore (more blood).",
        on_change = function(_idx: number, _item: any, _row: any)
            blood_reset()
        end,
    })
    R.fans = ch:toggle({
        label = "Fans around me",
        default = false,
        help = "Up to 8 nearby peds gather around you as fans.",
        on_tick = function(_dt: number, _row: any)
            fans_tick()
        end,
        on_disable = function(_row: any)
            fans_off()
        end,
    })
    ch:separator("Mayhem")
    ch:action({
        label = "Launch everything into the sky",
        instant = true,
        help = "Launches every nearby ped, vehicle and Spooner object upward once.",
        on_select = function(_row: any)
            launch_everything(60)
        end,
    })
    R.launch_loop = ch:toggle({
        label = "Launch everything (loop)",
        default = false,
        help = "Keeps launching everything around you.",
        on_tick = function(_dt: number, _row: any)
            local now = F.now()
            if now >= launch_loop_at then
                launch_loop_at = now + 2
                launch_everything(60)
            end
        end,
    })
    ch:action({
        label = "Nuke the waypoint",
        help = "Rings of explosions and a final shock wave at the map waypoint.",
        on_select = function(_row: any)
            nuke_waypoint()
        end,
    })
    ch:separator("Lightning")
    ch:action({
        label = "Lightning strike (aim)",
        instant = true,
        help = "Lightning strikes where you aim.",
        on_select = function(_row: any)
            local x, y, z = F.aim_point(500)
            if x ~= nil and y ~= nil and z ~= nil then
                strike(x, y, z)
            end
        end,
    })
    R.storm = ch:toggle({
        label = "Lightning storm",
        default = false,
        help = "Random lightning strikes around you.",
        on_tick = function(_dt: number, _row: any)
            storm_tick()
        end,
    })
    ch:separator("Zombies")
    R.zombie = ch:toggle({
        label = "Zombie mode",
        default = false,
        help = "Zombies come for you.",
        on_tick = function(_dt: number, _row: any)
            zombie_tick()
        end,
        on_disable = function(_row: any)
            zombies_off()
        end,
    })
    R.zombies = ch:slider({
        label = "Zombies",
        id = "Zombies count",
        min = 1,
        max = 24,
        step = 1,
        default = 10,
        help = "How many zombies at once (1-24).",
    })

    -- Sky & Physics (World Menu > Sky & Physics)
    local ws = L.page("fun_world", "Sky & Physics")
    R.no_gravity = ws:toggle({
        label = "No gravity (nearby)",
        default = false,
        help = "Peds and vehicles around you float.",
        on_tick = function(_dt: number, _row: any)
            float_tick(40)
        end,
        on_disable = function(_row: any)
            float_off()
        end,
    })
    R.meteor = ws:toggle({
        label = "Meteor shower",
        default = false,
        help = "Burning rocks fall around you and explode.",
        on_tick = function(_dt: number, _row: any)
            meteor_tick()
        end,
        on_disable = function(_row: any)
            meteors_off()
        end,
    })
    R.fireworks = ws:toggle({
        label = "Fireworks",
        default = false,
        help = "Fireworks around you.",
        on_tick = function(_dt: number, _row: any)
            firework_tick()
        end,
    })
    R.money = ws:toggle({
        label = "Money rain",
        default = false,
        help = "Cash bags fall from the sky: walk into one to take it.",
        on_tick = function(_dt: number, _row: any)
            money_tick()
        end,
        on_disable = function(_row: any)
            money_off()
        end,
    })
    ws:separator("Black hole")
    R.hole = ws:toggle({
        label = "Black hole",
        id = "Black hole toggle",
        default = false,
        help = "A black hole near you pulls in peds, cars and objects.",
        on_enable = function(_row: any)
            place_hole()
            hole.well_at = 0
        end,
        on_tick = function(_dt: number, _row: any)
            hole_tick()
        end,
        on_disable = function(_row: any)
            hole_off()
        end,
        on_change = function(on: boolean, _row: any)
            local other = sibling("weap_fun_guns", "Black hole", "toggle")
            if other ~= nil and other ~= R.hole then
                L.set(other, on)
            end
        end,
    })
    R.hole_strength = ws:slider({
        label = "Black hole strength",
        min = 1,
        max = 10,
        step = 1,
        default = 5,
        help = "Pull strength of the black hole.",
        on_change = function(v: number, _row: any)
            local other = sibling("weap_fun_guns", "Black hole strength", "slider")
            if other ~= nil and other ~= R.hole_strength then
                L.set(other, v)
            end
        end,
    })
    R.hole_pulls = ws:list({
        label = "Black hole pulls",
        items = { "Everything", "Vehicles", "People", "Animals", "Objects" },
        default = 1,
        help = "What the black hole pulls: everything, vehicles, people, animals or objects.",
        on_change = function(idx: number, _item: any, _row: any)
            if R.hole.value == true then
                hole_release() -- what it no longer pulls falls again
                hole.scan_at = 0
            end
            local other = sibling("weap_fun_guns", "Black hole pulls", "list")
            if other ~= nil and other ~= R.hole_pulls then
                L.set(other, idx)
            end
        end,
    })
    R.hole_dist = ws:slider({
        label = "Black hole distance",
        min = 10,
        max = 80,
        step = 5,
        default = 25,
        help = "How far in front of you the black hole sits (m).",
        on_change = function(v: number, _row: any)
            if R.hole.value == true and R.hole_aim.value ~= true then
                place_hole()
                hole.well_at = 0
            end
            local other = sibling("weap_fun_guns", "Black hole distance", "slider")
            if other ~= nil and other ~= R.hole_dist then
                L.set(other, v)
            end
        end,
    })
    R.hole_aim = ws:toggle({
        label = "Black hole follows aim",
        default = false,
        help = "The black hole moves to where you aim.",
    })
    ws:separator("Bouncy")
    R.bouncy = ws:toggle({
        label = "Bouncy mode",
        default = false,
        help = "Nearby cars and people bounce on the beat.",
        on_tick = function(_dt: number, _row: any)
            bouncy_tick()
        end,
    })
    R.bouncy_strength = ws:slider({
        label = "Bouncy strength (%)",
        min = 10,
        max = 100,
        step = 10,
        default = 60,
        unit = " %",
        help = "Bouncy mode strength.",
    })

    -- Alien & UFO (World Menu > Alien & UFO)
    local uf = L.page("fun_ufo", "Alien & UFO")
    uf:separator("Models")
    uf:action({
        label = "Ufo Abduction Cattle",
        help = "Turns you into the UFO-abduction cow.",
        on_select = function(_row: any)
            become(COW_MODEL)
        end,
    })
    uf:action({
        label = "Back to my character",
        help = "Back to Jason / Lucia's own model, outfit and face.",
        on_select = function(_row: any)
            back_home()
        end,
    })
    uf:separator("UFO")
    R.ufo = uf:toggle({
        label = "Fly UFO",
        default = false,
        help = "The game's UFO on an invisible helicopter you fly; you are invisible while flying.",
        on_enable = function(_row: any)
            L.run("Fly UFO", ufo_start)
        end,
        on_tick = function(_dt: number, _row: any)
            ufo_tick()
        end,
        on_disable = function(_row: any)
            ufo_clear("switched off")
        end,
    })
    uf:separator("Screen effects")
    uf:submenu("UFO effects", "post_effect_list", {
        param = 196608, -- the UFO effects group (3 << 16), as the PS5 row
        help = "Opens the screen-effect list on the UFO effects group.",
    })
    uf:action({
        label = "Clear effect",
        instant = true,
        help = "Clears the active screen effect.",
        on_select = function(_row: any)
            clear_screen_effect()
        end,
    })
end

----------------------------------------------------------------------------- ticks / reset / unload

function M.tick(_dt: number)
    boost_tick()
    ped_chaos_tick()
    blood_tick()
    blasts_tick()
end

-- Weapon > Fun guns > Black hole: a shot moves the one black hole to the impact point.
-- Returns false when Sky & Physics > Black hole is off (the weapon section then pulls on its own).
function M.move_hole(x: number, y: number, z: number): boolean
    if R.hole == nil or R.hole.value ~= true then
        return false
    end
    hole.x, hole.y, hole.z = x, y, z + 1.5
    hole.well_at = 0
    return true
end

function M.disable_all()
    L.set(R.ped_chaos, 1)
    L.set(R.gore, 1)
    L.set(R.blasts, 1)
    ped_chaos_off()
    blood_reset()
end

function M.unload(reason: string)
    ped_chaos_off()
    blood_reset()
    massacre_off()
    fans_off()
    table.clear(boosts)
    if reason == "removed" and swap.orig ~= nil and F.exists(swap.orig :: string) then
        -- the menu goes away while you are the cow: back to the story ped at once (no waits here)
        local orig = swap.orig :: string
        local cur = L.ped()
        local x, y, z = L.coords(cur)
        hide_story_ped(orig, false)
        if x ~= nil and y ~= nil and z ~= nil then
            F.set_coords(orig, x, y, z)
        end
        local ok, done = pcall(vise.native.call, "PLAYER::_CHANGE_PLAYER_TO_PED", "i32,h,b,b,b->b",
            L.player_index() or 0, orig, true, false, false)
        L.untrack(orig)
        if swap.body ~= nil then
            local body = swap.body :: string
            L.untrack(body)
            if ok and done == true and body ~= orig then
                -- not deleted on the swap's own tick (crash risk): handed back to the game
                L.release(body)
            end
        end
        swap.orig, swap.body = nil, nil
    end
end

return M
