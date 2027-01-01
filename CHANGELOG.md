# Driftify — Changelog

All notable changes to **Driftify** (GTA VI 1.0.2.1, stock VISE 1.2.x).
Official mod version: **0.6.2**.

**v0.6.2 lists changes since v0.6.0. v0.6.0 lists every change since v0.5.1.**
Older history up to and including v0.5.1 is kept below and in
`CHANGELOG-full-history.md` in the source tree.

---

## 2027-01-01 - v0.6.2 (changes since v0.6.0)

### Added

- **Startup "Drift scoring & HUD" question:** after the leaderboard opt-in/out
  prompt on the first F5 open, asks whether to enable drift scoring. **Yes**
  turns on drift scoring, speedometer, drift meter, full drift HUD, tyre heat
  and trick bonuses; assists and drivetrain extras stay untouched. **No**
  keeps those off. Choice saved in `driftify_cfg_v2` (`scoring_setup_decided`).
- **One-time defaults migration:** saves from the all-OFF 0.6.0 build get
  drift scoring, speedometer, drift meter, full drift HUD, trick bonuses and
  tyre heat enabled once (`options_on_v3`), then see the startup question.

### Changed

- **Default options:** drift scoring, speedometer, drift meter, full drift
  HUD, trick bonuses and tyre heat now spawn ON; driving assists, Shift Lock,
  Reverse Only, Debug logging and custom drivetrain still spawn OFF; all
  default prices remain $0.
- **Options menu sync:** rows now reflect the loaded config on startup and on
  open instead of showing compile-time defaults.
- **Disable all extras** no longer clears the Trick bonuses preference, so
  re-enabling scoring restores trick popups.

### Fixed

- **Score card / trick popups missing after Disable all extras:**
  `tricks_enabled` is preserved and restored by the migration; scoring and
  trick HUDs show when scoring is on.
- **Per-file limit:** moved the Diagnostics self-test into
  `scripts/lib/drift/selftest.luau`; `driftify.luau` stays under VISE's
  262,144-byte per-file limit.
- `vise.mod.json` version **0.6.2**.

---

## 2027-01-01 - v0.6.0 (changes since v0.5.1)

### Added

- **Drift Coast (`scripts/lib/drift/coast.luau`):** throttle-lift carry,
  tuned per car (`driftify_coast_v1`). Lifting off the gas mid-drift holds a
  short near-zero engine-braking freewheel (default 0.6 s carry, power floor
  0.0) so the rear tyres stay loose instead of gripping up and ending the
  slide, plus an optional rear-looseness factor (default 0.90) applied to the
  car's rear grip targets through the same grip pipeline as tyre heat.
  F5 > Drift Assists > Drift Coast submenu: Drift Coast ON/OFF, Carry time,
  Coast power, Rear looseness (tunes the current car). NEW: along with every
  other optional extra, Drift Coast spawns OFF by default.
- **Global leaderboard (plugin 0.3.6+, `drift/leaderboard.luau`,
  `leaderboard-worker/`):**
  - **Right-edge panel** while the Club tab is open: board title, your rank +
    score, LIVE/CACHED/OFFLINE status, top 10 rows, your row highlighted, and
    a NOTICE footer for the admin message (Direct2D `CardStyle::Leaderboard`).
  - **Three boards:** Total Points (career), Highest Combo (combo) and Longest
    Drift (dist, stored in metres, shown in feet by default or metres).
  - **Startup opt-in:** Join (username, 1-16 chars, via in-menu keyboard) or
    No thanks - stay private. Usernames are public, fixed once chosen and
    cannot be changed (including after opting out and back in). Saved in
    `driftify_lb_v1`.
  - **Club > Leaderboard submenu:** Status, Board, Distance units, Display
    name (read-only), Opt out of leaderboard / Opt back in / Join, Refresh
    now. Opting out deletes your row on the Worker (`/v1/withdraw`); opting
    back in resubmits with the same locked name without reopening the
    keyboard. Banned player ids see `BANNED FROM LEADERBOARD` and submissions
    are rejected (HTTP 403).
  - **Cadence:** fetch on Club open, right after each bank, every ~5 s while
    Club is open, plus manual refresh; last snapshot per board cached in
    `driftify_lb_cache_v1` (12 s timeout, offline/cached status).
  - **Plugin networking:** background WinHTTP worker thread with `lb_id`,
    `lb_get`, `lb_poll`, `lb_submit`, `lb_withdraw` RPCs against
    `https://driftify-leaderboard.driftify.workers.dev` (`DRIFTIFY_LB_URL`
    overrides), plain line-format responses (no JSON parsing in C++).
  - **Worker + D1 (`leaderboard-worker/worker.js`, `README.md`):**
    auto-creates `scores`, `bans`, `settings` and `history`. `/v1/health`,
    `/v1/leaderboard` (JSON or `format=lines`; `limit` up to 200), `/v1/submit`,
    `/v1/withdraw`. Admin API/page (`/admin`, `ADMIN_PASSWORD` secret via
    `X-Admin-Key`): player search, ban/unban, custom message
    (`GET/POST /v1/admin/message`, max 200 chars, shown as the leaderboard
    NOTICE in-game and on the public page) and leaderboard reset. Public
    standings page `/leaderboard` (all ranked players, board tabs,
    High/Low sort, feet/metres toggle).
- **Leaderboard seasons / reset:** `/admin` > Reset leaderboard archives the
  finished season's scores into `history`, clears the live board and bumps the
  server `season`. The season is backend-only and never shown in game. Clients
  read it from every leaderboard response (plus a 60 s background probe and
  startup probe); when it changes, the client clears its local Club stats
  (points, rank, best combo, earned), best distance and cached boards and
  logs `LEADERBOARD reset` so stale totals are never re-submitted. Submits
  carry the client's season; the Worker rejects outdated clients with HTTP
  409 (`stale`).
- **Leaderboard scoring lock:** while opted in to the leaderboard, scoring is
  forced to the full standard ("Balanced") config (`SC.defaults`, every
  scalar tunable) and the Scoring menu rows are disabled/locked; personal
  tuning is restored on opt-out. This keeps Total Points and Highest Combo
  comparable across players.
- **Reverse drifting (Scoring):** travelling backwards in reverse gear
  (`gear 0` + velocity opposite the nose) while sliding is scored on the slide
  angle relative to the direction of travel (`180 - slip`). New Scoring
  toggle **Reverse drifting**, slider **Reverse drift mult** (default x1.00),
  and its own lower speed gate (`reverse_min_speed`, 3 m/s) because lot-speed
  reverse drifts could never reach the normal 6 m/s gate. Reverse drifts pay
  no spin / manji / donut tricks; the drift scores as the REVERSE trick family
  for transitions (below).
- **Transitions:** chaining two different trick families inside one combo
  within 2.5 s pays a **TRANSITION** bonus (default 200). Families: SPIN,
  REVERSE (reverse drift scoring), MANJI, DONUT. Examples: a 180 spin caught
  into a reverse drift = `TRANSITION SPIN>REVERSE` and the reverse drift keeps
  scoring; a reverse drift flicked into a spin = `TRANSITION REVERSE>SPIN`;
  `MANJI>SPIN` and `SPIN>MANJI`. New Scoring slider **Transition bonus**.
- **Fail conditions (live combo can now FAIL):** when a drift fails, the
  points are lost (never banked), a **DRIFT FAILED** banner names the reason
  (CRASHED / SPUN OUT) for 2.5 s, the status line shows it, and the log prints
  `DRIFT FAILED reason=... ... lost=... pts dist=...m`; scoring is locked for
  `crash_lock` (1.2 s) and all trick/spin state is cleared.
  - **Crash:** works under god mode (Kerosene auto-repair / indestructible
    vehicles) because it no longer relies on health loss: on a new contact,
    a 3D velocity-vector change `dv` >= `crash_speed_drop` (default 3.0 m/s,
    two-way against the previous sample) or a scalar speed drop >= that
    counts as a hard impact. Health drop (8 pts) remains as an extra signal.
    Light scrapes without a real velocity change are ignored.
  - **Spinout:** the car rotated past `spinout_slip` (90 deg) and did not
    recover - still deep while slow (below `spinout_speed`, 3 m/s) AND no
    longer rotating (`|yaw| < spinout_yaw`, 35 deg/s) - held for
    `spinout_hold` (0.3 s). A car that keeps rotating at low speed (the
    rolling-back hold between the two halves of a 360) and reverse drifts never
    fail as spinouts; at low speed an active spin episode stops shielding the
    driver once rotation stops, so a stalled low-speed spin fails right away
    instead of waiting out the 2 s spin pause.
  - New Scoring sliders: **Crash speed delta**, **Spinout angle**,
    **Spinout speed**, **Spinout hold**.
- **Debug logging toggle (Options):** gates the detailed WRITE/STOCK field
  dumps and drift-gear diagnostics. OFF by default.
- **Options > Diagnostics > Run self-test:** one button runs 13 side-effect-free
  checks and fills the Diagnostics rows with PASS / FAIL / SKIP (the selected
  row's description line carries the detail): Core plugin ping + version,
  handling read (all 24 fields Driftify writes), handling write (same-value
  `fBrakeForce` round-trip through `set` and `set_many`), Suspension (the four
  per-axle fields), Drivetrain (`drive_layout` re-applying the car's current
  mode), Gearbox (`gear` RPC), Kerosene (`kero` RPC), Game natives (PAD input +
  entity velocity/forward), Storage (`vise.storage` round-trip), Modules (all
  14 Luau modules loaded), Mod Shop (42 registered parts), Leaderboard (client
  + `lb_id` RPC) and Scoring (standard config + multiplier math). Car-dependent
  checks show SKIP when not in a vehicle. Results are logged as
  `SELFTEST PASS|FAIL|SKIP <check>: <detail>` plus a summary line, the action
  badge shows `OK n/n` or `FAIL n/n`, and a **SELF-TEST n/n passed** notice card
  is shown for 10 s after closing the menu.
- **Teleport controller bindings:** **Set checkpoint pad** and **Return
  checkpoint pad** cycle through 18 two-button combos (LB/RB + D-pad,
  LB/RB + face buttons, LS+RS); combos already used by the menu/tune
  shortcuts are skipped and the other checkpoint's combo is excluded. Saved
  with the teleport data (`driftify_teleport_v1`); **Clear checkpoint keys**
  now clears keyboard and controller bindings.
- **New scoring/assist sliders:** Trick full-speed (25 m/s) and Trick min
  scale (0.30) for speed-scaled tricks; Manji min slide, Manji slip, Manji
  max slip; Spin tolerance, Spin low-speed hold, Spin reversal; Transition
  bonus; Reverse drift mult. Also **Drift gear control** (Off / Hold / Smart),
  **Throttle assist** (Off / Progressive / Progressive + slope),
  **Engine-brake softening** and **Anti-Spin Guard** (Off / Soft / Medium /
  Strong) rows with plain-language descriptions.
- **New Luau modules:** `drift/coast.luau` (Drift Coast),
  `drift/leaderboard.luau` (leaderboard client, Club submenu, startup opt-in,
  season handling, scoring lock) and `drift/d2d_ui.luau` (the Direct2D
  side-menu + input layer moved out of the entry script to keep
  `driftify.luau` under VISE's 262,144-byte source limit).

### Changed

- **All optional extras now spawn OFF by default** (fresh config / fresh
  installs): Drift scoring, Speedometer HUD, Drift meter, Full drift HUD,
  Debug logging, Tyre heat model, Custom drivetrain (Stock gearbox),
  Throttle assist, Engine-brake softening, Anti-Spin Guard, Drift gear
  control, Drift Coast, Shift Lock and Reverse Only. This is the same state as
  Options > **Disable all extras**. Auto-apply on entry and Sticky upgrades
  keep their previous defaults (ON). Existing saves keep their saved values.
- **All default prices are free ($0):** every upgrade base price (Drift Kit,
  Drift Suspension, Engine Power, Take-Off Acceleration, Top Speed, Brake
  Force, Handbrake Force, Steering Lock, Brake Bias, Reinforced Chassis,
  Launch Grip, High-Speed Grip, Front Grip, Rear Grip), the Grip Balance,
  Drivetrain Swap and Reverse Only unlocks, and the Mod Shop manifest prices
  now default to $0 (tier II/III also $0). Prices are still editable on the
  Tune > Prices tab; `tools/gen_modshop_manifest.js` regenerates the 42-part
  manifest (labels updated, prices 0).
- **Upgrade renames + description pass:** Low-Speed Traction is now **Launch
  Grip** (Launch Wheelspin slider), High-Speed Traction is now **High-Speed
  Grip**; Drift Suspension, Brake Bias, Steering Lock and the assist/scoring
  rows got plain-language descriptions.
- **Scoring rework (tricks / tuning):**
  - **Speed-scaled trick bonuses:** tricks pay `trick_min_scale` (x0.30) at or
    below `min_speed` and the full bonus at `trick_full_speed` (25 m/s), so a
    slow parking-lot trick cannot pay full price.
  - **Manji:** needs a committed 3.0 m slide in the new direction (was 1.2 m),
    12 deg direction hysteresis, and a new **Anti-spin guard** (`manji_max_slip`,
    90 deg): a slide side that went deeper than this was a spin, not a manji,
    so a 360 is never paid out as multiple manjis. Manji is locked out while a
    spin episode with real sweep is in progress.
  - **Spins (180/360/540/720):** the signed slip-sweep tracker was rebuilt.
    A dip below `spin_min_speed` (4 m/s) now PAUSES the episode (grace clock
    frozen, sweep still counted while rotating) for up to `spin_pause_max`
    (2.0 s) instead of wiping it; the episode expires after `spin_grace`
    (1.6 s) without rotation at speed or a full pause expiry. Completion
    tolerance `spin_tol` (20 deg) means a real 360 pays at 340 deg (180 at
    160 deg). The reversal guard is cumulative (`spin_reverse_deg`, 6 deg,
    only at speed and never in reverse drift) and a rotation direction flip
    restarts the sweep instead of letting old progress distort it.
  - **Reverse gear no longer ends a spin:** the back half of a 360 is
    travelled backwards while the gearbox reads 0. Reverse mode now engages
    only after the reverse condition holds `rev_hold` (0.3 s) with the spin no
    longer rotating, so the spin keeps its full sweep, `180 -> reverse drift ->
    180` still totals a 360, and the reverse drift itself scores as its own
    transition. A settling reverse slide legitimately subtracts from the sweep.
  - **Donut** bonus 300 -> 200 per revolution.
  - **Spin / reverse diagnostics:** `SPIN START acc=... speed=... slip=...`,
    `SPIN RESET reason=low_speed|grace|reversal acc=...`,
    `REVERSE on/off speed=... slip=...` log lines.
- **Menu / HUD labels:** leaderboard pane added to the `driftify:hud`
  view-model (`hud.luau`); menu wording simplified throughout (Anti-Spin
  Guard, Throttle assist, Drift Coast, etc.).
- **Plugin 0.3.4 -> 0.3.9:** suspension fix (0.3.5), leaderboard WinHTTP
  worker + line responses + overlay leaderboard pane / NOTICE footer (0.3.6),
  season in leaderboard responses (`season=...`), `lb_poll` / `lb_submit`
  carry it (0.3.7). **0.3.8:** event payloads (`driftify:rpc`, `driftify:ui`,
  `driftify:hud`) are copied with the SEH-guarded memcpy after a pointer/size
  sanity check, so an invalid payload view delivered by the event bus (seen on
  VISE 1.2.5, data pointer -1) is dropped and logged instead of crashing inside
  memcpy; `core_call` in the script tolerates up to 7 dropped RPCs in a row
  before disabling the bridge. **0.3.9:** all guarded reads/writes and event
  view checks reject implausible pointers (below 0x10000 or at/above
  0x0000800000000000 - Windows user mode never maps the upper half) BEFORE the
  memcpy, so the sentinel `-1` views VISE 1.2.5 delivers no longer raise a
  first-chance access violation (VISE logged each one as `unhandled exception
  ... driftify-core.asi+0x4DFEA ... reading 0xFFFFFFFFFFFFFFFF`, flooding
  `vise.log` with thousands of lines while Driftify kept working). Also adds
  a vectored-exception crash logger (faulting RIP, module-relative stack return
  addresses, last RPC op) installed at plugin init and removed at shutdown.
- **`kick.luau` / `coast.luau`:** `Kick.set_shift_lock(on)` and
  `Coast.set_all_enabled(on)` helpers for Disable all extras; Drift Coast's
  default enabled flag is persisted.
- **`driftify.luau`:** entry moved to the `@/drift/d2d_ui` module; new
  `scoring_enabled` option (saved in config) so scoring can be switched off
  without touching tiers; old global Grip Balance key cleanup; Drift Coast
  rear looseness re-applied on enter/exit; `vise.mod.json` version **0.6.0**.
- **Options > Disable all extras (top of Options):** two-step confirmed
  action that turns off scoring/tricks, throttle / engine-brake / anti-spin
  assists, HUD cards, debug logging, tyre heat, custom drivetrain (Driftify
  Auto/Manual -> Stock), Reverse Only, Shift Lock and Drift Coast, updating
  the saved config and menu rows in place. Upgrades, sliders, drivetrain swap
  and the menus stay usable.
- **Club rank ladder retuned** (fewer total points needed, gentler rewards):
  Sideways Seedling 100k -> 25k pts (reward $20k -> $15k), Smoke Sprout
  250k -> 75k ($50k -> $35k), Apex Alchemist 500k -> 200k ($100k -> $80k),
  Clutch-Kick Virtuoso 1M -> 500k ($500k -> $175k), The Slide Sovereign
  2.5M -> 1M ($1M -> $300k).

### Fixed

- **Drift Suspension fixed and re-enabled (plugin 0.3.5):** the plugin now
  resolves the live `SuspensionHandlingData` container (`0xC746F5ED`) whose
  `+0x08` array holds one `SuspensionInfo` block (`0xBDAF2DC0`) per axle
  (supporting `{ptr,count,cap}` / `{count,cap,ptr}` and inline layouts) and
  falls back to the direct `0xBDAF2DC0` key; damping / ride height / anti-roll
  are read and written on both axle blocks. The BROKEN state is removed from
  the Drift tab, F6 Sliders, Mod Shop and profiles; re-asserted at 4 Hz.
  Stock captures are re-keyed to `driftify_stock_v6` so suspension stock
  values are re-read.
- **Crash detection under god mode** (Kerosene auto-repair / indestructible
  cars): velocity-vector delta on contact now fails the drift (see Fail
  conditions); default `crash_speed_drop` lowered to 3.0 m/s so parking-lot
  impacts register.
- **360s / 180s not detected:** fixed the low-speed reset, reverse-gear reset,
  reversal-guard cancel, the spinout false positive at speed and the "360 as
  multiple manjis" bug (see Changed / Added above).
- **Reverse drift not picked up at lot speeds:** own 3 m/s speed gate, and
  reverse mode no longer steals in-progress spins.
- **Tyre heat cooling:** the rolling baseline heat now scales with speed, so
  parked / slow tyres cool toward ambient instead of being held hot by the
  old constant baseline; throttle / handbrake / slide heat (burnouts) is
  unchanged.
- **Leaderboard after admin reset:** stale local stats are reset on the
  season bump and outdated clients cannot submit (HTTP 409).
- **Manual transmission is now fully manual:** removed the "safety" auto
  upshift at the rev limit and the auto downshift below 1000 rpm that made
  Manual feel automatic (the car bounces off the limiter or lugs if you leave
  it in the wrong gear; only E / Q or D-pad Up / Down shift). Shift presses are
  latched every frame (`DRIVE.poll_inputs`) so the 20 Hz `DRIVE.update` poll no
  longer misses quick taps (previously it took a couple of presses to
  upshift), and the low-speed / launch branch no longer resets the 0.15 s
  shift cooldown on every tick while rolling slowly or stationary.
- **Clutch Kick works through the assists:** the kick multiplier used to be
  multiplied into the throttle trim / Anti-Spin Guard cut (so while drifting
  with the guard at 0.05-0.25x the 1.75x kick was nearly invisible). The kick
  now overrides the trim for its 0.55 s window (power = base x kick, peak
  **2.0x**, was 1.75x). Adds a top-centre **CLUTCH KICK** popup (and **SHIFT
  LOCK**) via the trick popup - independent of the drift meter HUD - plus
  `CLUTCH KICK power=... base=... km=...` log lines, and `THR WRITE` log lines
  now also show when Options > Debug logging is ON.
- **Spinout stricter at low speed:** `spinout_speed` 2 -> 3 m/s, `spinout_yaw`
  25 -> 35 deg/s, `spinout_hold` 0.4 -> 0.3 s (see Fail conditions).
- **VISE 1.2.5 first-chance exception log spam (plugin 0.3.9):** the sentinel
  event views no longer raise access violations, so `vise.log` is no longer
  flooded with `unhandled exception ... driftify-core.asi+0x4DFEA` lines.

### Known issues

- **In-game Mod Shop page does not work:** the Driftify tab / option does not
  appear in the game's Mod Shop, so upgrades cannot be bought there. VISE
  still registers all 42 Driftify parts (`MODSHOP status=ready available=true
  registered=42 driftify_installed=42`) and the Diagnostics self-test's "Mod
  Shop" check only verifies that registration, not the shop page UI. Buy
  upgrades from the F5 menu (Drift / Handling tabs); the F6 Tune > Prices tab
  edits prices for the same catalog and wallet.
- **VISE 1.2.5 event-bus sentinel pointers:** VISE 1.2.5 delivers some event
  views with an invalid data pointer (-1). Plugin 0.3.9 rejects those pointers
  before copying (no exception, no log spam) and 0.3.8+ guarded copies are
  still the fallback; if a future VISE change breaks the event bridge the
  mod's plugin RPCs can stop answering until the game is restarted. Prefer a
  full game restart after updating scripts or the plugin instead of hot
  reloading.
- **Existing saves keep their values:** the "all extras OFF / free prices"
  defaults apply to fresh installs/configs; older saves keep their saved
  options and edited prices (Options > Disable all extras; Prices tab > Set
  all prices free).

---

## 2026-12-31 - v0.5.1

### Changed

- **Interactive installer (`Install-Driftify.bat` / `.ps1`):**
  - Auto-detects **Vodka Continued** and **LarpMoreBetter (LMB, v0.9.x root
    and legacy `bin`)**, resolves each to its VISE root, and lists runner,
    path and detected VISE version.
  - Shows a menu instead of silently installing into every detected runner:
    a target number installs only there; **[F] Find another folder...** opens
    a folder picker (with typed-path fallback) for an unrecognized runner and
    accepts the runner folder or a direct VISE subfolder such as `bin`;
    **[A]** installs to all detected runners; **[Q]** quits. With no detected
    runner it goes straight to the Find Folder prompt.
  - **NOTE shown at the start of the installer (and in its header): VISE must
    already be installed in the selected folder** (`vise_core.dll` and
    `plugins\vise-luau.asi` are required; Driftify only copies
    `packages\driftify\` and never installs or bundles VISE). Invalid or
    outdated VISE folders are explained and refused unless the user confirms
    or passes `-Force`.
  - Keeps non-interactive `-TargetDir <vise-root>`, `-NoVodka`, `-NoLmb`,
    `-Force`; adds `-All`. `Install-Driftify.bat` now launches PowerShell with
    `-STA` so the folder picker works reliably. Existing backup, legacy
    flat-file cleanup and package copy behavior is unchanged.

---

## 2026-12-31 - v0.5.0 (changes since v0.4.0) - Drivetrain swap fix + Steering Lock + Drift Suspension (BROKEN) + Brake Bias + Tyre Heat + Clutch Kick/Shift Lock + WIP fixes

### Added

- **Drift tab layout (F5 > Drift):** Handbrake Force, Steering Lock, Drift
  Suspension, Brake Bias and Reinforced Chassis tier rows moved from Handling
  to the Drift tab (Engine Power, Take-Off Acceleration, Top Speed, Brake
  Force and the Traction submenu stay in Handling).
- **Drift Suspension marked BROKEN and disabled:** its F5 row and F6 slider
  are greyed out and carry a BROKEN badge/[BROKEN] label; disabled rows are
  skipped by menu navigation (not selectable). `Susp.plan`/`Susp.apply` now
  only touch `fBrakeBias`, so every apply skips the 4 suspension fields and
  reports no failures; saved suspension tiers/sliders stay on disk but
  inactive until the plugin block lookup is fixed.
- **Clutch Kick button + Shift Lock (F5 > Transmission submenu,
  `drift/kick.luau`).**
  - Clutch Kick: bindable key (default `C`, cycles) + pad (default None) that
    dumps a brief torque surge through the throttle controller's power write:
    `fCheatPowerIncrease = base x trim x km`, km = 1.75 at press decaying to
    1.0 over 0.55 s (1.0 s cooldown). Works in any mode, also from standstill.
    `Throttle.tech = Kick` is wired in the entry script; `throttle.luau` adds
    the `km` multiplier and `status.kick` / `status.lock` flags.
  - Shift Lock toggle (default OFF): in Manual mode, high-speed downshifts
    (speed >= 7 m/s) are allowed up to 1.25x the rev limit and bite the rear
    tyres for 0.28 s via `VEHICLE::SET_VEHICLE_HANDBRAKE` (control input
    modifier on C0C, re-asserted at 20 Hz then cleared; 0.5 s cooldown).
    Released on expiry, leave, vehicle switch and toggle-off. Hooks:
    `Kick.force_rev_ok` in the Manual downshift guard and
    `Kick.on_downshift` on the Manual downshift branch of `DRIVE.update`.
  - HUD: the drift card ASSIST line adds `KICK` / `SHIFT LOCK`
    (`drift/hud.luau` `assist_text`).
  - Bindings/toggle saved separately in `driftify_kick_v1`; module-owned rows
    appended to the Transmission menu (`Kick.rows(UI)` -> `trans.rows`).

- **Tyre heat model (Options > Tyre heat model, OFF by default - enable to use).**
  New `drift/heat.luau`: four wheel temps (FL/FR/RL/RR, deg C) start cold
  (45 C); rear heat comes from wheelspin, handbrake and sliding, front heat
  from lateral load and braking, airflow (speed) cools them. Grip factor per
  axle: 0.90 at ambient rising to 1.0 at 70 C, 1.0 between 70-100 C, fading to
  0.84 (greasy) by 135 C. `Heat.apply` scales the car's profile tyre targets
  (`fTyreFrictionFront/Rear` + the six grip-cap fields) on top of tiers and
  sliders, writes only differing fields when a factor moves by >= 0.004, and
  restores the unheated base on leaving the car (`Heat.leave`, needed for
  sticky handling). The toggle is saved separately (`driftify_heat_v1`).
  `driftify_scoring` now records throttle/brake/handbrake/steer on every
  sample (also below driving speed) for the heat model.
- **TYRES HUD card** (plugin overlay, bottom-right above the speedometer):
  state label (COLD / WARMING / OPTIMAL / HOT / GREASY), four wheel columns
  with integer deg C, temperature colour (blue cold, green optimal, amber hot,
  red greasy) and 20-140 C bars. `HUD.sync` moved into `drift/hud.luau` and now
  emits the `tyres` card in the `driftify:hud` view-model; the overlay parses
  `wheels[4]` and adds a fifth HUD pane (`CardStyle::Tyres`).

- **Steering Lock upgrade (Drift tab + Mod Shop, F5/F6 slider).**
  `fSteeringLock` (drive block `0xEDF48412 + 0x08`, plugin field, clamp 0-2 rad)
  x1.10 / x1.20 / x1.30 tiers (base $2,000), per-car slider x0.50 up to the
  per-car ceiling, stock capture/migration. The game's Drift Setup item raises
  steering lock itself, so the upgrade multiplies the car's current game base
  and stacks on that raise; the stock base is re-adopted whenever Drift Setup is
  added/removed, and a 4 Hz re-assert keeps the multiplier applied across
  handling rebuilds.
- **Drift Suspension upgrade (Drift tab + Mod Shop, F5/F6 slider) - BROKEN in 0.5.0.**
  Intended: `fSuspensionCompDamp` / `fSuspensionReboundDamp` /
  `fAntiRollBarForce` x1.15 / 1.30 / 1.50 tiers (base $2,500) and
  `fSuspensionRaise` drops 0.015 / 0.030 / 0.050 m (lower ride height);
  per-car slider `susp_mult` x0.50... The 4 fields live in the suspension
  handling block (PSIN class `0xBDAF2DC0`, descriptor global `0x06C3C4F8`),
  but the block is not found in the live handling map (every apply reported
  4 failed). In 0.5.0 it is marked **BROKEN**: the F5 row and F6 slider are
  greyed out and not selectable, and the fields are no longer planned or
  written, so applies no longer fail. Saved tiers/sliders are kept inactive
  until the block lookup is fixed.
- **Brake Bias upgrade (Drift tab + Mod Shop, F5/F6 slider).**
  `fBrakeBias` (drive block `0xEDF48412 + 0xB8`) x0.92 / 0.84 / 0.76 tiers
  (base $1,500): more rear trail-brake rotation. Per-car slider
  `brake_bias_mult` x0.50.. (dyn max = 1.0 / stock bias). Cars whose captured
  stock bias is 0 tune from a 0.55 base and restore the captured 0 at 1.0x.
- Stock migration now backfills every newer field (`fBrakeBias`, the 4
  suspension fields, plus the earlier Handbrake/Steering Lock fields) into
  existing saved stock captures via `drift\susp.luau`.
- Mod Shop manifest regenerated: **42 parts** (Steering Lock, Drift Suspension
  and Brake Bias I-III added since v0.4.0).
- New Luau modules `drift\fields.luau` (field lists), `drift\drive.luau`
  (Drivetrain helpers), `drift\steer.luau` (Steering Lock helper),
  `drift\susp.luau` (Drift Suspension + Brake Bias + stock backfill),
  `drift\heat.luau` (tyre heat model + toggle row), `drift\hud.luau` (HUD
  payload emit moved here), `drift\kick.luau` (Clutch Kick + Shift Lock),
  `drift\profile.luau` (handling profile builder moved out of the entry
  script) and `drift\summary.luau` (APPLY log summary) to keep the entry
  script under VISE's 262,144-byte source limit (entry now 257,705 B,
  4,439 B headroom).

### Fixed

- **Controller menu double presses:** D2D menu polling and the menu-shortcut
  combos (`UI.input.combo`) now debounce pad release (2-3 polls) before a
  press can fire again, so one physical controller press no longer fires two
  moves/toggles. Keyboard input keeps its immediate release/edge behaviour.
- **Reverse Only / Reverse delay (WIP item).**
  - Reverse input detection is now analog-aware: `PAD::GET_CONTROL_NORMAL`
    > 0.12 also counts alongside `PAD::IS_CONTROL_PRESSED` for the brake /
    reverse hashes, so a light trigger or stick pull engages at once.
  - While reverse is held the gear-range clamp (`_SET_VEHICLE_MAXIMUM_AND_
    MINIMUM_GEAR(0, 0)`, which clamps current and next gear to 0) is
    re-asserted every 0.5 s instead of every 5 s, so the gearbox cannot drift
    out of the reverse clamp during a hold; release still restores the range
    immediately (stock range in Stock Auto, 1..0 in Driftify Auto/Manual).
  - Labels cleaned: Reverse Only / Reverse delay no longer carry WIP text;
    slider is honestly documented as 0.00-5.00 s.
- **Take-Off Acceleration / Top Speed final drive (WIP item).**
  - The final drive written by `apply_profile` is now computed from the
    requested top-speed pct: `(stock x Take-Off) / (1 + pct/100)` instead of
    the prefetched `fMaxSpeedScale` (which was read before the
    `MODIFY_VEHICLE_TOP_SPEED` native call, so Top Speed tier changes and
    resets wrote a stale divisor, e.g. Reset left the final drive at
    stock/1.25). The `fMaxSpeedScale` prefetch was removed.
  - Stock Auto now runs the plugin final-drive watcher at 4 Hz via the cheap
    `gear` RPC whenever a Take-Off / Top Speed target is armed, independent of
    the speedometer being shown (previously the watcher only ran while the
    speedo or a custom mode polled `gear`).
  - Take-Off Acceleration labels and descriptions no longer carry WIP text.
- **Kerosene drivetrain hand-off (WIP item).**
  - State polling raised from 1 Hz to 4 Hz (`DRIVE.kero.poll` >= 0.25 s) so
    pause/resume hand-off is quick.
  - A transient `kero` RPC failure now keeps the last known state instead of
    resetting to "not active" (which could have handed the gearbox back to
    Driftify while Kerosene still owned it).
  - While Kerosene's Drivetrain & Sound is active, Driftify's plugin
    final-drive watcher is suspended (`fd_arm(veh, nil)` on the hand-off and on
    entering a car with Kerosene active) and re-armed with the car's
    `FD.target` when Kerosene turns off.
  - Options row renamed to "Kerosene drivetrain" (no WIP tag).

- **Drivetrain swap now changes the driven wheels (RWD / AWD / FWD), live.**
  GTA VI picks the driven wheels per wheel, not from `fDriveBiasFront` alone:
  a wheel drives when bit `0x10` of `CWheel+0x1198` is set and its drive-data
  weight (`*(CWheel+0x1188) + 0x04`) is above 0, and the game derives the
  per-frame drive share from those weights. `driftify-core` now keeps the stock
  baseline per car and writes those weights/flags alongside `fDriveBiasFront`
  (`drive_layout` RPC: 0 stock, 1 AWD, 2 RWD, 3 FWD), restoring the previous
  car/stock values on vehicle switches, reset or revert. An AWD car switched to
  RWD stops driving the front wheels immediately, without re-entering the car.
  The Drivetrain menu rows no longer carry the WIP label.

### Optimized / polished (review pass)

- **TYRES card redraw cost:** displayed temps are bucketed to 2 C and
  refreshed at most 4 times/s (state/visibility changes apply at once), so the
  overlay pane no longer redraws for every degree while the tyres heat up
  (about 52-57 redraws in a 20 s drift instead of ~73+ with per-degree
  redraws). The card now sits bottom-right when the speedometer is hidden
  (previously it kept the gap where the speedo would be).
- **Heat model OFF fast paths:** with the model disabled the 20 Hz `Heat.step`
  returns immediately once the card is hidden, and `Heat.apply` skips its
  8-field read when the same base table is already known clean (repeated
  `apply_profile` calls). Enabling/entering still resends once. `force=true`
  is used by the 4 Hz re-assert.
- **Tyre grip fields are re-asserted at 4 Hz** (while the heat model or a grip
  tier/slider is active) so an async handling rebuild (e.g. Drift Setup
  add/remove) cannot silently drop the profile's tyre targets / heat factor.
- **New-car heat reset:** entering a car calls `Heat.enter(vk)` before any
  profile apply and invalidates the cached unheated grip targets, so a new car
  never gets the previous car's heat factor for a tick.
- **Cached unheated grip targets:** `apply_profile` stores
  `CFG.cur_grip = p.grip_values`; the 20 Hz heat write and 4 Hz re-assert use
  it instead of rebuilding the whole profile (`profile_from_tiers`) on every
  heat change. The profile builder itself moved to `drift\profile.luau`
  (pure data, covered by a new `profile_sim.luau`), freeing ~5.5 KB of entry
  script room for these hooks.
- **Tyre heat tuning:** rolling/throttle baseline heat + slightly softer
  airflow cooling (cool = 0.008 + 0.0012 x m/s): gentle driving now settles
  around 60-75 C (WARMING/OPTIMAL) instead of staying near 46 C cold; a 20 s
  drift reaches ~82 C front / ~118 C rear (GREASY) as before. State labels:
  COLD < 58, WARMING < 70, OPTIMAL >= 70, HOT > 100, GREASY >= 112 (hottest
  tyre decides HOT/GREASY). The toggle row is also in F5 > Handling > Drift
  Assists, not only Options.
- **Reverse Only gating:** the reverse clamp is now only forced when the car
  is slow (< 3 m/s) or already rolling backwards; at forward speed the
  brake/reverse input stays a normal brake (prevents the gearbox being clamped
  to gear 0 at 60 m/s). `reverse_held` checks both digital hashes before the
  analog fallback (fewer native calls when idle).
- **Shift Lock one-shot in Driftify Auto:** with Shift Lock ON, pressing the
  manual Shift Down key in Driftify Auto drops one gear for 1.0 s (predicted
  rpm <= 1.15x limit) while biting the rear tyres, then Auto resumes. The
  compact drift card's third line now flashes `KICK` / `SHIFT LOCK` (the full
  card keeps the ASSIST line). `Kick.on_downshift` receives the exact script
  clock (removes the 20 Hz timing jitter on lock release).
- **Stock migration batching:** `Susp.backfill` now collects missing fields and
  reads them in ONE `get_handling_many` call (was up to 7 single `get` RPCs on
  first visit of an old save).
- **Plugin 0.3.4:** `get_many` / `set_many` accept up to 48 hashes (was 32) and
  the RPC response buffer is 2048 bytes (was 1024) - `APPLIED_FIELDS` is
  already 24. Harness test covers a 40-hash `get_many`.

### Changed

- `driftify-core` plugin version 0.3.4 (0.3.3: TYRES HUD card; 0.3.2 fields: `drive_layout` RPC;
  `fSteeringLock` at drive-block +0x08, `fBrakeBias` at +0xB8, and
  `fSuspensionCompDamp` / `fSuspensionReboundDamp` / `fSuspensionRaise` /
  `fAntiRollBarForce` in the suspension block class `0xBDAF2DC0`; `gear`
  re-asserts an active drivetrain layout. 0.3.3 adds the TYRES HUD card pane
  and `wheels` parsing in `driftify_overlay.hpp`).

---

## 2026-12-31 - v0.4.0 (changes since v0.3.0)

### Added

- **Teleport tab (F5 > Teleport):** self-contained, no other mod required.
  - **DRIFT SPOTS:** 7 built-in spots - Gelhorn Drag Parking Lot, VCIA Loops,
    Panos Plaza Lot, Go-Kart Track, Mnt Kal Downhill Turns, Gelhorn RW Access
    Roads, Millport Dock (Restricted) - each with coordinates and heading
    (the badge shows the heading in degrees).
  - **CUSTOM SPOTS:** up to 16 spots saved from your current position
    ("Save current spot...", text keyboard). Each spot opens a submenu with
    Teleport here / Rename spot... / Delete spot. Saving with an existing name
    updates that spot.
  - **CHECKPOINT:** Set checkpoint saves your current position and heading;
    Return to checkpoint warps back. Both persist across restarts.
  - **Bindable checkpoint keys (default Unbound):** Set checkpoint key and
    Return checkpoint key - Accept arms "Press key...", then press the key
    (8 s timeout). Keys already used by the menu/tune/shift shortcuts or the
    other checkpoint key are rejected. Clear checkpoint keys unbinds both.
    Hotkeys only fire while the menu is closed.
  - Warps use the streaming-collision flow (LOAD_SCENE_START_SPHERE,
    SET_FOCUS_POS_AND_VEL, REQUEST_COLLISION_AT_COORD,
    ENTITY::SET_ENTITY_COORDS_NO_OFFSET, SET_VEHICLE_ON_GROUND_PROPERLY /
    PLACE_ENTITY_ON_GROUND_PROPERLY) with heading in radians; works in a
    vehicle or on foot and clamps X/Y to the Leonida map bounds.
- **New upgrades (F5 and Mod Shop, now 33 Mod Shop parts):**
  - **Front Grip I / II / III** (Traction tab): front-axle tyre friction and
    grip caps x stock 1.20 / 1.45 / 1.75 (countersteer grip).
  - **Rear Grip I / II / III** (Traction tab): rear-axle tyre friction and
    grip caps x stock 1.20 / 1.45 / 1.75.
  - **Handbrake Force I / II / III** (Handling tab): fHandBrakeForce x stock
    1.25 / 1.60 / 2.00 (stronger rear lock; composes with downhill handbrake
    softening).
  - Base $1,500 each (T2 $3,750, T3 $7,500), editable on the Prices tab.
- **Sliders (F6 > Sliders):**
  - New sliders: **Front Grip** (front tyres x stock), **Rear Grip** (signed
    bias -3 ... 0 ... +3 -> x0.50 / 0.65 / 0.80 / 1.00 / 1.20 / 1.45 / 1.75
    on the rear axle only) and **Handbrake Force** (x stock).
  - **Slider interval** now offers **1 / 5 / 10 / 25 / 50 / 100** steps per
    left/right press (was 5 / 10 / 25 / 50 / 100). Small ladders (Rear Grip,
    Drift Kit) always move one tick per press regardless of the interval.
  - Ranges now reach the plugin field limits (Engine Power 0.10-20.00x,
    Low-Speed Traction 0-1000x, High-Speed Traction 0-2000x, Brake Force
    0-1000x, Top Speed +0-100%, Crash Deformation 0-10x, ...). Multiplier
    sliders also get a per-car ceiling (the multiplier where the field hits
    its plugin max).
  - Accept on any slider opens the numeric keyboard, now with minus and
    decimal support; prices accept exact values up to MAX_PRICE.
  - Top Speed max-flat-speed curve unified to 1 + 0.012 x pct; Front Traction
    Bias slider is 0-1 and defaults to the car's stock value.
- **Full drift HUD + trick popup:** Options > **Full drift HUD** (ON by
  default) shows the full drift card - state pill (IN TARGET / NEAR LIMIT /
  ROTATION), slip-vs-target bar 0-90 deg with green/amber/red zones, nose-vs-
  travel arrows + yaw arc and an ASSIST line (throttle %, guard %, e-brake,
  HB softener %). OFF shows the compact card. A transparent top-centre trick
  popup replaces the inline trick text in the full card. Scoring exposes yaw
  rate and slip rate for the card.
- **Driving assists and gearbox (drift\throttle.luau, drift\gearbox.luau):**
  progressive throttle curve, slope trim, engine-brake softening, stepped nose
  guard with hysteresis (1.0 / 0.80 / 0.62 / 0.46 / 0.33 / 0.25), downhill
  handbrake softening (scales fHandBrakeForce down by grade, floor 0.40,
  restored on release / leave / reset) and slope-aware Smart gear control in
  the Driftify Auto gearbox.
- **Installer and docs:** installer locates the LMB v0.9.x package folder
  (%LOCALAPPDATA%\larp-more-better\packages\driftify\), still detects the
  older bin\packages and Vodka layouts, backs up and cleans stray misplaced
  files; the installer scripts are included in the unstable zip; README
  updated.

### Changed

- Module layout split into scripts\lib\drift\ modules (gearbox.luau,
  throttle.luau, hud.luau, ui.luau, sliders.luau, upgrades.luau, teleport.luau)
  to keep the entry script under VISE's 262,144-byte source limit.
- Mod Shop manifest regenerated (33 parts); Low-Speed Traction and
  High-Speed Traction no longer carry stale "(WIP)" labels.
- High-Speed Traction (global tyre multiplier) stacks with Front Grip and
  Rear Grip (front = global x front, rear = global x rear).
- Rear Grip tier stages show as +1 / +2 / +3 in the bias slider until a custom
  slider value overrides them.

### Fixed

- **Crash on the second Drift Kit tier:** the Drift Setup item was re-added
  with _ADD_MOD_ITEM_TO_VEHICLE on every apply because the slot getter never
  reports the item; adding it twice corrupted the car and crashed the game
  (and caused a 0.65-1.2 s apply hitch). It is now added once per car per
  session (DRIFT_ADDED, cleared on leave / revert / reset).
- **Crash after applying handling changes (e.g. Rear Grip slider):** the game
  reallocates the PSIN brake/steer block when it rebuilds handling (the plugin
  logs "brake block moved"); the cached pointer went stale and later writes
  landed in freed memory. The block is now resolved fresh from the handling
  map once per RPC (per-RPC lookup cache) and never reused across frames.
- **Menu hitches:** 0.6-0.9 s freezes on tier buy / slider move / stock
  capture and 35-44 ms stutters while driving. Root cause: every memory
  read/write in the plugin called VirtualQuery (~1-2 ms each under the game),
  so one apply did ~300 reads. Memory access now uses an SEH-guarded memcpy
  without VirtualQuery, plus a per-RPC lookup cache (handling map, brake
  block, transmission) rebuilt every request.
- **Slider interval 1 was missing** from the choices (now 1/5/10/25/50/100);
  Rear Grip and Drift Kit step one tick per press.
- **Installed package location** fixed for LMB v0.9.x (package root moved from
  bin\ to the LMB root).

### Still WIP (labels retained)

- Drivetrain layout switch (RWD / AWD / FWD) does not change driving behaviour.
- Reverse timing (Reverse Only / Reverse delay) is not working.
- Take-Off Acceleration is not working properly.
- Kerosene drivetrain hand-off is not fully tested.


## 2026-12-30 - v0.3.0 (changes since v0.2)

### Added

- **F5 Scoring menu** (Drift > Scoring and Club > Scoring): **Casual /
  Balanced / Strict** presets, live sliders for Min speed, Min slip, Combo
  grace, Points per metre, Angle bonus max, Distance mult cap and Trick bonus
  scale, plus a Trick bonuses ON/OFF toggle. The badge shows the active preset
  or Custom after manual changes; everything applies on the next sample and is
  saved under `driftify_scoring_v1`.
- **Trick bonus layer** (points go straight into the live combo):
  - Manji / transition chains: a slide-direction flip after 1.2 m on the
    previous side pays +150 x chain length (cap x5: 150/300/450/600/750),
    shown as `MANJI xN`.
  - Spins: 180 = +150, 360 = +500, 540 = +900, 720 = +1400, tracking the
    signed slip sweep through deep angles and rolling backwards, so the GTA
    360 flow (180 deg, roll back in the same direction, next 180 deg) pays
    360/540. Manji is locked out while a spin is in progress.
  - Donuts: +300 per revolution after 0.5 s of steady rotation (6-14 m/s,
    >= 25 deg slip, >= 35 deg/s yaw, 0.45 s grace).
  - Additive trick-multiplier hooks are wired but set to 0.0 for now (bonus
    points only).
- **Scoring core as a package module:** new
  `scripts\lib\driftify_scoring.luau` (`SC.cfg` tunables, slide-quality
  math, analog input layer, crash guard, combo lifecycle, tricks). The entry
  script loads it with `require("@/driftify_scoring")` (bare `require`
  resolves VISE's shared `scripts\lib`). Every file keeps its own
  262,144-byte VISE source limit: entry ~244 KB (~18 KB headroom), module ~25 KB.
- **Tune page (F6 / LB + D-Pad Left):** Sliders and Prices tabs. Per-car
  upgrade sliders for Drift Kit stage, Engine Power, Low/High-Speed Traction,
  Take-Off Acceleration, Top Speed, Brake Force, Reinforced Chassis with
  saved per-car overrides (`slider_overrides`), "Reset sliders to tiers", and
  the Prices tab moved to the Tune page.
- **Transmission additions:** purchasable **Reverse Only** unlock (default
  $5,000) with ON/OFF toggle and **Reverse delay** slider (0.00-1.00 s), and a
  **Reset gearbox range** row that restores the stock gear range and restarts
  a stalled engine.
- **Startup loading report and update notice:** top-centre progress card
  (saved settings -> Driftify Core -> Mod Shop labels -> Mod Shop page), then
  "Driftify Loaded" with the current shortcut; a background check compares
  `vise.mod.json` version with the latest stable GitHub release and shows an
  update card when a newer tag exists.
- **Rolling GitHub unstable build:** `tools\build_unstable.ps1` +
  `.github\workflows\unstable.yml` publish `Driftify-Mod-unstable.zip` to the
  `unstable` pre-release (with `BUILD-UNSTABLE.txt`). New
  `tools\build_release.ps1` builds the release zip `dist\Driftify-Mod.zip`;
  both scripts now copy `scripts\lib\**` into the package.

### Changed

- **Drift scoring reworked:**
  - Replaced the yes/no gate with **continuous slide quality** (0-1, smoothed
    over ~80 ms) from slip angle, speed, driver intent (throttle / handbrake /
    feint with a 0.30 s intent grace) and steering (0.30 s grace), with a mild
    penalty for rotating out quickly at big angles.
  - Points = 10 x metres slid x quality x distance multiplier x angle bonus.
    Distance multiplier steps every 15 m of quality-weighted slide (+0.5 per
    step, cap x5.0); angle bonus rises from x1.0 at 15 deg to x2.0 at 60 deg.
    Entry hold is 0.12 s.
  - **Combo continuity:** a combo banks only after 1.4 s settled instead of
    0.6 s. Neutral crossings, transitions, short throttle lifts, brief brake
    taps and spin pauses pause scoring and keep the combo alive; a new slide
    inside the window continues it.
  - **Deep angles:** the forward-only gate that capped scoring at 90 deg is
    gone. Slip up to 155 deg scores (quality tapers above 78 deg into the spin
    zone); straight reverse stays excluded.
  - **Hard impacts only:** a combo is cancelled only by 8+ health points lost
    in one sample, or by contact with an 8+ m/s speed loss (within 0.2 s).
    Light scrapes no longer wipe a combo; crash lock is 1.2 s.
  - **Reason logging:** `DRIFT GAP reason=...` (SLIP_LOW, REVERSING,
    LOW_SPEED, BRAKE_ONLY, NO_INTENT, NO_STEER, SPIN_RATE), `DRIFT RESUME
    gap=... reason=...`, and `DRIFT CANCEL crash body=/engine=/impact=`.
- **Analog input for scoring:** throttle, brake and handbrake read as 0-1 via
  `PAD::GET_CONTROL_NORMAL` (binary `IS_CONTROL_PRESSED` fallback with a stub
  safety net); steering uses the analog pad axis with keyboard and digital
  fallbacks. Controller triggers/stick and keyboard both work.
- **WIP labels updated in the menus:**
  - Low-Speed Traction / High-Speed Traction: WIP removed (working).
  - Drivetrain marked **Drivetrain (WIP)** - switching drivetrains does not
    work at the moment.
  - Reverse timing marked WIP (Reverse delay / Reverse Only) - not working at
    the moment.
  - Take-Off Acceleration marked WIP - not working properly at the moment.
  - Kerosene drivetrain marked WIP - hand-off not fully tested yet.
- **Mod Shop manifest labels** updated to match (Traction labels, Take-Off
  Acceleration (WIP)).
- **Neutral gear** now displays as `N` in the speedometer and Transmission
  menu.
- **Performance / release trim:** lazy Stats refresh, cached brake/steer block
  lookup; debug tools and perf diagnostics removed from the release build.

### Fixed

- **Reverse Only creeping (~1 mph):** removed the plugin `rev` kick that
  overwrote the first-forward gear ratio; Reverse Only now uses the game's
  gear-range native (range 0..0 while held, stock range restored on release).
- **Reverse Only / gearbox could stick in reverse-only range** after applying
  tiers in the F5 menu (or a hot reload) while braking: the range is restored
  on drivetrain forget/attach, a stalled engine is restarted, a tick self-heal
  restores a stale reverse lock, and **Reset gearbox range** unsticks manually.
- **Drift score flicker:** the live combo card is keyed on the live combo
  instead of the current sample, so it no longer flashes to an older bank
  banner mid-drift.
- **Held contact no longer locks scoring:** collision cancel is edge-triggered
  (a new contact only).
- **Plate-less spawned cars lost saved data:** ASCII-safe fallback key, plate
  lookup retried, save errors logged.
- **Drivetrain layout could be reverted by the handling refresh:** the plugin
  now writes the `+0x60` bias scalar together with the `+0x64` / `+0x68`
  pair. (Switching still does not change driving behaviour - see WIP above.)
- **Script skipped over VISE's 262,144-byte source limit:** trimmed and split
  into the scoring module.
- **LB/RB menu tabs no longer fire the weapon.**

### Known issues in v0.3.0

- Drivetrain layout switching (RWD / AWD / FWD) is WIP and does not change
  the car's behaviour yet.
- Reverse timing (Reverse Only / Reverse delay) is WIP and not working at the
  moment.
- Take-Off Acceleration is WIP and not working properly at the moment.
- Kerosene drivetrain hand-off is not fully tested.
- The drift score HUD card is functional but hard to read: the trick flash and
  the multiplier are easy to miss; a readability rework is planned.
- Mod Shop rows can show "Out of Stock" or a stale price; selecting the item
  and pressing BUY / Enter / pad A lets Driftify intercept the purchase at the
  F5 price.

---

## 2026-12-29 — Drift Kit T2 back to reduce-grip; Drift Assist removed

### Changed
- **Drift Kit T2 is back to lower grip:** every car with Drift Kit T2 sets the
  game's reduce-grip flag (`SET_VEHICLE_REDUCE_GRIP`); T3 keeps reduce-grip and
  adds the 1.2x engine power tune. T1 remains the real Drift Setup item only.
  Same tiers and prices as before.
- **Drift Assist (throttle control, counter-steer, drift gear hold) removed:**
  the experimental T2/T3 Assistances, the `Drift Settings > Drift assist`
  toggle, the `driftify_cfg_v2.drift_assist` setting, the control-input
  takeover, and Drift Kit T2+ defaulting the car to Driftify Auto are gone.
  Stock Auto is the default unless the car has an explicitly saved mode. The
  `assist` field was also dropped from the `SLOW tick` diagnostic log. Low-Speed
  Traction / High-Speed Traction (WIP) are unchanged.
- Tests updated: Drift Kit T1/T2/T3 behaviour, reduce-grip on entry/reset, and
  the removed assist scaffolding; Luau logic, migration and UI tests pass
  (`RESULT failures=0`).

---

## 2026-12-29 — Traction upgrades marked WIP

### Changed
- **Low-Speed Traction** and **High-Speed Traction** are now labelled
  `Low Traction (WIP)` / `High Traction (WIP)` in the F5 menu (submenu title
  `Traction (WIP)`), `Low-Speed Traction (WIP)` / `High-Speed Traction (WIP)` in
  the Prices tab and the in-game ModShop, and their descriptions start with
  `Not working properly (WIP).` Mechanics are unchanged.
- Modshop manifest regenerated (labels/descriptions only; 24 parts). Luau logic,
  migration and UI tests pass (`RESULT failures=0`).

---

## 2026-12-29 — New upgrades: Brake Force + Reinforced Chassis; Take-Off made unconditional

### Changed
- **Take-Off Acceleration is now unconditional**: each tier also sets
  `max_vel_mult` (×1.15 / 1.30 / 1.50) so `fInitialDriveMaxFlatVel` rises by the
  same factor as the final drive (same top speed, more wheel torque), and it no
  longer defaults the car to Driftify Auto, so buying Take-Off leaves the
  stock gearbox in charge. Same id, tiers and
  prices; saved tiers keep working (the new max-vel scaling applies to them).
- **New upgrade — Brake Force** (Handling tab, base $2,000): `fBrakeForce`
  ×1.15 / ×1.30 / ×1.50. Unconditional: shorter stops, no gearbox/top-speed/
  traction side effects.
- **New upgrade — Reinforced Chassis** (Handling tab, base $1,500):
  `fDeformationScale` ×0.75 / ×0.50 / ×0.25 (less crash deformation).
- `fBrakeForce` and `fDeformationScale` added to `APPLIED_FIELDS` (stock capture,
  profile apply, reset/revert), `profile_from_tiers`, `apply_profile` and the
  apply summary log (`brake=… deform=…`).
- Modshop manifest regenerated: **8 upgrades / 24 parts** (was 6 / 18), shop
  labels 65 (was 49); `tools\gen_modshop_manifest.js` updated.
- Tests updated (24-tier totals / 65 labels) and extended: Take-Off max-vel
  scaling per tier, Take-Off alone keeping Stock Auto and the stock gear range,
  Brake Force / Reinforced Chassis tiers, and Reset restoring stock values.
  Luau logic, migration and UI tests pass (`RESULT failures=0`).

---

## 2026-12-29 — HUD overlay: cached WIC render targets + draw-time diagnostic

### Changed
- `driftify_overlay.hpp`: `Renderer` now keeps its `ID2D1RenderTarget`s per WIC
  bitmap (up to four, keyed by bitmap + size) instead of creating and throwing
  one away on every card repaint. The drift card repaints at ~10 Hz while
  drifting and the speedometer at 5 Hz, so every repaint used to build a fresh
  Direct2D software render target and brush.
- The HUD thread logs `[driftify] HUD card draw Xms (drift|speed)` when one
  card redraw (render + copy + layered present) takes >= 8 ms (at most every
  2 s) so overlay-thread cost can be compared with the Lua `GAP` lines.
- Lua diagnostics from the entry below named the menu hitch: `get_many` RPC
  inside `refresh_stats` costs 208–244 ms per call (kit-hash native 36 ms once).
- `driftify-core.asi` rebuilt (310,784 bytes, SHA-256 `FA0315B4…D924`); plugin
  tests pass (`RESULT failures=0`).

---

## 2026-12-29 — Perf diagnostics: slow-tick breakdown, bank cost, quieter topmost re-assert

### Changed
- `driftify.luau`: the `SLOW tick` diagnostic (>= 20 ms) now names where the
  time went: `sample(bank=.. save=..)`, `ui(poll=.. sync=..)`, `combo`,
  `block`, `menusync`, plus the original drive / sample / hud /
  other. Drift banks log `BANKCOST ms total=.. save=..` when they take >= 4 ms.
  (Diagnostics only — no behaviour change.)
- `driftify_overlay.hpp`: the topmost re-assert from the entry below now runs
  only when an overlay is shown again after being hidden, then 100 ms for the
  first 1.5 s after the game regains the foreground, dropping to once a second
  while visible. The earlier 200 ms cadence plus `SetWindowPos` on every HUD
  repaint (up to ~10/s) is gone: it was extra z-order churn during HUD updates
  (and frame generation).
- `driftify-core.asi` rebuilt (309,760 bytes, SHA-256 `2D9D9A65…FFBB`); plugin
  tests pass (`RESULT failures=0`).

---

## 2026-12-29 — Overlay stays gone after Alt-Tab: topmost now re-asserted (z-order race)

### Fixed
- **F5 menu / HUD cards vanished after tabbing back in (flashed briefly, then
  stayed gone until the pause menu was opened):** the previous entry's
  `WS_EX_TOPMOST` was only applied once at `CreateWindowExW`. After an Alt-Tab
  back into the game, the game re-orders its top-level windows and raises its
  `larp-backdrop` sibling above `sgaWindowClass` *after* the overlay re-shows
  itself; `ShowWindow` / `UpdateLayeredWindow` do not touch z-order, so the
  overlay stayed hidden underneath until the pause menu re-ordered the windows
  again.
- `driftify_overlay.hpp`: new `ForceOverlayTopmost()` (`SetWindowPos
  HWND_TOPMOST`, no move/size/activate) is now called after every present and
  periodically (every 200 ms) while the menu or a HUD card is visible.
- Both overlay loops also wait `180 ms` after the game regains the foreground
  (`kForegroundSettleMs`) before showing, so the game finishes its own window
  re-ordering first (kills the brief flash).
- `driftify-core.asi` rebuilt (309,760 bytes, SHA-256 `441BA762…`); plugin tests
  pass (`RESULT failures=0`).

---

## 2026-12-29 — Menu/HUD overlay covered by game window after Alt-Tab (topmost fix)

### Fixed
- **F5 menu (and HUD cards) missing after Alt-Tab until the pause menu was
  opened and backed out:** the overlay windows were only *owned* by the game's
  `sgaWindowClass` window. On Alt-Tab the game raises its sibling
  `larp-backdrop` window above `sgaWindowClass`, which covered the owned
  overlays even though they were still rendering (diagnostics showed the menu
  model open and the game foreground). Opening/closing the pause menu
  re-ordered the game's windows and brought them back on top.
- Both Direct2D overlay types (`DriftifyD2DOverlay`, `DriftifyHudOverlay`) are
  now created `WS_EX_TOPMOST` (still click-through, no-activate and hidden
  whenever the game is not the foreground process).

---

## 2026-12-29 — Final-drive watcher moved into plugin (drive hitch gone) + menu diagnostics

### Fixed
- **Drive-time stutter after Top Speed / Take-Off:** the slow-tick diagnostic
  showed the Lua final-drive watcher's `get_many` RPC costing **52–69 ms on
  every call** (10×/s while driving). The watcher now lives in
  `driftify-core.asi`: applying a profile arms it (`fd_set`), and the plugin
  enforces `stored final drive × max-speed factor == target` inside the cheap
  `gear` RPC path (already called 5–20 Hz for the speedometer/drivetrain).
  No per-tick memory RPC from Lua any more; the Lua watcher block is removed.
- **Menu after Alt-Tab:** foreground detection now also falls back to the
  foreground window itself when no visible `sgaWindowClass` is found, and
  transition diagnostics were added:
  - `[driftify] MENU open/closed` (Lua input/model side)
  - `[driftify] overlay menu model open/closed`
  - `[driftify] overlay menu game foreground/not foreground (hwnd=…)`
  - `[driftify] overlay hud game foreground/not foreground`
  — these pinpoint whether a failure is input, model, foreground detection or
  rendering.

---

## 2026-12-29 — Take-Off shifting fix, Alt-Tab foreground detection, drive-time hitch cleanup

### Fixed
- **Take-Off upgrade left the gearbox stuck in 1st gear:** Driftify Auto (and
  the Manual safety auto-upshift) only upshifted at fixed 6600 / 7600 rpm,
  which a low-revving car (e.g. Gauntlet Hellfire) whose limiter sits below
  that can never reach while the gear range is locked to one gear. Added
  rev-limiter plateau detection: once rpm has been flat within 7% of the
  highest rpm seen in this gear for 0.5 s (and >= 4200 rpm) the controller
  upshifts anyway.
- **Menu disappeared / only flashed on Alt-Tab:** the foreground check only
  accepted `sgaWindowClass`, but the game keeps a visible sibling
  `larp-backdrop` window of its process in the foreground. Any foreground
  window of the game process now counts as active, and the `sgaWindowClass`
  window is resolved from cache (EnumWindows only when unknown).

### Changed
- **Drive-time hitching:** the gear-range re-assert
  (`_SET_VEHICLE_MAXIMUM_AND_MINIMUM_GEAR`) now runs when the game moved the
  gear / the range was lost, or every 5 s instead of every 1 s; the final-drive
  watcher batches both field reads into one `get_many` RPC at 10 Hz instead of
  two per-field RPCs at 20 Hz.
- Added a slow-tick diagnostic: if the script tick takes >= 20 ms it logs
  `[driftify] SLOW tick=..ms drive=.. fd=.. sample=.. hud=.. other=.. menu=..`
  (rate-limited to once per 2 s) so any remaining hitch source is named in
  `vise.log`. Plugin rebuilt (304,640 bytes); Luau, migration, UI-layer and
  plugin tests pass (new low-rev limiter shift test).

---

## 2026-12-29 — Alt-Tab hang fixed (overlay threads now pump window messages)

### Fixed
- **Alt-Tab out and back hung the game ("Vodka Continued is not responding").**
  The Direct2D overlay threads create their own windows (owned by the game
  window) but never dispatched messages on their thread queues. On Alt-Tab
  Windows sends synchronous activation/minimize/restore messages to those owned
  windows from the game's UI thread; with the overlay thread not pumping, that
  send blocked the game thread forever (Windows logged it as `AppHangB1`).
- Both overlay threads now pump their message queue every loop iteration and
  wait with `MsgWaitForMultipleObjectsEx(..., QS_ALLINPUT)` instead of a plain
  `WaitForSingleObject`, so owned-window messages are always dispatched.

---

## 2026-12-29 — Drift-time hitch fixes: HUD sync, overlay polling, scoring, menu paths

### Changed
- **HUD sync (`HUD.sync`):** emits `driftify:hud` only when a *visible* card's
  content or visibility changes. Hidden cards' strings are no longer part of
  the signature, so the drift score text changing at 10 Hz with the Drift
  meter OFF no longer emits events or wakes the overlay; the per-tick table +
  string allocation is gone (dirty flag + cheap early-out).
- **Overlay threads (`driftify_overlay.hpp`):** both Direct2D overlays resolve
  the game window with `GetForegroundWindow()` instead of enumerating all
  top-level windows every wake; hidden/idle waits are 120 ms, steady visible
  50 ms, and the menu fade animates at 60 Hz only while actually fading.
  Redraws still happen only on model changes.
- **Drift scoring natives:** `GET_ENTITY_SPEED` dropped (horizontal speed is
  derived from the velocity vector that was already read); the forward-vector
  call is skipped while the car is below the 1.2 m/s drift gate. 3 natives per
  20 Hz sample -> 2 (1 when stationary).
- **Menu paths:** removed the duplicate 40-entry `D2D_BLOCK` native block list
  (the script's `block_game_controls()` already handles it) and trimmed
  `MENU_BLOCK_NAMES` from 50 to 24 core gameplay-leak actions (firing/aiming
  on foot and in vehicles, melee, weapon wheel, enter/exit, phone/context) —
  about 140 -> 48 `PAD::DISABLE_CONTROL_ACTION` calls per tick while the menu
  is open.
- **Stats refresh:** `VISE::_GET_VEHICLE_MOD_KIT_HASH` (slow VISE native) is
  cached per vehicle instance instead of called every 1.5 s while the menu is
  open.
- **Purchases:** `charge()` and the two unlock handlers check the cached wallet
  (`CFG.wallet_cached()`), refreshed once when the menu opens / on car entry
  and updated from each `VISE::_ADD_CASH` result, instead of a synchronous
  `VISE::_ADD_CASH(0)` read before every purchase.
- Tests: offline `run_test.luau` wallet mutations mirror the cache; Luau,
  migration, UI-layer and plugin C++ tests all pass.

---

## 2026-12-29 — Direct2D side menu (F5 menu moves off ui_kit)

### Changed
- **The F5 menu is now a Direct2D side panel rendered by `driftify-core.asi`**
  (`plugin\driftify_overlay.hpp`): a compact click-through column anchored to
  the left edge (about 23% of the screen width at 1080p, never full-screen),
  modern GTA IV style — dark translucent panel, solid white selection bar with
  dark text, condensed uppercase Bahnschrift type, tab strip with underline,
  thin hairline rules, description box for the selected row, key-hint footer,
  scrollbar when a tab overflows, short fade/slide-in. Drawn with Direct2D +
  DirectWrite into a premultiplied WIC bitmap and presented with
  `UpdateLayeredWindow` from a no-activate, click-through window owned by the
  game window (`sgaWindowClass`) — **no Present hook, no DX12 interop, no VISE
  `ui_kit` page/rows/sprites and no ImGui overlay** for the menu.
- **New in-script menu layer** in `driftify.luau` (between the
  `@@D2D_UI_BEGIN@@` / `@@D2D_UI_END@@` markers) keeps the same widget API and
  data model the script already used (`UI.page`, `UI.menu`, `UI.action`,
  `UI.toggle`, `UI.slider`, `UI.choice`, `UI.info`, `UI.header`, `UI.submenu`,
  `UI.keyboard`) and handles navigation itself: tabs (Q/E, LB/RB), up/down with
  key repeat, left/right value changes, accept/back, submenus, two-step
  confirms, rebindable-open-key handling, and the numeric price keypad (digits
  + real keyboard typing, Backspace delete, Enter done, Esc cancel). Every
  changed screen is sent to the plugin as a view-model on the `driftify:ui`
  host event; the plugin lays out and draws it on its own thread.
- Toggle rows show `ON` / `OFF`, sliders show a fill bar + value, choices show
  the current option, submenus show a chevron, info rows show label + value.
- Controls are unchanged (F5 / LB+Right opens; Options > Menu key and the
  manual shift keys stay rebindable). Gameplay controls are still blocked
  every tick while the menu is open.
- The **drift combo meter and speedometer HUD cards are Direct2D too** (drift
  counter card top-right, speedometer card bottom-right, both drawn by the same
  renderer from the `driftify:hud` view-model). The script no longer `require`s
  `ui_kit` at all. Overlay redraws are change-driven only: the menu re-renders
  when a screen/selection changes and the HUD cards re-render only when their
  text or visibility changes (drift meter ~10 Hz, speedometer 5 Hz, never
  per-frame), so there is no per-glyph sprite cost and no idle rendering.
- **Offline tooling:** `plugin\test\overlay_preview.cpp` renders a model JSON
  to PNG with the same Direct2D renderer (layout check without the game);
  `tests\run_ui_test.luau` + `tests\build_ui_test.js` unit-test the Lua menu
  layer (navigation, toggles/sliders/choices, submenus, tabs, pad input,
  keypad typing). `build_test.js` strips the D2D block and uses the mock
  `ui_kit` as before; Luau logic, migration and plugin C++ tests all pass.

---

## 2026-12-29 — Rhythmic hitch root cause fixed (slow VISE natives) + optimization pass

### Fixed
- **Real cause of the rhythmic stutter:** live PERF instrumentation showed
  `VISE::_ADD_CASH` (wallet read) costs **35–45 ms** and
  `VISE::_GET_VEHICLE_PLATE_TEXT` (`plate_of`) costs **35–50 ms**. The shop
  watcher polled both on a timer; `compute_tiers` also called `menu_key` (plate
  read) on every scan completion. Driving PERF windows had `shop=3-4/40-60 ms`
  every 5 s and hitches every ~0.4-0.5 s.
- **Fixes:** wallet cached and only read while a mod-shop slot state is actually
  changing; plate/car identity cached per current vehicle (cleared on leaving);
  staggered shop scan (one slot per 0.05 s, reused table, deferred commit to the
  next full scan when a wallet drop first appears in a partially updated scan);
  BUY fallback slot scan gated behind an actual BUY press; Drift HUD updates at
  10 Hz only on text change.
- **Batch plugin RPC:** `driftify-core.asi` gains `get_many` / `set_many`
  (comma-separated field hashes + values, JSON value arrays back). Stock
  capture and profile apply use `get_many`; profile apply plans all field
  changes and writes them with one `set_many` call. Plugin rebuilt (225,792
  bytes, hash `3EC36AF27A7DE5D3`); plugin tests expanded (get_many/set_many)
  and passing.
- **Drivetrain layout row** now writes only `fDriveBiasFront` (get/set/readback)
  instead of a full 16-field sweep.
- **F5 menu open:** `push_prices_to_shop` skips the 18 `modshop.set_price` host
  calls when no price changed; `refresh_stats` uses one `get_many` RPC instead
  of per-field reads. 36 row/submenu descriptions were shortened (ui_kit peak
  menu pieces dropped to ~107).
- **Reverted the earlier overlay-forcing experiment** (kept old ui_kit
  game-sprite renderer; F5 menu stays working). The temporary diagnostic `PERF 5s`
  logging and timing counters used to find these hitches were removed from the
  release script.
- Offline Luau + migration tests and plugin C++ tests pass.

---

## 2026-12-29 — Drivetrain becomes an unlockable FWD / AWD / RWD switch ($5,000)

### Changed
- **Drivetrain (Torque Split) tier upgrade replaced** by a **Drivetrain** submenu
  on the Drift tab with a one-time **Unlock Drivetrain Swap** purchase (default
  **$5,000**, editable on the Prices tab as "Drivetrain Swap") and, once
  unlocked, a **Drivetrain Layout** row that cycles the current car through
  **RWD -> AWD -> FWD** (absolute front share `fDriveBiasFront` 0.00 / 0.50 /
  1.00 written to the car's brake/steer drive-bias pair).
- **Per-car layout:** saved in `driftify_car_tiers_v2.drive_layouts[carKey]`;
  swapped cars keep their own layout and resetting a car to stock clears only
  that car's layout (the unlock stays). The unlock flag is global in
  `driftify_cfg_v2.drivetrain_unlocked`.
- **Live readout:** the submenu layout row badge shows the current layout
  (RWD / AWD / FWD); Stats > Drive bias shows 0.000 / 0.500 / 1.000; the
  speedometer layout line updates on the next refresh; apply log shows
  `bias=0.50` etc.
- Mod shop manifest trimmed to 6 upgrades / 18 parts (label count 57 -> 49);
  old saved `drivetrain` tier values are dropped on load. Offline tests updated
  (including unlock price/refusal checks and the full three-way cycle on a
  stock-RWD car): `run_test` and `run_migrate` pass (`RESULT failures=0`).

---

## 2026-12-29 — Drivetrain fixed: real torque-split presets, works on RWD cars, live readout

### Changed
- **Root cause:** the FR36's stock front drive bias is **0.0 / 1.0 (already pure
  RWD)**, so the old stock-relative Drivetrain (65% / 30% / 0% of stock) was
  mathematically 0.0 at every tier - the upgrade was a no-op on the car being
  tested (and the old offline mock assumed stock 0.2, hiding it).
- **Drivetrain is now a real torque-split preset** (absolute `fDriveBiasFront`):
  **T1 30/70 AWD (0.30)**, **T2 15/85 AWD (0.15)**, **T3 pure RWD (0.00)**.
  Every car changes: a stock RWD car gains 30/70 AWD at T1, 15/85 at T2 and
  returns to pure RWD at T3; AWD/FWD cars move down to pure RWD. Renamed
  **Drivetrain (Torque Split)** in the menu, mod shop and README.
- **Live readout:** Drift tab row description shows `Now AWD 30/70` /
  `Now RWD 0/100`; Stats > Drive bias shows the live front share; the
  speedometer layout line switches RWD/AWD; apply log shows `bias=0.30/0.15/0.00`.
- Mod shop manifest generator + JSON labels refreshed; README known issue
  removed and old "FR36 drops from AWD" claim corrected; offline tests updated
  for the presets and add a stock-RWD car through all three tiers
  (`run_test` / `run_migrate` pass, `RESULT failures=0`).

---

## 2026-12-29 — Drift scoring rework: deeper angles, skill bonus, live slip angle

### Changed
- **Deeper angle required to start and hold a drift:** minimum slip angle raised
  **12° -> 20°**, entry hold raised **0.10 s -> 0.15 s**, and the combo keeps
  growing only while the angle stays at 20°+.
- **Straight-line grace shortened:** combo banks **0.6 s** after the angle drops
  below 20° / the slide ends (was **1.6 s**), so straight driving no longer
  carries a combo for ages.
- **Angle skill multiplier:** points now = metres slid x distance multiplier x
  **angle multiplier** (**x1.00 at 20° rising smoothly to x2.00 at 60°+**).
  Deeper, committed slides pay substantially more per metre.
- **Live slip angle on screen:** the Drift HUD panel now shows
  `Slip 34 deg  |  Angle x1.35`, `22 m slid  |  4.2 s  |  Dist x1.5` and the
  next distance milestone. The value line is `+PTS`; the banked/rank-up banner
  now reports **Peak** and **Avg** angle for the combo.
- **Club tab:** Combo row shows the live slip angle; descriptions document the
  20° gate and angle bonus. Log line adds `peak=.. avg=..`.
- Offline tests updated/added for the 20° gate, angle HUD, angle bonus
  (deep 55° pays >1.3x shallow 22°), 0.6 s straight grace and the new banner;
  `run_test` and `run_migrate` pass (`RESULT failures=0`).

---

## 2026-12-29 — Share package trimmed: VISE installed separately

### Changed
- **No VISE runtime files are bundled any more.** Removed VISE's core, proxy,
  ViceHook, profiles, plugins and `scripts\lib\ui_kit*` from `Driftify-Mod.zip`
  / `files\`; the package now ships only the Driftify mod itself.
- **Installer (`Install-Driftify.ps1`)** now checks that VISE 1.2.x is present
  and copies **only** `files\packages\driftify\` into every VISE 1.2.x install
  it finds: **Vodka Continued** (`%LOCALAPPDATA%\vodka-continued`) and **LMB /
  LarpMoreBetter** (`%LOCALAPPDATA%\larp-more-better\bin`). It never touches
  VISE core/plugin/profile/config files. Legacy flat Driftify files are still
  moved to the backup folder; saved tiers are kept. Extra switches:
  `-TargetDir "<vise-root>"`, `-NoVodka`, `-NoLmb`, `-Force`.
- Added `LICENSE` (Driftify MIT) and `NOTICE.md` (VISE 1.2.0 source links:
  https://github.com/letilav0/VISE/tree/v1.2.0) to the share package.
- README and source README updated: requirements are an existing stock VISE
  1.2.x install (tested 1.2.0 and 1.2.1); VISE is no longer redistributed.

---

## 2026-12-29 — Speedometer toggle, custom drivetrain toggle, Kerosene hand-off

### Added
- **Options > Speedometer HUD** toggle (default **ON**, saved in `driftify_cfg_v2.speedo`).
  Turning it OFF hides Driftify's bottom-right `SPEED` panel and stops its 5 Hz update,
  so another speedometer mod can be used without overlapping HUDs.
- **Options > Custom drivetrain** toggle (default **ON**, saved in
  `driftify_cfg_v2.drive_enabled`). Turning it OFF restores the stock gear range,
  detaches the Driftify controller and leaves the gearbox completely to the game
  (each car's saved mode is kept). Turning it back ON re-attaches the controller.
- **Options > Kerosene drivetrain** state row: `Not installed` / `Off` /
  `ACTIVE (paused)` / `Unavailable`.
- **Kerosene Drivetrain & Sound detection**: new `kero` RPC in `driftify-core.asi`
  reads Kerosene's `plugins\Kerosene\drivetrain.ini` (`enabled=0|1`). Location is
  found relative to the package (`<data>\packages\driftify\plugins` walking up to
  `<data>\plugins\Kerosene`), or via the `DRIFTIFY_KERO_INI` override path.
  Driftify polls it at 1 Hz. While Kerosene's custom drivetrain is enabled,
  Driftify's own controller **auto-pauses** (gearbox handed back to the game /
  Kerosene) and **auto-resumes** when Kerosene is turned off, so the two never
  fight over the gearbox. The Custom drivetrain toggle stays ON and is kept.

### Changed
- Transmission submenu gear row now appends the live state: `Stock (off)` when
  the Custom drivetrain toggle is OFF, `Driftify (Kerosene)` / `Manual (Kerosene)`
  while Kerosene owns the gearbox.
- Speedometer second line shows `Stock | <layout>` (stock gearbox) whenever the
  custom drivetrain is OFF or paused; the drivetrain layout (`RWD`/`AWD`/`FWD`)
  is still shown while paused.
- `driftify-core.asi` rebuilt (now 217,600 bytes) with the `kero` RPC.
- Offline plugin test extended: `kero` present=0, enabled=0, enabled=1,
  `enabled = 1` with spaces, missing file. Luau tests extended (#26–#28):
  speedometer toggle, custom drivetrain toggle, Kerosene pause/resume and
  unavailable-RPC fallback.

---

## 2026-12-29 — Engine Power and Top Speed fixes

### Fixed
- **Engine Power** no longer sticks to every car or survives "Reset car to stock".
  Root cause: the plugin's power getter returned 1.0 once the game had consumed
  the pending `C0C+0xB8` write, so the script believed a boosted car was stock
  and skipped restoring it. Fix: the getter reports `1 + live C0C+0x78 delta`
  when no write is pending. Each car has its own `C0C` component and its own
  cloned handling data (`C10+0x18`); verified live: 1.0x → 1.4x on one FR36,
  a second FR36 with the same model hash stayed 1.0x, Reset returned to 1.0x.
- **Top Speed** now actually raises the top speed. Root cause: the physics
  update sets the max-speed factor `C10+0x8C = 1 + pct/100` and divides the
  final drive by it, but the profile re-apply kept writing the stock final drive
  back, cancelling the gearing change. Fix: the final drive is written as
  `(stock × Take-Off) ÷ live max-speed factor`, and the 0.05 s watcher keeps
  `stored final drive × max-speed factor == stock × Take-Off`. Verified live on
  the FR36: Top Speed T3 → max-speed factor 1.25, final drive 4.921 → 3.937,
  estimated max speed 81.02 → 92.34 m/s.

### Changed
- README: Known Issues updated (Engine Power and Top Speed marked fixed;
  Drivetrain (more RWD) and Modshop "Out of Stock"/price rows still open with
  the BUY workaround).
