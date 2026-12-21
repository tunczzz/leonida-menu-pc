-- Leonida Menu (PC) - section "self": Consumables Menu (PS5 page 0x63) and its item pages
-- Food (0x66), Drinks (0x67), Medical & armor (0x68), Other (0x6a). v0.7 moved it from the
-- Main Menu to Self Menu; Bodyguard Menu ("Consumables (guards use them)", param 131072) and
-- Spooner Edit entity ("Consumables (it uses them)") open the same page for their peds.
-- Built by self.luau (M.build). Row notes: docs/sections_v07/self.md.
-- No natives at load time or in build (CORE_API.md section 9 rule 2).

local C = require("leonida/sections/self_core")

local M = {}

local L: any = nil
local rows = C.rows

-- PS5 item table (menu image, indexed by the rows' action 60 parameter), names checked
-- against Kerosene data/items.txt.
local FOOD = {
    { "Hors d'Oeuvres", 0x9323DAC4 },
    { "Bam's Buns", 0xEF98FD0E },
    { "Granola Bar", 0x9ACF60DC },
    { "Candybox Milk Chocolate", 0x016F1802 },
    { "Meteorite Bar", 0x306775F6 },
    { "Angel-Os", 0x8C89F165 },
    { "Muesli", 0x36E74621 },
    { "Bocadillos Chips", 0x590FF684 },
    { "Flaming O's Chili Chips", 0xC2AF49A0 },
    { "Maize Balls", 0xF3B3957B },
    { "Phat Chips", 0x1BFBEE46 },
    { "Quads Chips", 0xE4679774 },
    { "Belial Hot Sauce (inventory)", 0xA73AAF14, inv_only = true },
    { "Glazed Donut", 0xB8399391 },
    { "Empanada", 0x835296DD },
    { "Fuel Tank Protein Bar", 0x2BEDA44A },
    { "Throb Protein Bar", 0xFB46C2FD },
    { "Apple", 0xF7680B7A },
    { "Hot Dog", 0x342C6FB4 },
    { "Mac and Cheese", 0x5CFD3336 },
    { "Cheese Pasta", 0x084E4017 },
    { "Sandwich", 0xB34B51F9 },
}

local DRINKS = {
    { "Barracho Beer", 0x9A004546 },
    { "Dreich Pilsner", 0xA3E67035 },
    { "Lavazas Beer", 0xA8B4C17A },
    { "Logger Beer", 0x1B00D542 },
    { "Patriot Beer", 0x367DE062 },
    { "Pindayho Beer", 0x644970A6 },
    { "Pisswasser Pilsner", 0xF6267653 },
    { "Stronzo Beer", 0xBD76596E },
    { "Pisswasser Can", 0x6CE9804C },
    { "Pisswasser 6-Pack", 0xA97B9828 },
    { "Patriot 6-Pack", 0x0C6E5DB4 },
    { "Logger 6-Pack", 0xAEF4A2D2 },
    { "Barracho 6-Pack", 0xE7DB948F },
    { "Lavazas 6-Pack", 0x1B91FBFB },
    { "Pindayho 6-Pack", 0x5377EBC6 },
    { "Protein Shake", 0x559C7B9F },
    { "Champagne", 0x507F402D },
    { "La Nuit Etoilee Champagne", 0xDD0AC33A },
    { "Coffee (Mug)", 0xEB2F2D22 },
    { "Coffee (Low)", 0x08C43C79 },
    { "Coffee (Low 2)", 0xF6F998E4 },
    { "Coffee (Mid)", 0x422829A1 },
    { "Coffee (High)", 0x980A7E5E },
    { "Coffee Grounds", 0xD36B5C2B },
    { "Sprunk Fuel Soda", 0xF1141769 },
    { "Smoothie", 0x258B0101 },
    { "Blitz Berry Smoothie", 0x24E8FFC5 },
    { "Blitz Green Smoothie", 0xB6332257 },
    { "Soda Bottle", 0xC16EC68A },
    { "eCola Soda", 0x74D97430 },
    { "Sprunk Soda", 0x3F9C09B6 },
    { "Mr Enigma Soda", 0x140FB29A },
    { "Fizzazz Soda", 0xAA685F49 },
    { "CBD Soda", 0x40E3C482 },
    { "Raine Water", 0x69BC5388 },
    { "Macbeth Whiskey", 0x2A91A3B2 },
    { "Red: Crimson Harlot", 0x2E232A99 },
}

local MEDICAL = {
    { "First Aid Kit", 0xD2801C3F },
    { "Trauma Kit", 0x5D2BDB2E },
    { "Adrenaline", 0x11B52F05 },
    { "Zombix", 0x2D06662E },
    { "Energy Bar", 0x71368DCF },
    { "Vitality Manifestick", 0x06210773 },
    { "Pure Manifestick", 0x38586BE1 },
    { "Body Armor", 0xA4D3299C, armour = true },
}

local OTHER = {
    { "Ammo Pack", 0xBFD0C5C4, ammo = true },
    { "Explosives Pack", 0x083E46A4 },
    { "Cigarettes", 0x3C9C3511 },
    { "Macizo Cigar", 0x2C9435B6 },
    { "Driip Vape", 0xDBECA8C0 },
    { "Joint", 0xA1DE5A95 },
    { "Coke Baggie", 0x86C4F67D },
    { "Pet Snacks x10 (inventory)", 0x98C9086D, inv_only = true },
    { "Veterinary Pills", 0xA6D437AF },
}

local GUARDS_PARAM = 131072 -- Bodyguard Menu row param (PS5)

-- Who gets the items: "me", "guards" or "spooner", from how the page was opened.
local target = "me"
-- The ped Edit entity passed in its param ({ ped = handle, from = "spooner" }), if any.
local target_ped: string? = nil

local function inventory_id(ped: string): number?
    local ok, id = pcall(vise.native.call, "INVENTORY::_INVENTORY_GET_INVENTORY_ID_FROM_PED", "h->i32", ped)
    if ok and type(id) == "number" and id ~= -1 then
        return id
    end
    return nil
end

-- The game's own quantity of an item (Kerosene src/items.cpp quantity()).
local function quantity(inv: number?, item: number): number
    if inv == nil then
        return -1
    end
    local ok, q = pcall(vise.native.call, "INVENTORY::_INVENTORY_GET_ITEM_QUANTITY_WITH_ITEMID", "i32,u32,b->u64", inv, item, false)
    if not ok then
        return -1
    end
    -- a "none" result can come back as 0xFFFF... (-1), which must read as 0
    local n = tonumber(q)
    if n == nil or n < 0 or n >= 2147483648 then
        return 0
    end
    return n
end

local function target_peds(): ({ string }, string)
    if target == "guards" then
        local pick = C.find_row("bodyguards", "Guard to use them (0 = all)", "slider")
        local n = if pick ~= nil then math.floor(pick.value or 0) else 0
        local who = if n > 0 then "guard " .. n else "your guards"
        -- the Bodyguard Menu's own pick first (L.shared.guards.supply_targets: the guard
        -- chosen by "Guard to use them", all when 0)
        local sg = if type(L.shared) == "table" then L.shared.guards else nil
        if type(sg) == "table" and type(sg.supply_targets) == "function" then
            local ok, g = pcall(sg.supply_targets)
            if ok and type(g) == "table" then
                return g, who
            end
        end
        local list = {}
        local fun = L.fun
        if type(fun) == "table" and type(fun.bodyguards) == "function" then
            local ok, g = pcall(fun.bodyguards)
            if ok and type(g) == "table" then
                list = g
            end
        end
        if n > 0 then
            return if list[n] ~= nil then { list[n] } else {}, who
        end
        return list, who
    elseif target == "spooner" then
        if target_ped ~= nil and L.exists(target_ped) then
            return { target_ped }, "the Spooner ped"
        end
        local fun = L.fun
        if type(fun) == "table" and type(fun.spooner_selected) == "function" then
            local ok, h = pcall(fun.spooner_selected)
            if ok and type(h) == "string" and L.exists(h) then
                return { h }, "the Spooner ped"
            end
        end
        return {}, "the Spooner ped"
    end
    local ped = L.ped()
    return if ped ~= nil then { ped } else {}, "you"
end

local function give_one(ped: string, hash: number, amount: number): boolean
    local okg, r = pcall(vise.native.call, "VISE::_GIVE_ITEM_TO_PED", "h,u32,i32,i32->i32", ped, hash, amount, 3)
    return okg and r == 1
end

-- Job worker.
local function give_consumable(item: any)
    local name, hash = item[1], item[2]
    local peds, who = target_peds()
    if #peds == 0 then
        C.notice(if who == "you" then "Not possible right now" else "Nobody to give it to (" .. who .. ")")
        return
    end
    if item.armour then
        -- PS5 too: "cons armour: refill only"
        local n = 0
        for _, p in ipairs(peds) do
            if C.refill_armour(p) then
                n += 1
            end
        end
        if n > 0 then
            L.notify("Body Armor: armour refilled" .. (if who == "you" then "" else " (" .. who .. ")"))
        else
            L.notify("Body Armor: no armour to refill (wear a vest first)")
        end
        return
    end
    local amount = C.clamp(math.floor(C.val(rows.amount, 1)), 1, 10)
    if C.val(rows.spawn_to, 1) == 2 and not item.inv_only then
        L.menu_notice("Ground: not on PC, sent to the inventory", 3)
    end
    if who ~= "you" then
        local n = 0
        for _, p in ipairs(peds) do
            if give_one(p, hash, amount) then
                n += 1
            end
            if item.ammo then
                pcall(vise.native.call, "WEAPON::_REFILL_AMMO_IN_CURRENT_PED_WEAPON", "h->b", p)
            end
        end
        L.notify(string.format("%s x%d: given to %s (%d)", name, amount, who, n))
        return
    end
    local ped = peds[1]
    local inv = inventory_id(ped)
    local had = quantity(inv, hash)
    local okg = give_one(ped, hash, amount)
    L.log(string.format("cons give %x x%d: registry %d", hash, amount, if okg then 1 else 0))
    local landed = false
    local now_q = had
    if okg then
        for _ = 1, 15 do
            L.wait(100)
            now_q = quantity(inv, hash)
            if had >= 0 and now_q > had then
                landed = true
                break
            end
        end
    end
    if item.ammo then
        local okr, n = pcall(vise.native.call, "WEAPON::_REFILL_AMMO_IN_CURRENT_PED_WEAPON", "h->b", ped)
        L.log(string.format("cons refill %x: %d weapons", hash, if okr and n == true then 1 else 0))
        if not landed then
            L.notify("Ammo Pack: ammo refilled")
            return
        end
    end
    if landed then
        L.notify(string.format("%s x%d: in your inventory (%d)", name, amount, now_q))
    elseif okg then
        -- Checked 2026-12-21 on 1.0.2.1: VISE::_GIVE_ITEM_TO_PED is the game's give-weapon task. For food,
        -- drinks and other non-weapon items the game accepts the request, and the inventory count (read
        -- with every fit mode and inventory id) stays 0. No documented native adds one (issue #4).
        L.notify(name .. ": not possible on PC yet (the game does not add it to the inventory)")
    else
        L.notify("The game refused it")
    end
end

local function pick_target(param: any)
    target = "me"
    target_ped = nil
    if param == GUARDS_PARAM then
        target = "guards"
        return
    end
    if type(param) == "table" and type(param.ped) == "string" and param.from == "spooner" then
        target = "spooner"
        target_ped = param.ped
        return
    end
    local stack = if type(L.state) == "table" then L.state.stack else nil
    if type(stack) == "table" then
        local top = stack[#stack]
        local below = stack[#stack - 1]
        if top ~= nil and top.page == "consumables" and below ~= nil then
            if below.page == "bodyguards" then
                target = "guards"
            elseif below.page == "spooner_edit" then
                target = "spooner"
            end
        end
    end
end

function M.build(Lapi: any)
    L = Lapi
    local page = L.page("consumables", "Consumables Menu", {
        on_open = function(_page, param)
            pick_target(param)
        end,
    })

    rows.amount = page:slider({
        label = "Amount",
        min = 1,
        max = 10,
        step = 1,
        default = 1,
        help = "How many of the item a press gives.",
    })
    rows.spawn_to = page:list({
        label = "Spawn to",
        items = { "Inventory", "Ground" },
        default = 1,
        help = "Inventory: the item is added to the inventory. Ground drops the item prop on PS5; on PC it goes to the inventory too.",
    })
    rows.hand = page:list({
        label = "Hand",
        items = { "Game picks", "Right", "Left" },
        default = 1,
        help = "Which hand plays the use animation. On PC the game always picks the hand.",
    })
    page:submenu("Food", "cons_food")
    page:submenu("Drinks", "cons_drinks")
    page:submenu("Medical & armor", "cons_medical")
    page:submenu("Other", "cons_other")

    local function item_page(id: string, title: string, list: { any })
        local p = L.page(id, title)
        for _, item in ipairs(list) do
            p:action({
                label = item[1],
                help = function(_row)
                    local to = if target == "guards" then "your guards" elseif target == "spooner" then "the Spooner ped" else "your inventory"
                    if item.armour then
                        return "Refills the body armour (as on PS5) of " .. (if target == "me" then "you" else to) .. "."
                    elseif item.inv_only then
                        return "Goes to the inventory only (" .. to .. ")."
                    end
                    return "Tries to give 'Amount' of it to " .. to .. ". On PC the game does not add food, drinks or items to the inventory yet (known issue); ammo and armour work."
                end,
                on_select = function(_row)
                    give_consumable(item)
                end,
            })
        end
    end
    item_page("cons_food", "Food", FOOD)
    item_page("cons_drinks", "Drinks", DRINKS)
    item_page("cons_medical", "Medical & armor", MEDICAL)
    item_page("cons_other", "Other", OTHER)
end

function M.tick(_dt: number)
    -- the target follows the page stack: back on the Self Menu path it is you again
    if target ~= "me" and L.is_open() and C.every("cons.target", 0.5) then
        local stack = if type(L.state) == "table" then L.state.stack else nil
        if type(stack) == "table" then
            local found = false
            for _, f in ipairs(stack) do
                if f.page == "consumables" then
                    found = true
                end
            end
            if not found then
                target = "me"
                target_ped = nil
            end
        end
    end
end

return M
