# Driftify — source

Discord: PimpinOverSimpin

Per-car tiered Drift & Handling upgrades for **GTA VI 1.0.2.1** on **stock VISE 1.2.x**
(Vodka Continued / LMB - LarpMoreBetter). Version **0.2.0**.

Driftify ships as a one-folder VISE package (`packages\driftify\`) plus a small
native helper plugin (`driftify-core.asi`). It does **not** patch
`vise_core.dll`: the plugin runs on VISE's public C ABI and answers the Luau
script's synchronous `driftify:rpc` host events.

---

## Layout

| Path | What it is |
|---|---|
| `mod\packages\driftify\` | The shipped mod package (copy into `%LOCALAPPDATA%\vodka-continued\packages\driftify\`): `vise.mod.json`, `scripts\driftify.luau`, `modshop\driftify.modshop.json`, `plugins\driftify-core.asi` |
| `plugin\driftify_core.cpp` | Source of `driftify-core.asi` (handling fields, clone, gearbox, gear telemetry, RPC bridge, `driftify:ui` event) |
| `plugin\driftify_overlay.hpp` | Direct2D + DirectWrite side-menu renderer and click-through layered overlay window/thread |
| `plugin\build.ps1` | Builds the plugin with MSVC x64 and copies it to `dist\` and the package |
| `plugin\test\driftify_core_test.cpp` | Offline plugin test: fake VISE host + fake 1.0.2.1 image memory |
| `plugin\test\overlay_preview.cpp` | Offline Direct2D preview tool: renders a `driftify:ui` model JSON to PNG |
| `plugin\test\validate_package.cpp` | Optional package-manifest check using VISE's own `mod_package.hpp` |
| `plugin\test\run_tests.ps1` | Builds and runs the plugin test(s) |
| `third_party\vise\include\vise.h` | VISE public C ABI header (needed to build the plugin) |
| `third_party\vise\LICENSE` | VISE MIT license text |
| `tests\run_test.luau` | Offline Luau logic test harness (mock VISE, fake cars, mock plugin over `vise.events`) |
| `tests\make_migrate.js` | Derives `run_migrate.luau` (saved-data migration test) from `run_test.luau` |
| `tests\build_test.js` | Inlines the mock `ui_kit.luau` + `driftify.luau` into the harness |
| `tests\ui_kit.luau` | Minimal mock of the real `scripts\lib\ui_kit` for the tests |
| `tests\run_ui_test.luau` | Offline unit test for the Direct2D side-menu Lua layer (navigation, rows, pad, keypad) |
| `tests\build_ui_test.js` | Extracts the `@@D2D_UI_BEGIN@@`…`@@D2D_UI_END@@` block from `driftify.luau` into `run_ui_test_combined.luau` |
| `tools\gen_modshop_manifest.js` | Regenerates `modshop\driftify.modshop.json` (24 parts) byte-for-byte |
| `installer\` | Copies of the distribution installer (`Install-Driftify.ps1` / `.bat`) |
| `dist\driftify-core.asi` | Prebuilt plugin |
| `dist\Driftify-Mod.zip` | Snapshot of the share package (`Driftify-Mod\`) at the time this source folder was built |
| `CHANGELOG.md` | Additions and changes log (same file as `Desktop\Driftify-Changelog.md`) |

The share package itself (`Driftify-Mod\` + `Driftify-Mod.zip` on the Desktop)
contains only `files\packages\driftify\` plus the installer, README/NOTICE/LICENSE
and reference plugin source. It does **not** bundle VISE: users install VISE
1.2.x separately (source: https://github.com/letilav0/VISE/tree/v1.2.0) and the
Driftify installer copies only `packages\driftify\` into their existing VISE
folder.

---

## How it works

- `scripts\driftify.luau` is the mod logic: the Direct2D side-menu model and
  navigation (Drift / Handling / Stats / Club / Prices, submenus, numeric price
  keypad), per-car tiers keyed by `<model>|<plate>`, mod-shop labels and price
  sync, the drivetrain controller and the speedometer HUD.
- The F5 menu is rendered by `driftify-core.asi` with **Direct2D + DirectWrite**
  (`plugin\driftify_overlay.hpp`): the script sends the current screen as a
  view-model on the `driftify:ui` host event and the plugin draws a compact
  click-through side panel (left edge, modern GTA IV style) in its own layered
  window owned by the game window — no Present hook and no `ui_kit` page
  rendering. The **drift combo meter and speedometer HUD cards are Direct2D
  too** (drawn by the same renderer from the `driftify:hud` view-model), and the
  script no longer requires `ui_kit` at all.
- Handling upgrades (per specific car, 3 tiers each, unconditional unless noted):
  **Engine Power** (×1.4/1.9/2.5), **Take-Off Acceleration** (final drive
  ×1.15/1.30/1.50 **and** `fInitialDriveMaxFlatVel` by the same multiplier — same
  top speed, more wheel torque; leaves the gearbox on Stock Auto), **Top Speed**
  (+8/16/25% plus max flat vel ×1.08/1.18/1.30), **Brake Force** (`fBrakeForce`
  ×1.15/1.30/1.50), **Reinforced Chassis** (`fDeformationScale`
  ×0.75/0.50/0.25), plus the Traction submenu **Low-Speed Traction** and
  **High-Speed Traction**. Drift Kit T2+ Assistances still default the car to
  Driftify Auto; a Driftify Auto default is no longer triggered by Take-Off.
- Drift Kit tiers: **T1 Drift Kit** only fits the real Drift Setup item (no
  assistance, no input takeover). **T2 Assistances (work in progress)** adds pure
  script input shaping: speed-aware throttle control (cuts power only when the
  slide risks a spin-out: gentle at low speed, stricter at high speed),
  counter-steer (opposite lock toward the direction of travel past a dead angle)
  and a Driftify Auto drift gear hold (holds gear through a slide, downshifts
  earlier at 3800 rpm, 0.9 s hold grace). **T3 Throttle Power (work in progress)**
  adds the 1.2x engine power tune on top of T2. They are toggled by **Drift
  Settings > Drift assist** (`driftify_cfg_v2.drift_assist`), use the game's
  vehicle control-input natives (`_SET_VEHICLE_CONTROL_INPUT_FLOAT` +
  `_SET_VEHICLE_OVERRIDE_CONTROL_INPUTS`) only while actually shaping a control,
  and never touch `SET_VEHICLE_REDUCE_GRIP`.
- Low-level handling access goes through `CORE` / `core_call` in the script:
  it emits `driftify:rpc` on VISE's host event bus, and the plugin emits
  `driftify:rpc_res` synchronously on the script tick thread.
- `driftify-core.asi` RPC ops:
  - `get` `{h, f}` → `{ok, v, r, a, b}` — read a handling field (brake/steer
    block, C01/C10/C0C/C11/C12/C16/C2E components, gearbox final drive).
  - `set` `{h, f, v}` → `{ok}` — write a field; first `handling_data` write
    clones the shared `CHandlingData` (`C10+0x18`, 0xF8 bytes) for that car;
    `fGravity` writes are refused.
  - `get_many` `{h, fs}` → `{ok, vs}` — one RPC reads a comma-separated list
    of field hashes (used by stock capture and the profile apply prefetch).
  - `set_many` `{h, fs, vs}` → `{ok, vs}` — one RPC writes a comma-separated
    list of field hashes with values and returns the readback values.
  - `get_many` `{h, fs}` → `{ok, vs}` — one RPC reads a comma-separated list
    of field hashes (used by stock capture and the profile apply prefetch).
  - `set_many` `{h, fs, vs}` → `{ok, vs}` — one RPC writes a comma-separated
    list of field hashes with values and returns the readback values.
  - `raw` `{h, o}` / `braw` `{h, o}` → read-only f32 probes (`CHandlingData`
    0x000–0x1000 / brake block 0x000–0x210).
  - `gear` `{h}` → `{g, c}` current gear + gear count; `ratio` `{h, g}` → gear
    ratio table entry.
  - `kero` → `{p, e}` Kerosene (ViceHook plugin) drivetrain state: `p=1` when
    `<data>\plugins\Kerosene\drivetrain.ini` exists (found walking up from the
    plugin's own folder, or the `DRIFTIFY_KERO_INI` override path) and `e=1`
    when it says `enabled=1`. Driftify polls it at 1 Hz and pauses its custom
    drivetrain while Kerosene's Drivetrain & Sound is active.
  - `ping` → plugin version.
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
  the final drive `C10+0x88` by it. The script writes the final drive as
  `(stock × Take-Off) ÷ live max-speed factor` and a tick watcher keeps
  `stored final drive × max-speed factor == stock × Take-Off`.

---

## Build

Prerequisites (Windows x64):

- Visual Studio 2022 Build Tools with the C++ x64 toolset (`cl.exe`, `vcvars64.bat`).
- Node.js (for the manifest generator and the Luau test builder).
- Luau CLI (`luau.exe`) to run the Luau tests (e.g. from the Luau release or a
  local Luau build).

```powershell
# 1. Plugin -> plugin\bin\driftify-core.asi, dist\driftify-core.asi,
#    mod\packages\driftify\plugins\driftify-core.asi
powershell -ExecutionPolicy Bypass -File plugin\build.ps1

# 2. Plugin offline test (fake host + fake game memory)
powershell -ExecutionPolicy Bypass -File plugin\test\run_tests.ps1
#    optional package manifest validation with VISE's own scanner:
#    powershell -ExecutionPolicy Bypass -File plugin\test\run_tests.ps1 `
#      -ViseCoreInclude C:\path\to\VISE\core\include

# 3. Mod-shop manifest (reproduces the shipped file byte-for-byte)
node tools\gen_modshop_manifest.js

# 4. Luau logic tests (run from the tests folder; pass your luau.exe path if
#    it is not on PATH)
cd tests
node build_test.js
luau run_test_combined.luau
node make_migrate.js
node build_test.js run_migrate.luau
luau run_migrate_combined.luau
```

`plugin\build.ps1` and `plugin\test\run_tests.ps1` accept `-VcVars <vcvars64.bat>`
and `-SdkInclude <vise.h folder>` if auto-detection does not find your toolchain.

---

## Updating the installed mod / distribution

- Installed package: `%LOCALAPPDATA%\vodka-continued\packages\driftify\`.
  - `scripts\driftify.luau` hot-reloads when saved.
  - `plugins\driftify-core.asi`, `vise.mod.json` and `modshop\driftify.modshop.json`
    changes take effect on the next game start.
- Share package: copy `mod\packages\driftify\` over
  `Driftify-Mod\files\packages\driftify\`, then re-zip `Driftify-Mod\` as
  `Driftify-Mod.zip` and refresh `dist\Driftify-Mod.zip` here.
- Uninstall from a machine: delete
  `%LOCALAPPDATA%\vodka-continued\packages\driftify\` (and
  `scripts\.data\driftify.json` to drop saved tiers). `vise_core.dll` is the
  stock VISE core and stays.

---

## Known issues

- **Engine Power not working / applied to every car / surviving Reset — fixed
  in this snapshot.** Root cause: the core plugin's power getter returned 1.0
  after the game had consumed the pending `C0C+0xB8` write, so the script
  believed a boosted car was already stock and skipped restoring it on Reset;
  the live delta is now read from `C0C+0x78`. Each car keeps its own `C0C`
  component and its own cloned handling data (`C10+0x18`), so another car
  (even the same model) stays stock. Verified live: upgrade 1.0x → 1.4x
  (`C0C+0x78` 0.0 → 0.4), another FR36 0.0, Reset back to 0.0.
- **Top Speed capped at the stock speed — fixed in this snapshot.** Root
  cause: the profile re-apply wrote the stock final drive back while the game
  divides it by the max-speed factor (`C10+0x8C`), cancelling the gearing
  change. The script now writes `(stock × Take-Off) ÷ live max-speed factor`
  and a 0.05 s watcher keeps the product invariant. Verified live on the FR36:
  Top Speed Tier 3 → max-speed factor 1.25, final drive 4.921 → 3.937,
  estimated max speed 81.02 → 92.34.
- **Drivetrain now switches FWD / AWD / RWD - fixed in this snapshot.** Root
  cause of the old no-op: the FR36 stock front bias is already 0.0/1.0 (pure
  RWD), so scaling it toward RWD never changed anything. Drivetrain is now a
  Drift tab submenu: one-time `$5,000` unlock, then a per-car Layout row cycling
  **RWD -> AWD -> FWD** with absolute `fDriveBiasFront` 0.00 / 0.50 / 1.00
  written to the real brake/steer pair. Per-car values are saved in
  `driftify_car_tiers_v2.drive_layouts`; the unlock lives in `driftify_cfg_v2`.
  The row badge, Stats > Drive bias and the speedometer layout line all update.
  Tests cover the unlock, locked/insufficient-cash refusals and the full cycle
  on a stock-RWD car.
- **Mod shop rows can show "Out of Stock" / a stale price — open, workaround:**
  select the item and press BUY / Enter / pad A; Driftify's script intercepts
  the purchase, charges the Driftify wallet at the F5 price and applies the
  tier.

---

## License and credits

- Driftify's own files (script, plugin, manifest, tests, tools, docs) are MIT
  licensed — see `LICENSE`.
- `plugin\driftify_core.cpp` adapts field hashes/offsets and memory helpers from
  VISE core (`vehicle_handling_natives.cpp`, MIT) — see `NOTICE.md`.
- `third_party\vise\include\vise.h` is the unmodified VISE public C ABI header.
- Game offsets/RVAs are specific to **GTA VI 1.0.2.1**
  (`game_scarlett_master.exe`). Other game builds will fail the plugin's
  prologue checks safely (no writes).
- Offline / single-player use only. Not affiliated with Rockstar Games or
  Take-Two Interactive; no game files are included.
