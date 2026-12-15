// 批量入库第 34-54 篇的 21 篇存量全文草稿（2026-11-23/24 完成，一直未入库）。
// 排期：2027-05-05 起每周三一篇，共 21 周，末篇 2027-09-22；北京 09:00 = UTC 01:00，重放幂等。
// 用法：node scripts/seed-34-54.mjs && npx wrangler d1 execute blog-db --remote --file=scripts/seed-34-54.sql
import { readFileSync, writeFileSync } from 'node:fs';
import { renderBody } from '../public/md.js';
import { sanitizeHtml } from '../src/clean.js';
import { bodyCoverFor } from '../src/cover.js';

const dir = new URL('../content/', import.meta.url);

/* 栏目口径：EDITORIAL 中文栏目 → D1 category 值（log/teardown/tools/site）。
   标签复用 D1 现有词表（cloudflare/testing/security/cache/workers/css…），不造新词。 */
const posts = [
  { file: '34-css-minimal-set-tradeoffs.md', slug: 'css-minimal-set-tradeoffs',
    title: '样式表也做减法：3KB 最小集的取舍与三个明说的没做', category: 'log',
    summary: '一份把 CSS 砍到首屏 8KB、gzip 3KB 的方案摆在面前，照着侦察一轮后发现砍不下来——本站 gzip 实测 37626 字节，差 12 倍。差集法找出的 54 个"死类"全是 SSR 插值类名误判。于是改成写好脚本让体积涨不回去：构建后 gzip 算字节、超预算非零退出，第一次只写基线不失败。',
    tags: ['css', 'testing', 'tooling'], at: '2027-05-05 01:00:00' },
  { file: '35-ci-assertions.md', slug: 'ci-assertions',
    title: '把断言装进 CI：从结构化数据自指到样式回归', category: 'teardown',
    summary: '同一个月被三个问题绊住：结构化数据 isPartOf 指向文章自己、体积基线只有数字没有闸、对比度肉眼看着没问题。把三件事都变成进 npm test 的断言，关键不是写得多，而是断"错误的形状"而非"期望的值"——断错误形状才能让注入真的变红。549ms 拆成冷启动 370 + 排队 96，CPU 两版一毫秒没省。',
    tags: ['ci', 'testing', 'seo'], at: '2027-05-12 01:00:00' },
  { file: '36-contrast-assert.md', slug: 'contrast-assert',
    title: '对比度断言：30 行脚本替你盯住黑白灰', category: 'log',
    summary: '对比度是最容易"看着没问题"的回归。本站 6 套主题×明暗=14 组变量、9 对角色配色、126 个比值，一个不依赖浏览器的脚本读 CSS 变量算 WCAG 比值，跑一次不到 100ms。第一次就抓到 12 组 --muted 落在 4.16~4.49 的踩线带。讲的是为什么"把所有变量塞进一张表"是假断言、14 组怎么按选择器分块解析。',
    tags: ['css', 'testing', 'design'], at: '2027-05-19 01:00:00' },
  { file: '37-fourth-layer-data-plane.md', slug: 'fourth-layer-data-plane',
    title: '评论区防滥用的第四层：发出来也白发', category: 'tools',
    summary: '评论防滥用三层是蜜罐、Turnstile、D1 限额，按"拒一次攻击花多少钱"排序。第四层不在请求入口而在响应出口：垃圾评论的意义是收割邮箱，那就让 email/ip 根本不进响应。一次对象解构零成本——按成本排序的层，最省的那层往往被漏掉。',
    tags: ['security', 'http', 'debugging'], at: '2027-05-26 01:00:00' },
  { file: '38-svg-sandbox-implementation.md', slug: 'svg-sandbox-implementation',
    title: 'SVG 沙箱实现：响应头之下的三个判断', category: 'tools',
    summary: '加固后的响应头只是结果，判断逻辑才是能抄走的东西。三件事：content-type 与扩展名取并集才算拒绝、用户上传的 SVG 与自家占位图走同一条 CSP、被拒类型单独出口带 x-img-type。把"为什么这么判"写清楚，响应头才不是照抄的魔法字符串。',
    tags: ['security', 'r2', 'xss'], at: '2027-06-02 01:00:00' },
  { file: '39-nul-placeholder-collision.md', slug: 'nul-placeholder-collision',
    title: '渲染器的 NUL 占位符：重复显示自己的代码块', category: 'teardown',
    summary: '围栏代码块在块解析阶段被换成 \\u0000CB0\\u0000 占位符，正文里若能写出裸 NUL 加同形状文本，就会把 blocks 数组里的块再插一遍。真实复现：一段代码块+一行占位符 → 出现 2 次。讲危害上限、三个升级条件，以及同名锚点已修的对照。',
    tags: ['security', 'markdown', 'xss'], at: '2027-06-09 01:00:00' },
  { file: '40-independent-worker-ab.md', slug: 'independent-worker-ab',
    title: '一次迁移：把旧提交部署成独立 Worker 做对照', category: 'site',
    summary: '把旧版本部署成独立 Worker、绑同一个 D1 和静态资源、两个 tail 同时抓、请求交替发——一套能搬到任何 A/B 上的方法。git worktree 从父提交起、worker 改名但共用 D1，180→84ms，CPU 两版都是 5~9ms。可信对照的关键不是数字，是两版除了版本本身没有别的差异。',
    tags: ['workers', 'performance', 'deploy'], at: '2027-06-16 01:00:00' },
  { file: '41-rin-vs-selfhosted.md', slug: 'rin-vs-selfhosted',
    title: '同一套 Cloudflare 全家桶，两种极端：Rin 与我自研站的三处分野', category: 'teardown',
    summary: 'Rin 和本站押同一个假设：Pages 托管前端、Workers 跑后端、D1 存数据、R2 放图片。分野在三处——运行时依赖 15+42 vs 0；配置优先级"设置页>环境变量>默认值"可抄，首注册即管理员+admin/admin123 默认凭据不可抄；友链三态 0/1/2 里 403 落 2 不落 0。来源全是公开文件，未部署运行 Rin。',
    tags: ['cloudflare', 'workers', 'd1'], at: '2027-06-23 01:00:00' },
  { file: '42-route-boundaries-from-rin.md', slug: 'route-boundaries-from-rin',
    title: '抄 Rin 的结构，最后只抄成了一条断言', category: 'site',
    summary: '一份"把 Rin 结构抄过来"的建议，照做后结论是能直接搬的只有一条——路由边界断言。Rin 的 route-boundaries.test.ts 2689 字节比实现 2442 字节还大；services/ 装横切能力不是功能；sanitize 在 client 不在 server。新增 RB-01~06 已进 npm test，路由 111→105 行、分发器内 SQL 归零。',
    tags: ['workers', 'testing', 'cloudflare'], at: '2027-06-30 01:00:00' },
  { file: '43-cache-invalidation-two-ways.md', slug: 'cache-invalidation-two-ways',
    title: '缓存清不掉的两种写法：Rin 能 deletePrefix，我只能枚举', category: 'teardown',
    summary: '材料说本站缓存失效"散、靠手写、没有统一入口"，查完发现入口一直是一个 bust()，9 处调用全走它。真问题是 bust 漏了 tag/series/series 三类，且 /?page=2 与 / 是两条键、caches.default 无 list/deletePrefix。对比 Rin 的 deletePrefix 靠 SQL LIKE 或全量 JSON 重传。补枚举后一次发布 8→30 条 delete。',
    tags: ['cache', 'cloudflare', 'testing'], at: '2027-07-07 01:00:00' },
  { file: '44-security-layers-stocktake.md', slug: 'security-layers-stocktake',
    title: '我以为我没有权限层：一次安全对比里被推翻的四条判断', category: 'teardown',
    summary: '四条判断逐条对代码和线上库查，结果两条对、一条半对、一条完全反了。本站有 users 表、is_admin、30 天 JWT，isFirst?1:0 与 Rin 同款；权限以 DB 为准、撤权即时生效；请求体闸门 1MB 流读 73728 字节即断流（7.2%）；Turnstile hostname/action 严格相等、缺字段即拒。',
    tags: ['security', 'cloudflare', 'turnstile'], at: '2027-07-14 01:00:00' },
  { file: '45-rin-permission-model.md', slug: 'rin-permission-model',
    title: '管理员席位先到先得：从 Rin 的权限模型里只摘两样东西', category: 'teardown',
    summary: '材料四步路线逐条对照：第一步早已投产（is_private+hidden 双布尔，线上 37/2/1 分布），第二步命中自己的硬伤，第三步权限收口只对一半——requireAdmin 23 处同一实现，真正散落的是资源级判定 8 处两种写法，第四步不该做。引入 admitPolicy/decideAccess/ownerOrAdmin，AP-01~15 三次注入验过。',
    tags: ['security', 'oauth', 'cloudflare'], at: '2027-07-21 01:00:00' },
  { file: '46-audit-checklist-reconciliation.md', slug: 'audit-checklist-reconciliation',
    title: '清单说我没有 CSP：8 项「需复核」里 3 项判断错了', category: 'teardown',
    summary: '8 项需复核逐条查完分三类：3 项判断错误、3 项半对、2 项早已存在。CSP 早就有且 enforcing；/img/ 只读 R2 零 fetch，SSRF 不适用；本站没有 Device Flow，自签 token 两段无 header 所以无 alg:none 面；限流累加原子但判定不原子；蜜罐返回 400 不是 403。只改断言不改业务代码。',
    tags: ['security', 'cloudflare', 'xss'], at: '2027-07-28 01:00:00' },
  { file: '47-headers-template-reconciliation.md', slug: 'headers-template-reconciliation',
    title: '清单说我完全没有 CSP：六条头逐条打完，只有一条要改', category: 'teardown',
    summary: '六条头逐条对 OWASP，四项本站更严——HSTS 多 preload、script-src 是 nonce 而非 self，照抄基线等于降档。唯一真缺口是 X-XSS-Protection 该设 0 而没设。Server: cloudflare 边缘写入删不掉。20 条断言先红后绿，7 处注入全红，P-009~P-012 第三轮撞号顺延 P-023~P-027。',
    tags: ['security', 'http', 'cloudflare'], at: '2027-08-04 01:00:00' },
  { file: '48-ghost-green-assertions.md', slug: 'ghost-green-assertions',
    title: '六条断言一直是绿的，因为它们从来没执行过', category: 'teardown',
    summary: '同步 t() 吞掉 async 用例的 rejection，六条断言在原版与三处注入下全绿，靠注入才发现。这是本轮最关键的修复：t() 改 async、26 处调用补 await。nonce 与 s-maxage=300 并存是故意的，安全性来自"可缓存页面零反射面"——/tag/<script> 实测 404 零回显。base-uri 从 self 收到 none。',
    tags: ['testing', 'security', 'cache'], at: '2027-08-11 01:00:00' },
  { file: '49-cms-candidates-reconciliation.md', slug: 'cms-candidates-reconciliation',
    title: '四个 CMS 候选对账：说好的三张权限表，源码里只有一个 role 列', category: 'teardown',
    summary: '四候选逐条对源码与 README：Cloudcore 没有 roles/permissions/user_roles 三表，只有 cc_users.role 单列 + PERMISSIONS 常量矩阵；EmDash 插件 API 也叫 definePlugin；flare-stack 是 GPL-3.0；CFBlog 5 级角色核实不到。顺手修了 index.js 两处漏掉的资源级判定——上一轮断言的真缺口。',
    tags: ['security', 'cloudflare', 'workers'], at: '2027-08-18 01:00:00' },
  { file: '50-template-perf-numbers.md', slug: 'template-perf-numbers',
    title: '模板的 15ms 不是你的 96ms：五个候选里只有一条判断能用', category: 'teardown',
    summary: 'Northstar 是个人仓库且带 Tailwind v4，与 3KB CSS 冲突；"DO 更省 subrequest"是错的，DO 调用本身计一次，不占的是 ratelimits binding；TinyMCE 顶掉的是编辑器不是渲染器。材料把 96 当"你的首屏数字"，正好犯了 13 篇批判过的"两个实验互相背书"。唯一能用的是：模板数字不能当自己的基线。',
    tags: ['cloudflare', 'workers', 'performance'], at: '2027-08-25 01:00:00' },
  { file: '51-structural-refactor-blind-assertions.md', slug: 'structural-refactor-blind-assertions',
    title: '目录一重排，四条断言一起失明——假绿的第三代', category: 'teardown',
    summary: '材料首推的 kodadot/backend-starter 是 404，真仓库是 sadiq-bd/backend-starter。依赖漏了 jose、features/ 只有一个示例、cacheHandler 没有任何失效路径（30 天等过期）、hono/tiny 实测 minified 14209 B / gzip 5984 B。本站按"重排会让四条断言一起失明"守住前提，没真拆目录。',
    tags: ['testing', 'workers', 'cloudflare'], at: '2027-09-01 01:00:00' },
  { file: '52-login-rate-limit.md', slug: 'login-rate-limit',
    title: '登录是唯一能打出站请求的入口，而它没有限流', category: 'teardown',
    summary: '五步里四步在本站无对应物，一步命中真缺口。材料那行 fail closed 其实是 fail open（依赖不存在的 ENVIRONMENT）；CF ratelimits 是 per-colo 软限、官方写明可超阈值；/X-Cache/.test(Headers) 恒假；文章 HTML 走 no-store 会废掉全部边缘缓存。给登录重定向和回调各接一道限流，计数卡在 state 校验后、第一次 fetch 前。',
    tags: ['security', 'oauth', 'cloudflare'], at: '2027-09-08 01:00:00' },
  { file: '53-src-restructure-false-red.md', slug: 'src-restructure-false-red',
    title: '目录重排的第二层故障：把测试目录排除掉，等于造出一个盲区', category: 'teardown',
    summary: '材料给的目录结构里七个组件本站不存在、蜜罐返回值写反（说 200 假成功，本站 400）、public/md.js 双端共用搬进 src/ 浏览器端就 404。排除测试目录解决了假红，却造出盲区——新增 AP-19 扫产品文件对非产品目录的 import。假红的终点是加豁免，假绿至少还会让人怀疑。',
    tags: ['testing', 'debugging', 'cache'], at: '2027-09-15 01:00:00' },
  { file: '54-cache-key-host-normalization.md', slug: 'cache-key-host-normalization',
    title: '缓存键里唯一被请求头决定的，是 host', category: 'teardown',
    summary: '材料的白名单只解决参数名无限、没解决值域无限（page=1..100000 每个都是合法键）；本站 bust 是精确删除立刻生效，KV 版本号要 60 秒传播。真问题：缓存键的 origin 来自 Host 头，配了 SITE_ORIGIN 但键不认它，两个域名两套缓存、bust 只清一套；?page=1e21 让列表页变成 200 的骨架屏。',
    tags: ['cache', 'cloudflare', 'sqlite'], at: '2027-09-22 01:00:00' },
];

const q = (s) => "'" + String(s).replace(/'/g, "''") + "'";

let sql = `-- 由 scripts/seed-34-54.mjs 生成，勿手改
-- 21 篇存量全文草稿：2027-05-05 起每周三一篇（UTC 01:00 = 北京 09:00），重放幂等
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
  console.log(`${post.slug.padEnd(34)} ${String(md.length).padStart(6)} 字 → html ${String(html.length).padStart(6)}B  封面首图 ${coverBody ? '有' : '无'}  ${post.at}`);
}

if (posts.length !== 21) throw new Error(`篇数不对：${posts.length}，应为 21`);
writeFileSync(new URL('./seed-34-54.sql', import.meta.url), sql);
console.log(`\nSQL ${sql.length} 字节 → scripts/seed-34-54.sql`);
