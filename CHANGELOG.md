# Driftify — Changelog

All notable changes to **Driftify** (GTA VI 1.0.2.1, stock VISE 1.2.x).
Official mod version: **0.2.0**. Newest entries are on top.

**This changelog lists ONLY the changes since the last posted website build**
(`Driftify-Mod.zip` posted 2026-12-29: VISE 1.2.0 bundled in the zip, ui_kit
F5 menu, 7 upgrades × 3 tiers = 21 tiers, 57 ModShop labels, 168,672-byte
script). Older history (everything up to and including the "Stock-VISE package
build (Route 2)" snapshot, which is the posted build) is kept in
`CHANGELOG-full-history.md` in the source tree.

---

## 2026-12-30 - Fix: Drivetrain layout could be reverted by the game's handling refresh

### Fixed
- **RWD / AWD / FWD switch now updates the whole drive-bias state, not just the
  derived pair.** The plugin wrote `fDriveBiasFront` / `fDriveBiasRear` at the
  brake/steer block `+0x64` / `+0x68`, but the game also keeps the normalized
  `fDriveBias` scalar at `+0x60`; its handling functor (`0xEF9B30`) re-derives
  the `+0x64` / `+0x68` pair from that scalar. Writes from the menu could
  therefore read back correctly and then be restored to stock on the game's
  next handling refresh. The plugin now writes `+0x60` together with `+0x64`
  and `+0x68`, so the selected layout (RWD 0/1, AWD 1/1, FWD 1/0) stays intact
  and reaches the game's drive data (`0x5191270`) split and per-axle drive
  flags.

### Tests
- Plugin regression test now checks the `+0x60` scalar alongside `+0x64` /
  `+0x68` for both direct `set` and batched `set_many`
  (`RESULT failures=0`). Unstable build only; stable `v0.2` untouched.

---

## 2026-12-30 - Tune page: per-car upgrade sliders + Prices moved to F6 / LB+Left

### Added
- **Separate Tune page (Direct2D):** opens with **F6** or **LB + D-Pad Left** by
  default (main F5 page remains F5 / LB + D-Pad Right). Only one page is open at
  a time; the other shortcut switches straight to it, game controls are blocked
  while either page is open, and both hide HUD cards/notices while open. The
  loaded startup card's second line now shows `Tune: F6 / LB+Left | v0.2.0`.
- **Sliders tab:** continuous per-car sliders for every upgrade where one
  applies: **Drift Kit** stage 0-3 (`0/3`-`3/3`), **Engine Power** x0.50-5.00,
  **Low-Speed Traction** x0.00-1.00, **High-Speed Traction** x1.00-2.50,
  **Take-Off Acceleration** x1.00-2.00 (gears + matching max flat speed),
  **Top Speed** +0-50% (max flat speed follows as x(1 + pct * 0.012)), **Brake
  Force** x1.00-2.50 and **Reinforced Chassis** deformation x0.10-1.00. Steps
  are 0.05 (top speed 1%, Drift Kit 1 stage); values are applied live and
  verified by readback like tier purchases.
- **Per-car slider overrides:** with no override a slider shows the value
  derived from the current tier (or stock); moving it saves a per-car override
  in `driftify_car_tiers_v2.slider_overrides` that replaces that upgrade's tier
  value (Drift Kit affects kit fit, reduce-grip and its 1.2x T3 power multiplier;
  Engine Power multiplies with the Drift Kit T3 bonus). Sliding back to the
  tier value clears the override; matching tier/stock values are marked
  `[tier]`, custom values `[custom]`. Overrides persist per specific car, apply
  on entry under the same auto-apply / options rules as other tuning, are part
  of the cached-entry fast path, and are cleared by **Reset sliders to tiers**
  (two-step confirm) or **Reset car to stock**.
- **Prices moved to the Tune page:** the main F5 page now has four tabs
  (Drift / Handling / Stats / Club); the existing price sliders, keypad entry
  and "Set all prices to $0" live in the Tune page's second tab (Sliders /
  Prices). Price sync, tier badges, unlock price badges and mod-shop price
  pushes behave as before.
- **Rebindable Tune shortcut:** new Options rows **Tune key (keyboard)** and
  **Tune key (controller)** cycle F6 / F8 / F9 / HOME / INSERT / END and
  LB+Left / RB+Left / RB+Right / LS+RS while skipping the main shortcut; the
  main shortcut cycles skip the tune binding too. Both save under
  `driftify_cfg_v2` (`tune_key`, `tune_pad`); old configs get F6 / LB+Left
  (or the next free key/pad if their main binding already uses it).

### Tests
- Offline logic harness adds tune-page coverage: four main tabs, Sliders +
  Prices placement, all eight slider rows, every slider's applied effect,
  Drift Kit + Engine Power stacking, Top Speed max-vel scaling, per-car
  isolation, override persistence, sliding back to a tier value, two-step
  Reset sliders, Reset car clearing sliders, default/rebound F6/LB+Left
  shortcut polling and key/pad cycles skipping collisions
  (`RESULT failures=0`).
- Script remains below VISE's 262,144-byte source cap (253,503 bytes LF;
  ~260.2 KB if checked out CRLF) and `luau-compile` passes.

---

## 2026-12-30 — Fix: unstable script skipped over VISE's 262,144-byte source limit

### Fixed
- **No Driftify loading card, HUD cards or F5 menu after the startup/update
  notice update:** the new code grew `scripts\driftify.luau` to 270,035 bytes
  and VISE's default Luau package limit is **262,144 bytes**. The host logged
  `Luau package not loaded: driftify/scripts/driftify.luau is over the
  262144-byte source limit` and skipped the package; the plugin loaded fine, so
  only the script (menu, cards, notices, updates) was missing.
- **Script trimmed back to 252,321 bytes (LF; ~258.9 KB if checked out CRLF)**
  by condensing/removing verbose full-line comment blocks and decorative
  comment rules only — no behavior or logic changes. Offline logic tests and
  UI-layer tests still pass (`RESULT failures=0`); `luau-compile` passes.
- **Guardrails added:** `tools\build_unstable.ps1` now throws when
  `scripts\driftify.luau` exceeds 262,144 bytes so an unstable zip cannot ship
  with a package the default VISE config will skip; `.gitattributes` forces
  `*.luau` to LF on checkout so CRLF conversion cannot push it over.

---

## 2026-12-30 — Startup loading report, "Driftify Loaded" notice + update notification

### Added
- **Startup loading card (Direct2D, top-centre):** the first tick shows a
  click-through notice with a progress bar and real steps: **12%** saved
  settings → **38%** Driftify Core connection (with plugin version, or an
  offline notice) → **66%** Mod Shop labels registered → **88%** Mod Shop page
  → **100%**. It then turns green and shows **"Driftify Loaded"** with
  **"Press F5 or LB+Right"** (the current rebind is used when the menu shortcut
  was changed; defaults read exactly `F5 or LB+Right`) for 4.5 s. The notice is
  hidden/paused while the F5 menu is open and never takes input.
- **GitHub update notification:** after the loaded message, an amber
  **"UPDATE AVAILABLE / Driftify needs an update"** card shows `You have
  v<current> | Latest is v<latest>` and the GitHub releases download line for
  12 s when a newer stable release exists. The plugin starts one background
  WinHTTP request to
  `https://api.github.com/repos/Sloppenheimerr/Driftify/releases/latest`
  (`update_check` RPC) and reports `checking` / `done` / `error`; the script
  polls it from the tick, so the game never waits on the network. Only the
  release tag and `html_url` are read — nothing is downloaded or written.
  Offline, rate-limited or unsupported-plugin checks stay silent; equal/older
  versions show no notice. The rolling `unstable` pre-release is ignored; the
  current version comes from `vise.mod.json` (`vise.mod.version`), with a
  plugin fallback. `DRIFTIFY_UPDATE_URL` overrides the request URL for local
  update-server tests.
- Script logs `[driftify] BOOT <pct>% ...`, the exact loaded line
  `[driftify] Driftify Loaded, Press F5 or LB+Right`, `UPDATE NEEDED ...` /
  `UPDATE up to date ...` / timeout lines, and the plugin logs
  `[driftify] update check: <current> -> latest <latest> ...`.

### Changed
- `driftify_overlay.hpp`: HUD view-model gained a third `notice` card
  (`title`, `value`, `lines`, `tone`, `progress`) rendered by a dedicated
  `DrawNoticeCard` with tone-coloured accent rail and optional progress bar /
  percentage. `driftify:hud` now always carries `notice` alongside `drift` and
  `speed`; hidden/visible transitions and the F5-menu busy hide still batch into
  one event per change.
- `driftify_core.cpp` / `driftify-core.asi` rebuilt (349,184 bytes) with the
  `update_check` RPC and WinHTTP worker; stop/join on plugin shutdown resets
  the check for a clean reload.

### Tests
- Offline logic harness covers all four loading steps, pause/hide while the
  menu is open, the exact loaded line, deferred update notice ordering, notice
  text/version/URL/tone, expiry, and logs (`RESULT failures=0`).
- New `update_check_test.cpp` runs a local mock HTTP server against the built
  plugin: newer, same, short-tag normalisation, numeric compare, local build
  ahead, and HTTP 500 error all pass. Live check against GitHub returns
  `newer=0, latest=0.2.0` (current stable release).
- UI-layer tests still pass (`RESULT failures=0`), and the notice cards were
  rendered offline to PNG in loading / loaded / update states for a layout
  check.

---

## 2026-12-30 — Performance: lazy Stats refresh + cached brake/steer block lookup

### Changed
- **Menu Stats refresh only when the Stats tab is visible:** opening the F5
  menu on Drift / Handling / Stats / Club / Prices no longer runs the slow
  handling-field read (previously ~200 ms on every open and every 1.5 s while
  the menu stayed open). Stats refresh immediately when switching to the Stats
  tab or when the current car changes, after menu actions that change the car,
  and on a 5 s safety tick only while the Stats tab is shown.
- **Plugin caches the brake/steer block per vehicle instance** (keyed by
  vehicle pointer + ECS entity id) instead of re-walking the handling map for
  every brake-block field. Batched `get_many` / `set_many` calls (stock
  capture, profile apply, Stats refresh) now resolve the block once per
  vehicle instead of once per field.

---

## 2026-12-30 — Reverse Only: purchasable Transmission toggle + delay slider

### Added
- **Reverse Only** one-time unlock + ON/OFF toggle in Handling > Transmission
  (default price $5,000, editable on the Prices tab as "Reverse Only").
  Buying the unlock turns it ON. While ON, holding the brake/reverse input
  forces reverse gear (`_SET_VEHICLE_MAXIMUM_AND_MINIMUM_GEAR(veh, 0, 0)`), so
  the button only reverses instead of braking while the car is rolling
  forward; releasing it restores the normal gear range. Works in Stock Auto,
  Driftify Auto and Manual whenever the custom drivetrain is enabled and not
  paused by Kerosene. OFF restores the stock brake/reverse behavior.
- **Reverse delay slider** in Transmission (0.00–1.00 s, step 0.05 s, default
  0.00 s): how long the reverse input must be held before reverse engages;
  0.00 s engages on the same frame as the press.
- **Same-frame Reverse Only fast path:** press/release detection and the gear
  range switch now run every tick instead of on the 20 Hz shift-update throttle
  (was up to ~50–100 ms of script-side lag before reverse engaged or released).
- **Reverse kick (removes the game's forward→reverse gear pause):** the
  gear-range native only clamps the gear indices; the transmission still
  blends its effective ratio and keeps selecting the forward ratio until the
  game decides to reverse. New driftify-core `rev` RPC pins the transmission's
  forward ratio index to the reverse index and the ratio blend to the reverse
  ratio every tick while Reverse Only is held, and restores the saved forward
  index on release. Reverse torque now applies on the press frame instead of
  after the stock gear-change pause (needs the rebuilt `driftify-core.asi`).
- Unlock, toggle and delay are saved in `driftify_cfg_v2`
  (`reverse_only_unlocked`, `reverse_only`, `reverse_delay`).

---

## 2026-12-30 — Rolling GitHub unstable build + LB/RB menu tabs no longer fire

### Fixed
- **F5 menu LB/RB tab switching in a car pulled out or fired a gun:** the
  controller preset maps LB/RB to keys also read as the game's next/previous
  weapon and drive-by attack. Restored the full gameplay block list while the
  menu is open (melee, weapon wheel/next/previous weapon, cover, jump/sprint/
  duck, movement, vehicle accelerate/brake/handbrake/horn/move) and added the
  car/boat/plane attack/aim action names, so LB/RB only switch menu tabs.

### Added
- **Rolling `unstable` prerelease for GitHub:** `.github/workflows/unstable.yml`
  runs on every push to `main` (and manual dispatch), builds the plugin,
  packages the mod with `tools\build_unstable.ps1` as
  `Driftify-Mod-unstable.zip`, and replaces the `unstable` prerelease asset.
  The zip carries `BUILD-UNSTABLE.txt` with the source commit and build time.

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
