// node --test tools/usage-tally.test.js : pins the cost arithmetic with a synthetic transcript (no real data touched).
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');

function run(lines) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'usage-'));
  fs.writeFileSync(path.join(dir, 's.jsonl'), lines.map((l) => JSON.stringify(l)).join('\n') + '\n');
  return execFileSync(process.execPath, [path.join(__dirname, 'usage-tally.js'), '5'], { env: { ...process.env, USAGE_ROOT: dir }, encoding: 'utf8' });
}
const msg = (model, usage, id) => ({ type: 'assistant', timestamp: new Date().toISOString(), message: { id, model, usage } });

test('prices opus, sonnet and haiku per million tokens; a streamed duplicate counts once at its final usage', () => {
  const u = { input_tokens: 1000000, output_tokens: 1000000, cache_creation_input_tokens: 1000000, cache_read_input_tokens: 1000000 };
  const out = run([
    msg('claude-opus-5-5', u, 'a'),                                   // 4 + 20 + 5 (5m write) + 0.2 = 29.20
    msg('claude-sonnet-5-5', { ...u, output_tokens: 10 }, 'b'),        // streamed partial ...
    msg('claude-sonnet-5-5', u, 'b'),                                  // ... final usage wins: 2 + 10 + 2.5 + 0.1 = 14.60
    msg('claude-haiku-5-5', { input_tokens: 1000, output_tokens: 1000 }, 'c'), // short prompt tier: 0.0006
  ]);
  assert.match(out, /claude-opus-5-5 \| 1 \|[^\n]*\$29\.20/);
  assert.match(out, /claude-sonnet-5-5 \| 1 \|[^\n]*\$14\.60/);
  assert.match(out, /claude-haiku-5-5 \| 1 \|[^\n]*\$0\.00/);
  assert.match(out, /TOTAL est\. USD \$43\.80/);
});
test('an unreadable projects root is reported on stderr, not read as zero usage', () => {
  const r = spawnSync(process.execPath, [path.join(__dirname, 'usage-tally.js'), '5'], { env: { ...process.env, USAGE_ROOT: path.join(os.tmpdir(), 'usage-missing-' + process.pid) }, encoding: 'utf8' });
  assert.strictEqual(r.status, 0);
  assert.match(r.stderr, /WARNING: skipped 1 unreadable paths/);
});
