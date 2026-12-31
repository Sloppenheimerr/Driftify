--!strict
-- drift/profile.luau - builds the absolute handling profile for one specific
-- car from its own stock capture, tiers and per-car options. Pure data: the
-- caller passes ctx = { stock, cfg, upgrades, slide, grip_sets, sliders,
-- upgrades_data, susp } (live table references owned by the entry script).
local P: any = {}

local function stock_num(stock: { [string]: number }?, field: string, fallback: number): number
    if stock ~= nil then
        local v = stock[field]
        if type(v) == "number" and v == v then
            return v
        end
    end
    return fallback
end

P.build = function(ctx: any, car_key: string?, model_hex: string?, tiers: { [string]: number }, no_options: boolean?): { [string]: any }
    local STOCK = ctx.stock
    local CFG = ctx.cfg
    local UPGRADES = ctx.upgrades
    local SLIDE = ctx.slide
    local GRIP_SETS = ctx.grip_sets
    local Sliders = ctx.sliders
    local Upgrades = ctx.upgrades_data
    local Susp = ctx.susp
    local stock = if car_key ~= nil then STOCK[car_key] else nil
    if stock == nil and model_hex ~= nil then
        stock = STOCK[model_hex]
    end
    local s_max_vel = stock_num(stock, "fInitialDriveMaxFlatVel", 150.0)
    local s_bias = stock_num(stock, "fDriveBiasFront", 0.5)
    local s_traction = stock_num(stock, "fLowSpeedTractionLossMult", 1.0)
    local s_final_drive = stock_num(stock, "fFinalDriveRatio", 3.5)
    local s_brake = stock_num(stock, "fBrakeForce", 1.0)
    local s_handbrake = stock_num(stock, "fHandBrakeForce", 0.7)
    local s_deform = stock_num(stock, "fDeformationScale", 1.0)
    local s_traction_bias = stock_num(stock, "fTractionBias", 0.5)
    local s_grip: { [string]: number } = {}
    for _, name in ipairs(GRIP_SETS.all) do
        s_grip[name] = stock_num(stock, name, GRIP_SETS.defaults[name] or 0.30)
    end

    local p: { [string]: any } = {
        drift_item = false,
        reduce_grip = false,
        power_mult = 1.0,
        top_speed_pct = 0.0,
        max_vel_mult = 1.0,
        bias_mult = 1.0,
        traction_loss_mult = 1.0,
        final_drive_mult = 1.0,
        brake_mult = 1.0,
        handbrake_mult = 1.0,
        deform_mult = 1.0,
        grip_mult = 1.0,
        rear_grip_mult = 1.0,
        front_grip_mult = 1.0,
        steer_mult = 1.0,
        susp_mult = 1.0,
        brake_bias_mult = 1.0,
        low_speed_traction = s_traction,
    }

    for _, u in ipairs(UPGRADES) do
        local lvl = math.min(tiers[u.id] or 0, #u.stages)
        local d = SLIDE.by_id[u.id]
        local ov = if not no_options and d ~= nil then SLIDE.override_of(car_key, u.id) else nil
        if d ~= nil and d.id == "drift_kit" and ov ~= nil then
            lvl = math.clamp(math.floor(ov + 0.5), 0, #u.stages)
        end
        if d ~= nil and ov ~= nil and d.id ~= "drift_kit" then
            if d.id == "engine_power" then
                p.power_mult = p.power_mult * ov
            elseif d.id == "low_traction" then
                p.traction_loss_mult = p.traction_loss_mult * ov
            elseif d.id == "high_traction" then
                p.grip_mult = p.grip_mult * ov
            elseif d.id == "rear_grip" then
                -- Signed bias -3..+3 -> stock x multiplier (Upgrades.rear_grip_mult).
                p.rear_grip_mult = p.rear_grip_mult * (Upgrades.rear_grip_mult[math.floor(ov + 0.5)] or 1.0)
            elseif d.id == "front_tyre_grip" then
                p.front_grip_mult = p.front_grip_mult * ov
            elseif d.id == "steering_lock" then
                p.steer_mult = p.steer_mult * ov
            elseif d.id == "drift_suspension" then
                p.susp_mult = p.susp_mult * ov
            elseif d.id == "brake_bias" then
                p.brake_bias_mult = p.brake_bias_mult * ov
            elseif d.id == "final_drive" then
                p.final_drive_mult = p.final_drive_mult * ov
                p.max_vel_mult = p.max_vel_mult * ov
            elseif d.id == "top_speed" then
                p.top_speed_pct = ov
                p.max_vel_mult = p.max_vel_mult * (1.0 + ov * 0.012)
            elseif d.id == "brake_force" then
                p.brake_mult = p.brake_mult * ov
            elseif d.id == "handbrake_force" then
                p.handbrake_mult = p.handbrake_mult * ov
            elseif d.id == "chassis" then
                p.deform_mult = p.deform_mult * ov
            end
        elseif lvl > 0 then
            for k, v in pairs(u.stages[lvl]) do
                if k == "power_mult" or k == "max_vel_mult" or k == "bias_mult"
                    or k == "traction_loss_mult" or k == "final_drive_mult"
                    or k == "brake_mult" or k == "handbrake_mult" or k == "deform_mult"
                    or k == "grip_mult" or k == "rear_grip_mult" or k == "front_grip_mult"
                    or k == "steer_mult" or k == "susp_mult" or k == "brake_bias_mult" then
                    p[k] = p[k] * v
                else
                    p[k] = v
                end
            end
        end
    end

    local traction_bias = s_traction_bias
    if not no_options and CFG.front_grip_unlocked and car_key ~= nil then
        local fb = CFG.front_grips[car_key]
        if type(fb) == "number" and fb == fb then
            traction_bias = math.clamp(fb, GRIP_SETS.front_min, GRIP_SETS.front_max)
        end
    end

    local drive_bias = s_bias * p.bias_mult
    if not no_options and CFG.drivetrain_unlocked and car_key ~= nil then
        local dl = CFG.drive_layouts[car_key]
        if type(dl) == "number" and dl == dl then
            drive_bias = dl
        end
    end
    if type(p.drive_bias) == "number" then
        drive_bias = p.drive_bias
    end
    drive_bias = math.clamp(drive_bias, 0.0, 1.0)
    -- Wheel-drive override (0 stock, 1 AWD, 2 RWD, 3 FWD). Only an explicit
    -- per-car Drivetrain swap overrides the wheels; stock/revert profiles
    -- (no_options) restore them even while the saved swap is still on file.
    local drive_layout_mode = 0
    if not no_options and CFG.drivetrain_unlocked and car_key ~= nil
        and CFG.drive_layout_mode ~= nil
        and type(CFG.drive_layouts[car_key]) == "number" then
        drive_layout_mode = CFG.drive_layout_mode(drive_bias)
    end
    local aux = Susp.values(stock, p.brake_bias_mult, p.susp_mult)
    return {
        drift_item = p.drift_item == true,
        reduce_grip = p.reduce_grip == true,
        aux = aux,
        power = math.clamp(p.power_mult, 0.1, 20.0),
        top_speed_pct = math.clamp(p.top_speed_pct, -99.0, 100.0),
        max_flat_vel = math.clamp(s_max_vel * p.max_vel_mult, 1.0, 300.0),
        -- fLowSpeedTractionLossMult: 0 = no low-speed traction loss (full launch
        -- grip), higher = more wheelspin off the line. Tire & Traction scales the
        -- car's captured stock value down toward 0; it never raises it.
        low_speed_traction = math.clamp(s_traction * p.traction_loss_mult, 0.0, 100.0),
        traction_bias = math.clamp(traction_bias, 0.0, 1.0),
        drive_bias = drive_bias,
        drive_layout_mode = drive_layout_mode,
        -- Steering Lock: multiplier on the car's current game base (stock plus
        -- the game Drift Setup raise); applied by CFG.apply_steer_lock.
        steer_mult = math.clamp(p.steer_mult, 0.1, 10.0),
        final_drive = math.clamp(s_final_drive * p.final_drive_mult, 0.1, 20.0),
        -- Brakes: higher fBrakeForce = shorter stopping distance (always good).
        brake_force = math.clamp(s_brake * p.brake_mult, 0.0, 100.0),
        -- Handbrake Force: x stock fHandBrakeForce (downhill softening scales it).
        handbrake_force = math.clamp(s_handbrake * p.handbrake_mult, 0.0, 100.0),
        -- Reinforced Chassis: lower fDeformationScale = less crash deformation.
        deform_scale = math.clamp(s_deform * p.deform_mult, 0.0, 10.0),
        grip_mult = math.clamp(p.grip_mult, 0.0, 2000.0),
        rear_grip_mult = math.clamp(p.rear_grip_mult, 0.0, 2000.0),
        front_grip_mult = math.clamp(p.front_grip_mult, 0.0, 2000.0),
        grip_values = (function()
            local g: { [string]: number } = {}
            for _, name in ipairs(GRIP_SETS.all) do
                local m = p.grip_mult
                if Sliders.is_rear_tyre(name) then
                    m = m * p.rear_grip_mult
                elseif Sliders.is_front_tyre(name) then
                    m = m * p.front_grip_mult
                end
                g[name] = math.clamp(s_grip[name] * m, 0.0, 100.0)
            end
            return g
        end)(),
    }
end

return P
