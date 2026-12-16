#!/usr/bin/env node
// 补内链（12-16 检查 12-15 rss-enclosure-cover 上线后的入链缺口）：
//   1) r2-image-pipeline（封面三层兜底段后）→ /p/rss-enclosure-cover
//   2) three-layer-cache（RSS 每次现算段后）→ /p/rss-enclosure-cover
// 只更新 content / html_content / updated_at，不动标题、时间、分类、封面。
//
// 用法：node scripts/patch-crosslinks-1216.mjs > scripts/patch-crosslinks-1216.sql
//       npx wrangler d1 execute blog-db --remote --file scripts/patch-crosslinks-1216.sql
//
// 为什么同时写两个字段：读取侧优先用 html_content（src/index.js），只改 content 线上正文不会变。

import { readFileSync } from 'node:fs';
import { renderBody } from '../public/md.js';
import { sanitizeHtml } from '../src/clean.js';

const STAMP = process.argv.find((a) => a.startsWith('--stamp='))?.slice(8)
  || new Date().toISOString().slice(0, 19).replace('T', ' ');

const TARGETS = [
  { slug: 'r2-image-pipeline', path: '../content/10-r2-image-pipeline.md', needle: '/p/rss-enclosure-cover' },
  { slug: 'three-layer-cache', path: '../content/14-three-layer-cache.md', needle: '/p/rss-enclosure-cover' },
];

const q = (s) => `'${String(s).replace(/'/g, "''")}'`;

let out = `-- 补内链（指向 rss-enclosure-cover），由 scripts/patch-crosslinks-1216.mjs 生成（${STAMP}）\n\n`;
for (const { slug, path, needle } of TARGETS) {
  const md = readFileSync(new URL(path, import.meta.url), 'utf8');
  const html = sanitizeHtml(renderBody(md));
  out += `UPDATE posts SET content = ${q(md)}, html_content = ${q(html)}, updated_at = ${q(STAMP)} WHERE slug = ${q(slug)};\n`;
  out += `SELECT slug, instr(html_content, ${q(needle)}) AS link_at, length(html_content) AS len, updated_at FROM posts WHERE slug = ${q(slug)};\n\n`;
}
process.stdout.write(out);
