-- Leonida Menu (PC) - section "inspector": Peds Menu (insp_peds), Manipulate Options
-- (insp_ped_options), Wardrobe (insp_wardrobe), Outfit presets (dress it) (insp_ped_presets),
-- Change Model (insp_change_model) and the PC pages behind them (insp_model_list,
-- insp_their_outfits). Loading this module calls no native.
--
-- Natives: the proven 1.0.2.1 calls of fun_lib / fun_menu / fun_guards / model_anim, plus
-- TASK_HANDS_UP "h,i32,h,i32,i32->", TASK_COWER "h,i32,h,i32->", TASK_WANDER_STANDARD "h,f32,i32->",
-- TASK_ARREST_PED "h,h->", TASK_JUMP (VISE docs/re-shards ped-camera-world / graphics-script-tasks,
-- Kerosene npc.cpp TASK_HANDS_UP(ped, 10000, me, -1, 0)).

local IL = require("leonida/sections/inspector_lib")
local IO = require("leonida/sections/inspector_outfit")

local P = {}

local L: any = nil

local DANCES = {
    { "Off" },
    { "Techno", "stand_dance_techno_med" },
    { "Techno max", "stand_dance_techno_max" },
    { "Hip hop", "stand_dance_hiphop_med" },
    { "Hip hop chill", "stand_dance_hiphop_withproprhand_low" },
    { "Twerk", "stand_dance_twerk" },
    { "Latin", "stand_dance_latin_med" },
    { "Rock", "stand_dance_rock_med" },
    { "Drunk dance", "stand_dance_drunk_med" },
    { "Cheer", "stand_cheer" },
}

-- weapon names and the game's weaponspec keys (fun_guards.luau, the PS5 table)
local WEAPONS = {
    { "None", 0 },
    { "Girardi ES9", 0x362C337E },
    { "AdB PD-90", 0x78F78BAD },
    { "Fortune & Son Moreland 850", 0xF238661C },
    { "Duke 556", 0x298D4E30 },
    { "Kozlov KZ-59", 0x5DD5E66D },
    { "AdB M350", 0xD1882243 },
}

local R: any = {}

-- Strip (loop): the outfit each ped wore before, put back when the switch goes off
local snaps: { [string]: number } = {}

-- peds the Dance row set dancing (stopped by Off, "Disable all mods" and unload)
local dancing: { [string]: boolean } = {}
local dancing_n = 0

local function names(list: { any }): { string }
    local out = {}
    for _, e in ipairs(list) do
        table.insert(out, e[1])
    end
    return out
end

local function scenario(p: string, name: string, ms: number)
    local hd = L.heading(p) or 0
    pcall(vise.native.call, "TASK::TASK_START_SCENARIO_IN_PLACE_HASH", "h,u32,i32,b,u32,f32,b->", p, IL.joaat(name), ms, false, 0, hd, false)
end

local function alive(p: string): boolean
    return IL.exists(p) and not IL.is_dead(p)
end

local function fighter(p: string)
    pcall(vise.native.call, "PED::SET_PED_COMBAT_ATTRIBUTES", "h,i32,b->", p, 46, true)
    pcall(vise.native.call, "PED::SET_PED_COMBAT_ATTRIBUTES", "h,i32,b->", p, 5, true)
    pcall(vise.native.call, "PED::SET_PED_FLEE_ATTRIBUTES", "h,i32,b->", p, 0, false)
end

local function combat(p: string, target: string)
    pcall(vise.native.call, "TASK::TASK_COMBAT_PED", "h,h,u32,i32,i32,i32->", p, target, 0, 0, 0, 0)
end

local function fists(p: string)
    local ok, w = pcall(vise.native.call, "WEAPON::_GET_DEFAULT_UNARMED_WEAPON_HASH", "h->u32", p)
    if ok and type(w) == "number" and w ~= 0 then
        pcall(vise.native.call, "WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", p, w, true, 0, false, false, 0)
    end
end

local function in_front(dist: number): (number?, number?, number?)
    return L.front(dist, nil, 0)
end

local COP_GROUP = 0

local function is_cop(p: string): boolean
    local ok, g = pcall(vise.native.call, "PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", p)
    if ok and type(g) == "number" and (g % 4294967296) == COP_GROUP then
        return true
    end
    return false
end

-- Runs a job step on every target with a cap; collects the first message.
local function job_each(list: { string }, cap: number, fn: (string) -> (boolean, string?)): (number, string?)
    local n, msg = 0, nil
    for i, p in ipairs(list) do
        if i > cap then
            break
        end
        if IL.exists(p) then
            local ok, done, m = pcall(fn, p)
            if ok and done then
                n += 1
            elseif not ok then
                L.log_once("insp-job-" .. tostring(done), "inspector: " .. L.err_text(done))
                msg = msg or "failed (see vise.log)"
            else
                msg = msg or m
            end
        end
    end
    return n, msg
end

----------------------------------------------------------------------------- model change

-- Job: a new ped of `model` takes the place of p (position, heading, seat); p goes. Story and
-- mission characters are left alone (deleting them can break a mission).
local function replace_ped(p: string, model: string): (boolean, string?)
    if IL.is_mission(p) and not IL.mine[p] then
        return false, "Story and mission characters keep their model"
    end
    local x, y, z = L.coords(p)
    local hd = L.heading(p) or 0
    if x == nil then
        return false, "Not possible right now"
    end
    local veh = IL.vehicle_of(p)
    local seat: number? = nil
    if veh ~= nil then
        for _, o in ipairs(IL.occupants(veh :: string)) do
            if o.ped == p then
                seat = o.seat
            end
        end
    end
    local q, err = IL.spawn_ped(model, x :: number, y :: number, (z :: number) + (if veh ~= nil then 3 else 0), hd)
    if q == nil then
        return false, err
    end
    local was = IL.is_selected("peds", p)
    IL.delete(p)
    if veh ~= nil and seat ~= nil and IL.exists(veh) then
        pcall(vise.native.call, "PED::SET_PED_INTO_VEHICLE", "h,h,i32->", q, veh, seat)
    else
        pcall(vise.native.call, "TASK::TASK_WANDER_STANDARD", "h,f32,i32->", q, 10.0, 10)
    end
    IL.track(q :: string, "inspector", false)
    if was then
        IL.select("peds", p, false)
        IL.select("peds", q :: string, true)
    end
    return true, nil
end

local function build_model_pages()
    L.page("insp_change_model", "Change Model", {
        on_open = function(page: any, _param: any)
            if #page:rows_list() > 0 then
                return
            end
            local cats = IL.char_cats()
            if cats == nil then
                page:info({ label = "Model list not installed" })
                return
            end
            IL.want("chars")
            for i, c in ipairs(cats) do
                page:submenu(c[1], "insp_model_list", {
                    param = i,
                    help = "Model Changer lists: the picked model replaces the selected peds.",
                    on_alt = IL.alt("peds"),
                })
            end
        end,
    })
    L.page("insp_model_list", "Model list", {
        on_open = function(page: any, param: any)
            page:clear()
            local cats = IL.char_cats()
            local cat = if cats ~= nil and type(param) == "number" then cats[param] else nil
            if cat == nil then
                page:info({ label = "Model list not installed" })
                return
            end
            for i, pr in ipairs(IL.split_pairs(cat[2])) do
                local name, model = pr[1], pr[2]
                page:action({
                    id = "m" .. tostring(i),
                    label = name,
                    help = model,
                    on_alt = IL.alt("peds"),
                    on_select = function(_r: any)
                        local list = IL.targets("peds", 6)
                        if #list == 0 then
                            IL.no_targets("peds")
                            return
                        end
                        local n, msg = job_each(list, 6, function(p: string): (boolean, string?)
                            return replace_ped(p, model)
                        end)
                        if n > 0 then
                            L.notify(string.format("%s: %d changed", name, n), { seconds = 3 })
                        elseif msg ~= nil then
                            L.notify(msg)
                        end
                    end,
                })
            end
        end,
    })
end

----------------------------------------------------------------------------- outfits pages

local function outfit_label(o: number): string
    return IL.outfit_name(o) or string.format("Outfit %08X", o)
end

local function build_outfit_pages()
    -- Wardrobe
    local wd = L.page("insp_wardrobe", "Wardrobe", {
        on_tick = function(_dt: number, _page: any)
            -- "Or dress one ped (X)" opens the Wardrobe Menu (Outfit Changer in v0.5b) on the first selected ped
            local r = R.dress_one
            if r == nil then
                return
            end
            local sel = IL.selected("peds")
            local p = sel[1]
            r.opts.target = if L.get_page("wardrobe") ~= nil then "wardrobe" else "outfit_changer"
            r.opts.param = if p ~= nil then { ped = p, from = "inspector" } else nil
        end,
    })
    wd:list({
        label = "Outfit for the selected peds",
        items = { "Naked", "Random outfit", "Remove tattoos" },
        default = 2,
        help = "Naked / Random outfit / Remove tattoos for every selected ped (press applies).",
        on_alt = IL.alt("peds"),
        on_select = function(idx: number, _item: any, _r: any)
            local list = IL.targets("peds", 6)
            if #list == 0 then
                IL.no_targets("peds")
                return
            end
            local fn = if idx == 1 then IO.naked elseif idx == 2 then IO.random_outfit else IO.remove_tattoos
            local n, msg = job_each(list, 6, fn)
            if n == 0 and msg ~= nil then
                L.notify(msg)
            end
        end,
    })
    wd:submenu("Outfit presets (dress it)", "insp_ped_presets", { help = "Preset slots for the selected peds.", on_alt = IL.alt("peds") })
    R.dress_one = wd:submenu("Or dress one ped (X)", "wardrobe", {
        help = "Wardrobe Menu on one picked ped (the first selected).",
        enabled = function(_r: any): boolean
            return #IL.selected("peds") > 0
        end,
        disabled_text = "Select peds in the Peds Menu",
        on_alt = IL.alt("peds"),
    })

    -- Outfit presets (dress it)
    local pr = L.page("insp_ped_presets", "Outfit presets (dress it)")
    local o: any = { help = "Ready outfits of the selected peds' models.", on_alt = IL.alt("peds") }
    IL.add_icon(o, "0x985827f")
    pr:submenu("Ready outfits", "insp_their_outfits", o)
    pr:separator("Saved presets")
    R.slot = pr:slider({ label = "Slot", min = 1, max = 20, step = 1, default = 1, help = "Outfit preset slot 1-20.", on_alt = IL.alt("peds") })
    pr:info({
        label = "In this slot",
        value_text = function(_r: any): string?
            return IO.slot_text(R.slot.value)
        end,
        help = "What the slot holds (Player Model Menu > Outfit presets saves the slots).",
    })
    pr:action({
        label = "Load this slot on them",
        help = "Loads the selected preset slot on the selected nearby peds.",
        on_alt = IL.alt("peds"),
        on_select = function(_r: any)
            local list = IL.targets("peds", 6)
            if #list == 0 then
                IL.no_targets("peds")
                return
            end
            local slot = R.slot.value
            local n, msg = job_each(list, 6, function(p: string): (boolean, string?)
                return IO.load_slot(p, slot)
            end)
            if n == 0 and msg ~= nil then
                L.notify(msg)
            end
        end,
    })
    pr:separator("Quick")
    local function quick(label: string, help: string, fn: (string) -> (boolean, string?))
        pr:action({
            label = label,
            help = help,
            on_alt = IL.alt("peds"),
            on_select = function(_r: any)
                local list = IL.targets("peds", 6)
                if #list == 0 then
                    IL.no_targets("peds")
                    return
                end
                local n, msg = job_each(list, 6, fn)
                if n == 0 and msg ~= nil then
                    L.notify(msg)
                end
            end,
        })
    end
    quick("Take their clothes off", "Removes the clothes of the selected peds.", IO.naked)
    quick("Random outfit for them", "Random outfit for the selected peds.", IO.random_outfit)
    quick("Remove their tattoos", "Removes tattoos of the selected peds.", IO.remove_tattoos)

    -- Their ready outfits (PS5: their_outfits opened with param 0x40000 = the selected nearby peds)
    L.page("insp_their_outfits", "Their ready outfits", {
        on_open = function(page: any, _param: any)
            page:clear()
            local list = IL.targets("peds", 8)
            if #list == 0 then
                page:info({ label = "Select peds in the Peds Menu" })
                return
            end
            local first = list[1]
            local model = IL.model_of(first)
            if model == nil then
                page:info({ label = "No ready outfits" })
                return
            end
            local outfits: { number } = {}
            local function add(o: number)
                if o ~= 0 and table.find(outfits, o) == nil and #outfits < 40 then
                    table.insert(outfits, o)
                end
            end
            for _, p in ipairs(list) do
                if IL.model_of(p) == model then
                    add(IO.equipped_outfit(p))
                end
            end
            for _, e in ipairs(IL.refresh("peds")) do
                if IL.model_of(e.h) == model then
                    add(IO.equipped_outfit(e.h))
                end
            end
            for _, o in ipairs(IO.seen_outfits(model :: string)) do
                add(o)
            end
            if #outfits == 0 then
                page:info({ label = "No ready outfits" })
                return
            end
            for i, oh in ipairs(outfits) do
                page:action({
                    id = "o" .. tostring(i),
                    label = outfit_label(oh),
                    help = "Dresses the selected peds of this model in this ready outfit.",
                    on_alt = IL.alt("peds"),
                    on_select = function(_r: any)
                        local n, msg = job_each(IL.targets("peds", 6), 6, function(p: string): (boolean, string?)
                            local m = IL.model_of(p)
                            if m == nil then
                                return false, "Not possible right now"
                            end
                            return IO.wear_ready(p, m :: string, oh)
                        end)
                        if n == 0 and msg ~= nil then
                            L.notify(msg)
                        end
                    end,
                })
            end
        end,
    })
end

----------------------------------------------------------------------------- Peds Menu

local function build_list_page()
    local page = L.page("insp_peds", "Peds Menu", {
        on_open = function(_page: any, _param: any)
            IL.want("chars")
            IL.list_open("peds")
        end,
        on_tick = function(_dt: number, _page: any)
            IL.list_tick("peds")
        end,
    })
    IL.settings_rows(page, "peds", 10, 200, 10, 60)
    local o: any = {
        label = "Include dead peds",
        keep_on_disable_all = true,
        default = true,
        help = "Dead peds are listed too.",
        on_alt = IL.alt("peds"),
        on_change = function(_on: boolean, _r: any)
            IL.list_changed("peds")
        end,
    }
    IL.add_icon(o, "0x5306ba0e")
    IL.K.peds.rows.dead = page:toggle(o)
    local function sub(label: string, target: string, icon: string, help: string)
        local so: any = { help = help, on_alt = IL.alt("peds") }
        IL.add_icon(so, icon)
        page:submenu(label, target, so)
    end
    sub("Wardrobe", "insp_wardrobe", "0x3b82b0c7", "Opens the wardrobe for the selected peds.")
    sub("Change Model", "insp_change_model", "0x5cf5f375", "Change the model of the selected peds.")
    sub("Manipulate Options", "insp_ped_options", "0xbc57ccc5", "Opens the ped actions and switches.")
    page:separator("Selection")
    local co: any = {
        label = "Clear selection",
        instant = true,
        help = "Unselects every target.",
        on_alt = IL.alt("peds"),
        on_select = function(_r: any)
            IL.clear_selection("peds")
        end,
    }
    IL.add_icon(co, "0xec2090b1")
    page:action(co)
    local so: any = {
        label = "Add selected ped to Spooner",
        instant = true,
        help = "Adds the selected ped to the Spooner database.",
        on_alt = IL.alt("peds"),
        on_select = function(_r: any)
            local sel = IL.selected("peds")
            if #sel == 0 then
                IL.no_targets("peds")
                return
            end
            local fun = L.fun
            if type(fun) ~= "table" or type(fun.spooner_add) ~= "function" then
                L.menu_notice("The Spooner is not loaded")
                return
            end
            for _, p in ipairs(sel) do
                pcall(fun.spooner_add, p, "ped", IL.name_of("peds", p))
            end
            L.notify(string.format("Added to Spooner: %d", #sel), { seconds = 3 })
        end,
    }
    IL.add_icon(so, "0xaee1aee3")
    page:action(so)
    local cpo: any = {
        label = "Copy outfit to me",
        help = "Copies the selected ped's outfit to you.",
        on_alt = IL.alt("peds"),
        on_select = function(_r: any)
            local src = IL.selected("peds")[1]
            local me = L.ped()
            if src == nil then
                IL.no_targets("peds")
                return
            end
            if me == nil then
                L.notify("Not possible right now")
                return
            end
            local ok, done, msg = pcall(IO.dress_from, me, src)
            if not ok then
                L.log("inspector: copy outfit: " .. L.err_text(done))
                L.notify("Copy outfit to me failed (see vise.log)")
            elseif not done and msg ~= nil then
                L.notify(msg)
            end
        end,
    }
    IL.add_icon(cpo, "0x3b82b0c7")
    page:action(cpo)
    page:separator("Nearby peds (X: select)")
end

----------------------------------------------------------------------------- Manipulate Options

local function act(page: any, label: string, icon: string, help: string, each: ((string, number, { string }) -> ())?, extra: any?): any
    local o: any = { label = label, icon = icon, help = help, each = each }
    if extra ~= nil then
        for k, v in pairs(extra) do
            o[k] = v
        end
    end
    return IL.action(page, "peds", o)
end

local function sw(page: any, label: string, icon: string, help: string, o: any): any
    o.label = label
    o.icon = icon
    o.help = help
    return IL.switch(page, "peds", o)
end

local function build_options()
    local page = L.page("insp_ped_options", "Manipulate Options")
    local me = function(): string?
        return L.ped()
    end

    page:separator("Harm")
    act(page, "Kill", "0x5306ba0e", "Kills the selected peds.", function(p: string)
        IL.invincible(p, false)
        IL.set_health(p, 0)
    end)
    act(page, "Explode", "0xc49e00ea", "Explodes the selected peds.", function(p: string)
        local x, y, z = L.coords(p)
        if x ~= nil then
            IL.explode(x, y, z, IL.EXP_GRENADE, 1.0)
        end
    end, { cap = 24 })
    act(page, "Set on fire", "0x8b2c8eaf", "Sets the selected peds on fire.", function(p: string)
        IL.fire(p)
    end)
    act(page, "Launch into the sky", "0x41a03275", "Launches the selected peds upward.", function(p: string)
        IL.knock_down(p, 6)
        IL.boost(p, IL.rand(-3, 3), IL.rand(-3, 3), IL.rand(22, 30), 0.1, 0.35)
    end)
    act(page, "Knock down", "0x86c04821", "Knocks the selected peds over (they stand up after 3 s).", function(p: string)
        IL.knock_down(p, 3)
    end)
    act(page, "Scream in pain", "0xfffaf061", "The selected peds cry out in pain.", function(p: string)
        pcall(vise.native.call, "AUDIO::PLAY_PAIN", "h,i32,f32,b->", p, 2, 0.0, false)
    end)

    page:separator("Behaviour")
    act(page, "Scare them (flee)", "0xcbc1a33", "The selected peds run away from you.", function(p: string)
        local m = me()
        if m ~= nil and alive(p) then
            IL.clear_tasks(p)
            pcall(vise.native.call, "TASK::TASK_FLEE_PED", "h,h,i32,u64->", p, m, 0, 0)
        end
    end)
    sw(page, "Hands up", "0xbc57ccc5", "The selected peds put their hands up while on; off lets them go.", {
        every = 6,
        apply = function(p: string)
            local m = me()
            if m ~= nil and alive(p) then
                IL.keep_task(p, true)
                pcall(vise.native.call, "TASK::TASK_HANDS_UP", "h,i32,h,i32,i32->", p, 8000, m, -1, 0)
            end
        end,
        reapply = function(p: string)
            local m = me()
            if m ~= nil and alive(p) then
                pcall(vise.native.call, "TASK::TASK_HANDS_UP", "h,i32,h,i32,i32->", p, 8000, m, -1, 0)
            end
        end,
        undo = function(p: string)
            IL.keep_task(p, false)
            IL.clear_tasks(p)
        end,
    })
    act(page, "Cower", "0x86c04821", "The selected peds cower.", function(p: string)
        local m = me()
        if m ~= nil and alive(p) then
            pcall(vise.native.call, "TASK::TASK_COWER", "h,i32,h,i32->", p, 10000, m, 0)
        end
    end)
    act(page, "Attack me", "0xa55522db", "The selected peds attack you.", function(p: string)
        local m = me()
        if m ~= nil and alive(p) then
            fighter(p)
            combat(p, m)
        end
    end)
    act(page, "Fight each other", "0xd1a0e95", "The selected peds fight each other.", nil, {
        all = function(list: { string })
            local live = {}
            for _, p in ipairs(list) do
                if alive(p) then
                    table.insert(live, p)
                end
            end
            if #live < 2 then
                L.menu_notice("Select at least two peds")
                return
            end
            for i, p in ipairs(live) do
                fighter(p)
                combat(p, live[i % #live + 1])
            end
        end,
    })
    local dance_o: any = {
        label = "Dance",
        items = names(DANCES),
        default = 1,
        help = "The selected peds dance (Off stops them).",
        on_alt = IL.alt("peds"),
        on_change = function(idx: number, _item: any, _r: any)
            for _, p in ipairs(IL.targets("peds", 32)) do
                if alive(p) then
                    if idx == 1 then
                        if dancing[p] then
                            dancing[p] = nil
                            dancing_n -= 1
                        end
                        IL.keep_task(p, false)
                        IL.clear_tasks(p)
                    else
                        if not dancing[p] and dancing_n < 64 then
                            dancing[p] = true
                            dancing_n += 1
                        end
                        IL.keep_task(p, true)
                        scenario(p, DANCES[idx][2], -1)
                    end
                end
            end
        end,
    }
    IL.add_icon(dance_o, "0x4ed1c639")
    R.dance = page:list(dance_o)
    act(page, "Jump", "0x7c030a11", "The selected peds jump.", function(p: string)
        if alive(p) then
            pcall(vise.native.call, "TASK::TASK_JUMP", "h,b->", p, true)
        end
    end)
    sw(page, "Duck", "0x86c04821", "The selected peds crouch while on; off lets them stand up.", {
        apply = function(p: string)
            if alive(p) then
                IL.keep_task(p, true)
                scenario(p, "squat_ground", -1)
            end
        end,
        undo = function(p: string)
            IL.keep_task(p, false)
            IL.clear_tasks(p)
        end,
    })
    sw(page, "Come to me", "0x9d9cbba2", "The selected peds walk to you while on; off lets them go.", {
        now = true,
        every = 3,
        apply = function(p: string)
            IL.keep_task(p, true)
        end,
        reapply = function(p: string)
            local m = me()
            if m ~= nil and alive(p) then
                pcall(vise.native.call, "TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", p, m, -1, 1.5, 2.0)
            end
        end,
        undo = function(p: string)
            IL.keep_task(p, false)
            IL.clear_tasks(p)
        end,
    })
    local follow_i = 0
    local follow_slot: { [string]: number } = {} -- each follower keeps its place in the ring
    sw(page, "Follow me (bodyguard)", "0xdd7c69a9", "The selected peds follow you like bodyguards while on.", {
        now = true,
        every = 6,
        apply = function(p: string)
            IL.keep_task(p, true)
            pcall(vise.native.call, "PED::SET_PED_FLEE_ATTRIBUTES", "h,i32,b->", p, 0, false)
        end,
        reapply = function(p: string)
            local m = me()
            if m ~= nil and alive(p) then
                local slot = follow_slot[p]
                if slot == nil then
                    follow_i += 1
                    slot = follow_i % 8
                    follow_slot[p] = slot
                end
                local a = slot * math.pi / 4
                pcall(vise.native.call, "TASK::TASK_FOLLOW_TO_OFFSET_OF_ENTITY", "h,h,v3,f32,i32,f32,b,b,b,b,b->",
                    p, m, math.cos(a) * 1.8, -1.5 + math.sin(a) * 1.2, 0.0, 2.0, -1, 0.75, true, false, false, false, false)
            end
        end,
        undo = function(p: string)
            follow_slot[p] = nil
            IL.keep_task(p, false)
            IL.clear_tasks(p)
        end,
    })
    act(page, "Walk away", "0xcbc1a33", "The selected peds wander off.", function(p: string)
        if alive(p) then
            IL.keep_task(p, false)
            IL.clear_tasks(p)
            pcall(vise.native.call, "TASK::TASK_WANDER_STANDARD", "h,f32,i32->", p, 10.0, 10)
        end
    end)
    sw(page, "Freeze", "0x13184d2b", "Freezes position.", {
        apply = function(p: string)
            IL.freeze(p, true)
        end,
        undo = function(p: string)
            IL.freeze(p, false)
        end,
    })
    act(page, "Calm down", "0x5fd0bcd5", "The selected peds stop fighting or fleeing.", function(p: string)
        if alive(p) then
            IL.keep_task(p, false)
            IL.clear_tasks(p)
            pcall(vise.native.call, "PED::SET_PED_FLEE_ATTRIBUTES", "h,i32,b->", p, 0, true)
        end
    end)

    page:separator("Weapons & police")
    R.weapon = page:list({
        label = "Weapon",
        items = names(WEAPONS),
        default = 5,
        help = "Weapon the peds get.",
        on_alt = IL.alt("peds"),
    })
    act(page, "Give weapon", "0xa55522db", "Gives the selected peds the weapon above.", function(p: string)
        if not alive(p) then
            return
        end
        local w = WEAPONS[R.weapon.value]
        if w == nil or w[2] == 0 then
            fists(p)
            return
        end
        local ok, r = pcall(vise.native.call, "VISE::_GIVE_ITEM_TO_PED", "h,u32,i32->i32", p, w[2], 1)
        if ok and r == 1 then
            pcall(vise.native.call, "WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", p, w[2], true, 0, false, false, 0)
        end
    end)
    act(page, "Remove weapons", "0xb69f966f", "Takes every weapon off the selected peds.", nil, {
        job = true,
        all = function(list: { string })
            for _, cls in ipairs({ 3, 2, 1 }) do
                for _, p in ipairs(list) do
                    if IL.exists(p) then
                        pcall(vise.native.call, "WEAPON::_REMOVE_ALL_PED_WEAPONS_OF_CATEGORY", "h,i32,u32->", p, cls, IL.REMOVE_REASON)
                    end
                end
                L.wait(150)
            end
            for _, p in ipairs(list) do
                if IL.exists(p) then
                    fists(p)
                end
            end
        end,
    })
    act(page, "Call the cops on me", "0x17ce5de0", "The selected peds call the police on you (one more star).", nil, {
        all = function(_list: { string })
            local m = me()
            if m == nil then
                return
            end
            local ok, cur = pcall(vise.native.call, "PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", m)
            local stars = if ok and type(cur) == "number" then cur else 0
            pcall(vise.native.call, "PLAYER::SET_PLAYER_WANTED_LEVEL", "h,i32->", m, math.clamp(stars + 1, 1, 5))
        end,
    })
    act(page, "Call the cops on them", "0xecda47b5", "Police around you go after the selected peds.", nil, {
        all = function(list: { string })
            if COP_GROUP == 0 then
                COP_GROUP = IL.joaat("cop")
            end
            local cops = {}
            local sel: { [string]: boolean } = {}
            for _, p in ipairs(list) do
                sel[p] = true
            end
            for _, e in ipairs(IL.refresh("peds", true)) do
                if not sel[e.h] and not e.dead and is_cop(e.h) then
                    table.insert(cops, e.h)
                end
            end
            if #cops == 0 then
                L.menu_notice("No police nearby")
                return
            end
            local live = {}
            for _, p in ipairs(list) do
                if alive(p) then
                    table.insert(live, p)
                end
            end
            if #live == 0 then
                return
            end
            for i, c in ipairs(cops) do
                if i > 12 then
                    break
                end
                local target = live[(i - 1) % #live + 1]
                pcall(vise.native.call, "TASK::TASK_ARREST_PED", "h,h->", c, target)
                IL.later(6, function()
                    if alive(c) and alive(target) then
                        combat(c, target)
                    end
                end)
            end
            L.menu_notice(string.format("Police sent: %d", math.min(#cops, 12)))
        end,
    })

    page:separator("Other")
    act(page, "Teleport to me", "0x607ab926", "Brings the selected peds in front of you.", function(p: string, i: number)
        local x, y, z = in_front(2 + (i - 1) * 0.8)
        if x == nil then
            return
        end
        if IL.vehicle_of(p) ~= nil then
            IL.clear_tasks_now(p)
        end
        IL.set_coords(p, x :: number, y :: number, z :: number)
        IL.set_heading(p, (L.heading() or 0) + math.pi)
    end, { cap = 16 })
    sw(page, "Invincible", "0x9705a34b", "The selected peds can't die while on.", {
        apply = function(p: string)
            IL.invincible(p, true)
        end,
        undo = function(p: string)
            IL.invincible(p, false)
        end,
    })
    sw(page, "Invisible", "0xad5bdf4f", "The selected peds are hidden while on.", {
        apply = function(p: string)
            IL.visible(p, false)
        end,
        undo = function(p: string)
            IL.visible(p, true)
        end,
    })
    act(page, "Revive", "0x4f4d22fa", "Brings the selected dead peds back to life.", function(p: string)
        if not IL.is_dead(p) then
            return
        end
        pcall(vise.native.call, "PED::RESURRECT_PED", "h->", p)
        pcall(vise.native.call, "PED::REVIVE_INJURED_PED", "h->", p)
        IL.set_health(p, IL.max_health(p))
        IL.clear_tasks_now(p)
    end)
    act(page, "Strip", "0x3b82b0c7", "Takes the clothes off the selected peds.", function(p: string)
        if IL.is_human(p) then
            IO.strip(p)
        end
    end, { cap = 32, job = true, batch = 4 })
    sw(page, "Strip (loop)", "0x3b82b0c7", "Keeps the selected peds stripped while on; off dresses them again.", {
        every = 3,
        cap = 12,
        apply = function(p: string)
            if not IL.is_human(p) then
                return
            end
            if snaps[p] == nil then
                local c = IO.copy(p)
                if c ~= nil then
                    snaps[p] = c
                end
            end
            IO.strip(p)
        end,
        reapply = function(p: string)
            if IL.is_human(p) and not IL.is_dead(p) then
                IO.strip(p)
            end
        end,
        undo = function(p: string)
            local c = snaps[p]
            snaps[p] = nil
            if c ~= nil then
                IO.force(p, c)
            end
        end,
    })
    act(page, "Delete", "0x1524541f", "Deletes it (its map icon goes too). With 'Apply to all', story and mission characters are spared.", function(p: string)
        if IL.spare("peds", p) then
            return
        end
        IL.select("peds", p, false)
        IL.delete(p)
    end)
end

function P.build(Lapi: any)
    L = Lapi
    build_list_page()
    build_options()
    build_outfit_pages()
    build_model_pages()
end

local snap_t = 0

-- Strip (loop) copies of peds that are gone are released (collections are a small pool).
function P.tick(_dt: number)
    local now = IL.now()
    if now - snap_t < 5 then
        return
    end
    snap_t = now
    for p, c in pairs(snaps) do
        if not IL.exists(p) then
            snaps[p] = nil
            IO.release(c)
        end
    end
    for p, _ in pairs(dancing) do
        if not IL.exists(p) then
            dancing[p] = nil
            dancing_n -= 1
        end
    end
end

local function stop_dancing()
    for p, _ in pairs(dancing) do
        if alive(p) then
            IL.keep_task(p, false)
            IL.clear_tasks(p)
        end
    end
    table.clear(dancing)
    dancing_n = 0
end

function P.unload()
    stop_dancing()
    for p, c in pairs(snaps) do
        snaps[p] = nil
        IO.release(c)
    end
end

-- "Disable all mods": dancers stop and the Dance row goes back to Off (the switches are toggles,
-- the core turns them off)
function P.disable_all()
    stop_dancing()
    if R.dance ~= nil then
        R.dance.value = 1
    end
end

return P
