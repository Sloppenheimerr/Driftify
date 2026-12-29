# Driftify — Changelog

All notable additions and changes to **Driftify** (GTA VI 1.0.2.1, stock VISE 1.2.x / Vodka Continued).
Official mod version: **0.0.1**. Newest entries are on top.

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
  (`vise_core.dll`, `plugins\vise-luau.asi`, `scripts\lib\ui_kit.luau`) and copies
  **only** `files\packages\driftify\` into `%LOCALAPPDATA%\vodka-continued`. It
  never touches VISE core/plugin/profile/ui_kit/config files. Legacy flat
  Driftify files are still moved to the backup folder; saved tiers are kept.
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
