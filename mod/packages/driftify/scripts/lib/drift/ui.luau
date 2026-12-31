--!strict
-- drift/ui.luau - numeric text entry for sliders (accept on a slider row).
-- Loaded from driftify.luau with require("@/drift/ui").

local U: any = {}

-- Plain number text for the keyboard (no units, no trailing zeros).
function U.num_text(v: number): string
    if math.abs(v - math.floor(v + 0.5)) < 1e-6 then
        return string.format("%d", math.floor(v + 0.5))
    end
    local s = string.format("%.4f", v)
    s = string.gsub(s, "0+$", "")
    s = string.gsub(s, "%.$", "")
    return s
end

-- Opens the numeric keyboard with the slider's current value; Done snaps the
-- typed number to the slider's step and range and calls change(n), which runs
-- the row's normal on_change.
function U.type_value(ui: any, r: any, change: any)
    local step = r.step or 1
    local dec = r.decimal
    if dec == nil then
        dec = math.abs(step - math.floor(step + 0.5)) > 1e-6
    end
    ui.keyboard({
        title = "Set " .. tostring(r.label or "Value"),
        value = U.num_text(r.value or 0),
        max = 12,
        numeric = true,
        decimal = dec,
        signed = (r.min or 0) < 0,
        on_done = function(text: string)
            local n = tonumber(text)
            if n == nil or n ~= n then
                if type(ui.on_type_error) == "function" then
                    pcall(ui.on_type_error)
                end
                return
            end
            if not r.exact_type and step > 0 then
                n = math.floor((n - r.min) / step + 0.5) * step + r.min
            end
            local hi = r.type_max or r.max
            n = math.clamp(n, r.min, hi)
            n = math.floor(n * 1000.0 + 0.5) / 1000.0
            if n ~= r.value then
                r.value = n
                change(n)
            end
        end,
    }):open()
end

return U
