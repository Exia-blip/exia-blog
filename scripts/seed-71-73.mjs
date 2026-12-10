// 入库第 71~73 篇（2027-03-24 起，每周两篇：周三 / 周六 09:00 北京时间）。
// 全部 published_at 钉在 UTC 01:00:00（= 北京 09:00），重放幂等。
// 三篇都是 2026-12-11 当天做完的事，全文完成于 content/。
// 用法：node scripts/seed-71-73.mjs && npx wrangler d1 execute blog-db --remote --file=scripts/seed-71-73.sql
import { readFileSync, writeFileSync } from 'node:fs';
import { renderBody } from '../public/md.js';
import { sanitizeHtml } from '../src/clean.js';
import { bodyCoverFor } from '../src/cover.js';

const dir = new URL('../content/', import.meta.url);

/* at 一律写 UTC。localDay() 显示层再 +8，所以 01:00 UTC 落到北京当天 09:00，
   与排期表上的「周三 / 周六 09:00」是同一个时刻；写成 09:00 UTC 会晚八小时。 */
const posts = [
  {
    file: '71-pjax-hidden-target.md',
    slug: 'pjax-hidden-target',
    title: '点不到的第二篇文章：一条真浏览器断言把隐藏卡当成了靶子',
    category: 'log',
    summary:
      '一条 Pjax 断言稳定报 `Node is either not clickable or not an Element`，第一反应是遮罩、粘性导航、动画未完成——全查了一遍，没有一个成立。真正的靶子根本不在视口里：断言按 DOM 顺序挑「第二篇站内文章链接」，第一个命中精选区块的 `a.pick`，而 anzhiyu 主题下 `:root[data-theme="anzhiyu"] main.home .picks{display:none}`，隐藏元素 `getBoundingClientRect()` 是 0×0，点不到。不是页面挡住链接，是断言挑了一个看不见的链接。修法只在断言侧加宽高过滤；反向验证去掉过滤复现 EXIT=1，加回 20 条全绿。',
    tags: ['cloudflare', 'workers', 'debugging', 'javascript'],
    at: '2027-03-24 01:00:00',
  },
  {
    file: '72-home-palette-one-scale.md',
    slug: 'home-palette-one-scale',
    title: '首页四组散色收到一套色阶：CSS 从超预算 6 B 到余 113 B',
    category: 'log',
    summary:
      'hero 图标蓝/紫/青/橙、栏目卡蓝/橙/青、订阅卡绿、推荐按钮玫红——四组色各说各话，并排就成了四个产品拼在一起。全部收到 `linear-gradient(135deg, var(--accent), #6f8dff)`；四块图标靠 `filter: brightness(.9/1/1.08/1.16)` 拉开明暗，不换色相。用变量不用硬编码，明暗主题自动适配。副产品是预算：gzip 26006 → 25887 B，改前已超 26000 上限 6 B，改后余 113 B。附 `build:sri` 顺序、清缓存重启、截图与三条断言的验真步骤。',
    tags: ['css', 'theme', 'design', 'cloudflare'],
    at: '2027-03-27 01:00:00',
  },
  {
    file: '73-hidden-guard-discovery.md',
    slug: 'hidden-guard-discovery',
    title: '按类名盘点的 hidden 清单，天生看不见没类名的元素',
    category: 'tools',
    summary:
      '14 条 hidden 兜底规则逐条都在、判据全绿，编辑器里 `<img id="ava-img" hidden>` 照样露着——因为它只有 id 没有 class，`grep 类名` 的盘点从最源头就看不见它。实测：52×52 网格里那张 50×16 的空 img 把「＋」顶到 y=25（应为 17）。换成 `scripts/hidden-guard.mjs` 自动发现：A 通道解析 HTML 的 hidden 属性（不论类名），B 通道回溯 JS 的 `.hidden=` 赋值；判定用选择器命中 + CSS 权重，`img{display:block}`(0,0,1) 压不住不补，`.ava-drop img`(0,1,1) 压得住才补。`--check` 进 npm test，改坏复验 EXIT=1。',
    tags: ['javascript', 'css', 'testing', 'debugging'],
    at: '2027-03-31 01:00:00',
  },
];

const q = (s) => "'" + String(s).replace(/'/g, "''") + "'";

let sql = `-- 由 scripts/seed-71-73.mjs 生成，勿手改
-- 第 71~73 篇：每周两篇（周三 / 周六 09:00 北京时间 = 01:00 UTC），重放幂等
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

writeFileSync(new URL('./seed-71-73.sql', import.meta.url), sql);
console.log(`\nSQL ${sql.length} 字节 → scripts/seed-71-73.sql`);
