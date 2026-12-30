-- Offline unit test for the Direct2D side-menu layer (Lua half).
-- Built by build_ui_test.js: stub VISE/Kit head + the D2D UI block extracted
-- from driftify.luau + the test tail below.
local failures = 0
local function check(cond, msg)
    if cond then
        print("  ok   " .. msg)
    else
        failures += 1
        print("  FAIL " .. msg)
    end
end

local emitted = {}
local keys_down = {}
local keys_just = {}
local pads_down = {}
local pad_axes = { LX = 0, LY = 0 }
local logs = {}

vise = {}
vise.log = function(s) table.insert(logs, s) end
vise.events = {
    emit = function(name, payload)
        if name == "driftify:ui" then
            table.insert(emitted, payload)
        end
        return true
    end,
}
vise.input = {
    is_down = function(k) return keys_down[k] == true end,
    just_pressed = function(k) return keys_just[k] == true end,
    pad_is_down = function(b) return pads_down[b] == true end,
    pad_axis = function(a) return pad_axes[a] or 0 end,
    bind = function() end,
    combo = function() return false end,
}
vise.native = {
    available = function() return false end,
    call = function() return nil end,
}

local Kit = {
    tick = function() end,
    panel = function(o) return o end,
    input = { bind = function() end, combo = function() return false end },
}
-- @@HEAD_END@@

-- @@TAIL_START@@
local function last_model()
    return emitted[#emitted]
end

local function tick(n)
    for _ = 1, (n or 1) do
        UI.tick(0.016)
        table.clear(keys_just)
    end
end

local function tap(k)
    keys_down[k] = true
    keys_just[k] = true
    tick(1)
    keys_down[k] = nil
    tick(1)
end

local function pad_tap(b)
    pads_down[b] = true
    tick(1)
    pads_down[b] = nil
    tick(1)
end

local opened = 0
local changed = {}
local actions = {}
local function make_page()
    local toggle_row = UI.toggle("My toggle", false, function(on) table.insert(changed, "toggle:" .. tostring(on)) end, { id = "tg", desc = "Toggle desc" })
    local slider_row = UI.slider("My slider", { id = "sl", min = 0, max = 10, step = 2, value = 4, format = "%d", desc = "Slider desc" }, function(v) table.insert(changed, "slider:" .. tostring(v)) end)
    local choice_row = UI.choice("My choice", { "Low", "Mid", "High" }, 1, function(opt, idx) table.insert(changed, "choice:" .. tostring(opt) .. ":" .. tostring(idx)) end, { id = "ch" })
    local sub_toggle = UI.toggle("Sub toggle", true, function(on) table.insert(changed, "sub:" .. tostring(on)) end, { id = "st" })
    local sub = UI.menu("Sub Menu", {
        _ = nil,
        sub_toggle,
        UI.action("Sub action", function() table.insert(actions, "sub_action") end, { id = "sa", badge = "$500", desc = "Sub action desc" }),
    })
    local page = UI.page({
        title = "Driftify",
        tabs = {
            {
                name = "One",
                rows = {
                    UI.info("Info", "info text", { id = "inf", desc = "Info desc" }),
                    UI.header("SECTION"),
                    UI.action("Do thing", function() table.insert(actions, "thing") end, { id = "act", badge = "$100", desc = "Action desc" }),
                    toggle_row,
                    slider_row,
                    choice_row,
                    UI.submenu("Open sub", sub, { id = "subrow", desc = "Open the sub menu." }),
                    UI.action("Hidden row", function() end, { id = "hid", hidden = true }),
                },
            },
            {
                name = "Two",
                rows = {
                    UI.action("Second tab action", function() end, { id = "two" }),
                },
            },
        },
        on_open = function() opened += 1 end,
    })
    return page, sub
end

-- 1. open: model sent, selection skips info/header/hidden to first selectable
local page, sub = make_page()
tick(1)
check(last_model() ~= nil and last_model().open == false, "closed model sent on first tick")
tap("UP")
check(last_model().open == false, "no input handling while closed")
UI.toggle_open(page)
tick(1)
local m = last_model()
check(m ~= nil and m.open == true and m.kind == "page", "page open sends page model")
check(m.title == "Driftify", "model title")
check(#m.tabs == 2 and m.tabs[1] == "One" and m.tabs[2] == "Two", "model tabs")
check(m.tab == 0, "tab index 0")
check(opened == 1, "on_open called")
local visible = {}
for _, r in ipairs(m.rows) do table.insert(visible, r.l) end
check(#visible == 7 and visible[1] == "Info" and visible[2] == "SECTION", "hidden row omitted from model: " .. #visible)
check(m.rows[3].sel == true and m.rows[3].l == "Do thing", "selection skips info/header to first action")
check(m.detail == "Action desc", "detail shows selected row desc: " .. tostring(m.detail))
check(UI.is_open(page) == true, "is_open true")

-- 2. navigation
tap("DOWN")
m = last_model()
check(m.rows[4].sel == true and m.rows[4].l == "My toggle", "down moves to toggle")
check(m.rows[4].v == "OFF" and m.rows[4].on == false, "toggle shows OFF")
check(m.detail == "Toggle desc", "toggle desc detail")
tap("RIGHT")
m = last_model()
check(m.rows[4].v == "ON" and m.rows[4].on == true, "right flips toggle ON")
check(changed[#changed] == "toggle:true", "toggle on_change called")
tap("RETURN")
m = last_model()
check(m.rows[4].v == "OFF", "accept flips toggle back OFF")
tap("DOWN")
m = last_model()
check(m.rows[5].l == "My slider" and m.rows[5].v == "4" and math.abs(m.rows[5].f - 0.4) < 1e-6, "slider value + fraction")
tap("RIGHT")
m = last_model()
check(m.rows[5].v == "6" and math.abs(m.rows[5].f - 0.6) < 1e-6, "slider right +step")
check(changed[#changed] == "slider:6", "slider on_change called")
tap("LEFT")
check(last_model().rows[5].v == "4", "slider left -step")
tap("DOWN")
m = last_model()
check(m.rows[6].l == "My choice" and m.rows[6].v == "Low", "choice shows option 1")
tap("RIGHT")
m = last_model()
check(m.rows[6].v == "Mid", "choice right advances")
check(changed[#changed] == "choice:Mid:2", "choice on_change called")
tap("LEFT")
check(last_model().rows[6].v == "Low", "choice left wraps back to Low")
tap("UP")
check(last_model().rows[5].l == "My slider", "up moves back")

-- 3. action row
tap("UP") -- toggle
tap("UP") -- action
m = last_model()
check(m.rows[3].sel == true and m.rows[3].l == "Do thing" and m.rows[3].v == "$100", "action row badge")
tap("RETURN")
check(actions[#actions] == "thing", "action on_select called")

-- 4. submenu open / back
tap("DOWN"); tap("DOWN"); tap("DOWN"); tap("DOWN") -- toggle, slider, choice, submenu
m = last_model()
check(m.rows[7].l == "Open sub" and m.rows[7].sel == true, "submenu row selected")
check(m.rows[7].v == "", "submenu without badge sends empty value (plugin draws chevron)")
tap("RIGHT")
m = last_model()
check(m.kind == "menu" and m.title == "Sub Menu", "submenu opens on right: " .. tostring(m.title))
check(m.pad == false, "keyboard hints flag")
check(m.rows[1].l == "Sub toggle" and m.rows[1].sel == true and m.rows[1].on == true, "submenu row state")
check(UI.is_open(page) == true, "page stays open under submenu")
tap("RETURN")
check(last_model().rows[1].on == false and changed[#changed] == "sub:false", "submenu toggle flips")
tap("DOWN")
check(last_model().rows[2].v == "$500", "submenu action badge")
tap("RETURN")
check(actions[#actions] == "sub_action", "submenu action fires")
tap("BACK")
m = last_model()
check(m.kind == "page" and UI.is_open(page) == true, "back returns to page")
check(m.rows[7].sel == true, "page selection preserved: row " .. tostring(m.rows[7].l))

-- 5. tabs
tap("E")
m = last_model()
check(m.tab == 1, "E switches to next tab")
check(#m.rows == 1 and m.rows[1].l == "Second tab action" and m.rows[1].sel == true, "new tab rows + selection reset")
tap("Q")
m = last_model()
check(m.tab == 0 and m.rows[3].sel == true, "Q switches back to first tab")
tap("BACK")
check(UI.is_open(page) == false and last_model().open == false, "back closes the menu and sends closed model")
check(last_model().open == false, "closed model after close")

-- 6. pad input
pads_down["DPAD_DOWN"] = true
tick(1)
pads_down["DPAD_DOWN"] = nil
tick(1)
UI.toggle_open(page)
tick(1)
pads_down["DPAD_DOWN"] = true
tick(1)
pads_down["DPAD_DOWN"] = nil
tick(1)
m = last_model()
check(m.pad == true, "pad device flag when pad used")
check(m.rows[4].sel == true, "pad D-pad down moves selection")
pads_down["A"] = true
tick(1)
pads_down["A"] = nil
tick(1)
check(last_model().rows[4].v == "ON", "pad A activates toggle")
tap("BACK")
check(UI.is_open(page) == false, "closed after pad session")

-- 7. keyboard modal (numeric price edit)
local kb_done = nil
local kb_cancel = false
local kb = UI.keyboard({ title = "Price", value = "", max = 4, numeric = true,
    on_done = function(text) kb_done = text end, on_cancel = function() kb_cancel = true end })
UI.toggle_open(page)
tick(1)
kb:open()
tick(1)
m = last_model()
check(m.kind == "kb" and m.title == "Price" and m.max == 4, "keyboard model sent")
check(#m.keys == 2 and m.keys[1][1].t == "1" and m.keys[1][1].sel == true, "numeric keypad first key selected")
tap("RIGHT"); tap("RIGHT")
m = last_model()
check(m.keys[1][3].t == "3" and m.keys[1][3].sel == true, "pad/arrow moves across keys")
pad_tap("A")
m = last_model()
check(m.value == "3", "pad A types selected digit: " .. tostring(m.value))
tap("DOWN")
m = last_model()
check(m.keys[2][2].t == "Done" and m.keys[2][2].sel == true, "down lands on Done (as ui_kit did)")
tap("LEFT")
m = last_model()
check(m.keys[2][1].t == "Delete" and m.keys[2][1].sel == true, "left moves to Delete key")
pad_tap("A")
m = last_model()
check(m.value == "", "Delete removes the digit: " .. tostring(m.value))
tap("RIGHT")
pad_tap("A")
check(kb_done == "", "Done finishes with current value: " .. tostring(kb_done))
check(last_model().kind == "page", "keyboard closes back to page")
check(UI.is_open(page) == true, "page still open after keyboard done")

kb = UI.keyboard({ title = "Price", value = "12", max = 4, numeric = true,
    on_done = function(text) kb_done = text end, on_cancel = function() kb_cancel = true end })
kb:open()
tick(1)
-- real keyboard typing
keys_down["7"] = true
keys_just["7"] = true
tick(1)
keys_down["7"] = nil
keys_just["BACK"] = true
tick(1)
keys_down["9"] = true
keys_just["9"] = true
tick(1)
keys_down["9"] = nil
check(last_model().value == "129", "real keyboard typing + backspace: " .. tostring(last_model().value))
keys_just["ESCAPE"] = true
tick(1)
check(kb_cancel == true, "real keyboard Esc cancels")
check(UI.is_open(page) == true, "page still open after keyboard cancel")

-- 8. no-op register
UI.register("Driftify", page, { desc = "x" })
check(true, "UI.register is a harmless no-op")

print(string.format("\nRESULT failures=%d", failures))
if failures == 0 then print("ALL UI TESTS PASSED") end
