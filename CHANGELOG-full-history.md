# Driftify — Changelog

All notable additions and changes to **Driftify** (GTA VI 1.0.2.1, stock VISE 1.2.x / Vodka Continued).
Official mod version: **0.0.1**. Newest entries are on top.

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
  longer defaults the car to Driftify Auto — only Drift Kit T2+ Assistances do,
  so buying Take-Off leaves the stock gearbox in charge. Same id, tiers and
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
  `block`, `menusync`, `assist`, plus the original drive / sample / hud /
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

## 2026-12-29 — Drift Kit tiers clarified; T2/T3 WIP; smoother gear hold

### Changed
- **Drift Kit tiers split by function:**
  - **T1 — Drift Kit:** fits the real Drift Setup item only. No assistance, no
    input takeover, and no Driftify Auto default (Stock Auto remains default
    unless the car has Take-Off). This is the safe tier to use while the
    assistances are still being tuned.
  - **T2 — Assistances (work in progress):** Drift Setup + Drift Assist
    (throttle control, counter-steer, drift gear hold). Uses assist level 2
    tuning; Driftify Auto becomes the default for these cars.
  - **T3 — Throttle Power (work in progress):** same Assistances plus the
    1.2x engine power tune.
  - UI row desc and per-tier shop/about labels now name T1 Drift Kit,
    T2 Assistances (work in progress) and T3 Throttle Power (work in progress).
- **Drift gear hold (T2/T3) tuned for low-speed slides that were bogging:**
  the hold now survives **0.9 s** of straight transition (was 0.45 s), the
  drift upshift point is **+500 rpm** (cap 7250 rpm) for T2/T3, and while
  sliding the gearbox **downshifts earlier at 3800 rpm** instead of waiting for
  2600 rpm so the car gets back into torque sooner. Anti-stall now drops one
  gear at a time instead of jumping straight to 1st. These changes target the
  repeated 3rd-gear bog / speed drop seen in the 34 s clip while T1 stays
  assist-free.
- README/changelog updated. Offline `run_test` and `run_migrate` pass
  (`RESULT failures=0`).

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

## 2026-12-29 — Drift Kit assist tuning: speed-aware throttle control

### Fixed
- **Throttle control no longer starves the car mid-drift.** In the first assist
  build the throttle cut came purely from slip angle, so a slow / large-angle
  drift (e.g. `slip=+90` at low road speed) dropped to 10% throttle and stopped
  the car. Throttle control now scales with car speed:
  - **≤ 6 m/s (~22 km/h):** only extreme spin angles (105° / 100° / 95° for
    T1 / T2 / T3) trigger a gentle cut, flooring at **80% / 70% / 60%** throttle
    — slow drifts keep their power and stay alive.
  - **6–18 m/s:** the start/floor thresholds blend smoothly between the low- and
    high-speed values.
  - **≥ 18 m/s (~65 km/h):** the full spin guard applies — starts at
    **40° / 35° / 30°** and floors at **35% / 22% / 10%** throttle, because high
    speed plus a big slip angle is where spin-outs happen.
  - Closing slip (negative slip rate) now eases the cut early as well, and
    throttle recovers faster (**6.0/s**) once the danger passes.
- **Drift gear hold covers slow slides:** the speed gate is lowered from 3.0 to
  **1.5 m/s**, so a slowing drift no longer upshifts and bogs mid-slide.
- Fixed the assist log label: now `[driftify] DRIFT ASSIST lvl=… slip=… spd=… thr=… steer=…`
  (was mangled to `DRIFT CFG.assist`, and now includes road speed `spd=`).

### Verified offline
- Luau full compile clean; `run_test` and `run_migrate` pass (`RESULT failures=0`),
  including a new low-speed (5 m/s, 70°) vs high-speed (20 m/s, 70°) throttle check.

---

## 2026-12-29 — Drift Kit rework: throttle control, counter-steer, drift gear hold

### Changed
- **Drift Kit reworked** (still tiers 1-3, same prices/items):
  - The `SET_VEHICLE_REDUCE_GRIP` flag from Tier 2 is **removed** — the raw grip
    cut made the car unpredictable and spin-prone.
  - **T1 / T2 / T3** now add progressively stronger **Drift Assist**; T3 still
    adds the 1.2x power tune.
  - **Throttle control:** progressively eases (never adds) throttle when the
    slip angle passes a safe limit — starts at 40° / 35° / 30° and reaches the
    floor (35% / 22% / 10% throttle) at 95° / 85° / 78°, also looking ahead at
    how fast the slide is growing. Helps stop the rear from spinning up and
    throwing the car into a spin.
  - **Counter-steer:** past a dead angle of 42° / 34° / 27° blends opposite lock
    toward the direction of travel into steering (max 0.55 / 0.75 / 0.95 input),
    pointing the nose where the car is actually going. Blends with the player's
    own steering instead of replacing it.
  - **Drift gear hold (Gear):** cars with a Drift Kit now default to Driftify
    Auto; while sliding (≥15° at ≥3 m/s) it holds the current gear and raises the
    upshift point by +300 / +500 / +700 rpm for T1 / T2 / T3 (cap 7250 rpm,
    hold grace 0.45 s), so it no longer upshifts mid-drift.
  - Aids only engage when the slide exceeds the tier thresholds; normal driving
    writes nothing and makes no extra native calls.
- **Drift Settings > Drift assist** toggle (default ON, saved as
  `driftify_cfg_v2.drift_assist`): master switch for all three assists. OFF also
  stops the drift gear hold.
- **Input takeover:** while an aid is actively changing throttle or steering,
  Driftify temporarily takes the car's control-input channel
  (`VEHICLE::_SET_VEHICLE_OVERRIDE_CONTROL_INPUTS` + `_SET_VEHICLE_CONTROL_INPUT_FLOAT`)
  and forwards the player's raw throttle / steering / brake / handbrake every
  tick with the assisted values substituted. The override is released the
  moment it is not needed: straightening up, opening F5, leaving the car,
  toggling Drift assist OFF, or unloading the script.
- README + source README updated; offline tests cover tier scaling, sign of
  counter-steer, throttle easing, forwarded brake/handbrake, override release
  paths, the Drift assist toggle and the drift gear hold.

### Live status
- Not yet live-verified in game at the time this entry was written (game
  closed). The control-input takeover path is based on the game's own vehicle
  control-input natives; check the F5 Drift Kit feel and the `[driftify] DRIFT ASSIST`
  lines in `vise.log`.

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

---

## 2026-12-29 — Stock-VISE package build (Route 2)

### Changed
- Driftify ships on **stock VISE 1.2.0 core** — the patched `vise_core.dll` is
  no longer used. The mod is one VISE package folder:
  `packages\driftify\` (`vise.mod.json`, `scripts\driftify.luau`,
  `modshop\driftify.modshop.json`, `plugins\driftify-core.asi`).
- New native helper **`driftify-core.asi`** (our plugin, built against VISE's
  public C ABI header `vise.h`): handling fields, per-car `CHandlingData`
  clone, brake/steer block, absolute engine power, gearbox final drive, gear
  telemetry, raw probes, `kero` detection. Script talks to it over synchronous
  `driftify:rpc` → `driftify:rpc_res` events.
- Distribution rebuilt as `Desktop\Driftify-Mod\` + `Driftify-Mod.zip` (41
  entries) and the open-source tree `Desktop\Driftify-Source\`; GitHub repo
  `braneckypeyton/Driftify` updated to this layout (commit `d22de725`).
- Installer updated (legacy cleanup), README rewritten for the package layout,
  plugin source + offline tests included in the distribution and source trees.

### Removed
- Legacy layout files (`files\scripts\driftify.luau`, `files\mods\modshop\`,
  `files\readme.md`) and the old patched `vise_core.dll` from the repo/zip.

---

## Earlier 0.0.1 history (summary)

- Per-specific-car 3-tier upgrades keyed by `<model hash>|<licence plate>`:
  Drift Setup Kit, Drivetrain (more RWD), Engine Power, Low-Speed Traction,
  High-Speed Traction, Take-Off Acceleration, Top Speed (7 upgrades × 3 tiers).
- In-game mod shop "Driftify" page (Race Prep slot items, labels via
  `vise.gameui.text_set`, price sync, BUY fallback).
- Drift Club progression (Drift Points, x0.5 multiplier steps up to x5.0,
  5 ranks with cash bonuses) and the DRIFT COMBO / DRIFT BANKED HUD panel.
- Always-on speedometer HUD (`SPEED` panel: speed, gear, mode, layout).
- Front Grip: one-time unlock ($20,000 default) + per-car 0.50–0.85 slider
  (`fTractionBias`).
- Custom drivetrain per car: Stock Auto / Driftify Auto / Manual, per-car
  Upshift/Downshift RPM, rebindable shift keys and pad buttons.
- Rebindable menu key (keyboard + controller), Speed units (MPH/KM/H),
  Auto-apply on entry, Sticky upgrades, Prices tab (incl. "Set all prices to
  $0"), Stats tab + Debug tools.
- Safety: no `fGravity` writes, no HUD toasts/hints, gameplay controls blocked
  while the F5 menu is open, per-car stock capture (`driftify_stock_v5`),
  legacy model-keyed tiers ignored / migrated.
