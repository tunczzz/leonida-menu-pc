--!strict
-- Leonida Menu (PC) - shared helpers: logging, player / vehicle / entity helpers,
-- model and anim-dict streaming, entity tracking.
--
-- require("leonida/util") never calls a native while loading. Every native helper
-- below is for the script tick only (vise.on_tick handlers, Leonida jobs, timers);
-- in a UI callback they return nil / false (VISE refuses natives there).
--
-- Natives used here are the ones VISE's own shipped libraries call with the same
-- signatures (scripts/lib/npc_director.luau, mission_flow.luau, vise_trainer.luau).

local U = {}

U.PREFIX = "leonida: "

-- Tick counter (core.luau bumps it once per main tick); per-tick caches key on it.
U.tick_no = 0

----------------------------------------------------------------------------- logging

local once_keys: { [string]: boolean } = {}
local once_count = 0

-- One line in vise.log, prefixed "leonida: ". VISE keeps at most 256 bytes a line
-- and 16 lines a tick per script, so keep lines short.
function U.log(msg: any)
    local text = U.PREFIX .. tostring(msg)
    if #text > 250 then
        text = string.sub(text, 1, 247) .. "..."
    end
    pcall(vise.log, text)
end

-- Logs `msg` only the first time `key` is seen (per script load).
function U.log_once(key: string, msg: any): boolean
    if once_keys[key] then
        return false
    end
    if once_count < 2048 then
        once_keys[key] = true
        once_count += 1
    end
    U.log(msg)
    return true
end

-- Short error text for logs ("lib/leonida/sections/self.luau:12: boom" -> kept as is, cut to 160).
function U.err_text(err: any): string
    local s = tostring(err)
    if #s > 160 then
        s = string.sub(s, 1, 157) .. "..."
    end
    return s
end

-- Monotonic milliseconds (vise.perf.now_ms; -1 when VISE has no perf clock). Not a native:
-- safe on the tick, in jobs and in UI callbacks. Used to time the menu's own work.
local perf_now: any = nil
do
    local p = (vise :: any).perf
    if type(p) == "table" and type(p.now_ms) == "function" then
        perf_now = p.now_ms
    end
end

function U.now_ms(): number
    if perf_now == nil then
        return -1
    end
    local ok, t = pcall(perf_now)
    if ok and type(t) == "number" then
        return t
    end
    return -1
end

----------------------------------------------------------------------------- small maths

function U.clamp(v: number, lo: number, hi: number): number
    if v < lo then
        return lo
    elseif v > hi then
        return hi
    end
    return v
end

function U.round(v: number, step: number?): number
    local s = step or 1
    if s <= 0 then
        return v
    end
    return math.floor(v / s + 0.5) * s
end

function U.is_finite(v: any): boolean
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

----------------------------------------------------------------------------- natives available?

function U.natives(): boolean
    local ok, yes = pcall(vise.native.available)
    return ok and yes == true
end

function U.handle_ok(h: any): boolean
    if type(h) ~= "string" then
        return false
    end
    local ok, valid = pcall(vise.native.handle_valid, h)
    return ok and valid == true
end

----------------------------------------------------------------------------- player

local ped_cache: string? = nil
local ped_cache_tick = -1

-- The player's ped handle (16-byte string), or nil. Cached for the current tick.
function U.ped(): string?
    if ped_cache_tick == U.tick_no then
        return ped_cache
    end
    ped_cache_tick = U.tick_no
    ped_cache = nil
    local ok, ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if ok and U.handle_ok(ped) then
        ped_cache = ped
    end
    return ped_cache
end

-- Drops the per-tick ped cache (after a model swap in the same tick).
function U.forget_ped()
    ped_cache_tick = -1
    ped_cache = nil
end

-- The local player's index (i32), or nil. Most 1.0.2.1 PLAYER:: natives take the ped
-- handle instead (e.g. PLAYER::SET_PLAYER_WANTED_LEVEL "h,i32->").
function U.player_index(): number?
    local ok, idx = pcall(vise.native.call, "PLAYER::GET_PLAYER_INDEX", "->i32")
    if ok and type(idx) == "number" then
        return idx
    end
    return nil
end

----------------------------------------------------------------------------- entities

function U.exists(entity: any): boolean
    if not U.handle_ok(entity) then
        return false
    end
    local ok, yes = pcall(vise.native.call, "ENTITY::DOES_ENTITY_EXIST", "h->b", entity)
    return ok and yes == true
end

-- The vehicle the player uses (sits in or is getting into), or nil.
function U.vehicle(ped: string?): string?
    local p = ped or U.ped()
    if p == nil then
        return nil
    end
    local ok, veh = pcall(vise.native.call, "PED::GET_VEHICLE_PED_IS_USING", "h,b->h", p, false)
    if ok and U.exists(veh) then
        return veh
    end
    return nil
end

-- x, y, z of an entity (default: the player). nil when it cannot be read.
function U.coords(entity: string?): (number?, number?, number?)
    local e = entity or U.ped()
    if e == nil then
        return nil, nil, nil
    end
    local ok, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", e, true)
    if ok and U.is_finite(x) and U.is_finite(y) and U.is_finite(z) then
        return x, y, z
    end
    return nil, nil, nil
end

-- Unit forward vector of an entity (default: the player).
function U.forward(entity: string?): (number?, number?, number?)
    local e = entity or U.ped()
    if e == nil then
        return nil, nil, nil
    end
    local ok, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", e)
    if ok and U.is_finite(x) and U.is_finite(y) and U.is_finite(z) then
        return x, y, z
    end
    return nil, nil, nil
end

-- Heading in RADIANS as 1.0.2.1 returns it (math.deg() for display).
function U.heading(entity: string?): number?
    local e = entity or U.ped()
    if e == nil then
        return nil
    end
    local ok, h = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEADING", "h->f32", e)
    if ok and U.is_finite(h) then
        return h
    end
    return nil
end

-- A point `dist` metres in front of an entity (default: the player), plus `up` metres.
function U.front(dist: number, entity: string?, up: number?): (number?, number?, number?)
    local e = entity or U.ped()
    local x, y, z = U.coords(e)
    local fx, fy = U.forward(e)
    if x == nil or y == nil or z == nil or fx == nil or fy == nil then
        return nil, nil, nil
    end
    return x + fx * dist, y + fy * dist, z + (up or 0)
end

local function handle_buffer(h: string): buffer
    local b = buffer.create(16)
    buffer.writestring(b, 0, h, 16)
    return b
end

-- Deletes an entity the script may own (mission-entity claim first, then DELETE_ENTITY
-- with a pointer to the handle, as scripts/lib/mission_flow.luau does). True when gone.
function U.delete(entity: any): boolean
    if not U.exists(entity) then
        return true
    end
    pcall(vise.native.call, "ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", entity, true, true)
    pcall(vise.native.call, "ENTITY::DELETE_ENTITY", "buf->", handle_buffer(entity))
    return not U.exists(entity)
end

-- Gives an entity back to the game (it despawns when the game wants).
function U.release(entity: any)
    if not U.exists(entity) then
        return
    end
    pcall(vise.native.call, "ENTITY::SET_ENTITY_AS_NO_LONGER_NEEDED", "buf->", handle_buffer(entity))
end

----------------------------------------------------------------------------- entity tracking

export type Tracked = { handle: string, tag: string, delete_on_unload: boolean }

U.tracked = {} :: { Tracked }

-- Remembers a spawned entity. `tag` groups entities for U.cleanup(tag).
-- delete_on_unload (default false): when the menu script is removed, delete it
-- instead of handing it back to the game.
function U.track(handle: string, tag: string?, delete_on_unload: boolean?)
    if not U.handle_ok(handle) then
        return
    end
    for _, t in ipairs(U.tracked) do
        if t.handle == handle then
            t.tag = tag or t.tag
            return
        end
    end
    if #U.tracked >= 512 then
        table.remove(U.tracked, 1)
    end
    table.insert(U.tracked, { handle = handle, tag = tag or "misc", delete_on_unload = delete_on_unload == true })
end

function U.untrack(handle: string)
    for i = #U.tracked, 1, -1 do
        if U.tracked[i].handle == handle then
            table.remove(U.tracked, i)
        end
    end
end

-- Handles tracked under `tag` that still exist (prunes the gone ones).
function U.tracked_list(tag: string?): { string }
    local out = {}
    for i = #U.tracked, 1, -1 do
        local t = U.tracked[i]
        if not U.exists(t.handle) then
            table.remove(U.tracked, i)
        elseif tag == nil or t.tag == tag then
            table.insert(out, 1, t.handle)
        end
    end
    return out
end

-- Deletes every tracked entity with `tag` (nil = every tag). Returns how many went.
function U.cleanup(tag: string?): number
    local n = 0
    for i = #U.tracked, 1, -1 do
        local t = U.tracked[i]
        if tag == nil or t.tag == tag then
            if U.delete(t.handle) then
                n += 1
            end
            table.remove(U.tracked, i)
        end
    end
    return n
end

----------------------------------------------------------------------------- waiting (jobs only)

-- Who is running right now: "init" (loading), "main" (the menu's tick), "job" (a
-- Leonida job on a worker tick handler), "timer", "ui" (render thread) or
-- "idle". Every entry point sets it; it is how U.wait knows it may pause.
U.context = "init"

-- True when the running code is a Leonida job and may pause with U.wait.
function U.can_wait(): boolean
    return U.context == "job"
end

-- Pauses the running Leonida job for `ms` (0 = next tick). Only valid inside a job
-- (L.run, action rows, input rows); anywhere else it raises, because pausing the
-- menu's own tick would freeze the menu. Never call vise.wait / WAIT directly.
function U.wait(ms: number)
    if U.context ~= "job" then
        error("L.wait is only allowed inside a job (L.run, an action or input row)", 2)
    end
    vise.wait(U.clamp(ms, 0, 60000))
    U.context = "job" -- only job threads ever resume here
end

-- Runs fn with U.context set to `ctx`, restoring the previous value afterwards.
function U.with_context(ctx: string, fn: (...any) -> ...any, ...: any): (boolean, any)
    local prev = U.context
    U.context = ctx
    local ok, res = pcall(fn, ...)
    U.context = prev
    return ok, res
end

----------------------------------------------------------------------------- models

-- 64-bit model hash ("0x...") for a model name, or the hash itself when given one.
function U.model_hash(model: string): string?
    if type(model) ~= "string" or #model == 0 then
        return nil
    end
    if string.match(model, "^0[xX]%x+$") then
        local digits = string.upper(string.sub(model, 3))
        if #digits > 16 then
            return nil
        end
        return "0x" .. string.rep("0", 16 - #digits) .. digits
    end
    local ok, h = pcall(vise.mm3_64, string.lower(model))
    if ok and type(h) == "string" then
        return h
    end
    return nil
end

function U.model_valid(model: string): boolean
    local h = U.model_hash(model)
    if h == nil then
        return false
    end
    local ok, yes = pcall(vise.native.call, "STREAMING::IS_MODEL_VALID", "u64->b", h)
    return ok and yes == true
end

function U.model_loaded(model: string): boolean
    local h = U.model_hash(model)
    if h == nil then
        return false
    end
    local ok, yes = pcall(vise.native.call, "STREAMING::HAS_MODEL_LOADED", "u64->b", h)
    return ok and yes == true
end

-- Asks the game to stream a model and, inside a job, waits up to timeout_ms
-- (default 5000). Returns (true, hash) once loaded, (false, reason) otherwise.
-- Outside a job it never waits: it only asks and answers whether it is loaded now.
function U.request_model(model: string, timeout_ms: number?): (boolean, string)
    local h = U.model_hash(model)
    if h == nil then
        return false, "bad model name"
    end
    local ok_v, valid = pcall(vise.native.call, "STREAMING::IS_MODEL_VALID", "u64->b", h)
    if ok_v and valid == false then
        return false, "not a model in this game: " .. tostring(model)
    end
    pcall(vise.native.call, "STREAMING::REQUEST_MODEL", "u64->", h)
    if U.model_loaded(h) then
        return true, h
    end
    local limit = if timeout_ms == nil then 5000 else timeout_ms
    if not U.can_wait() then
        limit = 0 -- not in a job: only ask
    end
    local waited = 0
    while waited < limit do
        U.wait(50)
        waited += 50
        if U.model_loaded(h) then
            return true, h
        end
    end
    if U.model_loaded(h) then
        return true, h
    end
    return false, "model did not load in time: " .. tostring(model)
end

function U.release_model(model: string)
    local h = U.model_hash(model)
    if h ~= nil then
        pcall(vise.native.call, "STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", h)
    end
end

----------------------------------------------------------------------------- anim dicts

-- Streams an animation dictionary through VISE's anim service (vise.anim.*) and,
-- inside a job, waits up to timeout_ms (default 5000). `dict` is a name or hash.
function U.request_anim(dict: string | number, timeout_ms: number?): (boolean, string?)
    if type(vise.anim) ~= "table" then
        return false, "vise.anim unavailable"
    end
    local ok_e, exists = pcall(vise.anim.dict_exists, dict)
    if ok_e and exists == false then
        return false, "no such anim dict: " .. tostring(dict)
    end
    pcall(vise.anim.request_dict, dict)
    local function loaded(): boolean
        local ok, yes = pcall(vise.anim.has_dict_loaded, dict)
        return ok and yes == true
    end
    if loaded() then
        return true, nil
    end
    local limit = if timeout_ms == nil then 5000 else timeout_ms
    if not U.can_wait() then
        limit = 0 -- not in a job: only ask
    end
    local waited = 0
    while waited < limit do
        U.wait(50)
        waited += 50
        if loaded() then
            return true, nil
        end
    end
    if loaded() then
        return true, nil
    end
    return false, "anim dict did not load in time: " .. tostring(dict)
end

function U.release_anim(dict: string | number)
    if type(vise.anim) == "table" then
        pcall(vise.anim.release_dict, dict)
    end
end

return U
