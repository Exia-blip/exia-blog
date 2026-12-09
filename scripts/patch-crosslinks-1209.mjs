#!/usr/bin/env node
// 补内链（12-09 pillar 上线当日）：
//   1) 两篇旧文 → /p/workers-blog-pillar（入链）
//   2) pillar 自身补 4 条漏掉的正文链接（sticky-toc / cls-empty-slots / ld-self-reference / success-but-not-through）
// 只更新 content / html_content / updated_at，不动标题、时间、分类、封面。
//
// 用法：node scripts/patch-crosslinks-1209.mjs > scripts/patch-crosslinks-1209.sql
//       npx wrangler d1 execute blog-db --remote --file scripts/patch-crosslinks-1209.sql
//
// 为什么同时写两个字段：读取侧优先用 html_content（src/index.js），只改 content 线上正文不会变。

import { readFileSync } from 'node:fs';
import { renderBody } from '../public/md.js';
import { sanitizeHtml } from '../src/clean.js';

const STAMP = process.argv.find((a) => a.startsWith('--stamp='))?.slice(8)
  || new Date().toISOString().slice(0, 19).replace('T', ' ');

const TARGETS = [
  { slug: 'worker-render-549-to-96', path: '../content/13-worker-render-549-to-96.md', needle: '/p/workers-blog-pillar' },
  { slug: 'three-layer-cache', path: '../content/14-three-layer-cache.md', needle: '/p/workers-blog-pillar' },
  { slug: 'workers-blog-pillar', path: '../content/21-workers-blog-pillar.md', needle: '/p/success-but-not-through' },
];

const q = (s) => `'${String(s).replace(/'/g, "''")}'`;

let out = `-- 补内链（pillar 入链 + pillar 自身补 4 链），由 scripts/patch-crosslinks-1209.mjs 生成（${STAMP}）\n\n`;
for (const { slug, path, needle } of TARGETS) {
  const md = readFileSync(new URL(path, import.meta.url), 'utf8');
  const html = sanitizeHtml(renderBody(md));
  out += `UPDATE posts SET content = ${q(md)}, html_content = ${q(html)}, updated_at = ${q(STAMP)} WHERE slug = ${q(slug)};\n`;
  out += `SELECT slug, instr(html_content, ${q(needle)}) AS link_at, length(html_content) AS len, updated_at FROM posts WHERE slug = ${q(slug)};\n\n`;
}
process.stdout.write(out);
