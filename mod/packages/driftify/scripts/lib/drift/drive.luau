--!strict
-- drift/drive.luau - Drivetrain wheel-layout override helpers (plugin "drive_layout" RPC).
-- mode: 0 stock/restore, 1 AWD, 2 RWD, 3 FWD.
local D: any = {}

D.mode = function(bias: number?): number
    if type(bias) ~= "number" or bias ~= bias then
        return 0
    end
    if bias <= 0.1 then
        return 2
    end
    if bias >= 0.9 then
        return 3
    end
    return 1
end

-- core_call / handle_hex are passed in from the main script.
D.apply = function(core_call: any, handle_hex: any, veh: any, mode: number): boolean
    local h = handle_hex(veh)
    if h == nil then
        return false
    end
    local res = core_call("drive_layout", { h = h, m = mode })
    if res == nil or res.ok ~= 1 then
        return false
    end
    if mode == 0 then
        return true
    end
    -- The plugin echoes the layout it verified after writing the weights/flags.
    return res.m == mode and res.a == 1
end

return D
