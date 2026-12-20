-- Leonida Menu (PC) - section "weapon" (v0.7 tree: docs/v07/spec_v07.json)
--
-- Pages: Weapon Menu (weapon), Give weapon (weap_give), Weapon class list (weap_class), All weapons &
-- variants (weap_all_variants), Weapon Editor (held gun) (weap_editor), Inventory (weap_inventory),
-- Aimbot (weap_aimbot), Bullets (weap_bullets), Fun guns (weap_fun_guns), and Gun modes and aim
-- (weap_gun_modes, built by weapon_modes.luau). All weapons & variants loads its list from
-- weapon_variants.luau the first time it opens. Row by row status: docs/sections_v07/weapon.md.
--
-- For other sections: Weapon Editor opened with param 131072 (0x20000, Bodyguard Menu > "Weapon Editor
-- (guards' guns)") edits the bodyguards' guns; with param { ped = handle } (or "spooner": the selected
-- Spooner ped) it edits that ped's gun (Object Spooner > Edit entity > "Weapon Editor (its gun)").
-- Weapon class list takes the class name as param ("Pistols" ... "Equipment", "hidden").
--
-- Rules kept here (docs/CORE_API.md):
--   * no natives in init or at module level; every native is written literally inside pcall;
--   * natives only on the script tick (toggle / page / section callbacks, jobs, timers);
--   * waits only inside jobs (action rows, input rows, L.run) and every wait loop has a limit;
--   * nothing here saves the game or writes save data.
--
-- Sources for the native calls (proven on PC 1.0.2.1):
--   VISE (letilav0/VISE, MIT): scripts/examples/vise_trainer.luau (infinite ammo / clip),
--     scripts/examples/chaos_guns.luau (camera ray, ADD_EXPLOSION, teleport), the cookbook
--     (VISE::_GIVE_ITEM_TO_PED, VISE::_CREATE_PED / _CREATE_VEHICLE, _GET_CURRENT_PED_WEAPON_GUID),
--     docs/natives-verified-1.0.2.1.md (GET_MAX_AMMO, SET_PED_AMMO_BY_TYPE, SET_CURRENT_PED_WEAPON,
--     HAS_PED_GOT_WEAPON, _REMOVE_WEAPON_FROM_PED_BY_GUID), docs/re-deep/inventory-weapons-combat
--     (_SET_DAMAGE_MODIFIER_FOR_DAMAGE_TYPE one-hit kill, _REMOVE_ALL_PED_WEAPONS_OF_CATEGORY),
--     docs/re-deep/cam-hud-streaming (_CAM_SET_GAMEPLAY_HEADING_AND_PITCH, radians),
--     scripts/lib/npc_director.luau (GET_CLOSEST_PED), scripts/lib/ui_kit_game.luau (control hashes).
--   Kerosene (ACDevkit/Kerosene, MIT): src/weapons.cpp (fill ammo, camera-ray shape test, impact
--     effects, one-hit SET_ENTITY_HEALTH), src/aimassist.cpp (silent shot through the target with
--     SHOOT_SINGLE_BULLET_BETWEEN_COORDS, head/chest offsets, cone pick), src/game.cpp (the game's
--     nearby-ped list read through its managed array), src/engine_vicehook.cpp (APPLY_FORCE push).
--   The weapon list (names, hashes, classes, the 0x20 "hidden" flag) is the PS5 menu's own table
--   (menu-image.elf, 111 rows of 28 bytes at vaddr 0x88a80); hashes are the game's weaponspec keys.

local PADX = require("leonida/pad") -- controller reads with the helper fallback
local Modes = require("leonida/sections/weapon_modes")

local S = {}

local L: any = nil

local R: { [string]: any } = {} -- the rows (filled in init)

-- Constants live in one table: Luau allows at most 200 locals in a function, the main chunk included.
local K = {}

----------------------------------------------------------------------------- constants

K.UNARMED = 0x5595784F -- Kerosene weapons.cpp kUnarmed
K.CTRL_ATTACK = 0x07CE1E61 -- scripts/lib/ui_kit_game.luau BLOCK: attack
K.CTRL_AIM = 0xF84FA74F -- scripts/lib/ui_kit_game.luau BLOCK: aim
K.REMOVE_REASON = 0x8F86DE4F -- the game's own weapon remove reason (Kerosene research/weapons/NOTES.md)
K.FIT_KEEP = 0 -- VISE::_GIVE_ITEM_TO_PED fit: equip only if that carry place has room
K.FIT_SWAP_REMOVE = 2 -- swap, the replaced weapon is removed (not dropped)
K.FIT_STORE = 3 -- store without equipping
K.GROUP_MELEE = 0xD49321D4
K.GROUP_THROWN = 0x5C4C5883

K.HEAD_UP, K.BODY_UP = 0.62, 0.22 -- Kerosene aimassist.cpp kHeadUp / kChestUp
K.AIMBOT_CONE = math.rad(14) -- Aim FOV "Default"
K.SILENT_CONE = math.rad(22)
K.AIM_FOV = { 0, 5, 10, 15, 20, 30, 45, 60, 90 } -- Aimbot > Aim FOV (from crosshair), degrees (1 = Default)
K.ZERO_H = string.rep("\0", 16)

-- Weapon table of the PS5 menu: hash | second hash (0 = none) | class | flags | name.
-- class: 0 Pistols, 1 Revolvers, 2 SMGs, 3 Shotguns, 4 Assault Rifles, 5 Tactical Rifles,
-- 6 Sniper Rifles, 7 Machine Guns, 8 Launchers, 9 Explosives, 10 Special, 11 Melee, 12 Sports,
-- 13 Equipment. flags bit 0x20: hidden from the shops (listed again under Hidden weapons).
local WEAPON_DATA = [[
63701876|63701876|0|8|Duke 1922
29EB8AE0|29EB8AE0|0|8|Fairview Kalinga .50
B46F4EFE|B46F4EFE|0|40|Girardi ES18
362C337E|362C337E|0|8|Girardi ES9
5875B5DC|5875B5DC|0|8|Klose K17
58A6DAA2|58A6DAA2|0|40|Klose K17 MCD
9FCAD864|9FCAD864|0|8|Schlamm DRX
A0F6D6A7|A0F6D6A7|0|8|Scorpio Nipper .38
63900E61|63900E61|1|8|Duke Mustang .357
B0942FB7|B0942FB7|1|8|Hawk & Little .38
796A1F2A|796A1F2A|1|8|Hawk & Little Morgan
A96D4140|A96D4140|1|8|Scorpio Akulus
40C2BFB8|40C2BFB8|1|8|Wortham WCR1
78F78BAD|78F78BAD|2|8|AdB PD-90
5EA6E528|5EA6E528|2|8|BZI Vatra
3B209582|3B209582|2|8|Deever Tech DSG
42A2194A|42A2194A|2|8|Schlamm DW-9
9B877501|9B877501|2|8|Vom Feuer VF5
EDDA1BF8|EDDA1BF8|2|40|Vom Feuer VF5C
241C85A2|241C85A2|2|8|Wortham W-10
817F229B|817F229B|2|8|Zhang Wu Type 9
73C0E6BD|73C0E6BD|3|40|Fortune & Son Gorse 425
F238661C|F238661C|3|8|Fortune & Son Moreland 850
2E40179C|2E40179C|3|8|Girardi AZ1200
A4C51AAE|A4C51AAE|3|8|Girardi Super400
218CBD7D|218CBD7D|3|40|Girardi Verro
8A47693C|8A47693C|3|8|Goodwin Comshot 12
62315124|62315124|3|8|Kozlov KVGA-12
6EE185AC|6EE185AC|3|8|Mason & Keen Longshot
DD26FA33|DD26FA33|3|40|Mason & Keen Shortstraw
3A7F4DE1|3A7F4DE1|3|8|Shrewsbury Drifter
F6A49C8C|F6A49C8C|3|40|Shrewsbury Hobo
D20C3144|D20C3144|4|8|AdB FRA
298D4E30|298D4E30|4|8|Duke 556
1CDD313E|1CDD313E|4|8|Hillinger Heathen
01B42DD9|01B42DD9|4|40|Kozlov Hind
5DD5E66D|5DD5E66D|4|8|Kozlov KZ-59
B371B958|B371B958|4|8|Vom Feuer VF-G1
E685E32F|E685E32F|5|8|Hawk & Little Mediator
ACBF3E81|ACBF3E81|5|8|Hillinger M306
CF339C0D|CF339C0D|5|40|Hillinger M306 TMR
77080F3E|77080F3E|5|8|Wortham W-14
5694B416|5694B416|5|8|Wortham W-22
F6F083A9|F6F083A9|6|8|Fairview FF-50
2F824957|2F824957|6|8|Fairview FF-SR
13A8DC79|13A8DC79|6|8|Fortune & Son Laird 350
3DB03763|3DB03763|6|8|Shrewsbury SM-69
C4E9D4ED|C4E9D4ED|6|40|Shrewsbury SMS-01
D1882243|D1882243|7|8|AdB M350
F2FB85F4|F2FB85F4|7|8|Goodwin LMG 6
9C7767FE|9C7767FE|8|12|Arras Bullhead
7115D13A|7115D13A|8|12|Deever Tech GLR40
1FEF3CBD|1FEF3CBD|8|12|Hauners H-AT
5DDF8E20|00000000|8|44|Hauners H-AT Homing
9A605B86|9A605B86|8|12|Hillinger Boomer
82ACE2D4|82ACE2D4|9|10|Flash Grenade
C24E18BF|C24E18BF|9|10|Frag Grenade
517AB3F0|517AB3F0|9|10|Molotov
25EAE03C|25EAE03C|9|10|Sticky Bomb
A13BCF8E|00000000|10|40|Arcade Assault Rifle
7F0243FE|00000000|10|40|Arcade Pistol
E33BF980|00000000|10|40|Arcade Shotgun (?)
CECD88AB|CECD88AB|10|8|Arras Flasher
F591E1D5|F591E1D5|10|8|Coil Shocker
A856495A|A856495A|11|33|Aluminum Bat
29E48687|29E48687|11|1|Baseball Bat
304358ED|304358ED|11|1|Baton
E9578D10|E9578D10|11|1|Brass Knuckles
8D6185FC|8D6185FC|11|33|Bushcraft Knife
98E79C22|98E79C22|11|33|Chef's Knife
F59F9D17|F59F9D17|11|1|Claw Hammer
D5B28DE0|D5B28DE0|11|1|Cleaver
92B24A47|92B24A47|11|1|Club Hammer
4969611C|4969611C|11|33|Combat Knife
D39BACD9|D39BACD9|11|1|Crowbar
EC26DA4A|EC26DA4A|11|33|Diving Knife
BB98E9A9|BB98E9A9|11|1|EDC Knife
1F1A340C|1F1A340C|11|33|Fillet Knife
6B992EEE|6B992EEE|11|1|Hunting Knife
ED6E6008|ED6E6008|11|1|Machete
72E7B75C|72E7B75C|11|1|Mallet
2EDAFB4B|2EDAFB4B|11|1|Pipe
DC972F17|DC972F17|11|1|Pipe Wrench
25DCBACC|25DCBACC|11|1|Pool Cue
FB1F3128|FB1F3128|11|1|Shovel
027DF103|027DF103|11|1|Sledgehammer
44B3E022|44B3E022|11|1|Spade
A17B7528|A17B7528|11|33|Survival Knife
3DEF9F33|3DEF9F33|11|1|Switchblade
C64CC482|C64CC482|11|1|Torque Wrench
8A545EC9|8A545EC9|11|33|Vegetable Knife
6531E559|6531E559|11|1|Wrench
665A20B5|665A20B5|12|16|Basketball
0208AC5F|6B44EFE1|12|17|Driver
B77A8708|B77A8708|12|48|Easter Egg
300AEA9F|300AEA9F|12|16|Football
2B14D923|C85C8AB8|12|49|Iron
9BFBEA47|9BFBEA47|12|48|Mini Football
74FBF8D2|5B5C4885|12|49|Mini Putter
1D1EABBB|2874E26D|12|49|Putter
7B806ACE|7B806ACE|12|17|Tennis Racket
C35C9BF1|C35C9BF1|12|16|Volleyball
6D3C24F6|83B39584|12|49|Wedge
48281305|48281305|12|16|Wheee Disc
9B1C613C|9B1C613C|13|16|Binoculars
A6023444|A6023444|13|16|Camera
CCCA787D|CCCA787D|13|16|Fishing Rod
EBA4BBDE|EBA4BBDE|13|16|Flashlight
A2FB1CAE|A2FB1CAE|13|24|Gas Can
A120AF7B|00000000|13|48|High-Tech Binoculars
D17E2826|D17E2826|13|16|Metal Detector
]]

-- Weapons the game has that the PS5 table does not list (VISE vise-menu weapon_catalog.hpp and
-- Kerosene weapons_catalog.inc "Hidden & Unused"); shown under Hidden weapons when the game accepts them.
local HIDDEN_EXTRA = [[
3BB4EDF6|Claw Hammer (01A)
573FE73A|Claw Hammer (03A)
2ADA4BA0|Pipe Wrench (01B)
57DF654F|Shovel (02A, Variant 1)
CD41EFD4|Shovel (02A, Variant 2)
535741A4|Wrench (04B)
7834603F|Unnamed Throwable
117C38E9|Unarmed Variant 1
36570765|Unarmed Variant 2
49D27B05|Unarmed Variant 3
51F46B13|Unarmed Variant 4
7CE5574E|Unarmed Variant 5
AA9A07A0|Unarmed Variant 6
CA18897A|Unarmed Variant 7
D09C7B82|Unarmed Variant 8
E55C5763|Unarmed Variant 9
E7A06CE9|Unarmed Variant 10
ED1CDFF9|Unarmed Variant 11
F0C8AEDA|Unarmed Variant 12
]]

-- Give weapon page, in Leonida's order: label (also the page param, as v0.7), class id (see above).
local CLASSES = {
    { "Pistols", 0 },
    { "Revolvers", 1 },
    { "Submachine Guns", 2 },
    { "Shotguns", 3 },
    { "Assault Rifles", 4 },
    { "Tactical Rifles", 5 },
    { "Sniper Rifles", 6 },
    { "Machine Guns", 7 },
    { "Launchers", 8 },
    { "Explosives", 9 },
    { "Melee", 11 },
    { "Special", 10 },
    { "Sports", 12 },
    { "Equipment", 13 },
}

-- Bullets > Explosive bullets: list label -> GTA VI 1.0.2.1 eExplosionTag (VISE explosion_catalog.hpp),
-- optional scale factor. The first 29 are the v0.5b list; the 30 new v0.7 names are put on the nearest tag
-- the PC catalogue has (the PS5 index -> tag table is in code, not read): see docs/sections_v07/weapon.md.
local EXPLOSIONS = {
    { "Off", -1 },
    { "Grenade", 0 },
    { "Sticky bomb", 1 },
    { "Molotov", 2 },
    { "Big fire", 3 }, -- EXP_TAG_MOLOTOV_VOLATILE
    { "Hi-octane", 4 },
    { "Car", 5 },
    { "Plane", 6 },
    { "Petrol pump", 7 },
    { "Train", 17 },
    { "Tanker", 39 },
    { "Truck", 45 },
    { "Helicopter", 56 },
    { "Boat", 11 },
    { "Rocket", 38 },
    { "Torpedo", 22 },
    { "Dynamite", 25 },
    { "Dynamite stack", 26 },
    { "Lightning", 33 },
    { "Firework", 21 },
    { "Gas canister", 15 },
    { "Lantern", 24 },
    { "Smoke", 13 },
    { "Tear gas", 14 }, -- EXP_TAG_BZGAS
    { "Steam", 8 }, -- EXP_TAG_DIR_STEAM
    { "Flame jet", 9 },
    { "Water jet", 10 }, -- EXP_TAG_DIR_WATER_HYDRANT
    { "Extinguisher", 16 },
    { "Bird crap", 20 },
    { "Flashbang", 53 },
    { "Proximity mine", 54 },
    { "Tannerite", 29 }, -- EXP_TAG_PLACED_DYNAMITE
    { "Barrel", 55 }, -- EXP_TAG_GAS_BARREL
    { "Mega blast", 6, 3.0 }, -- the plane blast, three times the size
    { "Large canister", 43 },
    { "Canister", 42 },
    { "Fuel", 44 }, -- EXP_TAG_PETROL_CAN
    { "Dynamite (volatile)", 27 },
    { "Dynamite arrow", 31 },
    { "Breach charge", 58 },
    { "Small breach", 58, 0.5 },
    { "Motorbike", 35 },
    { "Electric car", 61 },
    { "Small boat", 11, 0.6 },
    { "Big boat", 11, 1.6 },
    { "Air tank", 28 },
    { "Air blast", 52 }, -- EXP_TAG_DIR_AIR
    { "Oil container", 41 }, -- EXP_TAG_GAS_CANISTER_SMALL
    { "Inflatable pop", 12, 0.3 }, -- EXP_TAG_BULLET, small
    { "Flame burst", 18 }, -- EXP_TAG_DIR_FLAME_EXPLODE
    { "Phosphorus", 32 },
    { "Flare", 37 },
    { "Rocket trail", 34 }, -- EXP_TAG_TRACKING_ARROW
    { "Foam", 46 },
    { "Powder", 47 },
    { "Water spray", 48 },
    { "Spray paint", 36 }, -- EXP_TAG_DIR_GAS_CANISTER
    { "Hydrant (side)", 63 },
    { "Underwater torpedo", 23 },
}
K.EXPLOSION_SIZE = { 1, 2, 3, 5 } -- Bullets > Explosion size x1 / x2 / x3 / x5

-- Bullets > Bullet type: Off, Rocket, Grenade, Flare, Stun, Spear -> the weapon whose projectile is fired.
local BULLET_TYPES = {
    { "Off", 0 },
    { "Rocket", 0x1FEF3CBD }, -- Hauners H-AT
    { "Grenade", 0x7115D13A }, -- Deever Tech GLR40
    { "Flare", 0xCECD88AB }, -- Arras Flasher
    { "Stun", 0xF591E1D5 }, -- Coil Shocker
    { "Spear", 0x9C7767FE }, -- Arras Bullhead (no spear gun in the PC list)
}

K.EXP_AIR_JET = 52 -- EXP_TAG_DIR_AIR (Silent aim > Knock down)

-- Fun guns > Shoot peds: label -> ped model (VISE vise-menu ped_catalog_data.hpp, from Kerosene peds.txt).
local SHOOT_PEDS = {
    { "Off", "" },
    { "Person", "a_m_m_aa_corporate_formal_mixed_high_00" },
    { "Dog", "crm_dog_boxer_m_00" },
    { "Cat", "crm_cat_shorthairamerican_m_00" },
    { "Pig", "crm_pig_yorkshireamerican_m_00" },
    { "Chicken", "crb_chicken_leghorn_f_00" },
    { "Alligator", "crr_alligator_american_m_00" }, -- in v0.7's own character list (docs/v07/data)
    { "Flamingo", "crb_flamingo_american_m_00" },
    { "Pelican", "crb_pelican_whiteamerican_m_00" },
    { "Deer", "crm_deer_agh_m_00" },
}

-- Fun guns > Shoot vehicles: binary-verified spawnable models (VISE vise-menu vehicle_catalog.hpp).
local SHOOT_VEHICLES = { "akane", "picador", "moocher", "stanierg2", "kamacho", "rancher", "riata", "bison" }

K.MAX_SHOT_VEHICLES = 6
K.MAX_SHOT_PEDS = 8
K.MOVED_KEY = "weapMoved" -- L.store_set: weapons the menu took out of storage (Put moved weapons back)
K.GIVEN_KEY = "weapGiven" -- L.store_set: weapons the menu gave that the character did not own (Reset owned weapons)
K.LOADOUT_KEY = "weapLoadout" -- L.store_set: Inventory > Save loadout ({ m = ped model, w = { hashes } })

----------------------------------------------------------------------------- data

type Weapon = { h: number, alt: number, cls: number, flag: number, name: string, extra: boolean }

local WEAPONS: { Weapon } = {} -- the PS5 table, in its order
local EXTRAS: { Weapon } = {} -- hidden extras
local BY_HASH: { [number]: Weapon } = {}

local function parse_data()
    table.clear(WEAPONS)
    table.clear(EXTRAS)
    table.clear(BY_HASH)
    for _, line in ipairs(string.split(WEAPON_DATA, "\n")) do
        local h, alt, cls, flag, name = string.match(line, "^(%x+)|(%x+)|(%d+)|(%d+)|(.+)$")
        if h ~= nil then
            local w: Weapon = {
                h = tonumber(h, 16) :: number,
                alt = tonumber(alt, 16) :: number,
                cls = tonumber(cls) :: number,
                flag = tonumber(flag) :: number,
                name = name :: string,
                extra = false,
            }
            table.insert(WEAPONS, w)
            BY_HASH[w.h] = w
        end
    end
    for _, line in ipairs(string.split(HIDDEN_EXTRA, "\n")) do
        local h, name = string.match(line, "^(%x+)|(.+)$")
        if h ~= nil then
            local w: Weapon = { h = tonumber(h, 16) :: number, alt = 0, cls = -1, flag = 32, name = name :: string, extra = true }
            table.insert(EXTRAS, w)
            BY_HASH[w.h] = w
        end
    end
end

----------------------------------------------------------------------------- small helpers

local function hex(n: any): string
    local v = tonumber(n) or 0
    if v < 0 then
        v += 4294967296
    end
    v = math.floor(v) % 4294967296
    return string.format("%04X%04X", math.floor(v / 65536), v % 65536)
end

local function handle_id(h: any): string
    if type(h) ~= "string" or #h < 4 then
        return "0"
    end
    return string.format("%02X%02X%02X%02X", string.byte(h, 4), string.byte(h, 3), string.byte(h, 2), string.byte(h, 1))
end

local function tr(s: string): string
    if L ~= nil and type(L.tr) == "function" then
        return L.tr(s)
    end
    return s
end

-- A row icon glyph for a v0.7 icon hash (rows also carry opts.icon_hash, a number as in the vehicle and
-- fun sections). Shown once the core maps the Leonida icon hashes to glyphs; nil until then. Tries the same
-- hook names as fun_guards.luau (L.icon_glyph takes "0x..", the others the number).
local function icon(h: number): string?
    if L == nil then
        return nil
    end
    for _, hook in ipairs({ "icon_glyph", "icon_for", "icon" }) do
        local fn = L[hook]
        if type(fn) == "function" then
            local ok, g = pcall(fn, if hook == "icon_glyph" then string.format("0x%x", h) else h)
            if ok and type(g) == "string" and g ~= "" then
                return g
            end
        end
    end
    return nil
end

local function weapon_name(h: number): string
    local w = BY_HASH[h]
    if w ~= nil then
        return w.name
    end
    if h == K.UNARMED or h == 0 then
        return "Unarmed"
    end
    return "0x" .. hex(h)
end

-- 64-bit model hashes as 16 upper-case hex digits (as scripts/lib/npc_director.luau compares them).
local function norm64(v: any): string?
    if type(v) ~= "string" then
        return nil
    end
    local d = string.match(v, "^0[xX](%x+)$")
    if d == nil or #d > 16 then
        return nil
    end
    return string.rep("0", 16 - #d) .. string.upper(d)
end

local function dist3(ax: number, ay: number, az: number, bx: number, by: number, bz: number): number
    local dx, dy, dz = ax - bx, ay - by, az - bz
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function input_down(pad_button: string, vk: number): boolean
    local ok, d = pcall(PADX.is_down, pad_button)
    if ok and d == true then
        return true
    end
    -- vise.input.is_down only answers while the game window is in front (is_key_down does not),
    -- so a click in another window never fires or turns the camera in game.
    local ok2, k = pcall(vise.input.is_down, vk)
    return ok2 and k == true
end

-- R2 / left mouse button, raw (works while the game's attack control is switched off).
local function r2_held(): boolean
    return input_down("RT", 0x01)
end

-- On foot (not in or getting into a vehicle): R2 / L2 are the accelerator / brake in a vehicle.
local function on_foot(ped: string): boolean
    local ok, r = pcall(vise.native.call, "PED::IS_PED_ON_FOOT", "h->b", ped)
    return ok and r == true
end

-- The game's own attack control (false in the pause menu, cutscenes, the phone and vehicles).
local function attack_pressed(): boolean
    local ok, r = pcall(vise.native.call, "PAD::IS_CONTROL_PRESSED", "i32,u32->b", 0, K.CTRL_ATTACK)
    return ok and r == true
end

local function log_every(state: any, key: string, seconds: number, text: string)
    local now = L.time()
    local nxt = state[key]
    if nxt == nil or now >= nxt then
        state[key] = now + seconds
        L.log(text)
    end
end

----------------------------------------------------------------------------- weapon natives

local valid_cache: { [number]: boolean } = {}
local group_cache: { [number]: number } = {}
local kind_cache: { [number]: string } = {}

local function weapon_valid(h: number): boolean
    local c = valid_cache[h]
    if c ~= nil then
        return c
    end
    local ok, r = pcall(vise.native.call, "WEAPON::IS_WEAPON_VALID", "u32->b", h)
    if not ok then
        return false
    end
    valid_cache[h] = r == true
    return r == true
end

-- The hash to give for a table row: its first hash, else its second (both are weaponspec keys).
local function give_hash(w: Weapon): number?
    if weapon_valid(w.h) then
        return w.h
    end
    if w.alt ~= 0 and w.alt ~= w.h and weapon_valid(w.alt) then
        return w.alt
    end
    return nil
end

local function weapon_group(h: number): number
    local c = group_cache[h]
    if c ~= nil then
        return c
    end
    local ok, g = pcall(vise.native.call, "WEAPON::GET_WEAPONTYPE_GROUP", "u32->u32", h)
    local v = if ok and type(g) == "number" then g else 0
    group_cache[h] = v
    return v
end

-- Carry place of a weapon: "long", "hand", "melee", "thrown" or "other" (Kerosene weapons.cpp kinds).
local function weapon_kind(h: number): string
    local c = kind_cache[h]
    if c ~= nil then
        return c
    end
    local kind = "other"
    local okl, long = pcall(vise.native.call, "WEAPON::_IS_WEAPON_A_LONGARM", "u32->b", h)
    local oks, short = pcall(vise.native.call, "WEAPON::_IS_WEAPON_A_SHORTARM", "u32->b", h)
    local g = weapon_group(h)
    if g == K.GROUP_MELEE then
        kind = "melee"
    elseif g == K.GROUP_THROWN then
        kind = "thrown"
    elseif okl and long == true then
        kind = "long"
    elseif oks and short == true then
        kind = "hand"
    end
    kind_cache[h] = kind
    return kind
end

local gun_cache: { [number]: boolean } = {}

local function is_gun(h: number): boolean
    if h == 0 or h == K.UNARMED then
        return false
    end
    local c = gun_cache[h]
    if c ~= nil then
        return c
    end
    local ok, r = pcall(vise.native.call, "WEAPON::IS_WEAPON_A_GUN", "u32->b", h)
    local v
    if ok then
        v = r == true
    else
        local g = weapon_group(h)
        v = g ~= K.GROUP_MELEE and g ~= K.GROUP_THROWN
    end
    gun_cache[h] = v
    return v
end

local function is_melee_or_unarmed(h: number): boolean
    if h == 0 or h == K.UNARMED then
        return true
    end
    return weapon_group(h) == K.GROUP_MELEE
end

-- The weapon in the ped's hands: GET_CURRENT_PED_WEAPON(ped, Hash*, 0, false) as VISE Menu (trainer.cpp)
-- and Kerosene (weapons.cpp currentWeapon) read it; GET_SELECTED_PED_WEAPON only as a fallback.
local held_out = buffer.create(16)
local function held_weapon(ped: string): number
    buffer.fill(held_out, 0, 0)
    local ok, got = pcall(vise.native.call, "WEAPON::GET_CURRENT_PED_WEAPON", "h,buf,i32,b->b", ped, held_out, 0, false)
    if ok then
        local w = buffer.readu32(held_out, 0)
        if got == true and w ~= 0 then
            return w
        end
        if got == false then
            return K.UNARMED -- nothing in the hands
        end
    end
    local ok2, w2 = pcall(vise.native.call, "WEAPON::GET_SELECTED_PED_WEAPON", "h->u32", ped)
    if ok2 and type(w2) == "number" then
        return w2
    end
    return 0
end

local function armed(h: number): boolean
    return h ~= 0 and h ~= K.UNARMED
end

local function carrying(ped: string, h: number): boolean
    local ok, r = pcall(vise.native.call, "WEAPON::IS_PED_CARRYING_WEAPON", "h,u32->b", ped, h)
    return ok and r == true
end

local function has_got(ped: string, h: number): boolean
    local ok, r = pcall(vise.native.call, "WEAPON::HAS_PED_GOT_WEAPON", "h,u32,i32,b->b", ped, h, 0, false)
    return ok and r == true
end

local function owned(ped: string, h: number): boolean
    return carrying(ped, h) or has_got(ped, h)
end

local function equip(ped: string, h: number)
    pcall(vise.native.call, "WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", ped, h, true, 0, false, false, 0)
end

local function ammo_type(ped: string, h: number): number
    local ok, a = pcall(vise.native.call, "WEAPON::GET_PED_AMMO_TYPE_FROM_WEAPON", "h,u32->u32", ped, h)
    if ok and type(a) == "number" then
        return a
    end
    return 0
end

-- Full ammo for one weapon, within its own limit (GET_MAX_AMMO), as Kerosene fillAmmo does.
local function fill_ammo(ped: string, h: number): boolean
    local a = ammo_type(ped, h)
    if a == 0 then
        return false
    end
    local out = buffer.create(16)
    local okm, got = pcall(vise.native.call, "WEAPON::GET_MAX_AMMO", "h,buf,u32->b", ped, out, h)
    local mx = 0
    if okm and got == true then
        mx = buffer.readi32(out, 0)
    end
    if mx <= 0 or mx > 99999 then
        mx = 9999
    end
    local ok = pcall(vise.native.call, "WEAPON::SET_PED_AMMO_BY_TYPE", "h,u32,i32,u32->", ped, a, mx, 0)
    return ok
end

local function give_item(ped: string, h: number, fit: number): boolean
    local ok, r = pcall(vise.native.call, "VISE::_GIVE_ITEM_TO_PED", "h,u32,i32,i32->i32", ped, h, 1, fit)
    return ok and r == 1
end

-- Job only: waits (ticks) until pred() is true or `ticks` ran out.
local function wait_until(ticks: number, pred: () -> boolean): boolean
    for _ = 1, ticks do
        if pred() then
            return true
        end
        L.wait(0)
    end
    return pred()
end

-- Job only: takes the carried copy of a weapon off the body (in hand first, then by its inventory GUID).
local function remove_carried(ped: string, h: number): boolean
    if not carrying(ped, h) then
        return true
    end
    equip(ped, h)
    if not wait_until(60, function(): boolean
        return held_weapon(ped) == h
    end) then
        return false
    end
    local guid = buffer.create(16)
    local okg, got = pcall(vise.native.call, "WEAPON::_GET_CURRENT_PED_WEAPON_GUID", "h,buf->b", ped, guid)
    if not okg or got ~= true then
        return false
    end
    if buffer.readu32(guid, 0) == 0 and buffer.readu32(guid, 4) == 0 and buffer.readu32(guid, 8) == 0 and buffer.readu32(guid, 12) == 0 then
        return false
    end
    pcall(vise.native.call, "WEAPON::_REMOVE_WEAPON_FROM_PED_BY_GUID", "h,buf,u32->i32", ped, guid, K.REMOVE_REASON)
    return wait_until(60, function(): boolean
        return not carrying(ped, h)
    end)
end

----------------------------------------------------------------------------- moved weapons (storage)

local moved: { number } = {} -- weapons the menu took out of storage onto you

local function load_moved()
    table.clear(moved)
    local ok, v = pcall(L.store_get, K.MOVED_KEY)
    if ok and type(v) == "table" then
        for _, x in ipairs(v) do
            if type(x) == "number" and #moved < 64 then
                table.insert(moved, x)
            end
        end
    end
end

local function save_moved()
    pcall(L.store_set, K.MOVED_KEY, if #moved > 0 then table.clone(moved) else nil)
end

local function note_moved(h: number)
    if table.find(moved, h) == nil then
        if #moved >= 64 then
            table.remove(moved, 1)
        end
        table.insert(moved, h)
    end
end

-- Weapons the menu gave that the character did not own before (Inventory > Reset owned weapons).
local given: { number } = {}

local function load_given()
    table.clear(given)
    local ok, v = pcall(L.store_get, K.GIVEN_KEY)
    if ok and type(v) == "table" then
        for _, x in ipairs(v) do
            if type(x) == "number" and #given < 96 then
                table.insert(given, x)
            end
        end
    end
end

local function save_given()
    pcall(L.store_set, K.GIVEN_KEY, if #given > 0 then table.clone(given) else nil)
end

local function note_given(h: number)
    if table.find(given, h) == nil then
        if #given >= 96 then
            table.remove(given, 1)
        end
        table.insert(given, h)
    end
end

----------------------------------------------------------------------------- giving

-- Gives one weapon the way Leonida does (job only). Returns a status and the row's result text:
-- "already" " already on you", "given" " given", "storage" " taken from storage",
-- "full" "Holsters full: ...", "refused" "The game refused it".
local function give_weapon(ped: string, h: number, name: string, opts: any?): (string, string)
    local o = opts or {}
    if not weapon_valid(h) then
        L.log("weap give FAILED (" .. name .. " 0x" .. hex(h) .. " not a weapon in this build)")
        return "refused", tr("The game refused it")
    end
    if carrying(ped, h) then
        if o.no_equip ~= true then
            equip(ped, h)
        end
        fill_ammo(ped, h)
        return "already", name .. tr(" already on you")
    end
    local had = has_got(ped, h)
    -- 1) into a free place on the body (never swaps anything out)
    if not give_item(ped, h, K.FIT_KEEP) then
        L.log("weap give FAILED (" .. name .. ": VISE::_GIVE_ITEM_TO_PED refused)")
        return "refused", tr("The game refused it")
    end
    local on = wait_until(30, function(): boolean
        return carrying(ped, h)
    end)
    if not on then
        -- 2) holsters of that kind are full: swap with a holster gun, which goes back to storage
        local kind = weapon_kind(h)
        local before = {}
        for _, w in ipairs(WEAPONS) do
            if w.h ~= h and weapon_kind(w.h) == kind and carrying(ped, w.h) then
                table.insert(before, w.h)
            end
        end
        if o.no_swap == true then
            return "full", tr("Holsters full: put a gun of this kind in storage first")
        end
        give_item(ped, h, K.FIT_SWAP_REMOVE)
        on = wait_until(45, function(): boolean
            return carrying(ped, h)
        end)
        if not on then
            L.log("weap 0x" .. hex(h) .. " never arrived (holsters full)")
            return "full", tr("Holsters full: put a gun of this kind in storage first")
        end
        for i, old in ipairs(before) do
            if not carrying(ped, old) then
                if not has_got(ped, old) then
                    give_item(ped, old, K.FIT_STORE)
                    wait_until(30, function(): boolean
                        return has_got(ped, old)
                    end)
                end
                L.log("weap swap: 0x" .. hex(old) .. " (holster " .. tostring(i) .. ") back to storage")
            end
        end
    end
    fill_ammo(ped, h)
    if o.no_equip ~= true then
        equip(ped, h)
    end
    if had then
        note_moved(h)
        if o.no_save ~= true then
            save_moved()
        end
        return "storage", name .. tr(" taken from storage")
    end
    note_given(h)
    if o.no_save ~= true then
        save_given()
    end
    return "given", name .. tr(" given")
end

local function give_job(w: Weapon, row_index: number?)
    local ped = L.ped()
    if ped == nil then
        L.notify(tr("Not possible right now"))
        return
    end
    local h = give_hash(w)
    if h == nil then
        L.notify(w.name .. ": " .. tr("The game refused it"))
        return
    end
    L.log("weap give row " .. tostring(row_index or 0) .. " spec 0x" .. hex(h))
    local _, text = give_weapon(ped, h, w.name)
    L.notify(text)
end

-- Type weapon name: a table name (exact, then unique start, then contains), a weaponspec_/weapon_
-- name (joaat, as the PS5 menu hashes "weaponspec_" .. text and "weapon_" .. text), or 0xHASH.
local function find_typed(text: string): (number?, string?)
    local t = string.lower((string.gsub(text, "^%s*(.-)%s*$", "%1")))
    if #t == 0 then
        return nil, nil
    end
    if string.match(t, "^0x%x+$") then
        local h = tonumber(string.sub(t, 3), 16)
        if h ~= nil and h > 0 and h < 4294967296 then
            return h, weapon_name(h)
        end
        return nil, nil
    end
    local all = {}
    for _, w in ipairs(WEAPONS) do
        table.insert(all, w)
    end
    for _, w in ipairs(EXTRAS) do
        table.insert(all, w)
    end
    for _, w in ipairs(all) do
        if string.lower(w.name) == t then
            return give_hash(w) or w.h, w.name
        end
    end
    local prefix, part = nil, nil
    for _, w in ipairs(all) do
        local n = string.lower(w.name)
        if string.sub(n, 1, #t) == t then
            prefix = prefix or w
        elseif part == nil and string.find(n, t, 1, true) then
            part = w
        end
    end
    local pick = prefix or part
    if pick ~= nil then
        return give_hash(pick) or pick.h, pick.name
    end
    local cands = {}
    if string.sub(t, 1, 11) == "weaponspec_" or string.sub(t, 1, 7) == "weapon_" then
        table.insert(cands, t)
    else
        table.insert(cands, "weaponspec_" .. t)
        table.insert(cands, "weapon_" .. t)
        table.insert(cands, "weaponspec_" .. t .. "_default")
    end
    for _, c in ipairs(cands) do
        local okj, h = pcall(vise.joaat, c)
        if okj and type(h) == "number" and weapon_valid(h) then
            return h, if BY_HASH[h] ~= nil then BY_HASH[h].name else c
        end
    end
    return nil, nil
end

----------------------------------------------------------------------------- inventory actions

local function give_all_job()
    local ped = L.ped()
    if ped == nil then
        L.notify(tr("Not possible right now"))
        return
    end
    local hand = held_weapon(ped)
    local given, taken, already, left, refused = 0, 0, 0, 0, 0
    local full: { [string]: boolean } = {}
    for i, w in ipairs(WEAPONS) do
        local h = give_hash(w)
        if h == nil then
            refused += 1
        elseif carrying(ped, h) then
            already += 1
        else
            local had = has_got(ped, h)
            local kind = weapon_kind(h)
            local placed = false
            if not full[kind] and give_item(ped, h, K.FIT_KEEP) then
                local stored_ticks = 0
                placed = wait_until(30, function(): boolean
                    if carrying(ped, h) then
                        return true
                    end
                    -- answered as "stored" for a while: the place is full. Owned can come a few
                    -- frames before carried (the equip), so give it a quarter of a second.
                    if not had and has_got(ped, h) then
                        stored_ticks += 1
                        return stored_ticks > 15
                    end
                    return false
                end) and carrying(ped, h)
                if not placed then
                    full[kind] = true
                end
            end
            if placed then
                if had then
                    taken += 1
                    note_moved(h)
                else
                    given += 1
                    note_given(h)
                end
            elseif had or has_got(ped, h) then
                left += 1
            elseif give_item(ped, h, K.FIT_STORE) and wait_until(30, function(): boolean
                return has_got(ped, h)
            end) then
                left += 1
                note_given(h)
            else
                refused += 1
            end
        end
        if i % 4 == 0 then
            L.wait(0)
        end
    end
    -- ammo within each gun's limit, for everything owned
    for i, w in ipairs(WEAPONS) do
        local h = give_hash(w)
        if h ~= nil and owned(ped, h) then
            fill_ammo(ped, h)
        end
        if i % 16 == 0 then
            L.wait(0)
        end
    end
    if armed(hand) and carrying(ped, hand) then
        equip(ped, hand)
    end
    save_moved()
    save_given()
    L.log(string.format(
        "weap give all: %d given, %d taken from storage, %d already on you, %d left in storage (carry limit), %d refused",
        given, taken, already, left, refused
    ))
    local parts = {}
    local function add(n: number, what: string)
        if n > 0 then
            table.insert(parts, tostring(n) .. tr(what))
        end
    end
    add(given, " given")
    add(taken, " taken from storage")
    add(already, " already on you")
    add(left, " left in storage (carry limit)")
    add(refused, " refused")
    L.notify(tr("Give all weapons: ") .. (if #parts > 0 then table.concat(parts, ", ") else "0" .. tr(" weapons")))
end

local function put_back_job()
    local ped = L.ped()
    if ped == nil then
        L.notify(tr("Not possible right now"))
        return
    end
    local kept = held_weapon(ped)
    local total = #moved
    local back = 0
    local keep_list = {}
    for _, h in ipairs(table.clone(moved)) do
        if h == kept and armed(kept) then
            table.insert(keep_list, h)
        elseif carrying(ped, h) then
            if remove_carried(ped, h) then
                -- make sure a copy is in storage (the game may have moved the stored one onto you)
                if not has_got(ped, h) then
                    give_item(ped, h, K.FIT_STORE)
                    wait_until(30, function(): boolean
                        return has_got(ped, h)
                    end)
                end
                back += 1
            else
                table.insert(keep_list, h)
            end
        end
    end
    table.clear(moved)
    for _, h in ipairs(keep_list) do
        table.insert(moved, h)
    end
    save_moved()
    if armed(kept) and carrying(ped, kept) then
        equip(ped, kept)
    end
    L.log(string.format("weap put back: %d of %d items (kept 0x%s)", back, total, hex(kept)))
    L.notify(tr("Put back in storage: ") .. tostring(back))
end

local function remove_all_job()
    local ped = L.ped()
    if ped == nil then
        L.notify(tr("Not possible right now"))
        return
    end
    local list = {}
    for _, w in ipairs(WEAPONS) do
        table.insert(list, w)
    end
    for _, w in ipairs(EXTRAS) do
        if string.sub(w.name, 1, 7) ~= "Unarmed" then
            table.insert(list, w)
        end
    end
    local before, ammo_types = 0, {}
    for i, w in ipairs(list) do
        local h = give_hash(w)
        if h ~= nil and owned(ped, h) then
            before += 1
            local a = ammo_type(ped, h)
            if a ~= 0 and table.find(ammo_types, a) == nil then
                table.insert(ammo_types, a)
            end
        end
        if i % 16 == 0 then
            L.wait(0)
        end
    end
    -- every carry class (3 long guns, 2 handguns, 1 the third place), stored copies too
    for _, cls in ipairs({ 3, 2, 1 }) do
        pcall(vise.native.call, "WEAPON::_REMOVE_ALL_PED_WEAPONS_OF_CATEGORY", "h,i32,u32->", ped, cls, K.REMOVE_REASON)
        L.wait(150)
    end
    L.wait(500)
    -- what is still on the body (throwables, tools): by its inventory GUID
    local tries = 0
    for _, w in ipairs(WEAPONS) do
        local h = give_hash(w)
        if h ~= nil and w.cls ~= 13 and carrying(ped, h) and tries < 16 then -- tools (Equipment) stay
            tries += 1
            remove_carried(ped, h)
        end
    end
    for _, a in ipairs(ammo_types) do
        pcall(vise.native.call, "WEAPON::SET_PED_AMMO_BY_TYPE", "h,u32,i32,u32->", ped, a, 0, 0)
    end
    pcall(vise.native.call, "WEAPON::_REMOVE_ALL_PED_AMMO", "h->", ped)
    L.wait(200)
    local after = 0
    for i, w in ipairs(list) do
        local h = give_hash(w)
        if h ~= nil and owned(ped, h) then
            after += 1
        end
        if i % 16 == 0 then
            L.wait(0)
        end
    end
    local taken = math.max(0, before - after)
    table.clear(moved)
    save_moved()
    table.clear(given)
    save_given()
    L.log(string.format("weap remove all: %d weapons taken, %d refused", taken, after))
    L.notify(tr("Weapons removed: ") .. tostring(taken))
end

local function max_ammo_job()
    local ped = L.ped()
    if ped == nil then
        L.notify(tr("Not possible right now"))
        return
    end
    local n = 0
    local all = {}
    for _, w in ipairs(WEAPONS) do
        table.insert(all, w)
    end
    for _, w in ipairs(EXTRAS) do
        table.insert(all, w)
    end
    for i, w in ipairs(all) do
        local h = give_hash(w)
        if h ~= nil and owned(ped, h) and fill_ammo(ped, h) then
            n += 1
        end
        if i % 16 == 0 then
            L.wait(0)
        end
    end
    pcall(vise.native.call, "WEAPON::_REFILL_AMMO_IN_CURRENT_PED_WEAPON", "h->b", ped)
    L.log("weap max ammo: " .. tostring(n) .. " weapons")
    L.notify(tr("Ammo refilled"))
end

----------------------------------------------------------------------------- camera ray, nearby lists

-- Gameplay camera position and unit forward (GET_GAMEPLAY_CAM_ROT order 2 is radians on 1.0.2.1).
local function cam_ray(): (number?, number, number, number, number, number, number, number)
    local okc, cx, cy, cz = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_COORD", "->v3")
    local okr, rx, _ry, rz = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if not okc or not okr or type(cx) ~= "number" or type(rx) ~= "number" then
        return nil, 0, 0, 0, 0, 0, 0, 0
    end
    local cp = math.cos(rx)
    return cx, cy, cz, -math.sin(rz) * cp, math.cos(rz) * cp, math.sin(rx), rx, rz
end

type Hit = { x: number, y: number, z: number, entity: string?, hit: boolean }

-- A synchronous line probe from (cx, cy, cz) to (tx, ty, tz), everything but `ignore` (Kerosene
-- engine_vicehook.cpp world::probe: flags -1, options 7). nil when the game gave no answer.
local function line_probe(cx: number, cy: number, cz: number, tx: number, ty: number, tz: number, ignore: string): Hit?
    local ok, handle = pcall(
        vise.native.call,
        "SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE",
        "v3,v3,i32,h,i32->i32",
        cx,
        cy,
        cz,
        tx,
        ty,
        tz,
        -1,
        ignore,
        7
    )
    if not ok or type(handle) ~= "number" or handle <= 0 then
        return nil
    end
    local hitb, endb, nrmb, entb = buffer.create(16), buffer.create(16), buffer.create(16), buffer.create(16)
    local ok2, st = pcall(
        vise.native.call,
        "SHAPETEST::GET_SHAPE_TEST_RESULT",
        "i32,buf,buf,buf,buf,b->u32",
        handle,
        hitb,
        endb,
        nrmb,
        entb,
        false
    )
    if not ok2 or st ~= 2 then
        return nil
    end
    if buffer.readu8(hitb, 0) == 0 then
        return { x = tx, y = ty, z = tz, entity = nil, hit = false }
    end
    local e = buffer.readstring(entb, 0, 16)
    return {
        x = buffer.readf32(endb, 0),
        y = buffer.readf32(endb, 4),
        z = buffer.readf32(endb, 8),
        entity = if L.handle_ok(e) then e else nil,
        hit = true,
    }
end

-- Where the crosshair points: a line probe from the camera (Kerosene weapons.cpp aimHit).
local function aim_hit(range: number, ignore: string): Hit?
    local cx, cy, cz, fx, fy, fz = cam_ray()
    if cx == nil then
        return nil
    end
    return line_probe(cx, cy, cz, cx + fx * range, cy + fy * range, cz + fz * range, ignore)
end

-- The script array behind GET_PED_NEARBY_PEDS / _VEHICLES. VISE docs/re-deep/world-time-density
-- section 6 (measured in game): u32 count at +0x08 (capacity 0x20 above it), u32 element size 0x10 at
-- +0x10, 16-byte entity references from +0x28, at most 32. Kerosene game.cpp scanManaged reads the
-- count from +0x10, which is the element size in that layout (it then drops entries 17-32); that
-- reading is kept only as the fallback when the element size is not 16. Copy in the same tick: the
-- array is freed at the next wait.
local function read_managed(buf: buffer): { string }?
    if type(vise.memory) ~= "table" or type(vise.memory.read) ~= "function" then
        return nil
    end
    local lo, hi = buffer.readu32(buf, 0), buffer.readu32(buf, 4)
    if hi == 0 and lo < 0x10000 then
        return nil
    end
    local addr = hi * 4294967296 + lo
    local okh, head = pcall(vise.memory.read, addr, 0x28)
    if not okh or head == nil then
        return nil
    end
    local count
    local n08, es = buffer.readu32(head :: buffer, 0x08), buffer.readu32(head :: buffer, 0x10)
    if es == 16 and buffer.readu32(head :: buffer, 0x14) == 0 and n08 <= 64 then
        count = n08 -- VISE layout
    elseif buffer.readu32(head :: buffer, 0x14) == 0 and es <= 64 then
        count = es -- Kerosene reading
    else
        L.log_once("weap.nearby.layout", string.format("weapon: unexpected nearby list layout (0x08=%d, 0x10=%d)", n08, es))
        return nil
    end
    local out = {}
    if count == 0 then
        return out
    end
    local okb, body = pcall(vise.memory.read, addr + 0x28, count * 16)
    if not okb or body == nil then
        return nil
    end
    for i = 0, count - 1 do
        local h = buffer.readstring(body :: buffer, i * 16, 16)
        if L.handle_ok(h) then
            table.insert(out, h)
        end
    end
    return out
end

local nearby = { peds = {} :: { string }, vehs = {} :: { string }, at = -1, vat = -1 }

local function nearby_peds(ped: string): { string }
    local now = L.time()
    if now - nearby.at < 0.25 then
        return nearby.peds
    end
    nearby.at = now
    local list = nil
    local buf = buffer.create(64)
    local ok = pcall(vise.native.call, "PED::GET_PED_NEARBY_PEDS", "h,buf,i32->", ped, buf, -1)
    if ok then
        list = read_managed(buf)
    end
    if list == nil then
        -- fallback: the closest ped to a few points around you (Kerosene game.cpp ring sampling)
        list = {}
        local px, py, pz = L.coords(ped)
        if px ~= nil then
            for i = -1, 5 do
                local sx, sy = px, py
                if i >= 0 then
                    sx += 25 * math.cos(i * 1.0472)
                    sy += 25 * math.sin(i * 1.0472)
                end
                local out = buffer.create(16)
                local okc, found = pcall(vise.native.call, "PED::GET_CLOSEST_PED", "v3,f32,b,b,buf,b,b,b,b->b",
                    sx, sy, pz, 20.0, true, true, out, false, false, false, false)
                if okc and found == true then
                    local h = buffer.readstring(out, 0, 16)
                    if L.handle_ok(h) and h ~= ped and table.find(list, h) == nil then
                        table.insert(list, h)
                    end
                end
            end
        end
    end
    nearby.peds = list
    return list
end

local function nearby_vehicles(ped: string, fresh: boolean?): { string }
    local now = L.time()
    if fresh == true then
        nearby.vat = -1
    end
    if now - nearby.vat < 0.25 then
        return nearby.vehs
    end
    nearby.vat = now
    local buf = buffer.create(64)
    local ok = pcall(vise.native.call, "PED::GET_PED_NEARBY_VEHICLES", "h,buf->", ped, buf)
    local list = if ok then read_managed(buf) else nil
    nearby.vehs = list or {}
    return nearby.vehs
end

local function entity_dead(e: string): boolean
    local ok, d = pcall(vise.native.call, "ENTITY::IS_ENTITY_DEAD", "h->b", e)
    return ok and d == true
end

local function push(e: string, fx: number, fy: number, fz: number)
    -- Kerosene engine_vicehook.cpp entity::push
    pcall(vise.native.call, "ENTITY::APPLY_FORCE_TO_ENTITY", "h,i32,v3,v3,i32,b,b,b,b,b->",
        e, 1, fx, fy, fz, 0.0, 0.0, 0.0, 0, false, true, true, false, true)
end

local function set_velocity(e: string, vx: number, vy: number, vz: number)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_VELOCITY", "h,v3->", e, vx, vy, vz)
end

-- Every explosion of this section: Bullets > No explosion effects makes it invisible, No explosion camera
-- shake drops its shake.
local function explode(x: number, y: number, z: number, tag: number, scale: number, audible: boolean, invisible: boolean, shake: number)
    if R.no_exp_fx ~= nil and R.no_exp_fx.value == true then
        invisible = true
    end
    if R.no_exp_shake ~= nil and R.no_exp_shake.value == true then
        shake = 0.0
    end
    pcall(vise.native.call, "FIRE::ADD_EXPLOSION", "v3,i32,f32,b,b,f32->", x, y, z, tag, scale, audible, invisible, shake)
end

local partner: () -> string? -- forward (defined with the aimbot)

local function kill(e: string, me: string)
    -- Never a ped the game protects (undamageable: story characters, mission people) and never your
    -- partner: a big damage multiplier (v0.7) cannot hurt those, so a forced health 0 must not either.
    -- Fun guns > Hurt protected peds makes them damageable first, and then this kills them too.
    if e == me then
        return
    end
    local okd, can = pcall(vise.native.call, "ENTITY::GET_ENTITY_CAN_BE_DAMAGED", "h->b", e)
    if okd and can == false then
        return
    end
    if e == partner() and not (R.hurt_story ~= nil and R.hurt_story.value == true and R.hurt_protected ~= nil and R.hurt_protected.value == true) then
        return
    end
    -- Kerosene weapons.cpp one-hit: SET_ENTITY_HEALTH(e, 0, me, FALSE, FALSE) (real native 0x742054EA53D89812)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HEALTH", "h,i32,h,b,b->", e, 0, me, false, false)
end

local function is_ped(e: string): boolean
    local ok, r = pcall(vise.native.call, "ENTITY::IS_ENTITY_A_PED", "h->b", e)
    return ok and r == true
end

----------------------------------------------------------------------------- damage modifiers

-- PED::_SET_DAMAGE_MODIFIER_FOR_DAMAGE_TYPE writes the player's OUTGOING multiplier per damage type
-- 0..18 (2 = melee): VISE docs/re-deep/inventory-weapons-combat-1.0.2.1.md section 4.4.
local dmg_touched = false -- set once this section has written them (unload only resets then)
local dmg_ped: string? = nil -- the ped the current values were written to
local dmg_boosted: { string } = {} -- peds that got x100 (a character swap leaves the old one boosted)

local function write_damage_mods(p: string, gun: boolean, melee: boolean)
    for t = 0, 18 do
        local v = 1.0
        if t == 2 then
            if melee then
                v = 100.0
            end
        elseif gun then
            v = 100.0
        end
        pcall(vise.native.call, "PED::_SET_DAMAGE_MODIFIER_FOR_DAMAGE_TYPE", "h,i32,f32->", p, t, v)
    end
end

local function apply_damage_mods(ped: string?)
    local p = ped or L.ped()
    if p == nil then
        return
    end
    dmg_touched = true
    dmg_ped = p
    local gun = R.one_shot ~= nil and R.one_shot.value == true
    local melee = (R.one_hit_melee ~= nil and R.one_hit_melee.value == true)
    write_damage_mods(p, gun, melee)
    if gun or melee then
        if table.find(dmg_boosted, p) == nil then
            table.insert(dmg_boosted, p)
            if #dmg_boosted > 8 then
                table.remove(dmg_boosted, 1)
            end
        end
    else
        -- both off: every ped this section boosted goes back to x1
        for _, o in ipairs(dmg_boosted) do
            if o ~= p and L.exists(o) then
                write_damage_mods(o, false, false)
            end
        end
        table.clear(dmg_boosted)
    end
end

----------------------------------------------------------------------------- aimbot / silent aim

local aim = {
    cands = {} :: { string },
    scan_at = -1,
    target = nil :: string?,
    tx = 0,
    ty = 0,
    tz = 0,
    tdist = 0,
    knock = {} :: { any },
    logs = {},
    cam_ok = true,
    pick_at = -1,
}

local COP_GROUPS: { [number]: boolean } = {}

local function cop_groups()
    if next(COP_GROUPS) ~= nil then
        return
    end
    for _, n in ipairs({ "COP", "POLICE", "SWAT", "ARMY", "LAW", "SECURITY_GUARD", "PRISON_GUARD" }) do
        local ok, h = pcall(vise.joaat, n)
        if ok and type(h) == "number" then
            COP_GROUPS[h] = true
        end
    end
end

-- Handles the menu tracks (bodyguards, Spooner, other spawns), except Shoot peds spawns. Built once per scan.
local function menu_peds(): { [string]: boolean }
    local set = {}
    for _, t in ipairs(L.util.tracked) do
        if t.tag ~= "weap_shootped" and t.tag ~= "weap_dup" then
            set[t.handle] = true
        end
    end
    return set
end

-- A bodyguard, zombie, UFO part or Spooner entity of the fun section (never a target), or a tracked spawn.
local function menu_entity(e: string): boolean
    local lf = (L :: any).fun
    if type(lf) == "table" and type(lf.is_menu_entity) == "function" then
        local ok, yes = pcall(lf.is_menu_entity, e)
        if ok and yes == true then
            return true
        end
    end
    return false
end

-- Aimbot > Max distance (m)
local function aim_range(): number
    return if R.max_dist ~= nil then R.max_dist.value else 150
end

-- Aimbot > Aim FOV (from crosshair): "Default" keeps the aimbot / silent aim cones of v0.5b.
local function aim_cone(silent: boolean): number
    local i = if R.aim_fov ~= nil then R.aim_fov.value else 1
    local deg = K.AIM_FOV[i] or 0
    if deg <= 0 then
        return if silent then K.SILENT_CONE else K.AIMBOT_CONE
    end
    return math.rad(deg)
end

local partner_cache = { h = nil :: string?, at = -1 }
partner = function(): string?
    local now = L.time()
    if now - partner_cache.at < 1 then
        return partner_cache.h
    end
    partner_cache.at = now
    partner_cache.h = nil
    local okp, p = pcall(vise.native.call, "PLAYER::_GET_PARTNER_PED", "->h")
    if okp and L.handle_ok(p) then
        partner_cache.h = p
    end
    return partner_cache.h
end

-- Candidates 4 times a second: living peds around you that the filters allow. Never you, your
-- partner, peds that like you, or the menu's own peds (bodyguards, Spooner).
local function scan_targets(me: string)
    local now = L.time()
    if now - aim.scan_at < 0.25 then
        return
    end
    aim.scan_at = now
    cop_groups()
    local mate = partner()
    local range = aim_range()
    local enemies_only = R.enemies_only ~= nil and R.enemies_only.value == true
    local my_veh = L.vehicle(me)
    local px, py, pz = L.coords(me)
    table.clear(aim.cands)
    if px == nil then
        return
    end
    local ours = menu_peds()
    for _, e in ipairs(nearby_peds(me)) do
        if #aim.cands >= 32 then
            break
        end
        -- cheap checks first: the list holds at most 32 entries (VISE world-time-density section 6)
        local ex, ey, ez = nil, nil, nil
        if e ~= me and e ~= mate and not ours[e] and not menu_entity(e) then
            ex, ey, ez = L.coords(e)
        end
        if ex ~= nil and dist3(px, py, pz, ex, ey, ez) <= range and L.exists(e) and not entity_dead(e) then
            local okpl, pl = pcall(vise.native.call, "PED::IS_PED_A_PLAYER", "h->b", e)
            local ok_rel, rel = pcall(vise.native.call, "PED::GET_RELATIONSHIP_BETWEEN_PEDS", "h,h->i32", e, me)
            local friendly = ok_rel and type(rel) == "number" and rel >= 0 and rel <= 2
            if not (okpl and pl == true) and not friendly then
                local allowed = true
                local okh, human = pcall(vise.native.call, "PED::IS_PED_HUMAN", "h->b", e)
                if okh and human == false and R.target_animals.value ~= true then
                    allowed = false
                end
                if allowed and R.target_police.value ~= true then
                    local okg, g = pcall(vise.native.call, "PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", e)
                    if okg and COP_GROUPS[g] then
                        allowed = false
                    end
                end
                if allowed then
                    local okv, inveh = pcall(vise.native.call, "PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", e, false, false, false)
                    if okv and inveh == true then
                        if R.target_in_vehicles.value ~= true then
                            allowed = false
                        elseif my_veh ~= nil and L.vehicle(e) == my_veh then
                            allowed = false
                        end
                    end
                end
                if allowed and enemies_only then
                    -- hostile: the game's relationship is dislike / hate, or it is fighting you
                    local hostile = ok_rel and type(rel) == "number" and rel >= 4 and rel <= 5
                    if not hostile then
                        local okc, fight = pcall(vise.native.call, "PED::IS_PED_IN_COMBAT", "h,h->b", e, me)
                        hostile = okc and fight == true
                    end
                    allowed = hostile
                end
                if allowed then
                    table.insert(aim.cands, e)
                end
            end
        end
    end
end

-- The candidate nearest the crosshair inside `cone` (radians). Sets aim.target and its aim point.
local function pick_target(cone: number): boolean
    local cx, cy, cz, fx, fy, fz = cam_ray()
    aim.target = nil
    if cx == nil then
        return false
    end
    local up = if R.aim_at.value == 2 then K.BODY_UP else K.HEAD_UP
    local inside = {}
    for _, e in ipairs(aim.cands) do
        local ex, ey, ez = L.coords(e)
        if ex ~= nil and not entity_dead(e) then
            ez += up
            local dx, dy, dz = ex - cx, ey - cy, ez - cz
            local len = math.sqrt(dx * dx + dy * dy + dz * dz)
            if len > 0.5 and len <= aim_range() + 5 then
                local c = (dx * fx + dy * fy + dz * fz) / len
                local ang = math.acos(math.clamp(c, -1, 1))
                if ang < cone then
                    table.insert(inside, { e = e, ang = ang, x = ex, y = ey, z = ez, len = len })
                end
            end
        end
    end
    table.sort(inside, function(a: any, b: any): boolean
        return a.ang < b.ang
    end)
    -- nearest the crosshair first, skipping people behind a wall (Kerosene aimassist.cpp visible():
    -- at most a couple of line probes per pick)
    local me = L.ped()
    local ignore = if me ~= nil then (L.vehicle(me) or me) else nil
    for i, t in ipairs(inside) do
        local seen = true
        if i <= 2 and ignore ~= nil then
            local h = line_probe(cx, cy, cz, t.x, t.y, t.z, ignore)
            if h ~= nil and h.hit and h.entity ~= t.e then
                seen = dist3(h.x, h.y, h.z, t.x, t.y, t.z) <= 0.65
                    or (h.entity ~= nil and L.vehicle(t.e) == h.entity)
            end
        elseif i > 2 then
            break
        end
        if seen then
            aim.target = t.e
            aim.tx, aim.ty, aim.tz, aim.tdist = t.x, t.y, t.z, t.len
            return true
        end
    end
    return false
end

-- Points the gameplay camera at the locked target (world heading / pitch in radians).
local function snap_camera(force_snap: boolean?)
    if not aim.cam_ok or aim.target == nil then
        return
    end
    local cx, cy, cz, fx, fy, fz = cam_ray()
    if cx == nil then
        return
    end
    local dx, dy, dz = aim.tx - cx, aim.ty - cy, aim.tz - cz
    local flat = math.sqrt(dx * dx + dy * dy)
    if flat < 0.05 then
        return
    end
    local yaw = math.atan2(-dx, dy)
    local pitch = math.atan2(dz, flat)
    local len = math.sqrt(flat * flat + dz * dz)
    local c = (dx * fx + dy * fy + dz * fz) / len
    if c > 0.99999 then
        return
    end
    -- Aimbot > Smoothness (0 = snap): move part of the way each tick
    local smooth = if R.smooth ~= nil then R.smooth.value else 0
    if smooth > 0 and not force_snap then
        local _cx, _cy, _cz, _fx, _fy, _fz, rx, rz = cam_ray()
        local k = 1 / (1 + smooth * 1.6)
        local dyaw = (yaw - rz + math.pi) % (2 * math.pi) - math.pi
        yaw = rz + dyaw * k
        pitch = rx + (pitch - rx) * k
    end
    local ok = pcall(vise.native.call, "CAMERA::_CAM_SET_GAMEPLAY_HEADING_AND_PITCH", "f32,f32,f32,b->", yaw, pitch, 0.0, false)
    if not ok then
        aim.cam_ok = false
        L.log_once("weap.camsnap", "aimbot: the game refused the camera heading/pitch native; camera snap off")
    end
end

local function silent_shot(me: string, weapon: number)
    local e = aim.target
    if e == nil then
        return
    end
    local cx, cy, cz = cam_ray()
    if cx == nil then
        return
    end
    local dx, dy, dz = aim.tx - cx, aim.ty - cy, aim.tz - cz
    local len = math.max(0.001, math.sqrt(dx * dx + dy * dy + dz * dz))
    dx, dy, dz = dx / len, dy / len, dz / len
    if R.silent_mode.value == 2 then
        -- Knock down: air jets at the ped until it is on the ground (no damage); one entry per ped
        for _, k in ipairs(aim.knock) do
            if k.e == e then
                return
            end
        end
        if #aim.knock >= 8 then
            return
        end
        table.insert(aim.knock, { e = e, left = 3, at = L.time(), dx = dx, dy = dy })
        log_every(aim.logs, "knock", 3, string.format("aimbot: knock jet at ped %s (%d m, %d left)", handle_id(e), math.floor(aim.tdist), 3))
        return
    end
    local dmg = if R.aim_at.value == 1 then 200 else 100
    -- from just before the aim point to just past it, so the bullet crosses the body (Kerosene aimassist.cpp)
    pcall(vise.native.call, "MISC::SHOOT_SINGLE_BULLET_BETWEEN_COORDS", "v3,v3,i32,b,u32,h,b,f32,b->",
        aim.tx - dx * 0.6, aim.ty - dy * 0.6, aim.tz - dz * 0.6,
        aim.tx + dx * 1.2, aim.ty + dy * 1.2, aim.tz + dz * 1.2,
        dmg, true, weapon, me, true, 300.0, false)
    log_every(aim.logs, "silent", 5, string.format("aimbot: silent shot t=%s at ped %s (%d m)", hex(weapon), handle_id(e), math.floor(aim.tdist)))
end

local function knock_tick()
    if #aim.knock == 0 then
        return
    end
    local now = L.time()
    for i = #aim.knock, 1, -1 do
        local k = aim.knock[i]
        if now >= k.at then
            local okr, rag = pcall(vise.native.call, "PED::IS_PED_RAGDOLL", "h->b", k.e)
            if not L.exists(k.e) or (okr and rag == true) or k.left <= 0 then
                if okr and rag == true then
                    log_every(aim.logs, "down", 3, string.format("aimbot: ped %s down (%d jets left)", handle_id(k.e), k.left))
                end
                table.remove(aim.knock, i)
            else
                local x, y, z = L.coords(k.e)
                if x ~= nil then
                    -- a damage scale of 0 may leave the jet with no push at all; the air jet itself
                    -- is a no-damage directed blast (EXP_TAG_DIR_AIR)
                    explode(x, y, z - 0.9, K.EXP_AIR_JET, 0.5, false, true, 0.0)
                    push(k.e, k.dx * 6, k.dy * 6, 3.5)
                end
                k.left -= 1
                k.at = now + 0.15
            end
        end
    end
end

----------------------------------------------------------------------------- recoil / sway

local recoil = { pitch = nil :: number?, ok = true }

local function no_recoil_tick(firing: boolean)
    if not firing then
        recoil.pitch = nil
        return
    end
    pcall(vise.native.call, "CAMERA::STOP_GAMEPLAY_CAM_SHAKING", "b->", true)
    if not recoil.ok then
        return
    end
    local okr, rx, _ry, rz = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if not okr or type(rx) ~= "number" then
        return
    end
    local oka, stick = pcall(PADX.axis, "RY")
    local stick_idle = not oka or type(stick) ~= "number" or math.abs(stick) < 0.15
    if recoil.pitch == nil or rx < (recoil.pitch :: number) or not stick_idle then
        recoil.pitch = rx
        return
    end
    if rx > (recoil.pitch :: number) + 0.0005 then
        -- the shot kicked the camera up: put the pitch back where it was
        local ok = pcall(vise.native.call, "CAMERA::_CAM_SET_GAMEPLAY_HEADING_AND_PITCH", "f32,f32,f32,b->", rz, recoil.pitch, 0.0, false)
        if not ok then
            recoil.ok = false
        end
    end
end

-- SET_GAMEPLAY_CAM_SHAKE_AMPLITUDE is a lasting scale (VISE Menu trainer.cpp puts it back to 1.0 on
-- reset): 0 only while you aim / fire, 1.0 again after, on off and on unload.
local sway = { zeroed = false }

local function no_sway_tick()
    if not sway.zeroed then
        sway.zeroed = true
        pcall(vise.native.call, "CAMERA::SET_GAMEPLAY_CAM_SHAKE_AMPLITUDE", "f32->", 0.0)
    end
    local oks, shaking = pcall(vise.native.call, "CAMERA::IS_GAMEPLAY_CAM_SHAKING", "->b")
    if oks and shaking == true then
        pcall(vise.native.call, "CAMERA::STOP_GAMEPLAY_CAM_SHAKING", "b->", true)
    end
end

local function sway_restore()
    if sway.zeroed then
        sway.zeroed = false
        pcall(vise.native.call, "CAMERA::SET_GAMEPLAY_CAM_SHAKE_AMPLITUDE", "f32->", 1.0)
    end
end

----------------------------------------------------------------------------- fun guns state

local fun = {
    shot_vehs = {} :: { string },
    shot_peds = {} :: { string },
    veh_model = 0,
    hole = nil :: { number }?,
    hole_list = {} :: { string },
    hole_at = -1,
    grab = nil :: string?,
    grab_dist = 8,
    r2_was = false,
    grab_armed = false,
    next_sel = 0,
    next_tp = 0,
    restored = false,
    next_rapid = 0,
    rapid_hit = nil :: Hit?,
    rapid_hit_at = -1,
    lost_vehs = 0, -- Shoot vehicles spawns that could not be found (so not tracked / capped)
    logs = {},
}
K.MAX_LOST_VEHICLES = 2

local function cap_list(list: { string }, max: number)
    for i = #list, 1, -1 do
        if not L.exists(list[i]) then
            table.remove(list, i)
        end
    end
    while #list > max do
        local old = table.remove(list, 1)
        if old ~= nil then
            L.delete(old)
            L.untrack(old)
        end
    end
end

local function shoot_vehicle_job()
    local ped = L.ped()
    if ped == nil then
        return
    end
    if fun.lost_vehs >= K.MAX_LOST_VEHICLES then
        -- a vehicle that cannot be found cannot be capped or deleted: stop instead of leaking them
        return
    end
    fun.veh_model = fun.veh_model % #SHOOT_VEHICLES + 1
    local model = SHOOT_VEHICLES[fun.veh_model]
    local okm, hash = L.request_model(model, 3000)
    if not okm then
        L.log_once("weap.shootveh." .. model, "shoot vehicles: " .. tostring(hash))
        return
    end
    local cx, cy, cz, fx, fy, fz, _rx, rz = cam_ray()
    if cx == nil then
        L.release_model(hash)
        return
    end
    -- 9 m out along the camera, but short of a wall or car the crosshair is on
    local dist = 9
    local hit = aim_hit(9, L.vehicle(ped) or ped)
    if hit ~= nil and hit.hit then
        dist = math.max(4, dist3(cx, cy, cz, hit.x, hit.y, hit.z) - 3)
    end
    local sx, sy, sz = cx + fx * dist, cy + fy * dist, cz + fz * dist
    -- vehicles already around are never taken for the spawn (it would be tracked and later deleted)
    local known: { [string]: boolean } = {}
    for _, v in ipairs(nearby_vehicles(ped, true)) do
        known[v] = true
    end
    local taken = 0
    for _ = 1, 20 do
        local okc, r = pcall(vise.native.call, "VISE::_CREATE_VEHICLE", "u64,v3,f32->i32", hash, sx, sy, sz, rz)
        if not okc then
            break
        end
        taken = r
        if taken ~= 0 then
            break
        end
        L.wait(0)
    end
    if taken ~= 1 then
        L.release_model(hash)
        return
    end
    -- the spawn returns no handle: find it among the vehicles around you by model and place
    local found = nil
    for _ = 1, 60 do
        nearby.vat = -1
        for _, v in ipairs(nearby_vehicles(ped)) do
            if not known[v] and table.find(fun.shot_vehs, v) == nil then
                local okmd, m = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", v)
                local vx, vy, vz = L.coords(v)
                if okmd and norm64(m) ~= nil and norm64(m) == norm64(hash) and vx ~= nil and dist3(vx, vy, vz, sx, sy, sz) < 12 then
                    found = v
                    break
                end
            end
        end
        if found ~= nil then
            break
        end
        L.wait(30)
    end
    if found ~= nil and R.shoot_vehicles.value ~= true then
        L.delete(found) -- switched off while this one was on its way
    elseif found ~= nil then
        L.track(found, "weap_shootveh", true)
        table.insert(fun.shot_vehs, found)
        set_velocity(found, fx * 45, fy * 45, fz * 45 + 2)
        cap_list(fun.shot_vehs, K.MAX_SHOT_VEHICLES)
    else
        fun.lost_vehs += 1
        L.log("shoot vehicles: spawned " .. model .. " but could not find it (" .. tostring(fun.lost_vehs) .. ")")
        if fun.lost_vehs >= K.MAX_LOST_VEHICLES then
            L.notify("Shoot vehicles: the spawned cars cannot be found, so it stopped (see vise.log)")
        end
    end
    L.wait(500)
    L.release_model(hash)
end

local function shoot_ped_job(model: string, x: number, y: number, z: number, heading: number)
    local okm, hash = L.request_model(model, 3000)
    if not okm then
        L.log_once("weap.shootped." .. model, "shoot peds: " .. tostring(hash))
        return
    end
    -- peds already around (the one you shot too) are never taken for the spawn
    local known: { [string]: boolean } = {}
    local me0 = L.ped()
    if me0 ~= nil then
        for _, e in ipairs(nearby_peds(me0)) do
            known[e] = true
        end
    end
    local taken = 0
    for _ = 1, 20 do
        local okc, r = pcall(vise.native.call, "VISE::_CREATE_PED", "u64,v3,f32->i32", hash, x, y, z + 0.3, heading)
        if not okc then
            break
        end
        taken = r
        if taken ~= 0 then
            break
        end
        L.wait(0)
    end
    if taken ~= 1 then
        L.release_model(hash)
        return
    end
    -- VISE cookbook section 10: poll GET_CLOSEST_PED at the point and compare the model
    local found = nil
    for _ = 1, 40 do
        local out = buffer.create(16)
        local okc, got = pcall(vise.native.call, "PED::GET_CLOSEST_PED", "v3,f32,b,b,buf,b,b,b,b->b",
            x, y, z, 6.0, true, true, out, false, false, false, false)
        if okc and got == true then
            local h = buffer.readstring(out, 0, 16)
            if L.handle_ok(h) and h ~= L.ped() and not known[h] and table.find(fun.shot_peds, h) == nil then
                local okmd, m = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", h)
                if okmd and norm64(m) ~= nil and norm64(m) == norm64(hash) then
                    found = h
                    break
                end
            end
        end
        L.wait(50)
    end
    if found ~= nil and R.shoot_peds.value == 1 then
        L.delete(found) -- set to Off while this one was on its way
    elseif found ~= nil then
        L.track(found, "weap_shootped", true)
        table.insert(fun.shot_peds, found)
        cap_list(fun.shot_peds, K.MAX_SHOT_PEDS)
    end
    L.wait(500)
    L.release_model(hash)
end

local function teleport_to(me: string, x: number, y: number, z: number)
    local target = L.vehicle(me) or me
    pcall(vise.native.call, "STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", x, y, z)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", target, x, y, z + 1.0, false, false, false, 0.0)
end

-- Fun guns > Black hole is one variable with Fun Menu > Black hole (docs/SPEC.md section 2).
local function sibling_row(page_id: string, label: string, kind: string): any
    local p = L.get_page(page_id)
    if p == nil then
        return nil
    end
    for _, r in ipairs(p:rows_list()) do
        if r.kind == kind and L.row_label(r) == label then
            return r
        end
    end
    return nil
end

local function black_hole_tick(me: string)
    local hole = fun.hole
    if hole == nil then
        return
    end
    local now = L.time()
    if now - fun.hole_at > 0.3 then
        fun.hole_at = now
        table.clear(fun.hole_list)
        local my_veh = L.vehicle(me)
        -- Black hole pulls: 1 Everything, 2 Vehicles, 3 People, 4 Animals, 5 Objects (loose objects have no
        -- nearby list on PC: the hole of the fun section, when installed, does the objects)
        local pulls = if R.hole_pulls ~= nil then R.hole_pulls.value else 1
        if pulls == 1 or pulls == 3 or pulls == 4 then
            for _, e in ipairs(nearby_peds(me)) do
                if e ~= me and #fun.hole_list < 24 and not menu_entity(e) then
                    local ok_h, human = pcall(vise.native.call, "PED::IS_PED_HUMAN", "h->b", e)
                    local is_human = not ok_h or human ~= false
                    if pulls == 1 or (pulls == 3 and is_human) or (pulls == 4 and not is_human) then
                        table.insert(fun.hole_list, e)
                    end
                end
            end
        end
        if pulls == 1 or pulls == 2 then
            for _, v in ipairs(nearby_vehicles(me)) do
                if v ~= my_veh and #fun.hole_list < 32 then
                    table.insert(fun.hole_list, v)
                end
            end
        end
    end
    local strength = R.hole_strength.value or 5
    local speed = 2 + strength * 2.5
    for _, e in ipairs(fun.hole_list) do
        local x, y, z = L.coords(e)
        if x ~= nil then
            local dx, dy, dz = hole[1] - x, hole[2] - y, hole[3] + 1.5 - z
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            if d < 60 then
                if d < 1.5 then
                    set_velocity(e, 0, 0, 0.5)
                else
                    local k = math.min(speed, d * 2) / d
                    set_velocity(e, dx * k, dy * k, dz * k + 0.3)
                end
            end
        end
    end
end

local function gravity_gun_tick(me: string, foot: boolean)
    -- holding is read from the raw trigger (the attack control is switched off while you carry),
    -- a new grab only starts from the game's attack control, on foot (R2 drives a vehicle)
    local held = foot and r2_held() and not L.is_open()
    if fun.grab ~= nil then
        local e = fun.grab :: string
        pcall(vise.native.call, "PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, K.CTRL_ATTACK, false)
        local cx, cy, cz, fx, fy, fz = cam_ray()
        if not L.exists(e) or cx == nil then
            fun.grab = nil
            return
        end
        if held then
            -- Pull in / out (L1 / R1): closer / further while you carry it
            if R.grab_pull ~= nil and R.grab_pull.value == true then
                local reach = if R.grab_reach ~= nil then R.grab_reach.value else 120
                if input_down("LB", 0x51) then
                    fun.grab_dist = math.max(2.5, fun.grab_dist - 0.25)
                elseif input_down("RB", 0x45) then
                    fun.grab_dist = math.min(reach, fun.grab_dist + 0.25)
                end
            end
            local tx, ty, tz = cx + fx * fun.grab_dist, cy + fy * fun.grab_dist, cz + fz * fun.grab_dist
            local x, y, z = L.coords(e)
            if x ~= nil then
                local vx, vy, vz = (tx - x) * 8, (ty - y) * 8, (tz - z) * 8
                local sp = math.sqrt(vx * vx + vy * vy + vz * vz)
                if sp > 40 then
                    vx, vy, vz = vx * 40 / sp, vy * 40 / sp, vz * 40 / sp
                end
                set_velocity(e, vx, vy, vz)
            end
        else
            -- let go: throw it where you look (Launch power 4 = the v0.5b throw)
            local power = if R.launch_power ~= nil then R.launch_power.value else 4
            local sp = math.min(150, 11.25 * power)
            set_velocity(e, fx * sp, fy * sp, fz * sp + 3)
            fun.grab = nil
        end
    elseif held then
        if not fun.r2_was then
            fun.grab_armed = true -- a new press: one grab attempt once the game confirms the attack
        end
        if fun.grab_armed and attack_pressed() then
            fun.grab_armed = false
            local reach = if R.grab_reach ~= nil then R.grab_reach.value else 120
            local h = aim_hit(reach, L.vehicle(me) or me)
            local e = h and h.entity
            if e ~= nil and e ~= me and e ~= L.vehicle(me) and L.exists(e) then
                local x, y, z = L.coords(e)
                local cx, cy, cz = cam_ray()
                if x ~= nil and cx ~= nil then
                    fun.grab = e
                    fun.grab_dist = math.clamp(dist3(x, y, z, cx, cy, cz), 4, 14)
                end
            end
        end
    end
    if not held then
        fun.grab_armed = false
    end
    fun.r2_was = held
end

----------------------------------------------------------------------------- melee

local melee = { logs = {}, cands = {} :: { string }, at = -1 }

local function melee_tick(me: string, w: number)
    if not is_melee_or_unarmed(w) then
        return
    end
    local px, py, pz = L.coords(me)
    if px == nil then
        return
    end
    -- who is close enough to be hit: refreshed 6 times a second, not every tick
    local now = L.time()
    if now - melee.at >= 0.15 then
        melee.at = now
        local cands = {}
        local okt, t = pcall(vise.native.call, "PED::GET_MELEE_TARGET_FOR_PED", "h->h", me)
        if okt and L.handle_ok(t) then
            table.insert(cands, t)
        end
        for _, e in ipairs(nearby_peds(me)) do
            if #cands >= 8 then
                break
            end
            local x, y, z = L.coords(e)
            if x ~= nil and dist3(px, py, pz, x, y, z) < 3.5 and table.find(cands, e) == nil then
                table.insert(cands, e)
            end
        end
        if R.super_punch.value == true then
            local my_veh = L.vehicle(me)
            for _, v in ipairs(nearby_vehicles(me)) do
                if #cands >= 12 then
                    break
                end
                local x, y, z = L.coords(v)
                if v ~= my_veh and x ~= nil and dist3(px, py, pz, x, y, z) < 5 then
                    table.insert(cands, v)
                end
            end
        end
        melee.cands = cands
    end
    for _, e in ipairs(melee.cands) do
        local okd, hit = pcall(vise.native.call, "ENTITY::HAS_ENTITY_BEEN_DAMAGED_BY_ENTITY", "h,h,b,b->b", e, me, true, false)
        if e ~= me and okd and hit == true then
            pcall(vise.native.call, "ENTITY::CLEAR_ENTITY_LAST_DAMAGE_ENTITY", "h->", e)
            local x, y, z = L.coords(e)
            if x ~= nil then
                local dx, dy = x - px, y - py
                local d = math.max(0.1, math.sqrt(dx * dx + dy * dy))
                dx, dy = dx / d, dy / d
                if R.one_hit_melee.value == true and is_ped(e) then
                    kill(e, me)
                end
                if R.super_punch.value == true then
                    local p = R.punch_power.value or 3
                    push(e, dx * p * 8, dy * p * 8, p * 3)
                end
                if R.explosive_punch.value == true then
                    -- no owner-immune explosion native exists: put the blast 2 m past the victim (about
                    -- 3 m from you) and keep it small, so it throws them and not you
                    explode(x + dx * 2.0, y + dy * 2.0, z, 0, 0.4, true, false, 0.3)
                end
                log_every(melee.logs, "hit", 5, "weap melee hit at " .. handle_id(e))
            end
        end
    end
end

----------------------------------------------------------------------------- shots

local shot = { was = false, next = 0 }

-- The muzzle: the weapon object in your hands, else in front of your chest.
local function muzzle(me: string): (number?, number, number)
    local okw, wobj = pcall(vise.native.call, "WEAPON::GET_CURRENT_PED_WEAPON_ENTITY_INDEX", "h,i32->h", me, 0)
    if okw and L.handle_ok(wobj) then
        local x, y, z = L.coords(wobj)
        if x ~= nil then
            return x, y, z
        end
    end
    local px, py, pz = L.coords(me)
    local _cx, _cy, _cz, fx, fy = cam_ray()
    if px == nil or _cx == nil then
        return nil, 0, 0
    end
    return px + fx * 0.8, py + fy * 0.8, pz + 0.5
end

-- Bullets > Forcefield bullets: peds and vehicles within 8 m of the hit are thrown away from it, no blast.
local function forcefield_at(me: string, x: number, y: number, z: number)
    local my_veh = L.vehicle(me)
    local list = {}
    for _, e in ipairs(nearby_peds(me)) do
        table.insert(list, e)
    end
    for _, v in ipairs(nearby_vehicles(me)) do
        table.insert(list, v)
    end
    local n = 0
    for _, e in ipairs(list) do
        if n >= 16 then
            break
        end
        if e ~= me and e ~= my_veh and not menu_entity(e) then
            local ex, ey, ez = L.coords(e)
            if ex ~= nil then
                local dx, dy, dz = ex - x, ey - y, ez - z
                local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                if d < 8 then
                    n += 1
                    local f = (8 - d) / 8 * 18 + 6
                    local inv = 1 / math.max(0.3, d)
                    set_velocity(e, dx * inv * f, dy * inv * f, math.max(dz * inv * f, 0) + 5)
                    if is_ped(e) then
                        push(e, dx * inv * f, dy * inv * f, 6)
                    end
                end
            end
        end
    end
end

-- One shot of the player's own gun: the impact effects of Bullets and Fun guns.
local function on_shot(me: string, weapon: number)
    local now = L.time()
    local need_hit = R.explosive.value ~= 1 or R.teleport_gun.value == true or R.black_hole.value == true
        or R.shoot_peds.value ~= 1 or R.one_shot.value == true or R.fire_ammo.value == true
        or R.bullet_type.value ~= 1 or R.forcefield.value == true or Modes.wants_hit()
    local hit = nil
    if need_hit then
        hit = aim_hit(400, L.vehicle(me) or me)
    end
    local px, py, pz = L.coords(me)
    -- Bullets > Bullet type: a projectile of that weapon from the muzzle to the aim point, with your shot
    local bt = BULLET_TYPES[R.bullet_type.value or 1]
    -- (only for a shot you fire yourself: the projectile never counts as a new shot)
    if bt ~= nil and bt[2] ~= 0 and is_gun(weapon) and weapon_valid(bt[2]) and (attack_pressed() or r2_held()) then
        local cx0, cy0, cz0, fx0, fy0, fz0 = cam_ray()
        local sx, sy, sz = muzzle(me)
        if cx0 ~= nil and sx ~= nil then
            local tx, ty, tz = cx0 + fx0 * 300, cy0 + fy0 * 300, cz0 + fz0 * 300
            if hit ~= nil and hit.hit then
                tx, ty, tz = hit.x, hit.y, hit.z
            end
            local dx, dy, dz = tx - sx, ty - sy, tz - sz
            local len = math.max(0.001, math.sqrt(dx * dx + dy * dy + dz * dz))
            pcall(vise.native.call, "MISC::SHOOT_SINGLE_BULLET_BETWEEN_COORDS", "v3,v3,i32,b,u32,h,b,f32,b->",
                sx + dx / len * 1.2, sy + dy / len * 1.2, sz + dz / len * 1.2, tx, ty, tz, 100, true, bt[2], me, true, 200.0, false)
        end
    end
    if hit ~= nil and hit.hit and px ~= nil then
        local far = dist3(px, py, pz, hit.x, hit.y, hit.z)
        if R.one_shot.value == true and hit.entity ~= nil and hit.entity ~= me and is_ped(hit.entity) then
            kill(hit.entity, me)
        end
        local ex = EXPLOSIONS[R.explosive.value or 1]
        if ex[2] >= 0 and far > 3 then
            local size = K.EXPLOSION_SIZE[R.exp_size.value or 1] or 1
            explode(hit.x, hit.y, hit.z, ex[2], (ex[3] or 1.0) * size, true, false, 1.0)
        end
        if R.fire_ammo.value == true and far > 2.5 then
            local e = hit.entity
            if e ~= nil and e ~= me and is_ped(e) then
                pcall(vise.native.call, "FIRE::START_ENTITY_FIRE", "h,f32,i32,i32->", e, 0.0, 0, 0)
            end
            Modes.fire_at(hit.x, hit.y, hit.z)
        end
        if R.forcefield.value == true then
            forcefield_at(me, hit.x, hit.y, hit.z)
        end
        if R.black_hole.value == true then
            -- one black hole (shared variable): with the fun section installed the shot moves
            -- Fun Menu > Black hole; this section's own pull runs only without it. Black hole distance:
            -- the hole goes at the hit point, at most that far from you along your aim.
            local hx, hy, hz = hit.x, hit.y, hit.z
            local maxd = if R.hole_dist ~= nil then R.hole_dist.value else 25
            if far > maxd then
                local k = maxd / far
                hx, hy, hz = px + (hit.x - px) * k, py + (hit.y - py) * k, pz + (hit.z - pz) * k
            end
            local lf = (L :: any).fun
            local moved = false
            if type(lf) == "table" and type(lf.move_black_hole) == "function" then
                local okm, res = pcall(lf.move_black_hole, hx, hy, hz)
                moved = okm and res == true
            end
            if moved then
                fun.hole = nil
            else
                fun.hole = { hx, hy, hz }
                fun.hole_at = -1
            end
        end
        -- 1 m back toward you along the aim line, so a spawn / teleport is not put inside a wall
        local bx, by, bz = hit.x, hit.y, hit.z
        local _cx, _cy, _cz, fx, fy, fz = cam_ray()
        if _cx ~= nil then
            bx, by, bz = hit.x - fx, hit.y - fy, hit.z - fz
        end
        local ped_pick = SHOOT_PEDS[R.shoot_peds.value or 1]
        if ped_pick ~= nil and ped_pick[2] ~= "" and not L.job_running("Shoot peds") then
            local heading = L.heading(me) or 0
            L.run("Shoot peds", shoot_ped_job, ped_pick[2], bx, by, bz, heading + math.pi)
        end
        if R.teleport_gun.value == true and now >= fun.next_tp and far > 2 then
            fun.next_tp = now + 0.6
            teleport_to(me, bx, by, bz)
        end
    end
    if R.shoot_vehicles.value == true and not L.job_running("Shoot vehicles") then
        L.run("Shoot vehicles", shoot_vehicle_job)
    end
    if R.silent.value == true and is_gun(weapon) then
        if pick_target(aim_cone(true)) then
            silent_shot(me, weapon)
        end
    end
    Modes.on_shot(me, weapon, hit)
end

-- foot: on foot this tick (R2 accelerates a vehicle). The game's attack control, not the raw trigger,
-- so nothing fires in the pause menu, the phone, a cutscene or another window.
local function rapid_fire_tick(me: string, weapon: number, foot: boolean)
    if not foot or not is_gun(weapon) or L.is_open() or not attack_pressed() then
        return
    end
    local now = L.time()
    if now < fun.next_rapid then
        return
    end
    -- launchers: 5 a second (30 rockets a second would flood the game's explosion and projectile pools)
    local w = BY_HASH[weapon]
    fun.next_rapid = now + (if w ~= nil and w.cls == 8 then 0.2 else 0.033)
    local cx, cy, cz, fx, fy, fz = cam_ray()
    if cx == nil then
        return
    end
    local sx, sy, sz = nil, nil, nil
    local okw, wobj = pcall(vise.native.call, "WEAPON::GET_CURRENT_PED_WEAPON_ENTITY_INDEX", "h,i32->h", me, 0)
    if okw and L.handle_ok(wobj) then
        sx, sy, sz = L.coords(wobj)
    end
    if sx == nil then
        local px, py, pz = L.coords(me)
        if px == nil then
            return
        end
        sx, sy, sz = px + fx * 0.8, py + fy * 0.8, pz + 0.5
    end
    -- one synchronous line probe every 0.1 s at most (not one per extra bullet)
    if now - fun.rapid_hit_at >= 0.1 then
        fun.rapid_hit_at = now
        fun.rapid_hit = aim_hit(400, me)
    end
    local hit = fun.rapid_hit
    local tx, ty, tz = cx + fx * 400, cy + fy * 400, cz + fz * 400
    if hit ~= nil then
        tx, ty, tz = hit.x, hit.y, hit.z
    end
    -- start a little in front of the gun so the bullet does not hit your own hands
    local dx, dy, dz = tx - sx, ty - sy, tz - sz
    local len = math.max(0.001, math.sqrt(dx * dx + dy * dy + dz * dz))
    sx, sy, sz = sx + dx / len * 0.5, sy + dy / len * 0.5, sz + dz / len * 0.5
    pcall(vise.native.call, "MISC::SHOOT_SINGLE_BULLET_BETWEEN_COORDS", "v3,v3,i32,b,u32,h,b,f32,b->",
        sx, sy, sz, tx, ty, tz, 40, true, weapon, me, true, 300.0, false)
end

local function shoot_anywhere_tick(me: string)
    if L.is_open() then
        return
    end
    pcall(vise.native.call, "PAD::ENABLE_CONTROL_ACTION", "i32,u32,b->", 0, K.CTRL_ATTACK, true)
    pcall(vise.native.call, "PAD::ENABLE_CONTROL_ACTION", "i32,u32,b->", 0, K.CTRL_AIM, true)
    local now = L.time()
    if now >= fun.next_sel then
        fun.next_sel = now + 0.5
        pcall(vise.native.call, "WEAPON::_ENABLE_WEAPON_SELECTION_FOR_PED", "h,b->", me, true)
    end
end

----------------------------------------------------------------------------- section tick

local function any_on(...: any): boolean
    for i = 1, select("#", ...) do
        local r = select(i, ...)
        if r ~= nil and (r.value == true or (r.kind == "list" and r.value ~= 1)) then
            return true
        end
    end
    return false
end

local function guarded(key: string, fn: (...any) -> (), ...: any)
    local ok, err = pcall(fn, ...)
    if not ok then
        L.log_once("weap.tick." .. key, "weapon: " .. key .. " failed: " .. L.err_text(err))
    end
end

-- L2 / right mouse button (window in front) or the game's aim control; on foot only (L2 brakes a vehicle).
local function aiming_now(foot: boolean): boolean
    if not foot then
        return false
    end
    if input_down("LT", 0x02) then
        return true
    end
    local ok, a = pcall(vise.native.call, "PAD::IS_CONTROL_PRESSED", "i32,u32->b", 0, K.CTRL_AIM)
    return ok and a == true
end

----------------------------------------------------------------------------- hurt protected peds

-- Fun guns > Hurt protected peds / Story characters too: peds the game made undamageable become damageable
-- (ENTITY::SET_ENTITY_CAN_BE_DAMAGED); every one changed is remembered and put back when switched off.
local hurt = { changed = {} :: { [string]: boolean }, at = 0 }

local function hurt_restore(story_only: boolean)
    for e, story in pairs(hurt.changed) do
        if not story_only or story then
            if L.exists(e) then
                pcall(vise.native.call, "ENTITY::SET_ENTITY_CAN_BE_DAMAGED", "h,b->", e, false)
            end
            hurt.changed[e] = nil
        end
    end
end

local function hurt_tick(me: string)
    local now = L.time()
    if now < hurt.at then
        return
    end
    hurt.at = now + 1.0
    local story_ok = R.hurt_story ~= nil and R.hurt_story.value == true
    local mate = partner()
    local n = 0
    for _, e in ipairs(nearby_peds(me)) do
        if n >= 32 then
            break
        end
        n += 1
        if e ~= me and hurt.changed[e] == nil and not menu_entity(e) then
            local okd, can = pcall(vise.native.call, "ENTITY::GET_ENTITY_CAN_BE_DAMAGED", "h->b", e)
            if okd and can == false then
                local okpl, pl = pcall(vise.native.call, "PED::IS_PED_A_PLAYER", "h->b", e)
                -- story / scene peds: population type outside 1-5 (ambient), as self_possess.luau and
                -- Kerosene sandbox notes do; IS_ENTITY_A_MISSION_ENTITY is true for every ambient ped on 1.0.2.1
                local okt, pop = pcall(vise.native.call, "ENTITY::GET_ENTITY_POPULATION_TYPE", "h->u32", e)
                local story = e == mate or not okt or type(pop) ~= "number" or pop < 1 or pop > 5
                if not (okpl and pl == true) and (story_ok or not story) then
                    pcall(vise.native.call, "ENTITY::SET_ENTITY_CAN_BE_DAMAGED", "h,b->", e, true)
                    hurt.changed[e] = story
                    if story then
                        L.log("hurt protected: story character " .. handle_id(e) .. " can be killed")
                    else
                        log_every(aim.logs, "hurt", 5, "hurt protected: ped " .. handle_id(e) .. " unlocked")
                    end
                end
            end
        end
    end
    -- forget the ones that are gone
    for e in pairs(hurt.changed) do
        if not L.exists(e) then
            hurt.changed[e] = nil
        end
    end
end

-- Bullets > No explosion camera shake: an explosion within 80 m stops the gameplay camera shake.
local function no_shake_tick(me: string)
    local x, y, z = L.coords(me)
    if x == nil then
        return
    end
    local ok, near = pcall(vise.native.call, "FIRE::IS_EXPLOSION_IN_SPHERE", "i32,v3,f32->b", -1, x, y, z, 80.0)
    if ok and near == true then
        pcall(vise.native.call, "CAMERA::STOP_GAMEPLAY_CAM_SHAKING", "b->", true)
    end
end

local function weapon_tick(_dt: number)
    if R.aimbot == nil then
        return
    end
    local shots = any_on(R.explosive, R.teleport_gun, R.shoot_vehicles, R.black_hole, R.shoot_peds, R.one_shot, R.silent,
        R.fire_ammo, R.bullet_type, R.forcefield) or Modes.wants_hit() or any_on(R.firework_muzzle, R.guided)
    local aimers = any_on(R.aimbot, R.silent)
    local others = any_on(R.no_recoil, R.no_sway, R.rapid_fire, R.gravity_gun, R.shoot_anywhere, R.super_punch,
        R.explosive_punch, R.one_hit_melee, R.hurt_protected, R.no_exp_shake)
    local modes = Modes.active()
    if not shots and not aimers and not others and not modes and fun.hole == nil and #aim.knock == 0 then
        return
    end
    local me = L.ped()
    if me == nil then
        shot.was = false
        aim.target = nil
        fun.grab = nil
        Modes.idle()
        return
    end
    if not fun.restored then
        -- after a hot reload: the core kept the spawns it tracks; take them back under our caps
        fun.restored = true
        fun.shot_vehs = L.tracked("weap_shootveh")
        fun.shot_peds = L.tracked("weap_shootped")
        Modes.restore()
    end
    if dmg_ped ~= me and any_on(R.one_shot, R.one_hit_melee) then
        -- a new ped (swap, respawn), or the row went on while there was no ped
        apply_damage_mods(me)
    end
    local weapon = held_weapon(me)
    local now = L.time()
    local foot = on_foot(me)

    if aimers then
        guarded("scan", scan_targets, me)
        if R.aimbot.value == true and not L.is_open() and is_gun(weapon) and aiming_now(foot) then
            if aim.target == nil or not L.exists(aim.target) or entity_dead(aim.target) or now >= aim.pick_at then
                aim.pick_at = now + 0.1
                pick_target(aim_cone(false))
            else
                local x, y, z = L.coords(aim.target)
                if x ~= nil then
                    aim.tx, aim.ty, aim.tz = x, y, z + (if R.aim_at.value == 2 then K.BODY_UP else K.HEAD_UP)
                end
            end
            guarded("snap", snap_camera)
        elseif R.silent.value ~= true then
            aim.target = nil
        end
    end
    knock_tick()

    local okshoot, shooting = pcall(vise.native.call, "PED::IS_PED_SHOOTING", "h->b", me)
    local firing = okshoot and shooting == true
    if shots and firing and now >= shot.next then
        shot.next = now + 0.08
        guarded("shot", on_shot, me, weapon)
    end
    shot.was = firing

    if R.no_recoil.value == true then
        -- on foot only: in a vehicle the camera follows the road and must not be held down
        local recoil_on = foot and not L.is_open() and is_gun(weapon) and (firing or attack_pressed())
        guarded("recoil", no_recoil_tick, recoil_on)
    end
    if R.no_sway.value == true and (aiming_now(foot) or (foot and firing)) then
        guarded("sway", no_sway_tick)
    elseif sway.zeroed then
        sway_restore()
    end
    if R.rapid_fire.value == true then
        guarded("rapid", rapid_fire_tick, me, weapon, foot)
    end
    if R.gravity_gun.value == true then
        guarded("gravity", gravity_gun_tick, me, foot)
    end
    if R.black_hole.value == true then
        guarded("hole", black_hole_tick, me)
    end
    if R.shoot_anywhere.value == true then
        guarded("anywhere", shoot_anywhere_tick, me)
    end
    if any_on(R.super_punch, R.explosive_punch, R.one_hit_melee) then
        guarded("melee", melee_tick, me, weapon)
    end
    if R.hurt_protected.value == true then
        guarded("hurt", hurt_tick, me)
    end
    if R.no_exp_shake.value == true then
        guarded("shake", no_shake_tick, me)
    end
    if modes then
        guarded("modes", Modes.tick, me, weapon, foot, aiming_now(foot), firing)
    end
end

----------------------------------------------------------------------------- inventory (v0.7 rows)

-- Every weapon of the table and the hidden extras (no unarmed variants), for loadouts and owned lists.
local function all_weapons(): { Weapon }
    local all = {}
    for _, w in ipairs(WEAPONS) do
        table.insert(all, w)
    end
    for _, w in ipairs(EXTRAS) do
        if string.sub(w.name, 1, 7) ~= "Unarmed" then
            table.insert(all, w)
        end
    end
    return all
end

local function reset_owned_job()
    local ped = L.ped()
    if ped == nil then
        L.notify(tr("Not possible right now"))
        return
    end
    local kept = held_weapon(ped)
    local removed, still = 0, 0
    for i, h in ipairs(table.clone(given)) do
        if carrying(ped, h) then
            remove_carried(ped, h)
        end
        if owned(ped, h) then
            still += 1
        else
            removed += 1
        end
        if i % 4 == 0 then
            L.wait(0)
        end
    end
    table.clear(given)
    save_given()
    if armed(kept) and carrying(ped, kept) then
        equip(ped, kept)
    end
    L.log(string.format("weap reset owned: %d removed, %d still owned (stored copies)", removed, still))
    local text = tr("Owned weapons removed: ") .. tostring(removed)
    if still > 0 then
        text ..= " (" .. tostring(still) .. tr(" still in storage") .. ")"
    end
    L.notify(text)
end

-- Inventory > Next carried gun. With Carry every gun on, stored guns are in the cycle too (brought onto you,
-- swapping with a holster gun, as Give weapon does): the PC body has fixed carry places (Kerosene
-- src/carry.cpp: raising the game's carry limits adds no places).
local function next_gun_job()
    local ped = L.ped()
    if ped == nil then
        L.notify(tr("Not possible right now"))
        return
    end
    local every = R.carry_all ~= nil and R.carry_all.value == true
    local cur = held_weapon(ped)
    local list = {}
    for i, w in ipairs(WEAPONS) do
        local h = give_hash(w)
        if h ~= nil and is_gun(h) and (carrying(ped, h) or (every and has_got(ped, h))) then
            table.insert(list, { h = h, name = w.name })
        end
        if i % 24 == 0 then
            L.wait(0)
        end
    end
    if #list == 0 then
        L.notify(tr("No owned weapons on this character"))
        return
    end
    local idx = 0
    for i, e in ipairs(list) do
        if e.h == cur then
            idx = i
            break
        end
    end
    local nxt = list[idx % #list + 1]
    if carrying(ped, nxt.h) then
        equip(ped, nxt.h)
    else
        local _, text = give_weapon(ped, nxt.h, nxt.name)
        L.menu_notice(text, 2)
    end
    L.log("weap next gun " .. hex(cur) .. " -> " .. hex(nxt.h))
    L.menu_notice(nxt.name, 2)
end

local function ped_model(ped: string): string?
    local ok, m = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", ped)
    if ok and type(m) == "string" then
        return norm64(m)
    end
    return nil
end

local function save_loadout_job()
    if L.job_running("Restore loadout") then
        L.notify(tr("Save loadout: Restore loadout is still running"))
        return
    end
    local ped = L.ped()
    if ped == nil then
        L.notify(tr("Not possible right now"))
        return
    end
    local list = {}
    for i, w in ipairs(all_weapons()) do
        local h = give_hash(w)
        if h ~= nil and owned(ped, h) then
            table.insert(list, h)
        end
        if i % 24 == 0 then
            L.wait(0)
        end
    end
    if #list == 0 then
        L.notify(tr("Save loadout: no weapons owned, the saved set is kept"))
        return
    end
    pcall(L.store_set, K.LOADOUT_KEY, { m = ped_model(ped), w = list })
    L.notify(string.format(tr("Loadout saved: %d weapons"), #list))
end

local function restore_loadout_job()
    local ped = L.ped()
    if ped == nil then
        L.notify(tr("Not possible right now"))
        return
    end
    local okg, t = pcall(L.store_get, K.LOADOUT_KEY)
    if not okg or type(t) ~= "table" or type(t.w) ~= "table" or #t.w == 0 then
        L.notify(tr("Restore loadout: save one first"))
        return
    end
    if type(t.m) == "string" and t.m ~= ped_model(ped) then
        L.notify(tr("Restore loadout: it belongs to another character, switch back first"))
        return
    end
    local hand = held_weapon(ped)
    local n = 0
    for i, h in ipairs(t.w) do
        if type(h) == "number" and weapon_valid(h) and not owned(ped, h) then
            -- a free place on the body first, else into storage (never swaps out what you carry)
            local placed = give_item(ped, h, K.FIT_KEEP) and wait_until(30, function(): boolean
                return owned(ped, h)
            end)
            if not placed then
                placed = give_item(ped, h, K.FIT_STORE) and wait_until(30, function(): boolean
                    return has_got(ped, h)
                end)
            end
            if placed then
                n += 1
                fill_ammo(ped, h)
            end
        end
        if i % 2 == 0 then
            L.wait(0)
        end
        if i > 160 then
            break
        end
    end
    if armed(hand) and carrying(ped, hand) then
        equip(ped, hand)
    end
    L.notify(string.format(tr("Loadout restored: %d given"), n))
end

-- The parachute item: the first of these names the game accepts as a weapon (the PS5 gives its own item;
-- the PC name is not in the menu image).
K.PARACHUTE_NAMES = { "weaponspec_parachute", "weapon_parachute", "gadget_parachute", "weaponspec_gadget_parachute", "weaponspec_parachute_default" }
local chute = { h = nil :: number?, tried = false, at = 0, misses = 0 }
K.CHUTE_MAX_MISSES = 3 -- Infinite parachutes: gives in a row the game never shows as owned, then it stops

local function parachute_hash(): number?
    if chute.tried then
        return chute.h
    end
    chute.tried = true
    for _, n in ipairs(K.PARACHUTE_NAMES) do
        local ok, h = pcall(vise.joaat, n)
        if ok and type(h) == "number" and weapon_valid(h) then
            chute.h = h
            L.log("weapon: parachute item " .. n .. " = 0x" .. hex(h))
            break
        end
    end
    if chute.h == nil then
        L.log("weapon: no parachute item name accepted by this build")
    end
    return chute.h
end

-- Gives a parachute if you have none. Returns "given", "have" or "none".
local function give_parachute(ped: string): string
    local h = parachute_hash()
    if h == nil then
        return "none"
    end
    if owned(ped, h) then
        return "have"
    end
    if give_item(ped, h, K.FIT_KEEP) then
        return "given"
    end
    give_item(ped, h, K.FIT_STORE)
    return "given"
end

----------------------------------------------------------------------------- weapon editor (held gun / guards / ped)

local editor = {
    mode = "held", -- "held", "guards" or "ped"
    ped = nil :: string?,
    weapon = 0,
    target = nil :: string?,
    warned = false,
    at = 0,
    inf = {} :: { [string]: boolean }, -- peds given infinite ammo by "Infinite ammo (guards & peds)"
    inf_at = 0,
}

local function shared_list(name: string): { string }
    local f = if type(L.shared) == "table" then L.shared[name] else nil
    if type(f) == "function" then
        local ok, list = pcall(f)
        if ok and type(list) == "table" then
            return list
        end
    end
    return {}
end

local function shared_one(name: string): string?
    local f = if type(L.shared) == "table" then L.shared[name] else nil
    if type(f) == "function" then
        local ok, h = pcall(f)
        if ok and L.handle_ok(h) then
            return h
        end
    end
    return nil
end

-- The peds whose gun the editor works on (held: you).
local function editor_targets(): { string }
    if editor.mode == "guards" then
        local guards = {}
        for _, g in ipairs(shared_list("bodyguards")) do
            if L.exists(g) then
                table.insert(guards, g)
            end
        end
        local pick = if R.ed_guard ~= nil then R.ed_guard.value else 1
        if pick <= 1 then
            return guards
        end
        local g = guards[pick - 1]
        return if g ~= nil then { g } else {}
    elseif editor.mode == "ped" then
        local p = editor.ped
        if p ~= nil and L.exists(p) then
            return { p }
        end
        return {}
    end
    local me = L.ped()
    return if me ~= nil then { me } else {}
end

local function editor_read()
    local list = editor_targets()
    editor.target = list[1]
    editor.weapon = if editor.target ~= nil then held_weapon(editor.target :: string) else 0
end

-- Gives a weapon to a ped (job): a free place first, else in place of one of that kind; in hand, full ammo.
local function give_to_ped(ped: string, h: number): boolean
    if carrying(ped, h) then
        equip(ped, h)
        fill_ammo(ped, h)
        return true
    end
    if not give_item(ped, h, K.FIT_KEEP) then
        return false
    end
    local on = wait_until(30, function(): boolean
        return carrying(ped, h)
    end)
    if not on then
        give_item(ped, h, K.FIT_SWAP_REMOVE)
        on = wait_until(45, function(): boolean
            return carrying(ped, h)
        end)
    end
    if on then
        equip(ped, h)
        fill_ammo(ped, h)
    end
    return on
end

----------------------------------------------------------------------------- weapon parts (object level)

-- Parts of the gun in a ped's hands, fitted on its weapon object (WEAPON::*_WEAPON_OBJECT_COMPONENT*), not
-- in the game's item inventory (v0.7 does inventory transactions; PC has no native for those). Object-level
-- parts may be dropped when the gun is holstered: the player's are fitted again when the gun is drawn.
-- ABI (VISE re-deep explosions-radio-weapons-1.0.2.1.md section 3.5, ragetools-pr-patches.json):
--   _GET_MODIFICATIONS_OF_WEAPON_ITEM (0xEA6BBD45D8A1E164): u32 weapon item hash, out cell that gets a pointer
--     to a script array of every valid part (u32 count at +0x08, element size at +0x10, elements from +0x28;
--     freed at the next wait, so it is copied at once, as vehicle_shared.read_array does);
--   _ADD_WEAPON_OBJECT_COMPONENTS (0x7EB4D8252084C7E1, verified "h,u64->b"): object, pointer to a script array
--     of u32 part hashes in the same layout (built here in a Luau buffer passed as buf: VISE hands the native a
--     16-byte aligned pointer to it), with the element size the game's own array used;
--   _REMOVE_WEAPON_OBJECT_COMPONENT (0x097C22FBD51D88D4, "h,u32->b"), _IS_WEAPON_MOD_ON_WEAPON_OBJECT
--     (0x0BBE7D0D80981DB3, "h,u32->b").
-- Not checked in game. There is no slot native with a known ABI, so parts are not grouped by slot: Max out
-- adds every part in the game's order and the slot keeps the last one fitted.
local WP = {
    weapon = 0, -- weapon the part rows were built for
    target = nil :: string?,
    list = {} :: { number }, -- the gun's parts, game order (at most 128)
    names = {} :: { [number]: string },
    es = 4, -- element size of the game's own part array (mirrored when the menu builds one)
    rows = {} :: { any },
    on = {} :: { [number]: boolean },
    on_at = 0,
    state = "", -- "", "reading", "none", "fail"
    building = false,
    fitted = {} :: { [number]: any }, -- player's weapon hash -> parts on it after the menu fitted some
    fitted_n = 0,
    obj = nil :: string?, -- the player's weapon object the re-apply tick saw last
    retry = 0,
    tick_at = 0,
    log_at = 0,
    label_buf = buffer.create(256),
}

-- The weapon object in the ped's hands, or nil.
function WP.object(ped: string): string?
    local ok, o = pcall(vise.native.call, "WEAPON::GET_CURRENT_PED_WEAPON_ENTITY_INDEX", "h,i32->h", ped, 0)
    if ok and L.handle_ok(o) and L.exists(o) then
        return o
    end
    return nil
end

-- Every part the game lists for weapon item `w` (nil: could not be read).
function WP.mods(w: number): { number }?
    if type(vise.memory) ~= "table" or type(vise.memory.read) ~= "function" then
        return nil
    end
    local out = buffer.create(16)
    local ok, got = pcall(vise.native.call, "WEAPON::_GET_MODIFICATIONS_OF_WEAPON_ITEM", "u32,buf->b", w, out)
    if not ok then
        L.log_once("wp_mods_err", "weapon parts: mod list failed: " .. L.err_text(got))
        return nil
    end
    local addr = buffer.readu32(out, 4) * 4294967296 + buffer.readu32(out, 0)
    if addr < 65536 then
        return if got == true then {} else nil
    end
    local okh, head = pcall(vise.memory.read, addr, 0x28)
    if not okh or head == nil then
        return nil
    end
    local n = buffer.readu32(head, 0x08)
    local es = buffer.readu32(head, 0x10)
    if n == 0 then
        return {}
    end
    if n > 65536 or (es ~= 4 and es ~= 8) then
        L.log_once("wp_mods_layout", string.format("weapon parts: unexpected script array (count %d, size %d)", n, es))
        return nil
    end
    if n > 128 then
        L.log_once("wp_mods_cut", string.format("weapon parts: %d parts cut to 128", n))
        n = 128
    end
    local okb, body = pcall(vise.memory.read, addr + 0x28, n * es)
    if not okb or body == nil then
        return nil
    end
    WP.es = es
    local res, seen = {}, {}
    for i = 0, n - 1 do
        local h = buffer.readu32(body, i * es)
        if h ~= 0 and not seen[h] then
            seen[h] = true
            table.insert(res, h)
        end
    end
    return res
end

-- Fits `parts` (in order) to a weapon object in one call.
function WP.add(obj: string, parts: { number }): boolean
    local n = #parts
    if n == 0 then
        return false
    end
    local es = WP.es
    local arr = buffer.create(0x28 + n * es)
    buffer.writeu32(arr, 0x08, n)
    buffer.writeu32(arr, 0x10, es)
    for i, h in ipairs(parts) do
        buffer.writeu32(arr, 0x28 + (i - 1) * es, h)
    end
    local ok, r = pcall(vise.native.call, "WEAPON::_ADD_WEAPON_OBJECT_COMPONENTS", "h,buf->b", obj, arr)
    if not ok then
        L.log_once("wp_add_err", "weapon parts: add failed: " .. L.err_text(r))
        return false
    end
    return r == true
end

function WP.remove(obj: string, h: number): boolean
    local ok, r = pcall(vise.native.call, "WEAPON::_REMOVE_WEAPON_OBJECT_COMPONENT", "h,u32->b", obj, h)
    return ok and r == true
end

function WP.is_on(obj: string, h: number): boolean
    local ok, r = pcall(vise.native.call, "WEAPON::_IS_WEAPON_MOD_ON_WEAPON_OBJECT", "h,u32->b", obj, h)
    return ok and r == true
end

-- The game's words for a part when its hash is also a text label, else "Part <hash>".
function WP.name(h: number): string
    local c = WP.names[h]
    if c ~= nil then
        return c
    end
    local name = "Part " .. hex(h)
    local ok, n = pcall(vise.native.call, "VISE::_GET_TEXT_LABEL", "u32,buf,i32->i32", h, WP.label_buf, 256)
    if ok and type(n) == "number" and n > 0 and n < 256 then
        name = buffer.readstring(WP.label_buf, 0, n)
    end
    WP.names[h] = name
    return name
end

function WP.is_gold(h: number): boolean
    return string.find(string.lower(WP.name(h)), "gold", 1, true) ~= nil
end

-- Remembers which of `mods` are on the player's gun `w` now (re-fitted when it is drawn again).
function WP.remember(w: number, obj: string, mods: { number })
    local on = {}
    for _, h in ipairs(mods) do
        if WP.is_on(obj, h) then
            table.insert(on, h)
        end
    end
    if WP.fitted[w] == nil then
        if WP.fitted_n >= 16 then
            table.clear(WP.fitted)
            WP.fitted_n = 0
        end
        WP.fitted_n += 1
    end
    WP.fitted[w] = on
    WP.obj = obj
    WP.retry = 0
end

-- The guns of the editor's targets that hold weapon `w`, as { ped, object } pairs.
function WP.targets(w: number)
    local res = {}
    for _, ped in ipairs(editor_targets()) do
        if held_weapon(ped) == w then
            local obj = WP.object(ped)
            if obj ~= nil then
                table.insert(res, { ped, obj })
            end
        end
    end
    return res
end

function WP.refresh_on()
    table.clear(WP.on)
    local t = editor.target
    if t == nil or WP.weapon == 0 then
        return
    end
    local obj = WP.object(t)
    if obj == nil then
        return
    end
    for _, h in ipairs(WP.list) do
        if WP.is_on(obj, h) then
            WP.on[h] = true
        end
    end
end

-- Max out (job): every part in the game's order (the slot keeps the last one); gold parts (by their
-- name) only with `gold`, and last.
function WP.max_out(gold: boolean)
    local me = L.ped()
    local done, total, no_gold = 0, 0, false
    for _, ped in ipairs(editor_targets()) do
        local w = held_weapon(ped)
        if is_gun(w) then
            total += 1
            local mods = WP.mods(w)
            local obj = WP.object(ped)
            if mods ~= nil and #mods > 0 and obj ~= nil then
                local parts, golds = {}, {}
                for _, h in ipairs(mods) do
                    if WP.is_gold(h) then
                        table.insert(golds, h)
                    else
                        table.insert(parts, h)
                    end
                end
                if gold then
                    if #golds == 0 then
                        no_gold = true
                    end
                    table.move(golds, 1, #golds, #parts + 1, parts)
                end
                if WP.add(obj, parts) then
                    done += 1
                    if ped == me then
                        WP.remember(w, obj, mods)
                    end
                end
            end
        end
    end
    L.log(string.format("weap max out%s: %d/%d guns", if gold then " + gold" else "", done, total))
    WP.refresh_on()
    if total == 0 then
        L.notify(if editor.mode == "held" then tr("Hold a gun to edit it") else tr("No gun to edit in its hands"))
    elseif done == 0 then
        L.notify(tr("The game refused it"))
    elseif gold and no_gold then
        L.notify(tr("Maxed out (no gold part found for this gun)"))
    else
        L.notify(tr("Maxed out"))
    end
end

-- A part row: Cross fits the part, pressed again it comes off.
function WP.toggle(h: number)
    local me = L.ped()
    local n = 0
    local was_on = WP.on[h] == true
    for _, pair in ipairs(WP.targets(WP.weapon)) do
        local ped, obj = pair[1], pair[2]
        local ok = if was_on then WP.remove(obj, h) else WP.add(obj, { h })
        if ok then
            n += 1
        end
        if ped == me then
            WP.remember(WP.weapon, obj, WP.list)
        end
    end
    WP.refresh_on()
    if n == 0 then
        L.menu_notice(tr("The game refused it"), 3)
    end
end

-- Builds the part rows for the editor's gun (job: names are read a few per tick).
function WP.build(page: any)
    WP.building = true
    WP.weapon = editor.weapon
    WP.target = editor.target
    WP.state = "reading"
    for _, row in ipairs(WP.rows) do
        pcall(page.remove, page, row)
    end
    table.clear(WP.rows)
    table.clear(WP.on)
    local w = WP.weapon
    local mods = if is_gun(w) then WP.mods(w) else {}
    WP.list = mods or {}
    for i, h in ipairs(WP.list) do
        WP.name(h)
        if i % 16 == 0 then
            L.wait(0)
        end
    end
    do
        for i, h in ipairs(WP.list) do
            if i % 32 == 0 then
                L.wait(0)
            end
            local part = h
            local row = page:action({
                label = function(_row: any): string
                    return WP.name(part)
                end,
                id = "ed_part_" .. hex(part),
                instant = true,
                visible = function(_row: any): boolean
                    return WP.weapon == editor.weapon and editor.target ~= nil and is_gun(editor.weapon)
                end,
                value_text = function(_row: any): string
                    return if WP.on[part] then tr("On") else tr("Off")
                end,
                help = "Cross fits this part to the gun; pressed again it comes off. Fitted on the gun object: it may come off when the gun is holstered (yours are fitted again when you draw it).",
                on_select = function(_row: any)
                    WP.toggle(part)
                end,
            })
            table.insert(WP.rows, row)
        end
        WP.refresh_on()
        WP.on_at = L.time() + 2
        WP.state = if mods == nil then "fail" elseif #WP.list == 0 then "none" else ""
    end
    WP.building = false
end

-- Editor page tick: rebuild the part rows when the gun changes; re-read which parts are on every 2 s.
function WP.page_tick(page: any)
    if L.job_running("Weapon parts list") then
        return
    end
    -- a build that stopped on an error leaves the flag set: the next tick starts a new one
    WP.building = false
    if editor.weapon ~= WP.weapon or editor.target ~= WP.target then
        L.run("Weapon parts list", WP.build, page)
        return
    end
    local now = L.time()
    if now >= WP.on_at then
        WP.on_at = now + 2
        WP.refresh_on()
    end
end

-- Main tick: when the player draws a gun the menu fitted parts to, fit the ones that came off again.
function WP.tick()
    if WP.fitted_n == 0 then
        return
    end
    local now = L.time()
    if now < WP.tick_at then
        return
    end
    WP.tick_at = now + 0.5
    local me = L.ped()
    if me == nil then
        return
    end
    local obj = WP.object(me)
    if obj ~= WP.obj then
        WP.obj = obj
        WP.retry = 3
    end
    if obj == nil or WP.retry <= 0 then
        return
    end
    WP.retry -= 1
    local w = held_weapon(me)
    local parts = WP.fitted[w]
    if parts == nil then
        WP.retry = 0
        return
    end
    local missing = {}
    for _, h in ipairs(parts) do
        if not WP.is_on(obj, h) then
            table.insert(missing, h)
        end
    end
    if #missing == 0 then
        WP.retry = 0
        return
    end
    WP.add(obj, missing)
    log_every(WP, "log_at", 10, string.format("weap parts: %d fitted again on %s", #missing, hex(w)))
end

local function no_target_text(): string
    return if editor.mode == "held" then tr("Hold a gun to edit it") else tr("No such bodyguard / ped")
end

local function build_editor()
    local p = L.page("weap_editor", "Weapon Editor (held gun)", {
        on_open = function(page: any, param: any)
            editor.mode = "held"
            editor.ped = nil
            if param == 131072 or param == "guards" then
                editor.mode = "guards"
            elseif type(param) == "table" and L.handle_ok(param.ped) then
                editor.mode = "ped"
                editor.ped = param.ped
            elseif type(param) == "string" and param == "spooner" then
                editor.mode = "ped"
                editor.ped = shared_one("spooner_selected")
            elseif L.handle_ok(param) then
                editor.mode = "ped"
                editor.ped = param
            end
            page.title = if editor.mode == "guards" then "Weapon Editor (guards' guns)"
                elseif editor.mode == "ped" then "Weapon Editor (its gun)"
                else "Weapon Editor (held gun)"
            editor_read()
            editor.warned = false
            WP.on_at = 0
            if editor.mode == "held" and not is_gun(editor.weapon) then
                L.menu_notice(tr("Hold a gun to edit it"), 3)
            elseif editor.mode == "ped" and editor.target ~= nil and not armed(editor.weapon) then
                L.menu_notice(tr("No gun to edit in its hands"), 3)
            end
        end,
        on_tick = function(_dt: number, page: any)
            local now = L.time()
            if now < editor.at then
                return
            end
            editor.at = now + 0.25
            local before = editor.weapon
            editor_read()
            if editor.mode == "held" and before ~= editor.weapon and armed(before) and not editor.warned then
                editor.warned = true
                L.menu_notice(tr("Weapon changed: go back"), 4)
            end
            WP.page_tick(page)
        end,
    })
    local function guard_mode(): boolean
        return editor.mode == "guards"
    end
    local function other_mode(): boolean
        return editor.mode ~= "held"
    end
    local function has_gun(): boolean
        return editor.target ~= nil and is_gun(editor.weapon)
    end
    local guard_items = { "ALL BODYGUARDS" }
    for i = 1, 8 do
        table.insert(guard_items, tostring(i))
    end
    R.ed_guard = p:list({
        label = "Bodyguard",
        items = guard_items,
        default = 1,
        visible = guard_mode,
        icon_hash = 0xdd7c69a9,
        icon = icon(0xdd7c69a9),
        help = "Guard whose gun is edited: ALL BODYGUARDS or 1-8.",
        on_change = function(_i: number, _item: any, _row: any)
            editor_read()
        end,
    })
    p:input({
        label = "Give weapon (type name)",
        max = 48,
        placeholder = "Duke 1922",
        visible = other_mode,
        icon_hash = 0x66db6f9d,
        icon = icon(0x66db6f9d),
        help = "Gives the typed weapon to the guard / ped.",
        on_submit = function(text: string, _row: any)
            local h, name = find_typed(text)
            if h == nil then
                L.notify(tr("The game refused it") .. ": " .. tostring(text))
                return
            end
            local list = editor_targets()
            if #list == 0 then
                L.notify(tr("No such bodyguard / ped"))
                return
            end
            local n = 0
            for _, ped in ipairs(list) do
                if give_to_ped(ped, h :: number) then
                    n += 1
                end
            end
            L.log(string.format("guards given weapon %s: %d", hex(h), n))
            L.notify((name or weapon_name(h :: number)) .. ": " .. tostring(n) .. "/" .. tostring(#list))
            editor_read()
        end,
    })
    p:action({
        label = "Remove held weapon",
        visible = other_mode,
        icon_hash = 0x1524541f,
        icon = icon(0x1524541f),
        help = "Removes the held weapon of the guard / ped.",
        on_select = function(_row: any)
            local list = editor_targets()
            if #list == 0 then
                L.notify(tr("No such bodyguard / ped"))
                return
            end
            local n = 0
            for _, ped in ipairs(list) do
                local w = held_weapon(ped)
                if armed(w) and remove_carried(ped, w) then
                    n += 1
                end
            end
            L.notify(tr("Weapons removed: ") .. tostring(n))
            editor_read()
        end,
    })
    p:action({
        label = "Max ammo",
        id = "ed_max_ammo",
        instant = true,
        visible = other_mode,
        icon_hash = 0xfe258d61,
        icon = icon(0xfe258d61),
        help = "Max ammo for the guard / ped.",
        on_select = function(_row: any)
            local list = editor_targets()
            if #list == 0 then
                L.notify(tr("No such bodyguard / ped"))
                return
            end
            for _, ped in ipairs(list) do
                local w = held_weapon(ped)
                if armed(w) then
                    fill_ammo(ped, w)
                end
                pcall(vise.native.call, "WEAPON::_REFILL_AMMO_IN_CURRENT_PED_WEAPON", "h->b", ped)
            end
            L.notify(tr("Ammo refilled"))
        end,
    })
    R.ed_inf_ammo = p:toggle({
        label = "Infinite ammo (guards & peds)",
        default = false,
        visible = other_mode,
        icon_hash = 0x37ab69ac,
        icon = icon(0x37ab69ac),
        help = "Guards and peds never run out of ammo.",
        on_tick = function(_dt: number, _row: any)
            local now = L.time()
            if now < editor.inf_at then
                return
            end
            editor.inf_at = now + 1.0
            -- forget peds that are gone (the set stays as small as the guards / peds there are)
            for ped in pairs(editor.inf) do
                if not L.exists(ped) then
                    editor.inf[ped] = nil
                end
            end
            local list = {}
            for _, g in ipairs(shared_list("bodyguards")) do
                table.insert(list, g)
            end
            for _, sp in ipairs(shared_list("spooner_peds")) do
                table.insert(list, sp)
            end
            if editor.ped ~= nil then
                table.insert(list, editor.ped)
            end
            local n = 0
            for _, ped in ipairs(list) do
                n += 1
                if n > 48 then
                    break
                end
                if L.exists(ped) and ped ~= L.ped() then
                    pcall(vise.native.call, "WEAPON::_SET_PED_INFINITE_AMMO_ALL", "h,b->", ped, true)
                    editor.inf[ped] = true
                end
            end
        end,
        on_disable = function(_row: any)
            for ped in pairs(editor.inf) do
                if L.exists(ped) then
                    pcall(vise.native.call, "WEAPON::_SET_PED_INFINITE_AMMO_ALL", "h,b->", ped, false)
                end
            end
            table.clear(editor.inf)
        end,
    })
    p:info({
        label = function(_row: any): string
            if editor.target == nil then
                return no_target_text()
            end
            return if editor.mode == "held" then tr("Hold a gun to edit it") else tr("No gun to edit in its hands")
        end,
        id = "ed_no_gun",
        visible = function(_row: any): boolean
            return not has_gun()
        end,
    })
    p:info({
        label = "Weapon",
        id = "ed_weapon",
        visible = has_gun,
        value_text = function(_row: any): string
            return weapon_name(editor.weapon)
        end,
    })
    p:action({
        label = "Max out (best parts)",
        visible = has_gun,
        help = "Fits the best part of every attachment slot to the held gun. PC: fitted on the gun object (every part the game lists, in its order; each slot keeps the last), may come off when the gun is holstered and is fitted again when you draw it.",
        on_select = function(_row: any)
            WP.max_out(false)
        end,
    })
    p:action({
        label = "Max out + gold",
        visible = has_gun,
        help = "Max out, then gold finish (the parts whose game name says gold, fitted last).",
        on_select = function(_row: any)
            WP.max_out(true)
        end,
    })
    p:info({
        label = "Attachments and finishes",
        id = "ed_parts",
        visible = has_gun,
        value_text = function(_row: any): string
            if WP.building or WP.weapon ~= editor.weapon or WP.state == "reading" then
                return tr("Reading the weapon...")
            elseif WP.state == "fail" then
                return tr("Not readable")
            elseif WP.state == "none" then
                return tr("None")
            end
            return tostring(#WP.list)
        end,
        help = "The parts the game lists for this gun, one row each (On = fitted). v0.7 groups them per slot (Optic, Muzzle...) and finish (Camo, metals...): no PC native with a known ABI tells a part's slot.",
    })
end

----------------------------------------------------------------------------- pages

local function build_weapon_menu()
    local p = L.page("weapon", "Weapon Menu")
    L.main_entry("Weapon Menu", "weapon", L.ORDER.weapon, { icon_hash = 0xef7fa428, icon = icon(0xef7fa428) })
    p:submenu("Give weapon", "weap_give", { icon_hash = 0x66db6f9d, icon = icon(0x66db6f9d), help = "Opens Give weapon." })
    p:submenu("All weapons & variants", "weap_all_variants", {
        icon_hash = 0x8bd7c8fb,
        icon = icon(0x8bd7c8fb),
        help = "Every weapon and its variants (press to give).",
    })
    p:input({
        label = "Type weapon name",
        max = 48,
        placeholder = "Duke 1922",
        help = "Type a weapon name (or weaponspec_ name / 0x hash) and get it.",
        on_submit = function(text: string, _row: any)
            local h, name = find_typed(text)
            if h == nil then
                L.notify(tr("The game refused it") .. ": " .. tostring(text))
                return
            end
            local ped = L.ped()
            if ped == nil then
                L.notify(tr("Not possible right now"))
                return
            end
            local _, msg = give_weapon(ped, h :: number, name or weapon_name(h :: number))
            L.notify(msg)
        end,
    })
    p:submenu("Weapon Editor (held gun)", "weap_editor", { help = "Opens Weapon Editor (held gun)." })
    p:submenu("Inventory", "weap_inventory", { icon_hash = 0x4fb2e1ee, icon = icon(0x4fb2e1ee), help = "Opens Inventory." })
    p:submenu("Aimbot", "weap_aimbot", { icon_hash = 0xbc57ccc5, icon = icon(0xbc57ccc5), help = "Opens Aimbot." })
    p:submenu("Bullets", "weap_bullets", { icon_hash = 0xfe258d61, icon = icon(0xfe258d61), help = "Opens Bullets." })
    p:submenu("Fun guns", "weap_fun_guns", { icon_hash = 0x8f83809, icon = icon(0x8f83809), help = "Opens Fun guns." })
    p:submenu("Gun modes and aim", "weap_gun_modes", { help = "Opens Gun modes and aim." })
    p:separator("Ammo")
    R.inf_ammo = p:toggle({
        label = "Infinite ammo",
        key = "infiniteAmmo",
        default = false,
        help = "Ammo never runs out.",
        on_enable = function(_row: any)
            local ped = L.ped()
            if ped ~= nil then
                -- scripts/examples/vise_trainer.luau
                pcall(vise.native.call, "WEAPON::_SET_PED_INFINITE_AMMO_ALL", "h,b->", ped, true)
            end
            R.inf_ammo_at = 0
        end,
        on_tick = function(_dt: number, _row: any)
            local now = L.time()
            if now < (R.inf_ammo_at or 0) and not L.ped_changed() then
                return
            end
            R.inf_ammo_at = now + 0.25
            local ped = L.ped()
            if ped == nil then
                return
            end
            pcall(vise.native.call, "WEAPON::_SET_PED_INFINITE_AMMO_ALL", "h,b->", ped, true)
            local w = held_weapon(ped)
            if armed(w) then
                fill_ammo(ped, w) -- Kerosene weapons.cpp: keeps the weapon in your hands full
            end
        end,
        on_disable = function(_row: any)
            local ped = L.ped()
            if ped ~= nil then
                pcall(vise.native.call, "WEAPON::_SET_PED_INFINITE_AMMO_ALL", "h,b->", ped, false)
            end
        end,
    })
    R.no_reload = p:toggle({
        label = "No reload",
        key = "noReload",
        default = false,
        help = "Clip never empties (no reload).",
        on_enable = function(_row: any)
            local ped = L.ped()
            if ped ~= nil then
                pcall(vise.native.call, "WEAPON::_SET_PED_INFINITE_AMMO_CLIP", "h,b->", ped, true)
            end
        end,
        on_tick = function(_dt: number, _row: any)
            local ped = L.ped()
            if ped ~= nil then
                -- Kerosene weapons.cpp sets it every frame
                pcall(vise.native.call, "WEAPON::_SET_PED_INFINITE_AMMO_CLIP", "h,b->", ped, true)
            end
        end,
        on_disable = function(_row: any)
            local ped = L.ped()
            if ped ~= nil then
                pcall(vise.native.call, "WEAPON::_SET_PED_INFINITE_AMMO_CLIP", "h,b->", ped, false)
            end
        end,
    })
    p:action({
        label = "Max ammo",
        help = "Fills ammo for every weapon you own.",
        on_select = function(_row: any)
            max_ammo_job()
        end,
    })
    p:action({
        label = "Refill clip",
        instant = true,
        help = "Refills the clip of the weapon in your hands.",
        on_select = function(_row: any)
            local ped = L.ped()
            if ped == nil then
                L.notify(tr("Not possible right now"))
                return
            end
            local w = held_weapon(ped)
            if not armed(w) then
                L.notify(tr("No weapon to refill"))
                return
            end
            local ok, r = pcall(vise.native.call, "WEAPON::_REFILL_AMMO_IN_CURRENT_PED_WEAPON", "h->b", ped)
            if not ok or r == false then
                L.notify(tr("No weapon to refill"))
            else
                L.menu_notice(weapon_name(w))
            end
        end,
    })
    p:separator("Crosshair")
    R.crosshair = p:list({
        label = "Crosshair style",
        items = { "Game", "None", "Dot", "Simple", "Pistol", "Auto", "Shotgun", "Sniper", "Rocket launcher", "Grenade launcher", "Centre dot" },
        default = 1,
        help = "Crosshair drawn over the game's while you aim a gun (Centre dot: whenever you hold one). Game and None draw nothing (the PC game's own reticle cannot be switched off).",
        on_change = function(idx: number, _item: any, _row: any)
            Modes.crosshair_changed(idx)
        end,
    })
end

local function build_inventory()
    local p = L.page("weap_inventory", "Inventory")
    p:action({
        label = "Give all weapons",
        help = "Every weapon: free holster places first, the rest goes to storage (carry limit).",
        on_select = function(_row: any)
            give_all_job()
        end,
    })
    p:action({
        label = "Put moved weapons back",
        help = "Weapons the menu took out of storage go back into storage.",
        on_select = function(_row: any)
            put_back_job()
        end,
    })
    p:action({
        label = "Remove all weapons (reset owned)",
        confirm = "Press again to remove every weapon you own for good, also the stored ones (tools stay)",
        help = "Removes every weapon you own (on you and stored) and its ammo; fixes saves where every gun shows 'Owned'.",
        on_select = function(_row: any)
            remove_all_job()
        end,
    })
    p:action({
        label = "Reset owned weapons",
        help = "Takes back the weapons the menu gave that you did not own before, so the owned list is the game's own again.",
        on_select = function(_row: any)
            reset_owned_job()
        end,
    })
    p:separator("Guns on you")
    R.carry_all = p:toggle({
        label = "Carry every gun",
        default = false,
        help = "Every owned gun is one press of Next carried gun away: a stored one is brought onto you in place of a holster gun (the PC body has 2 long-gun and 2 handgun places).",
    })
    p:action({
        label = "Next carried gun",
        help = "Switches to the next carried gun.",
        on_select = function(_row: any)
            next_gun_job()
        end,
    })
    p:separator("Loadout")
    p:action({
        label = "Save loadout",
        help = "Saves your current weapons as the loadout (menu data, not the game's save).",
        on_select = function(_row: any)
            save_loadout_job()
        end,
    })
    p:action({
        label = "Restore loadout",
        help = "Gives back the saved loadout.",
        on_select = function(_row: any)
            restore_loadout_job()
        end,
    })
    p:separator("Parachute")
    p:action({
        label = "Give parachute",
        instant = true,
        help = "Gives a parachute.",
        on_select = function(_row: any)
            local ped = L.ped()
            if ped == nil then
                L.notify(tr("Not possible right now"))
                return
            end
            local r = give_parachute(ped)
            if r == "none" then
                L.notify(tr("No parachute item in this game build"))
            elseif r == "have" then
                L.menu_notice(tr("Parachute already on you"), 2)
            else
                L.notify(tr("Parachute given"))
            end
        end,
    })
    R.inf_chute = p:toggle({
        label = "Infinite parachutes",
        default = false,
        help = "Parachute is given back after every use.",
        on_enable = function(_row: any)
            chute.at = 0
            chute.misses = 0
        end,
        on_tick = function(_dt: number, _row: any)
            local now = L.time()
            if now < chute.at then
                return
            end
            chute.at = now + 1.0
            local ped = L.ped()
            if ped == nil or L.vehicle(ped) ~= nil then
                return
            end
            if chute.misses >= K.CHUTE_MAX_MISSES then
                -- a parachute given this often that never shows as owned: stop instead of giving one
                -- every second without end (the inventory would fill up)
                if owned(ped, chute.h or 0) then
                    chute.misses = 0
                end
                return
            end
            local r = give_parachute(ped)
            if r == "given" then
                chute.misses += 1
                if chute.misses >= K.CHUTE_MAX_MISSES then
                    L.log("weapon: Infinite parachutes paused: the given parachute never shows as owned")
                end
            elseif r == "have" then
                chute.misses = 0
            end
        end,
    })
end

local function build_aimbot()
    local p = L.page("weap_aimbot", "Aimbot")
    R.aimbot = p:toggle({
        label = "Aimbot (hold L2)",
        default = false,
        help = "While aiming the camera snaps to the nearest valid target. Never you, your partner, bodyguards or Spooner peds.",
        on_disable = function(_row: any)
            aim.target = nil
        end,
    })
    R.silent = p:toggle({
        label = "Silent aim",
        default = false,
        help = "Your shots hit the targeted ped even if the crosshair is off.",
        on_disable = function(_row: any)
            if R.aimbot.value ~= true then
                aim.target = nil
            end
            table.clear(aim.knock)
        end,
    })
    R.silent_mode = p:list({ label = "Silent aim mode", items = { "Normal", "Knock down" }, default = 1, help = "Normal = bullet hit; Knock down = knock the ped over instead of killing." })
    R.aim_at = p:list({ label = "Aim at", items = { "Head", "Body" }, default = 1, help = "Aimbot target bone." })
    p:separator("Targets")
    R.target_animals = p:toggle({ label = "Target animals", default = true, help = "Aimbot / silent aim may pick animals." })
    R.target_police = p:toggle({ label = "Target police", default = true, help = "Aimbot / silent aim may pick cops." })
    R.target_in_vehicles = p:toggle({ label = "Target people in vehicles", default = true, help = "Aimbot / silent aim may pick peds inside vehicles." })
    R.enemies_only = p:toggle({ label = "Enemies only", default = false, help = "Aimbot targets only hostile peds (the game's relationship is dislike / hate, or they fight you)." })
    R.aim_fov = p:list({
        label = "Aim FOV (from crosshair)",
        items = { "Default", "5 deg", "10 deg", "15 deg", "20 deg", "30 deg", "45 deg", "60 deg", "90 deg" },
        default = 1,
        help = "Aimbot only locks targets within this angle of the crosshair (Default: 14 deg aimbot, 22 deg silent aim).",
    })
    R.max_dist = p:slider({
        label = "Max distance (m)",
        min = 10,
        max = 150,
        step = 10,
        default = 150,
        unit = " m",
        help = "Aimbot and silent aim range.",
    })
    p:separator("Lock")
    R.smooth = p:slider({
        label = "Smoothness (0 = snap)",
        min = 0,
        max = 9,
        step = 1,
        default = 0,
        help = "Aimbot lock speed: 0 snaps instantly, higher moves the aim smoothly.",
    })
    p:separator("Recoil")
    R.no_recoil = p:toggle({
        label = "No recoil",
        default = false,
        help = "Removes the camera kick and shake while you fire.",
        on_disable = function(_row: any)
            recoil.pitch = nil
        end,
    })
    R.no_sway = p:toggle({
        label = "No sway",
        default = false,
        help = "Removes the aim sway (camera shake while aiming).",
        on_disable = function(_row: any)
            sway_restore()
        end,
    })
end

local function build_bullets()
    local p = L.page("weap_bullets", "Bullets")
    local items = {}
    for _, e in ipairs(EXPLOSIONS) do
        table.insert(items, e[1])
    end
    R.explosive = p:list({ label = "Explosive bullets", items = items, default = 1, help = "Bullet impacts spawn the picked explosion type." })
    R.exp_size = p:list({ label = "Explosion size", items = { "x1", "x2", "x3", "x5" }, default = 1, help = "Explosive bullets size: x1, x2, x3, x5." })
    R.one_shot = p:toggle({
        label = "One shot kill",
        default = false,
        help = "Any hit kills.",
        on_enable = function(_row: any)
            apply_damage_mods(nil)
        end,
        on_disable = function(_row: any)
            apply_damage_mods(nil)
        end,
    })
    R.rapid_fire = p:toggle({ label = "Rapid fire (hold R2)", default = false, help = "Holding R2 fires continuously." })
    p:separator("Explosions")
    R.no_exp_fx = p:toggle({
        label = "No explosion effects",
        default = false,
        help = "Explosions of the menu's weapons (explosive bullets, airstrike, punches) come without fire and smoke particles.",
    })
    R.no_exp_shake = p:toggle({
        label = "No explosion camera shake",
        default = false,
        help = "Explosions do not shake the camera (an explosion within 80 m stops the shake).",
    })
    R.fire_ammo = p:toggle({
        label = "Fire ammo (hit point burns)",
        default = false,
        help = "The hit point catches fire (people hit burn). At most 10 fires; each goes out after 20 s.",
        on_disable = function(_row: any)
            Modes.fires_out()
        end,
    })
    local bt = {}
    for _, b in ipairs(BULLET_TYPES) do
        table.insert(bt, b[1])
    end
    R.bullet_type = p:list({ label = "Bullet type", items = bt, default = 1, help = "Each shot also fires a rocket, grenade, flare, stun or spear projectile." })
    R.forcefield = p:toggle({ label = "Forcefield bullets", default = false, help = "Hits throw nearby targets away from the impact without an explosion." })
end

local function build_fun_guns()
    local p = L.page("weap_fun_guns", "Fun guns")
    R.teleport_gun = p:toggle({ label = "Teleport gun", default = false, help = "Shooting teleports you to the impact point." })
    R.shoot_vehicles = p:toggle({
        label = "Shoot vehicles",
        default = false,
        help = "Shooting launches a vehicle from your gun.",
        on_enable = function(_row: any)
            fun.lost_vehs = 0
        end,
        on_disable = function(_row: any)
            for _, v in ipairs(fun.shot_vehs) do
                L.delete(v)
                L.untrack(v)
            end
            table.clear(fun.shot_vehs)
        end,
    })
    R.gravity_gun = p:toggle({
        label = "Gravity gun (hold R2)",
        default = false,
        help = "Aim at something and hold R2 to carry it; let go to throw.",
        on_disable = function(_row: any)
            fun.grab = nil
            fun.r2_was = false
        end,
    })
    R.black_hole = p:toggle({
        label = "Black hole",
        default = false,
        help = "Shooting makes a black hole where the bullet lands; it pulls nearby things in (shared with Fun Menu > Black hole).",
        on_disable = function(_row: any)
            fun.hole = nil
            table.clear(fun.hole_list)
        end,
        on_change = function(on: boolean, _row: any)
            local other = sibling_row("fun_world", "Black hole", "toggle")
            if other ~= nil and other ~= R.black_hole then
                L.set(other, on)
            end
        end,
    })
    R.hole_strength = p:slider({
        label = "Black hole strength",
        min = 1,
        max = 10,
        step = 1,
        default = 5,
        help = "Pull strength of the black hole.",
        on_change = function(v: number, _row: any)
            local other = sibling_row("fun_world", "Black hole strength", "slider")
            if other ~= nil and other ~= R.hole_strength then
                L.set(other, v)
            end
        end,
    })
    R.hole_pulls = p:list({
        label = "Black hole pulls",
        items = { "Everything", "Vehicles", "People", "Animals", "Objects" },
        default = 1,
        help = "Targets of the black hole gun: everything, vehicles, people, animals, objects.",
        on_change = function(i: number, _item: any, _row: any)
            local other = sibling_row("fun_world", "Black hole pulls", "list")
            if other ~= nil and other ~= R.hole_pulls then
                L.set(other, i)
            end
            fun.hole_at = -1
        end,
    })
    R.hole_dist = p:slider({
        label = "Black hole distance",
        min = 10,
        max = 80,
        step = 5,
        default = 25,
        help = "The black hole goes where the bullet lands, at most this far from you.",
        on_change = function(v: number, _row: any)
            local other = sibling_row("fun_world", "Black hole distance", "slider")
            if other ~= nil and other ~= R.hole_dist then
                L.set(other, v)
            end
        end,
    })
    local ped_items = {}
    for _, e in ipairs(SHOOT_PEDS) do
        table.insert(ped_items, e[1])
    end
    R.shoot_peds = p:list({
        label = "Shoot peds",
        items = ped_items,
        default = 1,
        help = "Shooting spawns the picked ped or animal where the bullet lands.",
        on_change = function(idx: number, _item: any, _row: any)
            if idx == 1 then
                for _, e in ipairs(fun.shot_peds) do
                    L.delete(e)
                    L.untrack(e)
                end
                table.clear(fun.shot_peds)
            end
        end,
    })
    R.shoot_anywhere = p:toggle({
        label = "Shoot anywhere",
        default = false,
        help = "Lets you draw, aim and fire where the game blocks weapons (safehouses, missions).",
    })
    R.hurt_protected = p:toggle({
        label = "Hurt protected peds",
        default = false,
        help = "Allows attacks on characters the game normally protects.",
        on_enable = function(_row: any)
            hurt.at = 0
        end,
        on_disable = function(_row: any)
            hurt_restore(false)
        end,
    })
    R.hurt_story = p:toggle({
        label = "Story characters too (risky)",
        default = false,
        help = "With Hurt protected peds: also story characters (your partner, mission people). Risky for the story.",
        on_enable = function(_row: any)
            hurt.at = 0
        end,
        on_disable = function(_row: any)
            hurt_restore(true)
        end,
    })
    p:separator("Gravity gun")
    R.launch_power = p:slider({ label = "Launch power", min = 1, max = 20, step = 1, default = 4, help = "Gravity gun throw strength." })
    R.grab_reach = p:slider({ label = "Grab reach (m)", min = 20, max = 300, step = 10, default = 120, unit = " m", help = "Gravity gun grab distance." })
    R.grab_pull = p:toggle({ label = "Pull in / out (L1 / R1)", default = false, help = "Gravity gun: L1 / R1 (keyboard Q / E) move the held thing closer / further." })
    p:separator("Melee")
    R.super_punch = p:toggle({ label = "Super punch", default = false, help = "Melee hits launch peds and vehicles (strength from Punch power)." })
    R.punch_power = p:slider({ label = "Punch power", min = 1, max = 10, step = 1, default = 3, help = "Super punch strength." })
    R.explosive_punch = p:toggle({ label = "Explosive punch", default = false, help = "Melee hits cause an explosion." })
    R.one_hit_melee = p:toggle({
        label = "One hit kill (melee)",
        default = false,
        help = "Any melee hit kills.",
        on_enable = function(_row: any)
            apply_damage_mods(nil)
        end,
        on_disable = function(_row: any)
            apply_damage_mods(nil)
        end,
    })
end

local function build_give()
    local p = L.page("weap_give", "Give weapon")
    for _, c in ipairs(CLASSES) do
        p:submenu(c[1], "weap_class", { param = c[1], help = "Every " .. c[1] .. " weapon of the game: press to give it (with ammo)." })
    end
    p:submenu("Hidden weapons", "weap_class", { param = "hidden", help = "Weapons the game hides from shops and the wheel (still giveable)." })
end

-- The class id of a Weapon class list param: the v0.7 class name, "hidden", or a v0.5b class number.
local function class_of(param: any): any
    if param == "hidden" then
        return "hidden"
    end
    for _, c in ipairs(CLASSES) do
        if c[1] == param or c[2] == param then
            return c[2]
        end
    end
    return nil
end

local function class_label(param: any): string
    local id = class_of(param)
    if id == "hidden" then
        return "Hidden weapons"
    end
    for _, c in ipairs(CLASSES) do
        if c[2] == id then
            return c[1]
        end
    end
    return "Give weapon"
end

local function build_class_page()
    L.page("weap_class", "Weapon class list", {
        on_open = function(page: any, param: any)
            page:clear()
            page.title = class_label(param)
            local cls = class_of(param)
            local list = {}
            if cls == "hidden" then
                for _, w in ipairs(WEAPONS) do
                    if bit32.band(w.flag, 0x20) ~= 0 then
                        table.insert(list, w)
                    end
                end
                for _, w in ipairs(EXTRAS) do
                    if weapon_valid(w.h) then
                        table.insert(list, w)
                    end
                end
            elseif cls ~= nil then
                for _, w in ipairs(WEAPONS) do
                    if w.cls == cls then
                        table.insert(list, w)
                    end
                end
            end
            for i, w in ipairs(list) do
                local row_index = i
                page:action({
                    label = w.name,
                    id = "w" .. hex(w.h),
                    help = if w.extra then "In the game's files with no shop: it may do little in your hands." else nil,
                    on_select = function(_row: any)
                        give_job(w, row_index)
                    end,
                })
            end
            if #list == 0 then
                page:info({ label = "None in this build", value = "" })
            end
        end,
    })
end

----------------------------------------------------------------------------- All weapons & variants (lazy data)

local variants = { built = false, building = false, data = nil :: any }

local function variant_job(base: number, base_name: string, name: string)
    local ped = L.ped()
    if ped == nil then
        L.notify(tr("Not possible right now"))
        return
    end
    if not weapon_valid(base) then
        L.notify(base_name .. ": " .. tr("The game refused it"))
        return
    end
    local _, text = give_weapon(ped, base, base_name)
    -- the variant is a part fitted into the gun's own slot (Kerosene giveVariant: the game's inventory
    -- transactions), which no PC native does: the gun comes in its standard look
    L.notify(text .. " (" .. name .. tr(": the variant part cannot be fitted on PC") .. ")")
    L.log("weap variant " .. name .. ": base 0x" .. hex(base) .. " given, part not fitted (PC)")
end

-- The rows are added by a job, K.VARIANT_CHUNK rows a tick (260 rows, each with an IS_WEAPON_VALID call, in one
-- on_open would be one long frame), with a "Loading..." row until the list is complete.
K.VARIANT_CHUNK = 24

local function variant_rows_job(page: any, wait_row: any)
    local ok, d = pcall(require, "leonida/sections/weapon_variants")
    if not ok or type(d) ~= "table" or type(d.rows) ~= "string" then
        L.log("weapon: weapon_variants.luau not loaded: " .. L.err_text(d))
        page:clear()
        page:info({ label = "Not installed", value = "weapon_variants.luau" })
        variants.building = false
        return
    end
    variants.data = d
    L.wait(0)
    local cats = d.categories or {}
    local base, base_name = 0, ""
    local n = 0
    for line in string.gmatch(d.rows, "[^\n]+") do
        local kind, hx, num, name, shop = string.match(line, "^([WV])|(%x+)|(%d+)|([^|]+)|?(.*)$")
        if kind == "W" then
            local h = tonumber(hx, 16) :: number
            local cat = cats[(tonumber(num) or 0) + 1] or ""
            base, base_name = h, name :: string
            local wname = name :: string
            n += 1
            page:action({
                label = wname,
                id = "aw" .. hx,
                value_text = function(_row: any): string
                    return cat
                end,
                enabled = weapon_valid(h),
                disabled_text = "Not in this game build",
                help = cat .. ": press to give it (with ammo).",
                on_select = function(_row: any)
                    local ped = L.ped()
                    if ped == nil then
                        L.notify(tr("Not possible right now"))
                        return
                    end
                    local _, text = give_weapon(ped, h, wname)
                    L.notify(text)
                end,
            })
        elseif kind == "V" then
            local vb, vbn, vname = base, base_name, name :: string
            local k = tonumber(num) or 2
            local what = if k == 0 then "Shop exclusive" elseif k == 1 then "Story signature" else "Named"
            local where = if shop ~= nil and shop ~= "" then " (" .. shop .. ")" else ""
            n += 1
            page:action({
                label = vname,
                id = "av" .. hx,
                value_text = function(_row: any): string
                    return "Variant"
                end,
                enabled = weapon_valid(vb),
                disabled_text = "Not in this game build",
                help = what .. " variant of the " .. vbn .. where .. ". PC: gives the " .. vbn .. "; the variant part cannot be fitted.",
                on_select = function(_row: any)
                    variant_job(vb, vbn, vname)
                end,
            })
        end
        if kind ~= nil and n % K.VARIANT_CHUNK == 0 then
            L.wait(0)
        end
    end
    page:remove(wait_row)
    variants.built = true
    variants.building = false
    L.log("weapon: All weapons & variants: " .. tostring(n) .. " rows")
end

local function build_all_variants()
    L.page("weap_all_variants", "All weapons & variants", {
        on_open = function(page: any, _param: any)
            if variants.built or variants.building then
                return
            end
            variants.building = true
            page:clear()
            local wait_row = page:info({ label = "Loading...", value = "" })
            L.run("All weapons & variants list", function()
                local ok, err = pcall(variant_rows_job, page, wait_row)
                if not ok then
                    variants.building = false
                    pcall(page.remove, page, wait_row)
                    L.log("weapon: All weapons & variants failed: " .. L.err_text(err))
                end
            end)
        end,
    })
end

----------------------------------------------------------------------------- module

-- Draws the crosshair, laser and tether lines under the menu (render thread; wraps ui.luau's draw once,
-- as misc_settings.luau does for ESP).
local function install_draw_hook()
    local UI = L.ui
    if type(UI) ~= "table" or type(UI.draw) ~= "function" or UI.__weapon_draw ~= nil then
        return
    end
    local orig = UI.draw
    UI.__weapon_draw = orig
    UI.draw = function(view: any, toasts: any)
        pcall(Modes.draw)
        return orig(view, toasts)
    end
end

-- Helpers for weapon_modes.luau.
local function helpers(): any
    return {
        R = R,
        ZERO_H = K.ZERO_H,
        hex = hex,
        handle_id = handle_id,
        norm64 = norm64,
        dist3 = dist3,
        cam_ray = cam_ray,
        aim_hit = aim_hit,
        muzzle = muzzle,
        nearby_peds = nearby_peds,
        nearby_vehicles = nearby_vehicles,
        set_velocity = set_velocity,
        push = push,
        explode = function(x: number, y: number, z: number, tag: number, scale: number, shake: number?)
            explode(x, y, z, tag, scale, true, false, if shake ~= nil then shake else 1.0)
        end,
        weapon_valid = weapon_valid,
        is_gun = is_gun,
        is_launcher = function(h: number): boolean
            local w = BY_HASH[h]
            return w ~= nil and w.cls == 8
        end,
        is_ped = is_ped,
        entity_dead = entity_dead,
        menu_entity = menu_entity,
        partner = partner,
        aim_range = aim_range,
        r2_held = r2_held,
        trigger_down = function(): boolean
            return attack_pressed() or r2_held()
        end,
        forward = function(e: string): (number?, number, number)
            local fx, fy, fz = L.forward(e)
            if fx == nil then
                return nil, 0, 0
            end
            return fx, fy, fz
        end,
        snap_to_nearest = function(cone: number)
            local me = L.ped()
            if me == nil then
                return
            end
            aim.scan_at = -1
            scan_targets(me)
            if pick_target(cone) then
                snap_camera(true)
            end
        end,
    }
end

function S.init(l: any)
    L = l
    parse_data()
    load_moved()
    load_given()
    build_weapon_menu()
    build_give()
    build_class_page()
    build_all_variants()
    build_editor()
    build_inventory()
    build_aimbot()
    build_bullets()
    build_fun_guns()
    Modes.build(L, helpers())
    install_draw_hook()
    -- Misc > ESP "Weapon in hand" shows weapon names through this (no natives).
    if type(L.shared) ~= "table" then
        L.shared = {}
    end
    L.shared.weapon_name = function(h: number): string
        return weapon_name(h)
    end
    if type(L.on_disable_all) == "function" then
        L.on_disable_all(function()
            L.set(R.explosive, 1)
            L.set(R.exp_size, 1)
            L.set(R.bullet_type, 1)
            L.set(R.shoot_peds, 1)
            L.set(R.crosshair, 1)
            fun.hole = nil
            fun.grab = nil
            -- parts already fitted stay; the menu stops fitting them again on draw
            table.clear(WP.fitted)
            WP.fitted_n = 0
            Modes.disable_all()
        end)
    end
end

function S.on_tick(dt: number)
    weapon_tick(dt)
    WP.tick()
end

function S.on_unload(reason: string)
    fun.grab = nil
    fun.hole = nil
    table.clear(aim.knock)
    aim.target = nil
    recoil.pitch = nil
    pcall(Modes.unload, reason)
    hurt_restore(false)
    local ped = L ~= nil and L.ped() or nil
    if ped ~= nil and dmg_touched then
        -- toggles were switched off by the core (on_disable ran); put the damage modifiers back anyway
        write_damage_mods(ped, false, false)
    end
    for _, o in ipairs(dmg_boosted) do
        if o ~= ped and L.exists(o) then
            write_damage_mods(o, false, false)
        end
    end
    table.clear(dmg_boosted)
    sway_restore()
end

return S
