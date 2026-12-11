// 入库第 74~75 篇（2027-04-03 起，每周两篇：周六 / 周三 09:00 北京时间）。
// 全部 published_at 钉在 UTC 01:00:00（= 北京 09:00），重放幂等。
// 两篇都是 2026-12-11 当天做完并已发版的事（v1.2.13 / v1.2.14），全文完成于 content/。
// 用法：node scripts/seed-74-75.mjs && npx wrangler d1 execute blog-db --remote --file=scripts/seed-74-75.sql
import { readFileSync, writeFileSync } from 'node:fs';
import { renderBody } from '../public/md.js';
import { sanitizeHtml } from '../src/clean.js';
import { bodyCoverFor } from '../src/cover.js';

const dir = new URL('../content/', import.meta.url);

/* at 一律写 UTC。localDay() 显示层再 +8，所以 01:00 UTC 落到北京当天 09:00，
   与排期表上的「周六 / 周三 09:00」是同一个时刻；写成 09:00 UTC 会晚八小时。 */
const posts = [
  {
    file: '74-admin-bare-css-stale.md',
    slug: 'admin-bare-css-stale',
    title: '登录后还是旧版样式：后台页那条没带版本号的 /style.css',
    category: 'log',
    summary:
      '前台样式表是 `/style.css?v=e2bc8400a8`，一年 immutable；后台 13 页和统计页却是裸 `/style.css`，`max-age=300, stale-while-revalidate=3600`。后台是 `html()` 直出、没有 `<!--THEME-->` 占位，绕过 `stampAssets`，所以永远拿不到内容哈希。部署后进后台，浏览器 5 分钟内还在吐旧副本——看到的就是上一版的散色。修法是新增 `styleCssLink()`，从 `ASSET_HASH` 同源取 `?v=` 与 integrity，13 处引用一处覆盖；再把「缺哈希退回裸链接」的兜底改成抛错，不让构建缺项静默降级。断言 ⑨ 守「不许裸引用」，改坏复验红，还原绿。',
    tags: ['cloudflare', 'workers', 'css', 'cache'],
    at: '2027-04-03 01:00:00',
  },
  {
    file: '75-sw-timeout-stale-html.md',
    slug: 'sw-timeout-stale-html',
    title: '刷新十次还是旧版：Service Worker 的 4 秒超时把 HTML 换成了缓存',
    category: 'log',
    summary:
      '线上体检 146/0、干净浏览器每页都是新样式，用户那边却「刷新多少次还是上一版」。根因在 SW 的 `networkFirst`：导航 4000ms 没响应就 `caches.match()` 取旧 HTML 顶上。HTML 里的 `?v=` 和 integrity 是构建快照，旧 HTML 配新 CSS 字节 → SRI 失败整页无样式；配浏览器里 immutable 的旧 CSS → 渲染上一版。实测旧 `?v=e3eee9ac35` 现在返回 140545 B 的新字节、sha384 与旧 integrity 对不上。修法是砍掉超时分支，只在 fetch 真失败时回落缓存，慢总比旧好。断言守「函数体不许出现 setTimeout」，改坏复验红。发版 v1.2.14。',
    tags: ['cloudflare', 'workers', 'javascript', 'cache'],
    at: '2027-04-07 01:00:00',
  },
];

const q = (s) => "'" + String(s).replace(/'/g, "''") + "'";

let sql = `-- 由 scripts/seed-74-75.mjs 生成，勿手改
-- 第 74~75 篇：每周两篇（周六 / 周三 09:00 北京时间 = 01:00 UTC），重放幂等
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
  console.log(`${post.slug.padEnd(24)} ${String(md.length).padStart(6)} 字 → html ${String(html.length).padStart(6)}B  封面首图 ${coverBody ? '有' : '无'}  ${post.at}`);
}

writeFileSync(new URL('./seed-74-75.sql', import.meta.url), sql);
console.log(`\nSQL ${sql.length} 字节 → scripts/seed-74-75.sql`);
