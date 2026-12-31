--!strict
-- driftify.luau v0.4.0 (VISE / GTA VI 1.0.2.1)
-- Per-car tiered Drift & Handling upgrades, Direct2D side-menu GUI, live car
-- stats, editable prices, and debug probes.
--
-- Open: F5 (or LB + D-Pad Right)
--
-- Upgrades are per vehicle, never per model: shop items live in that car's
-- own mod slots, and F5-menu tiers are keyed by model + licence plate (or the
-- vehicle handle when no plate can be read). With "Sticky upgrades" ON (default)
-- the tuned car keeps its own handling copy after you leave; OFF restores stock
-- values on exit. Drift Club earns points and cash bonuses for sliding. The
-- in-game mod shop page is injected from packages\driftify\modshop\driftify.modshop.json;
-- this script supplies its text labels. The F5 menu is drawn as a Direct2D side
-- panel by driftify-core.asi (no ui_kit page/sprites); the two driving HUD
-- panels still use ui_kit until the Direct2D drift meter replaces them.
--
-- Runs on stock VISE 1.2.x: handling memory access comes from the packaged
-- native plugin packages\driftify\plugins\driftify-core.asi (synchronous RPC
-- over VISE host events); vise_core.dll is not patched.

-- The F5 menu and the driving HUD (drift meter + speedometer) are all drawn by
-- driftify-core.asi with Direct2D + DirectWrite in click-through layered overlay
-- windows; this script no longer requires VISE ui_kit at all. The menu view-model
-- goes over the "driftify:ui" host event, the HUD cards over "driftify:hud".

-- @@D2D_UI_BEGIN@@
-- Direct2D side-menu + input layer ------------------------------------------
local UI: any = {}
UI.input = {}
-- Slider step multiplier (ticks per left/right bump). Options 5/10/25/50/100;
-- mirrors CFG.slider_interval after load_cfg().
UI.slider_interval = 5
UI.on_type_error = nil

do
local d2d_stack: { any } = {}
local d2d_blocking = false
local d2d_device = "keyboard"
local d2d_tick_id = 0
local d2d_held: { [string]: number } = {}
local d2d_next_repeat: { [string]: number } = {}
local d2d_pressed: { [string]: boolean } = {}
local d2d_native_cache: { [number]: boolean } = {}
local d2d_native_tick = -1

local D2D_ACTIONS = { "up", "down", "left", "right", "accept", "back", "alt", "extra", "tab_left", "tab_right" }
local D2D_REPEATS: { [string]: boolean } = { up = true, down = true, left = true, right = true }
local D2D_KEYS: { [string]: { string } } = {
    up = { "UP" }, down = { "DOWN" }, left = { "LEFT" }, right = { "RIGHT" },
    accept = { "RETURN" }, back = { "BACK" }, alt = { "SPACE" }, extra = { "F" },
    tab_left = { "Q" }, tab_right = { "E" },
}
local D2D_PAD: { [string]: { string } } = {
    up = { "DPAD_UP" }, down = { "DPAD_DOWN" }, left = { "DPAD_LEFT" }, right = { "DPAD_RIGHT" },
    accept = { "A" }, back = { "B" }, alt = { "X" }, extra = { "Y" }, tab_left = { "LB" }, tab_right = { "RB" },
}
-- Game control-action families per menu action (game menu / script pad / frontend).
local D2D_READ: { [string]: { number } } = {
    up = { 0x911CB09E, 0x0DC15ADD, 0x6319DB71 },
    down = { 0x4403F97F, 0xB1DA5574, 0x05CA7C52 },
    left = { 0xAD7FCC5B, 0x1AF81D9E, 0xA65EBAB4 },
    right = { 0x65F9EC5B, 0x82A9B758, 0xDEB34313 },
    accept = { 0x43DBF61F, 0x37933367, 0xC7B5340A },
    back = { 0x308588E6, 0x22A3B800, 0x156F7119 },
    alt = { 0xFBD7B3E6, 0xA4DB0458, 0x6DB8C62F },
    extra = { 0xD596CFB0, 0x771D6E13, 0x7C0162C0 },
    tab_left = { 0xCBD5B26E, 0xE624C062, 0xE885EF16 },
    tab_right = { 0x110AD1D2, 0x91E9231C, 0x17BEC168 },
}

-- ---- input ----------------------------------------------------------------

local function d2d_game_held(hash: number): boolean
    if d2d_native_tick ~= d2d_tick_id then
        table.clear(d2d_native_cache)
        d2d_native_tick = d2d_tick_id
    end
    local v = d2d_native_cache[hash]
    if v ~= nil then
        return v
    end
    local nav = (vise :: any).native
    local out = false
    if type(nav) == "table" and type(nav.available) == "function" and nav.available() then
        local ok, r = pcall(nav.call, "PAD::IS_CONTROL_PRESSED", "i32,u32->b", 0, hash)
        out = ok and r == true
    end
    d2d_native_cache[hash] = out
    return out
end

local function d2d_action_down(action: string): boolean
    local inp = (vise :: any).input
    -- Keyboard first: the keyboard-to-pad mapper also presses pad buttons.
    for _, k in ipairs(D2D_KEYS[action]) do
        if type(inp) == "table" and type(inp.is_down) == "function" then
            local ok, down = pcall(inp.is_down, k)
            if ok and down == true then
                d2d_device = "keyboard"
                return true
            end
        end
    end
    for _, h in ipairs(D2D_READ[action]) do
        if d2d_game_held(h) then
            d2d_device = "pad"
            return true
        end
    end
    if type(inp) == "table" and type(inp.pad_is_down) == "function" then
        for _, b in ipairs(D2D_PAD[action]) do
            local ok, down = pcall(inp.pad_is_down, b)
            if ok and down == true then
                d2d_device = "pad"
                return true
            end
        end
        if (action == "up" or action == "down" or action == "left" or action == "right")
            and type(inp.pad_axis) == "function" then
            local okx, lx = pcall(inp.pad_axis, "LX")
            local oky, ly = pcall(inp.pad_axis, "LY")
            lx = if okx and type(lx) == "number" then lx else 0
            ly = if oky and type(ly) == "number" then ly else 0
            if (action == "up" and ly > 0.6) or (action == "down" and ly < -0.6)
                or (action == "left" and lx < -0.6) or (action == "right" and lx > 0.6) then
                d2d_device = "pad"
                return true
            end
        end
    end
    return false
end

local function d2d_poll(dt: number)
    table.clear(d2d_pressed)
    for _, action in ipairs(D2D_ACTIONS) do
        local down = d2d_action_down(action)
        if down then
            local t = d2d_held[action]
            if t == nil then
                d2d_held[action] = 0.0
                d2d_pressed[action] = true
                d2d_next_repeat[action] = 0.38
            else
                t += dt
                d2d_held[action] = t
                if D2D_REPEATS[action] and t >= d2d_next_repeat[action] then
                    d2d_pressed[action] = true
                    d2d_next_repeat[action] = t + (if t > 1.6 then 0.045 else 0.085)
                end
            end
        else
            d2d_held[action] = nil
            d2d_next_repeat[action] = nil
        end
    end
end

-- Takes what is held now as already pressed (a screen that just opened must not
-- see the press that opened it, nor repeat a held direction until let go).
local function d2d_settle()
    d2d_poll(0.0)
    table.clear(d2d_pressed)
    for action in pairs(d2d_held) do
        d2d_next_repeat[action] = math.huge
    end
end

-- ---- rebindable open-key combo (was ui_kit Input.combo) -------------------

local D2D_RAW: { [string]: string } = {
    DPAD_UP = "up", DPAD_DOWN = "down", DPAD_LEFT = "left", DPAD_RIGHT = "right",
    A = "accept", B = "back", X = "alt", Y = "extra", LB = "tab_left", RB = "tab_right",
}

local d2d_toggles: { [string]: boolean } = {}

function UI.input.combo(id: string, key: string?, pad: { string }?): boolean
    local down = false
    local inp = (vise :: any).input
    if key ~= nil and type(inp) == "table" and type(inp.is_down) == "function" then
        local ok, held = pcall(inp.is_down, key)
        if ok and held == true then
            down = true
            d2d_device = "keyboard"
        end
    end
    if not down and pad ~= nil and #pad > 0 then
        local all = true
        for _, b in ipairs(pad) do
            local raw_action = D2D_RAW[b]
            local held = false
            if raw_action ~= nil then
                for _, h in ipairs(D2D_READ[raw_action]) do
                    if d2d_game_held(h) then
                        held = true
                        break
                    end
                end
            end
            if not held and type(inp) == "table" and type(inp.pad_is_down) == "function" then
                local ok, ph = pcall(inp.pad_is_down, b)
                held = ok and ph == true
            end
            if not held then
                all = false
                break
            end
        end
        if all then
            down = true
            d2d_device = "pad"
        end
    end
    local was = d2d_toggles[id] == true
    d2d_toggles[id] = down
    return down and not was
end

-- Hints-only binding (kept for compatibility); the D2D cards show their own hints.
function UI.input.bind(_action: string, _keys: any, _pad: any, _key_name: any, _pad_name: any)
end

-- True while the side menu (page / submenu / keypad) has the controls.
function UI.busy(): boolean
    return #d2d_stack > 0
end

-- ---- rows & screens -------------------------------------------------------

local function d2d_clone(t: any): any
    local r = {}
    for k, v in pairs(t or {}) do
        r[k] = v
    end
    return r
end

function UI.action(label: string, fn: any, opts: any): any
    local r = d2d_clone(opts)
    r.kind, r.label, r.on_select = "action", tostring(label or ""), fn
    return r
end

function UI.toggle(label: string, value: boolean?, on_change: any, opts: any): any
    local r = d2d_clone(opts)
    r.kind, r.label, r.value, r.on_change = "toggle", tostring(label or ""), value == true, on_change
    return r
end

function UI.slider(label: string, o: any, on_change: any): any
    local r = d2d_clone(o)
    r.kind, r.label, r.on_change = "slider", tostring(label or ""), on_change or r.on_change
    r.min = r.min or 0
    r.max = r.max or 1
    if not (type(r.step) == "number" and r.step > 0) then
        r.step = (r.max - r.min) / 10
    end
    r.value = math.clamp(r.value or r.min, r.min, r.max)
    return r
end

function UI.choice(label: string, options: { string }, index: number?, on_change: any, opts: any): any
    local r = d2d_clone(opts)
    r.kind, r.label, r.on_change = "choice", tostring(label or ""), on_change
    r.options = options or {}
    local idx = if type(index) == "number" and index == index then math.floor(index) else 1
    r.index = math.clamp(idx, 1, math.max(1, #r.options))
    return r
end

function UI.submenu(label: string, menu: any, opts: any): any
    local r = d2d_clone(opts)
    r.kind, r.label, r.menu = "submenu", tostring(label or ""), menu
    return r
end

function UI.header(label: string): any
    return { kind = "header", label = tostring(label or "") }
end

function UI.info(label: string, text: string?, opts: any): any
    local r = d2d_clone(opts)
    r.kind, r.label, r.text = "info", tostring(label or ""), text
    return r
end

local function d2d_selectable(r: any): boolean
    return r ~= nil and not r.hidden and r.kind ~= "header" and r.kind ~= "info"
end

local D2DList = {}
D2DList.__index = D2DList

local function d2d_fix_selection(list: any, dir: number)
    local n = #list.rows
    if n == 0 then
        list.selected = 1
        return
    end
    list.selected = math.clamp(list.selected or 1, 1, n)
    for _ = 1, n do
        if d2d_selectable(list.rows[list.selected]) then
            return
        end
        list.selected += dir
        if list.selected > n then
            list.selected = 1
        elseif list.selected < 1 then
            list.selected = n
        end
    end
end

local function d2d_list(rows: any, title: string): any
    local l = setmetatable({ rows = rows or {}, selected = 1, first = 1, title = title }, D2DList)
    d2d_fix_selection(l, 1)
    return l
end

function D2DList:get(id: any): any
    if type(id) == "number" then
        return self.rows[id]
    end
    for _, r in ipairs(self.rows) do
        if r.id == id then
            return r
        end
    end
    return nil
end

function D2DList:value(id: any): any
    local r = self:get(id)
    if r == nil then
        return nil
    end
    if r.kind == "choice" then
        return r.options[r.index], r.index
    end
    return r.value
end

function D2DList:set_value(id: any, v: any)
    local r = self:get(id)
    if r == nil then
        return
    end
    if r.kind == "choice" then
        if type(v) == "number" then
            r.index = math.clamp(math.floor(v), 1, math.max(1, #r.options))
        else
            r.index = table.find(r.options, v) or r.index
        end
    elseif r.kind == "slider" then
        r.value = math.clamp(v, r.min, r.max)
    else
        r.value = v
    end
end

function D2DList:current(): any
    return self.rows[self.selected]
end

function D2DList:select(i: any)
    if type(i) ~= "number" then
        for n, r in ipairs(self.rows) do
            if r.id == i then
                i = n
            end
        end
    end
    if type(i) == "number" then
        self.selected = i
        d2d_fix_selection(self, 1)
    end
end

function UI.menu(title: string, rows: any, opts: any): any
    local m = d2d_list(rows or {}, tostring(title or ""))
    for k, v in pairs(opts or {}) do
        if m[k] == nil then
            m[k] = v
        end
    end
    m.__kind = "menu"
    m.is_open = false
    return m
end

local D2DPage = {}
D2DPage.__index = D2DPage

function UI.page(o: any): any
    local p = setmetatable({}, D2DPage)
    p.__kind = "page"
    p.title = tostring(o.title or "")
    p.on_open, p.on_close, p.on_key = o.on_open, o.on_close, o.on_key
    p.is_open = false
    p.tabs = {}
    p.tab = 1
    for _, t in ipairs(o.tabs or {}) do
        local list = d2d_list(t.rows or {}, tostring(t.name or ""))
        list.__kind = "list"
        table.insert(p.tabs, { name = tostring(t.name or ""), rows = t.rows, list = list })
    end
    return p
end

function D2DPage:list(): any
    local t = self.tabs[self.tab]
    return t and t.list
end

function D2DPage:set_tab(i: number)
    local n = #self.tabs
    if n == 0 then
        return
    end
    self.tab = (i - 1) % n + 1
    local list = self.tabs[self.tab].list
    if list ~= nil then
        list.selected = 1
        list.first = 1
        d2d_fix_selection(list, 1)
    end
end

function D2DPage:open()
    UI.focus(self)
end

function D2DPage:close()
    UI.unfocus(self)
end

-- ---- view-model sync to the Direct2D plugin -------------------------------

local d2d_last_sig: string? = nil
local d2d_sync: () -> ()

local function d2d_top(): any
    return d2d_stack[#d2d_stack]
end

function UI.focus(screen: any)
    d2d_settle()
    table.insert(d2d_stack, screen)
    if screen.__kind ~= "kb" then
        screen.is_open = true
        local list = if screen.__kind == "page" then screen:list() else screen
        if list ~= nil then
            d2d_fix_selection(list, 1)
        end
        if type(screen.on_open) == "function" then
            local ok, err = pcall(screen.on_open, screen)
            if not ok then
                vise.log("[driftify] UI on_open failed: " .. tostring(err))
            end
        end
        list = if screen.__kind == "page" then screen:list() else screen
        if list ~= nil then
            d2d_fix_selection(list, 1)
        end
    else
        screen.is_open = true
        screen.held_at_open = nil
        screen.quiet = 0.0
    end
    d2d_sync()
end

function UI.unfocus(screen: any)
    for i = #d2d_stack, 1, -1 do
        if d2d_stack[i] == screen then
            table.remove(d2d_stack, i)
            screen.is_open = false
            if screen.__kind ~= "kb" and type(screen.on_close) == "function" then
                local ok, err = pcall(screen.on_close, screen)
                if not ok then
                    vise.log("[driftify] UI on_close failed: " .. tostring(err))
                end
            end
            break
        end
    end
    d2d_sync()
end

function UI.is_open(target: any): boolean
    for _, s in ipairs(d2d_stack) do
        if s == target then
            return true
        end
    end
    return false
end

function UI.toggle_open(target: any)
    if UI.is_open(target) then
        for i = #d2d_stack, 1, -1 do
            UI.unfocus(d2d_stack[i])
        end
    else
        UI.focus(target)
    end
end

-- ---- navigation -----------------------------------------------------------

local function d2d_call_row(list: any, r: any, fn: any, ...: any)
    if type(fn) ~= "function" then
        return
    end
    local ok, err = pcall(fn, ...)
    if not ok then
        vise.log("[driftify] UI row '" .. tostring(r.label) .. "' failed: " .. tostring(err))
    end
end

local function d2d_change(list: any, r: any, dir: number)
    if r.disabled then
        return
    end
    if r.kind == "slider" then
        local base_step = r.step or 0
        -- Small-range sliders (e.g. Rear Grip -3..+3, Drift Kit 0..3) always
        -- move one tick per bump; the interval multiplier applies to big ranges.
        local mult = if base_step > 0 and (r.max - r.min) / base_step >= 20 then (UI.slider_interval or 5) else 1
        local step = base_step * mult
        if not (step > 0) then
            return
        end
        local v = math.clamp(r.value + step * dir, r.min, r.max)
        v = math.floor((v - r.min) / step + 0.5) * step + r.min
        v = math.clamp(v, r.min, r.max)
        v = math.floor(v * 1000.0 + 0.5) / 1000.0
        if v ~= r.value then
            r.value = v
            d2d_call_row(list, r, r.on_change, v, list, r)
        end
    elseif r.kind == "choice" then
        local n = #r.options
        if n > 0 then
            r.index = (r.index - 1 + dir) % n + 1
            d2d_call_row(list, r, r.on_change, r.options[r.index], r.index, list, r)
        end
    elseif r.kind == "toggle" then
        r.value = not r.value
        d2d_call_row(list, r, r.on_change, r.value, list, r)
    end
end

-- Accept on any slider opens the numeric keyboard with the current value;
-- Done snaps the typed number to the slider's step/range and fires the normal
-- on_change (drift/ui.luau), so every slider in the mod can be typed into.
local function d2d_activate(list: any, r: any)
    if r.disabled or r.hidden then
        return
    end
    if r.kind == "toggle" or r.kind == "choice" then
        d2d_change(list, r, 1)
    elseif r.kind == "slider" then
        if type(r.on_select) ~= "function" then
            DriftUI.type_value(UI, r, function(n: number)
                d2d_call_row(list, r, r.on_change, n, list, r)
            end)
        end
    elseif r.kind == "submenu" and r.menu ~= nil then
        UI.focus(r.menu)
    end
    d2d_call_row(list, r, r.on_select, list, r)
end

local function d2d_move(list: any, dir: number)
    local n = #list.rows
    if n == 0 then
        return
    end
    local i = list.selected or 1
    for _ = 1, n do
        i += dir
        if i > n then
            i = 1
        elseif i < 1 then
            i = n
        end
        if d2d_selectable(list.rows[i]) then
            list.selected = i
            return
        end
    end
end

-- ---- keyboard text entry (numeric price edit) -----------------------------

local D2D_LETTER_ROWS = {
    { "1", "2", "3", "4", "5", "6", "7", "8", "9", "0" },
    { "q", "w", "e", "r", "t", "y", "u", "i", "o", "p" },
    { "a", "s", "d", "f", "g", "h", "j", "k", "l", "'" },
    { "z", "x", "c", "v", "b", "n", "m", ",", ".", "-" },
}
local D2D_SPECIAL = { { "shift", "Shift", 2 }, { "space", "Space", 4 }, { "delete", "Delete", 2 }, { "done", "Done", 2 } }
local D2D_PUNCT: { [string]: string } = { MINUS = "-", PERIOD = ".", COMMA = ",", APOSTROPHE = "'" }
local D2D_TYPE_KEYS = { "SPACE", "BACK", "RETURN", "ESCAPE", "MINUS", "PERIOD", "COMMA", "APOSTROPHE" }
for c = string.byte("A"), string.byte("Z") do
    table.insert(D2D_TYPE_KEYS, string.char(c))
end
for d = 0, 9 do
    table.insert(D2D_TYPE_KEYS, tostring(d))
end

local D2DKB = {}
D2DKB.__index = D2DKB

function UI.keyboard(opts: any): any
    local o = opts or {}
    local kb = setmetatable({
        __kind = "kb", is_open = false,
        title = tostring(o.title or "Enter Text"),
        value = tostring(o.value or ""),
        max = o.max or 24,
        numeric = o.numeric == true,
        decimal = o.decimal == true,
        signed = o.signed == true,
        on_done = o.on_done, on_cancel = o.on_cancel,
        shift = false, quiet = 0.0, t = 0.0,
    }, D2DKB)
    kb.rows = {}
    local letters = if kb.numeric then { D2D_LETTER_ROWS[1] } else D2D_LETTER_ROWS
    for _, row in ipairs(letters) do
        local r = {}
        local u0 = 0
        for _, ch in ipairs(row) do
            table.insert(r, { id = ch, text = ch, w = 1, u0 = u0 })
            u0 += 1
        end
        table.insert(kb.rows, r)
    end
    local last = {}
    local u0 = 0
    if kb.numeric and kb.signed then
        table.insert(last, { id = "-", text = "-", w = 2, u0 = u0 })
        u0 += 2
    end
    if kb.numeric and kb.decimal then
        table.insert(last, { id = ".", text = ".", w = 2, u0 = u0 })
        u0 += 2
    end
    for _, sp in ipairs(D2D_SPECIAL) do
        if not (kb.numeric and (sp[1] == "shift" or sp[1] == "space")) then
            table.insert(last, { id = sp[1], text = sp[2], w = sp[3], u0 = u0 })
            u0 += sp[3]
        end
    end
    table.insert(kb.rows, last)
    kb.row = if kb.numeric then 1 else 2
    kb.col = 1
    return kb
end

function D2DKB:type(text: string)
    for ch in string.gmatch(text, ".") do
        if #self.value >= self.max then
            return
        end
        if self.numeric then
            if string.match(ch, "%d") then
                self.value ..= ch
            elseif ch == "-" and self.signed and self.value == "" then
                self.value = "-"
            elseif ch == "." and self.decimal and not string.find(self.value, ".", 1, true) then
                self.value = if self.value == "" or self.value == "-" then self.value .. "0." else self.value .. "."
            end
            continue
        end
        if string.match(ch, "%a") then
            local cap = self.shift or self.value == "" or string.sub(self.value, -1) == " "
            ch = if cap then string.upper(ch) else ch
            self.shift = false
        end
        self.value ..= ch
    end
end

function D2DKB:delete()
    self.value = string.sub(self.value, 1, -2)
end

function D2DKB:open()
    UI.focus(self)
end

function D2DKB:close()
    UI.unfocus(self)
end

local function d2d_kb_finish(kb: any)
    local value = kb.value
    UI.unfocus(kb)
    if type(kb.on_done) == "function" then
        local ok, err = pcall(kb.on_done, value)
        if not ok then
            vise.log("[driftify] UI keyboard on_done failed: " .. tostring(err))
        end
    end
end

local function d2d_kb_cancel(kb: any)
    UI.unfocus(kb)
    if type(kb.on_cancel) == "function" then
        pcall(kb.on_cancel)
    end
end

local function d2d_update_kb(kb: any, dt: number)
    kb.t += dt
    local inp = (vise :: any).input
    if type(inp) == "table" and type(inp.just_pressed) == "function" and type(inp.is_down) == "function" then
        if kb.held_at_open == nil then
            local held = {}
            for _, k in ipairs(D2D_TYPE_KEYS) do
                local okd, down = pcall(inp.is_down, k)
                if okd and down == true then
                    held[k] = true
                end
            end
            kb.held_at_open = held
        end
        for _, k in ipairs(D2D_TYPE_KEYS) do
            local okd, down = pcall(inp.is_down, k)
            if okd and down == true then
                kb.quiet = 0.3
            end
            if kb.held_at_open[k] then
                if not (okd and down == true) then
                    kb.held_at_open[k] = nil
                end
                continue
            end
            local okp, hit = pcall(inp.just_pressed, k)
            if okp and hit == true then
                if k == "RETURN" then
                    d2d_kb_finish(kb)
                    return
                elseif k == "ESCAPE" then
                    d2d_kb_cancel(kb)
                    return
                elseif k == "BACK" then
                    kb:delete()
                elseif k == "SPACE" then
                    kb:type(" ")
                elseif D2D_PUNCT[k] ~= nil then
                    kb:type(D2D_PUNCT[k])
                else
                    local okS, shifted = pcall(inp.is_down, "SHIFT")
                    if okS and shifted == true then
                        kb.shift = true
                    end
                    kb:type(string.lower(k))
                end
            end
        end
    end
    if kb.quiet > 0 then
        kb.quiet -= dt
        return
    end
    local row = kb.rows[kb.row]
    if row == nil or #row == 0 then
        return
    end
    kb.col = math.clamp(kb.col, 1, #row)
    local function move_row(d: number)
        local key = row[kb.col]
        local mid = key.u0 + key.w / 2
        kb.row = (kb.row - 1 + d) % #kb.rows + 1
        local nr = kb.rows[kb.row]
        kb.col = #nr
        for i, k in ipairs(nr) do
            if mid < k.u0 + k.w then
                kb.col = i
                break
            end
        end
    end
    if d2d_pressed["left"] then
        kb.col = (kb.col - 2) % #row + 1
    elseif d2d_pressed["right"] then
        kb.col = kb.col % #row + 1
    elseif d2d_pressed["up"] then
        move_row(-1)
    elseif d2d_pressed["down"] then
        move_row(1)
    elseif d2d_pressed["accept"] then
        local key = row[kb.col]
        if key.id == "shift" then
            kb.shift = not kb.shift
        elseif key.id == "space" then
            kb:type(" ")
        elseif key.id == "delete" then
            kb:delete()
        elseif key.id == "done" then
            d2d_kb_finish(kb)
            return
        else
            kb:type(key.id)
        end
    elseif d2d_pressed["alt"] then
        kb:delete()
    elseif d2d_pressed["extra"] then
        d2d_kb_finish(kb)
        return
    elseif d2d_pressed["back"] then
        d2d_kb_cancel(kb)
        return
    end
end

local function d2d_update_top(dt: number)
    local top = d2d_top()
    if top == nil then
        return
    end
    if top.__kind == "kb" then
        d2d_update_kb(top, dt)
        return
    end
    local list = if top.__kind == "page" then top:list() else top
    if list ~= nil then
        if d2d_pressed["up"] then
            d2d_move(list, -1)
        end
        if d2d_pressed["down"] then
            d2d_move(list, 1)
        end
        local r = list.rows[list.selected]
        if r ~= nil then
            if d2d_pressed["left"] then
                d2d_change(list, r, -1)
            end
            if d2d_pressed["right"] then
                if r.kind == "submenu" then
                    d2d_activate(list, r)
                elseif r.kind == "slider" or r.kind == "choice" or r.kind == "toggle" then
                    d2d_change(list, r, 1)
                end
            end
            if d2d_pressed["accept"] then
                d2d_activate(list, r)
            end
        end
    end
    if top.__kind == "page" then
        if d2d_pressed["tab_left"] then
            top:set_tab(top.tab - 1)
        end
        if d2d_pressed["tab_right"] then
            top:set_tab(top.tab + 1)
        end
        if d2d_pressed["back"] then
            UI.toggle_open(top)
        end
    else
        if d2d_pressed["back"] then
            UI.unfocus(top)
        end
    end
end

-- ---- model build & send ---------------------------------------------------

local function d2d_row_value(r: any): string
    if r.kind == "info" then
        return tostring(r.text or "")
    end
    if r.kind == "choice" then
        return tostring(r.options[r.index] or "")
    end
    if r.kind == "toggle" then
        return if r.value then "ON" else "OFF"
    end
    if r.kind == "slider" then
        local ok, s = pcall(string.format, r.format or "%.2f", r.value)
        return if ok and type(s) == "string" then s else tostring(r.value)
    end
    return if r.badge ~= nil then tostring(r.badge) else ""
end

local function d2d_model_row_text(top: any, k: any): string
    local text = k.text
    if #text == 1 and (top.shift or top.value == "" or string.sub(top.value, -1) == " ") then
        text = string.upper(text)
    end
    return text
end

local function d2d_build_model(): any
    local top = d2d_top()
    if top == nil then
        return nil
    end
    local pad = d2d_device == "pad"
    if top.__kind == "kb" then
        local keys = {}
        for ri, row in ipairs(top.rows) do
            local krow = {}
            for ci, k in ipairs(row) do
                table.insert(krow, {
                    t = d2d_model_row_text(top, k),
                    w = k.w or 1,
                    sel = ri == top.row and ci == top.col,
                })
            end
            table.insert(keys, krow)
        end
        return {
            open = true, kind = "kb", title = top.title, overline = "DRIFTIFY",
            value = top.value, max = top.max, pad = pad, keys = keys,
        }
    end
    local is_page = top.__kind == "page"
    local list = if is_page then top:list() else top
    if list == nil then
        return nil
    end
    local rows = {}
    for i, r in ipairs(list.rows) do
        if not r.hidden then
            local kind = r.kind or "action"
            local frac = 0.0
            if kind == "slider" then
                local span = (r.max or 1) - (r.min or 0)
                frac = if span > 0 then math.clamp(((r.value or 0) - (r.min or 0)) / span, 0.0, 1.0) else 0.0
            end
            table.insert(rows, {
                k = kind,
                l = tostring(r.label or ""),
                v = d2d_row_value(r),
                d = if r.desc ~= nil then tostring(r.desc) else "",
                sel = i == list.selected,
                dis = r.disabled == true,
                on = r.value == true,
                f = frac,
            })
        end
    end
    local sel = list.rows[list.selected]
    local detail = if sel ~= nil and sel.desc ~= nil then tostring(sel.desc) else ""
    local tabs = {}
    if is_page then
        for _, t in ipairs(top.tabs) do
            table.insert(tabs, t.name)
        end
    end
    return {
        open = true,
        kind = if is_page then "page" else "menu",
        title = tostring(top.title or ""),
        overline = if is_page then "" else "DRIFTIFY",
        tabs = tabs,
        tab = if is_page then top.tab - 1 else 0,
        rows = rows,
        detail = detail,
        pad = pad,
    }
end

local function d2d_model_sig(m: any): string
    if m == nil then
        return "closed"
    end
    local parts = {
        tostring(m.open), tostring(m.kind), tostring(m.title), tostring(m.overline),
        tostring(m.tab), if m.pad then "1" else "0", tostring(m.detail),
        tostring(m.value), tostring(m.max),
    }
    if m.tabs ~= nil then
        for _, t in ipairs(m.tabs) do
            table.insert(parts, t)
        end
    end
    if m.rows ~= nil then
        for _, r in ipairs(m.rows) do
            table.insert(parts, table.concat({
                tostring(r.k), tostring(r.l), tostring(r.v), tostring(r.d),
                if r.sel then "1" else "0", if r.dis then "1" else "0",
                if r.on then "1" else "0", string.format("%.4f", r.f or 0),
            }, "\31"))
        end
    end
    if m.keys ~= nil then
        for _, row in ipairs(m.keys) do
            for _, k in ipairs(row) do
                table.insert(parts, tostring(k.t) .. (if k.sel then "*" else "") .. tostring(k.w))
            end
            table.insert(parts, "/")
        end
    end
    return table.concat(parts, "\30")
end

d2d_sync = function()
    local m = d2d_build_model()
    local sig = d2d_model_sig(m)
    if sig == d2d_last_sig then
        return
    end
    d2d_last_sig = sig
    local ev = (vise :: any).events
    if type(ev) == "table" and type(ev.emit) == "function" then
        pcall(ev.emit, "driftify:ui", m or { open = false })
    end
end

function UI.register(_name: string, _target: any, _opts: any)
    -- Mods-list registration was a ui_kit page feature; the Direct2D side menu
    -- is opened with the rebindable Menu key instead.
end

function UI.tick(dt: number)
    local d = math.clamp(dt or (1 / 30), 0, 0.25)
    d2d_tick_id += 1
    if #d2d_stack > 0 or d2d_blocking then
        d2d_poll(d)
        if #d2d_stack > 0 then
            local ok, err = pcall(d2d_update_top, d)
            if not ok then
                vise.log("[driftify] UI update failed: " .. tostring(err))
            end
        end
    end
    local held_any = false
    for _, a in ipairs({ "accept", "back", "alt", "extra", "up", "down", "left", "right", "tab_left", "tab_right" }) do
        if d2d_held[a] ~= nil then
            held_any = true
            break
        end
    end
    d2d_blocking = #d2d_stack > 0 or (d2d_blocking and held_any)
    d2d_sync()
end
end -- do (Direct2D menu layer scope)
-- @@D2D_UI_END@@


-- Constants & pre-hashed handling fields

local DRIFT_ITEM = 0x94983855     -- P|94983855|Drift Setup (Race Prep)
local RACE_PREP_SLOT = 0x8A4A3454 -- S|8A4A3454|Performance|Race Prep
local WALLET = 0x96F2DE61         -- PATHSET_PLAYER_CURRENCY

local CFG_KEY = "driftify_cfg_v2"
local PRICES_KEY = "driftify_prices_v2"
local TIERS_KEY = "driftify_car_tiers_v2"
local STOCK_KEY = "driftify_stock_v5" -- v5: brake/steer block incl. tyre friction (mu) + grip caps + traction bias + final drive
local CLUB_KEY = "driftify_club_v1"

local MAX_TIER = 3
local STAGE_MULT: { number } = { 1.0, 2.5, 5.0 }
local PRICE_EDIT_STEP = 500
local MAX_PRICE = 10000000
local CONFIRM_SECONDS = 6.0

-- Handling field lists (grips, stock capture, hashes, stats) live in drift/fields.luau.
local Fields: any = require("@/drift/fields")
local GRIP_SETS: any = Fields.GRIP_SETS
local APPLIED_FIELDS: { string } = Fields.APPLIED_FIELDS
local FIELD_NAMES: { string } = Fields.FIELD_NAMES
local STATS_FIELDS: { { string } } = Fields.STATS_FIELDS
local FIELD_HASH: { [string]: number } = {}
for _, name in ipairs(FIELD_NAMES) do
    FIELD_HASH[name] = vise.joaat(name)
end

-- Profile & upgrade catalog

type Stage = { [string]: any }

type Upgrade = {
    id: string,
    label: string,
    short: string,
    tab: string, -- "drift" | "handling" | "traction" (shown as the Traction submenu in Handling)
    base: number,
    desc: string,
    stages: { Stage },
}

local Upgrades = require("@/drift/upgrades")
local UPGRADES: { Upgrade } = Upgrades.list

local PRICE_DEFAULTS: { [string]: number } = {}
local PRICE_ENTRIES: { { id: string, label: string, list_name: string } } = {}
local UPGRADE_IDS: { [string]: boolean } = {}
local SLIDE = {
    upgrades = {} :: { [string]: Upgrade },
    by_id = {} :: { [string]: any },
    defs = Upgrades.defs,
}
for _, u in ipairs(UPGRADES) do
    UPGRADE_IDS[u.id] = true
    SLIDE.upgrades[u.id] = u
    PRICE_DEFAULTS[u.id] = u.base
    table.insert(PRICE_ENTRIES, { id = u.id, label = u.short, list_name = u.tab })
end
for _, d in ipairs(SLIDE.defs) do
    SLIDE.by_id[d.id] = d
end
-- One-time unlock price for the Drift Settings > Front Grip slider (editable in
-- Prices like the upgrades; default $20,000).
PRICE_DEFAULTS.front_grip = 20000
table.insert(PRICE_ENTRIES, { id = "front_grip", label = "Front Grip", list_name = "drift" })
-- One-time unlock price for the Drivetrain submenu (FWD / AWD / RWD switch;
-- editable in Prices like the upgrades; default $5,000).
PRICE_DEFAULTS.drivetrain_swap = 5000
table.insert(PRICE_ENTRIES, { id = "drivetrain_swap", label = "Drivetrain Swap", list_name = "drift" })
-- One-time unlock price for the Transmission > Reverse Only toggle (editable
-- in Prices like the upgrades; default $5,000).
PRICE_DEFAULTS.reverse_only = 5000
table.insert(PRICE_ENTRIES, { id = "reverse_only", label = "Reverse Only (WIP)", list_name = "drift" })

-- State

-- Rebindable Driftify menu shortcut (keyboard + controller). Defaults match
-- the previous shortcut: F5, and LB + D-Pad Right on a pad.
local CFG = {
    auto_apply = true,
    sticky = true,
    front_grip_unlocked = false,
    drivetrain_unlocked = false,
    reverse_only_unlocked = false,
    reverse_only = false, -- Transmission toggle: ON = reverse input only reverses
    reverse_delay = 0.0, -- seconds the reverse input must be held (0 = instant)
    -- Drift Settings > Front Grip values, one per specific car (same key as
    -- TIERS: model + plate). A car never inherits another car's value.
    front_grips = {} :: { [string]: number },
    -- Per-car Drivetrain layout override (front share 0.0 RWD / 0.5 AWD /
    -- 1.0 FWD), same key as TIERS. Absent = car's stock layout.
    drive_layouts = {} :: { [string]: number },
    -- Per-car transmission mode: 0 = Stock Auto, 1 = Driftify Auto, 2 = Manual.
    -- Absent key = default (Stock Auto).
    drive_modes = {} :: { [string]: number },
    -- Per-car Driftify Auto shift RPM thresholds (defaults used when absent).
    drive_up_rpms = {} :: { [string]: number },
    drive_down_rpms = {} :: { [string]: number },
    -- Drift gear control (Driftify Auto while sliding): 0 Off, 1 Hold, 2 Smart.
    drift_gear_ctrl = 2,
    drift_up_rpm = 6300.0,
    drift_down_rpm = 3000.0,
    drift_angle_cap = 32.0,
    -- Slider step multiplier: one left/right bump moves this many slider steps
    -- (choices 5 / 10 / 25 / 50 / 100, shown at the top of slider menus).
    slider_interval = 5,
    -- Drift assists (drift/throttle.luau): thr_assist 0 off / 1 progressive /
    -- 2 progressive + slope trim; nose_guard 0 off / 1 soft / 2 medium / 3 strong.
    thr_assist = 2,
    thr_curve = 1.6,
    thr_slope = 0.8,
    thr_ebrake = 1,
    nose_guard = 1,
    nose_target = 38.0,
    cur_mkey = nil :: string?, -- identity key of the car the player is in (not saved)
    legacy_front_grip = nil :: number?, -- old global value, only used to clean it from cars (not saved)
    menu_key = "F5",
    menu_pad = 1,
    tune_key = "F6",
    tune_pad = 2,
    slider_overrides = {} :: { [string]: { [string]: number } },
    speed_unit = 0, -- speedometer units: 0 = MPH, 1 = KM/H
    speedo = true, -- show Driftify's speedometer HUD card (Options toggle)
    drift_meter = true, -- show Driftify's Drift Combo HUD card (Options toggle)
    hud_full = true, -- ON: full drift HUD (slip bar, target, nose/travel, assist); OFF: regular card
    -- Global custom drivetrain switch (Options toggle). OFF = stock gearbox;
    -- also auto-paused while Kerosene's drivetrain is active.
    drive_enabled = true,
    menu_keys = { "F5", "F6", "F8", "F9", "HOME", "INSERT", "END" } :: { string },
    menu_pads = {
        { label = "LB+Right", pad = { "LB", "DPAD_RIGHT" } },
        { label = "LB+Left", pad = { "LB", "DPAD_LEFT" } },
        { label = "RB+Left", pad = { "RB", "DPAD_LEFT" } },
        { label = "RB+Right", pad = { "RB", "DPAD_RIGHT" } },
        { label = "LS+RS", pad = { "LS", "RS" } },
    } :: { { label: string, pad: { string } } },
    -- Rebindable Manual-mode gear shift keys / pad buttons (Transmission submenu).
    shift_up_key = "E",
    shift_down_key = "Q",
    shift_keys = {
        "E", "Q", "R", "T", "G", "Y", "H", "J", "U",
        "PAGEUP", "PAGEDOWN", "UP", "DOWN", "NUMPAD8", "NUMPAD2",
    } :: { string },
    shift_up_pad = 1,
    shift_down_pad = 2,
    shift_pads = {
        { label = "D-Pad Up", pad = "DPAD_UP" },
        { label = "D-Pad Down", pad = "DPAD_DOWN" },
        { label = "D-Pad Left", pad = "DPAD_LEFT" },
        { label = "D-Pad Right", pad = "DPAD_RIGHT" },
        { label = "LB", pad = "LB" },
        { label = "RB", pad = "RB" },
        { label = "A", pad = "A" },
        { label = "B", pad = "B" },
        { label = "X", pad = "X" },
        { label = "Y", pad = "Y" },
        { label = "LS", pad = "LS" },
        { label = "RS", pad = "RS" },
    } :: { { label: string, pad: string } },
    wallet_cache = nil :: number?,
    shop_scan = { vk = nil :: string?, idx = 1, at = 0.0, live = {} :: { [string]: number } },
    menu_key_cache = nil :: any,
    shop_price_sig = nil :: string?,
}

CFG.setup_overlay_ui = function()
    local okd, draw = pcall(require, "ui_kit_draw")
    if not (okd and type(draw) == "table" and type(draw.use) == "function"
        and type(draw.text) == "function" and type(draw.backend) == "function"
        and type(draw.state) == "table") then
        return
    end
    local ui_api = (vise :: any).ui
    if type(ui_api) ~= "table" or type(ui_api.available) ~= "function"
        or type(ui_api.on_hud) ~= "function" or type(ui_api.draw_text_px) ~= "function" then
        return
    end
    local oka, avail = pcall(ui_api.available)
    if not (oka and avail == true) then
        return
    end
    local state = draw.state
    local orig_text = draw.text
    local function patched_text(text: string, x: number, y: number, opts: any)
        if draw.backend() ~= "overlay" then
            return orig_text(text, x, y, opts)
        end
        local o = opts or {}
        local size = o.size or 24
        local face = o.face or o.bold
        local weight = 0
        if face == "heavy" then
            weight = 2
        elseif face == "bold" or face == "condensed" or face == true then
            weight = 1
        end
        local sy = (state.screen_h or 1080) / 1080
        local size_px = size * sy
        local overlay = state.overlay
        local before = #overlay
        local w, h = orig_text(text, x, y, opts)
        if draw.backend() == "overlay" then
            for i = before + 1, #overlay do
                local e = overlay[i]
                if type(e) == "table" and e[1] == "text" then
                    e[1] = "dtext"
                    e[9] = size_px
                    e[10] = weight
                end
            end
        end
        return w, h
    end
    local orig_backdrop = draw.backdrop
    local function patched_backdrop(x: number, y: number, w: number, h: number, name: any)
        if draw.backend() ~= "overlay" then
            return orig_backdrop(x, y, w, h, name)
        end
        local sx = (state.screen_w or 1920) / (state.width or 1920)
        local sy = (state.screen_h or 1080) / 1080
        local px, py, pw, ph = x * sx, y * sy, w * sx, h * sy
        if not (pw > 0 and ph > 0 and px == px and py == py and pw == pw and ph == ph) then
            return
        end
        local alert = name == "alert_backdrop"
        local r, g, b = (if alert then 34 / 255 else 44 / 255),
            (if alert then 50 / 255 else 27 / 255), (if alert then 82 / 255 else 58 / 255)
        local overlay = state.overlay
        if type(overlay) == "table" then
            table.insert(overlay, { "rect", px, py, pw, ph, r, g, b, 1, 0 })
        end
    end
    local orig_shadow = draw.shadow
    local function patched_shadow(x: number, y: number, w: number, h: number, spread: number, c: any)
        if draw.backend() == "overlay" then
            return
        end
        return orig_shadow(x, y, w, h, spread, c)
    end
    local ok_hud = pcall(ui_api.on_hud, function()
        if draw.backend() ~= "overlay" then
            return
        end
        local overlay = state.overlay
        if type(overlay) ~= "table" then
            return
        end
        for i = 1, #overlay do
            local e = overlay[i]
            if type(e) == "table" and e[1] == "dtext" then
                pcall(ui_api.draw_text_px, e[2], e[3], e[4], e[9], e[5], e[6], e[7], e[8], e[10], 0)
            end
        end
    end)
    if not ok_hud then
        return
    end
    draw.text = patched_text
    if type(orig_backdrop) == "function" then
        draw.backdrop = patched_backdrop
    end
    if type(orig_shadow) == "function" then
        draw.shadow = patched_shadow
    end
    draw.use("overlay")
    vise.log("[driftify] ui_kit overlay backend enabled (sized draw_text_px text, dark backdrop)")
end

local PRICES: { [string]: number } = {}
local SPENT = 0
local TIERS: { [string]: { [string]: number } } = {}
local STOCK: { [string]: { [string]: number } } = {}

-- The stock front traction bias (fTractionBias) of one specific car.
local function front_bias_stock(car_key: string?): number
    local st = if car_key ~= nil then STOCK[car_key] else nil
    local v = if st ~= nil then st["fTractionBias"] else nil
    if type(v) == "number" and v == v then
        return math.clamp(v, 0.0, 1.0)
    end
    return 0.5
end

-- Front traction bias saved for one specific car (0.00-1.00; no entry = that
-- car's stock bias). Full plugin range fTractionBias 0..1.
local function front_grip_of(car_key: string?): number
    if car_key == nil then
        return 0.5
    end
    local v = CFG.front_grips[car_key]
    if type(v) == "number" and v == v then
        return math.clamp(v, GRIP_SETS.front_min, GRIP_SETS.front_max)
    end
    return front_bias_stock(car_key)
end

local TIER_ROMAN: { string } = { "I", "II", "III" }
local SHOP_TAB_HASH = vise.joaat("driftify_shop")
local SHOP_SLOT: { [string]: number } = {}
local SHOP_ITEM: { [string]: { number } } = {}
local SHOP_ITEM_LEGACY: { [string]: { number } } = {}
local SHOP_NAME_LABEL: { [string]: { number } } = {}
local SHOP_ABOUT_LABEL: { [string]: { number } } = {}
local SHOP_LIST_HASH: { [string]: number } = {}
local SHOP_CAT_HASH: { [string]: number } = {}
for _, u in ipairs(UPGRADES) do
    SHOP_SLOT[u.id] = vise.joaat("driftify_slot_" .. u.id)
    SHOP_LIST_HASH[u.id] = vise.joaat("driftify_list_" .. u.id)
    SHOP_CAT_HASH[u.id] = vise.joaat("driftify_cat_" .. u.id)
    SHOP_ITEM[u.id] = {
        vise.joaat("driftify_" .. u.id .. ":t1"),
        vise.joaat("driftify_" .. u.id .. ":t2"),
        vise.joaat("driftify_" .. u.id .. ":t3"),
    }
    SHOP_ITEM_LEGACY[u.id] = {
        vise.joaat("driftify_part_" .. u.id .. "_t1"),
        vise.joaat("driftify_part_" .. u.id .. "_t2"),
        vise.joaat("driftify_part_" .. u.id .. "_t3"),
    }
    SHOP_NAME_LABEL[u.id] = {}
    SHOP_ABOUT_LABEL[u.id] = {}
    for t = 1, MAX_TIER do
        SHOP_NAME_LABEL[u.id][t] = vise.joaat("driftify_item_" .. u.id .. "_t" .. t .. "_name")
        SHOP_ABOUT_LABEL[u.id][t] = vise.joaat("driftify_item_" .. u.id .. "_t" .. t .. "_about")
    end
end
local shop_labels_done = false
local shop_elapsed = 0.0
local SHOP_POLL_SECONDS = 0.5
-- After a reset the game may still report removed shop items for a moment.
local shop_mute_until = 0.0

-- State of the car the player is currently in. Shop tiers are read from that
-- car's own mod slots, and F5-menu tiers are keyed per car (model + plate), so
-- two cars of the same model never share upgrades.
local CUR_VKEY: string? = nil
local CUR_MH: string? = nil
local CUR_TIERS: { [string]: number } = {}
local LAST_VEH: any = nil
local SHOP_COMMITTED: { [string]: { [string]: number } } = {}
local SHOP_WALLET_LAST = -1
local SHOP_WALLET_DROP_UNTIL = 0.0
local SHOP_PENDING_STABLE = 0
-- What was last written to each specific car (keyed by model + plate; so
-- leaving can restore stock and same-model cars never share state).
local APPLIED_TIERS: { [string]: { [string]: number } } = {}
-- Specific cars whose Drift Setup item was fitted by Driftify (removed on leave).
local DRIFT_ADDED: { [string]: boolean } = {}
local FD = { mult = {} :: { [string]: number }, target = {} :: { [string]: number },
             base = {} :: { [string]: number }, sliders = {} :: { [string]: { [string]: number } }, watch = 0.0 }

SLIDE.snap = function(d: any, v: any): number
    local lo, hi, st = d.min, d.max, d.step
    local x = math.clamp(tonumber(v) or d.default, lo, hi)
    x = math.clamp(math.floor((x - lo) / st + 0.5) * st + lo, lo, hi)
    return math.floor(x * 1000.0 + 0.5) / 1000.0
end

SLIDE.tier_value = function(d: any, tiers: { [string]: number }?): number
    local lvl = math.clamp(math.floor(if tiers ~= nil then (tiers[d.id] or 0) else 0), 0, MAX_TIER)
    if d.id == "drift_kit" or d.id == "rear_grip" then
        return lvl -- stage number = slider value (drift kit / rear grip bias)
    end
    local u = SLIDE.upgrades[d.id]
    local st = if u ~= nil and lvl > 0 then u.stages[lvl] else nil
    local v = if st ~= nil then st[d.key] else nil
    return if type(v) == "number" then v else d.default
end

SLIDE.override_of = function(car_key: string?, id: string): number?
    if car_key == nil then
        return nil
    end
    local ov = CFG.slider_overrides[car_key]
    local d = SLIDE.by_id[id]
    local v = if d ~= nil and type(ov) == "table" then (ov :: any)[id] else nil
    if type(v) == "number" and v == v then
        return SLIDE.snap(d, v)
    end
    return nil
end

SLIDE.value_of = function(car_key: string?, tiers: { [string]: number }?, d: any): number
    local ov = SLIDE.override_of(car_key, d.id)
    return if ov ~= nil then ov else SLIDE.tier_value(d, tiers)
end

SLIDE.has = function(car_key: string?): boolean
    local ov = if car_key ~= nil then CFG.slider_overrides[car_key] else nil
    if type(ov) ~= "table" then
        return false
    end
    for _, d in ipairs(SLIDE.defs) do
        if type((ov :: any)[d.id]) == "number" then
            return true
        end
    end
    return false
end

SLIDE.same = function(a: { [string]: number }?, b: { [string]: number }?): boolean
    for _, d in ipairs(SLIDE.defs) do
        local av = if a ~= nil then a[d.id] else nil
        local bv = if b ~= nil then b[d.id] else nil
        if av ~= bv then
            return false
        end
    end
    return true
end

SLIDE.copy = function(car_key: string?): { [string]: number }?
    if car_key == nil then
        return nil
    end
    local ov = CFG.slider_overrides[car_key]
    if type(ov) ~= "table" then
        return nil
    end
    local out: { [string]: number } = {}
    for _, d in ipairs(SLIDE.defs) do
        local v = (ov :: any)[d.id]
        if type(v) == "number" and v == v then
            out[d.id] = SLIDE.snap(d, v)
        end
    end
    return if next(out) ~= nil then out else nil
end

local function final_drive_mult_of(tiers: { [string]: number }, car_key: string?): number
    local ov = SLIDE.override_of(car_key, "final_drive")
    if ov ~= nil then
        return ov
    end
    local lvl = math.min(tiers.final_drive or 0, MAX_TIER)
    if lvl <= 0 then
        return 1.0
    end
    local u = SLIDE.upgrades.final_drive
    return if u ~= nil and lvl <= #u.stages then (u.stages[lvl].final_drive_mult or 1.0) else 1.0
end

local function top_speed_factor_of(tiers: { [string]: number }, car_key: string?): number
    local ov = SLIDE.override_of(car_key, "top_speed")
    if ov ~= nil then
        return math.clamp(1.0 + ov * 0.012, 0.01, 3.0)
    end
    local lvl = math.min(tiers.top_speed or 0, MAX_TIER)
    if lvl <= 0 then
        return 1.0
    end
    local u = SLIDE.upgrades.top_speed
    local pct = if u ~= nil and lvl <= #u.stages then (u.stages[lvl].top_speed_pct or 0.0) else 0.0
    return math.clamp(1.0 + pct * 0.012, 0.01, 3.0)
end

local CLUB_RANKS: { { name: string, at: number, reward: number, desc: string } } = {
    { name = "Nobody", at = 0, reward = 0, desc = "Brand-new drifter - no title yet." },
    { name = "Sideways Seedling", at = 100000, reward = 20000,
      desc = "Brand-new drifter, still learning the clutch kick." },
    { name = "Smoke Sprout", at = 250000, reward = 50000,
      desc = "Linking basic slides and leaving a little tire smoke." },
    { name = "Apex Alchemist", at = 500000, reward = 100000,
      desc = "Turning corners into controlled chaos." },
    { name = "Clutch-Kick Virtuoso", at = 1000000, reward = 500000,
      desc = "Stylish, consistent, crowd-pleasing lines." },
    { name = "The Slide Sovereign", at = 2500000, reward = 1000000,
      desc = "Elite, effortless, and completely in command of the drift." },
}
local CLUB = { points = 0, rank = 1, best_combo = 0, earned = 0 }
local RUN = {
    banked = 0, combo = 0, combo_dist = 0.0, combo_time = 0.0, combo_mult = 1.0,
    combo_hold = 0.0, sample = 0.0, drifting = false, slip_hold = 0.0,
    angle_mult = 1.0, cur_slip = 0.0, peak_slip = 0.0, angle_sum = 0.0, angle_dist = 0.0,
    yaw_rate = 0.0, slip_rate = 0.0,
    crash_until = 0.0, crash_vkey = nil :: string?,
    last_body = nil :: number?, last_engine = nil :: number?,
    collision_clear = nil :: boolean?, -- nil = not sampled yet this car
    steer_dir = 0, steer_at = -99.0, feint_until = 0.0, intent_at = -99.0,
    quality = 0.0, last_slip = -1.0, last_speed = -1.0, fast_drop_at = -99.0,
    gap_reason = "", gap_from = 0.0, gap_logged = false,
    -- Trick layer state (manji chain, spin milestones, donuts).
    trick_mult = 1.0, trick_label = "", trick_until = 0.0,
    manji = 0, slide_sign = 0, slide_dist = 0.0,
    heading = nil :: number?, ssl = nil :: number?,
    spin_on = false, spin_at = -99.0, spin_acc = 0.0, spin_idx = 0,
    donut_t = 0.0, donut_yaw = 0.0, donut_rev = 0, donut_idle = 0.0,
    throttle = 0.0, handbrake = 0.0, steer = 0.0, grade = 0.0, speed = 0.0,
}
local SC = require("@/driftify_scoring")
SC.attach(RUN)
local Gearbox = require("@/drift/gearbox")
local Throttle = require("@/drift/throttle")
local Hud = require("@/drift/hud")
local DriftUI = require("@/drift/ui")
local Sliders = require("@/drift/sliders")
local Teleport = require("@/drift/teleport")
local club_elapsed = 0.0

-- Drift HUD panel: live combo while sliding, then the banked / rank-up summary.
-- It is drawn with ui_kit script sprites (the same way as the F5 page) and posts
-- NO game HUD message or toast, so it never takes or blocks the player's input.
local HUD = {
    banner_until = 0.0, banner_title = "", banner_value = "", banner_lines = {},
    speed_next = 0.0, speed_shown = false,
    speed_val = "", speed_l1 = "", speed_l2 = "",
    drift_visible = false, drift_next = 0.0,
    drift_title = "", drift_value = "", drift_l1 = "", drift_l2 = "", drift_l3 = "",
    -- Full drift card payload (Options > Full drift HUD): slip vs target,
    -- nose/travel diagram (ssl, yaw), assist status; bucket values for change
    -- detection so the card only redraws when something visible changed.
    drift_full = false, drift_slip = -1.0, drift_target = 38.0, drift_state = 0,
    drift_rising = false, drift_ssl = 0.0, drift_yaw = 0.0, drift_assist = "",
    drift_slip_i = -1, drift_ssl_i = 0, drift_yaw_i = 0.0,
    -- Trick popup (top-centre, below the compass).
    trick_visible = false, trick_value = "",
    -- Startup / update notice card (top-centre Direct2D card, never blocks input).
    -- Loading progress is reported there, then "Driftify Loaded / Press F5 or
    -- LB+Right", then any pending update notification.
    notice_visible = false, notice_title = "", notice_value = "",
    notice_l1 = "", notice_l2 = "", notice_tone = "info", notice_progress = -1.0,
    -- HUD.sync bookkeeping: dirty is set only where a displayed field or a
    -- visibility flag changes, so the per-tick sync is a cheap early-out.
    dirty = true, sync_hidden = false, sync_busy = false,
}

-- Seconds since script load, advanced by vise.on_tick(dt). (The VISE Luau
-- sandbox has no os.time/os.clock, so confirmations use this clock.)
local clock = 0.0

local status_text = "Ready"
local loaded = false
local arm_id: string? = nil
local arm_until = 0.0
local last_veh_key: string? = nil
local current_model_hex: string? = nil
local stats_seen_key: string? = nil
local stats_elapsed = 0.0
local wallet_elapsed = 0.0
local game_control_off = false

-- Gameplay actions the game must ignore on every tick while the F5 menu is
local MENU_BLOCK_NAMES: { string } = {
    "INPUT_ATTACK", "INPUT_ATTACK2", "INPUT_AIM",
    "INPUT_MELEE_ATTACK_LIGHT", "INPUT_MELEE_ATTACK_HEAVY", "INPUT_MELEE_ATTACK_ALTERNATE", "INPUT_MELEE_BLOCK",
    "INPUT_RELOAD", "INPUT_OPEN_WHEEL_MENU", "INPUT_SELECT_WEAPON", "INPUT_DRAW_WEAPON",
    "INPUT_WEAPON_WHEEL_UD", "INPUT_WEAPON_WHEEL_LR", "INPUT_WEAPON_WHEEL_NEXT", "INPUT_WEAPON_WHEEL_PREV",
    "INPUT_SELECT_NEXT_WEAPON", "INPUT_SELECT_PREV_WEAPON", "INPUT_CHARACTER_WHEEL",
    "INPUT_VEH_ATTACK", "INPUT_VEH_ATTACK2", "INPUT_VEH_AIM",
    "INPUT_VEH_CAR_ATTACK", "INPUT_VEH_CAR_AIM",
    "INPUT_VEH_FLY_ATTACK", "INPUT_VEH_FLY_AIM", "INPUT_VEH_PLANE_ATTACK", "INPUT_VEH_BOAT_AIM", "INPUT_VEH_PLANE_AIM",
    "INPUT_VEH_PASSENGER_ATTACK", "INPUT_VEH_PASSENGER_AIM",
    "INPUT_VEH_SELECT_NEXT_WEAPON", "INPUT_VEH_SELECT_PREV_WEAPON",
    "INPUT_VEH_ACCELERATE", "INPUT_VEH_BRAKE", "INPUT_VEH_HANDBRAKE", "INPUT_VEH_HORN",
    "INPUT_VEH_MOVE_LR", "INPUT_VEH_MOVE_UD", "INPUT_VEH_MOVE_LEFT_ONLY", "INPUT_VEH_MOVE_RIGHT_ONLY",
    "INPUT_VEH_EXIT", "INPUT_ENTER", "INPUT_PHONE", "INPUT_SPECIAL_ABILITY",
    "INPUT_CONTEXT", "INPUT_CONTEXT_Y", "INPUT_CONTEXT_SECONDARY", "INPUT_COVER",
    "INPUT_MOVE_LR", "INPUT_MOVE_UD", "INPUT_MOVE_UP_ONLY", "INPUT_MOVE_DOWN_ONLY",
    "INPUT_MOVE_LEFT_ONLY", "INPUT_MOVE_RIGHT_ONLY", "INPUT_JUMP", "INPUT_SPRINT", "INPUT_DUCK",
}
local MENU_BLOCK_HASHES: { number } = {}
for _, nm in ipairs(MENU_BLOCK_NAMES) do
    MENU_BLOCK_HASHES[#MENU_BLOCK_HASHES + 1] = vise.joaat(nm)
end

-- Per-car mod-kit hash cache (refresh_stats), plus no other state: debug
-- tools and perf diagnostics were removed for the release build.
local DBG: { [string]: any } = {}

local label_buf = buffer.create(128)
local plate_buf = buffer.create(16)
local model_name_cache: { [string]: string } = {}

local page: any = nil
local list_drift: any = nil
local list_handling: any = nil
local list_stats: any = nil
local list_club: any = nil
local list_prices: any = nil

-- Small helpers

local function money(n: number): string
    local neg = n < 0
    local t = tostring(math.floor(math.abs(n)))
    local out = ""
    while #t > 3 do
        out = "," .. string.sub(t, -3) .. out
        t = string.sub(t, 1, #t - 3)
    end
    return (if neg then "-$" else "$") .. t .. out
end

local function fmt_opt(v: number?, spec: string?): string
    if v == nil then
        return "?"
    end
    return string.format(spec or "%.3f", v)
end

local function popup(title: string, body: string)
    vise.log("[driftify] POPUP " .. title .. ": " .. body)
end

local STATUS_ROW_MAX = 30

local function set_status(msg: string)
    status_text = msg
    local shown = if #msg > STATUS_ROW_MAX then string.sub(msg, 1, STATUS_ROW_MAX - 2) .. ".." else msg
    for _, lst in ipairs({ list_drift, list_handling }) do
        if lst ~= nil then
            local row = lst:get("status")
            if row ~= nil then
                row.text = shown
            end
        end
    end
    vise.log("[driftify] " .. msg)
end

UI.on_type_error = function()
    set_status("Not a number")
    popup("Driftify", "Not a number.")
end


-- Rows that use two-step confirmation: their badge switches to "Press again"
-- while armed, so the prompt is visible inside the menu itself.
local CONFIRM_ROW: { [string]: any } = {}
local CONFIRM_BACKUP: { [string]: any } = {}

local function confirm_row_reset(id: string)
    local badge = CONFIRM_BACKUP[id]
    local r = CONFIRM_ROW[id]
    if r ~= nil then
        r.badge = badge
    end
    local live = if CFG.options_menu ~= nil then CFG.options_menu:get(id) else nil
    if live ~= nil then
        live.badge = badge
    end
end

local function confirm_clear()
    if arm_id ~= nil then
        confirm_row_reset(arm_id)
        arm_id = nil
    end
end

-- Two-step confirmation for destructive/free actions (no modal alert).
-- Returns true when this call is the confirming second press.
local function confirm_arm(id: string, prompt: string): boolean
    if arm_id == id and clock <= arm_until then
        confirm_row_reset(id)
        arm_id = nil
        return true
    end
    confirm_clear()
    arm_id = id
    arm_until = clock + CONFIRM_SECONDS
    local r = CONFIRM_ROW[id]
    if r ~= nil then
        r.badge = "Press again"
    end
    local live = if CFG.options_menu ~= nil then CFG.options_menu:get(id) else nil
    if live ~= nil then
        live.badge = "Press again"
    end
    set_status("Confirm: " .. prompt)
    return false
end

-- Storage

local function save_cfg()
    pcall(vise.storage.set, CFG_KEY, {
        auto_apply = CFG.auto_apply, sticky = CFG.sticky,
        front_grip_unlocked = CFG.front_grip_unlocked,
        drivetrain_unlocked = CFG.drivetrain_unlocked,
        reverse_only_unlocked = CFG.reverse_only_unlocked,
        reverse_only = CFG.reverse_only,
        reverse_delay = CFG.reverse_delay,
        menu_key = CFG.menu_key, menu_pad = CFG.menu_pad,
        tune_key = CFG.tune_key, tune_pad = CFG.tune_pad,
        speed_unit = CFG.speed_unit, speedo = CFG.speedo, drift_meter = CFG.drift_meter,
        hud_full = CFG.hud_full,
        drive_enabled = CFG.drive_enabled,
        shift_up_key = CFG.shift_up_key, shift_down_key = CFG.shift_down_key,
        shift_up_pad = CFG.shift_up_pad, shift_down_pad = CFG.shift_down_pad,
        drift_gear_ctrl = CFG.drift_gear_ctrl, drift_up_rpm = CFG.drift_up_rpm,
        drift_down_rpm = CFG.drift_down_rpm, drift_angle_cap = CFG.drift_angle_cap,
        slider_interval = CFG.slider_interval,
        thr_assist = CFG.thr_assist, thr_curve = CFG.thr_curve, thr_slope = CFG.thr_slope,
        thr_ebrake = CFG.thr_ebrake, nose_guard = CFG.nose_guard, nose_target = CFG.nose_target,
    })
end

local function load_cfg()
    local ok, v = pcall(vise.storage.get, CFG_KEY)
    if not ok or type(v) ~= "table" then
        return
    end
    local t = v :: any
    if type(t.auto_apply) == "boolean" then
        CFG.auto_apply = t.auto_apply
    end
    if type(t.sticky) == "boolean" then
        CFG.sticky = t.sticky
    end
    if type(t.front_bias) == "number" and t.front_bias == t.front_bias then
        if math.clamp(math.floor(t.front_bias), 0, 3) > 0 then
            CFG.front_grip_unlocked = true
        end
    end
    if type(t.front_grip) == "number" and t.front_grip == t.front_grip and t.front_grip > GRIP_SETS.front_min then
        CFG.front_grip_unlocked = true
        -- Remember the old global value for this session only: if a car still
        -- carries it in memory from before the per-car change, entry restores
        -- that car's stock bias (one-time cleanup, never re-applied to anyone).
        CFG.legacy_front_grip = math.clamp(t.front_grip, GRIP_SETS.front_min, GRIP_SETS.front_max)
    end
    if type(t.front_grip_unlocked) == "boolean" then
        CFG.front_grip_unlocked = t.front_grip_unlocked
    end
    if type(t.drivetrain_unlocked) == "boolean" then
        CFG.drivetrain_unlocked = t.drivetrain_unlocked
    end
    if type(t.reverse_only_unlocked) == "boolean" then
        CFG.reverse_only_unlocked = t.reverse_only_unlocked
    end
    if type(t.reverse_only) == "boolean" then
        CFG.reverse_only = t.reverse_only
    elseif CFG.reverse_only_unlocked then
        CFG.reverse_only = true
    end
    if type(t.reverse_delay) == "number" and t.reverse_delay == t.reverse_delay then
        CFG.reverse_delay = math.clamp(t.reverse_delay, 0.0, 5.0)
    end
    if type(t.menu_key) == "string" then
        for _, k in ipairs(CFG.menu_keys) do
            if k == t.menu_key then
                CFG.menu_key = k
                break
            end
        end
    end
    if type(t.menu_pad) == "number" and t.menu_pad == t.menu_pad then
        CFG.menu_pad = math.clamp(math.floor(t.menu_pad), 1, #CFG.menu_pads)
    end
    if type(t.tune_key) == "string" then
        for _, k in ipairs(CFG.menu_keys) do
            if k == t.tune_key then
                CFG.tune_key = k
                break
            end
        end
    end
    if type(t.tune_pad) == "number" and t.tune_pad == t.tune_pad then
        CFG.tune_pad = math.clamp(math.floor(t.tune_pad), 1, #CFG.menu_pads)
    end
    if CFG.tune_key == CFG.menu_key then
        for _, k in ipairs(CFG.menu_keys) do
            if k ~= CFG.menu_key then
                CFG.tune_key = k
                break
            end
        end
    end
    if CFG.tune_pad == CFG.menu_pad then
        CFG.tune_pad = (CFG.menu_pad % #CFG.menu_pads) + 1
    end
    if type(t.speed_unit) == "number" then
        CFG.speed_unit = if t.speed_unit == 1 then 1 else 0
    end
    if type(t.speedo) == "boolean" then
        CFG.speedo = t.speedo
    end
    if type(t.drift_meter) == "boolean" then
        CFG.drift_meter = t.drift_meter
    end
    if type(t.hud_full) == "boolean" then
        CFG.hud_full = t.hud_full
    end
    if type(t.drive_enabled) == "boolean" then
        CFG.drive_enabled = t.drive_enabled
    end
    if type(t.drift_gear_ctrl) == "number" and t.drift_gear_ctrl == t.drift_gear_ctrl then
        CFG.drift_gear_ctrl = math.clamp(math.floor(t.drift_gear_ctrl), 0, 2)
    end
    if type(t.drift_up_rpm) == "number" and t.drift_up_rpm == t.drift_up_rpm then
        CFG.drift_up_rpm = math.clamp(t.drift_up_rpm, 1000.0, 12000.0)
    end
    if type(t.drift_down_rpm) == "number" and t.drift_down_rpm == t.drift_down_rpm then
        CFG.drift_down_rpm = math.clamp(t.drift_down_rpm, 0.0, 12000.0)
    end
    if type(t.drift_angle_cap) == "number" and t.drift_angle_cap == t.drift_angle_cap then
        CFG.drift_angle_cap = math.clamp(t.drift_angle_cap, 1.0, 90.0)
    end
    if type(t.thr_assist) == "number" and t.thr_assist == t.thr_assist then
        CFG.thr_assist = math.clamp(math.floor(t.thr_assist), 0, 2)
    end
    if type(t.thr_curve) == "number" and t.thr_curve == t.thr_curve then
        CFG.thr_curve = math.clamp(t.thr_curve, 1.0, 3.0)
    end
    if type(t.thr_slope) == "number" and t.thr_slope == t.thr_slope then
        CFG.thr_slope = math.clamp(t.thr_slope, 0.0, 1.0)
    end
    if type(t.thr_ebrake) == "number" and t.thr_ebrake == t.thr_ebrake then
        CFG.thr_ebrake = if t.thr_ebrake ~= 0 then 1 else 0
    end
    if type(t.nose_guard) == "number" and t.nose_guard == t.nose_guard then
        CFG.nose_guard = math.clamp(math.floor(t.nose_guard), 0, 3)
    end
    if type(t.nose_target) == "number" and t.nose_target == t.nose_target then
        CFG.nose_target = math.clamp(t.nose_target, 15.0, 80.0)
    end
    if type(t.slider_interval) == "number" and t.slider_interval == t.slider_interval then
        local iv = math.floor(t.slider_interval + 0.5)
        CFG.slider_interval = if iv == 1 or iv == 5 or iv == 10 or iv == 25 or iv == 50 or iv == 100 then iv else 5
    end
    -- Manual gear-shift bindings (keyboard + controller), must stay distinct.
    local up_key_ok = false
    if type(t.shift_up_key) == "string" then
        for _, k in ipairs(CFG.shift_keys) do
            if k == t.shift_up_key then
                CFG.shift_up_key = k
                up_key_ok = true
                break
            end
        end
    end
    if type(t.shift_down_key) == "string" then
        for _, k in ipairs(CFG.shift_keys) do
            if k == t.shift_down_key and k ~= CFG.shift_up_key then
                CFG.shift_down_key = k
                break
            end
        end
    end
    if CFG.shift_up_key == CFG.shift_down_key then
        for _, k in ipairs(CFG.shift_keys) do
            if k ~= CFG.shift_up_key then
                CFG.shift_down_key = k
                break
            end
        end
    end
    if type(t.shift_up_pad) == "number" and t.shift_up_pad == t.shift_up_pad then
        CFG.shift_up_pad = math.clamp(math.floor(t.shift_up_pad), 1, #CFG.shift_pads)
    end
    if type(t.shift_down_pad) == "number" and t.shift_down_pad == t.shift_down_pad then
        CFG.shift_down_pad = math.clamp(math.floor(t.shift_down_pad), 1, #CFG.shift_pads)
    end
    if CFG.shift_up_pad == CFG.shift_down_pad then
        CFG.shift_down_pad = if CFG.shift_up_pad == 2 then 1 else 2
    end
end

-- Drift Club state ---------------------------------------------------------------

local function save_club()
    pcall(vise.storage.set, CLUB_KEY, {
        points = CLUB.points, rank = CLUB.rank, best_combo = CLUB.best_combo, earned = CLUB.earned,
    })
end

local function load_club()
    local ok, v = pcall(vise.storage.get, CLUB_KEY)
    if not ok or type(v) ~= "table" then
        return
    end
    local t = v :: any
    if type(t.points) == "number" and t.points == t.points then CLUB.points = math.max(0, math.floor(t.points)) end
    -- Rank is derived from career points so an older save (or a changed rank
    -- ladder) always lands on the right title.
    CLUB.rank = 1
    while CLUB.rank < #CLUB_RANKS and CLUB.points >= CLUB_RANKS[CLUB.rank + 1].at do
        CLUB.rank += 1
    end
    if type(t.best_combo) == "number" and t.best_combo == t.best_combo then CLUB.best_combo = math.max(0, math.floor(t.best_combo)) end
    if type(t.earned) == "number" and t.earned == t.earned then CLUB.earned = math.max(0, math.floor(t.earned)) end
end

local function club_rank_name(): string
    local r = CLUB_RANKS[math.clamp(CLUB.rank, 1, #CLUB_RANKS)]
    return r.name
end

-- Shows a short summary in the Drift HUD card (Direct2D, never a game HUD
-- message / toast, so player input keeps working while it is visible).
local function drift_banner(title: string, value: string, lines: { string }, seconds: number)
    HUD.banner_title, HUD.banner_value, HUD.banner_lines = title, value, lines
    HUD.banner_until = clock + seconds
end

local function bank_combo()
    local pts = math.floor(RUN.combo)
    local dist = RUN.combo_dist
    local mult = RUN.combo_mult
    local peak = RUN.peak_slip
    local avg = if RUN.angle_dist > 0.0 then RUN.angle_sum / RUN.angle_dist else 0.0
    SC.clear_combo()
    if pts <= 0 or dist < SC.cfg.min_bank_m then
        return
    end
    RUN.banked += pts
    CLUB.points += pts
    if pts > CLUB.best_combo then CLUB.best_combo = pts end
    local ranked_reward = 0
    while CLUB.rank < #CLUB_RANKS and CLUB.points >= CLUB_RANKS[CLUB.rank + 1].at do
        CLUB.rank += 1
        local r = CLUB_RANKS[CLUB.rank]
        if r.reward > 0 then
            local ok, v = pcall(vise.native.call, "VISE::_ADD_CASH", "u32,i64->i64", WALLET, r.reward)
            if ok and type(v) == "number" then
                CLUB.earned += r.reward
                ranked_reward += r.reward
                CFG.wallet_cache = v
                if v >= 0 then SHOP_WALLET_LAST = v end
            end
            vise.log(string.format("[driftify] CLUB RANK %d %s bonus=%d wallet=%s", CLUB.rank, r.name, r.reward, tostring(v)))
        end
    end
    save_club()
    vise.log(string.format("[driftify] DRIFT BANK +%d pts dist=%.1fm mult=%.1f peak=%.0f avg=%.0f career=%d", pts, dist, mult, peak, avg, CLUB.points))
    if ranked_reward > 0 then
        local r = CLUB_RANKS[CLUB.rank]
        local nxt = CLUB_RANKS[CLUB.rank + 1]
        local tail = if nxt ~= nil
            then string.format("Next: %d pts to %s (+%s)", math.max(0, nxt.at - CLUB.points), nxt.name, money(nxt.reward))
            else "Max rank reached"
        drift_banner(string.format("RANK UP: %s", string.upper(r.name)), "+" .. money(ranked_reward), {
            string.format("%.0f m slide  |  x%.1f  |  Peak %.0f deg", dist, mult, peak),
            string.format("Avg %.0f deg  |  +%d pts", avg, pts),
            tail,
        }, 4.0)
        set_status(string.format("Rank up: %s +%s", r.name, money(ranked_reward)))
    else
        drift_banner("DRIFT BANKED", string.format("+%d PTS", pts), {
            string.format("%.0f m slide  |  x%.1f  |  Peak %.0f deg", dist, mult, peak),
            string.format("Avg %.0f deg  |  Career: %d pts  |  Best: %d pts", avg, CLUB.points, CLUB.best_combo),
        }, 3.0)
        set_status(string.format("Banked +%d pts (%.0f m, x%.1f, %.0f deg avg)", pts, dist, mult, avg))
    end
end

local function save_prices()
    pcall(vise.storage.set, PRICES_KEY, { prices = PRICES, spent = SPENT })
end

local function load_prices()
    local ok, v = pcall(vise.storage.get, PRICES_KEY)
    if not ok or type(v) ~= "table" then
        return
    end
    local t = v :: any
    if type(t.prices) == "table" then
        for k, pv in pairs(t.prices :: any) do
            if type(k) == "string" and type(pv) == "number" and pv == pv then
                PRICES[k] = math.clamp(math.floor(pv), 0, MAX_PRICE)
            end
        end
        -- Old single "Tire & Traction" price becomes the base price for both
        -- split traction upgrades unless a newer price is already saved.
        local legacy_price = (t.prices :: any).tire_grip
        if type(legacy_price) == "number" and legacy_price == legacy_price then
            local lp = math.clamp(math.floor(legacy_price), 0, MAX_PRICE)
            if (t.prices :: any).low_traction == nil and PRICES.low_traction == nil then
                PRICES.low_traction = lp
            end
            if (t.prices :: any).high_traction == nil and PRICES.high_traction == nil then
                PRICES.high_traction = lp
            end
        end
        PRICES.tire_grip = nil
    end
    if type(t.spent) == "number" and t.spent == t.spent then
        SPENT = math.max(0, math.floor(t.spent))
    end
end

local function save_tiers()
    local ok, err = pcall(vise.storage.set, TIERS_KEY, { cars = TIERS, front_grips = CFG.front_grips,
        slider_overrides = CFG.slider_overrides,
        drive_layouts = CFG.drive_layouts,
        drive_modes = CFG.drive_modes, drive_up_rpms = CFG.drive_up_rpms, drive_down_rpms = CFG.drive_down_rpms })
    if not ok then
        vise.log(string.format("[driftify] SAVE TIERS failed: %s", tostring(err)))
    end
end

local function load_tiers()
    local ok, v = pcall(vise.storage.get, TIERS_KEY)
    if not ok or type(v) ~= "table" then
        return
    end
    local t = v :: any
    if type(t.cars) == "table" then
        for car_key, levels in pairs(t.cars :: any) do
            if type(car_key) == "string" and type(levels) == "table" then
                local clean: { [string]: number } = {}
                local legacy_traction = 0
                for id, lvl in pairs(levels :: any) do
                    if type(id) == "string" and type(lvl) == "number" and lvl == lvl then
                        local lv = math.clamp(math.floor(lvl), 0, MAX_TIER)
                        if id == "tire_grip" then
                            legacy_traction = lv
                        elseif UPGRADE_IDS[id] == true then
                            -- Drop tiers for upgrades that no longer exist.
                            clean[id] = lv
                        end
                    end
                end
                if legacy_traction > 0 then
                    clean.low_traction = math.max(clean.low_traction or 0, legacy_traction)
                    clean.high_traction = math.max(clean.high_traction or 0, legacy_traction)
                end
                if next(clean) ~= nil then
                    TIERS[car_key] = clean
                end
            end
        end
    end
    -- Per-car Front Grip (front traction bias) values, same specific-car keys.
    if type(t.front_grips) == "table" then
        for car_key, fv in pairs(t.front_grips :: any) do
            if type(car_key) == "string" and type(fv) == "number" and fv == fv then
                CFG.front_grips[car_key] = math.clamp(fv, GRIP_SETS.front_min, GRIP_SETS.front_max)
            end
        end
    end
    if type(t.slider_overrides) == "table" then
        for car_key, ov in pairs(t.slider_overrides :: any) do
            if type(car_key) == "string" and type(ov) == "table" then
                local clean: { [string]: number } = {}
                for id, sv in pairs(ov :: any) do
                    local d = if type(id) == "string" then SLIDE.by_id[id] else nil
                    if d ~= nil and type(sv) == "number" and sv == sv then
                        clean[id] = SLIDE.snap(d, sv)
                    end
                end
                if next(clean) ~= nil then
                    CFG.slider_overrides[car_key] = clean
                end
            end
        end
    end
    -- Per-car Drivetrain layout overrides (front share 0.0 RWD / 0.5 AWD / 1.0 FWD).
    if type(t.drive_layouts) == "table" then
        for car_key, dv in pairs(t.drive_layouts :: any) do
            if type(car_key) == "string" and type(dv) == "number" and dv == dv then
                CFG.drive_layouts[car_key] = math.clamp(dv, 0.0, 1.0)
            end
        end
    end
    -- Per-car transmission mode (0 Stock, 1 Driftify Auto, 2 Manual).
    if type(t.drive_modes) == "table" then
        for car_key, mv in pairs(t.drive_modes :: any) do
            if type(car_key) == "string" and type(mv) == "number" and mv == mv then
                CFG.drive_modes[car_key] = math.clamp(math.floor(mv), 0, 2)
            end
        end
    end
    -- Per-car Driftify Auto shift thresholds.
    if type(t.drive_up_rpms) == "table" then
        for car_key, rv in pairs(t.drive_up_rpms :: any) do
            if type(car_key) == "string" and type(rv) == "number" and rv == rv then
                CFG.drive_up_rpms[car_key] = math.clamp(math.floor(rv / 100 + 0.5) * 100, 1000, 12000)
            end
        end
    end
    if type(t.drive_down_rpms) == "table" then
        for car_key, rv in pairs(t.drive_down_rpms :: any) do
            if type(car_key) == "string" and type(rv) == "number" and rv == rv then
                CFG.drive_down_rpms[car_key] = math.clamp(math.floor(rv / 100 + 0.5) * 100, 0, 12000)
            end
        end
    end
end

local function save_stock()
    pcall(vise.storage.set, STOCK_KEY, { cars = STOCK })
end

local function load_stock()
    local ok, v = pcall(vise.storage.get, STOCK_KEY)
    if not ok or type(v) ~= "table" then
        return
    end
    local t = v :: any
    if type(t.cars) ~= "table" then
        return
    end
    for car_key, fields in pairs(t.cars :: any) do
        if type(car_key) == "string" and type(fields) == "table" then
            local clean: { [string]: number } = {}
            for field, num in pairs(fields :: any) do
                if type(field) == "string" and type(num) == "number" and num == num then
                    clean[field] = num
                end
            end
            STOCK[car_key] = clean
        end
    end
end

-- Pricing

local function base_cost_of(id: string): number
    local v = PRICES[id]
    if type(v) == "number" and v == v then
        return math.clamp(math.floor(v), 0, MAX_PRICE)
    end
    return PRICE_DEFAULTS[id] or 0
end

local function stage_cost(id: string, stage: number): number
    local base = base_cost_of(id)
    if base <= 0 or stage < 1 or stage > MAX_TIER then
        return 0
    end
    return math.floor(base * (STAGE_MULT[stage] or 1.0))
end

local function stage_badge(id: string, stage: number): string
    local c = stage_cost(id, stage)
    return if c > 0 then money(c) else "Free"
end

local function has_tiers(t: { [string]: number }?): boolean
    if t == nil then
        return false
    end
    for _, u in ipairs(UPGRADES) do
        if (t[u.id] or 0) > 0 then
            return true
        end
    end
    return false
end

local function same_tiers(a: { [string]: number }?, b: { [string]: number }?): boolean
    for _, u in ipairs(UPGRADES) do
        local av = if a ~= nil then (a[u.id] or 0) else 0
        local bv = if b ~= nil then (b[u.id] or 0) else 0
        if av ~= bv then
            return false
        end
    end
    return true
end

local function copy_tiers(t: { [string]: number }?): { [string]: number }
    local out: { [string]: number } = {}
    if t ~= nil then
        for _, u in ipairs(UPGRADES) do
            local v = t[u.id] or 0
            if v > 0 then
                out[u.id] = v
            end
        end
    end
    return out
end

local function tier_change_tag(a: { [string]: number }?, b: { [string]: number }?): string
    local parts: { string } = {}
    for _, u in ipairs(UPGRADES) do
        local av = if a ~= nil then (a[u.id] or 0) else 0
        local bv = if b ~= nil then (b[u.id] or 0) else 0
        if av ~= bv then
            table.insert(parts, string.format("%s=%d", u.id, bv))
        end
    end
    return if #parts == 0 then "sync" else table.concat(parts, ",")
end

local function total_tiers(tiers: { [string]: number }): number
    local n = 0
    for _, u in ipairs(UPGRADES) do
        n += tiers[u.id] or 0
    end
    return n
end

local function stock_num(stock: { [string]: number }?, field: string, fallback: number): number
    if stock ~= nil then
        local v = stock[field]
        if type(v) == "number" and v == v then
            return v
        end
    end
    return fallback
end

-- Builds the absolute profile for one specific car from its own stock capture,
-- per-car Front Grip value and tiers.
local function profile_from_tiers(car_key: string?, model_hex: string?, tiers: { [string]: number }, no_options: boolean?): { [string]: any }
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
                    or k == "steer_mult" then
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
    return {
        drift_item = p.drift_item == true,
        reduce_grip = p.reduce_grip == true,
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

local function summary_of(profile: { [string]: any }): string
    return string.format(
        "power=%.2fx speed%%=%.0f maxvel=%.1f trac=%.1f tbias=%.3f bias=%.2f drive=%.2f brake=%.2f hb=%.2f deform=%.2f tire=x%.2f front=x%.2f rear=x%.2f grip=%s kit=%s",
        profile.power, profile.top_speed_pct, profile.max_flat_vel,
        profile.low_speed_traction, profile.traction_bias, profile.drive_bias, profile.final_drive,
        profile.brake_force, profile.handbrake_force, profile.deform_scale,
        profile.grip_mult or 1.0, profile.front_grip_mult or 1.0, profile.rear_grip_mult or 1.0,
        tostring(profile.reduce_grip), tostring(profile.drift_item)
    )
end

-- Game natives (called inside vise.on_tick / UI callbacks pumped by it)

local function get_current_vehicle(): any?
    if not vise.native.available() then
        return nil
    end
    local ok_ped, ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if not ok_ped or not vise.native.handle_valid(ped) then
        return nil
    end
    local ok_veh, veh = pcall(vise.native.call, "PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
    if not ok_veh or not vise.native.handle_valid(veh) then
        return nil
    end
    local ok_ex, exists = pcall(vise.native.call, "ENTITY::DOES_ENTITY_EXIST", "h->b", veh)
    if ok_ex and exists == true then
        return veh
    end
    return nil
end

local function veh_key(veh: any): string
    return tostring(veh)
end

local function get_model_hex(veh: any): string?
    local ok, h = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", veh)
    if ok and type(h) == "string" and h ~= "" then
        return h
    end
    return nil
end

-- License plate text of this vehicle (stable across sessions for owned cars),
-- or nil when it cannot be read.
local function plate_of(veh: any): string?
    if not vise.native.available() then
        return nil
    end
    local ok, n = pcall(vise.native.call, "VISE::_GET_VEHICLE_PLATE_TEXT", "h,buf,i32->i32", veh, plate_buf, 16)
    if ok and type(n) == "number" and n > 0 and n < 16 then
        local s = buffer.readstring(plate_buf, 0, n)
        if s ~= "" then
            return s
        end
    end
    return nil
end

local function hex_text(s: string): string
    local out: { string } = {}
    for i = 1, #s do
        out[i] = string.format("%02X", string.byte(s, i))
    end
    return table.concat(out)
end

local function menu_key(veh: any, mh: string): string
    local vk = veh_key(veh)
    local cache = CFG.menu_key_cache
    if cache ~= nil and cache.vk == vk and cache.mh == mh and cache.plate then
        return cache.key
    end
    local plate = plate_of(veh)
    if plate ~= nil then
        local key = mh .. "|" .. plate
        CFG.menu_key_cache = { vk = vk, mh = mh, key = key, plate = true }
        return key
    end
    -- Kerosene-spawned cars have no readable plate for the first moments.
    -- Keep the fallback ASCII-safe and do not cache it as final, so the next
    -- call retries the plate lookup and storage always receives valid text.
    return mh .. "|@h" .. hex_text(vk)
end

local function resolve_text_label(label_hash: number): string?
    if label_hash == 0 then
        return nil
    end
    local ok, n = pcall(vise.native.call, "VISE::_GET_TEXT_LABEL", "u32,buf,i32->i32", label_hash, label_buf, 128)
    if ok and type(n) == "number" and n > 0 and n < 128 then
        return buffer.readstring(label_buf, 0, n)
    end
    return nil
end

local function vehicle_display_name(model_hex: string?): string
    if model_hex == nil or model_hex == "" then
        return "?"
    end
    local cached = model_name_cache[model_hex]
    if cached ~= nil then
        return cached
    end
    local ok, label_hash = pcall(vise.native.call, "VEHICLE::GET_DISPLAY_NAME_FROM_VEHICLE_MODEL", "u64->u32", model_hex)
    if ok and type(label_hash) == "number" and label_hash ~= 0 then
        local text = resolve_text_label(label_hash)
        if text ~= nil and text ~= "" then
            model_name_cache[model_hex] = text
            return text
        end
    end
    model_name_cache[model_hex] = model_hex
    return model_hex
end

local function wallet_balance(): number
    if not vise.native.available() then
        return -1
    end
    local ok, v = pcall(vise.native.call, "VISE::_ADD_CASH", "u32,i64->i64", WALLET, 0)
    if ok and type(v) == "number" and v >= 0 then
        CFG.wallet_cache = v
        return v
    end
    return -1
end

CFG.wallet_cached = function(): number
    if CFG.wallet_cache ~= nil and CFG.wallet_cache >= 0 then
        return CFG.wallet_cache
    end
    return wallet_balance()
end

-- Driftify core bridge (packages/driftify/plugins/driftify-core.asi)
local CORE = {
    seq = 0,
    pending = {} :: { [number]: any },
    disabled = false,
    warned = false,
    calls = 0,
}

local function core_on_response(payload: any)
    if type(payload) == "table" and type(payload.id) == "number" then
        CORE.pending[payload.id] = payload
    end
end

do
    local ev = (vise :: any).events
    if type(ev) == "table" and type(ev.on) == "function" then
        pcall(ev.on, "driftify:rpc_res", core_on_response)
    end
end

-- 16-byte entity handle -> 32 hex chars (lo 8 bytes then hi 8 bytes).
-- Cached per handle string: handles are stable per vehicle instance.
local core_hex_cache: { [any]: string } = {}
local function handle_hex(veh: any): string?
    if type(veh) ~= "string" or #veh ~= 16 then
        return nil
    end
    local cached = core_hex_cache[veh]
    if cached ~= nil then
        return cached
    end
    local out: { string } = {}
    for i = 1, 16 do
        out[i] = string.format("%02x", string.byte(veh, i))
    end
    local hex = table.concat(out)
    core_hex_cache[veh] = hex
    return hex
end

local function core_call(op: string, req: { [string]: any }): { [string]: any }?
    if CORE.disabled then
        return nil
    end
    local ev = (vise :: any).events
    if type(ev) ~= "table" or type(ev.emit) ~= "function" then
        CORE.disabled = true
        return nil
    end
    CORE.seq += 1
    local id = CORE.seq
    req.id = id
    req.op = op
    local ok_emit = pcall(ev.emit, "driftify:rpc", req)
    local res = CORE.pending[id]
    CORE.pending[id] = nil
    if ok_emit and type(res) == "table" then
        CORE.calls += 1
        return res
    end
    if not CORE.warned then
        CORE.warned = true
        vise.log("[driftify] driftify-core plugin did not answer (packages/driftify/plugins/driftify-core.asi missing or not loaded); handling edits unavailable this session")
    end
    CORE.disabled = true
    return nil
end

local function field_hash(name: string): number
    local h = FIELD_HASH[name]
    if h == nil then
        h = vise.joaat(name)
        FIELD_HASH[name] = h
    end
    return h
end

local function get_handling(veh: any, field: string): number?
    local h = handle_hex(veh)
    if h == nil then
        return nil
    end
    local res = core_call("get", { h = h, f = field_hash(field) })
    if res ~= nil and res.ok == 1 and type(res.v) == "number" and res.v == res.v then
        return res.v
    end
    return nil
end

local function set_handling(veh: any, field: string, value: number): boolean
    if value ~= value or value == math.huge or value == -math.huge then
        return false
    end
    local h = handle_hex(veh)
    if h == nil then
        return false
    end
    local res = core_call("set", { h = h, f = field_hash(field), v = value })
    return res ~= nil and res.ok == 1
end

-- Throttle assist writes the effective engine power multiplier through here.
Throttle.write = function(veh: any, value: number): boolean
    return set_handling(veh, "fCheatPowerIncrease", value)
end
-- Downhill handbrake softening writes / reads the handbrake force field.
Throttle.write_hb = function(veh: any, value: number): boolean
    return set_handling(veh, "fHandBrakeForce", value)
end
Throttle.read_hb = function(veh: any): number?
    return get_handling(veh, "fHandBrakeForce")
end

CFG.get_handling_many = function(veh: any, fields: { string }): { [string]: number }?
    local h = handle_hex(veh)
    if h == nil or #fields == 0 then
        return nil
    end
    local hs: { string } = {}
    for _, name in ipairs(fields) do
        table.insert(hs, tostring(field_hash(name)))
    end
    local res = core_call("get_many", { h = h, fs = table.concat(hs, ",") })
    if res == nil or res.ok ~= 1 or type(res.vs) ~= "table" or #res.vs < #fields then
        return nil
    end
    local out: { [string]: number } = {}
    for i, name in ipairs(fields) do
        local v = res.vs[i]
        if type(v) == "number" and v == v and v > -1.0e20 then
            out[name] = v
        end
    end
    return out
end

-- Batched handling write (plugin op "set_many"): one RPC writes the fields and
-- returns the readback values. Returns nil when unsupported.
CFG.set_handling_many = function(veh: any, fields: { string }, values: { [string]: number }): { [string]: number }?
    local h = handle_hex(veh)
    if h == nil or #fields == 0 then
        return nil
    end
    local hs: { string } = {}
    local vs: { string } = {}
    for _, name in ipairs(fields) do
        local v = values[name]
        if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
            return nil
        end
        table.insert(hs, tostring(field_hash(name)))
        table.insert(vs, string.format("%.9g", v))
    end
    local res = core_call("set_many", { h = h, fs = table.concat(hs, ","), vs = table.concat(vs, ",") })
    if res == nil or res.ok ~= 1 or type(res.vs) ~= "table" or #res.vs < #fields then
        return nil
    end
    local out: { [string]: number } = {}
    for i, name in ipairs(fields) do
        local v = res.vs[i]
        if type(v) == "number" and v == v and v > -1.0e20 then
            out[name] = v
        end
    end
    return out
end

-- Wheel drivetrain override (plugin "drive_layout" RPC) lives in drift/drive.luau.
local Drive: any = require("@/drift/drive")
CFG.drive_layout_mode = Drive.mode
CFG.apply_drive_layout = function(veh: any, mode: number): boolean
    return Drive.apply(core_call, handle_hex, veh, mode)
end

CFG.fd_arm = function(veh: any, base_fd: number?)
    local h = if veh ~= nil then handle_hex(veh) else nil
    if h == nil then
        return
    end
    core_call("fd_set", { h = h, v = if type(base_fd) == "number" and base_fd > 0.0 then base_fd else 0.0 })
end

local function grip_core_level(veh: any): number
    local lv = CFG._grip_core_level
    if lv ~= nil then
        return lv
    end
    if get_handling(veh, "fTyreFrictionFront") ~= nil then
        lv = 2
    elseif get_handling(veh, "fTyreGripFrontPeak") ~= nil then
        lv = 1
        vise.log("[driftify] driftify-core plugin has grip caps but no tyre friction multipliers: reinstall packages/driftify for full High-Speed Traction grip")
    else
        lv = 0
        vise.log("[driftify] grip fields not available from driftify-core plugin: check packages/driftify/plugins/driftify-core.asi (High-Speed Traction grip skipped)")
    end
    CFG._grip_core_level = lv
    return lv
end

local function capture_stock(veh: any, model_hex: string?, car_key: string?)
    if model_hex == nil then
        return
    end
    -- Stock is captured per specific car (model + plate), never per model
    -- alone, so two cars of the same model each keep their own stock values.
    local key = car_key or menu_key(veh, model_hex)
    local existing = STOCK[key]
    if existing ~= nil then
        local incomplete = (existing :: any)._grip_incomplete == 1
        if not (incomplete and grip_core_level(veh) >= 2) then
            -- Older saved stocks predate fHandBrakeForce (Handbrake Force): fill it in.
            if (existing :: any).fHandBrakeForce == nil then
                local v = get_handling(veh, "fHandBrakeForce")
                if v ~= nil then
                    (existing :: any).fHandBrakeForce = v
                    save_stock()
                end
            end
            -- Older saved stocks predate fSteeringLock (Steering Lock): fill it in.
            if (existing :: any).fSteeringLock == nil then
                local v = get_handling(veh, "fSteeringLock")
                if v ~= nil then
                    (existing :: any).fSteeringLock = v
                    save_stock()
                end
            end
            return
        end
        STOCK[key] = nil
    elseif STOCK[model_hex] ~= nil then
        local legacy = STOCK[model_hex] :: any
        if not (legacy._grip_incomplete == 1 and grip_core_level(veh) >= 2) then
            local copy: { [string]: number } = {}
            for k, v in pairs(legacy) do
                if type(k) == "string" and type(v) == "number" then
                    copy[k] = v
                end
            end
            if copy.fHandBrakeForce == nil then
                local v = get_handling(veh, "fHandBrakeForce")
                if v ~= nil then
                    copy.fHandBrakeForce = v
                end
            end
            if copy.fSteeringLock == nil then
                local v = get_handling(veh, "fSteeringLock")
                if v ~= nil then
                    copy.fSteeringLock = v
                end
            end
            STOCK[key] = copy
            save_stock()
            return
        end
    end
    local s: { [string]: number } = {}
    local got = CFG.get_handling_many(veh, APPLIED_FIELDS)
    if got ~= nil then
        for _, field in ipairs(APPLIED_FIELDS) do
            local v = got[field]
            if v ~= nil then
                s[field] = v
            end
        end
    else
        for _, field in ipairs(APPLIED_FIELDS) do
            local v = get_handling(veh, field)
            if v ~= nil then
                s[field] = v
            end
        end
    end
    if grip_core_level(veh) < 2 then
        (s :: any)._grip_incomplete = 1
    end
    STOCK[key] = s
    save_stock()
    -- Only the fields Driftify may write are captured; fGravity is never touched.
    local log_fields: { string } = {}
    for _, field in ipairs(APPLIED_FIELDS) do
        table.insert(log_fields, string.format("%s=%s", field, fmt_opt(s[field], "%.3f")))
    end
    vise.log(string.format("[driftify] STOCK %s %s", key, table.concat(log_fields, " ")))
end

-- Steering Lock plumbing lives in drift/steer.luau (multiplies the game base + Drift Setup raise).
local Steer: any = require("@/drift/steer")
local STEER_CTX = { get = get_handling, set = set_handling, stock = STOCK, save = save_stock }
CFG.apply_steer_lock = function(veh: any, car_key: string?, mult: number, adopt_live: boolean?): boolean
    return Steer.apply(STEER_CTX, veh, car_key, mult, adopt_live)
end

-- Item hash currently installed in a mod slot on this vehicle (0 = none), or
-- nil when the native could not be called.
local function get_slot_item(veh: any, slot: number): number?
    local ok, item = pcall(vise.native.call, "VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE", "h,u32->u32", veh, slot)
    if ok and type(item) == "number" then
        return item
    end
    return nil
end

-- Reads the Driftify shop items installed in this car's slots: shop item
-- t1/t2/t3 in an upgrade's slot = tier 1/2/3 on this vehicle.
local function shop_tiers_of(veh: any): { [string]: number }
    local t: { [string]: number } = {}
    for _, u in ipairs(UPGRADES) do
        local item = get_slot_item(veh, SHOP_SLOT[u.id])
        if item ~= nil and item ~= 0 then
            for tier = 1, MAX_TIER do
                if item == SHOP_ITEM[u.id][tier] or item == SHOP_ITEM_LEGACY[u.id][tier] then
                    t[u.id] = tier
                    break
                end
            end
        end
    end
    return t
end

-- Effective tiers for this car: shop items installed on it, plus F5-menu tiers
-- saved for this car's identity. Returns (tiers, has_shop, has_menu).
local function compute_tiers(veh: any, mh: string): ({ [string]: number }, boolean, boolean)
    local shop = SHOP_COMMITTED[veh_key(veh)] or shop_tiers_of(veh)
    local menu = TIERS[menu_key(veh, mh)]
    local out: { [string]: number } = {}
    local shop_any = false
    local menu_any = false
    for _, u in ipairs(UPGRADES) do
        local s = shop[u.id] or 0
        local m = if menu ~= nil then (menu[u.id] or 0) else 0
        if s > 0 then
            shop_any = true
        end
        if m > 0 then
            menu_any = true
        end
        local v = math.max(s, m)
        if v > 0 then
            out[u.id] = v
        end
    end
    return out, shop_any, menu_any
end

-- Custom drivetrain (transmission controller)
local DRIVE: { [string]: any } = {
    vkey = nil, -- current vehicle handle the controller is attached to
    mkey = nil, -- specific-car key (model + plate)
    mode = 0,
    gear = 1, -- gear we are holding / targeting (0 = reverse)
    count = 0, -- gear table entries (0 = reverse, 1..count-1 forward)
    ratios = {} :: { [number]: number },
    locked = false,
    last_shift = 0.0,
    reassert_at = 0.0,
    last_max = -99,
    last_min = -99,
    core_ok = false,
    core_warned = false,
    mode_names = { "Stock Auto", "Driftify Auto", "Manual" } :: { string },
    mode_short = { "Stock", "Driftify", "Manual" } :: { string },
    up_rpm = 6600.0,
    down_rpm = 2600.0,
    limit_rpm = 7600.0,
    reverse_speed = 0.6, -- m/s below which the game may pick reverse / launch
    -- Brake/reverse control hashes: INPUT_VEH_BRAKE + INPUT_VEH_CAR_BRAKE.
    rev_hashes = { 0x6E1F639B, 0xD1887B3F },
    rev_holding = false, -- fast path currently forces reverse gear 0
    rev_since = nil :: number?, -- clock when the reverse input was first held
    rpm_peak = 0.0,
    rpm_peak_at = 0.0,
    layout = "?",
    next_update = 0.0,
    last_reason = "", -- drift gear control reason (module drift/gearbox)
    cache_vkey = nil,
    cache_gear = nil,
    cache_speed = nil,
    cache_at = -1.0,
    applied_vk = {} :: { [string]: string },
    applied_front = {} :: { [string]: number },
    applied_layout = {} :: { [string]: number },
    kero = { poll = 1.0, known = false, present = false, active = false },
}

DRIVE.layout_of = function(bias: number?): string
    if type(bias) ~= "number" or bias ~= bias then
        return "?"
    end
    if bias <= 0.1 then
        return "RWD"
    end
    if bias >= 0.9 then
        return "FWD"
    end
    return "AWD"
end

-- Custom drivetrain master switch: the Options toggle AND the automatic
-- Kerosene hand-off. OFF/paused => stock gearbox (controller detached).
DRIVE.is_enabled = function(): boolean
    return CFG.drive_enabled == true and not DRIVE.kero.active
end

DRIVE.reverse_only_on = function(): boolean
    return CFG.reverse_only_unlocked == true and CFG.reverse_only == true
end

DRIVE.reverse_held = function(): boolean
    for _, h in ipairs(DRIVE.rev_hashes) do
        local ok, v = pcall(vise.native.call, "PAD::IS_CONTROL_PRESSED", "i32,u32->b", 0, h)
        if ok and v == true then
            return true
        end
    end
    return false
end

-- Called when the enable state changed (Options toggle or Kerosene detected
-- turning on/off): hand the gearbox back or take it over again.
DRIVE.on_capability_changed = function()
    local mkey = DRIVE.mkey or CFG.cur_mkey
    local veh = get_current_vehicle()
    if veh == nil or mkey == nil then
        return
    end
    if not DRIVE.is_enabled() then
        DRIVE.detach(veh)
        -- detach() forgets the controller state; keep the drivetrain layout for
        -- the speedometer line (Stock | RWD/AWD/FWD) while paused.
        if CUR_MH ~= nil then
            local okp, prof = pcall(profile_from_tiers, mkey, CUR_MH, CUR_TIERS)
            if okp and type(prof) == "table" then
                DRIVE.layout = DRIVE.layout_of(prof.drive_bias)
            end
        end
    elseif DRIVE.vkey == nil or DRIVE.mode == 0 then
        DRIVE.attach(veh, veh_key(veh), mkey)
    end
    CFG.sync_trans_ui()
end

-- Polls Kerosene's Drivetrain & Sound state (plugins\Kerosene\drivetrain.ini
-- -> enabled=0|1) through the core plugin's "kero" RPC. When Kerosene's
-- custom drivetrain is active Driftify pauses its own controller so the two
-- never fight over the gearbox.
DRIVE.kero_refresh = function()
    local k = DRIVE.kero
    local res = core_call("kero", {})
    local known, present, active = false, false, false
    if res ~= nil and res.ok == 1 then
        known = true
        present = res.p == 1
        active = present and res.e == 1
    end
    if k.known == known and k.present == present and k.active == active then
        return
    end
    k.known, k.present, k.active = known, present, active
    DRIVE.sync_kerosene_row()
    if known then
        vise.log(string.format("[driftify] KEROSENE drivetrain installed=%s active=%s (%s)",
            tostring(present), tostring(active), DRIVE.kerosene_text()))
    else
        vise.log("[driftify] KEROSENE state unavailable (core plugin 'kero' RPC)")
    end
    DRIVE.on_capability_changed()
end

DRIVE.kerosene_text = function(): string
    local k = DRIVE.kero
    if not k.known then
        return "Unavailable"
    end
    if not k.present then
        return "Not installed"
    end
    if k.active then
        return "ACTIVE (paused)"
    end
    return "Off"
end

DRIVE.sync_kerosene_row = function()
    local row = if CFG.options_menu ~= nil then CFG.options_menu:get("kerosene") else nil
    if row ~= nil then
        row.text = DRIVE.kerosene_text()
    end
end

-- Mode saved / default for this specific car (never shared with another car).
DRIVE.mode_of = function(mkey: string?): number
    if mkey == nil then
        return 0
    end
    local saved = CFG.drive_modes[mkey]
    if type(saved) == "number" then
        return math.clamp(math.floor(saved), 0, 2)
    end
    return 0
end

DRIVE.get_count = function(veh: any): number?
    local h = handle_hex(veh)
    if h == nil then
        return nil
    end
    local res = core_call("gear", { h = h })
    if res ~= nil and res.ok == 1 and type(res.c) == "number" and res.c == res.c and res.c >= 2 then
        return math.floor(res.c)
    end
    return nil
end

DRIVE.get_gear = function(veh: any): number?
    local h = handle_hex(veh)
    if h == nil then
        return nil
    end
    local res = core_call("gear", { h = h })
    if res ~= nil and res.ok == 1 and type(res.g) == "number" and res.g == res.g and res.g >= -1 then
        return math.floor(res.g)
    end
    return nil
end

DRIVE.get_ratio = function(veh: any, g: number): number?
    local h = handle_hex(veh)
    if h == nil then
        return nil
    end
    local res = core_call("ratio", { h = h, g = g })
    if res ~= nil and res.ok == 1 and type(res.v) == "number" and res.v == res.v and res.v > 0 then
        return res.v
    end
    return nil
end

DRIVE.get_rpm = function(veh: any): number?
    local ok, v = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_ENVEFF_SCALE", "h->f32", veh)
    if ok and type(v) == "number" and v == v and v >= 0 then
        return v
    end
    return nil
end

DRIVE.set_range = function(veh: any, max_gear: number, min_gear: number): boolean
    local ok = pcall(vise.native.call, "VEHICLE::_SET_VEHICLE_MAXIMUM_AND_MINIMUM_GEAR", "h,i32,i32->", veh, max_gear, min_gear)
    return ok == true
end

-- Starts the engine when it is off (a car stuck in reverse-only range can end up
-- with a stalled engine; restoring the gear range alone would not revive it).
DRIVE.ensure_engine = function(veh: any)
    local ok_run, running = pcall(vise.native.call, "VEHICLE::GET_IS_VEHICLE_ENGINE_RUNNING", "h->b", veh)
    if ok_run and running == false then
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", veh, true, true, false)
    end
end

DRIVE.forget = function(restore_veh: any?)
    -- If Reverse Only has forced the gearbox into its reverse range, restore the
    -- stock range before clearing the state. Clearing the flag without this
    -- leaves the car stuck in reverse-only range (no forward gears, no revs).
    if DRIVE.rev_holding then
        local rv = if restore_veh ~= nil then restore_veh else LAST_VEH
        if rv ~= nil and DRIVE.count >= 2 then
            DRIVE.set_range(rv, DRIVE.count, 0)
            DRIVE.ensure_engine(rv)
        end
    end
    DRIVE.vkey = nil
    DRIVE.mkey = nil
    DRIVE.mode = 0
    DRIVE.gear = 1
    DRIVE.count = 0
    DRIVE.ratios = {}
    DRIVE.locked = false
    DRIVE.last_shift = 0.0
    DRIVE.reassert_at = 0.0
    DRIVE.last_max = -99
    DRIVE.last_min = -99
    DRIVE.core_ok = false
    DRIVE.layout = "?"
    DRIVE.next_update = 0.0
    DRIVE.cache_vkey = nil
    DRIVE.cache_gear = nil
    DRIVE.cache_speed = nil
    DRIVE.cache_at = -1.0
    DRIVE.rpm_peak = 0.0
    DRIVE.rpm_peak_at = 0.0
    DRIVE.rev_holding = false
    DRIVE.rev_since = nil
    DRIVE.last_reason = ""
    Gearbox.reset()
end

-- Restores the game's stock gear range on the car Driftify was driving.
DRIVE.detach = function(veh: any?)
    if DRIVE.vkey == nil then
        return
    end
    local v = if veh ~= nil then veh else LAST_VEH
    if v ~= nil and DRIVE.count >= 2 then
        DRIVE.set_range(v, DRIVE.count, 0)
    end
    DRIVE.forget()
end

DRIVE.attach = function(veh: any, vkey: string, mkey: string)
    DRIVE.forget(veh)
    DRIVE.vkey = vkey
    DRIVE.mkey = mkey
    DRIVE.mode = if DRIVE.is_enabled() then DRIVE.mode_of(mkey) else 0
    if CUR_MH ~= nil then
        local okp, prof = pcall(profile_from_tiers, mkey, CUR_MH, CUR_TIERS)
        if okp and type(prof) == "table" then
            DRIVE.layout = DRIVE.layout_of(prof.drive_bias)
        end
    end
    if DRIVE.mode == 0 and not (DRIVE.is_enabled() and DRIVE.reverse_only_on()) then
        return
    end
    local count = DRIVE.get_count(veh)
    local cur = DRIVE.get_gear(veh)
    if count == nil or cur == nil then
        DRIVE.core_ok = false
        if not DRIVE.core_warned then
            DRIVE.core_warned = true
            vise.log("[driftify] TRANSMISSION: driftify-core plugin gear telemetry unavailable (packages/driftify/plugins/driftify-core.asi) - custom drivetrain inactive")
        end
        return
    end
    DRIVE.core_ok = true
    DRIVE.count = count
    if DRIVE.mode == 0 then
        -- Stock Auto + Reverse Only: restore the full stock range and start the
        -- engine if it stalled. last_max/last_min stay "unknown" so the first
        -- non-held tick's self-heal in DRIVE.update re-applies the range once
        -- more (covers a set_range call the game ignored during attach).
        DRIVE.set_range(veh, count, 0)
        DRIVE.ensure_engine(veh)
    end
    DRIVE.gear = math.clamp(cur, 0, math.max(1, count - 1))
    DRIVE.last_shift = clock
    DRIVE.next_update = clock + 0.05
    vise.log(string.format("[driftify] TRANSMISSION attach mode=%d (%s) gear=%d count=%d model=%s",
        DRIVE.mode, DRIVE.mode_names[DRIVE.mode + 1], cur, count, tostring(CUR_MH)))
end

DRIVE.ratio = function(veh: any, g: number): number?
    local r = DRIVE.ratios[g]
    if r ~= nil then
        return r
    end
    r = DRIVE.get_ratio(veh, g)
    if r ~= nil then
        DRIVE.ratios[g] = r
    end
    return r
end

DRIVE.up_rpm_of = function(mkey: string?): number
    return CFG.drive_up_rpms[mkey] or DRIVE.up_rpm
end

DRIVE.down_rpm_of = function(mkey: string?): number
    return CFG.drive_down_rpms[mkey] or DRIVE.down_rpm
end

DRIVE.predict_rpm = function(veh: any, from_g: number, to_g: number, rpm: number): number?
    local rf = DRIVE.ratio(veh, from_g)
    local rt = DRIVE.ratio(veh, to_g)
    if rf ~= nil and rt ~= nil and rf > 0 and rt > 0 then
        return rpm * (rt / rf)
    end
    return nil
end

DRIVE.inputs = function(): (boolean, boolean)
    local up = false
    local down = false
    local inp = (vise :: any).input
    local up_pad = (CFG.shift_pads[CFG.shift_up_pad] or CFG.shift_pads[1]).pad
    local down_pad = (CFG.shift_pads[CFG.shift_down_pad] or CFG.shift_pads[2]).pad
    if type(inp) == "table" then
        if type(inp.just_pressed) == "function" then
            local ok1, v1 = pcall(inp.just_pressed, CFG.shift_up_key)
            if ok1 and v1 == true then
                up = true
            end
            local ok2, v2 = pcall(inp.just_pressed, CFG.shift_down_key)
            if ok2 and v2 == true then
                down = true
            end
        end
        if type(inp.pad_just_pressed) == "function" and not up and not down then
            local ok3, v3 = pcall(inp.pad_just_pressed, up_pad)
            if ok3 and v3 == true then
                up = true
            end
            local ok4, v4 = pcall(inp.pad_just_pressed, down_pad)
            if ok4 and v4 == true then
                down = true
            end
        end
    end
    return up, down
end

-- Cycles a manual shift binding to the next choice that is not used by the
-- other shift action (so up and down can never end up on the same input).
DRIVE.cycle_key = function(cur: string, other: string): string
    local list = CFG.shift_keys
    local idx = 1
    for i, k in ipairs(list) do
        if k == cur then
            idx = i
            break
        end
    end
    for off = 1, #list do
        local k = list[((idx - 1 + off) % #list) + 1]
        if k ~= other then
            return k
        end
    end
    return cur
end

DRIVE.cycle_pad = function(cur_idx: number, other_idx: number): number
    local list = CFG.shift_pads
    local other = (list[other_idx] or list[1]).pad
    local idx = math.clamp(cur_idx, 1, #list)
    for off = 1, #list do
        local i = ((idx - 1 + off) % #list) + 1
        if list[i].pad ~= other then
            return i
        end
    end
    return idx
end

DRIVE.set_mode = function(veh: any, mkey: string?, new_mode: number): boolean
    if veh == nil or mkey == nil then
        set_status("Get into a vehicle first")
        CFG.sync_trans_ui()
        return false
    end
    local mode = math.clamp(math.floor(new_mode), 0, 2)
    local old = DRIVE.mode_of(mkey)
    if DRIVE.vkey ~= nil and DRIVE.count >= 2 then
        DRIVE.set_range(veh, DRIVE.count, 0)
    end
    DRIVE.forget()
    CFG.drive_modes[mkey] = mode
    save_tiers()
    DRIVE.attach(veh, veh_key(veh), mkey)
    CFG.sync_trans_ui()
    set_status("Transmission: " .. DRIVE.mode_names[mode + 1] .. (if not DRIVE.is_enabled() then " (drivetrain paused)" else ""))
    vise.log(string.format("[driftify] TRANSMISSION mode=%d (%s) old=%d model=%s",
        mode, DRIVE.mode_names[mode + 1], old, tostring(CUR_MH)))
    return true
end

-- Per-tick controller (only while actually driving, never while the F5 page is open).
DRIVE.update = function(veh: any, vkey: string, mkey: string)
    if DRIVE.vkey ~= vkey then
        return
    end
    if not DRIVE.is_enabled() then
        return
    end
    local mode = DRIVE.mode
    if not DRIVE.core_ok then
        return
    end
    local rev_only = DRIVE.reverse_only_on()
    if mode == 0 and not rev_only then
        return
    end

    if rev_only then
        local held = DRIVE.reverse_held()
        if held then
            if DRIVE.rev_holding then
                if clock >= DRIVE.reassert_at then
                    DRIVE.set_range(veh, 0, 0)
                    DRIVE.last_max = 0
                    DRIVE.last_min = 0
                    DRIVE.reassert_at = clock + 5.0
                end
                return
            end
            local since = DRIVE.rev_since
            if since == nil then
                since = clock
                DRIVE.rev_since = since
            end
            if clock - since >= CFG.reverse_delay then
                DRIVE.rev_since = nil
                DRIVE.rev_holding = true
                DRIVE.set_range(veh, 0, 0)
                DRIVE.last_max = 0
                DRIVE.last_min = 0
                DRIVE.reassert_at = clock + 5.0
                DRIVE.gear = 0
                DRIVE.cache_vkey = vkey
                DRIVE.cache_gear = 0
                DRIVE.locked = false
                DRIVE.last_shift = clock
                return
            end
            -- Waiting for the delay: the normal gearbox keeps working for now.
        elseif DRIVE.rev_holding then
            -- Released: restore the transmission blend and gear range on the
            -- same tick.
            DRIVE.rev_holding = false
            DRIVE.rev_since = nil
            if mode == 0 then
                DRIVE.set_range(veh, DRIVE.count, 0)
                DRIVE.last_max = DRIVE.count
                DRIVE.last_min = 0
            else
                DRIVE.set_range(veh, 1, 0)
                DRIVE.last_max = 1
                DRIVE.last_min = 0
                DRIVE.locked = false
            end
            DRIVE.reassert_at = clock + 0.5
            DRIVE.next_update = clock
        else
            DRIVE.rev_since = nil
            -- Self-heal: not holding reverse means the stock range must be active
            -- (covers a reverse-only lock left behind by a hot reload or an old attach).
            if mode == 0 and (DRIVE.last_max ~= DRIVE.count or DRIVE.last_min ~= 0)
                and clock >= DRIVE.reassert_at then
                DRIVE.set_range(veh, DRIVE.count, 0)
                DRIVE.last_max = DRIVE.count
                DRIVE.last_min = 0
                DRIVE.reassert_at = clock + 0.5
                DRIVE.ensure_engine(veh)
            end
        end
    elseif DRIVE.rev_holding then
        -- Reverse Only was switched off while holding: restore the range.
        DRIVE.rev_holding = false
        DRIVE.rev_since = nil
        if mode == 0 then
            DRIVE.set_range(veh, DRIVE.count, 0)
            DRIVE.last_max = DRIVE.count
            DRIVE.last_min = 0
        else
            DRIVE.set_range(veh, 1, 0)
            DRIVE.last_max = 1
            DRIVE.last_min = 0
            DRIVE.locked = false
        end
        DRIVE.reassert_at = clock + 0.5
    end

    -- Shift decisions do not need 60 Hz: 20 Hz keeps shifts responsive while
    -- cutting the expensive core/game native calls by more than half.
    if clock < DRIVE.next_update then
        return
    end
    DRIVE.next_update = clock + 0.05
    local count = DRIVE.count
    if count < 2 then
        return
    end
    local top = count - 1
    local cur = DRIVE.get_gear(veh)
    if cur == nil then
        return
    end
    local ok_s, spd = pcall(vise.native.call, "ENTITY::GET_ENTITY_SPEED", "h->f32", veh)
    local speed = if ok_s and type(spd) == "number" and spd == spd then math.abs(spd) else 0.0
    -- Share these readings with the speedometer (no duplicate native calls).
    DRIVE.cache_vkey = vkey
    DRIVE.cache_gear = cur
    DRIVE.cache_speed = speed
    DRIVE.cache_at = clock

    if mode == 0 then
        -- Stock Auto: Reverse Only is handled entirely by the fast path above;
        -- otherwise leave the stock gearbox untouched.
        return
    end

    if cur == 0 or speed < DRIVE.reverse_speed then
        if DRIVE.last_max ~= 1 or DRIVE.last_min ~= 0 or DRIVE.locked then
            DRIVE.set_range(veh, 1, 0)
            DRIVE.last_max = 1
            DRIVE.last_min = 0
            DRIVE.locked = false
            DRIVE.reassert_at = clock + 0.5
        end
        DRIVE.gear = if cur == 0 then 0 else 1
        DRIVE.last_shift = clock
        return
    end

    if not DRIVE.locked then
        DRIVE.gear = math.clamp(cur, 1, top)
        DRIVE.locked = true
        DRIVE.last_shift = clock
        DRIVE.reassert_at = clock
    end

    local rpm = DRIVE.get_rpm(veh) or 0.0
    if rpm > 0.0 and rpm > DRIVE.rpm_peak + 60.0 then
        DRIVE.rpm_peak = rpm
        DRIVE.rpm_peak_at = clock
    end
    -- True once the revs have sat at (or within ~7% of) the highest rpm seen
    -- in this gear for 0.5 s: the car's own rev limiter is below up_rpm.
    local rpm_plateau = DRIVE.rpm_peak > 0.0 and rpm >= DRIVE.rpm_peak * 0.93
        and rpm >= 4200.0 and clock - DRIVE.rpm_peak_at >= 0.5
    local want = DRIVE.gear
    local cooldown = 0.4

    if mode == 1 then
        local up_rpm = DRIVE.up_rpm_of(mkey)
        local down_rpm = DRIVE.down_rpm_of(mkey)
        local w2, why = Gearbox.update({
            veh = veh, clock = clock, rpm = rpm, speed = speed, cur = cur, top = top, want = want,
            cooldown = cooldown, plateau = rpm_plateau, rpm_peak = DRIVE.rpm_peak,
            limit_rpm = DRIVE.limit_rpm, last_shift = DRIVE.last_shift,
            up_rpm = up_rpm, down_rpm = down_rpm, cfg = CFG, run = RUN, predict = DRIVE.predict_rpm,
        })
        want = w2
        DRIVE.last_reason = why or ""
    else
        -- Manual: player shifts with E/Q or D-pad Up/Down; safety guards keep
        -- the car from stalling (low RPM) or over-revving without a shift.
        local up, down = DRIVE.inputs()
        if up and want < top and clock - DRIVE.last_shift >= 0.15 then
            want += 1
        elseif down and want > 1 and clock - DRIVE.last_shift >= 0.15 then
            local pr = DRIVE.predict_rpm(veh, want, want - 1, rpm)
            if pr == nil or pr <= DRIVE.limit_rpm - 400.0 then
                want -= 1
            end
        end
        if rpm > 0 and clock - DRIVE.last_shift >= 0.25 then
            if want < top and (rpm >= DRIVE.limit_rpm or rpm_plateau) then
                want += 1
            elseif want > 1 and rpm <= 1000.0 then
                local pr = DRIVE.predict_rpm(veh, want, want - 1, rpm)
                if pr == nil or pr <= DRIVE.limit_rpm - 400.0 then
                    want -= 1
                end
            end
        end
    end

    if want ~= DRIVE.gear then
        local old_g = DRIVE.gear
        DRIVE.gear = want
        DRIVE.last_shift = clock
        DRIVE.rpm_peak = 0.0
        DRIVE.rpm_peak_at = clock
        vise.log(string.format("[driftify] GEAR %s %d->%d rpm=%.0f speed=%.1f%s model=%s",
            if mode == 1 then "AUTO" else "MANUAL", old_g, want, rpm, speed,
            if DRIVE.last_reason ~= "" then " (" .. DRIVE.last_reason .. ")" else "",
            tostring(CUR_MH)))
        DRIVE.set_range(veh, want, want)
        DRIVE.last_max = want
        DRIVE.last_min = want
        DRIVE.reassert_at = clock + 5.0
        return
    end

    if cur ~= DRIVE.gear or DRIVE.last_max ~= DRIVE.gear or DRIVE.last_min ~= DRIVE.gear
        or clock >= DRIVE.reassert_at then
        DRIVE.set_range(veh, DRIVE.gear, DRIVE.gear)
        DRIVE.last_max = DRIVE.gear
        DRIVE.last_min = DRIVE.gear
        DRIVE.reassert_at = clock + 5.0
    end
end

local function gear_char(g: number?): string
    if g == nil then
        return "-"
    elseif g < 0 then
        return "N"
    elseif g == 0 then
        return "R"
    end
    return tostring(g)
end

DRIVE.update_speed = function(veh: any)
    if not CFG.speedo then
        if HUD.speed_shown then
            HUD.speed_shown = false
            HUD.dirty = true
        end
        return
    end
    if veh == nil then
        if HUD.speed_shown then
            HUD.speed_shown = false
            HUD.dirty = true
        end
        return
    end
    local vkey = veh_key(veh)
    local speed: number? = nil
    local gear: number? = nil
    if DRIVE.mode ~= 0 and DRIVE.cache_vkey == vkey and DRIVE.cache_gear ~= nil
        and DRIVE.cache_speed ~= nil and clock - DRIVE.cache_at <= 0.2 then
        gear = DRIVE.cache_gear
        speed = DRIVE.cache_speed
    else
        local ok_s, spd = pcall(vise.native.call, "ENTITY::GET_ENTITY_SPEED", "h->f32", veh)
        speed = if ok_s and type(spd) == "number" and spd == spd and spd > 0 then spd else 0.0
        gear = DRIVE.get_gear(veh)
    end
    local unit_value = if CFG.speed_unit == 1 then (speed or 0.0) * 3.6 else (speed or 0.0) * 2.236936
    local unit_label = if CFG.speed_unit == 1 then "KM/H" else "MPH"
    local gear_str = gear_char(gear)
    local mkey = CFG.cur_mkey
    if mkey == nil and CUR_MH ~= nil then
        mkey = menu_key(veh, CUR_MH)
    end
    local mode = DRIVE.mode_of(mkey)
    if not DRIVE.is_enabled() then
        mode = 0 -- custom drivetrain off / Kerosene paused: stock gearbox
    end
    local val = string.format("%d %s", math.floor(unit_value + 0.5), unit_label)
    local l1 = string.format("Gear %s", gear_str)
    local l2 = string.format("%s | %s", DRIVE.mode_short[mode + 1], DRIVE.layout or "?")
    if HUD.speed_val ~= val or HUD.speed_l1 ~= l1 or HUD.speed_l2 ~= l2 then
        HUD.speed_val, HUD.speed_l1, HUD.speed_l2 = val, l1, l2
        HUD.dirty = true
    end
    if not HUD.speed_shown then
        HUD.speed_shown = true
        HUD.dirty = true
    end
end

CFG.sync_trans_ui = function()
    local mode = 0
    local gear_text = "-"
    local veh = get_current_vehicle()
    local mkey: string? = nil
    if veh ~= nil then
        local mh = get_model_hex(veh)
        if mh ~= nil then
            mkey = menu_key(veh, mh)
        end
        mode = DRIVE.mode_of(mkey)
        local label = DRIVE.mode_short[mode + 1]
        if not CFG.drive_enabled then
            label ..= " (off)"
        elseif DRIVE.kero.active then
            label ..= " (Kerosene)"
        end
        local cur = DRIVE.get_gear(veh)
        local count = DRIVE.count
        if count < 2 then
            local c = DRIVE.get_count(veh)
            count = c or 0
        end
        if cur ~= nil and count >= 2 then
            gear_text = string.format("G%s/%d %s", gear_char(cur), count - 1, label)
        elseif cur ~= nil then
            gear_text = string.format("G%s %s", gear_char(cur), label)
        else
            gear_text = label .. " (core?)"
        end
    end
    if CFG.ui_trans_mode ~= nil then
        CFG.ui_trans_mode.index = mode + 1
    end
    local menu = CFG.trans_menu
    if menu ~= nil then
        local mr = menu:get("trans_mode")
        if mr ~= nil then
            mr.index = mode + 1
        end
        local gr = menu:get("trans_gear")
        if gr ~= nil then
            gr.text = gear_text
        end
        local urpm = menu:get("shift_up_rpm")
        if urpm ~= nil then
            urpm.value = DRIVE.up_rpm_of(mkey)
        end
        local drpm = menu:get("shift_down_rpm")
        if drpm ~= nil then
            drpm.value = DRIVE.down_rpm_of(mkey)
        end
        local uk = menu:get("shift_up_key")
        if uk ~= nil then
            uk.badge = CFG.shift_up_key
        end
        local dk = menu:get("shift_down_key")
        if dk ~= nil then
            dk.badge = CFG.shift_down_key
        end
        local up_pad = menu:get("shift_up_pad")
        if up_pad ~= nil then
            up_pad.badge = (CFG.shift_pads[CFG.shift_up_pad] or CFG.shift_pads[1]).label
        end
        local dp = menu:get("shift_down_pad")
        if dp ~= nil then
            dp.badge = (CFG.shift_pads[CFG.shift_down_pad] or CFG.shift_pads[2]).label
        end
    end
    if CFG.sync_reverse_ui ~= nil then
        CFG.sync_reverse_ui()
    end
end

local function register_shop_labels(): (number, number)
    local gui = (vise :: any).gameui
    local okc = 0
    local failc = 0
    local first_err: string? = nil
    local function setl(h: number, text: string)
        if type(gui) ~= "table" or type(gui.text_set) ~= "function" then
            failc += 1
            return
        end
        local ok, res, why = pcall(gui.text_set, h, text)
        if not (ok and res == true) and type(gui.text_override) == "function" then
            -- The hash collided with a title label (unlikely): override it instead.
            local ok2, res2, why2 = pcall(gui.text_override, h, text)
            if ok2 and res2 == true then
                okc += 1
                return
            end
            why = why2
            ok = ok2
            res = res2
        end
        if ok and res == true then
            okc += 1
        else
            failc += 1
            if first_err == nil then
                first_err = string.format("%08X: ok=%s res=%s why=%s", h, tostring(ok), tostring(res), tostring(why))
            end
        end
    end
    setl(SHOP_TAB_HASH, "Driftify")
    for _, u in ipairs(UPGRADES) do
        setl(SHOP_LIST_HASH[u.id], u.label)
        setl(SHOP_CAT_HASH[u.id], u.label)
        for t = 1, MAX_TIER do
            local roman = TIER_ROMAN[t] or tostring(t)
            setl(SHOP_NAME_LABEL[u.id][t], string.format("%s %s", u.label, roman))
            local about = u.desc
            local stage = u.stages[t]
            if type(stage) == "table" and type((stage :: any).desc) == "string" then
                about = (stage :: any).desc
            end
            setl(SHOP_ABOUT_LABEL[u.id][t], about)
        end
    end
    if failc > 0 then
        vise.log(string.format("[driftify] SHOP_LABELS ok=%d fail=%d first=%s", okc, failc, tostring(first_err)))
    end
    return okc, failc
end

-- Pushes the Driftify price list into live shop price sites (when the
-- declarative ModShop manifest is loaded and VISE exposes the API).
local function push_prices_to_shop()
    local ms = (vise :: any).modshop
    if type(ms) ~= "table" or type(ms.set_price) ~= "function" then
        return
    end
    -- Skip the 18 host set_price calls when no price changed (refresh_price_ui
    -- runs on every menu open and after each action).
    local sig_parts: { string } = {}
    for _, u in ipairs(UPGRADES) do
        local base = base_cost_of(u.id)
        for t = 1, MAX_TIER do
            table.insert(sig_parts, tostring(math.floor(base * (STAGE_MULT[t] or 1.0))))
        end
    end
    local sig = table.concat(sig_parts, ",")
    if CFG.shop_price_sig == sig then
        return
    end
    CFG.shop_price_sig = sig
    local i = 0
    for _, u in ipairs(UPGRADES) do
        for t = 1, MAX_TIER do
            i += 1
            local price = tonumber(sig_parts[i]) or 0
            pcall(ms.set_price, SHOP_ITEM[u.id][t], price)
        end
    end
end

-- Reduce-grip flag we have switched on, keyed by vehicle handle (the flag lives
-- on the vehicle's C0C component, so it is per vehicle instance).
local GRIP_ON: { [string]: boolean } = {}

local function close_enough(a: number, b: number): boolean
    return math.abs(a - b) <= 0.005 * math.max(1.0, math.abs(b)) + 0.001
end

-- Applies an absolute profile. Nothing is written unless the live value
-- differs from the target, so stock cars are never touched and a car with only
-- one upgraded field only gets that field written. Each write is read back and
-- verified. Returns (ok_count, total_checked, mismatches).
local function apply_profile(veh: any, p: { [string]: any }, model_hex: string?): (number, number, { string })
    local okn = 0
    local total = 0
    local mism: { string } = {}
    local prefetch_fields: { string } = {}
    for _, fname in ipairs(APPLIED_FIELDS) do
        table.insert(prefetch_fields, fname)
    end
    table.insert(prefetch_fields, "fMaxSpeedScale")
    local live = CFG.get_handling_many(veh, prefetch_fields) or {}
    local function live_get(name: string): number?
        local lv = live[name]
        if lv ~= nil then
            return lv
        end
        return get_handling(veh, name)
    end

    -- Plan every handling field first; writes are batched in one set_many RPC.
    local writes: { [string]: number } = {}
    local order: { string } = {}
    local olds: { [string]: number? } = {}
    local function plan(name: string, value: number, lo: number, hi: number)
        total += 1
        local v = math.clamp(value, lo, hi)
        local cur = live_get(name)
        if cur ~= nil and close_enough(cur, v) then
            okn += 1
            return
        end
        if writes[name] == nil then
            table.insert(order, name)
        end
        writes[name] = v
        olds[name] = cur
    end

    plan("fInitialDriveMaxFlatVel", p.max_flat_vel, 0.1, 300.0)
    plan("fCheatPowerIncrease", math.clamp(p.power, 0.1, 20.0), 0.1, 20.0)

    -- Top speed %: game native MODIFY_VEHICLE_TOP_SPEED (C01+0x460, clamped).
    total += 1
    do
        local want = math.clamp(p.top_speed_pct, -99.0, 100.0)
        local cur = live_get("fTopSpeedModifierPct")
        if cur ~= nil and close_enough(cur, want) then
            okn += 1
        else
            local ok_native = pcall(vise.native.call, "VEHICLE::MODIFY_VEHICLE_TOP_SPEED", "h,f32->", veh, want)
            local rb = get_handling(veh, "fTopSpeedModifierPct")
            if ok_native and rb ~= nil and close_enough(rb, want) then
                okn += 1
            else
                table.insert(mism, string.format("fTopSpeedModifierPct want %.3f got %s (was %s native=%s)", want, fmt_opt(rb, "%.3f"), fmt_opt(cur, "%.3f"), tostring(ok_native)))
            end
        end
    end

    plan("fLowSpeedTractionLossMult", p.low_speed_traction, 0.0, 100.0)
    plan("fTractionBias", p.traction_bias, 0.0, 1.0)
    local gl = grip_core_level(veh)
    if type(p.grip_values) == "table" then
        local gv_all = p.grip_values :: any
        if gl >= 2 then
            for _, name in ipairs(GRIP_SETS.friction) do
                local gv = gv_all[name]
                if type(gv) == "number" then
                    plan(name, gv, 0.0, 100.0)
                end
            end
        end
        if gl >= 1 then
            for _, name in ipairs(GRIP_SETS.caps) do
                local gv = gv_all[name]
                if type(gv) == "number" then
                    plan(name, gv, 0.0, 100.0)
                end
            end
        end
    end
    plan("fDriveBiasFront", p.drive_bias, 0.0, 1.0)
    plan("fBrakeForce", p.brake_force, 0.0, 100.0)
    plan("fDeformationScale", p.deform_scale, 0.0, 10.0)
    plan("fHandBrakeForce", p.handbrake_force, 0.0, 100.0)
    local fd_field = p.final_drive
    if type(fd_field) == "number" then
        local m_live = live_get("fMaxSpeedScale")
        if type(m_live) == "number" and m_live == m_live and m_live >= 0.05 then
            fd_field = math.clamp(fd_field / m_live, 0.1, 20.0)
        end
    end
    plan("fFinalDriveRatio", fd_field, 0.1, 20.0)

    if #order > 0 then
        local wl: { string } = {}
        for _, name in ipairs(order) do
            table.insert(wl, string.format("%s=%.6g", name, writes[name]))
        end
        vise.log("[driftify] WRITE " .. table.concat(wl, " "))
        local rb_map = CFG.set_handling_many(veh, order, writes)
        if rb_map ~= nil then
            for _, name in ipairs(order) do
                local want = writes[name]
                local rb = rb_map[name]
                if rb ~= nil and close_enough(rb, want) then
                    okn += 1
                else
                    table.insert(mism, string.format("%s want %.3f got %s (was %s set=true)", name, want, fmt_opt(rb, "%.3f"), fmt_opt(olds[name], "%.3f")))
                end
            end
        else
            -- Plugin without set_many: per-field set + readback fallback.
            for _, name in ipairs(order) do
                local want = writes[name]
                local cur = olds[name]
                local ok_set = set_handling(veh, name, want)
                local rb = get_handling(veh, name)
                if ok_set and rb ~= nil and close_enough(rb, want) then
                    okn += 1
                else
                    table.insert(mism, string.format("%s want %.3f got %s (was %s set=%s)", name, want, fmt_opt(rb, "%.3f"), fmt_opt(cur, "%.3f"), tostring(ok_set)))
                end
            end
        end
    end

    -- Drivetrain swap wheel override: fDriveBiasFront alone never changes the
    -- driven wheels in GTA VI, so write the per-wheel drive weights/flags too.
    -- Mode 0 restores the stock wheels (used by stock/revert/reset profiles).
    total += 1
    local drive_mode = if type(p.drive_layout_mode) == "number" then math.floor(p.drive_layout_mode) else 0
    if CFG.apply_drive_layout(veh, drive_mode) then
        okn += 1
    else
        table.insert(mism, string.format("drive_layout want %d failed", drive_mode))
    end

    -- Reduce-grip flag: only call the native on a state change for this vehicle.
    total += 1
    local want_grip = p.reduce_grip == true
    local vkey = veh_key(veh)
    local was_on = GRIP_ON[vkey] == true
    if want_grip ~= was_on then
        local ok_grip = pcall(vise.native.call, "VEHICLE::SET_VEHICLE_REDUCE_GRIP", "h,b->", veh, want_grip)
        if ok_grip then
            GRIP_ON[vkey] = if want_grip then true else nil
            okn += 1
        else
            table.insert(mism, "SET_VEHICLE_REDUCE_GRIP failed")
        end
    else
        okn += 1
    end

    local steer_kit_changed = false
    if p.drift_item == true then
        total += 1
        -- The slot getter never reports the Drift Setup item, so remember that
        -- this session already added it: re-adding on every tier/slider apply
        -- is a ~0.6-1.2 s hitch and has crashed the game (added twice).
        local mkey = CFG.cur_mkey
        local ok_slot, slot_item = pcall(vise.native.call, "VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE", "h,u32->u32", veh, RACE_PREP_SLOT)
        if (ok_slot and slot_item == DRIFT_ITEM) or (mkey ~= nil and DRIFT_ADDED[mkey] == true) then
            okn += 1
        else
            CFG.apply_steer_lock(veh, mkey, 1.0, false) -- unscaled base before Drift Setup rebuild
            local ok_add, added = pcall(vise.native.call, "VEHICLE::_ADD_MOD_ITEM_TO_VEHICLE", "h,u32,b->", veh, DRIFT_ITEM, false)
            if ok_add and added ~= false then
                okn += 1
                steer_kit_changed = true
                if mkey ~= nil then
                    DRIFT_ADDED[mkey] = true
                end
            else
                table.insert(mism, "ADD_MOD_ITEM_TO_VEHICLE failed")
            end
        end
    end

    -- Steering Lock: multiply the game base (stock + Drift Setup raise); adopt
    -- the rebuilt live base first when the Drift Setup item was just added.
    total += 1
    local steer_mult = if type(p.steer_mult) == "number" then p.steer_mult else 1.0
    if CFG.apply_steer_lock(veh, CFG.cur_mkey, steer_mult, steer_kit_changed) then
        okn += 1
    else
        table.insert(mism, string.format("fSteeringLock x%.2f failed", steer_mult))
    end
    return okn, total, mism
end

-- Applies profile + logs the result. Returns ok_count, total, mismatches.
local function apply_and_log(veh: any, profile: { [string]: any }, reason: string, model_hex: string?): (number, number, { string })
    local okn, total, mism = apply_profile(veh, profile, model_hex)
    if type(profile.power) == "number" then
        Throttle.on_applied(profile.power)
    end
    vise.log(string.format("[driftify] APPLY %s model=%s ok=%d/%d %s%s",
        reason, model_hex or "?", okn, total, summary_of(profile),
        if #mism > 0 then (" MISMATCH: " .. table.concat(mism, "; ")) else ""))
    return okn, total, mism
end

-- Writes the current car's effective tiers to the car it is in right now.
local function apply_for_current(veh: any, mh: string, vkey: string, reason: string, tiers_override: { [string]: number }?): (number, number, { string })
    local tiers = copy_tiers(if tiers_override ~= nil then tiers_override else CUR_TIERS)
    -- This specific car's identity (model + plate), never just the model.
    local mkey = CFG.cur_mkey
    if mkey == nil then
        mkey = menu_key(veh, mh)
        CFG.cur_mkey = mkey
    end
    local prof = profile_from_tiers(mkey, mh, tiers)
    DRIVE.layout = DRIVE.layout_of(prof.drive_bias)
    local fd_mult = final_drive_mult_of(tiers, mkey)
    local ts_factor = top_speed_factor_of(tiers, mkey)
    local had_drift = get_slot_item(veh, RACE_PREP_SLOT) == DRIFT_ITEM or DRIFT_ADDED[mkey] == true
    local okn, total, mism = apply_and_log(veh, prof, reason, mh)
    if prof.drift_item == true and not had_drift then
        DRIFT_ADDED[mkey] = true
    elseif prof.drift_item ~= true and DRIFT_ADDED[mkey] == true then
        -- Restore the unscaled steering base before the Drift Setup removal
        -- rebuild, then adopt the lowered base and re-apply Steering Lock.
        CFG.apply_steer_lock(veh, mkey, 1.0, false)
        pcall(vise.native.call, "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", veh, DRIFT_ITEM)
        DRIFT_ADDED[mkey] = nil
        CFG.apply_steer_lock(veh, mkey, prof.steer_mult or 1.0, true)
    end
    APPLIED_TIERS[mkey] = tiers
    FD.sliders[mkey] = SLIDE.copy(mkey)
    if #mism == 0 then
        DRIVE.applied_vk[mkey] = vkey
        DRIVE.applied_front[mkey] = CFG.front_grips[mkey]
        DRIVE.applied_layout[mkey] = CFG.drive_layouts[mkey]
    end
    FD.mult[vkey] = fd_mult
    FD.target[vkey] = if fd_mult > 1.0 or ts_factor > 1.0 + 1e-6 then prof.final_drive else nil
    FD.base[vkey] = prof.final_drive
    CFG.fd_arm(veh, FD.target[vkey])
    return okn, total, mism
end

local function revert_active(reason: string)
    local vkey = CUR_VKEY
    local mh = CUR_MH
    if vkey == nil or mh == nil then
        return
    end
    local mkey = CFG.cur_mkey
    if mkey == nil and LAST_VEH ~= nil then
        mkey = menu_key(LAST_VEH, mh)
    end
    local applied = if mkey ~= nil then APPLIED_TIERS[mkey] else nil
    local drift_added = mkey ~= nil and DRIFT_ADDED[mkey] == true
    if mkey ~= nil then
        APPLIED_TIERS[mkey] = nil
        FD.sliders[mkey] = nil
        DRIVE.applied_vk[mkey] = nil
        DRIFT_ADDED[mkey] = nil
    end
    CFG.fd_arm(LAST_VEH, nil)
    FD.mult[vkey] = nil
    FD.target[vkey] = nil
    FD.base[vkey] = nil
    local veh = LAST_VEH
    local exists = false
    if veh ~= nil then
        local ok_ex, ex = pcall(vise.native.call, "ENTITY::DOES_ENTITY_EXIST", "h->b", veh)
        exists = ok_ex and ex == true
    end
    if applied ~= nil and exists then
        local prof = profile_from_tiers(mkey, mh, {}, true)
        DRIVE.layout = DRIVE.layout_of(prof.drive_bias)
        apply_and_log(veh, prof, reason, mh)
        if drift_added then
            CFG.apply_steer_lock(veh, mkey, 1.0, false)
            pcall(vise.native.call, "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", veh, DRIFT_ITEM)
            CFG.apply_steer_lock(veh, mkey, 1.0, true)
        end
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_REDUCE_GRIP", "h,b->", veh, false)
    end
    GRIP_ON[vkey] = nil
end

local function leave_vehicle(reason: string)
    -- Restore the base engine power before this car is left.
    Throttle.restore(LAST_VEH)
    Throttle.reset()
    -- Hand the gearbox back before this car is left.
    DRIVE.detach(LAST_VEH)
    if RUN.combo_dist > 0.0 or RUN.combo > 0.0 then
        bank_combo()
    end
    SC.reset()
    if CUR_VKEY ~= nil then
        CFG.fd_arm(LAST_VEH, nil)
        FD.mult[CUR_VKEY] = nil
        FD.target[CUR_VKEY] = nil
        FD.base[CUR_VKEY] = nil
        SHOP_COMMITTED[CUR_VKEY] = nil
        -- Re-asserted by apply_profile on the next entry, so a reused handle
        -- can never inherit this car's reduce-grip state.
        GRIP_ON[CUR_VKEY] = nil
    end
    SHOP_WALLET_LAST = -1
    SHOP_WALLET_DROP_UNTIL = 0.0
    SHOP_PENDING_STABLE = 0
    if not CFG.sticky then
        revert_active(reason)
    end
    CFG.cur_mkey = nil
    CFG.menu_key_cache = nil
    CUR_VKEY = nil
    CUR_MH = nil
    CUR_TIERS = {}
    LAST_VEH = nil
end

-- Charging (wallet check happens before the deduction)

local function charge(id: string, label: string, stage: number): boolean
    local c = stage_cost(id, stage)
    if c <= 0 then
        return true
    end
    if not vise.native.available() then
        set_status("Not charged (no cash native)")
        popup("Not charged", label .. ": cash native unavailable")
        return true
    end
    local before = CFG.wallet_cached()
    if before >= 0 and before < c then
        set_status(string.format("Not enough cash: %s", label))
        popup("Not enough cash", string.format("%s costs %s (wallet %s)", label, money(c), money(before)))
        vise.log(string.format("[driftify] COST DENIED %s tier=%d price=%d wallet=%d", id, stage, c, before))
        return false
    end
    local ok, v = pcall(vise.native.call, "VISE::_ADD_CASH", "u32,i64->i64", WALLET, -c)
    if not ok or type(v) ~= "number" or v < 0 then
        set_status("Charge failed (cash error)")
        popup("Charge failed", label .. ": cash native error")
        vise.log(string.format("[driftify] COST ERROR %s tier=%d price=%d ok=%s", id, stage, c, tostring(ok)))
        return false
    end
    if before >= 0 and v > before - c then
        -- Balance did not drop by the full price (wallet clamped or native ignored it).
        set_status("Charge failed (not taken)")
        popup("Charge failed", string.format("%s: wallet %s -> %s (price %s)", label, money(before), money(v), money(c)))
        vise.log(string.format("[driftify] COST NOT TAKEN %s tier=%d price=%d before=%d after=%d", id, stage, c, before, v))
        return false
    end
    SPENT += c
    CFG.wallet_cache = v
    if v >= 0 then
        SHOP_WALLET_LAST = v
        SHOP_WALLET_DROP_UNTIL = 0.0
    end
    save_prices()
    vise.log(string.format("[driftify] COST %s tier=%d price=%d wallet=%d", id, stage, c, v))
    popup("Charged " .. money(c), string.format("%s  (wallet %s)", label, money(v)))
    return true
end

-- Car stats readout

local function set_stat_row(id: string, text: string)
    if list_stats == nil then
        return
    end
    local r = list_stats:get(id)
    if r ~= nil then
        r.text = text
    end
end

local function clear_stats()
    set_stat_row("st_title", "Not in a vehicle")
    set_stat_row("st_model", "-")
    set_stat_row("st_class", "-")
    set_stat_row("st_speed", "-")
    set_stat_row("st_engine", "-")
    set_stat_row("st_body", "-")
    set_stat_row("st_kit", "-")
    set_stat_row("st_driftitem", "-")
    for _, f in ipairs(STATS_FIELDS) do
        set_stat_row("st_f_" .. f[1], "-")
    end
end

local function refresh_stats(veh: any)
    local mh = get_model_hex(veh)
    set_stat_row("st_title", vehicle_display_name(mh))
    set_stat_row("st_model", if mh ~= nil then mh else "?")

    local ok_cls, cls = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_CLASS", "h->i32", veh)
    local ok_eng, eng = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_ENGINE_HEALTH", "h->f32", veh)
    local ok_body, body = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_BODY_HEALTH", "h->f32", veh)
    local ok_emax, emax = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_ESTIMATED_MAX_SPEED", "h->f32", veh)
    local vk = veh_key(veh)
    if DBG.kit_vk ~= vk then
        DBG.kit_vk = vk
        DBG.kit_val = nil
    end
    local kit = DBG.kit_val
    local ok_kit = kit ~= nil
    if kit == nil then
        local okk, kv = pcall(vise.native.call, "VISE::_GET_VEHICLE_MOD_KIT_HASH", "h->u32", veh)
        if okk and type(kv) == "number" then
            kit = kv
            DBG.kit_val = kv
            ok_kit = true
        end
    end
    local ok_slot, slot_item = pcall(vise.native.call, "VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE", "h,u32->u32", veh, RACE_PREP_SLOT)

    set_stat_row("st_class", if ok_cls and type(cls) == "number" then tostring(cls) else "?")
    set_stat_row("st_speed", if ok_emax and type(emax) == "number" then string.format("%.0f km/h", emax * 3.6) else "?")
    set_stat_row("st_engine", if ok_eng and type(eng) == "number" then string.format("%.0f", eng) else "?")
    set_stat_row("st_body", if ok_body and type(body) == "number" then string.format("%.0f", body) else "?")
    set_stat_row("st_kit", if ok_kit and type(kit) == "number" then string.format("0x%08X", kit) else "?")
    set_stat_row("st_driftitem", if ok_slot and type(slot_item) == "number" then (if slot_item == DRIFT_ITEM then "Yes" else "No") else "?")

    local stat_names: { string } = {}
    for _, f in ipairs(STATS_FIELDS) do
        table.insert(stat_names, f[1])
    end
    local sget = CFG.get_handling_many(veh, stat_names)
    for _, f in ipairs(STATS_FIELDS) do
        local v = if sget ~= nil then sget[f[1]] else get_handling(veh, f[1])
        set_stat_row("st_f_" .. f[1], fmt_opt(v))
    end
end

-- UI sync

local function list_by_name(name: string): any
    if name == "drift" then
        return list_drift
    elseif name == "handling" then
        return list_handling
    elseif name == "stats" then
        return list_stats
    end
    return nil
end

local function tier_row_by_id(id: string): any?
    for _, lst in ipairs({ list_drift, list_handling }) do
        if lst ~= nil then
            if lst.get ~= nil then
                local r = lst:get(id)
                if r ~= nil then
                    return r
                end
            elseif lst.rows ~= nil then
                for _, r in ipairs(lst.rows) do
                    if r.id == id then
                        return r
                    end
                end
            end
        end
    end
    if CFG.traction_menu ~= nil and CFG.traction_menu.rows ~= nil then
        for _, r in ipairs(CFG.traction_menu.rows) do
            if r.id == id then
                return r
            end
        end
        for _, r in ipairs(CFG.traction_menu.rows) do
            if r.menu ~= nil and r.menu.rows ~= nil then
                for _, rr in ipairs(r.menu.rows) do
                    if rr.id == id then
                        return rr
                    end
                end
            end
        end
    end
    return nil
end

local function sync_ui_from_tiers()
    local mh = current_model_hex
    local name = vehicle_display_name(mh)
    local tiers = CUR_TIERS
    local total = total_tiers(tiers)
    local car_text = if mh == nil then "Not in a vehicle"
        else string.format("%s  %d/%d", if name == mh then mh else name, total, #UPGRADES * MAX_TIER)

    for _, lst in ipairs({ list_drift, list_handling }) do
        if lst ~= nil then
            local cr = lst:get("car_name")
            if cr ~= nil then
                cr.text = car_text
            end
        end
    end

    for _, u in ipairs(UPGRADES) do
        local r = tier_row_by_id(u.id)
        local lvl = tiers[u.id] or 0
        if r ~= nil then
            r.label = u.short
            r.badge = if lvl >= MAX_TIER then "MAX" else string.format("T%d/3 %s", lvl, stage_badge(u.id, lvl + 1))
            r.desc = u.desc
        end
    end
    if CFG.traction_menu ~= nil then
        -- (the loop above already covers traction rows via tier_row_by_id;
        -- kept for clarity: no separate work needed here)
    end
end

local function sync_club_ui()
    if list_club == nil then
        return
    end
    local cur = CLUB_RANKS[math.clamp(CLUB.rank, 1, #CLUB_RANKS)]
    local r_rank = list_club:get("club_rank")
    if r_rank ~= nil then
        r_rank.text = cur.name
        r_rank.desc = cur.desc or "Earn Drift Points by drifting; every rank pays cash."
    end
    local r_pts = list_club:get("club_points")
    if r_pts ~= nil then r_pts.text = string.format("%d pts", CLUB.points) end
    local r_next = list_club:get("club_next")
    if r_next ~= nil then
        local nxt = CLUB_RANKS[CLUB.rank + 1]
        if nxt ~= nil then
            r_next.text = string.format("%s pts -> %s (+%s)", money(math.max(0, nxt.at - CLUB.points)), nxt.name, money(nxt.reward))
            r_next.desc = nxt.desc or ""
        else
            r_next.text = "Max rank reached"
            r_next.desc = cur.desc or ""
        end
    end
    local r_combo = list_club:get("club_combo")
    if r_combo ~= nil then
        if RUN.combo_dist >= SC.cfg.min_bank_m and RUN.combo >= 1.0 then
            r_combo.text = string.format("+%d pts  x%.1f  %.0f m  %.0f deg", math.floor(RUN.combo), RUN.combo_mult, RUN.combo_dist, RUN.cur_slip)
        else
            r_combo.text = "0 pts"
        end
    end
    local r_mult = list_club:get("club_mult")
    if r_mult ~= nil then
        local m = SC.mult_of(RUN.combo_dist)
        if m >= SC.cfg.mult_max then
            r_mult.text = string.format("x%.1f MAX", m)
        else
            local next_at = (math.floor(RUN.combo_dist / SC.cfg.mult_step) + 1) * SC.cfg.mult_step
            r_mult.text = string.format("x%.1f  next at %.0f m", m, next_at)
        end
    end
    local r_best = list_club:get("club_best")
    if r_best ~= nil then r_best.text = string.format("%d pts", CLUB.best_combo) end
    local r_earn = list_club:get("club_earned")
    if r_earn ~= nil then r_earn.text = money(CLUB.earned) end
end

CFG.sync_front_grip_ui = function()
    local fp = base_cost_of("front_grip")
    local badge = if fp > 0 then money(fp) else "Free"
    if CFG.ui_front_unlock ~= nil then
        CFG.ui_front_unlock.badge = badge
    end
    local ds = CFG.drift_settings_menu
    if ds == nil then
        return
    end
    local ur = ds:get("front_grip_unlock")
    local sr = ds:get("front_grip_slider")
    if ur ~= nil then
        ur.hidden = CFG.front_grip_unlocked
        ur.badge = badge
    end
    if sr ~= nil then
        sr.hidden = not CFG.front_grip_unlocked
        -- Show the value saved for the specific car the player is in now.
        local veh = get_current_vehicle()
        local cur_key: string? = nil
        if veh ~= nil then
            local vmh = get_model_hex(veh)
            if vmh ~= nil then
                cur_key = menu_key(veh, vmh)
            end
        end
        sr.value = front_grip_of(cur_key)
    end
end

-- Drivetrain swap: saved per-car layout override (nil = car's stock layout).
-- The cycle order is RWD -> AWD -> FWD (front share 0.0 / 0.5 / 1.0).
CFG.layout_bias_of = function(car_key: string?): number
    if car_key ~= nil then
        local v = CFG.drive_layouts[car_key]
        if type(v) == "number" and v == v then
            return math.clamp(v, 0.0, 1.0)
        end
    end
    return stock_num(if car_key ~= nil then STOCK[car_key] else nil, "fDriveBiasFront", 0.5)
end

-- Mirror the Drivetrain unlock / layout row state onto the live submenu:
-- hidden flags, unlock price badge and the current car's layout badge.
CFG.sync_drivetrain_ui = function()
    local dc = base_cost_of("drivetrain_swap")
    local badge = if dc > 0 then money(dc) else "Free"
    local dm = CFG.drivetrain_menu
    if dm == nil then
        return
    end
    local ur = dm:get("drivetrain_unlock")
    local lr = dm:get("drivetrain_layout")
    if ur ~= nil then
        ur.hidden = CFG.drivetrain_unlocked
        ur.badge = badge
    end
    if lr ~= nil then
        lr.hidden = not CFG.drivetrain_unlocked
        local veh = get_current_vehicle()
        local cur_key: string? = nil
        if veh ~= nil then
            local vmh = get_model_hex(veh)
            if vmh ~= nil then
                cur_key = menu_key(veh, vmh)
            end
        end
        if cur_key == nil then
            cur_key = CFG.cur_mkey
        end
        lr.badge = DRIVE.layout_of(CFG.layout_bias_of(cur_key))
    end
end

-- Mirror the Reverse Only unlock / toggle state onto the live Transmission
-- rows: hidden flags, unlock price badge and toggle value.
CFG.sync_reverse_ui = function()
    local rc = base_cost_of("reverse_only")
    local badge = if rc > 0 then money(rc) else "Free"
    local tm = CFG.trans_menu
    if tm == nil then
        return
    end
    local ur = tm:get("reverse_only_unlock")
    local tr = tm:get("reverse_only")
    local dr = tm:get("reverse_delay")
    if ur ~= nil then
        ur.hidden = CFG.reverse_only_unlocked
        ur.badge = badge
    end
    if tr ~= nil then
        tr.hidden = not CFG.reverse_only_unlocked
        tr.value = CFG.reverse_only
    end
    if dr ~= nil then
        dr.hidden = not CFG.reverse_only_unlocked
        dr.value = CFG.reverse_delay
    end
end

local function refresh_price_ui()
    push_prices_to_shop()
    for _, entry in ipairs(PRICE_ENTRIES) do
        local c = base_cost_of(entry.id)
        local r = tier_row_by_id(entry.id)
        if r ~= nil then
            local stage1 = stage_cost(entry.id, 1)
            r.badge = if stage1 > 0 then money(stage1) else "Free"
        end
        if list_prices ~= nil then
            local pr = list_prices:get("pr_" .. entry.id)
            if pr ~= nil then
                local maxp = math.max(50000, c)
                pr.max = maxp
                pr.value = c
                pr.step = if maxp > 100000 then 2500 else PRICE_EDIT_STEP
            end
        end
    end
    sync_ui_from_tiers()
    CFG.sync_front_grip_ui()
    CFG.sync_drivetrain_ui()
    CFG.sync_reverse_ui()
end

-- Actions

local function buy_tier(u: Upgrade)
    local veh = get_current_vehicle()
    if veh == nil then
        set_status("Not in a vehicle")
        popup("Driftify", "Get into a vehicle first.")
        return
    end
    local mh = get_model_hex(veh)
    if mh == nil then
        set_status("No model hash")
        return
    end
    confirm_clear()
    local vkey = veh_key(veh)
    local key = menu_key(veh, mh)
    CFG.cur_mkey = key
    if CUR_VKEY ~= vkey or CUR_MH ~= mh then
        -- Tick state not caught up yet: adopt this car first.
        CUR_VKEY = vkey
        CUR_MH = mh
        LAST_VEH = veh
        local eff = compute_tiers(veh, mh)
        CUR_TIERS = eff
        current_model_hex = mh
    end
    local menu = TIERS[key]
    if menu == nil then
        menu = {}
        TIERS[key] = menu
    end
    local lvl = math.max(CUR_TIERS[u.id] or 0, menu[u.id] or 0)
    if lvl >= MAX_TIER then
        set_status(string.format("Max tier: %s 3/3", u.short))
        popup("Max tier", u.label .. " is already Tier 3/3 on this car.")
        return
    end
    local next_lvl = lvl + 1
    local label = string.format("%s Tier %d", u.label, next_lvl)
    if not charge(u.id, label, next_lvl) then
        return
    end
    menu[u.id] = next_lvl
    save_tiers()
    capture_stock(veh, mh, key)
    local eff = compute_tiers(veh, mh)
    CUR_TIERS = eff
    local okn, total, mism = apply_for_current(veh, mh, vkey, string.format("TIER %s=%d", u.id, next_lvl))
    current_model_hex = mh
    sync_ui_from_tiers()
    CFG.sync_trans_ui()
    refresh_price_ui()
    refresh_stats(veh)
    if #mism == 0 then
        set_status(string.format("%s T%d: %d/%d applied", u.short, next_lvl, okn, total))
    else
        set_status(string.format("%s T%d: %d/%d, %d failed", u.short, next_lvl, okn, total, #mism))
        popup("Upgrade warning", table.concat(mism, "\n"))
    end
end

local function reset_car_tiers()
    local veh = get_current_vehicle()
    if veh == nil then
        set_status("Not in a vehicle")
        popup("Driftify", "Get into a vehicle first.")
        return
    end
    local mh = get_model_hex(veh)
    if mh == nil then
        set_status("No model hash")
        return
    end
    local name = vehicle_display_name(mh)
    confirm_clear()
    local vkey = veh_key(veh)
    local mkey = menu_key(veh, mh)
    capture_stock(veh, mh, mkey)
    if DRIVE.mkey == mkey then
        DRIVE.detach(veh)
    end
    TIERS[mkey] = nil
    CFG.front_grips[mkey] = nil
    CFG.slider_overrides[mkey] = nil
    CFG.drive_layouts[mkey] = nil
    CFG.drive_modes[mkey] = nil
    save_tiers()
    CFG.apply_steer_lock(veh, mkey, 1.0, false)
    local ok_rm = pcall(vise.native.call, "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", veh, DRIFT_ITEM)
    -- Also remove any Driftify shop items installed on this car (mod shop tab).
    for _, u in ipairs(UPGRADES) do
        local item = get_slot_item(veh, SHOP_SLOT[u.id])
        if item ~= nil and item ~= 0 then
            pcall(vise.native.call, "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", veh, item)
        end
    end
    -- The Drift Setup removal rebuild lowered fSteeringLock: adopt that base.
    CFG.apply_steer_lock(veh, mkey, 1.0, true)
    -- Let the pending removals settle before the tick reads the slots again.
    shop_mute_until = clock + 1.5
    SHOP_COMMITTED[vkey] = {}
    CFG.shop_scan.vk = nil
    SHOP_WALLET_LAST = -1
    SHOP_WALLET_DROP_UNTIL = 0.0
    SHOP_PENDING_STABLE = 0
    CUR_VKEY = vkey
    CUR_MH = mh
    CFG.cur_mkey = mkey
    LAST_VEH = veh
    CUR_TIERS = {}
    APPLIED_TIERS[mkey] = nil
    FD.sliders[mkey] = nil
    DRIVE.applied_vk[mkey] = nil
    DRIVE.applied_front[mkey] = nil
    DRIVE.applied_layout[mkey] = nil
    DRIFT_ADDED[mkey] = nil
    CFG.fd_arm(veh, nil)
    FD.mult[vkey] = nil
    FD.target[vkey] = nil
    FD.base[vkey] = nil
    local prof = profile_from_tiers(mkey, mh, {}, true)
    DRIVE.layout = DRIVE.layout_of(prof.drive_bias)
    local okn, total, mism = apply_and_log(veh, prof, "RESET", mh)
    -- Make sure reduce-grip is off even if it was left on before a reload.
    pcall(vise.native.call, "VEHICLE::SET_VEHICLE_REDUCE_GRIP", "h,b->", veh, false)
    GRIP_ON[vkey] = nil
    current_model_hex = mh
    DRIVE.attach(veh, vkey, mkey)
    sync_ui_from_tiers()
    CFG.sync_front_grip_ui()
    CFG.sync_drivetrain_ui()
    CFG.sync_trans_ui()
    CFG.sync_sliders_ui()
    refresh_stats(veh)
    vise.log(string.format("[driftify] RESET remove drift item ok=%s", tostring(ok_rm)))
    if #mism == 0 then
        set_status(string.format("%s reset to stock (%d/%d)", name, okn, total))
        popup("Driftify", name .. " reset to stock.")
    else
        set_status(string.format("%s reset %d/%d, %d failed", name, okn, total, #mism))
    end
end

local function set_all_prices_free()
    confirm_clear()
    for _, entry in ipairs(PRICE_ENTRIES) do
        PRICES[entry.id] = 0
    end
    save_prices()
    refresh_price_ui()
    set_status("All prices are $0 (free)")
    popup("Driftify", "All prices set to $0 (free).")
end

-- Tabs

local function make_tier_rows(tab: string): { any }
    local rows: { any } = {}
    for _, u in ipairs(UPGRADES) do
        if u.tab == tab then
            local lvl = CUR_TIERS[u.id] or 0
            table.insert(rows, UI.action(u.short, function()
                buy_tier(u)
            end, {
                id = u.id,
                badge = if lvl >= MAX_TIER then "MAX" else string.format("T%d/3 %s", lvl, stage_badge(u.id, lvl + 1)),
                desc = u.desc,
            }))
        end
    end
    return rows
end

local function make_options_menu(): any
    local reset_row = UI.action("Reset car to stock", function()
        if confirm_arm("reset_car", "reset this car to stock (free)") then
            reset_car_tiers()
        end
    end, { id = "reset_car", badge = "Free", desc = "Clears tiers; restores stock." })
    CONFIRM_ROW["reset_car"] = reset_row
    CONFIRM_BACKUP["reset_car"] = "Free"
    -- Rebindable shortcuts: main menu and tune page never share a key or pad.
    local function cycle_key(cur: string, blocked: string): string
        local idx = 1
        for i, k in ipairs(CFG.menu_keys) do
            if k == cur then
                idx = i
                break
            end
        end
        for _ = 1, #CFG.menu_keys do
            idx = (idx % #CFG.menu_keys) + 1
            if CFG.menu_keys[idx] ~= blocked then
                return CFG.menu_keys[idx]
            end
        end
        return cur
    end
    local function cycle_pad(cur: number, blocked: number): number
        local idx = cur
        for _ = 1, #CFG.menu_pads do
            idx = (idx % #CFG.menu_pads) + 1
            if idx ~= blocked then
                return idx
            end
        end
        return cur
    end
    local key_row: any
    key_row = UI.action("Menu key (keyboard)", function()
        CFG.menu_key = cycle_key(CFG.menu_key, CFG.tune_key)
        save_cfg()
        key_row.badge = CFG.menu_key
        local live_key = if CFG.options_menu ~= nil then CFG.options_menu:get("menu_key") else nil
        if live_key ~= nil then
            live_key.badge = CFG.menu_key
        end
        set_status("Menu key: " .. CFG.menu_key)
    end, { id = "menu_key", badge = CFG.menu_key,
           desc = "Menu shortcut key." })
    local pad_row: any
    pad_row = UI.action("Menu key (controller)", function()
        CFG.menu_pad = cycle_pad(CFG.menu_pad, CFG.tune_pad)
        save_cfg()
        local b = CFG.menu_pads[CFG.menu_pad] or CFG.menu_pads[1]
        pad_row.badge = b.label
        local live_pad = if CFG.options_menu ~= nil then CFG.options_menu:get("menu_pad") else nil
        if live_pad ~= nil then
            live_pad.badge = b.label
        end
        set_status("Controller menu key: " .. b.label)
    end, { id = "menu_pad", badge = (CFG.menu_pads[CFG.menu_pad] or CFG.menu_pads[1]).label,
           desc = "Menu shortcut pad." })
    local tune_key_row: any
    tune_key_row = UI.action("Tune key (keyboard)", function()
        CFG.tune_key = cycle_key(CFG.tune_key, CFG.menu_key)
        save_cfg()
        tune_key_row.badge = CFG.tune_key
        local live = if CFG.options_menu ~= nil then CFG.options_menu:get("tune_key") else nil
        if live ~= nil then
            live.badge = CFG.tune_key
        end
        set_status("Tune key: " .. CFG.tune_key)
    end, { id = "tune_key", badge = CFG.tune_key, desc = "Sliders + prices page key." })
    local tune_pad_row: any
    tune_pad_row = UI.action("Tune key (controller)", function()
        CFG.tune_pad = cycle_pad(CFG.tune_pad, CFG.menu_pad)
        save_cfg()
        local b = CFG.menu_pads[CFG.tune_pad] or CFG.menu_pads[2]
        tune_pad_row.badge = b.label
        local live = if CFG.options_menu ~= nil then CFG.options_menu:get("tune_pad") else nil
        if live ~= nil then
            live.badge = b.label
        end
        set_status("Controller tune key: " .. b.label)
    end, { id = "tune_pad", badge = (CFG.menu_pads[CFG.tune_pad] or CFG.menu_pads[2]).label,
           desc = "Sliders + prices page pad." })
    local units_row: any
    units_row = UI.action("Speed units", function()
        CFG.speed_unit = (CFG.speed_unit + 1) % 2
        save_cfg()
        units_row.badge = if CFG.speed_unit == 1 then "KM/H" else "MPH"
        local live = CFG.options_menu:get("speed_units")
        if live ~= nil then
            live.badge = units_row.badge
        end
        set_status("Speed units: " .. units_row.badge)
    end, { id = "speed_units", badge = if CFG.speed_unit == 1 then "KM/H" else "MPH",
           desc = "Speedometer units: MPH or KM/H." })
    local speedo_row = UI.toggle("Speedometer HUD", CFG.speedo, function(on: boolean)
        CFG.speedo = on
        save_cfg()
        HUD.dirty = true
        if not on and HUD.speed_shown then
            HUD.speed_shown = false
        end
        set_status("Speedometer HUD " .. (if on then "ON" else "OFF"))
    end, { id = "speedo", desc = "ON: speed HUD. OFF: hidden." })
    local drift_meter_row = UI.toggle("Drift meter", CFG.drift_meter, function(on: boolean)
        CFG.drift_meter = on
        save_cfg()
        HUD.dirty = true
        if not on and HUD.drift_visible then
            HUD.drift_visible = false
        end
        set_status("Drift meter " .. (if on then "ON" else "OFF"))
    end, { id = "drift_meter", desc = "ON: drift combo card. OFF: hidden." })
    local hud_full_row = UI.toggle("Full drift HUD", CFG.hud_full, function(on: boolean)
        CFG.hud_full = on
        save_cfg()
        HUD.drift_next = 0.0
        HUD.dirty = true
        set_status("Full drift HUD " .. (if on then "ON" else "OFF (regular card)"))
    end, { id = "hud_full", desc = "ON: slip bar + target + nose/travel arrows + assist line. OFF: regular card." })
    local drive_row = UI.toggle("Custom drivetrain", CFG.drive_enabled, function(on: boolean)
        CFG.drive_enabled = on
        save_cfg()
        DRIVE.on_capability_changed()
        local note = if on and DRIVE.kero.active then " (Kerosene drivetrain active: paused)" else ""
        set_status("Custom drivetrain " .. (if on then "ON" else "OFF") .. note)
        CFG.sync_trans_ui()
    end, { id = "drive_enabled", desc = "Driftify Auto/Manual. OFF = stock." })
    local kero_row = UI.info("Kerosene drivetrain (WIP)", DRIVE.kerosene_text(), {
        id = "kerosene",
        desc = "Kerosene drivetrain state. Hand-off is not fully tested yet.",
    })
    return UI.menu("Options", {
        reset_row,
        key_row,
        pad_row,
        tune_key_row,
        tune_pad_row,
        units_row,
        speedo_row,
        drift_meter_row,
        hud_full_row,
        drive_row,
        kero_row,
        UI.toggle("Auto-apply on entry", CFG.auto_apply, function(on: boolean)
            CFG.auto_apply = on
            save_cfg()
            if on then
                local veh = get_current_vehicle()
                local mh = if veh ~= nil then get_model_hex(veh) else nil
                if veh ~= nil and mh ~= nil then
                    local vkey = veh_key(veh)
                    local mkey = menu_key(veh, mh)
                    CFG.cur_mkey = mkey
                    capture_stock(veh, mh, mkey)
                    if CUR_VKEY ~= vkey or CUR_MH ~= mh then
                        CUR_VKEY = vkey
                        CUR_MH = mh
                        LAST_VEH = veh
                        CUR_TIERS = compute_tiers(veh, mh)
                        current_model_hex = mh
                    end
                    if has_tiers(CUR_TIERS) then
                        local okn, total, mism = apply_for_current(veh, mh, vkey, "AUTO_APPLY_ON")
                        sync_ui_from_tiers()
                        refresh_stats(veh)
                        if #mism == 0 then
                            set_status(string.format("Auto-apply ON %d/%d", okn, total))
                        else
                            set_status(string.format("Auto-apply ON %d/%d, %d failed", okn, total, #mism))
                        end
                        return
                    end
                end
            end
            set_status("Auto-apply " .. (if on then "ON" else "OFF"))
        end, { id = "auto_apply", desc = "Apply saved tiers on entry." }),
        UI.toggle("Sticky upgrades", CFG.sticky, function(on: boolean)
            CFG.sticky = on
            save_cfg()
            if on then
                set_status("Sticky ON: keep upgrades on exit")
            else
                set_status("Sticky OFF: stock restored on exit")
            end
        end, { id = "sticky", desc = "ON: upgrades stay on car." }),
    })
end

CFG.options_menu = make_options_menu()

-- Drift scoring tunables (module SC.cfg) + presets -------------------------

local SCORE_KEY = "driftify_scoring_v1"
local SCORE_PRESETS = {
    { id = "casual", label = "Casual", desc = "Forgiving: lower thresholds, longer grace.",
      v = { min_speed = 5.0, min_slip = 12.0, enter_hold = 0.10, steer_grace = 0.40, intent_grace = 0.40,
            bank_hold = 2.0, crash_health_drop = 12.0, q_min = 0.06, pts_per_m = 10.0,
            mult_step = 15.0, mult_inc = 0.5, mult_max = 5.0, angle_full = 55.0, angle_bonus_max = 1.8 } },
    { id = "balanced", label = "Balanced", desc = "Default feel: fair base, tricks pay extra.",
      v = { min_speed = 6.0, min_slip = 15.0, enter_hold = 0.12, steer_grace = 0.30, intent_grace = 0.30,
            bank_hold = 1.4, crash_health_drop = 8.0, q_min = 0.08, pts_per_m = 10.0,
            mult_step = 15.0, mult_inc = 0.5, mult_max = 5.0, angle_full = 60.0, angle_bonus_max = 2.0 } },
    { id = "strict", label = "Strict", desc = "Rewards commitment: tighter gates, bigger payouts.",
      v = { min_speed = 8.0, min_slip = 20.0, enter_hold = 0.15, steer_grace = 0.22, intent_grace = 0.22,
            bank_hold = 1.1, crash_health_drop = 6.0, q_min = 0.12, pts_per_m = 12.0,
            mult_step = 12.0, mult_inc = 0.5, mult_max = 6.0, angle_full = 70.0, angle_bonus_max = 2.5 } },
}
local SCORE_SAVED_FIELDS = {
    "min_speed", "min_slip", "max_slip", "sweet_slip", "soft_slip", "q_min",
    "enter_hold", "steer_grace", "intent_grace", "bank_hold", "crash_lock",
    "crash_health_drop", "crash_speed_drop", "feint_window", "feint_active",
    "mult_step", "mult_inc", "mult_max", "pts_per_m", "min_bank_m",
    "angle_full", "angle_bonus_max", "input_press", "steer_deadzone",
    "manji_base", "manji_cap", "manji_min", "manji_mult",
    "spin_min_speed", "spin_grace", "donut_bonus", "donut_mult",
    "donut_max_speed", "donut_min_slip", "donut_yaw_rate", "donut_hold", "donut_grace",
}
local SCORE_SLIDERS = {
    { id = "sc_min_speed", key = "min_speed", label = "Min speed", min = 3.0, max = 15.0, step = 0.5, fmt = "%.1f m/s", desc = "Lowest speed that can score." },
    { id = "sc_min_slip", key = "min_slip", label = "Min slip", min = 8.0, max = 35.0, step = 1.0, fmt = "%.0f deg", desc = "Slide angle needed to score." },
    { id = "sc_grace", key = "bank_hold", label = "Combo grace", min = 0.6, max = 2.5, step = 0.1, fmt = "%.1f s", desc = "Settled time before a combo banks." },
    { id = "sc_pts", key = "pts_per_m", label = "Points per metre", min = 2.0, max = 30.0, step = 1.0, fmt = "%.0f", desc = "Base points per metre slid." },
    { id = "sc_angle", key = "angle_bonus_max", label = "Angle bonus max", min = 1.0, max = 3.0, step = 0.1, fmt = "x%.1f", desc = "Max angle multiplier." },
    { id = "sc_mult_max", key = "mult_max", label = "Distance mult cap", min = 1.0, max = 10.0, step = 0.5, fmt = "x%.1f", desc = "Cap of the distance multiplier." },
    { id = "sc_trick_scale", key = "trick_scale", label = "Trick bonus scale", min = 0.0, max = 2.0, step = 0.1, fmt = "x%.1f", desc = "Scales trick bonus points." },
}

local function scoring_preset_of(id: string): any
    for _, p in ipairs(SCORE_PRESETS) do
        if p.id == id then
            return p
        end
    end
    return SCORE_PRESETS[2]
end

local function scoring_match_preset(): string
    for _, p in ipairs(SCORE_PRESETS) do
        local same = true
        for k, v in pairs(p.v) do
            if math.abs((SC.cfg[k] or 0.0) - v) > 1e-6 then
                same = false
                break
            end
        end
        if same then
            return p.id
        end
    end
    return "custom"
end

local function save_scoring()
    local out: { [string]: any } = {}
    for _, k in ipairs(SCORE_SAVED_FIELDS) do
        out[k] = SC.cfg[k]
    end
    out.tricks_enabled = SC.cfg.tricks_enabled == true
    out.trick_scale = SC.cfg.trick_scale
    local spins = {}
    for i, sp in ipairs(SC.cfg.spins) do
        spins[i] = { deg = sp.deg, label = sp.label, bonus = sp.bonus, mult = sp.mult }
    end
    out.spins = spins
    pcall(vise.storage.set, SCORE_KEY, out)
end

local function load_scoring()
    local ok, v = pcall(vise.storage.get, SCORE_KEY)
    if ok and type(v) == "table" then
        local t = v :: any
        for _, k in ipairs(SCORE_SAVED_FIELDS) do
            if type(t[k]) == "number" and t[k] == t[k] then
                SC.cfg[k] = t[k]
            end
        end
        if type(t.tricks_enabled) == "boolean" then
            SC.cfg.tricks_enabled = t.tricks_enabled
        end
        if type(t.trick_scale) == "number" and t.trick_scale == t.trick_scale then
            SC.cfg.trick_scale = math.clamp(t.trick_scale, 0.0, 3.0)
        end
        if type(t.spins) == "table" then
            for i, sp in ipairs(SC.cfg.spins) do
                local s2 = t.spins[i]
                if type(s2) == "table" then
                    if type(s2.label) == "string" and s2.label ~= "" then
                        sp.label = s2.label
                    end
                    if type(s2.bonus) == "number" and s2.bonus == s2.bonus and s2.bonus >= 0.0 then
                        sp.bonus = s2.bonus
                    end
                    if type(s2.mult) == "number" and s2.mult == s2.mult and s2.mult >= 0.0 then
                        sp.mult = s2.mult
                    end
                end
            end
        end
    end
    CFG.score_preset = scoring_match_preset()
end

local function sync_scoring_ui()
    local m = CFG.scoring_menu
    if m == nil then
        return
    end
    for _, d in ipairs(SCORE_SLIDERS) do
        local r = m:get(d.id)
        if r ~= nil then
            r.value = SC.cfg[d.key]
        end
    end
    local tr = m:get("sc_tricks")
    if tr ~= nil then
        tr.value = SC.cfg.tricks_enabled == true
    end
    local pr = m:get("sc_preset")
    if pr ~= nil then
        local p = scoring_preset_of(CFG.score_preset or "balanced")
        if CFG.score_preset == "custom" then
            pr.badge = "Custom"
            pr.desc = "Custom values. Press to cycle presets."
        else
            pr.badge = p.label
            pr.desc = p.desc
        end
    end
end

CFG.make_scoring_rows = function(): { any }
    local rows: { any } = {}
    local function changed()
        CFG.score_preset = scoring_match_preset()
        sync_scoring_ui()
        save_scoring()
    end
    table.insert(rows, UI.action("Preset", function()
        local idx = 1
        if CFG.score_preset ~= "custom" then
            for i, p in ipairs(SCORE_PRESETS) do
                if p.id == CFG.score_preset then
                    idx = (i % #SCORE_PRESETS) + 1
                    break
                end
            end
        end
        local p = SCORE_PRESETS[idx]
        for k, val in pairs(p.v) do
            SC.cfg[k] = val
        end
        CFG.score_preset = p.id
        sync_scoring_ui()
        save_scoring()
        set_status("Scoring preset: " .. p.label)
    end, { id = "sc_preset", badge = scoring_preset_of(CFG.score_preset or "balanced").label, desc = "" }))
    for _, d in ipairs(SCORE_SLIDERS) do
        table.insert(rows, UI.slider(d.label, {
            id = d.id, min = d.min, max = d.max, step = d.step,
            value = SC.cfg[d.key], format = d.fmt, desc = d.desc,
        }, function(v: number)
            local steps = math.floor((math.clamp(v, d.min, d.max) - d.min) / d.step + 0.5)
            local val = math.min(d.max, d.min + steps * d.step)
            val = math.floor(val * 1000.0 + 0.5) / 1000.0
            SC.cfg[d.key] = val
            changed()
            set_status(string.format("%s: " .. d.fmt, d.label, val))
        end))
    end
    table.insert(rows, UI.toggle("Trick bonuses", SC.cfg.tricks_enabled == true, function(on: boolean)
        SC.cfg.tricks_enabled = on
        changed()
        set_status("Trick bonuses " .. (if on then "ON" else "OFF"))
    end, { id = "sc_tricks", desc = "ON: manji / spin / donut bonuses." }))
    return rows
end

-- Slider interval setting (top row of every menu that has sliders): how many
-- slider steps one left/right bump moves (5 / 10 / 25 / 50 / 100).
local SLIDER_INTERVALS = { 1, 5, 10, 25, 50, 100 }
local SLIDER_INTERVAL_ROWS: { any } = {}

local function make_slider_interval_row(): any
    local cur = CFG.slider_interval or 5
    local idx = 1
    for i, n in ipairs(SLIDER_INTERVALS) do
        if n == cur then
            idx = i
        end
    end
    local row = UI.choice("Slider interval", { "1", "5", "10", "25", "50", "100" }, idx,
        function(_opt: string, i: number, _list: any, _r: any)
            CFG.slider_interval = SLIDER_INTERVALS[i] or 5
            UI.slider_interval = CFG.slider_interval
            for _, rr in ipairs(SLIDER_INTERVAL_ROWS) do
                rr.index = i
            end
            save_cfg()
            set_status("Slider interval: " .. tostring(CFG.slider_interval) .. " ticks per bump")
        end, { id = "slider_interval", desc = "Steps one left/right press moves on big sliders: 1 / 5 / 10 / 25 / 50 / 100. Small ladders (Rear Grip, Drift Kit) always move 1." })
    table.insert(SLIDER_INTERVAL_ROWS, row)
    return row
end

local function make_trans_menu(): any
    local mode_row = UI.choice("Mode", DRIVE.mode_names, 1, function(_opt: string, idx: number)
        local veh = get_current_vehicle()
        local mh = if veh ~= nil then get_model_hex(veh) else nil
        local mkey = if veh ~= nil and mh ~= nil then menu_key(veh, mh) else nil
        if not DRIVE.set_mode(veh, mkey, math.clamp(idx - 1, 0, 2)) then
            CFG.sync_trans_ui()
        end
    end, { id = "trans_mode", desc = "Stock / Driftify Auto / Manual." })
    local drift_gc_row = UI.choice("Drift gear control", { "Off", "Hold", "Smart" },
        math.clamp(CFG.drift_gear_ctrl or 0, 0, 2) + 1, function(_opt: string, idx: number)
            CFG.drift_gear_ctrl = math.clamp(idx - 1, 0, 2)
            save_cfg()
            local names = { "Off", "Hold", "Smart" }
            set_status("Drift gear control: " .. (names[CFG.drift_gear_ctrl + 1] or "?"))
        end, { id = "drift_gear_ctrl", desc = "Driftify Auto while sliding: Hold = freeze gear; Smart = hold + safe shifts." })
    local drift_up_row = UI.slider("Drift upshift RPM", {
        id = "drift_up_rpm",
        min = 1000, max = 12000, step = 100,
        value = CFG.drift_up_rpm,
        format = "%d",
        desc = "Smart: upshift while sliding only above this RPM (opening up).",
    }, function(v: number)
        CFG.drift_up_rpm = math.clamp(math.floor(v + 0.5), 1000, 12000)
        save_cfg()
    end)
    local drift_down_row = UI.slider("Drift downshift RPM", {
        id = "drift_down_rpm",
        min = 0, max = 12000, step = 100,
        value = CFG.drift_down_rpm,
        format = "%d",
        desc = "Smart: downshift while sliding only below this RPM (shallow, off throttle).",
    }, function(v: number)
        CFG.drift_down_rpm = math.clamp(math.floor(v + 0.5), 0, 12000)
        save_cfg()
    end)
    local drift_cap_row = UI.slider("Drift shift angle cap", {
        id = "drift_angle_cap",
        min = 1, max = 90, step = 1,
        value = CFG.drift_angle_cap,
        format = "%.0f deg",
        desc = "Smart: max slip angle for a mid-drift upshift.",
    }, function(v: number)
        CFG.drift_angle_cap = math.clamp(math.floor(v + 0.5), 1, 90)
        save_cfg()
    end)
    local gear_row = UI.info("Gear", "-", { id = "trans_gear", desc = "Current gear / mode." })
    local up_rpm_row = UI.slider("Upshift RPM", {
        id = "shift_up_rpm",
        min = 1000, max = 12000, step = 100,
        value = DRIVE.up_rpm_of(CFG.cur_mkey),
        format = "%d",
        desc = "Auto upshift RPM.",
    }, function(v: number)
        local veh = get_current_vehicle()
        local mh = if veh ~= nil then get_model_hex(veh) else nil
        if veh == nil or mh == nil then
            set_status("Get into a vehicle first")
            CFG.sync_trans_ui()
            return
        end
        local mkey = menu_key(veh, mh)
        CFG.drive_up_rpms[mkey] = math.clamp(math.floor(v / 100 + 0.5) * 100, 1000, 12000)
        save_tiers()
        CFG.sync_trans_ui()
        set_status(string.format("Upshift RPM: %d", CFG.drive_up_rpms[mkey]))
    end)
    local down_rpm_row = UI.slider("Downshift RPM", {
        id = "shift_down_rpm",
        min = 0, max = 12000, step = 100,
        value = DRIVE.down_rpm_of(CFG.cur_mkey),
        format = "%d",
        desc = "Auto downshift RPM.",
    }, function(v: number)
        local veh = get_current_vehicle()
        local mh = if veh ~= nil then get_model_hex(veh) else nil
        if veh == nil or mh == nil then
            set_status("Get into a vehicle first")
            CFG.sync_trans_ui()
            return
        end
        local mkey = menu_key(veh, mh)
        CFG.drive_down_rpms[mkey] = math.clamp(math.floor(v / 100 + 0.5) * 100, 0, 12000)
        save_tiers()
        CFG.sync_trans_ui()
        set_status(string.format("Downshift RPM: %d", CFG.drive_down_rpms[mkey]))
    end)
    local up_key_row = UI.action("Shift up key", function()
        CFG.shift_up_key = DRIVE.cycle_key(CFG.shift_up_key, CFG.shift_down_key)
        save_cfg()
        CFG.sync_trans_ui()
        set_status("Shift up key: " .. CFG.shift_up_key)
    end, { id = "shift_up_key", badge = CFG.shift_up_key,
           desc = "Cycles the keyboard key for Manual upshifts." })
    local down_key_row = UI.action("Shift down key", function()
        CFG.shift_down_key = DRIVE.cycle_key(CFG.shift_down_key, CFG.shift_up_key)
        save_cfg()
        CFG.sync_trans_ui()
        set_status("Shift down key: " .. CFG.shift_down_key)
    end, { id = "shift_down_key", badge = CFG.shift_down_key,
           desc = "Cycles the keyboard key for Manual downshifts." })
    local up_pad_row = UI.action("Shift up pad", function()
        CFG.shift_up_pad = DRIVE.cycle_pad(CFG.shift_up_pad, CFG.shift_down_pad)
        save_cfg()
        CFG.sync_trans_ui()
        set_status("Shift up pad: " .. (CFG.shift_pads[CFG.shift_up_pad] or CFG.shift_pads[1]).label)
    end, { id = "shift_up_pad", badge = (CFG.shift_pads[CFG.shift_up_pad] or CFG.shift_pads[1]).label,
           desc = "Cycles the controller button for Manual upshifts." })
    local down_pad_row = UI.action("Shift down pad", function()
        CFG.shift_down_pad = DRIVE.cycle_pad(CFG.shift_down_pad, CFG.shift_up_pad)
        save_cfg()
        CFG.sync_trans_ui()
        set_status("Shift down pad: " .. (CFG.shift_pads[CFG.shift_down_pad] or CFG.shift_pads[2]).label)
    end, { id = "shift_down_pad", badge = (CFG.shift_pads[CFG.shift_down_pad] or CFG.shift_pads[2]).label,
           desc = "Cycles the controller button for Manual downshifts." })
    local rev_unlock_row: any
    local rev_toggle_row: any
    local rev_delay_row: any
    local function rev_unlock_buy()
        if CFG.reverse_only_unlocked then
            return
        end
        local cost = base_cost_of("reverse_only")
        if not vise.native.available() then
            set_status("Not charged (no cash native)")
            popup("Not charged", "Reverse Only: cash native unavailable")
            return
        end
        local before = CFG.wallet_cached()
        if cost > 0 then
            if before >= 0 and before < cost then
                set_status(string.format("Not enough cash: Reverse Only costs %s", money(cost)))
                popup("Not enough cash", string.format("Reverse Only costs %s (wallet %s)", money(cost), money(before)))
                vise.log(string.format("[driftify] REVERSE ONLY UNLOCK denied price=%d wallet=%d", cost, before))
                return
            end
            local ok, v = pcall(vise.native.call, "VISE::_ADD_CASH", "u32,i64->i64", WALLET, -cost)
            if not ok or type(v) ~= "number" or v < 0 or (before >= 0 and v > before - cost) then
                set_status("Charge failed (cash error)")
                popup("Charge failed", "Reverse Only unlock: cash native error")
                return
            end
            CFG.wallet_cache = v
            if v >= 0 then SHOP_WALLET_LAST = v end
            vise.log(string.format("[driftify] REVERSE ONLY UNLOCK price=%d wallet=%d -> %d", cost, before, v))
        end
        CFG.reverse_only_unlocked = true
        CFG.reverse_only = true
        save_cfg()
        rev_unlock_row.hidden = true
        rev_toggle_row.hidden = false
        rev_toggle_row.value = true
        rev_delay_row.hidden = false
        rev_delay_row.value = CFG.reverse_delay
        CFG.sync_reverse_ui()
        DRIVE.on_capability_changed()
        if CFG.trans_menu ~= nil and CFG.trans_menu.select ~= nil then
            CFG.trans_menu:select("reverse_only")
        end
        set_status("Reverse Only unlocked: ON")
        popup("Driftify", "Reverse Only unlocked. Reverse button now only reverses.")
    end
    rev_unlock_row = UI.action("Unlock Reverse Only", rev_unlock_buy, {
        id = "reverse_only_unlock",
        badge = (function()
            local rc = base_cost_of("reverse_only")
            return if rc > 0 then money(rc) else "Free"
        end)(),
        desc = "One-time unlock: reverse button only reverses. (WIP: reverse timing not working at the moment.)",
        hidden = CFG.reverse_only_unlocked,
    })
    rev_toggle_row = UI.toggle("Reverse only", CFG.reverse_only, function(on: boolean)
        if not CFG.reverse_only_unlocked then
            set_status("Reverse Only is locked")
            rev_toggle_row.value = false
            return
        end
        CFG.reverse_only = on
        save_cfg()
        if not on then
            -- Give the gearbox its stock range back if Reverse Only was
            -- holding gear 0 when the toggle was switched off.
            local veh = get_current_vehicle()
            if veh ~= nil and DRIVE.count >= 2 then
                DRIVE.set_range(veh, DRIVE.count, 0)
            end
            DRIVE.last_max = -99
            DRIVE.last_min = -99
            DRIVE.rev_holding = false
            DRIVE.rev_since = nil
        end
        DRIVE.on_capability_changed()
        CFG.sync_reverse_ui()
        set_status("Reverse Only " .. (if on then "ON" else "OFF"))
    end, { id = "reverse_only", desc = "ON: reverse input only reverses. OFF: stock. (WIP: reverse timing not working at the moment.)", hidden = not CFG.reverse_only_unlocked })
    rev_delay_row = UI.slider("Reverse delay (WIP)", {
        id = "reverse_delay",
        min = 0.0,
        max = 5.0,
        step = 0.05,
        value = CFG.reverse_delay,
        format = "%.2f s",
        desc = "Not working at the moment. Hold time before reverse engages. 0 = instant.",
        hidden = not CFG.reverse_only_unlocked,
    }, function(v: number)
        if not CFG.reverse_only_unlocked then
            set_status("Reverse Only is locked")
            return
        end
        CFG.reverse_delay = math.clamp(math.floor(v * 100.0 + 0.5) / 100.0, 0.0, 5.0)
        save_cfg()
        CFG.sync_reverse_ui()
        set_status(string.format("Reverse delay: %.2fs", CFG.reverse_delay))
    end)
    local range_row = UI.action("Reset gearbox range", function()
        local veh = get_current_vehicle()
        if veh == nil then
            set_status("Get into a vehicle first")
            return
        end
        local count = DRIVE.get_count(veh)
        if count == nil or count < 2 then
            set_status("Gearbox telemetry unavailable")
            return
        end
        DRIVE.set_range(veh, count, 0)
        DRIVE.rev_holding = false
        DRIVE.rev_since = nil
        DRIVE.last_max = count
        DRIVE.last_min = 0
        DRIVE.reassert_at = clock + 0.5
        DRIVE.ensure_engine(veh)
        set_status(string.format("Gearbox range reset (%d gears)", count))
    end, { id = "reset_gearbox", badge = "Free", desc = "Unsticks reverse-only lock / stalled engine." })
    CFG.ui_trans_mode = mode_row
    CFG.ui_trans_gear = gear_row
    CFG.ui_rev_unlock = rev_unlock_row
    CFG.ui_rev_toggle = rev_toggle_row
    CFG.ui_rev_delay = rev_delay_row
    return UI.menu("Transmission", { make_slider_interval_row(), mode_row, drift_gc_row, drift_up_row, drift_down_row, drift_cap_row, gear_row, up_rpm_row, down_rpm_row, up_key_row, down_key_row, up_pad_row, down_pad_row, rev_unlock_row, rev_toggle_row, rev_delay_row, range_row })
end

local function make_assist_menu(): { any }
    local rows: { any } = { make_slider_interval_row() }
    table.insert(rows, UI.choice("Throttle assist", { "Off", "Progressive", "Progressive + slope" },
        math.clamp(CFG.thr_assist or 0, 0, 2) + 1, function(_opt: string, idx: number)
            CFG.thr_assist = math.clamp(idx - 1, 0, 2)
            save_cfg()
            local names = { "Off", "Progressive", "Progressive + slope" }
            set_status("Throttle assist: " .. (names[CFG.thr_assist + 1] or "?"))
        end, { id = "thr_assist", desc = "Progressive throttle + downhill slope trim." }))
    table.insert(rows, UI.slider("Throttle curve", {
        id = "thr_curve", min = 1.0, max = 3.0, step = 0.05, value = CFG.thr_curve,
        format = "%.2f", desc = "Higher = softer tip-in (throttle^expo).",
    }, function(v: number)
        CFG.thr_curve = math.clamp(math.floor(v * 100.0 + 0.5) / 100.0, 1.0, 3.0)
        save_cfg()
    end))
    table.insert(rows, UI.slider("Slope trim", {
        id = "thr_slope", min = 0.0, max = 1.0, step = 0.05, value = CFG.thr_slope,
        format = "%.2f", desc = "Downhill power trim strength (Progressive + slope).",
    }, function(v: number)
        CFG.thr_slope = math.clamp(math.floor(v * 100.0 + 0.5) / 100.0, 0.0, 1.0)
        save_cfg()
    end))
    table.insert(rows, UI.toggle("Engine-brake softening", (CFG.thr_ebrake or 0) ~= 0, function(on: boolean)
        CFG.thr_ebrake = if on then 1 else 0
        save_cfg()
        set_status("Engine-brake softening " .. (if on then "ON" else "OFF"))
    end, { id = "thr_ebrake", desc = "ON: small power floor while sliding off throttle." }))
    table.insert(rows, UI.choice("Nose guard", { "Off", "Soft", "Medium", "Strong" },
        math.clamp(CFG.nose_guard or 0, 0, 3) + 1, function(_opt: string, idx: number)
            CFG.nose_guard = math.clamp(idx - 1, 0, 3)
            save_cfg()
            local names = { "Off", "Soft", "Medium", "Strong" }
            set_status("Nose guard: " .. (names[CFG.nose_guard + 1] or "?"))
        end, { id = "nose_guard", desc = "Trims power when slip passes the target angle and keeps growing." }))
    table.insert(rows, UI.slider("Nose target angle", {
        id = "nose_target", min = 15, max = 80, step = 1, value = CFG.nose_target,
        format = "%.0f deg", desc = "The drift angle the nose guard protects (where you want the nose).",
    }, function(v: number)
        CFG.nose_target = math.clamp(math.floor(v + 0.5), 15, 80)
        save_cfg()
    end))
    return rows
end

local function make_drift_rows(): { any }
    local rows: { any } = {
        UI.info("Car", "Not in a vehicle", { id = "car_name", desc = "Per-car upgrades." }),
        UI.info("Status", status_text, { id = "status" }),
    }
    for _, r in ipairs(make_tier_rows("drift")) do
        table.insert(rows, r)
    end
    local dt_unlock_row: any
    local dt_layout_row: any
    local function dt_unlock_buy()
        if CFG.drivetrain_unlocked then
            return
        end
        local cost = base_cost_of("drivetrain_swap")
        if not vise.native.available() then
            set_status("Not charged (no cash native)")
            popup("Not charged", "Drivetrain: cash native unavailable")
            return
        end
        local before = CFG.wallet_cached()
        if cost > 0 then
            if before >= 0 and before < cost then
                set_status(string.format("Not enough cash: Drivetrain costs %s", money(cost)))
                popup("Not enough cash", string.format("Drivetrain costs %s (wallet %s)", money(cost), money(before)))
                vise.log(string.format("[driftify] DRIVETRAIN UNLOCK denied price=%d wallet=%d", cost, before))
                return
            end
            local ok, v = pcall(vise.native.call, "VISE::_ADD_CASH", "u32,i64->i64", WALLET, -cost)
            if not ok or type(v) ~= "number" or v < 0 or (before >= 0 and v > before - cost) then
                set_status("Charge failed (cash error)")
                popup("Charge failed", "Drivetrain unlock: cash native error")
                return
            end
            CFG.wallet_cache = v
            if v >= 0 then SHOP_WALLET_LAST = v end
            vise.log(string.format("[driftify] DRIVETRAIN UNLOCK price=%d wallet=%d -> %d", cost, before, v))
        end
        CFG.drivetrain_unlocked = true
        save_cfg()
        dt_unlock_row.hidden = true
        dt_layout_row.hidden = false
        CFG.sync_drivetrain_ui()
        if CFG.drivetrain_menu ~= nil and CFG.drivetrain_menu.select ~= nil then
            CFG.drivetrain_menu:select("drivetrain_layout")
        end
        set_status("Drivetrain swap unlocked")
        popup("Driftify", "Drivetrain swap unlocked. Choose RWD / AWD / FWD per car.")
    end
    local function dt_cycle()
        if not CFG.drivetrain_unlocked then
            set_status("Drivetrain swap is locked")
            return
        end
        local veh = get_current_vehicle()
        local mh = if veh ~= nil then get_model_hex(veh) else nil
        if veh == nil or mh == nil then
            set_status("Get into a vehicle first")
            return
        end
        local vkey = veh_key(veh)
        local mkey = menu_key(veh, mh)
        local cur_name = DRIVE.layout_of(CFG.layout_bias_of(mkey))
        local next_bias = if cur_name == "RWD" then 0.5 elseif cur_name == "AWD" then 1.0 else 0.0
        local prev_bias = CFG.drive_layouts[mkey]
        CFG.drive_layouts[mkey] = next_bias
        CFG.cur_mkey = mkey
        capture_stock(veh, mh, mkey)
        if CUR_VKEY ~= vkey or CUR_MH ~= mh then
            CUR_VKEY = vkey
            CUR_MH = mh
            LAST_VEH = veh
            CUR_TIERS = compute_tiers(veh, mh)
            current_model_hex = mh
        end
        -- Write fDriveBiasFront (traction/stability split) AND the per-wheel
        -- drive weights/flags (what actually decides which wheels are driven).
        -- The wheel override takes effect immediately, without re-entering the car.
        local cur_bias = get_handling(veh, "fDriveBiasFront")
        local set_ok = set_handling(veh, "fDriveBiasFront", next_bias)
        local rb_bias = get_handling(veh, "fDriveBiasFront")
        local ok_bias = set_ok and rb_bias ~= nil and math.abs(rb_bias - next_bias) <= 0.001
        local next_mode = CFG.drive_layout_mode(next_bias)
        local ok_layout = CFG.apply_drive_layout(veh, next_mode)
        local layout_name = DRIVE.layout_of(next_bias)
        if ok_bias and ok_layout then
            save_tiers()
            DRIVE.layout = layout_name
            DRIVE.applied_layout[mkey] = next_bias
            vise.log(string.format("[driftify] APPLY DRIVETRAIN model=%s ok=2/2 bias=%.2f mode=%d", mh, next_bias, next_mode))
        else
            CFG.drive_layouts[mkey] = prev_bias
            -- Put the previous bias and wheel drive layout back on failure.
            if cur_bias ~= nil then
                set_handling(veh, "fDriveBiasFront", cur_bias)
            end
            CFG.apply_drive_layout(veh, if prev_bias ~= nil then CFG.drive_layout_mode(prev_bias) else 0)
            DRIVE.layout = DRIVE.layout_of(CFG.layout_bias_of(mkey))
            vise.log(string.format("[driftify] DRIVETRAIN FAILED model=%s want=%.2f got=%s was=%s set=%s wheels=%s",
                mh, next_bias, tostring(rb_bias), tostring(cur_bias), tostring(set_ok), tostring(ok_layout)))
        end
        sync_ui_from_tiers()
        CFG.sync_drivetrain_ui()
        refresh_stats(veh)
        if ok_bias and ok_layout then
            set_status(string.format("Drivetrain: %s (wheels updated)", layout_name))
        else
            set_status(string.format("Drivetrain %s: failed", layout_name))
        end
    end
    dt_unlock_row = UI.action("Unlock Drivetrain Swap", dt_unlock_buy, {
        id = "drivetrain_unlock",
        badge = (function()
            local dc = base_cost_of("drivetrain_swap")
            return if dc > 0 then money(dc) else "Free"
        end)(),
        desc = "One-time RWD / AWD / FWD unlock.",
        hidden = CFG.drivetrain_unlocked,
    })
    dt_layout_row = UI.action("Drivetrain Layout", dt_cycle, {
        id = "drivetrain_layout",
        badge = DRIVE.layout_of(CFG.layout_bias_of(CFG.cur_mkey)),
        desc = "RWD -> AWD -> FWD. Switches which wheels are actually driven, live.",
        hidden = not CFG.drivetrain_unlocked,
    })
    CFG.ui_dt_unlock = dt_unlock_row
    CFG.ui_dt_layout = dt_layout_row
    CFG.drivetrain_menu = UI.menu("Drivetrain", { dt_unlock_row, dt_layout_row })
    table.insert(rows, UI.submenu("Drivetrain", CFG.drivetrain_menu, {
        id = "drivetrain_menu", desc = "RWD / AWD / FWD swap: changes the driven axle(s) while you stay in the car.",
    }))
    -- Drift Settings: Front Grip is a one-time unlock (default $20,000, price
    -- editable in Prices) that reveals a 0.50-0.85 fTractionBias slider.
    local unlock_row: any
    local slider_row: any
    local function front_unlock_buy()
        if CFG.front_grip_unlocked then
            return
        end
        local cost = base_cost_of("front_grip")
        if not vise.native.available() then
            set_status("Not charged (no cash native)")
            popup("Not charged", "Front Grip: cash native unavailable")
            return
        end
        local before = CFG.wallet_cached()
        if cost > 0 then
            if before >= 0 and before < cost then
                set_status(string.format("Not enough cash: Front Grip costs %s", money(cost)))
                popup("Not enough cash", string.format("Front Grip costs %s (wallet %s)", money(cost), money(before)))
                vise.log(string.format("[driftify] FRONT GRIP UNLOCK denied price=%d wallet=%d", cost, before))
                return
            end
            local ok, v = pcall(vise.native.call, "VISE::_ADD_CASH", "u32,i64->i64", WALLET, -cost)
            if not ok or type(v) ~= "number" or v < 0 or (before >= 0 and v > before - cost) then
                set_status("Charge failed (cash error)")
                popup("Charge failed", "Front Grip unlock: cash native error")
                return
            end
            CFG.wallet_cache = v
            if v >= 0 then SHOP_WALLET_LAST = v end
            vise.log(string.format("[driftify] FRONT GRIP UNLOCK price=%d wallet=%d -> %d", cost, before, v))
        end
        CFG.front_grip_unlocked = true
        save_cfg()
        unlock_row.hidden = true
        slider_row.hidden = false
        slider_row.value = front_grip_of(CFG.cur_mkey)
        CFG.sync_front_grip_ui()
        if CFG.drift_settings_menu ~= nil and CFG.drift_settings_menu.select ~= nil then
            CFG.drift_settings_menu:select("front_grip_slider")
        end
        set_status("Front Grip unlocked")
        popup("Driftify", "Front Grip unlocked. Set it per car.")
    end
    unlock_row = UI.action("Unlock Front Grip", front_unlock_buy, {
        id = "front_grip_unlock",
        badge = (function()
            local fp = base_cost_of("front_grip")
            return if fp > 0 then money(fp) else "Free"
        end)(),
        desc = "One-time Front Grip unlock.",
        hidden = CFG.front_grip_unlocked,
    })
    slider_row = UI.slider("Front Traction Bias", {
        id = "front_grip_slider",
        min = GRIP_SETS.front_min,
        max = GRIP_SETS.front_max,
        step = 0.01,
        value = front_grip_of(CFG.cur_mkey),
        format = "%.2f",
        desc = "Per car: front share of traction 0.00-1.00 (default = this car's stock); higher loosens the rear.",
        hidden = not CFG.front_grip_unlocked,
    }, function(v: number)
        if not CFG.front_grip_unlocked then
            set_status("Front Grip is locked")
            return
        end
        local val = math.clamp(math.floor(v * 100.0 + 0.5) / 100.0, GRIP_SETS.front_min, GRIP_SETS.front_max)
        slider_row.value = val
        local live_slider = if CFG.drift_settings_menu ~= nil then CFG.drift_settings_menu:get("front_grip_slider") else nil
        if live_slider ~= nil then
            live_slider.value = val
        end
        local veh = get_current_vehicle()
        local mh = if veh ~= nil then get_model_hex(veh) else nil
        if veh == nil or mh == nil then
            set_status("Get into a vehicle first")
            if live_slider ~= nil then
                live_slider.value = 0.5
            end
            return
        end
        local vkey = veh_key(veh)
        local mkey = menu_key(veh, mh)
        CFG.cur_mkey = mkey
        capture_stock(veh, mh, mkey)
        if CUR_VKEY ~= vkey or CUR_MH ~= mh then
            CUR_VKEY = vkey
            CUR_MH = mh
            LAST_VEH = veh
            CUR_TIERS = compute_tiers(veh, mh)
            current_model_hex = mh
        end
        -- Per car: store the bias only when it differs from this car's stock.
        local sb = front_bias_stock(mkey)
        CFG.front_grips[mkey] = if math.abs(val - sb) > 0.005 then val else nil
        save_tiers()
        local okn, total, mism = apply_for_current(veh, mh, vkey, "FRONT_GRIP")
        sync_ui_from_tiers()
        refresh_stats(veh)
        if #mism == 0 then
            set_status(string.format("Front Grip %.2f (%d/%d)", val, okn, total))
        else
            set_status(string.format("Front Grip %.2f: %d failed", val, #mism))
        end
    end)
    CFG.ui_front_unlock = unlock_row
    CFG.ui_front_slider = slider_row
    CFG.drift_settings_menu = UI.menu("Drift Settings", { make_slider_interval_row(), unlock_row, slider_row })
    table.insert(rows, UI.submenu("Drift Settings", CFG.drift_settings_menu, {
        id = "drift_settings", desc = "Front Grip.",
    }))
    CFG.scoring_menu = UI.menu("Scoring", CFG.make_scoring_rows())
    sync_scoring_ui()
    table.insert(rows, UI.submenu("Scoring", CFG.scoring_menu, {
        id = "scoring", desc = "Drift scoring presets and tunables.",
    }))
    table.insert(rows, UI.submenu("Options", CFG.options_menu, {
        id = "options", desc = "Reset, keys, toggles.",
    }))
    return rows
end

local function make_handling_rows(): { any }
    local rows: { any } = {
        UI.info("Car", "Not in a vehicle", { id = "car_name", desc = "Per-car upgrades." }),
        UI.info("Status", status_text, { id = "status" }),
    }
    CFG.traction_menu = UI.menu("Traction", make_tier_rows("traction"))
    CFG.trans_menu = make_trans_menu()
    CFG.assist_menu = UI.menu("Drift Assists", make_assist_menu())
    local inserted_traction = false
    local inserted_trans = false
    for _, r in ipairs(make_tier_rows("handling")) do
        table.insert(rows, r)
        if r.id == "engine_power" then
            table.insert(rows, UI.submenu("Traction", CFG.traction_menu, {
                id = "traction", desc = "Launch grip + high-speed grip.",
            }))
            inserted_traction = true
        end
        if r.id == "final_drive" then
            table.insert(rows, UI.submenu("Transmission", CFG.trans_menu, {
                id = "transmission", desc = "Stock / Auto / Manual gearbox.",
            }))
            inserted_trans = true
        end
    end
    if not inserted_traction then
        table.insert(rows, UI.submenu("Traction", CFG.traction_menu, {
            id = "traction", desc = "Launch grip + high-speed grip.",
        }))
    end
    if not inserted_trans then
        table.insert(rows, UI.submenu("Transmission", CFG.trans_menu, {
            id = "transmission", desc = "Stock / Auto / Manual gearbox.",
        }))
    end
    table.insert(rows, UI.submenu("Drift Assists", CFG.assist_menu, {
        id = "drift_assists", desc = "Throttle curve, slope trim, nose guard.",
    }))
    table.insert(rows, UI.submenu("Options", CFG.options_menu, {
        id = "options", desc = "Reset, keys, toggles.",
    }))
    return rows
end

local function make_stats_rows(): { any }
    local rows: { any } = {
        UI.action("Refresh car stats", function()
            local veh = get_current_vehicle()
            if veh == nil then
                set_status("Not in a vehicle")
                return
            end
            refresh_stats(veh)
            set_status("Car stats refreshed")
        end, { id = "st_refresh", badge = "Free" }),
        UI.info("Car", "-", { id = "st_title" }),
        UI.info("Model", "-", { id = "st_model" }),
        UI.info("Class", "-", { id = "st_class" }),
        UI.info("Est. speed", "-", { id = "st_speed" }),
        UI.info("Engine", "-", { id = "st_engine" }),
        UI.info("Body", "-", { id = "st_body" }),
        UI.info("Mod kit", "-", { id = "st_kit" }),
        UI.info("Drift Setup", "-", { id = "st_driftitem" }),
        UI.header("Handling"),
    }
    for _, f in ipairs(STATS_FIELDS) do
        table.insert(rows, UI.info(f[2], "-", { id = "st_f_" .. f[1] }))
    end
    return rows
end

local function make_club_rows(): { any }
    local rows: { any } = {
        UI.info("Rank", "-", { id = "club_rank", desc = "Drift to earn points and cash." }),
        UI.info("Career", "0 pts", { id = "club_points", desc = "All banked Drift Points." }),
        UI.info("Next", "-", { id = "club_next" }),
        UI.info("Combo", "0 pts", { id = "club_combo", desc = string.format("%d+ deg slip, throttle/handbrake + steer; banks %.1f s after.", math.floor(SC.cfg.min_slip), SC.cfg.bank_hold) }),
        UI.info("Multiplier", "x1.0", { id = "club_mult", desc = "Dist +0.5x/15m (x5); angle x2." }),
        UI.info("Best", "0 pts", { id = "club_best", desc = "Best single banked combo." }),
        UI.info("Earned", "$0", { id = "club_earned", desc = "Rank cash bonuses." }),
        UI.action("Bank combo now", function()
            if RUN.combo_dist >= SC.cfg.min_bank_m and RUN.combo >= 1.0 then
                bank_combo()
                sync_club_ui()
            else
                set_status("No drift combo to bank")
            end
        end, { id = "club_bank", badge = "Free", desc = "Bank current combo." }),
    }
    table.insert(rows, UI.submenu("Scoring", CFG.scoring_menu, {
        id = "scoring_club", desc = "Drift scoring presets and tunables.",
    }))
    return rows
end

local function make_price_rows(): { any }
    local rows: { any } = { make_slider_interval_row() }
    for _, entry in ipairs(PRICE_ENTRIES) do
        local c = base_cost_of(entry.id)
        local maxp = math.max(50000, c)
        table.insert(rows, UI.slider(entry.label, {
            id = "pr_" .. entry.id,
            min = 0,
            max = maxp,
            step = if maxp > 100000 then 2500 else PRICE_EDIT_STEP,
            value = c,
            format = "$%d",
            -- Accept on the row opens the numeric keyboard (shared slider
            -- typing): keep the typed amount exact and allow up to MAX_PRICE.
            exact_type = true,
            type_max = MAX_PRICE,
            desc = if entry.id == "front_grip" or entry.id == "drivetrain_swap" or entry.id == "reverse_only" then "One-time unlock price." else "T2 x2.5, T3 x5.",
        }, function(v: number)
            confirm_clear()
            PRICES[entry.id] = math.clamp(math.floor(v), 0, MAX_PRICE)
            save_prices()
            refresh_price_ui()
            set_status(string.format("Price %s = %s", entry.label, money(base_cost_of(entry.id))))
        end))
    end
    local zero_row = UI.action("Set all prices to $0", function()
        set_all_prices_free()
    end, { id = "pr_zero", desc = "One press: all free." })
    table.insert(rows, zero_row)
    return rows
end

CFG.sync_sliders_ui = function()
    if CFG.tune_page == nil then
        return
    end
    local list = CFG.tune_page.tabs[1].list
    local mkey = CFG.cur_mkey
    local cr = list:get("sl_car")
    if cr ~= nil then
        cr.text = if current_model_hex == nil then "Not in a vehicle"
            else vehicle_display_name(current_model_hex) .. (if SLIDE.has(mkey) then "  custom" else "")
    end
    for _, d in ipairs(SLIDE.defs) do
        local r = list:get("sl_" .. d.id)
        if r ~= nil then
            -- Slider top = the multiplier that hits the plugin's hard field limit
            -- for this car (drift/sliders.luau dyn_max).
            r.max = Sliders.dyn_max(d, if mkey ~= nil then STOCK[mkey] else nil, GRIP_SETS.all, GRIP_SETS.defaults)
            r.value = math.clamp(SLIDE.value_of(mkey, CUR_TIERS, d), d.min, r.max)
            r.desc = d.desc .. (if SLIDE.override_of(mkey, d.id) ~= nil then " [custom]" else " [tier]")
        end
    end
end

CFG.on_slider_change = function(d: any, v: number)
    local val = SLIDE.snap(d, v)
    local row = if CFG.tune_page ~= nil then CFG.tune_page.tabs[1].list:get("sl_" .. d.id) else nil
    if row ~= nil then
        row.value = val
    end
    local veh = get_current_vehicle()
    local mh = if veh ~= nil then get_model_hex(veh) else nil
    if veh == nil or mh == nil then
        set_status("Get into a vehicle first")
        CFG.sync_sliders_ui()
        return
    end
    local vkey = veh_key(veh)
    local mkey = menu_key(veh, mh)
    CFG.cur_mkey = mkey
    capture_stock(veh, mh, mkey)
    if CUR_VKEY ~= vkey or CUR_MH ~= mh then
        CUR_VKEY, CUR_MH, LAST_VEH = vkey, mh, veh
        CUR_TIERS = compute_tiers(veh, mh)
        current_model_hex = mh
    end
    local ov = CFG.slider_overrides[mkey] or {}
    if math.abs(val - SLIDE.tier_value(d, CUR_TIERS)) <= d.step * 0.51 then
        ov[d.id] = nil
    else
        ov[d.id] = val
    end
    CFG.slider_overrides[mkey] = if next(ov) ~= nil then ov else nil
    save_tiers()
    local okn, total, mism = apply_for_current(veh, mh, vkey, "SLIDER " .. d.id)
    sync_ui_from_tiers()
    CFG.sync_sliders_ui()
    refresh_stats(veh)
    local shown = string.format(d.fmt, val)
    if #mism == 0 then
        set_status(string.format("%s %s (%d/%d)", d.label, shown, okn, total))
    else
        set_status(string.format("%s %s: %d failed", d.label, shown, #mism))
    end
end

CFG.make_slider_rows = function(): { any }
    local rows: { any } = {
        make_slider_interval_row(),
        UI.info("Car", "Not in a vehicle", { id = "sl_car", desc = "Per-car custom tune; sliders override tiers." }),
    }
    for _, d in ipairs(SLIDE.defs) do
        table.insert(rows, UI.slider(d.label, {
            id = "sl_" .. d.id,
            min = d.min, max = d.max, step = d.step, value = d.default,
            format = d.fmt, desc = d.desc,
        }, function(v: number)
            CFG.on_slider_change(d, v)
        end))
    end
    local reset_row: any
    reset_row = UI.action("Reset sliders to tiers", function()
        if not confirm_arm("sl_reset", "clear custom sliders") then
            return
        end
        local veh = get_current_vehicle()
        local mh = if veh ~= nil then get_model_hex(veh) else nil
        if veh == nil or mh == nil then
            set_status("Get into a vehicle first")
            return
        end
        local vkey = veh_key(veh)
        local mkey = menu_key(veh, mh)
        CFG.cur_mkey = mkey
        CFG.slider_overrides[mkey] = nil
        save_tiers()
        local okn, total, mism = apply_for_current(veh, mh, vkey, "SLIDER_RESET")
        sync_ui_from_tiers()
        CFG.sync_sliders_ui()
        refresh_stats(veh)
        if #mism == 0 then
            set_status(string.format("Sliders reset (%d/%d)", okn, total))
        else
            set_status(string.format("Sliders reset: %d failed", #mism))
        end
    end, { id = "sl_reset", badge = "Free", desc = "Clear custom sliders; back to tier/stock values." })
    CONFIRM_ROW["sl_reset"] = reset_row
    CONFIRM_BACKUP["sl_reset"] = "Free"
    table.insert(rows, reset_row)
    return rows
end

-- Build the page after loading saved state

load_cfg()
UI.slider_interval = CFG.slider_interval or 5
load_scoring()
load_prices()
load_tiers()
load_stock()
load_club()

Teleport.init({
    ui = UI,
    status = set_status,
    popup = popup,
    reserved = function(k: string): boolean
        return k == CFG.menu_key or k == CFG.tune_key or k == CFG.shift_up_key or k == CFG.shift_down_key
    end,
})

page = UI.page({
    title = "Driftify",
    tabs = {
        { name = "Drift", rows = make_drift_rows() },
        { name = "Handling", rows = make_handling_rows() },
        { name = "Stats", rows = make_stats_rows() },
        { name = "Club", rows = make_club_rows() },
        { name = "Teleport", rows = Teleport.make_rows() },
    },
    on_open = function()
        confirm_clear()
        -- Refresh the cached wallet once per menu open (VISE::_ADD_CASH is a
        -- slow native); purchases then check/charge from the cache.
        if vise.native.available() then
            wallet_balance()
        end
        local veh = get_current_vehicle()
        current_model_hex = if veh ~= nil then get_model_hex(veh) else nil
        sync_ui_from_tiers()
        sync_club_ui()
        refresh_price_ui()
        CFG.sync_trans_ui()
        Teleport.on_open()
        if veh ~= nil then
            if page.tab == nil or page.tab == 3 then
                refresh_stats(veh)
                stats_seen_key = veh_key(veh)
            else
                stats_seen_key = nil
            end
        else
            clear_stats()
            stats_seen_key = nil
        end
        stats_elapsed = 0.0
    end,
})

CFG.tune_page = UI.page({
    title = "Driftify Tuning",
    tabs = {
        { name = "Sliders", rows = CFG.make_slider_rows() },
        { name = "Prices", rows = make_price_rows() },
    },
    on_open = function()
        confirm_clear()
        refresh_price_ui()
        CFG.sync_sliders_ui()
    end,
})

list_drift = page.tabs[1].list
list_handling = page.tabs[2].list
list_stats = page.tabs[3].list
list_club = page.tabs[4].list
list_prices = CFG.tune_page.tabs[2].list
CFG.sync_sliders_ui()

UI.register("Driftify", page, { desc = "Per-vehicle tiered drift and performance upgrades, Drift Club and in-game mod shop page. Uses the rebindable Menu key (F5 by default)." })
if UI.input ~= nil and UI.input.bind ~= nil then
    pcall(UI.input.bind, "back", nil, nil, "Esc", nil)
end

if vise.on_unload ~= nil then
    pcall(vise.on_unload, function()
        pcall(DRIVE.detach, nil)
        if game_control_off then
            game_control_off = false
            pcall(vise.native.call, "PLAYER::SET_PLAYER_CONTROL", "i32,i32,i32->", 0, 1, 0)
        end
    end)
end

local function block_game_controls(): boolean
    if not vise.native.available() then
        return false
    end
    for _, h in ipairs(MENU_BLOCK_HASHES) do
        pcall(vise.native.call, "PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, h, true)
        pcall(vise.native.call, "PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 2, h, true)
    end
    pcall(vise.native.call, "PLAYER::SET_PLAYER_CONTROL", "i32,i32,i32->", 0, 0, 0)
    return true
end

-- Direct2D HUD sync (drift meter + speedometer + startup/update notice; no ui_kit)

-- Diagnostic frame-rate / throttle-write / HUD-redraw summary (one PERF line
-- per 5 s). ema = smoothed frame time, used to slow the HUD cards down when the
-- game is already running slowly (each card redraw costs the overlay thread
-- 10-25 ms; fewer redraws when frames are expensive).
local PERF = { time = 0.0, frames = 0, maxdt = 0.0, ema = 0.0333, hud = 0 }

HUD.sync = function()
    local busy = if type(UI.busy) == "function" then UI.busy() else false
    local drift_vis = (not busy) and HUD.drift_visible and CFG.drift_meter
    local speed_vis = (not busy) and HUD.speed_shown and CFG.speedo
    local notice_vis = (not busy) and HUD.notice_visible
    local trick_vis = (not busy) and HUD.trick_visible and HUD.trick_value ~= ""
    local ev = (vise :: any).events
    if type(ev) ~= "table" or type(ev.emit) ~= "function" then
        return
    end
    if not drift_vis and not speed_vis and not notice_vis and not trick_vis then
        if HUD.sync_hidden then
            return
        end
        HUD.sync_hidden = true
        HUD.sync_busy = busy
        HUD.dirty = false
        pcall(ev.emit, "driftify:hud", {
            drift = { visible = false },
            speed = { visible = false },
            notice = { visible = false },
            trick = { visible = false },
        })
        return
    end
    if not HUD.dirty and HUD.sync_busy == busy and not HUD.sync_hidden then
        return
    end
    HUD.dirty = false
    HUD.sync_hidden = false
    HUD.sync_busy = busy
    local payload: any = {}
    if drift_vis then
        payload.drift = {
            visible = true,
            title = HUD.drift_title,
            value = HUD.drift_value,
            lines = { HUD.drift_l1, HUD.drift_l2, HUD.drift_l3 },
            full = HUD.drift_full,
            slip = HUD.drift_slip,
            target = HUD.drift_target,
            state = HUD.drift_state,
            rising = HUD.drift_rising,
            ssl = HUD.drift_ssl,
            yaw = HUD.drift_yaw,
            assist = HUD.drift_assist,
        }
    else
        payload.drift = { visible = false }
    end
    if trick_vis then
        payload.trick = { visible = true, title = "TRICK", value = HUD.trick_value }
    else
        payload.trick = { visible = false }
    end
    if speed_vis then
        payload.speed = {
            visible = true,
            title = "SPEED",
            value = HUD.speed_val,
            lines = { HUD.speed_l1, HUD.speed_l2 },
        }
    else
        payload.speed = { visible = false }
    end
    if notice_vis then
        payload.notice = {
            visible = true,
            title = HUD.notice_title,
            value = HUD.notice_value,
            lines = { HUD.notice_l1, HUD.notice_l2 },
            tone = HUD.notice_tone,
            progress = HUD.notice_progress,
        }
    else
        payload.notice = { visible = false }
    end
    PERF.hud += 1
    pcall(ev.emit, "driftify:hud", payload)
end

-- Startup loading report + update notification
HUD.menu_hint = function(): string
    local key = CFG.menu_key or "F5"
    local pads = CFG.menu_pads or {}
    local pb = pads[CFG.menu_pad or 1] or pads[1]
    local pad = if type(pb) == "table" and type(pb.label) == "string" then pb.label else "LB+Right"
    if key == "F5" and pad == "LB+Right" then
        return "F5 or LB+Right"
    end
    return key .. " or " .. pad
end

HUD.boot = {
    active = false,
    mode = "idle", -- boot | loaded | update | idle
    stage = 0,
    stage_time = 0.0,
    stage_delay = { 0.28, 0.34, 0.36, 0.28 },
    hold_loaded = 4.5,
    hold_update = 12.0,
    check_started = false,
    check_done = false,
    check_next = 0.0,
    check_started_at = 0.0,
    update = nil,
    update_pending = false,
    update_shown = false,
    version = "0.4.0",
    facts = {
        core_ok = false, core_ver = "",
        lab_ok = 0, lab_fail = 0,
        ms_parts = 0, ms_ready = false,
    },
}
do
    local vm = (vise :: any).mod
    if type(vm) == "table" and type(vm.version) == "string" and vm.version ~= "" then
        HUD.boot.version = vm.version
    end
end

HUD.boot_show_stage = function(stage: number)
    local b = HUD.boot
    local f = b.facts
    b.stage = stage
    b.stage_time = 0.0
    HUD.notice_visible = true
    HUD.notice_title = "DRIFTIFY"
    HUD.dirty = true
    if stage == 0 then
        HUD.notice_value = "Loading Driftify"
        HUD.notice_l1 = "Reading saved settings..."
        HUD.notice_l2 = "Driftify v" .. tostring(b.version)
        HUD.notice_tone = "info"
        HUD.notice_progress = 0.12
        vise.log("[driftify] BOOT 12% saved settings")
    elseif stage == 1 then
        HUD.notice_value = "Loading Driftify"
        if f.core_ok then
            HUD.notice_l1 = "Driftify Core v" .. tostring(f.core_ver) .. " connected"
            HUD.notice_l2 = "Preparing handling modules..."
        else
            HUD.notice_l1 = "Driftify Core offline (limited mode)"
            HUD.notice_l2 = "Skipping handling modules..."
        end
        HUD.notice_tone = "info"
        HUD.notice_progress = 0.38
        vise.log("[driftify] BOOT 38% core " .. (if f.core_ok then "v" .. tostring(f.core_ver) else "offline"))
    elseif stage == 2 then
        HUD.notice_value = "Loading Driftify"
        if f.lab_fail == 0 then
            HUD.notice_l1 = string.format("Mod Shop labels registered: %d", f.lab_ok)
        else
            HUD.notice_l1 = string.format("Mod Shop labels: %d ok, %d failed", f.lab_ok, f.lab_fail)
        end
        HUD.notice_l2 = "Connecting the in-game Mod Shop page..."
        HUD.notice_tone = "info"
        HUD.notice_progress = 0.66
        vise.log(string.format("[driftify] BOOT 66%% shop labels ok=%d fail=%d", f.lab_ok, f.lab_fail))
    elseif stage == 3 then
        HUD.notice_value = "Loading Driftify"
        if f.ms_ready and f.ms_parts > 0 then
            HUD.notice_l1 = string.format("Mod Shop page ready: %d parts", f.ms_parts)
        elseif f.ms_ready then
            HUD.notice_l1 = "Mod Shop page ready"
        else
            HUD.notice_l1 = "Mod Shop page will finish in the background"
        end
        HUD.notice_l2 = "Finishing up..."
        HUD.notice_tone = "info"
        HUD.notice_progress = 0.88
        vise.log(string.format("[driftify] BOOT 88%% modshop ready=%s parts=%d", tostring(f.ms_ready), f.ms_parts))
    else
        b.mode = "loaded"
        local pads = CFG.menu_pads or {}
        local tp = pads[CFG.tune_pad or 2] or pads[2] or pads[1]
        HUD.notice_value = "Driftify Loaded"
        HUD.notice_l1 = "Press " .. HUD.menu_hint()
        HUD.notice_l2 = string.format("Tune: %s / %s  |  v%s", tostring(CFG.tune_key or "F6"), if tp ~= nil then tp.label else "LB+Left", tostring(b.version))
        HUD.notice_tone = "ok"
        HUD.notice_progress = 1.0
        vise.log("[driftify] Driftify Loaded, Press " .. HUD.menu_hint())
    end
end

HUD.boot_poll_update = function(force: boolean)
    local b = HUD.boot
    if b.check_done then
        return
    end
    if not force and clock < b.check_next then
        return
    end
    b.check_next = clock + 0.4
    if not b.check_started then
        b.check_started = true
        b.check_started_at = clock
    elseif clock - b.check_started_at > 15.0 then
        b.check_done = true
        vise.log("[driftify] update check timed out")
        return
    end
    local res = core_call("update_check", { v = b.version })
    if res == nil or res.ok ~= 1 then
        b.check_done = true
        if not CORE.disabled then
            vise.log("[driftify] update check unavailable (plugin does not support it)")
        end
        return
    end
    if res.state == "checking" then
        return
    end
    b.check_done = true
    if res.state == "done" then
        local newer = res.newer == 1 or res.newer == true
        local latest = tostring(res.latest or res.tag or "?")
        if newer then
            b.update = {
                latest = latest,
                current = tostring(res.current or b.version),
                tag = tostring(res.tag or latest),
                url = tostring(res.url or ""),
            }
            b.update_pending = true
            vise.log(string.format("[driftify] UPDATE NEEDED current=%s latest=%s url=%s",
                b.update.current, latest, b.update.url))
        else
            vise.log(string.format("[driftify] UPDATE up to date current=%s latest=%s", tostring(b.version), latest))
        end
    else
        vise.log("[driftify] update check skipped (offline or GitHub unavailable)")
    end
end

HUD.boot_show_update = function()
    local b = HUD.boot
    local u = b.update
    if u == nil then
        return
    end
    b.mode = "update"
    b.stage_time = 0.0
    b.update_pending = false
    b.update_shown = true
    HUD.notice_visible = true
    HUD.notice_title = "UPDATE AVAILABLE"
    HUD.notice_value = "Driftify needs an update"
    HUD.notice_l1 = string.format("You have v%s  |  Latest is v%s", u.current, u.latest)
    HUD.notice_l2 = "Download: github.com/Sloppenheimerr/Driftify/releases"
    HUD.notice_tone = "warn"
    HUD.notice_progress = -1.0
    HUD.dirty = true
    vise.log(string.format("[driftify] UPDATE NOTICE shown current=%s latest=%s", u.current, u.latest))
end

HUD.start_boot = function(core_ok: boolean, core_ver: string, lab_ok: number, lab_fail: number,
                          ms_parts: number, ms_ready: boolean)
    local b = HUD.boot
    b.facts.core_ok, b.facts.core_ver = core_ok, core_ver
    b.facts.lab_ok, b.facts.lab_fail = lab_ok, lab_fail
    b.facts.ms_parts, b.facts.ms_ready = ms_parts, ms_ready
    b.active = true
    b.mode = "boot"
    b.stage = 0
    b.stage_time = 0.0
    b.update_pending = false
    b.update_shown = false
    HUD.boot_show_stage(0)
    HUD.boot_poll_update(true)
end

HUD.tick_boot = function(dt: number, busy: boolean)
    local b = HUD.boot
    if not b.active then
        return
    end
    HUD.boot_poll_update(false)
    if busy then
        return -- pause the report/notice hold while the F5 menu is open
    end
    b.stage_time += dt
    if b.mode == "boot" then
        local delay = b.stage_delay[b.stage + 1] or 0.3
        if b.stage < 4 and b.stage_time >= delay then
            HUD.boot_show_stage(b.stage + 1)
        end
    elseif b.mode == "loaded" then
        if b.stage_time >= b.hold_loaded then
            if b.update_pending and not b.update_shown then
                HUD.boot_show_update()
            else
                HUD.notice_visible = false
                HUD.dirty = true
                b.mode = "idle"
                b.stage_time = 0.0
            end
        end
    elseif b.mode == "idle" then
        if b.update_pending and not b.update_shown then
            HUD.boot_show_update()
        elseif b.check_done then
            b.active = false
        end
    elseif b.mode == "update" then
        if b.stage_time >= b.hold_update then
            HUD.notice_visible = false
            HUD.dirty = true
            b.mode = "idle"
            b.active = false
            b.stage_time = 0.0
        end
    end
end

-- Main tick

vise.on_tick(function(dt: number)
    clock += dt
    PERF.time += dt
    PERF.frames += 1
    PERF.ema += (dt - PERF.ema) * 0.1
    if dt > PERF.maxdt then
        PERF.maxdt = dt
    end
    if arm_id ~= nil and clock > arm_until then
        confirm_clear()
    end
    if not loaded then
        loaded = true
        if CFG.legacy_front_grip ~= nil then
            save_cfg() -- drop the old global Front Grip key from the saved cfg
        end
        local core_res = core_call("ping", {})
        local core_ok = core_res ~= nil and core_res.ok == 1
        local core_ver = if core_ok and core_res.v ~= nil then tostring(core_res.v) else ""
        refresh_price_ui()
        local lab_ok, lab_fail = register_shop_labels()
        shop_labels_done = lab_fail == 0
        vise.log(string.format("[driftify] Loaded v0.4.0 (per-vehicle tiered upgrades v5, F5, stock-VISE core plugin RPC) shop_labels ok=%d fail=%d", lab_ok, lab_fail))
        -- Log the state of the in-game mod shop page (declarative ModShop engine).
        local ms_parts = 0
        local ms_ready = false
        local ms = (vise :: any).modshop
        if type(ms) == "table" and type(ms.status) == "function" then
            local ok_st, st = pcall(ms.status)
            local ok_av, av = pcall(ms.is_available)
            local ok_ls, lst = pcall(ms.list_registered)
            local n = 0
            local inst = 0
            local first_bad: string? = nil
            if ok_ls and type(lst) == "table" then
                n = #lst
                for _, p in ipairs(lst) do
                    if type(p) == "table" and type(p.id) == "string" and string.find(p.id, "driftify", 1, true) ~= nil then
                        if p.installed == true then
                            inst += 1
                        elseif first_bad == nil then
                            first_bad = tostring(p.id) .. "(" .. tostring(p.reason) .. ")"
                        end
                    end
                end
            end
            ms_parts = inst
            if ok_av and av == true and inst > 0 then
                ms_ready = true
            end
            vise.log(string.format("[driftify] MODSHOP status=%s available=%s registered=%d driftify_installed=%d%s",
                if ok_st then tostring(st) else "?", if ok_av then tostring(av) else "?", n, inst,
                if first_bad ~= nil then (" first_bad=" .. first_bad) else ""))
        end
        HUD.start_boot(core_ok, core_ver, lab_ok, lab_fail, ms_parts, ms_ready)
    end

    UI.tick(dt)

    -- Rebindable shortcuts: main menu (F5 / LB+Right) and tune page
    -- (F6 / LB+Left). Only one page is open at a time.
    if UI.input ~= nil and UI.input.combo ~= nil then
        local pb = CFG.menu_pads[CFG.menu_pad] or CFG.menu_pads[1]
        local tb = CFG.menu_pads[CFG.tune_pad] or CFG.menu_pads[2] or CFG.menu_pads[1]
        local tune_hit = UI.input.combo("driftify_tune", CFG.tune_key, tb.pad)
        local menu_hit = UI.input.combo("driftify_open", CFG.menu_key, pb.pad)
        if tune_hit or menu_hit then
            if tune_hit then
                if UI.is_open(page) then
                    UI.toggle_open(page)
                end
                UI.toggle_open(CFG.tune_page)
            else
                if UI.is_open(CFG.tune_page) then
                    UI.toggle_open(CFG.tune_page)
                end
                UI.toggle_open(page)
            end
        end
    end

    local veh = get_current_vehicle()
    local main_open = UI.is_open(page)
    local tune_open = UI.is_open(CFG.tune_page)
    local is_open = main_open or tune_open
    Teleport.tick(dt, is_open)
    if CFG.menu_logged_open ~= is_open then
        CFG.menu_logged_open = is_open
        vise.log(if is_open then "[driftify] MENU open" else "[driftify] MENU closed")
    end

    if is_open then
        block_game_controls()
        game_control_off = true
    elseif game_control_off then
        pcall(vise.native.call, "PLAYER::SET_PLAYER_CONTROL", "i32,i32,i32->", 0, 1, 0)
        game_control_off = false
    end

    if is_open then
        club_elapsed += dt
        if club_elapsed >= 0.5 then
            club_elapsed = 0.0
            sync_club_ui()
            CFG.sync_trans_ui()
            CFG.sync_sliders_ui()
        end
        wallet_elapsed += dt
        if wallet_elapsed >= 1.5 then
            wallet_elapsed = 0.0
            if list_prices ~= nil then
                local wr = list_prices:get("pr_wallet")
                if wr ~= nil then
                    local w = if CFG.wallet_cache ~= nil then CFG.wallet_cache else -1
                    wr.text = if w >= 0 then money(w) else "?"
                end
            end
        end
    else
        wallet_elapsed = 0.0
        club_elapsed = 0.0
    end

    if veh ~= nil then
        local vk = veh_key(veh)
        if main_open then
            local stats_visible = page.tab == nil or page.tab == 3
            if stats_visible then
                stats_elapsed += dt
                if stats_seen_key ~= vk or stats_elapsed >= 5.0 then
                    stats_elapsed = 0.0
                    stats_seen_key = vk
                    refresh_stats(veh)
                end
            else
                stats_elapsed = 0.0
                stats_seen_key = nil
            end
        end

        if vk ~= CUR_VKEY then
            -- Left the previous car (restore its stock values) and got into this one.
            if CUR_VKEY ~= nil then
                leave_vehicle("REVERT")
            end
            local mh = get_model_hex(veh)
            current_model_hex = mh
            CUR_VKEY = vk
            CUR_MH = mh
            LAST_VEH = veh
            CUR_TIERS = {}
            CFG.cur_mkey = nil
            if mh ~= nil then
                local mkey = menu_key(veh, mh)
                CFG.cur_mkey = mkey
                capture_stock(veh, mh, mkey)
                -- Cleanup of the old global Front Grip (pre per-car): a car that
                -- still carries that value in memory and has no per-car value of
                -- its own gets its stock traction bias back. Never applied to
                -- any other car.
                if CFG.legacy_front_grip ~= nil and CFG.front_grips[mkey] == nil then
                    local lb = get_handling(veh, "fTractionBias")
                    local sb = stock_num(STOCK[mkey], "fTractionBias", 0.5)
                    if lb ~= nil and math.abs(lb - CFG.legacy_front_grip) <= 0.01 and lb > sb + 0.02 then
                        set_handling(veh, "fTractionBias", sb)
                        vise.log(string.format("[driftify] CLEARED legacy global Front Grip %.2f -> stock %.2f model=%s", lb, sb, mh))
                    end
                end
                -- Shop tiers the player actually bought live in the per-car F5
                -- tiers (the shop previews items by temporarily installing them
                -- in the vehicle slot, so slots are never adopted on entry).
                SHOP_COMMITTED[vk] = {}
                CFG.shop_scan.vk = nil
                SHOP_WALLET_LAST = wallet_balance()
                SHOP_WALLET_DROP_UNTIL = 0.0
                SHOP_PENDING_STABLE = 0
                local eff, shop_any, menu_any = compute_tiers(veh, mh)
                CUR_TIERS = eff
                local fg_custom = CFG.front_grip_unlocked and CFG.front_grips[mkey] ~= nil
                local fg_val = if fg_custom then front_grip_of(mkey) else nil
                local dl_val = if CFG.drivetrain_unlocked then CFG.drive_layouts[mkey] else nil
                local cached_apply = false
                local expected: any = nil
                local custom_sl = SLIDE.has(mkey)
                if DRIVE.applied_vk[mkey] == vk and APPLIED_TIERS[mkey] ~= nil
                    and same_tiers(APPLIED_TIERS[mkey], eff)
                    and SLIDE.same(FD.sliders[mkey], CFG.slider_overrides[mkey])
                    and DRIVE.applied_front[mkey] == CFG.front_grips[mkey]
                    and DRIVE.applied_layout[mkey] == CFG.drive_layouts[mkey]
                    and (has_tiers(eff) or custom_sl or fg_custom or dl_val ~= nil) then
                    expected = profile_from_tiers(mkey, mh, eff)
                    local live_power = get_handling(veh, "fCheatPowerIncrease")
                    local power_ok = live_power ~= nil and (close_enough(live_power, expected.power)
                        or (Throttle.applied ~= nil and close_enough(Throttle.base, expected.power)
                            and close_enough(live_power, Throttle.applied)))
                    if power_ok then
                        cached_apply = expected.drift_item ~= true or get_slot_item(veh, RACE_PREP_SLOT) == DRIFT_ITEM
                    end
                end
                if cached_apply then
                    local fd_mult = final_drive_mult_of(eff, mkey)
                    local ts_factor = top_speed_factor_of(eff, mkey)
                    FD.mult[vk] = fd_mult
                    FD.target[vk] = if fd_mult > 1.0 or ts_factor > 1.0 + 1e-6 then expected.final_drive else nil
                    FD.base[vk] = expected.final_drive
                    CFG.fd_arm(veh, FD.target[vk])
                    if has_tiers(eff) then
                        set_status(string.format("%s %d/%d cached", vehicle_display_name(mh), total_tiers(eff), #UPGRADES * MAX_TIER))
                    elseif custom_sl then
                        set_status(string.format("%s custom tune cached", vehicle_display_name(mh)))
                    else
                        set_status("Front Grip cached")
                    end
                    vise.log(string.format("[driftify] SKIP_APPLY model=%s (same instance, same profile)", tostring(mh)))
                elseif (has_tiers(eff) or custom_sl) and (shop_any or CFG.auto_apply) then
                    local okn, total, mism = apply_for_current(veh, mh, vk, if shop_any then "SHOP_APPLY" else "AUTO_APPLY")
                    if #mism == 0 then
                        set_status(string.format("%s %d/%d applied %d/%d", vehicle_display_name(mh), total_tiers(eff), #UPGRADES * MAX_TIER, okn, total))
                    else
                        set_status(string.format("%s %d/%d, %d failed", vehicle_display_name(mh), okn, total, #mism))
                    end
                elseif custom_sl or fg_custom or dl_val ~= nil then
                    local okn, total, mism = apply_for_current(veh, mh, vk, "DRIFT_OPTIONS", {})
                    if #mism == 0 then
                        local what = if dl_val ~= nil then ("Drivetrain " .. tostring(DRIVE.layout))
                            elseif custom_sl then "Custom tune"
                            else string.format("Front Grip %.2f", fg_val or 0.5)
                        set_status(string.format("%s %s", vehicle_display_name(mh), what))
                    else
                        set_status(string.format("%s options: %d failed", vehicle_display_name(mh), #mism))
                    end
                else
                    set_status(string.format("%s %d/%d tiers", vehicle_display_name(mh), total_tiers(eff), #UPGRADES * MAX_TIER))
                end
            end
            -- Wheel-drive layout is per car and must also be (re)applied on the
            -- cached path (apply_for_current was skipped above) and cleared when
            -- this car has no swap. The plugin restores the previous car first.
            if mh ~= nil and CFG.cur_mkey ~= nil then
                local entry_mode = if CFG.drivetrain_unlocked and CFG.drive_layouts[CFG.cur_mkey] ~= nil
                    then CFG.drive_layout_mode(CFG.drive_layouts[CFG.cur_mkey]) else 0
                if not CFG.apply_drive_layout(veh, entry_mode) then
                    vise.log(string.format("[driftify] DRIVE LAYOUT entry apply failed model=%s mode=%d", tostring(mh), entry_mode))
                end
            end
            -- Pick up Kerosene's drivetrain state before attaching the controller
            -- so an active Kerosene drivetrain never gets taken over on entry.
            DRIVE.kero_refresh()
            if mh ~= nil then
                DRIVE.attach(veh, vk, CFG.cur_mkey or menu_key(veh, mh))
            end
            HUD.speed_next = clock + 0.1
            shop_elapsed = 0.0
            if is_open then
                sync_ui_from_tiers()
                CFG.sync_front_grip_ui()
                CFG.sync_drivetrain_ui()
                CFG.sync_trans_ui()
                CFG.sync_sliders_ui()
                if main_open and mh ~= nil and (page.tab == nil or page.tab == 3) then
                    refresh_stats(veh)
                    stats_seen_key = vk
                else
                    stats_seen_key = nil
                end
            end
        else
            local buy_pressed = false
            do
                local inp = (vise :: any).input
                if type(inp) == "table" and type(inp.just_pressed) == "function" then
                    local okp, pressed = pcall(inp.just_pressed, 0x0D)
                    if okp and pressed == true then
                        buy_pressed = true
                    end
                    if not buy_pressed and type(inp.pad_just_pressed) == "function" then
                        local okp2, pressed2 = pcall(inp.pad_just_pressed, "A")
                        if okp2 and pressed2 == true then
                            buy_pressed = true
                        end
                    end
                end
            end
            if buy_pressed and clock >= shop_mute_until then
                local mh_buy = CUR_MH or get_model_hex(veh)
                if mh_buy ~= nil then
                    local owned_buy = SHOP_COMMITTED[vk] or {}
                    local live_buy = shop_tiers_of(veh)
                    local cand_u = nil
                    local cand_t = 0
                    for _, u in ipairs(UPGRADES) do
                        local lt = live_buy[u.id] or 0
                        local ot = owned_buy[u.id] or 0
                        if lt > ot and lt > cand_t then
                            cand_u = u
                            cand_t = lt
                        end
                    end
                    if cand_u ~= nil then
                        local enter = true
                            local label = string.format("%s Tier %d", cand_u.label, cand_t)
                            if charge(cand_u.id, label, cand_t) then
                                -- Pin the previewed item into the slot so it does not
                                -- revert when the shop closes.
                                pcall(vise.native.call, "VEHICLE::_ADD_MOD_ITEM_TO_VEHICLE", "h,u32,b->", veh, SHOP_ITEM[cand_u.id][cand_t], false)
                                local owned_new = copy_tiers(owned_buy)
                                owned_new[cand_u.id] = cand_t
                                SHOP_COMMITTED[vk] = owned_new
                                local mk = menu_key(veh, mh_buy)
                                local menu_t = TIERS[mk]
                                if menu_t == nil then
                                    menu_t = {}
                                    TIERS[mk] = menu_t
                                end
                                menu_t[cand_u.id] = cand_t
                                save_tiers()
                                SHOP_WALLET_DROP_UNTIL = 0.0
                                SHOP_PENDING_STABLE = 0
                                local wnow = wallet_balance()
                                if wnow >= 0 then
                                    SHOP_WALLET_LAST = wnow
                                end
                                CUR_TIERS = compute_tiers(veh, mh_buy)
                                local okn, total, mism = apply_for_current(veh, mh_buy, vk, string.format("SHOP BUY %s=%d", cand_u.id, cand_t))
                                sync_ui_from_tiers()
                                refresh_stats(veh)
                                if #mism == 0 then
                                    set_status(string.format("Shop: bought %s %d/%d", label, okn, total))
                                else
                                    set_status(string.format("Shop: bought %s, %d failed", label, #mism))
                                end
                                vise.log(string.format("[driftify] SHOP FALLBACK BUY %s tier=%d model=%s", cand_u.id, cand_t, mh_buy))
                            end
                    end
                end
            end
            if clock >= shop_mute_until then
                local scan = CFG.shop_scan
                if scan.vk ~= vk then
                    scan.vk = vk
                    scan.idx = 1
                    scan.at = clock
                    table.clear(scan.live)
                end
                if clock >= scan.at then
                    scan.at = clock + 0.05
                    local su = UPGRADES[scan.idx]
                    if su ~= nil then
                        local item = get_slot_item(veh, SHOP_SLOT[su.id])
                        local tier = 0
                        if item ~= nil and item ~= 0 then
                            for ti = 1, MAX_TIER do
                                if item == SHOP_ITEM[su.id][ti] or item == SHOP_ITEM_LEGACY[su.id][ti] then
                                    tier = ti
                                    break
                                end
                            end
                        end
                        scan.live[su.id] = if tier > 0 then tier else nil
                        scan.idx += 1
                    else
                        local live = scan.live
                        scan.idx = 1
                        local mh_now = CUR_MH or get_model_hex(veh)
                        if mh_now ~= nil then
                            local owned = SHOP_COMMITTED[vk]
                            if owned == nil then
                                owned = shop_tiers_of(veh)
                                SHOP_COMMITTED[vk] = owned
                            end
                            local changed = not same_tiers(live, owned)
                        local w = -1
                        local just_dropped = false
                        if changed then
                            -- VISE::_ADD_CASH is a slow native (~40 ms): only read
                            -- the wallet while the shop slot state is changing
                            -- (preview / purchase), never while driving normally.
                            w = wallet_balance()
                            if w >= 0 and SHOP_WALLET_LAST >= 0 and w < SHOP_WALLET_LAST then
                                SHOP_WALLET_DROP_UNTIL = clock + 4.0
                                just_dropped = true
                            end
                        end
                        if changed then
                            local bought = clock <= SHOP_WALLET_DROP_UNTIL and not just_dropped
                            if not bought and w < 0 then
                                SHOP_PENDING_STABLE += 1
                                bought = SHOP_PENDING_STABLE >= 4
                            elseif not bought then
                                SHOP_PENDING_STABLE = 0
                            end
                            if bought then
                                vise.log(string.format("[driftify] SHOP committed model=%s wallet %s -> %s",
                                    mh_now, tostring(SHOP_WALLET_LAST), tostring(w)))
                                SHOP_COMMITTED[vk] = copy_tiers(live)
                                local mk2 = menu_key(veh, mh_now)
                                local menu2 = TIERS[mk2]
                                if menu2 == nil then
                                    menu2 = {}
                                    TIERS[mk2] = menu2
                                end
                                for _, u in ipairs(UPGRADES) do
                                    local s2 = live[u.id] or 0
                                    if s2 > (menu2[u.id] or 0) then
                                        menu2[u.id] = s2
                                    end
                                end
                                save_tiers()
                                SHOP_WALLET_DROP_UNTIL = 0.0
                                SHOP_PENDING_STABLE = 0
                            end
                        else
                            SHOP_PENDING_STABLE = 0
                            SHOP_WALLET_DROP_UNTIL = 0.0
                        end
                        if w >= 0 then
                            SHOP_WALLET_LAST = w
                        end
                        local eff, shop_any, menu_any = compute_tiers(veh, mh_now)
                        if not same_tiers(eff, CUR_TIERS) then
                            local before = copy_tiers(CUR_TIERS)
                            CUR_TIERS = eff
                            local tag = tier_change_tag(before, eff)
                            if has_tiers(eff) then
                                local okn, total, mism = apply_for_current(veh, mh_now, vk, "SHOP " .. tag)
                                sync_ui_from_tiers()
                                refresh_stats(veh)
                                if #mism == 0 then
                                    set_status(string.format("Shop: %s %d/%d", tag, okn, total))
                                else
                                    set_status(string.format("Shop: %d failed", #mism))
                                end
                            else
                                revert_active("SHOP_CLEAR")
                                sync_ui_from_tiers()
                                refresh_stats(veh)
                                set_status("Shop removed: stock")
                            end
                        end
                        end
                        table.clear(live)
                    end
                end
            end
        end

        -- Kerosene Drivetrain & Sound hand-off: poll its state at 1 Hz.
        DRIVE.kero.poll += dt
        if DRIVE.kero.poll >= 1.0 then
            DRIVE.kero.poll = 0.0
            DRIVE.kero_refresh()
        end

        -- Custom drivetrain: only while actually driving (the F5 page blocks input).
        if not is_open then
            if CFG.cur_mkey ~= nil then
                DRIVE.update(veh, vk, CFG.cur_mkey)
            end
            -- 4 Hz re-assert of Drivetrain wheel weights and Steering Lock (the
            -- game's Drift Setup raise / handling rebuilds can change them).
            if CFG.cur_mkey ~= nil then
                local dmode = if CFG.drivetrain_unlocked and CFG.drive_layouts[CFG.cur_mkey] ~= nil
                    then CFG.drive_layout_mode(CFG.drive_layouts[CFG.cur_mkey]) else 0
                local ov = CFG.slider_overrides[CFG.cur_mkey]
                local steer_on = (CUR_TIERS.steering_lock or 0) > 0 or (CUR_TIERS.drift_kit or 0) > 0
                    or (ov ~= nil and ov.steering_lock ~= nil)
                if dmode ~= 0 or steer_on then
                    DRIVE.wheel_poll = (DRIVE.wheel_poll or 0.0) + dt
                    if DRIVE.wheel_poll >= 0.25 then
                        DRIVE.wheel_poll = 0.0
                        if dmode ~= 0 then
                            CFG.apply_drive_layout(veh, dmode)
                        end
                        if steer_on then
                            local prof = profile_from_tiers(CFG.cur_mkey, CUR_MH, CUR_TIERS)
                            CFG.apply_steer_lock(veh, CFG.cur_mkey, prof.steer_mult, false)
                        end
                    end
                else
                    DRIVE.wheel_poll = 0.0
                end
            else
                DRIVE.wheel_poll = 0.0
            end
        end

        -- Drift throttle / nose guard: 20 Hz power trim while driving.
        if not is_open and veh ~= nil then
            Throttle.poll += dt
            if Throttle.poll >= 0.05 then
                local tstep = Throttle.poll
                Throttle.poll = 0.0
                Throttle.update(veh, { run = RUN, cfg = CFG, dt = tstep })
            end
        end


        RUN.sample += dt
        if RUN.sample >= SC.cfg.sample_dt then
            local step = RUN.sample
            RUN.sample = 0.0
            if SC.sample(veh, vk, clock, step).bank then
                bank_combo()
            end
        end
    else
        if CUR_VKEY ~= nil then
            leave_vehicle("REVERT")
        end
        if stats_seen_key ~= nil then
            stats_seen_key = nil
            clear_stats()
        end
        last_veh_key = nil
        current_model_hex = nil
        if is_open then
            sync_ui_from_tiers()
            CFG.sync_front_grip_ui()
            CFG.sync_drivetrain_ui()
            CFG.sync_trans_ui()
            CFG.sync_sliders_ui()
        end
    end

    if veh == nil then
        if HUD.speed_shown then
            HUD.speed_shown = false
            HUD.dirty = true
        end
    elseif not is_open and clock >= HUD.speed_next then
        -- 4 Hz normally, 2 Hz under 24 fps, 1.3 Hz under 16 fps (each card
        -- redraw costs the plugin overlay thread 12-70 ms).
        HUD.speed_next = clock + (if PERF.ema > 0.06 then 0.75 elseif PERF.ema > 0.042 then 0.5 else 0.25)
        DRIVE.update_speed(veh)
    end

    -- Trick popup (top-centre, below the compass): big bold text only, shown
    -- while a trick is fresh (RUN.trick_until).
    if Hud.apply_trick(HUD, RUN, clock) then
        HUD.dirty = true
    end

    -- Drift HUD: live combo while a combo exists (not just while the current
    -- sample is drifting), then the banked / rank-up summary. Keying the live
    -- card on RUN.combo_dist instead of RUN.drifting keeps it stable through a
    -- brief straighten and stops the recent bank banner (older, lower score)
    -- from flashing in and out during a long drift.
    if veh ~= nil and RUN.combo_dist >= SC.cfg.min_bank_m then
        -- Refresh the live card at 5 Hz (3 Hz when the game is already slow)
        -- and only when something visible changed (drift/hud.luau).
        if clock >= HUD.drift_next then
            HUD.drift_next = clock + (if PERF.ema > 0.06 then 0.5 elseif PERF.ema > 0.042 then 0.33 else 0.2)
            if Hud.apply_live(HUD, CFG, SC.cfg, RUN, clock, Throttle.status) then
                HUD.dirty = true
            end
        end
    elseif veh ~= nil and clock < HUD.banner_until then
        local bl = HUD.banner_lines
        if HUD.drift_visible ~= true or HUD.drift_title ~= HUD.banner_title or HUD.drift_value ~= HUD.banner_value
            or HUD.drift_l1 ~= (bl[1] or "") or HUD.drift_l2 ~= (bl[2] or "") or HUD.drift_l3 ~= (bl[3] or "")
            or HUD.drift_full then
            HUD.drift_visible = true
            HUD.drift_full = false
            HUD.drift_slip = -1.0
            HUD.drift_title, HUD.drift_value = HUD.banner_title, HUD.banner_value
            HUD.drift_l1, HUD.drift_l2, HUD.drift_l3 = bl[1] or "", bl[2] or "", bl[3] or ""
            HUD.dirty = true
        end
    elseif HUD.drift_visible then
        HUD.drift_visible = false
        HUD.drift_full = false
        HUD.dirty = true
    end

    HUD.tick_boot(dt, is_open)
    HUD.sync()
    if PERF.time >= 5.0 then
        vise.log(string.format("[driftify] PERF %.1f fps avg=%.1fms max=%.1fms thr_writes=%d hud=%d",
            PERF.frames / PERF.time, PERF.time / PERF.frames * 1000.0, PERF.maxdt * 1000.0,
            Throttle.perf_writes or 0, PERF.hud))
        PERF.time, PERF.frames, PERF.maxdt, PERF.hud = 0.0, 0, 0.0, 0
        Throttle.perf_writes = 0
    end
end)
