-- Leonida Menu (PC) - section "misc_settings" (v0.7 pages: settings, debug, radio)
--
-- Pages (docs/v07/spec_v07.json ids): debug, dbg_preview, dbg_sub_menu, dbg_textures, dbg_sounds,
-- dbg_blips, dbg_images, dbg_animated, notifications, settings, set_save_load, set_theme, set_gui,
-- set_presets, set_colors, set_color_edit, set_fonts, set_font_list, set_layout, set_hotkeys,
-- set_header_footer, set_picture_list, search_results, radio, radio_controls, radio_stations,
-- radio_station_list, radio_song_list, radio_options, radio_airplay, radio_player, tv.
-- The Misc pages (misc, esp, effects, overlay, game_mods, camera, view_camera, screen_effects,
-- post_effects, post_effect_list, vi_patches, navigation, mission_replay, mission_list) live in
-- misc_v07.luau. The VI2GETHER panel (v2g_settings) is sections/vi2gether.luau.
-- Row-by-row notes (implemented / approximated / PS5 only, natives): docs/sections_v07/settings_debug_radio.md.
--
-- Rules kept here (docs/CORE_API.md section 9): every variable is local; no natives in init or at the
-- top level; natives are written literally and wrapped in pcall; nothing saves the game.
--
-- Sources for native usage (GTA VI 1.0.2.1):
--   VISE::_SHOW/_CLEAR_OBJECTIVE, VISE::_GET_TEXT_LABEL: VISE docs/objective-text.md, luau-cookbook.md.
--   Pause-menu blur post-fx by stack hash: VISE Menu trainer.cpp "Visual FX / PostFX" page.
--   Radio (_GET_PLAYER_RADIO_STATION_HASH, GET_RADIO_STATION_NAME, _CHANGE_ENTITY_RADIO_STATION ...):
--     VISE Menu trainer.cpp "Audio & Radio"; docs/re-deep/explosions-radio-weapons-1.0.2.1.md.
--   Header / footer pictures: vise.ui.draw_image (png / jpg / jpeg / bmp / gif under scripts\).

local PADX = require("leonida/pad") -- controller reads with the helper fallback
local S = {}

local L: any = nil
local UI: any = nil
local IN: any = nil

-- rows other code needs to reach
local R: any = {}

-- runtime state
local st: any = {
    started = false,
    menu_open = false,
    blur_hash = nil,
    scale = 1,
    font_gen = 0,
    fonts = { title = 4, second = 1, options = 1, footer = 1, link = 4 },
    colors = {},
    preset = 1,
    gui = 1,
    look_status = "not saved yet",
    lang_status = "off: English",
    notices = {},
    objective = nil,
    custom = {}, -- custom Square hotkeys { uid, combo, label }
    open_pending = nil,
    edit_elem = nil,
    edit_end = false,
    songs = {},
    songs_dirty = false,
    songs_saved = 0,
    radio = { at = -10, station = 0, name = "Radio is off", song = "-", artist = "-", time = "-" },
    radio_last_track = 0,
    radio_next = 0,
    foot_radio_at = 0,
    foot_radio_station = 0,
    last_station = 0,
    -- Settings > Header & footer: [1] header, [2] footer; pic = "" Game default, "-" None, else a path
    pics = { { pic = "", fit = 1, blur = false }, { pic = "", fit = 1, blur = false } },
    -- Search results
    search = { text = "", from = nil, results = nil, busy = false },
    r3 = { down = false, used = false, at = 0 },
    nav_row = nil,
    nav_search = 0,
}

local function safe(tag: string, fn: any, ...: any)
    local ok, err = pcall(fn, ...)
    if not ok and L ~= nil then
        L.log_once("misc|" .. tag, "misc_settings: " .. tag .. " failed: " .. L.err_text(err))
    end
end

local function pad_down(b: string): boolean
    local ok, d = pcall(PADX.is_down, b)
    return ok and d == true
end

local function pad_pressed(b: string): boolean
    local ok, d = pcall(PADX.just_pressed, b)
    return ok and d == true
end

local function key_pressed(k: string): boolean
    local ok, d = pcall(vise.input.just_pressed, k)
    return ok and d == true
end

local function words(text: string): buffer
    local b = buffer.create(#text + 1)
    buffer.writestring(b, 0, text)
    return b
end

-- The words of a game text label (VISE::_GET_TEXT_LABEL), or nil.
local label_buf = buffer.create(256)
local function game_text(hash: number): string?
    local ok, n = pcall(vise.native.call, "VISE::_GET_TEXT_LABEL", "u32,buf,i32->i32", hash, label_buf, 256)
    if ok and type(n) == "number" and n > 0 and n < 256 then
        return buffer.readstring(label_buf, 0, n)
    end
    return nil
end

local function find_row(page_id: string, label: string): any
    local p = L.get_page(page_id)
    if p == nil then
        return nil
    end
    for _, r in ipairs(p:rows_list()) do
        if r.uid == page_id .. ":" .. label or L.row_label(r) == label then
            return r
        end
    end
    return nil
end

local function find_uid(uid: string): any
    local pid = string.match(uid, "^([^:]+):")
    if pid == nil then
        return nil
    end
    local p = L.get_page(pid)
    if p == nil then
        return nil
    end
    for _, r in ipairs(p:rows_list()) do
        if r.uid == uid then
            return r
        end
    end
    return nil
end

local function row_is_enabled(row: any): boolean
    local e = row.opts.enabled
    if type(e) == "function" then
        local ok, yes = pcall(e, row)
        return ok and yes ~= false
    end
    return e ~= false
end

-- Presses a row the way the menu does (hotkeys): toggles flip, actions run (job unless instant),
-- submenus open, lists step to the next item.
local function press_row(row: any)
    local o = row.opts
    local label = L.row_label(row)
    if not row_is_enabled(row) then
        L.notify(label .. ": " .. (o.disabled_text or "Not available right now"))
        return
    end
    if o.confirm and row.kind ~= "toggle" and row.kind ~= "submenu" then
        -- rows that ask for a second press in the menu (Delete saved settings, Reset theme ...) ask
        -- for it here too: the same hotkey again within 3 s
        local c = st.hk_confirm
        if c == nil or c.row ~= row or L.time() > c.till then
            st.hk_confirm = { row = row, till = L.time() + 3 }
            L.notify(label .. ": " .. (if type(o.confirm) == "string" then o.confirm else "press the hotkey again to confirm"))
            return
        end
        st.hk_confirm = nil
    end
    if row.kind == "toggle" then
        L.set(row, not row.value)
        L.notify(label .. ": " .. (if row.value then "On" else "Off"))
    elseif row.kind == "action" or row.kind == "info" then
        if type(o.on_select) == "function" then
            if o.instant == true then
                local ok, err = pcall(o.on_select, row)
                if not ok then
                    L.log(label .. " (hotkey) failed: " .. L.err_text(err))
                end
            elseif not L.run(label, o.on_select, row) then
                L.notify("Busy: " .. label .. " is still running")
            end
        end
    elseif row.kind == "submenu" then
        if o.target ~= nil then
            L.open_page(o.target, o.param)
        end
    elseif row.kind == "list" then
        local n = row.count()
        if n > 0 then
            L.set(row, (row.value % n) + 1)
            if type(o.on_select) == "function" then
                L.run(label, o.on_select, row.value, L.list_item(row), row)
            end
        end
    elseif row.kind == "slider" then
        if type(o.on_select) == "function" then
            L.run(label, o.on_select, row.value, row)
        end
    end
end

---------------------------------------------------------------------------------------------- data

-- Hotkey combos (Settings > Hotkeys), R3 held + button; the last one is Off.
local COMBOS = {
    { "R3 + Up", "DPAD_UP" },
    { "R3 + Down", "DPAD_DOWN" },
    { "R3 + Left", "DPAD_LEFT" },
    { "R3 + Right", "DPAD_RIGHT" },
    { "R3 + Square", "X" },
    { "R3 + Triangle", "Y" },
    { "R3 + Circle", "B" },
    { "R3 + Cross", "A" },
    { "R3 + L1", "LB" },
    { "R3 + R1", "RB" },
    { "Off", nil },
}
local COMBO_OFF = #COMBOS
local function combo_items(): { string }
    local t = {}
    for _, c in ipairs(COMBOS) do
        table.insert(t, c[1])
    end
    return t
end

-- Fixed hotkeys: the row each one presses (page id, label as in docs/v07/spec_v07.json).
local HOTKEYS = {
    { label = "First person", default = 6, page = "self", target = "First person (on foot)" },
    { label = "Vehicle boost", default = 1, page = "veh_driving", target = "Boost now" },
    { label = "No clip", default = 3, page = "self_movement", target = "No clip (L1/R1 down/up, L3 fast)" },
    { label = "God mode", default = 2, page = "self", target = "God mode" },
    { label = "Teleport to waypoint", default = 5, page = "teleport", target = "Teleport to waypoint" },
}

-- Settings > Open menu
local OPEN_LEFT = {
    { "D-pad Right", "DPAD_RIGHT" },
    { "D-pad Left", "DPAD_LEFT" },
    { "D-pad Up", "DPAD_UP" },
    { "D-pad Down", "DPAD_DOWN" },
    { "L1", "LB" },
    { "L2", "LT" },
}
local OPEN_RIGHT = {
    { "R3", "RS" },
    { "R1", "RB" },
    { "R2", "RT" },
    { "Square", "X" },
}

-- Theme elements (docs/SPEC.md "Colors", the v0.7 names); keys = the UI.theme fields the PC
-- menu draws with (ui.luau). grad = a start / end pair; its direction goes to UI.grad_dir.
local ELEMENTS: { any } = {
    { h = "Header" },
    { n = "Header background", keys = { "header_a", "header_c" }, grad = true },
    { n = "Title Leonida", keys = { "title" } },
    { n = "Link", keys = { "link" } },
    { n = "Crocodile image", keys = { "croc" } },
    { n = "Palms image", keys = { "palms" } },
    { n = "Second header" },
    { n = "2nd header background", keys = { "subheader_bg", "subheader_bg_end" }, grad = true },
    { n = "Version text", keys = { "version_text" } },
    { n = "Page title", keys = { "subheader_text" } },
    { n = "Position 1/9", keys = { "position_text" } },
    { h = "List" },
    { n = "List background", keys = { "list_bg" } },
    { n = "Option text", keys = { "option" } },
    { n = "Value text", keys = { "value" } },
    { n = "Selected text", keys = { "selected", "selected_value" } },
    { n = "Selection bar", keys = { "bar", "bar_end" }, grad = true },
    { n = "Separator text", keys = { "sep_text" } },
    { n = "Separator lines", keys = { "sep_line" } },
    { n = "Row icons", keys = { "row_icon" } },
    { n = "Scrollbar", keys = { "scroll_thumb" } },
    { n = "Scrollbar track", keys = { "scroll_track" } },
    { h = "Controls" },
    { n = "Slider fill", keys = { "slider_fill" } },
    { n = "Slider track", keys = { "slider_track" } },
    { n = "Slider track (selected)", keys = { "slider_track_sel" } },
    { n = "Slider frame", keys = { "slider_frame" } },
    { n = "Slider knob", keys = { "slider_knob" } },
    { n = "Toggle on", keys = { "toggle_on" } },
    { n = "Toggle off", keys = { "toggle_off" } },
    { n = "List arrows", keys = { "list_arrows" } },
    { n = "Menu arrows & tick", keys = { "menu_arrows" } },
    { h = "Footer" },
    { n = "Footer background", keys = { "footer_bg", "footer_bg_end" }, grad = true },
    { n = "Footer text", keys = { "footer_text" } },
    { n = "Footer left image", keys = { "footer_left" } },
    { n = "Footer right image", keys = { "footer_right" } },
}
local ELEM_BY_NAME: { [string]: any } = {}
for _, e in ipairs(ELEMENTS) do
    if e.n ~= nil then
        ELEM_BY_NAME[e.n] = e
    end
end

local PALETTE = {
    { label = "Leonida blue", c = { 46, 91, 255 } },
    { label = "Leonida navy", c = { 14, 24, 92 } },
    { label = "Leonida pink", c = { 255, 61, 138 } },
    { label = "Purple", c = { 122, 51, 242 } },
    { label = "White", c = { 255, 255, 255 } },
    { label = "Black", c = { 0, 0, 0 } },
    { label = "Grey", c = { 128, 128, 128 } },
    { label = "Red", c = { 230, 30, 40 } },
    { label = "Orange", c = { 255, 150, 40 } },
    { label = "Yellow", c = { 255, 230, 50 } },
    { label = "Green", c = { 50, 220, 90 } },
    { label = "Cyan", c = { 40, 230, 255 } },
}

-- Colour presets: header gradient (a, b, c), selection bar, accent (separators, values), toggle on.
local PRESETS: { any } = {
    { name = "Leonida (default)" },
    { name = "Vice City", a = { 1, 0.3, 0.7 }, b = { 0.6, 0.2, 0.9 }, c = { 0.1, 0.85, 0.95 }, bar = { 1, 0.3, 0.7 }, acc = { 0.3, 0.9, 1 }, tog = { 0.2, 0.9, 0.95 } },
    { name = "Miami", a = { 1, 0.55, 0.3 }, b = { 1, 0.3, 0.55 }, c = { 0.3, 0.8, 1 }, bar = { 1, 0.45, 0.35 }, acc = { 0.35, 0.85, 1 }, tog = { 1, 0.55, 0.35 } },
    { name = "Sunset", a = { 1, 0.8, 0.25 }, b = { 1, 0.45, 0.2 }, c = { 0.85, 0.2, 0.45 }, bar = { 1, 0.5, 0.2 }, acc = { 1, 0.75, 0.35 }, tog = { 1, 0.7, 0.25 } },
    { name = "Crimson", a = { 0.55, 0.02, 0.08 }, b = { 0.85, 0.1, 0.15 }, c = { 0.35, 0, 0.05 }, bar = { 0.85, 0.1, 0.15 }, acc = { 1, 0.4, 0.4 }, tog = { 1, 0.3, 0.3 } },
    { name = "Purple Haze", a = { 0.35, 0.1, 0.6 }, b = { 0.6, 0.25, 0.9 }, c = { 0.85, 0.45, 1 }, bar = { 0.6, 0.25, 0.9 }, acc = { 0.8, 0.6, 1 }, tog = { 0.75, 0.5, 1 } },
    { name = "Ocean", a = { 0, 0.25, 0.5 }, b = { 0, 0.5, 0.75 }, c = { 0.1, 0.8, 0.85 }, bar = { 0, 0.55, 0.8 }, acc = { 0.4, 0.85, 1 }, tog = { 0.2, 0.85, 0.9 } },
    { name = "Emerald", a = { 0, 0.4, 0.25 }, b = { 0.05, 0.65, 0.4 }, c = { 0.3, 0.9, 0.55 }, bar = { 0.05, 0.65, 0.4 }, acc = { 0.45, 0.95, 0.65 }, tog = { 0.3, 0.95, 0.6 } },
    { name = "Gold", a = { 0.55, 0.4, 0.05 }, b = { 0.85, 0.65, 0.15 }, c = { 1, 0.85, 0.4 }, bar = { 0.8, 0.6, 0.1 }, acc = { 1, 0.85, 0.45 }, tog = { 1, 0.8, 0.3 } },
    { name = "Mono", a = { 0.15, 0.15, 0.15 }, b = { 0.35, 0.35, 0.35 }, c = { 0.6, 0.6, 0.6 }, bar = { 0.45, 0.45, 0.45 }, acc = { 0.85, 0.85, 0.85 }, tog = { 0.9, 0.9, 0.9 } },
    { name = "Blood Moon", a = { 0.45, 0.02, 0.04 }, b = { 0.25, 0.01, 0.03 }, c = { 0.06, 0, 0.01 }, bar = { 0.62, 0.05, 0.08 }, acc = { 1, 0.45, 0.35 }, tog = { 0.85, 0.12, 0.12 } },
}

-- Settings > Theme > GUI (v0.7 look names, table 0x155230). The PC menu has one drawing (the
-- v0.7 Leonida panel), so every other look is its colour scheme on that panel: UI.theme keys,
-- colours 0..255 (+ alpha 0..1). Leonida (default) = the v0.7 colours as they are.
-- smooth = true: the selection bar always slides (ui.luau bar_slot eases it between rows, snaps on
-- a page change), even with Settings > Layout > Animations off.
local GUI_LOOKS: { any } = {
    { name = "Leonida (default)", t = {} },
    { name = "Serendipity", t = { header_a = { 232, 92, 178 }, header_c = { 104, 52, 196 }, bar = { 232, 92, 178, 0.9 }, bar_end = { 104, 52, 196, 0.9 }, slider_fill = { 232, 92, 178 }, toggle_on = { 232, 92, 178 }, sep_line = { 255, 160, 220, 0.4 } } },
    { name = "Xbox", t = { header_a = { 16, 124, 16 }, header_c = { 8, 58, 8 }, bar = { 16, 124, 16, 0.92 }, bar_end = { 16, 124, 16, 0.92 }, list_bg = { 24, 24, 24, 0.85 }, slider_fill = { 16, 124, 16 }, toggle_on = { 16, 160, 16 }, sep_line = { 80, 200, 80, 0.4 } } },
    { name = "Aniketos Moon", t = { header_a = { 40, 44, 70 }, header_c = { 10, 12, 24 }, bar = { 190, 196, 214, 0.85 }, bar_end = { 120, 126, 150, 0.85 }, selected = { 10, 12, 24 }, selected_value = { 10, 12, 24 }, slider_fill = { 190, 196, 214 }, toggle_on = { 160, 170, 210 } } },
    { name = "Krank VCA", t = { header_a = { 255, 120, 20 }, header_c = { 120, 40, 0 }, bar = { 255, 120, 20, 0.9 }, bar_end = { 200, 70, 0, 0.9 }, list_bg = { 0, 0, 0, 0.82 }, slider_fill = { 255, 120, 20 }, toggle_on = { 255, 140, 30 } } },
    { name = "Console Trainer V", t = { header_a = { 20, 110, 200 }, header_c = { 20, 110, 200 }, bar = { 230, 230, 230, 0.95 }, bar_end = { 230, 230, 230, 0.95 }, selected = { 0, 0, 0 }, selected_value = { 0, 0, 0 }, list_bg = { 0, 0, 0, 0.6 }, slider_fill = { 20, 110, 200 } } },
    { name = "AP II Intense / Rock Menu", t = { header_a = { 200, 0, 0 }, header_c = { 40, 0, 0 }, bar = { 200, 0, 0, 0.9 }, bar_end = { 90, 0, 0, 0.9 }, list_bg = { 0, 0, 0, 0.85 }, slider_fill = { 200, 0, 0 }, toggle_on = { 220, 20, 20 }, sep_line = { 255, 60, 60, 0.4 } } },
    { name = "2much4u", t = { header_a = { 0, 170, 190 }, header_c = { 0, 60, 80 }, bar = { 0, 170, 190, 0.9 }, bar_end = { 0, 90, 110, 0.9 }, slider_fill = { 0, 170, 190 }, toggle_on = { 0, 200, 220 } } },
    { name = "Position", t = { header_a = { 90, 90, 96 }, header_c = { 30, 30, 34 }, bar = { 255, 255, 255, 0.9 }, bar_end = { 200, 200, 200, 0.9 }, selected = { 0, 0, 0 }, selected_value = { 0, 0, 0 }, slider_fill = { 200, 200, 200 }, toggle_on = { 220, 220, 220 } } },
    { name = "Cube", t = { header_a = { 0, 200, 255 }, header_c = { 120, 0, 220 }, bar = { 0, 200, 255, 0.85 }, bar_end = { 120, 0, 220, 0.85 }, slider_fill = { 0, 200, 255 }, toggle_on = { 120, 0, 220 } } },
    { name = "Base Menu", t = { header_a = { 30, 100, 190 }, header_c = { 30, 100, 190 }, bar = { 255, 255, 255, 0.95 }, bar_end = { 255, 255, 255, 0.95 }, selected = { 0, 0, 0 }, selected_value = { 0, 0, 0 }, list_bg = { 0, 0, 0, 0.75 }, slider_fill = { 30, 100, 190 } } },
    { name = "Milky Oreo", t = { header_a = { 20, 20, 20 }, header_c = { 60, 60, 60 }, list_bg = { 245, 240, 230, 0.9 }, option = { 20, 20, 20 }, value = { 20, 20, 20 }, sep_text = { 20, 20, 20 }, bar = { 20, 20, 20, 0.92 }, bar_end = { 60, 60, 60, 0.92 }, slider_fill = { 20, 20, 20 }, toggle_on = { 20, 20, 20 } } },
    { name = "Light Leonida", t = { list_bg = { 240, 244, 255, 0.88 }, option = { 14, 24, 92 }, value = { 14, 24, 92 }, sep_text = { 14, 24, 92 }, list_arrows = { 14, 24, 92 }, menu_arrows = { 14, 24, 92 }, scroll_thumb = { 39, 86, 243, 0.5 } } },
    { name = "Xmas", t = { header_a = { 200, 20, 30 }, header_c = { 20, 120, 40 }, bar = { 200, 20, 30, 0.9 }, bar_end = { 20, 120, 40, 0.9 }, slider_fill = { 200, 20, 30 }, toggle_on = { 20, 150, 50 }, sep_line = { 255, 255, 255, 0.45 } } },
    { name = "Xmas Dark", t = { header_a = { 20, 70, 30 }, header_c = { 70, 5, 10 }, bar = { 140, 10, 20, 0.9 }, bar_end = { 20, 70, 30, 0.9 }, list_bg = { 0, 0, 0, 0.85 }, slider_fill = { 140, 10, 20 }, toggle_on = { 30, 120, 50 } } },
    { name = "Paradise Classic", t = { header_a = { 110, 30, 190 }, header_c = { 40, 10, 80 }, bar = { 110, 30, 190, 0.9 }, bar_end = { 60, 15, 110, 0.9 }, slider_fill = { 110, 30, 190 }, toggle_on = { 140, 60, 220 } } },
    { name = "Cherax", t = { header_a = { 30, 30, 36 }, header_c = { 12, 12, 16 }, bar = { 220, 40, 120, 0.9 }, bar_end = { 140, 20, 80, 0.9 }, list_bg = { 16, 16, 20, 0.9 }, slider_fill = { 220, 40, 120 }, toggle_on = { 220, 40, 120 }, sep_line = { 220, 40, 120, 0.45 } } },
    { name = "Leonida GTAV Style", smooth = true, t = { list_bg = { 0, 0, 0, 0.78 }, bar = { 255, 255, 255, 0.95 }, bar_end = { 255, 255, 255, 0.95 }, selected = { 0, 0, 0 }, selected_value = { 0, 0, 0 }, value = { 120, 160, 255 }, sep_text = { 120, 160, 255 }, sep_line = { 46, 91, 255, 0.5 }, scroll_thumb = { 46, 91, 255, 0.8 }, toggle_on = { 46, 91, 255 }, slider_fill = { 46, 91, 255 } } },
}

-- Fonts the PC overlay can load (TTF files under scripts\, docs/INSTALL_LAYOUT.md).
-- "@art" = the v0.7 title / link picture (lib/leonida/art); rows use Barlow for it.
local FONT_CHOICES = {
    { label = "Barlow Condensed Bold", path = "lib/leonida/fonts/BarlowCondensed-Bold.ttf" },
    { label = "Barlow SemiBold", path = "lib/leonida/fonts/Barlow-SemiBold.ttf" },
    { label = "Overlay default", path = "" },
    { label = "Leonida picture", path = "@art" },
    { label = "Segoe UI Black Italic", path = "lib/leonida/fonts/seguibli.ttf" },
    { label = "Segoe Script", path = "lib/leonida/fonts/segoesc.ttf" },
}
local FONT_SLOTS = {
    { id = "title", label = "Title font" },
    { id = "second", label = "Second header font" },
    { id = "options", label = "Options font" },
    { id = "footer", label = "Footer font" },
    { id = "link", label = "Link font" },
}

-- Settings > Header & footer pictures: files under scripts\lib\leonida\pictures\. VISE has no
-- folder listing, so the menu looks for these names (and any listed in an optional
-- lib\leonida\pictures.luau that returns { { file = "x.png", w = 1600, h = 400 }, ... }).
local PIC_DIR = "lib/leonida/pictures/"
local PIC_BASES = { "header", "footer", "picture1", "picture2", "picture3", "picture4" }
local PIC_EXTS = { "png", "jpg", "gif" }
local PIC_FITS = { "Fit", "Stretch", "Cut" }

-- Radio stations named in the game's audio tables (input/loader-all-strings.txt "radio_NN_*").
-- Only a fallback for the display name: the list itself comes from the game at run time.
local KNOWN_STATIONS = {
    "RADIO_01_CLASS_ROCK", "RADIO_02_POP", "RADIO_03_HIPHOP_NEW", "RADIO_04_PUNK", "RADIO_05_TALK_01",
    "RADIO_06_COUNTRY", "RADIO_07_DANCE_01", "RADIO_08_MEXICAN", "RADIO_10_SURF", "RADIO_11_TALK_02",
    "RADIO_12_REGGAE", "RADIO_13_JAZZ", "RADIO_14_DANCE_02", "RADIO_15_MOTOWN", "RADIO_16_SILVERLAKE",
    "RADIO_17_FUNK", "RADIO_18_90S_ROCK", "RADIO_37_MOTOMAMI",
}
local OFF_STATION = 0x077E9145 -- joaat32("OFF"), docs/re-deep/explosions-radio-weapons-1.0.2.1.md

---------------------------------------------------------------------------------------------- radio

local station_names: { [number]: string } = {}
local known_station_hash: { [number]: string }? = nil

local function pretty_station(id: string): string
    local rest = string.gsub(string.gsub(id, "^RADIO_%d+_", ""), "_", " ")
    return (string.gsub(string.lower(rest), "(%a)([%w]*)", function(a: string, b: string)
        return string.upper(a) .. b
    end))
end

local function station_name(h: number): string
    if h == 0 or h == OFF_STATION then
        return "Radio off"
    end
    local c = station_names[h]
    if c ~= nil then
        return c
    end
    local name = game_text(h)
    if name == nil then
        if known_station_hash == nil then
            local t = {}
            for _, id in ipairs(KNOWN_STATIONS) do
                t[vise.joaat(id)] = pretty_station(id)
            end
            known_station_hash = t
        end
        name = (known_station_hash :: any)[h]
    end
    name = name or string.format("Station %08X", h)
    station_names[h] = name
    return name
end

local function radio_entity(): string?
    local ped = L.ped()
    if ped == nil then
        return nil
    end
    return L.vehicle(ped) or ped
end

local function player_station(): number
    local ok, h = pcall(vise.native.call, "AUDIO::_GET_PLAYER_RADIO_STATION_HASH", "->u32")
    if ok and type(h) == "number" then
        return h
    end
    return 0
end

local function radio_is_on(): boolean
    local ok, on = pcall(vise.native.call, "AUDIO::_GET_LOCAL_PLAYER_RADIO_IS_ON", "->b")
    if ok and on == true then
        return true
    end
    local s = player_station()
    return s ~= 0 and s ~= OFF_STATION
end

local function radio_text(song: boolean): string?
    local e = radio_entity()
    if e == nil then
        return nil
    end
    local ok, s
    if song then
        ok, s = pcall(vise.native.call, "AUDIO::_FIND_ENTITY_RADIO_SONG_TEXT", "h->str", e)
    else
        ok, s = pcall(vise.native.call, "AUDIO::_FIND_ENTITY_RADIO_ARTIST_TEXT", "h->str", e)
    end
    if not ok or type(s) ~= "string" or #s == 0 then
        -- the cell may hold a text label hash instead of a text pointer (VISE's checked str read gives
        -- nil then): read it as a label (as scripts\discord_rpc.luau does) and show the game's words
        local okh, lab
        if song then
            okh, lab = pcall(vise.native.call, "AUDIO::_FIND_ENTITY_RADIO_SONG_TEXT", "h->u32", e)
        else
            okh, lab = pcall(vise.native.call, "AUDIO::_FIND_ENTITY_RADIO_ARTIST_TEXT", "h->u32", e)
        end
        if okh and type(lab) == "number" and lab ~= 0 then
            return game_text(lab)
        end
        return nil
    end
    -- a text key: show the game's words for it
    if #s <= 63 and string.match(s, "^[%w_]+$") ~= nil then
        local t = game_text(vise.joaat(s))
        if t ~= nil then
            return t
        end
    end
    return s
end

local function mmss(sec: number): string
    if sec ~= sec or sec < 0 then
        return "-"
    end
    if sec > 3600 * 3 then
        sec = sec / 1000 -- milliseconds
    end
    local s = math.floor(sec)
    return string.format("%d:%02d", s // 60, s % 60)
end

local function track_times(station: number): (number?, number?)
    local ok1, t = pcall(vise.native.call, "AUDIO::_GET_CURRENT_TRACK_TIME", "u32->f32", station)
    local ok2, d = pcall(vise.native.call, "AUDIO::_GET_CURRENT_TRACK_DURATION", "u32->f32", station)
    return (if ok1 and type(t) == "number" then t else nil), (if ok2 and type(d) == "number" then d else nil)
end

local function radio_refresh(force: boolean?)
    local r = st.radio
    if not force and L.time() - r.at < 0.5 then
        return
    end
    r.at = L.time()
    local h = player_station()
    r.station = h
    if h == 0 or h == OFF_STATION or not radio_is_on() then
        r.name, r.song, r.artist, r.time = "Radio is off", "-", "-", "-"
        return
    end
    r.name = station_name(h)
    r.song = radio_text(true) or "-"
    r.artist = radio_text(false) or "-"
    local t, d = track_times(h)
    if t ~= nil and d ~= nil and d > 0 then
        r.time = mmss(t) .. " / " .. mmss(d)
    elseif t ~= nil then
        r.time = mmss(t)
    else
        r.time = "-"
    end
end

local function tune(h: number): boolean
    local e = radio_entity()
    if e == nil then
        L.notify("No player ped right now")
        return false
    end
    local ok, took = pcall(vise.native.call, "AUDIO::_CHANGE_ENTITY_RADIO_STATION", "h,u32,b,b->b", e, h, true, false)
    if ok and took ~= false then
        st.last_station = h
        L.log(string.format("radio: tune to %x -> %s", h, tostring(took)))
        return true
    end
    L.notify("The game refused it")
    return false
end

local function station_count(): number
    local ok, n = pcall(vise.native.call, "AUDIO::GET_NUM_UNLOCKED_RADIO_STATIONS", "->i32")
    if ok and type(n) == "number" and n > 0 and n < 200 then
        return n
    end
    return 0
end

local function station_at(i: number): number
    local ok, h = pcall(vise.native.call, "AUDIO::GET_RADIO_STATION_NAME", "i32->u32", i)
    if ok and type(h) == "number" then
        return h
    end
    return 0
end

local function step_station(dir: number)
    local n = station_count()
    if n == 0 then
        L.notify("No stations")
        return
    end
    local ok, idx = pcall(vise.native.call, "AUDIO::GET_PLAYER_RADIO_STATION_INDEX", "->i32")
    if not ok or type(idx) ~= "number" or idx < 0 or idx >= n then
        idx = if dir > 0 then -1 else 0
    end
    local ni = (idx + dir) % n
    local h = station_at(ni)
    if h ~= 0 and tune(h) then
        L.notify(station_name(h))
    end
    radio_refresh(true)
end

local function song_key(s: number, t: number): string
    return string.format("%08x|%08x", s, t)
end

-- the storage file (64 KiB) is shared by every section: keep the song list small
local SONGS_MAX = 60

local function songs_save()
    local out = {}
    for _, e in ipairs(st.songs) do
        local n = string.gsub(string.sub(e.n, 1, 48), "|", "/")
        local a = string.gsub(string.sub(e.a, 1, 32), "|", "/")
        table.insert(out, song_key(e.s, e.t) .. "|" .. n .. "|" .. a)
    end
    L.store_set("radioSongs", out)
    st.songs_dirty = false
    st.songs_saved = L.time()
end

local function songs_load()
    local t = L.store_get("radioSongs")
    if type(t) ~= "table" then
        return
    end
    for _, line in ipairs(t) do
        if type(line) == "string" then
            local s, tr, n, a = string.match(line, "^(%x+)|(%x+)|([^|]*)|(.*)$")
            if s ~= nil and #st.songs < SONGS_MAX then
                table.insert(st.songs, { s = tonumber(s, 16) or 0, t = tonumber(tr, 16) or 0, n = n, a = a })
            end
        end
    end
end

-- Songs list on PC: every song heard on the radio (the game gives no track list to scripts).
local function radio_tick()
    local now = L.time()
    if now >= st.radio_next then
        st.radio_next = now + 2
        local h = player_station()
        if h ~= 0 and h ~= OFF_STATION then
            st.last_station = h
            -- one cell, u32 JOAAT32 station hash (docs/re-deep/explosions-radio-weapons-1.0.2.1.md 2.2)
            local ok, tr = pcall(vise.native.call, "AUDIO::GET_CURRENT_TRACK_SOUND_NAME", "u32->u32", h)
            if ok and type(tr) == "number" and tr ~= 0 and tr ~= st.radio_last_track then
                st.radio_last_track = tr
                local known = false
                for _, e in ipairs(st.songs) do
                    if e.t == tr and e.s == h then
                        known = true
                        break
                    end
                end
                if not known then
                    local name = radio_text(true) or string.format("Track %08X", tr)
                    local artist = radio_text(false) or ""
                    table.insert(st.songs, { s = h, t = tr, n = name, a = artist })
                    while #st.songs > SONGS_MAX do
                        table.remove(st.songs, 1)
                    end
                    st.songs_dirty = true
                end
            end
        end
        -- every save rewrites the whole storage file on the script tick (temp file, write-through
        -- rename): batched, at most every 10 min while playing (also when the menu closes and at
        -- a reload, see menu_state_tick / S.on_unload)
        if st.songs_dirty and now - st.songs_saved > 600 then
            songs_save()
        end
    end
    -- Radio on foot (headphones): keep the ped's own radio on the last station while on foot
    if R.radio_foot ~= nil and R.radio_foot.value and L.ped_changed() then
        -- character swap / respawn: the new ped's radio has to be tuned again
        st.foot_radio_station = 0
        st.foot_radio_at = 0
    end
    if R.radio_foot ~= nil and R.radio_foot.value and now >= st.foot_radio_at then
        st.foot_radio_at = now + 1
        local ped = L.ped()
        if ped ~= nil and L.vehicle(ped) == nil then
            local station = st.last_station
            if station ~= 0 and station ~= OFF_STATION and st.foot_radio_station ~= station then
                local ok, took = pcall(vise.native.call, "AUDIO::_CHANGE_ENTITY_RADIO_STATION", "h,u32,b,b->b", ped, station, true, false)
                pcall(vise.native.call, "AUDIO::_TURN_ENTITY_RADIO_ON", "h,b->b", ped, true)
                st.foot_radio_station = station
                L.log(string.format("radio: on foot %s radio %x -> %s", tostring(ok), station, tostring(took)))
                if ok and took == false then
                    L.notify("Radio on foot (headphones): the game refused it")
                end
            end
        else
            if ped ~= nil and st.foot_radio_station ~= 0 then
                -- back in a vehicle: the vehicle's radio plays, the ped's goes off
                pcall(vise.native.call, "AUDIO::_TURN_ENTITY_RADIO_OFF", "h,b->b", ped, true)
            end
            st.foot_radio_station = 0
        end
    end
end

---------------------------------------------------------------------------------------------- notifications

local function gameui_ready(): boolean
    if type(vise.gameui) ~= "table" then
        return false
    end
    local ok, yes = pcall(vise.gameui.available)
    return ok and yes == true
end

local function game_notice(kind: string, title: string, body: string, secs: number?): boolean
    if not gameui_ready() then
        L.notify(if #body > 0 then body else title)
        return false
    end
    local ok, id, why = pcall(vise.gameui.notice, kind, title, body, nil, secs)
    if ok and type(id) == "number" then
        table.insert(st.notices, id)
        return true
    end
    L.log("notice " .. kind .. " refused: " .. tostring(if ok then why else id))
    L.notify(if #body > 0 then body else title)
    return false
end

local function clear_notices()
    for _, id in ipairs(st.notices) do
        if type(vise.gameui) == "table" then
            pcall(vise.gameui.cancel, id)
        end
    end
    st.notices = {}
    if st.objective ~= nil then
        pcall(vise.native.call, "VISE::_CLEAR_OBJECTIVE", "u32->b", st.objective)
        st.objective = nil
    end
end

---------------------------------------------------------------------------------------------- look (theme + layout)

local DEFAULT_THEME: { [string]: { number } } = {}
local DEFAULT_LAYOUT: any = {}
local DEFAULT_VERSION = ""
local DEFAULT_FONTS = { "", "" }

local function copy4(c: { number }): { number }
    return { c[1], c[2], c[3], c[4] }
end

local function c255(c: { number }): { number }
    return {
        math.floor((c[1] or 1) * 255 + 0.5),
        math.floor((c[2] or 1) * 255 + 0.5),
        math.floor((c[3] or 1) * 255 + 0.5),
        math.floor((c[4] or 1) * 100 + 0.5),
    }
end

local function c01(c: { number }): { number }
    return { (c[1] or 255) / 255, (c[2] or 255) / 255, (c[3] or 255) / 255, (c[4] or 100) / 100 }
end

-- Current colour of an element: { s = {r,g,b,a 0..100}, e = {...}, d = 1|2 }
local function elem_color(name: string): any
    local c = st.colors[name]
    if c ~= nil then
        return c
    end
    local e = ELEM_BY_NAME[name]
    local t = UI.theme
    if e ~= nil and e.keys ~= nil then
        local s = t[e.keys[1]] or { 1, 1, 1, 1 }
        local en = if e.grad then (t[e.keys[2]] or s) else s
        return { s = c255(s), e = c255(en), d = 1 }
    end
    return { s = { 255, 255, 255, 100 }, e = { 255, 255, 255, 100 }, d = 1 }
end

local function default_elem_color(name: string): any
    local e = ELEM_BY_NAME[name]
    if e ~= nil and e.keys ~= nil then
        local s = DEFAULT_THEME[e.keys[1]] or { 1, 1, 1, 1 }
        local en = if e.grad then (DEFAULT_THEME[e.keys[2]] or s) else s
        return { s = c255(s), e = c255(en), d = 1 }
    end
    return { s = { 255, 255, 255, 100 }, e = { 255, 255, 255, 100 }, d = 1 }
end

local function apply_elem(name: string)
    local e = ELEM_BY_NAME[name]
    local c = st.colors[name]
    if e == nil or e.keys == nil or c == nil then
        return
    end
    local t = UI.theme
    local s = c01(c.s)
    if e.grad then
        local en = c01(c.e)
        local k1, k2 = e.keys[1], e.keys[2]
        t[k1] = { s[1], s[2], s[3], s[4] }
        t[k2] = { en[1], en[2], en[3], en[4] }
        if k1 == "header_a" then
            t.header_b = { (s[1] + en[1]) / 2, (s[2] + en[2]) / 2, (s[3] + en[3]) / 2, 1 }
        end
        if type(UI.grad_dir) == "table" then
            UI.grad_dir[k1] = if c.d == 2 then 2 else 1
        end
    else
        for _, k in ipairs(e.keys) do
            t[k] = { s[1], s[2], s[3], s[4] }
        end
    end
end

-- Theme = defaults, then the GUI look's colours, then the colour preset, then the colours edited
-- by hand (Colour editor) on top.
local function apply_preset(idx: number)
    local p = PRESETS[idx]
    if p == nil then
        return
    end
    local t = UI.theme
    for k, v in pairs(DEFAULT_THEME) do
        t[k] = copy4(v)
    end
    st.preset = idx
    if type(UI.grad_dir) == "table" then
        table.clear(UI.grad_dir)
    end
    local look = GUI_LOOKS[st.gui]
    if look ~= nil then
        for k, c in pairs(look.t) do
            t[k] = { c[1] / 255, c[2] / 255, c[3] / 255, c[4] or 1 }
        end
        -- v0.7: the 2nd header and the footer share the header gradient
        if look.t.header_a ~= nil then
            t.subheader_bg = copy4(t.header_a)
            t.footer_bg = copy4(t.header_a)
        end
        if look.t.header_c ~= nil then
            t.subheader_bg_end = copy4(t.header_c)
            t.footer_bg_end = copy4(t.header_c)
        end
    end
    if p.a ~= nil then
        t.header_a = { p.a[1], p.a[2], p.a[3], 1 }
        t.header_b = { p.b[1], p.b[2], p.b[3], 1 }
        t.header_c = { p.c[1], p.c[2], p.c[3], 1 }
        -- v0.7: 2nd header and footer share the header gradient
        t.subheader_bg = { p.a[1], p.a[2], p.a[3], 1 }
        t.subheader_bg_end = { p.c[1], p.c[2], p.c[3], 1 }
        t.footer_bg = { p.a[1], p.a[2], p.a[3], 1 }
        t.footer_bg_end = { p.c[1], p.c[2], p.c[3], 1 }
        t.bar_end = { p.c[1] * 0.9, p.c[2] * 0.9, p.c[3] * 0.9, 0.9 }
        t.slider_fill = { p.bar[1], p.bar[2], p.bar[3], 1 }
        t.bar = { p.bar[1], p.bar[2], p.bar[3], 0.95 }
        t.scroll_thumb = { p.bar[1], p.bar[2], p.bar[3], 0.9 }
        t.toast_accent = { p.bar[1], p.bar[2], p.bar[3], 1 }
        t.sep_text = { p.acc[1], p.acc[2], p.acc[3], 1 }
        t.sep_line = { p.acc[1], p.acc[2], p.acc[3], 0.45 }
        t.value = { p.acc[1], p.acc[2], p.acc[3], 1 }
        t.toggle_on = { p.tog[1], p.tog[2], p.tog[3], 1 }
        t.subheader_text = { math.min(1, p.acc[1] + 0.2), math.min(1, p.acc[2] + 0.2), math.min(1, p.acc[3] + 0.2), 1 }
    end
    -- element colours edited by hand stay on top of the preset
    for name, _ in pairs(st.colors) do
        apply_elem(name)
    end
end

local function font_path(idx: number): string
    local f = FONT_CHOICES[idx]
    return if f ~= nil then f.path else ""
end

local function apply_fonts()
    UI.FONT_TITLE = font_path(st.fonts.title)
    UI.FONT_LINK = font_path(st.fonts.link)
    UI.FONT_SECOND = font_path(st.fonts.second)
    UI.FONT_BODY = font_path(st.fonts.options)
    UI.FONT_FOOTER = font_path(st.fonts.footer)
    st.font_gen += 1 -- ui.luau reloads its fonts when a path changes
end

local function apply_layout()
    local lay = UI.layout
    local D = DEFAULT_LAYOUT
    if R.lay_width == nil then
        return
    end
    st.scale = R.lay_scale.value / 100
    lay.w = math.floor(D.w * R.lay_width.value / 600 + 0.5)
    lay.max_rows = R.lay_rows.value
    lay.header_h = math.floor(D.header_h * R.lay_header.value / 140 + 0.5)
    lay.row_h = math.floor(D.row_h * R.lay_row.value / 52 + 0.5)
    lay.radius = R.lay_radius.value
    lay.anchor = R.lay_anchor.value
    lay.offset_x = R.lay_hoff.value
    lay.offset_y = R.lay_voff.value
    lay.show_header_images = R.lay_images.value
    lay.show_link = R.lay_link.value
    lay.show_footer = R.lay_footer.value
    lay.show_scrollbar = R.lay_scrollbar.value
    lay.show_row_icons = R.lay_icons.value
    lay.show_version = R.lay_version.value
    lay.blur = R.lay_blur.value
    local look = GUI_LOOKS[st.gui]
    lay.animations = R.lay_anim.value or (look ~= nil and look.smooth == true)
    UI.VERSION_TEXT = if R.lay_version.value then DEFAULT_VERSION else ""
end

---------------------------------------------------------------------------------------------- header & footer pictures
-- Render thread only (no natives). A picture file is looked for by drawing it: VISE caches the
-- image on its first draw and answers false while it cannot (missing file, not decoded yet).

local pic_list: { any } = {} -- { path, label, w?, h? }
local pic_by_path: { [string]: any } = {}
local pic_state: { [string]: any } = {} -- path -> { ok = bool?, fails, retry }
local pic_frame = 0
local probe = { on = false, i = 0, rest = 0 }

local function pic_add(file: string, w: any, h: any)
    if type(file) ~= "string" or #file == 0 or #file > 80 or string.find(file, "..", 1, true) ~= nil then
        return
    end
    local path = PIC_DIR .. file
    if pic_by_path[path] ~= nil or #pic_list >= 40 then
        return
    end
    local e = { path = path, label = file, w = tonumber(w), h = tonumber(h) }
    if e.w ~= nil and e.h ~= nil and (e.w <= 0 or e.h <= 0) then
        e.w, e.h = nil, nil
    end
    table.insert(pic_list, e)
    pic_by_path[path] = e
end

-- Init only: the fixed names, then the optional list module.
local function pic_list_build()
    for _, base in ipairs(PIC_BASES) do
        for _, ext in ipairs(PIC_EXTS) do
            pic_add(base .. "." .. ext, nil, nil)
        end
    end
    local ok, mod = pcall(require, "leonida/pictures") -- vise-validate: ignore
    if ok and type(mod) == "table" then
        for _, e in ipairs(mod) do
            if type(e) == "table" then
                pic_add(e.file, e.w, e.h)
            elseif type(e) == "string" then
                pic_add(e, nil, nil)
            end
        end
    end
end

local function pic_draw(path: string, x: number, y: number, w: number, h: number, fit: number, a: number): boolean
    local ps = pic_state[path]
    if ps == nil then
        ps = { ok = nil, fails = 0, retry = 0 }
        pic_state[path] = ps
    end
    if ps.ok ~= true and ps.retry > pic_frame then
        return false
    end
    local e = pic_by_path[path]
    local dx, dy, dw, dh = x, y, w, h
    local clip = false
    if e ~= nil and e.w ~= nil and e.h ~= nil and fit ~= 2 then
        local k = if fit == 1 then math.min(w / e.w, h / e.h) else math.max(w / e.w, h / e.h)
        dw, dh = e.w * k, e.h * k
        dx, dy = x + (w - dw) / 2, y + (h - dh) / 2
        clip = fit == 3
    end
    if clip then
        pcall(vise.ui.push_clip_rect, x, y, w, h)
    end
    local ok, drawn = pcall(vise.ui.draw_image, path, dx, dy, dw, dh, 1, 1, 1, a)
    if clip then
        pcall(vise.ui.pop_clip_rect)
    end
    if ok and drawn == true then
        ps.ok = true
        ps.fails = 0
        return true
    end
    ps.fails += 1
    if ps.ok ~= true and ps.fails >= 120 then
        ps.ok = false
        ps.fails = 0
        ps.retry = pic_frame + 600
    end
    return false
end

-- While Settings > Header & footer > Picture is open: up to three files a frame are tried at
-- 1 x 1 px (invisible) until each one draws or has failed 90 times. VISE decodes and uploads a
-- picture synchronously on its first draw (WIC, up to 4096 x 4096; a missing file fails at once),
-- so the probe stops for the frame after a file has drawn and then rests 15 frames: at most one
-- decode every 15 frames, never several in one frame.
local function probe_tick()
    if not probe.on or #pic_list == 0 or probe.rest > pic_frame then
        return
    end
    for _ = 1, 3 do
        probe.i = (probe.i % #pic_list) + 1
        local e = pic_list[probe.i]
        local ps = pic_state[e.path]
        if ps == nil then
            ps = { ok = nil, fails = 0, retry = 0 }
            pic_state[e.path] = ps
        end
        if ps.ok == nil then
            local ok, drawn = pcall(vise.ui.draw_image, e.path, 0, 0, 1, 1, 1, 1, 1, 0.01)
            if ok and drawn == true then
                ps.ok = true
                probe.rest = pic_frame + 15
                return
            end
            ps.fails += 1
            if ps.fails >= 90 then
                ps.ok = false
                ps.fails = 0
                ps.retry = pic_frame + 600
            end
        end
    end
end

-- The header and footer boxes as ui.luau places them (UI.draw, same numbers).
local function panel_boxes(view: any): (any, any)
    local ok_v, vw, vh = pcall(vise.ui.viewport_size)
    if not ok_v or type(vw) ~= "number" or type(vh) ~= "number" then
        return nil, nil
    end
    if not (vw >= 320 and vh >= 200 and vw <= 65536 and vh <= 65536) then
        return nil, nil
    end
    local Ly = UI.layout
    local s = math.clamp(vh / 1080, 0.4, 3.0) * math.clamp(tonumber(view.scale) or 1, 0.5, 2)
    local sw, sh = vw / s, vh / s
    local pw = math.clamp(tonumber(Ly.w) or 402, 100, 2000)
    local ox, oy = tonumber(Ly.offset_x) or 0, tonumber(Ly.offset_y) or 0
    local a = Ly.anchor or 1
    local px: number
    if a == 2 then
        px = (sw - pw) / 2 + ox
    elseif a == 3 then
        px = (tonumber(Ly.margin_x) or 116) + ox
    else
        px = sw - pw - (tonumber(Ly.margin_x) or 116) + ox
    end
    px = math.clamp(px, 0, math.max(0, sw - pw))
    local py = math.clamp((tonumber(Ly.top) or 182) + oy, 0, math.max(0, sh - 160))
    local x, y, w = px * s, py * s, pw * s
    local hh = (tonumber(Ly.header_h) or 87) * s
    local head = { x, y, w, hh }
    local foot = nil
    if Ly.show_footer ~= false then
        local row_h = (tonumber(Ly.row_h) or 32) * s
        local fy = y + hh + (tonumber(Ly.sub_h) or 32) * s
        if type(view.banner) == "string" and #view.banner > 0 then
            fy += row_h
        end
        fy += math.max(1, if type(view.rows) == "table" then #view.rows else 1) * row_h
        foot = { x, fy, w, (tonumber(Ly.footer_h) or 38) * s }
    end
    return head, foot
end

local HEAD_KEYS = { "header_a", "header_c", "croc", "palms" }
local FOOT_KEYS = { "footer_bg", "footer_bg_end", "footer_left", "footer_right" }

-- Custom pictures replace the painted background and the masks of the header / footer (the
-- title, link, footer text and hearts stay on top); None hides only the masks.
local function draw_with_pictures(orig: any, view: any, toasts: any): any
    local hp, fp = st.pics[1], st.pics[2]
    if (hp.pic == "" and fp.pic == "") or not view.open then
        return orig(view, toasts)
    end
    local T = UI.theme
    local saved: { [string]: any } = {}
    local function hide(keys: { string }, from: number)
        for i = from, #keys do
            saved[keys[i]] = T[keys[i]]
            T[keys[i]] = nil
        end
    end
    local head, foot = panel_boxes(view)
    for i, slot in ipairs({ hp, fp }) do
        local box = if i == 1 then head else foot
        local keys = if i == 1 then HEAD_KEYS else FOOT_KEYS
        if box ~= nil and slot.pic == "-" then
            hide(keys, 3)
        elseif box ~= nil and slot.pic ~= "" then
            if pic_draw(slot.pic, box[1], box[2], box[3], box[4], slot.fit, if slot.blur then 0.6 else 1) then
                hide(keys, 1)
            end
        end
    end
    local ok, r = pcall(orig, view, toasts)
    for k, v in pairs(saved) do
        T[k] = v
    end
    if not ok then
        error(r, 0)
    end
    return r
end

-- Wraps ui.luau's draw (render thread): Layout's scale, Header & footer pictures.
local function install_draw_hook()
    if UI.__misc_settings_draw ~= nil then
        return
    end
    local orig = UI.draw
    UI.__misc_settings_draw = orig
    local hook
    hook = function(view: any, toasts: any)
        pic_frame += 1
        if type(view) ~= "table" then
            return orig(view, toasts)
        end
        -- ui.luau places the panel itself from layout.anchor / offset_x / offset_y
        view.scale = st.scale
        pcall(probe_tick)
        return draw_with_pictures(orig, view, toasts)
    end
    UI.__misc_settings_hook = hook
    UI.draw = hook
end

local function look_table(): any
    local hk = {}
    for i, h in ipairs(HOTKEYS) do
        hk[i] = if h.row ~= nil then h.row.value else h.default
    end
    local colors = {}
    for name, c in pairs(st.colors) do
        colors[name] = { s = c.s, e = c.e, d = c.d }
    end
    return {
        v = 1,
        layout = {
            R.lay_scale.value, R.lay_width.value, R.lay_rows.value, R.lay_header.value, R.lay_row.value,
            R.lay_radius.value, R.lay_anchor.value, R.lay_hoff.value, R.lay_voff.value,
        },
        show = {
            R.lay_images.value, R.lay_link.value, R.lay_footer.value, R.lay_scrollbar.value,
            R.lay_icons.value, R.lay_version.value, R.lay_blur.value, R.lay_anim.value,
        },
        preset = st.preset,
        colors = colors,
        fonts = { st.fonts.title, st.fonts.second, st.fonts.options, st.fonts.footer, st.fonts.link },
        hotkeys = hk,
        master = if R.hk_master ~= nil then R.hk_master.value else 2,
        gui = st.gui,
        pics = {
            { st.pics[1].pic, st.pics[1].fit, st.pics[1].blur },
            { st.pics[2].pic, st.pics[2].fit, st.pics[2].blur },
        },
    }
end

local LAYOUT_ROWS = { "lay_scale", "lay_width", "lay_rows", "lay_header", "lay_row", "lay_radius", "lay_anchor", "lay_hoff", "lay_voff" }
local SHOW_ROWS = { "lay_images", "lay_link", "lay_footer", "lay_scrollbar", "lay_icons", "lay_version", "lay_blur", "lay_anim" }

-- Init only (no natives): row values are set directly, nothing runs.
local function look_load()
    local t = L.store_get("look")
    if t == nil then
        st.look_status = "not saved yet"
        return
    end
    if type(t) ~= "table" or t.v ~= 1 then
        st.look_status = "damaged file, defaults"
        return
    end
    local function num(row: any, v: any)
        if row ~= nil and type(v) == "number" then
            if row.kind == "slider" then
                row.value = math.clamp(v, row.min, row.max)
            elseif row.kind == "list" then
                row.value = math.clamp(math.floor(v), 1, row.count())
            end
        end
    end
    if type(t.layout) == "table" then
        for i, k in ipairs(LAYOUT_ROWS) do
            num(R[k], t.layout[i])
        end
    end
    if type(t.show) == "table" then
        for i, k in ipairs(SHOW_ROWS) do
            if type(t.show[i]) == "boolean" and R[k] ~= nil then
                R[k].value = t.show[i]
            end
        end
    end
    if type(t.colors) == "table" then
        for name, c in pairs(t.colors) do
            if ELEM_BY_NAME[name] ~= nil and type(c) == "table" and type(c.s) == "table" and type(c.e) == "table" then
                st.colors[name] = { s = c.s, e = c.e, d = tonumber(c.d) or 1 }
            end
        end
    end
    if type(t.gui) == "number" and GUI_LOOKS[t.gui] ~= nil then
        st.gui = t.gui
    end
    if type(t.preset) == "number" and PRESETS[t.preset] ~= nil then
        apply_preset(t.preset)
    elseif st.gui ~= 1 then
        apply_preset(1)
    end
    if type(t.pics) == "table" then
        for i = 1, 2 do
            local e = t.pics[i]
            if type(e) == "table" and type(e[1]) == "string" and #e[1] <= 120 then
                st.pics[i].pic = e[1]
                st.pics[i].fit = math.clamp(math.floor(tonumber(e[2]) or 1), 1, #PIC_FITS)
                st.pics[i].blur = e[3] == true
            end
        end
    end
    if type(t.fonts) == "table" then
        for i, slot in ipairs(FONT_SLOTS) do
            local v = tonumber(t.fonts[i])
            if v ~= nil and FONT_CHOICES[v] ~= nil then
                st.fonts[slot.id] = v
            end
        end
        apply_fonts()
    end
    if type(t.hotkeys) == "table" then
        for i, h in ipairs(HOTKEYS) do
            num(h.row, t.hotkeys[i])
        end
    end
    num(R.hk_master, t.master)
    st.look_status = "loaded"
end

local function look_save()
    local ok = L.store_set("look", look_table())
    st.look_status = if ok then "saved" else "write error"
    L.notify(if ok then "Theme & layout saved" else "Theme file: write error (see vise.log)")
end

---------------------------------------------------------------------------------------------- language

-- PC language file: scripts\lib\leonida\language.luau returning a table { [English] = translation }
-- or the text of a language.json (a Luau long string). The game cannot read /data on PC.
local LANG_MODULE = "leonida/language"
local NAME_WORDS = { "Leonida", "LeonidaVI", "AlexZero", "goodfeelings" }

-- Jumps from quote / backslash to quote / backslash (string.find), never one character per loop
-- step: VISE stops a tick handler after 120,000 VM steps, and a translated language.json is ~100 KB.
local function json_string(s: string, i: number): (string?, number)
    -- s:sub(i, i) == '"'
    local out = {}
    local j = i + 1
    while j <= #s do
        local k = string.find(s, '["\\]', j)
        if k == nil then
            return nil, #s + 1
        end
        if k > j then
            table.insert(out, string.sub(s, j, k - 1))
        end
        j = k
        local c = string.sub(s, j, j)
        if c == '"' then
            return table.concat(out), j + 1
        else
            local n = string.sub(s, j + 1, j + 1)
            if n == "n" then
                table.insert(out, "\n")
            elseif n == "t" then
                table.insert(out, "\t")
            elseif n == "u" then
                local code = tonumber(string.sub(s, j + 2, j + 5), 16) or 63
                if code < 128 then
                    table.insert(out, string.char(code))
                elseif code < 2048 then
                    table.insert(out, string.char(192 + code // 64, 128 + code % 64))
                else
                    table.insert(out, string.char(224 + code // 4096, 128 + (code // 64) % 64, 128 + code % 64))
                end
                j += 4
            else
                table.insert(out, n)
            end
            j += 2
        end
    end
    return nil, j
end

-- Job worker only: gives the tick back every `every` calls (VM step limit, frame time).
local function pause_every(n: number, every: number)
    if n % every == 0 and L.can_wait() then
        L.wait(0)
    end
end

-- A flat JSON object of strings ({"a": "b", ...}). Returns nil on a syntax error.
local function parse_json_object(s: string): { [string]: string }?
    local map = {}
    local i = string.find(s, "{", 1, true)
    if i == nil then
        return nil
    end
    i += 1
    local count = 0
    while true do
        count += 1
        pause_every(count, 150)
        i = string.find(s, "[^%s,]", i) or (#s + 1)
        local c = string.sub(s, i, i)
        if c == "}" then
            return map
        end
        if c ~= '"' then
            return nil
        end
        local k, ni = json_string(s, i)
        if k == nil then
            return nil
        end
        i = string.find(s, "[^%s]", ni) or (#s + 1)
        if string.sub(s, i, i) ~= ":" then
            return nil
        end
        i = string.find(s, "[^%s]", i + 1) or (#s + 1)
        if string.sub(s, i, i) ~= '"' then
            return nil
        end
        local v, nv = json_string(s, i)
        if v == nil then
            return nil
        end
        map[k] = v
        i = nv
    end
end

local function keeps_names(en: string, tr: string): boolean
    for _, w in ipairs(NAME_WORDS) do
        if string.find(en, w, 1, true) ~= nil and string.find(tr, w, 1, true) == nil then
            return false
        end
    end
    return true
end

-- Job worker ("Language file"): the module is required once, then the JSON text and the map are
-- built with a wait every 150 / 300 entries, so a ~100 KB translation never runs in one tick.
-- Nothing is applied when Language file was switched off meanwhile.
local function language_load()
    local function lang_on(): boolean
        return R.lang == nil or R.lang.value == true
    end
    local function fail(status: string)
        if lang_on() then
            st.lang_status = status
            L.set_translations(nil)
        end
    end
    local ok, mod = pcall(require, LANG_MODULE) -- vise-validate: ignore
    if not ok then
        local msg = tostring(mod)
        if string.find(msg, "missing module", 1, true) or string.find(msg, "could not open", 1, true) then
            fail("no language.luau: English")
        elseif string.find(msg, "size limit", 1, true) then
            fail("language.luau too big: English")
        else
            fail("language.luau is not valid (vise.log)")
            L.log("language.luau: " .. msg)
        end
        return
    end
    local src = mod
    if type(src) == "string" then
        if #src > 1048576 then
            fail("language.luau too big: English")
            return
        end
        src = parse_json_object(src)
        if src == nil then
            fail("language.luau is not valid JSON (vise.log)")
            L.log("language.luau: the text is not a valid JSON object")
            return
        end
    end
    if type(src) ~= "table" then
        fail("language.luau is not valid (vise.log)")
        L.log("language.luau: return a table or a JSON text")
        return
    end
    local map, n, bytes, ignored = {}, 0, 0, 0
    local seen = 0
    for en, tr in pairs(src) do
        seen += 1
        pause_every(seen, 300)
        if type(en) == "string" and type(tr) == "string" and #tr > 0 then
            if #tr > 120 or not keeps_names(en, tr) then
                ignored += 1
            else
                tr = string.gsub(string.gsub(tr, "<", "("), ">", ")")
                map[en] = tr
                n += 1
                bytes += #tr
            end
        end
    end
    if not lang_on() then
        return -- switched off while loading: its on_disable already set English
    end
    if bytes > 131072 then
        fail("language.luau too big: English")
        return
    end
    L.set_translations(map)
    st.lang_status = "texts loaded: " .. tostring(n)
    L.log(string.format("language: %d texts loaded, %d ignored", n, ignored))
end

---------------------------------------------------------------------------------------------- hotkeys

local function combo_button(idx: number): string?
    local c = COMBOS[idx]
    return if c ~= nil then c[2] else nil
end

local function open_combo_button(): string?
    local pad = IN.OPEN_PAD
    if type(pad) == "table" and pad[1] == "RS" then
        return pad[2]
    end
    return nil
end

local function combo_used(idx: number, except_uid: string?): boolean
    for _, h in ipairs(HOTKEYS) do
        if h.row ~= nil and h.row.value == idx then
            return true
        end
    end
    for _, c in ipairs(st.custom) do
        if c.combo == idx and c.uid ~= except_uid then
            return true
        end
    end
    return combo_button(idx) ~= nil and combo_button(idx) == open_combo_button()
end

local function custom_save()
    local out = {}
    for _, c in ipairs(st.custom) do
        table.insert(out, { u = c.uid, c = c.combo, l = c.label })
    end
    L.store_set("hotkeys", out)
end

local function custom_load()
    local t = L.store_get("hotkeys")
    if type(t) ~= "table" then
        return
    end
    for _, e in ipairs(t) do
        if type(e) == "table" and type(e.u) == "string" and type(e.c) == "number" and #st.custom < 6 then
            table.insert(st.custom, { uid = e.u, combo = e.c, label = tostring(e.l or e.u) })
        end
    end
end

local function master_on(): boolean
    return R.hk_master ~= nil and R.hk_master.value == 1
end

-- Square on a row without its own Square action: add / remove a custom hotkey (max 6).
local function alt_handler(row: any)
    local k = row.kind
    if k == "separator" or k == "info" or k == "input" then
        return
    end
    local label = L.row_label(row)
    for i, c in ipairs(st.custom) do
        if c.uid == row.uid then
            table.remove(st.custom, i)
            custom_save()
            L.notify(label .. ": hotkey removed")
            return
        end
    end
    if #st.custom >= 6 then
        L.notify(label .. ": all 6 custom hotkeys taken")
        return
    end
    local free = nil
    for i = 1, COMBO_OFF - 1 do
        if not combo_used(i, nil) then
            free = i
            break
        end
    end
    if free == nil then
        L.notify(label .. ": all 6 custom hotkeys taken")
        return
    end
    table.insert(st.custom, { uid = row.uid, combo = free, label = label, row = row })
    custom_save()
    if master_on() then
        L.notify(label .. ": hotkey " .. COMBOS[free][1])
    else
        L.notify(label .. ": hotkey (turn Hotkeys On in Settings > Hotkeys) " .. COMBOS[free][1])
    end
end

local function hotkey_fire(page_id: string?, target: string?, row: any)
    local r = row
    if r == nil and page_id ~= nil and target ~= nil then
        r = find_row(page_id, target)
    end
    if r == nil then
        L.notify((target or "Hotkey") .. ": not installed")
        return
    end
    press_row(r)
end

local function hotkey_tick()
    if L.is_open() or not pad_down("RS") then
        return
    end
    local open_btn = open_combo_button()
    if master_on() then
        for _, h in ipairs(HOTKEYS) do
            local b = if h.row ~= nil then combo_button(h.row.value) else nil
            if b ~= nil and b ~= open_btn and pad_pressed(b) then
                hotkey_fire(h.page, h.target, nil)
            end
        end
        for _, c in ipairs(st.custom) do
            local b = combo_button(c.combo)
            if b ~= nil and b ~= open_btn and pad_pressed(b) then
                if c.row == nil or c.row.page == nil then
                    c.row = find_uid(c.uid)
                end
                if c.row ~= nil then
                    press_row(c.row)
                else
                    L.notify(c.label .. ": not installed")
                end
            end
        end
    end
end

-- For other sections (VI-Patches > Freecam (R3 + Left)): true when R3 + `button` ("DPAD_LEFT" ...)
-- is the open-menu combo or, with Hotkeys On, a fixed or custom hotkey.
local function r3_button_taken(button: string): boolean
    if open_combo_button() == button then
        return true
    end
    if not master_on() then
        return false
    end
    for _, h in ipairs(HOTKEYS) do
        if h.row ~= nil and combo_button(h.row.value) == button then
            return true
        end
    end
    for _, c in ipairs(st.custom) do
        if combo_button(c.combo) == button then
            return true
        end
    end
    return false
end

---------------------------------------------------------------------------------------------- menu open / close effects

local BLUR_STACK = "HUD_PauseMenu" -- the game's pause-menu blur post-fx (binary-verified stack 0xF4089660)

local function menu_state_tick()
    local open = L.is_open()
    if open ~= st.menu_open then
        st.menu_open = open
        if open then
            -- a new Open menu combo is kept once it opened the menu
            if st.open_pending ~= nil and pad_down(st.open_pending[3]) and pad_down(st.open_pending[4]) then
                L.store_set("openPad", { l = st.open_pending[1], r = st.open_pending[2] })
                st.open_pending = nil
                L.notify("Open menu combo saved")
            end
        elseif st.songs_dirty then
            songs_save() -- songs heard since the last save, written when the menu closes
        end
    end
    -- Layout > Blur. As VISE's ui_kit does: ask first; a blur the game (or another mod) already
    -- plays is left alone (blur_hash = false: not ours, never stopped by us). A refused call is
    -- tried again after 5 s, not every tick.
    local want_blur = open and R.lay_blur ~= nil and R.lay_blur.value
    if want_blur and st.blur_hash == nil and L.time() >= (st.blur_retry or 0) then
        local h = vise.joaat(BLUR_STACK)
        local okq, playing = pcall(vise.native.call, "GRAPHICS::_IS_ANIMPOSTFX_STACKHASH_PLAYING", "u32->b", h)
        if okq and playing == true then
            st.blur_hash = false
        elseif pcall(vise.native.call, "GRAPHICS::_PLAY_ANIMPOSTFX_STACKHASH", "u32->", h) then
            st.blur_hash = h
        else
            st.blur_retry = L.time() + 5
        end
    elseif want_blur and st.blur_hash == false and L.time() >= (st.blur_retry or 0) then
        -- someone else's blur: once it has stopped (e.g. the old version's at a hot reload), ours plays
        st.blur_retry = L.time() + 1
        local okq, playing = pcall(vise.native.call, "GRAPHICS::_IS_ANIMPOSTFX_STACKHASH_PLAYING", "u32->b", vise.joaat(BLUR_STACK))
        if okq and playing == false then
            st.blur_hash = nil
        end
    elseif not want_blur and st.blur_hash ~= nil then
        if st.blur_hash ~= false then
            pcall(vise.native.call, "GRAPHICS::_STOP_ANIMPOSTFX_STACKHASH", "u32->", st.blur_hash)
        end
        st.blur_hash = nil
    end
end

---------------------------------------------------------------------------------------------- search
-- Search from any page (CHANGELOG v0.7): R3 (pad, a short press with no other button) or F3
-- (keyboard) while the menu is open opens "Search results"; its text row runs the search over
-- every page reachable from the Main Menu (static rows; lists built on opening are not walked).

local SEARCH_MAX = 60
local SEARCH_BUTTONS = { "DPAD_UP", "DPAD_DOWN", "DPAD_LEFT", "DPAD_RIGHT", "A", "B", "X", "Y", "LB", "RB", "LT", "RT", "LS" }
local search_page: any = nil

-- Debug > Navigation > Search this page (R3) (misc_v07.luau); looked up every 5 s. Missing = On
-- (its v0.7 default).
local function search_enabled(): boolean
    local r = st.nav_row
    if r == nil and L.time() >= st.nav_search then
        st.nav_search = L.time() + 5
        r = find_row("navigation", "Search this page (R3)")
        st.nav_row = r
    end
    if r == nil then
        return true
    end
    return r.value == true
end

local function search_fill(page: any)
    if page == nil then
        return
    end
    page:clear()
    page:input({
        label = "Search",
        id = "search_text",
        max = 40,
        default = st.search.text,
        help = "Type a word: every menu page is searched; press a result to open its page.",
        value_text = function()
            return if #st.search.text > 0 then st.search.text else nil
        end,
        on_submit = function(text: string)
            st.search.text = text
            local fn = L.shared.search_menu
            if type(fn) == "function" then
                fn(text)
            end
        end,
    })
    if st.search.busy then
        page:info({ label = "Searching", value = "..." })
        return
    end
    local res = st.search.results
    if res == nil then
        return
    end
    if #res.here + #res.elsewhere == 0 then
        page:info({ label = "No matches", help = "Nothing in the menu has \"" .. st.search.text .. "\" in its name." })
        return
    end
    local function add(hit: any, i: number)
        local function go()
            if L.get_page(hit.page) == nil then
                L.menu_notice("Page not found")
                return
            end
            L.open_page(hit.page)
            if type(L.select_row) == "function" then
                pcall(L.select_row, hit.row)
            end
        end
        page:action({
            label = hit.title .. " > " .. hit.label,
            id = "hit" .. tostring(i),
            instant = true,
            help = "Opens " .. hit.title .. ".",
            on_select = go,
            on_alt = go,
        })
    end
    if #res.here > 0 then
        page:separator("On this page")
        for i, hit in ipairs(res.here) do
            add(hit, i)
        end
    end
    if #res.elsewhere > 0 then
        page:separator("Elsewhere in the menu")
        for i, hit in ipairs(res.elsewhere) do
            add(hit, 1000 + i)
        end
    end
end

-- Job worker (waits a tick every 150 rows: the menu has ~1,800 rows).
local function search_run(text: string)
    local q = string.lower((string.gsub(text or "", "^%s*(.-)%s*$", "%1")))
    if #q < 2 then
        L.menu_notice("Type at least 2 letters")
        return
    end
    st.search.busy = true
    st.search.results = nil
    search_fill(search_page)
    local here, elsewhere = {}, {}
    local walked = 0
    -- the walk runs in pcall so an error (a row's label function, the VM step limit) never leaves
    -- the page stuck on "Searching"
    local from = st.search.from
    local ok_walk, err_walk = pcall(function()
        local seen: { [string]: boolean } = { search_results = true, main = true }
        local queue = { "main" }
        if type(from) == "string" and from ~= "main" and from ~= "search_results" then
            seen[from] = true
            table.insert(queue, 1, from)
        end
        local qi, steps = 1, 0
        while qi <= #queue and qi <= 400 do
            local pid = queue[qi]
            qi += 1
            local page = L.get_page(pid)
            if page ~= nil then
                local rows = table.clone(page:rows_list())
                for _, r in ipairs(rows) do
                    steps += 1
                    if steps % 150 == 0 and L.can_wait() then
                        L.wait(0)
                    end
                    local o = r.opts or {}
                    if r.kind == "submenu" and type(o.target) == "string" and not seen[o.target] then
                        seen[o.target] = true
                        table.insert(queue, o.target)
                    end
                    if r.kind ~= "separator" and o.visible ~= false then
                        local label = L.row_label(r)
                        local lt = L.tr(label)
                        if string.find(string.lower(label), q, 1, true) ~= nil or string.find(string.lower(lt), q, 1, true) ~= nil then
                            local hit = { page = pid, title = L.tr(page.title or pid), label = lt, row = r }
                            if pid == from then
                                if #here < SEARCH_MAX then
                                    table.insert(here, hit)
                                end
                            elseif #elsewhere < SEARCH_MAX then
                                table.insert(elsewhere, hit)
                            end
                        end
                    end
                end
            end
        end
        walked = qi - 1
    end)
    st.search.busy = false
    st.search.results = { here = here, elsewhere = elsewhere }
    search_fill(search_page)
    if not ok_walk then
        L.log("search failed: " .. L.err_text(err_walk))
        L.menu_notice("Search stopped early (see vise.log)")
    end
    L.log(string.format("search '%s': %d here, %d elsewhere, %d pages", q, #here, #elsewhere, walked))
end

local function search_menu(text: string)
    if L.can_wait() then
        search_run(text)
    elseif not L.run("Search", search_run, text) then
        L.menu_notice("Busy: Search is still running")
    end
end

-- Opens Search results for the page `from` (nil = the page on top).
local function open_search(from: string?)
    local f = from or L.current_page()
    if f == "search_results" then
        f = st.search.from
    end
    st.search.from = f
    st.search.results = nil
    L.open_page("search_results", { from = f })
end

local function search_key_tick()
    local open = L.is_open()
    -- a text box is open (Search's own, Spawn by name ...): R3 / F3 must not push a page under it
    if open and type(L.state) == "table" and L.state.textbox ~= nil then
        open = false
    end
    local r3 = st.r3
    if pad_down("RS") then
        if not r3.down then
            r3.down = true
            r3.used = not open -- the open combo starts with R3 held while the menu is closed
            r3.at = L.time()
        end
        if not r3.used then
            for _, b in ipairs(SEARCH_BUTTONS) do
                if pad_down(b) then
                    r3.used = true
                    break
                end
            end
        end
    elseif r3.down then
        r3.down = false
        if open and not r3.used and L.time() - r3.at < 0.8 and L.current_page() ~= "search_results" and search_enabled() then
            open_search(nil)
        end
    end
    if open and key_pressed("F3") and L.current_page() ~= "search_results" and search_enabled() then
        open_search(nil)
    end
end

---------------------------------------------------------------------------------------------- Leonida Player (PC)
-- v0.7 plays MP3s from /data/leonida/player through the PS5 loader helper. PC: VISE 0.9.0
-- vise.audio.play_at plays .wav / .opus files (Windows' own Opus decoder, at most 4 MiB and three
-- minutes a file) and vise.gameui.radio.station_add puts a named station on the radio wheel. VISE has
-- no folder listing, so the files are listed in an optional module scripts\lib\leonida\player.luau:
--   return {
--       files = { "song1.opus", "song2.wav" },                          -- the Leonida Player list
--       stations = { { name = "My Station", files = { "a.opus" } } },   -- folder stations
--   }
-- (a plain list of names is the Leonida Player list). Names are files under scripts\lib\leonida\player\.
-- Without "files" the Leonida Player plays every station's files. Script tick only.
local PL: any = {
    DIR = "lib/leonida/player/",
    lists = {}, -- [1] = Leonida Player, [2..] = folder stations: { name, files = { path } }
    skipped = 0, -- names that are not .wav / .opus
    loaded = false,
    status = "no list",
    list = 1, -- the list playing
    order = {}, -- play order: indices into the list's files
    pos = 0, -- position in order (0 = none yet)
    id = nil, -- vise.audio sound id
    on = false, -- Play / pause: the user wants sound
    fails = 0,
    poll = 0,
    -- when the song (re)starts after Volume / Next / Previous: play_at has no live volume, and it
    -- reads and decodes the whole file on the script tick, so quick presses start one song only
    restart_at = nil,
    wheel = {}, -- list index -> station id on the radio wheel
    wheel_try = 0,
    auto = nil, -- list index started by tuning to its wheel station
    tuned = nil, -- list index of the wheel station tuned at the last check
    tune_at = 0,
    move_at = 0,
}

function PL.file_ok(f: any): string?
    if type(f) ~= "string" or #f == 0 or #f > 100 or string.find(f, "..", 1, true) ~= nil then
        return nil
    end
    local ext = string.lower(string.match(f, "%.(%w+)$") or "")
    if ext ~= "wav" and ext ~= "opus" then
        PL.skipped += 1
        return nil
    end
    return PL.DIR .. string.gsub(f, "\\", "/")
end

function PL.add_files(into: { string }, src: any)
    if type(src) ~= "table" then
        return
    end
    for _, f in ipairs(src) do
        local p = PL.file_ok(f)
        if p ~= nil and #into < 500 then
            table.insert(into, p)
        end
    end
end

-- Reads the list module (require caches it: VISE reloads the menu when the watched file changes).
function PL.load()
    PL.loaded = true
    PL.skipped = 0
    local lists = { { name = "Leonida Player", files = {} } }
    local ok, mod = pcall(require, "leonida/player") -- vise-validate: ignore
    if ok and type(mod) == "table" then
        if type(mod.stations) == "table" then
            for _, s in ipairs(mod.stations) do
                if type(s) == "table" and type(s.name) == "string" and #s.name > 0 and #lists < 17 then
                    local e = { name = string.sub(s.name, 1, 40), files = {} }
                    PL.add_files(e.files, s.files)
                    if #e.files > 0 then
                        table.insert(lists, e)
                    end
                end
            end
        end
        PL.add_files(lists[1].files, if type(mod.files) == "table" then mod.files else mod)
        if #lists[1].files == 0 then
            for i = 2, #lists do
                for _, p in ipairs(lists[i].files) do
                    table.insert(lists[1].files, p)
                end
            end
        end
    end
    PL.lists = lists
    local n = #lists[1].files
    PL.status = if n == 0 then "no files" else tostring(n) .. (if n == 1 then " file" else " files")
    if #lists > 1 then
        PL.status ..= ", " .. tostring(#lists - 1) .. " stations"
    end
    if PL.skipped > 0 then
        PL.status ..= ", " .. tostring(PL.skipped) .. " skipped (not .wav / .opus)"
    end
end

function PL.files(): { string }
    if not PL.loaded then
        PL.load()
    end
    local l = PL.lists[PL.list]
    return if l ~= nil then l.files else {}
end

function PL.reorder(keep: number?)
    local n = #PL.files()
    local o = {}
    for i = 1, n do
        o[i] = i
    end
    if R.pl_shuffle ~= nil and R.pl_shuffle.value then
        for i = n, 2, -1 do
            local j = math.random(1, i)
            o[i], o[j] = o[j], o[i]
        end
    end
    PL.order = o
    PL.pos = 0
    if keep ~= nil then
        for i, v in ipairs(o) do
            if v == keep then
                -- the song playing stays first
                o[i], o[1] = o[1], o[i]
                PL.pos = 1
                break
            end
        end
    end
end

function PL.current(): string?
    local fi = PL.order[PL.pos]
    return if fi ~= nil then PL.files()[fi] else nil
end

function PL.halt()
    if PL.id ~= nil then
        pcall(vise.audio.stop, PL.id)
    end
    PL.id = nil
end

-- Starts the song at PL.pos (from its beginning: VISE has no seek).
function PL.start(): boolean
    PL.halt()
    local f = PL.current()
    if f == nil then
        PL.fails += 1
        return false
    end
    local vol = if R.pl_vol ~= nil then R.pl_vol.value / 100 else 1
    local x, y, z = L.coords()
    local ok, id = pcall(vise.audio.play_at, f, x or 0, y or 0, z or 0, { volume = math.clamp(vol, 0, 4), near = 20000, far = 40000 })
    if ok and type(id) == "number" then
        PL.id = id
        PL.fails = 0
        return true
    end
    PL.fails += 1
    L.log_once("player|" .. f, "player: cannot play " .. f)
    return false
end

function PL.step(dir: number)
    local n = #PL.order
    if n ~= #PL.files() then
        PL.reorder(nil)
        n = #PL.order
    end
    if n == 0 then
        return
    end
    if PL.pos == 0 then
        PL.pos = if dir > 0 then 1 else n
    else
        PL.pos = ((PL.pos - 1 + dir) % n) + 1
    end
    if PL.on then
        PL.halt()
        PL.restart_at = L.time() + 0.4
    end
end

function PL.play(list: number?)
    if list ~= nil and list ~= PL.list then
        PL.list = list
        PL.reorder(nil)
    end
    if #PL.files() == 0 then
        L.notify("Leonida Player: no files. List .wav / .opus files in scripts\\lib\\leonida\\player.luau")
        return
    end
    if #PL.order ~= #PL.files() then
        PL.reorder(nil)
    end
    if PL.pos == 0 then
        PL.pos = 1
    end
    PL.on = true
    PL.restart_at = nil
    PL.fails = 0
    if not PL.start() then
        PL.poll = 0 -- the tick tries the next file
    end
end

function PL.stop()
    PL.on = false
    PL.auto = nil
    PL.restart_at = nil
    PL.halt()
end

-- Rescan: everything off the wheel now; the list is read again and the stations come back on a
-- later tick (PL.tick -> wheel_sync, at least 1 s after the removal).
function PL.rescan()
    PL.stop()
    PL.wheel_remove(nil)
    PL.loaded = false
    PL.tuned = nil
    PL.list = 1
    PL.order = {}
    PL.pos = 0
    PL.wheel_try = L.time() + 1
end

function PL.song_name(): string
    local f = PL.current()
    if f == nil then
        return "-"
    end
    return (string.gsub(string.match(f, "([^/]+)$") or f, "%.%w+$", ""))
end

-- Radio wheel: list 1 with "Leonida Player on the wheel", lists 2.. with "Folder stations on the wheel".
function PL.wheel_wanted(i: number): boolean
    if i == 1 then
        return R.pl_wheel ~= nil and R.pl_wheel.value
    end
    return R.pl_folders ~= nil and R.pl_folders.value
end

function PL.wheel_remove(only: number?)
    for i, sid in pairs(PL.wheel) do
        if only == nil or i == only or (only == 2 and i > 1) then
            if type(vise.gameui) == "table" and type(vise.gameui.radio) == "table" then
                local ok, done, why = pcall(vise.gameui.radio.station_remove, sid)
                if not ok or done ~= true then
                    L.log("player: station remove deferred: " .. tostring(why))
                end
            end
            PL.wheel[i] = nil
        end
    end
end

function PL.wheel_sync()
    if not PL.loaded then
        PL.load()
    end
    local need = false
    for i = 1, #PL.lists do
        if PL.wheel_wanted(i) and PL.wheel[i] == nil then
            need = true
        end
    end
    if not need or L.time() < PL.wheel_try or not gameui_ready() or type(vise.gameui.radio) ~= "table" then
        return
    end
    PL.wheel_try = L.time() + 5
    for i, l in ipairs(PL.lists) do
        if PL.wheel_wanted(i) and PL.wheel[i] == nil then
            local ok, sid, why = pcall(vise.gameui.radio.station_add, l.name, nil)
            if ok and type(sid) == "number" then
                PL.wheel[i] = sid
                L.log("player: station on the wheel: " .. l.name)
            else
                L.log_once("player|wheel", "player: station refused: " .. tostring(if ok then why else sid))
                return
            end
        end
    end
end

function PL.tick()
    local now = L.time()
    if (R.pl_wheel ~= nil and R.pl_wheel.value) or (R.pl_folders ~= nil and R.pl_folders.value) then
        PL.wheel_sync()
    end
    -- tuned to one of our wheel stations: play its list (matched by the station's name)
    if next(PL.wheel) ~= nil and now >= PL.tune_at then
        PL.tune_at = now + 1
        local h = player_station()
        local hit: number? = nil
        if h ~= 0 and h ~= OFF_STATION then
            local nm = station_name(h)
            for i in pairs(PL.wheel) do
                if PL.lists[i] ~= nil and PL.lists[i].name == nm then
                    hit = i
                end
            end
        end
        -- only on a change, so Play / pause still pauses while the station stays tuned
        if hit ~= PL.tuned then
            PL.tuned = hit
            if hit ~= nil then
                PL.play(hit)
                PL.auto = hit
            elseif PL.auto ~= nil then
                PL.stop()
            end
        end
    end
    if PL.restart_at ~= nil and now >= PL.restart_at then
        PL.restart_at = nil
        if PL.on then
            PL.start()
        end
    end
    if PL.on and PL.restart_at == nil and now >= PL.poll then
        PL.poll = now + 0.5
        local n = #PL.order
        if PL.fails >= math.max(n, 1) then
            PL.stop()
            L.notify("Leonida Player: none of the files would play (.wav / .opus, at most 4 MiB and 3 min)")
            return
        end
        local okp, still = pcall(vise.audio.playing, PL.id or -1)
        if PL.id == nil or not (okp and still == true) then
            -- song over (or it would not play): the next one
            PL.pos = (PL.pos % math.max(n, 1)) + 1
            PL.start()
        elseif now >= PL.move_at then
            -- the sound follows the player (it is heard at full volume anywhere: near = 20 km)
            PL.move_at = now + 1
            local x, y, z = L.coords()
            if x ~= nil then
                pcall(vise.audio.move, PL.id, x, y, z)
            end
        end
    end
end

---------------------------------------------------------------------------------------------- pages

local function na(text: string, value: string?): any
    local shown = value or "PS5 only"
    return { enabled = false, disabled_text = "Not available on PC: " .. text, value_text = function()
        return shown
    end }
end

local function merge(a: any, b: any): any
    local t = table.clone(a)
    for k, v in pairs(b) do
        t[k] = v
    end
    return t
end

-- Row icon: spec_v07 gives 32-bit icon hashes; the core may map them to glyphs (L.icon). Without
-- that map no icon is drawn (LOOK.md: only rows with opts.icon show one).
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

local GFX_WHY = "the PS5 menu draws the game's GFx textures inside its GFx menu movie; the VISE overlay cannot show them"

local function build_debug()
    local dbg = L.page("debug", "Debug Menu")
    dbg:submenu("Preview", "dbg_preview", { help = "Every row type of the menu, to try the look and the controls." })
    dbg:submenu("Notification Menu", "notifications", { help = "The game's own message surfaces with our own text." })
    dbg:submenu("ESP", "esp", { help = "Boxes, lines and skeletons over the NPCs around you." })
    dbg:separator("Media")
    dbg:submenu("Sounds", "dbg_sounds", { help = "Frontend UI sounds of the game." })
    dbg:submenu("Textures", "dbg_textures", na(GFX_WHY))
    dbg:submenu("Navigation", "navigation", {
        icon = icon(0x7c030a11),
        icon_hash = 0x7c030a11,
        help = "Menu behaviour: remember submenu rows, page search, button hints.",
    })

    -- Preview (UI kit rows, no game effect)
    local pv = L.page("dbg_preview", "Preview")
    pv:separator("Toggles")
    local t1 = pv:toggle({ label = "Toggle", default = false, keep_on_disable_all = true, help = "A toggle row (no game effect)." })
    local t2 = pv:toggle({ label = "Toggle (on by default)", default = true, keep_on_disable_all = true, help = "A toggle that starts on (no game effect)." })
    pv:separator("Sliders")
    local s1 = pv:slider({ label = "Int slider", min = 0, max = 100, step = 5, default = 50, help = "Left / Right: steps of 5." })
    local s2 = pv:slider({ label = "Float slider", min = 0, max = 100, step = 5, default = 25, fmt = "%.1f", help = "A fractional slider." })
    local s3 = pv:slider({ label = "Signed slider", min = -10, max = 10, step = 1, default = 0, help = "Below and above zero." })
    pv:separator("Lists")
    local l1 = pv:list({ label = "List", items = { "Low", "Medium", "High", "Ultra" }, default = 2, help = "A list row." })
    pv:separator("Other")
    pv:action({
        label = "Action (plays a sound)",
        instant = true,
        help = "An action row. PC: the game's frontend sounds cannot be played from a script, so it shows a toast.",
        on_select = function()
            L.notify("Action (plays a sound)")
        end,
    })
    pv:submenu("Sub Menu", "dbg_sub_menu", { help = "A nested page." })
    pv:info({ label = "Info", value = "v0.7", help = "An info row." })
    pv:action({
        label = "Reset preview values",
        instant = true,
        on_select = function()
            L.set(t1, false)
            L.set(t2, true)
            L.set(s1, 50)
            L.set(s2, 25)
            L.set(s3, 0)
            L.set(l1, 2)
            L.menu_notice("Preview values reset")
        end,
    })

    local sub = L.page("dbg_sub_menu", "Sub Menu")
    sub:toggle({ label = "Nested toggle", default = false, keep_on_disable_all = true, help = "A row on a nested page (no game effect)." })
    sub:info({ label = "Depth", value = "2" })

    -- Textures: GFx browsers, PS5 only (the pages exist so every link has a target)
    local tex = L.page("dbg_textures", "Textures")
    tex:submenu("Blips", "dbg_blips", na("GFx texture browser (PS5 GFx movie)"))
    tex:submenu("Images", "dbg_images", na("GFx image browser (img:// textures in the PS5 GFx movie)"))
    tex:submenu("Animated", "dbg_animated", na("GFx animated blip browser (PS5 GFx movie)"))
    for _, p in ipairs({ { "dbg_blips", "Blips" }, { "dbg_images", "Images" }, { "dbg_animated", "Animated" } }) do
        L.page(p[1], p[2]):info(merge(na(GFX_WHY), { label = "GFx textures" }))
    end

    -- Sounds: the game's frontend sounds go through audio sound-set natives that have no audited
    -- 1.0.2.1 signature yet (tools/ragetools-pr-patches.json); a wrong call can crash the game.
    local snd = L.page("dbg_sounds", "Sounds")
    snd:info({
        label = "Frontend sounds",
        value = "not on PC yet",
        help = "GTA VI 1.0.2.1 plays UI sounds through audio sound sets whose script natives are not audited yet; a wrong call could crash the game, so nothing is played.",
    })
end

local function build_notifications()
    local nt = L.page("notifications", "Notification Menu")
    nt:separator("Help (top left)")
    nt:action({
        label = "Help text",
        instant = true,
        help = "Shows a help box top left with our own text.",
        on_select = function()
            game_notice("tip", "", L.tr("Leonida help text ~BLIP_EMOJI_THUMBS_UP~~n~Press ~INPUT_FRONTEND_ACCEPT~ ~o~orange~s~ ~b~bold~b~"), nil)
        end,
    })
    nt:action({
        label = "Help text, timed 10 s",
        instant = true,
        help = "Help box that disappears after 10 s.",
        on_select = function()
            game_notice("tip", "", L.tr("Leonida timed help: 10 s ~BLIP_EMOJI_FIRE~"), 10)
        end,
    })
    nt:separator("Feed (right)")
    nt:action({
        label = "Ticker",
        instant = true,
        help = "Feed message with our own text.",
        on_select = function()
            game_notice("toast", "", L.tr("Leonida ticker: our own text in the game feed"), 6)
        end,
    })
    nt:action({
        label = "Toast",
        instant = true,
        help = "Feed toast with a title and a second line.",
        on_select = function()
            game_notice("toast", L.tr("Leonida toast"), L.tr("Second line ~INPUT_FRONTEND_ACCEPT~ ~BLIP_EMOJI_FIRE~"), 6)
        end,
    })
    nt:action({
        label = "Toast, skinny",
        instant = true,
        help = "One-line toast.",
        on_select = function()
            game_notice("toast", L.tr("Leonida toast"), "", 5)
        end,
    })
    nt:action({
        label = "Toast, special",
        instant = true,
        help = "PC: the game's card notice.",
        on_select = function()
            game_notice("card", L.tr("Leonida toast"), L.tr("Second line ~INPUT_FRONTEND_ACCEPT~ ~BLIP_EMOJI_FIRE~"), 6)
        end,
    })
    nt:separator("Centre")
    nt:action({
        label = "Game update banner",
        instant = true,
        help = "Centre banner.",
        on_select = function()
            game_notice("banner", L.tr("Leonida game update banner"), "", 5)
        end,
    })
    nt:action({
        label = "Central message",
        instant = true,
        help = "Big centre message.",
        on_select = function()
            game_notice("big", L.tr("Central message"), L.tr("Central message with our own text"), 5)
        end,
    })
    nt:separator("Bottom")
    nt:action({
        label = "Objective text",
        instant = true,
        help = "The game's objective line at the bottom.",
        on_select = function()
            local text = string.gsub(string.gsub(L.tr("Leonida objective: ~o~our own text~s~ at the bottom"), "~[%w_]+~", ""), "%s+", " ")
            local ok, id = pcall(vise.native.call, "VISE::_SHOW_OBJECTIVE", "buf,i32->u32", words(text), 8000)
            if ok and type(id) == "number" and id ~= 0 then
                st.objective = id
            else
                L.notify("Not possible right now")
            end
        end,
    })
    nt:separator("Clear")
    nt:action({
        label = "Clear help and objective",
        instant = true,
        help = "Clears our help boxes, notices and the objective line.",
        on_select = function()
            clear_notices()
            L.menu_notice("Cleared")
        end,
    })
end

local function build_radio()
    local rp = L.page("radio", "Radio Menu", {
        on_tick = function()
            radio_refresh(false)
        end,
        on_open = function()
            radio_refresh(true)
        end,
    })
    -- v0.7: Radio Menu is a row of Game Mods Menu (misc_v07.luau), not of the Main Menu
    rp:info({
        label = "Station",
        value_text = function()
            return st.radio.name
        end,
    })
    rp:info({
        label = "Track",
        value_text = function()
            return st.radio.song
        end,
    })
    rp:info({
        label = "Artist",
        value_text = function()
            return st.radio.artist
        end,
    })
    rp:info({
        label = "Time",
        value_text = function()
            return st.radio.time
        end,
    })
    rp:submenu("Controls", "radio_controls")
    rp:submenu("Stations & songs", "radio_stations")
    rp:submenu("Options", "radio_options")
    local ps5 = "the AirPlay receiver runs in the PS5 loader helper"
    rp:submenu("AirPlay", "radio_airplay", na(ps5))
    rp:submenu("Leonida Player", "radio_player", { help = "PC: plays .wav / .opus files listed in scripts\\lib\\leonida\\player.luau (no MP3 / FLAC: convert them to .opus)." })

    local rc = L.page("radio_controls", "Controls", {
        on_open = function()
            radio_refresh(true)
        end,
        on_tick = function()
            radio_refresh(false)
        end,
    })
    rc:action({
        label = function()
            return if st.radio.name ~= "Radio is off" then "Radio on" else "Radio off"
        end,
        id = "Radio on",
        instant = true,
        help = "Turns the radio on / off.",
        on_select = function()
            local ped = L.ped()
            if ped == nil then
                return
            end
            local veh = L.vehicle(ped)
            if radio_is_on() then
                if veh ~= nil then
                    pcall(vise.native.call, "AUDIO::_TURN_ENTITY_RADIO_OFF", "h,b->b", veh, true)
                end
                pcall(vise.native.call, "AUDIO::_TURN_PLAYER_RADIO_OFF", "b->", true)
            else
                if veh ~= nil then
                    pcall(vise.native.call, "AUDIO::_TURN_ENTITY_RADIO_ON", "h,b->b", veh, true)
                end
                pcall(vise.native.call, "AUDIO::_TURN_PLAYER_RADIO_ON", "b->b", true)
                if st.last_station ~= 0 and st.last_station ~= OFF_STATION and player_station() == 0 then
                    tune(st.last_station)
                end
            end
            radio_refresh(true)
        end,
    })
    rc:action({
        label = "Next station",
        instant = true,
        on_select = function()
            step_station(1)
        end,
    })
    rc:action({
        label = "Previous station",
        instant = true,
        on_select = function()
            step_station(-1)
        end,
    })
    rc:action({
        label = "Skip track",
        instant = true,
        help = "Skips the current song.",
        on_select = function()
            local h = player_station()
            if h == 0 or h == OFF_STATION then
                L.notify("Radio is off")
                return
            end
            local _, d = track_times(h)
            local done = false
            if d ~= nil and d > 2 then
                local ok, r = pcall(vise.native.call, "AUDIO::_SKIP_RADIO_CURRENT_TRACK_TO_TIME", "u32,f32->b", h, d - 1)
                done = ok and r ~= false
            end
            if not done then
                pcall(vise.native.call, "AUDIO::SKIP_RADIO_FORWARD", "->")
            end
            radio_refresh(true)
        end,
    })
    rc:action({
        label = "Previous track",
        instant = true,
        help = "PC: starts the current song again.",
        on_select = function()
            local h = player_station()
            if h == 0 or h == OFF_STATION then
                L.notify("Radio is off")
                return
            end
            pcall(vise.native.call, "AUDIO::_SKIP_RADIO_CURRENT_TRACK_TO_TIME", "u32,f32->b", h, 0)
            radio_refresh(true)
        end,
    })
    rc:action({
        label = "Forward 30 seconds",
        instant = true,
        on_select = function()
            local h = player_station()
            if h == 0 or h == OFF_STATION then
                L.notify("Radio is off")
                return
            end
            local ok, r = pcall(vise.native.call, "AUDIO::_SKIP_RADIO_STATION_FORWARD", "u32,f32->b", h, 30)
            L.log(string.format("radio: skip %d s on %x -> %s", 30, h, tostring(if ok then r else "error")))
            radio_refresh(true)
        end,
    })

    local rs = L.page("radio_stations", "Stations & songs")
    rs:submenu("Stations", "radio_station_list", { help = "Every radio station: press to tune." })
    rs:submenu("Songs of this station", "radio_song_list", { param = "station", help = "Songs you have heard on this station: press to play." })
    rs:submenu("Songs of all stations", "radio_song_list", { param = "all", help = "Every song you have heard on the radio: press to play." })

    L.page("radio_station_list", "Stations", {
        on_open = function(page: any)
            page:clear()
            local n = station_count()
            if n == 0 then
                page:info({ label = "No stations" })
                return
            end
            for i = 0, n - 1 do
                local h = station_at(i)
                if h ~= 0 and h ~= OFF_STATION then
                    page:action({
                        label = station_name(h),
                        id = string.format("st%08x", h),
                        instant = true,
                        value_text = function()
                            return if st.radio.station == h then "on" else nil
                        end,
                        on_select = function()
                            if tune(h) then
                                L.notify(station_name(h))
                            end
                            radio_refresh(true)
                        end,
                    })
                end
            end
        end,
    })

    L.page("radio_song_list", "Songs", {
        on_open = function(page: any, param: any)
            page:clear()
            local only = nil
            if param == "station" then
                only = player_station()
            end
            local n = 0
            for i = #st.songs, 1, -1 do
                local e = st.songs[i]
                if only == nil or e.s == only then
                    n += 1
                    local label = if e.a ~= nil and #e.a > 0 then e.n .. " - " .. e.a else e.n
                    page:action({
                        label = label,
                        id = song_key(e.s, e.t),
                        instant = true,
                        help = station_name(e.s),
                        on_select = function()
                            pcall(vise.native.call, "AUDIO::_FORCE_RADIO_STATION_TRACK", "u32,u32->", e.s, e.t)
                            if player_station() ~= e.s then
                                tune(e.s)
                            end
                            L.log(string.format("radio: play %s (track %x) on %x", e.n, e.t, e.s))
                            L.notify(label)
                        end,
                    })
                end
            end
            if n == 0 then
                page:info({
                    label = if only ~= nil then "No songs on this station" else "No songs",
                    help = "PC: songs are listed once you have heard them on the radio.",
                })
            end
        end,
    })

    local ro = L.page("radio_options", "Options")
    R.radio_foot = ro:toggle({
        label = "Radio on foot (headphones)",
        help = "The radio keeps playing on foot (the last station, from your ped).",
        on_enable = function()
            st.foot_radio_station = 0
            st.foot_radio_at = 0
        end,
        on_disable = function()
            local ped = L.ped()
            if ped ~= nil and st.foot_radio_station ~= 0 then
                pcall(vise.native.call, "AUDIO::_TURN_ENTITY_RADIO_OFF", "h,b->b", ped, true)
            end
            st.foot_radio_station = 0
        end,
    })
    R.pl_vol = ro:slider({
        label = "Volume (%)",
        min = 0,
        max = 400,
        step = 10,
        default = 100,
        unit = " %",
        help = "Leonida Player and folder stations volume (100 % = the file as it is, at most 400 %). PC: the song starts again with the new volume.",
        on_change = function()
            if PL.on then
                PL.restart_at = L.time() + 0.7
            end
        end,
    })
    R.pl_folders = ro:toggle({
        label = "Folder stations on the wheel",
        help = "PC: one radio-wheel station per entry of stations = { { name = ..., files = { ... } } } in scripts\\lib\\leonida\\player.luau; tune to it to play its files.",
        on_enable = function()
            PL.wheel_try = 0
        end,
        on_disable = function()
            if PL.auto ~= nil and PL.auto > 1 then
                PL.stop()
            end
            PL.wheel_remove(2)
        end,
    })
    ro:action({
        label = "Rescan folder stations",
        instant = true,
        help = "Takes the stations off the wheel and reads scripts\\lib\\leonida\\player.luau again (VISE also reloads the menu when that file changes).",
        value_text = function()
            if not PL.loaded then
                return nil
            end
            return PL.status
        end,
        on_select = function()
            PL.rescan()
            L.menu_notice("Rescanning")
        end,
    })

    local ap = L.page("radio_airplay", "AirPlay")
    ap:toggle(merge(na(ps5), { label = "AirPlay station on the wheel" }))
    ap:action(merge(na(ps5), { label = "AirPlay: play / pause" }))
    ap:toggle(merge(na(ps5), { label = "AirPlay: auto pause" }))
    local lp = L.page("radio_player", "Leonida Player", {
        on_open = function()
            if not PL.loaded then
                PL.load()
            end
        end,
    })
    local files_help = " PC: .wav / .opus files under scripts\\lib\\leonida\\player\\, listed in scripts\\lib\\leonida\\player.luau (return { files = { \"song.opus\" } }). No MP3 / FLAC on PC: convert them to .opus (at most 4 MiB and 3 min each)."
    R.pl_wheel = lp:toggle({
        label = "Leonida Player on the wheel",
        help = "Puts a \"Leonida Player\" station on the radio wheel; tune to it to play the list." .. files_help,
        on_enable = function()
            PL.wheel_try = 0
        end,
        on_disable = function()
            if PL.auto == 1 then
                PL.stop()
            end
            PL.wheel_remove(1)
        end,
    })
    lp:action({
        label = "Play / pause",
        instant = true,
        help = "Plays the list from the menu. PC: pause stops the song; play starts it again from the beginning (VISE cannot seek)." .. files_help,
        value_text = function()
            if PL.on then
                return PL.song_name()
            end
            return if PL.loaded then PL.status else nil
        end,
        on_select = function()
            if PL.on then
                PL.stop()
            else
                PL.auto = nil
                PL.play(nil)
            end
        end,
    })
    lp:action({
        label = "Next song",
        instant = true,
        help = "The next file of the list.",
        on_select = function()
            PL.step(1)
            L.menu_notice(PL.song_name())
        end,
    })
    lp:action({
        label = "Previous song",
        instant = true,
        help = "The previous file of the list.",
        on_select = function()
            PL.step(-1)
            L.menu_notice(PL.song_name())
        end,
    })
    R.pl_shuffle = lp:toggle({
        label = "Shuffle",
        help = "Plays the list in a random order (the song playing stays).",
        keep_on_disable_all = true,
        on_change = function()
            PL.reorder(PL.order[PL.pos])
        end,
    })
end

-- TV Menu (Game Mods Menu > TV Menu): personal M3U channels on in-game TVs. The PS5 loader helper
-- fetches and decodes the streams; VISE cannot put a video on the game's TV render target.
local function build_tv()
    local tv = L.page("tv", "TV Menu")
    local why = "personal TV channels: M3U streams fetched and decoded by the PS5 loader helper (Put .m3u in mods/tv/m3u)"
    tv:info(merge(na(why), { label = "Television" }))
    tv:list(merge(na(why), { label = "Game channel", items = { "Game" }, default = 1 }))
    tv:toggle(merge(na(why), { label = "Custom TV" }))
    tv:submenu("M3U channels", "tv", na(why))
    tv:submenu("All channels", "tv", na(why))
    tv:submenu("Custom videos (experimental)", "tv", na(why))
    tv:action(merge(na(why), { label = "Reload playlist" }))
end

local function build_layout()
    local p = L.page("set_layout", "Layout")
    local function on_change()
        apply_layout()
    end
    p:separator("Size")
    R.lay_scale = p:slider({ label = "Menu scale", min = 80, max = 150, step = 5, default = 100, unit = " %", on_change = on_change, help = "Overall menu scale (%)." })
    R.lay_width = p:slider({ label = "Menu width", min = 560, max = 1000, step = 20, default = 600, on_change = on_change, help = "Menu width (600 = the PC menu's own width)." })
    R.lay_rows = p:slider({ label = "Max visible options", min = 6, max = 19, step = 1, default = 11, on_change = on_change, help = "Rows visible before scrolling." })
    R.lay_header = p:slider({ label = "Header height", min = 70, max = 300, step = 10, default = 140, on_change = on_change, help = "Header (title) height." })
    R.lay_row = p:slider({ label = "Row height", min = 44, max = 80, step = 2, default = 52, on_change = on_change, help = "Row height." })
    R.lay_radius = p:slider({ label = "Corner radius", min = 0, max = 40, step = 2, default = 8, on_change = on_change, help = "Rounded corners of the header top and the footer bottom." })
    p:separator("Position")
    R.lay_anchor = p:list({ label = "Anchor", items = { "Right", "Centre", "Left" }, default = 1, on_change = on_change, help = "Screen side the menu sits on (v0.7: right)." })
    R.lay_hoff = p:slider({ label = "Horizontal offset", min = -1600, max = 1600, step = 20, default = 0, fast_step = 100, on_change = on_change, help = "Horizontal shift from the anchor (1080p pixels)." })
    R.lay_voff = p:slider({ label = "Vertical offset", min = -260, max = 1200, step = 10, default = 0, fast_step = 50, on_change = on_change, help = "Vertical shift (1080p pixels)." })
    p:separator("Show")
    local function show(key: string, label: string, help: string, default: boolean?)
        R[key] = p:toggle({ label = label, default = default ~= false, keep_on_disable_all = true, help = help, on_change = on_change })
    end
    show("lay_images", "Header images", "Crocodile and palm pictures in the header and footer.")
    show("lay_link", "Link text", "The https://goodfeelings.cc line under the title.")
    show("lay_footer", "Footer", "Show the footer (Ported By Tunczzzz).")
    show("lay_scrollbar", "Scrollbar", "Show the scrollbar on long pages.")
    show("lay_icons", "Row icons", "Row icons (rows that have one).")
    show("lay_version", "Version text", "Show the version text.")
    show("lay_blur", "Blur", "Blur the game behind the menu (the game's pause-menu blur). Off by default.", false)
    show("lay_anim", "Animations", "Selection bar slides between rows.")
    p:action({
        label = "Reset layout",
        instant = true,
        help = "Every layout value back to default.",
        on_select = function()
            for _, k in ipairs(LAYOUT_ROWS) do
                L.set(R[k], R[k].default)
            end
            for _, k in ipairs(SHOW_ROWS) do
                L.set(R[k], true)
            end
            apply_layout()
            L.menu_notice("Layout reset")
        end,
    })
end

local function build_hotkeys()
    local p = L.page("set_hotkeys", "Hotkeys")
    R.hk_master = p:list({
        label = "Hotkeys (R3 + button)",
        items = { "On", "Off" },
        default = 2,
        help = "Master switch for the R3 + button hotkeys (menu closed).",
    })
    p:separator("Hold R3 + button, menu closed")
    local items = combo_items()
    for _, h in ipairs(HOTKEYS) do
        h.row = p:list({
            label = h.label,
            items = items,
            default = h.default,
            help = "Hotkey for " .. h.target .. ".",
        })
    end
    p:info({
        label = "Custom: Square on a row adds / removes",
        value_text = function()
            return string.format("%d/6", #st.custom)
        end,
        help = "Square on any menu row adds it as a custom hotkey (R3 + a free button) or removes it; max 6.",
    })
end

local function build_theme()
    local th = L.page("set_theme", "Theme")
    th:submenu("GUI", "set_gui", { help = "Menu look (Leonida, Leonida GTAV Style and the other v0.7 looks)." })
    th:submenu("Presets", "set_presets", { help = "Colour presets." })
    th:submenu("Colors", "set_colors", { help = "Per-element colour editor." })
    th:submenu("Fonts", "set_fonts", { help = "Fonts per text element." })
    th:action({
        label = "Reset theme",
        instant = true,
        confirm = "Press again: reset colors + fonts",
        on_select = function()
            st.colors = {}
            apply_preset(1)
            st.fonts = { title = 4, second = 1, options = 1, footer = 1, link = 4 }
            apply_fonts()
            L.menu_notice("Colors and fonts reset")
        end,
    })
    th:info({
        label = "Theme file",
        value_text = function()
            return st.look_status
        end,
        help = "Saved with Settings > Save & load > Save settings now (scripts\\.data\\leonida_menu.json, key _look).",
    })

    local gui = L.page("set_gui", "GUI")
    for i, look in ipairs(GUI_LOOKS) do
        gui:action({
            label = look.name,
            instant = true,
            value_text = function()
                return if st.gui == i then "on" else nil
            end,
            help = if i == 1
                then "The v0.7 Leonida look."
                elseif look.smooth == true
                then "PC: the \"" .. look.name .. "\" colours (blue accents) on the Leonida panel; the selection bar always slides between rows."
                else "PC: the \"" .. look.name .. "\" colours on the Leonida panel (the PC menu has one drawing).",
            on_select = function()
                st.gui = i
                apply_preset(st.preset)
                apply_layout()
                L.menu_notice(look.name)
            end,
        })
    end

    local pr = L.page("set_presets", "Presets")
    for i, p in ipairs(PRESETS) do
        pr:action({
            label = p.name,
            instant = true,
            value_text = function()
                return if st.preset == i then "on" else nil
            end,
            on_select = function()
                st.colors = {}
                apply_preset(i)
                L.menu_notice(p.name)
            end,
        })
    end

    -- Colors: one row per element; with param { copy_to = name } the rows copy into that element
    L.page("set_colors", "Colors", {
        on_open = function(page: any, param: any)
            page:clear()
            -- opened from the colour editor's "Copy from...": the rows copy into the edited element
            local copy_to = if type(param) == "table" and param.copy == true then st.edit_elem else nil
            for _, e in ipairs(ELEMENTS) do
                if e.h ~= nil then
                    page:separator(e.h)
                elseif copy_to ~= nil then
                    page:action({
                        label = e.n,
                        instant = true,
                        help = "Copy this colour to " .. copy_to .. ".",
                        on_select = function()
                            local c = elem_color(e.n)
                            st.colors[copy_to] = { s = table.clone(c.s), e = table.clone(c.e), d = c.d }
                            apply_elem(copy_to)
                            st.edit_dirty = true -- the editor's sliders show the copied colour
                            L.back()
                            L.menu_notice("Copied from " .. e.n)
                        end,
                    })
                else
                    page:submenu(e.n, "set_color_edit", {
                        param = e.n,
                        help = if e.keys ~= nil then "Edit the colour of \"" .. e.n .. "\"." else "Edit the colour of \"" .. e.n .. "\" (the PC menu has no such part: stored only).",
                    })
                end
            end
        end,
    })

    -- Colour editor
    local ed: any = {}
    local function cur(): any
        local name = st.edit_elem
        if name == nil then
            return nil
        end
        local c = st.colors[name]
        if c == nil then
            local base = elem_color(name)
            c = { s = table.clone(base.s), e = table.clone(base.e), d = base.d }
            st.colors[name] = c
        end
        return c
    end
    local function part(): any
        local c = cur()
        if c == nil then
            return nil
        end
        return if st.edit_end then c.e else c.s
    end
    local function refresh()
        local name = st.edit_elem
        if name == nil then
            return
        end
        local base = st.colors[name] or elem_color(name)
        local pc = if st.edit_end then base.e else base.s
        ed.r.value = math.clamp(pc[1] or 255, 0, 255)
        ed.g.value = math.clamp(pc[2] or 255, 0, 255)
        ed.b.value = math.clamp(pc[3] or 255, 0, 255)
        ed.a.value = math.clamp(pc[4] or 100, 0, 100)
        ed.dir.value = math.clamp(base.d or 1, 1, 2)
    end
    local function set_comp(i: number, v: number)
        local p = part()
        if p == nil then
            return
        end
        p[i] = v
        local c = cur()
        local e = ELEM_BY_NAME[st.edit_elem]
        if c ~= nil and e ~= nil and not e.grad then
            c.e = table.clone(c.s)
        end
        apply_elem(st.edit_elem)
    end
    local ce = L.page("set_color_edit", "Colour editor", {
        on_open = function(_page: any, param: any)
            if type(param) == "string" then
                st.edit_elem = param
                st.edit_end = false
                ed.editing.value = 1
            end
            refresh()
        end,
        on_tick = function()
            if st.edit_dirty then
                st.edit_dirty = false
                refresh()
            end
        end,
    })
    ce:info({
        label = "Preview",
        value_text = function()
            local p = (st.edit_elem and (st.colors[st.edit_elem] or elem_color(st.edit_elem))) or nil
            if p == nil then
                return "-"
            end
            local c = if st.edit_end then p.e else p.s
            return string.format("#%02X%02X%02X  %d%%", c[1] or 255, c[2] or 255, c[3] or 255, c[4] or 100)
        end,
        help = function()
            local e = st.edit_elem and ELEM_BY_NAME[st.edit_elem]
            if e == nil then
                return nil
            end
            return "Editing: " .. st.edit_elem .. (if e.keys == nil then " (stored; the PC menu has no such part)" else "")
        end,
    })
    ed.editing = ce:list({
        label = "Editing",
        items = { "Start", "End" },
        default = 1,
        help = "Start / End colour of a gradient (Header background).",
        on_change = function(idx: number)
            st.edit_end = idx == 2
            refresh()
        end,
    })
    ed.r = ce:slider({ label = "Red", min = 0, max = 255, step = 5, default = 255, fast_step = 25, on_change = function(v: number)
        set_comp(1, v)
    end })
    ed.g = ce:slider({ label = "Green", min = 0, max = 255, step = 5, default = 255, fast_step = 25, on_change = function(v: number)
        set_comp(2, v)
    end })
    ed.b = ce:slider({ label = "Blue", min = 0, max = 255, step = 5, default = 255, fast_step = 25, on_change = function(v: number)
        set_comp(3, v)
    end })
    ed.a = ce:slider({ label = "Opacity %", min = 0, max = 100, step = 5, default = 100, unit = " %", on_change = function(v: number)
        set_comp(4, v)
    end })
    ed.dir = ce:list({
        label = "Direction",
        items = { "Horizontal", "Vertical" },
        default = 1,
        help = "Gradient direction (v0.7: horizontal) for the header, 2nd header, selection bar and footer.",
        on_change = function(idx: number)
            local c = cur()
            if c ~= nil then
                c.d = idx
                apply_elem(st.edit_elem)
            end
        end,
    })
    ce:action({
        label = "Swap start / end",
        instant = true,
        on_select = function()
            local c = cur()
            if c ~= nil then
                c.s, c.e = c.e, c.s
                apply_elem(st.edit_elem)
                refresh()
            end
        end,
    })
    ed.pal = ce:list({
        label = "Palette",
        items = PALETTE,
        default = 1,
        help = "Pick a named colour.",
        on_change = function(idx: number)
            local pc = PALETTE[idx]
            local p = part()
            if pc ~= nil and p ~= nil then
                p[1], p[2], p[3] = pc.c[1], pc.c[2], pc.c[3]
                set_comp(4, p[4] or 100)
                refresh()
            end
        end,
    })
    ce:submenu("Copy from...", "set_colors", {
        param = { copy = true },
        help = "Copy the colour of another element.",
    })
    ce:action({
        label = "Reset to default",
        instant = true,
        on_select = function()
            local name = st.edit_elem
            if name == nil then
                return
            end
            local d = default_elem_color(name)
            st.colors[name] = { s = table.clone(d.s), e = table.clone(d.e), d = d.d }
            apply_elem(name)
            refresh()
        end,
    })

    -- Fonts
    local fo = L.page("set_fonts", "Fonts")
    for _, slot in ipairs(FONT_SLOTS) do
        fo:submenu(slot.label, "set_font_list", {
            param = slot.id,
            value_text = function()
                local f = FONT_CHOICES[st.fonts[slot.id]]
                return if f ~= nil then f.label else nil
            end,
            help = "Pick the font for " .. string.lower(slot.label) .. ".",
        })
    end
    L.page("set_font_list", "Font list", {
        on_open = function(page: any, param: any)
            page:clear()
            local slot = if type(param) == "string" then param else "options"
            for i, f in ipairs(FONT_CHOICES) do
                page:action({
                    label = f.label,
                    instant = true,
                    help = "PC overlay font (TTF under scripts\\lib\\leonida\\fonts\\). Leonida picture: the v0.7 title / link art (title and link only).",
                    value_text = function()
                        return if st.fonts[slot] == i then "on" else nil
                    end,
                    on_select = function()
                        st.fonts[slot] = i
                        if slot == "options" or slot == "second" or slot == "footer" then
                            st.fonts.options, st.fonts.second, st.fonts.footer = i, i, i
                        end
                        apply_fonts()
                        L.menu_notice(f.label)
                    end,
                })
            end
        end,
    })
end

-- Settings > Header & footer, and its Pictures list (PS5 pages 0x8d / 0x8e).
local function pic_label(path: string): string
    if path == "" then
        return "Game default"
    elseif path == "-" then
        return "None"
    end
    local e = pic_by_path[path]
    return if e ~= nil then e.label else (string.match(path, "[^/]+$") or path)
end

local function pic_status(i: number): string
    local path = st.pics[i].pic
    if path == "" then
        return "Game default"
    elseif path == "-" then
        return "None"
    end
    local ps = pic_state[path]
    if ps == nil or ps.ok == nil then
        return if L.is_open() then "Loading" else "-"
    end
    return if ps.ok then "Loaded" else "File not found"
end

local function build_header_footer()
    local hf = L.page("set_header_footer", "Header & footer")
    for i, part in ipairs({ "Header", "Footer" }) do
        hf:separator(part)
        hf:submenu("Picture", "set_picture_list", {
            id = part .. " picture",
            param = if i == 1 then 0 else 65536,
            value_text = function()
                return pic_label(st.pics[i].pic)
            end,
            help = part .. " picture: a PNG, JPEG or GIF in scripts\\lib\\leonida\\pictures\\, None or Game default.",
        })
        R["pic_fit" .. i] = hf:list({
            label = "Picture fit",
            id = part .. " fit",
            items = PIC_FITS,
            default = 1,
            help = "Fit / Stretch / Cut. PC: Fit and Cut need the picture's size (lib\\leonida\\pictures.luau); without it the picture fills the " .. string.lower(part) .. ".",
            on_change = function(idx: number)
                st.pics[i].fit = idx
            end,
        })
        R["pic_blur" .. i] = hf:toggle({
            label = "Under blur",
            id = part .. " blur",
            keep_on_disable_all = true,
            help = "Picture sits under the blur. PC: the overlay is always above the game's blur, so the picture is drawn softened (60 %).",
            on_change = function(on: boolean)
                st.pics[i].blur = on == true
            end,
        })
        hf:info({
            label = "Status",
            id = part .. " status",
            value_text = function()
                return pic_status(i)
            end,
            help = "Loaded, Loading, File not found, None or Game default.",
        })
    end

    local seen_n = -1
    local function resolved(): number
        local n = 0
        for _, e in ipairs(pic_list) do
            local ps = pic_state[e.path]
            if ps ~= nil and ps.ok ~= nil then
                n += 1
            end
        end
        return n
    end
    local function fill(page: any)
        page:clear()
        local slot = st.pic_slot or 1
        local function pick(path: string, label: string)
            page:action({
                label = label,
                id = "pic:" .. path,
                instant = true,
                value_text = function()
                    return if st.pics[slot].pic == path then "on" else nil
                end,
                on_select = function()
                    st.pics[slot].pic = path
                    local ps = pic_state[path]
                    if ps ~= nil and ps.ok == false then
                        pic_state[path] = nil -- try the file again
                    end
                    L.menu_notice(label)
                end,
            })
        end
        pick("-", "None")
        pick("", "Game default")
        local waiting, found = 0, 0
        for _, e in ipairs(pic_list) do
            local ps = pic_state[e.path]
            if ps ~= nil and ps.ok == true then
                found += 1
                pick(e.path, e.label)
            elseif ps == nil or ps.ok == nil then
                waiting += 1
            end
        end
        if waiting > 0 then
            page:info({ label = "Looking for pictures", value = tostring(found) .. " found" })
        elseif found == 0 then
            page:info({
                label = "No pictures",
                help = "Copy header.png / footer.png (or .jpg / .gif, picture1-4) to scripts\\lib\\leonida\\pictures\\, or list your files in lib\\leonida\\pictures.luau.",
            })
        end
    end
    L.page("set_picture_list", "Pictures", {
        on_open = function(page: any, param: any)
            st.pic_slot = if (tonumber(param) or 0) >= 65536 then 2 else 1
            probe.on = true
            seen_n = resolved()
            fill(page)
        end,
        on_close = function()
            probe.on = false
        end,
        on_tick = function(_dt: number, page: any)
            local n = resolved()
            if n ~= seen_n then
                seen_n = n
                fill(page)
            end
        end,
    })
end

local function build_settings()
    local p = L.page("settings", "Settings Menu")
    L.main_entry("Settings Menu", "settings", L.ORDER.settings, { icon = icon(0x4c61354b), icon_hash = 0x4c61354b })
    p:action({
        label = "Disable all mods",
        instant = true,
        help = "One press turns every mod off (use it when a mission softlocks); menu settings stay.",
        on_select = function()
            local n = L.disable_all()
            L.notify("disable all mods: done (" .. tostring(n) .. ")")
        end,
    })
    p:submenu("Theme", "set_theme", { help = "Colours, presets and fonts." })
    p:submenu("Layout", "set_layout", { help = "Size, position, what is shown, animations." })
    p:submenu("Header & footer", "set_header_footer", { help = "Header and footer pictures (PNG, JPEG, GIF) with Fit / Stretch / Cut and blur." })
    p:submenu("Hotkeys", "set_hotkeys", { help = "R3 + button hotkeys and custom Square hotkeys." })
    p:submenu("Save & load", "set_save_load", { help = "Theme / layout and the saved settings." })
    p:separator("Open menu")
    local left_items, right_items = {}, {}
    for _, o in ipairs(OPEN_LEFT) do
        table.insert(left_items, o[1])
    end
    for _, o in ipairs(OPEN_RIGHT) do
        table.insert(right_items, o[1])
    end
    local function combo_changed()
        local l, r = R.open_left.value, R.open_right.value
        local btn, mod = OPEN_LEFT[l][2], OPEN_RIGHT[r][2]
        local cur_pad = IN.OPEN_PAD
        if type(cur_pad) == "table" and cur_pad[1] == mod and cur_pad[2] == btn then
            return
        end
        if mod == "RB" and btn == "DPAD_RIGHT" then
            -- Protagonist Swap uses RB + D-pad Right on this PC: refused, the rows go back to the
            -- combo that is really in use
            L.menu_notice("R1 + D-pad Right is used by Protagonist Swap: pick another combo")
            if type(cur_pad) == "table" then
                for i, o in ipairs(OPEN_LEFT) do
                    if o[2] == cur_pad[2] then
                        R.open_left.value = i
                    end
                end
                for i, o in ipairs(OPEN_RIGHT) do
                    if o[2] == cur_pad[1] then
                        R.open_right.value = i
                    end
                end
            end
            return
        end
        IN.set_open_pad(mod, btn)
        st.open_pending = { l, r, mod, btn }
        L.menu_notice(OPEN_RIGHT[r][1] .. " + " .. OPEN_LEFT[l][1] .. ": Saved once it has opened the menu")
    end
    R.open_left = p:list({
        label = "Open menu: left button",
        items = left_items,
        default = 1,
        help = "First button of the open combo. Kept only after it opened the menu once (F9 always works).",
        on_change = combo_changed,
    })
    R.open_right = p:list({
        label = "Open menu: right button",
        items = right_items,
        default = 1,
        help = "Second button (held) of the open combo.",
        on_change = combo_changed,
    })
    R.back_closes = p:toggle({
        label = "Circle closes the menu",
        default = false,
        keep_on_disable_all = true,
        help = "On: Circle closes the whole menu from any page. Off: Circle goes back one page.",
        on_change = function(v)
            L.back_closes = v == true
            L.store_set("backCloses", v == true)
        end,
    })
    p:separator("Language")
    R.lang = p:toggle({
        label = "Language file",
        default = true,
        keep_on_disable_all = true,
        help = "Use scripts\\lib\\leonida\\language.luau (translations); off then on reads it again after a menu reload.",
        on_enable = function()
            -- a job: the file is read and parsed over several ticks (main tick stays light)
            -- (already running after a quick off / on: that run applies, as the toggle is On)
            L.run("Language file", language_load)
            st.lang_status = "loading..."
        end,
        on_disable = function()
            L.set_translations(nil)
            st.lang_status = "off: English"
        end,
    })
    p:info({
        label = "Language",
        value_text = function()
            return st.lang_status
        end,
    })

    -- Save & load: our rows first, the core adds the config.json rows
    local sl = L.page(L.SAVELOAD or "set_save_load", "Save & load")
    sl:separator("Theme & layout")
    sl:action({
        label = "Save settings now",
        instant = true,
        help = "Saves theme, GUI look, layout, header & footer pictures and hotkeys now.",
        on_select = function()
            look_save()
        end,
    })
    L.add_config_rows(sl)
end

---------------------------------------------------------------------------------------------- section entry points

function S.init(lib: any)
    L = lib
    UI = L.ui
    IN = L.input
    -- defaults of the PC look (before anything changes them)
    for k, v in pairs(UI.theme) do
        if type(v) == "table" then
            DEFAULT_THEME[k] = copy4(v)
        end
    end
    for k, v in pairs(UI.layout) do
        DEFAULT_LAYOUT[k] = v
    end
    DEFAULT_VERSION = UI.VERSION_TEXT or "v0.7"
    DEFAULT_FONTS = { UI.FONT_TITLE or "", UI.FONT_BODY or "" }
    pic_list_build()

    build_debug()
    L.main_entry("Debug Menu", "debug", L.ORDER.debug, { icon = icon(0xb6f927e2), icon_hash = 0xb6f927e2 })
    build_notifications()
    build_radio()
    build_tv()
    build_layout()
    build_hotkeys()
    build_theme()
    build_header_footer()
    build_settings()
    search_page = L.page("search_results", "Search results", {
        on_open = function(page: any, param: any)
            if type(param) == "table" and type(param.from) == "string" then
                st.search.from = param.from
            end
            search_fill(page)
            if type(param) == "table" and type(param.text) == "string" and #param.text > 0 then
                st.search.text = param.text
                search_menu(param.text)
            end
        end,
    })

    -- stored data (vise.storage, no natives)
    look_load()
    apply_layout()
    for i = 1, 2 do
        R["pic_fit" .. i].value = st.pics[i].fit
        R["pic_blur" .. i].value = st.pics[i].blur
    end
    custom_load()
    songs_load()
    if L.store_get("backCloses") == true then
        R.back_closes.value = true
        L.back_closes = true
    end
    local op = L.store_get("openPad")
    if type(op) == "table" and OPEN_LEFT[op.l] ~= nil and OPEN_RIGHT[op.r] ~= nil then
        R.open_left.value = op.l
        R.open_right.value = op.r
        IN.set_open_pad(OPEN_RIGHT[op.r][2], OPEN_LEFT[op.l][2])
    end

    -- for other sections (misc_v07: Navigation, VI-Patches Freecam hotkey)
    if type(L.shared) == "table" then
        L.shared.open_search = open_search
        L.shared.search_menu = search_menu
        L.shared.r3_button_taken = r3_button_taken
    end

    L.set_alt_handler(alt_handler)
    L.on_disable_all(function()
        clear_notices()
        PL.stop()
    end)
    install_draw_hook()

    -- The VI2GETHER panel (sections/vi2gether.luau). Its init runs once, whether the core loads it
    -- as a section or this fallback does.
    local okv, v2g = pcall(require, "leonida/sections/vi2gether") -- vise-validate: ignore
    if okv and type(v2g) == "table" and type(v2g.init) == "function" then
        local oki, err = pcall(v2g.init, L)
        if not oki then
            L.log("misc_settings: vi2gether init failed: " .. L.err_text(err))
        end
        st.v2g = v2g
    end
end

function S.on_tick(dt: number)
    if not st.started then
        st.started = true
        -- "Language file" starts On: the core runs its on_enable (language_load) once natives work
    end
    safe("menu", menu_state_tick)
    safe("hotkeys", hotkey_tick)
    safe("search", search_key_tick)
    safe("radio", radio_tick)
    safe("player", PL.tick)
    -- the VI2GETHER open combo (its on_tick runs once per tick, also when the core ticks it)
    if st.v2g ~= nil and type(st.v2g.on_tick) == "function" then
        safe("vi2gether", st.v2g.on_tick, dt)
    end
end

function S.on_unload(reason: string)
    if reason == "shutdown" then
        return
    end
    -- toggles were switched off by the core already; the rest goes back here
    if type(st.blur_hash) == "number" then
        pcall(vise.native.call, "GRAPHICS::_STOP_ANIMPOSTFX_STACKHASH", "u32->", st.blur_hash)
    end
    st.blur_hash = nil
    clear_notices()
    -- Leonida Player: the sound stops with the script anyway; the wheel stations are taken out
    PL.stop()
    PL.wheel_remove(nil)
    probe.on = false
    if st.songs_dirty then
        -- "reload" too, so songs heard in the last 30 s are kept for the next start
        songs_save()
    end
    if UI ~= nil and UI.__misc_settings_draw ~= nil then
        if UI.draw == UI.__misc_settings_hook then
            UI.draw = UI.__misc_settings_draw
        end
        UI.__misc_settings_draw = nil
        UI.__misc_settings_hook = nil
    end
end

return S
