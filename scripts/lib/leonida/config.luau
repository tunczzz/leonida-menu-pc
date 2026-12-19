--!strict
-- Leonida Menu (PC) - saved settings, as input/CONFIG.md describes for the PS5 menu.
--
-- Where: VISE gives each script one JSON key/value store, vise.storage, kept in
--   <Larp>\bin\scripts\.data\leonida_menu.json   (stem of the entry script's file name)
-- (VISE 0.9.0 plugins/luau/src/storage.cpp; docs/luau-cookbook.md "Persistent JSON
-- Config & Storage"). A Luau script cannot create any other file, so:
--   * the settings are top-level keys of that file ({"godMode": true, ...});
--   * the crash guard (PS5: config.applying) is the key "_leonidaApplying" in it;
--   * section data saved with L.store_set lives under keys starting with "_".
-- What VISE already guarantees and Leonida relies on:
--   * every write goes to a temp file that is then renamed over the old one;
--   * keys come out sorted (std::map); keys Leonida does not write stay as they are;
--   * a file that is not valid JSON (or over 64 KiB) is never overwritten: VISE logs
--     "Luau storage file unreadable, corrupt or over max_storage_bytes; storage is
--     read-only this session so the file is kept" and every write returns false.
-- Settings rows are a fixed allow-list: only rows created with a `key` field.
-- Nothing is saved or applied by itself.

local U = require("leonida/util")

local C = {}

C.LOAD_ON_START = "loadOnStart"
C.GUARD_KEY = "_leonidaApplying"
C.APPLY_DELAY = 10 -- seconds after start (game ticks) before Load on start applies
C.GUARD_WINDOW = 60 -- seconds the guard stays after an applied start

C.status = "not saved yet"
C.unknown_keys = 0

type Row = any

local declared: { [string]: Row } = {}
local order: { string } = {}
-- `order` is sorted when it is read (declare only appends): sorting on every declare cost
-- O(K^2 log K) while a section with many saved rows loaded, all in one tick.
local order_dirty = false

local function sorted_order(): { string }
    if order_dirty then
        order_dirty = false
        table.sort(order)
    end
    return order
end

local function storage_ok(): boolean
    return type(vise.storage) == "table"
end

local function sget(key: string): any
    if not storage_ok() then
        return nil
    end
    local ok, v = pcall(vise.storage.get, key)
    if ok then
        return v
    end
    return nil
end

local function sset(key: string, value: any): boolean
    if not storage_ok() then
        return false
    end
    local ok, done = pcall(vise.storage.set, key, value)
    return ok and done == true
end

local function sremove(key: string): boolean
    if not storage_ok() then
        return false
    end
    local ok, done = pcall(vise.storage.remove, key)
    return ok and done == true
end

local function skeys(): { string }
    if not storage_ok() then
        return {}
    end
    local ok, keys = pcall(vise.storage.keys)
    if ok and type(keys) == "table" then
        return keys
    end
    return {}
end

-- A settings key: 1..64 letters, digits or underscores, not starting with "_".
function C.valid_key(key: any): boolean
    return type(key) == "string" and #key >= 1 and #key <= 64 and string.match(key, "^[A-Za-z][A-Za-z0-9_]*$") ~= nil
end

-- Adds a row to the allow-list. Only toggle, slider and list rows can be saved.
function C.declare(key: string, row: Row): boolean
    if not C.valid_key(key) then
        U.log("config: key '" .. tostring(key) .. "' refused (letters, digits, _; not starting with _)")
        return false
    end
    if row.kind ~= "toggle" and row.kind ~= "slider" and row.kind ~= "list" then
        U.log("config: key '" .. key .. "' refused: only toggle, slider and list rows are saved")
        return false
    end
    if declared[key] ~= nil and declared[key] ~= row then
        U.log("config: key '" .. key .. "' already belongs to row '" .. tostring(declared[key].label) .. "'")
        return false
    end
    if declared[key] == nil then
        table.insert(order, key)
        order_dirty = true
    end
    declared[key] = row
    return true
end

-- Takes a key back off the allow-list (a section whose init failed).
function C.undeclare(key: string, row: Row)
    if declared[key] ~= row then
        return
    end
    declared[key] = nil
    local i = table.find(order, key)
    if i ~= nil then
        table.remove(order, i)
    end
end

function C.row(key: string): Row?
    return declared[key]
end

function C.keys(): { string }
    return table.clone(sorted_order())
end

-- The value written for a row (toggles: boolean; sliders: number; lists: the 0-based
-- option index, as the PS5 file stores it: speedometer 0 Off, 1 km/h, 2 mph).
function C.value_of(row: Row): any
    if row.kind == "toggle" then
        return row.value == true
    elseif row.kind == "list" then
        return (tonumber(row.value) or 1) - 1
    end
    return row.value
end

-- A stored value turned into a row value, or nil when it does not fit the row.
function C.coerce(row: Row, v: any): any
    if row.kind == "toggle" then
        if type(v) == "boolean" then
            return v
        end
        return nil
    elseif row.kind == "slider" then
        if not U.is_finite(v) then
            return nil
        end
        local n = U.clamp(v, row.min, row.max)
        if row.step ~= nil and row.step > 0 then
            n = U.clamp(row.min + U.round(n - row.min, row.step), row.min, row.max)
        end
        return n
    elseif row.kind == "list" then
        if not U.is_finite(v) then
            return nil
        end
        local count = row.count ~= nil and row.count() or 1
        return U.clamp(math.floor(v) + 1, 1, math.max(1, count))
    end
    return nil
end

-- Writes every listed row's current value now (script tick only).
function C.save(): boolean
    local failed = 0
    for _, key in ipairs(sorted_order()) do
        if not sset(key, C.value_of(declared[key])) then
            failed += 1
        end
    end
    if failed > 0 then
        C.status = "write error"
        U.log(string.format("config: %d of %d key(s) not written (if vise.log says the storage file is corrupt, it is kept as it is)", failed, #order))
        return false
    end
    C.status = string.format("saved (%d)", #order)
    U.log("config: saved " .. tostring(#order) .. " key(s) to scripts/.data/leonida_menu.json")
    return true
end

-- Reads the file: { [key] = coerced value } for listed rows only. Counts the others.
function C.read(): ({ [string]: any }, number, number)
    local out: { [string]: any } = {}
    local unknown = 0
    local bad = 0
    for _, key in ipairs(skeys()) do
        if string.sub(key, 1, 1) ~= "_" then
            local row = declared[key]
            if row == nil then
                unknown += 1
            else
                local v = C.coerce(row, sget(key))
                if v == nil then
                    bad += 1
                else
                    out[key] = v
                end
            end
        end
    end
    C.unknown_keys = unknown
    return out, unknown, bad
end

-- Applies the file now through apply(row, value) (script tick only).
function C.load(apply: (Row, any) -> ()): number
    local values, unknown, bad = C.read()
    local n = 0
    for _, key in ipairs(sorted_order()) do
        local v = values[key]
        if v ~= nil then
            local ok, err = pcall(apply, declared[key], v)
            if ok then
                n += 1
            else
                U.log("config: applying '" .. key .. "' failed: " .. U.err_text(err))
            end
        end
    end
    C.status = string.format("loaded (%d)", n)
    local extra = ""
    if unknown > 0 then
        extra ..= string.format(", %d unknown key(s) kept", unknown)
    end
    if bad > 0 then
        extra ..= string.format(", %d value(s) of the wrong type ignored", bad)
    end
    U.log("config: loaded " .. tostring(n) .. " key(s)" .. extra)
    return n
end

-- Removes every settings key (keys starting with "_" stay). Script tick only.
function C.delete(): boolean
    local failed = 0
    local n = 0
    for _, key in ipairs(skeys()) do
        if string.sub(key, 1, 1) ~= "_" then
            if sremove(key) then
                n += 1
            else
                failed += 1
            end
        end
    end
    local los = declared[C.LOAD_ON_START]
    if los ~= nil then
        los.value = false
    end
    if failed > 0 then
        C.status = "write error"
        U.log("config: delete: " .. tostring(failed) .. " key(s) not removed")
        return false
    end
    C.status = "deleted"
    U.log("config: deleted " .. tostring(n) .. " saved key(s)")
    return true
end

-- Writes one listed key now (Load on start writes itself when changed).
function C.write_key(key: string): boolean
    local row = declared[key]
    if row == nil then
        return false
    end
    if not sset(key, C.value_of(row)) then
        C.status = "write error"
        return false
    end
    return true
end

----------------------------------------------------------------------------- crash guard

function C.stored_load_on_start(): boolean
    return sget(C.LOAD_ON_START) == true
end

function C.guard_present(): boolean
    return sget(C.GUARD_KEY) ~= nil
end

function C.guard_begin(): boolean
    return sset(C.GUARD_KEY, true)
end

function C.guard_end(): boolean
    if sget(C.GUARD_KEY) == nil then
        return true
    end
    return sremove(C.GUARD_KEY)
end

-- Section data (not settings): kept under "_<name>" so Delete saved settings keeps it.
function C.store_get(name: string): any
    if type(name) ~= "string" or #name == 0 then
        return nil
    end
    return sget("_" .. name)
end

function C.store_set(name: string, value: any): boolean
    if type(name) ~= "string" or #name == 0 or #name > 120 or "_" .. name == C.GUARD_KEY then
        return false
    end
    if value == nil then
        return sremove("_" .. name)
    end
    return sset("_" .. name, value)
end

return C
