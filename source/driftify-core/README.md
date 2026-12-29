# driftify-core.asi source

`driftify_core.cpp` is the native helper plugin loaded from
`packages\driftify\plugins\driftify-core.asi` on stock VISE 1.2.x.

- It uses only VISE's public C ABI header (`vise.h` from the VISE SDK /
  source tree `sdk/include`) and the Windows SDK (no other dependencies).
- It talks to the Luau script through synchronous VISE host events
  (`driftify:rpc` -> `driftify:rpc_res`); see the header comment in
  `driftify_core.cpp`.
- Game offsets/RVAs are for GTA VI **1.0.2.1** and are verified at load time
  against the game image prologues before anything is called.

Build (Windows x64, MSVC Build Tools):

1. Edit `build.ps1`: point `$sdkInclude` at your VISE `sdk\include` folder
   (it only needs `vise.h`) and `$vcvars` at your `vcvars64.bat`.
2. Run `build.ps1`. The output is `bin\driftify-core.asi`.

Offline test: `test\driftify_core_test.cpp` loads the built `.asi` with a fake
VISE host and fake 1.0.2.1 image memory, and exercises every RPC operation
(handling fields, clone, brake/steer block, final drive, gear telemetry, raw
probes, refusals). Compile with `vise.h` on the include path (x64) and run it
with the `.asi` path as the first argument.