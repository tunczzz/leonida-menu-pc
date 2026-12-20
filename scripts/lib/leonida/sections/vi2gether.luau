-- Leonida Menu (PC) - section "vi2gether": the VI2GETHER panel of v0.7, PS5 only.
--
-- On PS5, L2 + R2 + Triangle opens the VI2GETHER panel (root page v2g_settings, spec_v07.json
-- section "vi2gether"): online co-op through the author's VI2GETHER server and the PS5 loader
-- (Discord sign-in, sessions, chat, sync). The PC rebuild has no such service, so the panel's
-- root page is here with its six rows, each greyed out with "PS5 only"; nothing connects anywhere.
-- The other 14 pages of the section (v2g_chat, v2g_session_info and the server-built ones) exist
-- too, with greyed rows, so every link has a target. On PC the same combo (LT + RT + Y, menu
-- closed) opens v2g_settings.
--
-- No natives. Loaded as its own section or by misc_settings (init runs once either way).
-- Row notes: docs/sections_v07/settings_debug_radio.md.

local PADX = require("leonida/pad") -- controller reads with the helper fallback
local S = {}

local L: any = nil
local inited = false
local last_tick = -1
local combo_was = false

local WHY = "VI2GETHER is the PS5 online co-op panel (L2 + R2 + Triangle) that talks to the VI2GETHER server through the PS5 loader (Discord sign-in, sessions, sync); the PC rebuild has no equivalent"

local ROWS = {
    { label = "Public Session Menu", target = "v2g_public", icon = 0x416f352c, help = "VI2GETHER public sessions (Discord sign-in)." },
    { label = "Private Session Menu", target = "v2g_private", icon = 0x13184d2b, help = "VI2GETHER private sessions (name, ID, password, up to 8 players)." },
    { label = "Session Info Menu", target = "v2g_session_info", icon = 0x2dfb2f6a, help = "VI2GETHER session info." },
    { label = "Chat Menu", target = "v2g_chat", icon = 0xd8168ea8, help = "VI2GETHER chat." },
    { label = "Account Menu", target = "v2g_account", icon = 0xc0d08db5, help = "VI2GETHER account (Discord)." },
    { label = "Client Info Menu", target = "v2g_client_info", icon = 0x7bd4d3d4, help = "VI2GETHER client info (Leonida and server versions)." },
}

-- The panel's other pages (spec_v07.json section "vi2gether"). On PS5 their rows come from the
-- VI2GETHER server; here each page exists so every link has a target, with its rows greyed.
local SUB_PAGES = {
    { "v2g_public", "Public Session Menu" },
    { "v2g_private", "Private Session Menu" },
    { "v2g_client_info", "Client Info Menu" },
    { "v2g_create", "Create Session" },
    { "v2g_join", "Join Session" },
    { "v2g_quit", "Quit Session" },
    { "v2g_account", "Account Menu" },
    { "v2g_pvp", "PvP Menu" },
    { "v2g_players", "Players Menu" },
    { "v2g_player", "Player Menu" },
    { "v2g_world", "World Menu" },
    { "v2g_diagnostics", "Diagnostics Menu" },
}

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

local function pad_down(b: string): boolean
    local ok, d = pcall(PADX.is_down, b)
    return ok and d == true
end

function S.init(lib: any)
    L = lib
    if inited then
        return
    end
    inited = true
    local p = L.page("v2g_settings", "Settings")
    for _, r in ipairs(ROWS) do
        p:submenu(r.label, r.target, {
            enabled = false,
            disabled_text = "PS5 only: " .. WHY,
            icon = icon(r.icon),
            icon_hash = r.icon,
            help = r.help .. " PS5 only.",
            value_text = function()
                return "PS5 only"
            end,
        })
    end
    local function greyed(extra: any): any
        local o: any = {
            enabled = false,
            disabled_text = "PS5 only: " .. WHY,
            keep_on_disable_all = true,
            value_text = function()
                return "PS5 only"
            end,
        }
        for k, v in pairs(extra) do
            o[k] = v
        end
        if o.icon_hash ~= nil then
            o.icon = icon(o.icon_hash)
        end
        return o
    end
    -- Chat Menu and Session Info Menu: fixed rows (spec_v07.json)
    local chat = L.page("v2g_chat", "Chat Menu")
    chat:action(greyed({ label = "Send message", icon_hash = 0xd8168ea8, help = "VI2GETHER: opens the keyboard and sends a chat message. PS5 only." }))
    local info = L.page("v2g_session_info", "Session Info Menu")
    info:action(greyed({ label = "Toggle player list", icon_hash = 0x2dfb2f6a, help = "VI2GETHER: shows / hides the session's player list. PS5 only." }))
    info:toggle(greyed({ label = "Name tags", default = true, icon_hash = 0x72f68459, help = "VI2GETHER: name tags over the other players. PS5 only." }))
    info:toggle(greyed({ label = "Respawn where I died", default = false, icon_hash = 0x5306ba0e, help = "VI2GETHER: respawn at the place of death. PS5 only." }))
    -- the server-built pages: one greyed row each
    for _, sp in ipairs(SUB_PAGES) do
        L.page(sp[1], sp[2]):info(greyed({ label = "VI2GETHER server rows", help = "On PS5 this page's rows come from the VI2GETHER server. PS5 only." }))
    end
end

-- L2 + R2 + Triangle (LT + RT + Y), menu closed: opens the panel page as on PS5.
function S.on_tick(_dt: number)
    if L == nil then
        return
    end
    local now = L.time()
    if now == last_tick then
        return
    end
    last_tick = now
    local held = pad_down("LT") and pad_down("RT") and pad_down("Y")
    if held and not combo_was and not L.is_open() then
        L.open_page("v2g_settings")
    end
    combo_was = held
end

return S
