// 入库第 58~65 篇（2027-02-24 起，每周两篇：周三 / 周六 09:00 北京时间）。
// 全部 published_at 钉在 UTC 01:00:00（= 北京 09:00），重放幂等。
// 同时回补两条内链：57（停手线）/ 13（性能打点方法）。
// 用法：node scripts/seed-58-65.mjs && npx wrangler d1 execute blog-db --remote --file=scripts/seed-58-65.sql
import { readFileSync, writeFileSync } from 'node:fs';
import { renderBody } from '../public/md.js';
import { sanitizeHtml } from '../src/clean.js';
import { bodyCoverFor } from '../src/cover.js';

const dir = new URL('../content/', import.meta.url);

/* at 一律写 UTC。localDay() 显示层再 +8，所以 01:00 UTC 落到北京当天 09:00，
   与排期表上的「周三 / 周六 09:00」是同一个时刻；写成 09:00 UTC 会晚八小时。 */
const posts = [
  {
    file: '58-dns-delegation-blind.md',
    slug: 'dns-delegation-blind',
    title: '1.1.1.1 打得开，不代表站是活的：lame delegation 怎么把整站藏起来',
    category: 'teardown',
    summary:
      '浏览器打得开、curl 也是 200，同一时刻 Google / 阿里 / 腾讯三家解析器全是 SERVFAIL，四家里只有 Cloudflare 一家能拿到 A —— 因为站点就托管在 Cloudflare，它的解析器走的是内部捷径。「我能打开」构不成证据。把链拆成注册局 / 父域权威 / 子域委派 / 子域权威四级逐层查，根因是注册局把 NS 改成了三台只有本机能问通的服务器。附 RDAP 读法、EDE 22 的含意、修法与「NS RRset TTL 一天」的等生效判据。',
    tags: ['dns', 'cloudflare', 'debugging'],
    at: '2027-02-24 01:00:00',
  },
  {
    file: '59-details-default-open.md',
    slug: 'details-default-open',
    title: 'CSS 关不掉 details 标签：手机侧栏默认收起，只能靠三行 JS',
    category: 'tools',
    summary:
      '「桌面展开、手机收起」在 CSS 里做不到：开合是 DOM 状态，`::details-content` 还是实验特性，`display:none` 会把内容一起删掉。模板必须写 `<details open>`（脚本被拦时退回展开，而不是让桌面只剩一条 50px 的灰条），再用 matchMedia 在 ≤1079 摘掉它。390px 实测：收起 60px / 页面 2511px，展开 710px / 3162px。判据读 `[open]` 属性，不读高度。',
    tags: ['css', 'javascript'],
    at: '2027-02-27 01:00:00',
  },
  {
    file: '60-theme-token-fallback.md',
    slug: 'theme-token-fallback',
    title: 'var(--brand) 在六套主题里整条声明作废：CSS 变量的失配比报错更难查',
    category: 'teardown',
    summary:
      '`--brand` 只在两套主题里定义，写成裸 `var(--brand)` 后其余六套的 `background` 整条声明在计算值阶段被判无效——不报错、不警告，`color` 还会静默继承父级颜色。修法是把降级写进变量：`var(--brand, var(--accent))`。另记两个连带坑：深色态的 `--accent` 是「能当字读」的亮色，当填充会亮成荧光板，要 `color-mix` 压暗，且压暗后不能再配 `--on-brand`；白字压在品牌橙上只有 2.58:1。',
    tags: ['css', 'testing'],
    at: '2027-03-03 01:00:00',
  },
  {
    file: '61-placeholder-svg-200.md',
    slug: 'placeholder-svg-200',
    title: '返回 200 的坏图片：一个正则少写一位，头像全变成 459 字节的占位图',
    category: 'log',
    summary:
      '宽变体的正则写成 `\\.w(\\d{3,4})`，而 32px × DPR3 算出的是 `.w96` —— 整条正则不匹配，`imgVariantChain()` 返回 null，服务端按「图片缺失」回了占位 SVG：状态码 200、459 字节、`x-img-missing: 1`。不裂图、不进控制台，几十条图片断言全绿（它们只查 srcset 属性在不在）。附三条一秒分辨真图的判据、两种失败同形的观测缺口，以及 14.2KB 原图这笔没还的账。',
    tags: ['r2', 'regex', 'debugging'],
    at: '2027-03-06 01:00:00',
  },
  {
    file: '62-mobile-card-judgment.md',
    slug: 'mobile-card-judgment',
    title: '「横排」的判据不是图占卡宽多少：手机卡片改版里三次假绿',
    category: 'log',
    summary:
      '三条断言全绿、真机上文字区只剩 148px —— 因为「图占卡宽 25%~42%」约束的是结果不是意图，`flex-basis` 只是起点。正确判据是「图高 ≈ 卡高」，它同时约束了 stretch 生效与卡片高度。另记两个假绿：卡片高度量到的是骨架态、以及 704 那条正文上限在 1080 以下没被覆盖导致 1024 两侧各空 160。代价是 gzip 47696 / 上限 48000，余量 304。',
    tags: ['css', 'debugging'],
    at: '2027-03-10 01:00:00',
  },
  {
    file: '63-d1-batch-atomicity.md',
    slug: 'd1-batch-atomicity',
    title: 'batch 是事务，逐条写不是：一次「部分写入」的排查与七组本地/线上对照',
    category: 'teardown',
    summary:
      '三条记录第 2 条撞 CHECK 失败，`db.batch()` 之后库里 0 条，循环 `run()` 之后 2 条 —— 错误信息一模一样，只有行数不同，所以吞异常的循环会造出「少了 13 条不知道少在哪」。同一份单文件探针跑 `--local` 与 `--remote`：十二项 SQL 行为全部一致；238ms 里 49ms 是隧道、184ms 是 4 次 D1 往返（一次约 52ms，本地只要 1.6ms）。同样写 5 行，一次 batch 239ms、逐条 446ms —— 慢的是往返次数，不是 SQL。',
    tags: ['d1', 'sqlite', 'testing'],
    at: '2027-03-13 01:00:00',
  },
  {
    file: '64-css-budget-history.md',
    slug: 'css-budget-history',
    title: '119 次提交的 CSS：gzip 从 4.4 KB 长到 50 KB，再用一次提交砍回 22.6 KB',
    category: 'site',
    summary:
      '把 119 次提交的产物逐版取出来算 gzip -9：起点 4414 B，峰值 50466 B，当前 22665 B。涨得最猛的四次里有三次是「一次提交做五件事」；跌得最狠的一次不是拆文件，是把注释和分组剥到 `src/` —— 用户下载的字节少 55%，样式一行没变。对照 11-17 那次的「按路由拆」：砍 13.5%、请求数变多、缓存变碎，两天后回滚。',
    tags: ['css', 'testing'],
    at: '2027-03-17 01:00:00',
  },
  {
    file: '65-nojs-degradation.md',
    slug: 'nojs-degradation',
    title: '关掉 JS 之后：12 个页面一个字没少，交互退成了链接',
    category: 'site',
    summary:
      '用 `setJavaScriptEnabled(false)` 各跑一遍：1440 下首页与归档页面高度差 0，文章页差 85px。390 下差 651px，但那是侧栏折叠退回展开态 —— 内容一个字不少，降级方向选对了。文章页 SSR 里目录 52 处、右栏、评论全在，灯箱 0 处。补上的两件：评论按根评论分页（`?cpage=N` 真链接，回复不跨页），搜索走 `GET /?q=` 服务端结果页（`listParams` 里那句 `return null` 才是真正的拦路虎）。',
    tags: ['ssr', 'seo', 'css'],
    at: '2027-03-20 01:00:00',
  },
];

/* 回补内链：两篇里的判断都指向这两篇的既有结论。只改 content，其它字段不动。 */
const backlinks = ['13-worker-render-549-to-96.md'];

const q = (s) => "'" + String(s).replace(/'/g, "''") + "'";

let sql = `-- 由 scripts/seed-58-65.mjs 生成，勿手改
-- 第 58~65 篇：每周两篇（周三 / 周六 09:00 北京时间 = 01:00 UTC），重放幂等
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
  console.log(`${post.slug.padEnd(26)} ${String(md.length).padStart(6)} 字 → html ${String(html.length).padStart(6)}B  封面首图 ${coverBody ? '有' : '无'}  ${post.at}`);
}

for (const f of backlinks) {
  const m = readFileSync(new URL(f, dir), 'utf8');
  const h = sanitizeHtml(renderBody(m));
  const c = bodyCoverFor(m);
  const slug = f.replace(/^\d+-/, '').replace(/\.md$/, '');
  sql += `-- 回补内链：${f}
UPDATE posts SET content = ${q(m)}, html_content = ${q(h)}, cover_body = ${q(c)}, updated_at = datetime('now')
  WHERE slug = ${q(slug)};
`;
  console.log(`回补 ${slug}: ${m.length} 字 → html ${h.length}B`);
}

writeFileSync(new URL('./seed-58-65.sql', import.meta.url), sql);
console.log(`\nSQL ${sql.length} 字节 → scripts/seed-58-65.sql`);
