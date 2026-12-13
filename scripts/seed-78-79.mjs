// 入库第 78~79 篇（2027-04-17 起，接 76/77 的周六 / 周三 09:00 北京时间节奏）。
// 全部 published_at 钉在 UTC 01:00:00（= 北京 09:00），重放幂等。
// 两篇都是 2026-12-14 凌晨做完的收口：主题引导掐断本地入口 + 浏览器测试自动选端口。
// 用法：node scripts/seed-78-79.mjs && npx wrangler d1 execute blog-db --remote --file=scripts/seed-78-79.sql
import { readFileSync, writeFileSync } from 'node:fs';
import { renderBody } from '../public/md.js';
import { sanitizeHtml } from '../src/clean.js';
import { bodyCoverFor } from '../src/cover.js';

const dir = new URL('../content/', import.meta.url);

/* at 一律写 UTC。localDay() 显示层再 +8，所以 01:00 UTC 落到北京当天 09:00，
   与排期表上的「周六 / 周三 09:00」是同一个时刻；写成 09:00 UTC 会晚八小时。 */
const posts = [
  {
    file: '78-theme-no-localstorage-theme.md',
    slug: 'theme-no-localstorage-theme',
    title: '主题不再读 localStorage：把旧 HTML 复活的最后一个入口掐掉',
    category: 'log',
    summary:
      '刷新后整站降级的链条有两个入口：服务端旧 HTML 内联的主题白名单，以及浏览器 localStorage 里多年积攒的旧主题 id。把 stale-while-revalidate 从 86400 砍到 60 只压住了前者；这次直接拆掉后者——主题引导不再读 x_theme，只认服务端下发的当前值 + 显式 ?theme= 预览，明暗三档 x_mode 保留。改动两行，却引爆了 test-admin-nav 拿 x_theme 当注入指纹的旧断言，同步换成 x_mode。新增 TC-48：源码不得读 x_theme、四个陈旧 id 都不能改写 data-theme、x_mode 仍生效；改坏实测红、还原绿。剩余架构遗留是 __THEME_IDS__ 仍随 HTML 缓存，彻底解要把主题规则提到 :root。',
    tags: ['theme', 'cache', 'cloudflare', 'testing'],
    at: '2027-04-17 01:00:00',
  },
  {
    file: '79-browser-check-port-auto.md',
    slug: 'browser-check-port-auto',
    title: '别让测试连到别人的站：自动选端口 + 站点指纹',
    category: 'log',
    summary:
      '上次给出「全红先查端口」的临时解法 CI_PORT=9123，有效但把负担留给人。这次把两件事做进 ci-browser.mjs：没给 CI_PORT 时用 node:net 的 listen(0) 向系统要空闲端口，不再碰固定号；waitReady 不再只看 r.ok（别人的站也返回 200），而是读正文验 /style.css?v= 指纹，连错直接报出对方 title 并退出。显式 CI_PORT / BASE / --no-server 行为不变。不带任何端口环境变量跑 check:browser 22 通过 0 失败。教训与主题降级同源：判据的输入不是你以为的那个东西。',
    tags: ['testing', 'puppeteer', 'ci', 'tooling'],
    at: '2027-04-21 01:00:00',
  },
];

const q = (s) => "'" + String(s).replace(/'/g, "''") + "'";

let sql = `-- 由 scripts/seed-78-79.mjs 生成，勿手改
-- 第 78~79 篇：每周两篇（周六 / 周三 09:00 北京时间 = 01:00 UTC），重放幂等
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

writeFileSync(new URL('./seed-78-79.sql', import.meta.url), sql);
console.log(`\nSQL ${sql.length} 字节 → scripts/seed-78-79.sql`);
