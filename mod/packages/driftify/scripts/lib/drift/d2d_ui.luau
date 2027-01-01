--!strict
-- drift/d2d_ui.luau - Direct2D side-menu + input layer (extracted from driftify.luau).
-- Exposes the UI menu-builder / input API used elsewhere in driftify.luau; returns UI.
-- Uses drift/ui.luau (numeric text entry) when a slider is activated on Accept.
local DriftUI = require("@/drift/ui")
-- Direct2D side-menu + input layer ------------------------------------------
local UI: any = {}
UI.input = {}
-- Slider step multiplier (ticks per left/right bump). Options 5/10/25/50/100;
-- mirrors CFG.slider_interval after load_cfg().
UI.slider_interval = 5
UI.on_type_error = nil

do
local d2d_sync: any -- forward-declared; assigned near the end (called by UI.focus/unfocus).
local d2d_stack: { any } = {}
local d2d_blocking = false
local d2d_device = "keyboard"
local d2d_tick_id = 0
local d2d_held: { [string]: number } = {}
local d2d_next_repeat: { [string]: number } = {}
local d2d_pressed: { [string]: boolean } = {}
local d2d_native_cache: { [number]: boolean } = {}
local d2d_native_tick = -1
-- A pad button sampled once per game frame can flicker up for a tick around
-- the press/release edge; keep a pad press alive through a short release so
-- one physical press never fires two menu actions. Keyboard reads never wait.
local D2D_PAD_RELEASE = 2
local d2d_release: { [string]: number } = {}
local d2d_pad_held: { [string]: boolean } = {}
local d2d_combo_release: { [string]: number } = {}
local d2d_combo_pad: { [string]: boolean } = {}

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

local function d2d_action_down(action: string): (boolean, boolean)
    local inp = (vise :: any).input
    -- Keyboard first: the keyboard-to-pad mapper also presses pad buttons.
    for _, k in ipairs(D2D_KEYS[action]) do
        if type(inp) == "table" and type(inp.is_down) == "function" then
            local ok, down = pcall(inp.is_down, k)
            if ok and down == true then
                d2d_device = "keyboard"
                return true, false
            end
        end
    end
    for _, h in ipairs(D2D_READ[action]) do
        if d2d_game_held(h) then
            d2d_device = "pad"
            return true, true
        end
    end
    if type(inp) == "table" and type(inp.pad_is_down) == "function" then
        for _, b in ipairs(D2D_PAD[action]) do
            local ok, down = pcall(inp.pad_is_down, b)
            if ok and down == true then
                d2d_device = "pad"
                return true, true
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
                return true, true
            end
        end
    end
    return false, false
end

local function d2d_poll(dt: number)
    table.clear(d2d_pressed)
    for _, action in ipairs(D2D_ACTIONS) do
        local raw, is_pad = d2d_action_down(action)
        local down = raw
        if raw then
            if is_pad then
                d2d_pad_held[action] = true
                d2d_release[action] = 0
            else
                d2d_pad_held[action] = false
                d2d_release[action] = nil
            end
        elseif d2d_pad_held[action] and d2d_held[action] ~= nil then
            local n = (d2d_release[action] or 0) + 1
            if n <= D2D_PAD_RELEASE then
                d2d_release[action] = n
                down = true
            else
                d2d_pad_held[action] = false
                d2d_release[action] = nil
            end
        end
        if down then
            local t = d2d_held[action]
            if t == nil then
                d2d_held[action] = 0.0
                d2d_pressed[action] = true
                d2d_next_repeat[action] = 0.38
            else
                t += dt
                d2d_held[action] = t
                if raw and D2D_REPEATS[action] and t >= d2d_next_repeat[action] then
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
    local pad_src = false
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
            pad_src = true
            d2d_device = "pad"
        end
    end
    if down then
        d2d_combo_pad[id] = pad_src
        d2d_combo_release[id] = 0
    elseif d2d_toggles[id] == true and d2d_combo_pad[id] == true then
        local n = (d2d_combo_release[id] or 0) + 1
        if n <= D2D_PAD_RELEASE then
            d2d_combo_release[id] = n
            down = true
        else
            d2d_combo_pad[id] = false
            d2d_combo_release[id] = nil
        end
    else
        d2d_combo_pad[id] = false
        d2d_combo_release[id] = nil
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
    return r ~= nil and not r.hidden and r.disabled ~= true and r.kind ~= "header" and r.kind ~= "info"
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
return UI
