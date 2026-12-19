--!strict
-- Leonida Menu (PC) - section "fun": Bodyguard Menu (v0.7 page "bodyguards", PS5 0x42) and
-- Outfits per bodyguard ("bg_outfits", PS5 0xfa). The other Bodyguard subpages (Vehicle convoy,
-- Other peds, Spawn and attackers, Player actions) are in fun_guards_more.luau, built from here,
-- so fun.luau keeps its interface: G.build, G.handles, G.is_guard, G.picking, G.set_model,
-- G.tick, G.pick_tick, G.rebuild_from_tracked, G.unload.
-- No natives while loading or in build(). Row notes: docs/sections_v07/bodyguards.md.
--
-- Guard setup follows VISE Menu trainer.cpp configure_bodyguard (MIT): the player's ped group,
-- the player's relationship group as group and home group, 1.0.2.1 ped config flags 7, 31, 33,
-- 41, 59, 222, combat attributes, accuracy, keep task. Following uses the game's
-- TASK_FOLLOW_TO_OFFSET_OF_ENTITY with one offset per formation slot (Kerosene engine_vicehook.cpp
-- follow: pace, -1, 0.75, TRUE ...); fighting uses TASK_COMBAT_PED (Kerosene bodyguards / riot).
--
-- Other sections reach the guards through L.shared.guards (also L.fun.guards once fun is up):
--   all() -> { handle }                 living guards, numbered 1..n in this order
--   by_index(n) -> handle?              guard n (1-based) of all()
--   count() -> number
--   anim_targets() / dress_targets() / supply_targets() -> { handle }
--                                        the guard picked by "Target guard", "Guard to dress",
--                                        "Guard to use them" (0 = all)
--   wardrobe_targets(param) -> { handle } a Wardrobe opened from here: param 0x20000 = "Guard to
--                                        dress", 0x100000 = all, (0x11 + i) << 16 = guard i + 1
--   note_outfit(handle, label)           the Wardrobe names the outfit it put on a guard
--   outfit_label(handle) -> string       shown on "Bodyguard N: <outfit>"
--   convoy_pick_active() -> boolean      Spawn Vehicle was opened from Vehicle convoy
--   convoy_add(vehicle) -> boolean       add a vehicle to the convoy (the spawner may call it)
--   attackers() -> { handle }            living peds of Spawn and attackers
--   is_menu_ped(handle) -> boolean       a guard or a ped of Other peds / Spawn and attackers
-- L.fun.bodyguards / L.shared.bodyguards (fun.luau -> G.handles) give every guard, and the
-- "Target guard" pick while Animations was opened from here (Play on = My bodyguards).

local F = require("leonida/sections/fun_lib")
local X = require("leonida/sections/fun_guards_more")

local G = {}

local L: any = nil
local R: any = {}

-- Row icons: the v0.7 hash goes in opts.icon_hash; the engine draws text glyphs (opts.icon), so a
-- glyph is set only when the core offers a hash -> glyph hook (L.icon_glyph / L.icon_for / L.icon).
local function ic(hash: number): string?
    if L == nil then
        return nil
    end
    -- the glyph hook names other sections use (none of them is in the core yet)
    for _, hook in ipairs({ "icon_glyph", "icon_for", "icon" }) do
        local fn = L[hook]
        if type(fn) == "function" then
            local ok, g = pcall(fn, if hook == "icon_glyph" then string.format("0x%x", hash) else hash)
            if ok and type(g) == "string" and g ~= "" then
                return g
            end
        end
    end
    return nil
end

export type Guard = {
    h: string,
    blip: number?,
    slot: number,
    task_at: number, -- when the last follow / vehicle task was given
    task_key: string, -- what that task was (re-given when it changes)
    seat: number?, -- seat it was sent to
    dead_at: number?,
    outfit: string?, -- outfit name the Wardrobe reported
}

G.list = {} :: { Guard }
G.model = "s_m_x_privatesecuritybodyguard_00" -- the PS5 menu's first guard model (v0.7 string table)
G.custom_weapon = nil :: { name: string, hash: number }?

local MAX_GUARDS = 16

-- Weapon list: the PS5 labels with the 1.0.2.1 item keys (VISE Menu weapon_catalog.hpp).
-- Spawn and attackers uses the same list.
local WEAPONS: { { any } } = {
    { "None", 0 },
    { "Girardi ES9", 0x362C337E },
    { "AdB PD-90", 0x78F78BAD },
    { "Fortune & Son Moreland 850", 0xF238661C },
    { "Duke 556", 0x298D4E30 },
    { "Kozlov KZ-59", 0x5DD5E66D },
    { "AdB M350", 0xD1882243 },
}
G.WEAPONS = WEAPONS

-- "Type weapon name for guards": the guns of the 1.0.2.1 catalog (VISE Menu weapon_catalog.hpp)
local ALL_GUNS = [[
0x63701876|Duke 1922;0xB46F4EFE|Girardi ES18;0x362C337E|Girardi ES9;0x5875B5DC|Klose K17;0x58A6DAA2|Klose K17 MCD;
0x7F0243FE|Pistol;0x63900E61|Duke Mustang .357;0x78F78BAD|AdB PD-90;0xF238661C|Fortune & Son Moreland 850;
0x2E40179C|Girardi AZ1200;0xA4C51AAE|Girardi Super400;0x218CBD7D|Girardi Verro;0x62315124|Kozlov KVGA-12;
0xE33BF980|Shotgun;0x298D4E30|Duke 556;0x01B42DD9|Kozlov Hind;0x5DD5E66D|Kozlov KZ-59;0xA13BCF8E|Assault Rifle;
0xD1882243|AdB M350 Combat MG;0x5DDF8E20|Hauners H-AT (Homing)
]]

local gun_table: { { any } }? = nil

local function guns(): { { any } }
    if gun_table == nil then
        local t = {}
        for part in string.gmatch(ALL_GUNS, "[^;]+") do
            local hex, name = string.match(part, "^%s*0x(%x+)|(.-)%s*$")
            if hex ~= nil and name ~= nil then
                table.insert(t, { name, tonumber(hex, 16) })
            end
        end
        gun_table = t
    end
    return gun_table :: { { any } }
end

-- Formations: offsets (x right, y forward) of slot i of n at spacing s
local function slot_offset(form: number, i: number, n: number, s: number): (number, number)
    local k = math.floor((i - 1) / 2) + 1
    local side = if i % 2 == 1 then -1 else 1
    if form == 2 then -- Line behind
        return (i - (n + 1) / 2) * s, -s
    elseif form == 3 then -- Single file
        return 0, -i * s
    elseif form == 4 then -- V / wedge
        return side * k * s * 0.8, -k * s
    elseif form == 5 then -- Circle around me
        local a = (i - 1) / math.max(n, 1) * F.TWO_PI
        return math.sin(a) * (s + 1), math.cos(a) * (s + 1)
    elseif form == 6 then -- Side by side
        return side * k * s, 0
    end
    -- Loose: staggered behind and to the sides
    return side * (0.6 + 0.5 * k) * s, -(0.5 + 0.7 * k) * s
end

-- Living guards. A guard you control (Self > Possess) is your ped now: it is left out, so no
-- follow / combat task, seat, kill or outfit row ever goes to the player's own ped.
local function live(): { Guard }
    local out = {}
    local me = if L ~= nil then L.ped() else nil
    for _, g in ipairs(G.list) do
        if g.h ~= me and F.exists(g.h) and not F.is_dead(g.h) then
            table.insert(out, g)
        end
    end
    return out
end
G.live = live

-- every living guard, numbered 1..n in this order (Bodyguard N)
function G.handles_all(): { string }
    local out = {}
    for _, g in ipairs(live()) do
        table.insert(out, g.h)
    end
    return out
end

local function pick(n: number): { string }
    local hs = G.handles_all()
    if n <= 0 then
        return hs
    end
    local h = hs[n]
    return if h ~= nil then { h } else {}
end

function G.anim_targets(): { string }
    return pick(if R.anim_target ~= nil then R.anim_target.value else 0)
end

function G.dress_targets(): { string }
    return pick(if R.dress ~= nil then R.dress.value else 0)
end

function G.supply_targets(): { string }
    return pick(if R.supply ~= nil then R.supply.value else 0)
end

local ANIM_PAGES = {
    animations = true, anim_list = true, anim_favorites = true, anim_playing = true, anim_face_scenarios = true,
}

-- fun.luau's L.fun.bodyguards / L.shared.bodyguards: every living guard, except while an Animations
-- page opened from the Bodyguard Menu is up: then the "Target guard (0 = all)" pick, so Animations
-- "Play on = My bodyguards" plays on that guard only. (The Wardrobe indexes L.shared.bodyguards()
-- for "Bodyguard N", so it must see all guards.)
function G.handles(): { string }
    if L ~= nil and L.is_open() and R.anim_target ~= nil and R.anim_target.value > 0 then
        local seen_bg = false
        for _, f in ipairs(L.state.stack) do
            if f.page == "bodyguards" then
                seen_bg = true
            elseif seen_bg and ANIM_PAGES[f.page] then
                return G.anim_targets()
            end
        end
    end
    return G.handles_all()
end

function G.is_guard(h: string): boolean
    for _, g in ipairs(G.list) do
        if g.h == h then
            return true
        end
    end
    return false
end

local function guard_of(h: string): Guard?
    for _, g in ipairs(G.list) do
        if g.h == h then
            return g
        end
    end
    return nil
end

local function weapon_choice(): (number, string)
    if G.custom_weapon ~= nil and R.weapon.value > #WEAPONS then
        local c = G.custom_weapon :: { name: string, hash: number }
        return c.hash, c.name
    end
    -- (a typed weapon lost to a hot reload leaves the row past the list: the default, Duke 556)
    local w = WEAPONS[R.weapon.value] or WEAPONS[5]
    return w[2] :: number, w[1] :: string
end
G.weapon_choice = weapon_choice

local function arm(h: string, weapon: number)
    if weapon == 0 then
        return
    end
    if F.give_weapon(h, weapon) then
        pcall(vise.native.call, "WEAPON::_SET_PED_INFINITE_AMMO_ALL", "h,b->", h, true)
        F.later(0.6, function()
            if F.exists(h) then
                F.equip(h, weapon)
            end
        end)
    end
end
G.arm = arm

local made_group: string? = nil -- the group this menu made when the player had none (made once)

local function group_exists(grp: any): boolean
    if not F.handle_ok(grp) then
        return false
    end
    local okx, yes = pcall(vise.native.call, "PED::DOES_GROUP_EXIST", "h->b", grp)
    return okx and yes == true
end

local function player_group(me: string): string?
    local ok, grp = pcall(vise.native.call, "PED::GET_PED_GROUP_INDEX", "h->h", me)
    if ok and group_exists(grp) then
        return grp
    end
    -- the game's group pool is small: one group of our own, reused for every guard
    if made_group == nil or not group_exists(made_group) then
        made_group = nil
        local okc, made = pcall(vise.native.call, "PED::CREATE_GROUP", "i32->h", 0)
        if okc and F.handle_ok(made) then
            made_group = made
        end
    end
    if made_group ~= nil then
        pcall(vise.native.call, "PED::SET_PED_AS_GROUP_LEADER", "h,h,b->", me, made_group, true)
    end
    return made_group
end

-- the player's relationship group (friends of the player), 0 when unknown
local function my_rel(me: string): number
    local ok, rel = pcall(vise.native.call, "PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", me)
    if ok and type(rel) == "number" then
        return rel
    end
    return 0
end
G.my_rel = my_rel

-- puts a ped on the player's side (relationship group, no wanted level, never attacks friends)
function G.befriend(h: string, me: string)
    local rel = my_rel(me)
    if rel ~= 0 then
        pcall(vise.native.call, "PED::SET_PED_RELATIONSHIP_GROUP_DEFAULT_HASH", "h,u32->", h, rel)
        pcall(vise.native.call, "PED::SET_PED_RELATIONSHIP_GROUP_HASH", "h,u32->", h, rel)
    end
    pcall(vise.native.call, "PED::SET_PED_CONFIG_FLAG", "h,i32,b->", h, 7, true) -- don't influence wanted level
    pcall(vise.native.call, "PED::SET_PED_CONFIG_FLAG", "h,i32,b->", h, 31, true) -- keep relationship group
    pcall(vise.native.call, "PED::SET_PED_CONFIG_FLAG", "h,i32,b->", h, 33, false) -- never attack friends
    pcall(vise.native.call, "PED::SET_PED_KEEP_TASK", "h,b->", h, true)
end

-- VISE Menu trainer.cpp configure_bodyguard, 1.0.2.1 flag ids (natives.hpp ped_config_flag)
local function configure(h: string, me: string)
    local grp = player_group(me)
    if grp ~= nil then
        pcall(vise.native.call, "PED::SET_GROUP_SEPARATION_RANGE", "h,f32->", grp, 250.0)
        pcall(vise.native.call, "PED::SET_PED_AS_GROUP_MEMBER", "h,h->", h, grp)
        pcall(vise.native.call, "PED::SET_PED_CAN_TELEPORT_TO_GROUP_LEADER", "h,h,b->", h, grp, true)
    end
    G.befriend(h, me)
    pcall(vise.native.call, "PED::SET_PED_CONFIG_FLAG", "h,i32,b->", h, 41, false) -- ride with the player's group
    pcall(vise.native.call, "PED::SET_PED_CONFIG_FLAG", "h,i32,b->", h, 59, true) -- no explosion reactions
    pcall(vise.native.call, "PED::SET_PED_CONFIG_FLAG", "h,i32,b->", h, 222, true) -- never leaves the group
    pcall(vise.native.call, "PED::SET_PED_FLEE_ATTRIBUTES", "h,i32,b->", h, 0, false)
    for _, a in ipairs({ 6, 7, 36, 38, 42, 43, 107 }) do
        pcall(vise.native.call, "PED::SET_PED_COMBAT_ATTRIBUTES", "h,i32,b->", h, a, true)
    end
    pcall(vise.native.call, "PED::SET_PED_COMBAT_ATTRIBUTES", "h,i32,b->", h, 8, false)
    pcall(vise.native.call, "PED::SET_PED_COMBAT_ATTRIBUTES", "h,i32,b->", h, 65, false)
    pcall(vise.native.call, "PED::SET_PED_COMBAT_ABILITY", "h,i32->", h, 2)
    pcall(vise.native.call, "PED::SET_PED_ACCURACY", "h,i32->", h, 80)
    if R.invincible.value == true then
        F.invincible(h, true)
    end
end
G.configure = configure

local function add_guard(h: string)
    local g: Guard = { h = h, blip = nil, slot = #G.list + 1, task_at = -100, task_key = "", seat = nil, dead_at = nil, outfit = nil }
    table.insert(G.list, g)
    F.protected[h] = "guard"
    L.track(h, "fun.guard", true)
    g.blip = F.add_blip(h, F.COLOR_YELLOW)
    if g.blip ~= nil then
        L.log(string.format("guard %d entity blip %d", g.slot, g.blip :: number))
    end
end
G.add_guard = add_guard

function G.room(): number
    return MAX_GUARDS - #G.list
end

local function remove_guard(g: Guard)
    F.remove_blip(g.blip)
    g.blip = nil
    F.protected[g.h] = nil
    local i = table.find(G.list, g)
    if i ~= nil then
        table.remove(G.list, i)
    end
end

local function reslot()
    for i, g in ipairs(G.list) do
        if g.slot ~= i then
            g.slot = i
            g.task_key = ""
        end
    end
end

function G.rebuild_from_tracked()
    for _, h in ipairs(L.tracked("fun.guard")) do
        if not G.is_guard(h) and F.exists(h) then
            add_guard(h)
        end
    end
    X.rebuild_from_tracked()
end

----------------------------------------------------------------------------- spawning

local function spawn_guards()
    local me = L.ped()
    if me == nil then
        L.notify("Not possible right now")
        return
    end
    local count = R.count.value
    local weapon = weapon_choice()
    local made = 0
    for i = 1, count do
        if #G.list >= MAX_GUARDS then
            L.notify("Bodyguards: " .. tostring(MAX_GUARDS) .. " at most")
            break
        end
        local x0, y0, z0 = L.coords(me)
        local hd = L.heading(me) or 0
        if x0 == nil or y0 == nil or z0 == nil then
            break
        end
        local ox, oy = slot_offset(R.formation.value, #G.list + 1, #G.list + 1, R.spacing.value)
        oy -= 1.5
        -- entity frame -> world (heading in radians; forward = (-sin, cos))
        local fx, fy = -math.sin(hd), math.cos(hd)
        local rx, ry = fy, -fx
        local x, y = x0 + rx * ox + fx * oy, y0 + ry * ox + fy * oy
        local gz = F.ground_z(x, y)
        local z = if gz ~= nil and math.abs(gz - z0) < 4 then gz else z0
        L.log(string.format("pd spawn: guard %d n %d model %s cap %d", i, count, G.model, MAX_GUARDS))
        local h, why = F.spawn_ped(G.model, x, y, z + 0.3, hd)
        if h == nil then
            L.notify("Spawn bodyguard(s): " .. tostring(why))
            break
        end
        configure(h, me)
        arm(h, weapon)
        add_guard(h)
        made += 1
    end
    L.log(string.format("pd spawn end: made %d", made))
    if made > 0 then
        L.notify("Bodyguards: " .. tostring(#live()))
    end
end

----------------------------------------------------------------------------- per-tick behaviour

local fight = { target = nil :: string?, since = 0, check_at = 0, held = nil :: string? }
local hold = { shot_at = -100 }
local last_vehicle: string? = nil
local tick_at = 0
local last_me: string? = nil

-- the guards' current foe (the attack dogs of Spawn and attackers follow it too)
function G.target(): string?
    return fight.target
end

-- "Follow me" is on (the convoy seats guards only then)
function G.following(): boolean
    return R.follow ~= nil and R.follow.value == true
end

local function follow_task(g: Guard, me: string, n: number, now: number, force: boolean)
    local ox, oy = slot_offset(R.formation.value, g.slot, n, R.spacing.value)
    local key = string.format("f%d:%.1f:%.1f", R.formation.value, ox, oy)
    if not force and g.task_key == key and now - g.task_at < 8 then
        return
    end
    g.task_key = key
    g.task_at = now
    pcall(vise.native.call, "TASK::TASK_FOLLOW_TO_OFFSET_OF_ENTITY", "h,h,v3,f32,i32,f32,b,b,b,b,b->",
        g.h, me, ox, oy, 0.0, 2.0, -1, 0.75, true, false, false, false, false)
end

local function seat_free(v: string, seat: number): boolean
    local ok, yes = pcall(vise.native.call, "VEHICLE::IS_VEHICLE_SEAT_FREE", "h,i32->b", v, seat)
    return ok and yes == true
end

local function in_vehicle(g: Guard, v: string): boolean
    local ok, yes = pcall(vise.native.call, "PED::IS_PED_IN_VEHICLE", "h,h,b,b,b->b", g.h, v, false, false, false)
    return ok and yes == true
end

local function behind_player(me: string, dist: number): (number?, number?, number?)
    local x, y, z = L.coords(me)
    local fx, fy = L.forward(me)
    if x == nil or y == nil or z == nil or fx == nil or fy == nil then
        return nil, nil, nil
    end
    return x - fx * dist, y - fy * dist, z
end

local function vehicle_tick(guards: { Guard }, me: string, veh: string, now: number)
    local okm, maxp = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_MAX_NUMBER_OF_PASSENGERS", "h->i32", veh)
    local seats = if okm and type(maxp) == "number" then math.clamp(maxp, 0, 15) else 3
    -- a free seat goes to one guard per pass (two guards sent to the same seat fight over it)
    local taken: { [number]: boolean } = {}
    for _, g in ipairs(guards) do
        if not in_vehicle(g, veh) then
            local seat: number? = nil
            if g.seat ~= nil and not taken[g.seat :: number] and seat_free(veh, g.seat :: number) then
                seat = g.seat
            else
                for s = 0, seats - 1 do
                    if not taken[s] and seat_free(veh, s) then
                        seat = s
                        break
                    end
                end
            end
            if seat ~= nil then
                taken[seat :: number] = true
            end
            local gx, gy, gz = L.coords(g.h)
            local vx, vy, vz = L.coords(veh)
            local d = if gx ~= nil and vx ~= nil then F.dist(gx :: number, gy :: number, gz :: number, vx :: number, vy :: number, vz :: number) else 999
            if seat ~= nil then
                local key = "v" .. tostring(seat)
                if d > 25 then
                    pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", g.h, veh, seat)
                    g.task_key = key
                    g.seat = seat
                elseif g.task_key ~= key or now - g.task_at > 10 then
                    g.task_key = key
                    g.task_at = now
                    g.seat = seat
                    L.log_once(string.format("guard-enter-%d-%d", g.slot, seat :: number),
                        string.format("guard %d enter vehicle seat %d of %d", g.slot, seat :: number, seats))
                    pcall(vise.native.call, "TASK::TASK_ENTER_VEHICLE", "h,h,i32,i32,f32,i32->", g.h, veh, 10000, seat, 2.0, 1)
                end
            else
                if g.task_key ~= "run" or now - g.task_at > 5 then
                    g.task_key = "run"
                    g.task_at = now
                    L.log_once("guard-noseat-" .. g.slot, string.format("guard %d: no free seat, running after the vehicle", g.slot))
                    pcall(vise.native.call, "TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", g.h, veh, -1, 5.0, 3.0)
                end
                if d > 80 then
                    local bx, by, bz = behind_player(me, 20)
                    if bx ~= nil and by ~= nil and bz ~= nil then
                        F.set_coords(g.h, bx, by, bz)
                        L.log(string.format("guard %d %d m behind: placed 20 m behind the player", g.slot, math.floor(d)))
                    end
                end
            end
        end
    end
end

local function foot_tick(guards: { Guard }, me: string, now: number, force: boolean)
    local x0, y0, z0 = L.coords(me)
    if x0 == nil or y0 == nil or z0 == nil then
        return
    end
    for _, g in ipairs(guards) do
        local cv = X.convoy_car_of(g.h)
        if cv ~= nil and in_vehicle(g, cv :: string) then
            -- out of the convoy car: you are on foot
            if g.task_key ~= "leave" or now - g.task_at > 6 then
                g.task_key = "leave"
                g.task_at = now
                L.log_once("convoy-leave-" .. g.slot, string.format("r46b convoy: guard %d leaves its car", g.slot))
                pcall(vise.native.call, "TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", g.h, 0, 0)
            end
        elseif last_vehicle ~= nil and F.exists(last_vehicle :: string) and in_vehicle(g, last_vehicle :: string) then
            -- out of the vehicle the player left
            if g.task_key ~= "leave" then
                g.task_key = "leave"
                g.task_at = now
                pcall(vise.native.call, "TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", g.h, 0, 0)
            end
        else
            local gx, gy, gz = L.coords(g.h)
            local d = if gx ~= nil then F.dist(gx :: number, gy :: number, gz :: number, x0 :: number, y0 :: number, z0 :: number) else 0
            if d > 60 then
                local bx, by, bz = behind_player(me, 20)
                if bx ~= nil and by ~= nil and bz ~= nil then
                    F.clear_tasks_now(g.h)
                    F.set_coords(g.h, bx, by, bz)
                    g.task_key = ""
                    L.log(string.format("guard %d %d m behind: placed 20 m behind the player", g.slot, math.floor(d)))
                end
            else
                -- stuck = standing well outside its formation slot (Circle / wide spacing put the
                -- slot itself several metres away, so the slot distance is the baseline)
                local ox, oy = slot_offset(R.formation.value, g.slot, #guards, R.spacing.value)
                local stuck = d > math.sqrt(ox * ox + oy * oy) + 4 and F.speed(g.h) < 0.3 and now - g.task_at > 4
                follow_task(g, me, #guards, now, force or stuck)
            end
        end
    end
end

local function valid_target(t: string?, me: string): boolean
    if not (t ~= nil and F.exists(t :: string) and t ~= me and F.is_ped(t :: string) and not F.is_dead(t :: string)
        and not G.is_guard(t :: string) and not X.is_friend(t :: string)) then
        return false
    end
    if X.is_ours(t :: string) then
        -- an attacker of Spawn and attackers (friends were left out above). An enemy clone has your
        -- model and may share your relationship group, so the group test below must not skip it
        return true
    end
    -- never a ped of your own relationship group (befriended peds, a companion who bumped or
    -- grazed you, or one you aim past): the guards would kill your own side
    local rel = my_rel(me)
    if rel ~= 0 then
        local ok, trel = pcall(vise.native.call, "PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", t)
        if ok and trel == rel then
            return false
        end
    end
    return true
end

-- "Max chase distance (m)": a foe further than this from the player is dropped (0 = no limit)
local function within_chase(me: string, t: string): boolean
    local maxd = if R.chase ~= nil then R.chase.value else 60
    if maxd <= 0 then
        return true
    end
    local x, y, z = L.coords(me)
    local tx, ty, tz = L.coords(t)
    if x == nil or tx == nil then
        return true
    end
    return F.dist(x :: number, y :: number, z :: number, tx :: number, ty :: number, tz :: number) <= maxd
end

-- "Hold fire until I shoot": guards take no foe until the player fired in the last 20 s
local function fire_allowed(now: number): boolean
    return R.hold == nil or R.hold.value ~= true or now - hold.shot_at < 20
end

local AIM_BUF = buffer.create(16)

local function find_target(me: string): (string?, number)
    local idx = L.player_index() or 0
    local oka, aiming = pcall(vise.native.call, "PLAYER::IS_PLAYER_FREE_AIMING", "i32->b", idx)
    if oka and aiming == true then
        buffer.fill(AIM_BUF, 0, 0)
        local ok, got = pcall(vise.native.call, "PLAYER::GET_ENTITY_PLAYER_IS_FREE_AIMING_AT", "i32,buf->b", idx, AIM_BUF)
        if ok and got == true then
            local t = buffer.readstring(AIM_BUF, 0, 16)
            if valid_target(t, me) then
                return t, 1
            end
        end
    end
    local okm, mt = pcall(vise.native.call, "PED::GET_MELEE_TARGET_FOR_PED", "h->h", me)
    if okm and valid_target(mt, me) then
        return mt, 2
    end
    -- someone who just hurt the player. The nearby scan (a few hundred natives) only runs after
    -- the game says a ped hurt you (Kerosene bodyguards.cpp damagedByAnyPed gate), not every 0.3 s.
    local okany, hurt = pcall(vise.native.call, "ENTITY::HAS_ENTITY_BEEN_DAMAGED_BY_ANY_PED", "h->b", me)
    if okany and hurt == true then
        local found: string? = nil
        for _, n in ipairs(F.nearby("peds", 40, 12, { alive = true })) do
            local okd, hit = pcall(vise.native.call, "ENTITY::HAS_ENTITY_BEEN_DAMAGED_BY_ENTITY", "h,h,b,b->b", me, n.h, true, false)
            if okd and hit == true and valid_target(n.h, me) then
                found = n.h
                break
            end
        end
        -- cleared either way, so a hit from someone out of reach does not keep the scan running
        pcall(vise.native.call, "ENTITY::CLEAR_ENTITY_LAST_DAMAGE_ENTITY", "h->", me)
        if found ~= nil then
            return found, 3
        end
    end
    -- the attackers of Spawn and attackers that are closest
    local x, y, z = L.coords(me)
    if x ~= nil then
        local best, bd = nil, math.huge
        for _, a in ipairs(X.attackers()) do
            local ax, ay, az = L.coords(a)
            if ax ~= nil then
                local d = F.dist(ax :: number, ay :: number, az :: number, x :: number, y :: number, z :: number)
                if d < bd and valid_target(a, me) then
                    best, bd = a, d
                end
            end
        end
        if best ~= nil then
            return best, 4
        end
    end
    return nil, 0
end
G.find_foe = find_target

local function end_fight(guards: { Guard }, why: string)
    L.log("guards: target expired (" .. why .. ")")
    fight.target = nil
    for _, g in ipairs(guards) do
        g.task_key = ""
    end
end

local function attack_tick(guards: { Guard }, me: string, now: number): boolean
    if fight.target ~= nil then
        if not valid_target(fight.target, me) then
            end_fight(guards, "gone")
        elseif now - fight.since > 25 then
            end_fight(guards, "timeout")
        elseif not within_chase(me, fight.target :: string) then
            end_fight(guards, "too far")
        end
    end
    if now >= fight.check_at then
        fight.check_at = now + 0.3
        local t, how = find_target(me)
        if t == nil and fight.held ~= nil and valid_target(fight.held, me) then
            t, how = fight.held, 5
        end
        if t ~= nil and not within_chase(me, t :: string) then
            t = nil
        end
        if t ~= nil and not fire_allowed(now) then
            -- hold fire: the foe is remembered until you shoot
            if fight.held ~= t then
                fight.held = t
                L.log("r46b hold: guards wait for your first shot")
            end
            t = nil
        end
        if t ~= nil and t ~= fight.target then
            fight.target = t
            fight.since = now
            fight.held = nil
            L.log(string.format("guards attack target (by %d)", how))
            for _, g in ipairs(guards) do
                g.task_key = "fight"
                g.task_at = now
                F.combat(g.h, t :: string)
            end
        elseif t ~= nil then
            fight.since = now
        end
    end
    if fight.target ~= nil then
        for _, g in ipairs(guards) do
            if not F.in_combat_with(g.h, fight.target :: string) and now - g.task_at > 3 then
                g.task_at = now
                g.task_key = "fight"
                F.combat(g.h, fight.target :: string)
            end
        end
        return true
    end
    return false
end

-- publishes the API on L.fun too, once fun.luau has made it
local function publish()
    if type(L.fun) == "table" and L.fun.guards == nil and type(L.shared) == "table" then
        L.fun.guards = L.shared.guards
    end
end

function G.tick(dt: number)
    publish()
    X.tick(dt)
    if #G.list == 0 then
        return
    end
    local me = L.ped()
    if me == nil then
        return
    end
    if R.hold.value == true then
        -- every tick: a single shot is only seen for a frame or two
        local oks, shooting = pcall(vise.native.call, "PED::IS_PED_SHOOTING", "h->b", me)
        if oks and shooting == true then
            hold.shot_at = F.now()
        end
    end
    local now = F.now()
    if now < tick_at then
        return
    end
    tick_at = now + 0.25
    -- drop the gone ones; the dead stay listed for 60 s (Revive dead ped next to me can bring them
    -- back, Delete all removes the bodies), then the body goes back to the game: spawned guards are
    -- mission peds the game never cleans up, so dead ones would fill the 16-guard cap for good
    for i = #G.list, 1, -1 do
        local g = G.list[i]
        if not F.exists(g.h) then
            remove_guard(g)
        elseif F.is_dead(g.h) then
            if g.dead_at == nil then
                g.dead_at = now
                F.remove_blip(g.blip)
                g.blip = nil
            elseif now - (g.dead_at :: number) > 60 and g.h ~= me then
                remove_guard(g)
                L.untrack(g.h)
                L.release(g.h)
            end
        elseif g.dead_at ~= nil then
            -- revived by the game or another menu row
            g.dead_at = nil
            g.task_key = ""
            if g.blip == nil then
                g.blip = F.add_blip(g.h, F.COLOR_YELLOW)
            end
        end
    end
    reslot()
    if last_me ~= nil and last_me ~= me then
        -- a character swap: the guards join the new ped's group
        for _, g in ipairs(live()) do
            configure(g.h, me)
            g.task_key = ""
        end
    end
    last_me = me
    local guards = live()
    if #guards == 0 then
        return
    end
    if R.invincible.value == true and math.floor(now) % 2 == 0 then
        for _, g in ipairs(guards) do
            F.invincible(g.h, true)
        end
    end
    if R.attack.value == true and attack_tick(guards, me, now) then
        return
    end
    if R.follow.value ~= true then
        return
    end
    local veh = L.vehicle(me)
    if veh ~= nil then
        last_vehicle = veh
        -- guards the convoy seats in its cars are driven by fun_guards_more
        local rest = {}
        for _, g in ipairs(guards) do
            if not X.claims(g.h) then
                table.insert(rest, g)
            end
        end
        vehicle_tick(rest, me, veh, now)
    else
        foot_tick(guards, me, now, false)
        if last_vehicle ~= nil then
            local still_in = false
            for _, g in ipairs(guards) do
                if F.exists(last_vehicle :: string) and in_vehicle(g, last_vehicle :: string) then
                    still_in = true
                end
            end
            if not still_in then
                last_vehicle = nil
            end
        end
    end
end

----------------------------------------------------------------------------- model pick (Model Changer list)

local PICK_PAGES = { model_changer = true, model_list = true, model_favorites = true, last_models = true }
local WRAP_PAGES = { "model_list", "model_favorites", "last_models" }

-- true while the Model Changer lists were opened from this page's "Pick model" row
function G.picking(): boolean
    if not L.is_open() then
        return false
    end
    local st = L.state.stack
    local seen_bg = false
    for _, f in ipairs(st) do
        if f.page == "bodyguards" then
            seen_bg = true
        elseif seen_bg and PICK_PAGES[f.page] then
            return true
        end
    end
    return false
end

function G.set_model(name: string): boolean
    local n = string.lower((string.gsub(tostring(name), "^%s*(.-)%s*$", "%1")))
    if #n == 0 or not L.model_valid(n) then
        L.log(string.format("guard model: no match for '%s'", n))
        L.notify("No such ped model: " .. n)
        return false
    end
    G.model = n
    L.notify("Bodyguard model: " .. n)
    return true
end

-- The model_anim section builds the Model Changer rows. While they were opened from this page,
-- a press on a model row picks the guard model instead (PS5: "From Bodyguard Menu ... the same
-- lists spawn a ped or bodyguard instead"); the row's own on_select is kept for every other use.
local function model_of_row(row: any): string?
    local o = row.opts or {}
    for _, k in ipairs({ "model", "name", "value" }) do
        if type(o[k]) == "string" and #o[k] > 0 then
            return o[k]
        end
    end
    -- model_anim's model rows carry the model name (or hash) as their id
    if type(o.id) == "string" and string.match(o.id, "^[%w_]+$") ~= nil then
        return o.id
    end
    return L.row_label(row)
end

local wrapped_n: { [string]: number } = {} -- rows of each list page at the last wrap

local function wrap_model_rows(page_id: string)
    local page = L.get_page(page_id)
    if page == nil then
        return
    end
    local rows = page:rows_list()
    -- runs every tick while the list is open: skip the walk over a few hundred rows when nothing
    -- changed (same count and the last action row already wrapped; a rebuilt page has new row tables)
    local probe: any = nil
    for i = #rows, 1, -1 do
        if rows[i].kind == "action" then
            probe = rows[i]
            break
        end
    end
    if wrapped_n[page_id] == #rows and (probe == nil or probe.opts.__fun_guard ~= nil) then
        return
    end
    wrapped_n[page_id] = #rows
    for _, row in ipairs(rows) do
        if row.kind == "action" and row.opts.__fun_guard == nil then
            local own = row.opts.on_select
            row.opts.__fun_guard = true
            row.opts.on_select = function(r: any, ...: any)
                if G.picking() then
                    local m = model_of_row(r)
                    if m ~= nil and G.set_model(m) then
                        -- back to the Bodyguard Menu
                        while L.current_page() ~= nil and L.current_page() ~= "bodyguards" and #L.state.stack > 1 do
                            L.back()
                        end
                    end
                    return
                end
                if type(own) == "function" then
                    return own(r, ...)
                end
            end
        end
    end
end

function G.pick_tick()
    if not G.picking() then
        return
    end
    local cur = L.current_page()
    for _, id in ipairs(WRAP_PAGES) do
        if cur == id then
            wrap_model_rows(id)
        end
    end
end

----------------------------------------------------------------------------- Outfits per bodyguard

local function outfit_label(h: string): string
    local g = guard_of(h)
    if g ~= nil and g.outfit ~= nil then
        return g.outfit :: string
    end
    return "Default"
end

local function build_outfits(page: any)
    page:clear()
    page:submenu("ALL BODYGUARDS", "wardrobe", {
        param = 0x100000, -- 0x10 << 16: every guard
        icon_hash = 0xdd7c69a9, icon = ic(0xdd7c69a9),
        help = "Dress every bodyguard at once.",
    })
    local hs = G.handles_all()
    if #hs == 0 then
        page:info({ label = "No bodyguards", value = "spawn some first" })
        return
    end
    for i, h in ipairs(hs) do
        local hh = h
        page:submenu(function(_r: any): string
            return string.format("Bodyguard %d: %s", i, outfit_label(hh))
        end, "wardrobe", {
            id = "guard" .. tostring(i),
            param = (0x11 + i - 1) * 65536, -- (0x11 + guard) << 16
            icon_hash = 0x3b82b0c7, icon = ic(0x3b82b0c7),
            help = "Opens the Wardrobe for this bodyguard.",
        })
    end
end

----------------------------------------------------------------------------- API for other sections

local function wardrobe_targets(param: any): { string }
    local p = tonumber(param) or 0
    local k = math.floor(p / 65536)
    if k == 0x10 then
        return G.handles_all()
    elseif k >= 0x11 and k < 0x11 + MAX_GUARDS then
        local h = G.handles_all()[k - 0x11 + 1]
        return if h ~= nil then { h } else {}
    elseif k == 2 then
        return G.dress_targets()
    end
    return {}
end

local API = {
    all = function(): { string }
        return G.handles_all()
    end,
    by_index = function(n: number): string?
        return G.handles_all()[n]
    end,
    count = function(): number
        return #live()
    end,
    anim_targets = function(): { string }
        return G.anim_targets()
    end,
    dress_targets = function(): { string }
        return G.dress_targets()
    end,
    supply_targets = function(): { string }
        return G.supply_targets()
    end,
    wardrobe_targets = wardrobe_targets,
    note_outfit = function(h: string, label: string)
        local g = guard_of(h)
        if g ~= nil and type(label) == "string" and #label > 0 then
            g.outfit = label
        end
    end,
    outfit_label = outfit_label,
    convoy_pick_active = function(): boolean
        return X.pick_active()
    end,
    convoy_add = function(v: string): boolean
        return X.convoy_add(v, true)
    end,
    attackers = function(): { string }
        return X.attackers()
    end,
    is_menu_ped = function(h: string): boolean
        return G.is_guard(h) or X.is_ours(h)
    end,
}

----------------------------------------------------------------------------- build

function G.build(Lapi: any, rows: any)
    L = Lapi
    R = rows
    if type(L.shared) ~= "table" then
        L.shared = {}
    end
    L.shared.guards = API

    local page = L.page("bodyguards", "Bodyguard Menu")
    L.main_entry("Bodyguard Menu", "bodyguards", L.ORDER.bodyguards, { icon_hash = 0xdd7c69a9, icon = ic(0xdd7c69a9) })

    page:action({
        label = "Spawn bodyguard(s)",
        help = "Spawns 'Count' bodyguards of the picked model with the picked weapon; they follow in 'Formation'.",
        on_select = function(_row: any)
            spawn_guards()
        end,
    })
    R.count = page:slider({
        label = "Count",
        min = 1,
        max = 8,
        step = 1,
        default = 2,
        help = "How many bodyguards one press spawns.",
    })

    page:separator("Model")
    page:submenu("Pick model (Model Changer list)", "model_changer", {
        icon_hash = 0xc0d08db5, icon = ic(0xc0d08db5),
        help = "Opens the Model Changer list to pick the guard model (picked model shown in the value).",
        value_text = function(_row: any): string?
            return G.model
        end,
    })
    page:input({
        label = "Type model name",
        max = 64,
        placeholder = "e.g. cs_tal_kb",
        help = "Keyboard: bodyguard model name or hash (e.g. cs_tal_kb).",
        on_submit = function(text: string, _row: any)
            G.set_model(text)
        end,
    })

    page:separator("Behaviour")
    R.invincible = page:toggle({
        label = "Invincible",
        default = true,
        help = "Bodyguards can't die.",
        on_enable = function(_row: any)
            for _, g in ipairs(live()) do
                F.invincible(g.h, true)
            end
        end,
        on_disable = function(_row: any)
            for _, g in ipairs(live()) do
                F.invincible(g.h, false)
            end
        end,
    })
    R.follow = page:toggle({
        label = "Follow me",
        default = true,
        help = "Bodyguards follow you on foot and get into your vehicle (run after it if no seat).",
        on_disable = function(_row: any)
            for _, g in ipairs(live()) do
                F.clear_tasks(g.h)
                pcall(vise.native.call, "TASK::TASK_STAND_STILL", "h,i32->", g.h, -1)
                g.task_key = "stay"
            end
        end,
        on_enable = function(_row: any)
            for _, g in ipairs(G.list) do
                g.task_key = ""
            end
        end,
    })
    R.attack = page:toggle({
        label = "Attack my target",
        default = true,
        help = "Bodyguards attack whatever you aim at / fight.",
        on_disable = function(_row: any)
            fight.target = nil
            fight.held = nil
            for _, g in ipairs(live()) do
                -- the combat order this row gave is taken back (Follow me re-tasks them)
                if g.task_key == "fight" then
                    F.clear_tasks(g.h)
                end
                g.task_key = ""
            end
        end,
    })
    R.hold = page:toggle({
        label = "Hold fire until I shoot",
        default = false,
        help = "Guards only shoot after you do.",
        on_enable = function(_row: any)
            hold.shot_at = -100
            if fight.target ~= nil then
                -- a fight already going on stops until your first shot
                fight.held = fight.target
                fight.target = nil
                for _, g in ipairs(live()) do
                    F.clear_tasks(g.h)
                    g.task_key = ""
                end
            end
        end,
        on_disable = function(_row: any)
            hold.shot_at = -100
            -- a held foe is taken on the next check (fight.held)
        end,
    })
    R.chase = page:slider({
        label = "Max chase distance (m)",
        min = 0,
        max = 150,
        step = 10,
        default = 60,
        help = "Guards return when a target is further than this (0 = no limit).",
    })
    R.formation = page:list({
        label = "Formation",
        items = { "Loose", "Line behind", "Single file", "V / wedge", "Circle around me", "Side by side" },
        default = 1,
        help = "How the guards walk around you.",
        on_change = function(_i: number, _item: any, _row: any)
            for _, g in ipairs(G.list) do
                g.task_key = ""
            end
        end,
    })
    R.spacing = page:slider({
        label = "Spacing (m)",
        min = 1,
        max = 8,
        step = 1,
        default = 2,
        help = "Distance between guards.",
        on_change = function(_v: number, _row: any)
            for _, g in ipairs(G.list) do
                g.task_key = ""
            end
        end,
    })
    page:submenu("Vehicle convoy", "bg_convoy", {
        icon_hash = 0xc2e118e, icon = ic(0xc2e118e),
        help = "Opens Vehicle convoy (guards drive behind you).",
    })

    page:separator("Equipment")
    R.weapon = page:list({
        label = "Weapon",
        -- a typed weapon ("Type weapon name for guards") shows as an extra last entry
        items = function(_row: any): { string }
            local items = {}
            for _, w in ipairs(WEAPONS) do
                table.insert(items, w[1] :: string)
            end
            if G.custom_weapon ~= nil then
                table.insert(items, (G.custom_weapon :: any).name)
            end
            return items
        end,
        default = 5, -- Duke 556
        help = "Weapon the guards get.",
        on_change = function(i: number, _item: any, _row: any)
            if i <= #WEAPONS then
                G.custom_weapon = nil
            end
        end,
    })
    page:input({
        label = "Type weapon name for guards",
        max = 48,
        placeholder = "weapon name",
        help = "Keyboard: any weapon name for the guards.",
        on_submit = function(text: string, _row: any)
            local t = string.lower((string.gsub(text, "^%s*(.-)%s*$", "%1")))
            if #t == 0 then
                return
            end
            local hex = string.match(t, "^0x(%x+)$")
            if hex ~= nil then
                G.custom_weapon = { name = t, hash = tonumber(hex, 16) :: number }
            else
                local found = nil
                for _, gdef in ipairs(guns()) do
                    if string.lower(gdef[1] :: string) == t then
                        found = gdef
                        break
                    end
                end
                if found == nil then
                    for _, gdef in ipairs(guns()) do
                        if string.find(string.lower(gdef[1] :: string), t, 1, true) then
                            found = gdef
                            break
                        end
                    end
                end
                if found ~= nil then
                    G.custom_weapon = { name = found[1] :: string, hash = found[2] :: number }
                else
                    G.custom_weapon = { name = t, hash = F.joaat(t) }
                end
            end
            L.set(R.weapon, #WEAPONS + 1)
            L.notify("Guard weapon: " .. (G.custom_weapon :: any).name)
        end,
    })
    page:action({
        label = "Give weapon to guards",
        help = "Gives the 'Weapon' to every guard.",
        on_select = function(_row: any)
            local w, name = weapon_choice()
            local n = 0
            for _, g in ipairs(live()) do
                if w ~= 0 then
                    arm(g.h, w)
                    n += 1
                end
            end
            L.log(string.format("guards given weapon %s: %d", name, n))
            L.notify(name .. ": " .. tostring(n))
        end,
    })
    page:submenu("Weapon Editor (guards' guns)", "weap_editor", {
        param = 131072, -- 2 << 16: guard mode
        icon_hash = 0x66db6f9d, icon = ic(0x66db6f9d),
        help = "Opens the Weapon Editor on the guards' guns.",
    })

    page:separator("Outfits & animations")
    page:submenu("Outfits per bodyguard", "bg_outfits", {
        icon_hash = 0x3b82b0c7, icon = ic(0x3b82b0c7),
        help = "Opens Outfits per bodyguard.",
    })
    R.dress = page:slider({
        label = "Guard to dress (0 = all)",
        min = 0,
        max = 8,
        step = 1,
        default = 0,
        help = "Which guard the outfit pages change (0 = all).",
    })
    page:submenu("Outfit Changer (dress guards)", "wardrobe", {
        param = 131072, -- 2 << 16: the guard(s) of "Guard to dress"
        icon_hash = 0x3b82b0c7, icon = ic(0x3b82b0c7),
        help = "Opens the Wardrobe on the chosen guard(s).",
    })
    R.anim_target = page:slider({
        label = "Target guard (0 = all)",
        min = 0,
        max = 8,
        step = 1,
        default = 0,
        icon_hash = 0xbc57ccc5, icon = ic(0xbc57ccc5),
        help = "Which guard the animation rows play on (0 = all).",
        on_change = function(v: number, _row: any)
            L.log(string.format("anim targets: guard %d -> %d", v, #G.anim_targets()))
        end,
    })
    page:submenu("Animations (play on bodyguards)", "animations", {
        param = 196608, -- Play on = 3 (My bodyguards) << 16, as the PS5 row
        icon_hash = 0x5fd0bcd5, icon = ic(0x5fd0bcd5),
        help = "Opens the Animations Menu with Play on = My bodyguards.",
    })
    page:action({
        label = "Stop animation",
        instant = true,
        help = "Stops animations on the bodyguards ('Target guard').",
        on_select = function(_row: any)
            for _, h in ipairs(G.anim_targets()) do
                pcall(vise.native.call, "TASK::STOP_ANIM_PLAYBACK", "h,i32,b->", h, 0, false)
                pcall(vise.native.call, "TASK::STOP_ANIM_PLAYBACK", "h,i32,b->", h, 0, true)
                F.clear_tasks(h)
                local g = guard_of(h)
                if g ~= nil then
                    g.task_key = ""
                end
            end
        end,
    })

    page:separator("Supplies")
    R.supply = page:slider({
        label = "Guard to use them (0 = all)",
        min = 0,
        max = 8,
        step = 1,
        default = 0,
        help = "Which guard uses the consumables (0 = all).",
    })
    page:submenu("Consumables (guards use them)", "consumables", {
        param = 131072, -- 2 << 16: guard mode
        icon_hash = 0x881d1193, icon = ic(0x881d1193),
        help = "Opens Consumables Menu for guards.",
    })

    page:separator("Other actions")
    page:submenu("Other peds", "bg_other_peds", {
        icon_hash = 0x944e8c34, icon = ic(0x944e8c34),
        help = "Opens Other peds (attackers, pet, chauffeur).",
    })
    page:submenu("Player actions", "bg_player_actions", {
        icon_hash = 0xc0d08db5, icon = ic(0xc0d08db5),
        help = "Opens Player actions.",
    })
    page:action({
        label = "Revive dead ped next to me",
        instant = true,
        help = "Revives a dead ped within 10 m.",
        on_select = function(_row: any)
            local best: string? = nil
            for _, n in ipairs(F.nearby("peds", 10, 24, { include_protected = true })) do
                if F.is_dead(n.h) then
                    best = n.h
                    break
                end
            end
            if best == nil then
                L.log("revive: nobody dead within 10 m")
                L.notify("Nobody dead within 10 m")
                return
            end
            local p = best :: string
            pcall(vise.native.call, "PED::RESURRECT_PED", "h->", p)
            pcall(vise.native.call, "PED::REVIVE_INJURED_PED", "h->", p)
            F.set_health(p, F.max_health(p))
            F.clear_tasks_now(p)
            local g = guard_of(p)
            if g ~= nil then
                g.dead_at = nil
                g.task_key = ""
                if g.blip == nil then
                    g.blip = F.add_blip(p, F.COLOR_YELLOW)
                end
                -- a resurrected ped can come back without its group / relationship settings
                local me = L.ped()
                if me ~= nil and me ~= p then
                    configure(p, me)
                end
            end
            L.log("revive: ped revived, health " .. tostring(F.health(p)))
        end,
    })

    page:separator("Manage guards")
    page:action({
        label = "Delete all bodyguards",
        instant = true,
        help = "Deletes every bodyguard.",
        on_select = function(_row: any)
            local n = 0
            local me = L.ped()
            for i = #G.list, 1, -1 do
                local g = G.list[i]
                if g.h == me then
                    -- you control this guard (Self > Possess): the player's ped is never deleted;
                    -- it stays a guard, so it is managed again once you are back in your body
                    continue
                end
                remove_guard(g)
                if F.delete(g.h) then
                    n += 1
                elseif F.exists(g.h) then
                    -- the game kept it: hand it back as an ordinary ped
                    F.invincible(g.h, false)
                    L.release(g.h)
                end
            end
            fight.target = nil
            fight.held = nil
            L.notify("Deleted " .. tostring(n))
        end,
    })
    page:action({
        label = "Kill all bodyguards",
        instant = true,
        help = "Kills every bodyguard.",
        on_select = function(_row: any)
            for _, g in ipairs(live()) do
                F.invincible(g.h, false)
                F.set_health(g.h, 0)
            end
        end,
    })

    -- Outfits per bodyguard: built from the living guards each time it opens
    L.page("bg_outfits", "Outfits per bodyguard", {
        on_open = function(p: any, _param: any)
            build_outfits(p)
        end,
    })

    X.build(L, G, F)
end

function G.unload(reason: string)
    for _, g in ipairs(G.list) do
        F.remove_blip(g.blip)
        g.blip = nil
    end
    X.unload(reason)
    if reason == "removed" then
        -- the core deletes tracked guards after this: never the ped you control (a possessed guard)
        local me = L.ped()
        for _, g in ipairs(G.list) do
            F.protected[g.h] = nil
            if g.h == me then
                L.untrack(g.h)
            end
        end
        table.clear(G.list)
    end
    if type(L.shared) == "table" and L.shared.guards == API then
        L.shared.guards = nil
    end
end

return G
