--!strict
-- drift/coast.luau - Drift Coast: throttle-lift carry.
-- When you lift off the gas mid-drift, the car holds a short "freewheel"
-- (near-zero engine braking) so the rear tyres don't grip up and end the slide;
-- an optional rear-looseness factor is applied on top. Per-car config (keyed by
-- model + plate), defaulting to the Fathom FR36 tune. Each car is tuned by hand.
local C: any = {}

local KEY = "driftify_coast_v1"

-- FR36 tune: 0.6 s carry, full freewheel (effective floor 0.1), mild rear looseness.
C.DEFAULTS = {
    enabled = false,
    time = 0.6,
    power = 0.0,
    rear_grip = 0.90,
}

-- Per-car overrides: car_key -> { enabled?, time?, power?, rear_grip? }.
C.cars = {} :: { [string]: any }

-- Live carry state for the car we are driving.
C.state = { car = nil :: string?, since = -1.0, clock = -1.0 }

-- Current car being tuned in the submenu.
C.cur = nil :: string?

-- Row references for C.sync (values refreshed when the car changes).
C._rows = { enabled = nil :: any, time = nil :: any, power = nil :: any, rear_grip = nil :: any }

local function vs(): any
    return (vise :: any)
end

local function load()
    local v = vs()
    if type(v) == "table" and type(v.storage) == "table" then
        local ok, t = pcall(v.storage.get, KEY)
        if ok and type(t) == "table" then
            local c = t :: any
            if type(c.cars) == "table" then
                C.cars = c.cars
            end
            if type(c.defaults_enabled) == "boolean" then
                C.DEFAULTS.enabled = c.defaults_enabled
            end
        end
    end
end

local function save()
    local v = vs()
    if type(v) == "table" and type(v.storage) == "table" then
        pcall(v.storage.set, KEY, { cars = C.cars, defaults_enabled = C.DEFAULTS.enabled })
    end
end

load()

local function num(v: any, fb: number): number
    if type(v) == "number" and v == v then
        return v
    end
    return fb
end

-- Merged config for a car (defaults + per-car overrides).
C.g = function(car_key: string?): any
    local o = if car_key ~= nil then C.cars[car_key] else nil
    local e = C.DEFAULTS.enabled
    local t = C.DEFAULTS.time
    local p = C.DEFAULTS.power
    local r = C.DEFAULTS.rear_grip
    if type(o) == "table" then
        if type(o.enabled) == "boolean" then e = o.enabled end
        t = num(o.time, t)
        p = num(o.power, p)
        r = num(o.rear_grip, r)
    end
    return { enabled = e, time = t, power = p, rear_grip = r }
end

C.set = function(car_key: string?, field: string, value: any)
    if car_key == nil then
        return
    end
    local o = C.cars[car_key]
    if o == nil then
        o = { enabled = C.DEFAULTS.enabled, time = C.DEFAULTS.time, power = C.DEFAULTS.power, rear_grip = C.DEFAULTS.rear_grip }
        C.cars[car_key] = o
    end
    o[field] = value
    save()
end

C.reset = function(car_key: string?)
    if car_key ~= nil then
        C.cars[car_key] = nil
        save()
    end
    C.sync(car_key)
end

-- Global on/off for every car (Options > Disable all extras).
C.set_all_enabled = function(on: boolean)
    C.DEFAULTS.enabled = on == true
    for _, o in pairs(C.cars) do
        if type(o) == "table" then
            o.enabled = on == true
        end
    end
    save()
    C.sync(C.cur)
end

-- Track the current lift window (call once per throttle tick).
C.note = function(car_key: string?, throttle: number, sliding: boolean, clock: number)
    if car_key ~= C.state.car then
        C.state.car = car_key
        C.state.since = -1.0
    end
    C.state.clock = clock
    if throttle >= 0.03 or not sliding then
        C.state.since = -1.0
    elseif C.state.since < 0.0 then
        C.state.since = clock
    end
end

C.active = function(car_key: string?): boolean
    local g = C.g(car_key)
    if not g.enabled then
        return false
    end
    local s = C.state
    return s.car == car_key and s.since >= 0.0 and (s.clock - s.since) < g.time
end

-- Engine-power floor during an active coast (nil = not coasting).
C.power_mult = function(car_key: string?): number?
    if not C.active(car_key) then
        return nil
    end
    return C.g(car_key).power
end

-- Rear-grip factor during an active coast (1.0 = no change).
C.rear_factor = function(car_key: string?): number
    if not C.active(car_key) then
        return 1.0
    end
    return C.g(car_key).rear_grip
end

local function clamp_round(v: number, lo: number, hi: number): number
    return math.clamp(math.floor(v * 100.0 + 0.5) / 100.0, lo, hi)
end

-- Drift Coast submenu rows (tunes the current car, C.cur).
C.rows = function(ui: any): { any }
    local g = C.g(C.cur)
    local rows: { any } = {
        ui.info("Car", if C.cur ~= nil then "Tuned" else "Get in a vehicle", {
            id = "coast_car",
            desc = "Per-car: these values save to the car you're in. Tune each drift car by hand.",
        }),
    }
    C._rows.enabled = ui.toggle("Drift Coast", g.enabled, function(on: boolean)
        C.set(C.cur, "enabled", on)
    end, { id = "coast_enabled", desc = "Keeps your drift alive through a brief throttle lift instead of the car gripping up." })
    table.insert(rows, C._rows.enabled)
    C._rows.time = ui.slider("Carry time", {
        id = "coast_time", min = 0.0, max = 2.0, step = 0.05, value = g.time, format = "%.2f s",
        desc = "How long the drift carries after you lift off the gas.",
    }, function(v: number)
        C.set(C.cur, "time", clamp_round(v, 0.0, 2.0))
    end)
    table.insert(rows, C._rows.time)
    C._rows.power = ui.slider("Freewheel floor", {
        id = "coast_power", min = 0.0, max = 0.3, step = 0.01, value = g.power, format = "%.2fx",
        desc = "How much the engine brakes the car while coasting off the gas. 0 = roll free (drift carries longest); higher = rear grips up sooner.",
    }, function(v: number)
        C.set(C.cur, "power", clamp_round(v, 0.0, 0.3))
    end)
    table.insert(rows, C._rows.power)
    C._rows.rear_grip = ui.slider("Coast rear looseness", {
        id = "coast_rear_grip", min = 0.5, max = 1.0, step = 0.01, value = g.rear_grip, format = "%.2fx",
        desc = "Extra rear slide during a coast (<1.00 = looser; 1.00 = off). Lower carries the drift more but spins easier - tune gently.",
    }, function(v: number)
        C.set(C.cur, "rear_grip", clamp_round(v, 0.5, 1.0))
    end)
    table.insert(rows, C._rows.rear_grip)
    table.insert(rows, ui.action("Reset this car", function()
        C.reset(C.cur)
    end, { id = "coast_reset", badge = "Free", desc = "Back to the Fathom FR36 default tune." }))
    return rows
end

-- Refresh row values when the tuned car changes.
C.sync = function(car_key: string?)
    C.cur = car_key
    local g = C.g(car_key)
    if C._rows.enabled ~= nil then
        C._rows.enabled.value = g.enabled
    end
    if C._rows.time ~= nil then
        C._rows.time.value = g.time
    end
    if C._rows.power ~= nil then
        C._rows.power.value = g.power
    end
    if C._rows.rear_grip ~= nil then
        C._rows.rear_grip.value = g.rear_grip
    end
end

return C
