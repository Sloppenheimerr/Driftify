--!strict
-- drift/heat.luau - tyre heat model: cold -> optimal -> greasy.
-- Four wheel temps (FL, FR, RL, RR, deg C). Rear heat comes from wheelspin,
-- handbrake and sliding; front heat from lateral load and braking; airflow
-- cools them. The front/rear grip factors scale the car's profile tyre fields
-- (fTyreFriction* + grip caps) on top of the profile targets via H.apply().
-- The toggle has its own storage key (not part of the main config schema).
local H: any = {}

local KEY = "driftify_heat_v1"
local AMB = 20.0
local COLD = 45.0
local OPT_LO = 70.0
local OPT_HI = 100.0
local T_MAX = 135.0
local T_CAP = 160.0
local COLD_GRIP = 0.90
local HOT_GRIP = 0.84

local FRONT = { "fTyreFrictionFront", "fTyreGripFrontPeak", "fTyreGripFrontSlide", "fTyreGripFrontCurve" }
local REAR = { "fTyreFrictionRear", "fTyreGripRearPeak", "fTyreGripRearSlide", "fTyreGripRearCurve" }
local ALL = { FRONT[1], FRONT[2], FRONT[3], FRONT[4], REAR[1], REAR[2], REAR[3], REAR[4] }

H.enabled = false -- optional realism model: enable in Options > Tyre heat model
H.T = { COLD, COLD, COLD, COLD }
H.vkey = nil :: string?
H.resend = true
H.last_f = -1.0
H.last_r = -1.0
H.base = nil :: any
H.clean = true -- live tyre fields equal H.base (no heat offset applied)
H.last_cr = 1.0 -- last coast rear factor applied (early-exit guard)
H.t = 0.0 -- module clock (sum of step dt) for HUD display throttling
H.next_disp = 0.0 -- earliest H.t for the next temperature readout update
H.shown = nil :: { number }? -- last displayed temps (2 C buckets)
H.shown_state = ""

local function store_load(): any
    local vs: any = (vise :: any)
    if type(vs) == "table" and type(vs.storage) == "table" then
        local ok, v = pcall(vs.storage.get, KEY)
        if ok and type(v) == "table" then
            return v
        end
    end
    return nil
end

do
    local v = store_load()
    if v ~= nil and type(v.enabled) == "boolean" then
        H.enabled = v.enabled
    end
end

local function clamp(v: number, lo: number, hi: number): number
    if v < lo then
        return lo
    end
    if v > hi then
        return hi
    end
    return v
end

-- Grip multiplier for one tyre temperature: below OPT_LO cold tyres lose up
-- to 10%; 70..100 C is optimal (1.0); above OPT_HI the tyre fades toward the
-- greasy floor (0.84 at T_MAX).
H.grip_at = function(t: number): number
    if t < OPT_LO then
        return COLD_GRIP + (1.0 - COLD_GRIP) * clamp((t - AMB) / (OPT_LO - AMB), 0.0, 1.0)
    end
    if t > OPT_HI then
        return 1.0 - (1.0 - HOT_GRIP) * clamp((t - OPT_HI) / (T_MAX - OPT_HI), 0.0, 1.0)
    end
    return 1.0
end

H.factors = function(): (number, number)
    return H.grip_at((H.T[1] + H.T[2]) * 0.5), H.grip_at((H.T[3] + H.T[4]) * 0.5)
end

H.set_enabled = function(on: boolean)
    H.enabled = on == true
    H.resend = true
    local vs: any = (vise :: any)
    if type(vs) == "table" and type(vs.storage) == "table" then
        pcall(vs.storage.set, KEY, { enabled = H.enabled })
    end
end

local function state_of(avg: number, hottest: number): string
    if hottest >= 112.0 then
        return "GREASY"
    elseif hottest > 100.0 then
        return "HOT"
    elseif avg >= 70.0 then
        return "OPTIMAL"
    elseif avg >= 58.0 then
        return "WARMING"
    end
    return "COLD"
end

-- One model step while driving. run = RUN (speed m/s, cur_slip deg, throttle,
-- brake, handbrake, steer, drifting, slip_hold). Updates the HUD tyre fields
-- (tyres_visible/tyres_state/tyre_fl..rr, hud.dirty) and returns true when the
-- tyre fields should be (re)written via H.apply().
-- Entering a car: cold tyres, clear the saved base (the caller may call this
-- before apply_profile so the new car never uses the previous car's heat factor).
H.enter = function(vkey: string?)
    H.vkey = vkey
    H.T = { COLD, COLD, COLD, COLD }
    H.last_f = -1.0
    H.last_r = -1.0
    H.base = nil
    H.clean = true
    H.last_cr = 1.0
    H.shown = nil
    H.shown_state = ""
    H.resend = true
end

H.step = function(dt: number, run: any, hud: any, vkey: string?): boolean
    H.t += dt
    if vkey ~= H.vkey then
        H.enter(vkey)
    end
    -- Off and already hidden: nothing to do (unless a pending resend still has
    -- to restore the unheated tyre values).
    if not H.enabled and not H.resend and hud.tyres_visible ~= true then
        return false
    end
    local need = false
    if H.enabled then
        local speed = run.speed or 0.0
        if speed ~= speed or speed < 0.0 then
            speed = 0.0
        end
        local slip = run.cur_slip or 0.0
        if slip ~= slip or slip < 0.0 then
            slip = 0.0
        end
        local thr = clamp(run.throttle or 0.0, 0.0, 1.0)
        local brk = clamp(run.brake or 0.0, 0.0, 1.0)
        local hbk = clamp(run.handbrake or 0.0, 0.0, 1.0)
        local steer = clamp(run.steer or 0.0, -1.0, 1.0)
        local drifting = run.drifting == true or (run.slip_hold or 0.0) > 0.0
        local spd = clamp(speed, 0.0, 90.0)
        local slip_f = clamp(slip / 35.0, 0.0, 2.0)
        local slide = if drifting then 1.0 else clamp(slip_f, 0.0, 1.0) * 0.35
        -- Cooling from airflow; rolling/throttle baseline heat means gentle
        -- driving settles around 60-75 C (warming/optimal) instead of staying
        -- permanently cold, while sliding pushes the rears to HOT/GREASY.
        local cool = 0.008 + 0.0012 * spd
        -- The rolling baseline scales with speed (0 parked -> 1 at ~14 m/s) so
        -- parked/slow tyres cool toward ambient instead of the old constant
        -- baseline holding them hot; throttle/handbrake/slide heat is unchanged
        -- (a burnout still heats tyres while barely rolling).
        local roll = clamp(spd / 14.0, 0.0, 1.0)
        local qr = roll * 1.0 + thr * (2.2 + 3.0 * math.min(slip_f, 1.5))
            + hbk * 6.5 * (0.4 + 0.6 * clamp(spd / 12.0, 0.0, 1.0)) + slide * 0.6
        local qf = roll * 1.5 + 1.8 * math.min(slip_f, 1.5) * slide
            + brk * 4.0 * clamp(spd / 20.0, 0.0, 1.0)
        local T = H.T
        local side = 0.10 * steer
        local function evolve(t: number, q: number, s: number): number
            return clamp(t + (q * s - (t - AMB) * cool) * dt, -5.0, T_CAP)
        end
        T[1] = evolve(T[1], qf, 1.0 + side)
        T[2] = evolve(T[2], qf, 1.0 - side)
        T[3] = evolve(T[3], qr, 1.0 + side * 0.6)
        T[4] = evolve(T[4], qr, 1.0 - side * 0.6)
        local ff, rf = H.factors()
        if H.resend or math.abs(ff - H.last_f) > 0.004 or math.abs(rf - H.last_r) > 0.004 then
            H.resend = false
            H.last_f, H.last_r = ff, rf
            need = true
        end
    elseif H.resend then
        H.resend = false
        H.last_f, H.last_r = 1.0, 1.0
        need = true
    end
    if not H.enabled then
        if hud.tyres_visible then
            hud.tyres_visible = false
            hud.tyres_state = ""
            hud.dirty = true
        end
        H.shown = nil
        H.shown_state = ""
        return need
    end
    -- HUD display: overall state (the hottest tyre decides HOT/GREASY so an
    -- overheated rear is never hidden) + temps bucketed to 2 C, refreshed at
    -- most 4 times/s (state/visibility changes apply at once) so the overlay
    -- pane does not redraw for every single degree while tyres heat up.
    local avg = (H.T[1] + H.T[2] + H.T[3] + H.T[4]) * 0.25
    local hottest = math.max(H.T[1], H.T[2], H.T[3], H.T[4])
    local state = state_of(avg, hottest)
    local d1 = math.floor(H.T[1] / 2.0 + 0.5) * 2.0
    local d2 = math.floor(H.T[2] / 2.0 + 0.5) * 2.0
    local d3 = math.floor(H.T[3] / 2.0 + 0.5) * 2.0
    local d4 = math.floor(H.T[4] / 2.0 + 0.5) * 2.0
    local sh = H.shown
    local temps_diff = sh == nil or d1 ~= sh[1] or d2 ~= sh[2] or d3 ~= sh[3] or d4 ~= sh[4]
    local forced = hud.tyres_visible ~= true or state ~= H.shown_state
    if forced or (temps_diff and H.t >= H.next_disp) then
        H.next_disp = H.t + 0.25
        H.shown = { d1, d2, d3, d4 }
        H.shown_state = state
        hud.tyres_visible = true
        hud.tyre_fl, hud.tyre_fr, hud.tyre_rl, hud.tyre_rr = d1, d2, d3, d4
        hud.tyres_state = state
        hud.dirty = true
    end
    return need
end

-- Scale the car's profile tyre targets (base = profile.grip_values) by the
-- current axle heat factors and write only the fields that differ. With the
-- model disabled the factors are 1.0, so this also restores the base values.
H.apply = function(ctx: any, veh: any, base: any, force: boolean?, coast_rear: number?): boolean
    if type(base) ~= "table" then
        return true
    end
    local cr = if type(coast_rear) == "number" and coast_rear == coast_rear then coast_rear else 1.0
    -- Heat off, coast off and these exact base values are already known to be
    -- live: skip the 8-field read (the common case while the model is disabled).
    if not force and not H.enabled and H.clean == true and H.base == base and cr == H.last_cr then
        return true
    end
    H.base = base
    local ff, rf = 1.0, 1.0
    if H.enabled then
        ff, rf = H.factors()
    end
    local got = ctx.get_many(veh, ALL)
    if got == nil then
        return false
    end
    local changed: { string } = {}
    local vals: { [string]: number } = {}
    local function add(names: { string }, mult: number)
        for _, name in ipairs(names) do
            local b = base[name]
            if type(b) == "number" and b == b then
                local want = b * mult
                local cur = got[name]
                if cur == nil or math.abs(cur - want) > 0.0004 then
                    table.insert(changed, name)
                    vals[name] = want
                end
            end
        end
    end
    add(FRONT, ff)
    add(REAR, rf * cr)
    local hot_factor = ff ~= 1.0 or rf ~= 1.0
    local coast_factor = cr ~= 1.0
    if #changed == 0 then
        H.clean = (not hot_factor) and not coast_factor
        H.last_cr = cr
        return true
    end
    local rb = ctx.set_many(veh, changed, vals)
    if rb == nil then
        return false
    end
    for _, name in ipairs(changed) do
        local r = rb[name]
        if r == nil or math.abs(r - vals[name]) > 0.003 then
            return false
        end
    end
    H.clean = (not hot_factor) and (cr == 1.0)
    H.last_cr = cr
    return true
end

-- Leaving the car: put the unheated profile base back (sticky handling keeps
-- the tuned car after exit), drop the saved base and reset the model + HUD.
H.leave = function(ctx: any, veh: any, hud: any)
    if hud ~= nil and hud.tyres_visible then
        hud.tyres_visible = false
        hud.tyres_state = ""
        hud.dirty = true
    end
    H.shown = nil
    H.shown_state = ""
    if H.clean ~= true and type(H.base) == "table" and veh ~= nil and ctx ~= nil then
        local got = ctx.get_many(veh, ALL)
        if got ~= nil then
            local changed: { string } = {}
            local vals: { [string]: number } = {}
            for _, name in ipairs(ALL) do
                local b = H.base[name]
                local cur = got[name]
                if type(b) == "number" and b == b and (cur == nil or math.abs(cur - b) > 0.0004) then
                    table.insert(changed, name)
                    vals[name] = b
                end
            end
            if #changed > 0 then
                ctx.set_many(veh, changed, vals)
            end
        end
    end
    H.base = nil
    H.clean = true
    H.last_cr = 1.0
    H.T = { COLD, COLD, COLD, COLD }
    H.vkey = nil
    H.last_f, H.last_r = -1.0, -1.0
    H.resend = true
end

-- Options-menu toggle row (saved by set_enabled; no main-config schema change).
H.toggle_row = function(ui: any, hud: any): any
    return ui.toggle("Tyre heat model", H.enabled, function(on: boolean)
        H.set_enabled(on)
        hud.dirty = true
    end, { id = "tyre_heat", desc = "ON: tyres warm up, overheat and lose grip; temps on HUD. OFF: stock grip." })
end

return H
