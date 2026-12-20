-- Leonida Menu (PC) - section "self": Stats Menu (PS5 page 0x32), Lucia (0x7e), Jason (0x7f)
-- and Wanted Level Menu (0x33). Built by self.luau (M.build), ticked by its on_tick (M.tick).
-- Row notes: docs/sections_v07/self.md.
-- No natives at load time or in build (CORE_API.md section 9 rule 2).
--
-- Character data on PC: the criminal profile (temperament natives), the four attribute
-- sliders and the strength body (character attribute natives 0x0CDE8ACB5D22736D /
-- 0x5BEA2E0B99571F5A / 0xC9441974E6FA0BD7, VISE training_levels.hpp, Kerosene
-- research/training) are written through natives. The Fitness app's own record (levels,
-- progress rings, training windows, cooldown) sits in the story VM arena, which Kerosene and
-- VISE Menu change with memory writes; VISE Luau cannot locate that arena, so progress,
-- windows and the Focus level are read-out rows showing "-" (see self.md).

local C = require("leonida/sections/self_core")

local M = {}

local L: any = nil
local st = C.st
local rows = C.rows
local every, clamp, now = C.every, C.clamp, C.now

local CASH_AMOUNTS = { 1000, 10000, 100000, 1000000, 10000000 }
local CASH_ITEMS = { "$1,000", "$10,000", "$100,000", "$1,000,000", "$10,000,000" }

-- Criminal profile list order (PS5): Psychopathic, Ruthless, Hardened, Professional.
-- PS5 tables at 0x703c0 (values) and 0x70300 (levels).
local PROFILE_VALUE = { -85.0, -56.0, -26.0, 0.0 }
local PROFILE_LEVEL = { 2, 4, 5, 7 }

local REL_BAND = { { 0, 20, 10 }, { 21, 60, 40 }, { 61, 85, 73 }, { 86, 100, 93 } } -- lo, hi, target

-- Character attribute 29 (muscle) per strength level (Kerosene research/training: Jason
-- 40/60/80/100, Lucia 40/60/80/90).
local MUSCLE = {
    [C.PERSCHAR_JASON] = { 40, 60, 80, 100 },
    [C.PERSCHAR_LUCIA] = { 40, 60, 80, 90 },
}
local ATTR_MUSCLE = 29
local CARDIO_DEPLETION = { 1.0, 0.85, 0.7, 0.55 } -- stamina use per cardio level 1..4

local DIFFICULTY = { nil, 0.0, 0.25, 0.5, 0.75, 1.0 } -- Game, Very easy .. Very hard

st.loading = false
st.rel_known = false
st.freeze_level = 0
st.info_at = -1
st.wanted_info = ""
st.police_info = ""
st.cop_blips = {}

----------------------------------------------------------------------------- relationship / profile / skills

local function grade_of(points: number): number
    if points < 21 then
        return 0
    elseif points < 61 then
        return 1
    elseif points < 86 then
        return 2
    end
    return 3
end

-- Widen the bounds, set the value, clear the bounds (VISE relationship_logic.hpp plan), then
-- the matching grade (Kerosene src/relationship.cpp: 0x3F29BC097139E9E0 = _SET_RELATIONSHIP_STATE).
local function write_relationship(points: number)
    points = clamp(math.floor(points + 0.5), 0, 100)
    pcall(vise.native.call, "PLAYER::_SET_RELATIONSHIP_VALUE_LOWER_BOUND", "i32->", 0)
    pcall(vise.native.call, "PLAYER::_SET_RELATIONSHIP_VALUE_UPPER_BOUND", "i32->", 100)
    pcall(vise.native.call, "PLAYER::_SET_RELATIONSHIP_VALUE", "i32,u32->", points, 0)
    pcall(vise.native.call, "PLAYER::_CLEAR_RELATIONSHIP_VALUE_LOWER_BOUND", "->")
    pcall(vise.native.call, "PLAYER::_CLEAR_RELATIONSHIP_VALUE_UPPER_BOUND", "->")
    pcall(vise.native.call, "PLAYER::_SET_RELATIONSHIP_STATE", "i32->", grade_of(points))
    L.log(string.format("relationship: set %d (grade %d)", points, grade_of(points)))
end

local function read_relationship(): number?
    local ok, v = pcall(vise.native.call, "PLAYER::_GET_RELATIONSHIP_VALUE", "->f32")
    if ok and C.finite(v) and v >= 0 and v <= 100 then
        return math.floor(v + 0.5)
    end
    return nil
end

local function read_profile(key: number): number?
    local ok, lvl = pcall(vise.native.call, "PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_LEVEL", "u32->i32", key)
    if ok and type(lvl) == "number" then
        for i, l in ipairs(PROFILE_LEVEL) do
            if l == lvl then
                return i
            end
        end
    end
    local okv, v = pcall(vise.native.call, "PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_VALUE", "i32->f32", key)
    if okv and C.finite(v) then
        if v > -11 then
            return 4
        elseif v > -41 then
            return 3
        elseif v > -71 then
            return 2
        end
        return 1
    end
    return nil
end

local function write_profile(key: number, value: number, char_no: number)
    local okc, cond = pcall(vise.native.call, "PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_CONDITION", "u32->i32", key)
    if okc and type(cond) == "number" and cond ~= 0 then
        pcall(vise.native.call, "PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_CONDITION", "i32,i32->", key, 0)
    end
    pcall(vise.native.call, "PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_VALUE", "u32,f32->", key, value)
    local okl, lvl = pcall(vise.native.call, "PLAYER::_GET_STORY_CHARACTER_TEMPERAMENT_LEVEL", "u32->i32", key)
    L.log(string.format("profile char %d level %d: set %.0f", char_no, if okl and type(lvl) == "number" then lvl else -1, value))
end

local function char_id(perschar: number, key: number): number
    local ok, id = pcall(vise.native.call, "PLAYER::_GET_PLAYER_ID_FROM_PLAYER_CHARACTER_HASH", "u32->i32", perschar)
    if ok and type(id) == "number" and id ~= -1 then
        return id
    end
    return key
end

local function read_attr(perschar: number, key: number, idx: number): number?
    local id = char_id(perschar, key)
    local ok, v = pcall(vise.native.call, "PLAYER::_GET_CHARACTER_STAT_VALUE", "i32,i32->i32", id, idx)
    if ok and type(v) == "number" and v >= 0 and v <= 1000 then
        return v
    end
    return nil
end

-- One character attribute rank, on the character and (when you play it) the live ped.
local function write_attr(perschar: number, key: number, idx: number, value: number)
    local id = char_id(perschar, key)
    pcall(vise.native.call, "PLAYER::_SET_CHARACTER_STAT_VALUE", "i32,i32,i32->", id, idx, value)
    if C.current_char() == perschar then
        local ped = L.ped()
        if ped ~= nil then
            pcall(vise.native.call, "ATTRIBUTE::SET_ATTRIBUTE_BASE_RANK", "h,i32,i32->", ped, idx, value)
        end
    end
end

-- Character skill attributes 0..3 (health, stamina, melee stamina, focus) and their
-- maximums 30..33: the PS5 setter writes both (menu-image.elf 0x436fc).
local function read_skill(perschar: number, key: number, idx: number): number?
    local v = read_attr(perschar, key, idx)
    if v ~= nil and v <= 100 then
        return v
    end
    return nil
end

local function write_skill(c: any, idx: number, value: number)
    local before = read_skill(c.perschar, c.key, idx) or -1
    write_attr(c.perschar, c.key, idx, value)
    write_attr(c.perschar, c.key, idx + 30, value)
    L.log(string.format("profile char %d level %d -> %d", c.char_no, before, value))
end

----------------------------------------------------------------------------- fitness (approximated)

local function strength_from_muscle(perschar: number, v: number): number
    local t = MUSCLE[perschar]
    local best, bd = 1, math.huge
    for i, m in ipairs(t) do
        local d = math.abs(m - v)
        if d < bd then
            best, bd = i, d
        end
    end
    return best
end

local function apply_strength(c: any)
    local lvl = clamp(C.val(c.strength, 1), 1, 4)
    write_attr(c.perschar, c.key, ATTR_MUSCLE, MUSCLE[c.perschar][lvl])
end

-- Effects on the live ped of the lead being played: cardio level and Condition.
local function apply_live(c: any)
    if C.current_char() ~= c.perschar then
        return
    end
    local ped = L.ped()
    if ped == nil then
        return
    end
    local cond = C.val(c.condition, 1)
    local inf_stamina = C.on(rows.inf_stamina)
    local depletion = CARDIO_DEPLETION[clamp(C.val(c.cardio, 1), 1, 4)] or 1.0
    if cond == 3 or cond == 5 then
        depletion *= 2.5 -- tired
    end
    if not inf_stamina then
        pcall(vise.native.call, "PED::_SET_STAMINA_DEPLETION_MULTIPLIER", "h,f32->", ped, depletion)
    end
    if cond == 2 then
        C.top_up_health(ped)
        pcall(vise.native.call, "PED::_RESTORE_PED_STAMINA", "h,f32->", ped, 1.0)
    elseif (cond == 4 or cond == 5) and not C.wants_invincible() and not C.on(rows.inf_health) then
        -- hungry: health held at 70 % at most
        local mx = C.max_health(ped)
        local hp = C.health(ped)
        if mx ~= nil and hp ~= nil and hp > mx * 0.7 then
            C.set_health(ped, math.floor(mx * 0.7))
        end
    end
end

----------------------------------------------------------------------------- wanted level

local function max_wanted(): number?
    local ok, cap = pcall(vise.native.call, "PLAYER::GET_MAX_WANTED_LEVEL", "->i32")
    if ok and type(cap) == "number" then
        return cap
    end
    return nil
end

local function remember_game_cap()
    if st.game_cap == nil then
        local cap = max_wanted()
        st.game_cap = if cap ~= nil and cap >= 1 then cap else 5
    end
end

local function set_cap(v: number)
    pcall(vise.native.call, "PLAYER::SET_MAX_WANTED_LEVEL", "i32->", v)
    -- 6 stars need the wanted score cap lifted (Kerosene research/wanted/NOTES.md)
    pcall(vise.native.call, "PLAYER::_SET_MAX_WANTED_SCORE", "i32->", if v >= 6 then 20000 else -1)
end

-- Sets the stars: clear, then raise (SET_PLAYER_WANTED_LEVEL only raises; Kerosene setWanted).
local function set_wanted(ped: string, v: number)
    pcall(vise.native.call, "PLAYER::CLEAR_PLAYER_WANTED_LEVEL", "h->", ped)
    if v > 0 then
        local cap = max_wanted() or 5
        if v > cap then
            remember_game_cap()
            set_cap(v)
            st.raised_cap = true
        end
        pcall(vise.native.call, "PLAYER::SET_PLAYER_WANTED_LEVEL", "h,i32->", ped, v)
    end
end

local function wanted_cap_wanted(): number?
    if C.on(rows.never) then
        return 0
    end
    if rows.max_wanted ~= nil and rows.max_wanted.value > 1 then
        return rows.max_wanted.value - 2
    end
    return nil
end

local function apply_wanted_cap(log_it: boolean)
    local want = wanted_cap_wanted()
    if want == nil then
        if st.cap_applied ~= nil then
            local back = st.game_cap or 5
            set_cap(back)
            st.cap_applied = nil
            st.raised_cap = nil
            if log_it then
                L.log(string.format("wanted: max stars back to the game's (cap %d)", back))
            end
        end
        return
    end
    remember_game_cap()
    local before = max_wanted() or -1
    if before ~= want or st.cap_applied ~= want then
        set_cap(want)
        if log_it and st.cap_applied ~= want then
            L.log(string.format("wanted: max stars %d (cap was %d)", want, before))
        end
    end
    st.cap_applied = want
    local ped = L.ped()
    if ped ~= nil and C.wanted_level(ped) > want then
        set_wanted(ped, want)
    end
end

local function apply_difficulty(ped: string)
    local d = DIFFICULTY[C.val(rows.difficulty, 1)]
    if d == nil then
        pcall(vise.native.call, "PLAYER::RESET_WANTED_LEVEL_DIFFICULTY", "h->", ped)
    else
        pcall(vise.native.call, "LAW::_SET_WANTED_LEVEL_DIFFICULTY_FOR_PED", "h,f32->", ped, d)
    end
end

local function refresh_wanted_info()
    if now() - st.info_at < 0.5 and st.info_at >= 0 then
        return
    end
    st.info_at = now()
    local ped = L.ped()
    if ped == nil then
        st.wanted_info = "no player"
        st.police_info = ""
        return
    end
    local lv = C.wanted_level(ped)
    local okp, pts = pcall(vise.native.call, "LAW::GET_WANTED_SCORE", "h->i32", ped)
    local points = if okp and type(pts) == "number" and pts >= 0 then pts else 0
    local cap = max_wanted() or 5
    local text = string.format("%d star%s, level %d, %d points", lv, if lv == 1 then "" else "s", cap, points)
    if C.on(rows.freeze) then
        text ..= " (frozen)"
    end
    st.wanted_info = text
    local okn, n = pcall(vise.native.call, "LAW::_GET_NUM_LAW_PURSUERS", "h->u32", ped)
    local chasing = if okn and type(n) == "number" and n < 255 then n else 0
    local okt, seen = pcall(vise.native.call, "LAW::_GET_TIME_SINCE_LAST_SEEN_BY_LAW", "h,i32,b->f32", ped, 0, false)
    local parts = {}
    if C.on(rows.police_ignore) or C.on(rows.incognito) then
        table.insert(parts, "ignore you")
    elseif lv > 0 then
        table.insert(parts, if chasing > 0 then string.format("%d chasing", chasing) else "searching")
    else
        table.insert(parts, if C.on(rows.never) then "no patrols" else "patrols")
    end
    if C.on(rows.never) then
        table.insert(parts, "no bust")
    end
    if lv > 0 then
        if okt and C.finite(seen) and seen >= 0 and seen < 100000 then
            table.insert(parts, string.format("last seen %d s", math.floor(seen)))
        else
            table.insert(parts, "unseen")
        end
    end
    st.police_info = table.concat(parts, ", ")
end

----------------------------------------------------------------------------- police on map

local MAX_COP_BLIPS = 24

local function cops_clear()
    for _, b in pairs(st.cop_blips) do
        C.remove_blip(b.id)
    end
    st.cop_blips = {}
end

local function cops_tick()
    local me = L.ped()
    if me == nil then
        return
    end
    st.color_blue = st.color_blue or vise.joaat("COLOR_BLUE")
    if every("cops.scan", 0.5) then
        local mx, my, mz = C.coords(me)
        if mx == nil then
            return
        end
        local keep = {}
        local n = 0
        for _, p in ipairs(C.nearby_peds(me, 96)) do
            if n >= MAX_COP_BLIPS then
                break
            end
            local okc, cop = pcall(vise.native.call, "PED::_IS_PED_A_COP", "h->b", p)
            if okc and cop == true and not C.is_dead(p) then
                local x, y, z = C.coords(p)
                if x ~= nil and (x - mx) ^ 2 + (y - my) ^ 2 + (z - mz) ^ 2 < 150 * 150 then
                    local b = st.cop_blips[p]
                    if b == nil then
                        local id = C.add_blip(p, C.COLOR_RED)
                        if id ~= nil then
                            b = { id = id, phase = n % 2 }
                        end
                    end
                    if b ~= nil then
                        keep[p] = b
                        n += 1
                    end
                end
            end
        end
        for p, b in pairs(st.cop_blips) do
            if keep[p] == nil then
                C.remove_blip(b.id)
            end
        end
        st.cop_blips = keep
    end
    if every("cops.flash", 0.35) then
        st.cop_flip = not st.cop_flip
        for _, b in pairs(st.cop_blips) do
            local red = (b.phase == 0) == (st.cop_flip == true)
            C.blip_colour(b.id, if red then C.COLOR_RED else st.color_blue)
        end
    end
end

----------------------------------------------------------------------------- money

local function balance(bucket: number): number?
    local ok, b = pcall(vise.native.call, "VISE::_ADD_CASH", "u32,i64->i64", bucket, 0)
    if ok and type(b) == "number" and b >= 0 then
        return b
    end
    return nil
end

-- Lock: money you spend comes back; money earned or added stays (the kept balance follows it up).
local function lock_tick(tag: string, bucket: number)
    local b = balance(bucket)
    if b == nil then
        return
    end
    local kept = st["lock_" .. tag]
    if kept == nil or b > kept then
        st["lock_" .. tag] = b
    elseif b < kept then
        local okr, nb = pcall(vise.native.call, "VISE::_ADD_CASH", "u32,i64->i64", bucket, kept - b)
        if okr and type(nb) == "number" and nb >= 0 then
            L.log(string.format("lock %s: %d back", tag, kept - b))
            st["lock_" .. tag] = nb
        end
    end
end

----------------------------------------------------------------------------- page builders

-- The relationship is known (read from the game or set here): the two rows drop their "?"
-- value_text, so the core draws them as normal v0.7 list / slider rows.
local function rel_known_rows()
    st.rel_known = true
    if rows.rel_tier ~= nil then
        rows.rel_tier.opts.value_text = nil
    end
    if rows.rel_points ~= nil then
        rows.rel_points.opts.value_text = nil
    end
end

local function refresh_char(c: any)
    st.loading = true
    local p = read_profile(c.key)
    if p ~= nil then
        L.set(c.profile, p)
    end
    for i, s in ipairs(c.skills) do
        local v = read_skill(c.perschar, c.key, i - 1)
        if v ~= nil then
            L.set(s, v)
        end
    end
    local mus = read_attr(c.perschar, c.key, ATTR_MUSCLE)
    if mus ~= nil then
        L.set(c.strength, strength_from_muscle(c.perschar, mus))
    end
    st.loading = false
    c.ready = true
end

local function build_character(title: string, page_id: string, key: number, perschar: number, char_no: number)
    local c = { key = key, perschar = perschar, char_no = char_no, skills = {}, ready = false, title = title }
    local page = L.page(page_id, title, {
        on_open = function(_page, _param)
            refresh_char(c)
        end,
    })

    local function quiet(fn: () -> ())
        st.loading = true
        fn()
        st.loading = false
    end

    page:separator("Profile")
    c.profile = page:list({
        label = "Criminal profile",
        items = { "Psychopathic", "Ruthless", "Hardened", "Professional" },
        default = 1,
        icon_hash = "0x5cf5f375",
        help = "Sets " .. title .. "'s criminal profile.",
        on_change = function(idx, _item, _row)
            if st.loading or not c.ready then
                return
            end
            write_profile(key, PROFILE_VALUE[idx], char_no)
        end,
    })
    c.lock_profile = page:toggle({
        label = "Lock profile",
        icon_hash = "0x13184d2b",
        help = "Keeps the chosen criminal profile despite later crimes. Off lets the game control it again.",
        on_enable = function(_row)
            pcall(vise.native.call, "PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_SUPPRESSED", "u32,b->", key, true)
        end,
        on_tick = function(_dt, _row)
            if not every("lockprofile." .. char_no, 2.0) then
                return
            end
            local want = C.val(c.profile, 1)
            local cur = read_profile(key)
            if c.ready and cur ~= nil and cur ~= want then
                write_profile(key, PROFILE_VALUE[want], char_no)
            end
        end,
        on_disable = function(_row)
            pcall(vise.native.call, "PLAYER::_SET_STORY_CHARACTER_TEMPERAMENT_SUPPRESSED", "u32,b->", key, false)
        end,
    })
    page:action({
        label = "Reset profile",
        instant = true,
        icon_hash = "0x5cf5f375",
        help = "Back to the game's default profile.",
        on_select = function(_row)
            write_profile(key, 0.0, char_no)
            quiet(function()
                L.set(c.profile, read_profile(key) or 4)
            end)
            L.notify(title .. ": criminal profile reset")
        end,
    })

    page:separator("Attributes")
    local labels = { "Max health", "Max stamina", "Max melee stamina", "Max focus" }
    local icons = { "0x4f4d22fa", "0x34b3d19c", "0x34b3d19c", "0x9705a34b" }
    for i, lab in ipairs(labels) do
        local idx = i - 1
        c.skills[i] = page:slider({
            label = lab,
            min = 0,
            max = 100,
            step = 10,
            default = 0,
            icon_hash = icons[i],
            help = "Character skill (0-100), read from the game when the page opens.",
            on_change = function(v, _row)
                if st.loading or not c.ready then
                    return
                end
                write_skill(c, idx, v)
            end,
        })
    end

    page:separator("Fitness")
    local function fit(label: string, lo: number, hi: number, step: number, def: number, icon: string, help: string, on_change: any)
        return page:slider({
            label = label,
            min = lo,
            max = hi,
            step = step,
            default = def,
            icon_hash = icon,
            help = help,
            on_change = on_change,
        })
    end
    -- Progress rings, training windows and the Focus level live in the story VM arena (VISE Menu's
    -- arena scan); VISE Luau cannot locate the game image, so they are honest read-outs: "-".
    local function unreadable(label: string, icon: string)
        return page:info({
            label = label,
            icon_hash = icon,
            value_text = function(_row)
                return "-"
            end,
            help = "Not readable on PC: " .. title .. "'s Fitness record is in the story memory, which VISE Luau cannot reach.",
        })
    end
    c.strength = fit("Strength level", 1, 4, 1, 1, "0xd337c4a6", title .. "'s strength level 1-4: sets the body muscle of that level.", function(_v, _row)
        if st.loading or not c.ready then
            return
        end
        apply_strength(c)
    end)
    c.strength_prog = unreadable("Strength progress", "0xd337c4a6")
    c.strength_win = unreadable("Strength window", "0xd337c4a6")
    c.cardio = fit("Cardio level", 1, 4, 1, 1, "0x34b3d19c", title .. "'s cardio level 1-4: higher levels use less stamina (while you play " .. title .. ").", function(_v, _row)
        if C.on(c.lock_fitness) or C.val(c.condition, 1) > 1 then
            apply_live(c)
        end
    end)
    c.cardio_prog = unreadable("Cardio progress", "0x34b3d19c")
    c.cardio_win = unreadable("Cardio window", "0x34b3d19c")
    c.focus = unreadable("Focus level", "0x9705a34b")
    c.focus_prog = unreadable("Focus progress", "0x9705a34b")

    page:separator("Training")
    c.lock_fitness = page:toggle({
        label = "Lock fitness",
        icon_hash = "0x13184d2b",
        help = "Holds the strength body and cardio level chosen here.",
        on_tick = function(_dt, _row)
            if not c.ready or not every("lockfit." .. char_no, 2.0) then
                return
            end
            local mus = read_attr(perschar, key, ATTR_MUSCLE)
            local want = MUSCLE[perschar][clamp(C.val(c.strength, 1), 1, 4)]
            if mus ~= nil and mus ~= want then
                apply_strength(c)
            end
            apply_live(c)
        end,
        on_disable = function(_row)
            -- the game's own stamina use back (unless Condition / Infinite stamina hold it)
            if C.current_char() == perschar and C.val(c.condition, 1) == 1 and not C.on(rows.inf_stamina) then
                local ped = L.ped()
                if ped ~= nil then
                    pcall(vise.native.call, "PED::_SET_STAMINA_DEPLETION_MULTIPLIER", "h,f32->", ped, 1.0)
                end
            end
        end,
    })
    c.no_cooldown = page:toggle({
        label = "No training cooldown",
        icon_hash = "0xd337c4a6",
        enabled = false,
        disabled_text = "Not possible on PC (the cooldown is in the story record)",
        help = "Keeps the training window open. Not possible on PC: the cooldown lives in the story record, which VISE Luau cannot write.",
    })
    c.condition = page:list({
        label = "Condition",
        items = { "Game's own", "Good health", "Tired", "Hungry", "Tired & hungry" },
        default = 1,
        icon_hash = "0x4f4d22fa",
        help = "While you play " .. title .. ": Good health keeps health and stamina full; Tired doubles stamina use; Hungry holds health at 70 %.",
        on_change = function(idx, _item, _row)
            if idx == 1 and C.current_char() == perschar and not C.on(rows.inf_stamina) then
                local ped = L.ped()
                if ped ~= nil then
                    local d = CARDIO_DEPLETION[clamp(C.val(c.cardio, 1), 1, 4)] or 1.0
                    pcall(vise.native.call, "PED::_SET_STAMINA_DEPLETION_MULTIPLIER", "h,f32->", ped, if C.on(c.lock_fitness) then d else 1.0)
                end
            end
        end,
    })
    page:action({
        label = "Max all",
        instant = true,
        icon_hash = "0x7c030a11",
        help = "Every attribute of " .. title .. " to 100, strength and cardio level to 4.",
        on_select = function(_row)
            for i = 1, 4 do
                write_skill(c, i - 1, 100)
            end
            quiet(function()
                for _, s in ipairs(c.skills) do
                    L.set(s, 100)
                end
                L.set(c.strength, 4)
                L.set(c.cardio, 4)
            end)
            apply_strength(c)
            apply_live(c)
            c.ready = true
            L.notify(title .. ": everything at max")
        end,
    })
    return c
end

local function build_stats()
    local page = L.page("stats", "Stats Menu", {
        on_open = function(_page, _param)
            st.loading = true
            local v = read_relationship()
            if v ~= nil then
                rel_known_rows()
                L.set(rows.rel_points, v)
                L.set(rows.rel_tier, grade_of(v) + 1)
            end
            st.loading = false
            st.stats_ready = true
        end,
    })
    L.main_entry("Stats Menu", "stats", L.ORDER.stats, { icon_hash = "0xd337c4a6" })

    page:submenu("Lucia", "stats_lucia", { icon_hash = "0xd5c8a0cc", help = "Lucia's profile, attributes, fitness and training." })
    page:submenu("Jason", "stats_jason", { icon_hash = "0x7fb93cf1", help = "Jason's profile, attributes, fitness and training." })

    page:separator("Jason & Lucia")

    rows.rel_tier = page:list({
        label = "Relationship",
        items = { "Running on Empty", "Partners in Crime", "Crazy in Love", "Hot Together" },
        default = 1,
        icon_hash = "0x30615b8",
        help = "Jason and Lucia's relationship tier (read from the game).",
        -- "?" until the game value is read; then rel_known_rows() removes this function so the
        -- core draws the v0.7 list ("Hot Together  4 / 4  <  >": it only does for lists without
        -- a value_text function)
        value_text = function(_row)
            return "?"
        end,
        on_change = function(idx, _item, _row)
            if st.loading or not st.stats_ready then
                return
            end
            local cur = rows.rel_points.value
            local band = REL_BAND[idx]
            local pts = cur
            if cur < band[1] or cur > band[2] then
                pts = band[3]
            end
            write_relationship(pts)
            rel_known_rows()
            st.loading = true
            L.set(rows.rel_points, pts)
            st.loading = false
        end,
    })

    rows.rel_points = page:slider({
        label = "Relationship points",
        min = 0,
        max = 100,
        step = 5,
        default = 0,
        icon_hash = "0x7c030a11",
        help = "Relationship points 0-100 inside the tier (read from the game).",
        value_text = function(_row)
            return "?"
        end,
        on_change = function(v, _row)
            if st.loading or not st.stats_ready then
                return
            end
            write_relationship(v)
            rel_known_rows()
            st.loading = true
            L.set(rows.rel_tier, grade_of(v) + 1)
            st.loading = false
        end,
    })

    rows.cash = {}
    local function money(label: string, bucket: number, sign: number, what: string, tag: string)
        local row = page:list({
            label = label,
            items = CASH_ITEMS,
            default = 3,
            help = "Press to apply the amount shown. The balance changes at once; the game's own money display can lag until its next update or a save load.",
            on_change = function(idx, _item, me)
                -- one shared amount on PS5 (the four rows show the same variable)
                for _, other in ipairs(rows.cash) do
                    if other ~= me then
                        L.set(other, idx)
                    end
                end
            end,
            on_select = function(idx, _item, _row)
                local amount = CASH_AMOUNTS[idx] or 0
                local bal = -1
                for _ = 1, 20 do
                    local ok, b = pcall(vise.native.call, "VISE::_ADD_CASH", "u32,i64->i64", bucket, sign * amount)
                    if ok and type(b) == "number" then
                        bal = b
                    end
                    if bal >= 0 then
                        break
                    end
                    L.wait(100)
                end
                L.log(string.format("money %s %d", if sign > 0 then "add" else "remove", amount))
                if bal < 0 then
                    C.notice("busy, try again")
                else
                    -- a lock keeps what the menu set: a removal here is not put back
                    if st["lock_" .. tag] ~= nil then
                        st["lock_" .. tag] = bal
                    end
                    -- The money on the HUD, the map and the phone is the game's own copy of the totals: the
                    -- balance above is already the real one (read back from the inventory), and this asks
                    -- VISE to push the totals to that display too (it may still lag until the game's next own
                    -- booking or a save load).
                    pcall(vise.native.call, "VISE::_GET_BANK_BALANCE", "u32->i64", 1)
                    L.notify(string.format("%s: %s", what, C.commas(bal)))
                end
            end,
        })
        table.insert(rows.cash, row)
    end

    page:separator("Cash")
    money("Add cash", C.WALLET, 1, "Cash", "cash")
    money("Remove cash", C.WALLET, -1, "Cash", "cash")
    rows.lock_cash = page:toggle({
        label = "Lock cash",
        help = "Money you spend comes back; money earned or added stays.",
        on_enable = function(_row)
            st.lock_cash = balance(C.WALLET)
        end,
        on_tick = function(_dt, _row)
            if every("lock.cash", 0.5) then
                lock_tick("cash", C.WALLET)
            end
        end,
        on_disable = function(_row)
            st.lock_cash = nil
        end,
    })

    page:separator("Bank")
    money("Add bank", C.BANK, 1, "Bank", "bank")
    money("Remove bank", C.BANK, -1, "Bank", "bank")
    rows.lock_bank = page:toggle({
        label = "Lock bank (BuckMe)",
        help = "Same as Lock cash for the BuckMe bank balance.",
        on_enable = function(_row)
            st.lock_bank = balance(C.BANK)
        end,
        on_tick = function(_dt, _row)
            if every("lock.bank", 0.5) then
                lock_tick("bank", C.BANK)
            end
        end,
        on_disable = function(_row)
            st.lock_bank = nil
        end,
    })
end

local function build_wanted()
    local page = L.page("wanted", "Wanted Level Menu")
    L.main_entry("Wanted Level Menu", "wanted", L.ORDER.wanted, { icon_hash = "0x17ce5de0" })

    page:separator("Status")
    page:info({
        id = "wanted info",
        label = "Wanted level",
        icon_hash = "0x17ce5de0",
        value_text = function(_row)
            refresh_wanted_info()
            return st.wanted_info
        end,
    })
    page:info({
        id = "police info",
        label = "Police",
        icon_hash = "0xecda47b5",
        value_text = function(_row)
            refresh_wanted_info()
            return st.police_info
        end,
    })

    page:separator("Wanted level")

    rows.set_stars = page:list({
        label = "Set wanted stars",
        items = { "0", "1", "2", "3", "4", "5", "6" },
        default = 1,
        icon_hash = "0x17ce5de0",
        help = "Press to set the stars shown.",
        on_select = function(idx, _item, _row)
            local ped = L.ped()
            if ped == nil then
                C.notice("Not possible right now")
                return
            end
            if C.on(rows.never) or C.on(rows.incognito) then
                L.menu_notice("In use by another feature: turn that off first", 3)
                return
            end
            local v = idx - 1
            local cap = wanted_cap_wanted()
            if cap ~= nil and v > cap then
                L.menu_notice(string.format("Max wanted level is %d", cap), 3)
                v = cap
            end
            st.freeze_level = v
            set_wanted(ped, v)
            L.wait(250)
            local got = C.wanted_level(ped)
            if C.on(rows.freeze) then
                st.freeze_level = got
            end
            L.notify(string.format("Wanted level: %d star%s", got, if got == 1 then "" else "s"))
        end,
    })

    page:action({
        label = "Clear wanted level",
        icon_hash = "0xcdc80484",
        help = "Clears the stars and makes the cops lose you.",
        on_select = function(_row)
            local ped = L.ped()
            if ped == nil then
                C.notice("Not possible right now")
                return
            end
            local before = C.wanted_level(ped)
            local never = C.on(rows.never)
            local cap = max_wanted() or 5
            st.freeze_level = 0
            -- Kerosene clearWanted: hold the stars at 0 for a moment so the police drop it
            if not never then
                pcall(vise.native.call, "PLAYER::SET_MAX_WANTED_LEVEL", "i32->", 0)
                C.wanted_ignored(ped, true)
            end
            for _ = 1, 8 do
                pcall(vise.native.call, "PLAYER::CLEAR_PLAYER_WANTED_LEVEL", "h->", ped)
                L.wait(250)
            end
            if not never then
                if not C.on(rows.incognito) then
                    C.wanted_ignored(ped, false)
                end
                pcall(vise.native.call, "PLAYER::SET_MAX_WANTED_LEVEL", "i32->", cap)
                st.cap_applied = nil
                apply_wanted_cap(false)
            end
            st.freeze_level = 0
            L.wait(250)
            local left = C.wanted_level(ped)
            if left > 0 then
                L.notify(string.format("The stars came back at %d: the police still have the crime", left))
            elseif before > 0 then
                L.notify("Wanted level cleared")
            else
                L.notify("No wanted level to clear")
            end
        end,
    })

    rows.never = page:toggle({
        label = "Never wanted",
        key = "neverWanted",
        icon_hash = "0xad5bdf4f",
        help = "No stars, ever; crimes are not reported.",
        on_enable = function(_row)
            local ped = L.ped()
            remember_game_cap()
            if ped ~= nil then
                pcall(vise.native.call, "PLAYER::CLEAR_PLAYER_WANTED_LEVEL", "h->", ped)
                C.wanted_ignored(ped, true)
            end
            apply_wanted_cap(true)
        end,
        on_tick = function(_dt, _row)
            local ped = L.ped()
            if ped == nil then
                return
            end
            if L.ped_changed() or every("never.keep", 1.0) then
                C.wanted_ignored(ped, true)
                if (max_wanted() or 0) ~= 0 then
                    set_cap(0)
                end
            end
            if C.wanted_level(ped) > 0 then
                pcall(vise.native.call, "PLAYER::CLEAR_PLAYER_WANTED_LEVEL", "h->", ped)
            end
        end,
        on_disable = function(_row)
            if not C.on(rows.incognito) then
                for _, p in ipairs(C.peds_to_reset()) do
                    C.wanted_ignored(p, false)
                end
            end
            st.cap_applied = 0
            apply_wanted_cap(true)
        end,
    })

    rows.freeze = page:toggle({
        label = "Freeze wanted level",
        icon_hash = "0xc3f44390",
        help = "Keeps the current stars: they neither rise nor fade.",
        on_enable = function(_row)
            local ped = L.ped()
            st.freeze_level = if ped ~= nil then C.wanted_level(ped) else 0
        end,
        on_tick = function(_dt, _row)
            if C.on(rows.never) or not every("freeze", 0.5) then
                return
            end
            local ped = L.ped()
            if ped == nil then
                return
            end
            local lv = C.wanted_level(ped)
            if lv ~= st.freeze_level then
                L.log(string.format("wanted: level %d while frozen: back to %d", lv, st.freeze_level))
                set_wanted(ped, st.freeze_level)
            end
        end,
    })

    rows.max_wanted = page:list({
        label = "Max wanted level",
        items = { "Game", "0", "1", "2", "3", "4", "5", "6" },
        default = 1,
        icon_hash = "0x9dfe54e1",
        help = "Caps the stars (Game = the game's own cap).",
        on_change = function(_idx, _item, _row)
            apply_wanted_cap(true)
        end,
    })

    page:separator("Police")

    rows.police_ignore = page:toggle({
        label = "Police ignore me",
        key = "policeIgnoreMe",
        icon_hash = "0xecda47b5",
        help = "Cops don't react to you or chase you.",
        on_enable = function(_row)
            local ped = L.ped()
            if ped ~= nil then
                C.police_ignore(ped, true)
            end
        end,
        on_tick = function(_dt, _row)
            if L.ped_changed() or every("police.pulse", 2.0) then
                local ped = L.ped()
                if ped ~= nil then
                    C.police_ignore(ped, true)
                    L.log_once("self.cops", "wanted: cops shaken (ignore pulse)")
                end
            end
        end,
        on_disable = function(_row)
            if not C.on(rows.incognito) then
                for _, p in ipairs(C.peds_to_reset()) do
                    C.police_ignore(p, false)
                end
            end
        end,
    })

    rows.crimes = page:toggle({
        label = "Crimes add no stars",
        key = "crimesAddNoStars",
        icon_hash = "0xcdc80484",
        help = "Crimes still happen but add no wanted points.",
        on_enable = function(_row)
            local ped = L.ped()
            if ped ~= nil then
                C.crimes_no_stars(ped, true)
            end
        end,
        on_tick = function(_dt, _row)
            local ped = L.ped()
            if ped == nil then
                return
            end
            if L.ped_changed() or every("crimes.keep", 2.0) then
                C.crimes_no_stars(ped, true)
            end
            -- every crime type (hash 0), every severity 0..8, this frame (VISE vise_game.hpp Law)
            pcall(vise.native.call, "LAW::SUPPRESS_CRIME_THIS_FRAME", "h,u32,i32,i32,i32->", ped, 0, 8, 0, 0)
        end,
        on_disable = function(_row)
            if not C.on(rows.incognito) then
                for _, p in ipairs(C.peds_to_reset()) do
                    C.crimes_no_stars(p, false)
                end
            end
        end,
    })

    rows.difficulty = page:list({
        label = "Police difficulty",
        items = { "Game", "Very easy", "Easy", "Normal", "Hard", "Very hard" },
        default = 1,
        icon_hash = "0xecda47b5",
        help = "How hard the police response is.",
        on_change = function(_idx, _item, _row)
            local ped = L.ped()
            if ped ~= nil then
                apply_difficulty(ped)
            end
        end,
    })

    rows.police_map = page:toggle({
        label = "Police on map",
        icon_hash = "0x11229e72",
        help = "Up to 24 police within 150 m as dots on the minimap, flashing red and blue.",
        on_tick = function(_dt, _row)
            cops_tick()
        end,
        on_disable = function(_row)
            cops_clear()
        end,
    })
end

----------------------------------------------------------------------------- module API

local chars: { any } = {}

function M.build(Lapi: any)
    L = Lapi
    build_stats()
    chars = {
        build_character("Lucia", "stats_lucia", C.KEY_LUCIA, C.PERSCHAR_LUCIA, 1),
        build_character("Jason", "stats_jason", C.KEY_JASON, C.PERSCHAR_JASON, 0),
    }
    build_wanted()
end

-- Infinite stamina switched off: the Condition / cardio stamina use of the lead comes back.
function M.reapply_condition()
    for _, c in ipairs(chars) do
        if C.val(c.condition, 1) > 1 or C.on(c.lock_fitness) then
            apply_live(c)
        end
    end
end

function M.tick(_dt: number)
    if every("stats.live", 2.0) or L.ped_changed() then
        for _, c in ipairs(chars) do
            if C.val(c.condition, 1) > 1 then
                apply_live(c)
            end
        end
    end
    -- wanted cap (Max wanted level) follows the player
    if wanted_cap_wanted() ~= nil and not C.on(rows.never) and every("wanted.cap", 1.0) then
        apply_wanted_cap(false)
    end
    -- Set wanted stars / Freeze raised the game's cap (e.g. 6 stars over a cap of 5): put the
    -- game's own cap back once the stars are within it again
    if st.raised_cap and every("wanted.raised", 2.0) then
        if wanted_cap_wanted() ~= nil then
            st.raised_cap = nil
        else
            local ped = L.ped()
            local back = st.game_cap or 5
            local held = C.on(rows.freeze) and st.freeze_level > back
            if ped ~= nil and not held and C.wanted_level(ped) <= back then
                set_cap(back)
                st.raised_cap = nil
                L.log(string.format("wanted: max stars back to the game's (cap %d)", back))
            end
        end
    end
    if C.val(rows.difficulty, 1) ~= 1 and L.ped_changed() then
        local ped = L.ped()
        if ped ~= nil then
            apply_difficulty(ped)
        end
    end
end

function M.disable_all()
    if rows.max_wanted.value ~= 1 then
        L.set(rows.max_wanted, 1)
    end
    if rows.difficulty.value ~= 1 then
        L.set(rows.difficulty, 1)
    end
    for _, c in ipairs(chars) do
        if c.condition.value ~= 1 then
            L.set(c.condition, 1)
        end
    end
end

function M.unload(_reason: string)
    if st.cap_applied ~= nil or st.raised_cap then
        set_cap(st.game_cap or 5)
        st.cap_applied = nil
        st.raised_cap = nil
    end
    local ped = L.ped()
    if ped ~= nil and C.val(rows.difficulty, 1) ~= 1 then
        pcall(vise.native.call, "PLAYER::RESET_WANTED_LEVEL_DIFFICULTY", "h->", ped)
    end
    cops_clear()
    if ped ~= nil and not C.on(rows.inf_stamina) then
        for _, c in ipairs(chars) do
            if C.val(c.condition, 1) > 1 or C.on(c.lock_fitness) then
                pcall(vise.native.call, "PED::_SET_STAMINA_DEPLETION_MULTIPLIER", "h,f32->", ped, 1.0)
                break
            end
        end
    end
end

return M
