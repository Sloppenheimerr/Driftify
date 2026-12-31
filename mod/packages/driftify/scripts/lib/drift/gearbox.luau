--!strict
-- drift/gearbox.luau - Drift gear control for Driftify Auto (mode 1).
-- Loaded from driftify.luau with require("@/drift/gearbox").
--
-- While a slide is live the gear is held; Smart picks a power-band gear just
-- before / at entry and allows only safe mid-drift shifts (opening up / waking
-- torque when shallow). Downhill (RUN.grade > 0) carries a taller gear, blocks
-- entry/mid downshifts and makes upshifts easier. No shifts during transitions,
-- counter-steer swings, handbrake pulls, slow turns or normal low-speed driving.
--
-- ML-ready: G.features(ctx) builds the decision feature table (kept on
-- G.last_features) and G.update() calls G.decide(feat, ctx). A future learned
-- policy can replace G.decide or be blended inside it without touching main.

local G: any = { last_features = nil }

local S = {
    hold_active = false,
    hold_sign = 0,
    hold_sign_at = 0.0,
    hold_steer_dir = 0,
    hold_steer_at = 0.0,
    hold_slip_ema = -1.0,
    hold_steer_prev = 0.0,
    hold_rpm_at = 0.0,
}

function G.reset()
    S.hold_active = false
    S.hold_sign = 0
    S.hold_sign_at = 0.0
    S.hold_steer_dir = 0
    S.hold_steer_at = 0.0
    S.hold_slip_ema = -1.0
    S.hold_steer_prev = 0.0
    S.hold_rpm_at = 0.0
end

-- Steps the target gear (up to 3 gears) until the predicted RPM is inside the
-- power band [band_lo, band_hi]. A game gearbox is much snappier in a low gear
-- and bogs in a high one, so entry picks the gear that lands in the band
-- instead of always shifting just one gear.
local function band_gear(predict: any, veh: any, w0: number, r0: number, top: number,
                         band_lo: number, band_hi: number): number
    local w = w0
    local r = r0
    if r < band_lo then
        for _ = 1, 3 do
            if w <= 1 then
                break
            end
            local pr = predict(veh, w, w - 1, r)
            if pr == nil or pr > band_hi then
                break
            end
            w -= 1
            r = pr
            if r >= band_lo then
                break
            end
        end
    elseif r > band_hi then
        for _ = 1, 3 do
            if w >= top then
                break
            end
            local pr = predict(veh, w, w + 1, r)
            if pr == nil or pr < band_lo then
                break
            end
            w += 1
            r = pr
            if r <= band_hi then
                break
            end
        end
    end
    return w
end

-- Sensor frame from the 20 Hz scoring state (RUN): pure, no side effects other
-- than advancing the smoothing timestamps.
function G.features(ctx: any): any
    local run = ctx.run
    local clock = ctx.clock
    local slip = run.cur_slip or 0.0
    local ssl = run.ssl
    local sign = 0
    if type(ssl) == "number" and math.abs(ssl) > 3.0 then
        sign = if ssl > 0.0 then 1 else -1
    end
    if sign ~= 0 and sign ~= S.hold_sign then
        if S.hold_sign ~= 0 then
            S.hold_sign_at = clock
        end
        S.hold_sign = sign
    end
    local sdir_now = run.steer_dir or 0
    if sdir_now ~= S.hold_steer_dir then
        if S.hold_steer_dir ~= 0 and sdir_now ~= 0 then
            S.hold_steer_at = clock
        end
        S.hold_steer_dir = sdir_now
    end
    local steer_now = run.steer or 0.0
    local steer_busy = math.abs(steer_now - S.hold_steer_prev) > 0.45
    S.hold_steer_prev = steer_now
    local handbrake_on = (run.handbrake or 0.0) >= 0.2
    local drift_active = run.drifting or (run.slip_hold or 0.0) > 0.0
        or ((run.combo or 0.0) > 0.0 and (run.combo_hold or 0.0) > 0.0 and (run.combo_hold or 0.0) < 1.0)
    local slip_ema = S.hold_slip_ema
    if slip_ema < 0.0 then
        slip_ema = slip
    end
    local slip_rising = slip > slip_ema + 1.5
    local slip_falling = slip < slip_ema - 0.8
    S.hold_slip_ema = slip_ema + (slip - slip_ema) * 0.35
    local feint = clock < (run.feint_until or 0.0)
    return {
        clock = clock,
        slip = slip,
        slip_ema = slip_ema,
        slip_rising = slip_rising,
        slip_falling = slip_falling,
        sign = sign,
        steer_dir = sdir_now,
        steer = steer_now,
        steer_busy = steer_busy,
        handbrake = run.handbrake or 0.0,
        handbrake_on = handbrake_on,
        throttle = run.throttle or 0.0,
        grade = run.grade or 0.0,
        downhill = (run.grade or 0.0) >= 0.035,
        feint = feint,
        drift_active = drift_active,
        quality = run.quality or 0.0,
        speed = ctx.speed,
        rpm = ctx.rpm,
        gear = ctx.want,
        cur_gear = ctx.cur,
        top = ctx.top,
        cooldown_ok = clock - (ctx.last_shift or 0.0) >= ctx.cooldown,
        rpm_plateau = ctx.plateau == true,
    }
end

-- Heuristic policy (the default G.decide). Returns want, reason.
function G.decide(feat: any, ctx: any): (number, string)
    local cfg = ctx.cfg
    local gc = cfg.drift_gear_ctrl or 0
    local want = ctx.want
    local rpm = ctx.rpm
    local top = ctx.top
    local speed = ctx.speed
    local clock = ctx.clock
    local reason = ""
    local downhill = feat.downhill
    local slip = feat.slip
    local slip_rising = feat.slip_rising
    local slip_falling = feat.slip_falling
    local transition = feat.feint
        or clock - S.hold_sign_at <= 0.4
        or clock - S.hold_steer_at <= 0.25
        or feat.steer_busy
    local drift_hold = feat.drift_active and gc >= 1 and speed >= 8.0
    local peak = if (ctx.rpm_peak or 0.0) > 4200.0 then ctx.rpm_peak else ctx.limit_rpm
    local band_lo = peak * 0.45
    local band_hi = peak * 0.80
    if downhill then
        -- On a descent gravity keeps speed and revs climbing: carry a taller
        -- gear (prefer lower RPM in the band) with a bit more headroom.
        band_lo = band_lo * 0.80
        band_hi = band_hi * 0.96
    end
    local predict = ctx.predict
    local veh = ctx.veh

    -- Smart, before entry: only at road speed (>= 14 m/s / ~50 km/h) with a real
    -- initiation cue (handbrake, feint, or slip rising past 12 deg with
    -- throttle). Slow turns and normal driving never shift gears here.
    local pre_cue = feat.handbrake_on or feat.feint
        or (slip >= 12.0 and slip_rising and feat.throttle >= 0.35)
    if gc == 2 and not drift_hold and rpm > 0 and speed >= 14.0
        and slip >= 8.0 and slip_rising and pre_cue and not transition
        and feat.cooldown_ok then
        local w2 = band_gear(predict, veh, want, rpm, top, band_lo, band_hi)
        -- Downhill: never drop a gear at entry unless the revs would bog.
        if w2 ~= want and not (downhill and w2 < want and rpm >= band_lo * 0.5) then
            reason = if w2 < want then "drift-pre-down" else "drift-pre-up"
            want = w2
        end
    end

    if drift_hold then
        local entry = not S.hold_active
        S.hold_active = true
        if entry then
            S.hold_rpm_at = 0.0
        end
        if gc == 2 and rpm > 0 and reason == "" then
            if entry and feat.cooldown_ok then
                -- Entry (the slide started too fast for pre-entry). One gear
                -- only, never while the angle is already deep/spinning, and a
                -- downshift only at road speed on flat/uphill ground.
                if slip <= 45.0 then
                    if rpm > band_hi and want < top then
                        want += 1
                        reason = "drift-entry-up"
                    elseif want > 1 and rpm < band_lo and slip <= 22.0 and speed >= 12.0
                        and (not downhill or rpm < band_lo * 0.5) then
                        local pr = predict(veh, want, want - 1, rpm)
                        if pr == nil or pr <= band_hi * 0.90 then
                            want -= 1
                            reason = "drift-entry-down"
                        end
                    end
                end
            elseif not entry and clock - (ctx.last_shift or 0.0) >= 0.6 then
                if rpm >= cfg.drift_up_rpm then
                    if S.hold_rpm_at == 0.0 then
                        S.hold_rpm_at = clock
                    end
                else
                    S.hold_rpm_at = 0.0
                end
                local steady_rpm = S.hold_rpm_at > 0.0
                    and clock - S.hold_rpm_at >= (if downhill then 0.15 else 0.3)
                -- Upshift only when the corner opens up: angle shallow or
                -- falling, not rising, high throttle, no handbrake, and not
                -- during a counter-steer swing / transition. Downhill gravity
                -- does the work, so the bar is lower (and never a downshift:
                -- gravity already keeps the revs up).
                local angle_cap = cfg.drift_angle_cap + (if downhill then 6.0 else 0.0)
                local opening = (not slip_rising) and slip <= angle_cap
                    and (slip <= 22.0 or slip_falling or downhill)
                    and not transition and not feat.handbrake_on
                local thr_need = if downhill then 0.25 else 0.6
                if want < top and speed >= 10.0 and (steady_rpm or feat.rpm_plateau)
                    and opening and feat.throttle >= thr_need then
                    want += 1
                    reason = if downhill then "drift-up-downhill" else "drift-up"
                elseif (not downhill) and want > 1 and rpm <= cfg.drift_down_rpm and slip <= 20.0
                    and not slip_rising and not transition and feat.throttle <= 0.45 then
                    -- Downshift only off-throttle at a shallow angle: wakes
                    -- torque without the wheel-speed spike of a power downshift.
                    local pr = predict(veh, want, want - 1, rpm)
                    if pr == nil or pr <= cfg.drift_up_rpm then
                        want -= 1
                        reason = "drift-down"
                    end
                end
            end
        end
        if entry then
            local kind = if gc == 2 then "smart" else "hold"
            vise.log(string.format("[driftify] DRIFT GEAR %s hold gear=%d rpm=%.0f slip=%.0f grade=%.2f%s",
                kind, want, rpm, slip, feat.grade,
                if reason ~= "" then " (" .. reason .. ")" else ""))
        end
    else
        S.hold_active = false
        S.hold_rpm_at = 0.0
        -- Normal Driftify Auto shifting outside a drift.
        if reason == "" and rpm > 0 and feat.cooldown_ok then
            local up_rpm = ctx.up_rpm
            local down_rpm = ctx.down_rpm
            if want < top and (rpm >= up_rpm or feat.rpm_plateau) then
                want += 1
            elseif want > 1 and rpm <= down_rpm then
                local pr = predict(veh, want, want - 1, rpm)
                if pr == nil or pr <= up_rpm * 0.97 then
                    want -= 1
                end
            end
        end
    end

    -- Anti-stall: nearly stopped in a higher gear -> drop one gear at a time.
    if want > 1 and speed < 2.5 and rpm > 0 and rpm < 1500 and feat.cooldown_ok then
        want = math.max(1, want - 1)
    end
    return want, reason
end

-- Main entry. ctx fields: veh, clock, rpm, speed, cur, top, want, cooldown,
-- plateau, rpm_peak, limit_rpm, last_shift, cfg, run, predict(veh, from, to, rpm).
function G.update(ctx: any): (number, string)
    local feat = G.features(ctx)
    G.last_features = feat
    local want, reason = G.decide(feat, ctx)
    if want ~= ctx.want then
        return want, reason
    end
    return ctx.want, reason
end

return G
