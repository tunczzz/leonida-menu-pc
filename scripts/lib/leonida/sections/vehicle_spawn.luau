--!strict
-- Leonida Menu (PC) - section "vehicle_spawn": Spawn Vehicle, Vehicle class list, Favorite vehicles,
-- Game Ready Vehicles and Garage Menu (v0.7 pages veh_spawn, veh_class, veh_favorites, veh_game_ready,
-- garage; docs/v07/spec_v07.json). GTA VI 1.0.2.1 on VODKA + VISE 0.9.0.
-- Row table, natives and what is approximated: docs/sections_v07/vehicle_spawn.md.
--
-- Data (loaded on first use, never at menu start):
--   data/veh_models.luau   Leonida v0.7's 327 vehicle models in 24 classes + the Game Ready index
--   data/veh_gr_1..3.luau  the 6,377 Game Ready Vehicles configurations (15 sections)
--
-- Sources for natives and layouts (MIT): letilav0/VISE luau-cookbook (VISE::_CREATE_VEHICLE, script
-- arrays), docs/re-deep/vehicle-paints-cosmetics (mod items, presets), ACDevkit/Kerosene src/vehpresets.cpp
-- (presets build police / taxi versions of a plain model; bodyless presets), the vehicle section's
-- proven spawn flow (find the new car in PED::GET_PED_NEARBY_VEHICLES).
--
-- For other sections this module publishes L.veh_spawn (read it at run time, it may be nil):
--   L.veh_spawn.spawn(model, name, opts?) -> handle?   job only; Spawn Options apply. opts: { preset = u32,
--                                                     extra = u32, items = { u32 }, dirt = 0..1, plain = bool }
--   L.veh_spawn.find(text) -> (model, name)?           model by name / display name / part of either
--   L.veh_spawn.set_picker(page_id, fn(info) -> bool?) when Spawn Vehicle (or a class list) is opened from
--                                                     page_id, a picked vehicle goes to fn (job) instead of
--                                                     being spawned; info = { model, name, preset, extra }.
--                                                     Return false to spawn it normally after all.
--   L.veh_spawn.models() -> { { model, name, class } } the 327 models (loads the list)
-- and L.veh_garage (capture / spawn a saved car, banks) for the XML garage (xml_community).
--
-- No natives at load time or in init. Nothing here saves the game: favourites and the garage live in the
-- menu's own data file (vise.storage, keys _vehFavorites and _garage1.._garage10).

local S = {}
local L: any = nil

local ZERO_H = string.rep("\0", 16)

-- Leonida's 24 classes, Spawn Vehicle order (rows 3..26 of veh_spawn).
local CLASSES = {
    "Super", "Sports", "Sports Classics", "Muscle", "Coupes", "Sedans", "Compacts", "SUVs", "Pickups", "Vans",
    "Off-Road", "Motorcycles", "Cycles", "Boats", "Helicopters", "Planes", "Emergency", "Military", "Trucks",
    "Service", "Industrial", "Utility", "Trailers", "Trains",
}

-- Game Ready Vehicles sections (table 0x114220), veh_game_ready order.
local GR_SECTIONS = {
    "Story characters", "Police", "Military and coast guard", "Taxis", "Gangs", "Service fleets",
    "Unique vehicles", "Races", "Workshops", "Missions", "Compounds", "Story events", "Other presets",
    "Stock presets", "Factory builds",
}

-- Our own pages (the caller of Spawn Vehicle is the first page below these on the stack).
local OWN = {
    veh_spawn = true, veh_class = true, veh_favorites = true, veh_game_ready = true, veh_game_ready_group = true,
}

-- Visual mod slots (slot hash = joaat of the slot name; Kerosene data/vehicle_parts.txt):
-- p paint, w wheels / tyres / stance, t plate, l lights, i window tints, c liveries / trims / stickers.
local VIS_TEXT = {
    p = "FDB508CB 96853611 5A3D8325 E2A9482F CA4430C4 6111A819 0EE0D415 AF7C31EC 6B7CD98D FCC27E2B 45080836 1B060A0C",
    w = "975AC445 70CC453C 011A656D F58F0E57 39D5E253 C603838C 8CBB1281 AFF34718 5B3D6626 3E67C803 22102152 "
        .. "F75A745A 96C92330 2709D15C 45331854 7C20A488 6132676B 53C722E4 3DB98196 8B99C9BC E2CC7268 79259AC6 "
        .. "5DABD1FE D2BA6A19 90C4FF07 113E14BB 17937B6A 892F1B11 40665BB5 BCBDA116 1E262ED5 07BE9004 9A861297 "
        .. "607F6345 E3BFB1AC 9377C44B 69916BD7 814A6407 E2F7859B DDB76582 EC1EC086 13A1A102 7280F71F",
    t = "A622A940 5F2AC772",
    l = "1E614435 439FDDAC 253270AB 4149E54F 1EAD7C99 95786AEB A3F3538A",
    i = "75139CD6 1466F110 312AAB15 40C38113 8148C386 A008B82C 8ECA95B0 A6C3459D 8FA5BFC6",
    c = "805D8F10 46268FEE D2D6ADDC CA4AD6F8 22C10B34 FA976E8F 316CE5E1 1A98695D CBA0B672 578DE5E6 0DE015EA "
        .. "D73595A6 2F888063 9DC13F7C 62193769 87367F06 6C5A65DF 0E13A5CB A8729566 39352203 7FB0F9CC 655AFDAE "
        .. "573F2FF0 5D86BFB4 B341236F AE6293FD 574AC2CD 6AE72F96 9128A436 12E67559 9D8534A4 90F3C780 24976C6B "
        .. "129C95B7 F7BA2819 A111027A 19B52CA7 EE4632B2 32E44EFB 2B768E01 97B2584C D1588A4A",
}
local GROUP_ORDER = { "p", "w", "t", "l", "i", "c" } -- capture priority
local PAINT_PRIMARY = 0xFDB508CB
local MAX_ITEMS = 48 -- per saved car (the menu data file holds 64 KiB for every section)
local MAX_KEPT = 25 -- spawned cars kept as mission entities; older ones go back to the game

-- Factory presets that take the car's body off (Kerosene src/vehpresets.cpp, checked in game): never applied.
local BODYLESS: { [number]: boolean } = { [0x526BC3A0] = true, [0x6459677B] = true, [0x691E2C3B] = true }

-- Row icon hashes from v0.7 (+0x38 of the row record).
local ICON = {
    personal = 0xc0d08db5, xml = 0x6b74f1c6, bank = 0x9fb6c800, slot = 0x79b23f08, save = 0xda8ec24d,
    spawn = 0x682549aa, clear = 0x8b2c8eaf, export = 0x86c04821,
}

----------------------------------------------------------------------------- small helpers

local vis_slot: { [number]: string } = {}
for g, text in pairs(VIS_TEXT) do
    for h in string.gmatch(text, "%x+") do
        local n = tonumber(h, 16)
        if n ~= nil then
            vis_slot[n] = g
        end
    end
end

-- A row icon: the engine draws text glyphs (opts.icon); the v0.7 hash goes in opts.icon_hash. If the core
-- offers L.icon_for(hash) -> glyph, it is used.
local function icon_opts(o: any, hash: number): any
    o.icon_hash = hash
    if type(L.icon_for) == "function" then
        local ok, g = pcall(L.icon_for, hash)
        if ok and type(g) == "string" then
            o.icon = g
        end
    end
    return o
end

local function same_model(a: any, b: any): boolean
    return type(a) == "string" and type(b) == "string" and string.lower(a) == string.lower(b)
end

local function hexn(s: string?): number?
    if s == nil or #s == 0 then
        return nil
    end
    return tonumber(s, 16)
end

----------------------------------------------------------------------------- model list (lazy)

type Model = { i: number, model: string, name: string, class: number, hash: string? }
local models: { Model } = {}
local by_name: { [string]: Model } = {}
local by_class: { [number]: { Model } } = {}
local by_hash: { [string]: Model }? = nil
local MD: any = nil
local data_failed = false

local function load_models(): boolean
    if MD ~= nil then
        return true
    end
    if data_failed then
        return false
    end
    local ok, d = pcall(function(): any
        return require("leonida/sections/data/veh_models")
    end)
    if not ok or type(d) ~= "table" or type(d.models) ~= "string" then
        data_failed = true
        L.log("vehicle_spawn: data/veh_models.luau missing or broken: " .. L.err_text(d))
        return false
    end
    MD = d
    local i = 0
    for line in string.gmatch(d.models, "[^\n]+") do
        local m, n, c = string.match(line, "^([^|]+)|([^|]+)|(%d+)$")
        if m ~= nil and n ~= nil and c ~= nil then
            local e: Model = { i = i, model = m, name = n, class = tonumber(c) :: number }
            table.insert(models, e)
            by_name[m] = e
            local list = by_class[e.class]
            if list == nil then
                list = {}
                by_class[e.class] = list
            end
            table.insert(list, e)
        end
        i += 1
    end
    for _, list in pairs(by_class) do
        table.sort(list, function(a: Model, b: Model): boolean
            return string.lower(a.name) < string.lower(b.name)
        end)
    end
    return true
end

local function model_of_index(i: number): Model?
    if not load_models() then
        return nil
    end
    local e = models[i + 1]
    if e ~= nil and e.i == i then
        return e
    end
    return nil
end

-- The list entry of a model hash ("0x..." from ENTITY::GET_ENTITY_MODEL), nil when Leonida does not list it.
local function model_by_hash(h: any): Model?
    if type(h) ~= "string" or not load_models() then
        return nil
    end
    if by_hash == nil then
        local t: { [string]: Model } = {}
        for _, e in ipairs(models) do
            local mh = L.model_hash(e.model)
            if mh ~= nil then
                e.hash = mh
                t[string.lower(mh)] = e
            end
        end
        by_hash = t
    end
    return (by_hash :: { [string]: Model })[string.lower(h)]
end

local function find_model(text: string): Model?
    if not load_models() then
        return nil
    end
    local q = string.lower((string.gsub(text, "^%s*(.-)%s*$", "%1")))
    if #q == 0 then
        return nil
    end
    if by_name[q] ~= nil then
        return by_name[q]
    end
    for _, e in ipairs(models) do
        if string.lower(e.name) == q then
            return e
        end
    end
    for _, e in ipairs(models) do
        if string.find(e.model, q, 1, true) or string.find(string.lower(e.name), q, 1, true) then
            return e
        end
    end
    return nil
end

----------------------------------------------------------------------------- Game Ready data (lazy)

type Leaf = { name: string, mi: number, cfg: number, extra: number?, group: any }
type Group = { name: string, leaves: { Leaf } }
type Section = { groups: { Group }?, leaves: { Leaf }? }
local gr_files: { [number]: any } = {}
local gr_sections: { [number]: Section } = {}

local function gr_file(n: number): any
    if gr_files[n] ~= nil then
        return gr_files[n]
    end
    local ok, d = pcall(function(): any
        if n == 1 then
            return require("leonida/sections/data/veh_gr_1")
        elseif n == 2 then
            return require("leonida/sections/data/veh_gr_2")
        elseif n == 3 then
            return require("leonida/sections/data/veh_gr_3")
        end
        return nil
    end)
    if not ok or type(d) ~= "table" or type(d.parts) ~= "table" then
        L.log("vehicle_spawn: data/veh_gr_" .. tostring(n) .. ".luau missing or broken: " .. L.err_text(d))
        gr_files[n] = false
        return false
    end
    gr_files[n] = d
    return d
end

local gr_failed: { [number]: boolean } = {}

-- Parses one section. Up to 1,373 lines: inside a job it pauses a tick every 150 lines (a handler resume has
-- a 120,000-step budget; the main tick must never pay for this), so pages call it through gr_ready.
local function gr_section(si: number): Section?
    if gr_sections[si] ~= nil then
        return gr_sections[si]
    end
    if gr_failed[si] then
        return nil
    end
    if not load_models() or type(MD.game_ready) ~= "table" then
        gr_failed[si] = true
        return nil
    end
    local meta = MD.game_ready[si]
    if meta == nil then
        gr_failed[si] = true
        return nil
    end
    local sec: Section = {}
    local groups: { Group } = {}
    local flat: { Leaf } = {}
    local cur: Group? = nil
    local lines = 0
    for _, fnum in ipairs(meta.files) do
        local f = gr_file(fnum)
        if f == false then
            gr_failed[si] = true
            return nil
        end
        for _, part in ipairs(f.parts) do
            if part[1] == si then
                for line in string.gmatch(part[2], "[^\n]+") do
                    lines += 1
                    if lines % 150 == 0 and L.can_wait() then
                        L.wait(0)
                    end
                    if string.sub(line, 1, 1) == "#" then
                        local g: Group = { name = string.sub(line, 2), leaves = {} }
                        table.insert(groups, g)
                        cur = g
                    else
                        local n, mi, cfg, ex = string.match(line, "^([^|]+)|(%d+)|(%x+)|(%x*)$")
                        if n ~= nil then
                            local leaf: Leaf = {
                                name = n, mi = tonumber(mi) :: number, cfg = hexn(cfg) or 0, extra = hexn(ex), group = cur,
                            }
                            if cur ~= nil then
                                table.insert(cur.leaves, leaf)
                            else
                                table.insert(flat, leaf)
                            end
                        end
                    end
                end
            end
        end
    end
    if #groups > 0 then
        sec.groups = groups
    else
        sec.leaves = flat
    end
    if gr_sections[si] == nil then
        gr_sections[si] = sec
    end
    return gr_sections[si]
end

-- For a page's on_open (main tick): the parsed section, or nil. When it is not parsed yet, the page gets a
-- "Loading..." row and a job parses it, then runs the page's on_open again if the page is still on top with
-- the same param. When the data is missing the page says so.
local function gr_ready(p: any, si: number): Section?
    local sec = gr_sections[si]
    if sec ~= nil then
        return sec
    end
    if gr_failed[si] then
        p:info({ label = "Vehicle list not installed", id = "missing" })
        return nil
    end
    p:info({ label = "Loading...", id = "loading" })
    local page_id: string = p.id
    local param = L.page_param(page_id)
    local job = "Game Ready list " .. tostring(si)
    local queued = L.run(job, function()
        gr_section(si)
        if L.current_page() == page_id and L.page_param(page_id) == param then
            local fn = if type(p.opts) == "table" then p.opts.on_open else nil
            if type(fn) == "function" then
                fn(p, param)
            end
        end
    end)
    -- refused while the same section is already loading: that job refreshes the page. Refused for any other
    -- reason (job queue full): say so instead of showing "Loading..." for good.
    if not queued and not L.job_running(job) then
        p:clear()
        p:info({ label = "Busy: open this list again", id = "busy" })
    end
    return nil
end

----------------------------------------------------------------------------- script arrays (vise.memory)

-- Natives such as PED::GET_PED_NEARBY_VEHICLES and VEHICLE::_GET_MOD_KIT_ITEMS write a pointer to a script
-- array into their out cell: u32 count at +0x08, u32 element size at +0x10, elements from +0x28. The array is
-- freed at the next wait, so it is copied in the same tick.
local function out_ptr(out: buffer): number
    return buffer.readu32(out, 4) * 4294967296 + buffer.readu32(out, 0)
end

-- At most 4096 elements are copied (a longer array is cut, not refused: a car with a very large mod kit still
-- gets its first 4096 items checked instead of none; one resume stays far below the 120,000-step budget).
local function read_array(addr: number, handles: boolean): { any }?
    if addr < 65536 then
        return nil
    end
    local okh, head = pcall(vise.memory.read, addr, 0x28)
    if not okh or head == nil then
        return nil
    end
    local n = buffer.readu32(head, 0x08)
    local es = buffer.readu32(head, 0x10)
    local res = {}
    if n == 0 then
        return res
    end
    if n > 65536 or (es ~= 4 and es ~= 8 and es ~= 16) or (handles and es ~= 16) then
        L.log_once("vsp_array_layout", string.format("vehicle_spawn: unexpected script array (count %d, size %d)", n, es))
        return nil
    end
    if n > 4096 then
        L.log_once("vsp_array_cut", string.format("vehicle_spawn: script array of %d items cut to 4096", n))
        n = 4096
    end
    local total = n * es
    local per = math.floor(4096 / es) * es
    local off = 0
    while off < total do
        local len = math.min(per, total - off)
        local okb, b = pcall(vise.memory.read, addr + 0x28 + off, len)
        if not okb or b == nil then
            return nil
        end
        local k = 0
        while k + es <= len do
            if handles then
                table.insert(res, buffer.readstring(b, k, 16))
            else
                table.insert(res, buffer.readu32(b, k))
            end
            k += es
        end
        off += len
    end
    return res
end

local function nearby_vehicles(): { string }
    local list = {}
    local ped = L.ped()
    if ped == nil then
        return list
    end
    local out = buffer.create(16)
    local ok = pcall(vise.native.call, "PED::GET_PED_NEARBY_VEHICLES", "h,buf->", ped, out)
    if not ok then
        return list
    end
    local arr = read_array(out_ptr(out), true)
    if arr ~= nil then
        for _, h in ipairs(arr) do
            if h ~= ZERO_H and L.handle_ok(h) then
                table.insert(list, h)
            end
        end
    end
    return list
end

----------------------------------------------------------------------------- mod items and presets

local function slot_item(v: string, slot: number): number?
    local ok, r = pcall(vise.native.call, "VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE", "h,u32->u32", v, slot)
    if not ok or type(r) ~= "number" or r == slot then
        return nil
    end
    if r == 0 or r == 0xFFFFFFFF then
        return 0
    end
    return r
end

local function item_slot(item: number): number?
    local ok, r = pcall(vise.native.call, "VEHICLE::_GET_VEHICLE_MOD_ITEM_SLOT", "u32->u32", item)
    if ok and type(r) == "number" and r ~= 0 and r ~= 0xFFFFFFFF then
        return r
    end
    return nil
end

-- Puts `item` in `slot` the way the mod shop does: what is there off first, then the new one on.
local function set_slot(v: string, slot: number, item: number)
    local cur = slot_item(v, slot)
    if cur == item then
        return
    end
    if cur ~= nil and cur ~= 0 then
        pcall(vise.native.call, "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", v, cur)
    end
    pcall(vise.native.call, "VEHICLE::_ADD_MOD_ITEM_TO_VEHICLE", "h,u32,b->", v, item, false)
end

-- Every item the car's kit accepts (a set), nil when it cannot be read.
local function kit_set(v: string): { [number]: boolean }?
    local out = buffer.create(16)
    local ok = pcall(vise.native.call, "VEHICLE::_GET_MOD_KIT_ITEMS", "h,buf->b", v, out)
    if not ok then
        return nil
    end
    local items = read_array(out_ptr(out), false)
    if items == nil then
        return nil
    end
    local set: { [number]: boolean } = {}
    for _, it in ipairs(items) do
        set[it] = true
    end
    return set
end

-- The car's factory presets without the bodyless ones.
local function presets_of(v: string): { number }?
    local out = buffer.create(16)
    local okp = pcall(vise.native.call, "VEHICLE::_GET_POSSIBLE_PRESETS_FOR_VEHICLE", "h,buf->", v, out)
    if not okp then
        return nil
    end
    local raw = read_array(out_ptr(out), false)
    if raw == nil then
        return nil
    end
    local list = {}
    for _, p in ipairs(raw) do
        if p ~= 0 and not BODYLESS[p] then
            table.insert(list, p)
        end
    end
    return list
end

local function apply_preset(v: string, preset: number): boolean
    if preset == 0 or BODYLESS[preset] then
        return false
    end
    local ok = pcall(vise.native.call, "VEHICLE::_APPLY_VEHICLE_PRESET_BY_HASH", "h,u32->", v, preset)
    return ok
end

-- The visual items fitted on a car, groups = { p = true, w = true ... }, in GROUP_ORDER priority, at most
-- `cap`. One tick (the script array is freed at the next wait).
local function capture_items(v: string, groups: { [string]: boolean }, cap: number): { number }
    local out = buffer.create(16)
    local ok = pcall(vise.native.call, "VEHICLE::_GET_MOD_ITEMS_ON_VEHICLE", "h,buf->", v, out)
    if not ok then
        return {}
    end
    local items = read_array(out_ptr(out), false)
    if items == nil then
        return {}
    end
    local by_group: { [string]: { number } } = {}
    local seen: { [number]: boolean } = {}
    for k, it in ipairs(items) do
        if k > 512 then
            break
        end
        if it ~= 0 and not seen[it] then
            seen[it] = true
            local s = item_slot(it)
            local g = if s ~= nil then vis_slot[s] else nil
            if g ~= nil and groups[g] then
                local l = by_group[g]
                if l == nil then
                    l = {}
                    by_group[g] = l
                end
                table.insert(l, it)
            end
        end
    end
    local res = {}
    for _, g in ipairs(GROUP_ORDER) do
        for _, it in ipairs(by_group[g] or {}) do
            if #res >= cap then
                return res
            end
            table.insert(res, it)
        end
    end
    return res
end

-- Fits items on a car (job: waits a tick every 12 items). Items its kit does not accept are skipped. The kit
-- is read once (a kit can list thousands of items; reading it again every 12 items cost a whole array copy
-- each time).
local function fit_items(v: string, items: { any }): number
    local kit = kit_set(v)
    L.wait(0)
    local n = 0
    for k, it in ipairs(items) do
        if not L.exists(v) then
            break
        end
        if type(it) == "number" and it > 0 and it <= 0xFFFFFFFF and (kit == nil or kit[it]) then
            local s = item_slot(it)
            if s ~= nil then
                set_slot(v, s, it)
                n += 1
            end
        end
        if k % 12 == 0 then
            L.wait(0)
        end
    end
    return n
end

----------------------------------------------------------------------------- Spawn Options (vehicle section)

-- The Spawn Options Menu rows belong to the vehicle section (page veh_spawn_options); they are found by
-- config key or label. Missing rows use the v0.7 defaults. Looked up at every spawn (a handful of rows, and
-- a cached row would go stale if the vehicle section rebuilt that page).
local function opt_on(key: string?, label: string, default: boolean): boolean
    local p = L.get_page("veh_spawn_options")
    if p == nil then
        return default
    end
    for _, row in ipairs(p:rows_list()) do
        if row.kind == "toggle" and ((key ~= nil and row.key == key) or (row.opts ~= nil and row.opts.label == label)) then
            return row.value == true
        end
    end
    return default
end

----------------------------------------------------------------------------- spawning

local spawn_busy_until = -1 -- a time, so a failed job cannot leave it set
local last_spawn: string? = nil

local function mission_entity(v: string)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", v, true, true)
end

local function unlock_vehicle(v: string)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOORS_LOCKED", "h,i32->", v, 1)
    pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_NEEDS_KEYS", "h,b->", v, false)
    pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_NEVER_UNLOCKS", "h,b->", v, false)
end

local function engine_on(v: string)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", v, true, true, false)
end

-- Police / taxi department variants: the config is not a preset of its own; the sibling "Preset ..." of the
-- same model group (same department words first) gives the police kit, lightbar and livery.
local function sibling_preset(leaf: any): number?
    local g = leaf.group
    if type(g) ~= "table" then
        return nil
    end
    local best: number? = nil
    local best_score = -1
    local want = string.lower(leaf.name)
    for _, s in ipairs(g.leaves) do
        if s.extra == nil and string.sub(s.name, 1, 6) == "Preset" and not BODYLESS[s.cfg] then
            local words = string.lower(string.sub(s.name, 8))
            local score = 0
            if #words > 0 and string.find(want, words, 1, true) then
                score = #words
            end
            if score > best_score then
                best, best_score = s.cfg, score
            end
        end
    end
    return best
end

-- Job: streams the model, asks the game to make it (VISE::_CREATE_VEHICLE gives no handle), finds the new car
-- in the nearby list and applies Spawn Options. Returns the new car (nil if it was not found).
local function spawn_body(model: string, name: string, o: any): string?
    local ped = L.ped()
    if ped == nil then
        L.notify("Not possible right now")
        return nil
    end
    local okm, hash = L.request_model(model, 6000)
    if not okm then
        L.notify(hash)
        return nil
    end
    local isveh_ok, isveh = pcall(vise.native.call, "STREAMING::IS_MODEL_A_VEHICLE", "u64->b", hash)
    if isveh_ok and isveh == false then
        L.notify("That object can't be spawned here")
        L.release_model(hash)
        return nil
    end
    local plain = o.plain == true
    local cur = L.vehicle()
    -- Spawn customized (v0.7): paint, wheel look and plate of the car you are in go to the new one
    local copy: { number }? = nil
    if not plain and cur ~= nil and opt_on("spawnCustomized", "Spawn customized", false) then
        copy = capture_items(cur, { p = true, w = true, t = true }, 64)
    end
    local anchor = cur or ped
    local ax, ay, az = L.coords(anchor)
    local heading = L.heading(anchor) or 0
    if ax == nil then
        L.release_model(hash)
        return nil
    end
    local dist = if cur ~= nil then 9 else 6
    local sx, sy, sz = ax - math.sin(heading) * dist, ay + math.cos(heading) * dist, az + 0.5
    pcall(vise.native.call, "STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", sx, sy, sz)
    local before: { [string]: boolean } = {}
    for _, h in ipairs(nearby_vehicles()) do
        before[h] = true
    end
    local taken = 0
    for _ = 1, 30 do
        local okc, r = pcall(vise.native.call, "VISE::_CREATE_VEHICLE", "u64,v3,f32->i32", hash, sx, sy, sz, heading)
        if not okc then
            L.log("vsp spawn FAILED: " .. L.err_text(r))
            taken = -2
            break
        end
        taken = r
        if taken ~= 0 then
            break
        end
        L.wait(0)
    end
    if taken == 0 then
        L.notify("Spawn queue busy: try again")
        L.release_model(hash)
        return nil
    elseif taken ~= 1 then
        L.notify("That object can't be spawned here")
        L.release_model(hash)
        return nil
    end
    local found: string? = nil
    for _ = 1, 80 do
        L.wait(50)
        for _, h in ipairs(nearby_vehicles()) do
            if not before[h] then
                local okmd, mh = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", h)
                if okmd and same_model(mh, hash) then
                    local x, y = L.coords(h)
                    if x ~= nil and (x - sx) ^ 2 + (y - sy) ^ 2 < 15 * 15 then
                        found = h
                        break
                    end
                end
            end
        end
        if found ~= nil then
            break
        end
    end
    if found == nil then
        L.notify("Spawned " .. name)
        L.log("vsp spawned " .. model .. ": not found nearby, options not applied")
        L.after(2000, function()
            L.release_model(hash)
        end)
        return nil
    end
    local veh = found :: string
    mission_entity(veh)
    unlock_vehicle(veh)
    -- GTA VI fits a new vehicle's default parts over its first ticks (VISE Menu: wait 4 ticks)
    for _ = 1, 4 do
        L.wait(0)
    end
    if not L.exists(veh) then
        L.release_model(hash)
        return nil
    end
    -- a Game Ready configuration: its preset (or the department's sibling preset), then the livery item
    -- (a config with a department / company hash is applied only when the car lists it as one of its presets:
    -- the shared department configs are not presets of their own)
    if type(o.preset) == "number" and o.preset ~= 0 then
        if type(o.sibling) == "number" and o.sibling ~= o.preset then
            apply_preset(veh, o.sibling)
            L.wait(0)
        end
        if L.exists(veh) then
            local direct = o.extra == nil
            if not direct then
                local list = presets_of(veh)
                direct = list ~= nil and table.find(list, o.preset) ~= nil
            end
            if direct then
                apply_preset(veh, o.preset)
            end
            L.wait(0)
        end
    end
    if type(o.extra) == "number" and o.extra ~= 0 and L.exists(veh) then
        local s = item_slot(o.extra)
        if s ~= nil then
            set_slot(veh, s, o.extra)
        end
        L.wait(0)
    end
    -- Random style: a random factory preset and a random primary paint of the car's kit
    if not plain and o.preset == nil and opt_on("randomStyle", "Random style", false) and L.exists(veh) then
        local presets = presets_of(veh)
        if presets ~= nil and #presets > 0 then
            apply_preset(veh, presets[math.random(1, #presets)])
            L.wait(0)
        end
        if L.exists(veh) then
            local out = buffer.create(16)
            local ok = pcall(vise.native.call, "VEHICLE::_GET_MOD_KIT_ITEMS", "h,buf->b", veh, out)
            -- copied this tick (the script array is freed at the next wait), sorted over several ticks
            local items = if ok then read_array(out_ptr(out), false) else nil
            L.wait(0)
            if items ~= nil then
                local paints = {}
                for k, it in ipairs(items) do
                    if k > 2048 then
                        break
                    end
                    if item_slot(it) == PAINT_PRIMARY then
                        table.insert(paints, it)
                    end
                    if k % 256 == 0 then
                        L.wait(0)
                    end
                end
                if #paints > 0 and L.exists(veh) then
                    set_slot(veh, PAINT_PRIMARY, paints[math.random(1, #paints)])
                end
            end
        end
        L.wait(0)
    end
    if copy ~= nil and #copy > 0 and L.exists(veh) then
        fit_items(veh, copy)
        L.wait(0)
    end
    if type(o.items) == "table" and #o.items > 0 and L.exists(veh) then
        fit_items(veh, o.items)
        L.wait(0)
    end
    if type(o.dirt) == "number" and L.exists(veh) then
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DIRT_LEVEL", "h,f32->", veh, math.clamp(o.dirt, 0, 1))
    end
    if not L.exists(veh) then
        L.release_model(hash)
        return nil
    end
    -- seat the player; aircraft in the air with speed when "Aircraft spawn in the air" is on
    local heli_ok, heli = pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_HELI", "u64->b", hash)
    local plane_ok, plane = pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_PLANE", "u64->b", hash)
    local aircraft = (heli_ok and heli == true) or (plane_ok and plane == true)
    local airborne = aircraft and opt_on(nil, "Aircraft spawn in the air", false)
    local inside = airborne or opt_on("spawnInside", "Spawn inside", true)
    if airborne then
        local up = if plane_ok and plane == true then 120 else 60
        pcall(vise.native.call, "ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", veh, sx, sy, sz + up, false, false, false, 0.0)
    end
    if inside then
        pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", ped, veh, -1)
        engine_on(veh)
    end
    if airborne then
        L.wait(0)
        if plane_ok and plane == true then
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_FORWARD_SPEED", "h,f32,b->", veh, 45.0, false)
            pcall(vise.native.call, "VEHICLE::CONTROL_LANDING_GEAR", "h,i32->", veh, 1)
        else
            pcall(vise.native.call, "VEHICLE::SET_HELI_BLADES_FULL_SPEED", "h->", veh)
        end
    end
    if opt_on("deletePreviousSpawn", "Delete previous spawn", true) then
        local now_in = L.vehicle()
        for _, old in ipairs(L.tracked("veh_spawn")) do
            if old ~= veh and old ~= now_in then
                L.delete(old)
                L.untrack(old)
            end
        end
    end
    L.track(veh, "veh_spawn", false)
    -- With "Delete previous spawn" off every spawn stays a mission entity. Past MAX_KEPT the oldest ones are
    -- handed back to the game (not deleted: they despawn when the game wants), so a long session never fills
    -- the vehicle pool with cars the game may not clean up (v0.7: "spawning keeps working after many cars").
    local kept = L.tracked("veh_spawn")
    if #kept > MAX_KEPT then
        local now_in = L.vehicle()
        for k = 1, #kept - MAX_KEPT do
            local old = kept[k]
            if old ~= veh and old ~= now_in then
                L.untrack(old)
                L.release(old)
            end
        end
    end
    last_spawn = veh
    L.log(string.format("vsp spawned %s, inside %d, air %d", model, if inside then 1 else 0, if airborne then 1 else 0))
    L.notify("Spawned " .. name)
    L.after(3000, function()
        L.release_model(hash)
    end)
    return veh
end

local function spawn(model: string, name: string, o: any?): string?
    if L.time() < spawn_busy_until then
        L.notify("Spawn queue busy: try again")
        return nil
    end
    spawn_busy_until = L.time() + 20
    local ok, res = pcall(spawn_body, model, name, o or {})
    spawn_busy_until = -1
    if not ok then
        error(res, 0)
    end
    return res
end

----------------------------------------------------------------------------- caller (who opened Spawn Vehicle)

local pickers: { [string]: (any) -> any } = {}

-- The page below our pages on the stack: "vehicle", "spooner_spawn", "bg_convoy", "insp_vehicle_options",
-- "spooner_towing" ... (nil when nothing is below).
local function caller_page(): string?
    local st = if type(L.state) == "table" then L.state.stack else nil
    if type(st) ~= "table" then
        return nil
    end
    for i = #st, 1, -1 do
        local f = st[i]
        if type(f) == "table" and not OWN[f.page] then
            return f.page
        end
    end
    return nil
end

-- A vehicle row was pressed (job): a registered picker of the caller page gets it, else it spawns.
local function pick(info: any)
    local caller = caller_page()
    local fn = if caller ~= nil then pickers[caller] else nil
    if fn ~= nil then
        local ok, handled = pcall(fn, info)
        if not ok then
            L.log("vehicle_spawn: picker of " .. tostring(caller) .. " failed: " .. L.err_text(handled))
            L.notify("Not possible right now")
            return
        end
        if handled ~= false then
            return
        end
    elseif caller == "insp_vehicle_options" then
        L.menu_notice("Not available right now", 3)
        return
    end
    spawn(info.model, info.name, info)
end

----------------------------------------------------------------------------- favourites

local favorites: { string } = {}
local fav_loaded = false
local fill_favorites: (any) -> () = function(_p: any) end
local refresh_favorites: () -> () = function() end

local function load_favorites()
    if fav_loaded then
        return
    end
    fav_loaded = true
    local ok, v = pcall(L.store_get, "vehFavorites")
    favorites = {}
    if ok and type(v) == "table" then
        for _, m in ipairs(v) do
            if type(m) == "string" and #m > 0 and #m < 64 and table.find(favorites, m) == nil then
                table.insert(favorites, m)
            end
        end
    end
end

local function save_favorites()
    local ok, done = pcall(L.store_set, "vehFavorites", favorites)
    if not ok or done == false then
        L.menu_notice("Could not save favourites (menu data file)", 3)
    end
end

local function toggle_favorite(m: Model)
    load_favorites()
    local i = table.find(favorites, m.model)
    if i ~= nil then
        table.remove(favorites, i)
        L.menu_notice("Removed from Favorites", 2)
    else
        if #favorites >= 100 then
            L.menu_notice("Favorites are full (100)", 2)
            return
        end
        table.insert(favorites, m.model)
        L.menu_notice("Added to Favorites", 2)
    end
    save_favorites()
    refresh_favorites()
end

----------------------------------------------------------------------------- pages: Spawn Vehicle

local function model_row(p: any, m: Model, id_prefix: string)
    p:action({
        label = m.name,
        id = id_prefix .. m.model,
        help = m.model .. "  (Square: add to / remove from Favorites)",
        on_select = function()
            pick({ model = m.model, name = m.name })
        end,
        on_alt = function()
            toggle_favorite(m)
        end,
    })
end

-- Game Ready leaf: press again to cycle the departments / companies of the same model and config on the
-- car it spawned (v0.7 "Repeat a selection to cycle departments or taxi companies").
local gr_last = { leaf = nil :: any, veh = nil :: string?, t = -100, cycle = 0 }

local function variants_of(leaf: any, list: { any }): { any }
    local out = {}
    for _, s in ipairs(list) do
        if s.mi == leaf.mi and s.cfg == leaf.cfg and s.extra ~= nil then
            table.insert(out, s)
        end
    end
    return out
end

local function gr_spawn(leaf: any, m: Model): string?
    local sib = if leaf.extra ~= nil then sibling_preset(leaf) else nil
    return spawn(m.model, leaf.name, { preset = leaf.cfg, extra = leaf.extra, sibling = sib, plain = true })
end

local function gr_press(leaf: any, list: { any })
    local m = model_of_index(leaf.mi)
    if m == nil then
        L.notify("That object can't be spawned here")
        return
    end
    local caller = caller_page()
    if caller ~= nil and pickers[caller] ~= nil then
        local sib = if leaf.extra ~= nil then sibling_preset(leaf) else nil
        pick({ model = m.model, name = m.name .. " - " .. leaf.name, preset = leaf.cfg, extra = leaf.extra, sibling = sib, plain = true })
        return
    end
    local vs = if leaf.extra ~= nil then variants_of(leaf, list) else {}
    if gr_last.leaf == leaf and #vs > 1 and gr_last.veh ~= nil and L.exists(gr_last.veh) and L.time() - gr_last.t < 120 then
        -- the same row again: the next department / company of this model and config
        gr_last.cycle = (gr_last.cycle % #vs) + 1
        local start = table.find(vs, leaf) or 1
        local nxt = vs[((start - 1 + gr_last.cycle) % #vs) + 1]
        local v = gr_last.veh :: string
        local s: number? = nil
        for _, x in ipairs(vs) do
            if x.extra ~= nil and x.extra ~= 0 then
                s = item_slot(x.extra)
                if s ~= nil then
                    break
                end
            end
        end
        gr_last.t = L.time()
        if s ~= nil then
            -- the department hashes are livery parts: swap the part on the car already spawned. The next
            -- variant's own slot is used when the game knows it; the livery in the first variant's slot goes.
            local ns = if nxt.extra ~= nil and nxt.extra ~= 0 then item_slot(nxt.extra) else nil
            if ns ~= s then
                -- "Standard" / "Clean" (no department livery), or a part in another slot
                local cur = slot_item(v, s)
                if cur ~= nil and cur ~= 0 then
                    pcall(vise.native.call, "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", v, cur)
                end
            end
            if ns ~= nil then
                set_slot(v, ns, nxt.extra)
            end
            L.notify(m.name .. ": " .. nxt.name)
        else
            -- not parts the game knows by hash: spawn the next variant instead
            local veh = gr_spawn(nxt, m)
            if veh ~= nil then
                gr_last.veh = veh
            end
        end
        return
    end
    local veh = gr_spawn(leaf, m)
    gr_last.leaf, gr_last.veh, gr_last.t, gr_last.cycle = leaf, veh, L.time(), 0
end

local function leaf_rows(p: any, leaves: { any }, prefix: string)
    for i, leaf in ipairs(leaves) do
        p:action({
            label = leaf.name,
            id = prefix .. tostring(i),
            help = function(): string?
                local m = model_of_index(leaf.mi)
                local h = (if m ~= nil then m.model else "?") .. string.format("  config %08x", leaf.cfg)
                if leaf.extra ~= nil and leaf.extra ~= 0 then
                    h ..= string.format(", livery %08x (press again to cycle)", leaf.extra)
                end
                return h
            end,
            on_select = function()
                gr_press(leaf, leaves)
            end,
            on_alt = function()
                local m = model_of_index(leaf.mi)
                if m ~= nil then
                    toggle_favorite(m)
                end
            end,
        })
    end
end

local function build_spawn_pages()
    local sp = L.page("veh_spawn", "Spawn Vehicle")
    sp:submenu("Favorites", "veh_favorites", {
        help = "Favourite vehicles (Square on a model). Spawned with your Spawn Options.",
    })
    sp:submenu("Game Ready Vehicles", "veh_game_ready", {
        help = "6,377 vehicle configurations made by the game (characters, police, service ...).",
        visible = function(): boolean
            local c = caller_page()
            return c == nil or c == "vehicle" or c == L.MAIN
        end,
    })
    for _, cls in ipairs(CLASSES) do
        sp:submenu(cls, "veh_class", {
            id = "class." .. cls,
            param = cls,
            help = "Every spawnable " .. cls .. " vehicle. Press to spawn (Spawn Options apply); Square: Favorites.",
        })
    end

    -- one page for every list of vehicles: a class (name or PS5 param class << 16), or Game Ready leaves
    L.page("veh_class", "Vehicle class list", {
        on_open = function(p: any, param: any)
            p:clear()
            if not load_models() then
                p:info({ label = "Vehicle list not installed", id = "missing" })
                return
            end
            if type(param) == "table" and type(param.gr) == "number" then
                local sec = gr_ready(p, param.gr)
                if sec == nil then
                    return
                end
                local leaves: { any }? = nil
                if sec ~= nil then
                    if sec.groups ~= nil and type(param.g) == "number" then
                        local g = sec.groups[param.g]
                        leaves = if g ~= nil then g.leaves else nil
                    elseif sec.leaves ~= nil then
                        leaves = sec.leaves
                    end
                end
                if leaves == nil or #leaves == 0 then
                    p:info({ label = "Nothing here", id = "empty" })
                    return
                end
                leaf_rows(p, leaves, "gr" .. tostring(param.gr) .. "." .. tostring(param.g or 0) .. ".")
                return
            end
            local ci: number? = nil
            if type(param) == "string" then
                -- the data's class index (its order differs from the Spawn Vehicle rows: Off-Road / Vans)
                ci = table.find(MD.classes, param)
                ci = if ci ~= nil then ci - 1 else nil
            elseif type(param) == "number" then
                ci = math.floor(param / 65536)
            end
            local list = if ci ~= nil then by_class[ci] else nil
            if list == nil or #list == 0 then
                p:info({ label = "Nothing here", id = "empty" })
                return
            end
            for _, m in ipairs(list) do
                model_row(p, m, "m.")
            end
        end,
    })

    local fav_page = L.page("veh_favorites", "Favorite vehicles", {
        on_open = function(p: any, _param: any)
            fill_favorites(p)
        end,
    })

    -- rebuilt on the next timer tick (never while the core runs one of the page's rows)
    refresh_favorites = function()
        L.after(0, function()
            if L.current_page() == "veh_favorites" then
                fill_favorites(fav_page)
            end
        end)
    end

    fill_favorites = function(p: any)
        p:clear()
        load_favorites()
        p:action({
            label = "Favorite current vehicle",
            id = "fav_current",
            instant = true,
            help = "Adds the car you are driving.",
            on_select = function()
                local v = L.vehicle()
                if v == nil then
                    L.menu_notice("Sit in a vehicle first", 3)
                    return
                end
                local okm, mh = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", v)
                local m = if okm then model_by_hash(mh) else nil
                if m == nil then
                    L.menu_notice("Get in a vehicle the spawner lists first", 3)
                    return
                end
                if table.find(favorites, m.model) ~= nil then
                    L.menu_notice("Already in Favorites", 2)
                    return
                end
                toggle_favorite(m)
            end,
        })
        if not load_models() then
            p:info({ label = "Vehicle list not installed", id = "missing" })
            return
        end
        local n = 0
        for _, name in ipairs(favorites) do
            local m = by_name[name]
            if m ~= nil then
                n += 1
                model_row(p, m, "f.")
            end
        end
        if n == 0 then
            p:info({ label = "No favourites yet: Square on a vehicle", id = "empty" })
        end
    end

    local grp = L.page("veh_game_ready", "Game Ready Vehicles")
    for si, name in ipairs(GR_SECTIONS) do
        -- grouped sections open the group list first (PS5 page 0x81), the others the leaves (0x7d)
        local grouped = si ~= 1 and si ~= 3 and si ~= 4 and si ~= 5 and si ~= 9
        grp:submenu(name, if grouped then "veh_game_ready_group" else "veh_class", {
            id = "gr." .. tostring(si),
            param = { gr = si },
            help = "Game-made configurations: " .. name .. ". Police and service variants come with livery, "
                .. "lightbar, equipment and rims; press again to cycle departments / companies.",
        })
    end

    -- PC page for the grouped Game Ready sections (PS5 code-built page 0x81): one row per model / group
    L.page("veh_game_ready_group", "Game Ready Vehicles", {
        on_open = function(p: any, param: any)
            p:clear()
            local si = if type(param) == "table" then param.gr else nil
            if type(si) ~= "number" then
                p:info({ label = "Nothing here", id = "empty" })
                return
            end
            p.title = GR_SECTIONS[si] or "Game Ready Vehicles"
            local sec = gr_ready(p, si)
            if sec == nil then
                return
            end
            if sec.groups == nil then
                p:info({ label = "Nothing here", id = "empty" })
                return
            end
            for gi, g in ipairs(sec.groups) do
                p:submenu(g.name, "veh_class", {
                    id = "grg." .. tostring(gi),
                    param = { gr = si, g = gi },
                    value_text = function(): string?
                        return tostring(#g.leaves)
                    end,
                })
            end
        end,
    })
end

----------------------------------------------------------------------------- garage

-- A saved car: { m = model name (or "0x..." hash), n = display name, d = dirt 0..100, i = { items } }.
-- Stored per bank as one string under _garage<bank>: "slot|model|dirt|items;..." with items as 6-character
-- base-64 numbers (a full bank stays a few KB; the data file has 64 KiB for every section).
local B64 = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-_"
local B64_VAL: { [string]: number } = {}
for k = 1, 64 do
    B64_VAL[string.sub(B64, k, k)] = k - 1
end

local function enc_u32(n: number): string
    local s = {}
    for k = 6, 1, -1 do
        local d = n % 64
        s[k] = string.sub(B64, d + 1, d + 1)
        n = math.floor(n / 64)
    end
    return table.concat(s)
end

local function dec_u32(s: string): number?
    local n = 0
    for k = 1, 6 do
        local v = B64_VAL[string.sub(s, k, k)]
        if v == nil then
            return nil
        end
        n = n * 64 + v
    end
    if n > 0xFFFFFFFF then
        return nil
    end
    return n
end

type Car = { m: string, n: string, d: number, i: { number } }
local garage: { [number]: { [number]: Car } } = {}
local garage_state = "not read" -- loaded / damaged file / no cars saved yet / write error
local garage_loaded = false

local function car_name(m: string): string
    local e = by_name[m]
    if e ~= nil then
        return e.name
    end
    return m
end

local function decode_bank(text: string): ({ [number]: Car }?, boolean)
    local bank: { [number]: Car } = {}
    local bad = false
    for entry in string.gmatch(text, "[^;]+") do
        local slot, m, d, items = string.match(entry, "^(%d+)|([^|]+)|(%d+)|([%w%-_]*)$")
        local sn = tonumber(slot)
        if sn == nil or m == nil or sn < 1 or sn > 10 or #(items :: string) % 6 ~= 0 then
            bad = true
        else
            local list = {}
            for k = 1, #(items :: string), 6 do
                local v = dec_u32(string.sub(items :: string, k, k + 5))
                if v ~= nil then
                    table.insert(list, v)
                else
                    bad = true
                end
            end
            bank[sn :: number] = { m = m :: string, n = car_name(m :: string), d = math.clamp(tonumber(d) or 0, 0, 100), i = list }
        end
    end
    return bank, bad
end

local function encode_bank(bank: { [number]: Car }): string
    local parts = {}
    for slot = 1, 10 do
        local c = bank[slot]
        -- the model is the only free text: it must not hold the separators
        if c ~= nil and type(c.m) == "string" and #c.m > 0 and not string.find(c.m, "[|;]") then
            local it = {}
            for _, v in ipairs(if type(c.i) == "table" then c.i else {}) do
                if #it >= MAX_ITEMS then
                    break
                end
                if type(v) == "number" and v > 0 and v <= 0xFFFFFFFF and v == math.floor(v) then
                    table.insert(it, enc_u32(v))
                end
            end
            local d = math.clamp(math.floor((tonumber(c.d) or 0) + 0.5), 0, 100)
            table.insert(parts, string.format("%d|%s|%d|%s", slot, c.m, d, table.concat(it)))
        end
    end
    return table.concat(parts, ";")
end

local function load_garage()
    if garage_loaded then
        return
    end
    garage_loaded = true
    load_models()
    local any = false
    local damaged = false
    for b = 1, 10 do
        local ok, v = pcall(L.store_get, "garage" .. tostring(b))
        local bank: { [number]: Car } = {}
        if ok and type(v) == "string" and #v > 0 then
            local dec, bad = decode_bank(v)
            if dec ~= nil then
                bank = dec
            end
            damaged = damaged or bad
            if next(bank) ~= nil then
                any = true
            end
        elseif ok and v ~= nil then
            damaged = true
        end
        garage[b] = bank
    end
    garage_state = if damaged then "damaged file" elseif any then "loaded" else "no cars saved yet"
end

local function save_bank(b: number): boolean
    local text = encode_bank(garage[b] or {})
    local ok, done = pcall(L.store_set, "garage" .. tostring(b), if #text > 0 then text else nil)
    if not ok or done == false then
        garage_state = "write error"
        return false
    end
    local any = false
    for k = 1, 10 do
        if garage[k] ~= nil and next(garage[k]) ~= nil then
            any = true
        end
    end
    garage_state = if any then "loaded" else "no cars saved yet"
    return true
end

-- The visual setup of a car (script tick, one tick): model, dirt and the items in the paint, livery, wheel,
-- stance, tyre, light, tint and plate slots.
local function capture_car(v: string): Car?
    local okm, mh = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", v)
    if not okm or type(mh) ~= "string" then
        return nil
    end
    local e = model_by_hash(mh)
    local m = if e ~= nil then e.model else string.lower(mh)
    local okd, dirt = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_DIRT_LEVEL", "h->f32", v)
    local d = if okd and type(dirt) == "number" and dirt == dirt then math.clamp(dirt, 0, 1) * 100 else 0
    local items = capture_items(v, { p = true, w = true, t = true, l = true, i = true, c = true }, MAX_ITEMS)
    return { m = m, n = if e ~= nil then e.name else m, d = d, i = items }
end

-- Job. `c` may come from another section (xml_community): every field but the model is optional.
local function spawn_car(c: Car): string?
    if type(c) ~= "table" or type(c.m) ~= "string" or #c.m == 0 then
        L.notify("That object can't be spawned here")
        return nil
    end
    local name = if type(c.n) == "string" and #c.n > 0 then c.n else car_name(c.m)
    local d = tonumber(c.d)
    return spawn(c.m, name, { items = if type(c.i) == "table" then c.i else nil, dirt = if d ~= nil then d / 100 else nil, plain = true })
end

local function build_garage()
    local page = L.page("garage", "Garage Menu", {
        on_open = function(_p: any, _param: any)
            load_garage()
        end,
    })
    local rows: any = {}

    page:action(icon_opts({
        label = "Make personal vehicle",
        instant = true,
        help = "Marks the current vehicle as your personal vehicle: owned by you, kept in the world, no keys needed.",
        on_select = function()
            local v = L.vehicle()
            if v == nil then
                L.menu_notice("Sit in a vehicle first", 3)
                return
            end
            -- one personal vehicle, as on PS5: the previous one is handed back to the game (not deleted), so
            -- pressing this on car after car does not keep every one of them claimed in the world
            for _, old in ipairs(L.tracked("veh_personal")) do
                if old ~= v then
                    L.untrack(old)
                    L.release(old)
                end
            end
            mission_entity(v)
            unlock_vehicle(v)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_HAS_BEEN_OWNED_BY_PLAYER", "h,b->", v, true)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_IS_STOLEN", "h,b->", v, false)
            L.track(v, "veh_personal", false)
            if type(L.shared) == "table" then
                L.shared.personal_vehicle = v
            end
            L.notify("Personal vehicle set")
        end,
    }, ICON.personal))
    page:submenu("Saved cars (XML files)", "xml_garage", icon_opts({
        help = "Opens the garage XML folder.",
    }, ICON.xml))
    page:separator("Slots (10 banks of 10)")
    rows.bank = page:slider(icon_opts({
        label = "Garage bank",
        min = 1,
        max = 10,
        step = 1,
        default = 1,
        help = "Bank 1-10 of the garage.",
    }, ICON.bank))
    rows.slot = page:slider(icon_opts({
        label = "Garage slot",
        min = 1,
        max = 10,
        step = 1,
        default = 1,
        help = "Slot 1-10 inside the bank.",
    }, ICON.slot))

    local function here(): (number, number, Car?)
        local b = math.clamp(math.floor(tonumber(L.get(rows.bank)) or 1), 1, 10)
        local s = math.clamp(math.floor(tonumber(L.get(rows.slot)) or 1), 1, 10)
        load_garage()
        local bank = garage[b]
        return b, s, if bank ~= nil then bank[s] else nil
    end

    page:info({
        label = "In this slot",
        help = "What the slot holds.",
        value_text = function(): string?
            local _, _, c = here()
            if c == nil then
                return "empty"
            end
            return c.n
        end,
    })
    page:action(icon_opts({
        label = "Save current car here",
        help = "Saves the current car's visual setup (paint, livery, rims, tyres, stance, lights, tints, plate, dirt) in the slot.",
        on_select = function()
            local v = L.vehicle()
            if v == nil then
                L.menu_notice("Sit in a vehicle first", 3)
                return
            end
            local b, s = here()
            local c = capture_car(v)
            if c == nil then
                L.notify("Not possible right now")
                return
            end
            local bank = garage[b] or {}
            garage[b] = bank
            local old = bank[s]
            bank[s] = c
            if save_bank(b) then
                L.notify(string.format("Saved %s in bank %d slot %d", c.n, b, s))
            else
                bank[s] = old
                L.notify("Garage file: write error (menu data file full?)")
            end
        end,
    }, ICON.save))
    page:action(icon_opts({
        label = "Spawn saved car",
        help = "Spawns the car saved in the slot.",
        on_select = function()
            local _, _, c = here()
            if c == nil then
                L.menu_notice("This slot is empty", 2)
                return
            end
            spawn_car(c)
        end,
    }, ICON.spawn))
    page:action(icon_opts({
        label = "Clear this slot",
        instant = true,
        confirm = "Press again to clear the slot",
        help = "Deletes the slot.",
        on_select = function()
            local b, s, c = here()
            if c == nil then
                L.menu_notice("This slot is empty", 2)
                return
            end
            garage[b][s] = nil
            if save_bank(b) then
                L.menu_notice("Slot cleared", 2)
            else
                garage[b][s] = c
                L.menu_notice("Garage file: write error", 3)
            end
        end,
    }, ICON.clear))
    page:action(icon_opts({
        label = "Export the 10 slots",
        help = "Exports the bank's 10 slots as XML garage files.",
        on_select = function()
            local b = here()
            local bank = garage[b] or {}
            if next(bank) == nil then
                L.menu_notice("This bank is empty", 2)
                return
            end
            local fn = if type(L.shared) == "table" then L.shared.xml_garage_export else nil
            if type(fn) ~= "function" then
                L.menu_notice("Saved cars (XML files) is not installed", 3)
                return
            end
            local cars = {}
            for slot = 1, 10 do
                if bank[slot] ~= nil then
                    cars[slot] = table.clone(bank[slot])
                end
            end
            local ok, n = pcall(fn, b, cars)
            if not ok then
                L.log("vehicle_spawn: xml_garage_export failed: " .. L.err_text(n))
                L.notify("Export failed (see vise.log)")
            elseif type(n) == "number" then
                L.notify(string.format("Exported %d cars of bank %d", n, b))
            end
        end,
    }, ICON.export))
    page:info({
        label = "Garage file",
        help = "Garage data in the menu's own data file (never in the game's saves).",
        value_text = function(): string?
            load_garage()
            return garage_state
        end,
    })
end

----------------------------------------------------------------------------- section

function S.init(l: any)
    L = l
    build_spawn_pages()
    build_garage()

    L.veh_spawn = {
        spawn = function(model: string, name: string?, opts: any?): string?
            return spawn(model, name or model, opts)
        end,
        find = function(text: string): (string?, string?)
            local m = find_model(text)
            if m ~= nil then
                return m.model, m.name
            end
            return nil, nil
        end,
        set_picker = function(page_id: string, fn: any)
            if type(page_id) == "string" then
                pickers[page_id] = if type(fn) == "function" then fn else nil
            end
        end,
        models = function(): { any }
            load_models()
            local out = {}
            for _, m in ipairs(models) do
                table.insert(out, { model = m.model, name = m.name, class = MD.classes[m.class + 1] })
            end
            return out
        end,
        last = function(): string?
            if last_spawn ~= nil and L.exists(last_spawn) then
                return last_spawn
            end
            return nil
        end,
    }
    L.veh_garage = {
        capture = capture_car,       -- (vehicle) -> car?   script tick
        spawn = spawn_car,           -- (car) -> handle?    job
        encode = function(c: Car): string
            return encode_bank({ [1] = c })
        end,
        decode = function(s: string): Car?
            local bank = decode_bank(s)
            return if bank ~= nil then bank[1] else nil
        end,
        bank = function(b: number): { [number]: Car }
            load_garage()
            return garage[b] or {}
        end,
    }
end

function S.on_unload(_reason: string)
    -- nothing to restore: spawned cars are tracked under "veh_spawn" (the core keeps or deletes them)
end

return S
