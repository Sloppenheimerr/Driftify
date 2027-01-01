// Driftify leaderboard Worker (Cloudflare Workers + D1).
// Public API:
//   GET  /v1/health
//   GET  /v1/leaderboard?board=combo|career|dist&limit=10&player_id=p_... [&format=lines]
//   POST /v1/submit  { player_id, name, combo, career, best_dist, car, avg_angle, mult }
// Admin (header x-admin-key must equal the ADMIN_PASSWORD secret):
//   GET  /admin                        (browser page)
//   GET  /v1/admin/players?q=...
//   POST /v1/admin/ban    { player_id, reason? }
//   POST /v1/admin/unban  { player_id }
//   POST /v1/admin/reset  { confirm: "RESET" }  (clears all scores, keeps bans)
//   GET  /v1/admin/message                     (custom message at bottom of leaderboard)
//   POST /v1/admin/message { message }          (blank clears the message)

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET,POST,OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, X-Admin-Key",
};

function json(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", ...CORS },
  });
}

function jsonError(status, error) {
  return json({ ok: false, error }, status);
}

function linesResponse(lines) {
  return new Response(lines.join("\n") + "\n", {
    status: 200,
    headers: { "content-type": "text/plain; charset=utf-8", ...CORS },
  });
}

function cleanId(v) {
  const s = String(v ?? "").toLowerCase().replace(/[^a-z0-9_-]/g, "").slice(0, 64);
  return s.length >= 8 ? s : null;
}

function cleanName(v) {
  const s = String(v ?? "").replace(/[\u0000-\u001f|]/g, "").trim().slice(0, 16);
  return s || "Driver";
}

function cleanText(v, max) {
  return String(v ?? "").replace(/[\u0000-\u001f]/g, "").trim().slice(0, max);
}

function num(v, lo, hi, fallback = 0) {
  const n = Number(v);
  return Number.isFinite(n) ? Math.min(hi, Math.max(lo, n)) : fallback;
}

function boardInfo(name) {
  if (name === "career") return { board: "career", col: "career" };
  if (name === "dist") return { board: "dist", col: "best_dist" };
  return { board: "combo", col: "best_combo" };
}

function boardValue(row, board) {
  if (board === "career") return row.career || 0;
  if (board === "dist") return row.best_dist || 0;
  return row.best_combo || 0;
}

// Create the tables/columns on first use so a fresh D1 database works with no
// manual SQL console step. Existing databases are migrated in place.
let schemaPromise = null;
function ensureSchema(db) {
  if (!schemaPromise) {
    schemaPromise = (async () => {
      await db.batch([
        db.prepare(
          `CREATE TABLE IF NOT EXISTS scores (
             player_id TEXT PRIMARY KEY,
             name TEXT NOT NULL DEFAULT 'Driver',
             best_combo INTEGER NOT NULL DEFAULT 0,
             career INTEGER NOT NULL DEFAULT 0,
             car TEXT NOT NULL DEFAULT '',
             dist REAL NOT NULL DEFAULT 0,
             best_dist REAL NOT NULL DEFAULT 0,
             avg_angle REAL NOT NULL DEFAULT 0,
             mult REAL NOT NULL DEFAULT 0,
             updated_at INTEGER NOT NULL
           )`
        ),
        db.prepare(
          `CREATE TABLE IF NOT EXISTS bans (
             player_id TEXT PRIMARY KEY,
             name TEXT NOT NULL DEFAULT '',
             reason TEXT NOT NULL DEFAULT '',
             banned_at INTEGER NOT NULL
           )`
        ),
        db.prepare(
          `CREATE TABLE IF NOT EXISTS settings (
             key TEXT PRIMARY KEY,
             value TEXT NOT NULL DEFAULT '',
             updated_at INTEGER NOT NULL DEFAULT 0
           )`
        ),
        db.prepare(
          `CREATE TABLE IF NOT EXISTS history (
             season INTEGER NOT NULL,
             player_id TEXT NOT NULL,
             name TEXT NOT NULL DEFAULT 'Driver',
             best_combo INTEGER NOT NULL DEFAULT 0,
             career INTEGER NOT NULL DEFAULT 0,
             best_dist REAL NOT NULL DEFAULT 0,
             updated_at INTEGER NOT NULL DEFAULT 0,
             PRIMARY KEY (season, player_id)
           )`
        ),
        db.prepare("CREATE INDEX IF NOT EXISTS idx_scores_combo ON scores(best_combo DESC)"),
        db.prepare("CREATE INDEX IF NOT EXISTS idx_scores_career ON scores(career DESC)"),
      ]);
      // Migrate pre-0.6 databases that lack best_dist.
      try {
        await db.prepare("ALTER TABLE scores ADD COLUMN best_dist REAL NOT NULL DEFAULT 0").run();
      } catch (_) {
        // column already exists
      }
      try {
        await db.prepare("CREATE INDEX IF NOT EXISTS idx_scores_dist ON scores(best_dist DESC)").run();
      } catch (_) {
        // ignore
      }
    })().catch((err) => {
      schemaPromise = null;
      throw err;
    });
  }
  return schemaPromise;
}

async function isBanned(db, playerId) {
  if (!playerId) return false;
  const row = await db.prepare("SELECT 1 AS b FROM bans WHERE player_id = ?").bind(playerId).first();
  return !!(row && row.b);
}

async function getSetting(db, key, fallback = "") {
  const row = await db.prepare("SELECT value FROM settings WHERE key = ?").bind(key).first();
  return row && typeof row.value === "string" ? row.value : fallback;
}

// Current scoring season (starts at 1). Bumped by the admin reset; returned to
// clients so each client resets its local stats when the season changes.
async function getSeason(db) {
  const v = parseInt(await getSetting(db, "season", "1"), 10);
  return Number.isFinite(v) && v >= 1 ? v : 1;
}

async function handleLeaderboard(request, env, url) {
  const db = env.DB;
  await ensureSchema(db);
  const info = boardInfo(url.searchParams.get("board"));
  const col = info.col;
  const limit = Math.min(200, Math.max(1, parseInt(url.searchParams.get("limit") || "10", 10) || 10));
  const pid = cleanId(url.searchParams.get("player_id"));
  const asLines = url.searchParams.get("format") === "lines";
  const banned = await isBanned(db, pid);
  const message = cleanText(await getSetting(db, "leaderboard_message", ""), 200);
  const season = await getSeason(db);

  let me = null;
  let better = 0;
  if (pid && !banned) {
    me = await db
      .prepare("SELECT player_id, name, best_combo, career, best_dist, car, dist, avg_angle, mult, updated_at FROM scores WHERE player_id = ?")
      .bind(pid)
      .first();
    if (me) {
      const row = await db
        .prepare(
          `SELECT COUNT(*) AS n FROM scores s
           WHERE s.${col} > ? AND NOT EXISTS (SELECT 1 FROM bans b WHERE b.player_id = s.player_id)`
        )
        .bind(me[col])
        .first();
      better = (row && row.n) || 0;
    }
  }
  const youObj = me
    ? {
        rank: better + 1,
        name: me.name,
        score: boardValue(me, info.board),
        combo: me.best_combo,
        career: me.career,
        best_dist: me.best_dist,
        car: me.car,
        avg_angle: me.avg_angle,
        mult: me.mult,
        updated_at: me.updated_at,
      }
    : null;

  if (asLines) {
    const lines = [
      "ok=1",
      "board=" + info.board,
      "season=" + season,
      "banned=" + (banned ? "1" : "0"),
      "message=" + message,
    ];
    if (youObj) {
      lines.push("you_rank=" + youObj.rank);
      lines.push("you_score=" + youObj.score);
      lines.push("you_name=" + String(youObj.name).replace(/\|/g, "/"));
    } else {
      lines.push("you_rank=0");
      lines.push("you_score=0");
      lines.push("you_name=");
    }
    const rows = await db
      .prepare(
        `SELECT s.player_id, s.name, s.best_combo, s.career, s.best_dist
         FROM scores s
         WHERE NOT EXISTS (SELECT 1 FROM bans b WHERE b.player_id = s.player_id)
         ORDER BY s.${col} DESC, s.updated_at ASC
         LIMIT ?`
      )
      .bind(limit)
      .all();
    const list = rows.results || [];
    for (let i = 0; i < list.length; i++) {
      const r = list[i];
      const score = boardValue(r, info.board);
      const name = String(r.name || "Driver").replace(/\|/g, "/");
      lines.push("row=" + (i + 1) + "|" + name + "|" + score + "|" + (me && r.player_id === me.player_id ? "1" : "0"));
    }
    return linesResponse(lines);
  }

  const rows = await db
    .prepare(
      `SELECT s.player_id, s.name, s.best_combo, s.career, s.best_dist, s.car, s.avg_angle, s.mult, s.updated_at
       FROM scores s
       WHERE NOT EXISTS (SELECT 1 FROM bans b WHERE b.player_id = s.player_id)
       ORDER BY s.${col} DESC, s.updated_at ASC
       LIMIT ?`
    )
    .bind(limit)
    .all();
  const entries = ((rows.results || [])).map((r, i) => ({
    rank: i + 1,
    name: r.name,
    score: boardValue(r, info.board),
    combo: r.best_combo,
    career: r.career,
    best_dist: r.best_dist,
    car: r.car,
    avg_angle: r.avg_angle,
    mult: r.mult,
    updated_at: r.updated_at,
  }));
  return json({ ok: true, board: info.board, season, banned, message, updated_at: Date.now(), entries, you: youObj });
}

async function handleSubmit(request, env) {
  const db = env.DB;
  await ensureSchema(db);
  let body;
  try {
    body = await request.json();
  } catch {
    return jsonError(400, "bad json");
  }
  const pid = cleanId(body.player_id);
  if (!pid) return jsonError(400, "bad player_id");
  if (await isBanned(db, pid)) return json({ ok: false, banned: true, error: "banned" }, 403);

  // Reject submissions from outdated clients: they do not send the current
  // scoring season (old versions predate it). After a season reset an old
  // client would otherwise re-submit its stale lifetime totals. Only clients
  // on the latest version can rank.
  const season = await getSeason(db);
  const clientSeason = Math.floor(num(body.season, 0, 1e9, 0));
  if (clientSeason !== season) {
    return json({ ok: false, stale: true, season, error: "outdated client - update Driftify" }, 409);
  }

  const name = cleanName(body.name);
  const combo = Math.floor(num(body.combo ?? body.best_combo, 0, 1e9));
  const career = Math.floor(num(body.career, 0, 1e12));
  const bestDist = num(body.best_dist ?? body.dist, 0, 1e6);
  const car = cleanText(body.car, 48);
  const angle = num(body.avg_angle ?? body.angle, 0, 180);
  const mult = num(body.mult, 0, 10);
  const now = Math.floor(Date.now() / 1000);

  await db
    .prepare(
      `INSERT INTO scores (player_id, name, best_combo, career, car, dist, best_dist, avg_angle, mult, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(player_id) DO UPDATE SET
         name = excluded.name,
         best_combo = MAX(scores.best_combo, excluded.best_combo),
         career = MAX(scores.career, excluded.career),
         car = CASE WHEN excluded.best_combo >= scores.best_combo THEN excluded.car ELSE scores.car END,
         dist = MAX(scores.dist, excluded.dist),
         best_dist = MAX(scores.best_dist, excluded.best_dist),
         avg_angle = CASE WHEN excluded.best_combo >= scores.best_combo THEN excluded.avg_angle ELSE scores.avg_angle END,
         mult = CASE WHEN excluded.best_combo >= scores.best_combo THEN excluded.mult ELSE scores.mult END,
         updated_at = excluded.updated_at`
    )
    .bind(pid, name, combo, career, car, bestDist, bestDist, angle, mult, now)
    .run();

  return json({ ok: true });
}

async function handleWithdraw(request, env) {
  let body;
  try {
    body = await request.json();
  } catch {
    return jsonError(400, "bad json");
  }
  const pid = cleanId(body.player_id);
  if (!pid) return jsonError(400, "bad player_id");
  const db = env.DB;
  await ensureSchema(db);
  await db.prepare("DELETE FROM scores WHERE player_id = ?").bind(pid).run();
  return json({ ok: true });
}

function adminAuthorized(request, env) {
  const expected = env.ADMIN_PASSWORD;
  if (!expected) return { ok: false, status: 503, error: "ADMIN_PASSWORD secret is not configured" };
  const got = request.headers.get("x-admin-key") || "";
  if (got !== expected) return { ok: false, status: 401, error: "unauthorized" };
  return { ok: true };
}

async function handleAdminApi(request, env, url) {
  const auth = adminAuthorized(request, env);
  if (!auth.ok) return jsonError(auth.status, auth.error);
  const db = env.DB;
  await ensureSchema(db);

  if (request.method === "GET" && url.pathname === "/v1/admin/players") {
    const q = cleanText(url.searchParams.get("q") || "", 32);
    const limit = Math.min(100, Math.max(1, parseInt(url.searchParams.get("limit") || "50", 10) || 50));
    let rows;
    if (q) {
      const like = "%" + q.replace(/[%_]/g, "") + "%";
      rows = await db
        .prepare(
          `SELECT s.player_id, s.name, s.best_combo, s.career, s.best_dist, s.updated_at,
                  CASE WHEN b.player_id IS NULL THEN 0 ELSE 1 END AS banned,
                  COALESCE(b.reason, '') AS ban_reason
           FROM scores s LEFT JOIN bans b ON b.player_id = s.player_id
           WHERE s.player_id LIKE ? OR s.name LIKE ?
           ORDER BY s.updated_at DESC LIMIT ?`
        )
        .bind(like, like, limit)
        .all();
    } else {
      rows = await db
        .prepare(
          `SELECT s.player_id, s.name, s.best_combo, s.career, s.best_dist, s.updated_at,
                  CASE WHEN b.player_id IS NULL THEN 0 ELSE 1 END AS banned,
                  COALESCE(b.reason, '') AS ban_reason
           FROM scores s LEFT JOIN bans b ON b.player_id = s.player_id
           ORDER BY s.updated_at DESC LIMIT ?`
        )
        .bind(limit)
        .all();
    }
    const list = rows.results || [];
    // Also list banned players whose score row was withdrawn, so they can be
    // seen and unbanned from the admin page.
    const seen = new Set(list.map((p) => p.player_id));
    const banSql = `SELECT player_id, name, 0 AS best_combo, 0 AS career, 0 AS best_dist,
                           banned_at AS updated_at, 1 AS banned, reason AS ban_reason
                    FROM bans`;
    const banRows = q
      ? await db
          .prepare(banSql + ` WHERE player_id LIKE ? OR name LIKE ? ORDER BY banned_at DESC LIMIT ?`)
          .bind("%" + q.replace(/[%_]/g, "") + "%", "%" + q.replace(/[%_]/g, "") + "%", limit)
          .all()
      : await db.prepare(banSql + ` ORDER BY banned_at DESC LIMIT ?`).bind(limit).all();
    for (const b of banRows.results || []) {
      if (!seen.has(b.player_id)) {
        seen.add(b.player_id);
        list.push(b);
      }
    }
    return json({ ok: true, players: list.slice(0, limit) });
  }

  if (request.method === "GET" && url.pathname === "/v1/admin/message") {
    const message = cleanText(await getSetting(db, "leaderboard_message", ""), 200);
    return json({ ok: true, message });
  }

  if (request.method === "POST" && url.pathname === "/v1/admin/message") {
    let body;
    try {
      body = await request.json();
    } catch {
      return jsonError(400, "bad json");
    }
    const message = cleanText(body && body.message != null ? body.message : "", 200);
    await db
      .prepare(
        `INSERT INTO settings (key, value, updated_at) VALUES (?, ?, ?)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`
      )
      .bind("leaderboard_message", message, Math.floor(Date.now() / 1000))
      .run();
    return json({ ok: true, message });
  }

  if (request.method === "POST" && url.pathname === "/v1/admin/reset") {
    let body;
    try {
      body = await request.json();
    } catch {
      return jsonError(400, "bad json");
    }
    if (!body || body.confirm !== "RESET") return jsonError(400, "confirmation required");
    const season = await getSeason(db);
    // Archive the finished season's scores, wipe the live board and bump the
    // season so every client resets its local stats (CLUB points, best combo,
    // best distance) on its next leaderboard response.
    await db
      .prepare(
        `INSERT OR REPLACE INTO history (season, player_id, name, best_combo, career, best_dist, updated_at)
         SELECT ?, player_id, name, best_combo, career, best_dist, updated_at FROM scores`
      )
      .bind(season)
      .run();
    const result = await db.prepare("DELETE FROM scores").run();
    const deleted = result && result.meta && typeof result.meta.changes === "number" ? result.meta.changes : null;
    const nextSeason = season + 1;
    await db
      .prepare(
        `INSERT INTO settings (key, value, updated_at) VALUES (?, ?, ?)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`
      )
      .bind("season", String(nextSeason), Math.floor(Date.now() / 1000))
      .run();
    return json({ ok: true, reset: true, deleted, season: nextSeason });
  }

  if (request.method === "POST" && (url.pathname === "/v1/admin/ban" || url.pathname === "/v1/admin/unban")) {
    let body;
    try {
      body = await request.json();
    } catch {
      return jsonError(400, "bad json");
    }
    const pid = cleanId(body.player_id);
    if (!pid) return jsonError(400, "bad player_id");
    if (url.pathname === "/v1/admin/ban") {
      const reason = cleanText(body.reason || "", 120);
      const row = await db.prepare("SELECT name FROM scores WHERE player_id = ?").bind(pid).first();
      const name = row ? row.name : cleanName(body.name || "");
      await db
        .prepare(
          `INSERT INTO bans (player_id, name, reason, banned_at) VALUES (?, ?, ?, ?)
           ON CONFLICT(player_id) DO UPDATE SET name = excluded.name, reason = excluded.reason, banned_at = excluded.banned_at`
        )
        .bind(pid, name, reason, Math.floor(Date.now() / 1000))
        .run();
      return json({ ok: true, banned: true, player_id: pid });
    }
    await db.prepare("DELETE FROM bans WHERE player_id = ?").bind(pid).run();
    return json({ ok: true, banned: false, player_id: pid });
  }
  return jsonError(404, "not found");
}

const ADMIN_PAGE = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Driftify Leaderboard Admin</title>
<style>
  :root { color-scheme: dark; }
  body { margin: 0; background: #0b0d12; color: #e8ebf0; font: 15px/1.45 system-ui, sans-serif; }
  main { max-width: 980px; margin: 0 auto; padding: 22px 16px 48px; }
  h1 { margin: 0 0 4px; font-size: 22px; }
  .sub { color: #8f98a5; font-size: 13px; margin-bottom: 18px; }
  .bar { display: flex; gap: 8px; flex-wrap: wrap; margin-bottom: 12px; }
  input { background: #151923; color: #e8ebf0; border: 1px solid #2a3140; border-radius: 8px; padding: 9px 11px; font: inherit; min-width: 0; flex: 1 1 190px; }
  button { background: #2f6bff; color: #fff; border: 0; border-radius: 8px; padding: 9px 14px; font: inherit; font-weight: 600; cursor: pointer; }
  button.secondary { background: #252c3a; }
  button.danger { background: #c43b3b; }
  button.ok { background: #2b7a4b; }
  .msg { color: #ffcf6e; min-height: 20px; font-size: 13px; margin-bottom: 8px; }
  .wrap { overflow-x: auto; border: 1px solid #222936; border-radius: 10px; }
  table { width: 100%; border-collapse: collapse; min-width: 720px; }
  th, td { padding: 9px 10px; text-align: left; border-bottom: 1px solid #1d232f; white-space: nowrap; }
  th { color: #8f98a5; font-size: 12px; text-transform: uppercase; letter-spacing: .04em; background: #10141c; }
  tr:last-child td { border-bottom: 0; }
  .num { text-align: right; font-variant-numeric: tabular-nums; }
  .pid { color: #8f98a5; font-family: ui-monospace, monospace; font-size: 12px; }
  .banned { color: #ff8080; font-weight: 700; }
  .active { color: #7fe0a2; }
  .empty { color: #8f98a5; padding: 22px; text-align: center; }
  .modal { position: fixed; inset: 0; background: rgba(0,0,0,.65); display: flex; align-items: center; justify-content: center; padding: 16px; z-index: 10; }
  .modal[hidden] { display: none; }
  .dialog { width: 100%; max-width: 440px; background: #121620; border: 1px solid #2a3140; border-radius: 12px; padding: 20px; box-shadow: 0 18px 50px rgba(0,0,0,.5); }
  .dialog h2 { margin: 0 0 10px; font-size: 18px; }
  .dialog p { margin: 0 0 10px; color: #c9d1dc; font-size: 14px; }
  .dialog p.warn { color: #ffcf6e; }
  .dialog .actions { display: flex; gap: 8px; justify-content: flex-end; margin-top: 16px; flex-wrap: wrap; }
  .dialog .msg { margin-bottom: 0; }
</style></head>
<body><main>
  <h1>Driftify Leaderboard Admin</h1>
  <div class="sub">Enter the Worker secret (<code>ADMIN_PASSWORD</code>) to search, ban and unban players. <a href="/leaderboard" style="color:#7fa6ff">Public leaderboard</a></div>
  <div class="bar">
    <input id="pw" type="password" placeholder="Admin password" autocomplete="current-password">
    <button id="load">Load players</button>
    <button id="reset" class="danger">Reset leaderboard</button>
  </div>
  <div class="bar">
    <input id="q" placeholder="Search name or player ID">
    <button id="search" class="secondary">Search</button>
  </div>
  <div class="bar">
    <input id="customMsg" maxlength="200" placeholder="Custom message at the bottom of the leaderboard (blank = none)">
    <button id="saveMsg" class="secondary">Save message</button>
  </div>
  <div class="msg" id="msg"></div>
  <div class="wrap"><table>
    <thead><tr><th>Player</th><th>Name</th><th class="num">Best combo</th><th class="num">Career</th><th class="num">Longest (m)</th><th>Status</th><th></th></tr></thead>
    <tbody id="rows"><tr><td colspan="7" class="empty">Enter the password and press Load players.</td></tr></tbody>
  </table></div>
  <div class="modal" id="resetModal" hidden>
    <div class="dialog" role="dialog" aria-modal="true" aria-labelledby="resetTitle">
      <h2 id="resetTitle">Reset leaderboard?</h2>
      <p>This clears <strong>every player's scores</strong> from Total Points, Highest Combo and Longest Drift.</p>
      <p>Old scores are archived (history table). Bans are kept. Every player's local stats (Club points, rank, best combo, best distance) reset automatically on their next leaderboard refresh.</p>
      <p class="warn">The live board cannot be restored from the game; the old season is kept in history.</p>
      <div class="msg" id="resetErr"></div>
      <div class="actions">
        <button id="resetCancel" class="secondary">Cancel</button>
        <button id="resetConfirm" class="danger">Yes, reset leaderboard</button>
      </div>
    </div>
  </div>
</main>
<script>
const $ = (id) => document.getElementById(id);
const msg = (t) => { $('msg').textContent = t || ''; };
let players = [];
function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])); }
function fmt(n) { return Number(n || 0).toLocaleString(); }
function savePw() { try { sessionStorage.setItem('driftify_admin_pw', $('pw').value); } catch (_) {} }
function loadPw() { try { $('pw').value = sessionStorage.getItem('driftify_admin_pw') || ''; } catch (_) {} }
async function api(path, opts) {
  const headers = Object.assign({ 'X-Admin-Key': $('pw').value }, (opts && opts.headers) || {});
  const res = await fetch(path, Object.assign({}, opts || {}, { headers }));
  const data = await res.json().catch(() => ({}));
  if (!res.ok || data.ok === false) throw new Error(data.error || ('HTTP ' + res.status));
  return data;
}
function render() {
  const tbody = $('rows');
  if (!players.length) { tbody.innerHTML = '<tr><td colspan="7" class="empty">No players found.</td></tr>'; return; }
  tbody.innerHTML = players.map((p) => {
    const banBtn = p.banned
      ? '<button class="ok" data-act="unban" data-id="' + esc(p.player_id) + '">Unban</button>'
      : '<button class="danger" data-act="ban" data-id="' + esc(p.player_id) + '">Ban</button>';
    const status = p.banned ? '<span class="banned">BANNED' + (p.ban_reason ? ' · ' + esc(p.ban_reason) : '') + '</span>' : '<span class="active">Active</span>';
    return '<tr><td class="pid">' + esc(p.player_id) + '</td><td>' + esc(p.name) + '</td>' +
      '<td class="num">' + fmt(p.best_combo) + '</td><td class="num">' + fmt(p.career) + '</td>' +
      '<td class="num">' + Number(p.best_dist || 0).toFixed(1) + '</td><td>' + status + '</td><td>' + banBtn + '</td></tr>';
  }).join('');
}
async function loadMessage() {
  try {
    const data = await api('/v1/admin/message');
    $('customMsg').value = data.message || '';
  } catch (_) {}
}
async function load() {
  savePw();
  msg('');
  try {
    const q = $('q').value.trim();
    const data = await api('/v1/admin/players' + (q ? '?q=' + encodeURIComponent(q) : ''));
    players = data.players || [];
    render();
    await loadMessage();
  } catch (e) { msg(e.message || String(e)); }
}
$('load').onclick = load;
$('search').onclick = load;
$('q').addEventListener('keydown', (e) => { if (e.key === 'Enter') load(); });
$('saveMsg').onclick = async () => {
  const btn = $('saveMsg');
  btn.disabled = true;
  try {
    savePw();
    const data = await api('/v1/admin/message', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ message: $('customMsg').value })
    });
    $('customMsg').value = data.message || '';
    msg(data.message ? 'Leaderboard message saved.' : 'Leaderboard message cleared.');
  } catch (e) { msg(e.message || String(e)); } finally { btn.disabled = false; }
};
$('reset').onclick = () => {
  if (!$('pw').value) { msg('Enter the admin password first.'); $('pw').focus(); return; }
  $('resetErr').textContent = '';
  $('resetModal').hidden = false;
};
$('resetCancel').onclick = () => { $('resetModal').hidden = true; };
$('resetModal').addEventListener('click', (e) => { if (e.target === $('resetModal')) $('resetModal').hidden = true; });
document.addEventListener('keydown', (e) => { if (e.key === 'Escape') $('resetModal').hidden = true; });
$('resetConfirm').onclick = async () => {
  const btn = $('resetConfirm');
  btn.disabled = true;
  $('resetErr').textContent = '';
  try {
    savePw();
    const data = await api('/v1/admin/reset', { method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ confirm: 'RESET' }) });
    $('resetModal').hidden = true;
    await load();
    msg('Leaderboard reset' + (typeof data.deleted === 'number' ? ': ' + data.deleted + ' score rows archived & cleared.' : '.'));
  } catch (err) {
    $('resetErr').textContent = (err && err.message) || String(err);
  } finally {
    btn.disabled = false;
  }
};
$('rows').addEventListener('click', async (e) => {
  const btn = e.target.closest('button[data-act]');
  if (!btn) return;
  const id = btn.getAttribute('data-id');
  const act = btn.getAttribute('data-act');
  const p = players.find((x) => x.player_id === id);
  let reason = '';
  if (act === 'ban') {
    reason = prompt('Ban ' + (p ? p.name : id) + ' — reason (optional):', '') || '';
    if (!confirm('Ban ' + (p ? p.name : id) + ' from the leaderboard?')) return;
  }
  msg('');
  try {
    savePw();
    await api('/v1/admin/' + act, { method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ player_id: id, reason }) });
    await load();
  } catch (err) { msg(err.message || String(err)); }
});
loadPw();
</script></body></html>`;

const LEADERBOARD_PAGE = `<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Driftify Leaderboard</title>
<style>
  :root { color-scheme: dark; }
  body { margin: 0; background: #0b0d12; color: #e8ebf0; font: 15px/1.45 system-ui, sans-serif; }
  main { max-width: 980px; margin: 0 auto; padding: 22px 16px 48px; }
  h1 { margin: 0 0 4px; font-size: 22px; }
  .sub { color: #8f98a5; font-size: 13px; margin-bottom: 18px; }
  .tabs { display: flex; gap: 8px; flex-wrap: wrap; margin-bottom: 10px; }
  .tabs button { background: #151923; color: #c9d1dc; border: 1px solid #2a3140; }
  .tabs button.active { background: #2f6bff; color: #fff; border-color: #2f6bff; }
  .bar { display: flex; gap: 8px; flex-wrap: wrap; margin-bottom: 12px; align-items: center; }
  button { background: #2f6bff; color: #fff; border: 0; border-radius: 8px; padding: 9px 14px; font: inherit; font-weight: 600; cursor: pointer; }
  button.secondary { background: #252c3a; }
  button:disabled { opacity: .4; cursor: default; }
  .msg { color: #ffcf6e; min-height: 20px; font-size: 13px; margin-bottom: 8px; }
  .meta { color: #8f98a5; font-size: 12px; margin-left: auto; }
  .wrap { overflow-x: auto; border: 1px solid #222936; border-radius: 10px; }
  table { width: 100%; border-collapse: collapse; min-width: 520px; }
  th, td { padding: 10px 12px; text-align: left; border-bottom: 1px solid #1d232f; }
  th { color: #8f98a5; font-size: 12px; text-transform: uppercase; letter-spacing: .04em; background: #10141c; }
  tr:last-child td { border-bottom: 0; }
  tbody tr:hover td { background: #10141c; }
  .num { text-align: right; font-variant-numeric: tabular-nums; white-space: nowrap; }
  .rank { color: #8f98a5; width: 72px; font-variant-numeric: tabular-nums; }
  .name { font-weight: 600; overflow-wrap: anywhere; }
  .top1 { color: #f2b84b; }
  .top2 { color: #d7dde5; }
  .top3 { color: #d59a6b; }
  .empty { color: #8f98a5; padding: 22px; text-align: center; }
  .notice { margin-top: 14px; padding: 12px 14px; border: 1px solid #3a3320; background: #17140d; color: #ffcf6e; border-radius: 10px; font-size: 14px; white-space: pre-wrap; }
  .notice[hidden] { display: none; }
  .foot { color: #5f6875; font-size: 12px; margin-top: 16px; }
  a { color: #7fa6ff; }
</style></head>
<body><main>
  <h1>Driftify Leaderboard</h1>
  <div class="sub">Global Driftify scores — switch boards, sort high or low, and check every ranked driver.</div>
  <div class="tabs" id="tabs">
    <button data-board="career" class="active">Total Points</button>
    <button data-board="combo">Highest Combo</button>
    <button data-board="dist">Longest Drift</button>
  </div>
  <div class="bar">
    <button id="sort" class="secondary">Sort: High to Low</button>
    <button id="units" class="secondary" disabled>Units: Feet</button>
    <button id="refresh" class="secondary">Refresh</button>
    <span class="meta" id="meta"></span>
  </div>
  <div class="msg" id="msg"></div>
  <div class="wrap"><table>
    <thead><tr><th class="rank">Rank</th><th>Player</th><th class="num" id="scoreHead">Score</th></tr></thead>
    <tbody id="rows"><tr><td colspan="3" class="empty">Loading leaderboard…</td></tr></tbody>
  </table></div>
  <div class="notice" id="notice" hidden></div>
  <div class="foot">Distance is stored in metres and shown in feet by default. Scores update when players bank a drift.</div>
</main>
<script>
(function () {
  var $ = function (id) { return document.getElementById(id); };
  var state = { board: 'career', dir: 'desc', units: 'ft', entries: [], loading: false };
  var titles = { career: 'Total Points', combo: 'Highest Combo', dist: 'Longest Drift' };
  var FT_PER_M = 3.280839895;
  function esc(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }
  function commas(n) {
    return Math.round(Math.abs(n) || 0).toLocaleString('en-US');
  }
  function fmtScore(board, value) {
    var v = Number(value) || 0;
    if (board === 'dist') {
      if (state.units === 'm') return commas(v) + ' m';
      return commas(v * FT_PER_M) + ' ft';
    }
    return commas(v) + ' pts';
  }
  function paint() {
    var board = state.board;
    var list = state.entries.slice();
    list.sort(function (a, b) {
      var av = Number(a.score) || 0, bv = Number(b.score) || 0;
      if (av !== bv) return state.dir === 'desc' ? bv - av : av - bv;
      return String(a.name || '').localeCompare(String(b.name || ''));
    });
    var rows = $('rows');
    if (state.loading) {
      rows.innerHTML = '<tr><td colspan="3" class="empty">Loading leaderboard…</td></tr>';
      return;
    }
    if (!list.length) {
      rows.innerHTML = '<tr><td colspan="3" class="empty">No scores yet on ' + esc(titles[board]) + '.</td></tr>';
      return;
    }
    rows.innerHTML = list.map(function (e, i) {
      var rank = i + 1;
      var cls = rank === 1 ? ' top1' : rank === 2 ? ' top2' : rank === 3 ? ' top3' : '';
      return '<tr><td class="rank' + cls + '">#' + rank + '</td><td class="name">' + esc(e.name) +
        '</td><td class="num">' + esc(fmtScore(board, e.score)) + '</td></tr>';
    }).join('');
  }
  function syncButtons() {
    Array.prototype.forEach.call(document.querySelectorAll('#tabs button'), function (b) {
      b.className = b.getAttribute('data-board') === state.board ? 'active' : '';
    });
    $('sort').textContent = 'Sort: ' + (state.dir === 'desc' ? 'High to Low' : 'Low to High');
    $('units').textContent = 'Units: ' + (state.units === 'm' ? 'Metres' : 'Feet');
    $('units').disabled = state.board !== 'dist';
    $('scoreHead').textContent = titles[state.board];
  }
  function load() {
    var board = state.board;
    state.loading = true;
    $('msg').textContent = '';
    $('meta').textContent = '';
    paint();
    fetch('/v1/leaderboard?board=' + encodeURIComponent(board) + '&limit=200')
      .then(function (res) { return res.json().then(function (data) { return { ok: res.ok, data: data }; }); })
      .then(function (r) {
        if (board !== state.board) return;
        if (!r.ok || !r.data || r.data.ok === false) throw new Error((r.data && r.data.error) || 'Failed to load leaderboard');
        state.entries = r.data.entries || [];
        state.loading = false;
        var notice = typeof r.data.message === 'string' ? r.data.message : '';
        $('notice').textContent = notice;
        $('notice').hidden = !notice;
        $('meta').textContent = state.entries.length + ' ranked player' + (state.entries.length === 1 ? '' : 's');
        paint();
      })
      .catch(function (err) {
        if (board !== state.board) return;
        state.loading = false;
        state.entries = [];
        $('notice').textContent = '';
        $('notice').hidden = true;
        paint();
        $('msg').textContent = (err && err.message) || String(err);
      });
  }
  $('tabs').addEventListener('click', function (e) {
    var b = e.target.closest('button[data-board]');
    if (!b) return;
    var board = b.getAttribute('data-board');
    if (board === state.board) return;
    state.board = board;
    syncButtons();
    load();
  });
  $('sort').addEventListener('click', function () {
    state.dir = state.dir === 'desc' ? 'asc' : 'desc';
    syncButtons();
    paint();
  });
  $('units').addEventListener('click', function () {
    if (state.board !== 'dist') return;
    state.units = state.units === 'ft' ? 'm' : 'ft';
    syncButtons();
    paint();
  });
  $('refresh').addEventListener('click', load);
  syncButtons();
  load();
})();
</script></body></html>`;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === "OPTIONS") return new Response(null, { headers: CORS });
    try {
      if (url.pathname === "/" || url.pathname === "/v1/health") {
        return json({ ok: true, name: "driftify-leaderboard" });
      }
      if (!env.DB) return jsonError(500, "DB binding missing");
      if (url.pathname === "/admin" || url.pathname === "/admin/") {
        return new Response(ADMIN_PAGE, { headers: { "content-type": "text/html; charset=utf-8", ...CORS } });
      }
      if (url.pathname === "/leaderboard" || url.pathname === "/leaderboard/") {
        return new Response(LEADERBOARD_PAGE, { headers: { "content-type": "text/html; charset=utf-8", ...CORS } });
      }
      if (request.method === "GET" && url.pathname === "/v1/leaderboard") {
        return await handleLeaderboard(request, env, url);
      }
      if (request.method === "POST" && url.pathname === "/v1/submit") {
        return await handleSubmit(request, env);
      }
      if (request.method === "POST" && url.pathname === "/v1/withdraw") {
        return await handleWithdraw(request, env);
      }
      if (url.pathname.startsWith("/v1/admin/")) {
        return await handleAdminApi(request, env, url);
      }
      return jsonError(404, "not found");
    } catch (err) {
      return jsonError(500, err && err.message ? err.message : "internal error");
    }
  },
};
