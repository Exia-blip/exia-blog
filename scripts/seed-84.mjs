// 入库第 84 篇（原排期 2027-10-06，2026-12-29 按需求提前发布，补上线上 404 与 sitemap）。
// published_at 钉在 UTC 01:00:00（= 北京 09:00），重放幂等。
// 这篇是「夜读 Night Atelier」风格设计与三层覆盖链复盘：:root 权重被主题块压过、
// 部件块残留旧渐变/橙紫/重阴影、列表展示封面要走 display_cover，最终 167/0。
// 用法：node scripts/seed-84.mjs && npx wrangler d1 execute blog-db --remote --file=scripts/seed-84.sql
import { readFileSync, writeFileSync } from 'node:fs';
import { renderBody } from '../public/md.js';
import { sanitizeHtml } from '../src/clean.js';
import { bodyCoverFor } from '../src/cover.js';

const dir = new URL('../content/', import.meta.url);

/* at 一律写 UTC。localDay() 显示层再 +8，01:00 UTC 落到北京当天 09:00。 */
const posts = [
  {
    file: '84-night-atelier-override-chain.md',
    slug: 'night-atelier-override-chain',
    title: '改 :root 不生效、标题仍旧无衬线：给这个站设计一套配色的三层覆盖链',
    category: 'log',
    summary:
      '给站点重做「夜读 Night Atelier」配色时，前后被三层覆盖拦住。第一层：:root[data-theme="anzhiyu"] 权重 (0,2,0) 压过 :root 的 (0,1,0)，只改九槽导致首轮上线只有「去实心蓝块」生效、色板与衬线标题没变；把九槽在浅深主题块逐槽对齐、删掉 --serif/--sans 覆写才落地。第二层：变量对了，部件块仍残留 .post-head h1 无衬线、.btn.primary 旧渐变+重阴影、.md h2::before 紫渐变、8 条 --tw 橙紫圆点死规则与四处常驻重阴影，逐一清零并把 [P-151] 收成 10 条断言。第三层：shapePost 把 cover 换成轮换预设图，列表无字插画必须补 display_cover 贯通 shapePost/SSR/Pjax；/cards/ 82 张烧录标题卡只留 og:image 与 RSS。最终 82 张无字插画、CSS gzip 25281/26000 B、check:live 167/0。',
    tags: ['css', 'design', 'theme', 'testing', 'cache'],
    cover: '/cards/night-atelier-override-chain.webp',
    at: '2026-12-28 01:00:00',
  },
];

const q = (s) => "'" + String(s).replace(/'/g, "''") + "'";

let sql = `-- 由 scripts/seed-84.mjs 生成，勿手改
-- 第 84 篇：2026-12-28 09:00 北京时间（01:00 UTC）提前发布，重放幂等
-- INSERT 带 html_content / cover_body：与 src/api.js 新建路径同口径
-- renderBody 按本文 tags 白名单出正文内联 /tag/ 链接

`;

for (const post of posts) {
  const md = readFileSync(new URL(post.file, dir), 'utf8');
  const html = sanitizeHtml(renderBody(md, { tags: post.tags }));
  const coverBody = bodyCoverFor(md);
  sql += `INSERT INTO posts (slug, title, content, html_content, cover_body, cover, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES (${q(post.slug)}, ${q(post.title)}, ${q(md)}, ${q(html)}, ${q(coverBody)}, ${q(post.cover)}, ${q(post.category)}, ${q(post.summary)},
        '', 0, 0, 0, 1, ${q(post.at)}, datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = ${q(post.title)}, content = ${q(md)}, html_content = ${q(html)}, cover_body = ${q(coverBody)},
                 cover = ${q(post.cover)}, summary = ${q(post.summary)}, category = ${q(post.category)},
                 published_at = ${q(post.at)}, updated_at = datetime('now')
  WHERE slug = ${q(post.slug)};

`;
  for (const t of post.tags) {
    sql += `INSERT INTO tags (name) VALUES (${q(t)}) ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = ${q(post.slug)} AND t.name = ${q(t)};
`;
  }
  console.log(`${post.slug.padEnd(32)} ${String(md.length).padStart(6)} 字 → html ${String(html.length).padStart(6)}B  封面首图 ${coverBody ? '有' : '无'}  ${post.at}`);
}

writeFileSync(new URL('./seed-84.sql', import.meta.url), sql);
console.log(`\nSQL ${sql.length} 字节 → scripts/seed-84.sql`);
