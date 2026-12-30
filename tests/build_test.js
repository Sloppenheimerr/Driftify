// Builds the combined offline test files:
//   node build_test.js [harness=run_test.luau] [driftify.luau path]
// The harness head (mock VISE + fake world) is prepended, the mock ui_kit and
// the real driftify.luau are inlined, and the test tail is appended.
const fs = require('fs');
const path = require('path');

const dir = __dirname;
const harnessName = process.argv[2] || 'run_test.luau';
const driftPath = process.argv[3] || path.join(dir, '..', 'mod', 'packages', 'driftify', 'scripts', 'driftify.luau');

const harness = fs.readFileSync(path.join(dir, harnessName), 'utf8');
const ui = fs.readFileSync(path.join(dir, 'ui_kit.luau'), 'utf8');
const drift = fs.readFileSync(driftPath, 'utf8');

const head = harness.split('-- @@HEAD_END@@')[0];
const tail = harness.split('-- @@TAIL_START@@')[1];
if (!tail) throw new Error('no tail marker');

let uiBody = ui.replace(/return UI\s*$/, '');
// The real script carries its own Direct2D menu layer between the
// @@D2D_UI_BEGIN@@ / @@D2D_UI_END@@ markers and no longer requires ui_kit at
// all. Offline tests strip that block so the mock ui_kit inlined above (as
// `UI`) serves the page/menu/rows/input API the script's logic still calls.
let driftBody = drift;
const d2dBegin = driftBody.indexOf('-- @@D2D_UI_BEGIN@@');
const d2dEnd = driftBody.indexOf('-- @@D2D_UI_END@@');
if (d2dBegin < 0 || d2dEnd < d2dBegin) throw new Error('D2D UI markers not found in driftify');
driftBody = driftBody.slice(0, d2dBegin) + '-- Direct2D UI layer provided by the test harness (mock UI)\n' +
  driftBody.slice(d2dEnd + '-- @@D2D_UI_END@@'.length);

const combined = head + '\n' + uiBody + '\n' + driftBody + '\n' + tail;
const outName = harnessName.replace('.luau', '_combined.luau');
const outPath = path.join(dir, outName);
fs.writeFileSync(outPath, combined, 'utf8');
console.log('wrote', outPath, 'lines', combined.split('\n').length);
