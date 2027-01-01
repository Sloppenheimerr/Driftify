--!strict
-- driftify_scoring.luau - drift quality, combo continuity, tricks and the
-- tunable scoring config. Loaded from driftify.luau via require("@/driftify_scoring").
-- It operates on the caller's state table (RUN) and returns per-sample events.

local SC: any = {}
SC.cfg = {
    -- Sampling + entry gates
    sample_dt = 0.05,
    min_speed = 6.0, min_slip = 15.0, max_slip = 155.0,
    sweet_slip = 32.0, soft_slip = 78.0, q_min = 0.08,
    enter_hold = 0.12, steer_grace = 0.30, intent_grace = 0.30,
    bank_hold = 1.4, crash_lock = 1.2, crash_health_drop = 8.0, crash_speed_drop = 3.0,
    feint_window = 0.7, feint_active = 0.9,
    -- Scoring
    mult_step = 15.0, mult_inc = 0.5, mult_max = 5.0, pts_per_m = 10.0, min_bank_m = 1.0,
    angle_full = 60.0, angle_bonus_max = 2.0,
    input_press = 0.04, steer_deadzone = 0.15,
    -- Tricks (bonus points; mult = additive trick multiplier, 0 = bonus only)
    tricks_enabled = true, trick_scale = 1.0,
    trick_full_speed = 25.0, trick_min_scale = 0.3,
    manji_base = 150.0, manji_cap = 5, manji_min = 3.0, manji_mult = 0.0, manji_slip = 12.0,
    manji_max_slip = 90.0,
    spins = {
        { deg = 180.0, label = "180", bonus = 150.0, mult = 0.0 },
        { deg = 360.0, label = "360", bonus = 500.0, mult = 0.0 },
        { deg = 540.0, label = "540", bonus = 900.0, mult = 0.0 },
        { deg = 720.0, label = "720", bonus = 1400.0, mult = 0.0 },
    },
    -- spin_min_speed gates starting a spin and counting sweep samples; below it
    -- the episode pauses (grace clock frozen) for up to spin_pause_max seconds.
    spin_min_speed = 4.0, spin_grace = 1.6, spin_reverse_deg = 6.0, spin_pause_max = 2.0,
    -- Degrees short of the nominal angle that still pays the trick: a real
    -- 360 typically sweeps ~340-350 deg, so 20 means 360 pays at 340, 180 at 160.
    spin_tol = 20.0,
    -- Transitions: chaining two different trick families inside one combo pays a
    -- bonus (e.g. 180 spin -> reverse drift, reverse drift -> 360).
    transition_bonus = 200.0, transition_window = 2.5,
    donut_bonus = 200.0, donut_mult = 0.0, donut_max_speed = 14.0,
    donut_min_slip = 25.0, donut_yaw_rate = 35.0, donut_hold = 0.5, donut_grace = 0.45,
    -- Fail conditions: a crash always fails the combo; a spinout fails it when
    -- the car rotated past spinout_slip and did not recover (slow/stopped below
    -- spinout_speed, or stopped rotating while still deep) for spinout_hold s.
    spinout_slip = 90.0, spinout_clear = 60.0, spinout_speed = 3.0,
    spinout_hold = 0.3, spinout_yaw = 35.0,
    -- Reverse drifting: sliding while travelling backwards in reverse gear is
    -- scored on the slide angle relative to the direction of travel.
    -- Reverse mode engages only after the reverse condition holds this long
    -- (a momentary gear-0 / backwards sample at a spin apex must not cancel a spin).
    -- Reverse drifts are slow, so they get their own (lower) scoring speed gate.
    reverse_drift = true, reverse_mult = 1.0, rev_hold = 0.3, reverse_min_speed = 3.0,
}
local cfg = SC.cfg
-- Pristine scalar defaults, captured at load. Used by the leaderboard scoring
-- lock (force the standard config) so EVERY tunable (not just the preset subset)
-- is standardized while sharing. Tables (spins) are shared by reference and
-- never modified at runtime.
SC.defaults = {}
for k, v in pairs(cfg) do
    if type(v) ~= "table" then
        SC.defaults[k] = v
    end
end
local SPIN_MANJI_LOCK = 140.0 -- |spin sweep| (deg) above which a flip is a spin, not a manji
local S: any = nil
local now = 0.0
local INPUT = { normal_ok = nil :: boolean?, logged = false }
local drift_hit_native: boolean? = nil

local DRIFT_CTRL_THROTTLE = { vise.joaat("INPUT_VEH_ACCELERATE") }
local DRIFT_CTRL_HANDBRAKE = { vise.joaat("INPUT_VEH_HANDBRAKE") }
local DRIFT_CTRL_BRAKE = { 0x6E1F639B, 0xD1887B3F } -- INPUT_VEH_BRAKE + INPUT_VEH_CAR_BRAKE
local DRIFT_CTRL_LEFT = { vise.joaat("INPUT_VEH_MOVE_LEFT") }
local DRIFT_CTRL_RIGHT = { vise.joaat("INPUT_VEH_MOVE_RIGHT") }
local DRIFT_CTRL_STEER = { vise.joaat("INPUT_VEH_MOVE_LR") } -- analog stick fallback

function SC.attach(state: any)
    S = state
end

-- Ends the current spin episode and logs why (only when it accumulated a real
-- sweep, so ordinary drifts stay quiet).
local function spin_end(reason: string)
    local acc = math.abs(S.spin_acc or 0.0)
    if S.spin_on and acc >= 20.0 then
        vise.log(string.format("[driftify] SPIN RESET reason=%s acc=%.0f", reason, acc))
    end
    S.spin_on = false
    S.spin_acc = 0.0
    S.spin_idx = 0
    S.spin_dir = 0
    S.spin_pause = 0.0
    S.spin_rev = 0.0
    S.spin_mark = 0
end

function SC.mult_of(dist: number): number
    local steps = math.floor(math.max(0.0, dist) / cfg.mult_step)
    return math.min(1.0 + steps * cfg.mult_inc, cfg.mult_max)
end

local function angle_mult_of(slip: number): number
    local t = math.clamp((slip - cfg.min_slip) / (cfg.angle_full - cfg.min_slip), 0.0, 1.0)
    return 1.0 + t * (cfg.angle_bonus_max - 1.0)
end

-- Continuous slide quality (0..1): one smoothed number drives both the scoring
-- rate and combo continuity, instead of a yes/no gate on every sample.
local function slip_quality(s: number): number
    if s < cfg.min_slip or s > cfg.max_slip then
        return 0.0
    end
    if s < cfg.sweet_slip then
        return 0.3 + 0.7 * (s - cfg.min_slip) / (cfg.sweet_slip - cfg.min_slip)
    elseif s <= cfg.soft_slip then
        return 1.0
    elseif s <= 90.0 then
        return 1.0 - 0.3 * (s - cfg.soft_slip) / (90.0 - cfg.soft_slip)
    end
    return 0.7 - 0.55 * (s - 90.0) / (cfg.max_slip - 90.0)
end

local function speed_quality(v: number, minv: number?): number
    local m = minv or cfg.min_speed
    if m <= 0.0 then
        m = cfg.min_speed
    end
    if v < m then
        return 0.0
    end
    return math.clamp(0.35 + 0.65 * (v - m) / m, 0.0, 1.0)
end

-- Analog-aware input: controller triggers via PAD::GET_CONTROL_NORMAL (with
-- IS_CONTROL_PRESSED fallback + stub safety net); steering via the VISE pad
-- axis with keyboard and digital steer controls as fallback.
local function input_digital(hashes: { number }): boolean
    for i = 1, #hashes do
        local ok, v = pcall(vise.native.call, "PAD::IS_CONTROL_PRESSED", "i32,u32->b", 0, hashes[i])
        if ok and v == true then
            return true
        end
    end
    return false
end

local function input_normal(hashes: { number }): number?
    if INPUT.normal_ok == false then
        return nil
    end
    local best = 0.0
    for i = 1, #hashes do
        local ok, v = pcall(vise.native.call, "PAD::GET_CONTROL_NORMAL", "i32,u32->f32", 0, hashes[i])
        if ok and type(v) == "number" and v == v then
            INPUT.normal_ok = true
            if v > best then
                best = v
            end
        else
            INPUT.normal_ok = false
            return nil
        end
    end
    return math.clamp(best, 0.0, 1.0)
end

local function input_amount(hashes: { number }): number
    local pressed = input_digital(hashes)
    local a = input_normal(hashes)
    if a == nil then
        return if pressed then 1.0 else 0.0
    end
    if pressed and a < 0.01 then
        INPUT.normal_ok = false
        return 1.0
    end
    return a
end

local function input_key_down(keys: { string }): boolean
    local inp = (vise :: any).input
    if type(inp) ~= "table" or type(inp.is_down) ~= "function" then
        return false
    end
    for _, k in ipairs(keys) do
        local ok, d = pcall(inp.is_down, k)
        if ok and d == true then
            return true
        end
    end
    return false
end

local INPUT_KEYS_L = { "A", "LEFT" }
local INPUT_KEYS_R = { "D", "RIGHT" }

local function input_steer_axis(): number
    local axis = 0.0
    local inp = (vise :: any).input
    if type(inp) == "table" and type(inp.pad_axis) == "function" then
        local ok, lx = pcall(inp.pad_axis, "LX")
        if ok and type(lx) == "number" and lx == lx then
            axis = math.clamp(lx, -1.0, 1.0)
        end
    end
    local left = input_key_down(INPUT_KEYS_L) or input_digital(DRIFT_CTRL_LEFT)
    local right = input_key_down(INPUT_KEYS_R) or input_digital(DRIFT_CTRL_RIGHT)
    if left and not right then
        if axis > -0.5 then axis = -1.0 end
    elseif right and not left then
        if axis < 0.5 then axis = 1.0 end
    end
    return axis
end

local function input_frame(): { thr: number, brk: number, hbk: number, steer: number, sdir: number, stick: boolean }
    local thr = input_amount(DRIFT_CTRL_THROTTLE)
    local brk = input_amount(DRIFT_CTRL_BRAKE)
    local hbk = input_amount(DRIFT_CTRL_HANDBRAKE)
    local steer = input_steer_axis()
    local dz = cfg.steer_deadzone
    local sdir = if steer <= -dz then -1 elseif steer >= dz then 1 else 0
    local stick = sdir ~= 0 or input_digital(DRIFT_CTRL_STEER)
    if not INPUT.logged then
        INPUT.logged = true
        vise.log(string.format("[driftify] INPUT analog=%s thr=%.2f brk=%.2f hbk=%.2f steer=%.2f sdir=%d",
            tostring(INPUT.normal_ok), thr, brk, hbk, steer, sdir))
    end
    return { thr = thr, brk = brk, hbk = hbk, steer = steer, sdir = sdir, stick = stick }
end

function SC.reset_tricks()
    S.trick_mult = 1.0
    S.trick_until = 0.0
    S.manji = 0
    S.slide_sign = 0
    S.slide_dist = 0.0
    S.slide_peak = 0.0
    S.spin_on = false
    S.spin_at = -99.0
    S.spin_acc = 0.0
    S.spin_idx = 0
    S.spin_dir = 0
    S.spin_pause = 0.0
    S.spin_rev = 0.0
    S.spin_rate = 0.0
    S.spin_mark = 0
    S.donut_t = 0.0
    S.donut_yaw = 0.0
    S.donut_rev = 0
    S.donut_idle = 0.0
    S.trans_fam = nil
    S.trans_at = -99.0
end

function SC.trick(kind: string, bonus: number, mult_add: number)
    if not cfg.tricks_enabled then
        return
    end
    -- Speed-scaled trick bonus (anti-exploit): a slow / parking-lot trick pays
    -- at most min_scale, a trick at trick_full_speed or above pays full.
    local sf = 1.0
    local spd = S.sample_speed or -1.0
    if spd >= 0.0 and cfg.trick_full_speed > cfg.min_speed then
        local t = (spd - cfg.min_speed) / (cfg.trick_full_speed - cfg.min_speed)
        sf = math.clamp(math.min(cfg.trick_min_scale, 1.0) + (1.0 - math.min(cfg.trick_min_scale, 1.0)) * math.clamp(t, 0.0, 1.0), 0.0, 1.0)
    end
    local b = math.floor(math.max(0.0, bonus) * cfg.trick_scale * sf + 0.5)
    if b <= 0 and mult_add <= 0.0 then
        return
    end
    S.combo += b
    if mult_add > 0.0 then
        S.trick_mult = math.min(2.5, S.trick_mult + mult_add)
    end
    S.trick_label = string.format("%s +%d", kind, b)
    S.trick_until = now + 1.8
    vise.log(string.format("[driftify] TRICK %s +%d combo=+%d", kind, b, math.floor(S.combo)))
end

-- Transitions: two different trick families chained inside one combo within
-- transition_window pay a small bonus (e.g. SPIN 180 -> REVERSE drift,
-- REVERSE -> SPIN, SPIN -> MANJI).
local function note_family(fam: string)
    local prev = S.trans_fam
    local prev_at = tonumber(S.trans_at) or -99.0
    S.trans_fam = fam
    S.trans_at = now
    if prev ~= nil and prev ~= fam and (now - prev_at) <= (cfg.transition_window or 2.5) then
        SC.trick(string.format("TRANSITION %s>%s", prev, fam), tonumber(cfg.transition_bonus) or 0.0, 0.0)
    end
end

function SC.clear_combo()
    S.combo = 0
    S.combo_dist = 0.0
    S.combo_time = 0.0
    S.combo_mult = 1.0
    S.combo_hold = 0.0
    S.cur_slip = 0.0
    S.peak_slip = 0.0
    S.angle_sum = 0.0
    S.angle_dist = 0.0
    S.angle_mult = 1.0
    S.drifting = false
    S.slip_hold = 0.0
    S.quality = 0.0
    S.gap_reason = ""
    S.gap_from = 0.0
    S.gap_logged = false
    S.heading = nil
    S.ssl = nil
    S.yaw_rate = 0.0
    S.slip_rate = 0.0
    S.spun_flag = false
    S.spinout_t = 0.0
    S.rev_mode = false
    S.rev_since = nil
    S.raw_slip = 0.0
    SC.reset_tricks()
end

-- Fail: the live combo is lost (never banks) and scoring locks briefly.
-- reason = "crash" (hard impact) or "spinout" (rotated out and did not recover).
-- Returns true when there was a combo to lose.
function SC.fail_combo(reason: string, detail: string?, clock: number): boolean
    local had = S.combo > 0.0 or S.combo_dist > 0.0 or S.drifting
    local pts = math.floor(S.combo or 0.0)
    local dist = S.combo_dist or 0.0
    SC.clear_combo()
    S.feint_until = 0.0
    S.intent_at = -99.0
    S.crash_until = clock + cfg.crash_lock
    if had then
        vise.log(string.format("[driftify] DRIFT FAILED reason=%s %s lost=%d pts dist=%.1fm",
            reason, detail or "", pts, dist))
    end
    return had
end

-- Crash: only a hard impact fails the live combo; light scrapes are ignored so
-- a curb brush cannot wipe a good drift.
function SC.crash_cancel(detail: string?, clock: number): boolean
    return SC.fail_combo("crash", detail, clock)
end

function SC.reset()
    SC.clear_combo()
    S.sample = 0.0
    S.drifting = false
    S.slip_hold = 0.0
    S.crash_until = 0.0
    S.crash_vkey = nil
    S.last_body = nil
    S.last_engine = nil
    S.collision_clear = nil
    S.steer_dir = 0
    S.steer_at = -99.0
    S.feint_until = 0.0
    S.intent_at = -99.0
    S.quality = 0.0
    S.last_slip = -1.0
    S.last_speed = -1.0
    S.fast_drop_at = -99.0
    S.gap_reason = ""
    S.gap_from = 0.0
    S.gap_logged = false
    S.heading = nil
    S.ssl = nil
    S.yaw_rate = 0.0
    S.slip_rate = 0.0
    S.grade = 0.0
end

-- One 20 Hz scoring sample. Returns { bank = true } when the live combo has
-- settled long enough that the caller should bank it (bank_combo / UI), and
-- ev.fail = "crash" | "spinout" when the live combo just failed.
function SC.sample(veh: any, vk: string, clock: number, step: number): any
    now = clock
    local ev: any = { bank = false, fail = nil }
    local drifting = false
    local sampling = false
    local gap_reason = ""
    -- Crash guard: per car, prime health/collision baselines. Only a hard
    -- impact (larger health loss, or contact with a big speed loss) cancels
    -- the combo; light scrapes are ignored.
    if S.crash_vkey ~= vk then
        S.crash_vkey = vk
        S.crash_until = 0.0
        S.last_body = nil
        S.last_engine = nil
        S.collision_clear = nil
        S.last_speed = -1.0
        S.last_vx = nil
        S.last_vy = nil
        S.last_vz = nil
        S.last_slip = -1.0
        S.fast_drop_at = -99.0
        S.quality = 0.0
        S.steer_dir = 0
        S.steer_at = -99.0
        S.feint_until = 0.0
        S.intent_at = -99.0
        S.heading = nil
        S.ssl = nil
        S.yaw_rate = 0.0
        S.slip_rate = 0.0
        SC.reset_tricks()
    end
    local hard_hit = false
    local hit_detail = ""
    local collided = false
    if drift_hit_native ~= false then
        local ok_hit, hv = pcall(vise.native.call, "ENTITY::HAS_ENTITY_COLLIDED_WITH_ANYTHING", "h->b", veh)
        if ok_hit then
            drift_hit_native = true
            local now_hit = hv == true
            if S.collision_clear == nil then
                -- First sample for this car: prime the baseline, never fire on it.
                S.collision_clear = not now_hit
            elseif now_hit and S.collision_clear then
                -- Rising edge only: new contact. Held contact does not re-fire.
                collided = true
                S.collision_clear = false
            elseif not now_hit then
                S.collision_clear = true
            end
        else
            drift_hit_native = false
        end
    end
    local ok_bh, body_h = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_BODY_HEALTH", "h->f32", veh)
    if ok_bh and type(body_h) == "number" then
        if S.last_body ~= nil and S.last_body - body_h >= cfg.crash_health_drop then
            hard_hit = true
            hit_detail = string.format("body=%.1f", S.last_body - body_h)
        end
        S.last_body = body_h
    end
    local ok_eh, eng_h = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_ENGINE_HEALTH", "h->f32", veh)
    if ok_eh and type(eng_h) == "number" then
        if S.last_engine ~= nil and S.last_engine - eng_h >= cfg.crash_health_drop then
            hard_hit = true
            hit_detail = string.format("engine=%.1f", S.last_engine - eng_h)
        end
        S.last_engine = eng_h
    end
    local ok_v, vx, vy, vz = pcall(vise.native.call, "ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", veh, -1)
    local have_v = ok_v and type(vx) == "number" and type(vy) == "number"
    local vzz = if type(vz) == "number" then vz else 0.0
    local hspd = if have_v then math.sqrt(vx * vx + vy * vy) else -1.0
    if have_v then
        S.speed = hspd
        S.sample_speed = hspd
        local spd_drop = if S.last_speed >= 0.0 then S.last_speed - hspd else 0.0
        -- Vector velocity change since the previous sample. A wall hit changes
        -- the velocity vector even when the car takes no damage (god mode,
        -- Kerosene, etc.): the car bounces or is deflected, so the speed
        -- magnitude may stay similar while the vector changes a lot.
        local dv = 0.0
        if type(S.last_vx) == "number" and type(S.last_vy) == "number" then
            local dx = vx - S.last_vx
            local dy = vy - S.last_vy
            local dz = vzz - (tonumber(S.last_vz) or 0.0)
            dv = math.sqrt(dx * dx + dy * dy + dz * dz)
        end
        if spd_drop >= cfg.crash_speed_drop or dv >= cfg.crash_speed_drop then
            S.fast_drop_at = clock
        end
        -- Contact may be reported a sample after the velocity change, so a very
        -- recent big drop/deflection also counts as a hard impact.
        if collided and (spd_drop >= cfg.crash_speed_drop or dv >= cfg.crash_speed_drop
            or clock - S.fast_drop_at <= 0.2) then
            hard_hit = true
            hit_detail = string.format("impact=%.1f dv=%.1f", spd_drop, dv)
        end
        S.last_speed = hspd
        S.last_vx, S.last_vy, S.last_vz = vx, vy, vzz
    end
    if hard_hit then
        if SC.crash_cancel(hit_detail, clock) then
            ev.fail = "crash"
        end
    end
    -- Inputs are refreshed every sample (also below driving speed) so the
    -- tyre heat model sees throttle/brake/handbrake/steer in pit lane too.
    local inp = input_frame()
    S.throttle, S.brake, S.handbrake, S.steer = inp.thr, inp.brk, inp.hbk, inp.steer
    local feint = clock < S.feint_until
    -- Note: the geometry/slip/yaw tracking runs at any speed above ~standstill
    -- (scoring itself still requires min_speed via speed_quality). This lets the
    -- spin/spinout/donut logic see the true slip angle at low (parking-lot) speeds.
    if not hard_hit and have_v and clock >= S.crash_until and hspd >= 0.5 then
        -- Steering direction is sampled at speed so a quick opposite-lock
        -- flick (Scandinavian feint) is recognised before the slide starts.
        local sdir = inp.sdir
        if sdir ~= 0 then
            if S.steer_dir ~= 0 and sdir ~= S.steer_dir
                and clock - S.steer_at <= cfg.feint_window then
                S.feint_until = clock + cfg.feint_active
                feint = true
            end
            S.steer_dir = sdir
            S.steer_at = clock
        end
        local ok_f, fx, fy, fz = pcall(vise.native.call, "ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", veh)
        if ok_f and type(fx) == "number" and type(fy) == "number" then
            local flen = math.sqrt(fx * fx + fy * fy)
            if flen > 0.01 then
                -- Slope along the car's nose (forward-vector z): positive grade =
                -- pointing downhill. Used by the drift gear control.
                local fzz = if type(fz) == "number" then fz else 0.0
                local l3 = math.sqrt(fx * fx + fy * fy + fzz * fzz)
                S.grade = if l3 > 0.01 then math.clamp(-fzz / l3, -1.0, 1.0) else 0.0
                local dot = fx * vx + fy * vy
                local cross = fx * vy - fy * vx
                -- Signed slip (-180..180): abs is the slide angle; the signed
                -- sweep is what detects spins and slide-direction flips.
                local s_lip = math.atan2(cross, dot) * 57.2957795
                local slip = math.abs(s_lip)
                local heading = math.atan2(fy, fx)
                local d_yaw = 0.0
                if S.heading ~= nil then
                    local dh = heading - S.heading
                    if dh > math.pi then dh -= 2.0 * math.pi elseif dh < -math.pi then dh += 2.0 * math.pi end
                    d_yaw = dh * 57.2957795
                end
                S.heading = heading
                S.yaw_rate = if step > 0.0 then d_yaw / step else 0.0
                local slip_step = 0.0
                if S.ssl ~= nil then
                    local ds = s_lip - S.ssl
                    if ds > 180.0 then ds -= 360.0 elseif ds < -180.0 then ds += 360.0 end
                    slip_step = ds
                end
                S.ssl = s_lip
                -- Smoothed slip-sweep rate (deg/s): separates sustained rotation
                -- (a spin in progress) from per-sample slip wobble.
                local raw_sweep_rate = if step > 0.0 then slip_step / step else 0.0
                local prev_rate = tonumber(S.spin_rate) or 0.0
                S.spin_rate = prev_rate + (raw_sweep_rate - prev_rate) * math.min(1.0, step * 10.0)
                -- Reverse drift: travelling backwards (velocity opposite the
                -- nose) while in reverse gear. The slide angle is measured
                -- relative to the direction of travel (180 - slip): straight
                -- reversing gives 0, sideways reversing gives 90.
                -- A spin that is still sweeping in its rotation direction is NOT a
                -- reverse drift even if the gearbox reads reverse: the second half
                -- of a 360 is travelled backwards in gear 0 too. Only when the
                -- rotation stops does the reverse timer run.
                local backward = dot < 0.0
                local rev_raw = backward and S.gear == 0 and cfg.reverse_drift ~= false
                local spin_rotating = S.spin_on and S.spin_dir ~= 0
                    and math.abs(S.spin_acc or 0.0) >= 60.0
                    and S.spin_rate * S.spin_dir >= 25.0
                if rev_raw and not spin_rotating then
                    if S.rev_since == nil then
                        S.rev_since = clock
                    end
                else
                    S.rev_since = nil
                end
                -- Reverse mode engages only after the reverse condition has held
                -- for rev_hold s without spin rotation.
                local rev = rev_raw and S.rev_since ~= nil and (clock - S.rev_since) >= cfg.rev_hold
                local slide = if rev then 180.0 - slip else slip
                local was_rev = S.rev_mode == true
                S.rev_mode = rev
                if rev ~= was_rev then
                    if rev then
                        vise.log(string.format("[driftify] REVERSE on speed=%.1f slip=%.0f slide=%.0f acc=%.0f",
                            hspd, slip, slide, math.abs(S.spin_acc or 0.0)))
                    else
                        vise.log(string.format("[driftify] REVERSE off speed=%.1f slip=%.0f", hspd, slip))
                    end
                end
                S.raw_slip = slip
                -- Peak slip angle reached on the current slide side (manji
                -- anti-spin guard: a side that went deep past manji_max_slip was
                -- part of a spin, not a manji transition).
                if slide > (S.slide_peak or 0.0) then
                    S.slide_peak = slide
                end
                local throttle = inp.thr >= cfg.input_press
                local handbrake = inp.hbk >= cfg.input_press
                local braking = inp.brk >= cfg.input_press
                -- Reverse drifting: the brake/reverse button is the throttle and
                -- the accelerate button is the brake.
                local drive_in = if rev then braking else throttle
                local brake_in = if rev then throttle else braking
                local stick = inp.stick
                S.throttle = inp.thr
                S.handbrake = inp.hbk
                S.steer = inp.steer
                if stick then
                    S.steer_at = clock
                end
                if drive_in or handbrake then
                    S.intent_at = clock
                end
                local steering_now = sdir ~= 0 or stick
                local brake_only = brake_in and not drive_in and not handbrake and not feint
                local q_intent = 0.0
                if not brake_only then
                    if drive_in then
                        q_intent = 1.0
                    elseif handbrake then
                        q_intent = 0.85
                    elseif feint then
                        q_intent = 0.85
                    elseif clock - S.intent_at <= cfg.intent_grace then
                        q_intent = 0.6
                    end
                end
                local q_steer = 0.0
                if steering_now or feint then
                    q_steer = 1.0
                elseif clock - S.steer_at <= cfg.steer_grace then
                    q_steer = 0.7
                end
                local q_slip = slip_quality(slide)
                local q_speed = speed_quality(hspd, if rev then cfg.reverse_min_speed else cfg.min_speed)
                local q_rate = 1.0
                S.slip_rate = if S.last_slip >= 0.0 and step > 0.0 then (slide - S.last_slip) / step else 0.0
                if S.last_slip >= 0.0 then
                    local rate = (slide - S.last_slip) / step
                    if slide > 50.0 and rate > 60.0 then
                        -- Rotating out quickly at a big angle: still scores,
                        -- but the spin-ish part is worth less.
                        q_rate = math.clamp(1.0 - (rate - 60.0) / 240.0, 0.5, 1.0)
                    end
                end
                S.last_slip = slide
                local q_inst = q_slip * q_speed * q_intent * q_steer * q_rate
                S.quality += (q_inst - S.quality) * math.min(1.0, step * 12.0)
                if q_inst <= 0.0 and S.quality < 0.02 then
                    S.quality = 0.0
                end
                S.cur_slip = slide
                sampling = q_inst >= cfg.q_min
                if sampling then
                    S.slip_hold += step
                else
                    S.slip_hold = 0.0
                    if slide < cfg.min_slip then
                        gap_reason = "SLIP_LOW"
                    elseif slide > cfg.max_slip then
                        gap_reason = "REVERSING"
                    elseif q_speed <= 0.0 then
                        gap_reason = "LOW_SPEED"
                    elseif brake_only then
                        gap_reason = "BRAKE_ONLY"
                    elseif q_intent <= 0.0 then
                        gap_reason = "NO_INTENT"
                    elseif q_steer <= 0.0 then
                        gap_reason = "NO_STEER"
                    else
                        gap_reason = "SPIN_RATE"
                    end
                end
                if sampling and S.quality >= cfg.q_min
                    and (S.slip_hold >= cfg.enter_hold or S.combo_dist > 0.0) then
                    drifting = true
                    local dq = hspd * step * S.quality
                    local am = angle_mult_of(slide)
                    S.angle_mult = am
                    S.combo_time += step
                    S.combo_dist += dq
                    S.combo_mult = SC.mult_of(S.combo_dist)
                    local rev_mult = if rev then math.clamp(tonumber(cfg.reverse_mult) or 1.0, 0.0, 3.0) else 1.0
                    S.combo += dq * cfg.pts_per_m * S.combo_mult * am * S.trick_mult * rev_mult
                    S.angle_sum += slide * dq
                    S.angle_dist += dq
                    if slide > S.peak_slip then
                        S.peak_slip = slide
                    end
                end
                -- Reverse drift scoring: entering reverse mode (a 180 spin caught
                -- into a reverse slide, or a fresh reverse drift) counts as the
                -- REVERSE trick family for chained transitions.
                if rev and drifting then
                    note_family("REVERSE")
                end
                -- Spin episode: follows the signed slip sweep (how far the car turns
                -- relative to its travel direction), independent of the scoring gate.
                -- Deep angles and rolling backwards pause scoring but keep the episode
                -- alive, so 180 + rolling back + the next 180 adds up to a 360.
                -- A dip below spin_min_speed PAUSES the episode (grace clock frozen,
                -- sweep still counted if the car keeps rotating) instead of wiping it:
                -- a lot-speed 180/360 scrubs under the entry speed constantly.
                -- Reverse gear does NOT end the episode: the back half of a 360 is
                -- travelled backwards in gear 0 too. If the car settles into a
                -- reverse drift the sweep holds (settling subtracts from it) and
                -- resumes from there when the rotation continues, so
                -- 180 -> reverse drift -> 180 still adds up to a 360; and the
                -- reverse drift itself scores as its own transition.
                local was_off = not S.spin_on
                if hspd >= cfg.spin_min_speed
                    and (slip >= cfg.min_slip or drifting or sampling or math.abs(slip_step) >= 1.5) then
                    S.spin_on = true
                    S.spin_pause = 0.0
                    -- Only an actual slip sweep refreshes the episode clock: a car
                    -- holding a deep angle without rotating is a spinout, not a spin.
                    if was_off or math.abs(slip_step) >= 0.8 then
                        S.spin_at = clock
                    end
                end
                if S.spin_on then
                    local slow = hspd < cfg.spin_min_speed
                    if slow then
                        -- Freeze the grace clock and track how long the pause lasts.
                        S.spin_at = math.min(clock, S.spin_at + step)
                        S.spin_pause = (S.spin_pause or 0.0) + step
                    else
                        S.spin_pause = 0.0
                    end
                    -- Monotonicity guard: a spin rotates continuously one way.
                    -- Consecutive reverse sweep (no forward progress in between)
                    -- totalling spin_reverse_deg cancels the episode -- a manji
                    -- oscillation. Only at speed and not in reverse drift (settling
                    -- into a reverse slide legitimately un-turns the nose).
                    local spin_rev = tonumber(S.spin_rev) or 0.0
                    if (not slow) and (not rev) and S.spin_dir ~= 0 and slip_step * S.spin_dir < 0 then
                        spin_rev += math.abs(slip_step)
                    elseif S.spin_dir ~= 0 and slip_step * S.spin_dir > 0 then
                        spin_rev = 0.0
                    end
                    S.spin_rev = spin_rev
                    local reversed = (not slow) and (not rev) and S.spin_dir ~= 0
                        and spin_rev >= cfg.spin_reverse_deg
                    if S.spin_pause > cfg.spin_pause_max then
                        spin_end("low_speed")
                    elseif (not slow) and clock - S.spin_at > cfg.spin_grace then
                        spin_end("grace")
                    elseif reversed then
                        spin_end("reversal")
                    elseif slow and math.abs(slip_step) < 0.5 then
                        -- Paused at low speed with no rotation: hold the sweep.
                    else
                        local prev_acc = S.spin_acc or 0.0
                        S.spin_acc += slip_step
                        if prev_acc * S.spin_acc < 0.0 and (S.spin_idx > 0 or (S.spin_mark or 0) == 1) then
                            -- Sweep crossed zero the other way: rotation reversed
                            -- direction. Start a fresh sweep so the old progress
                            -- does not inflate or deflate the new spin.
                            S.spin_acc = slip_step
                            S.spin_idx = 0
                            S.spin_mark = 0
                            S.spin_rev = 0.0
                        end
                        if S.spin_acc > 0.0 then
                            S.spin_dir = 1
                        elseif S.spin_acc < 0.0 then
                            S.spin_dir = -1
                        end
                        -- Slip is holding steady (donut / steady drift, not a spin
                        -- sweep): bleed a small sweep back toward zero so slow
                        -- donut wobble cannot park it above the donut lock
                        -- threshold. Large sweeps (a real spin, including its
                        -- rolling-backwards hold) are never bled.
                        if math.abs(slip_step) < 0.8 and math.abs(S.spin_acc) < 60.0 then
                            S.spin_acc *= 0.9
                        end
                        if (S.spin_mark or 0) == 0 and math.abs(S.spin_acc) >= 45.0 then
                            S.spin_mark = 1
                            vise.log(string.format("[driftify] SPIN START acc=%.0f speed=%.1f slip=%.0f",
                                S.spin_acc, hspd, slip))
                        end
                        local spin_tol = math.max(0.0, tonumber(cfg.spin_tol) or 0.0)
                        while S.spin_idx < #cfg.spins
                            and math.abs(S.spin_acc) + spin_tol >= cfg.spins[S.spin_idx + 1].deg do
                            local sp = cfg.spins[S.spin_idx + 1]
                            S.spin_idx += 1
                            SC.trick("SPIN " .. sp.label, sp.bonus, sp.mult)
                            note_family("SPIN")
                        end
                    end
                end
                -- Manji / transition chain: slide-direction flip inside one combo.
                -- Locked out while a spin is in progress (slip sweeping past a half
                -- turn) so a 360 does not also pay out as a transition.
                if (not rev) and drifting and math.abs(S.spin_acc) < SPIN_MANJI_LOCK then
                    -- Direction hysteresis: only register a side once |s_lip| clearly
                    -- crosses the threshold, so jitter around 0 cannot flip the sign
                    -- and spam manjis during a transition.
                    local sgn = S.slide_sign
                    if s_lip >= cfg.manji_slip then
                        sgn = 1
                    elseif s_lip <= -cfg.manji_slip then
                        sgn = -1
                    end
                    if S.slide_sign ~= sgn and sgn ~= 0 then
                        if S.slide_sign ~= 0 and S.slide_dist >= cfg.manji_min
                            and (S.slide_peak or 0.0) <= cfg.manji_max_slip then
                            S.manji += 1
                            SC.trick("MANJI x" .. S.manji,
                                math.min(S.manji, cfg.manji_cap) * cfg.manji_base, cfg.manji_mult)
                            note_family("MANJI")
                        end
                        S.slide_sign = sgn
                        S.slide_dist = 0.0
                        S.slide_peak = math.abs(s_lip)
                    end
                    S.slide_dist += hspd * step * S.quality
                end
                -- Donut: steady low/medium-speed rotation (heading turning while slip
                -- holds), with a short grace so one bad sample does not wipe the count.
                local yaw_rate = d_yaw / step
                local donut_ok = (not rev) and hspd >= cfg.min_speed and hspd <= cfg.donut_max_speed
                    and slip >= cfg.donut_min_slip and math.abs(yaw_rate) >= cfg.donut_yaw_rate
                    and math.abs(S.spin_acc) < 50.0
                if donut_ok then
                    S.donut_t += step
                    S.donut_idle = 0.0
                    S.donut_yaw += math.abs(d_yaw)
                    if S.donut_t >= cfg.donut_hold then
                        while S.donut_yaw >= 360.0 do
                            S.donut_yaw -= 360.0
                            S.donut_rev += 1
                            SC.trick("DONUT x" .. S.donut_rev, cfg.donut_bonus, cfg.donut_mult)
                            note_family("DONUT")
                        end
                    end
                elseif S.donut_t > 0.0 then
                    S.donut_idle += step
                    if S.donut_idle > cfg.donut_grace then
                        S.donut_t = 0.0
                        S.donut_yaw = 0.0
                        S.donut_rev = 0
                        S.donut_idle = 0.0
                    end
                end
                -- Spinout tracking: set when the car rotates past spinout_slip
                -- (spun), cleared only after recovering to a normal slide angle.
                if rev then
                    S.spun_flag = false
                elseif slip > cfg.spinout_slip then
                    S.spun_flag = true
                elseif slip < cfg.spinout_clear then
                    S.spun_flag = false
                end
            end
        end
    else
        -- Not sliding (below speed, crash lock, missed velocity): let the
        -- smoothed quality decay so the HUD does not stick.
        S.quality *= math.max(0.0, 1.0 - step * 8.0)
        if S.quality < 0.02 then S.quality = 0.0 end
        S.last_slip = -1.0
        S.heading = nil
        S.ssl = nil
        S.yaw_rate = 0.0
        S.slip_rate = 0.0
        S.grade = 0.0
        if hspd >= 0.0 and hspd < cfg.min_speed then
            gap_reason = "LOW_SPEED"
        end
        -- Below ~0.5 m/s the sampler stops running; still let a paused spin
        -- episode expire so a spun-out car that came to rest can fail.
        if S.spin_on and hspd >= 0.0 and hspd < cfg.spin_min_speed then
            S.spin_pause = (S.spin_pause or 0.0) + step
            if S.spin_pause > cfg.spin_pause_max then
                spin_end("low_speed")
            end
        end
    end
    -- Spinout fail: the car rotated past spinout_slip and did not recover —
    -- still deep while slow (below spinout_speed) AND no longer rotating — held
    -- for spinout_hold seconds. A car that keeps rotating at low speed is still
    -- spinning (rolling-back hold) and never fails; reverse drifts never fail
    -- here; and an active spin episode (signed sweep well past half-way) is
    -- never a spinout since a 360 must pass through deep slip while rotating.
    local pre_combo = S.combo > 0.0 or S.combo_dist > 0.0
    -- An active spin episode only shields the driver while the car is still
    -- rotating (e.g. the low-speed roll-back between the halves of a 360) or
    -- still fast; at low speed with rotation stopped the fail applies at once
    -- instead of waiting for the spin pause to expire.
    local yaw_low = math.abs(S.yaw_rate or 0.0) < cfg.spinout_yaw
    local in_spin = S.spin_on and math.abs(S.spin_acc or 0.0) >= 45.0
        and ((not yaw_low) or hspd >= cfg.spin_min_speed)
    if pre_combo and have_v and not S.rev_mode and S.spun_flag and not in_spin then
        local stalled = S.raw_slip > cfg.spinout_slip and hspd < cfg.spinout_speed and yaw_low
        if stalled then
            S.spinout_t += step
            if S.spinout_t >= cfg.spinout_hold then
                if SC.fail_combo("spinout", string.format("slip=%.0f speed=%.1f", S.raw_slip, hspd), clock) then
                    ev.fail = "spinout"
                end
                S.spun_flag = false
                S.spinout_t = 0.0
            end
        else
            S.spinout_t = 0.0
        end
    else
        S.spinout_t = 0.0
    end
    S.drifting = drifting
    local has_combo = S.combo > 0.0 or S.combo_dist > 0.0
    if drifting then
        if S.gap_logged then
            vise.log(string.format("[driftify] DRIFT RESUME gap=%.2fs reason=%s combo=+%d",
                clock - S.gap_from, S.gap_reason, math.floor(S.combo)))
            S.gap_logged = false
        end
        S.gap_reason = ""
        S.combo_hold = 0.0
    elseif has_combo then
        -- An in-progress spin (not in reverse drift, which banks normally once
        -- the driver settles) keeps the combo alive while the car is still mid-
        -- rotation / rolling back between halves.
        if sampling or ((not S.rev_mode) and S.spin_on and math.abs(S.spin_acc) >= 90.0) then
            -- A new slide is forming, or a spin is mid-rotation (e.g. rolling
            -- backwards at ~180 deg before the second half): the car is not
            -- settled, so the bank timer restarts instead of splitting the
            -- combo / resetting the spin sweep.
            S.combo_hold = 0.0
        else
            if S.combo_hold <= 0.0 then
                S.gap_from = clock
                S.gap_logged = false
                if gap_reason ~= "" then
                    S.gap_reason = gap_reason
                end
            end
            S.combo_hold += step
            if not S.gap_logged and S.combo_hold >= 0.3 then
                S.gap_logged = true
                vise.log(string.format("[driftify] DRIFT GAP reason=%s gap=%.2fs combo=+%d dist=%.1fm",
                    S.gap_reason, S.combo_hold, math.floor(S.combo), S.combo_dist))
            end
            if S.combo_hold >= cfg.bank_hold then
                S.combo_hold = 0.0
                ev.bank = true
            end
        end
    end
    return ev
end

return SC
