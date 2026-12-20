-- Leonida Menu (PC) - the menu engine and the API every section uses.
-- Contract: docs/CORE_API.md. Sections get this table as `L` (init(L)) or via
-- require("leonida/core") (same table: VISE caches modules per script VM).
--
-- Threads (VISE 0.9.0): leonida_menu.luau registers one main tick handler, two job
-- worker tick handlers, one HUD callback and one unload handler, all into this module.
-- Natives work on the tick handlers, timers and unload ("reload"/"removed") only.

local U = require("leonida/util")
local I = require("leonida/input")
local UI = require("leonida/ui")
local C = require("leonida/config")
-- Row icon pictures (hash -> picture name). Optional: without the file every icon row gets the dot.
local icons_ok, icons_mod = pcall(require, "leonida/icons")
local ICON_BY_HASH: { [string]: string } = if icons_ok and type(icons_mod) == "table" and type(icons_mod.BY_HASH) == "table"
    then icons_mod.BY_HASH
    else {}

local L = {}

L.VERSION = "0.7-pc.6"
L.back_closes = false -- Settings > Circle closes the menu
L.TITLE = "Leonida"
L.MAIN = "main"
L.SAVELOAD = "set_save_load" -- docs/SPEC.md page id; misc_settings fills it, core adds the config rows
L.ABOUT = "core.about"

-- Main Menu order (docs/v07/spec_v07.json "main", 17 rows). Use L.ORDER.<page> with L.main_entry.
-- v0.7 has no Consumables (now under Self), Fun (now under World) or Radio (now under Game Mods) row.
L.ORDER = {
    self = 100,
    player_model = 200,
    stats = 300,
    wanted = 400,
    vehicle = 500,
    teleport = 600,
    weapon = 700,
    world = 800,
    spooner = 1000,
    bodyguards = 1100,
    animations = 1200,
    particles = 1250,
    game_mods = 1350,
    xml_community = 1450,
    misc = 1500,
    settings = 1600,
    debug = 1700,
    about = 1800, -- PC only: the About page is linked from the end of the Debug Menu, not the Main Menu
}

L.util = U
L.input = I
-- Values sections hand each other (fun: bodyguards / spooner lists; misc_settings: menu_time_scale).
L.shared = {}
L.ui = UI
L.config = C

----------------------------------------------------------------------------- re-exported helpers

L.log = U.log
L.log_once = U.log_once
L.err_text = U.err_text
L.clamp = U.clamp
L.round = U.round
L.ped = U.ped
L.player_index = U.player_index
L.vehicle = U.vehicle
L.coords = U.coords
L.forward = U.forward
L.heading = U.heading
L.front = U.front
L.exists = U.exists
L.handle_ok = U.handle_ok
L.delete = U.delete
L.release = U.release
L.track = U.track
L.untrack = U.untrack
L.tracked = U.tracked_list
L.cleanup = U.cleanup
L.model_hash = U.model_hash
L.model_valid = U.model_valid
L.model_loaded = U.model_loaded
L.request_model = U.request_model
L.release_model = U.release_model
L.request_anim = U.request_anim
L.release_anim = U.release_anim
L.wait = U.wait
L.can_wait = U.can_wait
L.now_ms = U.now_ms
L.store_get = C.store_get
L.store_set = C.store_set

----------------------------------------------------------------------------- row icons

-- v0.7 rows carry a 32-bit icon hash (opts.icon_hash, number or "0x..." string): the joaat hash of a GTA VI
-- blip texture name. The PC overlay cannot draw game textures, so leonida/icons.luau maps each hash to a
-- small picture of the same subject (scripts\lib\leonida\art\icons\<name>.png, drawn in the "Row icons"
-- colour); a hash without a picture (or a picture that is not installed) is drawn as a small dot. The label
-- moves right as in v0.7. A text glyph wins over both: opts.icon (string) or L.icons[hash] = "x". Every
-- glyph hook name the sections try (L.icon, L.icon_glyph, L.icon_for, L.icons[hash]) is the same lookup
-- and returns nil when unmapped (pictures are not glyphs).
local function icon_key(h: any): string?
    local n: number? = nil
    if type(h) == "number" then
        n = h
    elseif type(h) == "string" then
        local hex = string.match(h, "^0[xX](%x+)$") or string.match(h, "^(%x+)$")
        if hex ~= nil and #hex <= 8 then
            n = tonumber(hex, 16)
        end
    end
    if n == nil or n ~= n then
        return nil
    end
    return string.format("0x%x", math.floor(n) % 4294967296)
end
L.icon_key = icon_key

local icon_glyphs: { [string]: string } = {}
L.icons = setmetatable({}, {
    __index = function(_t: any, k: any): string?
        local key = icon_key(k)
        return if key ~= nil then icon_glyphs[key] else nil
    end,
    __newindex = function(_t: any, k: any, v: any)
        local key = icon_key(k)
        if key ~= nil then
            icon_glyphs[key] = if type(v) == "string" and #v > 0 then v else nil
        end
    end,
})

function L.icon_glyph(h: any): string?
    local key = icon_key(h)
    return if key ~= nil then icon_glyphs[key] else nil
end
L.icon = L.icon_glyph
L.icon_for = L.icon_glyph

-- The picture name for a hash (nil: none). Memoised per raw hash value: build_view asks for every
-- shown row on every tick.
local icon_pics: { [any]: any } = {}
local function icon_picture(h: any): string?
    if h == nil or h == 0 or h == "" then
        return nil
    end
    local p = icon_pics[h]
    if p == nil then
        local key = icon_key(h)
        p = (key ~= nil and ICON_BY_HASH[key]) or false
        icon_pics[h] = p
    end
    return if type(p) == "string" then p else nil
end
L.icon_picture = icon_picture

----------------------------------------------------------------------------- state

type Row = any
type Page = any

local pages: { [string]: Page } = {}
local page_order: { string } = {}
local all_rows: { Row } = {}
-- Rows taken out of the menu are marked row._gone and compacted out of all_rows in one pass
-- (compact_rows): finding and removing them one by one made Page:clear() on a long page cost
-- O(page rows x all rows): about 7 million comparisons in one tick for a 2,000-row list.
local gone_rows = 0
local ticking: { Row } = {} -- toggles that are on and have on_tick
local hooks: { { name: string, fn: (number) -> (), dead: boolean } } = {}
local disable_all_hooks: { () -> () } = {}
local jobs: { { name: string, fn: any, args: any } } = {}
local job_busy: { [string]: boolean } = {}
local sections: { any } = {}
local section_queue: { any } = {}
local section_i = 0
local current_section: any = nil

local state = {
    open = false,
    stack = {} :: { { page: string, sel: number, first: number, sel_row: Row? } },
    textbox = nil :: any,
    confirm_row = nil :: Row?,
    confirm_until = 0,
    notice = nil :: string?,
    notice_until = 0,
    blocking = false,
    time = 0, -- seconds of game ticks since the script started
    dt = 0,
    last_ped = nil :: string?,
    ped_changed = false,
    sections_done = false,
    restore = nil :: any, -- hot state waiting to be applied
    startup_checked = false,
    autoload_at = nil :: number?,
    guard_left = nil :: number?,
    errors = {} :: { [string]: boolean },
    hud_failed = false,
    banner = nil :: string?,
    config_rows = false,
    defaults_pending = false, -- default-on toggles still to switch on (once natives work)
    fresh = true,
}
L.state = state

local view: any = { open = false, rows = {} }
local toasts: { any } = {}
local translations: { [string]: string }? = nil
local alt_handler: any = nil

-- The translated text for an English menu text (language.json style map), or the text.
local function tr(s: string): string
    local t = translations
    if t ~= nil then
        local v = t[s]
        if type(v) == "string" and #v > 0 then
            return v
        end
    end
    return s
end
L.tr = tr

-- Sets the translation map ({ [english] = translated }) or nil for English.
function L.set_translations(map: { [string]: string }?)
    translations = map
end

-- Square (X) on a row: row.opts.on_alt(row) when the row has one, else this handler
-- (Settings > Hotkeys / favourites). fn(row) runs on the main tick, no waits.
function L.set_alt_handler(fn: any)
    alt_handler = fn
end

local PAD_CHARS = " abcdefghijklmnopqrstuvwxyz0123456789-_.'"

----------------------------------------------------------------------------- notify

-- Shows a Leonida toast (top right, drawn by the overlay) and logs it.
-- opts: { seconds = 4, game = false (also post the game's own tip notice), log = true }
function L.notify(msg: any, opts: any?)
    local o = if type(opts) == "table" then opts elseif type(opts) == "number" then { seconds = opts } else {}
    local text = tr(tostring(msg))
    local secs = U.clamp(tonumber(o.seconds) or 4, 1, 30)
    if #toasts >= 4 then
        table.remove(toasts, 1)
    end
    table.insert(toasts, { text = text, t = secs, alpha = 1 })
    if o.log ~= false then
        U.log("notify: " .. text)
    end
    if o.game == true and U.context ~= "ui" and type(vise.gameui) == "table" then
        pcall(vise.gameui.notice, "tip", "", text, nil, secs)
    end
end

-- A short message in the menu's help box (under the footer) for `seconds`.
function L.menu_notice(msg: string, seconds: number?)
    state.notice = tr(msg)
    state.notice_until = state.time + (seconds or 3)
end

----------------------------------------------------------------------------- calling section code

local function fail_once(key: string, msg: string)
    if not state.errors[key] then
        state.errors[key] = true
        U.log(msg)
    end
end

-- pcall with a log line on error (once per key). Returns ok, result.
local function guarded(key: string, what: string, fn: any, ...: any): (boolean, any)
    if type(fn) ~= "function" then
        return true, nil
    end
    local ok, res = pcall(fn, ...)
    if not ok then
        fail_once(key .. "|" .. tostring(res), what .. " failed: " .. U.err_text(res))
    end
    return ok, res
end
L.guarded = guarded

----------------------------------------------------------------------------- jobs

-- Runs fn(...) on a job worker (its own tick handler): it may pause with L.wait and
-- use L.request_model / L.request_anim with a timeout. One job per name at a time:
-- a second L.run with the same name while the first is queued or running is ignored
-- (returns false). Errors are logged once and shown as a toast.
function L.run(name: string, fn: any, ...: any): boolean
    if type(fn) ~= "function" then
        return false
    end
    local n = tostring(name)
    if job_busy[n] then
        return false
    end
    if #jobs >= 32 then
        U.log_once("jobs-full", "job queue full (32): '" .. n .. "' dropped")
        return false
    end
    job_busy[n] = true
    table.insert(jobs, { name = n, fn = fn, args = table.pack(...) })
    return true
end

function L.job_running(name: string): boolean
    return job_busy[tostring(name)] == true
end

-- Body of each worker tick handler (leonida_menu.luau registers two).
function L.worker_tick(_dt: number)
    if #jobs == 0 then
        return
    end
    local job = table.remove(jobs, 1)
    if job == nil then
        return
    end
    U.context = "job"
    local ok, err = pcall(job.fn, table.unpack(job.args, 1, job.args.n))
    U.context = "idle"
    job_busy[job.name] = nil
    if not ok then
        fail_once("job|" .. job.name .. "|" .. tostring(err), "'" .. job.name .. "' failed: " .. U.err_text(err))
        L.notify(job.name .. " failed (see vise.log)", { log = false })
    end
end

----------------------------------------------------------------------------- timers & hooks

-- One-shot callback after ms on the script tick (natives allowed, no L.wait).
function L.after(ms: number, fn: () -> ()): number?
    local ok, id = pcall(vise.timer.after, math.max(0, ms), function()
        U.with_context("timer", function()
            guarded("timer", "timer", fn)
        end)
    end)
    return if ok then id else nil
end

-- Repeating callback every ms (natives allowed, no L.wait). Cancel with L.cancel(id).
function L.every(ms: number, fn: () -> ()): number?
    local ok, id = pcall(vise.timer.every, math.max(1, ms), function()
        U.with_context("timer", function()
            guarded("every", "timer", fn)
        end)
    end)
    return if ok then id else nil
end

function L.cancel(id: number?)
    if id ~= nil then
        pcall(vise.timer.cancel, id)
    end
end

-- An always-on per-tick hook: fn(dt) every tick on the main tick. Keep it cheap. An
-- error logs once and removes the hook. Returns a handle for L.remove_tick.
function L.on_tick(name: string, fn: (number) -> ()): any
    local h = { name = tostring(name), fn = fn, dead = false }
    table.insert(hooks, h)
    return h
end

function L.remove_tick(h: any)
    if type(h) == "table" then
        h.dead = true
    end
end

-- Called by "Disable all mods" (L.disable_all) after every toggle went off.
function L.on_disable_all(fn: () -> ())
    table.insert(disable_all_hooks, fn)
end

function L.time(): number
    return state.time
end

function L.dt(): number
    return state.dt
end

function L.ped_changed(): boolean
    return state.ped_changed
end

-- True while a text box of the menu is being typed in (keys belong to it then).
function L.typing(): boolean
    return state.textbox ~= nil
end

function L.is_open(): boolean
    return state.open
end

----------------------------------------------------------------------------- rows: values

local function row_label(row: Row): string
    local l = row.label
    if type(l) == "function" then
        local ok, s = pcall(l, row)
        return if ok then tostring(s) else "?"
    end
    return tostring(l)
end
L.row_label = row_label

local function list_items(row: Row): { any }
    local items = row.opts.items
    if type(items) == "function" then
        local ok, t = pcall(items, row)
        if ok and type(t) == "table" then
            return t
        end
        return {}
    elseif type(items) == "table" then
        return items
    end
    return {}
end

local function item_label(item: any): string
    if type(item) == "table" then
        return tostring(item.label or item.name or item[1] or "?")
    end
    return tostring(item)
end

local function set_ticking(row: Row, on: boolean)
    local idx = table.find(ticking, row)
    if on and idx == nil and type(row.opts.on_tick) == "function" then
        table.insert(ticking, row)
    elseif not on and idx ~= nil then
        table.remove(ticking, idx)
    end
end

local function compact_rows()
    if gone_rows == 0 then
        return
    end
    local j = 0
    local n = #all_rows
    for i = 1, n do
        local r = all_rows[i]
        if not r._gone then
            j += 1
            all_rows[j] = r
        end
    end
    for i = n, j + 1, -1 do
        all_rows[i] = nil
    end
    gone_rows = 0
end

-- Takes a row out of the bookkeeping: off the tick list, its config key back, gone from all_rows.
local function drop_row(row: Row)
    set_ticking(row, false)
    if row.key ~= nil then
        C.undeclare(row.key, row)
    end
    if not row._gone then
        row._gone = true
        gone_rows += 1
    end
end

local function feature_failed(row: Row, what: string, err: any)
    local label = row_label(row)
    fail_once("feat|" .. row.uid .. "|" .. what, label .. ": " .. what .. " failed, switched off: " .. U.err_text(err))
    if row.kind == "toggle" and row.value == true then
        row.value = false
        set_ticking(row, false)
        if what ~= "on_disable" then
            pcall(row.opts.on_disable, row)
        end
        L.notify(label .. " was switched off (error, see vise.log)", { log = false })
    end
end

-- Sets a row's value the way the menu does: toggles call on_enable / on_disable,
-- every kind calls on_change. Script tick only (callbacks may call natives).
-- Returns true when the value changed.
function L.set(row: Row, v: any, source: string?): boolean
    if type(row) ~= "table" then
        return false
    end
    local o = row.opts
    if row.kind == "toggle" then
        local on = v == true
        if row.pending_on then
            -- a default-on toggle that was never switched on: make L.set see it as off
            row.pending_on = nil
            row.value = false
        end
        if row.value == on then
            return false
        end
        row.value = on
        if on then
            local ok, err = pcall(o.on_enable or function() end, row)
            if not ok then
                feature_failed(row, "on_enable", err)
                return false
            end
            set_ticking(row, true)
        else
            set_ticking(row, false)
            local ok, err = pcall(o.on_disable or function() end, row)
            if not ok then
                fail_once("feat|" .. row.uid .. "|off", row_label(row) .. ": on_disable failed: " .. U.err_text(err))
            end
        end
        guarded("chg|" .. row.uid, row_label(row) .. ": on_change", o.on_change, on, row)
        if row.key == C.LOAD_ON_START and source ~= "config" then
            C.write_key(C.LOAD_ON_START)
        end
        return true
    elseif row.kind == "slider" then
        if not U.is_finite(v) then
            return false
        end
        local n = U.clamp(v, row.min, row.max)
        if row.step > 0 then
            n = U.clamp(row.min + U.round(n - row.min, row.step), row.min, row.max)
            -- tidy float steps (0.1 + 0.2)
            n = math.floor(n * 1e6 + 0.5) / 1e6
        end
        if n == row.value then
            return false
        end
        row.value = n
        guarded("chg|" .. row.uid, row_label(row) .. ": on_change", o.on_change, n, row)
        return true
    elseif row.kind == "list" then
        local items = list_items(row)
        local count = #items
        if count == 0 or not U.is_finite(v) then
            return false
        end
        local idx = math.floor(v)
        if idx < 1 or idx > count then
            idx = U.clamp(idx, 1, count)
        end
        if idx == row.value then
            return false
        end
        row.value = idx
        guarded("chg|" .. row.uid, row_label(row) .. ": on_change", o.on_change, idx, items[idx], row)
        return true
    elseif row.kind == "input" then
        row.value = tostring(v or "")
        return true
    end
    return false
end

function L.get(row: Row): any
    if type(row) ~= "table" then
        return nil
    end
    return row.value
end

-- The selected item of a list row (or nil).
function L.list_item(row: Row): any
    if type(row) ~= "table" or row.kind ~= "list" then
        return nil
    end
    return list_items(row)[row.value]
end

-- Turns every toggle off (Settings: Disable all mods), then runs L.on_disable_all hooks.
function L.disable_all(): number
    local n = 0
    compact_rows()
    for _, row in ipairs(all_rows) do
        if not row._gone and row.kind == "toggle" and row.value == true and row.opts.keep_on_disable_all ~= true then
            if L.set(row, false) then
                n += 1
            end
        end
    end
    for _, fn in ipairs(disable_all_hooks) do
        guarded("disable_all", "disable_all hook", fn)
    end
    U.log("disable all: " .. tostring(n) .. " toggle(s) switched off")
    return n
end

-- Switches on the toggles that start On (default = true) and have on_enable / on_tick:
-- new_row only shows them On. Runs on the main tick once natives work, after a hot reload
-- has carried values over (a carried-over Off clears pending_on through L.set).
local function enable_defaults()
    state.defaults_pending = false
    local n = 0
    compact_rows()
    for _, row in ipairs(all_rows) do
        if row.pending_on and not row._gone then
            row.pending_on = nil
            if row.kind == "toggle" and row.value == true then
                local ok, err = pcall(row.opts.on_enable or function() end, row)
                if ok then
                    set_ticking(row, true)
                    n += 1
                else
                    feature_failed(row, "on_enable", err)
                end
            end
        end
    end
    if n > 0 then
        U.log("default-on toggles switched on: " .. tostring(n))
    end
end

----------------------------------------------------------------------------- pages and rows

local Page = {}
Page.__index = Page

local function new_row(page: Page, kind: string, opts: any): Row
    local o = if type(opts) == "table" then opts else { label = tostring(opts) }
    local label = o.label
    if label == nil then
        label = "?"
    end
    local id = o.id
    if id == nil and type(label) == "string" then
        id = label
    end
    local row: any = {
        kind = kind,
        label = label,
        page = page,
        opts = o,
        uid = page.id .. ":" .. tostring(id or #page.rows + 1),
        key = o.key,
        order = o.order,
    }
    if kind == "toggle" then
        row.default = o.default == true
        row.value = row.default
        if row.default and (type(o.on_enable) == "function" or type(o.on_tick) == "function") then
            -- shown On at once; on_enable / on_tick run from the main tick (enable_defaults)
            row.pending_on = true
            state.defaults_pending = true
        end
    elseif kind == "slider" then
        row.min = tonumber(o.min) or 0
        row.max = tonumber(o.max) or 100
        if row.max < row.min then
            row.min, row.max = row.max, row.min
        end
        row.step = tonumber(o.step) or 1
        row.default = U.clamp(tonumber(o.default) or row.min, row.min, row.max)
        row.value = row.default
    elseif kind == "list" then
        row.default = math.max(1, math.floor(tonumber(o.default) or 1))
        row.value = row.default
        row.count = function(): number
            return #list_items(row)
        end
    elseif kind == "input" then
        row.default = tostring(o.default or "")
        row.value = row.default
        row.max_len = U.clamp(math.floor(tonumber(o.max) or 32), 1, 120)
    end
    if row.key ~= nil then
        if not C.declare(row.key, row) then
            row.key = nil
        end
    end
    table.insert(page.rows, row)
    table.insert(all_rows, row)
    if current_section ~= nil then
        table.insert(current_section.rows, row)
    end
    return row
end

-- Creates (or returns) a page. opts: { on_open = fn(page), on_close = fn(page),
-- on_tick = fn(dt, page) (while it is the open page), parent = page_id }
function L.page(id: string, title: string, opts: any?): Page
    local existing = pages[id]
    if existing ~= nil then
        if title ~= nil then
            existing.title = title
        end
        if type(opts) == "table" then
            existing.opts = opts
        end
        return existing
    end
    local p = setmetatable({ id = id, title = title or id, rows = {}, opts = opts or {} }, Page)
    pages[id] = p
    table.insert(page_order, id)
    return p
end

function L.get_page(id: string): Page?
    return pages[id]
end

function Page:toggle(opts: any): Row
    return new_row(self, "toggle", opts)
end

function Page:slider(opts: any): Row
    return new_row(self, "slider", opts)
end

function Page:list(opts: any): Row
    return new_row(self, "list", opts)
end

function Page:action(opts: any): Row
    return new_row(self, "action", opts)
end

function Page:input(opts: any): Row
    return new_row(self, "input", opts)
end

function Page:info(opts: any): Row
    return new_row(self, "info", opts)
end

function Page:submenu(label: any, target: string, opts: any?): Row
    local o = if type(opts) == "table" then table.clone(opts) else {}
    o.label = label
    o.target = target
    return new_row(self, "submenu", o)
end

function Page:separator(label: string?): Row
    return new_row(self, "separator", { label = label or "", id = "sep" .. tostring(#self.rows + 1) })
end

-- Removes one row (toggles that are on are switched off first).
function Page:remove(row: Row)
    if row.kind == "toggle" and row.value == true then
        L.set(row, false)
    end
    local i = table.find(self.rows, row)
    if i ~= nil then
        table.remove(self.rows, i)
    end
    drop_row(row)
end

-- Removes every row (use from on_open to rebuild a dynamic list). Same order and effects as
-- removing them one by one from the last, in O(rows): the last row is popped off the end, and
-- only a row an on_disable moved is looked up.
function Page:clear()
    local rows = self.rows
    local i = #rows
    while i > 0 do
        local row = rows[i]
        if row.kind == "toggle" and row.value == true then
            L.set(row, false)
        end
        if rows[i] == row then
            table.remove(rows, i)
        else
            local j = table.find(rows, row)
            if j ~= nil then
                table.remove(rows, j)
            end
        end
        drop_row(row)
        i = math.min(i - 1, #rows)
    end
end

function Page:rows_list(): { Row }
    return self.rows
end

-- Adds a row to the Main Menu, kept sorted by `order` (see CORE_API.md for the numbers).
function L.main_entry(label: string, page_id: string, order: number?, opts: any?): Row
    local main = pages[L.MAIN]
    local o = if type(opts) == "table" then table.clone(opts) else {}
    o.order = order or 1000
    o.id = o.id or ("main." .. page_id)
    local row = main:submenu(label, page_id, o)
    row.order = o.order
    table.sort(main.rows, function(a: Row, b: Row): boolean
        local oa, ob = a.order or 1000, b.order or 1000
        if oa == ob then
            return row_label(a) < row_label(b)
        end
        return oa < ob
    end)
    if current_section ~= nil then
        table.insert(current_section.main_rows, row)
    end
    return row
end

----------------------------------------------------------------------------- navigation

local function top(): any
    return state.stack[#state.stack]
end

local function row_visible(row: Row): boolean
    local v = row.opts.visible
    if v == nil then
        return true
    end
    if type(v) == "function" then
        local ok, yes = pcall(v, row)
        return ok and yes ~= false
    end
    return v ~= false
end

local function row_enabled(row: Row): boolean
    local e = row.opts.enabled
    if e == nil then
        return true
    end
    if type(e) == "function" then
        local ok, yes = pcall(e, row)
        return ok and yes ~= false
    end
    return e ~= false
end

local function visible_rows(page: Page): { Row }
    local out = {}
    for _, r in ipairs(page.rows) do
        if row_visible(r) then
            table.insert(out, r)
        end
    end
    return out
end

local function selectable(r: Row): boolean
    return r.kind ~= "separator"
end

local function clamp_selection(frame: any, rows: { Row })
    local n = #rows
    if n == 0 then
        frame.sel = 1
        frame.first = 1
        frame.sel_row = nil
        return
    end
    local idx = nil
    if frame.sel_row ~= nil then
        idx = table.find(rows, frame.sel_row)
    end
    if idx == nil then
        idx = U.clamp(frame.sel or 1, 1, n)
    end
    if not selectable(rows[idx]) then
        local found = nil
        for d = 1, n do
            local j = ((idx - 1 + d) % n) + 1
            if selectable(rows[j]) then
                found = j
                break
            end
        end
        idx = found or idx
    end
    frame.sel = idx
    frame.sel_row = rows[idx]
    local max = UI.layout.max_rows
    if frame.first == nil or frame.first < 1 then
        frame.first = 1
    end
    if idx < frame.first then
        frame.first = idx
    elseif idx > frame.first + max - 1 then
        frame.first = idx - max + 1
    end
    frame.first = U.clamp(frame.first, 1, math.max(1, n - max + 1))
end

local function move(frame: any, rows: { Row }, dir: number)
    local n = #rows
    if n == 0 then
        return
    end
    local idx = frame.sel or 1
    for _ = 1, n do
        idx += dir
        if idx < 1 then
            idx = n
        elseif idx > n then
            idx = 1
        end
        if selectable(rows[idx]) then
            break
        end
    end
    frame.sel = idx
    frame.sel_row = rows[idx]
    state.confirm_row = nil
end

local function call_page(page: Page, what: string, ...: any)
    local fn = page.opts and page.opts[what]
    if type(fn) == "function" then
        guarded("page|" .. page.id .. "|" .. what, "page '" .. page.id .. "' " .. what, fn, ...)
    end
end

-- Opens a page on top of the current one (the menu opens if it was closed).
-- `param` reaches the page's on_open(page, param) and L.page_param(id).
function L.open_page(id: string, param: any?): boolean
    local p = pages[id]
    if p == nil then
        L.menu_notice("Page not found: " .. tostring(id))
        return false
    end
    if not state.open then
        L.open()
    end
    table.insert(state.stack, { page = id, sel = 1, first = 1, sel_row = nil, param = param })
    call_page(p, "on_open", p, param)
    return true
end

-- Puts the cursor of the page on top on `row` (Search results open a page on the row they found).
-- Returns false when the row is not a visible row of that page.
function L.select_row(row: Row): boolean
    local f = top()
    if f == nil or row == nil or row.page == nil or row.page.id ~= f.page then
        return false
    end
    local rows = visible_rows(row.page)
    local i = table.find(rows, row)
    if i == nil or not selectable(row) then
        return false
    end
    f.sel = i
    f.sel_row = row
    clamp_selection(f, rows)
    return true
end

-- The param the top-most open frame of page `id` was opened with (nil if none).
function L.page_param(id: string): any
    for i = #state.stack, 1, -1 do
        local f = state.stack[i]
        if f.page == id then
            return f.param
        end
    end
    return nil
end

-- The id of the page on top (nil when the stack is empty).
function L.current_page(): string?
    local f = state.stack[#state.stack]
    return if f ~= nil then f.page else nil
end

-- What the menu pressed this tick (for a page's on_tick): "up", "down", "left",
-- "right", "accept", "back", "alt" (Square / Space), "lb", "rb" (L1 / R1 / Q, E).
function L.pressed(action: string): boolean
    return state.open and I.pressed(action)
end

function L.back()
    local f = top()
    if f == nil then
        L.close()
        return
    end
    local p = pages[f.page]
    if #state.stack <= 1 then
        L.close()
        return
    end
    table.remove(state.stack)
    state.confirm_row = nil
    state.textbox = nil
    if p ~= nil then
        call_page(p, "on_close", p)
    end
end

function L.open()
    if state.open then
        return
    end
    state.open = true
    if #state.stack == 0 then
        table.insert(state.stack, { page = L.MAIN, sel = 1, first = 1, sel_row = nil })
    end
    local f = top()
    local p = f and pages[f.page]
    if p ~= nil then
        call_page(p, "on_open", p, f.param)
    end
    I.poll(0, false)
    I.settle()
end

function L.close()
    if not state.open then
        return
    end
    state.open = false
    state.textbox = nil
    state.confirm_row = nil
    state.blocking = true
    local f = top()
    local p = f and pages[f.page]
    if p ~= nil then
        call_page(p, "on_close", p)
    end
end

----------------------------------------------------------------------------- pressing rows

local function run_action(row: Row, fn: any, ...: any)
    if type(fn) ~= "function" then
        return
    end
    if row.opts.instant == true then
        local ok, err = pcall(fn, ...)
        if not ok then
            fail_once("act|" .. row.uid .. "|" .. tostring(err), row_label(row) .. " failed: " .. U.err_text(err))
            L.notify(row_label(row) .. " failed (see vise.log)", { log = false })
        end
        return
    end
    if not L.run(row_label(row), fn, ...) then
        L.menu_notice("Busy: " .. row_label(row) .. " is still running")
    end
end

local function confirm_ok(row: Row): boolean
    local c = row.opts.confirm
    if not c then
        return true
    end
    if state.confirm_row == row and state.time <= state.confirm_until then
        state.confirm_row = nil
        return true
    end
    state.confirm_row = row
    state.confirm_until = state.time + 3
    L.menu_notice(if type(c) == "string" then c else "Press again within 3 s to confirm", 3)
    return false
end

local function press(row: Row)
    if not row_enabled(row) then
        L.menu_notice(row.opts.disabled_text or "Not available right now")
        return
    end
    local o = row.opts
    local k = row.kind
    if k == "toggle" then
        L.set(row, not row.value)
    elseif k == "submenu" then
        if o.target ~= nil then
            L.open_page(o.target, o.param)
        end
    elseif k == "action" then
        if confirm_ok(row) then
            run_action(row, o.on_select, row)
        end
    elseif k == "slider" then
        if type(o.on_select) == "function" and confirm_ok(row) then
            run_action(row, o.on_select, row.value, row)
        end
    elseif k == "list" then
        if type(o.on_select) == "function" and confirm_ok(row) then
            local items = list_items(row)
            run_action(row, o.on_select, row.value, items[row.value], row)
        end
    elseif k == "input" then
        state.textbox = { row = row, text = tostring(row.value or "") }
        I.settle()
        I.settle_typing()
    elseif k == "info" then
        if type(o.on_select) == "function" then
            run_action(row, o.on_select, row)
        end
    end
end

local function step_row(row: Row, dir: number)
    if not row_enabled(row) then
        return
    end
    if row.kind == "slider" then
        local step = row.step > 0 and row.step or 1
        local fast = row.opts.fast_step
        if fast ~= nil and I.held_for(if dir > 0 then "right" else "left") > 1.0 then
            -- held for more than a second: bigger steps
            step = fast
        end
        local v = row.value + dir * step
        if row.opts.wrap == true then
            if v > row.max + 1e-9 then
                v = row.min
            elseif v < row.min - 1e-9 then
                v = row.max
            end
        end
        L.set(row, v)
    elseif row.kind == "list" then
        local n = #list_items(row)
        if n == 0 then
            return
        end
        local v = row.value + dir
        if row.opts.wrap ~= false then
            if v > n then
                v = 1
            elseif v < 1 then
                v = n
            end
        end
        L.set(row, U.clamp(v, 1, n))
    elseif row.kind == "toggle" and row.opts.lr_toggles == true then
        L.set(row, dir > 0)
    end
end

----------------------------------------------------------------------------- text box

local function textbox_submit()
    local tb = state.textbox
    if tb == nil then
        return
    end
    state.textbox = nil
    local row = tb.row
    row.value = tb.text
    I.settle()
    I.settle_typing()
    if type(row.opts.on_submit) == "function" then
        run_action(row, row.opts.on_submit, tb.text, row)
    end
end

local function textbox_tick(dt: number)
    local tb = state.textbox
    local row = tb.row
    local typed, kb_back, kb_enter = I.read_typing()
    if #typed > 0 then
        tb.text = string.sub(tb.text .. typed, 1, row.max_len)
    end
    if kb_back then
        if #tb.text == 0 then
            state.textbox = nil
            I.settle()
            return
        end
        tb.text = string.sub(tb.text, 1, #tb.text - 1)
    end
    if kb_enter then
        textbox_submit()
        return
    end
    if I.keyboard_busy() then
        return
    end
    -- controller editing: Up/Down change the last letter, Right adds one, Left removes,
    -- Cross accepts, Circle removes (cancels when empty)
    if I.pressed_pad("accept") then
        textbox_submit()
        return
    end
    if I.pressed_pad("back") then
        if #tb.text == 0 then
            state.textbox = nil
            I.settle()
            return
        end
        tb.text = string.sub(tb.text, 1, #tb.text - 1)
    end
    local function cycle(dir: number)
        if #tb.text == 0 then
            tb.text = "a"
            return
        end
        local last = string.sub(tb.text, -1)
        local i = string.find(PAD_CHARS, last, 1, true) or 1
        i += dir
        if i < 1 then
            i = #PAD_CHARS
        elseif i > #PAD_CHARS then
            i = 1
        end
        tb.text = string.sub(tb.text, 1, #tb.text - 1) .. string.sub(PAD_CHARS, i, i)
    end
    if I.pressed_pad("up") then
        cycle(1)
    elseif I.pressed_pad("down") then
        cycle(-1)
    elseif I.pressed_pad("right") then
        if #tb.text < row.max_len then
            tb.text ..= (if #tb.text == 0 then "a" else string.sub(tb.text, -1))
        end
    elseif I.pressed_pad("left") then
        tb.text = string.sub(tb.text, 1, math.max(0, #tb.text - 1))
    end
end

----------------------------------------------------------------------------- the view (for ui.luau)

local function fmt_number(row: Row, v: number): string
    local f = row.opts.fmt
    if type(f) == "function" then
        local ok, s = pcall(f, v, row)
        return if ok then tostring(s) else tostring(v)
    end
    local text
    if type(f) == "string" then
        local ok, s = pcall(string.format, f, v)
        text = if ok then s else tostring(v)
    else
        local step = row.step or 1
        if step >= 1 and math.floor(v) == v then
            text = string.format("%d", v)
        elseif step >= 0.1 then
            text = string.format("%.1f", v)
        else
            text = string.format("%.2f", v)
        end
    end
    if row.opts.unit ~= nil then
        text ..= tostring(row.opts.unit)
    end
    return text
end

local function value_text(row: Row): string?
    local o = row.opts
    if type(o.value_text) == "function" then
        local ok, s = pcall(o.value_text, row)
        if ok and s ~= nil then
            return tostring(s)
        end
        return nil
    end
    local k = row.kind
    if k == "slider" then
        if o.zero_text ~= nil and row.value == 0 then
            return tr(tostring(o.zero_text))
        end
        return fmt_number(row, row.value)
    elseif k == "list" then
        local items = list_items(row)
        local item = items[row.value]
        if item == nil then
            return if #items == 0 then tr("(none)") else "?"
        end
        local label = tr(item_label(item))
        if o.counter ~= false and #items > 1 then
            return string.format("%d/%d  %s", row.value, #items, label)
        end
        return label
    elseif k == "input" then
        local v = tostring(row.value or "")
        return if #v > 0 then v else (o.placeholder or "")
    elseif k == "info" then
        if o.value ~= nil then
            return tostring(o.value)
        end
    end
    return nil
end

local function help_text(row: Row?): string?
    if row == nil then
        return nil
    end
    local h = row.opts.help
    if type(h) == "function" then
        local ok, s = pcall(h, row)
        return if ok and s ~= nil then tostring(s) else nil
    end
    if h ~= nil then
        return tr(tostring(h))
    end
    return nil
end

local function build_view()
    if not state.open then
        view.open = false
        view.textbox = nil
        return
    end
    local f = top()
    local page = f and pages[f.page]
    if page == nil then
        view.open = false
        return
    end
    local rows = visible_rows(page)
    clamp_selection(f, rows)
    local out = {}
    local max = UI.layout.max_rows
    local last = math.min(#rows, f.first + max - 1)
    for i = f.first, last do
        local r = rows[i]
        local vr = {
            kind = r.kind,
            label = tr(row_label(r)),
            value = value_text(r),
            on = r.kind == "toggle" and r.value == true,
            selected = i == f.sel,
            disabled = not row_enabled(r),
            arrows = r.kind == "slider" or r.kind == "list",
            icon = if type(r.opts.icon) == "string" then r.opts.icon else L.icon_glyph(r.opts.icon_hash),
            icon_img = if type(r.opts.icon) == "string" then nil else icon_picture(r.opts.icon_hash),
            icon_dot = type(r.opts.icon) ~= "string" and r.opts.icon_hash ~= nil and r.opts.icon_hash ~= 0 and r.opts.icon_hash ~= "",
            frac = nil :: number?,
            list_i = nil :: number?,
            list_n = nil :: number?,
            list_label = nil :: string?,
        }
        -- drawing data for the v0.7 controls (slider bar, "Game  1 / 11  <  >")
        if r.kind == "slider" and type(r.value) == "number" and type(r.min) == "number" and type(r.max) == "number" and r.max > r.min then
            vr.frac = math.clamp((r.value - r.min) / (r.max - r.min), 0, 1)
        elseif r.kind == "list" and type(r.opts.value_text) ~= "function" and r.opts.counter ~= false then
            local items = list_items(r)
            local item = items[r.value]
            if item ~= nil and #items > 1 then
                vr.list_i = r.value
                vr.list_n = #items
                vr.list_label = tr(item_label(item))
            end
        end
        table.insert(out, vr)
    end
    -- second header "n/N": selected selectable row / selectable rows (separators excluded)
    local sel_pos, sel_count = 0, 0
    for i, r in ipairs(rows) do
        if selectable(r) then
            sel_count += 1
            if i == f.sel then
                sel_pos = sel_count
            end
        end
    end
    view.sel_pos = sel_pos
    view.sel_count = sel_count
    view.open = true
    view.title = L.TITLE
    view.page_title = tr(page.title)
    view.banner = state.banner
    view.rows = out
    view.first = f.first
    view.count = #rows
    view.pos = if #rows > 0 then f.sel else 0
    local notice = if state.notice ~= nil and state.time <= state.notice_until then state.notice else nil
    view.help = notice or help_text(f.sel_row)
    view.hint = I.name("accept") .. " select   " .. I.name("back") .. " back"
    if state.textbox ~= nil then
        local tb = state.textbox
        local hint = if I.device == "keyboard"
            then "Type, Backspace deletes (empty: cancel), Enter accepts"
            else "Up/Down letter, Right add, Left delete, Cross OK, Circle delete/cancel"
        view.textbox = { label = row_label(tb.row), text = tb.text, hint = hint }
    else
        view.textbox = nil
    end
end

----------------------------------------------------------------------------- config glue

local function apply_config_value(row: Row, v: any)
    L.set(row, v, "config")
end

function L.save_settings(): boolean
    local ok = C.save()
    L.notify(if ok then "Settings saved" else "Saved settings: write error (see vise.log)")
    return ok
end

function L.load_settings(): number
    local n = C.load(apply_config_value)
    L.notify("Saved settings loaded (" .. tostring(n) .. ")")
    return n
end

function L.delete_settings(): boolean
    local ok = C.delete()
    L.notify(if ok then "Saved settings deleted" else "Saved settings: write error (see vise.log)")
    return ok
end

local function startup_config()
    state.startup_checked = true
    local los = C.row(C.LOAD_ON_START)
    if state.restore ~= nil then
        return -- a hot reload: the previous version already handled the start
    end
    if C.guard_present() then
        if los ~= nil then
            los.value = false
        end
        C.write_key(C.LOAD_ON_START)
        C.guard_end()
        C.status = "not loaded (closed right after loading)"
        U.log("config: crash guard found: the game closed within 60 s of the last automatic load; Load on start is now off")
        L.notify("Saved settings not loaded: the game closed last time right after loading them", { seconds = 8 })
        return
    end
    if C.stored_load_on_start() then
        if los ~= nil then
            los.value = true
        end
        state.autoload_at = math.max(C.APPLY_DELAY, state.time + 1)
        C.status = "pending"
        U.log("config: Load on start is on: applying in ~" .. tostring(math.floor(state.autoload_at - state.time + 0.5)) .. " s")
    end
end

local function config_tick(dt: number)
    if not state.startup_checked then
        startup_config()
    end
    -- Load on start: ~10 s after the start, once the player's ped exists
    if state.autoload_at ~= nil and state.time >= state.autoload_at and U.ped() ~= nil then
        state.autoload_at = nil
        if C.guard_begin() then
            state.guard_left = C.GUARD_WINDOW
        end
        local n = C.load(apply_config_value)
        L.notify("Saved settings applied (" .. tostring(n) .. ")")
    end
    if state.guard_left ~= nil then
        state.guard_left -= dt
        if state.guard_left <= 0 then
            state.guard_left = nil
            C.guard_end()
        end
    end
end

----------------------------------------------------------------------------- core pages

-- Adds the saved-settings rows (docs/SPEC.md "Save & load", CONFIG.md) to `page`:
-- header "Options (config.json)", Save settings, Load saved settings, Delete saved
-- settings, Load on start (key loadOnStart), Saved settings (status). Call it once,
-- from the misc_settings section's Save & load page (id L.SAVELOAD). If no section
-- calls it, the core builds that page itself when the sections are loaded.
function L.add_config_rows(page: Page): boolean
    if state.config_rows then
        U.log("add_config_rows: already added (only one page can hold them)")
        return false
    end
    state.config_rows = true
    page:separator("Options (config.json)")
    page:action({
        label = "Save settings",
        instant = true,
        help = "Writes every listed row's current value now.",
        on_select = function()
            L.save_settings()
        end,
    })
    page:action({
        label = "Load saved settings",
        instant = true,
        help = "Applies the saved settings now.",
        on_select = function()
            L.load_settings()
        end,
    })
    page:action({
        label = "Delete saved settings",
        instant = true,
        confirm = "Press again within 3 s to delete the saved settings",
        help = "Writes {} (and Load on start goes off).",
        on_select = function()
            L.delete_settings()
        end,
    })
    local los = page:toggle({
        label = "Load on start",
        key = C.LOAD_ON_START,
        default = false,
        help = "Off by default. On: the saved settings are applied ~10 s after the menu starts.",
    })
    los.value = C.stored_load_on_start() -- show the stored value at once (no side effects)
    page:info({
        label = "Saved settings",
        value_text = function()
            return C.status
        end,
        help = "What happened last. File: scripts\\.data\\leonida_menu.json",
    })
    return true
end

local function build_core_pages()
    local main = L.page(L.MAIN, "Main Menu")
    local _ = main

    local about = L.page(L.ABOUT, "About")
    about:info({ label = "Leonida Menu", value = "v0.7 PC (" .. L.VERSION .. ")" })
    about:info({ label = "Game", value = "GTA VI 1.0.2.1 on VODKA + VISE" })
    about:info({
        label = "Open / close",
        value_text = function()
            return I.open_pad_text() .. " / " .. I.OPEN_KEY
        end,
    })
    about:info({
        label = "Sections",
        value_text = function()
            local ok = 0
            for _, s in ipairs(sections) do
                if s.ok then
                    ok += 1
                end
            end
            return string.format("%d/%d loaded", ok, #section_queue)
        end,
        help = "Sections that failed or are missing show a placeholder page; vise.log says why.",
    })
    about:submenu("Engine test", "core.test", { help = "Rows of every type, to check the menu itself." })
    about:info({ label = "Credits", value = "AlexZero, goodfeelings (LeonidaVI)", help = "Leonida Menu v0.7 for PS5. PC rebuild on VISE (letilav0) natives." })

    local test = L.page("core.test", "Engine test")
    test:separator("Rows")
    test:toggle({
        label = "Demo toggle",
        help = "on_enable / on_disable / on_tick: counts seconds while on.",
        on_enable = function(row: Row)
            row.secs = 0
            L.notify("Demo toggle on")
        end,
        on_disable = function(row: Row)
            L.notify(string.format("Demo toggle off after %.1f s", row.secs or 0))
        end,
        on_tick = function(dt: number, row: Row)
            row.secs = (row.secs or 0) + dt
        end,
        value_text = function(row: Row)
            if row.value then
                return string.format("%.0f s", row.secs or 0)
            end
            return ""
        end,
    })
    test:slider({ label = "Demo slider", min = 0, max = 100, step = 5, default = 50, unit = " %", fast_step = 10 })
    test:slider({ label = "Demo float", min = 0, max = 2, step = 0.1, default = 1 })
    test:list({ label = "Demo list", items = { "Leonida", "Vice City", "Sunset", "Crimson" }, default = 1 })
    test:input({
        label = "Type a text",
        max = 24,
        on_submit = function(text: string)
            L.notify("You typed: " .. text)
        end,
    })
    test:action({
        label = "Show a notification",
        on_select = function()
            L.notify("Hello from Leonida")
        end,
    })
    test:action({
        label = "Job with a wait (2 s)",
        help = "Runs on a job worker: L.wait(2000), then a toast. The menu stays usable.",
        on_select = function()
            L.notify("Waiting 2 s...")
            L.wait(2000)
            L.notify("Done waiting")
        end,
    })
    test:action({
        label = "Press twice",
        confirm = true,
        on_select = function()
            L.notify("Confirmed")
        end,
    })
    test:action({
        label = "Player position",
        on_select = function()
            local x, y, z = L.coords()
            if x == nil then
                L.notify("No player ped right now")
            else
                L.notify(string.format("%.1f, %.1f, %.1f", x, y, z))
            end
        end,
    })
    test:info({
        label = "Device",
        value_text = function()
            return I.device
        end,
    })
end

----------------------------------------------------------------------------- sections

local function placeholder(spec: any, why: string)
    for i, e in ipairs(spec.entries or {}) do
        local id = "placeholder." .. spec.name .. "." .. tostring(i)
        local p = L.page(id, e.title)
        p:info({ label = why, help = "File: scripts\\lib\\leonida\\sections\\" .. spec.name .. ".luau. vise.log has the reason." })
        p:info({ label = "Section", value = spec.name })
        if e.saveload then
            p:submenu("Save & load", L.SAVELOAD)
        end
        L.main_entry(e.title, id, e.order)
    end
end

local function load_section(spec: any)
    local rec = { name = spec.name, ok = false, rows = {}, main_rows = {}, mod = nil }
    table.insert(sections, rec)
    -- Section files may be absent (placeholder then), so the name is not a literal.
    local ok, mod = pcall(require, spec.module) -- vise-validate: ignore
    if not ok then
        local msg = tostring(mod)
        if string.find(msg, "missing module", 1, true) or string.find(msg, "could not open", 1, true) then
            U.log("section " .. spec.name .. ": not installed (lib/" .. spec.module .. ".luau): placeholder page")
            placeholder(spec, "Not installed")
        else
            U.log("section " .. spec.name .. ": failed to load: " .. U.err_text(msg))
            placeholder(spec, "Failed to load")
        end
        return
    end
    local init = nil
    if type(mod) == "table" then
        init = mod.init
    elseif type(mod) == "function" then
        init = mod
    end
    if type(init) ~= "function" then
        U.log("section " .. spec.name .. ": the module has no init(L): placeholder page")
        placeholder(spec, "Not a Leonida section")
        return
    end
    current_section = rec
    local prev = U.context
    U.context = "init"
    local ok2, err = pcall(init, L)
    U.context = prev
    current_section = nil
    if not ok2 then
        U.log("section " .. spec.name .. ": init failed: " .. U.err_text(err))
        -- take its Main Menu rows and toggles back out, show a placeholder instead
        local main = pages[L.MAIN]
        for _, r in ipairs(rec.main_rows) do
            local i = table.find(main.rows, r)
            if i ~= nil then
                table.remove(main.rows, i)
            end
        end
        for _, r in ipairs(rec.rows) do
            drop_row(r)
        end
        compact_rows()
        placeholder(spec, "Failed to start")
        return
    end
    rec.ok = true
    rec.mod = mod
    if #rec.main_rows == 0 then
        U.log("section " .. spec.name .. ": loaded but added no Main Menu row (use L.main_entry)")
    else
        U.log("section " .. spec.name .. ": loaded (" .. tostring(#rec.rows) .. " rows)")
    end
end

local sec_slow_next: { [string]: number } = {}
local function section_tick(dt: number)
    for _, rec in ipairs(sections) do
        if rec.ok and not rec.tick_dead and type(rec.mod) == "table" and type(rec.mod.on_tick) == "function" then
            local t0 = U.now_ms()
            local ok, err = pcall(rec.mod.on_tick, dt)
            if t0 >= 0 then
                local ms = U.now_ms() - t0
                if ms > 30 and state.time >= (sec_slow_next[rec.name] or 0) then
                    sec_slow_next[rec.name] = state.time + 10
                    U.log(string.format("slow section tick: %s %.1f ms", rec.name, ms))
                end
            end
            if not ok then
                rec.tick_dead = true
                fail_once("sec|" .. rec.name, "section " .. rec.name .. ": on_tick failed and stopped: " .. U.err_text(err))
            end
        end
    end
end

----------------------------------------------------------------------------- hot reload

-- A page param that can be handed to the next version (plain numbers, strings, booleans and
-- small tables of them; handles are strings). Anything else (a function, a row) gives nil.
local function plain_param(v: any, depth: number): (boolean, any)
    local t = type(v)
    if v == nil or t == "number" or t == "string" or t == "boolean" then
        return true, v
    end
    if t ~= "table" or depth > 3 then
        return false, nil
    end
    local out = {}
    local n = 0
    for k, x in pairs(v) do
        n += 1
        if n > 64 or (type(k) ~= "string" and type(k) ~= "number") then
            return false, nil
        end
        local ok, c = plain_param(x, depth + 1)
        if not ok then
            return false, nil
        end
        out[k] = c
    end
    return true, out
end

-- What a saved edit of the script hands to the next version (vise.hot.keep).
function L.hot_state(): any
    local values = {}
    compact_rows()
    for _, r in ipairs(all_rows) do
        if (r.kind == "toggle" or r.kind == "slider" or r.kind == "list" or r.kind == "input") and r.value ~= r.default then
            values[r.uid] = r.value
        end
    end
    local stack = {}
    for _, f in ipairs(state.stack) do
        local okp, param = plain_param(f.param, 0)
        table.insert(stack, { page = f.page, sel = f.sel, param = param, param_ok = okp })
    end
    local tracked = {}
    for _, t in ipairs(U.tracked) do
        table.insert(tracked, { handle = t.handle, tag = t.tag, delete_on_unload = t.delete_on_unload })
    end
    return {
        v = 1,
        values = values,
        open = state.open,
        stack = stack,
        tracked = tracked,
        guard_left = state.guard_left,
        autoload_at = state.autoload_at,
        time = state.time,
        status = C.status,
    }
end

local function restore_hot(h: any)
    for _, f in ipairs(h.stack or {}) do
        local p = pages[f.page]
        -- a page whose param could not be carried over (a function) is left out with what is above it
        if p == nil or f.param_ok == false then
            break
        end
        table.insert(state.stack, { page = f.page, sel = f.sel or 1, first = 1, sel_row = nil, param = f.param })
        -- dynamic pages build their rows in on_open: run it again, as when the page was pushed
        call_page(p, "on_open", p, f.param)
    end
    local n = 0
    local by_uid: { [string]: Row } = {}
    compact_rows()
    for _, r in ipairs(all_rows) do
        by_uid[r.uid] = r
    end
    for uid, v in pairs(h.values or {}) do
        local r = by_uid[uid]
        if r ~= nil then
            if L.set(r, v, "hot") then
                n += 1
            end
        end
    end
    if h.open == true and #state.stack > 0 then
        state.open = true
        I.poll(0, false)
        I.settle()
    end
    U.log("reloaded: " .. tostring(n) .. " row value(s) carried over")
end

----------------------------------------------------------------------------- start / ticks / hud / unload

-- Called once by leonida_menu.luau at top level (no natives here).
-- opts: { sections = { { name, module, entries = { { title, order, saveload? } } } }, hot = vise.hot.take() }
function L.start(opts: any)
    build_core_pages()
    section_queue = opts.sections or {}
    section_i = 0
    if type(opts.hot) == "table" and opts.hot.v == 1 then
        local h = opts.hot
        state.restore = h
        state.time = tonumber(h.time) or 0
        state.guard_left = h.guard_left
        state.autoload_at = h.autoload_at
        if type(h.status) == "string" then
            C.status = h.status
        end
        for _, t in ipairs(h.tracked or {}) do
            if type(t) == "table" and type(t.handle) == "string" then
                table.insert(U.tracked, { handle = t.handle, tag = tostring(t.tag or "misc"), delete_on_unload = t.delete_on_unload == true })
            end
        end
    end
    U.log("Leonida Menu " .. L.VERSION .. " starting; open with " .. I.OPEN_KEY .. " or " .. I.open_pad_text())
end

local function finish_sections()
    state.sections_done = true
    if not state.config_rows then
        -- misc_settings did not add them: a Save & load page of our own
        local sl = L.page(L.SAVELOAD, "Save & load")
        L.add_config_rows(sl)
        if pages["settings"] == nil and #sl.rows > 0 then
            U.log("Save & load rows are on page '" .. L.SAVELOAD .. "' (Settings Menu placeholder links to it)")
        end
    end
    -- v0.7's Main Menu has exactly 17 rows, so the PC-only About page hangs off the end of the Debug
    -- Menu (or the Main Menu when the Debug Menu is missing).
    local dbg = pages["debug"]
    if dbg ~= nil then
        dbg:separator("PC")
        dbg:submenu("About (PC)", L.ABOUT, { help = "Version, sections loaded, open combo, engine test." })
    else
        L.main_entry("About", L.ABOUT, L.ORDER.about)
    end
    if state.restore ~= nil then
        local ok, err = pcall(restore_hot, state.restore)
        if not ok then
            U.log("reload: carrying values over failed: " .. U.err_text(err))
        end
    end
    local okn = 0
    for _, s in ipairs(sections) do
        if s.ok then
            okn += 1
        end
    end
    compact_rows()
    U.log(string.format("ready: %d/%d sections, %d rows", okn, #section_queue, #all_rows))
    if state.restore == nil then
        -- the saved open combo (Settings > Open menu) is applied while misc_settings loads, so the
        -- notice names the buttons really in use
        L.notify("Leonida Menu v0.7 loaded. Press " .. I.open_pad_text() .. " to open (" .. I.OPEN_KEY .. " on the keyboard)", { seconds = 8 })
    end
end

local function menu_input(dt: number, natives: boolean)
    -- open / close
    if I.combo() then
        if state.open then
            L.close()
        else
            L.open()
        end
        U.log("combo: menu " .. (if state.open then "opened" else "closed") .. " (" .. I.device .. ")")
        return
    end
    if not state.open then
        if state.blocking then
            I.poll(dt, natives)
            if natives then
                I.block_game()
            end
            if not I.any_held() and not I.combo_held() then
                state.blocking = false
            end
        end
        return
    end
    I.poll(dt, natives)
    if natives then
        I.block_game()
    end
    if I.combo_mod_held() then
        return -- R3 (the combo's modifier) is down: its D-pad press is for open/close only
    end
    if state.textbox ~= nil then
        textbox_tick(dt)
        return
    end
    local f = top()
    local page = f and pages[f.page]
    if page == nil then
        L.close()
        return
    end
    local rows = visible_rows(page)
    clamp_selection(f, rows)
    if I.pressed("up") then
        move(f, rows, -1)
    elseif I.pressed("down") then
        move(f, rows, 1)
    end
    local row = f.sel_row
    if row ~= nil then
        if I.pressed("left") then
            step_row(row, -1)
        elseif I.pressed("right") then
            step_row(row, 1)
        end
        if I.pressed("accept") then
            press(row)
            return
        end
        if I.pressed("alt") then
            local fn = row.opts.on_alt or alt_handler
            if type(fn) == "function" then
                guarded("alt|" .. row.uid, row_label(row) .. ": Square", fn, row)
            end
        end
    end
    if I.pressed("back") then
        -- Settings > "Circle closes the menu": the controller's back button closes the whole
        -- menu from any page (Backspace on the keyboard still goes back one page)
        if L.back_closes == true and I.pressed_pad("back") then
            L.close()
        else
            L.back()
        end
    end
end

-- Self-timing (vise.perf.now_ms): a main tick or HUD frame over the limit writes one line to
-- vise.log naming the slow part, at most once per 10 s of game time each, so a "perf hitch" in
-- vise.log can be traced to the menu part (or shown not to be the menu). No cost beyond a few
-- clock reads per tick.
local SLOW_TICK_MS = 20
local SLOW_DRAW_MS = 8
local slow = {
    tick_next = 0,
    draw_next = 0,
    worst_ms = 0,
    worst = nil :: any, -- the slowest feature tick of this tick (a row, or a name)
}

local function slow_name(w: any): string
    if type(w) == "table" and w.uid ~= nil then
        return "row '" .. row_label(w) .. "'"
    end
    return tostring(w)
end

-- Ends the timing of one feature tick started at t0 and remembers the slowest of this tick.
local function timed(what: any, t0: number)
    if t0 < 0 then
        return
    end
    local ms = U.now_ms() - t0
    if ms > slow.worst_ms then
        slow.worst_ms = ms
        slow.worst = what
    end
end

local function main_tick_body(dt_in: number)
    U.context = "main"
    local t_start = U.now_ms()
    slow.worst_ms = 0
    slow.worst = nil
    local dt = if U.is_finite(dt_in) then U.clamp(dt_in, 0, 0.25) else 0
    state.dt = dt
    state.time += dt
    U.tick_no += 1
    local natives = U.natives()

    -- 1. sections, one per tick (each load has its own step budget)
    if not state.sections_done then
        section_i += 1
        local spec = section_queue[section_i]
        if spec ~= nil then
            local ok, err = pcall(load_section, spec)
            if not ok then
                U.log("section " .. tostring(spec.name) .. ": loader error: " .. U.err_text(err))
            end
        else
            local ok, err = pcall(finish_sections)
            if not ok then
                U.log("start failed: " .. U.err_text(err))
                state.sections_done = true
            end
        end
    end

    -- 2. player ped change
    if natives then
        local ped = U.ped()
        state.ped_changed = ped ~= nil and ped ~= state.last_ped
        if ped ~= nil then
            state.last_ped = ped
        end
    end

    if not natives then
        state.banner = "NO SCRIPT HOOK"
    elseif not state.sections_done then
        state.banner = "LOADING"
    elseif state.last_ped == nil or U.ped() == nil then
        state.banner = "NO PLAYER"
    else
        state.banner = nil
    end

    -- 3. menu input and actions
    local t_in = U.now_ms()
    local ok_in, err_in = pcall(menu_input, dt, natives)
    if not ok_in then
        fail_once("input|" .. tostring(err_in), "menu input error: " .. U.err_text(err_in))
    end
    local t_feat = U.now_ms()

    if natives and state.sections_done then
        if state.defaults_pending then
            local okd, errd = pcall(enable_defaults)
            if not okd then
                U.log("default-on toggles: " .. U.err_text(errd))
            end
        end
        -- 4. feature ticks (toggles that are on)
        local i = 1
        while i <= #ticking do
            local row = ticking[i]
            local t0 = U.now_ms()
            local ok, err = pcall(row.opts.on_tick, dt, row)
            timed(row, t0)
            if not ok then
                feature_failed(row, "on_tick", err)
            end
            if ticking[i] == row then
                i += 1
            end
        end
        -- 5. always-on hooks and section ticks
        local j = 1
        while j <= #hooks do
            local h = hooks[j]
            if not h.dead then
                local t0 = U.now_ms()
                local ok, err = pcall(h.fn, dt)
                timed(h.name, t0)
                if not ok then
                    h.dead = true
                    fail_once("hook|" .. h.name, "tick '" .. h.name .. "' failed and stopped: " .. U.err_text(err))
                end
            end
            if h.dead then
                table.remove(hooks, j)
            else
                j += 1
            end
        end
        local t_sec = U.now_ms()
        section_tick(dt)
        timed("section ticks", t_sec)
        -- 6. the open page's own tick
        if state.open then
            local f = top()
            local p = f and pages[f.page]
            if p ~= nil and type(p.opts.on_tick) == "function" then
                local t0 = U.now_ms()
                guarded("ptick|" .. p.id, "page '" .. p.id .. "' on_tick", p.opts.on_tick, dt, p)
                timed(p.id, t0)
            end
        end
        -- 7. saved settings: Load on start, crash guard
        local ok_c, err_c = pcall(config_tick, dt)
        if not ok_c then
            fail_once("config|" .. tostring(err_c), "config: " .. U.err_text(err_c))
        end
    end

    -- 8. toasts and the view for the HUD
    for k = #toasts, 1, -1 do
        local t = toasts[k]
        t.t -= dt
        t.alpha = U.clamp(t.t / 0.4, 0, 1)
        if t.t <= 0 then
            table.remove(toasts, k)
        end
    end
    local t_view = U.now_ms()
    local ok_v, err_v = pcall(build_view)
    if not ok_v then
        fail_once("view|" .. tostring(err_v), "view error: " .. U.err_text(err_v))
        view.open = false
    end
    compact_rows()
    U.context = "idle"
    if t_start >= 0 then
        local t_end = U.now_ms()
        local total = t_end - t_start
        if total > SLOW_TICK_MS and state.time >= slow.tick_next then
            slow.tick_next = state.time + 10
            local f = top()
            U.log(string.format(
                "slow tick %.1f ms: load %.1f, input %.1f, features %.1f (slowest %s %.1f), view %.1f; page %s",
                total,
                t_in - t_start,
                t_feat - t_in,
                t_view - t_feat,
                slow_name(slow.worst),
                slow.worst_ms,
                t_end - t_view,
                if state.open and f ~= nil then tostring(f.page) else "(closed)"
            ))
        end
    end
end

-- The menu's tick (leonida_menu.luau registers it first). Never raises: VISE retires a
-- tick handler that errors, which would stop the whole menu.
function L.main_tick(dt_in: number)
    local ok, err = pcall(main_tick_body, dt_in)
    if not ok then
        U.context = "idle"
        fail_once("main|" .. tostring(err), "main tick error: " .. U.err_text(err))
    end
end

-- The HUD callback (render thread, no natives).
function L.hud()
    local prev = U.context
    U.context = "ui"
    local t0 = U.now_ms()
    local ok, err = pcall(UI.draw, view, toasts)
    if t0 >= 0 then
        local ms = U.now_ms() - t0
        if ms > SLOW_DRAW_MS and state.time >= slow.draw_next then
            slow.draw_next = state.time + 10
            U.log(string.format("slow draw %.1f ms (%s)", ms, UI.last_slow or "menu + section overlays"))
        end
    end
    U.context = prev
    if not ok and not state.hud_failed then
        state.hud_failed = true
        U.log("draw error (logged once): " .. U.err_text(err))
    end
end

-- vise.on_unload: switch features off ("reload" / "removed"), hand spawned entities
-- back ("removed"), nothing at "shutdown" (no natives then).
local function unload_body(reason: string)
    U.context = "main"
    compact_rows()
    for _, row in ipairs(all_rows) do
        if not row._gone and row.kind == "toggle" and row.value == true and not row.pending_on then
            local ok, err = pcall(row.opts.on_disable or function() end, row)
            if not ok then
                U.log(row_label(row) .. ": on_disable at unload failed: " .. U.err_text(err))
            end
        end
    end
    for _, rec in ipairs(sections) do
        if rec.ok and type(rec.mod) == "table" and type(rec.mod.on_unload) == "function" then
            local ok, err = pcall(rec.mod.on_unload, reason)
            if not ok then
                U.log("section " .. rec.name .. ": on_unload failed: " .. U.err_text(err))
            end
        end
    end
    if reason == "removed" then
        for _, t in ipairs(U.tracked) do
            if t.delete_on_unload then
                U.delete(t.handle)
            else
                U.release(t.handle)
            end
        end
        table.clear(U.tracked)
        if state.guard_left ~= nil then
            C.guard_end()
        end
    end
    U.log("unloaded (" .. tostring(reason) .. ")")
end

function L.unload(reason: string)
    if reason == "shutdown" then
        return
    end
    local ok, err = pcall(unload_body, reason)
    if not ok then
        U.log("unload error: " .. U.err_text(err))
    end
end

return L
