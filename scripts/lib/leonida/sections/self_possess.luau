-- Leonida Menu (PC) - section "self": Stealth & invisibility (PS5 page 0xcf) and Possess,
-- clone, forcefield (0xd0). Built by self.luau (M.build), ticked by its on_tick (M.tick).
-- Row notes: docs/sections_v07/self.md.
-- No natives at load time or in build (CORE_API.md section 9 rule 2).

local C = require("leonida/sections/self_core")
local AB = require("leonida/sections/self_abilities")

local M = {}

local L: any = nil
local st = C.st
local rows = C.rows
local every, now = C.every, C.now

local MAX_CLONES = 10

-- "Possess button (hold)" -> vise.input pad button name
local POSSESS_BUTTONS = { "X", "Y", "B", "LB", "RB", "LS", "RS", "DPAD_UP", "DPAD_DOWN", "DPAD_LEFT", "DPAD_RIGHT" }

----------------------------------------------------------------------------- invisibility

local function apply_invisible(ped: string)
    local pct = C.val(rows.alpha, 0)
    if pct <= 0 then
        C.visible(ped, false)
    else
        C.visible(ped, true)
        pcall(vise.native.call, "ENTITY::SET_ENTITY_ALPHA", "h,i32,b->", ped, math.floor(pct * 255 / 100 + 0.5), false)
    end
end

local function clear_invisible(ped: string)
    C.visible(ped, true)
    pcall(vise.native.call, "ENTITY::RESET_ENTITY_ALPHA", "h->", ped)
end

----------------------------------------------------------------------------- incognito

local function undetectable(ped: string, on: boolean)
    pcall(vise.native.call, "LAW::_SUPPRESS_LAW_DETECTION_FOR_PED", "h,b->", ped, on)
    pcall(vise.native.call, "LAW::_SUPPRESS_WITNESSES_FOR_PED", "h,b->", ped, on)
end

local function incognito_apply(ped: string)
    -- "protected" (CHANGELOG): invincible through the section's holder, so God mode / Hulk
    -- switching off does not take it away and Incognito off leaves theirs alone
    C.hold_invincible("incognito", true)
    C.set_invincible(ped, true)
    pcall(vise.native.call, "PLAYER::SET_EVERYONE_IGNORE_PLAYER", "h,b->", ped, true)
    C.police_ignore(ped, true)
    undetectable(ped, true)
    C.crimes_no_stars(ped, true)
    C.wanted_ignored(ped, true)
end

-- Off: only what no other row still wants goes back (the Wanted Level Menu rows keep theirs).
local function incognito_undo(ped: string)
    pcall(vise.native.call, "PLAYER::SET_EVERYONE_IGNORE_PLAYER", "h,b->", ped, false)
    undetectable(ped, false)
    if not C.on(rows.police_ignore) then
        C.police_ignore(ped, false)
    end
    if not C.on(rows.crimes) then
        C.crimes_no_stars(ped, false)
    end
    if not C.on(rows.never) then
        C.wanted_ignored(ped, false)
    end
end

----------------------------------------------------------------------------- possess

local function take_control(p: string): boolean
    local ok, r = pcall(vise.native.call, "PLAYER::_CHANGE_PLAYER_TO_PED", "i32,h,b,b,b->b", 0, p, false, false, false)
    if not ok then
        return false
    end
    for _ = 1, 30 do
        if C.fresh_ped() == p then
            return true
        end
        L.wait(50)
    end
    return r == true and C.fresh_ped() == p
end

local function hide_ped(p: string, hidden: boolean)
    C.visible(p, not hidden)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", p, not hidden, not hidden, false)
    C.freeze(p, hidden)
    if hidden then
        pcall(vise.native.call, "ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", p, true)
    else
        C.set_invincible(p, C.wants_invincible())
        if not C.on(rows.invisible) then
            pcall(vise.native.call, "ENTITY::RESET_ENTITY_ALPHA", "h->", p)
        end
    end
end

local function is_spooner_ped(p: string): boolean
    local fun = L.fun
    if type(fun) == "table" and type(fun.spooner_peds) == "function" then
        local ok, list = pcall(fun.spooner_peds)
        if ok and type(list) == "table" then
            for _, h in ipairs(list) do
                if h == p then
                    return true
                end
            end
        end
    end
    return false
end

-- Why `p` can't be possessed (nil: it can). Kerosene src/game.cpp npcRefused: never the
-- player, story characters, the dead, animals, peds in vehicles, or a scene's cast
-- (population types other than 1..5: taking the prison prologue's inmates crashed the game).
-- Clones and Spooner peds (v0.7) are allowed.
local function possess_refused(p: string, me: string): string?
    if not L.exists(p) then
        return "That ped is gone"
    end
    if p == me then
        return "That's you"
    end
    if st.possess ~= nil and p == st.possess.orig then
        return "That's your own character: use Return to my character"
    end
    local okp, isp = pcall(vise.native.call, "PED::IS_PED_A_PLAYER", "h->b", p)
    if okp and isp == true then
        return "That's you"
    end
    local okd, dead = pcall(vise.native.call, "PED::IS_PED_DEAD_OR_DYING", "h,b->b", p, true)
    if okd and dead == true then
        return "That ped is dead"
    end
    local okh, human = pcall(vise.native.call, "PED::IS_PED_HUMAN", "h->b", p)
    if okh and human ~= true then
        return "Animals can't be possessed"
    end
    if C.is_story_ped(p) then
        return "Story characters can't be possessed"
    end
    if C.in_vehicle(p) then
        return "That ped is in a vehicle"
    end
    for _, c in ipairs(L.tracked("self_clone")) do
        if c == p then
            return nil
        end
    end
    if is_spooner_ped(p) then
        return nil
    end
    local okt, pop = pcall(vise.native.call, "ENTITY::GET_ENTITY_POPULATION_TYPE", "h->u32", p)
    if okt and type(pop) == "number" and (pop < 1 or pop > 5) then
        return "That ped belongs to a scene the game runs"
    end
    return nil
end

local function story_ped_of(hash: number): string?
    if hash ~= C.PERSCHAR_JASON and hash ~= C.PERSCHAR_LUCIA then
        return nil
    end
    local ok, pc = pcall(vise.native.call, "PERSCHAR::_QUERY_PERSCHAR_INDEX_FROM_HASH", "u32->h", hash)
    if ok and L.handle_ok(pc) then
        local okp, p = pcall(vise.native.call, "PERSCHAR::_GET_PERSCHAR_PED_INDEX", "h->h", pc)
        if okp and L.exists(p) then
            return p
        end
    end
    return nil
end

-- Job worker (waits).
local function possess_ped(target: string): boolean
    local me = C.fresh_ped()
    if me == nil then
        C.notice("Not possible right now")
        return false
    end
    if C.in_vehicle(me) then
        C.notice("Leave the vehicle first")
        return false
    end
    local why = possess_refused(target, me)
    if why ~= nil then
        C.notice(why)
        return false
    end
    local ma = if type(L.shared) == "table" then L.shared.model_anim else nil
    if st.possess == nil and type(ma) == "table" and type(ma.is_swapped) == "function" and ma.is_swapped() then
        C.notice("Go back to your character first (Player Model Menu)")
        return false
    end
    local first = st.possess == nil
    local orig = if first then me else st.possess.orig
    local orig_char = if first then C.current_char() else st.possess.orig_char
    L.log(string.format("possess %s (req %d)", C.hex_handle(target), if first then 1 else 2))
    if not take_control(target) then
        C.notice("The game refused it")
        return false
    end
    pcall(vise.native.call, "ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", target, true, true)
    if first then
        hide_ped(me, true)
    else
        if me ~= orig and L.exists(me) then
            if C.wants_invincible() then
                C.set_invincible(me, false)
            end
            clear_invisible(me)
            L.release(me)
        end
    end
    st.possess = { orig = orig, orig_char = orig_char, body = target, dead_at = nil }
    L.notify("Possessed")
    return true
end

-- Job worker (waits). quiet: no "already" notice.
local function return_home(quiet: boolean): boolean
    local ps = st.possess
    if ps == nil then
        if not quiet then
            C.notice("You are already your own character")
        end
        return false
    end
    local cur = C.fresh_ped()
    local orig = ps.orig
    if not L.exists(orig) or C.is_dead(orig) then
        orig = story_ped_of(ps.orig_char)
    end
    if orig == nil then
        C.notice("Your character is gone: the game will put you back after a death or a load")
        st.possess = nil
        return false
    end
    if cur == orig then
        hide_ped(orig, false)
        st.possess = nil
        return true
    end
    hide_ped(orig, false)
    if cur ~= nil then
        local x, y, z = C.coords(cur)
        if x ~= nil then
            local h = L.heading(cur) or 0
            C.teleport(orig, x + math.cos(h) * 1.5, y + math.sin(h) * 1.5, z)
            pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", orig, h)
        end
    end
    if not take_control(orig) then
        hide_ped(orig, true)
        C.notice("The game refused it")
        return false
    end
    if cur ~= nil and L.exists(cur) and cur ~= orig then
        if C.wants_invincible() then
            C.set_invincible(cur, false)
        end
        clear_invisible(cur)
        L.release(cur)
    end
    st.possess = nil
    L.notify("Back to your character")
    return true
end

-- Nearest possessable ped within the radius (job worker).
local function nearest_possessable(me: string, radius: number): string?
    local mx, my, mz = C.coords(me)
    if mx == nil then
        return nil
    end
    local list = {}
    for _, p in ipairs(C.nearby_peds(me, 128)) do
        local x, y, z = C.coords(p)
        if x ~= nil then
            local d = math.sqrt((x - mx) ^ 2 + (y - my) ^ 2 + (z - mz) ^ 2)
            if d <= radius then
                table.insert(list, { p = p, d = d })
            end
        end
    end
    table.sort(list, function(a, b)
        return a.d < b.d
    end)
    -- up to ~10 natives per candidate: a crowd of refused peds (a scene's cast) is checked
    -- 12 per tick instead of all in one tick
    for i, e in ipairs(list) do
        if i % 12 == 0 then
            L.wait(0)
        end
        if possess_refused(e.p, me) == nil then
            return e.p
        end
    end
    return nil
end

local function aimed_ped(): string?
    local idx = C.player_idx()
    local ok_aim, aiming = pcall(vise.native.call, "PLAYER::IS_PLAYER_FREE_AIMING", "i32->b", idx)
    if not ok_aim or aiming ~= true then
        return nil
    end
    local out = buffer.create(16)
    local ok, got = pcall(vise.native.call, "PLAYER::GET_ENTITY_PLAYER_IS_FREE_AIMING_AT", "i32,buf->b", idx, out)
    if not ok or got ~= true then
        return nil
    end
    local h = buffer.readstring(out, 0, 16)
    if not L.handle_ok(h) then
        return nil
    end
    local okp, isped = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_PED", "h->b", h)
    if okp and isped == true then
        return h
    end
    return nil
end

-- The ped you face (aimed at, else the nearest one within 6 m in front of you).
local function faced_ped(me: string): string?
    local a = aimed_ped()
    if a ~= nil then
        return a
    end
    local mx, my, mz = C.coords(me)
    local fx, fy = L.forward(me)
    if mx == nil or fx == nil then
        return nil
    end
    local best, best_d = nil, 6.0
    for _, p in ipairs(C.nearby_peds(me, 32)) do
        if p ~= me then
            local x, y, z = C.coords(p)
            if x ~= nil and math.abs(z - mz) < 2.5 then
                local dx, dy = x - mx, y - my
                local d = math.sqrt(dx * dx + dy * dy)
                if d < best_d and d > 0.1 and (dx * fx + dy * fy) / d > 0.6 then
                    best, best_d = p, d
                end
            end
        end
    end
    return best
end

local function hold_button_tick()
    if L.is_open() then
        st.hold_since = nil
        return
    end
    local btn = POSSESS_BUTTONS[C.val(rows.possess_button, 1)] or "X"
    -- R3 + a button is how hotkeys start: not a possess (unless R3 itself is the button)
    if not C.pad_down(btn) or (btn ~= "RS" and C.pad_down("RS")) then
        st.hold_since = nil
        return
    end
    if st.hold_since == nil then
        st.hold_since = now()
        return
    end
    if now() - st.hold_since < 0.6 then
        return
    end
    st.hold_since = now() + 5 -- no repeat while still held
    local me = L.ped()
    if me == nil then
        return
    end
    local target = faced_ped(me)
    if target == nil then
        L.menu_notice("Face a person first", 2)
        return
    end
    L.run("Possess nearest ped", function(t)
        possess_ped(t)
    end, target)
end

----------------------------------------------------------------------------- companions

-- Members of the player's group (Kerosene/V: GET_PED_GROUP_INDEX + GET_PED_AS_GROUP_MEMBER),
-- without story characters and the Bodyguard Menu's guards (that menu manages them).
local function companions(): { string }
    local me = L.ped()
    if me == nil then
        return {}
    end
    local okg, grp = pcall(vise.native.call, "PED::GET_PED_GROUP_INDEX", "h->h", me)
    if not okg or not L.handle_ok(grp) then
        return {}
    end
    local friends = C.friends()
    local out, seen = {}, {}
    for i = 0, 19 do
        local okm, p = pcall(vise.native.call, "PED::GET_PED_AS_GROUP_MEMBER", "h,i32->h", grp, i)
        if okm and L.handle_ok(p) and L.exists(p) and p ~= me and not seen[p] then
            seen[p] = true
            if not friends[p] and not C.is_story_ped(p) then
                table.insert(out, p)
            end
        end
    end
    return out
end

----------------------------------------------------------------------------- forcefield

local function forcefield_tick()
    local mode = C.val(rows.forcefield, 1)
    if mode <= 1 or not every("forcefield", 0.15) then
        return
    end
    local me = L.ped()
    if me == nil then
        return
    end
    local mx, my, mz = C.coords(me)
    if mx == nil then
        return
    end
    local push = mode == 2 or mode == 4
    local destroy = mode == 3 or mode == 4
    local my_veh = L.vehicle(me)
    local friends = C.friends()
    st.ff_exploded = st.ff_exploded or {}
    local n = 0
    for _, p in ipairs(C.nearby_peds(me, 48)) do
        if n >= 24 then
            break
        end
        if p ~= me and not friends[p] and (st.possess == nil or p ~= st.possess.orig) then
            local x, y, z = C.coords(p)
            if x ~= nil then
                local dx, dy, dz = x - mx, y - my, z - mz
                local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                if d <= 10 and not C.in_vehicle(p) and not C.is_story_ped(p) then
                    n += 1
                    if destroy and d <= 8 and not C.is_dead(p) then
                        C.set_health(p, 0)
                    end
                    if push and d > 0.1 then
                        C.push_world(p, dx / d * 30, dy / d * 30, 6)
                    end
                end
            end
        end
    end
    for _, v in ipairs(C.nearby_vehicles(me, 48)) do
        if n >= 32 then
            break
        end
        if v ~= my_veh then
            local x, y, z = C.coords(v)
            if x ~= nil then
                local dx, dy, dz = x - mx, y - my, z - mz
                local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                if d <= 12 then
                    n += 1
                    if push and d > 0.1 then
                        C.push_world(v, dx / d * 30, dy / d * 30, 4)
                    end
                    if destroy and d >= 6 and st.ff_exploded[v] == nil then
                        st.ff_exploded[v] = now()
                        pcall(vise.native.call, "VEHICLE::EXPLODE_VEHICLE", "h,b,b,h->", v, false, false, C.NOH)
                    end
                end
            end
        end
    end
    if every("forcefield.prune", 10) then
        for h, t in pairs(st.ff_exploded) do
            if now() - t > 30 then
                st.ff_exploded[h] = nil
            end
        end
    end
end

----------------------------------------------------------------------------- clones

local function same_model(a: string?, b: string?): boolean
    return a ~= nil and b ~= nil and a == b
end

-- Job worker: `src`'s whole outfit collection (clothes, hair, face) onto `p` of the same model.
local function dress_like(p: string, src: string): boolean
    local ma = if type(L.shared) == "table" then L.shared.model_anim else nil
    local coll = if type(ma) == "table" then ma.coll else nil
    if type(coll) ~= "table" or type(coll.copy) ~= "function" or type(coll.apply) ~= "function" then
        return false
    end
    if not L.exists(src) or not L.exists(p) then
        return false
    end
    local okc, c = pcall(coll.copy, src)
    if not okc or type(c) ~= "number" then
        return false
    end
    -- apply releases the collection itself (also when the game refuses it)
    local oka, done = pcall(coll.apply, p, c)
    if not oka then
        if type(coll.release) == "function" then
            pcall(coll.release, c)
        end
        L.log("clone: outfit copy failed: " .. L.err_text(done))
        return false
    end
    return done == true
end

-- Job worker.
local function clone_me()
    local me = L.ped()
    if me == nil then
        C.notice("Not possible right now")
        return
    end
    if #L.tracked("self_clone") >= MAX_CLONES then
        C.notice(string.format("%d clones already: Delete clones first", MAX_CLONES))
        return
    end
    local model = C.model_of(me)
    if model == nil then
        C.notice("Not possible right now")
        return
    end
    local x, y, z = L.front(2.0, me, 0.0)
    local h = L.heading(me) or 0
    if x == nil then
        return
    end
    local accepted = false
    for _ = 1, 20 do
        local ok, r = pcall(vise.native.call, "VISE::_CREATE_PED", "u64,v3,f32->i32", model, x, y, z, h + math.pi)
        if ok and r == 1 then
            accepted = true
            break
        end
        L.wait(0)
    end
    if not accepted then
        C.notice("The game refused it")
        return
    end
    local known = {}
    for _, c in ipairs(L.tracked("self_clone")) do
        known[c] = true
    end
    for _ = 1, 30 do
        L.wait(100)
        local cur = L.ped()
        if cur == nil then
            return
        end
        for _, p in ipairs(C.nearby_peds(cur, 64)) do
            if p ~= cur and not known[p] and same_model(C.model_of(p), model) then
                local px, py, pz = C.coords(p)
                if px ~= nil and (px - x) ^ 2 + (py - y) ^ 2 + (pz - z) ^ 2 < 16 then
                    pcall(vise.native.call, "ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", p, true, true)
                    L.track(p, "self_clone", true)
                    -- v0.7: model AND outfit. A new ped wears its model's default outfit, so your
                    -- outfit collection is copied onto it (model_anim's coll.copy / coll.apply, job)
                    local dressed = dress_like(p, cur)
                    L.notify(if dressed then "Clone of me" else "Clone of me (outfit not copied)")
                    return
                end
            end
        end
    end
    C.notice("The clone did not appear (the game may have no room for more people)")
end

----------------------------------------------------------------------------- page builders

local function build_stealth()
    local page = L.page("self_stealth", "Stealth & invisibility")

    rows.incognito = page:toggle({
        label = "Incognito mode",
        help = "Ignored, unseen by enemies, never wanted and protected, while you stay visible and controllable. Off restores the previous settings.",
        on_enable = function(_row)
            local ped = L.ped()
            if ped ~= nil then
                incognito_apply(ped)
            end
        end,
        on_tick = function(_dt, _row)
            local ped = L.ped()
            if ped == nil then
                return
            end
            if L.ped_changed() or every("incognito", 2.0) then
                incognito_apply(ped)
            end
            if every("incognito.wanted", 0.5) and C.wanted_level(ped) > 0 then
                pcall(vise.native.call, "PLAYER::CLEAR_PLAYER_WANTED_LEVEL", "h->", ped)
            end
            pcall(vise.native.call, "LAW::SUPPRESS_CRIME_THIS_FRAME", "h,u32,i32,i32,i32->", ped, 0, 8, 0, 0)
        end,
        on_disable = function(_row)
            C.hold_invincible("incognito", false)
            local hidden = if st.possess ~= nil then st.possess.orig else nil
            for _, p in ipairs(C.peds_to_reset()) do
                incognito_undo(p)
                if p ~= hidden then
                    C.release_invincible(p)
                end
            end
        end,
    })

    page:separator("Invisible")

    rows.invisible = page:toggle({
        label = "Invisible",
        help = "Your model is hidden (Invisible alpha: 0 = fully hidden).",
        on_enable = function(_row)
            local ped = L.ped()
            if ped ~= nil then
                apply_invisible(ped)
            end
        end,
        on_tick = function(_dt, _row)
            if C.on(rows.flash) then
                return -- Flash invisibility owns the look while it is on
            end
            if L.ped_changed() or every("invisible", 0.5) then
                local ped = L.ped()
                if ped ~= nil then
                    apply_invisible(ped)
                end
            end
        end,
        on_disable = function(_row)
            local ped = L.ped()
            if ped ~= nil then
                clear_invisible(ped)
            end
        end,
    })

    rows.alpha = page:slider({
        label = "Invisible alpha (%)",
        min = 0,
        max = 100,
        step = 10,
        default = 0,
        unit = " %",
        help = "How much of you shows while Invisible is on (0 = invisible).",
        on_change = function(_v, _row)
            if C.on(rows.invisible) then
                local ped = L.ped()
                if ped ~= nil then
                    apply_invisible(ped)
                end
            end
        end,
    })
end

local function build_possess()
    local page = L.page("self_possess", "Possess, clone, forcefield")

    rows.forcefield = page:list({
        label = "Forcefield",
        items = { "Off", "Push", "Destroy", "Push + Destroy" },
        default = 1,
        help = "People and vehicles near you are pushed away, destroyed, or both.",
    })

    page:separator("Possess")

    rows.possess_radius = page:slider({
        label = "Possess radius (m)",
        min = 10,
        max = 500,
        step = 10,
        default = 150,
        unit = " m",
        fast_step = 50,
        help = "How far Possess nearest ped looks.",
    })

    page:action({
        label = "Possess nearest ped",
        help = "Take control of the nearest person within the radius.",
        on_select = function(_row)
            local me = L.ped()
            if me == nil then
                C.notice("Not possible right now")
                return
            end
            local radius = C.val(rows.possess_radius, 150)
            local target = nearest_possessable(me, radius)
            if target == nil then
                C.notice(string.format("Nobody to possess within %d m", radius))
                return
            end
            possess_ped(target)
        end,
    })

    page:action({
        label = "Return to my character",
        help = "Leave the possessed ped and go back to Jason / Lucia.",
        on_select = function(_row)
            return_home(false)
        end,
    })

    rows.hold_square = page:toggle({
        label = "Hold Square to possess",
        help = "Menu closed: face or aim at someone and hold the 'Possess button' (Square = X on the Xbox pad).",
        on_tick = function(_dt, _row)
            hold_button_tick()
        end,
        on_disable = function(_row)
            st.hold_since = nil
        end,
    })

    rows.possess_button = page:list({
        label = "Possess button (hold)",
        items = { "Square", "Triangle", "Circle", "L1", "R1", "L3", "R3", "D-pad Up", "D-pad Down", "D-pad Left", "D-pad Right" },
        default = 1,
        help = "Button held while facing a ped to possess it.",
    })

    page:separator("Companions")

    page:action({
        label = "Disband my companions",
        instant = true,
        help = "Your companions stop following you (bodyguards are managed in the Bodyguard Menu).",
        on_select = function(_row)
            local list = companions()
            for _, p in ipairs(list) do
                pcall(vise.native.call, "PED::REMOVE_PED_FROM_GROUP", "h->", p)
            end
            L.notify(string.format("%d companion%s disbanded", #list, if #list == 1 then "" else "s"))
        end,
    })

    page:action({
        label = "Delete my companions",
        instant = true,
        help = "Deletes your companions (never story characters or your bodyguards).",
        on_select = function(_row)
            local n = 0
            for _, p in ipairs(companions()) do
                pcall(vise.native.call, "PED::REMOVE_PED_FROM_GROUP", "h->", p)
                if L.delete(p) then
                    n += 1
                end
            end
            L.notify(string.format("%d companion%s deleted", n, if n == 1 then "" else "s"))
        end,
    })

    page:separator("Clone")

    page:action({
        label = "Clone yourself",
        help = "A copy of your character appears next to you.",
        on_select = function(_row)
            clone_me()
        end,
    })

    page:action({
        label = "Delete clones",
        instant = true,
        help = "Deletes every clone made by Clone yourself.",
        on_select = function(_row)
            local n = L.cleanup("self_clone")
            L.notify(string.format("%d clone%s deleted", n, if n == 1 then "" else "s"))
        end,
    })
end

----------------------------------------------------------------------------- module API

function M.build(Lapi: any)
    L = Lapi
    build_stealth()
    build_possess()
    AB.reapply_invisible = function()
        if C.on(rows.invisible) then
            local ped = L.ped()
            if ped ~= nil then
                apply_invisible(ped)
            end
        end
    end
end

-- For other sections (L.shared): model_anim refuses a model change while you possess
-- someone; clones for "Play on"; possess_ped(handle) from a job (Edit entity > Possess this ped).
function M.publish(shared: any)
    shared.possessing = function(): boolean
        return st.possess ~= nil
    end
    shared.clones = function(): { string }
        return L.tracked("self_clone")
    end
    shared.possess_ped = function(h: string): boolean
        if not L.can_wait() then
            return false
        end
        return possess_ped(h)
    end
end

function M.tick(_dt: number)
    forcefield_tick()
    local ps = st.possess
    if ps ~= nil and every("possess.watch", 0.5) then
        local cur = L.ped()
        if cur ~= nil and cur == ps.orig then
            hide_ped(ps.orig, false)
            st.possess = nil
        elseif cur ~= nil and C.is_dead(cur) then
            if ps.dead_at == nil then
                ps.dead_at = now()
            elseif now() - ps.dead_at > 2 then
                ps.dead_at = now() + 30
                L.run("Return to my character", function()
                    return_home(true)
                end)
            end
        end
    end
end

function M.disable_all()
    if rows.forcefield ~= nil and rows.forcefield.value ~= 1 then
        L.set(rows.forcefield, 1)
    end
end

function M.unload(_reason: string)
    -- possessing someone: hand control back to the story character now (no waiting here)
    local ps = st.possess
    if ps ~= nil then
        local orig = ps.orig
        if not L.exists(orig) then
            orig = story_ped_of(ps.orig_char)
        end
        if orig ~= nil then
            hide_ped(orig, false)
            pcall(vise.native.call, "PLAYER::_CHANGE_PLAYER_TO_PED", "i32,h,b,b,b->b", 0, orig, false, false, false)
        end
        -- the body you were in was claimed as a mission entity: hand it back to the game
        local body = ps.body
        if body ~= nil and body ~= orig and L.exists(body) then
            clear_invisible(body)
            L.release(body)
        end
        st.possess = nil
    end
end

return M
