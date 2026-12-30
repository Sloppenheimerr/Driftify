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

This repository carries the **source only** (no tests, no build artifacts, no release zip).

| Path | What it is |
|---|---|
| `mod\packages\driftify\` | The mod package source: `vise.mod.json`, `scripts\driftify.luau`, `modshop\driftify.modshop.json`. `plugin\build.ps1` writes the built `plugins\driftify-core.asi` into this folder |
| `plugin\driftify_core.cpp` | Source of `driftify-core.asi` (handling fields, clone, gearbox, gear telemetry, RPC bridge, `driftify:ui` / `driftify:hud` events) |
| `plugin\driftify_overlay.hpp` | Direct2D + DirectWrite side-menu/HUD renderer and click-through layered overlay window/threads |
| `plugin\build.ps1` | Builds the plugin with MSVC x64 (`plugin\bin\driftify-core.asi`) and copies it into the package folder and `dist\` |
| `third_party\vise\include\vise.h` | VISE public C ABI header (needed to build the plugin) |
| `third_party\vise\LICENSE` | VISE MIT license text |
| `tools\gen_modshop_manifest.js` | Regenerates `modshop\driftify.modshop.json` (24 parts) byte-for-byte |
| `tools\build_unstable.ps1` | Builds the plugin and packages the share layout as `dist\Driftify-Mod-unstable.zip` (used by the GitHub workflow) |
| `.github\workflows\unstable.yml` | On every push to `main`, builds the mod and updates the rolling `unstable` pre-release |
| `installer\` | Copies of the distribution installer (`Install-Driftify.ps1` / `.bat`) |
| `CHANGELOG.md` | Additions and changes log (only the changes since the last posted website build) |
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

## How it works

- `scripts\driftify.luau` is the mod logic: the Direct2D side-menu model and
  navigation (main F5 page: Drift / Handling / Stats / Club; separate Tune page:
  Sliders / Prices; submenus, numeric price keypad), per-car tiers keyed by
  `<model>|<plate>`, mod-shop labels and price sync, the drivetrain controller
  and the speedometer HUD.
- The F5 menu is rendered by `driftify-core.asi` with **Direct2D + DirectWrite**
  (`plugin\driftify_overlay.hpp`): the script sends the current screen as a
  view-model on the `driftify:ui` host event and the plugin draws a compact
  click-through side panel (left edge, modern GTA IV style) in its own layered
  window owned by the game window — no Present hook and no `ui_kit` page
  rendering. The **drift combo meter, speedometer and startup/update notice
  cards are Direct2D too** (drawn by the same renderer from the `driftify:hud`
  view-model), and the script no longer requires `ui_kit` at all.
- **Startup loading report:** the first tick shows a click-through top-centre
  card with a progress bar: saved settings → Driftify Core connection → Mod Shop
  labels → Mod Shop page. It then turns green and shows **"Driftify Loaded"**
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
  with **Sliders** and **Prices** tabs: the old Prices tab moved off the main
  F5 page, and the Sliders tab has continuous per-car sliders for every upgrade
  where one applies - Drift Kit stage 0-3, Engine Power x0.50-5.00, Low-Speed
  Traction x0.00-1.00, High-Speed Traction x1.00-2.50, Take-Off Acceleration
  x1.00-2.00, Top Speed +0-50%, Brake Force x1.00-2.50 and Reinforced Chassis
  deformation x0.10-1.00. Sliders show the car's tier value until moved; moving
  one saves a per-car override that replaces that upgrade's tier value (matching
  the tier value again clears the override). **Reset sliders to tiers** clears
  all overrides on the current car (two-step confirm), and **Reset car to stock**
  clears them too. The tune shortcut is rebindable in Options and is kept
  distinct from the main menu shortcut (F5 / LB + D-Pad Right).
- Handling upgrades (per specific car, 3 tiers each, unconditional unless noted):
  **Engine Power** (×1.4/1.9/2.5), **Take-Off Acceleration** (final drive
  ×1.15/1.30/1.50 **and** `fInitialDriveMaxFlatVel` by the same multiplier — same
  top speed, more wheel torque; leaves the gearbox on Stock Auto), **Top Speed**
  (+8/16/25% plus max flat vel ×1.08/1.18/1.30), **Brake Force** (`fBrakeForce`
  ×1.15/1.30/1.50), **Reinforced Chassis** (`fDeformationScale`
  ×0.75/0.50/0.25), plus the Traction submenu **Low-Speed Traction** and
  **High-Speed Traction**.
- Drift Kit tiers: **T1 Drift Kit** only fits the real Drift Setup item.
  **T2** adds the game's reduce-grip flag (`SET_VEHICLE_REDUCE_GRIP`, lower
  grip). **T3** keeps reduce-grip and adds the 1.2x engine power tune. Drift
  Kit no longer takes over inputs or changes the default transmission mode;
  Stock Auto stays the default for cars with no saved mode.
- Transmission submenu (Handling tab): per-car **Stock Auto / Driftify Auto /
  Manual** gearbox, shift RPM thresholds and rebindable shift keys/pads.
  **Reverse Only** is a one-time purchasable unlock (default $5,000, editable
  on the Prices tab) that reveals an ON/OFF toggle and a **Reverse delay**
  slider (0.00–1.00 s, default 0.00). ON forces reverse gear whenever the
  brake/reverse input is held, even while rolling forward, in all transmission
  modes (including Stock Auto); the same-frame fast path engages on the first
  tick at 0.00 s, and the plugin's `rev` RPC pins the transmission ratio
  index/blend to reverse each tick so reverse torque applies immediately
  instead of after the stock gear-change pause. OFF keeps the stock
  brake/reverse behavior.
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
menu, HUD cards and startup notices all disappear. `tools\build_unstable.ps1`
fails the build above that limit, and `.gitattributes` keeps the script LF on
checkout so Windows CRLF conversion cannot push it over.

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

---

## Updating the installed mod / distribution

- Installed package: `%LOCALAPPDATA%\vodka-continued\packages\driftify\`.
  - `scripts\driftify.luau` hot-reloads when saved.
  - `plugins\driftify-core.asi`, `vise.mod.json` and `modshop\driftify.modshop.json`
    changes take effect on the next game start.
- Share package (local, not in this repo): build the plugin, copy
  `mod\packages\driftify\` over `Driftify-Mod\files\packages\driftify\`, then
  re-zip `Driftify-Mod\` as `Driftify-Mod.zip`.
- **Release versions drive the update notice:** bump `version` in
  `mod\packages\driftify\vise.mod.json` when publishing a release. The script
  sends that version with the `update_check` RPC; the latest non-prerelease
  GitHub release tag (for example `v0.3.0`) is compared numerically against it.
  The `unstable` rolling pre-release is ignored so unstable users are not
  nagged. For local testing, set `DRIFTIFY_UPDATE_URL` to an `http(s)` URL that
  returns a GitHub-release-shaped JSON body (`tag_name`, `html_url`) — this
  overrides only the request URL and is read once when the check starts.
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
  written to the real brake/steer pair (`+0x64` / `+0x68`) **and** the
  normalized `fDriveBias` scalar (`+0x60`) the game's handling refresh uses to
  re-derive that pair. Per-car values are saved in
  `driftify_car_tiers_v2.drive_layouts`; the unlock lives in `driftify_cfg_v2`.
  The row badge, Stats > Drive bias and the speedometer layout line all update.
- **Mod shop rows can show "Out of Stock" / a stale price — open, workaround:**
  select the item and press BUY / Enter / pad A; Driftify's script intercepts
  the purchase, charges the Driftify wallet at the F5 price and applies the
  tier.

---

## License and credits

- Driftify's own files (script, plugin, manifest, tools, docs) are MIT
  licensed — see `LICENSE`.
- `plugin\driftify_core.cpp` adapts field hashes/offsets and memory helpers from
  VISE core (`vehicle_handling_natives.cpp`, MIT) — see `NOTICE.md`.
- `third_party\vise\include\vise.h` is the unmodified VISE public C ABI header.
- Game offsets/RVAs are specific to **GTA VI 1.0.2.1**
  (`game_scarlett_master.exe`). Other game builds will fail the plugin's
  prologue checks safely (no writes).
- Offline / single-player use only. Not affiliated with Rockstar Games or
  Take-Two Interactive; no game files are included.
