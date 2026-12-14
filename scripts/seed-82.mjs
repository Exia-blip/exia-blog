// 入库第 82 篇（2027-05-02 起，接 80/81 的周六 09:00 北京时间节奏）。
// published_at 钉在 UTC 01:00:00（= 北京 09:00），重放幂等。
// 这篇是 2026-12-15 凌晨的遮罩美化收口：.hf-mask 中性黑 → 主色深阶 + 双层断言。
// 用法：node scripts/seed-82.mjs && npx wrangler d1 execute blog-db --remote --file=scripts/seed-82.sql
import { readFileSync, writeFileSync } from 'node:fs';
import { renderBody } from '../public/md.js';
import { sanitizeHtml } from '../src/clean.js';
import { bodyCoverFor } from '../src/cover.js';

const dir = new URL('../content/', import.meta.url);

/* at 一律写 UTC。localDay() 显示层再 +8，01:00 UTC 落到北京当天 09:00。 */
const posts = [
  {
    file: '82-hero-mask-one-neutral-color.md',
    slug: 'hero-mask-one-neutral-color',
    title: '整套配色都收敛了，为什么还有一块灰的：遮罩层这个隐形调色参与者',
    category: 'log',
    summary:
      '六张封面收敛到蓝紫一套、作者卡/分类卡/订阅卡全换主色之后，首页仍有一块灰——右侧"最新"大卡的遮罩 .hf-mask 用 rgba(0,0,0,.66)，中性黑盖在蓝紫封面上把整张图洗成灰黑，是全站最后一处中性色块。改成主色深阶 rgba(18,24,78,.74)，白字对比度不降、封面保留色相，且深阶写死不用 var(--accent)——浅色模式 accent 偏亮压不住白字。加两层断言：静态层验源码遮罩每个 rgb 在蓝紫色阶，真值层验浏览器 computed 渐变同为蓝紫；两层都改坏复验通过。关键坑：build:sri 会从 src/style.css 重建产物，改坏实验只改 public/style.css 会被覆盖成假绿，必须改源文件。附全站 rgba(0,0,0,x) 清单——阴影/文字投影是效果不是颜色，判据看它铺不铺满面积。',
    tags: ['css', 'design', 'testing', 'puppeteer'],
    at: '2027-05-02 01:00:00',
  },
];

const q = (s) => "'" + String(s).replace(/'/g, "''") + "'";

let sql = `-- 由 scripts/seed-82.mjs 生成，勿手改
-- 第 82 篇：周六 09:00 北京时间（01:00 UTC），重放幂等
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

writeFileSync(new URL('./seed-82.sql', import.meta.url), sql);
console.log(`\nSQL ${sql.length} 字节 → scripts/seed-82.sql`);
