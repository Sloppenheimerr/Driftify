-- Offline logic test harness for driftify.luau (mock VISE + mock ui_kit).
local failures = 0
local function check(cond, msg)
    if cond then
        print("  ok   " .. msg)
    else
        failures += 1
        print("  FAIL " .. msg)
    end
end

-- ---------------------------------------------------------------- helpers
local function joaat(text)
    local h = 0
    for i = 1, #text do
        local c = string.byte(text, i)
        if c >= 65 and c <= 90 then c += 32 end
        h = bit32.band(h + c, 0xFFFFFFFF)
        h = bit32.band(h + bit32.lshift(h, 10), 0xFFFFFFFF)
        h = bit32.bxor(h, bit32.rshift(h, 6))
    end
    h = bit32.band(h + bit32.lshift(h, 3), 0xFFFFFFFF)
    h = bit32.bxor(h, bit32.rshift(h, 11))
    h = bit32.band(h + bit32.lshift(h, 15), 0xFFFFFFFF)
    return h
end
check(joaat("fGravity") == 0xA32079A6, "joaat(fGravity) matches VISE core hash")

local function deepcopy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[deepcopy(k)] = deepcopy(x) end
    return out
end

local function handle(tag)
    local s = tag
    while #s < 16 do s ..= "\0" end
    return string.sub(s, 1, 16)
end

-- ---------------------------------------------------------------- mock world
local storage = {}
local logs = {}
local wallet = 50000
local calls = {}
local disabled_actions = {}
local writes = {}
-- mock of the plugin's final-drive watcher (fd_set + gear RPC) lives on `vise` (register budget)
local hud_events = {}
local label_sets = {}
local hints = {}
local notices = {}
local player_control = true
CTRL_IN = { steer = 0.0, throttle = 0.0, brake = 0.0, handbrake = 0.0 }

local FIELD_DEFAULT = {
    fGravity = { 9.8, -100, 100 },
    fInitialDriveMaxFlatVel = { 69.63, 0.1, 300 },
    fCheatPowerIncrease = { 1.0, 0.1, 20 },
    fTopSpeedModifierPct = { 0.0, -99, 100 },
    fSteeringLock = { 40.0, 0, 100 },
    fHandBrakeForce = { 0.7, 0, 100 },
    fLowSpeedTractionLossMult = { 1.0, 0, 100 },
    fDriveBiasFront = { 0.2, 0, 1 },
    fTractionBias = { 0.5, 0, 1 },
    fFinalDriveRatio = { 3.5, 0.1, 20 },
    fTyreFrictionFront = { 0.50, 0, 100 },
    fTyreFrictionRear = { 0.55, 0, 100 },
    fTyreGripFrontPeak = { 0.38, 0, 100 },
    fTyreGripFrontSlide = { 0.30, 0, 100 },
    fTyreGripFrontCurve = { 0.30, 0, 100 },
    fTyreGripRearPeak = { 0.38, 0, 100 },
    fTyreGripRearSlide = { 0.30, 0, 100 },
    fTyreGripRearCurve = { 0.30, 0, 100 },
    fMaxSpeedScale = { 1.0, 0, 10 },
    fDeformationScale = { 1.0, 0, 10 },
    fBrakeForce = { 1.0, 0, 100 },
    fCustomSpeedMult0 = { 0.7, 0, 10 },
    fNitrousLevel = { 0.0, 0, 10000 },
}
local RANGE = {}
local INIT = {}
for name, t in pairs(FIELD_DEFAULT) do
    RANGE[joaat(name)] = { name, t[2], t[3] }
    INIT[joaat(name)] = t[1]
end

local CAR_STOCKS = {
    ["0xFR36"] = {
        fGravity = 9.8, fInitialDriveMaxFlatVel = 69.63, fSteeringLock = 40.0,
        fHandBrakeForce = 0.7, fLowSpeedTractionLossMult = 1.0, fDriveBiasFront = 0.2,
        fTractionBias = 0.5, fFinalDriveRatio = 3.5,
        fTyreFrictionFront = 0.50, fTyreFrictionRear = 0.55,
        fTyreGripFrontPeak = 0.38, fTyreGripFrontSlide = 0.30, fTyreGripFrontCurve = 0.30,
        fTyreGripRearPeak = 0.38, fTyreGripRearSlide = 0.30, fTyreGripRearCurve = 0.30,
    },
    ["0xRWDONLY"] = {
        fGravity = 9.8, fInitialDriveMaxFlatVel = 69.63, fSteeringLock = 40.0,
        fHandBrakeForce = 0.7, fLowSpeedTractionLossMult = 1.0, fDriveBiasFront = 0.0,
        fTractionBias = 0.5, fFinalDriveRatio = 3.5,
        fTyreFrictionFront = 0.50, fTyreFrictionRear = 0.55,
        fTyreGripFrontPeak = 0.38, fTyreGripFrontSlide = 0.30, fTyreGripFrontCurve = 0.30,
        fTyreGripRearPeak = 0.38, fTyreGripRearSlide = 0.30, fTyreGripRearCurve = 0.30,
    },
    ["0xCYPHER"] = {
        fGravity = 9.8, fInitialDriveMaxFlatVel = 58.45, fSteeringLock = 35.0,
        fHandBrakeForce = 0.5, fLowSpeedTractionLossMult = 0.9, fDriveBiasFront = 0.5,
        fTractionBias = 0.5, fFinalDriveRatio = 3.5,
        fTyreFrictionFront = 0.46, fTyreFrictionRear = 0.52,
        fTyreGripFrontPeak = 0.36, fTyreGripFrontSlide = 0.28, fTyreGripFrontCurve = 0.29,
        fTyreGripRearPeak = 0.40, fTyreGripRearSlide = 0.32, fTyreGripRearCurve = 0.31,
    },
}

local cars = {}
local world = nil
local in_vehicle = true

local function make_car(tag, model, plate)
    local c = {
        tag = tag, veh = handle(tag), model = model, plate = plate or tag,
        fields = {}, slot_item = 0, slots = {}, reduce_grip = false, exists = true,
        override_inputs = false, steer_in = nil, throttle_in = nil, brake_in = nil, handbrake_in = false,
        speed = 0.0, slip_deg = 0.0,
        gear = 1, gear_count = 6, gear_max = 5, gear_min = 0,
        ratios = { [0] = 3.5, [1] = 3.5, [2] = 2.1, [3] = 1.45, [4] = 1.05, [5] = 0.8 },
        rpm = 800.0,
    }
    for h, v in pairs(INIT) do c.fields[h] = v end
    for name, v in pairs(CAR_STOCKS[model]) do c.fields[joaat(name)] = v end
    cars[tag] = c
    return c
end

local function use_car(tag)
    world = cars[tag]
    in_vehicle = true
end

local function on_foot()
    in_vehicle = false
end

local function car_by_veh(h)
    for _, c in pairs(cars) do
        if c.veh == h then return c end
    end
    return nil
end

local DRIFT_ITEM = 0x94983855
local MODEL_LABEL = { ["0xFR36"] = "FR36", ["0xCYPHER"] = "CYPHER", ["0xRWDONLY"] = "RWDONLY" }

local function native_call(name, sig, ...)
    table.insert(calls, name)
    local a = table.pack(...)
    if name == "PLAYER::PLAYER_PED_ID" then
        return handle("ped")
    elseif name == "PAD::DISABLE_CONTROL_ACTION" then
        table.insert(disabled_actions, { pad = a[1], hash = a[2], disable = a[3] })
        return nil
    elseif name == "PLAYER::SET_PLAYER_CONTROL" then
        player_control = a[2] ~= 0
        return nil
    elseif name == "PAD::GET_CONTROL_NORMAL" then
        local act = a[2]
        if act == joaat("INPUT_VEH_MOVE_LR") then return CTRL_IN.steer
        elseif act == joaat("INPUT_VEH_ACCELERATE") then return CTRL_IN.throttle
        elseif act == joaat("INPUT_VEH_BRAKE") then return CTRL_IN.brake
        elseif act == joaat("INPUT_VEH_HANDBRAKE") then return CTRL_IN.handbrake end
        return 0.0
    elseif name == "PAD::IS_CONTROL_PRESSED" then
        if a[2] == joaat("INPUT_VEH_HANDBRAKE") then return CTRL_IN.handbrake >= 0.5 end
        return false
    elseif name == "VEHICLE::_SET_VEHICLE_OVERRIDE_CONTROL_INPUTS" then
        local c = car_by_veh(a[1])
        if c ~= nil then c.override_inputs = a[2] == true end
        return nil
    elseif name == "VEHICLE::_SET_VEHICLE_CONTROL_INPUT_FLOAT" then
        local c = car_by_veh(a[1])
        local key, v = a[2], a[3]
        if c ~= nil then
            if key == 0x74D5E091 then c.steer_in = v
            elseif key == 0xEA0151DC then c.throttle_in = v
            elseif key == 0x0E83633C then c.brake_in = v
            end
        end
        return nil
    elseif name == "VEHICLE::SET_VEHICLE_HANDBRAKE" then
        local c = car_by_veh(a[1])
        if c ~= nil then c.handbrake_in = a[2] == true end
        return nil
    elseif name == "PED::GET_VEHICLE_PED_IS_USING" then
        if in_vehicle and world ~= nil then return world.veh end
        return nil
    elseif name == "ENTITY::DOES_ENTITY_EXIST" then
        local c = car_by_veh(a[1])
        return c ~= nil and c.exists == true
    elseif name == "ENTITY::GET_ENTITY_MODEL" then
        local c = car_by_veh(a[1])
        return c and c.model or "0xNONE"
    elseif name == "VEHICLE::GET_DISPLAY_NAME_FROM_VEHICLE_MODEL" then
        return 0x1234
    elseif name == "VISE::_GET_TEXT_LABEL" then
        local buf = a[2]
        local text = MODEL_LABEL[world.model] or "CAR"
        buffer.writestring(buf, 0, text, #text)
        return #text
    elseif name == "VISE::_GET_VEHICLE_PLATE_TEXT" then
        local c = car_by_veh(a[1])
        local text = if c ~= nil then c.plate else ""
        if text == nil or text == "" then return 0 end
        buffer.writestring(a[2], 0, text, #text)
        return #text
    elseif name == "VISE::_ADD_CASH" then
        local delta = a[2]
        if delta == 0 then return wallet end
        local nb = wallet + delta
        if nb < 0 then nb = 0 end
        wallet = nb
        return nb
    elseif name == "VISE::_GET_VEHICLE_HANDLING_F32" then
        local c = car_by_veh(a[1])
        if c == nil then return false, 0.0 end
        local h = a[2]
        local v = c.fields[h]
        if v == nil then return false, 0.0 end
        return true, v
    elseif name == "VISE::_SET_VEHICLE_HANDLING_F32" then
        local c = car_by_veh(a[1])
        if c == nil then return false end
        local h, v = a[2], a[3]
        local r = RANGE[h]
        if r == nil or v ~= v or v < r[2] or v > r[3] then
            return false
        end
        c.fields[h] = v
        table.insert(writes, "set:" .. r[1] .. "=" .. string.format("%.4f", v))
        return true
    elseif name == "VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE" then
        local c = car_by_veh(a[1])
        if c == nil then return nil end
        local delta = a[2]
        c.fields[joaat("fCheatPowerIncrease")] = delta + 1.0
        table.insert(writes, "power:" .. string.format("%.4f", delta))
        return nil
    elseif name == "VEHICLE::MODIFY_VEHICLE_TOP_SPEED" then
        local c = car_by_veh(a[1])
        if c == nil then return nil end
        local pct = a[2]
        if pct < -99 then pct = -99 elseif pct > 100 then pct = 100 end
        c.fields[joaat("fTopSpeedModifierPct")] = pct
        -- Emulate the game's physics tick (FUN_1424e5910): the max-speed factor
        -- (C10+0x8C) follows 1 + pct/100 and the final drive is re-divided by
        -- it, so a top-speed % lengthens the gearing.
        local m_old = c.fields[joaat("fMaxSpeedScale")] or 1.0
        local m_new = 1.0 + pct * 0.01
        if m_old < 0.05 then m_old = 1.0 end
        if m_new < 0.05 then m_new = 0.05 end
        if math.abs(m_old - m_new) > 1e-9 then
            c.fields[joaat("fFinalDriveRatio")] = (c.fields[joaat("fFinalDriveRatio")] or 3.5) * (m_old / m_new)
        end
        c.fields[joaat("fMaxSpeedScale")] = m_new
        table.insert(writes, "topspeed:" .. string.format("%.4f", pct))
        return nil
    elseif name == "VISE::_GET_VEHICLE_HANDLING_RAW_F32" then
        return true, 0.0
    elseif name == "VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE" then
        local c = car_by_veh(a[1])
        if c == nil then return 0 end
        if a[2] == 0x8A4A3454 then return c.slot_item end
        return c.slots[a[2]] or 0
    elseif name == "VEHICLE::_ADD_MOD_ITEM_TO_VEHICLE" then
        local c = car_by_veh(a[1])
        if c ~= nil then c.slot_item = a[2] end
        return nil
    elseif name == "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE" then
        local c = car_by_veh(a[1])
        if c ~= nil then
            if c.slot_item == a[2] then c.slot_item = 0 end
            for k, v in pairs(c.slots) do
                if v == a[2] then c.slots[k] = 0 end
            end
        end
        return nil
    elseif name == "VEHICLE::SET_VEHICLE_REDUCE_GRIP" then
        local c = car_by_veh(a[1])
        if c ~= nil then c.reduce_grip = a[2] == true end
        table.insert(writes, "grip:" .. tostring(a[2] == true))
        return nil
    elseif name == "VEHICLE::_GET_NUM_AVAILABLE_VEHICLE_GEARS" then
        local c = car_by_veh(a[1])
        return if c ~= nil then c.gear_count else 0
    elseif name == "VEHICLE::GET_VEHICLE_ENVEFF_SCALE" then
        local c = car_by_veh(a[1])
        return if c ~= nil then c.rpm else -1.0
    elseif name == "VEHICLE::_SET_VEHICLE_MAXIMUM_AND_MINIMUM_GEAR" then
        local c = car_by_veh(a[1])
        if c == nil then return nil end
        local top = c.gear_count - 1
        local mx = a[2]
        if mx == -1 then mx = top end
        mx = math.clamp(mx, 0, top)
        local mn = math.clamp(a[3], 0, mx)
        c.gear_max = mx
        c.gear_min = mn
        c.gear = math.clamp(c.gear, mn, mx)
        table.insert(calls, "SETGEAR " .. tostring(mn) .. ".." .. tostring(mx))
        return nil
    elseif name == "VISE::_GET_VEHICLE_GEAR_COUNT" then
        local c = car_by_veh(a[1])
        return if c ~= nil then c.gear_count else -1
    elseif name == "VISE::_GET_VEHICLE_GEAR" then
        local c = car_by_veh(a[1])
        return if c ~= nil then c.gear else -1
    elseif name == "VISE::_GET_VEHICLE_GEAR_RATIO" then
        local c = car_by_veh(a[1])
        if c == nil then return 0.0 end
        return c.ratios[a[2]] or 0.0
    elseif name == "VEHICLE::GET_VEHICLE_CLASS" then
        return 3
    elseif name == "VEHICLE::GET_VEHICLE_ENGINE_HEALTH" then
        return 1000.0
    elseif name == "VEHICLE::GET_VEHICLE_BODY_HEALTH" then
        return 1000.0
    elseif name == "VEHICLE::GET_VEHICLE_ESTIMATED_MAX_SPEED" then
        return 62.7
    elseif name == "VISE::_GET_VEHICLE_MOD_KIT_HASH" then
        return 0x51051BF6
    elseif name == "VISE::_SHOW_HINT" then
        local function readz(buf, n)
            local s = buffer.readstring(buf, 0, n)
            local z = string.find(s, "\0", 1, true)
            if z then s = string.sub(s, 1, z - 1) end
            return s
        end
        table.insert(hints, { title = readz(a[1], 96), body = readz(a[2], 192), seconds = a[3] })
        return 1
    elseif name == "ENTITY::GET_ENTITY_SPEED" then
        local c = car_by_veh(a[1])
        return if c ~= nil then c.speed else 0.0
    elseif name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then
        return 1.0, 0.0, 0.0
    elseif name == "ENTITY::GET_ENTITY_VELOCITY" then
        local c = car_by_veh(a[1])
        local spd = if c ~= nil then c.speed else 0.0
        local slip = if c ~= nil then c.slip_deg else 0.0
        local rad = slip * math.pi / 180.0
        return spd * math.cos(rad), spd * math.sin(rad), 0.0
    end
    return 0
end

-- Emulates the packaged driftify-core plugin over VISE host events: the script
-- emits "driftify:rpc" synchronously and the plugin answers "driftify:rpc_res"
-- on the same tick thread. The mock forwards the RPC to the same fake natives.
local function unhex_handle(hex)
    if type(hex) ~= "string" or #hex ~= 32 then return nil end
    local out = {}
    for i = 1, 16 do
        local b = tonumber(string.sub(hex, i * 2 - 1, i * 2), 16)
        if b == nil then return nil end
        out[i] = string.char(b)
    end
    return table.concat(out)
end

local function rpc_mock(req)
    local id = req.id
    if req.op == "kero" then
        -- Kerosene Drivetrain & Sound probe (plugins\Kerosene\drivetrain.ini):
        -- vise.__kero = { p = present, e = enabled } or nil (not installed).
        local k = vise.__kero
        if k == nil then return { id = id, ok = 1, p = 0, e = 0 } end
        if k.ok == false then return { id = id, ok = 0 } end
        return { id = id, ok = 1, p = k.p or 0, e = k.e or 0 }
    end
    local h = unhex_handle(req.h)
    if h == nil then return { id = id, ok = 0 } end
    if req.op == "ping" then
        return { id = id, ok = 1, v = "test" }
    elseif req.op == "get" then
        local found, v = vise.native.call("VISE::_GET_VEHICLE_HANDLING_F32", "h,u32->b,f32", h, req.f)
        if found then return { id = id, ok = 1, v = v } end
        return { id = id, ok = 0 }
    elseif req.op == "set" then
        local applied = vise.native.call("VISE::_SET_VEHICLE_HANDLING_F32", "h,u32,f32->b", h, req.f, req.v)
        return { id = id, ok = if applied then 1 else 0 }
    elseif req.op == "get_many" then
        local vs = {}
        for item in string.gmatch(tostring(req.fs), "[^,]+") do
            local f = tonumber(item)
            local found, v = vise.native.call("VISE::_GET_VEHICLE_HANDLING_F32", "h,u32->b,f32", h, f)
            table.insert(vs, if found and type(v) == "number" then v else -1.0e30)
        end
        return { id = id, ok = 1, vs = vs }
    elseif req.op == "set_many" then
        local fs, vals = {}, {}
        for item in string.gmatch(tostring(req.fs), "[^,]+") do table.insert(fs, tonumber(item)) end
        for item in string.gmatch(tostring(req.vs), "[^,]+") do table.insert(vals, tonumber(item)) end
        local vs = {}
        for i, f in ipairs(fs) do
            local applied = vise.native.call("VISE::_SET_VEHICLE_HANDLING_F32", "h,u32,f32->b", h, f, vals[i])
            local found, v = vise.native.call("VISE::_GET_VEHICLE_HANDLING_F32", "h,u32->b,f32", h, f)
            table.insert(vs, if applied and found and type(v) == "number" then v else -1.0e30)
        end
        return { id = id, ok = 1, vs = vs }
    elseif req.op == "raw" then
        local found, v = vise.native.call("VISE::_GET_VEHICLE_HANDLING_RAW_F32", "h,u32->b,f32", h, req.o)
        if found then return { id = id, ok = 1, v = v } end
        return { id = id, ok = 0 }
    elseif req.op == "braw" then
        return { id = id, ok = 1, v = 0.0 }
    elseif req.op == "fd_set" then
        vise.__fd_targets = vise.__fd_targets or {}
        local v = tonumber(req.v) or 0.0
        vise.__fd_targets[h] = if v > 0 then v else nil
        return { id = id, ok = 1 }
    elseif req.op == "gear" then
        -- Mock the plugin's final-drive invariant watcher (runs inside gear RPC).
        local tgt = if vise.__fd_targets ~= nil then vise.__fd_targets[h] else nil
        if tgt ~= nil and tgt > 0 then
            local okm, mfac = vise.native.call("VISE::_GET_VEHICLE_HANDLING_F32", "h,u32->b,f32", h, joaat("fMaxSpeedScale"))
            local okf, fd = vise.native.call("VISE::_GET_VEHICLE_HANDLING_F32", "h,u32->b,f32", h, joaat("fFinalDriveRatio"))
            if okm and okf and type(mfac) == "number" and mfac > 0.05 and type(fd) == "number" then
                local want = math.clamp(tgt / mfac, 0.1, 20.0)
                if math.abs(fd - want) > 0.01 then
                    vise.native.call("VISE::_SET_VEHICLE_HANDLING_F32", "h,u32,f32->b", h, joaat("fFinalDriveRatio"), want)
                end
            end
        end
        local c = vise.native.call("VISE::_GET_VEHICLE_GEAR_COUNT", "h->i32", h)
        local g = vise.native.call("VISE::_GET_VEHICLE_GEAR", "h->i32", h)
        if type(c) == "number" and c > 0 then
            return { id = id, ok = 1, c = c, g = g }
        end
        return { id = id, ok = 0 }
    elseif req.op == "ratio" then
        local v = vise.native.call("VISE::_GET_VEHICLE_GEAR_RATIO", "h,i32->f32", h, req.g)
        if type(v) == "number" and v > 0 then return { id = id, ok = 1, v = v } end
        return { id = id, ok = 0 }
    end
    return { id = id, ok = 0 }
end

local tick_fn = nil
vise = {
    joaat = joaat,
    log = function(msg) table.insert(logs, msg) end,
    storage = {
        get = function(k) return deepcopy(storage[k]) end,
        set = function(k, v) storage[k] = deepcopy(v) end,
    },
    native = {
        available = function() return true end,
        handle_valid = function(h)
            if type(h) ~= "string" or #h ~= 16 then return false end
            for i = 1, 16 do
                if string.byte(h, i) ~= 0 then return true end
            end
            return false
        end,
        call = native_call,
    },
    gameui = {
        notice = function(kind, title, body)
            table.insert(notices, { kind = kind, title = title, body = body })
        end,
        text_set = function(hash, text)
            label_sets[hash] = text
            return true
        end,
    },
    on_tick = function(fn) tick_fn = fn end,
    events = {
        listeners = {},
        on = function(name, fn)
            local list = vise.events.listeners[name]
            if list == nil then
                list = {}
                vise.events.listeners[name] = list
            end
            table.insert(list, fn)
            return #list
        end,
        off = function(token) return true end,
        emit = function(name, payload)
            if name == "driftify:rpc" and type(payload) == "table" then
                local resp = rpc_mock(payload)
                local list = vise.events.listeners["driftify:rpc_res"]
                if list ~= nil then
                    for _, fn in ipairs(list) do fn(resp) end
                end
            end
            if name == "driftify:hud" and type(payload) == "table" then
                table.insert(hud_events, deepcopy(payload))
            end
            return 0
        end,
    },
}
vise.input = {
    keys = {},
    pad = {},
    just_pressed = function(k) return vise.input.keys[k] == true end,
    pad_just_pressed = function(b) return vise.input.pad[b] == true end,
}

-- ---------------------------------------------------------------- run script
-- @@HEAD_END@@
-- @@TAIL_START@@
local function hudx(which)
    local e = hud_events[#hud_events]
    return e and e[which] or { visible = false, title = "", value = "", lines = {} }
end
local page = UI.__registered.target
check(page ~= nil, "page registered")
UI.__opened[page] = true

local function tick(n)
    for _ = 1, (n or 1) do
        tick_fn(0.016)
    end
end
-- Force the throttled drivetrain controller and 5 Hz speedometer to run on the
-- next test tick (the script throttles them in real time to save native calls).
local function dtick(n)
    DRIVE.next_update = 0
    HUD.speed_next = 0
    tick(n or 1)
end

local function tab(name)
    for i, t in ipairs(page.tabs) do
        if t.name == name then return page.tabs[i].list end
    end
    error("no tab " .. name)
end

local drift = tab("Drift")
local handling = tab("Handling")
local stats = tab("Stats")
local club = tab("Club")

-- Options submenu (Reset car to stock + Auto-apply + Sticky) lives inside a UI.submenu.
local function opt(id)
    local m = drift:get("options").menu
    for _, r in ipairs(m.rows) do if r.id == id then return r end end
    error("no option " .. id)
end
local prices = tab("Prices")
local function trunk(id)
    local sub = handling:get("traction")
    if sub == nil or sub.menu == nil then error("no traction submenu") end
    for _, r in ipairs(sub.menu.rows) do if r.id == id then return r end end
    error("no traction row " .. id)
end

local function f(name)
    return world.fields[joaat(name)]
end

local function near(a, b, eps)
    return math.abs(a - b) <= (eps or 1e-4)
end

local SLOT_ENGINE = joaat("driftify_slot_engine_power")
local SLOT_TOPSPEED = joaat("driftify_slot_top_speed")
local ITEM_ENGINE_T1 = joaat("driftify_engine_power:t1")
local ITEM_ENGINE_T2 = joaat("driftify_engine_power:t2")
local ITEM_ENGINE_T3 = joaat("driftify_engine_power:t3")
local ITEM_TOPSPEED_T1 = joaat("driftify_top_speed:t1")

local function save_cars()
    local s = storage["driftify_car_tiers_v2"]
    if s == nil then return {} end
    return s.cars or {}
end

-- 1. stock entry: zero writes, stock captured, shop labels registered
make_car("vehA", "0xFR36", "AAA111")
use_car("vehA")
writes = {}
tick(3)
check(#writes == 0, "no writes on stock car entry: " .. table.concat(writes, ","))
check(storage["driftify_stock_v5"] ~= nil and storage["driftify_stock_v5"].cars["0xFR36|AAA111"] ~= nil, "FR36 stock captured per car (0xFR36|AAA111)")
local fr_stock = storage["driftify_stock_v5"].cars["0xFR36|AAA111"]
check(near(fr_stock["fDriveBiasFront"] or -1, 0.2, 1e-6), "FR36 stock bias captured 0.2")
check(near(fr_stock["fTyreFrictionFront"] or -1, 0.50, 1e-6), "FR36 stock front friction captured 0.50")
check(near(fr_stock["fTyreFrictionRear"] or -1, 0.55, 1e-6), "FR36 stock rear friction captured 0.55")
check(near(fr_stock["fTractionBias"] or -1, 0.5, 1e-6), "FR36 stock traction bias captured 0.5")
check(near(fr_stock["fTyreGripFrontPeak"] or -1, 0.38, 1e-6), "FR36 stock front grip peak captured 0.38")
check(near(fr_stock["fTyreGripRearCurve"] or -1, 0.30, 1e-6), "FR36 stock rear grip curve captured 0.30")
check(near(fr_stock["fFinalDriveRatio"] or -1, 3.5, 1e-6), "FR36 stock final drive captured 3.5")
check(near(f("fCheatPowerIncrease"), 1.0, 1e-6), "stock power 1.0 after auto-apply")
check(stats:get("st_f_fCheatPowerIncrease").text == "1.000", "stats power row shows 1.000, got " .. tostring(stats:get("st_f_fCheatPowerIncrease").text))
check(drift:get("car_name").text:find("FR36") ~= nil, "drift car row shows FR36: " .. tostring(drift:get("car_name").text))
check(handling:get("engine_power").badge == "T0/3 $2,000", "engine_power badge T0: " .. tostring(handling:get("engine_power").badge))
-- menu open -> player gameplay controls off; closing restores them
check(player_control == false, "player controls disabled while Driftify menu is open")
UI.__opened[page] = false
tick(1)
check(player_control == true, "player controls restored after menu closes")
UI.__opened[page] = true
tick(1)
check(player_control == false, "player controls disabled again when menu reopens")
-- every tick while open: re-assert SET_PLAYER_CONTROL and disable the firing /
-- in-car drive-by actions (LB) for pad groups 0 and 2 with disable = true
disabled_actions = {}
-- Simulate ui_kit's own block(): it runs inside UI.tick and passes disable=false
-- for INPUT_ATTACK; Driftify's block must run AFTER UI.tick so attack stays off.
UI.__after_tick = function()
    native_call("PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, joaat("INPUT_ATTACK"), false)
    native_call("PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 2, joaat("INPUT_ATTACK"), false)
end
tick(1)
UI.__after_tick = nil
local function disabled_count(hash, pad)
    local n = 0
    for _, d in ipairs(disabled_actions) do
        if d.hash == hash and d.pad == pad and d.disable == true then n += 1 end
    end
    return n
end
check(disabled_count(joaat("INPUT_VEH_ATTACK"), 0) == 1 and disabled_count(joaat("INPUT_VEH_ATTACK"), 2) == 1,
    "menu blocks INPUT_VEH_ATTACK (LB drive-by in a car) every tick on pad groups 0 and 2")
check(disabled_count(joaat("INPUT_VEH_AIM"), 0) == 1, "menu blocks INPUT_VEH_AIM every tick")
check(disabled_count(joaat("INPUT_ATTACK"), 0) == 1, "menu blocks INPUT_ATTACK every tick")
check(disabled_count(joaat("INPUT_OPEN_WHEEL_MENU"), 0) == 1, "menu blocks weapon wheel every tick")
check(disabled_count(joaat("INPUT_GAME_MENU_TAB_LEFT"), 0) == 0, "menu-navigation actions are not blocked (ui_kit reads them)")
local spc_calls = 0
for _, n in ipairs(calls) do if n == "PLAYER::SET_PLAYER_CONTROL" then spc_calls += 1 end end
check(spc_calls > 0 and player_control == false, "SET_PLAYER_CONTROL re-asserted every tick while open")
local nlabels = 0
for _ in pairs(label_sets) do nlabels += 1 end
check(nlabels == 65, "65 shop labels registered (tab + 8 lists + 8 cats + 24 names + 24 about): " .. tostring(nlabels))
check(label_sets[joaat("driftify_shop")] == "Driftify", "tab label text: " .. tostring(label_sets[joaat("driftify_shop")]))
check(label_sets[joaat("driftify_list_engine_power")] == "Engine Power", "list label text: " .. tostring(label_sets[joaat("driftify_list_engine_power")]))
check(label_sets[joaat("driftify_item_engine_power_t2_name")] == "Engine Power II", "item name label: " .. tostring(label_sets[joaat("driftify_item_engine_power_t2_name")]))
check(label_sets[joaat("driftify_item_engine_power_t2_about")] ~= nil, "item about label set")

-- 2. buy Engine Power tier 1 on car A: only power changes -> one native write
local w0 = wallet
writes = {}
handling:get("engine_power").on_select()
tick(1)
check(table.concat(writes, ",") == "set:fCheatPowerIncrease=1.4000", "tier1 writes only power via handling setter (absolute 1.4): " .. table.concat(writes, ","))
check(wallet == w0 - 2000, "wallet charged 2000: " .. tostring(w0) .. " -> " .. tostring(wallet))
check(near(f("fCheatPowerIncrease"), 1.4), "power applied 1.4: " .. tostring(f("fCheatPowerIncrease")))
check(stats:get("st_f_fCheatPowerIncrease").text == "1.400", "stats power row shows 1.400: " .. tostring(stats:get("st_f_fCheatPowerIncrease").text))
check(handling:get("engine_power").badge == "T1/3 $5,000", "engine_power badge T1: " .. tostring(handling:get("engine_power").badge))
check(save_cars()["0xFR36|AAA111"] ~= nil and save_cars()["0xFR36|AAA111"].engine_power == 1, "tier 1 stored for this car only (0xFR36|AAA111)")
check(drift:get("car_name").text == "FR36  1/24", "car row 1/24: " .. tostring(drift:get("car_name").text))

-- 3. buy tier 2 and 3 (absolute, not additive)
handling:get("engine_power").on_select()
tick(1)
check(near(f("fCheatPowerIncrease"), 1.9), "power applied 1.9: " .. tostring(f("fCheatPowerIncrease")))
handling:get("engine_power").on_select()
tick(1)
check(near(f("fCheatPowerIncrease"), 2.5), "power applied 2.5: " .. tostring(f("fCheatPowerIncrease")))
check(handling:get("engine_power").badge == "MAX", "engine_power badge MAX: " .. tostring(handling:get("engine_power").badge))
check(wallet == w0 - 2000 - 5000 - 10000, "wallet after 3 tiers: " .. tostring(wallet))
local w1 = wallet
handling:get("engine_power").on_select()
tick(1)
check(wallet == w1, "no charge at max tier")

-- 4. Drift tab upgrades on car A
drift:get("drift_kit").on_select()
tick(1)
check(world.slot_item == DRIFT_ITEM, "drift item fitted by tier 1")
check(drift:get("drift_kit").badge == "T1/3 $6,250", "drift_kit badge T1: " .. tostring(drift:get("drift_kit").badge))
check(drift:get("drivetrain") == nil, "old drivetrain tier row removed from Drift tab")
check(drift:get("drivetrain_menu") ~= nil and drift:get("drivetrain_menu").menu ~= nil, "Drivetrain submenu exists on Drift tab")
check(tostring(drift:get("drivetrain_menu").menu:get("drivetrain_unlock").badge) == "$5,000", "Drivetrain unlock default price $5,000: " .. tostring(drift:get("drivetrain_menu").menu:get("drivetrain_unlock").badge))
check(drift:get("drivetrain_menu").menu:get("drivetrain_layout").hidden == true, "Drivetrain layout row hidden until unlocked")
check(drift:get("drivetrain_menu").menu:get("drivetrain_unlock").hidden == false, "Drivetrain unlock row visible when locked")
check(prices:get("pr_drivetrain_swap") ~= nil and prices:get("pr_drivetrain_swap").value == 5000, "Prices tab Drivetrain unlock row defaults to $5,000: " .. tostring(prices:get("pr_drivetrain_swap") and prices:get("pr_drivetrain_swap").value))
wallet += 30000
CFG.wallet_cache = wallet
-- Traction split: High-Speed Traction (handling) scales tyre friction + grip caps;
-- Low-Speed Traction (handling) reduces launch wheelspin only. They are independent.
check(drift:get("tire_grip") == nil, "old Tire & Traction row removed from Drift tab")
check(handling:get("traction") ~= nil and trunk("low_traction") ~= nil and trunk("high_traction") ~= nil, "Traction submenu under Handling tab holds low/high traction rows")
check(drift:get("low_traction") == nil and drift:get("high_traction") == nil, "traction rows not in Drift tab")
trunk("high_traction").on_select()
tick(1)
check(near(f("fLowSpeedTractionLossMult"), 1.0), "high_traction T1 leaves low-speed traction stock 1.0: " .. tostring(f("fLowSpeedTractionLossMult")))
check(near(f("fTyreGripFrontPeak"), 0.38 * 1.40), "high_traction T1 -> front grip peak x1.40: " .. tostring(f("fTyreGripFrontPeak")))
check(near(f("fTyreGripRearSlide"), 0.30 * 1.40), "high_traction T1 -> rear grip slide x1.40: " .. tostring(f("fTyreGripRearSlide")))
check(near(f("fTyreFrictionFront"), 0.50 * 1.40), "high_traction T1 -> front tyre friction x1.40: " .. tostring(f("fTyreFrictionFront")))
check(near(f("fTyreFrictionRear"), 0.55 * 1.40), "high_traction T1 -> rear tyre friction x1.40: " .. tostring(f("fTyreFrictionRear")))
check(trunk("high_traction").badge == "T1/3 $3,750", "high_traction T1 badge: " .. tostring(trunk("high_traction").badge))
trunk("high_traction").on_select()
tick(1)
check(near(f("fTyreGripFrontPeak"), 0.38 * 1.5625), "high_traction T2 -> front grip peak x1.5625: " .. tostring(f("fTyreGripFrontPeak")))
check(near(f("fTyreGripRearCurve"), 0.30 * 1.5625), "high_traction T2 -> rear grip curve x1.5625: " .. tostring(f("fTyreGripRearCurve")))
check(near(f("fTyreFrictionFront"), 0.50 * 1.5625), "high_traction T2 -> front tyre friction x1.5625: " .. tostring(f("fTyreFrictionFront")))
trunk("high_traction").on_select()
tick(1)
check(near(f("fLowSpeedTractionLossMult"), 1.0), "high_traction T3 still leaves low-speed traction stock: " .. tostring(f("fLowSpeedTractionLossMult")))
check(near(f("fTyreGripFrontPeak"), 0.38 * 1.75), "high_traction T3 -> front grip peak x1.75: " .. tostring(f("fTyreGripFrontPeak")))
check(near(f("fTyreGripRearSlide"), 0.30 * 1.75), "high_traction T3 -> rear grip slide x1.75: " .. tostring(f("fTyreGripRearSlide")))
check(near(f("fTyreFrictionFront"), 0.50 * 1.75), "high_traction T3 -> front tyre friction x1.75: " .. tostring(f("fTyreFrictionFront")))
check(near(f("fTyreFrictionRear"), 0.55 * 1.75), "high_traction T3 -> rear tyre friction x1.75: " .. tostring(f("fTyreFrictionRear")))
check(trunk("high_traction").badge == "MAX", "high_traction badge MAX: " .. tostring(trunk("high_traction").badge))
trunk("low_traction").on_select()
tick(1)
check(near(f("fLowSpeedTractionLossMult"), 0.5), "low_traction T1 -> low-speed loss 0.5 (50% of stock): " .. tostring(f("fLowSpeedTractionLossMult")))
check(near(f("fTyreGripFrontPeak"), 0.38 * 1.75), "low_traction T1 leaves high-speed grip x1.75: " .. tostring(f("fTyreGripFrontPeak")))
check(trunk("low_traction").badge == "T1/3 $3,750", "low_traction T1 badge: " .. tostring(trunk("low_traction").badge))
trunk("low_traction").on_select()
tick(1)
check(near(f("fLowSpeedTractionLossMult"), 0.2), "low_traction T2 -> low-speed loss 0.2: " .. tostring(f("fLowSpeedTractionLossMult")))
trunk("low_traction").on_select()
tick(1)
check(near(f("fLowSpeedTractionLossMult"), 0.0), "low_traction T3 -> low-speed loss 0 (no launch wheelspin): " .. tostring(f("fLowSpeedTractionLossMult")))
check(near(f("fTyreFrictionRear"), 0.55 * 1.75), "low_traction T3 leaves high-speed rear friction x1.75: " .. tostring(f("fTyreFrictionRear")))
check(trunk("low_traction").badge == "MAX", "low_traction badge MAX: " .. tostring(trunk("low_traction").badge))
check(near(f("fDriveBiasFront"), 0.2), "traction upgrades do not change drive bias: " .. tostring(f("fDriveBiasFront")))
-- Front Grip (Drift Settings submenu): locked by default, one-time unlock $20,000
-- (price editable on the Prices tab), then a 0.50-0.85 slider for fTractionBias.
local dset = drift:get("drift_settings").menu
check(dset ~= nil, "Drift Settings submenu exists on Drift tab")
local function dset_row(id)
    for _, r in ipairs(dset.rows) do if r.id == id then return r end end
    error("no drift settings row " .. id)
end
local unlock_fg = dset_row("front_grip_unlock")
local fg_slider = dset_row("front_grip_slider")
check(unlock_fg.badge == "$20,000", "Front Grip unlock default price $20,000: " .. tostring(unlock_fg.badge))
check(fg_slider.hidden == true and unlock_fg.hidden == false, "Front Grip locked by default (slider hidden)")
check(fg_slider.kind == "slider" and fg_slider.min == 0.50 and fg_slider.max == 0.85, "Front Grip is a 0.50-0.85 slider")
check(near(f("fTractionBias"), 0.5), "traction bias stock 0.5 while Front Grip locked: " .. tostring(f("fTractionBias")))
local fg_price = prices:get("pr_front_grip")
check(fg_price ~= nil and fg_price.kind == "slider" and fg_price.value == 20000, "Prices tab has Front Grip price slider default $20,000")
fg_price.on_change(1500)
tick(1)
check(storage["driftify_prices_v2"].prices["front_grip"] == 1500 and unlock_fg.badge == "$1,500", "custom Front Grip price updates unlock badge: " .. tostring(unlock_fg.badge))
fg_price.on_change(20000)
tick(1)
check(unlock_fg.badge == "$20,000", "Front Grip price back to $20,000")
local wfg_before = wallet
fg_slider.on_change(0.75)
tick(1)
check(near(f("fTractionBias"), 0.5), "locked Front Grip slider does not change fTractionBias: " .. tostring(f("fTractionBias")))
wallet = 100
CFG.wallet_cache = wallet
unlock_fg.on_select()
tick(1)
check(storage["driftify_cfg_v2"] == nil or storage["driftify_cfg_v2"].front_grip_unlocked ~= true, "Front Grip unlock refused without enough cash")
check(wallet == 100, "refused unlock leaves wallet 100: " .. tostring(wallet))
wallet = 25000
CFG.wallet_cache = wallet
unlock_fg.on_select()
tick(1)
check(storage["driftify_cfg_v2"] ~= nil and storage["driftify_cfg_v2"].front_grip_unlocked == true, "Front Grip unlocked flag saved")
check(wallet == 5000, "Front Grip unlock charged $20,000: 25000 -> " .. tostring(wallet))
check(unlock_fg.hidden == true and fg_slider.hidden == false, "unlock hides unlock row and reveals slider")
check(dset.selected == 2 and near(fg_slider.value, 0.50), "live menu moves the highlight to the revealed slider row (0.50): sel=" .. tostring(dset.selected))
fg_slider.on_change(0.70)
tick(1)
check(near(f("fTractionBias"), 0.70), "Front Grip slider 0.70 -> fTractionBias 0.70: " .. tostring(f("fTractionBias")))
check(CFG.front_grips["0xFR36|AAA111"] ~= nil and near(CFG.front_grips["0xFR36|AAA111"], 0.70), "Front Grip value saved per car (0xFR36|AAA111 = 0.70)")
check(storage["driftify_cfg_v2"].front_grip == nil, "no global Front Grip value is saved in cfg")
local saved_front = storage["driftify_car_tiers_v2"].front_grips
check(saved_front ~= nil and near(saved_front["0xFR36|AAA111"], 0.70), "per-car Front Grip persisted in driftify_car_tiers_v2.front_grips")
local nfront = 0
for _ in pairs(saved_front) do nfront += 1 end
check(nfront == 1, "only the current car has a saved Front Grip value: " .. tostring(nfront))
fg_slider.on_change(0.50)
tick(1)
check(near(f("fTractionBias"), 0.5), "Front Grip slider 0.50 -> stock 0.5: " .. tostring(f("fTractionBias")))
check(CFG.front_grips["0xFR36|AAA111"] == nil, "Front Grip 0.50 clears this car's override (back to stock)")
fg_slider.on_change(0.70)
tick(1)
check(near(f("fTractionBias"), 0.70), "Front Grip set to 0.70 for car A (kept for same-model isolation test)")
check(near(fg_slider.value, 0.70), "slider value stays 0.70 for car A: " .. tostring(fg_slider.value))
wallet = wfg_before
CFG.wallet_cache = wallet
check(drift:get("brakes") == nil, "Handbrake upgrade removed (crash fix)")
check(near(f("fHandBrakeForce"), 0.7), "handbrake force never written (mock stock 0.7): " .. tostring(f("fHandBrakeForce")))
handling:get("top_speed").on_select()
tick(1)
check(handling:get("steering") == nil, "steering upgrade removed from Handling tab")
check(near(f("fTopSpeedModifierPct"), 8.0), "top speed pct 8: " .. tostring(f("fTopSpeedModifierPct")))
check(math.abs(f("fInitialDriveMaxFlatVel") - 69.63 * 1.08) < 0.01, "max vel *1.08: " .. tostring(f("fInitialDriveMaxFlatVel")))
check(near(f("fSteeringLock"), 40.0), "fSteeringLock never written (still mock stock 40): " .. tostring(f("fSteeringLock")))
check(near(f("fGravity"), 9.8, 1e-6), "gravity untouched 9.8: " .. tostring(f("fGravity")))
-- Top Speed 8% (bought above) lengthens the gearing: the game stores the final
-- drive divided by its max-speed factor (1 + 8/100 = 1.08).
check(near(f("fMaxSpeedScale"), 1.08), "top speed 8% -> max-speed factor 1.08: " .. tostring(f("fMaxSpeedScale")))
check(near(f("fFinalDriveRatio"), 3.5 / 1.08), "top speed 8% divides final drive by 1.08: " .. tostring(f("fFinalDriveRatio")))
-- Take-Off Acceleration: shorter final drive (stock 3.5 -> x1.15/1.30/1.50),
-- on top of the top-speed division. It also raises fInitialDriveMaxFlatVel by
-- the same multiplier, so the top speed stays stock (69.63 x 1.08 x mult).
wallet += 20000
CFG.wallet_cache = wallet
handling:get("final_drive").on_select()
tick(1)
check(near(f("fFinalDriveRatio"), 3.5 * 1.15 / 1.08), "final_drive T1 -> 3.5*1.15/1.08: " .. tostring(f("fFinalDriveRatio")))
check(math.abs(f("fInitialDriveMaxFlatVel") - 69.63 * 1.08 * 1.15) < 0.01, "final_drive T1 max flat vel x1.15: " .. tostring(f("fInitialDriveMaxFlatVel")))
handling:get("final_drive").on_select()
tick(1)
check(near(f("fFinalDriveRatio"), 3.5 * 1.30 / 1.08), "final_drive T2 -> 3.5*1.30/1.08: " .. tostring(f("fFinalDriveRatio")))
check(math.abs(f("fInitialDriveMaxFlatVel") - 69.63 * 1.08 * 1.30) < 0.01, "final_drive T2 max flat vel x1.30: " .. tostring(f("fInitialDriveMaxFlatVel")))
handling:get("final_drive").on_select()
tick(1)
check(near(f("fFinalDriveRatio"), 3.5 * 1.50 / 1.08), "final_drive T3 -> 3.5*1.50/1.08: " .. tostring(f("fFinalDriveRatio")))
check(math.abs(f("fInitialDriveMaxFlatVel") - 69.63 * 1.08 * 1.50) < 0.01, "final_drive T3 max flat vel x1.50: " .. tostring(f("fInitialDriveMaxFlatVel")))
check(handling:get("final_drive").badge == "MAX", "final_drive badge MAX: " .. tostring(handling:get("final_drive").badge))
-- the game can re-derive the gearbox ratio at re-init: the watcher restores
-- (stock x Take-Off) / max-speed factor
world.fields[joaat("fFinalDriveRatio")] = 3.0
tick(20)
check(near(f("fFinalDriveRatio"), 3.5 * 1.50 / 1.08), "final_drive watcher re-applies (3.5 x1.50)/1.08: " .. tostring(f("fFinalDriveRatio")))
drift:get("drift_kit").on_select()
tick(1)
check(world.reduce_grip == false, "drift_kit T2 no longer enables reduce grip")
wallet += 40000
CFG.wallet_cache = wallet
drift:get("drift_kit").on_select() -- T3: 1.2x power stacks on Engine Power 2.5
tick(1)
check(near(f("fCheatPowerIncrease"), 3.0), "drift_kit T3 stacks power: 2.5 * 1.2 = 3.0: " .. tostring(f("fCheatPowerIncrease")))
check(drift:get("drift_kit").badge == "MAX", "drift_kit badge MAX: " .. tostring(drift:get("drift_kit").badge))

-- 5. switch to ANOTHER FR36 (same model, different car/plate): nothing shared.
--    Sticky (default ON): the car we left keeps its own upgrades, the new car stays stock.
local carA = cars["vehA"]
make_car("vehB", "0xFR36", "BBB222")
-- Give car B a different stock traction bias to prove stock is captured per car,
-- not reused from the same model.
cars["vehB"].fields[joaat("fTractionBias")] = 0.55
use_car("vehB")
tick(1) -- leaving car A writes its stock values back (same tick)
writes = {}
tick(2)
check(near(carA.fields[joaat("fCheatPowerIncrease")], 3.0), "sticky: left car A keeps its upgrades (power 3.0): " .. tostring(carA.fields[joaat("fCheatPowerIncrease")]))
check(near(carA.fields[joaat("fTopSpeedModifierPct")], 8.0), "sticky: left car A keeps top speed 8%: " .. tostring(carA.fields[joaat("fTopSpeedModifierPct")]))
check(near(carA.fields[joaat("fLowSpeedTractionLossMult")], 0.0), "sticky: left car A keeps low-speed traction loss 0 (low_traction T3): " .. tostring(carA.fields[joaat("fLowSpeedTractionLossMult")]))
check(near(carA.fields[joaat("fTyreGripFrontPeak")], 0.38 * 1.75), "sticky: left car A keeps front grip peak x1.75: " .. tostring(carA.fields[joaat("fTyreGripFrontPeak")]))
check(near(carA.fields[joaat("fTyreFrictionRear")], 0.55 * 1.75), "sticky: left car A keeps rear tyre friction x1.75: " .. tostring(carA.fields[joaat("fTyreFrictionRear")]))
check(near(carA.fields[joaat("fFinalDriveRatio")], 3.5 * 1.5 / 1.08), "sticky: left car A keeps final drive (3.5 x1.5)/1.08: " .. tostring(carA.fields[joaat("fFinalDriveRatio")]))
check(near(carA.fields[joaat("fSteeringLock")], 40.0), "car A fSteeringLock stays untouched: " .. tostring(carA.fields[joaat("fSteeringLock")]))
check(carA.reduce_grip == false, "left car A has reduce grip off (removed from Drift Kit)")
check(carA.slot_item == DRIFT_ITEM, "sticky: left car A keeps the Drift Setup item Driftify fitted")
check(#writes == 0, "no writes on stock car B entry: " .. table.concat(writes, ","))
check(near(f("fCheatPowerIncrease"), 1.0, 1e-6), "car B power stock 1.0: " .. tostring(f("fCheatPowerIncrease")))
check(near(f("fDriveBiasFront"), 0.2, 1e-6), "car B bias stock 0.2: " .. tostring(f("fDriveBiasFront")))
check(near(f("fFinalDriveRatio"), 3.5, 1e-6), "car B final drive stock 3.5: " .. tostring(f("fFinalDriveRatio")))
check(near(f("fTyreGripFrontPeak"), 0.38, 1e-6), "car B front grip peak stock 0.38: " .. tostring(f("fTyreGripFrontPeak")))
check(near(f("fTyreFrictionFront"), 0.50, 1e-6), "car B front tyre friction stock 0.50: " .. tostring(f("fTyreFrictionFront")))
check(world.reduce_grip == false, "car B reduce grip false")
check(drift:get("car_name").text == "FR36  0/24", "car B row 0/24: " .. tostring(drift:get("car_name").text))
check(handling:get("engine_power").badge == "T0/3 $2,000", "car B tier badge T0")
-- same-model isolation: own stock capture + own Front Grip value
check(storage["driftify_stock_v5"].cars["0xFR36|BBB222"] ~= nil, "car B captured its own stock entry (same model as car A)")
check(near(storage["driftify_stock_v5"].cars["0xFR36|BBB222"]["fTractionBias"], 0.55, 1e-6), "car B stock traction bias captured 0.55 (not car A's 0.50)")
check(near(storage["driftify_stock_v5"].cars["0xFR36|AAA111"]["fTractionBias"], 0.5, 1e-6), "car A stock traction bias stays 0.50")
check(near(f("fTractionBias"), 0.55, 1e-6), "car B same model does NOT inherit car A Front Grip 0.70 (keeps own stock 0.55): " .. tostring(f("fTractionBias")))
check(near(fg_slider.value, 0.50, 1e-6), "Front Grip slider shows 0.50 for car B: " .. tostring(fg_slider.value))
check(CFG.front_grips["0xFR36|AAA111"] ~= nil and near(CFG.front_grips["0xFR36|AAA111"], 0.70), "car A Front Grip value still 0.70")
-- car B is a different car of the same model: no tiers until bought
check(near(f("fDriveBiasFront"), 0.2), "car B bias stock 0.2: " .. tostring(f("fDriveBiasFront")))
check(save_cars()["0xFR36|AAA111"].engine_power == 3, "car A tiers still stored")
check(save_cars()["0xFR36|BBB222"] == nil, "car B has no saved tiers yet")
check(near(carA.fields[joaat("fCheatPowerIncrease")], 3.0), "car A keeps its 3.0 while driving car B")
fg_slider.on_change(0.60)
tick(1)
check(near(f("fTractionBias"), 0.60), "car B Front Grip 0.60 applies to car B: " .. tostring(f("fTractionBias")))
check(near(CFG.front_grips["0xFR36|BBB222"], 0.60) and near(CFG.front_grips["0xFR36|AAA111"], 0.70), "Front Grip values stay separate per car (A 0.70 / B 0.60)")
check(near(carA.fields[joaat("fTractionBias")], 0.70), "left car A keeps its own Front Grip 0.70: " .. tostring(carA.fields[joaat("fTractionBias")]))

-- 6. back into car A (same physical car, new handle in a new session): its tiers return
cars["vehA"].veh = handle("vehA2")
world = carA
in_vehicle = true
tick(2)
check(near(f("fCheatPowerIncrease"), 3.0), "car A power restored 3.0: " .. tostring(f("fCheatPowerIncrease")))
check(near(f("fDriveBiasFront"), 0.2), "car A bias restored to its stock 0.2: " .. tostring(f("fDriveBiasFront")))
check(near(f("fFinalDriveRatio"), 3.5 * 1.5 / 1.08), "car A final drive restored (3.5 x1.5)/1.08: " .. tostring(f("fFinalDriveRatio")))
check(near(f("fTyreGripFrontPeak"), 0.38 * 1.75), "car A front grip peak restored x1.75: " .. tostring(f("fTyreGripFrontPeak")))
check(near(f("fTyreFrictionFront"), 0.50 * 1.75), "car A front tyre friction restored x1.75: " .. tostring(f("fTyreFrictionFront")))
check(world.reduce_grip == false, "car A reduce grip stays off after re-entry")
check(world.slot_item == DRIFT_ITEM, "car A drift item fitted again")
check(near(CFG.front_grips["0xFR36|BBB222"], 0.60), "car B Front Grip kept while in car A")
check(near(f("fTractionBias"), 0.70), "car A Front Grip restored 0.70: " .. tostring(f("fTractionBias")))
check(near(fg_slider.value, 0.70), "Front Grip slider shows 0.70 for car A: " .. tostring(fg_slider.value))

-- 7. different model (CYPHER) is fully separate, and leaving car A restores it
local carB = cars["vehB"]
make_car("vehC", "0xCYPHER", "CCC333")
use_car("vehC")
tick(1) -- leaving car A writes its stock values back (same tick)
writes = {}
tick(2)
check(near(carA.fields[joaat("fCheatPowerIncrease")], 3.0), "sticky: car A keeps its upgrades while in CYPHER: " .. tostring(carA.fields[joaat("fCheatPowerIncrease")]))
check(near(carB.fields[joaat("fTractionBias")], 0.60), "sticky: car B keeps its own Front Grip 0.60: " .. tostring(carB.fields[joaat("fTractionBias")]))
check(#writes == 0, "no writes on stock CYPHER entry: " .. table.concat(writes, ","))
check(storage["driftify_stock_v5"].cars["0xCYPHER|CCC333"] ~= nil, "CYPHER stock captured per car (0xCYPHER|CCC333)")
check(near(f("fCheatPowerIncrease"), 1.0, 1e-6), "CYPHER power stock 1.0")
check(near(f("fDriveBiasFront"), 0.5, 1e-6), "CYPHER bias stock 0.5")
check(near(f("fGravity"), 9.8, 1e-6), "CYPHER gravity stock 9.8")
check(drift:get("car_name").text == "CYPHER  0/24", "CYPHER row 0/24: " .. tostring(drift:get("car_name").text))
check(near(f("fTractionBias"), 0.5, 1e-6), "CYPHER does not inherit any other car's Front Grip (stock 0.50): " .. tostring(f("fTractionBias")))
check(near(fg_slider.value, 0.50, 1e-6), "Front Grip slider shows 0.50 for CYPHER: " .. tostring(fg_slider.value))

-- 8. toggle auto-apply off then on: ON re-applies the current car's tiers
handling:get("traction").menu:get("low_traction").on_select()
tick(1)
check(near(f("fLowSpeedTractionLossMult"), 0.45), "CYPHER low_traction T1 -> 0.45: " .. tostring(f("fLowSpeedTractionLossMult")))
local toggle_row = opt("auto_apply")
toggle_row.on_change(false)
tick(1)
check(storage["driftify_cfg_v2"].auto_apply == false, "auto_apply saved false")
check(handling:get("status").text == "Auto-apply OFF", "status OFF: " .. tostring(handling:get("status").text))
world.fields[joaat("fLowSpeedTractionLossMult")] = 0.9
toggle_row.on_change(true)
tick(1)
check(storage["driftify_cfg_v2"].auto_apply == true, "auto_apply saved true")
check(near(f("fLowSpeedTractionLossMult"), 0.45), "toggle ON re-applied tiers: " .. tostring(f("fLowSpeedTractionLossMult")))
check(handling:get("status").text:find("Auto%-apply ON") ~= nil, "status ON: " .. tostring(handling:get("status").text))

-- 9. "Set ALL prices to $0 (free)": one press sets every price to 0, no alert, no crash
prices:get("pr_zero").on_select()
tick(1)
local saved = storage["driftify_prices_v2"]
check(saved ~= nil and saved.prices["engine_power"] == 0 and saved.prices["top_speed"] == 0, "all prices are 0 after one press of the zero-price button")
check(saved.prices["low_traction"] == 0 and saved.prices["high_traction"] == 0, "split traction prices also zeroed")
check(saved.prices["front_grip"] == 0 and unlock_fg.badge == "Free", "Front Grip unlock price also zeroed (badge Free)")
check(drift:get("status").text:find("All prices") ~= nil or handling:get("status").text:find("All prices") ~= nil, "status says all prices are $0: " .. tostring(drift:get("status").text))
local w2 = wallet
handling:get("top_speed").on_select()
tick(1)
check(wallet == w2, "no charge when price is 0")
check(near(f("fTopSpeedModifierPct"), 8.0), "top speed tier 1 -> 8: " .. tostring(f("fTopSpeedModifierPct")))

-- 10. reset car to stock: two presses, restores stock, clears THIS car, keeps others
fg_slider.on_change(0.65)
tick(1)
check(near(f("fTractionBias"), 0.65) and near(CFG.front_grips["0xCYPHER|CCC333"], 0.65), "CYPHER Front Grip 0.65 set for reset test: " .. tostring(f("fTractionBias")))
hints = {}
opt("reset_car").on_select()
tick(1)
check(drift:get("status").text:find("Confirm") ~= nil, "reset first press only arms (status): " .. tostring(drift:get("status").text))
check(opt("reset_car").badge == "Press again", "reset first press flips its row badge to Press again: " .. tostring(opt("reset_car").badge))
check(#hints == 0, "reset confirm uses the row badge + status (no game hint box)")
opt("reset_car").on_select()
tick(1)
check(opt("reset_car").badge == "Free", "reset second press restores the Free badge: " .. tostring(opt("reset_car").badge))
tick(1)
check(save_cars()["0xCYPHER|CCC333"] == nil, "CYPHER tiers cleared")
check(near(f("fCheatPowerIncrease"), 1.0), "power stock 1.0: " .. tostring(f("fCheatPowerIncrease")))
check(near(f("fInitialDriveMaxFlatVel"), 58.45, 0.01), "max vel back to stock: " .. tostring(f("fInitialDriveMaxFlatVel")))
check(near(f("fGravity"), 9.8, 1e-6), "gravity still stock 9.8")
check(near(f("fDriveBiasFront"), 0.5), "bias back to stock 0.5: " .. tostring(f("fDriveBiasFront")))
check(near(f("fFinalDriveRatio"), 3.5), "final drive back to stock 3.5: " .. tostring(f("fFinalDriveRatio")))
check(near(f("fTyreGripFrontPeak"), 0.36), "front grip peak back to CYPHER stock 0.36: " .. tostring(f("fTyreGripFrontPeak")))
check(near(f("fTyreFrictionFront"), 0.46), "front tyre friction back to CYPHER stock 0.46: " .. tostring(f("fTyreFrictionFront")))
check(near(f("fTyreFrictionRear"), 0.52), "rear tyre friction back to CYPHER stock 0.52: " .. tostring(f("fTyreFrictionRear")))
check(near(f("fTyreGripRearPeak"), 0.40), "rear grip peak back to CYPHER stock 0.40: " .. tostring(f("fTyreGripRearPeak")))
check(stats:get("st_f_fCheatPowerIncrease").text == "1.000", "stats power row back to 1.000")
check(world.reduce_grip == false, "reduce grip off after reset")
check(save_cars()["0xFR36|AAA111"].engine_power == 3, "car A tiers untouched by CYPHER reset")
check(near(CFG.front_grips["0xFR36|BBB222"], 0.60), "car B Front Grip untouched by CYPHER reset")
check(CFG.front_grips["0xCYPHER|CCC333"] == nil, "CYPHER Front Grip override cleared by reset")
check(near(f("fTractionBias"), 0.5), "traction bias back to CYPHER stock 0.5: " .. tostring(f("fTractionBias")))
check(near(fg_slider.value, 0.50), "slider shows 0.50 after reset: " .. tostring(fg_slider.value))
check(near(CFG.front_grips["0xFR36|AAA111"], 0.70) and near(CFG.front_grips["0xFR36|BBB222"], 0.60), "other cars' Front Grip values untouched by CYPHER reset")
tick(100) -- let the post-reset shop poll mute expire (1.5 s)

-- 11. not enough cash: refused without charging
storage["driftify_prices_v2"] = nil
for _, e in ipairs({ "drift_kit", "low_traction", "high_traction", "drivetrain", "engine_power", "final_drive", "top_speed" }) do
    local row = prices:get("pr_" .. e)
    if row and row.on_change then row.on_change(1000) end
end
wallet = 100
CFG.wallet_cache = wallet
local spent_before = storage["driftify_prices_v2"].spent or 0
handling:get("engine_power").on_select()
tick(1)
check(wallet == 100, "wallet unchanged when refused: " .. tostring(wallet))
check(save_cars()["0xCYPHER|CCC333"] == nil, "no tier granted without cash")
check(near(f("fCheatPowerIncrease"), 1.0), "no power applied without cash")
check(storage["driftify_prices_v2"].spent == spent_before, "spent unchanged when refused")

-- 12. if the native fails to change the value, readback mismatch is reported
wallet = 50000
CFG.wallet_cache = wallet
local real_call = vise.native.call
vise.native.call = function(name, sig, ...)
    local a = table.pack(...)
    if name == "VISE::_SET_VEHICLE_HANDLING_F32" and a[2] == joaat("fCheatPowerIncrease") then return false end
    return real_call(name, sig, ...)
end
handling:get("engine_power").on_select()  -- price 1000 base, tier 1 -> 1000
tick(1)
vise.native.call = real_call
local status_h = handling:get("status").text
check(status_h:find("failed") ~= nil, "no-op power setter is detected by readback: " .. status_h)
check(save_cars()["0xCYPHER|CCC333"].engine_power == 1, "pre: engine tier 1 stored for CYPHER")
check(near(f("fCheatPowerIncrease"), 1.0), "pre: power still 1.0 after failed write: " .. tostring(f("fCheatPowerIncrease")))

-- The in-game mod shop is only reachable with the F5 page closed.
UI.__opened[page] = false
SHOP_WALLET_LAST = wallet
SHOP_WALLET_DROP_UNTIL = 0.0
-- 13. in-game mod shop items on THIS car -> direct values (not stored per model)
-- A shop preview applies the item without charging the wallet; only a wallet
-- drop (a real purchase) commits the live slot.
world.slots[SLOT_ENGINE] = ITEM_ENGINE_T2
tick(80)
check(near(f("fCheatPowerIncrease"), 1.0), "preview without wallet drop ignored: " .. tostring(f("fCheatPowerIncrease")))
wallet -= 5000
tick(80)
check(near(f("fCheatPowerIncrease"), 1.9), "shop engine t2 -> power 1.9: " .. tostring(f("fCheatPowerIncrease")))
check(stats:get("st_f_fCheatPowerIncrease").text == "1.900", "stats show 1.900 after shop buy: " .. tostring(stats:get("st_f_fCheatPowerIncrease").text))
check(drift:get("car_name").text == "CYPHER  2/24", "car row 2/24 after shop t2 (shop overrides menu t1): " .. tostring(drift:get("car_name").text))
world.slots[SLOT_TOPSPEED] = ITEM_TOPSPEED_T1
world.slots[SLOT_ENGINE] = ITEM_ENGINE_T3
wallet -= 10000
tick(80)
check(near(f("fCheatPowerIncrease"), 2.5), "shop engine t3 -> power 2.5")
check(near(f("fTopSpeedModifierPct"), 8.0), "shop top_speed t1 -> 8%: " .. tostring(f("fTopSpeedModifierPct")))
check(math.abs(f("fInitialDriveMaxFlatVel") - 58.45 * 1.08) < 0.01, "shop top_speed t1 max vel *1.08: " .. tostring(f("fInitialDriveMaxFlatVel")))
check(near(f("fSteeringLock"), 35.0), "fSteeringLock untouched on CYPHER: " .. tostring(f("fSteeringLock")))
check(drift:get("car_name").text == "CYPHER  4/24", "car row 4/24: " .. tostring(drift:get("car_name").text))
-- removing the shop engine item falls back to the F5 tier 1 (menu) -> 1.4
world.slots[SLOT_ENGINE] = 0
tick(80)
check(near(f("fCheatPowerIncrease"), 2.5), "slot removal without wallet drop ignored (preview revert): " .. tostring(f("fCheatPowerIncrease")))
wallet -= 1
tick(80)
check(near(f("fCheatPowerIncrease"), 2.5), "shop purchase persists in per-car tiers after slot clears: " .. tostring(f("fCheatPowerIncrease")))
check(near(f("fTopSpeedModifierPct"), 8.0), "top_speed shop item still applied: " .. tostring(f("fTopSpeedModifierPct")))
-- shop items are per vehicle: another FR36 with empty slots stays stock
make_car("vehE", "0xFR36", "EEE555")
use_car("vehE")
tick(1) -- leaving CYPHER keeps its upgrades (sticky)
writes = {}
tick(2)
check(#writes == 0, "other FR36 (empty slots, no F5 tiers) has zero writes: " .. table.concat(writes, ","))
check(near(f("fCheatPowerIncrease"), 1.0, 1e-6), "other FR36 stays stock 1.0")
check(near(f("fTopSpeedModifierPct"), 0.0, 1e-6), "other FR36 top speed stays stock 0: " .. tostring(f("fTopSpeedModifierPct")))
check(near(f("fSteeringLock"), 40.0, 1e-6), "other FR36 fSteeringLock stays untouched 40: " .. tostring(f("fSteeringLock")))
check(near(cars["vehC"].fields[joaat("fCheatPowerIncrease")], 2.5), "sticky: left CYPHER keeps 2.5: " .. tostring(cars["vehC"].fields[joaat("fCheatPowerIncrease")]))
check(near(cars["vehC"].fields[joaat("fTopSpeedModifierPct")], 8.0), "sticky: left CYPHER keeps top speed 8%: " .. tostring(cars["vehC"].fields[joaat("fTopSpeedModifierPct")]))
-- re-enter CYPHER: menu engine tier 3 + top speed 1 return
world = cars["vehC"]
in_vehicle = true
tick(2)
check(near(f("fCheatPowerIncrease"), 2.5), "CYPHER re-entry: shop-bought engine tier 3 reapplied 2.5: " .. tostring(f("fCheatPowerIncrease")))
check(near(f("fTopSpeedModifierPct"), 8.0), "CYPHER re-entry: shop top speed t1 reapplied 8%: " .. tostring(f("fTopSpeedModifierPct")))
-- reset removes the car's shop items and clears its tiers
opt("reset_car").on_select(); tick(1); opt("reset_car").on_select(); tick(1)
check((world.slots[SLOT_ENGINE] or 0) == 0 and (world.slots[SLOT_TOPSPEED] or 0) == 0, "reset removes shop items from car slots")
check(save_cars()["0xCYPHER|CCC333"] == nil, "reset clears F5 tiers after shop buy")
tick(80)
tick(70)
check(near(f("fCheatPowerIncrease"), 1.0), "no re-apply after reset (slots empty): " .. tostring(f("fCheatPowerIncrease")))
check(near(f("fTopSpeedModifierPct"), 0.0), "top speed back to CYPHER stock 0: " .. tostring(f("fTopSpeedModifierPct")))
check(near(f("fSteeringLock"), 35.0), "fSteeringLock still untouched at CYPHER mock stock 35: " .. tostring(f("fSteeringLock")))

-- 14. leaving to on foot restores the car; shop BUY fallback commits a preview
UI.__opened[page] = true
local press_enter = false
vise.input = {
    keys = {},
    pad = {},
    just_pressed = function(vk)
        if vk == 0x0D then return press_enter end
        return vise.input.keys[vk] == true
    end,
    pad_just_pressed = function(b) return vise.input.pad[b] == true end,
}
make_car("vehD", "0xFR36", "DDD444")
use_car("vehD")
tick(2)
world.slots[SLOT_ENGINE] = ITEM_ENGINE_T3
tick(2)
check(near(f("fCheatPowerIncrease"), 1.0), "preview alone does not commit engine t3: " .. tostring(f("fCheatPowerIncrease")))
local wallet_before_shop = wallet
press_enter = true
tick(1)
press_enter = false
check(near(f("fCheatPowerIncrease"), 2.5), "SHOP BUY fallback engine t3 -> 2.5: " .. tostring(f("fCheatPowerIncrease")))
check(wallet < wallet_before_shop, "SHOP BUY fallback charged the wallet: " .. tostring(wallet_before_shop) .. " -> " .. tostring(wallet))
check(save_cars()["0xFR36|DDD444"].engine_power == 3, "SHOP BUY fallback persisted engine tier 3")
on_foot()
tick(3)
check(near(cars["vehD"].fields[joaat("fCheatPowerIncrease")], 2.5), "sticky: on foot car D keeps its 2.5: " .. tostring(cars["vehD"].fields[joaat("fCheatPowerIncrease")]))
check(drift:get("car_name").text == "Not in a vehicle", "on foot: F5 shows not in a vehicle: " .. tostring(drift:get("car_name").text))
world = cars["vehD"]
in_vehicle = true
tick(3)
check(near(f("fCheatPowerIncrease"), 2.5), "back in car D: shop-bought tier reapplies 2.5: " .. tostring(f("fCheatPowerIncrease")))
world.slots[SLOT_ENGINE] = 0
tick(80)
check(near(f("fCheatPowerIncrease"), 2.5), "car D slot cleared after preview revert keeps bought tier 2.5: " .. tostring(f("fCheatPowerIncrease")))
check(drift:get("car_name").text == "FR36  3/24", "car D row 3/24 after bought tier: " .. tostring(drift:get("car_name").text))
-- reset clears the shop-bought tier
opt("reset_car").on_select(); tick(1); opt("reset_car").on_select(); tick(1)
tick(80)
check(near(f("fCheatPowerIncrease"), 1.0), "car D reset clears bought tier -> stock 1.0: " .. tostring(f("fCheatPowerIncrease")))

-- 14b. tiny slip (normal cornering noise, < 1 m) is dropped silently
do
    world.speed = 3.0
    world.slip_deg = 12.0
    hints = {}
    local logs_before = #logs
    tick(12) -- ~0.2 s at 3 m/s -> ~0.6 m slid, under the 1 m minimum
    world.speed = 0.0
    world.slip_deg = 0.0
    tick(120)
    check(storage["driftify_club_v1"] == nil, "tiny <1 m slip is not banked")
    local banked_log = false
    for i = logs_before + 1, #logs do
        if logs[i]:find("DRIFT BANK") ~= nil or logs[i]:find("Drift banked") ~= nil then banked_log = true end
    end
    check(not banked_log, "tiny slip does not log a drift bank")
    local bank_hint = false
    for _, h in ipairs(hints) do
        if tostring(h.title):find("DRIFT BANKED") ~= nil or tostring(h.title):find("DRIFT  +") ~= nil then bank_hint = true end
    end
    check(not bank_hint, "tiny slip shows no drift hint")
    check(hudx("drift").visible == false, "tiny slip shows no drift HUD card")
    check(club:get("club_combo").text == "0 pts", "tiny slip leaves combo at 0 pts: " .. tostring(club:get("club_combo").text))
end

-- 15. Drift Club: slow drifts count; points = metres slid x length multiplier;
--     live HUD hint while sliding + bank/rank confirmation on screen
check(storage["driftify_club_v1"] == nil, "no club save yet")
local wallet_before_drift = wallet
hints = {}
notices = {}
-- angle gate: 19 deg at speed does not score; 20.5 deg does (after the 0.15 s hold)
world.speed = 5.0
world.slip_deg = 19.0
tick(100) -- 1.6 s at 19 deg
check(club:get("club_combo").text == "0 pts", "19 deg slide does not count (needs >= 20): " .. tostring(club:get("club_combo").text))
check(hudx("drift").visible == false, "no drift HUD card below 20 deg")
world.slip_deg = 20.5
tick(40) -- 0.64 s at 20.5 deg -> enters after 0.15 s hold and starts counting
check(club:get("club_combo").text ~= "0 pts" or tostring(hudx("drift").value):find("PTS") ~= nil, "20.5 deg slide counts (card=" .. tostring(hudx("drift").value) .. ", row=" .. tostring(club:get("club_combo").text) .. ")")
check(hudx("drift").visible == true, "drift HUD card shows at 20.5 deg")
world.speed = 5.0 -- 18 km/h: slow drift
world.slip_deg = 30.0
tick(260) -- ~4.1 s at 5 m/s -> ~20 m slid
check(club:get("club_combo").text:find("pts") ~= nil and club:get("club_combo").text ~= "0 pts", "slow drift builds combo: " .. tostring(club:get("club_combo").text))
check(club:get("club_combo").text:find("x1.5") ~= nil, "combo row shows x1.5 after 15 m: " .. tostring(club:get("club_combo").text))
check(club:get("club_mult").text:find("x1.5") ~= nil, "multiplier row x1.5: " .. tostring(club:get("club_mult").text))
check(storage["driftify_club_v1"] == nil, "combo not banked while still sliding")
check(hudx("drift").visible == true, "drift HUD card shown while sliding")
check(tostring(hudx("drift").title):find("DRIFT") ~= nil, "drift HUD title: " .. tostring(hudx("drift").title))
check(tostring(hudx("drift").value):find("PTS") ~= nil, "drift HUD value shows pts: " .. tostring(hudx("drift").value))
check(tostring(hudx("drift").lines[1]):find("Slip 30 deg") ~= nil and tostring(hudx("drift").lines[1]):find("Angle x1.25") ~= nil, "drift HUD line 1 shows live slip angle + angle multiplier: " .. tostring(hudx("drift").lines[1]))
check(tostring(hudx("drift").lines[2]):find("m slid") ~= nil and tostring(hudx("drift").lines[2]):find("Dist x1.5") ~= nil, "drift HUD line 2 shows distance/time + distance multiplier: " .. tostring(hudx("drift").lines[2]))
check(tostring(hudx("drift").lines[3]):find("Next dist x") ~= nil and tostring(hudx("drift").lines[3]):find(" at ") ~= nil, "drift HUD line 3 shows next distance milestone: " .. tostring(hudx("drift").lines[3]))
check(#hints == 0, "live drift HUD uses Direct2D card, no game hint box")
world.speed = 0.0
world.slip_deg = 0.0
tick(140) -- 2.24 s after the slide ends -> banks and the 0.5 s Club UI sync runs
check(storage["driftify_club_v1"] ~= nil, "club saved after banking")
local banked_slow = storage["driftify_club_v1"].points
check(banked_slow >= 280 and banked_slow < 450, "slow ~22 m slide banked with angle bonus (~330 pts): " .. tostring(banked_slow))
check(storage["driftify_club_v1"].rank == 1, "rank stays 1 (Nobody) below 100,000 pts: " .. tostring(storage["driftify_club_v1"].rank))
check(wallet == wallet_before_drift, "no rank reward before 100,000 pts: " .. tostring(wallet_before_drift) .. " -> " .. tostring(wallet))
check(club:get("club_rank").text == "Nobody", "club rank row Nobody: " .. tostring(club:get("club_rank").text))
check(tostring(club:get("club_rank").desc):find("no title yet") ~= nil, "rank row desc shows current rank description: " .. tostring(club:get("club_rank").desc))
check(club:get("club_earned").text == "$0", "club earned row $0: " .. tostring(club:get("club_earned").text))
check(club:get("club_next").text:find("Sideways Seedling") ~= nil, "next rank row mentions Sideways Seedling: " .. tostring(club:get("club_next").text))
check(tostring(club:get("club_next").desc):find("clutch kick") ~= nil, "next rank row desc shows the next rank description: " .. tostring(club:get("club_next").desc))
check(club:get("club_best").text ~= "0 pts", "best combo recorded: " .. tostring(club:get("club_best").text))
check(hudx("drift").visible == true and tostring(hudx("drift").title):find("BANKED") ~= nil, "banked banner in drift HUD card: " .. tostring(hudx("drift").title))
check(tostring(hudx("drift").value):find("PTS") ~= nil, "banked banner shows points: " .. tostring(hudx("drift").value))
check(tostring(hudx("drift").lines[1]):find("m slide") ~= nil and tostring(hudx("drift").lines[1]):find("x") ~= nil and tostring(hudx("drift").lines[1]):find("Peak") ~= nil, "bank banner shows length + multiplier + peak angle: " .. tostring(hudx("drift").lines[1]))
check(tostring(hudx("drift").lines[2]):find("Avg") ~= nil, "bank banner shows average angle: " .. tostring(hudx("drift").lines[2]))
check(#notices == 0 and #hints == 0, "no game HUD message or toast posted (Direct2D cards only)")
-- longer slide -> bigger multiplier (x2.5 at 45 m) and multiple rank ups
local wallet_before_long = wallet
world.speed = 10.0
world.slip_deg = 25.0
tick(360) -- 5.76 s at 10 m/s -> ~55 m slid (0.5 s Club row sync crosses 45 m)
check(club:get("club_mult").text:find("x2.5") ~= nil, "multiplier grows to x2.5 at ~45+ m: " .. tostring(club:get("club_mult").text))
world.speed = 0.0
world.slip_deg = 0.0
tick(100)
local banked_long = storage["driftify_club_v1"].points
check(banked_long >= 900, "48 m slide + previous bank >= 900 pts: " .. tostring(banked_long))
check(storage["driftify_club_v1"].rank == 1, "still Nobody after the 48 m slide: " .. tostring(storage["driftify_club_v1"].rank))
check(storage["driftify_club_v1"].earned == 0, "no rewards earned below 100,000 pts: " .. tostring(storage["driftify_club_v1"].earned))
check(wallet == wallet_before_long, "no cash paid on the long slide below 100,000 pts: " .. tostring(wallet_before_long) .. " -> " .. tostring(wallet))
-- multiplier cap at x5 after 120 m of one continuous slide
world.speed = 10.0
world.slip_deg = 25.0
tick(800) -- 12.8 s at 10 m/s -> ~128 m slid
check(club:get("club_mult").text == "x5.0 MAX", "multiplier caps at x5.0 after 120 m: " .. tostring(club:get("club_mult").text))
world.speed = 0.0
world.slip_deg = 0.0
tick(100)
check(storage["driftify_club_v1"].rank == 1, "still Nobody after capped slide (points still under 100,000): " .. tostring(storage["driftify_club_v1"].rank) .. " pts=" .. tostring(storage["driftify_club_v1"].points))
-- manual bank button banks the live combo immediately
world.speed = 5.0
world.slip_deg = 25.0
tick(45)
world.speed = 0.0
world.slip_deg = 0.0
local pts_before_manual = storage["driftify_club_v1"].points
club:get("club_bank").on_select()
tick(1)
check(storage["driftify_club_v1"].points > pts_before_manual, "Bank now button banks combo: " .. tostring(pts_before_manual) .. " -> " .. tostring(storage["driftify_club_v1"].points))

-- 15b. Deeper angle pays more per metre; short straight grace (~0.6 s) banks faster.
function test_angle_15b()
    local p0 = storage["driftify_club_v1"].points
    world.speed = 5.0
    world.slip_deg = 22.0
    tick(100) -- 1.6 s at shallow angle
    world.speed = 0.0
    world.slip_deg = 0.0
    tick(50) -- 0.8 s straight: over the 0.6 s grace -> banks
    local gain_shallow = storage["driftify_club_v1"].points - p0
    check(gain_shallow > 0, "shallow 22 deg slide banks after short straight grace: +" .. tostring(gain_shallow))
    p0 = storage["driftify_club_v1"].points
    world.speed = 5.0
    world.slip_deg = 55.0
    tick(100) -- same 1.6 s at deep angle
    world.speed = 0.0
    world.slip_deg = 0.0
    tick(50)
    local gain_deep = storage["driftify_club_v1"].points - p0
    check(gain_deep > gain_shallow * 1.3, "deep 55 deg angle pays much more than 22 deg: deep=" .. tostring(gain_deep) .. " shallow=" .. tostring(gain_shallow))
    check(storage["driftify_club_v1"].points > p0, "deep angle slide banked")
end
test_angle_15b()

-- 16. Sticky toggle: OFF restores stock on exit, ON keeps upgrades on the car
make_car("vehF", "0xFR36", "FFF666")
use_car("vehF")
tick(2)
handling:get("engine_power").on_select() -- Engine Power T1, price $1,000
tick(1)
check(near(f("fCheatPowerIncrease"), 1.4), "car F power 1.4 after buying T1: " .. tostring(f("fCheatPowerIncrease")))
opt("sticky").on_change(false)
tick(1)
check(storage["driftify_cfg_v2"].sticky == false, "sticky saved false")
on_foot()
tick(2)
check(near(cars["vehF"].fields[joaat("fCheatPowerIncrease")], 1.0), "sticky OFF: car F restored to stock 1.0 on exit: " .. tostring(cars["vehF"].fields[joaat("fCheatPowerIncrease")]))
opt("sticky").on_change(true)
tick(1)
check(storage["driftify_cfg_v2"].sticky == true, "sticky saved true")
world = cars["vehF"]
in_vehicle = true
tick(2)
check(near(f("fCheatPowerIncrease"), 1.4), "sticky ON again: car F re-applies its tier 1.4: " .. tostring(f("fCheatPowerIncrease")))
on_foot()
tick(2)
check(near(cars["vehF"].fields[joaat("fCheatPowerIncrease")], 1.4), "sticky ON: car F keeps 1.4 on exit: " .. tostring(cars["vehF"].fields[joaat("fCheatPowerIncrease")]))

-- 17. two-step arming expires after 6 s and restores the row badge
opt("reset_car").on_select()
tick(1)
check(opt("reset_car").badge == "Press again", "armed badge shown: " .. tostring(opt("reset_car").badge))
tick(400) -- 6.4 s
check(opt("reset_car").badge == "Free", "arm expires after 6 s and badge resets: " .. tostring(opt("reset_car").badge))
check(hudx("drift").visible == false, "drift HUD card hidden when not drifting / no banner")
check(#hints == 0 and #notices == 0, "no game HUD message or toast was ever posted during the whole test")

-- 18. donut / slow deep-angle circle slides keep the same combo (no reset)
use_car("vehF")
tick(3)
local club_pts_before = storage["driftify_club_v1"].points
world.speed = 2.0      -- ~7 km/h: below the old 3 m/s gate, above the new 1.2 m/s one
world.slip_deg = 150.0 -- deep donut/spin angle: above the old 140 cap, below the new 172 one
tick(150)              -- 2.4 s -> ~4.8 m slid
check(storage["driftify_club_v1"].points == club_pts_before, "slow deep-angle donut does not bank mid-slide")
check(club:get("club_combo").text ~= "0 pts", "slow 150 deg donut keeps building the combo: " .. tostring(club:get("club_combo").text))
check(hudx("drift").visible == true and tostring(hudx("drift").lines[2]):find("m slid") ~= nil, "donut HUD shows slid distance: " .. tostring(hudx("drift").lines[2]))
-- a short straight moment inside the circle (slip < 20 for 0.48 s) does not reset it either
world.slip_deg = 0.0
tick(30) -- 0.48 s < 0.6 s bank hold
check(storage["driftify_club_v1"].points == club_pts_before, "short straight correction keeps the combo alive")
check(club:get("club_combo").text ~= "0 pts", "combo persists through the brief correction")
world.slip_deg = 150.0
tick(30)
world.speed = 0.0
world.slip_deg = 0.0
tick(140)
check(storage["driftify_club_v1"].points > club_pts_before, "donut combo banks after the slide ends")

-- 19. Rebindable Driftify menu key (keyboard + controller)
UI.toggle_open = function(target)
    UI.__opened[target] = not UI.__opened[target]
end
local combo = { pressed = false, key = "", pad = nil }
UI.input = {
    combo = function(id, key, pad)
        combo.key = key
        combo.pad = pad
        return combo.pressed
    end,
}
UI.__opened[page] = false
tick(1)
check(UI.__opened[page] == false, "closed page stays closed while key not pressed")
combo.pressed = true
tick(1)
combo.pressed = false
check(UI.__opened[page] == true, "default menu key opens Driftify page")
check(combo.key == "F5" and combo.pad ~= nil and combo.pad[1] == "LB" and combo.pad[2] == "DPAD_RIGHT", "default shortcut is F5 / LB+DPAD_RIGHT")
tick(1)
check(UI.__opened[page] == true, "holding/repeating the key does not toggle twice")
opt("menu_key").on_select()
check(storage["driftify_cfg_v2"].menu_key == "F6" and opt("menu_key").badge == "F6", "keyboard menu key rebinds F5 -> F6: " .. tostring(opt("menu_key").badge))
opt("menu_pad").on_select()
check(storage["driftify_cfg_v2"].menu_pad == 2 and opt("menu_pad").badge == "LB+Left", "controller menu key rebinds LB+Right -> LB+Left: " .. tostring(opt("menu_pad").badge))
combo.pressed = true
tick(1)
combo.pressed = false
check(UI.__opened[page] == false, "rebound menu key closes Driftify page")
check(combo.key == "F6" and combo.pad ~= nil and combo.pad[1] == "LB" and combo.pad[2] == "DPAD_LEFT", "rebound shortcut polled: " .. tostring(combo.key) .. " " .. tostring(combo.pad and combo.pad[1]) .. "+" .. tostring(combo.pad and combo.pad[2]))
UI.input = nil
UI.__opened[page] = true

-- 20. Front Grip with no tier upgrades: per car, sticky, and re-applied on entry
make_car("vehG", "0xFR36", "GGG777")
use_car("vehG")
tick(3)
check(drift:get("car_name").text == "FR36  0/24", "fresh same-model car G has 0 tiers: " .. tostring(drift:get("car_name").text))
check(near(f("fTractionBias"), 0.5, 1e-6), "fresh same-model car G starts stock 0.50: " .. tostring(f("fTractionBias")))
check(near(fg_slider.value, 0.50, 1e-6), "slider shows 0.50 for car G: " .. tostring(fg_slider.value))
fg_slider.on_change(0.73)
tick(1)
check(near(f("fTractionBias"), 0.73) and near(CFG.front_grips["0xFR36|GGG777"], 0.73), "car G Front Grip 0.73 saved/applied with 0 tiers: " .. tostring(f("fTractionBias")))
check(save_cars()["0xFR36|GGG777"] == nil, "car G still has no tier upgrades")
on_foot()
tick(2)
check(near(cars["vehG"].fields[joaat("fTractionBias")], 0.73), "sticky: left car G keeps Front Grip 0.73: " .. tostring(cars["vehG"].fields[joaat("fTractionBias")]))
check(near(fg_slider.value, 0.50, 1e-6), "slider resets to 0.50 while on foot: " .. tostring(fg_slider.value))
fg_slider.on_change(0.80)
tick(1)
check(near(CFG.front_grips["0xFR36|GGG777"], 0.73), "Front Grip change ignored while on foot (car G stays 0.73)")
check(near(fg_slider.value, 0.50, 1e-6), "slider returns to 0.50 after ignored on-foot change: " .. tostring(fg_slider.value))
use_car("vehG")
tick(2)
check(near(f("fTractionBias"), 0.73), "car G Front Grip 0.73 re-applied on re-entry with 0 tiers: " .. tostring(f("fTractionBias")))
check(near(fg_slider.value, 0.73), "slider shows car G's 0.73 on re-entry: " .. tostring(fg_slider.value))
check(near(CFG.front_grips["0xFR36|AAA111"], 0.70) and near(CFG.front_grips["0xFR36|BBB222"], 0.60), "other same-model cars' Front Grip values unchanged")

-- 21. Custom drivetrain: Transmission submenu (per-car Stock / Driftify Auto / Manual)
local tmenu = handling:get("transmission").menu
check(tmenu ~= nil, "Transmission submenu exists under Handling tab")
local function trow(id)
    local r = tmenu:get(id)
    if r == nil then error("no transmission row " .. id) end
    return r
end
local mode_row = trow("trans_mode")
local gear_row = trow("trans_gear")
check(mode_row.kind == "choice" and mode_row.options[1] == "Stock Auto" and mode_row.options[2] == "Driftify Auto" and mode_row.options[3] == "Manual", "Transmission mode row offers Stock Auto / Driftify Auto / Manual")
check(mode_row.index == 1, "car G with no Take-Off defaults to Stock Auto: " .. tostring(mode_row.index))
check(trow("shift_up_key").badge == "E" and trow("shift_down_key").badge == "Q", "default shift keys E / Q: " .. tostring(trow("shift_up_key").badge) .. " / " .. tostring(trow("shift_down_key").badge))
check(trow("shift_up_pad").badge == "D-Pad Up" and trow("shift_down_pad").badge == "D-Pad Down", "default shift pads D-Pad Up / Down: " .. tostring(trow("shift_up_pad").badge) .. " / " .. tostring(trow("shift_down_pad").badge))

-- Driftify Auto on car G
mode_row.on_change("Driftify Auto", 2)
dtick(1)
check(storage["driftify_car_tiers_v2"].drive_modes["0xFR36|GGG777"] == 1, "car G mode Auto saved per car")
check(mode_row.index == 2 and DRIVE.mode == 1, "car G controller attached in Auto mode: " .. tostring(DRIVE.mode))
UI.__opened[page] = false
world.gear = 1
world.speed = 5.0
world.rpm = 3000.0
dtick(2)
check(world.gear == 1 and world.gear_max == 1 and world.gear_min == 1, "Auto locks gear 1 when moving forward: max=" .. tostring(world.gear_max) .. " min=" .. tostring(world.gear_min))
dtick(30) -- let the post-lock shift cooldown expire
world.rpm = 6800.0
dtick(1)
check(world.gear == 2 and DRIVE.gear == 2, "Auto upshifts 1->2 at 6800 rpm: gear=" .. tostring(world.gear))
world.rpm = 6900.0
dtick(1)
check(world.gear == 2, "Auto shift cooldown holds gear 2 for a moment")
dtick(30)
check(world.gear == 3 and DRIVE.gear == 3, "Auto upshifts 2->3 after cooldown: gear=" .. tostring(world.gear))
world.rpm = 2300.0
dtick(30)
check(world.gear == 2 and DRIVE.gear == 2, "Auto downshifts 3->2 when rpm falls below 2600: gear=" .. tostring(world.gear))
world.speed = 2.0
world.rpm = 1200.0
dtick(30)
check(world.gear == 1, "Auto downshifts to 1 near stall: gear=" .. tostring(world.gear))
world.speed = 0.2
dtick(2)
check(world.gear_max == 1 and world.gear_min == 0 and DRIVE.locked == false, "Auto releases to stock 0..1 range near standstill (reverse allowed): max=" .. tostring(world.gear_max) .. " min=" .. tostring(world.gear_min))
world.gear = 0
world.speed = 0.2
dtick(1)
check(world.gear == 0 and DRIVE.gear == 0 and DRIVE.locked == false, "game can select reverse while Auto controller is in standby: gear=" .. tostring(world.gear))
world.gear = 1
world.speed = 4.0
world.rpm = 2500.0
dtick(2)
check(world.gear == 1 and world.gear_max == 1 and world.gear_min == 1 and DRIVE.locked == true, "Auto takes over again once moving forward: max=" .. tostring(world.gear_max))

-- Low-revving car: the engine's rev limiter sits below the configured 6600
-- upshift RPM (e.g. a V8 that plateaus at ~5600). Auto must still upshift
-- once the revs plateau instead of bouncing on the limiter in gear 1.
world.gear = 1
world.speed = 8.0
world.rpm = 5600.0
dtick(2)
for i = 1, 60 do
    if i <= 4 then
        world.rpm = 4200.0 + i * 350.0
    else
        world.rpm = 5600.0
    end
    dtick(1)
end
check(DRIVE.gear >= 2 and world.gear >= 2, "Auto upshifts when a low rev limiter plateaus below up_rpm: gear=" .. tostring(world.gear) .. " drv=" .. tostring(DRIVE.gear))

-- Manual mode on car G
UI.__opened[page] = true
dtick(1)
mode_row.on_change("Manual", 3)
dtick(1)
check(storage["driftify_car_tiers_v2"].drive_modes["0xFR36|GGG777"] == 2 and mode_row.index == 3, "car G mode Manual saved per car")
check(DRIVE.mode == 2, "car G controller attached in Manual mode")
UI.__opened[page] = false
world.gear = 2
world.gear_max = 5
world.gear_min = 0
world.speed = 10.0
world.rpm = 4000.0
dtick(2)
check(world.gear == 2 and world.gear_max == 2 and world.gear_min == 2, "Manual locks the current gear: max=" .. tostring(world.gear_max))
dtick(12)
vise.input.keys.E = true
dtick(1)
vise.input.keys.E = false
check(world.gear == 3 and DRIVE.gear == 3, "Manual E shifts up 2->3: gear=" .. tostring(world.gear))
dtick(12)
vise.input.keys.Q = true
dtick(1)
vise.input.keys.Q = false
check(world.gear == 2 and DRIVE.gear == 2, "Manual Q shifts down 3->2: gear=" .. tostring(world.gear))
dtick(12)
world.rpm = 7000.0
vise.input.keys.Q = true
dtick(1)
vise.input.keys.Q = false
check(world.gear == 2, "Manual refuses a downshift that would over-rev: gear=" .. tostring(world.gear))
dtick(12)
world.rpm = 3000.0
vise.input.keys.Q = true
dtick(1)
vise.input.keys.Q = false
check(world.gear == 1, "Manual downshifts 2->1 at safe rpm: gear=" .. tostring(world.gear))
dtick(12)
vise.input.pad.DPAD_UP = true
dtick(1)
vise.input.pad.DPAD_UP = false
check(world.gear == 2 and DRIVE.gear == 2, "Manual pad D-Pad Up shifts up 1->2: gear=" .. tostring(world.gear))
dtick(30)
world.rpm = 7700.0
dtick(1)
check(world.gear == 3 and DRIVE.gear == 3, "Manual safety upshift at 7600+ rpm: gear=" .. tostring(world.gear))
world.rpm = 900.0
dtick(17)
check(world.gear == 2, "Manual anti-stall downshifts 3->2 at 900 rpm: gear=" .. tostring(world.gear))
dtick(17)
check(world.gear == 1 and DRIVE.gear == 1, "Manual anti-stall downshifts 2->1: gear=" .. tostring(world.gear))

-- Rebindable Manual shift keys (keyboard + controller)
trow("shift_up_key").on_select()
dtick(1)
check(CFG.shift_up_key == "R" and trow("shift_up_key").badge == "R" and storage["driftify_cfg_v2"].shift_up_key == "R", "Shift up key cycles E -> R (skips Q used by down): " .. tostring(CFG.shift_up_key))
trow("shift_down_key").on_select()
dtick(1)
check(CFG.shift_down_key == "T" and trow("shift_down_key").badge == "T" and storage["driftify_cfg_v2"].shift_down_key == "T", "Shift down key cycles Q -> T (skips R used by up): " .. tostring(CFG.shift_down_key))
dtick(30)
world.rpm = 3000.0
vise.input.keys.E = true
dtick(1)
vise.input.keys.E = false
check(world.gear == 1, "old E key no longer shifts after rebind: gear=" .. tostring(world.gear))
vise.input.keys.R = true
dtick(1)
vise.input.keys.R = false
check(world.gear == 2 and DRIVE.gear == 2, "rebound R key shifts up 1->2: gear=" .. tostring(world.gear))
dtick(30)
vise.input.keys.Q = true
dtick(1)
vise.input.keys.Q = false
check(world.gear == 2, "old Q key no longer shifts after rebind: gear=" .. tostring(world.gear))
vise.input.keys.T = true
dtick(1)
vise.input.keys.T = false
check(world.gear == 1 and DRIVE.gear == 1, "rebound T key shifts down 2->1: gear=" .. tostring(world.gear))
trow("shift_up_pad").on_select()
dtick(1)
check(CFG.shift_up_pad == 3 and trow("shift_up_pad").badge == "D-Pad Left" and storage["driftify_cfg_v2"].shift_up_pad == 3, "Shift up pad cycles to D-Pad Left (skips D-Pad Down): " .. tostring(trow("shift_up_pad").badge))
trow("shift_down_pad").on_select()
dtick(1)
check(CFG.shift_down_pad == 4 and trow("shift_down_pad").badge == "D-Pad Right" and storage["driftify_cfg_v2"].shift_down_pad == 4, "Shift down pad cycles to D-Pad Right (skips D-Pad Left): " .. tostring(trow("shift_down_pad").badge))
dtick(30)
world.rpm = 3000.0
vise.input.pad.DPAD_UP = true
dtick(1)
vise.input.pad.DPAD_UP = false
check(world.gear == 1, "old D-Pad Up no longer shifts after rebind: gear=" .. tostring(world.gear))
vise.input.pad.DPAD_LEFT = true
dtick(1)
vise.input.pad.DPAD_LEFT = false
check(world.gear == 2 and DRIVE.gear == 2, "rebound D-Pad Left shifts up 1->2: gear=" .. tostring(world.gear))
dtick(30)
vise.input.pad.DPAD_DOWN = true
dtick(1)
vise.input.pad.DPAD_DOWN = false
check(world.gear == 2, "old D-Pad Down no longer shifts after rebind: gear=" .. tostring(world.gear))
vise.input.pad.DPAD_RIGHT = true
dtick(1)
vise.input.pad.DPAD_RIGHT = false
check(world.gear == 1 and DRIVE.gear == 1, "rebound D-Pad Right shifts down 2->1: gear=" .. tostring(world.gear))

-- Stock Auto restores the stock gear range and stops controlling
UI.__opened[page] = true
dtick(1)
mode_row.on_change("Stock Auto", 1)
dtick(1)
check(storage["driftify_car_tiers_v2"].drive_modes["0xFR36|GGG777"] == 0, "explicit Stock mode saved per car")
check(DRIVE.mode == 0 and world.gear_max == 5 and world.gear_min == 0, "Stock restores factory gear range: max=" .. tostring(world.gear_max) .. " min=" .. tostring(world.gear_min))
UI.__opened[page] = false
world.gear = 4
world.speed = 12.0
world.rpm = 7000.0
dtick(3)
check(world.gear == 4 and world.gear_max == 5 and world.gear_min == 0, "Stock mode leaves shifting to the game")
UI.__opened[page] = true
dtick(1)

-- Per-car: car A has Drift Kit T2+ and no explicit mode -> defaults to Driftify Auto
use_car("vehA")
dtick(2)
check(DRIVE.mkey == "0xFR36|AAA111" and DRIVE.mode == 1, "Drift Kit T2+ car A defaults to Driftify Auto: mode=" .. tostring(DRIVE.mode))
check(mode_row.index == 2, "Transmission row shows Driftify Auto for car A: " .. tostring(mode_row.index))
check(storage["driftify_car_tiers_v2"].drive_modes["0xFR36|AAA111"] == nil, "car A uses the default (no explicit drive mode saved)")
check(cars["vehG"].gear_max == 5 and cars["vehG"].gear_min == 0, "leaving car G restored its stock gear range: max=" .. tostring(cars["vehG"].gear_max))
use_car("vehG")
dtick(2)
check(DRIVE.mkey == "0xFR36|GGG777" and DRIVE.mode == 0, "car G stays Stock Auto (same model, separate car): mode=" .. tostring(DRIVE.mode))
check(mode_row.index == 1, "Transmission row shows Stock Auto for car G: " .. tostring(mode_row.index))

-- Reset car to stock clears the car's transmission mode and restores the range
mode_row.on_change("Manual", 3)
dtick(1)
UI.__opened[page] = false
world.speed = 8.0
world.gear = 3
world.rpm = 4000.0
dtick(2)
check(world.gear_max == 3 and world.gear_min == 3, "Manual lock on car G before reset: max=" .. tostring(world.gear_max))
UI.__opened[page] = true
dtick(1)
opt("reset_car").on_select()
dtick(1)
opt("reset_car").on_select()
dtick(1)
check(storage["driftify_car_tiers_v2"].drive_modes["0xFR36|GGG777"] == nil, "reset clears car G's saved drive mode")
check(DRIVE.mode == 0 and world.gear_max == 5 and world.gear_min == 0, "reset restores the stock gear range: max=" .. tostring(world.gear_max) .. " min=" .. tostring(world.gear_min))
check(mode_row.index == 1, "Transmission row returns to Stock after reset: " .. tostring(mode_row.index))

-- 22. Always-on speedometer HUD in a vehicle (speed, gear, transmission mode, drivetrain layout)
check(DRIVE.layout_of(0.0) == "RWD" and DRIVE.layout_of(0.5) == "AWD" and DRIVE.layout_of(0.95) == "FWD", "drivetrain layout mapping: RWD <= 0.1, AWD, FWD >= 0.9")
UI.__opened[page] = false -- speedometer skips native updates while the F5 page is open (ui_kit hides HUD panels)
use_car("vehG")
dtick(2)
dtick(1)
check(hudx("speed").visible == true, "speedometer visible while in a car")
make_car("vehS", "0xFR36", "SSS999")
use_car("vehS")
world.speed = 26.8224 -- 60 mph
world.gear = 3
dtick(2)
dtick(1)
check(hudx("speed").visible == true, "speedometer visible in new car")
check(hudx("speed").value == "60 MPH", "speedometer shows 60 MPH: " .. tostring(hudx("speed").value))
check(hudx("speed").lines[1] == "Gear 3", "speedometer line 1 shows gear: " .. tostring(hudx("speed").lines[1]))
check(hudx("speed").lines[2] == "Stock | AWD", "speedometer line 2 shows mode + stock AWD layout: " .. tostring(hudx("speed").lines[2]))
mode_row.on_change("Manual", 3)
dtick(1)
dtick(1)
check(hudx("speed").lines[2] == "Manual | AWD", "speedometer shows Manual + AWD: " .. tostring(hudx("speed").lines[2]))
DRIVE.layout = DRIVE.layout_of(0.0)
HUD.speed_val = ""
dtick(1)
check(hudx("speed").lines[2] == "Manual | RWD", "speedometer shows RWD layout: " .. tostring(hudx("speed").lines[2]))
DRIVE.layout = DRIVE.layout_of(0.5)
dtick(1)
check(hudx("speed").lines[2] == "Manual | AWD", "speedometer shows AWD layout: " .. tostring(hudx("speed").lines[2]))
DRIVE.layout = DRIVE.layout_of(0.95)
dtick(1)
check(hudx("speed").lines[2] == "Manual | FWD", "speedometer shows FWD layout: " .. tostring(hudx("speed").lines[2]))
world.gear = 0
dtick(1)
dtick(1)
check(hudx("speed").lines[1] == "Gear R", "reverse gear shown as Gear R: " .. tostring(hudx("speed").lines[1]))
on_foot()
tick(2)
check(hudx("speed").visible == false, "speedometer hidden on foot")
use_car("vehS")
dtick(2)
dtick(1)
check(hudx("speed").visible == true, "speedometer returns when back in a car")

-- 23. Car-entry fast path: same instance + same profile skips the handling sweep
make_car("vehT", "0xFR36", "TTT555")
use_car("vehT")
tick(3)
handling:get("engine_power").on_select()
dtick(1)
check(near(f("fCheatPowerIncrease"), 1.4), "car T full first apply writes power 1.4: " .. tostring(f("fCheatPowerIncrease")))
check(DRIVE.applied_vk["0xFR36|TTT555"] ~= nil, "last successful apply recorded car T's handle")
use_car("vehG")
dtick(2)
writes = {}
use_car("vehT")
dtick(2)
check(#writes == 0, "same instance re-entry skips profile writes entirely: " .. table.concat(writes, ","))
check(near(f("fCheatPowerIncrease"), 1.4), "cached profile still reads power 1.4")
local skipped_log = false
for _, lg in ipairs(logs) do if tostring(lg):find("SKIP_APPLY", 1, true) then skipped_log = true end end
check(skipped_log, "car-entry fast path logged SKIP_APPLY")
-- Simulate a fresh instance of the same car: new entity handle and stock
-- handling values (a tuned old instance keeps its own CHandlingData copy).
cars["vehT"].veh = handle("vehT2")
cars["vehT"].fields[joaat("fCheatPowerIncrease")] = 1.0
writes = {}
for i = #logs, 1, -1 do logs[i] = nil end
use_car("vehT")
dtick(2)
local applied_log = false
for _, lg in ipairs(logs) do
    local t = tostring(lg)
    if t:find("APPLY AUTO_APPLY", 1, true) then applied_log = true end
    if t:find("SKIP_APPLY", 1, true) then applied_log = false end
end
check(applied_log, "new instance handle forces a full profile apply (logged APPLY AUTO_APPLY)")
check(near(f("fCheatPowerIncrease"), 1.4), "new instance re-applies power 1.4: " .. tostring(f("fCheatPowerIncrease")))
local has_power_write = false
for _, w in ipairs(writes) do if w:find("fCheatPowerIncrease") then has_power_write = true end end
check(has_power_write, "new instance freshly written power: " .. table.concat(writes, ","))

-- 24. Speedometer units toggle (Options > Speed units)
opt("speed_units").on_select()
check(CFG.speed_unit == 1 and opt("speed_units").badge == "KM/H", "speedometer unit cycles to KM/H: " .. tostring(opt("speed_units").badge))
world.speed = 26.8224
world.gear = 2
dtick(2)
check(hudx("speed").value == "97 KM/H", "speedometer shows KM/H: " .. tostring(hudx("speed").value))
opt("speed_units").on_select()
dtick(1)
check(CFG.speed_unit == 0 and hudx("speed").value == "60 MPH", "speedometer back to MPH: " .. tostring(hudx("speed").value))

-- 25. Per-car Driftify Auto shift RPM sliders
make_car("vehR", "0xFR36", "RRR666")
use_car("vehR")
world.speed = 8.0
world.rpm = 5400.0
mode_row.on_change("Driftify Auto", 2)
tick(1)
UI.__opened[page] = false
trow("shift_up_rpm").on_change(5500)
dtick(1)
check(CFG.drive_up_rpms["0xFR36|RRR666"] == 5500 and storage["driftify_car_tiers_v2"].drive_up_rpms["0xFR36|RRR666"] == 5500, "Upshift RPM slider saved per car: " .. tostring(CFG.drive_up_rpms["0xFR36|RRR666"]))
trow("shift_down_rpm").on_change(2400)
dtick(1)
check(CFG.drive_down_rpms["0xFR36|RRR666"] == 2400 and storage["driftify_car_tiers_v2"].drive_down_rpms["0xFR36|RRR666"] == 2400, "Downshift RPM slider saved per car: " .. tostring(CFG.drive_down_rpms["0xFR36|RRR666"]))
dtick(30)
check(world.gear == 1, "no upshift below custom 5500 rpm threshold: gear=" .. tostring(world.gear))
world.rpm = 5600.0
dtick(1)
check(world.gear == 2, "custom 5500 upshift threshold shifts at 5600: gear=" .. tostring(world.gear))
world.rpm = 2000.0
dtick(30)
check(world.gear == 1, "custom 2400 downshift threshold shifts down: gear=" .. tostring(world.gear))

-- 26. Speedometer HUD toggle (Options > Speedometer HUD)
check(CFG.speedo == true and opt("speedo").value == true, "Speedometer HUD defaults ON")
check(hudx("speed").visible == true, "speedometer visible before toggle off")
opt("speedo").on_change(false)
dtick(1)
check(CFG.speedo == false and storage["driftify_cfg_v2"].speedo == false, "Speedometer HUD toggle saves false")
check(hudx("speed").visible == false and HUD.speed_shown == false, "speedometer hidden when toggle is OFF")
dtick(5)
check(hudx("speed").visible == false, "speedometer stays hidden across ticks while OFF")
opt("speedo").on_change(true)
dtick(1)
check(CFG.speedo == true and storage["driftify_cfg_v2"].speedo == true, "Speedometer HUD toggle saves true")
check(hudx("speed").visible == true and hudx("speed").value == "18 MPH", "speedometer visible again after toggle ON: " .. tostring(hudx("speed").value))

-- 27. Custom drivetrain master toggle (Options > Custom drivetrain)
check(CFG.drive_enabled == true and opt("drive_enabled").value == true, "Custom drivetrain defaults ON")
check(DRIVE.mode == 1 and DRIVE.vkey ~= nil, "car R controller attached in Driftify Auto before toggle: " .. tostring(DRIVE.mode))
opt("drive_enabled").on_change(false)
check(CFG.drive_enabled == false and storage["driftify_cfg_v2"].drive_enabled == false, "Custom drivetrain toggle saves false")
check(DRIVE.mode == 0 and DRIVE.vkey == nil, "Custom drivetrain OFF detaches the controller: " .. tostring(DRIVE.mode))
check(world.gear_max == 5 and world.gear_min == 0, "detach restores the stock gear range: " .. tostring(world.gear_min) .. ".." .. tostring(world.gear_max))
world.rpm = 7000.0
dtick(10)
check(world.gear == 1, "Custom drivetrain OFF: no Driftify upshift at 7000 rpm: " .. tostring(world.gear))
check(tostring(trow("trans_gear").text):find("(off)", 1, true) ~= nil, "Transmission row shows (off): " .. tostring(trow("trans_gear").text))
local spd_l2 = tostring(hudx("speed").lines[2] or "")
check(spd_l2:find("Stock", 1, true) ~= nil and spd_l2:find("| ?", 1, true) == nil, "speedometer shows Stock + layout while custom drivetrain is OFF: " .. spd_l2)
opt("drive_enabled").on_change(true)
check(CFG.drive_enabled == true and storage["driftify_cfg_v2"].drive_enabled == true, "Custom drivetrain toggle saves true")
check(DRIVE.mode == 1 and DRIVE.vkey ~= nil, "Custom drivetrain ON re-attaches the controller: " .. tostring(DRIVE.mode))
world.rpm = 7000.0
dtick(30)
check(world.gear == 2, "Custom drivetrain ON: Driftify Auto shifts at 7000 rpm again: " .. tostring(world.gear))

-- 28. Kerosene Drivetrain & Sound hand-off ("kero" RPC -> drivetrain.ini)
vise.__kero = { p = 1, e = 1 }
tick(70) -- 1 Hz poll in the tick
check(DRIVE.kero.known and DRIVE.kero.present and DRIVE.kero.active, "Kerosene drivetrain detected active")
check(opt("kerosene").text == "ACTIVE (paused)", "Options row shows Kerosene ACTIVE (paused): " .. tostring(opt("kerosene").text))
check(DRIVE.vkey == nil and DRIVE.mode == 0, "Kerosene active pauses Driftify's drivetrain (detached): " .. tostring(DRIVE.mode))
check(CFG.drive_enabled == true and storage["driftify_cfg_v2"].drive_enabled == true, "Kerosene pause leaves the Custom drivetrain toggle ON")
world.gear = 2
world.rpm = 7000.0
dtick(10)
check(world.gear == 2, "Kerosene active: Driftify does not shift the gearbox: " .. tostring(world.gear))
local spd_l2k = tostring(hudx("speed").lines[2] or "")
check(spd_l2k:find("Stock", 1, true) ~= nil, "speedometer shows Stock while Kerosene owns the gearbox: " .. spd_l2k)
check(tostring(trow("trans_gear").text):find("(Kerosene)", 1, true) ~= nil, "Transmission row shows (Kerosene): " .. tostring(trow("trans_gear").text))
vise.__kero = { p = 1, e = 0 }
DRIVE.kero_refresh()
check(DRIVE.kero.present and not DRIVE.kero.active, "Kerosene present but OFF detected")
check(opt("kerosene").text == "Off", "Options row shows Kerosene Off: " .. tostring(opt("kerosene").text))
check(DRIVE.mode == 1 and DRIVE.vkey ~= nil, "Kerosene OFF resumes Driftify Auto: " .. tostring(DRIVE.mode))
world.gear = 2
world.rpm = 7000.0
dtick(30)
check(world.gear == 3, "Driftify Auto shifts again after Kerosene turned off: " .. tostring(world.gear))
-- toggle Custom drivetrain OFF while Kerosene is active: stays paused
vise.__kero = { p = 1, e = 1 }
DRIVE.kero_refresh()
opt("drive_enabled").on_change(false)
check(DRIVE.vkey == nil and DRIVE.mode == 0, "Custom drivetrain OFF + Kerosene active: still paused")
opt("drive_enabled").on_change(true)
check(DRIVE.vkey == nil and DRIVE.mode == 0, "Custom drivetrain ON while Kerosene active: stays paused (Kerosene wins)")
check(DRIVE.kero.present and DRIVE.kero.active, "Kerosene state kept while toggling the custom drivetrain")
vise.__kero = nil
DRIVE.kero_refresh()
check(not DRIVE.kero.present and not DRIVE.kero.active, "Kerosene not installed detected")
check(opt("kerosene").text == "Not installed", "Options row shows Kerosene Not installed: " .. tostring(opt("kerosene").text))
check(DRIVE.mode == 1 and DRIVE.vkey ~= nil, "Controller re-attaches after Kerosene is removed: " .. tostring(DRIVE.mode))
-- unavailable RPC (old plugin without "kero"): no pause, row Unavailable
vise.__kero = { ok = false }
DRIVE.kero_refresh()
check(not DRIVE.kero.known and not DRIVE.kero.active and opt("kerosene").text == "Unavailable", "kero RPC unavailable: no pause, row Unavailable: " .. tostring(opt("kerosene").text))
check(DRIVE.mode == 1 and DRIVE.vkey ~= nil, "Controller stays active when kero RPC is unavailable")
vise.__kero = nil
DRIVE.kero_refresh()

-- 29. Drift Kit tiers: T1 Drift Kit only; T2 Assistances (WIP); T3 Throttle Power (WIP)
function test_assist29()
    UI.__opened[page] = false
    wallet = 1000000
    CFG.wallet_cache = wallet
    local AV = {}
    local function reset_ctrl()
        CTRL_IN.steer, CTRL_IN.throttle, CTRL_IN.brake, CTRL_IN.handbrake = 0.0, 0.0, 0.0, 0.0
        if world ~= nil then
            world.override_inputs = false
            world.steer_in, world.throttle_in, world.brake_in, world.handbrake_in = nil, nil, nil, nil
        end
    end

    world = nil
    make_car("vehK", "0xFR36", "KKK111")
    use_car("vehK")
    world.speed, world.slip_deg = 0.0, 0.0
    tick(4)
    check(DRIVE.mode == 0, "car K stock starts Stock Auto: " .. tostring(DRIVE.mode))

    -- Tier 1: plain Drift Kit (Drift Setup item only), no assistance, no Auto default.
    drift:get("drift_kit").on_select()
    tick(6)
    check(CUR_TIERS.drift_kit == 1 and world.slot_item == DRIFT_ITEM, "Drift Kit T1 fits the Drift Setup item")
    check(CFG.assist.level() == 0, "Drift Kit T1 has no assistance: level=" .. tostring(CFG.assist.level()))
    check(DRIVE.mode == 0, "Drift Kit T1 keeps Stock Auto default: mode=" .. tostring(DRIVE.mode))
    local dk_desc = tostring(drift:get("drift_kit").desc)
    check(dk_desc:find("Assistances", 1, true) ~= nil and dk_desc:find("WIP", 1, true) ~= nil and dk_desc:find("Throttle Power", 1, true) ~= nil,
        "Drift Kit row desc names T2 Assistances (WIP) / T3 Throttle Power (WIP): " .. dk_desc)
    local about_wip = false
    for _, txt in pairs(label_sets) do
        if type(txt) == "string" and txt:find("Assistances", 1, true) ~= nil and txt:find("work in progress", 1, true) ~= nil then about_wip = true end
    end
    check(about_wip, "T2 shop/about label says Assistances work in progress")
    local about_tp = false
    for _, txt in pairs(label_sets) do
        if type(txt) == "string" and txt:find("Throttle Power", 1, true) ~= nil and txt:find("work in progress", 1, true) ~= nil then about_tp = true end
    end
    check(about_tp, "T3 shop/about label says Throttle Power work in progress")
    check(dset_row("drift_assist") ~= nil and dset_row("drift_assist").kind == "toggle" and CFG.drift_assist == true,
        "Drift Settings has Drift assist toggle default ON")

    reset_ctrl()
    CTRL_IN.throttle, CTRL_IN.steer = 1.0, 0.0
    world.speed, world.slip_deg = 18.0, 50.0
    tick(12)
    check(world.override_inputs == false and world.throttle_in == nil and world.steer_in == nil,
        "Drift Kit T1: no assist override or control inputs at deep slip")
    check(world.reduce_grip == false, "Drift Kit no longer enables reduce grip")

    -- Tier 2: Assistances (assist level 2; Driftify Auto default for gear hold).
    world.slip_deg = 0.0
    tick(10)
    drift:get("drift_kit").on_select()
    tick(6)
    check(CUR_TIERS.drift_kit == 2 and CFG.assist.level() == 2, "Drift Kit T2 -> Assistances (assist level 2)")
    check(DRIVE.mode == 1 and DRIVE.vkey ~= nil, "Drift Kit T2 defaults to Driftify Auto: " .. tostring(DRIVE.mode))

    -- Below the assist thresholds: nothing written, no override.
    reset_ctrl()
    CTRL_IN.throttle, CTRL_IN.steer = 1.0, 0.0
    world.speed, world.slip_deg = 12.0, 10.0
    tick(12)
    check(world.override_inputs == false and world.throttle_in == nil and world.steer_in == nil,
        "10 deg slip: no assist override or control inputs written")

    -- High-speed deep slide: throttle eased and opposite lock (left for positive slip).
    reset_ctrl()
    CTRL_IN.throttle, CTRL_IN.steer = 1.0, 0.0
    world.speed, world.slip_deg = 18.0, 50.0
    tick(12)
    AV.t2_thr, AV.t2_steer = world.throttle_in, world.steer_in
    check(world.override_inputs == true, "T2 deep slide: control-input override enabled")
    check(AV.t2_thr ~= nil and AV.t2_thr < 1.0 and AV.t2_thr > 0.2, "T2 throttle control eases throttle at 50 deg: " .. tostring(AV.t2_thr))
    check(AV.t2_steer ~= nil and AV.t2_steer < 0.0 and AV.t2_steer > -0.8, "T2 counter-steer adds left lock for positive slip: " .. tostring(AV.t2_steer))

    -- Player brake, handbrake and steering are forwarded while override is active.
    reset_ctrl()
    CTRL_IN.throttle, CTRL_IN.steer, CTRL_IN.brake, CTRL_IN.handbrake = 0.8, 0.25, 0.4, 1.0
    world.speed, world.slip_deg = 18.0, 55.0
    tick(14)
    check(world.brake_in ~= nil and near(world.brake_in, 0.4), "brake forwarded while override active: " .. tostring(world.brake_in))
    check(world.handbrake_in == true, "handbrake forwarded while override active")
    check(world.throttle_in ~= nil and world.throttle_in < 0.8, "player throttle 0.8 eased while active: " .. tostring(world.throttle_in))
    check(world.steer_in ~= nil and world.steer_in < 0.25, "counter-steer blends with player steer 0.25 -> " .. tostring(world.steer_in))

    -- Negative slip: mirror (right lock, positive steer input).
    reset_ctrl()
    CTRL_IN.throttle, CTRL_IN.steer = 1.0, 0.0
    world.speed, world.slip_deg = 18.0, -50.0
    tick(14)
    check(world.steer_in ~= nil and world.steer_in > 0.0, "negative slip adds right lock (positive steer): " .. tostring(world.steer_in))

    -- Straightening up releases the override (normal driving restored).
    world.slip_deg = 0.0
    CTRL_IN.throttle, CTRL_IN.steer, CTRL_IN.brake, CTRL_IN.handbrake = 0.0, 0.0, 0.0, 0.0
    tick(8)
    check(world.override_inputs == false and CFG.assist.active == false, "straightening up releases the control override")

    -- Opening the F5 page or leaving the car also releases it.
    reset_ctrl()
    CTRL_IN.throttle = 1.0
    world.speed, world.slip_deg = 18.0, 50.0
    tick(12)
    check(world.override_inputs == true, "override on before opening menu")
    UI.__opened[page] = true
    tick(1)
    check(world.override_inputs == false, "opening F5 releases the assist override")
    UI.__opened[page] = false
    tick(12)
    check(world.override_inputs == true, "closing F5 re-engages assist during the slide")
    on_foot()
    tick(2)
    check(world.override_inputs == false and CFG.assist.valid == false, "leaving the car releases override and clears assist state")
    use_car("vehK")
    tick(4)

    -- Speed scaling: same angle gets power at low speed, cut hard at high speed.
    world.slip_deg = 0.0
    tick(10)
    reset_ctrl()
    CTRL_IN.throttle, CTRL_IN.steer = 1.0, 0.0
    world.speed, world.slip_deg = 5.0, 70.0
    tick(12)
    check(world.throttle_in == 1.0, "low speed (5 m/s) 70 deg: throttle not cut: " .. tostring(world.throttle_in))
    reset_ctrl()
    CTRL_IN.throttle, CTRL_IN.steer = 1.0, 0.0
    world.speed, world.slip_deg = 20.0, 70.0
    tick(12)
    AV.high_thr = world.throttle_in
    check(AV.high_thr ~= nil and AV.high_thr < 0.6, "high speed (20 m/s) 70 deg: throttle cut hard: " .. tostring(AV.high_thr))

    -- Tier 3: Throttle Power = same Assistances plus 1.2x power.
    world.slip_deg = 0.0
    tick(10)
    drift:get("drift_kit").on_select()
    tick(6)
    check(CUR_TIERS.drift_kit == 3 and CFG.assist.level() == 2, "Drift Kit T3 keeps Assistances level 2")
    check(near(f("fCheatPowerIncrease"), 1.2), "Drift Kit T3 adds 1.2x Throttle Power: " .. tostring(f("fCheatPowerIncrease")))
    reset_ctrl()
    CTRL_IN.throttle, CTRL_IN.steer = 1.0, 0.0
    world.speed, world.slip_deg = 18.0, 50.0
    tick(12)
    AV.t3_thr, AV.t3_steer = world.throttle_in, world.steer_in
    check(AV.t3_thr ~= nil and AV.t2_thr ~= nil and math.abs(AV.t3_thr - AV.t2_thr) < 0.05,
        "T3 Assistances strength matches T2: " .. tostring(AV.t3_thr))
    check(AV.t3_steer ~= nil and AV.t2_steer ~= nil and math.abs(AV.t3_steer - AV.t2_steer) < 0.05,
        "T3 counter-steer matches T2: " .. tostring(AV.t3_steer))

    -- Drift assist toggle OFF disables all aids; ON restores them.
    dset_row("drift_assist").on_change(false)
    tick(2)
    check(CFG.drift_assist == false and storage["driftify_cfg_v2"].drift_assist == false, "Drift assist toggle saves false")
    check(CFG.assist.level() == 0 and world.override_inputs == false, "Drift assist OFF: level 0 and override released")
    reset_ctrl()
    CTRL_IN.throttle, CTRL_IN.steer = 1.0, 0.0
    world.speed, world.slip_deg = 18.0, 50.0
    tick(12)
    check(world.throttle_in == nil and world.steer_in == nil and world.override_inputs == false, "Drift assist OFF: no control shaping during a slide")
    dset_row("drift_assist").on_change(true)
    tick(4)
    check(CFG.drift_assist == true and storage["driftify_cfg_v2"].drift_assist == true and CFG.assist.level() == 2, "Drift assist toggle ON restores Assistances")

    -- Drift gear hold: T1 keeps Stock Auto, T2 enables Driftify Auto + gear hold.
    world.slip_deg = 0.0
    world.speed = 0.0
    make_car("vehL", "0xFR36", "LLL222")
    use_car("vehL")
    tick(4)
    drift:get("drift_kit").on_select() -- T1
    tick(6)
    check(DRIVE.mode == 0 and CFG.assist.level() == 0, "car L T1: Stock Auto default, no assist")
    drift:get("drift_kit").on_select() -- T2
    tick(6)
    check(DRIVE.mode == 1 and CUR_TIERS.drift_kit == 2, "car L T2: Driftify Auto + Assistances")
    reset_ctrl()
    CTRL_IN.steer, CTRL_IN.throttle = 0.0, 0.0
    world.gear, world.gear_max, world.gear_min, world.rpm = 1, 5, 0, 3000.0
    world.speed, world.slip_deg = 10.0, 20.0
    tick(34) -- lock gear 1, collect 20 Hz assist samples, let shift cooldown expire
    check(CFG.assist.drift_until > clock and world.override_inputs == false, "20 deg slide: gear hold armed, no input override needed")
    world.rpm = 6900.0 -- above normal Auto upshift (6600) but below T2 drift threshold (7100)
    dtick(1)
    check(world.gear == 1 and DRIVE.gear == 1, "T2 gear hold: stays in gear 1 at 6900 rpm during the slide: gear=" .. tostring(world.gear))
    world.rpm = 7200.0 -- past the T2 drift threshold (7100)
    dtick(1)
    check(world.gear == 2 and DRIVE.gear == 2, "T2 gear hold: upshifts 1->2 near redline at 7200 rpm: gear=" .. tostring(world.gear))
    -- Slide ends: after the hold grace and shift cooldown, normal Auto upshift resumes.
    world.slip_deg = 0.0
    world.rpm = 6900.0
    tick(90)
    check(world.gear >= 3 and world.gear == DRIVE.gear, "after the slide: normal Auto upshift resumes (2->3+): gear=" .. tostring(world.gear))
    -- Early drift downshift: 3->2 at 3600 rpm while sliding (normal downshift is 2600).
    world.gear, DRIVE.gear = 3, 3
    world.gear_max, world.gear_min, DRIVE.last_max, DRIVE.last_min = 3, 3, 3, 3
    world.rpm, world.speed, world.slip_deg = 3600.0, 8.0, 20.0
    DRIVE.last_shift = clock - 1.0
    tick(30)
    check(world.gear == 2 and DRIVE.gear == 2, "T2 drift downshift: 3->2 earlier at 3600 rpm while sliding: gear=" .. tostring(world.gear))
end
test_assist29()

-- 32. Drivetrain swap: one-time $5,000 unlock, then per-car cycle RWD -> AWD -> FWD
--     through the real drive bias (0.0 / 0.5 / 1.0), with live stats/layout.
function test_new_upgrades()
    wallet = 100000
    CFG.wallet_cache = wallet
    make_car("vehN", "0xFR36", "NNN999")
    use_car("vehN")
    tick(2)
    UI.__opened[page] = true
    check(handling:get("brake_force") ~= nil and handling:get("chassis") ~= nil, "Handling tab has Brake Force and Reinforced Chassis rows")
    -- Take-Off alone (no Drift Kit T2+) no longer switches the gearbox to Driftify Auto.
    local n_fd_before = tostring(handling:get("final_drive").badge)
    check(string.sub(n_fd_before, 1, 5) == "T0/3 ", "final_drive badge T0: " .. n_fd_before)
    handling:get("final_drive").on_select()
    tick(2)
    check(CUR_TIERS.final_drive == 1, "Take-Off T1 bought on car N: " .. tostring(CUR_TIERS.final_drive))
    check(DRIVE.mode == 0 and mode_row.index == 1, "Take-Off alone keeps Stock Auto (no Driftify Auto): mode=" .. tostring(DRIVE.mode) .. " row=" .. tostring(mode_row.index))
    check(world.gear_max == 5 and world.gear_min == 0, "Take-Off alone leaves the gear range stock: max=" .. tostring(world.gear_max) .. " min=" .. tostring(world.gear_min))
    check(near(f("fInitialDriveMaxFlatVel"), 69.63 * 1.15), "Take-Off T1 alone raises max flat vel x1.15: " .. tostring(f("fInitialDriveMaxFlatVel")))
    check(near(f("fFinalDriveRatio"), 3.5 * 1.15), "Take-Off T1 alone shortens final drive x1.15: " .. tostring(f("fFinalDriveRatio")))
    -- Brake Force and Reinforced Chassis are unconditional handling writes.
    handling:get("brake_force").on_select(); tick(1)
    check(near(f("fBrakeForce"), 1.0 * 1.15), "brake_force T1 -> fBrakeForce x1.15: " .. tostring(f("fBrakeForce")))
    handling:get("brake_force").on_select(); tick(1)
    check(near(f("fBrakeForce"), 1.0 * 1.30), "brake_force T2 -> fBrakeForce x1.30: " .. tostring(f("fBrakeForce")))
    handling:get("brake_force").on_select(); tick(1)
    check(near(f("fBrakeForce"), 1.0 * 1.50), "brake_force T3 -> fBrakeForce x1.50: " .. tostring(f("fBrakeForce")))
    check(handling:get("brake_force").badge == "MAX", "brake_force badge MAX: " .. tostring(handling:get("brake_force").badge))
    handling:get("chassis").on_select(); tick(1)
    check(near(f("fDeformationScale"), 1.0 * 0.75), "chassis T1 -> fDeformationScale x0.75: " .. tostring(f("fDeformationScale")))
    handling:get("chassis").on_select(); tick(1)
    check(near(f("fDeformationScale"), 1.0 * 0.50), "chassis T2 -> fDeformationScale x0.50: " .. tostring(f("fDeformationScale")))
    handling:get("chassis").on_select(); tick(1)
    check(near(f("fDeformationScale"), 1.0 * 0.25), "chassis T3 -> fDeformationScale x0.25: " .. tostring(f("fDeformationScale")))
    check(handling:get("chassis").badge == "MAX", "chassis badge MAX: " .. tostring(handling:get("chassis").badge))
    -- Reset restores stock brakes, deformation, final drive and max flat vel.
    UI.__opened[page] = true
    opt("reset_car").on_select(); tick(1); opt("reset_car").on_select(); tick(1)
    check(near(f("fBrakeForce"), 1.0), "reset restores stock fBrakeForce: " .. tostring(f("fBrakeForce")))
    check(near(f("fDeformationScale"), 1.0), "reset restores stock fDeformationScale: " .. tostring(f("fDeformationScale")))
    check(near(f("fFinalDriveRatio"), 3.5), "reset restores stock final drive: " .. tostring(f("fFinalDriveRatio")))
    check(near(f("fInitialDriveMaxFlatVel"), 69.63), "reset restores stock max flat vel: " .. tostring(f("fInitialDriveMaxFlatVel")))
    UI.__opened[page] = false
end

function test_drivetrain_swap()
    local dtm = drift:get("drivetrain_menu").menu
    local unlock_dt = dtm:get("drivetrain_unlock")
    local layout_dt = dtm:get("drivetrain_layout")
    local pr_dt = prices:get("pr_drivetrain_swap")
    check(pr_dt ~= nil and pr_dt.value == 0, "Prices tab has Drivetrain unlock row (zeroed by pr_zero): " .. tostring(pr_dt and pr_dt.value))
    pr_dt.on_change(5000)
    tick(1)
    check(storage["driftify_prices_v2"].prices["drivetrain_swap"] == 5000, "Drivetrain unlock price can be set to $5,000")
    check(tostring(unlock_dt.badge) == "$5,000", "Drivetrain unlock badge $5,000: " .. tostring(unlock_dt.badge))
    check(CFG.drivetrain_unlocked == false and unlock_dt.hidden == false and layout_dt.hidden == true, "Drivetrain locked by default")
    -- RWD car for the cycle
    wallet = 100000
    CFG.wallet_cache = wallet
    make_car("vehR", "0xRWDONLY", "RRR000")
    use_car("vehR")
    tick(2)
    check(near(f("fDriveBiasFront"), 0.0, 1e-6), "RWD stock front bias 0.0: " .. tostring(f("fDriveBiasFront")))
    check(DRIVE.layout == "RWD", "RWD stock layout: " .. tostring(DRIVE.layout))
    -- locked cycle is refused
    layout_dt.on_select()
    tick(1)
    check(near(f("fDriveBiasFront"), 0.0, 1e-6) and CFG.drive_layouts["0xRWDONLY|RRR000"] == nil, "locked drivetrain layout press does nothing")
    check(drift:get("status").text:find("locked") ~= nil, "locked layout status: " .. tostring(drift:get("status").text))
    -- unlock refused without enough cash
    wallet = 100
    CFG.wallet_cache = wallet
    unlock_dt.on_select()
    tick(1)
    check(CFG.drivetrain_unlocked == false and storage["driftify_cfg_v2"].drivetrain_unlocked ~= true, "Drivetrain unlock refused without enough cash")
    check(wallet == 100, "refused drivetrain unlock leaves wallet 100: " .. tostring(wallet))
    -- unlock success
    wallet = 6000
    CFG.wallet_cache = wallet
    unlock_dt.on_select()
    tick(1)
    check(CFG.drivetrain_unlocked == true and storage["driftify_cfg_v2"].drivetrain_unlocked == true, "Drivetrain unlocked flag saved")
    check(wallet == 1000, "Drivetrain unlock charged $5,000: 6000 -> " .. tostring(wallet))
    check(unlock_dt.hidden == true and layout_dt.hidden == false, "unlock hides unlock row and reveals layout row")
    check(dtm.selected == 2, "live menu moves highlight to layout row: sel=" .. tostring(dtm.selected))
    check(tostring(layout_dt.badge) == "RWD", "layout badge shows current car stock RWD: " .. tostring(layout_dt.badge))
    -- cycle RWD -> AWD (0.5)
    layout_dt.on_select()
    tick(1)
    check(near(f("fDriveBiasFront"), 0.5, 1e-6), "cycle 1: RWD -> AWD 0.50: " .. tostring(f("fDriveBiasFront")))
    check(DRIVE.layout == "AWD", "cycle 1 layout AWD: " .. tostring(DRIVE.layout))
    check(tostring(layout_dt.badge) == "AWD", "layout badge AWD: " .. tostring(layout_dt.badge))
    check(near(CFG.drive_layouts["0xRWDONLY|RRR000"], 0.5), "per-car layout saved 0.5 for 0xRWDONLY|RRR000")
    check(tostring(stats:get("st_f_fDriveBiasFront").text) == "0.500", "stats Drive bias shows 0.500: " .. tostring(stats:get("st_f_fDriveBiasFront").text))
    -- cycle AWD -> FWD (1.0)
    layout_dt.on_select()
    tick(1)
    check(near(f("fDriveBiasFront"), 1.0, 1e-6), "cycle 2: AWD -> FWD 1.00: " .. tostring(f("fDriveBiasFront")))
    check(DRIVE.layout == "FWD", "cycle 2 layout FWD: " .. tostring(DRIVE.layout))
    check(tostring(layout_dt.badge) == "FWD", "layout badge FWD: " .. tostring(layout_dt.badge))
    check(tostring(stats:get("st_f_fDriveBiasFront").text) == "1.000", "stats Drive bias shows 1.000: " .. tostring(stats:get("st_f_fDriveBiasFront").text))
    -- cycle FWD -> RWD (0.0)
    layout_dt.on_select()
    tick(1)
    check(near(f("fDriveBiasFront"), 0.0, 1e-6), "cycle 3: FWD -> RWD 0.00: " .. tostring(f("fDriveBiasFront")))
    check(DRIVE.layout == "RWD", "cycle 3 layout RWD: " .. tostring(DRIVE.layout))
    check(tostring(layout_dt.badge) == "RWD", "layout badge RWD: " .. tostring(layout_dt.badge))
    -- set AWD, leave to another car, layout stays with RWD car and other car keeps stock
    layout_dt.on_select()
    tick(1)
    check(near(f("fDriveBiasFront"), 0.5, 1e-6) and DRIVE.layout == "AWD", "set AWD before leaving: " .. tostring(f("fDriveBiasFront")))
    make_car("vehS", "0xFR36", "SSS999")
    use_car("vehS")
    tick(2)
    check(near(f("fDriveBiasFront"), 0.2, 1e-6), "other car keeps its own stock bias 0.2: " .. tostring(f("fDriveBiasFront")))
    check(tostring(layout_dt.badge) == "AWD", "other car badge shows its stock layout AWD: " .. tostring(layout_dt.badge))
    check(near(cars["vehR"].fields[joaat("fDriveBiasFront")], 0.5, 1e-6), "sticky: RWD car keeps its AWD layout while left: " .. tostring(cars["vehR"].fields[joaat("fDriveBiasFront")]))
    world = cars["vehR"]
    in_vehicle = true
    tick(2)
    check(near(f("fDriveBiasFront"), 0.5, 1e-6) and DRIVE.layout == "AWD", "back in RWD car: layout reapplied 0.5 AWD: " .. tostring(f("fDriveBiasFront")))
    check(tostring(layout_dt.badge) == "AWD", "layout badge AWD after re-entry: " .. tostring(layout_dt.badge))
    -- reset clears this car's layout back to stock RWD
    opt("reset_car").on_select(); tick(1); opt("reset_car").on_select(); tick(1)
    check(near(f("fDriveBiasFront"), 0.0, 1e-6), "RWD car reset restores stock bias 0.0: " .. tostring(f("fDriveBiasFront")))
    check(CFG.drive_layouts["0xRWDONLY|RRR000"] == nil, "reset clears this car's saved layout override")
    check(tostring(layout_dt.badge) == "RWD", "layout badge RWD after reset: " .. tostring(layout_dt.badge))
    local found = false
    for _, lg in ipairs(logs) do if tostring(lg):find("bias=0.50", 1, true) ~= nil then found = true end end
    check(found, "apply log shows bias=0.50 for AWD")
end
test_drivetrain_swap()
test_new_upgrades()

print(string.format("\nRESULT failures=%d", failures))
if failures > 0 then error("test failures") end
print("ALL TESTS PASSED")
