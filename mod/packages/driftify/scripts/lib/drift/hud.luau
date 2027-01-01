--!strict
-- drift/hud.luau - pure builders for the drift HUD card and the trick popup.
-- Loaded from driftify.luau with require("@/drift/hud"). No native calls.
--
-- Full drift card state: slip angle vs nose target (state 0 = in target,
-- 1 = near limit, 2 = over target), nose-vs-travel (signed slip ssl), yaw
-- rate and assist status line. Sensor values are bucketed so the overlay card
-- only redraws when something visible actually changed.

local H: any = {}

-- Assist status line for the full drift card ("" when every assist is off).
function H.assist_text(cfg: any, st: any): string
    local s = st or {}
    local parts: { string } = {}
    if (cfg.thr_assist or 0) > 0 then
        parts[#parts + 1] = string.format("Thr %d%%", math.floor((s.thr_eff or 0.0) * 100.0 + 0.5))
    end
    if (cfg.nose_guard or 0) > 0 then
        parts[#parts + 1] = string.format("Guard %d%%", math.floor((s.guard or 1.0) * 100.0 + 0.5))
    end
    if (s.eb or 0.0) > 0.0 then
        parts[#parts + 1] = "E-brake"
    end
    if (s.hb or 1.0) < 0.99 then
        parts[#parts + 1] = string.format("HB %d%%", math.floor((s.hb or 1.0) * 100.0 + 0.5))
    end
    if s.kick then
        parts[#parts + 1] = "KICK"
    end
    if s.lock then
        parts[#parts + 1] = "SHIFT LOCK"
    end
    if #parts == 0 then
        return ""
    end
    return "ASSIST  " .. table.concat(parts, "  |  ")
end

-- Trick popup (top-centre, below the compass): visible while RUN.trick_until
-- is in the future. Returns true when the popup text/visibility changed.
function H.apply_trick(hud: any, run: any, clock: number): boolean
    local label = run.trick_label
    local tk = if label ~= nil and label ~= "" and clock < (run.trick_until or 0.0) then label else ""
    if tk == hud.trick_value then
        return false
    end
    hud.trick_value = tk
    hud.trick_visible = tk ~= ""
    return true
end

-- Live drift card texts + full-card sensors for one refresh. Returns true
-- when any displayed field changed (the caller sets HUD.dirty).
function H.apply_live(hud: any, cfg: any, sc: any, run: any, clock: number, thr_status: any): boolean
    local m = run.combo_mult
    local next_line: string
    if m >= sc.mult_max then
        next_line = string.format("Max dist multiplier x%.1f", sc.mult_max)
    else
        local next_at = (math.floor(run.combo_dist / sc.mult_step) + 1) * sc.mult_step
        next_line = string.format("Next dist x%.1f at %.0f m", math.min(m + sc.mult_inc, sc.mult_max), next_at)
    end
    local trick_now = run.trick_label ~= nil and run.trick_label ~= "" and clock < (run.trick_until or 0.0)
    local value = string.format("+%d PTS", math.floor(run.combo))
    local full = cfg.hud_full == true
    local l1: string, l2: string, l3: string
    if full then
        -- Full drift HUD: details beside the nose/travel diagram; the trick
        -- name lives in the top-centre popup instead.
        l1 = string.format("x%.1f  |  %.0f m  |  %.1f s", m, run.combo_dist, run.combo_time)
        l2 = next_line
        l3 = ""
    else
        -- Compact card: a live KICK / SHIFT LOCK flash takes the third line
        -- (otherwise the trick name or the next multiplier target).
        local flash = ""
        if thr_status ~= nil then
            if thr_status.kick and thr_status.lock then
                flash = "KICK + SHIFT LOCK"
            elseif thr_status.kick then
                flash = "KICK"
            elseif thr_status.lock then
                flash = "SHIFT LOCK"
            end
        end
        l3 = if flash ~= "" then flash elseif trick_now then "TRICK " .. tostring(run.trick_label) else next_line
        l1 = string.format("Slip %.0f deg  |  Angle x%.2f", run.cur_slip, run.angle_mult)
        l2 = string.format("%.0f m slid  |  %.1f s  |  Dist x%.1f", run.combo_dist, run.combo_time, m)
    end
    local target = cfg.nose_target or 38.0
    local slip = run.cur_slip or 0.0
    local rising = (run.slip_rate or 0.0) > 12.0
    local st = 0
    if slip > target then
        st = if rising then 2 else 1
    elseif slip >= target * 0.85 then
        st = 1
    end
    local yaw = run.yaw_rate or 0.0
    local ssl = run.ssl or 0.0
    local slip_i = math.floor(slip + 0.5)
    local ssl_i = math.floor(ssl / 2.0 + 0.5) * 2
    local yaw_i = if math.abs(yaw) < 8.0 then 0.0
        elseif yaw > 0.0 then math.floor(yaw / 15.0 + 0.5) * 15.0
        else -math.floor(-yaw / 15.0 + 0.5) * 15.0
    local assist = if full then H.assist_text(cfg, thr_status) else ""
    local changed = hud.drift_visible ~= true or hud.drift_title ~= "DRIFT COMBO" or hud.drift_value ~= value
        or hud.drift_l1 ~= l1 or hud.drift_l2 ~= l2 or hud.drift_l3 ~= l3
        or hud.drift_full ~= full or hud.drift_assist ~= assist
        or (full and (hud.drift_state ~= st or hud.drift_rising ~= rising
            or hud.drift_slip_i ~= slip_i or hud.drift_ssl_i ~= ssl_i or hud.drift_yaw_i ~= yaw_i))
    if not changed then
        return false
    end
    hud.drift_visible = true
    hud.drift_title, hud.drift_value = "DRIFT COMBO", value
    hud.drift_l1, hud.drift_l2, hud.drift_l3 = l1, l2, l3
    hud.drift_full = full
    if full then
        hud.drift_slip, hud.drift_target, hud.drift_state = slip, target, st
        hud.drift_rising, hud.drift_ssl, hud.drift_yaw = rising, ssl, yaw
        hud.drift_assist = assist
        hud.drift_slip_i, hud.drift_ssl_i, hud.drift_yaw_i = slip_i, ssl_i, yaw_i
    else
        hud.drift_slip = -1.0
        hud.drift_assist = ""
    end
    return true
end

-- Emits the "driftify:hud" view-model (drift meter, speedometer, notice,
-- trick popup, tyre temps) when the visible state changed. busy = menu open
-- (hides every card). Returns true when a visible payload was emitted.
function H.sync(hud: any, cfg: any, busy: boolean): boolean
    local drift_vis = (not busy) and hud.drift_visible and cfg.drift_meter
    local speed_vis = (not busy) and hud.speed_shown and cfg.speedo
    local notice_vis = (not busy) and hud.notice_visible
    local trick_vis = (not busy) and hud.trick_visible and hud.trick_value ~= ""
    local tyres_vis = (not busy) and hud.tyres_visible == true
    -- The leaderboard panel is part of the menu experience (Club tab only), so
    -- it stays visible while the menu is open; LB clears lb_visible on other tabs.
    local lb_vis = hud.lb_visible == true
    local ev = (vise :: any).events
    if type(ev) ~= "table" or type(ev.emit) ~= "function" then
        return false
    end
    if not drift_vis and not speed_vis and not notice_vis and not trick_vis and not tyres_vis and not lb_vis then
        if hud.sync_hidden then
            return false
        end
        hud.sync_hidden = true
        hud.sync_busy = busy
        hud.dirty = false
        pcall(ev.emit, "driftify:hud", {
            drift = { visible = false },
            speed = { visible = false },
            notice = { visible = false },
            trick = { visible = false },
            tyres = { visible = false },
            leaderboard = { visible = false },
        })
        return false
    end
    if not hud.dirty and hud.sync_busy == busy and not hud.sync_hidden then
        return false
    end
    hud.dirty = false
    hud.sync_hidden = false
    hud.sync_busy = busy
    local payload: any = {}
    if drift_vis then
        payload.drift = {
            visible = true,
            title = hud.drift_title,
            value = hud.drift_value,
            lines = { hud.drift_l1, hud.drift_l2, hud.drift_l3 },
            full = hud.drift_full,
            slip = hud.drift_slip,
            target = hud.drift_target,
            state = hud.drift_state,
            rising = hud.drift_rising,
            ssl = hud.drift_ssl,
            yaw = hud.drift_yaw,
            assist = hud.drift_assist,
        }
    else
        payload.drift = { visible = false }
    end
    if trick_vis then
        payload.trick = { visible = true, title = "TRICK", value = hud.trick_value }
    else
        payload.trick = { visible = false }
    end
    if speed_vis then
        payload.speed = {
            visible = true,
            title = "SPEED",
            value = hud.speed_val,
            lines = { hud.speed_l1, hud.speed_l2 },
        }
    else
        payload.speed = { visible = false }
    end
    if notice_vis then
        payload.notice = {
            visible = true,
            title = hud.notice_title,
            value = hud.notice_value,
            lines = { hud.notice_l1, hud.notice_l2 },
            tone = hud.notice_tone,
            progress = hud.notice_progress,
        }
    else
        payload.notice = { visible = false }
    end
    if tyres_vis then
        payload.tyres = {
            visible = true,
            title = "TYRES",
            value = hud.tyres_state or "",
            wheels = { hud.tyre_fl or 0.0, hud.tyre_fr or 0.0, hud.tyre_rl or 0.0, hud.tyre_rr or 0.0 },
        }
    else
        payload.tyres = { visible = false }
    end
    if lb_vis then
        payload.leaderboard = {
            visible = true,
            board = hud.lb_board or "",
            you = hud.lb_you or "",
            status = hud.lb_status or "",
            message = hud.lb_message or "",
            rows = hud.lb_rows or {},
        }
    else
        payload.leaderboard = { visible = false }
    end
    pcall(ev.emit, "driftify:hud", payload)
    return true
end

return H
