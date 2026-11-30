#!/usr/bin/env node
/**
 * D1 → Git：把线上文章正文导成 content/*.md，元数据写进 content/index.json。
 *
 *   node scripts/d1-to-md.mjs            # 只比对（默认）：报差异，不改文件
 *   node scripts/d1-to-md.mjs --write    # 补齐缺失的、覆盖内容过期的
 *   node scripts/d1-to-md.mjs --dry      # 与 --write 同样规划，但一个字节都不写
 *
 * 为什么正文和元数据要分开存：
 *   `scripts/gen-*.mjs`（gen-b-series / gen-blog-series / gen-comment-anti-spam …）
 *   都是按固定文件名**直接读正文**生成 seed SQL 的。给 .md 加 frontmatter，那些
 *   生成器吐出来的文章开头就会多一段 `---`。所以 .md 只能是纯正文，标题、日期、
 *   分类、系列这些另存 index.json —— 恢复一篇时两边拼起来就是完整的。
 *
 * 为什么默认不写：
 *   D1 是线上真源，但人可能刚在本地改过 md 还没回写线上。默认只比对，看清楚了再
 *   `--write`。CI 跑不了这个（要连线上库），所以它是发版前的可选动作，不进 npm test。
 *
 * 幂等：index.json 不带时间戳，内容没变就一个字节都不动，重复跑不产生 diff。
 */
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync, readdirSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const DIR = join(ROOT, 'content');
const WRITE = process.argv.includes('--write');
const DRY = process.argv.includes('--dry');

const SQL = `SELECT slug, title, content, cover, category, is_private, hidden,
                    review_status, series, series_order, published_at, created_at
             FROM posts ORDER BY id`;

function pull() {
  /* 直接跑 wrangler 的入口 js，不走 shell：SQL 里有空格和逗号，
     走 shell 会被拆词，npx 那边收到的 --command 就断了。 */
  const out = execFileSync(
    process.execPath,
    [join(ROOT, 'node_modules/wrangler/bin/wrangler.js'), 'd1', 'execute', 'blog-db', '--remote', '--json', '--command', SQL],
    { cwd: ROOT, encoding: 'utf8', maxBuffer: 64 << 20, stdio: ['ignore', 'pipe', 'ignore'] }
  );
  /* wrangler 会在 JSON 前打印代理警告之类的行，剥到第一个 `[` 为止 */
  const start = out.indexOf('[');
  const end = out.lastIndexOf(']');
  if (start < 0 || end < 0) throw new Error('wrangler 没返回 JSON');
  return JSON.parse(out.slice(start, end + 1))[0].results;
}

/** 现有文件：slug → 文件名。只认 `NN-slug.md`，`EDITORIAL.md` 这类不参与。 */
function localFiles() {
  const map = new Map();
  let maxNo = 0;
  for (const f of readdirSync(DIR)) {
    const m = f.match(/^(\d+)-(.+)\.md$/);
    if (!m) continue;
    maxNo = Math.max(maxNo, Number(m[1]));
    map.set(m[2], f);
  }
  return { map, maxNo };
}

const norm = (s) => String(s == null ? '' : s).replace(/\r\n/g, '\n').trim();

const rows = pull();
const { map, maxNo } = localFiles();

let next = maxNo + 1;
const plan = [];   // { file, slug, row, reason }
const index = [];

for (const r of rows) {
  let file = map.get(r.slug);
  let reason = '';
  const want = norm(r.content);
  /* 空正文草稿不落文件：留一个 0 字节 .md 只是噪音，Git 里也 diff 不出东西。
     index.json 里仍在（file 为空串），恢复时知道「这篇线上本来就没正文」。 */
  if (!want) {
    index.push({
      file: '',
      slug: r.slug,
      title: r.title,
      published_at: r.published_at,
      created_at: r.created_at,
      category: r.category || '',
      series: r.series || '',
      series_order: r.series_order || 0,
      cover: r.cover || '',
      is_private: r.is_private,
      hidden: r.hidden,
      review_status: r.review_status,
    });
    continue;
  }
  if (!file) {
    file = `${String(next++).padStart(2, '0')}-${r.slug}.md`;
    reason = '缺失';
  } else {
    const have = norm(readFileSync(join(DIR, file), 'utf8'));
    if (have !== want) reason = `内容不一致（本地 ${have.length} 字 / 线上 ${want.length} 字）`;
  }
  if (reason) plan.push({ file, slug: r.slug, row: r, reason });
  index.push({
    file,
    slug: r.slug,
    title: r.title,
    published_at: r.published_at,
    created_at: r.created_at,
    category: r.category || '',
    series: r.series || '',
    series_order: r.series_order || 0,
    cover: r.cover || '',
    is_private: r.is_private,
    hidden: r.hidden,
    review_status: r.review_status,
  });
}

/* 末尾换行统一成 "\n"：写出去的文件要能被 git 当文本 diff，不能被 CRLF 污染 */
const body = (s) => {
  const t = String(s == null ? '' : s).replace(/\r\n/g, '\n').replace(/\s+$/, '');
  return t ? `${t}\n` : '';
};

console.log(`线上 ${rows.length} 篇 · 本地 ${map.size} 篇 · 待处理 ${plan.length} 篇`);

if (!plan.length) {
  console.log('正文全部一致。');
} else {
  for (const p of plan) console.log(`  ${p.reason.padEnd(34)} ${p.file}`);
}

const indexPath = join(DIR, 'index.json');
const nextIndex = `${JSON.stringify({ posts: index }, null, 2)}\n`;
const indexSame = existsSync(indexPath) && readFileSync(indexPath, 'utf8') === nextIndex;
if (!indexSame) console.log(`index.json ${existsSync(indexPath) ? '会更新' : '会新建'}（${index.length} 条元数据）`);

if (!WRITE) {
  if (plan.length || !indexSame) console.log('\n加 --write 落盘。');
  process.exit(0);
}
if (DRY) {
  console.log('\n--dry：规划如上，未写任何文件。');
  process.exit(0);
}

let written = 0;
for (const p of plan) {
  writeFileSync(join(DIR, p.file), body(p.row.content));
  written++;
}
if (!indexSame) {
  writeFileSync(indexPath, nextIndex);
  written++;
}
console.log(`\n已写入 ${written} 个文件（${plan.length} 篇正文 + ${indexSame ? 0 : 1} 份索引）`);
