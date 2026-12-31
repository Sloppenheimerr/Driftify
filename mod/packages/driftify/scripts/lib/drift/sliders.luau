--!strict
-- drift/sliders.luau - slider helpers for Driftify (pure math on a car's stock
-- values; no native calls). Loaded with require("@/drift/sliders").

local S: any = {}

local REAR_TYRES: { [string]: boolean } = {
    fTyreFrictionRear = true,
    fTyreGripRearPeak = true,
    fTyreGripRearSlide = true,
    fTyreGripRearCurve = true,
}
local FRONT_TYRES: { [string]: boolean } = {
    fTyreFrictionFront = true,
    fTyreGripFrontPeak = true,
    fTyreGripFrontSlide = true,
    fTyreGripFrontCurve = true,
}

-- True for the rear-axle / front-axle tyre fields (Rear Grip / Front Grip).
function S.is_rear_tyre(name: string): boolean
    return REAR_TYRES[name] == true
end

function S.is_front_tyre(name: string): boolean
    return FRONT_TYRES[name] == true
end

-- Per-car slider ceiling: the multiplier at which the car hits the plugin's
-- hard field limit (driftify_core FieldDesc max). The static d.max is only a
-- safety ceiling for saved values. stock = STOCK[car_key] or nil.
function S.dyn_max(d: any, stock: any, grip_all: { string }, grip_def: { [string]: number }): number
    local function sn(name: string, fb: number): number
        local v = if stock ~= nil then stock[name] else nil
        if type(v) == "number" and v == v then
            return v
        end
        return fb
    end
    local function ceil_step(x: number): number
        return math.max(d.step, math.ceil(x / d.step - 1e-6) * d.step)
    end
    local id = d.id
    if id == "low_traction" then
        -- fLowSpeedTractionLossMult limit 100 = stock x mult
        local s = sn("fLowSpeedTractionLossMult", 1.0)
        return if s > 0.001 then math.min(d.max, ceil_step(100.0 / s)) else d.max
    elseif id == "high_traction" or id == "front_tyre_grip" then
        -- tyre friction / grip caps limit 100 = stock x mult (smallest binding value)
        local mn = 1e9
        for _, name in ipairs(grip_all) do
            if id == "high_traction" or (id == "front_tyre_grip" and S.is_front_tyre(name)) then
                local v = sn(name, grip_def[name] or 0.30)
                if v > 0.001 and v < mn then
                    mn = v
                end
            end
        end
        return if mn < 1e8 then math.min(d.max, ceil_step(100.0 / mn)) else d.max
    elseif id == "final_drive" then
        -- fFinalDriveRatio limit 20 = stock x mult
        local s = sn("fFinalDriveRatio", 3.5)
        return if s > 0.001 then math.min(d.max, ceil_step(20.0 / s)) else d.max
    elseif id == "steering_lock" then
        -- fSteeringLock plugin limit 2.0 rad = stock x mult
        local s = sn("fSteeringLock", 0.7)
        return if s > 0.001 then math.min(d.max, ceil_step(2.0 / s)) else d.max
    elseif id == "brake_force" then
        -- fBrakeForce limit 100 = stock x mult
        local s = sn("fBrakeForce", 1.0)
        return if s > 0.001 then math.min(d.max, ceil_step(100.0 / s)) else d.max
    elseif id == "handbrake_force" then
        -- fHandBrakeForce limit 100 = stock x mult
        local s = sn("fHandBrakeForce", 0.7)
        return if s > 0.001 then math.min(d.max, ceil_step(100.0 / s)) else d.max
    end
    return d.max
end

return S
