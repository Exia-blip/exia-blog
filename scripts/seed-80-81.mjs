// 入库第 80~81 篇（2027-04-24 起，接 78/79 的周六 / 周三 09:00 北京时间节奏）。
// 全部 published_at 钉在 UTC 01:00:00（= 北京 09:00），重放幂等。
// 两篇都是 2026-12-14 凌晨到 01:03 做完的收口：CI 夹具同形靶子 + 部署后体检假红。
// 用法：node scripts/seed-80-81.mjs && npx wrangler d1 execute blog-db --remote --file=scripts/seed-80-81.sql
import { readFileSync, writeFileSync } from 'node:fs';
import { renderBody } from '../public/md.js';
import { sanitizeHtml } from '../src/clean.js';
import { bodyCoverFor } from '../src/cover.js';

const dir = new URL('../content/', import.meta.url);

/* at 一律写 UTC。localDay() 显示层再 +8，所以 01:00 UTC 落到北京当天 09:00，
   与排期表上的「周六 / 周三 09:00」是同一个时刻；写成 09:00 UTC 会晚八小时。 */
const posts = [
  {
    file: '80-ci-fixture-same-shape-target.md',
    slug: 'ci-fixture-same-shape-target',
    title: 'CI 夹具里没有那篇文章：断言注入同形靶子，而不是放宽判据',
    category: 'log',
    summary:
      '线上验了无数遍的 .picks 降级断言，第二天 CI 还是红了，报的是 absent 而不是 block。真相是 CI 夹具只灌 ci-fixture/ci-plain，PICKS 三篇一篇都不在，picksHtml([]) 返回空串，DOM 里没有 .picks 可量。修法不是给断言加 || absent（那是空集恒真），而是元素缺失时往 main.home 注入一个同形 section.picks，验的仍是 :root[data-theme=anzhiyu] main.home .picks{display:none} 这条 CSS 规则——主题真降级时靶子照样显形。与 Pjax 隐藏链接是同一类「断言假设线上有的夹具也有」。这次修复由每小时 automation 自动提交（71adc9f），只提交不部署。',
    tags: ['testing', 'ci', 'puppeteer', 'css'],
    at: '2027-04-24 01:00:00',
  },
  {
    file: '81-post-deploy-check-false-red.md',
    slug: 'post-deploy-check-false-red',
    title: '部署后体检红了，先别重发：两类与代码无关的假红',
    category: 'log',
    summary:
      'npm run deploy 最后一步线上体检红，最危险的动作是立刻回滚重发。两类红与本次改动无关：HEAD/GET 的 ETag/304 不一致（页面 s-maxage=300，部署后五分钟内边缘可能吐旧副本），以及 TypeError: fetch failed（网络抖动，一次请求没发出去）。判据不是红了几条，而是失败项是否全落在缓存时序/网络这一族，等窗口过后再跑是否自己变绿。双检设计先取旧版本基线再验收，基线红该停下；部署后的红要逐条看性质，不能记成「曾经失败过」污染基线，也不能记成「不用管」漏掉真回归。附判断表：哪类等窗口、哪类直接重跑、哪类必须修代码。',
    tags: ['cloudflare', 'deploy', 'cache', 'testing'],
    at: '2027-04-28 01:00:00',
  },
];

const q = (s) => "'" + String(s).replace(/'/g, "''") + "'";

let sql = `-- 由 scripts/seed-80-81.mjs 生成，勿手改
-- 第 80~81 篇：每周两篇（周六 / 周三 09:00 北京时间 = 01:00 UTC），重放幂等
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

writeFileSync(new URL('./seed-80-81.sql', import.meta.url), sql);
console.log(`\nSQL ${sql.length} 字节 → scripts/seed-80-81.sql`);
