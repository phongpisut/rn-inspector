#!/usr/bin/env node
// Generates common-components.json (default: build/, git-ignored and never packaged) for RN Inspector's Layout tab from the
// tree-sitter `cc` index (`cc`), i.e. from the *installed* package's .d.ts files.
//
// Usage: node scripts/gen-catalog.mjs [--app <dir containing node_modules/<package>>] [--out <file>]
//
// Docs URLs: the docs site may need a login, so categories are a best-effort guess from the module
// folder (DOCS_CATEGORY below). Fix a link by editing `docsPath` in the output or extending the map.

import { execFile } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';
import { parseArgs } from 'node:util';

const run = promisify(execFile);
const here = path.dirname(new URL(import.meta.url).pathname);
const { values: opts } = parseArgs({
  options: {
    app: { type: 'string', default: process.cwd() },
    out: { type: 'string', default: path.resolve(here, '../build/common-components.json') },
    package: { type: 'string', default: process.env.CATALOG_PACKAGE ?? '@scope/components' },
    'docs-base': { type: 'string', default: process.env.CATALOG_DOCS_BASE ?? '' },
    cc: { type: 'string', default: process.env.CC_BIN ?? 'cc' },
  },
});

const DOCS_BASE = opts['docs-base'] || undefined; // org docs site; pass --docs-base or CATALOG_DOCS_BASE
const DOCS_CATEGORY = {
  button: 'actions', chip: 'actions', 'filter-button': 'actions',
  input: 'inputs', 'text-field': 'inputs', 'pin-code': 'inputs', 'pin-dot': 'inputs', checkbox: 'inputs',
  toggle: 'inputs', radio: 'inputs', dropdown: 'inputs', 'mini-dropdown': 'inputs', option: 'inputs', 'option-card': 'inputs',
  tab: 'navigation', header: 'navigation', 'bottom-navigation': 'navigation',
  modal: 'feedback', 'bottom-sheet': 'feedback', announcement: 'feedback', loading: 'feedback', toast: 'feedback', disclaimer: 'feedback',
  card: 'data-display', 'glowing-card': 'data-display', label: 'data-display', icon: 'data-display', 'icon-circle': 'data-display',
  image: 'data-display', flag: 'data-display', divider: 'layout', grid: 'layout', panel: 'layout', 'sticky-fading': 'layout',
  'scroll-view-safe-area': 'layout', carousel: 'data-display', text: 'typography',
};

const kebab = (s) => s.replace(/([a-z0-9])([A-Z])/g, '$1-$2').replace(/([A-Z])([A-Z][a-z])/g, '$1-$2').toLowerCase();

async function cc(args) {
  const { stdout } = await run(opts.cc, args, { cwd: opts.app, maxBuffer: 32 << 20 });
  return stdout;
}

/** Parses the members of the main `<Name>Props` interface/type out of `cc props` output. */
function parseProps(name, text) {
  const lines = text.split('\n');
  const blocks = [];
  let cur = null, depth = 0;
  for (const line of lines) {
    const start = line.match(/^(?:export\s+)?(?:declare\s+)?(?:interface|type)\s+([\w$]+)(?:<[^>]*>)?\s*(?:extends\s+([^{]+))?(?:=\s*)?\{/);
    if (!cur && start) {
      cur = { name: start[1], extends: (start[2] || '').split(',').map((s) => s.trim()).filter(Boolean), lines: [] };
      depth = 1;
      continue;
    }
    if (cur) {
      const before = depth;
      for (const ch of line) depth += ch === '{' ? 1 : ch === '}' ? -1 : 0;
      if (depth <= 0) { blocks.push(cur); cur = null; continue; }
      cur.lines.push({ line, depth: before });
    }
  }
  const block = blocks.find((b) => b.name === `${name}Props`) || blocks.filter((b) => /Props$/.test(b.name)).pop() || blocks[0];
  if (!block) return { propsType: null, extends: [], props: [] };
  const props = [];
  let doc = [];
  let inDoc = false;
  for (const { line, depth } of block.lines) {
    const t = line.trim();
    if (t.startsWith('/**')) { inDoc = true; doc = []; }
    if (inDoc) {
      doc.push(t.replace(/^\/\*\*|\*\/$|^\*/g, '').trim());
      if (t.endsWith('*/')) inDoc = false;
      continue;
    }
    if (depth !== 1) continue;
    const m = t.match(/^(?:readonly\s+)?['"]?([\w$-]+)['"]?(\?)?\s*:\s*(.*?);?$/);
      if (m && m[3].endsWith('{')) m[3] = m[3] + ' … }';
    if (m) {
      const d = doc.filter(Boolean).join(' ');
      props.push({ name: m[1], type: m[3] || 'unknown', optional: !!m[2], doc: d.replace(/@deprecated\s*/, '').trim() || undefined, deprecated: /@deprecated/.test(d) || undefined });
      doc = [];
    }
  }
  return { propsType: block.name, extends: block.extends, props };
}

async function pool(items, n, fn) {
  const out = [];
  let i = 0;
  await Promise.all(Array.from({ length: n }, async () => {
    while (i < items.length) { const k = i++; out[k] = await fn(items[k]); }
  }));
  return out;
}

const list = JSON.parse(await cc(['list', '--all', '--json']));
const catalog = { package: opts.package, version: list.version, generatedAt: new Date().toISOString(), docsBase: DOCS_BASE, v2: {}, v1: {} };

for (const gen of ['v2', 'v1']) {
  const values = list[gen].filter((e) => !e.isType && /^[A-Z]/.test(e.name) && !/^[A-Z0-9_]+$/.test(e.name));
  process.stderr.write(`${gen}: ${values.length} component-like exports\n`);
  const results = await pool(values, 8, async (e) => {
    try {
      const text = await cc(['props', e.name, ...(gen === 'v1' ? ['--v1'] : [])]);
      return { e, ...parseProps(e.name, text) };
    } catch {
      return { e, propsType: null, extends: [], props: [] };
    }
  });
  for (const { e, propsType, extends: ext, props } of results) {
    const folder = e.module.split('/').filter((s) => s !== 'components-v2' && s !== 'components')[0] || '';
    const category = DOCS_CATEGORY[folder] || 'components';
    catalog[gen][e.name] = {
      module: e.module,
      import: gen === 'v2' ? `${opts.package}/v2` : opts.package,
      propsType, extends: ext.length ? ext : undefined, props,
      docsPath: gen === 'v2' ? `components/${category}/${kebab(e.name)}` : undefined,
      docsVerified: false,
    };
  }
}

// v1 → v2 migration hints (hand-curated table shipped next to `cc`).
const aliasFile = path.join(path.dirname(opts.cc), 'v1-to-v2.json');
if (fs.existsSync(aliasFile)) {
  const aliases = JSON.parse(fs.readFileSync(aliasFile, 'utf8'));
  for (const [name, hint] of Object.entries(aliases)) {
    if (catalog.v1[name]) catalog.v1[name].migration = { v2: hint.v2 ?? null, confidence: hint.confidence, note: hint.note };
  }
}

fs.mkdirSync(path.dirname(opts.out), { recursive: true });
fs.writeFileSync(opts.out, JSON.stringify(catalog, null, 2));
const count = (g) => Object.keys(catalog[g]).length;
const withProps = (g) => Object.values(catalog[g]).filter((c) => c.props.length).length;
process.stderr.write(`Wrote ${opts.out}\n  v2: ${count('v2')} (${withProps('v2')} with props)  v1: ${count('v1')} (${withProps('v1')} with props)\n`);
