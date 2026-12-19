-- Leonida Menu (PC) - section "inspector": clothes of other peds (Wardrobe, Outfit presets,
-- Strip, Copy outfit to me, Their ready outfits). Loading this module calls no native.
--
-- PC mechanism (the same one model_anim.luau uses for the player, proven on 1.0.2.1):
--   outfit collections - MISC::_REQUEST_OUTFIT_COLLECTION, _COPY_PED_OUTFIT_TO_COLLECTION,
--   VISE::_GET_OUTFIT_COLLECTION_ITEM, _INSERT_ / _REMOVE_OUTFIT_COLLECTION_ITEM(S_WITH_TAG),
--   VISE::_LOAD_OUTFIT_COLLECTION + _GET_APPEARANCE_OF_OUTFIT_COLLECTION + _HAS_OUTFIT_REQUEST_LOADED
--   + INVENTORY::_APPLY_INVENTORY_ITEM_TO_PED (VISE luau-cookbook "Dressing a Ped From an Outfit
--   Collection"); a model's ready outfit with VISE::_REQUEST_MODEL_OUTFIT. The quick strip forces the
--   collection on at once (MISC::_FORCE_APPLY_OUTFIT_*_FROM_COLLECTION_TO_PED, VISE Menu strip path,
--   fun_lib.luau F.strip). Nothing here saves the game.

local IL = require("leonida/sections/inspector_lib")

local IO = {}

local NO_ITEM = "0x0000000000000000"

local GROUPS = {
    { name = "Head & Eyes", tags = { "head", "heads", "eyes", "teeth", "skin" } },
    { name = "Hair", tags = { "hair", "hairstyles", "hair_styles", "hairaccessories", "hair_accessories" } },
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
        tags = {
            "accessories", "hats", "headwear", "glasses", "sunglasses", "eyewear", "goggles", "headphones", "helmets", "bandanas",
            "neckwear", "masks", "gloves", "bags", "backpacks", "bagstraps", "belts", "holsters", "necklaces", "bracelets",
            "watches", "anklets", "earrings", "rings", "jewellery", "jewelry", "badges", "dogtags", "suspenders", "aprons",
        },
    },
}

-- the quick strip's clothing tags (VISE Menu object_ped_catalog.hpp kWardrobeStripTags)
local STRIP_TAGS = { "outfits", "hats", "eyewear", "masks", "shirts_full", "coats", "pants", "boots", "accessories", "jewelry" }

-- body tags that never come off (VISE cookbook: a copy without its body takes the head off)
local BODY_TAGS = { "head", "heads", "eyes", "teeth", "skin", "hair", "hairstyles", "stubble" }

local function up(s: any): string
    local t = tostring(s or "")
    if string.match(t, "^0[xX]") then
        return "0x" .. string.upper(string.sub(t, 3))
    end
    return string.upper(t)
end

----------------------------------------------------------------------------- collections

local function coll_ok(c: any): boolean
    return type(c) == "number" and c ~= 0 and (c % 65536) ~= 65535
end

local function coll_new(): number?
    local ok, c = pcall(vise.native.call, "MISC::_REQUEST_OUTFIT_COLLECTION", "->u32")
    if ok and coll_ok(c) then
        return IL.signed32(c)
    end
    return nil
end

function IO.release(c: number?)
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
    IO.release(c)
    return nil
end
IO.copy = coll_copy

local function coll_items(c: number): { string }
    local out = {}
    for i = 0, 255 do
        local ok, item = pcall(vise.native.call, "VISE::_GET_OUTFIT_COLLECTION_ITEM", "i32,i32->u64", c, i)
        if not ok or type(item) ~= "string" or item == NO_ITEM then
            break
        end
        table.insert(out, up(item))
    end
    return out
end

local function coll_insert(c: number, item: string): boolean
    local ok, done = pcall(vise.native.call, "MISC::_INSERT_OUTFIT_COLLECTION_ITEM", "i32,u64->b", c, item)
    return ok and done == true
end

local function coll_remove_tag(c: number, tag: string): number
    local h = IL.joaat(tag)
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

local function body_items(items: { string }): { [string]: boolean }
    local out: { [string]: boolean } = {}
    local c = coll_new()
    if c == nil then
        return out
    end
    for _, it in ipairs(items) do
        coll_insert(c :: number, it)
    end
    for _, tag in ipairs(BODY_TAGS) do
        coll_remove_tag(c :: number, tag)
    end
    local left: { [string]: boolean } = {}
    for _, it in ipairs(coll_items(c :: number)) do
        left[it] = true
    end
    IO.release(c)
    for _, it in ipairs(items) do
        if not left[it] then
            out[it] = true
        end
    end
    return out
end

local function keep_body(c: number, body: { [string]: boolean })
    local now_in: { [string]: boolean } = {}
    for _, it in ipairs(coll_items(c)) do
        now_in[it] = true
    end
    for it, _ in pairs(body) do
        if not now_in[it] then
            coll_insert(c, it)
        end
    end
end

local function strip_safe(c: number, only_clothes: boolean, names: { [string]: boolean }?): number
    local body = body_items(coll_items(c))
    local n = strip_groups(c, only_clothes, names)
    if n > 0 then
        keep_body(c, body)
    end
    return n
end

-- Loads a collection's look and puts it on the ped (job only). Releases `c`.
local function apply_coll(p: string, c: number): (boolean, string?)
    local L = IL.L
    local ok, taken = pcall(vise.native.call, "VISE::_LOAD_OUTFIT_COLLECTION", "i32->b", c)
    if not ok or taken ~= true then
        IO.release(c)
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
    IO.release(c)
    if not done then
        return false, "Not possible right now"
    end
    return true, nil
end

-- Forces a collection onto a ped at once (no wait; main tick). The collection is released 2 s later.
function IO.force(p: string, c: number): boolean
    local oka, a = pcall(vise.native.call, "MISC::_FORCE_APPLY_OUTFIT_AND_OVERRIDES_FROM_COLLECTION_TO_PED", "i32,u64,h,u64,u64,i32->b",
        c, 0, p, 0, 0, 0)
    local applied = oka and a == true
    if not applied then
        local okb, b = pcall(vise.native.call, "MISC::_FORCE_APPLY_OUTFIT_FROM_COLLECTION_TO_PED", "i32,u64,h,i32->b", c, 0, p, 0)
        applied = okb and b == true
    end
    -- released 2 s later (the forced look needs it meanwhile); an unload releases it at once
    IL.later(2, function()
        IO.release(c)
    end, true)
    return applied
end

----------------------------------------------------------------------------- quick changes

-- Takes the clothes off at once (main tick; fun_lib.luau F.strip).
function IO.strip(p: string): boolean
    pcall(vise.native.call, "PED::KNOCK_OFF_PED_PROP", "h,b,b,b,b->", p, false, true, true, true)
    local c = coll_new()
    if c == nil then
        return false
    end
    local okc, copied = pcall(vise.native.call, "MISC::_COPY_PED_OUTFIT_TO_COLLECTION", "h,i32->b", p, c)
    local removed = 0
    if okc and copied == true then
        for _, tag in ipairs(STRIP_TAGS) do
            local th = IL.signed32(IL.joaat(tag))
            for _ = 1, 16 do
                local okr, r = pcall(vise.native.call, "MISC::_REMOVE_OUTFIT_COLLECTION_ITEMS_WITH_TAG", "i32,i32->b", c, th)
                if not okr or r ~= true then
                    break
                end
                removed += 1
            end
        end
    end
    if removed == 0 then
        IO.release(c)
        return false
    end
    return IO.force(p, c :: number)
end

-- Job: every clothing group off (body stays).
function IO.naked(p: string): (boolean, string?)
    local c = coll_copy(p)
    if c == nil then
        return false, "Not possible right now"
    end
    if strip_safe(c :: number, true, nil) == 0 then
        IO.release(c)
        return false, "Nothing worn"
    end
    return apply_coll(p, c :: number)
end

-- Job: tattoos off.
function IO.remove_tattoos(p: string): (boolean, string?)
    pcall(vise.native.call, "PED::CLEAR_PED_DECORATIONS", "h->", p)
    local c = coll_copy(p)
    if c == nil then
        return true, nil
    end
    if strip_safe(c :: number, false, { Tattoos = true }) == 0 then
        IO.release(c)
        return true, nil
    end
    return apply_coll(p, c :: number)
end

-- Job: the clothes of `src` on `p` (p's body, face and hair stay; model_anim.luau dress_from).
function IO.dress_from(p: string, src: string): (boolean, string?)
    local mine = coll_copy(p)
    if mine == nil then
        return false, "Not possible right now"
    end
    strip_safe(mine :: number, true, nil)
    local theirs = coll_copy(src)
    if theirs == nil then
        IO.release(mine)
        return false, "Not possible right now"
    end
    local all = coll_items(theirs :: number)
    local body = body_items(all)
    strip_groups(theirs :: number, true, nil)
    for _, it in ipairs(coll_items(theirs :: number)) do
        body[it] = true
    end
    IO.release(theirs)
    local n = 0
    for _, it in ipairs(all) do
        if not body[it] and coll_insert(mine :: number, it) then
            n += 1
        end
    end
    if n == 0 then
        IO.release(mine)
        return false, "No outfits"
    end
    return apply_coll(p, mine :: number)
end

local function equipped_outfit(p: string): number
    local ok, o = pcall(vise.native.call, "PED::_GET_EQUIPPED_OUTFIT_FOR_PED", "h->u32", p)
    if ok and type(o) == "number" then
        return o
    end
    return 0
end
IO.equipped_outfit = equipped_outfit

-- Job: a random outfit of the ped's own model. The game dresses a new ped of the model at random;
-- its clothes go on the ped and the hidden helper is deleted (model_anim.luau random_outfit).
function IO.random_outfit(p: string): (boolean, string?)
    local L = IL.L
    local model = IL.model_of(p)
    if model == nil or not IL.is_human(p) then
        return false, "not a ped model"
    end
    local x, y, z = L.coords(p)
    local fx, fy = L.forward(p)
    if x == nil or fx == nil then
        return false, "Not possible right now"
    end
    local tmp, err = IL.spawn_ped(model :: string, (x :: number) - (fx :: number) * 4, (y :: number) - (fy :: number) * 4, z :: number, 0)
    if tmp == nil then
        return false, err
    end
    L.track(tmp :: string, "inspector_helper", true)
    IL.freeze(tmp :: string, true)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", tmp, false, false, false)
    IL.visible(tmp :: string, false)
    local waited = 0
    while waited < 2500 do
        L.wait(100)
        waited += 100
        if waited >= 1200 and equipped_outfit(tmp :: string) ~= 0 then
            break
        end
    end
    -- the helper goes whatever happens while dressing
    local ok, done, msg = pcall(IO.dress_from, p, tmp :: string)
    L.untrack(tmp :: string)
    L.delete(tmp)
    if not ok then
        error(done, 0)
    end
    return done, msg
end

-- Job: a model's ready outfit on a ped (VISE::_REQUEST_MODEL_OUTFIT, cookbook "Dressing a Ped in a
-- Model's Outfit"; model_anim.luau apply_model_outfit).
function IO.wear_ready(p: string, model: string, outfit: number): (boolean, string?)
    local L = IL.L
    local ok, req = pcall(vise.native.call, "VISE::_REQUEST_MODEL_OUTFIT", "u64,u32->h", model, outfit)
    if not ok or type(req) ~= "string" or req == IL.ZERO_H then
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
    pcall(vise.native.call, "MISC::_RELEASE_OUTFIT_REQUEST", "h->", req)
    if not applied then
        return false, "Not possible right now"
    end
    return true, nil
end

----------------------------------------------------------------------------- outfit preset slots

-- The 20 preset slots are the ones Player Model Menu > Outfit presets saves (model_anim.luau keeps
-- them under the section-data key "outfits": { ["1"] = { m = model, n = name, o = outfit, i = items } }).
-- They are only read here.
local function slots(): { [string]: any }
    local ok, st = pcall(IL.L.store_get, "outfits")
    if ok and type(st) == "table" then
        return st
    end
    return {}
end

function IO.slot_text(i: number): string
    local s = slots()[tostring(i)]
    if type(s) ~= "table" or type(s.i) ~= "string" then
        return "empty"
    end
    -- the same text as Player Model Menu > Outfit presets (wardrobe.luau slot_text)
    local o = tonumber(s.o) or 0
    return string.format("%s, outfit # %s", tostring(s.n or s.m or "?"), if o ~= 0 then string.format("%08X", o % 4294967296) else "-")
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

-- Job: the saved items of slot i on ped p (asks for the slot's model outfit first when the game
-- turns pieces away, as model_anim.luau coll_from_items does).
function IO.load_slot(p: string, i: number): (boolean, string?)
    local L = IL.L
    local s = slots()[tostring(i)]
    if type(s) ~= "table" then
        return false, "no presets saved yet"
    end
    local items = slot_items(s)
    if #items == 0 then
        return false, "no presets saved yet"
    end
    local function fill(): (number?, number)
        local c = coll_new()
        if c == nil then
            return nil, 0
        end
        local refused = 0
        for _, it in ipairs(items) do
            if not coll_insert(c :: number, it) then
                refused += 1
            end
        end
        return c, refused
    end
    local c, refused = fill()
    if c ~= nil and refused > 0 and type(s.m) == "string" and tonumber(s.o) ~= nil and tonumber(s.o) ~= 0 then
        local ok, req = pcall(vise.native.call, "VISE::_REQUEST_MODEL_OUTFIT", "u64,u32->h", up(s.m), tonumber(s.o))
        if ok and type(req) == "string" and req ~= IL.ZERO_H then
            local waited = 0
            while waited <= 8000 do
                local okl, yes = pcall(vise.native.call, "MISC::_HAS_OUTFIT_REQUEST_LOADED", "h->b", req)
                if okl and yes == true then
                    break
                end
                L.wait(50)
                waited += 50
            end
            IO.release(c)
            c, refused = fill()
            pcall(vise.native.call, "MISC::_RELEASE_OUTFIT_REQUEST", "h->", req)
        end
    end
    if c == nil then
        return false, "Not possible right now"
    end
    return apply_coll(p, c :: number)
end

-- Ready outfits known for a model: worn by the peds given, plus the ones Player Model Menu has seen
-- on that model (model_anim.luau keeps them under "outfits_seen"; read only).
function IO.seen_outfits(model: string): { number }
    local out: { number } = {}
    local ok, st = pcall(IL.L.store_get, "outfits_seen")
    if ok and type(st) == "table" then
        local list = st[model] or st[string.lower(model)]
        if type(list) == "table" then
            for _, o in ipairs(list) do
                if type(o) == "number" and o ~= 0 and table.find(out, o) == nil then
                    table.insert(out, o)
                end
            end
        end
    end
    return out
end

return IO
