--!strict
-- Leonida Menu (PC) - section "fun": the Bodyguard Menu subpages of v0.7 (docs/v07/spec_v07.json):
--   bg_convoy          Vehicle convoy (PS5 0x9f): guards drive convoy cars behind you
--   bg_other_peds      Other peds (PS5 0xed): pet, chauffeur, clean up
--   bg_attackers       Spawn and attackers (PS5 0xb5): attackers, vehicle attackers, clone, sentry, dogs
--   bg_player_actions  Player actions (PS5 0xee): walk to waypoint, become an animal, tennis swing
-- Built by fun_guards.luau (X.build(L, G, F)); its tick and unload call X.tick / X.unload.
-- No natives while loading or in build(). Row notes: docs/sections_v07/bodyguards.md.
--
-- Sources for natives (all literal below, checked with validate-luau-scripts.py):
--   drive tasks: TASK_VEHICLE_DRIVE_TO_COORD (ped, veh, point, speed, 1, model 0, style, stop range, -1) and
--   the driving-style values of Kerosene src/autodrive.cpp (Calm 786603, Fast 786468, Aggressive) as the
--   vehicle section's Auto-drive uses them; brake = TASK_VEHICLE_TEMP_ACTION 27 (vehicle.luau Auto-drive);
--   TASK_GO_TO_COORD_ANY_MEANS (audited signature h,v3,f32,h,b,u32,f32 in ragetools-pr-patches.json, Kerosene
--   engine_vicehook.cpp goToCoord); control change PLAYER::_CHANGE_PLAYER_TO_PED (0, ped, false, false, false)
--   for a ped already in the world, one tick before touching either ped (self.luau possess, VISE Menu
--   trainer.cpp); story partner = PERSCHAR::_QUERY_PERSCHAR_INDEX_FROM_HASH + _GET_PERSCHAR_PED_INDEX
--   (self.luau); vehicles are spawned through L.veh_spawn / L.veh_garage of vehicle_spawn.luau.
-- Caps: 8 convoy cars, 18 attackers alive, 3 pets, 6 attack dogs, 6 sentries, 8 passengers; every
-- per-ped task is throttled (0.5 s tick, a task at most every 1-8 s per ped).

local F = require("leonida/sections/fun_lib")

local X = {}

local L: any = nil
local G: any = nil
local R: any = {}

local ZERO_H = F.ZERO_H
local NO_MODEL = "0x0000000000000000"

-- driving styles (GTA V bits, Kerosene src/autodrive.cpp kStyles)
local STYLE_CALM = 786603
local STYLE_FAST = 786468
local STYLE_RUSHED = 1074528293 + 256 + 512 + 2097152

local PERSCHAR_LUCIA = 0xD058819F -- joaat("player_lucia")
local PERSCHAR_JASON = 0x072B3FF4 -- joaat("player_jason")

local CONVOY_MAX = 8
local MAX_ATTACKERS = 18
local MAX_PETS = 3
local MAX_DOGS = 6
local MAX_SENTRIES = 6
local MAX_PASSENGERS = 8
local MAX_CLONES = 10 -- self_possess.luau MAX_CLONES (neutral clones share its "self_clone" tag)
local BODY_KEEP_S = 60 -- a dead ped / an empty attacker car of ours goes back to the game after this

-- Attacker models of the PS5 list (v0.7 string table: g_m_m_coa_cartel_00, s_m_x_aa_armoredswat_00,
-- s_m_x_aa_privatesecurityhigh_00)
local ATT_MODELS = { "g_m_m_coa_cartel_00", "s_m_x_aa_armoredswat_00", "s_m_x_aa_privatesecurityhigh_00" }
local PET_NAMES = { "German shepherd", "Doberman", "Border collie" }
local PET_MODELS = { "crm_dog_shepherdgerman_m_00", "crm_dog_pinscherdoberman_m_00", "crm_dog_collieborder_m_00" }
local DOG_MODELS = { "crm_dog_rottweiler_m_00", "crm_dog_shepherdgerman_m_00" }
local ATT_CARS = { "granger", "baller", "cavalcade3" }
local ATT_HELIS = { "maverick", "buzzard" }
local CHAUF_MODELS = { "a_m_x_aa_rydemepremiumdriver_mixed_mixed_mid_00", "s_m_x_privatesecuritybodyguard_00" }
local CHAUF_CARS = { "cavalcade3", "baller", "granger" }
local PASSENGER_MODELS = {
    "a_m_y_aa_nightlife_casual_mixed_mid_00", "a_f_y_aa_nightlife_casual_mixed_mid_00",
    "a_m_x_aa_genpop_casual_mixed_mid_00", "a_f_x_aa_genpop_casual_mixed_mid_00",
}
local RACKET = 0x7B806ACE -- Tennis Racket (weapon.luau catalogue)
-- swing clips: dictionary = path of the v0.7 animation tree (docs/v07/data/animations_*.json), clip = leaf
local SWINGS = {
    { "gameplay/sports/tennis/proto/shots/quick_shots", "med" },
    { "gameplay/sports/tennis/proto/shots/quick_shots", "upper" },
    { "gameplay/sports/tennis/proto/shots", "primed" },
}

-- Row icons (see fun_guards.luau)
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

----------------------------------------------------------------------------- small helpers

local function notice(text: string)
    L.notify(text)
end

local function dist_to(a: string, b: string): number
    local ax, ay, az = L.coords(a)
    local bx, by, bz = L.coords(b)
    if ax == nil or bx == nil then
        return 9999
    end
    return F.dist(ax :: number, ay :: number, az :: number, bx :: number, by :: number, bz :: number)
end

local function heading_to(x: number, y: number, tx: number, ty: number): number
    -- forward = (-sin h, cos h)
    return math.atan2(-(tx - x), ty - y)
end

local function ground_near(x: number, y: number, z0: number): number
    local gz = F.ground_z(x, y)
    if gz ~= nil and math.abs(gz - z0) < 8 then
        return gz
    end
    return z0
end

local function in_vehicle(p: string, v: string): boolean
    local ok, yes = pcall(vise.native.call, "PED::IS_PED_IN_VEHICLE", "h,h,b,b,b->b", p, v, false, false, false)
    return ok and yes == true
end

local function seat_free(v: string, seat: number): boolean
    local ok, yes = pcall(vise.native.call, "VEHICLE::IS_VEHICLE_SEAT_FREE", "h,i32->b", v, seat)
    return ok and yes == true
end

local function passengers_max(v: string): number
    local ok, n = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_MAX_NUMBER_OF_PASSENGERS", "h->i32", v)
    if ok and type(n) == "number" and n >= 0 then
        return math.min(n, 15)
    end
    return 1
end

local function veh_model(v: string): string?
    local ok, m = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", v)
    if ok and type(m) == "string" then
        return m
    end
    return nil
end

local function waypoint(): (number?, number?, number?)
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

local function engine_on(v: string)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", v, true, true, false)
end

local function drive_to(p: string, v: string, x: number, y: number, z: number, speed: number, style: number, stop: number)
    pcall(vise.native.call, "TASK::TASK_VEHICLE_DRIVE_TO_COORD", "h,h,v3,f32,i32,u64,i32,f32,f32->",
        p, v, x, y, z, speed, 1, NO_MODEL, style, stop, -1.0)
    pcall(vise.native.call, "TASK::SET_DRIVE_TASK_CRUISE_SPEED", "h,f32->", p, speed)
end

local function brake(p: string, v: string)
    pcall(vise.native.call, "TASK::TASK_VEHICLE_TEMP_ACTION", "h,h,i32,i32->", p, v, 27, 2000)
end

local function leave_vehicle(p: string)
    pcall(vise.native.call, "TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", p, 0, 0)
end

local function follow(p: string, leader: string, ox: number, oy: number, pace: number)
    pcall(vise.native.call, "TASK::TASK_FOLLOW_TO_OFFSET_OF_ENTITY", "h,h,v3,f32,i32,f32,b,b,b,b,b->",
        p, leader, ox, oy, 0.0, pace, -1, 0.75, true, false, false, false, false)
end

local function go_to(p: string, x: number, y: number, z: number, speed: number)
    pcall(vise.native.call, "TASK::TASK_GO_TO_COORD_ANY_MEANS", "h,v3,f32,h,b,u32,f32->", p, x, y, z, speed, ZERO_H, false, 0, 0.0)
end

local function wander(p: string)
    pcall(vise.native.call, "TASK::TASK_WANDER_STANDARD", "h,f32,i32->", p, 10.0, 10)
end

local function stand(p: string)
    pcall(vise.native.call, "TASK::TASK_STAND_STILL", "h,i32->", p, -1)
end

-- the first of `models` the game knows (job: L.model_valid asks the game)
local function first_valid(models: { string }): string?
    for _, m in ipairs(models) do
        if L.model_valid(m) then
            return m
        end
    end
    return nil
end

----------------------------------------------------------------------------- spawned peds of these pages

export type Other = {
    h: string,
    kind: string, -- attacker, pet, dog, sentry, passenger, chauffeur, clone
    blip: number?,
    task_at: number,
    key: string,
    veh: string?, -- attackers that came in a vehicle
    heli: boolean?,
    post: { number }?, -- sentry position
    dead_at: number?,
    name: string?,
}

local others = {} :: { Other }
local vehs = {} :: { { h: string, kind: string, idle_at: number? } } -- attacker cars / helis, chauffeur car

local KIND_TAG = {
    attacker = "fun.attacker", pet = "fun.pet", dog = "fun.dog", sentry = "fun.sentry",
    passenger = "fun.passenger", chauffeur = "fun.chauffeur", clone = "self_clone",
}

local function add_other(h: string, kind: string, colour: number?): Other
    local o: Other = { h = h, kind = kind, blip = nil, task_at = -100, key = "", veh = nil, heli = nil, post = nil, dead_at = nil, name = nil }
    table.insert(others, o)
    if kind ~= "attacker" then
        -- friends are kept out of the menu's other scans; attackers stay fair game
        F.protected[h] = "other"
    end
    L.track(h, KIND_TAG[kind] or "fun.other", true)
    if colour ~= nil then
        o.blip = F.add_blip(h, colour)
    end
    return o
end

local function drop_other(o: Other)
    F.remove_blip(o.blip)
    o.blip = nil
    F.protected[o.h] = nil
    local i = table.find(others, o)
    if i ~= nil then
        table.remove(others, i)
    end
end

local function add_veh(v: string, kind: string, delete_on_unload: boolean)
    table.insert(vehs, { h = v, kind = kind, idle_at = nil })
    F.protected[v] = "other"
    L.track(v, "fun." .. kind, delete_on_unload)
end

local function of_kind(kind: string, alive_only: boolean): { Other }
    local out = {}
    for _, o in ipairs(others) do
        if o.kind == kind and F.exists(o.h) and (not alive_only or not F.is_dead(o.h)) then
            table.insert(out, o)
        end
    end
    return out
end

function X.attackers(): { string }
    local out = {}
    for _, o in ipairs(others) do
        if o.kind == "attacker" and o.dead_at == nil and F.exists(o.h) then
            table.insert(out, o.h)
        end
    end
    return out
end

function X.is_ours(h: string): boolean
    for _, o in ipairs(others) do
        if o.h == h then
            return true
        end
    end
    return false
end

-- one of our peds that is on the player's side (never a foe of the guards)
function X.is_friend(h: string): boolean
    for _, o in ipairs(others) do
        if o.h == h then
            return o.kind ~= "attacker"
        end
    end
    return false
end

-- makes a ped fight the player (attackers, enemy clone)
local function hostile(h: string, me: string, weapon: number)
    F.keep(h)
    F.fighter(h)
    pcall(vise.native.call, "PED::SET_PED_COMBAT_ABILITY", "h,i32->", h, 1)
    pcall(vise.native.call, "PED::SET_PED_ACCURACY", "h,i32->", h, 35)
    pcall(vise.native.call, "PED::SET_PED_KEEP_TASK", "h,b->", h, true)
    if weapon ~= 0 and F.give_weapon(h, weapon) then
        F.later(0.6, function()
            if F.exists(h) then
                F.equip(h, weapon)
            end
        end)
    end
    F.combat(h, me)
end

----------------------------------------------------------------------------- convoy

export type Car = { h: string, blip: number?, task_at: number, key: string, slow_since: number?, engine: boolean }

local convoy = {
    cars = {} :: { Car },
    pending = nil :: string?, -- your car, added once you are out of it
    assign = {} :: { [string]: { car: string, seat: number } }, -- guard -> seat while you drive
    seated = {} :: { [string]: string }, -- guard -> convoy car it was last sent to
    partner = nil :: string?, -- Lucia / Jason seated in car 1
    partner_at = -100,
    partner_cache = nil :: string?,
    gtask = {} :: { [string]: { at: number, key: string } }, -- seat task per guard
    missing_partner_said = false,
    tick_at = 0,
    status = "0 cars, 0 guards",
    picker = nil :: any, -- the L.veh_spawn table our picker is registered with
}

local function car_index(v: string): number?
    for i, c in ipairs(convoy.cars) do
        if c.h == v then
            return i
        end
    end
    return nil
end

local function convoy_type_ok(v: string): boolean
    local m = veh_model(v)
    if m == nil then
        return false
    end
    local ok1, car = pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_CAR", "u64->b", m)
    if ok1 and car == true then
        return true
    end
    local ok2, bike = pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_BIKE", "u64->b", m)
    if ok2 and bike == true then
        return true
    end
    local ok3, quad = pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_QUADBIKE", "u64->b", m)
    return ok3 and quad == true
end

function X.convoy_add(v: string, announce: boolean): boolean
    if not F.exists(v) or not F.is_vehicle(v) then
        return false
    end
    if car_index(v) ~= nil then
        if announce then
            notice("Already in the convoy")
        end
        return true
    end
    if #convoy.cars >= CONVOY_MAX then
        notice("The convoy is full (8 cars)")
        return false
    end
    if not convoy_type_ok(v) then
        notice("Convoy cars: cars, trucks and bikes only")
        return false
    end
    local me = L.ped()
    if me ~= nil and L.vehicle(me) == v then
        convoy.pending = v
        notice("Your car joins the convoy once you are out of it")
        return true
    end
    F.keep(v)
    F.protected[v] = "convoy"
    -- a car of Spawn Vehicle is re-tagged, so its "Delete previous spawn" leaves convoy cars alone;
    -- tracked anew so the menu's removal hands it back instead of deleting it (L.track keeps the
    -- old delete-on-unload flag of an entity it already tracks)
    L.untrack(v)
    L.track(v, "fun.convoy", false)
    local c: Car = { h = v, blip = F.add_blip(v, F.COLOR_WHITE), task_at = -100, key = "", slow_since = nil, engine = false }
    table.insert(convoy.cars, c)
    L.log(string.format("r46b convoy: car %d added", #convoy.cars))
    if announce then
        notice("Convoy car added")
    end
    return true
end

local function forget_car(c: Car)
    F.remove_blip(c.blip)
    c.blip = nil
    F.protected[c.h] = nil
    local i = table.find(convoy.cars, c)
    if i ~= nil then
        table.remove(convoy.cars, i)
    end
    for g, v in pairs(convoy.seated) do
        if v == c.h then
            convoy.seated[g] = nil
        end
    end
end

-- true while Spawn Vehicle (or a class list) was opened from Vehicle convoy
function X.pick_active(): boolean
    if L == nil or not L.is_open() then
        return false
    end
    local seen = false
    for _, f in ipairs(L.state.stack) do
        if f.page == "bg_convoy" then
            seen = true
        elseif seen and (f.page == "veh_spawn" or f.page == "veh_class" or f.page == "veh_favorites" or f.page == "veh_game_ready" or f.page == "veh_game_ready_group") then
            return true
        end
    end
    return false
end

-- Spawn Vehicle puts you in a new car when "Spawn inside" is on: a convoy car is for the guards,
-- so you go back to the seat (or the spot) you had.
local function seat_back(me: string, v: string, before: string?, bx: number?, by: number?, bz: number?)
    if L.vehicle(me) ~= v then
        return
    end
    if before ~= nil and F.exists(before :: string) and before ~= v then
        pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", me, before, -1)
    elseif bx ~= nil and by ~= nil and bz ~= nil then
        F.clear_tasks_now(me)
        F.set_coords(me, bx :: number, by :: number, bz :: number)
    end
end

-- job: a vehicle row pressed while Spawn Vehicle was opened from this page (vehicle_spawn picker)
local function convoy_pick(info: any): boolean
    if #convoy.cars >= CONVOY_MAX then
        notice("The convoy is full (8 cars)")
        return true
    end
    local vs = L.veh_spawn
    if type(vs) ~= "table" or type(vs.spawn) ~= "function" then
        return false
    end
    local me = L.ped()
    if me == nil then
        notice("Not possible right now")
        return true
    end
    local before = L.vehicle(me)
    local bx, by, bz = L.coords(me)
    notice("Convoy car on its way")
    local ok, v = pcall(vs.spawn, info.model, info.name, info)
    if not ok then
        L.log("convoy pick: spawn failed: " .. L.err_text(v))
        return true
    end
    if type(v) ~= "string" or not F.exists(v) then
        return true
    end
    seat_back(me, v, before, bx, by, bz)
    X.convoy_add(v, true)
    return true
end

-- registered again when the vehicle section was reloaded (a new L.veh_spawn has no pickers)
local function register_picker()
    local vs = L.veh_spawn
    if convoy.picker == vs then
        return
    end
    convoy.picker = nil
    if type(vs) == "table" and type(vs.set_picker) == "function" then
        convoy.picker = vs
        pcall(vs.set_picker, "bg_convoy", function(info: any): boolean
            return convoy_pick(info)
        end)
    end
end

local function garage_car(slot: number): any
    local vg = L.veh_garage
    if type(vg) ~= "table" or type(vg.bank) ~= "function" then
        return nil
    end
    local ok, bank = pcall(vg.bank, 1)
    if ok and type(bank) == "table" then
        return bank[slot]
    end
    return nil
end

local slot_cache = { slot = 0, at = -100, text = "empty" }

local function slot_text(slot: number): string
    local now = F.now()
    if slot_cache.slot == slot and now - slot_cache.at < 1 then
        return slot_cache.text
    end
    local text = "empty"
    if type(L.veh_garage) ~= "table" then
        text = "Garage not available"
    else
        local car = garage_car(slot)
        if type(car) == "table" then
            text = tostring(car.n or car.m or "car")
        end
    end
    slot_cache.slot, slot_cache.at, slot_cache.text = slot, now, text
    return text
end

-- the other story character (Lucia when you are Jason and so on), when the game has it out
local function partner_ped(me: string): string?
    local now = F.now()
    if now - convoy.partner_at < 2 then
        local p = convoy.partner_cache
        if p ~= nil and F.exists(p :: string) and p ~= me then
            return p
        end
        if p == nil then
            return nil
        end
    end
    convoy.partner_at = now
    convoy.partner_cache = nil
    local okc, cur = pcall(vise.native.call, "PLAYER::_GET_PLAYER_CHARACTER_HASH", "i32->u32", 0)
    if not okc or type(cur) ~= "number" then
        return nil
    end
    local other = if cur == PERSCHAR_LUCIA then PERSCHAR_JASON elseif cur == PERSCHAR_JASON then PERSCHAR_LUCIA else nil
    if other == nil then
        return nil
    end
    local ok, pc = pcall(vise.native.call, "PERSCHAR::_QUERY_PERSCHAR_INDEX_FROM_HASH", "u32->h", other)
    if not ok or not L.handle_ok(pc) then
        return nil
    end
    local okp, p = pcall(vise.native.call, "PERSCHAR::_GET_PERSCHAR_PED_INDEX", "h->h", pc)
    if okp and F.exists(p) and p ~= me and not F.is_dead(p) then
        convoy.partner_cache = p
        return p
    end
    return nil
end

local function partner_leave()
    local p = convoy.partner
    convoy.partner = nil
    if p == nil or not F.exists(p :: string) then
        return
    end
    for _, c in ipairs(convoy.cars) do
        if in_vehicle(p :: string, c.h) then
            leave_vehicle(p :: string)
            L.log("I92 convoy: companion escort cleared")
            return
        end
    end
end

-- guards out of the convoy cars (Convoy switched off)
local function release_guards()
    for g, v in pairs(convoy.seated) do
        if F.exists(g) and F.exists(v) and in_vehicle(g, v) then
            leave_vehicle(g)
        end
    end
    table.clear(convoy.assign)
    table.clear(convoy.seated)
    table.clear(convoy.gtask)
end

local function seat_ped(p: string, v: string, seat: number, task: { at: number, key: string }, now: number, what: string): boolean
    if in_vehicle(p, v) then
        return true
    end
    local d = dist_to(p, v)
    if d > 25 then
        pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", p, v, seat)
        L.log_once("cv-place-" .. what .. tostring(seat), string.format("r46b convoy: %s placed in car seat %d", what, seat))
        task.key = ""
    elseif task.key ~= "cv" .. tostring(seat) or now - task.at > 8 then
        task.key = "cv" .. tostring(seat)
        task.at = now
        pcall(vise.native.call, "TASK::TASK_ENTER_VEHICLE", "h,h,i32,i32,f32,i32->", p, v, 10000, seat, 2.0, 1)
        L.log_once("cv-enter-" .. what .. tostring(seat), string.format("r46b convoy: %s enters car seat %d", what, seat))
    end
    return false
end

local partner_task = { at = -100, key = "" }

local function place_behind(ci: number, c: Car, myveh: string, gap: number)
    local mx, my, mz = L.coords(myveh)
    local fx, fy = L.forward(myveh)
    local hd = L.heading(myveh) or 0
    if mx == nil or fx == nil then
        return
    end
    local back = (gap + 6) * ci
    local x, y = (mx :: number) - (fx :: number) * back, (my :: number) - (fy :: number) * back
    local z = ground_near(x, y, mz :: number) + 0.5
    local d = math.floor(dist_to(c.h, myveh))
    F.set_coords(c.h, x, y, z)
    F.set_heading(c.h, hd)
    c.key = ""
    c.slow_since = nil
    L.log(string.format("r46b convoy: car %d was %d m behind, placed on the track", ci, d))
end

local function drive_car(ci: number, c: Car, drv: string, leader: string, myveh: string, now: number)
    local lx, ly, lz = L.coords(leader)
    local fx, fy = L.forward(leader)
    if lx == nil or fx == nil then
        return
    end
    local gap = R.follow_dist.value
    if gap <= 0 then
        gap = 10 -- "0 = game": the distance the game's escort keeps
    end
    local dist = dist_to(c.h, leader)
    if R.catchup.value == true and dist_to(c.h, myveh) > 150 then
        place_behind(ci, c, myveh, gap)
        return
    end
    if not c.engine then
        c.engine = true
        engine_on(c.h)
    end
    local lead_speed = F.speed(leader)
    if lead_speed < 0.5 and dist < gap * 1.5 then
        -- the car in front stopped: stop behind it
        if c.key ~= "stop" or now - c.task_at > 3 then
            c.key = "stop"
            c.task_at = now
            brake(drv, c.h)
        end
        c.slow_since = nil
        return
    end
    local tx, ty, tz = (lx :: number) - (fx :: number) * gap, (ly :: number) - (fy :: number) * gap, lz :: number
    local spd = if dist <= gap * 1.2 then math.max(lead_speed, 4) else math.clamp(lead_speed + (dist - gap) * 0.5, 8, 50)
    if c.key ~= "drive" or now - c.task_at >= 1.0 then
        c.key = "drive"
        c.task_at = now
        drive_to(drv, c.h, tx, ty, tz, spd, STYLE_FAST, 2.0)
        L.log_once("cv-drive-" .. tostring(ci), string.format("r46b convoy: car %d drive mode 1 behind %s", ci, if leader == myveh then "my car" else "car " .. tostring(ci - 1)))
    end
    if F.speed(c.h) < 0.5 and dist > gap + 15 then
        if c.slow_since == nil then
            c.slow_since = now
        elseif now - (c.slow_since :: number) > 8 then
            L.log(string.format("r46b convoy: car %d did not move in 8 s", ci))
            c.slow_since = nil
            c.key = ""
            if R.catchup.value == true then
                place_behind(ci, c, myveh, gap)
            end
        end
    else
        c.slow_since = nil
    end
end

local function convoy_status()
    local n = 0
    for g, v in pairs(convoy.seated) do
        if not F.exists(g) then
            -- a deleted guard: forgotten (setting a present key to nil while iterating is allowed)
            convoy.seated[g] = nil
            convoy.gtask[g] = nil
        elseif F.exists(v) and in_vehicle(g, v) then
            n += 1
        end
    end
    convoy.status = string.format("%d cars, %d guards", #convoy.cars, n)
end

local function convoy_tick(now: number)
    for i = #convoy.cars, 1, -1 do
        local c = convoy.cars[i]
        if not F.exists(c.h) or F.is_dead(c.h) then
            L.log(string.format("r46b convoy: car %d gone", i))
            forget_car(c)
            if F.exists(c.h) then
                -- a wreck goes back to the game (it was made a mission entity when added)
                L.untrack(c.h)
                L.release(c.h)
            end
        end
    end
    local me = L.ped()
    if me == nil then
        return
    end
    local myveh = L.vehicle(me)
    if convoy.pending ~= nil then
        local p = convoy.pending :: string
        if not F.exists(p) then
            convoy.pending = nil
        elseif myveh ~= p then
            convoy.pending = nil
            X.convoy_add(p, true)
        end
    end
    convoy_status()
    if R.convoy.value ~= true then
        return
    end
    if myveh == nil then
        -- on foot: the guards leave their cars (fun_guards foot_tick), the partner too
        table.clear(convoy.assign)
        if convoy.partner ~= nil then
            partner_leave()
        end
        return
    end
    local active = {}
    for _, c in ipairs(convoy.cars) do
        if c.h ~= myveh then
            table.insert(active, c)
        end
    end
    table.clear(convoy.assign)
    if #active == 0 then
        return
    end
    -- the partner drives the car closest to you
    local partner: string? = nil
    if R.partner.value == true then
        partner = partner_ped(me)
        if partner == nil and not convoy.missing_partner_said then
            convoy.missing_partner_said = true
            notice("Lucia / Jason is not around")
        end
    end
    -- seats: per car the driver seat first, then passengers ("Guards per car", 0 = every seat)
    local guards: { any } = {}
    if G.target() == nil and G.following() then
        guards = G.live()
    end
    local gi = 1
    for ci, c in ipairs(active) do
        local seats = passengers_max(c.h) + 1
        local want = R.per_car.value
        if want <= 0 then
            want = seats
        end
        want = math.min(want, seats)
        local seat = -1
        if ci == 1 and partner ~= nil then
            convoy.partner = partner
            seat_ped(partner :: string, c.h, -1, partner_task, now, "companion")
            L.log_once("cv-partner", "I92 convoy: companion escorts my car")
            seat = 0
            want = math.min(want, seats - 1)
        end
        for _ = 1, want do
            local g = guards[gi]
            if g == nil then
                break
            end
            convoy.assign[g.h] = { car = c.h, seat = seat }
            convoy.seated[g.h] = c.h
            gi += 1
            seat += 1
        end
    end
    if partner == nil and convoy.partner ~= nil then
        partner_leave()
    end
    for _, g in ipairs(guards) do
        local a = convoy.assign[g.h]
        if a ~= nil then
            local t = convoy.gtask[g.h]
            if t == nil then
                t = { at = -100, key = "" }
                convoy.gtask[g.h] = t
            end
            seat_ped(g.h, a.car, a.seat, t :: { at: number, key: string }, now, "guard " .. tostring(g.slot))
        end
    end
    for ci, c in ipairs(active) do
        local drv = F.driver(c.h)
        if drv ~= nil and (drv == partner or convoy.assign[drv :: string] ~= nil) then
            drive_car(ci, c, drv :: string, if ci == 1 then myveh else active[ci - 1].h, myveh, now)
        end
    end
end

function X.claims(h: string): boolean
    return R.convoy ~= nil and R.convoy.value == true and convoy.assign[h] ~= nil
end

function X.convoy_car_of(h: string): string?
    local v = convoy.seated[h]
    if v ~= nil and F.exists(v) then
        return v
    end
    return nil
end

----------------------------------------------------------------------------- attackers

local function attackers_room(): number
    return MAX_ATTACKERS - #X.attackers()
end

local function weapon_hash(row: any): number
    local w = G.WEAPONS[row.value] or G.WEAPONS[1]
    return w[2] :: number
end

local function spawn_attackers()
    local me = L.ped()
    if me == nil then
        notice("Not possible right now")
        return
    end
    local room = attackers_room()
    if room <= 0 then
        notice("Attackers: 18 at most")
        return
    end
    local model = ATT_MODELS[R.att_model.value] or ATT_MODELS[1]
    local weapon = weapon_hash(R.att_weapon)
    local count = math.min(R.att_count.value, room)
    local made = 0
    for _ = 1, count do
        local mx, my, mz = L.coords(me)
        if mx == nil then
            break
        end
        local a = math.random() * F.TWO_PI
        local r = F.rand(22, 32)
        local x, y = (mx :: number) + math.cos(a) * r, (my :: number) + math.sin(a) * r
        local z = ground_near(x, y, mz :: number)
        local h, why = F.spawn_ped(model, x, y, z + 0.3, heading_to(x, y, mx :: number, my :: number))
        if h == nil then
            notice("Spawn attackers: " .. tostring(why))
            break
        end
        hostile(h :: string, me, weapon)
        add_other(h :: string, "attacker", F.COLOR_RED)
        made += 1
    end
    L.log(string.format("pd attackers: made %d model %s", made, model))
    if made > 0 then
        notice("Attackers: " .. tostring(#X.attackers()))
    end
end

local function vehicle_attackers(heli: boolean)
    local me = L.ped()
    if me == nil then
        notice("Not possible right now")
        return
    end
    local room = attackers_room()
    if room <= 0 then
        notice("Attackers: 18 at most")
        return
    end
    local mx, my, mz = L.coords(me)
    local fx, fy = L.forward(me)
    if mx == nil or fx == nil then
        return
    end
    local d = if heli then 90 else 70
    local x, y = (mx :: number) - (fx :: number) * d, (my :: number) - (fy :: number) * d
    local z = if heli then (mz :: number) + 45 else ground_near(x, y, mz :: number) + 0.5
    local hd = heading_to(x, y, mx :: number, my :: number)
    local vmodel = first_valid(if heli then ATT_HELIS else ATT_CARS)
    if vmodel == nil then
        notice("Not possible right now")
        return
    end
    local v, why = F.spawn_vehicle(vmodel :: string, x, y, z, hd)
    if v == nil then
        notice("Vehicle attackers: " .. tostring(why))
        return
    end
    local veh = v :: string
    add_veh(veh, "att_veh", true)
    engine_on(veh)
    if heli then
        pcall(vise.native.call, "VEHICLE::SET_HELI_BLADES_FULL_SPEED", "h->", veh)
    end
    local model = ATT_MODELS[R.att_model.value] or ATT_MODELS[1]
    local weapon = weapon_hash(R.att_weapon)
    local n = math.min(R.att_count.value, passengers_max(veh) + 1, room)
    local made = 0
    for k = 1, n do
        local vx, vy, vz = L.coords(veh)
        if vx == nil then
            break
        end
        local h = F.spawn_ped(model, (vx :: number) + 2, vy :: number, vz :: number, hd)
        if h == nil then
            break
        end
        local p = h :: string
        pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", p, veh, k - 2)
        local o = add_other(p, "attacker", F.COLOR_RED)
        o.veh = veh
        o.heli = heli
        o.key = if k == 1 then "driver" else "rider"
        if k == 1 and not heli then
            F.keep(p)
            F.fighter(p)
            pcall(vise.native.call, "PED::SET_PED_KEEP_TASK", "h,b->", p, true)
            if weapon ~= 0 then
                F.give_weapon(p, weapon)
            end
            local tx, ty, tz = L.coords(me)
            if tx ~= nil then
                drive_to(p, veh, tx :: number, ty :: number, tz :: number, 30, STYLE_RUSHED, 8.0)
            end
            o.task_at = F.now()
        else
            hostile(p, me, weapon)
        end
        made += 1
    end
    L.log(string.format("pd vehicle attackers: %s with %d", vmodel :: string, made))
    notice(if heli then "Attackers: helicopter on its way" else "Attackers: car on its way")
end

local function attackers_tick(me: string, now: number)
    local myveh = L.vehicle(me)
    for i = #others, 1, -1 do
        local o = others[i]
        if o.kind == "attacker" then
            if not F.exists(o.h) then
                drop_other(o)
            elseif F.is_dead(o.h) then
                if o.dead_at == nil then
                    o.dead_at = now
                    F.remove_blip(o.blip)
                    o.blip = nil
                elseif now - (o.dead_at :: number) > 60 then
                    -- the body goes back to the game
                    L.untrack(o.h)
                    L.release(o.h)
                    drop_other(o)
                end
            elseif o.veh ~= nil and F.exists(o.veh :: string) and in_vehicle(o.h, o.veh :: string) and not o.heli then
                local d = dist_to(o.veh :: string, me)
                if d <= 25 or myveh == o.veh then
                    if o.key ~= "out" then
                        o.key = "out"
                        o.task_at = now
                        leave_vehicle(o.h)
                    end
                elseif o.key == "driver" and now - o.task_at > 3 then
                    o.task_at = now
                    local tx, ty, tz = L.coords(me)
                    if tx ~= nil then
                        drive_to(o.h, o.veh :: string, tx :: number, ty :: number, tz :: number, 30, STYLE_RUSHED, 8.0)
                    end
                elseif o.key == "rider" and now - o.task_at > 5 then
                    o.task_at = now
                    F.combat(o.h, me)
                end
            elseif now - o.task_at > 4 and not F.in_combat_with(o.h, me) then
                o.task_at = now
                F.combat(o.h, me)
            end
        end
    end
end

----------------------------------------------------------------------------- clone, passengers, sentry, dogs, pet

local function clone_me(kind: number)
    local me = L.ped()
    if me == nil then
        notice("Not possible right now")
        return
    end
    local m = F.model_of(me)
    if m == "" then
        notice("Cannot clone this one")
        return
    end
    if kind == 2 and G.room() <= 0 then
        notice("Bodyguards: 16 at most")
        return
    end
    if kind == 3 and attackers_room() <= 0 then
        notice("Attackers: 18 at most")
        return
    end
    -- a neutral clone is one of Self's "My clones" (tag self_clone): the same cap of 10
    if kind ~= 2 and kind ~= 3 and #L.tracked("self_clone") >= MAX_CLONES then
        notice(string.format("%d clones already: Delete clones first", MAX_CLONES))
        return
    end
    local x, y, z = L.front(2.0, me, 0.0)
    if x == nil then
        return
    end
    local hd = (L.heading(me) or 0) + math.pi
    local h, why = F.spawn_ped("0x" .. m, x :: number, y :: number, z :: number, hd)
    if h == nil then
        L.log("clone: " .. tostring(why))
        notice("Cannot clone this one")
        return
    end
    local p = h :: string
    if kind == 2 then
        G.configure(p, me)
        G.arm(p, (G.weapon_choice()))
        G.add_guard(p)
        notice("Clone of me: companion (a bodyguard now)")
    elseif kind == 3 then
        hostile(p, me, weapon_hash(R.att_weapon))
        add_other(p, "attacker", F.COLOR_RED)
        notice("Clone of me: enemy")
    else
        F.keep(p)
        wander(p)
        add_other(p, "clone", nil)
        notice("Clone of me")
    end
end

local function passengers()
    local me = L.ped()
    local v = if me ~= nil then L.vehicle(me) else nil
    if me == nil or v == nil then
        notice("Sit in a vehicle first")
        return
    end
    local veh = v :: string
    local have = #of_kind("passenger", true)
    local made = 0
    for s = 0, passengers_max(veh) - 1 do
        if have + made >= MAX_PASSENGERS then
            break
        end
        if seat_free(veh, s) then
            local vx, vy, vz = L.coords(veh)
            if vx == nil then
                break
            end
            local model = PASSENGER_MODELS[math.random(1, #PASSENGER_MODELS)]
            local h = F.spawn_ped(model, (vx :: number) + 2.5, vy :: number, vz :: number, L.heading(veh) or 0)
            if h == nil then
                break
            end
            local p = h :: string
            pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", p, veh, s)
            G.befriend(p, me)
            F.block_events(p, true)
            add_other(p, "passenger", nil)
            made += 1
        end
    end
    notice(if made > 0 then "Passengers: " .. tostring(made) else "No free seat")
end

local function sentry_here()
    local me = L.ped()
    if me == nil then
        notice("Not possible right now")
        return
    end
    if #of_kind("sentry", true) >= MAX_SENTRIES then
        notice("Sentries: 6 at most")
        return
    end
    local x, y, z = L.front(1.5, me, 0.0)
    if x == nil then
        return
    end
    local h, why = F.spawn_ped(G.model, x :: number, y :: number, z :: number, L.heading(me) or 0)
    if h == nil then
        notice("Sentry here: " .. tostring(why))
        return
    end
    local p = h :: string
    G.befriend(p, me)
    F.fighter(p)
    local w = G.weapon_choice()
    G.arm(p, if w ~= 0 then w else 0x298D4E30) -- unarmed guard weapon: the Duke 556
    stand(p)
    local o = add_other(p, "sentry", F.COLOR_YELLOW)
    o.post = { x :: number, y :: number, z :: number }
    o.key = "stand"
    notice("Sentry placed")
end

local function attack_dogs()
    local me = L.ped()
    if me == nil then
        notice("Not possible right now")
        return
    end
    local have = #of_kind("dog", true)
    if have >= MAX_DOGS then
        notice("Attack dogs: 6 at most")
        return
    end
    local model = first_valid(DOG_MODELS)
    if model == nil then
        notice("Not possible right now")
        return
    end
    local made = 0
    for k = 1, math.min(2, MAX_DOGS - have) do
        local side = if k == 1 then -1.2 else 1.2
        local fx, fy = L.forward(me)
        local mx, my, mz = L.coords(me)
        if mx == nil or fx == nil then
            break
        end
        local x = (mx :: number) - (fx :: number) * 1.5 + (fy :: number) * side
        local y = (my :: number) - (fy :: number) * 1.5 - (fx :: number) * side
        local h = F.spawn_ped(model :: string, x, y, mz :: number, L.heading(me) or 0)
        if h == nil then
            break
        end
        local p = h :: string
        G.befriend(p, me)
        F.fighter(p)
        add_other(p, "dog", nil)
        made += 1
    end
    notice(if made > 0 then "Attack dogs: " .. tostring(have + made) else "Not possible right now")
end

local function spawn_pet(i: number)
    local me = L.ped()
    if me == nil then
        notice("Not possible right now")
        return
    end
    local pets = of_kind("pet", false)
    if #pets >= MAX_PETS then
        -- the oldest pet makes room
        local old = pets[1]
        F.delete(old.h)
        drop_other(old)
    end
    local x, y, z = L.front(-1.5, me, 0.0)
    if x == nil then
        return
    end
    local model = PET_MODELS[i] or PET_MODELS[1]
    local h, why = F.spawn_ped(model, x :: number, y :: number, z :: number, L.heading(me) or 0)
    if h == nil then
        notice("Pet: " .. tostring(why))
        return
    end
    local p = h :: string
    G.befriend(p, me)
    F.block_events(p, true)
    local o = add_other(p, "pet", nil)
    o.name = PET_NAMES[i]
    notice("Pet: " .. (PET_NAMES[i] or "dog"))
end

local dogs = { foe = nil :: string?, since = 0, check_at = 0 }

local function foe_ok(t: string?): boolean
    return t ~= nil and F.exists(t :: string) and not F.is_dead(t :: string) and not X.is_friend(t :: string)
        and not G.is_guard(t :: string)
end

-- followers: pets and attack dogs keep up with you; dogs go for the guards' foe or your target
local function followers_tick(me: string, now: number)
    local on_foot = L.vehicle(me) == nil
    local foe: string? = nil
    if #of_kind("dog", true) > 0 then
        local gt = G.target()
        if foe_ok(gt) then
            dogs.foe, dogs.since = gt, now
        elseif now >= dogs.check_at then
            dogs.check_at = now + 0.5
            local t = G.find_foe(me)
            if foe_ok(t) then
                dogs.foe, dogs.since = t, now
            end
        end
        if not foe_ok(dogs.foe) or now - dogs.since > 20 or dist_to(dogs.foe :: string, me) > 60 then
            dogs.foe = nil
        end
        foe = dogs.foe
    end
    local idx = 0
    for i = #others, 1, -1 do
        local o = others[i]
        if (o.kind == "pet" or o.kind == "dog") then
            if not F.exists(o.h) then
                drop_other(o)
            elseif not F.is_dead(o.h) then
                idx += 1
                if o.kind == "dog" and foe ~= nil then
                    if (o.key ~= "fight" or now - o.task_at > 3) and not F.in_combat_with(o.h, foe :: string) then
                        o.key = "fight"
                        o.task_at = now
                        F.combat(o.h, foe :: string)
                    end
                else
                    local d = dist_to(o.h, me)
                    if on_foot and d > 60 then
                        local x, y, z = L.front(-2.0, me, 0.0)
                        if x ~= nil then
                            F.clear_tasks_now(o.h)
                            F.set_coords(o.h, x :: number, y :: number, z :: number)
                            o.key = ""
                        end
                    elseif o.key ~= "follow" or now - o.task_at > 8 or (d > 6 and F.speed(o.h) < 0.3 and now - o.task_at > 3) then
                        o.key = "follow"
                        o.task_at = now
                        local side = if idx % 2 == 1 then -1 else 1
                        follow(o.h, me, side * (0.8 + 0.4 * idx), -1.2 - 0.3 * idx, 3.0)
                    end
                end
            end
        end
    end
end

local function sentries_tick(now: number)
    local att = X.attackers()
    local gt = G.target()
    for i = #others, 1, -1 do
        local o = others[i]
        if o.kind == "sentry" then
            if not F.exists(o.h) then
                drop_other(o)
            elseif not F.is_dead(o.h) and o.post ~= nil then
                local post = o.post :: { number }
                local best, bd = nil, 60.0
                for _, a in ipairs(att) do
                    local ax, ay, az = L.coords(a)
                    if ax ~= nil then
                        local d = F.dist(ax :: number, ay :: number, az :: number, post[1], post[2], post[3])
                        if d < bd then
                            best, bd = a, d
                        end
                    end
                end
                if best == nil and foe_ok(gt) then
                    local tx, ty, tz = L.coords(gt :: string)
                    if tx ~= nil and F.dist(tx :: number, ty :: number, tz :: number, post[1], post[2], post[3]) < 60 then
                        best = gt
                    end
                end
                if best ~= nil then
                    if (o.key ~= "fight" or now - o.task_at > 4) and not F.in_combat_with(o.h, best :: string) then
                        o.key = "fight"
                        o.task_at = now
                        F.combat(o.h, best :: string)
                    end
                else
                    local sx, sy, sz = L.coords(o.h)
                    local away = if sx ~= nil then F.dist(sx :: number, sy :: number, sz :: number, post[1], post[2], post[3]) else 0
                    if away > 3 then
                        if o.key ~= "back" or now - o.task_at > 6 then
                            o.key = "back"
                            o.task_at = now
                            go_to(o.h, post[1], post[2], post[3], 1.0)
                        end
                    elseif o.key ~= "stand" then
                        o.key = "stand"
                        o.task_at = now
                        stand(o.h)
                    end
                end
            end
        end
    end
end


----------------------------------------------------------------------------- chauffeur

local chauffeur = {
    ped = nil :: string?,
    veh = nil :: string?,
    x = 0, y = 0, z = 0,
    style = STYLE_CALM,
    speed = 20,
    active = false,
    paused = false,
    task_at = -100,
}

local CHAUF_STYLE = { STYLE_CALM, STYLE_FAST, STYLE_RUSHED }
local CHAUF_SPEED = { 20, 32, 45 }
local CHAUF_AGGR = { 0.0, 0.5, 1.0 }
local CHAUF_NAMES = { "Safe", "Fast", "Reckless" }

local function chauffeur_alive(): boolean
    return chauffeur.ped ~= nil and F.exists(chauffeur.ped :: string) and not F.is_dead(chauffeur.ped :: string)
end

local function free_passenger_seat(v: string, prefer: number): number?
    if seat_free(v, prefer) then
        return prefer
    end
    for s = 0, passengers_max(v) - 1 do
        if seat_free(v, s) then
            return s
        end
    end
    return nil
end

local function chauffeur_drive()
    local c, v = chauffeur.ped, chauffeur.veh
    if c == nil or v == nil then
        return
    end
    chauffeur.task_at = F.now()
    drive_to(c :: string, v :: string, chauffeur.x, chauffeur.y, chauffeur.z, chauffeur.speed, chauffeur.style, 10.0)
end

local function chauffeur_to_waypoint(i: number)
    local me = L.ped()
    if me == nil then
        notice("Not possible right now")
        return
    end
    local wx, wy, wz = waypoint()
    if wx == nil then
        notice("Set a waypoint first")
        return
    end
    local cur = L.vehicle(me)
    if chauffeur_alive() and chauffeur.veh ~= nil and F.exists(chauffeur.veh :: string) then
        local v = chauffeur.veh :: string
        if cur ~= v then
            local s = free_passenger_seat(v, 1)
            if s == nil then
                notice("No free seat for you")
                return
            end
            pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", me, v, s)
        end
        if not in_vehicle(chauffeur.ped :: string, v) then
            pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", chauffeur.ped, v, -1)
        end
    else
        local model = first_valid(CHAUF_MODELS)
        if model == nil then
            notice("Not possible right now")
            return
        end
        local v: string? = cur
        if v ~= nil then
            local drv = F.driver(v :: string)
            if drv ~= nil and drv ~= me then
                notice("The car has a driver")
                return
            end
            if free_passenger_seat(v :: string, 0) == nil then
                notice("No free seat for you")
                return
            end
        else
            local carm = first_valid(CHAUF_CARS)
            local x, y, z = L.front(6.0, me, 0.5)
            if carm == nil or x == nil then
                notice("Not possible right now")
                return
            end
            local made, why = F.spawn_vehicle(carm :: string, x :: number, y :: number, z :: number, L.heading(me) or 0)
            if made == nil then
                notice("Chauffeur: " .. tostring(why))
                return
            end
            v = made
            add_veh(made :: string, "chauf_veh", false)
        end
        local veh = v :: string
        local vx, vy, vz = L.coords(veh)
        if vx == nil then
            return
        end
        local h, why = F.spawn_ped(model :: string, (vx :: number) + 2.5, vy :: number, vz :: number, L.heading(veh) or 0)
        if h == nil then
            notice("Chauffeur: " .. tostring(why))
            return
        end
        local c = h :: string
        G.befriend(c, me)
        F.block_events(c, true)
        F.invincible(c, true)
        add_other(c, "chauffeur", nil)
        -- you move over first, then the chauffeur takes the wheel
        local s = free_passenger_seat(veh, if cur ~= nil then 0 else 1)
        if s ~= nil then
            pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", me, veh, s)
        end
        L.wait(0)
        pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", c, veh, -1)
        engine_on(veh)
        chauffeur.ped, chauffeur.veh = c, veh
    end
    local c = chauffeur.ped :: string
    chauffeur.x, chauffeur.y = wx :: number, wy :: number
    local _, _, mz = L.coords(me)
    chauffeur.z = if wz ~= nil and wz ~= 0 then wz :: number else ground_near(wx :: number, wy :: number, (mz or 0) :: number)
    chauffeur.style = CHAUF_STYLE[i] or STYLE_CALM
    chauffeur.speed = CHAUF_SPEED[i] or 20
    chauffeur.active = true
    chauffeur.paused = false
    pcall(vise.native.call, "PED::SET_DRIVER_ABILITY", "h,f32->", c, 1.0)
    pcall(vise.native.call, "PED::SET_DRIVER_AGGRESSIVENESS", "h,f32->", c, CHAUF_AGGR[i] or 0.0)
    L.wait(0)
    chauffeur_drive()
    L.log(string.format("chauffeur: %s to %.0f, %.0f", CHAUF_NAMES[i] or "?", chauffeur.x, chauffeur.y))
    notice("Chauffeur: on the way (" .. (CHAUF_NAMES[i] or "Safe") .. ")")
end

local function chauffeur_tick(me: string, now: number)
    if not chauffeur.active then
        return
    end
    if not chauffeur_alive() or chauffeur.veh == nil or not F.exists(chauffeur.veh :: string) then
        chauffeur.active = false
        return
    end
    local c, v = chauffeur.ped :: string, chauffeur.veh :: string
    local vx, vy = L.coords(v)
    if vx == nil then
        return
    end
    if F.dist2(vx :: number, vy :: number, chauffeur.x, chauffeur.y) < 15 then
        chauffeur.active = false
        brake(c, v)
        notice("Arrived")
        return
    end
    if L.vehicle(me) ~= v then
        -- you got out: it waits
        if not chauffeur.paused then
            chauffeur.paused = true
            brake(c, v)
        end
        return
    end
    local wx, wy, wz = waypoint()
    if wx ~= nil and F.dist2(wx :: number, wy :: number, chauffeur.x, chauffeur.y) > 25 then
        chauffeur.x, chauffeur.y = wx :: number, wy :: number
        chauffeur.z = if wz ~= nil and wz ~= 0 then wz :: number else chauffeur.z
        chauffeur.paused = true -- re-tasked below
    end
    if chauffeur.paused or (F.speed(v) < 0.3 and now - chauffeur.task_at > 10) then
        chauffeur.paused = false
        chauffeur_drive()
    end
end

local function dismiss_chauffeur()
    if not chauffeur_alive() then
        notice("No chauffeur")
        return
    end
    local c = chauffeur.ped :: string
    chauffeur.active = false
    chauffeur.ped = nil
    leave_vehicle(c)
    for _, o in ipairs(others) do
        if o.h == c then
            drop_other(o)
            break
        end
    end
    F.later(5, function()
        if F.exists(c) then
            F.block_events(c, false)
            F.invincible(c, false)
            wander(c)
            L.untrack(c)
            L.release(c)
        end
    end)
    local v = chauffeur.veh
    chauffeur.veh = nil
    if v ~= nil then
        -- a car of ours stays with you; released, so the game takes it back later (spawned cars
        -- are mission entities: without the release it would stay in the world for good)
        for i = #vehs, 1, -1 do
            if vehs[i].h == v then
                F.protected[v :: string] = nil
                L.untrack(v :: string)
                L.release(v :: string)
                table.remove(vehs, i)
            end
        end
    end
    notice("Chauffeur dismissed")
end

-- Gone peds are dropped. Spawned peds are mission entities the game never cleans up, and the caps
-- count living ones only, so a dead pet / dog / sentry / passenger / clone / chauffeur goes back to
-- the game BODY_KEEP_S after its death (attackers: attackers_tick). An attacker car / heli nobody
-- of its crew is alive in, and a chauffeur car that is no longer the chauffeur's, go back too.
local function prune_rest(me: string, now: number)
    for i = #others, 1, -1 do
        local o = others[i]
        if o.kind ~= "attacker" then
            if not F.exists(o.h) then
                drop_other(o)
            elseif o.h ~= me and F.is_dead(o.h) then
                if o.dead_at == nil then
                    o.dead_at = now
                    F.remove_blip(o.blip)
                    o.blip = nil
                elseif now - (o.dead_at :: number) > BODY_KEEP_S then
                    if o.h == chauffeur.ped then
                        chauffeur.active = false
                        chauffeur.ped = nil
                        chauffeur.veh = nil -- its car goes back below once you are out of it
                    end
                    L.untrack(o.h)
                    L.release(o.h)
                    drop_other(o)
                end
            end
        end
    end
    local myveh = L.vehicle(me)
    for i = #vehs, 1, -1 do
        local e = vehs[i]
        if not F.exists(e.h) then
            F.protected[e.h] = nil
            table.remove(vehs, i)
        elseif e.h ~= myveh then
            local busy = false
            if e.kind == "att_veh" then
                for _, o in ipairs(others) do
                    if o.veh == e.h and o.dead_at == nil and F.exists(o.h) then
                        busy = true
                        break
                    end
                end
            else
                busy = e.h == chauffeur.veh
            end
            if busy then
                e.idle_at = nil
            elseif e.idle_at == nil then
                e.idle_at = now
            elseif now - (e.idle_at :: number) > BODY_KEEP_S then
                F.protected[e.h] = nil
                L.untrack(e.h)
                L.release(e.h)
                table.remove(vehs, i)
            end
        end
    end
end

----------------------------------------------------------------------------- player actions

local walk = { mode = 1, x = 0, y = 0, z = 0, at = -100, me = nil :: string? }

local function walk_off_later()
    F.later(0, function()
        if R.walk ~= nil and R.walk.value ~= 1 then
            L.set(R.walk, 1)
        end
    end)
end

local function walk_task(me: string)
    walk.at = F.now()
    if walk.mode == 4 then
        wander(me)
    else
        go_to(me, walk.x, walk.y, walk.z, if walk.mode == 2 then 1.0 else 2.0)
    end
end

local function apply_walk(i: number)
    local me = L.ped()
    if i == 1 then
        if walk.mode ~= 1 and me ~= nil then
            F.clear_tasks(me)
        end
        walk.mode = 1
        return
    end
    if me == nil then
        walk_off_later()
        return
    end
    if L.vehicle(me) ~= nil then
        L.menu_notice("Leave the vehicle first", 3)
        walk.mode = 1
        walk_off_later()
        return
    end
    if i ~= 4 then
        local wx, wy, wz = waypoint()
        if wx == nil then
            L.menu_notice("Set a waypoint first", 3)
            walk.mode = 1
            walk_off_later()
            return
        end
        walk.x, walk.y = wx :: number, wy :: number
        local _, _, mz = L.coords(me)
        walk.z = if wz ~= nil and wz ~= 0 then wz :: number else ground_near(walk.x, walk.y, (mz or 0) :: number)
    end
    walk.mode = i
    walk.me = me
    walk_task(me)
end

local function walk_tick(me: string, now: number)
    if walk.mode == 1 then
        return
    end
    if me ~= walk.me or L.vehicle(me) ~= nil then
        walk.mode = 1
        walk_off_later()
        return
    end
    if walk.mode == 4 then
        return
    end
    local x, y = L.coords(me)
    if x ~= nil and F.dist2(x :: number, y :: number, walk.x, walk.y) < 4 then
        F.clear_tasks(me)
        walk.mode = 1
        walk_off_later()
        notice("Arrived")
        return
    end
    if F.speed(me) < 0.2 and now - walk.at > 5 then
        walk_task(me) -- interrupted or stuck: ask again
    end
end

-- Become nearest animal / Return to my body: control moves into an animal of the world; your
-- character stays hidden, frozen and without collision where it was (as self.luau's possess does).
local body = { orig = nil :: string?, animal = nil :: string?, back_at = -100 }

local function hide_char(p: string, hidden: boolean)
    F.visible(p, not hidden)
    F.collision(p, not hidden)
    F.freeze(p, hidden)
    F.invincible(p, hidden)
end

local function control(p: string): boolean
    local ok, done = pcall(vise.native.call, "PLAYER::_CHANGE_PLAYER_TO_PED", "i32,h,b,b,b->b", 0, p, false, false, false)
    if not ok then
        return false
    end
    -- one tick before anything touches either ped (moving or clearing one on the change's tick crashes)
    L.wait(0)
    for _ = 1, 30 do
        L.util.forget_ped()
        if L.ped() == p then
            return true
        end
        L.wait(50)
    end
    L.util.forget_ped()
    return done == true and L.ped() == p
end

-- A land animal standing on the ground: birds in the air and fish in the water are skipped
-- (taking control of one of those may not be playable on PC).
local function on_land(h: string): boolean
    local okw, wet = pcall(vise.native.call, "ENTITY::IS_ENTITY_IN_WATER", "h->b", h)
    if okw and wet == true then
        return false
    end
    local oka, air = pcall(vise.native.call, "ENTITY::IS_ENTITY_IN_AIR", "h->b", h)
    if oka and air == true then
        return false
    end
    local okh, above = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEIGHT_ABOVE_GROUND", "h,b->f32", h, false)
    if okh and type(above) == "number" and above > 2.5 then
        return false
    end
    return true
end

local function become_animal()
    local me = L.ped()
    if me == nil then
        notice("Not possible right now")
        return
    end
    if body.orig ~= nil and L.ped() == body.animal then
        notice("Return to my body first")
        return
    end
    local sh = L.shared
    if type(sh) == "table" then
        if type(sh.possessing) == "function" and sh.possessing() then
            notice("Return to your character first (Possess)")
            return
        end
        local ma = sh.model_anim
        if type(ma) == "table" and type(ma.is_swapped) == "function" and ma.is_swapped() then
            notice("Go back to your character first (Player Model Menu)")
            return
        end
    end
    if L.vehicle(me) ~= nil then
        notice("Leave the vehicle first")
        return
    end
    local target: string? = nil
    for _, n in ipairs(F.nearby("peds", 30, 24, { alive = true, include_protected = true })) do
        if not F.is_human(n.h) and not G.is_guard(n.h) and (X.is_ours(n.h) or not F.is_mission(n.h)) and on_land(n.h) then
            target = n.h
            break
        end
    end
    if target == nil then
        notice("No land animal within 30 m")
        return
    end
    local a = target :: string
    L.log("animal: become nearest animal")
    if not control(a) then
        notice("The game refused it")
        return
    end
    F.keep(a)
    hide_char(me, true)
    body.orig, body.animal = me, a
    L.track(me, "fun.body_orig", false)
    L.track(a, "fun.body", false)
    notice("You are the animal: Return to my body goes back")
end

local function return_body(quiet: boolean)
    local orig = body.orig
    if orig == nil then
        if not quiet then
            notice("You are in your own body")
        end
        return
    end
    local cur = L.ped()
    if not F.exists(orig :: string) then
        body.orig, body.animal = nil, nil
        notice("Your character is gone: the game will put you back after a death or a load")
        return
    end
    local o = orig :: string
    if cur == o then
        hide_char(o, false)
        body.orig, body.animal = nil, nil
        L.untrack(o)
        return
    end
    hide_char(o, false)
    if cur ~= nil then
        local x, y, z = L.coords(cur)
        if x ~= nil then
            local hd = L.heading(cur) or 0
            F.set_coords(o, (x :: number) + 1.0, y :: number, z :: number)
            F.set_heading(o, hd)
        end
    end
    if not control(o) then
        hide_char(o, true)
        notice("The game refused it")
        return
    end
    if cur ~= nil and F.exists(cur :: string) and cur ~= o then
        L.untrack(cur :: string)
        if not X.is_ours(cur :: string) then
            L.release(cur :: string) -- the animal goes back to the world
        end
    end
    L.untrack(o)
    body.orig, body.animal = nil, nil
    notice("Back to your character")
end

local function body_tick(me: string, now: number)
    if body.orig == nil or body.animal == nil then
        return
    end
    if me == body.orig and now - body.back_at > 5 then
        -- the game gave you your character back by itself (a character switch, a mission or
        -- cutscene): it is shown, unfrozen and gets collision again, the animal goes back
        local a = body.animal :: string
        hide_char(me, false)
        L.untrack(me)
        if F.exists(a) then
            L.untrack(a)
            if not X.is_ours(a) then
                L.release(a)
            end
        end
        body.orig, body.animal = nil, nil
        L.log("animal: control is back on your character")
        return
    end
    if me == body.animal and F.is_dead(me) and now - body.back_at > 5 then
        body.back_at = now
        L.run("Return to my body", function()
            return_body(true)
        end)
    end
end

local function tennis_swing()
    local me = L.ped()
    if me == nil then
        notice("Not possible right now")
        return
    end
    local okh, has = pcall(vise.native.call, "WEAPON::HAS_PED_GOT_WEAPON", "h,u32,i32,b->b", me, RACKET, 0, false)
    if not okh or has ~= true then
        if F.give_weapon(me, RACKET) then
            L.wait(500)
            F.equip(me, RACKET)
            notice("Tennis: adds a racket to your saved weapons. Press again")
        else
            notice("The game refused it")
        end
        return
    end
    F.equip(me, RACKET)
    L.wait(300)
    if type(vise.anim) == "table" then
        for _, s in ipairs(SWINGS) do
            local okd = L.request_anim(s[1], 2000)
            if okd then
                local ok, res = pcall(vise.anim.play, me, s[1], s[2], {
                    loop = false,
                    blend_in = 0.2,
                    blend_out = 0.3,
                    auto_request = true,
                    timeout = 5,
                })
                if ok and (type(res) ~= "table" or res.status ~= "unavailable") then
                    L.log("tennis swing: " .. s[1] .. " " .. s[2])
                    return
                end
            end
        end
    end
    notice("Racket in hand: swing it with the attack button (no swing clip on PC)")
end

----------------------------------------------------------------------------- delete

local function delete_kind(pred: (Other) -> boolean): number
    local me = L.ped()
    local n = 0
    for i = #others, 1, -1 do
        local o = others[i]
        if pred(o) then
            if o.h == me then
                -- you are this ped (Become nearest animal): it stays
                drop_other(o)
            else
                if o.kind == "chauffeur" then
                    chauffeur.active = false
                    chauffeur.ped = nil
                end
                drop_other(o)
                if F.delete(o.h) then
                    n += 1
                end
            end
        end
    end
    return n
end

local function delete_vehs(kinds: { [string]: boolean })
    local me = L.ped()
    local myveh = if me ~= nil then L.vehicle(me) else nil
    for i = #vehs, 1, -1 do
        local e = vehs[i]
        if kinds[e.kind] then
            table.remove(vehs, i)
            F.protected[e.h] = nil
            if e.h == myveh then
                -- you sit in it: it stays, handed back to the game (a spawned car is a mission entity)
                L.untrack(e.h)
                L.release(e.h)
            else
                F.delete(e.h)
            end
            if chauffeur.veh == e.h then
                chauffeur.veh = nil
            end
        end
    end
end

local function delete_attackers()
    local n = delete_kind(function(o: Other): boolean
        return o.kind == "attacker"
    end)
    delete_vehs({ att_veh = true })
    notice("Deleted " .. tostring(n))
end

local function delete_spawned()
    local n = delete_kind(function(_o: Other): boolean
        return true
    end)
    delete_vehs({ att_veh = true, chauf_veh = true })
    dogs.foe = nil
    notice("Deleted " .. tostring(n))
end

-- everyone in a car out of it at once (before the car is deleted): guards, the Lucia / Jason
-- partner (even one still on its way out after the partner row went off), any other occupant
local function empty_car(v: string, me: string?)
    local x, y, z = L.coords(v)
    for seat = -1, passengers_max(v) - 1 do
        local ok, p = pcall(vise.native.call, "VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", v, seat)
        if ok and F.exists(p) and p ~= me then
            F.clear_tasks_now(p)
            if x ~= nil then
                local side = if seat % 2 == 0 then 2.5 else -2.5
                F.set_coords(p, (x :: number) + side, (y :: number) + seat * 0.8, (z :: number) + 0.5)
            end
            for _, gg in ipairs(G.live()) do
                if gg.h == p then
                    gg.task_key = ""
                end
            end
        end
    end
end

local function remove_convoy_cars()
    local me = L.ped()
    local myveh = if me ~= nil then L.vehicle(me) else nil
    local lastveh = F.last_vehicle()
    if convoy.partner ~= nil then
        partner_leave()
    end
    local n = 0
    for i = #convoy.cars, 1, -1 do
        local c = convoy.cars[i]
        local v = c.h
        forget_car(c)
        if v == myveh or v == lastveh then
            -- you sit in it, or it is the car you drove last ("Add my car"): it stays yours
            L.untrack(v)
        elseif F.exists(v) then
            -- nobody goes with the car: a story character or a guard must never be deleted with it
            empty_car(v, me)
            if F.delete(v) then
                n += 1
            end
        end
    end
    table.clear(convoy.assign)
    table.clear(convoy.seated)
    convoy.pending = nil
    notice("Deleted " .. tostring(n))
end

----------------------------------------------------------------------------- tick

local tick_at = 0

local function part(name: string, fn: (...any) -> (), ...: any)
    local ok, err = pcall(fn, ...)
    if not ok then
        L.log_once("bg-more-" .. name, "bodyguards: " .. name .. " failed: " .. L.err_text(err))
    end
end

function X.tick(_dt: number)
    if L == nil then
        return
    end
    local now = F.now()
    if now < tick_at then
        return
    end
    tick_at = now + 0.5
    register_picker()
    local me = L.ped()
    if me == nil then
        return
    end
    if #convoy.cars > 0 or convoy.pending ~= nil or convoy.partner ~= nil then
        part("convoy", convoy_tick, now)
    else
        convoy.status = "0 cars, 0 guards"
        -- no convoy car left: no guard is held for one (fun_guards' vehicle_tick seats them again)
        table.clear(convoy.assign)
    end
    if #others > 0 then
        part("attackers", attackers_tick, me, now)
        part("followers", followers_tick, me, now)
        part("sentries", sentries_tick, now)
    end
    if #others > 0 or #vehs > 0 then
        part("prune", prune_rest, me, now)
    end
    part("chauffeur", chauffeur_tick, me, now)
    part("walk", walk_tick, me, now)
    part("body", body_tick, me, now)
end

----------------------------------------------------------------------------- hot reload / unload

local REBUILD_KINDS = { "attacker", "pet", "dog", "sentry", "passenger", "chauffeur" }

function X.rebuild_from_tracked()
    for _, kind in ipairs(REBUILD_KINDS) do
        for _, h in ipairs(L.tracked(KIND_TAG[kind])) do
            if not X.is_ours(h) and F.exists(h) then
                local o = add_other(h, kind, if kind == "attacker" then F.COLOR_RED elseif kind == "sentry" then F.COLOR_YELLOW else nil)
                if kind == "sentry" then
                    local x, y, z = L.coords(h)
                    if x ~= nil then
                        o.post = { x :: number, y :: number, z :: number }
                    end
                elseif kind == "chauffeur" then
                    chauffeur.ped = h
                end
            end
        end
    end
    for _, kind in ipairs({ "att_veh", "chauf_veh" }) do
        for _, v in ipairs(L.tracked("fun." .. kind)) do
            table.insert(vehs, { h = v, kind = kind, idle_at = nil })
            F.protected[v] = "other"
            if kind == "chauf_veh" then
                chauffeur.veh = v
            end
        end
    end
    for _, v in ipairs(L.tracked("fun.convoy")) do
        if car_index(v) == nil and #convoy.cars < CONVOY_MAX then
            F.protected[v] = "convoy"
            table.insert(convoy.cars, { h = v, blip = F.add_blip(v, F.COLOR_WHITE), task_at = -100, key = "", slow_since = nil, engine = false })
        end
    end
    local orig = L.tracked("fun.body_orig")[1]
    local animal = L.tracked("fun.body")[1]
    if orig ~= nil and animal ~= nil and (L.ped() == animal or L.ped() == orig) then
        -- (back on the character already: body_tick shows it again)
        body.orig, body.animal = orig, animal
    end
end

function X.unload(reason: string)
    local vs = convoy.picker
    convoy.picker = nil
    if type(vs) == "table" and type(vs.set_picker) == "function" then
        pcall(vs.set_picker, "bg_convoy", nil)
    end
    for _, o in ipairs(others) do
        F.remove_blip(o.blip)
        o.blip = nil
    end
    for _, c in ipairs(convoy.cars) do
        F.remove_blip(c.blip)
        c.blip = nil
    end
    local me = L.ped()
    if walk.mode ~= 1 and me ~= nil then
        F.clear_tasks(me)
        walk.mode = 1
    end
    if convoy.partner ~= nil then
        partner_leave()
    end
    if reason == "removed" then
        -- back in your own body at once (no waits on unload)
        if body.orig ~= nil and F.exists(body.orig :: string) then
            local o = body.orig :: string
            local cur = me
            hide_char(o, false)
            if cur ~= nil and cur ~= o then
                local x, y, z = L.coords(cur)
                if x ~= nil then
                    F.set_coords(o, (x :: number) + 1.0, y :: number, z :: number)
                end
            end
            pcall(vise.native.call, "PLAYER::_CHANGE_PLAYER_TO_PED", "i32,h,b,b,b->b", 0, o, false, false, false)
            L.untrack(o)
            if cur ~= nil then
                L.untrack(cur)
            end
        end
        body.orig, body.animal = nil, nil
        -- a vehicle you sit in is never deleted with the menu
        local myveh = if me ~= nil then L.vehicle(me) else nil
        if myveh ~= nil then
            -- a tracked (spawned) one is handed back instead of deleted under you
            local spawned = table.find(L.tracked(), myveh) ~= nil
            L.untrack(myveh)
            if spawned then
                L.release(myveh)
            end
        end
        for _, o in ipairs(others) do
            F.protected[o.h] = nil
        end
        for _, e in ipairs(vehs) do
            F.protected[e.h] = nil
        end
        for _, c in ipairs(convoy.cars) do
            F.protected[c.h] = nil
        end
        table.clear(others)
        table.clear(vehs)
        table.clear(convoy.cars)
        table.clear(convoy.assign)
        table.clear(convoy.seated)
    end
end

----------------------------------------------------------------------------- build

function X.build(Lapi: any, guards: any, _lib: any)
    L = Lapi
    G = guards

    ------------------------------------------------------------ Vehicle convoy
    local cv = L.page("bg_convoy", "Vehicle convoy")
    R.convoy = cv:toggle({
        label = "Convoy (guards drive behind me)",
        default = false,
        help = "Guards follow you in convoy cars.",
        on_enable = function(_row: any)
            convoy.missing_partner_said = false
            if #convoy.cars == 0 then
                L.menu_notice("Add convoy cars below", 3)
            end
        end,
        on_disable = function(_row: any)
            partner_leave()
            release_guards()
        end,
    })
    cv:info({
        label = "Convoy",
        icon_hash = 0xc2e118e,
        icon = ic(0xc2e118e),
        help = "Convoy status (cars, guards).",
        value_text = function(_row: any): string?
            return convoy.status
        end,
    })
    R.follow_dist = cv:slider({
        label = "Follow distance (m, 0 = game)",
        min = 0,
        max = 40,
        step = 2,
        default = 0,
        icon_hash = 0x17a33492,
        icon = ic(0x17a33492),
        help = "Distance the convoy keeps.",
    })
    R.per_car = cv:slider({
        label = "Guards per car (0 = fill)",
        min = 0,
        max = 4,
        step = 1,
        default = 1,
        icon_hash = 0x15e833d8,
        icon = ic(0x15e833d8),
        help = "Guards per convoy car.",
    })
    R.partner = cv:toggle({
        label = "Lucia / Jason drives closest",
        default = false,
        icon_hash = 0x333df4ff,
        icon = ic(0x333df4ff),
        help = "The partner drives the car closest to you.",
        on_enable = function(_row: any)
            convoy.missing_partner_said = false
        end,
        on_disable = function(_row: any)
            partner_leave()
        end,
    })
    R.catchup = cv:toggle({
        label = "Catch up by teleport",
        default = false,
        icon_hash = 0x9d9cbba2,
        icon = ic(0x9d9cbba2),
        help = "Convoy cars that fall far behind are teleported closer.",
    })
    cv:separator("Convoy cars (up to 8)")
    cv:action({
        label = "Add nearest empty car",
        instant = true,
        help = "Adds the nearest empty car to the convoy (up to 8).",
        on_select = function(_row: any)
            if #convoy.cars >= CONVOY_MAX then
                notice("The convoy is full (8 cars)")
                return
            end
            -- never a mission / story vehicle (Remove convoy cars deletes what was added)
            for _, n in ipairs(F.nearby("vehs", 40, 12, { no_mission = true })) do
                if car_index(n.h) == nil and F.driver(n.h) == nil and n.h ~= convoy.pending and convoy_type_ok(n.h) then
                    X.convoy_add(n.h, true)
                    return
                end
            end
            notice("No empty car within 40 m")
        end,
    })
    cv:action({
        label = "Add my car (I take another)",
        instant = true,
        help = "Adds your car to the convoy (it joins once you are out of it).",
        on_select = function(_row: any)
            local v = L.vehicle() or F.last_vehicle()
            if v == nil then
                notice("Sit in a vehicle first")
                return
            end
            X.convoy_add(v :: string, true)
        end,
    })
    cv:submenu("Spawn convoy car (vehicle list)", "veh_spawn", {
        icon_hash = 0x682549aa,
        icon = ic(0x682549aa),
        help = "Opens Spawn Vehicle: the picked car joins the convoy.",
    })
    R.garage_slot = cv:slider({
        label = "Garage slot",
        min = 1,
        max = 10,
        step = 1,
        default = 1,
        icon_hash = 0x79b23f08,
        icon = ic(0x79b23f08),
        help = "Garage slot used by 'Spawn garage car' (Garage bank 1).",
    })
    cv:info({
        label = "In this slot",
        icon_hash = 0x9fb6c800,
        icon = ic(0x9fb6c800),
        help = "What the slot holds or 'empty'.",
        value_text = function(_row: any): string?
            return slot_text(R.garage_slot.value)
        end,
    })
    cv:action({
        label = "Spawn garage car (slot above)",
        icon_hash = 0x79b23f08,
        icon = ic(0x79b23f08),
        help = "Spawns the saved garage car as a convoy car.",
        on_select = function(_row: any)
            if #convoy.cars >= CONVOY_MAX then
                notice("The convoy is full (8 cars)")
                return
            end
            local vg = L.veh_garage
            if type(vg) ~= "table" or type(vg.spawn) ~= "function" then
                notice("Garage not available")
                return
            end
            local car = garage_car(R.garage_slot.value)
            if type(car) ~= "table" then
                notice("No car saved in this Garage slot")
                return
            end
            local me = L.ped()
            if me == nil then
                notice("Not possible right now")
                return
            end
            local before = L.vehicle(me)
            local bx, by, bz = L.coords(me)
            local ok, v = pcall(vg.spawn, car)
            if not ok then
                L.log("garage: spawn failed: " .. L.err_text(v))
                notice("Not possible right now")
                return
            end
            if type(v) ~= "string" or not F.exists(v) then
                L.log(string.format("garage: spawn of slot %d timed out", R.garage_slot.value))
                return
            end
            seat_back(me, v, before, bx, by, bz)
            X.convoy_add(v, true)
        end,
    })
    cv:action({
        label = "Remove convoy cars",
        instant = true,
        help = "Deletes the convoy cars (not the one you sit in).",
        on_select = function(_row: any)
            remove_convoy_cars()
        end,
    })

    ------------------------------------------------------------ Spawn and attackers
    local att = L.page("bg_attackers", "Spawn and attackers")
    local witems = {}
    for _, w in ipairs(G.WEAPONS) do
        table.insert(witems, w[1] :: string)
    end
    R.att_model = att:list({
        label = "Model",
        items = { "Cartel", "Armored SWAT", "Security" },
        default = 1,
        help = "Attacker model: Cartel, Armored SWAT, Security.",
    })
    R.att_count = att:slider({
        label = "Count",
        min = 1,
        max = 6,
        step = 1,
        default = 3,
        help = "Number of attackers.",
    })
    R.att_weapon = att:list({
        label = "Weapon",
        items = witems,
        default = 5, -- Duke 556
        help = "Weapon the attackers get.",
    })
    att:action({
        label = "Spawn attackers",
        help = "Spawns attackers that fight you (your guards fight back).",
        on_select = function(_row: any)
            spawn_attackers()
        end,
    })
    att:list({
        label = "Vehicle attackers",
        items = { "Car", "Heli (?)" },
        default = 1,
        help = "Press: attackers arrive in a car or helicopter.",
        on_select = function(i: number, _item: any, _row: any)
            vehicle_attackers(i == 2)
        end,
    })
    att:list({
        label = "Clone of me as",
        items = { "Neutral", "Companion", "Enemy" },
        default = 1,
        help = "Press: spawns a clone of you: neutral, companion (joins your bodyguards) or enemy.",
        on_select = function(i: number, _item: any, _row: any)
            clone_me(i)
        end,
    })
    att:action({
        label = "Passengers in my car",
        help = "Fills your car's seats with peds.",
        on_select = function(_row: any)
            passengers()
        end,
    })
    att:action({
        label = "Sentry here",
        help = "Places an armed sentry at your position.",
        on_select = function(_row: any)
            sentry_here()
        end,
    })
    att:action({
        label = "Attack dogs (?)",
        help = "Spawns attack dogs: they follow you and go for your target.",
        on_select = function(_row: any)
            attack_dogs()
        end,
    })
    att:action({
        label = "Delete attackers",
        instant = true,
        help = "Deletes spawned attackers.",
        on_select = function(_row: any)
            delete_attackers()
        end,
    })

    ------------------------------------------------------------ Other peds
    local op = L.page("bg_other_peds", "Other peds")
    op:submenu("Spawn and attackers", "bg_attackers", { help = "Opens Spawn and attackers." })
    op:separator("Pet & chauffeur")
    op:list({
        label = "Pet",
        items = PET_NAMES,
        default = 1,
        help = "Press: spawns a pet dog that follows you (3 at most).",
        on_select = function(i: number, _item: any, _row: any)
            spawn_pet(i)
        end,
    })
    op:list({
        label = "Chauffeur to waypoint",
        items = CHAUF_NAMES,
        default = 1,
        help = "Press: a chauffeur drives you to the waypoint: safe, fast, reckless.",
        on_select = function(i: number, _item: any, _row: any)
            chauffeur_to_waypoint(i)
        end,
    })
    op:action({
        label = "Dismiss chauffeur",
        instant = true,
        help = "Dismisses the chauffeur.",
        on_select = function(_row: any)
            dismiss_chauffeur()
        end,
    })
    op:separator("Clean up")
    op:action({
        label = "Delete spawned peds",
        instant = true,
        help = "Deletes peds spawned by these rows (pets, chauffeur, attackers, clones, sentries, dogs, passengers).",
        on_select = function(_row: any)
            delete_spawned()
        end,
    })

    ------------------------------------------------------------ Player actions
    local pa = L.page("bg_player_actions", "Player actions")
    R.walk = pa:list({
        label = "Walk me to waypoint",
        items = { "Off", "Walk", "Run", "Wander" },
        default = 1,
        help = "Your character walks / runs / wanders to the waypoint by itself.",
        on_change = function(i: number, _item: any, _row: any)
            apply_walk(i)
        end,
    })
    pa:action({
        label = "Become nearest animal",
        help = "Possesses the nearest animal (30 m).",
        on_select = function(_row: any)
            become_animal()
        end,
    })
    pa:action({
        label = "Return to my body",
        help = "Back from the animal to your character.",
        on_select = function(_row: any)
            return_body(false)
        end,
    })
    pa:action({
        label = "Tennis swing (+racket, saved)",
        help = "Gives a racket (it stays in your weapons) and plays a tennis swing.",
        on_select = function(_row: any)
            tennis_swing()
        end,
    })

    L.on_disable_all(function()
        if R.walk.value ~= 1 then
            L.set(R.walk, 1)
        end
    end)
end

return X
