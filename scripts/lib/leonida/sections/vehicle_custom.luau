-- Leonida Menu (PC) - section "vehicle_custom": the v0.7 vehicle look pages.
-- Pages: veh_paint (Paint), veh_paint_shop (Game shop paints), veh_customize (Customize),
-- veh_customize_list (Customize list), veh_plate (License plate). No Main Menu row: the vehicle
-- section links here (Vehicle Menu > Paint / Customize, Stance & wheels > Wheel design (Customize)).
-- GTA VI 1.0.2.1 on VODKA + VISE 0.9.0. Row table, natives and what is approximated:
-- docs/sections_v07/vehicle_custom.md.
--
-- 1.0.2.1 has no GTA V colour / livery / neon / xenon / tyre smoke / plate text setters (VISE
-- docs/re-deep/vehicle-paints-cosmetics-1.0.2.1.md: 58 setters confirmed absent). A vehicle's look is a
-- set of "mod items" in named slots. Everything here fits items with VEHICLE::_ADD_MOD_ITEM_TO_VEHICLE
-- after taking the slot's current item off (the mod shop's order, Kerosene src/vehcustom.cpp), remembers
-- the item it replaced (Stock / Reset look to stock put it back), and checks 0.6 s later that the item
-- took ("Nothing for this vehicle" when the car refused it).
--
-- Tables read from the v0.7 menu image (input/v07/LeonidaLoader_v0.7.elf, bytes only, menu va):
--   0x145f40  slot table: 122 x { u32 slot hash, u16 name, u8 group, u8 flags } -> Customize groups
--             (0 Wheels, 1 Bodywork, 2 Lights & Windows, 3 Cosmetics, 4 Performance, 5 Interior,
--             6 Extras, 7 License plate) and the PS5 slot names.
--   0x175fa0  headlight colours: 5 kits x 15 bulb items (Halogen ... Green)
--   0x1760d0  tyre sidewalls: 2 tyre brands x 22 items (white walls, lines, red lines, letters)
--   0x176180  9 items: tyre colours (6: Black, Dark red, Navy blue, Match paint 1-3) + tail bulbs (3)
--   0x1761b0  neons: front / sides / rear x 11 colours
--   0x175ec0  lens tint name suffixes (light_tint_front_ / light_tint_rear_ + suffix)
-- Item names: ACDevkit/Kerosene data/vehicle_parts.txt, packed into data/plates_parts.luau.
-- Plate designs and frames: docs/v07/data/plates.json, packed into data/plates_designs.luau.
-- Both are loaded the first time a page needs them, never at menu start.
--
-- Nothing here saves the game or writes save data. No natives in init.

local S = {}
local L: any = nil

----------------------------------------------------------------------------- data

-- PS5 slot table (menu va 0x145f40): "HASH|group|name;" in table order.
local SLOT_TABLE = "5FBD8E4D|0|Rims;85BE39BE|0|Tyres;CD3C05E8|0|Rear rims;CDAD26D9|0|Rear tyres;814A6407|0|Brakediscs;EE557CC2|0|Brakediscs rear;E2F7859B|0|Calipers;C98DBEA6|0|Calipers rear;BB36E0EE|0|Front rims;98B9B49A|0|Calipers front;975AC445|0|Wheels;F55A8915|0|Spare wheels;D418625E|1|Chassis;9BBFB64C|1|Body kit;80116E55|1|Exhaust;E7A4B1F5|1|Front bumper;FF4FB4A6|1|Roof attachments;8D48FD33|1|Rear bumper;659DA09B|1|Bonnet;8D608FF1|1|Towing;8CB81681|1|Spoiler;473DDC0C|1|Splitter;E646752C|1|Diffuser;5A4394AB|1|Skirt splitter;B32AEA33|1|Bumper front canards;A44B452A|1|Roof scoops;BC96A7E5|1|Roof;15C4CA9B|1|Left wing;32418394|1|Right wing;BA5DEDEE|1|Intakes;7057084C|1|Bullbars;DA2AA669|1|Induction;F7DF3BD4|1|Grill;47F5FA25|1|Sidesteps;93F5716C|1|Towhook;86795AFC|1|Truckbed accessories;1C9DD6FE|1|Truckbed;B55E9119|1|Boot;11E06EAD|1|Drag chute;170C3D78|1|Wing mirrors;731D1927|1|Skidplate;278DD8A3|1|Fuel tank;626A2997|1|Truckbed extras;F8B27977|1|Bike mudguard front;707A6C65|1|Roof accessories;5B2D3E8A|1|Bike handguards;F9CD9857|1|Sprocket;0B6BE600|1|Bike forks;A0E3AB7F|1|Skirts;487B1907|1|Bike mudguard rear;06DEF7CD|1|Bike windshield;F28477CE|1|Bike handlebars;9233BA5E|1|Aerial mounts;11480FE5|1|Bike sumpguard;F77D2A3E|1|Turret;EE6777A4|1|Aerials;983BA8FD|1|Bike rear extras;18729F39|1|Boot accessories;5405652C|1|Bumper rear accessories;D318B641|1|Doors rear;0796D948|1|Bonnet catches;7BD41E6F|1|Bike sissybar;6E5E9918|1|Roof extras;7570E9F7|1|Bodyshell;87C4912B|1|Doors;635872AA|1|Bullbar extras;075AE741|1|Main trim;EF9F3DC2|1|Wings;7029E21B|1|Bumper front accessories;3F347673|1|Toolbox left;A8C0C98E|1|Toolbox rear;139A5752|1|Sidestep left;F3A7176C|1|Sidestep rear;54376A3C|1|Bike fairing rear;00137DC6|1|Doors front;C62A212A|1|Arch covers;8D0CF489|1|Bonnet accessories;0AB3D718|1|Heli body;BE7EF588|1|Roof spoiler;253270AB|2|Lights roof;BF7DCC43|2|Windows;1E614435|2|Lights front;A3F3538A|2|Searchlight;3B15E7E2|2|Sirens roofbar1;805D8F10|3|Livery;2B768E01|3|Badges sticker;574AC2CD|3|Stickers windscreen rear;E9E16D84|3|Stickers bumper rear;B341236F|3|Stickers windows side;3F7F3587|3|Badges;22C10B34|3|Sticker;AE6293FD|3|Stickers windscreen front;166CA9CA|3|Stickers tailgate;8DEEC911|3|Livery truckbed ext;1324C9DA|4|Engine;E6DE018F|4|Suspension;D2BA6A19|4|Suspension rear;5DABD1FE|4|Suspension front;3A25339A|4|Brakes;03BC4FB4|4|Transmission;CF237743|4|Boost;BE7E6E4D|4|Engine boat;74D5E091|5|Steering;6E24E5B7|5|Radio;75705483|5|Interior rollcage;216993EA|5|Interior;D628C6AD|5|Interior accessories;F977AF0D|5|Seats;41842DC9|5|Interior extras;F225A922|6|Cargo;3E34681F|6|Horn;E3BFB1AC|0|Rim colour;9377C44B|0|Rim layout;69916BD7|0|Rim finish;A239AC32|7|Plate design;E6190438|7|Plate frame;EFB569F5|7|Plate position;18ACF659|7|Front plate;1B060A0C|3|Paint type;45080836|3|Respray;D2D6ADDC|3|Body trim;84FC20A8|2|Window tints"

-- Customize list params (veh_customize rows) -> slot table group
local GROUPS = {
    { "Wheels", "wheels", 0 },
    { "Bodywork", "bodywork", 1 },
    { "Lights & Windows", "lights & windows", 2 },
    { "Cosmetics", "cosmetics", 3 },
    { "Performance", "performance", 4 },
    { "Interior", "interior", 5 },
    { "Extras", "extras", 6 },
}

-- Item tables (menu image, see the header).
local HEAD_ITEMS = "4D3B95BE,056465F6,1C3A23D8,ACFAA807,330F127E,54132D00,9EECA83E,5272E097,9CCE7AFB,E507FE49,E9217720,B7EDBE6B,49275060,7E8BBC28,199B2C24,61C69E85,E5CDBEE9,386BC994,F07367D0,5E35A255,62813987,83317F40,4D881682,BC222935,78CEE3F7,FC54EF62,F8AD47D5,F8C0DD73,42A51CE2,19FAAC8C,3762CB7C,A08E90A2,4D158A02,59C886BD,1492985C,3DA870D0,74CA107E,F02428A8,AA305136,3DE436C2,F6F5E255,E7E43552,F1645433,2902BEC4,887C1697,3AC6DEB4,91B47B38,2AB3090D,9779FD10,C143F1C4,4BDA2D28,4F594A79,32C3D1AE,49FEB467,8B719EA8,25E5173C,4793577F,CD870076,CB3D6D76,CC872FC7,C80300A4,30BFC9C2,E4CDC77C,4BEB02C6,C5DCA8A3,ADC08DAD,4AA10758,E02D0EDE,A7083834,6584AA5F,3BA0422C,6C9A681C,D6C44783,FAF402CB,E3E9244D"
local SIDE_ITEMS = "8FA598F1,A1543C4E,ABF2518A,A97D4BBF,B7276713,42467D4F,D11B1AFA,DDF034A4,EC7ED1C1,7B67EF91,0A088CD4,2C9500D3,3E0AA3BE,A8D1795E,9B1BDDF3,8726B609,76DC1574,F2AB0CDC,5CE9E158,5DFDBAAB,CD6DE42D,D5E4261B,3DD7F2D8,2EB65495,212B397F,F3E67077,389BF9DD,CA429D28,D51032C3,E789D7B6,739AEFDA,01DC8C5F,0BF7A095,996D843B,AF13AF87,BDE04D20,CBAEE8BD,F2B536C9,002ED1BC,0AB966D1,186D0234,DC264A49,F80CDCCF,86C4805E"
local NINE_ITEMS = "0F52DB0C,FD9ABD13,7F900A41,A939B2B8,767B4D3C,84B5E9B1,BEFA6999,29B0A43A,A96455C9"
local NEON_ITEMS = "2A18A730,4B582EF5,C93E3450,AB153B59,EAB7C4E7,D5457B3F,FEBAD218,C2AE7761,43AB09B5,3526364F,785F13E4,469FDD01,7F011FA7,0E648F6F,7DA1FD65,677C080C,E811A2DF,C95F128B,0E175337,7DE955B9,924557AF,7EA2CFD7,6CA7E944,3FF528DF,81764A1E,A1B65BC9,ADF26B77,E33799D5,592E305F,D680A1A0,175266E7,2EC0E71F,36AB438A"

-- Option lists (spec_v07.json, veh_customize_list)
local TYRE_COLOUR_OPTS = { "Stock", "Black", "Dark red", "Navy blue", "Match paint 1", "Match paint 2", "Match paint 3" }
local SIDEWALL_OPTS = {
    "Stock", "Off", "White wall I", "White wall II", "White wall III", "White line I", "White line II", "White line III",
    "White line IV", "White line V", "White line VI", "White line VII", "White line VIII", "Red line I", "Red line II",
    "Red line III", "Red line IV", "Red line V", "Red line VI", "Red line VII", "Red line VIII", "White letters",
    "Red letters", "Yellow letters",
}
local SMOKE_OPTS = { "Off", "White", "Red", "Orange", "Gold", "Yellow", "Green", "Mint", "Cyan", "Blue", "Purple", "Hot pink" }
local SMOKE_RGB = {
    {}, { 1.0, 1.0, 1.0 }, { 1.0, 0.05, 0.05 }, { 1.0, 0.45, 0.0 }, { 1.0, 0.75, 0.1 }, { 1.0, 0.95, 0.0 },
    { 0.1, 0.9, 0.1 }, { 0.4, 1.0, 0.7 }, { 0.0, 0.9, 1.0 }, { 0.05, 0.25, 1.0 }, { 0.6, 0.1, 1.0 }, { 1.0, 0.1, 0.6 },
}
local HEAD_COLOUR_OPTS = {
    "Stock", "Halogen", "Warm halogen", "White halogen", "White LED", "Cool white LED", "Yellow", "Orange", "Gold",
    "Red", "Pink", "Purple", "Blue", "Cyan", "Mint", "Green",
}
local TINT_OPTS = {
    "Stock", "None", "Red", "Smoked 30%", "Smoked 50%", "Smoked 70%", "Smoked 90%", "Blue", "Cyan", "Green",
    "Orange", "Pink", "Purple", "Yellow", "Smoked 10%",
}
-- menu va 0x175ec0, in option order (index 2..15)
local TINT_SUFFIX = {
    "none", "red_01", "black_30", "black_50", "black_70", "black_90", "blue_01", "cyan_01", "green_01", "orange_01",
    "pink_01", "purple_01", "yellow_01", "black_10",
}
local TAIL_BULB_OPTS = { "Stock", "LED", "Halogen", "White halogen" }
local NEON_OPTS = { "Stock", "Off", "White", "Red", "Orange", "Gold", "Yellow", "Green", "Mint", "Cyan", "Blue", "Purple", "Hot pink" }

-- Paint finishes by part (Kerosene data/vehicle_parts.txt): Gloss / Metallic / Matte / Satin /
-- Matte metallic / Satin metallic / Chrome (the v0.5b PC table).
local FINISH_ITEMS = {
    { 0x11B191F9, 0x7B31961F },
    { 0x1859188F },
    { 0xC3771857 },
    { 0x10A365C5 },
    { 0x902033B9, 0xE9E1B33A },
    { 0x1D81117E, 0xDAD98E49 },
    { 0x09BDA423, 0x1DF2DCD4, 0x2FE185A4, 0x5E3342E9, 0x74CAE11C, 0x81C0C69B, 0xADCBF604, 0xC8EA6E76,
        0xCD31F242, 0xD6911BC0, 0xDC67ECA1, 0xE2E698C7 },
}

local SLOT = {
    paint1 = 0xFDB508CB,
    paint2 = 0x96853611,
    paint3 = 0x5A3D8325,
    paint2b = 0x32A87BF6,
    paint_type = 0x1B060A0C,
    respray = 0x45080836,
    trim = 0xD2D6ADDC,
    livery = 0x805D8F10,
    livery2 = 0x46268FEE,
    plate_design = 0xA239AC32, -- joaat("plate_front_rear")
    plate_frame = 0xE6190438,
    plate_position = 0xEFB569F5, -- joaat("plate_position")
    plate_front = 0x18ACF659, -- joaat("plate_front")
    tyres_wall = 0x17937B6A,
    lettering = 0x1E262ED5,
    tint_front = 0x1EAD7C99, -- joaat("light_tint_front")
    tint_rear = 0x95786AEB, -- joaat("light_tint_rear")
}

-- Game shop paint pages: param = PS5 slot index << 16 (spec veh_paint_shop) -> PC slots
local SHOP = {
    [0x770000] = { SLOT.paint_type },
    [0x780000] = { SLOT.respray, SLOT.paint1 },
    [0x540000] = { SLOT.livery, SLOT.livery2 },
    [0x790000] = { SLOT.trim },
}

local CORE_ASSET = 0xC27BFEA1 -- joaat("core"), always loaded
local SMOKE_FX = "veh_engine_smoke_plane" -- a core effect seen playing on 1.0.2.1 (world.luau's list)
local TWO32 = 4294967296

----------------------------------------------------------------------------- small helpers

local function hexlist(s: string): { number }
    local t = {}
    for h in string.gmatch(s, "%x+") do
        table.insert(t, tonumber(h, 16) :: number)
    end
    return t
end

local HEAD = hexlist(HEAD_ITEMS) -- 5 x 15
local SIDE = hexlist(SIDE_ITEMS) -- 2 x 22
local NINE = hexlist(NINE_ITEMS) -- 6 tyre colours + 3 tail bulbs
local NEON = hexlist(NEON_ITEMS) -- 3 x 11

type SlotInfo = { hash: number, group: number, name: string, order: number }
local slot_list: { SlotInfo } = {}
local slot_by_hash: { [number]: SlotInfo } = {}

local function parse_slots()
    for entry in string.gmatch(SLOT_TABLE, "[^;]+") do
        local h, g, name = string.match(entry, "^(%x+)|(%d)|(.+)$")
        local n = if h ~= nil then tonumber(h, 16) else nil
        if n ~= nil and g ~= nil and name ~= nil then
            local info: SlotInfo = { hash = n, group = tonumber(g) :: number, name = name, order = #slot_list + 1 }
            table.insert(slot_list, info)
            slot_by_hash[n] = info
        end
    end
end

local function joaat(s: string): number
    local ok, h = pcall(vise.joaat, s)
    if ok and type(h) == "number" then
        return h
    end
    return 0
end

local function s32(h: number): number
    if h >= 2147483648 then
        return h - TWO32
    end
    return h
end

local function hex(n: any): string
    if type(n) ~= "number" then
        return tostring(n)
    end
    return string.format("%08x", n % TWO32)
end

local function icon(h: number): string?
    local f = L.icon
    if type(f) == "function" then
        local ok, g = pcall(f, h)
        if ok and type(g) == "string" then
            return g
        end
    end
    return nil
end

----------------------------------------------------------------------------- lazy data

local parts_data: any = nil
local parts_tried = false

local function load_parts(): any
    if parts_data == nil and not parts_tried then
        parts_tried = true
        local ok, d = pcall(require, "leonida/sections/data/plates_parts")
        if ok and type(d) == "table" and type(d.idx) == "string" and type(d.names) == "string" then
            parts_data = d
        else
            L.log("vehicle_custom: part names not loaded (data/plates_parts.luau): " .. L.err_text(d))
        end
    end
    return parts_data
end

-- Paint / Customize opened: the name table is required 0.2 s later on a timer tick of its own, so the
-- sub-pages that need names do not load it in the tick that builds them.
local parts_prefetch = false
local function prefetch_parts()
    if parts_data == nil and not parts_tried and not parts_prefetch then
        parts_prefetch = true
        L.after(200, function()
            load_parts()
        end)
    end
end

local B64: { [number]: number } = {}
do
    local abc = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz+/"
    for i = 1, #abc do
        B64[string.byte(abc, i)] = i - 1
    end
end

-- Record fields, unrolled (no inner loop: a lookup must stay cheap in VISE's per-tick step budget).
local function b64_hash(s: string, at: number): number
    local a, b, c, d, e, f = string.byte(s, at, at + 5)
    return ((((B64[a or 48] * 64 + B64[b or 48]) * 64 + B64[c or 48]) * 64 + B64[d or 48]) * 64 + B64[e or 48]) * 64
        + B64[f or 48]
end

local function b64_off_len(s: string, at: number): (number, number)
    local a, b, c, d = string.byte(s, at, at + 3)
    return (B64[a or 48] * 64 + B64[b or 48]) * 64 + B64[c or 48], B64[d or 48]
end

-- The game's English name of a mod item (nil when it has none): binary search over the sorted records.
local name_cache: { [number]: string | boolean } = {}
local name_cache_n = 0
local function part_name(item: number): string?
    local c = name_cache[item]
    if c ~= nil then
        return if c == false then nil else c :: string
    end
    local d = load_parts()
    if d == nil then
        return nil
    end
    local idx: string, names: string = d.idx, d.names
    local lo, hi = 0, math.floor(#idx / 10) - 1
    local found: string? = nil
    while lo <= hi do
        local mid = (lo + hi) // 2
        local at = mid * 10 + 1
        local h = b64_hash(idx, at)
        if h == item then
            local off, len = b64_off_len(idx, at + 6)
            found = string.sub(names, off + 1, off + len)
            break
        elseif h < item then
            lo = mid + 1
        else
            hi = mid - 1
        end
    end
    if name_cache_n > 4000 then
        name_cache = {}
        name_cache_n = 0
    end
    name_cache[item] = if found ~= nil then found else false
    name_cache_n += 1
    return found
end

-- Names for a list page: at most `budget` new lookups while the page opens (a car can have hundreds of
-- parts in one group; VISE stops a tick that runs past 120,000 steps). The rest keep their "<slot> n"
-- name and get the game name from S.on_tick, 150 a tick.
local name_budget = 0
local name_queue: { any } = {}
local name_queue_head = 1
local name_queue_n = 0

local function begin_names(budget: number)
    name_budget = budget
    name_queue = {}
    name_queue_head = 1
    name_queue_n = 0
end

local function name_into(t: { string }, i: number, item: number)
    local c = name_cache[item]
    if c ~= nil then
        if c ~= false then
            t[i] = c :: string
        end
        return
    end
    if name_budget > 0 then
        name_budget -= 1
        local n = part_name(item)
        if n ~= nil then
            t[i] = n
        end
        return
    end
    name_queue_n += 1
    name_queue[name_queue_n] = { t, i, item }
end

local function drain_names(max: number)
    local done = 0
    while name_queue_head <= name_queue_n and done < max do
        local e = name_queue[name_queue_head]
        name_queue[name_queue_head] = nil
        name_queue_head += 1
        done += 1
        local n = part_name(e[3])
        if n ~= nil then
            e[1][e[2]] = n
        end
    end
    if name_queue_head > name_queue_n then
        begin_names(0)
    end
end

local plates_data: any = nil
local plates_tried = false
local function load_plates(): any
    if plates_data == nil and not plates_tried then
        plates_tried = true
        local ok, d = pcall(require, "leonida/sections/data/plates_designs")
        if ok and type(d) == "table" and type(d.designs) == "table" then
            plates_data = d
        else
            L.log("vehicle_custom: plate designs not loaded (data/plates_designs.luau): " .. L.err_text(d))
        end
    end
    return plates_data
end

----------------------------------------------------------------------------- script arrays

-- Natives such as VEHICLE::_GET_MOD_KIT_ITEMS write a pointer to a script array into their out cell:
-- u32 count at +0x08, u32 element size at +0x10, elements from +0x28 (VISE vehicles-driving-traffic §8).
-- The array is freed at the next wait, so it is copied in the same tick.
local function out_ptr(out: buffer): number
    return buffer.readu32(out, 4) * TWO32 + buffer.readu32(out, 0)
end

-- A longer array is cut to 4096 items (a car with a very large kit still gets its first items, as
-- vehicle_shared's read_array); a count past 65536 or an odd element size is a layout we do not know.
local function read_u32_array(addr: number): { number }?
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
    if n > 65536 or (es ~= 4 and es ~= 8) then
        L.log_once("vc_array_layout", string.format("vehicle_custom: unexpected script array (count %d, size %d)", n, es))
        return nil
    end
    if n > 4096 then
        L.log_once("vc_array_cut", string.format("vehicle_custom: script array of %d items cut to 4096", n))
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
            table.insert(res, buffer.readu32(b, k))
            k += es
        end
        off += len
    end
    return res
end

----------------------------------------------------------------------------- mod items

local function slot_item(v: string, slot: number): number?
    -- nil: unknown (the native keeps its argument when it cannot answer); 0: the slot is empty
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

local slot_of_cache: { [number]: number | boolean } = {}
local slot_of_count = 0
local function item_slot(item: number): number?
    local c = slot_of_cache[item]
    if c ~= nil then
        return if c == false then nil else c :: number
    end
    if slot_of_count > 16000 then
        slot_of_cache = {}
        slot_of_count = 0
    end
    slot_of_count += 1
    local ok, r = pcall(vise.native.call, "VEHICLE::_GET_VEHICLE_MOD_ITEM_SLOT", "u32->u32", item)
    local s: number? = nil
    if ok and type(r) == "number" and r ~= 0 and r ~= 0xFFFFFFFF then
        s = r
    end
    slot_of_cache[item] = if s ~= nil then s else false
    return s
end

-- The item a slot had before the menu first changed it, per vehicle (last 8 vehicles).
local originals: { [string]: { [number]: number } } = {}
local originals_order: { string } = {}
-- true while the Paint gun paints somebody else's car (L.shared.vehicle_paint): strangers' cars must not
-- push your own car's stock parts out of the 8-car memory (vehicle_shared does the same with with_memory_off)
local remember_off = false

local function remember(v: string, slot: number, cur: number?)
    if remember_off then
        return
    end
    local o = originals[v]
    if o == nil then
        o = {}
        originals[v] = o
        table.insert(originals_order, v)
        if #originals_order > 8 then
            originals[table.remove(originals_order, 1)] = nil
        end
    end
    if o[slot] == nil then
        o[slot] = cur or 0
    end
end

-- Puts `item` in `slot` the way the mod shop does: what is there off first, then the new one on
-- (Kerosene vehcustom.cpp put()). item 0 empties the slot. Returns the item that was there.
local function set_slot(v: string, slot: number, item: number, keep_original: boolean?): number?
    local cur = slot_item(v, slot)
    if keep_original ~= false then
        remember(v, slot, cur)
    end
    if cur == item then
        return cur
    end
    if cur ~= nil and cur ~= 0 then
        remove_item(v, cur)
    end
    if item ~= 0 then
        add_item(v, item)
    end
    return cur
end

local function restore_slot(v: string, slot: number)
    local o = originals[v]
    if o == nil or o[slot] == nil then
        return
    end
    set_slot(v, slot, o[slot], false)
    o[slot] = nil
end

local function restore_all(v: string): number
    local o = originals[v]
    if o == nil then
        return 0
    end
    local slots = {}
    for s in pairs(o) do
        table.insert(slots, s)
    end
    for _, s in ipairs(slots) do
        restore_slot(v, s)
    end
    return #slots
end

-- Checks a little later that the car kept the item (an item the car's model cannot take is dropped by
-- the game); one notice and one log line per item.
local function verify_later(v: string, slot: number, item: number, what: string)
    L.after(600, function()
        if not L.exists(v) then
            return
        end
        local now = slot_item(v, slot)
        if slot == 0x45080836 then
            -- a factory paint becomes the car's three paint items and leaves its own slot empty: ask whether
            -- the car has it instead of reading the slot
            local oki, inst = pcall(vise.native.call, "VEHICLE::_IS_MOD_INSTALLED_ON_VEHICLE", "h,u32->b", v, item)
            if oki and inst == true then
                return
            end
        end
        if now ~= nil and now ~= item then
            L.menu_notice("Nothing for this vehicle", 2)
            L.log_once("vc_refused_" .. hex(item), string.format("vehicle_custom: %s: item %s not kept in slot %s (has %s)", what, hex(item), hex(slot), hex(now)))
        end
    end)
end

-- The vehicle's kit: every item it accepts, grouped by slot. Cached per vehicle (last 4).
type Kit = { slots: { [number]: { number } }, set: { [number]: boolean }, count: number }
local kits: { [string]: Kit } = {}
local kits_order: { string } = {}

local kit_slots_of: any = nil -- vehicle_shared's V.kit_slots, set where V is loaded
local kit_pending = false -- the last kit_of found the parts still being sorted (first seconds after a start)

-- The row a parts page shows when it has nothing to list.
local function nothing_label(): string
    return if kit_pending then "Sorting parts: open this page again in a moment" else "Nothing for this vehicle"
end

local function kit_of(v: string, fresh: boolean?): Kit?
    if not fresh and kits[v] ~= nil then
        return kits[v]
    end
    -- the car's parts by slot (vehicle_shared "kit source": the game's own kit list is not usable on 1.0.2.1)
    local slots: any = nil
    kit_pending = false
    if kit_slots_of ~= nil then
        local ok, res, why = pcall(kit_slots_of, v)
        if ok then
            slots = res
            kit_pending = res == nil and why == "pending"
        end
    end
    if slots == nil then
        return nil -- not ready yet (parts still being sorted) or no car: nothing is cached
    end
    local kit: Kit = { slots = slots, set = {}, count = 0 }
    for _, list in pairs(slots) do
        for _, item in ipairs(list) do
            kit.set[item] = true
        end
        kit.count += #list
    end
    if table.find(kits_order, v) == nil then
        table.insert(kits_order, v)
        if #kits_order > 4 then
            kits[table.remove(kits_order, 1)] = nil
        end
    end
    kits[v] = kit
    return kit
end

local function slot_items(v: string, slot: number): { number }
    local kit = kit_of(v)
    if kit == nil then
        return {}
    end
    return kit.slots[slot] or {}
end

local function presets_of(v: string): { number }?
    local out = buffer.create(16)
    local ok = pcall(vise.native.call, "VEHICLE::_GET_POSSIBLE_PRESETS_FOR_VEHICLE", "h,buf->", v, out)
    if not ok then
        return nil
    end
    local raw = read_u32_array(out_ptr(out))
    if raw == nil then
        return nil
    end
    -- presets that take the car's body off (Kerosene src/vehpresets.cpp) are never offered
    local bodyless = { [0x526BC3A0] = true, [0x6459677B] = true, [0x691E2C3B] = true }
    local list = {}
    for _, p in ipairs(raw) do
        if p ~= 0 and not bodyless[p] then
            table.insert(list, p)
        end
    end
    return list
end

----------------------------------------------------------------------------- paints

-- An item's paint colour, cached per item (many cars share paint items: a palette for the next car, the
-- Paint gun or a shop page then costs few natives). Three out cells reused (no buffers per call).
local rgb_out = { buffer.create(8), buffer.create(8), buffer.create(8) }
local rgb_cache: { [number]: any } = {}
local rgb_cache_n = 0
local function paint_rgb(item: number): (number?, number?, number?)
    local c = rgb_cache[item]
    if c == nil then
        if rgb_cache_n > 12000 then
            rgb_cache = {}
            rgb_cache_n = 0
        end
        local r, g, b = rgb_out[1], rgb_out[2], rgb_out[3]
        local ok, yes = pcall(vise.native.call, "VEHICLE::_GET_PURCHASABLE_PAINT_RGB", "u32,buf,buf,buf->b", item, r, g, b)
        if ok and yes == true then
            c = { math.clamp(buffer.readi32(r, 0), 0, 255), math.clamp(buffer.readi32(g, 0), 0, 255), math.clamp(buffer.readi32(b, 0), 0, 255) }
        else
            c = false
        end
        rgb_cache[item] = c
        rgb_cache_n += 1
    end
    if c == false then
        return nil, nil, nil
    end
    return c[1], c[2], c[3]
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

-- A colour in words from its RGB (a paint the game gives no name): hue plus dark / light / pale, or a
-- grey by its lightness.
local HUES = {
    { 12, "Red" }, { 40, "Orange" }, { 52, "Gold" }, { 68, "Yellow" }, { 90, "Lime" }, { 150, "Green" },
    { 175, "Teal" }, { 195, "Cyan" }, { 215, "Sky blue" }, { 245, "Blue" }, { 270, "Indigo" }, { 290, "Purple" },
    { 320, "Magenta" }, { 345, "Pink" }, { 361, "Red" },
}
local function colour_words(r: number, g: number, b: number): string
    local R, G, B = r / 255, g / 255, b / 255
    local mx, mn = math.max(R, G, B), math.min(R, G, B)
    local l, d = (mx + mn) / 2, mx - mn
    local s = if d < 1e-4 then 0 else d / (1 - math.abs(2 * l - 1))
    if s < 0.12 or d < 0.06 then
        if l < 0.08 then
            return "Black"
        elseif l > 0.92 then
            return "White"
        elseif l < 0.3 then
            return "Dark grey"
        elseif l > 0.62 then
            return "Silver"
        end
        return "Grey"
    end
    local h
    if mx == R then
        h = ((G - B) / d) % 6
    elseif mx == G then
        h = (B - R) / d + 2
    else
        h = (R - G) / d + 4
    end
    h *= 60
    local name = "Red"
    for _, e in ipairs(HUES) do
        if h < e[1] then
            name = e[2]
            break
        end
    end
    if name == "Orange" and l < 0.35 then
        return "Brown"
    elseif name == "Red" and l > 0.7 then
        return "Pink"
    elseif l < 0.35 then
        return "Dark " .. string.lower(name)
    elseif l > 0.75 then
        return "Pale " .. string.lower(name)
    elseif l > 0.6 then
        return "Light " .. string.lower(name)
    end
    return name
end

-- A vehicle's paints for a slot, sorted by hue (the last 3 vehicles: a Paint gun shot at another car does
-- not throw away the palette Rainbow paint walks on yours).
local palettes: { [string]: any } = {}
local palettes_order: { string } = {}
local function palette(v: string, slot: number): { any }
    local per = palettes[v]
    if per == nil then
        per = {}
        palettes[v] = per
        local at = table.find(palettes_order, v)
        if at ~= nil then
            table.remove(palettes_order, at)
        end
        table.insert(palettes_order, v)
        if #palettes_order > 3 then
            palettes[table.remove(palettes_order, 1)] = nil
        end
    end
    if per[slot] ~= nil then
        return per[slot]
    end
    local list = {}
    for i, item in ipairs(slot_items(v, slot)) do
        if i > 600 then
            break
        end
        local r, g, b = paint_rgb(item)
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

local function secondary_slot(v: string): number
    if #slot_items(v, SLOT.paint2) > 0 then
        return SLOT.paint2
    end
    return SLOT.paint2b
end

-- Colour index 0..140 -> a paint of this vehicle (spread over its palette, primary and secondary).
local function paint_index(v: string, idx: number): boolean
    local any = false
    for _, slot in ipairs({ SLOT.paint1, secondary_slot(v) }) do
        local pal = palette(v, slot)
        if #pal > 0 then
            local k = 1 + math.floor((idx / 140) * (#pal - 1) + 0.5)
            set_slot(v, slot, pal[math.clamp(k, 1, #pal)].item)
            any = true
        end
    end
    return any
end

local function apply_finish(v: string, idx: number): boolean
    local wanted = FINISH_ITEMS[idx]
    local kit = kit_of(v)
    if wanted == nil or kit == nil then
        return false
    end
    for _, h in ipairs(wanted) do
        if kit.set[h] then
            local s = item_slot(h)
            if s ~= nil then
                set_slot(v, s, h)
                verify_later(v, s, h, "finish")
                return true
            end
        end
    end
    return false
end

----------------------------------------------------------------------------- shared helpers

-- The vehicle section's helpers (leonida/sections/vehicle_shared, docs/sections_v07/vehicle_core.md):
-- when they are installed, fitting and the "original part" memory are shared with them, so Reset look to
-- stock and Stance / Max out / Rainbow all agree on what the car had. Without them this file works alone.
local V: any = nil

local function use_shared()
    local ok, mod = pcall(require, "leonida/sections/vehicle_shared")
    if not ok or type(mod) ~= "table" or type(mod.set_slot) ~= "function" or type(mod.originals) ~= "table" then
        L.log("vehicle_custom: vehicle_shared not available, using own part memory")
        return
    end
    V = mod
    pcall(mod.bind, L)
    kit_slots_of = mod.kit_slots
    pcall(mod.warm_parts) -- sorts the part catalogue in the background
    originals = mod.originals
    remember = mod.remember
    set_slot = mod.set_slot
    restore_slot = mod.restore_slot
end

-- A style preset changed the whole car: every cached kit and palette of it is stale.
local function forget_car(v: string)
    kits[v] = nil
    palettes[v] = nil
    if V ~= nil then
        pcall(V.forget_kit, v)
        pcall(V.forget_palettes)
    end
end

----------------------------------------------------------------------------- state

local custom = {
    veh = nil :: string?, -- the car the Customize pages were opened for
    presets = {} :: { number },
    presets_veh = nil :: string?, -- the car whose presets `presets` are
    style_names = { "Current" } :: { string },
}

-- Customize list template rows: values live here (the page is rebuilt on every open)
local tmpl: { [string]: number } = {}
local tmpl_veh: string? = nil
-- keep_smoke: another car (the tyre smoke colour is an effect that follows you, not a part of the car)
local function tmpl_reset(keep_smoke: boolean?)
    local sm = if keep_smoke then (tmpl.smoke or 1) else 1
    tmpl = {
        tyre_colour = 1, sidewall = 1, smoke = sm, head_colour = 1, head_tint = 1, tail_bulb = 1,
        tail_tint = 1, neon_front = 1, neon_sides = 1, neon_rear = 1,
    }
end
tmpl_reset()

local smoke = { veh = nil :: string?, fx = {} :: { number }, last_on = -10, check_t = 0, active = false }
local rainbow = { veh = nil :: string?, t = 0, idx = 0, steps = 0, fi = 0, mode = "" }
local RAINBOW_SLOTS = { SLOT.paint1, SLOT.paint2, SLOT.paint3 }
local rows: any = {}

----------------------------------------------------------------------------- tyre smoke FX

local function smoke_stop()
    for _, h in ipairs(smoke.fx) do
        -- the game drops looped effects of a deleted car itself: never stop a handle it may have reused
        local oke, alive = pcall(vise.native.call, "GRAPHICS::DOES_PARTICLE_FX_LOOPED_EXIST", "i32->b", h)
        if h > 0 and (not oke or alive == true) and (smoke.veh == nil or L.exists(smoke.veh)) then
            pcall(vise.native.call, "GRAPHICS::STOP_PARTICLE_FX_LOOPED", "i32->", h)
            pcall(vise.native.call, "GRAPHICS::REMOVE_PARTICLE_FX", "i32->", h)
        end
    end
    smoke.fx = {}
    smoke.active = false
end

local function smoke_start(v: string, idx: number)
    local okl, loaded = pcall(vise.native.call, "STREAMING::HAS_NAMED_PTFX_ASSET_LOADED", "u32->b", CORE_ASSET)
    if not okl or loaded ~= true then
        pcall(vise.native.call, "STREAMING::REQUEST_NAMED_PTFX_ASSET", "u32->", CORE_ASSET)
        return
    end
    local c = SMOKE_RGB[idx]
    -- one looped effect behind each rear wheel (2 at most)
    for _, side in ipairs({ -0.85, 0.85 }) do
        pcall(vise.native.call, "GRAPHICS::USE_PARTICLE_FX_ASSET", "u32->", CORE_ASSET)
        local ok, h = pcall(vise.native.call, "GRAPHICS::_START_PTFX_LOOPED_ON_ENTITY", "i32,h,v3,v3,f32,b,b,b,b,i32->i32",
            s32(joaat(SMOKE_FX)), v, side, -1.35, -0.35, 0.0, 0.0, 0.0, 0.9, false, false, false, false, 0)
        if ok and type(h) == "number" and h > 0 then
            table.insert(smoke.fx, h)
            if c[1] ~= nil then
                pcall(vise.native.call, "GRAPHICS::SET_PARTICLE_FX_LOOPED_COLOUR", "i32,f32,f32,f32->", h, c[1], c[2], c[3])
            end
        end
    end
    smoke.active = #smoke.fx > 0
end

-- Burnout or drift (sideways faster than 3 m/s while moving): checked 10 times a second.
local function smoke_tick(v: string?)
    local idx = tmpl.smoke or 1
    if idx <= 1 or v == nil then
        if #smoke.fx > 0 then
            smoke_stop()
        end
        smoke.veh = v
        return
    end
    if v ~= smoke.veh then
        smoke_stop()
        smoke.veh = v
    end
    local now = L.time()
    if now - smoke.check_t < 0.1 then
        return
    end
    smoke.check_t = now
    local spinning = false
    local okb, burn = pcall(vise.native.call, "VEHICLE::IS_VEHICLE_IN_BURNOUT", "h->b", v)
    if okb and burn == true then
        spinning = true
    else
        local okv, lx, ly = pcall(vise.native.call, "ENTITY::GET_ENTITY_SPEED_VECTOR", "h,b->v3", v, true)
        if okv and type(lx) == "number" and type(ly) == "number" and lx == lx and ly == ly then
            spinning = math.abs(lx) > 3.0 and math.abs(ly) > 2.0
        end
    end
    if spinning then
        smoke.last_on = now
        if not smoke.active then
            smoke_start(v, idx)
        end
    elseif smoke.active and now - smoke.last_on > 0.6 then
        smoke_stop()
    end
end

----------------------------------------------------------------------------- template rows

local function need_veh(): string?
    local v = L.vehicle()
    if v == nil then
        L.menu_notice("Sit in a vehicle first", 2)
    end
    return v
end

-- The group (kit) of an item table that this car takes: the first group with an item in its kit.
local function pick_group(v: string, list: { number }, size: number): number
    local kit = kit_of(v)
    local groups = #list // size
    if kit ~= nil then
        for g = 0, groups - 1 do
            for i = 1, size do
                if kit.set[list[g * size + i]] then
                    return g
                end
            end
        end
    end
    return 0
end

-- Fits one template item (Stock = put back what the slots of `items` had, Off = empty them).
local function tmpl_fit(v: string, what: string, items: { number }, choice: number?, off: boolean)
    if choice == nil and not off then
        -- Stock
        local done: { [number]: boolean } = {}
        for _, it in ipairs(items) do
            local s = item_slot(it)
            if s ~= nil and not done[s] then
                done[s] = true
                restore_slot(v, s)
            end
        end
        return
    end
    if off then
        local done: { [number]: boolean } = {}
        for _, it in ipairs(items) do
            local s = item_slot(it)
            if s ~= nil and not done[s] then
                done[s] = true
                set_slot(v, s, 0)
            end
        end
        return
    end
    local item = choice :: number
    local s = item_slot(item)
    if s == nil then
        L.menu_notice("Nothing for this vehicle", 2)
        L.log_once("vc_noslot_" .. hex(item), "vehicle_custom: " .. what .. ": the game has no slot for item " .. hex(item))
        return
    end
    local was = set_slot(v, s, item)
    L.log_once("vc_fit_" .. what, string.format("vehicle_custom: %s: item %s in slot %s (was %s)", what, hex(item), hex(s), hex(was or 0)))
    verify_later(v, s, item, what)
end

local function apply_template(v: string, key: string, idx: number)
    if key == "tyre_colour" then
        local items = { NINE[1], NINE[2], NINE[3], NINE[4], NINE[5], NINE[6] }
        tmpl_fit(v, "Tyre colour", items, if idx > 1 then items[idx - 1] else nil, false)
    elseif key == "sidewall" then
        local g = pick_group(v, SIDE, 22)
        local items = {}
        for i = 1, 22 do
            items[i] = SIDE[g * 22 + i]
        end
        if idx == 2 then
            tmpl_fit(v, "Tyre sidewalls", items, nil, true)
        else
            tmpl_fit(v, "Tyre sidewalls", items, if idx > 2 then items[idx - 2] else nil, false)
        end
    elseif key == "head_colour" then
        local g = pick_group(v, HEAD, 15)
        local items = {}
        for i = 1, 15 do
            items[i] = HEAD[g * 15 + i]
        end
        tmpl_fit(v, "Headlight colour", items, if idx > 1 then items[idx - 1] else nil, false)
    elseif key == "head_tint" or key == "tail_tint" then
        local prefix = if key == "head_tint" then "light_tint_front_" else "light_tint_rear_"
        local slot = if key == "head_tint" then SLOT.tint_front else SLOT.tint_rear
        if idx == 1 then
            restore_slot(v, slot)
            return
        end
        local item = joaat(prefix .. TINT_SUFFIX[idx - 1])
        -- an item the game does not know, or one of another slot, is never fitted (the car keeps its tint)
        if item_slot(item) ~= slot then
            L.menu_notice("Nothing for this vehicle", 2)
            return
        end
        set_slot(v, slot, item)
        verify_later(v, slot, item, key)
    elseif key == "tail_bulb" then
        local items = { NINE[7], NINE[8], NINE[9] }
        tmpl_fit(v, "Tail light bulbs", items, if idx > 1 then items[idx - 1] else nil, false)
    elseif key == "neon_front" or key == "neon_sides" or key == "neon_rear" then
        local k = if key == "neon_front" then 0 elseif key == "neon_sides" then 1 else 2
        local items = {}
        for i = 1, 11 do
            items[i] = NEON[k * 11 + i]
        end
        local label = if k == 0 then "Neon front" elseif k == 1 then "Neon sides" else "Neon rear"
        if idx == 2 then
            tmpl_fit(v, label, items, nil, true)
        else
            tmpl_fit(v, label, items, if idx > 2 then items[idx - 2] else nil, false)
        end
    end
end

local function tmpl_row(p: any, label: string, key: string, items: { string }, help: string, ico: number?)
    return p:list({
        label = label,
        id = "tmpl_" .. key,
        items = items,
        default = tmpl[key] or 1,
        icon = if ico ~= nil then icon(ico) else nil,
        icon_hash = ico,
        help = help,
        on_change = function(idx: number)
            tmpl[key] = idx
            if key == "smoke" then
                if idx <= 1 then
                    smoke_stop()
                elseif smoke.active then
                    -- new colour: start again with it
                    smoke_stop()
                end
                return
            end
            local v = need_veh()
            if v ~= nil then
                apply_template(v, key, idx)
            end
        end,
    })
end

----------------------------------------------------------------------------- generic slot rows

local function slot_list_row(p: any, v: string, info: SlotInfo, all_items: { number })
    -- a bound on one row's work (a 1.0.2.1 slot can be large); the cut is logged once per slot
    local items = all_items
    if #all_items > 500 then
        items = table.move(all_items, 1, 500, 1, {})
        L.log_once("vc_cut_" .. hex(info.hash), string.format("vehicle_custom: %s: %d parts, first 500 listed", info.name, #all_items))
    end
    local names = { "Stock" }
    for i, it in ipairs(items) do
        names[i + 1] = info.name .. " " .. tostring(i)
        name_into(names, i + 1, it)
    end
    local cur = slot_item(v, info.hash)
    local o = originals[v]
    local start = 1
    if cur ~= nil and cur ~= 0 and not (o ~= nil and o[info.hash] == cur) then
        local k = table.find(items, cur)
        if k ~= nil then
            start = k + 1
        end
    end
    -- The list holds every catalogue part of the slot, and a car only takes the parts made for it. Stepping
    -- to a part the car refuses goes on to the next ones in the same direction (a job: one try a tick, at
    -- most 45 a press, since fitting a part loads its model) until one is taken.
    local busy = false
    local last = start

    local function installed(veh: string, it: number): boolean
        local ok, r = pcall(vise.native.call, "VEHICLE::_IS_MOD_INSTALLED_ON_VEHICLE", "h,u32->b", veh, it)
        return ok and r == true
    end

    local function search(veh: string, idx: number, row: any)
        local dir = if idx >= last then 1 else -1
        local n = #items
        local k = idx - 1
        local was = slot_item(veh, info.hash)
        remember(veh, info.hash, was)
        local found: number? = nil
        local tried = 0
        while k >= 1 and k <= n and tried < 45 do
            local it = items[k]
            if it == was then
                found = k
                break
            end
            if tried == 0 and was ~= nil and was ~= 0 then
                remove_item(veh, was)
            end
            add_item(veh, it)
            tried += 1
            -- the game applies a part a moment after the call: ask on the next tick, or a part that was
            -- taken counts as refused and the next one lands on top of it (live 2026-12-20)
            L.wait(0)
            if not L.exists(veh) then
                return
            end
            if installed(veh, it) then
                found = k
                break
            end
            k += dir
        end
        if found ~= nil then
            last = found + 1
            if row ~= nil then
                row.value = last
            end
            verify_later(veh, info.hash, items[found], info.name)
            return
        end
        -- none taken: the car gets back what it had
        if tried > 0 and was ~= nil and was ~= 0 then
            add_item(veh, was)
        end
        if k < 1 or k > n then
            if row ~= nil then
                row.value = last
            end
            L.menu_notice("No more parts that fit in that direction", 2)
        else
            -- the search stops here for this press; the next press goes on from this position
            last = k + 1
            if row ~= nil then
                row.value = last
            end
            L.menu_notice(string.format("None of these %d fits: press again to keep looking", tried), 2)
        end
    end

    p:list({
        label = info.name,
        id = hex(info.hash),
        items = names,
        default = start,
        help = "Parts for this slot. A part this car cannot take is skipped: left / right go on to the next one that fits (Stock puts the car's own part back).",
        on_change = function(idx: number, _item: any, row: any)
            local veh = L.vehicle()
            if veh == nil or veh ~= v then
                L.menu_notice("Sit in a vehicle first", 2)
                return
            end
            if busy then
                if row ~= nil then
                    row.value = last
                end
                L.menu_notice("Looking for a part that fits...", 1)
                return
            end
            if idx == 1 then
                restore_slot(veh, info.hash)
                last = 1
                return
            end
            busy = true
            local started = L.run("vc_fit_" .. hex(info.hash), function()
                local ok, err = pcall(search, veh, idx, row)
                busy = false
                if not ok then
                    L.log("vehicle_custom: part search failed: " .. L.err_text(err))
                end
            end)
            if not started then
                busy = false
            end
        end,
    })
end

-- Kit slots the v0.7 table does not list. 75 of its 122 slot hashes are not 1.0.2.1 slots (Kerosene's
-- 1.0.2.1 slot list: e.g. "Tires", the window tint, headlight tint, livery layer 2 and siren slots have
-- other hashes), so the car's other slots go in the group of their 1.0.2.1 slot (vehicle_shared's list,
-- Kerosene groups): W Wheels, B Bodywork, L and window tints Lights & Windows, C Cosmetics, P Performance,
-- I Interior, E / A / unknown Extras. Left out: the paint colour slots (Paint > Colour), the slots a
-- template row owns, the plate slots (License plate) and the stance steps (Stance & wheels).
local KER_GROUP: { [string]: number } = { W = 0, B = 1, L = 2, C = 3, P = 4, I = 5, E = 6, A = 6 }
local NOT_LISTED: { [number]: boolean } = {}
for _, h in ipairs({
    SLOT.paint1, SLOT.paint2, SLOT.paint3, SLOT.paint2b, 0xE2A9482F, 0xCA4430C4, SLOT.tyres_wall, SLOT.lettering,
    SLOT.tint_front, SLOT.tint_rear, 0xA622A940, 0x5F2AC772,
}) do
    NOT_LISTED[h] = true
end

local function extra_slots(kit: Kit, group: number): { SlotInfo }
    local sinfo = if V ~= nil and type(V.slot_info) == "table" then V.slot_info else nil
    local sorder = if V ~= nil and type(V.slot_order) == "table" then V.slot_order else nil
    local numeric = if V ~= nil and type(V.NUMERIC_SLOTS) == "table" then V.NUMERIC_SLOTS else nil
    local out: { SlotInfo } = {}
    for s, items in pairs(kit.slots) do
        if slot_by_hash[s] == nil and not NOT_LISTED[s] and not (numeric ~= nil and numeric[s]) and #items > 0 then
            local ki = if sinfo ~= nil then sinfo[s] else nil
            local g, name = 6, "Slot " .. string.upper(hex(s))
            if ki ~= nil then
                name = ki.name
                if ki.g == "T" then
                    g = -1
                elseif ki.g == "I" and string.find(name, "Tint", 1, true) ~= nil then
                    g = 2
                else
                    g = KER_GROUP[ki.g] or 6
                end
            end
            if g == group then
                local at = if sorder ~= nil then table.find(sorder, s) else nil
                table.insert(out, { hash = s, group = g, name = name, order = at or (100000 + s / TWO32) })
            end
        end
    end
    table.sort(out, function(a: SlotInfo, b: SlotInfo): boolean
        return a.order < b.order
    end)
    return out
end

----------------------------------------------------------------------------- pages

local function clear_existing(id: string)
    -- the vehicle section built these pages in v0.5b; if it still does, its rows are replaced here
    local p = L.get_page(id)
    if p ~= nil and #p:rows_list() > 0 then
        L.log("vehicle_custom: page " .. id .. " already had rows: replaced by the v0.7 rows")
        p:clear()
    end
end

local function build_paint()
    clear_existing("veh_paint")
    local page = L.page("veh_paint", "Paint", {
        on_open = function(_p: any, _param: any)
            prefetch_parts()
        end,
    })
    page:separator("Colour")
    rows.colour = page:slider({
        label = "Colour",
        id = "paint_colour",
        min = 0,
        max = 140,
        step = 1,
        default = 20,
        fast_step = 10,
        help = "Primary/secondary paint colour index (0-140, spread over this car's paints).",
        on_change = function(idx: number)
            local v = need_veh()
            if v ~= nil and not paint_index(v, idx) then
                L.menu_notice("Nothing for this vehicle", 2)
            end
        end,
    })
    page:list({
        label = "Finish",
        items = { "Gloss", "Metallic", "Matte", "Satin", "Matte metallic", "Satin metallic", "Chrome" },
        default = 1,
        help = "Paint finish type.",
        on_change = function(idx: number)
            local v = need_veh()
            if v ~= nil and not apply_finish(v, idx) then
                L.menu_notice("Nothing for this vehicle", 2)
            end
        end,
    })
    page:separator("Rainbow")
    page:toggle({
        label = "Rainbow paint",
        id = "rainbow_paint",
        default = false,
        help = "Cycles the paint colour continuously.",
        on_enable = function(_row)
            rainbow.veh = nil
            rainbow.t = 0
        end,
        on_tick = function(dt: number, _row)
            local v = L.vehicle()
            if v ~= rainbow.veh then
                if rainbow.veh ~= nil and L.exists(rainbow.veh) then
                    for _, ps in ipairs(RAINBOW_SLOTS) do
                        restore_slot(rainbow.veh, ps)
                    end
                end
                rainbow.veh = v
                rainbow.idx = 0
                rainbow.steps = 0
                rainbow.mode = ""
            end
            if v == nil then
                return
            end
            rainbow.t += dt
            local speed = L.get(rows.rainbow_speed) or 3
            if rainbow.t < 0.6 / speed then
                return
            end
            rainbow.t = 0
            -- A repaint re-fits parts on the car, and while that happens five times a second the car does
            -- not shift into reverse (reported 2026-12-20): no step while brake / reverse is held.
            local okb, braking = pcall(vise.native.call, "PAD::IS_CONTROL_PRESSED", "i32,u32->b", 0, 0x6E1F639B)
            if okb and braking == true then
                return
            end
            rainbow.steps += 1
            -- Whole-car colours: the game shop's named colours (slot Factory Paint) repaint the three paints
            -- together, so the car is one colour scheme at every step (changing only the primary paint left
            -- the roof and trim on older colours, reported 2026-12-20). A named colour has no readable
            -- colour itself: it is learned from the primary paint it puts on the car, one step later, and
            -- kept for later sessions. Until every colour of the list is known the list is walked in its own
            -- order. After that the cycle is a smooth rainbow: for 48 evenly spaced hues the brightest,
            -- most saturated shop colour nearest that hue, so each step moves a little round the colour wheel
            -- at the same brightness (walking every colour by hue jumped between dark, pale and bright
            -- shades and looked stiff, reported 2026-12-20).
            local shop = slot_items(v, 0x45080836)
            if #shop > 0 then
                local RB = rainbow :: any
                local function save_rgb()
                    local items, rgb = {}, {}
                    for it, c in pairs(RB.rgb) do
                        table.insert(items, it)
                        table.insert(rgb, c)
                    end
                    L.store_set("shopRgb", { items = items, rgb = rgb })
                end
                if RB.rgb == nil then
                    RB.rgb = {}
                    RB.known = 0
                    local saved = L.store_get("shopRgb")
                    if type(saved) == "table" and type(saved.items) == "table" and type(saved.rgb) == "table" then
                        for k, it in ipairs(saved.items) do
                            local c = saved.rgb[k]
                            if type(it) == "number" and type(c) == "number" and RB.rgb[it] == nil then
                                RB.rgb[it] = c
                                RB.known += 1
                            end
                        end
                    end
                end
                if RB.pending ~= nil then
                    local p1 = slot_item(v, SLOT.paint1)
                    if p1 ~= nil and p1 ~= 0 then
                        local r, g, b = paint_rgb(p1)
                        -- -1: the game gives no RGB for it (known, and left out)
                        RB.rgb[RB.pending] = if r ~= nil and g ~= nil and b ~= nil then r * 65536 + g * 256 + b else -1
                        RB.known += 1
                        RB.dirty = (RB.dirty or 0) + 1
                    end
                    RB.pending = nil
                end
                -- the next colour of this car's list that is not known yet
                local unknown: number? = nil
                for k = 1, #shop do
                    local at = (rainbow.fi + k - 1) % #shop + 1
                    if RB.rgb[shop[at]] == nil then
                        unknown = at
                        break
                    end
                end
                if unknown ~= nil then
                    if rainbow.mode ~= "shop" then
                        rainbow.mode = "shop"
                        RB.order = nil
                        L.log(string.format("rainbow: learning the shop colours (%d of %d known)", RB.known, #shop))
                    end
                    rainbow.fi = unknown
                    RB.pending = shop[unknown]
                    set_slot(v, 0x45080836, shop[unknown])
                    if (RB.dirty or 0) >= 40 then
                        RB.dirty = 0
                        save_rgb()
                    end
                    return
                end
                if RB.order == nil then
                    if (RB.dirty or 0) > 0 then
                        RB.dirty = 0
                        save_rgb()
                    end
                    -- hue, saturation, value of every vivid colour of this car's list
                    local cand = {}
                    for _, it in ipairs(shop) do
                        local c = RB.rgb[it]
                        if type(c) == "number" and c >= 0 then
                            local r, g, b = c // 65536, (c // 256) % 256, c % 256
                            local mx, mn = math.max(r, g, b), math.min(r, g, b)
                            local sat = if mx > 0 then (mx - mn) / mx else 0
                            local val = mx / 255
                            if sat >= 0.35 and val >= 0.3 then
                                table.insert(cand, { it = it, h = hue_of(r, g, b), s = sat, v = val })
                            end
                        end
                    end
                    local order = {}
                    local STEPS = 48
                    for k = 0, STEPS - 1 do
                        local want = k / STEPS
                        local best, best_score = nil, math.huge
                        for _, c in ipairs(cand) do
                            local dh = math.abs(c.h - want)
                            dh = math.min(dh, 1 - dh)
                            local score = dh * 12 + (1 - c.s) + (1 - c.v)
                            if score < best_score then
                                best, best_score = c, score
                            end
                        end
                        if best ~= nil and order[#order] ~= best.it and order[1] ~= best.it then
                            table.insert(order, best.it)
                        end
                    end
                    RB.order = order
                    rainbow.mode = "hue"
                    rainbow.idx = 0
                    L.log(string.format("rainbow: smooth cycle of %d shop colours (%d vivid of %d)", #order, #cand, #shop))
                end
                local order: { number } = RB.order
                if #order > 0 then
                    rainbow.idx = rainbow.idx % #order + 1
                    set_slot(v, 0x45080836, order[rainbow.idx])
                    return
                end
            end
            -- a car without shop colours: its own primary paints, by hue
            local pal = palette(v, SLOT.paint1)
            if #pal == 0 then
                return
            end
            local first = 1
            while first <= #pal and pal[first].h < 0 do
                first += 1
            end
            if first > #pal then
                first = 1
            end
            local span = #pal - first + 1
            rainbow.idx = rainbow.idx % span + 1
            set_slot(v, SLOT.paint1, pal[first + rainbow.idx - 1].item)
        end,
        on_disable = function(_row)
            local v = rainbow.veh
            if v ~= nil and L.exists(v) then
                local o = originals[v]
                L.log("rainbow off: restore body colour " .. hex(o and o[SLOT.paint1] or 0))
                for _, ps in ipairs(RAINBOW_SLOTS) do
                    restore_slot(v, ps)
                end
            end
            rainbow.veh = nil
        end,
    })
    rows.rainbow_speed = page:slider({
        label = "Rainbow speed",
        min = 1,
        max = 10,
        step = 1,
        default = 3,
        help = "Speed of the rainbow cycle.",
    })
    page:separator("Game shop paints")
    for _, e in ipairs({
        { "Paint types (pearl, flake)", 7798784, 0x850DC90E, "Game shop paint list: paint types (pearl, flake ...), applied to the current car." },
        { "Respray colours (by name)", 7864320, 0x40523E2E, "Game shop respray colours with their game names." },
        { "Wraps & liveries (gold)", 5505024, 0x5BDC4243, "Game shop wraps and liveries (incl. gold)." },
        { "Body trim (gold, carbon)", 7929856, 0xE1F3E020, "Game shop body trim finishes (gold, carbon ...)." },
    }) do
        page:submenu(e[1], "veh_paint_shop", { param = e[2], icon = icon(e[3]), icon_hash = e[3], help = e[4] })
    end
end

-- The fitted item of a slot for the shop rows' ticks (value_text runs every tick for each row on
-- screen): one native read per slot at most 4 times a second.
local shop_cur: any = { t = -10, veh = nil }
local function shop_item(v: string, slot: number): number?
    local now = L.time()
    if shop_cur.veh ~= v or now - shop_cur.t > 0.25 then
        shop_cur = { t = now, veh = v }
    end
    local c = shop_cur[slot]
    if c == nil then
        c = slot_item(v, slot) or false
        shop_cur[slot] = c
    end
    return if c == false then nil else c
end

local function build_paint_shop()
    clear_existing("veh_paint_shop")
    L.page("veh_paint_shop", "Game shop paints", {
        on_open = function(p: any, param: any)
            p:clear()
            local v = L.vehicle()
            if v == nil then
                p:info({ label = "Sit in a vehicle first" })
                return
            end
            local slots = SHOP[tonumber(param) or 0] or SHOP[0x770000]
            local kit = kit_of(v, v ~= custom.veh)
            custom.veh = v
            if kit == nil then
                p:info({ label = nothing_label() })
                return
            end
            local is_paint = (slots[1] == SLOT.respray)
            local list: { any } = {}
            for _, slot in ipairs(slots) do
                local items = kit.slots[slot]
                if items ~= nil and #items > 0 then
                    for i, it in ipairs(items) do
                        if #list >= 500 then
                            break
                        end
                        local e: any = { item = it, slot = slot, i = i }
                        if is_paint then
                            local r, g, b = paint_rgb(it)
                            if r ~= nil and g ~= nil and b ~= nil then
                                e.r, e.g, e.b, e.h = r, g, b, hue_of(r, g, b)
                            end
                        end
                        table.insert(list, e)
                    end
                    if is_paint then
                        break -- the respray slot when the car has one, else the primary paint
                    end
                end
            end
            if #list == 0 then
                p:info({ label = nothing_label() })
                return
            end
            if is_paint then
                table.sort(list, function(a: any, c: any)
                    return (a.h or 9) < (c.h or 9)
                end)
            end
            shop_cur = { t = -10, veh = nil }
            for _, e in ipairs(list) do
                p:action({
                    -- named the first time the row is drawn (up to 500 rows: no name work while the page opens)
                    label = function(): string
                        if e.label == nil then
                            local info = slot_by_hash[e.slot]
                            local label = part_name(e.item)
                            if e.r ~= nil then
                                label = (label or colour_words(e.r, e.g, e.b)) .. string.format(" #%02X%02X%02X", e.r, e.g, e.b)
                            end
                            e.label = label or ((if info ~= nil then info.name else "Item") .. " " .. tostring(e.i))
                        end
                        return e.label
                    end,
                    id = hex(e.item),
                    instant = true,
                    help = "Applies this game shop paint / wrap / trim to the current car.",
                    value_text = function()
                        local veh = L.vehicle()
                        if veh ~= nil and veh == v and shop_item(veh, e.slot) == e.item then
                            return "on"
                        end
                        return nil
                    end,
                    on_select = function()
                        local veh = need_veh()
                        if veh == nil then
                            return
                        end
                        if veh ~= v then
                            -- the list is the kit of the car the page was opened in
                            L.menu_notice("Open this list again in this vehicle", 2)
                            return
                        end
                        set_slot(veh, e.slot, e.item)
                        shop_cur = { t = -10, veh = nil }
                        verify_later(veh, e.slot, e.item, "shop paint")
                    end,
                })
            end
        end,
    })
end

local function build_customize()
    clear_existing("veh_customize")
    local page = L.page("veh_customize", "Customize", {
        on_open = function(_p: any, param: any)
            prefetch_parts()
            -- Stance & wheels > Wheel design (Customize) opens this page with param "wheels": cursor on that group
            local grow = if type(param) == "string" then rows.groups[param] else nil
            if grow ~= nil and type(L.select_row) == "function" then
                pcall(L.select_row, grow)
            end
            local v = L.vehicle()
            if v ~= custom.veh then
                custom.veh = v
                if v ~= tmpl_veh then
                    tmpl_veh = v
                    tmpl_reset(true)
                end
            end
            custom.presets = {}
            custom.presets_veh = v
            custom.style_names = { "Current" }
            if v ~= nil then
                kit_of(v, true)
                local presets = presets_of(v)
                if presets ~= nil then
                    custom.presets = presets
                    for i = 1, #presets do
                        custom.style_names[i + 1] = "Style " .. tostring(i)
                    end
                end
            end
            if rows.styles ~= nil then
                rows.styles.value = 1
            end
        end,
    })
    rows.styles = page:list({
        label = "Styles (whole car)",
        items = function()
            return custom.style_names
        end,
        default = 1,
        help = "Livery / style presets that change the whole car (the car's own presets).",
        on_change = function(idx: number)
            local v = need_veh()
            if v == nil or idx <= 1 then
                return
            end
            if v ~= custom.presets_veh then
                -- the styles are the presets of the car Customize was opened in
                L.menu_notice("Open Customize again in this vehicle", 2)
                return
            end
            local preset = custom.presets[idx - 1]
            if preset ~= nil then
                -- a style changes every slot: remember what each slot of the car's kit had first, so Reset
                -- look to stock can put the car back (slots already remembered keep their first item)
                local kit = kit_of(v)
                if kit ~= nil then
                    for s in pairs(kit.slots) do
                        local cur = slot_item(v, s)
                        if cur ~= nil then
                            remember(v, s, cur)
                        end
                    end
                end
                pcall(vise.native.call, "VEHICLE::_APPLY_VEHICLE_PRESET_BY_HASH", "h,u32->", v, preset)
                forget_car(v)
                L.log("vehicle_custom: style " .. tostring(idx - 1) .. " preset " .. hex(preset))
            end
        end,
    })
    rows.groups = {}
    for _, g in ipairs(GROUPS) do
        rows.groups[g[2]] = page:submenu(g[1], "veh_customize_list", { param = g[2], help = g[1] .. " parts of the current car." })
    end
    page:submenu("License plate", "veh_plate", {
        help = "Plate text (up to 8 letters / digits, keyboard), Random plate, 189 designs and 21 frames, plate position and front plate.",
    })
    page:action({
        label = "Reset look to stock",
        instant = true,
        help = "Removes every mod and restores stock paint (PC: every part the menu changed, styles included).",
        on_select = function()
            local v = need_veh()
            if v == nil then
                return
            end
            local n = restore_all(v)
            tmpl_reset()
            smoke_stop()
            L.log("vehicle_custom: reset look to stock, " .. tostring(n) .. " slots")
            L.notify("Look back to stock")
        end,
    })
end

local function build_customize_list()
    clear_existing("veh_customize_list")
    L.page("veh_customize_list", "Customize list", {
        on_open = function(p: any, param: any)
            p:clear()
            local v = L.vehicle()
            if v == nil then
                p:info({ label = "Sit in a vehicle first" })
                return
            end
            if v ~= tmpl_veh then
                tmpl_veh = v
                tmpl_reset(true)
            end
            local group = 0
            for _, g in ipairs(GROUPS) do
                if g[2] == param then
                    group = g[3]
                end
            end
            local kit = kit_of(v)
            local n = 0
            if kit ~= nil then
                -- names not loaded yet: every name comes from the section tick (the 165 KB name table is
                -- then required on the next tick, not in the tick that builds this page)
                begin_names(if parts_data ~= nil then 300 else 0)
                for _, info in ipairs(slot_list) do
                    local items = kit.slots[info.hash]
                    if info.group == group and items ~= nil and #items > 0 then
                        slot_list_row(p, v, info, items)
                        n += 1
                    end
                end
                for _, info in ipairs(extra_slots(kit, group)) do
                    slot_list_row(p, v, info, kit.slots[info.hash])
                    n += 1
                end
            end
            if group == 0 then
                tmpl_row(p, "Tyre colour", "tyre_colour", TYRE_COLOUR_OPTS, "Tyre colour or match a paint colour.")
                tmpl_row(p, "Tyre sidewalls", "sidewall", SIDEWALL_OPTS, "Whitewalls, stripes or lettering.")
                rows.smoke = tmpl_row(p, "Tyre smoke FX", "smoke", SMOKE_OPTS,
                    "Burnout / drift smoke colour (11 colours, Off = game smoke). PC: coloured smoke at the rear wheels.", 0x850DC90E)
                n += 3
            elseif group == 2 then
                tmpl_row(p, "Headlight colour", "head_colour", HEAD_COLOUR_OPTS, "Headlight bulb colour.")
                tmpl_row(p, "Headlight tint", "head_tint", TINT_OPTS, "Headlight lens tint.")
                tmpl_row(p, "Tail light bulbs", "tail_bulb", TAIL_BULB_OPTS, "Rear bulb type.")
                tmpl_row(p, "Tail light tint", "tail_tint", TINT_OPTS, "Rear lens tint.")
                tmpl_row(p, "Neon front", "neon_front", NEON_OPTS, "Front neon colour.")
                tmpl_row(p, "Neon sides", "neon_sides", NEON_OPTS, "Side neon colour.")
                tmpl_row(p, "Neon rear", "neon_rear", NEON_OPTS, "Rear neon colour.")
                n += 7
            end
            if n == 0 then
                p:info({ label = nothing_label() })
            end
        end,
    })
end

----------------------------------------------------------------------------- License plate

local plate = {
    design_items = { "Stock" } :: { string },
    design_hash = {} :: { number }, -- index - 1 -> item
    design_cat = {} :: { string },
    frame_items = { "Stock" } :: { string },
    frame_hash = {} :: { number },
    pos_items = { "Stock" } :: { string },
    pos_hash = {} :: { number },
    built = false,
    front_veh = nil :: string?,
    pos_veh = nil :: string?, -- the car whose positions pos_hash lists
}

local function build_plate_lists()
    if plate.built then
        return
    end
    local d = load_plates()
    if d == nil then
        return
    end
    plate.built = true
    load_parts()
    -- designs grouped by category (menu order), the uncategorised ones last as "Secret / other"
    local per_cat: { [number]: number } = {}
    local ordered = {}
    for c = 1, #d.design_categories do
        for _, e in ipairs(d.designs) do
            if e[2] == c then
                table.insert(ordered, e)
            end
        end
    end
    for _, e in ipairs(d.designs) do
        if e[2] == 0 then
            table.insert(ordered, e)
        end
    end
    for _, e in ipairs(ordered) do
        local c = e[2]
        local cat = if c > 0 then d.design_categories[c] else "Secret / other"
        per_cat[c] = (per_cat[c] or 0) + 1
        local name = e[3]
        if name == "" then
            name = part_name(e[1]) or (cat .. " " .. tostring(per_cat[c]))
        end
        table.insert(plate.design_items, name)
        table.insert(plate.design_hash, e[1])
        table.insert(plate.design_cat, cat)
    end
    local fcount: { [number]: number } = {}
    for _, e in ipairs(d.frames) do
        local c = e[2]
        local cat = if c > 0 then d.frame_categories[c] else "Other"
        fcount[c] = (fcount[c] or 0) + 1
        table.insert(plate.frame_items, part_name(e[1]) or (cat .. " frame " .. tostring(fcount[c])))
        table.insert(plate.frame_hash, e[1])
    end
end

local function current_index(v: string, slot: number, hashes: { number }): number
    local cur = slot_item(v, slot)
    if cur ~= nil and cur ~= 0 then
        local o = originals[v]
        if not (o ~= nil and o[slot] == cur) then
            local k = table.find(hashes, cur)
            if k ~= nil then
                return k + 1
            end
        end
    end
    return 1
end

-- Design / Frame items go in the slot the game names for them (the PS5 table's slot hash is only the
-- fallback: the frame slot hash 0xE6190438 is not joaat("plate_frame")). Stock puts back every slot a
-- row fitted into.
local plate_used: { [number]: { [number]: boolean } } = {}

local function list_slot(hashes: { number }, default: number): number
    local first = hashes[1]
    if first ~= nil then
        return item_slot(first) or default
    end
    return default
end

local function plate_fit(v: string, slot: number, item: number, what: string)
    local s = item_slot(item) or slot
    local used = plate_used[slot]
    if used == nil then
        used = {}
        plate_used[slot] = used
    end
    used[s] = true
    set_slot(v, s, item)
    verify_later(v, s, item, what)
end

local function plate_stock(v: string, slot: number, hashes: { number })
    local done: { [number]: boolean } = {}
    local function put_back(s: number)
        if not done[s] then
            done[s] = true
            restore_slot(v, s)
        end
    end
    put_back(slot)
    put_back(list_slot(hashes, slot))
    for s in pairs(plate_used[slot] or {}) do
        put_back(s)
    end
end

local function front_plate_apply(v: string, on: boolean)
    if not on then
        restore_slot(v, SLOT.plate_front)
        return
    end
    local items = slot_items(v, SLOT.plate_front)
    if #items == 0 then
        L.menu_notice("Nothing for this vehicle", 2)
        return
    end
    local cur = slot_item(v, SLOT.plate_front)
    local pick = items[1]
    if cur ~= nil and cur ~= 0 then
        -- the car already shows a front plate holder: keep it, nothing to add
        if table.find(items, cur) ~= nil then
            remember(v, SLOT.plate_front, cur)
            return
        end
    end
    set_slot(v, SLOT.plate_front, pick)
    verify_later(v, SLOT.plate_front, pick, "Front plate")
end

local function build_plate()
    clear_existing("veh_plate")
    L.page("veh_plate", "License plate", {
        on_open = function(_p: any)
            build_plate_lists()
            local v = L.vehicle()
            plate.pos_items = { "Stock" }
            plate.pos_hash = {}
            plate.pos_veh = v
            if v ~= nil then
                local kit = kit_of(v, v ~= custom.veh)
                custom.veh = v
                if kit ~= nil then
                    for i, it in ipairs(kit.slots[SLOT.plate_position] or {}) do
                        table.insert(plate.pos_hash, it)
                        table.insert(plate.pos_items, part_name(it) or ("Plate position " .. tostring(i)))
                    end
                end
                if rows.design ~= nil then
                    rows.design.value = current_index(v, list_slot(plate.design_hash, SLOT.plate_design), plate.design_hash)
                end
                if rows.frame ~= nil then
                    rows.frame.value = current_index(v, list_slot(plate.frame_hash, SLOT.plate_frame), plate.frame_hash)
                end
                if rows.position ~= nil then
                    rows.position.value = current_index(v, SLOT.plate_position, plate.pos_hash)
                end
            end
        end,
    })
    local page = L.get_page("veh_plate")
    page:input({
        label = "Plate text (PS5 keyboard)",
        max = 8,
        placeholder = "8 letters / digits",
        help = "Up to 8 letters or digits. PC: GTA VI 1.0.2.1 has no plate text native and VISE scripts cannot write the plate, so the text cannot be put on the car (Random plate works).",
        on_submit = function(text: string, _row)
            local clean = string.upper((string.gsub(text or "", "[^%w ]", "")))
            clean = string.sub(clean, 1, 8)
            if #clean == 0 then
                L.menu_notice("Letters and digits only", 2)
                return
            end
            L.log("vehicle_custom: plate text '" .. clean .. "' asked: no plate text writer on PC (1.0.2.1)")
            L.notify("Plate text can't be written on PC: use Random plate")
        end,
    })
    page:action({
        label = "Random plate",
        instant = true,
        help = "New random plate text.",
        on_select = function()
            local v = need_veh()
            if v == nil then
                return
            end
            -- 1.0.2.1: clears the custom text and makes a new random plate (VISE vehicle-paints-cosmetics §3)
            local ok = pcall(vise.native.call, "VEHICLE::_RESET_VEHICLE_NUMBER_PLATE_TEXT", "h->", v)
            if ok then
                L.menu_notice("New plate", 2)
            end
        end,
    })
    rows.design = page:list({
        label = "Design",
        items = function()
            return plate.design_items
        end,
        default = 1,
        help = function(row: any): string
            local c = plate.design_cat[(row.value or 1) - 1]
            if c ~= nil then
                return "189 plate designs. Group: " .. c .. "."
            end
            return "189 plate designs in groups (Stock = the car's own plate)."
        end,
        on_change = function(idx: number)
            local v = need_veh()
            if v == nil then
                return
            end
            if idx <= 1 then
                plate_stock(v, SLOT.plate_design, plate.design_hash)
                return
            end
            local it = plate.design_hash[idx - 1]
            if it ~= nil then
                plate_fit(v, SLOT.plate_design, it, "Plate design")
            end
        end,
    })
    rows.frame = page:list({
        label = "Frame",
        items = function()
            return plate.frame_items
        end,
        default = 1,
        help = "21 plate frames (Stock = the car's own).",
        on_change = function(idx: number)
            local v = need_veh()
            if v == nil then
                return
            end
            if idx <= 1 then
                plate_stock(v, SLOT.plate_frame, plate.frame_hash)
                return
            end
            local it = plate.frame_hash[idx - 1]
            if it ~= nil then
                plate_fit(v, SLOT.plate_frame, it, "Plate frame")
            end
        end,
    })
    rows.position = page:list({
        label = "Plate position",
        items = function()
            return plate.pos_items
        end,
        default = 1,
        help = "Plate mount position (the positions this car offers).",
        on_change = function(idx: number)
            local v = need_veh()
            if v == nil then
                return
            end
            if idx <= 1 then
                restore_slot(v, SLOT.plate_position)
                return
            end
            if v ~= plate.pos_veh then
                -- the positions are the kit of the car License plate was opened in
                L.menu_notice("Open License plate again in this vehicle", 2)
                return
            end
            local it = plate.pos_hash[idx - 1]
            if it ~= nil then
                set_slot(v, SLOT.plate_position, it)
                verify_later(v, SLOT.plate_position, it, "Plate position")
            end
        end,
    })
    page:toggle({
        label = "Front plate",
        id = "front_plate",
        default = false,
        help = "Shows a front plate (fits the car's front plate holder; off puts the car's own back).",
        on_enable = function(_row)
            plate.front_veh = nil
        end,
        on_tick = function(_dt: number, _row)
            local v = L.vehicle()
            if v ~= plate.front_veh then
                if plate.front_veh ~= nil and L.exists(plate.front_veh) then
                    front_plate_apply(plate.front_veh, false)
                end
                plate.front_veh = v
                if v ~= nil then
                    front_plate_apply(v, true)
                end
            end
        end,
        on_disable = function(_row)
            local v = plate.front_veh
            if v ~= nil and L.exists(v) then
                front_plate_apply(v, false)
            end
            plate.front_veh = nil
        end,
    })
end

----------------------------------------------------------------------------- section

function S.init(Lapi: any)
    L = Lapi
    parse_slots()
    build_paint()
    build_paint_shop()
    build_customize()
    build_customize_list()
    build_plate()

    use_shared()

    -- for other sections: the game name of a mod item, and Reset look to stock on a car
    L.veh_custom = {
        part_name = part_name,
        restore_all = function(v: string): number
            return restore_all(v)
        end,
    }
    -- Weapon > Gun modes "Paint": colour index 0..140 on any vehicle handle (script tick only).
    if type(L.shared) ~= "table" then
        L.shared = {}
    end
    L.shared.vehicle_paint = function(v: string, idx: number): boolean
        if type(v) ~= "string" or not L.exists(v) then
            return false
        end
        local i = math.clamp(math.floor(tonumber(idx) or 0), 0, 140)
        if v == L.vehicle() then
            return paint_index(v, i)
        end
        -- somebody else's car: not remembered (it must not push your car's stock parts out of the memory)
        local res = false
        local function run()
            res = paint_index(v, i)
        end
        if V ~= nil and type(V.with_memory_off) == "function" then
            V.with_memory_off(run)
        else
            remember_off = true
            pcall(run)
            remember_off = false
        end
        return res
    end

    L.on_disable_all(function()
        tmpl.smoke = 1
        if rows.smoke ~= nil then
            rows.smoke.value = 1 -- a list row on a page that may be on screen (not a toggle)
        end
        smoke_stop()
    end)
end

function S.on_tick(_dt: number)
    if name_queue_n > 0 and not pcall(drain_names, 150) then
        begin_names(0)
    end
    if (tmpl.smoke or 1) <= 1 and #smoke.fx == 0 then
        return
    end
    local ok, err = pcall(smoke_tick, L.vehicle())
    if not ok then
        L.log_once("vc_smoke_tick", "vehicle_custom: tyre smoke failed: " .. L.err_text(err))
        tmpl.smoke = 1
        if rows.smoke ~= nil then
            rows.smoke.value = 1
        end
        smoke_stop()
    end
end

function S.on_unload(_reason: string)
    smoke_stop()
    if L ~= nil and type(L.shared) == "table" then
        L.shared.vehicle_paint = nil
    end
end

return S
