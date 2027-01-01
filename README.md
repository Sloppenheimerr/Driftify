# Driftify - source

Discord: PimpinOverSimpin

Driftify is a drift and handling mod for **GTA VI 1.0.2.1** running on **stock VISE 1.2.x**
(Vodka Continued / LMB - LarpMoreBetter). Version **0.6.5**.

It adds per-car upgrade tiers and live handling sliders written straight into the game's
handling data, and a full drift toolkit around them: a Direct2D side menu (F5) and Tune page
(F6), drift scoring with tricks, a global leaderboard, teleport spots, a speedometer and
drift HUD, and optional driving assists.

Driftify ships as a one-folder VISE package (`packages\driftify\`) plus a small native helper
plugin (`driftify-core.asi`). It does **not** patch `vise_core.dll`: the plugin runs on
VISE's public C ABI and answers the Luau script's synchronous `driftify:rpc` host events.

## What Driftify does

**Build your car.** Per-car, 3-tier upgrades bought in the F5 menu or the in-game Mod Shop Driftify tab:
Drift Setup Kit, Drift Suspension, Steering Lock, Brake Bias, Reinforced Chassis and
Handbrake Force (Drift tab); Engine Power, Take-Off Acceleration, Top Speed, Brake Force and
grip upgrades (Launch Grip, High-Speed Grip, Front Grip, Rear Grip) (Handling tab). Every
upgrade starts from the car's captured stock values and can be reset to stock. The F6 Tune
page has a slider for every upgrade, per-car overrides, and a Prices tab to edit what
anything costs. Prices default to **free ($0)**.

**Drift scoring (ON by default; asked once at startup).** Each 20 Hz sample scores slide angle, speed,
driver intent and steering into a continuous slide quality: points = distance x quality x
angle bonus x distance multiplier, banked when you settle. Trick bonuses pay into the live
combo: manji transitions, 180/360/540/720 spins, donuts, and TRANSITION bonuses for chaining
trick families (e.g. a 180 caught into a reverse drift). A drift can **fail**: a hard crash
or a real spinout loses the live combo with a **DRIFT FAILED** banner naming the reason.
Reverse drifting (reverse gear, sliding backwards) is scored too. Everything is tunable from
Scoring and is locked to the standard config while sharing to the leaderboard.

**Global leaderboard (optional, join in-game).** Total Points, Highest Combo and Longest
Drift boards on a Cloudflare Worker + D1 backend, shown in the Club tab with your rank, the
top 10 and live status. Usernames are optional, public and fixed once chosen; you can stay
private, opt out or rejoin at any time. Admins can ban/unban players, post a notice and
reset the board (a new season: clients reset their local stats automatically).

**HUD and assists (HUD/tyre heat ON by default, assists optional OFF by default).** Speedometer and drift meter (compact card or
full drift card with slip bar, target, nose/travel arrows and assist line), plus optional
assists: progressive throttle, slope trim, engine-brake softening, Anti-Spin Guard (cuts
power at too much angle) and Drift Coast (a short throttle-lift freewheel carry, tuned per
car). A tyre heat model (wheel temperatures -> grip) with a TYRES card is available too,
along with a Clutch Kick button and Shift Lock.

**Drivetrain and gearbox.** Per-car Stock Auto / Driftify Auto (smart shifting, drift gear
control) / **Manual with rebindable keys (fully manual: only you shift, no auto up/down
shifts)**, a RWD/AWD/FWD drivetrain swap that rewires which
wheels are driven, Reverse Only, and a Kerosene drivetrain hand-off. Clutch Kick shows a
top-centre **CLUTCH KICK** popup when it fires (Shift Lock shows **SHIFT LOCK**).

**Teleport tab.** 7 built-in drift spots, up to 16 custom spots, a saved checkpoint with
keyboard and controller-combo hotkeys, and the warp logic built in.

**Defaults:** **Drift scoring, Speedometer HUD, Drift meter, Full drift HUD, Trick bonuses
and Tyre heat are ON by default**; all prices are $0. On the first F5 open the startup
prompts ask first for the leaderboard opt-in/out, then **"Drift scoring & HUD"**: Yes turns
on scoring + all drift HUDs/cards + tyre heat + trick bonuses (assists and drivetrain extras
stay untouched); No keeps those off. Assists (throttle, engine-brake, Anti-Spin Guard,
Drift Coast), Shift Lock, Reverse Only and custom drivetrain still spawn **OFF**; Options >
Disable all extras turns the scoring/HUD/heat set off too. Existing saves from the all-OFF
default build get the new defaults turned on once, then see the same startup question.

## What's new in 0.6.5 (changes since v0.6.2)

- **Plan A body/aero handling fields (plugin 0.3.10):** body block `0xB4E0F8B0`
  (`fMass`, `fInitialDragCoeff`, `CentreOfMassOffset` X/Y/Z,
  `InertiaMultiplier` X/Y/Z with W mirroring X) and aero block `0x42673D59`
  (`DownforceModifier`) are captured into stock, restored on reset, and exposed
  as F6 sliders (Drift Mass, Drift Drag, CoM X/Y/Height Trim, Inertia X/Y/Yaw,
  Downforce Modifier).
- **Options > Tier-free tuning:** ON ignores bought tiers and uses only the F6
  sliders (including the Drift Kit stage slider); F5 tier rows show Tier-free.
- **Drift Kit T2/T3 reworked:** no more reduce-grip or 1.2x power; T2/T3 add
  lightweight drift geometry (lower mass, drag, centre-of-mass height and
  roll/yaw inertia).
- **Teleport tab:** new **Undo teleport** row returns to the position before the
  last teleport; teleport rows show **Loading...** while the area streams.
- **Mod Shop fix:** VISE 1.2.5 has no `"*"` model wildcard; the manifest now
  lists the 213 verified road-vehicle model hashes, so the Driftify tab is no
  longer rolled back.
- **Plugin 0.3.10** and `tools/driftify_models.json` (model list used by the
  manifest generator).

## What's new in 0.6.2 (changes since v0.6.0)

- **Startup "Drift scoring & HUD" question:** after the first-run leaderboard opt-in/out
  prompt, the first F5 open asks whether to turn drift scoring on. **Yes** enables drift
  scoring, speedometer, drift meter, full drift HUD, tyre heat and trick bonuses (assists
  and drivetrain extras stay untouched); **No** keeps those off. Saved as
  `scoring_setup_decided`.
- **New defaults:** drift scoring, speedometer, drift meter, full drift HUD, trick bonuses
  and tyre heat now spawn **ON**; assists/drivetrain extras still spawn OFF; all default
  prices free ($0). Saves from the 0.6.0 all-OFF default build get these turned on once
  (`options_on_v3`) and then see the startup question.
- **Fixes:** Options menu rows now sync from the loaded config on startup and open;
  Options > Disable all extras no longer clears the Trick bonuses preference; score cards
  and trick popups show immediately when scoring/tricks are on.
- **Under the hood:** the Diagnostics self-test moved to `drift/selftest.luau` to keep
  `driftify.luau` under VISE's 262,144-byte per-file limit.
- The in-game Mod Shop page remains a known issue (see Known issues); buy upgrades in F5.

## What's new in 0.6.0 (changes since v0.5.1)

- **Drift Coast**, **global leaderboard** (Club tab panel, join/opt-out, Worker + D1,
  public /leaderboard page, admin page with bans, notice and reset) and leaderboard
  **seasons** (admin reset archives scores and resets every client's local stats).
- **Leaderboard scoring lock** (standard scoring while opted in), retuned Club rank ladder.
- **Reverse drifting** scoring, **TRANSITION** bonuses, speed-scaled trick bonuses, retuned
  manji and donut values, and a rebuilt **spin tracker** (360s/180s survive low speed and
  reverse gear; completion tolerance; 180 -> reverse drift -> 180 totals a 360).
- **Fail conditions** with a DRIFT FAILED banner: crash (velocity-vector based, works under
  god mode) and spinout (rotated out, slow and not rotating).
- **Drift Suspension fixed and re-enabled** (plugin 0.3.5); tyre cooling fix; teleport
  controller-combo bindings; debug-log toggle; Options > Disable all extras.
- **Options > Diagnostics > Run self-test:** one-button 13-check self-test (plugin,
  handling read/write, suspension, drivetrain, gearbox, natives, storage, modules,
  Mod Shop registration, leaderboard RPC, scoring) with PASS/FAIL/SKIP rows.
- **New defaults:** all optional extras spawn OFF; all default prices free ($0).
- **Manual is fully manual** (no auto upshifts at the limiter / downshifts at low rpm),
  shift presses latched every frame so quick taps always register; **Clutch Kick**
  overrides the assist trim (peak 2.0x) with a top-centre CLUTCH KICK popup; **spinout**
  detection is a bit stricter at low speed (3 m/s, 35 deg/s, 0.3 s hold).
- Plugin **0.3.9** (guard rejects sentinel pointers so VISE 1.2.5 stops logging
  first-chance exceptions, plus a crash-site logger), new modules `drift/coast.luau`,
  `drift/leaderboard.luau`, `drift/d2d_ui.luau`, and `leaderboard-worker/`.
- Full list: [CHANGELOG.md](CHANGELOG.md).

---

## Layout

This repository carries the **source only** (no tests, no build artifacts, no release zip).

| Path | What it is |
|---|---|
| `mod\packages\driftify\` | The mod package source: `vise.mod.json`, `scripts\driftify.luau` (entry), `scripts\lib\driftify_scoring.luau` (scoring + tricks core module, `require("@/driftify_scoring")`), `scripts\lib\drift\gearbox.luau` (drift gear control), `scripts\lib\drift\throttle.luau` (throttle/slope/engine-brake/nose guard), `scripts\lib\drift\hud.luau` (drift HUD card + trick popup text), `scripts\lib\drift\ui.luau` (slider numeric typing), `scripts\lib\drift\sliders.luau` (per-car slider ceilings), `scripts\lib\drift\upgrades.luau` (upgrade catalog + slider definitions), `scripts\lib\drift\fields.luau` (handling field lists), `scripts\lib\drift\profile.luau` (handling profile builder), `scripts\lib\drift\drive.luau` (Drivetrain layout helper), `scripts\lib\drift\steer.luau` (Steering Lock helper), `scripts\lib\drift\susp.luau` (Drift Suspension + Brake Bias helper, stock backfill), `scripts\lib\drift\heat.luau` (tyre heat model: cold/optimal/greasy temps + HUD data), `scripts\lib\drift\kick.luau` (Clutch Kick button + Shift Lock technique), `scripts\lib\drift\leaderboard.luau` (global leaderboard client, Club submenu, startup opt-in, seasons/reset, scoring lock, formatters), `scripts\lib\drift\coast.luau` (Drift Coast throttle-lift carry), `scripts\lib\drift\d2d_ui.luau` (Direct2D side-menu + input layer), `scripts\lib\drift\summary.luau` (APPLY log summary), `scripts\lib\drift\selftest.luau` (Options > Diagnostics self-test), `scripts\lib\drift\teleport.luau` (teleport spots, checkpoint, warp), `modshop\driftify.modshop.json`. `plugin\build.ps1` writes the built `plugins\driftify-core.asi` into this folder |
| `plugin\driftify_core.cpp` | Source of `driftify-core.asi` (handling fields, clone, gearbox, gear telemetry, RPC bridge, `driftify:ui` / `driftify:hud` events) |
| `plugin\driftify_overlay.hpp` | Direct2D + DirectWrite side-menu/HUD renderer and click-through layered overlay window/threads |
| `plugin\build.ps1` | Builds the plugin with MSVC x64 (`plugin\bin\driftify-core.asi`) and copies it into the package folder and `dist\` |
| `third_party\vise\include\vise.h` | VISE public C ABI header (needed to build the plugin) |
| `third_party\vise\LICENSE` | VISE MIT license text |
| `tools\gen_modshop_manifest.js` | Regenerates `modshop\driftify.modshop.json` (42 parts) byte-for-byte |
| `tools\build_unstable.ps1` | Builds the plugin and packages the share layout (incl. `scripts\lib\**`) as `dist\Driftify-Mod-unstable.zip` (used by the GitHub workflow) |
| `tools\build_release.ps1` | Builds the release share package `dist\Driftify-Mod.zip` (attached to GitHub releases) |
| `.github\workflows\unstable.yml` | On every push to `main`, builds the mod and updates the rolling `unstable` pre-release |
| `installer\` | Copies of the distribution installer (`Install-Driftify.ps1` / `.bat`) |
| `leaderboard-worker\` | Cloudflare Worker + D1 source (`worker.js`: leaderboard with seasons, submit, withdraw, public `/leaderboard` page, admin page with ban/unban, notice, reset and `history` archive) and deploy notes (`README.md`) |
| `CHANGELOG.md` | v0.6.5 lists changes since v0.6.2; v0.6.2 lists changes since v0.6.0; v0.6.0 lists every change since v0.5.1; older history follows below |
| `CHANGELOG-full-history.md` | Older changelog history (up to the last posted website build) |

The offline test harnesses (`tests\`, `plugin\test\`), the prebuilt plugin and the
share package/zip (`Driftify-Mod\`, `Driftify-Mod.zip`) are kept locally on the
author's Desktop and are **not** part of this repository.

The share package itself (`Driftify-Mod\` + `Driftify-Mod.zip` on the Desktop)
contains only `files\packages\driftify\` plus the installer, README/NOTICE/LICENSE
and reference plugin source. It does **not** bundle VISE: users install VISE
1.2.x separately (source: https://github.com/letilav0/VISE/tree/v1.2.0) and the
Driftify installer copies only `packages\driftify\` into their existing VISE
folder.

---

## Install

Driftify is a VISE **package**: the folder `packages\driftify\` goes inside the
VISE root (the folder that contains `vise_core.dll`, `scripts\` and `plugins\`).
Never unpack the files loose into the VISE root â€” a loose `scripts\driftify.luau`
cannot load its modules (`require() package modules are only available inside a
package`) and a loose `plugins\driftify-core.asi` is loaded twice.

| Host | VISE root | Package path |
|---|---|---|
| Vodka Continued | `%LOCALAPPDATA%\vodka-continued` | `%LOCALAPPDATA%\vodka-continued\packages\driftify\` |
| LMB v0.9.x (current) | `%LOCALAPPDATA%\larp-more-better` | `%LOCALAPPDATA%\larp-more-better\packages\driftify\` |
| LMB v0.8.x and older | `%LOCALAPPDATA%\larp-more-better\bin` | `%LOCALAPPDATA%\larp-more-better\bin\packages\driftify\` |

**Easiest:** extract the zip and run `Install-Driftify.bat`. **VISE must
already be installed in the folder you choose** (it needs `vise_core.dll` and
`plugins\vise-luau.asi`; Driftify does not install VISE). The installer detects
Vodka Continued and LarpMoreBetter (LMB), shows them with their VISE version and
lets you pick one target. Use **[F] Find another folder...** for an unrecognized
runner (it accepts the runner folder or its direct VISE subfolder such as
`bin`), **[A]** to install to all detected runners, or **[Q]** to quit. It copies
`packages\driftify\` and moves any loose Driftify files to a
`_driftify_backup_<time>` folder. For scripts: `-TargetDir <vise-root>` skips the
menu, and `-All` installs to every detected runner.

**Manual:** copy the zip's `files\packages\driftify\` folder into
`<VISE root>\packages\driftify\`. The folder must contain:

```
packages\driftify\
  vise.mod.json
  modshop\driftify.modshop.json
  plugins\driftify-core.asi
  scripts\driftify.luau
  scripts\lib\driftify_scoring.luau
  scripts\lib\drift\gearbox.luau
  scripts\lib\drift\throttle.luau
  scripts\lib\drift\hud.luau
  scripts\lib\drift\ui.luau
  scripts\lib\drift\sliders.luau
  scripts\lib\drift\upgrades.luau
  scripts\lib\drift\fields.luau
  scripts\lib\drift\profile.luau
  scripts\lib\drift\drive.luau
  scripts\lib\drift\steer.luau
  scripts\lib\drift\susp.luau
  scripts\lib\drift\heat.luau
  scripts\lib\drift\kick.luau
  scripts\lib\drift\coast.luau
  scripts\lib\drift\leaderboard.luau
  scripts\lib\drift\d2d_ui.luau
  scripts\lib\drift\summary.luau
  scripts\lib\drift\teleport.luau
```

**VISE 1.2.x must already be installed** in the target folder (LMB: Install VISE
on the launcher). Restart the game, wait for VISE to load, then press F5 (or
LB + D-Pad Right) to open Driftify.

---

## How it works

- **Global leaderboard Worker:** `leaderboard-worker\worker.js` (Cloudflare
  Workers + D1 free tier) stores scores and bans, serves the line-format
  leaderboard to the plugin, and hosts the `/admin` moderation page. Deploy
  it once and set the `ADMIN_PASSWORD` secret; the mod talks to
  `https://driftify-leaderboard.driftify.workers.dev` by default (see
  `leaderboard-worker\README.md`).
- `scripts\driftify.luau` is the mod logic: the Direct2D side-menu model and
  navigation (main F5 page: Drift / Handling / Stats / Club / Teleport; separate Tune page:
  Sliders / Prices; submenus, numeric price keypad), per-car tiers keyed by
  `<model>|<plate>`, mod-shop labels and price sync, the drivetrain controller
  and the speedometer HUD.
- The F5 menu is rendered by `driftify-core.asi` with **Direct2D + DirectWrite**
  (`plugin\driftify_overlay.hpp`): the script sends the current screen as a
  view-model on the `driftify:ui` host event and the plugin draws a compact
  click-through side panel (left edge, modern GTA IV style) in its own layered
  window owned by the game window â€” no Present hook and no `ui_kit` page
  rendering. The **drift combo meter, speedometer, tyre temperature card and
  startup/update notice cards are Direct2D too** (drawn by the same renderer
  from the `driftify:hud` view-model), and the script no longer requires
  `ui_kit` at all.
- **Startup loading report:** the first tick shows a click-through top-centre
  card with a progress bar: saved settings â†’ Driftify Core connection â†’ Mod Shop
  labels â†’ Mod Shop page. It then turns green and shows **"Driftify Loaded"**
  with **"Press F5 or LB+Right"** (or the current rebind) for 4.5 seconds. The
  report pauses while the F5 menu is open.
- **Update notification:** once per session, after the loaded message, the
  plugin asks GitHub for `Sloppenheimerr/Driftify`'s latest stable release in a
  background WinHTTP request (never blocks the game tick, downloads or writes
  nothing). If the release tag is newer than `vise.mod.json`'s `version`, an
  amber card says **"Driftify needs an update"**, shows current and latest
  versions, and points at the GitHub releases page for 12 seconds. Offline or
  failed checks stay silent; equal/older releases show nothing.
- **Tune page (F6 or LB + D-Pad Left by default):** a separate Direct2D page
  with **Sliders** and **Prices** tabs. Sliders cover every upgrade per car:
  Drift Kit stage 0-3, Engine Power x0.10-20.00, Low-Speed Traction x0-1000
  (stock = 1.00), High-Speed Traction x0-2000, Front Grip x0-2000, Rear Grip
  bias -3..+3 (x0.50-1.75), Take-Off Acceleration, Top Speed +0-100%, Steering
  Lock x0.50.. (multiplies the game base incl. the Drift Setup raise), Drift
  Suspension x0.50.. (damper damping + anti-roll, lowers ride height), Brake
  Bias x0.50.. (front share; below 1.00 = more rear trail-brake), Brake Force,
  Handbrake Force, Reinforced Chassis deformation x0-10 and the plugin 0.3.10
  body/aero sliders: Drift Mass x0.50-1.50, Drift Drag x0-2, CoM X/Y Trim
  +/-0.5 m, CoM Height Trim +/-0.25 m, Inertia X/Y (roll/pitch) x0.30-2, Yaw
  Inertia x0.30-2 and Downforce Modifier -5..+5. **Options > Tier-free
  tuning:** ON ignores bought tiers and uses only the F6 sliders (Drift Kit
  slider still works); saved tiers are kept and return when turned OFF.
  Absolute sliders run to the plugin field limits; multiplier sliders top out at the
  per-car ceiling (the value that hits the field max). **Slider interval** (top
  row, 1 / 5 / 10 / 25 / 50 / 100) sets how many steps one left/right press
  moves on big-range sliders; small ladders (Rear Grip, Drift Kit) always move
  one tick per press. Accept on a slider opens a numeric keypad (decimal, and
  minus where the range allows). Sliders show the car's tier value until moved;
  moving one saves a per-car override (matching the tier value again clears it).
  **Reset sliders to tiers** clears overrides on the current car (two-step
  confirm), and **Reset car to stock** clears them too. The tune shortcut is
  rebindable in Options and stays distinct from the main menu shortcut.
- **Teleport tab (F5 > Teleport, `scripts\lib\drift\teleport.luau`):** self-contained,
  no other mod required. Lists 7 **built-in drift spots** (Gelhorn Drag Parking
  Lot, VCIA Loops, Panos Plaza Lot, Go-Kart Track, Mnt Kal Downhill Turns,
  Gelhorn RW Access Roads, Millport Dock) and up to 16 **custom spots** (Save
  current spot..., rename/delete in each spot's submenu). **Set checkpoint / Return to checkpoint** save and warp back
  to your current position; **Undo teleport** returns to where you were before the last teleport.
  Every teleport row shows **Loading...** while the destination streams. Both
  checkpoint actions have **bindable keys and controller combos,
  default Unbound** (pick the key in the row, press a key to bind, 8 s timeout;
  keys already used by the menu/tune/shift shortcuts are rejected. **Set
  checkpoint pad** / **Return checkpoint pad** cycle through 18 two-button
  combos - LB/RB + D-pad, LB/RB + face buttons, LS+RS - skipping combos used by
  the menu/tune shortcuts; **Clear checkpoint keys** clears both keyboard and
  controller bindings). Warps use the streaming-collision
  flow (`LOAD_SCENE_START_SPHERE`, `SET_FOCUS_POS_AND_VEL`,
  `REQUEST_COLLISION_AT_COORD`, `SET_ENTITY_COORDS_NO_OFFSET`,
  `SET_VEHICLE_ON_GROUND_PROPERLY`); heading is radians. Works in a vehicle or
  on foot; positions are clamped to the Leonida map bounds.
- **Full drift HUD + trick popup + driving assists:** Options > **Full drift HUD**
  (ON when you answer Yes to the startup "Drift scoring & HUD" question; can be
  toggled in Options) shows the full
  drift card - state pill (IN TARGET / NEAR LIMIT / ROTATION), slip-vs-target
  bar 0-90 deg with green/amber/red zones, nose-vs-travel arrows + yaw arc and
  the ASSIST line; OFF uses the compact card. A transparent top-centre popup
  shows the current trick name. Assists (all optional and OFF by default):
  **Throttle assist** (Off / Progressive / Progressive + slope), **Engine-brake
  softening**, **Anti-Spin Guard** (Off / Soft / Medium / Strong), downhill
  handbrake softening (HB SOFT), Clutch Kick / Shift Lock indicators (KICK /
  SHIFT LOCK), **Drift gear control** (Off / Hold / Smart in Driftify Auto) and
  F5 > Drift Assists > **Drift Coast** (per-car throttle-lift freewheel carry:
  Drift Coast ON/OFF, Carry time, Coast power, Rear looseness; default OFF,
  saved in `driftify_coast_v1`).
- **Tyre heat model (Options or Drift Assists > Tyre heat model, ON by default; the startup question also sets it):**
  `scripts\lib\drift\heat.luau` tracks four wheel temperatures (FL/FR/RL/RR,
  deg C): rear heat from wheelspin, handbrake, sliding and throttle load;
  front heat from lateral load, braking and rolling; airflow cools them.
  Starting cold (45 C), tyres lose up to 10% grip below 70 C, are optimal
  between 70-100 C, and fade to 84% (greasy) by 135 C. The rolling baseline
  heat scales with speed (0 parked, 1 at ~14 m/s), so parked or slow tyres cool
  toward ambient while gentle driving settles around 60-75 C (WARMING/OPTIMAL)
  and burnouts still heat the rears. The front/rear axle grip factors scale
  the car's profile tyre targets (`fTyreFrictionFront/Rear` + the six grip-cap
  fields) on top of tiers and sliders; the unheated base is restored on
  leaving the car, the grip fields are re-asserted at 4 Hz while heat or a
  grip tier/slider is active, and entering a car resets to cold before the
  profile applies. A compact bottom-right **TYRES** HUD card above the
  speedometer (bottom-right if the speedo is hidden) shows state (COLD < 58 /
  WARMING < 70 / OPTIMAL / HOT > 100 / GREASY > 112; hottest tyre decides
  HOT/GREASY), temps bucketed to 2 C at max 4 updates/s and colour bars.
  With the model off the 20 Hz update is a no-op and repeated applies skip
  the tyre-field read. The toggle is saved separately (`driftify_heat_v1`).
- **Clutch Kick + Shift Lock (F5 > Transmission submenu, `drift/kick.luau`):**
  - **Clutch Kick** button (bindable key default **C**, pad default **None**;
    cycles in Transmission): while in a vehicle, dumps a brief torque surge on
    top of the throttle controller's power write - base power x~1.75 at press,
    decaying to x1.0 over 0.55 s (1.0 s cooldown, works in every transmission
    mode, also from standstill for burnouts). The power write is the same
    `fCheatPowerIncrease` path as the throttle assists; the drift card ASSIST
    line shows `KICK` while active.
  - **Shift Lock** toggle (default OFF): in **Manual** mode, a high-speed
    downshift (Q / D-pad Down, speed >= 7 m/s) is allowed up to 1.25x the rev
    limit (normal guard: limit - 400) and bites the rear tyres for ~0.28 s via
    the game's handbrake native (`VEHICLE::SET_VEHICLE_HANDBRAKE`, a control
    input modifier on C0C, re-asserted at 20 Hz then cleared). In **Driftify
    Auto** the same downshift key is a one-shot Shift Lock: it drops one gear
    for 1.0 s (predicted rpm <= 1.15x limit) while biting the rear, then Auto
    resumes. 0.5 s lock cooldown; always released on expiry, leaving the car,
    switching cars or toggling Shift Lock off. The drift card ASSIST line
    shows `SHIFT LOCK` while active (the compact card's third line flashes
    KICK / SHIFT LOCK too).
  - Bindings/toggle are saved separately in `driftify_kick_v1`.
- **Drift scoring & Club (ON by default - Options > Drift scoring; asked on first F5 open):**
  every 20 Hz sample produces a smoothed **slide quality** (0-1) from slip
  angle, speed, driver intent (throttle / handbrake / feint, 0.30 s intent
  grace) and steering (0.30 s grace), with a small penalty for rotating out
  fast at a big angle. A slide needs at least 6 m/s (~22 km/h), 15-155 deg
  slip (deep angles score; straight reverse is excluded) and 0.12 s of hold to
  start scoring. Points = 10 x metres slid x quality x distance multiplier
  (steps every 15 m of quality-weighted slide, +0.5 per step, cap x5.0) x
  angle bonus (x1.0 at 15 deg to x2.0 at 60 deg). A combo banks only after
  **1.4 s settled**: neutral crossings, transitions, brief throttle lifts and
  spin pauses pause scoring but keep the combo alive. Throttle/brake/handbrake
  are read as 0-1 analog triggers (`PAD::GET_CONTROL_NORMAL`) and steering from
  the analog pad axis, with keyboard and digital fallbacks. The log names the
  gate that paused a combo (`DRIFT GAP reason=...`, `DRIFT RESUME`) and any
  fail (`DRIFT FAILED reason=crash|spinout ... lost=...`). The logic lives in
  `scripts\lib\driftify_scoring.luau` (`SC.cfg` holds every tunable).
- **Fail conditions:** a live combo can **fail** and lose its points (never
  banked) with a **DRIFT FAILED** banner (CRASHED / SPUN OUT) for 2.5 s, a
  status line message, a 1.2 s scoring lock and cleared trick/spin state.
  - **Crash:** on a new contact, a 3D velocity-vector change `dv >=
    crash_speed_drop` (default 3.0 m/s) or a scalar speed drop of that size
    counts as a hard impact - this works under god mode / Kerosene auto-repair
    where the car takes no damage. Health loss (8 pts) is still checked too;
    light scrapes without a real velocity change are ignored.
  - **Spinout:** the car rotated past `spinout_slip` (90 deg) and did not
    recover: still deep while slow (below 3 m/s) and no longer rotating
    (`|yaw| < 35 deg/s`) for 0.3 s. A car that keeps rotating at low speed and
    reverse drifts never fail as spinouts; at low speed an active spin episode
    stops shielding the driver once rotation stops (fails right away instead of
    waiting out the 2 s spin pause).
- **Trick bonuses (into the live combo):** trick bonuses are **speed-scaled**
  (`trick_min_scale` 0.30 at `min_speed`, full at `trick_full_speed` 25 m/s) so
  slow tricks cannot farm full value. **Manji** / transition chains (+150 x
  chain, cap x5; 3.0 m committed slide, 12 deg hysteresis, and a 90 deg manji
  max slip guard so a spin is never paid as manjis). **Spins**
  180/360/540/720 (+150/+500/+900/+1400) use the signed slip sweep with a
  20 deg completion tolerance (a real 360 pays at 340 deg); the episode pauses
  (not resets) below 4 m/s for up to 2.0 s, expires after 1.6 s without
  rotation, and survives reverse gear (the back half of a 360 is travelled
  backwards in gear 0): a settled reverse drift holds the sweep, so
  `180 -> reverse drift -> 180` still totals a 360. **Donuts** (+200 per
  revolution after 0.5 s steady rotation at 6-14 m/s). **Reverse drifting**
  (reverse gear, travelling backwards while sliding) is scored on `180 - slip`
  with its own 3 m/s speed gate and `reverse_mult` (default x1.00), and pays no
  spin / manji / donut tricks. **Transitions:** chaining two different trick
  families (SPIN, REVERSE, MANJI, DONUT) within 2.5 s pays a TRANSITION bonus
  (default 200, e.g. `TRANSITION SPIN>REVERSE`). Additive trick-multiplier
  hooks are wired but 0.0 for now (bonus points only).
- **F5 > Scoring (also Club > Scoring):** presets **Casual / Balanced /
  Strict**, live sliders for Min speed, Min slip, Combo grace, Points per
  metre, Angle bonus max, Distance mult cap, Trick bonus scale, Trick
  full-speed, Trick min scale, Manji slip / max slip / min slide, Spin
  reversal / low-speed hold / tolerance, Spinout angle / speed / hold, Reverse
  drift mult, Transition bonus and Crash speed delta, plus a Trick bonuses
  toggle and a Reverse drifting toggle. Changes apply on the next sample and
  are saved in `driftify_scoring_v1`. While sharing to the global leaderboard
  the whole scoring config is locked to the standard "Balanced" values and
  these rows are disabled; personal tuning returns on opt-out.
- **Global leaderboard (Club tab, `scripts\lib\drift\leaderboard.luau`):**
  - **Right panel:** while the Club tab is open, a Direct2D panel on the right
    edge (same rounded card size/height as the left menu panel) shows the
    selected board title, your rank + score, LIVE/CACHED/OFFLINE status and
    the top 10 rows (clipped to the panel bottom, your row highlighted).
  - **Boards / units:** **Total Points** (all banked points), **Highest
    Combo** (best single banked combo) and **Longest Drift** (longest single
    drift, stored canonically in metres and shown in **feet** by default or
    **metres** via the Units option).
  - **Startup opt-in:** the first F5 open shows a Leaderboard prompt: **Join
    - enter a username** (in-menu keyboard, 1-16 chars) or **No
    thanks - stay private**. Immediately after that choice, a **Drift scoring &
    HUD** prompt asks whether to turn on drift scoring: **Yes** enables drift
    scoring, speedometer, drift meter, full drift HUD, tyre heat and trick
    bonuses (assists and drivetrain extras are left untouched); **No** keeps
    those off. Both choices are remembered. The leaderboard choice is saved in
    `driftify_lb_v1`; opt back in later from **Club > Leaderboard**. The
    prompt warns that usernames are public, using your real name is not
    encouraged, and usernames are fixed once chosen (they cannot be changed,
    including after opting out and back in).
  - **Club > Leaderboard submenu:** Status line, Board, Distance units,
    Display name (read-only, shows locked name), **Opt out of leaderboard** /
    **Opt back in** (or Join leaderboard before first join), and Refresh now.
    Opting out deletes your row on the Worker and clears your cached entry;
    opting back in resubmits your current stats with the same locked name
    without reopening the name keyboard. A banned player id sees
    `BANNED FROM LEADERBOARD` and submissions are rejected.
  - **Live cadence:** fetches when Club opens, right after each banked combo
    (which submits combo/career/best distance/car/avg angle/mult), every ~5 s
    while Club stays open, and on Refresh now. The last snapshot per board is
    cached in `driftify_lb_cache_v1` for offline viewing; responses come back
    as plain lines from the Worker (no JSON parser in C++).
  - **Seasons / reset:** the Worker keeps a backend-only scoring season. The
    admin **Reset leaderboard** button (`/admin`, confirmed) archives the
    finished season's rows into `history`, clears the live board and bumps the
    season (bans are kept; the season number is never shown in game). Clients
    read the season from every response plus a 60 s background probe and a
    startup probe; when it changes they reset their local Club stats (points,
    rank, best combo, earned), best distance and cached boards so old totals
    are never re-submitted. Submits carry the client season and outdated
    clients are rejected with HTTP 409.
  - **Scoring lock:** while opted in, scoring is standardized to the full
    standard ("Balanced") config so Total Points and Highest Combo are
    comparable across players; the Scoring menu rows are disabled while locked
    and personal tuning returns on opt-out.
  - **Networking:** the plugin's background WinHTTP worker (no game-thread
    stalls) calls `https://driftify-leaderboard.driftify.workers.dev`
    (`DRIFTIFY_LB_URL` overrides it for local tests). The Worker (`DB` D1
    binding) auto-creates `scores` / `bans` / `settings` / `history` and
    exposes `/admin` for ban/unban, the confirmed Reset (archive + season
    bump) and a **custom message** (NOTICE at the bottom of the in-game
    leaderboard panel and the public page; blank = hidden, max 200 chars) all
    protected by the `ADMIN_PASSWORD` secret, plus a public `/leaderboard`
    browser page listing all ranked players with board tabs (Total Points /
    Highest Combo / Longest Drift), High to Low / Low to High sorting, and a
    feet/metres toggle for Longest Drift; see `leaderboard-worker/README.md`
    and `leaderboard-worker/worker.js` for the source to deploy. Banning is
    best-effort: deleting local storage creates a new anonymous player id.
  - **Disable all extras:** the first row in **Options** (two-step confirm)
    turns off scoring/tricks, assists (throttle, engine-brake, anti-spin),
    speedometer/drift-meter/full-HUD cards, debug log, tyre heat, custom
    drivetrain (Driftify Auto/Manual -> Stock), Reverse Only, Shift Lock and
    Drift Coast; upgrades, sliders, drivetrain swap and menus stay usable.
    The toggles are saved immediately and the menu rows update in place.
    All default prices are $0; fresh installs start with scoring + drift HUDs
    + tyre heat ON and assists OFF, and the first F5 open asks the leaderboard
    and "Drift scoring & HUD" questions.
- Upgrades (per specific car, 3 tiers each, unconditional unless noted):
  **Drift tab:** **Handbrake Force** (`fHandBrakeForce` x1.25/1.60/2.00),
  **Steering Lock** (`fSteeringLock` x1.10/1.20/1.30; multiplies the game's
  current steering base, so it stacks on the steering-lock raise from the game's
  Drift Setup item), **Drift Suspension** (damping
  `fSuspensionCompDamp`/`fSuspensionReboundDamp` and `fAntiRollBarForce`
  x1.15/1.30/1.50, ride height `fSuspensionRaise` drops 0.015/0.030/0.050 m;
  applied to both front and rear `SuspensionInfo` blocks, anti-roll floors at
  0.15/0.30/0.50 on cars whose stock bar force is 0), **Brake Bias** (`fBrakeBias` x0.92/0.84/0.76; more rear trail-brake rotation,
  cars with stock bias 0 tune from 0.55 and restore 0 when removed) and
  **Reinforced Chassis** (`fDeformationScale` x0.75/0.50/0.25).
  **Handling tab:** **Engine Power** (x1.4/1.9/2.5), **Take-Off Acceleration**
  (final drive x1.15/1.30/1.50 **and** `fInitialDriveMaxFlatVel` by the same
  multiplier - same top speed, more wheel torque; leaves the gearbox on Stock
  Auto), **Top Speed** (+8/16/25% plus max flat vel x1.096/1.192/1.30) and
  **Brake Force** (`fBrakeForce` x1.15/1.30/1.50). **Traction submenu (Handling):**
  **Low-Speed Traction** (launch wheelspin x0.50/0.20/0), **High-Speed Traction**
  (all tyres x1.40/1.5625/1.75), **Front Grip** (front-axle tyres
  x1.20/1.45/1.75) and **Rear Grip** (rear-axle tyres x1.20/1.45/1.75; its
  slider is the signed bias -3..+3: x0.50/0.65/0.80/1.00/1.20/1.45/1.75).
  All tyre fields work through the same stock capture / apply / revert
  pipeline, so Reset car to stock restores them.
- Drift Kit tiers: **T1 Drift Kit** only fits the real Drift Setup item (which
  itself raises the game's steering lock; the Steering Lock upgrade multiplies
  on top of that raised base). **T2** adds lightweight drift geometry: mass
  x0.92, initial drag x0.82, centre-of-mass height -0.04 m, roll inertia x0.96
  and yaw inertia (Z) x0.92. **T3** adds the full drift geometry: mass x0.82,
  initial drag x0.65, centre-of-mass height -0.08 m, roll inertia x0.90 and
  yaw inertia x0.82 (no reduce-grip flag and no power bump). The mass, drag,
  centre-of-mass, inertia and downforce fields use the body/aero handling
  blocks (`0xB4E0F8B0` / `0x42673D59`, plugin 0.3.10) and are captured into
  stock and restored on reset like every other field. Steering Lock stays
  active across Drift Setup add/remove (the stock base is refreshed
  automatically), and Brake Bias is re-asserted after the Drift Setup rebuild
  (and at 4 Hz while fitted); Drift Suspension is re-asserted the same way.
  Drift Kit no longer takes over inputs or changes the default transmission
  mode; Stock Auto stays the default for cars with no saved mode.
- Transmission submenu (Handling tab): per-car **Stock Auto / Driftify Auto /
  Manual** gearbox, shift RPM thresholds and rebindable shift keys/pads (custom
  drivetrain modes tested working). **Reverse Only** is a one-time purchasable
  unlock (default $5,000, editable on the Prices tab) that reveals an ON/OFF
  toggle and a **Reverse delay** slider (0.00-5.00 s, default 0.00). ON pins
  the game's own gear range to reverse (index 0) while the brake/reverse input
  is held (digital press, or analog pull > 0.12), but only when the car is
  slow (< 3 m/s) or already rolling backwards - at forward speed the brake
  pedal stays a normal brake. The stock range is restored on release; while
  held the clamp is re-asserted every 0.5 s, a stale reverse-only lock is
  restored by a tick self-heal, and **Reset gearbox range** restarts a stalled
  engine.
- Drivetrain submenu (Handling tab): one-time unlock (default $5,000, editable
  on the Prices tab) then a per-car **RWD / AWD / FWD** cycle. The swap writes
  `fDriveBiasFront` (traction/stability split) **and** the per-wheel drive
  weights / driven flag (`CWheel+0x1188` drive data `+0x04`, bit `0x10` of
  `CWheel+0x1198`), which is what actually selects the driven axle(s) in GTA VI.
  It takes effect immediately while you stay in the car; stock values are
  restored on reset/revert. While active, cars of the same model nearby share
  the model's drive weights, so they drive the same way.
- **WIP labels:** removed from Reverse Only / Reverse delay, Take-Off
  Acceleration and Kerosene drivetrain in this build after the fixes below
  (pending in-game verification). Low-Speed Traction, High-Speed Traction and
  Drivetrain Swap were already out of WIP (working).
- Low-level handling access goes through `CORE` / `core_call` in the script:
  it emits `driftify:rpc` on VISE's host event bus, and the plugin emits
  `driftify:rpc_res` synchronously on the script tick thread.
- `driftify-core.asi` RPC ops:
  - `get` `{h, f}` â†’ `{ok, v, r, a, b}` â€” read a handling field (brake/steer
    block, C01/C10/C0C/C11/C12/C16/C2E components, gearbox final drive).
  - `set` `{h, f, v}` â†’ `{ok}` â€” write a field; first `handling_data` write
    clones the shared `CHandlingData` (`C10+0x18`, 0xF8 bytes) for that car;
    `fGravity` writes are refused.
  - `get_many` `{h, fs}` â†’ `{ok, vs}` â€” one RPC reads a comma-separated list
    of up to 48 field hashes (stock capture, profile apply prefetch, batched stock backfill).
  - `set_many` `{h, fs, vs}` â†’ `{ok, vs}` â€” one RPC writes a comma-separated
    list of up to 48 field hashes with values and returns the readback values
    (2048-byte response buffer).
  - `raw` `{h, o}` / `braw` `{h, o}` â†’ read-only f32 probes (`CHandlingData`
    0x000â€“0x1000 / brake block 0x000â€“0x210).
  - `drive_layout` `{h, m}` â†’ `{ok, m, a, own, n, d}` â€” wheel drivetrain
    override: `m` 0 stock (restore), 1 AWD, 2 RWD, 3 FWD; returns the verified
    mode, applied flag, the car's own stock layout, wheel count and driven
    count. Keeps the stock drive-weight/flag baseline and rewrites the drive
    weights (average stock weight on driven wheels, 0 on the rest) and the
    `0x10` flag at `CWheel+0x1198`. The previous car is restored when the active
    vehicle changes or `m=0` is requested; the `gear` RPC re-asserts an active
    layout.
  - `gear` `{h}` â†’ `{g, c}` current gear + gear count (also re-asserts an
    active drivetrain wheel layout); `ratio` `{h, g}` â†’ gear ratio table entry.
  - `kero` â†’ `{p, e}` Kerosene (ViceHook plugin) drivetrain state: `p=1` when
    `<data>\plugins\Kerosene\drivetrain.ini` exists (found walking up from the
    plugin's own folder, or the `DRIFTIFY_KERO_INI` override path) and `e=1`
    when it says `enabled=1`. Driftify polls it at 4 Hz, pauses its custom
    drivetrain while Kerosene's Drivetrain & Sound is active, suspends its
    final-drive watcher while paused (re-armed on resume), and keeps the last
    known state across transient RPC failures.
  - `ping` â†’ plugin version.
- The plugin verifies the game image prologues/RVAs for build 1.0.2.1 at bind
  and calls the game's own resolver/map functions only inside SEH guards.
  If the image does not match, it logs a bind error and all RPCs answer `ok:0`
  (nothing is written).

### Behaviour notes (verified live on 1.0.2.1)

- **Engine power:** the plugin writes the absolute multiplier `m` as the delta
  `m - 1.0` to `C0C+0xB8` and sets the active byte `C0C+0xD9 = 1`; the game
  copies it to the live delta `C0C+0x78` and clears the active byte. The `get`
  RPC returns `1 + pending delta` while a write is pending and `1 + C0C+0x78`
  otherwise, so the script can verify the write and "Reset car to stock"
  restores 1.0x. Each vehicle has its own `C0C` component and its own cloned
  handling data (`C10+0x18`), so the upgrade never carries to another car.
- **Top Speed:** `MODIFY_VEHICLE_TOP_SPEED` sets `C01+0x460` (pct). The
  physics update sets the max-speed factor `C10+0x8C = 1 + pct/100` and divides
  the final drive `C10+0x88` by it. The script writes the transmission final
  drive as `(stock x Take-Off) / (1 + pct/100)` (computed from the requested
  top-speed pct, so Top Speed changes/resets never use a stale divisor) and the
  plugin final-drive watcher (fed by the 4 Hz `gear` RPC, including Stock Auto
  with the speedometer hidden) keeps
  `(stock Ã— Take-Off) Ã· live max-speed factor` and a tick watcher keeps
  `stored final drive Ã— max-speed factor == stock Ã— Take-Off`.

---

## Build

Prerequisites (Windows x64):

- Visual Studio 2022 Build Tools with the C++ x64 toolset (`cl.exe`, `vcvars64.bat`).
- Node.js (only for the ModShop manifest generator).

```powershell
# 1. Plugin -> plugin\bin\driftify-core.asi, dist\driftify-core.asi,
#    mod\packages\driftify\plugins\driftify-core.asi
powershell -ExecutionPolicy Bypass -File plugin\build.ps1

# 2. Mod-shop manifest (reproduces the shipped file byte-for-byte)
node tools\gen_modshop_manifest.js
```

`plugin\build.ps1` accepts `-VcVars <vcvars64.bat>` and `-SdkInclude <vise.h folder>`
if auto-detection does not find your toolchain. The offline tests are local
tooling (not shipped in this repository).

Keep `scripts\driftify.luau` under **262,144 bytes** (VISE's default
`max_source_bytes`): a larger package entry file is skipped at load with only a
`Luau package not loaded ... over the 262144-byte source limit` warning, so the
menu, HUD cards and startup notices all disappear. Package-local modules under
`scripts\lib\` have the same per-file limit and are loaded with
`require("@/<name>")`; bare `require("name")` resolves VISE's shared
`scripts\lib` instead. `tools\build_unstable.ps1` and `tools\build_release.ps1`
fail the build above that limit and copy `scripts\lib\**` into the package, and
`.gitattributes` keeps `*.luau` LF on checkout so Windows CRLF conversion cannot
push it over.

### Unstable build (GitHub)

Every push to `main` (or a manual run of the **Unstable build** workflow) builds
`driftify-core.asi`, packages the mod with `tools\build_unstable.ps1` and replaces
the rolling prerelease at:

**https://github.com/Sloppenheimerr/Driftify/releases/tag/unstable**

Download `Driftify-Mod-unstable.zip`, extract it and run `Install-Driftify.bat`.
The zip contains `BUILD-UNSTABLE.txt` with the source commit and build time.
The release is a prerelease rebuilt on every push to `main`; it is not a stable
release.

To make the same zip locally:

```powershell
powershell -ExecutionPolicy Bypass -File tools\build_unstable.ps1
# -> dist\Driftify-Mod-unstable.zip  (add -SkipPluginBuild to reuse the built .asi)
```

### Release build

```powershell
powershell -ExecutionPolicy Bypass -File tools\build_release.ps1
# -> dist\Driftify-Mod.zip  (add -SkipPluginBuild to reuse the built .asi)
```

The release zip is attached as the `Driftify-Mod.zip` asset of the named GitHub
release (`v0.6.5` for version 0.6.5).

---

## Updating the installed mod / distribution

- Installed package: `%LOCALAPPDATA%\vodka-continued\packages\driftify\`
  (`%LOCALAPPDATA%\larp-more-better\packages\driftify\` in LMB v0.9.x, or
  `%LOCALAPPDATA%\larp-more-better\bin\packages\driftify\` in LMB v0.8.x and older).
  - `scripts\driftify.luau` and `scripts\lib\*.luau` hot-reload when saved.
  - `plugins\driftify-core.asi`, `vise.mod.json` and `modshop\driftify.modshop.json`
    changes take effect on the next game start.
- Release zip: `tools\build_release.ps1` stages `mod\packages\driftify\` (incl.
  `scripts\lib\`), the plugin binary, installer, docs and reference source into
  `dist\Driftify-Mod.zip`, which is attached to the GitHub release.
- **Release versions drive the update notice:** bump `version` in
  `mod\packages\driftify\vise.mod.json` when publishing a release. The script
  sends that version with the `update_check` RPC; the latest non-prerelease
  GitHub release tag (for example `v0.6.5`) is compared numerically against it.
  The `unstable` rolling pre-release is ignored so unstable users are not
  nagged. For local testing, set `DRIFTIFY_UPDATE_URL` to an `http(s)` URL that
  returns a GitHub-release-shaped JSON body (`tag_name`, `html_url`) â€” this
  overrides only the request URL and is read once when the check starts.
- Uninstall from a machine: delete `packages\driftify\` inside the VISE root
  (`%LOCALAPPDATA%\vodka-continued\packages\driftify\`, or
  `%LOCALAPPDATA%\larp-more-better\packages\driftify\` / `...\bin\packages\driftify\`
  in LMB), and `scripts\.data\driftify.json` under the same root to drop saved
  tiers. `vise_core.dll` is the stock VISE core and stays.

---

## Known issues

- **In-game Mod Shop:** fixed in 0.6.5 (the manifest now lists the 213
  verified road-vehicle model hashes; VISE 1.2.5 has no `"*"` wildcard).
  F5 upgrades and F6 Prices remain available as before.
- **VISE 1.2.5 event-bus sentinel pointers:** VISE 1.2.5 delivers some event
  views with an invalid data pointer (-1). Plugin 0.3.9 rejects those pointers
  before copying (no exception, no `unhandled exception` log spam) and the
  0.3.8 guarded copies remain the fallback; if a future VISE change breaks the
  event bridge the mod's plugin RPCs may stop answering until the game is
  restarted. If you update scripts/plugins, prefer a full game restart over
  hot reload.
- **Drivetrain swap + same-model cars:** the per-wheel drive weights live in
  drive data shared by cars of the same model, so while a swap is active other
  cars of that model nearby drive the same way; the stock weights/flags are
  restored when you reset/revert the car or switch to another vehicle.

- **Leaderboard privacy:** the public `/v1/leaderboard` JSON omits anonymous
  `player_id` values (only the password-protected admin listing shows them);
  public rows carry the chosen display name, scores and submitted stats only.
  Score verification is client-side/best-effort (see admin banning).
- **Global leaderboard:** requires the season-enabled `leaderboard-worker/worker.js`
  to be deployed and the Worker's `ADMIN_PASSWORD` secret to be set. After an
  admin reset the old season stays only in the `history` table (not restorable
  from the game).
- **Existing saves:** saves from the earlier all-OFF 0.6.0 build get the new
  defaults (scoring, speedometer, drift meter, trick bonuses, tyre heat) turned
  on once and see the first-run "Drift scoring & HUD" question; edited prices
  are kept (Options > Disable all extras turns the extras off, and the Prices
  tab has Set all prices free).
- **Still to verify in-game:** Shift Lock trigger conditions (Manual or
  Driftify Auto, speed >= 7 m/s, gear above 1), Brake Force / Handbrake Force
  tiers and the remaining Tune-page sliders.

---

## License and credits

- Driftify's own files (script, plugin, manifest, tools, docs) are MIT
  licensed â€” see `LICENSE`.
- `plugin\driftify_core.cpp` adapts field hashes/offsets and memory helpers from
  VISE core (`vehicle_handling_natives.cpp`, MIT) â€” see `NOTICE.md`.
- `third_party\vise\include\vise.h` is the unmodified VISE public C ABI header.
- Game offsets/RVAs are specific to **GTA VI 1.0.2.1**
  (`game_scarlett_master.exe`). Other game builds will fail the plugin's
  prologue checks safely (no writes).
- Offline / single-player use only. Not affiliated with Rockstar Games or
  Take-Two Interactive; no game files are included.
