-- Leonida Menu (PC) - section "world_ipl": the v0.7 IPL Menu (`ipl`), Interiors (`interiors`),
-- All IPLs (`ipl_all`), Particles Menu (`particles`) and More particles (`particles_more`).
-- Contract: docs/CORE_API.md. Rows, labels, order, ranges, defaults and icons: docs/v07/spec_v07.json.
-- Per-row notes: docs/sections_v07/world_ipl.md.
--
-- Where the data comes from (read from the v0.7 menu image, tmp/v07/menu07.elf, nothing run):
--   * IPL Menu rows (PS5 action 69, param 0..11): table at menu va 0x14c4b0, 12 x 32 bytes
--     {f32 x, y, z, u32 flag, u64 IPL key, u64 second key}. The tick handler holds you over
--     (x, y, z + 1), probes the ground from z + 2 and takes it when it is above z - 2; after
--     600 frames without a floor it unloads and puts you back ("Unload / back", param -1).
--   * Interiors (PS5 action 67, param 0..7): table at menu va 0x14c3b0, 8 x 32 bytes
--     {f32 x, y, z, u32 radius, u32 entity set hash x 4}. The interior at (x, y, z + 1) is found,
--     pinned in memory, and its entity sets are switched with the "Mission props" toggle:
--     ACTIVATE(id, set, 0, true) for the ones not active yet, DEACTIVATE(id, set, true) for the
--     ones it switched on. "Unload interior" switches them back and unpins (no teleport back).
--   * All IPLs: the loader's LHM1 blob (docs/v07/data/ipl_maps.json, 1,729 sets in 11 groups),
--     converted to data/ipl_sets_1..3.luau and loaded the first time a group is opened.
--     Each set: key, x y z, a floor range z..w, and its related sets: the last d are loaded
--     with it, the others are its other states and are removed while it is loaded.
-- IPLs on 1.0.2.1 are 64-bit MM3 hashes: STREAMING::REQUEST_IPL_HASH / REMOVE_IPL_HASH /
-- IS_IPL_ACTIVE_HASH ("u64"), VISE docs/re-deep/interiors-props-timecycles-1.0.2.1.md section 2
-- (_EVICT_IPL_HASH is a misnamed REQUEST and is never used). Interior entity sets are JOAAT32.
-- Every set this menu changes remembers its state from before; "Unload / back" puts every one of
-- them back and returns you to where you were before the first load.
--
-- Particles: the unnamed start natives with joaat effect names in the always-loaded `core`
-- asset, and only effect names seen working on 1.0.2.1 (Kerosene research/sandbox/NOTES.md,
-- VISE plugins/vise-menu/src/sandbox_toys.cpp). The PS5 effects that have no known PC name
-- (cash, feathers, water, fireflies ...) are played with the closest working effect and a
-- colour tint (docs/sections_v07/world_ipl.md lists each one).
--
-- Nothing here saves the game or writes save data.

local PADX = require("leonida/pad") -- controller reads with the helper fallback
local S = {}

local L: any = nil -- the core API, set in init

----------------------------------------------------------------------------- small helpers

local TWO32 = 4294967296

local function s32(h: number): number
    if h >= 2147483648 then
        return h - TWO32
    end
    return h
end

local function finite(v: any): boolean
    return type(v) == "number" and v == v and v > -1e9 and v < 1e9
end

local function now(): number
    return L.time()
end

local function clock(): number
    return vise.time.clock()
end

-- v0.7 row icon: the hash stays in opts.icon_hash; opts.icon (the drawn glyph) only when the core
-- maps the hash (L.icon_glyph), so an unmapped hash is never drawn as text.
local function icon_opts(o: any, hash: string?): any
    if hash ~= nil then
        o.icon_hash = hash
        if type(L.icon_glyph) == "function" then
            local ok, g = pcall(L.icon_glyph, hash)
            if ok and type(g) == "string" and g ~= "" then
                o.icon = g
            end
        end
    end
    return o
end

local function tenths(v: number): string
    return string.format("%.1f", v / 10)
end

----------------------------------------------------------------------------- entity helpers

-- Entities this menu froze and has not unfrozen yet: a hot reload in the middle of a load (the
-- job dies with the old version) must not leave you frozen, so on_unload unfreezes these.
local frozen: { [string]: boolean } = {}

local function freeze(e: string, on: boolean)
    pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", e, on)
    frozen[e] = if on then true else nil
end

local function put(e: string, x: number, y: number, z: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", e, x, y, z, false, false, false, 0.0)
end

local function stop_moving(e: string)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VELOCITY", "h,v3->", e, 0.0, 0.0, 0.0)
end

local function set_heading(e: string, h: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", e, h)
end

local function request_collision(x: number, y: number, z: number)
    pcall(vise.native.call, "STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", x, y, z)
end

local function collision_loaded(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::HAS_COLLISION_LOADED_AROUND_ENTITY", "h->b", e)
    return ok and yes == true
end

local gz_buf = buffer.create(16)
local gn_buf = buffer.create(16)
-- The highest solid surface under (x, y, from_z), or nil (only where collision is loaded).
local function ground_z(x: number, y: number, from_z: number): number?
    buffer.fill(gz_buf, 0, 0)
    local ok, hit = pcall(vise.native.call, "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", x, y, from_z, gz_buf, gn_buf)
    if ok and hit == true then
        local z = buffer.readf32(gz_buf, 0)
        if finite(z) and z > -300 and z < 3000 then
            return z
        end
    end
    return nil
end

-- What moves: your vehicle when you sit in one, else you.
local function mover(): (string?, boolean)
    local ped = L.ped()
    if ped == nil then
        return nil, false
    end
    local veh = L.vehicle(ped)
    if veh ~= nil then
        return veh, true
    end
    return ped, false
end

local function settle(e: string, is_veh: boolean)
    stop_moving(e)
    if is_veh then
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,b,i32,b->b", e, true, 0, true)
    end
end

-- Holds e over (x, y, hold_z) while the collision streams in, probing the ground from probe_from;
-- a floor between gmin and gmax that stays put for 0.25 s is taken and e lands on it.
-- Returns the floor, or nil after `timeout` s (e is then still frozen at hold_z). Job only.
local function land(e: string, is_veh: boolean, x: number, y: number, hold_z: number, probe_from: number,
    gmin: number, gmax: number, timeout: number): number?
    freeze(e, true)
    put(e, x, y, hold_z)
    local t_end = clock() + timeout
    local last: number? = nil
    local since = 0
    while clock() < t_end do
        L.wait(0)
        if not L.exists(e) then
            return nil
        end
        request_collision(x, y, hold_z)
        put(e, x, y, hold_z)
        stop_moving(e)
        local g = ground_z(x, y, probe_from)
        if g ~= nil and g >= gmin and g <= gmax then
            if last ~= nil and math.abs(g - (last :: number)) < 0.5 then
                if clock() - since >= 0.25 and collision_loaded(e) then
                    put(e, x, y, g + (if is_veh then 1.2 else 1.0))
                    freeze(e, false)
                    settle(e, is_veh)
                    return g
                end
            else
                last = g
                since = clock()
            end
        else
            last = nil
        end
    end
    return nil
end

-- Puts e back at a remembered spot (it stood there, so the height is right): held there until
-- the collision around it has loaded (3 s at most). Job only.
local function put_back(e: string, is_veh: boolean, x: number, y: number, z: number, h: number?)
    freeze(e, true)
    put(e, x, y, z + 0.3)
    if h ~= nil then
        set_heading(e, h)
    end
    local t_end = clock() + 3.0
    local t_min = clock() + 0.25
    while clock() < t_end do
        L.wait(0)
        if not L.exists(e) then
            return
        end
        request_collision(x, y, z)
        put(e, x, y, z + 0.3)
        if clock() >= t_min and collision_loaded(e) then
            break
        end
    end
    freeze(e, false)
    settle(e, is_veh)
end

----------------------------------------------------------------------------- IPL switching

local function ipl_arg(key: string): string
    return "0x" .. string.upper(key)
end

local function ipl_active(key: string): boolean
    local ok, yes = pcall(vise.native.call, "STREAMING::IS_IPL_ACTIVE_HASH", "u64->b", ipl_arg(key))
    return ok and yes == true
end

local function ipl_request(key: string)
    pcall(vise.native.call, "STREAMING::REQUEST_IPL_HASH", "u64->", ipl_arg(key))
end

local function ipl_remove(key: string)
    pcall(vise.native.call, "STREAMING::REMOVE_IPL_HASH", "u64->", ipl_arg(key))
end

local ipl = {
    orig = {} :: { [string]: boolean }, -- every set this menu changed: its state before
    ret = nil :: any, -- { x, y, z, h }: where you were before the first load
    held = nil :: string?, -- the entity held in place when no floor was found
    curated = nil :: number?, -- the IPL Menu row loaded last
    busy = false,
    cache = {} :: { [string]: any }, -- key -> { t, on } for the All IPLs ticks
}

-- The interior loader's busy flag (set further down): IPL and interior loads both move you,
-- so only one of them runs at a time.
local int_busy_flag = false
local function int_busy(): boolean
    return int_busy_flag
end

local function ipl_set(key: string, on: boolean)
    if ipl.orig[key] == nil then
        ipl.orig[key] = ipl_active(key)
    end
    if on then
        ipl_request(key)
    else
        ipl_remove(key)
    end
    ipl.cache[key] = nil
end

-- Loads a set with its related sets: the other states go, the companions (the last d) come too.
local function load_set(key: string, deps: { string }, d: number)
    local n = #deps
    for i = 1, n - d do
        ipl_set(deps[i], false)
    end
    ipl_set(key, true)
    for i = math.max(1, n - d + 1), n do
        ipl_set(deps[i], true)
    end
end

-- Every set this menu changed back to how it was.
local function restore_ipls(): number
    local n = 0
    for key, was in pairs(ipl.orig) do
        if was then
            ipl_request(key)
        else
            ipl_remove(key)
        end
        n += 1
    end
    ipl.orig = {}
    ipl.cache = {}
    return n
end

local function save_return()
    if ipl.ret ~= nil then
        return
    end
    local e = mover()
    if e == nil then
        return
    end
    local x, y, z = L.coords(e)
    if x ~= nil then
        ipl.ret = { x = x, y = y, z = z, h = L.heading(e) }
    end
end

local function release_hold()
    local e = ipl.held
    ipl.held = nil
    if e ~= nil and L.exists(e) then
        freeze(e, false)
    end
end

-- Waits until the game reports the set as active (1.5 s at most). Job only.
local function wait_active(key: string): boolean
    local t_end = clock() + 1.5
    repeat
        if ipl_active(key) then
            return true
        end
        L.wait(50)
    until clock() >= t_end
    return ipl_active(key)
end

-- "Unload / back": every changed set back, and you back where you were. Job only.
local function unload_back(quiet: boolean?)
    release_hold()
    local n = restore_ipls()
    ipl.curated = nil
    local r = ipl.ret
    ipl.ret = nil
    if r ~= nil then
        local e, is_veh = mover()
        if e ~= nil then
            put_back(e, is_veh, r.x, r.y, r.z, r.h)
        end
    end
    if not quiet then
        if n == 0 and r == nil then
            L.notify("No map set loaded")
        else
            L.notify("Map sets unloaded")
        end
    end
end

-- IPL Menu rows: menu va 0x14c4b0 (x y z = where you land, flag, keys), with the set data of the
-- first key from the LHM1 blob (related sets, d = how many of them come along).
local CURATED = {
    { label = "Street Trash III", x = 2217, y = -6543, z = 150, flag = 0, key = "c2e80f6d4f63d7d0", d = 0,
      deps = { "db5642eb33e21097", "e538fbc2ac3cccb4", "eaa27f1697d2997b", "1b90534324fa5b00" } },
    { label = "Time Jackers", x = 1594, y = -6342, z = 160, flag = 1, key = "db5642eb33e21097", d = 0,
      deps = { "c2e80f6d4f63d7d0", "e538fbc2ac3cccb4", "eaa27f1697d2997b" } },
    { label = "Tenebrae Lux", x = -10033, y = -2846, z = 32.6, flag = 0, key = "7b71561609a49f33", d = 0,
      deps = { "6ce6d906e7d752cd", "d87a7164e0a4a84c", "afb2519811c484dd" } },
    { label = "Bang For Your Buck 1", x = -9472, y = -2430, z = 160, flag = 1, key = "6ce6d906e7d752cd", d = 0,
      deps = { "d87a7164e0a4a84c", "afb2519811c484dd", "7b71561609a49f33" } },
    { label = "Bang For Your Buck 2", x = -9472, y = -2430, z = 160, flag = 1, key = "d87a7164e0a4a84c", d = 0,
      deps = { "6ce6d906e7d752cd", "afb2519811c484dd", "7b71561609a49f33" } },
    { label = "Bang For Your Buck 3", x = -9472, y = -2430, z = 160, flag = 1, key = "afb2519811c484dd", d = 0,
      deps = { "6ce6d906e7d752cd", "d87a7164e0a4a84c", "7b71561609a49f33" } },
    { label = "UFO mothership", x = -5057.3, y = -2429, z = 150, flag = 0, key = "6afca55267d0977a", d = 0,
      deps = { "56c0a8900381b55f" } },
    { label = "Telenovela town", x = 1470.3, y = -7043.3, z = 53.5, flag = 0, key = "3d602b8c722e8077", d = 2,
      deps = { "e092a3f4af225fd5", "7848d1f85e298584" }, key2 = "7848d1f85e298584" },
    { label = "Malibu Club", x = 1300, y = 1600, z = 300, flag = 0, key = "687d0331e5b2d98d", d = 0, deps = {} },
    { label = "Cargo ship", x = 4705, y = -3719, z = 25.8, flag = 0, key = "da519eaddd5873ea", d = 1,
      deps = { "a17e7276459c7b89" }, key2 = "a17e7276459c7b89" },
    { label = "President's office", x = -1382.2, y = 618, z = 819.6, flag = 0, key = "023f60663db9f400", d = 0, deps = {} },
    { label = "Jason's crash pad", x = -240, y = -195, z = 251, flag = 0, key = "1ab9dae180c7b8e4", d = 0, deps = {} },
}

local function load_curated(i: number)
    local c = CURATED[i]
    if c == nil then
        return
    end
    if ipl.busy or int_busy() then
        L.notify("Busy, try again")
        return
    end
    local e, is_veh = mover()
    if e == nil then
        L.notify("No player")
        return
    end
    ipl.busy = true
    local ok, err = pcall(function()
        release_hold()
        -- you may stand on the map loaded before (a sky stage): held while it goes
        local had_ret = ipl.ret ~= nil
        if had_ret then
            freeze(e :: string, true)
        end
        -- one map at a time: the one loaded before goes first
        if next(ipl.orig) ~= nil then
            restore_ipls()
        end
        save_return()
        load_set(c.key, c.deps, c.d)
        if c.key2 ~= nil then
            ipl_set(c.key2, true)
        end
        if not wait_active(c.key) then
            if had_ret then
                -- the earlier map is gone too: back to where you stood before it
                unload_back(true)
            else
                restore_ipls()
                ipl.ret = nil
            end
            L.notify(c.label .. ": the game did not switch this map set")
            return
        end
        ipl.curated = i
        local g = land(e :: string, is_veh, c.x, c.y, c.z + 1, c.z + 2, c.z - 2, c.z + 2.5, 10)
        if g == nil then
            freeze(e :: string, false)
            L.notify(c.label .. ": no floor found, back")
            unload_back(true)
            return
        end
        L.notify(c.label .. " loaded")
    end)
    ipl.busy = false
    if not ok then
        L.log("world_ipl: " .. c.label .. ": " .. L.err_text(err))
        if L.exists(e) then
            freeze(e :: string, false)
        end
        L.notify(c.label .. " failed (see vise.log)")
    end
end

----------------------------------------------------------------------------- All IPLs data

local GROUPS = {
    "Showcase", "Minigames", "Interiors", "Story scenes & aftermath", "Ships & sea",
    "Sky & out-of-map", "Drug labs", "Events & set dressing", "Active sets (turn off)",
    "Misc", "Empty (no data)",
}
local GROUP_PART = {
    ["Showcase"] = 1, ["Minigames"] = 1, ["Interiors"] = 1, ["Story scenes & aftermath"] = 1,
    ["Ships & sea"] = 1, ["Sky & out-of-map"] = 2, ["Drug labs"] = 2, ["Events & set dressing"] = 2,
    ["Active sets (turn off)"] = 3, ["Misc"] = 3, ["Empty (no data)"] = 3,
}

local parts: { [number]: any } = {}
local parsed: { [string]: { any } } = {}

-- The data file of one group, loaded the first time one of its groups is opened.
local function data_part(n: number): any
    local got = parts[n]
    if got ~= nil then
        return got
    end
    local ok, mod = false, nil
    if n == 1 then
        ok, mod = pcall(require, "leonida/sections/data/ipl_sets_1")
    elseif n == 2 then
        ok, mod = pcall(require, "leonida/sections/data/ipl_sets_2")
    elseif n == 3 then
        ok, mod = pcall(require, "leonida/sections/data/ipl_sets_3")
    end
    if not ok or type(mod) ~= "table" or type(mod.cats) ~= "table" then
        L.log_once("ipl_data" .. tostring(n), "world_ipl: IPL data part " .. tostring(n) .. " missing: " .. tostring(mod))
        return nil
    end
    parts[n] = mod
    return mod
end

-- The record strings of a group (one string.split; each record is parsed when its row is added).
local function group_raw(group: string): { string }
    local part = GROUP_PART[group]
    local mod = if part ~= nil then data_part(part) else nil
    local text = if mod ~= nil then mod.cats[group] else nil
    if type(text) == "string" and text ~= "" then
        return string.split(text, ";")
    end
    return {}
end

-- One record "name|key|x|y|z|w|d|deps", or nil when it is malformed.
local function parse_rec(r: string): any
    local f = string.split(r, "|")
    if #f < 7 then
        return nil
    end
    local deps = {}
    if f[8] ~= nil and f[8] ~= "" then
        deps = string.split(f[8], ",")
    end
    return {
        name = f[1],
        key = f[2],
        x = tonumber(f[3]) or 0,
        y = tonumber(f[4]) or 0,
        z = tonumber(f[5]) or 0,
        w = tonumber(f[6]) or 0,
        d = tonumber(f[7]) or 0,
        deps = deps,
    }
end

-- On/off of a set for the row tick, read again at most once a second per set.
local function set_on_cached(key: string): boolean
    local c = ipl.cache[key]
    local t = now()
    if c ~= nil and t - c.t < 1 then
        return c.on
    end
    local on = ipl_active(key)
    ipl.cache[key] = { t = t, on = on }
    return on
end

local function has_place(rec: any): boolean
    return finite(rec.x) and finite(rec.y) and finite(rec.z) and (rec.x ~= 0 or rec.y ~= 0)
end

-- Takes you to a set: held over it while it streams, landing on a floor between w and z; with
-- no floor you stay held there (the PS5 turns No clip on). Job only.
local function go_to_set(rec: any)
    if not has_place(rec) then
        L.notify(rec.name .. ": no position for this set")
        return
    end
    local e, is_veh = mover()
    if e == nil then
        L.notify("No player")
        return
    end
    release_hold()
    save_return()
    local top = math.max(rec.z, rec.w)
    local bottom = math.min(rec.z, rec.w)
    local g = land(e :: string, is_veh, rec.x, rec.y, top + 1, top + 1, bottom - 1, top + 1.5, 8)
    if g == nil and L.exists(e) then
        ipl.held = e
        L.notify(string.format("No floor in %d..%d: held in place (IPL Menu > Unload / back)", math.floor(bottom), math.floor(top)))
    end
end

local function toggle_set(rec: any)
    if ipl.busy or int_busy() then
        L.notify("Busy, try again")
        return
    end
    ipl.busy = true
    local ok, err = pcall(function()
        if ipl_active(rec.key) then
            ipl_set(rec.key, false)
            L.notify(rec.name .. ": off")
            return
        end
        -- the states before this press, to undo it if the game does not take the set
        local before: { [string]: boolean } = { [rec.key] = false }
        for _, k in ipairs(rec.deps) do
            before[k] = ipl_active(k)
        end
        load_set(rec.key, rec.deps, rec.d)
        if not wait_active(rec.key) then
            for k, was in pairs(before) do
                if was then
                    ipl_request(k)
                else
                    ipl_remove(k)
                end
                ipl.cache[k] = nil
            end
            L.notify(rec.name .. ": the game did not switch this set")
            return
        end
        if not has_place(rec) then
            L.notify(rec.name .. ": on") -- no position in the data: switched only
            return
        end
        go_to_set(rec)
    end)
    ipl.busy = false
    if not ok then
        L.log("world_ipl: set " .. tostring(rec.name) .. ": " .. L.err_text(err))
        L.notify(tostring(rec.name) .. " failed (see vise.log)")
    end
end

local ipl_all_shown: string? = nil -- group shown on the page ("" = the group list)

local function set_row(page: any, n: number, rec: any)
    page:action({
        id = "set" .. tostring(n),
        label = rec.name,
        help = "Cross: switch it on and go there (on: switch it off). Square: go there.",
        value_text = function(_row: any): string?
            if set_on_cached(rec.key) then
                return "on"
            end
            return nil
        end,
        on_select = function(_row: any)
            toggle_set(rec)
        end,
        on_alt = function(_row: any)
            L.run("ipl_go", function()
                if ipl.busy or int_busy() then
                    L.notify("Busy, try again")
                    return
                end
                ipl.busy = true
                local ok, err = pcall(go_to_set, rec)
                ipl.busy = false
                if not ok then
                    L.log("world_ipl: go " .. tostring(rec.name) .. ": " .. L.err_text(err))
                end
            end)
        end,
    })
end

-- A group's rows are added BUILD_PER_TICK a tick from S.on_tick, never all in one tick (the
-- biggest group has 428 sets; a big build in one tick is a frame hitch in game). The first tick
-- only requires the data part and splits the group into records; each record is parsed when its
-- row is added. A "Loading..." row stays last until the group is complete.
local BUILD_PER_TICK = 40
local build = {
    page = nil :: any, -- the page being filled, nil when idle
    group = "",
    raw = nil :: { string }?, -- record strings (first build of the group)
    sets = nil :: { any }?, -- parsed records (complete when raw is nil)
    i = 0, -- records done
    loading = nil :: any, -- the "Loading..." row
}

local function build_stop()
    build.page = nil
    build.raw = nil
    build.sets = nil
    build.loading = nil
    build.i = 0
end

local function build_step()
    local page = build.page
    if page == nil then
        return
    end
    if build.sets == nil then
        local done = parsed[build.group]
        if done ~= nil then
            build.sets = done
        else
            build.raw = group_raw(build.group)
            build.sets = {}
        end
        build.i = 0
        return
    end
    if build.loading ~= nil then
        page:remove(build.loading)
        build.loading = nil
    end
    local sets = build.sets :: { any }
    local raw = build.raw
    local n = if raw ~= nil then #raw else #sets
    local last = math.min(n, build.i + BUILD_PER_TICK)
    for i = build.i + 1, last do
        if raw ~= nil then
            local rec = parse_rec(raw[i])
            if rec ~= nil then
                table.insert(sets, rec)
                set_row(page, #sets, rec)
            end
        else
            set_row(page, i, sets[i])
        end
    end
    build.i = last
    if last < n then
        build.loading = page:info({ id = "loading", label = "Loading..." })
        return
    end
    if raw ~= nil then
        parsed[build.group] = sets
    end
    if #sets == 0 then
        page:info({ id = "empty", label = "Nothing in this group" })
    end
    build_stop()
end

local function fill_ipl_all(page: any, param: any)
    local want = if type(param) == "string" and GROUP_PART[param] ~= nil then param else ""
    if ipl_all_shown == want and #page:rows_list() > 0 then
        -- menu closed and opened again on the same frame: the rows are right (or still being added)
        return
    end
    ipl_all_shown = want
    build_stop()
    page:clear()
    if want ~= "" then
        page.title = want
        build.page = page
        build.group = want
        build.loading = page:info({ id = "loading", label = "Loading..." })
        return
    end
    page.title = "All IPLs"
    for _, g in ipairs(GROUPS) do
        page:submenu(g, "ipl_all", { id = "grp." .. g, param = g, help = "Hidden map sets: " .. g .. "." })
    end
end

----------------------------------------------------------------------------- interiors

-- Interiors rows: menu va 0x14c3b0 (x y z, radius, entity sets: JOAAT32).
local INTERIORS = {
    { label = "Cecilia's Mansion", x = -1417.3, y = 3367.7, z = 33.7, r = 27, sets = { 0xBCB2429E } },
    { label = "Cellerica Center", x = -1294.6, y = 2700.0, z = 11.15, r = 42, sets = { 0x7F2FE38F, 0x851BC8DD } },
    { label = "Anglin Courthouse", x = -709.02, y = 800.56, z = 101.88, r = 27, sets = { 0x2F0A6F59, 0x76457DD2, 0x5F9A507C, 0x8EF9AF3A } },
    { label = "Galina Opera House", x = -491.7, y = 700.7, z = 4.2, r = 52, sets = { 0x17D04B4B, 0x8DA1A4AD, 0xBA85A1C5 } },
    { label = "Vice-Dale Police Dept.", x = -793.5, y = 804.2, z = 5.6, r = 37, sets = {} },
    { label = "Limit Tower", x = -901.14, y = -133.73, z = 113.83, r = 28, sets = { 0x2F0A6F59, 0xC284DD70 } },
    { label = "Kensinger Tower", x = -744.38, y = 318.84, z = 3.5, r = 29, sets = {} },
    { label = "Leonida State Prison", x = -5022.2, y = 1750.32, z = 30.1, r = 36, sets = { 0x7593B35A, 0xBC8BC14D, 0xCDFE6432 } },
}

local int = {
    idx = nil :: number?,
    id = 0,
    on = {} :: { number }, -- entity sets this menu switched on
}
local mission_row: any = nil

local function interior_ok(id: number): boolean
    if id == 0 then
        return false
    end
    local ok, yes = pcall(vise.native.call, "INTERIOR::IS_VALID_INTERIOR", "i32->b", id)
    return ok and yes == true
end

-- Mission props on (true) or off (false) for the loaded interior.
local function apply_sets(on: boolean)
    local it = if int.idx ~= nil then INTERIORS[int.idx :: number] else nil
    if it == nil or not interior_ok(int.id) then
        int.on = {}
        return
    end
    if on then
        for _, set in ipairs(it.sets) do
            local ok, active = pcall(vise.native.call, "INTERIOR::IS_INTERIOR_ENTITY_SET_ACTIVE", "i32,u32->b", int.id, set)
            if not (ok and active == true) and table.find(int.on, set) == nil then
                pcall(vise.native.call, "INTERIOR::ACTIVATE_INTERIOR_ENTITY_SET", "i32,u32,i32,b->", int.id, set, 0, true)
                table.insert(int.on, set)
            end
        end
    else
        for _, set in ipairs(int.on) do
            pcall(vise.native.call, "INTERIOR::DEACTIVATE_INTERIOR_ENTITY_SET", "i32,u32,b->", int.id, set, true)
        end
        int.on = {}
    end
end

local function unload_interior(): boolean
    if int.idx == nil then
        return false
    end
    apply_sets(false)
    if interior_ok(int.id) then
        pcall(vise.native.call, "INTERIOR::UNPIN_INTERIOR", "i32->", int.id)
    end
    int.idx = nil
    int.id = 0
    int.on = {}
    return true
end

-- Finds the interior at the spot, pins it, lands you inside. Job only.
local function load_interior(i: number)
    local it = INTERIORS[i]
    if it == nil then
        return
    end
    if int_busy_flag or ipl.busy then
        L.notify("Busy, try again")
        return
    end
    local e, is_veh = mover()
    if e == nil then
        L.notify("No player")
        return
    end
    int_busy_flag = true
    local ok, err = pcall(function()
        unload_interior()
        freeze(e :: string, true)
        put(e :: string, it.x, it.y, it.z + 1)
        local id = 0
        local ready = false
        local t_end = clock() + 10
        while clock() < t_end do
            L.wait(0)
            if not L.exists(e) then
                return
            end
            request_collision(it.x, it.y, it.z + 1)
            put(e :: string, it.x, it.y, it.z + 1)
            stop_moving(e :: string)
            if id == 0 then
                local okc, got = pcall(vise.native.call, "INTERIOR::GET_INTERIOR_AT_COORDS", "v3->i32", it.x, it.y, it.z + 1)
                if okc and type(got) == "number" and interior_ok(got) then
                    id = got
                    pcall(vise.native.call, "INTERIOR::PIN_INTERIOR_IN_MEMORY", "i32->", id)
                    -- recorded at once, so "Unload interior" / unload unpin it whatever happens next
                    int.idx = i
                    int.id = id
                    int.on = {}
                end
            elseif not ready then
                local okr, yes = pcall(vise.native.call, "INTERIOR::IS_INTERIOR_READY", "i32->b", id)
                ready = okr and yes == true
            end
            if ready and collision_loaded(e :: string) then
                break
            end
        end
        int.idx = i
        int.id = id
        if id ~= 0 and mission_row ~= nil and mission_row.value == true then
            apply_sets(true)
        end
        local g = land(e :: string, is_veh, it.x, it.y, it.z + 1, it.z + 1.5, it.z - 3, it.z + 1.5, 2)
        if g == nil and L.exists(e) then
            put(e :: string, it.x, it.y, it.z)
            freeze(e :: string, false)
            settle(e :: string, is_veh)
        end
        if id == 0 then
            L.notify(it.label .. ": interior not found, teleported only")
        else
            L.notify(it.label .. " loaded")
        end
    end)
    int_busy_flag = false
    if not ok then
        L.log("world_ipl: interior " .. it.label .. ": " .. L.err_text(err))
        if L.exists(e) then
            freeze(e :: string, false)
        end
        L.notify(it.label .. " failed (see vise.log)")
    end
end

----------------------------------------------------------------------------- particles engine

local CORE_ASSET = 0xC27BFEA1 -- joaat("core"), always loaded by the game

-- Effects of `core` seen working on 1.0.2.1. once = a real one-shot effect, else a looped one
-- played as a burst for ms. col = the tint that brings a stand-in effect closer to the PS5 one.
local FX: { [string]: any } = {
    -- One-shot FX (v0.7 order)
    ["Cash burst"] = { fx = "ent_amb_electric_sparks_lrg", ms = 500, col = { 1.0, 0.82, 0.2 } },
    ["Flashbang"] = { fx = "exp_air_grenade", once = true, scale = 0.5 },
    ["Barrel blast"] = { fx = "exp_air_grenade", once = true, scale = 1.6 },
    ["Blood mist"] = { fx = "ent_amb_wind_dust_lrg", ms = 1200, col = { 0.55, 0.02, 0.02 } },
    ["Sparks"] = { fx = "ent_amb_electric_sparks_lrg", ms = 700 },
    ["Firework"] = { fx = "ent_anm_electric_sparks_burst_loop", ms = 1200, col = { 1.0, 0.45, 0.9 } },
    ["Feathers"] = { fx = "ent_amb_wind_dust_lrg", ms = 1500, col = { 1.0, 1.0, 1.0 } },
    ["Water blast"] = { fx = "veh_air_downwash_dirt", ms = 1000, col = { 0.5, 0.72, 1.0 } },
    ["Cash debris"] = { fx = "ent_amb_scrape_sparks_loop", ms = 1000, col = { 0.45, 1.0, 0.45 } },
    -- also offered to Weapon > Impact FX through L.shared.particles
    ["RPG blast"] = { fx = "exp_air_grenade", once = true, scale = 1.0 },
    ["Electric"] = { fx = "ent_amb_electric_crackle", ms = 1000 },
    ["Embers"] = { fx = "ent_amb_scrape_sparks_loop", ms = 900 },
    ["Blood burst"] = { fx = "ent_amb_wind_dust_lrg", ms = 700, col = { 0.6, 0.0, 0.0 } },
    ["Glass"] = { fx = "ent_amb_electric_sparks_lrg", ms = 400, col = { 0.8, 0.95, 1.0 } },
    ["Dust"] = { fx = "ent_amb_wind_dust_lrg", ms = 1500 },
    ["Sand"] = { fx = "ent_amb_wind_dust_lrg", ms = 1200, col = { 0.92, 0.8, 0.5 } },
    ["Water"] = { fx = "veh_air_downwash_dirt", ms = 900, col = { 0.5, 0.72, 1.0 } },
}

-- Looped effects (v0.7 order, after Off).
local LOOP: { [string]: any } = {
    ["Fire"] = { fx = "ent_amb_fire_torch" },
    ["Lightning"] = { fx = "ent_amb_electric_crackle", col = { 0.65, 0.75, 1.0 } },
    ["Smoke"] = { fx = "veh_engine_smoke_plane" },
    ["Sparks"] = { fx = "ent_amb_electric_sparks_lrg" },
    ["Flare"] = { fx = "ent_amb_fire_flare" },
    ["Sparkler"] = { fx = "ent_amb_fire_sparkler" },
    ["Bonfire"] = { fx = "ent_amb_fire_bonfire" },
    ["Steam"] = { fx = "veh_engine_smoke_heli" },
    ["Snow"] = { fx = "veh_engine_smoke_plane_prop", col = { 1.0, 1.0, 1.0 } },
    ["Fireflies"] = { fx = "ent_amb_scrape_sparks_loop", col = { 0.8, 1.0, 0.3 }, scale = 0.6 },
    ["Butterflies"] = { fx = "ent_amb_wind_dust_lrg", col = { 1.0, 0.6, 0.1 } },
    ["Bees"] = { fx = "ent_amb_wind_dust_lrg", col = { 1.0, 0.85, 0.1 }, scale = 0.6 },
    ["Embers"] = { fx = "ent_amb_scrape_sparks_loop" },
    ["Fountain"] = { fx = "veh_air_downwash_dirt", col = { 0.5, 0.75, 1.0 } },
    ["Leaves"] = { fx = "ent_amb_wind_dust_lrg", col = { 0.4, 0.8, 0.2 } },
}

local ONE_SHOT_ITEMS = { "Cash burst", "Flashbang", "Barrel blast", "Blood mist", "Sparks", "Firework", "Feathers", "Water blast", "Cash debris" }
local LOOP_ITEMS = { "Off", "Fire", "Lightning", "Smoke", "Sparks", "Flare", "Sparkler", "Bonfire", "Steam", "Snow", "Fireflies", "Butterflies", "Bees", "Embers", "Fountain", "Leaves" }
local EXHAUST_ITEMS = { "Off", "Backfire pops", "Nitrous flame", "Coal roll (R2)", "Afterburner" }
local COLOUR_ITEMS = { "Natural", "Red", "Green", "Blue", "Purple", "Gold", "Rainbow" }
local COLOURS: { [string]: { number } } = {
    ["Red"] = { 1.0, 0.1, 0.1 },
    ["Green"] = { 0.15, 1.0, 0.2 },
    ["Blue"] = { 0.15, 0.35, 1.0 },
    ["Purple"] = { 0.7, 0.2, 1.0 },
    ["Gold"] = { 1.0, 0.78, 0.15 },
}
-- One-shot on: PED::GET_PED_BONE_INDEX tags (SKEL_Head, SKEL_R_Hand, SKEL_L_Hand, SKEL_R_Foot);
-- Body = the entity itself.
local BONE_ITEMS = { "Head", "Right hand", "Left hand", "Right foot", "Body" }
local BONE_TAGS = { 31086, 57005, 18905, 52301, nil }

local MAX_FX = 24

local fx = {
    live = {} :: { any }, -- { h, kind, mult, entry }
    pending = {} :: { any }, -- bursts to stop: { at, h }
    scale = 1.0,
    colour = "Natural",
    hue = 0,
    next_hue = 0,
    last_aimed = nil :: string?,
    next_aim = 0,
    next_check = 0,
    -- what the lists want, and the handles that show it
    body = nil :: any, body_h = 0, body_ped = nil :: string?,
    wheel = nil :: any, wheel_h = {} :: { number }, wheel_veh = nil :: string?,
    veh = nil :: any, veh_h = 0, veh_veh = nil :: string?,
    aim = nil :: any, aim_h = 0, aim_e = nil :: string?,
    exhaust = 1, exh_h = 0, exh_kind = nil :: string?, exh_veh = nil :: string?,
    throttle = 0, pops = {} :: { number },
    exh_pts = nil :: any, exh_pts_veh = nil :: string?,
    dims = {} :: { [string]: any }, -- vehicle model -> offsets
    cur_veh = nil :: string?, next_veh = 0,
}

local function fx_ready(): boolean
    local ok, loaded = pcall(vise.native.call, "STREAMING::HAS_NAMED_PTFX_ASSET_LOADED", "u32->b", CORE_ASSET)
    if ok and loaded == true then
        return true
    end
    pcall(vise.native.call, "STREAMING::REQUEST_NAMED_PTFX_ASSET", "u32->", CORE_ASSET)
    return false
end

local function fx_kill(h: number)
    if h ~= nil and h > 0 then
        pcall(vise.native.call, "GRAPHICS::STOP_PARTICLE_FX_LOOPED", "i32->", h)
        pcall(vise.native.call, "GRAPHICS::REMOVE_PARTICLE_FX", "i32->", h)
    end
end

local function fx_alive(h: number): boolean
    if h == nil or h <= 0 then
        return false
    end
    local ok, yes = pcall(vise.native.call, "GRAPHICS::DOES_PARTICLE_FX_LOOPED_EXIST", "i32->b", h)
    return ok and yes == true
end

local function fx_untrack(h: number)
    for i, e in ipairs(fx.live) do
        if e.h == h then
            table.remove(fx.live, i)
            return
        end
    end
end

local function fx_forget_pending(h: number)
    for i = #fx.pending, 1, -1 do
        if fx.pending[i].h == h then
            table.remove(fx.pending, i)
        end
    end
end

-- The tint for an effect: the Loop colour pick, else the stand-in's own tint.
local function tint_of(entry: any): { number }?
    if fx.colour == "Rainbow" then
        local h = fx.hue
        local r = math.abs(h * 6 - 3) - 1
        local g = 2 - math.abs(h * 6 - 2)
        local b = 2 - math.abs(h * 6 - 4)
        return { math.clamp(r, 0, 1), math.clamp(g, 0, 1), math.clamp(b, 0, 1) }
    end
    local c = COLOURS[fx.colour]
    if c ~= nil then
        return c
    end
    if entry ~= nil and entry.col ~= nil then
        return entry.col
    end
    return nil
end

local function fx_tint(h: number, entry: any, force: boolean?)
    local c = tint_of(entry)
    if c == nil and force then
        c = { 1.0, 1.0, 1.0 }
    end
    if c ~= nil then
        pcall(vise.native.call, "GRAPHICS::SET_PARTICLE_FX_LOOPED_COLOUR", "i32,f32,f32,f32->", h, c[1], c[2], c[3])
    end
end

local function fx_track(h: number, kind: string, entry: any)
    table.insert(fx.live, { h = h, kind = kind, entry = entry })
    -- never more than MAX_FX effects of ours: the oldest placed or burst one goes
    while #fx.live > MAX_FX do
        local idx = nil
        for i, e in ipairs(fx.live) do
            if e.kind == "placed" or e.kind == "burst" then
                idx = i
                break
            end
        end
        if idx == nil then
            break
        end
        local e = table.remove(fx.live, idx)
        fx_kill(e.h)
        fx_forget_pending(e.h)
    end
end

local function scale_of(entry: any): number
    return fx.scale * (if entry ~= nil and entry.scale ~= nil then entry.scale else 1)
end

local function fx_use_asset(): boolean
    if not fx_ready() then
        return false
    end
    pcall(vise.native.call, "GRAPHICS::USE_PARTICLE_FX_ASSET", "u32->", CORE_ASSET)
    return true
end

local function fx_start_at(entry: any, x: number, y: number, z: number, kind: string): number
    if not fx_use_asset() then
        return 0
    end
    local ok, h = pcall(vise.native.call, "GRAPHICS::_START_PTFX_LOOPED_AT_COORD", "i32,v3,v3,f32,b,b,b,b,i32->i32",
        s32(vise.joaat(entry.fx)), x, y, z, 0.0, 0.0, 0.0, scale_of(entry), false, false, false, false, 0)
    if ok and type(h) == "number" and h > 0 then
        fx_tint(h, entry)
        fx_track(h, kind, entry)
        return h
    end
    return 0
end

local function fx_start_on(entry: any, e: string, ox: number, oy: number, oz: number, kind: string, mult: number?): number
    if not fx_use_asset() then
        return 0
    end
    local ok, h = pcall(vise.native.call, "GRAPHICS::_START_PTFX_LOOPED_ON_ENTITY", "i32,h,v3,v3,f32,b,b,b,b,i32->i32",
        s32(vise.joaat(entry.fx)), e, ox, oy, oz, 0.0, 0.0, 0.0, scale_of(entry) * (mult or 1), false, false, false, false, 0)
    if ok and type(h) == "number" and h > 0 then
        fx_tint(h, entry)
        fx_track(h, kind, entry)
        return h
    end
    return 0
end

local function fx_start_on_bone(entry: any, ped: string, bone: number, kind: string): number
    if not fx_use_asset() then
        return 0
    end
    local ok, h = pcall(vise.native.call, "GRAPHICS::_START_PTFX_LOOPED_ON_ENTITY_BONE", "i32,h,i32,v3,v3,f32,b,b,b,b,i32->i32",
        s32(vise.joaat(entry.fx)), ped, bone, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, scale_of(entry), false, false, false, false, 0)
    if ok and type(h) == "number" and h > 0 then
        fx_tint(h, entry)
        fx_track(h, kind, entry)
        return h
    end
    return 0
end

local function fx_once_at(entry: any, x: number, y: number, z: number)
    if not fx_use_asset() then
        return
    end
    -- The validator calls this a "noop-stub": its stub does run the effect and only returns a
    -- constant 0 (patch note), and the return is not used. Seen playing in game by Kerosene
    -- (research/sandbox/NOTES.md, exp_air_grenade). Name and signature checked by hand.
    pcall(vise.native.call, "GRAPHICS::_TRIGGER_PARTICLE_FX_NON_LOOPED_AT_COORD", "i32,v3,v3,f32,b,b,b,b,i32->i32", -- vise-validate: ignore
        s32(vise.joaat(entry.fx)), x, y, z, 0.0, 0.0, 0.0, scale_of(entry), false, false, false, false, 0)
end

-- A burst: a looped effect that stops making particles after its ms; the particles made fade on
-- their own and the handle is forgotten (stop only, no later REMOVE on a reused handle).
local function fx_burst_track(h: number, entry: any)
    if h > 0 then
        for _, e in ipairs(fx.live) do
            if e.h == h then
                e.kind = "burst"
            end
        end
        table.insert(fx.pending, { at = now() + (entry.ms or 1000) / 1000, h = h })
    end
end

local function is_ped(e: string): boolean
    local ok, yes = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_PED", "h->b", e)
    return ok and yes == true
end

local function bone_index(ped: string, tag: number?): number?
    if tag == nil then
        return nil
    end
    local ok, idx = pcall(vise.native.call, "PED::GET_PED_BONE_INDEX", "h,i32->i32", ped, tag)
    if ok and type(idx) == "number" and idx >= 0 then
        return idx
    end
    return nil
end

-- Plays an effect (FX entry) once on an entity, on a bone when one is given and it is a ped.
local function play_on(entry: any, target: string, bone_tag: number?)
    local bone = if bone_tag ~= nil and is_ped(target) then bone_index(target, bone_tag) else nil
    if entry.once then
        local x, y, z = nil, nil, nil
        if bone ~= nil then
            local ok, bx, by, bz = pcall(vise.native.call, "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", target, bone)
            if ok and finite(bx) and finite(by) and finite(bz) then
                x, y, z = bx, by, bz
            end
        end
        if x == nil then
            x, y, z = L.coords(target)
        end
        if x ~= nil then
            fx_once_at(entry, x :: number, y :: number, z :: number)
        end
        return
    end
    local h = 0
    if bone ~= nil then
        h = fx_start_on_bone(entry, target, bone :: number, "burst")
    else
        h = fx_start_on(entry, target, 0.0, 0.0, 0.0, "burst")
    end
    fx_burst_track(h, entry)
end

-- The one-shot target ("Me" / "Last aimed" / "My vehicle"), or nil with the notice to show.
local function one_shot_target(which: number): (string?, string?)
    if which == 2 then
        local e = fx.last_aimed
        if e ~= nil and L.exists(e) then
            return e, nil
        end
        return nil, "Aim at something first"
    elseif which == 3 then
        local v = L.vehicle()
        if v ~= nil then
            return v, nil
        end
        return nil, "Get in a vehicle first"
    end
    return L.ped(), nil
end

-- Vehicle effect points from the model's box: wheels (4) and the exhaust (rear, low).
local dim_min = buffer.create(16)
local dim_max = buffer.create(16)
local function veh_points(v: string): any
    local okm, m = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", v)
    local key = if okm and type(m) == "string" then m else "?"
    local got = fx.dims[key]
    if got ~= nil then
        return got
    end
    local x1, y1, z1, x2, y2 = -0.9, -2.3, -0.5, 0.9, 2.3
    if key ~= "?" then
        buffer.fill(dim_min, 0, 0)
        buffer.fill(dim_max, 0, 0)
        if pcall(vise.native.call, "MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", key, dim_min, dim_max) then
            local a = { buffer.readf32(dim_min, 0), buffer.readf32(dim_min, 4), buffer.readf32(dim_min, 8), buffer.readf32(dim_max, 0), buffer.readf32(dim_max, 4) }
            local good = true
            for _, n in ipairs(a) do
                if not finite(n) or math.abs(n) > 30 then
                    good = false
                end
            end
            if good and a[4] - a[1] > 0.5 and a[5] - a[2] > 1 then
                x1, y1, z1, x2, y2 = a[1], a[2], a[3], a[4], a[5]
            end
        end
    end
    local wx = math.max(0.4, math.min(math.abs(x1), math.abs(x2)) - 0.25)
    local fy = math.max(0.5, y2 - 0.95)
    local ry = math.min(-0.5, y1 + 0.95)
    local wz = z1 + 0.2
    got = {
        wheels = { { -wx, fy, wz }, { wx, fy, wz }, { -wx, ry, wz }, { wx, ry, wz } },
        exhaust = { 0.0, y1 + 0.1, z1 + 0.4 },
    }
    if key ~= "?" then
        fx.dims[key] = got
    end
    return got
end

-- The vehicle you sit in (looked up 4 times a second).
local function cur_vehicle(): string?
    local t = now()
    if t >= fx.next_veh then
        fx.next_veh = t + 0.25
        fx.cur_veh = L.vehicle()
    end
    local v = fx.cur_veh
    if v ~= nil and not L.exists(v) then
        fx.cur_veh = nil
        return nil
    end
    return v
end

local function stop_handle(h: number)
    if h > 0 then
        fx_kill(h)
        fx_untrack(h)
    end
end

local function body_stop()
    stop_handle(fx.body_h)
    fx.body_h = 0
    fx.body_ped = nil
end

local function body_start()
    body_stop()
    local ped = L.ped()
    if fx.body == nil or ped == nil then
        return
    end
    fx.body_h = fx_start_on(fx.body, ped, 0.0, 0.0, 0.0, "body")
    fx.body_ped = ped
end

local function wheel_stop()
    for _, h in ipairs(fx.wheel_h) do
        stop_handle(h)
    end
    fx.wheel_h = {}
    fx.wheel_veh = nil
end

local function wheel_start(v: string)
    wheel_stop()
    if fx.wheel == nil then
        return
    end
    local p = veh_points(v)
    for _, w in ipairs(p.wheels) do
        local h = fx_start_on(fx.wheel, v, w[1], w[2], w[3], "wheel", 0.6)
        if h > 0 then
            table.insert(fx.wheel_h, h)
        end
    end
    fx.wheel_veh = v
end

local function vehfx_stop()
    stop_handle(fx.veh_h)
    fx.veh_h = 0
    fx.veh_veh = nil
end

local function vehfx_start(v: string)
    vehfx_stop()
    if fx.veh == nil then
        return
    end
    fx.veh_h = fx_start_on(fx.veh, v, 0.0, 0.0, 0.0, "veh")
    fx.veh_veh = v
end

local function aim_stop()
    stop_handle(fx.aim_h)
    fx.aim_h = 0
    fx.aim_e = nil
end

local function exh_stop()
    stop_handle(fx.exh_h)
    fx.exh_h = 0
    fx.exh_kind = nil
    fx.exh_veh = nil
end

local function fx_remove_all()
    for _, e in ipairs(fx.live) do
        fx_kill(e.h)
    end
    fx.live = {}
    fx.pending = {}
    fx.pops = {}
    fx.body_h, fx.body_ped = 0, nil
    fx.wheel_h, fx.wheel_veh = {}, nil
    fx.veh_h, fx.veh_veh = 0, nil
    fx.aim_h, fx.aim_e = 0, nil
    fx.exh_h, fx.exh_kind, fx.exh_veh = 0, nil, nil
end

-- Scale and colour again on every looped effect (FX scale / Loop colour changed).
local function fx_refresh(colour_changed: boolean)
    for _, e in ipairs(fx.live) do
        if e.kind ~= "burst" then
            local mult = if e.kind == "wheel" then 0.6 elseif e.kind == "exh" then (e.mult or 1) else 1
            pcall(vise.native.call, "GRAPHICS::SET_PARTICLE_FX_LOOPED_SCALE", "i32,f32->", e.h, scale_of(e.entry) * mult)
            if colour_changed then
                fx_tint(e.h, e.entry, true)
            end
        end
    end
end

-- Exhaust FX: reads your throttle (R2 / W) while you drive.
local EXHAUST = {
    ["Nitrous flame"] = { fx = "ent_amb_fire_torch", col = { 0.3, 0.5, 1.0 }, scale = 0.8 },
    ["Coal roll (R2)"] = { fx = "veh_engine_smoke_plane", scale = 1.0 },
    ["Afterburner"] = { fx = "ent_amb_fire_flare", col = { 1.0, 0.55, 0.15 }, scale = 1.4 },
    ["Backfire pops"] = { fx = "ent_amb_fire_torch", ms = 160, scale = 0.6 },
}

local function throttle(): number
    local ok, v = pcall(PADX.axis, "RT")
    local t = if ok and type(v) == "number" and v == v then math.max(0, v) else 0
    local okk, w = pcall(vise.input.is_down, "W")
    if okk and w == true then
        t = 1
    end
    return t
end

local function driver_of(v: string): boolean
    local ok, p = pcall(vise.native.call, "VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", v, -1)
    if not ok then
        return true
    end
    return p == L.ped()
end

local function exhaust_tick(v: string?)
    local mode = EXHAUST_ITEMS[fx.exhaust] or "Off"
    if mode == "Off" or v == nil or not driver_of(v :: string) then
        if fx.exh_h > 0 then
            exh_stop()
        end
        fx.pops = {}
        fx.throttle = 0
        return
    end
    local veh = v :: string
    local entry = EXHAUST[mode]
    -- the exhaust point of this vehicle (looked up once per vehicle, not every tick)
    if fx.exh_pts_veh ~= veh or fx.exh_pts == nil then
        fx.exh_pts = veh_points(veh).exhaust
        fx.exh_pts_veh = veh
    end
    local p = fx.exh_pts
    local th = throttle()
    local prev = fx.throttle
    fx.throttle = th
    if mode == "Backfire pops" then
        -- lifting off the throttle at speed: 2 to 4 pops over a second
        if prev > 0.5 and th < 0.15 then
            local oks, sp = pcall(vise.native.call, "ENTITY::GET_ENTITY_SPEED", "h->f32", veh)
            if oks and type(sp) == "number" and sp > 8 then
                local t = now()
                for i = 1, math.random(2, 4) do
                    table.insert(fx.pops, t + (i - 1) * (0.12 + math.random() * 0.25))
                end
            end
        end
        local t = now()
        for i = #fx.pops, 1, -1 do
            if t >= fx.pops[i] then
                table.remove(fx.pops, i)
                local h = fx_start_on(entry, veh, p[1], p[2], p[3], "burst")
                fx_burst_track(h, entry)
            end
        end
        return
    end
    local want = th > (if mode == "Coal roll (R2)" then 0.3 else 0.5)
    if want then
        if fx.exh_h == 0 or fx.exh_kind ~= mode or fx.exh_veh ~= veh then
            exh_stop()
            fx.exh_h = fx_start_on(entry, veh, p[1], p[2], p[3], "exh")
            fx.exh_kind = mode
            fx.exh_veh = veh
        end
    elseif fx.exh_h > 0 then
        exh_stop()
    end
end

-- What you aim at (free aim or lock-on), remembered for "Last aimed" (5 times a second).
local aim_buf = buffer.create(16)
local function track_aim()
    local t = now()
    if t < fx.next_aim then
        return
    end
    fx.next_aim = t + 0.2
    local pl = L.player_index()
    if pl == nil then
        return
    end
    local ok, aiming = pcall(vise.native.call, "PLAYER::IS_PLAYER_FREE_AIMING", "i32->b", pl)
    if not ok or aiming ~= true then
        return
    end
    buffer.fill(aim_buf, 0, 0)
    local okf, got = pcall(vise.native.call, "PLAYER::GET_ENTITY_PLAYER_IS_FREE_AIMING_AT", "i32,buf->b", pl, aim_buf)
    if not (okf and got == true) then
        buffer.fill(aim_buf, 0, 0)
        okf, got = pcall(vise.native.call, "PLAYER::GET_PLAYER_TARGET_ENTITY", "i32,buf->b", pl, aim_buf)
    end
    if okf and got == true then
        local h = buffer.readstring(aim_buf, 0, 16)
        if vise.native.handle_valid(h) and L.exists(h) and h ~= L.ped() then
            fx.last_aimed = h
        end
    end
end

-- Keeps the looped effects where the lists want them (twice a second): after a respawn, a
-- character swap, a new vehicle, or when the game ended an effect.
local function reconcile()
    local t = now()
    if t < fx.next_check then
        return
    end
    fx.next_check = t + 0.5
    if fx.body ~= nil then
        local ped = L.ped()
        if ped ~= nil and (fx.body_ped ~= ped or not fx_alive(fx.body_h)) then
            body_start()
        end
    end
    local v = if fx.wheel ~= nil or fx.veh ~= nil or fx.wheel_veh ~= nil or fx.veh_veh ~= nil then cur_vehicle() else nil
    if fx.wheel ~= nil then
        if v == nil then
            if fx.wheel_veh ~= nil then
                wheel_stop()
            end
        else
            local dead = #fx.wheel_h == 0
            for _, h in ipairs(fx.wheel_h) do
                if not fx_alive(h) then
                    dead = true
                end
            end
            if fx.wheel_veh ~= v or dead then
                wheel_start(v :: string)
            end
        end
    end
    if fx.veh ~= nil then
        if v == nil then
            if fx.veh_veh ~= nil then
                vehfx_stop()
            end
        elseif fx.veh_veh ~= v or not fx_alive(fx.veh_h) then
            vehfx_start(v :: string)
        end
    end
    if fx.aim ~= nil and fx.aim_e ~= nil then
        local e = fx.aim_e
        if not L.exists(e) then
            aim_stop() -- the target is gone; the list keeps its pick for the next aim
        elseif not fx_alive(fx.aim_h) then
            stop_handle(fx.aim_h)
            fx.aim_h = fx_start_on(fx.aim, e :: string, 0.0, 0.0, 0.0, "aim")
        end
    end
    -- placed effects the game ended are forgotten
    for i = #fx.live, 1, -1 do
        local e = fx.live[i]
        if e.kind == "placed" and not fx_alive(e.h) then
            table.remove(fx.live, i)
        end
    end
end

local function fx_tick()
    local t = now()
    for i = #fx.pending, 1, -1 do
        local p = fx.pending[i]
        if t >= p.at then
            table.remove(fx.pending, i)
            pcall(vise.native.call, "GRAPHICS::STOP_PARTICLE_FX_LOOPED", "i32->", p.h)
            fx_untrack(p.h)
        end
    end
    if fx.colour == "Rainbow" and t >= fx.next_hue and #fx.live > 0 then
        fx.next_hue = t + 0.1
        fx.hue = (fx.hue + 0.02) % 1
        for _, e in ipairs(fx.live) do
            if e.kind ~= "burst" then
                fx_tint(e.h, e.entry)
            end
        end
    end
end

----------------------------------------------------------------------------- pages: IPL Menu

local function build_interiors(page: any)
    mission_row = page:toggle(icon_opts({
        label = "Mission props (entity sets)",
        default = false,
        help = "Also load mission prop entity sets in interiors.",
        on_enable = function(_row: any)
            if int.idx ~= nil then
                apply_sets(true)
            end
        end,
        on_disable = function(_row: any)
            if int.idx ~= nil then
                apply_sets(false)
            end
        end,
    }, "0x1f05e3a1"))
    page:separator("Load and teleport")
    for i, it in ipairs(INTERIORS) do
        page:action(icon_opts({
            id = "int" .. tostring(i),
            label = it.label,
            help = "Loads the " .. it.label .. " interior (IPL + entity sets) and teleports you inside.",
            value_text = function(_row: any): string?
                if int.idx == i then
                    return "on"
                end
                return nil
            end,
            on_select = function(_row: any)
                load_interior(i)
            end,
        }, "0x9386a142"))
    end
    page:action(icon_opts({
        label = "Unload interior",
        help = "Unloads the loaded interior.",
        on_select = function(_row: any)
            if int_busy_flag then
                L.notify("Busy, try again")
                return
            end
            if unload_interior() then
                L.notify("Interior unloaded")
            else
                L.notify("No interior loaded")
            end
        end,
    }, "0xc9bcb24a"))
end

local function curated_row(page: any, i: number, icon: string)
    local c = CURATED[i]
    page:action(icon_opts({
        id = "map" .. tostring(i),
        label = c.label,
        help = "Loads the hidden map set '" .. c.label .. "' and teleports you there; 'Unload / back' removes it.",
        value_text = function(_row: any): string?
            if ipl.curated == i then
                return "on"
            end
            return nil
        end,
        on_select = function(_row: any)
            load_curated(i)
        end,
    }, icon))
end

local function build_ipl(page: any)
    page:submenu("Interiors", "interiors", icon_opts({ help = "Opens Interiors." }, "0x9386a142"))
    page:separator("Minigame maps")
    for i = 1, 6 do
        curated_row(page, i, "0x167c1e61")
    end
    page:separator("Secret / hidden locations")
    for i = 7, 10 do
        curated_row(page, i, "0x541fd688")
    end
    page:separator("Story & end-game scenes")
    for i = 11, 12 do
        curated_row(page, i, "0xdf3c93")
    end
    page:submenu("All IPLs", "ipl_all", icon_opts({ help = "Opens All IPLs (hidden map sets by group)." }, "0x21eb8bdf"))
    page:action(icon_opts({
        label = "Unload / back",
        help = "Unloads the map set and returns you.",
        on_select = function(_row: any)
            if ipl.busy or int_busy() then
                L.notify("Busy, try again")
                return
            end
            ipl.busy = true
            local ok, err = pcall(unload_back, false)
            ipl.busy = false
            if not ok then
                L.log("world_ipl: unload: " .. L.err_text(err))
            end
        end,
    }, "0xc9bcb24a"))
end

----------------------------------------------------------------------------- pages: particles

local rows: any = {}

local function list_label(row: any): string
    local item = L.list_item(row)
    if type(item) == "table" then
        return tostring(item.label)
    end
    return tostring(item)
end

local function play_one_shot(quiet: boolean?): boolean
    local entry = FX[list_label(rows.oneshot)]
    if entry == nil then
        return false
    end
    local which = if rows.target ~= nil then rows.target.value else 1
    local e, why = one_shot_target(which)
    if e == nil then
        if why ~= nil and not quiet then
            L.notify(why)
        end
        return false
    end
    local tag = BONE_TAGS[rows.bone.value]
    play_on(entry, e :: string, tag)
    return true
end

local function build_particles(page: any)
    rows.oneshot = page:list({
        label = "One-shot FX",
        items = ONE_SHOT_ITEMS,
        default = 1,
        help = "Particle effect to play once; Cross plays it.",
        instant = true,
        on_select = function(_index: number, _item: any, _row: any)
            play_one_shot()
        end,
    })
    rows.bone = page:list({
        label = "One-shot on",
        items = BONE_ITEMS,
        default = 1,
        help = "Where the one-shot plays.",
    })
    rows.body = page:list({
        label = "Looped body FX",
        items = LOOP_ITEMS,
        default = 1,
        help = "Looped effect attached to you.",
        on_change = function(_index: number, item: any, _row: any)
            fx.body = LOOP[tostring(item)]
            if fx.body == nil then
                body_stop()
            else
                body_start()
            end
        end,
    })
    rows.wheel = page:list({
        label = "Car wheel trail",
        items = LOOP_ITEMS,
        default = 1,
        help = "Looped effect on your car's wheels.",
        on_change = function(_index: number, item: any, _row: any)
            fx.wheel = LOOP[tostring(item)]
            wheel_stop()
            local v = L.vehicle()
            if fx.wheel ~= nil and v ~= nil then
                wheel_start(v :: string)
            end
        end,
    })
    rows.exhaust = page:list({
        label = "Exhaust FX",
        items = EXHAUST_ITEMS,
        default = 1,
        help = "Exhaust effect while you drive: backfire pops, nitrous flame, coal roll (R2), afterburner.",
        on_change = function(index: number, _item: any, _row: any)
            fx.exhaust = index
            exh_stop()
            fx.pops = {}
        end,
    })
    rows.scale = page:slider({
        label = "FX scale",
        min = 2,
        max = 30,
        step = 1,
        default = 10,
        fmt = function(v: number): string
            return tenths(v)
        end,
        help = "Particle scale.",
        on_change = function(v: number, _row: any)
            fx.scale = v / 10
            fx_refresh(false)
        end,
    })
    page:submenu("More particles", "particles_more", { help = "More particle options: target, repeat, looped effects on others, colour, placed effects." })
end

local function build_particles_more(page: any)
    rows.target = page:list({
        label = "One-shot target",
        items = { "Me", "Last aimed", "My vehicle" },
        default = 1,
        help = "Target of the one-shot effect: me, last aimed, my vehicle.",
    })
    page:toggle({
        label = "Repeat one-shot",
        default = false,
        help = "Replays the one-shot every \"Repeat every s\".",
        on_tick = function(_dt: number, row: any)
            local t = now()
            if (row.next_play or 0) > t then
                return
            end
            local every = if rows.every ~= nil then rows.every.value / 10 else 1
            row.next_play = t + every
            -- no target: one notice, then a quiet retry every 2 s until there is one
            if play_one_shot(row.warned == true) then
                row.warned = false
            else
                row.warned = true
                row.next_play = t + 2
            end
        end,
        on_disable = function(row: any)
            row.next_play = 0
            row.warned = false
        end,
    })
    rows.every = page:slider({
        label = "Repeat every s",
        min = 2,
        max = 50,
        step = 1,
        default = 10,
        fmt = function(v: number): string
            return tenths(v)
        end,
        help = "Repeat interval.",
    })
    rows.aim = page:list({
        label = "Looped on last aimed",
        items = LOOP_ITEMS,
        default = 1,
        help = "Looped effect on the last thing you aimed at.",
        on_change = function(_index: number, item: any, row: any)
            aim_stop()
            fx.aim = LOOP[tostring(item)]
            if fx.aim == nil then
                return
            end
            local e = fx.last_aimed
            if e == nil or not L.exists(e) then
                L.notify("Aim at something first")
                fx.aim = nil
                L.set(row, 1)
                return
            end
            fx.aim_e = e
            fx.aim_h = fx_start_on(fx.aim, e :: string, 0.0, 0.0, 0.0, "aim")
        end,
    })
    rows.veh = page:list({
        label = "Looped on my vehicle",
        items = LOOP_ITEMS,
        default = 1,
        help = "Looped effect on the vehicle you sit in.",
        on_change = function(_index: number, item: any, _row: any)
            fx.veh = LOOP[tostring(item)]
            vehfx_stop()
            local v = L.vehicle()
            if fx.veh ~= nil and v ~= nil then
                vehfx_start(v :: string)
            elseif fx.veh ~= nil then
                L.menu_notice("Shows when you sit in a vehicle")
            end
        end,
    })
    rows.colour = page:list({
        label = "Loop colour",
        items = COLOUR_ITEMS,
        default = 1,
        help = "Colour of looped effects.",
        on_change = function(_index: number, item: any, _row: any)
            fx.colour = tostring(item)
            fx_refresh(true)
        end,
    })
    rows.place = page:list({
        label = "Place looped FX here",
        items = LOOP_ITEMS,
        default = 1,
        help = "Cross places the shown effect at your feet (it stays there).",
        instant = true,
        on_select = function(_index: number, item: any, _row: any)
            local entry = LOOP[tostring(item)]
            if entry == nil then
                L.menu_notice("Pick an effect first")
                return
            end
            local x, y, z = L.coords()
            if x == nil then
                return
            end
            fx_start_at(entry, x :: number, y :: number, (z :: number) - 0.9, "placed")
        end,
    })
    page:action({
        label = "Remove placed FX",
        instant = true,
        help = "Removes every looped/placed effect.",
        on_select = function(_row: any)
            S.particles_off()
        end,
    })
end

-- Every effect off and the looped lists back to Off (Remove placed FX, Disable all, unload).
function S.particles_off()
    fx.body, fx.wheel, fx.veh, fx.aim = nil, nil, nil, nil
    fx.exhaust = 1
    fx_remove_all()
    for _, k in ipairs({ "body", "wheel", "exhaust", "aim", "veh" }) do
        local r = rows[k]
        if r ~= nil and r.value ~= 1 then
            L.set(r, 1)
        end
    end
end

----------------------------------------------------------------------------- section

function S.init(core: any)
    L = core

    -- Main Menu row (v0.7: between Animations Menu and Game Mods Menu), unless the core added it
    local main = L.get_page("main")
    local has = false
    if main ~= nil then
        for _, r in ipairs(main:rows_list()) do
            if type(r.opts) == "table" and r.opts.target == "particles" then
                has = true
            end
        end
    end
    if not has then
        local order = if type(L.ORDER) == "table" and type(L.ORDER.particles) == "number" then L.ORDER.particles else 1250
        L.main_entry("Particles Menu", "particles", order, icon_opts({}, "0x4a9bc367"))
    end

    build_ipl(L.page("ipl", "IPL Menu"))
    build_interiors(L.page("interiors", "Interiors"))
    L.page("ipl_all", "All IPLs", {
        on_open = function(page: any, param: any)
            fill_ipl_all(page, param)
        end,
        on_close = function(page: any)
            -- back from a group to the group list (same page id): show that frame's rows again
            if L.current_page() == "ipl_all" then
                fill_ipl_all(page, L.page_param("ipl_all"))
            end
        end,
    })
    build_particles(L.page("particles", "Particles Menu"))
    build_particles_more(L.page("particles_more", "More particles"))

    -- other sections (Weapon > Impact FX) play the same effects
    L.shared.particles = {
        names = ONE_SHOT_ITEMS,
        -- plays a named effect (FX table: the One-shot FX names, RPG blast, Electric, Embers,
        -- Blood burst, Glass, Dust, Sand, Water) once at a point; script tick only
        play_at = function(name: string, x: number, y: number, z: number, scale: number?)
            local entry = FX[name]
            if entry == nil or not (finite(x) and finite(y) and finite(z)) then
                return false
            end
            local e2 = if scale ~= nil then { fx = entry.fx, once = entry.once, ms = entry.ms, col = entry.col, scale = (entry.scale or 1) * scale / fx.scale } else entry
            if entry.once then
                fx_once_at(e2, x, y, z)
            else
                local h = fx_start_at(e2, x, y, z, "burst")
                fx_burst_track(h, e2)
            end
            return true
        end,
    }

    L.on_disable_all(function()
        S.particles_off()
        release_hold() -- an All IPLs set with no floor holds you in place
    end)
end

local function particles_tick()
    if #fx.live > 0 or #fx.pending > 0 then
        fx_tick()
    end
    track_aim()
    reconcile()
    if fx.exhaust ~= 1 or fx.exh_h > 0 then
        exhaust_tick(cur_vehicle())
    end
end

-- Each part guarded: the core stops a section's on_tick for good after one error, so an error in
-- one part (logged once) must not end the others.
function S.on_tick(_dt: number)
    if build.page ~= nil then
        local ok, err = pcall(build_step)
        if not ok then
            L.log_once("ipl_build", "world_ipl: All IPLs rows: " .. L.err_text(err))
            build_stop()
        end
    end
    local ok, err = pcall(particles_tick)
    if not ok then
        L.log_once("fx_tick", "world_ipl: particles tick: " .. L.err_text(err))
    end
end

-- Unfreezes what this menu froze (unload only: a load in progress keeps its own hold).
local function unfreeze_all()
    for e in pairs(frozen) do
        if L.exists(e) then
            pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", e, false)
        end
    end
    frozen = {}
end

function S.on_unload(reason: string)
    fx_remove_all()
    build_stop()
    if reason == "removed" then
        release_hold()
        restore_ipls()
        local r = ipl.ret
        ipl.ret = nil
        if r ~= nil then
            local e = mover()
            if e ~= nil then
                put(e, r.x, r.y, r.z + 0.3)
            end
        end
        if int.idx ~= nil then
            unload_interior()
        end
    else
        -- hot reload: the map sets stay as they are; nothing stays frozen or pinned (the new
        -- version does not know the interior, so it could never unpin it)
        release_hold()
        if int.idx ~= nil then
            unload_interior()
        end
        if next(ipl.orig) ~= nil then
            L.log("world_ipl: reload: loaded map sets stay; Unload / back no longer knows them")
        end
    end
    -- a load cut short by the unload (its job dies) leaves nothing frozen
    unfreeze_all()
end

return S
