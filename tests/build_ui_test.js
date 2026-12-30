// Builds the offline unit test for the Direct2D side-menu Lua layer:
//   node build_ui_test.js [driftify.luau path]
// The stub head from run_ui_test.luau, the D2D UI block extracted from
// driftify.luau (between the @@D2D_UI_BEGIN@@ / @@D2D_UI_END@@ markers) and
// the test tail are concatenated into run_ui_test_combined.luau.
const fs = require('fs');
const path = require('path');

const dir = __dirname;
const driftPath = process.argv[2] || path.join(dir, '..', 'mod', 'packages', 'driftify', 'scripts', 'driftify.luau');
const harness = fs.readFileSync(path.join(dir, 'run_ui_test.luau'), 'utf8');
const drift = fs.readFileSync(driftPath, 'utf8');

const head = harness.split('-- @@HEAD_END@@')[0];
const tail = harness.split('-- @@TAIL_START@@')[1];
if (!tail) throw new Error('no tail marker');
const begin = drift.indexOf('-- @@D2D_UI_BEGIN@@');
const end = drift.indexOf('-- @@D2D_UI_END@@');
if (begin < 0 || end < begin) throw new Error('D2D UI markers not found in driftify');
const block = drift.slice(begin + '-- @@D2D_UI_BEGIN@@'.length, end);

const combined = head + '\n' + block + '\n' + tail;
fs.writeFileSync(path.join(dir, 'run_ui_test_combined.luau'), combined, 'utf8');
console.log('wrote', path.join(dir, 'run_ui_test_combined.luau'), 'lines', combined.split('\n').length);
