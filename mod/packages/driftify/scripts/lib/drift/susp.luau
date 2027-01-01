--!strict
-- drift/susp.luau - Drift Suspension + Brake Bias tuning helpers.
-- Targets come from the car's own stock capture: susp_mult scales damper
-- damping and anti-roll stiffness, drops ride height and adds an anti-roll
-- floor; brake_bias_mult scales front brake bias (below 1.0 = more rear
-- trail-brake rotation).
local S: any = {}

-- Fields added after older stock saves: filled into existing captures on visit.
S.BACKFILL = {
    "fHandBrakeForce",
    "fSteeringLock",
    "fBrakeBias",
    "fSuspensionCompDamp",
    "fSuspensionReboundDamp",
    "fSuspensionRaise",
    "fAntiRollBarForce",
}

S.FIELDS = {
    "fBrakeBias",
    "fSuspensionCompDamp",
    "fSuspensionReboundDamp",
    "fSuspensionRaise",
    "fAntiRollBarForce",
}

-- Fill missing fields of an older saved stock capture in place with ONE batched
-- read: get_many(veh, names) -> { [name]: value } | nil (CFG.get_handling_many).
-- Returns true when something was filled in.
S.backfill = function(get_many: any, veh: any, target: any): boolean
    local missing: { string } = {}
    for _, name in ipairs(S.BACKFILL) do
        if target[name] == nil then
            table.insert(missing, name)
        end
    end
    if #missing == 0 then
        return false
    end
    local got = get_many(veh, missing)
    if got == nil then
        return false
    end
    local added = false
    for _, name in ipairs(missing) do
        local v = got[name]
        if v ~= nil then
            target[name] = v
            added = true
        end
    end
    return added
end

local function num(stock: any, name: string, fallback: number): number
    local v = if stock ~= nil then stock[name] else nil
    if type(v) == "number" and v == v then
        return v
    end
    return fallback
end

-- Absolute targets for the five aux fields. Multipliers 1.0 give the stock
-- values back exactly (so stock/revert profiles restore the car).
S.values = function(stock: any, bias_mult: number?, susp_mult: number?): { [string]: number }
    local bm = if type(bias_mult) == "number" and bias_mult == bias_mult then bias_mult else 1.0
    local sm = if type(susp_mult) == "number" and susp_mult == susp_mult then susp_mult else 1.0
    -- Brake bias is the front share. Stock 0 means "not set": tune from 0.55,
    -- but keep the captured 0 when no Brake Bias upgrade is fitted.
    local sb = num(stock, "fBrakeBias", 0.55)
    local sb_base = if sb > 0.01 then sb else 0.55
    local bias = if math.abs(bm - 1.0) < 1e-9 then sb else sb_base * bm
    -- Damping x sm; anti-roll x sm with a floor of (sm - 1); ride height drops
    -- 0.10 x (sm - 1) (negative fSuspensionRaise = lower).
    local comp = num(stock, "fSuspensionCompDamp", 0.30) * sm
    local reb = num(stock, "fSuspensionReboundDamp", 0.65) * sm
    local raise = num(stock, "fSuspensionRaise", 0.0) - (sm - 1.0) * 0.10
    local arb = math.max(num(stock, "fAntiRollBarForce", 0.0) * sm, sm - 1.0)
    return {
        fBrakeBias = math.clamp(bias, 0.0, 1.0),
        fSuspensionCompDamp = math.clamp(comp, 0.0, 20.0),
        fSuspensionReboundDamp = math.clamp(reb, 0.0, 40.0),
        fSuspensionRaise = math.clamp(raise, -0.25, 0.10),
        fAntiRollBarForce = math.clamp(arb, 0.0, 10.0),
    }
end

-- Adds the five aux fields to apply_profile's plan(name, value, lo, hi).
S.plan = function(plan: any, p: any)
    local v = p.aux
    if type(v) ~= "table" then
        return
    end
    plan("fBrakeBias", v.fBrakeBias, 0.0, 1.0)
    plan("fSuspensionCompDamp", v.fSuspensionCompDamp, 0.0, 20.0)
    plan("fSuspensionReboundDamp", v.fSuspensionReboundDamp, 0.0, 40.0)
    plan("fSuspensionRaise", v.fSuspensionRaise, -0.25, 0.10)
    plan("fAntiRollBarForce", v.fAntiRollBarForce, 0.0, 10.0)
end

-- Re-assert the five fields on the live car (after Drift Setup rebuilds / the
-- 4 Hz poll). Writes only fields whose live value differs from the target;
-- returns true when every field reads back at its target.
S.apply = function(ctx: any, veh: any, aux: any): boolean
    if type(aux) ~= "table" then
        return false
    end
    local got = ctx.get_many(veh, S.FIELDS)
    if got == nil then
        return false
    end
    local changed: { string } = {}
    local vals: { [string]: number } = {}
    for _, name in ipairs(S.FIELDS) do
        local want = aux[name]
        local cur = got[name]
        if type(want) == "number" and want == want and (cur == nil or math.abs(cur - want) > 1e-3) then
            table.insert(changed, name)
            vals[name] = want
        end
    end
    if #changed == 0 then
        return true
    end
    local rb = ctx.set_many(veh, changed, vals)
    if rb == nil then
        return false
    end
    for _, name in ipairs(changed) do
        local r = rb[name]
        if r == nil or math.abs(r - aux[name]) > 2e-3 then
            return false
        end
    end
    return true
end

return S
