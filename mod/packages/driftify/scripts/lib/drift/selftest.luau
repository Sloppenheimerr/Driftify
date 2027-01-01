--!strict
-- drift/selftest.luau - Options > Diagnostics > Run self-test.
-- Side-effect-free checks of the plugin bridge, handling read/write, suspension,
-- drivetrain, gearbox, game natives, storage, modules, Mod Shop, leaderboard RPC
-- and scoring logic. Kept in its own module so driftify.luau stays under VISE's
-- 262,144-byte per-file script limit.
local M: any = { hide_at = 0.0 }

function M.run(ctx: any): (number, number, number)
    local CFG = ctx.CFG
    local APPLIED_FIELDS = ctx.APPLIED_FIELDS
    local SC = ctx.SC
    local Throttle = ctx.Throttle
    local Heat = ctx.Heat
    local Kick = ctx.Kick
    local Coast = ctx.Coast
    local Teleport = ctx.Teleport
    local Gearbox = ctx.Gearbox
    local LB = ctx.LB
    local Profile = ctx.Profile
    local Drive = ctx.Drive
    local Susp = ctx.Susp
    local Steer = ctx.Steer
    local Hud = ctx.Hud
    local UI = ctx.UI
    local HUD = ctx.HUD
    local vise = ctx.vise
    local clock = ctx.clock
    local get_current_vehicle = ctx.get_current_vehicle
    local handle_hex = ctx.handle_hex
    local core_call = ctx.core_call
    local get_handling = ctx.get_handling
    local set_handling = ctx.set_handling
    local set_status = ctx.set_status
    local passed, failed, skipped = 0, 0, 0
    local lines: { string } = {}
    local dm = CFG.diag_menu

    local function st_num(v: any): boolean
        return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
    end

    local function row(key: string, name: string, ok: boolean?, detail: string)
        -- ok = true PASS, false FAIL, nil SKIP (needed a vehicle)
        local status = "SKIP"
        if ok == true then
            status = "PASS"
            passed += 1
        elseif ok == false then
            status = "FAIL"
            failed += 1
        else
            skipped += 1
        end
        if dm ~= nil then
            local r = dm:get(key)
            if r ~= nil then
                r.text = status
                r.desc = detail
            end
        end
        lines[#lines + 1] = status .. " " .. name .. ": " .. detail
    end

    local veh = get_current_vehicle()
    local h = if veh ~= nil then handle_hex(veh) else nil
    local in_car = veh ~= nil and h ~= nil

    -- Core plugin (ping)
    local core = core_call("ping", {})
    local core_ok = core ~= nil and core.ok == 1
    local core_ver = if core_ok and core.v ~= nil then tostring(core.v) else ""
    if core_ok then
        row("diag_core", "Core plugin", true, "Driftify Core v" .. core_ver .. " answered ping")
    else
        row("diag_core", "Core plugin", false, "no answer from driftify-core.asi (missing, not loaded or ABI mismatch)")
    end

    -- Handling read: every field Driftify writes must resolve on this car
    if not core_ok then
        row("diag_read", "Handling read", false, "core plugin offline")
    elseif not in_car then
        row("diag_read", "Handling read", nil, "not in a vehicle - get in a car and run again")
    else
        local have, missing = 0, {}
        local vals = CFG.get_handling_many(veh, APPLIED_FIELDS)
        if vals ~= nil then
            for _, f in ipairs(APPLIED_FIELDS) do
                if st_num(vals[f]) then
                    have += 1
                else
                    missing[#missing + 1] = f
                end
            end
        else
            for _, f in ipairs(APPLIED_FIELDS) do
                if st_num(get_handling(veh, f)) then
                    have += 1
                else
                    missing[#missing + 1] = f
                end
            end
        end
        local detail = string.format("read %d/%d handling fields", have, #APPLIED_FIELDS)
        if #missing > 0 then
            detail = detail .. " (missing: " .. table.concat(missing, ", ") .. ")"
        end
        row("diag_read", "Handling read", have == #APPLIED_FIELDS, detail)
    end

    -- Handling write: same-value write through set and set_many, then read back
    if not core_ok then
        row("diag_write", "Handling write", false, "core plugin offline")
    elseif not in_car then
        row("diag_write", "Handling write", nil, "not in a vehicle")
    else
        local bf = get_handling(veh, "fBrakeForce")
        if not st_num(bf) then
            row("diag_write", "Handling write", false, "fBrakeForce could not be read")
        else
            local tol = math.abs(bf) * 1e-3 + 1e-4
            local ok_set = set_handling(veh, "fBrakeForce", bf)
            local after = get_handling(veh, "fBrakeForce")
            local ok_one = ok_set and st_num(after) and math.abs(after - bf) <= tol
            local many = CFG.set_handling_many(veh, { "fBrakeForce" }, { fBrakeForce = bf })
            local ok_many = many ~= nil and st_num(many.fBrakeForce) and math.abs(many.fBrakeForce - bf) <= tol
            local detail = string.format("fBrakeForce %.3f write/read-back: set %s, set_many %s",
                bf, if ok_one then "ok" else "FAILED", if ok_many then "ok" else "FAILED")
            row("diag_write", "Handling write", ok_one and ok_many, detail)
        end
    end

    -- Suspension: the four per-axle fields must read back
    if not core_ok then
        row("diag_susp", "Suspension", false, "core plugin offline")
    elseif not in_car then
        row("diag_susp", "Suspension", nil, "not in a vehicle")
    else
        local sf = { "fSuspensionCompDamp", "fSuspensionReboundDamp", "fSuspensionRaise", "fAntiRollBarForce" }
        local sv = CFG.get_handling_many(veh, sf)
        local n = 0
        if sv ~= nil then
            for _, f in ipairs(sf) do
                if st_num(sv[f]) then
                    n += 1
                end
            end
        end
        local detail = string.format("%d/%d suspension fields readable", n, #sf)
        if sv ~= nil and st_num(sv.fSuspensionCompDamp) then
            detail = detail .. string.format(" (damp %.2f, rebound %.2f, raise %.3f, anti-roll %.2f)",
                sv.fSuspensionCompDamp, tonumber(sv.fSuspensionReboundDamp) or -1.0,
                tonumber(sv.fSuspensionRaise) or 0.0, tonumber(sv.fAntiRollBarForce) or -1.0)
        end
        row("diag_susp", "Suspension", n == #sf, detail)
    end

    -- Drivetrain layout RPC (re-applies the car's current mode: no change)
    if not core_ok then
        row("diag_drive", "Drivetrain", false, "core plugin offline")
    elseif not in_car then
        row("diag_drive", "Drivetrain", nil, "not in a vehicle")
    else
        local bias = if CFG.cur_mkey ~= nil then CFG.drive_layouts[CFG.cur_mkey] else nil
        local mode = if bias ~= nil then CFG.drive_layout_mode(bias) else 0
        local res = core_call("drive_layout", { h = h, m = mode })
        local ok_res = res ~= nil and res.ok == 1
        local ok_drive = ok_res and (mode == 0 or (res.m == mode and res.a == 1))
        local detail = "no answer"
        if ok_res then
            detail = string.format("mode %d -> echo %s applied=%s wheels driven=%s/%s",
                mode, tostring(res.m), tostring(res.a), tostring(res.d), tostring(res.n))
        end
        row("diag_drive", "Drivetrain", ok_drive, detail)
    end

    -- Gearbox telemetry (gear + gear count)
    if not core_ok then
        row("diag_gear", "Gearbox", false, "core plugin offline")
    elseif not in_car then
        row("diag_gear", "Gearbox", nil, "not in a vehicle")
    else
        local gres = core_call("gear", { h = h })
        local g_ok = gres ~= nil and gres.ok == 1 and st_num(gres.g) and st_num(gres.c) and gres.c > 0
        local detail = "no answer"
        if gres ~= nil and gres.ok == 1 then
            detail = string.format("gear %s of %s", tostring(gres.g), tostring(gres.c))
        end
        row("diag_gear", "Gearbox", g_ok, detail)
    end

    -- Kerosene state RPC (informational; must answer)
    local kres = core_call("kero", {})
    local k_ok = kres ~= nil and kres.ok == 1
    local k_detail = "no answer"
    if k_ok then
        k_detail = string.format("installed=%s active=%s", tostring(kres.p == 1), tostring(kres.e == 1))
    end
    row("diag_kero", "Kerosene", k_ok, k_detail)

    -- Game natives used by scoring and input
    local pad_ok = false
    local okp, pv = pcall(vise.native.call, "PAD::GET_CONTROL_NORMAL", "i32,u32->f32", 0, vise.joaat("INPUT_VEH_ACCELERATE"))
    pad_ok = okp and st_num(pv)
    local ent_ok, ent_detail = true, "no vehicle"
    if veh ~= nil then
        local okv, vx, vy, vz = pcall(vise.native.call, "ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", veh, -1)
        local okf, fx, fy = pcall(vise.native.call, "ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", veh)
        ent_ok = okv and st_num(vx) and st_num(vy) and st_num(vz) and okf and st_num(fx) and st_num(fy)
        ent_detail = if ent_ok then "entity velocity/forward ok" else "entity velocity/forward FAILED"
    end
    row("diag_native", "Game natives", pad_ok and ent_ok,
        "PAD " .. (if pad_ok then "ok" else "FAILED") .. ", " .. ent_detail)

    -- Storage round-trip
    local st_ok = false
    local ok_st, st_val = pcall(function()
        vise.storage.set("driftify_selftest_v1", { ok = 1, t = clock })
        return vise.storage.get("driftify_selftest_v1")
    end)
    st_ok = ok_st and type(st_val) == "table" and st_val.ok == 1
    row("diag_storage", "Storage", st_ok, if st_ok then "vise.storage write/read round-trip ok" else "vise.storage round-trip FAILED")

    -- Modules loaded with their key functions
    local mods = {
        { "scoring", SC, "sample" }, { "throttle", Throttle, "update" }, { "heat", Heat, "step" },
        { "kick", Kick, "update" }, { "coast", Coast, "sync" }, { "teleport", Teleport, "tick" },
        { "gearbox", Gearbox, "update" }, { "leaderboard", LB, "tick" }, { "profile", Profile, "build" },
        { "drive", Drive, "apply" }, { "susp", Susp, "plan" }, { "steer", Steer, "apply" },
        { "hud", Hud, "sync" }, { "d2d_ui", UI, "tick" },
    }
    local miss_mod: { string } = {}
    for _, m in ipairs(mods) do
        if not (type(m[2]) == "table" and type(m[2][m[3]]) == "function") then
            miss_mod[#miss_mod + 1] = m[1]
        end
    end
    row("diag_modules", "Modules", #miss_mod == 0,
        if #miss_mod == 0 then string.format("%d modules loaded", #mods) else "missing: " .. table.concat(miss_mod, ", "))

    -- In-game Mod Shop parts
    local ms = (vise :: any).modshop
    if type(ms) == "table" and type(ms.is_available) == "function" and type(ms.list_registered) == "function" then
        local ok_av, av = pcall(ms.is_available)
        local ok_ls, lst = pcall(ms.list_registered)
        local n_reg, n_inst = 0, 0
        local avail = ok_av and av == true
        if ok_ls and type(lst) == "table" then
            for _, p in ipairs(lst) do
                if type(p) == "table" and type(p.id) == "string" and string.find(p.id, "driftify", 1, true) ~= nil then
                    n_reg += 1
                    if p.installed == true then
                        n_inst += 1
                    end
                end
            end
        end
        row("diag_modshop", "Mod Shop", avail and n_inst >= 42,
            string.format("available=%s, Driftify parts installed %d/%d (registration only; the in-game Mod Shop page is a known issue)", tostring(avail), n_inst, n_reg))
    else
        row("diag_modshop", "Mod Shop", false, "modshop API not available")
    end

    -- Leaderboard client + plugin lb RPC
    local lb_ok = type(LB) == "table" and type(LB.tick) == "function" and type(LB.scoring_locked) == "function"
    local lres = core_call("lb_id", {})
    local id_ok = lres ~= nil and lres.ok == 1 and type(lres.pid) == "string" and #lres.pid > 2
    local lb_detail = "lb_id RPC did not answer"
    if not lb_ok then
        lb_detail = "leaderboard client incomplete"
    elseif id_ok then
        lb_detail = "client loaded, lb_id RPC ok (live status: Club tab)"
    end
    row("diag_lb", "Leaderboard", lb_ok and id_ok, lb_detail)

    -- Scoring module: standard config + multiplier math
    local sc_ok = type(SC) == "table" and type(SC.cfg) == "table" and type(SC.defaults) == "table"
        and type(SC.sample) == "function" and type(SC.trick) == "function" and type(SC.fail_combo) == "function"
        and type(SC.mult_of) == "function" and type(SC.reset_tricks) == "function"
    if sc_ok then
        local n_def = 0
        for _ in pairs(SC.defaults) do
            n_def += 1
        end
        local math_ok = math.abs(SC.mult_of(0.0) - 1.0) < 1e-6
            and math.abs(SC.mult_of(45.0) - 2.5) < 1e-6 and math.abs(SC.mult_of(500.0) - 5.0) < 1e-6
            and st_num(SC.cfg.spin_tol) and st_num(SC.cfg.transition_bonus) and st_num(SC.cfg.crash_speed_drop)
        local detail = string.format("%d standard tunables, mult_of %s, spin_tol=%s, transition=%s, crash delta=%s",
            n_def, if math_ok then "ok" else "FAILED", tostring(SC.cfg.spin_tol), tostring(SC.cfg.transition_bonus), tostring(SC.cfg.crash_speed_drop))
        row("diag_score", "Scoring", math_ok and n_def >= 20, detail)
    else
        row("diag_score", "Scoring", false, "scoring module incomplete")
    end

    local total = passed + failed
    local summary = string.format("%d/%d passed", passed, total)
    if skipped > 0 then
        summary = summary .. string.format(" (%d skipped)", skipped)
    end
    if dm ~= nil then
        local r_last = dm:get("diag_last")
        if r_last ~= nil then
            r_last.text = summary
            r_last.desc = if failed == 0 then "All checks passed." else string.format("%d check(s) failed - select a FAIL row to read its detail.", failed)
        end
        local r_run = dm:get("diag_run")
        if r_run ~= nil then
            r_run.badge = (if failed == 0 then "OK " else "FAIL ") .. passed .. "/" .. total
        end
    end
    for _, ln in ipairs(lines) do
        vise.log("[driftify] SELFTEST " .. ln)
    end
    vise.log(string.format("[driftify] SELFTEST %s failed=%d skipped=%d", summary, failed, skipped))
    set_status("Self-test: " .. summary)
    -- Top-centre notice card (visible after the menu is closed) for 10 s.
    if not HUD.boot.active then
        HUD.notice_visible = true
        HUD.notice_title = "SELF-TEST"
        HUD.notice_value = summary
        if failed == 0 then
            HUD.notice_l1 = "All checks passed"
        else
            HUD.notice_l1 = string.format("%d check(s) failed - see Options > Diagnostics", failed)
        end
        HUD.notice_l2 = string.format("Core %s  |  %d checks", if core_ok then "v" .. core_ver else "offline", total + skipped)
        HUD.notice_tone = if failed == 0 then "ok" else "warn"
        HUD.notice_progress = -1.0
        HUD.dirty = true
        M.hide_at = clock + 10.0
    end
    return passed, failed, skipped
end

return M
