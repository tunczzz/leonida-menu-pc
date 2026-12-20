-- Leonida Menu (PC) - section model_anim (v0.7): Player Model Menu, Model Swap, Soft swap, Model Changer (2,475
-- models in 26 categories, typed name or hash, Favorites, Last 10 models), Body shape + Fine sliders, Skin tone,
-- and the Animations Menu (quick lists, paired, All animations catalogue, face / scenarios / voice, Favorites,
-- Playing now).
--
-- Contract: docs/CORE_API.md. Row tree: docs/v07/spec_v07.json. Row-by-row notes: docs/sections_v07/model_anim.md.
-- The outfit / wardrobe pages belong to wardrobe.luau; this section only links to them and exposes the shared
-- helpers in L.shared.model_anim (documented in docs/sections_v07/model_anim.md).
--
-- PC mechanisms (proven on GTA VI 1.0.2.1 by other PC tools):
--  * Model change = create a ped of the model (VISE::_CREATE_PED), move control into it with
--    PLAYER::_CHANGE_PLAYER_TO_PED (0, ped, true, false, false) and park the story character (hidden, frozen, no
--    collision, never deleted). Same flow as the VISE Menu trainer and Kerosene (game.cpp).
--  * Outfits = outfit collections (VISE cookbook "Dressing a Ped From an Outfit Collection").
--  * Animations: catalogue clips with vise.anim.play (VISE's PLAY_ENTITY_SCRIPTED_ANIM wrapper), the dictionary
--    checked with vise.anim.dict_exists first; scenarios with TASK::TASK_START_SCENARIO_IN_PLACE_HASH.
--  * Body shape: bone scale overrides with vise.anim.pose (VISE's pose pass service) on the body helper bones
--    (bm_* names verified in the game's body rigs by the vi-body mod).
--
-- Rules kept here: no natives in init or at module top level; every native is written literally and
-- pcall-wrapped; nothing saves the game. Waits only inside jobs (action / input rows, L.run). Big lists are
-- required on first open of their page and built in chunks inside a job.

-- Helpers moved off the main chunk (Luau allows at most 200 locals per function).
local PADX = require("leonida/pad") -- controller reads with the helper fallback
local H = {}
local D = require("leonida/sections/model_anim_data")

local S = {}
local L: any = nil

----------------------------------------------------------------------------- constants

local JASON = 0x072B3FF4 -- joaat("player_jason")
local LUCIA = 0xD058819F -- joaat("player_lucia")
local BODY_LUCIA = "0x6B13B6B43F959856" -- vise-validate: model-hash (player_story000_00, Lucia)
local BODY_JASON = "0xFBF1DAE41545B75D" -- vise-validate: model-hash (player_story000_01, Jason)
local NAME_LUCIA = "player_story000_00"
local NAME_JASON = "player_story000_01"
-- An outfit request is 12 bytes (u64 key + i32); the native leaves bytes 12..15 of the handle unwritten.
H.ZERO12 = string.rep("\0", 12)
local NO_ITEM = "0x0000000000000000"

local PLAY_ON = { "Me", "Nearest ped", "All nearby peds on foot", "My bodyguards", "My clones", "Spooner ped (selected)", "All Spooner peds" }
H.BLEND = { "Off", "Smooth", "Very smooth" }
H.BLEND_S = { 0.1, 0.5, 1.0 } -- seconds (vise.anim.play clamps to 0..1)
H.SYNC = { "Off", "Me", "Nearest ped", "A bodyguard", "Spooner ped (selected)" }
H.WALK = {
    "Off", "Angry", "Agitated", "Furious", "Cautious", "Excited", "Nervous", "Relaxed", "Anxious", "Scared", "Panic",
    "Curious", "Brave", "Combat", "WTF", "Shocked (Lucia)", "Sexy (Lucia)",
}
-- Walk style keys, one per H.WALK item (v0.7 "r46b walk style %d key %x": table at 0x14e9f0 of the menu image
-- inside LeonidaLoader_v0.7.elf). Each is joaat("default_<MOOD>") (ANGRY .. NERVOUS, WTF, SHOCKED checked).
-- 0 = Off: PED::_CLEAR_PED_WALK_STYLE.
H.WALK_KEY = {
    0, 0x502D5CE1, 0x03A85399, 0x0AFCB0BE, 0xAC96F5CC, 0x1D903E27, 0xD8675EA5, 0x6E528256, 0x441CFF7B, 0xD7B5370A,
    0x0A30508D, 0x0B104905, 0x1824D3D8, 0x11E5D404, 0xDF53FB4D, 0xE9CB5DE5, 0xD089DDCA,
}
-- the walk style in use and the ped it is on (re-applied to the new ped after a model change, as v0.7 does)
H.walk = { key = 0, ped = nil :: any, next = 0 }
H.QUICK_ROWS = { "Club", "Dances", "Fun", "Gestures", "Party", "Sexy", "Strip club", "Twerk" }

-- v0.7 row icon hashes (spec "icon"). Drawn when the engine maps them (L.icons[hash] -> glyph); always passed
-- as opts.icon_hash so the engine can map them later.
local ICON = {
    outfit = "0x3b82b0c7",
    swap = "0xaee1aee3",
    reset = "0x985827f",
    fav = "0xdf3c93",
    body = "0x656468a7",
    face = "0xfb434b6b",
    soft = "0xd5c8a0cc",
    playing = "0xc4c0cafe",
    guard = "0xbc57ccc5",
    facetype = "0xd8168ea8",
    main_player = "0x985827f",
    main_anim = "0x5fd0bcd5",
}

-- Body tags (VISE cookbook: a copy with its body taken out loses its head): never removed by a tag removal.
H.BODY_TAGS = { "head", "heads", "eyes", "teeth", "skin", "hair", "hairstyles", "stubble" }

-- Lazily required data modules (literal names so the validator can check them).
H.CHAR_FILES = {
    function(): any
        return require("leonida/sections/data/chars_1")
    end,
}
H.ANIM_FILES = {
    { function(): any return require("leonida/sections/data/anim_1_1") end },
    { function(): any return require("leonida/sections/data/anim_2_1") end },
    { function(): any return require("leonida/sections/data/anim_3_1") end },
    { function(): any return require("leonida/sections/data/anim_4_1") end },
    { function(): any return require("leonida/sections/data/anim_5_1") end },
    {
        function(): any return require("leonida/sections/data/anim_6_1") end,
        function(): any return require("leonida/sections/data/anim_6_2") end,
    },
    { function(): any return require("leonida/sections/data/anim_7_1") end },
    {
        function(): any return require("leonida/sections/data/anim_8_1") end,
        function(): any return require("leonida/sections/data/anim_8_2") end,
    },
    {
        function(): any return require("leonida/sections/data/anim_9_1") end,
        function(): any return require("leonida/sections/data/anim_9_2") end,
    },
    { function(): any return require("leonida/sections/data/anim_10_1") end },
    { function(): any return require("leonida/sections/data/anim_11_1") end },
    { function(): any return require("leonida/sections/data/anim_12_1") end },
    {
        function(): any return require("leonida/sections/data/anim_13_1") end,
        function(): any return require("leonida/sections/data/anim_13_2") end,
    },
    { function(): any return require("leonida/sections/data/anim_14_1") end },
}

-- Fine body controls (v0.7 Body shape sliders page, in order). bones: the body helper bones the control scales
-- (nil = no bone the PC can drive: the row is shown grey). kind: 1 fat, 2 muscle, 0 shape (Body fat / Body
-- muscle move every fat / muscle control with them). w: scale share at 100 %.
local FINE = {
    { sep = "Chest" },
    { key = "chest_fat", label = "Chest Fat (%)", min = -100, max = 150, kind = 1 },
    { key = "chest_muscle", label = "Chest Muscle (%)", min = -50, max = 150, kind = 2 },
    { key = "breast_size", label = "Breast Size (%)", min = -100, max = 150, kind = 0, w = 0.45, bones = { "bm_l_breast", "bm_r_breast" } },
    { key = "breast_height", label = "Breast Height (%)", min = -100, max = 150, kind = 0 },
    { key = "breast_spacing", label = "Breast Spacing (%)", min = -100, max = 150, kind = 0 },
    { key = "breast_round", label = "Breast Roundness (%)", min = -100, max = 150, kind = 0 },
    { key = "cleavage", label = "Cleavage (%)", min = -100, max = 150, kind = 0 },
    { key = "chest_height", label = "Chest Height (%)", min = -100, max = 150, kind = 0 },
    { sep = "Belly & Waist" },
    { key = "belly_fat", label = "Belly Fat (%)", min = -100, max = 150, kind = 1, w = 0.3, bones = { "bm_stomach", "bm_stomach_low" } },
    { key = "belly_muscle", label = "Belly Muscle (%)", min = -50, max = 150, kind = 2 },
    { key = "belly_round", label = "Belly Roundness (%)", min = -50, max = 150, kind = 0, w = 0.3, bones = { "bm_stomachupper" } },
    { key = "love_handles", label = "Love Handles (%)", min = -100, max = 150, kind = 1, w = 0.3, bones = { "bm_stomach_l_low", "bm_stomach_r_low" } },
    { key = "love_handles_muscle", label = "Love Handles Muscle (%)", min = -50, max = 150, kind = 2 },
    { sep = "Hips & Butt" },
    { key = "hip_fat", label = "Hip Fat (%)", min = -100, max = 150, kind = 1 },
    { key = "hip_muscle", label = "Hip Muscle (%)", min = -50, max = 150, kind = 2 },
    { key = "hip_width", label = "Hip Width (%)", min = -50, max = 150, kind = 0 },
    { key = "hip_height", label = "Hip Height (%)", min = -100, max = 150, kind = 0 },
    { key = "butt_fat", label = "Butt Fat (%)", min = -100, max = 150, kind = 1, w = 0.25, bones = { "bm_l_butt", "bm_r_butt" } },
    { key = "butt_muscle", label = "Butt Muscle (%)", min = -50, max = 150, kind = 2, w = 0.15, bones = { "bm_l_butt", "bm_r_butt" } },
    { key = "butt_size", label = "Butt Size (%)", min = -50, max = 150, kind = 0, w = 0.35, bones = { "bm_l_butt", "bm_r_butt" } },
    { sep = "Legs" },
    { key = "thigh_fat", label = "Thigh Fat (%)", min = -100, max = 150, kind = 1, w = 0.2, bones = { "bm_l_thigh", "bm_r_thigh" } },
    { key = "thigh_muscle", label = "Thigh Muscle (%)", min = -50, max = 150, kind = 2, w = 0.15, bones = { "bm_l_thigh", "bm_r_thigh" } },
    { key = "calf_fat", label = "Calf Fat (%)", min = -100, max = 150, kind = 1, w = 0.2, bones = { "bm_l_calf", "bm_r_calf" } },
    { key = "calf_muscle", label = "Calf Muscle (%)", min = -50, max = 150, kind = 2, w = 0.15, bones = { "bm_l_calf", "bm_r_calf" } },
    { sep = "Arms & Shoulders" },
    { key = "shoulder_fat", label = "Shoulder Fat (%)", min = -100, max = 150, kind = 1 },
    { key = "shoulder_muscle", label = "Shoulder Muscle (%)", min = -50, max = 150, kind = 2 },
    { key = "upper_arm_fat", label = "Upper Arm Fat (%)", min = -100, max = 150, kind = 1 },
    { key = "upper_arm_muscle", label = "Upper Arm Muscle (%)", min = -50, max = 150, kind = 2 },
    { key = "biceps", label = "Biceps (%)", min = -50, max = 150, kind = 2 },
    { key = "triceps", label = "Triceps (%)", min = -50, max = 150, kind = 2 },
    { key = "forearm_fat", label = "Forearm Fat (%)", min = -100, max = 150, kind = 1 },
    { key = "forearm_muscle", label = "Forearm Muscle (%)", min = -50, max = 150, kind = 2 },
    { sep = "Back & Neck" },
    { key = "back_fat", label = "Back Fat (%)", min = -100, max = 150, kind = 1 },
    { key = "back_muscle", label = "Back Muscle (%)", min = -50, max = 150, kind = 2 },
    { key = "neck_fat", label = "Neck Fat (%)", min = -100, max = 150, kind = 1 },
    { key = "neck_muscle", label = "Neck Muscle (%)", min = -50, max = 150, kind = 2 },
}
local FINE_BY_KEY: { [string]: any } = {}
for _, c in ipairs(FINE) do
    if c.key ~= nil then
        FINE_BY_KEY[c.key] = c
    end
end

-- Body shape page (grouped, 0..100 %): only the controls the PC can drive. { group, label, fine key }.
-- "body_fat" / "body_muscle" are the whole-body controls of the fine page.
H.GROUPED = {
    { "Whole body", "Body fat", "body_fat" },
    { "Whole body", "Body muscle", "body_muscle" },
    { "Chest", "Breast size", "breast_size" },
    { "Belly & Waist", "Belly", "belly_fat" },
    { "Belly & Waist", "Belly roundness", "belly_round" },
    { "Belly & Waist", "Love handles", "love_handles" },
    { "Hips & Butt", "Butt size", "butt_size" },
    { "Hips & Butt", "Butt fat", "butt_fat" },
    { "Hips & Butt", "Butt muscle", "butt_muscle" },
    { "Legs", "Thighs", "thigh_fat" },
    { "Legs", "Thigh muscle", "thigh_muscle" },
    { "Legs", "Calves", "calf_fat" },
    { "Legs", "Calf muscle", "calf_muscle" },
}

----------------------------------------------------------------------------- state

local morph = {
    orig = nil :: string?, -- the parked story character
    orig_char = 0, -- its persistent-character hash (Jason / Lucia)
    peds = {} :: { [string]: boolean }, -- peds this menu made and moved control into
    busy = false,
    soft = nil :: string?, -- "jason" / "lucia" when the current morph was made by Soft swap
    last_follow = 0,
    restored = false, -- reload state read once
    label = nil :: string?, -- what the menu called the model you became
    name = nil :: string?, -- its model name (or "0x..." hash) as picked / typed
    dead_since = 0, -- when the model you play was first seen dead (0 = alive)
    dead_check = 0,
}

local rows: any = {} -- rows other code needs
local picked_model: string? = nil -- last human model picked in Model Changer (Soft swap step 1)
local picked_label: string? = nil
local looks: { [string]: number } = {} -- ped -> remembered look (collection) for Reset my outfit
local looks_order: { string } = {}
local anim_state = {
    last = nil :: string?, -- label of the last played animation
    pending = nil :: any, -- Sync: first pick waiting for the partner's
    guard = 0, -- Playing now > Target guard (0 = all)
    keep = true, -- Playing now > Keep earlier animations
    face = nil :: any, -- last face clip { ped, dict, clip }
    param_frame = nil :: any, -- the Animations Menu push whose param set Play on
}
local playing: { any } = {} -- animations the menu started { h, label, who, anim, loop, ends }
local animal = {
    rt_prev = false,
    human_ped = nil :: string?,
    human = true,
    next_check = 0,
    until_t = 0,
    target = nil :: string?,
    me = nil :: string?,
    hit = false,
}
local soft = { next = 0, stable_since = 0, status = "off" }
local react_back: { { h: string, at: number } } = {} -- crowd peds whose reactions come back after a one-off animation
local tick_next = 0
local resolve_cache: { [string]: any } = {} -- full animation name -> { dict, clip } or false
local resolve_n = 0
local skin = { want = nil :: number?, at = 0, orig = {} :: { [string]: { string } } }
local body = {
    who = "", -- whose values are loaded ("jason", "lucia", "other")
    vals = {} :: { [string]: number },
    all = {} :: { [string]: { [string]: number } },
    loaded = false,
    dirty = false,
    save_at = 0,
    apply_at = -1, -- time to (re)apply the overrides, -1 = nothing pending
    applied_ped = nil :: string?,
    applied_any = false,
    seen_ped = nil :: string?,
    loading = false,
    pose_ok = false,
    pose_check = 0,
}
local fine_rows: { [string]: any } = {}

----------------------------------------------------------------------------- small helpers

local function now(): number
    return L.time()
end

local function notify(msg: string)
    L.notify(msg)
end

local function icon_opts(o: any, hash: string?): any
    if hash ~= nil then
        o.icon_hash = hash
        local map = L.icons
        if type(map) == "table" and type(map[hash]) == "string" then
            o.icon = map[hash]
        end
    end
    return o
end

local function h2hex(h: string): string
    return (string.gsub(h, ".", function(c: string): string
        return string.format("%02x", string.byte(c))
    end))
end

local function hex2h(s: any): string?
    if type(s) ~= "string" or #s ~= 32 or not string.match(s, "^%x+$") then
        return nil
    end
    return (string.gsub(s, "%x%x", function(x: string): string
        return string.char(tonumber(x, 16) :: number)
    end))
end

-- "0x" + upper-case hex digits (VISE's u64 form), whatever case it came in.
local function up(s: any): string
    local t = tostring(s or "")
    if string.match(t, "^0[xX]") then
        return "0x" .. string.upper(string.sub(t, 3))
    end
    return string.upper(t)
end

local function dist3(ax: number, ay: number, az: number, bx: number, by: number, bz: number): number
    local dx, dy, dz = ax - bx, ay - by, az - bz
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- language.json keys of the All animations rows keep the PS5 GFx escape "&amp;" ("Phone &amp; selfies (2018)").
-- The row shows "&", and the translation is looked up under the escaped key.
local function amp_label(text: string): () -> string
    local key = string.gsub(text, "&", "&amp;")
    return function(): string
        local t = L.tr(key)
        return (string.gsub(t, "&amp;", "&"))
    end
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

local function player_char(): number
    local ok, c = pcall(vise.native.call, "PLAYER::_GET_PLAYER_CHARACTER_HASH", "i32->u32", 0)
    if ok and type(c) == "number" then
        return c
    end
    return 0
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

-- The ped the game has for a story character now (nil when parked by the game).
local function story_ped(ch: number): string?
    if ch ~= JASON and ch ~= LUCIA then
        return nil
    end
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

local function is_story(p: string?): boolean
    if p == nil then
        return false
    end
    if char_of(p) ~= 0 then
        return true
    end
    return p == story_ped(JASON) or p == story_ped(LUCIA)
end

local function char_name(ch: number): string
    if ch == JASON then
        return "Jason"
    elseif ch == LUCIA then
        return "Lucia"
    end
    return "your character"
end

local function char_key(ch: number): string?
    if ch == JASON then
        return "jason"
    elseif ch == LUCIA then
        return "lucia"
    end
    return nil
end

-- The story character the player belongs to (the parked one while playing as a model).
function H.story_char_hash(): number
    if morph.orig ~= nil and morph.orig_char ~= 0 then
        return morph.orig_char
    end
    local ch = char_of(L.ped())
    if ch == 0 then
        ch = player_char()
    end
    return if ch == JASON or ch == LUCIA then ch else 0
end

local function partner_ped(): string?
    local me = L.ped()
    -- never the story character this menu parked (hidden, frozen) nor a model ped it made
    local ok, p = pcall(vise.native.call, "PLAYER::_GET_PARTNER_PED", "->h")
    if ok and L.exists(p) and p ~= me and p ~= morph.orig and not morph.peds[p] then
        return p
    end
    for _, ch in ipairs({ JASON, LUCIA }) do
        local sp = story_ped(ch)
        if sp ~= nil and sp ~= me and sp ~= morph.orig and not morph.peds[sp] then
            return sp
        end
    end
    return nil
end

local function distance_to(e: string): number
    local ax, ay, az = L.coords()
    local bx, by, bz = L.coords(e)
    if ax == nil or bx == nil then
        return math.huge
    end
    return dist3(ax :: number, ay :: number, az :: number, bx :: number, by :: number, bz :: number)
end

local function set_pos(e: string, x: number, y: number, z: number, heading: number?)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", e, x, y, z, false, false, false, 0.0)
    if heading ~= nil then
        pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", e, heading)
    end
end

function H.heading_to(e: string, target: string): number?
    local ax, ay = L.coords(e)
    local bx, by = L.coords(target)
    if ax == nil or bx == nil then
        return nil
    end
    return math.atan2(-((bx :: number) - (ax :: number)), (by :: number) - (ay :: number)) -- radians, GTA VI's unit
end

-- Soft swap step 1 (the human model last picked) survives a menu reload.
local pick_loaded = false
local function load_pick()
    if pick_loaded then
        return
    end
    pick_loaded = true
    local st = store_get("model_pick")
    if picked_model == nil and type(st) == "table" and type(st.m) == "string" and string.match(st.m, "^0x%x+$") then
        picked_model = st.m
        picked_label = if type(st.l) == "string" then st.l else nil
    end
end

local function set_pick(hash: string?, label: string?)
    pick_loaded = true
    picked_model = hash
    picked_label = label
    if hash ~= nil then
        store_set("model_pick", { m = hash, l = label })
    end
end

----------------------------------------------------------------------------- characters (lazy data)

local char_cache: { [number]: { { string } } } = {}
local label_map: { [string]: string }? = nil

-- { { model name, readable name } } of a Model Changer category (data/chars_<n>.luau, required on first use).
-- Parsing is catalogue work: inside a job it yields every 300 models; page builders call it from a job only
-- (main-tick callers use char_cache / label_of, which never parse on the main tick).
local function chars_of(ci: number): { { string } }
    local cached = char_cache[ci]
    if cached ~= nil then
        return cached
    end
    local list: { { string } } = {}
    local cat = D.CHAR_CATS[ci]
    local loader = if cat ~= nil then H.CHAR_FILES[cat.file] else nil
    if loader ~= nil then
        local ok, t = pcall(loader)
        if ok and type(t) == "table" and type(t[ci]) == "string" then
            local yield = L.can_wait()
            for part in string.gmatch(t[ci], "[^|]+") do
                local m, n = string.match(part, "^([^=]+)=(.+)$")
                if m ~= nil then
                    table.insert(list, { m :: string, n :: string })
                    if yield and #list % 300 == 0 then
                        L.wait(0)
                    end
                end
            end
            cached = char_cache[ci] -- another job may have parsed it meanwhile
            if cached ~= nil then
                return cached
            end
        else
            L.log_once("model_anim.chars", "model_anim: character data not installed (lib/leonida/sections/data/chars_*.luau)")
        end
    end
    char_cache[ci] = list
    return list
end

local function is_animal_name(name: string): boolean
    return string.match(name, "^a_c_") ~= nil or string.match(name, "^cr[abcfimr]_") ~= nil
end

-- Builds the model name -> readable name map (job: all 2,475 models, yields while parsing).
function H.build_labels()
    if label_map ~= nil then
        return
    end
    local map: { [string]: string } = {}
    for ci = 1, #D.CHAR_CATS do
        for _, e in ipairs(chars_of(ci)) do -- chars_of yields while it parses
            map[e[1]] = e[2]
        end
    end
    label_map = map
    if H.on_labels ~= nil then
        pcall(H.on_labels)
    end
end

-- Readable name of a model name (Model Changer data), or nil. In a job the map is built on first use; on the
-- main tick it is never built there (catalogue parse): nil until a background job has built it.
local function label_of(name: string?): string?
    if name == nil then
        return nil
    end
    if label_map == nil then
        if not L.can_wait() then
            L.run("Model names", H.build_labels)
            return nil
        end
        H.build_labels()
    end
    if label_map == nil then
        return nil
    end
    return (label_map :: { [string]: string })[string.lower(name :: string)]
end

-- Model name of a "0x..." hash: the catalogue's names hashed once (job: spread over ticks).
local hash_map: { [string]: string }? = nil
local function name_of_hash(hash: string?): string?
    if hash == nil then
        return nil
    end
    if hash == BODY_LUCIA then
        return NAME_LUCIA
    elseif hash == BODY_JASON then
        return NAME_JASON
    end
    if hash_map == nil then
        if not L.can_wait() then
            return nil
        end
        local map: { [string]: string } = {}
        local n = 0
        for ci = 1, #D.CHAR_CATS do
            for _, e in ipairs(chars_of(ci)) do
                local h = L.model_hash(e[1])
                if h ~= nil then
                    map[up(h)] = e[1]
                end
                n += 1
                if n % 200 == 0 then
                    L.wait(0)
                end
            end
        end
        hash_map = map
    end
    return (hash_map :: { [string]: string })[up(hash)]
end

----------------------------------------------------------------------------- peds around you

-- Peds near the player, nearest first (never the player). The game's own list (GET_PED_NEARBY_PEDS fills a
-- script array, read with vise.memory as VISE docs/re-deep/world-time-density-1.0.2.1.md section 6 describes),
-- and GET_CLOSEST_PED around the player when that list cannot be read. At most 32 candidates.
local function nearby_peds(radius: number, max: number, filter: ((string) -> boolean)?): { string }
    local me = L.ped()
    local mx, my, mz = L.coords(me)
    if me == nil or mx == nil then
        return {}
    end
    local found: { { h: string, d: number } } = {}
    local seen: { [string]: boolean } = {}
    local cap = math.max(max * 2, 32)
    local function accept(e: string)
        if #found >= cap or seen[e] or e == me or not L.handle_ok(e) then
            return
        end
        -- never the hidden, frozen story character this menu parked nor a model ped it made
        if e == morph.orig or morph.peds[e] then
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
                else
                    L.log_once("model_anim.nearby.layout", string.format("model_anim: unexpected nearby list layout (0x08=%d, 0x10=%d)", count, esize))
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

local function nearest_ped(radius: number, human_only: boolean?): string?
    local list = nearby_peds(radius, 1, function(p: string): boolean
        if is_dead(p) then
            return false
        end
        return human_only ~= true or is_human(p)
    end)
    return list[1]
end

----------------------------------------------------------------------------- other sections' peds

-- Bodyguards, clones and Spooner peds belong to the self / fun sections: L.shared.bodyguards(),
-- L.shared.clones(), L.shared.spooner_peds(), L.shared.spooner_selected(); else their L.track tags.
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
    return peds_from("bodyguards", { "fun.guard", "bodyguard", "bodyguards", "guard", "guards" })
end

local function clones(): { string }
    return peds_from("clones", { "self_clone", "clone", "clones" })
end

local function spooner_peds(): { string }
    return peds_from("spooner_peds", { "spooner", "spooner_ped", "spooner_peds", "fun_spooner" })
end

local function spooner_selected(): string?
    local fn = shared_fn("spooner_selected")
    if fn ~= nil then
        local ok, h = pcall(fn)
        if ok and type(h) == "string" and L.exists(h) and is_ped(h) then
            return h
        end
        return nil
    end
    local list = spooner_peds()
    return list[#list]
end

----------------------------------------------------------------------------- model swap

local function park(p: string)
    pcall(vise.native.call, "TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", p, false, false)
    pcall(vise.native.call, "PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", p, true)
    pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", p, true)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", p, true)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", p, false, false, false)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", p, false)
end

local function unpark(p: string)
    pcall(vise.native.call, "PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", p, false)
    pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", p, false)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", p, false)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", p, true, true, false)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_DYNAMIC", "h,b->", p, true)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HAS_GRAVITY", "h,b->", p, true)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", p, true)
end

-- Deletes a ped this menu made (never a story character).
local function delete_morph_ped(p: string)
    morph.peds[p] = nil
    if not L.exists(p) or is_story(p) or p == L.ped() then
        return
    end
    pcall(vise.native.call, "TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", p, false, false)
    pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", p, true)
    L.delete(p)
end

local function save_morph_state()
    if morph.orig ~= nil then
        local list = {}
        for h in pairs(morph.peds) do
            if L.exists(h) then
                table.insert(list, { h = h2hex(h), m = model_of(h) or "" })
            end
        end
        store_set("model_swap", {
            orig = h2hex(morph.orig :: string),
            om = model_of(morph.orig) or "",
            char = morph.orig_char,
            peds = list,
            soft = morph.soft,
            label = morph.label,
            name = morph.name,
        })
    else
        store_set("model_swap", nil)
    end
end

-- After a hot reload: take back the parked story character and the peds made before, only when you still are
-- one of the stored model peds (same handle, same model) and the parked ped is still that story character.
-- After a game restart the stored handles mean nothing: the record is dropped and nothing is touched.
function H.load_morph_state()
    if morph.restored then
        return
    end
    local me = L.ped()
    if me == nil then
        return
    end
    morph.restored = true
    local st = store_get("model_swap")
    if type(st) ~= "table" then
        return
    end
    local mine: { [string]: boolean } = {}
    local me_listed = false
    if type(st.peds) == "table" then
        for _, e in ipairs(st.peds) do
            local h = if type(e) == "table" then hex2h(e.h) else nil
            if h ~= nil and type(e.m) == "string" and e.m ~= "" and L.exists(h) and model_of(h) == e.m and not is_story(h) then
                mine[h] = true
                if h == me then
                    me_listed = true
                end
            end
        end
    end
    local orig = hex2h(st.orig)
    local ch = tonumber(st.char) or 0
    if me_listed and orig ~= nil and orig ~= me and L.exists(orig) and model_of(orig) == st.om and is_story(orig)
        and (ch == 0 or char_of(orig) == 0 or char_of(orig) == ch) then
        morph.orig = orig
        morph.orig_char = if ch ~= 0 then ch else char_of(orig)
        morph.peds = mine
        morph.soft = if st.soft == "lucia" or st.soft == "jason" then st.soft else nil
        morph.label = if type(st.label) == "string" then st.label else nil
        morph.name = if type(st.name) == "string" then st.name else nil
        L.log("model swap: parked " .. char_name(morph.orig_char) .. " taken over after a reload")
    else
        store_set("model_swap", nil)
        if orig ~= nil then
            L.log("model swap: stored swap is from another session or gone, dropped (nothing touched)")
        end
    end
end

local function seat_of(p: string, veh: string): number?
    for seat = -1, 7 do
        local ok, occ = pcall(vise.native.call, "VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", veh, seat)
        if ok and occ == p then
            return seat
        end
    end
    return nil
end

local function change_player(p: string): boolean
    local ok, done = pcall(vise.native.call, "PLAYER::_CHANGE_PLAYER_TO_PED", "i32,h,b,b,b->b", 0, p, true, false, false)
    return ok and done == true
end

-- Waits until the player's ped is `p`. Always lets at least one tick pass first (VISE Menu: clearing tasks or
-- moving a ped on the same tick as _CHANGE_PLAYER_TO_PED crashes on the next tick).
local function wait_player_is(p: string, ms: number): boolean
    L.wait(0)
    local waited = 0
    while waited <= ms do
        L.util.forget_ped()
        if L.ped() == p then
            return true
        end
        L.wait(50)
        waited += 50
    end
    L.util.forget_ped()
    return L.ped() == p
end

-- Weapons the ped carries (hashes from VISE's live weapon catalog).
function H.weapons_of(p: string): { number }
    local out = {}
    if type(vise.weapon) ~= "table" then
        return out
    end
    local ok, cat = pcall(vise.weapon.catalog)
    if not ok or type(cat) ~= "table" or type(cat.weapons) ~= "table" then
        return out
    end
    for i, w in ipairs(cat.weapons) do
        if i % 64 == 0 and L.can_wait() then
            L.wait(0)
        end
        if type(w) == "table" and type(w.hash) == "number" then
            local okh, has = pcall(vise.native.call, "WEAPON::HAS_PED_GOT_WEAPON", "h,u32,i32,b->b", p, w.hash, 0, false)
            if okh and has == true then
                table.insert(out, w.hash)
            end
        end
    end
    return out
end

function H.give_weapons(p: string, list: { number })
    for i, hash in ipairs(list) do
        pcall(vise.native.call, "VISE::_GIVE_ITEM_TO_PED", "h,u32,i32,i32->i32", p, hash, 1, 3)
        if i % 4 == 0 then
            L.wait(0)
        end
    end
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

function H.find_original(): string?
    if morph.orig ~= nil and L.exists(morph.orig) then
        return morph.orig
    end
    local cands = {}
    for _, ch in ipairs({ morph.orig_char, player_char(), JASON, LUCIA }) do
        if (ch == JASON or ch == LUCIA) and table.find(cands, ch) == nil then
            table.insert(cands, ch)
        end
    end
    local me = L.ped()
    for _, ch in ipairs(cands) do
        local p = story_ped(ch)
        if p == nil then
            -- parked by the game: ask for it again (Kerosene game.cpp restore, VISE trainer PERSCHAR_FORCE_SPAWN)
            local ok, pc = pcall(vise.native.call, "PERSCHAR::_QUERY_PERSCHAR_INDEX_FROM_HASH", "u32->h", ch)
            if ok and L.handle_ok(pc) then
                pcall(vise.native.call, "PERSCHAR::_FORCE_SPAWN_PERSCHAR", "h->h", pc)
                if L.can_wait() then
                    for _ = 1, 30 do
                        L.wait(100)
                        p = story_ped(ch)
                        if p ~= nil then
                            break
                        end
                    end
                end
            end
        end
        if p ~= nil and p ~= me then
            morph.orig_char = ch
            return p
        end
    end
    return nil
end

-- Back to Jason / Lucia. Job (with waits) or unload (no waits: `quick`).
local function back_to_character(quick: boolean?): (boolean, string)
    local me = L.ped()
    if me == nil then
        return false, "Not possible right now"
    end
    if (morph.orig == nil or morph.orig == me) and is_story(me) then
        if morph.orig == me then
            unpark(me :: string)
        end
        morph.orig = nil
        morph.soft = nil
        morph.name = nil
        save_morph_state()
        return true, "You are " .. char_name(char_of(me))
    end
    local orig = H.find_original()
    if orig == nil then
        if is_story(me) then
            return true, "You are " .. char_name(char_of(me))
        end
        return false, (if morph.orig_char == JASON then "Jason not found: change model from him" else "Lucia not found: change model from her")
    end
    local x, y, z = L.coords(me)
    local hd = L.heading(me) or 0
    local veh = L.vehicle(me)
    local seat = if veh ~= nil then seat_of(me, veh :: string) else nil
    unpark(orig)
    if x ~= nil then
        set_pos(orig, x :: number, y :: number, z :: number, hd)
    end
    if not change_player(orig) then
        if me ~= orig then
            park(orig)
        end
        return false, "The game refused it"
    end
    if veh ~= nil and seat ~= nil and L.exists(veh) then
        pcall(vise.native.call, "TASK::TASK_WARP_PED_INTO_VEHICLE", "h,h,i32->", orig, veh, seat)
    end
    pcall(vise.native.call, "PLAYER::SET_PLAYER_CONTROL", "i32,b,i32->", 0, true, 0)
    local settled = true
    if not quick and L.can_wait() then
        settled = wait_player_is(orig, 2000)
    end
    L.util.forget_ped()
    if settled and me ~= orig and (morph.peds[me] or not is_story(me)) then
        morph.peds[me] = true
        delete_morph_ped(me)
    end
    for h in pairs(morph.peds) do
        if h ~= orig and h ~= L.ped() then
            delete_morph_ped(h)
        end
    end
    local ch = morph.orig_char
    morph.orig = nil
    morph.orig_char = 0
    morph.soft = nil
    morph.name = nil
    save_morph_state()
    L.util.forget_ped()
    return true, "Back to " .. char_name(ch)
end

----------------------------------------------------------------------------- favourites / last models

local favs_cache: { string }? = nil
H.FAV_MAX = 50

local function model_favs(): { string }
    if favs_cache ~= nil then
        return favs_cache :: { string }
    end
    local out = {}
    local f = store_get("model_favs")
    if type(f) == "table" then
        for _, v in ipairs(f) do
            if type(v) == "string" then
                table.insert(out, v)
            end
        end
    end
    favs_cache = out
    return out
end

function H.is_fav(name: string): boolean
    return table.find(model_favs(), name) ~= nil
end

local function add_fav(name: string): string
    local favs = model_favs()
    if table.find(favs, name) ~= nil then
        return "Added to Model Changer: Favorites"
    end
    if #favs >= H.FAV_MAX then
        return "Favorites are full"
    end
    table.insert(favs, name)
    favs_cache = favs
    store_set("model_favs", favs)
    return "Added to Model Changer: Favorites"
end

local function toggle_fav(name: string)
    local favs = model_favs()
    local i = table.find(favs, name)
    if i ~= nil then
        table.remove(favs, i)
        favs_cache = favs
        store_set("model_favs", favs)
        L.menu_notice("Removed from Favorites")
    else
        L.menu_notice(add_fav(name))
    end
end

local function last_models(): { any }
    local out = {}
    local st = store_get("model_last")
    if type(st) == "table" then
        for _, e in ipairs(st) do
            if type(e) == "table" and type(e.m) == "string" then
                table.insert(out, { m = e.m, l = if type(e.l) == "string" then e.l else e.m })
            end
        end
    end
    return out
end

function H.note_last(name: string, label: string)
    local list = last_models()
    for i = #list, 1, -1 do
        if list[i].m == name then
            table.remove(list, i)
        end
    end
    table.insert(list, 1, { m = name, l = label })
    while #list > 10 do
        table.remove(list)
    end
    store_set("model_last", list)
end

----------------------------------------------------------------------------- model change

-- Turns the player into `model` (name or "0x..." hash). Job only. opts: { label?, soft? }
local function change_model(model: string, opts: any?): (boolean, string)
    local o = opts or {}
    local hash = L.model_hash(model)
    if hash == nil then
        return false, "model not in the game's model map"
    end
    hash = up(hash)
    local label = o.label or label_of(model) or model
    local okv, valid = pcall(vise.native.call, "STREAMING::IS_MODEL_VALID", "u64->b", hash)
    if okv and valid == false then
        return false, "model not in the game's model map"
    end
    local okp, isped = pcall(vise.native.call, "STREAMING::IS_MODEL_A_PED", "u64->b", hash)
    if okp and isped == false then
        return false, "not a ped model"
    end
    local me = L.ped()
    if me == nil then
        return false, "Not possible right now"
    end
    -- never while dead, behind a loading screen or during a character switch (Kerosene npcSwitchBlocked)
    local okf, faded = pcall(vise.native.call, "CAMERA::IS_SCREEN_FADED_OUT", "->b")
    local oks, switching = pcall(vise.native.call, "STREAMING::IS_PLAYER_SWITCH_IN_PROGRESS", "->b")
    if is_dead(me :: string) or (okf and faded == true) or (oks and switching == true) then
        return false, "Not possible right now"
    end
    -- a story body: going back is the way to the character itself
    if (hash == BODY_LUCIA or hash == BODY_JASON) and morph.orig ~= nil then
        local orig_model = model_of(morph.orig)
        if orig_model == hash then
            return back_to_character()
        end
    end
    if model_of(me) == hash then
        return true, "Already " .. label
    end
    local ok_m, why = L.request_model(hash, 8000)
    if not ok_m then
        return false, tostring(why)
    end
    local keep = rows.keep_weapons ~= nil and rows.keep_weapons.value == true
    local weapons = if keep then H.weapons_of(me) else {}
    me = L.ped() or me
    local veh = L.vehicle(me)
    local x, y, z = L.front(if veh ~= nil then 3.0 else 1.5, me, 0.0)
    local hd = L.heading(me) or 0
    if x == nil then
        L.release_model(hash)
        return false, "Not possible right now"
    end
    local exclude: { [string]: boolean } = {}
    for h in pairs(morph.peds) do
        exclude[h] = true
    end
    local new, err = spawn_ped(hash, x :: number, y :: number, z :: number, hd, exclude)
    if new == nil then
        L.release_model(hash)
        return false, tostring(err)
    end
    pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", new, true)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", new, false, false, false)
    pcall(vise.native.call, "TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", new, false, false)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", new, true, true)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", new, true) -- created peds arrive hidden
    L.util.forget_ped()
    me = L.ped() or me
    local px, py, pz = L.coords(me)
    hd = L.heading(me) or hd
    veh = L.vehicle(me)
    local seat = if veh ~= nil then seat_of(me, veh :: string) else nil
    local remembered = false
    if morph.orig == nil and not morph.peds[me] and is_story(me) then
        morph.orig = me
        morph.orig_char = char_of(me)
        if morph.orig_char == 0 then
            morph.orig_char = player_char()
        end
        remembered = true
    end
    if not change_player(new) then
        L.delete(new)
        L.release_model(hash)
        if remembered then
            morph.orig = nil
            morph.orig_char = 0
        end
        return false, "The game refused it"
    end
    morph.peds[new] = true
    if not wait_player_is(new, 4000) then
        -- control never reached the new ped: nothing is parked (that would leave you frozen and hidden)
        L.log("model swap: control did not settle on " .. label .. ", undone")
        L.util.forget_ped()
        if L.ped() ~= new then
            morph.peds[new] = nil
            L.delete(new)
            if remembered then
                morph.orig = nil
                morph.orig_char = 0
            end
        end
        L.release_model(hash)
        save_morph_state()
        return false, "Not possible right now"
    end
    if me ~= new then
        if me == morph.orig then
            park(me)
        elseif morph.peds[me] then
            delete_morph_ped(me)
        end
    end
    if veh ~= nil and seat ~= nil and L.exists(veh) then
        pcall(vise.native.call, "TASK::TASK_WARP_PED_INTO_VEHICLE", "h,h,i32->", new, veh, seat)
    elseif px ~= nil then
        set_pos(new, px :: number, py :: number, pz :: number, hd)
    end
    pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", new, false)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", new, true, true, false)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_DYNAMIC", "h,b->", new, true)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HAS_GRAVITY", "h,b->", new, true)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", new, true)
    pcall(vise.native.call, "PLAYER::SET_PLAYER_CONTROL", "i32,b,i32->", 0, true, 0)
    if #weapons > 0 then
        H.give_weapons(new, weapons)
    end
    morph.soft = o.soft
    morph.label = label
    morph.name = model
    save_morph_state()
    H.note_last(model, label)
    L.wait(500)
    L.release_model(hash)
    L.log("model swap: now " .. label .. " (" .. hash .. ")")
    return true, "Now " .. label
end

-- Runs a model change (rows call it from their job, soft swap from its tick).
local function change_model_job(model: string, opts: any?)
    if morph.busy then
        notify("busy, try again")
        return
    end
    local sh = L.shared
    if type(sh) == "table" and type(sh.possessing) == "function" and sh.possessing() then
        notify("Leave the possessed ped first (Self Menu > Possess)")
        return
    end
    morph.busy = true
    local ok, done, msg = pcall(change_model, model, opts)
    morph.busy = false
    if not ok then
        L.log("model swap failed: " .. L.err_text(done))
        notify("Not possible right now")
        return
    end
    notify(msg)
end

local function back_job()
    if morph.busy then
        notify("busy, try again")
        return
    end
    morph.busy = true
    local ok, done, msg = pcall(back_to_character)
    morph.busy = false
    if not ok then
        L.log("back to my character failed: " .. L.err_text(done))
        notify("Not possible right now")
        return
    end
    notify(msg)
end

-- Every 2 s: keep the parked story character next to you (so the game never streams it out) and notice when
-- the game moved you to a story character itself (a switch, a mission start).
function H.morph_tick()
    if morph.orig == nil or morph.busy then
        morph.dead_since = 0
        return
    end
    local t = now()
    -- the model you play died: the story's death / respawn flow expects Jason or Lucia, so after 2.5 s the
    -- story character is given back (Kerosene game.cpp transformTick does the same)
    if t >= morph.dead_check then
        morph.dead_check = t + 0.5
        local cur = L.ped()
        if cur ~= nil and morph.peds[cur :: string] and is_dead(cur :: string) then
            if morph.dead_since == 0 then
                morph.dead_since = t
            elseif t - morph.dead_since > 2.5 and not L.job_running("Back to my character") then
                morph.dead_since = 0
                L.log("model swap: the model died, back to the story character")
                L.run("Back to my character", back_job)
            end
        else
            morph.dead_since = 0
        end
    end
    if t < morph.last_follow then
        return
    end
    morph.last_follow = t + 2
    local me = L.ped()
    if me == nil then
        return
    end
    local orig = morph.orig :: string
    if not L.exists(orig) then
        return
    end
    if me == orig then
        unpark(orig)
        morph.orig = nil
        morph.soft = nil
        morph.name = nil
        save_morph_state()
        return
    end
    if not morph.peds[me] and is_story(me) then
        unpark(orig)
        if morph.orig_char ~= 0 and story_ped(morph.orig_char) == me then
            L.release(orig)
        end
        for h in pairs(morph.peds) do
            delete_morph_ped(h)
        end
        L.log("model swap: the game switched to " .. char_name(char_of(me)) .. ", model dropped")
        morph.orig = nil
        morph.orig_char = 0
        morph.soft = nil
        morph.name = nil
        save_morph_state()
        return
    end
    local x, y, z = L.coords(me)
    if x ~= nil and distance_to(orig) > 30 then
        set_pos(orig, x :: number, y :: number, (z :: number) - 0.5, nil)
    end
end

local function current_model_name(p: string?): string?
    local me = p or L.ped()
    if me == nil then
        return nil
    end
    if morph.name ~= nil and me == L.ped() and morph.orig ~= nil then
        local h = L.model_hash(morph.name :: string)
        if h ~= nil and up(h) == model_of(me) then
            return morph.name
        end
    end
    local m = model_of(me)
    if m == BODY_LUCIA then
        return NAME_LUCIA
    elseif m == BODY_JASON then
        return NAME_JASON
    end
    return nil
end

local function current_model_label(): string
    local me = L.ped()
    if me ~= nil and morph.orig == nil and is_story(me) then
        return char_name(char_of(me))
    end
    if morph.label ~= nil then
        return morph.label :: string
    end
    return model_of(me) or "?"
end

----------------------------------------------------------------------------- outfit collections (shared)

function H.as_i32(c: number): number
    if c >= 2147483648 then
        return c - 4294967296
    end
    return c
end

function H.coll_ok(c: any): boolean
    return type(c) == "number" and c ~= 0 and (c % 65536) ~= 65535
end

local function coll_new(): number?
    local ok, c = pcall(vise.native.call, "MISC::_REQUEST_OUTFIT_COLLECTION", "->u32")
    if ok and H.coll_ok(c) then
        return H.as_i32(c)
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

-- Every item of a collection, each as "0x<variant><item>" (the form the insert takes back).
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

function H.item_low(item: string): number
    return tonumber(string.sub(item, -8), 16) or 0
end

local function coll_remove_item(c: number, item: string): boolean
    local ok, done = pcall(vise.native.call, "MISC::_REMOVE_OUTFIT_COLLECTION_ITEM", "i32,u32->b", c, H.item_low(item))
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

-- Items of `items` that carry one of `tags` (found on a scratch collection).
local function items_with_tags(items: { string }, tags: { string }): { [string]: boolean }
    local out: { [string]: boolean } = {}
    local c = coll_new()
    if c == nil then
        return out
    end
    for _, it in ipairs(items) do
        coll_insert(c :: number, it)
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

-- Puts a model's ready outfit on a ped (job only): VISE::_REQUEST_MODEL_OUTFIT, then the request itself.
local function apply_model_outfit(p: string, model: string, outfit: number): (boolean, string?)
    local ok, req = pcall(vise.native.call, "VISE::_REQUEST_MODEL_OUTFIT", "u64,u32->h", model, outfit)
    if not ok or type(req) ~= "string" or string.sub(req, 1, 12) == H.ZERO12 then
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

local function equipped_outfit(p: string): number
    local ok, o = pcall(vise.native.call, "PED::_GET_EQUIPPED_OUTFIT_FOR_PED", "h->u32", p)
    if ok and type(o) == "number" then
        return o
    end
    return 0
end

-- Keeps the ped's look once ("Reset my outfit" puts it back). At most 3 peds; the oldest is released.
local function remember_look(p: string?): boolean
    local ped = p or L.ped()
    if ped == nil or not L.exists(ped) then
        return false
    end
    if looks[ped :: string] ~= nil then
        return true
    end
    local c = coll_copy(ped :: string)
    if c == nil then
        return false
    end
    looks[ped :: string] = c :: number
    table.insert(looks_order, ped :: string)
    while #looks_order > 3 do
        local old = table.remove(looks_order, 1)
        if old ~= nil then
            coll_release(looks[old])
            looks[old] = nil
        end
    end
    return true
end

local function reset_outfit(p: string?): (boolean, string)
    local ped = p or L.ped()
    if ped == nil then
        return false, "Not possible right now"
    end
    local c = looks[ped :: string]
    if c == nil or not L.exists(ped) then
        return false, "Nothing to reset"
    end
    local ok, msg = apply_coll(ped :: string, c :: number, true)
    if not ok then
        return false, msg or "Not possible right now"
    end
    skin.orig[ped :: string] = nil
    if rows.skin ~= nil and rows.skin_own and ped == L.ped() then
        rows.skin.quiet = true
        L.set(rows.skin, 0)
        rows.skin.quiet = false
    end
    return true, "Outfit reset"
end

-- Apply component(s): see docs/sections_v07/model_anim.md (L.shared.model_anim.apply_items). Job only.
local function apply_items(p: string?, add: { string }?, remove_tags: { string }?): (boolean, string?)
    local ped = p or L.ped()
    if ped == nil or not L.exists(ped) then
        return false, "Not possible right now"
    end
    remember_look(ped)
    local c = coll_copy(ped :: string)
    if c == nil then
        return false, "Not possible right now"
    end
    if remove_tags ~= nil and #remove_tags > 0 then
        local before = coll_items(c :: number)
        local keep = items_with_tags(before, H.BODY_TAGS)
        for _, tag in ipairs(remove_tags) do
            coll_remove_tag(c :: number, tag)
        end
        local now_in: { [string]: boolean } = {}
        for _, it in ipairs(coll_items(c :: number)) do
            now_in[it] = true
        end
        for it in pairs(keep) do
            if not now_in[it] then
                coll_insert(c :: number, it)
            end
        end
    end
    local refused = 0
    for _, it in ipairs(add or {}) do
        if not coll_insert(c :: number, up(it)) then
            refused += 1
        end
    end
    if add ~= nil and #add > 0 and refused == #add then
        coll_release(c)
        return false, "The game refused it"
    end
    return apply_coll(ped :: string, c :: number)
end

----------------------------------------------------------------------------- skin tone

function H.skin_item(i: number): string?
    local n = 0
    for h in string.gmatch(D.SKIN_TONES, "%x+") do
        n += 1
        if n == i then
            return "0x00000000" .. string.upper(h)
        end
    end
    return nil
end

-- Skin tone 0 = Original, 1..131 = the v0.7 table. Replaces the skin item of what the player wears (job).
function H.apply_skin(v: number)
    local p = L.ped()
    if p == nil then
        return
    end
    remember_look(p)
    local c = coll_copy(p :: string)
    if c == nil then
        notify("Not possible right now")
        return
    end
    local items = coll_items(c :: number)
    local cur = items_with_tags(items, { "skin" })
    local orig = skin.orig[p :: string]
    if orig == nil then
        orig = {}
        for it in pairs(cur) do
            table.insert(orig, it)
        end
        skin.orig[p :: string] = orig
    end
    for it in pairs(cur) do
        coll_remove_item(c :: number, it)
    end
    local ok = true
    if v <= 0 then
        for _, it in ipairs(orig :: { string }) do
            coll_insert(c :: number, it)
        end
    else
        local item = H.skin_item(v)
        ok = item ~= nil and coll_insert(c :: number, item :: string)
        if not ok then
            for it in pairs(cur) do
                coll_insert(c :: number, it)
            end
        end
    end
    if not ok then
        coll_release(c)
        L.menu_notice("The game refused this skin tone")
        return
    end
    local done, msg = apply_coll(p :: string, c :: number)
    if not done then
        L.menu_notice(msg or "Not possible right now")
    end
end

----------------------------------------------------------------------------- body shape (vise.anim.pose)

local function pose_api(): any
    local a = if type(vise.anim) == "table" then vise.anim.pose else nil
    if type(a) == "table" and type(a.set) == "function" and type(a.clear) == "function" then
        return a
    end
    return nil
end

local function pose_ok(): boolean
    local t = now()
    if t >= body.pose_check then
        body.pose_check = t + 5
        local a = pose_api()
        local ok, yes = false, false
        if a ~= nil and type(a.is_available) == "function" then
            ok, yes = pcall(a.is_available)
        end
        body.pose_ok = ok and yes == true
    end
    return body.pose_ok
end

-- Whose body values apply: Jason's / Lucia's own, or "other" for any model the player became.
function H.body_who(): string
    local p = L.ped()
    local ch = char_of(p)
    if ch == 0 and morph.orig == nil and is_story(p) then
        ch = player_char()
    end
    return char_key(ch) or "other"
end

local function fine_val(key: string): number
    return body.vals[key] or 0
end

-- Per bone scale from every control that drives it (Body fat / Body muscle add to fat / muscle controls).
function H.body_scales(): ({ [string]: number }, boolean)
    local scales: { [string]: number } = {}
    local any = false
    local bf, bm = fine_val("body_fat"), fine_val("body_muscle")
    for _, c in ipairs(FINE) do
        if c.bones ~= nil then
            local v = fine_val(c.key)
            if c.kind == 1 then
                v += bf
            elseif c.kind == 2 then
                v += bm
            end
            if v ~= 0 then
                any = true
                for _, b in ipairs(c.bones) do
                    scales[b] = (scales[b] or 1) + v / 100 * c.w
                end
            end
        end
    end
    for b, s in pairs(scales) do
        scales[b] = math.clamp(s, 0.6, 1.8)
    end
    return scales, any
end

-- vise.anim.pose takes the ped as a u64 number or "0x..." hex string, not the 16-byte native handle
-- (plugin.cpp read_pose_ped -> read_exact_u64; a raw handle raises "ped must be a non-zero integer").
-- Same conversion as VISE's scripts/lib/anim_graph.luau pose_handle: the low 64 bits of the handle.
local function pose_ped(h: string): string?
    if type(h) ~= "string" or #h ~= 16 then
        return nil
    end
    local b = buffer.fromstring(h)
    local lo, hi = buffer.readu32(b, 0), buffer.readu32(b, 4)
    if lo == 0 and hi == 0 then
        return nil
    end
    return string.format("0x%08x%08x", hi, lo)
end

local function body_clear(p: string?)
    local a = pose_api()
    local id = if p ~= nil then pose_ped(p) else nil
    if a ~= nil and id ~= nil then
        pcall(a.clear, id)
    end
    body.applied_any = false
end

function H.body_apply()
    local p = L.ped()
    if p == nil then
        return
    end
    if body.applied_ped ~= p then
        if body.applied_any and body.applied_ped ~= nil and L.exists(body.applied_ped) then
            body_clear(body.applied_ped)
        end
        body.applied_any = false
    end
    body.applied_ped = p
    local a = pose_api()
    if a == nil or not pose_ok() then
        return
    end
    local id = pose_ped(p)
    if id == nil then
        return
    end
    local scales, any = H.body_scales()
    if body.applied_any then
        pcall(a.clear, id)
        body.applied_any = false
    end
    if not any then
        return
    end
    for bone, s in pairs(scales) do
        if math.abs(s - 1) > 0.001 then
            local ok, done = pcall(a.set, id, bone, { scale = s, weight = 1 })
            if ok and done ~= false then
                body.applied_any = true
            end
        end
    end
end

local function body_save()
    local who = body.who
    if who == "" then
        return
    end
    local t: { [string]: number } = {}
    for k, v in pairs(body.vals) do
        if v ~= 0 then
            t[k] = v
        end
    end
    body.all[who] = t
    local out: { [string]: any } = {}
    for w, vals in pairs(body.all) do
        if next(vals) ~= nil then
            out[w] = vals
        end
    end
    store_set("body_shape", if next(out) ~= nil then out else nil)
    body.dirty = false
end

-- Loads the values of whoever the player is now into the rows (on a character change).
function H.body_load(who: string)
    if not body.loaded then
        body.loaded = true
        local st = store_get("body_shape")
        if type(st) == "table" then
            for w, vals in pairs(st) do
                if type(w) == "string" and type(vals) == "table" then
                    local t: { [string]: number } = {}
                    for k, v in pairs(vals) do
                        if type(k) == "string" and type(v) == "number" and (FINE_BY_KEY[k] ~= nil or k == "body_fat" or k == "body_muscle") then
                            t[k] = v
                        end
                    end
                    body.all[w] = t
                end
            end
        end
    end
    if body.dirty then
        body_save()
    end
    body.who = who
    body.vals = table.clone(body.all[who] or {})
    body.loading = true
    for key, r in pairs(fine_rows) do
        L.set(r, body.vals[key] or 0)
    end
    body.loading = false
    body.apply_at = now()
end

local function body_changed(key: string, v: number)
    if body.loading then
        return
    end
    body.vals[key] = v
    body.dirty = true
    body.save_at = now() + 5
    body.apply_at = now() + 0.15
end

function H.body_tick()
    local t = now()
    local p = L.ped()
    if p == nil then
        return
    end
    if body.seen_ped ~= p then
        body.seen_ped = p
        local who = H.body_who()
        if who ~= body.who then
            H.body_load(who)
        else
            body.apply_at = t
        end
    end
    if body.apply_at >= 0 and t >= body.apply_at then
        body.apply_at = -1
        H.body_apply()
    end
    if body.dirty and t >= body.save_at then
        body_save()
    end
end

----------------------------------------------------------------------------- animations

-- Splits a catalogue name ("dict@...@clip") into a dictionary that exists on PC and its clip (job: the
-- dictionary check is VISE's, no wait). Tries the last three "@" splits. Found splits are cached (at most 256).
function H.resolve_full(full: string): (string?, string?)
    local c = resolve_cache[full]
    if c ~= nil then
        return c[1], c[2]
    end
    local parts = string.split(full, "@")
    local found: any = false
    if type(vise.anim) == "table" and type(vise.anim.dict_exists) == "function" then
        for k = 1, math.min(3, #parts - 1) do
            local dict = table.concat(parts, "@", 1, #parts - k)
            local clip = table.concat(parts, "@", #parts - k + 1, #parts)
            local ok, yes = pcall(vise.anim.dict_exists, dict)
            if ok and yes == true then
                found = { dict, clip }
                break
            end
        end
    end
    if found == false then
        -- not cached: vise.anim.dict_exists also answers false while the game's anim natives are not ready
        return nil, nil
    end
    if resolve_n >= 256 then
        table.clear(resolve_cache)
        resolve_n = 0
    end
    resolve_cache[full] = found
    resolve_n += 1
    return found[1], found[2]
end

-- Peds other sections own (bodyguards, clones, Spooner peds): the crowd choices leave them alone, so
-- their sections' reaction settings are never overwritten.
local function others_set(): { [string]: boolean }
    local s: { [string]: boolean } = {}
    for _, list in ipairs({ bodyguards(), clones(), spooner_peds() }) do
        for _, h in ipairs(list) do
            s[h] = true
        end
    end
    return s
end

-- Who plays: one of the "Play on" choices (index into PLAY_ON).
local function targets_of(kind: number): { string }
    local me = L.ped()
    if kind == 1 then
        return if me ~= nil then { me :: string } else {}
    elseif kind == 2 then
        local others = others_set()
        local list = nearby_peds(30, 1, function(p: string): boolean
            return not others[p] and not is_dead(p)
        end)
        return if list[1] ~= nil then { list[1] } else {}
    elseif kind == 3 then
        local r = if rows.radius ~= nil then rows.radius.value else 15
        local others = others_set()
        return nearby_peds(r, 32, function(p: string): boolean
            if others[p] or is_dead(p) then
                return false
            end
            local ok, foot = pcall(vise.native.call, "PED::IS_PED_ON_FOOT", "h->b", p)
            return ok and foot == true
        end)
    elseif kind == 4 then
        local g = bodyguards()
        local n = if rows.guard ~= nil then rows.guard.value else 0
        if n > 0 then
            return if g[n] ~= nil then { g[n] } else {}
        end
        return g
    elseif kind == 5 then
        return clones()
    elseif kind == 6 then
        local p = spooner_selected()
        return if p ~= nil then { p :: string } else {}
    elseif kind == 7 then
        return spooner_peds()
    end
    return {}
end

local function no_targets_text(kind: number): string
    if kind == 4 then
        return "No bodyguards"
    elseif kind == 5 then
        return "No clones"
    elseif kind == 6 or kind == 7 then
        return "No Spooner peds"
    end
    return "Nobody nearby"
end

local function sync_partner(kind: number): string?
    if kind == 2 then
        return L.ped()
    elseif kind == 3 then
        return nearest_ped(30, true)
    elseif kind == 4 then
        return bodyguards()[1]
    elseif kind == 5 then
        return spooner_selected()
    end
    return nil
end

function H.who_name(p: string): string
    if p == L.ped() then
        return "Me"
    end
    local g = table.find(bodyguards(), p)
    if g ~= nil then
        return "Guard " .. tostring(g)
    end
    if p == spooner_selected() then
        return "Spooner ped"
    end
    return "Ped"
end

-- Crowd peds playing a looped animation: their reactions are blocked until it is stopped.
local crowd_held: { [string]: boolean } = {}
local crowd_held_n = 0

local function give_reactions(h: string)
    if crowd_held[h] ~= nil then
        crowd_held[h] = nil
        crowd_held_n = math.max(0, crowd_held_n - 1)
    end
    if L.exists(h) then
        pcall(vise.native.call, "PED::SET_PED_KEEP_TASK", "h,b->", h, false)
        pcall(vise.native.call, "PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", h, false)
    end
end

-- Gets a ped ready to play (peds in a crowd stop what they do first; their reactions are blocked while they
-- play and given back afterwards). Peds of other sections keep the reaction settings their section gave them.
local function prepare(p: string, me: string?, crowd: boolean?, loop: boolean)
    if p == me then
        pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", p, true)
        return
    end
    pcall(vise.native.call, "TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", p, false, false)
    if crowd ~= true then
        return
    end
    pcall(vise.native.call, "PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", p, true)
    pcall(vise.native.call, "PED::SET_PED_KEEP_TASK", "h,b->", p, true)
    if not loop then
        if crowd_held[p] ~= nil then -- a one-off replaces its looped animation: timed hand-back now
            crowd_held[p] = nil
            crowd_held_n = math.max(0, crowd_held_n - 1)
        end
        if #react_back < 128 then
            table.insert(react_back, { h = p, at = now() + 13 })
        else
            give_reactions(p) -- queue full: no blocking we could not undo
        end
    elseif crowd_held[p] == nil then
        -- a looped crowd animation: reactions come back when it is stopped (or on unload)
        if crowd_held_n >= 128 then
            for h in pairs(crowd_held) do
                give_reactions(h)
                break
            end
        end
        crowd_held[p] = true
        crowd_held_n += 1
    end
end

-- Gives crowd peds their reactions back (at most 4 a tick).
function H.reactions_tick()
    local t = now()
    local n = 0
    while #react_back > 0 and n < 4 and react_back[1].at <= t do
        local e = table.remove(react_back, 1)
        n += 1
        if crowd_held[e.h] == nil then -- a looped animation started on it since: keep it held
            give_reactions(e.h)
        end
    end
end

function H.blend_s(): number
    local i = if rows.blend ~= nil then rows.blend.value else 1
    return H.BLEND_S[i] or 0.1
end

-- anim (resolved): { kind = "scen", name, hash? } or { kind = "clip", dict, clip, facial }
local function play_one(p: string, anim: any, me: string?, crowd: boolean?, loop: boolean): boolean
    if anim.kind == "scen" then
        prepare(p, me, crowd, loop)
        local hd = L.heading(p) or 0
        local enter = (if rows.blend ~= nil then rows.blend.value else 1) > 1
        local sh = if type(anim.hash) == "number" then anim.hash else vise.joaat(anim.name)
        local ok = pcall(vise.native.call, "TASK::TASK_START_SCENARIO_IN_PLACE_HASH", "h,u32,i32,b,u32,f32,b->", p, sh, if loop then -1 else 12000, enter, 0, hd, false)
        return ok
    end
    if type(vise.anim) ~= "table" then
        return false
    end
    if not anim.facial then
        prepare(p, me, crowd, loop)
    end
    local b = H.blend_s()
    local ok, res = pcall(vise.anim.play, p, anim.dict, anim.clip, {
        loop = loop,
        blend_in = b,
        blend_out = b,
        secondary = anim.facial == true,
        auto_request = true,
        timeout = 5,
    })
    return ok and type(res) == "table" and res.status ~= "unavailable"
end

local function stop_entry(e: any)
    if crowd_held[e.h] ~= nil then
        give_reactions(e.h)
    end
    if not L.exists(e.h) then
        return
    end
    if e.anim.kind == "clip" then
        if type(vise.anim) == "table" then
            pcall(vise.anim.stop, e.h, e.anim.dict, e.anim.clip)
        end
    else
        pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", e.h, true)
    end
end

function H.prune_playing()
    local t = now()
    for i = #playing, 1, -1 do
        local e = playing[i]
        local gone = not L.exists(e.h) or (not e.loop and t > e.ends)
        if not gone and e.anim.kind == "clip" and not e.loop and t > e.at + 2 and type(vise.anim) == "table" and type(vise.anim.is_playing) == "function" then
            local ok, yes = pcall(vise.anim.is_playing, e.h, e.anim.dict, e.anim.clip)
            gone = ok and yes == false
        end
        if gone then
            table.remove(playing, i)
        end
    end
end

local function note_playing(p: string, anim: any, label: string, loop: boolean)
    for i = #playing, 1, -1 do
        if playing[i].h == p and not playing[i].anim.facial and not anim.facial then
            table.remove(playing, i)
        end
    end
    if #playing >= 64 then
        table.remove(playing, 1)
    end
    table.insert(playing, { h = p, label = label, who = H.who_name(p), anim = anim, loop = loop, at = now(), ends = now() + 15 })
end

local function stop_all_playing(except: { [string]: boolean }?)
    for i = #playing, 1, -1 do
        local e = playing[i]
        if except == nil or not except[e.h] then
            stop_entry(e)
            table.remove(playing, i)
        end
    end
end

local function stand_facing(partner: string, me: string)
    local x, y, z = L.front(1.0, me, 0.0)
    local hd = L.heading(me)
    if x ~= nil and hd ~= nil then
        set_pos(partner, x :: number, y :: number, z :: number, (hd :: number) + math.pi)
    end
end

-- Animation dictionaries this menu streamed, oldest first. Browsing thousands of catalogue clips would keep every
-- dictionary requested until the menu unloads, so past 12 the oldest one no listed animation uses is released.
local dict_lru: { string } = {}

function H.dict_in_use(d: string): boolean
    for _, e in ipairs(playing) do
        if e.anim.kind == "clip" and e.anim.dict == d then
            return true
        end
    end
    return false
end

function H.note_dict(d: string)
    local i = table.find(dict_lru, d)
    if i ~= nil then
        table.remove(dict_lru, i)
    end
    table.insert(dict_lru, d)
    local k = 1
    while #dict_lru > 12 and k < #dict_lru do -- never the newest
        local old = dict_lru[k]
        if H.dict_in_use(old) and #dict_lru <= 64 then
            k += 1
        else
            table.remove(dict_lru, k)
            L.release_anim(old)
        end
    end
end

-- A catalogue / quick / typed animation as the PC plays it: { kind = "clip" | "scen" } (job), or nil + why.
local function resolve_anim(anim: any): (any, string?)
    if anim.kind ~= "full" then
        return anim, nil
    end
    if string.find(anim.full, "~", 1, true) then
        return nil, "Name cut short in the catalogue: not playable on PC"
    end
    local dict, clip = H.resolve_full(anim.full)
    if dict ~= nil then
        return { kind = "clip", dict = dict, clip = clip, facial = anim.facial }, nil
    end
    if type(anim.fb) == "string" and anim.fb ~= "" then
        return { kind = "scen", name = anim.fb }, nil
    end
    return nil, "Animation not found on PC"
end

-- Plays an animation on the "Play on" targets (job). With Sync on, the first pick waits for the partner's.
-- ov: { target = Play on index, loop = bool } (Favorites remember both).
local function play_anim(anim_in: any, label: string, ov: any?)
    local anim, why = resolve_anim(anim_in)
    if anim == nil then
        notify(why or "Animation not found on PC")
        return
    end
    if anim.kind == "clip" then
        local okd, why2 = L.request_anim(anim.dict, 5000)
        if not okd then
            notify(tostring(why2))
            return
        end
        H.note_dict(anim.dict)
    end
    local loop = if ov ~= nil and ov.loop ~= nil then ov.loop == true else (rows.loop ~= nil and rows.loop.value == true)
    local sync = if rows.sync ~= nil then rows.sync.value else 1
    if ov == nil and sync > 1 and anim_state.pending == nil then
        anim_state.pending = { anim = anim, label = label }
        notify("Sync: now pick the partner's animation")
        return
    end
    local mine = anim
    local partner_anim: any = nil
    if ov == nil and anim_state.pending ~= nil then
        mine = anim_state.pending.anim
        partner_anim = anim
        anim_state.pending = nil
    end
    local kind = if ov ~= nil and type(ov.target) == "number" then ov.target else (if rows.play_on ~= nil then rows.play_on.value else 1)
    local targets = targets_of(kind)
    if #targets == 0 then
        notify(no_targets_text(kind))
        return
    end
    local me = L.ped()
    local partner: string? = nil
    if partner_anim ~= nil then
        partner = sync_partner(sync)
        if partner == nil then
            notify("Your partner is not around")
            return
        end
        if partner ~= me and me ~= nil then
            stand_facing(partner :: string, targets[1])
        end
    end
    if rows.keep_earlier ~= nil and rows.keep_earlier.value ~= true and not mine.facial then
        local except: { [string]: boolean } = {}
        for _, p in ipairs(targets) do
            except[p] = true
        end
        stop_all_playing(except)
    end
    local n = 0
    local crowd = kind == 2 or kind == 3
    for _, p in ipairs(targets) do
        if p ~= partner and play_one(p, mine, me, crowd, loop) then
            n += 1
            note_playing(p, mine, label, loop)
        end
    end
    if partner ~= nil then
        if play_one(partner :: string, partner_anim, me, sync == 3, loop) then
            n += 1
            note_playing(partner :: string, partner_anim, label, loop)
        end
    end
    anim_state.last = label
    if n == 0 then
        notify("The game refused it")
    elseif #targets > 1 then
        L.menu_notice(string.format("%s: %d peds", label, n))
    end
end

function H.play_paired(entry: any)
    local me = L.ped()
    if me == nil then
        notify("Not possible right now")
        return
    end
    local kind = if rows.sync ~= nil then rows.sync.value else 1
    local partner: string? = if kind > 1 then sync_partner(kind) else nil
    if partner == me then
        partner = nil
    end
    if partner == nil then
        partner = partner_ped()
        if partner ~= nil and distance_to(partner :: string) > 10 then
            partner = nil
        end
    end
    if partner == nil then
        partner = nearest_ped(10, true)
    end
    if partner == nil then
        notify("Your partner is not around")
        return
    end
    local loop = rows.loop ~= nil and rows.loop.value == true
    stand_facing(partner :: string, me :: string)
    local a1 = { kind = "scen", name = entry[2] }
    local a2 = { kind = "scen", name = entry[3] }
    local a = play_one(me :: string, a1, me, false, loop)
    local b = play_one(partner :: string, a2, me, true, loop)
    if a then
        note_playing(me :: string, a1, entry[1], loop)
    end
    if b then
        note_playing(partner :: string, a2, entry[1], loop)
    end
    anim_state.last = entry[1]
    if not a and not b then
        notify("The game refused it")
    end
end

local function stop_anims()
    local kind = if rows.play_on ~= nil then rows.play_on.value else 1
    local me = L.ped()
    anim_state.pending = nil
    local n = 0
    local hit: { [string]: boolean } = {}
    for _, p in ipairs(targets_of(kind)) do
        hit[p] = true
        if type(vise.anim) == "table" then
            pcall(vise.anim.stop, p)
        end
        pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", p, true)
        if p ~= me and (kind == 2 or kind == 3 or crowd_held[p] ~= nil) then
            give_reactions(p)
        end
        n += 1
    end
    for i = #playing, 1, -1 do
        if hit[playing[i].h] then
            table.remove(playing, i)
        end
    end
    anim_state.last = nil
    if n == 0 then
        notify(no_targets_text(kind))
    end
end

local function parse_dict_clip(text: string): (string?, string?)
    local t = (string.gsub((string.gsub(text, "^%s+", "")), "%s+$", ""))
    local dict, clip = string.match(t, "^(%S+)%s+(%S+)$")
    if dict == nil then
        dict, clip = string.match(t, "^(.+)/([^/]+)$")
    end
    return dict, clip
end

----------------------------------------------------------------------------- animation favourites

local FAVA_MAX = 30
local afavs_cache: { any }? = nil

local function anim_favs(): { any }
    if afavs_cache ~= nil then
        return afavs_cache :: { any }
    end
    local out = {}
    local st = store_get("anim_favs")
    if type(st) == "table" then
        for _, e in ipairs(st) do
            if type(e) == "table" and type(e.l) == "string" and type(e.a) == "string" and (e.k == "f" or e.k == "s" or e.k == "c") then
                table.insert(out, e)
            end
        end
    end
    afavs_cache = out
    return out
end

-- Stored form of an animation row's anim: { k = "f"/"s"/"c", a = name, x = facial, b = stand-in scenario }.
local function anim_key(anim: any): (string, string)
    if anim.kind == "full" then
        return "f", anim.full
    elseif anim.kind == "scen" then
        return "s", anim.name
    end
    return "c", tostring(anim.dict) .. " " .. tostring(anim.clip)
end

local function fav_index(anim: any): number?
    local k, a = anim_key(anim)
    for i, e in ipairs(anim_favs()) do
        if e.k == k and e.a == a then
            return i
        end
    end
    return nil
end

local function toggle_anim_fav(anim: any, label: string)
    local list = anim_favs()
    local i = fav_index(anim)
    if i ~= nil then
        table.remove(list, i)
        L.menu_notice("Removed from Favorites")
    else
        if #list >= FAVA_MAX then
            L.menu_notice("Favorites are full")
            return
        end
        local k, a = anim_key(anim)
        table.insert(list, {
            l = label,
            k = k,
            a = a,
            t = if rows.play_on ~= nil then rows.play_on.value else 1,
            o = rows.loop ~= nil and rows.loop.value == true,
            x = if anim.facial then true else nil,
            b = if type(anim.fb) == "string" and anim.fb ~= "" then anim.fb else nil,
        })
        L.menu_notice("Added to Favorites")
    end
    afavs_cache = list
    store_set("anim_favs", list)
end

function H.fav_anim(e: any): any
    if e.k == "f" then
        return { kind = "full", full = e.a, facial = e.x == true, fb = e.b }
    elseif e.k == "s" then
        return { kind = "scen", name = e.a }
    end
    local d, c = parse_dict_clip(e.a)
    return { kind = "clip", dict = d, clip = c, facial = e.x == true }
end

----------------------------------------------------------------------------- animal attack (R2)

function H.animal_tick(_dt: number)
    if rows.animal_attack == nil or rows.animal_attack.value ~= true then
        animal.rt_prev = false
        if animal.until_t > 0 then -- switched off during a charge: end it now
            animal.until_t = 0
            if animal.me ~= nil and L.exists(animal.me) then
                pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", animal.me, false)
            end
        end
        return
    end
    local t = now()
    if animal.until_t > 0 then
        if t >= animal.until_t then
            animal.until_t = 0
            if animal.me ~= nil and L.exists(animal.me) then
                pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", animal.me, false)
            end
            L.log("animal attack end")
        end
    end
    local okd, down = pcall(PADX.is_down, "RT")
    local rt = okd and down == true
    local edge = rt and not animal.rt_prev
    animal.rt_prev = rt
    if not edge or L.is_open() then
        return
    end
    local okr, r3 = pcall(PADX.is_down, "RS")
    if okr and r3 == true then
        return -- R3 combos are hotkeys
    end
    local me = L.ped()
    if me == nil then
        return
    end
    if animal.human_ped ~= me or t >= animal.next_check then
        animal.human_ped = me
        animal.human = is_human(me :: string)
        animal.next_check = t + 5
    end
    if animal.human or animal.until_t > 0 then
        return
    end
    local mx, my = L.coords(me)
    local fx, fy = L.forward(me)
    if mx == nil or fx == nil then
        return
    end
    local best: string? = nil
    local best_score = math.huge
    for _, p in ipairs(nearby_peds(6, 12, nil)) do
        if not is_dead(p) then
            local px, py = L.coords(p)
            if px ~= nil then
                local dx, dy = (px :: number) - (mx :: number), (py :: number) - (my :: number)
                local d = math.sqrt(dx * dx + dy * dy)
                local facing = if d > 0.01 then (dx * (fx :: number) + dy * (fy :: number)) / d else 1
                if facing >= 0.2 or d <= 2 then
                    local score = d * (if facing > 0.5 then 1 else 2)
                    if score < best_score then
                        best_score = score
                        best = p
                    end
                end
            end
        end
    end
    if best == nil then
        L.log("animal attack: nobody in front")
        pcall(vise.native.call, "AUDIO::PLAY_PAIN", "h,i32,f32,b->", me, 2, 0.0, false)
        return
    end
    local target = best :: string
    local hd = H.heading_to(me :: string, target)
    if hd ~= nil then
        pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", me, hd)
    end
    pcall(vise.native.call, "TASK::TASK_COMBAT_ANIMAL_CHARGE_PED", "h,h,u32,b->", me, target, 0, true)
    animal.me = me
    animal.target = target
    animal.until_t = t + 0.7
    if distance_to(target) <= 3.2 then
        pcall(vise.native.call, "PED::APPLY_DAMAGE_TO_PED", "h,i32,i32,h,b,u32->", target, 45, 0, me, false, vise.joaat("weapon_animal"))
        pcall(vise.native.call, "AUDIO::PLAY_PAIN", "h,i32,f32,b->", target, 1, 0.0, false)
        L.log("animal attack: bite")
    else
        L.log("animal charge")
    end
end

----------------------------------------------------------------------------- soft swap

local function soft_on(which: string): boolean
    local r = if which == "lucia" then rows.soft_lucia else rows.soft_jason
    return r ~= nil and r.value == true
end

function H.story_busy(): (boolean, string?)
    local okm, mission = pcall(vise.native.call, "VISE::_IS_MISSION_ACTIVE", "->b")
    if okm and mission == true then
        return true, "mission"
    end
    local okc, cut = pcall(vise.native.call, "ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b")
    if okc and cut == true then
        return true, "cutscene"
    end
    return false, nil
end

function H.soft_tick()
    if not soft_on("lucia") and not soft_on("jason") then
        soft.status = "off"
        return
    end
    local t = now()
    if t < soft.next then
        return
    end
    soft.next = t + 1
    if morph.busy then
        return
    end
    local okf, faded = pcall(vise.native.call, "CAMERA::IS_SCREEN_FADED_OUT", "->b")
    local oks, switching = pcall(vise.native.call, "STREAMING::IS_PLAYER_SWITCH_IN_PROGRESS", "->b")
    local me = L.ped()
    if me == nil or (okf and faded == true) or (oks and switching == true) or is_dead(me :: string) then
        soft.stable_since = t
        return
    end
    local ch = if morph.orig ~= nil then morph.orig_char else char_of(me)
    if ch == 0 then
        ch = player_char()
    end
    local which = char_key(ch)
    local busy, why = H.story_busy()
    if busy then
        soft.status = "paused: " .. tostring(why) .. " (" .. char_name(ch) .. ")"
        if morph.soft ~= nil and morph.orig ~= nil then
            L.run("soft swap", back_job)
            soft.next = t + 5
        end
        soft.stable_since = t + 12
        return
    end
    if which == nil or not soft_on(which :: string) then
        soft.status = "waiting: switch on " .. (if soft_on("lucia") then "Lucia" else "Jason")
        return
    end
    local row = if which == "lucia" then rows.soft_lucia else rows.soft_jason
    local model_any = row.model or picked_model
    if model_any == nil then
        soft.status = "Model Changer: pick a human"
        return
    end
    local model = model_any :: string
    if morph.orig ~= nil and morph.soft == nil then
        soft.status = "paused: model changed in Model Changer (Back to my character)"
        return
    end
    local label = row.label_text or picked_label or model
    if model_of(me) == model then
        soft.status = char_name(ch) .. " plays " .. label
        return
    end
    if t - soft.stable_since < 3 then
        return
    end
    soft.status = "starting for " .. char_name(ch)
    L.run("soft swap", function()
        change_model_job(model, { label = label, soft = which })
        L.util.forget_ped()
        if model_of(L.ped()) ~= model then
            soft.next = now() + 20
            soft.status = "failed for " .. char_name(ch) .. ": next try in 20 s"
        end
    end)
end

----------------------------------------------------------------------------- page builders

local build_gen = 0 -- a newer build stops an older chunked one

local function anim_row(page: any, label: string, anim: any, id: string?)
    page:action({
        label = label,
        id = id or label,
        help = "Square: add to / remove from Favorites",
        value_text = function(_r: any): string?
            if anim_state.last == label then
                return "Playing"
            end
            return if fav_index(anim) ~= nil then "*" else nil
        end,
        on_alt = function(_r: any)
            toggle_anim_fav(anim, label)
        end,
        on_select = function(_r: any)
            play_anim(anim, label, nil)
        end,
    })
end

-- The tree of one All animations category, parsed in a job: depth[i], name[i], span[i] (last node of i's
-- subtree), pre[i] (clips among nodes 1..i). A node with no deeper line after it is a clip.
local tree: any = { cat = 0, depth = {}, name = {}, span = {}, pre = {}, n = 0 }

-- Returns the parsed tree of category ci (nil when its data is missing). Two list jobs can parse at the same
-- time (two job workers), so callers keep the returned table instead of reading the shared `tree` across waits.
function H.load_tree(ci: number): any
    if tree.cat == ci then
        return tree
    end
    local loaders = H.ANIM_FILES[ci]
    if loaders == nil then
        return nil
    end
    local parts: { string } = {}
    for _, f in ipairs(loaders) do
        local ok, s = pcall(f)
        if not ok or type(s) ~= "string" then
            L.log_once("model_anim.anim" .. tostring(ci), "model_anim: animation data not installed (lib/leonida/sections/data/anim_*.luau)")
            return nil
        end
        table.insert(parts, s)
    end
    tree = { cat = 0, depth = {}, name = {}, span = {}, pre = {}, n = 0 } -- drop the previous category first
    local depth: { number } = {}
    local name: { string } = {}
    local n = 0
    for line in string.gmatch(table.concat(parts), "[^\n]+") do
        n += 1
        depth[n] = string.byte(line, 1) - 65
        name[n] = string.sub(line, 2)
        if n % 3000 == 0 then
            L.wait(0)
        end
    end
    local span: { number } = table.create(n, 0)
    local pre: { number } = table.create(n, 0)
    local stack: { number } = {}
    local clips = 0
    for j = 1, n do
        local d = depth[j]
        while #stack > d do
            span[table.remove(stack) :: number] = j - 1
        end
        if j == n or depth[j + 1] <= d then
            clips += 1
        end
        pre[j] = clips
        table.insert(stack, j)
        if j % 3000 == 0 then
            L.wait(0)
        end
    end
    for _, k in ipairs(stack) do
        span[k] = n
    end
    local done = { cat = ci, depth = depth, name = name, span = span, pre = pre, n = n }
    tree = done
    return done
end

-- Rows of anim_list for a catalogue node (job): sub-folders open anim_list again, clips play.
function H.build_tree_rows(page: any, pr: any, gen: number)
    local ci = tonumber(pr.cat) or 1
    local tr = H.load_tree(ci)
    if tr == nil or build_gen ~= gen then
        return
    end
    local node = tonumber(pr.node) or 0
    if node < 0 or node > tr.n then
        return
    end
    local last = if node > 0 then tr.span[node] else tr.n
    local path: { string } = pr.path or {}
    local facial = ci == 1
    local n = 0
    local j = node + 1
    while j <= last do
        local nm = tr.name[j]
        local e = tr.span[j]
        if e == j then
            local full = if string.match(nm, "^%[.*%]$") then table.concat(path, "@") else (if #path > 0 then table.concat(path, "@") .. "@" .. nm else nm)
            anim_row(page, nm, { kind = "full", full = full, facial = facial }, tostring(j))
        else
            local sub = table.clone(path)
            table.insert(sub, nm)
            local clips = tr.pre[e] - tr.pre[j]
            page:submenu(string.format("%s (%d)", nm, clips), "anim_list", { param = { cat = ci, node = j, path = sub, title = nm }, id = tostring(j) })
        end
        n += 1
        if n % 250 == 0 then
            L.wait(0)
            if build_gen ~= gen then
                return
            end
        end
        j = e + 1
    end
end

local function build_anim_list(page: any, param: any)
    build_gen += 1
    local gen = build_gen
    page.built_for = param
    page:clear()
    local pr = if type(param) == "table" then param else {}
    if pr.paired then
        page.title = "Paired animations"
        for _, e in ipairs(D.PAIRED) do
            local entry = e
            page:action({
                label = entry[1],
                value_text = function(_r: any): string?
                    return if anim_state.last == entry[1] then "Playing" else nil
                end,
                on_select = function(_r: any)
                    H.play_paired(entry)
                end,
            })
        end
        return
    end
    if pr.quick ~= nil then
        local g = tostring(pr.quick)
        page.title = g
        for _, e in ipairs(D.QUICK[g] or {}) do
            anim_row(page, e[1], { kind = "full", full = e[2], fb = e[3] }, nil)
        end
        return
    end
    local ci = tonumber(pr.cat) or 1
    local cat = D.ANIM_CATS[ci] or D.ANIM_CATS[1]
    if pr.title ~= nil then
        page.title = tostring(pr.title)
    else
        page.title = if string.find(cat.label, "&", 1, true) then amp_label(cat.label)() else cat.label
    end
    local wait_row = page:info({ label = "Loading...", value = "" })
    local queued = L.run("Animation list #" .. tostring(gen), function()
        local ok, err = pcall(H.build_tree_rows, page, pr, gen)
        if build_gen == gen then
            page:remove(wait_row)
        end
        if not ok then
            L.log("model_anim: animation list failed: " .. L.err_text(err))
        end
    end)
    if not queued then
        page:remove(wait_row)
        page:info({ label = "busy, try again", value = "" })
    end
end

local function pick_model(name: string, shown: string, param: any)
    if type(param) == "table" and type(param.pick) == "function" then
        param.pick(name, shown) -- e.g. Inspector > Change Model, the Bodyguard Menu picker
        return
    end
    if not is_animal_name(name) then
        local h = L.model_hash(name)
        if h ~= nil and L.model_valid(h) then
            set_pick(up(h), shown)
        end
    end
    change_model_job(name, { label = shown })
end

function H.count_spawned(): number
    return #L.tracked("model_anim.ped")
end

-- Favorite model > Spawn as a ped (job). At most 20 alive at once.
function H.spawn_as_ped(name: string, label: string)
    if H.count_spawned() >= 20 then
        notify("Too many spawned peds: delete some first")
        return
    end
    local hash = L.model_hash(name)
    if hash == nil then
        notify("model not in the game's model map")
        return
    end
    local ok_m, why = L.request_model(hash :: string, 8000)
    if not ok_m then
        notify(tostring(why))
        return
    end
    local x, y, z = L.front(3.0, nil, 0.0)
    local hd = L.heading() or 0
    if x == nil then
        L.release_model(hash :: string)
        notify("Not possible right now")
        return
    end
    local p, err = spawn_ped(hash :: string, x :: number, y :: number, z :: number, hd + math.pi, nil)
    if p ~= nil then
        pcall(vise.native.call, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", p, true)
        L.track(p :: string, "model_anim.ped", true)
        notify("Spawned " .. label)
    else
        notify(tostring(err))
    end
    L.wait(500)
    L.release_model(hash :: string)
end

-- Favorite model > Spawn as a bodyguard: the Bodyguard Menu's model, then its "Spawn bodyguard(s)" row.
function H.spawn_as_guard(name: string)
    local fun = L.fun
    if type(fun) ~= "table" or type(fun.set_guard_model) ~= "function" then
        notify("Bodyguard Menu is not installed")
        return
    end
    local ok, set = pcall(fun.set_guard_model, name)
    if not ok or set ~= true then
        notify("model not in the game's model map")
        return
    end
    local page = L.get_page("bodyguards")
    if page ~= nil then
        for _, r in ipairs(page:rows_list()) do
            if r.kind == "action" and L.row_label(r) == "Spawn bodyguard(s)" and type(r.opts.on_select) == "function" then
                r.opts.on_select(r)
                return
            end
        end
    end
    notify("Bodyguard model set: Bodyguard Menu > Spawn bodyguard(s)")
end

local function model_row(page: any, name: string, shown: string, pr: any)
    page:action({
        label = shown,
        id = name,
        model = name,
        help = name .. "  (Square: favourite)",
        value_text = function(_r: any): string?
            return if H.is_fav(name) then "*" else nil
        end,
        on_alt = function(_r: any)
            toggle_fav(name)
        end,
        on_select = function(_r: any)
            pick_model(name, shown, pr)
        end,
    })
end

function H.build_model_list(page: any, param: any)
    build_gen += 1
    local gen = build_gen
    page:clear()
    local pr = if type(param) == "table" then param else {}
    if pr.fav ~= nil then
        local name = tostring(pr.fav)
        -- the main tick never parses the catalogue: label_of only reads a map built earlier, and the rows
        -- (jobs) look the readable name up again when pressed
        page.title = label_of(name) or name
        local function shown(): string
            return label_of(name) or name
        end
        -- `model` on each row: the Bodyguard Menu's picker wrapper (fun_guards.luau) reads it from list rows
        page:action({
            label = "Become it",
            model = name,
            on_select = function(_r: any)
                pick_model(name, shown(), nil)
            end,
        })
        page:action({
            label = "Spawn as a ped",
            model = name,
            on_select = function(_r: any)
                H.spawn_as_ped(name, shown())
            end,
        })
        page:action({
            label = "Spawn as a bodyguard",
            model = name,
            on_select = function(_r: any)
                H.spawn_as_guard(name)
            end,
        })
        return
    end
    local ci = tonumber(pr.cat) or 1
    if D.CHAR_CATS[ci] == nil then
        ci = 1
    end
    page.title = D.CHAR_CATS[ci].name
    local cached = char_cache[ci]
    if cached ~= nil and #cached > 0 and #cached <= 250 then
        for _, e in ipairs(cached) do
            model_row(page, e[1], e[2], pr)
        end
        return
    end
    -- first open (the category is parsed in the job) or a long list: built over a few ticks
    local wait_row = page:info({ label = "Loading...", value = "" })
    local queued = L.run("Model list #" .. tostring(gen), function()
        local list = chars_of(ci)
        if build_gen ~= gen then
            return
        end
        page:remove(wait_row)
        if #list == 0 then
            page:info({ label = "No models", value = "" })
            return
        end
        for i, e in ipairs(list) do
            model_row(page, e[1], e[2], pr)
            if i % 200 == 0 then
                L.wait(0)
                if build_gen ~= gen then
                    return
                end
            end
        end
    end)
    if not queued then
        page:remove(wait_row)
        page:info({ label = "busy, try again", value = "" })
    end
end

local function build_model_favs(page: any)
    page:clear()
    local favs = model_favs()
    if #favs == 0 then
        page:info({ label = "No favourites yet: Square on a model", value = "" })
        return
    end
    for _, n in ipairs(favs) do
        local name = n
        -- label_of never parses on the main tick: until the background job has the names, rows show the
        -- model name and the page is rebuilt when the names are ready (H.on_labels)
        page:submenu(label_of(name) or name, "model_list", {
            param = { fav = name },
            id = name,
            help = name .. "  (Square: remove)",
            on_alt = function(_r: any)
                toggle_fav(name)
                build_model_favs(page)
            end,
        })
    end
end

-- The readable model names are ready (background job): an open Favorites page shows them.
function H.on_labels()
    local cur = L.current_page()
    if cur == "model_favorites" then
        local page = L.get_page("model_favorites")
        if page ~= nil then
            build_model_favs(page)
        end
    elseif cur == "model_list" then
        local pr = L.page_param("model_list")
        local page = L.get_page("model_list")
        if page ~= nil and type(pr) == "table" and pr.fav ~= nil then
            page.title = label_of(tostring(pr.fav)) or tostring(pr.fav)
        end
    end
end

function H.build_last_models(page: any)
    page:clear()
    local list = last_models()
    if #list == 0 then
        page:info({ label = "No models yet", value = "" })
        return
    end
    for _, e in ipairs(list) do
        local m, l = e.m, e.l
        page:action({
            label = l,
            id = m,
            model = m,
            help = m,
            on_select = function(_r: any)
                change_model_job(m, { label = l })
            end,
        })
    end
end

local function build_anim_favs(page: any)
    page:clear()
    local list = anim_favs()
    if #list == 0 then
        page:info({ label = "No favourites yet: Square on a clip", value = "" })
        return
    end
    for _, e in ipairs(list) do
        local entry = e
        local anim = H.fav_anim(entry)
        page:action({
            label = entry.l,
            id = entry.k .. entry.a,
            help = (PLAY_ON[tonumber(entry.t) or 1] or "Me") .. (if entry.o == true then ", loop" else "") .. "  (Square: remove)",
            value_text = function(_r: any): string?
                return if anim_state.last == entry.l then "Playing" else nil
            end,
            on_alt = function(_r: any)
                toggle_anim_fav(anim, entry.l)
                build_anim_favs(page)
            end,
            on_select = function(_r: any)
                play_anim(anim, entry.l, { target = tonumber(entry.t) or 1, loop = entry.o == true })
            end,
        })
    end
end

local playing_dyn: { any } = {}

local function build_playing(page: any)
    for _, r in ipairs(playing_dyn) do
        page:remove(r)
    end
    table.clear(playing_dyn)
    H.prune_playing()
    local guards = bodyguards()
    local shown = 0
    for _, e in ipairs(playing) do
        local entry = e
        local gi = table.find(guards, entry.h)
        local tg = if rows.guard ~= nil then rows.guard.value else 0
        if tg == 0 or gi == nil or gi == tg then
            shown += 1
            table.insert(playing_dyn, page:action({
                label = entry.label .. ": " .. entry.who,
                id = "p" .. tostring(shown),
                on_select = function(_r: any)
                    stop_entry(entry)
                    local i = table.find(playing, entry)
                    if i ~= nil then
                        table.remove(playing, i)
                    end
                    build_playing(page)
                end,
                instant = true,
            }))
        end
    end
    if shown == 0 then
        table.insert(playing_dyn, page:info({ label = "Nothing is playing", value = "" }))
    end
end

----------------------------------------------------------------------------- shared helpers (L.shared.model_anim)

function H.export_shared()
    if type(L.shared) ~= "table" then
        L.shared = {}
    end
    L.shared.model_anim = {
        change_model = function(name: string)
            change_model_job(name, nil)
        end,
        back_to_character = back_job,
        is_swapped = function(): boolean
            return morph.orig ~= nil or morph.busy
        end,
        current_model = function(p: string?): string?
            return model_of(p or L.ped())
        end,
        current_model_name = current_model_name,
        current_model_label = current_model_label,
        protagonist = function(p: string?): string?
            return char_key(char_of(p or L.ped()))
        end,
        story_char = function(): string?
            return char_key(H.story_char_hash())
        end,
        is_story = is_story,
        story_ped = function(which: string): string?
            return story_ped(if which == "jason" then JASON elseif which == "lucia" then LUCIA else 0)
        end,
        partner_ped = partner_ped,
        nearby_peds = nearby_peds,
        nearest_ped = nearest_ped,
        remember_look = remember_look,
        reset_outfit = reset_outfit,
        apply_items = apply_items,
        coll = {
            new = coll_new,
            copy = coll_copy,
            items = coll_items,
            insert = coll_insert,
            remove_item = coll_remove_item,
            remove_tag = coll_remove_tag,
            release = coll_release,
            apply = apply_coll,
            apply_model_outfit = apply_model_outfit,
            equipped_outfit = equipped_outfit,
        },
        play_on_ped = function(ped: string, scenario: string)
            play_one(ped, { kind = "scen", name = scenario }, L.ped(), false, false)
        end,
        open_model_list = function(param: any)
            L.open_page("model_list", param)
        end,
        -- older callers (Spooner "Outfit Changer (dress it)"): the wardrobe now owns the outfit pages
        outfit_changer_for = function(ped: string)
            L.open_page("wardrobe", { ped = ped })
        end,
        -- Model Changer: Favorites for xml_community (a copy of the list; add_favorite -> false when full)
        favorites = function(): { string }
            return table.clone(model_favs())
        end,
        add_favorite = function(name: string): boolean
            if type(name) ~= "string" or #name == 0 then
                return false
            end
            return add_fav(name) ~= "Favorites are full"
        end,
        -- readable Model Changer name of a model name or "0x..." hash (hash lookup only inside a job)
        model_label = function(model: string?): string?
            if type(model) ~= "string" then
                return nil
            end
            local name: string? = model
            if string.match(model, "^0[xX]%x+$") then
                name = name_of_hash(up(model))
            end
            return label_of(name)
        end,
        -- the clip the menu last started on a ped ({ dict, clip, loop }), for xml_community's Spooner export
        anim_of = function(ped: string): any
            for i = #playing, 1, -1 do
                local e = playing[i]
                if e.h == ped and e.anim.kind == "clip" and not e.anim.facial then
                    return { dict = e.anim.dict, clip = e.anim.clip, loop = e.loop }
                end
            end
            return nil
        end,
        -- plays "dict" "clip" on a ped (tick or job; the dictionary streams in through vise.anim.play)
        play_clip = function(ped: string, dict: string, clip: string, loop: boolean?): boolean
            if type(dict) ~= "string" or type(clip) ~= "string" or not L.exists(ped) then
                return false
            end
            local anim = { kind = "clip", dict = dict, clip = clip }
            local looped = loop ~= false
            if not play_one(ped, anim, L.ped(), false, looped) then
                return false
            end
            note_playing(ped, anim, dict .. " " .. clip, looped)
            return true
        end,
        outfit_busy = function(): boolean
            return L.job_running("Skin tone") or L.job_running("Reset my outfit")
        end,
    }
end

----------------------------------------------------------------------------- init

local function not_on_pc(r: any, why: string)
    L.menu_notice(why, 4)
    L.after(0, function()
        L.set(r, false)
    end)
end

function H.build_player_model()
    L.main_entry("Player Model Menu", "player_model", L.ORDER.player_model, icon_opts({}, ICON.main_player))
    local pm = L.page("player_model", "Player Model Menu")
    pm:submenu("Outfit Menu", "outfit_menu", icon_opts({ help = "Wardrobe, presets, outfit options, body shape, face editor." }, ICON.outfit))
    pm:submenu("Model Swap", "model_swap", icon_opts({ help = "Model Changer, typed model, favourites, playing as a model, soft swap." }, ICON.swap))
    pm:separator("Quick")
    pm:submenu("Wardrobe Menu", "wardrobe", icon_opts({ help = "Clothes and hair by type, product and colour; Game Ready Outfits; worn items." }, ICON.outfit))
    pm:submenu("Model Changer", "model_changer", { help = "2,475 ped models in 26 groups (Square: favourite)." })
    pm:action(icon_opts({
        label = "Reset my outfit",
        help = "Returns to the look you had before the menu's changes.",
        on_select = function(_r: any)
            -- the wardrobe owns the outfit changes and remembers the look before its first one
            local wd = if type(L.shared) == "table" then L.shared.wardrobe else nil
            if type(wd) == "table" and type(wd.reset_my_outfit) == "function" then
                wd.reset_my_outfit()
                return
            end
            local _, msg = reset_outfit(nil)
            notify(msg)
        end,
    }, ICON.reset))
    pm:action({
        label = "Back to my character",
        help = "Jason / Lucia with their own model, outfit and face; you have control at once.",
        on_select = function(_r: any)
            back_job()
        end,
    })
    local function fav_current()
        local me = L.ped()
        if me == nil then
            notify("Not possible right now")
            return
        end
        local name = current_model_name(me)
        if name == nil then
            name = name_of_hash(model_of(me))
        end
        if name == nil then
            local h = model_of(me)
            if h == nil then
                notify("No name for this model: type one")
                return
            end
            name = h -- v0.7 lists a model without a readable name by its hash
        end
        notify(add_fav(name :: string))
    end
    pm:action(icon_opts({
        label = "Favorite current model",
        help = "Adds the model you are now to Model Changer: Favorites.",
        on_select = function(_r: any)
            fav_current()
        end,
    }, ICON.fav))
    pm:submenu("Body shape", "body_shape", icon_opts({ help = "One grouped page for the whole body." }, ICON.body))
    pm:submenu("Face Editor", "face_editor", icon_opts({ help = "Faces for Lucia and Jason; confirm keeps clothes." }, ICON.face))
    rows.skin = pm:slider(icon_opts({
        label = "Skin tone",
        min = 0,
        max = 131,
        step = 1,
        default = 0,
        zero_text = "Original",
        help = "131 shades from light to dark; Original (0) restores your character's colour.",
        on_change = function(v: number, r: any)
            if r.quiet then
                return
            end
            skin.want = v
            skin.at = now() + 0.6
        end,
    }, ICON.face))
    rows.skin_own = true
    rows.pm = pm
    return fav_current
end

-- Skin tone is the last Player Model Menu row. When wardrobe.luau is installed it owns skin tone (its Reset my
-- outfit and Face Editor share the remembered skin): on the first tick after every section loaded, this
-- section's own row is swapped for the wardrobe's (L.shared.wardrobe.add_skin_tone_row), at the same place.
local skin_handover_done = false
function H.skin_handover()
    if skin_handover_done then
        return
    end
    skin_handover_done = true
    local wd = if type(L.shared) == "table" then L.shared.wardrobe else nil
    local pm = rows.pm
    if type(wd) ~= "table" or type(wd.add_skin_tone_row) ~= "function" or pm == nil or rows.skin == nil then
        return
    end
    local list = pm:rows_list()
    if list[#list] ~= rows.skin then
        return -- someone added rows after it: keep ours rather than move the row
    end
    local old = rows.skin
    local ok, new = pcall(wd.add_skin_tone_row, pm)
    if not ok or type(new) ~= "table" then
        L.log("model_anim: wardrobe skin tone row not added, keeping ours: " .. L.err_text(new))
        return
    end
    pm:remove(old)
    new.value = old.value -- carried over by a hot reload: shown, not applied again
    rows.skin = new
    rows.skin_own = false
    skin.want = nil
end

function H.build_model_swap(fav_current: () -> ())
    local ms = L.page("model_swap", "Model Swap")
    ms:separator("Character")
    ms:submenu("Model Changer", "model_changer", { help = "Pick a ped model from the game's model lists." })
    ms:input({
        label = "Type model name",
        max = 64,
        placeholder = "Model name or 0x hash",
        help = "Type a ped model name (e.g. cs_tal_kb) or its 0x hash and become that model.",
        on_submit = function(text: string, _r: any)
            local name = string.lower((string.gsub(text, "%s", "")))
            if #name == 0 then
                return
            end
            if string.match(name, "^0x%x+$") then
                name = name_of_hash(up(name)) or up(name)
            end
            local shown = label_of(name) or name
            if not is_animal_name(name) then
                local h = L.model_hash(name)
                if h ~= nil and L.model_valid(h) then
                    set_pick(up(h), shown)
                end
            end
            change_model_job(name, { label = shown })
        end,
    })
    ms:action({
        label = "Back to my character",
        help = "Jason / Lucia with their own model, outfit and face; you have control at once.",
        on_select = function(_r: any)
            back_job()
        end,
    })
    ms:separator("Favorites")
    ms:action(icon_opts({
        label = "Favorite current model",
        help = "Adds the model you are now to Model Changer: Favorites.",
        on_select = function(_r: any)
            fav_current()
        end,
    }, ICON.fav))
    ms:submenu("Model favorites (XML)", "xml_model_favorites", icon_opts({ help = "The model favourites XML folder." }, ICON.fav))
    ms:separator("Playing as a model")
    rows.keep_weapons = ms:toggle({
        label = "Keep weapons on model change",
        default = false,
        help = "Your weapons are given to the new model after a model change.",
    })
    rows.animal_attack = ms:toggle({
        label = "Animal attack (R2)",
        default = true,
        help = "As an animal model, R2 makes the animal attack / charge the ped in front.",
    })
    ms:info({ label = "Fight & grab on a model", value = "try rows below", help = "On a non-story model use the rows below for fighting / grabbing animations." })
    local why = "Not available on PC: no 1.0.2.1 native gives a model the story characters' animation sets"
    rows.use_lucia = ms:toggle({
        label = "Use Lucia's animations",
        default = false,
        help = why .. ".",
        on_enable = function(r: any)
            not_on_pc(r, why)
        end,
    })
    rows.use_jason = ms:toggle({
        label = "Use Jason's animations",
        default = false,
        help = why .. ".",
        on_enable = function(r: any)
            not_on_pc(r, why)
        end,
    })
    ms:info({ label = "Shops & items on a model", value = "need Soft swap", help = "Shops and items on a model need Soft swap." })
    ms:submenu("Soft swap (the story keeps working)", "soft_swap", icon_opts({ help = "Lucia or Jason plays as the model you picked." }, ICON.soft))
end

function H.build_soft_swap()
    local ss = L.page("soft_swap", "Soft swap")
    ss:info({ label = "1.", value = "Model Changer: pick a human" })
    ss:info({ label = "2.", value = "Switch on Lucia or Jason" })
    ss:info({ label = "3.", value = "Load a save: the swap starts" })
    ss:info({ label = "Both", value = "repeat 1-2 for the other" })
    ss:separator("Swap")
    local function soft_toggle(label: string, which: string, other_row: () -> any)
        return ss:toggle({
            label = label,
            default = false,
            help = "The story character plays as the picked model; during missions and cutscenes the real one comes back (PC: the menu swaps the model, it does not rewrite the game's protagonist map).",
            on_enable = function(r: any)
                load_pick()
                if picked_model == nil then
                    notify("Model Changer: pick a human")
                    L.after(0, function()
                        L.set(r, false)
                    end)
                    return
                end
                local o = other_row()
                if o ~= nil and o.value == true and o.model == picked_model then
                    notify(if which == "lucia" then "this model already plays Jason" else "this model already plays Lucia")
                    L.after(0, function()
                        L.set(r, false)
                    end)
                    return
                end
                r.model = picked_model
                r.label_text = picked_label
                soft.next = 0
                soft.stable_since = now()
                notify(if which == "lucia" then "ON for Lucia: now load a save" else "ON for Jason: now load a save")
            end,
            on_disable = function(r: any)
                if r.value == true then
                    return -- the menu is unloading (a reload turns it on again): keep the swap
                end
                r.model = nil
                if morph.soft == which and morph.orig ~= nil then
                    L.run("soft swap", back_job)
                end
            end,
        })
    end
    rows.soft_lucia = soft_toggle("Lucia plays as this model", "lucia", function()
        return rows.soft_jason
    end)
    rows.soft_jason = soft_toggle("Jason plays as this model", "jason", function()
        return rows.soft_lucia
    end)
    -- PC plays the model's own ped, so the model always keeps its walk & voice (On). Off (the protagonist's walk and
    -- voice, v0.7's default) would need the protagonist's movement clipset and voice put on that ped; neither is
    -- verified on 1.0.2.1 (SET_AMBIENT_VOICE_NAME is unproven, the walk-style native sets a mood, not a clipset).
    ss:toggle({
        label = "Keep the model's walk & voice",
        id = "soft_keep",
        default = true,
        enabled = false,
        disabled_text = "Always on on PC: the model keeps its own walk & voice",
        help = "Soft swap keeps the swapped model's own walk and voice instead of the protagonist's (always on PC).",
    })
    ss:info({
        label = "Status",
        value_text = function(_r: any): string?
            local pick = if picked_model ~= nil then (picked_label or picked_model) else "none"
            if soft.status == "off" then
                return "off (picked: " .. tostring(pick) .. ")"
            end
            return soft.status
        end,
    })
end

function H.build_model_pages()
    local mc = L.page("model_changer", "Model Changer")
    mc:submenu("Favorites", "model_favorites", { help = "Favourite models (kept after a restart)." })
    mc:submenu("Last 10 models", "last_models", { help = "The last 10 models you became (kept after a restart)." })
    for i, cat in ipairs(D.CHAR_CATS) do
        mc:submenu(cat.name, "model_list", { param = { cat = i }, id = "cat" .. tostring(i), help = string.format("%d models (Square: favourite)", cat.n) })
    end
    L.page("model_list", "Model list", {
        on_open = function(page: any, param: any)
            H.build_model_list(page, param)
        end,
    })
    L.page("model_favorites", "Favorites", {
        on_open = function(page: any, _param: any)
            build_model_favs(page)
        end,
    })
    L.page("last_models", "Last 10 models", {
        on_open = function(page: any, _param: any)
            H.build_last_models(page)
        end,
    })
end

local function body_enabled(_r: any): boolean
    return pose_ok()
end
local BODY_OFF = "Needs VISE's pose service (vise.anim.pose)"

function H.build_body_pages()
    -- Fine sliders (static, v0.7 order)
    local fs = L.page("body_fine_sliders", "Body shape sliders")
    fs:separator("Whole body")
    local function whole(key: string, label: string, min: number)
        fine_rows[key] = fs:slider({
            label = label,
            min = min,
            max = 120,
            step = 5,
            default = 0,
            unit = " %",
            enabled = body_enabled,
            disabled_text = BODY_OFF,
            help = "Moves every supported " .. (if key == "body_fat" then "fat" else "muscle") .. " control with it (% offset, 0 = the character's own shape).",
            on_change = function(v: number, _r: any)
                body_changed(key, v)
            end,
        })
    end
    whole("body_fat", "Body fat (%)", -100)
    whole("body_muscle", "Body muscle (%)", -40)
    fs:slider({
        label = "Body size (%)",
        min = 100,
        max = 200,
        step = 5,
        default = 100,
        unit = " %",
        enabled = false,
        disabled_text = "Not on PC: the body size needs a game-memory write",
        help = "Not on PC: the size lives in the ped's entity matrices (no native, no pose channel).",
    })
    fs:action({
        label = "Reset fine sliders",
        help = "Clears every fine slider of the current character.",
        instant = true,
        on_select = function(_r: any)
            body.loading = true
            for _, r in pairs(fine_rows) do
                L.set(r, 0)
            end
            body.loading = false
            table.clear(body.vals)
            body.dirty = true
            body.save_at = now()
            body.apply_at = now()
            L.menu_notice("Fine sliders reset")
        end,
    })
    for _, c in ipairs(FINE) do
        if c.sep ~= nil then
            fs:separator(c.sep)
        else
            local ctl = c
            local driven = ctl.bones ~= nil
            fine_rows[ctl.key] = fs:slider({
                label = ctl.label,
                min = ctl.min,
                max = ctl.max,
                step = 5,
                default = 0,
                unit = " %",
                enabled = if driven then body_enabled else false,
                disabled_text = if driven then BODY_OFF else "Not on PC: no body bone the pose service can drive for this control",
                help = if driven
                    then "% offset, 0 = the character's own shape (PC: scales " .. table.concat(ctl.bones, ", ") .. ")."
                    else "Not on PC: this control lives in the game's body parameter store (no native).",
                on_change = function(v: number, _r: any)
                    body_changed(ctl.key, v)
                end,
            })
        end
    end
    -- Body shape (grouped, built on open: only the controls the PC can drive)
    L.page("body_shape", "Body shape", {
        on_open = function(page: any, _param: any)
            page:clear()
            if not pose_ok() then
                page:info({ label = "Body shape", value = "needs vise.anim.pose", help = BODY_OFF })
            end
            local group = ""
            for _, g in ipairs(H.GROUPED) do
                if g[1] ~= group then
                    group = g[1]
                    page:separator(group)
                end
                local key = g[3]
                local fr = fine_rows[key]
                page:slider({
                    label = g[2],
                    id = key,
                    min = 0,
                    max = 100,
                    step = 5,
                    default = math.clamp(fine_val(key), 0, 100),
                    unit = " %",
                    enabled = body_enabled,
                    disabled_text = BODY_OFF,
                    help = "Kept after a restart (PC: the menu puts it back on the character).",
                    on_change = function(v: number, _r: any)
                        if fr ~= nil then
                            L.set(fr, v)
                        else
                            body_changed(key, v)
                        end
                    end,
                })
            end
            page:submenu("Fine sliders", "body_fine_sliders", { help = "Up to 36 detailed body controls with their own reset." })
        end,
    })
end

function H.build_animations()
    L.main_entry("Animations Menu", "animations", L.ORDER.animations, icon_opts({}, ICON.main_anim))
    -- PS5 param encoding: (Play on index, 0-based) << 16 (Bodyguard Menu 196608 = My bodyguards, Spooner
    -- "Animations (play on it)" 327680 = Spooner ped (selected)). A numeric param sets Play on once per push.
    local an = L.page("animations", "Animations Menu", {
        on_open = function(_page: any, param: any)
            local st = if type(L.state) == "table" then L.state.stack else nil
            local frame = if type(st) == "table" then st[#st] else nil
            if frame ~= nil and frame == anim_state.param_frame then
                return -- the menu reopened on the same push: keep what was picked since
            end
            anim_state.param_frame = frame
            if type(param) == "number" and rows.play_on ~= nil then
                local idx = math.floor(param / 65536) % 256 + 1
                if idx >= 1 and idx <= #PLAY_ON then
                    L.set(rows.play_on, idx)
                end
            end
        end,
    })
    an:submenu("Favorites", "anim_favorites", icon_opts({ help = "Favourite clips (Square on a clip), with their target and loop setting." }, ICON.fav))
    an:submenu("Playing now", "anim_playing", icon_opts({ help = "Animations playing on targets: stop one or all." }, ICON.playing))
    an:action({
        label = "Stop animation",
        help = "Stops the animation on the Play on targets.",
        on_select = function(_r: any)
            stop_anims()
        end,
    })
    an:separator("Playback")
    rows.play_on = an:list({
        label = "Play on",
        items = PLAY_ON,
        default = 1,
        help = "Who plays the picked animation.",
        on_change = function(_i: number, _it: any, _r: any)
            anim_state.pending = nil
        end,
    })
    rows.radius = an:slider({ label = "Radius (m)", min = 5, max = 100, step = 5, default = 15, unit = " m", help = "Radius for 'All nearby peds on foot'." })
    rows.loop = an:toggle({ label = "Loop", default = false, help = "Loop the animation." })
    rows.blend = an:list({ label = "Blend", items = H.BLEND, default = 1, help = "Blend-in of animations: off, smooth, very smooth." })
    an:separator("Quick")
    for _, g in ipairs(H.QUICK_ROWS) do
        an:submenu(g, "anim_list", { param = { quick = g }, id = "quick_" .. g, help = string.format("%d clips", #(D.QUICK[g] or {})) })
    end
    an:separator("With a partner")
    an:submenu("Paired animations", "anim_list", { param = { paired = true }, id = "paired", help = "For you and a partner (Sync with partner picks who)." })
    rows.sync = an:list({
        label = "Sync with partner",
        items = H.SYNC,
        default = 1,
        help = "Two-person animation: pick yours, then the partner's.",
        on_change = function(_i: number, _it: any, _r: any)
            anim_state.pending = nil
        end,
    })
    an:separator("Custom")
    an:submenu("Face, scenarios, voice", "anim_face_scenarios", { help = "Facial animations, scenarios, pain sounds." })
    rows.walk = an:list({
        label = "Walk style",
        items = H.WALK,
        default = 1,
        help = "Walk style (angry, agitated, cautious, ... sexy (Lucia)).",
        on_change = function(i: number, _it: any, _r: any)
            H.walk_pick(i)
        end,
    })
    an:input({
        label = "Type animation (dict clip)",
        max = 120,
        placeholder = "Animation: dict clip",
        help = "Type 'dict clip' to play any animation.",
        on_submit = function(text: string, _r: any)
            local dict, clip = parse_dict_clip(text)
            if dict == nil then
                notify("Animation: dict clip")
                return
            end
            play_anim({ kind = "clip", dict = dict, clip = clip }, (dict :: string) .. " " .. (clip :: string), nil)
        end,
    })
    an:separator("All animations")
    for i, cat in ipairs(D.ANIM_CATS) do
        local lbl: any = cat.label
        if string.find(cat.label, "&", 1, true) then
            lbl = amp_label(cat.label)
        end
        an:submenu(lbl, "anim_list", { param = { cat = i }, id = "all" .. tostring(i), help = "Folders of the game's animation names; a clip plays on the Play on targets." })
    end
    L.page("anim_list", "Animation list", {
        on_open = function(page: any, param: any)
            build_anim_list(page, param)
        end,
        -- a folder opens anim_list again: Back shows the frame below, whose rows are rebuilt here
        on_tick = function(_dt: number, page: any)
            local cur = L.page_param("anim_list")
            if cur ~= page.built_for then
                build_anim_list(page, cur)
            end
        end,
    })
    L.page("anim_favorites", "Favorite animations", {
        on_open = function(page: any, _param: any)
            build_anim_favs(page)
        end,
    })

    -- Playing now
    local pp = L.page("anim_playing", "Playing now", {
        on_open = function(page: any, _param: any)
            build_playing(page)
        end,
    })
    pp:action({
        label = "Stop all animations",
        help = "Stops every animation the menu started.",
        on_select = function(_r: any)
            stop_all_playing(nil)
            local page = L.get_page("anim_playing")
            if page ~= nil then
                build_playing(page)
            end
            L.menu_notice("Nothing is playing")
        end,
    })
    rows.keep_earlier = pp:toggle({
        label = "Keep earlier animations",
        default = true,
        help = "New animations do not stop the ones already playing on other targets.",
        on_change = function(on: boolean, _r: any)
            anim_state.keep = on
        end,
    })
    rows.guard = pp:slider(icon_opts({
        label = "Target guard (0 = all)",
        min = 0,
        max = 8,
        step = 1,
        default = 0,
        help = "Bodyguard whose animations are listed / stopped and who plays (0 = all guards).",
        on_change = function(v: number, _r: any)
            anim_state.guard = v
            local page = L.get_page("anim_playing")
            if page ~= nil and L.current_page() == "anim_playing" then
                build_playing(page)
            end
        end,
    }, ICON.guard))

    -- Face, scenarios, voice
    local fsv = L.page("anim_face_scenarios", "Face, scenarios, voice")
    fsv:separator("Facial animations")
    local face_items = {}
    for _, s in ipairs(D.FACE_SETS) do
        table.insert(face_items, s.label)
    end
    rows.face_dict = fsv:list({ label = "Face dict", items = face_items, default = 1, help = "Facial animation set: Lucia / Jason mood, Lucia layer, one-shots." })
    rows.face_clip = fsv:slider({
        label = "Face clip #",
        min = 1,
        max = 35,
        step = 1,
        default = 1,
        help = "Clip number inside the face set (PC: the set's facial animations from the catalogue, in turn).",
    })
    local function face_anim(): (any, string)
        local set = D.FACE_SETS[rows.face_dict.value] or D.FACE_SETS[1]
        local list = set.clips
        local n = ((rows.face_clip.value - 1) % #list) + 1
        local full = list[n]
        return { kind = "full", full = full, facial = true }, full
    end
    fsv:action({
        label = "Play face clip",
        help = "Plays the face clip on the Play on targets (a facial layer: the body keeps moving).",
        on_select = function(_r: any)
            local anim, full = face_anim()
            local res, why = resolve_anim(anim)
            if res == nil then
                notify(why or "Animation not found on PC")
                return
            end
            anim_state.face = { dict = res.dict, clip = res.clip }
            play_anim(anim, full, { target = rows.play_on.value, loop = rows.loop.value == true })
        end,
    })
    fsv:action({
        label = "Stop face clip",
        help = "Stops the face clip.",
        on_select = function(_r: any)
            local f = anim_state.face
            if f == nil or type(vise.anim) ~= "table" then
                notify("Nothing is playing")
                return
            end
            for _, p in ipairs(targets_of(rows.play_on.value)) do
                pcall(vise.anim.stop, p, f.dict, f.clip)
            end
            anim_state.face = nil
        end,
    })
    fsv:input(icon_opts({
        label = "Type face clip (dict clip)",
        max = 120,
        placeholder = "Facial animation: dict clip",
        help = "Type 'dict clip' of a facial animation.",
        on_submit = function(text: string, _r: any)
            local dict, clip = parse_dict_clip(text)
            if dict == nil then
                notify("Facial animation: dict clip")
                return
            end
            anim_state.face = { dict = dict, clip = clip }
            play_anim({ kind = "clip", dict = dict, clip = clip, facial = true }, (dict :: string) .. " " .. (clip :: string), { target = rows.play_on.value, loop = rows.loop.value == true })
        end,
    }, ICON.facetype))
    fsv:separator("Scenarios")
    local scen_items = {}
    for _, s in ipairs(D.SCENARIOS) do
        table.insert(scen_items, s[1])
    end
    rows.scenario = fsv:list({
        label = "Scenario",
        items = scen_items,
        default = 1,
        help = "Press to play it on the Play on targets.",
        on_select = function(i: number, _it: any, _r: any)
            local s = D.SCENARIOS[i]
            if s ~= nil then
                play_anim({ kind = "scen", name = s[2] }, s[1], { target = rows.play_on.value, loop = true })
            end
        end,
    })
    fsv:action({
        label = "Stop scenario",
        help = "Stops the scenario on the Play on targets.",
        on_select = function(_r: any)
            stop_anims()
        end,
    })
    fsv:separator("Voice")
    rows.pain = fsv:slider({ label = "Pain sound type", min = 0, max = 13, step = 1, default = 6, help = "Voice pain sound type for 'Say ouch'." })
    fsv:action({
        label = "Say ouch",
        instant = true,
        help = "Plays the pain sound.",
        on_select = function(_r: any)
            local me = L.ped()
            if me == nil then
                notify("Not possible right now")
                return
            end
            pcall(vise.native.call, "AUDIO::PLAY_PAIN", "h,i32,f32,b->", me, rows.pain.value, 0.0, false)
        end,
    })
end

function S.init(Lc: any)
    L = Lc
    H.export_shared()
    local fav_current = H.build_player_model()
    H.build_model_swap(fav_current)
    H.build_soft_swap()
    H.build_model_pages()
    H.build_body_pages()
    H.build_animations()
end

----------------------------------------------------------------------------- ticks / unload

function H.slow_tick()
    local t = now()
    if t < tick_next then
        return
    end
    tick_next = t + 3
    if L.ped() == nil then
        return
    end
    H.load_morph_state()
    load_pick()
end

-- Walk style on one ped: key 0 clears it (v0.7 r46b: set by key, cleared on Off).
function H.walk_put(p: any, key: number)
    if p == nil or not L.exists(p) then
        return
    end
    local ok, err
    if key == 0 then
        ok, err = pcall(vise.native.call, "PED::_CLEAR_PED_WALK_STYLE", "h->", p)
    else
        ok, err = pcall(vise.native.call, "PED::_SET_PED_WALK_STYLE", "h,u32->", p, key)
    end
    if not ok then
        L.log_once("model_anim_walk_" .. tostring(key == 0), "model_anim: walk style failed: " .. L.err_text(err))
    end
end

-- The Walk style row (index into H.WALK / H.WALK_KEY).
function H.walk_pick(i: number)
    local w = H.walk
    local key = H.WALK_KEY[i] or 0
    local p = L.ped()
    if w.ped ~= nil and w.ped ~= p then
        H.walk_put(w.ped, 0)
    end
    H.walk_put(p, key)
    w.key = key
    w.ped = if key ~= 0 then p else nil
end

-- v0.7 re-applies the style when the player's ped changes (model change, back to the character): the old ped's
-- style is cleared and the new ped gets it. Checked once a second. Reads the row, so a value carried over by a
-- hot reload is applied too.
function H.walk_tick()
    local w = H.walk
    local r = rows.walk
    if r == nil or r.value == 1 or r.value == nil then
        return
    end
    w.key = H.WALK_KEY[r.value] or 0
    if w.key == 0 then
        return
    end
    local t = now()
    if t < w.next then
        return
    end
    w.next = t + 1
    local p = L.ped()
    if p == nil or p == w.ped then
        return
    end
    if w.ped ~= nil then
        H.walk_put(w.ped, 0)
    end
    H.walk_put(p, w.key)
    w.ped = p
end

function H.skin_tick()
    if skin.want ~= nil and now() >= skin.at and not L.job_running("Skin tone") then
        local v = skin.want :: number
        skin.want = nil
        L.run("Skin tone", H.apply_skin, v)
    end
end

-- Each part on its own pcall: one that keeps failing (logged once) never stops the others.
local TICK_PARTS = {
    { "skin row", function(_dt: number) H.skin_handover() end },
    { "slow", function(_dt: number) H.slow_tick() end },
    { "morph", function(_dt: number) H.morph_tick() end },
    { "animal", function(dt: number) H.animal_tick(dt) end },
    { "soft", function(_dt: number) H.soft_tick() end },
    { "reactions", function(_dt: number) H.reactions_tick() end },
    { "skin", function(_dt: number) H.skin_tick() end },
    { "body", function(_dt: number) H.body_tick() end },
    { "walk", function(_dt: number) H.walk_tick() end },
}

function S.on_tick(dt: number)
    for _, part in ipairs(TICK_PARTS) do
        local ok, err = pcall(part[2], dt)
        if not ok then
            L.log_once("model_anim_tick_" .. part[1], "model_anim: " .. part[1] .. " tick error: " .. L.err_text(err))
        end
    end
end

function S.on_unload(reason: string)
    if reason == "shutdown" then
        return
    end
    for _, e in ipairs(react_back) do
        if L.exists(e.h) then
            pcall(vise.native.call, "PED::SET_PED_KEEP_TASK", "h,b->", e.h, false)
            pcall(vise.native.call, "PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", e.h, false)
        end
    end
    table.clear(react_back)
    local held: { string } = {}
    for h in pairs(crowd_held) do
        table.insert(held, h)
    end
    for _, h in ipairs(held) do
        give_reactions(h)
    end
    table.clear(crowd_held)
    crowd_held_n = 0
    if animal.until_t > 0 and animal.me ~= nil and L.exists(animal.me) then
        pcall(vise.native.call, "TASK::CLEAR_PED_TASKS", "h,b->", animal.me, false)
    end
    animal.until_t = 0
    for _, c in pairs(looks) do
        coll_release(c)
    end
    table.clear(looks)
    table.clear(looks_order)
    if body.dirty then
        body_save()
    end
    if body.applied_any and body.applied_ped ~= nil and L.exists(body.applied_ped) then
        body_clear(body.applied_ped)
    end
    if reason == "removed" then
        if H.walk.ped ~= nil then
            H.walk_put(H.walk.ped, 0)
            H.walk.ped = nil
        end
        stop_all_playing(nil)
        if morph.orig ~= nil then
            -- the menu goes away: give the player their story character back
            local ok, done, msg = pcall(back_to_character, true)
            if not ok then
                L.log("model swap: back on unload failed: " .. L.err_text(done))
            else
                L.log("model swap: " .. tostring(msg))
            end
        end
    end
end

return S
