const fs = require('fs');
const dir = __dirname;
let t = fs.readFileSync(dir + '/run_test.luau', 'utf8');
const seed = `local calls = {}
-- pre-seeded saved state from the previous build: old MODEL-KEYED tiers (the bug)
storage["driftify_cfg_v1"] = { auto_apply = false }
storage["driftify_tiers_v1"] = { cars = { ["0xFR36"] = { engine_power = 3, drift_kit = 2 } } }
storage["driftify_stock_v1"] = { cars = { ["0xFR36"] = { fGravity = 9.8, fInitialDriveMaxFlatVel = 69.63, fSteeringLock = 40.0, fHandBrakeForce = 0.7, fLowSpeedTractionLossMult = 1.0, fDriveBiasFront = 0.2 } } }
storage["driftify_cfg_v2"] = { auto_apply = true, sticky = true, front_bias = 2, front_grip = 0.75 }
storage["driftify_prices_v2"] = { prices = { tire_grip = 500 }, spent = 26000 }
storage["driftify_car_tiers_v2"] = { cars = { ["0xLEGACY|OLD111"] = { tire_grip = 2, engine_power = 1 } } }
-- legacy MODEL-keyed stock (v5) captured before per-car stock; must seed the
-- specific car, not be replaced by the live values
storage["driftify_stock_v5"] = { cars = { ["0xFR36"] = { fGravity = 9.8, fInitialDriveMaxFlatVel = 69.63, fSteeringLock = 40.0, fHandBrakeForce = 0.7, fLowSpeedTractionLossMult = 1.0, fDriveBiasFront = 0.2, fTractionBias = 0.42, fFinalDriveRatio = 3.5, fTyreFrictionFront = 0.50, fTyreFrictionRear = 0.55, fTyreGripFrontPeak = 0.38, fTyreGripFrontSlide = 0.30, fTyreGripFrontCurve = 0.30, fTyreGripRearPeak = 0.38, fTyreGripRearSlide = 0.30, fTyreGripRearCurve = 0.30 } } }
`;
t = t.replace('local calls = {}\n', seed);
const cut = t.indexOf('local page = UI.__registered.target');
// keep everything from HEAD up to tail start marker, then body
const headPart = t.slice(0, cut);
const tailMarker = '\nprint(string.format("\\nRESULT failures=%d", failures))';
const tail = t.slice(t.lastIndexOf(tailMarker));
const body = `local page = UI.__registered.target
UI.__opened[page] = true
local function tick(n) for _ = 1, (n or 1) do tick_fn(0.016) end end
local function tab(name) for i, x in ipairs(page.tabs) do if x.name == name then return page.tabs[i].list end end error("no tab") end
local drift = tab("Drift")
local handling = tab("Handling")
make_car("vehA", "0xFR36", "AAA111")
-- simulate a car still carrying the old global Front Grip value in memory
cars["vehA"].fields[joaat("fTractionBias")] = 0.75
use_car("vehA")
writes = {}
tick(3)
-- migration / saved-state checks
check(storage["driftify_stock_v1"].cars["0xFR36"].fSteeringLock == 40.0, "seeded stock kept (not overwritten)")
check(math.abs(world.fields[joaat("fCheatPowerIncrease")] - 1.0) < 1e-4, "old model-keyed tiers are NOT applied (power 1.0): " .. tostring(world.fields[joaat("fCheatPowerIncrease")]))
check(world.slot_item == 0, "old model-keyed drift kit is NOT applied (no item fitted)")
check(world.reduce_grip == false, "old model-keyed reduce grip NOT applied")
check(drift:get("car_name").text == "FR36  0/18", "car row 0/18: " .. tostring(drift:get("car_name").text))
check(handling:get("engine_power").badge == "T0/3 $2,000", "engine badge T0: " .. tostring(handling:get("engine_power").badge))
check(TIERS["0xLEGACY|OLD111"] ~= nil and TIERS["0xLEGACY|OLD111"].tire_grip == nil, "legacy tire_grip tier removed on load")
check(TIERS["0xLEGACY|OLD111"].low_traction == 2 and TIERS["0xLEGACY|OLD111"].high_traction == 2, "legacy tire_grip=2 migrates to low_traction=2 + high_traction=2")
check(TIERS["0xLEGACY|OLD111"].engine_power == 1, "other legacy tiers kept")
check(PRICES.low_traction == 500 and PRICES.high_traction == 500 and PRICES.tire_grip == nil, "legacy tire_grip price $500 copied to both traction upgrades")
check(CFG.front_grip_unlocked == true, "legacy Front Grip option implies the unlock is owned")
check(next(CFG.front_grips) == nil, "legacy global Front Grip value is NOT migrated to any car")
check(math.abs(world.fields[joaat("fTractionBias")] - 0.42) < 1e-4, "leftover legacy global Front Grip 0.75 is cleared to this car's stock 0.42: " .. tostring(world.fields[joaat("fTractionBias")]))
local cleared_log = false
for _, lg in ipairs(logs) do if tostring(lg):find("CLEARED legacy global Front Grip", 1, true) ~= nil then cleared_log = true end end
check(cleared_log, "legacy global Front Grip cleanup is logged")
check(CFG.front_grip == nil, "no global Front Grip value remains in CFG")
check(storage["driftify_cfg_v2"].front_grip == nil and storage["driftify_cfg_v2"].front_grip_unlocked == true, "saved cfg is rewritten without the old global Front Grip key")
check(storage["driftify_stock_v5"].cars["0xFR36|AAA111"] ~= nil and math.abs(storage["driftify_stock_v5"].cars["0xFR36|AAA111"].fTractionBias - 0.42) < 1e-6,
  "legacy model-keyed stock seeds this specific car's stock (traction bias 0.42)")
check(storage["driftify_stock_v5"].cars["0xFR36"] ~= nil and math.abs(storage["driftify_stock_v5"].cars["0xFR36"].fTractionBias - 0.42) < 1e-6,
  "legacy model-keyed stock entry stays for other cars of the model")
check(base_cost_of("front_grip") == 20000, "Front Grip unlock defaults to $20,000")
check(storage["driftify_prices_v2"].spent == 26000, "spent total kept")
`;
t = headPart + body + tail;
fs.writeFileSync(dir + '/run_migrate.luau', t, 'utf8');
console.log('wrote run_migrate.luau');
