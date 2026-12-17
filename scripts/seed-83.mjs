// 入库第 83 篇（2027-09-29 周三 09:00 北京时间，接 34-54 批末篇 2027-09-22 之后）。
// published_at 钉在 UTC 01:00:00（= 北京 09:00），重放幂等。
// 这篇是 2026-12-17 凌晨的 String.replace $ 展开事故复盘：正文正则字面量 ...gif)$ 紧贴反引号，
// replacement 里的 $` 被展开成匹配位置之前的整份 <head>，alternate 变 2 条、线上 145/1。
// 用法：node scripts/seed-83.mjs && npx wrangler d1 execute blog-db --remote --file=scripts/seed-83.sql
import { readFileSync, writeFileSync } from 'node:fs';
import { renderBody } from '../public/md.js';
import { sanitizeHtml } from '../src/clean.js';
import { bodyCoverFor } from '../src/cover.js';

const dir = new URL('../content/', import.meta.url);

/* at 一律写 UTC。localDay() 显示层再 +8，01:00 UTC 落到北京当天 09:00。 */
const posts = [
  {
    file: '83-replace-dollar-expansion.md',
    slug: 'replace-dollar-expansion',
    title: '正文里的一个 $ 号把整份 head 复制进了页面：String.replace 的替换模式陷阱',
    category: 'log',
    summary:
      '线上体检从 146/0 掉到 145/1，唯一红是 /p/rss-enclosure-cover 出现两条 rel=alternate。查 D1 的 html_content：doctype 与 alternate 计数都是 0；本地 renderBody 输出也是 0——数据与渲染都干净。根因在 SSR 注入：src/index.js 用字符串形式的 .replace(占位, `<main>${article}</main>`) 拼正文，文章表格里一个正则字面量 ...gif)$ 让 $ 紧贴反引号，replacement 里的 $` 被 String.replace 展开成匹配位置之前的全部内容——从文档开头到 <main> 的整份 <head> 被重新插进正文。修法：src/index.js 38 处 .replace 的 replacement 全改函数形式 () => ...，带捕获组用 (_m,p1,p2)=>...；函数返回值不做 $ 展开。新增守卫 scripts/test-replace-injection.mjs：括号配平切参数、只抓「字符串模板 + 含插值 + 非箭头函数」，加 $` 行为自检；改坏复验必红，并顺带揪出 catbar 一处漏网；已进 npm test。部署后 146/0。',
    tags: ['javascript', 'ssr', 'rss', 'regex', 'debugging', 'testing'],
    at: '2027-09-29 01:00:00',
  },
];

const q = (s) => "'" + String(s).replace(/'/g, "''") + "'";

let sql = `-- 由 scripts/seed-83.mjs 生成，勿手改
-- 第 83 篇：周三 09:00 北京时间（01:00 UTC），重放幂等
-- INSERT 带 html_content / cover_body：与 src/api.js 新建路径同口径

`;

for (const post of posts) {
  const md = readFileSync(new URL(post.file, dir), 'utf8');
  const html = sanitizeHtml(renderBody(md));
  const coverBody = bodyCoverFor(md);
  sql += `INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES (${q(post.slug)}, ${q(post.title)}, ${q(md)}, ${q(html)}, ${q(coverBody)}, ${q(post.category)}, ${q(post.summary)},
        '', 0, 0, 0, 1, ${q(post.at)}, datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = ${q(post.title)}, content = ${q(md)}, html_content = ${q(html)}, cover_body = ${q(coverBody)},
                 summary = ${q(post.summary)}, category = ${q(post.category)},
                 published_at = ${q(post.at)}, updated_at = datetime('now')
  WHERE slug = ${q(post.slug)};

`;
  for (const t of post.tags) {
    sql += `INSERT INTO tags (name) VALUES (${q(t)}) ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = ${q(post.slug)} AND t.name = ${q(t)};
`;
  }
  console.log(`${post.slug.padEnd(30)} ${String(md.length).padStart(6)} 字 → html ${String(html.length).padStart(6)}B  封面首图 ${coverBody ? '有' : '无'}  ${post.at}`);
}

writeFileSync(new URL('./seed-83.sql', import.meta.url), sql);
console.log(`\nSQL ${sql.length} 字节 → scripts/seed-83.sql`);
