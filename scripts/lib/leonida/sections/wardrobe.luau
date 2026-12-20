-- Leonida Menu (PC) - section wardrobe: v0.7 Outfit Menu, Wardrobe Menu (43,652-item clothing catalogue,
-- Game Ready Outfits, worn items, preview on me, wardrobe cam), Outfit Preset Menu (20 slots, Jason / Lucia),
-- Outfit Options Menu (lock outfit, keep look + accessories, random outfit every), ready outfits, Face
-- Editor (545 Lucia / 849 Jason faces, Reset face), skin tone (131), Reset my outfit.
--
-- Contract: docs/CORE_API.md. Rows: docs/v07/spec_v07.json. Row-by-row notes: docs/sections_v07/wardrobe.md.
--
-- How the PC build dresses peds (all proven on GTA VI 1.0.2.1 by VISE, docs/luau-cookbook.md):
--  * A look is an outfit collection: MISC::_COPY_PED_OUTFIT_TO_COLLECTION, VISE::_GET_OUTFIT_COLLECTION_ITEM
--    ("0x<variant><item>"), MISC::_INSERT_OUTFIT_COLLECTION_ITEM / _REMOVE_..., VISE::_LOAD_OUTFIT_COLLECTION,
--    MISC::_GET_APPEARANCE_OF_OUTFIT_COLLECTION + _HAS_OUTFIT_REQUEST_LOADED + INVENTORY::_APPLY_INVENTORY_ITEM_TO_PED.
--  * A collection only takes clothes the game has loaded. Every catalogue item belongs to a product, and a
--    product is a (model, outfit) pair (product key = model joaat << 32 | outfit hash), so the item is
--    streamed with VISE::_REQUEST_MODEL_OUTFIT(model key64, outfit) first: no NPC wearing it is needed.
--  * Faces: a v0.7 face is a head item + an eyes item of the catalogue (the "head key64" of LDT group 17 is
--    eyes << 32 | head); they are streamed through the donor's outfit and swapped into your look.
--
-- Rules kept here: no natives in init or at module top level; every native written literally and
-- pcall-wrapped; nothing saves the game (no wardrobe grants, no stat or save natives); waits only in jobs.
-- Data catalogues are loaded on the first open of a page (require inside pcall), never at menu start.

local PADX = require("leonida/pad") -- controller reads with the helper fallback
local S = {}
local L: any = nil

----------------------------------------------------------------------------- constants

local JASON = 0x072B3FF4 -- joaat("player_jason")
local LUCIA = 0xD058819F -- joaat("player_lucia")
local ZERO16 = string.rep("\0", 16)
local NO_ITEM = "0x0000000000000000"
local DEFAULT_VARIANT = "44E21C90" -- the "Default" variant word (clothing_names tags; police uniform pieces)
local NO_KEY = "0000000000000000"
local BODY_LUCIA = "0x6B13B6B43F959856" -- vise-validate: model-hash (player_story000_00, Lucia)
local BODY_JASON = "0xFBF1DAE41545B75D" -- vise-validate: model-hash (player_story000_01, Jason)
local MAX_TARGETS = 16

-- Item types of the Wardrobe Menu (v0.7 string table 0x1539a0), param = type << 16.
local TYPES = { "Hair", "Face", "Head & Eyes", "Tops", "Bottoms", "Feet", "Accessories", "Tattoos", "Body Hair", "Effects" }
-- What the wardrobe cam looks at for each type.
local TYPE_FOCUS = { "face", "face", "face", "upper", "legs", "feet", "upper", "upper", "upper", "full" }
local FOCUS = {
    face = { d = 0.85, z = 0.62 },
    upper = { d = 1.35, z = 0.30 },
    legs = { d = 1.6, z = -0.45 },
    feet = { d = 1.3, z = -0.80 },
    full = { d = 2.8, z = 0.0 },
}

-- Tag groups for worn items, in the order they are tested (an item goes to its first group).
-- Tags: VISE cookbook "Reading an Outfit Collection's Items" + the v0.7 category names.
local GROUPS = {
    { name = "Head & Eyes", fixed = true, tags = { "head", "heads", "eyes", "teeth", "skin" } },
    { name = "Hair", tags = { "hair", "hairstyles", "hair_styles", "hairaccessories", "hair_accessories" } },
    { name = "Body Hair", tags = { "stubble", "beards", "beard", "mustaches", "mustache", "brows", "lashes", "bodyhair", "body_hair", "chops" } },
    { name = "Make-up", tags = { "makeup", "make_up" } },
    { name = "Piercings", tags = { "piercings", "piercing" } },
    { name = "Tattoos", tags = { "tattoos", "tattoo" } },
    {
        name = "Tops",
        clothes = true,
        tags = {
            "tops", "tshirts", "t_shirts", "shirts", "tanktops", "tank_tops", "basetops", "base_tops", "sweatshirts", "hoodies",
            "jackets", "gilets", "coats", "bodices", "dresses", "fullbody", "full_body", "bodysuit", "costume", "swimsuits",
            "bikini", "bras", "lingerie", "outerwear",
        },
    },
    { name = "Bottoms", clothes = true, tags = { "bottoms", "basebottoms", "base_bottoms", "shorts", "skirts", "pants", "trousers", "jeans", "underwear" } },
    { name = "Shoes", clothes = true, tags = { "shoes", "footwear", "socks", "boots" } },
    {
        name = "Accessories",
        clothes = true,
        accessories = true,
        tags = {
            "accessories", "hats", "headwear", "glasses", "sunglasses", "eyewear", "goggles", "headphones", "helmets", "bandanas",
            "neckwear", "masks", "gloves", "bags", "backpacks", "bagstraps", "belts", "holsters", "necklaces", "bracelets",
            "watches", "anklets", "earrings", "rings", "jewellery", "jewelry", "badges", "dogtags", "suspenders", "aprons",
        },
    },
}

-- Body items always stay (cookbook: a copy without its body makes the ped lose its head).
local BODY_TAGS = { "head", "heads", "eyes", "teeth", "skin", "hair", "hairstyles", "stubble" }
-- The face of the Face Editor: head and eyes (v0.7 head key = eyes << 32 | head).
local FACE_TAGS = { "head", "heads", "eyes" }

local RANDOM_EVERY = { "Off", "5 s", "10 s", "30 s" }
local RANDOM_EVERY_S = { 0, 5, 10, 30 }

-- Pages where the wardrobe cam is shown (only while the menu is open on one of them).
local CAM_PAGES = {
    wardrobe = true,
    wardrobe_items = true,
    worn_items = true,
    game_ready_outfits = true,
    ready_outfits = true,
    face_editor = true,
    face_presets = true,
}

----------------------------------------------------------------------------- state

local rows: any = {}
local outfit_busy = false
local undo: any = nil -- { ped, coll }
local orig_look: { [string]: number } = {} -- ped -> its look before the menu's first change (Reset my outfit)
local orig_order: { string } = {}
local lock: any = nil -- { ped, coll, items, sig, next, until_self }
local variant_of: { [string]: string } = {} -- item (8 hex) -> variant (8 hex) seen in a look
local variant_n = 0
local seen_outfits: { [string]: { number } } = {} -- model key -> outfit hashes seen on it
-- outfits seen per model: dirty (to store), saved_at (next store allowed), loaded, ver (bumped on every new outfit)
local seen_st = { dirty = false, saved_at = 0, loaded = false, ver = 0 }
local slots_status = "empty"
local worn_off: { [string]: { [string]: any } } = {} -- ped -> item -> entry taken off on Worn items
local pv: any = nil -- preview on me: { ped, coll, key }
local face = { state = "Original", prev = nil :: { string }?, ped = nil :: string? }
local skin_orig: any = nil -- { ped, items }
local cam = { h = nil :: number?, yaw = 0, zoom = 1, focus = "full", shown = false, off_pending = false }
local rand_next = 0
-- What the dynamic pages hold now, so reopening one (Back, menu reopened) does not rebuild it:
-- face = "lucia" / "jason" (face_presets), items = item type of wardrobe_items (-1 = none),
-- gro = Game Ready Outfits group on ready_outfits (0 = none / the model's own ready outfits).
local built = { face = "", items = -1, gro = 0 }
local skin_want = { v = 0, at = 0, done = 0 } -- Skin tone slider: wanted value, when to apply, last applied

----------------------------------------------------------------------------- small helpers

local function now(): number
    return L.time()
end

local function notify(msg: string)
    L.notify(msg)
end

local function icon(h: number): string?
    -- row icons: the core / look owner maps v0.7 icon hashes to glyphs; none without a hook. The same
    -- hook names the other sections try (fun_guards: icon_glyph / icon_for / icon; model_anim: L.icons map).
    local hex = string.format("0x%x", h)
    for _, hook in ipairs({ "icon_glyph", "icon_for", "icon" }) do
        local fn = L[hook]
        if type(fn) == "function" then
            local ok, g = pcall(fn, if hook == "icon_glyph" then hex else h)
            if ok and type(g) == "string" and g ~= "" then
                return g
            end
        end
    end
    local map = L.icons
    if type(map) == "table" then
        local g = map[hex] or map[h]
        if type(g) == "string" and g ~= "" then
            return g
        end
    end
    return nil
end

local function up(s: any): string
    local t = tostring(s or "")
    if string.match(t, "^0[xX]") then
        return "0x" .. string.upper(string.sub(t, 3))
    end
    return string.upper(t)
end

local function hex32(n: number): string
    return string.format("%08X", n % 4294967296)
end

local function dist3(ax: number, ay: number, az: number, bx: number, by: number, bz: number): number
    local dx, dy, dz = ax - bx, ay - by, az - bz
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function model_of(e: string?): string?
    if e == nil then
        return nil
    end
    local ok, m = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", e)
    if ok and type(m) == "string" and m ~= NO_ITEM then
        return up(m)
    end
    return nil
end

local function is_ped(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_PED", "h->b", e)
    return ok and yes == true
end

local function is_human(p: string): boolean
    local ok, yes = pcall(vise.native.call, "PED::IS_PED_HUMAN", "h->b", p)
    return not ok or yes ~= false
end

local function is_dead(p: string): boolean
    local ok, yes = pcall(vise.native.call, "PED::IS_PED_DEAD_OR_DYING", "h,b->b", p, true)
    return ok and yes == true
end

local function on_foot(p: string): boolean
    local ok, yes = pcall(vise.native.call, "PED::IS_PED_ON_FOOT", "h->b", p)
    return not ok or yes ~= false
end

-- Persistent-character hash of a ped (Jason / Lucia), or 0.
local function char_of(p: string?): number
    if p == nil or not L.exists(p) then
        return 0
    end
    local ok, pc = pcall(vise.native.call, "PERSCHAR::_GET_PERSCHAR_INDEX_FROM_PED_INDEX", "h->h", p)
    if ok and L.handle_ok(pc) then
        local ok2, ch = pcall(vise.native.call, "PERSCHAR::_GET_PERSCHAR_INFO_HASH", "h->u32", pc)
        if ok2 and (ch == JASON or ch == LUCIA) then
            return ch
        end
    end
    return 0
end

-- The ped the game has for a story character now (nil when the game parked it).
local function story_ped(ch: number): string?
    local ok, pc = pcall(vise.native.call, "PERSCHAR::_QUERY_PERSCHAR_INDEX_FROM_HASH", "u32->h", ch)
    if not ok or not L.handle_ok(pc) then
        return nil
    end
    local ok2, p = pcall(vise.native.call, "PERSCHAR::_GET_PERSCHAR_PED_INDEX", "h->h", pc)
    if ok2 and L.exists(p) then
        return p
    end
    return nil
end

local function char_name(ch: number): string
    if ch == JASON then
        return "Jason"
    elseif ch == LUCIA then
        return "Lucia"
    end
    return "your character"
end

local function distance_to(e: string): number
    local ax, ay, az = L.coords()
    local bx, by, bz = L.coords(e)
    if ax == nil or bx == nil then
        return math.huge
    end
    return dist3(ax :: number, ay :: number, az :: number, bx :: number, by :: number, bz :: number)
end

local function store_get(name: string): any
    local ok, v = pcall(L.store_get, name)
    if ok then
        return v
    end
    return nil
end

local function store_set(name: string, v: any): boolean
    local ok, done = pcall(L.store_set, name, v)
    return ok and done ~= false
end

-- Start of every line of a "\n"-joined blob (built once per blob).
local line_index: { [string]: { number } } = {}
local function line_of(blob_id: string, blob: string, i: number): string?
    local idx = line_index[blob_id]
    if idx == nil then
        idx = { 1 }
        local pos = 1
        while true do
            local e = string.find(blob, "\n", pos, true)
            if e == nil then
                break
            end
            table.insert(idx, e + 1)
            pos = e + 1
        end
        line_index[blob_id] = idx
    end
    local st = idx[i]
    if st == nil then
        return nil
    end
    local nx = idx[i + 1]
    return string.sub(blob, st, if nx ~= nil then nx - 2 else #blob)
end

----------------------------------------------------------------------------- data (lazy)

local mods: { [string]: any } = {}
local function data(name: string): any
    local m = mods[name]
    if m ~= nil then
        return if m == false then nil else m
    end
    local ok, mod = false, nil
    if name == "cloth_0" then
        ok, mod = pcall(require, "leonida/sections/data/cloth_0")
    elseif name == "cloth_1" then
        ok, mod = pcall(require, "leonida/sections/data/cloth_1")
    elseif name == "cloth_2" then
        ok, mod = pcall(require, "leonida/sections/data/cloth_2")
    elseif name == "cloth_3" then
        ok, mod = pcall(require, "leonida/sections/data/cloth_3")
    elseif name == "cloth_4" then
        ok, mod = pcall(require, "leonida/sections/data/cloth_4")
    elseif name == "cloth_5" then
        ok, mod = pcall(require, "leonida/sections/data/cloth_5")
    elseif name == "cloth_6" then
        ok, mod = pcall(require, "leonida/sections/data/cloth_6")
    elseif name == "cloth_7" then
        ok, mod = pcall(require, "leonida/sections/data/cloth_7")
    elseif name == "cloth_8" then
        ok, mod = pcall(require, "leonida/sections/data/cloth_8")
    elseif name == "cloth_9" then
        ok, mod = pcall(require, "leonida/sections/data/cloth_9")
    elseif name == "cloth_prod" then
        ok, mod = pcall(require, "leonida/sections/data/cloth_prod")
    elseif name == "cloth_names" then
        ok, mod = pcall(require, "leonida/sections/data/cloth_names")
    elseif name == "outfit_gro" then
        ok, mod = pcall(require, "leonida/sections/data/outfit_gro")
    elseif name == "face_data" then
        ok, mod = pcall(require, "leonida/sections/data/face_data")
    end
    if not ok or type(mod) ~= "table" then
        L.log_once("wardrobe.data." .. name, "wardrobe: data " .. name .. " not loaded: " .. L.err_text(mod))
        mods[name] = false
        return nil
    end
    mods[name] = mod
    return mod
end

-- Product pi (0-based): model key64 ("0x...", nil when unknown on PC), outfit hash.
local function product(pi: number): (string?, number)
    local P = data("cloth_prod")
    if P == nil or pi < 0 or pi >= (P.COUNT or 0) then
        return nil, 0
    end
    local rec = string.sub(P.PROD, pi * 24 + 1, pi * 24 + 24)
    local key = string.sub(rec, 1, 16)
    local outfit = tonumber(string.sub(rec, 17, 24), 16) or 0
    return (if key == NO_KEY then nil else "0x" .. key), outfit
end

local function product_label(pi: number): string
    local P = data("cloth_prod")
    if P == nil then
        return "Product " .. tostring(pi)
    end
    return line_of("prod", P.LABEL, pi + 1) or ("Product " .. tostring(pi))
end

local function lookup(blob: string?, key8: string): string?
    if blob == nil then
        return nil
    end
    local p = string.find(blob, "\n" .. key8 .. "=", 1, true)
    if p == nil then
        return nil
    end
    local e = string.find(blob, "\n", p + 1, true)
    return string.sub(blob, p + 10, (e or (#blob + 1)) - 1)
end

local function item_name(low8: string): string?
    local N = data("cloth_names")
    return if N ~= nil then lookup(N.NAMES, low8) else nil
end

local function variant_name(v8: string): string
    local N = data("cloth_names")
    return (if N ~= nil then lookup(N.TAGS, v8) else nil) or ("variant " .. v8)
end

-- Categories of an item type: { name, s (first record, 0-based), n }.
local cat_cache: { [number]: any } = {}
local function cats_of(t: number): { any }?
    local c = cat_cache[t]
    if c ~= nil then
        return c
    end
    local D = data("cloth_" .. tostring(t))
    if D == nil then
        return nil
    end
    local out = {}
    local s = 0
    for line in string.gmatch(D.CATS, "[^\n]+") do
        local name, n = string.match(line, "^(.-)\t(%d+)$")
        if name ~= nil then
            local cnt = tonumber(n) or 0
            table.insert(out, { name = name, s = s, n = cnt, t = t })
            s += cnt
        end
    end
    cat_cache[t] = out
    return out
end

local function cat_record(cat: any, i: number): (number, string)
    local D = data("cloth_" .. tostring(cat.t))
    local off = (cat.s + i - 1) * 11
    local rec = string.sub(D.ITEMS, off + 1, off + 11)
    return tonumber(string.sub(rec, 1, 3), 16) or 0, string.sub(rec, 4, 11)
end

-- Colour position of every record of a category (k = colour, m = colours of the product, st = run start).
local function cat_runs(cat: any): any
    if cat.runs ~= nil then
        return cat.runs
    end
    local D = data("cloth_" .. tostring(cat.t))
    local k, m, st = {}, {}, {}
    local prev = ""
    local start = 1
    for i = 1, cat.n do
        local off = (cat.s + i - 1) * 11
        local p = string.sub(D.ITEMS, off + 1, off + 3)
        if p ~= prev then
            if i > 1 then
                for j = start, i - 1 do
                    m[j] = i - start
                end
            end
            start = i
            prev = p
        end
        k[i] = i - start + 1
        st[i] = start
    end
    for j = start, cat.n do
        m[j] = cat.n - start + 1
    end
    cat.runs = { k = k, m = m, st = st }
    return cat.runs
end

local function short(s: string, n: number): string
    if #s <= n then
        return s
    end
    return string.sub(s, 1, n - 2) .. ".."
end

-- The list items of a category: built on demand (labels are only made for what is shown).
local function cat_items(cat: any): any
    if cat.proxy ~= nil then
        return cat.proxy
    end
    local proxy = {}
    setmetatable(proxy, {
        __len = function(): number
            return cat.n
        end,
        __index = function(t: any, i: any): any
            if type(i) ~= "number" or i < 1 or i > cat.n then
                return nil
            end
            local pi, low = cat_record(cat, i)
            local label = item_name(low)
            if label == nil then
                local runs = cat_runs(cat)
                local pl = product_label(pi)
                local cut = string.find(pl, " - ", 1, true)
                if cut ~= nil then
                    pl = string.sub(pl, 1, cut - 1)
                end
                label = short(pl, 18) .. " #" .. tostring(runs.k[i])
            end
            rawset(t, i, label)
            return label
        end,
    })
    cat.proxy = proxy
    return proxy
end

-- True when item `low8` is one of the category's records.
local function in_cat(cat: any, low8: string): boolean
    local D = data("cloth_" .. tostring(cat.t))
    if D == nil then
        return false
    end
    local first = cat.s * 11 + 1
    local last = (cat.s + cat.n) * 11
    local pos = first
    for _ = 1, 64 do
        local p = string.find(D.ITEMS, low8, pos, true)
        if p == nil or p > last then
            return false
        end
        if (p - first) % 11 == 3 then
            return true
        end
        pos = p + 1
    end
    return false
end

----------------------------------------------------------------------------- peds around you

-- Peds near the player, nearest first (never the player). The game's list (GET_PED_NEARBY_PEDS fills a
-- script array: count at +0x08, 16-byte entries from +0x28, VISE re-deep notes), or GET_CLOSEST_PED
-- around the player when that list cannot be read. Capped.
local function nearby_peds(radius: number, max: number, filter: ((string) -> boolean)?): { string }
    local me = L.ped()
    local mx, my, mz = L.coords(me)
    if me == nil or mx == nil then
        return {}
    end
    local found: { any } = {} -- { h = handle, d = distance }
    local seen: { [string]: boolean } = {}
    local cap = math.max(max * 2, 32)
    local function accept(e: string)
        if #found >= cap or seen[e] or e == me or not L.handle_ok(e) then
            return
        end
        seen[e] = true
        if not L.exists(e) or not is_ped(e) then
            return
        end
        local okp, isp = pcall(vise.native.call, "PED::IS_PED_A_PLAYER", "h->b", e)
        if okp and isp == true then
            return
        end
        local x, y, z = L.coords(e)
        if x == nil then
            return
        end
        local d = dist3(mx :: number, my :: number, mz :: number, x :: number, y :: number, z :: number)
        if d > radius then
            return
        end
        if filter ~= nil and not filter(e) then
            return
        end
        table.insert(found, { h = e, d = d })
    end
    local managed = false
    local out = buffer.create(64)
    local ok = pcall(vise.native.call, "PED::GET_PED_NEARBY_PEDS", "h,buf,i32->", me, out, -1)
    if ok and type(vise.memory) == "table" and type(vise.memory.read) == "function" then
        local lo, hi = buffer.readu32(out, 0), buffer.readu32(out, 4)
        if hi ~= 0 or lo >= 0x10000 then
            local addr = hi * 4294967296 + lo
            local okh, head = pcall(vise.memory.read, addr, 0x28)
            if okh and head ~= nil then
                local count = buffer.readu32(head :: buffer, 0x08)
                local esize = buffer.readu32(head :: buffer, 0x10)
                if esize == 16 and buffer.readu32(head :: buffer, 0x14) == 0 and count <= 64 then
                    managed = true
                    if count > 0 then
                        local oka, arr = pcall(vise.memory.read, addr + 0x28, count * 16)
                        if oka and arr ~= nil then
                            local list: { string } = {}
                            for i = 0, count - 1 do
                                table.insert(list, buffer.readstring(arr :: buffer, i * 16, 16))
                            end
                            for _, e in ipairs(list) do
                                accept(e)
                            end
                        else
                            managed = false
                        end
                    end
                end
            end
        end
    end
    if not managed then
        local r = radius * 0.6
        for i = -1, 7 do
            local px, py = mx :: number, my :: number
            if i >= 0 then
                px += r * math.cos(i * 0.785398)
                py += r * math.sin(i * 0.785398)
            end
            local ob = buffer.create(16)
            local okc, got = pcall(vise.native.call, "PED::GET_CLOSEST_PED", "v3,f32,b,b,buf,b,b,b,b->b", px, py, mz, radius * 0.5, true, true, ob, false, false, false, false)
            if okc and got == true then
                accept(buffer.readstring(ob, 0, 16))
            end
        end
    end
    table.sort(found, function(a, b)
        return a.d < b.d
    end)
    local res = {}
    for i = 1, math.min(max, #found) do
        table.insert(res, found[i].h)
    end
    return res
end

local function nearest_ped(radius: number): string?
    local list = nearby_peds(radius, 1, function(p: string): boolean
        return not is_dead(p) and is_human(p)
    end)
    return list[1]
end

----------------------------------------------------------------------------- other sections' peds

local function shared_fn(name: string): any
    local sh = L.shared
    if type(sh) == "table" and type(sh[name]) == "function" then
        return sh[name]
    end
    return nil
end

local function peds_from(name: string, tags: { string }): { string }
    local out: { string } = {}
    local seen: { [string]: boolean } = {}
    local fn = shared_fn(name)
    if fn ~= nil then
        local ok, list = pcall(fn)
        if ok and type(list) == "table" then
            for _, h in ipairs(list) do
                if type(h) == "string" and not seen[h] and L.exists(h) and is_ped(h) then
                    seen[h] = true
                    table.insert(out, h)
                end
            end
        end
        return out
    end
    for _, tag in ipairs(tags) do
        for _, h in ipairs(L.tracked(tag)) do
            if not seen[h] and is_ped(h) then
                seen[h] = true
                table.insert(out, h)
            end
        end
    end
    return out
end

local function bodyguards(): { string }
    return peds_from("bodyguards", { "fun.guard", "bodyguard", "bodyguards", "guard", "guards", "fun_guard", "fun_guards", "fun_bodyguard" })
end

-- The Bodyguard Menu's API (fun_guards.luau publishes L.shared.guards): wardrobe_targets(param),
-- note_outfit(handle, label).
local function guards_api(): any
    local sh = L.shared
    if type(sh) == "table" and type(sh.guards) == "table" then
        return sh.guards
    end
    return nil
end

-- Peds picked in the Inspector (Peds Menu). The inspector section publishes L.shared.inspector_selected()
-- (or L.shared.inspector.selected()).
local function inspector_selected(): { string }
    local fn = shared_fn("inspector_selected")
    if fn == nil and type(L.shared) == "table" and type(L.shared.inspector) == "table" and type(L.shared.inspector.selected) == "function" then
        fn = L.shared.inspector.selected
    end
    local out = {}
    if fn ~= nil then
        local ok, list = pcall(fn)
        if ok and type(list) == "table" then
            for _, h in ipairs(list) do
                if type(h) == "string" and L.exists(h) and is_ped(h) and #out < MAX_TARGETS then
                    table.insert(out, h)
                end
            end
        end
    end
    return out
end

-- Who a page dresses. param: nil = you; a ped handle; { ped = h }; { peds = { h } }; or the v0.7 numbers:
-- 0x20000 / 0x100000 = every bodyguard, (0x11 + n) << 16 = bodyguard n (0-based).
local function targets_of(param: any): ({ string }, boolean)
    local me = L.ped()
    local list: { string } = {}
    if param == nil then
        return (if me ~= nil then { me :: string } else {}), true
    end
    if type(param) == "string" then
        list = { param }
    elseif type(param) == "table" then
        if type(param.ped) == "string" then
            list = { param.ped }
        elseif type(param.peds) == "table" then
            list = param.peds
        else
            return (if me ~= nil then { me :: string } else {}), true
        end
    elseif type(param) == "number" then
        local k = math.floor(param / 65536)
        if k ~= 0x2 and k ~= 0x10 and k < 0x11 then
            return (if me ~= nil then { me :: string } else {}), true
        end
        -- the Bodyguard Menu resolves its own params (0x20000 = its "Guard to dress" slider)
        local api = guards_api()
        local got = false
        if api ~= nil and type(api.wardrobe_targets) == "function" then
            local ok, l = pcall(api.wardrobe_targets, param)
            if ok and type(l) == "table" then
                list = l
                got = true
            end
        end
        if not got then
            local guards = bodyguards()
            if k == 0x2 or k == 0x10 then
                list = guards
            else
                local g = guards[k - 0x11 + 1]
                list = if g ~= nil then { g } else {}
            end
        end
    end
    local out: { string } = {}
    for _, h in ipairs(list) do
        if type(h) == "string" and L.exists(h) and #out < MAX_TARGETS then
            table.insert(out, h)
        end
    end
    local self_only = #out == 1 and out[1] == me
    return out, self_only
end

local function ward_targets(): ({ string }, boolean)
    return targets_of(L.page_param("wardrobe"))
end

-- Called by `visible` every tick: decided from the param alone (no guard lookups, no natives
-- beyond the per-tick cached player ped).
local function dressing_self(): boolean
    local p = L.page_param("wardrobe")
    if p == nil then
        return true
    end
    if type(p) == "number" then
        local k = math.floor(p / 65536)
        return k ~= 0x2 and k ~= 0x10 and k < 0x11
    end
    local me = L.ped()
    if type(p) == "string" then
        return p == me
    end
    if type(p) == "table" then
        if type(p.ped) == "string" then
            return p.ped == me
        elseif type(p.peds) == "table" then
            return #p.peds == 1 and p.peds[1] == me
        end
    end
    return true
end

----------------------------------------------------------------------------- outfit collections

-- Collection handles: generation in the high 16 bits, slot in the low 16 (0xFFFF = none); kept signed.
local function as_i32(c: number): number
    if c >= 2147483648 then
        return c - 4294967296
    end
    return c
end

local function coll_ok(c: any): boolean
    return type(c) == "number" and c ~= 0 and (c % 65536) ~= 65535
end

local function coll_new(): number?
    local ok, c = pcall(vise.native.call, "MISC::_REQUEST_OUTFIT_COLLECTION", "->u32")
    if ok and coll_ok(c) then
        return as_i32(c)
    end
    return nil
end

local function coll_release(c: number?)
    if c ~= nil then
        pcall(vise.native.call, "MISC::_RELEASE_OUTFIT_COLLECTION", "i32->", c)
    end
end

local function coll_copy(p: string): number?
    local c = coll_new()
    if c == nil then
        return nil
    end
    local ok, done = pcall(vise.native.call, "MISC::_COPY_PED_OUTFIT_TO_COLLECTION", "h,i32->b", p, c)
    if ok and done == true then
        return c
    end
    coll_release(c)
    return nil
end

local function learn_variant(item: string)
    local digits = string.sub(item, 3)
    if #digits ~= 16 then
        return
    end
    local low = string.sub(digits, 9, 16)
    if variant_of[low] == nil then
        if variant_n >= 4096 then
            return
        end
        variant_n += 1
    end
    variant_of[low] = string.sub(digits, 1, 8)
end

-- Every item of a collection, each as "0x<variant><item>" (the form the insert takes back).
local function coll_items(c: number): { string }
    local out = {}
    for i = 0, 255 do
        local ok, item = pcall(vise.native.call, "VISE::_GET_OUTFIT_COLLECTION_ITEM", "i32,i32->u64", c, i)
        if not ok or type(item) ~= "string" or item == NO_ITEM then
            break
        end
        local it = up(item)
        learn_variant(it)
        table.insert(out, it)
    end
    return out
end

local function coll_insert(c: number, item: string): boolean
    local ok, done = pcall(vise.native.call, "MISC::_INSERT_OUTFIT_COLLECTION_ITEM", "i32,u64->b", c, item)
    return ok and done == true
end

local function item_low(item: string): number
    return tonumber(string.sub(item, -8), 16) or 0
end

local function item_low8(item: string): string
    return string.upper(string.sub(item, -8))
end

local function item_variant8(item: string): string
    local digits = string.sub(item, 3)
    return string.upper(string.sub(digits, 1, #digits - 8))
end

local function coll_remove_item(c: number, item: string): boolean
    local ok, done = pcall(vise.native.call, "MISC::_REMOVE_OUTFIT_COLLECTION_ITEM", "i32,u32->b", c, item_low(item))
    return ok and done == true
end

-- Takes out every item carrying `tag` (one per call, false once none is left). Returns how many.
local function coll_remove_tag(c: number, tag: string): number
    local h = vise.joaat(tag)
    local n = 0
    for _ = 1, 64 do
        local ok, done = pcall(vise.native.call, "MISC::_REMOVE_OUTFIT_COLLECTION_ITEMS_WITH_TAG", "i32,u32->b", c, h)
        if not ok or done ~= true then
            break
        end
        n += 1
    end
    return n
end

-- Items of a list that carry any of the tags (one scratch collection).
local function tagged(items: { string }, tags: { string }): { [string]: boolean }
    local out: { [string]: boolean } = {}
    local c = coll_new()
    if c == nil then
        return out
    end
    local put = 0
    for _, it in ipairs(items) do
        if coll_insert(c :: number, it) then
            put += 1
        end
    end
    if put == 0 then
        coll_release(c)
        return out
    end
    for _, tag in ipairs(tags) do
        coll_remove_tag(c :: number, tag)
    end
    local left: { [string]: boolean } = {}
    for _, it in ipairs(coll_items(c :: number)) do
        left[it] = true
    end
    coll_release(c)
    for _, it in ipairs(items) do
        if not left[it] then
            out[it] = true
        end
    end
    return out
end

local function strip_groups(c: number, only_clothes: boolean, names: { [string]: boolean }?): number
    local n = 0
    for _, g in ipairs(GROUPS) do
        if (only_clothes and g.clothes) or (names ~= nil and names[g.name]) then
            for _, tag in ipairs(g.tags) do
                n += coll_remove_tag(c, tag)
            end
        end
    end
    return n
end

local function keep_items(c: number, keep: { [string]: boolean })
    local now_in: { [string]: boolean } = {}
    for _, it in ipairs(coll_items(c)) do
        now_in[it] = true
    end
    for it in pairs(keep) do
        if not now_in[it] then
            coll_insert(c, it)
        end
    end
end

-- Takes clothes groups (or the named groups) out of a collection; body items stay.
local function strip_safe(c: number, only_clothes: boolean, names: { [string]: boolean }?): number
    local body = tagged(coll_items(c), BODY_TAGS)
    local n = strip_groups(c, only_clothes, names)
    if n > 0 then
        keep_items(c, body)
    end
    return n
end

-- Loads a collection's look and puts it on the ped (job only). Releases `c` unless `keep`.
local function apply_coll(p: string, c: number, keep: boolean?): (boolean, string?)
    local ok, taken = pcall(vise.native.call, "VISE::_LOAD_OUTFIT_COLLECTION", "i32->b", c)
    if not ok or taken ~= true then
        if not keep then
            coll_release(c)
        end
        return false, (if ok then "The game refused it" else "Not possible right now")
    end
    local req: string? = nil
    local done = false
    local waited = 0
    while waited <= 6000 do
        if req == nil then
            local okr, r = pcall(vise.native.call, "MISC::_GET_APPEARANCE_OF_OUTFIT_COLLECTION", "i32->h", c)
            if okr and type(r) == "string" then
                req = r
            end
        end
        if req ~= nil then
            local okl, loaded = pcall(vise.native.call, "MISC::_HAS_OUTFIT_REQUEST_LOADED", "h->b", req)
            if okl and loaded == true then
                local oka, applied = pcall(vise.native.call, "INVENTORY::_APPLY_INVENTORY_ITEM_TO_PED", "h,h,b->b", p, req, false)
                done = oka and applied ~= false
                break
            end
        end
        L.wait(50)
        waited += 50
    end
    if not keep then
        coll_release(c)
    end
    if not done then
        return false, "Not possible right now"
    end
    return true, nil
end

-- Asks the game to stream one of a model's outfits (job). Returns the request (release it) or nil.
local function stream_outfit(model: string?, outfit: number, ms: number?): string?
    if model == nil or outfit == 0 then
        return nil
    end
    local ok, req = pcall(vise.native.call, "VISE::_REQUEST_MODEL_OUTFIT", "u64,u32->h", model, outfit)
    if not ok or type(req) ~= "string" or req == ZERO16 then
        return nil
    end
    local waited = 0
    local limit = ms or 8000
    while waited <= limit do
        local okl, yes = pcall(vise.native.call, "MISC::_HAS_OUTFIT_REQUEST_LOADED", "h->b", req)
        if okl and yes == true then
            break
        end
        L.wait(50)
        waited += 50
    end
    return req
end

local function release_req(req: string?)
    if req ~= nil then
        pcall(vise.native.call, "MISC::_RELEASE_OUTFIT_REQUEST", "h->", req)
    end
end

-- Puts a model's outfit on a ped (job only).
local function apply_model_outfit(p: string, model: string, outfit: number): (boolean, string?)
    local ok, req = pcall(vise.native.call, "VISE::_REQUEST_MODEL_OUTFIT", "u64,u32->h", model, outfit)
    if not ok or type(req) ~= "string" or req == ZERO16 then
        return false, "The game refused it"
    end
    local loaded = false
    local waited = 0
    while waited <= 10000 do
        local okl, yes = pcall(vise.native.call, "MISC::_HAS_OUTFIT_REQUEST_LOADED", "h->b", req)
        if okl and yes == true then
            loaded = true
            break
        end
        L.wait(50)
        waited += 50
    end
    local applied = false
    if loaded then
        local oka, r = pcall(vise.native.call, "INVENTORY::_APPLY_INVENTORY_ITEM_TO_PED", "h,h,b->b", p, req, false)
        applied = oka and r ~= false
    end
    L.wait(200)
    release_req(req)
    if not applied then
        return false, "Not possible right now"
    end
    return true, nil
end

local function equipped_outfit(p: string): number
    local ok, o = pcall(vise.native.call, "PED::_GET_EQUIPPED_OUTFIT_FOR_PED", "h->u32", p)
    if ok and type(o) == "number" then
        return o
    end
    return 0
end

local function look_items(p: string): { string }?
    local c = coll_copy(p)
    if c == nil then
        return nil
    end
    local items = coll_items(c)
    coll_release(c)
    return items
end

local function sig_of(items: { string }): string
    local t = table.clone(items)
    table.sort(t)
    return table.concat(t, ",")
end

----------------------------------------------------------------------------- guarded outfit changes

local function lock_refresh(p: string)
    if lock == nil or lock.ped ~= p then
        return
    end
    local c = coll_copy(p)
    if c ~= nil then
        coll_release(lock.coll)
        lock.coll = c
        lock.items = coll_items(c)
        lock.sig = sig_of(lock.items)
    end
end

local function snapshot(p: string)
    local c = coll_copy(p)
    if c == nil then
        return
    end
    if undo ~= nil then
        coll_release(undo.coll)
    end
    undo = { ped = p, coll = c }
end

-- The look a ped had before the menu's first change (Reset my outfit), kept for at most 8 peds.
local function remember_orig(p: string)
    if orig_look[p] ~= nil then
        return
    end
    local c = coll_copy(p)
    if c == nil then
        return
    end
    orig_look[p] = c
    table.insert(orig_order, p)
    while #orig_order > 8 do
        local old = table.remove(orig_order, 1)
        if old ~= nil then
            coll_release(orig_look[old])
            orig_look[old] = nil
        end
    end
end

-- Background jobs (preview undo, face reset, lock) wait for a running change instead of being dropped.
local function wait_free(ms: number): boolean
    local waited = 0
    while outfit_busy and waited < ms do
        L.wait(100)
        waited += 100
    end
    return not outfit_busy
end

-- Runs an outfit change on a ped as one guarded step (job). fn(p) -> ok, msg
local function outfit_change(p: string?, label: string, fn: (string) -> (boolean, string?), no_undo: boolean?): boolean
    if p == nil or not L.exists(p) then
        notify("Not possible right now")
        return false
    end
    if outfit_busy then
        notify("busy, try again")
        return false
    end
    outfit_busy = true
    if lock ~= nil then
        lock.until_self = now() + 8
    end
    remember_orig(p :: string)
    if not no_undo then
        snapshot(p :: string)
    end
    local ok, done, msg = pcall(fn, p :: string)
    outfit_busy = false
    if not ok then
        L.log(label .. " failed: " .. L.err_text(done))
        notify(label .. " failed (see vise.log)")
        return false
    end
    if done then
        L.wait(300)
        lock_refresh(p :: string)
    end
    if msg ~= nil then
        notify(msg)
    end
    return done == true
end

-- Their clothes on my body: the target's look without clothes, plus the clothes of `src`.
local function dress_from(p: string, src: string): (boolean, string?)
    local mine = coll_copy(p)
    if mine == nil then
        return false, "Not possible right now"
    end
    strip_safe(mine, true, nil)
    local theirs = coll_copy(src)
    if theirs == nil then
        coll_release(mine)
        return false, "Not possible right now"
    end
    local all = coll_items(theirs)
    local body = tagged(all, BODY_TAGS)
    strip_groups(theirs, true, nil)
    for _, it in ipairs(coll_items(theirs)) do
        body[it] = true
    end
    coll_release(theirs)
    local n = 0
    for _, it in ipairs(all) do
        if not body[it] and coll_insert(mine, it) then
            n += 1
        end
    end
    if n == 0 then
        coll_release(mine)
        return false, "No outfits"
    end
    return apply_coll(p, mine)
end

-- Creates a ped of `hash` at a point and finds it (VISE::_CREATE_PED does not return it). Job only.
local function spawn_ped(hash: string, x: number, y: number, z: number, heading: number, exclude_in: { [string]: boolean }?): (string?, string?)
    local exclude: { [string]: boolean } = {}
    for h, v in pairs(exclude_in or {}) do
        exclude[h] = v
    end
    for _, q in ipairs(nearby_peds(80, 64, nil)) do
        if model_of(q) == up(hash) then
            exclude[q] = true
        end
    end
    local taken = false
    for _ = 1, 40 do
        local ok, r = pcall(vise.native.call, "VISE::_CREATE_PED", "u64,v3,f32->i32", hash, x, y, z, heading)
        if not ok then
            return nil, "The game refused it"
        end
        if r == 1 then
            taken = true
            break
        elseif r == -1 then
            return nil, "The game refused it"
        end
        L.wait(0)
    end
    if not taken then
        return nil, "busy, try again"
    end
    local me = L.ped()
    local waited = 0
    while waited < 7000 do
        L.wait(100)
        waited += 100
        local ob = buffer.create(16)
        local ok, got = pcall(vise.native.call, "PED::GET_CLOSEST_PED", "v3,f32,b,b,buf,b,b,b,b->b", x, y, z, 3.0, true, true, ob, false, false, false, false)
        if ok and got == true then
            local cand = buffer.readstring(ob, 0, 16)
            if L.handle_ok(cand) and cand ~= me and not exclude[cand] and model_of(cand) == up(hash) then
                return cand, nil
            end
        end
        if waited % 500 == 0 then
            for _, q in ipairs(nearby_peds(80, 64, nil)) do
                if not exclude[q] and model_of(q) == up(hash) then
                    local qx, qy, qz = L.coords(q)
                    if qx ~= nil and dist3(qx :: number, qy :: number, qz :: number, x, y, z) <= 4 then
                        return q, nil
                    end
                end
            end
        end
    end
    return nil, "Not possible right now"
end

-- A hidden helper ped of a model, dressed by the game (job). Delete it with drop_helper.
local function helper_ped(model: string, near: string): (string?, string?)
    local ok_m, why = L.request_model(model, 8000)
    if not ok_m then
        return nil, tostring(why)
    end
    local x, y, z = L.coords(near)
    local fx, fy = L.forward(near)
    if x == nil or fx == nil then
        L.release_model(model)
        return nil, "Not possible right now"
    end
    local sx, sy, sz = (x :: number) - (fx :: number) * 4, (y :: number) - (fy :: number) * 4, z :: number
    local tmp, err = spawn_ped(model, sx, sy, sz, 0, { [near] = true })
    L.release_model(model)
    if tmp == nil then
        return nil, err
    end
    L.track(tmp :: string, "wardrobe_helper", true)
    pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", tmp, true)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", tmp, false, false, false)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", tmp, false)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", tmp, true, true)
    -- the game dresses a created ped about a second after it appears
    local waited = 0
    while waited < 2500 do
        L.wait(100)
        waited += 100
        if waited >= 1200 and equipped_outfit(tmp :: string) ~= 0 then
            break
        end
    end
    return tmp, nil
end

local function drop_helper(h: string?)
    if h ~= nil then
        L.untrack(h)
        L.delete(h)
    end
end

----------------------------------------------------------------------------- ready outfits (seen per model)

local function note_outfit(model: string?, outfit: number)
    if model == nil or outfit == 0 then
        return
    end
    local list = seen_outfits[model]
    if list == nil then
        local n = 0
        for _ in pairs(seen_outfits) do
            n += 1
        end
        if n >= 40 then
            return
        end
        list = {}
        seen_outfits[model] = list
    end
    if table.find(list, outfit) == nil and #list < 12 then
        table.insert(list, outfit)
        seen_st.dirty = true
        seen_st.ver += 1
    end
end

local function load_seen()
    if seen_st.loaded then
        return
    end
    seen_st.loaded = true
    local st = store_get("outfits_seen")
    if type(st) ~= "table" then
        return
    end
    for model, list in pairs(st) do
        if type(model) == "string" and type(list) == "table" then
            for _, o in ipairs(list) do
                if type(o) == "number" then
                    note_outfit(model, o)
                end
            end
        end
    end
    seen_st.dirty = false
end

local function save_seen()
    if not seen_st.dirty or now() < seen_st.saved_at then
        return
    end
    seen_st.saved_at = now() + 60
    seen_st.dirty = false
    store_set("outfits_seen", seen_outfits)
end

-- A random outfit of the ped's own model: the game dresses a hidden helper of the model at random; its
-- clothes go on the ped (body and face stay).
local function random_outfit(p: string): (boolean, string?)
    local model = model_of(p)
    if model == nil then
        return false, "Not possible right now"
    end
    if not is_human(p) then
        return false, "not a ped model"
    end
    local tmp, err = helper_ped(model, p)
    if tmp == nil then
        return false, err
    end
    -- the helper goes whatever happens (an error here must not leave a hidden ped behind)
    local ok, done, msg = pcall(function(): (boolean, string?)
        note_outfit(model, equipped_outfit(tmp :: string))
        return dress_from(p, tmp :: string)
    end)
    drop_helper(tmp)
    if not ok then
        error(done, 0)
    end
    return done, msg
end

local function remove_tattoos(p: string): (boolean, string?)
    pcall(vise.native.call, "PED::CLEAR_PED_DECORATIONS", "h->", p)
    local c = coll_copy(p)
    if c == nil then
        return true, nil
    end
    local n = strip_safe(c, false, { Tattoos = true })
    if n == 0 then
        coll_release(c)
        return true, nil
    end
    return apply_coll(p, c)
end

local function naked(p: string): (boolean, string?)
    local c = coll_copy(p)
    if c == nil then
        return false, "Not possible right now"
    end
    local n = strip_safe(c, true, nil)
    if n == 0 then
        coll_release(c)
        return false, "Nothing worn"
    end
    return apply_coll(p, c)
end

local function undo_last(target: string?): (boolean, string?)
    if undo == nil or not L.exists(undo.ped) or (target ~= nil and undo.ped ~= target) then
        return false, "Nothing to undo here yet"
    end
    local u = undo
    undo = nil
    return apply_coll(u.ped, u.coll)
end

-- Ready outfits known for a ped's model: what it wears, the story record's outfit, what peds of the same
-- model were seen wearing, and the outfit of the model's clothing product (Game Ready Outfits data).
local function ready_outfits_of(p: string): (string?, { number })
    load_seen()
    local model = model_of(p)
    if model == nil then
        return nil, {}
    end
    note_outfit(model, equipped_outfit(p))
    local ch = char_of(p)
    if ch ~= 0 then
        local ok, o = pcall(vise.native.call, "PERSCHAR::_GET_PERSCHAR_OUTFIT", "u32->u32", ch)
        if ok and type(o) == "number" then
            note_outfit(model, o)
        end
    end
    for _, q in ipairs(nearby_peds(60, 24, nil)) do
        if model_of(q) == model then
            note_outfit(model, equipped_outfit(q))
        end
    end
    return model, seen_outfits[model] or {}
end

local function wear_ready(p: string, model: string, outfit: number): (boolean, string?)
    local ch = char_of(p)
    local stored = 0
    if ch ~= 0 then
        local oks, o = pcall(vise.native.call, "PERSCHAR::_GET_PERSCHAR_OUTFIT", "u32->u32", ch)
        if oks and type(o) == "number" then
            stored = o
        end
    end
    if ch ~= 0 and stored ~= 0 and outfit == stored then
        -- the story character's own stored outfit: a collection the game owns (never released)
        local ok, c = pcall(vise.native.call, "PERSCHAR::_GET_HANDLE_OF_PERSCHAR_OUTFIT", "u32,u32->u32", ch, outfit)
        if ok and coll_ok(c) then
            local done = apply_coll(p, as_i32(c), true)
            if done then
                return true, nil
            end
        end
    end
    return apply_model_outfit(p, model, outfit)
end

-- An outfit of any model on a ped (Game Ready Outfits): the ped's own model wears it exactly; another
-- model's outfit gives the pieces this ped can wear (a hidden helper of that model wears it first) and
-- the ped keeps its own body and face. outfit 0 = a random outfit of that model.
local function wear_model_outfit(p: string, model: string, outfit: number): (boolean, string?)
    if model_of(p) == model then
        if outfit == 0 then
            return random_outfit(p)
        end
        return wear_ready(p, model, outfit)
    end
    local tmp, err = helper_ped(model, p)
    if tmp == nil then
        return false, err
    end
    local ok, done, msg = pcall(function(): (boolean, string?)
        if outfit ~= 0 then
            apply_model_outfit(tmp :: string, model, outfit)
            L.wait(300)
        else
            note_outfit(model, equipped_outfit(tmp :: string))
        end
        return dress_from(p, tmp :: string)
    end)
    drop_helper(tmp)
    if not ok then
        error(done, 0)
    end
    return done, msg
end

----------------------------------------------------------------------------- catalogue items

-- Puts catalogue item `low8` (of product `pi`, category `cat`) on a ped (job): the product's outfit is
-- streamed, the worn item of the same category comes off, the item goes in with its variant.
local function equip_item(p: string, cat: any, pi: number, low8: string): (boolean, string?)
    local key, outfit = product(pi)
    local req = stream_outfit(key, outfit, 8000)
    local c = coll_copy(p)
    if c == nil then
        release_req(req)
        return false, "Not possible right now"
    end
    local same_variant: string? = nil
    for _, it in ipairs(coll_items(c :: number)) do
        local low = item_low8(it)
        if low == low8 then
            coll_release(c)
            release_req(req)
            return true, "Already worn"
        end
        if cat ~= nil and in_cat(cat, low) then
            same_variant = same_variant or item_variant8(it)
            coll_remove_item(c :: number, it)
        end
    end
    local cands: { string } = {}
    for _, v in ipairs({ variant_of[low8], same_variant, DEFAULT_VARIANT, "00000000" }) do
        if v ~= nil and table.find(cands, v) == nil then
            table.insert(cands, v)
        end
    end
    local put = false
    for _, v in ipairs(cands) do
        if coll_insert(c :: number, "0x" .. v .. low8) then
            put = true
            break
        end
    end
    if not put then
        coll_release(c)
        release_req(req)
        L.log("wardrobe: item " .. low8 .. " not taken (product " .. tostring(pi) .. (if key == nil then ", model unknown on PC)" else ")"))
        return false, "The game did not load this item"
    end
    local done, msg = apply_coll(p, c :: number)
    L.wait(200)
    release_req(req)
    return done, msg
end

----------------------------------------------------------------------------- preview on me

local function preview_on(): boolean
    return rows.preview ~= nil and rows.preview.value == true
end

-- Runs a look change on targets: with "Preview on me before equip" (you only), the first press tries it
-- on and a second press on the same thing keeps it; leaving the page puts your look back (job).
local function dress(targets: { string }, self_only: boolean, label: string, key: string, fn: (string) -> (boolean, string?), name: string?)
    if #targets == 0 then
        notify(if self_only then "Not possible right now" else "Nobody to dress")
        return
    end
    if self_only and preview_on() then
        local me = targets[1]
        if pv ~= nil and pv.ped == me and pv.key == key then
            coll_release(pv.coll)
            pv = nil
            notify("Kept")
            return
        end
        local fresh = pv == nil or pv.ped ~= me
        if fresh then
            if pv ~= nil then
                coll_release(pv.coll)
            end
            local c = coll_copy(me)
            if c == nil then
                notify("Not possible right now")
                return
            end
            pv = { ped = me, coll = c, key = key }
        end
        local cur = pv
        local old_key = cur.key
        cur.key = key
        if outfit_change(me, label, fn) then
            notify("Preview: Cross again keeps it, Back keeps your look")
        elseif pv == cur then
            -- nothing was tried on (busy / refused): a second press must not say "Kept"
            if fresh then
                coll_release(cur.coll)
                pv = nil
            else
                cur.key = if old_key == key then "" else old_key
            end
        end
        return
    end
    local api = guards_api()
    for _, p in ipairs(targets) do
        if outfit_change(p, label, fn) and api ~= nil and type(api.note_outfit) == "function" then
            -- "Bodyguard N: <outfit>" in Outfits per bodyguard (ignored for peds that are not guards)
            pcall(api.note_outfit, p, name or label)
        end
    end
end

-- Back out of a preview: your look before it comes back.
local function preview_cancel()
    if pv == nil then
        return
    end
    local v = pv
    pv = nil
    local queued = L.run("Preview on me (back)", function()
        -- wait for a change still running (the try-on itself), so the look really comes back
        wait_free(15000)
        local used = false
        if L.exists(v.ped) then
            outfit_change(v.ped, "Preview on me", function(q: string): (boolean, string?)
                used = true -- apply_coll releases the copy
                return apply_coll(q, v.coll)
            end, true)
        end
        if not used then
            coll_release(v.coll)
        end
    end)
    if not queued then
        coll_release(v.coll)
    end
end

----------------------------------------------------------------------------- outfit presets (slots)

local slots_cache: { [string]: any }? = nil
local function slots(): { [string]: any }
    if slots_cache ~= nil then
        return slots_cache :: { [string]: any }
    end
    local st = store_get("outfits")
    local t: { [string]: any } = if type(st) == "table" then st else {}
    slots_cache = t
    return t
end

local function write_slots(st: { [string]: any }): boolean
    local ok = store_set("outfits", st)
    slots_cache = nil
    return ok
end

local function slot_text(i: number): string
    local s = slots()[tostring(i)]
    if type(s) ~= "table" or type(s.i) ~= "string" then
        return "empty"
    end
    local o = tonumber(s.o) or 0
    return string.format("%s, outfit # %s", tostring(s.n or s.m or "?"), if o ~= 0 then hex32(o) else "-")
end

local function slot_items(s: any): { string }
    local out = {}
    if type(s) ~= "table" or type(s.i) ~= "string" then
        return out
    end
    for i = 1, #s.i - 15, 16 do
        table.insert(out, "0x" .. string.sub(s.i, i, i + 15))
    end
    return out
end

local function count_slots(): number
    local n = 0
    for _, v in pairs(slots()) do
        if type(v) == "table" then
            n += 1
        end
    end
    return n
end

-- Builds a collection from saved items. The slot's base outfit is streamed first, so the pieces load
-- on the first attempt (an outfit collection only takes clothes the game has loaded). Job only.
local function coll_from_items(model: string?, outfit: number?, items: { string }): number?
    local req = stream_outfit(model, outfit or 0, 8000)
    local c = coll_new()
    if c == nil then
        release_req(req)
        return nil
    end
    local refused = 0
    for _, it in ipairs(items) do
        if not coll_insert(c :: number, it) then
            refused += 1
        end
    end
    release_req(req)
    if refused > 0 then
        L.log(string.format("outfits: %d saved item(s) were not loaded by the game", refused))
    end
    return c
end

-- A slot on a ped: the same model wears it exactly; another model gets the slot's clothes on its own body.
local function load_slot_on(p: string, s: any): (boolean, string?)
    local model = up(s.m)
    local items = slot_items(s)
    if model_of(p) == model then
        local c = coll_from_items(model, tonumber(s.o), items)
        if c == nil then
            return false, "Not possible right now"
        end
        local done, msg = apply_coll(p, c :: number)
        if done then
            slots_status = "loaded"
        end
        return done, msg
    end
    local req = stream_outfit(model, tonumber(s.o) or 0, 8000)
    local mine = coll_copy(p)
    if mine == nil then
        release_req(req)
        return false, "Not possible right now"
    end
    strip_safe(mine, true, nil)
    local body = tagged(items, BODY_TAGS)
    local n = 0
    for _, it in ipairs(items) do
        if not body[it] and coll_insert(mine, it) then
            n += 1
        end
    end
    release_req(req)
    if n == 0 then
        coll_release(mine)
        return false, "No outfits"
    end
    local done, msg = apply_coll(p, mine)
    if done then
        slots_status = "loaded"
    end
    return done, msg
end

local function save_slot(p: string, slot: number)
    local c = coll_copy(p)
    if c == nil then
        notify("Not possible right now")
        return
    end
    local items = coll_items(c)
    coll_release(c)
    if #items == 0 then
        notify("Nothing worn")
        return
    end
    local packed = {}
    for _, it in ipairs(items) do
        table.insert(packed, string.sub(it, 3))
    end
    local model = model_of(p) or "?"
    local ch = char_of(p)
    local name = if ch ~= 0 then char_name(ch) else model
    local ma = if type(L.shared) == "table" then L.shared.model_anim else nil
    -- model_anim publishes current_model_label() (the player's model, as its Model Changer names it)
    if ch == 0 and type(ma) == "table" and p == L.ped() and type(ma.current_model_label) == "function" then
        local okl, l = pcall(ma.current_model_label)
        if okl and type(l) == "string" and l ~= "" then
            name = l
        end
    end
    local st = slots()
    st[tostring(slot)] = { m = model, n = name, o = equipped_outfit(p), i = table.concat(packed) }
    if write_slots(st) then
        slots_status = "saved"
        L.log(string.format("outfits: slot %d = %d items", slot, #items))
        notify("Saved in slot " .. tostring(slot))
    else
        slots_status = "write error"
        notify("Not saved: write error")
    end
end

----------------------------------------------------------------------------- lock outfit

local function lock_items_of(p: string): (number?, { string })
    local c = coll_copy(p)
    if c == nil then
        return nil, {}
    end
    return c, coll_items(c)
end

local function lock_on(): (boolean, string?)
    local p = L.ped()
    if p == nil then
        return false, "Not possible right now"
    end
    local c, items = lock_items_of(p :: string)
    if c == nil then
        return false, "Not possible right now"
    end
    if lock ~= nil then
        coll_release(lock.coll)
    end
    lock = { ped = p, coll = c, items = items, sig = sig_of(items), next = now() + 1.5, until_self = 0 }
    return true, nil
end

local function lock_wanted(): boolean
    return (rows.lock ~= nil and rows.lock.value == true) or (rows.keep_acc ~= nil and rows.keep_acc.value == true)
end

local function lock_off()
    if lock_wanted() then
        return
    end
    if lock ~= nil then
        coll_release(lock.coll)
        lock = nil
    end
end

local function lock_tick()
    local lk = lock
    if lk == nil then
        return
    end
    local t = now()
    if t < lk.next or outfit_busy or L.job_running("lock outfit") then
        return
    end
    lk.next = t + 1.5
    local p = L.ped()
    if p == nil then
        return
    end
    if p ~= lk.ped then
        lock_on() -- a new body (model change, respawn): lock what it wears now
        return
    end
    if t < lk.until_self then
        return
    end
    local cur = look_items(p :: string)
    if cur == nil then
        return
    end
    if sig_of(cur) == lk.sig then
        return
    end
    local allow_acc = rows.keep_acc ~= nil and rows.keep_acc.value == true
    L.log("lock outfit " .. char_name(char_of(p)) .. ": the game changed the look")
    L.run("lock outfit", function()
        local l2 = lock
        if l2 == nil or not L.exists(l2.ped) or outfit_busy then
            return -- a menu change started meanwhile: the next check looks again
        end
        local extra: { string } = {}
        if allow_acc then
            -- accessories the game added stay; everything else goes back to the locked look
            local had: { [string]: boolean } = {}
            for _, it in ipairs(l2.items) do
                had[it] = true
            end
            local added = {}
            for _, it in ipairs(cur :: { string }) do
                if not had[it] then
                    table.insert(added, it)
                end
            end
            local acc_tags = {}
            for _, g in ipairs(GROUPS) do
                if g.accessories then
                    acc_tags = g.tags
                end
            end
            local acc = tagged(added, acc_tags)
            for _, it in ipairs(added) do
                if acc[it] then
                    table.insert(extra, it)
                end
            end
            if #extra == #added and #added > 0 then
                -- only accessories were added: they belong to the look now
                lock_refresh(l2.ped)
                return
            end
        end
        outfit_busy = true
        local ok, done = false, false
        if #extra > 0 then
            local c = coll_new()
            if c ~= nil then
                for _, it in ipairs(l2.items) do
                    coll_insert(c :: number, it)
                end
                for _, it in ipairs(extra) do
                    coll_insert(c :: number, it)
                end
                ok, done = pcall(apply_coll, l2.ped, c :: number)
            end
        else
            ok, done = pcall(apply_coll, l2.ped, l2.coll, true)
        end
        outfit_busy = false
        if ok and done then
            L.wait(300)
            if lock ~= nil and #extra > 0 then
                lock_refresh(lock.ped)
            elseif lock ~= nil then
                local again = look_items(lock.ped)
                if again ~= nil then
                    lock.sig = sig_of(again)
                end
                lock.next = now() + 2
            end
        end
    end)
end

----------------------------------------------------------------------------- face editor

local function face_list(ch: number): (string?, string?, string)
    local F = data("face_data")
    if F == nil then
        return nil, nil, ""
    end
    if ch == LUCIA then
        return F.LUCIA, F.LUCIA_LABEL, "lucia"
    elseif ch == JASON then
        return F.JASON, F.JASON_LABEL, "jason"
    end
    return nil, nil, ""
end

-- My face items (head and eyes) and which of them are eyes.
local function my_face(p: string): ({ string }, { [string]: boolean })
    local items = look_items(p) or {}
    local f = tagged(items, FACE_TAGS)
    local list = {}
    for _, it in ipairs(items) do
        if f[it] then
            table.insert(list, it)
        end
    end
    local eyes = tagged(list, { "eyes" })
    return list, eyes
end

-- Puts face items into a ped's look in place of its own head and eyes (job).
local function swap_face(p: string, head: { string }): (boolean, string?)
    local c = coll_copy(p)
    if c == nil then
        return false, "Not possible right now"
    end
    for _, tag in ipairs(FACE_TAGS) do
        coll_remove_tag(c :: number, tag)
    end
    for _, it in ipairs(head) do
        if not coll_insert(c :: number, it) then
            coll_release(c)
            return false, "Face not loaded"
        end
    end
    return apply_coll(p, c :: number)
end

local function insert_variants(low8: string, hint: string?): { string }
    local out = {}
    for _, v in ipairs({ variant_of[low8], hint, DEFAULT_VARIANT, "00000000" }) do
        if v ~= nil then
            local it = "0x" .. v .. low8
            if table.find(out, it) == nil then
                table.insert(out, it)
            end
        end
    end
    return out
end

-- Face i (1-based) of the story character: head + eyes items, streamed through the donor's outfit.
local function apply_face(p: string, rec: string): (boolean, string?)
    local donor = "0x" .. string.sub(rec, 1, 16)
    local outfit = tonumber(string.sub(rec, 17, 24), 16) or 0
    local eyes8 = string.sub(rec, 25, 32)
    local head8 = string.sub(rec, 33, 40)
    local hp = tonumber(string.sub(rec, 41, 43), 16) or 4095
    local ep = tonumber(string.sub(rec, 44, 46), 16) or 4095
    local reqs: { string } = {}
    local r1 = stream_outfit(donor, outfit, 8000)
    if r1 ~= nil then
        table.insert(reqs, r1 :: string)
    end
    for _, pi in ipairs({ hp, ep }) do
        if pi ~= 4095 then
            local key, o = product(pi)
            if key ~= nil and (key ~= donor or o ~= outfit) then
                local r = stream_outfit(key, o, 6000)
                if r ~= nil then
                    table.insert(reqs, r :: string)
                end
            end
        end
    end
    local mine, my_eyes = my_face(p)
    if #mine == 0 then
        -- your head carries none of the face tags: swapping would leave two heads (or none)
        for _, r in ipairs(reqs) do
            release_req(r)
        end
        return false, "Face Editor: Unavailable"
    end
    if face.prev == nil or face.ped ~= p then
        face.prev = mine
        face.ped = p
    end
    local head_hint, eyes_hint = nil, nil
    for _, it in ipairs(mine) do
        if my_eyes[it] then
            eyes_hint = eyes_hint or item_variant8(it)
        else
            head_hint = head_hint or item_variant8(it)
        end
    end
    local c = coll_copy(p)
    local ok, msg = false, "Not possible right now"
    if c ~= nil then
        for _, tag in ipairs(FACE_TAGS) do
            coll_remove_tag(c :: number, tag)
        end
        local got_head = false
        for _, it in ipairs(insert_variants(head8, head_hint)) do
            if coll_insert(c :: number, it) then
                got_head = true
                break
            end
        end
        local got_eyes = false
        for _, it in ipairs(insert_variants(eyes8, eyes_hint)) do
            if coll_insert(c :: number, it) then
                got_eyes = true
                break
            end
        end
        if got_head then
            if not got_eyes then
                -- keep your own eyes when the donor's did not load
                for _, it in ipairs(mine) do
                    if my_eyes[it] then
                        coll_insert(c :: number, it)
                    end
                end
            end
            ok, msg = apply_coll(p, c :: number)
        else
            coll_release(c)
            msg = "Face not loaded"
            L.log("wardrobe: face head " .. head8 .. " not taken by the game")
        end
    end
    L.wait(200)
    for _, r in ipairs(reqs) do
        release_req(r)
    end
    return ok, if ok then nil else msg
end

local function reset_face(p: string): (boolean, string?)
    if face.prev == nil or face.ped ~= p or #(face.prev :: { string }) == 0 then
        face.state = "Original"
        return true, "Original face"
    end
    local done, msg = swap_face(p, face.prev :: { string })
    if done then
        face.state = "Original"
    end
    return done, msg
end

----------------------------------------------------------------------------- skin tone

local function skin_hash(v: number): string?
    local F = data("face_data")
    if F == nil or v < 1 or v > 131 then
        return nil
    end
    return string.sub(F.SKIN, (v - 1) * 8 + 1, v * 8)
end

-- Skin tone 1..131 (0 = Original): the skin items of your look with the tone as their variant. Job.
local function set_skin_tone(p: string, v: number): (boolean, string?)
    local items = look_items(p)
    if items == nil then
        return false, "Not possible right now"
    end
    local skin = tagged(items, { "skin" })
    local list = {}
    for _, it in ipairs(items) do
        if skin[it] then
            table.insert(list, it)
        end
    end
    if skin_orig == nil or skin_orig.ped ~= p then
        if #list == 0 then
            return false, "Skin tone: Unavailable"
        end
        skin_orig = { ped = p, items = list }
    end
    local want: { string } = {}
    if v == 0 then
        want = skin_orig.items
    else
        local tone = skin_hash(v)
        if tone == nil then
            return false, "Skin tone: Unavailable"
        end
        for _, it in ipairs(skin_orig.items) do
            table.insert(want, "0x" .. tone .. item_low8(it))
        end
    end
    local c = coll_copy(p)
    if c == nil then
        return false, "Not possible right now"
    end
    for _, it in ipairs(list) do
        coll_remove_item(c :: number, it)
    end
    for _, it in ipairs(want) do
        if not coll_insert(c :: number, it) then
            coll_release(c)
            L.log_once("wardrobe.skin", "wardrobe: skin tone variant not taken by the game")
            return false, "Skin tone: Unavailable"
        end
    end
    return apply_coll(p, c :: number)
end

----------------------------------------------------------------------------- wardrobe cam

local function cam_destroy()
    if cam.shown then
        pcall(vise.native.call, "CAMERA::RENDER_SCRIPT_CAMS", "b,b,i32,b,b,i32->", false, true, 300, true, false, 0)
        cam.shown = false
    end
    local h = cam.h
    if h ~= nil then
        pcall(vise.native.call, "CAMERA::SET_CAM_ACTIVE", "i32,b->", h, false)
        pcall(vise.native.call, "CAMERA::DESTROY_CAM", "i32,b->", h, false)
        cam.h = nil
    end
end

local function cam_wanted_page(): boolean
    if not L.is_open() then
        return false
    end
    local id = L.current_page()
    return id ~= nil and CAM_PAGES[id] == true
end

local function cam_tick(dt: number, row: any)
    local me = L.ped()
    if me == nil then
        return
    end
    if not on_foot(me :: string) then
        cam_destroy()
        if not cam.off_pending then
            cam.off_pending = true
            notify("Wardrobe cam: on foot only")
            L.after(0, function()
                cam.off_pending = false
                L.set(row, false)
            end)
        end
        return
    end
    if not cam_wanted_page() then
        cam_destroy()
        return
    end
    local px, py, pz = L.coords(me)
    if px == nil then
        return
    end
    if cam.h == nil then
        cam.yaw = L.heading(me) or 0
        cam.zoom = 1
        local ok, h = pcall(vise.native.call, "CAMERA::CREATE_CAMERA_WITH_PARAMS", "u32,v3,v3,f32,b,i32->i32", vise.joaat("DEFAULT_SCRIPTED_CAMERA"), px, py, (pz :: number) + 1, 0.0, 0.0, 0.0, 40.0, true, 2)
        if not ok or type(h) ~= "number" or h == 0 then
            L.log_once("wardrobe.cam", "wardrobe: camera not created: " .. L.err_text(h))
            return
        end
        cam.h = h
    end
    if not cam.shown then
        pcall(vise.native.call, "CAMERA::SET_CAM_ACTIVE", "i32,b->", cam.h, true)
        pcall(vise.native.call, "CAMERA::RENDER_SCRIPT_CAMS", "b,b,i32,b,b,i32->", true, true, 300, true, false, 0)
        cam.shown = true
    end
    local okx, rx = pcall(PADX.axis, "RX")
    local oky, ry = pcall(PADX.axis, "RY")
    rx = if okx and type(rx) == "number" then rx else 0
    ry = if oky and type(ry) == "number" then ry else 0
    if math.abs(rx) < 0.15 then
        rx = 0 -- stick dead zone
    end
    if math.abs(ry) < 0.15 then
        ry = 0
    end
    dt = math.min(tonumber(dt) or 0, 0.1)
    cam.yaw += rx * 2.2 * dt
    cam.zoom = math.clamp(cam.zoom - ry * 1.2 * dt, 0.5, 2.2)
    local f = FOCUS[cam.focus] or FOCUS.full
    local d = f.d * cam.zoom
    local tx, ty, tz = px :: number, py :: number, (pz :: number) + f.z
    local cx = tx - math.sin(cam.yaw) * d
    local cy = ty + math.cos(cam.yaw) * d
    local cz = tz + 0.08
    local dx, dy, dz = tx - cx, ty - cy, tz - cz
    local yaw = math.atan2(-dx, dy) -- radians, GTA VI's unit (0 faces +Y)
    local pitch = math.atan2(dz, math.sqrt(dx * dx + dy * dy))
    pcall(vise.native.call, "CAMERA::SET_CAM_COORD", "i32,v3,b->", cam.h, cx, cy, cz, false)
    pcall(vise.native.call, "CAMERA::SET_CAM_ROT", "i32,v3,i32,b->", cam.h, pitch, 0.0, yaw, 2, false)
end

----------------------------------------------------------------------------- page builders

local function build_ready_rows(page: any, targets: { string }, their: boolean)
    page:clear()
    local target = targets[1]
    if target == nil then
        page:info({ label = if their then "Your partner is not around" else "No outfits", value = "" })
        return
    end
    local model, list = ready_outfits_of(target)
    if model == nil or #list == 0 then
        page:info({ label = "No outfits", value = "" })
        return
    end
    local worn = equipped_outfit(target)
    for i, o in ipairs(list) do
        local outfit = o
        page:action({
            label = "Outfit # " .. tostring(i),
            id = "o" .. hex32(outfit),
            help = "Outfit 0x" .. hex32(outfit) .. ": press to wear it.",
            value_text = function(_r: any): string?
                return if outfit == worn then "worn" else nil
            end,
            on_select = function(_r: any)
                if their and distance_to(target) > 15 then
                    notify("Lucia / Jason must be next to you")
                    return
                end
                local me = L.ped()
                dress(targets, #targets == 1 and targets[1] == me, "Ready outfits", "ro" .. hex32(outfit), function(q: string): (boolean, string?)
                    local m = model_of(q)
                    if m == model then
                        return wear_ready(q, model :: string, outfit)
                    end
                    return wear_model_outfit(q, model :: string, outfit)
                end)
                worn = equipped_outfit(target)
            end,
        })
    end
end

-- Game Ready Outfits, one group: a list row per model (Left / Right: outfit, Cross: wear).
local function build_gro_group(page: any, gi: number)
    page.title = "Ready outfits"
    if built.gro == gi and #page:rows_list() > 0 then
        return -- this group's rows are already there (Back from a sub-page, menu reopened): keep them
    end
    page:clear()
    built.gro = 0
    local G = data("outfit_gro")
    if G == nil then
        page:info({ label = "No outfits", value = "" })
        return
    end
    load_seen()
    local gidx = 0
    local start = 0
    local count = 0
    for line in string.gmatch(G.GROUPS, "[^\n]+") do
        local name, n = string.match(line, "^(.-)\t(%d+)$")
        if name ~= nil then
            gidx += 1
            if gidx == gi then
                count = tonumber(n) or 0
                break
            end
            start += tonumber(n) or 0
        end
    end
    if count == 0 then
        page:info({ label = "No outfits", value = "" })
        return
    end
    built.gro = gi
    for j = 1, count do
        local mi = start + j - 1
        local rec = string.sub(G.MODELS, mi * 27 + 1, mi * 27 + 27)
        local key16 = string.sub(rec, 1, 16)
        local key = "0x" .. key16
        local prod_outfit = tonumber(string.sub(rec, 17, 24), 16) or 0
        local usable = tonumber(string.sub(rec, 25, 27), 16) or 0
        local label = line_of("gro", G.LABEL, mi + 1) or key
        -- the outfits of the model, made when the row is drawn and again only when a new outfit was seen
        local cache: any = { ver = -1, list = {} }
        local function opts_of(): { any }
            if cache.ver ~= seen_st.ver then
                cache.ver = seen_st.ver
                local opts: { any } = {}
                local seen: { [number]: boolean } = {}
                if prod_outfit ~= 0 then
                    table.insert(opts, { label = "Outfit 1", outfit = prod_outfit })
                    seen[prod_outfit] = true
                end
                for _, o in ipairs(seen_outfits[key] or {}) do
                    if not seen[o] then
                        seen[o] = true
                        table.insert(opts, { label = "Outfit " .. tostring(#opts + 1), outfit = o })
                    end
                end
                table.insert(opts, { label = "Random", outfit = 0 })
                cache.list = opts
            end
            return cache.list
        end
        page:list({
            label = label,
            id = "m" .. tostring(mi),
            items = function(_r: any): { any }
                return opts_of()
            end,
            default = 1,
            help = function(r: any): string?
                local it = opts_of()[r.value]
                local what = if it == nil or it.outfit == 0 then "a random outfit of this model" else "outfit 0x" .. hex32(it.outfit)
                return string.format("v0.7: %d outfits. Cross wears %s; another model's outfit gives the pieces your character can wear.", usable, what)
            end,
            on_select = function(idx: number, it: any, _r: any)
                if key16 == NO_KEY then
                    notify("PS5 only")
                    return
                end
                local targets, self_only = ward_targets()
                local o = if type(it) == "table" then it.outfit else 0
                dress(targets, self_only, "Game Ready Outfits", "gro" .. key16 .. tostring(o), function(q: string): (boolean, string?)
                    return wear_model_outfit(q, key, o)
                end, label .. (if type(it) == "table" and it.label ~= nil then " (" .. tostring(it.label) .. ")" else ""))
                save_seen()
            end,
        })
    end
end

local function build_gro_groups(page: any)
    if #page:rows_list() > 1 then
        return -- the group rows never change
    end
    page:clear()
    local G = data("outfit_gro")
    if G == nil then
        page:info({ label = "No outfits", value = "" })
        return
    end
    local gi = 0
    for line in string.gmatch(G.GROUPS, "[^\n]+") do
        local name, n = string.match(line, "^(.-)\t(%d+)$")
        if name ~= nil then
            gi += 1
            page:submenu(name, "ready_outfits", {
                id = "g" .. tostring(gi),
                param = { group = gi },
                value_text = function(_r: any): string?
                    return n
                end,
                help = "Complete outfits of these models; press an outfit to wear it.",
            })
        end
    end
end

-- Worn items: grouped by tag; pieces taken off here stay listed ("off") so Cross puts them back.
local function group_items(p: string): any
    local c = coll_copy(p)
    if c == nil then
        return nil
    end
    local items = coll_items(c)
    local prev = items
    local group_of: { [string]: any } = {}
    for _, g in ipairs(GROUPS) do
        for _, tag in ipairs(g.tags) do
            if coll_remove_tag(c, tag) > 0 then
                local cur = coll_items(c)
                local still: { [string]: boolean } = {}
                for _, it in ipairs(cur) do
                    still[it] = true
                end
                for _, it in ipairs(prev) do
                    if not still[it] and group_of[it] == nil then
                        group_of[it] = g
                    end
                end
                prev = cur
            end
        end
    end
    coll_release(c)
    local out = {}
    local worn: { [string]: boolean } = {}
    for _, it in ipairs(items) do
        worn[it] = true
        local g = group_of[it]
        table.insert(out, { item = it, group = if g ~= nil then g.name else "Other", fixed = g == nil or g.fixed == true, off = false })
    end
    local offs = worn_off[p]
    if offs ~= nil then
        for it, e in pairs(offs) do
            if worn[it] then
                offs[it] = nil
            else
                table.insert(out, e)
            end
        end
    end
    return out
end

local function build_worn(page: any, targets: { string }, self_only: boolean)
    page:clear()
    page:action({
        label = "Remove all tattoos",
        help = "Removes every tattoo.",
        visible = self_only,
        on_select = function(_r: any)
            outfit_change(targets[1], "Remove all tattoos", remove_tattoos)
        end,
    })
    local target = targets[1]
    local list = if target ~= nil then group_items(target) else nil
    if list == nil or #list == 0 then
        page:info({ label = "Nothing worn", value = "" })
        return
    end
    local order: { string } = {}
    for _, g in ipairs(GROUPS) do
        table.insert(order, g.name)
    end
    table.insert(order, "Other")
    for _, gname in ipairs(order) do
        for _, e in ipairs(list) do
            if e.group == gname then
                local entry = e
                local low = item_low8(entry.item)
                local cur_v = item_variant8(entry.item)
                local vars = { cur_v }
                if cur_v ~= DEFAULT_VARIANT then
                    table.insert(vars, DEFAULT_VARIANT)
                end
                local labels = {}
                for _, v in ipairs(vars) do
                    table.insert(labels, { label = "(" .. variant_name(v) .. " variant)", v = v })
                end
                page:list({
                    label = entry.group .. ": " .. (item_name(low) or low),
                    id = entry.item,
                    items = function(_r: any): { any }
                        if entry.off then
                            return { "off" }
                        end
                        return labels
                    end,
                    counter = #labels > 1,
                    help = "Cross: take this piece off / put it back; Left / Right: variant.",
                    on_select = function(_i: number, it: any, lrow: any)
                        if entry.fixed then
                            notify("This part cannot be taken off")
                            return
                        end
                        local want_v = if type(it) == "table" then it.v else cur_v
                        outfit_change(target, "Worn items", function(q: string): (boolean, string?)
                            local c = coll_copy(q)
                            if c == nil then
                                return false, "Not possible right now"
                            end
                            local changed = false
                            local mode = "toggle"
                            if entry.off then
                                changed = coll_insert(c, entry.item)
                            elseif want_v ~= cur_v then
                                mode = "variant"
                                coll_remove_item(c, entry.item)
                                changed = coll_insert(c, "0x" .. want_v .. low)
                                if not changed then
                                    coll_insert(c, entry.item)
                                end
                            else
                                changed = coll_remove_item(c, entry.item)
                            end
                            if not changed then
                                coll_release(c)
                                return false, "The game refused it"
                            end
                            local done, msg = apply_coll(q, c)
                            if done and mode == "toggle" then
                                entry.off = not entry.off
                                local offs = worn_off[q]
                                if offs == nil then
                                    offs = {}
                                    worn_off[q] = offs
                                end
                                offs[entry.item] = if entry.off then entry else nil
                                lrow.value = 1 -- the item list changed length (variants <-> "off")
                            elseif done then
                                cur_v = want_v
                                entry.item = "0x" .. want_v .. low
                            end
                            return done, msg
                        end)
                    end,
                })
            end
        end
    end
end

local function jump_product(page: any, dir: number)
    local st = L.state
    if type(st) ~= "table" or type(st.stack) ~= "table" then
        return
    end
    local f = st.stack[#st.stack]
    if f == nil or f.page ~= page.id then
        return
    end
    local row = f.sel_row
    if type(row) ~= "table" or row.ward_cat == nil then
        return
    end
    local cat = row.ward_cat
    local runs = cat_runs(cat)
    local i = row.value or 1
    local target = i
    if dir > 0 then
        local j = i
        while j <= cat.n and runs.st[j] == runs.st[i] do
            j += 1
        end
        target = if j > cat.n then 1 else j
    else
        local s0 = runs.st[i] or 1
        if i > s0 then
            target = s0
        elseif s0 > 1 then
            target = runs.st[s0 - 1] or 1
        else
            target = runs.st[cat.n] or 1
        end
    end
    L.set(row, target)
end

local function build_items(page: any, t: number)
    cam.focus = TYPE_FOCUS[t + 1] or "full"
    if built.items == t and #page:rows_list() > 1 then
        return -- same type as last time: keep the rows and the colour each list was left on
    end
    page:clear()
    built.items = -1
    -- names and product labels are loaded here (main tick), not while the list is drawn
    data("cloth_names")
    product_label(0)
    page:action({
        label = "Undo last change",
        icon = icon(0x985827F),
        icon_hash = 0x985827F,
        help = "Undoes the last clothing change.",
        on_select = function(_r: any)
            local targets = ward_targets()
            outfit_change(targets[1], "Undo last change", function(q: string): (boolean, string?)
                return undo_last(q)
            end, true)
        end,
    })
    local cats = cats_of(t)
    if cats == nil then
        page:info({ label = "Not installed", value = "" })
        return
    end
    for ci, cat in ipairs(cats) do
        local c = cat
        local r = page:list({
            label = c.name,
            id = "c" .. tostring(ci),
            items = cat_items(c),
            default = 1,
            wrap = true,
            help = function(row: any): string?
                local i = row.value or 1
                if i < 1 or i > c.n then
                    return nil
                end
                local pi, low = cat_record(c, i)
                local runs = cat_runs(c)
                return string.format("%s, colour %d of %d (item %s). Left / Right: product and colour, L1 / R1: product, Cross: wear.", product_label(pi), runs.k[i], runs.m[i], low)
            end,
            on_select = function(i: number, _it: any, _row: any)
                local pi, low = cat_record(c, i)
                local targets, self_only = ward_targets()
                dress(targets, self_only, c.name, "w" .. low, function(q: string): (boolean, string?)
                    return equip_item(q, c, pi, low)
                end, c.name .. " " .. tostring(cat_items(c)[i]))
            end,
        })
        r.ward_cat = c
    end
    built.items = t
end

-- Loads data files in the background, one per tick (job), so opening a page later does not load them
-- all in the same frame. A page that needs one first still loads it itself (data() is the same call).
local function prefetch(names: { string })
    local todo: { string } = {}
    for _, n in ipairs(names) do
        if mods[n] == nil then
            table.insert(todo, n)
        end
    end
    if #todo == 0 or L.job_running("wardrobe data") then
        return
    end
    L.run("wardrobe data", function()
        for _, n in ipairs(todo) do
            L.wait(0)
            if mods[n] == nil then
                data(n)
            end
        end
    end)
end

----------------------------------------------------------------------------- shared API (for other sections)

local function job_on(peds: { string }, label: string, fn: (string) -> (boolean, string?))
    for i, p in ipairs(peds) do
        if i > MAX_TARGETS then
            break
        end
        outfit_change(p, label, fn)
    end
end

local function reset_my_outfit()
    local me = L.ped()
    if me == nil then
        notify("Not possible right now")
        return
    end
    local c = orig_look[me :: string]
    if c == nil then
        notify("Your outfit is unchanged")
        return
    end
    outfit_change(me, "Reset my outfit", function(q: string): (boolean, string?)
        return apply_coll(q, c, true)
    end)
end

-- The Skin tone slider of the Player Model Menu (v0.7 row 11): model_anim adds it with this.
local function add_skin_tone_row(page: any): any
    return page:slider({
        label = "Skin tone",
        min = 0,
        max = 131,
        step = 1,
        default = 0,
        zero_text = "Original",
        icon = icon(0xFB434B6B),
        icon_hash = 0xFB434B6B,
        help = "Skin tone, 131 shades from light to dark; Original (0) restores your character's colour.",
        on_change = function(v: number, _row: any)
            -- applied 0.6 s after the last step, so holding Left / Right does not dress every shade on
            -- the way; a job already running picks up the newest value
            skin_want.v = v
            skin_want.at = now() + 0.6
            L.run("Skin tone", function()
                local guard = 0
                for _ = 1, 8 do
                    while now() < skin_want.at and guard < 300 do
                        L.wait(100)
                        guard += 1
                    end
                    local want = skin_want.v
                    if want == skin_want.done then
                        break
                    end
                    skin_want.done = want
                    outfit_change(L.ped(), "Skin tone", function(q: string): (boolean, string?)
                        return set_skin_tone(q, want)
                    end, true)
                end
            end)
        end,
    })
end

----------------------------------------------------------------------------- init

function S.init(Lc: any)
    L = Lc
    if type(L.shared) ~= "table" then
        L.shared = {}
    end
    L.shared.wardrobe = {
        -- jobs (they wait): call from an action / L.run
        naked = function(peds: { string })
            job_on(peds, "Naked", naked)
        end,
        random_outfit = function(peds: { string })
            job_on(peds, "Random outfit", random_outfit)
        end,
        remove_tattoos = function(peds: { string })
            job_on(peds, "Remove tattoos", remove_tattoos)
        end,
        load_slot_on = function(peds: { string }, slot: number)
            local s = slots()[tostring(slot)]
            if type(s) ~= "table" then
                notify("no presets saved yet")
                return
            end
            job_on(peds, "Load this slot on them", function(q: string): (boolean, string?)
                return load_slot_on(q, s)
            end)
        end,
        reset_my_outfit = reset_my_outfit,
        -- main tick
        slot_text = slot_text,
        open_for = function(ped: any)
            L.open_page("wardrobe", if type(ped) == "string" then { ped = ped } else ped)
        end,
        add_skin_tone_row = add_skin_tone_row,
    }
    local stored_every = store_get("randomOutfitEvery")

    ------------------------------------------------------------------- Outfit Menu
    local om = L.page("outfit_menu", "Outfit Menu")
    om:action({
        label = "Reset my outfit",
        icon = icon(0x985827F),
        icon_hash = 0x985827F,
        help = "Returns to the look you had before the menu's changes.",
        on_select = function(_r: any)
            reset_my_outfit()
        end,
    })
    om:submenu("Wardrobe Menu", "wardrobe", { icon = icon(0x3B82B0C7), icon_hash = 0x3B82B0C7, help = "Clothing and hair by type / product / colour, Game Ready Outfits, worn items, preview, wardrobe cam." })
    om:submenu("Outfit Preset Menu", "outfit_presets", { icon = icon(0x3AC2ABE4), icon_hash = 0x3AC2ABE4, help = "20 slots: save model + outfit, load them back." })
    om:submenu("Outfit Options Menu", "outfit_options", { icon = icon(0x13184D2B), icon_hash = 0x13184D2B, help = "Lock outfit, keep look, random outfit every." })
    om:submenu("Body shape", "body_shape", { icon = icon(0x656468A7), icon_hash = 0x656468A7, help = "Opens Body shape." })
    om:submenu("Face Editor", "face_editor", { icon = icon(0xFB434B6B), icon_hash = 0xFB434B6B, help = "545 faces for Lucia / 849 for Jason; confirm keeps clothes; Reset face." })

    ------------------------------------------------------------------- Outfit Options Menu
    local oo = L.page("outfit_options", "Outfit Options Menu")
    rows.lock = oo:toggle({
        label = "Lock outfit",
        default = false,
        help = "The game can't change your clothes: a change it makes is put back.",
        on_enable = function(_r: any)
            if lock == nil then
                local ok, why = lock_on()
                if not ok then
                    error(why or "no player")
                end
            end
        end,
        on_disable = function(_r: any)
            lock_off()
        end,
        on_tick = function(_dt: number, _r: any)
            lock_tick()
        end,
    })
    rows.keep_acc = oo:toggle({
        label = "Keep look, allow accessories",
        default = false,
        help = "Keeps the outfit but lets the game add accessories.",
        on_enable = function(_r: any)
            if lock == nil then
                local ok, why = lock_on()
                if not ok then
                    error(why or "no player")
                end
            end
        end,
        on_disable = function(_r: any)
            lock_off()
        end,
        on_tick = function(_dt: number, _r: any)
            if rows.lock == nil or rows.lock.value ~= true then
                lock_tick()
            end
        end,
    })
    rows.rand = oo:list({
        label = "Random outfit every (saved!)",
        items = RANDOM_EVERY,
        default = if type(stored_every) == "number" and stored_every >= 0 and stored_every <= 3 then math.floor(stored_every) + 1 else 1,
        counter = true,
        help = "A random outfit every 5 / 10 / 30 s (the setting is saved).",
        on_change = function(idx: number, _it: any, _r: any)
            store_set("randomOutfitEvery", idx - 1)
            rand_next = now() + (RANDOM_EVERY_S[idx] or 0)
        end,
    })
    -- Settings > Disable all mods also stops the timer (it is a list, not a toggle, so the core would not)
    if type(L.on_disable_all) == "function" then
        L.on_disable_all(function()
            if rows.rand ~= nil and rows.rand.value ~= 1 then
                L.set(rows.rand, 1)
            end
        end)
    end

    ------------------------------------------------------------------- Wardrobe Menu
    L.page("wardrobe", "Wardrobe Menu", {
        on_open = function(_page: any, _param: any)
            cam.focus = "full"
            -- the catalogues every Wardrobe page reads, loaded one per tick before they are needed
            prefetch({ "cloth_names", "cloth_prod", "outfit_gro" })
        end,
        on_close = function(_page: any)
            preview_cancel()
        end,
    })
    local wd = L.get_page("wardrobe")
    rows.cam = wd:toggle({
        label = "Wardrobe cam (right stick turns)",
        default = false,
        icon = icon(0x6B01EA3B),
        icon_hash = 0x6B01EA3B,
        help = "Camera on the character while browsing clothes; the right stick turns and zooms.",
        on_disable = function(_r: any)
            cam_destroy()
        end,
        on_tick = function(dt: number, r: any)
            cam_tick(dt, r)
        end,
        on_change = function(on: boolean, _r: any)
            if rows.face_cam ~= nil then
                L.set(rows.face_cam, on)
            end
        end,
    })
    wd:submenu("Game Ready Outfits", "game_ready_outfits", {
        icon = icon(0x3AC2ABE4),
        icon_hash = 0x3AC2ABE4,
        visible = function(_r: any): boolean
            return dressing_self()
        end,
        help = "32,319 complete outfits; another model's outfit gives the pieces your character can wear.",
    })
    wd:submenu("Outfit presets", "insp_ped_presets", {
        id = "presets_others",
        icon = icon(0x3AC2ABE4),
        icon_hash = 0x3AC2ABE4,
        visible = function(_r: any): boolean
            return not dressing_self()
        end,
        help = "Preset slots and ready outfits for the peds you dress.",
    })
    wd:submenu("Worn items (Cross: take off)", "worn_items", {
        help = "Everything worn; Cross takes a piece off / puts it back, Left / Right variant.",
    })
    rows.preview = wd:toggle({
        label = "Preview on me before equip",
        default = false,
        icon = icon(0x985827F),
        icon_hash = 0x985827F,
        visible = function(_r: any): boolean
            return dressing_self()
        end,
        help = "Try clothes and outfits on yourself: Cross again keeps them, Back keeps your look.",
        on_disable = function(_r: any)
            if pv ~= nil then
                coll_release(pv.coll)
                pv = nil
            end
        end,
    })
    for i, name in ipairs(TYPES) do
        wd:submenu(name, "wardrobe_items", {
            id = "type" .. tostring(i - 1),
            param = (i - 1) * 65536,
            help = name .. " items of the 43,652-item catalogue, grouped by product and colour; they load without a nearby NPC wearing them.",
        })
    end
    wd:submenu("Save current outfit (Outfit presets)", "outfit_presets", {
        icon = icon(0x985827F),
        icon_hash = 0x985827F,
        help = "Opens Outfit Preset Menu to save the current outfit into a slot.",
    })

    L.page("wardrobe_items", "Wardrobe items", {
        on_open = function(page: any, param: any)
            local t = math.floor((tonumber(param) or 0) / 65536)
            if t < 0 or t > 9 then
                t = 0
            end
            build_items(page, t)
        end,
        on_close = function(_page: any)
            preview_cancel()
        end,
        on_tick = function(_dt: number, page: any)
            if L.pressed("rb") then
                jump_product(page, 1)
            elseif L.pressed("lb") then
                jump_product(page, -1)
            end
        end,
    })
    L.page("game_ready_outfits", "Game Ready Outfits", {
        on_open = function(page: any, _param: any)
            cam.focus = "full"
            build_gro_groups(page)
        end,
    })
    L.page("ready_outfits", "Ready outfits", {
        on_open = function(page: any, param: any)
            cam.focus = "full"
            if type(param) == "table" and type(param.group) == "number" then
                build_gro_group(page, param.group)
            else
                page.title = "Ready outfits"
                built.gro = 0
                local targets = ward_targets()
                build_ready_rows(page, targets, false)
            end
        end,
        on_close = function(_page: any)
            preview_cancel()
            save_seen()
        end,
    })
    L.page("worn_items", "Worn items", {
        on_open = function(page: any, _param: any)
            cam.focus = "full"
            local targets, self_only = ward_targets()
            build_worn(page, targets, self_only)
        end,
    })
    L.page("their_outfits", "Ready outfits (other character)", {
        on_open = function(page: any, param: any)
            local k = if type(param) == "number" then math.floor(param / 65536) else 0
            local me = L.ped()
            local targets: { string } = {}
            local their = true
            if k == 4 then
                targets = inspector_selected()
                their = false
                if #targets == 0 then
                    page:clear()
                    page:info({ label = "Select peds in the Peds Menu", value = "" })
                    return
                end
            else
                local ch = if k == 3 then JASON elseif k == 2 then LUCIA else (if char_of(me) == JASON then LUCIA else JASON)
                local p = story_ped(ch)
                if p ~= nil and p == me then
                    their = false
                end
                if p == nil then
                    page:clear()
                    page:info({ label = "Your partner is not around", value = "" })
                    return
                end
                if their and distance_to(p :: string) > 15 then
                    page:clear()
                    page:info({ label = "Lucia / Jason must be next to you", value = "" })
                    return
                end
                targets = { p :: string }
            end
            build_ready_rows(page, targets, their)
        end,
    })

    ------------------------------------------------------------------- Outfit Preset Menu
    local function preset_target(): string?
        local p = L.page_param("outfit_presets")
        if type(p) == "table" then
            p = p.ped
        end
        if type(p) == "string" and L.exists(p) then
            return p
        end
        return L.ped()
    end
    local op = L.page("outfit_presets", "Outfit Preset Menu")
    rows.slot = op:slider({ label = "Slot", min = 1, max = 20, step = 1, default = 1, help = "Outfit preset slot 1-20." })
    op:info({
        label = "In this slot",
        value_text = function(_r: any): string?
            return slot_text(rows.slot.value)
        end,
    })
    op:action({
        label = "Save current outfit here",
        help = "Saves model + full outfit (and face) into the slot.",
        on_select = function(_r: any)
            local p = preset_target()
            if p == nil then
                notify("Not possible right now")
                return
            end
            save_slot(p :: string, rows.slot.value)
        end,
    })
    op:action({
        label = "Load (model, then outfit)",
        help = "Switches the model first, then puts on the outfit exactly as saved.",
        on_select = function(_r: any)
            local s = slots()[tostring(rows.slot.value)]
            if type(s) ~= "table" then
                notify("no presets saved yet")
                return
            end
            local model = up(s.m)
            local p = preset_target()
            if p ~= nil and p == L.ped() and model_of(p) ~= model then
                local ma = if type(L.shared) == "table" then L.shared.model_anim else nil
                if type(ma) ~= "table" or type(ma.change_model) ~= "function" then
                    notify("Model swap is not installed")
                    return
                end
                local story_body = model == BODY_LUCIA or model == BODY_JASON
                local swapped = type(ma.is_swapped) == "function" and ma.is_swapped() == true
                if story_body and swapped and type(ma.back_to_character) == "function" then
                    -- the slot is Jason / Lucia's own body: back to the story character, not a copy of it
                    pcall(ma.back_to_character)
                    L.util.forget_ped()
                end
                if model_of(L.ped()) ~= model then
                    pcall(ma.change_model, model)
                end
                L.util.forget_ped()
                p = L.ped()
                if p == nil or model_of(p) ~= model then
                    notify("Model change failed: outfit not loaded")
                    return
                end
            end
            outfit_change(p, "Load (model, then outfit)", function(q: string): (boolean, string?)
                return load_slot_on(q, s)
            end)
        end,
    })
    op:action({
        label = "Clear this slot",
        confirm = true,
        help = "Deletes the slot.",
        on_select = function(_r: any)
            local st = slots()
            st[tostring(rows.slot.value)] = nil
            if write_slots(st) then
                notify("Slot " .. tostring(rows.slot.value) .. " cleared")
            end
        end,
    })
    op:submenu("Saved outfits (XML)", "xml_outfits", {
        icon = icon(0x3AC2ABE4),
        icon_hash = 0x3AC2ABE4,
        help = "The outfit XML folder: save the current outfit, load one on someone, export the 20 slots.",
    })
    op:separator("Current model")
    op:action({
        label = "Naked (take off all clothes)",
        help = "Removes every clothing item from the current model.",
        on_select = function(_r: any)
            outfit_change(preset_target(), "Naked (take off all clothes)", naked)
        end,
    })
    op:action({
        label = "Random outfit",
        help = "A random outfit of the current model (your body and face stay).",
        on_select = function(_r: any)
            outfit_change(preset_target(), "Random outfit", random_outfit)
        end,
    })
    op:action({
        label = "Remove tattoos",
        help = "Removes all tattoos / decals from you.",
        on_select = function(_r: any)
            outfit_change(preset_target(), "Remove tattoos", remove_tattoos)
        end,
    })
    op:action({
        label = "Undo last change",
        help = "Undoes the last outfit change.",
        on_select = function(_r: any)
            outfit_change(preset_target(), "Undo last change", function(q: string): (boolean, string?)
                return undo_last(q)
            end, true)
        end,
    })
    op:separator("Nearest ped (30 m)")
    op:action({
        label = "Random outfit for nearest ped",
        help = "Random outfit on the nearest ped within 30 m.",
        on_select = function(_r: any)
            local p = nearest_ped(30)
            if p == nil then
                notify("Nobody nearby")
                return
            end
            outfit_change(p, "Random outfit for nearest ped", random_outfit)
        end,
    })
    op:action({
        label = "Remove tattoos of nearest ped",
        help = "Removes tattoos from the nearest ped.",
        on_select = function(_r: any)
            local p = nearest_ped(30)
            if p == nil then
                notify("Nobody nearby")
                return
            end
            outfit_change(p, "Remove tattoos of nearest ped", remove_tattoos)
        end,
    })
    op:separator("Jason / Lucia")
    op:submenu("Jason", "outfit_presets_jason", { icon = icon(0x7FB93CF1), icon_hash = 0x7FB93CF1, help = "Jason's ready outfits; load the slot on Jason." })
    op:submenu("Lucia", "outfit_presets_lucia", { icon = icon(0xD5C8A0CC), icon_hash = 0xD5C8A0CC, help = "Lucia's ready outfits; load the slot on Lucia." })
    op:info({
        label = "Presets file",
        value_text = function(_r: any): string?
            local n = count_slots()
            if slots_status == "write error" then
                return "error"
            end
            if n == 0 then
                return "empty"
            end
            return string.format("%s (%d)", if slots_status == "empty" then "saved" else slots_status, n)
        end,
    })

    local function load_on_char(ch: number)
        local s = slots()[tostring(rows.slot.value)]
        if type(s) ~= "table" then
            notify("no presets saved yet")
            return
        end
        local me = L.ped()
        local p = if char_of(me) == ch then me else story_ped(ch)
        if p == nil then
            notify("Your partner is not around")
            return
        end
        if p ~= me and distance_to(p :: string) > 15 then
            notify(char_name(ch) .. " must be next to you")
            return
        end
        outfit_change(p, "Load this slot on " .. char_name(ch), function(q: string): (boolean, string?)
            return load_slot_on(q, s)
        end)
    end
    local pj = L.page("outfit_presets_jason", "Jason")
    pj:submenu("Ready outfits", "their_outfits", { param = 0x30000, icon = icon(0x985827F), icon_hash = 0x985827F, help = "Opens Ready outfits." })
    pj:action({
        label = "Load this slot on Jason",
        help = "Loads the selected preset slot on Jason.",
        on_select = function(_r: any)
            load_on_char(JASON)
        end,
    })
    local pl = L.page("outfit_presets_lucia", "Lucia")
    pl:submenu("Ready outfits", "their_outfits", { param = 0x20000, icon = icon(0x985827F), icon_hash = 0x985827F, help = "Opens Ready outfits." })
    pl:action({
        label = "Load this slot on Lucia",
        help = "Loads the selected preset slot on Lucia.",
        on_select = function(_r: any)
            load_on_char(LUCIA)
        end,
    })

    ------------------------------------------------------------------- Face Editor
    local function face_back()
        if face.state == "loaded" then
            -- the picked face was not kept: the previous face comes back
            L.run("Reset face (back)", function()
                wait_free(15000)
                local me = L.ped()
                if me ~= nil and face.state == "loaded" then
                    outfit_change(me, "Reset face", reset_face, true)
                end
            end)
        end
    end
    L.page("face_editor", "Face Editor", {
        on_open = function(_page: any, _param: any)
            cam.focus = "face"
            prefetch({ "face_data" })
        end,
        on_close = function(_page: any)
            face_back()
        end,
    })
    local fe = L.get_page("face_editor")
    rows.face_cam = fe:toggle({
        label = "Wardrobe cam",
        default = false,
        icon = icon(0xFB434B6B),
        icon_hash = 0xFB434B6B,
        help = "Face camera while editing; the right stick turns and zooms.",
        on_change = function(on: boolean, _r: any)
            if rows.cam ~= nil then
                L.set(rows.cam, on)
            end
        end,
    })
    fe:info({ label = "Right stick", value = "Orbit / zoom", icon = icon(0xFB434B6B), icon_hash = 0xFB434B6B, help = "The right stick orbits / zooms the face camera." })
    fe:submenu("Face presets", "face_presets", {
        icon = icon(0xFB434B6B),
        icon_hash = 0xFB434B6B,
        help = "Faces of this story character (545 for Lucia, 849 for Jason).",
    })
    fe:action({
        label = function(_r: any): string
            return if face.state == "loaded" then "Keep face until outfit change" else "Face preset"
        end,
        id = "face_preset",
        icon = icon(0xFB434B6B),
        icon_hash = 0xFB434B6B,
        instant = true,
        value_text = function(_r: any): string?
            if face.state == "loaded" then
                return nil
            end
            return face.state
        end,
        help = function(_r: any): string?
            if face.state == "loaded" then
                return "Keeps the picked face without losing your clothes."
            end
            return "State of the picked face."
        end,
        on_select = function(_r: any)
            if face.state == "loaded" then
                face.state = "Kept"
                notify("Face kept")
            end
        end,
    })
    fe:slider({
        label = "Head scale",
        min = 0,
        max = 100,
        step = 5,
        default = 0,
        icon = icon(0xFB434B6B),
        icon_hash = 0xFB434B6B,
        enabled = false,
        disabled_text = "Head scale: Unavailable",
        help = "Head size (only when the model supports it). PC: Unavailable (no native for head morphs).",
    })
    fe:slider({
        label = "Ear shape",
        min = 0,
        max = 100,
        step = 5,
        default = 0,
        icon = icon(0xFB434B6B),
        icon_hash = 0xFB434B6B,
        enabled = false,
        disabled_text = "Ear shape: Unavailable",
        help = "Ear shape (only when the model supports it). PC: Unavailable (no native for ear morphs).",
    })
    fe:action({
        label = "Reset face",
        icon = icon(0xFB434B6B),
        icon_hash = 0xFB434B6B,
        help = "Restores the previous face.",
        on_select = function(_r: any)
            outfit_change(L.ped(), "Reset face", reset_face, true)
        end,
    })

    L.page("face_presets", "Face presets", {
        on_close = function(_page: any)
            -- Back to the Face Editor keeps the picked face for "Keep face"; the menu closing here leaves
            -- the Face Editor as well, so the face goes back as it does there
            if not L.is_open() then
                face_back()
            end
        end,
        on_open = function(page: any, _param: any)
            cam.focus = "face"
            local me = L.ped()
            local ch = char_of(me)
            local recs, labels, tag = face_list(ch)
            if me ~= nil and recs ~= nil and labels ~= nil and tag == built.face and #page:rows_list() > 1 then
                return -- the same character's 545 / 849 rows are already built: no rebuild on every open
            end
            page:clear()
            built.face = ""
            if me == nil or recs == nil or labels == nil then
                page:info({ label = "Story character required", value = "" })
                return
            end
            built.face = tag
            local n = math.floor(#(recs :: string) / 46)
            for i = 1, n do
                local idx = i
                page:action({
                    label = string.format("%d. %s", idx, line_of("face_" .. tag, labels :: string, idx) or "Face"),
                    id = "f" .. tostring(idx),
                    on_select = function(_r: any)
                        local rec = string.sub(recs :: string, (idx - 1) * 46 + 1, idx * 46)
                        local before = face.state
                        face.state = "Loading..."
                        local ok = outfit_change(L.ped(), "Face presets", function(q: string): (boolean, string?)
                            return apply_face(q, rec)
                        end, true)
                        face.state = if ok then "loaded" else before
                    end,
                })
            end
        end,
    })
end

function S.on_tick(_dt: number)
    -- Random outfit every 5 / 10 / 30 s
    local r = rows.rand
    if r ~= nil and r.value > 1 then
        local t = now()
        if rand_next == 0 then
            rand_next = t + (RANDOM_EVERY_S[r.value] or 30)
        end
        if t >= rand_next and not outfit_busy and not L.job_running("Random outfit every") then
            rand_next = t + (RANDOM_EVERY_S[r.value] or 30)
            local me = L.ped()
            if me ~= nil then
                L.run("Random outfit every", function()
                    outfit_change(me, "Random outfit", random_outfit, true)
                end)
            end
        end
    end
    -- the menu changed the body (model swap, respawn): stale per-ped state goes
    if L.ped_changed() then
        local me = L.ped()
        if pv ~= nil and pv.ped ~= me then
            coll_release(pv.coll)
            pv = nil
        end
        if face.ped ~= nil and face.ped ~= me then
            face.prev = nil
            face.ped = nil
            face.state = "Original"
        end
    end
end

function S.on_unload(_reason: string)
    cam_destroy()
    if lock ~= nil then
        coll_release(lock.coll)
        lock = nil
    end
    if undo ~= nil then
        coll_release(undo.coll)
        undo = nil
    end
    if pv ~= nil then
        coll_release(pv.coll)
        pv = nil
    end
    for p, c in pairs(orig_look) do
        coll_release(c)
        orig_look[p] = nil
    end
    orig_order = {}
    for _, h in ipairs(L.tracked("wardrobe_helper")) do
        L.delete(h)
    end
end

return S
