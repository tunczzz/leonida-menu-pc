-- Leonida Menu (PC) - section "misc_v07": the v0.7 Misc pages.
--
-- Pages (docs/v07/spec_v07.json ids): misc, esp, effects, overlay, game_mods, camera, view_camera,
-- screen_effects, post_effects, post_effect_list, vi_patches, navigation, mission_replay, mission_list.
-- Main Menu rows: "Game Mods Menu" and "Misc Menu".
-- Helper modules (required from here, each under 200 KB): misc_v07_cam.luau (every camera row, camera
-- shake, no slow-motion camera), misc_v07_esp.luau (ESP), data/misc_postfx.luau (Post effect list names,
-- loaded on the first open of that list), data/misc_missions.luau (mission start places, loaded on the
-- first open of a mission chapter).
-- Row-by-row notes (implemented / approximated / PS5 only, natives): docs/sections_v07/misc.md.
--
-- Rules kept here (docs/CORE_API.md section 9): every variable is local; no natives in init or at the
-- top level; natives are written literally and wrapped in pcall; toggles undo what they changed;
-- nothing saves the game or writes save data (Mission Replay never jumps the story: it only marks the
-- mission's start place on the map).
--
-- Sources for native usage (GTA VI 1.0.2.1):
--   VISE::_SET / _CLEAR / _GET_TIMECYCLE_VAR*: VISE docs/luau-cookbook.md "Holding a Timecycle Variable";
--     variable names from the game's timecycle tables (input/loader-all-strings.txt).
--   Post-fx stacks by JOAAT32 hash (_PLAY / _STOP / _IS_..._PLAYING_ANIMPOSTFX_STACKHASH,
--     _SET_ANIMPOSTFX_STRENGTH u32,f32), timecycle modifier by hash, SET_NIGHTVISION: VISE
--     docs/re-deep/interiors-props-timecycles-1.0.2.1.md, VISE Menu trainer.cpp "Visual FX / PostFX".
--   MAP::_SET_SHOW_MINIMAP_OVERRIDE (DISPLAY_RADAR replacement), HUD::_SET_NEW_WAYPOINT_AT_COORD (unpacked
--     floats), MAP::SET_WAYPOINT_OFF: VISE docs/re-deep/cam-hud-streaming-1.0.2.1.md section 2.
--   Map fog reveal: World's reveal (Kerosene src/world.cpp revealMap), else the same calls here.
--   MISC::GET_FRAME_TIME: VISE docs/natives-verified-1.0.2.1.md.
--   Story mission list (read only): vise.story.list_missions / flow_active_* (VISE docs/story-flow.md).
--   Drunk walk: PED::_SET_PED_DRUNKNESS / _RESET_PED_DRUNKNESS, AUDIO::SET_PED_IS_DRUNK (the v0.5b Fun code).

local PADX = require("leonida/pad") -- controller reads with the helper fallback
local S = {}

local CAM = require("leonida/sections/misc_v07_cam")
local ESP = require("leonida/sections/misc_v07_esp")

local L: any = nil
local UI: any = nil
local IN: any = nil

-- rows other code needs to reach
local R: any = {}
local CR: any = CAM.rows
local ER: any = ESP.rows

local st: any = {
    started = false,
    slowmo = false,
    fx_stack = nil, -- post-fx stack started from the Post effect list
    fx_name = nil,
    tc_name = nil, -- timecycle modifier set from the Post effect list
    hud_at = 0,
    overlay = { ft = 1 / 60, at = 0 },
    nav = { depth = 0, top = nil, mem = {} },
    grade = {}, -- [stack hash] = strength we hold (Effects Menu)
    grade_own = {}, -- [stack hash] = true when this menu started the effect (false: the game's)
    grade_at = 0,
    grain = false,
    nv_stack = false,
    drunk = { at = 0, stack = false },
    replay = nil, -- { title, x, y, z }
    mission_at = 0,
    mission_active = false,
    story_active = {},
    area = { at = 0, id = -1, name = "", shown = -100 }, -- Area logo on every arrival
    naked = { at = 0, since = 0 }, -- No clothing: seen_ped / seen_model, done_ped / done_model
    lucia_at = 0, -- Lucia replaced by: next state check
}

local function safe(tag: string, fn: any, ...: any)
    local ok, err = pcall(fn, ...)
    if not ok and L ~= nil then
        L.log_once("misc_v07|" .. tag, "misc_v07: " .. tag .. " failed: " .. L.err_text(err))
    end
end

local function now(): number
    return L.time()
end

local function split(s: string): { string }
    local t = {}
    for part in string.gmatch(s, "[^|]+") do
        table.insert(t, part)
    end
    return t
end

-- JOAAT32 of a game asset-table name: the table prints "_" as a space ("Player HealthHit" = Player_HealthHit).
local function asset_hash(label: string): number
    local name = string.gsub(label, " ", "_")
    return vise.joaat(name)
end

local function pad_down(b: string): boolean
    local ok, d = pcall(PADX.is_down, b)
    return ok and d == true
end

local function pad_pressed(b: string): boolean
    local ok, d = pcall(PADX.just_pressed, b)
    return ok and d == true
end

local function find_row(page_id: string, label: string): any
    local p = L.get_page(page_id)
    if p == nil then
        return nil
    end
    for _, r in ipairs(p:rows_list()) do
        if L.row_label(r) == label then
            return r
        end
    end
    return nil
end

-- Row icon: spec_v07 gives 32-bit icon hashes; the core may map them to glyphs (L.icon). Without that
-- map no icon is drawn (LOOK.md: only rows with opts.icon show one). Rows also carry icon_hash.
local function icon(h: string): string?
    local f = L.icon
    if type(f) == "function" then
        local ok, g = pcall(f, h)
        if ok and type(g) == "string" then
            return g
        end
    end
    return nil
end

local function ic(t: any, h: string): any
    t.icon_hash = h
    t.icon = icon(h)
    return t
end

-- A row the PC build cannot do: greyed, "PS5 only", pressing it says why.
local function na(why: string): any
    return {
        enabled = false,
        disabled_text = "Not available on PC: " .. why,
        value_text = function()
            return "PS5 only"
        end,
    }
end

local function merge(a: any, b: any): any
    local t = table.clone(a)
    for k, v in pairs(b) do
        t[k] = v
    end
    return t
end

---------------------------------------------------------------------------------------------- screen effects (timecycle variables)

-- Timecycle variables held by the screen-effect toggles (VISE::_SET_TIMECYCLE_VAR_OVERRIDE). A name the
-- game does not have is refused by VISE (false) and simply not held.
local FX_VARS: { [string]: { { any } } } = {
    vignette = {
        { "postfx_vignetting_intensity", 0 },
        { "postfx_vignette_intensity", 0 },
        { "blur_vignetting_intensity", 0 },
    },
    dof = {
        { "dof_blur_mid", 0 },
        { "dof_blur_far", 0 },
        { "dof_enable_hq", 0 },
        { "dof_hq_smallblur", 0 },
        { "dof_hq_shallowdof", 0 },
        { "environmental_blur_size", 0 },
    },
    -- the darker top and bottom of the screen (the screen gradient): the top and bottom colours take
    -- the game's own middle colour each time they are applied (a name instead of a number = copy it)
    edges = {
        { "postfx_grad_top_col_r", "postfx_grad_middle_col_r" },
        { "postfx_grad_top_col_g", "postfx_grad_middle_col_g" },
        { "postfx_grad_top_col_b", "postfx_grad_middle_col_b" },
        { "postfx_grad_bottom_col_r", "postfx_grad_middle_col_r" },
        { "postfx_grad_bottom_col_g", "postfx_grad_middle_col_g" },
        { "postfx_grad_bottom_col_b", "postfx_grad_middle_col_b" },
    },
    flare = {
        { "lens_artefacts_intensity", 0 },
        { "lens_artefacts_min_exp_intensity", 0 },
        { "lens_artefacts_max_exp_intensity", 0 },
        { "lens_flares", 0 },
    },
    bloom = {
        { "postfx_intensity_bloom", 0 },
        { "postfx_bloom_intensity", 0 },
    },
    blur = {
        { "postfx_motionblurlength", 0 },
    },
}

local fx_held: { [string]: number } = {}
local fx_hashes: { [string]: { number } } = {}

local function fx_hash_list(group: string): { number }
    local h = fx_hashes[group]
    if h == nil then
        h = {}
        for _, v in ipairs(FX_VARS[group]) do
            table.insert(h, vise.joaat(v[1]))
        end
        fx_hashes[group] = h
    end
    return h
end

local function fx_apply(group: string): number
    local n = 0
    local hashes = fx_hash_list(group)
    for i, v in ipairs(FX_VARS[group]) do
        local value = v[2]
        if type(value) == "string" then
            -- the game's value of another variable this frame (NaN when the game has no such variable)
            local okg, g = pcall(vise.native.call, "VISE::_GET_TIMECYCLE_VAR", "u32->f32", vise.joaat(value))
            value = if okg and type(g) == "number" and g == g then g else nil
        end
        if value ~= nil then
            local ok, held = pcall(vise.native.call, "VISE::_SET_TIMECYCLE_VAR_OVERRIDE", "u32,f32->b", hashes[i], value)
            if ok and held == true then
                n += 1
            end
        end
    end
    fx_held[group] = n
    return n
end

local function fx_clear(group: string)
    for _, h in ipairs(fx_hash_list(group)) do
        pcall(vise.native.call, "VISE::_CLEAR_TIMECYCLE_VAR_OVERRIDE", "u32->b", h)
    end
    fx_held[group] = nil
end

-- A toggle that holds one group of timecycle variables.
local function fx_toggle(page: any, group: string, label: string, help: string): any
    return page:toggle({
        label = label,
        help = help,
        on_enable = function(_row)
            if fx_apply(group) == 0 then
                L.log_once("misc_v07|fx|" .. group, "misc_v07: " .. label .. ": no timecycle variable taken (VISE build without timecycle_vars?)")
                L.notify(label .. ": not available on this VISE")
            end
        end,
        on_disable = function(_row)
            fx_clear(group)
        end,
        value_text = function(row)
            if row.value and fx_held[group] == 0 then
                return "not available"
            end
            return nil
        end,
    })
end

-- Two rows, one variable (spec "Same variable as ..."): the mirror row switches the master row and
-- the master's changes show on the mirror.
local function mirror(row: any, master: any)
    if master == nil then
        return
    end
    row.opts.on_enable = function()
        L.set(master, true)
    end
    row.opts.on_disable = function()
        L.set(master, false)
    end
    local prev = master.opts.on_change
    master.opts.on_change = function(on: boolean, m: any)
        if type(prev) == "function" then
            prev(on, m)
        end
        L.set(row, on)
    end
end

-- timecycle overrides are re-asserted now and then (another script may clear them); the dark-edges
-- copy follows the game's middle colour (time of day, weather) every second
local fx_next = 0
local fx_next_edges = 0
local function fx_tick()
    local t = now()
    if fx_held.edges ~= nil and t >= fx_next_edges then
        fx_next_edges = t + 1
        fx_apply("edges")
    end
    if t < fx_next then
        return
    end
    fx_next = t + 10
    for group, n in pairs(fx_held) do
        if n > 0 and group ~= "edges" then
            fx_apply(group)
        end
    end
end

---------------------------------------------------------------------------------------------- post-fx stacks

local function stack_play(h: number): boolean
    return (pcall(vise.native.call, "GRAPHICS::_PLAY_ANIMPOSTFX_STACKHASH", "u32->", h))
end

local function stack_stop(h: number)
    pcall(vise.native.call, "GRAPHICS::_STOP_ANIMPOSTFX_STACKHASH", "u32->", h)
end

local function stack_playing(h: number): boolean
    local ok, yes = pcall(vise.native.call, "GRAPHICS::_IS_ANIMPOSTFX_STACKHASH_PLAYING", "u32->b", h)
    return ok and yes == true
end

---------------------------------------------------------------------------------------------- Effects Menu (colour grading)
-- The game's own photo-mode grading effects (post-fx stacks "PhotoMode ExposureMax" ...), played at a
-- strength from the slider's distance to its neutral value (Max above, Min below).

local GRADES: { any } = {
    { label = "Exposure", min = -100, max = 100, step = 2, default = 0, up = "PhotoMode ExposureMax", down = "PhotoMode ExposureMin", help = "Exposure grading (the game's photo-mode exposure effect)." },
    { label = "Contrast", min = -100, max = 100, step = 2, default = 0, up = "Mode HiContrast", down = nil, help = "Contrast grading: above 0 the game's high-contrast effect. PC: below 0 has no game effect to use." },
    { label = "Highlights", min = -100, max = 100, step = 2, default = 0, up = "PhotoMode HighlightsBright", down = "PhotoMode HighlightsDark", help = "Highlights grading (photo-mode highlights effect)." },
    { label = "Shadows", min = 0, max = 100, step = 1, default = 50, up = "PhotoMode ShadowsBright", down = "PhotoMode ShadowsDark", help = "Shadows grading; 50 = the game's." },
    { label = "Saturation", min = 0, max = 100, step = 1, default = 50, up = "PhotoMode VibrancyMax", down = "PhotoMode VibrancyMin", help = "Colour saturation; 50 = the game's." },
    { label = "Sharpness", min = 0, max = 100, step = 1, default = 0, pc = false, help = "Sharpen filter." },
    { label = "Grain", min = 0, max = 100, step = 1, default = 0, grain = true, help = "Film grain (the game's postfx noise)." },
    { label = "Temperature", min = -100, max = 100, step = 2, default = 0, float = true, up = "PhotoMode ColorTempMax", down = "PhotoMode ColorTempMin", help = "Colour temperature: warmer above 0, cooler below." },
    { label = "Tint", min = -100, max = 100, step = 2, default = 0, float = true, up = "PhotoMode ColorTintMax", down = "PhotoMode ColorTintMin", help = "Green / magenta tint." },
    { label = "Gamma", min = 0, max = 100, step = 1, default = 50, up = "PhotoMode GammaMax", down = "PhotoMode GammaMin", help = "Gamma; 50 = the game's." },
    { label = "Lens flare", min = 0, max = 100, step = 1, default = 50, up = "PhotoMode LensFlaresMax", down = "PhotoMode LensFlaresMin", help = "Lens flare intensity; 50 = the game's." },
    { label = "Bloom", min = 0, max = 100, step = 1, default = 50, up = "PhotoMode BloomMax", down = "PhotoMode BloomMin", help = "Bloom intensity; 50 = the game's." },
    { label = "Chromatic aberration", min = 0, max = 100, step = 1, default = 0, up = "PhotoMode ChromaticAberration", down = nil, help = "Chromatic aberration." },
}
local GRAIN_VAR = "postfx_noise"

local function grade_hold(name: string?, strength: number)
    if name == nil then
        return
    end
    local h = asset_hash(name)
    if strength <= 0.001 then
        if st.grade[h] ~= nil then
            -- only an effect this menu started is stopped; one the game was already playing (photo
            -- mode) gets its full strength back
            if st.grade_own[h] then
                stack_stop(h)
            else
                pcall(vise.native.call, "GRAPHICS::_SET_ANIMPOSTFX_STRENGTH", "u32,f32->", h, 1.0)
            end
            st.grade[h] = nil
            st.grade_own[h] = nil
        end
        return
    end
    if st.grade[h] == nil then
        if stack_playing(h) then
            st.grade_own[h] = false
        else
            stack_play(h)
            st.grade_own[h] = true
        end
    end
    st.grade[h] = strength
    pcall(vise.native.call, "GRAPHICS::_SET_ANIMPOSTFX_STRENGTH", "u32,f32->", h, strength)
end

local function grade_apply(g: any, v: number)
    if g.grain then
        if v <= 0 then
            if st.grain then
                pcall(vise.native.call, "VISE::_CLEAR_TIMECYCLE_VAR_OVERRIDE", "u32->b", vise.joaat(GRAIN_VAR))
                st.grain = false
            end
        else
            local ok, held = pcall(vise.native.call, "VISE::_SET_TIMECYCLE_VAR_OVERRIDE", "u32,f32->b", vise.joaat(GRAIN_VAR), v / 100 * 0.6)
            st.grain = ok and held == true
        end
        return
    end
    if g.up == nil and g.down == nil then
        return
    end
    local neutral = g.default
    local span = if v >= neutral then g.max - neutral else neutral - g.min
    local d = v - neutral
    local s = if span > 0 then math.clamp(math.abs(d) / span, 0, 1) else 0
    if d > 0 then
        grade_hold(g.down, 0)
        grade_hold(g.up, s)
    elseif d < 0 then
        grade_hold(g.up, 0)
        grade_hold(g.down, s)
    else
        grade_hold(g.up, 0)
        grade_hold(g.down, 0)
    end
end

-- every 5 s: an effect the game stopped (a cutscene, a respawn) plays again
local function grade_tick()
    if now() < st.grade_at then
        return
    end
    st.grade_at = now() + 5
    for h, s in pairs(st.grade) do
        if not stack_playing(h) then
            stack_play(h)
            st.grade_own[h] = true
            pcall(vise.native.call, "GRAPHICS::_SET_ANIMPOSTFX_STRENGTH", "u32,f32->", h, s)
        end
    end
    if st.grain and R.grades ~= nil then
        for _, row in ipairs(R.grades) do
            if row.opts.grade ~= nil and row.opts.grade.grain then
                grade_apply(row.opts.grade, row.value)
            end
        end
    end
end

local function grades_reset()
    if R.grades == nil then
        return
    end
    for _, row in ipairs(R.grades) do
        L.set(row, row.default)
    end
end

local function grades_release()
    for h, _ in pairs(st.grade) do
        if st.grade_own[h] then
            stack_stop(h)
        else
            pcall(vise.native.call, "GRAPHICS::_SET_ANIMPOSTFX_STRENGTH", "u32,f32->", h, 1.0)
        end
    end
    st.grade = {}
    st.grade_own = {}
    if st.grain then
        pcall(vise.native.call, "VISE::_CLEAR_TIMECYCLE_VAR_OVERRIDE", "u32->b", vise.joaat(GRAIN_VAR))
        st.grain = false
    end
end

---------------------------------------------------------------------------------------------- Post effect list

local function stop_postfx()
    if st.fx_stack ~= nil then
        stack_stop(st.fx_stack)
        st.fx_stack = nil
        st.fx_name = nil
    end
end

local function clear_effect()
    stop_postfx()
    if st.tc_name ~= nil then
        pcall(vise.native.call, "GRAPHICS::CLEAR_TIMECYCLE_MODIFIER", "->")
        st.tc_name = nil
    end
end

local function play_postfx(label: string)
    stop_postfx()
    local h = asset_hash(label)
    if stack_play(h) then
        st.fx_stack = h
        st.fx_name = label
        L.notify(label)
    else
        L.notify("The game refused it")
    end
end

local function set_timecycle(label: string)
    local h = asset_hash(label)
    local ok, err = pcall(vise.native.call, "GRAPHICS::_SET_TIMECYCLE_MODIFIER_BY_HASH", "u32->", h)
    if ok then
        pcall(vise.native.call, "GRAPHICS::SET_TIMECYCLE_MODIFIER_STRENGTH", "f32->", 1.0)
        st.tc_name = label
        L.notify(label)
    else
        L.notify("The game refused it")
        L.log("misc_v07: timecycle " .. label .. ": " .. L.err_text(err))
    end
end

-- PS5 param: 0 = Screen effects, 1 (65536) = Camera & grading, 2 (131072) = Fog & haze, 3 = UFO effects
local function effect_kind(param: any): number
    local p = tonumber(param) or 0
    if p >= 65536 then
        p = p // 65536
    end
    return math.clamp(math.floor(p), 0, 3)
end

local EFFECT_TITLES = { "Screen effects", "Camera & grading", "Fog & haze", "UFO effects" }
local postfx_data: any = nil
local postfx_lists: { [number]: { string } } = {}

local function effect_names(kind: number): { string }
    local names = postfx_lists[kind]
    if names ~= nil then
        return names
    end
    if postfx_data == nil then
        local ok, d = pcall(require, "leonida/sections/data/misc_postfx") -- vise-validate: ignore
        if ok and type(d) == "table" then
            postfx_data = d
        else
            L.log_once("misc_v07|postfx_data", "misc_v07: data/misc_postfx.luau missing: " .. tostring(d))
            postfx_data = {}
        end
    end
    local s = if kind == 0 then postfx_data.postfx elseif kind == 1 then postfx_data.timecycle elseif kind == 2 then postfx_data.fog else postfx_data.ufo
    names = if type(s) == "string" then split(s) else {}
    postfx_lists[kind] = names
    return names
end

---------------------------------------------------------------------------------------------- Screen Effects extras

local NV_STACK = "EquipmentNightVision"
-- the night-vision post-fx stack GRAPHICS::SET_NIGHTVISION starts (binary verified, VISE
-- docs/re-deep/interiors-props-timecycles-1.0.2.1.md section 1.5)
local NV_STACK_VERIFIED = 0xBA6F5E18
local DRUNK_STACK = "Player Drunk Distort"
local DRUNK_SHAKE = 0x38208C89

-- the drunk walk / audio is undone on the ped it was put on (a character swap changes L.ped())
local function drunk_sober(ped: string?)
    if ped ~= nil and L.exists(ped) then
        pcall(vise.native.call, "PED::_SET_PED_DRUNKNESS", "h,b,f32->", ped, false, 0.0)
        pcall(vise.native.call, "PED::_RESET_PED_DRUNKNESS", "h->", ped)
        pcall(vise.native.call, "AUDIO::SET_PED_IS_DRUNK", "h,b->", ped, false)
    end
end

local function drunk_apply(ped: string?)
    if ped == nil then
        return
    end
    if st.drunk.ped ~= nil and st.drunk.ped ~= ped then
        drunk_sober(st.drunk.ped)
    end
    st.drunk.ped = ped
    pcall(vise.native.call, "PED::_SET_PED_DRUNKNESS", "h,b,f32->", ped, true, 1.0)
    pcall(vise.native.call, "AUDIO::SET_PED_IS_DRUNK", "h,b->", ped, true)
end

local function drunk_clear(ped: string?)
    drunk_sober(st.drunk.ped)
    if ped ~= nil and ped ~= st.drunk.ped then
        drunk_sober(ped)
    end
    st.drunk.ped = nil
    if st.drunk.stack then
        stack_stop(asset_hash(DRUNK_STACK))
        st.drunk.stack = false
    end
    -- the drunk camera sway is ours only while Camera > Camera shake is Off
    if CR.shake == nil or CR.shake.value == 1 then
        pcall(vise.native.call, "CAMERA::STOP_GAMEPLAY_CAM_SHAKING", "b->", true)
    end
end

local function drunk_tick()
    if L.ped_changed() then
        drunk_apply(L.ped())
    end
    local t = now()
    if t < st.drunk.at then
        return
    end
    st.drunk.at = t + 2
    local h = asset_hash(DRUNK_STACK)
    if not stack_playing(h) then
        st.drunk.stack = stack_play(h)
    end
    if CR.shake == nil or CR.shake.value == 1 then
        local ok, shaking = pcall(vise.native.call, "CAMERA::IS_GAMEPLAY_CAM_SHAKING", "->b")
        if ok and shaking == false then
            pcall(vise.native.call, "CAMERA::SHAKE_GAMEPLAY_CAM", "u32,f32->", DRUNK_SHAKE, 1.0)
        end
    end
end

---------------------------------------------------------------------------------------------- Misc rows

-- Misc > Time while menu is open (Slow motion slows the game while the menu is open)
local function menu_time_tick()
    local open = L.is_open()
    local want_slow = open and R.time_open ~= nil and R.time_open.value == 2
    if type(L.shared) == "table" then
        -- Self > Movement / Time > Slow motion keep their scale every 2 s; they wait while this is set
        L.shared.menu_time_scale = want_slow
    end
    if want_slow and not st.slowmo then
        pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", 0.25)
        st.slowmo = true
    elseif not want_slow and st.slowmo then
        pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", CAM.wanted_time_scale())
        st.slowmo = false
    end
end

-- Map fog reveal: World's job when that section is installed, else the same calls here (Kerosene
-- src/world.cpp revealMap: the single fog map 0x36548962, a point every 25 m, then "should update").
local FOG_MAP = 0x36548962
local function reveal_map()
    local fn = if type(L.world) == "table" then L.world.reveal_map else nil
    if type(fn) == "function" then
        fn()
        return
    end
    L.notify("Revealing map fog ...")
    local sent = 0
    local last_yield = 0
    local slice_end = vise.time.clock() + 0.004
    local give_up = vise.time.clock() + 120
    local y = -8700
    while y <= 9600 do
        local x = -10500
        while x <= 3800 do
            pcall(vise.native.call, "MAP::SET_MINIMAP_FOW_REVEAL_COORDINATE", "v3,u32->", x + 0.0, y + 0.0, 0.0, FOG_MAP)
            sent += 1
            -- a few milliseconds of calls a tick, and never more than 2048 between waits (the VM
            -- step budget of one handler resume)
            if sent % 64 == 0 and (vise.time.clock() >= slice_end or sent - last_yield >= 2048) then
                last_yield = sent
                L.wait(0)
                if vise.time.clock() > give_up then
                    -- what was revealed so far still shows
                    pcall(vise.native.call, "MAP::_SET_MINIMAP_FOW_SHOULD_UPDATE", "b,u32->", true, FOG_MAP)
                    L.notify("Map fog: stopped after 120 s")
                    return
                end
                slice_end = vise.time.clock() + 0.004
            end
            x += 25
        end
        y += 25
    end
    pcall(vise.native.call, "MAP::_SET_MINIMAP_FOW_SHOULD_UPDATE", "b,u32->", true, FOG_MAP)
    L.notify("Map fog revealed")
end

---------------------------------------------------------------------------------------------- Overlay Menu

local function overlay_tick()
    local fps_on = R.ov_fps ~= nil and R.ov_fps.value
    local ft_on = R.ov_ft ~= nil and R.ov_ft.value
    if not fps_on and not ft_on then
        return
    end
    local ok, f = pcall(vise.native.call, "MISC::GET_FRAME_TIME", "->f32")
    if not ok or type(f) ~= "number" or f ~= f or f <= 0 or f > 1 then
        f = L.dt()
    end
    if f > 0 then
        st.overlay.ft = st.overlay.ft * 0.9 + f * 0.1
    end
end

---------------------------------------------------------------------------------------------- Navigation

-- Remember submenu rows: On = opening a page again puts the cursor back on the row you left from
-- (and going back keeps the parent's row, the core's own behaviour); Off = every page opens at the top
-- and going back returns to the top too.
local function nav_tick()
    local stack = if type(L.state) == "table" then L.state.stack else nil
    if type(stack) ~= "table" then
        return
    end
    local nav = st.nav
    local n = #stack
    local top = stack[n]
    local remember = R.nav_remember == nil or R.nav_remember.value
    if top ~= nil and top ~= nav.top then
        if n > nav.depth then
            -- a page was opened
            if remember and top.sel_row == nil then
                local r = nav.mem[top.page]
                local p = L.get_page(top.page)
                if r ~= nil and p ~= nil and table.find(p:rows_list(), r) ~= nil then
                    top.sel_row = r
                end
            end
        elseif n < nav.depth and not remember then
            -- went back
            top.sel = 1
            top.first = 1
            top.sel_row = nil
        end
    end
    if top ~= nil and top.sel_row ~= nil then
        nav.mem[top.page] = top.sel_row
    end
    nav.depth = n
    nav.top = top
end

local function hints_text(): string
    local name = IN.name
    if type(name) ~= "function" then
        return ""
    end
    return name("accept") .. " select   " .. name("back") .. " back   " .. name("alt") .. " hotkey   " .. name("left") .. "/" .. name("right") .. " change"
end

---------------------------------------------------------------------------------------------- VI-Patches Freecam hotkey

-- true when R3 + `button` is the open-menu combo or a Settings hotkey (misc_settings)
local function r3_taken(button: string): boolean
    local f = if type(L.shared) == "table" then L.shared.r3_button_taken else nil
    if type(f) == "function" then
        local ok, yes = pcall(f, button)
        return ok and yes == true
    end
    return false
end

---------------------------------------------------------------------------------------------- Misc > Area logo on every arrival
-- PC: no native shows the game's own title card, so the menu shows the area's name itself (approximated).
-- Once a second it reads the script area the player is in (SCRIPT::_GET_SCRIPT_AREA_PED_IS_IN, "h,b->u32",
-- VISE sweep streaming-physics-ai). When it changes, the area's label (MISC::_GET_SCRIPT_AREA_DISPLAY_HASH,
-- else _GET_SCRIPT_AREA_NAME_HASH, both "(int) -> int" upstream, passed as u32) is read with
-- VISE::_GET_TEXT_LABEL and shown for 4 s. An area without words shows nothing.

local area_buf = buffer.create(256)

-- The game's words for an area label hash read by `what` (pcall results), or nil.
local function area_words(ok: boolean, h: any, what: string, area: number): string?
    if not ok or type(h) ~= "number" or h == 0 then
        return nil
    end
    local okt, n = pcall(vise.native.call, "VISE::_GET_TEXT_LABEL", "u32,buf,i32->i32", h, area_buf, 256)
    if okt and type(n) == "number" and n > 0 and n < 256 then
        return buffer.readstring(area_buf, 0, n)
    end
    L.log_once("misc_v07|area_nolabel|" .. what, string.format("misc_v07: Area logo: %s hash 0x%08X of area 0x%08X has no game words", what, h, area))
    return nil
end

local function show_area(name: string)
    if type(vise.gameui) == "table" then
        local oka, yes = pcall(vise.gameui.available)
        if oka and yes == true then
            local ok, id = pcall(vise.gameui.notice, "big", name, "", nil, 4)
            if ok and type(id) == "number" then
                return
            end
        end
    end
    L.notify(name, { seconds = 4, log = false })
end

local function area_tick()
    local a = st.area
    local t = now()
    if t < a.at then
        return
    end
    a.at = t + 1
    local me = L.ped()
    if me == nil then
        return
    end
    local okf, faded = pcall(vise.native.call, "CAMERA::IS_SCREEN_FADED_OUT", "->b")
    if okf and faded == true then
        return -- read again after the fade, so an arrival behind a fade still shows
    end
    local ok, area = pcall(vise.native.call, "SCRIPT::_GET_SCRIPT_AREA_PED_IS_IN", "h,b->u32", me, false)
    if not ok or type(area) ~= "number" then
        L.log_once("misc_v07|area_read", "misc_v07: Area logo: the script area read failed: " .. tostring(area))
        return
    end
    if area == a.id then
        return
    end
    local first = a.id == -1
    a.id = area
    if first or area == 0 then
        return -- switching on, or leaving every area: nothing to show
    end
    local okd, dh = pcall(vise.native.call, "MISC::_GET_SCRIPT_AREA_DISPLAY_HASH", "u32->u32", area)
    local name = area_words(okd, dh, "display", area)
    if name == nil then
        local okn, nh = pcall(vise.native.call, "MISC::_GET_SCRIPT_AREA_NAME_HASH", "u32->u32", area)
        name = area_words(okn, nh, "name", area)
    end
    if name == nil or #name == 0 then
        return
    end
    -- an edge walked along: the same name again within 30 s is not shown twice
    if name == a.name and t - a.shown < 30 then
        return
    end
    a.name = name
    a.shown = t
    L.log_once("misc_v07|area_ok", string.format("misc_v07: Area logo: area 0x%08X shows '%s'", area, name))
    show_area(name)
end

---------------------------------------------------------------------------------------------- VI-Patches > Lucia replaced by / No clothing
-- Lucia replaced by: Model Changer > Soft swap does it on PC (model_anim's L.shared.model_anim.soft_set).
-- No clothing: the Outfit Menu's Naked (L.shared.wardrobe.naked), again after a ped or model change.

local function soft_set_fn(): any
    local ma = if type(L.shared) == "table" then L.shared.model_anim else nil
    if type(ma) == "table" and type(ma.soft_set) == "function" then
        return ma.soft_set
    end
    return nil
end

local function wardrobe_api(): any
    local w = if type(L.shared) == "table" then L.shared.wardrobe else nil
    if type(w) == "table" and type(w.naked) == "function" and type(w.reset_my_outfit) == "function" then
        return w
    end
    return nil
end

local LUCIA_MODELS = { "", "cs_mandy", "cs_vicki" }

local function lucia_set(index: number)
    local f = soft_set_fn()
    if f == nil then
        return
    end
    local model = LUCIA_MODELS[index]
    local label = if index == 2 then "Mandy" elseif index == 3 then "Vicky" else nil
    st.lucia_at = now() + 3
    local ok, res = pcall(f, "lucia", if model ~= nil and #model > 0 then model else nil, label)
    if not ok then
        L.log("misc_v07: Lucia replaced by: soft_set failed: " .. L.err_text(res))
        L.notify("Lucia replaced by: not possible right now")
        return
    end
    if model ~= nil and #model > 0 then
        L.notify("Lucia plays as " .. tostring(label) .. ": load a save to start")
    end
end

-- The list shows Off again when Model Changer > Soft swap no longer plays Lucia as the listed model (switched
-- off there, or another model picked). Only the shown value changes: a swap set up in the Model Changer is
-- left alone.
local function lucia_sync_tick()
    local r = R.lucia
    if r == nil or r.value == 1 or now() < st.lucia_at then
        return
    end
    st.lucia_at = now() + 1
    local soft = find_row("soft_swap", "Lucia plays as this model")
    if soft ~= nil and (soft.value ~= true or soft.model ~= LUCIA_MODELS[r.value]) then
        r.value = 1
    end
end

local function naked_tick()
    local n = st.naked
    local t = now()
    if t < n.at then
        return
    end
    n.at = t + 1
    local w = wardrobe_api()
    local me = L.ped()
    if w == nil or me == nil then
        return
    end
    local okm, model = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", me)
    local m = if okm and type(model) == "number" then model else 0
    if me ~= n.seen_ped or m ~= n.seen_model then
        n.seen_ped = me
        n.seen_model = m
        n.since = t
        return
    end
    if me == n.done_ped and m == n.done_model then
        return
    end
    -- a new ped or model: wait until it has been the same for 2 s and the screen is not faded
    local okf, faded = pcall(vise.native.call, "CAMERA::IS_SCREEN_FADED_OUT", "->b")
    if t - n.since < 2 or (okf and faded == true) or L.job_running("No clothing") then
        return
    end
    local target = me :: string
    if L.run("No clothing", function()
        w.naked({ target })
    end) then
        n.done_ped = me
        n.done_model = m
    end
end

-- VI-Patches > Freecam (R3 + Left): R3 + D-pad Left toggles it while the menu is closed, unless the
-- open combo or a Settings hotkey uses R3 + Left.
-- VI-Patches > No clothing (Down + R3): R3 + D-pad Down toggles it the same way.
local function freecam_hotkey_tick()
    if L.is_open() or not pad_down("RS") then
        return
    end
    if pad_pressed("DPAD_LEFT") and not r3_taken("DPAD_LEFT") and CR.free2 ~= nil then
        L.set(CR.free2, not CR.free2.value)
        L.notify("Freecam: " .. (if CR.free2.value then "On" else "Off"))
    elseif pad_pressed("DPAD_DOWN") and not r3_taken("DPAD_DOWN") and R.no_clothes ~= nil and wardrobe_api() ~= nil then
        L.set(R.no_clothes, not R.no_clothes.value)
        L.notify("No clothing: " .. (if R.no_clothes.value then "On" else "Off"))
    end
end

---------------------------------------------------------------------------------------------- Mission Replay
-- PC: the story missions come from VISE's story list (read only: titles, chapters, the nodes active now).
-- "Replay (press twice)" puts the mission's start place on the map as the waypoint; the story itself is
-- never changed (a story jump would rewrite progress and the game autosaves it).

local missions_places: { [string]: { number } }? = nil

local function norm_title(s: string): string
    return string.gsub(string.lower(s), "[^%w]", "")
end

local function places(): { [string]: { number } }
    if missions_places ~= nil then
        return missions_places
    end
    local map: { [string]: { number } } = {}
    local ok, d = pcall(require, "leonida/sections/data/misc_missions") -- vise-validate: ignore
    if ok and type(d) == "string" then
        for entry in string.gmatch(d, "[^;]+") do
            local t, x, y, z = string.match(entry, "^(.-)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]*)$")
            if t ~= nil then
                local key = norm_title(t)
                if map[key] == nil then
                    map[key] = { tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0 }
                end
            end
        end
    else
        L.log_once("misc_v07|missions_data", "misc_v07: data/misc_missions.luau missing: " .. tostring(d))
    end
    missions_places = map
    return map
end

local function story_list(): { any }?
    local story = vise.story
    if type(story) ~= "table" or type(story.list_missions) ~= "function" then
        return nil
    end
    local ok, list = pcall(story.list_missions)
    if ok and type(list) == "table" then
        return list
    end
    return nil
end

-- the story nodes active now (read on page open; main tick)
local function story_active(): { [number]: boolean }
    local out: { [number]: boolean } = {}
    local story = vise.story
    if type(story) ~= "table" or type(story.flow_active_count) ~= "function" then
        return out
    end
    local ok, n = pcall(story.flow_active_count)
    if not ok or type(n) ~= "number" then
        return out
    end
    for i = 0, math.min(n, 64) - 1 do
        local okn, h = pcall(story.flow_active_node, i)
        if okn and type(h) == "number" and h ~= 0 then
            out[h] = true
        end
    end
    return out
end

local function mission_title(m: any): string
    if type(m.title) == "string" and #m.title > 0 then
        return m.title
    end
    return string.format("Story node 0x%08X", tonumber(m.node) or 0)
end

local function replay_mark(m: any)
    local title = mission_title(m)
    local p = places()[norm_title(title)]
    if p == nil then
        L.notify(title .. ": no map place known on PC")
        return
    end
    local ok = pcall(vise.native.call, "HUD::_SET_NEW_WAYPOINT_AT_COORD", "f32,f32,f32,i32->", p[1] + 0.0, p[2] + 0.0, p[3] + 0.0, 0)
    if not ok then
        L.notify("The game refused the marker")
        return
    end
    st.replay = { title = title, x = p[1], y = p[2], z = p[3] }
    L.notify("Mission Replay: the mission's marker is on the map.")
end

local function replay_restore()
    local r = st.replay
    if r == nil then
        L.notify("Nothing to restore")
        return
    end
    -- only our marker: the waypoint is switched off when it is still where we put it
    local oka, active = pcall(vise.native.call, "MAP::IS_WAYPOINT_ACTIVE", "->b")
    if oka and active == true then
        local okc, x, y = pcall(vise.native.call, "MAP::_GET_WAYPOINT_COORDS", "->v3")
        if okc and type(x) == "number" and math.abs(x - r.x) < 5 and math.abs(y - r.y) < 5 then
            pcall(vise.native.call, "MAP::SET_WAYPOINT_OFF", "->")
        end
    end
    st.replay = nil
    L.notify("Restored: " .. r.title .. " is off the map")
end

local function mission_status_text(): string
    local t = now()
    if t >= st.mission_at then
        st.mission_at = t + 1
        local ok, yes = pcall(vise.native.call, "VISE::_IS_MISSION_ACTIVE", "->b")
        st.mission_active = ok and yes == true
    end
    if st.mission_active then
        return "Mission running"
    end
    if st.replay ~= nil then
        return "Marker on the map"
    end
    return "none"
end

local MISSION_CAP = 80

local function fill_mission_list(page: any, param: any)
    page:clear()
    local chapter = tonumber(param) or 0
    if chapter >= 65536 then
        chapter = chapter // 65536
    end
    local list = story_list()
    if list == nil then
        page:info({
            label = "Not available on this VISE",
            help = "The mission list comes from VISE's story list (vise.story, VISE 0.9 or newer).",
        })
        return
    end
    st.story_active = story_active()
    local shown, more = 0, 0
    for _, m in ipairs(list) do
        local c = tonumber(m.chapter) or 0
        local mine = if chapter >= 1 and chapter <= 5 then c == chapter else (c < 1 or c > 5)
        if mine then
            if shown >= MISSION_CAP then
                more += 1
            else
                shown += 1
                local title = mission_title(m)
                local cat = tostring(m.category or "Story")
                page:action({
                    label = title,
                    id = "m" .. tostring(m.node),
                    instant = true,
                    confirm = "Press again: the mission's start place goes on the map",
                    help = function(): string?
                        local extra = if m.self_start then " It starts by itself when its time comes." else ""
                        local where = if places()[norm_title(title)] ~= nil then "Replay (press twice) puts its start place on the map." else "No map place is known for it on PC."
                        return cat .. " mission. " .. where .. extra .. " PC: done / not done is save data the menu does not read; the story is never changed."
                    end,
                    value_text = function(): string?
                        if st.replay ~= nil and st.replay.title == title then
                            return "Replay on"
                        end
                        if st.story_active[tonumber(m.node) or -1] then
                            return "Active"
                        end
                        return nil
                    end,
                    on_select = function()
                        replay_mark(m)
                    end,
                })
            end
        end
    end
    if shown == 0 then
        page:info({ label = "None", help = "No mission of this chapter in VISE's story list." })
    end
    if more > 0 then
        page:info({ label = "More not shown", value = tostring(more) })
    end
end

---------------------------------------------------------------------------------------------- pages

local function build_misc()
    local m = L.page("misc", "Misc Menu")
    m:separator("Missions")
    m:submenu("Mission Replay", "mission_replay", ic({ help = "Story missions by chapter; Replay puts a mission's start place on the map. Back up your save first." }, "0x2dfb2f6a"))
    m:toggle(ic(merge(na("Story QTE prompts are handled inside the PS5 game code (QTE hooks); no PC native reads or answers a prompt"), {
        label = "QTE assist (buttons & sticks)",
    }), "0x2dfb2f6a"))
    R.time_open = m:list({
        label = "Time while menu is open",
        items = { "Off", "Slow motion" },
        default = 1,
        help = "Off = the game runs normally; Slow motion = the game slows while the menu is open.",
    })
    m:separator("HUD & map")
    R.hud_always = m:toggle({
        label = "Always show HUD",
        help = "Keeps the minimap shown (PC: the minimap's show flag is set again twice a second, so scripts that hide it are overruled; the player status meters cannot be pinned from a script).",
        on_tick = function()
            if now() >= st.hud_at then
                st.hud_at = now() + 0.5
                pcall(vise.native.call, "MAP::_SET_SHOW_MINIMAP_OVERRIDE", "b->", true)
            end
        end,
        on_disable = function()
            -- shown is the game's own state
            pcall(vise.native.call, "MAP::_SET_SHOW_MINIMAP_OVERRIDE", "b->", true)
        end,
    })
    m:list(ic(merge(na("the PS5 menu patches the GFx minimap mask (MINIMAP_MASKS); MAP::_SET_RADAR_CONFIG_TYPE exists on PC, but no radar config name for a round or square map is confirmed yet"), {
        label = "Minimap shape",
        items = { "Game", "Circle", "Rectangle" },
        default = 1,
    }), "0x21eb8bdf"))
    m:action(ic({
        label = "Reveal map (fog of war)",
        help = "Reveals the whole map fog. The cleared fog is kept in your save the next time the game saves.",
        on_select = function()
            reveal_map()
        end,
    }, "0x21eb8bdf"))
    R.area_logo = m:toggle({
        label = "Area logo on every arrival",
        help = "Shows a place's name each time you enter it (PC: the menu shows the area's name in a big centre message for 4 s, not the game's own title card; areas without a name show nothing).",
        on_enable = function()
            st.area.id = -1 -- the area you are in now is not shown
            st.area.at = 0
        end,
        on_tick = function()
            area_tick()
        end,
    })
    m:submenu("Overlay Menu", "overlay", ic({ help = "FPS, frame time, temperatures, fan speed." }, "0x334bb5e"))
    m:submenu("ESP", "esp", ic({ help = "Lines, boxes, skeletons and labels over the NPCs around you." }, "0xd0346e16"))
    m:separator("Camera & effects")
    m:submenu("View & Camera", "view_camera", ic({ help = "FOV, cameras, driving camera, post effects." }, "0x9620a21d"))
    m:submenu("Effects Menu", "effects", ic({ help = "Colour grading sliders." }, "0x6b01ea3b"))
    m:submenu("Screen Effects", "screen_effects", ic({ help = "Vignette, depth of field, dark edges, lens flare, night vision, drunk." }, "0x334bb5e"))
    m:separator("Display")
    m:toggle(ic(merge(na("the wireframe view is a PS5 render-state patch; no PC native draws the world as wireframe"), {
        label = "Wireframe Render",
    }), "0xdf8bf404"))
    m:toggle(ic(merge(na("the wireframe minimap is a PS5 GFx minimap patch"), {
        label = "Wireframe Map",
    }), "0x21eb8bdf"))
    m:submenu("VI-Patches Menu", "vi_patches", ic({ help = "The PS5 VI-Patches; on PC only the screen and camera ones work." }, "0x4c61354b"))
end

local function build_esp()
    local p = L.page("esp", "ESP")
    local keep = true
    ER.on = p:toggle({
        label = "NPC ESP",
        help = "Draws lines, boxes, skeletons and labels over the NPCs around you, using the options below.",
        on_enable = function()
            ESP.reset()
        end,
        on_disable = function()
            ESP.reset()
        end,
    })
    p:separator("Names")
    ER.pnames = p:toggle({ label = "Ped model names", keep_on_disable_all = keep, help = "Model name of each NPC (Inspector catalogue when installed, else the model hash)." })
    ER.vnames = p:toggle({ label = "Vehicle names", keep_on_disable_all = keep, help = "Names of the vehicles around you." })
    ER.ohash = p:toggle({ label = "Object model hashes", keep_on_disable_all = keep, help = "Model hashes of objects. PC: no object list can be read, so each object you look at (camera ray) gets a label; up to 12 are kept." })
    p:separator("Parts")
    ER.lines = p:toggle({ label = "Snap lines", default = true, keep_on_disable_all = keep, help = "Line from the edge of the screen to each NPC." })
    ER.snap_from = p:list(ic({ label = "Snap line from", items = { "Top", "Centre", "Bottom" }, default = 1, help = "Where the snap lines start." }, "0x7c030a11"))
    ER.box = p:toggle({ label = "Box", default = true, keep_on_disable_all = keep, help = "Box around each NPC." })
    ER.skel = p:toggle({
        label = "Skeleton",
        default = true,
        keep_on_disable_all = keep,
        help = "Bones of the nearest NPCs (4 at a time).",
        value_text = function()
            return if ESP.bones_ok() == false then "not available" else nil
        end,
    })
    ER.head = p:toggle({ label = "Head circle", default = true, keep_on_disable_all = keep, help = "Circle on each NPC's head." })
    p:separator("Info above head")
    ER.i_dist = p:toggle(ic({ label = "Distance (m)", default = true, keep_on_disable_all = keep, help = "Distance to each NPC." }, "0x9d9cbba2"))
    ER.i_health = p:toggle(ic({ label = "Health bar", default = true, keep_on_disable_all = keep, help = "Health bar above each NPC." }, "0x4f4d22fa"))
    ER.i_name = p:toggle(ic({ label = "Model name", default = true, keep_on_disable_all = keep, help = "Model name above each NPC." }, "0xaee1aee3"))
    -- misc_v07_esp.luau reads the names when R.pnames or R.mname is on (its details()), and draws them
    -- when R.i_name or R.pnames is on: both keys are this row
    ER.mname = ER.i_name
    ER.mhash = p:toggle(ic({ label = "Model hash", keep_on_disable_all = keep, help = "Model hash above each NPC." }, "0x7bd4d3d4"))
    ER.rel = p:toggle(ic({ label = "Relationship & status", keep_on_disable_all = keep, help = "Hostile (fighting you) or neutral, and dead / in a vehicle." }, "0xdd7c69a9"))
    ER.weapon = p:toggle(ic({ label = "Weapon in hand", keep_on_disable_all = keep, help = "The weapon each NPC holds." }, "0xa55522db"))
    ER.vehicle = p:toggle(ic({ label = "Vehicle", keep_on_disable_all = keep, help = "The vehicle each NPC sits in." }, "0x682549aa"))
    p:separator("Look")
    ER.line_col = p:list({ label = "Snap line colour", items = ESP.COLORS9, default = 1, help = "Colour of snap lines." })
    ER.box_col = p:list({ label = "Box colour", items = ESP.COLORS9, default = 2, help = "Colour of boxes." })
    ER.skel_col = p:list({ label = "Skeleton colour", items = ESP.COLORS9, default = 1, help = "Colour of skeletons." })
    ER.thick = p:slider({ label = "Line thickness (px)", min = 1, max = 6, step = 1, default = 2, unit = " px", help = "ESP line width." })
    p:separator("Filter")
    ER.animals = p:toggle({ label = "Animals too", keep_on_disable_all = keep, help = "Include animals." })
    ER.dead = p:toggle({ label = "Dead NPCs too", keep_on_disable_all = keep, help = "Include dead peds." })
    ER.onscreen = p:toggle({ label = "Only NPCs on screen", default = true, keep_on_disable_all = keep, help = "Skip NPCs that are off screen." })
    ER.dist = p:slider({ label = "Max distance (m)", min = 10, max = 500, step = 10, default = 100, unit = " m", fast_step = 50, help = "ESP range." })
    ER.max_n = p:slider(ic({ label = "Max NPCs drawn", min = 1, max = 16, step = 1, default = 10, help = "At most this many NPCs are drawn." }, "0x1f05e3a1"))
    p:separator("Sync")
    ER.anchor = p:toggle({ label = "Anchor to the world", default = true, keep_on_disable_all = keep, help = "On: positions are read from the world every game tick (less wobble). Off: every third tick." })
    ER.lag = p:slider({
        label = "Lag compensation (frames)",
        min = 0,
        max = 30,
        step = 1,
        default = 10,
        fmt = function(v: number): string
            return string.format("%.1f frames", v / 10)
        end,
        help = "Frames of prediction (moves the drawing ahead by each NPC's speed) to keep ESP on moving peds.",
    })
end

local function build_effects()
    local p = L.page("effects", "Effects Menu")
    R.grades = {}
    p:action(ic({
        label = "Reset defaults",
        instant = true,
        help = "Resets every effect slider.",
        on_select = function()
            grades_reset()
            L.menu_notice("Effects back to the game's")
        end,
    }, "0x6b01ea3b"))
    for _, g in ipairs(GRADES) do
        local o: any = {
            label = g.label,
            min = g.min,
            max = g.max,
            step = g.step,
            default = g.default,
            help = g.help,
            grade = g,
        }
        if g.float then
            o.fmt = "%.1f"
        end
        if g.pc == false then
            o = merge(o, na("the PS5 menu sets the game's sharpen pass directly; the PC build has no sharpen effect a script can set"))
        else
            o.on_change = function(v: number)
                grade_apply(g, v)
            end
        end
        table.insert(R.grades, p:slider(ic(o, "0x6b01ea3b")))
    end
end

local function build_overlay()
    local p = L.page("overlay", "Overlay Menu")
    R.ov_fps = p:toggle(ic({ label = "FPS", help = "Shows the frame rate on screen (top left)." }, "0xcbc1a33"))
    R.ov_ft = p:toggle(ic({ label = "Frame time (ms)", help = "Shows the frame time in ms (top left)." }, "0xfcb21626"))
    local sensor = "read from the PS5 kernel sensors through the loader; VISE has no hardware-sensor API"
    p:toggle(ic(merge(na(sensor), { label = "CPU temperature" }), "0xb6f927e2"))
    p:toggle(ic(merge(na(sensor), { label = "GPU temperature" }), "0x167c1e61"))
    p:toggle(ic(merge(na("the PS5 fan sensor through the loader; no PC equivalent"), { label = "Fan speed" }), "0x757e9b30"))
    p:list(ic(merge(na("only used by the PS5 temperature rows"), { label = "Temperature unit", items = { "Celsius", "Fahrenheit" }, default = 1 }), "0x7bd4d3d4"))
end

local function build_game_mods()
    local p = L.page("game_mods", "Game Mods Menu")
    p:submenu("Radio Menu", "radio", ic({ help = "Radio stations, songs and options." }, "0x38508032"))
    p:submenu("TV Menu", "tv", ic(merge(na("personal M3U TV channels are fetched and decoded by the PS5 loader helper"), {}), "0x334bb5e"))
    p:toggle(merge(na("Leonida Web: the PS5 loader fetches pages over HTTP and draws them into the phone's GFx app; VISE cannot drive the phone movie or make HTTP requests"), {
        label = "Web Broweser (phone app)",
        default = true,
        -- PS5-only value shown as the spec's default: "Disable all mods" must not flip a greyed row
        keep_on_disable_all = true,
    }))
end

-- the special cameras switch each other off (the two Free cam rows are one camera)
local function cams_exclusive(keep: string)
    for _, k in ipairs({ "free", "wardrobe", "orbit", "topdown" }) do
        if k ~= keep and CR[k] ~= nil then
            L.set(CR[k], false)
        end
    end
    if keep ~= "free" and CR.free2 ~= nil then
        L.set(CR.free2, false)
    end
    -- Self > First person (on foot) has its own camera: it goes off while one of these is on
    local fp = CAM.self_fp_row()
    if fp ~= nil and fp.value == true then
        L.set(fp, false)
    end
end

local function off_later(row: any)
    L.after(0, function()
        L.set(row, false)
    end)
end

local function freecam_toggle(label: string, help: string, other: string): any
    return {
        label = label,
        help = help,
        on_enable = function(row: any)
            cams_exclusive("free")
            if not CAM.freecam_start() then
                L.notify("No player ped right now")
                off_later(row)
                return
            end
            if CR[other] ~= nil then
                L.set(CR[other], true)
            end
        end,
        on_disable = function()
            if CR[other] ~= nil then
                L.set(CR[other], false)
            end
            CAM.freecam_stop()
        end,
    }
end

local function build_camera()
    local p = L.page("camera", "Camera")
    CR.free = p:toggle(freecam_toggle(
        "Free cam (Square: land there)",
        "Free camera: left stick moves, right stick looks, R1 up / L1 down, L3 fast (keyboard: WASD, Space / Ctrl, arrows, Shift). Square (keyboard F) teleports you to the camera.",
        "free2"
    ))
    CR.topdown = p:toggle({
        label = "Top-down cam (up = aim, red line)",
        help = "Camera straight above you; the top of the screen is the aim direction, shown by a red line.",
        on_enable = function()
            cams_exclusive("topdown")
        end,
    })
    CR.td_height = p:slider({ label = "Top-down height (m)", min = 5, max = 200, step = 5, default = 20, unit = " m", fast_step = 25, help = "Height of the top-down camera." })
    CR.wardrobe = p:toggle({
        label = "Wardrobe cam (on foot, frozen)",
        help = "Camera looking at your character (you stand still): right stick turns and zooms, L3 (keyboard Z) switches face / upper body / legs / full body.",
        value_text = function(row: any): string?
            return if row.value then CAM.wardrobe_part() else nil
        end,
        on_enable = function(row: any)
            cams_exclusive("wardrobe")
            local ok, why = CAM.wardrobe_start()
            if not ok then
                L.notify(why or "Wardrobe cam: on foot only")
                off_later(row)
            end
        end,
        on_disable = function()
            CAM.wardrobe_stop()
        end,
    })
    CR.orbit = p:toggle({
        label = "Orbit cam (360)",
        help = "The camera circles around you.",
        on_enable = function()
            cams_exclusive("orbit")
        end,
    })
    CR.orbit_dist = p:slider({ label = "Orbit distance (m, no collision)", min = 2, max = 30, step = 1, default = 6, unit = " m", help = "Orbit camera distance (it goes through walls)." })
    CR.orbit_speed = p:slider({ label = "Orbit speed (deg/s)", min = -90, max = 90, step = 5, default = 20, unit = " deg/s", help = "Orbit speed; below 0 turns the other way." })
    CR.shake = p:list({
        label = "Camera shake",
        items = { "Off", "Hand", "Drunk" },
        default = 1,
        help = "Camera shake: hand-held or drunk (the game's HAND_SHAKE / DRUNK_SHAKE).",
        on_change = function()
            CAM.shake_apply()
        end,
    })
    CR.shake_amt = p:slider({
        label = "Shake amount",
        min = 1,
        max = 30,
        step = 1,
        default = 10,
        fmt = function(v: number): string
            return string.format("%.1f", v / 10)
        end,
        help = "Camera shake strength.",
        on_change = function()
            if CR.shake ~= nil and CR.shake.value > 1 then
                CAM.shake_apply()
            end
        end,
    })
end

local function build_view_camera()
    local vc = L.page("view_camera", "View & Camera")
    CR.fov = vc:slider({
        label = "FOV (50 = game)",
        min = 30,
        max = 120,
        step = 5,
        default = 50,
        help = "Gameplay camera field of view. Not 50: a script camera follows the game's camera with this FOV.",
    })
    vc:action({
        label = "Reset FOV",
        instant = true,
        help = "Back to the game's FOV.",
        on_select = function()
            L.set(CR.fov, 50)
            L.menu_notice("FOV back to the game's")
        end,
    })
    vc:submenu("Camera", "camera", { help = "Free cam, top-down, wardrobe, orbit, shake." })
    vc:submenu("Post Effects Camera Menu", "post_effects", { help = "The game's screen effects and timecycle modifiers." })
    vc:separator("Gameplay camera")
    CR.drive = vc:list({
        label = "Driving camera",
        items = { "Off", "Close", "Far", "Very far", "Low & wide" },
        default = 1,
        help = "Vehicle camera distance and height (a script camera behind the vehicle that follows your camera).",
    })
    CR.fpveh = vc:toggle({
        label = "First person in vehicles (?)",
        help = "First-person view in vehicles (a script camera at the driver's head).",
    })
    CR.noslow = vc:toggle({
        label = "No slow-motion camera",
        help = "No cinematic slow-motion view after a strong crash (PC: after a hard crash the cinematic camera is closed and the time scale put back for 3 s).",
    })
end

local function build_screen_effects()
    local se = L.page("screen_effects", "Screen Effects")
    R.no_vignette = fx_toggle(se, "vignette", "No vignette", "Removes the screen vignette.")
    R.no_dof = fx_toggle(se, "dof", "No depth of field", "Removes depth-of-field blur.")
    R.no_edges = fx_toggle(se, "edges", "No dark edges", "Removes the dark screen edges.")
    R.no_flare = fx_toggle(se, "flare", "No lens flare", "Removes lens flares.")
    se:toggle({
        label = "Night vision",
        help = "Night vision screen effect (the game's night-vision post effect).",
        on_enable = function()
            st.nv_hash = asset_hash(NV_STACK)
            st.nv_named = true
            st.nv_at = now() + 2
            st.nv_stack = stack_play(st.nv_hash)
        end,
        on_tick = function()
            -- played again if the game stopped it (every 2 s). If the named stack never plays, the
            -- binary-verified night-vision stack (the one SET_NIGHTVISION starts) is used instead.
            if now() >= (st.nv_at or 0) then
                st.nv_at = now() + 2
                local h = st.nv_hash or asset_hash(NV_STACK)
                if not stack_playing(h) then
                    if st.nv_named then
                        st.nv_named = false
                        h = NV_STACK_VERIFIED
                        st.nv_hash = h
                        L.log_once("misc_v07|nv", "misc_v07: Night vision: " .. NV_STACK .. " did not play; using stack 0xBA6F5E18")
                    end
                    st.nv_stack = stack_play(h)
                end
            end
        end,
        on_disable = function()
            local h = st.nv_hash or asset_hash(NV_STACK)
            -- the verified stack is also the goggles' effect: leave it to the goggles row while that is on
            if h ~= NV_STACK_VERIFIED or R.nv_goggles == nil or not R.nv_goggles.value then
                stack_stop(h)
            end
            st.nv_stack = false
            st.nv_hash = nil
        end,
    })
    R.nv_goggles = se:toggle({
        label = "Night vision goggles",
        help = "The game's night-vision goggles view.",
        on_enable = function()
            pcall(vise.native.call, "GRAPHICS::SET_NIGHTVISION", "b->", true)
        end,
        on_disable = function()
            pcall(vise.native.call, "GRAPHICS::SET_NIGHTVISION", "b->", false)
        end,
    })
    se:toggle({
        label = "Drunk mode",
        help = "Drunk walk and camera.",
        on_enable = function()
            st.drunk.at = 0
            drunk_apply(L.ped())
        end,
        on_tick = function()
            drunk_tick()
        end,
        on_disable = function()
            drunk_clear(L.ped())
        end,
    })
end

local function build_post_effects()
    local pe = L.page("post_effects", "Post effects")
    pe:action({
        label = "Clear effect",
        instant = true,
        help = "Stops the post effect / timecycle started from these lists.",
        on_select = function()
            clear_effect()
            L.menu_notice("Effect cleared")
        end,
    })
    pe:submenu("Screen effects", "post_effect_list", { param = 0, help = "The game's screen (post-fx) effects: press to play." })
    pe:submenu("Camera & grading", "post_effect_list", { param = 65536, help = "Camera / colour-grading timecycle modifiers." })
    pe:submenu("Fog & haze", "post_effect_list", { param = 131072, help = "Fog and haze modifiers." })

    L.page("post_effect_list", "Post effect list", {
        on_open = function(page: any, param: any)
            local kind = effect_kind(param)
            page:clear()
            local tc = kind == 1 or kind == 2
            local group = EFFECT_TITLES[kind + 1] or "Post effect list"
            for _, name in ipairs(effect_names(kind)) do
                page:action({
                    label = name,
                    instant = true,
                    help = group .. ": " .. (if tc then "timecycle modifier until \"Clear effect\"." else "screen effect until \"Clear effect\"."),
                    value_text = function()
                        if (tc and st.tc_name == name) or (not tc and st.fx_name == name) then
                            return "on"
                        end
                        return nil
                    end,
                    on_select = function()
                        if tc then
                            set_timecycle(name)
                        else
                            play_postfx(name)
                        end
                    end,
                })
            end
            if #page:rows_list() == 0 then
                page:info({ label = "(none)", help = "data/misc_postfx.luau is missing." })
            end
        end,
    })
end

local function build_vi_patches()
    local vp = L.page("vi_patches", "VI-Patches Menu")
    local exe = "a patch of the PS5 game executable applied by the PS5 loader; on PC use VODKA / the game's settings"
    vp:list(merge(na("40 / 60 FPS / unlock is a PS5 VI-Patch; on PC the frame rate is VODKA / game settings"), { label = "FPS", items = { "Game", "40 FPS", "60 FPS", "Unlock FPS" }, default = 1 }))
    vp:toggle(merge(na(exe .. " (PS5 120 Hz video-out mode)"), { label = "120 Hz (restart)" }))
    vp:list(merge(na(exe), { label = "Resolution (restart)", items = { "Game", "1080p", "720p" }, default = 1 }))
    vp:list(merge(na(exe .. " (PS5 Pro only)"), { label = "PS5 Pro preset (restart)", items = { "Game", "PS5 preset with TAA", "PS5 preset with PSSR" }, default = 1 }))
    vp:list(merge(na(exe), { label = "Ultrawide (restart)", items = { "Off", "21:9", "32:9" }, default = 1 }))
    vp:toggle(merge(na(exe .. " (boot-time patch)"), { label = "Skip intro logos (restart)" }))
    vp:list(merge(na(exe), { label = "Weather fix", items = { "Weather fix", "Weather fix Classic", "Off" }, default = 1 }))
    fx_toggle(vp, "bloom", "No Bloom", "Removes bloom (holds the bloom timecycle values at 0).")
    local edges = vp:toggle({ label = "No Dark Edges", help = "Same as Screen Effects > No dark edges." })
    R.no_motion_blur = vp:toggle({
        label = "No Motion Blur",
        help = "Removes motion blur.",
        on_enable = function()
            if fx_apply("blur") == 0 then
                L.log_once("misc_v07|fx|blur", "misc_v07: No Motion Blur: timecycle variable not taken; the camera limit still applies")
            end
        end,
        on_tick = function()
            pcall(vise.native.call, "CAMERA::SET_GAMEPLAY_CAM_MAX_MOTION_BLUR_STRENGTH_THIS_UPDATE", "f32->", 0.0)
        end,
        on_disable = function()
            fx_clear("blur")
        end,
    })
    local vig = vp:toggle({ label = "No Vignette", help = "Same as Screen Effects > No vignette." })
    local dof = vp:toggle({ label = "No depth of field", help = "Same as Screen Effects > No depth of field." })
    local flare = vp:toggle({ label = "No lens flare", help = "Same as Screen Effects > No lens flare." })
    mirror(edges, R.no_edges)
    mirror(vig, R.no_vignette)
    mirror(dof, R.no_dof)
    mirror(flare, R.no_flare)
    -- First person: the same variable as Self > First person (on foot); Self mirrors its changes here
    R.fp_mirror = vp:toggle({
        label = "First person",
        help = "Same as Self Menu > First person (on foot).",
        enabled = function()
            return CAM.self_fp_row() ~= nil
        end,
        disabled_text = "Needs the Self Menu (section self)",
        on_enable = function()
            local r = CAM.self_fp_row()
            if r ~= nil then
                L.set(r, true)
            end
        end,
        on_disable = function()
            local r = CAM.self_fp_row()
            if r ~= nil then
                L.set(r, false)
            end
        end,
    })
    CR.free2 = vp:toggle(freecam_toggle(
        "Freecam (R3 + Left)",
        "Detached free camera: left stick moves, right stick looks, R1 up / L1 down, L3 fast (keyboard: WASD, Space / Ctrl, arrows, Shift); Square lands you there. R3 + Left toggles it while the menu is closed.",
        "free"
    ))
    R.lucia = vp:list({
        label = "Lucia replaced by",
        items = { "Off", "Mandy", "Vicky" },
        default = 1,
        enabled = function()
            return soft_set_fn() ~= nil
        end,
        disabled_text = "Needs Model Changer > Soft swap (section model_anim with L.shared.model_anim.soft_set)",
        help = "Lucia plays as Mandy or Vicky; missions keep working, and during missions and cutscenes the real Lucia comes back. No restart needed; load a save to start. (PC: Model Changer > Soft swap, not the PS5 model-file patch.)",
        on_change = function(index: number)
            lucia_set(index)
        end,
    })
    R.no_clothes = vp:toggle({
        label = "No clothing (restart, Down + R3)",
        enabled = function()
            return wardrobe_api() ~= nil
        end,
        disabled_text = "Needs the Outfit Menu (section wardrobe)",
        help = "Takes off all your clothes, and again after a character or model change. No restart needed. R3 + D-pad Down switches it while the menu is closed. Off puts your outfit back. (PC: the Outfit Menu's Naked, not the PS5 boot patch.)",
        on_enable = function()
            st.naked = { at = 0, since = 0 }
        end,
        on_tick = function()
            naked_tick()
        end,
        on_disable = function()
            st.naked = { at = 0, since = 0 }
            local w = wardrobe_api()
            if w ~= nil then
                L.run("No clothing off", function()
                    w.reset_my_outfit()
                end)
            end
        end,
    })
    vp:toggle(merge(na(exe), { label = "Uncensored" }))
    vp:toggle(merge(na(exe .. " (PS5 close-game crash workaround)"), { label = "Close game fix" }))
end

local function build_navigation()
    local p = L.page("navigation", "Navigation")
    R.nav_remember = p:toggle({
        label = "Remember submenu rows",
        default = true,
        keep_on_disable_all = true,
        help = "On: returning to a page puts the cursor back on the row you left from. Off: pages open at the top.",
    })
    R.nav_search = p:toggle({
        label = "Search this page (R3)",
        default = true,
        keep_on_disable_all = true,
        help = "On: R3 (keyboard F3) opens a text search over every menu page; press a result to open its location.",
    })
    R.nav_hints = p:toggle({
        label = "Button hints",
        keep_on_disable_all = true,
        help = "Shows the controller (or keyboard) button hints in the box under the list.",
    })
end

local function build_missions()
    local mr = L.page("mission_replay", "Mission Replay")
    local chapters = { { "Chapter 1", 65536 }, { "Chapter 2", 131072 }, { "Chapter 3", 196608 }, { "Chapter 4", 262144 }, { "Chapter 5", 327680 }, { "Other missions", 0 } }
    for _, c in ipairs(chapters) do
        mr:submenu(c[1], "mission_list", {
            param = c[2],
            id = c[1],
            help = "Missions of " .. c[1] .. ". Replay (press twice) puts the mission's start place on the map.",
        })
    end
    mr:info(ic({
        label = "Replayed",
        value_text = function()
            return if st.replay ~= nil then st.replay.title else "none"
        end,
        help = "The mission whose marker the menu put on the map, or none.",
    }, "0x1f05e3a1"))
    mr:info({
        label = "Status",
        value_text = function()
            return mission_status_text()
        end,
        help = "Replay status (a story mission running now, or the marker on the map).",
    })
    mr:action(ic({
        label = "Restore",
        instant = true,
        help = "Undoes the menu's change: the mission marker goes off the map (not money, items or story results).",
        on_select = function()
            replay_restore()
        end,
    }, "0xc9bcb24a"))
    mr:info({
        label = "Back up your save first",
        value = "the game autosaves",
        help = "The game autosaves after missions. The PC menu never changes story progress, but back up your save before replaying.",
    })
    L.page("mission_list", "Missions", {
        on_open = function(page: any, param: any)
            fill_mission_list(page, param)
        end,
    })
end

---------------------------------------------------------------------------------------------- HUD drawing

local function draw_overlay(s: number)
    local fps_on = R.ov_fps ~= nil and R.ov_fps.value
    local ft_on = R.ov_ft ~= nil and R.ov_ft.value
    local ov = st.overlay
    if not fps_on and not ft_on then
        ov.last = nil
        return
    end
    -- real time between two rendered frames (vise.time.clock, no native). MISC::GET_FRAME_TIME is the
    -- game's time step and shrinks with the time scale (Slow motion), so it is only the fallback.
    local okc, c = pcall(vise.time.clock)
    if okc and type(c) == "number" and c == c then
        local last = ov.last
        ov.last = c
        if last ~= nil then
            local d = c - last
            if d > 0 and d < 1 then
                ov.rt = if ov.rt == nil then d else ov.rt * 0.9 + d * 0.1
            end
        end
    end
    local ft = ov.rt or ov.ft
    local lines = {}
    if fps_on then
        table.insert(lines, string.format("FPS %d", math.floor(1 / math.max(ft, 0.001) + 0.5)))
    end
    if ft_on then
        table.insert(lines, string.format("Frame %.1f ms", ft * 1000))
    end
    local x, y, lh = 18 * s, 18 * s, 22 * s
    local w = 0
    for _, l in ipairs(lines) do
        local ok, mw = pcall(vise.ui.measure_text, l)
        if ok and type(mw) == "number" and mw > w then
            w = mw
        end
    end
    pcall(vise.ui.draw_rect, x - 8 * s, y - 6 * s, w + 16 * s, #lines * lh + 8 * s, 0, 0, 0, 0.6, 4 * s)
    for i, l in ipairs(lines) do
        pcall(vise.ui.draw_text, x, y + (i - 1) * lh, l, 1, 1, 1, 0.95)
    end
end

-- Render thread: no natives. ESP, the top-down aim line and the overlay counters.
local function draw_extras()
    local ok_v, vw, vh = pcall(vise.ui.viewport_size)
    if not ok_v or type(vw) ~= "number" or type(vh) ~= "number" then
        return
    end
    if not (vw >= 320 and vh >= 200 and vw <= 65536 and vh <= 65536) then
        return
    end
    pcall(ESP.draw, vw, vh)
    local f = CAM.frame
    if f ~= nil then
        pcall(vise.ui.draw_line, f[1] * vw, f[2] * vh, f[3] * vw, f[4] * vh, 1, 0.1, 0.1, 0.95, 3)
    end
    pcall(draw_overlay, math.clamp(vh / 1080, 0.4, 3.0))
end

-- Wraps ui.luau's draw (render thread): the button hints go into the help box, then the extras.
local function install_draw_hook()
    if UI == nil or UI.__misc_v07_draw ~= nil then
        return
    end
    local orig = UI.draw
    UI.__misc_v07_draw = orig
    local hook = function(view: any, toasts: any)
        local changed, saved = false, nil
        if type(view) == "table" and view.open and R.nav_hints ~= nil and R.nav_hints.value then
            changed, saved = true, view.help
            local h = hints_text()
            if #h > 0 then
                view.help = if type(saved) == "string" and #saved > 0 then h .. "   -   " .. saved else h
            end
        end
        local ok, err = pcall(orig, view, toasts)
        if changed then
            view.help = saved
        end
        pcall(draw_extras)
        if not ok then
            error(err, 0)
        end
    end
    UI.__misc_v07_hook = hook
    UI.draw = hook
end

---------------------------------------------------------------------------------------------- section entry points

local function main_entry_once(label: string, page_id: string, order: number, icon_hash: string)
    local main = L.get_page(L.MAIN or "main")
    if main ~= nil then
        for _, r in ipairs(main:rows_list()) do
            if type(r.opts) == "table" and r.opts.target == page_id then
                return
            end
        end
    end
    L.main_entry(label, page_id, order, ic({}, icon_hash))
end

function S.init(lib: any)
    L = lib
    UI = L.ui
    IN = L.input
    CAM.bind(L)
    ESP.bind(L)

    build_misc()
    build_esp()
    build_effects()
    build_overlay()
    build_game_mods()
    build_camera()
    build_view_camera()
    build_screen_effects()
    build_post_effects()
    build_vi_patches()
    build_navigation()
    build_missions()

    local order = L.ORDER or {}
    main_entry_once("Game Mods Menu", "game_mods", if type(order.game_mods) == "number" then order.game_mods else 1350, "0x4022e8bc")
    main_entry_once("Misc Menu", "misc", if type(order.misc) == "number" then order.misc else 1500, "0xb1cf5b6c")

    L.on_disable_all(function()
        -- what is not a toggle goes back to the game's (toggles are switched off by the core)
        L.set(CR.drive, 1)
        L.set(CR.fov, 50)
        L.set(CR.shake, 1)
        R.lucia.value = 1 -- shown value only: Soft swap's own toggle is switched off by the core
        grades_reset()
        -- only what this menu started: a timecycle modifier of a mission or another section stays
        stop_postfx()
        if st.tc_name ~= nil then
            clear_effect()
        end
    end)
    install_draw_hook()
end

function S.on_tick(dt: number)
    st.started = true
    safe("time while menu is open", menu_time_tick)
    safe("navigation", nav_tick)
    safe("freecam hotkey", freecam_hotkey_tick)
    safe("lucia replaced by", lucia_sync_tick)
    safe("camera", CAM.tick, dt)
    safe("screen effects", fx_tick)
    safe("effects", grade_tick)
    safe("esp", ESP.tick)
    safe("overlay", overlay_tick)
end

function S.on_unload(reason: string)
    if reason == "shutdown" then
        return
    end
    -- toggles were switched off by the core already; the rest goes back here
    safe("camera unload", CAM.unload)
    for group, _ in pairs(fx_held) do
        fx_clear(group)
    end
    grades_release()
    stop_postfx()
    if st.tc_name ~= nil then
        pcall(vise.native.call, "GRAPHICS::CLEAR_TIMECYCLE_MODIFIER", "->")
        st.tc_name = nil
    end
    if st.slowmo then
        pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", 1.0)
        st.slowmo = false
    end
    if type(L.shared) == "table" then
        L.shared.menu_time_scale = false
    end
    ESP.reset()
    if UI ~= nil and UI.__misc_v07_draw ~= nil then
        if UI.draw == UI.__misc_v07_hook then
            UI.draw = UI.__misc_v07_draw
        end
        UI.__misc_v07_draw = nil
        UI.__misc_v07_hook = nil
    end
end

return S
