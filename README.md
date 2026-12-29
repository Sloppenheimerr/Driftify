# Driftify v0.0.1 — Per-Car Tiered Drift & Handling Upgrades for GTA VI 1.0.2.1 (VISE)

Discord: PimpinOverSimpin

Driftify adds a native-looking upgrade menu to GTA VI single-player (offline) via
VISE. Every upgrade is bought in 3 paid tiers and is stored **for the specific
car**: an upgrade applies only to the vehicle you are in. Shop upgrades live in
that car's own mod slots, and F5-menu tiers are keyed by the car's model + licence
plate, so tuning one FR36 never changes another FR36 (or a Cypher, or any other
car). Upgrades are sticky: the tuned car keeps its upgrades after you get out
(per-vehicle handling copy made by the packaged Driftify core plugin), and
re-applies them when you get back in after a save reload.

Version: **0.0.1**
Tested target: **Grand Theft Auto VI 1.0.2.1**, **Vodka Continued** + **VISE 1.2.0** (Windows x64).
Offline / single-player use only.

---

## Quick install

1. Close the game.
2. Make sure Vodka Continued has been installed and run at least once
   (`%LOCALAPPDATA%\vodka-continued` must exist).
3. Double-click **`Install-Driftify.bat`** (or copy the contents of `files\`
   into `%LOCALAPPDATA%\vodka-continued`, keeping the folder structure).
   - The installer backs up any files it replaces to
     `%LOCALAPPDATA%\vodka-continued\_driftify_backup_<date>`.
   - Upgrading from an older flat install? The installer also moves the old
     `scripts\driftify.luau` and `mods\modshop\driftify.modshop.json` into that
     backup so the new package (`packages\driftify\`) is the only copy that
     loads. Saved tiers in `scripts\.data\driftify.json` are kept.
4. Launch GTA VI through Vodka Continued.
5. Wait for VISE to load, then press **F5** to open Driftify.

**Controls:** opens/closes Driftify with a rebindable menu shortcut (keyboard default **F5**; controller default **LB + D-Pad Right**). Change both in **Options -> Menu key (keyboard)** / **Menu key (controller)** (keyboard choices: F5, F6, F8, F9, Home, Insert, End; controller choices: LB+Right, LB+Left, RB+Left, RB+Right, LS+RS). Insert opens the
main VISE menu. LB / RB (Q / E) switch tabs. Use the on-screen key hints for rows.
While the Driftify menu is open the player's gameplay controls are switched off
**and re-blocked every tick** (so LB/RB or other menu keys cannot fire weapons,
open the weapon wheel, drive-by shoot in a car, etc.) and restored as soon as it
closes. This covers the in-vehicle actions ui_kit's own block list misses
(`INPUT_VEH_ATTACK`, `INPUT_VEH_AIM`, weapon wheel, ...) for both control groups.

> **Runs on stock VISE 1.2.x — no patched `vise_core.dll`.** Driftify installs
> as one self-contained package folder, `packages\driftify\` (`vise.mod.json`,
> `scripts\driftify.luau`, `modshop\driftify.modshop.json`, and the native
> helper `plugins\driftify-core.asi`). `vise_core.dll` is the unmodified VISE
> 1.2.0 core. The package plugin does the handling-block, gearbox and
> gear-telemetry memory work through VISE's public C ABI and answers the
> script's synchronous RPC events; power, grip, take-off and drivetrain
> upgrades need that plugin loaded (it loads before the package script).

### Known Issues

- ~~Engine upgrade applies to every vehicle / survives Reset~~ — **fixed**:
  each car has its own `C0C` power component and cloned handling data, the
  plugin reads the live power delta (`C0C+0x78`) back, and "Reset car to stock"
  restores 1.0x.
- ~~Top Speed upgrade is not working~~ — **fixed**: the final drive is kept at
  `(stock × Take-Off) ÷ max-speed factor`, so Top Speed lengthens the gearing
  and raises the cap instead of being cancelled by the stock ratio.
- Drivetrain is not visibly working — still open.
- Modshop shows "Out of Stock" and the wrong price — still open. Workaround:
  select the item and press BUY / Enter / pad A; the script intercepts the
  purchase, charges the Driftify wallet at the F5 menu price and applies the
  tier.

---

## What is in the menu

### Tab 1 — Drift

| Upgrade (row / shop name) | Base Tier 1 price | Tier scaling | What it does (Tier 1 → 2 → 3) |
|---|---|---|---|
| **Drift Kit** (Drift Setup Kit) | $2,500 | 1x / 2.5x / 5x | Fits the real **Drift Setup** mod item (`0x94983855`, Race Prep slot) → adds reduce-grip → adds reduce-grip + 1.2x power tune |
| **Drivetrain** (Drivetrain (more RWD)) | $2,000 | 1x / 2.5x / 5x | Scales the real drive bias to 65% / 30% / 0% of the car's stock value (0.0 = pure RWD; the front/rear split the game's physics reads). |

On this tab: **Drift Settings** (opens a small submenu with the Front Grip control). Front Grip is locked by default: **Unlock Front Grip** is a one-time purchase with a default price of **$20,000** (editable on the Prices tab; the unlock itself is global). Once unlocked it becomes a **Front Grip slider (0.50 - 0.85)** setting the real `fTractionBias` grip split **for the car you are in**: 0.50 = stock (no override), higher shifts grip to the front axle and loosens the rear (keep it near 0.50 for normal driving; high values can spin the car out on corner exit). The slider value is saved **per car** in `driftify_car_tiers_v2` -> `front_grips[carKey]`, so another car - even another of the same model - stays at its own value/stock. The slider shows the current car's value and refuses changes while on foot; resetting a car to stock also clears that car's Front Grip override.

Also on this tab and on the Handling tab: **Options** (opens a small submenu with **Reset car to stock** - free, press twice; the row badge changes to "Press again" - **Menu key (keyboard)** / **Menu key (controller)** (cycles the rebindable Driftify shortcut), **Speed units** (toggles the speedometer between **MPH** and **KM/H**, saved in `driftify_cfg_v2`), **Auto-apply on entry** toggle (default ON), and **Sticky upgrades** toggle (default ON - see "How per-vehicle saves work"). The menu's bottom hint row only shows the Back key (`B` / `Esc`); the tab bar's LB / RB icons switch tabs.

### Tab 2 — Handling

| Upgrade | Base Tier 1 price | Tier scaling | What it does (Tier 1 → 2 → 3) |
|---|---|---|---|
| **Engine Power** | $2,000 | 1x / 2.5x / 5x | Engine power multiplier 1.4x / 1.9x / 2.5x (`fCheatPowerIncrease`, absolute value) |
| **Low-Speed Traction** (Traction submenu) | $1,500 | 1x / 2.5x / 5x | Scales the car's stock `fLowSpeedTractionLossMult` down to 50% / 20% / 0%: less launch/off-the-line wheelspin, independent of speed |
| **High-Speed Traction** (Traction submenu) | $1,500 | 1x / 2.5x / 5x | Multiplies per-axle tyre friction (`fTyreFrictionFront`/`Rear`) and all six grip caps (`fTyreGripFront/Rear{Peak,Slide,Curve}`) by 1.40 / 1.5625 / 1.75: more sustained cornering grip |
| **Take-Off Acceleration** | $2,000 | 1x / 2.5x / 5x | **Faster launch:** multiplies the gearbox's final drive ratio (transmission `+0x78`) by 1.15 / 1.30 / 1.50. Higher = more wheel torque from standstill and in every gear (top speed in each gear drops slightly; Top Speed still raises the limit). |
| **Top Speed** | $1,500 | 1x / 2.5x / 5x | Top speed % 8 / 16 / 25 (`fTopSpeedModifierPct`) and max flat speed ×1.08 / ×1.18 / ×1.30 of stock. The game turns the % into its max-speed factor (×1.08 / ×1.16 / ×1.25) and divides the final drive by it; Driftify now keeps that gearing division, so the car really reaches the higher limit. |

- **Removed for stability:** Steering Lock (made cars extremely slow) and
  Handbrake (crashed after applying) wrote CHandlingData offsets that are not
  the runtime fields. They are no longer offered, never written, and removed
  from the manifest. **Traction** is split into two independent Handling upgrades under the **Traction**
  submenu: **High-Speed Traction** multiplies the per-axle tyre friction
  multipliers (`fTyreFrictionFront`/`Rear`) and the six per-axle tyre grip
  coefficients (`fTyreGripFront/Rear{Peak,Slide,Curve}` in the brake/steer block,
  read by the wheel force update) by 1.40 / 1.5625 / 1.75 for more sustained
  grip; **Low-Speed Traction** scales `fLowSpeedTractionLossMult` (`+0x108`) down
  to 50% / 20% / 0% for less launch wheelspin. Neither touches `fTractionBias`:
  that field is only a front/rear grip split (1.0 leaves the rear axle with no
  grip on a RWD car, so the car just spins in place). **Take-Off Acceleration** multiplies the
  gearbox's per-car final drive ratio (`+0x78`) for more wheel torque and a
  quicker launch. There are **7 upgrades x 3 tiers = 21 tiers** (Drift Setup
  Kit, Drivetrain (more RWD), Engine Power, Low-Speed Traction, High-Speed
  Traction, Take-Off Acceleration, Top Speed). Legacy saves with the old combined
  `tire_grip` tier migrate on load to both traction upgrades at the same tier,
  and its saved F5 price is copied to both.

- Each tier is the **complete state** for that tier (Tier 2 does not stack on Tier 1).
- Different upgrades stack: e.g. Drift Setup Kit Tier 3 (1.2x) + Engine Power Tier 3 (2.5x) = 3.0x power.
- Buying a tier applies it **immediately**, and prints a `[driftify] APPLY ... ok=N/M`
  line to `vise.log`. If a value does not read back as written the status row says
  `N failed` and the `APPLY` / `POPUP` lines in `vise.log` list the fields.
- **Only values that actually differ are written.** A car with no upgrades gets
  zero writes on entry (its stock values are only read); a car whose only upgrade
  is Engine Power only gets the engine-power write. Each field read is compared
  with the target first.
- Engine power is written through the Driftify core plugin with the absolute
  multiplier: the plugin writes `value - 1.0` at `C0C+0xB8` and sets the active
  byte `+0xD9 = 1`; the game copies the delta into the live field `C0C+0x78`
  within a frame or two and clears the active byte. The plugin getter reports
  that live `+0x78` delta (plus 1.0) whenever no write is pending, so re-applies
  and "Reset car to stock" see the real multiplier — stock is written as 0.0
  and restores 1.0x (the old getter reported 1.0 after the game consumed a
  write, which made Reset skip restoring the car and left it boosted). The
  native `SET_VEHICLE_CHEAT_POWER_INCREASE` is additive and is not used, so
  Tier 2/3 and Drift Setup Kit stacking work.
- **Top Speed and gearing:** the game native `MODIFY_VEHICLE_TOP_SPEED` sets
  `C01+0x460` (clamped -99..+100). The physics update converts it into the
  max-speed factor `C10+0x8C = 1 + pct/100` and divides the gearbox final drive
  (`C10+0x88`) by that factor, which lengthens the gearing and raises the
  speed cap. Driftify writes the final drive as `(stock × Take-Off) ÷ live
  max-speed factor` and a 0.05 s watcher keeps `stored final drive × max-speed
  factor == stock × Take-Off` even when the game re-derives the gearbox ratio.
  Without that invariant a Top Speed % was silently cancelled by the script
  writing the stock final drive back, so the car capped out at the same speed
  as stock.
- Top speed % is written to `C01+0x460`; max flat speed, drive bias, traction
  fields, final drive and gear telemetry all go through the core plugin.
- **Transmission submenu (custom drivetrain, per car):** **Mode** cycles **Stock Auto** / **Driftify Auto** / **Manual**. Stock Auto leaves the game gearbox untouched (default for cars without Take-Off). **Driftify Auto** is our own RPM-based shift schedule: upshifts near 6600 rpm, downshifts below 2600 rpm (with a predicted-RPM guard so a downshift cannot over-rev) and is the default for any car with a Take-Off tier so its gear changes are handled by the custom drivetrain. Two per-car sliders in the same submenu tune it: **Upshift RPM** (4000-9000, default 6600) and **Downshift RPM** (1000-5000, default 2600), saved in `driftify_car_tiers_v2` -> `drive_up_rpms` / `drive_down_rpms`; other cars keep their own values or the defaults. **Manual** shifts with **E / Q** by default (keyboard) or **D-Pad Up / Down** (controller); the four bindings are rebindable in the same submenu with **Shift up key**, **Shift down key**, **Shift up pad**, and **Shift down pad** (up and down can never be bound to the same input; saved in `driftify_cfg_v2`). Manual mode has safety auto-upshift near 7600 rpm and anti-stall downshifts. Near standstill/reverse the stock 0..1 range is left open so the game can select reverse or launch; once moving forward Driftify holds the chosen gear with the game native `_SET_VEHICLE_MAXIMUM_AND_MINIMUM_GEAR`. Leaving the car, resetting it, or switching to Stock Auto restores the stock gear range. Gear telemetry comes from the package plugin (`driftify-core.asi`): restart the game after installing the package so the plugin loads; the **Gear** row shows the live gear/mode.
- Reset is free and restores the car's own captured stock values, turns off
  reduce-grip and removes the Drift Setup item.

### Tab 3 — Stats

Live readout for the car you are in: model, class, est. speed, engine/body health,
mod kit, Drift Setup fitted, and the handling fields Driftify writes (Max flat vel,
Power mult, Top speed %, Drive bias, Low-speed trac; Gravity is shown for
information only and is never changed). Refreshes when a tier is bought/reset,
every 1.5 s while the menu is open, and when you change cars.
At the bottom, **Debug tools** opens the debug submenu (probe car, scan handling
offsets 0x000–0x210 at 1 read per tick, store a dump per model, diff two stored
dumps, probe bias candidates, write drive bias 0.5 with readback, remove the
Drift Setup item). All free.

### Tab 4 — Club

A progression loop that pays you to slide:

- There is **no speed limit**: slow drifting counts. Drift Points accrue only when the car is sliding at ~4+ km/h (1.2 m/s) with its heading at least **12 degrees** off its velocity direction (the angle must hold for 0.1 s before scoring starts, so straight-line wheelspin and kerb twitches do not count; angles up to 172 degrees count, so tight donuts / circles that stay near the starting point keep building the same combo and slide distance). Slides under 1 m (normal cornering slip) are ignored silently, so tiny slips do not pop up "banked" messages.
- Points = **metres slid x multiplier**, and the multiplier grows with the length of one continuous slide: **+0.5x every 15 m, up to x5.0 at 120 m**. Short slides pay 10 pts/m; a 120 m slide reaches 50 pts/m.
- The live **combo** keeps growing while you hold the slide and banks into career points **1.6 s after the slide ends** (or immediately with "Bank combo now"; leaving the car also banks it). The displayed distance is the path length slid during the current combo, so looping/drifting in a circle keeps adding to it instead of measuring straight-line distance from where you started.
- **On-screen confirmation (never blocks input):** a small **Drift HUD panel** (top right, under the money HUD, drawn with ui_kit sprites like the F5 page) shows the live combo while sliding: title `DRIFT COMBO`, value `+312 PTS  x2.5`, and lines for total distance slid/time and the next multiplier threshold (e.g. `38 m slid  |  3.8 s` / `Next x3.0 at 45 m`). Both numbers only grow while the combo is alive — the second line shows the cumulative distance of the next step, not a countdown, so nothing on the panel goes down while you circle. When the combo banks the same panel shows the summary for ~3 s: `DRIFT BANKED` / `+222 PTS` / `20 m slide  |  x1.5 multiplier` / `Career: 512 pts  |  Best: 222 pts`; rank-ups show `RANK UP: SIDEWAYS SEEDLING` / `+$20,000` and the next-rank progress. The Rank and Next rows also show each rank's description. It is **not** a game HUD message and **not** a toast notice, so it never takes or locks the player's controls while it is visible.
- **Speedometer HUD (always on while in a car, never blocks input):** a compact bottom-right ui_kit `UI.panel` titled `SPEED` shows `123 MPH` (or `198 KM/H` when **Options > Speed units** is set to KM/H), the current gear as `Gear 3` (`Gear R` in reverse), and the drivetrain on the second line as `Driftify | RWD` (transmission mode `Stock` / `Driftify` / `Manual` plus layout `RWD` / `AWD` / `FWD` from the car's drive bias). It refreshes at 5 Hz, reuses the drivetrain controller's cached speed/gear when active, caches the layout in Lua (no extra handling native reads) and only redraws text when a value changes. Hidden on foot (ui_kit also hides HUD panels under its own menu pages, like the game HUD).
- Career points raise your **Drift Club rank**, and every rank-up pays a cash
  bonus straight into your wallet:

  | Rank | Points needed | Cash bonus | Description |
  |---|---|---|---|
  | Nobody (start) | 0 | - | Brand-new drifter - no title yet. |
  | 1. Sideways Seedling | 100,000 | $20,000 | Brand-new drifter, still learning the clutch kick. |
  | 2. Smoke Sprout | 250,000 | $50,000 | Linking basic slides and leaving a little tire smoke. |
  | 3. Apex Alchemist | 500,000 | $100,000 | Turning corners into controlled chaos. |
  | 4. Clutch-Kick Virtuoso | 1,000,000 | $500,000 | Stylish, consistent, crowd-pleasing lines. |
  | 5. The Slide Sovereign | 2,500,000 | $1,000,000 | Elite, effortless, and completely in command of the drift. |

- The tab shows Rank, Career points, Next rank (points + reward), Combo
  (pts / multiplier / metres), Multiplier (live + cumulative metres of the next
  step), Best combo, Earned, and **Bank combo now**.
- Saved under `driftify_club_v1`. Ranks are 1-based (Nobody = 1); the rank is derived from career points on load, so older saves and changed rank ladders land on the right title.

### Tab 5 - Prices

- Edit the **Tier 1 base price** of every upgrade, plus the one-time **Front Grip** unlock price (default **$20,000**), with $500 steps or press Enter / A to type an exact amount. Tier 2 costs 2.5x base, Tier 3 costs 5x base.
- **Set all prices to $0**: one press sets every upgrade and the Front Grip unlock to $0 (free). The Prices tab sliders and Front Grip unlock badge refresh and `driftify_prices_v2` is saved; edit any price later to restore costs.

---

## In-game mod shop — the "Driftify" selection

`packages\driftify\modshop\driftify.modshop.json` adds a **Driftify** page under
**Bodywork** in the in-game vehicle mod shop (CAR_SHOP). VISE 1.2.0's ModShop
engine injects the rows into the game's startup shop tables at launch, so the
game has to be restarted once after installing or changing the manifest.

- **Names are filled in by the script.** The game's shop table stores label
  hashes only, so `driftify.luau` registers 57 labels with VISE's game-UI text
  table (`vise.gameui.text_set`): the tab "Driftify", the 7 sub-page names, and
  for each of the 21 items its name (e.g. "Engine Power II") and description.
  On load `vise.log` shows `[driftify] Loaded v0.0.1 ... shop_labels ok=57 fail=0`; if
  `fail` is above 0 or the rows are blank, check the `SHOP_LABELS` log line.
- The page has one sub-page per upgrade (Drift Setup Kit, Drivetrain (more RWD), Engine Power, Low-Speed Traction, High-Speed Traction, Take-Off Acceleration, Top Speed) with
  three items each: Tier I / II / III, priced like the F5 menu
  (`base × 1 / 2.5 / 5`).
- Buying an item in the shop installs it in that upgrade's slot **on that
  vehicle** (`driftify_slot_<upgrade>`). While you are in the car, Driftify
  reads the car's slots every 0.5 s and applies the matching tiers directly
  (engine power, top speed, traction, drive bias,
  Drift Setup item, reduce-grip). Picking another tier replaces it and removing
  the item drops that upgrade (falling back to any F5-menu tier for this car).
- Shop items belong to the car itself, so another car of the same model does not
  inherit them. Upgrades are **sticky** by default: when you get out, the tuned
  car keeps its values (only that car — see "How per-vehicle saves work"), and
  getting back in re-applies its shop upgrades if needed.
- Prices edited in the F5 Prices tab are pushed into the shop price rows via
  `vise.modshop.set_price`.
- "Reset car to stock" in the F5 menu (Options submenu) also removes the car's shop items and
  mutes the slot poll for 1.5 s so the pending removals settle.
- The manifest lists `"models": ["*"]` (wildcard support in stock VISE 1.2.0's
  ModShop engine), so the Driftify shop page appears for every vehicle model.
- If `vise.log` shows `modshop manifest skipped ...` or `zero kits matched`, the
  page was not injected and the game is otherwise unaffected.

---

## How per-vehicle saves work

- **Shop upgrades** are read from the vehicle's own mod slots (the items the
  game installed when you bought them in the shop), so they are naturally per
  vehicle and travel with that car.
- **F5-menu purchases** are stored in `driftify_car_tiers_v2 → cars[carKey]`,
  where `carKey` is `<model hash>|<licence plate>` (from
  `VISE::_GET_VEHICLE_PLATE_TEXT`). Two FR36s with different plates have
  different keys; if the plate cannot be read the handle is used and those tiers
  last for that car instance only. Old `driftify_tiers_v1` model-keyed saves are
  intentionally ignored (they were the "applies to every car of that model" bug).
- Effective tiers for the car you are in = max(shop tier, F5 tier) per upgrade.
- **Front Grip value** is saved per specific car in
  `driftify_car_tiers_v2` -> `front_grips[carKey]` (same `carKey` identity:
  model + plate). The one-time unlock is global, but the slider value is not:
  setting 0.70 on one FR36 leaves every other car (including another FR36) at
  stock/its own saved value. Default 0.50 = no bias override. Old global
  `front_grip` values in `driftify_cfg_v2` are intentionally not applied to any
  car on load. If a car still carries that old global value in its live handling
  memory, the first entry restores that car's own captured stock bias (logged as
  `CLEARED legacy global Front Grip ...`), so it cannot linger either.
- **Stock values are captured per specific car** (`driftify_stock_v5` ->
  `cars[carKey]`, not per model hash), so two cars of the same model each have
  their own stock snapshot. Existing model-keyed stock entries from older saves
  are used once to seed a newly visited car, then every car keeps its own.
- Runtime per-car state (`APPLIED_TIERS`, `DRIFT_ADDED`, `GRIP_ON`) is keyed
  by the same specific-car identity or cleared when you leave, so reusing a
  vehicle handle can never carry another car's state into a new car.
- **Why leaving used to reset the car / why some upgrades "did nothing":**
  GTA VI spreads handling over several typed PSIN blocks in the car's handling
  map. The block the physics actually reads for drive bias, brake force,
  handbrake and low-speed traction loss is the **brake/steer block** (`fDriveBiasFront`/`Rear` at `+0x64`/`+0x68`,
  `fBrakeForce` at `+0xB4`, `fHandBrakeForce` at `+0xCC`,
  `fLowSpeedTractionLossMult` at `+0x108`). The old VISE field table pointed at
  `CVehicleECS_C10+0x18` (the block the max-speed readout uses) and at a wrong
  drive-bias offset, so the physics never saw those writes. The packaged
  Driftify core plugin (`driftify-core.asi`) resolves the car's real
  brake/steer block through the game's handling map and reads/writes those
  fields there. The C10+0x18
  block (max flat speed) still gets a **per-vehicle clone** on the first write
  (max 4096 clones/session), so handling-data writes only affect that car; the
  brake/steer block found in a car's handling map is that car's own on tuned
  cars.
- **Sticky ON (default, `CFG.sticky = true`):** leaving the car keeps its
  upgrades applied; other cars (even another FR36) stay stock. Engine power, top
  speed %, reduce-grip, the Drift Setup item and the install elsewhere are
  already per-vehicle. What does NOT persist across a full game reload is the
  runtime handling memory: the car re-applies its upgrades when you next get in
  (shop items / F5 tiers are saved).
- **Sticky OFF:** leaving a car restores its captured stock values (and removes
  a Drift Setup item only if Driftify fitted it) — the old revert-on-exit
  behaviour.
- The first time a specific car is entered, Driftify records its stock values for the
  fields it can change (`driftify_stock_v5`, captured from the real
  brake/steer block incl. the tyre friction multipliers, grip caps, traction bias
  and final drive). A legacy model-keyed entry from an older save seeds that car
  instead of the live values; after that each car has its own entry. Older stock
  captures (`v1`-`v4`) are ignored and re-captured. A car with no upgrades
  gets zero writes.
- Settings live in `vise.storage` under `driftify_cfg_v2` (auto-apply + sticky +
  menu keys + speed unit + shift keys/pads + unlock flag + scans), `driftify_prices_v2` (prices + total spent),
  `driftify_car_tiers_v2` (per-car tiers, per-car Front Grip values, drivetrain modes and per-car Auto shift RPMs),
  `driftify_stock_v5` (per-car stock), `driftify_club_v1`.
- Auto-apply ON (default) applies a car's F5 tiers on entry; shop upgrades
  always apply while you are in the car.

---

## Notes, safety and limitations

- **Offline / single-player only.** Do not use in GTA Online.
- **No game HUD messages / toasts (no input lock):** Driftify never calls
  `vise.gameui.notice("toast", ...)` and never calls `VISE::_SHOW_HINT`. Both are
  game UI that can hold the player's input while they are on screen (the old
  drift score prompt froze controls until it faded). All driving-time feedback is
  the ui_kit sprite Drift HUD panel; menu-time notices go to the Status row and
  `vise.log`.
- Designed for **GTA VI 1.0.2.1**. Other game builds will not match the native
  profiles or the handling layout.
- The packaged Driftify core plugin (`packages\driftify\plugins\driftify-core.asi`,
  built against VISE's public C ABI; `vise_core.dll` stays stock VISE 1.2.0)
  provides:
  - `fCheatPowerIncrease` as an **absolute power multiplier** (1.0 = stock,
    2.0 = 2x torque). It is stored as the torque bonus delta `value - 1.0` at
    `CVehicleECS_C0C+0xB8` with the active byte `+0xD9 = 1`. (In 1.0.2.1 the
    stored float is a torque bonus delta read by the powertrain as
    `torqueMult = 1 + delta + topSpeedPct * 0.01`; the VISE field value adds the
    1.0 back so 1.0 means stock.) Driftify writes it through the core plugin
    (absolute value). The game native `SET_VEHICLE_CHEAT_POWER_INCREASE` is
    additive, so it is not used.
  - **Real brake/steer block fields** (`fDriveBiasFront`, `fBrakeForce`,
    `fHandBrakeForce`, `fLowSpeedTractionLossMult`, `fTractionBias`, and the
    tyre friction multipliers `fTyreFrictionFront`/`fTyreFrictionRear`, and
    six tyre grip coefficients `fTyreGripFront/Rear{Peak,Slide,Curve}`):
    located through the game's handling map (`HandlingMap(entity id)` at
    `+0x04FE37F0`, brake/steer class descriptor global `+0x06DC9BC0`, vtable
    `+0x065594C0`, block layout 0x210 bytes). `fDriveBiasFront` reads the front
    share `front / (front + rear)` (0 = RWD, 0.5 = 50/50 AWD, 1 = FWD) and
    writes the pair `+0x64`/`+0x68` with the game's own split rule (under 0.1 ->
    (0, 1), over 0.9 -> (1, 0), else `(2b, 2-2b)`). `fLowSpeedTractionLossMult`
    (`+0x108`) is the low-speed wheelspin field. `fTyreFrictionFront` (`+0x13C`)
    and `fTyreFrictionRear` (`+0x150`) are the main grip fields: the peak tyre
    force is wheel load x these (stock FR36: 0.50 front / 0.55 rear; the wheel
    force path 0x51E930 uses them). `fTyreGripFrontPeak/Slide/Curve`
    (`+0x140/+0x144/+0x148`) and `fTyreGripRearPeak/Slide/Curve`
    (`+0x154/+0x158/+0x15C`) are the three per-axle force caps (stock
    0.38 / 0.30 / 0.30) multiplied by wheel load in 0x51E9FF0.
    `fTractionBias` (`+0x100`) is a front/rear grip split: 0.5 is neutral,
    above 0.5 shifts grip to the front and removes it from the rear (1.0 leaves
    a RWD car's rear tyres with zero grip). Driftify only writes it through the
    Drift Settings > Front Grip slider (0.50 - 0.85, unlocked by a one-time
    purchase, default $20,000).
  - **`fFinalDriveRatio`** (`fFinalDriveRatio` field, gearbox transmission
    `+0x78`): resolved through the car's `GearboxComp` component (prologue
    checked at load, transmission owner validated against the car). The drive
    code multiplies this per-car float into every gear's overall drive each
    step, so raising it gives more wheel torque / quicker acceleration.
  - **Per-vehicle handling-data clone:** the first write to a handling-data
    field on a vehicle copies the shared 248-byte (`0xF8`) transmission-config
    block (PSIN class `0x6FDD2F18`, `C10+0x18`; max 4096 clones per session)
    and points that vehicle's `C10+0x18` at its own copy.
  - Read-only raw handling probes (C10+0x18 block, 0x000-0x1000, and the
    brake/steer block, 0x000-0x210) used by the Debug tools (Stats tab).
  No VISE DLL is modified: the plugin loads as a package plugin and answers
  the script's synchronous `driftify:rpc` host events on the script tick
  thread. A stock `vise_core.dll` (the included one) is all the core VISE side
  needs.
- **Performance:** the drivetrain controller runs at 20 Hz (not every frame), gear ratios are fetched lazily only when a downshift is considered (entering a car costs just 2 plugin RPCs: gear + count in one call), the speedometer refreshes at 5 Hz and reuses the controller's cached speed/gear while driving in Auto/Manual (0 extra native calls), and it caches the drivetrain layout in Lua. Car-entry work is kept off the speedometer/controller for the entry tick, and entries slower than 15 ms log a `[driftify] ENTRY ms total=... apply=... attach=...` line for diagnosis. Re-entering the exact same vehicle instance with the same profile also takes a fast path: after checking the live power multiplier (and Drift Setup slot when fitted) it skips the full field sweep entirely (logged as `SKIP_APPLY`); a new vehicle instance or a changed profile still gets the full apply. Handling reads/writes go directly to memory through the package plugin (synchronous `driftify:rpc` events), not through VISE native dispatch.
- **Custom drivetrain (Transmission submenu):** reads the per-car transmission
  (GearboxComp + 0x10) through the core plugin's read-only `gear` and `ratio`
  RPCs (current gear +0xC4, gear table count +0xD4, gear ratio table +0x28).
  Engine RPM comes
  from the game native `VEHICLE::GET_VEHICLE_ENVEFF_SCALE`. Driftify Auto and
  Manual hold gears with `VEHICLE::_SET_VEHICLE_MAXIMUM_AND_MINIMUM_GEAR(veh, g, g)`
  (the native clamps current + next gear immediately) and restore the full
  stock range with `(veh, count, 0)`.
- **Drivetrain (more RWD)** scales the real drive bias toward 0.0. In 1.0.2.1
  the game's drive-data update reads the front/rear bias pair from the car's
  brake/steer handling block every vehicle update; the Driftify core plugin
  writes that pair (see above), so the FR36 drops from mixed/AWD to pure RWD at
  Tier 3.
- **Removed / restored upgrades:** Steering Lock (slow cars) and Handbrake
  (crash after applying) are gone. **High-Speed Traction (grip):** multiplies the two
  per-axle tyre friction multipliers (`fTyreFrictionFront/Rear`, the peak tyre
  force limit = wheel load x friction) and the six grip caps
  (`fTyreGripFront/Rear{Peak,Slide,Curve}`) by 1.40 / 1.5625 / 1.75, giving more
  overall grip for sustained high-speed corners. **Low-Speed Traction** scales
  `fLowSpeedTractionLossMult` (`+0x108`) to 50% / 20% / 0% of the car's
  captured stock value (less launch wheelspin). **Front Grip (Drift Settings submenu):**
  locked by default; **Unlock Front Grip** costs a one-time **$20,000** by
  default (custom price on the Prices tab; unlock is global). After unlocking, a
  **0.50 - 0.85** slider sets `fTractionBias` **for the current car only**
  (0.50 = stock/no override, higher shifts grip to the front axle and loosens the
  rear). Each car stores its own slider value; other cars (even same model) keep
  their own stock or saved value. Reset clears this car's override and restores
  its own captured stock bias.
- **Take-Off Acceleration / Top Speed gearing:** scales the per-car final drive
  ratio to 1.15x / 1.30x / 1.50x of stock through the core plugin, and divides
  it by the game's max-speed factor while a Top Speed % is active. The game
  re-derives the gearbox ratio at gearbox (re)init (for example right after a
  Top Speed % change settles), so a lightweight watcher checks
  `fFinalDriveRatio` every 0.05 s and, when it drifts from
  `(stock × Take-Off) ÷ max-speed factor`, writes the correct value again
  (`FINAL DRIVE re-applied` in `vise.log`).
- Driftify never writes `fBrakeForce` (it is exposed by the core's field table
  for debugging only).
- Drift Setup is a real vehicle mod item (`_ADD_MOD_ITEM_TO_VEHICLE`).
- **Per-vehicle behaviour:** with **Sticky upgrades** ON (default)
  getting out keeps the tuned car's upgrades (its own handling copy; other cars
  stay stock). With it OFF, getting out restores stock handling values and
  removes a Drift Setup item that Driftify fitted. Either way the car keeps its
  shop items and F5 tiers and gets them back when you enter it again. Other cars
  (even another FR36) are never affected.
- **Hot reload:** while testing, reloading scripts while sitting in a tuned car
  twice coincided with a crash at the same game powertrain address
  (`larp-image+0x519a0fd`) that also occurred before this mod's changes; prefer
  restarting the game after changing scripts if you see crashes.
- The package entry hot-reloads from `packages\driftify\scripts\driftify.luau`
  like flat scripts; `enable_luau_watch = true` is required in `vise.ini` (the
  included `vise.ini` already sets it). Adding/changing the package plugin
  needs a game restart.
- Uninstall: delete the `packages\driftify\` folder (and
  `scripts\.data\driftify.json` to remove saved tiers); `vise_core.dll` stays
  the stock VISE 1.2.0 core. Restore any other files you changed from the
  installer backup folder.

---

## Folder contents

```
Driftify-Mod\
├─ README.md                  this file
├─ Install-Driftify.bat       double-click installer
├─ Install-Driftify.ps1       PowerShell installer (backs up replaced files)
├─ LICENSE-VISE-GPLv3.txt     VISE license (GPLv3)
├─ source\driftify-core\      plugin source, build script and offline test (reference)
└─ files\                      mirror of %LOCALAPPDATA%\vodka-continued
   ├─ xinput1_4.dll           VISE proxy loader
   ├─ ViceHook.dll / .ini     ViceHook runtime
   ├─ vise_core.dll           stock VISE 1.2.0 core (unmodified)
   ├─ vise.ini / vise-bundle.json
   ├─ profiles\               game 1.0.2.1 profile + native table
   ├─ plugins\                bundled VISE plugins (Luau host, menu, input, ...)
   ├─ scripts\lib\ui_kit*     VISE UI kit (GTA-style pages) + atlas
   └─ packages\driftify\      the mod (one-folder VISE package)
      ├─ vise.mod.json        package manifest (entry, plugin, modshop)
      ├─ scripts\driftify.luau
      ├─ modshop\driftify.modshop.json   in-game mod shop page
      └─ plugins\driftify-core.asi       handling / gearbox helper plugin
```

---

## Credits and license

- **VISE** (core, plugins, UI kit) is by its respective authors and is licensed
  under **GNU GPL v3** — see `LICENSE-VISE-GPLv3.txt`. VISE files are included
  unmodified (stock `vise_core.dll`).
- **Driftify** (`packages\driftify\`, installer and docs) is the mod layer
  built on top of VISE. `driftify-core.asi` is our own plugin; its field table
  and memory helpers are adapted from VISE core's MIT-licensed
  `vehicle_handling_natives.cpp`.

---

## Troubleshooting

- **F5 does nothing / no overlay:** check `vise.log` in
  `%LOCALAPPDATA%\vodka-continued` for `[driftify]` or `ui_kit:` error lines.
  In-game the Status row on the Drift and Handling tabs shows the last result
  (shortened to fit the game's 360 script-sprite frame budget; the full text is
  in `vise.log`).
- **UI elements missing / `script sprites 360/400` warnings:** the game allows
  360 script sprites per frame and `ui_kit` draws one sprite per letter. The
  menu is trimmed to stay under that budget (worst tab ~333/360); if you add
  rows, keep each tab to ~6 short rows and short descriptions, or move rows
  into a submenu.
- **"Upgrade warning" popup after buying:** the status/log line lists the
  fields that did not read back. `fCheatPowerIncrease` mismatching usually
  means the package plugin did not load: look for `driftify-core ... ready`
  (or a bind error) in `vise.log`, confirm
  `packages\driftify\plugins\driftify-core.asi` exists, then restart the game.
- **Not enough cash:** the wallet is checked before charging. Use Prices →
  "Set all prices to $0" (one press) for a free sandbox.
- **Menu opens but Driftify is missing:** look for `packages: ... driftify` /
  `[driftify] Loaded ...` in `vise.log`; the package entry needs VISE 1.2.0's
  `packages\` support and the shared `scripts\lib\ui_kit*.luau` +
  `ui_kit_atlas.png` files.
- **Debug offset scan / brake-block probe shows nothing:** the package plugin
  `driftify-core.asi` did not load or failed to bind (see `driftify-core`
  lines in `vise.log`); the raw probes come from that plugin, not from
  `vise_core.dll`. Make sure the car is occupied.
- **Driftify rows in the mod shop are blank:** look for the last
  `[driftify] Loaded ... shop_labels ok=.. fail=..` and `MODSHOP status=...`
  lines in `vise.log`. `fail=0` with 21 installed parts means the labels were
  registered; if they are blank in-game, send those lines. After changing
  `packages\driftify\modshop\driftify.modshop.json` the game must be restarted.
- **Mod shop Driftify rows show "Out of Stock" or an unexpected price (known
  workaround):** select the item and press BUY / Enter / pad A — Driftify's
  script intercepts the purchase, charges the Driftify wallet at the F5 price
  and applies the tier.
- **All cars of the same model had upgrades (old bug):** old saves stored tiers
  under the model hash (`driftify_tiers_v1`); Driftify now ignores that key and
  uses each car's shop items + plate keyed tiers (`driftify_car_tiers_v2`).
  Uninstall any leftover Driftify shop items from one car with
  "Reset car to stock" (F5 → Drift or Handling → Options, press twice).
- **Engine Power seemed to do nothing, attached to every car, or survived
  "Reset car to stock" (fixed):** the core plugin's power getter used to report
  1.0 after the game consumed the pending `C0C+0xB8` write, so the script
  believed a boosted car was already stock and skipped restoring it on Reset;
  the live delta is now read back from `C0C+0x78`. Handling data is cloned per
  vehicle (`C10+0x18`) and power is written to the car's own `C0C` component, so
  another car — including another FR36 with the same model hash — stays stock.
- **Top Speed did not raise the top speed during speed tests (fixed):** the
  script's profile re-apply kept putting the stock final drive back while the
  game divided it by the Top Speed max-speed factor, so the gearing never got
  longer and the car capped at the stock speed. The final drive is now written
  as `(stock × Take-Off) ÷ live max-speed factor` and kept there by the
  watcher; live check on the FR36: Top Speed Tier 3 gives max-speed factor 1.25
  and final drive 4.921 → 3.937 (stock 4.921 ÷ 1.25).
- **Crash right after opening the menu or getting in a car:** first check
  `vise.log` in `%LOCALAPPDATA%\vodka-continued` for the last `[driftify]` line
  (it logs `APPLY ... ok=N/M` only when values were written). Turn off
  **Auto-apply on entry** in F5 → Drift or Handling → Options (saved as `driftify_cfg_v2`) to
  test whether the crash still happens with the script loaded but not applying
  on entry; the crash records are in
  `%LOCALAPPDATA%\vodka-continued\data\7952987A\crashes.log`.
