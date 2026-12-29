-- Minimal mock of VISE ui_kit for offline logic tests of driftify.luau
local UI = {}
UI.__pages = {}
UI.__opened = {}

local function make_list(rows)
    local list = { rows = rows }
    function list:get(id)
        for _, r in ipairs(self.rows) do
            if r.id == id then
                return r
            end
        end
        return nil
    end
    return list
end

function UI.page(o)
    local page = { title = o.title, tabs = {}, on_open = o.on_open, is_open = false }
    for _, t in ipairs(o.tabs) do
        table.insert(page.tabs, { name = t.name, rows = t.rows, list = make_list(t.rows) })
    end
    table.insert(UI.__pages, page)
    return page
end

function UI.action(label, fn, opts)
    local r = opts or {}
    r.kind, r.label, r.on_select = "action", label, fn
    return r
end

function UI.info(label, text, opts)
    local r = opts or {}
    r.kind, r.label, r.text = "info", label, text
    return r
end

function UI.toggle(label, value, on_change, opts)
    local r = opts or {}
    r.kind, r.label, r.value, r.on_change = "toggle", label, value == true, on_change
    return r
end

function UI.slider(label, o, on_change)
    local r = o or {}
    r.kind, r.label, r.on_change = "slider", label, on_change or r.on_change
    return r
end

function UI.choice(label, options, index, on_change, opts)
    local r = opts or {}
    r.kind, r.label, r.options, r.index, r.on_change = "choice", label, options, index or 1, on_change
    return r
end

function UI.header(label)
    return { kind = "header", label = label }
end

-- Like the real ui_kit Pause menu: row specs are copied into live rows, so
-- mutating the original spec tables after UI.menu() does NOT change the menu.
function UI.menu(title, rows, opts)
    local m = opts or {}
    m.title, m.rows, m.selected = title, {}, 1
    for _, spec in ipairs(rows or {}) do
        local r = {}
        for k, v in pairs(spec) do r[k] = v end
        table.insert(m.rows, r)
    end
    function m:get(id)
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
    function m:select(id)
        if type(id) ~= "number" then
            for i, r in ipairs(self.rows) do
                if r.id == id then
                    id = i
                end
            end
        end
        if type(id) == "number" then
            self.selected = id
        end
    end
    return m
end

function UI.submenu(label, menu, opts)
    local r = opts or {}
    r.kind, r.label, r.menu = "submenu", label, menu
    return r
end

function UI.register(name, target, opts)
    UI.__registered = { name = name, target = target, opts = opts }
end

function UI.open_with(target, opts)
    UI.__opened[target] = true
end

function UI.is_open(target)
    return UI.__opened[target] == true
end

function UI.tick(dt)
    UI.__ticks = (UI.__ticks or 0) + 1
    if UI.__after_tick ~= nil then UI.__after_tick() end
end

function UI.keyboard(o)
    return { open = function() end }
end

-- HUD info panel (drawn with sprites in the real ui_kit; never takes input).
function UI.panel(opts)
    local p = { visible = false, lines = {} }
    for k, v in pairs(opts or {}) do p[k] = v end
    p.lines = p.lines or {}
    function p.set(self, o)
        for k, v in pairs(o) do self[k] = v end
        self.lines = self.lines or {}
    end
    function p.show(self) self.visible = true end
    function p.hide(self) self.visible = false end
    UI.__panels = UI.__panels or {}
    table.insert(UI.__panels, p)
    if UI.__panel == nil then UI.__panel = p end
    return p
end

-- deliberately NO UI.confirm / UI.alert: the script must not use modal alerts

return UI
