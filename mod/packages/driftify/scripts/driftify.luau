--!strict
-- driftify.luau v0.2.0 (VISE / GTA VI 1.0.2.1)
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
-- The F5 menu is drawn by driftify-core.asi with Direct2D + DirectWrite as a
-- click-through side panel over the game window. This layer keeps the small
-- widget API driftify.luau already uses (page / menu / rows / keyboard) and
-- handles the menu navigation itself; each tick the current screen is sent to
-- the plugin as a view-model on the "driftify:ui" host event.
local UI: any = {}
UI.input = {}

-- Keep the menu layer's state out of the top-level chunk: the game script is
-- already close to Luau's 200-register limit, so everything below lives in a
-- nested scope. Only `UI` (and `UI.input`) stay top-level.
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
-- Gameplay action blocking while the side menu is open is done once, by
-- driftify.luau's block_game_controls() (MENU_BLOCK_HASHES); the duplicate
-- per-tick list that ui_kit forced earlier is gone.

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

-- Menu button family -> the game control-action read it maps to (for the raw
-- pad-combo read; thumbsticks LS/RS fall back to vise.input.pad_is_down).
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
    local nowf = UI._now
    local s0 = if nowf ~= nil then nowf() else 0.0
    d2d_settle()
    local s1 = if nowf ~= nil then nowf() else 0.0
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
    local s2 = if nowf ~= nil then nowf() else 0.0
    d2d_sync()
    local s3 = if nowf ~= nil then nowf() else 0.0
    -- Split of the menu-open call for the OPENCOST diagnostic: settle = input
    -- latch poll, onopen = screen.on_open (+ list fix), emit = model build +
    -- serialization + plugin parse.
    UI._ms_settle = s1 - s0
    UI._ms_onopen = s2 - s1
    UI._ms_emit = s3 - s2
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
        local step = r.step
        if not (step > 0) then
            return
        end
        local v = math.clamp(r.value + step * dir, r.min, r.max)
        v = math.floor((v - r.min) / step + 0.5) * step + r.min
        v = math.clamp(v, r.min, r.max)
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

local function d2d_activate(list: any, r: any)
    if r.disabled or r.hidden then
        return
    end
    if r.kind == "toggle" or r.kind == "choice" then
        d2d_change(list, r, 1)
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
        if self.numeric and not string.match(ch, "%d") then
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
    local nowf = UI._now -- set to CFG.now_ms below (after the D2D block)
    local d = math.clamp(dt or (1 / 30), 0, 0.25)
    d2d_tick_id += 1
    local p0 = if nowf ~= nil then nowf() else 0.0
    if #d2d_stack > 0 or d2d_blocking then
        d2d_poll(d)
        if #d2d_stack > 0 then
            local ok, err = pcall(d2d_update_top, d)
            if not ok then
                vise.log("[driftify] UI update failed: " .. tostring(err))
            end
        end
    end
    local p1 = if nowf ~= nil then nowf() else 0.0
    local held_any = false
    for _, a in ipairs({ "accept", "back", "alt", "extra", "up", "down", "left", "right", "tab_left", "tab_right" }) do
        if d2d_held[a] ~= nil then
            held_any = true
            break
        end
    end
    d2d_blocking = #d2d_stack > 0 or (d2d_blocking and held_any)
    d2d_sync()
    -- Per-tick cost of the menu layer for the SLOW-tick diagnostic:
    -- _ms_poll = d2d_poll (+ d2d_update_top), _ms_sync = d2d_sync (model build + emit).
    local p2 = if nowf ~= nil then nowf() else 0.0
    UI._ms_poll = p1 - p0
    UI._ms_sync = p2 - p1
end
end -- do (Direct2D menu layer scope)
-- @@D2D_UI_END@@


-- ---------------------------------------------------------------------------
-- Constants & pre-hashed handling fields
-- ---------------------------------------------------------------------------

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

-- Handling fields driven by upgrades (stock values are captured per specific
-- car on first visit so reset/stock restores that exact car's original values).
-- NOTE: fGravity is never written; it is read-only in Car stats.
-- Per-axle tyre grip coefficients in the brake/steer handling block (read by
-- the wheel force update; multiplying them scales the tyre force limit in all
-- directions). These are the real overall-grip levers (unlike fTractionBias,
-- which only shifts grip between the front and rear axles).
-- Overall grip: the peak tyre-force limit is wheel load x the per-axle
-- friction multipliers (+0x13C front / +0x150 rear), capped by the per-axle
-- grip coefficients (+0x140/+0x144/+0x148 front, +0x154/+0x158/+0x15C rear).
local GRIP_SETS = {
    friction = { "fTyreFrictionFront", "fTyreFrictionRear" },
    caps = {
        "fTyreGripFrontPeak", "fTyreGripFrontSlide", "fTyreGripFrontCurve",
        "fTyreGripRearPeak", "fTyreGripRearSlide", "fTyreGripRearCurve",
    },
    all = {
        "fTyreFrictionFront", "fTyreFrictionRear",
        "fTyreGripFrontPeak", "fTyreGripFrontSlide", "fTyreGripFrontCurve",
        "fTyreGripRearPeak", "fTyreGripRearSlide", "fTyreGripRearCurve",
    },
    defaults = {
        fTyreFrictionFront = 0.50, fTyreFrictionRear = 0.55,
        fTyreGripFrontPeak = 0.38, fTyreGripFrontSlide = 0.30, fTyreGripFrontCurve = 0.30,
        fTyreGripRearPeak = 0.38, fTyreGripRearSlide = 0.30, fTyreGripRearCurve = 0.30,
    },
    -- "Front Grip" drift-balance slider: fTractionBias above stock shifts grip
    -- to the front axle and takes it off the rear (1.0 = no rear grip on RWD).
    front_min = 0.50,
    front_max = 0.85,
}

local APPLIED_FIELDS: { string } = {
    "fInitialDriveMaxFlatVel",
    "fCheatPowerIncrease",
    "fTopSpeedModifierPct",
    "fLowSpeedTractionLossMult",
    "fTractionBias",
    "fDriveBiasFront",
    "fFinalDriveRatio",
    "fBrakeForce",
    "fDeformationScale",
    "fTyreFrictionFront",
    "fTyreFrictionRear",
    "fTyreGripFrontPeak",
    "fTyreGripFrontSlide",
    "fTyreGripFrontCurve",
    "fTyreGripRearPeak",
    "fTyreGripRearSlide",
    "fTyreGripRearCurve",
}

local FIELD_NAMES: { string } = {
    "fGravity",
    "fInitialDriveMaxFlatVel",
    "fCheatPowerIncrease",
    "fTopSpeedModifierPct",
    "fLowSpeedTractionLossMult",
    "fTractionBias",
    "fDriveBiasFront",
    "fFinalDriveRatio",
    "fTyreFrictionFront",
    "fTyreFrictionRear",
    "fTyreGripFrontPeak",
    "fTyreGripFrontSlide",
    "fTyreGripFrontCurve",
    "fTyreGripRearPeak",
    "fTyreGripRearSlide",
    "fTyreGripRearCurve",
    "fMaxSpeedScale",
    "fDeformationScale",
    "fBrakeForce",
    "fCustomSpeedMult0",
    "fNitrousLevel",
}

local FIELD_HASH: { [string]: number } = {}
for _, name in ipairs(FIELD_NAMES) do
    FIELD_HASH[name] = vise.joaat(name)
end

local STATS_FIELDS: { { string } } = {
    { "fGravity", "Gravity" },
    { "fInitialDriveMaxFlatVel", "Max flat vel" },
    { "fCheatPowerIncrease", "Power mult" },
    { "fTopSpeedModifierPct", "Top speed %" },
    { "fDriveBiasFront", "Drive bias" },
    { "fLowSpeedTractionLossMult", "Low-speed trac" },
}

-- ---------------------------------------------------------------------------
-- Profile & upgrade catalog
-- ---------------------------------------------------------------------------

-- Profile sent to the car:
--   drift_item / reduce_grip  booleans
--   power                     absolute engine power multiplier (1.0 = stock)
--   top_speed_pct             fTopSpeedModifierPct (-99..100; 0 = stock)
--   max_flat_vel             fInitialDriveMaxFlatVel (stock unless tiered)
--   low_speed_traction        fLowSpeedTractionLossMult: 0 = no low-speed traction
--                             loss (full launch grip); higher = more wheelspin.
--                             Tire & Traction scales the stock value toward 0.
--   tyre_grip_*               fTyreGripFront/Rear{Peak,Slide,Curve} in the
--                             brake/steer block: per-axle tyre load multipliers
--                             (stock FR36: 0.38 / 0.30 / 0.30). High-Speed
--                             Traction multiplies friction + all six caps by
--                             1.40 / 1.5625 / 1.75; Low-Speed Traction scales
--                             low_speed_traction by 0.50 / 0.20 / 0.00.
--   drive_bias                fDriveBiasFront 0..1 (front axle share): the
--                             Drivetrain submenu (one-time unlock, then per
--                             car) sets RWD 0.0 / AWD 0.5 / FWD 1.0
--   final_drive               fFinalDriveRatio (gearbox transmission +0x78):
--                             scaled up = more wheel torque / faster take-off
--                             (Take-Off Acceleration upgrade)
--   (fSteeringLock and fHandBrakeForce are not offered or written.)
--
-- Stage keys ending in "_mult" are relative multipliers on the car's captured
-- stock value; all other keys are absolute overrides. "power_mult" multiplies.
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

local UPGRADES: { Upgrade } = {
    -- Drift tab ---------------------------------------------------------------
    {
        id = "drift_kit",
        label = "Drift Setup Kit",
        short = "Drift Kit",
        tab = "drift",
        base = 2500,
        desc = "Drift Setup; T2 adds reduce-grip, T3 1.2x power.",
        stages = {
            { drift_item = true },
            { drift_item = true, reduce_grip = true },
            { drift_item = true, reduce_grip = true, power_mult = 1.2 },
        },
    },
    -- Handling tab ------------------------------------------------------------
    {
        id = "engine_power",
        label = "Engine Power",
        short = "Engine",
        tab = "handling",
        base = 2000,
        desc = "Engine power x1.4 / 1.9 / 2.5.",
        stages = {
            { power_mult = 1.4 },
            { power_mult = 1.9 },
            { power_mult = 2.5 },
        },
    },
    {
        id = "low_traction",
        label = "Low-Speed Traction (WIP)",
        short = "Low Traction (WIP)",
        tab = "traction",
        base = 1500,
        desc = "Not working properly (WIP). Launch grip: wheelspin x0.50/0.20/0.",
        stages = {
            { traction_loss_mult = 0.50 },
            { traction_loss_mult = 0.20 },
            { traction_loss_mult = 0.00 },
        },
    },
    {
        id = "high_traction",
        label = "High-Speed Traction (WIP)",
        short = "High Traction (WIP)",
        tab = "traction",
        base = 1500,
        desc = "Not working properly (WIP). Grip: friction + caps x1.40/1.56/1.75.",
        stages = {
            { grip_mult = 1.40 },
            { grip_mult = 1.5625 },
            { grip_mult = 1.75 },
        },
    },
    {
        id = "final_drive",
        label = "Take-Off Acceleration",
        short = "Take-Off",
        tab = "handling",
        base = 2000,
        -- Unconditional: shorter gears (more wheel torque) with the max flat
        -- speed raised by the same multiplier, so the top speed is unchanged,
        -- and the stock auto gearbox stays in charge (no Driftify Auto switch).
        desc = "Shorter gears x1.15/1.30/1.50 + matching max flat speed (same top speed, harder pull).",
        stages = {
            { final_drive_mult = 1.15, max_vel_mult = 1.15 },
            { final_drive_mult = 1.30, max_vel_mult = 1.30 },
            { final_drive_mult = 1.50, max_vel_mult = 1.50 },
        },
    },
    {
        id = "top_speed",
        label = "Top Speed",
        short = "Top Speed",
        tab = "handling",
        base = 1500,
        desc = "Top speed +8/16/25%; max vel x1.08/1.18/1.30.",
        stages = {
            { top_speed_pct = 8.0, max_vel_mult = 1.08 },
            { top_speed_pct = 16.0, max_vel_mult = 1.18 },
            { top_speed_pct = 25.0, max_vel_mult = 1.30 },
        },
    },
    {
        id = "brake_force",
        label = "Brake Force",
        short = "Brakes",
        tab = "handling",
        base = 2000,
        desc = "Brake force x1.15/1.30/1.50 (shorter stops).",
        stages = {
            { brake_mult = 1.15 },
            { brake_mult = 1.30 },
            { brake_mult = 1.50 },
        },
    },
    {
        id = "chassis",
        label = "Reinforced Chassis",
        short = "Chassis",
        tab = "handling",
        base = 1500,
        desc = "Crash deformation x0.75/0.50/0.25 (stronger body).",
        stages = {
            { deform_mult = 0.75 },
            { deform_mult = 0.50 },
            { deform_mult = 0.25 },
        },
    },
}

local PRICE_DEFAULTS: { [string]: number } = {}
local PRICE_ENTRIES: { { id: string, label: string, list_name: string } } = {}
local UPGRADE_IDS: { [string]: boolean } = {}
for _, u in ipairs(UPGRADES) do
    UPGRADE_IDS[u.id] = true
    PRICE_DEFAULTS[u.id] = u.base
    table.insert(PRICE_ENTRIES, { id = u.id, label = u.short, list_name = u.tab })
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
table.insert(PRICE_ENTRIES, { id = "reverse_only", label = "Reverse Only", list_name = "drift" })

-- ---------------------------------------------------------------------------
-- State
-- ---------------------------------------------------------------------------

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
    cur_mkey = nil :: string?, -- identity key of the car the player is in (not saved)
    legacy_front_grip = nil :: number?, -- old global value, only used to clean it from cars (not saved)
    menu_key = "F5",
    menu_pad = 1,
    speed_unit = 0, -- speedometer units: 0 = MPH, 1 = KM/H
    speedo = true, -- show Driftify's speedometer HUD card (Options toggle)
    drift_meter = true, -- show Driftify's Drift Combo HUD card (Options toggle)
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
    scans = {} :: { [string]: string },
    wallet_cache = nil :: number?,
    shop_scan = { vk = nil :: string?, idx = 1, at = 0.0, live = {} :: { [string]: number } },
    menu_key_cache = nil :: any,
    shop_price_sig = nil :: string?,
}

-- High-resolution frame clock for optional perf diagnostics (nil when the host
-- has no vise.perf, e.g. offline tests).
CFG.now_ms = function(): number?
    local perf = (vise :: any).perf
    if type(perf) == "table" and type(perf.now_ms) == "function" then
        local ok, v = pcall(perf.now_ms)
        if ok and type(v) == "number" then
            return v
        end
    end
    return nil
end
UI._now = CFG.now_ms -- menu-layer timing (UI.tick) for the SLOW-tick diagnostic

-- Overlay backend fix for ui_kit: the slow per-glyph game-sprite backend is
-- avoided, but ui_kit's built-in overlay Draw.text uses the old fixed-size
-- vise.ui.draw_text (no size/weight/alignment), which garbles menus. Wrap
-- Draw.text in overlay mode to queue sized text commands and register a
-- load-time HUD callback that draws them with vise.ui.draw_text_px. Falls back
-- to the default game-sprite backend when the overlay API is unavailable.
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
    -- ui_kit's overlay path draws atlas shapes as plain rects; shapes with no
    -- explicit colour (the full-screen page/alert backdrop) came out white.
    -- In overlay mode replace the backdrop with a dark tinted rect (queued in
    -- order with the other rects) and skip soft shadows (they would be boxes).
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
-- NOTE: setup_overlay_ui() is no longer called. Driftify dropped ui_kit
-- entirely (menu + HUDs are Direct2D drawn by driftify-core.asi), so the shared
-- ui_kit_draw module is left untouched for any other script that still uses it.

local PRICES: { [string]: number } = {}
local SPENT = 0
local TIERS: { [string]: { [string]: number } } = {}
local STOCK: { [string]: { [string]: number } } = {}

-- Front Grip value saved for one specific car (0.50 = no override, stock).
local function front_grip_of(car_key: string?): number
    if car_key == nil then
        return GRIP_SETS.front_min
    end
    local v = CFG.front_grips[car_key]
    if type(v) == "number" and v == v then
        return math.clamp(v, GRIP_SETS.front_min, GRIP_SETS.front_max)
    end
    return GRIP_SETS.front_min
end

-- In-game mod shop entries (packages\driftify\modshop\driftify.modshop.json, VISE ModShop
-- engine): each upgrade owns one shop slot; its three tiers are three shop
-- items. Item hashes are synthesized by the engine as joaat("<id>:<grade>")
-- where id = "driftify_<upgrade id>" and grade = "t1"/"t2"/"t3".
-- Buying an item in the shop installs it in that slot on that vehicle only;
-- the tick below reads the slots back from the car the player is in.
local TIER_ROMAN: { string } = { "I", "II", "III" }
local SHOP_TAB_HASH = vise.joaat("driftify_shop")
local SHOP_SLOT: { [string]: number } = {}
local SHOP_ITEM: { [string]: { number } } = {}
-- Earlier manifests gave each shop item a separate part hash
-- (joaat("driftify_part_<id>_t<t>")); the game installs that part hash in the
-- slot, so accept it too when reading an already-installed legacy item.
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
-- Shop purchases committed per car. The in-game mod shop applies a hovered
-- item to the vehicle to preview it (and removes it again when the selection
-- changes), so the live slot alone is not proof of a purchase. A live shop
-- tier is only committed when the player's wallet dropped since the last poll.
local SHOP_COMMITTED: { [string]: { [string]: number } } = {}
local SHOP_WALLET_LAST = -1
local SHOP_WALLET_DROP_UNTIL = 0.0
local SHOP_PENDING_STABLE = 0
-- What was last written to each specific car (keyed by model + plate; so
-- leaving can restore stock and same-model cars never share state).
local APPLIED_TIERS: { [string]: { [string]: number } } = {}
-- Specific cars whose Drift Setup item was fitted by Driftify (removed on leave).
local DRIFT_ADDED: { [string]: boolean } = {}
-- Final-drive watcher: the game re-derives the gearbox's final drive ratio
-- (transmission +0x78) at gearbox (re)init (e.g. after our max-speed writes
-- settle), which would undo Take-Off Acceleration. FD.mult holds the tier's
-- multiplier for the current car; when the live value drifts away from
-- FD.target the tick re-applies current x FD.mult.
local FD = { mult = {} :: { [string]: number }, target = {} :: { [string]: number },
             base = {} :: { [string]: number }, watch = 0.0 }

local function final_drive_mult_of(tiers: { [string]: number }): number
    local lvl = math.min(tiers.final_drive or 0, MAX_TIER)
    if lvl <= 0 then
        return 1.0
    end
    for _, u in ipairs(UPGRADES) do
        if u.id == "final_drive" then
            return u.stages[lvl].final_drive_mult or 1.0
        end
    end
    return 1.0
end

-- The game's own top-speed factor (C10+0x8C, "fMaxSpeedScale"):
-- 1 + fTopSpeedModifierPct/100. The physics update (FUN_1424e5910) divides
-- the gearbox final drive by this factor while a top-speed % is set, so the
-- gearing is lengthened and the car really reaches the higher top speed.
local function top_speed_factor_of(tiers: { [string]: number }): number
    local lvl = math.min(tiers.top_speed or 0, MAX_TIER)
    if lvl <= 0 then
        return 1.0
    end
    for _, u in ipairs(UPGRADES) do
        if u.id == "top_speed" then
            local pct = u.stages[lvl].top_speed_pct or 0.0
            return math.clamp(1.0 + pct * 0.01, 0.01, 3.0)
        end
    end
    return 1.0
end

-- Drift Club: earn Drift Points by sliding at speed; ranks pay cash bonuses.
-- (Pure script state; points are measured from the car's own velocity vs heading.)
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
    ANGLE_FULL = 60.0, ANGLE_BONUS_MAX = 2.0,
}
local club_elapsed = 0.0
-- Drift scoring: there is no real speed limit (slow drifting counts). Points
-- come from the distance slid; the longer the continuous slide, the bigger the
-- distance multiplier (+0.5x every 15 m, capped at x5 = 120 m), and the deeper
-- the slip angle the bigger the angle bonus (x1.0 at 20 deg up to x2.0 at 60+).
-- A drift only starts after holding at least 20 deg for 0.15 s, and once the
-- angle drops below that the combo has only a short 0.6 s grace to recover.
local DRIFT_MIN_SPEED = 1.2    -- m/s (~4 km/h): slow donut/circle slides keep counting
local DRIFT_MIN_SLIP = 20.0    -- degrees between heading and velocity: deeper angle to start and hold
local DRIFT_MAX_SLIP = 172.0   -- allow deep donut/spin angles (only straight reversing ~180 is excluded)
local DRIFT_ENTER_HOLD = 0.15  -- seconds the slip must stay >= 20 deg before a drift starts scoring
local DRIFT_BANK_HOLD = 0.6    -- seconds after the slide ends before banking (short straight grace)
local DRIFT_SAMPLE_DT = 0.05   -- sample the car at 20 Hz
local DRIFT_MULT_STEP = 15.0   -- metres of continuous slide per multiplier step
local DRIFT_MULT_INC = 0.5     -- multiplier added per step
local DRIFT_MULT_MAX = 5.0     -- multiplier cap (reached at 120 m)
local DRIFT_PTS_PER_M = 10.0   -- base points per metre slid (before multipliers)
-- A slide shorter than this is just normal cornering noise: it is dropped
-- silently instead of popup + log for every tiny slip.
local DRIFT_MIN_BANK_M = 1.0

-- Drift HUD panel: live combo while sliding, then the banked / rank-up summary.
-- It is drawn with ui_kit script sprites (the same way as the F5 page) and posts
-- NO game HUD message or toast, so it never takes or blocks the player's input.
local HUD = {
    banner_until = 0.0, banner_title = "", banner_value = "", banner_lines = {},
    speed_next = 0.0, speed_shown = false,
    speed_val = "", speed_l1 = "", speed_l2 = "",
    drift_visible = false, drift_next = 0.0,
    drift_title = "", drift_value = "", drift_l1 = "", drift_l2 = "", drift_l3 = "",
    -- Startup / update notice card (top-centre Direct2D card, never blocks input).
    -- Loading progress is reported there, then "Driftify Loaded / Press F5 or
    -- LB+Right", then any pending update notification.
    notice_visible = false, notice_title = "", notice_value = "",
    notice_l1 = "", notice_l2 = "", notice_tone = "info", notice_progress = -1.0,
    -- HUD.sync bookkeeping: dirty is set only where a displayed field or a
    -- visibility flag changes, so the per-tick sync is a cheap early-out.
    dirty = true, sync_hidden = false, sync_busy = false,
}
-- The two driving HUD cards (drift combo, top-right; speedometer, bottom-right)
-- are rendered by driftify-core.asi from the "driftify:hud" view-model sent by
-- HUD.sync() at the end of the main tick.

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
-- open (SET_PLAYER_CONTROL(0,0,0) is also called, which already covers normal
-- movement/driving). These are the ones that leak through it and matter for
-- menu use: firing / aiming (on foot and drive-by in a car), melee, weapon
-- wheel/selection (LB/RB tab over in the menu but the controller preset maps
-- them to Q/Tab, which the game also reads as next/previous weapon and pulls
-- out or fires a gun), enter/exit, phone and context interactions, plus the
-- movement / vehicle inputs the menu keys (Tab, Q, E, F, Space, arrows) hit.
-- Menu-navigation families (INPUT_GAME_MENU_* / INPUT_FRONTEND_*) are left
-- alone because the menu reads them through PAD::IS_CONTROL_PRESSED.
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

-- Debug actions (executed 1 step per tick in vise.on_tick)
-- Debug tools state (handling scans, probes, diffs), grouped in one table to
-- keep the top-level chunk well under Luau's 200-register limit.
local DBG: { [string]: any } = {
    pending_probe = false,
    pending_remove = false,
    pending_scan = false,
    pending_scan_dump = false,
    pending_diff = false,
    pending_biasprobe = false,
    pending_biastest = false,
    scan_dump_wanted = false,
    scan_veh = nil,
    scan_off = 0,
    scan_n = 0,
    scan_rows = {},
    scan_label = nil,
    diff_rows = {},
    diff_i = 0,
    -- Slow-tick diagnostics (only logs when one tick takes >= 20 ms).
    -- Per-section timers for the SLOW line: ui = UI.tick (poll + sync),
    -- combo = menu key read, block = block_game_controls, mn = menu-open
    -- periodic refresh (club / wallet / stats), bk_sum / bk_save = drift
    -- bank total / its save_club() storage write.
    slow_next = 0.0, t0 = nil, td0 = nil, td1 = nil, tf0 = nil, tf1 = nil,
    ts0 = nil, ts1 = nil, th0 = nil, th1 = nil, tfg0 = nil, tfg1 = nil,
    tui0 = nil, tui1 = nil, tcmb = 0.0, tblk = 0.0, tmn = 0.0,
    tbk_sum = 0.0, tbk_save = 0.0, tbk_total = 0.0,
    -- Fine-grained menu timings: topn = UI.toggle_open from the menu-key
    -- handler, tcmb_hit = the key edge fired this tick; p_club / p_trans /
    -- p_stats = the periodic while-open refresh parts; prof.* = page.on_open
    -- parts and the refresh_stats sub-parts (natives, get_many RPC, rows).
    topn = 0.0, tcmb_hit = nil, p_club = 0.0, p_trans = 0.0, p_stats = 0.0,
    prof = { wallet = 0.0, syncui = 0.0, club = 0.0, prices = 0.0, trans = 0.0,
             stats = 0.0, rs_natives = 0.0, rs_many = 0.0, rs_rows = 0.0 },
}

local label_buf = buffer.create(128)
local plate_buf = buffer.create(16)
local model_name_cache: { [string]: string } = {}

local page: any = nil
local list_drift: any = nil
local list_handling: any = nil
local list_stats: any = nil
local list_club: any = nil
local list_prices: any = nil

-- ---------------------------------------------------------------------------
-- Small helpers
-- ---------------------------------------------------------------------------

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

-- In-menu notices are logged in full (and the short status row shows the
-- result). Driftify never posts a game HUD message: neither the "toast" notice
-- nor the HUD hint box (VISE::_SHOW_HINT) -- both are game UI that can hold
-- the player's input while shown. On-screen feedback while driving is drawn
-- as a Direct2D card by driftify-core.asi (the drift meter).
local function popup(title: string, body: string)
    vise.log("[driftify] POPUP " .. title .. ": " .. body)
end

local function drift_mult_of(dist: number): number
    local steps = math.floor(math.max(0.0, dist) / DRIFT_MULT_STEP)
    return math.min(1.0 + steps * DRIFT_MULT_INC, DRIFT_MULT_MAX)
end

-- Skill angle bonus: x1.0 at the 20 deg entry angle, rising smoothly to x2.0
-- at 60+ deg. Deeper, more committed slides pay more per metre.
RUN.angle_mult_of = function(slip: number): number
    local t = math.clamp((slip - DRIFT_MIN_SLIP) / (RUN.ANGLE_FULL - DRIFT_MIN_SLIP), 0.0, 1.0)
    return 1.0 + t * (RUN.ANGLE_BONUS_MAX - 1.0)
end

-- The status row is part of the F5 page, so its text is kept short: the game
-- allows 360 script sprites per frame and ui_kit draws one sprite per letter.
-- The full message always goes to vise.log.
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

-- ui_kit's Pause menu copies each row spec into its own row table, so a
-- submenu's visible rows are NOT the spec tables captured when it was built.
-- Badges / hidden flags / slider values are therefore mirrored onto the live
-- rows (menu:get(id)) as well, so changes show up in the open menu at once.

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

-- ---------------------------------------------------------------------------
-- Storage
-- ---------------------------------------------------------------------------

local function save_cfg()
    pcall(vise.storage.set, CFG_KEY, {
        auto_apply = CFG.auto_apply, sticky = CFG.sticky,
        front_grip_unlocked = CFG.front_grip_unlocked,
        drivetrain_unlocked = CFG.drivetrain_unlocked,
        reverse_only_unlocked = CFG.reverse_only_unlocked,
        reverse_only = CFG.reverse_only,
        reverse_delay = CFG.reverse_delay,
        menu_key = CFG.menu_key, menu_pad = CFG.menu_pad, scans = CFG.scans,
        speed_unit = CFG.speed_unit, speedo = CFG.speedo, drift_meter = CFG.drift_meter,
        drive_enabled = CFG.drive_enabled,
        shift_up_key = CFG.shift_up_key, shift_down_key = CFG.shift_down_key,
        shift_up_pad = CFG.shift_up_pad, shift_down_pad = CFG.shift_down_pad,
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
    -- Front Grip is per car now (saved under TIERS_KEY as front_grips); the
    -- old global value is ignored so it cannot bleed onto other cars. The old
    -- cycling option / non-stock value only tells us the unlock was bought.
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
        CFG.reverse_delay = math.clamp(t.reverse_delay, 0.0, 1.0)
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
    if type(t.speed_unit) == "number" then
        CFG.speed_unit = if t.speed_unit == 1 then 1 else 0
    end
    if type(t.speedo) == "boolean" then
        CFG.speedo = t.speedo
    end
    if type(t.drift_meter) == "boolean" then
        CFG.drift_meter = t.drift_meter
    end
    if type(t.drive_enabled) == "boolean" then
        CFG.drive_enabled = t.drive_enabled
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
    if type(t.scans) == "table" then
        for k, sv in pairs(t.scans :: any) do
            if type(k) == "string" and type(sv) == "string" then
                CFG.scans[k] = sv
            end
        end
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

-- Banks the current drift combo into career points, ranking up and paying any
-- cash bonuses the new rank earns. The summary is shown in the Drift HUD panel.
-- Slides under DRIFT_MIN_BANK_M metres (normal cornering slip) are dropped
-- silently so tiny slips do not spam the HUD, status and log.
local function bank_combo()
    local bk0 = CFG.now_ms()
    local pts = math.floor(RUN.combo)
    local dist = RUN.combo_dist
    local mult = RUN.combo_mult
    local peak = RUN.peak_slip
    local avg = if RUN.angle_dist > 0.0 then RUN.angle_sum / RUN.angle_dist else 0.0
    RUN.combo = 0
    RUN.combo_dist = 0.0
    RUN.combo_time = 0.0
    RUN.combo_mult = 1.0
    RUN.combo_hold = 0.0
    RUN.angle_mult = 1.0
    RUN.cur_slip = 0.0
    RUN.peak_slip = 0.0
    RUN.angle_sum = 0.0
    RUN.angle_dist = 0.0
    if pts <= 0 or dist < DRIFT_MIN_BANK_M then
        DBG.tbk_total = 0.0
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
    local sv0 = CFG.now_ms()
    save_club()
    local sv1 = CFG.now_ms()
    local save_ms = if sv0 ~= nil and sv1 ~= nil then sv1 - sv0 else 0.0
    DBG.tbk_save = (DBG.tbk_save or 0.0) + save_ms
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
    local bk1 = CFG.now_ms()
    local bank_ms = if bk0 ~= nil and bk1 ~= nil then bk1 - bk0 else 0.0
    DBG.tbk_total = bank_ms
    DBG.tbk_sum = (DBG.tbk_sum or 0.0) + bank_ms
    if bank_ms >= 4.0 then
        vise.log(string.format("[driftify] BANKCOST ms total=%.1f save=%.1f (pts=%d)", bank_ms, save_ms, pts))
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
    pcall(vise.storage.set, TIERS_KEY, { cars = TIERS, front_grips = CFG.front_grips,
        drive_layouts = CFG.drive_layouts,
        drive_modes = CFG.drive_modes, drive_up_rpms = CFG.drive_up_rpms, drive_down_rpms = CFG.drive_down_rpms })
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
                            -- Old combined Tire & Traction tier: it did both the
                            -- launch (loss mult) and high-speed (grip mult) work.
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
    -- Per-car Front Grip values (same specific-car keys as TIERS).
    if type(t.front_grips) == "table" then
        for car_key, fv in pairs(t.front_grips :: any) do
            if type(car_key) == "string" and type(fv) == "number" and fv == fv then
                local val = math.clamp(fv, GRIP_SETS.front_min, GRIP_SETS.front_max)
                if val > GRIP_SETS.front_min + 1e-6 then
                    CFG.front_grips[car_key] = val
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
                CFG.drive_up_rpms[car_key] = math.clamp(math.floor(rv / 100 + 0.5) * 100, 4000, 9000)
            end
        end
    end
    if type(t.drive_down_rpms) == "table" then
        for car_key, rv in pairs(t.drive_down_rpms :: any) do
            if type(car_key) == "string" and type(rv) == "number" and rv == rv then
                CFG.drive_down_rpms[car_key] = math.clamp(math.floor(rv / 100 + 0.5) * 100, 1000, 5000)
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

-- ---------------------------------------------------------------------------
-- Pricing
-- ---------------------------------------------------------------------------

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
        deform_mult = 1.0,
        grip_mult = 1.0,
        low_speed_traction = s_traction,
    }

    -- Each stage is the complete state for that tier (not a delta from lower
    -- tiers). Multipliers multiply across different upgrades; other keys override
    -- in catalog order.
    for _, u in ipairs(UPGRADES) do
        local lvl = math.min(tiers[u.id] or 0, #u.stages)
        if lvl > 0 then
            for k, v in pairs(u.stages[lvl]) do
                if k == "power_mult" or k == "max_vel_mult" or k == "bias_mult"
                    or k == "traction_loss_mult" or k == "final_drive_mult"
                    or k == "brake_mult" or k == "deform_mult" or k == "grip_mult" then
                    p[k] = p[k] * v
                else
                    p[k] = v
                end
            end
        end
    end

    -- Front Grip slider (Drift Settings, once unlocked): fTractionBias above
    -- 0.50 shifts grip to the front axle and takes it off the rear. The value
    -- is per car (front_grip_of(car_key)), so no other car inherits it. Ignored
    -- while locked, on a stock reset, or at the stock 0.50 position.
    local traction_bias = s_traction_bias
    if not no_options and CFG.front_grip_unlocked then
        local fb = front_grip_of(car_key)
        if fb > GRIP_SETS.front_min + 1e-6 then
            traction_bias = math.max(s_traction_bias, fb)
        end
    end

    -- Drivetrain submenu layout (once unlocked): per-car absolute front share
    -- (RWD 0.0 / AWD 0.5 / FWD 1.0). Ignored on a stock reset (no_options).
    -- High-Speed Traction multiplies the per-axle tyre friction multipliers and
    -- all six grip caps by grip_mult (real overall grip); Low-Speed Traction
    -- scales fLowSpeedTractionLossMult toward 0.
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
    return {
        drift_item = p.drift_item == true,
        reduce_grip = p.reduce_grip == true,
        power = math.clamp(p.power_mult, 0.5, 8.0),
        top_speed_pct = math.clamp(p.top_speed_pct, -99.0, 100.0),
        max_flat_vel = math.clamp(s_max_vel * p.max_vel_mult, 1.0, 300.0),
        -- fLowSpeedTractionLossMult: 0 = no low-speed traction loss (full launch
        -- grip), higher = more wheelspin off the line. Tire & Traction scales the
        -- car's captured stock value down toward 0; it never raises it.
        low_speed_traction = math.clamp(s_traction * p.traction_loss_mult, 0.0, 100.0),
        traction_bias = math.clamp(traction_bias, 0.0, 1.0),
        drive_bias = math.clamp(drive_bias, 0.0, 1.0),
        -- fFinalDriveRatio: shorter final drive (higher number) = more wheel
        -- torque and faster take-off. Take-Off also raises max_flat_vel by the
        -- same multiplier (p.max_vel_mult), so the top speed stays stock.
        final_drive = math.clamp(s_final_drive * p.final_drive_mult, 0.1, 20.0),
        -- Brakes: higher fBrakeForce = shorter stopping distance (always good).
        brake_force = math.clamp(s_brake * p.brake_mult, 0.0, 100.0),
        -- Reinforced Chassis: lower fDeformationScale = less crash deformation.
        deform_scale = math.clamp(s_deform * p.deform_mult, 0.0, 10.0),
        grip_mult = math.clamp(p.grip_mult, 0.5, 4.0),
        grip_values = (function()
            local g: { [string]: number } = {}
            for _, name in ipairs(GRIP_SETS.all) do
                g[name] = math.clamp(s_grip[name] * p.grip_mult, 0.0, 100.0)
            end
            return g
        end)(),
    }
end

local function summary_of(profile: { [string]: any }): string
    return string.format(
        "power=%.2fx speed%%=%.0f maxvel=%.1f trac=%.1f tbias=%.3f bias=%.2f drive=%.2f brake=%.2f deform=%.2f tire=x%.2f grip=%s kit=%s",
        profile.power, profile.top_speed_pct, profile.max_flat_vel,
        profile.low_speed_traction, profile.traction_bias, profile.drive_bias, profile.final_drive,
        profile.brake_force, profile.deform_scale,
        profile.grip_mult or 1.0,
        tostring(profile.reduce_grip), tostring(profile.drift_item)
    )
end

-- ---------------------------------------------------------------------------
-- Game natives (called inside vise.on_tick / UI callbacks pumped by it)
-- ---------------------------------------------------------------------------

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

-- Identity of a specific car for F5-menu purchases: model + plate so two cars
-- of the same model stay separate; without a plate the handle is used (then the
-- tiers last only while that car instance exists).
local function menu_key(veh: any, mh: string): string
    -- plate_of() goes through VISE::_GET_VEHICLE_PLATE_TEXT, a slow native
    -- (~35-50 ms in game). Cache the identity per current vehicle instance; the
    -- cache is cleared when leaving the car (leave_vehicle).
    local vk = veh_key(veh)
    local cache = CFG.menu_key_cache
    if cache ~= nil and cache.vk == vk and cache.mh == mh then
        return cache.key
    end
    local plate = plate_of(veh)
    local key = if plate ~= nil then mh .. "|" .. plate else mh .. "|@" .. vk
    CFG.menu_key_cache = { vk = vk, mh = mh, key = key }
    return key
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

-- Cached wallet balance for purchase checks: VISE::_ADD_CASH is a slow native
-- (~35-45 ms), so read it once when the menu opens / on car entry / after each
-- charge instead of before every purchase.
CFG.wallet_cached = function(): number
    if CFG.wallet_cache ~= nil and CFG.wallet_cache >= 0 then
        return CFG.wallet_cache
    end
    return wallet_balance()
end

-- ---------------------------------------------------------------------------
-- Driftify core bridge (packages/driftify/plugins/driftify-core.asi)
-- ---------------------------------------------------------------------------
-- Stock VISE has no writable handling-block / gearbox / gear telemetry fields.
-- The packaged driftify-core.asi plugin does those guarded memory operations
-- and answers synchronous RPC events emitted on the script tick:
--   request  "driftify:rpc"     { id, op, h = handle hex, f, v, o, g }
--   response "driftify:rpc_res" { id, ok, v, r, a, b, g, c }
-- VISE delivers native plugin events synchronously on the script tick thread,
-- so the response is already dispatched when events.emit returns.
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

-- Batched handling read (plugin op "get_many"): one RPC for many fields.
-- Returns nil when the plugin does not support the op (caller falls back to
-- individual get_handling calls).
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

-- Arms / clears the final-drive invariant watcher inside driftify-core.asi.
-- The plugin enforces (stored final drive x max-speed factor == base) inside
-- the cheap 'gear' RPC path, so no per-tick memory RPCs are needed from Lua.
CFG.fd_arm = function(veh: any, base_fd: number?)
    local h = if veh ~= nil then handle_hex(veh) else nil
    if h == nil then
        return
    end
    core_call("fd_set", { h = h, v = if type(base_fd) == "number" and base_fd > 0.0 then base_fd else 0.0 })
end

local function get_handling_raw(veh: any, offset: number): number?
    local h = handle_hex(veh)
    if h == nil then
        return nil
    end
    local res = core_call("raw", { h = h, o = offset })
    if res ~= nil and res.ok == 1 and type(res.v) == "number" and res.v == res.v then
        return res.v
    end
    return nil
end

-- Whether the loaded driftify-core plugin exposes the per-axle tyre grip
-- fields (old plugin builds do not; High-Speed Traction then skips them and
-- logs a hint). Cached in CFG._grip_core_level: 2 = friction multipliers +
-- grip caps available, 1 = six grip caps only, 0 = no grip fields.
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
            return
        end
        STOCK[key] = nil
    elseif STOCK[model_hex] ~= nil then
        -- Older save: model-keyed stock captured before per-car stock. Seed
        -- this car from that known-stock snapshot instead of the live car
        -- (which might already carry tuned values).
        local legacy = STOCK[model_hex] :: any
        if not (legacy._grip_incomplete == 1 and grip_core_level(veh) >= 2) then
            local copy: { [string]: number } = {}
            for k, v in pairs(legacy) do
                if type(k) == "string" and type(v) == "number" then
                    copy[k] = v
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

-- ---------------------------------------------------------------------------
-- Custom drivetrain (transmission controller)
-- ---------------------------------------------------------------------------
-- The game's own automatic gearbox is kept for ratios, clutch, engine sound
-- and reverse, but Driftify can take over the shift decisions:
--   mode 0 Stock Auto   : untouched game gearbox (default)
--   mode 1 Driftify Auto: our RPM-based shift schedule
--   mode 2 Manual       : E / Q (keyboard) or D-Pad Up / Down (controller)
-- Gear changes are forced with the game native
-- VEHICLE::_SET_VEHICLE_MAXIMUM_AND_MINIMUM_GEAR(veh, max, min); with max = min
-- the gearbox stays in that gear (the native clamps current + next gear right
-- away), while the game keeps running the clutch/ratio/engine simulation.
-- Telemetry (current gear, gear count, ratio table) comes from the packaged
-- driftify-core plugin RPC (RPC ops gear / ratio); engine RPM comes from the
-- game native VEHICLE::GET_VEHICLE_ENVEFF_SCALE.
-- Everything is kept on the single DRIVE table (methods as fields) so the
-- script stays well under Luau's 200 top-level local registers.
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
    rev_e8 = nil :: number?, -- saved forward ratio index restored on release
    rev_kick = false, -- plugin transmission kick currently active
    -- Rev-limiter plateau detection: highest rpm seen in the current gear and
    -- when it last rose. Lets low-revving cars whose limiter sits below the
    -- configured upshift RPM still upshift instead of bouncing in one gear.
    rpm_peak = 0.0,
    rpm_peak_at = 0.0,
    -- Performance: controller runs at 20 Hz (not every frame); speed/gear are
    -- cached for the 5 Hz speedometer; layout is pure-Lua (no native reads).
    layout = "?",
    next_update = 0.0,
    cache_vkey = nil,
    cache_gear = nil,
    cache_speed = nil,
    cache_at = -1.0,
    -- Per-car fast path for entries: handle + front-grip value that the last
    -- successful full profile apply was written to (only used when the very
    -- same vehicle instance is entered again).
    applied_vk = {} :: { [string]: string },
    applied_front = {} :: { [string]: number },
    applied_layout = {} :: { [string]: number },
    -- Kerosene (ViceHook plugin) Drivetrain & Sound detection. The core plugin
    -- reads plugins\Kerosene\drivetrain.ini (enabled=0|1); when Kerosene's
    -- custom drivetrain is ON, Driftify hands the gearbox over (auto-pause).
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

-- Reverse Only upgrade: purchasable toggle. ON = while the brake/reverse
-- control is held the gearbox is forced into reverse (gear 0), so the button
-- only ever reverses instead of braking when rolling forward.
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

-- Reverse kick (driftify-core "rev" RPC): the gear-range native only clamps
-- the gear indices; the transmission still blends its effective ratio over
-- time and picks forward/reverse from its forward ratio index. While engaged,
-- pin the forward ratio index to reverse and the blend to the reverse ratio
-- every tick so reverse torque applies immediately; on release restore the
-- saved forward index and reset the blend so forward driving resumes at once.
DRIVE.reverse_kick = function(veh: any, engage: boolean): boolean
    local h = handle_hex(veh)
    if h == nil then
        return false
    end
    if engage then
        local res = core_call("rev", { h = h, m = 1 })
        if res ~= nil and res.ok == 1 then
            if DRIVE.rev_e8 == nil and type(res.oe) == "number" then
                DRIVE.rev_e8 = math.floor(res.oe)
            end
            DRIVE.rev_kick = true
            return true
        end
        return false
    end
    local e = if type(DRIVE.rev_e8) == "number" then DRIVE.rev_e8 else 0
    core_call("rev", { h = h, m = 2, e = e })
    DRIVE.rev_e8 = nil
    DRIVE.rev_kick = false
    return true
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

DRIVE.forget = function()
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
    DRIVE.rev_e8 = nil
    DRIVE.rev_kick = false
end

-- Restores the game's stock gear range on the car Driftify was driving.
DRIVE.detach = function(veh: any?)
    if DRIVE.vkey == nil then
        return
    end
    local v = if veh ~= nil then veh else LAST_VEH
    if v ~= nil and DRIVE.rev_kick then
        DRIVE.reverse_kick(v, false)
    end
    if v ~= nil and DRIVE.count >= 2 then
        DRIVE.set_range(v, DRIVE.count, 0)
    end
    DRIVE.forget()
end

DRIVE.attach = function(veh: any, vkey: string, mkey: string)
    DRIVE.forget()
    DRIVE.vkey = vkey
    DRIVE.mkey = mkey
    DRIVE.mode = if DRIVE.is_enabled() then DRIVE.mode_of(mkey) else 0
    if CUR_MH ~= nil then
        local okp, prof = pcall(profile_from_tiers, mkey, CUR_MH, CUR_TIERS)
        if okp and type(prof) == "table" then
            DRIVE.layout = DRIVE.layout_of(prof.drive_bias)
        end
    end
    -- Stock Auto normally hands the gearbox back untouched; the Reverse Only
    -- upgrade still needs the gear count/current gear so it can force gear 0
    -- while the reverse control is held.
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
    -- Gear ratios are fetched lazily only when a downshift is considered, so
    -- entering a car costs 2 core calls (count + gear) instead of 2 + count.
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

    -- Reverse Only fast path: runs EVERY tick (not on the 20 Hz shift
    -- throttle) so pressing or releasing the brake/reverse input changes the
    -- gear range on the same frame. Reverse delay is the hold time before
    -- reverse engages (0 = instant).
    if rev_only then
        local held = DRIVE.reverse_held()
        if held then
            if DRIVE.rev_holding then
                DRIVE.reverse_kick(veh, true)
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
                DRIVE.rev_e8 = nil
                DRIVE.rev_holding = true
                DRIVE.set_range(veh, 0, 0)
                DRIVE.last_max = 0
                DRIVE.last_min = 0
                DRIVE.reassert_at = clock + 5.0
                DRIVE.reverse_kick(veh, true)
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
            if DRIVE.rev_kick then
                DRIVE.reverse_kick(veh, false)
            end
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
        end
    elseif DRIVE.rev_holding then
        -- Reverse Only was switched off while holding: restore the range.
        DRIVE.rev_holding = false
        DRIVE.rev_since = nil
        if DRIVE.rev_kick then
            DRIVE.reverse_kick(veh, false)
        end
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

    -- Standstill / reverse: leave the stock 0..1 range open so the game can
    -- select reverse or launch in first gear. We take over once moving forward.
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
        -- Driftify Auto: upshift near the top of the rev range, downshift as
        -- revs fall (with a predicted-RPM guard so a downshift cannot over-rev).
        local up_rpm = DRIVE.up_rpm_of(mkey)
        local down_rpm = DRIVE.down_rpm_of(mkey)
        if rpm > 0 and clock - DRIVE.last_shift >= cooldown then
            if want < top and (rpm >= up_rpm or rpm_plateau) then
                want += 1
            elseif want > 1 and rpm <= down_rpm then
                local pr = DRIVE.predict_rpm(veh, want, want - 1, rpm)
                if pr == nil or pr <= up_rpm * 0.97 then
                    want -= 1
                end
            end
        end
        -- Anti-stall: nearly stopped in a higher gear -> drop one gear at a time.
        if want > 1 and speed < 2.5 and rpm > 0 and rpm < 1500 and clock - DRIVE.last_shift >= cooldown then
            want = math.max(1, want - 1)
        end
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
        vise.log(string.format("[driftify] GEAR %s %d->%d rpm=%.0f speed=%.1f model=%s",
            if mode == 1 then "AUTO" else "MANUAL", old_g, want, rpm, speed, tostring(CUR_MH)))
        DRIVE.set_range(veh, want, want)
        DRIVE.last_max = want
        DRIVE.last_min = want
        DRIVE.reassert_at = clock + 5.0
        return
    end

    -- Keep the chosen gear held: re-assert the game's gear range when the game
    -- has moved the current gear away from the held one, the range was never
    -- set for this gear, or every 5 s as a safety net (the old unconditional
    -- 1 s re-assert called VEHICLE::_SET_VEHICLE_MAXIMUM_AND_MINIMUM_GEAR every
    -- second and was a measurable hitch source).
    if cur ~= DRIVE.gear or DRIVE.last_max ~= DRIVE.gear or DRIVE.last_min ~= DRIVE.gear
        or clock >= DRIVE.reassert_at then
        DRIVE.set_range(veh, DRIVE.gear, DRIVE.gear)
        DRIVE.last_max = DRIVE.gear
        DRIVE.last_min = DRIVE.gear
        DRIVE.reassert_at = clock + 5.0
    end
end

-- Always-on car speedometer card (Direct2D, no input blocking). 5 Hz update,
-- reuses the drivetrain controller's cached speed/gear when active, and only
-- flips HUD.speed_* when a displayed value actually changed (the overlay then
-- redraws only those changed frames).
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
    local gear_str = "-"
    if gear ~= nil then
        if gear == 0 then
            gear_str = "R"
        else
            gear_str = tostring(gear)
        end
    end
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
        -- Saved per-car mode, with the live custom-drivetrain state appended
        -- (stock gearbox while the toggle is off or Kerosene's drivetrain is on).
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
            gear_text = string.format("G%d/%d %s", cur, count - 1, label)
        elseif cur ~= nil then
            gear_text = string.format("G%d %s", cur, label)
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

-- Gives every Driftify shop label (tab, list pages, item names, descriptions)
-- our own words through VISE's game-UI text table. The mod shop table stores
-- label hashes only, so without this the page and its items render blank.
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
    plan("fCheatPowerIncrease", math.clamp(p.power, 0.5, 8.0), 0.5, 8.0)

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
    -- The gearbox field is the physical final drive (stock x Take-Off) divided
    -- by the game's top-speed factor (C10+0x8C). Read the factor now, after
    -- sync_top_speed_pct: right after a pct change it still holds the previous
    -- factor, and the physics tick (FUN_1424e5910) re-divides the ratio by the
    -- new/old factor itself. The watcher below keeps the product invariant.
    local fd_field = p.final_drive
    if type(fd_field) == "number" then
        local m_live = live_get("fMaxSpeedScale")
        if type(m_live) == "number" and m_live == m_live and m_live >= 0.05 then
            fd_field = math.clamp(fd_field / m_live, 0.1, 20.0)
        end
    end
    plan("fFinalDriveRatio", fd_field, 0.1, 20.0)

    if #order > 0 then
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

    if p.drift_item == true then
        total += 1
        local ok_slot, slot_item = pcall(vise.native.call, "VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE", "h,u32->u32", veh, RACE_PREP_SLOT)
        if ok_slot and slot_item == DRIFT_ITEM then
            okn += 1
        else
            local ok_add, added = pcall(vise.native.call, "VEHICLE::_ADD_MOD_ITEM_TO_VEHICLE", "h,u32,b->", veh, DRIFT_ITEM, false)
            if ok_add and added ~= false then
                okn += 1
            else
                table.insert(mism, "ADD_MOD_ITEM_TO_VEHICLE failed")
            end
        end
    end
    return okn, total, mism
end

-- Applies profile + logs the result. Returns ok_count, total, mismatches.
local function apply_and_log(veh: any, profile: { [string]: any }, reason: string, model_hex: string?): (number, number, { string })
    local okn, total, mism = apply_profile(veh, profile, model_hex)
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
    local fd_mult = final_drive_mult_of(tiers)
    local ts_factor = top_speed_factor_of(tiers)
    local had_drift = get_slot_item(veh, RACE_PREP_SLOT) == DRIFT_ITEM
    local okn, total, mism = apply_and_log(veh, prof, reason, mh)
    if prof.drift_item == true and not had_drift then
        DRIFT_ADDED[mkey] = true
    elseif prof.drift_item ~= true and DRIFT_ADDED[mkey] == true then
        pcall(vise.native.call, "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", veh, DRIFT_ITEM)
        DRIFT_ADDED[mkey] = nil
    end
    APPLIED_TIERS[mkey] = tiers
    if #mism == 0 then
        DRIVE.applied_vk[mkey] = vkey
        DRIVE.applied_front[mkey] = CFG.front_grips[mkey]
        DRIVE.applied_layout[mkey] = CFG.drive_layouts[mkey]
    end
    FD.mult[vkey] = fd_mult
    -- FD.target is the desired physical final drive (base product). The plugin
    -- watcher keeps (stored final drive x max-speed factor) equal to it.
    FD.target[vkey] = if fd_mult > 1.0 or ts_factor > 1.0 + 1e-6 then prof.final_drive else nil
    FD.base[vkey] = prof.final_drive
    CFG.fd_arm(veh, FD.target[vkey])
    return okn, total, mism
end

-- Undoes Driftify's writes on the current car (stock values, Drift Setup item
-- removed only when Driftify fitted it, reduce-grip off). The car keeps any
-- mod-shop items installed in its own slots, so getting back in re-applies.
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
            pcall(vise.native.call, "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", veh, DRIFT_ITEM)
        end
        pcall(vise.native.call, "VEHICLE::SET_VEHICLE_REDUCE_GRIP", "h,b->", veh, false)
    end
    GRIP_ON[vkey] = nil
end

-- Player left the car. With sticky ON (default) the tuned values stay on that
-- car: VISE gives each tuned car its own CHandlingData copy on the first
-- CHandlingData write, so those values no longer affect other cars of the model.
-- With sticky OFF the car is restored to stock on exit.
local function leave_vehicle(reason: string)
    -- Hand the gearbox back before this car is left.
    DRIVE.detach(LAST_VEH)
    if RUN.combo_dist > 0.0 or RUN.combo > 0.0 then
        bank_combo()
    end
    RUN.sample = 0.0
    RUN.drifting = false
    RUN.slip_hold = 0.0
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

-- ---------------------------------------------------------------------------
-- Charging (wallet check happens before the deduction)
-- ---------------------------------------------------------------------------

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

-- ---------------------------------------------------------------------------
-- Car stats readout
-- ---------------------------------------------------------------------------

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
    -- Each call is timed into DBG.prof (rs_*) for the OPENCOST / MENUSYNCCOST
    -- diagnostics so the slow ~250 ms call is named, not guessed.
    local pf = DBG.prof
    local t = CFG.now_ms()
    local mh = get_model_hex(veh)
    pf.rs_model = (CFG.now_ms() or 0.0) - (t or 0.0)
    set_stat_row("st_title", vehicle_display_name(mh))
    set_stat_row("st_model", if mh ~= nil then mh else "?")
    pf.rs_class, pf.rs_eng, pf.rs_body, pf.rs_emax, pf.rs_kit, pf.rs_slot = 0.0, 0.0, 0.0, 0.0, 0.0, 0.0

    t = CFG.now_ms()
    local ok_cls, cls = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_CLASS", "h->i32", veh)
    pf.rs_class = (CFG.now_ms() or 0.0) - (t or 0.0)
    t = CFG.now_ms()
    local ok_eng, eng = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_ENGINE_HEALTH", "h->f32", veh)
    pf.rs_eng = (CFG.now_ms() or 0.0) - (t or 0.0)
    t = CFG.now_ms()
    local ok_body, body = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_BODY_HEALTH", "h->f32", veh)
    pf.rs_body = (CFG.now_ms() or 0.0) - (t or 0.0)
    t = CFG.now_ms()
    local ok_emax, emax = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_ESTIMATED_MAX_SPEED", "h->f32", veh)
    pf.rs_emax = (CFG.now_ms() or 0.0) - (t or 0.0)
    -- VISE::_GET_VEHICLE_MOD_KIT_HASH is one of the slow VISE natives (~35-50 ms,
    -- like _GET_VEHICLE_PLATE_TEXT). The mod kit does not change while sitting
    -- in the menu, so cache it per vehicle instance instead of re-reading it on
    -- every 1.5 s stats refresh.
    local vk = veh_key(veh)
    if DBG.kit_vk ~= vk then
        DBG.kit_vk = vk
        DBG.kit_val = nil
    end
    local kit = DBG.kit_val
    local ok_kit = kit ~= nil
    if kit == nil then
        t = CFG.now_ms()
        local okk, kv = pcall(vise.native.call, "VISE::_GET_VEHICLE_MOD_KIT_HASH", "h->u32", veh)
        pf.rs_kit = (CFG.now_ms() or 0.0) - (t or 0.0)
        if okk and type(kv) == "number" then
            kit = kv
            DBG.kit_val = kv
            ok_kit = true
        end
    end
    t = CFG.now_ms()
    local ok_slot, slot_item = pcall(vise.native.call, "VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE", "h,u32->u32", veh, RACE_PREP_SLOT)
    pf.rs_slot = (CFG.now_ms() or 0.0) - (t or 0.0)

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
    t = CFG.now_ms()
    local sget = CFG.get_handling_many(veh, stat_names)
    pf.rs_many = (CFG.now_ms() or 0.0) - (t or 0.0)
    for _, f in ipairs(STATS_FIELDS) do
        local v = if sget ~= nil then sget[f[1]] else get_handling(veh, f[1])
        set_stat_row("st_f_" .. f[1], fmt_opt(v))
    end
end

-- ---------------------------------------------------------------------------
-- UI sync
-- ---------------------------------------------------------------------------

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
        if RUN.combo_dist >= DRIFT_MIN_BANK_M and RUN.combo >= 1.0 then
            r_combo.text = string.format("+%d pts  x%.1f  %.0f m  %.0f deg", math.floor(RUN.combo), RUN.combo_mult, RUN.combo_dist, RUN.cur_slip)
        else
            r_combo.text = "0 pts"
        end
    end
    local r_mult = list_club:get("club_mult")
    if r_mult ~= nil then
        local m = drift_mult_of(RUN.combo_dist)
        if m >= DRIFT_MULT_MAX then
            r_mult.text = string.format("x%.1f MAX", m)
        else
            local next_at = (math.floor(RUN.combo_dist / DRIFT_MULT_STEP) + 1) * DRIFT_MULT_STEP
            r_mult.text = string.format("x%.1f  next at %.0f m", m, next_at)
        end
    end
    local r_best = list_club:get("club_best")
    if r_best ~= nil then r_best.text = string.format("%d pts", CLUB.best_combo) end
    local r_earn = list_club:get("club_earned")
    if r_earn ~= nil then r_earn.text = money(CLUB.earned) end
end

-- Mirror the Front Grip unlock/slider state onto the live submenu rows
-- (hidden flags, unlock badge, slider value) so buying the unlock immediately
-- shows the slider instead of the "Unlock Front Grip" row. Kept on CFG so it
-- adds no new top-level local (the script is close to Luau's 200-register cap).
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

-- ---------------------------------------------------------------------------
-- Actions
-- ---------------------------------------------------------------------------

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
    CFG.drive_layouts[mkey] = nil
    CFG.drive_modes[mkey] = nil
    save_tiers()
    local ok_rm = pcall(vise.native.call, "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", veh, DRIFT_ITEM)
    -- Also remove any Driftify shop items installed on this car (mod shop tab).
    for _, u in ipairs(UPGRADES) do
        local item = get_slot_item(veh, SHOP_SLOT[u.id])
        if item ~= nil and item ~= 0 then
            pcall(vise.native.call, "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", veh, item)
        end
    end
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

-- ---------------------------------------------------------------------------
-- Tabs
-- ---------------------------------------------------------------------------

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

-- Shared "Options" submenu: the free reset + the two global switches. These
-- rows live in a submenu so the Drift / Handling tabs stay inside the game's
-- 360 script-sprite budget (ui_kit draws one sprite per letter).
local function make_options_menu(): any
    local reset_row = UI.action("Reset car to stock", function()
        if confirm_arm("reset_car", "reset this car to stock (free)") then
            reset_car_tiers()
        end
    end, { id = "reset_car", badge = "Free", desc = "Clears tiers; restores stock." })
    CONFIRM_ROW["reset_car"] = reset_row
    CONFIRM_BACKUP["reset_car"] = "Free"
    -- Rebindable menu shortcut: cycles keyboard key and controller combo.
    local key_row: any
    key_row = UI.action("Menu key (keyboard)", function()
        local idx = 1
        for i, k in ipairs(CFG.menu_keys) do
            if k == CFG.menu_key then
                idx = i
                break
            end
        end
        CFG.menu_key = CFG.menu_keys[(idx % #CFG.menu_keys) + 1]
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
        CFG.menu_pad = (CFG.menu_pad % #CFG.menu_pads) + 1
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
    local drive_row = UI.toggle("Custom drivetrain", CFG.drive_enabled, function(on: boolean)
        CFG.drive_enabled = on
        save_cfg()
        DRIVE.on_capability_changed()
        local note = if on and DRIVE.kero.active then " (Kerosene drivetrain active: paused)" else ""
        set_status("Custom drivetrain " .. (if on then "ON" else "OFF") .. note)
        CFG.sync_trans_ui()
    end, { id = "drive_enabled", desc = "Driftify Auto/Manual. OFF = stock." })
    local kero_row = UI.info("Kerosene drivetrain", DRIVE.kerosene_text(), {
        id = "kerosene",
        desc = "Kerosene drivetrain state.",
    })
    return UI.menu("Options", {
        reset_row,
        key_row,
        pad_row,
        units_row,
        speedo_row,
        drift_meter_row,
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

local function make_trans_menu(): any
    local mode_row = UI.choice("Mode", DRIVE.mode_names, 1, function(_opt: string, idx: number)
        local veh = get_current_vehicle()
        local mh = if veh ~= nil then get_model_hex(veh) else nil
        local mkey = if veh ~= nil and mh ~= nil then menu_key(veh, mh) else nil
        if not DRIVE.set_mode(veh, mkey, math.clamp(idx - 1, 0, 2)) then
            CFG.sync_trans_ui()
        end
    end, { id = "trans_mode", desc = "Stock / Driftify Auto / Manual." })
    local gear_row = UI.info("Gear", "-", { id = "trans_gear", desc = "Current gear / mode." })
    local up_rpm_row = UI.slider("Upshift RPM", {
        id = "shift_up_rpm",
        min = 4000, max = 9000, step = 100,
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
        CFG.drive_up_rpms[mkey] = math.clamp(math.floor(v / 100 + 0.5) * 100, 4000, 9000)
        save_tiers()
        CFG.sync_trans_ui()
        set_status(string.format("Upshift RPM: %d", CFG.drive_up_rpms[mkey]))
    end)
    local down_rpm_row = UI.slider("Downshift RPM", {
        id = "shift_down_rpm",
        min = 1000, max = 5000, step = 100,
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
        CFG.drive_down_rpms[mkey] = math.clamp(math.floor(v / 100 + 0.5) * 100, 1000, 5000)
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
    -- Reverse Only: one-time purchasable unlock (default $5,000, editable in
    -- Prices) that reveals a toggle. ON = the brake/reverse input always
    -- selects reverse gear, even while the car is still rolling forward.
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
        desc = "One-time unlock: reverse button only reverses.",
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
            if veh ~= nil and DRIVE.rev_kick then
                DRIVE.reverse_kick(veh, false)
            end
            if veh ~= nil and DRIVE.count >= 2 then
                DRIVE.set_range(veh, DRIVE.count, 0)
            end
            DRIVE.last_max = -99
            DRIVE.last_min = -99
            DRIVE.rev_holding = false
            DRIVE.rev_since = nil
            DRIVE.rev_e8 = nil
        end
        DRIVE.on_capability_changed()
        CFG.sync_reverse_ui()
        set_status("Reverse Only " .. (if on then "ON" else "OFF"))
    end, { id = "reverse_only", desc = "ON: reverse input only reverses. OFF: stock.", hidden = not CFG.reverse_only_unlocked })
    rev_delay_row = UI.slider("Reverse delay", {
        id = "reverse_delay",
        min = 0.0,
        max = 1.0,
        step = 0.05,
        value = CFG.reverse_delay,
        format = "%.2f s",
        desc = "Hold time before reverse engages. 0 = instant.",
        hidden = not CFG.reverse_only_unlocked,
    }, function(v: number)
        if not CFG.reverse_only_unlocked then
            set_status("Reverse Only is locked")
            return
        end
        CFG.reverse_delay = math.clamp(math.floor(v * 100.0 + 0.5) / 100.0, 0.0, 1.0)
        save_cfg()
        CFG.sync_reverse_ui()
        set_status(string.format("Reverse delay: %.2fs", CFG.reverse_delay))
    end)
    CFG.ui_trans_mode = mode_row
    CFG.ui_trans_gear = gear_row
    CFG.ui_rev_unlock = rev_unlock_row
    CFG.ui_rev_toggle = rev_toggle_row
    CFG.ui_rev_delay = rev_delay_row
    return UI.menu("Transmission", { mode_row, gear_row, up_rpm_row, down_rpm_row, up_key_row, down_key_row, up_pad_row, down_pad_row, rev_unlock_row, rev_toggle_row, rev_delay_row })
end

local function make_drift_rows(): { any }
    local rows: { any } = {
        UI.info("Car", "Not in a vehicle", { id = "car_name", desc = "Per-car upgrades." }),
        UI.info("Status", status_text, { id = "status" }),
    }
    for _, r in ipairs(make_tier_rows("drift")) do
        table.insert(rows, r)
    end
    -- Drivetrain swap: one-time unlock (default $5,000, editable in Prices),
    -- then a per-car layout row cycling RWD -> AWD -> FWD through the real
    -- front/rear drive bias (0.0 / 0.5 / 1.0).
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
        -- Only fDriveBiasFront changes: write it directly instead of running
        -- the full profile sweep.
        local cur_bias = get_handling(veh, "fDriveBiasFront")
        local set_ok = set_handling(veh, "fDriveBiasFront", next_bias)
        local rb_bias = get_handling(veh, "fDriveBiasFront")
        local ok_bias = set_ok and rb_bias ~= nil and math.abs(rb_bias - next_bias) <= 0.001
        local layout_name = DRIVE.layout_of(next_bias)
        if ok_bias then
            save_tiers()
            DRIVE.layout = layout_name
            DRIVE.applied_layout[mkey] = next_bias
            vise.log(string.format("[driftify] APPLY DRIVETRAIN model=%s ok=1/1 bias=%.2f", mh, next_bias))
        else
            CFG.drive_layouts[mkey] = prev_bias
            DRIVE.layout = DRIVE.layout_of(CFG.layout_bias_of(mkey))
            vise.log(string.format("[driftify] DRIVETRAIN FAILED model=%s want=%.2f got=%s was=%s set=%s",
                mh, next_bias, tostring(rb_bias), tostring(cur_bias), tostring(set_ok)))
        end
        sync_ui_from_tiers()
        CFG.sync_drivetrain_ui()
        refresh_stats(veh)
        if ok_bias then
            set_status(string.format("Drivetrain: %s (1/1)", layout_name))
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
        desc = "Per car: RWD -> AWD -> FWD.",
        hidden = not CFG.drivetrain_unlocked,
    })
    CFG.ui_dt_unlock = dt_unlock_row
    CFG.ui_dt_layout = dt_layout_row
    CFG.drivetrain_menu = UI.menu("Drivetrain", { dt_unlock_row, dt_layout_row })
    table.insert(rows, UI.submenu("Drivetrain", CFG.drivetrain_menu, {
        id = "drivetrain_menu", desc = "RWD / AWD / FWD swap.",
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
        -- Update the live menu rows too (they are copies of these specs) and
        -- move the highlight from the now-hidden unlock row onto the slider.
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
    slider_row = UI.slider("Front Grip", {
        id = "front_grip_slider",
        min = GRIP_SETS.front_min,
        max = GRIP_SETS.front_max,
        step = 0.01,
        value = front_grip_of(CFG.cur_mkey),
        format = "%.2f",
        desc = "Per car: 0.50 stock; higher loosens rear.",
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
                live_slider.value = GRIP_SETS.front_min
            end
            return
        end
        local vkey = veh_key(veh)
        local mkey = menu_key(veh, mh)
        -- Front Grip is per car: saved under this specific car's identity only.
        CFG.front_grips[mkey] = if val > GRIP_SETS.front_min + 1e-6 then val else nil
        save_tiers()
        CFG.cur_mkey = mkey
        capture_stock(veh, mh, mkey)
        if CUR_VKEY ~= vkey or CUR_MH ~= mh then
            CUR_VKEY = vkey
            CUR_MH = mh
            LAST_VEH = veh
            CUR_TIERS = compute_tiers(veh, mh)
            current_model_hex = mh
        end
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
    CFG.drift_settings_menu = UI.menu("Drift Settings", { unlock_row, slider_row })
    table.insert(rows, UI.submenu("Drift Settings", CFG.drift_settings_menu, {
        id = "drift_settings", desc = "Front Grip.",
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
    CFG.traction_menu = UI.menu("Traction (WIP)", make_tier_rows("traction"))
    CFG.trans_menu = make_trans_menu()
    local inserted_traction = false
    local inserted_trans = false
    for _, r in ipairs(make_tier_rows("handling")) do
        table.insert(rows, r)
        if r.id == "engine_power" then
            table.insert(rows, UI.submenu("Traction (WIP)", CFG.traction_menu, {
                id = "traction", desc = "Not working properly (WIP). Launch + grip.",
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
        table.insert(rows, UI.submenu("Traction (WIP)", CFG.traction_menu, {
            id = "traction", desc = "Not working properly (WIP). Launch + grip.",
        }))
    end
    if not inserted_trans then
        table.insert(rows, UI.submenu("Transmission", CFG.trans_menu, {
            id = "transmission", desc = "Stock / Auto / Manual gearbox.",
        }))
    end
    table.insert(rows, UI.submenu("Options", CFG.options_menu, {
        id = "options", desc = "Reset, keys, toggles.",
    }))
    return rows
end

local function make_debug_rows(): { any }
    return {
        UI.action("Probe car", function()
            DBG.pending_probe = true
        end, { desc = "Logs model, kit, race-prep slot and handling fields." }),
        UI.action("Scan offsets", function()
            DBG.pending_scan = true
        end, { desc = "Reads 4-byte handling offsets 0x000-0x210." }),
        UI.action("Store scan", function()
            DBG.pending_scan_dump = true
        end, { desc = "Scans the car and stores the dump under its model." }),
        UI.action("Diff scans", function()
            DBG.pending_diff = true
        end, { desc = "Diffs the first two stored scans." }),
        UI.action("Probe bias", function()
            DBG.pending_biasprobe = true
        end, { desc = "Reads the 8 bias candidate offsets." }),
        UI.action("Write bias 0.5", function()
            DBG.pending_biastest = true
        end, { desc = "Writes fDriveBiasFront 0.5 and logs the readback." }),
        UI.action("Remove Drift Setup", function()
            DBG.pending_remove = true
        end, { desc = "Removes the Drift Setup item from this car." }),
    }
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
    table.insert(rows, UI.submenu("Debug tools", UI.menu("Debug tools", make_debug_rows()), {
        id = "debug_tools", desc = "Probes and scans.",
    }))
    return rows
end

local function make_club_rows(): { any }
    return {
        UI.info("Rank", "-", { id = "club_rank", desc = "Drift to earn points and cash." }),
        UI.info("Career", "0 pts", { id = "club_points", desc = "All banked Drift Points." }),
        UI.info("Next", "-", { id = "club_next" }),
        UI.info("Combo", "0 pts", { id = "club_combo", desc = string.format("20+ deg slide; banks %.1f s after.", DRIFT_BANK_HOLD) }),
        UI.info("Multiplier", "x1.0", { id = "club_mult", desc = "Dist +0.5x/15m (x5); angle x2." }),
        UI.info("Best", "0 pts", { id = "club_best", desc = "Best single banked combo." }),
        UI.info("Earned", "$0", { id = "club_earned", desc = "Rank cash bonuses." }),
        UI.action("Bank combo now", function()
            if RUN.combo_dist >= DRIFT_MIN_BANK_M and RUN.combo >= 1.0 then
                bank_combo()
                sync_club_ui()
            else
                set_status("No drift combo to bank")
            end
        end, { id = "club_bank", badge = "Free", desc = "Bank current combo." }),
    }
end

local function make_price_rows(): { any }
    local rows: { any } = {}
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
            desc = if entry.id == "front_grip" or entry.id == "drivetrain_swap" or entry.id == "reverse_only" then "One-time unlock price." else "T2 x2.5, T3 x5.",
            on_select = function()
                UI.keyboard({
                    title = entry.label .. " price",
                    value = tostring(base_cost_of(entry.id)),
                    max = 8,
                    numeric = true,
                    on_done = function(text: string)
                        local n = tonumber(text)
                        if n == nil then
                            set_status("Not a number")
                            popup("Driftify", "Not a number.")
                            return
                        end
                        confirm_clear()
                        PRICES[entry.id] = math.clamp(math.floor(n), 0, MAX_PRICE)
                        save_prices()
                        refresh_price_ui()
                        set_status(string.format("Price %s = %s", entry.label, money(base_cost_of(entry.id))))
                    end,
                }):open()
            end,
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

-- ---------------------------------------------------------------------------
-- Build the page after loading saved state
-- ---------------------------------------------------------------------------

load_cfg()
load_prices()
load_tiers()
load_stock()
load_club()

page = UI.page({
    title = "Driftify",
    tabs = {
        { name = "Drift", rows = make_drift_rows() },
        { name = "Handling", rows = make_handling_rows() },
        { name = "Stats", rows = make_stats_rows() },
        { name = "Club", rows = make_club_rows() },
        { name = "Prices", rows = make_price_rows() },
    },
    on_open = function()
        -- Every call is timed into DBG.prof for the OPENCOST diagnostic.
        local pf = DBG.prof
        local t = CFG.now_ms()
        confirm_clear()
        -- Refresh the cached wallet once per menu open (VISE::_ADD_CASH is a
        -- slow native); purchases then check/charge from the cache.
        t = CFG.now_ms()
        if vise.native.available() then
            wallet_balance()
        end
        pf.wallet = (CFG.now_ms() or 0.0) - (t or 0.0)
        local veh = get_current_vehicle()
        current_model_hex = if veh ~= nil then get_model_hex(veh) else nil
        t = CFG.now_ms()
        sync_ui_from_tiers()
        pf.syncui = (CFG.now_ms() or 0.0) - (t or 0.0)
        t = CFG.now_ms()
        sync_club_ui()
        pf.club = (CFG.now_ms() or 0.0) - (t or 0.0)
        t = CFG.now_ms()
        refresh_price_ui()
        pf.prices = (CFG.now_ms() or 0.0) - (t or 0.0)
        t = CFG.now_ms()
        CFG.sync_trans_ui()
        pf.trans = (CFG.now_ms() or 0.0) - (t or 0.0)
        t = CFG.now_ms()
        -- The Stats tab is the only place these rows are shown. Filling them
        -- on every menu open forced a slow handling-field read even when the
        -- player just wanted the Drift/Handling/Prices tabs. Refresh lazily
        -- when the Stats tab is actually visible (and immediately on switch).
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
        pf.stats = (CFG.now_ms() or 0.0) - (t or 0.0)
        stats_elapsed = 0.0
    end,
})

list_drift = page.tabs[1].list
list_handling = page.tabs[2].list
list_stats = page.tabs[3].list
list_club = page.tabs[4].list
list_prices = page.tabs[5].list

UI.register("Driftify", page, { desc = "Per-vehicle tiered drift and performance upgrades, Drift Club and in-game mod shop page. Uses the rebindable Menu key (F5 by default)." })
-- The menu shortcut is polled in the tick below with the configured key and
-- pad combo (Options > Menu key), instead of ui_kit's fixed F5 binding.
-- Keep the bottom button-hint row inside the game's 360 script-sprite frame
-- budget: ui_kit draws every hint letter 5 times (4 outline passes + fill) and
-- the keyboard "Backspace" label alone is 9 letters. The tab bar already shows
-- the LB / RB icons, so the hint row only needs the short "Esc" / "B" back hint.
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

-- Disables the gameplay actions in MENU_BLOCK_HASHES for both control groups
-- (0 and 2) and re-asserts the player-control lock. Called every tick while the
-- Driftify page is open. Returns true when the native calls ran.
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

-- ---------------------------------------------------------------------------
-- Direct2D HUD sync (drift meter + speedometer + startup/update notice; no ui_kit)
-- ---------------------------------------------------------------------------

-- Sends the HUD cards to driftify-core.asi only when a visible card's content
-- or visibility actually changed. Stored on the HUD table so it adds no extra
-- top-level locals (Luau's 200-register chunk limit).
--   * All hidden: one tiny "all hidden" event on the transition, then a
--     branch-only early-out (no table/string allocation per tick).
--   * Visible: runs only when HUD.dirty was set by the code that changed a
--     displayed field / flag, or when the menu opened/closed (busy flips).
--     A hidden card's strings are never sent, so drift scoring text changes
--     with the Drift meter OFF cost nothing.
HUD.sync = function()
    local busy = if type(UI.busy) == "function" then UI.busy() else false
    local drift_vis = (not busy) and HUD.drift_visible and CFG.drift_meter
    local speed_vis = (not busy) and HUD.speed_shown and CFG.speedo
    local notice_vis = (not busy) and HUD.notice_visible
    local ev = (vise :: any).events
    if type(ev) ~= "table" or type(ev.emit) ~= "function" then
        return
    end
    if not drift_vis and not speed_vis and not notice_vis then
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
        }
    else
        payload.drift = { visible = false }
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
    pcall(ev.emit, "driftify:hud", payload)
end

-- ---------------------------------------------------------------------------
-- Startup loading report + update notification
-- ---------------------------------------------------------------------------
-- HUD.boot holds the startup sequence (no extra top-level locals). The first
-- tick already did the saved-state load, core ping, price refresh and Mod Shop
-- label registration; this stages a readable progress report on the notice
-- card, holds the final "Driftify Loaded / Press F5 or LB+Right" message, and
-- only then shows an update notice if GitHub reports a newer stable release.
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
    version = "0.2.0",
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
        HUD.notice_value = "Driftify Loaded"
        HUD.notice_l1 = "Press " .. HUD.menu_hint()
        HUD.notice_l2 = "v" .. tostring(b.version)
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

-- ---------------------------------------------------------------------------
-- Main tick
-- ---------------------------------------------------------------------------

vise.on_tick(function(dt: number)
    clock += dt
    DBG.t0 = CFG.now_ms()
    DBG.td0, DBG.td1, DBG.tf0, DBG.tf1, DBG.ts0, DBG.ts1 = DBG.t0, DBG.t0, DBG.t0, DBG.t0, DBG.t0, DBG.t0
    DBG.tbk_sum, DBG.tbk_save, DBG.tbk_total = 0.0, 0.0, 0.0
    DBG.tcmb, DBG.tblk, DBG.tmn = 0.0, 0.0, 0.0
    DBG.tmn0, DBG.tcmb0, DBG.tblk0 = nil, nil, nil
    DBG.topn, DBG.p_club, DBG.p_trans, DBG.p_stats = 0.0, 0.0, 0.0, 0.0
    DBG.tcmb_hit = nil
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
        vise.log(string.format("[driftify] Loaded v0.2.0 (per-vehicle tiered upgrades v5, F5, stock-VISE core plugin RPC) shop_labels ok=%d fail=%d", lab_ok, lab_fail))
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
        -- Show the startup loading report, then "Driftify Loaded, Press F5 or LB+Right",
        -- and only after that an update notice when GitHub has a newer release.
        HUD.start_boot(core_ok, core_ver, lab_ok, lab_fail, ms_parts, ms_ready)
    end

    DBG.tui0 = CFG.now_ms()
    UI.tick(dt)
    DBG.tui1 = CFG.now_ms()

    -- Rebindable menu shortcut (keyboard key or controller combo): toggles the
    -- Driftify page. Uses its own combo id so changing the binding takes
    -- effect immediately without reloading the script.
    if UI.input ~= nil and UI.input.combo ~= nil then
        local pb = CFG.menu_pads[CFG.menu_pad] or CFG.menu_pads[1]
        DBG.tcmb0 = CFG.now_ms()
        DBG.tcmb_hit = UI.input.combo("driftify_open", CFG.menu_key, pb.pad)
        DBG.tcmb = (CFG.now_ms() or 0.0) - (DBG.tcmb0 or 0.0)
        if DBG.tcmb_hit then
            DBG.topn0 = CFG.now_ms()
            UI.toggle_open(page)
            DBG.topn = (CFG.now_ms() or 0.0) - (DBG.topn0 or 0.0)
        end
    end

    local veh = get_current_vehicle()
    local is_open = UI.is_open(page)
    if CFG.menu_logged_open ~= is_open then
        CFG.menu_logged_open = is_open
        vise.log(if is_open then "[driftify] MENU open" else "[driftify] MENU closed")
    end

    -- While the Driftify menu is open, switch the player's gameplay controls off
    -- and block the firing / vehicle actions EVERY tick, AFTER ui_kit ticked:
    -- ui_kit's own block() calls DISABLE_CONTROL_ACTION(..., false) on its list
    -- (including INPUT_ATTACK) and would otherwise re-enable firing for the rest
    -- of the frame. Restore control as soon as the page closes.
    if is_open then
        DBG.tblk0 = CFG.now_ms()
        block_game_controls()
        DBG.tblk = (CFG.now_ms() or 0.0) - (DBG.tblk0 or 0.0)
        game_control_off = true
    elseif game_control_off then
        pcall(vise.native.call, "PLAYER::SET_PLAYER_CONTROL", "i32,i32,i32->", 0, 1, 0)
        game_control_off = false
    end

    if is_open then
        DBG.tmn0 = CFG.now_ms()
        club_elapsed += dt
        if club_elapsed >= 0.5 then
            club_elapsed = 0.0
            DBG.tclub0 = CFG.now_ms()
            sync_club_ui()
            DBG.p_club = (CFG.now_ms() or 0.0) - (DBG.tclub0 or 0.0)
            DBG.ttrans0 = CFG.now_ms()
            CFG.sync_trans_ui()
            DBG.p_trans = (CFG.now_ms() or 0.0) - (DBG.ttrans0 or 0.0)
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
        DBG.tmn = (CFG.now_ms() or 0.0) - (DBG.tmn0 or 0.0)
    else
        wallet_elapsed = 0.0
        club_elapsed = 0.0
        DBG.tmn0 = nil
    end

    if veh ~= nil then
        local vk = veh_key(veh)
        if is_open then
            -- Stats are visible only on the Stats tab: skip the handling-field
            -- refresh everywhere else (and refresh at once when switching to
            -- Stats or when the current car changes). While the menu is open
            -- the player controls are locked, so the values do not change on
            -- their own; a slow 5 s safety refresh covers external scripts.
            local stats_visible = page.tab == nil or page.tab == 3
            if stats_visible then
                stats_elapsed += dt
                if stats_seen_key ~= vk or stats_elapsed >= 5.0 then
                    stats_elapsed = 0.0
                    stats_seen_key = vk
                    DBG.tmn0 = CFG.now_ms()
                    refresh_stats(veh)
                    DBG.p_stats = (CFG.now_ms() or 0.0) - (DBG.tmn0 or 0.0)
                    DBG.tmn = DBG.tmn + DBG.p_stats
                end
            else
                stats_elapsed = 0.0
                stats_seen_key = nil
            end
        end

        if vk ~= CUR_VKEY then
            -- Left the previous car (restore its stock values) and got into this one.
            local entry_t0 = CFG.now_ms()
            local apply_t0: number? = nil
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
                local fg_val = if CFG.front_grip_unlocked then front_grip_of(mkey) else GRIP_SETS.front_min
                local dl_val = if CFG.drivetrain_unlocked then CFG.drive_layouts[mkey] else nil
                apply_t0 = CFG.now_ms()
                local cached_apply = false
                local expected: any = nil
                -- Fast path: this exact vehicle instance already has the very
                -- same profile applied. Re-entering it does not need another
                -- full read/write/readback sweep of every handling field.
                if DRIVE.applied_vk[mkey] == vk and APPLIED_TIERS[mkey] ~= nil
                    and same_tiers(APPLIED_TIERS[mkey], eff)
                    and DRIVE.applied_front[mkey] == CFG.front_grips[mkey]
                    and DRIVE.applied_layout[mkey] == CFG.drive_layouts[mkey]
                    and (has_tiers(eff) or fg_val > GRIP_SETS.front_min + 1e-6 or dl_val ~= nil) then
                    expected = profile_from_tiers(mkey, mh, eff)
                    local live_power = get_handling(veh, "fCheatPowerIncrease")
                    if live_power ~= nil and close_enough(live_power, expected.power) then
                        cached_apply = expected.drift_item ~= true or get_slot_item(veh, RACE_PREP_SLOT) == DRIFT_ITEM
                    end
                end
                if cached_apply then
                    -- Keep the final-drive watcher armed (the game can re-derive
                    -- that ratio at gearbox re-init), but skip the profile sweep.
                    local fd_mult = final_drive_mult_of(eff)
                    local ts_factor = top_speed_factor_of(eff)
                    FD.mult[vk] = fd_mult
                    FD.target[vk] = if fd_mult > 1.0 or ts_factor > 1.0 + 1e-6 then expected.final_drive else nil
                    FD.base[vk] = expected.final_drive
                    CFG.fd_arm(veh, FD.target[vk])
                    if has_tiers(eff) then
                        set_status(string.format("%s %d/%d cached", vehicle_display_name(mh), total_tiers(eff), #UPGRADES * MAX_TIER))
                    else
                        set_status("Front Grip cached")
                    end
                    vise.log(string.format("[driftify] SKIP_APPLY model=%s (same instance, same profile)", tostring(mh)))
                elseif has_tiers(eff) and (shop_any or CFG.auto_apply) then
                    local okn, total, mism = apply_for_current(veh, mh, vk, if shop_any then "SHOP_APPLY" else "AUTO_APPLY")
                    if #mism == 0 then
                        set_status(string.format("%s %d/%d applied %d/%d", vehicle_display_name(mh), total_tiers(eff), #UPGRADES * MAX_TIER, okn, total))
                    else
                        set_status(string.format("%s %d/%d, %d failed", vehicle_display_name(mh), okn, total, #mism))
                    end
                elseif fg_val > GRIP_SETS.front_min + 1e-6 or dl_val ~= nil then
                    -- No auto-applied tiers, but this specific car has its own
                    -- Front Grip value / Drivetrain layout: apply only those
                    -- (tiers stay untouched).
                    local okn, total, mism = apply_for_current(veh, mh, vk, "DRIFT_OPTIONS", {})
                    if #mism == 0 then
                        local what = if dl_val ~= nil then ("Drivetrain " .. tostring(DRIVE.layout))
                            else string.format("Front Grip %.2f", fg_val)
                        set_status(string.format("%s %s", vehicle_display_name(mh), what))
                    else
                        set_status(string.format("%s options: %d failed", vehicle_display_name(mh), #mism))
                    end
                else
                    set_status(string.format("%s %d/%d tiers", vehicle_display_name(mh), total_tiers(eff), #UPGRADES * MAX_TIER))
                end
            end
            local attach_t0 = CFG.now_ms()
            -- Pick up Kerosene's drivetrain state before attaching the controller
            -- so an active Kerosene drivetrain never gets taken over on entry.
            DRIVE.kero_refresh()
            if mh ~= nil then
                DRIVE.attach(veh, vk, CFG.cur_mkey or menu_key(veh, mh))
            end
            -- Let the car-entry tick finish first; the speedometer updates a few
            -- frames later instead of piling native reads onto the entry spike.
            HUD.speed_next = clock + 0.1
            if entry_t0 ~= nil then
                local t1 = CFG.now_ms()
                if t1 ~= nil and t1 - entry_t0 >= 15.0 then
                    local a_ms = if apply_t0 ~= nil then t1 - apply_t0 else 0.0
                    local at_ms = if attach_t0 ~= nil then t1 - attach_t0 else 0.0
                    vise.log(string.format("[driftify] ENTRY ms total=%.0f apply=%.0f attach=%.1f model=%s",
                        t1 - entry_t0, a_ms, at_ms, tostring(mh)))
                end
            end
            shop_elapsed = 0.0
            if is_open then
                sync_ui_from_tiers()
                CFG.sync_front_grip_ui()
                CFG.sync_drivetrain_ui()
                CFG.sync_trans_ui()
                if mh ~= nil and (page.tab == nil or page.tab == 3) then
                    refresh_stats(veh)
                    stats_seen_key = vk
                else
                    stats_seen_key = nil
                end
            end
        else
            -- Mod-shop BUY fallback: the stock shop button is greyed for cloned
            -- Driftify rows, but selecting a row still previews it by applying
            -- our catalog item to its Driftify slot. Pressing BUY (Enter) while
            -- such a preview is installed completes the purchase ourselves.
            -- Poll BUY (Enter / pad A) every tick so a short tap is never missed.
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
                                -- Persist into the per-car F5 tiers as well so the
                                -- purchase survives even if the shop reverts its
                                -- temporary preview on exit.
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
            -- In-game mod shop watcher: staggered slot scan, one native slot
            -- read per 0.08 s, then evaluate the finished 6-slot snapshot.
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
                            -- On the poll that first sees the wallet drop, defer the
                            -- commit to the next full scan: the staggered scanner
                            -- may still hold some slots from before the purchase.
                            local bought = clock <= SHOP_WALLET_DROP_UNTIL and not just_dropped
                            if not bought and w < 0 then
                                -- No wallet reading available: only commit a shop
                                -- state that survived several polls (a preview is
                                -- reverted when the selection moves).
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
                DBG.td0 = CFG.now_ms()
                DRIVE.update(veh, vk, CFG.cur_mkey)
                DBG.td1 = CFG.now_ms()
            end
        end

        -- Final-drive invariant watcher (Take-Off + Top Speed): the stored
        -- gearbox ratio must stay (stock x Take-Off) / (game max-speed factor).
        -- The plugin now enforces this itself inside the cheap 'gear' RPC path
        -- (armed via CFG.fd_arm), so there is no per-tick memory RPC here.

        -- Drift Club: sample the car at 20 Hz. There is no real speed limit:
        -- slow slides count. Points come from the distance slid x multiplier,
        -- and the multiplier grows +0.5x every 15 m of one continuous slide.
        -- Speed comes from the velocity vector itself (GET_ENTITY_SPEED is not
        -- needed), and the forward-vector call is only made once moving.
        RUN.sample += dt
        if RUN.sample >= DRIFT_SAMPLE_DT then
            DBG.ts0 = CFG.now_ms()
            local step = RUN.sample
            RUN.sample = 0.0
            local drifting = false
            local in_slip = false
            local ok_v, vx, vy = pcall(vise.native.call, "ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", veh, -1)
            if ok_v and type(vx) == "number" and type(vy) == "number" then
                local hspd = math.sqrt(vx * vx + vy * vy)
                if hspd >= DRIFT_MIN_SPEED then
                    local ok_f, fx, fy = pcall(vise.native.call, "ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", veh)
                    if ok_f and type(fx) == "number" and type(fy) == "number" then
                        local flen = math.sqrt(fx * fx + fy * fy)
                        if flen > 0.01 then
                        local dot = fx * vx + fy * vy
                        local cosang = dot / (flen * hspd)
                        if cosang > 1.0 then
                            cosang = 1.0
                        elseif cosang < -1.0 then
                            cosang = -1.0
                        end
                        local slip = math.acos(cosang) * 57.2957795
                        if slip >= DRIFT_MIN_SLIP and slip <= DRIFT_MAX_SLIP then
                            in_slip = true
                            RUN.cur_slip = slip
                            RUN.slip_hold += step
                            -- A drift only starts after the angle has held at
                            -- 20+ degrees for DRIFT_ENTER_HOLD (wheelspin / kerb
                            -- twitches are shorter). Once a combo exists, only
                            -- samples at 20+ degrees keep it growing.
                            if RUN.slip_hold >= DRIFT_ENTER_HOLD or RUN.combo_dist > 0.0 then
                                drifting = true
                                local d = hspd * step
                                local am = RUN.angle_mult_of(slip)
                                RUN.angle_mult = am
                                RUN.combo_dist += d
                                RUN.combo_time += step
                                RUN.combo_mult = drift_mult_of(RUN.combo_dist)
                                RUN.combo += d * DRIFT_PTS_PER_M * RUN.combo_mult * am
                                RUN.angle_sum += slip * d
                                RUN.angle_dist += d
                                if slip > RUN.peak_slip then
                                    RUN.peak_slip = slip
                                end
                            end
                        end
                    end
                end
                end
            end
            if not in_slip then
                RUN.slip_hold = 0.0
            end
            RUN.drifting = drifting
            if drifting then
                RUN.combo_hold = 0.0
            elseif RUN.combo > 0.0 then
                RUN.combo_hold += step
                if RUN.combo_hold >= DRIFT_BANK_HOLD then
                    bank_combo()
                end
            end
            DBG.ts1 = CFG.now_ms()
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
        end
    end

    -- Speedometer HUD: update at 5 Hz (native calls are expensive), reuse the
    -- drivetrain controller cache when active, skip while the F5 menu is open
    -- (the D2D card hides then). Hidden on foot.
    if veh == nil then
        if HUD.speed_shown then
            HUD.speed_shown = false
            HUD.dirty = true
        end
    elseif not is_open and clock >= HUD.speed_next then
        HUD.speed_next = clock + 0.2
        DRIVE.update_speed(veh)
    end

    -- Drift HUD: live combo while sliding, then the banked / rank-up summary.
    -- Drawn as a Direct2D card by driftify-core.asi; no game HUD message or
    -- toast is posted, so player input is never blocked.
    if veh ~= nil and RUN.drifting and RUN.combo_dist >= DRIFT_MIN_BANK_M then
        -- Refresh the live card at 10 Hz and only when its text changed:
        -- rebuilding strings every frame caused GC churn.
        if clock >= HUD.drift_next then
            HUD.drift_next = clock + 0.1
            local m = RUN.combo_mult
            local mult_line
            if m >= DRIFT_MULT_MAX then
                mult_line = string.format("Max dist multiplier x%.1f", DRIFT_MULT_MAX)
            else
                local next_at = (math.floor(RUN.combo_dist / DRIFT_MULT_STEP) + 1) * DRIFT_MULT_STEP
                mult_line = string.format("Next dist x%.1f at %.0f m",
                    math.min(m + DRIFT_MULT_INC, DRIFT_MULT_MAX), next_at)
            end
            local value = string.format("+%d PTS", math.floor(RUN.combo))
            local l1 = string.format("Slip %.0f deg  |  Angle x%.2f", RUN.cur_slip, RUN.angle_mult)
            local l2 = string.format("%.0f m slid  |  %.1f s  |  Dist x%.1f", RUN.combo_dist, RUN.combo_time, m)
            if HUD.drift_visible ~= true or HUD.drift_title ~= "DRIFT COMBO" or HUD.drift_value ~= value
                or HUD.drift_l1 ~= l1 or HUD.drift_l2 ~= l2 or HUD.drift_l3 ~= mult_line then
                HUD.drift_visible = true
                HUD.drift_title, HUD.drift_value = "DRIFT COMBO", value
                HUD.drift_l1, HUD.drift_l2, HUD.drift_l3 = l1, l2, mult_line
                HUD.dirty = true
            end
        end
    elseif veh ~= nil and clock < HUD.banner_until then
        local bl = HUD.banner_lines
        if HUD.drift_visible ~= true or HUD.drift_title ~= HUD.banner_title or HUD.drift_value ~= HUD.banner_value
            or HUD.drift_l1 ~= (bl[1] or "") or HUD.drift_l2 ~= (bl[2] or "") or HUD.drift_l3 ~= (bl[3] or "") then
            HUD.drift_visible = true
            HUD.drift_title, HUD.drift_value = HUD.banner_title, HUD.banner_value
            HUD.drift_l1, HUD.drift_l2, HUD.drift_l3 = bl[1] or "", bl[2] or "", bl[3] or ""
            HUD.dirty = true
        end
    elseif HUD.drift_visible then
        HUD.drift_visible = false
        HUD.dirty = true
    end

    -- Debug: scan (1 native call per tick) -----------------------------------
    if DBG.pending_scan_dump then
        DBG.pending_scan_dump = false
        DBG.scan_dump_wanted = true
        DBG.pending_scan = true
    end
    if DBG.pending_scan then
        DBG.pending_scan = false
        if veh == nil then
            set_status("Not in a vehicle")
        else
            DBG.scan_veh = veh
            DBG.scan_off = 0
            DBG.scan_n = 0
            DBG.scan_rows = {}
            local mh = get_model_hex(veh)
            DBG.scan_label = mh or veh_key(veh)
            table.insert(DBG.scan_rows, string.format("# handling scan model=%s name=%s", DBG.scan_label or "?", vehicle_display_name(mh)))
            set_status("Scanning...")
        end
    end
    if #DBG.scan_rows > 0 then
        if DBG.scan_off <= 0x210 then
            local v = get_handling_raw(DBG.scan_veh, DBG.scan_off)
            if v ~= nil then
                table.insert(DBG.scan_rows, string.format("0x%03X=%.6g", DBG.scan_off, v))
                DBG.scan_n += 1
            end
            DBG.scan_off += 4
        else
            local dump = table.concat(DBG.scan_rows, " | ")
            if DBG.scan_dump_wanted then
                DBG.scan_dump_wanted = false
                if DBG.scan_label ~= nil then
                    CFG.scans[DBG.scan_label] = dump
                end
                save_cfg()
                popup("Scan stored", string.format("%s: %d offsets", DBG.scan_label or "?", DBG.scan_n))
            end
            vise.log(string.format("[driftify] SCAN model=%s readable=%d | %s", DBG.scan_label or "?", DBG.scan_n, dump))
            set_status(string.format("Scan done (%d offsets)", DBG.scan_n))
            DBG.scan_rows = {}
            DBG.scan_veh = nil
        end
    end
    if DBG.pending_diff then
        DBG.pending_diff = false
        local keys: { string } = {}
        for k in pairs(CFG.scans) do
            table.insert(keys, k)
        end
        table.sort(keys)
        if #keys < 2 then
            set_status("Need two stored scans")
        else
            DBG.diff_rows = {}
            local function parse_dump(d: string): { [string]: string }
                local out: { [string]: string } = {}
                for off, val in string.gmatch(d, "(0x%x+)=([%-%d%.eE]+)") do
                    out[off] = val
                end
                return out
            end
            local ta = parse_dump(CFG.scans[keys[1]])
            local tb = parse_dump(CFG.scans[keys[2]])
            for off, va in pairs(ta) do
                local vb = tb[off]
                if vb ~= nil and vb ~= va then
                    table.insert(DBG.diff_rows, string.format("DIFF %s  %s=%s  %s=%s", off, keys[1], va, keys[2], vb))
                end
            end
            table.sort(DBG.diff_rows)
            DBG.diff_i = 1
            set_status(string.format("Diff: %d offsets", #DBG.diff_rows))
        end
    end
    if DBG.diff_i > 0 and DBG.diff_i <= #DBG.diff_rows then
        vise.log("[driftify] " .. DBG.diff_rows[DBG.diff_i])
        DBG.diff_i += 1
        if DBG.diff_i > #DBG.diff_rows then
            DBG.diff_i = 0
        end
    end
    if DBG.pending_biasprobe then
        DBG.pending_biasprobe = false
        if veh ~= nil then
            local parts: { string } = {}
            for _, o in ipairs({ 0x064, 0x084, 0x0B4, 0x0CC, 0x108, 0x10C, 0x118, 0x14C }) do
                table.insert(parts, string.format("0x%03X=%s", o, fmt_opt(get_handling_raw(veh, o), "%.4f")))
            end
            vise.log(string.format("[driftify] BIASPROBE model=%s %s", tostring(get_model_hex(veh)), table.concat(parts, " ")))
            set_status("Bias probe logged")
        end
    end
    if DBG.pending_biastest then
        DBG.pending_biastest = false
        if veh ~= nil then
            local before = get_handling_raw(veh, 0x084)
            local applied = set_handling(veh, "fDriveBiasFront", 0.5)
            local after = get_handling_raw(veh, 0x084)
            vise.log(string.format("[driftify] BIASTEST off=0x084 before=%s write=0.5 ok=%s applied=%s after=%s",
                fmt_opt(before, "%.4f"), tostring(applied), tostring(applied), fmt_opt(after, "%.4f")))
            set_status(string.format("Bias 0.5: %s -> %s", fmt_opt(before, "%.2f"), fmt_opt(after, "%.2f")))
        end
    end
    if DBG.pending_probe then
        DBG.pending_probe = false
        if veh ~= nil then
            local mh = get_model_hex(veh)
            local ok_kit, kit = pcall(vise.native.call, "VISE::_GET_VEHICLE_MOD_KIT_HASH", "h->u32", veh)
            local ok_slot, slot_item = pcall(vise.native.call, "VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE", "h,u32->u32", veh, RACE_PREP_SLOT)
            local parts: { string } = {}
            for _, f in ipairs(APPLIED_FIELDS) do
                table.insert(parts, string.format("%s=%s", f, fmt_opt(get_handling(veh, f), "%.4f")))
            end
            vise.log(string.format("[driftify] PROBE model=%s name=%s kit=%s slot=0x%08X | %s",
                mh or "?", vehicle_display_name(mh),
                if ok_kit and type(kit) == "number" then string.format("0x%08X", kit) else "ERR",
                if ok_slot and type(slot_item) == "number" then slot_item else 0,
                table.concat(parts, " ")))
            set_status("Probe logged")
        else
            set_status("Not in a vehicle")
        end
    end
    if DBG.pending_remove then
        DBG.pending_remove = false
        if veh ~= nil then
            local ok = pcall(vise.native.call, "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", veh, DRIFT_ITEM)
            vise.log(string.format("[driftify] REMOVE 0x%08X ok=%s", DRIFT_ITEM, tostring(ok)))
            set_status(if ok then "Drift Setup removed" else "Remove failed")
        end
    end

    -- Advance the startup loading report / notice hold (top-centre notice card)
    -- and push the Direct2D HUD (drift meter, speedometer, notice) to the plugin;
    -- a no-op unless a card's text or visibility changed this tick.
    HUD.tick_boot(dt, is_open)
    DBG.th0 = CFG.now_ms()
    HUD.sync()
    DBG.th1 = CFG.now_ms()

    -- Slow-tick diagnostic: when one tick takes >= 20 ms, log which section
    -- ate the time (at most once per 2 s) so the remaining hitch source is
    -- visible in vise.log instead of guessing.
    if DBG.t0 ~= nil and DBG.th1 ~= nil and clock >= (DBG.slow_next or 0.0) then
        local total = DBG.th1 - DBG.t0
        if total >= 20.0 then
            DBG.slow_next = clock + 2.0
            local dd = (DBG.td1 or 0.0) - (DBG.td0 or 0.0)
            local ds = (DBG.ts1 or 0.0) - (DBG.ts0 or 0.0)
            local dh = (DBG.th1 or 0.0) - (DBG.th0 or 0.0)
            -- Expanded breakdown: sample includes its bank; ui = UI.tick
            -- (poll = d2d_poll + update, sync = d2d_sync model build + emit),
            -- combo = menu key read, block = block_game_controls, menusync =
            -- menu-open periodic club / wallet / stats refresh, other = the
            -- remainder (vehicle lookup, shop watcher, drift HUD text, etc.).
            vise.log(string.format(
                "[driftify] SLOW tick=%.1fms drive=%.1f sample=%.1f(bank=%.1f save=%.1f) hud=%.1f ui=%.1f(poll=%.1f sync=%.1f) combo=%.1f open=%.1f block=%.1f menusync=%.1f other=%.1f menu=%s",
                total, dd, ds, DBG.tbk_sum or 0.0, DBG.tbk_save or 0.0, dh,
                (DBG.tui1 or 0.0) - (DBG.tui0 or 0.0), UI._ms_poll or 0.0, UI._ms_sync or 0.0,
                DBG.tcmb, DBG.topn or 0.0, DBG.tblk, DBG.tmn,
                total - dd - ds - dh - ((DBG.tui1 or 0.0) - (DBG.tui0 or 0.0)) - DBG.tcmb - (DBG.topn or 0.0) - DBG.tblk - DBG.tmn,
                if is_open then "open" else "closed"))
        end
    end

    -- Menu diagnostics (not rate-limited: each slow occurrence logs once):
    -- OPENCOST splits the menu key press -> UI.toggle_open -> UI.focus path
    -- (settle = input latch poll, onopen = page.on_open, emit = model build +
    -- serialization + plugin parse); the page.on_open parts and the
    -- refresh_stats calls are named individually. MENUSYNCCOST splits the
    -- while-open periodic refresh (p_club / p_trans every 0.5 s, p_stats every
    -- 1.5 s).
    if DBG.tcmb_hit == true and (DBG.topn or 0.0) >= 15.0 then
        local pf = DBG.prof
        vise.log(string.format(
            "[driftify] OPENCOST total=%.1fms combo=%.1f focus=%.1f(settle=%.1f onopen=%.1f emit=%.1f) | wallet=%.1f syncui=%.1f club=%.1f prices=%.1f trans=%.1f stats=%.1f | stats: model=%.1f cls=%.1f eng=%.1f body=%.1f emax=%.1f kit=%.1f slot=%.1f many=%.1f",
            (DBG.tcmb or 0.0) + (DBG.topn or 0.0), DBG.tcmb or 0.0, DBG.topn or 0.0,
            UI._ms_settle or 0.0, UI._ms_onopen or 0.0, UI._ms_emit or 0.0,
            pf.wallet, pf.syncui, pf.club, pf.prices, pf.trans, pf.stats,
            pf.rs_model or 0.0, pf.rs_class or 0.0, pf.rs_eng or 0.0, pf.rs_body or 0.0,
            pf.rs_emax or 0.0, pf.rs_kit or 0.0, pf.rs_slot or 0.0, pf.rs_many or 0.0))
    end
    if (DBG.tmn or 0.0) >= 15.0 then
        local pf = DBG.prof
        vise.log(string.format(
            "[driftify] MENUSYNCCOST total=%.1fms p_club=%.1f p_trans=%.1f p_stats=%.1f | stats: model=%.1f cls=%.1f eng=%.1f body=%.1f emax=%.1f kit=%.1f slot=%.1f many=%.1f",
            DBG.tmn, DBG.p_club, DBG.p_trans, DBG.p_stats,
            pf.rs_model or 0.0, pf.rs_class or 0.0, pf.rs_eng or 0.0, pf.rs_body or 0.0,
            pf.rs_emax or 0.0, pf.rs_kit or 0.0, pf.rs_slot or 0.0, pf.rs_many or 0.0))
    end

    -- Whole-frame gap probe (at most once per 2 s): dt is the game frame time
    -- handed to the tick. If dt is large while the Lua section time is small,
    -- the stall is outside the script (game side / frame generation / OS).
    if dt >= 0.05 and clock >= (DBG.gap_next or 0.0) then
        DBG.gap_next = clock + 2.0
        vise.log(string.format("[driftify] GAP dt=%.0fms lua=%.1fms driving=%s drifting=%s menu=%s",
            dt * 1000.0,
            if DBG.t0 ~= nil and DBG.th1 ~= nil then DBG.th1 - DBG.t0 else 0.0,
            tostring(CUR_VKEY ~= nil), tostring(RUN.drifting),
            if is_open then "open" else "closed"))
    end
end)
