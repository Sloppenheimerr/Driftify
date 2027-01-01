--!strict
-- drift/kick.luau - Clutch Kick button + Shift Lock technique.
--
-- Clutch Kick: a bindable key/pad button that dumps a brief torque surge on top
-- of the throttle controller's power trim (peak ~1.75x -> 1.0 over 0.55 s),
-- emulating a clutch kick without a gear change. Works in any transmission
-- mode (it only shapes the engine power the throttle module already writes).
--
-- Shift Lock: an option for Manual mode. A forced high-speed downshift
-- (Q / D-pad Down) bites the rear tyres for ~0.28 s through the game's
-- handbrake native (VEHICLE::SET_VEHICLE_HANDBRAKE, control input modifier on
-- C0C), like an un-rev-matched shift lock. Manual downshifts are allowed up
-- to 1.25x the rev limit while Shift Lock is ON (normal guard: limit - 400).
--
-- Bindings/toggle are saved in their own storage key (driftify_kick_v1), so
-- the main config schema is untouched. HUD: Throttle.status.kick / .lock ->
-- "KICK" / "SHIFT LOCK" in the drift card ASSIST line.
local K: any = {}

local KEY = "driftify_kick_v1"
local KICK_TIME = 0.55
local KICK_GAIN = 1.0
local KICK_COOLDOWN = 1.0
local LOCK_TIME = 0.28
local LOCK_COOLDOWN = 0.5
local LOCK_MIN_SPEED = 7.0
local FORCE_REV_MULT = 1.25

K.keys = {
    "C", "V", "B", "F", "G", "H", "J", "K", "L", "M", "N", "T", "Y", "U", "R",
    "PAGEUP", "PAGEDOWN",
}
K.pads = {
    { label = "None", pad = "" },
    { label = "D-Pad Up", pad = "DPAD_UP" },
    { label = "D-Pad Down", pad = "DPAD_DOWN" },
    { label = "D-Pad Left", pad = "DPAD_LEFT" },
    { label = "D-Pad Right", pad = "DPAD_RIGHT" },
    { label = "LB", pad = "LB" },
    { label = "RB", pad = "RB" },
    { label = "A", pad = "A" },
    { label = "B", pad = "B" },
    { label = "X", pad = "X" },
    { label = "Y", pad = "Y" },
    { label = "LS", pad = "LS" },
    { label = "RS", pad = "RS" },
}

K.key = "C"
K.pad = 1 -- None
K.shift_lock = false
K.clock = 0.0
K.kick_at = -99.0
K.kick_next = -99.0
K.lock_on = false
K.lock_until = -99.0
K.lock_next = -99.0
K.lock_veh = nil :: any
K.veh = nil :: any
-- Optional hooks set by driftify.luau: on-screen popup / status feedback.
K.on_kick = nil :: any
K.on_lock = nil :: any

local function load()
    local vs: any = (vise :: any)
    if type(vs) ~= "table" or type(vs.storage) ~= "table" then
        return
    end
    local ok, v = pcall(vs.storage.get, KEY)
    if ok and type(v) == "table" then
        local t: any = v
        if type(t.key) == "string" then
            for _, k in ipairs(K.keys) do
                if k == t.key then
                    K.key = k
                    break
                end
            end
        end
        if type(t.pad) == "number" and t.pad == t.pad then
            K.pad = math.clamp(math.floor(t.pad), 1, #K.pads)
        end
        if type(t.shift_lock) == "boolean" then
            K.shift_lock = t.shift_lock
        end
    end
end

local function save()
    local vs: any = (vise :: any)
    if type(vs) == "table" and type(vs.storage) == "table" then
        pcall(vs.storage.set, KEY, { key = K.key, pad = K.pad, shift_lock = K.shift_lock })
    end
end

load()

local function set_hb(veh: any, on: boolean): boolean
    if veh == nil then
        return false
    end
    local ok = pcall(vise.native.call, "VEHICLE::SET_VEHICLE_HANDBRAKE", "h,b->", veh, on)
    return ok == true
end

local function release_lock()
    if K.lock_on and K.lock_veh ~= nil then
        set_hb(K.lock_veh, false)
    end
    K.lock_on = false
    K.lock_veh = nil
    K.lock_until = -99.0
end

-- Programmatic toggle (used by Options > Disable all extras) + row sync.
K.set_shift_lock = function(on: boolean)
    K.shift_lock = on == true
    if not K.shift_lock then
        release_lock()
    end
    save()
    if K._lock_row ~= nil then
        K._lock_row.value = K.shift_lock
    end
end

local function pressed_kick(): boolean
    local inp: any = (vise :: any).input
    if type(inp) ~= "table" then
        return false
    end
    if type(inp.just_pressed) == "function" then
        local ok, v = pcall(inp.just_pressed, K.key)
        if ok and v == true then
            return true
        end
    end
    local p = K.pads[K.pad]
    if p ~= nil and p.pad ~= "" and type(inp.pad_just_pressed) == "function" then
        local ok, v = pcall(inp.pad_just_pressed, p.pad)
        if ok and v == true then
            return true
        end
    end
    return false
end

-- Torque multiplier for the throttle controller's power write (1.0 = no kick).
K.torque_mult = function(): number
    local el = K.clock - K.kick_at
    if el < 0.0 or el >= KICK_TIME then
        return 1.0
    end
    local p = el / KICK_TIME
    return 1.0 + KICK_GAIN * (1.0 - p) * (1.0 - p * 0.35)
end

-- (kick_active, shift_lock_active) for the throttle status / HUD assist line.
K.flags = function(): (boolean, boolean)
    local el = K.clock - K.kick_at
    return (el >= 0.0 and el < KICK_TIME), (K.lock_on == true)
end

-- Shift Lock rev guard helper for Manual downshifts (main DRIVE.update).
K.force_rev_ok = function(predicted_rpm: number?, limit_rpm: number): boolean
    if not K.shift_lock then
        return false
    end
    if predicted_rpm == nil then
        return true
    end
    return limit_rpm > 0.0 and predicted_rpm <= limit_rpm * FORCE_REV_MULT
end

-- Called from DRIVE.update when a Manual downshift is applied: bite the rear
-- tyres briefly through the game handbrake native, like a real shift lock.
K.on_downshift = function(veh: any, speed: number, from_g: number?, to_g: number?, clock: number?): boolean
    if type(clock) == "number" and clock == clock then
        K.clock = clock -- exact lock timing regardless of the 20 Hz sample phase
    end
    if not K.shift_lock or veh == nil then
        return false
    end
    if type(speed) ~= "number" or speed ~= speed or speed < LOCK_MIN_SPEED then
        return false
    end
    if K.clock < K.lock_next then
        return false
    end
    if K.lock_on then
        release_lock()
    end
    if set_hb(veh, true) then
        K.lock_on = true
        K.lock_veh = veh
        K.lock_until = K.clock + LOCK_TIME
        K.lock_next = K.clock + LOCK_TIME + LOCK_COOLDOWN
        vise.log(string.format("[driftify] SHIFT LOCK %s->%s speed=%.1f",
            tostring(from_g), tostring(to_g), speed))
        if type(K.on_lock) == "function" then
            pcall(K.on_lock)
        end
        return true
    end
    return false
end

-- 20 Hz update while in a vehicle (also with the menu open so an active lock
-- always expires). menu_open suppresses new kick presses from menu keys.
K.update = function(veh: any, clock: number, menu_open: boolean)
    K.clock = clock
    if K.veh ~= veh then
        if K.lock_on then
            release_lock()
        end
        K.veh = veh
        if veh ~= nil then
            set_hb(veh, false) -- clear any stale modifier from a previous session
        end
    end
    if K.lock_on then
        if clock >= K.lock_until then
            release_lock()
        else
            set_hb(K.lock_veh, true) -- re-assert on every 20 Hz step while the bite lasts
        end
    end
    if not menu_open and veh ~= nil and clock >= K.kick_next and pressed_kick() then
        K.kick_at = clock
        K.kick_next = clock + KICK_COOLDOWN
        vise.log(string.format("[driftify] CLUTCH KICK key=%s", tostring(K.key)))
        if type(K.on_kick) == "function" then
            pcall(K.on_kick)
        end
    end
end

-- Leaving the vehicle: make sure our handbrake modifier is released.
K.reset = function(veh: any)
    if K.lock_on then
        release_lock()
    end
    if veh ~= nil then
        set_hb(veh, false)
    end
    K.veh = nil
    K.kick_at = -99.0
    K.kick_next = -99.0
    K.lock_next = -99.0
end

-- Transmission submenu rows: Clutch Kick key, Clutch Kick pad, Shift Lock.
K.rows = function(ui: any): { any }
    local key_row: any
    key_row = ui.action("Clutch Kick key", function()
        local idx = 1
        for i, k in ipairs(K.keys) do
            if k == K.key then
                idx = i
                break
            end
        end
        K.key = K.keys[(idx % #K.keys) + 1]
        save()
        key_row.badge = K.key
    end, { id = "kick_key", badge = K.key,
           desc = "Keyboard key for Clutch Kick (brief torque surge, no gear change)." })
    local pad_row: any
    pad_row = ui.action("Clutch Kick pad", function()
        K.pad = (K.pad % #K.pads) + 1
        save()
        pad_row.badge = K.pads[K.pad].label
    end, { id = "kick_pad", badge = K.pads[K.pad].label,
           desc = "Controller button for Clutch Kick." })
    local lock_row = ui.toggle("Shift Lock", K.shift_lock, function(on: boolean)
        K.set_shift_lock(on)
    end, { id = "shift_lock",
           desc = "Manual: high-speed downshifts (Q / D-pad Down) briefly bite the rear tyres like a real shift lock." })
    K._lock_row = lock_row
    return { key_row, pad_row, lock_row }
end

return K
