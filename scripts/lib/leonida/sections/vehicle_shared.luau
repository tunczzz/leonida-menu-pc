-- Leonida Menu (PC) v0.7 - shared vehicle helpers for the vehicle sections (vehicle.luau = Vehicle Menu and
-- its driving / protection / extras pages, vehicle_spawn, vehicle_custom, the Inspector, hotkeys).
-- API: docs/sections_v07/vehicle_core.md section 1. Loading this module calls no native; every function is
-- for the script tick (main tick, a job or a timer). GTA VI 1.0.2.1 on VODKA + VISE 0.9.0.
--
-- Sources for natives and argument layouts (all MIT):
--   * letilav0/VISE docs/re-deep/vehicle-physics-controls, vehicle-paints-cosmetics, vehicles-driving-traffic
--     (rotation + velocity recipe, seats, driving tasks), luau-cookbook (VISE::_CREATE_VEHICLE, vise.memory,
--     VISE::_GET_TEXT_LABEL) and the VISE Menu trainer (repair_vehicle_full, apply_vehicle_godmode_flags,
--     refill, unlock_and_clear_hotwire, spawn flow).
--   * ACDevkit/Kerosene research/vehicles/NOTES.md and src/vehcustom.cpp (mod items: fit / remove / read a
--     slot, tracker items, nitrous part), data/vehicle_parts.txt (slot names, finish, chrome and gold items).
--   * Vehicle model table: the v0.7 menu's own (docs/v07/data/vehicle_models.json), in
--     sections/data/vehicle_models_core.luau, loaded on first use.
--
-- GTA VI 1.0.2.1 has no GTA V colour / livery / mod-index setters: a vehicle's look and parts are "mod items"
-- in named slots (slot hash = joaat of the slot name). Everything that changes a look fits mod items with
-- VEHICLE::_ADD_MOD_ITEM_TO_VEHICLE after taking the slot's current item off, and remembers the item it
-- replaced so "stock" / switching off puts it back.

local PADX = require("leonida/pad") -- controller reads with the helper fallback
local V = {}
local L: any = nil

V.ZERO_H = string.rep("\0", 16)
local ZERO_H = V.ZERO_H

function V.bind(l: any)
    if L == nil and l ~= nil then
        L = l
        V.L = l
    end
end

----------------------------------------------------------------------------- slot data

-- Mod slots: "HASH|group|English name;" (group: P performance, B body, W wheels, C paint, L lights,
-- I windows & interior, E police, T plates, A advanced). From Kerosene data/vehicle_parts.txt.
local SLOTS_TEXT = "1324C9DA|P|Engine;3A25339A|P|Brakes;03BC4FB4|P|Transmission;E6DE018F|P|Suspension;CF237743|P|Nitrous / Boost;FB1F80FF|P|Engine Tune;9C0E774C|P|Weight;473253EA|P|Drivetrain;DA2AA669|P|Induction;BA5DEDEE|P|Air Intakes;8A4A3454|P|Race Prep;46E7A30F|P|Pro Builds;235E97C9|P|Air Filter;3BE36A74|P|Camshafts;21637767|P|Cooling;895FE9CB|P|Cylinder Head;3850B474|P|Performance Exhaust;8A9ADBB6|P|Exhaust Manifold;53964537|P|Fuel System;6D5207FA|P|Ignition;845694EE|P|Intake Manifold;2B3E2378|P|Pistons;EFF9F698|P|Valves;975AC445|W|Rims;70CC453C|W|Wheel Size;011A656D|W|Wheel Size (Front);F58F0E57|W|Wheel Size (Rear);39D5E253|W|Rim Size;C603838C|W|Rim Size (Front);8CBB1281|W|Rim Size (Rear);AFF34718|W|Wheel Width;5B3D6626|W|Wheel Width (Front);3E67C803|W|Wheel Width (Rear);22102152|W|Camber;F75A745A|W|Camber (Front);96C92330|W|Camber (Rear);2709D15C|W|Track Width;45331854|W|Track Width (Front);7C20A488|W|Track Width (Rear);6132676B|W|Rim Offset;53C722E4|W|Rim Offset (Front);3DB98196|W|Rim Offset (Rear);8B99C9BC|W|Wheel Spacing;E2CC7268|W|Wheel Spacing (Front);79259AC6|W|Wheel Spacing (Rear);5DABD1FE|W|Ride Height (Front);D2BA6A19|W|Ride Height (Rear);90C4FF07|W|Tires;113E14BB|W|Tires (Rear);17937B6A|W|Tire Sidewall;892F1B11|W|Tire Tread;40665BB5|W|Tire Grip;BCBDA116|W|Tire Removal;1E262ED5|W|Tire Lettering;07BE9004|W|Center Caps;9A861297|W|Rim Cap Stickers;607F6345|W|Rim Livery;E3BFB1AC|W|Rim Colorway;9377C44B|W|Factory Rims;69916BD7|W|Rim Paint Type;814A6407|W|Brake Discs;E2F7859B|W|Calipers;DDB76582|W|Caliper Stickers;EC1EC086|W|Caliper Angle (Front);13A1A102|W|Caliper Angle (Rear);7280F71F|W|Brake Sets;FDB508CB|C|Primary Paint;96853611|C|Secondary Paint;5A3D8325|C|Pearlescent / Third Paint;E2A9482F|C|Fourth Paint;CA4430C4|C|Fifth Paint;6111A819|C|Primary Premix;0EE0D415|C|Secondary Premix;AF7C31EC|C|Third Premix;6B7CD98D|C|Fourth Premix;FCC27E2B|C|Fifth Premix;45080836|C|Factory Paint;1B060A0C|C|Paint Type;805D8F10|C|Livery / Wrap;46268FEE|C|Livery Layer 2;D2D6ADDC|C|Trim;CA4AD6F8|C|Stickers;22C10B34|C|Sticker;FA976E8F|C|Partner Tags;316CE5E1|C|Boat Name;1A98695D|C|Boat Number;CBA0B672|C|Boat Number Removal;578DE5E6|C|Sign Colour;0DE015EA|C|Emergency Number;D73595A6|C|Flight Number;2F888063|C|Taxi Number;9DC13F7C|C|Train Number;62193769|C|Bus Route Signs;87367F06|C|Dealer Window Banner;6C5A65DF|C|Dealer Price Sticker;0E13A5CB|C|Dealer Window Sticker;A8729566|C|Headlight Stickers;39352203|C|Outboard Stickers;7FB0F9CC|C|Train Route Signs;655AFDAE|C|Truck Back Stickers;573F2FF0|C|Warning Stickers;5D86BFB4|C|L Plate;B341236F|C|Side Window Stickers;AE6293FD|C|Windscreen Stickers;574AC2CD|C|Rear Window Stickers;6AE72F96|C|Sun Strip;9128A436|C|Rear Window Decal (Pickup);12E67559|C|Rear Window Decal (Small);9D8534A4|C|Rear Window Decal (Medium);90F3C780|C|Rear Window Decal (Large);24976C6B|C|Rear Window Decal (Full);129C95B7|C|Bike Colorway;F7BA2819|C|Bike Engine Colorway;A111027A|C|Bike Exhaust Colorway;19B52CA7|C|Bike Trim Colorway;EE4632B2|C|Boat Paint Layout;32E44EFB|C|Aero Cover Stickers;2B768E01|C|Badge Stickers;97B2584C|C|Spoiler Stickers;D1588A4A|C|Sticker Pack;659DA09B|B|Hood;B55E9119|B|Trunk;E7A4B1F5|B|Front Bumper;8D48FD33|B|Rear Bumper;A0E3AB7F|B|Side Skirts;8CB81681|B|Spoiler;EF9F3DC2|B|Fenders;BC96A7E5|B|Roof;87C4912B|B|Doors;F6A0EA1C|B|Aero;EE6777A4|B|Aerials;7057084C|B|Bull Bars;661831AD|B|Snorkel;8D608FF1|B|Towing;1C9DD6FE|B|Truck Bed;D450D996|B|Cargo;6A3DB192|B|Curb Feelers;3F7F3587|B|Badges;A49E0F7D|B|Plaques;80116E55|B|Exhaust;2A1B3FE0|B|Exhaust Flames;232D2B5F|B|Exterior Props;63E56DDF|B|Bodywork;A657751C|B|Chassis;11AF89BA|B|Styling;BF7DCC43|B|Windows;E03DFE17|B|Factory Suspension;5A6D7716|B|Factory Truck Bed;1E614435|L|Headlights;439FDDAC|L|Rim Lights;253270AB|L|Roof Lights;4149E54F|L|Bed Lights;1EAD7C99|L|Headlight Tint;95786AEB|L|Tail Light Tint;A3F3538A|L|Searchlight;75139CD6|I|Window Tint (Front);1466F110|I|Windscreen Tint;312AAB15|I|Window Tint (Rear);40C38113|I|Rear Windscreen Tint;8148C386|I|Window Tint Layout;A008B82C|I|Window Tint 1;8ECA95B0|I|Window Tint 2;A6C3459D|I|Window Tint 3;8FA5BFC6|I|Factory Window Tint;216993EA|I|Interior;F977AF0D|I|Seats;74D5E091|I|Steering Wheel;6EFC5677|I|Steering Wheel Stickers;4C41A65E|I|Steering Rack;172FEB5A|I|Speakers;6E24E5B7|I|Radio;AC89920D|I|Interior Props;FC3062EC|I|Door Props;3C382D35|I|Engine Bay Colorway;FB653F49|I|Engine Bay Layout;7E462AEC|I|Interior Colorway;3957BE3F|I|Interior Layout;8C570222|E|Tracker;290F4879|E|Sirens;89FF4ACF|E|Interior Sirens;3DF45510|E|Light Bar;6BB95519|E|Siren Sound;A622A940|T|Plate Text;5F2AC772|T|Plate Style;DCCA0177|A|Animscript Boat Radar;6DA00764|A|Animscript Boat Wind;EEBEF1A2|A|Damage Scale;18824E6B|A|Dirt;3BA81545|A|Flag;3BE4D2CC|A|Rental;F634926D|A|Spec Level;C120C701|A|Taxi Ads Anim;C6475E18|A|Taxi Ads Disable Slots;D71712C2|A|Taxi Ads Static;75939B79|A|Wear;5F826643|A|Wear Lock"

V.SLOT = {
    tracker = 0x8C570222,
    boost = 0xCF237743,
    paint1 = 0xFDB508CB,
    paint2 = 0x96853611,
    paint2b = 0x32A87BF6,
    paint3 = 0x5A3D8325,
    paint_type = 0x1B060A0C,
    tint_rear = 0x95786AEB,
    tint_front = 0x1EAD7C99,
    rims = 0x975AC445,
    rim_paint_type = 0x69916BD7,
    engine = 0x1324C9DA,
    brakes = 0x3A25339A,
    gearbox = 0x03BC4FB4,
    suspension = 0xE6DE018F,
    induction = 0xDA2AA669,
    wrap = 0x805D8F10,
    wrap2 = 0x46268FEE,
    trim = 0xD2D6ADDC,
    plate_text = 0xA622A940,
    plate_style = 0x5F2AC772,
}
local SLOT = V.SLOT

-- Performance slots for Max performance / max out (Kerosene's Full Upgrade set).
V.PERF_SLOTS = {
    0x1324C9DA, 0x3A25339A, 0x03BC4FB4, 0xE6DE018F, 0xDA2AA669, 0xCF237743, 0xFB1F80FF, 0xBA5DEDEE,
    0x235E97C9, 0x3BE36A74, 0x21637767, 0x895FE9CB, 0x3850B474, 0x8A9ADBB6, 0x53964537, 0x6D5207FA,
    0x845694EE, 0x2B3E2378, 0xEFF9F698,
}

-- Tracker parts (Kerosene NOTES "trackers"; the fifth is VISE's).
V.TRACKER_ITEMS = { 0x8BC8BE8D, 0x3A402C7E, 0xBCD8A25F, 0x6CFDDD3E, 0x2147F71C }
V.NITROUS_BASIC = 0x587B20F4

-- Factory presets that take the car's body off (Kerosene src/vehpresets.cpp). Never picked or listed.
local BODYLESS_PRESETS: { [number]: boolean } = { [0x526BC3A0] = true, [0x6459677B] = true, [0x691E2C3B] = true }

-- Paint finishes by part name (Kerosene data/vehicle_parts.txt): Gloss / Metallic / Matte / Satin /
-- Matte metallic / Satin metallic / Chrome.
V.FINISH_ITEMS = {
    { 0x11B191F9, 0x7B31961F },
    { 0x1859188F },
    { 0xC3771857 },
    { 0x10A365C5 },
    { 0x902033B9, 0xE9E1B33A },
    { 0x1D81117E, 0xDAD98E49 },
    { 0x09BDA423, 0x1DF2DCD4, 0x2FE185A4, 0x5E3342E9, 0x74CAE11C, 0x81C0C69B, 0xADCBF604, 0xC8EA6E76,
        0xCD31F242, 0xD6911BC0, 0xDC67ECA1, 0xE2E698C7 },
}

-- Parts named "Chrome" / "Satin Chrome" and "... Gold" in Kerosene data/vehicle_parts.txt (paint types, trims,
-- rim finishes): Max out look "Chrome (shop)", "Chrome wrap" and "Gold wrap" fit the ones the car accepts.
local CHROME_ITEMS: { [number]: boolean } = {}
for _, h in ipairs({
    0x09BDA423, 0x1DF2DCD4, 0x26F620F5, 0x2FE185A4, 0x452B4FE1, 0x5E3342E9, 0x74CAE11C, 0x81C0C69B, 0xADCBF604,
    0xB58DF36F, 0xC8EA6E76, 0xCD31F242, 0xD6911BC0, 0xDC67ECA1, 0xE2E698C7,
}) do
    CHROME_ITEMS[h] = true
end
local GOLD_ITEMS: { [number]: boolean } = {}
for h in string.gmatch("0A64B598 17E9F336 1942E8B0 24E91310 29E7048E 2AF7D59A 347C8754 34D5058F 3C40B9E6 41C285A3 "
    .. "47F4BE5D 4F740F04 55F4CE8D 57FB89BC 5C685327 5CB94071 5F90558D 5FF19E6B 62D84715 64110997 665C1F01 "
    .. "6CB701FA 70084C5C 78615484 79BBBE9E 79CB9558 7A024C34 7CF89751 7DA1FD65 7DCC0E78 85F618CD 8C07909B "
    .. "8E4CA1BE 9002BEA2 9067FB6E 915A5070 91DAA2FF 9B2DC5D3 9F1644AE A0E238FB A1B65BC9 A6CFB4EF A8467D9F "
    .. "AB153B59 B53009EC B8B21B4A BAC07509 BD25F5FD BDC7599A C2882353 C2A2E223 C31B57BE C455CD88 C67E5E40 "
    .. "C9FF1705 CDAF1CAB CEBC46D2 CF1B53FD E0F5B621 E7F84D34 EC526709 EF250446 F07D6F7B F1495336 F2473C9D "
    .. "F6421175 F81E05F2 F9A0CBD1 FCF41D79 FE250B1D", "%x+") do
    local n = tonumber(h, 16)
    if n ~= nil then
        GOLD_ITEMS[n] = true
    end
end

V.slot_info = {} :: { [number]: { g: string, name: string } }
V.slot_order = {} :: { number }
for entry in string.gmatch(SLOTS_TEXT, "[^;]+") do
    local h, g, name = string.match(entry, "^(%x+)|(%a)|(.+)$")
    local n = h and tonumber(h, 16)
    if n ~= nil and g ~= nil and name ~= nil then
        V.slot_info[n] = { g = g, name = name }
        table.insert(V.slot_order, n)
    end
end

-- Slots the Stance page owns (filled by vehicle.luau), the numeric wheel / ride-height steps and the slots
-- "All parts" / max out leave alone (tyre removal, caliper angles, factory slots, attachments).
V.STANCE_SLOT_SET = {} :: { [number]: boolean }
V.NUMERIC_SLOTS = {} :: { [number]: boolean }
for _, h in ipairs({
    0x70CC453C, 0x011A656D, 0xF58F0E57, 0x39D5E253, 0xC603838C, 0x8CBB1281, 0xAFF34718, 0x5B3D6626, 0x3E67C803,
    0x22102152, 0xF75A745A, 0x96C92330, 0x2709D15C, 0x45331854, 0x7C20A488, 0x6132676B, 0x53C722E4, 0x3DB98196,
    0x8B99C9BC, 0xE2CC7268, 0x79259AC6, 0x5DABD1FE, 0xD2BA6A19,
}) do
    V.NUMERIC_SLOTS[h] = true
end
V.KEEP_SLOTS = table.clone(V.NUMERIC_SLOTS)
for _, h in ipairs({
    0xBCBDA116, 0xEC1EC086, 0x13A1A102, 0x9377C44B, 0xE03DFE17, 0x5A6D7716, 0x8FA5BFC6, 0x232D2B5F, 0xAC89920D,
    0xFC3062EC, 0xD450D996, 0x8D608FF1, 0xA3F3538A,
}) do
    V.KEEP_SLOTS[h] = true
end

----------------------------------------------------------------------------- small helpers

function V.joaat(s: string): number
    local ok, h = pcall(vise.joaat, s)
    if ok and type(h) == "number" then
        return h
    end
    return 0
end

function V.hex(n: any): string
    if type(n) ~= "number" then
        return tostring(n)
    end
    return string.format("%08x", n % 4294967296)
end
local hex = V.hex

function V.same_model(a: any, b: any): boolean
    return type(a) == "string" and type(b) == "string" and string.lower(a) == string.lower(b)
end

function V.pad_down(b: string): boolean
    local ok, v = pcall(PADX.is_down, b)
    return ok and v == true
end

function V.pad_pressed(b: string): boolean
    local ok, v = pcall(PADX.just_pressed, b)
    return ok and v == true
end

function V.key_down(k: string): boolean
    local ok, d = pcall(vise.input.is_down, k)
    return ok and d == true
end

function V.key_pressed(k: string): boolean
    local ok, d = pcall(vise.input.just_pressed, k)
    return ok and d == true
end

function V.pad_axis(a: string): number
    local ok, v = pcall(PADX.axis, a)
    if ok and type(v) == "number" and v == v then
        return v
    end
    return 0
end

-- A plain number (not NaN / inf / absurd): never feed a bad read back into the physics.
function V.sane(n: any): boolean
    return type(n) == "number" and n == n and n > -1e6 and n < 1e6
end
local sane = V.sane

-- True when the player sits in the driver seat of v (once per tick). A failed read counts as the driver so
-- the driving rows keep working if the native ever misbehaves.
local drv_t = -1
local drv_veh: string? = nil
local drv_yes = false
function V.is_driver(v: string): boolean
    local t = L.time()
    if t == drv_t and v == drv_veh then
        return drv_yes
    end
    drv_t, drv_veh = t, v
    local ok, p = pcall(vise.native.call, "VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", v, -1)
    if not ok or type(p) ~= "string" then
        drv_yes = true
    elseif p == L.ped() then
        drv_yes = true
    elseif L.handle_ok(p) and p ~= ZERO_H then
        local okp, yes = pcall(vise.native.call, "PED::IS_PED_A_PLAYER", "h->b", p)
        drv_yes = okp and yes == true
    else
        drv_yes = false
    end
    return drv_yes
end

function V.model_of(v: string): string?
    local ok, m = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", v)
    if ok and type(m) == "string" then
        return m
    end
    return nil
end

-- Helicopters and planes (cached per vehicle handle).
local aircraft_cache: { [string]: boolean } = {}
local aircraft_count = 0
function V.model_is_aircraft(model: string): boolean
    local okh, heli = pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_HELI", "u64->b", model)
    local okp, plane = pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_PLANE", "u64->b", model)
    return (okh and heli == true) or (okp and plane == true)
end
function V.model_is_plane(model: string): boolean
    local okp, plane = pcall(vise.native.call, "VEHICLE::IS_THIS_MODEL_A_PLANE", "u64->b", model)
    return okp and plane == true
end
function V.is_aircraft(v: string): boolean
    local c = aircraft_cache[v]
    if c ~= nil then
        return c
    end
    local m = V.model_of(v)
    local yes = m ~= nil and V.model_is_aircraft(m)
    if aircraft_count >= 32 then
        aircraft_cache = {}
        aircraft_count = 0
    end
    aircraft_cache[v] = yes
    aircraft_count += 1
    return yes
end

-- Pad input for driving features: nothing while the menu is open (its buttons drive the menu) and
-- nothing for a passenger.
function V.drive_input(v: string?): (number, number, number)
    if L.is_open() or (v ~= nil and not V.is_driver(v)) then
        return 0, 0, 0
    end
    local lx = V.pad_axis("LX")
    if math.abs(lx) < 0.15 then
        lx = 0
    end
    local rt, lt = math.max(0, V.pad_axis("RT")), math.max(0, V.pad_axis("LT"))
    -- keyboard: A / D steer, W / S speed (the controller wins while it gives any input)
    if lx == 0 and rt == 0 and lt == 0 then
        lx = (if V.key_down("D") then 1 else 0) - (if V.key_down("A") then 1 else 0)
        rt = if V.key_down("W") then 1 else 0
        lt = if V.key_down("S") then 1 else 0
    end
    return lx, rt, lt
end

-- The vehicle the player is in, once per tick.
local veh_cache_t = -1
local veh_cache: string? = nil
function V.cur_veh(): string?
    local t = L.time()
    if t ~= veh_cache_t then
        veh_cache_t = t
        veh_cache = L.vehicle()
    end
    return veh_cache
end

function V.need_veh(): string?
    local v = L.vehicle()
    if v == nil then
        L.notify("Sit in a vehicle first")
    end
    return v
end

function V.last_veh(): string?
    local v = L.vehicle()
    if v ~= nil then
        return v
    end
    local ok, last = pcall(vise.native.call, "PLAYER::GET_PLAYERS_LAST_VEHICLE", "->h")
    if ok and type(last) == "string" and last ~= ZERO_H and L.exists(last) then
        return last
    end
    return nil
end

----------------------------------------------------------------------------- physics

function V.get_speed(v: string): number
    local ok, s = pcall(vise.native.call, "ENTITY::GET_ENTITY_SPEED", "h->f32", v)
    if ok and sane(s) then
        return s
    end
    return 0
end

function V.get_velocity(v: string): (number, number, number)
    -- 1.0.2.1: (entity, bone -1) -> world velocity (VISE Menu get_entity_root_velocity)
    local ok, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", v, -1)
    if ok and sane(x) and sane(y) and sane(z) then
        return x, y, z
    end
    return 0, 0, 0
end

function V.set_velocity(v: string, x: number, y: number, z: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VELOCITY", "h,v3->", v, x, y, z)
end

function V.set_gravity(v: string, on: boolean)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_GRAVITY", "h,b->", v, on)
end

function V.in_air(v: string): boolean
    local ok, r = pcall(vise.native.call, "ENTITY::IS_ENTITY_IN_AIR", "h->b", v)
    return ok and r == true
end

function V.on_all_wheels(v: string): boolean
    local ok, r = pcall(vise.native.call, "VEHICLE::IS_VEHICLE_ON_ALL_WHEELS", "h->b", v)
    return ok and r == true
end

function V.height_above_ground(v: string): number
    local ok, r = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEIGHT_ABOVE_GROUND", "h,b->f32", v, false)
    if ok and sane(r) then
        return r
    end
    return 0
end

function V.forward_speed(v: string, mps: number)
    -- 1.0.2.1 adds a third BOOL cell (VISE docs, vehicle_helpers.luau)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_FORWARD_SPEED", "h,f32,b->", v, mps, false)
end

function V.level_heading(v: string, heading: number)
    -- radians, rotation order 2; this zeroes the velocity, so callers set the velocity after it
    pcall(vise.native.call, "ENTITY::SET_ENTITY_ROTATION", "h,v3,i32,b->", v, 0, 0, heading, 2, false)
end

-- pitch, roll, heading in radians (VISE vehicles-driving-traffic §3: order 2, radians)
function V.get_rotation(v: string): (number, number, number)
    local ok, p, r, h = pcall(vise.native.call, "ENTITY::GET_ENTITY_ROTATION", "h,i32->v3", v, 2)
    if ok and sane(p) and sane(r) and sane(h) then
        return p, r, h
    end
    return 0, 0, L.heading(v) or 0
end

-- VISE recipe "tilt a moving car without losing speed": rotation first, then the saved velocity.
function V.set_rotation_keep_speed(v: string, pitch: number, roll: number, heading: number)
    local x, y, z = V.get_velocity(v)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_ROTATION", "h,v3,i32,b->", v, pitch, roll, heading, 2, false)
    V.set_velocity(v, x, y, z)
end

function V.flip_upright(v: string): boolean
    local ok, placed = pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,b,i32,b->b", v, true, 0, true)
    if ok and placed == true then
        return true
    end
    local h = L.heading(v) or 0
    V.level_heading(v, h)
    return false
end

function V.mission_entity(v: string)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", v, true, true)
end

function V.unlock_vehicle(v: string)
    -- VISE Menu unlock_and_clear_hotwire / Kerosene "Key cloner: SOLVED"
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOORS_LOCKED", "h,i32->", v, 1)
    pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_NEEDS_KEYS", "h,b->", v, false)
    pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_NEVER_UNLOCKS", "h,b->", v, false)
end

function V.engine_on(v: string)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", v, true, true, false)
end

function V.repair_full(v: string)
    -- VISE Menu repair_vehicle_full: health is 0..1 on 1.0.2.1
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_FIXED", "h->", v)
    for tyre = 0, 7 do
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_TYRE_FIXED", "h,i32->", v, tyre)
    end
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", v, 1.0)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_BODY_HEALTH", "h,f32->", v, 1.0)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_PETROL_TANK_HEALTH", "h,f32->", v, 1.0)
end

-- Body panels, doors and glass, keeping the engine state: 1.0.2.1 has no separate deformation or window
-- fix (both removed), so the full fix runs and the engine / tank health it reset is put back.
function V.repair_body(v: string)
    local oke, eh = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_ENGINE_HEALTH", "h->f32", v)
    local okt, th = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_PETROL_TANK_HEALTH", "h->f32", v)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_FIXED", "h->", v)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_BODY_HEALTH", "h,f32->", v, 1.0)
    if oke and sane(eh) then
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", v, math.clamp(eh, 0, 1))
    end
    if okt and sane(th) then
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_PETROL_TANK_HEALTH", "h,f32->", v, math.clamp(th, 0, 1))
    end
end

function V.wash(v: string)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DIRT_LEVEL", "h,f32->", v, 0.0)
    pcall(vise.native.call, "VEHICLE::_RESET_ALL_VEHICLE_DIRT", "h->", v)
end

function V.has_nitrous(v: string): boolean
    local ok, r = pcall(vise.native.call, "VEHICLE::_HAS_NITROUS", "h->b", v)
    return ok and r == true
end

-- "Boost now" and the "Vehicle boost" hotkey: +30 m/s forward.
function V.boost_now(v: string?): boolean
    local veh = v or L.vehicle()
    if veh == nil then
        return false
    end
    V.forward_speed(veh, V.get_speed(veh) + 30)
    return true
end

function V.kill_engine(v: string)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "h,f32->", v, 0.0)
end

function V.empty_fuel(v: string)
    pcall(vise.native.call, "VEHICLE::_SET_MIN_PETROL_LEVEL_FRACTION", "h,f32->", v, 0.0)
    pcall(vise.native.call, "VEHICLE::_SET_PETROL_LEVEL_FRACTION", "h,f32->", v, 0.0)
end

function V.burst_tyres(v: string)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_TYRES_CAN_BURST", "h,b->", v, true)
    for tyre = 0, 7 do
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_TYRE_BURST", "h,i32,b,f32->", v, tyre, true, 1000.0)
    end
end

function V.destroy_body(v: string)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_CAN_BE_VISIBLY_DAMAGED", "h,b->", v, true)
    pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_DEFORMATION_DISABLED", "h,b->", v, false)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_BODY_HEALTH", "h,f32->", v, 0.05)
    for w = 0, 7 do
        pcall(vise.native.call, "VEHICLE::SMASH_VEHICLE_WINDOW", "h,i32->", v, w)
    end
    for door = 0, 5 do
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", v, door, true, true)
    end
end

function V.explode(v: string)
    -- 1.0.2.1: (vehicle, unused, use last culprit, culprit entity) (VISE vehicle-physics-controls)
    pcall(vise.native.call, "VEHICLE::EXPLODE_VEHICLE", "h,b,b,h->", v, true, false, ZERO_H)
end

function V.set_alarm(v: string, on: boolean)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ALARM", "h,b->", v, on)
    if on then
        pcall(vise.native.call, "VEHICLE::START_VEHICLE_ALARM", "h->", v)
    else
        -- disarming alone leaves a sounding alarm going (graphics-script-tasks shard: "h,b->")
        pcall(vise.native.call, "VEHICLE::_STOP_VEHICLE_ALARM", "h,b->", v, false)
    end
end

function V.lock_doors(v: string, on: boolean)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DOORS_LOCKED", "h,i32->", v, if on then 2 else 1)
end

----------------------------------------------------------------------------- script arrays (vise.memory)

-- Natives such as PED::GET_PED_NEARBY_VEHICLES and VEHICLE::_GET_MOD_KIT_ITEMS write a pointer to a script
-- array into their out cell: u32 count at +0x08, u32 element size at +0x10, elements from +0x28 (VISE
-- vehicles-driving-traffic §8, world-time-density §6). The array is freed at the next wait: copy it at once.
function V.out_ptr(out: buffer): number
    return buffer.readu32(out, 4) * 4294967296 + buffer.readu32(out, 0)
end

-- `max` (default 4096) caps how many elements are copied: a longer array is cut, not refused, so a car with a
-- very large mod kit still gets its first `max` items instead of none.
function V.read_array(addr: number, handles: boolean, max: number?): { any }?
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
        L.log_once("veh_array_layout", string.format("vehicle: unexpected script array (count %d, size %d)", n, es))
        return nil
    end
    local cap = max or 4096
    if n > cap then
        L.log_once("veh_array_cut", string.format("vehicle: script array of %d items cut to %d", n, cap))
        n = cap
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

-- The car's factory presets without the bodyless ones (nil when the list cannot be read).
function V.presets_of(v: string): { number }?
    local out = buffer.create(16)
    local okp = pcall(vise.native.call, "VEHICLE::_GET_POSSIBLE_PRESETS_FOR_VEHICLE", "h,buf->", v, out)
    if not okp then
        return nil
    end
    local raw = V.read_array(V.out_ptr(out), false)
    if raw == nil then
        return nil
    end
    local list = {}
    for _, p in ipairs(raw) do
        if p ~= 0 and not BODYLESS_PRESETS[p] then
            table.insert(list, p)
        end
    end
    return list
end

-- Vehicles around the player (about 50-66 m, at most 32), refreshed at most every 0.5 s.
local near_t = -10
local near_list: { string } = {}
function V.nearby_vehicles(fresh: boolean?): { string }
    local t = L.time()
    if not fresh and t - near_t < 0.5 then
        return near_list
    end
    near_t = t
    near_list = {}
    local ped = L.ped()
    if ped == nil then
        return near_list
    end
    local out = buffer.create(16)
    local ok = pcall(vise.native.call, "PED::GET_PED_NEARBY_VEHICLES", "h,buf->", ped, out)
    if not ok then
        return near_list
    end
    local arr = V.read_array(V.out_ptr(out), true)
    if arr ~= nil then
        for _, h in ipairs(arr) do
            if h ~= ZERO_H and L.handle_ok(h) then
                table.insert(near_list, h)
                if #near_list >= 32 then
                    break
                end
            end
        end
    end
    return near_list
end

----------------------------------------------------------------------------- mod items

function V.slot_item(v: string, slot: number): number?
    -- nil: unknown (the native keeps its argument when it cannot answer: Kerosene vehcustom.cpp); 0: empty
    local ok, r = pcall(vise.native.call, "VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE", "h,u32->u32", v, slot)
    if not ok or type(r) ~= "number" or r == slot then
        return nil
    end
    if r == 0 or r == 0xFFFFFFFF then
        return 0
    end
    return r
end

function V.add_item(v: string, item: number)
    pcall(vise.native.call, "VEHICLE::_ADD_MOD_ITEM_TO_VEHICLE", "h,u32,b->", v, item, false)
end

function V.remove_item(v: string, item: number)
    pcall(vise.native.call, "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", v, item)
end

function V.item_installed(v: string, item: number): boolean
    local ok, r = pcall(vise.native.call, "VEHICLE::_IS_MOD_INSTALLED_ON_VEHICLE", "h,u32->b", v, item)
    return ok and r == true
end

-- item -> slot is game data that never changes, so every item is asked once (0 = the item has no slot).
-- Bounded: the cache starts over past 40000 items (the part catalogue has about 10,800).
local item_slot_cache: { [number]: number } = {}
local item_slot_count = 0

function V.item_slot(item: number): number?
    local c = item_slot_cache[item]
    if c ~= nil then
        return if c ~= 0 then c else nil
    end
    local ok, r = pcall(vise.native.call, "VEHICLE::_GET_VEHICLE_MOD_ITEM_SLOT", "u32->u32", item)
    if not ok then
        return nil
    end
    local s = if type(r) == "number" and r ~= 0 and r ~= 0xFFFFFFFF then r else 0
    if item_slot_count >= 40000 then
        item_slot_cache = {}
        item_slot_count = 0
    end
    item_slot_cache[item] = s
    item_slot_count += 1
    return if s ~= 0 then s else nil
end

local KIT_LOOKUPS = 400 -- native lookups a tick while parts are sorted into slots
local remember_off = false -- true inside V.with_memory_off (nothing may wait there)

----------------------------------------------------------------------------- kit source
-- Which parts can a car take? VEHICLE::_GET_MOD_KIT_ITEMS answers with kit entries that are not mod items
-- on 1.0.2.1 (live 2026-12-20: 42-44 entries a car, every one without a slot), so every list built from it
-- was empty ("Nothing for this vehicle"). The parts now come from three places, sorted into slots with
-- VEHICLE::_GET_VEHICLE_MOD_ITEM_SLOT, and a car's kit is the parts of the slots that car has
-- (VEHICLE::_GET_MOD_SLOTS_FOR_VEHICLE):
--   1. the part catalogue the menu ships (data/plates_parts.luau, about 10,800 named parts);
--   2. the parts fitted on the car itself and on the cars around it (VEHICLE::_GET_MOD_ITEMS_ON_VEHICLE):
--      paints, rims, engine parts ... have no catalogue name, so they are learned from real cars;
--   3. the parts learned in earlier sessions (kept under "vehParts", at most PARTS_KEPT).
-- A part of the right slot that a certain car refuses simply does not fit ("Nothing for this vehicle").
local PARTS = {
    idx = nil :: string?, -- the catalogue's record string (10 characters a part)
    tried = false,
    n = 0,
    i = 0,
    done = false,
    by_slot = {} :: { [number]: { number } },
    has = {} :: { [number]: boolean }, -- sorted into by_slot
    queued = {} :: { [number]: boolean },
    queue = {} :: { number }, -- learned parts waiting for their slot lookup
    qi = 1,
    in_cat = {} :: { [number]: boolean },
    kept = {} :: { number }, -- learned parts that are not in the catalogue (saved)
    kept_set = {} :: { [number]: boolean },
    loaded = false,
    dirty = false,
}
local PARTS_KEPT = 4000
local PARTS_B64: { [number]: number } = {}
do
    local abc = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz+/"
    for i = 1, #abc do
        PARTS_B64[string.byte(abc, i)] = i - 1
    end
end

local function parts_hash(idx: string, at: number): number
    local a, b, c, d, e, f = string.byte(idx, at, at + 5)
    local t = PARTS_B64
    return ((((t[a or 48] * 64 + t[b or 48]) * 64 + t[c or 48]) * 64 + t[d or 48]) * 64 + t[e or 48]) * 64 + t[f or 48]
end

-- Sorts one part into its slot. True when that cost a native call (the slot was not known yet).
local function parts_add(item: number): boolean
    if PARTS.has[item] then
        return false
    end
    local fresh = item_slot_cache[item] == nil
    local s = V.item_slot(item)
    if s ~= nil then
        PARTS.has[item] = true
        local list = PARTS.by_slot[s]
        if list == nil then
            list = {}
            PARTS.by_slot[s] = list
        end
        table.insert(list, item)
    end
    return fresh
end

-- Goes on with sorting the learned parts and the catalogue: at most `budget` native calls and 1500 parts a
-- call, so one tick never pays for all of it. True once everything is sorted.
local function parts_step(budget: number): boolean
    if not PARTS.loaded then
        PARTS.loaded = true
        local saved = L.store_get("vehParts")
        if type(saved) == "table" then
            for _, it in ipairs(saved) do
                if type(it) == "number" and not PARTS.kept_set[it] and #PARTS.kept < PARTS_KEPT then
                    PARTS.kept_set[it] = true
                    table.insert(PARTS.kept, it)
                    if not PARTS.queued[it] then
                        PARTS.queued[it] = true
                        table.insert(PARTS.queue, it)
                    end
                end
            end
        end
    end
    local steps = 0
    while PARTS.qi <= #PARTS.queue and budget > 0 and steps < 1500 do
        if parts_add(PARTS.queue[PARTS.qi]) then
            budget -= 1
        end
        PARTS.qi += 1
        steps += 1
    end
    if PARTS.qi <= #PARTS.queue then
        return false
    end
    if not PARTS.done then
        if PARTS.idx == nil then
            if PARTS.tried then
                PARTS.done = true
                return true
            end
            PARTS.tried = true
            local ok, d = pcall(require, "leonida/sections/data/plates_parts")
            if ok and type(d) == "table" and type(d.idx) == "string" then
                PARTS.idx = d.idx
                PARTS.n = #d.idx // 10
            else
                L.log("vehicle: part catalogue not loaded (data/plates_parts.luau): " .. L.err_text(d))
                PARTS.done = true
                return true
            end
        end
        local idx = PARTS.idx :: string
        while PARTS.i < PARTS.n and budget > 0 and steps < 1500 do
            local item = parts_hash(idx, PARTS.i * 10 + 1)
            PARTS.in_cat[item] = true
            if parts_add(item) then
                budget -= 1
            end
            PARTS.i += 1
            steps += 1
        end
        if PARTS.i >= PARTS.n then
            PARTS.done = true
            L.log(string.format("vehicle: part catalogue sorted (%d parts)", PARTS.n))
        end
    end
    return PARTS.done and PARTS.qi > #PARTS.queue
end

-- The parts fitted on a car go to the learned parts (those the catalogue does not have are kept for later
-- sessions once the catalogue is sorted).
function V.learn_parts(v: string)
    local out = buffer.create(16)
    local ok = pcall(vise.native.call, "VEHICLE::_GET_MOD_ITEMS_ON_VEHICLE", "h,buf->", v, out)
    if not ok then
        return
    end
    local items = V.read_array(V.out_ptr(out), false, 512)
    if items == nil then
        return
    end
    for _, it in ipairs(items) do
        if it ~= 0 and not PARTS.has[it] and not PARTS.queued[it] then
            PARTS.queued[it] = true
            table.insert(PARTS.queue, it)
        end
        if PARTS.done and it ~= 0 and not PARTS.in_cat[it] and not PARTS.kept_set[it] and #PARTS.kept < PARTS_KEPT then
            PARTS.kept_set[it] = true
            table.insert(PARTS.kept, it)
            PARTS.dirty = true
        end
    end
end

-- The slots a car has (nil when the game does not say).
local function vehicle_slots(v: string): { number }?
    local out = buffer.create(16)
    local ok = pcall(vise.native.call, "VEHICLE::_GET_MOD_SLOTS_FOR_VEHICLE", "h,buf->", v, out)
    if not ok then
        return nil
    end
    local list = V.read_array(V.out_ptr(out), false, 4096)
    if list == nil or #list == 0 then
        return nil
    end
    return list
end

-- The parts a car can take, by slot (fresh tables: the caller may keep and sort them). nil, "pending" while
-- the parts are still being sorted on the main tick (a job waits instead); nil, "failed" without a car.
function V.kit_slots(v: string): ({ [number]: { number } }?, string?)
    if not L.exists(v) then
        return nil, "failed"
    end
    local job = L.can_wait() and not remember_off
    V.learn_parts(v)
    if job then
        local n = 0
        for _, other in ipairs(V.nearby_vehicles(true)) do
            if other ~= v then
                V.learn_parts(other)
                n += 1
                if n >= 12 then
                    break
                end
            end
        end
    end
    while not parts_step(KIT_LOOKUPS) do
        if not job then
            return nil, "pending"
        end
        L.wait(0)
    end
    if PARTS.dirty then
        PARTS.dirty = false
        L.store_set("vehParts", PARTS.kept)
    end
    local slots: { [number]: { number } } = {}
    local vs = vehicle_slots(v)
    if vs ~= nil then
        for _, s in ipairs(vs) do
            local list = PARTS.by_slot[s]
            if list ~= nil and slots[s] == nil then
                slots[s] = table.clone(list)
            end
        end
    else
        for s, list in pairs(PARTS.by_slot) do
            slots[s] = table.clone(list)
        end
    end
    return slots, nil
end

-- Sorts the catalogue in the background a few seconds after the menu starts (100 lookups a tick), so the
-- first Paint / Customize page does not have to wait for it.
function V.warm_parts()
    L.run("veh_parts", function()
        L.wait(6000)
        while not parts_step(100) do
            L.wait(0)
        end
    end)
end

-- The item a slot had before the menu first changed it, per vehicle (last 8 vehicles).
V.originals = {} :: { [string]: { [number]: number } }
local originals_order: { string } = {}

function V.remember(v: string, slot: number, cur: number?)
    if remember_off then
        return
    end
    local o = V.originals[v]
    if o == nil then
        o = {}
        V.originals[v] = o
        table.insert(originals_order, v)
        if #originals_order > 8 then
            V.originals[table.remove(originals_order, 1)] = nil
        end
    end
    if o[slot] == nil then
        o[slot] = cur or 0
    end
end

-- Runs fn without remembering originals (somebody else's car: up to 32 strangers' cars must not push your
-- own car's stock parts out of the 8-car memory).
function V.with_memory_off(fn: () -> ()): boolean
    remember_off = true
    local ok = pcall(fn)
    remember_off = false
    return ok
end

-- Puts `item` in `slot` the way the mod shop does: what is there off first, then the new one on
-- (Kerosene vehcustom.cpp put()). item 0 empties the slot. Returns the item that was there.
V.FACTORY_PAINT = 0x45080836 -- slot "Factory Paint": the game shop's named colours

function V.set_slot(v: string, slot: number, item: number, keep_original: boolean?): number?
    if slot == V.FACTORY_PAINT and item ~= 0 then
        -- A factory paint is a set: the game turns it into the car's three paint items and the slot itself
        -- stays empty, and it only takes when the paints the car has are off first (live 2026-12-20).
        for _, ps in ipairs({ SLOT.paint1, SLOT.paint2, SLOT.paint3 }) do
            local was = V.slot_item(v, ps)
            if keep_original ~= false then
                V.remember(v, ps, was)
            end
            if was ~= nil and was ~= 0 then
                V.remove_item(v, was)
            end
        end
        V.add_item(v, item)
        return 0
    end
    local cur = V.slot_item(v, slot)
    if keep_original ~= false then
        V.remember(v, slot, cur)
    end
    if cur == item then
        return cur
    end
    if cur ~= nil and cur ~= 0 then
        V.remove_item(v, cur)
    end
    if item ~= 0 then
        V.add_item(v, item)
    end
    return cur
end

function V.restore_slot(v: string, slot: number)
    local o = V.originals[v]
    if o == nil or o[slot] == nil then
        return
    end
    V.set_slot(v, slot, o[slot], false)
    o[slot] = nil
end

function V.restore_slots(v: string, slots: { number })
    for _, slot in ipairs(slots) do
        V.restore_slot(v, slot)
    end
end

-- The vehicle's kit: every item it accepts, grouped by slot. Cached for the last 6 vehicles.
export type Kit = { slots: { [number]: { number } }, order: { number }, count: number }
local kits: { [string]: Kit } = {}
local kits_order: { string } = {}

-- Built from V.kit_slots (see "kit source"): nil, "pending" while the parts are still being sorted into
-- slots on the main tick (Max performance and All parts try again on the next tick); a job waits instead.
function V.kit_of(v: string, fresh: boolean?): (Kit?, string?)
    if not fresh and kits[v] ~= nil then
        return kits[v], nil
    end
    local slots, why = V.kit_slots(v)
    if slots == nil then
        return nil, why
    end
    local kit: Kit = { slots = slots, order = {}, count = 0 }
    for s, list in pairs(slots) do
        table.insert(kit.order, s)
        kit.count += #list
    end
    table.sort(kit.order)
    if kits[v] == nil then
        table.insert(kits_order, v)
        if #kits_order > 6 then
            kits[table.remove(kits_order, 1)] = nil
        end
    end
    kits[v] = kit
    return kit, nil
end

function V.forget_kit(v: string)
    kits[v] = nil
end

function V.slot_items(v: string, slot: number): { number }
    local kit = V.kit_of(v)
    if kit == nil then
        return {}
    end
    return kit.slots[slot] or {}
end

function V.slot_name(slot: number): string
    local i = V.slot_info[slot]
    if i ~= nil then
        return i.name
    end
    return "Slot " .. hex(slot)
end

-- The "best" part of a slot: the last one the kit lists (the game lists upgrades from stock up).
function V.best_item(v: string, slot: number): number?
    local items = V.slot_items(v, slot)
    return items[#items]
end

function V.remove_trackers(v: string): boolean
    local removed = false
    local cur = V.slot_item(v, SLOT.tracker)
    if cur ~= nil and cur ~= 0 then
        V.remove_item(v, cur)
        removed = true
    end
    for _, it in ipairs(V.TRACKER_ITEMS) do
        if V.item_installed(v, it) then
            V.remove_item(v, it)
            removed = true
        end
    end
    return removed
end

----------------------------------------------------------------------------- paints

function V.paint_rgb(item: number): (number?, number?, number?)
    local r, g, b = buffer.create(8), buffer.create(8), buffer.create(8)
    local ok, yes = pcall(vise.native.call, "VEHICLE::_GET_PURCHASABLE_PAINT_RGB", "u32,buf,buf,buf->b", item, r, g, b)
    if not ok or yes ~= true then
        return nil, nil, nil
    end
    return buffer.readi32(r, 0), buffer.readi32(g, 0), buffer.readi32(b, 0)
end

local function hue_of(r: number, g: number, b: number): number
    local mx, mn = math.max(r, g, b), math.min(r, g, b)
    if mx - mn < 18 then
        return -1 + mx / 255 -- greys first, dark to light
    end
    local d = mx - mn
    local h
    if mx == r then
        h = ((g - b) / d) % 6
    elseif mx == g then
        h = (b - r) / d + 2
    else
        h = (r - g) / d + 4
    end
    return h / 6
end

-- A vehicle's paints for a slot, sorted by hue (the PS5 "colour index" walks a colour table).
local palettes: { [string]: any } = {}
function V.palette(v: string, slot: number): { any }
    local per = palettes[v]
    if per == nil then
        per = {}
        palettes = { [v] = per } -- one vehicle at a time
    end
    if per[slot] ~= nil then
        return per[slot]
    end
    local kit = V.kit_of(v)
    if kit == nil then
        return {} -- not read yet (or no kit): nothing is cached, the next call tries again
    end
    local list = {}
    local job = L.can_wait() and not remember_off
    for i, item in ipairs(kit.slots[slot] or {}) do
        if i > 600 then
            break
        end
        if job and i % 150 == 0 then
            L.wait(0) -- one native per paint: spread a big palette over a few ticks
        end
        local r, g, b = V.paint_rgb(item)
        if r ~= nil and g ~= nil and b ~= nil then
            table.insert(list, { item = item, r = r, g = g, b = b, h = hue_of(r, g, b) })
        end
    end
    table.sort(list, function(a: any, c: any)
        return a.h < c.h
    end)
    per[slot] = list
    return list
end

function V.forget_palettes()
    palettes = {}
end

function V.apply_preset(v: string, preset: number)
    pcall(vise.native.call, "VEHICLE::_APPLY_VEHICLE_PRESET_BY_HASH", "h,u32->", v, preset)
    V.forget_kit(v)
    palettes = {}
end

function V.secondary_slot(v: string): number
    if #V.slot_items(v, SLOT.paint2) > 0 then
        return SLOT.paint2
    end
    return SLOT.paint2b
end

-- Colour index 0..140 -> a paint of this vehicle (spread over its palette).
function V.paint_index(v: string, idx: number): boolean
    local any = false
    for _, slot in ipairs({ SLOT.paint1, V.secondary_slot(v) }) do
        local pal = V.palette(v, slot)
        if #pal > 0 then
            local k = 1 + math.floor((idx / 140) * (#pal - 1) + 0.5)
            V.set_slot(v, slot, pal[math.clamp(k, 1, #pal)].item)
            any = true
        end
    end
    return any
end

-- Fits the first item of `set` the car accepts, in the slot that holds it. Returns true when one fitted.
local function fit_from_set(v: string, set: { [number]: boolean }, groups: string?, all: boolean?): boolean
    local kit = V.kit_of(v)
    if kit == nil then
        return false
    end
    local any = false
    for _, slot in ipairs(kit.order) do
        local info = V.slot_info[slot]
        if groups == nil or (info ~= nil and string.find(groups, info.g, 1, true) ~= nil) then
            for _, item in ipairs(kit.slots[slot]) do
                if set[item] then
                    V.set_slot(v, slot, item)
                    any = true
                    if not all then
                        return true
                    end
                    break
                end
            end
        end
    end
    return any
end

function V.apply_finish(v: string, idx: number): boolean
    local wanted = V.FINISH_ITEMS[idx]
    if wanted == nil then
        return false
    end
    local set = {}
    for _, h in ipairs(wanted) do
        set[h] = true
    end
    return fit_from_set(v, set, nil, false)
end

local function nearest_paint(v: string, slot: number, r: number, g: number, b: number): boolean
    local pal = V.palette(v, slot)
    local best, best_d = nil, math.huge
    for _, p in ipairs(pal) do
        local d = math.abs(p.r - r) + math.abs(p.g - g) + math.abs(p.b - b)
        if d < best_d then
            best, best_d = p, d
        end
    end
    if best ~= nil then
        V.set_slot(v, slot, best.item)
        return true
    end
    return false
end

-- Max out looks (Vehicle Menu "Max out look"): 1 Chrome paint, 2 Chrome (shop), 3 Chrome wrap, 4 Gold wrap.
function V.apply_look(v: string, look: number?)
    if look == 1 then
        -- chrome finish (if the car has one) and the brightest grey paint
        V.apply_finish(v, 7)
        nearest_paint(v, SLOT.paint1, 200, 200, 205)
    elseif look == 2 then
        -- the shop's chrome paint type only (chrome or satin chrome), the colour stays
        if not fit_from_set(v, CHROME_ITEMS, "C", false) then
            V.apply_finish(v, 7)
        end
    elseif look == 3 then
        -- chrome on every paint / trim / rim finish slot that sells it
        if not fit_from_set(v, CHROME_ITEMS, "CW", true) then
            V.apply_finish(v, 7)
        end
        nearest_paint(v, SLOT.paint1, 215, 215, 220)
    elseif look == 4 then
        -- gold parts (paints, trims, rims) the car accepts, else the paint nearest to gold
        local any = fit_from_set(v, GOLD_ITEMS, "CW", true)
        if not any then
            nearest_paint(v, SLOT.paint1, 212, 175, 55)
        end
    end
end

----------------------------------------------------------------------------- tuning

function V.is_look_slot(slot: number): boolean
    local i = V.slot_info[slot]
    if i == nil then
        return false
    end
    -- parts that change the look; paints, plates, police, trackers and the advanced slots stay
    return i.g == "B" or i.g == "W" or i.g == "L" or (i.g == "I" and string.find(i.name, "Tint", 1, true) == nil)
end

-- Performance parts at their best. Returns the items that were there.
function V.max_performance(v: string): { [number]: number }
    local were = {}
    for _, slot in ipairs(V.PERF_SLOTS) do
        local best = V.best_item(v, slot)
        if best ~= nil then
            were[slot] = V.set_slot(v, slot, best) or 0
        end
    end
    return were
end

-- Returns the slots it changed (so "All parts" off puts back only those).
function V.all_parts(v: string): { number }
    local changed = {}
    local kit = V.kit_of(v)
    if kit == nil then
        return changed
    end
    for _, slot in ipairs(kit.order) do
        if V.is_look_slot(slot) and not V.STANCE_SLOT_SET[slot] and not V.KEEP_SLOTS[slot] then
            local items = kit.slots[slot]
            if #items > 0 then
                V.set_slot(v, slot, items[#items])
                table.insert(changed, slot)
            end
        end
    end
    return changed
end

function V.max_out(v: string, look: number?)
    V.max_performance(v)
    V.all_parts(v)
    local rim = V.best_item(v, SLOT.rims)
    if rim ~= nil then
        V.set_slot(v, SLOT.rims, rim)
    end
    if look ~= nil then
        V.apply_look(v, look)
    end
    if not V.has_nitrous(v) then
        pcall(vise.native.call, "VEHICLE::_OVERRIDE_NITROUS_CAPACITY", "h,f32->", v, 100.0)
    end
    pcall(vise.native.call, "VEHICLE::_SET_NITROUS_LEVEL", "h,f32->", v, 1.0)
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_TYRES_CAN_BURST", "h,b->", v, false)
end

-- v0.7 "Spawn customized": the paint, wheel look and plate of a car (slot -> item), to put on another one.
function V.capture_look(v: string): { [number]: number }?
    local kit = V.kit_of(v)
    if kit == nil then
        return nil
    end
    local look = {}
    local n = 0
    for _, slot in ipairs(kit.order) do
        local info = V.slot_info[slot]
        if info ~= nil and (info.g == "C" or info.g == "T" or (info.g == "W" and not V.NUMERIC_SLOTS[slot]))
            and slot ~= SLOT.plate_text then
            local cur = V.slot_item(v, slot)
            if cur ~= nil and cur ~= 0 then
                look[slot] = cur
                n += 1
                if n >= 64 then
                    break
                end
            end
        end
    end
    return look
end

-- Fits the captured parts the other car accepts (same slot, item in its kit). Returns how many fitted.
function V.apply_look_parts(v: string, look: { [number]: number }): number
    local kit = V.kit_of(v)
    if kit == nil then
        return 0
    end
    local n = 0
    for slot, item in pairs(look) do
        local items = kit.slots[slot]
        if items ~= nil and table.find(items, item) ~= nil then
            V.set_slot(v, slot, item, false)
            n += 1
        end
    end
    return n
end

----------------------------------------------------------------------------- models

type Entry = { model: string, name: string, class: string }
local models_cache: any = nil

-- The v0.7 model table (327 models), loaded on first call.
function V.models(): any
    if models_cache ~= nil then
        return models_cache
    end
    local res: any = { list = {}, by_class = {}, classes = {}, by_model = {} }
    local ok, data = pcall(require, "leonida/sections/data/vehicle_models_core")
    if ok and type(data) == "table" and type(data.ROWS) == "string" and type(data.CLASSES) == "table" then
        for _, c in ipairs(data.CLASSES) do
            table.insert(res.classes, c)
            res.by_class[c] = {}
        end
        for row in string.gmatch(data.ROWS, "[^;\n]+") do
            local m, n, c = string.match(row, "^%s*([^|]+)|([^|]+)|(%d+)%s*$")
            if m ~= nil and n ~= nil and c ~= nil then
                local cls = data.CLASSES[(tonumber(c) or 0) + 1] or "Other"
                local e: Entry = { model = m, name = n, class = cls }
                table.insert(res.list, e)
                res.by_model[m] = e
                local lst = res.by_class[cls]
                if lst ~= nil then
                    table.insert(lst, e)
                end
            end
        end
    elseif L ~= nil then
        L.log_once("veh_models", "vehicle: model table not loaded: " .. tostring(data))
    end
    models_cache = res
    return res
end

-- Best entry for typed text: exact model, exact name, then a part of either.
function V.find_model(text: string): Entry?
    local q = string.lower((string.gsub(text, "^%s*(.-)%s*$", "%1")))
    if #q == 0 then
        return nil
    end
    local m = V.models()
    if m.by_model[q] ~= nil then
        return m.by_model[q]
    end
    for _, e in ipairs(m.list) do
        if string.lower(e.name) == q then
            return e
        end
    end
    for _, e in ipairs(m.list) do
        if string.find(e.model, q, 1, true) or string.find(string.lower(e.name), q, 1, true) then
            return e
        end
    end
    return nil
end

local key_names: { [string]: string }? = nil
function V.display_name(model: string): string
    local m = V.models()
    local e = m.by_model[string.lower(model)]
    if e ~= nil then
        return e.name
    end
    if string.match(model, "^0[xX]%x+$") then
        local kn: { [string]: string } = key_names or {}
        if key_names == nil then
            for _, en in ipairs(m.list) do
                local k = L.model_hash(en.model)
                if k ~= nil then
                    kn[string.lower(k)] = en.name
                end
            end
            key_names = kn
        end
        local n = kn[string.lower(model)]
        if n ~= nil then
            return n
        end
    end
    return model
end

----------------------------------------------------------------------------- spawning

V.spawn_rows = {} :: { [string]: any }
local OPT_DEFAULT: { [string]: boolean } = { inside = true, air = false, delete_prev = true, random = false, customized = false }

function V.opt(name: string): boolean
    local r = V.spawn_rows[name]
    if r ~= nil and L ~= nil then
        return L.get(r) == true
    end
    return OPT_DEFAULT[name] == true
end

V.max_out_look = nil :: (() -> number?)? -- set by vehicle.luau: the Vehicle Menu "Max out look" index

local spawn_busy_until = -1 -- a time, so a failed job cannot leave it set
local spawn_body: (string, string, any) -> (string?, string?)

-- Job: streams the model, asks the game to make it (VISE::_CREATE_VEHICLE gives no handle), finds the new
-- vehicle in the nearby list (cookbook "Putting a Vehicle in the World") and applies Spawn Options.
function V.spawn_vehicle(model: string, name: string?, extra: any?): (string?, string?)
    if not L.can_wait() then
        return nil, "Not possible right now"
    end
    if L.time() < spawn_busy_until then
        L.notify("Spawn queue busy: try again")
        return nil, "busy"
    end
    spawn_busy_until = L.time() + 20
    local ok, veh, why = pcall(spawn_body, model, name or V.display_name(model), extra or {})
    spawn_busy_until = -1
    if not ok then
        L.log("veh spawn FAILED: " .. L.err_text(veh))
        return nil, "failed"
    end
    return veh, why
end

spawn_body = function(model: string, name: string, extra: any): (string?, string?)
    local ped = L.ped()
    if ped == nil then
        L.notify("Not possible right now")
        return nil, "no player"
    end
    local okm, hash = L.request_model(model, 6000)
    if not okm then
        L.notify(hash)
        return nil, hash
    end
    local isveh_ok, isveh = pcall(vise.native.call, "STREAMING::IS_MODEL_A_VEHICLE", "u64->b", hash)
    if isveh_ok and isveh == false then
        L.notify("That object can't be spawned here")
        L.release_model(hash)
        return nil, "not a vehicle"
    end
    local cur = L.vehicle()
    local anchor = cur or ped
    local ax, ay, az = L.coords(anchor)
    local heading = L.heading(anchor) or 0
    if ax == nil then
        L.release_model(hash)
        return nil, "no position"
    end
    local options = extra.no_options ~= true
    -- v0.7 Spawn customized: the look of the car you are in goes onto the new one
    local look: { [number]: number }? = nil
    if options and cur ~= nil and V.opt("customized") then
        look = V.capture_look(cur)
        L.wait(0)
    end
    local dist = if cur ~= nil then 9 else 6
    local sx, sy, sz = ax - math.sin(heading) * dist, ay + math.cos(heading) * dist, az + 0.5
    if type(extra.coords) == "table" then
        sx, sy, sz = extra.coords[1] or sx, extra.coords[2] or sy, extra.coords[3] or sz
        heading = extra.coords[4] or heading
    end
    local aircraft = V.model_is_aircraft(hash)
    local airborne = options and aircraft and V.opt("air")
    local is_plane = airborne and V.model_is_plane(hash)
    -- an aircraft is made on the ground and lifted once found: 60-150 m up it would be outside the nearby
    -- list (and the search radius) and never found, so nobody would sit in it (vehicle_spawn does the same)
    pcall(vise.native.call, "STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", sx, sy, sz)
    local before = {}
    for _, h in ipairs(V.nearby_vehicles(true)) do
        before[h] = true
    end
    local taken = 0
    for _ = 1, 30 do
        local okc, r = pcall(vise.native.call, "VISE::_CREATE_VEHICLE", "u64,v3,f32->i32", hash, sx, sy, sz, heading)
        if not okc then
            L.log("veh spawn FAILED: " .. L.err_text(r))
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
        return nil, "busy"
    elseif taken ~= 1 then
        L.notify("That object can't be spawned here")
        L.release_model(hash)
        return nil, "refused"
    end
    -- find it: a vehicle of this model near the spot that was not there before
    local found: string? = nil
    local ticks = 0
    local radius = 15
    for _ = 1, 80 do
        L.wait(50)
        ticks += 1
        for _, h in ipairs(V.nearby_vehicles(true)) do
            if not before[h] then
                local mh = V.model_of(h)
                if mh ~= nil and V.same_model(mh, hash) then
                    local x, y = L.coords(h)
                    if x ~= nil and (x - sx) ^ 2 + (y - sy) ^ 2 < radius * radius then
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
        L.log("veh spawned " .. model .. ": not found nearby, options not applied")
        L.wait(2000)
        L.release_model(hash)
        return nil, "not found"
    end
    local veh = found
    V.mission_entity(veh)
    V.unlock_vehicle(veh)
    -- GTA VI fits a new vehicle's default parts over its first ticks (VISE Menu: wait 4 ticks)
    for _ = 1, 4 do
        L.wait(0)
    end
    if not L.exists(veh) then
        L.release_model(hash)
        return nil, "gone"
    end
    -- each heavy step gets its own tick (a resume has a 120,000-step budget)
    if type(extra.preset) == "number" then
        V.apply_preset(veh, extra.preset)
        L.wait(0)
    end
    if options and V.opt("random") and L.exists(veh) then
        local presets = V.presets_of(veh)
        if presets ~= nil and #presets > 0 then
            V.apply_preset(veh, presets[math.random(1, #presets)])
            L.wait(0)
        end
        if L.exists(veh) then
            local pal = V.palette(veh, SLOT.paint1)
            if #pal > 0 then
                V.set_slot(veh, SLOT.paint1, pal[math.random(1, #pal)].item, false)
            end
        end
        L.wait(0)
    end
    if options and V.opt("customized") and L.exists(veh) then
        if look ~= nil then
            V.kit_of(veh, true)
            L.wait(0)
            if L.exists(veh) then
                local n = V.apply_look_parts(veh, look)
                L.log(string.format("veh spawn customized: %d look parts copied", n))
            end
        else
            -- not in a car: nothing to copy, the car comes maxed out (v0.5b behaviour); the kit is read
            -- first because with_memory_off must not wait
            V.kit_of(veh)
            V.with_memory_off(function()
                V.max_out(veh, nil)
            end)
        end
        L.wait(0)
    end
    if not L.exists(veh) then
        L.release_model(hash)
        return nil, "gone"
    end
    -- airborne implies inside: an empty aircraft in the air just falls
    local inside = airborne or (if options then V.opt("inside") else extra.inside == true)
    if airborne then
        pcall(vise.native.call, "ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", veh, sx, sy,
            sz + (if is_plane then 150 else 60), false, false, false, 0.0)
    end
    if inside then
        pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", ped, veh, -1)
        V.engine_on(veh)
    end
    if airborne then
        L.wait(0)
        if L.exists(veh) then
            V.engine_on(veh)
            if is_plane then
                V.forward_speed(veh, 50)
            else
                pcall(vise.native.call, "VEHICLE::SET_HELI_BLADES_FULL_SPEED", "h->", veh)
            end
        end
    end
    if options and V.opt("delete_prev") then
        local now_in = L.vehicle()
        for _, old in ipairs(L.tracked("veh_spawn")) do
            if old ~= veh and old ~= now_in then
                L.delete(old)
                L.untrack(old)
            end
        end
    end
    L.track(veh, "veh_spawn", false)
    if type(extra.after) == "function" then
        local oka, err = pcall(extra.after, veh)
        if not oka then
            L.log("veh spawn after: " .. L.err_text(err))
        end
    end
    L.log(string.format("veh spawned %s in %d ticks, inside %d", model, ticks, if inside then 1 else 0))
    L.notify("Spawned " .. name)
    L.after(3000, function()
        L.release_model(hash)
    end)
    return veh, nil
end

function V.delete_last_spawned(): boolean
    local list = L.tracked("veh_spawn")
    local last = list[#list]
    if last == nil then
        L.notify("Nothing spawned yet")
        return false
    end
    -- never delete a car with the player in it: take the player out first (VISE vehicles-driving-traffic §7)
    local ped = L.ped()
    if ped ~= nil and L.vehicle() == last then
        pcall(vise.native.call, "TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", ped, false, false)
    end
    L.delete(last)
    L.untrack(last)
    L.notify("deleted")
    return true
end

----------------------------------------------------------------------------- rows other sections mirror

V.rows = {} :: { [string]: any }

return V
