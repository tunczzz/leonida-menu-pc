-- Leonida Menu v0.7 for PC (GTA VI 1.0.2.1 on VODKA + VISE 0.9.0).
-- The only script VISE runs for the menu: put it directly in <Larp>\bin\scripts\.
-- Everything else lives in <Larp>\bin\scripts\lib\leonida\ and is loaded with
-- require() (VISE runs only the .luau files directly in scripts\, never lib\).
--
-- Open / close: R3 + D-pad Right on the controller, F9 on the keyboard.
-- Engine and section API: docs/CORE_API.md. Install: docs/INSTALL.md.

local L = require("leonida/core")

-- The sections, loaded one per tick in this order. A missing or failing section gets a
-- placeholder page (one per Main Menu entry) and one line in vise.log; the rest keeps working.
-- Order: a section that looks another one up at init comes after it (vehicle_spawn and
-- vehicle_custom after vehicle, model_anim after wardrobe, inspector after world / fun /
-- model_anim, xml_community after fun / vehicle_spawn / model_anim, misc_v07 after self / world /
-- misc_settings). Big catalogues are data modules each section requires on first use.
-- Main Menu rows (v0.7, 17): Self, Player Model, Stats, Wanted Level, Vehicle, Teleport, Weapon,
-- World, Object Spooner, Bodyguard, Animations, Particles, Game Mods, XML Community, Misc,
-- Settings, Debug. Each section adds its own rows with L.main_entry; `entries` here are only the
-- placeholders.
local O = L.ORDER
local SECTIONS = {
    {
        name = "self",
        module = "leonida/sections/self",
        entries = {
            { title = "Self Menu", order = O.self },
            { title = "Stats Menu", order = O.stats },
            { title = "Wanted Level Menu", order = O.wanted },
        },
    },
    {
        name = "vehicle",
        module = "leonida/sections/vehicle",
        entries = { { title = "Vehicle Menu", order = O.vehicle } },
    },
    {
        -- Spawn Vehicle, classes, Favorites, Game Ready Vehicles, Garage (linked from the Vehicle Menu)
        name = "vehicle_spawn",
        module = "leonida/sections/vehicle_spawn",
        entries = {},
    },
    {
        -- Paint, Customize, License plate (linked from the Vehicle Menu)
        name = "vehicle_custom",
        module = "leonida/sections/vehicle_custom",
        entries = {},
    },
    {
        name = "weapon",
        module = "leonida/sections/weapon",
        entries = { { title = "Weapon Menu", order = O.weapon } },
    },
    {
        -- Outfit Menu, Wardrobe, Outfit presets, Face Editor (linked from the Player Model Menu)
        name = "wardrobe",
        module = "leonida/sections/wardrobe",
        entries = {},
    },
    {
        name = "model_anim",
        module = "leonida/sections/model_anim",
        entries = {
            { title = "Player Model Menu", order = O.player_model },
            { title = "Animations Menu", order = O.animations },
        },
    },
    {
        name = "world",
        module = "leonida/sections/world",
        entries = {
            { title = "Teleport", order = O.teleport },
            { title = "World Menu", order = O.world },
        },
    },
    {
        -- IPL Menu, Interiors, All IPLs (World Menu) and the Particles Menu
        name = "world_ipl",
        module = "leonida/sections/world_ipl",
        entries = { { title = "Particles Menu", order = O.particles } },
    },
    {
        -- Object Spooner, Bodyguards, and the World Menu's Sky & Physics / Chaos & Zombies / Alien & UFO
        name = "fun",
        module = "leonida/sections/fun",
        entries = {
            { title = "Object Spooner Menu", order = O.spooner },
            { title = "Bodyguard Menu", order = O.bodyguards },
        },
    },
    {
        -- Inspector Menu (linked from the World Menu)
        name = "inspector",
        module = "leonida/sections/inspector",
        entries = {},
    },
    {
        name = "xml_community",
        module = "leonida/sections/xml_community",
        entries = { { title = "XML Community Menu", order = O.xml_community } },
    },
    {
        -- Settings, Debug, Notifications, Radio and TV (Game Mods), Search (R3)
        name = "misc_settings",
        module = "leonida/sections/misc_settings",
        entries = {
            { title = "Settings Menu", order = O.settings, saveload = true },
            { title = "Debug Menu", order = O.debug },
        },
    },
    {
        -- The VI2GETHER panel (PS5 only, every row greyed; LT + RT + Y opens it). misc_settings also
        -- starts it; its init runs once.
        name = "vi2gether",
        module = "leonida/sections/vi2gether",
        entries = {},
    },
    {
        -- Game Mods, Misc, ESP, Camera, Effects, Overlay, VI-Patches, Navigation, Mission Replay
        name = "misc_v07",
        module = "leonida/sections/misc_v07",
        entries = {
            { title = "Game Mods Menu", order = O.game_mods },
            { title = "Misc Menu", order = O.misc },
        },
    },
}

L.start({ sections = SECTIONS, hot = vise.hot.take() })

vise.hot.keep(function()
    return L.hot_state()
end)

-- 1: the menu (input, feature ticks, saved settings, view); 2 and 3: job workers
-- (actions that wait for models, anims, timeouts).
vise.on_tick(function(dt: number)
    L.main_tick(dt)
end)
vise.on_tick(function(dt: number)
    L.worker_tick(dt)
end)
vise.on_tick(function(dt: number)
    L.worker_tick(dt)
end)

-- Drawing: every rendered frame on the overlay (render thread, no natives).
local ok_ui, ui_err = pcall(vise.ui.on_hud, function()
    L.hud()
end)
if not ok_ui then
    vise.log("leonida: overlay drawing unavailable: " .. tostring(ui_err))
end

vise.on_unload(function(reason: string)
    L.unload(reason)
end)
