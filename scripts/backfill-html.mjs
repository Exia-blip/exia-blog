#!/usr/bin/env node
// 把存量文章的正文渲染成 html_content / cover_body 写回 D1。
//
// 为什么要单独跑一次：html_content 是「发布时顺手存下来」的，而现有文章
// 都是加列之前入库的，读取侧会退回现算 —— 能跑，但每次回源都在烧 CPU。
// 这个脚本负责把历史账补齐，之后读取侧就永远命中成品。
//
// 用法：
//   node scripts/backfill-html.mjs              只补 html_content 为空的行
//   node scripts/backfill-html.mjs --all        全部重算（渲染逻辑改过之后用）
//   node scripts/backfill-html.mjs --dry        只打印统计，不写库
//   node scripts/backfill-html.mjs --check      只查线上有无空行，退出码 0=无需回填 / 1=需要
//   node scripts/backfill-html.mjs --local      打本地库（wrangler dev 的 D1）
//
// 发布新文章不需要手动跑：src/api.js 写入时已落 html_content / cover_body。
// --check 用于发布后按需确认；渲染逻辑（md.js / clean.js / cover.js）改动后用 --all 重算存量。

import { execFileSync } from 'node:child_process';
import { writeFileSync, unlinkSync } from 'node:fs';
import { renderBody } from '../public/md.js';
import { sanitizeHtml } from '../src/clean.js';
import { bodyCoverFor } from '../src/cover.js';

const argv = new Set(process.argv.slice(2));
const ALL = argv.has('--all');
const DRY = argv.has('--dry');
const CHECK = argv.has('--check');
const LOCAL = argv.has('--local');
const DB = 'blog-db';

/* 直接跑 node_modules 里的 wrangler.js，不走 npx / .cmd。
   Windows 上 npx 是 .cmd，shell:true 会把带空格的 SQL 拆成十几个参数
   （第一次就栽在这：--command 后面的 SQL 被当成了列名列表）。 */
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
const require = createRequire(import.meta.url);
const WRANGLER = join(dirname(require.resolve('wrangler/package.json')), 'bin', 'wrangler.js');

/* 代理偶发 `fetch failed`（这个环境里约 1/4 概率），重跑即通。
   重试对读安全；写库也是 `SET 列=定值` 的幂等 UPDATE，重复执行不产生副作用。 */
const wranglerOnce = (args) =>
  execFileSync(process.execPath, [WRANGLER, 'd1', 'execute', DB, ...args], {
    encoding: 'utf8',
    maxBuffer: 64 * 1024 * 1024,
    stdio: ['ignore', 'pipe', 'pipe'],
  });
const wrangler = (args) => {
  for (let attempt = 1; ; attempt++) {
    try {
      return wranglerOnce(args);
    } catch (e) {
      const transient = /fetch failed|ETIMEDOUT|ECONNRESET/i.test(String(e.stderr || e.message));
      if (!transient || attempt >= 3) throw e;
      process.stderr.write(`  [重试 ${attempt}/3] D1 连接抖动，稍候再试…\n`);
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 600);
    }
  }
};

/* wrangler 会把日志和 JSON 混着打到 stdout，从第一个 [{ 开始截，
   再取 results。进度条那几行不管，JSON.parse 会自己抛。 */
function d1Json(args) {
  const out = wrangler(args);
  const i = out.search(/\[\s*\{\s*"results"/);
  if (i < 0) throw new Error('取不到 JSON：' + out.slice(0, 300));
  return JSON.parse(out.slice(i));
}

const q = (s) => `'${String(s).replace(/'/g, "''")}'`;

console.log(`目标库：${DB}${LOCAL ? '（本地）' : '（线上）'}${DRY ? ' · dry run' : ''}${CHECK ? ' · check' : ''}\n`);

/* --check：一条聚合 SQL 就够，不拉全部正文。CI / 发布后按需确认用，
   空行 > 0 时退出码 1，方便接 `&&` 或 CI 步骤。 */
if (CHECK) {
  const r = d1Json([
    ...(LOCAL ? ['--local'] : ['--remote']),
    '--json',
    '--command',
    /* 空正文草稿（content=''）回填后仍是空串，永远补不齐 —— 不该算欠账，
       否则 check 会因为一篇空草稿永久返回 1，CI/验收每轮都误报。 */
    "SELECT COUNT(*) AS total, SUM(CASE WHEN (html_content IS NULL OR html_content='') AND content<>'' THEN 1 ELSE 0 END) AS missing FROM posts",
  ])[0].results[0];
  const missing = r.missing ?? 0;
  console.log(`共 ${r.total} 篇，html_content 空 ${missing} 篇`);
  if (missing > 0) {
    console.log('→ 有文章走读取侧现算兜底。跑 npm run backfill:html 补齐。');
    process.exitCode = 1;
  } else {
    console.log('→ 全部已回填，读取侧兜底分支不会被触发。');
  }
  process.exit(process.exitCode || 0);
}

const rows = d1Json([
  ...(LOCAL ? ['--local'] : ['--remote']),
  '--json',
  '--command',
  `SELECT p.id, p.slug, p.content, p.html_content, p.cover_body,
     (SELECT GROUP_CONCAT(t.name, char(31)) FROM post_tags pt JOIN tags t ON t.id = pt.tag_id WHERE pt.post_id = p.id) AS tag_names
   FROM posts p ORDER BY p.id`,
])[0].results;

/* 同上：空正文草稿跳过，省得每次都渲染一篇 0 字文章再写一个空串回去。 */
const todo = ALL ? rows : rows.filter((r) => !r.html_content && r.content);
console.log(`共 ${rows.length} 篇，待处理 ${todo.length} 篇${ALL ? '（--all 全量重算）' : '（其余已有 html_content）'}`);

if (!todo.length) {
  console.log('没有需要回填的行。');
  process.exit(0);
}

const updates = [];
let totalHtml = 0;
let totalMd = 0;
let emptyCover = 0;
const t0 = Date.now();

for (const r of todo) {
  const md = String(r.content || '');
  const tags = r.tag_names ? String(r.tag_names).split('\x1f') : [];
  const html = sanitizeHtml(renderBody(md, { tags }));
  const cover = bodyCoverFor(md);
  totalMd += md.length;
  totalHtml += html.length;
  if (!cover) emptyCover++;
  updates.push(
    `UPDATE posts SET html_content = ${q(html)}, cover_body = ${q(cover)} WHERE id = ${Number(r.id)};`
  );
  process.stdout.write(`\r  渲染 ${updates.length}/${todo.length}  ${r.slug}`.slice(0, 80).padEnd(80));
}

const ms = Date.now() - t0;
console.log(`\r  渲染完成 ${updates.length} 篇，耗时 ${ms}ms`.padEnd(80));
console.log(
  `  Markdown ${(totalMd / 1024).toFixed(0)}KB → HTML ${(totalHtml / 1024).toFixed(0)}KB` +
    `（体积 +${Math.round((totalHtml / Math.max(1, totalMd) - 1) * 100)}%）；${emptyCover} 篇没有正文首图`
);

if (DRY) {
  console.log('\ndry run：不写库。');
  process.exit(0);
}

/* 分批写：一条 UPDATE 里塞进整篇 HTML，27 篇一次发出去 SQL 文件会到几百 KB，
   wrangler 上传和 D1 解析都没必要扛这个。每批 8 条，失败能定位到批。 */
const BATCH = 8;
for (let i = 0; i < updates.length; i += BATCH) {
  const chunk = updates.slice(i, i + BATCH);
  const file = `.tmp-backfill-${i / BATCH}.sql`;
  writeFileSync(file, chunk.join('\n') + '\n');
  const args = ['--file=' + file, ...(LOCAL ? ['--local'] : ['--remote'])];
  try {
    wrangler(args);
    console.log(`  写入 ${Math.min(i + BATCH, updates.length)}/${updates.length}`);
  } finally {
    unlinkSync(file);
  }
}

const check = d1Json([
  ...(LOCAL ? ['--local'] : ['--remote']),
  '--json',
  '--command',
  'SELECT COUNT(*) AS n, SUM(CASE WHEN html_content = \'\' THEN 1 ELSE 0 END) AS empty FROM posts',
])[0].results[0];

console.log(`\n完成：${check.n} 篇，html_content 仍为空 ${check.empty ?? 0} 篇`);
if (check.empty > 0) {
  console.log('还有空行 —— 要么这批跳过了（已存在），要么 UPDATE 被截断，重跑一次看日志。');
  process.exitCode = 1;
}
