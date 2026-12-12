// 入库第 76~77 篇（2027-04-10 起，每周两篇：周六 / 周三 09:00 北京时间）。
// 全部 published_at 钉在 UTC 01:00:00（= 北京 09:00），重放幂等。
// 两篇都是 2026-12-13 凌晨做完并已部署的事（P-148 全链条 + 端口假红），全文完成于 content/。
// 用法：node scripts/seed-76-77.mjs && npx wrangler d1 execute blog-db --remote --file=scripts/seed-76-77.sql
import { readFileSync, writeFileSync } from 'node:fs';
import { renderBody } from '../public/md.js';
import { sanitizeHtml } from '../src/clean.js';
import { bodyCoverFor } from '../src/cover.js';

const dir = new URL('../content/', import.meta.url);

/* at 一律写 UTC。localDay() 显示层再 +8，所以 01:00 UTC 落到北京当天 09:00，
   与排期表上的「周六 / 周三 09:00」是同一个时刻；写成 09:00 UTC 会晚八小时。 */
const posts = [
  {
    file: '76-stale-html-two-sources.md',
    slug: 'stale-html-two-sources',
    title: '打开正常、刷新就乱：旧 HTML 从两个地方复活',
    category: 'log',
    summary:
      '同一个 URL 两个形态：我这边是双列大封面卡，用户那边是 01/02/03 带序号的单列文字列表。成因三层叠一起——CF 边缘 `stale-while-revalidate=86400` 让旧 HTML 活一天；Service Worker 的 `pages` 缓存又存了第二份（旧版 `networkFirst` 带 4 秒超时兜底）；旧 HTML 内联的主题白名单把 `localStorage` 里已下架的主题 id 判成合法值，`data-theme` 写成没有 CSS 的皮肤，`:root[data-theme="anzhiyu"] main.home .picks{display:none}` 失效，精选区立刻显形。修法三处：`EDGE_SWR` 86400→60、注册后 `r.update()`、把降级态做成两条 computed style 断言。文末更正一处误判：那形态一直都在，不是「代码生成不出来」。',
    tags: ['cloudflare', 'workers', 'cache', 'css'],
    at: '2027-04-10 01:00:00',
  },
  {
    file: '77-browser-check-port-collision.md',
    slug: 'browser-check-port-collision',
    title: '11 组断言同时红：端口被别的工作区占了',
    category: 'log',
    summary:
      '改完 Service Worker 注册跑 `check:browser`，11 组红了 8 组，连一个字没碰过的顶栏、搜索、评论、音乐球一起红。原因是 8788 被另一个工作区的 `workerd` 占着、8899 被 `mock-upstream.mjs` 占着，`ci-browser.mjs` 打印了「起 wrangler dev」却没验证起没起来，断言全跑到别人的站上——那站是 Hugo 构建的，样式表 `/scss/style.min…css`，`--accent` 为空、主样式表 0 张。判据只有一条：全组同时红且含未改动功能 → 先 `curl` 首页验自己的指纹（内容哈希样式表 / CSP nonce），再查代码。换到空闲端口 9123 全绿。',
    tags: ['testing', 'puppeteer', 'ci', 'cloudflare'],
    at: '2027-04-14 01:00:00',
  },
];

const q = (s) => "'" + String(s).replace(/'/g, "''") + "'";

let sql = `-- 由 scripts/seed-76-77.mjs 生成，勿手改
-- 第 76~77 篇：每周两篇（周六 / 周三 09:00 北京时间 = 01:00 UTC），重放幂等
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
  console.log(`${post.slug.padEnd(28)} ${String(md.length).padStart(6)} 字 → html ${String(html.length).padStart(6)}B  封面首图 ${coverBody ? '有' : '无'}  ${post.at}`);
}

writeFileSync(new URL('./seed-76-77.sql', import.meta.url), sql);
console.log(`\nSQL ${sql.length} 字节 → scripts/seed-76-77.sql`);
