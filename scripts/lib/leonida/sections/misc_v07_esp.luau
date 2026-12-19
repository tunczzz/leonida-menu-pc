-- Leonida Menu (PC) - section "misc_v07": the NPC ESP of Misc > ESP (v0.7).
--
-- The script tick (E.tick) reads the NPCs around you and projects them to the screen; the HUD
-- (E.draw, render thread, no natives) draws the lines, boxes, skeletons and labels of that frame.
-- Bounded work: the nearby lists are read twice a second (at most 48 peds, 24 vehicles), at most
-- "Max NPCs drawn" (1..16) peds are drawn, at most 4 skeletons and 12 object labels, and each drawn
-- ped's details (health, weapon, relationship, vehicle, model) are read again only every 0.5 s.
-- Required by misc_v07.luau, which builds the rows and passes them in (E.rows).
--
-- Sources for native usage (GTA VI 1.0.2.1):
--   Nearby peds / vehicles: the managed array behind PED::GET_PED_NEARBY_PEDS / _VEHICLES (first cell =
--     pointer; count at +0x08, element size 0x10 at +0x10, 16-byte handles from +0x28), read with
--     vise.memory.read: VISE docs/re-deep/world-time-density-1.0.2.1.md section 6, Kerosene src/game.cpp.
--   Screen projection GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD (out floats): Kerosene src/visuals.cpp.
--   "Fighting you" = PED::IS_PED_IN_COMBAT(ped, me), held 4 s: Kerosene src/visuals.cpp (hostile()).
--   WEAPON::GET_CURRENT_PED_WEAPON(ped, Hash*, 0, false): VISE natives-verified-1.0.2.1.md, weapon.luau.
--   Camera ray for objects: SHAPETEST LOS probe as inspector_lib.luau (Kerosene, VISE Menu trainer.cpp).
-- Nothing here saves the game or writes save data.

local E = {}

local L: any = nil

-- rows (set by misc_v07.luau)
E.rows = {} :: any
local R: any = E.rows

local COLORS9 = { "White", "Red", "Green", "Blue", "Yellow", "Pink", "Cyan", "Orange", "Black" }
E.COLORS9 = COLORS9
local RGB9 = {
    { 1, 1, 1 },
    { 1, 0.15, 0.15 },
    { 0.2, 1, 0.3 },
    { 0.25, 0.5, 1 },
    { 1, 0.95, 0.2 },
    { 1, 0.35, 0.75 },
    { 0.2, 0.95, 1 },
    { 1, 0.6, 0.15 },
    { 0, 0, 0 },
}
local WHITE = { 1, 1, 1 }
local HOSTILE = { 1, 0.3, 0.3 }

-- GTA bone ids (SKEL_*) for the skeleton; segments are index pairs into BONES
local BONES = { 31086, 39317, 24818, 11816, 45509, 61163, 18905, 40269, 28252, 57005, 58271, 63931, 14201, 51826, 36864, 52301 }
local SEGMENTS = {
    { 1, 2 }, { 2, 3 }, { 3, 4 },
    { 2, 5 }, { 5, 6 }, { 6, 7 },
    { 2, 8 }, { 8, 9 }, { 9, 10 },
    { 4, 11 }, { 11, 12 }, { 12, 13 },
    { 4, 14 }, { 14, 15 }, { 15, 16 },
}

local esp: any = {
    peds = {},
    vehs = {},
    next_scan = 0,
    human = {},
    info = {}, -- [handle] = { at, health, maxh, hostile_at, weapon, veh, model, name }
    veh_names = {},
    bones_ok = nil,
    bone_fails = 0, -- heads found at the ped's own position (unknown bone ids): 3 = no skeleton
    frame = nil,
    tick_no = 0,
    objs = {}, -- objects seen on the camera ray: { h, model, at }
    next_ray = 0,
    il = nil, -- inspector_lib (names), when installed
    il_tried = false,
}

local proj_x = buffer.create(16)
local proj_y = buffer.create(16)
local nearby_buf = buffer.create(64)
local weapon_out = buffer.create(16)
local RAY_HIT = buffer.create(16)
local RAY_END = buffer.create(16)
local RAY_NORMAL = buffer.create(16)
local RAY_ENT = buffer.create(16)
local label_buf = buffer.create(256)
local ZERO_H = string.rep("\0", 16)

local function now(): number
    return L.time()
end

local function finite(v: any): boolean
    return type(v) == "number" and v == v and v > -1e7 and v < 1e7
end

local function w2s(x: number, y: number, z: number): (number?, number?)
    local ok, vis = pcall(vise.native.call, "GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD", "v3,buf,buf->b", x, y, z, proj_x, proj_y)
    if not ok or vis ~= true then
        return nil, nil
    end
    local sx, sy = buffer.readf32(proj_x, 0), buffer.readf32(proj_y, 0)
    if sx ~= sx or sy ~= sy or sx < 0 or sx > 1 or sy < 0 or sy > 1 then
        return nil, nil
    end
    return sx, sy
end

local function exists(h: string): boolean
    if not vise.native.handle_valid(h) then
        return false
    end
    local ok, ex = pcall(vise.native.call, "ENTITY::DOES_ENTITY_EXIST", "h->b", h)
    return ok and ex == true
end

-- The words of a game text label (VISE::_GET_TEXT_LABEL), or nil.
local function game_text(hash: number): string?
    local ok, n = pcall(vise.native.call, "VISE::_GET_TEXT_LABEL", "u32,buf,i32->i32", hash, label_buf, 256)
    if ok and type(n) == "number" and n > 0 and n < 256 then
        return buffer.readstring(label_buf, 0, n)
    end
    return nil
end

---------------------------------------------------------------------------------------------- scan

-- GET_PED_NEARBY_PEDS / _VEHICLES write a pointer to a script array into the first cell: u32 count at
-- +0x08, element size 0x10 at +0x10, 16-byte handles from +0x28 (at most 32). Kerosene reads the count
-- from +0x10 (the element size in that layout): only the fallback when the element size is not 16.
local function managed_handles(out: { string }, seen: { [string]: boolean }, cap: number)
    if type(vise.memory) ~= "table" or type(vise.memory.read) ~= "function" then
        return
    end
    local lo, hi = buffer.readu32(nearby_buf, 0), buffer.readu32(nearby_buf, 4)
    local addr = hi * 4294967296 + lo
    if addr < 65536 then
        return
    end
    local okh, head = pcall(vise.memory.read, addr, 0x28)
    if not okh or head == nil then
        return
    end
    local n08, es = buffer.readu32(head, 0x08), buffer.readu32(head, 0x10)
    if buffer.readu32(head, 0x14) ~= 0 then
        return
    end
    local count
    if es == 16 and n08 <= 64 then
        count = n08
    elseif es <= 64 then
        count = es
    else
        L.log_once("misc_v07|esp_layout", string.format("misc_v07: ESP: unexpected nearby list layout (0x08=%d, 0x10=%d)", n08, es))
        return
    end
    if count == 0 then
        return
    end
    local oka, arr = pcall(vise.memory.read, addr + 0x28, count * 16)
    if not oka or arr == nil then
        return
    end
    for i = 0, count - 1 do
        if #out >= cap then
            return
        end
        local h = buffer.readstring(arr, i * 16, 16)
        if not seen[h] and vise.native.handle_valid(h) then
            seen[h] = true
            table.insert(out, h)
        end
    end
end

local function scan_peds(ped: string, out: { string }, seen: { [string]: boolean })
    buffer.fill(nearby_buf, 0, 0)
    if pcall(vise.native.call, "PED::GET_PED_NEARBY_PEDS", "h,buf,i32->", ped, nearby_buf, -1) then
        managed_handles(out, seen, 48)
    end
end

local function scan_vehicles(ped: string, out: { string }, seen: { [string]: boolean })
    buffer.fill(nearby_buf, 0, 0)
    if pcall(vise.native.call, "PED::GET_PED_NEARBY_VEHICLES", "h,buf->", ped, nearby_buf) then
        managed_handles(out, seen, 24)
    end
end

local function rescan(ped: string)
    local peds, seen = {}, { [ped] = true }
    scan_peds(ped, peds, seen)
    -- the player's own list is short: also read the lists of a few of those peds
    local n = #peds
    for i = 1, math.min(n, 3) do
        if exists(peds[i]) then
            scan_peds(peds[i], peds, seen)
        end
    end
    esp.peds = peds
    if R.vnames ~= nil and R.vnames.value then
        local vehs = {}
        scan_vehicles(ped, vehs, {})
        esp.vehs = vehs
    else
        esp.vehs = {}
    end
    -- forget the details of peds that left
    local keep = {}
    for _, h in ipairs(peds) do
        keep[h] = true
    end
    for h, _ in pairs(esp.info) do
        if not keep[h] then
            esp.info[h] = nil
        end
    end
    for h, _ in pairs(esp.human) do
        if not keep[h] then
            esp.human[h] = nil
        end
    end
end

---------------------------------------------------------------------------------------------- names

local function inspector(): any
    if not esp.il_tried then
        esp.il_tried = true
        local ok, m = pcall(require, "leonida/sections/inspector_lib") -- vise-validate: ignore
        if ok and type(m) == "table" and type(m.name_of) == "function" then
            esp.il = m
        end
    end
    return esp.il
end

local function model_of(h: string): string?
    local ok, model = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", h)
    if ok and type(model) == "string" then
        return model
    end
    return nil
end

local function short_hash(model: string?): string
    if model == nil then
        return "?"
    end
    local d = string.match(model, "^0[xX](%x+)$")
    if d == nil then
        return model
    end
    return "0x" .. string.upper(d)
end

-- A readable ped model name: the Inspector's catalogue (characters.json) when that section is installed,
-- another section's L.model_name, else the model hash. The second result is true when the name will not
-- get better (a catalogue name, or the catalogue is complete / not installed): details() asks again
-- until then. inspector_lib.name_of answers "Ped 0x..." while its catalogue is still being built.
local function ped_name(h: string, model: string?): (string, boolean)
    local il = inspector()
    local final = true
    if il ~= nil then
        local ok, n = pcall(il.name_of, "peds", h)
        if ok and type(n) == "string" and n ~= "Ped" and string.sub(n, 1, 4) ~= "Ped " then
            return n, true
        end
        if ok then
            local d = if type(il.DATA) == "table" then il.DATA.chars else nil
            final = type(d) ~= "table" or d.done == true
        end
    end
    local f = L.model_name
    if type(f) == "function" and model ~= nil then
        local ok, n = pcall(f, model)
        if ok and type(n) == "string" then
            return n, true
        end
    end
    return short_hash(model), final
end

local function vehicle_name(veh: string): string
    local model = model_of(veh)
    if model == nil then
        return "vehicle"
    end
    local cached = esp.veh_names[model]
    if cached ~= nil then
        return cached
    end
    local name = short_hash(model)
    local okl, lab = pcall(vise.native.call, "VEHICLE::GET_DISPLAY_NAME_FROM_VEHICLE_MODEL", "u64->u32", model)
    if okl and type(lab) == "number" and lab ~= 0 then
        name = game_text(lab) or name
    end
    esp.veh_names[model] = name
    return name
end

local function weapon_text(w: number): string
    if w == 0 then
        return "Unarmed"
    end
    local f = if type(L.shared) == "table" then L.shared.weapon_name else nil
    if type(f) == "function" then
        local ok, n = pcall(f, w)
        if ok and type(n) == "string" then
            return n
        end
    end
    return string.format("Weapon 0x%08X", w)
end

-- The details of one drawn ped, read again every 0.5 s.
local function details(h: string, me: string, t: number): any
    local i = esp.info[h]
    if i ~= nil and t < i.at then
        return i
    end
    if i == nil then
        i = { hostile_at = -10 }
        esp.info[h] = i
    end
    -- spread over 0.4-0.6 s so the drawn peds are not all read again on the same tick
    i.at = t + 0.4 + math.random() * 0.2
    local okh, hp = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEALTH", "h->i32", h)
    local okm, mx = pcall(vise.native.call, "ENTITY::GET_ENTITY_MAX_HEALTH", "h->i32", h)
    i.health = if okh and type(hp) == "number" then hp else 0
    i.maxh = if okm and type(mx) == "number" and mx > 0 then mx else 100
    if R.rel ~= nil and R.rel.value then
        -- IS_PED_IN_COMBAT flickers during a chase: a ped stays hostile for 4 s
        local okc, fight = pcall(vise.native.call, "PED::IS_PED_IN_COMBAT", "h,h->b", h, me)
        if okc and fight == true then
            i.hostile_at = t
        end
    end
    if R.weapon ~= nil and R.weapon.value then
        buffer.fill(weapon_out, 0, 0)
        local okw, got = pcall(vise.native.call, "WEAPON::GET_CURRENT_PED_WEAPON", "h,buf,i32,b->b", h, weapon_out, 0, false)
        i.weapon = if okw and got == true then buffer.readu32(weapon_out, 0) else 0
    end
    i.veh = nil
    if (R.vehicle ~= nil and R.vehicle.value) or (R.rel ~= nil and R.rel.value) then
        local okv, inv = pcall(vise.native.call, "PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", h, false, false, false)
        if okv and inv == true then
            local okg, v = pcall(vise.native.call, "PED::GET_VEHICLE_PED_IS_USING", "h,b->h", h, false)
            if okg and type(v) == "string" and exists(v) then
                i.veh = v
            end
        end
    end
    if i.model == nil then
        i.model = model_of(h)
    end
    if (R.pnames ~= nil and R.pnames.value) or (R.mname ~= nil and R.mname.value) then
        -- the name may still be on its way (the catalogue is built a few hundred names a tick)
        if i.name == nil or not i.name_final then
            i.name, i.name_final = ped_name(h, i.model)
        end
    end
    return i
end

---------------------------------------------------------------------------------------------- objects

-- One camera ray every 0.25 s: the object you look at gets a model-hash label (at most 12 kept).
local function ray_objects(me: string, maxd: number)
    local t = now()
    if t < esp.next_ray then
        return
    end
    esp.next_ray = t + 0.25
    local ok, cx, cy, cz = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_COORD", "->v3")
    local okr, rx, _ry, rz = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if not ok or not okr or not finite(cx) or not finite(rx) or not finite(rz) then
        return
    end
    local cp = math.cos(rx)
    local dx, dy, dz = -math.sin(rz) * cp, math.cos(rz) * cp, math.sin(rx)
    local range = math.min(maxd, 120)
    local okp, h = pcall(vise.native.call, "SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE", "v3,v3,i32,h,i32->i32",
        cx, cy, cz, cx + dx * range, cy + dy * range, cz + dz * range, -1, me, 7)
    if not okp or type(h) ~= "number" or h <= 0 then
        return
    end
    buffer.fill(RAY_HIT, 0, 0)
    buffer.fill(RAY_ENT, 0, 0)
    local ok2, res = pcall(vise.native.call, "SHAPETEST::GET_SHAPE_TEST_RESULT", "i32,buf,buf,buf,buf,b->i32",
        h, RAY_HIT, RAY_END, RAY_NORMAL, RAY_ENT, false)
    if not ok2 or res ~= 2 or buffer.readu8(RAY_HIT, 0) == 0 then
        return
    end
    local ent = buffer.readstring(RAY_ENT, 0, 16)
    if ent == ZERO_H or not exists(ent) then
        return
    end
    local oko, is_obj = pcall(vise.native.call, "ENTITY::IS_ENTITY_AN_OBJECT", "h->b", ent)
    if not oko or is_obj ~= true then
        return
    end
    for _, o in ipairs(esp.objs) do
        if o.h == ent then
            o.at = t
            return
        end
    end
    if #esp.objs >= 12 then
        table.remove(esp.objs, 1)
    end
    table.insert(esp.objs, { h = ent, model = short_hash(model_of(ent)), at = t })
end

---------------------------------------------------------------------------------------------- tick

local SNAP_FROM = { { 0.5, 0.0 }, { 0.5, 0.5 }, { 0.5, 1.0 } } -- Top, Centre, Bottom

local function val(row: any, d: any): any
    if row == nil then
        return d
    end
    return row.value
end

function E.bind(Lapi: any)
    L = Lapi
end

function E.reset()
    esp.frame = nil
    esp.peds = {}
    esp.vehs = {}
    esp.info = {}
    esp.human = {}
    esp.objs = {}
    esp.next_scan = 0
end

function E.tick()
    if R.on == nil or not R.on.value then
        esp.frame = nil
        return
    end
    local me = L.ped()
    if me == nil then
        esp.frame = nil
        return
    end
    local t = now()
    if t >= esp.next_scan then
        esp.next_scan = t + 0.5
        rescan(me)
    end
    -- Anchor to the world Off: positions are read every third tick only
    esp.tick_no += 1
    if not val(R.anchor, true) and esp.frame ~= nil and esp.tick_no % 3 ~= 0 then
        return
    end
    local px, py, pz = L.coords(me)
    if px == nil then
        return
    end
    local maxd = val(R.dist, 100)
    local max_n = val(R.max_n, 10)
    -- Lag compensation (frames, one decimal): positions moved ahead by speed x frames x frame time
    local ft = 1 / 60
    local okf, f = pcall(vise.native.call, "MISC::GET_FRAME_TIME", "->f32")
    if okf and finite(f) and f > 0 and f < 0.2 then
        ft = f
    end
    local lag = val(R.lag, 10) / 10 * ft
    local on_screen_only = val(R.onscreen, true)
    local col_line = RGB9[val(R.line_col, 1)] or RGB9[1]
    local col_box = RGB9[val(R.box_col, 2)] or RGB9[2]
    local col_skel = RGB9[val(R.skel_col, 1)] or RGB9[1]
    local from = SNAP_FROM[val(R.snap_from, 1)] or SNAP_FROM[1]
    local frame = { lines = {}, boxes = {}, texts = {}, bars = {}, thick = val(R.thick, 2) }
    local skel_left = 4
    local drawn = 0
    local want_info = val(R.i_dist, true) or val(R.i_health, true) or val(R.i_name, true) or val(R.mhash, false)
        or val(R.rel, false) or val(R.weapon, false) or val(R.vehicle, false) or val(R.pnames, false)
    for _, h in ipairs(esp.peds) do
        if drawn >= max_n then
            break
        end
        if exists(h) then
            local okc, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", h, true)
            if okc and finite(x) then
                local dx, dy, dz = x - px, y - py, z - pz
                local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
                local keep = dist <= maxd
                local dead = false
                if keep then
                    local okd, d = pcall(vise.native.call, "ENTITY::IS_ENTITY_DEAD", "h->b", h)
                    dead = okd and d == true
                    if dead and not val(R.dead, false) then
                        keep = false
                    end
                end
                if keep and not val(R.animals, false) then
                    local hum = esp.human[h]
                    if hum == nil then
                        local okh, yes = pcall(vise.native.call, "PED::IS_PED_HUMAN", "h->b", h)
                        hum = not okh or yes == true
                        esp.human[h] = hum
                    end
                    keep = hum
                end
                if keep then
                    -- the lag shift; the bones get the same shift so the skeleton stays in the box
                    local ox, oy, oz = 0, 0, 0
                    if lag > 0 then
                        local okv, vx, vy, vz = pcall(vise.native.call, "ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", h, 0)
                        if okv and finite(vx) and finite(vy) and finite(vz) then
                            ox, oy, oz = vx * lag, vy * lag, vz * lag
                            x, y, z = x + ox, y + oy, z + oz
                        end
                    end
                    local fx, fy = w2s(x, y, z - 1.0)
                    local hx, hy = w2s(x, y, z + 0.85)
                    if fx ~= nil or hx ~= nil or not on_screen_only then
                        drawn += 1
                        local info = if want_info then details(h, me, now()) else nil
                        local hostile = info ~= nil and now() - info.hostile_at < 4
                        if fx ~= nil and val(R.lines, true) then
                            table.insert(frame.lines, { from[1], from[2], fx, fy, if hostile then HOSTILE else col_line })
                        end
                        if fx ~= nil and hx ~= nil then
                            local bh = fy - hy
                            local bw = bh * 0.42 * 9 / 16
                            if val(R.box, true) and bh > 0 then
                                table.insert(frame.boxes, { hx - bw / 2, hy, bw, bh, col_box, 0 })
                            end
                            if val(R.head, true) and bh > 0 then
                                local r = bh * 0.07
                                table.insert(frame.boxes, { hx - r * 9 / 16, hy + bh * 0.02, r * 2 * 9 / 16, r * 2, col_skel, r })
                            end
                        end
                        -- info above the head: health bar, then the text lines bottom-up
                        if info ~= nil and hx ~= nil then
                            local ty = hy - 0.012
                            if val(R.i_health, true) then
                                local frac = math.clamp(info.health / info.maxh, 0, 1)
                                table.insert(frame.bars, { hx, ty, frac })
                                ty -= 0.012
                            end
                            local lines = {}
                            if val(R.i_dist, true) then
                                table.insert(lines, string.format("%d m", math.floor(dist + 0.5)))
                            end
                            if (val(R.i_name, true) or val(R.pnames, false)) and info.name ~= nil then
                                table.insert(lines, info.name)
                            end
                            if val(R.mhash, false) then
                                table.insert(lines, short_hash(info.model))
                            end
                            if val(R.rel, false) then
                                local s = if hostile then "Hostile" else "Neutral"
                                if dead then
                                    s ..= ", dead"
                                elseif info.veh ~= nil then
                                    s ..= ", in a vehicle"
                                end
                                table.insert(lines, s)
                            end
                            if val(R.weapon, false) and info.weapon ~= nil then
                                table.insert(lines, weapon_text(info.weapon))
                            end
                            if val(R.vehicle, false) and info.veh ~= nil then
                                table.insert(lines, vehicle_name(info.veh))
                            end
                            for k = #lines, 1, -1 do
                                table.insert(frame.texts, { hx, ty, lines[k], if hostile then HOSTILE else WHITE })
                                ty -= 0.022
                            end
                        end
                        if val(R.skel, true) and skel_left > 0 and esp.bones_ok ~= false then
                            skel_left -= 1
                            local pts = {}
                            for bi, bone in ipairs(BONES) do
                                local okb, bx, by, bz = pcall(vise.native.call, "PED::GET_PED_BONE_COORDS", "h,i32,v3->v3", h, bone, 0, 0, 0)
                                if okb and finite(bx) and finite(by) and finite(bz) then
                                    if esp.bones_ok == nil and bi == 1 then
                                        -- unknown bone ids answer the ped's own position. Measured in 3D
                                        -- from the unshifted root, so a ped lying down still counts; three
                                        -- such answers switch the skeleton off for the session.
                                        local ddx, ddy, ddz = bx - (x - ox), by - (y - oy), bz - (z - oz)
                                        local d = math.sqrt(ddx * ddx + ddy * ddy + ddz * ddz)
                                        if d > 0.2 and d < 2.5 then
                                            esp.bones_ok = true
                                        elseif d < 0.05 then
                                            esp.bone_fails += 1
                                            if esp.bone_fails >= 3 then
                                                esp.bones_ok = false
                                                L.log("misc_v07: ESP skeleton: bone positions not available")
                                            end
                                            break
                                        end
                                    end
                                    local sx, sy = w2s(bx + ox, by + oy, bz + oz)
                                    if sx ~= nil then
                                        pts[bi] = { sx, sy }
                                    end
                                end
                            end
                            for _, sg in ipairs(SEGMENTS) do
                                local a, b = pts[sg[1]], pts[sg[2]]
                                if a ~= nil and b ~= nil then
                                    table.insert(frame.lines, { a[1], a[2], b[1], b[2], col_skel })
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    if val(R.vnames, false) then
        for i, v in ipairs(esp.vehs) do
            if i > 16 then
                break
            end
            local okc, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", v, true)
            if okc and finite(x) then
                local dx, dy = x - px, y - py
                if math.sqrt(dx * dx + dy * dy) <= maxd then
                    local sx, sy = w2s(x, y, z + 1.0)
                    if sx ~= nil then
                        table.insert(frame.texts, { sx, sy, vehicle_name(v), WHITE })
                    end
                end
            end
        end
    end
    if val(R.ohash, false) then
        ray_objects(me, maxd)
        for k = #esp.objs, 1, -1 do
            local o = esp.objs[k]
            local okc, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", o.h, true)
            if not exists(o.h) or not okc or not finite(x) or math.sqrt((x - px) ^ 2 + (y - py) ^ 2) > maxd then
                table.remove(esp.objs, k)
            else
                local sx, sy = w2s(x, y, z + 0.3)
                if sx ~= nil then
                    table.insert(frame.texts, { sx, sy, o.model, { 1, 0.95, 0.2 } })
                end
            end
        end
    elseif #esp.objs > 0 then
        esp.objs = {}
    end
    esp.frame = frame
end

E.bones_ok = function(): boolean?
    return esp.bones_ok
end

---------------------------------------------------------------------------------------------- draw

-- Render thread (inside the menu's HUD callback): no natives.
function E.draw(vw: number, vh: number)
    local f = esp.frame
    if f == nil then
        return
    end
    local th = f.thick or 2
    for _, ln in ipairs(f.lines) do
        local c = ln[5]
        pcall(vise.ui.draw_line, ln[1] * vw, ln[2] * vh, ln[3] * vw, ln[4] * vh, c[1], c[2], c[3], 0.95, th)
    end
    for _, b in ipairs(f.boxes) do
        local c = b[5]
        pcall(vise.ui.draw_rect_outline, b[1] * vw, b[2] * vh, b[3] * vw, b[4] * vh, c[1], c[2], c[3], 0.95, (b[6] or 0) * vh, th)
    end
    for _, b in ipairs(f.bars) do
        local w, h = 0.03 * vh, math.max(3, 0.004 * vh)
        local x, y = b[1] * vw - w / 2, b[2] * vh
        pcall(vise.ui.draw_rect, x, y, w, h, 0, 0, 0, 0.6, 0)
        local fr = b[3]
        pcall(vise.ui.draw_rect, x, y, w * fr, h, 1 - fr, 0.25 + 0.65 * fr, 0.2, 0.95, 0)
    end
    for _, t in ipairs(f.texts) do
        local w = 0
        local okm, mw = pcall(vise.ui.measure_text, t[3])
        if okm and type(mw) == "number" then
            w = mw
        end
        local c = t[4] or WHITE
        pcall(vise.ui.draw_text, t[1] * vw - w / 2, t[2] * vh, t[3], c[1], c[2], c[3], 0.95)
    end
end

return E
