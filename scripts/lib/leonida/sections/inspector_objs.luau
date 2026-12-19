-- Leonida Menu (PC) - section "inspector": Objects Menu (insp_objects) and Object Options
-- (insp_object_options). Loading this module calls no native.
--
-- The PC list: 1.0.2.1 has no nearby-object array, so inspector_lib sweeps rays around the player
-- while an object page is open and lists the objects they touch, with readable names from the
-- v0.7 Spooner prop catalogue (inspector_data_props.luau, mm3 keys built on first open).
-- Natives beyond the proven ones of fun_lib / fun_spooner: OBJECT::BREAK_ALL_OBJECT_FRAGMENT_BONES
-- "h->", FIX_OBJECT_FRAGMENT "h->", GET/SET_OBJECT_TINT_INDEX, SET_OBJECT_FORCE_VEHICLES_TO_AVOID
-- "h,b->", ENTITY::CREATE_MODEL_HIDE "v3,f32,u64,b,b->" / REMOVE_MODEL_HIDE "v3,f32,u64,b->",
-- ENTITY::SET_ENTITY_LIGHTS "h,b->", ENTITY::_SET_TRAFFIC_LIGHT_OVERRIDE "h,i32->",
-- PHYSICS::SET_DISABLE_BREAKING / SET_DISABLE_FRAG_DAMAGE "h,b->", VISE::_SET_ENTITY_CAN_BREAK
-- (VISE docs/re-shards sweep-veh-obj-systems, streaming-physics-ai, cookbook "breakable pieces").

local IL = require("leonida/sections/inspector_lib")

local O = {}

local L: any = nil
local R: any = {}

local LAMP = {
    { "Off" }, { "Red", 255, 0, 0 }, { "Green", 0, 255, 0 }, { "Blue", 0, 60, 255 }, { "Pink", 255, 40, 160 },
    { "Purple", 150, 0, 255 }, { "White", 255, 255, 255 }, { "Cyan", 0, 255, 255 }, { "Yellow", 255, 230, 0 },
    { "Orange", 255, 110, 0 }, { "Rainbow" },
}
local RIGHT_HAND = 57005 -- SKEL_R_Hand (fun_spooner.luau BONES)

local lamps: { [string]: number } = {} -- object -> LAMP index (coloured light drawn every tick)
local glows: { [string]: number } = {} -- object -> LAMP index (2..10)
local carried: { [string]: boolean } = IL.carried -- shared: carried objects stay in the list
local hides: { { x: number, y: number, z: number, m: string } } = {}
local signals: { [string]: boolean } = {} -- traffic lights the menu overrode
local light_t = 0

local function hsv(h: number): (number, number, number)
    local i = math.floor(h * 6) % 6
    local f = h * 6 - math.floor(h * 6)
    local q, t = 1 - f, f
    local r, g, b
    if i == 0 then
        r, g, b = 1, t, 0
    elseif i == 1 then
        r, g, b = q, 1, 0
    elseif i == 2 then
        r, g, b = 0, 1, t
    elseif i == 3 then
        r, g, b = 0, q, 1
    elseif i == 4 then
        r, g, b = t, 0, 1
    else
        r, g, b = 1, 0, q
    end
    return math.floor(r * 255), math.floor(g * 255), math.floor(b * 255)
end

local function names(list: { any }): { string }
    local out = {}
    for _, e in ipairs(list) do
        table.insert(out, e[1])
    end
    return out
end

local function loose(o: string)
    IL.freeze(o, false)
    IL.wake(o)
end

local function away_from_me(o: string): (number, number)
    local x, y = L.coords(o)
    local mx, my = L.coords()
    if x == nil or mx == nil then
        local fx, fy = L.forward()
        return fx or 0, fy or 1
    end
    local dx, dy = (x :: number) - (mx :: number), (y :: number) - (my :: number)
    local d = math.sqrt(dx * dx + dy * dy)
    if d < 0.01 then
        return 0, 1
    end
    return dx / d, dy / d
end

local function act(page: any, label: string, icon: string, help: string, each: ((string, number, { string }) -> ())?, extra: any?): any
    local o: any = { label = label, icon = icon, help = help, each = each }
    if extra ~= nil then
        for k, v in pairs(extra) do
            o[k] = v
        end
    end
    return IL.action(page, "objs", o)
end

local function sw(page: any, label: string, icon: string, help: string, o: any): any
    o.label = label
    o.icon = icon
    o.help = help
    return IL.switch(page, "objs", o)
end

local function remove_hides()
    for _, hd in ipairs(hides) do
        pcall(vise.native.call, "ENTITY::REMOVE_MODEL_HIDE", "v3,f32,u64,b->", hd.x, hd.y, hd.z, 40.0, hd.m, false)
    end
    table.clear(hides)
end

local function build_list_page()
    local page = L.page("insp_objects", "Objects Menu", {
        on_open = function(_page: any, _param: any)
            IL.want("props")
            IL.list_open("objs")
        end,
        on_tick = function(_dt: number, _page: any)
            IL.list_tick("objs")
        end,
    })
    IL.settings_rows(page, "objs", 5, 100, 5, 30)
    local so: any = { help = "Opens the object actions and switches.", on_alt = IL.alt("objs") }
    IL.add_icon(so, "0x4c61354b")
    page:submenu("Object Options", "insp_object_options", so)
    page:separator("Selection")
    local co: any = {
        label = "Clear selection",
        instant = true,
        help = "Unselects every target.",
        on_alt = IL.alt("objs"),
        on_select = function(_r: any)
            IL.clear_selection("objs")
        end,
    }
    IL.add_icon(co, "0xec2090b1")
    page:action(co)
    page:info({
        label = "Square on an object: select",
        value = "",
        help = "Aim at an object and press Square (Space) to select or unselect it.",
        on_alt = IL.alt("objs"),
        on_select = function(_r: any)
            IL.aim_select("objs")
        end,
        instant = true,
    })
end

local function build_options()
    local page = L.page("insp_object_options", "Object Options")

    page:separator("Destroy")
    act(page, "Explode", "0xc49e00ea", "Explodes the selected objects.", function(o: string)
        local x, y, z = L.coords(o)
        if x ~= nil then
            IL.explode(x, y, z, IL.EXP_CAR, 1.0)
        end
    end, { cap = 16 })
    act(page, "Set on fire", "0x8b2c8eaf", "Sets the selected objects on fire.", function(o: string)
        IL.fire(o)
    end)
    act(page, "Put out fire", "0x4f4d22fa", "Puts out the fire on the selected objects.", function(o: string)
        IL.put_out(o)
    end)
    act(page, "Break apart", "0x8b2c8eaf", "Breaks the selected objects into their pieces.", function(o: string)
        loose(o)
        pcall(vise.native.call, "OBJECT::BREAK_ALL_OBJECT_FRAGMENT_BONES", "h->", o)
    end)
    act(page, "Destroy (health 0)", "0xec2090b1", "Takes all health away from the selected objects.", function(o: string)
        IL.invincible(o, false)
        IL.set_health(o, 0)
    end)
    act(page, "Repair", "0x4c61354b", "Puts broken objects back together.", function(o: string)
        pcall(vise.native.call, "OBJECT::FIX_OBJECT_FRAGMENT", "h->", o)
        IL.set_health(o, IL.max_health(o))
    end)
    act(page, "Uproot (make it loose)", "0x7c030a11", "Frees fixed objects so they can fall and be pushed.", function(o: string)
        loose(o)
        IL.boost(o, 0, 0, 2.5, 0, 0.15)
    end)

    page:separator("Move")
    act(page, "Launch into the sky", "0x41a03275", "Launches the selected objects upward.", function(o: string)
        loose(o)
        IL.boost(o, IL.rand(-3, 3), IL.rand(-3, 3), IL.rand(15, 25), 0, 0.3)
    end)
    act(page, "Push away", "0x7c030a11", "Pushes the selected objects away from you.", function(o: string)
        loose(o)
        local dx, dy = away_from_me(o)
        IL.boost(o, dx * 14, dy * 14, 3, 0, 0.25)
    end)
    act(page, "Jump", "0x7c030a11", "The selected objects hop.", function(o: string)
        loose(o)
        IL.boost(o, 0, 0, 7, 0, 0.15)
    end)
    act(page, "Kick", "0x7c030a11", "Kicks the selected objects away, spinning.", function(o: string)
        loose(o)
        local dx, dy = away_from_me(o)
        IL.boost(o, dx * 18, dy * 18, 5, 0, 0.2)
        IL.later(0.05, function()
            if IL.exists(o) then
                IL.spin_velocity(o, IL.rand(-8, 8), IL.rand(-8, 8), IL.rand(-8, 8))
            end
        end)
    end)
    act(page, "Teleport to me", "0x607ab926", "Brings the selected objects in front of you.", function(o: string, i: number)
        local x, y, z = L.front(2 + (i - 1) * 1.2, nil, 0.3)
        if x ~= nil then
            IL.freeze(o, false)
            IL.set_coords(o, x :: number, y :: number, z :: number)
            pcall(vise.native.call, "OBJECT::PLACE_OBJECT_ON_GROUND_PROPERLY", "h,b,b->b", o, false, false)
        end
    end, { cap = 12 })
    act(page, "Teleport me to it", "0x9d9cbba2", "Takes you next to the first selected object.", nil, {
        all = function(list: { string })
            local o = list[1]
            local x, y, z = L.coords(o)
            local me = L.ped()
            if x == nil or me == nil then
                return
            end
            local gz = IL.ground_z(x :: number, (y :: number) + 1.5, (z :: number) + 3)
            IL.set_coords(me :: string, x :: number, (y :: number) + 1.5, (gz or z :: number) + 1.0)
        end,
    })
    act(page, "Place on ground", "0x86c04821", "Sets the selected objects down on the ground.", function(o: string)
        pcall(vise.native.call, "OBJECT::PLACE_OBJECT_ON_GROUND_PROPERLY", "h,b,b->b", o, false, false)
    end)
    act(page, "Rotate 90 degrees", "0x7c030a11", "Turns the selected objects a quarter turn.", function(o: string)
        IL.set_heading(o, ((L.heading(o) or 0) + math.pi / 2) % IL.TWO_PI)
    end)
    act(page, "Upside down", "0x8b2c8eaf", "Turns the selected objects upside down.", function(o: string)
        IL.set_rotation(o, 0, math.pi, L.heading(o) or 0)
    end)
    act(page, "Attach to me (carry)", "0xdd7c69a9", "You carry the selected objects in your right hand.", function(o: string)
        local me = L.ped()
        if me == nil then
            return
        end
        local bone = 0
        local ok, idx = pcall(vise.native.call, "PED::GET_PED_BONE_INDEX", "h,i32->i32", me, RIGHT_HAND)
        if ok and type(idx) == "number" and idx >= 0 then
            bone = idx
        end
        IL.freeze(o, false)
        IL.collision(o, false)
        pcall(vise.native.call, "ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->",
            o, me, bone, 0.12, 0.0, 0.0, 0.0, 0.0, 0.0, false, false, false, false, 2)
        carried[o] = true
    end, { cap = 4 })
    act(page, "Detach / drop", "0x86c04821", "Drops what you carry.", function(o: string)
        pcall(vise.native.call, "ENTITY::DETACH_ENTITY", "h,b,b->", o, true, true)
        IL.collision(o, true)
        IL.wake(o)
        carried[o] = nil
    end)

    page:separator("Size")
    R.scale = page:slider({
        label = "Scale (%)",
        min = 10,
        max = 1000,
        step = 10,
        default = 200,
        unit = "%",
        fast_step = 50,
        help = "The size 'Apply scale' gives.",
        on_alt = IL.alt("objs"),
    })
    act(page, "Apply scale", "0xb0ef0394", "Resizes the selected objects.", function(o: string)
        pcall(vise.native.call, "OBJECT::_SET_OBJECT_SCALE", "h,f32->", o, R.scale.value / 100)
    end)
    act(page, "Normal size", "0x607ab926", "Gives the selected objects their own size back.", function(o: string)
        pcall(vise.native.call, "OBJECT::_SET_OBJECT_SCALE", "h,f32->", o, 1.0)
    end)

    page:separator("Make")
    act(page, "Duplicate", "0xb0ef0394", "Spawns a copy next to/in front of you.", nil, {
        job = true,
        all = function(list: { string })
            local n = 0
            for i, o in ipairs(list) do
                if i > 4 then
                    break
                end
                local model = IL.model_of(o)
                local x, y, z = L.front(2.5 + (i - 1) * 1.5, nil, 0.0)
                if model ~= nil and x ~= nil then
                    local h, err = IL.spawn_object(model :: string, x :: number, y :: number, z :: number)
                    if h ~= nil then
                        IL.set_heading(h :: string, L.heading(o) or 0)
                        pcall(vise.native.call, "OBJECT::PLACE_OBJECT_ON_GROUND_PROPERLY", "h,b,b->b", h, false, false)
                        IL.track(h :: string, "inspector", false)
                        IL.note_object(h)
                        n += 1
                    elseif err ~= nil then
                        L.menu_notice(err)
                    end
                end
            end
            if n > 0 then
                L.notify("Duplicate: the copy appears next to you")
            end
        end,
    })
    act(page, "Next colour (tint)", "0x850dc90e", "Gives the selected objects their next colour.", function(o: string)
        local ok, cur = pcall(vise.native.call, "OBJECT::GET_OBJECT_TINT_INDEX", "h->i32", o)
        local i = if ok and type(cur) == "number" and cur >= 0 then cur else -1
        pcall(vise.native.call, "OBJECT::SET_OBJECT_TINT_INDEX", "h,i32->", o, (i + 1) % 16)
    end)
    act(page, "Hide all of this model (40 m)", "0xad5bdf4f", "Hides every object of this model within 40 m.", function(o: string)
        local model = IL.model_of(o)
        local x, y, z = L.coords(o)
        if model == nil or x == nil or #hides >= 32 then
            return
        end
        pcall(vise.native.call, "ENTITY::CREATE_MODEL_HIDE", "v3,f32,u64,b,b->", x, y, z, 40.0, model, true, true)
        table.insert(hides, { x = x :: number, y = y :: number, z = z :: number, m = model :: string })
    end, { cap = 8 })
    local sho: any = {
        label = "Show hidden models",
        instant = true,
        help = "Shows every model hidden here again.",
        on_alt = IL.alt("objs"),
        on_select = function(_r: any)
            local n = #hides
            remove_hides()
            L.menu_notice(string.format("Shown again: %d", n))
        end,
    }
    IL.add_icon(sho, "0xc3f44390")
    page:action(sho)

    page:separator("Lights")
    R.lamp = page:list({
        label = "Lamp colour",
        items = names(LAMP),
        default = 7,
        help = "The colour 'Set lamp colour' gives (Rainbow cycles, Off removes it).",
        on_alt = IL.alt("objs"),
    })
    act(page, "Set lamp colour", "0xcbc1a33", "Lights the selected lamps in the colour above.", function(o: string)
        lamps[o] = if R.lamp.value == 1 then nil else R.lamp.value
    end, { cap = 24 })
    sw(page, "Lamp lights off", "0xcbc1a33", "The selected lamps are dark while on; off lights them again.", {
        apply = function(o: string)
            pcall(vise.native.call, "ENTITY::SET_ENTITY_LIGHTS", "h,b->", o, true)
        end,
        undo = function(o: string)
            pcall(vise.native.call, "ENTITY::SET_ENTITY_LIGHTS", "h,b->", o, false)
        end,
    })
    R.signal = page:list({
        label = "Traffic light",
        items = { "Green", "Red", "Amber", "Normal" },
        default = 1,
        help = "The state 'Set traffic light' gives (Normal hands it back to the game).",
        on_alt = IL.alt("objs"),
    })
    act(page, "Set traffic light", "0x8b2c8eaf", "Sets the selected traffic lights.", function(o: string)
        local state = R.signal.value - 1
        pcall(vise.native.call, "ENTITY::_SET_TRAFFIC_LIGHT_OVERRIDE", "h,i32->", o, state)
        signals[o] = if state == 3 then nil else true
    end)

    page:separator("Safes")
    -- The world section owns safe codes. On 1.0.2.1 its "Unlock this safe's code" is "Not available
    -- on PC" (the discovery natives have no known PC signature and change story progress a save
    -- keeps), so this row is greyed out the same way until world exposes learn_safe_code(object).
    local function safe_fn(): any
        local w = if type(L.shared) == "table" then L.shared.world else nil
        local fn = if type(w) == "table" then w.learn_safe_code else nil
        return if type(fn) == "function" then fn else nil
    end
    act(page, "Learn this safe's code", "0x13184d2b", "Learns the code of the selected safe or keypad.", nil, {
        enabled = function(_r: any): boolean
            return safe_fn() ~= nil
        end,
        disabled_text = "Not available on PC",
        all = function(list: { string })
            local fn = safe_fn()
            if fn == nil then
                L.menu_notice("Not available on PC")
                return
            end
            local ok, msg = pcall(fn, list[1])
            if not ok then
                L.log("inspector: safe code: " .. L.err_text(msg))
                L.menu_notice("Learn this safe's code failed (see vise.log)")
            elseif type(msg) == "string" then
                L.menu_notice(msg)
            end
        end,
    })

    page:separator("Switches")
    sw(page, "Freeze", "0x13184d2b", "Freezes position.", {
        apply = function(o: string)
            IL.freeze(o, true)
        end,
        undo = function(o: string)
            IL.freeze(o, false)
        end,
    })
    sw(page, "No collision (walk through)", "0xc9bcb24a", "You walk through the selected objects while on.", {
        apply = function(o: string)
            IL.collision(o, false)
        end,
        undo = function(o: string)
            IL.collision(o, true)
        end,
    })
    sw(page, "Invisible", "0xad5bdf4f", "The selected objects are hidden while on.", {
        apply = function(o: string)
            IL.visible(o, false)
        end,
        undo = function(o: string)
            IL.visible(o, true)
        end,
    })
    sw(page, "See-through", "0x9620a21d", "The selected objects are half transparent while on.", {
        apply = function(o: string)
            IL.alpha(o, 110)
        end,
        undo = function(o: string)
            IL.alpha(o, nil)
        end,
    })
    sw(page, "Invincible", "0x9705a34b", "The selected objects take no damage while on.", {
        apply = function(o: string)
            IL.invincible(o, true)
        end,
        undo = function(o: string)
            IL.invincible(o, false)
        end,
    })
    sw(page, "No gravity (float)", "0x41a03275", "The selected objects float while on.", {
        apply = function(o: string)
            loose(o)
            IL.gravity(o, false)
            IL.set_velocity(o, 0, 0, 0.8)
        end,
        undo = function(o: string)
            IL.gravity(o, true)
            IL.wake(o)
        end,
    })
    sw(page, "Spin", "0x607ab926", "The selected objects spin while on.", {
        cap = 16,
        tick = function(o: string, dt: number)
            IL.set_heading(o, ((L.heading(o) or 0) + dt * 3) % IL.TWO_PI)
        end,
    })
    sw(page, "Magnet (pull to me)", "0x9d9cbba2", "The selected objects are pulled to you while on.", {
        cap = 16,
        apply = function(o: string)
            loose(o)
        end,
        tick = function(o: string, _dt: number)
            local x, y, z = L.coords(o)
            local mx, my, mz = L.coords()
            if x == nil or mx == nil then
                return
            end
            local dx, dy, dz = (mx :: number) - (x :: number), (my :: number) - (y :: number), (mz :: number) + 0.5 - (z :: number)
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            if d > 2.5 then
                local s = math.min(14, d * 1.5)
                IL.set_velocity(o, dx / d * s, dy / d * s, dz / d * s + 0.6)
            end
        end,
    })
    local orbit: { [string]: { a: number, r: number } } = {}
    sw(page, "Orbit me", "0x607ab926", "The selected objects circle around you while on.", {
        cap = 12,
        apply = function(o: string)
            local x, y = L.coords(o)
            local mx, my = L.coords()
            local r, a = 4, 0
            if x ~= nil and mx ~= nil then
                local dx, dy = (x :: number) - (mx :: number), (y :: number) - (my :: number)
                r = math.clamp(math.sqrt(dx * dx + dy * dy), 3, 12)
                a = math.atan2(dy, dx)
            end
            orbit[o] = { a = a, r = r }
            IL.freeze(o, false)
            IL.gravity(o, false)
        end,
        tick = function(o: string, dt: number)
            local st = orbit[o]
            local mx, my, mz = L.coords()
            if st == nil or mx == nil then
                return
            end
            st.a = (st.a + dt * 1.6) % IL.TWO_PI
            IL.set_coords(o, (mx :: number) + math.cos(st.a) * st.r, (my :: number) + math.sin(st.a) * st.r, (mz :: number) + 1.2)
        end,
        undo = function(o: string)
            orbit[o] = nil
            IL.gravity(o, true)
            IL.wake(o)
        end,
    })
    sw(page, "Unbreakable", "0x9705a34b", "The selected objects can't break while on.", {
        apply = function(o: string)
            pcall(vise.native.call, "PHYSICS::SET_DISABLE_BREAKING", "h,b->", o, true)
            pcall(vise.native.call, "PHYSICS::SET_DISABLE_FRAG_DAMAGE", "h,b->", o, true)
            pcall(vise.native.call, "VISE::_SET_ENTITY_CAN_BREAK", "h,b->i32", o, false)
        end,
        undo = function(o: string)
            pcall(vise.native.call, "PHYSICS::SET_DISABLE_BREAKING", "h,b->", o, false)
            pcall(vise.native.call, "PHYSICS::SET_DISABLE_FRAG_DAMAGE", "h,b->", o, false)
            pcall(vise.native.call, "VISE::_SET_ENTITY_CAN_BREAK", "h,b->i32", o, true)
        end,
    })
    sw(page, "Roadblock (cars avoid it)", "0x8b2c8eaf", "Traffic drives around the selected objects while on.", {
        apply = function(o: string)
            pcall(vise.native.call, "OBJECT::SET_OBJECT_FORCE_VEHICLES_TO_AVOID", "h,b->", o, true)
        end,
        undo = function(o: string)
            pcall(vise.native.call, "OBJECT::SET_OBJECT_FORCE_VEHICLES_TO_AVOID", "h,b->", o, false)
        end,
    })
    local go: any = {
        label = "Glow",
        items = { "Off", "Red", "Green", "Blue", "Pink", "Purple", "White", "Cyan", "Yellow", "Orange" },
        default = 1,
        help = "The selected objects glow in this colour (Off stops it).",
        on_alt = IL.alt("objs"),
        on_change = function(idx: number, _item: any, _r: any)
            for _, o in ipairs(IL.targets("objs", 24)) do
                glows[o] = if idx == 1 then nil else idx
            end
        end,
    }
    IL.add_icon(go, "0xcbc1a33")
    R.glow = page:list(go)

    page:separator("Other")
    act(page, "Delete", "0x1524541f", "Deletes it (its map icon goes too). With 'Apply to all', story and mission objects are spared.", function(o: string)
        if IL.spare("objs", o) then
            return
        end
        IL.select("objs", o, false)
        lamps[o] = nil
        glows[o] = nil
        carried[o] = nil
        IL.K.objs.found[o] = nil
        IL.delete(o)
    end)
end

function O.build(Lapi: any)
    L = Lapi
    build_list_page()
    build_options()
end

-- lamp colours and glows: a coloured light at each object every tick (at most 24 + 24)
function O.tick(dt: number)
    if next(lamps) == nil and next(glows) == nil then
        return
    end
    light_t = (light_t + dt * 0.25) % 1
    local function draw(map: { [string]: number }, up: number, range: number, power: number)
        local n = 0
        for o, idx in pairs(map) do
            n += 1
            if n > 24 or not IL.exists(o) then
                map[o] = nil
            else
                local c = LAMP[idx]
                local r, g, b
                if c == nil or c[2] == nil then
                    r, g, b = hsv(light_t)
                else
                    r, g, b = c[2], c[3], c[4]
                end
                local x, y, z = L.coords(o)
                if x ~= nil then
                    pcall(vise.native.call, "GRAPHICS::DRAW_LIGHT_WITH_RANGE", "v3,i32,i32,i32,f32,f32->", x, y, (z :: number) + up, r, g, b, range, power)
                end
            end
        end
    end
    draw(lamps, 2.5, 10.0, 6.0)
    draw(glows, 0.6, 3.5, 8.0)
end

local function reset_all()
    table.clear(lamps)
    table.clear(glows)
    remove_hides()
    for o, _ in pairs(signals) do
        if IL.exists(o) then
            pcall(vise.native.call, "ENTITY::_SET_TRAFFIC_LIGHT_OVERRIDE", "h,i32->", o, 3)
        end
    end
    table.clear(signals)
    for o, _ in pairs(carried) do
        if IL.exists(o) then
            pcall(vise.native.call, "ENTITY::DETACH_ENTITY", "h,b,b->", o, true, true)
            IL.collision(o, true)
        end
    end
    table.clear(carried)
end

function O.unload()
    reset_all()
end

-- "Disable all mods": lights, glows, hides, traffic lights and carried objects back; Glow row to Off
function O.disable_all()
    reset_all()
    if R.glow ~= nil then
        R.glow.value = 1
    end
end

return O
