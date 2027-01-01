--!strict
-- drift/throttle.luau - Driftify throttle / power assist for Driftify.
-- Loaded from driftify.luau with require("@/drift/throttle").
--
-- Runs at 20 Hz and writes the car's effective engine power multiplier
-- (fCheatPowerIncrease = base engine power x trim) through the core plugin:
--   * Progressive throttle: the pedal is shaped before it becomes power.
--     Analog trigger: effective throttle = throttle^curve (gentle tip-in, full
--     throttle still 100%). Keyboard / digital: a stomp ramps up over ~0.25 s
--     instead of jumping to 100%; lifting is always instant.
--   * Slope trim: downhill (RUN.grade > 0) scales power down with grade, so the
--     same pedal gives roughly the same wheel torque on a descent as on flat.
--   * Engine-brake softening: while sliding off-throttle a low power multiplier
--     reduces the engine's overrun drag, so the rear wheels keep turning
--     instead of hooking up / locking.
--   * Nose guard: while sliding, if slip angle is at / past the target angle
--     (or rising towards it), power is trimmed in a few clear steps so rotation
--     stalls before a spin. The target is the angle you WANT the nose at - not
--     where the nose is pointing right now. The trim is quantised (G_STEPS) with
--     hysteresis: cuts are immediate, recovery is a slow staircase, so the
--     power does not bang-bang around the target.
--
-- Each power write re-arms the game's handling-cheat block through a core RPC,
-- so writes are budgeted: no write at base power, deadband, minimum spacing,
-- and the stepped guard keeps the write count low.
--
-- ML-ready: T.features(ctx) builds the sensor/feature table (kept on
-- T.last_features), T.decide(feat, cfg) is the pure heuristic policy and
-- T.post(feat, out, cfg) is an optional learned-policy hook inside T.update.

local T: any = {}
T.base = 1.0 -- engine power tier value last applied (fCheatPowerIncrease base)
T.applied = nil :: number? -- value currently written by this controller
T.write = nil :: any -- function(veh, value) -> boolean (set from driftify.luau)
T.write_hb = nil :: any -- function(veh, value) -> boolean for fHandBrakeForce
T.read_hb = nil :: any -- function(veh) -> number? for fHandBrakeForce
T.hb_base = nil :: number? -- handbrake force before downhill softening
T.hb_applied = nil :: number? -- handbrake force currently written
T.hb_active = false -- downhill handbrake softening engaged
T.hb_last = -99.0 -- T.t of the last handbrake force write
T.hb_f = 1.0 -- current handbrake force factor (1 = stock)
T.poll = 0.0
T.slip_ema = -1.0
T.thr_s = 0.0 -- shaped throttle (after curve + rise limiter)
T.min_mult = 1.0 -- lowest trim seen during the current slide (logging)
T.t = 0.0 -- module clock (seconds)
T.slid = false -- sliding state with hysteresis
T.glvl = 1 -- nose guard step index (1 = full power .. #G_STEPS = max trim)
T.gup_at = -99.0 -- T.t when the current upward-step condition started
T.gstep_at = -99.0 -- T.t of the last guard step change
T.last_write = -99.0 -- T.t of the last power write
T.perf_writes = 0 -- writes since driftify.luau last logged PERF
T.log_writes = false -- diagnostic THR WRITE lines (set true to debug writes)
T.last_features = nil
T.tech = nil :: any -- optional drift/kick.luau: torque_mult() + flags() (Clutch Kick / Shift Lock)
T.coast = nil :: any -- optional drift/coast.luau: throttle-lift carry (Drift Coast)
T._coast_power = nil :: number? -- current Drift Coast freewheel floor (nil = not coasting)
T.status = {
    mult = 1.0, thr = 1.0, thr_eff = 0.0, slope = 1.0, guard = 1.0,
    eb = 0.0, sliding = false, rising = false, kick = false, lock = false,
}

local GUARD_K = { [0] = 0.0, [1] = 0.9, [2] = 1.7, [3] = 2.6 }
-- Nose guard output steps (share of power kept) and the hysteresis between
-- them. 1.0 -> 0.80 -> 0.62 -> 0.46 -> 0.33 -> 0.25.
local G_STEPS = { 1.0, 0.80, 0.62, 0.46, 0.33, 0.25 }
local G_HYST = 0.08 -- extra demand needed before stepping power back up
local G_HOLD = 0.22 -- seconds the demand must stay up before stepping up
local G_GAP = 0.14 -- minimum seconds between two upward steps
local GUARD_FLOOR = 0.25
local EB_FLOOR = 0.15
local RISE_RATE = 4.0 -- shaped throttle units per second (0 -> 1 in 0.25 s)
local MUL_MIN = 0.05
local MUL_MAX = 1.0
local SMALL_WRITE_GAP = 0.09 -- s between small power steps
local BIG_WRITE_DIFF = 0.22 -- share of base power that counts as a big swing
-- Downhill handbrake softening: factor = 1 - HB_SOFT_K * slope * min(1, grade/0.10)
local HB_SOFT_K = 0.5
local HB_FLOOR = 0.40
local HB_GRADE = 0.02
local HB_WRITE_GAP = 0.15
local HB_DEADBAND = 0.04

local function blank_status(): any
    return {
        mult = 1.0, thr = 1.0, thr_eff = 0.0, slope = 1.0, guard = 1.0,
        eb = 0.0, sliding = false, rising = false, kick = false, lock = false,
    }
end

function T.reset()
    T.applied = nil
    T.base = 1.0
    T.slip_ema = -1.0
    T.thr_s = 0.0
    T.min_mult = 1.0
    T.t = 0.0
    T.slid = false
    T.glvl = 1
    T.gup_at = -99.0
    T.gstep_at = -99.0
    T.last_write = -99.0
    T.hb_base = nil
    T.hb_applied = nil
    T.hb_active = false
    T.hb_last = -99.0
    T.hb_f = 1.0
    T.poll = 0.0
    T.status = blank_status()
end

-- Engine power tiers were (re)applied: remembers the new base power.
function T.on_applied(power: number)
    T.base = power
    T.applied = power
end

-- Puts the base power back (leave vehicle / disable).
function T.restore(veh: any)
    if veh ~= nil and T.write ~= nil and T.applied ~= nil and math.abs(T.applied - T.base) > 0.0001 then
        if T.write(veh, T.base) then
            T.applied = T.base
        end
    end
    if T.applied == nil then
        T.applied = T.base
    end
    -- Put the full handbrake force back if downhill softening was active.
    if veh ~= nil and T.write_hb ~= nil and T.hb_base ~= nil and T.hb_applied ~= nil
        and math.abs(T.hb_applied - T.hb_base) > 0.001 then
        if T.write_hb(veh, T.hb_base) then
            T.hb_applied = T.hb_base
        end
    end
    T.hb_active = false
    T.hb_f = 1.0
end

function T.features(ctx: any): any
    local run = ctx.run
    local throttle = run.throttle or 0.0
    local slip = run.cur_slip or 0.0
    local grade = run.grade or 0.0
    local speed = run.speed or 0.0
    local drifting = run.drifting == true
    local combo_active = (run.combo or 0.0) > 0.0 and (run.combo_hold or 0.0) > 0.0
        and (run.combo_hold or 0.0) < 1.0
    -- Sliding = scoring says so, or the car is rotating at road speed (catches
    -- the moment a slide starts). Hysteresis: enters at slip 7 deg / 10 m/s and
    -- only lets go below slip 5 deg / 8 m/s, so the assist and its log lines do
    -- not flap on and off around the threshold.
    local core = drifting or (run.slip_hold or 0.0) > 0.0 or combo_active
    local keep = T.slid == true
    local rotating = (speed >= 10.0 and slip >= 7.0) or (keep and speed >= 8.0 and slip >= 5.0)
    local sliding = speed >= 8.0 and (core or rotating)
    T.slid = sliding
    local ema = T.slip_ema
    if ema < 0.0 then
        ema = slip
    end
    local rising = slip > ema + 1.0
    T.slip_ema = ema + (slip - ema) * 0.35
    return {
        throttle = throttle,
        thr_eff = throttle,
        slip = slip,
        slip_ema = ema,
        slip_rising = rising,
        grade = grade,
        downhill = grade > 0.02,
        speed = speed,
        sliding = sliding,
        drifting = drifting,
        quality = run.quality or 0.0,
        handbrake = run.handbrake or 0.0,
        steer = run.steer or 0.0,
        rpm = ctx.rpm,
    }
end

-- Continuous nose-guard demand in [GUARD_FLOOR, 1] from the slip angle.
--   s = max(slip, smoothed slip) + 0.8 * (how far slip is above the smoothed
--   slip): a rising angle counts extra (acts before the target is crossed),
--   a falling angle keeps the smoothed value (no snap-back when the rise ends).
function T.guard_demand(feat: any, cfg: any): number
    local g = GUARD_K[cfg.nose_guard or 0] or 0.0
    if g <= 0.0 then
        return 1.0
    end
    local target = math.clamp(cfg.nose_target or 38.0, 15.0, 80.0)
    local ema = feat.slip_ema
    local s = math.max(feat.slip, ema)
    if feat.slip > ema then
        s += math.min(10.0, feat.slip - ema) * 0.8
    end
    if s <= target then
        return 1.0
    end
    return math.clamp(1.0 - g * (s - target) / target, GUARD_FLOOR, 1.0)
end

-- Quantised nose guard with hysteresis. Cuts (down a step) happen at once;
-- recovery needs the demand G_HYST above the boundary for G_HOLD seconds and
-- moves one step at a time. Returns the guard multiplier and the raw demand.
function T.guard_update(feat: any, cfg: any): (number, number)
    local G = T.guard_demand(feat, cfg)
    if not feat.sliding or (cfg.nose_guard or 0) <= 0 then
        T.glvl = 1
        T.gup_at = -99.0
        T.gstep_at = -99.0
        return 1.0, G
    end
    local lvl = T.glvl or 1
    while lvl < #G_STEPS and G < (G_STEPS[lvl] + G_STEPS[lvl + 1]) * 0.5 do
        lvl += 1
        T.gstep_at = T.t
        T.gup_at = -99.0
    end
    if lvl > 1 and G >= (G_STEPS[lvl - 1] + G_STEPS[lvl]) * 0.5 + G_HYST then
        if T.gup_at < 0.0 then
            T.gup_at = T.t
        elseif T.t - T.gup_at >= G_HOLD and T.t - T.gstep_at >= G_GAP then
            lvl -= 1
            T.gstep_at = T.t
            T.gup_at = -99.0
        end
    else
        T.gup_at = -99.0
    end
    T.glvl = lvl
    return G_STEPS[lvl], G
end

-- Default heuristic policy: returns { mult, thr, thr_eff, slope, guard, eb }.
-- feat.thr_eff is the shaped throttle (T.update) and feat.guard the stepped
-- nose guard (T.guard_update).
function T.decide(feat: any, cfg: any): any
    local assist = cfg.thr_assist or 0
    local raw = feat.throttle
    local thr_m, slope_m, guard_m = 1.0, 1.0, 1.0
    if raw < 0.03 then
        -- Lift: soften engine braking while sliding (Engine-brake softening), or
        -- hold the Drift Coast freewheel during the carry window.
        if feat.sliding then
            if T._coast_power ~= nil then
                return { mult = T._coast_power, thr = 1.0, thr_eff = 0.0, slope = 1.0, guard = 1.0, eb = T._coast_power }
            elseif (cfg.thr_ebrake or 0) ~= 0 then
                return { mult = EB_FLOOR, thr = 1.0, thr_eff = 0.0, slope = 1.0, guard = 1.0, eb = EB_FLOOR }
            end
        end
        return { mult = 1.0, thr = 1.0, thr_eff = 0.0, slope = 1.0, guard = 1.0, eb = 0.0 }
    end
    if assist > 0 then
        thr_m = math.clamp(feat.thr_eff or raw, 0.0, 1.0)
    end
    if assist >= 2 and feat.grade > 0.02 then
        local st = math.clamp(cfg.thr_slope or 0.8, 0.0, 1.0)
        slope_m = math.clamp(1.0 - st * math.min(1.0, feat.grade / 0.10), 0.45, 1.0)
    end
    if (cfg.nose_guard or 0) > 0 and feat.sliding then
        guard_m = math.clamp(feat.guard or 1.0, GUARD_FLOOR, 1.0)
    end
    return {
        mult = math.clamp(thr_m * slope_m * guard_m, MUL_MIN, MUL_MAX),
        thr = thr_m,
        thr_eff = thr_m,
        slope = slope_m,
        guard = guard_m,
        eb = 0.0,
    }
end

-- One control tick. ctx: veh, run (RUN), cfg (CFG), dt (seconds since the
-- previous tick, default 0.05).
function T.update(veh: any, ctx: any)
    local cfg = ctx.cfg
    local dt = ctx.dt or 0.05
    if dt <= 0.0 or dt > 0.25 then
        dt = 0.05
    end
    local base = T.base
    T.t += dt
    local feat = T.features(ctx)
    local raw = math.clamp(feat.throttle, 0.0, 1.0)
    -- Drift Coast: track the throttle-lift carry window for this car.
    T._coast_power = nil
    if T.coast ~= nil and type(cfg) == "table" then
        T.coast.note(cfg.cur_mkey, raw, feat.sliding == true, T.t)
        local cp: number? = T.coast.power_mult(cfg.cur_mkey)
        if cp ~= nil then
            T._coast_power = cp
        end
    end
    -- Progressive throttle shaping: analog curve + rise-rate limit so a pedal
    -- stomp builds instead of snapping. Lifting is always instant.
    local shaped = raw
    if (cfg.thr_assist or 0) > 0 then
        local expo = math.clamp(cfg.thr_curve or 1.6, 1.0, 3.0)
        local target = raw ^ expo
        local prev = T.thr_s or 0.0
        local up = prev + RISE_RATE * dt
        shaped = if target > up then up else target
    end
    T.thr_s = shaped
    feat.thr_eff = shaped
    local guard_m = T.guard_update(feat, cfg)
    feat.guard = guard_m
    T.last_features = feat
    local out = T.decide(feat, cfg)
    local mult = out.mult
    -- ML hook: an optional trained policy can post-adjust the multiplier here
    -- (returns a multiplier in 0.05..1.0); nil keeps the heuristic result.
    if T.post ~= nil then
        local okm, m2 = pcall(T.post, feat, out, cfg)
        if okm and type(m2) == "number" and m2 == m2 then
            mult = math.clamp(m2, MUL_MIN, 1.15)
        end
    end
    -- Clutch Kick / Shift Lock (drift/kick.luau): a brief torque surge on top
    -- of the trim (km > 1), plus HUD flags for the ASSIST line.
    local km = 1.0
    local kick_on, lock_on = false, false
    if T.tech ~= nil then
        local okm, k = pcall(T.tech.torque_mult)
        if okm and type(k) == "number" and k == k then
            km = math.clamp(k, 1.0, 2.5)
        end
        local okf, a, b = pcall(T.tech.flags)
        if okf then
            kick_on, lock_on = a == true, b == true
        end
    end
    -- Write budget: each write re-arms the game's handling-cheat block, so no
    -- write at base power, a 2.5% deadband and at most ~10 small steps/s; big
    -- swings (guard step, lift, re-apply) go through at once (one per tick).
    -- Clutch Kick overrides the throttle trim / nose-guard cut for its short
    -- window so the surge is always felt (base x km, up to x2.0 at the press).
    local kicking = km > 1.0
    local eff = math.clamp(base * mult * km, 0.1, 20.0)
    if kicking then
        eff = math.clamp(base * km, 0.1, 20.0)
    end
    local function do_write()
        if T.write ~= nil and veh ~= nil then
            T.perf_writes += 1
            if T.write(veh, eff) then
                T.applied = eff
                T.last_write = T.t
                if kicking then
                    vise.log(string.format("[driftify] CLUTCH KICK power=%.2f base=%.2f km=%.2f", eff, base, km))
                end
                -- Diagnostic: one line per power write so hitch logs can be
                -- matched against writes (Edit: also with Options > Debug logging).
                if T.log_writes ~= false or (type(cfg) == "table" and cfg.debug_log == true) then
                    vise.log(string.format("[driftify] THR WRITE t=%.2f power=%.3f thr=%.2f slip=%.0f g=%d",
                        T.t, eff, raw, feat.slip, T.glvl or 1))
                end
            end
        end
    end
    if T.applied == nil then
        if math.abs(eff - base) <= 0.008 then
            T.applied = base -- the car already carries its base power
        else
            do_write()
        end
    else
        local diff = math.abs(eff - T.applied)
        local span = T.t - T.last_write
        if diff > 0.008 and (diff >= base * BIG_WRITE_DIFF
            or (diff > base * 0.025 and span >= SMALL_WRITE_GAP)) then
            do_write()
        end
    end
    -- Downhill handbrake softening (part of "Progressive + slope"): while the
    -- handbrake is held on a descent, trim fHandBrakeForce so the rear wheels
    -- lock less and the car does not snap into a spin. Restored on release.
    local hb_st = math.clamp(cfg.thr_slope or 0.8, 0.0, 1.0)
    local want_hb = (cfg.thr_assist or 0) >= 2 and hb_st > 0.0 and feat.handbrake >= 0.2
        and feat.grade > HB_GRADE and feat.speed >= 6.0
    if want_hb then
        if T.hb_base == nil and T.read_hb ~= nil and veh ~= nil then
            local b = T.read_hb(veh)
            if type(b) == "number" and b == b and b > 0.0 then
                T.hb_base = b
            end
        end
        if T.hb_base ~= nil and T.write_hb ~= nil and veh ~= nil then
            local f = math.clamp(1.0 - HB_SOFT_K * hb_st * math.min(1.0, feat.grade / 0.10), HB_FLOOR, 1.0)
            local target = T.hb_base * f
            local cur = T.hb_applied or T.hb_base
            if (not T.hb_active)
                or (math.abs(target - cur) > math.max(T.hb_base * HB_DEADBAND, 0.02)
                    and T.t - T.hb_last >= HB_WRITE_GAP) then
                if T.write_hb(veh, target) then
                    T.hb_applied = target
                    T.hb_last = T.t
                    T.hb_f = f
                    if not T.hb_active then
                        T.hb_active = true
                        vise.log(string.format("[driftify] HB SOFT on grade=%.2f force=%.2f base=%.2f",
                            feat.grade, target, T.hb_base))
                    end
                end
            end
        end
    else
        if T.hb_base ~= nil and T.hb_applied ~= nil and math.abs(T.hb_applied - T.hb_base) > 0.001 then
            if T.write_hb ~= nil and veh ~= nil and T.write_hb(veh, T.hb_base) then
                T.hb_applied = T.hb_base
            end
        end
        if T.hb_active then
            T.hb_active = false
            T.hb_f = 1.0
            T.hb_last = T.t
            vise.log(string.format("[driftify] HB SOFT off force=%.2f", T.hb_base or 0.0))
        end
    end
    -- Slide start/end log only while some assist is actually enabled.
    local assist_on = (cfg.nose_guard or 0) > 0 or (cfg.thr_assist or 0) > 0 or (cfg.thr_ebrake or 0) ~= 0
    if assist_on then
        local was_sliding = T.status.sliding == true
        if feat.sliding then
            if not was_sliding then
                T.min_mult = mult
                vise.log(string.format("[driftify] DRIFT ASSIST start guard=%d target=%.0f thr=%.2f slip=%.0f grade=%.2f",
                    cfg.nose_guard or 0, cfg.nose_target or 38.0, raw, feat.slip, feat.grade))
            elseif mult < T.min_mult then
                T.min_mult = mult
            end
        elseif was_sliding then
            vise.log(string.format("[driftify] DRIFT ASSIST end min_mult=%.2f", T.min_mult))
        end
    end
    T.status = {
        mult = mult, thr = out.thr, thr_eff = shaped, slope = out.slope, guard = out.guard,
        eb = out.eb, hb = T.hb_f, sliding = feat.sliding, rising = feat.slip_rising,
        kick = kick_on, lock = lock_on,
    }
end

return T
