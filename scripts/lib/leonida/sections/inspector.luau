-- Leonida Menu (PC) - section "inspector": World Menu > Inspector Menu (v0.7). Lists of nearby
-- peds, vehicles and objects with selection, target markers, "Apply to all", and per-target actions
-- and switches. Contract: docs/CORE_API.md. Rows: docs/v07/spec_v07.json (section "inspector");
-- row-by-row notes: docs/sections_v07/inspector.md.
--
-- Files: inspector_lib (state, scans, names, markers, row helpers), inspector_peds,
-- inspector_vehs, inspector_objs, inspector_outfit, and the lazy data modules inspector_data_chars /
-- _props / _vehs / _outfits (loaded the first time a page needs them, never at menu start).
--
-- Pages: inspector, insp_peds, insp_ped_options, insp_wardrobe, insp_ped_presets, insp_change_model,
-- insp_vehicles, insp_vehicle_options, insp_objects, insp_object_options (the PS5 ids), plus the PC
-- pages insp_model_list, insp_their_outfits, insp_veh_model, insp_veh_model_list (the PS5 menu reuses
-- other sections' lists for them; here they are the inspector's own so they act on the selection).
--
-- Other sections can read L.shared.inspector: selected(kind) / targets(kind) with kind "peds",
-- "vehs" or "objs", and selected_peds() (the PS5 "selected nearby peds", param 0x40000).
-- Rules kept: no natives in init or at module top level; natives literal and pcall-wrapped; every
-- switch undoes itself when switched off; scans throttled and capped; nothing saves the game.

local IL = require("leonida/sections/inspector_lib")
local P = require("leonida/sections/inspector_peds")
local V = require("leonida/sections/inspector_vehs")
local O = require("leonida/sections/inspector_objs")

local S = {}

local L: any = nil

local function part(name: string, fn: (...any) -> (), ...: any)
    local ok, err = pcall(fn, ...)
    if not ok then
        L.log_once("insp-tick-" .. name, "inspector: " .. name .. " failed: " .. L.err_text(err))
    end
end

function S.init(Lapi: any)
    L = Lapi
    IL.bind(Lapi)

    local page = L.page("inspector", "Inspector Menu")
    local function sub(label: string, target: string, icon: string, help: string)
        local o: any = { help = help }
        IL.add_icon(o, icon)
        page:submenu(label, target, o)
    end
    sub("Peds Menu", "insp_peds", "0x7915e848", "Nearby peds: select them, dress them, change their model, use actions and switches.")
    sub("Vehicle Menu", "insp_vehicles", "0x682549aa", "Nearby vehicles: select them, then use actions and switches.")
    sub("Objects Menu", "insp_objects", "0x4c61354b", "Nearby objects with readable names: select them, then use actions and switches.")

    P.build(Lapi)
    V.build(Lapi)
    O.build(Lapi)

    if type(L.shared) ~= "table" then
        L.shared = {}
    end
    L.shared.inspector = {
        selected = function(kind: string): { string }
            return IL.selected(kind)
        end,
        targets = function(kind: string): { string }
            return IL.targets(kind, 64)
        end,
        selected_peds = function(): { string }
            return IL.targets("peds", 64)
        end,
    }
    -- Wardrobe "Ready outfits (other character)" param 0x40000: the peds picked in Peds Menu.
    L.shared.inspector_selected = function(): { string }
        return IL.selected("peds")
    end

    L.on_disable_all(function()
        part("disable peds", P.disable_all)
        part("disable vehs", V.disable_all)
        part("disable objs", O.disable_all)
    end)

    IL.install_draw()
end

local sweep_t = 0

function S.on_tick(dt: number)
    part("later", IL.run_later)
    part("data", IL.data_tick)
    local k = IL.current_kind()
    if k == "objs" then
        local now = IL.now()
        if now - sweep_t >= 0.05 then
            sweep_t = now
            part("sweep", IL.object_sweep, 8)
        end
    end
    part("markers", IL.markers_tick)
    part("peds", P.tick, dt)
    part("vehs", V.tick, dt)
    part("objs", O.tick, dt)
end

function S.on_unload(_reason: string)
    part("unload peds", P.unload)
    part("unload vehs", V.unload)
    part("unload objs", O.unload)
    IL.clear_later()
    IL.uninstall_draw()
    if type(L.shared) == "table" then
        L.shared.inspector = nil
        L.shared.inspector_selected = nil
    end
end

return S
