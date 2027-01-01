# Driftify leaderboard Worker

Cloudflare Worker + D1 backend for the Driftify 0.5.x leaderboard.
Free tier: Workers Free + D1 Free.

## Files

- `worker.js` - the whole Worker: public leaderboard API, score submit,
  auto-created `scores` / `bans` tables, and the `/admin` moderation page.

## Deploy (Cloudflare dashboard)

1. Create a D1 database named `driftify` (Storage & Databases -> D1).
2. Create a Worker named `driftify-leaderboard`
   (Workers & Pages -> Create -> Start with Hello World -> Deploy).
3. Edit code, replace the whole contents with this repo's `worker.js`
   (includes `/v1/withdraw`, `best_dist` and the admin API), Deploy.
4. Settings -> Bindings -> Add -> D1 database:
   variable name `DB`, database `driftify`; Deploy.
5. Settings -> Variables and Secrets -> Add secret:
   `ADMIN_PASSWORD` = the password for the `/admin` page; Deploy.
   Without this secret `/admin` and `/v1/admin/*` return 503.

Check after deploying:

- `GET /v1/health` -> `{"ok":true,"name":"driftify-leaderboard"}`
- `GET /v1/leaderboard?board=career&format=lines` -> lines starting with
  `ok=1`
- `GET /admin` -> password page; enter the secret to list/search players and
  Ban / Unban. Banned players disappear from all boards and `/v1/submit`
  returns HTTP 403 `{"ok":false,"banned":true}`.
- `GET /leaderboard` -> public standings page (also linked from `/admin`).

No manual SQL step: on the first request the Worker creates the `scores` and
`bans` tables (`CREATE TABLE IF NOT EXISTS`) and adds `best_dist` to an older
`scores` table.

The default Worker URL used by the mod is:

```text
https://driftify-leaderboard.driftify.workers.dev
```

Override it for local testing with the `DRIFTIFY_LB_URL` environment variable
on the game process (for example `http://127.0.0.1:8787`).

## API

### Public

- `GET /leaderboard` - public browser page listing all ranked players:
  tabs for **Total Points / Highest Combo / Longest Drift**, **Sort: High to
  Low / Low to High**, feet/metres toggle for Longest Drift and Refresh.
  Requests up to `limit=200` from `/v1/leaderboard`.
- `GET /v1/health` -> `{"ok":true,"name":"driftify-leaderboard"}`
- `GET /v1/leaderboard?board=combo|career|dist&limit=10&player_id=p_...`
  - JSON (default) or plain lines with `&format=lines` (used by the plugin).
  - Both include the current scoring **season** (`season` in JSON / `season=<n>`
    line in `format=lines`; starts at 1). When the admin resets the leaderboard
    the season increments and every client resets its local stats (Club points,
    rank, best combo, best distance) on its next leaderboard response. Clients
    probe the leaderboard once at start and every 60 s while the Club tab is
    closed so a reset reaches everyone.
  - `limit` is capped at 200 (the browser page asks for 200).
  - Public JSON entries / `you` omit the anonymous `player_id`; only the
    password-protected admin API returns player IDs.
  - Both JSON and `format=lines` include the admin **custom message**
    (`"message":"..."` / `message=...`) shown at the bottom of the in-game
    leaderboard panel and the public `/leaderboard` page.
  - Boards: `career` = total Drift Points, `combo` = highest single banked
    combo, `dist` = longest single drift (metres, stored canonically).
  - Banned players are excluded and get `banned=1` / `banned:true`; their
    `you` entry is omitted.
- `POST /v1/submit`
  ```json
  {"player_id":"p_...","name":"Driver","combo":1200,"career":54000,
   "best_dist":118.7,"car":"Cypher","avg_angle":42.0,"mult":3.0}
  ```
  Upserts the player's maxima (`best_combo`, `career`, `best_dist`).
  A banned player gets HTTP 403 `{"ok":false,"banned":true}`.
- `POST /v1/withdraw` `{ "player_id": "p_..." }` removes the player's score row
  (used by Opt out of leaderboard).

### Admin

All admin API calls need the `X-Admin-Key` header equal to the
`ADMIN_PASSWORD` Worker secret.

- `GET /admin` - browser page: enter password, search players, Ban / Unban,
  and **Reset leaderboard** (confirmation modal; deletes every score row while
  keeping bans). Also has a custom message field + **Save message** button
  (blank clears it; max 200 chars) shown at the bottom of the in-game panel
  and public page.
- `GET /v1/admin/players?q=...` - list/search players with banned status.
- `POST /v1/admin/ban` `{ "player_id": "p_...", "reason": "..." }`
- `POST /v1/admin/unban` `{ "player_id": "p_..." }`
- `POST /v1/admin/reset` `{ "confirm": "RESET" }` - starts a new scoring
  **season**: archives the current `scores` rows into the `history` table
  (stamped with the ended season number), deletes all rows from `scores` (all
  three boards) and increments the `season` setting. `bans` are kept. Clients
  reset their local stats when they see the new season. Returns
  `{ ok, reset, deleted, season }`. Missing/wrong confirmation returns HTTP 400.
- `GET /v1/admin/message` / `POST /v1/admin/message` `{ "message": "..." }` -
  read/save the custom leaderboard message (stored in the `settings` table,
  created automatically; blank clears it, trimmed to 200 chars).

Banning is best-effort: a player who deletes their local `driftify_lb_v1`
storage gets a new anonymous player id.

## Local mock for plugin tests

The plugin can be pointed at any HTTP server via `DRIFTIFY_LB_URL`; see
`scripts/lib/drift/leaderboard.luau` and the temp mock server used during
development.
