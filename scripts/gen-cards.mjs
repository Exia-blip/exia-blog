// 为没有封面的文章生成标题卡（分享图）。
// 用法：node scripts/gen-cards.mjs            # 只出图，打印待执行的 SQL
//       node scripts/gen-cards.mjs --apply    # 出图并直接把 cover 写回 D1
//
// 图片由 scripts/gen-title-cards.py 渲染（Pillow，中文字体可靠），再由
// optimize-assets.mjs 压索引色（P-105）：Pillow 吐的是 PNG24，40 张合计 2.3MB、
// 单张 60K+，直接发布会被 test-assets 的 800K/45K 闸门挡下。压缩接在渲染之后，
// 让脚本的产物天生可发布，不依赖「记得手动跑一次 assets」。
// 这里负责：从 D1 取文章 → 交给 Python → 压图 → 生成 UPDATE 语句。
import { execSync, execFileSync } from 'node:child_process';
import { writeFileSync, existsSync, statSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { pickStat } from '../src/stat.js';

const here = dirname(fileURLToPath(import.meta.url));
const root = dirname(here);
const apply = process.argv.includes('--apply');

const sql =
  "SELECT slug, title, category, COALESCE(NULLIF(published_at,''), created_at) AS date, cover FROM posts " +
  'WHERE hidden = 0 AND is_private = 0 ORDER BY id';

function d1(command) {
  // Windows 上 npx 是 .cmd，execFileSync 直接拉不起；走 shell 并把 SQL 的引号转成双引号
  const escaped = command.replace(/"/g, '\\"');
  const out = execSync(`npx wrangler d1 execute blog-db --remote --json --command="${escaped}" -y`, {
    cwd: root,
    encoding: 'utf8',
    maxBuffer: 32 * 1024 * 1024,
  });
  const start = out.indexOf('[');
  const end = out.lastIndexOf(']');
  if (start < 0) throw new Error(`wrangler 输出里没有 JSON：${out.slice(0, 200)}`);
  return JSON.parse(out.slice(start, end + 1));
}

const res = d1(sql);
const rows = res.flatMap((r) => r.results || []);
if (!rows.length) {
  console.log('没有文章');
  process.exit(0);
}

/* 数字从标题里抽，抽取规则只有 src/stat.js 一份（运行时文章页也用同一份）。
   这里只负责把结果拆成排版要用的三块：大字、单位、副行。
   抽不到的卡不加字段，Python 走原来的纯标题版式。 */
function statPayload(title) {
  const st = pickStat(title);
  if (!st) return null;
  if (st.kind === 'pair') {
    const { from, to } = st;
    const sub = `→ ${to.num}${to.unit}`;
    return { big: from.num, unit: from.unit, sub, text: `${from.num}${from.unit} ${sub}` };
  }
  const { value } = st;
  return { big: value.num, unit: value.unit, sub: '', text: `${value.num}${value.unit}` };
}

const posts = rows.map((r) => ({
  slug: r.slug,
  title: r.title,
  category: r.category || '',
  date: String(r.date || '').slice(0, 10),
  stat: statPayload(r.title),
}));
const withStat = posts.filter((p) => p.stat).length;

const input = join(here, '.cards-input.json');
writeFileSync(input, JSON.stringify(posts, null, 2), 'utf8');
console.log(`渲染 ${posts.length} 张标题卡（${withStat} 张带战果数字）…`);
execFileSync('python', [join(here, 'gen-title-cards.py'), input], { cwd: root, stdio: 'inherit' });
console.log('压缩索引色（gen-cards 产物必须过 assets 预算闸门，见 P-105）…');
execFileSync(process.execPath, [join(here, 'optimize-assets.mjs')], { cwd: root, stdio: 'inherit' });

// 只给「还没有手填封面」的文章挂卡：作者自己指定的封面永远优先
const need = rows.filter((r) => !String(r.cover || '').trim());
const lines = [
  '-- 标题卡：没有手填封面的文章，用生成的分享图当封面',
  '-- 由 scripts/gen-cards.mjs 生成',
  ...need.map(
    (r) => `UPDATE posts SET cover = '/cards/${r.slug}.png' WHERE slug = '${r.slug}' AND (cover IS NULL OR cover = '');`
  ),
];
const sqlFile = join(here, 'seed-cards.sql');
writeFileSync(sqlFile, lines.join('\n') + '\n', 'utf8');

const missing = need.filter((r) => !existsSync(join(root, 'public', 'cards', `${r.slug}.png`)));
if (missing.length) {
  console.error(`⚠ 这些文章没有对应的 PNG：${missing.map((m) => m.slug).join(', ')}`);
}
const kb = need.reduce((n, r) => n + (existsSync(join(root, 'public', 'cards', `${r.slug}.png`))
  ? statSync(join(root, 'public', 'cards', `${r.slug}.png`)).size
  : 0), 0) / 1024;
console.log(`\n待挂卡 ${need.length} 篇，PNG 合计 ${kb.toFixed(1)} KB`);
console.log(`SQL 已写入 scripts/seed-cards.sql`);

if (apply) {
  console.log('\n写回 D1…');
  execSync('npx wrangler d1 execute blog-db --remote --file=./scripts/seed-cards.sql -y', {
    cwd: root,
    stdio: 'inherit',
  });
}
