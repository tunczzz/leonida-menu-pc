--!strict
-- Leonida Menu (PC) - section "fun" (v0.7): Object Spooner Menu, Bodyguard Menu and the fun pages
-- the World Menu links to.
--
-- Pages (docs/v07/spec_v07.json, section "fun"): spooner, spooner_spawn, spooner_remove,
-- spooner_extras, spooner_settings, spooner_towing, spooner_favourites, spooner_all_objects,
-- spooner_peds, spooner_db, spooner_edit, spooner_place, spooner_attach (fun_spooner.luau);
-- fun_chaos "Chaos & Zombies", fun_world "Sky & Physics", fun_ufo "Alien & UFO" (fun_menu.luau,
-- reached from World Menu rows of the world section); the Bodyguard Menu pages (fun_guards.luau).
-- v0.7 removed the Fun Menu (fun) and its pages fun_nearby / fun_insanity: no Main Menu row here.
--
-- The code is split over helper modules required from here (each under 200 KB):
--   fun_lib.luau      shared helpers (scans, spawning with a handle, blips, aim, outfits, trailers)
--   fun_spooner.luau  Object Spooner Menu and its pages
--   fun_guards.luau   Bodyguard Menu (owned by the bodyguards builder)
--   fun_menu.luau     Chaos & Zombies, Sky & Physics, Alien & UFO
--   fun_props.luau / fun_peds.luau  catalogue indexes; the catalogues are data/spooner_props_1..2.luau
--                     and model_anim's data/chars_1.luau, loaded on first open of a category
-- Row-by-row notes (implemented / approximated / PS5 only): docs/sections_v07/spooner_fun.md.
--
-- No natives at load time or in init (CORE_API.md section 9 rule 2).
--
-- For other sections, this section publishes L.fun (read it at run time, it may be nil):
--   L.fun.bodyguards() -> { handle }          living bodyguards (Animations: Play on = My bodyguards)
--   L.fun.spooner_peds() -> { handle }        every Spooner ped (Play on = All Spooner peds)
--   L.fun.spooner_selected() -> handle?       the selected Spooner ped (Play on = Spooner ped (selected));
--                                              Edit entity opens wardrobe / outfit_presets / weap_editor /
--                                              consumables with param { ped = handle, from = "spooner", ps5 = 65536 }
--   L.fun.guard_pick_active() -> boolean      the Model Changer list was opened from Bodyguard Menu
--   L.fun.set_guard_model(name) -> boolean    sets the bodyguard model (returns false for an unknown model)
--   L.fun.spooner_add(handle, kind, name)     adds an entity to the Entity Database (kind "prop"/"ped"/"veh")
--   L.fun.is_menu_entity(handle) -> boolean   a bodyguard, zombie, UFO part or Spooner entity
--   L.fun.move_black_hole(x, y, z) -> boolean Weapon > Fun guns > Black hole moves the one black hole
-- The same three ped lists go into L.shared (bodyguards, spooner_peds, spooner_selected), the
-- table the model_anim section reads. Animations Menu opened from Bodyguard Menu / Edit entity
-- gets Play on = My bodyguards / Spooner ped (selected) set here (the PS5 rows' param 196608 /
-- 327680 is passed along too). Edit entity > Possess this ped calls L.shared.possess_ped(handle)
-- (self section) when it exists.

local F = require("leonida/sections/fun_lib")
local SP = require("leonida/sections/fun_spooner")
local G = require("leonida/sections/fun_guards")
local M = require("leonida/sections/fun_menu")

local S = {}

local L: any = nil
local rebuilt = false

function S.init(Lapi: any)
    L = Lapi
    F.L = Lapi
    local rows = {}
    SP.build(L, rows)
    G.build(L, rows)
    M.build(L, rows, SP, G)

    L.fun = {
        bodyguards = function(): { string }
            return G.handles()
        end,
        spooner_peds = function(): { string }
            return SP.peds()
        end,
        spooner_selected = function(): string?
            local e = SP.selected
            if e ~= nil and e.kind == "ped" and F.exists(e.h) then
                return e.h
            end
            return nil
        end,
        guard_pick_active = function(): boolean
            return G.picking()
        end,
        set_guard_model = function(name: string): boolean
            return G.set_model(name)
        end,
        spooner_add = function(h: string, kind: string, name: string)
            if F.exists(h) and h ~= L.ped() then
                -- a world ped added from the Inspector is kept so the game does not despawn it
                -- (Release NPC to world hands it back); a mission's own entity is left to the mission
                if not F.is_mission(h) then
                    F.keep(h)
                end
                SP.register(h, kind, name, nil)
            end
        end,
        is_menu_entity = function(h: string): boolean
            if F.protected[h] ~= nil or SP.is_spooner(h) or G.is_guard(h) then
                return true
            end
            local gs = if type(L.shared) == "table" then L.shared.guards else nil
            if type(gs) == "table" and type(gs.is_menu_ped) == "function" then
                local ok, yes = pcall(gs.is_menu_ped, h)
                return ok and yes == true
            end
            return false
        end,
        move_black_hole = function(x: number, y: number, z: number): boolean
            return M.move_hole(x, y, z)
        end,
    }

    if type(L.shared) ~= "table" then
        L.shared = {}
    end
    L.shared.bodyguards = L.fun.bodyguards
    L.shared.spooner_peds = L.fun.spooner_peds
    L.shared.spooner_selected = L.fun.spooner_selected
    -- the Bodyguard Menu's API (fun_guards.luau sets L.shared.guards in G.build)
    if L.shared.guards ~= nil then
        L.fun.guards = L.shared.guards
    end

    L.on_disable_all(function()
        M.disable_all()
        SP.disable_all()
    end)
end

-- Animations Menu pushed from Bodyguard Menu or Edit entity: its "Play on" row follows (once per push)
local anim_frame: any = nil

local function play_on_tick()
    if not L.is_open() then
        return
    end
    local st = L.state.stack
    local top = st[#st]
    if top == nil or top.page ~= "animations" or top == anim_frame then
        return
    end
    anim_frame = top
    local below = st[#st - 1]
    local want = nil
    if below ~= nil and below.page == "bodyguards" then
        want = 4 -- My bodyguards
    elseif below ~= nil and below.page == "spooner_edit" then
        want = 6 -- Spooner ped (selected)
    end
    if want == nil then
        return
    end
    local page = L.get_page("animations")
    if page == nil then
        return
    end
    for _, r in ipairs(page:rows_list()) do
        if r.kind == "list" and L.row_label(r) == "Play on" then
            L.set(r, want)
            return
        end
    end
end

-- The core stops a section's on_tick for good after one error, so every part runs on its own
-- pcall: one failing part logs once and the others (bags, guards, delayed calls) keep running.
local function part(name: string, fn: (...any) -> (), ...: any)
    local ok, err = pcall(fn, ...)
    if not ok then
        L.log_once("fun-tick-" .. name, "fun: " .. name .. " failed: " .. L.err_text(err))
    end
end

function S.on_tick(dt: number)
    if not rebuilt then
        -- after a hot reload the entities are still tracked by the core: take them back
        rebuilt = true
        part("rebuild spooner", SP.rebuild_from_tracked)
        part("rebuild guards", G.rebuild_from_tracked)
        part("rebuild fun", M.rebuild_from_tracked)
    end
    part("later", F.run_later) -- this section's delayed calls (VISE timers are shared by all sections)
    part("spooner", SP.tick, dt)
    part("guards", G.tick, dt)
    part("guard pick", G.pick_tick)
    part("play on", play_on_tick)
    part("fun", M.tick, dt)
end

function S.on_unload(reason: string)
    part("unload fun", M.unload, reason)
    part("unload guards", G.unload, reason)
    part("unload spooner", SP.unload, reason)
    part("unload strips", F.release_strips)
    F.clear_later()
    if L ~= nil and L.fun ~= nil then
        if type(L.shared) == "table" and L.shared.bodyguards == L.fun.bodyguards then
            L.shared.bodyguards = nil
            L.shared.spooner_peds = nil
            L.shared.spooner_selected = nil
        end
        L.fun = nil
    end
end

return S
