--!strict
-- Leonida Menu (PC) - drawing, in the look of Leonida v0.7 (AlexZero's PS5 menu).
-- Runs on the render thread inside vise.ui.on_hud (VISE 0.9.0 DX12 ImGui overlay:
-- draw_rect / draw_line / draw_text / draw_image / measure_text / viewport_size /
-- load_font). Natives are NOT allowed here: core.luau builds a plain `view` table on
-- the script tick and this module only paints it. Every vise.ui call that can fail is
-- wrapped, and core calls UI.draw inside pcall as well.
--
-- Look and numbers: docs/v07/LAYOUT_v07.md (measured on the v0.7 screenshots) and
-- docs/LOOK.md. All sizes below are in 1080p pixels; the menu scales with screen height.
-- Pictures come from scripts\lib\leonida\art\ (docs/INSTALL.md "Fonts and art"); a
-- missing picture is skipped or replaced by plain shapes, never an error.
--
-- Frame cost: VISE decodes a picture the first time it is drawn and builds the font atlas after
-- a new font is loaded, both inside the frame. So the fonts are loaded once soon after the start
-- and the pictures (art + row icons) are preloaded one every other frame in the background
-- (preload_step), never all in the frame the menu first opens. Text widths and "..." cuts are
-- cached per font (measure / fit), and only the rows on screen are ever drawn (core builds them).

local UI = {}

UI.VERSION_TEXT = "v0.7"
UI.TITLE_TEXT = "Leonida"
UI.LINK_TEXT = "https://goodfeelings.cc"
UI.FOOTER_TEXT = "Ported By Tunczzzz"

-- Fonts (TTF under scripts\). "@art" (title and link only) draws the picture from
-- ART_DIR instead of text; when the picture is missing the *_FALLBACK font is used.
local FONT_DIR = "lib/leonida/fonts/"
UI.FONT_TITLE = "@art"
UI.FONT_LINK = "@art"
UI.FONT_SECOND = FONT_DIR .. "BarlowCondensed-Bold.ttf"
UI.FONT_BODY = FONT_DIR .. "BarlowCondensed-Bold.ttf"
UI.FONT_FOOTER = FONT_DIR .. "BarlowCondensed-Bold.ttf"
UI.FONT_TITLE_FALLBACK = FONT_DIR .. "seguibli.ttf"
UI.FONT_LINK_FALLBACK = FONT_DIR .. "segoesc.ttf"
UI.ART_DIR = "lib/leonida/art/"

-- Row icon pictures (leonida/icons.luau: hash -> name, preload order); optional.
local icons_ok, icons_mod = pcall(require, "leonida/icons")
local ICONS: any = if icons_ok and type(icons_mod) == "table" then icons_mod else {}
local ICON_DIR: string = if type(ICONS.DIR) == "string" then ICONS.DIR else "icons/"
local icon_paths: { [string]: string } = {} -- name -> "icons/<name>.png" (no string building per frame)

-- What made the last frame slow (core logs it with "slow draw"); nil when nothing special.
UI.last_slow = nil :: string?

local function rgb(r: number, g: number, b: number, a: number?): { number }
    return { r / 255, g / 255, b / 255, a or 1 }
end

-- "Leonida (default)": the v0.7 colours (LAYOUT_v07.md). Header, 2nd header, selection
-- bar and footer share one left-to-right gradient #2756F3 -> #0E185C.
local T = {
    header_a = rgb(39, 86, 243), -- Header background (start)
    header_b = rgb(27, 55, 168), -- mid point (presets set it; not drawn)
    header_c = rgb(14, 24, 92), -- Header background (end)
    title = rgb(255, 255, 255), -- Title Leonida
    link = rgb(255, 255, 255), -- Link
    croc = rgb(10, 24, 88), -- Crocodile image
    palms = rgb(44, 84, 236), -- Palms image
    subheader_bg = rgb(39, 86, 243), -- 2nd header background (start)
    subheader_bg_end = rgb(14, 24, 92),
    version_text = rgb(255, 255, 255),
    subheader_text = rgb(255, 255, 255), -- Page title
    position_text = rgb(255, 255, 255), -- Position 1/9
    list_bg = rgb(0, 0, 0, 0.70),
    option = rgb(255, 255, 255),
    value = rgb(255, 255, 255),
    disabled = rgb(128, 130, 142),
    bar = rgb(39, 86, 243, 0.90), -- Selection bar (start)
    bar_end = rgb(14, 24, 92, 0.90),
    selected = rgb(255, 255, 255),
    selected_value = rgb(255, 255, 255),
    sep_text = rgb(255, 255, 255),
    sep_line = rgb(120, 130, 255, 0.40), -- periwinkle (v0.6 shots), fades to 0 next to the text
    row_icon = rgb(255, 255, 255),
    scroll_thumb = rgb(0, 0, 0, 0.35), -- v0.6 shows no bright scrollbar on a long page
    scroll_track = rgb(0, 0, 0, 0.10),
    slider_fill = rgb(38, 78, 216),
    slider_track = rgb(95, 102, 156),
    slider_track_sel = rgb(95, 102, 156),
    slider_frame = rgb(114, 122, 172),
    slider_knob = rgb(255, 255, 255, 0), -- v0.7 shows no knob; raise the opacity to get one
    toggle_on = rgb(56, 44, 196), -- indigo pill (v0.6 shot lc_813241)
    toggle_off = rgb(128, 128, 128, 0.80), -- neutral grey on dark rows, bluish on the selection bar
    list_arrows = rgb(255, 255, 255),
    list_slash = rgb(118, 116, 116),
    menu_arrows = rgb(255, 255, 255), -- Menu arrows & tick
    footer_bg = rgb(39, 86, 243), -- Footer background (start)
    footer_bg_end = rgb(14, 24, 92),
    footer_text = rgb(255, 255, 255),
    footer_left = rgb(10, 24, 88), -- Footer left image
    footer_right = rgb(44, 84, 236), -- Footer right image
    heart = rgb(255, 255, 255), -- tint of the heart picture
    heart_shape = rgb(16, 92, 214), -- heart drawn with shapes when the picture is missing
    help_bg = rgb(0, 0, 0, 0.70),
    help_text = rgb(235, 238, 248),
    hint_text = rgb(170, 178, 205),
    toast_bg = rgb(8, 12, 40, 0.88),
    toast_accent = rgb(46, 91, 255),
    toast_text = rgb(255, 255, 255),
    box_bg = rgb(8, 12, 40, 0.94),
    box_field = rgb(0, 0, 0, 0.55),
    banner_bg = rgb(150, 24, 44, 0.92),
    banner_text = rgb(255, 255, 255),
}
UI.theme = T

-- Gradient direction per gradient (key = its start colour key): 1 left-right, 2 top-bottom.
UI.grad_dir = {} :: { [string]: number }

-- Layout in 1080p pixels (LAYOUT_v07.md "at 1080p"); misc_settings' Layout page
-- changes w, header_h, row_h, max_rows, radius, anchor, offsets and the show_* flags.
UI.layout = {
    w = 402,
    header_h = 87,
    sub_h = 32,
    row_h = 32,
    footer_h = 38,
    pad = 11.25,
    max_rows = 11,
    radius = 8, -- Layout "Corner radius" units (PS5 scale): 8 -> 6 px at 1080p
    anchor = 1, -- 1 right, 2 centre, 3 left
    margin_x = 116, -- 1920 - 1402 - 402
    top = 182,
    offset_x = 0,
    offset_y = 0,
    toast_w = 380,
    show_header_images = true,
    show_link = true,
    show_footer = true,
    show_scrollbar = true,
    show_row_icons = true,
    show_version = true,
    animations = true,
}

----------------------------------------------------------------------------- fonts

-- ImGui sizes a font by ascent - descent; Barlow's em is 1000 of 1200 units, so 21.6 px
-- gives the 18 px em that matches the v0.7 text widths.
local BODY_PX = 21.6
local SMALL_PX = 19.2
local TITLE_PX = 55
local LINK_PX = 20

-- Where the cap-height centre sits in the ImGui line box (hhea ascent/descent, OS/2 cap).
local CAP_MID: { [string]: number } = {
    ["BarlowCondensed-Bold.ttf"] = 0.5417,
    ["Barlow-SemiBold.ttf"] = 0.5417,
    ["seguibli.ttf"] = 0.548,
    ["segoesc.ttf"] = 0.475,
}

type Font = { id: number?, path: string, cap: number }

local fonts = {
    key = { s = -1, kh = -1, title = "", link = "", second = "", body = "", footer = "" } :: any,
    body = nil :: Font?,
    second = nil :: Font?,
    footer = nil :: Font?,
    small = nil :: Font?,
    title = nil :: Font?,
    link = nil :: Font?,
    ready = {} :: { [number]: boolean },
    line_h = {} :: { [number]: number },
}

local function file_name(path: string): string
    return string.match(path, "([^/]+)$") or path
end

local function new_font(path: string, px: number): Font
    local f: Font = { id = nil, path = path, cap = CAP_MID[file_name(path)] or 0.5 }
    if path ~= "" and path ~= "@art" then
        local ok, id = pcall(vise.ui.load_font, path, math.clamp(math.floor(px + 0.5), 6, 128))
        if ok and type(id) == "number" then
            f.id = id
        end
    end
    return f
end

local function body_path(p: string?): string
    if p == nil or p == "@art" then
        return FONT_DIR .. "BarlowCondensed-Bold.ttf"
    end
    return p
end

-- Measured text widths per font id (0 = the overlay font): w[id][text]; h[id] = line height.
-- fit[id][max_w in half pixels][text] = the cut text. Cleared when it holds MCACHE_MAX texts or
-- the fonts change.
local MCACHE_MAX = 4096
local mcache = {
    n = 0,
    w = {} :: { [number]: { [string]: number } },
    h = {} :: { [number]: number },
    fit = {} :: { [number]: { [number]: { [string]: string } } },
    fallback = false, -- set when a measure could not ask the overlay (then nothing is cached)
}

local function mcache_clear()
    mcache.n = 0
    mcache.w = {}
    mcache.h = {}
    mcache.fit = {}
end

local function load_fonts(s: number, kh: number)
    -- compared field by field: this runs every frame, so no key string is built
    local k = fonts.key
    if
        k.s == s
        and k.kh == kh
        and k.title == UI.FONT_TITLE
        and k.link == UI.FONT_LINK
        and k.second == UI.FONT_SECOND
        and k.body == UI.FONT_BODY
        and k.footer == UI.FONT_FOOTER
    then
        return
    end
    k.s = s
    k.kh = kh
    k.title = UI.FONT_TITLE
    k.link = UI.FONT_LINK
    k.second = UI.FONT_SECOND
    k.body = UI.FONT_BODY
    k.footer = UI.FONT_FOOTER
    UI.last_slow = "fonts loaded"
    mcache_clear()
    fonts.ready = {}
    fonts.line_h = {}
    fonts.body = new_font(body_path(UI.FONT_BODY), BODY_PX * s)
    fonts.second = new_font(body_path(UI.FONT_SECOND), BODY_PX * s)
    fonts.footer = new_font(body_path(UI.FONT_FOOTER), BODY_PX * s)
    fonts.small = new_font(body_path(UI.FONT_BODY), SMALL_PX * s)
    local tp = if UI.FONT_TITLE == "@art" or UI.FONT_TITLE == nil then UI.FONT_TITLE_FALLBACK else UI.FONT_TITLE
    local lp = if UI.FONT_LINK == "@art" or UI.FONT_LINK == nil then UI.FONT_LINK_FALLBACK else UI.FONT_LINK
    local tf = new_font(tp, TITLE_PX * s * kh)
    if tf.id == nil then
        tf = new_font(body_path(UI.FONT_BODY), TITLE_PX * 0.8 * s * kh)
    end
    local lf = new_font(lp, LINK_PX * s * kh)
    if lf.id == nil then
        lf = new_font(body_path(UI.FONT_BODY), LINK_PX * s * kh)
    end
    fonts.title = tf
    fonts.link = lf
end

-- The font id usable this frame (nil: overlay default font, also while it is loading).
local function fid(f: Font?): number?
    if f == nil or f.id == nil then
        return nil
    end
    local id = f.id :: number
    if fonts.ready[id] then
        return id
    end
    local ok, pushed = pcall(vise.ui.push_font, id)
    if ok and pushed == true then
        pcall(vise.ui.pop_font)
        fonts.ready[id] = true
        return id
    end
    return nil
end

local function capmid(f: Font?): number
    if f ~= nil and fid(f) ~= nil then
        return f.cap
    end
    return 0.5
end

----------------------------------------------------------------------------- primitives

-- The draw primitives never raise: a theme colour that is missing (nil) is skipped and
-- every vise.ui call runs in pcall, so one bad value cannot cut the rest of the frame.
local function rect(x: number, y: number, w: number, h: number, c: { number }?, a: number?, r: number?)
    if c == nil then
        return
    end
    local alpha = a or c[4] or 1
    if not (w > 0 and h > 0 and alpha > 0) then
        return
    end
    pcall(vise.ui.draw_rect, x, y, w, h, c[1] or 1, c[2] or 1, c[3] or 1, alpha, r or 0)
end

local function line(x1: number, y1: number, x2: number, y2: number, c: { number }?, th: number, a: number?)
    if c == nil then
        return
    end
    local alpha = a or c[4] or 1
    if not (alpha > 0) then
        return
    end
    pcall(vise.ui.draw_line, x1, y1, x2, y2, c[1] or 1, c[2] or 1, c[3] or 1, alpha, th)
end

-- Uncached width (the "..." search measures many cuts of one text: those are not kept).
local function measure_raw(s: string, id: number?): (number, number)
    local ok, w, h = pcall(vise.ui.measure_text, s, id)
    if ok and type(w) == "number" and type(h) == "number" and h > 0 then
        return w, h
    end
    mcache.fallback = true
    return #s * 7, 14
end

local function measure(s: string, f: Font?): (number, number)
    local id = fid(f)
    local key = id or 0
    local t = mcache.w[key]
    if t ~= nil then
        local w = t[s]
        if w ~= nil then
            return w, mcache.h[key] or 14
        end
    end
    local ok, w, h = pcall(vise.ui.measure_text, s, id)
    if ok and type(w) == "number" and type(h) == "number" and h > 0 then
        if not string.find(s, "\n", 1, true) then
            if mcache.n >= MCACHE_MAX then
                mcache_clear()
                t = nil
            end
            if t == nil then
                t = {}
                mcache.w[key] = t
            end
            t[s] = w
            mcache.h[key] = h
            mcache.n += 1
        end
        return w, h
    end
    mcache.fallback = true
    return #s * 7, 14
end

-- Line height of a font (cached per loaded font).
local function line_height(f: Font?): number
    local id = fid(f)
    if id ~= nil then
        local h = fonts.line_h[id]
        if h ~= nil then
            return h
        end
    end
    local _, h = measure("Ag", f)
    if id ~= nil then
        fonts.line_h[id] = h
    end
    return h
end

-- Draws `s` with its left edge at x and its cap-height centre at cy.
local function text(x: number, cy: number, s: string, c: { number }?, f: Font?, a: number?)
    if c == nil then
        return
    end
    local alpha = a or c[4] or 1
    if not (alpha > 0) or #s == 0 then
        return
    end
    pcall(vise.ui.draw_text, x, cy - line_height(f) * capmid(f), s, c[1] or 1, c[2] or 1, c[3] or 1, alpha, fid(f))
end

-- Cuts `s` with "..." so it fits in `max_w` pixels (cached per font, width and text).
local function fit(s: string, max_w: number, f: Font?): string
    local id = fid(f)
    local key = id or 0
    local q = math.floor(max_w * 2 + 0.5)
    if q ~= q then
        q = -1 -- NaN width (never a table key)
    end
    local byid = mcache.fit[key]
    if byid == nil then
        byid = {}
        mcache.fit[key] = byid
    end
    local byw = byid[q]
    if byw == nil then
        byw = {}
        byid[q] = byw
    end
    local hit = byw[s]
    if hit ~= nil then
        return hit
    end
    mcache.fallback = false
    local w = measure(s, f)
    local out = s
    if not (w <= max_w or #s <= 3) then
        local lo, hi = 1, #s
        while lo < hi do
            local mid = (lo + hi + 1) // 2
            if measure_raw(string.sub(s, 1, mid) .. "...", id) <= max_w then
                lo = mid
            else
                hi = mid - 1
            end
        end
        out = string.sub(s, 1, lo) .. "..."
    end
    if not mcache.fallback and mcache.n < MCACHE_MAX then
        byw[s] = out
        mcache.n += 1
    end
    return out
end

-- Pictures: a missing file is tried 120 frames in a row, then only every 600 frames.
local frame_no = 0
local images: { [string]: { fails: number, retry: number, ok: boolean } } = {}

local function image(name: string, x: number, y: number, w: number, h: number, c: { number }?, a: number?): boolean
    if c == nil then
        return true
    end
    local alpha = a or c[4] or 1
    if not (w > 0 and h > 0) then
        return true
    end
    local st = images[name]
    if st == nil then
        st = { fails = 0, retry = 0, ok = false }
        images[name] = st
    end
    if not st.ok and st.retry > frame_no then
        return false
    end
    if alpha <= 0 then
        return true
    end
    local ok, drawn = pcall(vise.ui.draw_image, UI.ART_DIR .. name, x, y, w, h, c[1], c[2], c[3], alpha)
    if ok and drawn == true then
        if not st.ok then
            UI.last_slow = "first draw of " .. name -- the overlay decoded it in this frame
        end
        st.ok = true
        st.fails = 0
        return true
    end
    st.fails += 1
    if not st.ok and st.fails >= 120 then
        st.fails = 0
        st.retry = frame_no + 600
    end
    return false
end

-- Background preload: every picture the menu draws (art, then the row icons, most used first),
-- one every other frame from PRELOAD_ART_AT on, drawn 1x1 px off screen fully transparent so
-- VISE decodes and uploads it then. Fonts load from PRELOAD_FONTS_AT on (or at once when the menu
-- or a toast needs them earlier). A picture that is not installed is left to image()'s retries.
local PRELOAD_FONTS_AT = 30 -- frames after the script started
local PRELOAD_ART_AT = 90
local preload = { list = nil :: { string }?, i = 0, done = false }

local function preload_step()
    local list = preload.list
    if list == nil then
        local l = {
            "grad_h.png",
            "grad_hr.png",
            "header_croc_mask_2x.png",
            "header_palm_mask_2x.png",
            "title_leonida_2x.png",
            "link_goodfeelings_2x.png",
            "footer_palm_left_mask_2x.png",
            "footer_palm_right_mask_2x.png",
            "heart_2x.png",
            "grad_v.png",
        }
        if type(ICONS.PRELOAD) == "table" then
            for _, n in ipairs(ICONS.PRELOAD) do
                if type(n) == "string" then
                    table.insert(l, ICON_DIR .. n .. ".png")
                end
            end
        end
        preload.list = l
        list = l
    end
    local all = list :: { string }
    while preload.i < #all do
        preload.i += 1
        local name = all[preload.i]
        local st = images[name]
        if st == nil then
            st = { fails = 0, retry = 0, ok = false }
            images[name] = st
        end
        if not st.ok and st.retry <= frame_no then
            local ok, drawn = pcall(vise.ui.draw_image, UI.ART_DIR .. name, -16, -16, 1, 1, 1, 1, 1, 0)
            if ok and drawn == true then
                st.ok = true
                st.fails = 0
            else
                st.fails += 1 -- not installed (or not drawable yet): image() retries and backs off
            end
            return -- one decode per call
        end
    end
    preload.done = true
end

local function lerp(a: number, b: number, t: number): number
    return a + (b - a) * t
end

-- A two-colour gradient (start S, end E; dir 1 left-right, 2 top-bottom) with rounded
-- top (rt) and / or bottom (rb) corners. Two draws with the alpha ramp picture; plain
-- strips when the picture is missing.
local function grad(x: number, y: number, w: number, h: number, S0: { number }?, E0: { number }?, dir: number, rt: number, rb: number)
    if not (w > 0 and h > 0) or (S0 == nil and E0 == nil) then
        return
    end
    local S: { number } = (S0 or E0) :: { number }
    local E: { number } = (E0 or S0) :: { number }
    rt = math.min(rt, h / 2, w / 2)
    rb = math.min(rb, h / 2, w / 2)
    local sa, ea = S[4] or 1, E[4] or 1
    -- base: the end colour
    if rt > 0 then
        rect(x, y, w, 2 * rt, E, ea, rt)
    end
    if rb > 0 then
        rect(x, y + h - 2 * rb, w, 2 * rb, E, ea, rb)
    end
    rect(x, y + rt, w, h - rt - rb, E, ea, 0)
    if sa <= 0 or (S[1] == E[1] and S[2] == E[2] and S[3] == E[3] and sa == ea) then
        return
    end
    local body_h = h - rt - rb
    if dir == 2 then
        if image("grad_v.png", x, y + rt, w, body_h, S, sa) then
            if rt > 0 then
                rect(x + rt, y, w - 2 * rt, rt, S, sa, 0)
                rect(x, y, 2 * rt, 2 * rt, S, sa, rt)
                rect(x + w - 2 * rt, y, 2 * rt, 2 * rt, S, sa, rt)
            end
            return
        end
        local n = 16
        for i = 0, n - 1 do
            local t = (i + 0.5) / n
            local c = { lerp(S[1], E[1], t), lerp(S[2], E[2], t), lerp(S[3], E[3], t) }
            rect(x, y + rt + body_h * i / n, w, body_h / n + 0.5, c, lerp(sa, ea, t), 0)
        end
        return
    end
    if image("grad_h.png", x, y + rt, w, body_h, S, sa) then
        if rt > 0 then
            image("grad_h.png", x + rt, y, w - rt, rt, S, sa)
            rect(x, y, 2 * rt, 2 * rt, S, sa, rt)
        end
        if rb > 0 then
            image("grad_h.png", x + rb, y + h - rb, w - rb, rb, S, sa)
            rect(x, y + h - 2 * rb, 2 * rb, 2 * rb, S, sa, rb)
        end
        return
    end
    local n = 24
    for i = 0, n - 1 do
        local t = (i + 0.5) / n
        local c = { lerp(S[1], E[1], t), lerp(S[2], E[2], t), lerp(S[3], E[3], t) }
        local ca = lerp(sa, ea, t)
        local sx0 = x + w * i / n
        local sx1 = x + w * (i + 1) / n
        rect(sx0, y + rt, sx1 - sx0 + 0.5, body_h, c, ca, 0)
        if rt > 0 then
            local bx0, bx1 = math.max(sx0, x + rt), math.min(sx1, x + w - rt)
            rect(bx0, y, bx1 - bx0 + 0.5, rt, c, ca, 0)
        end
        if rb > 0 then
            local bx0, bx1 = math.max(sx0, x + rb), math.min(sx1, x + w - rb)
            rect(bx0, y + h - rb, bx1 - bx0 + 0.5, rb, c, ca, 0)
        end
    end
end

local function gdir(key: string): number
    return UI.grad_dir[key] or 1
end

-- A horizontal line that fades out towards one end (`fade_right`: alpha 0 at x2).
local function fade_line(x1: number, x2: number, cy: number, th: number, c: { number }?, fade_right: boolean)
    if c == nil then
        return
    end
    local a = c[4] or 1
    if x2 - x1 < 1 or a <= 0 then
        return
    end
    if image(if fade_right then "grad_h.png" else "grad_hr.png", x1, cy - th / 2, x2 - x1, th, c, a) then
        return
    end
    local n = 6
    for i = 0, n - 1 do
        local t = (i + 0.5) / n
        local f = if fade_right then 1 - t else t
        line(x1 + (x2 - x1) * i / n, cy, x1 + (x2 - x1) * (i + 1) / n, cy, c, th, a * f)
    end
end

-- Chevrons and tick drawn with lines (the font may lack the glyphs).
local function chevron(cx: number, cy: number, w: number, h: number, right: boolean, c: { number }?, th: number)
    local tipx = if right then cx + w / 2 else cx - w / 2
    local backx = if right then cx - w / 2 else cx + w / 2
    line(backx, cy - h / 2, tipx, cy, c, th)
    line(tipx, cy, backx, cy + h / 2, c, th)
end

local function tick(cx: number, cy: number, sz: number, c: { number }?, th: number)
    line(cx - sz * 0.5, cy, cx - sz * 0.15, cy + sz * 0.35, c, th)
    line(cx - sz * 0.15, cy + sz * 0.35, cx + sz * 0.5, cy - sz * 0.4, c, th)
end

-- Heart from spans (fallback for heart_2x.png): rows of [x0, x1] in a 0..1 box.
local HEART: { { number } } = {}
do
    local n = 14
    for j = 0, n - 1 do
        -- (x^2 + y^2 - 1)^3 - x^2 y^3 <= 0, x in -1.2..1.2, y from 1.25 (top) to -1.1
        local yy = 1.25 - (j + 0.5) / n * 2.35
        local spans = {}
        local inside = false
        local start = 0
        local steps = 48
        for i = 0, steps do
            local xx = -1.2 + i / steps * 2.4
            local q = xx * xx + yy * yy - 1
            local isin = q * q * q - xx * xx * yy * yy * yy <= 0
            if isin and not inside then
                inside = true
                start = i / steps
            elseif not isin and inside then
                inside = false
                table.insert(spans, { start, i / steps })
            end
        end
        if inside then
            table.insert(spans, { start, 1 })
        end
        for _, sp in ipairs(spans) do
            table.insert(HEART, { j / n, (j + 1) / n, sp[1], sp[2] })
        end
    end
end

local function heart(x: number, y: number, w: number, h: number)
    if image("heart_2x.png", x, y, w, h, T.heart) then
        return
    end
    local c = T.heart_shape
    for _, r in ipairs(HEART) do
        rect(x + r[3] * w, y + r[1] * h, (r[4] - r[3]) * w, (r[2] - r[1]) * h + 0.5, c, nil, 0)
    end
end

local function wrap_lines(s: string, max_w: number, f: Font?, max_lines: number): { string }
    local lines = {}
    local cur = ""
    for word in string.gmatch(s, "%S+") do
        local cand = if #cur == 0 then word else cur .. " " .. word
        if measure(cand, f) <= max_w or #cur == 0 then
            cur = cand
        else
            table.insert(lines, cur)
            cur = word
            if #lines >= max_lines then
                break
            end
        end
    end
    if #cur > 0 and #lines < max_lines then
        table.insert(lines, cur)
    end
    return lines
end

----------------------------------------------------------------------------- parts

local function draw_header(x: number, y: number, w: number, h: number, rad: number, s: number, title: string)
    local L = UI.layout
    grad(x, y, w, h, T.header_a, T.header_c, gdir("header_a"), rad, 0)
    -- the pictures keep their shape at any menu width: crocodile on the left edge, palms on
    -- the right edge (their art covers only 0-55 % and 70-100 % of the 536 px picture, so at
    -- narrower widths the transparent parts overlap and nothing is squashed)
    local mw = h * 536 / 116
    if L.show_header_images ~= false then
        image("header_croc_mask_2x.png", x, y, mw, h, T.croc)
        image("header_palm_mask_2x.png", x + w - mw, y, mw, h, T.palms)
    end
    local k = h / 87 -- 1080p px per header unit
    local tw, th = 172.5 * k, 43.5 * k
    local tx = x + w / 2 + 3 * k - tw / 2
    local ty = y + 15.9 * k
    local link_x = tx
    local drawn = false
    if UI.FONT_TITLE == "@art" and title == "Leonida" then
        drawn = image("title_leonida_2x.png", tx, ty, tw, th, T.title)
    end
    if not drawn then
        local f = fonts.title
        local tw2 = measure(title, f)
        local cx = x + w / 2 + 3 * k
        local lx = cx - tw2 / 2
        local cy = y + 39.2 * k
        if f ~= nil and f.path ~= UI.FONT_TITLE_FALLBACK and UI.FONT_TITLE == "@art" then
            text(lx + 1, cy, title, T.title, f) -- no heavy italic font: a bolder stroke
        end
        text(lx, cy, title, T.title, f)
        link_x = lx
    end
    if L.show_link ~= false and #UI.LINK_TEXT > 0 then
        local ldrawn = false
        if UI.FONT_LINK == "@art" and UI.LINK_TEXT == "https://goodfeelings.cc" then
            ldrawn = image("link_goodfeelings_2x.png", link_x, y + 59.4 * k, 162 * k, 24 * k, T.link)
        end
        if not ldrawn then
            text(link_x, y + 71.4 * k, UI.LINK_TEXT, T.link, fonts.link)
        end
    end
end

local function draw_subheader(view: any, x: number, y: number, w: number, h: number, s: number)
    local L = UI.layout
    grad(x, y, w, h, T.subheader_bg, T.subheader_bg_end, gdir("subheader_bg"), 0, 0)
    local f = fonts.second
    local cy = y + h / 2
    local pad = L.pad * s
    local left = 0
    local ver = UI.VERSION_TEXT or ""
    if L.show_version ~= false and #ver > 0 then
        text(x + pad, cy, ver, T.version_text, f)
        left = measure(ver, f)
    end
    local pos_n = math.floor(tonumber(view.sel_pos or view.pos) or 0)
    local pos_c = math.floor(tonumber(view.sel_count or view.count) or 0)
    local pos = string.format("%d/%d", pos_n, pos_c)
    local pw = measure(pos, f)
    text(x + w - 13.5 * s - pw, cy, pos, T.position_text, f)
    local room = w - 2 * (math.max(left, pw) + pad + 8 * s)
    local pt = fit(view.page_title or "", math.max(30 * s, room), f)
    local ptw = measure(pt, f)
    text(x + (w - ptw) / 2, cy, pt, T.subheader_text, f)
end

-- Selection bar slide (v0.7 animates it between rows).
local anim = { pos = -1, key = "", t = -1 }

local function bar_slot(view: any, sel: number?): number?
    if sel == nil then
        anim.pos = -1
        return nil
    end
    local key = tostring(view.page_title) .. "|" .. tostring(view.first)
    local now = -1
    local vt = (vise :: any).time
    if type(vt) == "table" and type(vt.clock) == "function" then
        local okc, c = pcall(vt.clock)
        if okc and type(c) == "number" then
            now = c
        end
    end
    if UI.layout.animations == false or anim.pos < 0 or key ~= anim.key then
        anim.pos = sel
    else
        local k = 0.35
        if now >= 0 and anim.t >= 0 then
            local dt = math.clamp(now - anim.t, 0, 0.1)
            k = 1 - math.exp(-dt * 20)
        end
        anim.pos += (sel - anim.pos) * k
        if math.abs(sel - anim.pos) < 0.02 then
            anim.pos = sel
        end
    end
    anim.key = key
    anim.t = now
    return anim.pos
end

local function draw_rows(view: any, x: number, y: number, w: number, s: number): number
    local L = UI.layout
    local f = fonts.body
    local row_h = L.row_h * s
    local pad = L.pad * s
    local rows = view.rows or {}
    local n = #rows
    local list_h = math.max(1, n) * row_h
    rect(x, y, w, list_h, T.list_bg)
    local th = math.max(1, 1.6 * s) -- line glyph stroke
    -- selection bar (under the text)
    local sel: number? = nil
    for i, r in ipairs(rows) do
        if r.selected and r.kind ~= "separator" then
            sel = i - 1
        end
    end
    local slot = bar_slot(view, sel)
    if slot ~= nil then
        grad(x, y + slot * row_h, w, row_h, T.bar, T.bar_end, gdir("bar"), 0, 0)
    end
    for i, r in ipairs(rows) do
        local ry = y + (i - 1) * row_h
        local cy = ry + row_h / 2
        if r.kind == "separator" then
            local label = r.label or ""
            local gap = 9.75 * s
            local lth = math.max(1, 3 * s)
            if #label > 0 then
                label = fit(label, w - 2 * pad - 40 * s, f)
                local lw = measure(label, f)
                local lx = x + (w - lw) / 2
                fade_line(x + pad, lx - gap, cy, lth, T.sep_line, true)
                fade_line(lx + lw + gap, x + w - pad, cy, lth, T.sep_line, false)
                text(lx, cy, label, T.sep_text, f)
            else
                rect(x + pad, cy - lth / 2, w - 2 * pad, lth, T.sep_line)
            end
        else
            local tc = if r.disabled then T.disabled elseif r.selected then T.selected else T.option
            local vc = if r.disabled then T.disabled elseif r.selected then T.selected_value else T.value
            local right = x + w - pad
            local label_x = x + pad
            if r.icon ~= nil and L.show_row_icons ~= false then
                local icon = tostring(r.icon)
                text(x + 14.4 * s, cy, icon, if r.disabled then T.disabled else T.row_icon, f)
                label_x = x + 45 * s
            elseif (r.icon_img ~= nil or r.icon_dot) and L.show_row_icons ~= false then
                -- a v0.7 row icon: its picture (16.5 px at 14.4, as the v0.7 glyph), else a small dot
                local ic = if r.disabled then T.disabled else T.row_icon
                local drawn = false
                if r.icon_img ~= nil then
                    local nm = tostring(r.icon_img)
                    local path = icon_paths[nm]
                    if path == nil then
                        path = ICON_DIR .. nm .. ".png"
                        icon_paths[nm] = path
                    end
                    local isz = 16.5 * s
                    drawn = image(path, x + 14.4 * s, cy - isz / 2, isz, isz, ic)
                end
                if not drawn then
                    local d = 6 * s
                    rect(x + 18 * s, cy - d / 2, d, d, ic, nil, d / 2)
                end
                label_x = x + 45 * s
            end
            local label_end = right -- where the label must stop
            local value = r.value
            if r.kind == "toggle" then
                local pw, ph = 28.5 * s, 13.5 * s
                local px = x + w - 8.25 * s - pw
                local c = if r.on then T.toggle_on else T.toggle_off
                if r.disabled then
                    c = T.disabled
                end
                rect(px, cy - ph / 2, pw, ph, c, nil, ph / 2)
                label_end = px - 8 * s
                if value ~= nil and #value > 0 then
                    local v = fit(value, (w - 2 * pad) * 0.4, f)
                    local vw = measure(v, f)
                    text(px - 10 * s - vw, cy, v, vc, f)
                    label_end = px - 10 * s - vw - 8 * s
                end
            elseif r.kind == "slider" and r.frac ~= nil then
                local v = value or ""
                local vw = measure(v, f)
                local vcx = x + w - 32.25 * s
                local vx = vcx - vw / 2
                if vx + vw > right then
                    vx = right - vw
                end
                local tx = x + 193.5 * s
                local tend = math.min(x + 328.5 * s, vx - 12 * s)
                local tw, tth = tend - tx, 9 * s
                if tw < 40 * s then
                    -- no room for the bar: value only
                    text(right - vw, cy, v, vc, f)
                    label_end = right - vw - 8 * s
                else
                    local ty = cy - tth / 2
                    local track = if r.selected then T.slider_track_sel else T.slider_track
                    if r.disabled then
                        track = T.disabled
                    end
                    local rim = math.max(1, math.floor(s + 0.5))
                    rect(tx + rim, ty - rim, tw, tth, T.slider_frame, nil, tth / 2) -- rim: top and right
                    rect(tx, ty, tw, tth, track, nil, tth / 2)
                    local fw = tw * math.clamp(r.frac :: number, 0, 1)
                    if fw > 0.5 and not r.disabled then
                        rect(tx, ty, math.max(fw, math.min(tth, tw)), tth, T.slider_fill, nil, tth / 2)
                    end
                    local kc = T.slider_knob
                    if kc ~= nil and (kc[4] or 0) > 0 then
                        local kd = 13.5 * s
                        rect(tx + fw - kd / 2, cy - kd / 2, kd, kd, kc, nil, kd / 2)
                    end
                    text(vx, cy, v, vc, f)
                    label_end = tx - 8 * s
                end
            elseif r.kind == "list" then
                local ac = if r.disabled then T.disabled else T.list_arrows
                local aw, ah = 6 * s, 12 * s
                local lcx = x + w - 53.25 * s -- "<" centre (1167 at 720p)
                local rcx = x + w - 24.75 * s -- ">" centre (1186 at 720p)
                chevron(lcx, cy, aw, ah, false, ac, th)
                chevron(rcx, cy, aw, ah, true, ac, th)
                local vend = lcx - 40.5 * s -- counter ends at 1140 (720p)
                if r.list_n ~= nil then
                    local a = tostring(r.list_i)
                    local slash = "/"
                    local b = tostring(r.list_n)
                    local bw = measure(b, f)
                    -- "1 / 11": the slash sits 2.25 px from each number (narrower than spaces)
                    local sw = measure(slash, f) + 4.5 * s
                    local aw2 = measure(a, f)
                    local cx1 = vend - bw
                    text(cx1, cy, b, vc, f)
                    text(cx1 - sw + 2.25 * s, cy, slash, if r.disabled then T.disabled else T.list_slash, f)
                    text(cx1 - sw - aw2, cy, a, vc, f)
                    local item_end = cx1 - sw - aw2 - 14.25 * s
                    local item = fit(r.list_label or "", math.max(20 * s, (item_end - label_x) * 0.6), f)
                    local iw = measure(item, f)
                    text(item_end - iw, cy, item, vc, f)
                    label_end = item_end - iw - 8 * s
                elseif value ~= nil and #value > 0 then
                    local v = fit(value, math.max(20 * s, (vend - label_x) * 0.6), f)
                    local vw = measure(v, f)
                    text(vend - vw, cy, v, vc, f)
                    label_end = vend - vw - 8 * s
                else
                    label_end = lcx - aw - 8 * s
                end
            elseif r.kind == "submenu" then
                local cw, ch = 5.25 * s, 11.25 * s
                chevron(right - cw / 2, cy, cw, ch, true, if r.disabled then T.disabled else T.menu_arrows, th)
                label_end = right - cw - 8 * s
                if value ~= nil and #value > 0 then
                    local v = fit(value, (w - 2 * pad) * 0.45, f)
                    local vw = measure(v, f)
                    text(label_end - vw, cy, v, vc, f)
                    label_end = label_end - vw - 8 * s
                end
            elseif r.kind == "action" and value == "on" then
                local sz = 12 * s
                tick(right - sz / 2, cy, sz, if r.disabled then T.disabled else T.menu_arrows, th)
                label_end = right - sz - 8 * s
            elseif value ~= nil and #value > 0 then
                local v = fit(value, (w - 2 * pad) * 0.55, f)
                local vw = measure(v, f)
                text(right - vw, cy, v, vc, f)
                label_end = right - vw - 10 * s
            end
            local label = fit(r.label or "", math.max(20 * s, label_end - label_x), f)
            text(label_x, cy, label, tc, f)
        end
    end
    -- scrollbar
    local count = view.count or 0
    if L.show_scrollbar ~= false and count > n and n > 0 then
        local sw = math.max(2, 4.5 * s)
        local track_x = x + w - sw
        rect(track_x, y + 2 * s, sw, list_h - 4 * s, T.scroll_track, nil, sw / 2)
        local thumb_h = math.max(12 * s, (list_h - 4 * s) * n / count)
        local first = (view.first or 1) - 1
        local max_first = math.max(1, count - n)
        local thumb_y = y + 2 * s + (list_h - 4 * s - thumb_h) * math.clamp(first / max_first, 0, 1)
        rect(track_x, thumb_y, sw, thumb_h, T.scroll_thumb, nil, sw / 2)
    end
    return list_h
end

local function draw_footer(x: number, y: number, w: number, h: number, rad: number, s: number)
    grad(x, y, w, h, T.footer_bg, T.footer_bg_end, gdir("footer_bg"), 0, rad)
    if UI.layout.show_header_images ~= false then
        local mw = h * 536 / 51
        image("footer_palm_left_mask_2x.png", x, y, mw, h, T.footer_left)
        image("footer_palm_right_mask_2x.png", x + w - mw, y, mw, h, T.footer_right)
    end
    local k = h / 38
    local f = fonts.footer
    local t = UI.FOOTER_TEXT
    local tw = measure(t, f)
    local tx = x + (w - tw) / 2
    text(tx, y + 19.8 * k, t, T.footer_text, f)
    local hw, hh = 18.75 * k, 23.25 * k
    local hy = y + 12.3 * k
    heart(tx - 17 * k - hw, hy, hw, hh)
    heart(tx + tw + 14 * k, hy, hw, hh)
end

local function draw_textbox(box: any, x: number, y: number, w: number, s: number)
    local fb = fonts.body
    local fs = fonts.small
    local pad = UI.layout.pad * s
    local th = line_height(fb)
    local sh = line_height(fs)
    local hints = wrap_lines(box.hint or "", w - 2 * pad, fs, 2)
    local field_h = th + 10 * s
    local h = 4 * s + pad + th + pad * 0.75 + field_h + pad * 0.75 + #hints * (sh + 2 * s) + pad * 0.5
    local rad = 6 * s
    rect(x, y, w, h, T.box_bg, nil, rad)
    grad(x, y, w, 4 * s, T.header_a, T.header_c, 1, 0, 0)
    local cy = y + 4 * s + pad + th / 2
    text(x + pad, cy, fit(box.label or "", w - 2 * pad, fb), T.title, fb)
    local fy = cy + th / 2 + pad * 0.75
    rect(x + pad, fy, w - 2 * pad, field_h, T.box_field, nil, 4 * s)
    local shown = (box.text or "") .. "_"
    text(x + pad + 6 * s, fy + field_h / 2, fit(shown, w - 2 * pad - 12 * s, fb), T.title, fb)
    local hy = fy + field_h + pad * 0.75 + sh / 2
    for i, l in ipairs(hints) do
        text(x + pad, hy + (i - 1) * (sh + 2 * s), l, T.hint_text, fs)
    end
end

local function draw_toasts(toasts: { any }, tx: number, ty: number, s: number, align_right: boolean, right_x: number)
    if #toasts == 0 then
        return
    end
    local f = fonts.small
    local pad = 10 * s
    local w = UI.layout.toast_w * s
    local x = if align_right then right_x - w else tx
    local y = ty
    local th = line_height(f)
    for _, t in ipairs(toasts) do
        local a = math.clamp(t.alpha or 1, 0, 1)
        local lines = wrap_lines(t.text or "", w - 2 * pad - 6 * s, f, 4)
        local h = pad * 2 + #lines * (th + 2 * s)
        rect(x, y, w, h, T.toast_bg, ((T.toast_bg or {})[4] or 1) * a, 6 * s)
        rect(x, y, 4 * s, h, T.toast_accent, a, 0)
        for i, l in ipairs(lines) do
            text(x + pad + 6 * s, y + pad + (i - 1) * (th + 2 * s) + th / 2, l, T.toast_text, f, a)
        end
        y += h + 6 * s
    end
end

----------------------------------------------------------------------------- entry

-- The first error of a draw part (kept for the debug page / log; drawing goes on).
UI.last_error = nil :: string?

local function part(name: string, ok: boolean, err: any)
    if not ok and UI.last_error == nil then
        UI.last_error = name .. ": " .. tostring(err)
    end
end

-- Paints the menu (when view.open) and the toasts. Render thread only. Never raises: each
-- part runs in its own pcall, so a failing part leaves the others on screen.
function UI.draw(view: any, toasts: { any })
    frame_no += 1
    UI.last_slow = nil
    if type(view) ~= "table" then
        return
    end
    if type(toasts) ~= "table" then
        toasts = {}
    end
    local idle = not view.open and #toasts == 0
    if idle and (frame_no < PRELOAD_FONTS_AT or (preload.done and fonts.key.s > 0)) then
        return -- nothing to draw and nothing left to preload
    end
    local ok_v, vw, vh = pcall(vise.ui.viewport_size)
    if not ok_v or type(vw) ~= "number" or type(vh) ~= "number" then
        return
    end
    -- zero (offline / minimised), NaN or absurd viewports draw nothing
    if not (vw >= 320 and vh >= 200 and vw <= 65536 and vh <= 65536) then
        return
    end
    local L = UI.layout
    local s = math.clamp(vh / 1080, 0.4, 3.0) * math.clamp(tonumber(view.scale) or 1, 0.5, 2)
    local kh = math.clamp((tonumber(L.header_h) or 87) / 87, 0.5, 3)
    part("fonts", pcall(load_fonts, s, kh))
    -- one background picture load every other frame (not in a frame that just loaded fonts)
    if not preload.done and frame_no >= PRELOAD_ART_AT and frame_no % 2 == 0 and UI.last_slow == nil then
        part("preload", pcall(preload_step))
    end
    if idle then
        return
    end
    -- panel position (1080p units, anchored to a screen side; same look at any height)
    local sw, sh = vw / s, vh / s
    local pw = math.clamp(tonumber(L.w) or 402, 100, 2000)
    local ox, oy = tonumber(L.offset_x) or 0, tonumber(L.offset_y) or 0
    local a = L.anchor or 1
    local px: number
    if a == 2 then
        px = (sw - pw) / 2 + ox
    elseif a == 3 then
        px = (tonumber(L.margin_x) or 116) + ox
    else
        px = sw - pw - (tonumber(L.margin_x) or 116) + ox
    end
    px = math.clamp(px, 0, math.max(0, sw - pw))
    local py = math.clamp((tonumber(L.top) or 182) + oy, 0, math.max(0, sh - 160))
    local x, y, w = px * s, py * s, pw * s
    local rad = math.max(0, (tonumber(L.radius) or 8) * 0.75 * s)

    -- toasts: beside the open menu, at its place when it is closed
    if #toasts > 0 then
        local tw = (tonumber(L.toast_w) or 380) * s
        if not view.open then
            part("toasts", pcall(draw_toasts, toasts, x, y, s, true, x + w))
        elseif a == 3 then
            part("toasts", pcall(draw_toasts, toasts, x + w + 16 * s, y, s, false, 0))
        else
            part("toasts", pcall(draw_toasts, toasts, math.max(8 * s, x - tw - 16 * s), y, s, false, 0))
        end
    end
    if not view.open then
        return
    end

    local hh = (tonumber(L.header_h) or 87) * s
    part("header", pcall(draw_header, x, y, w, hh, rad, s, tostring(view.title or UI.TITLE_TEXT)))
    y += hh
    local subh = (tonumber(L.sub_h) or 32) * s
    part("2nd header", pcall(draw_subheader, view, x, y, w, subh, s))
    y += subh
    local row_h = (tonumber(L.row_h) or 32) * s
    -- status banner when the menu cannot act (NO PLAYER, LOADING ...)
    local banner = view.banner
    if type(banner) == "string" and #banner > 0 then
        part("banner", pcall(function()
            rect(x, y, w, row_h, T.banner_bg)
            local fb = fonts.body
            local b = fit(banner, w - 2 * L.pad * s, fb)
            local bw = measure(b, fb)
            text(x + (w - bw) / 2, y + row_h / 2, b, T.banner_text, fb)
        end))
        y += row_h
    end
    local ok_r, list_h = pcall(draw_rows, view, x, y, w, s)
    part("rows", ok_r, list_h)
    if ok_r and type(list_h) == "number" then
        y += list_h
    else
        y += math.max(1, if type(view.rows) == "table" then #view.rows else 1) * row_h
    end
    if L.show_footer ~= false then
        local fh = (tonumber(L.footer_h) or 38) * s
        part("footer", pcall(draw_footer, x, y, w, fh, rad, s))
        y += fh
    end
    -- help line for the selected row / notices (press again to confirm); PC only
    local help = view.help
    if type(help) == "string" and #help > 0 then
        local ok_h, hb = pcall(function(): number
            local fs = fonts.small
            local pad = L.pad * s
            local lh = line_height(fs)
            local lines = wrap_lines(help, w - 2 * pad, fs, 3)
            local h = pad + #lines * (lh + 3 * s)
            local hy = y + 6 * s
            rect(x, hy, w, h, T.help_bg, nil, rad)
            for i, l in ipairs(lines) do
                text(x + pad, hy + pad / 2 + (i - 1) * (lh + 3 * s) + lh / 2, l, T.help_text, fs)
            end
            return h + 6 * s
        end)
        part("help", ok_h, hb)
        if ok_h and type(hb) == "number" then
            y += hb
        end
    end
    if type(view.textbox) == "table" then
        part("text box", pcall(draw_textbox, view.textbox, x, y + 6 * s, w, s))
    end
end

return UI
