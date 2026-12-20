-- Leonida Menu (PC) - section "misc_v07": cameras of Misc > View & Camera (v0.7).
--
-- One script camera serves every camera row, in this order of priority:
--   Free cam / VI-Patches Freecam > Wardrobe cam > Orbit cam > Top-down cam > First person in
--   vehicles > Driving camera > FOV.
-- Plus the gameplay camera shake (Camera > Camera shake) and View & Camera > No slow-motion camera.
-- Required by misc_v07.luau, which builds the rows and passes them in (C.rows). Loading this module
-- calls no native; every function below runs on the script tick.
--
-- Sources for native usage (GTA VI 1.0.2.1):
--   Script camera (CREATE_CAMERA_WITH_PARAMS u32 JOAAT camera type, rotations in radians, FOV in degrees,
--     SET_CAM_COORD / SET_CAM_ROT with the new trailing dirty-flag cell, RENDER_SCRIPT_CAMS 6 cells):
--     VISE docs/re-deep/cam-hud-streaming-1.0.2.1.md section 1, scripts/examples/freecam.luau and the
--     VISE Menu trainer's scripted eye cam (trainer.cpp); the v0.5b misc_settings camera code.
--   Shake hashes HAND_SHAKE 0xEC6AA82D and DRUNK_SHAKE 0x38208C89 (binary verified), SHAKE_GAMEPLAY_CAM
--     (u32 hash, f32 amplitude), SET_GAMEPLAY_CAM_SHAKE_AMPLITUDE: cam-hud-streaming section 1.3 / 1.4,
--     VISE Menu trainer.cpp "Gameplay Shake Amplitude".
--   IS_CINEMATIC_CAM_RENDERING / _TRIGGER_CINEMATIC_CAM_EXIT: VISE docs/re-shards/hud-ui-camera-1.0.2.1.md.
-- Nothing here saves the game or writes save data.

local PADX = require("leonida/pad") -- controller reads with the helper fallback
local C = {}

local L: any = nil
local IN: any = nil

-- rows (set by misc_v07.luau): fov, drive, fpveh, free, free2, topdown, td_height, wardrobe, orbit,
-- orbit_dist, orbit_speed, shake, shake_amt, noslow
C.rows = {} :: any
-- drawing data for the HUD (render thread reads it): top-down aim line in screen fractions
C.frame = nil :: any

local R: any = C.rows

local st: any = {
    free = false,
    fc = { x = 0, y = 0, z = 0, yaw = 0, pitch = 0 },
    frozen = nil, -- entity frozen by the free cam
    wfrozen = nil, -- ped frozen by the wardrobe cam
    retry = 0,
    orbit = 0, -- orbit angle (radians)
    wd = { yaw = 0, zoom = 0.35, part = 2, ls = false }, -- wardrobe cam: angle, zoom 0..1, framing
    shake_kind = 1,
    shake_at = 0,
    noslow = { speed = 0, crash_until = 0, exit_at = 0, scale_set = false },
    fp_row = nil,
    fp_search = 0,
}

local cam: any = { h = nil, mode = nil, fp_was = false, cut_at = 0, cut = false }

local function now(): number
    return L.time()
end

local function on(row: any): boolean
    return row ~= nil and row.value == true
end

local function pad_down(b: string): boolean
    local ok, d = pcall(PADX.is_down, b)
    return ok and d == true
end

local function pad_pressed(b: string): boolean
    local ok, d = pcall(PADX.just_pressed, b)
    return ok and d == true
end

local function key_down(k: string): boolean
    local ok, d = pcall(vise.input.is_down, k)
    return ok and d == true
end

local function key_pressed(k: string): boolean
    local ok, d = pcall(vise.input.just_pressed, k)
    return ok and d == true
end

local function axis(a: string): number
    local ok, v = pcall(PADX.axis, a)
    if ok and type(v) == "number" and v == v then
        return math.clamp(v, -1, 1)
    end
    return 0
end

local function finite(v: any): boolean
    return type(v) == "number" and v == v and v > -1e7 and v < 1e7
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

-- Self > First person (on foot) (section self), looked up at most every 5 s until found
local function self_fp_row(): any
    local r = st.fp_row
    if r == nil and now() >= st.fp_search then
        st.fp_search = now() + 5
        r = find_row("self", "First person (on foot)")
        st.fp_row = r
    end
    return r
end
C.self_fp_row = self_fp_row

---------------------------------------------------------------------------------------------- script camera

-- keep_render: another script camera (Self > First person) is on screen; only ours goes away
local function cam_destroy(keep_render: boolean?)
    local h = cam.h
    cam.h = nil
    cam.mode = nil
    if h == nil then
        return
    end
    if keep_render ~= true then
        -- a mission's own script camera may be on screen instead of ours: switch script rendering
        -- off only when the picture is ours
        local okr, rendering = pcall(vise.native.call, "CAMERA::IS_CAM_RENDERING", "i32->b", h)
        keep_render = okr and rendering == false
    end
    pcall(vise.native.call, "CAMERA::SET_CAM_ACTIVE", "i32,b->", h, false)
    if keep_render ~= true then
        pcall(vise.native.call, "CAMERA::RENDER_SCRIPT_CAMS", "b,b,i32,b,b,i32->", false, false, 0, true, false, 0)
    end
    pcall(vise.native.call, "CAMERA::DESTROY_CAM", "i32,b->", h, false)
end

local function cam_ensure(x: number, y: number, z: number, rx: number, rz: number, fov: number): boolean
    if cam.h ~= nil then
        local ok, ex = pcall(vise.native.call, "CAMERA::DOES_CAM_EXIST", "i32->b", cam.h)
        if ok and ex == true then
            return true
        end
        cam.h = nil
    end
    if now() < st.retry then
        return false
    end
    st.retry = now() + 1
    local ok, h = pcall(
        vise.native.call,
        "CAMERA::CREATE_CAMERA_WITH_PARAMS",
        "u32,v3,v3,f32,b,i32->i32",
        vise.joaat("DEFAULT_SCRIPTED_CAMERA"),
        x,
        y,
        z,
        rx,
        0,
        rz,
        math.clamp(fov, 5, 130),
        true,
        2
    )
    if not ok or type(h) ~= "number" or h < 0 then
        L.log_once("misc_v07|cam", "misc_v07: script camera not created: " .. tostring(h))
        return false
    end
    local ok2, ex = pcall(vise.native.call, "CAMERA::DOES_CAM_EXIST", "i32->b", h)
    if not ok2 or ex ~= true then
        return false
    end
    cam.h = h
    pcall(vise.native.call, "CAMERA::SET_CAM_NEAR_CLIP", "i32,f32->", h, 0.12)
    pcall(vise.native.call, "CAMERA::SET_CAM_ACTIVE", "i32,b->", h, true)
    pcall(vise.native.call, "CAMERA::RENDER_SCRIPT_CAMS", "b,b,i32,b,b,i32->", true, false, 0, true, false, 0)
    return true
end

local function cam_set(x: number, y: number, z: number, rx: number, rz: number, fov: number)
    local h = cam.h
    if h == nil then
        return
    end
    pcall(vise.native.call, "CAMERA::SET_CAM_COORD", "i32,v3,b->", h, x, y, z, false)
    pcall(vise.native.call, "CAMERA::SET_CAM_ROT", "i32,v3,i32,b->", h, rx, 0, rz, 2, false)
    pcall(vise.native.call, "CAMERA::SET_CAM_FOV", "i32,f32->", h, math.clamp(fov, 5, 130))
end

local function place(x: number, y: number, z: number, rx: number, rz: number, fov: number)
    if not (finite(x) and finite(y) and finite(z) and finite(rx) and finite(rz)) then
        return
    end
    if cam_ensure(x, y, z, rx, rz, fov) then
        cam_set(x, y, z, rx, rz, fov)
    end
end

local function gameplay_cam(): (number?, number, number, number, number, number)
    local ok, x, y, z = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_COORD", "->v3")
    if not ok or not finite(x) then
        return nil, 0, 0, 0, 0, 50
    end
    local okr, rx, _ry, rz = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if not okr or not finite(rx) or not finite(rz) then
        rx, rz = 0, L.heading() or 0
    end
    local okf, fov = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_FOV", "->f32")
    if not okf or type(fov) ~= "number" or fov < 5 or fov > 130 then
        fov = 50
    end
    return x, y, z, rx, rz, fov
end

-- rotation (radians, order 2) that looks from (x, y, z) at (tx, ty, tz); heading 0 faces +Y
local function look_at(x: number, y: number, z: number, tx: number, ty: number, tz: number): (number, number)
    local dx, dy, dz = tx - x, ty - y, tz - z
    local yaw = math.atan2(-dx, dy)
    local pitch = math.atan2(dz, math.sqrt(dx * dx + dy * dy))
    return pitch, yaw
end

local function screen_faded(): boolean
    local ok, out = pcall(vise.native.call, "CAMERA::IS_SCREEN_FADED_OUT", "->b")
    return ok and out == true
end

-- a cutscene owns the view: our camera steps aside (checked twice a second)
local function cutscene_playing(): boolean
    if now() >= cam.cut_at then
        cam.cut_at = now() + 0.5
        local ok, yes = pcall(vise.native.call, "ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b")
        cam.cut = ok and yes == true
    end
    return cam.cut
end

local function freeze(e: string?, yes: boolean)
    if e ~= nil and L.exists(e) then
        pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", e, yes)
    end
end

---------------------------------------------------------------------------------------------- free cam

local function freecam_tick(dt: number)
    local fc = st.fc
    local menu = L.is_open()
    local lx, ly, rx, ry = axis("LX"), axis("LY"), axis("RX"), axis("RY")
    local up = 0
    if not menu then
        if pad_down("RB") then
            up += 1
        end
        if pad_down("LB") then
            up -= 1
        end
        if key_down("W") then
            ly += 1
        end
        if key_down("S") then
            ly -= 1
        end
        if key_down("D") then
            lx += 1
        end
        if key_down("A") then
            lx -= 1
        end
        if key_down("SPACE") then
            up += 1
        end
        if key_down("CTRL") then
            up -= 1
        end
        if key_down("LEFT") then
            rx -= 1
        end
        if key_down("RIGHT") then
            rx += 1
        end
        if key_down("UP") then
            ry += 1
        end
        if key_down("DOWN") then
            ry -= 1
        end
        if type(IN.block_game) == "function" then
            -- the sticks and R1 / L1 / L3 fly the camera: the game must not also use them
            pcall(IN.block_game)
        end
    end
    local speed = 12
    if pad_down("LS") or key_down("SHIFT") then
        speed *= 4
    end
    fc.yaw -= math.clamp(rx, -1, 1) * 2.2 * dt
    fc.pitch = math.clamp(fc.pitch + math.clamp(ry, -1, 1) * 1.6 * dt, -1.45, 1.45)
    local cp = math.cos(fc.pitch)
    local fx, fy, fz = -math.sin(fc.yaw) * cp, math.cos(fc.yaw) * cp, math.sin(fc.pitch)
    local sx, sy = math.cos(fc.yaw), math.sin(fc.yaw)
    ly, lx = math.clamp(ly, -1, 1), math.clamp(lx, -1, 1)
    fc.x += (fx * ly + sx * lx) * speed * dt
    fc.y += (fy * ly + sy * lx) * speed * dt
    fc.z += (fz * ly + up) * speed * dt
    local fov = if R.fov ~= nil then R.fov.value else 50
    place(fc.x, fc.y, fc.z, fc.pitch, fc.yaw, fov)
    pcall(vise.native.call, "STREAMING::SET_FOCUS_POS_AND_VEL", "v3,v3->", fc.x, fc.y, fc.z, 0, 0, 0)
    st.focus = true
    -- Square (keyboard F): land there
    if not menu and (pad_pressed("X") or key_pressed("F")) then
        C.land()
    end
end

function C.freecam_start(): boolean
    if st.free then
        return true
    end
    local gx, gy, gz, grx, grz = gameplay_cam()
    if gx == nil then
        local px, py, pz = L.coords()
        if px == nil then
            return false
        end
        gx, gy, gz, grx, grz = px, py, pz + 1.5, 0, L.heading() or 0
    end
    st.fc = { x = gx, y = gy, z = gz, yaw = grz, pitch = math.clamp(grx, -1.45, 1.45) }
    local ped = L.ped()
    if ped ~= nil then
        local target = L.vehicle(ped) or ped
        freeze(target, true)
        st.frozen = target
    end
    cam_destroy()
    st.free = true
    return true
end

function C.freecam_stop()
    if not st.free then
        return
    end
    st.free = false
    if cam.mode == "free" then
        cam_destroy()
    end
    if st.frozen ~= nil then
        freeze(st.frozen, false)
        st.frozen = nil
    end
    st.focus = false
    pcall(vise.native.call, "STREAMING::CLEAR_FOCUS", "->")
end

function C.freecam_on(): boolean
    return st.free
end

-- Square: teleports you (and your vehicle) to the free cam and ends it (both Free cam rows go off).
function C.land()
    local x, y, z = st.fc.x, st.fc.y, st.fc.z
    if not (finite(x) and finite(y) and finite(z)) then
        return
    end
    if R.free ~= nil then
        L.set(R.free, false)
    end
    if R.free2 ~= nil then
        L.set(R.free2, false)
    end
    C.freecam_stop()
    local tp = if type(L.world) == "table" then L.world.teleport else nil
    if type(tp) == "function" then
        -- World's teleport (job): streams the ground and lands you on it
        if not L.run("Free cam landing", function()
            tp(x, y, nil, nil)
        end) then
            L.notify("Busy: a teleport is still running")
        end
        return
    end
    local ped = L.ped()
    if ped ~= nil then
        local target = L.vehicle(ped) or ped
        pcall(vise.native.call, "ENTITY::SET_ENTITY_COORDS", "h,v3,b,b,b,b,f32->", target, x, y, z, false, false, false, false, 0.0)
        L.notify("Landed at the camera")
    end
end

---------------------------------------------------------------------------------------------- wardrobe cam

-- framing: target height above the ped's root, distance (zoom 0) and the closest distance (zoom 1)
local PARTS = {
    { name = "Face", z = 0.62, far = 1.2, near = 0.45 },
    { name = "Upper body", z = 0.35, far = 2.0, near = 0.9 },
    { name = "Legs", z = -0.45, far = 2.0, near = 0.9 },
    { name = "Full body", z = 0.0, far = 4.0, near = 2.2 },
}
C.PARTS = PARTS

function C.wardrobe_part(): string
    local p = PARTS[st.wd.part]
    return if p ~= nil then p.name else "?"
end

function C.wardrobe_start(): (boolean, string?)
    local ped = L.ped()
    if ped == nil then
        return false, "No player right now"
    end
    if L.vehicle(ped) ~= nil then
        return false, "Wardrobe cam: on foot only"
    end
    local h = L.heading(ped) or 0
    -- start in front of the character, looking at it
    st.wd.yaw = h + math.pi
    st.wd.zoom = 0.35
    st.wd.part = 4
    freeze(ped, true)
    st.wfrozen = ped
    return true, nil
end

function C.wardrobe_stop()
    if st.wfrozen ~= nil then
        freeze(st.wfrozen, false)
        st.wfrozen = nil
    end
    if cam.mode == "wardrobe" then
        cam_destroy()
    end
end

local function wardrobe_tick(dt: number, ped: string): boolean
    if L.vehicle(ped) ~= nil then
        return false
    end
    local w = st.wd
    -- right stick: turn and zoom; L3 (keyboard Z): face / upper body / legs / full body
    w.yaw += axis("RX") * 2.0 * dt
    w.zoom = math.clamp(w.zoom + axis("RY") * 0.9 * dt, 0, 1)
    local ls = pad_down("LS")
    if (ls and not w.ls) or key_pressed("Z") then
        w.part = (w.part % #PARTS) + 1
        L.menu_notice("Wardrobe cam: " .. PARTS[w.part].name)
    end
    w.ls = ls
    local p = PARTS[w.part]
    local px, py, pz = L.coords(ped)
    if px == nil then
        return false
    end
    local d = p.far + (p.near - p.far) * w.zoom
    local tz = pz + p.z
    local x = px - math.sin(w.yaw) * d
    local y = py + math.cos(w.yaw) * d
    local z = tz + 0.05
    local rx, rz = look_at(x, y, z, px, py, tz)
    place(x, y, z, rx, rz, 45)
    return true
end

---------------------------------------------------------------------------------------------- orbit / top-down

local function orbit_tick(dt: number, ped: string)
    local px, py, pz = L.coords(L.vehicle(ped) or ped)
    if px == nil then
        return
    end
    local speed = if R.orbit_speed ~= nil then R.orbit_speed.value else 20
    st.orbit = (st.orbit + math.rad(speed) * dt) % (2 * math.pi)
    local d = if R.orbit_dist ~= nil then R.orbit_dist.value else 6
    local x = px - math.sin(st.orbit) * d
    local y = py + math.cos(st.orbit) * d
    local z = pz + 0.6 + d * 0.18
    local rx, rz = look_at(x, y, z, px, py, pz + 0.4)
    local fov = if R.fov ~= nil then R.fov.value else 50
    place(x, y, z, rx, rz, fov)
end

local function topdown_tick(ped: string)
    local target = L.vehicle(ped) or ped
    local px, py, pz = L.coords(target)
    if px == nil then
        return
    end
    local gx, _gy, _gz, _grx, grz = gameplay_cam()
    local yaw = if gx ~= nil then grz else (L.heading(target) or 0)
    local hgt = if R.td_height ~= nil then R.td_height.value else 20
    -- straight down; the camera's up is the aim direction (gameplay camera heading)
    place(px, py, pz + hgt, -1.5607, yaw, 60)
    -- the red aim line, projected on the tick for the HUD
    local fx, fy = -math.sin(yaw), math.cos(yaw)
    local len = math.max(6, hgt * 0.6)
    local ax, ay = C.w2s(px, py, pz)
    local bx, by = C.w2s(px + fx * len, py + fy * len, pz)
    if ax ~= nil and bx ~= nil then
        C.frame = { ax, ay, bx, by }
    else
        C.frame = nil
    end
end

---------------------------------------------------------------------------------------------- driving / FOV

-- Driving camera presets: distance behind, height, FOV (0 = the game's)
local DRIVE = {
    nil,
    { 4.5, 1.5, 0 },
    { 9.0, 2.6, 0 },
    { 13.5, 3.6, 0 },
    { 5.5, 0.7, 70 },
}

local function gameplay_modes(ped: string)
    local fov_v = if R.fov ~= nil then R.fov.value else 50
    local drive = if R.drive ~= nil then R.drive.value else 1
    local fpveh = on(R.fpveh)
    local want: string? = nil
    local veh: string? = nil
    -- Self > First person (on foot) has its own script camera on foot: never fight it
    local fpr = self_fp_row()
    local self_fp = false
    if fov_v ~= 50 or drive > 1 or fpveh then
        local okd, dead = pcall(vise.native.call, "ENTITY::IS_ENTITY_DEAD", "h->b", ped)
        if not (okd and dead == true) and not screen_faded() and not cutscene_playing() then
            veh = L.vehicle(ped)
            self_fp = veh == nil and fpr ~= nil and fpr.value == true
            if veh ~= nil and fpveh then
                want = "fpveh"
            elseif veh ~= nil and drive > 1 then
                want = "drive"
            elseif fov_v ~= 50 and not self_fp then
                want = "fov"
            end
        end
    end
    if self_fp ~= cam.fp_was then
        cam.fp_was = self_fp
        if not self_fp and cam.h ~= nil then
            -- Self's camera just went away and switched script rendering off with it: build ours again
            cam_destroy(true)
            st.retry = 0
        end
    end
    if want == nil then
        if cam.h ~= nil then
            cam_destroy(self_fp)
        end
        return
    end
    local gx, gy, gz, grx, grz, gfov = gameplay_cam()
    if gx == nil then
        return
    end
    local scale = fov_v / 50
    local x, y, z, rx, rz, fov = gx, gy, gz, grx, grz, gfov * scale
    if want == "fpveh" then
        -- head bone (SKEL_Head 31086) as the VISE Menu scripted eye cam; fallback: ped + 0.65 m
        local px, py, pz = L.coords(ped)
        local okb, bx, by, bz = pcall(vise.native.call, "PED::GET_PED_BONE_COORDS", "h,i32,v3->v3", ped, 31086, 0, 0, 0)
        if okb and finite(bx) and px ~= nil and math.abs(bx - px) + math.abs(by - py) + math.abs(bz - pz) > 0.05 and math.abs(bz - pz) < 3 then
            x, y, z = bx, by, bz + 0.08
        elseif px ~= nil then
            x, y, z = px, py, pz + 0.65
        end
        rx = math.clamp(grx, -1.4, 1.4)
        fov = math.max(55, gfov) * scale
    elseif want == "drive" then
        local p = DRIVE[drive]
        local vx, vy, vz = L.coords(veh)
        if p == nil or vx == nil then
            return
        end
        local cp = math.cos(grx)
        local fx, fy = -math.sin(grz) * cp, math.cos(grz) * cp
        local len = math.sqrt(fx * fx + fy * fy)
        if len < 0.01 then
            fx, fy, len = 0, 1, 1
        end
        x = vx - fx / len * p[1]
        y = vy - fy / len * p[1]
        z = vz + p[2] - math.sin(grx) * p[1] * 0.5
        rx, rz = look_at(x, y, z, vx, vy, vz + 0.8)
        fov = (if p[3] > 0 then p[3] else gfov) * scale
    end
    cam.mode = want
    place(x, y, z, rx, rz, fov)
end

---------------------------------------------------------------------------------------------- shake / slow motion

local SHAKES = { 0, 0xEC6AA82D, 0x38208C89 } -- Off, HAND_SHAKE, DRUNK_SHAKE

local function shake_amount(): number
    return if R.shake_amt ~= nil then R.shake_amt.value / 10 else 1.0
end

-- Camera shake list / Shake amount changed (or re-asserted)
function C.shake_apply()
    local k = if R.shake ~= nil then R.shake.value else 1
    local h = SHAKES[k] or 0
    if h == 0 then
        if st.shake_kind ~= 1 then
            pcall(vise.native.call, "CAMERA::STOP_GAMEPLAY_CAM_SHAKING", "b->", true)
            pcall(vise.native.call, "CAMERA::SET_GAMEPLAY_CAM_SHAKE_AMPLITUDE", "f32->", 1.0)
        end
        st.shake_kind = 1
        return
    end
    st.shake_kind = k
    pcall(vise.native.call, "CAMERA::SHAKE_GAMEPLAY_CAM", "u32,f32->", h, shake_amount())
    pcall(vise.native.call, "CAMERA::SET_GAMEPLAY_CAM_SHAKE_AMPLITUDE", "f32->", shake_amount())
    st.shake_at = now() + 2
end

local function shake_tick()
    if st.shake_kind == 1 or now() < st.shake_at then
        return
    end
    st.shake_at = now() + 2
    -- something (a cutscene, a mission) stopped it: start it again
    local ok, shaking = pcall(vise.native.call, "CAMERA::IS_GAMEPLAY_CAM_SHAKING", "->b")
    if ok and shaking == false then
        C.shake_apply()
    end
end

-- the time scale the other rows ask for (Time / Self > Slow motion), 1.0 when none
local SLOWMO = { 1.0, 0.75, 0.5, 0.25 }
function C.wanted_time_scale(): number
    local r = find_row("time", "Slow motion") or find_row("self_movement", "Slow motion")
    if r ~= nil and r.kind == "list" then
        return SLOWMO[r.value] or 1.0
    end
    return 1.0
end

-- No slow-motion camera: after a hard crash (speed falls by 12 m/s within a tick or two) the
-- cinematic crash camera is closed and the time scale put back for 3 s.
local function noslow_tick(ped: string)
    local ns = st.noslow
    if not on(R.noslow) then
        ns.speed = 0
        return
    end
    local veh = L.vehicle(ped)
    local t = now()
    if veh ~= nil then
        local ok, sp = pcall(vise.native.call, "ENTITY::GET_ENTITY_SPEED", "h->f32", veh)
        if ok and finite(sp) then
            if ns.speed - sp > 12 then
                ns.crash_until = t + 3
            end
            ns.speed = sp
        end
    else
        ns.speed = 0
    end
    if t > ns.crash_until then
        ns.scale_set = false
        return
    end
    if t >= ns.exit_at then
        ns.exit_at = t + 0.25
        local okc, cin = pcall(vise.native.call, "CAMERA::IS_CINEMATIC_CAM_RENDERING", "->b")
        if okc and cin == true then
            pcall(vise.native.call, "CAMERA::_TRIGGER_CINEMATIC_CAM_EXIT", "->")
        end
        local menu_slow = type(L.shared) == "table" and L.shared.menu_time_scale == true
        if not menu_slow then
            pcall(vise.native.call, "MISC::SET_TIME_SCALE", "f32->", C.wanted_time_scale())
            ns.scale_set = true
        end
    end
end

---------------------------------------------------------------------------------------------- projection

local proj_x = buffer.create(16)
local proj_y = buffer.create(16)

-- world -> screen fractions (0..1), nil when off screen
function C.w2s(x: number, y: number, z: number): (number?, number?)
    local ok, vis = pcall(vise.native.call, "GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD", "v3,buf,buf->b", x, y, z, proj_x, proj_y)
    if not ok or vis ~= true then
        return nil, nil
    end
    local sx, sy = buffer.readf32(proj_x, 0), buffer.readf32(proj_y, 0)
    if sx ~= sx or sy ~= sy or sx < 0 or sx > 1 or sy < 0 or sy > 1 then
        return nil, nil
    end
    return sx, sy
end

---------------------------------------------------------------------------------------------- tick / unload

function C.bind(Lapi: any)
    L = Lapi
    IN = L.input
end

function C.tick(dt: number)
    shake_tick()
    local ped = L.ped()
    if ped == nil then
        C.frame = nil
        if cam.h ~= nil then
            cam_destroy()
        end
        return
    end
    noslow_tick(ped)
    if st.free then
        C.frame = nil
        if screen_faded() or cutscene_playing() then
            -- a cutscene or a loading fade owns the view: the free cam waits (still on, you stay frozen)
            -- and streaming goes back to the player
            if cam.h ~= nil then
                cam_destroy()
            end
            if st.focus then
                st.focus = false
                pcall(vise.native.call, "STREAMING::CLEAR_FOCUS", "->")
            end
            return
        end
        cam.mode = "free"
        freecam_tick(dt)
        return
    end
    local special: string? = nil
    if on(R.wardrobe) then
        special = "wardrobe"
    elseif on(R.orbit) then
        special = "orbit"
    elseif on(R.topdown) then
        special = "topdown"
    end
    if special ~= nil and (screen_faded() or cutscene_playing()) then
        -- a cutscene or a loading fade owns the view
        C.frame = nil
        if cam.h ~= nil then
            cam_destroy()
        end
        return
    end
    if special ~= cam.mode and cam.h ~= nil and (cam.mode == "wardrobe" or cam.mode == "orbit" or cam.mode == "topdown") then
        cam_destroy()
    end
    if special ~= "topdown" then
        C.frame = nil
    end
    if special == "wardrobe" then
        cam.mode = "wardrobe"
        if not wardrobe_tick(dt, ped) and R.wardrobe ~= nil then
            L.set(R.wardrobe, false)
            L.notify("Wardrobe cam: on foot only")
        end
        return
    elseif special == "orbit" then
        cam.mode = "orbit"
        orbit_tick(dt, ped)
        return
    elseif special == "topdown" then
        cam.mode = "topdown"
        topdown_tick(ped)
        return
    end
    gameplay_modes(ped)
end

-- "Disable all mods" / unload: every camera back to the game's
function C.reset_all()
    C.freecam_stop()
    C.wardrobe_stop()
    cam_destroy()
    C.frame = nil
    if st.shake_kind ~= 1 then
        st.shake_kind = 2 -- force the stop below
        if R.shake ~= nil then
            R.shake.value = 1
        end
        C.shake_apply()
    end
    if st.noslow.scale_set then
        st.noslow.scale_set = false
    end
end

function C.unload()
    C.reset_all()
end

return C
