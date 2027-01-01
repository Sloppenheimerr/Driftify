--!strict
-- drift/leaderboard.luau - global leaderboard client + Club menu helpers.
--
-- Storage:
--   driftify_lb_v1       identity/prefs: player_id, name, decided, share, units,
--                        board, best_dist
--   driftify_lb_cache_v1 last snapshot per board (offline/cached display)
--
-- Networking goes through the plugin's async WinHTTP worker:
--   lb_id      -> random player_id ("p_...") generated once and saved
--   lb_get     { board, pid } -> { seq } (worker fetches /v1/leaderboard)
--   lb_poll    { seq } -> { done, good, banned, you_rank, you_score, rows }
--   lb_submit  { pid, name, combo, career, best_dist, car, avg_angle, mult }
--   lb_withdraw { pid } (remove own row when leaving the leaderboard)
local L: any = {}

local KEY = "driftify_lb_v1"
local CACHE_KEY = "driftify_lb_cache_v1"
local FT_PER_M = 3.280839895
local POLL_SECONDS = 5.0
local FETCH_TIMEOUT = 12.0
local LIVE_AGE = 15.0
local PROBE_SECONDS = 60.0 -- background season probe while the Club tab is closed

L.BOARDS = {
    { id = "career", label = "Total Points", title = "TOTAL POINTS" },
    { id = "combo", label = "Highest Combo", title = "HIGHEST COMBO" },
    { id = "dist", label = "Longest Drift", title = "LONGEST DRIFT" },
}

L.player_id = ""
L.name = ""
L.decided = false
L.share = false
L.units = "ft"
L.board = "career"
L.best_dist = 0.0
L.banned = false
L.season = 0 -- last server scoring season seen (0 = unknown yet)
L.next_probe_at = 0.0

L.snapshots = {} :: { [string]: any }
L.snapshot_clock = {} :: { [string]: number }
L.fetching = false
L.pending_seq = 0
L.fetch_board = ""
L.fetch_started = -1e9
L.next_refresh_at = 0.0
L.next_poll_at = 0.0
L.hud_next_at = 0.0
L.last_error = ""
L.meta = { avg = 0.0, mult = 1.0, car = "" }

L.UI = nil
L.HUD = nil
L.core_call = nil
L.set_status = nil
L.now = function(): number return 0.0 end
L.get_stats = nil
L.rows = {}

local function board_def(id: string): any
    for _, b in ipairs(L.BOARDS) do
        if b.id == id then
            return b
        end
    end
    return L.BOARDS[1]
end

local function board_index(id: string): number
    for i, b in ipairs(L.BOARDS) do
        if b.id == id then
            return i
        end
    end
    return 1
end

function L.clean_name(text: any): string?
    local s = tostring(text or "")
    s = string.gsub(s, "[^%w _%.%-]", "")
    s = string.gsub(s, "%s+", " ")
    s = string.match(s, "^%s*(.-)%s*$") or ""
    if #s > 16 then
        s = string.sub(s, 1, 16)
    end
    if s == "" then
        return nil
    end
    return s
end

local function commas(n: number): string
    local v = math.floor(math.abs(n) + 0.5)
    local s = tostring(v)
    local out = ""
    while #s > 3 do
        out = "," .. string.sub(s, -3) .. out
        s = string.sub(s, 1, -4)
    end
    out = s .. out
    return if n < 0 then "-" .. out else out
end

function L.fmt_score(board: string, value: number, units: string?): string
    local v = if type(value) == "number" and value == value then value else 0
    if board == "dist" then
        if units == "m" then
            return string.format("%.0f m", v)
        end
        return commas(v * FT_PER_M) .. " ft"
    end
    return commas(v) .. " pts"
end

local function snapshot_rows_equal(a: any, b: any): boolean
    local an = if type(a) == "table" then #a else 0
    local bn = if type(b) == "table" then #b else 0
    if an ~= bn then
        return false
    end
    for i = 1, an do
        local x, y = a[i], b[i]
        if type(x) ~= "table" or type(y) ~= "table" or x.r ~= y.r or x.n ~= y.n or x.s ~= y.s or x.me ~= y.me then
            return false
        end
    end
    return true
end

function L.save()
    pcall(vise.storage.set, KEY, {
        player_id = L.player_id,
        name = L.name,
        decided = L.decided,
        share = L.share,
        units = L.units,
        board = L.board,
        best_dist = L.best_dist,
        season = L.season,
    })
end

function L.save_cache()
    local out: { [string]: any } = {}
    for id, s in pairs(L.snapshots) do
        if type(id) == "string" and type(s) == "table" then
            out[id] = {
                board = s.board,
                banned = s.banned == true,
                you_rank = s.you_rank or 0,
                you_score = s.you_score or 0,
                you_name = s.you_name or "",
                message = if type(s.message) == "string" then s.message else "",
                rows = s.rows or {},
            }
        end
    end
    pcall(vise.storage.set, CACHE_KEY, { snapshots = out })
end

function L.load()
    local ok, v = pcall(vise.storage.get, KEY)
    if ok and type(v) == "table" then
        local t = v :: any
        if type(t.player_id) == "string" then
            local pid = string.gsub(string.lower(t.player_id), "[^a-z0-9_%-]", "")
            if #pid >= 8 then
                L.player_id = pid
            end
        end
        if type(t.name) == "string" then
            L.name = L.clean_name(t.name) or ""
        end
        L.decided = t.decided == true
        L.share = t.share == true
        L.units = if t.units == "m" then "m" else "ft"
        L.board = board_def(if type(t.board) == "string" then t.board else "career").id
        if type(t.best_dist) == "number" and t.best_dist == t.best_dist and t.best_dist >= 0 then
            L.best_dist = t.best_dist
        end
        if type(t.season) == "number" and t.season == t.season and t.season >= 0 then
            L.season = math.floor(t.season)
        end
    end
    local okc, c = pcall(vise.storage.get, CACHE_KEY)
    if okc and type(c) == "table" and type(c.snapshots) == "table" then
        for id, s in pairs(c.snapshots :: any) do
            if type(id) == "string" and type(s) == "table" then
                L.snapshots[id] = s
            end
        end
    end
end

function L.configure(o: any)
    L.UI = o.UI
    L.HUD = o.HUD
    L.core_call = o.core_call
    L.set_status = o.set_status
    if type(o.clock) == "function" then
        L.now = o.clock
    end
    L.get_stats = o.get_stats
    L.on_share_change = o.on_share_change
    L.on_season_reset = o.on_season_reset
    L.load()
end

-- Server started a new scoring season (admin reset). Clear this client's
-- submitted stats and cached boards; L.on_season_reset lets the main script
-- reset the local Club stats (points / rank / best combo) too.
function L._season_reset(new_season: number)
    L.season = new_season
    L.best_dist = 0.0
    L.meta = { avg = 0.0, mult = 1.0, car = "" }
    L.snapshots = {}
    L.snapshot_clock = {}
    L.save()
    L.save_cache()
    L.hud_next_at = 0.0
    L.next_refresh_at = 0.0
    vise.log(string.format("[driftify] LEADERBOARD new season %d: local stats reset", new_season))
    if type(L.on_season_reset) == "function" then
        pcall(L.on_season_reset, new_season)
    end
end

-- True while sharing to the global leaderboard: scoring is locked to a fixed
-- standard so High Combo / Total Points stay comparable across players.
function L.scoring_locked(): boolean
    return L.share == true and L.name ~= ""
end

function L._notify_share()
    if type(L.on_share_change) == "function" then
        pcall(L.on_share_change, L.scoring_locked())
    end
end

function L.ensure_id(): string?
    if L.player_id ~= "" then
        return L.player_id
    end
    if L.core_call == nil then
        return nil
    end
    local res = L.core_call("lb_id", {})
    if res ~= nil and res.ok == 1 and type(res.pid) == "string" then
        local pid = string.gsub(string.lower(res.pid), "[^a-z0-9_%-]", "")
        if #pid >= 8 then
            L.player_id = pid
            L.save()
            return L.player_id
        end
    end
    return nil
end

function L.submit_current()
    if not L.share or L.name == "" then
        return
    end
    local pid = L.ensure_id()
    if pid == nil or L.core_call == nil then
        return
    end
    local st = if type(L.get_stats) == "function" then (L.get_stats() or {}) else {}
    local combo = if type(st.combo) == "number" and st.combo == st.combo then st.combo else 0
    local career = if type(st.career) == "number" and st.career == st.career then st.career else 0
    local car = if type(st.car) == "string" then st.car else ""
    pcall(L.core_call, "lb_submit", {
        pid = pid,
        name = L.name,
        combo = math.floor(combo),
        career = math.floor(career),
        best_dist = L.best_dist or 0.0,
        car = car,
        avg_angle = L.meta.avg or 0.0,
        mult = L.meta.mult or 1.0,
        season = L.season or 0,
    })
    -- Refresh immediately after this submission (the plugin worker sends queued
    -- POSTs before a queued GET, so the new score is included).
    L.next_refresh_at = L.now()
end

function L.withdraw()
    if L.player_id == "" or L.core_call == nil then
        return
    end
    pcall(L.core_call, "lb_withdraw", { pid = L.player_id })
end

function L.on_bank(info: any)
    local d = if type(info) == "table" and type(info.dist) == "number" and info.dist == info.dist then info.dist else 0.0
    if d > (L.best_dist or 0.0) then
        L.best_dist = d
        L.save()
    end
    if type(info) == "table" then
        if type(info.avg) == "number" and info.avg == info.avg then
            L.meta.avg = info.avg
        end
        if type(info.mult) == "number" and info.mult == info.mult then
            L.meta.mult = info.mult
        end
    end
    if L.share and L.name ~= "" then
        L.submit_current()
    end
end

function L.refresh_now()
    L.next_refresh_at = 0.0
end

local function request_refresh()
    if L.fetching or L.core_call == nil then
        return
    end
    local pid = L.ensure_id() or ""
    local res = L.core_call("lb_get", { board = L.board, pid = pid })
    local now = L.now()
    L.next_refresh_at = now + POLL_SECONDS
    if res ~= nil and res.ok == 1 and type(res.seq) == "number" then
        L.pending_seq = res.seq
        L.fetch_board = L.board
        L.fetch_started = now
        L.fetching = true
    else
        L.last_error = "request failed"
        L.hud_next_at = 0.0
    end
end

function L.status_text(): string
    local now = L.now()
    if L.banned then
        return "BANNED FROM LEADERBOARD"
    end
    local snap = L.snapshots[L.board]
    local age = now - (L.snapshot_clock[L.board] or -1e9)
    if snap == nil then
        if L.fetching then
            return "LOADING..."
        end
        if L.last_error ~= "" then
            return "OFFLINE"
        end
        return "LOADING..."
    end
    if L.fetching and age > LIVE_AGE then
        return "UPDATING..."
    end
    if L.last_error ~= "" and age > LIVE_AGE then
        return "OFFLINE - cached"
    end
    if age <= LIVE_AGE and age >= 0 then
        return string.format("LIVE - updated %ds ago", math.max(0, math.floor(age)))
    end
    return "CACHED"
end

function L.update_hud(club_open: boolean)
    local hud = L.HUD
    if hud == nil then
        return
    end
    local show = club_open == true
    if not show and hud.lb_visible ~= true then
        return
    end
    local snap = L.snapshots[L.board]
    local def = board_def(L.board)
    local title = def.title
    if L.board == "dist" then
        title ..= if L.units == "m" then " - METRES" else " - FEET"
    end
    local you_txt = "Not ranked yet"
    local rows: { any } = {}
    if L.banned then
        you_txt = "Banned from leaderboard"
    elseif not L.share and L.decided then
        you_txt = "Opted out"
    end
    if type(snap) == "table" then
        local rank = tonumber(snap.you_rank) or 0
        if you_txt == "Not ranked yet" and L.share and rank > 0 then
            you_txt = string.format("#%d  -  %s", rank, L.fmt_score(L.board, tonumber(snap.you_score) or 0, L.units))
        end
        if type(snap.rows) == "table" then
            for _, r in ipairs(snap.rows) do
                if type(r) == "table" then
                    rows[#rows + 1] = {
                        r = "#" .. tostring(r.r or 0),
                        n = tostring(r.n or ""),
                        s = L.fmt_score(L.board, tonumber(r.v) or 0, L.units),
                        me = L.share and r.me == true,
                    }
                end
            end
        end
    end
    local status = L.status_text()
    local admin_msg = if type(snap) == "table" and type(snap.message) == "string" then snap.message else ""
    local changed = hud.lb_visible ~= show or hud.lb_board ~= title or hud.lb_you ~= you_txt
        or hud.lb_status ~= status or hud.lb_message ~= admin_msg
        or not snapshot_rows_equal(hud.lb_rows, rows)
    if changed then
        hud.lb_visible = show
        hud.lb_board = title
        hud.lb_you = you_txt
        hud.lb_status = status
        hud.lb_message = admin_msg
        hud.lb_rows = rows
        hud.dirty = true
    end
    local sr = L.rows.status
    if sr ~= nil then
        local txt = status .. (if L.share then "  |  sharing ON" else "  |  opted out")
        if sr.text ~= txt then
            sr.text = txt
        end
    end
end

function L.sync_rows()
    local ui = L.UI
    if ui == nil then
        return
    end
    local r = L.rows
    if r.board ~= nil then
        r.board.index = board_index(L.board)
    end
    if r.units ~= nil then
        r.units.index = if L.units == "m" then 2 else 1
    end
    if r.name ~= nil then
        r.name.text = if L.name ~= "" then L.name else "Not set (chosen on join)"
    end
    if r.opt ~= nil then
        local has_name = L.name ~= ""
        r.opt.label = if L.share then "Opt out of leaderboard" else if has_name then "Opt back in" else "Join leaderboard"
        r.opt.badge = if L.share then "Opt out" else if has_name then "Rejoin" else "Join"
    end
    if r.status ~= nil then
        r.status.text = L.status_text() .. (if L.share then "  |  sharing ON" else "  |  opted out")
    end
end

function L.prompt_name(ui: any, done: any)
    if L.name ~= "" then
        -- Names are locked once chosen (rejoining uses the same name).
        if type(done) == "function" then
            done(false)
        end
        return
    end
    if ui == nil or type(ui.keyboard) ~= "function" then
        return
    end
    ui.keyboard({
        title = "Public username (fixed after this)",
        value = "",
        max = 16,
        on_done = function(text: string)
            local nm = L.clean_name(text)
            if nm == nil then
                if type(L.set_status) == "function" then
                    L.set_status("Leaderboard name cannot be empty")
                end
                if type(done) == "function" then
                    done(false)
                end
                return
            end
            L.name = nm
            L.decided = true
            L.share = true
            L.save()
            L._notify_share()
            L.submit_current()
            L.refresh_now()
            L.sync_rows()
            if type(L.set_status) == "function" then
                L.set_status("Joined leaderboard as " .. nm .. " (name locked)")
            end
            if type(done) == "function" then
                done(true)
            end
        end,
    }):open()
end

function L.set_share(on: boolean)
    local ui = L.UI
    if on then
        if L.name == "" then
            L.prompt_name(ui, function(_ok: boolean)
                L.sync_rows()
                L.update_hud(true)
            end)
            return
        end
        L.share = true
        L.decided = true
        L.save()
        L._notify_share()
        L.submit_current()
        L.refresh_now()
        if type(L.set_status) == "function" then
            L.set_status("Opted back in as " .. L.name)
        end
    else
        L.share = false
        L.decided = true
        L.save()
        L._notify_share()
        L.withdraw()
        -- Remove any cached own row immediately so the panel reflects opt-out
        -- even before the next refresh finishes (or while offline).
        for _, snap in pairs(L.snapshots) do
            if type(snap) == "table" then
                snap.you_rank = 0
                snap.you_score = 0
                snap.you_name = ""
                if type(snap.rows) == "table" then
                    local kept = {}
                    for _, row in ipairs(snap.rows) do
                        if type(row) == "table" and row.me ~= true then
                            kept[#kept + 1] = row
                        end
                    end
                    snap.rows = kept
                end
            end
        end
        L.save_cache()
        L.refresh_now()
        if type(L.set_status) == "function" then
            L.set_status("Opted out of leaderboard (score entry removed)")
        end
    end
    L.sync_rows()
    L.update_hud(true)
end

function L.make_menu(ui: any): any
    local board_row: any
    local units_row: any
    local name_row: any
    local opt_row: any
    local status_row: any
    board_row = ui.choice("Board", { "Total Points", "Highest Combo", "Longest Drift" }, board_index(L.board),
        function(_opt: string, idx: number)
            L.board = L.BOARDS[math.clamp(idx, 1, #L.BOARDS)].id
            L.save()
            L.refresh_now()
            L.sync_rows()
            L.update_hud(true)
        end, { id = "lb_board", desc = "Which leaderboard to show on the right panel." })
    units_row = ui.choice("Distance units", { "Feet", "Metres" }, if L.units == "m" then 2 else 1,
        function(_opt: string, idx: number)
            L.units = if idx == 2 then "m" else "ft"
            L.save()
            L.sync_rows()
            L.update_hud(true)
        end, { id = "lb_units", desc = "Longest Drift display: feet or metres (stored in metres)." })
    name_row = ui.info("Display name", if L.name ~= "" then L.name else "Not set (chosen on join)", {
        id = "lb_name",
        desc = "Your username is fixed once chosen and cannot be changed. Opting out and back in keeps the same username.",
    })
    opt_row = ui.action(if L.share then "Opt out of leaderboard" else if L.name ~= "" then "Opt back in" else "Join leaderboard",
        function()
            L.set_share(not L.share)
        end, { id = "lb_opt", badge = if L.share then "Opt out" else if L.name ~= "" then "Rejoin" else "Join",
               desc = "Opt out removes your score row from the leaderboard; opt back in resubmits with the same locked name." })
    local refresh_row = ui.action("Refresh now", function()
        L.refresh_now()
        if type(L.set_status) == "function" then
            L.set_status("Refreshing leaderboard...")
        end
    end, { id = "lb_refresh", badge = "Live", desc = "Fetch the latest top 10 now (auto-refreshes every 5 s while Club is open)." })
    status_row = ui.info("Status", L.status_text(), { id = "lb_status", desc = "Live/cached state and whether you are sharing or opted out." })
    L.rows = { board = board_row, units = units_row, name = name_row, opt = opt_row, status = status_row }
    return ui.menu("Leaderboard", {
        status_row,
        board_row,
        units_row,
        name_row,
        opt_row,
        refresh_row,
    })
end

function L.setup_rows(ui: any, on_done: any): { any }
    return {
        ui.info("Global Drift Leaderboard",
            "Share your total points, highest combo and longest drift with all Driftify players. Usernames are public on the leaderboard - using your real name is not encouraged. Usernames are fixed once chosen and cannot be changed; you can opt out or back in later in Club > Leaderboard.",
            { id = "lb_setup_intro" }),
        ui.action("Join - enter a username", function()
            L.prompt_name(ui, function(ok: boolean)
                if ok then
                    if type(on_done) == "function" then
                        on_done(true)
                    end
                end
            end)
        end, { id = "lb_setup_join", badge = "Join", desc = "Pick a public username (avoid your real name; fixed once chosen, cannot be changed) and share scores live." }),
        ui.action("No thanks - stay private", function()
            L.decided = true
            L.share = false
            L.save()
            L._notify_share()
            if type(L.set_status) == "function" then
                L.set_status("Leaderboard: staying private (opt back in from Club > Leaderboard)")
            end
            if type(on_done) == "function" then
                on_done(false)
            end
        end, { id = "lb_setup_skip", badge = "Private", desc = "Opt out now; you can opt back in later from Club > Leaderboard." }),
    }
end

function L.tick(club_open: boolean)
    local now = L.now()
    if L.fetching then
        if L.core_call ~= nil and now >= (L.next_poll_at or 0.0) then
            L.next_poll_at = now + 0.1
            local res = L.core_call("lb_poll", { seq = L.pending_seq })
            if res ~= nil and res.ok == 1 then
                if res.banned == 1 then
                    L.banned = true
                end
                if res.done == 1 then
                    L.fetching = false
                    local b = if L.fetch_board ~= "" then L.fetch_board else L.board
                    if res.good == 1 then
                        -- Season check: first response adopts the server season;
                        -- a different season means the admin reset the board, so
                        -- reset this client's submitted stats and Club progress.
                        local srv_season = tonumber(res.season) or 0
                        if srv_season > 0 then
                            if L.season == 0 then
                                if srv_season > 1 then
                                    -- Legacy client (no season recorded yet) whose first
                                    -- response already shows a post-reset season: its
                                    -- local stats are stale, reset now instead of adopting.
                                    L._season_reset(srv_season)
                                else
                                    L.season = srv_season
                                    L.save()
                                end
                            elseif srv_season ~= L.season then
                                L._season_reset(srv_season)
                            end
                        end
                        local snap = {
                            board = if type(res.board) == "string" and res.board ~= "" then res.board else b,
                            banned = res.banned == 1,
                            you_rank = tonumber(res.you_rank) or 0,
                            you_score = tonumber(res.you_score) or 0,
                            you_name = tostring(res.you_name or ""),
                            message = tostring(res.message or ""),
                            rows = if type(res.rows) == "table" then res.rows else {},
                        }
                        L.snapshots[b] = snap
                        L.snapshot_clock[b] = now
                        L.last_error = ""
                        L.banned = snap.banned
                        L.save_cache()
                    else
                        L.last_error = tostring(res.err or "offline")
                        L.next_refresh_at = now + POLL_SECONDS
                    end
                    L.sync_rows()
                    L.hud_next_at = 0.0
                end
            end
        end
        if L.fetching and now - L.fetch_started > FETCH_TIMEOUT then
            L.fetching = false
            L.last_error = "timeout"
            L.next_refresh_at = now + POLL_SECONDS
            L.sync_rows()
            L.hud_next_at = 0.0
        end
    end
    if not L.fetching and (club_open or L.fetch_board ~= "" and L.fetch_board ~= L.board) then
        if club_open and now >= (L.next_refresh_at or 0.0) then
            L.next_probe_at = now + PROBE_SECONDS
            request_refresh()
        elseif not club_open and L.fetch_board ~= L.board and now >= (L.next_refresh_at or 0.0) then
            request_refresh()
        end
    end
    -- Background season probe: one light GET at start and then every
    -- PROBE_SECONDS while the Club tab is closed, so a server season reset
    -- reaches every player (even those who never open the Club tab).
    if not L.fetching and not club_open and now >= (L.next_probe_at or 0.0) then
        L.next_probe_at = now + PROBE_SECONDS
        request_refresh()
    end
    -- Rebuild the HUD card at most 4 Hz while visible (or immediately when the
    -- Club tab opens/closes); scores/rows only change after a fetch anyway.
    local hud = L.HUD
    local want_vis = club_open == true
    if hud ~= nil and ((hud.lb_visible == true) ~= want_vis or now >= (L.hud_next_at or 0.0)) then
        L.hud_next_at = now + 0.25
        L.update_hud(club_open)
    end
end

return L
