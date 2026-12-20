-- Leonida Menu (PC) - section "inspector": Vehicle Menu (insp_vehicles), Vehicle Options
-- (insp_vehicle_options) and the PC model picker behind "Change model (they drive on)"
-- (insp_veh_model, insp_veh_model_list). Loading this module calls no native.
--
-- Natives: the proven 1.0.2.1 calls of vehicle.luau / fun_menu.luau (repair, engine, fuel, tyres,
-- alarm, lights, doors, mod items for paint / presets / max out read through the script array of
-- VEHICLE::_GET_MOD_KIT_ITEMS), plus ROLL_DOWN_WINDOWS "h->", ROLL_UP_WINDOW "h,i32->",
-- _PLAY_VEHICLE_HORN_FOR_DURATION "h,i32->", _STOP_VEHICLE_HORN "h->", SET_VEHICLE_SIREN "h,b->",
-- SET_VEHICLE_FULLBEAM "h,b->", _SET_MUD_LEVEL_FOR_VEHICLE "h,f32->", _GET_MUD_LEVEL "h->f32",
-- _SET_VEHICLE_DOORS_LOCKED_FOR_PED "h,h,b->", TASK_VEHICLE_DRIVE_WANDER "h,h,f32,u32,b->",
-- SET_ENTITY_ANGULAR_VELOCITY "h,v3->" (VISE docs/re-shards vehicles-customization, sweep-veh-obj-systems).
-- 1.0.2.1 has no plate-text native: plates are mod items (Plate Text / Plate Style slots).

local IL = require("leonida/sections/inspector_lib")

local V = {}

local L: any = nil
local R: any = {}

local CALM = 786603 -- driving style "Calm" (Kerosene autodrive.cpp)
local TYRES = { 0, 1, 4, 5 } -- front left, front right, rear left, rear right

local SLOT = {
    paint1 = 0xFDB508CB,
    paint2 = 0x96853611,
    paint2b = 0x32A87BF6,
    rims = 0x975AC445,
    plate_text = 0xA622A940,
    plate_style = 0x5F2AC772,
}

-- performance slots (vehicle.luau PERF_SLOTS) and the body / light slots max out fills
local PERF_SLOTS = {
    0x1324C9DA, 0x3A25339A, 0x03BC4FB4, 0xE6DE018F, 0xDA2AA669, 0xCF237743, 0xFB1F80FF, 0xBA5DEDEE,
    0x235E97C9, 0x3BE36A74, 0x21637767, 0x895FE9CB, 0x3850B474, 0x8A9ADBB6, 0x53964537, 0x6D5207FA,
    0x845694EE, 0x2B3E2378, 0xEFF9F698,
}
local LOOK_SLOTS = {
    0x659DA09B, 0xB55E9119, 0xE7A4B1F5, 0x8D48FD33, 0xA0E3AB7F, 0x8CB81681, 0xEF9F3DC2, 0xBC96A7E5,
    0x80116E55, 0xF6A0EA1C, 0x63E56DDF, 0x11AF89BA, 0x1E614435, 0x975AC445,
}
-- chrome finish items (vehicle.luau FINISH_ITEMS[7], Kerosene data/vehicle_parts.txt)
local CHROME = {
    0x09BDA423, 0x1DF2DCD4, 0x2FE185A4, 0x5E3342E9, 0x74CAE11C, 0x81C0C69B, 0xADCBF604, 0xC8EA6E76,
    0xCD31F242, 0xD6911BC0, 0xDC67ECA1, 0xE2E698C7,
}
local BODYLESS = { [0x526BC3A0] = true, [0x6459677B] = true, [0x691E2C3B] = true }

local COLOURS = {
    { "White", 240, 240, 240 }, { "Black", 12, 12, 14 }, { "Grey", 120, 122, 126 }, { "Red", 200, 10, 10 },
    { "Orange", 245, 110, 0 }, { "Yellow", 250, 215, 0 }, { "Green", 20, 160, 40 }, { "Cyan", 0, 200, 220 },
    { "Blue", 10, 60, 210 }, { "Purple", 110, 20, 190 }, { "Pink", 245, 70, 165 }, { "Gold", 205, 165, 50 },
}

local NEON = {
    { "Off" }, { "Red", 255, 0, 0 }, { "Green", 0, 255, 0 }, { "Blue", 0, 60, 255 }, { "Pink", 255, 40, 160 },
    { "Purple", 150, 0, 255 }, { "White", 255, 255, 255 }, { "Cyan", 0, 255, 255 }, { "Yellow", 255, 230, 0 },
    { "Orange", 255, 110, 0 }, { "Rainbow" },
}

local function hsv(h: number): (number, number, number)
    local i = math.floor(h * 6) % 6
    local f = h * 6 - math.floor(h * 6)
    local q, t = 1 - f, f
    local r, g, b
    if i == 0 then
        r, g, b = 1, t, 0
    elseif i == 1 then
        r, g, b = q, 1, 0
    elseif i == 2 then
        r, g, b = 0, 1, t
    elseif i == 3 then
        r, g, b = 0, q, 1
    elseif i == 4 then
        r, g, b = t, 0, 1
    else
        r, g, b = 1, 0, q
    end
    return math.floor(r * 255), math.floor(g * 255), math.floor(b * 255)
end
V.hsv = hsv

----------------------------------------------------------------------------- mod items

local function out_ptr(out: buffer): number
    return buffer.readu32(out, 4) * 4294967296 + buffer.readu32(out, 0)
end

-- a script array (count at +0x08, element size at +0x10, elements from +0x28; vehicle.luau read_array)
local function read_u32_array(addr: number): { number }?
    if addr < 65536 or type(vise.memory) ~= "table" then
        return nil
    end
    local okh, head = pcall(vise.memory.read, addr, 0x28)
    if not okh or head == nil then
        return nil
    end
    local n = buffer.readu32(head :: buffer, 0x08)
    local es = buffer.readu32(head :: buffer, 0x10)
    local res = {}
    if n == 0 then
        return res
    end
    if n > 4096 or (es ~= 4 and es ~= 8 and es ~= 16) then
        return nil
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
            table.insert(res, buffer.readu32(b :: buffer, k))
            k += es
        end
        off += len
    end
    return res
end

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

local function add_item(v: string, item: number)
    pcall(vise.native.call, "VEHICLE::_ADD_MOD_ITEM_TO_VEHICLE", "h,u32,b->", v, item, false)
end

local function remove_item(v: string, item: number)
    pcall(vise.native.call, "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", v, item)
end

local function item_slot(item: number): number?
    local ok, r = pcall(vise.native.call, "VEHICLE::_GET_VEHICLE_MOD_ITEM_SLOT", "u32->u32", item)
    if ok and type(r) == "number" and r ~= 0 and r ~= 0xFFFFFFFF then
        return r
    end
    return nil
end

-- the item each slot had before the inspector changed it, per vehicle (last 12 vehicles)
local originals: { [string]: { [number]: number } } = {}
local originals_order: { string } = {}

local function set_slot(v: string, slot: number, item: number)
    local cur = slot_item(v, slot)
    local o = originals[v]
    if o == nil then
        o = {}
        originals[v] = o
        table.insert(originals_order, v)
        if #originals_order > 12 then
            originals[table.remove(originals_order, 1) :: string] = nil
        end
    end
    if o[slot] == nil then
        o[slot] = cur or 0
    end
    if cur == item then
        return
    end
    if cur ~= nil and cur ~= 0 then
        remove_item(v, cur)
    end
    if item ~= 0 then
        add_item(v, item)
    end
end

local function restore_slot(v: string, slot: number)
    local o = originals[v]
    if o == nil or o[slot] == nil then
        return
    end
    local was = o[slot]
    o[slot] = nil
    local cur = slot_item(v, slot)
    if cur ~= nil and cur ~= 0 and cur ~= was then
        remove_item(v, cur)
    end
    if was ~= 0 and cur ~= was then
        add_item(v, was)
    end
end

type Kit = { slots: { [number]: { number } } }
local kits: { [string]: Kit } = {}
local kits_order: { string } = {}

-- A kit read is one native per item (up to 2,048) and a palette one per paint (up to 600): both are
-- read in steps of at most CHUNK natives, one step per tick (jobs wait a tick between steps; the
-- Rainbow switch spends the per-tick budget `tick_budget`), never all in one script resume.
local CHUNK = 200
local kit_builds: { [string]: any } = {}
local kit_builds_n = 0

-- One step of reading v's mod kit. Returns the kit once complete; else nil and whether a read is
-- still under way (false: the kit cannot be read).
local function kit_step(v: string, budget: number): (Kit?, boolean)
    local done = kits[v]
    if done ~= nil then
        return done, false
    end
    -- the car's parts by slot come from vehicle_shared's "kit source" (the game's own kit list holds no mod
    -- items on 1.0.2.1); nil while the parts are still being sorted there
    local okm, shared = pcall(require, "leonida/sections/vehicle_shared")
    if okm and type(shared) == "table" and type(shared.kit_slots) == "function" then
        pcall(shared.bind, L)
        local oks, slots, why = pcall(shared.kit_slots, v)
        if oks and type(slots) == "table" then
            local kit: Kit = { slots = slots }
            table.insert(kits_order, v)
            if #kits_order > 8 then
                kits[table.remove(kits_order, 1) :: string] = nil
            end
            kits[v] = kit
            return kit, false
        end
        return nil, oks and why == "pending"
    end
    local b = kit_builds[v]
    if b == nil then
        return nil, false
    end
    local stop = math.min(b.n, b.i + math.max(1, budget))
    for i = b.i + 1, stop do
        local item = b.items[i]
        local s = item_slot(item)
        if s ~= nil then
            local list = b.kit.slots[s]
            if list == nil then
                list = {}
                b.kit.slots[s] = list
            end
            table.insert(list, item)
        end
    end
    b.i = stop
    if b.i < b.n then
        return nil, true
    end
    kit_builds[v] = nil
    kit_builds_n = math.max(0, kit_builds_n - 1)
    local kit: Kit = b.kit
    table.insert(kits_order, v)
    if #kits_order > 8 then
        kits[table.remove(kits_order, 1) :: string] = nil
    end
    kits[v] = kit
    return kit, false
end

-- The whole kit: in a job one step per tick; anywhere else (never on a heavy path) at once.
local function kit_of(v: string): Kit?
    for _ = 1, 64 do
        local kit, pending = kit_step(v, CHUNK)
        if not pending then
            return kit
        end
        if L.can_wait() then
            L.wait(0)
        end
    end
    return nil
end

local function slot_items(v: string, slot: number): { number }
    local kit = kit_of(v)
    if kit == nil then
        return {}
    end
    return kit.slots[slot] or {}
end

local function paint_rgb(item: number): (number?, number?, number?)
    local r, g, b = buffer.create(8), buffer.create(8), buffer.create(8)
    local ok, yes = pcall(vise.native.call, "VEHICLE::_GET_PURCHASABLE_PAINT_RGB", "u32,buf,buf,buf->b", item, r, g, b)
    if not ok or yes ~= true then
        return nil, nil, nil
    end
    return buffer.readi32(r, 0), buffer.readi32(g, 0), buffer.readi32(b, 0)
end

-- a vehicle's paints of a slot with their colours (the last 8 vehicles)
local palettes: { [string]: { [number]: { any } } } = {}
local palettes_order: { string } = {}
local pal_builds: { [string]: any } = {}
local pal_builds_n = 0

-- natives the Rainbow switch may still spend on kit / palette reads this tick (reset by V.tick)
local tick_budget = CHUNK

local function palette_ready(v: string, slot: number): boolean
    local per = palettes[v]
    return per ~= nil and per[slot] ~= nil
end

local function palette_store(v: string, slot: number, list: { any })
    local per = palettes[v]
    if per == nil then
        per = {}
        palettes[v] = per
        table.insert(palettes_order, v)
        if #palettes_order > 8 then
            palettes[table.remove(palettes_order, 1) :: string] = nil
        end
    end
    per[slot] = list
end

-- One step of reading a palette (the kit first). Returns the palette once complete (empty when the
-- kit cannot be read), else nil, true.
local function palette_step(v: string, slot: number, budget: number): (any, boolean)
    local per = palettes[v]
    if per ~= nil and per[slot] ~= nil then
        return per[slot], false
    end
    local key = v .. tostring(slot)
    local b = pal_builds[key]
    if b == nil then
        local had_kit = kits[v] ~= nil
        local kit, pending = kit_step(v, budget)
        if pending then
            return nil, true
        end
        if pal_builds_n >= 16 then
            table.clear(pal_builds)
            pal_builds_n = 0
        end
        local items = if kit ~= nil then (kit.slots[slot] or {}) else {}
        b = { items = items, i = 0, n = math.min(#items, 600), list = {} }
        pal_builds[key] = b
        pal_builds_n += 1
        if not had_kit and b.n > 0 then
            -- this step already read the last part of the kit: the paints start with the next step
            return nil, true
        end
    end
    local stop = math.min(b.n, b.i + math.max(1, budget))
    for i = b.i + 1, stop do
        local item = b.items[i]
        local r, g, bl = paint_rgb(item)
        if r ~= nil and g ~= nil and bl ~= nil then
            table.insert(b.list, { item = item, r = r, g = g, b = bl })
        end
    end
    b.i = stop
    if b.i < b.n then
        return nil, true
    end
    pal_builds[key] = nil
    pal_builds_n = math.max(0, pal_builds_n - 1)
    palette_store(v, slot, b.list)
    return b.list, false
end

-- The whole palette: in a job one step per tick; anywhere else at once.
local function palette(v: string, slot: number): { any }
    for _ = 1, 64 do
        local pal, pending = palette_step(v, slot, CHUNK)
        if not pending then
            return pal or {}
        end
        if L.can_wait() then
            L.wait(0)
        end
    end
    return {}
end

local function secondary_slot(v: string): number
    if #slot_items(v, SLOT.paint2) > 0 then
        return SLOT.paint2
    end
    return SLOT.paint2b
end

local function nearest(pal: { any }, r: number, g: number, b: number): any
    local best, best_d = nil, math.huge
    for _, p in ipairs(pal) do
        local d = (p.r - r) ^ 2 + (p.g - g) ^ 2 + (p.b - b) ^ 2
        if d < best_d then
            best, best_d = p, d
        end
    end
    return best
end

local function paint_rgb_on(v: string, r: number, g: number, b: number, both: boolean): boolean
    local any = false
    local slots = if both then { SLOT.paint1, secondary_slot(v) } else { SLOT.paint1 }
    for _, slot in ipairs(slots) do
        local p = nearest(palette(v, slot), r, g, b)
        if p ~= nil then
            set_slot(v, slot, p.item)
            any = true
        end
    end
    return any
end

local function presets_of(v: string): { number }?
    local out = buffer.create(16)
    local okp = pcall(vise.native.call, "VEHICLE::_GET_POSSIBLE_PRESETS_FOR_VEHICLE", "h,buf->", v, out)
    if not okp then
        return nil
    end
    local raw = read_u32_array(out_ptr(out))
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

local function best_item(v: string, slot: number): number?
    local items = slot_items(v, slot)
    return items[#items]
end

local function max_out(v: string)
    for _, slot in ipairs(PERF_SLOTS) do
        local best = best_item(v, slot)
        if best ~= nil then
            set_slot(v, slot, best)
        end
    end
    for _, slot in ipairs(LOOK_SLOTS) do
        local best = best_item(v, slot)
        if best ~= nil then
            set_slot(v, slot, best)
        end
    end
    -- chrome finish where the kit has one, then the brightest grey paint
    local chrome: { [number]: boolean } = {}
    for _, h in ipairs(CHROME) do
        chrome[h] = true
    end
    local kit = kit_of(v)
    if kit ~= nil then
        local done = false
        for slot, items in pairs(kit.slots) do
            for _, item in ipairs(items) do
                if chrome[item] then
                    set_slot(v, slot, item)
                    done = true
                    break
                end
            end
            if done then
                break
            end
        end
    end
    paint_rgb_on(v, 200, 200, 205, false)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_TYRES_CAN_BURST", "h,b->", v, false)
end

local function random_item(v: string, slot: number): boolean
    local items = slot_items(v, slot)
    if #items == 0 then
        return false
    end
    set_slot(v, slot, items[math.random(1, #items)])
    return true
end

----------------------------------------------------------------------------- vehicle helpers

local function repair(v: string)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_FIXED", "h->", v)
    for _, t in ipairs(TYRES) do
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_TYRE_FIXED", "h,i32->", v, t)
    end
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", v, 1.0)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_BODY_HEALTH", "h,f32->", v, 1.0)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_PETROL_TANK_HEALTH", "h,f32->", v, 1.0)
end

local function burst(v: string, tyre: number)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_TYRES_CAN_BURST", "h,b->", v, true)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_TYRE_BURST", "h,i32,b,f32->", v, tyre, true, 1000.0)
end

local function forward_speed(v: string, mps: number)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_FORWARD_SPEED", "h,f32,b->", v, mps, false)
end

local function not_mine(v: string): boolean
    local mine = L.vehicle()
    return mine == nil or mine ~= v
end

-- a driver that is not the player (nil when none)
local function npc_driver(v: string): string?
    local d = IL.driver(v)
    if d ~= nil and d ~= L.ped() then
        return d
    end
    return nil
end

local function lights_mode(v: string, mode: number)
    if mode == 1 then
        pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_LIGHTS_FORCED_OFF", "h,b->", v, false)
        for _, grp in ipairs({ 0xC6A2C4F2, 0x3EDD8F5C }) do
            pcall(vise.native.call, "VEHICLE::_SET_LIGHTS_TO_CONTROL_INPUT_STATE", "h,u32,b,i32,i32->", v, grp, false, 0, 0)
        end
    elseif mode == 2 then
        pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_LIGHTS_FORCED_OFF", "h,b->", v, false)
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_LIGHTS", "h,i32->", v, 2)
    else
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_LIGHTS", "h,i32->", v, 1)
        pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_LIGHTS_FORCED_OFF", "h,b->", v, true)
    end
end

-- vehicles whose headlights the Headlights row forced (handed back on unload)
local lit: { [string]: boolean } = {}
-- neon colour per vehicle (index into NEON)
local neon: { [string]: number } = {}
local neon_t = 0

-- Job: a new vehicle of `model` takes the place of v; everyone inside moves over and drives on.
local function swap_vehicle(v: string, model: string): (boolean, string?)
    if IL.is_mission(v) and not_mine(v) and not IL.mine[v] then
        return false, "Story and mission vehicles keep their model"
    end
    local x, y, z = L.coords(v)
    local hd = L.heading(v) or 0
    if x == nil then
        return false, "Not possible right now"
    end
    local vx, vy, vz = IL.velocity(v)
    local occ = IL.occupants(v)
    -- park the old one out of the way so the new one has the room
    IL.freeze(v, true)
    IL.collision(v, false)
    IL.set_coords(v, x :: number, y :: number, (z :: number) + 60)
    local nv, err = IL.spawn_vehicle(model, x :: number, y :: number, z :: number, hd)
    if nv == nil then
        IL.set_coords(v, x :: number, y :: number, z :: number)
        IL.collision(v, true)
        IL.freeze(v, false)
        return false, err
    end
    local me = L.ped()
    for _, o in ipairs(occ) do
        if IL.exists(o.ped) then
            pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", o.ped, nv, o.seat)
        end
    end
    L.wait(100)
    IL.set_velocity(nv :: string, vx, vy, vz)
    local d = IL.driver(nv :: string)
    if d ~= nil and d ~= me then
        pcall(vise.native.call, "TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", d, nv, 20.0, CALM, true)
    end
    local was = IL.is_selected("vehs", v)
    IL.delete(v)
    IL.track(nv :: string, "inspector", false)
    if was then
        IL.select("vehs", v, false)
        IL.select("vehs", nv :: string, true)
    end
    return true, nil
end

local function swap_all(model: string, label: string)
    local list = IL.targets("vehs", 6)
    if #list == 0 then
        IL.no_targets("vehs")
        return
    end
    local n, msg = 0, nil
    for _, v in ipairs(list) do
        if IL.exists(v) then
            local ok, done, m = pcall(swap_vehicle, v, model)
            if ok and done then
                n += 1
            elseif not ok then
                L.log("inspector: change model: " .. L.err_text(done))
            else
                msg = msg or m
            end
        end
    end
    if n > 0 then
        L.notify(string.format("%s: %d changed", label, n), { seconds = 3 })
    elseif msg ~= nil then
        L.notify(msg)
    end
end

----------------------------------------------------------------------------- pages

local function act(page: any, label: string, icon: string, help: string, each: ((string, number, { string }) -> ())?, extra: any?): any
    local o: any = { label = label, icon = icon, help = help, each = each }
    if extra ~= nil then
        for k, v in pairs(extra) do
            o[k] = v
        end
    end
    return IL.action(page, "vehs", o)
end

local function sw(page: any, label: string, icon: string, help: string, o: any): any
    o.label = label
    o.icon = icon
    o.help = help
    return IL.switch(page, "vehs", o)
end

local function names(list: { any }): { string }
    local out = {}
    for _, e in ipairs(list) do
        table.insert(out, e[1])
    end
    return out
end

local function build_list_page()
    local page = L.page("insp_vehicles", "Vehicle Menu", {
        on_open = function(_page: any, _param: any)
            IL.want("vehs")
            IL.list_open("vehs")
        end,
        on_tick = function(_dt: number, _page: any)
            IL.list_tick("vehs")
        end,
    })
    IL.settings_rows(page, "vehs", 10, 200, 10, 80)
    local so: any = { help = "Opens the vehicle actions and switches.", on_alt = IL.alt("vehs") }
    IL.add_icon(so, "0x682549aa")
    page:submenu("Vehicle Options", "insp_vehicle_options", so)
    page:separator("Selection")
    local co: any = {
        label = "Clear selection",
        instant = true,
        help = "Unselects every target.",
        on_alt = IL.alt("vehs"),
        on_select = function(_r: any)
            IL.clear_selection("vehs")
        end,
    }
    IL.add_icon(co, "0xec2090b1")
    page:action(co)
    page:info({
        label = "Square on a car: select",
        value = "",
        help = "Aim at a car and press Square (Space) to select or unselect it.",
        on_alt = IL.alt("vehs"),
        on_select = function(_r: any)
            IL.aim_select("vehs")
        end,
        instant = true,
    })
end

local function build_options()
    local page = L.page("insp_vehicle_options", "Vehicle Options")

    page:separator("Destroy")
    act(page, "Explode", "0xc49e00ea", "Explodes the selected vehicles.", function(v: string)
        if not_mine(v) then
            pcall(vise.native.call, "VEHICLE::EXPLODE_VEHICLE", "h,b,b,h->", v, true, false, IL.ZERO_H)
        end
    end, { cap = 24 })
    act(page, "Set on fire", "0x8b2c8eaf", "Sets the selected vehicles on fire.", function(v: string)
        IL.fire(v)
    end)
    act(page, "Put out fire", "0x4f4d22fa", "Puts out the fire on the selected vehicles.", function(v: string)
        IL.put_out(v)
    end)
    act(page, "Launch into the sky", "0x41a03275", "Launches the selected vehicles upward.", function(v: string)
        IL.wake(v)
        IL.boost(v, IL.rand(-3, 3), IL.rand(-3, 3), IL.rand(20, 32), 0, 0.3)
    end)
    act(page, "Crash it (full speed)", "0x8b2c8eaf", "The selected vehicles race forward at full speed.", function(v: string)
        local fx, fy = L.forward(v)
        if fx ~= nil then
            IL.boost(v, (fx :: number) * 45, (fy :: number) * 45, 0, 0, 1.2)
        end
        forward_speed(v, 45)
    end)
    act(page, "Kill engine", "0x4c61354b", "Destroys the engine (engine health to failure).", function(v: string)
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", v, 0.0)
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", v, false, true, true)
    end)
    act(page, "Burst tyres", "0xb69f966f", "Bursts every tyre of the selected vehicles.", function(v: string)
        for w = 0, 7 do
            burst(v, w)
        end
    end)
    R.tyre = page:list({
        label = "Tyre",
        items = { "Front left", "Front right", "Rear left", "Rear right" },
        default = 1,
        help = "The tyre 'Burst this tyre' bursts.",
        on_alt = IL.alt("vehs"),
    })
    act(page, "Burst this tyre", "0xb69f966f", "Bursts the tyre picked above.", function(v: string)
        burst(v, TYRES[R.tyre.value] or 0)
    end)
    act(page, "Smash windows", "0x8b2c8eaf", "Smashes every window of the selected vehicles.", function(v: string)
        for w = 0, 7 do
            pcall(vise.native.call, "VEHICLE::SMASH_VEHICLE_WINDOW", "h,i32->", v, w)
        end
    end)
    act(page, "Wreck body", "0x18a11429", "Wrecks the bodywork of the selected vehicles.", function(v: string)
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_BODY_HEALTH", "h,f32->", v, 0.0)
        for w = 0, 7 do
            pcall(vise.native.call, "VEHICLE::SMASH_VEHICLE_WINDOW", "h,i32->", v, w)
        end
        for d = 0, 5 do
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", v, d, false, false)
        end
    end)
    act(page, "Empty fuel", "0x86c04821", "Empties the fuel tank.", function(v: string)
        pcall(vise.native.call, "VEHICLE::_SET_MIN_PETROL_LEVEL_FRACTION", "h,f32->", v, 0.0)
        pcall(vise.native.call, "VEHICLE::_SET_PETROL_LEVEL_FRACTION", "h,f32->", v, 0.0)
    end)

    page:separator("Fix")
    act(page, "Repair", "0x4c61354b", "Repairs the selected vehicles.", function(v: string)
        repair(v)
    end)
    act(page, "Fix engine", "0x4c61354b", "Restores engine health only.", function(v: string)
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", v, 1.0)
    end)
    act(page, "Refuel", "0x7c030a11", "Fills the fuel tank.", function(v: string)
        pcall(vise.native.call, "VEHICLE::_SET_PETROL_LEVEL_FRACTION", "h,f32->", v, 1.0)
    end)
    act(page, "Wash", "0x40523e2e", "Removes dirt from the vehicle (dirt level 0).", function(v: string)
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DIRT_LEVEL", "h,f32->", v, 0.0)
        pcall(vise.native.call, "VEHICLE::_RESET_ALL_VEHICLE_DIRT", "h->", v)
    end)
    act(page, "Flip upright", "0x682549aa", "Puts the vehicle back on its wheels.", function(v: string)
        local ok, placed = pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,b,i32,b->b", v, true, 0, true)
        if not (ok and placed == true) then
            IL.set_rotation(v, 0, 0, L.heading(v) or 0)
        end
    end)

    page:separator("Drive")
    act(page, "Speed up", "0x7c030a11", "Gives the selected vehicles a push forward.", function(v: string)
        local ok, s = pcall(vise.native.call, "ENTITY::GET_ENTITY_SPEED", "h->f32", v)
        forward_speed(v, (if ok and IL.finite(s) then s else 0) + 15)
    end)
    act(page, "Jump", "0x7c030a11", "The selected vehicles hop.", function(v: string)
        local x, y, _z = IL.velocity(v)
        IL.boost(v, x, y, 8, 0, 0.15)
    end)
    act(page, "Instant stop", "0x86c04821", "Stops the selected vehicles at once.", function(v: string)
        forward_speed(v, 0)
        IL.set_velocity(v, 0, 0, 0)
    end)
    sw(page, "Drive to me", "0x9d9cbba2", "The drivers of the selected vehicles drive to you while on.", {
        now = true,
        every = 3,
        apply = function(v: string)
            local d = npc_driver(v)
            if d ~= nil then
                IL.keep_task(d, true)
            end
        end,
        reapply = function(v: string)
            local d = npc_driver(v)
            local x, y, z = L.coords()
            if d ~= nil and x ~= nil then
                pcall(vise.native.call, "TASK::TASK_VEHICLE_DRIVE_TO_COORD", "h,h,v3,f32,i32,u64,i32,f32,f32->",
                    d, v, x, y, z, 15.0, 1, "0x0000000000000000", CALM, 6.0, -1.0)
            end
        end,
        undo = function(v: string)
            local d = npc_driver(v)
            if d ~= nil then
                IL.keep_task(d, false)
                pcall(vise.native.call, "TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", d, v, 15.0, CALM, true)
            end
        end,
    })
    act(page, "Drive away", "0xcbc1a33", "The drivers of the selected vehicles drive off.", function(v: string)
        local d = npc_driver(v)
        if d ~= nil then
            IL.keep_task(d, false)
            pcall(vise.native.call, "TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", d, v, 25.0, CALM, true)
        end
    end)
    act(page, "Eject driver", "0xbc57ccc5", "Throws the driver out.", function(v: string)
        local d = npc_driver(v)
        if d ~= nil then
            IL.clear_tasks_now(d)
            local rx, ry = L.forward(v)
            if rx ~= nil then
                IL.boost(d, -(ry :: number) * 6, (rx :: number) * 6, 3, 0.05, 0.2)
            end
        end
    end)
    act(page, "Everyone out", "0xdd7c69a9", "Everyone in the selected vehicles gets out.", function(v: string)
        local me = L.ped()
        for _, o in ipairs(IL.occupants(v)) do
            if o.ped ~= me then
                pcall(vise.native.call, "TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", o.ped, 0, 0)
            end
        end
    end)
    act(page, "Teleport to me", "0x607ab926", "Brings the selected vehicles next to you.", function(v: string, i: number)
        if not not_mine(v) then
            return
        end
        local x, y, z = L.front(6 + (i - 1) * 5, nil, 0.5)
        if x ~= nil then
            IL.set_coords(v, x :: number, y :: number, z :: number)
            IL.set_heading(v, L.heading() or 0)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,b,i32,b->b", v, true, 0, true)
        end
    end, { cap = 8 })
    act(page, "Rotate 90 degrees", "0x7c030a11", "Turns the selected vehicles a quarter turn.", function(v: string)
        IL.set_heading(v, ((L.heading(v) or 0) + math.pi / 2) % IL.TWO_PI)
    end)
    act(page, "Upside down", "0x8b2c8eaf", "Turns the selected vehicles on their roof.", function(v: string)
        local x, y, z = L.coords(v)
        if x ~= nil then
            IL.set_coords(v, x :: number, y :: number, (z :: number) + 1.5)
        end
        IL.set_rotation(v, 0, math.pi, L.heading(v) or 0)
    end)
    act(page, "Kickflip", "0x7c030a11", "The selected vehicles flip over in the air.", function(v: string)
        local fx, fy = L.forward(v)
        local x, y = IL.velocity(v)
        IL.wake(v)
        IL.set_velocity(v, x, y, 9)
        if fx ~= nil then
            IL.later(0.1, function()
                if IL.exists(v) then
                    IL.spin_velocity(v, (fx :: number) * 9, (fy :: number) * 9, 0)
                end
            end)
        end
    end)
    act(page, "Roll down windows", "0x86c04821", "Rolls the windows down.", function(v: string)
        pcall(vise.native.call, "VEHICLE::ROLL_DOWN_WINDOWS", "h->", v)
    end)
    act(page, "Roll up windows", "0x7c030a11", "Rolls the windows up.", function(v: string)
        for w = 0, 3 do
            pcall(vise.native.call, "VEHICLE::ROLL_UP_WINDOW", "h,i32->", v, w)
        end
    end)

    page:separator("Look")
    R.colour = page:list({
        label = "Colour",
        items = names(COLOURS),
        default = 1,
        help = "The colour 'Paint' uses.",
        on_alt = IL.alt("vehs"),
    })
    act(page, "Paint", "0x850dc90e", "Paints the selected vehicles in the colour above (their closest paint).", function(v: string)
        local c = COLOURS[R.colour.value]
        if c ~= nil and not paint_rgb_on(v, c[2], c[3], c[4], true) then
            L.menu_notice("This vehicle has no paints")
        end
    end, { cap = 16, job = true, batch = 1 })
    act(page, "Random look", "0x850dc90e", "A random factory look (or paint) for the selected vehicles.", function(v: string)
        local presets = presets_of(v)
        if presets ~= nil and #presets > 0 then
            pcall(vise.native.call, "VEHICLE::_APPLY_VEHICLE_PRESET_BY_HASH", "h,u32->", v, presets[math.random(1, #presets)])
        else
            local pal = palette(v, SLOT.paint1)
            if #pal > 0 then
                set_slot(v, SLOT.paint1, pal[math.random(1, #pal)].item)
            end
        end
    end, { cap = 16, job = true, batch = 1 })
    act(page, "Max out (chrome)", "0xe1f3e020", "Best parts, top wheels, chrome paint and max performance.", function(v: string)
        max_out(v)
    end, { cap = 8, job = true, batch = 1 })
    act(page, "New random plate", "0x682549aa", "A new random plate for the selected vehicles.", function(v: string)
        local a = random_item(v, SLOT.plate_text)
        local b = random_item(v, SLOT.plate_style)
        if not a and not b then
            L.menu_notice("This vehicle has no plates to pick from")
        end
    end, { cap = 16, job = true, batch = 1 })
    local pi_o: any = {
        label = "Plate text (type it)",
        max = 8,
        placeholder = "Plate text",
        help = "PC: the game takes only its own plate texts, so the typed text picks the closest one (else a random plate).",
        on_alt = IL.alt("vehs"),
        on_submit = function(text: string, _r: any)
            local list = IL.targets("vehs", 16)
            if #list == 0 then
                IL.no_targets("vehs")
                return
            end
            -- no plate-text native in 1.0.2.1: a plate-text item of the kit stands in (seeded by the text)
            local seed = IL.joaat(string.lower(text))
            for i, v in ipairs(list) do
                if i > 1 then
                    L.wait(0) -- a kit read per vehicle: one vehicle per tick
                end
                if not IL.exists(v) then
                    continue
                end
                local items = slot_items(v, SLOT.plate_text)
                if #items > 0 then
                    set_slot(v, SLOT.plate_text, items[seed % #items + 1])
                else
                    random_item(v, SLOT.plate_style)
                end
            end
            L.menu_notice("Typed plates are PS5 only: a game plate was fitted")
        end,
    }
    IL.add_icon(pi_o, "0x4e30fbc1")
    page:input(pi_o)
    local cm: any = { help = "Pick a model: the selected vehicles become it and drive on.", on_alt = IL.alt("vehs") }
    IL.add_icon(cm, "0xa23926b0")
    page:submenu("Change model (they drive on)", "insp_veh_model", cm)
    act(page, "Change to a random model", "0xa23926b0", "The selected vehicles become a random model of the same kind.", nil, {
        job = true,
        all = function(list: { string })
            local all = IL.vehicle_list()
            if all == nil or #all == 0 then
                L.notify("Vehicle list not installed")
                return
            end
            IL.want("vehs")
            local n = 0
            for i, v in ipairs(list) do
                if i > 6 then
                    break
                end
                if IL.exists(v) then
                    -- same class when the model is known, else any car class (Super .. Vans)
                    local cls: number? = nil
                    local key = IL.low32(IL.model_of(v))
                    local idx = if key ~= nil then IL.DATA.vehs.map[key] else nil
                    if idx ~= nil and all[idx] ~= nil then
                        cls = all[idx].class
                    end
                    local pool = {}
                    for _, e in ipairs(all) do
                        if (cls ~= nil and e.class == cls) or (cls == nil and e.class <= 11) then
                            table.insert(pool, e)
                        end
                    end
                    if #pool > 0 then
                        local e = pool[math.random(1, #pool)]
                        local ok, done = pcall(swap_vehicle, v, e.model)
                        if ok and done then
                            n += 1
                        end
                    end
                end
            end
            L.notify(string.format("Change to a random model: %d changed", n), { seconds = 3 })
        end,
    })

    page:separator("Switches")
    sw(page, "Freeze", "0x13184d2b", "Freezes position.", {
        apply = function(v: string)
            IL.freeze(v, true)
        end,
        undo = function(v: string)
            IL.freeze(v, false)
        end,
    })
    sw(page, "Invincible", "0x9705a34b", "The selected vehicles take no damage while on.", {
        apply = function(v: string)
            IL.invincible(v, true)
        end,
        undo = function(v: string)
            IL.invincible(v, false)
        end,
    })
    sw(page, "Invisible", "0xad5bdf4f", "The selected vehicles are hidden while on.", {
        apply = function(v: string)
            IL.visible(v, false)
        end,
        undo = function(v: string)
            IL.visible(v, true)
        end,
    })
    sw(page, "Lock doors", "0x13184d2b", "Locks the vehicle's doors.", {
        apply = function(v: string)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOORS_LOCKED", "h,i32->", v, 2)
        end,
        undo = function(v: string)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOORS_LOCKED", "h,i32->", v, 1)
        end,
    })
    sw(page, "Doors open", "0xc9bcb24a", "Opens every door while on; off closes them.", {
        apply = function(v: string)
            for d = 0, 5 do
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", v, d, false, false)
            end
        end,
        undo = function(v: string)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOORS_SHUT", "h,b->", v, false)
        end,
    })
    local hl: any = {
        label = "Headlights",
        items = { "Game", "On", "Off" },
        default = 1,
        help = "Headlights of the selected vehicles: the game's, forced on or forced off.",
        on_alt = IL.alt("vehs"),
        on_change = function(idx: number, _item: any, _r: any)
            for _, v in ipairs(IL.targets("vehs", 32)) do
                lights_mode(v, idx)
                lit[v] = if idx == 1 then nil else true
            end
        end,
    }
    IL.add_icon(hl, "0xcbc1a33")
    R.headlights = page:list(hl)
    sw(page, "Hazard lights", "0x8b2c8eaf", "Both indicators flash while on.", {
        apply = function(v: string)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_INDICATOR_LIGHTS", "h,b,b->", v, true, true)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_INDICATOR_LIGHTS", "h,b,b->", v, false, true)
        end,
        undo = function(v: string)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_INDICATOR_LIGHTS", "h,b,b->", v, true, false)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_INDICATOR_LIGHTS", "h,b,b->", v, false, false)
        end,
    })
    local disco = { flip = false, at = 0 }
    local disco_set: { [string]: boolean } = {} -- the beam state last sent per vehicle
    sw(page, "Disco lights", "0x4ed1c639", "The selected vehicles' lights flash in colours.", {
        cap = 12,
        tick = function(v: string, _dt: number)
            local now = IL.now()
            local x, y, z = L.coords(v)
            if x ~= nil then
                local r, g, b = hsv((now * 0.6 + string.byte(v, 1) * 0.013) % 1)
                pcall(vise.native.call, "GRAPHICS::DRAW_LIGHT_WITH_RANGE", "v3,i32,i32,i32,f32,f32->", x, y, (z :: number) + 1.2, r, g, b, 7.0, 6.0)
            end
            if now >= disco.at then
                disco.at = now + 0.3
                disco.flip = not disco.flip
            end
            if disco_set[v] ~= disco.flip then
                -- the lamps change only on a flip (3 natives per vehicle, not every tick)
                disco_set[v] = disco.flip
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_FULLBEAM", "h,b->", v, disco.flip)
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_INDICATOR_LIGHTS", "h,b,b->", v, true, disco.flip)
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_INDICATOR_LIGHTS", "h,b,b->", v, false, not disco.flip)
            end
        end,
        undo = function(v: string)
            disco_set[v] = nil
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_FULLBEAM", "h,b->", v, false)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_INDICATOR_LIGHTS", "h,b,b->", v, true, false)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_INDICATOR_LIGHTS", "h,b,b->", v, false, false)
        end,
    })
    sw(page, "Honk", "0xd8168ea8", "The selected vehicles honk while on.", {
        every = 0.9,
        apply = function(v: string)
            pcall(vise.native.call, "VEHICLE::_SET_HORN_WITH_NO_DRIVER", "h,b->", v, true)
        end,
        reapply = function(v: string)
            pcall(vise.native.call, "VEHICLE::_PLAY_VEHICLE_HORN_FOR_DURATION", "h,i32->", v, 1000)
        end,
        undo = function(v: string)
            pcall(vise.native.call, "VEHICLE::_STOP_VEHICLE_HORN", "h->", v)
            pcall(vise.native.call, "VEHICLE::_SET_HORN_WITH_NO_DRIVER", "h,b->", v, false)
        end,
    })
    sw(page, "Alarm", "0x8b2c8eaf", "Sounds the vehicle alarm.", {
        apply = function(v: string)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ALARM", "h,b->", v, true)
            pcall(vise.native.call, "VEHICLE::START_VEHICLE_ALARM", "h->", v)
        end,
        undo = function(v: string)
            pcall(vise.native.call, "VEHICLE::_STOP_VEHICLE_ALARM", "h,b->", v, true)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ALARM", "h,b->", v, false)
        end,
    })
    sw(page, "Siren (emergency vehicles)", "0xecda47b5", "Sirens on while on (emergency vehicles only).", {
        apply = function(v: string)
            pcall(vise.native.call, "AUDIO::SET_SIREN_WITH_NO_DRIVER", "h,b->", v, true)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_SIREN", "h,b->", v, true)
        end,
        undo = function(v: string)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_SIREN", "h,b->", v, false)
            pcall(vise.native.call, "AUDIO::SET_SIREN_WITH_NO_DRIVER", "h,b->", v, false)
        end,
    })
    local rainbow: { [string]: { t: number, i: number } } = {}
    sw(page, "Rainbow paint", "0x850dc90e", "Cycles the paint colour continuously; off puts the paint back.", {
        cap = 6,
        apply = function(v: string)
            rainbow[v] = { t = 0, i = 0 }
        end,
        tick = function(v: string, dt: number)
            local st = rainbow[v]
            if st == nil then
                return
            end
            st.t += dt
            if st.t < 0.35 then
                return
            end
            if not palette_ready(v, SLOT.paint1) then
                -- the paint list is read a step per tick (shared budget), then the colours start
                if tick_budget <= 0 then
                    return
                end
                local _pal, pending = palette_step(v, SLOT.paint1, tick_budget)
                tick_budget = 0
                if pending then
                    return
                end
            end
            st.t = 0
            st.i = (st.i + 1) % 24
            local r, g, b = hsv(st.i / 24)
            paint_rgb_on(v, r, g, b, false)
        end,
        undo = function(v: string)
            rainbow[v] = nil
            restore_slot(v, SLOT.paint1)
        end,
    })
    local no: any = {
        label = "Neon",
        items = names(NEON),
        default = 1,
        help = "Underglow for the selected vehicles (Rainbow cycles; Off removes it).",
        on_alt = IL.alt("vehs"),
        on_change = function(idx: number, _item: any, _r: any)
            for _, v in ipairs(IL.targets("vehs", 24)) do
                neon[v] = if idx == 1 then nil else idx
            end
        end,
    }
    IL.add_icon(no, "0xcbc1a33")
    R.neon = page:list(no)
    sw(page, "No gravity", "0x41a03275", "The selected vehicles float while on.", {
        apply = function(v: string)
            IL.gravity(v, false)
            local x, y = IL.velocity(v)
            IL.set_velocity(v, x, y, 1.5)
        end,
        undo = function(v: string)
            IL.gravity(v, true)
        end,
    })
    sw(page, "Spin", "0x607ab926", "The selected vehicles spin while on.", {
        cap = 16,
        tick = function(v: string, dt: number)
            IL.set_heading(v, ((L.heading(v) or 0) + dt * 3) % IL.TWO_PI)
        end,
    })
    sw(page, "Magnet (pull to me)", "0x9d9cbba2", "The selected vehicles are pulled to you while on.", {
        cap = 16,
        tick = function(v: string, _dt: number)
            local x, y, z = L.coords(v)
            local mx, my, mz = L.coords()
            if x == nil or mx == nil then
                return
            end
            local dx, dy, dz = (mx :: number) - (x :: number), (my :: number) - (y :: number), (mz :: number) - (z :: number)
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            if d > 6 then
                local s = math.min(18, d * 1.2)
                IL.set_velocity(v, dx / d * s, dy / d * s, dz / d * s + 1)
            end
        end,
    })
    sw(page, "See-through", "0x9620a21d", "The selected vehicles are half transparent while on.", {
        apply = function(v: string)
            IL.alpha(v, 110)
        end,
        undo = function(v: string)
            IL.alpha(v, nil)
        end,
    })
    sw(page, "Bulletproof tyres", "0x9705a34b", "Tyres can't burst.", {
        apply = function(v: string)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_TYRES_CAN_BURST", "h,b->", v, false)
        end,
        undo = function(v: string)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_TYRES_CAN_BURST", "h,b->", v, true)
        end,
    })
    sw(page, "Lock me out", "0x13184d2b", "You can't get into the selected vehicles while on.", {
        apply = function(v: string)
            local me = L.ped()
            if me ~= nil then
                pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_DOORS_LOCKED_FOR_PED", "h,h,b->", v, me, true)
            end
        end,
        undo = function(v: string)
            local me = L.ped()
            if me ~= nil then
                pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_DOORS_LOCKED_FOR_PED", "h,h,b->", v, me, false)
            end
        end,
    })
    local mud_was: { [string]: number } = {}
    sw(page, "Mud", "0x40523e2e", "Covers the selected vehicles in mud while on; off washes it off.", {
        apply = function(v: string)
            local ok, m = pcall(vise.native.call, "VEHICLE::_GET_MUD_LEVEL", "h->f32", v)
            mud_was[v] = if ok and IL.finite(m) then m else 0
            pcall(vise.native.call, "VEHICLE::_SET_MUD_LEVEL_FOR_VEHICLE", "h,f32->", v, 1.0)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DIRT_LEVEL", "h,f32->", v, 1.0)
        end,
        undo = function(v: string)
            pcall(vise.native.call, "VEHICLE::_SET_MUD_LEVEL_FOR_VEHICLE", "h,f32->", v, mud_was[v] or 0.0)
            pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DIRT_LEVEL", "h,f32->", v, 0.0)
            mud_was[v] = nil
        end,
    })

    page:separator("Other")
    act(page, "Delete", "0x1524541f", "Deletes it (its map icon goes too). With 'Apply to all', story and mission vehicles are spared.", function(v: string)
        if not not_mine(v) then
            L.menu_notice("Get out of your vehicle first")
            return
        end
        if IL.spare("vehs", v) then
            return
        end
        IL.select("vehs", v, false)
        neon[v] = nil
        IL.delete(v)
    end)
end

local function build_model_pages()
    L.page("insp_veh_model", "Spawn Vehicle", {
        on_open = function(page: any, _param: any)
            if #page:rows_list() > 0 then
                return
            end
            local list = IL.vehicle_list()
            if list == nil then
                page:info({ label = "Vehicle list not installed" })
                return
            end
            local used: { [number]: boolean } = {}
            for _, e in ipairs(list) do
                used[e.class] = true
            end
            for i, name in ipairs(IL.vehicle_classes()) do
                if used[i] then
                    page:submenu(name, "insp_veh_model_list", { param = i, on_alt = IL.alt("vehs") })
                end
            end
        end,
    })
    L.page("insp_veh_model_list", "Spawn Vehicle", {
        on_open = function(page: any, param: any)
            page:clear()
            local list = IL.vehicle_list()
            if list == nil or type(param) ~= "number" then
                page:info({ label = "Vehicle list not installed" })
                return
            end
            local cls = IL.vehicle_classes()[param]
            if cls ~= nil then
                page.title = cls
            end
            for i, e in ipairs(list) do
                if e.class == param then
                    page:action({
                        id = "v" .. tostring(i),
                        label = e.name,
                        help = e.model,
                        on_alt = IL.alt("vehs"),
                        on_select = function(_r: any)
                            swap_all(e.model, e.name)
                        end,
                    })
                end
            end
        end,
    })
end

function V.build(Lapi: any)
    L = Lapi
    build_list_page()
    build_options()
    build_model_pages()
end

-- neon underglow every tick (DRAW_LIGHT_WITH_RANGE under the car, vehicle.luau's way)
function V.tick(dt: number)
    tick_budget = CHUNK
    if next(neon) == nil then
        return
    end
    neon_t = (neon_t + dt * 0.25) % 1
    local n = 0
    for v, idx in pairs(neon) do
        n += 1
        if n > 24 or not IL.exists(v) then
            neon[v] = nil
        else
            local c = NEON[idx]
            local r, g, b
            if c == nil or c[2] == nil then
                r, g, b = hsv(neon_t)
            else
                r, g, b = c[2], c[3], c[4]
            end
            local x, y, z = L.coords(v)
            if x ~= nil then
                pcall(vise.native.call, "GRAPHICS::DRAW_LIGHT_WITH_RANGE", "v3,i32,i32,i32,f32,f32->", x, y, (z :: number) - 0.45, r, g, b, 4.0, 6.0)
            end
        end
    end
end

function V.unload()
    for v, _ in pairs(lit) do
        if IL.exists(v) then
            lights_mode(v, 1)
        end
    end
    table.clear(lit)
    table.clear(neon)
end

-- "Disable all mods": underglow off, headlights back to the game, both rows back to their defaults
function V.disable_all()
    table.clear(neon)
    for v, _ in pairs(lit) do
        if IL.exists(v) then
            lights_mode(v, 1)
        end
    end
    table.clear(lit)
    if R.neon ~= nil then
        R.neon.value = 1
    end
    if R.headlights ~= nil then
        R.headlights.value = 1
    end
end

return V
