--!strict
-- drift/teleport.luau - Teleport spots (built-in drift spots + custom spots),
-- checkpoint set/return with bindable hotkeys (default Unbound), and the
-- streaming warp state machine (verified GTA VI 1.0.2.1 natives).
-- Self-contained: no external mod or file is required for the spots.
-- Loaded from driftify.luau with require("@/drift/teleport").
--
-- Heading convention on this build: ENTITY::GET/SET_ENTITY_HEADING are RADIANS.

local T: any = {}

local STORE_KEY = "driftify_teleport_v1"
local MAX_CUSTOM = 16
-- Built-in drift spots (self-contained; heading in radians).
local BUILTIN: { any } = {
    { name = "Gelhorn Drag Parking Lot", x = -6674.090, y = 2665.320, z = 14.090, h = 2.3536 },
    { name = "VCIA Loops", x = -2658.542, y = 230.664, z = 21.413, h = 1.5924 },
    { name = "Panos Plaza Lot", x = -296.781, y = 794.682, z = 2.432, h = 4.9531 },
    { name = "Go-Kart Track", x = -206.191, y = 3728.970, z = 7.335, h = 5.8088 },
    { name = "Mnt Kal Downhill Turns", x = -3806.280, y = 6127.305, z = 228.182, h = 3.4835 },
    { name = "Gelhorn RW Access Roads", x = -6509.164, y = 2096.049, z = 28.013, h = 4.8807 },
    { name = "Millport Dock (Restricted)", x = -833.807, y = 7021.100, z = 4.536, h = 4.8811 },
}
local MIN_X, MAX_X = -10156.0, 4712.0
local MIN_Y, MAX_Y = -8574.0, 10742.0
local STREAM_MIN_WAIT = 0.20
local STREAM_TIMEOUT = 7.0
local READY_SAMPLES = 3
local SETTLE_TIME = 0.15
local CAPTURE_TIME = 8.0

-- Keys that can be bound to Set/Return checkpoint (no Driftify menu nav keys).
local KEY_NAMES: { string } = {
    "F7", "F8", "F9", "F10", "F11", "F12",
    "HOME", "END", "INSERT", "DELETE", "PAGEUP", "PAGEDOWN",
    "NUMPAD0", "NUMPAD1", "NUMPAD2", "NUMPAD3", "NUMPAD4",
    "NUMPAD5", "NUMPAD6", "NUMPAD7", "NUMPAD8", "NUMPAD9",
    "ADD", "SUBTRACT", "MULTIPLY", "DIVIDE",
    "A", "B", "C", "D", "G", "H", "I", "J", "K", "L", "M", "N",
    "O", "P", "R", "S", "T", "U", "V", "W", "X", "Y", "Z",
    "1", "2", "3", "4", "5", "6", "7", "8", "9", "0",
}

-- Controller combos for the checkpoint hotkeys: 2 buttons held at the same
-- time (same style as the menu shortcut, e.g. LB + D-Pad Right). Index 1 is
-- "Off" (unbound). Combos used by the Driftify menu/tune shortcuts are skipped
-- when cycling (ctx.reserved_pad).
local PAD_COMBOS: { { label: string, pad: { string } } } = {
    { label = "Off", pad = {} },
    { label = "LB + D-Pad Up", pad = { "LB", "DPAD_UP" } },
    { label = "LB + D-Pad Right", pad = { "LB", "DPAD_RIGHT" } },
    { label = "LB + D-Pad Down", pad = { "LB", "DPAD_DOWN" } },
    { label = "LB + D-Pad Left", pad = { "LB", "DPAD_LEFT" } },
    { label = "RB + D-Pad Up", pad = { "RB", "DPAD_UP" } },
    { label = "RB + D-Pad Right", pad = { "RB", "DPAD_RIGHT" } },
    { label = "RB + D-Pad Down", pad = { "RB", "DPAD_DOWN" } },
    { label = "RB + D-Pad Left", pad = { "RB", "DPAD_LEFT" } },
    { label = "LS + RS", pad = { "LS", "RS" } },
    { label = "LB + A", pad = { "LB", "A" } },
    { label = "RB + A", pad = { "RB", "A" } },
    { label = "LB + B", pad = { "LB", "B" } },
    { label = "RB + B", pad = { "RB", "B" } },
    { label = "LB + X", pad = { "LB", "X" } },
    { label = "RB + X", pad = { "RB", "X" } },
    { label = "LB + Y", pad = { "LB", "Y" } },
    { label = "RB + Y", pad = { "RB", "Y" } },
}

local ctx: any = nil
local clock = 0.0

-- Persistent state
local custom: { any } = {}
local checkpoint: any = nil
local undo_pos: any = nil -- position before the most recent teleport
local bind_set = ""
local bind_return = ""
local bind_set_pad = 1 -- index into PAD_COMBOS (1 = Off)
local bind_return_pad = 1

-- Menu rows (built once, mutated by sync_* so hidden spots stay out of the list)
local rows_misc: { [string]: any } = {}
local rows_spots: { any } = {}
local rows_custom: { any } = {}

-- Row currently showing the "Loading..." teleport feedback (restored on finish).
local loading_row: any = nil
local loading_badge: any = nil
local loading_label: any = nil
local loading_desc: any = nil

local function set_loading_row(row: any)
    if row == nil then
        return
    end
    if loading_row ~= nil and loading_row ~= row then
        loading_row.badge = loading_badge
        loading_row.label = loading_label
        loading_row.desc = loading_desc
    end
    loading_row = row
    loading_badge = row.badge
    loading_label = row.label
    loading_desc = row.desc
    row.badge = "Loading..."
    row.desc = "Loading... waiting for the area to stream."
end

local function clear_loading_row()
    if loading_row ~= nil then
        loading_row.badge = loading_badge
        loading_row.label = loading_label
        loading_row.desc = loading_desc
        loading_row = nil
        loading_badge = nil
        loading_label = nil
        loading_desc = nil
    end
end

-- Key capture state
local capture_target: string? = nil
local capture_until = 0.0

-- Warp state machine
local W = {
    phase = "idle", target = nil :: any, is_veh = false,
    x = 0.0, y = 0.0, z = 0.0, h = 0.0,
    elapsed = 0.0, settle = 0.0, ready = 0, scene = false, label = "",
}

-- ---------------------------------------------------------------------------
-- Persistent state
-- ---------------------------------------------------------------------------

local function save_state()
    local data: any = { spots = {}, bind_set = bind_set, bind_return = bind_return,
        bind_set_pad = bind_set_pad, bind_return_pad = bind_return_pad }
    for _, s in ipairs(custom) do
        table.insert(data.spots, { name = s.name, x = s.x, y = s.y, z = s.z, h = s.h })
    end
    if checkpoint ~= nil then
        data.checkpoint = { x = checkpoint.x, y = checkpoint.y, z = checkpoint.z, h = checkpoint.h }
    end
    if undo_pos ~= nil then
        data.undo = { x = undo_pos.x, y = undo_pos.y, z = undo_pos.z, h = undo_pos.h }
    end
    pcall(vise.storage.set, STORE_KEY, data)
end

local function load_state()
    local ok, d = pcall(vise.storage.get, STORE_KEY)
    if not ok or type(d) ~= "table" then
        return
    end
    local t = d :: any
    if type(t.spots) == "table" then
        for _, s in ipairs(t.spots) do
            if type(s) == "table" and type(s.name) == "string" and #s.name > 0
                and type(s.x) == "number" and s.x == s.x
                and type(s.y) == "number" and s.y == s.y
                and type(s.z) == "number" and s.z == s.z then
                if #custom < MAX_CUSTOM then
                    local h = if type(s.h) == "number" and s.h == s.h then s.h else 0.0
                    table.insert(custom, { name = s.name, x = s.x, y = s.y, z = s.z, h = h })
                end
            end
        end
    end
    if type(t.checkpoint) == "table"
        and type(t.checkpoint.x) == "number" and t.checkpoint.x == t.checkpoint.x
        and type(t.checkpoint.y) == "number" and t.checkpoint.y == t.checkpoint.y
        and type(t.checkpoint.z) == "number" and t.checkpoint.z == t.checkpoint.z then
        local h = if type(t.checkpoint.h) == "number" and t.checkpoint.h == t.checkpoint.h then t.checkpoint.h else 0.0
        checkpoint = { x = t.checkpoint.x, y = t.checkpoint.y, z = t.checkpoint.z, h = h }
    end
    if type(t.undo) == "table"
        and type(t.undo.x) == "number" and t.undo.x == t.undo.x
        and type(t.undo.y) == "number" and t.undo.y == t.undo.y
        and type(t.undo.z) == "number" and t.undo.z == t.undo.z then
        local h = if type(t.undo.h) == "number" and t.undo.h == t.undo.h then t.undo.h else 0.0
        undo_pos = { x = t.undo.x, y = t.undo.y, z = t.undo.z, h = h }
    end
    if type(t.bind_set) == "string" then
        bind_set = if t.bind_set == "" or t.bind_set == "Unbound" then "" else tostring(t.bind_set)
    end
    if type(t.bind_return) == "string" then
        bind_return = if t.bind_return == "" or t.bind_return == "Unbound" then "" else tostring(t.bind_return)
    end
    if type(t.bind_set_pad) == "number" and t.bind_set_pad == t.bind_set_pad then
        bind_set_pad = math.clamp(math.floor(t.bind_set_pad), 1, #PAD_COMBOS)
    end
    if type(t.bind_return_pad) == "number" and t.bind_return_pad == t.bind_return_pad then
        bind_return_pad = math.clamp(math.floor(t.bind_return_pad), 1, #PAD_COMBOS)
    end
end

-- ---------------------------------------------------------------------------
-- Player helpers (all native calls happen inside the tick / menu callbacks)
-- ---------------------------------------------------------------------------

local function player_ped(): any?
    local ok, ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if ok and vise.native.handle_valid(ped) then
        return ped
    end
    return nil
end

local function move_target(): (any?, boolean)
    local ped = player_ped()
    if ped == nil then
        return nil, false
    end
    local ok_v, veh = pcall(vise.native.call, "PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
    if ok_v and vise.native.handle_valid(veh) then
        local ok_ex, ex = pcall(vise.native.call, "ENTITY::DOES_ENTITY_EXIST", "h->b", veh)
        if ok_ex and ex == true then
            return veh, true
        end
    end
    return ped, false
end

local function read_current(): any?
    local target, _ = move_target()
    if target == nil then
        return nil
    end
    local ok, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", target, true)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        return nil
    end
    local okh, h = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEADING", "h->f32", target)
    if not okh or type(h) ~= "number" then
        h = 0.0
    end
    return { x = x, y = y, z = z, h = h }
end

-- ---------------------------------------------------------------------------
-- Streaming warp state machine
-- ---------------------------------------------------------------------------

local function cancel_warp(reason: string)
    if W.target ~= nil then
        local ok, ex = pcall(vise.native.call, "ENTITY::DOES_ENTITY_EXIST", "h->b", W.target)
        if ok and ex == true then
            pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", W.target, false)
        end
    end
    if W.scene then
        pcall(vise.native.call, "STREAMING::LOAD_SCENE_STOP", "->")
        W.scene = false
    end
    pcall(vise.native.call, "STREAMING::CLEAR_FOCUS", "->")
    W.phase = "idle"
    W.target = nil
    clear_loading_row()
    if rows_misc.sync ~= nil then
        rows_misc.sync()
    end
    if reason ~= "" then
        ctx.status(reason)
    end
end

local function begin_warp(spot: any, label: string, source_row: any?)
    if ctx == nil or not vise.native.available() then
        return
    end
    local ped = player_ped()
    if ped == nil then
        ctx.status("Teleport: player not ready")
        return
    end
    local ok_sw, switching = pcall(vise.native.call, "STREAMING::IS_PLAYER_SWITCH_IN_PROGRESS", "->b")
    if ok_sw and switching == true then
        ctx.status("Teleport: player switch in progress")
        return
    end
    if W.phase ~= "idle" then
        cancel_warp("")
    end
    -- Remember where we were so the Undo teleport button can bring us back.
    local cur = read_current()
    if cur ~= nil then
        undo_pos = cur
        save_state()
    end
    local target, is_veh = move_target()
    if target == nil then
        target = ped
    end
    W.target = target
    W.is_veh = is_veh
    W.x = math.clamp(spot.x, MIN_X, MAX_X)
    W.y = math.clamp(spot.y, MIN_Y, MAX_Y)
    W.z = spot.z
    W.h = spot.h or 0.0
    W.label = label
    W.elapsed = 0.0
    W.settle = 0.0
    W.ready = 0
    W.phase = "streaming"
    pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", target, true)
    pcall(vise.native.call, "STREAMING::SET_FOCUS_POS_AND_VEL", "v3,v3->", W.x, W.y, W.z, 0.0, 0.0, 0.0)
    local ok_act, active = pcall(vise.native.call, "STREAMING::IS_LOAD_SCENE_ACTIVE", "->b")
    if ok_act and active == true then
        pcall(vise.native.call, "STREAMING::LOAD_SCENE_STOP", "->")
    end
    local ok_ls, started = pcall(vise.native.call, "STREAMING::LOAD_SCENE_START_SPHERE", "v3,f32,i32->b", W.x, W.y, W.z, 55.0, 0)
    W.scene = ok_ls and started == true
    pcall(vise.native.call, "STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", W.x, W.y, W.z)
    set_loading_row(source_row)
    ctx.status("Loading... teleporting to " .. label)
    pcall(vise.log, string.format("[driftify] TELEPORT start -> %s (%.1f, %.1f, %.1f)", label, W.x, W.y, W.z))
end

local function finish_placement(target: any)
    local land_z = W.z + (if W.is_veh then 0.6 else 0.3)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", target, W.x, W.y, land_z, false, false, false, 0.0)
    pcall(vise.native.call, "ENTITY::SET_ENTITY_HEADING", "h,f32->", target, W.h)
    if W.is_veh then
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,b,i32,b->b", target, true, 0, true)
    else
        pcall(vise.native.call, "ENTITY::PLACE_ENTITY_ON_GROUND_PROPERLY", "h,b->b", target, false)
    end
    pcall(vise.native.call, "ENTITY::FREEZE_ENTITY_POSITION", "h,b->", target, false)
    W.phase = "settling"
    W.settle = 0.0
end

-- ---------------------------------------------------------------------------
-- Checkpoint / spot actions
-- ---------------------------------------------------------------------------

function T.set_checkpoint(notify: boolean?)
    if ctx == nil then
        return
    end
    local pos = read_current()
    if pos == nil then
        ctx.status("Checkpoint: no position (get in a vehicle first)")
        return
    end
    checkpoint = { x = pos.x, y = pos.y, z = pos.z, h = pos.h }
    save_state()
    if rows_misc.sync ~= nil then
        rows_misc.sync()
    end
    local msg = string.format("Checkpoint set (%.0f, %.0f, %.0f)", pos.x, pos.y, pos.z)
    ctx.status(msg)
    if notify ~= false then
        ctx.popup("Checkpoint", msg)
    end
    pcall(vise.log, string.format("[driftify] CHECKPOINT set (%.2f, %.2f, %.2f) h=%.4f", pos.x, pos.y, pos.z, pos.h))
end

function T.return_to_checkpoint(source_row: any?)
    if ctx == nil then
        return
    end
    if checkpoint == nil then
        ctx.status("No checkpoint set")
        ctx.popup("Checkpoint", "No checkpoint set yet. Use Set checkpoint first.")
        return
    end
    begin_warp(checkpoint, "checkpoint", source_row)
end

function T.undo_teleport(source_row: any?)
    if ctx == nil then
        return
    end
    if undo_pos == nil then
        ctx.status("No previous teleport to undo")
        ctx.popup("Undo teleport", "No previous position yet. Teleport somewhere first.")
        return
    end
    begin_warp(undo_pos, "previous position", source_row)
end

function T.save_spot(name: string)
    if ctx == nil then
        return
    end
    local pos = read_current()
    if pos == nil then
        ctx.status("Save spot: no position (get in a vehicle first)")
        return
    end
    local nm = string.gsub(tostring(name or ""), "^%s*(.-)%s*$", "%1")
    if nm == "" then
        nm = string.format("Spot %d", #custom + 1)
    end
    if #nm > 24 then
        nm = string.sub(nm, 1, 24)
    end
    local replaced = false
    for i, s in ipairs(custom) do
        if string.lower(s.name) == string.lower(nm) then
            custom[i] = { name = nm, x = pos.x, y = pos.y, z = pos.z, h = pos.h }
            replaced = true
            break
        end
    end
    if not replaced then
        if #custom >= MAX_CUSTOM then
            ctx.status(string.format("Custom spots full (%d)", MAX_CUSTOM))
            return
        end
        table.insert(custom, { name = nm, x = pos.x, y = pos.y, z = pos.z, h = pos.h })
    end
    save_state()
    if rows_misc.sync ~= nil then
        rows_misc.sync()
    end
    local msg = if replaced then ("Updated spot " .. nm) else ("Saved spot " .. nm)
    ctx.status(msg)
    pcall(vise.log, string.format("[driftify] SPOT %s '%s' (%.2f, %.2f, %.2f)", if replaced then "updated" else "saved", nm, pos.x, pos.y, pos.z))
end

function T.delete_spot(idx: number)
    local s = custom[idx]
    if s == nil then
        return
    end
    table.remove(custom, idx)
    save_state()
    if rows_misc.sync ~= nil then
        rows_misc.sync()
    end
    if ctx ~= nil then
        ctx.status("Deleted spot " .. tostring(s.name))
    end
    pcall(vise.log, "[driftify] SPOT deleted '" .. tostring(s.name) .. "'")
end

-- ---------------------------------------------------------------------------
-- Menu rows
-- ---------------------------------------------------------------------------

local function sync_bind_rows()
    local row = rows_misc.bind_set
    if row ~= nil then
        row.badge = if capture_target == "set" then "Press key..."
            elseif bind_set ~= "" then bind_set else "Unbound"
    end
    row = rows_misc.bind_ret
    if row ~= nil then
        row.badge = if capture_target == "return" then "Press key..."
            elseif bind_return ~= "" then bind_return else "Unbound"
    end
    row = rows_misc.bind_set_pad
    if row ~= nil then
        local c = PAD_COMBOS[bind_set_pad]
        row.badge = if c ~= nil and #c.pad > 0 then c.label else "Unbound"
    end
    row = rows_misc.bind_ret_pad
    if row ~= nil then
        local c = PAD_COMBOS[bind_return_pad]
        row.badge = if c ~= nil and #c.pad > 0 then c.label else "Unbound"
    end
end

-- Cycle to the next controller combo, skipping the other checkpoint's combo and
-- any combo reserved by the Driftify menu/tune shortcuts (ctx.reserved_pad).
local function cycle_pad(cur: number, other: number): number
    local n = #PAD_COMBOS
    local idx = cur
    for _ = 1, n do
        idx = (idx % n) + 1
        local taken = idx == other
        if not taken and ctx ~= nil and type(ctx.reserved_pad) == "function" then
            local c = PAD_COMBOS[idx]
            if c ~= nil and #c.pad > 0 and ctx.reserved_pad(c.pad) == true then
                taken = true
            end
        end
        if not taken then
            return idx
        end
    end
    return cur
end

local function sync_checkpoint_rows()
    local r = rows_misc.set_one
    if r ~= nil then
        r.badge = if checkpoint ~= nil then "Set" else "-"
    end
    r = rows_misc.ret_one
    if r ~= nil then
        r.badge = if checkpoint ~= nil then "Ready" else "-"
        r.desc = if checkpoint ~= nil then
            string.format("Teleport back to the checkpoint (%.0f, %.0f, %.0f).", checkpoint.x, checkpoint.y, checkpoint.z)
        else
            "No checkpoint yet: use Set checkpoint first."
    end
    r = rows_misc.undo
    if r ~= nil then
        r.badge = if undo_pos ~= nil then "Back" else "-"
        r.desc = if undo_pos ~= nil then
            string.format("Undo the last teleport: return to (%.0f, %.0f, %.0f).", undo_pos.x, undo_pos.y, undo_pos.z)
        else
            "No previous teleport yet: teleport somewhere first."
    end
end

local function sync_spot_rows()
    for i, row in ipairs(rows_spots) do
        local s = BUILTIN[i]
        if s == nil then
            row.hidden = true
        else
            row.hidden = false
            row.label = s.name
            row.badge = string.format("%.0f°", math.deg(s.h) % 360)
            row.desc = string.format("Drift spot  |  %.0f, %.0f, %.0f  |  heading %.0f deg", s.x, s.y, s.z, math.deg(s.h) % 360)
        end
    end
end

local function sync_custom_rows()
    for i, row in ipairs(rows_custom) do
        local s = custom[i]
        if s == nil then
            row.hidden = true
        else
            row.hidden = false
            row.label = s.name
            row.badge = string.format("%d", i)
            row.desc = string.format("Custom spot  |  %.0f, %.0f, %.0f  |  heading %.0f deg", s.x, s.y, s.z, math.deg(s.h) % 360)
        end
    end
end

local function sync_all_rows()
    sync_bind_rows()
    sync_checkpoint_rows()
    sync_spot_rows()
    sync_custom_rows()
    if loading_row ~= nil then
        loading_row.badge = "Loading..."
        loading_row.desc = "Loading... waiting for the area to stream."
    end
end

local function arm_capture(which: string)
    capture_target = which
    capture_until = clock + CAPTURE_TIME
    sync_bind_rows()
    ctx.status(if which == "set" then "Press a key for Set checkpoint (8 s)..."
        else "Press a key for Return to checkpoint (8 s)...")
end

function T.make_rows(): { any }
    local ui = ctx.ui
    local rows: { any } = {}
    rows_misc.sync = sync_all_rows

    rows_misc.set_one = ui.action("Set checkpoint", function()
        T.set_checkpoint(true)
    end, { id = "tp_cp_set", badge = "-", desc = "Save your current position and heading as the checkpoint." })

    rows_misc.ret_one = ui.action("Return to checkpoint", function()
        T.return_to_checkpoint(rows_misc.ret_one)
    end, { id = "tp_cp_ret", badge = "-", desc = "No checkpoint yet: use Set checkpoint first." })

    rows_misc.undo = ui.action("Undo teleport", function()
        T.undo_teleport(rows_misc.undo)
    end, { id = "tp_cp_undo", badge = "-", desc = "No previous teleport yet: teleport somewhere first." })

    rows_misc.bind_set = ui.action("Set checkpoint key", function()
        arm_capture("set")
    end, { id = "tp_bind_set", badge = "Unbound", desc = "Accept, then press a key to bind Set checkpoint. Default Unbound." })

    rows_misc.bind_ret = ui.action("Return checkpoint key", function()
        arm_capture("return")
    end, { id = "tp_bind_ret", badge = "Unbound", desc = "Accept, then press a key to bind Return to checkpoint. Default Unbound." })

    rows_misc.bind_set_pad = ui.action("Set checkpoint pad", function()
        bind_set_pad = cycle_pad(bind_set_pad, bind_return_pad)
        save_state()
        sync_bind_rows()
        local c = PAD_COMBOS[bind_set_pad]
        ctx.status("Set checkpoint pad: " .. ((c and c.label) or "Off"))
    end, { id = "tp_bind_set_pad", badge = "Unbound",
           desc = "Controller combo (2 buttons held together) to set the checkpoint. Press to cycle; Off = unbound." })

    rows_misc.bind_ret_pad = ui.action("Return checkpoint pad", function()
        bind_return_pad = cycle_pad(bind_return_pad, bind_set_pad)
        save_state()
        sync_bind_rows()
        local c = PAD_COMBOS[bind_return_pad]
        ctx.status("Return checkpoint pad: " .. ((c and c.label) or "Off"))
    end, { id = "tp_bind_ret_pad", badge = "Unbound",
           desc = "Controller combo (2 buttons held together) to return to the checkpoint. Press to cycle; Off = unbound." })

    rows_misc.clear = ui.action("Clear checkpoint keys", function()
        capture_target = nil
        bind_set = ""
        bind_return = ""
        bind_set_pad = 1
        bind_return_pad = 1
        save_state()
        sync_bind_rows()
        ctx.status("Checkpoint keys cleared (Unbound)")
    end, { id = "tp_bind_clear", badge = "", desc = "Unbind both checkpoint hotkeys (keyboard + controller)." })

    rows_misc.save = ui.action("Save current spot...", function()
        ui.keyboard({
            title = "Spot name",
            value = "",
            max = 24,
            on_done = function(text: string)
                T.save_spot(text)
            end,
        }):open()
    end, { id = "tp_save_spot", badge = "", desc = "Save your current position as a custom teleport spot." })

    table.insert(rows, ui.header("CHECKPOINT"))
    table.insert(rows, rows_misc.set_one)
    table.insert(rows, rows_misc.ret_one)
    table.insert(rows, rows_misc.undo)
    table.insert(rows, rows_misc.bind_set)
    table.insert(rows, rows_misc.bind_ret)
    table.insert(rows, rows_misc.bind_set_pad)
    table.insert(rows, rows_misc.bind_ret_pad)
    table.insert(rows, rows_misc.clear)

    table.insert(rows, ui.header("DRIFT SPOTS"))
    for i = 1, #BUILTIN do
        local idx = i
        local row: any
        row = ui.action("Spot " .. tostring(i), function()
            local s = BUILTIN[idx]
            if s ~= nil then
                begin_warp(s, s.name, row)
            else
                ctx.status("No spot in this slot")
            end
        end, { id = "tp_s" .. tostring(i), badge = "", desc = "" })
        table.insert(rows_spots, row)
        table.insert(rows, row)
    end

    table.insert(rows, ui.header("CUSTOM SPOTS"))
    for i = 1, MAX_CUSTOM do
        local idx = i
        local sub_menu: any
        local go_row: any
        go_row = ui.action("Teleport here", function()
            local s = custom[idx]
            if s ~= nil then
                begin_warp(s, s.name, go_row)
            else
                ctx.status("Spot no longer exists")
            end
        end, { id = "tp_c_go_" .. tostring(i), desc = "Warp to this spot." })
        sub_menu = ui.menu("Spot", {
            go_row,
            ui.action("Rename spot...", function()
                local s = custom[idx]
                if s == nil then
                    return
                end
                ui.keyboard({
                    title = "Spot name",
                    value = s.name,
                    max = 24,
                    on_done = function(text: string)
                        local cur = custom[idx]
                        if cur == nil then
                            return
                        end
                        local nm = string.gsub(tostring(text or ""), "^%s*(.-)%s*$", "%1")
                        if nm == "" then
                            return
                        end
                        if #nm > 24 then
                            nm = string.sub(nm, 1, 24)
                        end
                        cur.name = nm
                        save_state()
                        sync_custom_rows()
                        ctx.status("Renamed spot to " .. nm)
                    end,
                }):open()
            end, { id = "tp_c_ren_" .. tostring(i), desc = "Change the spot name." }),
            ui.action("Delete spot", function()
                T.delete_spot(idx)
                if type(ui.unfocus) == "function" then
                    ui.unfocus(sub_menu)
                end
            end, { id = "tp_c_del_" .. tostring(i), desc = "Remove this custom spot." }),
        })
        local row = ui.submenu("Custom " .. tostring(i), sub_menu, { id = "tp_c" .. tostring(i), badge = "" })
        table.insert(rows_custom, row)
        table.insert(rows, row)
    end
    table.insert(rows, rows_misc.save)

    sync_all_rows()
    return rows
end

-- ---------------------------------------------------------------------------
-- Tick: key capture, hotkeys, warp state machine
-- ---------------------------------------------------------------------------

function T.tick(dt: number, menu_open: boolean)
    if ctx == nil then
        return
    end
    local d = math.clamp(dt or 0.0, 0.0, 0.25)
    clock += d
    local inp = (vise :: any).input
    local can_poll = type(inp) == "table" and type(inp.just_pressed) == "function"

    -- Key capture (armed from the Teleport tab; cancels when the menu closes)
    if capture_target ~= nil then
        if not menu_open then
            capture_target = nil
            sync_bind_rows()
            ctx.status("Key bind cancelled")
        elseif clock >= capture_until then
            capture_target = nil
            sync_bind_rows()
            ctx.status("Key bind timed out")
        elseif can_poll then
            local which = capture_target
            for _, k in ipairs(KEY_NAMES) do
                local ok, hit = pcall(inp.just_pressed, k)
                if ok and hit == true then
                    local other = if which == "set" then bind_return else bind_set
                    if k == other then
                        ctx.status(k .. " is already the other checkpoint key")
                    elseif type(ctx.reserved) == "function" and ctx.reserved(k) then
                        ctx.status(k .. " is already used by a Driftify shortcut")
                    else
                        if which == "set" then
                            bind_set = k
                        else
                            bind_return = k
                        end
                        capture_target = nil
                        save_state()
                        sync_bind_rows()
                        ctx.status(string.format("%s checkpoint key: %s",
                            if which == "set" then "Set" else "Return", k))
                    end
                    break
                end
            end
        end
    end

    -- Hotkeys (only while the menu is closed).
    -- Controller combos (2 buttons held together) use UI.input.combo, which is
    -- edge-triggered and polled every tick so its held state stays fresh; the
    -- action only fires when the menu is closed and no key capture is armed.
    local set_pad_hit = false
    local ret_pad_hit = false
    local uic = ctx.ui ~= nil and ctx.ui.input or nil
    local combo_fn = if type(uic) == "table" then uic.combo else nil
    if type(combo_fn) == "function" then
        local cset = PAD_COMBOS[bind_set_pad]
        if cset ~= nil and #cset.pad > 0 then
            local ok, hit = pcall(combo_fn, "tp_set_pad", nil, cset.pad)
            set_pad_hit = ok and hit == true
        end
        local cret = PAD_COMBOS[bind_return_pad]
        if cret ~= nil and #cret.pad > 0 then
            local ok, hit = pcall(combo_fn, "tp_ret_pad", nil, cret.pad)
            ret_pad_hit = ok and hit == true
        end
    end
    if not menu_open and capture_target == nil then
        local set_hit = set_pad_hit
        if can_poll and bind_set ~= "" then
            local ok, hit = pcall(inp.just_pressed, bind_set)
            if ok and hit == true then
                set_hit = true
            end
        end
        if set_hit then
            T.set_checkpoint(true)
        end
        local ret_hit = ret_pad_hit
        if can_poll and bind_return ~= "" then
            local ok, hit = pcall(inp.just_pressed, bind_return)
            if ok and hit == true then
                ret_hit = true
            end
        end
        if ret_hit then
            T.return_to_checkpoint(rows_misc.ret_one)
        end
    end

    -- Streaming warp
    if W.phase == "streaming" then
        W.elapsed += d
        local target = W.target
        if target == nil then
            cancel_warp("Teleport cancelled")
        else
            local ok_ex, exists = pcall(vise.native.call, "ENTITY::DOES_ENTITY_EXIST", "h->b", target)
            if not ok_ex or exists ~= true then
                cancel_warp("Teleport cancelled (target gone)")
            else
                pcall(vise.native.call, "STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", W.x, W.y, W.z)
                local scene_loaded = true
                if W.scene then
                    local ok_l, loaded = pcall(vise.native.call, "STREAMING::IS_LOAD_SCENE_LOADED", "->b")
                    scene_loaded = ok_l and loaded == true
                end
                local ok_col, col_ready = pcall(vise.native.call, "ENTITY::HAS_COLLISION_LOADED_AROUND_POSITION", "v3->b", W.x, W.y, W.z)
                if scene_loaded and ok_col and col_ready == true then
                    W.ready += 1
                else
                    W.ready = 0
                end
                if (W.elapsed >= STREAM_MIN_WAIT and W.ready >= READY_SAMPLES) or W.elapsed >= STREAM_TIMEOUT then
                    finish_placement(target)
                end
            end
        end
    elseif W.phase == "settling" then
        W.settle += d
        if W.settle >= SETTLE_TIME then
            if W.scene then
                pcall(vise.native.call, "STREAMING::LOAD_SCENE_STOP", "->")
                W.scene = false
            end
            pcall(vise.native.call, "STREAMING::CLEAR_FOCUS", "->")
            local label = W.label
            W.phase = "idle"
            W.target = nil
            clear_loading_row()
            if rows_misc.sync ~= nil then
                rows_misc.sync()
            end
            ctx.status("Arrived: " .. label)
            pcall(vise.log, "[driftify] TELEPORT done -> " .. label)
        end
    end
end

function T.on_open()
    if ctx == nil then
        return
    end
    if rows_misc.sync ~= nil then
        rows_misc.sync()
    end
end

function T.init(c: any)
    ctx = c
    load_state()
end

return T
