// Token, model and API-equivalent USD cost from local Claude Code transcripts. Usage: node tools/usage-tally.js [hours=5]
// Prints aggregates only, never conversation text. Prices: USD per million tokens from https://platform.claude.com/docs/en/about-claude/pricing
// (read 2026-11-26). Cost is what the same tokens would cost at API list price: Pro/Max is metered in usage limits, not USD, so this is a yardstick
// for how heavily the subscription is being used, not an invoice.
'use strict';
const fs = require('fs');
const path = require('path');
const ROOT = process.env.USAGE_ROOT || require('path').join(require('os').homedir(), '.claude', 'projects');
const HOURS = Number(process.argv[2]) || 5;
const now = Date.now(), cutoff = now - HOURS * 3600e3;
const P = JSON.parse(fs.readFileSync(path.join(__dirname, 'usage-prices.json'), 'utf8').replace(/^﻿/, '')); // prices live in data: update the JSON, not the code
const PRICE = { opus: P.models.opus, sonnet: P.models.sonnet, haiku: P.models.haiku, haikuLong: P.haiku_over_100k_prompt };
function price(model, promptTokens) {
  const m = String(model).toLowerCase();
  if (m.includes('opus')) return PRICE.opus;
  if (m.includes('sonnet')) return PRICE.sonnet;
  if (m.includes('haiku')) return promptTokens > 100000 ? PRICE.haikuLong : PRICE.haiku;
  return null; // unknown or synthetic: not priced
}
function cost(model, u) {
  const inp = u.input_tokens || 0, out = u.output_tokens || 0, cr = u.cache_read_input_tokens || 0;
  const cc = u.cache_creation_input_tokens || 0, d = u.cache_creation || {};
  const c1h = d.ephemeral_1h_input_tokens || 0, c5 = d.ephemeral_5m_input_tokens != null ? d.ephemeral_5m_input_tokens : cc - c1h;
  const p = price(model, inp + cc + cr);
  return p ? (inp * p[0] + c5 * p[1] + c1h * p[2] + cr * p[3] + out * p[4]) / 1e6 : 0;
}
// Unreadable dirs/files are counted and reported, never silently dropped: a partial read must not look like low usage.
let skipped = 0, firstSkip = null;
const skip = (p, e) => { skipped++; if (!firstSkip) firstSkip = p + ': ' + e.message; };
function walk(dir, out) {
  let es; try { es = fs.readdirSync(dir, { withFileTypes: true }); } catch (e) { skip(dir, e); return out; }
  for (const e of es) { const p = path.join(dir, e.name); if (e.isDirectory()) walk(p, out); else if (e.name.endsWith('.jsonl')) out.push(p); }
  return out;
}
const files = walk(ROOT, []).filter((f) => { try { return fs.statSync(f).mtimeMs >= cutoff; } catch (e) { skip(f, e); return false; } });
const models = {}, sessions = [], hourly = {};
for (const f of files) {
  let text; try { text = fs.readFileSync(f, 'utf8'); } catch (e) { skip(f, e); continue; }
  const lines = text.split('\n'); let meta = null;
  try { const first = JSON.parse(lines[0]); meta = first.cwd || first.entrypoint || null; } catch { /* no meta */ }
  const byId = new Map(); let n = 0; // streamed responses repeat one message id: keep the line with the most output tokens (final usage)
  for (const line of lines) {
    if (!line || line.indexOf('"type":"assistant"') === -1) continue;
    let o; try { o = JSON.parse(line); } catch { continue; }
    const ts = Date.parse(o.timestamp); if (!(ts >= cutoff && ts <= now + 60000)) continue;
    const m = o.message || {}; if (!m.usage) continue;
    const id = m.id || o.uuid || (f + ':' + n++), prev = byId.get(id);
    if (!prev || (m.usage.output_tokens || 0) >= (prev.u.output_tokens || 0)) byId.set(id, { ts, model: m.model || 'unknown', u: m.usage });
  }
  const s = { file: path.basename(f), meta, msgs: 0, tokens: 0, output: 0, usd: 0, models: {} };
  for (const { ts, model, u } of byId.values()) {
    const inp = u.input_tokens || 0, out = u.output_tokens || 0, cc = u.cache_creation_input_tokens || 0, cr = u.cache_read_input_tokens || 0, usd = cost(model, u);
    const a = models[model] || (models[model] = { msgs: 0, input: 0, output: 0, cc: 0, cr: 0, usd: 0 });
    a.msgs++; a.input += inp; a.output += out; a.cc += cc; a.cr += cr; a.usd += usd;
    s.msgs++; s.tokens += inp + out + cc; s.output += out; s.usd += usd; s.models[model] = (s.models[model] || 0) + 1;
    const hour = new Date(ts).toISOString().slice(0, 13) + ':00Z', h = hourly[hour] || (hourly[hour] = { usd: 0 });
    h[model] = (h[model] || 0) + 1; h.usd += usd;
  }
  if (s.msgs) sessions.push(s);
}
const fmt = (n) => Math.round(n).toLocaleString('en-US'), usd = (n) => '$' + n.toFixed(2);
const total = Object.values(models).reduce((t, a) => t + a.usd, 0);
console.log(`window: last ${HOURS}h (now ${new Date(now).toISOString()}), ${files.length} files. Cost = same tokens at API list price (yardstick, not an invoice).`);
console.log('\n(1) PER MODEL\nmodel | msgs | input | output | cache_create | cache_read | est. USD | share');
for (const [k, a] of Object.entries(models).sort((x, y) => y[1].usd - x[1].usd)) console.log([k, fmt(a.msgs), fmt(a.input), fmt(a.output), fmt(a.cc), fmt(a.cr), usd(a.usd), total ? Math.round(100 * a.usd / total) + '%' : '-'].join(' | '));
console.log('TOTAL est. USD ' + usd(total) + ' (' + usd(total / HOURS) + ' per hour)');
console.log('\n(2) TOP 8 SESSIONS by est. USD\nfile | cwd/entrypoint | models | msgs | est. USD | output');
for (const s of sessions.sort((x, y) => y.usd - x.usd).slice(0, 8)) console.log([s.file, s.meta || '-', Object.entries(s.models).map(([m, c]) => m.replace('claude-', '') + ':' + c).join(','), fmt(s.msgs), usd(s.usd), fmt(s.output)].join(' | '));
const ms = [...new Set(Object.values(sessions).flatMap((s) => Object.keys(s.models)))];
console.log('\n(3) HOURLY (UTC): messages per model and est. USD\nhour | ' + ms.join(' | ') + ' | est. USD');
for (const [hr, h] of Object.entries(hourly).sort()) console.log([hr].concat(ms.map((m) => h[m] || 0), [usd(h.usd)]).join(' | '));
if (skipped) console.error('WARNING: skipped ' + skipped + ' unreadable paths, usage is under-reported. First: ' + firstSkip);
