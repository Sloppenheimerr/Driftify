--!strict
-- drift/steer.luau - Steering Lock plumbing. The game's Drift Setup item (Drift Kit)
-- raises fSteeringLock itself, so the upgrade multiplies the game's current base
-- instead of overwriting it. ctx = { get, set, stock, save }; stock[car_key]
-- .fSteeringLock holds the base and is refreshed whenever Drift Setup is added
-- or removed (adopt_live=true). LAST remembers our last write so a script reload
-- or an unchanged re-apply never multiplies the live value twice.
local S: any = {}
local LAST: { [string]: number } = {}
local BASE: { [string]: number } = {}
local MAX = 2.0 -- matches driftify-core FieldDesc max for fSteeringLock

S.apply = function(ctx: any, veh: any, car_key: string?, mult: number, adopt_live: boolean?): boolean
    local live = ctx.get(veh, "fSteeringLock")
    if live == nil or live ~= live then
        return false
    end
    local m = if type(mult) == "number" and mult == mult then mult else 1.0
    local k = car_key or ""
    local stock = if car_key ~= nil then ctx.stock[car_key] else nil
    local base: number? = nil
    if stock ~= nil and type(stock.fSteeringLock) == "number" and stock.fSteeringLock == stock.fSteeringLock then
        base = stock.fSteeringLock
    elseif BASE[k] ~= nil then
        base = BASE[k]
    end
    local last = LAST[k]
    local changed = adopt_live == true or (last ~= nil and math.abs(live - last) > 0.002)
    if changed or base == nil then
        -- Handling was rebuilt: live is the new base without our multiplier.
        base = live
        if stock ~= nil and stock.fSteeringLock ~= live then
            stock.fSteeringLock = live
            ctx.save()
        end
    end
    BASE[k] = base
    local target = math.clamp(base * m, 0.0, MAX)
    if math.abs(target - live) > 0.0005 then
        local ok = ctx.set(veh, "fSteeringLock", target)
        local rb = ctx.get(veh, "fSteeringLock")
        if not ok or rb == nil or math.abs(rb - target) > 0.001 then
            return false
        end
        LAST[k] = rb
        return true
    end
    LAST[k] = live
    return true
end

return S
