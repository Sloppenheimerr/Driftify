// Generates driftify.modshop.json for VISE 1.2.0 declarative ModShop engine.
// Item hash  = joaat("driftify_<upgrade id>:t<tier>") (synthesized by the engine)
// Slot hash  = joaat("driftify_slot_<upgrade id>")
// Tab / list / category / item name + about hashes are label hashes that the
// Luau script fills in at runtime with vise.gameui.text_set (VISE's game-UI
// text table), because the game only stores label hashes in CAR_SHOP.
const fs = require('fs');

// VISE's declarative ModShop models[] is an explicit 64-bit model-hash allow
// list (there is no "*" wildcard: build_cars fails with "zero kits matched"
// and rolls the whole manifest back). Use every road vehicle from the verified
// GTA VI 1.0.2.1 catalog in tools/driftify_models.json so Driftify works on all
// cars/trucks on the road, not just one model.
const path = require('path');
const MODELS = JSON.parse(fs.readFileSync(path.join(__dirname, 'driftify_models.json'), 'utf8')).models;
if (!Array.isArray(MODELS) || MODELS.length === 0) throw new Error('driftify_models.json has no models');

function joaat(text) {
  let h = 0;
  for (let i = 0; i < text.length; i++) {
    let c = text.charCodeAt(i);
    if (c >= 65 && c <= 90) c += 32;
    h = (h + c) >>> 0;
    h = (h + (h << 10)) >>> 0;
    h = (h ^ (h >>> 6)) >>> 0;
  }
  h = (h + (h << 3)) >>> 0;
  h = (h ^ (h >>> 11)) >>> 0;
  h = (h + (h << 15)) >>> 0;
  return h >>> 0;
}

const UPGRADES = [
  { id: 'drift_kit',    label: 'Drift Setup Kit',       base: 0,
    desc: 'Fits the real Drift Setup mod item; T2/T3 add lightweight drift geometry (mass, drag, centre of mass, inertia).' },
  { id: 'low_traction', label: 'Launch Grip', base: 0,
    desc: 'Launch grip: low-speed wheelspin x0.50 / 0.20 / 0.00 (fLowSpeedTractionLossMult).' },
  { id: 'high_traction', label: 'High-Speed Grip', base: 0,
    desc: 'High-speed grip: tyre friction and grip caps x1.40 / 1.56 / 1.75.' },
  { id: 'front_tyre_grip', label: 'Front Grip',          base: 0,
    desc: 'Front tyre friction and grip caps x1.20 / 1.45 / 1.75 (countersteer).' },
  { id: 'rear_grip',    label: 'Rear Grip',              base: 0,
    desc: 'Rear tyre friction and grip caps x1.20 / 1.45 / 1.75 (rear axle only).' },
  { id: 'engine_power', label: 'Engine Power',          base: 0,
    desc: 'Engine power multiplier 1.4x / 1.9x / 2.5x (fCheatPowerIncrease, absolute).' },
  { id: 'final_drive',  label: 'Take-Off Acceleration', base: 0,
    desc: 'Shorter final drive x1.15 / 1.30 / 1.50 with matching max flat speed: harder pull, same top speed.' },
  { id: 'top_speed',    label: 'Top Speed',             base: 0,
    desc: 'Top speed % 8 / 16 / 25 plus max flat speed x1.08 / 1.18 / 1.30 of stock.' },
  { id: 'brake_force',  label: 'Brake Force',           base: 0,
    desc: 'Brake force x1.15 / 1.30 / 1.50: shorter stopping distance.' },
  { id: 'handbrake_force', label: 'Handbrake Force',    base: 0,
    desc: 'Handbrake force x1.25 / 1.60 / 2.00: stronger rear lock.' },
  { id: 'steering_lock', label: 'Steering Lock',        base: 0,
    desc: 'Steering lock x1.10 / 1.20 / 1.30: more countersteer authority; stacks on the Drift Setup raise.' },
  { id: 'drift_suspension', label: 'Drift Suspension',  base: 0,
    desc: 'Lower ride height; damper damping and anti-roll x1.15 / 1.30 / 1.50: calmer weight transfer, less body roll.' },
  { id: 'brake_bias',   label: 'Brake Bias',            base: 0,
    desc: 'Front brake bias x0.92 / 0.84 / 0.76: more rear trail-brake rotation.' },
  { id: 'chassis',      label: 'Reinforced Chassis',    base: 0,
    desc: 'Crash deformation x0.75 / 0.50 / 0.25: less body damage in impacts.' },
];
const TIER_NAMES = ['I', 'II', 'III'];
const TIER_MULT = [1, 2.5, 5];

const tabHash = joaat('driftify_shop');
const parts = [];

for (const u of UPGRADES) {
  const slot = joaat('driftify_slot_' + u.id);
  const list = joaat('driftify_list_' + u.id);
  const category = joaat('driftify_cat_' + u.id);
  const fits = joaat('driftify_fits_' + u.id);
  for (let t = 1; t <= 3; t++) {
    const grade = 't' + t;
    const partId = 'driftify_' + u.id; // engine synthesizes item = joaat("driftify_<id>:t<t>")
    const itemHash = joaat('driftify_' + u.id + ':' + grade);
    // The engine swaps the template part hash into the mod-item catalog row,
    // which is the hash the game installs in the vehicle slot (and what the
    // slot reader returns). Keep the part hash equal to the shop item hash so
    // the offer/list, unlock/price row, catalog row and installed slot all
    // share one hash.
    const partHash = itemHash;
    const nameLabel = joaat('driftify_item_' + u.id + '_' + grade + '_name');
    const aboutLabel = joaat('driftify_item_' + u.id + '_' + grade + '_about');
    const price = Math.floor(u.base * TIER_MULT[t - 1]);
    parts.push({
      id: partId,
      grade,
      list,
      slot,
      category,
      fits,
      part: partHash,
      label: u.label + ' ' + TIER_NAMES[t - 1],
      name: nameLabel,
      about: aboutLabel,
      price,
      offer_anchor: 'bull_list',
    });
  }
}

const manifest = {
  schema: 'vise.modshop.v1',
  id: 'driftify_modshop',
  load_order: 100,
  shop: 'car_shop',
  tab: { id: tabHash, parent: 'bodywork', label: 'Driftify' },
  parts,
  models: MODELS,
};
const text = JSON.stringify(manifest, null, 2) + '\n';
const out = process.argv[2] || require('path').join(__dirname, '..', 'mod', 'packages', 'driftify', 'modshop', 'driftify.modshop.json');
fs.writeFileSync(out, text, 'utf8');
console.log('wrote', out, 'parts', parts.length, 'bytes', Buffer.byteLength(text));
if (parts.length > 64) throw new Error('too many parts');
if (Buffer.byteLength(text) > 64 * 1024) throw new Error('too big');
