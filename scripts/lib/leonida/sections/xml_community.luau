--!strict
-- Leonida Menu (PC) - section "xml_community": XML Community Menu (v0.7, PS5 page 0xc3) and its
-- XML folders: Saved locations (0xc2), Saved outfits (0xf5), Garage (0xf6), Model favorites (0xf7)
-- with Favorites list (0xf8), Spooner maps (0xba) and Spooner vehicles (0xbb).
-- Spec: docs/v07/spec_v07.json (section "xml_community"); row table: docs/sections_v07/xml_community.md.
--
-- Where the files live. On PS5 every folder is /data/leonida/xml/<folder>/ with one .xml per file.
-- A VISE Luau script cannot create files: its only storage is scripts\.data\leonida_menu.json
-- (CORE_API.md section 1). So every folder is one key of that file, holding { ["<name>.xml"] = "<xml text>" }:
--   _xml_teleports, _xml_outfits, _xml_garage, _xml_model_favorites, _xml_spooner_maps, _xml_spooner_vehicles
-- The text is Leonida-style XML (the element names of the v0.7 writer, read from the loader's format
-- strings: <Teleports version="2"><Location name x y z heading/>, <Item hash variant/>, <Part hash/>,
-- <Model hash/>, <Placement> with <ModelHash>, <Type>, <PositionRotation>, <Attachment isAttached>,
-- <PedProperties>, <VehicleProperties neon>, <SpoonerAttachments>, <TowedBy> ...), written compact
-- (no indentation, no comment). The reader takes PS5 files as they are: paste the text of a PS5 .xml
-- file as a value of the folder's key (with the declaration and comment, indented or not) and it is
-- listed after "Reload folder". A PS5 teleports.xml with many <Location> entries is split into one
-- file per location the first time the folder is read (as the v0.7 helper moves teleports.xml).
-- VISE keeps the whole data file under 64 KiB, so every save checks the room left first.
--
-- Natives: only on the script tick (jobs / instant rows), literal and pcall-wrapped (CORE_API.md section 7).
-- Signatures are the ones the other sections already use on 1.0.2.1 (model_anim outfit collections,
-- vehicle mod items, fun spooner attachments, world teleports). Nothing here saves the game.
--
-- Cross-section helpers (all read at run time; every one is optional and has a fallback):
--   fun_lib (require "leonida/sections/fun_lib"): F.spawn_ped / F.spawn_object / F.spawn_vehicle
--     (spawn with a handle), F.combat.
--   L.fun.spooner_add(h, kind, name) puts spawned map entities into the Spooner database;
--     L.fun.spooner_entities() if fun exposes it, else fun_spooner's SP.list, else the core's
--     tracked tags "fun.sp.<kind>:<name>"; L.fun.bodyguards(), L.fun.spooner_selected(),
--     L.fun.spawn_guard(model) (else a plain group member is made).
--   L.shared.model_anim: change_model(name), favorites() / add_favorite(name) (else the
--     "_model_favs" store), preset_slots() (else the "_outfits" store), outfit_busy(),
--     anim_of(ped) / play_clip(ped, dict, clip, loop).
--   L.shared.teleport_to(x, y, z, heading) (world) else an own exact teleport.
-- This section publishes L.shared.xml (see the end of the file) so the Garage Menu can
-- "Export the 10 slots" into the garage folder and others can read / write XML files.

local S = {}

local L: any = nil

----------------------------------------------------------------------------- constants

-- Constants live in one table: the main chunk stays far below Luau's 200-local limit.
local K = {
    ZERO_H = string.rep("\0", 16),
    NO_ITEM = "0x0000000000000000",
    MAX_ROWS = 100, -- file rows a folder page shows ("More files not shown")
    MAX_FILES = 200, -- files a folder keeps
    STORE_SOFT_LIMIT = 58000, -- bytes; VISE refuses every write once the data file passes 64 KiB
    XML_BUDGET = 32768, -- bytes all XML folders together may take, so the other sections keep room to save
    MAX_ENTS = 64, -- entities in one map / build
    MAX_WORLD = 160, -- Spooner entities alive at once before a map / build spawn is refused
    MAX_ITEMS = 64, -- outfit items kept per outfit
    MAX_PARTS = 400, -- vehicle parts kept per car
    MAX_FAV_PEDS = 16, -- "Spawn as a ped" from favourites lists alive at once
    MAX_GUARDS = 10, -- fallback bodyguards alive at once
    FAV_MAX = 50, -- model_anim's favourites list size (model_anim.luau FAV_MAX)
    FAR_REF = 250, -- m: a map further away than this takes you there first

    TAG_PED = "xml.ped",
    TAG_GUARD = "fun.guard", -- the Bodyguard Menu adopts these on its next reload
    TAG_CAR = "xml.car",
    TAG_MAP = "xml.map",

    JASON = 0x072B3FF4, -- joaat("player_jason")
    LUCIA = 0xD058819F, -- joaat("player_lucia")
}

-- Outfit collection tags: clothes (VISE Menu kWardrobeStripTags, as fun_lib) and body parts
-- (VISE cookbook: a copy without its body takes the ped's head off, so the body is always kept).
local CLOTHES_TAGS = { "outfits", "hats", "eyewear", "masks", "shirts_full", "coats", "pants", "boots", "accessories", "jewelry" }
local BODY_TAGS = { "head", "heads", "eyes", "teeth", "skin", "hair", "hairstyles", "stubble" }

-- Slots the visual export leaves out: trackers, nitrous / boost and the performance parts
-- (vehicle.luau PERF_SLOTS, Kerosene's Full Upgrade set). CHANGELOG v0.7: "Performance, nitro and
-- invincibility are not part of this visual export."
local NOT_VISUAL: { [number]: boolean } = {}
for _, h in ipairs({
    0x8C570222, 0xCF237743, 0x1324C9DA, 0x3A25339A, 0x03BC4FB4, 0xE6DE018F, 0xDA2AA669, 0xFB1F80FF, 0xBA5DEDEE,
    0x235E97C9, 0x3BE36A74, 0x21637767, 0x895FE9CB, 0x3850B474, 0x8A9ADBB6, 0x53964537, 0x6D5207FA, 0x845694EE,
    0x2B3E2378, 0xEFF9F698,
}) do
    NOT_VISUAL[h] = true
end

-- Ped bones by name (fun_spooner's attachment bones; PS5 writes <Bone>name</Bone>).
local BONES = {
    { "SKEL_ROOT", 0 }, { "SKEL_Head", 31086 }, { "SKEL_Spine2", 24817 }, { "SKEL_L_Hand", 18905 },
    { "SKEL_R_Hand", 57005 }, { "SKEL_Pelvis", 11816 },
}

-- Row icons (spec_v07.json icon hashes). ui.luau draws opts.icon as a short glyph; the hash is kept in
-- opts.icon_hash and turned into a glyph by L.icon(hash) when the core offers one.
local IC = {
    main = "0xb6f927e2",
    teleport = "0x9d9cbba2",
    outfits = "0x3ac2abe4",
    garage = "0x79b23f08",
    favorites = "0xdf3c93",
    maps = "0xe698271c",
    vehicles = "0xa23926b0",
    save = "0xda8ec24d",
    cross = "0xde0c42fe",
    guard = "0xbc57ccc5",
    export = "0x86c04821",
    reload = "0x21eb8bdf",
}

----------------------------------------------------------------------------- small helpers

local function finite(v: any): boolean
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function trim(s: string): string
    return (string.match(s, "^%s*(.-)%s*$")) or ""
end

local function notify(msg: string)
    L.notify(msg)
end

-- The glyph hooks the other sections look for (none is in the core yet): L.icon_glyph("0x..."),
-- L.icon(number) / L.icon_for(number), or the map L.icons["0x..."].
local function icon_opts(o: any, hash: string?): any
    if hash ~= nil then
        o.icon_hash = hash
        local n = tonumber(string.sub(hash, 3), 16)
        local map = L.icons
        if type(map) == "table" and type(map[hash]) == "string" then
            o.icon = map[hash]
            return o
        end
        for _, hook in ipairs({ "icon_glyph", "icon", "icon_for" }) do
            local f = L[hook]
            if type(f) == "function" then
                local ok, g = pcall(f, if hook == "icon_glyph" then hash else n)
                if ok and type(g) == "string" and g ~= "" then
                    o.icon = g
                    break
                end
            end
        end
    end
    return o
end

-- "0x" + 16 upper-case hex digits, or nil
local function hex64(v: any): string?
    if type(v) ~= "string" then
        return nil
    end
    local d = string.match(v, "^%s*0[xX](%x+)%s*$")
    if d == nil or #d > 16 then
        return nil
    end
    d = string.upper(d)
    return "0x" .. string.rep("0", 16 - #d) .. d
end

local function u32_of(v: any): number?
    if type(v) == "number" and finite(v) then
        return math.floor(v) % 4294967296
    end
    if type(v) ~= "string" then
        return nil
    end
    local d = string.match(v, "^%s*0[xX](%x+)%s*$")
    if d ~= nil then
        if #d > 8 then
            d = string.sub(d, -8)
        end
        return tonumber(d, 16)
    end
    local n = tonumber(trim(v))
    if n ~= nil and finite(n) then
        return math.floor(n) % 4294967296
    end
    return nil
end

local function hex32(n: number): string
    return string.format("0x%08X", n % 4294967296)
end

local function num(v: any, decimals: number): string
    local x = if finite(v) then v else 0
    local s = string.format("%." .. tostring(decimals) .. "f", x)
    if string.match(s, "^%-0%.?0*$") then
        s = string.sub(s, 2)
    end
    return s
end

-- A model written in a file: a 64-bit hash, or a model name (PC files of older builds, hand edits).
local function model_ref(s: any): string?
    if type(s) ~= "string" then
        return nil
    end
    local h = hex64(s)
    if h ~= nil then
        if h == K.NO_ITEM then
            return nil
        end
        return h
    end
    local name = string.lower(trim(s))
    if string.match(name, "^[%w_%-]+$") ~= nil and #name <= 64 then
        return name
    end
    return nil
end

----------------------------------------------------------------------------- XML writer / reader

local ESC: { [string]: string } = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;", ["'"] = "&apos;" }
local UNESC: { [string]: string } = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'" }

local function esc(s: any): string
    return (string.gsub(tostring(s), "[&<>\"']", ESC))
end

local function unesc(s: string): string
    return (string.gsub(s, "&(#?%w+);", function(e: string): string?
        local named = UNESC[e]
        if named ~= nil then
            return named
        end
        local n: number? = nil
        if string.sub(e, 1, 2) == "#x" or string.sub(e, 1, 2) == "#X" then
            n = tonumber(string.sub(e, 3), 16)
        elseif string.sub(e, 1, 1) == "#" then
            n = tonumber(string.sub(e, 2))
        end
        if n ~= nil and n >= 32 and n < 127 then
            return string.char(n)
        end
        return nil
    end))
end

type Node = { tag: string, attr: { [string]: string }, kids: { Node }, text: string }

-- A small XML reader: elements, attributes (single or double quotes), text, comments, <?...?>,
-- <!...> and CDATA. Returns the first top-level element.
local function parse_xml(s: string): (Node?, string?)
    local root: Node = { tag = "#doc", attr = {}, kids = {}, text = "" }
    local stack: { Node } = { root }
    local pos = 1
    local n = #s
    local count = 0
    while pos <= n do
        local lt = string.find(s, "<", pos, true)
        local top = stack[#stack]
        if lt == nil then
            if #stack > 1 then
                top.text ..= string.sub(s, pos)
            end
            break
        end
        if lt > pos and #stack > 1 then
            top.text ..= string.sub(s, pos, lt - 1)
        end
        if string.sub(s, lt + 1, lt + 1) == "?" then
            local e = string.find(s, "?>", lt + 2, true)
            if e == nil then
                return nil, "unclosed <?"
            end
            pos = e + 2
        elseif string.sub(s, lt + 1, lt + 3) == "!--" then
            local e = string.find(s, "-->", lt + 4, true)
            if e == nil then
                return nil, "unclosed comment"
            end
            pos = e + 3
        elseif string.sub(s, lt + 1, lt + 8) == "![CDATA[" then
            local e = string.find(s, "]]>", lt + 9, true)
            if e == nil then
                return nil, "unclosed CDATA"
            end
            if #stack > 1 then
                top.text ..= string.sub(s, lt + 9, e - 1)
            end
            pos = e + 3
        elseif string.sub(s, lt + 1, lt + 1) == "!" then
            local e = string.find(s, ">", lt + 2, true)
            if e == nil then
                return nil, "unclosed <!"
            end
            pos = e + 1
        elseif string.sub(s, lt + 1, lt + 1) == "/" then
            local e = string.find(s, ">", lt + 2, true)
            if e == nil then
                return nil, "unclosed end tag"
            end
            local tag = trim(string.sub(s, lt + 2, e - 1))
            if #stack <= 1 then
                return nil, "</" .. tag .. "> without a start"
            end
            if top.tag ~= tag then
                return nil, "<" .. top.tag .. "> closed by </" .. tag .. ">"
            end
            table.remove(stack)
            pos = e + 1
        else
            -- start tag: its end is the first ">" outside quotes
            local j = lt + 1
            local e: number? = nil
            while true do
                local k = string.find(s, "[>\"']", j)
                if k == nil then
                    return nil, "unclosed tag"
                end
                local ch = string.sub(s, k, k)
                if ch == ">" then
                    e = k
                    break
                end
                local k2 = string.find(s, ch, k + 1, true)
                if k2 == nil then
                    return nil, "unclosed quote"
                end
                j = k2 + 1
            end
            local stop = e :: number
            local body = string.sub(s, lt + 1, stop - 1)
            local self_close = string.sub(body, -1) == "/"
            if self_close then
                body = string.sub(body, 1, -2)
            end
            local tag = string.match(body, "^([%w_:%.%-]+)")
            if tag == nil then
                return nil, "bad tag"
            end
            local node: Node = { tag = tag, attr = {}, kids = {}, text = "" }
            for k, _q, v in string.gmatch(body, "([%w_:%.%-]+)%s*=%s*([\"'])(.-)%2") do
                node.attr[k] = unesc(v)
            end
            table.insert(top.kids, node)
            if not self_close then
                table.insert(stack, node)
            end
            pos = stop + 1
            count += 1
            if count > 6000 then
                return nil, "too many elements"
            end
        end
    end
    local first = root.kids[1]
    if first == nil then
        return nil, "no element"
    end
    return first, nil
end

local function kid(nd: Node?, tag: string): Node?
    if nd == nil then
        return nil
    end
    local low = string.lower(tag)
    for _, k in ipairs(nd.kids) do
        if string.lower(k.tag) == low then
            return k
        end
    end
    return nil
end

local function kids(nd: Node?, tag: string): { Node }
    local out = {}
    if nd == nil then
        return out
    end
    local low = string.lower(tag)
    for _, k in ipairs(nd.kids) do
        if string.lower(k.tag) == low then
            table.insert(out, k)
        end
    end
    return out
end

local function ntext(nd: Node?): string?
    if nd == nil then
        return nil
    end
    return unesc(trim(nd.text))
end

local function ktext(nd: Node?, tag: string): string?
    return ntext(kid(nd, tag))
end

local function knum(nd: Node?, tag: string): number?
    local t = ktext(nd, tag)
    local v = if t ~= nil then tonumber(t) else nil
    if v ~= nil and finite(v) then
        return v
    end
    return nil
end

local function kbool(nd: Node?, tag: string): boolean?
    local t = ktext(nd, tag)
    if t == nil then
        return nil
    end
    t = string.lower(t)
    return t == "true" or t == "1" or t == "yes"
end

local function attr_num(nd: Node?, name: string): number?
    if nd == nil then
        return nil
    end
    local a = nd.attr[name]
    if a == nil then
        -- attribute names are case-insensitive here (hand-made files)
        local low = string.lower(name)
        for k, v in pairs(nd.attr) do
            if string.lower(k) == low then
                a = v
                break
            end
        end
    end
    local v = if a ~= nil then tonumber(a) else nil
    if v ~= nil and finite(v) then
        return v
    end
    return nil
end

-- every element `tag` under nd (depth first), never looking inside `skip` elements
local function find_all(nd: Node, tag: string, out: { Node }, skip: string?, depth: number?)
    local d = depth or 0
    if d > 24 then
        return
    end
    local low = string.lower(tag)
    local sk = if skip ~= nil then string.lower(skip) else nil
    for _, k in ipairs(nd.kids) do
        local kt = string.lower(k.tag)
        if kt == low then
            table.insert(out, k)
        end
        if kt ~= sk then
            find_all(k, tag, out, skip, d + 1)
        end
    end
end

----------------------------------------------------------------------------- data file (folders)

type Folder = {
    id: string,
    key: string,
    page_id: string,
    more: string,
    max_bytes: number,
    files: { [string]: string }?,
    file_rows: { any },
    mode_row: any,
    name_row: any,
    confirm_file: string?,
    confirm_until: number,
    migrated: boolean,
    on_file: any,
}

local FOLDERS: { [string]: Folder } = {}
local folder_order: { string } = {}

local function new_folder(id: string, page_id: string, more: string, max_bytes: number): Folder
    local fd: Folder = {
        id = id,
        key = "xml_" .. id,
        page_id = page_id,
        more = more,
        max_bytes = max_bytes,
        files = nil,
        file_rows = {},
        mode_row = nil,
        name_row = nil,
        confirm_file = nil,
        confirm_until = 0,
        migrated = false,
        on_file = nil,
    }
    FOLDERS[id] = fd
    table.insert(folder_order, id)
    return fd
end

local function read_folder(fd: Folder, fresh: boolean?): { [string]: string }
    if not fresh and fd.files ~= nil then
        return fd.files :: { [string]: string }
    end
    local ok, v = pcall(L.store_get, fd.key)
    local out: { [string]: string } = {}
    if ok and type(v) == "table" then
        -- every file is kept (a hand-filled folder may hold more than MAX_FILES): dropping some here
        -- would delete them at the next write; only the page shows at most MAX_ROWS
        for k, x in pairs(v) do
            if type(k) == "string" and type(x) == "string" and #x > 0 then
                out[k] = x
            end
        end
    end
    fd.files = out
    return out
end

-- Rough JSON size of a value (VISE writes the file compact).
local function jsize(v: any, depth: number): number
    local t = type(v)
    if t == "string" then
        local _, n = string.gsub(v, "[%c\"\\]", "")
        return #v + 2 + n * 5
    elseif t == "number" then
        return 22
    elseif t == "boolean" then
        return 5
    elseif t == "table" then
        if depth > 10 then
            return 0
        end
        local s = 2
        for k, x in pairs(v) do
            s += jsize(tostring(k), depth + 1) + 2 + jsize(x, depth + 1)
        end
        return s
    end
    return 4
end

-- The data file's size without one key.
local function store_bytes(except_key: string): number
    local st = vise.storage
    if type(st) ~= "table" then
        return 0
    end
    local okk, keys = pcall(st.keys)
    if not okk or type(keys) ~= "table" then
        return 0
    end
    local total = 2
    for _, k in ipairs(keys) do
        if k ~= except_key then
            local okg, v = pcall(st.get, k)
            if okg then
                total += jsize(k, 0) + 2 + jsize(v, 0)
            end
        end
    end
    return total
end

local function write_folder(fd: Folder, files: { [string]: string }): (boolean, string?)
    local count = 0
    for _ in pairs(files) do
        count += 1
    end
    local old = fd.files
    local old_size = if old ~= nil then jsize(old, 0) else 0
    local old_count = 0
    if old ~= nil then
        for _ in pairs(old) do
            old_count += 1
        end
    end
    local new_size = jsize(files, 0)
    if count > K.MAX_FILES and count > old_count then
        return false, string.format("The folder is full (%d files): delete some first", K.MAX_FILES)
    end
    if new_size > old_size then
        -- the XML folders share one budget, so settings, garage banks and favourites can still be saved
        local xml_total = new_size
        for _, id in ipairs(folder_order) do
            local other = FOLDERS[id]
            if other ~= nil and other ~= fd then
                local okg, v = pcall(L.store_get, other.key)
                if okg and type(v) == "table" then
                    xml_total += jsize(v, 0)
                end
            end
        end
        if xml_total > K.XML_BUDGET then
            return false, string.format("XML files are full (%d KB for all folders): delete some first", math.floor(K.XML_BUDGET / 1024))
        end
        local others = store_bytes("_" .. fd.key)
        if others + jsize("_" .. fd.key, 0) + 2 + new_size > K.STORE_SOFT_LIMIT then
            return false, "The menu data file is full (64 KB): delete some XML files"
        end
    end
    local value: any = if count == 0 then nil else files
    local ok, done = pcall(L.store_set, fd.key, value)
    if not ok or done ~= true then
        L.log("xml: write of " .. fd.key .. " refused: " .. (if ok then "storage" else L.err_text(done)))
        return false, "Not saved: the menu data file can't be written (see vise.log)"
    end
    fd.files = files
    return true, nil
end

local function display(file: string): string
    return (string.gsub(file, "%.[xX][mM][lL]$", ""))
end

local function clean_name(s: any): string
    local t = string.gsub(tostring(s or ""), "[^%w%s%-_%.%(%)]", "_")
    t = trim((string.gsub(t, "%s+", " ")))
    t = string.gsub(t, "^%.+", "")
    if #t > 40 then
        t = trim(string.sub(t, 1, 40))
    end
    if #t == 0 then
        t = "Unnamed"
    end
    return t
end

-- "<name>.xml", or "<name> (2).xml" ... when the name is taken (PS5: "%s_by_%s (%d).xml")
local function unique_file(files: { [string]: string }, name: string, keep: string?): string
    local base = clean_name(name)
    local f = base .. ".xml"
    local n = 2
    while files[f] ~= nil and f ~= keep and n < 1000 do
        f = base .. " (" .. tostring(n) .. ").xml"
        n += 1
    end
    return f
end

local function sorted_files(files: { [string]: string }): { string }
    local names = {}
    for k in pairs(files) do
        table.insert(names, k)
    end
    table.sort(names, function(a: string, b: string): boolean
        local la, lb = string.lower(a), string.lower(b)
        if la == lb then
            return a < b
        end
        return la < lb
    end)
    return names
end

local function next_number(files: { [string]: string }, prefix: string): number
    local n = 1
    for k in pairs(files) do
        local d = string.match(k, "^" .. prefix .. " (%d+)")
        local v = if d ~= nil then tonumber(d) else nil
        if v ~= nil and v >= n then
            n = v + 1
        end
    end
    return n
end

-- Writes one file (new name unless `replace` names the file to overwrite). Returns ok, file or reason.
local function save_file(fd: Folder, name: string, xml: string, replace: string?): (boolean, string)
    if #xml > fd.max_bytes then
        return false, string.format("Too big for the menu data file (%d KB, at most %d KB)", math.ceil(#xml / 1024), math.floor(fd.max_bytes / 1024))
    end
    local files = table.clone(read_folder(fd, true))
    local file = replace or unique_file(files, name, nil)
    files[file] = xml
    local ok, why = write_folder(fd, files)
    if not ok then
        return false, why or "Not saved"
    end
    L.log(string.format("xml: %s: wrote %s (%d bytes)", fd.id, file, #xml))
    return true, file
end

local function delete_file(fd: Folder, file: string): (boolean, string?)
    local files = table.clone(read_folder(fd, true))
    if files[file] == nil then
        return false, "That file is not in the folder any more: Reload folder"
    end
    files[file] = nil
    return write_folder(fd, files)
end

-- Renames a file; the name="..." of its root element follows.
local function rename_file(fd: Folder, file: string, new_name: string): (boolean, string?)
    local files = table.clone(read_folder(fd, true))
    local xml = files[file]
    if xml == nil then
        return false, "Rename failed. Reload folder"
    end
    local target = unique_file(files, new_name, file)
    local clean = clean_name(new_name)
    local s, e = string.find(xml, "<[%w_:%.%-]+[^>]*>")
    -- the first element that is not <?...?> / <!...>
    local pos = 1
    while s ~= nil do
        local head = string.sub(xml, s :: number, e :: number)
        if string.sub(head, 2, 2) ~= "?" and string.sub(head, 2, 2) ~= "!" then
            local new_head: string
            local quoted = "\"" .. (string.gsub(esc(clean), "%%", "%%%%")) .. "\""
            if string.find(head, "%sname%s*=%s*\"[^\"]*\"") then
                new_head = string.gsub(head, "(%sname%s*=%s*)\"[^\"]*\"", "%1" .. quoted, 1)
            elseif string.find(head, "%sname%s*=%s*'[^']*'") then
                -- hand-made / PS5 files may quote with ' (the reader takes both)
                new_head = string.gsub(head, "(%sname%s*=%s*)'[^']*'", "%1" .. quoted, 1)
            else
                new_head = string.gsub(head, "^(<[%w_:%.%-]+)", "%1 name=" .. quoted, 1)
            end
            xml = string.sub(xml, 1, (s :: number) - 1) .. new_head .. string.sub(xml, (e :: number) + 1)
            break
        end
        pos = (e :: number) + 1
        s, e = string.find(xml, "<[%w_:%.%-]+[^>]*>", pos)
    end
    files[file] = nil
    files[target] = xml
    local ok, why = write_folder(fd, files)
    if ok then
        L.log("xml: renamed " .. file .. " to " .. target)
    end
    return ok, why
end

----------------------------------------------------------------------------- text box ("Location name" ...)

local pending: any = nil -- what the open name box is for

-- Opens the core's text box on a hidden input row of the page (its label is the box title),
-- the same way the core opens it for an input row.
local function ask_name(fd: Folder, default: string, ctx: any)
    local st = L.state
    if type(st) ~= "table" or fd.name_row == nil then
        notify("Not possible right now")
        return
    end
    pending = ctx
    st.textbox = { row = fd.name_row, text = string.sub(default, 1, 32) }
    local I = L.input
    if type(I) == "table" then
        if type(I.settle) == "function" then
            pcall(I.settle)
        end
        if type(I.settle_typing) == "function" then
            pcall(I.settle_typing)
        end
    end
end

----------------------------------------------------------------------------- shared lookups

local function fun_lib(): any
    local ok, F = pcall(require, "leonida/sections/fun_lib")
    if ok and type(F) == "table" then
        if F.L == nil then
            F.L = L
        end
        return F
    end
    return nil
end

local function spooner_module(): any
    local ok, SP = pcall(require, "leonida/sections/fun_spooner")
    if ok and type(SP) == "table" and type(SP.list) == "table" then
        return SP
    end
    return nil
end

local function model_api(): any
    local sh = L.shared
    if type(sh) == "table" and type(sh.model_anim) == "table" then
        return sh.model_anim
    end
    return nil
end

local function call_opt(t: any, name: string, ...: any): (boolean, any)
    if type(t) ~= "table" or type(t[name]) ~= "function" then
        return false, nil
    end
    local ok, r = pcall(t[name], ...)
    if not ok then
        L.log_once("xml-api-" .. name, "xml: " .. name .. " failed: " .. L.err_text(r))
        return false, nil
    end
    return true, r
end

local function model_of(e: string): string?
    local ok, m = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", e)
    if ok then
        local h = hex64(m)
        if h ~= nil and h ~= K.NO_ITEM then
            return h
        end
    end
    return nil
end

local function is_ped(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_PED", "h->b", e)
    return ok and yes == true
end

local function is_vehicle(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_VEHICLE", "h->b", e)
    return ok and yes == true
end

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

-- The other protagonist's ped (PLAYER::_GET_PARTNER_PED, else Jason's / Lucia's ped that is not you).
local function other_protagonist(): string?
    local me = L.ped()
    local okp, pp = call_opt(model_api(), "partner_ped")
    if okp and type(pp) == "string" and L.exists(pp) and pp ~= me then
        return pp
    end
    local ok, p = pcall(vise.native.call, "PLAYER::_GET_PARTNER_PED", "->h")
    if ok and L.exists(p) and p ~= me then
        return p
    end
    for _, ch in ipairs({ K.JASON, K.LUCIA }) do
        local sp = story_ped(ch)
        if sp ~= nil and sp ~= me then
            return sp
        end
    end
    return nil
end

local function guards_api(): any
    local sh = L.shared
    if type(sh) == "table" and type(sh.guards) == "table" then
        return sh.guards
    end
    if type(L.fun) == "table" and type(L.fun.guards) == "table" then
        return L.fun.guards
    end
    return nil
end

-- Every living bodyguard, numbered 1..n (the Bodyguard Menu's own order).
local function bodyguards(): { string }
    local ok, list = call_opt(guards_api(), "all")
    if not ok then
        ok, list = call_opt(L.fun, "bodyguards")
    end
    if not ok then
        ok, list = call_opt(L.shared, "bodyguards")
    end
    local out = {}
    if ok and type(list) == "table" then
        for _, h in ipairs(list) do
            if type(h) == "string" and L.exists(h) then
                table.insert(out, h)
            end
        end
    end
    return out
end

local function spooner_selected(): string?
    local ok, h = call_opt(L.fun, "spooner_selected")
    if not ok then
        ok, h = call_opt(L.shared, "spooner_selected")
    end
    if ok and type(h) == "string" and L.exists(h) then
        return h
    end
    return nil
end

----------------------------------------------------------------------------- rotation units

-- GET_ENTITY_ROTATION's unit on this build, learnt once like fun_spooner does (0 unknown, 1 degrees, 2 radians)
local rot_units = 0

local function learn_units(h: string?)
    if rot_units ~= 0 or h == nil then
        return
    end
    local okh, hd = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEADING", "h->f32", h)
    local okr, _rx, _ry, rz = pcall(vise.native.call, "ENTITY::GET_ENTITY_ROTATION", "h,i32->v3", h, 2)
    if not okh or not okr or not finite(hd) or not finite(rz) or math.abs(hd) < 0.3 then
        return
    end
    if math.abs(hd) > 6.4 or math.abs(rz) > 6.4 then
        rot_units = 1
    elseif math.abs(rz - hd) < 0.03 then
        rot_units = 2
    end
end

local function to_ent(deg: number): number
    return if rot_units == 1 then deg else math.rad(deg)
end

local function from_ent(v: number): number
    return if rot_units == 1 then v else math.deg(v)
end

local function rot_deg(h: string): (number, number, number)
    learn_units(h)
    local ok, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_ROTATION", "h,i32->v3", h, 2)
    if ok and finite(x) and finite(y) and finite(z) then
        return from_ent(x), from_ent(y), from_ent(z)
    end
    return 0, 0, 0
end

local function set_rot_deg(h: string, p: number, r: number, y: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_ROTATION", "h,v3,i32,b->", h, to_ent(p), to_ent(r), to_ent(y), 2, true)
end

local function freeze(e: string, on: boolean)
    pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", e, on)
end

----------------------------------------------------------------------------- teleport

local function put(e: string, x: number, y: number, z: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", e, x, y, z, false, false, false, 0.0)
end

local tp_busy = false
local tp_entity: string? = nil -- held (frozen) by a teleport in progress; on_unload lets it go

-- Teleports you (and your vehicle) to a saved spot: the World section's teleport when it offers one,
-- else held at the spot until its collision has loaded (3 s at most), then let go. Job only.
local function teleport(x: number, y: number, z: number, heading: number?): (boolean, string?)
    local sh = L.shared
    if type(sh) == "table" and type(sh.teleport_to) == "function" then
        local ok, done, why = pcall(sh.teleport_to, x, y, z, heading)
        if ok and done ~= nil then
            return done == true, why
        end
    end
    if tp_busy then
        return false, "busy, try again"
    end
    local ped = L.ped()
    if ped == nil then
        return false, "No player"
    end
    local veh = L.vehicle(ped)
    local e = veh or ped
    tp_busy = true
    tp_entity = e
    local ok, err = pcall(function()
        freeze(e, true)
        put(e, x, y, z + 0.3)
        if heading ~= nil then
            pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", e, heading)
        end
        local waited = 0
        while waited < 3000 do
            L.wait(0)
            waited += 33
            if not L.exists(e) then
                break
            end
            pcall(vise.native.call, "STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", x, y, z)
            put(e, x, y, z + 0.3)
            local okc, loaded = pcall(vise.native.call, "ENTITY::HAS_COLLISION_LOADED_AROUND_ENTITY", "h->b", e)
            if waited >= 250 and okc and loaded == true then
                break
            end
        end
        if L.exists(e) then
            freeze(e, false)
            pcall(vise.native.call, "ENTITY::SET_ENTITY_VELOCITY", "h,v3->", e, 0.0, 0.0, 0.0)
            if veh ~= nil then
                pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,b,i32,b->b", veh, true, 0, true)
            end
        end
    end)
    tp_busy = false
    tp_entity = nil
    if not ok then
        if L.exists(e) then
            freeze(e, false)
        end
        L.log("xml: teleport failed: " .. L.err_text(err))
        return false, "Not possible right now"
    end
    return true, nil
end

----------------------------------------------------------------------------- outfit collections

local function as_i32(c: number): number
    if c >= 2147483648 then
        return c - 4294967296
    end
    return c
end

local function coll_new(): number?
    local ok, c = pcall(vise.native.call, "MISC::_REQUEST_OUTFIT_COLLECTION", "->u32")
    if ok and type(c) == "number" and c ~= 0 and (c % 65536) ~= 65535 then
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

-- every item, each as "0x<variant 8><item 8>"
local function coll_items(c: number): { string }
    local out = {}
    for i = 0, 255 do
        local ok, item = pcall(vise.native.call, "VISE::_GET_OUTFIT_COLLECTION_ITEM", "i32,i32->u64", c, i)
        local h = if ok then hex64(item) else nil
        if h == nil or h == K.NO_ITEM then
            break
        end
        table.insert(out, h)
    end
    return out
end

local function coll_insert(c: number, item: string): boolean
    local ok, done = pcall(vise.native.call, "MISC::_INSERT_OUTFIT_COLLECTION_ITEM", "i32,u64->b", c, item)
    return ok and done == true
end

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

-- The items of `items` that are body parts (head, skin, hair ...): found by their own tags.
local function body_set(items: { string }): { [string]: boolean }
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
    coll_release(c)
    for _, it in ipairs(items) do
        if not left[it] then
            out[it] = true
        end
    end
    return out
end

local function equipped_outfit(p: string): number
    local ok, o = pcall(vise.native.call, "PED::_GET_EQUIPPED_OUTFIT_FOR_PED", "h->u32", p)
    if ok and type(o) == "number" then
        return o
    end
    return 0
end

-- Asks for a model's outfit so the game loads its pieces (an outfit collection only takes loaded
-- pieces). Returns the request to release later, or nil. Job only.
local function request_base(model: string?, outfit: number?): string?
    local m = if model ~= nil then hex64(model) else nil
    if m == nil or outfit == nil or outfit == 0 then
        return nil
    end
    local ok, req = pcall(vise.native.call, "VISE::_REQUEST_MODEL_OUTFIT", "u64,u32->h", m, outfit)
    if not ok or type(req) ~= "string" or req == K.ZERO_H then
        return nil
    end
    local waited = 0
    while waited <= 8000 do
        local okl, yes = pcall(vise.native.call, "MISC::_HAS_OUTFIT_REQUEST_LOADED", "h->b", req)
        if okl and yes == true then
            break
        end
        L.wait(50)
        waited += 50
    end
    return req
end

local function release_request(req: string?)
    if req ~= nil then
        pcall(vise.native.call, "MISC::_RELEASE_OUTFIT_REQUEST", "h->", req)
    end
end

-- Loads a collection's look and puts it on the ped (job only). Always releases `c`.
local function apply_coll(p: string, c: number): (boolean, string?)
    local ok, taken = pcall(vise.native.call, "VISE::_LOAD_OUTFIT_COLLECTION", "i32->b", c)
    if not ok or taken ~= true then
        coll_release(c)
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
    coll_release(c)
    if not done then
        return false, "Not possible right now"
    end
    return true, nil
end

type Outfit = { model: string?, base: number, items: { string } }

-- The outfit a ped wears now (job only).
local function outfit_of(p: string): Outfit?
    local c = coll_copy(p)
    if c == nil then
        return nil
    end
    local items = coll_items(c :: number)
    coll_release(c)
    if #items == 0 then
        return nil
    end
    while #items > K.MAX_ITEMS do
        table.remove(items)
    end
    return { model = model_of(p), base = equipped_outfit(p), items = items }
end

local outfit_busy = false

-- "Outfit loading waits for the previous outfit change to finish" (CHANGELOG v0.7).
local function wait_outfit_free(): boolean
    local waited = 0
    while waited <= 15000 do
        local other = false
        local ok, b = call_opt(model_api(), "outfit_busy")
        if ok and b == true then
            other = true
        end
        if not outfit_busy and not other then
            return true
        end
        L.wait(100)
        waited += 100
    end
    return false
end

-- Puts a saved outfit on a ped (job only). Same model: exactly as saved. Another model: the pieces
-- this character can wear go on, its own body, face and hair stay (CHANGELOG v0.7, Game Ready Outfits).
local function dress(p: string, o: Outfit): (boolean, string?)
    if not wait_outfit_free() then
        return false, "busy, try again"
    end
    outfit_busy = true
    local ok, done, why = pcall(function(): (boolean, string?)
        local pm = model_of(p)
        -- the file's model as a hash (a name written by hand or by an older build is hashed first)
        local om: string? = nil
        if o.model ~= nil then
            om = hex64(o.model) or hex64(L.model_hash(o.model :: string))
        end
        local req = request_base(om, o.base)
        if om == nil or pm == nil or pm == om then
            local c = coll_new()
            if c == nil then
                release_request(req)
                return false, "Not possible right now"
            end
            local refused = 0
            for _, it in ipairs(o.items) do
                if not coll_insert(c :: number, it) then
                    refused += 1
                end
            end
            if refused > 0 then
                L.log(string.format("xml outfit: %d of %d pieces not loaded by the game", refused, #o.items))
            end
            local r1, r2 = apply_coll(p, c :: number)
            L.wait(200)
            release_request(req)
            return r1, r2
        end
        local mine = coll_copy(p)
        if mine == nil then
            release_request(req)
            return false, "Not possible right now"
        end
        local my_body = body_set(coll_items(mine :: number))
        for _, tag in ipairs(CLOTHES_TAGS) do
            coll_remove_tag(mine :: number, tag)
        end
        local now_in: { [string]: boolean } = {}
        for _, it in ipairs(coll_items(mine :: number)) do
            now_in[it] = true
        end
        for it in pairs(my_body) do
            if not now_in[it] then
                coll_insert(mine :: number, it)
            end
        end
        local their_body = body_set(o.items)
        local n = 0
        for _, it in ipairs(o.items) do
            if not their_body[it] and coll_insert(mine :: number, it) then
                n += 1
            end
        end
        if n == 0 then
            coll_release(mine)
            release_request(req)
            return false, "Nothing of this outfit fits this character"
        end
        local r1, r2 = apply_coll(p, mine :: number)
        L.wait(200)
        release_request(req)
        return r1, r2
    end)
    outfit_busy = false
    if not ok then
        L.log("xml outfit: failed: " .. L.err_text(done))
        return false, "Not possible right now"
    end
    return done == true, why
end

local function outfit_items_xml(o: Outfit, indent: string): string
    local parts = {}
    for _, it in ipairs(o.items) do
        local d = string.sub(it, 3)
        table.insert(parts, string.format('%s<Item hash="0x%s" variant="0x%s"/>', indent, string.sub(d, 9, 16), string.sub(d, 1, 8)))
    end
    return table.concat(parts)
end

local function outfit_xml(name: string, o: Outfit): string
    local head = '<Outfit version="1" name="' .. esc(name) .. '"'
    if o.model ~= nil then
        head ..= ' model="' .. esc(o.model) .. '"'
    end
    head ..= ' base="' .. hex32(o.base) .. '">'
    return head .. outfit_items_xml(o, "") .. "</Outfit>"
end

-- <Item hash variant/> children of `nd` (PS5 writes hash and variant as 32-bit hex).
local function items_from(nd: Node?): { string }
    local out = {}
    if nd == nil then
        return out
    end
    local list = {}
    find_all(nd, "Item", list, nil)
    for _, it in ipairs(list) do
        local h = u32_of(it.attr.hash or it.attr.Hash)
        local v = u32_of(it.attr.variant or it.attr.Variant) or 0
        if h ~= nil and h ~= 0 then
            table.insert(out, string.format("0x%08X%08X", v, h))
            if #out >= K.MAX_ITEMS then
                break
            end
        end
    end
    return out
end

local function outfit_from(root: Node): Outfit?
    local o: Outfit = { model = nil, base = 0, items = items_from(root) }
    o.model = model_ref(root.attr.model)
    local m = kid(root, "Model")
    if o.model == nil and m ~= nil then
        o.model = model_ref(m.attr.hash or m.attr.name or ntext(m))
    end
    o.base = u32_of(root.attr.base) or 0
    if #o.items == 0 then
        return nil
    end
    return o
end

----------------------------------------------------------------------------- vehicles (visual export)

local function out_ptr(out: buffer): number
    return buffer.readu32(out, 4) * 4294967296 + buffer.readu32(out, 0)
end

-- A script array of u32 (count at +0x08, element size at +0x10, elements from +0x28; vehicle.luau).
-- Copied in the same tick as the native (the game frees it at the next wait).
local function read_u32_array(addr: number): { number }?
    if addr < 65536 then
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
    if n > 65536 or (es ~= 4 and es ~= 8) then
        L.log_once("xml-array-layout", string.format("xml: unexpected script array (count %d, size %d)", n, es))
        return nil
    end
    if n > 4096 then
        -- a big kit is cut, not dropped (vehicle_spawn's read_array does the same)
        n = 4096
    end
    local total = n * es
    local off = 0
    while off < total do
        local len = math.min(4096 - (4096 % es), total - off)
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

local function item_slot(item: number): number?
    local ok, r = pcall(vise.native.call, "VEHICLE::_GET_VEHICLE_MOD_ITEM_SLOT", "u32->u32", item)
    if ok and type(r) == "number" and r ~= 0 and r ~= 0xFFFFFFFF then
        return r
    end
    return nil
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

-- The parts fitted to a car's visual slots (job only: waits between batches).
local function visual_parts(v: string): { number }
    local out = buffer.create(16)
    local ok = pcall(vise.native.call, "VEHICLE::_GET_MOD_KIT_ITEMS", "h,buf->b", v, out)
    if not ok then
        return {}
    end
    local items = read_u32_array(out_ptr(out))
    if items == nil then
        return {}
    end
    local slots: { number } = {}
    local seen: { [number]: boolean } = {}
    for i, item in ipairs(items) do
        if i > 2048 then
            break
        end
        local s = item_slot(item)
        if s ~= nil and not seen[s] then
            seen[s] = true
            table.insert(slots, s)
        end
        if i % 200 == 0 then
            L.wait(0)
        end
    end
    local parts = {}
    for i, s in ipairs(slots) do
        if not NOT_VISUAL[s] and L.exists(v) then
            local it = slot_item(v, s)
            if it ~= nil and it ~= 0 then
                table.insert(parts, it)
                if #parts >= K.MAX_PARTS then
                    break
                end
            end
        end
        if i % 100 == 0 then
            L.wait(0)
        end
    end
    return parts
end

-- Fits saved parts the way the mod shop does: what is in the slot off first, then the part on.
local function apply_parts(v: string, parts: { number }): number
    local n = 0
    for i, item in ipairs(parts) do
        if not L.exists(v) then
            break
        end
        local slot = item_slot(item)
        if slot ~= nil and not NOT_VISUAL[slot] then
            local cur = slot_item(v, slot)
            if cur ~= item then
                if cur ~= nil and cur ~= 0 then
                    pcall(vise.native.call, "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", v, cur)
                end
                pcall(vise.native.call, "VEHICLE::_ADD_MOD_ITEM_TO_VEHICLE", "h,u32,b->", v, item, false)
                n += 1
            end
        end
        if i % 40 == 0 then
            L.wait(0)
        end
    end
    return n
end

local function dirt_of(v: string): number
    local ok, d = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_DIRT_LEVEL", "h->f32", v)
    if ok and finite(d) then
        return math.clamp(d, 0, 1)
    end
    return 0
end

local function vehicle_props_xml(v: string): string
    local parts = visual_parts(v)
    local t = { '<VehicleProperties neon="0">', "<Dirt>", num(dirt_of(v), 2), "</Dirt>" }
    for _, p in ipairs(parts) do
        table.insert(t, '<Part hash="' .. hex32(p) .. '"/>')
    end
    table.insert(t, "</VehicleProperties>")
    return table.concat(t)
end

type CarData = { model: string?, parts: { number }, dirt: number? }

local function car_props_from(vp: Node?, into: CarData)
    if vp == nil then
        return
    end
    for _, p in ipairs(kids(vp, "Part")) do
        local h = u32_of(p.attr.hash or p.attr.Hash)
        if h ~= nil and h ~= 0 and #into.parts < K.MAX_PARTS then
            table.insert(into.parts, h)
        end
    end
    local d = knum(vp, "Dirt") or attr_num(vp, "dirt")
    if d ~= nil then
        into.dirt = math.clamp(d, 0, 1)
    end
end

-- The car of a garage file / build: <Model hash/> (or model="..." / <ModelHash>), the parts of its
-- <VehicleProperties> (or loose <Part> children), outside <SpoonerAttachments>.
local function car_from(root: Node): CarData
    local c: CarData = { model = model_ref(root.attr.model), parts = {}, dirt = nil }
    local m = kid(root, "Model")
    if c.model == nil and m ~= nil then
        c.model = model_ref(m.attr.hash or m.attr.name or ntext(m))
    end
    if c.model == nil then
        c.model = model_ref(ktext(root, "ModelHash"))
    end
    car_props_from(kid(root, "VehicleProperties"), c)
    if #c.parts == 0 then
        car_props_from(root, c)
    end
    return c
end

local function vehicle_xml(v: string, name: string): string?
    local model = model_of(v)
    if model == nil then
        return nil
    end
    return '<Vehicle version="1" name="' .. esc(name) .. '"><Model hash="' .. model .. '"/>' .. vehicle_props_xml(v) .. "</Vehicle>"
end

local function config_on(key: string): boolean
    local C = L.config
    if type(C) ~= "table" or type(C.row) ~= "function" then
        return false
    end
    local ok, row = pcall(C.row, key)
    return ok and type(row) == "table" and row.value == true
end

-- Spawns a car in front of you (Spawn inside / Delete previous spawn follow the Spawn Options rows)
-- and fits the saved look. Job only.
local function spawn_car(c: CarData, label: string): string?
    local vg = L.veh_garage
    if type(vg) == "table" and type(vg.spawn) == "function" and c.model ~= nil then
        local ok, h = pcall(vg.spawn, { m = c.model, n = label, d = (c.dirt or 0) * 100, i = c.parts })
        if ok and type(h) == "string" and L.exists(h) then
            L.log(string.format("xml garage: spawned %s through the garage (%d parts)", tostring(c.model), #c.parts))
            return h
        end
        if not ok then
            L.log("xml garage: veh_garage.spawn failed: " .. L.err_text(h))
        end
        return nil
    end
    local F = fun_lib()
    local ped = L.ped()
    if F == nil or type(F.spawn_vehicle) ~= "function" or ped == nil then
        notify("Not possible right now")
        return nil
    end
    if c.model == nil then
        notify("This file has no model")
        return nil
    end
    local anchor = L.vehicle(ped) or ped
    local ax, ay, az = L.coords(anchor)
    local hd = L.heading(anchor) or 0
    if ax == nil or ay == nil or az == nil then
        notify("Not possible right now")
        return nil
    end
    local dist = if anchor ~= ped then 9 else 6
    local sx, sy, sz = ax - math.sin(hd) * dist, ay + math.cos(hd) * dist, az + 0.5
    pcall(vise.native.call, "STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", sx, sy, sz)
    local v, why = F.spawn_vehicle(c.model, sx, sy, sz, hd)
    if v == nil then
        notify(label .. ": " .. tostring(why))
        return nil
    end
    L.track(v, K.TAG_CAR, false) -- at once, so a failure or a reload below never leaves it untracked
    -- the game fits a new vehicle's default parts over its first ticks (VISE Menu: wait 4 ticks)
    for _ = 1, 4 do
        L.wait(0)
    end
    if not L.exists(v) then
        return nil
    end
    local n = apply_parts(v, c.parts)
    if c.dirt ~= nil then
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DIRT_LEVEL", "h,f32->", v, c.dirt)
    end
    if config_on("deletePreviousSpawn") then
        local now_in = L.vehicle()
        for _, old in ipairs(L.tracked(K.TAG_CAR)) do
            if old ~= v and old ~= now_in then
                L.delete(old)
                L.untrack(old)
            end
        end
    end
    if config_on("spawnInside") and L.exists(v) then
        pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", ped, v, -1)
    end
    L.log(string.format("xml garage: spawned %s, %d of %d parts fitted", tostring(c.model), n, #c.parts))
    return v
end

----------------------------------------------------------------------------- spooner entities

type SEnt = { h: string, kind: string, name: string, ent: any }

local function kind_of(h: string, given: any): string
    if given == "ped" or given == "veh" or given == "prop" then
        return given
    end
    if is_ped(h) then
        return "ped"
    elseif is_vehicle(h) then
        return "veh"
    end
    return "prop"
end

-- Every Spooner entity that still exists (fun's API, else its module list, else the core's tags).
local function spooner_list(): { SEnt }
    local out: { SEnt } = {}
    local ok, list = call_opt(L.fun, "spooner_entities")
    if ok and type(list) == "table" then
        for _, e in ipairs(list) do
            if type(e) == "table" and type(e.h) == "string" and L.exists(e.h) then
                table.insert(out, { h = e.h, kind = kind_of(e.h, e.kind), name = tostring(e.name or "?"), ent = e })
            end
        end
        return out
    end
    local SP = spooner_module()
    if SP ~= nil then
        for _, e in ipairs(SP.list) do
            if type(e) == "table" and type(e.h) == "string" and L.exists(e.h) then
                table.insert(out, { h = e.h, kind = kind_of(e.h, e.kind), name = tostring(e.name or "?"), ent = e })
            end
        end
        return out
    end
    local U = L.util
    if type(U) == "table" and type(U.tracked) == "table" then
        for _, t in ipairs(U.tracked) do
            if type(t.tag) == "string" then
                local kind, name = string.match(t.tag, "^fun%.sp%.(%a+):(.*)$")
                if kind ~= nil and L.exists(t.handle) then
                    table.insert(out, { h = t.handle, kind = kind_of(t.handle, kind), name = name or "?", ent = nil })
                end
            end
        end
    end
    return out
end

local function spooner_ent_of(h: string): any
    local SP = spooner_module()
    if SP == nil then
        return nil
    end
    for _, e in ipairs(SP.list) do
        if type(e) == "table" and e.h == h then
            return e
        end
    end
    return nil
end

-- Puts a spawned entity into the Spooner database (and its frozen / scale / attachment fields).
local function adopt(h: string, kind: string, name: string, frozen: boolean, scale: number?, att: any)
    local ok = call_opt(L.fun, "spooner_add", h, kind, name)
    if not ok then
        L.track(h, K.TAG_MAP, false)
        return
    end
    local e = spooner_ent_of(h)
    if type(e) == "table" then
        e.frozen = frozen
        if scale ~= nil and kind == "prop" then
            e.scale = scale
        end
        if type(att) == "table" and type(e.att) == "table" then
            for k, v in pairs(att) do
                e.att[k] = v
            end
        end
    end
end

local function bone_name(id: number): string
    for _, b in ipairs(BONES) do
        if b[2] == id then
            return b[1]
        end
    end
    return tostring(id)
end

local function bone_id(s: any): number
    if type(s) == "string" then
        local low = string.lower(trim(s))
        for _, b in ipairs(BONES) do
            if string.lower(b[1]) == low then
                return b[2]
            end
        end
        local n = tonumber(s)
        if n ~= nil and finite(n) then
            return math.floor(n)
        end
    end
    return 0
end

local function relationship_of(se: SEnt, me: string?): string?
    local e = se.ent
    if type(e) == "table" then
        local r = e.rel or e.relationship
        if type(r) == "number" then
            return if r == 2 then "Ally" elseif r == 3 then "Enemy" else nil
        end
        if type(r) == "string" then
            local low = string.lower(r)
            if string.find(low, "all", 1, true) then
                return "Ally"
            elseif string.find(low, "enem", 1, true) then
                return "Enemy"
            end
            return nil
        end
    end
    if me == nil then
        return nil
    end
    local ok1, mine = pcall(vise.native.call, "PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", me)
    local ok2, theirs = pcall(vise.native.call, "PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", se.h)
    if ok1 and ok2 and type(mine) == "number" and mine ~= 0 and mine == theirs then
        return "Ally"
    end
    local F = fun_lib()
    if F ~= nil and type(F.in_combat_with) == "function" then
        local okc, yes = pcall(F.in_combat_with, se.h, me)
        if okc and yes == true then
            return "Enemy"
        end
    end
    return nil
end

local function set_relationship(p: string, rel: string?)
    local me = L.ped()
    if rel == nil or me == nil then
        return
    end
    local ok = call_opt(L.fun, "spooner_set_relationship", p, rel)
    if ok then
        return
    end
    local SP = spooner_module()
    local e = spooner_ent_of(p)
    if SP ~= nil and type(SP.set_rel) == "function" and type(e) == "table" then
        local oks = pcall(SP.set_rel, e, if rel == "Ally" then 2 else 3)
        if oks then
            return
        end
    end
    if rel == "Ally" then
        local okr, mine = pcall(vise.native.call, "PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", me)
        if okr and type(mine) == "number" and mine ~= 0 then
            pcall(vise.native.call, "PED::SET_PED_RELATIONSHIP_GROUP_HASH", "h,u32->", p, mine)
        end
    elseif rel == "Enemy" then
        local F = fun_lib()
        if F ~= nil and type(F.combat) == "function" then
            pcall(F.combat, p, me)
        end
    end
end

-- Attachment of an entity: AttachedTo ("PLAYER", "VEHICLE" or the parent's InitialHandle), bone,
-- offsets (m / degrees) and collision. nil when it is not attached.
type Att = { to: string, bone: string, x: number, y: number, z: number, p: number, r: number, yw: number, col: boolean }

local function attachment_of(se: SEnt, ids: { [string]: number }, me: string?, myveh: string?): Att?
    local h = se.h
    local oka, att = pcall(vise.native.call, "ENTITY::IS_ENTITY_ATTACHED", "h->b", h)
    if not oka or att ~= true then
        return nil
    end
    local okp, parent = pcall(vise.native.call, "ENTITY::GET_ENTITY_ATTACHED_TO", "h->h", h)
    if not okp or not L.handle_ok(parent) then
        return nil
    end
    local to: string? = nil
    if ids[parent] ~= nil then
        to = tostring(ids[parent])
    elseif parent == me then
        to = "PLAYER"
    elseif parent == myveh then
        to = "VEHICLE"
    end
    if to == nil then
        return nil
    end
    local a = if type(se.ent) == "table" then se.ent.att else nil
    local ato = if type(a) == "table" then tonumber(a.to) else nil
    if ato ~= nil and ato > 1 then
        local b = BONES[tonumber(a.bone) or 1]
        return {
            to = to,
            bone = if b ~= nil and (ato == 2 or ato == 5) then b[1] else "SKEL_ROOT",
            x = tonumber(a.x) or 0, y = tonumber(a.y) or 0, z = tonumber(a.z) or 0,
            p = tonumber(a.p) or 0, r = tonumber(a.r) or 0, yw = tonumber(a.yw) or 0,
            col = a.col == true,
        }
    end
    -- worked out from the two entities (bone root): the offset in the parent's frame, rotation difference
    local ex, ey, ez = L.coords(h)
    if ex == nil then
        return nil
    end
    local oko, ox, oy, oz = pcall(vise.native.call, "ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", parent, ex, ey, ez)
    if not oko or not finite(ox) or not finite(oy) or not finite(oz) then
        return nil
    end
    local p1, r1, y1 = rot_deg(h)
    local p0, r0, y0 = rot_deg(parent)
    local function wrap(d: number): number
        d = (d + 180) % 360 - 180
        return d
    end
    return { to = to, bone = "SKEL_ROOT", x = ox, y = oy, z = oz, p = wrap(p1 - p0), r = wrap(r1 - r0), yw = wrap(y1 - y0), col = false }
end

-- <Placement> of one entity (job only: outfits and car parts take a few ticks).
local function placement_xml(se: SEnt, id: number, ids: { [string]: number }, me: string?, myveh: string?, towed_by: number?): string?
    local h = se.h
    local model = model_of(h)
    if model == nil then
        return nil
    end
    local typ = if se.kind == "ped" then 1 elseif se.kind == "veh" then 2 else 3
    local x, y, z = L.coords(h)
    if x == nil then
        return nil
    end
    local p, r, yw = rot_deg(h)
    local e = se.ent
    local frozen = if type(e) == "table" then e.frozen == true else typ == 3
    local t = {
        "<Placement><ModelHash>", model, "</ModelHash><Type>", tostring(typ), "</Type><HashName>",
        esc(string.sub(se.name, 1, 23)), "</HashName><InitialHandle>", tostring(id), "</InitialHandle>",
        "<FrozenPos>", if frozen then "true" else "false", "</FrozenPos>",
        "<PositionRotation><X>", num(x, 4), "</X><Y>", num(y, 4), "</Y><Z>", num(z, 4), "</Z><Pitch>", num(p, 2),
        "</Pitch><Roll>", num(r, 2), "</Roll><Yaw>", num(yw, 2), "</Yaw></PositionRotation>",
    }
    if typ == 3 and type(e) == "table" and finite(e.scale) and e.scale ~= 1 then
        table.insert(t, "<Scale>" .. num(e.scale, 2) .. "</Scale>")
    end
    local a = attachment_of(se, ids, me, myveh)
    if a ~= nil then
        table.insert(t, string.format(
            '<Attachment isAttached="true"><AttachedTo>%s</AttachedTo><Bone>%s</Bone><X>%s</X><Y>%s</Y><Z>%s</Z><Pitch>%s</Pitch><Roll>%s</Roll><Yaw>%s</Yaw><CollisionWhileAttached>%s</CollisionWhileAttached></Attachment>',
            esc(a.to), esc(a.bone), num(a.x, 4), num(a.y, 4), num(a.z, 4), num(a.p, 2), num(a.r, 2), num(a.yw, 2),
            if a.col then "true" else "false"))
    else
        table.insert(t, '<Attachment isAttached="false"/>')
    end
    if typ == 1 then
        table.insert(t, "<PedProperties>")
        local rel = relationship_of(se, me)
        if rel ~= nil then
            table.insert(t, "<Relationship>" .. rel .. "</Relationship>")
        end
        local oka, an = call_opt(model_api(), "anim_of", h)
        if oka and type(an) == "table" and type(an.dict) == "string" and type(an.clip) == "string" then
            table.insert(t, "<AnimActive>true</AnimActive><AnimDict>" .. esc(an.dict) .. "</AnimDict><AnimName>" .. esc(an.clip)
                .. "</AnimName><AnimLoop>" .. (if an.loop == false then "false" else "true") .. "</AnimLoop>")
        end
        local o = outfit_of(h)
        if o ~= nil then
            table.insert(t, '<Outfit base="' .. hex32(o.base) .. '">' .. outfit_items_xml(o, "") .. "</Outfit>")
        end
        table.insert(t, "</PedProperties>")
    elseif typ == 2 then
        table.insert(t, vehicle_props_xml(h))
        if towed_by ~= nil then
            table.insert(t, "<TowedBy>" .. tostring(towed_by) .. "</TowedBy>")
        end
    end
    table.insert(t, "</Placement>")
    return table.concat(t)
end

-- The trailer a vehicle pulls (VEHICLE::GET_VEHICLE_TRAILER_VEHICLE writes the handle to its out cell).
local function trailer_of(v: string): string?
    local okt, yes = pcall(vise.native.call, "VEHICLE::IS_VEHICLE_ATTACHED_TO_TRAILER", "h->b", v)
    if not okt or yes ~= true then
        return nil
    end
    local out = buffer.create(32) -- a 16-byte handle cell, with room to spare
    local ok, got = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_TRAILER_VEHICLE", "h,buf->b", v, out)
    if ok and got == true then
        local t = buffer.readstring(out, 0, 16)
        if t ~= K.ZERO_H and L.handle_ok(t) and L.exists(t) then
            return t
        end
    end
    return nil
end

type Place = {
    id: number?, model: string, typ: number, name: string,
    x: number, y: number, z: number, p: number, r: number, yw: number,
    frozen: boolean, scale: number?, att: any, rel: string?, anim: any, outfit: Outfit?,
    car: CarData?, towed_by: number?,
}

local function place_from(nd: Node): Place?
    local model = model_ref(ktext(nd, "ModelHash") or nd.attr.model)
    if model == nil then
        local m = kid(nd, "Model")
        if m ~= nil then
            model = model_ref(m.attr.hash or m.attr.name or ntext(m))
        end
    end
    if model == nil then
        return nil
    end
    local pr = kid(nd, "PositionRotation")
    local pl: Place = {
        id = knum(nd, "InitialHandle"),
        model = model :: string,
        typ = math.floor(knum(nd, "Type") or 3),
        name = ktext(nd, "HashName") or "Object",
        x = knum(pr, "X") or 0, y = knum(pr, "Y") or 0, z = knum(pr, "Z") or 0,
        p = knum(pr, "Pitch") or 0, r = knum(pr, "Roll") or 0, yw = knum(pr, "Yaw") or 0,
        frozen = (kbool(nd, "FrozenPos") or kbool(nd, "IsFrozen")) == true,
        scale = knum(nd, "Scale"),
        att = nil, rel = nil, anim = nil, outfit = nil, car = nil,
        towed_by = knum(nd, "TowedBy"),
    }
    if pl.typ < 1 or pl.typ > 3 then
        pl.typ = 3
    end
    local an = kid(nd, "Attachment")
    if an ~= nil and string.lower(an.attr.isAttached or "") == "true" then
        pl.att = {
            to = ktext(an, "AttachedTo") or "PLAYER",
            bone = ktext(an, "Bone") or ktext(an, "BoneIndex") or "0",
            x = knum(an, "X") or 0, y = knum(an, "Y") or 0, z = knum(an, "Z") or 0,
            p = knum(an, "Pitch") or 0, r = knum(an, "Roll") or 0, yw = knum(an, "Yaw") or 0,
            col = kbool(an, "CollisionWhileAttached") == true,
        }
    end
    local pp = kid(nd, "PedProperties")
    if pp ~= nil then
        pl.rel = ktext(pp, "Relationship")
        if kbool(pp, "AnimActive") == true then
            local d, c = ktext(pp, "AnimDict"), ktext(pp, "AnimName")
            if d ~= nil and c ~= nil then
                pl.anim = { dict = d, clip = c, loop = kbool(pp, "AnimLoop") ~= false }
            end
        end
        local on = kid(pp, "Outfit")
        if on ~= nil then
            local items = items_from(on)
            if #items > 0 then
                pl.outfit = { model = model, base = u32_of(on.attr.base) or 0, items = items }
            end
        end
    end
    if pl.typ == 2 then
        local c: CarData = { model = model, parts = {}, dirt = nil }
        car_props_from(kid(nd, "VehicleProperties"), c)
        pl.car = c
    end
    return pl
end

local KIND_OF_TYPE = { "ped", "veh", "prop" }

-- How many more entities a map / build may make (Spooner entities and this section's own untracked
-- ones count), so pressing Spawn again and again cannot fill the world. Job only.
local function world_room(): number
    local n = #spooner_list() + #L.tracked(K.TAG_MAP)
    return math.max(0, K.MAX_WORLD - n)
end

-- Spawns placements (job only). `base`: the build's car (AttachedTo 0 / VEHICLE). Returns made, failed.
local function spawn_places(list: { Place }, base: string?, around: boolean): (number, number)
    local F = fun_lib()
    if F == nil then
        notify("Not possible right now")
        return 0, #list
    end
    local me = L.ped()
    learn_units(me)
    local made: { [number]: string } = {}
    local made_list = {}
    local failed = 0
    local cap = math.min(K.MAX_ENTS, world_room())
    if cap < #list then
        L.log(string.format("xml spooner: %d of %d entities made at most (%d alive at most)", cap, #list, K.MAX_WORLD))
    end
    for i, pl in ipairs(list) do
        if i > cap then
            failed += #list - cap
            break
        end
        local x, y, z = pl.x, pl.y, pl.z
        if around then
            -- a build's attachments: made next to the car, then attached
            local bx, by, bz = L.coords(base or me)
            if bx == nil then
                failed += 1
                continue
            end
            x, y, z = bx + 0.0, by + 0.0, bz + 2.0 + i * 0.05
        end
        local h: string? = nil
        local why: any = nil
        if pl.typ == 1 then
            h, why = F.spawn_ped(pl.model, x, y, z, math.rad(pl.yw))
        elseif pl.typ == 2 then
            h, why = F.spawn_vehicle(pl.model, x, y, z, math.rad(pl.yw))
        else
            h, why = F.spawn_object(pl.model, x, y, z, false)
        end
        if h == nil then
            failed += 1
            L.log("xml spooner: " .. pl.name .. " not made: " .. tostring(why))
        else
            local hh = h :: string
            -- tracked at once (the Spooner's own tag replaces this one when it adopts it below), so an
            -- error or a reload in the middle never leaves entities nobody knows about
            L.track(hh, K.TAG_MAP, false)
            if not around then
                set_rot_deg(hh, pl.p, pl.r, pl.yw)
            end
            if pl.scale ~= nil and pl.typ == 3 and pl.scale > 0 and pl.scale ~= 1 then
                pcall(vise.native.call, "OBJECT::_SET_OBJECT_SCALE", "h,f32->", hh, math.clamp(pl.scale, 0.05, 20))
            end
            if pl.frozen and pl.att == nil then
                freeze(hh, true)
            end
            if pl.id ~= nil then
                made[pl.id :: number] = hh
            end
            table.insert(made_list, { pl = pl, h = hh })
        end
        L.wait(0)
    end
    -- attachments
    local myveh = if me ~= nil then L.vehicle(me) else nil
    for _, m in ipairs(made_list) do
        local a = m.pl.att
        if a ~= nil and L.exists(m.h) then
            local parent: string? = nil
            local to = string.upper(tostring(a.to))
            local n = tonumber(a.to)
            if to == "PLAYER" then
                parent = me
            elseif to == "VEHICLE" then
                parent = base or myveh
            elseif n ~= nil then
                parent = made[n]
                if parent == nil and n == 0 then
                    parent = base
                end
            end
            if parent ~= nil and parent ~= m.h and L.exists(parent) then
                local bone = 0
                local bid = bone_id(a.bone)
                if bid ~= 0 and is_ped(parent :: string) then
                    local okb, idx = pcall(vise.native.call, "PED::GET_PED_BONE_INDEX", "h,i32->i32", parent, bid)
                    if okb and type(idx) == "number" and idx >= 0 then
                        bone = idx
                    end
                end
                freeze(m.h, false)
                pcall(vise.native.call, "ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->",
                    m.h, parent, bone, a.x, a.y, a.z, to_ent(a.p), to_ent(a.r), to_ent(a.yw), false, false, a.col == true, false, 2)
            end
        end
    end
    -- Spooner database, peds and cars
    for _, m in ipairs(made_list) do
        local pl = m.pl
        local kind = KIND_OF_TYPE[pl.typ] or "prop"
        local att_rec: any = nil
        if pl.att ~= nil then
            local to = string.upper(tostring(pl.att.to))
            local slot = 1
            local bid = bone_id(pl.att.bone)
            for i, b in ipairs(BONES) do
                if b[2] == bid then
                    slot = i
                end
            end
            local pn = tonumber(pl.att.to)
            local ph = if pn ~= nil then made[pn :: number] else nil
            att_rec = {
                to = if to == "PLAYER" then 2
                    elseif to == "VEHICLE" and base == nil then 3
                    elseif ph ~= nil and is_ped(ph :: string) then 5
                    else 1,
                bone = slot, x = pl.att.x, y = pl.att.y, z = pl.att.z, p = pl.att.p, r = pl.att.r, yw = pl.att.yw,
                col = pl.att.col == true,
            }
        end
        adopt(m.h, kind, pl.name, pl.frozen, pl.scale, att_rec)
        if L.exists(m.h) then
            if pl.typ == 1 then
                set_relationship(m.h, pl.rel)
                if pl.anim ~= nil then
                    local d, c = pl.anim.dict, pl.anim.clip
                    if string.match(d, "^0[xX]%x+$") or string.match(c, "^0[xX]%x+$") then
                        L.log_once("xml-anim-hash", "xml spooner: PS5 animation hashes cannot be played on PC (names needed)")
                    else
                        call_opt(model_api(), "play_clip", m.h, d, c, pl.anim.loop)
                    end
                end
                if pl.outfit ~= nil then
                    local ok, why = dress(m.h, pl.outfit :: Outfit)
                    if not ok then
                        L.log("xml spooner: outfit of " .. pl.name .. ": " .. tostring(why))
                    end
                end
            elseif pl.typ == 2 and pl.car ~= nil then
                for _ = 1, 4 do
                    L.wait(0)
                end
                apply_parts(m.h, (pl.car :: CarData).parts)
                if (pl.car :: CarData).dirt ~= nil then
                    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_DIRT_LEVEL", "h,f32->", m.h, (pl.car :: CarData).dirt)
                end
            end
        end
        L.wait(0)
    end
    -- trailers: <TowedBy> names the vehicle that pulls this one
    for _, m in ipairs(made_list) do
        local by = m.pl.towed_by
        if by ~= nil then
            local tower = made[by] or (if by == 0 then base else nil)
            if tower ~= nil and L.exists(tower) and L.exists(m.h) then
                pcall(vise.native.call, "VEHICLE::ATTACH_VEHICLE_TO_TRAILER", "h,h,f32->", tower, m.h, 1.0)
            end
        end
    end
    return #made_list, failed
end

----------------------------------------------------------------------------- favourites (model_anim)

local function my_favorites(): { string }
    local ok, list = call_opt(model_api(), "favorites")
    local out = {}
    if not ok or type(list) ~= "table" then
        local okg, v = pcall(L.store_get, "model_favs")
        list = if okg and type(v) == "table" then v else {}
    end
    for _, n in ipairs(list) do
        if type(n) == "string" and #n > 0 then
            table.insert(out, n)
        end
    end
    return out
end

local function add_favorites(names: { string }): number
    local api = model_api()
    if type(api) == "table" and type(api.add_favorite) == "function" then
        -- add_favorite also answers true for a model that is already a favourite: those are not counted
        local had: { [string]: boolean } = {}
        for _, f in ipairs(my_favorites()) do
            had[f] = true
        end
        local n = 0
        for _, name in ipairs(names) do
            if not had[name] then
                local ok, added = pcall(api.add_favorite, name)
                if ok and added ~= false then
                    had[name] = true
                    n += 1
                end
            end
        end
        return n
    end
    -- no API: the model_anim store itself (its list re-reads it on the next reload). Same rule as
    -- model_anim's own "Add to favorites": 50 at most, a full list takes nothing (nothing is pushed out).
    local favs = my_favorites()
    local n = 0
    for _, name in ipairs(names) do
        if #favs >= K.FAV_MAX then
            L.log_once("xml-favs-full", "xml: model favourites are full (" .. tostring(K.FAV_MAX) .. ")")
            break
        end
        if table.find(favs, name) == nil then
            table.insert(favs, name)
            n += 1
        end
    end
    if n > 0 then
        pcall(L.store_set, "model_favs", favs)
    end
    return n
end

type FavEntry = { name: string?, hash: string? }

local function fav_entries(root: Node): { FavEntry }
    local list = {}
    find_all(root, "Model", list, nil)
    local out: { FavEntry } = {}
    for _, m in ipairs(list) do
        local name = m.attr.name
        local hash = hex64(m.attr.hash)
        local t = ntext(m)
        if name == nil and hash == nil and t ~= nil and #t > 0 then
            if hex64(t) ~= nil then
                hash = hex64(t)
            else
                name = t
            end
        end
        if name ~= nil then
            name = string.lower(trim(name))
            if #name == 0 then
                name = nil
            end
        end
        if name ~= nil or hash ~= nil then
            table.insert(out, { name = name, hash = hash })
            if #out >= 200 then
                break
            end
        end
    end
    return out
end

local function fav_model(e: FavEntry): string
    return e.name or (e.hash :: string)
end

----------------------------------------------------------------------------- folder pages

local function load_root(fd: Folder, file: string): (Node?, string?)
    local xml = read_folder(fd, false)[file]
    if xml == nil then
        return nil, "That file is not in the folder any more: Reload folder"
    end
    local root, err = parse_xml(xml)
    if root == nil then
        L.log("xml: " .. fd.id .. "/" .. file .. ": " .. tostring(err))
        return nil, "Damaged file"
    end
    return root, nil
end

-- A PS5 teleports.xml with many locations becomes one file per location (once per session).
local function split_locations(fd: Folder)
    if fd.migrated then
        return
    end
    fd.migrated = true
    local files = read_folder(fd, true)
    local changed = false
    local out = table.clone(files)
    local moved, total = 0, 0
    for file, xml in pairs(files) do
        local root = parse_xml(xml)
        if root ~= nil then
            local locs = {}
            find_all(root :: Node, "Location", locs, nil)
            if #locs > 1 then
                total += #locs
                out[file] = nil
                changed = true
                for i, lc in ipairs(locs) do
                    local name = lc.attr.name or ("Location " .. tostring(i))
                    local x = attr_num(lc, "x") or knum(lc, "X")
                    local y = attr_num(lc, "y") or knum(lc, "Y")
                    local z = attr_num(lc, "z") or knum(lc, "Z")
                    local hd = attr_num(lc, "heading") or knum(lc, "Heading") or 0
                    if x ~= nil and y ~= nil and z ~= nil then
                        local f = unique_file(out, name, nil)
                        out[f] = string.format('<Teleports version="2"><Location name="%s" x="%s" y="%s" z="%s" heading="%s"/></Teleports>',
                            esc(clean_name(name)), num(x, 2), num(y, 2), num(z, 2), num(hd, 1))
                        moved += 1
                    end
                end
            end
        end
    end
    if changed then
        local ok = write_folder(fd, out)
        L.log(string.format("xml: teleports: %d of %d locations moved into the folder%s", moved, total, if ok then "" else " (not written)"))
    end
end

local function rebuild(fd: Folder, fresh: boolean?)
    local page = L.get_page(fd.page_id)
    if page == nil then
        return
    end
    for _, r in ipairs(fd.file_rows) do
        page:remove(r)
    end
    fd.file_rows = {}
    if fd.id == "teleports" then
        split_locations(fd)
    end
    local files = read_folder(fd, fresh)
    local names = sorted_files(files)
    for i, f in ipairs(names) do
        if i > K.MAX_ROWS then
            table.insert(fd.file_rows, page:info({ label = fd.more, id = "file:more" }))
            break
        end
        local file = f
        table.insert(fd.file_rows, page:action({
            label = display(file),
            id = "file:" .. file,
            instant = true,
            help = "One XML file of the folder: Cross runs the action picked in the \"Cross on ...\" row.",
            on_select = function(row: any)
                local h = fd.on_file
                if type(h) == "function" then
                    h(file, row)
                end
            end,
        }))
    end
end

-- Delete needs a second press within 3 s on the same file.
local function confirm_delete(fd: Folder, file: string): boolean
    if fd.confirm_file == file and L.time() <= fd.confirm_until then
        fd.confirm_file = nil
        return true
    end
    fd.confirm_file = file
    fd.confirm_until = L.time() + 3
    L.menu_notice("Press again within 3 s to delete " .. display(file), 3)
    return false
end

local function do_delete(fd: Folder, file: string)
    if not confirm_delete(fd, file) then
        return
    end
    local ok, why = delete_file(fd, file)
    if ok then
        L.log("xml: " .. fd.id .. ": deleted " .. file)
        notify("Deleted " .. display(file))
    else
        notify(why or "Not possible right now")
    end
    rebuild(fd, true)
end

local function mode_label(fd: Folder): string
    local item = L.list_item(fd.mode_row)
    if type(item) == "table" then
        return tostring(item.label)
    end
    return tostring(item)
end

local function run_job(name: string, fn: (...any) -> (), ...: any)
    if not L.run(name, fn, ...) then
        L.menu_notice("Busy: " .. name .. " is still running")
    end
end

-- The page: the template rows, a hidden name box, and the file rows built on each open.
local function folder_page(fd: Folder, title: string, name_label: string?): any
    local page = L.page(fd.page_id, title, {
        on_open = function(_p: any, _param: any)
            rebuild(fd, true) -- lists refresh when you change folders
        end,
    })
    if name_label ~= nil then
        fd.name_row = page:input({
            label = name_label,
            id = "name_box",
            max = 32,
            visible = false,
            on_submit = function(text: string, _row: any)
                local ctx = pending
                pending = nil
                if type(ctx) == "table" and ctx.fd == fd and type(ctx.fn) == "function" then
                    local t = trim(text)
                    if #t == 0 then
                        return
                    end
                    ctx.fn(t)
                end
            end,
        })
    end
    return page
end

local function reload_row(page: any, fd: Folder)
    page:action(icon_opts({
        label = "Reload folder",
        instant = true,
        help = "Rereads the folder (lists refresh when you change folders).",
        on_select = function(_row: any)
            fd.migrated = false -- a pasted PS5 teleports.xml is split again
            rebuild(fd, true)
            local n = 0
            for _ in pairs(read_folder(fd, false)) do
                n += 1
            end
            L.log(string.format("helper: %s: %d files, the menu lists %d", fd.key, n, math.min(n, K.MAX_ROWS)))
            L.menu_notice(string.format("%d file%s", n, if n == 1 then "" else "s"), 2)
        end,
    }, IC.reload))
end

local function mode_row(page: any, fd: Folder, label: string, options: { string }, help: string)
    fd.mode_row = page:list(icon_opts({
        label = label,
        items = options,
        default = 1,
        help = help,
    }, IC.cross))
end

----------------------------------------------------------------------------- Saved locations

local function build_locations()
    local fd = new_folder("teleports", "xml_locations", "More files not shown", 2048)
    local page = folder_page(fd, "Saved locations", "Location name")
    page:action(icon_opts({
        label = "Save current position",
        instant = true,
        help = "Saves your position as a named location (\"Location name\" keyboard).",
        on_select = function(_row: any)
            if L.ped() == nil then
                notify("No player")
                return
            end
            local files = read_folder(fd, true)
            ask_name(fd, "Location " .. tostring(next_number(files, "Location")), {
                fd = fd,
                fn = function(name: string)
                    local ped = L.ped()
                    if ped == nil then
                        notify("No player")
                        return
                    end
                    local x, y, z = L.coords(ped)
                    local hd = L.heading(L.vehicle(ped) or ped) or 0
                    if x == nil or y == nil or z == nil or math.abs(x) > 20000 or math.abs(y) > 20000 or z < -500 or z > 3000 then
                        notify("Position outside the map: not saved")
                        return
                    end
                    local xml = string.format('<Teleports version="2"><Location name="%s" x="%s" y="%s" z="%s" heading="%s"/></Teleports>',
                        esc(clean_name(name)), num(x, 2), num(y, 2), num(z, 2), num(math.deg(hd) % 360, 1))
                    local ok, res = save_file(fd, name, xml, nil)
                    if ok then
                        L.log("helper: saved location written: " .. res)
                        notify("Saved: " .. display(res))
                    else
                        notify(res)
                    end
                    rebuild(fd, true)
                end,
            })
        end,
    }, IC.save))
    mode_row(page, fd, "Cross on a location", { "Teleport", "Delete" }, "What Cross does on a location file.")
    reload_row(page, fd)
    fd.on_file = function(file: string, _row: any)
        local mode = mode_label(fd)
        if mode == "Delete" then
            do_delete(fd, file)
            return
        end
        run_job("Teleport", function()
            local root, why = load_root(fd, file)
            if root == nil then
                notify(why or "Damaged file")
                return
            end
            local locs = {}
            if string.lower(root.tag) == "location" then
                table.insert(locs, root)
            else
                find_all(root :: Node, "Location", locs, nil)
            end
            local lc = locs[1]
            if lc == nil then
                L.log("helper: " .. file .. ": no <Location>")
                notify("Damaged file")
                return
            end
            local x = attr_num(lc, "x") or knum(lc, "X")
            local y = attr_num(lc, "y") or knum(lc, "Y")
            local z = attr_num(lc, "z") or knum(lc, "Z")
            local hd = attr_num(lc, "heading") or knum(lc, "Heading")
            if x == nil or y == nil or z == nil then
                L.log("helper: " .. file .. ": a <Location> not understood")
                notify("Damaged file")
                return
            end
            local ok, res = teleport(x :: number, y :: number, z :: number, if hd ~= nil then math.rad(hd) else nil)
            if not ok then
                notify(res or "Not possible right now")
            end
        end)
    end
end

----------------------------------------------------------------------------- Saved outfits

local function preset_slots(): { { name: string, outfit: Outfit } }
    local out = {}
    local ok, list = call_opt(model_api(), "preset_slots")
    if ok and type(list) == "table" then
        for i, s in ipairs(list) do
            if type(s) == "table" and type(s.items) == "table" and #s.items > 0 then
                local items = {}
                for _, it in ipairs(s.items) do
                    local h = hex64(it)
                    if h ~= nil and h ~= K.NO_ITEM and #items < K.MAX_ITEMS then
                        table.insert(items, h)
                    end
                end
                if #items > 0 then
                    table.insert(out, {
                        name = "Preset slot " .. tostring(s.slot or i),
                        outfit = { model = model_ref(s.model), base = u32_of(s.base) or 0, items = items },
                    })
                end
            end
        end
        return out
    end
    -- no API: model_anim's own store ("_outfits": { ["n"] = { m = model, n = name, o = base, i = packed items } })
    local okg, st = pcall(L.store_get, "outfits")
    if not okg or type(st) ~= "table" then
        return out
    end
    for i = 1, 20 do
        local s = st[tostring(i)]
        if type(s) == "table" and type(s.i) == "string" then
            local items = {}
            for k = 1, #s.i - 15, 16 do
                local h = hex64("0x" .. string.sub(s.i, k, k + 15))
                if h ~= nil and h ~= K.NO_ITEM and #items < K.MAX_ITEMS then
                    table.insert(items, h)
                end
            end
            if #items > 0 then
                table.insert(out, {
                    name = "Preset slot " .. tostring(i),
                    outfit = { model = model_ref(s.m), base = u32_of(s.o) or 0, items = items },
                })
            end
        end
    end
    return out
end

local function build_outfits()
    local fd = new_folder("outfits", "xml_outfits", "More files not shown", 4096)
    local page = folder_page(fd, "Saved outfits", nil)
    page:action(icon_opts({
        label = "Save current outfit",
        help = "Saves your outfit as an XML file.",
        on_select = function(_row: any)
            local ped = L.ped()
            if ped == nil then
                notify("No player")
                return
            end
            local o = outfit_of(ped)
            if o == nil then
                notify("Nothing worn")
                return
            end
            local files = read_folder(fd, true)
            local name = "Outfit " .. tostring(next_number(files, "Outfit"))
            local ok, res = save_file(fd, name, outfit_xml(name, o :: Outfit), nil)
            if ok then
                L.log(string.format("xml outfit: saved %s: model %s, %d items, base %s", res, tostring(o.model), #o.items, hex32(o.base)))
                notify("Saved: " .. display(res))
            else
                notify(res)
            end
            rebuild(fd, true)
        end,
    }, IC.save))
    mode_row(page, fd, "Cross on an outfit", { "Load on me", "Load on the other protagonist", "Load on the Spooner ped", "Load on a bodyguard", "Delete" },
        "What Cross does on an outfit file.")
    local guard_row = page:slider(icon_opts({
        label = "Target guard (0 = all)",
        min = 0,
        max = 8,
        step = 1,
        default = 0,
        help = "Which bodyguard 'Load on a bodyguard' dresses (0 = all).",
    }, IC.guard))
    page:action(icon_opts({
        label = "Export the 20 preset slots",
        help = "Writes the 20 outfit preset slots as XML files.",
        on_select = function(_row: any)
            local slots = preset_slots()
            if #slots == 0 then
                notify("No preset slot saved yet")
                return
            end
            local files = table.clone(read_folder(fd, true))
            for _, s in ipairs(slots) do
                files[s.name .. ".xml"] = outfit_xml(s.name, s.outfit) -- the same slot replaces its old export
            end
            local ok, why = write_folder(fd, files)
            if ok then
                L.log(string.format("xml outfit: exported %d preset slots", #slots))
                notify(string.format("Exported %d preset slot%s", #slots, if #slots == 1 then "" else "s"))
            else
                notify(why or "Not saved")
            end
            rebuild(fd, true)
        end,
    }, IC.export))
    reload_row(page, fd)
    fd.on_file = function(file: string, _row: any)
        local mode = mode_label(fd)
        if mode == "Delete" then
            do_delete(fd, file)
            return
        end
        local guard_n = math.floor(L.get(guard_row) or 0)
        run_job("Load outfit", function()
            local root, why = load_root(fd, file)
            if root == nil then
                notify(why or "Damaged file")
                return
            end
            local o = outfit_from(root :: Node)
            if o == nil then
                notify("Damaged file")
                return
            end
            local targets: { string } = {}
            if mode == "Load on me" then
                local p = L.ped()
                if p ~= nil then
                    table.insert(targets, p)
                end
            elseif mode == "Load on the other protagonist" then
                local p = other_protagonist()
                if p == nil then
                    notify("The other protagonist is not around")
                    return
                end
                table.insert(targets, p :: string)
            elseif mode == "Load on the Spooner ped" then
                local p = spooner_selected()
                if p == nil then
                    notify("Select a Spooner ped first")
                    return
                end
                table.insert(targets, p :: string)
            else
                local guards = bodyguards()
                if #guards == 0 then
                    notify("No bodyguards")
                    return
                end
                if guard_n == 0 then
                    targets = guards
                elseif guards[guard_n] ~= nil then
                    table.insert(targets, guards[guard_n])
                else
                    notify("Bodyguard " .. tostring(guard_n) .. " not found")
                    return
                end
            end
            if #targets == 0 then
                notify("No player")
                return
            end
            local done, last_why = 0, nil
            local to_guards = mode == "Load on a bodyguard"
            for _, p in ipairs(targets) do
                if L.exists(p) then
                    local ok, w = dress(p, o :: Outfit)
                    if ok then
                        done += 1
                        if to_guards then
                            call_opt(guards_api(), "note_outfit", p, display(file))
                        end
                    else
                        last_why = w
                    end
                end
            end
            if done > 0 then
                notify("Outfit loaded: " .. display(file))
            else
                notify(last_why or "Not possible right now")
            end
        end)
    end
end

----------------------------------------------------------------------------- Garage (XML)

local function build_garage()
    local fd = new_folder("garage", "xml_garage", "More files not shown", 4096)
    local page = folder_page(fd, "Garage", nil)
    page:action(icon_opts({
        label = "Save current car",
        help = "Saves the current car (visual customization) as XML.",
        on_select = function(_row: any)
            local v = L.vehicle()
            if v == nil then
                notify("Sit in a vehicle first")
                return
            end
            local files = read_folder(fd, true)
            local name = "Car " .. tostring(next_number(files, "Car"))
            local okc, car = call_opt(L.veh_garage, "capture", v)
            if okc and type(car) == "table" and type(car.n) == "string" and #car.n > 0 then
                name = car.n
            end
            local xml = vehicle_xml(v :: string, name)
            if xml == nil then
                notify("Not possible right now")
                return
            end
            local ok, res = save_file(fd, name, xml :: string, nil)
            if ok then
                notify("Saved: " .. display(res))
            else
                notify(res)
            end
            rebuild(fd, true)
        end,
    }, IC.save))
    mode_row(page, fd, "Cross on a car", { "Spawn", "Delete" }, "What Cross does on a car file.")
    page:submenu("Old garage slots", "garage", icon_opts({ help = "Opens Garage Menu (bank / slot garage)." }, IC.garage))
    reload_row(page, fd)
    fd.on_file = function(file: string, _row: any)
        if mode_label(fd) == "Delete" then
            do_delete(fd, file)
            return
        end
        run_job("Spawn garage car", function()
            local root, why = load_root(fd, file)
            if root == nil then
                notify(why or "Damaged file")
                return
            end
            local c = car_from(root :: Node)
            local v = spawn_car(c, display(file))
            if v ~= nil then
                notify("Spawned " .. display(file))
            end
        end)
    end
end

----------------------------------------------------------------------------- Model favorites (XML)

local fav_rows: { any } = {}
local fav_spawned: { string } = {}
local guards_made: { string } = {}

local function alive(list: { string }): { string }
    local out = {}
    for _, h in ipairs(list) do
        if L.exists(h) then
            table.insert(out, h)
        end
    end
    return out
end

-- Spawns a model in front of you (job only).
local function spawn_ped_front(model: string, dist: number): (string?, string?)
    local F = fun_lib()
    if F == nil or type(F.spawn_ped) ~= "function" then
        return nil, "Not possible right now"
    end
    local x, y, z = L.front(dist)
    local hd = L.heading() or 0
    if x == nil or y == nil or z == nil then
        return nil, "Not possible right now"
    end
    return F.spawn_ped(model, x, y, z + 0.3, hd + math.pi)
end

-- A plain bodyguard when the Bodyguard Menu offers no spawn: a member of your group, on your side.
local function make_guard(model: string): (string?, string?)
    local ok, h = call_opt(L.fun, "spawn_guard", model)
    if ok then
        if type(h) == "string" then
            return h, nil
        end
        return nil, "Not possible right now"
    end
    -- the Bodyguard Menu's own set-up (fun_guards: configure + add_guard), only once it is built
    -- (L.shared.guards is set by its build), so the ped is a full member of that menu
    local G: any = nil
    if guards_api() ~= nil then
        local okr, mod = pcall(require, "leonida/sections/fun_guards")
        if okr and type(mod) == "table" and type(mod.configure) == "function" and type(mod.add_guard) == "function"
            and type(mod.room) == "function" then
            G = mod
        end
    end
    if G ~= nil then
        local okroom, room = pcall(G.room)
        if okroom and type(room) == "number" and room <= 0 then
            return nil, "Bodyguards: no room left"
        end
        local me0 = L.ped()
        if me0 == nil then
            return nil, "No player"
        end
        local p0, why0 = spawn_ped_front(model, 2.5)
        if p0 == nil then
            return nil, why0
        end
        L.track(p0 :: string, K.TAG_GUARD, true)
        local okc, err = pcall(G.configure, p0, me0)
        if okc then
            okc, err = pcall(G.add_guard, p0)
        end
        if okc then
            return p0, nil
        end
        -- it stays tracked as "fun.guard": the Bodyguard Menu takes it over on its next reload
        L.log("xml: bodyguard set-up through the Bodyguard Menu failed: " .. L.err_text(err))
        return p0, nil
    end
    guards_made = alive(guards_made)
    if #guards_made >= K.MAX_GUARDS then
        return nil, string.format("Bodyguards: %d at most", K.MAX_GUARDS)
    end
    local me = L.ped()
    if me == nil then
        return nil, "No player"
    end
    local p, why = spawn_ped_front(model, 2.5)
    if p == nil then
        return nil, why
    end
    L.track(p :: string, K.TAG_GUARD, true)
    local okg, grp = pcall(vise.native.call, "PED::GET_PED_GROUP_INDEX", "h->h", me)
    if okg and L.handle_ok(grp) then
        local oke, yes = pcall(vise.native.call, "PED::DOES_GROUP_EXIST", "h->b", grp)
        if oke and yes == true then
            pcall(vise.native.call, "PED::SET_PED_AS_GROUP_MEMBER", "h,h->", p, grp)
            pcall(vise.native.call, "PED::SET_PED_CAN_TELEPORT_TO_GROUP_LEADER", "h,h,b->", p, grp, true)
        end
    end
    local okr, rel = pcall(vise.native.call, "PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", me)
    if okr and type(rel) == "number" and rel ~= 0 then
        pcall(vise.native.call, "PED::SET_PED_RELATIONSHIP_GROUP_DEFAULT_HASH", "h,u32->", p, rel)
        pcall(vise.native.call, "PED::SET_PED_RELATIONSHIP_GROUP_HASH", "h,u32->", p, rel)
    end
    pcall(vise.native.call, "PED::SET_PED_CONFIG_FLAG", "h,i32,b->", p, 7, true) -- no wanted level from them
    pcall(vise.native.call, "PED::SET_PED_KEEP_TASK", "h,b->", p, true)
    table.insert(guards_made, p :: string)
    return p, nil
end

local function build_favorites_list()
    local page = L.page("xml_favorites_list", "Favorites list", {
        on_open = function(pg: any, param: any)
            for _, r in ipairs(fav_rows) do
                pg:remove(r)
            end
            fav_rows = {}
            local fd = FOLDERS.model_favorites
            local file = if type(param) == "string" then param else nil
            if fd == nil or file == nil then
                return
            end
            local root = load_root(fd, file)
            if root == nil then
                table.insert(fav_rows, pg:info({ label = "Damaged file", id = "fav:bad" }))
                return
            end
            for i, e in ipairs(fav_entries(root :: Node)) do
                local model = fav_model(e)
                table.insert(fav_rows, pg:list({
                    label = model,
                    id = "fav:" .. tostring(i) .. ":" .. model,
                    items = { "Become it", "Spawn as a ped", "Spawn as a bodyguard" },
                    default = 1,
                    help = "Model of the opened list: Become it / Spawn as a ped / Spawn as a bodyguard.",
                    on_select = function(_idx: number, item: any, _row: any)
                        local what = if type(item) == "table" then tostring(item.label) else tostring(item)
                        if what == "Become it" then
                            local ok = call_opt(model_api(), "change_model", model)
                            if not ok then
                                notify("Not possible right now")
                            end
                        elseif what == "Spawn as a ped" then
                            fav_spawned = alive(fav_spawned)
                            if #fav_spawned >= K.MAX_FAV_PEDS then
                                notify(string.format("%d at most: delete some first", K.MAX_FAV_PEDS))
                                return
                            end
                            local h, why = spawn_ped_front(model, 3)
                            if h == nil then
                                notify(model .. ": " .. tostring(why))
                                return
                            end
                            table.insert(fav_spawned, h :: string)
                            local okadd = call_opt(L.fun, "spooner_add", h, "ped", model)
                            if not okadd then
                                L.track(h :: string, K.TAG_PED, false)
                            end
                            notify("Spawned " .. model)
                        else
                            local h, why = make_guard(model)
                            if h == nil then
                                notify(why or "Not possible right now")
                            else
                                notify("Bodyguard: " .. model)
                            end
                        end
                    end,
                }))
            end
        end,
    })
    return page
end

local function build_model_favorites()
    local fd = new_folder("model_favorites", "xml_model_favorites", "More files not shown", 8192)
    local page = folder_page(fd, "Model favorites", "Favorites list name")
    page:action(icon_opts({
        label = "Save my favorites as a list",
        instant = true,
        help = "Saves your model favourites as a list file.",
        on_select = function(_row: any)
            if #my_favorites() == 0 then
                notify("No favorites yet")
                return
            end
            local files = read_folder(fd, true)
            ask_name(fd, "Favorites " .. tostring(next_number(files, "Favorites")), {
                fd = fd,
                fn = function(name: string)
                    local favs = my_favorites()
                    if #favs == 0 then
                        notify("No favorites yet")
                        return
                    end
                    local t = { '<ModelFavorites version="1" name="', esc(clean_name(name)), '">' }
                    for _, n in ipairs(favs) do
                        local h = hex64(n)
                        if h ~= nil then
                            table.insert(t, '<Model hash="' .. h .. '"/>')
                        else
                            local mh = hex64(L.model_hash(n))
                            table.insert(t, '<Model hash="' .. (mh or K.NO_ITEM) .. '" name="' .. esc(n) .. '"/>')
                        end
                    end
                    table.insert(t, "</ModelFavorites>")
                    local ok, res = save_file(fd, name, table.concat(t), nil)
                    if ok then
                        notify("Saved: " .. display(res))
                    else
                        notify(res)
                    end
                    rebuild(fd, true)
                end,
            })
        end,
    }, IC.save))
    mode_row(page, fd, "Cross on a list", { "Open", "Add to my favorites", "Delete" }, "What Cross does on a list file.")
    reload_row(page, fd)
    fd.on_file = function(file: string, _row: any)
        local mode = mode_label(fd)
        if mode == "Delete" then
            do_delete(fd, file)
        elseif mode == "Open" then
            L.open_page("xml_favorites_list", file)
        else
            local root, why = load_root(fd, file)
            if root == nil then
                notify(why or "Damaged file")
                return
            end
            local names = {}
            for _, e in ipairs(fav_entries(root :: Node)) do
                table.insert(names, fav_model(e))
            end
            local n = add_favorites(names)
            if n == 0 and #names > 0 and #my_favorites() >= K.FAV_MAX then
                notify("Favorites are full")
            else
                notify(string.format("%d model%s added to your favorites", n, if n == 1 then "" else "s"))
            end
        end
    end
    build_favorites_list()
end

----------------------------------------------------------------------------- Spooner maps / vehicles

local function map_xml(name: string, ents: { SEnt }): (string?, number)
    local me = L.ped()
    local myveh = if me ~= nil then L.vehicle(me) else nil
    local ids: { [string]: number } = {}
    local count = math.min(#ents, K.MAX_ENTS)
    for i = 1, count do
        ids[ents[i].h] = i
    end
    -- trailers pulled by a map vehicle
    local towed: { [string]: number } = {}
    for i = 1, count do
        if ents[i].kind == "veh" then
            local t = trailer_of(ents[i].h)
            if t ~= nil and ids[t :: string] ~= nil then
                towed[t :: string] = i
            end
        end
    end
    local sx, sy, sz, n = 0, 0, 0, 0
    local body = {}
    for i = 1, count do
        local se = ents[i]
        local x, y, z = L.coords(se.h)
        if x ~= nil and y ~= nil and z ~= nil then
            sx += x
            sy += y
            sz += z
            n += 1
        end
        local px = placement_xml(se, i, ids, me, myveh, towed[se.h])
        if px ~= nil then
            table.insert(body, px)
        end
        L.wait(0)
    end
    if #body == 0 then
        return nil, 0
    end
    local head = '<SpoonerMap version="1" name="' .. esc(clean_name(name)) .. '">'
    if n > 0 then
        head ..= string.format("<ReferenceCoords><X>%s</X><Y>%s</Y><Z>%s</Z></ReferenceCoords>", num(sx / n, 4), num(sy / n, 4), num(sz / n, 4))
    end
    return head .. table.concat(body) .. "</SpoonerMap>", #body
end

-- The Spooner entities hanging on `car` (directly or through other attachments).
local function attached_to_car(car: string): { SEnt }
    local all = spooner_list()
    local parent_of: { [string]: string } = {}
    for _, se in ipairs(all) do
        local oka, att = pcall(vise.native.call, "ENTITY::IS_ENTITY_ATTACHED", "h->b", se.h)
        if oka and att == true then
            local okp, p = pcall(vise.native.call, "ENTITY::GET_ENTITY_ATTACHED_TO", "h->h", se.h)
            if okp and L.handle_ok(p) then
                parent_of[se.h] = p
            end
        end
    end
    local out: { SEnt } = {}
    for _, se in ipairs(all) do
        if se.h ~= car then
            local cur = parent_of[se.h]
            local depth = 0
            while cur ~= nil and cur ~= car and depth < 8 do
                cur = parent_of[cur]
                depth += 1
            end
            if cur == car then
                table.insert(out, se)
            end
        end
    end
    -- parents before their children, so a load attaches each to one that already exists
    table.sort(out, function(a: SEnt, b: SEnt): boolean
        local function depth_of(h: string): number
            local d, cur = 0, parent_of[h]
            while cur ~= nil and cur ~= car and d < 8 do
                cur = parent_of[cur]
                d += 1
            end
            return d
        end
        return depth_of(a.h) < depth_of(b.h)
    end)
    return out
end

local function build_xml(name: string, car: string): (string?, number)
    local model = model_of(car)
    if model == nil then
        return nil, 0
    end
    local me = L.ped()
    local ents = attached_to_car(car)
    local ids: { [string]: number } = { [car] = 0 }
    local count = math.min(#ents, K.MAX_ENTS)
    for i = 1, count do
        ids[ents[i].h] = i
    end
    local t = { '<SpoonerVehicle version="1" name="', esc(clean_name(name)), '"><Model hash="', model, '"/>', vehicle_props_xml(car) }
    local tr = trailer_of(car)
    table.insert(t, "<SpoonerAttachments>")
    local n = 0
    for i = 1, count do
        local px = placement_xml(ents[i], i, ids, me, nil, nil)
        if px ~= nil then
            table.insert(t, px)
            n += 1
        end
        L.wait(0)
    end
    table.insert(t, "</SpoonerAttachments>")
    if tr ~= nil and ids[tr :: string] ~= nil then
        table.insert(t, "<AttachedToTrailer>true</AttachedToTrailer>")
    end
    table.insert(t, "</SpoonerVehicle>")
    return table.concat(t), n
end

local function places_of(root: Node, skip: string?): { Place }
    local nodes = {}
    find_all(root, "Placement", nodes, skip)
    local out: { Place } = {}
    for _, nd in ipairs(nodes) do
        local pl = place_from(nd)
        if pl ~= nil then
            table.insert(out, pl :: Place)
        end
    end
    return out
end

local function build_spooner_maps()
    local fd = new_folder("spooner_maps", "xml_spooner_maps", "More files not shown", 24576)
    local page = folder_page(fd, "Spooner maps", "Map name")
    page:action(icon_opts({
        label = "Save all spawned as a map",
        instant = true,
        help = "Saves every Spooner entity (peds keep animation and outfit) as a map file.",
        on_select = function(_row: any)
            local files = read_folder(fd, true)
            ask_name(fd, "Map " .. tostring(next_number(files, "Map")), {
                fd = fd,
                fn = function(name: string)
                    local ents = spooner_list()
                    if #ents == 0 then
                        notify("Nothing spawned with the Spooner")
                        return
                    end
                    local xml, n = map_xml(name, ents)
                    if xml == nil then
                        notify("Not possible right now")
                        return
                    end
                    local ok, res = save_file(fd, name, xml :: string, nil)
                    if ok then
                        notify(string.format("Saved: %s (%d entities)", display(res), n))
                    else
                        notify(res)
                    end
                    rebuild(fd, true)
                end,
            })
        end,
    }, IC.save))
    mode_row(page, fd, "Cross on a map", { "Spawn", "Rename", "Delete file" }, "What Cross does on a map file (Spawn / Rename / Delete file).")
    reload_row(page, fd)
    fd.on_file = function(file: string, _row: any)
        local mode = mode_label(fd)
        if mode == "Delete file" then
            do_delete(fd, file)
        elseif mode == "Rename" then
            ask_name(fd, display(file), {
                fd = fd,
                fn = function(name: string)
                    local ok, why = rename_file(fd, file, name)
                    if ok then
                        notify("Renamed")
                    else
                        notify(why or "Rename failed. Reload folder")
                    end
                    rebuild(fd, true)
                end,
            })
        else
            run_job("Spawn map", function()
                local root, why = load_root(fd, file)
                if root == nil then
                    notify(why or "Damaged file")
                    return
                end
                local list = places_of(root :: Node, nil)
                if #list == 0 then
                    notify("Damaged file")
                    return
                end
                local room = world_room()
                if room <= 0 then
                    notify(string.format("%d Spooner entities already: delete some first", K.MAX_WORLD))
                    return
                end
                -- a map far away: go there first, so its entities stream in where they belong
                local rc = kid(root, "ReferenceCoords")
                local rx, ry, rz = knum(rc, "X"), knum(rc, "Y"), knum(rc, "Z")
                if rx == nil then
                    rx, ry, rz = list[1].x, list[1].y, list[1].z
                end
                local px, py = L.coords()
                if px ~= nil and py ~= nil and rx ~= nil and ry ~= nil and rz ~= nil then
                    local d = math.sqrt((px - rx) ^ 2 + (py - ry) ^ 2)
                    if d > K.FAR_REF then
                        local ok, w = teleport(rx :: number, ry :: number, (rz :: number) + 1, nil)
                        if not ok then
                            notify(w or "Not possible right now")
                            return
                        end
                        L.wait(500)
                    end
                end
                notify(string.format("Spawning %d entities...", math.min(#list, K.MAX_ENTS, room)))
                local made, failed = spawn_places(list, nil, false)
                L.log(string.format("cxml: map %s: %d made, %d failed", file, made, failed))
                if failed > 0 then
                    notify(string.format("Map spawned: %d entities (%d failed, see vise.log)", made, failed))
                else
                    notify(string.format("Map spawned: %d entities", made))
                end
            end)
        end
    end
end

local function build_spooner_vehicles()
    local fd = new_folder("spooner_vehicles", "xml_spooner_vehicles", "More files not shown", 16384)
    local page = folder_page(fd, "Spooner vehicles", "Build name")
    page:action(icon_opts({
        label = "Save my car + attachments",
        instant = true,
        help = "Saves your car and its attached props as a build.",
        on_select = function(_row: any)
            if L.vehicle() == nil then
                notify("Sit in a vehicle first")
                return
            end
            local files = read_folder(fd, true)
            ask_name(fd, "Build " .. tostring(next_number(files, "Build")), {
                fd = fd,
                fn = function(name: string)
                    local car = L.vehicle()
                    if car == nil then
                        notify("Sit in a vehicle first")
                        return
                    end
                    local xml, n = build_xml(name, car :: string)
                    if xml == nil then
                        notify("Not possible right now")
                        return
                    end
                    local ok, res = save_file(fd, name, xml :: string, nil)
                    if ok then
                        notify(string.format("Saved: %s (%d attachment%s)", display(res), n, if n == 1 then "" else "s"))
                    else
                        notify(res)
                    end
                    rebuild(fd, true)
                end,
            })
        end,
    }, IC.save))
    mode_row(page, fd, "Cross on a build", { "Spawn", "Rename", "Delete" }, "What Cross does on a build file.")
    reload_row(page, fd)
    fd.on_file = function(file: string, _row: any)
        local mode = mode_label(fd)
        if mode == "Delete" then
            do_delete(fd, file)
        elseif mode == "Rename" then
            ask_name(fd, display(file), {
                fd = fd,
                fn = function(name: string)
                    local ok, why = rename_file(fd, file, name)
                    if ok then
                        notify("Renamed")
                    else
                        notify(why or "Rename failed. Reload folder")
                    end
                    rebuild(fd, true)
                end,
            })
        else
            run_job("Spawn build", function()
                local root, why = load_root(fd, file)
                if root == nil then
                    notify(why or "Damaged file")
                    return
                end
                if world_room() <= 0 then
                    notify(string.format("%d Spooner entities already: delete some first", K.MAX_WORLD))
                    return
                end
                local c = car_from(root :: Node)
                local car = spawn_car(c, display(file))
                if car == nil then
                    return
                end
                -- into the Spooner database (its tag replaces the garage tag, so Delete previous spawn leaves it)
                adopt(car :: string, "veh", display(file), false, nil, nil)
                local list = places_of(kid(root, "SpoonerAttachments") or root, nil)
                local made, failed = 0, 0
                if #list > 0 then
                    made, failed = spawn_places(list, car, true)
                end
                L.log(string.format("cxml: build %s: %d attachments made, %d failed", file, made, failed))
                if failed > 0 then
                    notify(string.format("Spawned %s (%d attachments failed)", display(file), failed))
                else
                    notify("Spawned " .. display(file))
                end
            end)
        end
    end
end

----------------------------------------------------------------------------- XML Community Menu

local function build_menu()
    local order = (L.ORDER and L.ORDER.xml_community) or 1450
    L.main_entry("XML Community Menu", "xml_community", order, icon_opts({ help = "Saved locations, outfits, cars, model lists and Spooner maps as XML files." }, IC.main))
    local page = L.page("xml_community", "XML Community Menu")
    page:submenu("Teleport Menu", "xml_locations", icon_opts({ help = "Opens Saved locations (XML)." }, IC.teleport))
    page:submenu("Outfits", "xml_outfits", icon_opts({ help = "Opens Saved outfits (XML)." }, IC.outfits))
    page:submenu("Garage", "xml_garage", icon_opts({ help = "Opens Saved cars (XML)." }, IC.garage))
    page:submenu("Model favorites", "xml_model_favorites", icon_opts({ help = "Opens Model favourites lists (XML)." }, IC.favorites))
    page:submenu("Spooner maps", "xml_spooner_maps", icon_opts({ help = "Opens Spooner maps (XML)." }, IC.maps))
    page:submenu("Spooner vehicles", "xml_spooner_vehicles", icon_opts({ help = "Opens Spooner vehicle builds (XML)." }, IC.vehicles))
end

----------------------------------------------------------------------------- API for other sections

local function api_folder(id: any): Folder?
    if type(id) ~= "string" then
        return nil
    end
    local alias = { locations = "teleports", favorites = "model_favorites", maps = "spooner_maps", vehicles = "spooner_vehicles" }
    return FOLDERS[alias[id] or id]
end

local API = {
    -- folder ids: "teleports", "outfits", "garage", "model_favorites", "spooner_maps", "spooner_vehicles"
    list = function(id: string): { string }
        local fd = api_folder(id)
        return if fd ~= nil then sorted_files(read_folder(fd, true)) else {}
    end,
    read = function(id: string, file: string): string?
        local fd = api_folder(id)
        return if fd ~= nil then read_folder(fd, true)[file] else nil
    end,
    -- write(id, name, xml, replace_file?) -> ok, file_or_reason
    write = function(id: string, name: string, xml: string, replace: string?): (boolean, string)
        local fd = api_folder(id)
        if fd == nil or type(xml) ~= "string" then
            return false, "No such folder"
        end
        local ok, res = save_file(fd :: Folder, name, xml, replace)
        if ok then
            rebuild(fd :: Folder, false)
        end
        return ok, res
    end,
    -- job only: the garage XML of a vehicle (visual customization)
    vehicle_xml = function(v: string, name: string): string?
        return vehicle_xml(v, name)
    end,
    -- job only: saves a vehicle into the garage folder -> ok, file_or_reason
    save_vehicle = function(v: string, name: string): (boolean, string)
        local fd = FOLDERS.garage
        local xml = vehicle_xml(v, name)
        if fd == nil or xml == nil then
            return false, "Not possible right now"
        end
        return save_file(fd, name, xml :: string, nil)
    end,
    -- job only: spawns a garage XML text in front of the player -> handle?
    spawn_vehicle_xml = function(xml: string): string?
        local root = parse_xml(xml)
        if root == nil then
            return nil
        end
        return spawn_car(car_from(root :: Node), tostring((root :: Node).attr.name or "car"))
    end,
    -- outfit XML from items ("0x<variant8><item8>") -> string
    outfit_xml = function(name: string, model: string?, base: number?, items: { string }): string
        return outfit_xml(name, { model = model_ref(model), base = base or 0, items = items })
    end,
    parse = parse_xml,
}

-- Garage Menu > Export the 10 slots (vehicle_spawn): cars = { [slot] = { m = model, n = name,
-- d = dirt 0..100, i = { part items } } } -> how many were written. One file per slot,
-- "Bank <b> slot <s>.xml"; exporting again replaces them.
local function garage_export(bank: number, cars: any): number
    local fd = FOLDERS.garage
    if fd == nil or type(cars) ~= "table" then
        return 0
    end
    local files = table.clone(read_folder(fd, true))
    local n = 0
    for slot = 1, 10 do
        local c = cars[slot]
        if type(c) == "table" then
            local model = model_ref(c.m)
            if model == nil and type(c.m) == "string" then
                model = model_ref(L.model_hash(c.m))
            end
            if model ~= nil then
                local name = string.format("Bank %d slot %d", math.floor(tonumber(bank) or 1), slot)
                local t = { '<Vehicle version="1" name="', esc(tostring(c.n or name)), '"><Model hash="',
                    hex64(model) or esc(model), '"/><VehicleProperties neon="0"><Dirt>', num((tonumber(c.d) or 0) / 100, 2), "</Dirt>" }
                if type(c.i) == "table" then
                    for k, it in ipairs(c.i) do
                        local h = u32_of(it)
                        if h ~= nil and h ~= 0 and k <= K.MAX_PARTS then
                            table.insert(t, '<Part hash="' .. hex32(h) .. '"/>')
                        end
                    end
                end
                table.insert(t, "</VehicleProperties></Vehicle>")
                files[name .. ".xml"] = table.concat(t)
                n += 1
            end
        end
    end
    if n == 0 then
        return 0
    end
    local ok, why = write_folder(fd, files)
    if not ok then
        notify(why or "Not saved")
        return 0
    end
    L.log(string.format("xml garage: bank %d: %d cars exported", math.floor(tonumber(bank) or 1), n))
    rebuild(fd, false)
    return n
end

----------------------------------------------------------------------------- section entry points

function S.init(Lapi: any)
    L = Lapi
    build_menu()
    build_locations()
    build_outfits()
    build_garage()
    build_model_favorites()
    build_spooner_maps()
    build_spooner_vehicles()
    if type(L.shared) ~= "table" then
        L.shared = {}
    end
    L.shared.xml = API
    L.shared.xml_garage_export = garage_export
end

function S.on_unload(_reason: string)
    pending = nil
    outfit_busy = false
    -- a teleport cut short by the reload: let go of the player / vehicle it was holding
    local e = tp_entity
    tp_entity = nil
    tp_busy = false
    if e ~= nil and L ~= nil and L.exists(e) then
        freeze(e, false)
    end
    if L ~= nil and type(L.shared) == "table" and L.shared.xml == API then
        L.shared.xml = nil
        if L.shared.xml_garage_export == garage_export then
            L.shared.xml_garage_export = nil
        end
    end
end

return S
