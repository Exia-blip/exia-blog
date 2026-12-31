# PITFALLS.md — 现象 → 根因 → 复现 → 断言 → 出处

规则：编号 `P-NNN` 一旦分配**永不复用**。每条固定五个字段、顺序不变；少一个字段，
半年后就看不懂它。断言字段必须写出**脚本名 + 可执行判定**，"检查 sticky"这类话不算断言。

`npm run check:pitfalls` 双向对账：脚本里出现的编号必须有文档条目（否则 fail），
文档里没人引用的编号只**警告**——那就是「已知但未自动化」，对应每篇文章末尾「明说的没做」。
排查时先按现象 grep 本文件，找到就跑断言字段里的命令，别重新从代码翻起。

## 通用纪律：扫源码形态的断言，搜索域里必须没有「孪生文本」

凡是「源码里必须出现／不许出现 X」的断言（不管用 `indexOf`、正则还是别的），写之前先问一句：
**这段文字还在哪里出现过？** 三类位置经常出现与目标同形的文本，判据分不清：

| 污染源 | 长什么样 | 为什么会出现 |
|---|---|---|
| 注释 | 讲解时把错误写法原样抄一遍：`// 别写成 const X = [...new Set([...])]` | 为了让判据被理解，人会把要找的那段抄进注释 —— **文档写得越好，判据越容易被自己毒死** |
| 字符串字面量 | 断言自己的 `indexOf('const X = ')`、报错文案里的示例代码 | 判据的搜索域天然包含判据自身 |
| 文档 | `PITFALLS.md` / `THEME-CONTRACT.md` 里的示例片段 | 同上，且不再受同一文件约束 |

对策两条，缺一不可：**行首锚定**（`^const X\s*=`，排掉缩进散文与引号内字面量）+ **唯一性计数**（`matchAll` 必须恰好 1 条，排掉顶格的块注释伪定义）。再加一条认知修正：**长度锚点只证明「切到了东西」，不证明「切对了」**——切出 345 字符的散文照样过 `>40`。

不做到词法分析：语义等价的改写（`const` → `let`、helper 生成、搬去 `scripts/lib/`）本来就不该被判红，正确行为是**先红、等人手工重指**。实例见 P-073，同族见 P-072。

第二个实例是 `check-pitfalls.mjs`：它用 `/^## (P-\d{3})\b/gm` 认条目，而不是 `P-\d{3}` 全局匹配 —— 因为这份文档正文里天天提到 `P-0xx`，不锚行首就会把「提及」当成「条目」。**上表的三类污染源只有落在断言真正读取的文件里才算污染**，读哪些文件由断言自己决定。

---

## P-001 sticky 在 grid 里失效

- **现象**：目录滚两屏就跟着文章跑出视口，高亮却还在正常变。
- **根因**：`.post-article` 是 grid，目录那格写了 `align-items: start`，高度塌成内容高 336px；sticky 的活动范围以包含块为界，没有滚动余量。
- **复现**：窄屏 + 长文（> 8000 字），滚到 35%。
- **断言**：`npm run check:browser` → `check-toc-sticky.mjs` 输出 `[P-001]`，条件为 computed `position === 'sticky'` 且父格高度 > 视口高度 × 2、滚 1200px 后 `top` 不漂移。
- **出处**：《目录不跟着滚：sticky 在 grid 里失效，根因是 align-items 用了 start》，《EDITORIAL》排期 2026-11-13；`content/12-sticky-toc-grid-align-items.md`

## P-002 图片宽高缺失推高 CLS

- **现象**：首屏图片加载完，下方正文整块往下跳。
- **根因**：`<img>` 没写 `width` / `height`，浏览器按 0 高度排版，图片落地后才撑开；本站图片走 `/img/` 代理，尺寸在 SSR 时从 `cover_body` 带出。
- **复现**：清缓存后冷访问首页或文章页，观察 Cumulative Layout Shift。
- **断言**：`npm run check:dom` → `check-dom.mjs` 输出 `[P-002]`，条件为 `noDim.length === 0`（扫 SSR HTML 全部 `<img>` 的 `width` / `height`）；`check:live` 另有线上口径。
- **出处**：《CLS 从 0.0176 到 0：三个空位把首屏推了 182px》，《EDITORIAL》排期 2026-11-15（未入库）；`README.md` 可搬迁性章节

## P-003 登录格 / 筛选条等 JS 填充

- **现象**：首屏画完一两百毫秒后，栏目条、标签条或导航登录格整块往下推，窄屏实测 182px。
- **根因**：模板里留空 `<div>`，等 `app.js` 拉完 `/api/categories` 再 `innerHTML`；异步内容插进已排版的流里，CLS 必然回升。
- **复现**：4G + 4×CPU 节流，冷访问首页，录制 Layout Shift 归因。
- **断言**：`npm run check:dom` → `check-dom.mjs` 输出 `[P-003]`，条件为 `placeholders.length === 0`（匹配 `class` 含 `skeleton|placeholder|loading|js-fill` 的 `nav/div/section`）。
- **出处**：《CLS 从 0.0176 到 0：三个空位把首屏推了 182px》，《EDITORIAL》排期 2026-11-15（未入库）；`README.md` 栏目条服务端直出段

## P-004 五次串行往返

- **现象**：冷启动 `/cat/tools` 180ms、`/tag/cloudflare` 207ms，CPU 只有 5ms，时间全在等。
- **根因**：站点设置、栏目计数、标签云、列表查询、COUNT 一串 `await` 下来，每次 D1 往返 30~50ms 累加；互不依赖的查询被人为排成队列。
- **复现**：把旧提交部署成独立 Worker，两个 tail 同时抓、请求交替发；对照见文章原始数据。
- **断言**：`npm test` → `test-parallelism.mjs` 输出 `[P-004]`，条件为 `src/index.js` 存在 `Promise.all([siteP, catsP, tagsP])` 且 `listP` 在其之前发车、`src/api.js` 的 COUNT 与列表查询同批发出；构建期静态守，不依赖运行时抖动。
- **出处**：《Worker 渲染从 549ms 到 96ms：我只改了一件事》，《EDITORIAL》排期 2026-11-18；`content/13-worker-render-549-to-96.md`

## P-005 subrequest 计数在派发那一刻

- **现象**：数到 50 就停，提前返回也省不下来，加缓存不减，D1 查询也不占这 50。
- **根因**：免费计划 subrequest 是**请求派发那一刻的累计计数**，函数内没有实时计数 API；`cacheEverything` 不减，D1 走绑定不算 subrequest。往日志里写 0 是编数据。
- **复现**：cron 里 10 个站点串行 2026ms、并发 332ms，第二次跑仍从 50 起算。
- **断言**：`npm test` → `test-observe.mjs` 输出 `[P-005]`，条件为 `log.subrequests === null` 且 `log.cpuMs === null`（不可得就写 null，不编 0）；`src/cron.js` 的 `PER_RUN=40` 余量与逐跳上限 5 由 `test-cron.mjs` 守。
- **出处**：《（系列 4/4）Workers 里 fetch 超时不是网络慢：subrequest 限额踩坑记》，2026-11-08；`content/06-workers-subrequest-limit.md`

## P-006 isPartOf 自指

- **现象**：结构化数据校验报错，系列节点的 `isPartOf` 指向文章自己。
- **根因**：`isPartOf` 要的是「这个系列在哪」，填成了「这篇在哪」；`position` 属于文章节点，不属于系列容器。
- **复现**：`npm run check:ld` 对线上全量文章扫 JSON-LD。
- **断言**：`npm run check:ld` → 输出含 `[P-006]`，条件为 `isPartOf` 解析后的 URL 不等于当前文章 URL、且 `position` 在文章节点而非系列节点；`test-seo-series.mjs` 同口径本地守。
- **出处**：《结构化数据里的自指：一个没人发现的 url 循环》，2026-11-21（首次提交 11-14）；`content/22-ld-self-reference.md`

## P-007 no such table 两套库

- **现象**：本地建表成功、查询也成功，一到线上就 `D1_ERROR: no such table`。
- **根因**：不是 DDL 写错，是在 A 库建表、在 B 库查询——`wrangler d1 execute --local` 改 `.wrangler/state` 的模拟库，`--remote` 才是线上，两个库同名不同物。
- **复现**：本地 `schema:apply:local` 后不跑 `schema:apply` 就发版。
- **断言**：`npm test` → `test-schema.mjs` 输出含 `[P-007]`，条件为在 `node:sqlite` 空库重放全部 migrations 后，逐表逐列与 `schema.sql` 一致、代码 `INSERT` 的列都存在于迁移产物；`npm run check:schema` 在发版闸门复核远端。
- **出处**：《D1 报错 no such table 排查实录》，2026-11-03；`content/01-d1-no-such-table.md`

## P-008 渲染器转义顺序

- **现象**：Markdown 里一个带引号的 `alt`、一个 `data:` 链接，渲染后变成真属性。
- **根因**：先拼 HTML 后转义，或只对正文转义却把属性上下文漏掉；实体化的引号（`&quot;`）在标签内不是引号，反过来裸引号才是属性边界，正则一刀切会误报也会漏报。
- **复现**：`node scripts/probe-md.mjs` 跑 27 条 XSS 探针。
- **断言**：`npm test` → `test-md-snapshot.mjs` 输出 `[P-008]`，条件为 27 条渲染输出逐字符等于 `scripts/fixtures/md-snapshots.json` 且标签内引号状态机判无裸事件属性 / 危险 href / 裸 `<script>`。
- **出处**：《实时预览敢让你敲 `<script>`：自研 Markdown 渲染器的「先转义后拼装」》，《EDITORIAL》排期 2026-11-10；`content/05-blog-markdown-xss.md`

---

## 以下为既有坑续编号（编号分配后不再变动）

## P-009 CRLF 让 SRI 本地绿 CI 红

- **现象**：本地 `build:sri` 与 `npm test` 全绿，CI 4 连红在 integrity。
- **根因**：工作区 `w/crlf`、git 索引 `i/lf`；`build:sri` 按 CRLF 字节算哈希，CI checkout 按 `.gitattributes` 归 LF。
- **复现**：Windows 上把任一 public 资源写回 CRLF，再跑 CI。
- **断言**：`npm test` → `test-sri.mjs`「参与 SRI 的文件都是 LF 行尾」直读磁盘；`build-sri.mjs` 遇 CRLF 直接退出 1。
- **出处**：《CI 连红 4 次：本地绿、线上绿、CI 红，根因是 CRLF》，存稿 `content/29-crlf-sri-ci-red.md`

## P-010 103 preload 与 HTML href 差一个字符串

- **现象**：103 提前下的 CSS 没人用，冷访问白下 121KB。
- **根因**：preload 的 `?v=` 取部署号，HTML href 取内容哈希 `ASSET_HASH`，浏览器当成两个资源。
- **复现**：用 `?cb=` 绕缓存后 CDP 抓 103，比对两条 URL。
- **断言**：`npm run check:live` 逐字符比对 preload 地址与 HTML href；缓存命中时无 103 是正常态。
- **出处**：《103 Early Hints 提前下的 CSS 没人用：preload 和 HTML href 差了一个字符串》，存稿 `content/30-early-hints-preload-mismatch.md`

## P-011 审核态复用 hidden

- **现象**：投稿通过了还是不显示，待审却混进首页。
- **根因**：`hidden` 是作者自控开关，挡不住作者自己；`timeGateSql()` 与 `liveSql()` 混用让待审队列永远为空。
- **复现**：作者把待审稿的 `hidden` 改回 0，或管理员打开待审列表。
- **断言**：`npm test` → `test-admin-extras.mjs` 守 `review_status` 独立列、两个闸门分层与翻转条件；`test-comment-ssr.mjs` 守评论 `status='approved'` 过滤。
- **出处**：《投稿审核为什么不能复用 hidden：作者自控的开关挡不住作者自己》，存稿 `content/32-review-status-cache-bypass.md`

## P-012 SQL LIKE 通配符命中全表

- **现象**：搜 `%` 返回 17 篇（全表），搜 `_` 返回 14 篇。
- **根因**：`LIKE` 的通配符没转义，`%` 匹配一切、`_` 匹配单字符。
- **复现**：线上搜索框输入 `%` 或 `_`。
- **断言**：`npm test` → `test-security.mjs` 验 `\ % _` 三字符转义 + 三路 SQL 都带 `ESCAPE '\'`；`check:live` 有线上口径。
- **出处**：安全修复归档（站务记录，暂无独立文章）

## P-013 主题切换闪首屏

- **现象**：切主题时先白一下；`transitionend` 有时永远不触发，临时 class 摘不掉。
- **根因**：常驻 `body { transition }` 首屏就闪；主题 CSS 按需加载或前后同色时根本没有 transition 事件。
- **复现**：无头 Chrome 默认 `prefers-reduced-motion: reduce`，会短路整套逻辑——验交互前必须 simulate `no-preference`。
- **断言**：`npm test` → `test-ux-l3.mjs` + `npm run verify:editor` 真机断言；400ms `setTimeout` 兜底与 reduced-motion 硬开关都有专条。
- **出处**：《主题切换只闪一下：临时 class + transitionend 兜底，为什么常驻 transition 会闪首屏》，存稿 `content/28-theme-transition-class.md`

## P-014 备份 SQL 被公开下载

- **现象**：`/img/backups/d1.sql` 能当图片取走，正文与用户邮箱外泄。
- **根因**：备份和图片共用 `blog-images` 桶，`/img/` 代理直取 R2 对象且 key 无白名单，路径隐藏不算防护。
- **复现**：直接 GET `/img/backups/_manifest.json`。
- **断言**：`npm test` → `test-image-key-gate.mjs` 穷举 `backups/` 的大小写、编码、反斜杠绕过；`src/index.js` 的 `isPrivateImageKey()` 在 serveImage 入口挡住，线上返回 400。
- **出处**：站务记录（本文件，2026-11-23）

## P-015 对比度肉眼看着没问题

- **现象**：7 套主题 × 明暗里有 12 组 `--muted` 掉到 4.16~4.49:1，灰阶差一档肉眼看不出。
- **根因**：`--muted` 用在 11.5~14.5px 的日期、标签、面包屑，属正文级却按大字口径配了颜色。
- **复现**：`node scripts/check-contrast.mjs --verbose` 逐对看比值。
- **断言**：`npm run check:a11y` → `check-contrast.mjs` 验 14 组组合 × 9 对角色，`--muted` 调浅即 FAIL 退出 1。
- **出处**：《样式表也做减法：3KB 最小集的取舍与三个明说的没做》，草稿 `content/34-css-minimal-set-tradeoffs.md`

## P-016 本地 CI 命中旧 HTML 缓存

- **现象**：本地 `check:browser` 两组红——样式表 0 张、h1 回落到浏览器默认 32px、DOM 断言找不到新加的 aria-label。
- **根因**：Worker 的 LRU 命中改版前响应（日志 `cache:HIT`），Puppeteer / fetch 拿到旧模板，CSS `?v=` 也是旧哈希。
- **复现**：改 `public/index.html` 后立刻复用同一本地 Worker 跑浏览器断言。
- **断言**：`scripts/check-dom.mjs` 与 `scripts/check-css-baseline.mjs` 都在 URL 上挂 `?cb=`；断言失败时先看日志 cache 字段，别先改 CSS。
- **出处**：站务记录（本文件，2026-11-23）

## P-017 canonical 被当成外部资源

- **现象**：DOM 断言「无外部阻塞资源」恒红，报出 `exia.de5.net/`。
- **根因**：正则把任意 `<link href="https://...">` 都当外链请求，而 canonical / alternate 只是元信息，不发起 GET。
- **复现**：在 HTML 里放一条自指 canonical，用宽松正则扫 link。
- **断言**：`npm run check:dom` → 只匹配 `rel` 含 `stylesheet|preload|modulepreload|icon|manifest` 的 link 和 `<script src>`；canonical 不计入。
- **出处**：站务记录（本文件，2026-11-23）

## P-018 只读开关关过头

- **现象**：出事时打开 `READONLY_MODE`，站点整片 503，连文章页都打不开——本来只想挡住写入。
- **根因**：开关写在业务 handler 里而不是入口，或者没排除 `GET/HEAD/OPTIONS`；再或者取值写成 `TRUE `（带空格）就静默不生效。
- **复现**：`READONLY_MODE=1` 后 `curl -s -o /dev/null -w '%{http_code}' /api/site`，应得 404（路由兜底），不该是 503。
- **断言**：`npm test` → `test-readonly.mjs` 输出 `[P-018]`：RO-03 写接口 503 且带 `retry-after` + `no-store`；RO-05 `GET/OPTIONS` 不被拦；RO-01 对 `1/true/on/yes` 与前后空格都认。
- **出处**：站务记录（本文件，2026-11-23）

## P-019 没验证过会失败的断言等于没写

- **现象**：27 条 XSS 探针全绿，但把 `esc()` 改成恒等函数、把协议白名单拆掉，测试依然全绿。
- **根因**：断言只比对「输出等于昨天的输出」，快照本身由被测代码生成——函数坏了，快照跟着坏，两边一起错就永远看不出来。
- **复现**：`node scripts/test-md-guard.mjs`，它自己就是复现：复制 `md.js` 做单点变异再跑同一批探针。
- **断言**：原版 0 违反；`esc` 失效至少红 5 条（实测 7）；`safeUrl` 白名单失效至少红 3 条（实测 3）；`s = esc(s);` 必须早于 `IMG_RE` / `LINK_RE` 替换——这一条是全文唯一的顺序断言。
- **第二例（2026-11-23，同一天）**：`test-headers.mjs` 的 `t()` 写成同步函数，而 `[P-028]` 那六条用例是 `async`——`await harden(...)` 抛的错变成 rejected promise，同步 `try/catch` 抓不到。于是那六条**永远是绿的**，包括它们该红的时候。靠四处注入才发现：注入 1/2/4 全部 0 FAIL，只有第 3 条（同步用例）红了。修法是把 `t()` 改成 `async` 并在调用处 `await`，改完四处注入全部变红。
  **这一例比第一例更值得记**：第一例是「快照跟着被测代码一起坏」，人还能通过读代码起疑；这一例是**断言本身在语法层面就失效了**，读代码看不出问题，dump 出来的输出全是 ok。唯一的发现途径就是注入——而这正是本条标题的意思。

- **出处**：站务记录（本文件，2026-11-23）

## P-020 CSP 与 Turnstile 脱钩

- **现象**：配好 Turnstile 两把 key，验证框一片空白、评论发不出去；控制台只有一行被 CSP 拦掉的 URL。
- **根因**：Turnstile 的组件在 iframe 里、校验走 XHR，`script-src` 放行了不等于能渲染——`frame-src` 少一个源就是白框，`connect-src` 少了就是「勾了也提交不了」。反过来，没配 Turnstile 时多放行这三个源，等于平白给第三方开三个口子。
- **复现**：`csp(nonce, { turnstile: true })` 之后删掉 `frame-src` 里的 `challenges.cloudflare.com`，页面依旧 200，只有浏览器控制台报错。
- **断言**：`npm test` → `test-security.mjs` 输出 `[P-020]`：开启时 `script-src` / `connect-src` / `frame-src` 三处都必须含该源；关闭时整条头里不许出现该字符串；`script-src` 不许出现 `unsafe-inline` / `unsafe-eval`（`style-src` 的内联是已知债务，单独断言）。
- **出处**：《评论区防滥用》`content/11-comment-anti-spam.md`；`src/security.js` 的 `csp()`

## P-021 管理员席位先到先得

- **现象**：部署到新环境后，第一个用 GitHub 登录的人自动变成管理员——不管他是谁。多实例 / 清库重来都会重开这个窗口。
- **根因**：`handleCallback` 里 `const isFirst = count.c === 0; ... isFirst ? 1 : 0`。注册入口对任何 GitHub 账号开放，于是"系统里第一个用户"这个条件等价于"最先到达的人"。Rin 的 `services/user.ts` 是同一处写法（同款硬伤）。
- **复现**：空库 + 配好 OAuth，用一个没见过的 GitHub 账号点登录 → `users` 表多一行且 `is_admin = 1`。
- **修法**：准入判定前移，`decideAccess(env, login, isFirst)` 统一决定"放不放行 + 放行后是不是管理员"；拒绝发生在 `INSERT INTO users` **之前**（名单外账号连行都不留）。`ADMIN_LOGINS` 配了就以它为准，每次登录同步回库，撤权不用等 30 天 token 过期。
- **断言**：`npm test` → `test-auth-policy.mjs` 输出 `[P-021]`：AP-13 抓 `INSERT` 里回退成 `isFirst ?`（注入即红）；AP-14 抓"先建行后拒绝"（注入即红）；AP-15 抓裸写 `author_id !== u.id && !u.is_admin`（api.js 与 index.js 都必须为 0 处）。
- **出处**：站务记录（本文件，2026-11-23）；Rin 对照见 `content/45-rin-permission-model.md`

## P-022 限流的判定不是原子的（已知边界，未修）

- **现象**：日上限写的是 10 条，但理论上并发能打成 10N。单条压测永远测不出来。
- **根因**：`guard()` 先 `SELECT` 读两把钥匙 → `judge()` 判定 → 评论插入 → `record()` 才累加。**累加是原子的**（`INSERT … ON CONFLICT(k) DO UPDATE SET hits = comment_guard.hits + 1`），**判定不是**——检查与累加之间有一个窗口，N 个并发请求可以同时读到 `hits=0` 并全部通过。
- **复现**：`hits=9`（上限 10）时同时发 20 条，会全部通过判定，最终 `hits=29`。当前线上过不去：Turnstile 未配置时也还需要越过蜜罐与 IP/设备双钥匙，且真实场景是博客评论。
- **为什么没修**：改成「先单语句原子占位、再写评论」会让被 400 拒掉的请求也计额度（真人填错邮箱被拒就少一次机会），而现有语义是「落库成功才计数」。两种语义都要原子，就得加事务或补偿删除——复杂度换一个需要并发 10 以上才成立的窗口，不划算。要真正收紧，正路是在边缘层做（WAF 速率限制），而不是在应用层加锁。
- **断言**：`npm test` → `test-antispam.mjs` 输出 `[P-022]`：`guard()` 体内不许出现 `INSERT`/`UPDATE`；`record()` 的 upsert 必须还是 `comment_guard.hits + 1`。**这条断言守的是「现状就是 check-then-act」这个事实**，不是「这样是对的」——哪天改成单语句原子占位，它会红，届时同步改本条措辞。
- **出处**：站务记录（本文件，2026-11-23）

## P-023 安全头「配了」不等于「守住了」

- **现象**：六条安全头从 2026-10 就在 `securityHeaders()` 里，但除了 CSP 与 nosniff，其余四条（HSTS / XFO / Referrer / Permissions）**一条断言都没有**。删掉任意一条，`npm test` 全绿，线上也看不出变化。
- **根因**：把「写进代码」当成「已经安全」。安全头是纯字符串，不会自己报错；它的失效方式是静默的——某次「顺手简化」删掉 `x-frame-options`，页面照常渲染，只有审计时才发现。
- **复现**：`scripts/test-headers.mjs` 的 7 处注入，任一处都能让断言变红（删 XFO → 红 2 条；Referrer 改 `unsafe-url` → 红 1 条；`base-uri` 改 `*` → 红 2 条；`object-src` 改 `'self'` → 红 1 条）。
- **断言**：`npm test` → `test-headers.mjs` 输出 `[P-023]`：HSTS `max-age >= 31536000` 且含 `includeSubDomains`；`nosniff` 在 HTML 与数据路径都必须在；XFO 必须 `DENY`；Referrer 不许 `unsafe-url`；Permissions-Policy 至少禁 `camera`/`microphone`/`geolocation`；COOP 必须 `same-origin`。`check-live` 另有 4 条守「线上真的发出来了」（代码设了但边缘吃掉，只有线上能测）。
- **出处**：站务记录（本文件，2026-11-23）

## P-024 X-XSS-Protection 写反了方向

- **现象**：老教程清一色写 `X-XSS-Protection: 1; mode=block`，照着抄等于把旧引擎的 XSS Auditor 打开。
- **根因**：那个 Auditor 会在某些反射场景下被诱导去删页面里合法片段，反而制造可利用面（OWASP 已改为建议 `0`）。现代浏览器已移除该功能，`1; mode=block` 只剩下对旧引擎的负收益。
- **复现**：`securityHeaders()` 里把它改回 `1; mode=block`，`test-headers.mjs` 立刻红两条（值断言 + 源码断言）。
- **修法**：显式 `h.set('x-xss-protection', '0')`。注意这是全站唯一一条「该有值、而值为 0」的头，写成「删掉不设」不安全——旧引擎会走它自己的默认行为。
- **断言**：`test-headers.mjs` 的 `[P-024]` 两条：返回值必须是 `'0'` 或缺省（不许 `1; mode=block`），且 `src/security.js` 里必须有 `x-xss-protection` → `'0'` 这一行。`check-live` 再守一条线上的值。
- **出处**：站务记录（本文件，2026-11-23）

## P-025 CSP 的松紧在两个方向都能错

- **现象**：CSP 出问题从来不是「有或没有」，而是两个方向相反的错误：漏一条指令（`base-uri`、`form-action`、`object-src`），或者多放一个源（Turnstile 没配却放行它、某处写成 `*`）。
- **根因**：CSP 是字符串，少一条和多一条都不报错。`default-src 'self'` 看上去已经收得很紧，但 `base-uri` 不归 `default-src` 管——注入一个 `<base href>` 就能把所有相对链接改向别处，而默认策略完全不管。
- **复现**：把 `object-src 'none'` 改成 `'self'`、把 `base-uri 'self'` 改成 `*`、给 `script-src` 加 `'unsafe-inline'`、删掉 `frame-ancestors 'none'`——四处注入各自变红。
- **断言**：`test-headers.mjs` 的 `[P-025]` 八条：`script-src` 必须带本次 nonce 且无 `unsafe-*`；`object-src` 必须 `'none'`；`base-uri` 必须存在且不是 `*`；`frame-ancestors` 必须 `'none'`；`form-action` 必须 `'self'`；任何指令不许出现裸 `*`；**未配 Turnstile 时一个字节都不许出现 `challenges.cloudflare.com`**；无 nonce 的路径不发 CSP 但其余头仍在。
- **出处**：站务记录（本文件，2026-11-23）；放行侧的一半见 P-020

## P-026 Cookie 属性没有断言 = 默认值随时会被「优化」掉

- **现象**：`setCookie()` 从第一天就带 `HttpOnly; SameSite=Lax; Secure`，但**没有任何脚本守着这三个词**。删掉 `HttpOnly`，登录照常、评论照常，线上零症状。
- **根因**：默认值是代码里的一串字符串字面量，不是平台保证。它离「被顺手简化」只差一次 refactor。
- **复现**：把 `'Path=/', 'HttpOnly', 'SameSite=Lax'` 改成 `'Path=/', 'SameSite=Lax'`，`test-headers.mjs` 立刻红一条，而 `npm run check:live` 完全无感（它不带 cookie 请求）。
- **断言**：`test-headers.mjs` 的 `[P-026]` 两条：`setCookie()` 必须含 `HttpOnly` / `Secure` / `SameSite=Lax|Strict` / `Path=/`；`clearCookie()` 额外必须有 `Max-Age=0`（退出用的那条更容易被忘）。
- **出处**：站务记录（本文件，2026-11-23）

## P-027 CORS 通配开一次就会扩散

- **现象**：`access-control-allow-origin: '*'` 一旦出现在某个接口上，下一个接口「照着写」的概率极高；配上 `allow-credentials` 更是直接被浏览器拒绝的无效组合。
- **根因**：通配本身不区分场景。PWA manifest 是公开静态数据、不带凭据，通配完全合理；带会话的接口通配就是把响应交给任意源读取。
- **复现**：在 `src/index.js` 再写一处 `access-control-allow-origin`，`test-headers.mjs` 立刻红（条数必须恰好 1，且那处必须在 manifest 附近）。
- **断言**：`test-headers.mjs` 的 `[P-027]`：源码里 ACAO 出现次数必须等于 1；全文不许出现 `allow-credentials`；唯一那处前后 400 字符内必须有 `manifest`。
- **出处**：站务记录（本文件，2026-11-23）

## P-028 nonce 与共享缓存并存，靠的是「可缓存页面零反射面」

- **现象**：首页与文章页 `s-maxage=300`、404 页 `s-maxage=60`，而它们都带 nonce。也就是说同一个 nonce 在窗口期内被所有访客共用。按「nonce 过的 HTML 绝不能进共享缓存」这条通行规则，本站是**违反**的。
- **根因**：这是有意识的取舍。全站 `no-store` 会让首屏回到每次回源，而本站的立身之本之一就是「首屏不回源」。既然要缓存，nonce 就必然被共享。
- **真正的安全性来自另一条**：**可缓存页面零反射面**。凡是回显用户输入的地方必须 `no-store` —— 搜索词与分页走 `harden()` 的 `search` 分支、后台走 `isAdminPath` 分支，都是双层（`cache-control` + `cdn-cache-control`）。当路径参数也参与回显时（`/tag/` `/p/` `/cat/`），线上实测是不存在的标签返回 404 且**不回显注入串**：`/tag/%3Cscript%3Ealert(1)%3C%2Fscript%3E` 的响应体里没有 `alert(1)`。
- **复现**：把 `harden()` 里 `else if (search)` 分支的两行 `no-store` 换回 `s-maxage=300` → `[P-028]` 第一条红；把 `applyNonce(...)` 的第二个参数换成 `makeNonce()`（另一个随机值）→ 第二条红，这正是「头里 `'nonce-A'`、HTML 里 `nonce="B"`」的典型错法，会导致页面所有脚本被 CSP 挡掉且只在浏览器控制台报错。
- **断言**：`npm test` → `test-headers.mjs` 的 `[P-028]` 六条：带 query（`?q=` `?page=` `?utm_source=` 三种）必须双层 `no-store`；后台 `/admin` `/editor` 必须 `private, no-store` + `cdn-cache-control`；CSP 里的 nonce 与 HTML 里每个 `nonce=` 属性逐字节相同且至少一个；nonce 是 32 位 hex 且两次响应不同；`cacheable` 源码里必须还有 `!url.search`；**可缓存的 HTML 仍然带 nonce**（反方向守，改动需同步本条与文章措辞）。
- **出处**：站务记录（本文件，2026-11-23）；`content/48-*.md`

## P-029 异步用例配同步 catch，断言永远绿

- **现象**：`test-headers.mjs` 的六条 `[P-028]` 用例全部 `async`（要 `await harden()`），而注册它们的 `t(name, fn)` 是同步函数：`try { fn(); } catch {}`。`fn()` 返回一个 rejected promise，异常根本进不了 `catch`。**六条断言从未真正执行过判断**，输出全是 `ok`。
- **根因**：`try/catch` 只捕同步异常。写成 `await fn()` 才有意义，`t` 也必须是 `async`，调用处必须 `await t(...)`。
- **复现**：四处注入 —— ①搜索页换回 `s-maxage=300`、②`applyNonce` 传另一个 nonce、④后台去掉 `private`，**全部 0 FAIL**（绿）；只有 ③（同步用例，删 `!url.search`）红了。修 `t()` 之后同样四处注入全部变红。
- **断言**：`test-headers.mjs` 的 `[P-029]` 读自身源码，要求 `t()` 是 `async` 且 `await t(...)` 出现 ≥ 20 次。把 `t` 改回同步后，脚本**直接崩**（未处理的 promise rejection 在 Node 15+ 是抛错退出），而不是变成静默绿——这仍然比一条红字更明显，但要清楚它守的是「不要退回旧写法」，守不住「新写的用例忘了 await」。后者仍然只能靠注入：**新写一条断言，先把它该抓的东西改坏一次，看着它红，再改回来**。
- **出处**：站务记录（本文件，2026-11-23）；同族见 P-019

## P-030 断言只认一种字面句式，反向写法照样漏网

- **现象**：`test-auth-policy.mjs` 的 `AP-15` 自称「裸判定已清零」，正则写的是 `author_id\s*!==\s*[a-z]+\.id\s*&&\s*![a-z]+\.is_admin` —— 只覆盖「先判作者不等、再判非管理员、用 `&&`」这一种写法。而 `src/index.js` 的 SSR 文章详情页写的是 `user.id === post.author_id || user.is_admin`（**等号、顺序相反、`||`**），两处闸门（预排与审核）连注释都写着「作者与站长例外」，断言却全绿。
- **根因**：把断言写成「匹配某个历史字符串」，而不是「定义一类语义」。历史字符串只有一个方向，代码有四个方向（`==`/`!=` × 左右两侧谁在左）。上一轮把 API 层的五处收口到 `ownerOrAdmin()` 之后，**只扫了 API 层**，SSR 路径整段没进视野——修一处不等于全站修完。
- **复现**：把 `src/index.js` 的 `if (!post.is_live && !ownerOrAdmin(user, post))` 改回 `if (!post.is_live && !(user && (user.id === post.author_id || user.is_admin)))`，旧正则 0 FAIL；新断言报 `index.js:1148` 并红。同一注入在 `api.js` 里则旧正则能抓到——差别只在写法方向。
- **断言**：`test-auth-policy.mjs` 的 `AP-15` 改为**白名单扫描**：遍历 `src/*.js` 全部文件，逐行找同时含 `.author_id`、(`.id` 或 `is_admin`)、(`===` 或 `!==`) 的行，**只有 `auth.js` 允许**（`ownerOrAdmin` 的实现点）。SQL 里的 `u.id = p.author_id` 是单等号，天然不命中，不需要额外排除表名。`AP-16` 守第二类散落：除 `auth.js` 外任何文件出现 `is_admin ? 'approved'` 即红。`AP-17` 守 `ownerOrAdmin` 的 null-safe（SSR 闸门已把 `user &&` 交给它）。
- **教训**：断言的粒度应当是「这个概念只许出现在这一个文件」，而不是「这个写法不许出现」。前者的失败信息自带行号与修法，后者只能证明你猜中了历史。
- **出处**：站务记录（本文件，2026-11-23）；`content/49-*.md`；同族见 P-019（顺序哨兵）、P-029（异步假绿）

## P-031 清缓存漏传维度，页面照样 200，只是停在上一版

- **现象**：`/api/review/:id` 放行一篇投稿时调的是 `bust(url, [p.slug], [], db)`，`/api/posts/:id/restore` 回滚版本时也是。第二个参数是 slug（文章本身），第三个参数是栏目（`/cat/<栏目>`）——**传的是空数组**。于是文章本体立刻更新，栏目列表页继续压着 300 秒的旧 HTML：投稿放行后作者点进栏目页看不见自己的文章，回滚改了栏目则新旧两个栏目页都错。
- **根因**：`bust()` 的签名是「受影响的 slug 集合 + 受影响的栏目集合 + db」，**漏传不报错**。它只决定「清哪几个 URL」，不决定「响应对不对」——所以 200、内容旧、5 分钟后自愈，人工验收永远抓不到。`CB-06` 守的是「四条写路径都挂了 bust」，守不住「参数传全了」；这两件事相差一个维度。
- **复现**：把 `api.js` 里审核那条改回 `bust(url, [p.slug], [], db)`，`node scripts/test-cache-bust.mjs` 的 `CB-10` 立刻红并报出行号；新写法通过。
- **断言**：`test-cache-bust.mjs` 的 `CB-10`：全文禁止 `bust(url, [<非空>], [])` 这个形状。凡是带具体文章 slug 的写入，必然影响它所属的栏目，第三参数不许为空。
- **教训**：清缓存的参数是「受影响的维度集合」，每加一个参与列表筛选的字段就多一个维度（栏目、标签、系列、可见性）。这类错误不会让任何一条响应变红，只会让内容慢 5 分钟上线——**所以它必须被静态形状断言守住，而不是被功能测试**。
- **出处**：站务记录（本文件，2026-11-23）；`content/50-*.md`

---

## P-032 目录一重排，四条断言一起失明，而且全绿

- **现象**：按 `features/<name>/` 垂直切片重排 `src/` 之后，`AP-15`（全站只许 `auth.js` 做「作者 or 管理员」判定）、`AP-16`（审核态只能由 `reviewStatusFor()` 生成）、`RB-03`（owner 模块文件存在）、`test-schema` 的「代码 INSERT 的列都在 migrations 里」**同时变成真空成立**。四条全是 `readdirSync(srcDir).filter(f => f.endsWith('.js'))`——只读一层，子目录里的文件根本不在集合里。
- **根因**：这四条断言证的是「扫到的文件里没有违规」，不是「该扫的都扫到了」。前者在扫描范围缩小时会自动变绿——**断言的有效性依赖一个从未被断言过的隐含契约：`src/` 是扁平的**。前两代假绿是「用例没执行」（P-029）和「只认一个方向」（P-030），这一代是「扫不到新位置」。
- **复现**：`mkdir -p src/_probe` 放一个 `evil.js`，内容 `return user && (user.id === post.author_id || user.is_admin);`，`node scripts/test-auth-policy.mjs` → **17/17 全绿**；同样在 `_probe/` 放一句 `INSERT INTO posts (slug, no_such_column_zz)`，`node scripts/test-schema.mjs` → 11/11 全绿。旧写法对子目录完全无感。
- **断言**：新增 `scripts/lib/src-walk.mjs`（`srcFiles` / `srcEntries` / `nativeSrcFiles`），四处扫描全部改用它；`test-auth-policy.mjs` 新增 `AP-18`：`srcFiles()` 必须与原生 `readdirSync(…, {recursive:true})` 逐条相等，且**每个子目录至少有一个 `.js` 进了扫描结果**——第二条在扁平结构下空转，拆分当天就红。
- **教训**：目录结构是断言的**输入**，所以它也必须被断言。任何「遍历某目录做检查」的断言，都要同时声明「遍历范围怎么算才对」；否则重构目录不是让测试变红，而是让测试变哑。改完实测：探针在位时 `AP-15` 报 `_probe/evil.js:2`、`test-schema` 报 `posts.no_such_column_zz`；删掉探针 → 18/18、11/11。
- **出处**：站务记录（本文件，2026-11-23）；`content/51-*.md`

---

## P-033 唯一能触发对外请求的两个端点，此前一条限流都没有

- **现象**：`/auth/github` 与 `/auth/callback` 全裸。前者把浏览器 302 到 GitHub 授权页，后者往下是 1~3 次到 `github.com` / `api.github.com` 的 `fetch`（token 交换、`/user`、条件性 `/user/emails`）。全站别的入口都有闸门——评论有三层（蜜罐 / D1 限额 / Turnstile）、写接口有 `readJsonLimited` 与只读开关——只有登录没有。
- **根因**：登录被当成「低频操作，不用管」。但限流要防的不是频率，是**成本落点**：刷这两个端点不花本站一分钱 CPU 之外的东西，花的是 GitHub 的额度。刷到 GitHub 对本站 `client_id` 触发滥用限流，真实用户就登不进来了——一次针对第三方的转嫁式拒绝服务。同时 `handleCallback` 的每次调用都是一次外部可触发的出站请求，`state` 只挡「没先走 `/auth/github`」的人，挡不住愿意先走一遍的脚本。
- **复现**：`curl -i https://<站>/auth/github` 连发 100 次，旧版全部 302 到 GitHub，一次 429 都没有。旧版 `auth.js` 里搜不到任何 `429` / `limit` / `throttle`。
- **断言**：`scripts/test-login-guard.mjs` 十条（LG-01~10）。判据刻意不做「源码里出现 429」这种字面匹配（P-030 同族），能测行为就测行为：假 D1 + 假 `Request` 直接跑 `guardLogin`，验 key 前缀、日上限、跨天重置、封禁、upsert 形状；只有「两个入口都接了吗」「计数在 fetch 之前吗」这种跨函数性质才退回源码切片。
- **教训**：限流的 key 只能取 `cf-connecting-ip`。本站 `src/stats.js` 原来有一条 `|| x-forwarded-for` 回退——那个头请求方随便写，拿它当 key 等于每个请求一个新桶，限流形同不存在。现在全站统一走 `utils.js` 的 `clientIp()`，`LG-04` 只认「读这个头」的三种写法，裸词不误伤注释。另一条：**评论的额度在落库成功后记，登录的额度必须在发起尝试时记**——登录尝试本身就有出站成本，失败不计数等于用无效 code 无限刷。
- **出处**：站务记录（本文件，2026-11-23）；`content/52-*.md`；同族见 P-021（准入策略）、P-022（Turnstile）

---

## P-034 扫描改递归之后，下一个故障是「假红」

- **现象**：按 `src/features/` 垂直切片重排时，测试目录通常跟着进 `src/`（`src/__tests__/auth.spec.js`）。此时 `AP-15`（权限判定只许在 `auth.js`）会把测试文件里那句 `user.id === post.author_id || user.is_admin` 判成一处在线的越权——**报错，但线上什么问题都没有**。
- **根因**：`P-032` 修的是「扫不到」（假绿），修法是把扫描范围扩到全递归；而扫描的判据仍然是「文件里有没有这串字符」，没有区分「这是产品代码」还是「这是用来描述产品代码的测试」。递归一旦生效，测试文件必然进视野，而测试里写 `user.id === post.author_id` 恰恰是**使命**，不是缺陷。
- **复现**：`mkdir -p src/__tests__ && echo "export const f = (u,p) => u.id === p.author_id || u.is_admin;" > src/__tests__/a.spec.js && node scripts/test-auth-policy.mjs` → `17/18 passed`，报 `__tests__/a.spec.js:1`。同一时刻 `src/_probe/evil.js` 报的是真越权。两者在断言的输出里长得完全一样。
- **断言**：`scripts/lib/src-walk.mjs` 新增 `NON_PRODUCT_DIRS`（`__tests__` / `__mocks__` / `__fixtures__` / `test` / `tests`）与 `isNonProduct()`，`srcFiles` / `nativeSrcFiles` 默认排除；`AP-18` 的子目录覆盖检查跳过非产品目录，否则误报会从这条倒灌回来。另配 `AP-19`：`nonProductLeaks()` 扫产品文件的 `from` / `import()` / `require()`，一旦指向非产品目录就报错——排除制造了盲区，这条守盲区。
- **教训**：断言的两端都会坏。**假绿**让人以为有保护，**假红**让人去关保护。所以「排除测试目录」不能只改过滤条件，必须同时回答「如果有人把产品代码放进被排除的目录，谁来发现」——答案是 `AP-19`，它不看目录名，看 import 边。另：`nativeSrcFiles` 的排除逻辑故意重写一遍而不复用 `isNonProduct`，两套实现共用同一个判据函数时判据写错了两边一起错，互校就失去意义。
- **出处**：站务记录（本文件，2026-11-23）；`content/53-*.md`；同族见 P-032（扫描范围）、P-030（只认一种句式）、P-029（异步假绿）

---

## P-035 分页参数只夹下界，溢出后列表静默变成骨架屏

- **现象**：`/tag/<标签>?page=999999999999999999999` 与 `/api/posts?page=999999999999999999999` 都返回 **200**，页面是一张永远「加载中」的骨架屏。没有 500、没有错误文案，日志里只有一行 `console.error('list ssr failed', e)`。
- **根因**：`parseInt('999999999999999999999')` 得到 `1e21`，`offset = (page-1) * size` 变成 `1e22`，超出 int64。SQLite 直接报 `datatype mismatch`（`node:sqlite` 实测复现）。D1 同样报错，而 SSR 的 `listQuery` 把异常兜成 `data: null`，`applyList` 见到 null 就填 `SKELETON` —— 一个「服务正常但内容空了」的形态。
- **复现**：`node --input-type=module -e "import {DatabaseSync} from 'node:sqlite'; const db=new DatabaseSync(':memory:'); db.exec('create table t(a)'); db.prepare('select * from t limit 10 offset ?').all(1e22)"` → `datatype mismatch`。
- **断言**：`scripts/test-query-params.mjs` QP-01~05。QP-01 直接调 `pageParams` 验 offset 是安全整数；QP-04 验 `(MAX_PAGE-1)*50` 本身不越界（防有人把常量调到 `Number.MAX_SAFE_INTEGER`）；QP-05 是元断言 —— `src/` 里除 `utils.js` 外不许再出现「从 searchParams 取 page 再转数字」的形状。
- **教训**：这段解析原先在 `utils.pageParams` 与 `index.listParams` **各写一遍**，两处都只夹下界。修一处漏一处是这一路反复出现的形态（P-030 认一种句式、P-032 扫一层目录、P-034 排除一类目录）：**同一个判据只要存在两个实现，就一定会分叉**。另一条：`n || 默认值` 把 `0` 和 `-5` 分成两种结果（一个回落默认、一个被 `Math.max` 夹到下界），改用 `Number.isFinite` 判断「是不是给了个数」，两种非法输入才走同一条路。
- **出处**：站务记录（本文件，2026-11-23）；`content/54-*.md`；同族见 P-031（清缓存漏传维度）、P-034（排除制造盲区）

---

## P-036 编辑器一页开两篇：异步回调读全局，写进了别人那篇

- **现象**：编辑器支持多文档页签后，在第二篇里敲字、立刻切回第一篇，那条 3 秒自动保存到点时会把**第二篇的正文**存进**第一篇**的 id；反过来，切回第二篇时正文框里出现第一篇的内容。表现是全或无：不复现就一切正常，复现就是「文章被覆盖」这种不可逆的错。
- **根因**：这套编辑器原先所有状态都是模块级单例（`postId` / `dirty` / `rev` / `saving` / `saveTimer` / `draftKey`，加上唯一一个 Monaco model），切文章靠 `location.href = '/editor?id='` 整页重载来「重置」。改成同页页签之后，页面上只换了 DOM，`setTimeout(() => saveNow(), 3000)`、`await api(...)` 之后的回写、`fetchSummary` 的响应、`uploadFile` 的插入，读到的都是**此刻**的全局值——也就是当前显示的那一篇，而不是发起请求的那一篇。
- **复现**：`node scripts/verify-editor.mjs` 的多文档段（假 API 把写请求延迟 180ms、记录每次 payload）。在第二篇里 `setValue('TIMER_LEAK_PROBE')`，120ms 内点第一个页签，等 4 秒：修复前 `writeLog` 里会出现一条 `PUT /api/posts/1` 且 `body.content` 含 `TIMER_LEAK_PROBE`；修复后这条只可能落在第二篇自己的 id 上，且总数恰好一次。
- **断言**：`scripts/test-editor-multidoc.mjs` MM-01~09（静态：切文档不许整页跳转、payload 不许读 DOM、定时器必须挂 doc、异步入口必须捕获快照、草稿键必须按篇分、`capture()` 必须覆盖全部字段）；`scripts/verify-editor.mjs` 多文档 12 条（真机：切回各篇内容正确、切走只保存一次、内容不串篇、关闭不弹 confirm）。
- **教训**：**异步回调里读全局，读到的永远是「别人」**。修法不是加锁，也不是切页签前强制保存了事（在途请求仍然会回来），而是把状态挂到文档对象上、让每个异步入口先 `const d = S`，回写前比一次 `S === d`：UI 只认当前文档，数据只落发起它的那篇。附带一条：`capture()` 少抄一个字段，症状和串篇一模一样（切回来值是上一篇的），所以这条用元断言锁住字段清单，而不是靠人眼。
- **出处**：站务记录（本文件，2026-11-23）；`public/editor.html`；同族见 P-030（两处解析）、P-034（排除目录制造盲区）、P-035（同一个判据两个实现必分叉）

---

## P-037 请求体闸门只挡得住诚实的那一半

- **现象**：`/api/*` 的写接口有一个「请求体上限」：顶层一行 `bodyTooLarge(request, bodyCapFor(path))`，超了回 413。看着是全站闸门。实际上分支里仍然写着 `const body = await request.json()` —— `content-length` 老实报 1MB 的包被顶层挡住，报 `3` 却推 1MB 的包（或分块上传干脆不给这个头）一路走到分支，整个包被读进 128MB 的 isolate 再 `JSON.parse`。闸门在，但只覆盖了一半入口，而这一半恰好是攻击者会走的那一半。同一个坑还有第二种长相：`request.formData()`（头像、图片上传），它内部同样整包读内存。
- **根因**：闸门的判据（`content-length`）和它要保护的动作（把 body 读进内存）不在同一个地方。`content-length` 是**声明**，读流才是**事实**；用声明去守事实，声明由对方给，就等于没有守。当时只在「匿名可灌数据」的发评论接口做了按流计数（`readJsonLimited`），其余 12 个 JSON 分支（文章增改、摘要、审核、评论处置、批量删、封 IP、友链增改、站点设置、直传签名）与 2 个表单分支因为「要登录」被默认放过——但登录只限制造假者，不限制一个被盗的 cookie 烧额度。
- **复现**：`node scripts/test-body-limit.mjs` 的 BL-15：伪造成 `content-length: 3`、实际推 1MB 分块体打 `POST /api/comments`，`env` 里不放 DB。修复前请求会一路读满并撞到 `env.DB` 抛错；修复后拿到 413，且 `sent` 远小于 1MB（在超限处就断流）。BL-16 是同一条对 multipart 的版本（2MB 分块、上限 64KB）。BL-14 / BL-17 是元断言：剥掉注释后扫描 `src/*.js`，任何 `request.json()` / `request.formData()` 都算红。
- **断言**：`scripts/test-body-limit.mjs` BL-14（元断言：不许裸 `request.json()`）、BL-15（端到端：谎报长度的 JSON 在分支层被 413）、BL-16（multipart 同款）、BL-17（元断言：不许裸 `request.formData()`）。都做过注入验证：评论分支改回 `request.json()` → BL-14+BL-15 双红；上传分支改回 `request.formData()` → BL-17 红；蜜罐状态码从 400 改成 200 → `test-antispam` 两条新断言红。
- **教训**：**一个「上限」如果写在解析之前，就必须同时写在每一个解析点**。修法不是把顶层的判断写得更严（`content-length` 可以撒谎，也完全可以不给），而是让所有分支只剩一条读体路径：`readBody(request, path)` 内部按流数、和顶层共用同一张路径上限表，连「回什么」都替调用方定好（`if (rb.res) return rb.res;`）。表单那条同理走 `readForm()`，计数逻辑与 JSON 共用 `readBytesLimited`（一份逻辑，两种解析）。这样新加一个写接口时，漏掉闸门的写法在语法上就不顺手了。同族：P-030（同一个判据两个实现）、P-035（只夹下界）。附带一条：蜜罐的断言不能只写「拦住了」，要同时断言「没有 INSERT、没有动限流计数表」——否则拦住的可能只是响应，垃圾照样落库。
- **出处**：站务记录（本文件，2026-11-24）；`src/utils.js` 的 `readBytesLimited` / `readFormLimited`、`src/api.js` 的 `readBody()` / `readForm()`；`scripts/test-body-limit.mjs`、`scripts/test-antispam.mjs`、`scripts/test-sticky-css.mjs`

## P-038 封面「永远有值」这条，只有一条路径在守

- **现象**：`coverOf()` 注释写着「最终生效的封面地址，永远非空」，三层回落（手填 → 正文首图 → 预设图）也是这么写的。但只要有人把 `usableCover()` 的 SVG 过滤放宽一行、或在某个入口直接用 `post.cover` 而不走 `coverOf()`，列表就会冒出一格空图：`<img src="">` 在页面上是空白方块，og 里是 `content=""`，两者都不会报错，`check-live` 当时也不看封面。<br>同一族还有另一次真实踩坑：预设图 `auto-N.jpg` 的 N 由 `id % 6` 决定，改 `AUTO_COVER_COUNT` 却忘了补图，`auto-7.jpg` 直接 404，而列表仍是 200。
- **根因**：这段逻辑的出口有四个（列表缩略图、og:image、RSS enclosure、编辑器预览），回落顺序又在注释里而不是在断言里。没有一条断言跑 `coverOf()` 本身，所以「永远非空」只是一句注释。
- **复现**：`node scripts/test-cards.mjs`，用 `undefined` / `null` / `{}` / `{id:0,slug:'',title:''}` 四种空输入打 `coverOf()`；再对 `id 1..AUTO_COVER_COUNT` 逐张取图，要求命中 N 张不同文件、路径落在 `/thumbs/auto-[1-N].jpg` 内。把 `usableCover` 的 SVG 判断去掉、或把 `|| autoCover(post)` 删掉，立刻变红。
- **断言**：`scripts/test-cards.mjs` 的四条 `[P-038]`：空输入非空、路径在白名单内、同一篇两次一致（列表不能刷一次变一次）、`1..N` 有分散度。
- **教训**：「永远非空」这种全局不变量，断言要打在**唯一的那个出口函数**上，而不是每个调用点。调用点会越加越多，出口只有一个。同族：P-032（唯一出口被改就全体失明）。
- **出处**：站务记录（本文件，2026-11-24）；`src/cover.js` 的 `coverOf` / `autoCover`；`scripts/test-cards.mjs`

## P-039 封面指向的文件被删了，页面照样 200，分享出去是裂图

- **现象**：`posts.cover` 是一列字符串。卡片文件被改名、被 `gen-cards` 覆盖成别的 slug、或手填一个不存在的 `/cards/xxx.png` 之后，文章页仍然是 200，`og:image` 仍然有值且是绝对 URL，`check-live` 全绿。只有真去抓那张图才会发现 404 —— 而社交平台抓图失败时**什么都不会告诉你**，卡片就是一张空白。
- **根因**：断言只验了「页面里有没有这个标签」，没验「标签指向的东西取不取得回来」。HTML 正确和资源存在是两件事，前者是字符串，后者要发请求。
- **复现**：`node scripts/check-live.mjs` 的 `[P-039]` 两条：把 `/api/posts` 返回的封面逐张 HEAD（每篇一张，去重后 ≤20 个请求），要求 200 + `content-type: image/*`；任一张 404 或返回 `text/html`（SPA 回落那种「200 的错误页」）即红。<br>本地等价复现：`SELECT slug FROM posts WHERE cover LIKE '/cards/%'` 之后逐条 `ls public/cards/`。
- **断言**：`scripts/check-live.mjs` `[P-039]` 两条（每篇有地址、地址全部可取且是图片）。离线侧由 `test-cards.mjs` 守仓库内图片的真实尺寸（P-041），两边合起来覆盖「文件在不在」与「文件对不对」。
- **教训**：**「有链接」不等于「链接有效」**。凡是要被外部抓取的资源（og:image、RSS enclosure、sitemap 里的 URL），断言必须走到「真取一次」这一层。同族：P-020（缩略图 404 但页面 200）。
- **出处**：站务记录（本文件，2026-11-24）；`src/cover.js`、`src/index.js` 的 og 段；`scripts/check-live.mjs`

## P-040 og:image 与它声明的尺寸，是两个地方各写一遍

- **现象**：文章页里 `og:image:width/height/type` 与 `og:image` 是分开生成的：地址来自 `coverOf(post)`，尺寸来自一段内联三元。两者一旦不同步（比如把「标题卡 1200×630」那条分支的 `w` 写成预设图的 784，或者给作者自传的图也硬标 1200×630），页面完全正常、校验器不报错，只有分享卡片被平台按错的框裁一刀 —— 标题被切掉半个字那种。<br>更常见的是第三个分支缺失：作者自传的图尺寸未知，代码却给了默认值。
- **根因**：能确认尺寸的只有两种图（预设图 1200×784 JPEG、标题卡 1200×630 PNG），第三种「不知道」被当成「按最常见的填」。而这段判定原来内联在模板字符串里，测试只能断言「页面上有没有这个 meta」，测不了「哪种封面配哪组尺寸」—— P-032 的同一个病：断言还在，被测的东西被结构改动换掉了。
- **复现**：`ogCoverOf(post)` 现在返回 `{ path, type, w, h }`，`type` 为 `null` 就是「不知道」。把卡片分支的 `h` 改成 784 → `test-cards` 的 `[P-041]` 红；把 `index.js` 退回内联三元 → `[P-040]` 的元断言红（实测两次都还原过）。线上侧 `check-live` 会把页面声明的 `width/height/type` 和实际字节解析结果比一遍。
- **断言**：`scripts/test-cards.mjs` 三条 `[P-040]`：自传封面三项全 `null`、`index.js` 确实走 `ogCoverOf`（含「不许再出现内联三元」的负断言）、`check-live.mjs` 里确实有 og 断言（防删）；`scripts/check-live.mjs` 两条：同源、声明与实际一致、自传封面不标尺寸。
- **教训**：**声明资源和描述资源必须是同一次计算的输出**。分两处写，早晚不一致，而且不一致时没有任何一方会报错。顺带：「不知道」要能表达出来 —— `type: null` 比「填个最常见值」更安全。
- **出处**：站务记录（本文件，2026-11-24）；`src/cover.js` 的 `ogCoverOf`、`src/index.js` 的文章页 og 段；`scripts/test-cards.mjs`、`scripts/check-live.mjs`

## P-041 尺寸断言拿 utf8 读二进制，永远读不出尺寸，也就永远绿

- **现象**：一段看着没问题的 PNG 尺寸读取：`readFile(..., 'utf8')` 拿到字符串，再 `Buffer.from(str, 'binary')` 还原。实测 `public/cards/about.png`：原文件 17360 字节，这样来回一趟变 16544 字节，签名从 `89504e47` 变成 `fd504e47`，宽度从 1200 读成 1277。`readPngSize` 于是返回 `null`，调用处一句 `if (size) check(...)` —— **条件不成立就跳过，不报错**。整条断言在任何输入下都是绿的，包括图片真被压成 800×420 的时候。
- **根因**：`readFileSync` 的 `encoding` 参数一给，返回的就不是字节了；`0x89` 不是合法 UTF-8，被替换成 `EF BF BD`（3 字节换 1 个替换符），长度和内容一起失真。第二层原因是 `if (size)` 把「解析失败」当成「不适用」：解析失败恰恰是文件坏了或代码写错了，应该红。
- **复现**：`node -e "const b=require('fs').readFileSync('public/cards/about.png');console.log(b.toString('utf8').length, Buffer.from(b.toString('utf8'),'binary').readUInt32BE(0).toString(16))"` → 签名不是 `89504e47`。<br>换成不带 encoding 的 `readFileSync(path)`，签名与 `1200×630` 立刻都对了；`test-cards.mjs` 对 `public/cards/` 14 张、`public/thumbs/` 6 张逐一断言就是这个写法。
- **断言**：`scripts/test-cards.mjs` 的 `[P-041]`：卡片真值表 1200×630 PNG、预设图真值表 1200×784 JPEG（JPEG 走 SOF 段扫描，不是看文件头猜），以及两个目录**逐文件**断言 —— 目录空要红（`至少有一张`），不做「空就跳过」。`check-live` 侧对线上实际字节再验一遍。
- **教训**：**「跳过」和「通过」必须分开**。凡是 `if (拿得到) 断言(...)` 的写法，都要问一句：拿不到时会发生什么？如果答案是「静默通过」，那这条断言只在最理想的情况下有效。同族：P-034（排除目录后把测试代码报成越权 = 假红）、P-035（只夹下界）。
- **出处**：站务记录（本文件，2026-11-24）；`scripts/test-cards.mjs` 的 `pngSize` / `jpegSize`；对照 `scripts/gen-title-cards.py`（生成侧 `W, H = 1200, 630`）

## P-042 越界页码是 200 的空页，而且每张都自称规范地址

- **现象**：`/?page=99`、`/tag/cloudflare?page=99`、`/cat/log?page=99` 一律返回 **200**，正文是「还没有文章」的空态，`canonical` 却写着 `…?page=99` 本身。`/archive?page=9` 更怪：归档一次列全部、`page` 根本不参与查询，所以 1 和 9 输出同一份内容，而两份各自声明自己是规范地址。分页链接是有边界的（末页没有「下一页」），但 URL 是无边界的 —— 爬虫不需要点链接，拼数字就能造出无限张空页，每张都 200、都自指、都能被收录。顺带 `/`、`/?page=1` 也是同一页的两份地址。
- **根因**：两处都只处理了「合法输入」。分页只管对 `LIMIT/OFFSET` 夹上下界（P-035 修过），没人问「OFFSET 越过末尾时该回什么」，默认就是空数组 + 200。canonical 那边把 `page` 当无条件有效的参数抄进规范地址，没区分「真分页的三种列表」与「`page` 只是噪声的归档页」，也没把 `page=1` 归一到无参数地址。
- **复现**：本地 `npm run seed:ci && npx wrangler dev`，`curl -o /dev/null -w '%{http_code}' 'http://127.0.0.1:8787/?page=999'`。修复前 200 且页面是空态、canonical 是 `?page=999`；修复后 404，`/?page=1` 的 canonical 是 `/`，`/archive?page=9` 的 canonical 是 `/archive`，`/?page=2` 仍然保留 `?page=2`（18 篇、每页 10 → 真有第 2 页）。
- **断言**：`scripts/check-live.mjs` 第 13 节 5 条 `[P-042]`（`?page=1` 归一、第 2 页保留页码、首页/栏目页越界 404、404 页里不许出现列表空态、归档页 page 不进 canonical）；离线一半在 `scripts/test-query-params.mjs` QP-06（`list.total > 0 && list.page > list.pages` 与 `notFoundPage` 必须在）与 QP-07（`paged` 只认 `/`、`/tag/`、`/cat/`，且 `pageNo > 1` 才写页码）。
- **教训**：**分页有两种边界，一种在页面里，一种在 URL 里**。页面上的边界由链接保证（末页不渲染「下一页」），URL 的边界必须由服务端保证，因为参数是用户/爬虫直接拼出来的。凡「无效输入仍返回 200」的地方，都要问一句：这个 200 会不会被当成一张独立页面索引？同族：P-035（只夹下界）、P-039（有链接 ≠ 链接有效）。
- **出处**：站务记录（本文件，2026-11-24）；`src/index.js` 的 `injectTheme`（越界 404）与 `fillSeo`（canonical 归一）；`scripts/check-live.mjs`、`scripts/test-query-params.mjs`

## P-043 排期稿的 sitemap lastmod 早于 datePublished

- **现象**：一篇文章 11 月写完、定在次年 1 月发。上线后 `sitemap.xml` 给它的 `<lastmod>` 是 11 月（最后一次编辑），页面结构化数据里的 `datePublished` 是 1 月。两个日期出自同一个 Worker、同一份数据，却互相矛盾：`lastmod` 比发布日还早。页面、RSS、收录全都正常，没有任何工具会为「时间信号自相矛盾」报警。
- **根因**：`lastmod` 取的是 `updated_at`，而排期稿的 `updated_at` 停在写稿那一刻，`published_at` 才是它真正对外可见的时间。单篇和列表页聚合（栏目 / 标签 / 系列页的 `MAX(...)`）用的是同一处错口径 —— 一处写错，五处跟着错。
- **复现**：本地把某篇改成 `published_at` 晚于 `updated_at`（模拟排期），`curl /sitemap.xml | grep 该 slug`。修复前 `<lastmod>` 是编辑日，修复后是发布日；`/p/<slug>` 的 `datePublished` 与它一致。
- **断言**：`scripts/check-sitemap.mjs` `[P-043]`：抽 sitemap 里最新 3 篇文章页，逐篇比 `lastmod >= datePublished.slice(0,10)`，任何一篇倒挂即红；同时保留原有一条「没有未来日期的 lastmod」。
- **教训**：**同一份数据派生出的两个字段，要么同源，要么有一条断言把它们钉在一起**。`lastmod` 与 `datePublished` 属于后者：它们没有代码上的依赖关系，只有语义约束，「发布即一次修改」这条语义必须显式落到 SQL 里（`MAX(published_at, updated_at)`），否则排期越多，倒挂越多。
- **出处**：站务记录（本文件，2026-11-24）；`src/index.js` 的 `serveSitemap`；`scripts/check-sitemap.mjs`

## P-044 500 页按观众分成两种，其中一种被告知了表名

- **现象**：站点挂了的时候，浏览器（`Accept: text/html`）拿到的是自绘的 500 页「服务暂时不可用」，深色模式都有；而随手 `curl` 同一个地址，拿到的是 `{"ok":false,"error":"D1_ERROR: no such table: posts: SQLITE_ERROR"}`。同一份故障，两种观众：一种被保护，一种拿走了库结构、SQL 方言和出错位置。404 页也一样是自定义的 —— 所以「没有自定义错误页、会露出 Workers 默认页」这个判断本身是错的，漏的是最后那行兜底。
- **根因**：内容协商只回答了一个问题（「这是不是浏览器」），没回答第二个（「这个错误该不该把细节说给调用方」）。API 分支要 `e.message` 是因为前端要显示「保存失败：xxx」，但这行兜底没有区分「`/api/` 的调用方」与「随手 curl 页面路径的人」，一律把 `e.message` 回出去了。
- **复现**：本地临时在 `handleFetch` 里 `throw new Error('D1_ERROR: no such table: posts')`，然后 `curl` 两次：不带 `Accept` 拿到 500 + 异常原文；带 `Accept: text/html` 拿到 500 + 静态页。修好后前者是 `{"ok":false,"error":"服务器错误"}`，后者仍是那张静态页（实测：正文里 `D1_ERROR` 出现 0 次）。注入的那行验证完已删除。
- **断言**：`scripts/test-route-boundaries.mjs` RB-07 两条：`serverErrorPage()` 里不许有 `${` 插值与 `e.message`；内层 catch 必须按 `here.startsWith('/api/')` 分流，非 API 回固定文案。另有一条实测口径记在这里：404 与 500 都是自定义页，别再把「没有错误页」写成待办。
- **教训**：**错误信息也是响应体，要按观众分级**。「给调用方看」和「给调试用」是两拨人：堆栈进日志（observability 可查），API 回可执行的原因，给普通请求回一句通版话。反过来的错也常见 —— 为了「方便排查」把 `e.message` 回给所有人，等于把内部结构贴到门口。
- **出处**：站务记录（本文件，2026-11-24）；`src/index.js` 的 `serverErrorPage()` 与 `handleFetch` 的 catch；`scripts/test-route-boundaries.mjs`

## P-045 500 的出口有两个，P-044 只修了内层那个

- **现象**：P-044 修完、断言全绿。这一轮为了复验，把 `throw` 扔在 `handleFetch` 第一行（内层 `try` 之外），`curl` 不带 `Accept` 拿到的仍是 `{"ok":false,"error":"D1_ERROR: no such table: posts"}`，53 字节，表名和 SQL 方言一个不少。带 `Accept: text/html` 的那条路反而正常 —— 因为内层 catch 挡得住，只有外层漏。同一份故障，同一天，两种回包。
- **根因**：`handleFetch` 里的 `try` 只包住了 `route()` 分发那一段。异常如果抛在它前面（HEAD 预处理、URL 解析）或者后面（ETag 重算、日志上报），到不了内层那个已经改好的 catch，一路掉到 `fetch()` 最外层。那里还是 `json({ ok: false, error: e.message }, 500)` —— 判断写了两份，改的时候只改了一份。P-030 同族。
- **复现**：本地 `wrangler dev`，`handleFetch` 首行临时插 `if (new URL(request.url).pathname === '/__boom') throw new Error('D1_ERROR: no such table: posts')`。修前：无 `Accept` → 500 + 53B 原文；`Accept: text/html` → 500 + 1109B 静态页（`D1_ERROR` 出现 0 次）；`/api/` 路径 → 500 + 原文（本来就该）。修后：前者变成 `{"ok":false,"error":"服务器错误"}`，另两条不变。注入行验证完已删除。
- **断言**：`scripts/test-route-boundaries.mjs` RB-07 新增两条 —— `(res = |return )fatalResponse(request, e)` 的调用点 ≥ 2（排除函数定义行本身）；catch 块里出现 `error: e.message` 且块内没有 `return fatalResponse` 即红。注入验证：外层 catch 改回裸写法 → 双红；还原 → 32 条全绿。
- **教训**：**「修好了」要再问一句：这条规则有几份实现**。一处在内层 catch，一处在最外层，第三处可能在 `scheduled` 或别的手工入口。收口的标准不是「路径测试通过」，是「只剩一处能写出这个回包」。所以这次不补分支，抽 `fatalResponse()`，两个 catch 都调它 —— 判断合并，控制流不动。
- **出处**：站务记录（本文件，2026-11-24）；`src/index.js` 的 `fatalResponse()`（内层 catch 与外层 catch 共用）；`scripts/test-route-boundaries.mjs`；正文 `/p/scalar-max-and-out-of-range-page`

---

## P-046 管理员席位按登录顺序发放，谁先到谁进后台

- **现象**：`decideAccess()` 不配 `ADMIN_LOGINS` 时回落到 `isFirst ? 1 : 0`。空库的第一个 GitHub 登录者就是管理员，此后所有 `pending` 投稿归他放行。线上 `users` 表只有 2 行、窗口已关，但清库、换域名重装、开新实例都会重开这个窗口。README「功能」表与部署第 8 步当时都还在承诺「第一个登录的用户自动成为管理员」，等于把这件事当成特性写。
- **根因**：权限来源只有一个布尔，而那个布尔来自「注册顺序」——一个任何人都能通过先访问来争夺的位置。而 ACL 不该由到达时间决定：`is_admin` 的正确来源只能是配置（`ADMIN_LOGINS`）或一次显式引导（令牌），不是 `COUNT(*) = 0`。
- **复现**：空库 + 不配任何环境变量 → `decideAccess({}, 'anyone', true).admin === 1`（旧行为）。修后同一条返回 0；只有 `decideAccess({}, 'anyone', true, true)`（带引导令牌）才是 1，且 `isFirst=false` 时令牌无效。
- **断言**：`scripts/test-bootstrap-admin.mjs` B-01~B-13 —— 令牌常量时间比较（B-01~03、B-13 读源码禁止退化成 `===`）、四种角色组合（B-04~08）、cookie 必须 HttpOnly+Secure+600s（B-09）、回调只认 `=== '1'`（B-10）、`admin` 赋值必须同时要求 `bootstrapped === true`（B-11）、文档不许再写「自动成为管理员」（B-12）。注入验证：`!!isFirst && bootstrapped === true` 改回 `!!isFirst` → B-04/B-07/B-11 三红；`secretEq` 退化成 `A === B` → B-03/B-13 双红。
- **教训**：**「默认行为」才是最常被执行的代码**。`ADMIN_LOGINS` 早就有了，但默认路径还是先到先得，于是「支持指定管理员」和「管理员不靠抢」是两件事。安全默认必须是关掉的：不配置就当没有管理员，而不是回落到更弱的历史行为。
- **出处**：站务记录（本文件，2026-11-24）；`src/auth.js` 的 `secretEq()` / `decideAccess()` / `loginRedirect()` / `handleCallback()`；`scripts/test-bootstrap-admin.mjs`

---

## P-047 文档里的表数与篇数各说各话，而两者都能用一条 SQL 复核

- **现象**：README 同一篇里躺着三个数：备份演练记录「13 表 / 40 篇」、首页「18 篇」、提交信息「第 56 篇」。实测线上是 **12 张业务表 / 15 个索引**、`posts` **42 行**、已发布 **18 篇**。三个数各自都对，但没有一处写明口径，读者只能猜。上一轮审计就把「40 篇」当成了站内总篇数。
- **根因**：数字是手抄进文档的，抄的那一刻是对的，之后没人再核。`check:schema` 能算出表数、`/api/posts` 能给出篇数，但文档与这两者之间没有断言 —— 和 P-035「结论留在文章里、没进 CI」是同一个病，只是这次病在 README 而不是正文。
- **复现**：`npm run check:schema` → `PASS 12 张表 / 15 个索引`；`SELECT COUNT(*) FROM posts` → 42；`/api/posts` 的 `total` → 18。再读 README 第 291 行：「13 表 / 40 篇」。`SELECT name FROM sqlite_master` 是 **15** 张表，多出来的 `d1_migrations`、`sqlite_sequence`、`_cf_KV` 全不是业务表——13 这个数大概就是从这里数出来的。
- **断言**：`scripts/test-docs-numbers.mjs` D-01~D-06 —— README 报的表数/索引数必须等于 `migrations/*.sql` 里 `CREATE TABLE`/`CREATE INDEX` 去重后的数量（D-01、D-02）；不许出现没说口径的「N 张表」（D-03）；「## 数字口径」必须写清「已发布 / 全库 / 第 N 篇」三义（D-04、D-05）；`content/` 最新一篇必须在 `EDITORIAL.md` 登记（D-06）。注入验证：README 改回「13 张表 / 40 篇」→ D-01/D-02 双红。
- **教训**：**文档里的数字必须有一个可执行的对账人**。写「12 张表」的时候不需要记得自己写过，只要让断言去数 `migrations/`；数不对它就红。口径本身也要写下来——「18」和「42」都不错，错的是没人说清哪个是哪个。
- **出处**：站务记录（本文件，2026-11-24）；`README.md` 的 `## 数字口径`；`scripts/test-docs-numbers.mjs`

---

## P-048 datePublished / lastmod / pubDate 三处各按一种口径

- **现象**：同一篇文章在三个地方各报一个日期——JSON-LD 的 `datePublished`、`sitemap` 的 `lastmod`、RSS 的 `pubDate`。上一轮修掉的是 `lastmod` 早于 `datePublished`（排期稿取 `updated_at` 导致），但「三者是否等于同一天」从来没被比较过。任一处理解不同，搜索引擎就会把同一篇判成「更新过的旧内容」或「未来内容」。
- **根因**：三个出口分别由 `postLd()`（`src/seo.js`）、`stamp()`（`src/index.js` sitemap）、`rfc822()`（RSS）生成，各自 `published_at || created_at`。表达式相同是巧合，不是约束——谁改一处 fallback，另外两处不会红。加上 `published_at` 是 `+08` 存的，直接按 UTC 截日期，凌晨发的稿子会差一天。
- **复现**：`node scripts/check-sitemap.mjs`。拿 RSS 前 3 条，逐条抓页面取 `datePublished`，把两个时间都换算到北京时间再截日期比较。注入验证：把比较改成恒真 → 立刻列出 3 条地址（`ld-self-reference` / `worker-render-549-to-96` / `cls-empty-slots`），说明这条断言确实在跑而不是跳过。
- **断言**：`scripts/check-sitemap.mjs` 新增 `[P-048]`，与既有 `[P-043]`（`lastmod ≥ datePublished`）拼成完整链条：`datePublished ≤ lastmod`，且 `datePublished` 与 `pubDate` 同日。线上实测 13/13。
- **教训**：**同一个事实有几个出口，就有几次走样的机会**。上次只修了「先后顺序」，这次补「是否同日」——但真正的约束是三者同源。哪天要改 fallback，得三处一起改，所以这条断言的价值不在「今天对不对」，在于改错一处时它会红。
- **出处**：站务记录（本文件，2026-11-24）；`src/seo.js` 的 `postLd()`；`src/index.js` 的 `stamp()` 与 RSS 生成；`scripts/check-sitemap.mjs`

---

## P-049 排查性能全靠 `wrangler tail`，响应上没有分段

- **现象**：文章里写了一串耗时（549→96、180→84、TTFB P50 215ms），但那些数字一个都不在响应上。想知道某个页面慢在哪，必须开 `wrangler tail`、复现一次、读那行 JSON，读完就散了。生产者（`requestLog`）只在日志侧，消费侧（浏览器、curl、同行）什么都看不到。
- **根因**：`startedAt` 从头到尾只喂给 `emit(requestLog(...))` 的 `durationMs`，没有第二个出口；D1 调用点散在 6 个文件一百多处，逐点插桩不现实，于是干脆没做。`cfWorker;dur=549` 那个头是运行时加的（第 30 篇记过），不是我们控制得了的分段，也分不出 db 与模板。
- **复现**：`curl -s -o /dev/null -D - 'https://exia.de5.net/?cb='$(date +%s) | grep -i server-timing` —— 修之前这一行什么都不输出。修法在 `src/timing.js`：`timedDb()` 用 Proxy 包 `env.DB`，在 `fetch()` 里换成 `timedEnv` 再传给 `handleFetch`，所有查询自动计时，零调用点改动；`bind()` 必须重新包（否则 `.bind(...).all()` 漏计），`batch()` 必须解包（传代理进 D1 会类型检查失败，代理上挂 `__raw` 指回原对象）；`withServerTiming()` 只在 `fetch()` 出口加一次，只认 `text/html` 与 `application/json`。
- **断言**：`scripts/test-timing.mjs` T-01~T-12（假 D1 真跑代理，验 batch 解包、bind 链、二次包装、304 空 body、app 钳零，外加元断言「只包一次」与 T-12 自检「同步 runner 拒收 async」）；`check-live.mjs` 第 14 节 `[P-049]` 5 条守线上。注入验证两组：摘掉 `timedDb` → T-11 红；`batch` 不解包 → T-03 红。
- **出处**：站务记录（本文件，2026-11-24）；`src/timing.js`；`src/index.js` 的 `fetch()`；`src/cache.js` 的 `edgePut()`（存副本前删头，否则命中会显示上一次的耗时）

两个反直觉的点，值得单独记：

1. **`db` 可以大于 `total`**。`Promise.all` 并行查库时，七条各 20ms 的查询累加成 140ms，而总耗时只有 33ms。累加的是每次查询各自花了多久，不是这条请求在库里待了多久。实测 `/cat/log` 出现过 `db=173 / total=137`，`app` 被钳到 0。别拿 `db/total` 当数据库占比用，也别当 bug 修掉。
2. **边缘缓存命中的响应没有这个头**，因为它不经过 Worker。所以「有头 = 回源，无头 = 缓存命中」本身就是判据，比 `cf-cache-status` 直接（那个头可能是上一跳留下的）。`check:live` 先 `?cb=` 绕缓存再核，否则会把正常的缓存命中判成失败。

**教训："我量过"和"别人能量"是两件事。** 前者的数字只活在文章里，改完就过期；后者有个固定入口，谁都能复现。这条头的价值不在今天这几个数，在于下次真慢的时候不用重新搭环境。

---

## P-050 canonical 归一了，JSON-LD 的 `@id` 没有

- **现象**：`/?cb=zz1`、`/?utm_source=x`、`/?anything` 这些地址的 `canonical` 都正确指向 `/`，但页面里 `CollectionPage` 的 `@id` 和 `url` 各写各的 —— 每个 query 一个。同一份内容在结构化数据里变成无限多个实体。
- **根因**：canonical 的规则写在 `fillSeo()` 里（内联的一段 `paged` + `pageNo > 1`），JSON-LD 在 `listLd()` 调用处直接吃 `url.toString()`。**两条出口，只归一了一条** —— 和 P-030（`ownerOrAdmin` 两处内联判定）、P-044（500 的两个 catch）是同一个形态，第三次发作。
- **复现**：`curl -s 'https://exia.de5.net/?cb=zz1' | grep -o '"@id":"[^"]*"'` —— 修之前输出 `https://exia.de5.net/?cb=zz1`，而同一页的 `<link rel="canonical">` 是 `https://exia.de5.net/`。修法是把规则抽成 `canonicalOf(url)`（`src/index.js`），`fillSeo()` 与 `listLd()` 调用处共用；`/?page=2` 仍然保留页码，`/archive?page=9` 仍然丢掉。
- **断言**：`scripts/test-query-params.mjs` QP-07 从源码扫描改成**行为测试**（直接喂 URL 看 `canonicalOf` 返回值，9 条），QP-08 是元断言（`listLd` 的 url 必须走 `canonicalOf`，不许出现 `url.toString()`）；`check-live.mjs` 第 15 节 `[P-050]` 4 条守线上，打 `?cb=` 绕缓存。注入验证：`url: canonicalOf(url)` 改回 `url.toString()` → QP-08 立刻红。
- **出处**：站务记录（本文件，2026-11-24）；`src/index.js` 的 `canonicalOf()` / `fillSeo()` / `listLd()` 调用处；`src/seo.js` 的 `listLd()`；`scripts/test-query-params.mjs`

## P-051 同一段防闪脚本 10 份副本，9 份丢了 SRI 与内容哈希

- **现象**：首屏（SSR 首页/文章页）直出的主题 CSS 带 `integrity` 与 `?v=<内容哈希>`；但读者在静态页（归档 / 分类 / 友链 / 登录 / 编辑器 / 404）或后台把主题切到水墨、苔原这些，网络面板里那份 `/theme/ink.css` 既没有 `integrity`，也没有 `?v=` —— 缓存头从「一年 immutable」掉回 `public, max-age=300`，每 5 分钟重取一次，且失去子资源完整性校验。查下去还发现第二层：连那份「唯一正确」的副本在运行时也查不到清单。
- **根因**：两层。
  1. 这段脚本手抄了 10 份（8 个静态 HTML、后台统计/健康/队列三页、404、系列页），只有 `src/index.js` 的 `themeBoot()` 那份拼了 `window.__ASSET_H__`。副本一多就必然分化：抄的人只补了自己那页。「哪几套主题有独立文件」的判断也散在两处（boot 里的主题名比较、`theme.js` 的 `ensureThemeCss`），`themeBoot()` 里还硬编码了五套主题 id 的循环 —— 加第 8 套主题要改 4 个地方。
  2. 就算清单下发对了也没用：`stampAssets()` 拿一条正则通扫整份 HTML 里带引号的 `/xxx.css`，把内联脚本里 `window.__ASSET_H__={"/theme/ink.css":…}` 的**键**也改成了 `/theme/ink.css?v=…`；客户端按 `/theme/ink.css` 一路查空，于是「切了主题但没请求样式表」。mermaid 的键同样被改坏，只是一直没人从「为什么没挂上 SRI」这个方向查。
  两条同因 —— 同 P-030（两处内联的资源判定）、P-044（两个 catch）、P-050（两条 canonical 出口）：**同一份规则有第二个实现，就一定会分叉**。
- **复现**：静态页切主题，DevTools Network 过滤 `theme/`。修之前 `ink.css` 的请求 URL 没有 `?v=`，响应头 `cache-control: public, max-age=300, stale-while-revalidate=3600`；修之后带 10 位内容哈希，`max-age=31536000, immutable`。清单被改写则要直接看源码：`curl -s /login | grep -o '"/theme/ink[^,]*'` —— 修之前输出 `"/theme/ink.css?v=fa93572a62"`。
- **修法**：
  1. 引导脚本收进 `src/themeboot.js`（`THEME_BOOT` + `themeBootTag()`），全站唯一一份；静态模板改成 `<!--THEMEBOOT-->` 占位，由 `injectTheme()` 在出口替换（`<!--THEME-->` 排在它前面，先把 `__THEME_DEFAULT__` 落下来）。
  2. 判定改成「**资源清单里有没有 `/theme/<id>.css`**」：有就发请求，没有就说明变量编在主样式表里（纸韵、安知鱼）。代码里不再出现主题名判断 —— 清单由 `ASSET_HASH` 派生，加主题不用改引导。
  3. `stampAssets()` 动标签前先把内联脚本的**内容**摘出去（占位符暂存，最后还原），只加工 `<script src>` / `<link href>` 这类标签本身。这条边界必须显式写出来：脚本里的静态路径是数据，不是引用。
  4. 顺带 `?theme=<id>` 临时预览：只影响当前页，不写 `localStorage`、不写 cookie；白名单限定纯字母数字 2–16 位（这个值会拼进 href，放行斜杠与点就是 `../` 的口子）；面板里手动选过之后用 `history.replaceState` 摘掉参数，免得刷新又跳回预览。带 query 的页面本来就 `no-store`（`harden` 的 search 分支）且不进边缘缓存（`cacheable = !url.search`），预览不会污染缓存。
- **断言**：`scripts/test-theme-contract.mjs` TC-01~TC-18 —— 主题文件选择器必须以 `:root[data-theme="<id>"]` 开头、禁 `@import` 与远程 `url()`、主表只许默认主题骨架且规则数不超过 100、三处清单对齐（`THEME_IDS` / 面板 `THEMES` / 主题文件）、`data-mpref` 只许出现在 `themeboot.js`、静态模板必须有占位且不许留手抄副本、清单每条都带 `v` 与 `i`、预览白名单挡路径穿越、主题名序列化不闭合 script；**TC-16~TC-18 用 `node:vm` 把那段脚本真跑一遍**（选 ink 必须产出一条带 `?v=` 与 `integrity` 的 link；纸韵/安知鱼一条都不发；`?theme=` 生效且脏值不拼 href）—— 前十几条只检查文本，文本全绿而运行时查空正是这个坑的本体。`scripts/test-sri.mjs` 另加一条：内联脚本的 JSON 键不许被戳版本号，标签照戳。注入验证：往 `theme/ink.css` 加一条裸 `.md h2{}` → TC-02 红；往 `style.css` 加一条 `[data-theme="mono"]` → TC-05 红；从 `theme.js` 删掉暮紫 → TC-07 红；把清单的键改成带 `?v=` → TC-16 红；把 `stampAssets` 的遮罩去掉 → SRI 那条红。
- **代价与边界**：引导脚本从约 700 涨到 1030 字节（每页 gzip 后约 +100 B），换一份实现与一份清单。**没有**把安知鱼的 79 条骨架规则搬进 `theme/anzhiyu.css`：实测那 11,283 字节（gzip 占主表 2,370 B / 6.1%）只有非默认主题的读者省得下，默认主题的读者反而多一个请求 —— 净负。主表承载默认主题的骨架是故意的：默认主题的样式必须跟第一个请求一起到。
- **出处**：站务记录（本文件，2026-11-24）；`src/themeboot.js`；`src/index.js` 的 `themeBoot()` / `injectTheme()` / `notFoundPage()`；`src/admin-ui.js`；`public/theme.js`；`public/*.html` 的 `<!--THEMEBOOT-->`

---

## P-052 主题契约只管住了选择器，没管住「能用什么 CSS」

- **现象**：一套主题想做得像样，第一反应是加渐变按钮、柔光底、玻璃拟态导航。加进去立刻和另外七套不是同一个站 —— 亮度层级从「一条发丝线」变成「三层光晕」，而主表的间距与边框是按纯色底定的，糊在一起。
- **根因**：`test-theme-contract.mjs` 从 TC-01 起只校验两件事：选择器必须以 `:root[data-theme="<id>"]` 开头、不许 `@import`／远程 `url()`。选择器对了，里面写什么都不管。而主表里本来就有 16 条 `linear-gradient`、5 条 `radial-gradient`、9 处 `backdrop-filter`（骨架屏、渐隐遮罩、安知鱼的柔光底），新皮肤照着抄是最省事的路。
- **复现**：往 `public/theme/edge.css` 追加一条 `background: linear-gradient(90deg,#000,#fff)` → TC-19 红；写 `backdrop-filter: blur(10px)` → 同一条红。
- **修法**：皮肤文件禁渐变、禁玻璃拟态；主表的例外**不追改**（骨架屏的渐变是加载态语义，渐隐遮罩靠 `mask-image` 是功能，安知鱼的柔光是它自己的骨架规则），只在文档里标清楚「主表不是皮肤该抄的样本」。
- **断言**：`[TC-19]`，扫描前先剥注释与 `backdrop-filter: none` —— 显式关掉继承来的模糊正是这条想要的结果，不该被判违规（第一版就是这么被自己判红的）。
- **出处**：`public/theme/edge.css` 顶注；`scripts/test-theme-contract.mjs` TC-19；站务记录 2026-11-24

## P-053 皮肤写着写着就变成第二个 style.css

- **现象**：新皮肤第一版 3044 B，其中注释占近千字节；`check-size` 的红线是 2000 B，撞线才发现。
- **根因**：把「为什么这么配」写进皮肤文件。皮肤要发到每个用它的读者手上，而理由只有维护者看 —— 理由该在 PITFALLS 与测试文件里。同一笔字节在主表身上早就立过规矩（`check-size` 对 `style.css` 是 gzip 39000 B 硬闸），到了主题文件却没人管，于是新皮肤成了唯一没有预算的样式文件。
- **复现**：`Buffer.byteLength` 追加 3000 字节注释到 `public/theme/forest.css` → TC-20 红（4428 B > 2000 B）。
- **修法**：注释留到能看懂的最小程度，长解释搬进本文件；字体栈只保留真会命中的几个（`Inter` / `JetBrains Mono` 排头，其余走系统栈，`Cascadia Code` 这类逐项列举值不回这 200 字节）。
- **断言**：`[TC-20]` 2000 B，**与 `scripts/check-size.mjs` 同一个数** —— 两个阈值必然漂成两套口径（P-047 的教训）。
- **出处**：`scripts/test-theme-contract.mjs` TC-20；`scripts/check-size.mjs`；站务记录 2026-11-24

## P-054 对比度从没算过，而提「全站 ≥4.5」的那份材料自己过不了

- **现象**：八套主题 × 浅深两态 = 16 组配色，AA 合规一直靠肉眼。有人提议「把对比度实测变成全站规矩」时，没有一条断言能回答现状是多少。实测算下来：现有 14 组全部 ≥ 4.5:1，最低的是 `forest/light` 的 `--accent` 4.90、辅助色最低 5.03 —— 规矩早就满足，缺的只是把它锁住。反过来，材料给的锚定橙 `#F6821F` 在纯白上只有 **2.58:1**：直接当 `--accent`（链接色）用，正好违反材料自己写的那条 `contrast(ink, canvas) >= 4.5`。
- **根因**：`--accent` 在这套 CSS 里同时承担两种角色 —— 文字色（链接、强调）与填充色（按钮底、圆点、进度条）。橙色作为「唯一主操作色」在浅色底上天然过不了文字级 AA，两角色必须拆开，否则要么配色难看（把橙压成砖褐还叫它橙），要么文字读不了。
- **复现**：把 `public/theme/edge.css` 深色块的 `--muted` 改成 `#2a2f36` → 对 `#0d1117` 只有 1.40:1，TC-22 报出 `edge/dark --muted #2a2f36 on #0d1117 = 1.40`；删掉整套深色块 → TC-21 报「缺 dark 变量块」。
- **修法**：`--brand: #f6821f` 只做填充（按钮底配墨蓝字 5.3:1、圆点、竖条、进度条），`--accent: #c2410c` 做文字（5.18:1）。深色底反过来：`#f6821f` 在 `#0d1117` 上 7.33:1，那里可以直接用原色 —— 所以 `edge` 的深色态 `--accent` 就是锚橙本身，这也是「深色是变体不是反相」的落点。
- **断言**：`[TC-22]` 从 CSS 里把 `--bg/--fg/--fg-soft/--muted/--accent` 读出来实算 WCAG 比值，8 套 × 2 态 × 4 色 = 64 组全过；`[TC-21]` 每套必须两态都有变量块（缺深色块会继承上一套的底色，症状是「暗色下这块地是米色的」）。只算这五个色：`--brand`、`--line`、`--tok-*` 不算 —— 前者上面从不放字，后两者是分隔线与代码高亮（高亮按语义选，强求 4.5 会把语法色压成一片灰）。比值不区分谁是字谁是底，所以按钮底与白字的关系同类覆盖。
- **出处**：`public/theme/edge.css`；`scripts/test-theme-contract.mjs` TC-21 / TC-22；站务记录 2026-11-24

## P-055 主题清单抄了四份，5 套的地址栏颜色一直是错的

- **现象**：`<meta name="theme-color">` 与 PWA manifest 的 `theme_color` 取的是手写的 `THEME_COLOR` 常量。实测与各主题 `--bg` 逐值比对，**八套里五套对不上**：`ink` 写 `#f6f6f4` 实为 `#fdfcfa`、`mono` 写 `#ffffff` 实为 `#f4f4f5`、`forest`/`ocean`/`plum` 各差一档。症状是手机上地址栏与页面底色有一道细微的色差，读者不会专门去查，站长也看不见（桌面浏览器不显示这一条）。
- **根因**：同一份「主题清单」在四个地方各写一遍 —— `settings.js` 的 `THEME_IDS`、`theme.js` 的面板 `THEMES`、`index.js` 的 `THEME_COLOR`、`build-sri.mjs` 的目录扫描。前三份是手抄，改主题文件时只改 CSS，常量不跟着动，于是同一套主题有「CSS 里的底色」和「常量里的底色」两个事实。加第 8 套时改了 `THEME_IDS` 与面板，漏了 `THEME_COLOR` 的逐值校对 —— 测试只验「键齐全」，不验「值对不对」，所以全绿。这与 P-030（两处内联的资源判定）、P-044（两个 catch）、P-050（两条 canonical 出口）、P-051（十份防闪脚本）是同一个病：**规则有第二个实现，就一定会分叉**。
- **复现**：`node -e` 读 `src/assets.gen.js` 的 `THEME_BG` 与各主题 CSS 的 `--bg` 比对，`ink` 一项立刻差出 `#f6f6f4` 与 `#fdfcfa`。修之前 `THEME_BG` 还不存在，得先手工 grep 一遍 `--bg` 才发现。
- **修法**：
  1. 新建 `src/theme-contract.js`，把「契约管什么」写成代码：`CONTRACT_CORE`（9 个必填语义色）、`CONTRACT_OPTIONAL`（14 个可选槽位）、`deriveThemeIds(hash)`。变量清单从此只有这一份。
  2. `THEME_IDS` 改成 `deriveThemeIds(ASSET_HASH)` —— 内联两套 + 资源清单里每个 `theme/<id>.css`。加主题不用改它。
  3. `THEME_BG` 由 `build-sri.mjs` 从各主题 CSS 的 `--bg` 抽出来（内联的纸韵取裸 `:root`、安知鱼取自己的 `data-theme` 块），`index.js` 用 `import { THEME_BG as THEME_COLOR }`。手写的常量整段删掉。
  4. 顺带把 `edge.css` 部件规则里写死的 `#d9721a` / `#f0b27d` 换成 `color-mix(in srgb, var(--brand) …)`，新增 `--on-brand` 槽位承接「橙底上的字」（白字在锚橙上只有 2.58:1）。
  5. 手写的只剩 `public/theme.js` 的面板数组 —— 中文名与一句描述没法从文件名推出来，这份必须手写，所以 TC-07 从「序列一致」改成「集合一致」。
- **断言**：`scripts/test-theme-contract.mjs` 新增 TC-24~TC-28，改写 TC-07 与 TC-23。
  - `[TC-24]` 主题文件只许定义 `CONTRACT_VARS` 里的变量 —— 偷偷加 `--my-shadow` 并在组件里用，等于在结构层开后门，单看一套主题永远发现不了。
  - `[TC-25]` 两级规则：光杆 `:root[data-theme=x]` 块只许变量声明与 `color-scheme`（挡住 `background: red !important` 这种「选择器对了、块体里改站」的绕过）；带后代的部件块允许改属性，但色值必须经 `var()`/`color-mix()` 表达，混黑混白除外。
  - `[TC-26]` 契约变量的定义只许出现在 `:root` 块 —— 组件局部变量（`--ava` 这种评论头像哈希色）不在清单里，不受管。
  - `[TC-27]` 每套主题浅色块覆盖全部 9 个必填槽位。第一版写成 `block.includes('--muted:')`，注入 `--xx-muted:` 时没红 —— 假阴性，改成带边界的正则。
  - `[TC-28]` 给 `deriveThemeIds` 一个多出 `theme/probe9.css` 的假清单，新主题必须出现在结果里；反向验 `/../etc.css`、`ABC.css` 这类脏文件名不混进来。
  - `[TC-23]` 逐值比对 `THEME_BG[id]` 与 CSS 里的 `--bg`，并要求 `THEME_IDS` 的定义体真的调用 `deriveThemeIds`（防有人改回字面量）。
  - `[TC-07]` 集合一致而非序列一致。
- **代价与边界**：`THEME_IDS` 依赖 `assets.gen.js`，**忘了跑 `build:sri` 时新主题会不在清单里**，症状是后台选它提示「未知的风格」—— 比「静默回落纸韵」好查，且 `deploy` 与 `npm test` 都会先跑 `build:sri`。`--brand` / `--on-brand` 仍只有 `edge` 一套用，属可选槽位，不要求每套都给。**没有**把 `style.css` 物理拆成 `contract.css` + `structure.css`：那是多一个 RTT，而「两层」靠 TC-26 用断言表达比拆文件更硬 —— 拆开之后两边照样能互相引用变量。
- **出处**：`src/theme-contract.js`；`src/settings.js` 的 `THEME_IDS`；`scripts/build-sri.mjs` 的 `themeBg()`；`src/index.js` 的文件头 import；`public/theme/edge.css`；站务记录 2026-11-24

## P-056 一份 5.6 KB 的主题文件，六成规则打不中任何元素

- **现象**：提「第 9 套主题」的材料给了完整 `ming.css`，5.6 KB，未压缩。逐条比对真实的类名与变量，**能生效的不到 600 B**：`.t-ming …` 前缀（全站没有 `.t-*` class，主题作用域一直是 `[data-theme='x']`）、`.prose`（真名 `.md post-body`）、`.comment`（`.cmt`）、`.card`（`.post-card`）、`.friend-item`（`.friend-card`）、`.dot-ok/.dot-warn/.dot-err`（**零处**，友链三态圆点根本不存在）、`.ai-summary` / `.layout` / `.quote`（零处）、`.token.comment` 等 8 段（渲染器只产 `.tok-k/.tok-s/.tok-c/.tok-n/.tok-f`，Prism 没引入）、`var(--space-4)` / `var(--measure)` / `var(--baseline)`（style.css 里没这几个变量，`padding: var(--space-4)` 整条声明被丢弃 → padding 变 0）、`--canvas/--surface/--surface-2/--ink/--ink-strong/--ink-soft/--ok/--warn/--err`（契约槽位叫 `--bg/--bg-soft/--card/--fg/--fg-soft/--muted/--line/--green/--red`，TC-24 直接红）。
- **根因**：材料是按「一套常见博客主题的命名习惯」写的，不是按这个站的渲染产物写的。CSS 的选择器不匹配**不报错、不警告、HTTP 200**，眼睛不看那个组件就永远发现不了。这跟 P-051（十份防闪脚本）同源，只是那条查的是「同一逻辑几份实现」，这条查的是「实现体根本不存在」。
- **复现**：`for c in prose card comment friend-item dot-ok layout; do grep -c "\.$c[^a-z-]" public/style.css; done` → 六个 0；`grep -o '\-\-space[-0-9]*' public/style.css | sort -u` → 空。
- **修法**：不建 `ming.css`。材料的三条选型（GitHub token 表 / 锚橙只做填充 / JetBrains Mono 系统栈）**11-24 已全部落在 `edge.css` 里**（`cf222e / 0a3069 / 0550ae / 8250df` 与暗色 `ff7b72 / a5d6ff / 79c0ff / d2a8ff`、`--brand: #f6821f` + `--accent: #c2410c`、`--serif: var(--sans)`、`--mono` 带 JetBrains Mono）。新增第 9 套只会让面板出现两个几乎同色的选项。真正能落地的增量只有三条：`--mono` 补齐回退栈（`SFMono-Regular / SF Mono / Liberation Mono`，P-057 的伴生改动）、代码块关连字（P-058）、两条断言（TC-29 / TC-30）。
- **断言**：`[TC-29]` 浅色块里不许出现 `color: var(--brand)`（材料「主色必须稀缺」的可执行版）；`[TC-24]` 与 `[TC-20]` 本来就拦住了越界槽位与超体积。注入验证：在 edge 加 `color: var(--brand)` → 红。
- **出处**：材料「主题『基建』ming v1.0」全文；`public/theme/edge.css`；`scripts/test-theme-contract.mjs` TC-29；站务记录 2026-11-24

## P-057 素材说「按 gzip 比体积」，闸门是原始字节 —— 那是拆闸门不是省流量

- **现象**：材料给的主题文件 5.6 KB 原始 / 1.8 KB gzip，随后建议「P-042 那条 ≤4 KB 的断言按 gzip 比比较合理，因为线上实际传输就是 gzip」。而真实闸门是 **2000 B 原始字节**（比它估的 4 KB 还紧一半），`TC-20` 与 `scripts/check-size.mjs` 用的是同一个数 —— 刻意同口径，因为两个阈值必然漂成两套（P-047 的教训）。
- **根因**：「线上传的是 gzip 所以按 gzip 算」在**单次请求**上成立，在这套体系里不成立：`edge.css` 1898 B 原始 / 约 700 B gzip，一年强缓存 + 一条 `Link: preload`，流量从来不是瓶颈；闸门守的是**主题别长成第二个 style.css**。按 gzip 放宽等于把上限抬到约 5.5 KB 原始 —— 那就是允许主题带骨架了，而骨架必须进主表（P-051 的取舍）。
- **复现**：`node scripts/check-size.mjs` 的 `themeRaw: 2000`；`scripts/test-theme-contract.mjs` 的 TC-20 注释写着「和 check-size 的 2000 B 保持同一个数」。
- **修法**：不动口径。要加内容先腾空间 —— 这次为补全 `--mono` 回退栈（+46 B）把 edge 的开头注释从两行压成一行（省 80 B），净落到 1898 B，余 102 B。
- **断言**：`[TC-20]` 逐文件原始字节 ≤ 2000。
- **出处**：`scripts/check-size.mjs` 的 `LIMITS.themeRaw`；`scripts/test-theme-contract.mjs` TC-20；`public/theme/edge.css`；站务记录 2026-11-24

## P-058 正文的连字设置顺着同一个 div 漏进了代码块

- **现象**：文章页容器是 `<div class="md post-body">`（`src/index.js:1253`）—— `.md` 和 `.post-body` 是**同一个元素**。`.post-body` 上有 `font-feature-settings: "kern" 1, "liga" 1`（中文排版要走 kerning），`<pre>` / `<code>` 是它的后代，直接继承这个值。于是代码块里的 `=>`、`!=`、`->` 在等宽字体下被合成单字形。中文技术文里这三个符号出现极密，合成后反而更难扫读。
- **根因**：这条属性从来没人「写」在代码块上，是继承来的 —— 所以 grep `pre` 永远查不到，只有在浏览器里盯着代码块看才可能注意到。材料那条「连字默认关」的判断是对的，但它归因于「用户显式开启」，实际原因是**站内某处已经开了**。
- **复现**：注释掉 `public/style.css` 里那条 `.md code, .md pre, .md pre code { font-variant-ligatures: none; … }`，在装了 JetBrains Mono / Fira Code 的机器上看任意带 `=>` 的文章页。
- **修法**：`.md code, .md pre, .md pre code { font-variant-ligatures: none; font-feature-settings: "liga" 0, "calt" 0; }`。`calt` 一起关 —— 上下文替代在等宽字体里同样会改字形。行内代码也要关：`Ctrl/Cmd + S` 这类连写不该被合成。
- **断言**：`[TC-31]` 要求 style.css 里存在这条覆盖，**并且**反向核查 `.post-body` 仍开着 `"liga" 1` —— 哪天正文关了连字，这条覆盖就多余，断言该一起删（否则会留一条没人知道为什么在的规则）。
- **出处**：`public/style.css`（`.md code, .md pre` 规则）；`src/index.js:1253`；`scripts/test-theme-contract.mjs` TC-31；站务记录 2026-11-24

## P-059 假绿不只在「没跑红」，还在「期望空集的断言分不清没看见和没问题」

- **现象**：材料给了一份 240 行的 `check-theme-contract.mjs`，七条断言分三层（静态 / 计算 / 契约完整性），并明确说「P-044 和 P-045 必须写成变异测试，这是整个文件的重点」。**方法论全对**，但脚本本身跑不起来：`public/themes/`（真为 `public/theme/`）、`src/theme.js`（不存在，主题清单在 `settings.js` + `theme-contract.js`）、`const THEMES = [...]`（真为 `THEME_IDS = deriveThemeIds(ASSET_HASH)`）三处路径全空，`P-041~P-047` 七个编号也全部已被别的主题占用（尺寸断言读二进制 / 越界页码 / sitemap lastmod / 500 页分观众 / 500 双出口 / 管理员席位 / 文档数字）。
- **根因**：材料把「断言会红」这件事交给了 `--mutate` 开关和人工命令，而**开关型断言会被跳过当成通过**；更糟的是它自己的元断言是假绿的 —— `const 放行 = [...d.public].every(v => CONTRACT_VARS.includes(v))`，`d.public` 为空时 `every` 恒 `true`。它论证「注入 `_` 前缀必须放行」，而这行代码在**根本没解析出任何变量**时同样返回 true。
- **复现**：我按同一思路写的 TC-34 第一版里，`definedVars` 的正则是 `/(--[a-z0-9-]+)\s*:/` —— 字符类漏了 `_`，于是 `--_cd-bg` **一个都认不出来**。往 `edge.css` 注入 `--_cd-bg: #f6f8fa` 后在 `.btn.primary` 里 `var(--_cd-bg)`，TC-24 报「悬空引用」，而 TC-34 报 **pass**。它期望 `[]`，没认出来也是 `[]`。
- **修法**：
  1. 把探测逻辑从 `t()` 里抽成纯函数 `definedVars()` / `outsideVars()` —— 只有能对一段注入字符串单独调用，才验得了自己。
  2. 变异测试**常开**，不做 `--mutate` 分支：纯内存字符串、不碰磁盘、零成本，所以「跳过」这个状态根本不存在。
  3. **凡期望空集的断言，必须配一条「必须看见」的锚点**：`outsideVars(x)` 为 `[]` 之外，再加 `definedVars(x)` 必须等于预期的非空集合。这一条把「什么都没抓到」和「抓到了且合规」分开。
  4. 材料的 P-044（数 `git status --porcelain` 的改动文件）自带「工作区脏就空转」的边界，没采用 —— 改用 TC-28 的假清单派生法：给 `deriveThemeIds()` 一个多出 `theme/probe9.css` 的假 hash，验新主题自己长出来，不写磁盘、不受工作区状态影响。
  5. 采纳材料的 `--_` 前缀逃生口，但补两条护栏写进 `src/theme-contract.js` 的 `INTERNAL_PREFIX`：定义与引用必须同文件、主表零处 `var(--_x)` 与 `--_x:` 定义。
- **断言**：`[TC-32]` 用 Primer 官方四色（16.02 / 7.51 / 12.31 / 6.15，容差 0.02）反查 `contrast()` 实现，堵住「算法错了但对比度断言全绿」；`[TC-33]` 注入契约外变量必须被抓到；`[TC-34]` `_` 前缀放行**且必须看得见**、`var()` 是「用」不是「定义」、部件块里的越界定义不许漏。三条全部实跑注入：正则去掉 `_` → TC-34 红；`srgbToLinear` 阈值改坏 → TC-32 报 `#e6edf3 实算 16.15 ≠ 官方 16.02`。
- **边界**：TC-32 的四色基线抄的是 Primer 公开主题表，**没有在浏览器里核对渲染结果**；它验的是「WCAG 公式实现对不对」，不是「GitHub 那套配色好不好看」。
- **出处**：材料「七条断言不是七个 check()，而是三层」全文；`scripts/test-theme-contract.mjs` TC-32/33/34；`src/theme-contract.js` 的 `INTERNAL_PREFIX`；`THEME-CONTRACT.md` 规则 4；站务记录 2026-11-24

## P-060 一天里三份主题材料按「常见博客」猜类名，命中率为零而 HTTP 全 200

- **现象**：2026-11-24 收到的三份主题材料（ming.css 5.6 KB → 三层断言脚本 → 选择器兜底修订）累计引用了 `.prose` / `.ai-summary` / `[data-ai-summary]` / `.comment` / `.friend-item` / `.dot-ok/.dot-warn/.dot-err` / `.token.keyword` 八个名称，**真实仓库里全部零命中**。第三份还推断「代码块输出一定是 `<pre><code>`，容器可能叫 `.code-block`」——方向恰好相反：容器是 `.code-wrap`，`.code-block` 是 `<pre>` 自己的 class，所以「`.pre` 与 `.code-block` 两条兜底」是重复命中同一个节点。它估 `var(--brand)` 出现 3 处，实测 `edge.css` 是 4 处，把 `BRAND_USES` 定成 3 或 2 在本站第一跑就红。
- **根因**：CSS 选择器打不中元素**没有任何反馈** —— 不报错、不告警、HTTP 200、页面也照样打开，只是那一段样式没生效。所以「按一类博客的常见命名写主题」可以连续失败三次而不自知。这与 P-056（5.6 KB 里六成规则打不中）同源，但那条讲单个文件，这条讲**同一类错误能被反复提出**。
- **复现**：`node --input-type=module -e "import('./public/md.js').then(m=>console.log(m.renderMarkdown('\`\`\`js\nconst a=1;\n\`\`\`')))"` —— 一次渲染就能看到真实标签：`<div class="code-wrap" data-lang data-lines><div class="code-head"><span class="code-lang">js</span><button class="copy-btn" data-copy>复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span>…`。摘要则是 `<aside class="post-lead"><span class="lead-tag">AI 摘要</span><p>…`（`index.js:1182`），不是 `.ai-summary`。
- **修法**：`THEME-CONTRACT.md` 新增第四节「结构层 DOM 事实」，把 8 类元素的真实结构、被猜成过的名字、以及两条硬结论写在表里（容器是 `.code-wrap`；友链三态圆点**不存在**）。写在文档里而不是只在对话里，是因为下次来的是另一份材料，它不会读对话记录。
- **断言**：`[TC-35]` **真渲染一次**（`renderMarkdown('```js…```')`）验产物，不 grep 模板字符串 —— grep 漏得掉「事后包装」和变量拼接。四个结构事实：以 `.code-wrap` 开头、`<pre class="code-block">`、`<code class="language-js">`、`<span class="tok-*">`；`.post-lead` 由 `index.js` 的 SSR 模板产出，单独查。`[TC-36]` 验反面：产物里不许出现 `class="token"`，**且必须有 `tok-*` 作正面锚点** —— 否则「没有 token」对「代码块根本没高亮」同样成立（P-059 那条教训的同一个形态）。注入验证：`tok-*` 全改 `token x` → TC-35 报「语法钩子是 .tok-*」、TC-36 报「出现 class="token"」；`pre` 去掉 `code-block` → TC-35 报「`<pre>` 自己带 .code-block」。**否定断言不能和正向断言写在一个 `t()` 里** —— 正向那条先抛，否定永远走不到，等于验了但验不到。
- **边界**：TC-35 / TC-36 守的是 SSR 产物。客户端若在 `app.js` 里再包一层，断言看不到 —— 但代码块工具栏（`.code-head` / 复制按钮 / 行号）本来就是 `md.js` 产出的，客户端只接管事件。另：材料建议的 `data-ai-summary` 属性契约没采纳 —— 摘要已有 `.post-lead` + `.lead-tag`（`post.summary_src === 'ai'` 已区分来源），加属性要改 Worker，破坏「加主题只动两处」；且它说「属性选择器优先级低于 class」是错的，两者都是 (0,1,0)，同优先级、只看出现顺序。
- **出处**：`THEME-CONTRACT.md` 第四节；`scripts/test-theme-contract.mjs` TC-35 / TC-36；`public/md.js:386-402`（`renderMarkdown` 里的围栏替换，函数名不叫 `fence`）；`src/index.js:1182`；站务记录 2026-11-24

## P-061 代码块 token 类别：渲染器与样式表各自演化，谁都看不见对方少了一类

- **现象**：`highlight()` 只产出 5 类钩子（`tok-k / tok-s / tok-n / tok-f / tok-c`），`style.css` 也只定义 5 条规则（635-639 行），**今天恰好对齐，但没有任何东西保证它明天还对**。第四份材料点出前半段真缺口：渲染器新增第 6 类（比如给正则加 `tok-r`），`style.css` 没规则、主题没变量 → 那个 token 落回继承色，页面正常、HTTP 200、工具不报警。反过来方向同样成立：样式里留着产物永远不产出的 `.tok-x` 是死规则，半年后有人去改它，以为自己改的是颜色。
- **根因**：`TC-35`（结构事实）与 `TC-36`（钩子只有一个名字）都只验**存在**，不验**集合相等**。契约槽位只有 4 个 `--tok-*`，而类别有 5 个 —— 第 5 类（注释）走 `--muted` 而不占槽位，这个事实只活在 `style.css` 一行里，没写进契约。
- **复现**：在 `md.js` 的 `highlight()` 返回处只增不减地插一个 `<span class="tok-r">`（不动其余 5 类），再跑 `node scripts/test-theme-contract.mjs`；或在 `style.css` 末尾加 `.tok-z { color: #f00 }`。两种改法在 P-061 之前都是全绿。
- **断言**：`TC-37` 双向比对 `produced`（真渲染产物里的 `class="tok-*"`）与 `styled`（`style.css` 里的 `.tok-x {`），两个方向的差集都必须为空。**先要求 `produced.size >= 4`** 再比子集 —— 否则「产物 ⊆ 样式」对空集恒成立（P-059 那个形态）。注入验证：插 `tok-r` → 报「渲染器产出了没有样式的 token 类别：tok-r」；加 `.tok-z` → 报「死规则」。
- **边界**：第 5 类注释色绑 `--muted` 而不是独立槽位，是既定取舍（`--tok-c` 走 muted，所以 `P-057` 才要单独验 `--muted` on `--bg-soft`）。想把注释做成第 5 个槽位，得先改契约、八套主题各补一个值 —— 收益不抵成本。
- **出处**：`scripts/test-theme-contract.mjs` TC-37；`public/md.js:45-73`（`highlight()`）；`public/style.css:635-639`；站务记录 2026-11-24

## P-062 主题 CSS 那一侧从来没有反向校验：写一条谁都产不出的选择器，六条断言全绿

- **现象**：在 `edge.css` 写 `.tok-z { color: #f00 }` 或 `.code-badge { … }`，`TC-35/36/37` 全绿（产物侧没变）、`P-043` 绿（查变量不查选择器）、`P-046` 绿（数 `--brand`）、体积断言更绿（还更省）。一条死规则可以静静躺到半年后，等一个人去改它、并且以为自己在改颜色。这是四份材料累计暴露的最后一个盲区：所有校验都在「产物侧」和「变量侧」，没有一个在「主题文件的选择器侧」。
- **根因**：`TC-24/25/26` 都在验「变量写在哪」，`TC-35` 验「产物长什么样」，中间那条「主题选中的类名是否真的存在」没人管。
- **复现**：`printf '\n:root[data-theme="edge"] .code-badge { color: var(--fg); }\n' >> public/theme/edge.css` 后跑测试 —— P-062 之前 37 条全绿。
- **断言**：`TC-38` 建一张**全站类名表**，来源是产出侧（`src/*.js` 的 SSR 模板、`public/md.js`、`public/*.html`、`public/*.js`）的 `class="…"` 字面量，加 `.className = '…'` / `.classList.add('…')` 的动态赋值，然后要求每个主题文件里的类名选择器都在表里。**不用 `style.css` 当基准** —— 那两边可以一起烂，是循环论证。注入验证：往 `edge.css` 加 `.code-badge` → 红「全站没有任何元素产出的类名」。
- **边界**：类名表是字符串采集，不解析 AST。真正的反例是「类名只出现在 CSS 变量名或注释里」被误收 —— 所以它只做**否定判定**（不在表里 = 一定死），不做「在表里 = 一定活」。也不做材料建议的硬编码白名单：实测 `app.js` 的 `btn.className = 'back-top'` 就是动态类，多两条采集正则比维护白名单省，且不会漏。
- **出处**：`scripts/test-theme-contract.mjs` TC-38；`public/app.js:497`；站务记录 2026-11-24

## P-063 「一个 `t()` 只许一条 assert」是本仓库不收的规矩，但材料给的判据本身又是一条假绿

- **现象**：第四份材料提 `TC-38`（元断言）要治「否定断言被前序断言遮蔽」，判据写成 `firstThrow === -1 || firstThrow > lastAssert || countAsserts <= 1`。实测这行**只等价于「每个测试体最多一条 assert」**：`firstThrow` 是首条 assert 的下标、`lastAssert` 是最后一条的下标，多条时 `firstThrow < lastAssert` 恒成立，两个分支同时为假 → 红。于是它会**红掉「两条正面断言」**（无害，本仓库 35 个 `t()` 块里 25 个如此），却对「只有反面断言」放行 —— 与它声称要抓的东西不等价。
- **根因**：把「可观测性」问题写成了「数量」判据。真问题是「一条断言失败会掩盖同一块里后面那条」，它与 assert 的条数无关，只与**先后关系**和**是否互为反面**有关。
- **复现**：把材料那行判据打进 `node -e`，喂四组字符串：`"一条正面"` 通过、`"两条正面"` **红**（无害却判红）、`"正面+反面"` 红（想抓的）、`"只有反面"` 通过 —— 与「否定断言被遮蔽」不等价。
- **断言**：无。本条是纪律不是断言，机械判据实测误报 46/459 个测试块（全仓 `test-*.mjs` 里「反面断言不在首位」的块数），误报率高于收益时断言就该删 —— 与 P-056「正则防得住 A 防不住 B」同一条取舍线。保留的可执行部分在 `TC-36`：反面断言独立成 `t()`，且配正面锚点。
- **边界**：只能靠 review。判断方法不是正则，是问「如果这条红了，我能不能看到那条的结果」。**允许**一个 `t()` 里有多条正面断言（它们不是彼此的否定，通常验同一属性的连续推导，第一条失败就该停下修根因）；**禁止**反面断言与它否定的那条正面同处一个 `t()`。最省的手工判据：把正面那条注释掉，看反面那条还能不能单独跑出结果 —— 不能就是同一个块。
- **出处**：第四份材料「TC-38 元断言」全文；`P-060` 的否定断言拆分；站务记录 2026-11-24

## P-064 契约与消费侧两头都缺对账：一边引用不存在的变量，一边挂着没人读的槽位

- **现象**：`public/style.css` 里写 `color: var(--tok-r)` 而全站没有这个变量 → **整条声明被丢弃**，边框少一圈、颜色退回继承值，不报错、HTTP 200。反方向同样成立：契约里挂着 `--hero-weight`（`style.css` 浅色 `600` / 深色 `700`），实测 **0 处引用** —— 八套主题一个都没定义它，`.page-head h1` 只吃了 `--hero-space`，所以它是一个替「标题字重」这个从没接上的设计意图占位的槽位，白占契约文档一行。
- **根因**：`TC-24/25/26` 只见「主题文件能写什么」，`TC-37` 只见「产物 ↔ 样式表」，中间那条「结构层引用的变量有没有来源」「契约槽位有没有人读」两头都没人管。第五份材料的 `TC-41`（产物 `tok-*` ⊆ 主题覆盖）方向是对的，但那一层已被 `TC-37` + 契约覆盖（`.tok-*` 的颜色变量全是契约槽位），真正空着的是它没说的这两头。
- **复现**：`printf '\n.x-probe { color: var(--tok-r); }\n' >> public/style.css` → TC-39 报「结构层引用了无处可寻的变量」；把 `'--hero-weight',` 加回 `src/theme-contract.js` 的 `CONTRACT_OPTIONAL` → TC-39 报「契约里的槽位没有任何样式引用」。
- **断言**：`TC-39` 双向。正向取 `style.css` 里**不带 fallback** 的 `var(--x)`，要求每个都能解析到「本文件里的定义」或「契约槽位」；带 fallback 的（`var(--border, #e3e5e8)`、`var(--toc-p, 0)`）是有意给默认值，放行。反向取契约 23 个槽位，要求每一个至少被主表或任一主题文件引用过 —— `--brand` / `--on-brand` 只被 `edge` 用，正好当「主题文件真的被读进来了」的锚点。两个方向都先要求「看得见」（定义 ≥15、引用 ≥15、槽位 ≥20），否则「差集为空」对空集恒成立（P-059 那个形态）。
- **边界**：只查 `style.css`，不查 `public/app.js` 里 JS 写进去的内联变量（`--toc-p` 就是运行时由 JS 赋值的，靠 fallback 兜底）。也不判断「槽位是否**该**被消费」——`--brand` 只给主题自己用是设计，不是缺陷，所以判据是「至少一处引用」而不是「主表必须引用」。
- **出处**：`scripts/test-theme-contract.mjs` TC-39；`src/theme-contract.js`；`public/style.css:26 / 1881`（删除的两行）；`THEME-CONTRACT.md` 第二节；站务记录 2026-11-24

## P-065 动态类名是拼出来的，采集器看不见 —— 活选择器被判成死规则

- **现象**：`public/editor.html:731` 写的是 `stateEl.className = 'save-state ' + kind`，`kind` 只取 `'saving'` / `'error'` 两个值。这两个类名在 HTML 与 JS 里都不以字面量出现，于是全站类名表里没有它们：主题为保存中/出错状态写 `.save-state.saving` 时，`TC-38` 会把它判成**死规则**并拦下；反过来主题不写，这两个状态就是没人能覆盖的孤儿。同一形态的还有模板字符串 `classList.add(\`is-${state}\`)`。
- **根因**：类名采集器只能读**字面量**。它在读不到名字时不会红，只会让「全站类名表」安静地少一项 —— 这正是 `P-059` 那个空集恒真在采集侧的翻版。材料给的解法是 `DYNAMIC_PATTERNS = [/^is-/, /^state-/, /^has-/]` 前缀白名单，那等于把「哪些是动态类」变成一条**没人执行的命名纪律**：写成 `is-` 就算，写成 `open-state` 就漏 —— 与它自己反对的名字白名单是同一个病，只是换了维度。
- **复现**：把 `editor.html` 的 `classList.toggle('saving', …)` 改回 `className = 'save-state ' + kind` → `TC-40` 报「动态类名是拼出来的」；把 `app.js` 的 `classList.add('clipped')` 改成 `` classList.add(`clipped-${1}`) `` → 同样报，且括号里带上原文方便定位。
- **断言**：`TC-40` 判**写法**不判名字 —— 三种形态（`classList.*` / `.className =` / `setAttribute('class', …)`）的首个类名参数必须是纯字面量，出现拼接或模板字符串就红，并提示二选一（改成字面量 / 扩展 `scanDynamicClasses`）。配正面锚点：全仓抽到的动态类名总数 ≥10，否则「零处拼接」对「采集器死了」同样成立。另外 `TC-38` 自带**分形态失明锚点**：用一条互不依赖的 `RAW_FORM` 正则数「源码里这种形态出现几次」，与采集器的认领次数比，出现却一次都没认领就红（把 `classList\.` 手滑成 `classLst\.` → 报「源码里 18 处 classList，采集器一处都没认出来」）。
- **边界**：只覆盖上述三种写法。`el.classList.value = tpl`、`el.setAttribute('class', a + b)` 之外的 `outerHTML` 拼接、框架 diff 出来的类名都不在射程内 —— 它们的共同点是「CSS 选择器本来就该写在模板里」，不在主题契约的范围。也不判「这个动态类该不该存在」，只判「它的名字能不能被静态读到」。
- **出处**：`scripts/test-theme-contract.mjs` TC-38 / TC-40；`public/editor.html:568 / 730`；全仓 39 个动态类名（`classList` 78 处 / `.className =` 15 处 / `setAttribute('class')` 0 处，去重后 39 个，全部来自 `public/**` 的客户端脚本与静态页内联脚本，`src/**` 的 SSR 模板里只有 3 个）；站务记录 2026-11-24

## P-066 语法高亮的第 5 类没有槽位，结构层「就近找个变量」凑 —— 三道闸一起放过

- **现象**：`highlight()` 产出 5 类 token（`k` 关键字 / `s` 字符串 / `n` 数字 / `f` 函数 / `c` 注释），契约只有 4 个 `--tok-*` 槽位。第 5 类由 `style.css:636` 的 `.tok-c { color: var(--muted) }` 借用辅助文字色兜底。这条规则同时穿过三道闸：`TC-37` 绿（类别在产物里、也有样式规则）、`P-043` 绿（`--muted` 是契约变量）、`P-046` 绿（不碰 `--brand`）。
- **根因**：所有断言都只看「类别在不在」，没有一个看**颜色从哪来**。真正危险的不是这一次借用（注释色和辅助文字同色是合理的），而是这条缝的形状：槽位数少于产出类别数时，差额由结构层**就近挑一个变量**填上 —— 挑对了没人记得，挑错了没人发现，下次新增第 6 类照旧。这正是「看起来能用」。
- **复现**：把 `.tok-c` 的 `var(--muted)` 改成 `var(--fg-soft)`（仍然是合法契约变量、视觉上也还看得清）→ 三道闸全绿，只有 `TC-41` 报「表说的是 `--muted`，`style.css` 里写的是 `--fg-soft`」。把 `TOK_EXCEPTION` 清空 → 报「既没有 `--tok-c` 槽位，也没进例外表」。给例外表加一个不存在的类别 `r` → 报「渲染器不产出这一类，登记是空头」。
- **断言**：`TC-41` 四方闭环 —— ① 产出的每一类若有 `--tok-x` 槽位，`style.css` 该类的 `color` 必须是 `var(--tok-x)`；② 若没槽位，必须在 `TOK_EXCEPTION`（`src/theme-contract.js`，当前一条 `{ c: '--muted' }`）且 `color` 与表里的值一致；③ 例外表的键必须是真实产出的类别、值必须是契约变量（**不许开空头**，这是它不退化成「随便塞名字的白名单」的那一半）；④ 契约里每个 `--tok-*` 槽位都必须被某一类真的用上（死槽位也红）。先要求 `produced.size >= 4`、`colorOf.size >= 4`，否则四条子集判断对空集恒成立（P-059 形态）。
- **边界**：只认 `style.css` 里 `.tok-x { color: var(--y) }` 这一种写法。主题文件里给 `.tok-*` 改色不在此列 —— 那是主题自己的口味，把注释色改成 `--accent` 是允许的（`--accent` 也是契约变量，仍然要过对比度）。也未覆盖 `font-style` 等其他属性。
- **出处**：`scripts/test-theme-contract.mjs` TC-41；`src/theme-contract.js` 的 `TOK_EXCEPTION`；`public/style.css:634-638`；`public/md.js:45-73`；站务记录 2026-11-24

## P-067 代码块底色与边框只归 `.code-wrap`：pre 自己画一层，横滚时盖住左框

- **现象**：`.code-wrap`（`style.css:573`）承载边框、圆角、底色、`overflow: hidden`，`pre.code-block` 自己 `background: transparent`（586 行）。若有人给 `pre` 补回背景或边框，页面平时看不出来，**只在长代码块横向滚动时**，`pre` 的底色会盖住 wrap 的左框、圆角也会被顶开 —— 需要滚到最右再滚回来才看得到，截图和肉眼巡检都容易漏。
- **根因**：双层结构里「谁负责画框」没有断言。`TC-35` 只验产物结构（`pre.code-block` 存在），`TC-37` 只验 token 类别，样式分工无人管。材料给过一条判据，但**没排除 `@media print`**，直接跑会在打印块上误报：打印纸没有滚动容器，不存在「滚动盖住左框」，而白纸上必须画出边界，所以 `@media print` 里 `border: 1px solid #d6d6d6; background: #fafafa` 是有意写的。
- **复现**：把 586 行的 `background: transparent` 改成 `var(--bg-soft)` → `TC-42` 报「`.md pre.code-block` 设了 `background: var(--bg-soft)`」；另加一条 `.md .code-wrap pre.code-block { background: #fff }` → 同样报。把打印块里的边框加粗成 `2px solid #000` → **不报**（`@media print` 豁免成立）。
- **断言**：`TC-42` 自带一个能识别 `@media` 上下文的极简 CSS 扫描器（逐字符配对大括号，维护 at-rule 栈），只看「最后一个复合选择器是 `pre.code-block`」的规则，要求 `background` ∈ {transparent, none, inherit, unset, initial} 且 `border` 缺省或为 `0`/`none`。必须带 `.code-block` 类：`.friend-apply pre`（表单预览块）不是代码块，不该被这条管。正面锚点是**解析到的规则条数 ≥2**，不是「某条声明还在」—— 后者会把「有人给 pre 加回背景」误报成「解析器坏了」，指向错的根因（这个错误我第一版真的犯了）。
- **边界**：只查 `public/style.css` 与 `public/theme/*.css` 的静态规则，不查 JS 写进去的内联样式。也不管 `>.gutter` 自己的底色（那是行号列，独立背景是有意的，打印块里同样给了 `#fafafa`）。
- **出处**：`scripts/test-theme-contract.mjs` TC-42；`public/style.css:573 / 586 / 2630`（打印块）；站务记录 2026-11-24

## P-068 「源清单无重复」的判据写在已去重的值上，恒真 —— 重复一直真实存在

- **现象**：类名采集的源清单是 `[...new Set(['public/md.js', 'public/app.js', ...src/*.js, ...public/*.{html,js}])]`。`md.js` / `app.js` 既被显式列出、又被 `public/*.js` 通配命中，重复是**结构性**的。要防它，材料给的是 `sourceList.length === new Set(sourceList).size` —— 但 `sourceList` 在这个文件里已经是 Set 展开过的结果，左右两边永远相等。一条 100% 通过的断言，守着一个真实存在的重复。
- **根因**：判据的输入是**它自己要检验的那一步转换的产物**。这和 P-059（空集恒真）、P-063（判据只等价于「每块最多一条」）是同一个病的第三种形态：不是空集、不是等价弱化，而是**同一表达式出现在等式两边**。任何「A 应该覆盖 B」的断言都需要一个与 A、B 都独立的第三计数（`TC-38` 的 `RAW_FORM` 就是），这里连 A 都被提前改写了。
- **复现**：保留未去重的 `CLASS_SOURCES_RAW` 后直接跑 → `TC-43` 报「源清单里重复出现：public/app.js, public/md.js」（第一次跑就是红的，不是构造出来的）；修法是让通配只补漏（剔掉已显式列出的两个文件），`CLASS_SOURCES_RAW` 本身无重复，`Set` 保留作保险。
- **断言**：`TC-43` 遍历原始清单做判重（`seen.has(f)` 而非长度比较），配两条锚点：`src/` 项 ≥20、`public/` 项 ≥8、总数 ≥40 —— 实测 48（src 33 / public 15）。锚点必须存在，否则「清单只剩硬编码两项时无重复」同样成立，而那意味着 SSR 模板整个没被扫。注入验证：显式加一行 `'public/theme.js'` → 报重复；删掉 `src/*.js` 通配 → 报「清单只展开到 15 项（src 0 / public 15）—— 通配失效了」。
- **边界**：只判**完全相同的路径字符串**。`./public/x` 与 `public/x`、`public//x` 这种同文件不同写法不在射程内（当前清单由同一份 `readdirSync` 拼出，不会产生）；也不判「两份内容相同的副本文件」—— 那是复制粘贴的问题，路径判重抓不到。
- **出处**：`scripts/test-theme-contract.mjs` 的 `CLASS_SOURCES_RAW` / TC-43；第七份材料「源清单 app.js 重复」；站务记录 2026-11-24

## P-069 动态类的「SSR 可见率」是 3/39，但这不是缺陷 —— 阈值 30% 会把设计判成 bug

- **现象**：全仓 39 个动态类名里，只有 `on` / `active` / `warn` 三个同时以 `class="…"` 字面量出现在 `src/**` 的 SSR 模板里（`admin-ui.js` / `index.js` / `dashboard.js`），其余 **36 个在任何 HTML 字面量里都不出现**：`public/*.js` 与 `public/*.html` 的内联脚本用 `classList.*` / `className =` 创建它们。静态页 `class="…"` 里能捞到的只有 `on` / `active` 两个，且都在那 3 个之内。可见率 3/39 ≈ 7.7%。
- **根因**：这 36 个里，`read-bar` / `back-top` / `lb`（灯箱）/ `mtoc`（移动目录）/ `copy-link` / `nav-prog` 全是 **JS 建出来的交互增强件**：无 JS 时元素根本不存在，也就不需要样式，更不会产生 CLS（不存在的东西不参与布局）。把它们和「状态样式失效」归成一类，等于要求交互件必须在 HTML 里预先躺一份空壳 —— 那是另一种设计，不是这条站的缺陷。材料拍的 30% 阈值必然红，红的理由却是口径错了。
- **复现**：不需要整页渲染，12 行就够 —— 抽动态类名字，再与「`src/**` 的 `class="…"` 字面量」「`public/**` 的 `class="…"` 字面量」各求一次交集。落盘 `probe-dyn.mjs` 后 `node probe-dyn.mjs`，输出 `动态类 39 个 | SSR 模板可见 3（on active warn） | 静态页可见 2 | 仅 JS 挂载 36`（静态页那 2 个是 `on` / `active`，仍在那 3 个之内）：
  ```js
  import { readdirSync, readFileSync } from 'node:fs';
  const list = (d) => readdirSync(d).filter((f) => /\.(js|html)$/.test(f)).map((f) => `${d}/${f}`);
  const files = [...list('src'), ...list('public')];
  const dyn = new Set(); const add = (s) => s.split(/\s+/).filter(Boolean).forEach((c) => dyn.add(c));
  for (const f of files) {
    const t = readFileSync(f, 'utf8');
    for (const m of t.matchAll(/classList\.(?:add|remove|toggle|replace)\(([^)]*)\)/g)) { const s = m[1].match(/^\s*['"]([^'"]*)['"]/); if (s) add(s[1]); }
    for (const m of t.matchAll(/\.className\s*\+?=\s*['"]([^'"]*)['"]/g)) add(m[1]);
  }
  const lit = (p) => new Set(files.filter((f) => f.startsWith(p))
    .flatMap((f) => [...readFileSync(f, 'utf8').matchAll(/class="([^"]*)"/g)])
    .flatMap((m) => m[1].split(/\s+/)).filter(Boolean));
  const ssr = lit('src/'), html = lit('public/');
  console.log(`动态类 ${dyn.size} | SSR 可见 ${[...dyn].filter((c) => ssr.has(c)).length} | 仅 JS 挂载 ${[...dyn].filter((c) => !ssr.has(c) && !html.has(c)).length}`);
  ```
- **断言**：**不写阈值断言**，这是本轮唯一主动拒绝的一条，理由三条：① 判据要问的是「元素该不该在 SSR 里」，机器只能回答「元素在不在」，把前者写成阈值就是把设计意图编码成拍出来的数字；② 整页渲染也拿不到更多信息 —— `servePostPage` 直出的 HTML 本来就没有 JS 建的元素，`renderPage()` 花两百行 fake 掉 `env.DB`（5 条查询）与 `assetText`（R2），产出的仍然是 3/39，而 fake 层会被任意一条 SQL 改动打断；③ 真要产物级结论，正确工具是无头 Chrome 关 JS 跑一次 `document.querySelectorAll`，那是 `check-live` 的活，不该进 `npm test`。数字钉在这里，比钉在一条永远绿的断言上更有用。
- **边界**：3/39 是**今天**的快照（2026-11-24）。有人把导航或目录改成 SSR 直出，这个数会上升，断言不存在也就不会提示更新 —— 这是主动接受的漂移。另：`classList` 78 处 / `.className =` 15 处是**原始出现次数**，同一个类名在多处 toggle 很常见，不能拿 93 当「动态类个数」。
- **出处**：`scripts/test-theme-contract.mjs` 的 `scanDynamicClasses` / `CLASS_SOURCES`；`src/admin-ui.js` / `src/index.js` / `src/dashboard.js` 的 `class=` 字面量；`public/app.js` 的 `read-bar` / `back-top`；第八份材料「TC-42 动态类 SSR 可见率」；站务记录 2026-11-24

## P-070 例外表只登记「借谁」，不登记「还有谁在用」—— 借的变量影响面 153 处，没人知道

- **现象**：`TOK_EXCEPTION` 写的是 `{ c: '--muted' }`。TC-41 的四方闭环守住了「来源合规」：借用被登记、登记不许乱填、键值不许开空头。但它没回答「这个来源还被谁用着」。实测 `public/style.css` 里 `var(--muted)` 出现 **153 次、158 个选择器**（`color` 143 / `border-color` 5 / `background` 4 / `scrollbar-color` 1）—— 注释色只是这 153 个用户里的一个。有人嫌「辅助文字太淡」去调 `--muted`，注释色跟着变，四道闸全绿。
- **根因**：「值从哪来」和「值被谁依赖」是两个方向。TC-41 只朝上游看（来源是否登记、是否合规），下游（影响面）没有断言。材料提的 `alsoUsedBy: ['.note', '.post-time', '.lead-tag']` 双向对账方向是对的，但清单法在这个变量上不成立：`.post-time` 全站 **0 处**（又是按惯例猜的名字），真实共用方是 158 个选择器 —— 登记 158 行等于每写一行业务 CSS 都要动这份契约文件，而清单长到没人读的时候，「签字」就退化成噪声，和它想防的白名单是同一个终点。
- **复现**：`printf '\n.tc44-probe { color: var(--muted); }\n' >> public/style.css` → TC-44 报「登记 153 处，实际 154 处（+1）」并列出 `color 144 / border-color 5 / background 4 / scrollbar-color 1`。把 `sites` 改成 `200` → 报「-47」；改成 `1` → 报「sites 必须是 ≥2 的整数」（只被借它的那条规则用着，那不叫影响面，叫专属槽位）。
- **断言**：`TC-44` 登记**数字**而不是名单 —— `TOK_EXCEPTION[c] = { var, sites }`，`sites` 必须等于 `style.css` 里 `var(--var)` 的出现次数。数字是算出来的、不是填出来的名字，所以「往清单里塞名字就放行」那条反向洞不存在；报错带按属性的分布，因为「拿 muted 当底色」和「当文字色」是两种性质不同的扩面，前者该改回专属变量。属性名的正则必须要求前面是 `{` 或 `;` —— 第一版漏了这个，`.btn:hover { border-color: var(--muted) }` 里的 `btn` 被当成属性名（`:hover` 提供了冒号），分布里冒出 `btn` / `span` / `md-input`。
- **边界**：只统计 `public/style.css`，**不统计主题文件** —— 主题里用 `--muted` 是本职（那是它该覆盖的槽位），统计进去等于拦正常用法。按字面 `var(--muted)` 计，`color-mix(in srgb, var(--muted) 62%, transparent)` 也算消费点（它确实吃这个值）。不含 `app.js` 运行时写进内联样式的变量。数字会随业务 CSS 增长而频繁变动 —— 这是刻意的摩擦，改一行数字的成本低于「调完 muted 才发现注释色也变了」。
- **出处**：`scripts/test-theme-contract.mjs` TC-44；`src/theme-contract.js` 的 `TOK_EXCEPTION.sites`；`public/style.css` 153 处 `var(--muted)`；第九份材料「四方闭环缺第五方 / alsoUsedBy」；站务记录 2026-11-24

## P-071 判重断言的上游被改坏时，断言自己不会红 —— 它只会继续绿

- **现象**：TC-43 遍历 `CLASS_SOURCES_RAW` 判重复，前提是这份清单**未去重**。只要有人觉得「两个变量名多余」把定义合成 `const CLASS_SOURCES_RAW = [...new Set([...])]`，TC-43 就回到恒真 —— 而且**继续 pass**，因为它遍历的正是那份已经去重的清单。改动只有一行，注释写着「留着，让 TC-43 看得见」，但改的人不会读注释。
- **根因**：断言能守「数据里有没有重复」，守不住「判据自己的输入被改」。这和 P-068 是同一个病的上一层：P-068 是判据的输入被提前转换（在写断言时），P-071 是判据的输入被后来的人转换（在维护时）。文档也挡不住：`THEME-CONTRACT.md` 讲的是「主题怎么写」，源清单是测试脚本的实现细节，写进去没人会在改这一行时去翻。这类只能靠**元断言**——本项目已有先例（`test-timing.mjs` 读自身源码检查 `fn.constructor.name === 'AsyncFunction'`）。
- **复现**：两处替换（`CLASS_SOURCES_RAW = [...new Set([` + 尾部 `])]`、`CLASS_SOURCES = CLASS_SOURCES_RAW`）→ **TC-43 pass、TC-45 FAIL**，报「RAW 里出现了 new Set」与「CLASS_SOURCES 没有去重」；只把 `CLASS_SOURCES` 改成直接引用 `CLASS_SOURCES_RAW` → TC-45 单独报第二条，TC-43 仍绿（它判的是重复，不判去重那步在不在）。
- **断言**：`TC-45` 读自身源码，切出两段定义：`CLASS_SOURCES_RAW` 的片段里不许出现 `new Set`，`CLASS_SOURCES` 的片段里必须有 `new Set(`。两段各配长度锚点（>40 / >20 字符），因为 `indexOf` 返回 `-1` 时切出空串，两个否定判断对空串同样成立 —— 这是 P-059 那个形态的第四次出现。
- **边界**：只认这两处定义的**文本形态**。把清单改成 helper 函数生成（`const CLASS_SOURCES_RAW = collect()`）会让元断言先报「找不到定义」并判红，不会静默变绿 —— 但那时要手工把元断言指到新落点，否则它只能一直红着。不判语义，也无法判「这份清单该包含哪些文件」（那是 TC-43 的长度锚点在做的事）。**这条「找不到就红」的性质后来被证伪了一半**：定位用的是 `indexOf(字面量)`，而字面量在别处也出现过，见 P-073。
- **出处**：`scripts/test-theme-contract.mjs` TC-43 / TC-45；站务记录 2026-11-24

## P-072 CSS 的三层结构用正则解析，同一个根因踩了两次

- **现象**：TC-44 要报「`--muted` 的消费点分布在哪些属性上」，第一版用 `([a-z-]+)\s*:\s*[^;}]*var\(` 扫全文，实测输出是 `color 141 / btn 1 / border-color 2 / title-input 1 / span 1 / md-input 1 / background 2 / tp-item 1 / ava-drop 1 / scrollbar-color 1 / code-block 2` —— `btn` / `span` / `md-input` / `tp-item` 全是被认成属性名的**伪类或选择器片段**，因为 `.btn:hover { border-color: var(--muted) }` 里 `:hover` 提供了一个冒号。反方向的同类错误：想「取最近的上一个选择器」来归属声明，会漏掉嵌套规则与逗号分隔的选择器组。
- **根因**：CSS 是 **at-rule / 选择器 / 声明** 三层嵌套结构，正则只做扁平匹配，看不见层级。把属性名的前置字符收紧到 `{`/`;` 能过这一例，但那是在给正则打补丁 —— 下一个 `.x[title="a:b"]` 或 `@supports` 里再嵌一层，又要打一次。TC-42 早就写好了逐字符配对大括号 + at-rule 栈的扫描器，正确做法是复用它，而不是另写一条更聪明的正则。
- **复现**：退回正则版（把 TC-44 的 `scanCssRules` + `cssDecls` 换回 `matchAll(/([a-z-]+)\s*:\s*[^;}]*var\(/g)`），在 `style.css` 末尾加 `.tc44-probe { color: var(--muted); }` → 分布里立刻混进伪类碎片，总数对但分类不可读。走扫描器版本时同一注入输出 `color 144 / border-color 5 / background 4 / scrollbar-color 1`。
- **断言**：`TC-42` 与 `TC-44` 共用两个模块级函数 —— `scanCssRules(text)` 返回 `[{ at, selector, body }]`（逐字符配对大括号，at 栈只负责记录上下文，不解析媒体条件），`cssDecls(body)` 按 `;` 切声明、首个 `:` 之前为属性名。TC-42 的打印豁免改成判 `rule.at` 里有没有 `print`，不再自己扫 `@media`；TC-44 的分布遍历 `cssDecls`，`actual` 的口径随之明确为「含该变量的**声明条数**」（同一声明写两次算一点，今天 0 处）。锚点：`rules.length > 800`（实测 1119 条），解析器退化到几十条时立刻红。注入验证三条：给 `.md pre.code-block` 加 `background: var(--bg-soft)` → TC-42 报「双层结构回退了」；加一处 muted → TC-44 报 154 且分布 `color 144`；`SITES_CAP` 调成 100 → 报「已超过扩面上限 100」。
- **边界**：`cssDecls` 按 `;` 切，**引号内的分号会切错** —— 已补：加了引号状态机（`"` / `'` / `\` 转义），`content: "a;b: c"` 不再切出 `b` 这种伪属性名。CSS nesting（规则里嵌规则）在 `cssDecls` 里整段跳过，今天没用它；真用了要改成递归 —— 但**不会静默**：TC-46 数源文本的 `{`，嵌套一出现差 1 就红（见 P-074）。`at` 栈只记字符串，不求值媒体条件（`@media (min-width: 900px)` 里的规则在窄屏不生效，这条断言不管那层）。
- **出处**：`scripts/test-theme-contract.mjs` 的 `scanCssRules` / `cssDecls` / TC-42 / TC-44；第九份材料「解析 CSS 一律走括号配对扫描器」；站务记录 2026-11-24

---

## P-073 读自身源码的断言，`indexOf(字面量)` 会搜到自己 —— 报绿时报的是注释，报红时报的原因是假的

- **现象**：TC-45 用 `self.indexOf('const CLASS_SOURCES = ')` 定位定义。两个方向的实测：
  - 把真定义改成 `let CLASS_SOURCES = [...new Set(CLASS_SOURCES_RAW)];`（语义完全不变）→ `indexOf` 命中的是 **TC-43 注释里那句散文**「我是 `const CLASS_SOURCES = [...new Set([...])]`」，从那里切出 345 字符的正文，恰好跨过一个 `new Set(`，`!has` 判据成立 → **45 通过，0 失败**，而元断言该管的定义已经不在它读的那段里。
  - 把 RAW 定义写成 `const CLASS_SOURCES_RAW =\n  [` 时，`indexOf` 命中的是 **TC-45 自己那行** `self.indexOf('const CLASS_SOURCES_RAW = [')` 里的字符串字面量，切出 429 字符（含下一行判据自己的 `new Set`），报出「`CLASS_SOURCES_RAW` 里出现了 `new Set`」—— 红了，但理由与事实无关。
- **根因**：`indexOf(needle)` 的搜索域包含 needle 自身的书写处。读自身源码的断言里，要找的文本同时出现在两处非定义位置：①解释性注释（PITFALLS 和代码注释里为了讲清问题，会把错误写法原样抄一遍）、②断言自己的字符串字面量。更关键的是**长度锚点证明不了这件事** —— 它只证明「切到了东西」，不证明「切到了对的东西」；上面两次分别切到 345 / 429 字符，两个长度检查都轻松通过。
- **复现**：上面两条注入各一行 `node -e`，不需要别的准备。判定「搜索域污染」的最快手法是先打一行 `self.slice(0, at).split('\n').length` 看命中的是第几行，再对照那一行的上下文。
- **断言**：TC-45 的定位改成行首锚定 + 唯一性计数：
  ```js
  const at = (re, label) => { const all = [...self.matchAll(re)];
    assert.equal(all.length, 1, `「const ${label}」在行首出现 ${all.length} 次（应为 1）…`);
    return all[0].index; };
  at(/^const CLASS_SOURCES_RAW\s*=\s*\[/gm, 'CLASS_SOURCES_RAW')
  at(/^const CLASS_SOURCES\s*=/gm, 'CLASS_SOURCES')
  ```
  行首锚定排掉缩进里的散文与引号里的字面量（这两类都顶不到列 0），`matchAll` 计数排掉**顶格写的块注释伪定义**（第三种注入：把同样的定义抄进一段 `/* … */` 且顶格，实测报「在行首出现 2 次」）。三条注入 + 原始威胁（RAW 提前去重）全部按预期红，基线 45 通过。
- **边界**：`\s*=\s*` 允许空格与换行差异，所以 `const CLASS_SOURCES=[...]`、`=\n  [...]` 这类纯排版变化**不红** —— 有意为之：该红的是语义变化，不是格式。反过来说，它仍然只认模块级顶格 `const`：定义搬进 `scripts/lib/*.mjs`、或改成 helper 生成，会先红（报「出现 0 次」）等人手工重指，不会静默变绿 —— 这一点和 P-071 的边界一致。不判「切出来的这段到底是不是那段语义」，那需要 JS 词法分析，超出这个文件的成本。
- **出处**：`scripts/test-theme-contract.mjs` TC-45 的 `at()`；TC-43 注释里那句被误中的伪定义；第十份材料「找不到就红而不是找不到就绿」；站务记录 2026-11-24

---

## P-074 两个消费者各有锚点，共用层一个都没有 —— 丢 31 条规则时两条都绿

- **现象**：TC-42 / TC-44 共用 `scanCssRules`，各自都有锚点，但都是**规模或数值**锚点：TC-42 判 `rules.length > 800`，TC-44 判 `actual !== sites`。实测在 `rules.push` 前加一行 `if (body.length < 16) continue;`（丢掉 31 条）→ 剩 **1088 条**，TC-42 pass（1088 > 800）、TC-44 pass（`--muted` 恰好一条没落在这 31 条里，153 仍是 153）。**两条消费者都没有理由报红，而扫描器已经少算了 2.8% 的样式表。**
  同族第二例：往 `style.css` 追加 `.nest-probe { color: red; & .child { color: blue } }`，源文本多两个 `{`，扫描器只产出一条规则（内层被 `cssDecls` 的「含 `{` 就整段丢」吃掉，内层声明全失），TC-42 / TC-44 依旧绿。
- **根因**：共用基础设施的退化，只能被「恰好踩到它」的那个消费者发现。消费者锚点回答的是「我关心的那部分还在不在」，不是「解析器还对不对」。规模锚点（>800）天生对「少几十条」不敏感，而少几十条正是配对漏层、换行漏切、注释残留的典型振幅。上面两次都是 P-071 同族：**判据守不住自己输入的那一层**，只是这次的输入是两个消费者共享的。
- **复现**：两条各一行注入，都不需要改 `style.css` 之外的东西。判断「谁看见了」只要看 TC-42 / TC-44 / TC-46 三行 —— 前两条绿、后一条红，就是共用层单点退化的特征。
- **断言**：`TC-46` 用**与扫描器完全无关的第三条计数**：数源文本的 `{` 总数，减去 at-rule 自己的 `{`（`@[^{;]*\{`），应当正好等于 `rules.length`（实测 1178 - 59 = 1119）。另加形态判据：每条规则的 `selector` 非空、不含 `{`、不含 `;`（带 `{` = 配对漏层，带 `;` = 上一条的尾巴并进了下一段头）。锚点 `openAll > 500 && atOpen > 10` 证明计数本身没失效，否则两个 0 相减也能恒等。两条注入下只有 TC-46 红，报「扫描器产出 1088 条，源文本独立计数 1178 - 59 = 1119 条」。
- **边界**：`atOpen` 的正则假定 at-rule 头里没有分号（`@import url(x);` 不产 `{`，被正确跳过）；`@font-face` / `@keyframes` 的内层 `0% {` 会被当普通规则计，但两边同时计，差值为 0；写成 `@supports (--x: {)` 这种畸形头会误计。嵌套 at-rule 已实测对齐：往 `@media print` 里再放一层 `@supports` 加一条规则，源文本 `{` +3、at-rule `{` +2、扫描器规则 +1，差仍为 0；单行与多行两种写法都一样。只判「条数对不对」，不判「规则内容对不对」——后者要词法分析，超出这个脚本的成本。顺带：`cssDecls` 补了引号状态机，`content: "a;b: c"` 不再切出 `b` 这个伪属性名（旧切法实测产出 `[["content","\"a"],["b","c\""],["color","var(--muted)"]]`）。
- **出处**：`scripts/test-theme-contract.mjs` 的 TC-46 / `scanCssRules` / `cssDecls`；第十一份材料「共用扫描器的锚点」；站务记录 2026-11-24

---

## P-075 停手条件：判据只要还「先红」就可以停在 review，一旦静默绿就必须再往下加一层

- **现象**：断言链五层，每层都曾静默退化过一次：TC-43 的输入被提前去重后继续绿（P-068 / P-071）；TC-45 的 `indexOf` 搜到注释里的孪生文本后继续绿（P-073）；TC-42 / TC-44 共用的扫描器丢掉 31 条规则后**两条都继续绿**（P-074）。共同症状不是「测试红了查不出原因」，而是「测试全绿、事实已经错了」。每加一层，都是因为下一层用独立计数把上一次静默绿变成了可见的红。
- **根因**：判据守得住的是**它自己输入的那一种形态**，守不住语义等价改写与共用基础设施的局部退化。继续往下自动化是有底的：词法分析能排除注释和字符串字面量，排除不了 `const` → `let`、helper 生成、模块搬家——而这些本来就是合理重构，不该被判红。所以正确行为是「先红、等人手工重指」，而不是「自动适配」。当最外一层已经满足这个行为时，再加一层守它的断言，只会把问题推到更外一层，成本递增、收益递减。
- **复现**：对最外一层做一次「把它守的输入改坏」的注入，看它红不红。现成的两次实证：
  | 层 | 注入 | 结果 | 结论 |
  |---|---|---|---|
  | TC-45 | `const CLASS_SOURCES` 改成 `let`（语义不变） | 旧版 45 通过 0 失败；改成行首锚定 + 唯一计数后报「出现 0 次」 | 旧版静默绿 → 必须加层；新版先红 → 可停 |
  | TC-46 | 扫描器丢掉 body < 16 的 31 条 | TC-42 pass / TC-44 pass / **TC-46 FAIL**（1088 vs 1119） | 两个消费者静默绿 → 必须加层；TC-46 先红 → 可停 |
  命令都是 `node scripts/test-theme-contract.mjs`，注入前先备份、跑完还原。
- **断言**：**不为这条准则再写断言**。它是关于「什么时候停止自动化」的元判据，写成断言就得再写一条守它的断言，直到无限递归。可执行的判定只有人工注入：改坏最外一层的输入 → 它先红即合格，可停在 review；它继续绿即不合格，必须再往下加一层。这条判断本身不漂，所以写在这里；**具体数字与行号会漂，所以不在本条内复述**。
- **边界**：只对**已经做过注入验证**的层成立——没注入过的断言不能声称「它会先红」，那正是 P-073 那次被打脸的地方（我上轮把「找不到就红」当性质夸，实际只是巧合）。停在 review 不等于免检：改了判据输入形态的 PR 仍要人工把落点指回来。反向也成立：如果某层开始静默绿，就不能拿「review 兜底」当理由停手，必须先恢复「先红」再停。
- **出处**：`scripts/test-theme-contract.mjs` TC-43 / TC-45 / TC-46 的注入记录；P-068 / P-071 / P-073 / P-074；第十一份材料「停手条件」；站务记录 2026-11-24

---

---

## P-076 外部真值配置：scope、密钥形状、插入锚点，三处都会让「真值写不进去」

- **现象**：2026-11-25 配 Turnstile 时连续三次卡住，每次表象都不同：① 已有 OAuth token 读 widget 返回 HTTP 403 `Authentication error`，但同一 token 读 worker scripts 是 200 —— 不是权限等级问题，是缺 `challenge-widgets.write` scope；② 设备码授权页点了但 token 一直不回写，日志里 token 端点持续 400，抓 body 是 `authorization_pending`，即浏览器侧交互根本没走到最后一步；③ 拿到真 sitekey `0x4AAAAAAGSeGX0Z2Mj-pELs` 后 setup 脚本报「形状不对」—— CF 真密钥含连字符，旧正则只收 base62。写进去后又踩第四处：umami 的 `--dry` 用例红，因为 vars 插入写死 `R2_PUBLIC_BASE` 当锚，Turnstile 键插到它后面后，再插 UMAMI 两键就丢了 comma，整份配置 JSON 非法。
- **根因**：三类「假设」都没经过实测。scope 假设「wrangler 已登录 = 什么都能做」；授权假设「页面打开了 = 授权完成了」，而 OAuth 设备流只有 token 端点返回 200 才算数；形状假设「密钥都是 base62」，而真值带 `-`；锚点假设「R2_PUBLIC_BASE 永远是 vars 最后一项」，而每加一组配置就多一个后来者。第六处同构（2026-11-25 冒烟）：「写入成功」假设等于「写对了值」——`putSecret` 退出码 0 只证明 wrangler 收了参数，不证明 Worker 侧拿到的和 sink 认的是同一个。修法是在 `putSecret` 后复用同一个 `webhookPayload` 再发一次（冒烟），`--dry` 显式打印跳过； 注入验证三处（平台码闸失效 / 调用点注释掉 / dry 跳过静默）都先红后恢复。**判据不挂在「wrangler 返回 0」这个自己转换的产物上**——和 TC-46 的独立计数同构。边界照写：CF secrets 不可读回，冒烟用的还是本地 `url` 变量，验不到 Worker 实际存的值。第七处同构（同日 Worker 侧真发断言）：「写进去的值」和「Worker 读到的值」之间没有断言串着，写错键名或值被包装都能过冒烟；修法是假 wrangler 捕获真正写入的 name/value，再喂给真 `notifyComment`。四处注入（读错键 / 写错名 / 值被包装 / payload 形状被改）都先红后恢复。**判据落在捕获值上，不落在本地 `url` 变量上**。仍不冒充已验：CF 线上实际存储读不回；**评论落库 → 触发 `notifyComment` 仍是读码结论**——读码确认调用点在提交分支，但没有真提交触发过；Turnstile managed 在自动化浏览器拿不到 token，得有人真点一次验证码、真提交一条评论才算验（P-075 的停手条件：自动化先红就停在 review，不冒充端到端）。第八处同构（同日空值闸门）：「wrangler 报 Success + exit 0」假设等于「值写进去了」——workers-sdk#16193 非 TTY 下空 stdin 也上传空值，而 `preflight` 只看名字、空串也算「已配」，三道闸门全绿而通知静默丢失。修法是把闸门放在 `putSecret` 调用 wrangler **之前**；回打打的是本地 `url`，抓不到空值，写完 secrets 又读不回，没有第二次机会。注入验证：去掉闸门 + 传空值 → 假 wrangler 静默通过、体检报「WEBHOOK_URL 已配」；装回 → die 且不进体检。**判据不挂在 wrangler 的退出码上**。不在生产上用 `printf '' | wrangler secret put` 复现（会清空现役 secret 并触发部署），用假 wrangler 复现同一形状。失败不回滚 secret——回滚会把「地址错」和「sink 抖动」混成一件。第九处同构（同日人工观察脚本）：managed 拿不到 token 是停手条件，不能写自动提交冒充端到端；改为 `scripts/verify-comment-e2e.mjs` 生成唯一 nonce 让真人填进评论，再从两个独立源（D1 公开评论 / sink inbox）各自查同一 nonce。**通知侧判据是 `nonce && '💬 新评论'` 双条件**——只查 nonce 会把冒烟的 🔔 消息读成通知成功（注入去掉形状判据，那条先红）；落库侧要递归 replies（注入去掉递归，那条先红）。判据自检 6/6 已进 `npm test`（纯函数喂固定输入，改坏判据会红）；**人工那一跳不进**——两件事别混，塞进 test 的若是自动提交才是假绿。脚本仍不改变「未验」结论——要有人真点一次验证码并跑脚本命中才算。
- **复现**：`node scripts/test-setup.mjs`。注入验证七次：冒烟三条（把 `code !== 0` 改成 `false`；注释掉 `await smokeWebhook(url)`；删掉 dry 跳过打印）；Worker 真发四条（`env.WEBHOOK_URL` 改成 `env.WEBHOOK`；`putSecret('WEBHOOK_URL')` 改成 `WEBHOOK`；写入值包一层 `JSON.stringify`；`💬 新评论` 去掉 emoji）。每条都先红、跑完还原。此前还有两次（形状正则、 vars 锚点），同一套办法。
- **断言**：11/11。新增第四条「Worker 侧真发」：判据是假 wrangler 捕获的 name/value 与本地 url 一致、`notifyComment` 真代码让 mock 命中数 +1、sink 收到完整 💬 payload。原有三条冒烟判据是 exit 1 + 文案 + 两次 mock 命中 / `--dry` 显式跳过并写明原因 / 调用点行首锚定唯一计数；「带连字符的密钥形状」判据是「没停在形状校验、走到 siteverify 并报 SECRET 无效」；`--dry` 原用例守「不落盘」+ JSON 合法性。
- **边界**：OAuth token 现在含 `challenge-widgets.write`，但设备码/回调流程仍可能因为代理或浏览器交互半成品静默失败——判据只有 `whoami` 里出现该 scope 或 token 端点 200，不看「页面显示已授权」。密钥形状放行 `-`/`_` 后，占位符拦截仍在更前面，不受影响。第五处同构：把「本地 Worker 的 URL」写成常量——`npm run check` 没起服务就调 `check:dom`，必然 `fetch failed`。处置是在聚合命令里换成显式跳过说明（`scripts/check-dom-note.mjs`），独立命令与 CI 的 BASE 覆盖保留；部署前置本来就不含它，不会被挡。真·未验留痕，不是消除检查。
- **出处**：`scripts/setup.mjs` / `scripts/test-setup.mjs`；README 6.1；DEPLOY 换主域表；站务记录 2026-11-25

---

## P-077 界面层把故障渲染成最健康的状态（负 age →「刚刚」、sv-time 双重包裹）

- **现象**：两条都发生在渲染层，都不报错、不红、状态码 200，只表现为「有点怪」。① 库里 `notified_at` 是未来时刻（写入端拿本地时间当 UTC 存、或时钟漂移）时，`age` 为负，落进 `mins < 1` 分支，新鲜度显示成 **「刚刚」** —— 一个口径错的数据被渲染成最健康的状态，比报错更难查。② `notifyCell` 里 `fresh()` 的返回值已经自带 `<span class="sv-time">`，调用方又包了一层，字号与颜色叠两遍；HTML 合法、页面照常 200。
- **根因**：`fresh()` 只按「age 越小越新」单向假设写了分支，没给负值定义语义；`fresh()` 自带外壳这条契约只存在于注释里，调用方多包一层在本层无副作用。两者都属于「无异常路径」：不抛、不记日志、不进任何统计 —— **和 HTTP 200 里塞 `errcode 93000` 是同一种形态，只是搬到了界面层**。补一句来路：`Math.max(0, …)` 与负 age 分支这两处，原型里有、第一版落地时抄漏了 —— 抄一遍不等于接上了，得有断言在旁边盯着。
- **复现**：`UPDATE comments SET notified_at = datetime('now','+10 minutes')` → 评论页该行显示「刚刚」（本地 2026-11-26 实测，修复前）；把 `notifyCell` 的 `${fresh(...)}` 外面再套一层 `<span class="sv-time">` → 页面仍 200，只有肉眼看出字号变大。
- **断言**：`npm test` → `test-admin-atoms.mjs`：A-07（未来时刻必须落 `sv-pill warn` + 「时间异常」，且不得出现「刚刚」）、A-18（`fresh()` 返回值以 `<span class="sv-time"` 开头，且页面对 `<span class="sv-time">${fresh(` 的行首锚定计数为 0）。注入：删掉 `if (age < -60e3)` 分支 → A-07 红；把 `when` 改成包一层 → A-18 红；两次都先红后恢复。
- **边界**：负 age 阈值 60s，容忍正常时钟漂移；1 分钟内的偏差仍显示「刚刚」，那是噪声，不是这条要防的东西。A-18 只拦 `sv-time` 这一种外壳，挡不住「包一个别的 span 再写样式」——那属于样式回归，归 `test-contrast` / 视觉检查，不在这里加正则。
- **出处**：`src/admin-ui.js` 的 `fresh()`、`src/admin-pages.js` 的 `notifyCell()`；本地真发验证 2026-11-26（评论 id 55 正常显示「1 分钟前」，构造的未来行报「时间异常」）

---

## P-078 待办条的死法不是算错，是永远显示同一个数字

- **现象**：`todoBar` 少一个 `Math.max(0, …)`，查询异常回 `-1` 时，5 条待办被一个错误数字拉成「今天没有待办」—— 界面看起来比平时还干净；`notifyFail` 用全表 `COUNT` 统计，三周前、已无法补救的失败永久占着「今天要做的 N 件」。两种都不断言、不报错，只是数字不变；几天后打开后台，人就不看这一行了。
- **根因**：待办条的全部价值在「数字会变」，两处实现都在消灭变化。一处是**数值域没定义**：`COUNT` 出错时可能回负值，没人约定它该怎么显示，于是它直接参与求和；另一处是**时间域没定义**：评论通知没有重发机制，历史失败永远不可行动，把它算进「今天」等于给待办条挂一条永远做不完的项。修法是承认边界：负值钳到 0、失败只数近 7 天 ——「超过这个窗口的事，界面不再替你记」，但不删数据，评论页四态里仍可见。
- **复现**：`todoBar([{label:'A',v:5},{label:'B',v:-99}])` → 修复前输出「今天没有待办」；本地插一条 `notified_at = datetime('now','-30 days')` 的 `fail` 行 → 待办条「通知失败」永久 +1。2026-11-26 实测：全表 3 条 fail、其中 1 条 30 天前，待办条显示 **2**。
- **断言**：`npm test` → `test-admin-atoms.mjs`：A-14（`[{v:5},{v:-99}]` 必须求和为 5）、A-19（窗口必须落在 `admin-ui.js` 的 `navCounts()` 里、`dashboard.js` 必须走 `navCounts(db)` 不许另起一条查询、7 天窗口全仓只能有一处定义），配合 A-12 / A-13（零也列出来 / 全零说「今天没有待办」）。注入：去掉 `Math.max` → A-14 红；去掉 7 天窗口 → A-19 红。
- **边界**：7 天是产品口径，不是技术常量 —— 改窗口只改一处查询，但改了就要重跑一次概览页看数字是否还在合理区间。钳位只处理负值，不处理「大得离谱」的值；后者需要对账（`check:live` 那套三方相等），不塞进渲染层。窗口外的失败依旧计入评论页汇总的「失败 N」，两处口径不同是刻意的：一个回答「今天要不要动手」，一个回答「历史上失败过几次」。
- **出处**：`src/admin-ui.js` 的 `todoBar()`、`src/dashboard.js` 的 `notifyFail` 查询；本地真发 + 边界样本验证 2026-11-26

## P-079 改完样式没生效，页面不会报错

- **现象**：给侧栏徽章写了 `.admin-nav .sv-pill{font-size:11px;padding:1px 7px}`，文件里有这条规则、CSS 预算通过、断言全绿，浏览器里 padding 和字号一点没变（徽章宽 27px，应该是 21px）；`a.on .sv-pill{background:0 0}` 写了却不清底色，高亮项上的徽章仍是一块琥珀。同一轮还抓到另一处：评论页传 `active: 'comments'`，而导航配置里的 key 是 `'cmts'` —— 那一项在评论页永远不高亮，可评论页本来就在评论管理里，没人会觉得缺了什么。
- **根因**：两处都是「源码里写了 ≠ 渲染后生效」。CSS 那处是两件小事叠加：`.stat-page .sv-pill` 的同名属性（padding / 字号）比裸 `.admin-nav .sv-pill` 特异性高，直接压掉；`background: 0 0` 的简写只设了 position，**不重置 background-color**。`active` 那处是两份字符串各自演化 —— 导航配置一份 key、页面传另一份字面量，中间没有交叉校验，改错了连 TypeScript 都不会吭声。
- **复现**：改完 CSS 量 `document.querySelector('#nav-cmts .sv-pill').getBoundingClientRect().width` —— 修复前 27、修复后 21；`active:'comments'` 时抓 `/admin/comments` 的 `#nav-cmts`，class 里没有 `on`。两种都不抛错、不影响状态码、CI 全绿。
- **断言**：`test-admin-nav.mjs` N-09（扫 `src/*.js` 里所有 `active:` 值，必须在 `ADMIN_NAV` 的 key 集合里；`history` 进白名单因为它没有菜单项）、N-04（tone 白名单：把配置值直接拼 class 就是注入面）、N-05（0 / 负 / null 不渲染徽章）、N-07（带 `window` 的计数名字必须带窗口后缀）、N-08（侧栏容器只由 `renderAdminNav` 产出，除 admin-ui.js 外命中 0 次 + admin-ui.js 恰好 1 次，两个独立计数防空集恒真）。**CSS 生效与否故意不进断言** —— 写一条「文件里有没有这行」的判据，测的是源码不是渲染，那是假绿；这一条只能靠渲染后量一次 computed style。
- **边界**：能变成结构不变量的（active key、tone 白名单、窗口后缀、容器唯一来源）必须写成断言；只能在浏览器里算的（特异性、简写语义、布局）不进断言，改成一次性实测并记录数值（pillW 27→21）。别为了「都有断言」去写读自身源码的伪判据 —— 那比没有断言更坏，因为它会绿。
- **出处**：`public/style.css` 的侧栏徽章两条规则、`src/admin-pages.js` 的 `active: 'cmts'`；2026-11-26 落地侧栏徽章时实测

---

## P-080 静态副本不跟配置漂移，而断言只扫了 src/

- **现象**：`public/editor.html:31` 有一份手写的 `<nav class="admin-nav">`，结构与 `ADMIN_NAV` 相同但不派生。给导航加一项、改一个 key、加一个 `badge`，编辑器面板的侧栏**一动不动**；后台其他页跟着变，只有它不变。上一轮靠临时脚本（`.tmp-nav-gen.mjs`，用完删）重建过一次，之后没再变过 —— 看起来「已经对齐」。
- **根因**：N-08 的判据是「`src/` 内手写 `<nav class="admin-nav"` 为 0 处、`admin-ui.js` 恰好 1 处」，`public/` 不在搜索域里。于是「src 内 0 处」被读成「全局收成一处」—— 两个命题不等价，中间那一份正好在搜索域外。这不等于侧栏散了（同一轮按 `sv-nav` 这类假符号 grep 得到零命中，也不能读成「散了」），它是「唯一事实源在 src，另有一份只读快照在 public，且没有同步机制」。
- **复现**：在 `ADMIN_NAV` 里给 `cmts` 加 `badge: 'pendingComments'`，然后对比 `/admin/comments` 与 `/editor?panel=posts` 的侧栏：前者出现琥珀数字，后者永远没有（静态 HTML 拿不到 counts）。再删一项：前者少一行，后者仍在。
- **断言**：**无，已知未自动化。** 因为 `test-admin-nav.mjs` N-08 明确只覆盖 `src/`；断言「public 里这一份与 ADMIN_NAV 一致」等于在源码层比对两份字符串，抓不到「运行时该有徽章却没有」。这一条进 WARN 清单是预期的（对账脚本把「文档有条目、脚本未引用」标 WARN，不卡 CI）。
- **边界**：要真自动化只有两条路，都动架构而非补判据 —— ① 构建期从 `ADMIN_NAV` 生成 editor.html 的 nav 段（本仓库无构建步骤，加一个就是引入构建）；② 运行时只读 API + 前端 fetch 渲染（新增攻击面与一次 RTT，且要让 editor 页在未登录/无 JS 时降级）。在不做这两件事之前，正确说法是「editor 侧栏是快照，不是派生」；别把「上次人工跑脚本重建过」当成「已经对齐」。
- **出处**：`public/editor.html:31`、`scripts/test-admin-nav.mjs` 的 N-08；2026-11-26 上线后复查侧栏覆盖范围时确认

## P-081 窗口定义在查询里，名字却还停在「全量」

- **现象**：待办条第三格写「通知失败」，点进去是「近 7 天」的数字 —— 它取自 `nav.notifyFail7d`，本来就有窗口。名字没跟上，读者只能当成历史累计，于是每天看见同一个数字也不觉得该动手。同一形状还有反过来的：某个数字是全量，名字却带「24h」，人以为它只数今天。两种都不报错、不 500，只是**让人按错误的口径理解一个正确的数字**。
- **根因**：口径定义在查询层（`navCounts` 的 `-7 days`），展示名在另一个地方各自演化（`todos` 数组、`BADGE_SOURCE.label`）。一份数据两三个消费者，每个都自己起名，中间没有任何地方要求「名字必须体现口径」。这是 P-078 的细一半：P-078 是**时间域没定义**（全表统计），这条是**时间域定义了但不可见**。修 P-078 只保证数字对，不保证名字对，所以它能原地复发。
- **复现**：把 `src/dashboard.js` 的 `TODOS` 里 `notifyFail` 改回 `label: '通知失败'`、保留 `window: '7d'` → `npm test` 红在「名字「通知失败」里没有这个窗口（可写 7d / 7 天）」。反向：给它 `window: null` 但不写 `total` → 红在「是全量计数，必须用 total 写明它是什么全量」。
- **断言**：`npm test` → `test-admin-nav.mjs` N-11（N-07 的通用版）。规则双出口、`window` 键不许缺：非 null → 名字必须含该窗口（`7d` / `7 天` 由显式映射表给出，不是「含数字就算」）；null → 必须有 `total` 说明且名字不得含窗口字样。徽章的「名字」取 key、待办条取 label（混用会让 badge 那条恒真，它的 label 是中文自然语言）。**空转防护按来源分别查**：待办条全变全量而徽章仍带窗口时，合并计数照样 ≥1，待办条那半就成空转 —— 空集被另一半掩盖。四处注入各自只红目标分支：A 名字去窗口、B 删 `total`、C 删 `window` 键、D 两侧各自全变全量。
- **边界**：判据只验「名字与声明一致」，验不了读者真懂 —— 写「7 天内通知失败」而实际是 30 天窗口，只要声明也写 30d 就不会红，那靠 review。`total` 说明 ≥6 字只防「忘了写」，挡不住敷衍。`SPAM_MIN_SCORE` 式的「改阈值不改规则」原则在这里同样适用：口径变了先改声明，别把断言放宽。
- **出处**：`src/dashboard.js` 的 `TODOS`、`src/admin-ui.js` 的 `BADGE_SOURCE`；2026-11-26 把 N-07 扩成通用规则时，新断言第一次跑就抓到 `notifyFail` 这一处

---

## P-082 半条规则：同一条链路上两处判据不一致，读起来却像刻意设计

- **现象**：发评论时的首次投递不区分身份（管理员发的也推），cron 补推的查询却多带一个 `is_admin` 过滤。结果是管理员自己发的评论第一次投递失败后再没有重试，访客的能重试约 6 次。不报错、不改状态码、CI 全绿 —— 失败只表现为「群里少一条消息」，而少一条消息和「本来就没发」在界面上长得一样。
- **根因**：同一个判断（要不要推送）写在两条路径上，没有任何地方要求它们一致。更麻烦的是过滤条件落在 SQL 的 `WHERE` 里，读起来像**刻意排除**（「管理员不需要自己的通知」），实际只是漏了 —— 在形态上，「省略」与「设计」长得一模一样，所以它不会被当成缺陷读出来。同一族还有 P-077（没生效渲染成生效）、P-081（名字与口径不一致）：共同点是**没有任何东西会红**。
- **复现**：把 `is_admin` 条件加回 `src/cron.js` 的补推查询 → `npm test` 红在 SW-17「不得按 is_admin 过滤」与 SW-18「管理员那条没被补推」。删掉 `created_at >= datetime('now','-6 hours')` → 红 SW-16 + SW-19；删掉 `LIMIT 10` → 红 SW-16 + SW-20。
- **断言**：`test-comment-sweep.mjs` SW-16..SW-20，分两层。**结构层**（SW-16 / SW-17）断言真正下发的 SQL 文本：必须有 `created_at >=` 下界（且必须写成相对 `datetime('now','-Nh')`，固定日期会在某天悄悄变成「什么都补」）、必须有 `LIMIT n` 且 n ≤ 50、不得出现 `is_admin`。**行为层**（SW-18..SW-20）把同一句 SQL 丢进 `node:sqlite` 内存库真跑：管理员那条要进队列、7 小时前 / 冷却中 / 刚发出 2 分钟内的都不补、12 条候选只捞 10 条。只有结构层会漏掉「字符串对但语义错」，只有行为层会漏掉「语义对但换了个写法」，所以两层都留。
- **边界**：SW-17 只认 SQL 里没有 `is_admin`，认不出「在 JS 里又过滤了一次」—— 后者由 SW-18 兜（它看结果集，不看字符串）。反过来 SW-18 也只能覆盖当前这条查询的形状。真正防复发的是「同一件事只有一个判据来源」，本仓库还没做到（首次投递在 `api.js`、补推在 `cron.js`），所以只能靠这两层钉住。`node:sqlite` 的夹具必须手动跟上真实表结构：第一版少了 `parent_id`，垃圾那条子查询直接报 `no such column` —— 夹具缺列会伪装成代码 bug。
- **出处**：`src/cron.js` 的 `sweepComments` ① 补推、`src/api.js` 评论落库后的首次投递；2026-11-26 去掉补推里的 `is_admin` 过滤时确认

---

## P-083 进程根本没起来，报错却指向 SQL

- **现象**：脚本里 `execFileSync('npx', ['wrangler', 'd1', 'execute', …])` 在 Windows 上直接抛 `spawnSync npx ENOENT`；退一步改成 `shell: true` 再把整条命令拼成字符串，带空格的 SQL 又被 shell 拆成十几个参数（`--command` 只吃到第一个词），wrangler 回一段 `near "AND": syntax error`。两种失败都会被读成「SQL 写错了」。
- **根因**：Windows 上 `npx` 是 `npx.cmd`，`.cmd` 由 `cmd.exe` 解释，而 node 的 `spawn` 只认 PE 可执行文件 —— **进程根本没起来**，错误文案里却只有 `spawnSync`，没有一个字说「你的命令没跑」。`shell: true` 那条更远：故障在参数边界（一个 argv 被切成十几个），却由最下游的 SQL 解析器报出来，**报错指向错误的一端**。与 P-077 / P-082 同族：失败被翻译成一个能自圆其说的形状，于是修的人一直在错的地方改。
- **复现**：`node -e "require('node:child_process').execFileSync('npx',['-v'])"` → `ENOENT`；任何把带空格 SQL 拼进 `shell: true` 命令串的写法 → wrangler 报 SQL 语法错而不是参数个数错。旧探针（临时脚本）两次都栽在这里。
- **断言**：运行时报错没有断言能提前抓，这一条靠**单一入口**约束代替断言 —— **调用 wrangler 跑 D1 查询的唯一入口是 `scripts/lib/d1.mjs`，新增脚本不许内联 `spawn` / `execFileSync`**。那个模块用 `process.execPath` + `require.resolve('wrangler/package.json')` 推出的 `wrangler.js` 绝对路径，shell 全程不参与；`sqlStr()` 统一转义，不手拼引号。`comment-probe.mjs` 已走它 —— 而 `grep -l "lib/d1.mjs" scripts/*.mjs` 只命中一个文件，本身就是「这条约束还没普及」的证据。
- **边界**：这条只覆盖 D1 查询。存量 **16 个脚本**里仍能 grep 到 wrangler（多数是 `deploy` / `secret put` / `d1 export`，`lib/d1.mjs` 没有对应封装），属**已知的第二份事实源**。按各自下次动到来迁，别单开一轮：每个脚本都带自己的幂等 UPDATE 逻辑，一次迁四个等于一次改四件事。真到那一步，判据是「同一个脚本改完，它自己的行为断言仍然全绿」，不是「全仓零 `execFileSync`」。
- **出处**：`scripts/lib/d1.mjs` 头部注释（2026-11-26 抽公共入口时写下）；此前 `backfill-html` / `make-variants` / `gen-cards` / `setup` 各留过一段同义注释，四份互相独立

---

## P-084 断言测在编码之后，等于测了另一层

- **现象**：媒体页的 XSS 断言原本这样写 —— 用 key `x"><img src=x onerror=alert(1)>.png`，断言渲染结果里不出现 `"><img src=x`。把文件名那一处的 `esc()` 删掉，断言**仍然是绿的**。
- **根因**：`<img src>` 的值先过 `encodeURIComponent`（逐段编码），`"` 早就是 `%22`，引号永远闭合不了属性。断言测的是编码那层的效果，不是 `esc()` 那层的效果 —— 与「判据的输入是它自己要检验那步转换的产物」同族（P-075 的假绿形态③）。`esc()` 真正独当一面的是**文本节点**：文件名进 `<strong>` 时没有任何编码兜底。
  **选测点之前先问一句：把这一层防线删掉，这个测点会变吗？不变就说明测点选错了层。**（删 `esc` 而断言照绿，就是这一问的答案。）
- **复现**：去掉 `<strong class="adm-fr-name">${esc(...)}</strong>` 里的 `esc`，旧断言照绿；把同一个恶意 key 放进文本节点，去掉 `esc` 后 `<img src=x onerror=...>` 原样出现在页面里。
- **断言**：`scripts/test-media.mjs` M-04 改测文本节点 —— `! /<img src=x onerror/` 且 `includes('&lt;img src=x onerror=alert(1)&gt;')`。注入（删 `esc`）→ 红；恢复 → 绿。同一轮的 M-01（删变体过滤）也做过同样的先红后绿。
- **边界**：只覆盖文本节点的转义；属性值走的是编码，这条不为它背书。另外文件名用 `split('/').pop()` 取 basename —— key 里含 `/` 时（例如 `x<script>alert(1)</script>.png`）会切到 `script>.png` 那一段。正常上传的 key 结构固定，不算 bug，但**测试数据别用带 `/` 的恶意 key**，否则测的是切段逻辑，不是转义。
- **出处**：`scripts/test-media.mjs` M-04（2026-11-27 媒体页落地时）

---

## P-085 换主域只改 SITE_ORIGIN，等于只迁移了一半

- **现象**：全站 URL 口径已经统一到新域 —— canonical、`og:url`、sitemap 53 条 `<loc>`、robots 的 `Sitemap:`、RSS 的 channel link 与 guid 全是 `miu.sryze.cc`；但旧域 `exia.de5.net` 仍然 **200 并提供同一份全站内容**（首页 38441B 对 38441B，逐行比对只差一行 Analytics beacon token，说明两个域名是两个独立 CF zone，各自在跑统计）。站内一切"正确"，所以任何只查站内产物的检查都发现不了。
- **根因**：`SITE_ORIGIN` 只决定**输出**里写哪个域名，不决定**接受**哪个 host。旧域还绑着同一个 Worker，请求照样进来、照样渲染、照样进边缘缓存（缓存键是完整 URL，两个域名两套副本，`bust` 只清得掉一套）。四份账因此同时出错：同一页面被两个域名各抓一遍（抓取配额翻倍）、两个 zone 各算一份访问统计（来源无法合计）、指向旧域的外链只能靠 canonical 归并（比 301 弱一档）、从旧域进来点任意内链又跳到新域（半个跳转）。
- **复现**：`curl -sI https://旧域/ | head -1` → `200`。判据看状态码和 `Location`，**不看"能不能打开"** —— 能打开正是 bug 本身。换成旧域的 `/p/<slug>?utm=x` 也必须给 301 且 query 原样保留。
- **断言**：`scripts/test-host-redirect.mjs` U-01..U-10（跳/不跳、301 vs 308、query 保留、本地放行、`SITE_ORIGIN` 未配与配错都不动作）；线上 `check-live.mjs` 第 17 段查旧域 301/308 与每类页面正好一条 RSS 声明。注入三处各自只红自己那一对：删本地放行 → 只 U-06 红；301 改 302 → U-01/U-05/U-09 红；不回 query → U-02/U-03 红。
- **边界**：Worker 侧 301 每次旧域请求都要唤起一次 Worker（计费、有 CPU 开销）；换成 CF Redirect Rule 更便宜，但那是面板状态、进不了版本库 —— 与 HTTPS 强跳同一取舍。两边都上也不冲突：规则先命中，代码成为兜底。另外 `*.workers.dev` 预览域也会被跳走，`wrangler versions upload` 的预览验证需要带 `SITE_ORIGIN` 覆盖。
- **出处**：`src/utils.js` 的 `hostRedirect()`（规则本体）、`src/index.js` 的 `handleFetch()`（发响应，位置在 HTTPS 之后、缓存之前、路径规范化之前）

---

## P-086 判据的正则被更宽的同类词命中：`/serif/i` 匹配 `sans-serif`

- **现象**：给「基准 `--serif` 必须是衬线栈」写断言，用 `/Iowan|Palatino|Georgia|Songti|Noto Serif|serif/i` 判。把基准那一行改成 `"PingFang SC", "Microsoft YaHei", sans-serif` 做注入——**四条断言全绿**。断言声称守的是衬线，实际守的只是「这个字符串里出现过 serif 这六个字母」。
- **根因**：`sans-serif` 包含 `serif`。用通用字体族名当判据，等于把「反面的名字」也算成正面证据。同族的还有 `\b` 写在中文边界上不生效、`_` 没进字符类、`indexOf` 命中注释里的示例——都是「判据的匹配面比它自称的宽」。
- **复现**：把 `public/style.css` 基准 `:root` 的 `--serif` 换成 sans 栈，跑 `node scripts/test-typography.mjs`。修好前 4/4 绿，修好后 T-04 红并打出实际值。
- **断言**：`scripts/test-typography.mjs` T-04 改成两条并存——必须点名一个具体衬线族（`Iowan|Palatino|Georgia|Songti|"Noto Serif"`）**且** 不得出现 `sans-serif`。另一条更根本的纪律：**判据里不写能被反面值命中的词**，写具体族名，不写通用类名。
- **边界**：这条只管源码层（有人把正文改成 `font-family: var(--serif)` 会被 T-02 抓到）。主题层把 `--serif` 指向 sans（anzhiyu 就是这么做的）是**设计选择，不判红**——所以 T-04 只看基准 `:root`，不看 `:root[data-theme=...]`。真要判「渲染后标题是不是衬线」，得读计算样式，那层在截图里看，不在这个脚本里冒充。
- **出处**：`scripts/test-typography.mjs`（T-01 正文宽 680–740、T-02 正文零处衬线、T-03 落点白名单、T-04 基准衬线栈）

---

## P-087 默认主题换皮，会把「默认主题存在」这条判据的前提整个反转

- **现象**：把 `wrangler.jsonc` 的 `SITE_THEME` 从 `anzhiyu` 换成 `paper` 之后，主题契约测试两条红：TC-05 报「style.css 里出现了非默认主题 anzhiyu 的规则（46 处）」，TC-06 报「主表里找不到默认主题 paper 的规则」。TC-05 是对的——那 45 条规则确实该随默认主题一起下架；TC-06 是错的——paper 的规则就在主表最上面的裸 `:root` 里，只是它没有 `[data-theme="paper"]` 这个名字。
- **根因**：TC-06 写的是 `ruleCount(css, 'paper') > 0`，把「默认主题存在」等价成了「有一个带 `[data-theme]` 前缀的块」。默认主题原来恰好是块形态（anzhiyu），所以这条隐式前提从没被检验过；换成裸 `:root` 形态（paper）后，正确结构被判成坏。同类判据都吃这一刀：只要它把「某个东西存在」写成「某种实现形态的特征」，换形态时要么误报，要么改成 `||` 之后恒真。
- **复现**：`wrangler.jsonc` 里 `SITE_THEME: "anzhiyu"` 改 `"paper"`，`node scripts/test-theme-contract.mjs`。修前 TC-06 红，修后 TC-05 仍然红到 `INLINE_THEMES` 与主表规则一起清干净为止——两条红里只有一条是真问题，这正是坑：**报错文本会把人指向错误的方向**。
- **断言**：TC-06 的下限改成 `n > 0 || (INLINE_THEMES.includes(DEFAULT_THEME) && bareRoot)`，`bareRoot = /:root\s*\{[^}]*--bg:/`，把「存在」挂到「兜底底色存在」这个独立事实上；上限 `n <= 100` 不动。`INLINE_THEMES` 从 `['paper','anzhiyu']` 收到 `['paper']`，`assets.gen.js` 的 `THEME_BG` 由 `build:sri` 重生成（anzhiyu 那条自动消失）。
- **边界**：这条只管「默认主题是块还是裸 `:root`」。第三种形态（既无块也无裸 `:root`）由 TC-01 先红。另外 `build:sri` 之后必须重启 dev server —— 旧进程继续下发旧哈希，浏览器按 `integrity` 拦掉新 CSS，症状是「页面完全没样式」，别当成 CSS 写坏了查。
- **出处**：`scripts/test-theme-contract.mjs`（TC-05 / TC-06）、`src/theme-contract.js`（`INLINE_THEMES`）

---

## P-088 同一个视觉问题有两份实现，改掉带主题前缀的那份等于没改

- **现象**：视觉评审列了「首页双列」「标签五色轮换」要删。照字面去 anzhiyu 层删——双列的 grid 在 `@media (min-width: 1180px)` 里，选择器是 `main.wrap.home .post-list`，**没有 `[data-theme]` 前缀**，注释却写着「只放宽首页」。它写在 anzhiyu 段落中间，所以读代码的人默认它只属于 anzhiyu；实际八套主题全中。标签也一样：anzhiyu 层是 `nth-child(5n+2..5n+5)` 四色，基准层还有一份 `.tag.tw-t0..t9` 十色——**问题的主份在基准层**。
- **根因**：主题相关的样式只有一半带前缀。带前缀的那半在 review 时看得见（`grep anzhiyu` 能搜到），不带前缀的那半是隐形的——它在 anzhiyu 段落里，但 CSS 不看段落上下文。于是「在 anzhiyu 层删掉六项」这个动作在语法上完成了，在效果上一项没删。
- **复现**：`grep -n "main.wrap.home" public/style.css`，看它在哪个注释块下、有没有 `[data-theme]` 前缀。切换主题到 ink，宽屏下首页仍是双列——这就是泄漏的证据。
- **断言**：删双列时把整段（grid、`> :not(.post-card)`、`.thumb` 的 176 尺寸）一起删，不留半段；标签侧把基准层十色 + 暗色十档 + 5px 圆点 + `::before` 全部删掉，然后**反向**断言 `!/--tw\s*:/.test(css)` 与 `!/\.tag\[class\*="tw-t"\]/.test(css)`（`scripts/test-ux-l3.mjs`），注入任何一处都会红。正向断言「十档色值齐全」这一刻起必须翻面，否则它守的就是已经删掉的东西。
- **边界**：反向断言只能证明「没有 `--tw` 定义」，不能证明「标签云看起来是单色」——配色若改由行内 style 注入，这条抓不到。渲染层靠灰度截图看（`scripts/shots.mjs` 每张图额外输出 `-gray.png`）。
- **出处**：`public/style.css`（`.post-list` 双列段已删、`.tag.tw-t*` 已删）、`scripts/test-ux-l3.mjs`（标签单色反向断言）、`scripts/shots.mjs`（灰度截图）

---

## P-089 按「这块没有」的清单施工前，先 grep 一遍现状，否则会造出第二份

- **现象**：视觉评审给出七条，其中第 6 条写「现在线上 `style.css` 里没有 print 段，等于打印出来是米白底 + 阴影 + 看不到链接」。实际 `public/style.css` 里 `@media print` 已经 44 行：白底黑字、隐藏导航、折叠代码展开、链接 `http` 地址印出、表格解除限高、`page-break-inside`，一样不少。照着清单直接追加，就会出现第二段 `@media print`，位置在原来那段之后，**整体覆盖**前一段里没重复的规则——原有 44 行里有一半会悄悄失效。
- **根因**：需求清单描述的是「我以为的现状」，不是现状。清单越长、越像体检报告，这个偏差越贵：它同时给了方向和「已完成度」，而后者从没被核验。同类偏差这一轮还有两处——「删掉 hero SVG 能省 90px 首屏」不成立（那个节点是 `position:absolute` + `display:none`，本来就不占高度），「TOC 左侧色条没有脚本在推」也不成立（见 P-090，写入端在 `public/post.html`）。
- **复现**：`grep -c "@media print" public/style.css`，修前是 2（一段主块 + 一行 mermaid）。把 mermaid 那行并进主块后是 1。不并的话，T-06 的 `printCount === 1` 直接红。
- **断言**：`scripts/test-typography.mjs` T-06 先数 `@media print` 段数必须为 1，再在**那一段**里查四件事：`@page` 页边距、`attr(href)` 印链接、`box-shadow: none !important`、`--fg: #000` 洗 token（深色模式打印出来是 `#e9e6e1` 浅灰）。段数那条是主判据：它挡的不是「漏写」，是「写了两份」。
- **边界**：`grep -c` 只能数到段，数不到「某条规则是否被后一段覆盖」。真正的覆盖关系要按源码顺序读。T-06 的 `printCss` 从第一段切到文件尾，若将来 print 段不在末尾，切片会带进别的规则——那时要改成按大括号配对截取。
- **出处**：`public/style.css`（打印段）、`scripts/test-typography.mjs`（T-06）

---

## P-090 按扩展名搜代码，把活功能判成死代码：`--toc-p` 写在 `public/post.html` 里

- **现象**：改侧栏目录时，我 grep 了 `public/*.js` 与 `src/*.js` 找 `--toc-p` / `setProperty` / `IntersectionObserver`，0 命中，于是当场判定「进度条从上线起就没亮过，JS 从来没写，`check-toc-bar.mjs` 守的是个不存在的功能」。真实情况正相反：`public/post.html:528` 就是 `ol.style.setProperty('--toc-p', …)`，`:534` 切换 `.on`，截图里当前小节是橙色的。差一步就把一个在跑的功能写进文档、还据此删掉一个有效的检查脚本。
- **根因**：无构建静态站的脚本有三个落点——独立 `.js`、HTML 内联 `<script>`、以及 Worker 模板拼出来的字符串。只按扩展名 grep，漏掉的恰好是最大的一类（`public/post.html` 有 600+ 行内联脚本）。更根本的是：把「搜不到」当成「不存在」。否定结论没有第三来源（运行时读 DOM / 截图），而搜索只能证明「我搜的那几个文件里没有」。
- **复现**：`grep -rn "toc-p" public/*.js src/*.js` → 0；`grep -n "toc-p" public/post.html` → 528。再用 puppeteer 读 `.post-toc a.on` 的 textContent，非空——两个来源不一致时，以运行时为准。
- **断言**：色条这次确实要删（要求是「纯缩进」），删的时候三处一起清：CSS（`ol::before` + 两处 `border-left`）、写入端（`public/post.html` 的 `--toc-p` 块与只服务于它的 `ol` 变量）、守它的像素检查（`check-toc-bar.mjs` / `check:toc` / `ci-browser` 条目）。T-07 反向锁 CSS 侧；写入端与检查脚本的删除没有断言，属于已知未自动化。
- **边界**：`.on` 的高亮必须保留（JS 仍在写，删掉它当前小节就不变色了）。所以「删色条」不等于「目录失效」——这也是本条与 P-089 的共同点：**先分清哪一半在跑，再决定删哪一半**。
- **出处**：`public/style.css`（`.post-toc`）、`public/post.html`（`--toc-p` 写入端已删）、`scripts/test-typography.mjs`（T-07）、已删的 `scripts/check-toc-bar.mjs`

---

## P-091 行号与代码字号不同，却共用同一个无单位行高

- **现象**：代码块行号 `.gutter` 是 12px，代码是 14px，两边都写 `line-height: 1.7`。无单位行高按**各自字号**换算：20.4px vs 23.8px，每行差 3.4px。十行之后编号就比代码低 34px，读者会以为行号标错了行。
- **根因**：`1.7` 看起来是「同一个值」，实际是「同一个倍数」。行号是独立块（`white-space: pre` 的一串数字），它不继承代码的行盒，只能靠 px 对齐。这类错在短代码块（<5 行）里肉眼看不出来，而长代码块才加行号（`long` 判定），恰好是漂移最明显的地方。
- **复现**：打开任意 40 行以上的代码块，量 `.gutter` 与 `code` 的第 1 行与第 20 行基线差；或直接算 `12×1.7` 与 `14×1.7`。
- **断言**：`.md pre.code-block` 的 `font-size × line-height` 必须等于 `.gutter` 的 px 行高（容差 0.01）。`scripts/test-typography.mjs` T-08 读三个数现算，改字号不改行号会红。
- **边界**：这条只管行高对齐，不管字体本身的 ascent/descent 差；等宽字体与数字混排若仍有 1px 视觉偏差，属于字体度量，断言管不到。
- **出处**：`public/style.css`（`.md pre.code-block` / `.gutter`）、`scripts/test-typography.mjs`（T-08）

---

## P-092 打印段的 token 洗白输给皮肤文件：`(0,3,0)` 压 `(0,2,0)`

- **现象**：`@media print` 里用 `:root, :root[data-mode="dark"]` 把 `--bg/--fg` 洗成白纸黑字，纸韵（裸 `:root`）下完全正常；换成 `ink` + 深色再打印，computed 是 `--bg #0e0e10`、`--fg #efeee9`、代码块 `rgb(23,23,26)` —— 存 PDF 得到一张**深色纸**。同一段还漏了代码高亮：`--tok-*` 从来没洗过，纸韵深色下 `--tok-k #d6a4e0` 印在白纸上对比度约 **1.9:1**，关键字与字符串基本只剩字形轮廓。
- **根因**：六套皮肤是独立 CSS（`/theme/ink.css`），最强的一条是 `:root[data-theme="ink"][data-mode="dark"]`，权重 `(0,3,0)`；print 段只有 `:root (0,1,0)` 与 `:root[data-mode="dark"] (0,2,0)`。**权重先于顺序**，print 段写在样式表最后也没用。更根本的是分层错觉：「打印样式属于全站」让人只想到页面，没想到还有六份皮肤文件在改同一批变量 —— token 属于主题层，print 段却按页面层去写。
- **复现**：按真实加载顺序注两份 CSS（`<!--THEME-->` 在 `<link style.css>` 之前，即皮肤先到），`emulateMediaType('print')` 后读 `getComputedStyle(document.documentElement).getPropertyValue('--bg')`。实测四组（修前）：paper/light `#fff`、paper/dark `#fff`、ink/light `#fdfcfa`、**ink/dark `#0e0e10`**。修后四组统一 `#fff` / `#000` / tok `#a626a4` / codeBg 白。
- **断言**：`scripts/test-typography.mjs` T-09 枚举 13 个 token（`--bg…--accent-soft` 含 `--tok-k/s/n/f`），要求 print 段内**恰好声明一次且带 `!important`**。唯一计数是防「别处补一条同名声明把断言凑绿」。两次注入都验过：去掉 `--bg` 的 `!important` → 红（「皮肤 (0,3,0) 会整条压过它」）；把 `--tok-f` 复制成两条 → 红（「声明了 2 次」）。
- **边界**：`!important` 只压 token 声明，不压皮肤里的非 token 规则（如 ink 的 `.back-top` 覆写）——那些靠 print 段 `display:none` 与 `* { box-shadow: none !important }` 处理。自包含页面不适用：`serverErrorPage()`（`src/index.js`）与 `auth.js` 的提示页注释里就写明不引 `/style.css`，样式全内联，天然白底黑字；`stats.js` 后台页引 `/style.css`，自动继承本段。
- **副产品**：TC-05 的 `ruleCount` 是 `cssText.split('\[data-theme="id"\]')` 的字面量计数，被 print 段注释里引用的选择器原形态命中，一度报「ink 在主表里有 1 条规则」。同轮改为**剥注释再数**（`replace(/\/\*[\s\S]*?\*\//g, '')`）—— 注释里引用选择器是正常说明手段，不该算成规则。
- **出处**：`public/style.css`（`@media print` 的 token 块）、`scripts/test-typography.mjs`（T-09）、`scripts/test-theme-contract.mjs`（`ruleCount`）

---

## P-093 print 段按「想到什么写什么」写，漏掉的是一整类元素

- **现象**：`@media print` 存在、token 也洗干净了，逐页渲染仍抓到 9 处：文章页顶部阅读进度条（`.read-pct`，`position: fixed`）照印；归档时间线 `.tl-item` 的 `margin: 0 -10px` 把右边界顶出 10px（纸上直接裁边）；归档页年份分段按钮可见；列表页几十张封面缩略图全印；404 的搜索表单还在；后台 4 页 `body` 锁 `100vh` + 内部滚动，**存 PDF 只有第一屏**；后台侧栏 264px 常驻；编辑器工具栏与发布按钮印成空框。
- **根因**：print 段是**按类名清单**写的，清单来自「写的时候想得到什么」。但纸上会出现什么是**运行时决定**的：`.read-pct` 由 `app.js` 注入、`.arch-bar` 由模板按年份渲染、后台是满屏应用壳（`height:100vh` + 内部 `overflow-y:auto`）。读 CSS 只能确认「哪些规则存在」，不能确认「哪些元素会落在纸上」。这条与 P-092 同源：都是「按层写」与「按渲染验」的差 —— P-092 漏的是主题层，这条漏的是页面内的一类元素。
- **复现**：`npx wrangler dev --port 8787` 后 `node scripts/check-print.mjs`。脚本遍历 13 个前台路由 + 4 个后台路由，逐页 `emulateMediaType('print')`，五条判据：body 背景须白、横向溢出 ≤1px、无可见 fixed/sticky、无非白大背景块、无可见按钮。实测修前 13 个 ✗ / 修后 17 个 ✓。
- **断言**：`scripts/check-print.mjs` 自身 `exit(fails?1:0)`，旧版本服务（SRI 对不上 → CSS 被拦）实测 `EXIT=1`。**假绿防线**：样式没加载时上面五条会全部「通过」（没有 fixed、没有背景、没有按钮），所以先查 `--bg` 是否为空 —— 为空即判 `NO-CSS`，后面判据一律不认。
- **边界**：脚本抓的是「结构性残留」，抓不出「压得够不够」——hero 从 159px 压到 57px 是数值达标，好不好看仍是人眼。
- **出处**：`scripts/check-print.mjs`、`public/style.css`（`@media print` 末尾两段）

---

## P-094 打印禁令按页面清单写：清单比页面少一条，而且空列表时看不出来

- **现象**：`/admin` 只验过概览 / 媒体 / 统计 / 编辑器四页。把体检清单扩到全部十二个后台页 + `/editor` 后，`/admin/friends` 立刻 ✗ —— 新增友链表单的提交按钮、每行「编辑 / 立即探测 / 删除」三个按钮全印在纸上。同类残留还在 `/admin/history`（预览 / 回滚）、`/admin/comments`（通过 / 驳回）、`/admin/review`（`.rv-btn`）里，只是本地库没有行数据，页面渲染成空列表，**体检全绿**。
- **根因**：上一版 print 段按「屏幕上看到过哪些按钮」列类名（`.copy-link`、`.view-head .btn`、`.pub-actions`…）。后台每个子页都是独立模板，各自有 `.adm-fr-ops` / `.adm-hist-ops` / `.adm-cmt-ops` / `.rv-btn`，清单必然漏；漏掉的那几条又恰好长在「有数据才渲染」的行里，本地空库直接绕过。判据换了形态：**按元素类型收口** `button, [role="button"] { display: none }` —— 纸上没有任何东西可按，这个判断与页面、与数据量、与主题都无关。`input/textarea/select` 不能一起收（编辑器里它们承载标题与正文）。空壳表单（`.adm-fr-add` / `.adm-fr-edit` / `.adm-cmt-ops` / `.adm-cmt-toggle`）单独隐藏，因为印出来是一排 placeholder 空框。
- **复现**：`npx wrangler dev --port 8801` 后 `AUDIT_ORIGIN=http://127.0.0.1:8801 node scripts/check-print.mjs`；插一行 `comments(status='pending')` 与一行 `post_revisions` 再看评论 / 历史页。修前 `/admin/friends` 11 个按钮上纸，修后全部 0。
- **断言**：`scripts/check-print.mjs` 覆盖 15 个前台路由（含年份归档、系列详情、OAuth 提示页）+ 13 个后台路由，`exit(fails?1:0)`。清单本身是手写的，所以另有 `test-typography` 的 **T-10** 对账：`src/index.js` 里每个 `path === '/xxx'` 字面量必须出现在清单里，非页面出口（`/auth/*`、`/avatar`、rss/sitemap/robots/llms/manifest）逐条列进 `NON_PAGE` 并给理由；注入验证（删掉 `['/admin/tools',…]`）实测变红。另加独立下限「字面量 ≥ 25 条」，防源码重构成查表后正则抓空、断言恒绿。
- **边界**：`button` 一律不印的前提是「按钮里没有内容」。目前成立（复制 / 折叠 / 主题 / 导航 / 后台操作全在按钮上）。哪天有按钮承载正文（比如「展开全文」把内容放在按钮自身文本里），这条要收窄到类名。
- **出处**：`public/style.css`（`@media print` 末尾「按元素类型收口」段）、`scripts/check-print.mjs`、`scripts/test-typography.mjs`（T-10）

---

## P-095 边缘缓存里的旧 HTML 带旧 integrity：审计假红，线上发版后 5 分钟白屏

- **现象**：同一份代码、同一个 dev server，`/` 与 `/p/*` 报 `NO-CSS`（`--bg` 为空、body 透明、按钮全可见），`/archive`、`/tag/*` 却正常。对比响应头：首页 `style.css?v=250592fd18`，归档页 `style.css?v=b88da71348` —— 两个不同的内容哈希，同一时刻。
- **根因**：`build:sri` 改过 `style.css` 之后，`ASSET_HASH` 变了，但本地 `.wrangler/state/v3/cache` 里还留着上一轮渲染好的 HTML（`s-maxage=300`），里面写死了旧 `?v=` 与旧 `integrity`。浏览器拿到新 CSS 字节、按旧哈希校验 → SRI 拦截 → 整页无样式。这不是页面缺陷，是**缓存与构建产物不同步**。线上同理：发版瞬间边缘缓存仍在吐旧 HTML，最长 5 分钟整站无样式（PWA 强缓存 CSS 一年是另一回事，`?v=` 变了就是新 URL）。
- **复现**：改 `public/style.css` → `npm run build:sri` → **不重启** dev server 或不清 `.wrangler/state/v3/cache` 直接跑体检，首页必现 `NO-CSS`。清缓存后同一路由 `style.css?v=` 与归档页一致，立刻转 ✓。
- **断言**：`check-print.mjs` 的 `NO-CSS` 红线正是这条的探测器（改坏输入先红：旧服务实测 `EXIT=1`）。日常跑体检前先 `rm -rf .wrangler/state/v3/cache` 并重启 dev（`build:sri` 之后必须重启，理由见 P-092 边界那段：旧进程下发旧哈希）。
- **边界**：线上无法用清缓存验证，只能靠 `?v=` 一致性判断——同一时刻抓两页比 `style.css?v=`，不一致就是缓存没同步，不是样式坏了。
- **出处**：`scripts/check-print.mjs`（`NO-CSS` 判据）、`scripts/build-sri.mjs`、`.wrangler/state/v3/cache`

---

## P-096 正文宽度的断言量在 `.wrap` 上，真正生效的是媒体查询里的 grid 列

- **现象**：T-01 长期绿在「正文内容宽 720px（.wrap 764 - 2×22）」。浏览器实测 `getComputedStyle` / `getBoundingClientRect`：`main.wrap` 计算 `max-width: 1180px`，`.post-body` 宽 **780px**，17px 字号下每行 45.9 个汉字 / 88ch（目标区间 34~40 字 / 65~75ch）。同一份 CSS 里 `@media (min-width:1440px)` 的注释还写着「正文固定 720」，而 1080 档写的是 780 —— 意图与实现不一致。
- **根因**：读源码层断言只覆盖了 `.wrap` 那条规则，没有跟进 `@media (min-width:1080px)` 里 `.post-article { grid-template-columns: 232px minmax(0,780px) }`。媒体查询的 grid 列在 1280/1440/1600 视口下直接决定正文宽，`.wrap` 的 720px 被它盖掉。这是 P-084 的同类：**断言落在编码之前的那一层，测的是另一个东西**。不是「没设计」，是「量错了地方」。
- **复现**：`getComputedStyle(document.querySelector('.post-body')).width` → 780px；跑 `node scripts/test-typography.mjs` → T-01 仍绿。把 1080 档改回 `minmax(0,720px)` 后浏览器实测 720px / 42.4 汉字 / 81ch。
- **断言**：T-11 把三档宽屏列（1080/1440/1600）逐个解析出来，与 T-01 算出的 `.wrap` 可用宽相等才算过；独立计数「固定列断点恰好 3 个」防解析失效后空集恒真。注入验证：把 1080 档改回 780px，T-11 立刻红，恢复后绿。T-12 同时锁住 body 的 `tabular-nums lining-nums`（前台此前只有后台声明，实测当前字体栈 `000`/`111`/`012` 已同宽——补的是跨平台契约，不是本机可见变化）。
- **边界**：老板 2026-11-27 亲定 **660px**，不取 680 的理由是「680 只是刚好进区，660 进区且有余量」：中英混排 + 大量代码行会顺着正文宽走，81ch 的英文行偏长；左侧 232px 目录在 720 时显得像附属物。老板估的是 74ch，`tabular-nums lining-nums` 落地后浏览器实测 `0` 宽变大，ch 变 **72**；落文档按实测值，不按估值。T-01 从「680~740 区间」收紧为 `=== 660`，T-11 继续守三档同源。
- **出处**：`public/style.css`（`.wrap`、`@media (min-width:1080px)` 的 `.post-article`）、`scripts/test-typography.mjs`（T-01 / T-11 / T-12）

---

## P-097 线上体检拿首页当夹具：首页没有那篇文章，判据却说「协商标记丢了」

- **现象**：本地 `check:live` 18 项失败，其中「自有封面走 avif/webp 协商」报红——首页确实一个 `<picture>` 都没有。但接口里唯一一篇自带 `/img/` 封面的文章（`post-edpe2`）排在第 **12** 位，首页只渲染前 10 篇；第 2 页和文章页各有 1 个 `<picture>`。同一段里「avif 变体可用」也红了，因为它从首页正文 grep 了一个 `/img/` 地址，抓到的其实是页头 `brand-avatar`，回退响应头明写 `x-img-fallback: avif-missing-served-original`。
- **根因**：断言的输入与它要证明的命题不是同一个对象。命题是「有自带图的文章有没有协商标记」，输入却取了「接口全库列表 + 首页 HTML」。只要自带图那篇不在第 1 页，或首页页头刚好有个 `/img/` 头像，判据就测错了东西。线上之所以一直绿，是因为线上 21 篇封面全是 `/thumbs/*`，断言走「跳过」分支——**跳过不代表它是对的**。
- **复现**：本地起 `npx wrangler dev --port 8803 --var SITE_ORIGIN:http://127.0.0.1:8803`，`node scripts/check-live.mjs http://127.0.0.1:8803`。修前「协商」红、夹具名未打印；修后打印 `post-edpe2` 并转绿，失败从 18 → 5（其余 5 项都是本地种子/R2 缺口，见边界）。线上同一脚本 135/0 → 138/0（三个「跳过」改成显式 ok）。
- **断言**：`scripts/check-live.mjs` 现在从 `/api/posts` 找到第一篇 `/img/` 封面的文章，直接打它的页面验 `<picture><source type="image/avif">`；原图与变体也用那篇文章的 `cover`，不再从首页 grep。输入从「首页」换成「有自带图的那篇」后，同一条判据由红转绿——这就是 P-075 要的「改坏输入先红，改对转绿」。
- **边界**：本地剩余 5 项全是环境缺口，不是代码故障：① `avif 变体可用`——本地 R2 只有原图，Worker 按设计回退（响应头 `x-img-fallback` 为证）；② `首图 preload` + ③~⑤ 相关推荐三条——夹具 `post-brfy5` / `worker-cron-friend-check` / `worker-render-549-to-96` 本地 404、线上 200，本地库只有 17 篇。要让本地全绿得先把线上 D1 导进本地并补生成 R2 变体（`make-variants` 默认打远端）。
- **出处**：`scripts/check-live.mjs`（第 7 段「原图与变体」、相关推荐夹具）、`src/index.js`（`thumbTag` / `serveImage` 回退链）

---

## P-098 本地体检的最后 5 项不是「代码故障」，是夹具和变体根本没落地

- **现象**：P-097 修完后本地 `check-live` 仍 129/5。红的是 `avif 变体可用`（回 `image/png`）、`首图 preload` 和三条相关推荐。线上同一脚本 138/0——本地库 18 篇，缺 `post-brfy5` / `worker-cron-friend-check` / `worker-render-549-to-96`；本地 R2 只有 8 个原图、1 个 webp，没有 avif。
- **根因**：`make-variants.mjs` 的 D1 查询与 R2 put 都写死 `--remote`，`SITE` 默认线上；`seed-ci.mjs` 造的是 UX 夹具（目录/横滚/评论折叠），不含线上体检盯的三篇真实文章。于是「本地跑线上体检」测到的是空集：缺文章的页面 404，缺变体的 URL 走设计内的回退，没有一条能证明线上判据有效。
- **复现**：`npx wrangler dev --port 8804 --local --var SITE_ORIGIN:http://127.0.0.1:8804` 后 `node scripts/check-live.mjs http://127.0.0.1:8804` → 129/5。`node scripts/seed-live-fixtures.mjs` 从线上只读 D1 与 `/img/`，写本地 D1/R2；再用 `VARIANTS_SITE=http://127.0.0.1:8804 node scripts/make-variants.mjs --local` 补 44 个变体 → **136/0**。首图 preload 的 Link 头现在真带 `.w480.avif` 的 `imagesrcset`，相关推荐第一张是 `/p/worker-render-549-to-96`。
- **断言**：`test-variants.mjs` 新增三条源码断言：`SCOPE` 同时管 D1 与 R2（恰好 3 处：声明 + 两处使用）、本地模式跳过 CDN 清缓存、默认探测本地 dev；另两条锁 `seed-live-fixtures.mjs` 的 put/d1 落地路径只能是 `--local`。注入验证：把 R2 put 的 `SCOPE` 改成 `'--remote'`，`SCOPE` 计数从 3 掉到 2 并变红，恢复后绿。
- **边界**：`--local` 只换读写目标，不换图片来源——`VARIANTS_SITE` 仍可指向线上拉原图，这样本地桶才补得齐。wrangler 4 的本地 D1 拒绝 SQL 文件里的 `BEGIN/COMMIT`，seed 脚本靠「按固定 id 删除再插」保持幂等，不靠显式事务。线上数据只读，三篇夹具固定 id 9001~9003，不碰真实文章。
- **出处**：`scripts/seed-live-fixtures.mjs`、`scripts/make-variants.mjs`、`scripts/test-variants.mjs`、`scripts/check-live.mjs`

---

## P-099 CI 夹具的时间戳跟着 seed 执行时刻漂：本地 sitemap 日期链差一天

- **现象**：本地 `node scripts/check-sitemap.mjs http://127.0.0.1:8806` 是 12/1，`[P-048] datePublished / lastmod / RSS pubDate 三者不矛盾` 红在两篇夹具：`ci-fixture lastmod 2026-11-22 < datePublished 2026-11-23`、`ci-plain lastmod 2026-11-21 < datePublished 2026-11-22`。页面、RSS、sitemap 各自都没报错，只有日期链互相对不上。
- **根因**：`seed-ci.mjs` 用 `datetime('now', '-3 days')` 写 UTC 裸字符串。页面显示走 `localDay()`（再 +8 取北京日），sitemap 的 `lastOf()` 直接取字符串前 10 位（UTC 日）。种子执行在 UTC 16:00 之后（北京时间 00:00 后）时两者必然差一天——本地库那两行是 UTC 17:33 灌的。同一份夹具白天灌就绿、凌晨灌就红，不是代码改坏了。
- **复现**：把 `published_at` 改成 `2026-11-24 12:00:00` 后重跑 → 13/0；`npm run seed:ci` 现在锚在 `date('now','-N days') || ' 12:00:00'`（+8 后仍是当天 20:00），任何时刻重灌都同天。评论继续用 `datetime('now')`，它们是相对时间的靶子且不进 sitemap。
- **断言**：`scripts/test-tz.mjs` 从 `seed-ci.mjs --sql` 取真实输出：posts 块里锚定表达式恰好 6 处（两行 × 三个时间列）、`datetime('now')` 0 处、评论相对时间 2 处；再把锚定表达式交给 `node:sqlite` 求值，用独立的 `localDay()` 验「显示日 == sitemap 取的 UTC 日」。注入：把一列改回 `datetime('now')` → 计数掉到 5 且裸 datetime 断言红，恢复后 41/0。
- **边界**：这是本地夹具的时间口径问题，不改展示层与 sitemap 的生成逻辑；线上库由后台 `nowISO()` 写 UTC，P-048 的 +8 对账口径保持原样。这里的「any time of day 都同天」只对夹具成立，真实凌晨发布的文章仍会显示北京次日日期——那是展示层的既定设计（`localDay`），不是本条要改的东西。
- **出处**：`scripts/seed-ci.mjs`、`scripts/test-tz.mjs`、`scripts/check-sitemap.mjs`（P-048）、`src/utils.js`（`localDay`）

---

## P-100 分享卡是唯一对外门面，却挂着旧域和站内不存在的四色渐变

- **现象**：三个 OG 产物各说各话：`og-default.jpg` 浅底蓝紫渐变 + `exia.de5.net`、`thumbs/auto-N.jpg` 紫蓝绿琥珀六色、`/cards/*.png` 按分类四色 + 同一个旧域。别人第一次见到这个站是在群里/时间线上那张卡，不是在 660px 正文列 —— 最有辨识度的门面挂着已 301 掉的旧域。
- **根因**：`gen-title-cards.py` 把域名写死在 `d.text()` 的参数里，四色写死在 `ACCENT` 字典里。换域时 `SITE_ORIGIN` 只归一了 Worker 运行时，构建期产物没人管；分类配色是早期「让栏目看起来不同」的约定，后来 paper 底座收口成铁锈橙单色，产物没跟着收。
- **复现**：2026-11-27 把 `gen-title-cards.py` 改成深墨底 `#141518` + 铁锈橙 `#a8501f` + `SITE_ORIGIN` 派生域名，全量重出 40 张卡和 `og-default.jpg`。分类不再决定颜色（信息归标题里的栏目文字），渐变光晕整个删掉。
- **断言**：`test-assets.mjs` 逐文件验 1200×630 与体积；`test-cards.mjs` 验 `ogCoverOf()` 真值表与仓库图同尺寸；`optimize-assets.mjs --check` 守图片预算。域名由 `SITE_ORIGIN` 一处派生，但**派生正确 ≠ 产物全对**：`test-cards.mjs` P-100 现在全量扫 `cards/*.png` + `thumbs/*.jpg` + `og-default.jpg` 的原始字节，40+ 张一张不漏；抽样 3 张只能验脚本逻辑，验不了产物完整性。自检喂旧域字节必须判真，注入非首卡单独验过全量那条独立红。
- **边界**：深底 4:2:0 JPEG 的米白字亮度细节不受色度抽样影响，实测 23.2K 过 26K 预算；40 张卡压缩后 673K，预算按每张 20K × 40 调到 800K（原来 470K 是 14 张时代的数）。
- **出处**：`scripts/gen-title-cards.py`、`scripts/gen-cards.mjs`、`scripts/optimize-assets.mjs`、`README.md`「标题卡」段

---

## P-101 theme-color 的暗色首屏不能等 JS：meta 要 SSR 出两条，JS 接管后删一条

- **现象**：SSR 只出一条浅色 `theme-color`，暗色用户在 CSS/JS 到手前顶栏是亮白的；更持久的错是用户手动选浅色、系统却是暗色时，`querySelector` 只改第一条，浏览器的 `prefers-color-scheme` 仍按系统偏好取色，页面亮着而地址栏长期是黑的。
- **根因**：theme-color 的值有两个来源在打架——SSR 常量和运行时计算样式。[P-055] 已经把浅色那条改成从 CSS 派生，但只解决「主题换色忘了改常量」，没解决首屏和执行顺序。
- **复现**：SSR 由 `themeColorMetas()` 一次输出浅色 + `media="(prefers-color-scheme: dark)"` 两条，值分别取 `THEME_BG` / `THEME_BG_DARK`（都由 build-sri 从各主题 `--bg` 派生）。`theme.js` 的 `syncThemeColor()` 在 `apply()` 里删掉 media 那条、只把剩下的写成当前 `--bg`。
- **断言**：`test-theme-contract.mjs` TC-47 逐值比对 `THEME_BG_DARK` 与 CSS 暗色块，行首锚定三个 head 出口都走 helper（恰 3 处）、`apply()` 里恰 1 次调用 `syncThemeColor()`。注入三处坏值逐条验过：改错色值 → 逐值比对红；手搓一条出口 meta → 计数掉到 2；删 sync 调用 → 计数掉到 0。恢复后 47/0。
- **边界**：首屏的两条 meta 是给无 JS / JS 未执行时的兜底，不是给浏览器长期按系统偏好决定 —— JS 一旦跑起来，用户选择就是唯一事实来源。
- **出处**：`src/index.js`（`themeColorMetas`）、`scripts/build-sri.mjs`（`THEME_BG_DARK`）、`public/theme.js`（`syncThemeColor`）、`scripts/test-theme-contract.mjs`（TC-47）

---

## P-102 首页 16.5 / 文章 17 两档字号：读者点进文章的那一刻字号会跳

- **现象**：`body` 基准 16.5px，`.post-body` 显式 17px。首页和文章页两套规则各长各的，从列表点进正文字号跳一档；`ch` 口径跟着分裂 —— 文章页按 17px 定死 72ch，首页同宽下是另一个数。四档字号（卡片 17.5 / 正文 16.5 / 文章 17 / h2 22）挤在 16.5–22 之间，层级靠衬线切换撑，不靠尺度。
- **根因**：字号是在各页面容器上分别调出来的，没有一条「全站正文基准」的契约；T-01 只锁宽度、没锁字号，所以两档长期共存且全绿。
- **复现**：2026-11-27 收成单一基准 —— `body` 改 17px，`.post-body` 已是 17px 不动；首页因此略微变宽，卡片区回到 660 那套口径。改声明不加规则，gzip 只动几个字节。
- **断言**：`test-typography.mjs` T-13 从 body / `.post-body` 两处独立读字号，要求都为 17 且 CSS 全文无 16.5px 残留；注入 16.5 回退实测红。
- **出处**：`public/style.css`（body / .post-body）、`scripts/test-typography.mjs`（T-13）

---

## P-103 断言里的 `color:` 子串：`border-bottom-color` 让 hover 判据恒绿

- **现象**：新写的「hover 必须进铁锈橙」判据用 `/color:\s*var\(--accent\)/` 搜 `.md a:hover` 的规则体。把 CSS 里的 hover 字色改回 `color: inherit` 后断言照样绿 —— 因为同一行的 `border-bottom-color: var(--accent)` 里也有一段 `color: var(--accent)`，正则命中了它。
- **根因**：判据的输入是整段声明文本，而搜索词是另一个属性的子串。这属于「同形假绿」的新形态：不是没验，是验的时候搜到了自己要检验那步之外的东西。宽泛正则 + 同一行多个同后缀属性 = 必然误命中。
- **复现**：注入验证时第一次没红，停下来查才发现。`test-typography.mjs` 改成 `decl()` 先按分号切成独立声明、再用 `^color\s*:` 行首锚定取那一条，正则本身也锚 `^color:`；静态色与 hover 色都走这个函数。改完逐条注入：静态改 inherit → 红；hover 改 inherit → 红；恢复 → 绿。
- **断言**：T-05 现在有独立的 `decl()` 取声明，且静态色要求同时含 `color-mix` / `var(--fg)` / `var(--accent)` 三个来源（只查 color-mix 会被「混两个 fg」骗过）。
- **边界**：任何「从规则体里搜某个属性」的断言，只要同块里有别的属性以相同后缀结尾（`*-color`、`*-width`、`*-background`），都必须先切独立声明再行首锚定，不能宽泛搜子串。
- **出处**：`scripts/test-typography.mjs`（T-05 / `decl()`）

---

## P-104 派生断言守机制，比例靠 review —— 别把「有断言」读成「比例也安全」

- **现象**：正文链接静态色写成 `color-mix(in srgb, var(--fg) 70%, var(--accent))`，T-05 断言要求同时命中 `color-mix` / `var(--fg)` / `var(--accent)` 三个来源。某天把 `70%` 改成 `95%`，三条来源都在、断言全绿，但链接已经接近纯橙 —— 静止态重新变成「一色说五事」，正是这条规则当初要避开的。
- **根因**：断言能守的是「颜色从哪来」（机制），守不了「按多少比例混合」（数值）。对比度余量 12.31 / 9.87 大到把数值也写成断言时几乎无法改红 —— 按 P-075 停手条件，这种断言不值得加。于是比例这个自由度就落在断言之外，而「断言全绿」很容易被读成「这一行安全」。
- **复现**：2026-11-27 老板明确这条分工后记录：不加对比度数值断言（难改红、无价值），比例交给 code review。T-05 的职责边界到此为止。
- **断言**：`test-typography.mjs` T-05 只守机制 —— 静态色必须是 `color-mix` 且混了 `--fg` 与 `--accent`，hover 必须显式进 `--accent`（`decl()` 切独立声明 + 行首锚定，见 P-103）。比例数值不在断言覆盖范围。
- **边界**：改 `color-mix` 任何百分比时，断言不会红，必须人工算一次明暗两态对比度并确认静止态仍是棕不是橙。同理适用于全站其它 `color-mix` 派生（如 `--line-strong`）：机制断言绿 ≠ 视觉结论成立。
- **出处**：`public/style.css`（`.md a`）、`scripts/test-typography.mjs`（T-05）

---

## P-105 `--apply` 重渲染标题卡会覆盖压缩产物，发版闸门才抓到

- **现象**：`node scripts/gen-cards.mjs --apply` 写 26 条 cover 到 D1 后，`npm run deploy` 在 npm test 一步停下：`test-assets` 报标题卡合计 2300K > 800K、38 张单张超 45K。但提交前跑的 `npm test` 是 EXIT=0 —— 两次测试之间产物被改了。
- **根因**：`gen-cards.mjs` 只调 `gen-title-cards.py` 渲染，Pillow 吐的是 PNG24（2.3MB）；上一版仓库里的卡是另外手动跑 `optimize-assets.mjs` 压成索引色（673K）的。`--apply` 重渲染把压缩版本覆盖回未压缩，而脚本里没有任何一步把它压回去。压缩成了一个"记得手动跑"的动作，恰恰是发版路径上都硬化了闸门、这里却漏掉的那一类 —— **否则下次 `--apply` 还会重犯**：**闸门挡住是运气，不是断言守住** —— 那次纯属跑了一遍完整 deploy，而不是断言在产物变更之后仍能守住（和 M-04「断言落在编码之后、测了另一层」同族，这次是「验了另一个时刻」）。修法必须是让产物天生可发布，而不是靠操作顺序。
- **复现**：2026-11-27 v1.2.8 发版时实测触发。修法：把 `optimize-assets.mjs` 接进 `gen-cards.mjs`，紧跟在 Python 渲染之后、体积统计与 SQL 之前 —— 产物天生可发布，不依赖操作顺序。
- **断言**：`test-cards.mjs` P-105 不验「仓库里的 PNG 现在是压缩的」（那只证明上次跑过），而验生成脚本的调用顺序：optimize 调用存在、在渲染之后、在 `if (apply)` 分支之外（只出图模式也要压）。删调用注入实测红，恢复绿。
- **边界**：D1 写入发生在压缩之前，但 cover 只存路径、不存字节，所以已写的 26 条无需回滚；部署上传的是磁盘上的压缩版本。真正不可逆的风险不在这里，而在「闸门放行但产物是坏的」——这条由 npm test 挡住了。
- **出处**：`scripts/gen-cards.mjs`、`scripts/optimize-assets.mjs`、`scripts/test-cards.mjs`（P-105）

---

## P-106 `package.json` 的 version 不是版本真源 —— 别把它列成发版硬前提

- **现象**：`package.json` 停在 `1.2.6`，而线上已发到 v1.2.8。不了解链路的人会以为版本没对齐，要求先改 `package.json` 才准发版。
- **根因**：`scripts/deploy.mjs` 用 `Date.now().toString(36)` 生成 asset version 并注入 `SITE_VERSION`，从不读 `package.json`；语义版本只存在于 git tag + GitHub Release。两条版本号各管各的，本来就不该相等。
- **复现**：2026-11-27 发 v1.2.8 前，老板据 `1.2.6` 把它列为"发版前必须先解决"；核实 deploy 链路后确认是抬高权重，按既有惯例直接发，tag/Release 打 v1.2.8 即可。
- **断言**：无断言，也不加 —— 这是部署链路的约定而不是可测性质。唯一约束是 `deploy.mjs` 里 asset version 的来源保持 `Date.now().toString(36)`，改动它要单独评估 103 Early Hints 的 preload 哈希配对。
- **边界**：`package.json` 的 `version` 可以随便改，对线上产物零影响；反过来，看到它不是当前 tag 号也不代表漏发版。对账版本只看 `git tag --sort=-version:refname` 与 GitHub Release，不看 `package.json`。
- **出处**：`scripts/deploy.mjs`（asset version 计算）、仓库根 `package.json`（P-106）

---

## P-107 同一个颜色同时说四件事，信号被摊薄成「橙色的东西值得注意」

- **现象**：`#a8501f` 在正文一篇里命中 117 次，绝大多数是行内代码（`code` 的文字色），其次是导航/TOC 当前项，摘要与 blockquote 左边框各一份。读者收到的不是「这是当前位置」或「这是引用」，而是一个笼统的「橙色值得注意」——四件事共用一个色，哪一件都不够强。这正是站看起来「正确但没有观点」的颜色侧根因。
- **根因**：不是强调色闲置，恰恰相反是它过载。老板最初提的「让橙只表示作者判断」需要先给行内代码和当前项做语义拆迁，而那两件事都在正常工作，让位只会削弱现有信号。正确方向是反向：让最密的那个语义（代码是阅读中的障碍物）退到中性，把橙腾给结构信号。
- **复现**：2026-11-28 把 `.md code` 的 `color: var(--accent)` 改成 `var(--fg-soft)`。测过 gzip 净变化为 0（`--accent` 与 `--fg-soft` 都在 gzip 字典里），所以这一件不需要先删 CSS 腾预算；注释写成一行后 gzip 38926/39000，余量 74 B。对比度浅 8.28 / 暗 9.21，都过 AA，比正文（16.36 / 14.67）退一档。
- **断言**：`test-typography.mjs` T-14 守三件事：`.md code` 走 `--fg-soft` 而非强调色或裸值；`.md pre.code-block code` 仍是 `color: inherit`（隔离层）；`.tok-k/s/n/f` 四类仍走各自的 `--tok-*`（四色高亮不被连带洗掉）。改回橙色注入实测红，恢复绿。
- **边界**：`--fg-soft` 八套主题各有明暗两档（`CONTRACT_CORE` 锁着），暗色自动跟随，不需要新增暗色规则。代码块里的语法高亮是独立类，不受此改动影响——但 T-14 守的正是「将来有人在 pre 里加 color 覆盖」这类漏法。比例类的视觉判断（退得够不够）靠 review，断言只守机制（P-104 分工）。
- **出处**：`public/style.css`（`.md code` / `pre.code-block code` / `.tok-*`）、`scripts/test-typography.mjs`（T-14）、`src/theme-contract.js`（`CONTRACT_CORE` 含 `--fg-soft`）（P-107）

---

## P-108 取材纪律：判据挂在产物上，不挂在描述产物的源码上

- **现象**：同一类错在这个仓库独立出现过三次，形态不同、根因相同。① 排版量 `.wrap` 的 704px，宽屏真正生效的是 `.post-article` 的 `minmax(0,660px)`，量的是装饰列不是正文列（P-096）；② theme-color 第一版扫 `src/index.js` 的文本判断"有没有出口手搓 meta"，扫到 helper 自身那行，切掉定义体才对；③ 旧域验抽样 3 张卡，验的是渲染脚本的逻辑，不是 40 张产物的字节（P-100）。
- **根因**：源码是"意图"，产物是"事实"，中间隔着渲染、压缩、缓存、覆盖。判据停在源码层，等于验了意图没验事实——而真正出事的位置几乎都在中间那一层：`--apply` 重渲染覆盖压缩产物（P-105）、边缘缓存吐旧 HTML（P-095）、`t()` 同步导致 async 断言永远绿（P-028）。取材方向错了，后面再严谨的断言也是在验另一个东西。
- **复现**：三条线各自注入过：P-096 把 `.post-article` 改回别的宽度，只有量对层的断言红；TC-47 在 head 出口手搓一条 meta，只有扫真输出的判据红；P-100 给非首卡尾部加旧域字节，只有全量扫原始字节那条红。反向也成立：改生成脚本的源码不动产物，产物层断言不动——这正是想要的隔离。
- **断言**：这是取材方向，不是某一条断言。可执行的判据形态是：问"我要证明的事实落在哪一层"，然后把判据挂到那一层的**真值**上——行列宽量计算样式、验 meta 取 SSR/渲染输出、验图片读原始字节、验 SQL 用 `--sql` 输出。源码文本只允许用于元断言（守"不许再手搓副本"这类形态约束），不用于证明运行时事实。
- **边界**：不追求"全站统一改成产物层"——元断言天然只能读源码，配置项的正确性也只能读配置。判断标准是"这一步的产出物能不能被直接观测到"：能，就必须观测它；不能（如"将来有人会不会写错"），才退回源码形态约束。取材纪律不替代注入纪律（P-109）：挂对层但同时验了别的判据，照样证明不了这一条。
- **出处**：P-096、TC-47、P-100、P-105、P-095、P-028；`scripts/test-typography.mjs` T-11、`scripts/test-theme-contract.mjs` TC-47、`scripts/test-cards.mjs` P-100

---

## P-109 注入纪律：红是全局状态，不是一条判据的属性

- **现象**：同一课出现三次。① 非首卡补验：给首卡 `about.png` 注入旧域字节，自检条和全量条同时红——但自检恰好取这张卡，一次红证明不了全量条有效；换 `oauth-device-flow.png` 只有全量条红、自检仍绿，才算独立生效。② TC-47 三条判据一次注入同时改坏三处，只有最靠前的色值那条红；另两条得各自单独注入才能确认。③ 反向形态 M-04：删掉转义后断言照样绿——那次不是"红得不够"，是判据落在编码之后测了另一层。
- **根因**：一次测试运行只有一个退出码，"红了"是整个进程的全局状态，不携带"哪一条判据把它弄红"的信息。多条判据同时可能红时，先抛的那条遮蔽后面所有条；一条判据若和别的判据共享输入，也可能被别的判据的红冒名顶替。所以"我注入了、它红了"只证明系统里有东西能红，不证明目标判据能红。
- **复现**：两条现成命令。非首卡：备份 `oauth-device-flow.png` → 尾部追加 `exia.de5.net` 字节 → `node scripts/test-cards.mjs`，期望只有全量那条报 P-100、自检仍绿 → 还原后全绿。TC-47：分别只改暗色值、只手搓一个 head 出口、只删 `syncThemeColor()` 调用，三次各自 `node scripts/test-theme-contract.mjs`，每次都应只有 TC-47 里对应的那一小条红；恢复绿。
- **断言**：这是验证手法，不是要写进代码的断言。可执行要求：一次注入只改坏**一个**变量，且要保证目标判据是当时**唯一**可能红的那条——若自检取样和目标判据共享注入对象（首卡那种），换一个不给自检命中的对象重做；若多条判据共用一次注入且只有最前的红，拆成多次单独注入。绿↔红↔绿三态都要亲眼看到，缺"注入态红"的那次不算验过。
- **边界**：不追求"给每条断言都留一个永久注入用例"——注入是改坏真代码再还原的手工动作，写进测试就成了替身，反而污染取材。和 P-075 的停手条件配合：判据能先红、且已确认是它自己先红，就可停在 review；静默绿才继续加层。一次红也不能反推"别的判据都好着"——那是另一次注入的事。
- **出处**：`scripts/test-cards.mjs` P-100 非首卡注入记录、`scripts/test-theme-contract.mjs` TC-47 三处分别注入记录、M-04（删 esc 假绿）、P-075（停手条件）

---

## P-110 桌面框架：正文行宽不是网页框架宽，两个数字不能共用一个容器

- **现象**：2026-11-28 量出导航内框 1180、列表主区 704、页脚内框 760，三套宽度互不相干。1920 视口下导航横跨大半屏，正文卡片段挤在中间 660px，左右各剩 600 多像素空白——读起来就是「手机页面放在桌面浏览器里」。文章页反而已有 1180/1280/1408 三档，目录与正文成列。
- **根因**：`.wrap` 的 704px 是**正文行宽**（17px 中文 72ch），列表页图省事复用了它。行宽是按阅读舒适度定的，框架宽是按视口排版定的；把前者当后者用，就是在宽屏上主动丢掉 700px 可用面积。页脚又是第三个独立数，于是同一页面上三处边界彼此错开。
- **复现**：`npm run check:desktop`（需先起本地服务）——首轮改动前会看到三处边界各自为政；改动后 1920 下三处同为 256–1664，卡片单列宽 675px，列表两列；390 下仍单列 358px、汉堡出现、页脚竖排；文章页正文仍 660px、目录三列未塌。`check-print` 全绿的前提是先清 `.wrangler/state/v3/cache`（build:sri 后旧 HTML 带旧 integrity，否则 NO-CSS 全是假红，不是本条改动引入的回归）。
- **断言**：`scripts/check-desktop.mjs` 用真机计算样式量三处包围盒，判据是左右边界差 ≤1px，不读 CSS 文本里的数字；`test-typography.mjs` T-01/T-11 继续守正文 660 与文章页三列，框架改动不得动它们。断点 `--frame` 1180/1280/1600→1408 与文章页三档同源，新增列表页断点只在 ≥1080 生效，移动断点一行未改。
- **边界**：归档时间线保持单列（时间顺序不能被砍成两栏）；首页/标签/分类双列，栏目页网格只把最小格宽从 170 提到 220。CSS 绝对预算因这次有意增删从 39000 改为 39600（实测 39301，余 299 B），相对基线 +10% 的闸门未动；历史文章里的 39000 是当时的真值，不回填改写。未来每次改样式仍先看 gzip 实测，不按字符数预估（P-107 的 probe 纪律）。
- **出处**：`public/style.css`（`--frame` / `main.desk` / `header.site .inner` / `.sf-inner` / `main.wrap-post`）、`public/index.html|archive.html|categories.html` 的 `main.desk`、`scripts/check-desktop.mjs`、`scripts/check-size.mjs`、P-096（量对层）、P-107（probe 纪律）

---

## P-111 白卡要留白，正文行宽却是死的：用 padding 换视觉，等于把 660 压成 580

- **现象**：2026-11-28 老板要求整站换成参考站（Hexo 安知鱼）那种卡片风格——首页渐变横幅 + 16:9 大封面白卡 + 300px 右栏、文章页整列白卡、归档与栏目页白卡化。改完后视觉对了，但正文实测 580px；把白卡 padding 撤掉又变回「没有卡片感」。同一轮里归档页顶部还冒出一条巨大白字「归档」压住时间线，卡片整体错位。
- **根因**：两件事被塞进同一个盒子。`.post-main` 既是**正文行宽的载体**（T-01 锁 660），又想当**白卡的视觉容器**（要内边距才有卡片留白）。给容器加 `padding: 26px 40px` 就是从 660 里扣掉 80px 横向——行宽不是「差不多就行」的数，17px 中文 72ch 是量出来的（P-107 的 `ch` 口径）。归档页那条白字则是另一回事：`.hero` 一开始写成了全局选择器，首页横幅的样式顺着类名漏到所有用 `.hero` 的页面上去。
- **复现**：`node scripts/check-desktop.mjs` 里「正文仍 660px」那条会先红；`node scripts/check-print.mjs` 会报文章 OVERFLOW=40px。逐条改坏验过：把 `.post-main::before` 的 `inset:-26px -40px -34px` 改成 `inset:0`，白卡退化成一条细边但 660 恢复——证明宽度确实是从伪元素那层拿的，不是从 padding。
- **断言**：外扩交给伪元素——`.post-main{position:relative;isolation:isolate}` + `.post-main::before{inset:-26px -40px -34px;z-index:-1}`，正文盒子零 padding，660 保住、白卡面积照拿。`isolation:isolate` 是必需的，否则 `z-index:-1` 会掉到页面背景之后变成看不见。`check-desktop.mjs` 新增三条真机判据：右栏 300px、首卡单卡宽 > 480px、横幅两栏并排；`test-theme-contract.mjs` TC-06/TC-30/TC-44 与 `test-typography.mjs` T-04 一条没放宽（`--serif` 仍是衬线栈，标题字体归主题层）。
- **边界**：① 打印态只许**一段** `@media print`（T-08 锁死），本次新增的隐藏项（`main.home .hero` / `.home-side` / `.card-cover` / `.aw-cover` / `.post-main::before`）全部并进原段，新开一段会让前一段整体失效——改一处等于没改，且症状是「屏上好了、纸上还是溢出」。② CSS gzip 实测 41691，绝对上限从 39600 提到 42500；但相对基线 +10% 直接失败（10.8%），于是**重置基线**为 41691 而不是把闸门掰宽——整站版式换代属于有意变大，重置后基线继续守未来的无意识膨胀。同一轮后半段横幅改吃 `--brand` 后又涨到 42394，42500 只剩 106 B，上限再定 43000、基线跟着走到 42394。历史文章里 39000 / 39600 / 42500 都是当时的真值，不回填。③ `build:sri` 之后必须清 `.wrangler/state/v3/cache` 再跑体检，否则旧 HTML 带旧 integrity，NO-CSS 一片假红。④ 横幅首版写死了一组紫色渐变（`#4f63f2 → #a26bf2`），换到苔原/暮紫/终端/基建上就是一块外来色——和 P-107 是同一个病的另一半：P-107 是「一个颜色说四件事」，这里是「一件事换四套颜色」。改成 `var(--brand, var(--accent))` 派生（`--brand` 只有 edge / editorial 定义，其余主题必须带回退），浅色态直接用 accent，深色态另加一段压暗——深色态的 `--accent` 是「在暗底上能当字读」的亮色，当填充会亮成荧光板，白字压不住；而压暗之后 `--on-brand` 那套**按亮底配的深色字**又糊了（基建深色态实测墨蓝压棕橙），所以深色态横幅统一白字。按钮也跟着收：三色 CTA（蓝/橙/青）各抢一次注意力还都不指向主操作，改成主按钮实心加深、副按钮半透明白。
- **出处**：`public/style.css`（`:root` 蓝白基座、`main.home .hero`、`.home-shell`、`.post-main::before`、唯一 `@media print`）、`public/index.html`（hero / home-shell / card 模板）、`src/index.js`（`postCard` 走 `coverOf`、`applyList` 里横幅 SSR 注入）、`scripts/check-desktop.mjs`、`scripts/check-size.mjs`、`scripts/.size-baseline.json`、P-110（桌面框架）、P-107（probe 纪律）、P-075（停手条件）

---

## P-112 文章页的第三列本来是空的占位，一往里放东西，几何就不够了

- **现象**：2026-11-28 文章页右侧留着一条约 374px 的空白带——正文居中、目录在左，右半页什么都没有。看着像「侧栏没加载完」，实际是设计如此。按要求把系列目录与相关文章挪进右栏后，先在 1440 档直接开三列，正文当场从 660 掉到 624。
- **根因**：两个数被当成可互换的。≥1600 那一档的 `grid-template-columns: 232px minmax(0,660px) 232px` 里，第三列 232 是**为了把正文拨回视觉中间**才存在的空占位（两列时正文会被目录顶偏 165px）。它从来不是「给侧栏留的位置」，宽度也是按对称凑的。真要放 300px 栏时，先决条件是算术：`.wrap` 有左右各 22 的内边距，frame 1280 档只剩 1236 可用，而 232 目录 + 660 正文 + 300 右栏本身就是 1192，两条缝只剩 44——一缝 22px，可正文卡自己还向外扩 40px，卡片会直接压到目录与右栏上。到 1600 档（frame 1408、可用 1364）才够：232+56+660+56+300=1304。
- **复现**：`node scripts/check-desktop.mjs` 的「正文仍 660px」会先红（624）；从 `npm test` 里看 T-11 更直接——它按断点逐档比 `minmax(0,Npx)` 与 `.wrap` 可用宽，把三列写在 1440 档就会报「宽屏正文列 660px 之外还有别的值」。改完再跑 `check-toc-sticky`：目录仍吸在 86px、滚动 1200px 后 drift=0，说明三列没破坏 stretch。
- **断言**：`check-desktop.mjs` 文章页三条——`articleCols === 3`（只验列数会漏掉「第三列缩成 120 也绿」）、`.post-side` 宽 300、以及**右栏左边缘 ≥ 正文卡右边缘 + 40**（正文卡靠 `::before` 外扩 40，这条才是「没压上」的真判据，实测 1312 ≥ 1296）。
- **边界**：① 右栏只在 ≥1600 出现；1080–1599 挤不下，右栏落到正文下面并排两格，且列位置钉在**第 2 列**（`grid-column: 2`）——写 `1 / -1` 会从目录那列的左边缘起排，与正文卡错开 232+56，像两套栅格。② 列方向 flex 的子项默认 `min-width: auto` = 不窄于自己的 min-content：系列标题是长中文串，卡片被顶到 300 之外，右边直接切字。`.post-side > *{min-width:0}` 是必需的，不是保险。③ 评论区从 `.post-main` 里挪出来单独成卡（`.post-tail`，仍是第 2 列）：留在正文里，窄屏顺序会变成「正文 → 评论 → 系列/相关」，相关文章被压在整段评论区后面。两张卡共用同一套外扩伪元素，打印段必须在**同一处** `@media print` 里一起撤掉，否则纸上横向溢出 40px。
- **出处**：`src/index.js`（`side` 变量与 `.post-side`/`.post-tail` 结构）、`public/style.css`（1440/1600 两档栅格、`.post-side > *`、`.post-tail::before`、打印段）、`scripts/check-desktop.mjs`、`scripts/check-size.mjs`、P-111（白卡外扩）、P-096（量对层）

---

## P-113 归档页配了右栏，右侧照样空 —— 空的是行内排法，不是缺栏

- **现象**：2026-11-28 归档页在 1920 下，时间线卡片 1364 宽，行宽 1310，而全站最长标题只有 586 —— 右侧约 700px 是纯白。先给它配了 300px 右栏（跟首页、文章页同一套框架），主列落到 1040，行宽 986，**看上去还是空**：因为行内是「标题在上、元信息在下」的两行堆叠，两行都靠左，元信息离行右边界 719–1258 不等，右边那段谁都够不着。
- **根因**：两个独立决策相乘。① 卡片宽度跟整站框架走（1408），谁也没规定列表内容必须铺满；② 时间线行是窄屏留下的堆叠结构（日期 | (标题 / 元信息)），宽屏下它就是三列的表格（日期 | 标题 | 分类·时长·评论）。只加栏不改行，等于把 700px 的空洞缩成 400px 的空洞。真正收掉它的一步是给 `.tl-body` 加 `flex: 1 1 auto` 并把 `.tl-meta` 推到行尾 —— `flex:1` 缺了，里面的 `.tl-title { flex:1 }` 可分配空间是零，元信息只会贴在标题后面。
- **复现**：`node scripts/check-desktop.mjs`，归档页「行内元信息贴右边界」实测差 10px（= `.tl-item` 的 padding-right）。把 `.tl-body` 那行的 `flex: 1 1 auto` 删掉再跑，同一条判据差 **582px** 变红 —— 已按 P-109 做过注入验证。
- **断言**：`check-desktop.mjs` 归档页四条：右栏 300px、右栏 > 1 张卡（空 aside 也有 300 宽，只验宽度会绿）、右栏右边界贴 `.arch-shell` 右边界（不是 `main` —— main 的盒子含 `.wrap` 左右各 22 的内边距，拿它当基准会把留白判成「没贴边」，这条一开始就是这么红的）、行内元信息离行右边界 ≤ 12px。
- **边界**：① **新类名先查有没有被占**：`.arch-side` 早就是紧凑归档里行尾分类容器的类（`flex: 0 0 auto; align-items: center`），aside 用同名时后写的规则只覆盖了 `display`/`flex-direction`/`gap`，`align-items: center` 留了下来 —— 症状是侧栏卡片只有 188px 宽、居中，两条卡还宽窄不一。改成 `.arch-rail` 才对。② SSR 替换点：`#arch-body` 挪进 `.arch-shell` 之后，原来那条 `<div id="arch-body">[\s\S]*?<\/div>\s*<\/main>` 的正则会连 shell 的收尾 div 一起吃掉 —— 改成精确串匹配，右栏用 `<!--ARCHSIDE-->` 注释占位，目标串唯一，改模板就等于改选择点。③ 概览卡取全站口径：`archiveData` 的 `total` / `first_at` / `last_at` 走的是另一条不带年份条件的查询，所以切年份时右栏数字不变、**不需要重绘**；右栏一旦要跟着变，同一份 HTML 就得在 Worker 和浏览器里各写一遍。④ 右栏只在 ≥1440 出现；721–1439 两卡并排铺满主列（竖排会变成两条 1100 宽横条），≤720 竖排。⑤ 打印段隐藏 `.arch-rail`，`columns`/grid 那套在纸上本就不生效。
- **出处**：`src/index.js`（`archSide()`、`serveArchivePage()` 三处替换）、`public/archive.html`（`.arch-shell` 与 `.arch-rail` 占位）、`public/style.css`（`.arch-shell` 栅格、`.ast`、`.tl-body` 宽屏单行、打印段）、`scripts/check-desktop.mjs`、P-112（同样的「占位列/空右侧」母题）

---

## P-114 CI 红在「顶栏换行」，但页面上根本没换行 —— 判据把 2px 读成了两行

- **现象**：2026-11-27 连续三次 CI 全红（`87f5573` / `5de3685` / `2200e5e`），`check` job 全绿，失败的是 `browser` job，收口一句「失败 1 组：顶栏不换行」。日志里 660 / 700 / 760 / 820 / 900 / 1024 / 1280 / 1440 **八个宽度全部**标 `行数 2`，可同时打印的「横向溢出 无」「抽屉 否」都是正常值，头高 61（改版前 59）。本地一条命令就能复现，但打开页面看：导航明明是一行。
- **根因**：两件事叠在一起，且互相掩护。① **特异度**：整站换风那段写的是 `nav.top a, nav.top button { padding: 8px 13px }`，特异度 0,1,1；基线里早有一条 `nav.top a, nav.top button, nav.top .active { padding: 6px 11px }`，其中 `.active` 对当前页那项是 0,2,1 —— 后写但特异度低，压不住。于是「首页」仍按 6px 11px 排，高 37，旁边六项 41；`align-items: center` 把它垂直居中，top 就差 2px。视觉症状是**选中胶囊比旁边矮一圈**（截图对比才看得出来）。② **判据**：`check-nav` 当时用 `new Set(links.map(a => Math.round(a.getBoundingClientRect().top))).size` 当行数，任何同行内的垂直居中差都会被读成「换行」。于是 2px 的 padding 差被放大成「8 个宽度全换行」这种听起来完全不同的结论 —— 查的人会去查 flex-wrap、查字体、查宽度，而真凶是 padding。
- **复现**：`node scripts/check-nav.mjs http://127.0.0.1:8787/`。改前每档都是 `行数 2  头高 61`；在页面里逐个量 7 个链接，只有首页 `top 12 / h 37 / padding 6px 11px`，其余六项 `top 10 / h 41 / padding 8px 13px`。把换风段的选择器补上 `.active, [aria-current="page"]` 后立刻回到 `行数 1  高度差 0`。
- **断言**：`check-nav.mjs` 把一件事拆成两条独立判据 —— **行数**（top 聚簇，容差 4px）+ **行内高度差 ≤ 1px**。前者抓真折行，后者抓「某一项 padding/font-size 跟别人不一样」。两次注入验证都做了：① 把换风段改回只写 `nav.top a` → `高度差 4` 变红，且**不再**误报「换行」（说明两条判据真的分开了）；② 注入 `nav.top { max-width: 320px }` → `行数 4` 变红，说明容差没有把真折行吞掉。
- **边界**：① 容差只能是「同一行内垂直居中差异」的量级（这里取 4px）。放到行高（41px）级别就会把真折行判成一行 —— 这是 P-075 那条「判据要挂可机械判定的东西」的反面用法：容差越大越像在掩盖问题，4px 的依据是「高度差 × 居中」最大也就 padding 差那么多。② 同一份日志里还混着一条 `TimeoutError: Timed out after 30000 ms while waiting for the WS endpoint URL to appear`，**那是另一个问题**（GitHub runner 的 `/dev/shm` 只有 64MB，页面变大后 Chrome 渲染进程写满共享内存直接死，launcher 只看到「没等到 WS 地址」）。两个问题在同一个 job 里，一个断言失败、一个环境崩溃，混着读最容易把环境问题当页面问题查。已把 `--disable-dev-shm-usage` 等参数收敛成 `scripts/chrome.mjs` 的 `CHROME_ARGS`，CI 跑的五个脚本统一引用。③ 这类「改版时新规则特异度低于旧规则」的坑不会报错，只会让新样式**部分不生效**：改 `:root` token 之外的值（padding / font-size / 圆角）时，先 grep 一遍同名选择器有没有更具体的旧规则。
- **出处**：`public/style.css`（换风段的 `nav.top` 三条）、`scripts/check-nav.mjs`（行数聚簇 + 高度差）、`scripts/chrome.mjs`（`CHROME_ARGS`）、`.github/workflows/ci.yml` 的 `browser` job、P-108（判据 vs 注释）、P-109（注入验证）

---

## P-115 「自动识别手机」不是加个 UA 判断，是给手机换一套排法

- **现象**：2026-11-28 老板要求「自动识别 PC 和手机，在两者之间换合适的风格」。改之前，390 宽首页的 `body.scrollHeight` 是 **5937px**，第一屏全给横幅（400px）和推荐卡（300px），一条文章都看不见，往下是「一张卡占 315px」的大封面列表；1024 宽更怪，主区只有 704px 居中、两侧各空 160px，卡片还是单列大封面，页高 **7097px**。所谓「响应式」只是把 1400px 的版式等比压窄了。
- **根因**：三件事各管一段，谁都没为「手机」单独决策。① 卡片结构是 block（封面在上、正文在下），`aspect-ratio:16/9` 让它随卡宽等比放大 —— 358 宽的卡就配 200px 高的封面；② `<1080` 时 `main.desk.wrap` 仍读旧的 `max-width:704px`（那是「660 正文 + 两侧 22」的容器，桌面那一档才换成 `--frame`），于是 1024 下整片主区缩在一条窄带里；③ 断点只有「几列」，没有「哪种卡」—— 720 到 1079 之间既不是双列、也不是紧凑卡，是「单列大封面」，比手机还浪费。
- **复现**：`node scripts/check-desktop.mjs`。改前 390 的「卡片高度 ≤ 130px」实测 315、`首页总高 ≤ 3600px` 实测 5937；1024 下 `main.wrap` 宽 704 而视口 1024。改后：390 是 92px / 2889px，1024 是两列紧凑卡、页高 2210。
- **断言**：`check-desktop.mjs` 手机段五条 —— `data-device === 'touch'`、**图高 ≈ 卡高（±2px）**、图宽占卡宽 25%–42%、卡高 ≤ 130、首页总高 ≤ 3600；720 与 1024（触屏）两列紧凑卡；1440 必须仍是 16:9（高/宽 ≈ 0.5625）、`data-device === 'mouse'`。注入验证两次：① 把 `.post-card` 改回 `display:block` 并撤掉两列 → 横排 / 卡高 / 总高 / 两列 四条同时红；② 把 boot 里 `dset()` 删掉 → 设备判定两条红。
- **边界**：① **不做 UA 分流**。站点是 `s-maxage=300` 的共享边缘缓存，按 UA 出两份 HTML 就得 `Vary: User-Agent`，命中率被劈成 N 份；同一个坑在主题偏好上已经踩过（偏好不进 cookie）。设备判定只分两层：CSS 媒体查询（版式，`max-width:1079`）+ `html[data-device]`（给 JS 与调试，首帧前在 `themeboot` 里挂好）。② **CSS 不依赖 `data-device`**：脚本被 CSP 拦、爬虫不执行 JS，手机形态也得成立 —— 所以版式判据全在媒体查询里，属性只用于 JS 侧决策（手势、图片策略）。③ **缩略图宽度按卡宽比例（34%）而不是 vw**：卡宽在 390 / 768 / 双列 1024 分别是 358 / 724 / 484，用 vw 算出来的图在这三档是 122 / 148 / 164，768 上文字区空出 500px，卡片被拉成一条。④ **两列的门槛是 720 不是 600**：600 起两列时每列 278、文字区 148，一行摆不下 11 个字（「CI 夹具：缓存与增量构」就要断行加省略号），整列像被切碎的标签；720 时文字区 186，13.5px 正好 13 字/行。⑤ **「图宽占卡宽 25%–42%」单独用会假绿**：图有 `max-width:246`，卡片回到 block 时 246/676 = 36% 仍落在区间内 —— 横排的本质判据是「图撑满卡高」（`flex` + `align-items:stretch`），比例只用来防图喧宾夺主。
- **出处**：`public/style.css`（手机形态三段：`max-width:1079` 横排 / `720–1079` 两列 / `max-width:720` 横幅，以及 `hover:none and pointer:coarse` 触屏段）、`src/themeboot.js`（`data-device`）、`scripts/check-desktop.mjs`、`scripts/test-theme-contract.mjs`（沙箱补 `getAttribute` / `addEventListener` / `innerWidth`）、P-107（写死色值）、P-114（判据要挂真几何）

---

## P-116 手机端侧栏该收起，不是删掉 —— 但 CSS 打不开 details

- **现象**：P-115 把手机列表压到 2287px 之后，作者卡 / 标签 / 最近三块仍然整块摆在列表下面：390 上它们从 2287 再往下延伸 **650px**（`.side-fold-body` 实测高 650），滑到那儿的读者基本不存在。桌面 300px 右栏里这三块是合理的（一屏能并排看），手机上它们只是「复制了一份桌面结构」。
- **根因**：`.home-side` 在 ≤1079 从 `position:sticky` 的右栏变成单列尾部，但**没有任何地方决定「它还该不该占位置」**。三块 `section.widget` 各自有边框、阴影、16px 间距，堆在列表之后就是一个 650px 的尾巴。删掉不行（作者卡是站点身份、最近是导航入口），只能折叠。
- **复现**：`node scripts/check-desktop.mjs`，或直接量：`document.querySelector('.side-fold-body').getBoundingClientRect().height` → 650。改后 390 页高 2287 → 展开 2937（点一下折叠条），收起态下 `.side-fold` 只剩 60px。
- **断言**：`check-desktop.mjs` 四条 —— 390：`sideFoldOpen === false`、折叠条 `display !== none` 且宽 > 100 / 高 ≥ 44、`.side-fold-body > .widget` 仍是 3 张；1920：`sideFoldOpen === true` 且折叠条 `display === 'none'`。**开合状态读 `[open]` 属性而不是计算样式**：CSS 改不了 details 的开合，读高度或 `display` 只能验到「卡片在不在」，验不到「是不是默认收起」。注入验证两次：① 注释掉 JS 的 `syncFold()` → 「侧栏默认收起」红（open=true），其余不动；② 把桌面那条 `display:none` 改成 `flex` → 「桌面侧栏不折叠」红。
- **边界**：① **不能让 CSS 展开 details**：模板写 `open` 是唯一可靠的开态，想让「桌面展开、手机收起」就必须有一处 JS 在小屏移除 `open`（`matchMedia('(max-width:1079px)')` + `change` 监听，跨断点时跟着切）。反过来（模板不带 `open`、桌面用 CSS 展开）不成立 —— `details:not([open])` 的内容不渲染，`display:block` 覆盖不了。② **模板必须带 `open`**：脚本被 CSP 拦、爬虫不执行 JS、或 JS 抛在 `syncFold` 之前时，三块仍是展开的 —— 退化成改版前的样子，不是丢内容。这是选 `<details>` 而不是 checkbox hack 的主要理由（还附带键盘可操作与 `aria-expanded`）。③ **打印不受影响**：`@media print` 里 `.home-side` 本来就有 `display:none !important`，收起态不会漏印半张卡；也因此**没有**为折叠新增第二段 `@media print`（T-08 只许一段）。④ **改完 CSS 必须 `npm run build:sri` 且重启 dev server**：这次漏了重启，浏览器按旧 integrity 拦掉新 CSS，症状是**整站样式全丢**（`--frame` 为空、30 条断言同时红、折叠条 computed `display` 是 UA 默认的 `list-item`），看起来像 CSS 语法错误或选择器写错 —— 实际是哈希没跟上。⑤ **不要用 python 文本模式改 CSS**：Windows 下 `open(..., 'w')` 会把整个文件 LF 改成 CRLF（3287 行全变），diff 变成全文重写；改样式一律用编辑器工具或 `newline=''`，改完 `python -c "print(open(p,'rb').read().count(b'\r\n'))"` 复核一遍。
- **出处**：`public/index.html`（`<details class="side-fold" open>` + `syncFold()`）、`public/style.css`（`.side-fold-bar` 默认 `display:none`，`max-width:1079` 里才是卡片形态）、`scripts/check-desktop.mjs`（`sideFoldOpen` / `foldBar` / `sideKids`）、P-115（手机形态）、P-112（先把几何算清楚再决定放哪）

---

## P-117 右栏「≥1600 才出现」是跟着全站 frame 走的代价，不是物理限制

- **现象**：1440 宽（主流桌面）打开文章页，只有两列：目录 + 正文，右侧空 117px；系列连载与相关文章全被推到正文之后的 **第 15009px**（实测 `worker-render-549-to-96`），等于不存在。同一篇文章在 1920 下右栏贴在第 3 列、sticky 84px。老板问「1440 文章页挑一个方案」，量的第一版结论是「差 52px 放不下」。
- **根因**：右栏断点跟着 `--frame` 走。`--frame` 在 1440 是 1280（`.wrap` 两侧各 22 内边距 → 可用 1236），而三列硬需求 232 + 56 + 660 + 56 + 300 = 1304，放不下；到 1600 档 `--frame` 才涨到 1408（可用 1364）。但「52px 差」这个算法本身是错的 —— 它把文章页当成必须跟首页共用容器。文章页早有独立容器 `main.wrap-post`（`src/index.js:1388` 注入），首页要 1048 主列 + 300 右栏 + 16 缝 = 1364 所以只能 1280，文章页没有这个约束。
- **复现**：`node scripts/check-desktop.mjs`。改前「文章 @1440px」那一段根本不存在（脚本只测 1920）；手工量 `getComputedStyle('.post-article').gridTemplateColumns` 在 1440 下是两值，`.post-side` 的 `top` 是 15009。
- **断言**：`check-desktop.mjs` 把文章页拆成三档独立验 —— 1920 六条（原有）、**1440 五条**（三列 / 右栏 300 / 不压正文卡 / 正文 660 / 无溢出）、**1399 两条**（仍两列 / 无溢出）。`test-typography.mjs` 的 T-11 从「3 档固定列」改成「2 档」：列声明现在只在 1080 与 1400 两处，1600 只放宽容器不再重复写列宽。注入验证两次：① 断点抬回 1600 → 1440 三条同时红（2 列 / 右栏 660 / 栏左 534 压卡右 1234）；② `gap: 56` 改 `40` → 「右栏不压正文卡」红（栏左 1056 = 卡右 1056，呼吸 0）。T-11 单独注入：1400 档的 660 改 700 → 红「宽屏正文列 700px ≠ .wrap 可用宽 660px」。
- **边界**：① **断点必须 ≥1400**。容器 1360 加两侧 padding 44 = 1404，写 1330 会让 1366 也命中三列，而 1366 的 `--frame` 只有 1180（可用 1136）—— 1304 放不下，正文卡直接压到右栏上，页面还不报错。这就是 1399 那条断言存在的理由。② **1360 是算出来的不是挑的**：1304 + 12 余量；1440 视口下页边距 40（首页同宽时是 80），这一档本来小众，换 1440 三列值得。③ **「不压卡」判据用 `body.r + 40` 且门槛 12 不是 0**：正文卡有 `::before` 向外扩 40px（`.post-main` 加 padding 会把 660 压成 580，只能向外扩），gap 56 扣掉 40 只剩 16 —— 门槛取 0 的话 gap 40（呼吸 0，两张白卡粘成一张）也能过。注入②验证的正是这条。④ **`:only-child` 铺满只对 1080 那档的两格栅格有效**：1400 起 `.post-side` 是 `flex-direction:column`，`grid-column: 1/-1` 在那层不生效（也不报错），写在 1400 段等于没写。1080–1399 单卡仍是 322px 宽 + 右侧空 338，已在该段加 `.post-article > .post-side > :only-child { grid-column: 1 / -1 }`。⑤ T-11 从 3 档变 2 档不是降标准：若有人将来在 1600 段又写一遍 `minmax(0, 700px)`，`pxCols` 会变成 3 条、`deepEqual` 照样红。
- **出处**：`public/style.css`（1080 段补 `:only-child`、新增 1400 段、1600 段只剩 `max-width`）、`scripts/check-desktop.mjs`（文章页三档 + 头注释）、`scripts/test-typography.mjs`（T-11 改为 2 档）、P-112（先算几何再决定放哪）、P-113（右栏在 ≠ 右侧不空）

---

## P-118 标签归一要走「数据 / 写入 / 读取」三层；删死规则前先问测试

- **现象**：11-28 全站审计的四条 P0，表面互不相干，实际是同一个形状 —— 修的是「一个产物」，但产物由两三个环节共同决定。① `/api/tags` 同时返回 `cloudflare:7` 与 `Cloudflare:1`，`/tag/Cloudflare` 301 到小写后只列 7 篇，那 1 篇点进去找不到；② `/cat/log`、`/tag/cloudflare` 的横幅右边是 `/og-default.jpg` 被 `object-fit:cover` 裁成「xia Blog」；③ 390 宽下表格 460px、容器 358px，手机不显示滚动条，读者以为只有两列；④ 深色模式 9 张浅色封面原样显示（`filter: none`），像一排发光灯箱。
- **根因**：① 表上的 `UNIQUE(name)` 是 BINARY 比较，写入侧 `normalizeTag()` 到 11 月才 `toLowerCase()`，之前落库的 `Cloudflare` 一直留着；只把 `GROUP BY` 改成 `lower(name)` 会让标签云合并，但 `/tag/Cloudflare` 仍按精确名查、只列一半 —— 数据不并，查询改几处都只是把矛盾挪个位置。② `renderList` 里替换 hero-feature 的条件是 `res.base === '/'`，标签页/栏目页复用同一套骨架却没走这段，于是回落到静态壳写死的 OG 图。③ `.md table { min-width:460 }` 是**故意**的（不把四列压成每列两个字），缺的是「横向还有内容」的提示；手机 overlay 滚动条不给这个提示。④ 封面是脚本按标题生成的浅色渐变图，深色态没有任何处理。
- **复现**：`SELECT name, COUNT(*) FROM tags GROUP BY lower(name) HAVING COUNT(*)>1`；`curl /cat/log | grep hf-img` 看到 `og-default.jpg`；390 宽下 `w.scrollWidth - w.clientWidth` = 102；深色 `getComputedStyle('.post-card .thumb').filter` = `none`。
- **断言**：`scripts/test-tag-names.mjs`（六条，其中两条在 `node:sqlite` 内存库里真跑迁移：插 `cloudflare`/`Cloudflare`/两篇关联 → 跑 0007 → 断言只剩一条、关联 3 条、再插 `CLOUDFLARE` 必须抛错、重放幂等）；`scripts/test-visual-fixes.mjs`（三条源码守卫，判据是精确选择器 + 声明）；`scripts/check-desktop.mjs` 新增八条真浏览器断言（横幅 href 与 src、深色 mode + 两处 filter、表格 `overflowing` 类名 + mask 计算值 + 滚到末尾 `at-end` 撤渐隐）。注入验证五次：去掉并关联 / 索引去掉 NOCASE / `syncTags` 去掉 NOCASE / `at-end` 改名 / 压暗改 0.95 —— 各自变红。
- **边界**：① **加了 NOCASE 唯一索引之后，`INSERT OR IGNORE` 会变成「静默失败」**：写 `Cloudflare` 被索引挡掉，紧接着 `SELECT id FROM tags WHERE name = ?` 精确查不到任何行，那个标签就从这篇文章上消失了 —— 比重复更糟。所以索引和 `WHERE name COLLATE NOCASE = ?` 必须同一次上线，`test-tag-names` 第 3 条守的就是这个。② **迁移与 `schema.sql` 要一起改**：`test-schema` 比对索引集合，少一处会红；`schema:apply:local` 要跑两次验幂等（三步 DELETE 第二次都无行可动）。③ **源码断言数语句时必须排除整行注释**：第一次注入是把 `INSERT OR IGNORE INTO post_tags` 注释掉，「三步都在」那条**仍然绿** —— 正则吃到了注释里的同一行字面量。这是「判据被自己的搜索域喂饱」的又一例（P-061 同族）；`hitsIn()` 改成先过滤 `/^\s*--/` 才抓住。④ **删 CSS 死规则要 grep scripts/**：`.side-toggle` 在 HTML/JS 里零引用，但 `test-admin-nav` 用精确串断言它存在 —— 断言本身就是消费方，删了当场红；`.sk-thumb` 只出现在种子文章正文的演示 HTML 里，也不是死类名。判断「死」要覆盖 public / src / scripts / *.sql，缺一个就误删。⑤ **mask 必须挂在滚动容器本身**：`mask-image` 相对元素 border-box，滚动时渐隐位置不动；在滚动容器里放 `position:absolute` 的伪元素会跟着内容一起滚，做不出固定的边缘提示。⑥ **空态要删 img 节点，不是 `display:none`**：eager 图照样发请求，空栏目页白下 100KB 的 1200×630。⑦ 恢复两条被误删的规则后体积撞线 48297，压注释到 **47822 / 48000** —— 按记账规矩先清再谈抬，这次没抬。
- **出处**：`migrations/0007_tag_name_nocase.sql`、`schema.sql`、`src/api.js`（`syncTags` / `tagHasLivePosts` / 标签过滤 / 后台合并）、`src/index.js`（`renderList` 的 feat 与 is-empty 分支）、`public/app.js`（`bindTableScroll`）、`public/style.css`（mask、is-empty、深色 filter）、`scripts/test-tag-names.mjs`、`scripts/test-visual-fixes.mjs`、`scripts/check-desktop.mjs`、P-116（改完 CSS 要重启 dev）、P-114（判据要挂真几何）、P-061（搜索域投毒）

---

## P-119 「不可见」的三种成因：提示太弱、节点缺失、判据错层

- **现象**：11-28 审计的 P1 六条，现象散在五个页面，根因只有三类。① 390 宽下 20 个代码块 17 个溢出，`::after` 那层阴影弱到看不出来；② 首页卡片 367 / 425 / 450 三种高度混排；③ 窄屏行内代码把 `Server-Timing` 裂成「Server-」「Timing」，胶囊边框断成两截；④ 评论邮箱 placeholder 在 203px 的框里被截成「（不公开，仅」；⑤ 文章页右下角目录与回顶两个浮层竖叠 102px，盖掉正文一行；⑥ `/api/tags` 里 `cf:1` 与 `cloudflare:7` 并存（存量行，`TAG_ALIAS` 只在写入时生效）。
- **根因**：① `::after` 挂在 `.code-wrap` 上，`top:31px` 是按 `.code-head` 的高度写死的 —— 没有头部的块位置就错，而且它自己得画一块 `--bg-soft` 当底色，主题一换就对不上；真正该做的是把渐隐作用在内容上（mask 挂在滚动容器 `pre` 上）。② 摘要节点是条件渲染的（`p.excerpt ? … : ''`），没摘要的卡少两行，grid 把整行拉到最高那张，短卡靠「封面被拉高」补齐 —— 于是同一行里出现三种高度，而封面 `16/9` 本该是固定的。③ 窄屏那档写的是 `overflow-wrap:anywhere` + `word-break:break-word`，任何位置都能断，连字符处自然断，胶囊是一整个 inline box，断了就裂成两截。④ 三个 `input` 在 390 宽下 `flex:1` 挤成 108px 内容宽，placeholder 18 个字约 250px —— 文案和容器都不是这条的错，是「三个并一行」这个排法在窄屏不成立。⑤ 目录胶囊与全站 `.back-top` 各自 `position:fixed`，一个 `bottom:78`、一个 `bottom:18`，没人负责它们的相对位置。⑥ 读写两侧不对称：写入走 `normalizeTag()` 收敛到别名，读路径直接 `GROUP BY t.name` 把库里原样吐出去，存量行不需要任何人做错就一直存在。
- **复现**：`document.querySelector('.code-wrap.overflowing')` 在 390 下存在但 `getComputedStyle(pre,'::after')` 全透明看不出；`[...document.querySelectorAll('main.home .post-card')].map(c=>c.getBoundingClientRect().height)` 出现三个值；`getClientRects().length > 1` 即被拆行的行内代码；`i.clientWidth - padding` 与 `measureText(placeholder)` 比大小；两个浮层的 `getBoundingClientRect().bottom` 差 60 且都压在正文上；`SELECT name FROM tags` 里出现 `TAG_ALIAS` 的键。
- **断言**：`scripts/test-visual-fixes.mjs`（P1 五条源码守卫：mask 变量在、覆盖层没了、placeholder ≤10 字且窄屏单列、`.code-keep`/`.code-long` 两档、摘要节点非条件渲染 + 两条 min-height 同在 1080 档、胶囊 `bottom:18` + `:has` 收掉 `.back-top`）；`scripts/test-tag-names.mjs`（`foldTags` 折叠、sitemap 字段名折叠、`tagAlias` 不截断）；`scripts/test-routes.mjs`（`/tag/cf` → `/tag/cloudflare` 一次跳完）；`scripts/check-desktop.mjs`（真浏览器：1440/1920 卡片与封面各只有一种高度、390 代码块 mask 计算值 + 滑到末尾 `none`、行内代码短串不拆行、胶囊 40px 两段 + 独立回顶 `display:none`、邮箱 placeholder 文字宽 ≤ 内容宽）。注入验证七次：撤 mask / placeholder 改回长文 / `anywhere` 回到通配 / 摘要回条件渲染 / 胶囊回 `bottom:78` / `foldTags` 直接 return / `tagAlias` 改走 `normalizeTag` —— 各自变红。
- **边界**：① **「放不下才断」必须测量，不能按字数猜**：等宽字里全角、连字符、字母宽度都不同；而且要量「这一行还剩多少地方」而不是「它有多宽」—— 前面紧跟一个 `、` 时避头尾规则不允许在它之前断行，77px 的代码照样被挤出右边界（实测右缘 426 > 视口 390）。判据取 `元素右缘 vs 所在块内容右缘`。② **`body:has(.mtoc-btn)` 是降级而非必需**：不支持的浏览器会退回「两个浮层都显示」，是旧观感，不是坏掉；别为了兼容去 JS 里复制一份同样的判断。③ **`mask` 多层的默认合成是 add**，等价于「两层都可见才算可见」—— 折叠态（纵向）与溢出态（横向）同时成立时必须显式写两层，否则后出现的规则整条盖掉前一条。④ **卡片留高只对桌面双列档**：≤1079 是 130px 的横排紧凑卡，`min-height` 一加就破版（`check-desktop` 的 130 那条会红）。⑤ **只改 placeholder 是治标**：把 18 字改 8 字只是把问题推给下一个更长的文案，同时把窄屏三个框改单列，判据才从「文案够短」变成「放得下」。
- **出处**：`public/style.css`（code mask、inline code 两档、card min-height、cmt-form 单列、mtoc 胶囊）、`public/app.js`（`bindCodeScroll` 的 at-end、`bindInlineCode`）、`public/post.html`（胶囊两段）、`src/index.js`（`postCard` 恒出摘要、placeholder、sitemap 折叠）、`public/index.html`（客户端卡片同口径）、`src/taxonomy.js`（`foldTags` / `tagAlias`）、`src/routes.js`（别名 301）、`src/api.js`（`tagsData` 折叠）、`scripts/test-visual-fixes.mjs`、`scripts/test-tag-names.mjs`、`scripts/test-routes.mjs`、`scripts/check-desktop.mjs`、`scripts/check-size.mjs`（第六次上限重定）

---

## P-120 看着像内容问题，其实是容器问题：五处「版式不像坏，但读不下去」

- **现象**：11-28 审计 P2 五条。① 三列表的表头在同一张表里摞到三行（136px 的列塞「/cat/tools 的 Worker 执行时间」），比数据行还高；② 404 的「最近更新」五条标题各据中间，左边缘参差；③ `/series/…` 在 1440 下只有中间 704 一条，抬头只有标题和一行「共 N 篇」，往下半屏空白；④ 归档页主列已收进 1040，抬头仍是整宽 1236，右边多出来的一条正压在 300 右栏上方；⑤ 作者卡头像是一团橙色渐变，在 ink（黑白）主题里像块外来色。
- **根因**：五条都不是「某条样式写错」，是容器选错 + 判据看错层。① 列宽由浏览器按内容自动分，`th` 默认允许折行，长表头于是被摊平；② `.g404` 整页 `text-align:center`，链接是 `display:block`，文字跟着继承居中 —— **li 盒子全是等宽的，量盒子看不出问题，得量文字**；③ `seriesShell` 用的是 `.wrap`（704 = 正文阅读宽），索引页套正文宽度必然留白；④ `.hero` 在 `.arch-shell` 外面，grid 只重排了它下面的三块；⑤ 那团橙**根本不在 CSS 里** —— 是 settings 里的站点头像（一张 14KB 的模糊渐变 PNG），`style.css` 里所有渐变都是 mask 或骨架屏。
- **复现**：`th.getBoundingClientRect().height / lineHeight > 1`；把 `Range.selectNodeContents(a)` 的 `getBoundingClientRect().left` 逐条比，差值就是「参差」的量（量 `li` 全是 0）；`main.clientWidth` 在 1440 下等于 704；`.arch-shell .hero` 与 `#arch-body` 的 `right` 差 300+24 时就是没进 grid；`getComputedStyle('.aw-avatar').backgroundImage` 非 `none` 说明铺的是图不是字母。
- **断言**：`scripts/test-visual-fixes.mjs` 五条源码守卫（P-120）：`.md th` 有 nowrap 且没有全局 `th` 被锁、`.g404-recent` 左对齐 + 首尾行线、`series-wrap` 880 + 查询带 `summary` + `.sp-x`/`.sm-cta`/`.sm-stat` 在模板里、`archive.html` 里 shell 在 hero 之前 + `.arch-rail` 跨 3 行、`.aw-cover` 无渐变且 `.aw-avatar` 用 `--accent-soft` 且不再铺图。`scripts/check-desktop.mjs` 十四条真浏览器判据（表头两档各一行且不溢出、404 文字左缘差 0px、归档 1440/1920 抬头与主列右边界相等且右栏从抬头那行开始、系列页 880 + 3 个统计格 + 每行有摘要、作者卡两张背景都是 `none`）。注入六次全红：撤 nowrap（源码 + 浏览器两条）、404 回居中、查询丢 summary、hero 搬回 shell 外、头像又铺图。
- **边界**：① **`nowrap` 只是把「挤」换成「滑」**，前提是这条链路已经有横向滚动与右缘渐隐；没有的话它会把表撑出容器。而且必须挂在 `.md th` 上 —— 全局 `th` 会连 `/numbers` 的四列索引表一起拉宽，那张表的列宽是另一套口径。② **`.series-page li:first-child{border-top:none}` 这类规则特别难查**：选择器打得中元素，但边框画在 `a` 上，li 从来没边框，于是列表自身那条 `border-top` 与首行的线叠成 2px。类名扫描（P-119 用过的那套）只找「零引用类名」，抓不到「规则在、选择器不命中」。③ **先找真正的来源再改 CSS**：作者卡那团橙是上传的图，改 `.aw-cover` 的渐变只是顺带；反过来如果只改 CSS，症状会一直在。④ 审计里写的修法不一定就是最小改动 —— 「换成首字母 + token 底色」意味着作者卡不再显示站点头像（顶栏那枚 27px 保留），这是产品取舍，记在这里免得下一个人当成 bug 改回去。
- **出处**：`public/style.css`（`.md th` nowrap、`.g404-recent` 左对齐、`.aw-cover`/`.aw-avatar`、`.series-wrap`/`.series-mast`/`.sm-*`/`.sp-main`/`.sp-x`、`.arch-shell > .hero` 与 1440 档 grid-row 改写）、`public/archive.html`（hero 进 shell）、`public/index.html`（作者卡字母砖，去掉 `.has-img` 与 `.aw-dot`）、`src/index.js`（`seriesRows` 摘要行、`monthSpan`、抬头、`seriesShell` 主容器类、系列查询带 summary）、`scripts/test-visual-fixes.mjs`、`scripts/check-desktop.mjs`、`scripts/check-size.mjs`（第七次上限 49000 → 50500）、`src/theme-contract.js`（TC-44 影响面 150 → 152）

---

## P-121 派生实体没有实体表：给 6 个字符串建 CRUD，不如往 settings 塞一条 JSON

- **现象**：审计 P2 第 13 条修完版式后，系列页仍只有「共 4 篇 · 最近更新」，读者进来看不到这条线讲什么。库里 `posts.series` 是自由文本，`GROUP BY` 出来的「系列」没有任何地方能存描述。
- **根因**：系列不是实体，是派生视图。选项看似三个 —— 建 `series` 表 / 在 `posts` 上加 `series_intro` / 写死在代码里 —— 但前两个把「6 个字符串的说明」抬成一等公民，要连带 CRUD、孤儿行、缓存失效、迁移闸门；第三个让改一句话等于发版。真正需要的是「后台可改、即时生效、有一处能读」。
- **复现**：写一条简介后刷新页面仍是旧的（读缓存没失效）；或后台提示保存成功但 `/series/<name>` 的 JSON-LD 里根本没有 `description`；或普通作者打开系列面板看到管理员输入框，点了 403。
- **断言**：`scripts/test-series-intro.mjs` 18 条。`node:sqlite` 真跑存储层（写→读回、**写完立刻读必须拿到新值**、坏 JSON 不 500、不存在的系列名拒写、120 字上限、空值删键与改名死键清理），路由/渲染/后台用行首锚定 + 唯一计数锁接线。九次注入全红：漏清缓存 / 超长不拒 / 死键不清 / 鉴权降级为 `requireUser` / 漏 `bust` / 公开接口不回传 intro / `page-sub` 漏 `esc` / LD 漏 `description` / 后台缺输入框。
- **边界**：① **写路径必须直读 DB 再写回**，不能走 30s 读缓存 —— 否则一次保存把上一版 JSON 写回去，界面说成功、内容没变。② 简介在**写入层**只去控制字符、不转义，`page-sub` 出口统一 `esc()`；写入层转义会让库里存 HTML 原文，换一个出口就漏。③ `meta description` 走 `seriesShell` 的 `esc(desc)`，`page-sub` 走已转义的 `sub`，两处口径不同，别把 `esc` 从一个挪到另一个。④ `GET /api/series` 是公开接口，简介本来就在页面上是公开信息，随它回传省一个鉴权端点；**写**才必须 `requireAdmin`。⑤ 系列改名/删空后旧键靠「下一次保存时按现存系列集合过滤」回收，不需要定时清理任务。⑥ 不为 6 个字符串建表不等于永远不建：真要系列封面、独立 slug 或系列级 RSS 时，从这条 JSON 迁到表仍是一次性脚本，成本不比现在直接建表高。
- **出处**：`src/series-meta.js`（`KEY` / 30s TTL / `normalizeSeriesName` / `normalizeSeriesSummary` / `parseSeriesMeta` / `setSeriesSummary`）、`src/api.js`（`PUT /api/series/meta` 与 `GET /api/series` 的 intro 回填）、`src/index.js`（`serveSeriesPage` 四处、`serveSeriesIndex` 一行）、`public/editor.html`（`view-series` 双区 + `loadSeriesOptions` + 保存监听）、`public/style.css`（`.si-*`）、`scripts/test-series-intro.mjs`、`AUDIT-2026-11-28.md`（方案 A 的取舍记录）。

---

## P-122 外部补丁的选择器锚点是另一套仓库：按效果落地，不照贴

- **现象**：老板转来一份「简约化五条」补丁：删 body 的 `radial-gradient ×2 + background-attachment: fixed`、`anzhiyu` 主题 `--radius:16px` → 10、`.post-card{border-radius:20px}`、`translateY(-5px)` 蓝紫双层阴影、`@media print` 整段新增。实测本仓库这五处锚点**一处都不存在**：主题只有 7 套（paper 内联 + ink/forest/ocean/plum/mono/edge 六个文件），anzhiyu 早已下架；`radialGradient` 0 处；`.post-card` 用 `var(--radius)` 且基础 hover 早已无位移；`@media print` 有完整块（token 洗白 + 隐藏浮层 + 代码展开 + `a::after` 印 URL + 窄屏溢出修正）。
- **根因**：补丁是按「选择器文本」写的，不是按「效果」写的。它假设的是一个还在用大圆角、光晕背景、空白打印样式的旧版本；照贴会新增一堆永不命中的死规则，并把已有打印块的 `!important` 洗白覆盖掉（六套皮肤的 `:root[data-theme=...][data-mode=dark]` 权重 (0,3,0)，比新增块的 (0,1,0) 高，结果就是 ink + 深色打印仍是深底浅字）。
- **复现**：直接 `git apply` 那份补丁 → `check:size` 撞线（死规则也占字节）、`test-theme-contract` 报未知主题、打印预览回到深色底。或者更隐蔽：`.md a` 被补成 `color-mix(var(--muted) 45%)`，把本仓库已有的 `var(--line-strong)` 静态下划线**换淡**，在暗色底上反而更难认。
- **断言**：`scripts/test-visual-fixes.mjs` 四条（P-122）：`.md a` 静态下划线 + focus-visible 与 hover 同规则、首页卡 `border-radius: var(--radius)` 而非写死 12px、首页卡 hover 无 `transform` 且封面不缩放、打印块内 `.md pre.code-block` 有 `#f5f5f5 !important`。五次注入全红（撤 focus-visible / 圆角写回 12px / 位移回来 / 封面缩放回来 / 打印底色撤掉）。
- **边界**：① **先核实锚点再贴补丁**：`grep -rn` 一下选择器、`/api/site` 看真实 `theme`、`curl` 看 `theme-color` —— 这两条颜色值 (`#f7f9fe`/`#14161d`) 是 **paper** 的 `--bg`，不是 anzhiyu；`THEME_BG` 里根本没有 anzhiyu 键。② **`--radius` 是主题契约 token**（`src/theme-contract.js` 的 `CONTRACT_CORE`），七套主题各有自己的值（paper 12 / ink 5 / forest 16 / plum 18 / edge mono 6 / ocean 12），不能全局改成 10：正确做法是让首页卡写死的 12px 改走 `var(--radius)`，这样 plum 的 18px / ink 的 5px 才不会被首页吃掉。③ **打印块追加必须 `!important`**，否则皮肤文件加载顺序决定打印颜色（详见 `PITFALLS` 打印段与 `style.css:2218` 的注释）。④ 补丁里的「正文链接底线 `--muted 45%`」在本仓库是**降级**：已有 `var(--line-strong)` 更清晰、且派生自主题；只补 `:focus-visible`，不替换底线颜色。⑤ 位移去掉后，触屏段 `@media (hover:none)` 里的 `transform:none` / `:hover .thumb{transform:none}` 变成死规则，要一起删 —— 否则 CSS 预算白占。
- **出处**：`public/style.css`（`.md a:hover,:focus-visible`、`main.home .post-card` 的 `var(--radius)`、hover 改 border+bg、触屏段收窄、打印 `.md pre.code-block` 浅灰底）、`scripts/test-visual-fixes.mjs`（P-122 四条）、`src/theme-contract.js`（`--radius` 是 core token）、`src/assets.gen.js`（`THEME_BG` 派生 theme-color，anzhiyu 不存在）。

---

## P-123 圆角归一要分层，不能一刀切；取样必须先绕缓存

- **现象**：老板先据一份带 `anzhiyu` 的旧 CSS 判「简约只到四成」，后来发现自己用 `web_fetch` 抓了不带 query 的 `/style.css`，命中 CF 边缘旧副本；绕缓存后确认当前基线是 `theme: paper`、无 anzhiyu、无 body 光晕、打印块 981B。真正的问题是**圆角有 15 种取值**：`12px` 24 处、`10px` 20、`6px` 13、`8px` 12、`14px` 6、`9px` 5、`5px` 8……另有 `var(--radius)` 9 处、999px 17、50% 24。
- **根因**：圆角数值分散在「大容器 / 小元素 / 形状」三种语义里，一刀切到 10px 会让 `5px`（代码角标）、`6px`（色点）、`8px`（小徽章）这 37 处变胖、边缘糊在一起；只改主表又会在 ink(5) / plum(18) 主题里留下「大容器 18px、小元素 6px」的新不一致。
- **复现**：量 `getComputedStyle(el).borderTopLeftRadius`，同一页能同时出现 18 / 12 / 9 / 6 / 3px；切到 plum 主题后走 `var(--radius)` 的 10 处跟着变 18px，硬编码 12px 的 24 处不动 —— 主题内部自己就不齐。
- **断言**：`scripts/test-visual-fixes.mjs` P-123：独立计数 `border-radius: Npx` 只剩 `{10,6,999}`，999 ≥17、50% ≥24、10px ≥62（**下界取基线值，不是「有几个意思一下」**），各主题文件 + 基准的 `--radius` 全是 10px。源码注入 7 次全红（大容器回 12、小元素回 5、50%→10、999→10、10px→6、plum token 回 18、基准回 12）。`scripts/check-desktop.mjs` 加 5 条真浏览器判据（首页大卡 10、右栏组件 10、分类胶囊 999、行内代码 6、hover 位移 0.0px/none）；两次真浏览器注入全红（圆角回 12px、位移回 -3px）。
- **边界**：① **判据下界不能随手取小**：第一版写 `>= 20` 守 50% 圆点，把一处改成 10px 后剩 23 处照样绿 —— 假绿。收紧到 ≥24（当前基线）才红；同理 999 用 ≥17、10px 用 ≥62。② **`padding` / `margin` 里的 12px 不能动**：批量替换必须锚 `border-radius:` 前缀，不能以数值全局替换。③ **主题 token 必须同值**：`--radius` 是 `CONTRACT_CORE` 的一环，七套文件各自定义；只改主表 `:root` 会让主题内部两套大容器圆角并存，所以各主题文件一起改（代价：ink 的 5px 锐利、plum 的 18px 圆润被抹平，这是「归一」的必然取舍）。④ **取样纪律**：任何基于线上 CSS 的结论都必须绕缓存（带 query / cache-buster）并附 `/api/site` 的 `theme`、`mode` 佐证；单一 URL 的响应用在边缘缓存上不等于当前产物。⑤ TC-44 基线**没变**：圆角不在 `--muted` 影响面里，不要为了「同步基线」去改一个不需要改的数字。⑥ **`>=24` 是精确值不是估算**：全文含 `50%` 的 `border-radius` 只有 `50%` 一种写法，严格匹配 `border-radius:\s*50%\s*[;}]` 也是 24（全文 `50%` 共 37，其余 13 处在 `left` / `background-position` 等属性上，正则已锚属性名，不会误计）。**唯一未来风险是多值写法**：有人写 `border-radius: 0 50% 50% 0` 做半圆胶囊（当前 0 例），计数掉 1 会被误判成「删了圆点」；真出现时先确认是不是写法变了，再决定是否改判据。⑦ **24 处的分布**：后台/编辑器作用域精确 9 处（`.pub-switch input::after`、`.doc-tab .dt-dot`、`.save-state .pulse`、`.admin-ava`×2、`.stat-page .sv-summary-dot`、`.tl-yhead::before`、`.tl-item::before`、`.checklist .ck`），`.cmt-sk .sk-ava` 是评论骨架屏，归属前台或后台决定它是第 10 处；其余 14–15 处在前台。**现在维持 `>=24`，不换「关键选择器 + 宽松下界」**：那份清单会腐化（新增圆点得记得登记），等于把「会红」换成「会静默漏」。⑧ **清理后台时的既定方案（预先定死，届时不再重新论证）**：按页面实测归属，后台圆角恰好 **8 处**（`.pub-switch input::after`、`.doc-tab .dt-dot`、`.save-state .pulse`、`.admin-ava`×2、`.stat-page .sv-summary-dot`、`.ava-drop`、`.checklist .ck`），前台 **16 处**；`.tl-yhead::before` / `.tl-item::before` 属归档页、`.cmt-sk .sk-ava` 属文章页评论骨架，都不是后台。**默认同步基线**：清掉几处就把 `>=24` 改成新精确值（全清即 `>=16`），同时在⑦旁记下这次的 commit 与删除清单，不维护选择器白名单。只有两种情况换守卫：① 出现 `0 50% 50% 0` 这类多值写法 —— 把计数正则改成「声明内含 50% token」（`border-radius:\s*[^;}]*50%`），仍是机械计数；② 清理后仍频繁因形状类改动误红 —— 才上关键选择器清单，并接受它会腐化。
- **出处**：`public/style.css`（大容器 42 处 → 10px、小元素 27 处 → 6px、`:root --radius: 10px`）、`public/theme/*.css`（七个 `--radius` 全 10px）、`scripts/test-visual-fixes.mjs`（P-122 / P-123）、`scripts/check-desktop.mjs`（⑭ 圆角与 hover 真浏览器判据）、`src/theme-contract.js`（`--radius` 是 core token）。

---

## P-124 首页精选卡秃不是模板的问题，是查询没取列；预算只认本机实测

- **现象**：首页「不知道从哪读起」三张卡只有序号 + 标题，下面的十张常规卡却带着「549 和 96 之间隔着两个变量」这种带数字/对照/结论的强文案。同一页两种信息密度，最该抓住新读者的位置反而最空。
- **根因**：`pickPosts()` 只 `SELECT slug, title, category, published_at` 四列 —— 摘要、标签、阅读时长根本没进结果集，模板拿不到就没得渲染。这不是样式取舍，是数据缺口。老板要给「加日期/时长/标签」补 CSS 的想法当场被推翻：加规则也变不出没取回来的列。
- **复现**：`curl` 首页 HTML 看 `<section class="picks">`，每条只有 `.pick-n` + `.pick-t` + `.pick-m`；把 `p.summary` 从 SELECT 拿掉，模板写得再满也是空摘要。
- **断言**：`scripts/test-picks.mjs` 五条（P-124）：三篇 slug 固定有序、四列取全且 `p.summary` 优先、阅读时长共用 `CONTENT_LEN` 唯一源（api.js 里 export 一份、局部副本 0 份）、模板四个节点都在且不用 `.excerpt`、`.pick-m` 死规则已清。四次注入全红：sp-x 换成不存在的类 / 摘要列拿掉 / CONTENT_LEN 局部副本加回 / `.pick-m` 规则加回。
- **边界**：① **落点按 SSR 链路，不按文件名**：这块在 `src/index.js` 的 `picksHtml()`，`public/index.html` 的 `card()` 只服务搜索/分页，首页首屏有 SSR 时 `load()` 根本不跑 —— 改 `index.html` 是白改一轮。② **`.excerpt` 只在 `.post-card` 后代下生效**，`.pick` 没有那个祖先，抄过去是死规则；独立规则 `.sp-x`（单行 clamp + muted 12.5px）才是正解 —— 类名的存在不等于规则生效，要看选择器链。③ **三篇 `summary_src` 实测全是 `manual`**（线上 D1 + 本地 D1 一致），摘要是手填导语且自带数字；正文首段 `extractExcerpt` 反而抽出 `结论` 标题残片和被吃掉的行内码，所以 `p.summary || extractExcerpt(...)` 的优先级不能反。④ **阅读时长同口径**：`CONTENT_LEN` 从 api.js 导出一份，`archiveData` / `listPosts` / `pickPosts` 共用；同一篇文章在列表和精选显示两个时长就是缺陷。⑤ **`GROUP_CONCAT` 顺序不保证**：与列表共用同一条 `TAG_AGG`，行为一致；断言不依赖标签顺序，快照类比对按集合而非字符串。⑥ **`.pick-m` 元素删了就把规则一起删**：空规则是给后来者的误导线索，和「看起来是事实但已经不是」同一族。删掉一处 `var(--muted)` 后 TC-44 影响面从 152 同步降到 151。⑦ **预算以本机 `npm run check:size` 实测为准，不引用会话里记过的数**：这一轮实测 `style.css` gzip 50202 / 上限 50500（余量 298 B），老板此前一直引的 38926 / 74 B 是旧取样 —— 活的反例。余量会被无声吃掉（十几轮从 38906 涨到 50202），「先 probe 再决定」在新规则块上已经等于没戏。⑧ 改 CSS 必跑 `npm run build:sri` 并重启 dev server，否则 integrity 对不上、浏览器拦新样式。
- **验收边界（老板补）**：**合成真值不能当验收**。因为本地模拟库缺第三篇 `editor-markdown-xss`，回贴的三卡 HTML 是「线上 D1 真值 + 仓库 `picksHtml()` 原函数合成」——它对「模板逻辑对不对」够用，对「线上显示对不对」不够：`esc()` 转义、CSS 类真生效、`.sp-x` 那行 clamp 会不会在真浏览器里截成两行，合成一个都验不到（P-100 同族：验脚本逻辑 ≠ 验产物）。**发版后的验真必须 `curl` 线上裸 `/`（绕缓存 + 等 `s-maxage=300` 窗口过），grep 三张卡里真有 `sp-x` 和 `tl-dim`** —— 不是看 200，是看那两个类真出现在边缘吐出的 HTML 里。这同时是种子库镜像的实证：本地缺行而线上有，是 `DEPLOY.md` 环境差表里「主域本地才有、线上没有对应物」那层的**反面**——这次是线上有、本地没有，别用一方推断另一方。
- **出处**：`src/index.js`（`PICKS` / `pickPosts` / `picksHtml` / `applyList` 的 `<!--LIST-->` 注入）、`src/api.js`（导出 `CONTENT_LEN` / `TAG_AGG` / `splitTagStr`，删两处局部 `CONTENT_LEN` 副本）、`public/style.css`（`.picks` / `.pick` / `.sp-x` / `.pick-m` 清理）、`src/theme-contract.js`（TC-44 影响面 152 → 151）、`src/assets.gen.js`（build:sri 重算）、`scripts/test-picks.mjs`、`DEPLOY.md`（种子库镜像 + 合成真值不算验收）。

---

## P-125 页脚版本号：展示号不显示，真源留给 git tag

- **现象**：页脚 `© 2026 Exia Blog · v1.2.6`，线上 tag 已到 v1.2.10 —— 一个把 CLS 量到 0.0176 的站，页脚挂着三个版本之前的号。这是全站唯一一处对外说谎的文字。
- **根因**：`src/version.js` 的 `SITE_RELEASE` 手工维护，而 `package.json` 的 `version` 从 v1.2.6 起就没跟过 tag。`test-site-footer.mjs` 原来那条断言锁的是「页脚版本 = package.json 版本」—— 两边一起不动，断言永远绿，对外却一直是旧号。P-106 说的是「package.json 不是版本真源、别去对齐」，不是「页面上可以一直显示错的号」。两个解法选「不显示」：展示版本对读者没有信息量（版本号是给维护者看的，维护者要的是 git tag + Release），不引构建期 `git describe` —— 多一条构建链路，解决的却是读者根本不看的问题。
- **复现**：发版前 `curl -s https://miu.sryze.cc/ | grep -o 'v[0-9]\+\.[0-9]\+\.[0-9]\+'` 得到 `v1.2.6`，而 `git tag --sort=-version:refname | head -1` 已是 `v1.2.10`；两者由 `SITE_RELEASE` 与 `package.json` 分别维护，旧断言只检查这两者相等，因此永远对不上 tag 也不会红。
- **断言**：`scripts/test-site-footer.mjs` 那条从「必须显示且等于 package.json」翻转为「不显示 + 死代码清掉 + semver 不进资源版本号」。四次注入全红：页脚版本号加回 / `version.js` 复活 / 死 import 加回 / `assetVersion()` 改成读 semver；还原 9/9。判据落在 `siteFooter` 函数体切片、`existsSync` 与 `assetVersion` 函数体，不落在「字符串 `SITE_RELEASE` 不存在」这种自造符号上（假绿形态之一）。
- **边界**：① 旧断言注释里的「CSS 预算只剩 27 B / 39000」是 P-124 已作废的旧取样，别再引用；预算只认本机 `npm run check:size`。② semver 不许进 `?v=` 这条纪律保留：`assetVersion()` 只从 `env.SITE_VERSION` / `env.CF_VERSION_METADATA.id` 取，内容哈希仍出自 `assets.gen.js`。③ 页脚去版本不碰 CSS，不触发 `build:sri`；但改了 SSR HTML，验收要抓真 SSR（本地实测 `© 2026 Exia Blog`，无版本号）。④ `package.json` 的 `1.2.6` 没动：它是 npm 包字段，既不是展示号也不是版本真源。
- **出处**：`src/index.js`（删 `SITE_RELEASE` import + 版权行去版本号）、`src/version.js`（整文件删除）、`scripts/test-site-footer.mjs`（断言翻转，删 `ver` / `pkg` 读取）。

---

## P-126 篇数口径：页面本来就自洽，缺的是跨出口对账

- **现象**：老板记的是「栏目加起来 20、分页 20、实际公开 40，页面不解释这个差」。实测线上七出口全报 **21**：`/api/posts` total=21、`/api/categories` 四栏合计 21、sitemap `/p/` 21 条、RSS `<item>` 21、首页 / 归档 / 栏目页文案都是 21；`COUNT(*)` 全库 43。`40` 是真的，但来源是 `public/cards/` 的 **40 张标题卡**和两篇文章正文里的历史快照（`21-workers-blog-pillar.md` 写「20 篇」、`45-rin-permission-model.md` 写「线上 40 篇」）——不是任何一处实时篇数统计。
- **根因**：数字本身没打架，但七个出口各写各的提取逻辑，没有跨出口对账；一处改了口径，其余六处不会报错、浏览器也看不出来。另有一处结构性差源：`src/api.js` 的 `/api/categories` 把未归类文章计入 `uncategorized`，而 `src/index.js` 的 `catCounts()` 用 `if (!slug) continue` 直接丢掉——现在没有未归类文章所以数字一致，将来有一篇就会差。
- **复现**：`node scripts/check-counts-live.mjs` → `api=21 categories=21 sitemap=21 rss=21 home=21 archive=21 categoriesPage=21`。反证：`curl -s https://miu.sryze.cc/ | grep -o '共 [0-9]* 篇'` 与 `git tag` 无关，只反映公开闸门。
- **断言**：`src/count-consistency.js` 纯函数 + `scripts/test-count-consistency.mjs` 十条（七出口各自漂移成别的数都红、全出口抽不到不算一致、未归类必须计入栏目合计），三次源码注入全红：去掉 `bad` 守卫 / `categories` 丢掉 `uncategorized` / sitemap 坏响应算 0 篇。`scripts/check-counts-live.mjs` 挂进 `check:live` 打真产物，恒定两条输出。
- **边界**：① 篇数只认本机与线上实测，不引用会话里记过的数（P-124 同款活反例）。② **单出口抽不到时 `distinct` 也会多一个 NaN**，弱判据 `consistent===false` 照样绿 —— 得构造「七处全抽不到」让 `distinct` 只剩一个 NaN，才能证明 `bad` 真的参与了判定。③ 错误页不是 0 篇：`sitemap` / `rss` 先验根元素 `<urlset>` / `<rss>` 再数，否则 500 页会被静默读成「0 篇公开文章」。④ 失败时才冒出来的第二条断言会让报告条数随结果漂移，和 skip-as-pass 同族，改成恒输出。⑤ **SSR 丢未归类已修掉**（见下段），不再是「将来会红」的隐患。
- **SSR 与客户端同源（后续修复）**：`src/index.js` 的 `catCounts()` 原本 `if (!slug) continue` 直接丢未归类，与 `/api/categories` 的 `uncategorized` 口径不一致。改成返回 `{ counts, uncategorized }` 累计带回；合计文案抽成 `src/count-consistency.js` 的 `catTotalText(catCount, summed, uncategorized)` 一份，`/api/categories` 返回 `totalText`，SSR 的 `renderCats` 与客户端 `syncCatCounts` 都消费它 —— 客户端不再自己 `reduce` 求和。有未归类时页面显式写「4 个栏目 · 21 篇（含 1 篇未归类）」，把「四格加起来 ≠ 合计」直接解释掉，而不是让数字自洽但读者仍困惑。断言扩到 13 条（含 SSR 不丢、客户端不自求和、文案括注），三次源码注入全红。**实测样本**：本地模拟库恰好有 4 篇未归类，本地七出口全 19、SSR 合计「4 个栏目 · 19 篇（含 4 篇未归类）」；线上无未归类，全 21。又是种子库镜像的一层（这次本地有、线上没有，与上轮方向相反）。
- **出处**：`src/count-consistency.js`、`scripts/test-count-consistency.mjs`、`scripts/check-counts-live.mjs`、`package.json`（`test` / `check:live` 挂载）。

---

## P-127 标题里的数字有两种：「结论」和「专名的一部分」

- **现象**：按最直觉的写法「抽标题里第一个数字序列」实现，`D1 报错 no such table` 会抽出 `1`、`R2 图片链路` 抽出 `2`、`Authorization Code：为什么要绕一个 302` 抽出 `302`，`103 Early Hints` 抽出 `103`，`越界页码 200` 抽出 `200`。这些数字一旦按设计放大到卡片近半高，出现的是「D1 的 1」占了版面主角 —— 把产品名和技术专名当成了战果。
- **根因**：标题里的数字分两类，一类是结论（`549ms → 96ms`、`0.0176 → 0`、`182px`、`1100 次`、`20 分钟`），一类是专名（`D1`、`R2`、HTTP 状态码、`OAuth 2.0`、`v0.9`）。「第一个数字序列」这个规则本身分不出这两类，而且站内真实标题里专名数字出现得比战果数字更早（`D1、KV、R2 到底谁快：1100 次调用` 里前三个数字全不是战果）。
- **复现**：`node --input-type=module -e "import {pickStat,statText} from './src/stat.js'; console.log(statText(pickStat('Authorization Code：为什么要绕一个 302 才把 token 给你')))"` → 期望空字符串。全量覆盖：`node scripts/test-stat.mjs`；对线上 40 篇公开标题跑一遍，命中 **8 / 40**（20 分钟 / 549ms→96ms / 4 小时 / 10 万 / 1100 次 / 0.0176→0 / 16 行 / 4 次），其余 32 篇抽不到，卡片保持原纯标题版式。
- **断言**：`scripts/test-stat.mjs` 24 条挂 `[P-127]`。抽取侧只认「数字+单位 / 小于 1 的小数 / 对比对」，前边界排除字母紧贴（挡 `v0.9` 这类小版本号），版本号 `2.0` 跳过继续找（不是 `return null`，否则 `OAuth 2.0 … 20 分钟` 会漏掉真量）。九次注入全红：去前边界 / 版本号改 `return null` / 对比对去掉单位校验 / `splitQty` 不去空格 / `index.js` 抄一份正则 / `statHtml` 挪到 h1 之后 / 字号改 30px（与 h1 落差不足）/ 再加一条 `.post-stat` 规则 / 字号判据退回绝对档。**字号那条已从「绝对 28–32 档」改成「与 h1 的落差 ≥8px」**：绝对档锁的是某次取值快照，h1 从 32 改到 34 它就红，而真正要守的是「数字不当第二个标题」这个关系；绝对带只留 20–26 兜底。这一改也是被红逼出来的 —— 改字号那次只跑了 CSS 子集断言（没跑 `test-stat`），提交出去其实红了两小时。
- **边界**：① 前边界挡的不是 `D1`（`D1` 的 1 后面没有单位，本来就抽不到），而是 `v0.9` —— 第一版注释把它写成「专挡 D1」，注入时才发现去掉它 D1 反例照样绿；判据与注释都按实测改正。② 抽取实现只有 `src/stat.js` 一份：构建期由 `gen-cards.mjs` 算好 `stat` 字段传给 Python，运行时由 `src/index.js` 直接调用；Python 只排版不解析。两份正则各写一遍，就会出现「卡片放大 549ms、文章页显示 20 分钟」的同源不同值。③ 覆盖率只有 20%：不做「没有数字也硬塞一个」，抽不到就不渲染，不占位。
- **出处**：`src/stat.js`、`scripts/test-stat.mjs`、`scripts/gen-cards.mjs`（`statPayload`）、`scripts/gen-title-cards.py`（`draw_stat_body`）、`src/index.js`（`post-head` 的 `.post-stat`）、`public/style.css`（`.post-stat` 字号 30px 档）、`src/theme-contract.js`（TC-44 影响面 151 → 152）。

---

## P-128 委派层失联：SERVFAIL 既不是 DNSSEC，也不代表域名到期

- **现象**：`miu.sryze.cc` 全设备打不开，手机 Chrome 报 `DNS_PROBE_FINISHED_NXDOMAIN`，本机 `fetch` 5ms 就 `fetch failed`；同一时刻 `exia.de5.net` 正常解析、`301` 到那个打不开的域；强制 `--resolve` 到 Cloudflare IP 拿到 `200 / 40184B`、证书 `CN=miu.sryze.cc` 有效期到 2027-01-29。NS、SOA、A 三样一起查不到，看起来像「域名没了」。
- **根因**：注册局 RDAP 显示 `sryze.cc` 的委派在 `2026-11-29T10:36:13Z` 被改成 `ns1/2/3.stackryze.com`，三台的 A（`165.227.92.220` / `45.142.178.25` / `152.67.176.100`）53 端口全部不应答，既不吐 NS RRset 也不吐 SOA —— 标准 lame delegation。递归只能回 SERVFAIL，部分解析器把「权威不应答」翻成 NXDOMAIN，Chrome 再渲染成 `DNS_PROBE_FINISHED_NXDOMAIN`。域名本身完好：Porkbun 注册、到期 `2028-02-16`、status 只有 `client delete/transfer prohibited`、`secureDNS.delegationSigned: false` —— 「到期被暂停」「DNSSEC 验不过」「Cloudflare 挂了」三条假说全部落空。
- **复现**：`node scripts/check-dns-delegation.mjs sryze.cc` → 事故形态 exit **1**，并逐台打印 NS 探针；健康对照 `node scripts/check-dns-delegation.mjs de5.net` → exit 0（`a/b.ns.dnshe.org` 两台都答 SOA）；未注册对照 `… .invalid` → exit 2。不联网判定：`--selftest`。
- **断言**：`scripts/check-dns-delegation.mjs` **七种退出码**（0 正常 / 1 lame delegation / 2 未注册 / 3 注册商挂起 / 4 DNSSEC / 5 无法判定 / **6 分线路不可达**），判据不落「SERVFAIL 就报警」，而是先 RDAP 排除未注册与挂起、再逐台探委派 NS 的 SOA、再用 `delegationSigned` 区分 DNSSEC、最后查**四家公共解析器**能不能真取到 A。`--selftest` **九条快照**（事故现场 / 未注册 / clientHold / DNSSEC / 未签名但递归全挂 / 健康 / 分线路不可达 / NODATA / 四家挂一家）。**五次注入全红**：删 lame 分支 → 事故快照判 5；去掉 `delegationSigned` 条件 → 「未签名但递归全挂」被误判成 4；阈值改 0（永不触发）→ 分线路快照判 0；`rsOk` 只看 status 不看 count → NODATA 快照判 0。
- **2026-11-29 补的 ⑥ 与它的由来**：旧版只有本机探针，而**本机探针只代表一条线路**。当天实测 ns1/2/3 三台对本机 SAO 全应答、ns2/ns3 还能答出 `A 104.21.32.212`，工具据此报 exit 0「委派正常」；同一时刻 Google / 阿里 / 腾讯三家 DoH 对 `miu.sryze.cc A` 全是 SERVFAIL，国内用户**全部打不开**。判据必须落在「四家公共解析器至少 3 家真取到 A」（<75% 判 6），并且 `count>0` 不能省 —— NODATA（status 0 但答案空）在用户那里和 SERVFAIL 没区别。
- **边界**：① **SERVFAIL 是共用返回码**，权威不应答与 DNSSEC 验不过都吐它，单看分不出来；判据要么落 RDAP 的 `delegationSigned`，要么看 DoH 的 `extended_dns_errors`（Google 事故时返回 `info_code: 22, At delegation sryze.cc` = 无可用权威）。② **「能打开」可能只是缓存**：事故当天 Cloudflare 递归仍回 `NOERROR`（`104.21.32.212` / `172.67.187.124`，TTL 300），而 Google 已 EDE 22 —— 委派 NS 的 TTL 是 `172800`（48h），缓存陆续过期后会再次全断。20:55 复核：委派仍是那三台死 NS，站点靠缓存活着，**不是修好了**；验收只认权威探针，不认浏览器。③ **可解析性与可用性分开验**：`--resolve` 到 CF IP 拿 200 证明 Worker / 证书 / CDN 都在，只断 DNS 一条腿 —— 这个区分决定处置是「改 NS」还是「回滚部署」，别混。④ **切备用域顺手关掉了发版闸门**：`scripts/deploy.mjs:58` 与 `check-live.mjs:16` 都把目标写死 `https://miu.sryze.cc`，`SITE_ORIGIN` 切到 `exia.de5.net` 后体检打不到默认主域、报「域名不可达」；那是没跑成不是通过，得手工 `node scripts/check-live.mjs https://exia.de5.net` 补跑并单独记账。**2026-11-29 已修**：新增 `scripts/site-origin.mjs`，`check-live` / `check-sitemap` / `check-numbers-live` / `check-counts-live` / `perf-vitals` / `admin-autologin` 全部从 `wrangler.jsonc` 读主域；两个 npm script 也不再带域名。同一天踩到的第二现场：`check-sitemap` 的 `base` 还是旧域、`locs` 已经是新域，那条「首页/归档/栏目总览都在列表里」假红了一轮 —— 判据的两个输入来自不同版本的域名，比「打不到」更难读。⑤ 兜底期间别重出标题卡：`scripts/gen-title-cards.py` 从 `SITE_ORIGIN` 取域名，会把临时域烤进 40 张 PNG。⑥ 回滚就是同一个动作反过来：`wrangler.jsonc` 的 `SITE_ORIGIN` 改回 + `npm run deploy` 一次。
- **出处**：`scripts/check-dns-delegation.mjs`（新增）、`wrangler.jsonc`（`SITE_ORIGIN` 两次切换：`90fbbb0` → `63b500c`）、`DEPLOY.md`、`.workbuddy/memory/2026-11-29.md`、P-085（同域名两出口只差一行的邻条）。

---

## P-129 「少了 6KB」是三个变量叠出来的假象：字节、字符、边缘注入

- **现象**：同一天同一页（`https://miu.sryze.cc/`）量到两组数：curl `40184` 字节、`(await r.text()).length` `34027`，差 6212，看起来像首页少吐了一块（hero 没注入 / picks 少一张 / 分类丢了）。换成浏览器式 `Accept` 再量又变成 `40592 / 34435`，两个「稳定」的数互相打架。
- **根因**：两个数不同量纲 —— `size_download` 是 UTF-8 字节，`.length` 是 UTF-16 码元，中文 3 字节折 1 字符，差恒等于 2×汉字数（`6212 / 2 = 3106`，正是首页十张卡摘要的量级）。第二层变量叠在上面：`Accept` 含 `text/html` 时 Cloudflare 在 `</footer>` 后注入 Web Analytics beacon（`static.cloudflareinsights.com/beacon.min.js`，约 408B），不带这个头就不注入。
- **复现**：`node scripts/measure-bytes.mjs https://miu.sryze.cc/`，两轮并排给 传输字节 / 解压后字节 / JS 字符数 / 差值 / beacon 有无 / 原始 sha / 归一 sha；判内容看归一 sha，判传输成本看 `gzip, br` 轮的 raw（实测 `15202B`）。
- **断言**：`scripts/measure-bytes.mjs --selftest` 五条（P-129）：中文串 `字节 - 字符 === 2 × 汉字数`；归一 sha 对「只差 nonce / 只差 `?v=` / 只差域名」必须相等、对真内容差异必须不等；beacon 正则只认 `static.cloudflareinsights.com`，`<script src="/app.js">` 不命中。注入验证：删掉 `?v=` 归一 → 「三样抹平后相等」转红。
- **边界**：① **原始 sha 不能当内容判据**：CSP nonce 每请求 32 位随机（实测连抓三次三个 sha），必须比归一 sha —— 归一要抹三样：nonce、静态资源 `?v=`、绝对域名（换主域时 canonical / og:url / sitemap 全变）。② **判「少没少内容」看字符数**：差几百是 beacon/nonce 噪声，差 3000+ 才是真少一块。③ **三个体积各有各的身份**：`40184` = 未压缩 + 无 beacon（curl 默认形态）、`40592` = 未压缩 + 有 beacon（真浏览器未压缩）、`15202` = br 后传输量；混着比就回到「少了 6KB」。④ 工具必须发浏览器 `Accept`，否则边缘注入不出现，「稳定复现」会变成「稳定量错」。⑤ 这类量具要带 `--selftest`：量纲恒等式与归一规则都能离线验，只有取数需要联网，否则后人只能靠「跑一次看着对」信它。
- **出处**：`scripts/measure-bytes.mjs`（`18c7e63` 建、`2e71918` 补 Accept/beacon、本轮加归一 sha 与 selftest）、P-085。

## P-130 CSS 预算撞墙不是因为写得不够省，是因为源和产物走同一个路径

- **现象**：`style.css` gzip `50454 / 50500`，余 46 B —— 任何一次视觉改动都撞线，只能改值不能加规则。同一份文件里 285 个注释块共 48,012 字节（gzip 后 27.9 KB），内容是 P-115/P-116/P-117 的现场笔记、每条规则为什么这么写。**用户下载的 22.6 KB CSS 里 58% 是写给维护者看的字**。为腾预算试过两条路都不通：零引用类名扫两遍 0 个真死（`ava-t0..t9` 是 `avatar.js` 模板字符串拼的），单条最长注释 456 字符、剥掉只省 500 B。
- **根因**：`public/style.css` 同时是**源**（人改的文件）和**产物**（Workers Static Assets 发布的对象）。两个角色绑在一个路径上，于是「写给人看的字节」被强制计入「发给浏览器的字节」，而预算闸门量的是这个混合体。这不是 CSS 写得不省，是计量对象里混进了不该计的东西。
- **复现**：`node -e "const c=require('fs').readFileSync('src/style.css','utf8');const z=require('zlib');const g=b=>z.gzipSync(Buffer.from(b),{level:9}).length;const cs=c.match(/\/\*[\s\S]*?\*\//g)||[];console.log('注释',cs.length,'块',cs.reduce((a,x)=>a+Buffer.byteLength(x),0),'B；全量 gzip',g(c),'剥后',g(c.replace(/\/\*[\s\S]*?\*\//g,'')))"` —— 实测 285 块 / 47,575 B 纯注释 / gzip 50466 → 22816；`build-css` 额外清掉剥注释留下的空行与行尾空白，产物落到 **124,100 B / gzip 22,593**（比源少 48,012 B，gzip 省 27,873 B）。
- **断言**：`scripts/test-css-build.mjs` 八条（P-130），四次注入全红：产物删一条声明（同步 + 归一一致双红）、产物尾部塞回注释（同步 + 无注释双红）、剥注释实现多吞 4 字符（只剩归一一致红）、模板改指 `style.min.css`（清单键判据红）。关键判据是**「页面 `<link>` 里的文件名必须存在于 `ASSET_HASH`」**而不是「模板里写着 `/style.css`」——后者改名只写对一处就过，前者才是「浏览器 404、整站无样式而页面照样 200」的真正拦法。
- **边界**：① **上限从 50500 降到 26000 是紧缩不是放宽**（实测 22593，余 3,407 B ≈ +15%）；基线同步重置到新口径，否则「基线 ×1.1」在旧值 49890 上永远不会红。② **源文件不设闸**：注释多的代价是仓库体积，不是用户流量；想让产物更小看 `build-css.mjs` 还能做什么，别靠删注释。③ **产物必须提交进仓库**（同 `assets.gen.js`）：`wrangler` 的静态资源来自磁盘，不提交就等于 `npx wrangler deploy` 会发一个没有 CSS 的站；代价是改源时 git diff 是整文件，用提交信息记账。④ **剥注释用状态机不用正则**：`content:"/*"` 会让 `/\*[\s\S]*?\*\//` 从字符串中间开始吃。⑤ **dev server 读的是产物**：改了 `src/style.css` 必须跑 `npm run build:css` 才生效——已串进 `build:sri`（`node scripts/build-css.mjs && node scripts/build-sri.mjs`），但直接 `npx wrangler dev` 的人会踩「改了没反应」。⑥ **这里有一次形态③假绿的现场**：把剥离实现改坏（多吞 4 字符）后，「产物与源同步」**仍是绿的**——期望值和产物由同一个坏函数生成。抓到它的是「两套剥离实现归一后一致」这条对照判据。凡是「用被测函数生成期望值再和它自己的产物比」的断言，都必须再配一个独立实现或独立方向。
- **出处**：`scripts/build-css.mjs`、`scripts/build-css-lib.mjs`、`scripts/test-css-build.mjs`、`scripts/check-size.mjs` 的第八次记账，P-124。

## P-131 重启 dev server 不清 Cache API，旧 HTML 会一直吐旧 integrity

- **现象**：改完 CSS、`build:sri`、重启 dev 之后，裸路径 `/` 返回的仍然是旧版本号 —— `curl -s http://127.0.0.1:8787/ | grep -o 'style.css?v=[a-z0-9]*'` 给 `b7b49ad61f`（上一版），而带 `?cb=` 的同一页给 `ea63c9fb32`（当前 `assets.gen.js` 里的值）。表现是浏览器按旧 `integrity` 校验新 CSS → 拦掉 → **整站无样式**，而页面 200、CSS 200、SRI 三方（磁盘 / 页面 / HTTP 响应体）算出来还一致。同一套环境里 `check-desktop` 全绿（它自带 cache-buster），`check-print` 报 4 个路由 `NO-CSS=样式未加载`（它不带）。
- **根因**：`src/cache.js` 读写 `caches.default`，wrangler dev 把 Cache API 落盘到 `.wrangler/state/v3/cache`（实测 604 KB）。**这个目录跨进程重启保留**，所以 `taskkill` + `npx wrangler dev` 之后旧 HTML（含旧 `?v=` 与旧 `integrity`）照样命中。 `.wrangler/tmp`（打包缓存，实测 29 MB）同理，可能复用旧模块。MEMORY 里「改完 CSS 重启 dev 即可」这句话不完整。
- **复现**：改一行 CSS → `npm run build:sri` → 重启 dev → `curl -s http://127.0.0.1:8787/ | grep -o 'style\.css?v=[a-z0-9]*'` 与 `grep -o "'style.css': { v: '[a-z0-9]*'" src/assets.gen.js` 对比；再带一个随机 query 抓一次，两者不同即命中。修法：停 dev → `rm -rf .wrangler/state/v3/cache .wrangler/tmp` → 重启，裸路径立刻吐新值。
- **断言**：这条没有自动断言（要一个跑着的 dev），判据是手动两步对比：**裸路径**与**带 `?cb=` 的路径**给出的 `?v=` 必须相同，且等于 `src/assets.gen.js` 里 `style.css` 的 `v`。三条不相等 = 环境脏，先清缓存再谈断言红不红。
- **边界**：① **只删 `cache` 与 `tmp` 两个子目录**，`.wrangler/state/v3/{d1,kv,r2}` 是本地数据，删了要重新 `db:init:local` + `seed:ci`。② 这类脏环境的症状与「选择器写错」「SRI 算错」完全一样，而且会同时打红几十条断言 —— **先验环境再改代码**，别在脏缓存上调试。③ 2026-11-28 那次「截图无样式但 SRI 三方一致、诊断脚本刚写就被 429 打断」的未解之谜，根因就是这个：截图脚本没带 cache-buster。④ 凡是自带 cache-buster 的脚本（`check-desktop`、`shot.mjs`）在脏缓存上是绿的，不带的那批是红的 —— 同一环境两套结论时，先怀疑缓存而不是脚本。
- **出处**：`src/cache.js`（`caches.default`）、`.wrangler/state/v3/cache`、`scripts/check-print.mjs` 与 `scripts/check-desktop.mjs` 的 cache-buster 差异、P-130 边界⑤。

---

## P-132 RDAP 只认可注册域：拿子域去查，活域名会被判「未注册」

- **现象**：`node scripts/check-dns-delegation.mjs` 对着一个能解析、能 200 的站点报 `注册局：查不到（404）`，退出码 2「未注册或已删除」。同一时刻 `curl -L https://rdap.org/domain/sryze.cc` 是 200，`namespace` 齐全。事故当天差点又按「域名没了」处理。
- **根因**：脚本从 `SITE_ORIGIN` 取主机名当域名查，`miu.sryze.cc` 是子域，RDAP 是**注册级**数据、只认 eTLD+1，`rdap.org` 对子域直接 404。**404 不是事实，是问错了对象。** 同类还有 `.de5.net` / `.eu.cc` / `.ddns-ip.net` 这些多级后缀，硬切最后两段会把 `sryze.cc` 切错位。
- **复现**：`node scripts/check-dns-delegation.mjs miu.sryze.cc`（旧实现）→ 404；改跑 `... sryze.cc` → 正常打印注册商/到期/委派。修法：`rdapFor()` 从主机名逐级去掉最左标签最多探三级，谁先 200 用谁，并把「实际查询对象」打进输出。
- **断言**：`--selftest` 的 9 条锁判定分支；查询对象的判据是输出里那行 `RDAP 查询对象 sryze.cc（miu.sryze.cc 是它的子域）` —— 有这行才证明查的是注册域，没有就是又拿子域去问了。
- **边界**：① 不引 PSL 是有意的：只探 3 级，够覆盖本项目所有域名后缀，且不增加依赖。② 逐级回退的代价是「真未注册」的域名要 3 次请求才报 404，可接受。③ 子域是**独立 zone**（`miu.sryze.cc` 在 CF 里是单独区域）时，apex 的 RDAP 只能证明「域名活着」，证明不了子域委派 —— 子域委派看 `dig NS miu...` 与权威应答，别混为一谈。
- **出处**：`scripts/check-dns-delegation.mjs` 的 `rdapFor()`、rdap.org 302→`tld-rdap.verisign.com`、P-128。

---

## P-133 用正则前缀匹配当等值判据：写成 `1fr 1fr` 它照样绿

- **现象**：给右栏的上下篇写了一条「必须单列」的断言，判据是 `/grid-template-columns:\s*1fr/`。做注入验证时把值改坏成 `1fr 1fr`（正是要防的那种），断言**仍然通过**；同一轮里另一条「调用点唯一」的注入如期变红，所以差点当成「注入没生效」跳过。
- **根因**：`1fr 1fr` 以 `1fr` 开头，前缀匹配无法区分「一列」和「两列各一份」。判据只等价于「值以 1fr 起头」，比它声称要守的属性弱一档 —— 假绿形态②。CSS 简写属性尤其容易中招：`padding: 18px` 与 `padding: 18px 18px`、`grid-template-columns: 1fr` 与 `1fr 1fr`、`font: 15px/1.2` 与 `15px/1.2 serif` 全都前缀相同。
- **复现**：`node -e` 把 `.post-side > .post-adjacent` 块里的 `grid-template-columns: 1fr` 换成 `1fr 1fr` → 旧断言全绿；换成「取值到分号、`assert.equal` 比完整字符串」→ 立刻红并打印实际值「1fr 1fr」。
- **断言**：`const m = block.match(/grid-template-columns:\s*([^;]+);/); assert.equal(m[1].trim(), '1fr')`。判据是**值相等**而不是**值包含**，报错信息带上实际值，红的时候不用再手翻源码。
- **边界**：① 不是所有属性都该比全值 —— 有 fallback 链（`font-family`、`background`）时比全值会把合法等价写法判红，那类要拆成「每段候选都必须存在」。② 单值属性（`display`、`color`）同样适用，但更常见的是简写与列表属性。③ 这条的前提是「你先做了一次注入」——不做注入，前缀匹配的假绿永远看不见，因为它在正常值上也是绿的。④ **全仓复查过一轮**（2026-11-29，31 个多值属性 × test/check/verify 三类脚本）：13 条候选里 12 条是**存在性**判据（「必须出现 `background: var(--card)`」），前缀不影响意图，不动；只有 1 条真中招 —— `test-ux-extras.mjs` 的 `transition: color[^;]*background-color`，对 `color, transform, background-color` 也绿，而多过渡一个 `transform` 就是布局过渡。改成按逗号拆段、逐段比属性名（`deepEqual(['background-color','color'])`）。**判断标准是「多出来的东西是否违反意图」，不是「匹配是否够长」** —— 存在性判据用 includes 没错，等值判据用 includes 才是坑。⑤ **`indexOf` 的 -1 让顺序判据恒真**：`assert.ok(iSeries < iRelated && iRelated < iAdj)` 在 `iSeries` 找不到（返回 -1）时永远成立。同一天右栏撤掉系列卡后，这条「三块顺序」照样绿 —— 它守的三块已经只剩两块。凡是用 `indexOf` 比大小的判据，先 `assert.ok(i >= 0)` 断言「存在」，或者对「应当不存在」的那项改用否定断言（`!line.includes(...)`）。
- **出处**：`scripts/test-side-nav.mjs` 的「右栏里的上下篇被覆盖成单列白卡」与「右栏两块的顺序」、`scripts/test-ux-extras.mjs` 的主题过渡白名单、`src/style.css` 的 `.post-side > .post-adjacent`、P-127（同源：只跑子集导致假绿）。

---

## P-134 图片变体的宽度必须是三位数：写 `.w96` 会裂图，不是回退原图

- **现象**：文章页 meta 行那张头像 CSS 只显示 20px，源图却是 256×256 PNG（14.2KB，占整页声明字节七成）。想把请求压到 `…png.w96.webp`，结果返回 **459B 的占位 SVG**（响应头 `x-img-missing: 1`、`content-type: image/svg+xml`），页面上是一个裂图框；同一张图的 `.w192.webp` / `.w800.webp` 则正常返回 14243B 原图。
- **根因**：`imgVariantChain()` 的正则是 `/^(.*\.(?:png|jpe?g|webp))(?:\.w(\d{3,4}))?\.(avif|webp)$/i`，宽度写死 **3–4 位数字**。`.w96` 只有两位，整条正则不匹配 → 函数返回 `null` → `serveImage()` 里 `if (v)` 不成立，**直接跳到末尾的 `missingImage()`**。回退链（同档降格式 → 全尺寸同格式 → 原图）只对合法的 `v` 生效，格式写错时没有兜底。两种失败长得完全不一样：**变体缺**返回原图 200，**地址不合法**返回占位 SVG 200 —— 后者不会 404，只会在页面上留一个灰框。
- **复现**：`curl -o /dev/null -w '%{http_code} %{content_type} %{size_download}\n' <base>/img/u/202611/<name>.png.w96.webp` → `200 image/svg+xml 459`；把 `96` 换成 `192` 或 `800` → `200 image/png 14243`（本机 R2 只有原图，链正确回退）。
- **断言**：页面里出现的变体宽度必须 ≥3 位、且落在实际转码过的档位上。轻量版可直接扫源码里的 `\.w(\d+)\.(avif|webp)`，对每个捕获组 `assert.ok(String(n).length >= 3)`；端到端版对每个变体地址发请求，`assert.notEqual(res.headers.get('x-img-missing'), '1')` —— 只比状态码抓不到，占位图也是 200。
- **边界**：① 本地 R2 通常只有原图，`w192` 能验「不裂」，验不了「真的省了字节」；要验省字节得看线上或先跑转码。② 反向同样成立：`.w96` 这类两字节宽度一旦被写进模板，`check-images.mjs` 现有的「格式协商」判据只比 `Content-Type`，会把占位 SVG 记成「未知」而不报裂图，需要 `x-img-missing` 才算判据。③ 本站头像（`/img/u/...`）走的是原图直出，`avatarSrc(url, size)` 的 `size` 只对 GitHub 头像（`/avatar?u=…&s=`）生效 —— 想给本站头像缩图，服务端目前没有转码能力。
- **出处**：`src/index.js` 的 `imgVariantChain()` / `serveImage()` / `avatarSrc()`（`public/avatar.js`）、`scripts/check-images.mjs`、文章页 `.avatar-xs`。

---

## P-135 内联脚本里的模板字符串会被当成「已经渲染」的证据

- **现象**：评论分页做完，`curl /p/<slug> | grep '<nav class="cmt-pager"'` 有命中，据此认为「线上分页控件出来了」。实际那篇文章只有 3 条根评论（单页，控件应为空），`<div id="cmt-pager"></div>` 确实是空的。命中的是页面末尾 `<script type="module">` 里 `cmtPagerHtml()` 返回的那个模板字符串。
- **根因**：SSR 页面把客户端脚本原文一起吐出来，脚本里的 HTML 字面量与真实渲染结果在文本层面无法区分。`grep -c`、`includes`、正则计数全都只回答「这份 HTML 里有没有这串字符」——而「有这串字符」既可能是渲染结果，也可能是将来要渲染的源码。
- **复现**：`curl -s <page> | grep -c '<nav class="cmt-pager"'` → 1（该文章有 0 个分页控件）；再取 `indexOf('<div id="cmt-pager">')` 后面 60 字符 → `<div id="cmt-pager"></div>`，中间是空的。
- **断言**：判据限定容器。`const i = html.indexOf('id="cmt-pager"'); const seg = html.slice(i, html.indexOf('</div>', i)); assert.ok(seg.includes('<nav'))`；更稳的是直接上 DOM（`page.$('#cmt-pager nav')`）。凡是要判「某个元素有没有被渲染」，先找它的容器，再看容器内部，不看全文。
- **边界**：① 与 P-133 的「判据弱一档」同源，但诱因不同：那里是匹配写松了，这里是**样本里混进了源码**。② `grep -c` 数类名 / `id` / `aria` 引用本来就会虚高（见 65 篇那张关键词表），内联脚本让虚高多一个数量级。③ 反向也成立：脚本里有、页面没渲染 → 误判「已实现」；页面渲染了、脚本被 CSP 拦 → 误判「能用」。④ 唯一稳的判据是渲染后的 DOM，其次是「限定容器的字符串」。
- **出处**：`public/post.html` 的 `cmtPagerHtml()`、`src/index.js` 的 `renderComments()`、`scripts/test-nojs-fallback.mjs`。

---

## P-136 七个出口报同一个数，前提是它们量的是同一件事

- **现象**：RSS 从「全部已发布」改成「最近 20 条」（22 篇 → 20 条，375KB → 341KB），部署后 `check-counts-live` 立刻红：`api=22 categories=22 sitemap=22 rss=20 home=22 archive=22 categoriesPage=22`。代码四处都对，是判据认为「20 ≠ 22 = 漂移」。
- **根因**：对账的原始目的抓的是「同一份数据被两套 SQL 各算一遍、算出了不同的数」——前提是七个出口都在量「已发布总数」。RSS 被我改成了量「最近 20 条」，两个口径本来就不该相等。**判据没有跟着被测对象的口径一起改，就从保护变成了噪音**，而且噪音的方向是假红（比假绿好抓，但一样会让人怀疑刚上线的改动）。
- **复现**：`node scripts/check-counts-live.mjs` → `FAIL [P-126] 七出口篇数一致`，同时六个出口的值完全一致、RSS 恰好等于窗口上限。
- **断言**：`reconcileCounts()` 拆成两条判据——六个全量出口必须全等（`distinct.length === 1`），RSS 必须等于 `min(RSS_WINDOW, 全量数)`；`RSS_WINDOW` 与 SQL 的 `LIMIT` 共用一个常量，写在 `src/count-consistency.js`，`src/index.js` 引入。单测里把样本的 RSS 改成 `rssDoc(RSS_WINDOW)`、「RSS 漂移」用例改成 `RSS_WINDOW - 1`（还留在窗口边界上，改大改小都必须红）。
- **边界**：① 这类判据的通用形态：**多个出口必须相等，只有当它们同口径时才成立**。加窗口、加采样、加分页、加「只看最近 N 天」，任何一项都会让「相等」失效，改的时候必须同时改判据，否则下次改动的人会以为是自己弄坏的。② 反过来也不能放宽成「RSS ≤ 全量」——那连「feed 只出了 3 条」都放过去。等式右边必须是能算出来的期望值（`min(窗口, 全量)`），不是不等式。③ 窗口常量只能有一份：SQL 里写 `LIMIT 20`、断言里写 `20`，哪天有人改一处就是这次的复刻。
- **出处**：`src/count-consistency.js`（`RSS_WINDOW` / `reconcileCounts`）、`src/index.js`（`serveRss` 的 `LIMIT ${RSS_WINDOW}`）、`scripts/check-counts-live.mjs`、`scripts/test-count-consistency.mjs`。

---

## P-137 默认主题从「内联基准」换成独立皮肤，假红和假绿一起冒出来

- **现象**：2026-11-30 把 `SITE_THEME` 从纸韵换成玻璃后，TC-06 与 check-live 的 P-051 立刻假红；顺手复查又发现一个**真 bug**：`/?theme=zzzz` 会把 `data-theme` 写成 `zzzz` 且摘掉默认样式表，整页退化成纸韵；已下架的本地偏好 `anzhiyu` 同样把读者甩回纸韵。TC-17/18 全绿，因为它们拿 `anzhiyu` 当 SSR 默认、只测了被正则挡掉的 `?theme=../etc`。
- **根因**：一堆断言把「默认 = 纸韵 = 编在主表、不发 link」当成前提，默认换成带独立 CSS 的皮肤后前提失效。引导脚本那边则用「清单里有没有 `/theme/<id>.css`」判合法性，而内联主题本来就不在清单里、默认值也不再是纸韵，`?theme=zzzz` 过了格式正则就原样成为 `data-theme`。**格式白名单不等于语义白名单**：`zzzz` 形态完全合法，只是没登记。
- **复现**：沙箱 `THEME_BOOT` 注入 `{theme:'tessera'}`、无本地偏好，跑 `?theme=zzzz` → `{"theme":"zzzz","links":[]}`；旧 TC-18 依然 `47 通过，0 失败`。
- **断言**：① `themeBootTag()` 随脚本下发 `__THEME_IDS__`（静态页也发），boot 对预览值与本地偏好都查名单，未知/下架的回落**站点默认**而不是硬编码纸韵；ids 为空时保留旧行为。② TC-18 用 `wrangler.jsonc` 的 `DEFAULT_THEME` 作预期，新增 `?theme=zzzz` / 超长 id / 下架偏好三条，并验证「非法预览不抹掉有效本地偏好」；注入掉名单校验后必须红。③ TC-17 改为遍历 `INLINE_THEMES`，不再拿已下架 id 充数。④ TC-06 补第三种首屏归宿「独立 CSS 有 `--bg:` + SSR head 直出 link」；P-051 改为解析 `window.__ASSET_H__` 的 JSON 后只看 keys。⑤ `test-theme.mjs` 的「只有纸韵不发 link」改成由 `INLINE_THEMES` 派生。⑥ check-live 的 103 preload 对账原本只比 `style.css`，默认换皮肤后 Link 头多了第二条 CSS，主题那份不一致没人抓；改为「HTML 里所有直出 stylesheet ↔ Link 头里所有 `as=style` preload」双向集合逐字符相等，并验默认主题 CSS 必直出（从 `wrangler.jsonc` 派生，不写死 id）。注入验证：戳坏主题 CSS 的 `?v=`，新判据红、旧判据仍绿。
- **边界**：① 默认主题一旦不是裸 `:root` 基准，所有「默认不发 link / 默认在裸 :root / 默认等于 paper」的断言都要重查，绿的不等于对。② 正则只挡格式，白名单才挡语义；把 `H['/theme/'+id+'.css']` 当白名单会把内联主题误杀。③ 回落目标是站点默认，不是代码里顺手写的基准主题——否则换默认那天，全站脏值访问都静默换皮。④ 全页正则找「带 `?v=` 的清单键」会被合法的 `<link href="/theme/x.css?v=…">` 命中，判据必须限定到 JSON 容器内部（与 P-135 同源）。⑤ 同理由反过来也成立：只验「第一个/原来那个」资源的判据，在新增同类资源后会静默退化成单资源检查；preload、清单键、缓存头这类多项对账一律按集合验。
- **出处**：`src/themeboot.js`、`scripts/test-theme-contract.mjs`（TC-06/07/16/17/18）、`scripts/test-theme.mjs`、`scripts/check-live.mjs`（P-051）、`wrangler.jsonc`。

---

## P-138 多项资源的判据只验「原来那一个」，以及第三方注入字段把 a11y 判红

- **现象**：2026-11-30 全站复扫，线上四件套 155 条全绿，但 `verify:a11y` 红一条「5 个字段都有 label（缺 1）」。实测评论表单 4 个真字段全有 `<label>`，缺的是 Turnstile 自动插进 `#cmt-form` 的 `type=hidden` `cf-turnstile-response`。同时 `check-live` 的 SRI 段只挑 `style.css` 做字节复算、只挑它验 crossorigin 与缓存头，`stamped()` 只认 `style.css` + `boot.js`：默认主题 CSS 直出后，`integrity` 写错、漏版本号、加了 crossorigin 都会被判绿。`stamped()` 补上默认主题 CSS 后线上立刻暴露真 bug：首页/归档/文章页都直出 `tcss-default`，唯独手搓的 `seriesShell()` 没有——系列页首帧退回纸韵。
- **根因**：两条都是「判据的输入集合小于真实集合」。① 表单选择器抓 `#cmt-form input` 会连第三方隐藏字段一起收进来，而隐藏字段不进 tab 序、屏幕阅读器不朗读，本来就不该要求 label；原来的过滤只挡 `name=hp`。② 默认换独立皮肤后 HTML 里直出 stylesheet 从一条变两条，而 2026-11-30 只补了 103 preload 的集合对账，SRI 那一组仍是「挑文件名」写法。
- **复现**：线上跑 `node scripts/verify-a11y-perf.mjs` → 13 通过 / 1 失败；DOM 里 5 个 input 的 `lab` 依次 `true,true,true,true,false`（最后一条是 Turnstile 隐藏域）。注入：把主题 CSS 的 `?v=` 去掉，`stampBad` 从 0 变 1、旧判据仍绿；戳坏 `integrity` 同理。
- **断言**：① `verify-a11y-perf` 过滤 `el.type !== 'hidden'`，并加 `fields.length > 0` 下限防「表单空了就恒真」；注入证明真缺 label 仍红。② `check-live` 的 SRI 段新增「所有直出 stylesheet」集合：逐条验 `?v=` + `integrity`、无 crossorigin、按线上字节复算 sha384、immutable + 一年强缓存；`stamped()` 追加「默认主题 CSS 直出时其标签必须原样在页面里」（从 `wrangler.jsonc` 派生，paper 时为空跳过）。注入验证：戳坏主题 CSS 版本号 → 新判据红，旧判据保持绿。③ `seriesShell()` 在 `themeBoot()` 后补 `${themeCssTag(site.theme)}`；`test-seo-series.mjs` 加静态锁（去掉直出即红，旧的「过了 stampAssets」那条仍绿）。
- **边界**：① 第三方脚本会往你的容器里插 DOM，a11y / 表单 / 计数类判据必须按「用户实际能感知的字段」过滤，不能按标签名全收；但过滤后要留下空集下限。② 新增同类资源时，把旧判据一条条问过去：「它验的是集合还是第一个？」——本次 SRI 组是 P-137 边界⑤ 的漏网之鱼，preload 补了、字节没补。③ 页面可见字段数与隐藏字段数要分开报，否则「缺 1」这类提示会误导排障方向。④ 手搓的 head 壳（`seriesShell` / 404 / 静态模板）是直出资源最容易漏的出口；只验「过了 stampAssets」验的是加工流程，不是「该有的 link 在不在」。⑤ 线上断言收紧后变红，先分清是「判据错」还是「真 bug 第一次被抓到」——这次两条系列页红属于后者，不该回退判据。
- **出处**：`scripts/verify-a11y-perf.mjs`、`scripts/check-live.mjs`（SRI 段 / `stamped()`）、`src/index.js`（`seriesShell`）、`scripts/test-seo-series.mjs`、`src/settings.js`（`themeCssTag`）、`wrangler.jsonc`（`SITE_THEME`）。

---

## P-139 换主域漏改 Turnstile widget 的 hostname，评论区全军覆没

- **现象**：2026-11-30 老板截图：评论框里 Turnstile 显示「无法连接到网站 / 故障排除」，评论发不出去。真浏览器复现 `Uncaught TurnstileError: [Cloudflare Turnstile] Error: 110200.`；CSP（已放行 `challenges.cloudflare.com`）、sitekey、脚本加载全部正常。
- **根因**：`110200` 按 Cloudflare 官方定义就是 **Domain not authorized**。widget `miu-blog-comments` 的 Hostname Management 里只有 `miu.sryze.cc`，11-29 换 `SITE_ORIGIN` 时只改了 Worker 侧，外部 Turnstile 配置没跟上。这是换域待办里早就列出的那一步，一直没做，直到有人真去发评论才暴露。边界：① `SITE_ORIGIN` 是 Worker 侧唯一真源，但**第三方平台上登记的同名 hostname 不在仓库里**：换域清单必须逐项列出 OAuth callback、Turnstile hostname、Webhook URL、统计站点 hostname。② CSP 放行第三方域名只解决「脚本能加载」，不解决「这个 sitekey 允许在此域名跑」——两类错误长得像（都是组件不出现），要分开设判据。③ 操作 CF API 的响应里可能回传 secret，凡是 `Put` 类调用一律 `-o /dev/null` 或看完立即删临时文件。
- **复现**：真浏览器打开文章页 → `pageerror: Uncaught TurnstileError: [Cloudflare Turnstile] Error: 110200.`，组件只显示「无法连接到网站 / 故障排除」；`GET /accounts/<id>/challenges/widgets` 返回 `domains: ["miu.sryze.cc"]`。修复动作：用本机 `wrangler` OAuth token `PUT /accounts/<id>/challenges/widgets/<sitekey>`，`domains` 改成 `["miu.sryze.cc","exia.de5.net"]`（保留旧域，避免回头预览时又坏）。**响应体含 `secret` 字段，是敏感值**：读它只为确认，不落日志、不进仓库、不贴终端历史。改完组件变成「请验证您是真人」复选框。
- **断言**：`verify-a11y-perf.mjs` 监听 `pageerror` 里的 `TurnstileError|110200|Domain not authorized`，并验 `#ts-wrap` 可见（脚本没下来时 `mountTurnstile` 会 hidden 掉它）。注入验证：把 widget domains 临时退回只有旧域 → 断言红；恢复 → 16/0 全绿。顺带把这个脚本写死的 `https://miu.sryze.cc` 改成走 `site-origin.mjs`。外部配置也要能注入验证：临时改坏 → 断言红 → 恢复 → 全绿，别只靠「看起来好了」。
- **出处**：`scripts/verify-a11y-perf.mjs`、`scripts/site-origin.mjs`、`wrangler.jsonc`（`TURNSTILE_SITE_KEY`）、`public/post.html`（`mountTurnstile`）、Cloudflare Turnstile 客户端错误码 110200。

---

## P-140 搜索 SSR 只搬了查询没搬呈现，加上换默认主题后的四类连锁误报

- **现象**：2026-11-30 全站复扫，本地 `npm test` 与线上四件套全绿，但更深一层的脚本抓到 2 个真退化 + 4 类假红。真退化：① 搜索首屏（SSR）10 张卡片一张 `<mark>` 都没有，空结果只是一句裸文本；客户端 `public/index.html` 里明明有 `hl()` 和 `emptySearch()`，只在交互重绘时接手，首屏永远走不到。② 默认换玻璃后 `check-print` 16 个路由全红：fixed 的 `canvas.tessera-bg` 没被 CSS 打印段摘掉，磨砂卡 `color-mix(--card 88%, transparent)` 印成灰块。假红：`verify:umami` 的「CSP 无第三方源」被 Turnstile 合法域名判死、且脚本写死旧域导致 fetch failed；`smoke-live` 把 Turnstile iframe 打进 console.error 的调试串算成本站报错；`perf-vitals` 把 boot.js 动态插的 `/glass.js` 当成 HTML 阻塞脚本；`check-print` 拿到缓存里的旧 HTML（旧 integrity）导致新 CSS 被整张拒收，报出一堆「按钮没隐藏」。
- **根因**：两条真 bug 都是「功能搬到新出口时只搬了一半」——搜索 SSR 改了数据获取没搬呈现层，打印规则在 paper 下写了没跟着玻璃主题补。四类假红是同一形状的另一端：`SITE_ORIGIN` 换了、默认主题换了、第三方脚本进了页面，而判据还按换之前的集合/来源/假设取输入。**边界**：① `page.content()` 里能看到动态插的 `<script>`，但那是浏览器默认 async 的，不等于 parser 阻塞；要么显式写 `s.async = true`，要么从原始 HTML 取。② 第三方 iframe 的 console.error 按来源过滤，别按文案过滤——文案跟着它版本变。③ 打印预览 / `emulateMediaType('print')` 不触发 `beforeprint`，JS 的 teardown 挡不住 fixed 画布，必须在 CSS 里兜底。④ 判据「没有第三方源」这类全称否定，在新增合法第三方后必然假红，要改成白名单制。⑤ 改完 CSS 必须 `build:sri` 且让测试绕过缓存，否则旧 HTML + 新字节 = SRI 拒收 = 全站无样式（P-131 的测试侧翻版）。
- **复现**：线上 `?q=缓存` 的 DOM：`#list` 10 张卡、`mark` 0 个；`?q=zzz不存在的词zzz` 是 `<div class="empty">` 裸文本、0 个 `.empty-search`、只有 1 条链接。本地 `node scripts/check-ux.mjs http://127.0.0.1:8788` → 17 通过 / 5 失败（高亮 2 + 空态 3）。`AUDIT_ORIGIN=http://127.0.0.1:8788 node scripts/check-print.mjs` → 16 个路由不合格；`node scripts/verify-umami.mjs` → `打不开 https://miu.sryze.cc`；`node scripts/smoke-live.mjs` → 「控制台没有报错」FAIL，错误文本 `%c%d font-size:0;color:transparent NaN`，`location().url` 在 `challenges.cloudflare.com`。注入验证：把 `postCard(p, i, res.q)` 的 q 去掉 → 新增断言红；把 umami 假 CSP 喂给新判据 → 误开 umami 红、Turnstile 白名单绿；把 console 来源换成站内 → 仍红。
- **断言**：① `src/index.js` 加服务端 `hl()`（先切段逐段转义，不用先 esc 再匹配），`postCard(p, i, q)` 对分类/标签/标题/摘要高亮；空结果改成与客户端同结构的 `.empty-search`（关键词回显 + 两条出口）。`test-nojs-fallback.mjs` 直接跑 `applyList` 做端到端 DOM 断言（4 条，含正则元词与 HTML 注入安全），不再只搜源码文本。② `src/style.css` 打印段加 `canvas.tessera-bg{display:none}` 与 `:root[data-theme="tessera"]` 磨砂卡洗白；`public/boot.js` 动态脚本显式 `s.async = true`。③ `verify-umami.mjs` 的 CSP 判据改白名单制（放行 `challenges.cloudflare.com`），BASE 走 `site-origin.mjs`。④ `smoke-live.mjs` 按 `location().url` 过滤 Turnstile/Insights 的 console.error。⑤ `check-print.mjs` 每页关缓存并戳 `__cb` 时间戳。修完：`check-ux` 22/0、`check:browser` 全绿、`check-print` 从 16 红降到 2 红（只剩既有的代码块浅灰背景取舍）、`verify:umami` 全绿、`smoke-live` 10/0。
- **出处**：`src/index.js`（`hl` / `postCard` / `applyList`）、`scripts/test-nojs-fallback.mjs`、`public/index.html`（客户端 `hl` / `emptySearch`）、`src/style.css`（打印段）、`public/boot.js`（`initGlassBg`）、`scripts/verify-umami.mjs`、`scripts/smoke-live.mjs`、`scripts/check-print.mjs`、`scripts/perf-vitals.mjs`。

## P-141 Pjax 换页：nonce 读属性拿到空串、`<head>` 数据脚本没跟着换

- **现象**：Pjax 接上后从首页点进文章「看起来成功」——地址变了、标题换了、正文也在，但文章页没有顶部阅读进度条、没有右侧百分比、评论框点不动。控制台只有一条 `Executing inline script violates the following Content Security Policy directive 'script-src 'self' 'nonce-…'`。把 nonce 补上以后症状换了：正文位置变成一块 `.empty`「正文没取到，可能是页面缓存过期了」，而同一地址整页打开完全正常。
- **根因**：三处都是「换一份文档」这个动作漏掉的**隐式依赖**。① CSP 是 nonce 制，动态插入的内联脚本没 nonce 会被静默拦掉；而 nonce 的**内容属性**被浏览器的 nonce 隐藏机制抹成空串（防样式选择器把 nonce 读出去），`getAttribute('nonce')` 恒为 `''`，于是「复制 nonce」那段代码确实执行了、也确实什么都没设 —— 要读 `.nonce`（IDL 属性）。② 页面数据 `window.__POST__` / `__ARCH__` / `__LIST__` / `__FRIENDS__` 由服务端注在 **`<head>`** 的内联脚本里，跟 `<body>` 里那批模块脚本不是一批；只换 body 脚本，重跑的模块读到的还是上一页的 `__POST__`，于是判「没数据」自己画了占位。③ 内联模块是插进 DOM 之后才开始拉依赖再执行，比 `replaceWith` 晚一拍。
- **复现**：`node scripts/check-pjax.mjs http://127.0.0.1:8787` → 「文章页的内联模块重跑了（.read-bar 出现）」红，`pageerror` 里有上面那条 CSP；把 `s.nonce = v` 改回 `s.setAttribute('nonce', v)` 仍红（属性被隐藏）；nonce 改对后改为红在「正文换成了文章内容」，此时 `document.querySelector('main').outerHTML` 就是那块 `.empty`。第三条是**假红**：断言紧跟 `data-pjax-gen>=1`，比模块执行早；改成等 `.read-bar` 出现（最多 12s）即绿。
- **断言**：`public/pjax.js` 的 `nonceOf()` 读 `s.nonce`、赋值用 `s.nonce = nonce`；新增 `mountHeadData()`，按 `window.__X__ =` 这个**形态**（不按具体名字）把 head 里那批数据脚本一起换掉 —— 以后加一种页面数据不用回来改这里。`boot.js` 暴露 `pjaxScope()` / `__pjaxBump()` / `__pjaxScrub()`：页面级 `document`/`window` 监听全部带 `{signal}`，`<body>` 上不属于 `<main>` 的部件（窄屏目录胶囊）与 `<html>` 上的内联变量（封面取色）由制造方登记清理。与 SW 的边界单独验两条：Pjax 取 HTML 的请求在浏览器层面是 `resourceType=fetch` 不是 `document`，且该地址**没有**进 `exia-pages-*`（`networkFirst` 是唯一写这份缓存的路径，没进去就说明没走导航分支）。
- **出处**：`public/pjax.js`（`nonceOf` / `mountHeadData` / `mountScripts` / `swap`）、`public/boot.js`（`pjaxScope` / `__pjaxBump` / `__pjaxScrub` / `__nav` / `refreshPage`）、`public/app.js`（`bindReadingProgress` / `bindImmersiveHeader` / `bindCodeScroll` / `bindTableScroll` / `bindInlineCode` 的 `sig`）、`public/post.html`、`public/index.html`、`public/archive.html`、`public/accent-from-cover.js`、`scripts/test-pjax.mjs`、`scripts/check-pjax.mjs`、`scripts/ci-browser.mjs`。

---

## P-142 空游标被 `Number('')` 变成 0，聊天界面「从头开始」

- **现象**：`GET /api/chat?after=` 返回 200，但拿到的是**最老**的一页（`id` 最小那 50 条）；前端把这一页当最新贴上去，用户看到几年前的对话，刚发的消息一条都不出现。把地址末尾的 `=` 删掉（`?after`）就正常，返回最近一页。两句话差一个字符，行为差一整个时间轴。
- **根因**：`URLSearchParams.get()` 对 `?after=` 返回**空字符串**而不是 `null`，于是「有没有给游标」这个判断（`raw !== null`）判成了「给了」。而 `Number('') === 0`、`Number.isInteger(0) === true`、`0 >= 0` 三条全过，`WHERE m.id > 0` 命中整张表并按升序取 —— 游标语义被静默替换成「从最开头」。这类转换的坑在于**每一步都合法**，没有一处能报错。
- **复现**：`node scripts/test-chat.mjs` 里 A-03 那条把 `''` 放进「非法值」一组时红在 `200 !== 400`；手工复现：`curl 'https://exia.de5.net/api/chat?after=' | jq '.messages[0].id'` 得到表里最小的 id，去掉 `=` 得到最大的那批。
- **断言**：`src/chat.js` 的 `chatList()` 先 `String(get('after') ?? '').trim()`，空串走「最近一页」分支（`ORDER BY m.id DESC`），非空才解析；`abc` / `-1` / `1.5` 三种仍 400 且**不查库**。对应 A-03、A-03b 两条 —— 后者专门守「空串不是错误、但也绝不能当 0」。
- **出处**：`src/chat.js`（`chatList`）、`scripts/test-chat.mjs`（A-03 / A-03b）。

---

## P-143 判据自己造的时间戳与被测代码的时钟不同源，额度用例假绿

- **现象**：`chatSend` 的日额度用例（应 429）拿到 200。库里那行额度是「今天已发 80 条」，判定函数也没错，可就是不拦。
- **根因**：纯函数用例用固定时钟（`NOW_ISO = '2026-11-09T10:00:00Z'`）造额度行，方便断言 `retry` 的秒数；但 `handleApi` → `chatSend` 内部读的是**真实** `Date.now()`。两边日期不同，`dayKey` 一比对就是「跨天」，额度按设计清零 —— 于是断言绿的（通过），功能也是对的（真放行），唯独这条用例**什么都没验到**。假绿形态和 P-133 同族：判据的输入不是被测代码实际用的那份。
- **复现**：把 A-08 的额度行改回固定 `NOW_ISO` 造，`node scripts/test-chat.mjs` 稳定 200；改成 `dayKey(Math.floor(Date.now()/1000))` 立刻 429。
- **断言**：`scripts/test-chat.mjs` A-08 用真实当下造额度行，并在注释里写死理由 —— 凡是要穿过 `handleApi` 的用例，时间基准只能用 `Date.now()`；纯函数用例才允许固定时钟。同一文件里 J-01～J-14 是纯判定（固定时钟）、A-* 是端到端（真实时钟），两组不混。
- **出处**：`scripts/test-chat.mjs`（A-08 注释与额度行构造）、`src/chat.js`（`judgeChat` 的 `nowSec` 由调用方传入，纯函数本身没有时钟）。

---

## P-144 「页面隐藏就不发」在无头浏览器里恒真：判据看不到 hidden，改坏了也绿

- **现象**：`check-chat.mjs` 里「页面隐藏期间一个请求都不发」永远绿。把 `tick()` 开头的隐藏判断删掉、把 `onVis()` 里的 `clearTimeout(timer)` 删掉，它照样绿；直到**两处一起**删掉才红，而且只多发 1 次（不是 8 次）。
- **根因**：两层。① `document.visibilityState` 是只读 getter，无头浏览器里恒为 `'visible'`。只在页面里 `dispatchEvent(new Event('visibilitychange'))`、不改 getter，被测代码读到的还是 `'visible'` —— 于是「隐藏」这件事根本没发生，「不发」是必然的，断言验的是空气。② 就算模拟到位，这条性质也是**三处共同**保证的（`onVis` 里 clearTimeout、`tick()` 开头判断、`schedule()` 不排下一次），删任意一处还剩两道兜着，断言依然绿。这不叫假绿，但意味着「改坏一处」验不出判据是否有效，必须一次删干净才知道它在拦什么。
- **复现**：删 `onVis()` 的 `clearTimeout(timer)` → 仍绿（还有两道）；再把 `tick()` 开头的 `if (dead || doc.visibilityState === 'hidden') return;` 删掉 → 红在「隐藏期间发了 1 次」；把 `schedule()` 的 hidden 判断也删掉 → 变成 8 次，等于完全没停。
- **断言**：`scripts/check-chat.mjs` 在 `evaluateOnNewDocument` 里用 `Object.defineProperty(document, 'visibilityState' | 'hidden', { get })` 覆盖两个 getter，由 `__setVis()` 改变量再派发事件；并且「隐藏期间 0 请求」必须与「切回前台立刻 +1」成对断言 —— 只验前者的话，「压根没在轮询」这种恒真形态也会一起通过。
- **出处**：`scripts/check-chat.mjs`（`evaluateOnNewDocument` 的 getter 覆盖、隐藏/切回两条断言）、`public/chat.js`（`onVis` / `tick` / `schedule` 三道防线）。

---

## P-145 按类名收敛的盘点，天生看不见无类名的元素

- **现象**：hidden 兜底盘了两轮，登记表 14 条逐条都有规则、判据全绿，可编辑器里 `<img id="ava-img" alt="" hidden>` 照样露着 —— 52×52 的 `.ava-drop` 网格里，那张空 img 占掉第一行 50×16，「＋」被顶到下半格（实测 y=25，居中应为 y=17）。
- **根因**：盘点方法是「grep 类名 → 逐个回查样式」，而 `#ava-img` **没有 class 只有 id**，从清单的最源头就不存在。「表里 14 条都有兜底」这句话对它是无效命题 —— 判据的作用域小于事实的作用域，全绿只等于「我查过的那部分绿」。同一族的错误还有 H-02 的「反向核对按类名 grep」：无类名元素既进不来、也核对不了。
- **复现**：`grep -rn '\.hidden' public/ src/` 之后按类名分组，`#ava-img` 不会出现；改成按**属性读写**宽口径扫（`.hidden =` / `hidden>` / `setAttribute('hidden')`），它立刻冒出来。浏览器里量：修前 `hidden:true` 但 `computed display:"block"`、`＋` 在 y=25；修后 `display:"none"`、`＋` 回到 y=17。
- **断言**：`scripts/hidden-guard.mjs` 用两条通道自动发现，都不以类名为入口 —— A 通道直接解析 HTML 标签上的 `hidden` 属性（元素有没有 class 无所谓），B 通道回溯 JS 里的 `.hidden =` 到 `$('id')` / `getElementById` / `querySelector` / `createElement+className`。`--check` 挂在 `npm test`。改坏复验：删掉 `.ava-drop [hidden]` → 报 `补 #ava-img[hidden]`（被 `.ava-drop img` 顶掉）并 EXIT=1；恢复即绿。
- **出处**：`scripts/hidden-guard.mjs`（`parseHtml` 的 hidden 属性通道、`resolveVar` 的变量回溯、`subjectMatches` 的权重判定）、`public/editor.html`（`#ava-img`）、`src/style.css`（`.ava-drop img{display:block}` 与 `.ava-drop [hidden]`）。

---

## P-146 占位只在「这次长长了」时摘，空房就永远停在「正在加载…」

- **现象**：线上 `/chat` 一直是「正在加载…」，状态灯却显示「已连接」，`/api/chat` 也回 200 `{"ok":true,"last":0,"messages":[]}`。房间刚建好、一条消息都没有的那天，每个访客看到的都是这句转不完的话。
- **根因**：摘占位那句写在 `if (grew)` 里 —— `grew` 是「这次比上次多了几条」。空房时 `merge` 一条也没加，`grew` 为 false，整段跳过。占位的去留被绑在「增量」上，而它该绑在「有没有消息」上。之所以一直没被发现：`check-chat.mjs` 的夹具永远喂两条消息，「加载完把占位摘掉」这条断言也就永远走的是 grew 分支 —— 判据的输入集合里根本没有「空」这个真实状态。
- **复现**：`curl https://exia.de5.net/api/chat` → `messages: []`；headless 打开线上页 → `.chat-empty` 文案仍是「正在加载…」、`.cm` 0 条、`.chat-lit` 为 `已连接`。把 `check-chat.mjs` 的 `feed` 临时置空，旧断言「empty === false」立刻红。
- **断言**：`scripts/check-chat.mjs` ⑫ 空房用例 —— `feed` 置空后重新打开 `/chat`，等 `.chat-empty` 的文案不再是「正在加载…」，再断言它等于「还没有人说话」且 `.cm` 为 0 条。改坏复验：把逻辑退回 `if (grew) remove` → 该条红并打出 `{"text":"正在加载…","rows":0}`；恢复即绿。同时 `tick()` 的 catch 里对「一条都没拉到」把占位换成「连不上，稍后自动重试」，不让网络错误也伪装成加载中。
- **出处**：`public/chat.js`（`apply()` 的占位处理、`tick()` catch、`LOADING_TEXT`/`EMPTY_TEXT`/`FAIL_TEXT`）、`scripts/check-chat.mjs`（⑫ 空房）。

---

## P-147 只改 CSS 色块不叫配色收敛：颜色还烧在图片里

- **现象**：首页 4 组散色（hero 图标、栏目卡、订阅卡、推荐按钮）全收到主色一套，`check:live` 146/0、截图也"干净"，老板仍说风格乱。
- **根因**：收敛只覆盖了 CSS 里的色块。真正的散色在两处不进 CSS 的地方：① `scripts/gen-auto-thumbs.py` 把 6 种色（蓝/紫粉/绿青/橙粉/蓝紫/蓝灰）烧进 `public/thumbs/auto-1..6` 的像素，首页并排六张就是六色拼盘；② `public/post.html` 的 `applyCoverAccent()` 从封面图取色写进 `--accent`，每篇文章打开主色都不同（实测取色 #5f759f / #7b6ca6 / #4d7967 / #8a6e46…）。标题卡又是第三套铁锈橙 #a8501f。改 CSS 不动这三处，等于只擦了看得见的那半张桌子。
- **复现**：`grep -oE '#[0-9a-fA-F]{3,8}' src/style.css` 只见主色，但 `grep -n PALETTES scripts/gen-auto-thumbs.py` 是六色；浏览器读 `document.documentElement.style.getPropertyValue('--accent')`，换一篇文章就变一次。
- **断言**：`scripts/test-cover-palette.mjs` 两层 —— 无 Chrome 的 Node 层查色板常量 + 产物齐全，挂在 `npm test`；`--pixels` 层用 canvas 解真 JPEG/WebP 平均色，双判据 `B-R>=12 && B-G>=12`（旧青绿图 B-R=+18.8 却能过单判据，B-G 只有 +5.7）加「六张色相极差 <5」的离散度断言，挂在 `check:browser`。改坏复验：换回旧 auto-3 青绿图 → 单张 B-G 与离散度双双 EXIT=1；还原全绿。
- **出处**：`scripts/gen-auto-thumbs.py`（色板收敛为 #425aef 一套明暗）、`public/thumbs/auto-*.{jpg,webp}`（重生成产物）、`public/post.html`（摘掉 `applyCoverAccent` 调用，纯函数与单测保留）、`scripts/gen-title-cards.py`（强调色 #7b8df8，深墨底 6.09:1）、`scripts/test-cover-palette.mjs`。

---

## P-148 HTML 的 stale-while-revalidate 跨天 = 旧主题名单跨部署复活

- **现象**：部署完成、我这边（AMS 节点）截图是新版双列大封面卡 + 整块蓝紫作者卡；老板在国内节点「打开正常、刷新就乱」——文章变成 `01/02/03` 单列文字列表、作者卡白底。同一 URL 两个形态，真浏览器连刷 3 次在我这边一律正常，复现不出来。
- **根因**：HTML 缓存头 `s-maxage=300, stale-while-revalidate=86400`（一天）。部署后 CF 边缘国内节点仍吐旧 HTML，**旧 HTML 内联的 `THEME_BOOT` + `__THEME_IDS__` 是九套主题的老名单**；老板 localStorage 里存着已下架主题 id，老脚本用老名单过了白名单，把 `data-theme` 写成没有 CSS 的旧皮肤，`[data-theme="anzhiyu"]` 那整套样式不生效 → 降级成默认形态。**注意别把图2 误判成「代码生成不出的旧版」**：那个 `01/02/03` 文字列表是 `main.home .picks` 区块，模板一直在 DOM 里，只是被 `src/style.css` 的 `:root[data-theme="anzhiyu"] main.home .picks{display:none}` 藏着 —— `data-theme` 一丢它就显形。这条 CSS 规则本身就是降级态最硬的单点判据。`bustPaths` 只清 Worker 内 `caches.default`，清不到 CF 边缘那层，所以 stale 窗口就是最后一道闸。
- **复现**：浏览器里一句就能判 —— `getComputedStyle(document.querySelector('main.home .picks')).display`，`none` 是正常、`block` 就是降级态（正常态页面同时有 10 张 `.post-card`，降级态只剩这条文字列表）。另一条：`curl -s https://exia.de5.net/ | grep -o 'data-theme="[^"]*"'` 看到旧皮肤 id；服务端现下发的是 `anzhiyu`。两节点 `CF-Cache-Status: HIT` 但 `ETag` / body nonce 不同，即边缘各自持有不同代副本。
- **第二道防线（同一天补的）**：CF 边缘那层只是链路的一半。SW 自己的 `PAGES` 缓存里也躺着上一版 HTML —— 旧版 SW 的 `networkFirst` 带 4 秒超时，网络一慢就吐旧 HTML，表现与边缘 stale 完全一样。真浏览器 `caches.keys()` 抓到三份并存（`exia-<旧>`、`exia-pages-<旧>`、`exia-<新>`），刷一次后旧两份被 `activate` 清掉。所以在 `public/boot.js` 注册成功后显式 `r.update()`：浏览器对 SW 脚本的更新检查有节流，不催它会拖很久，这期间旧 SW 一直拿着旧 HTML 兜底。
- **断言**：`scripts/test-headers.mjs` 的 `[P-148]` 双层 —— 源码读 `EDGE_SWR <= 300`（>0，不许直接关掉兜底），运行时 `harden()` 输出头的 `stale-while-revalidate <= 300`。`scripts/test-sw.mjs` 另两条 —— 注册必须接 `.then`、必须调 `r.update()`。`scripts/check-css-baseline.mjs` 首页两条（进 `check:browser`）—— `data-theme === 'anzhiyu'` 且 `.picks` 的 computed `display === 'none'`。三处均实测改坏即红：改回 86400、删 `update()`、CSS 改 `display:block`、`themeboot.js` 把 `data-theme` 注入改成 `'x'`（最后这个会让两条 CSS 判据同时红，`.picks` 现场变 `block`）。
- **出处**：`src/cache.js`（`EDGE_SWR` 86400→60，注释写清与旧主题名单的关系）、`src/index.js` 注释、`src/numbers.js` 数字页、`README.md` 缓存表、`public/boot.js`（注册后 `update()`）、`scripts/test-headers.mjs`、`scripts/test-sw.mjs`。修法只兜住回源那一瞬的延迟，不再让旧 HTML 活过一次部署。**本地入口随后掐断**：`src/themeboot.js` 不再读 `localStorage.x_theme`，主题只认服务端下发的当前值 + 显式 `?theme=` 预览，明暗三档 `x_mode` 保留；`TC-48` 锁住。剩余架构遗留：`__THEME_IDS__` 仍随 HTML 一起缓存，彻底解要把主题专属 CSS 规则从 `[data-theme="anzhiyu"]` 提到 `:root` 基准，属大改，本轮没动。
- **排查陷阱**：本机别的工作区的 dev server 会占端口（8788 是 `2026-12-08-20-28-58/blog/comments` 的 workerd，8899 是 `mock-upstream.mjs`），`check:browser` 连错站时 11 组**全红**（含没改过的顶栏/搜索/评论）。现在 `scripts/ci-browser.mjs` 没给 `CI_PORT` 时向系统要空闲端口，并在 `waitReady` 用 `/style.css?v=` 指纹确认连的是本站，连错直接报错。显式 `CI_PORT` / `BASE` 仍按老板给的走。看到「全组同时红」先怀疑端口而不是代码。

---

## P-151 夜读色板只改 :root，生效主题块仍吐旧蓝紫

- **现象**：2026-12-22 夜读风格上线后，CSS 版本号、SRI、`:root` 对比度断言全绿，浏览器实测 `document.documentElement.dataset.theme === 'anzhiyu'` 下 `--bg` 仍是 `#f7f9fe`、`--accent` 仍是 `#425aef`，标题 `font-family` 仍是无衬线 — 只有「去实心蓝块」的部件规则生效，色板与字阶完全没变。
- **根因**：全站只剩 `anzhiyu` 一套主题，`:root[data-theme="anzhiyu"]` 变量块（及 `[data-mode="dark"]`）优先级压过 `:root` 与 `:root[data-mode="dark"]`；而 `test-contrast.mjs` / `test-theme-contract.mjs` 只验主题块自身对比度与必填槽位，不验它和夜读基座是否一致。同类盲区还有 `check-live.mjs` 的 P-039 只验 `shapePost` 给的 `cover`（`/thumbs/`），真正渲染的 `display_cover`（`/illustrations/`）坏了也全绿。
- **复现**：`npm run build:sri` 后打开线上首页，DevTools 读 `--bg`；或拿旧版 `public/style.css` 比对 `:root[data-theme="anzhiyu"]` 与 `:root` 的九个色槽；另把 `/api/posts` 里一篇的 `display_cover` 指到 404 图片，跑旧 `check:live` 仍 PASS。
- **断言**：`scripts/check-live.mjs` 第 18 节 `[P-151]` 十条，从线上首页取带 `?v=` 的 `style.css`，解析 `:root` / `:root[data-mode="dark"]` 与 `:root[data-theme="anzhiyu"]` / `[data-mode="dark"]` 的九个色槽，验两对逐槽相等、主题块不覆写 `--serif`/`--sans`、部件块不残留 18 个旧蓝紫硬编码、`.post-head h1` 不被压回 `var(--sans)`、不残留橙/杂色 `--tw` 圆点与 `#b06bff` 紫渐变、`.post-card` / `article` / `.comments` / `.toolbar .search input` 无常驻重阴影、`.md h2::before` 用纯主色竖条（色槽验关系不写死色值）；`scripts/test-ux-l3.mjs` `[P-088]` 同步从「`--tw` 只许在主题块内」收紧为「`--tw` 死规则清零」，防空集恒真。第 12 节 `[P-DISPLAY]` 把 `display_cover` 并入 P-039 可达性检查，并验首页每张卡走带版本号的独立 `/illustrations/*.webp`、`<img>` 不直出 `/cards/`、首页内嵌 Pjax `card(p)` 模板与 `.hf-img` 赋值都走 `display_cover`/`displayCover`、文章页 og 与展示图分工、三类图片缓存策略。旧 CSS 注入实测 8 个浅槽 + 9 个深槽不一致、字体覆写、旧蓝紫硬编码、橙/紫圆点与重阴影、`.post-head h1` 无衬线 → 红；坏 `display_cover` 注入 → 404 被抓到；恢复后全绿。
- **出处**：`src/style.css:2268`（anzhiyu 主题变量块）、`src/cover.js:displayCoverOf`、`src/api.js:shapePost`、`scripts/check-live.mjs` 第 12/18 节、`PITFALLS.md` P-148。

## P-152 体检没进闸门，横幅打印漏洗与短胶囊判据回归都没拦住

- **现象**：2027-01-01 四张夜读横幅接入后，`npm test`、`check:live` 167/0、`check:browser` 22 组全绿。补跑三个不进闸门的体检才发现：`check:print` 归档 / 年份归档 / 友链 3 项红（打印态 `.hero` 仍是 `#0d1024` 深底 + 背景图，1180×176，`h1` 是 `#fff`，纸上印出大墨块且标题消失）；`check:desktop` 3 项红（`--fg #eef0ff` 这类短行内代码在 390 下被拆成两截，另 2 项是 `minmax(0,660px)` 实算 658 的老账）。
- **根因**：两条独立。① 打印段只隐藏 `main.home .hero`、只洗 `.hero` 的 margin/padding/border，盖不住 `:root[data-theme="anzhiyu"] … .hero` 这种高权重横幅规则的背景、白字、`min-height` 与 flex；横幅 CSS 又必须插在 `@media print` 之前（P-123 把打印段之后的规则算基础层），于是打印段天然没有对应规则。② `bindInlineCode` 量的是「本行还剩多少地方」（元素右缘 vs 块内容右缘），中文顿号链里 `、` 不允许在其后断行，整串没有合法断点，短胶囊被判 `code-long` 挂上 `anywhere`，浏览器贪心填满上一行就在它内部撕开；只按自身宽度分档又会因段落无断点而横向溢出 1037px。两端必须成对修：给含行内代码的段落补任意断点，再把判据换成「自身能否放进一整行」。
- **复现**：`AUDIT_ORIGIN=https://exia.de5.net node scripts/check-print.mjs` 看 `BG=rgb(13, 16, 36)` 三行；同法 `node scripts/check-desktop.mjs` 看「短行内代码不再被拆行 — `--fg #eef0ff`」与两处 658px。修前把 180 个 inline code 全挂 `code-keep` 量测，390 下 `documentElement.scrollWidth - clientWidth = 1037`、1440 下 382，说明段落断点不可省。
- **断言**：`scripts/ci-browser.mjs` 把 `check-desktop.mjs` / `check-print.mjs` 纳入 `CHECKS`，用 `AUDIT_ORIGIN: BASE` 跟着自动选的空闲端口跑，任一非 0 即整组失败（原来需人肉先起 8787）；每组前 `ensureServer()` 用首页 `/style.css?v=` 指纹探活，本地 workerd 跑十几组后会假死、导致后面每组第一条 `goto` 30s 超时并伪装成三处代码回归，重启即恢复（实测一次完整 `check:browser` 触发 3 次重启、14 组全绿）。`scripts/check-print.mjs` 每 8 页 `restartBrowser()` + `freshPage()` 失败重连，解决单实例跑 30 个重计算路由时的 `Target.createTarget: Session with given id not found`；`opaque()` 加 `nearWhite()`（各通道 ≥ 229 / ≥ 0.9）放行打印段刻意留的 `#f5f5f5` 代码块浅灰底与 `color(srgb .94)` 导语底，深底 `rgb(13,16,36)` 仍报红（撤清洗注入实测 3 页红、恢复全绿）。`scripts/test-visual-fixes.mjs` 的 `[P-119] P1-8` 增两条源码守卫：`.md p:has(> code) { overflow-wrap: anywhere; }` 存在、`bindInlineCode` 含 `self <= box.clientWidth + 1`；两次注入各自变红。`scripts/check-desktop.mjs` 的「正文仍 660px」改 `Math.abs(w - 660) <= 2`，理由写在 1400 档注释里。`scripts/test-ci-browser-gates.mjs`（进 `npm test`）六条守住接线本身：`CHECKS` 两项带 `AUDIT_ORIGIN: BASE`、`ensureServer`、`freshPage`/`restartBrowser`、`nearWhite`、两处 ±2、自身已挂进 `npm test`；删掉一条 `check-print.mjs` 接线即红。真浏览器实测 390/640/768/1024/1280/1440/1920/2560：无横向溢出、短代码零拆行、long 数从 17 降到 3（仅 390 有真放不下的）。
- **出处**：`src/style.css`（`.md p:has(> code)`、`@media print` 横幅清洗段）、`public/app.js` `bindInlineCode`、`scripts/ci-browser.mjs`、`scripts/check-print.mjs`、`scripts/check-desktop.mjs`、`scripts/test-visual-fixes.mjs`、`scripts/test-ci-browser-gates.mjs`、`package.json`；前置背景见 P-119（行内代码两档）、P-123（圆角分层让新块必须放打印段之前）、P-148（端口自动选择）。

## P-153 横幅语言四处各说各话：文章页还在白卡里淡入

- **现象**：2027-01-01 阶段 1 收尾时四处「夜读」配图各长各的——首页 `.hero-brand`、归档/友链 `.hero` 是「满幅图 + 深蒙版 + 白字」，文章页却在 `.post-main::before` 白卡顶部铺一张被 68%→90% 卡色蒙版压到几乎看不见的淡图 + 深字；蒙版角度（100deg / 92deg）、色阶（rgba(9,11,28) / rgba(8,10,24)）、最小高度（246 / 176 / 172）、内边距（30 32 26 / 26 30 24 / 24 28 22）各写一套，文章标题居中而三处横幅左对齐——首屏到正文像两个站。
- **根因**：横幅分两次接入（`b031424` 先接四处、`eecb9a7` 修打印与短代码），每处各写一份 `background` 与参数，没有共享的「横幅语言」；文章页当初为了不压正文阅读，把图铺在卡背景上淡回卡面，成了视觉重量最轻的一处。还有两条结构约束：CSS gzip 只剩 234 B（上限 26000）做不了大改；TC-06 限主表里 `:root[data-theme="anzhiyu"]` 规则 ≤100 条，另起变量块会直接把主题契约判红。
- **复现**：`node scripts/test-visual-fixes.mjs` 看「夜读横幅语言」；真浏览器对照 1440 + 390、浅/深两态截图。改坏验红：把 `--bn-skin` 的 `92deg` 改 `100deg`、或撤掉打印段文章抬头的 `!important`，两条各自报红。
- **断言**：`scripts/test-visual-fixes.mjs` 的 `[P-153]` 七条源码守卫：`--bn-skin` 必须是「底部 `bottom / 100% 1px no-repeat` 靛紫渐隐线 + `linear-gradient(92deg… )` 蒙版」两层、`.hero-brand` 与归档/友链共用规则都吃 `var(--bn-skin)`、文章 `.post-head` 含 `var(--bn-skin)` + `var(--bn-post)` + `border-radius: 16px 16px 0 0` + `min-height: 176px`、打印段有 `main.wrap-post .post-head` 清洗；两次注入各自变红、恢复全绿。`npm run check:browser` 14 组全绿（`check-print` 文章两路由无 `bg` 报警、`check-desktop` 三档列宽与 660±2 未动）。（阶段 3 起图片 URL 收进 `--bn-hero/--bn-arch/--bn-friends/--bn-post`，见 P-154。）
- **出处**：`src/style.css`（`--bn-skin` 并入 2282 的 anzhiyu 变量块、`.hero-brand`、`:is(.arch-shell > .hero, main.wrap:has(.friend-apply) > .hero)`、`main.wrap-post .post-head` 及内部 `.post-stat` / `.meta` / `.series-chip` / `.copy-link` / `.readbar-toggle`、`@media (max-width: 1079px)` 与 640 的边距/内距、`@media print` 文章抬头清洗、`.post-main::before` / `.post-tail::before` 圆角改 `var(--radius)` 与 16px 横幅对齐）、`scripts/test-visual-fixes.mjs`；前置 P-152（打印清洗与闸门）、P-123（圆角分层）、P-087（TC-06 规则数上限）、P-119。

## P-154 CSS 括号断裂被浏览器静默吞掉 + 横幅双版共用一套变量

- **现象**：2027-01-01 阶段 3 清死规则时发现两件事。① anzhiyu 暗色变量块被提前一个 `}` 闭合，`--tok-k/s/n/f` 四行成了顶层孤儿声明——浏览器解析时静默丢弃，页面 200、其余断言全绿，**暗色模式的代码高亮色从未生效过**，一直回退到基础暗色块的旧值；顺带多一个不配平的 `}`。② 四处横幅的图片 URL 与白字色阶（rgba(255,255,255,…)）写死在规则里，浅色模式整块深底横幅压在浅色页面上，做「晨读」浅色版配图时没处下手。
- **根因**：①手工编辑变量块时花括号错位；CSS 解析器对孤儿声明和多余的 `}` 都是「丢弃继续」，无任何运行时报错，且当时的断言都不看括号配平。②横幅当初只有暗色一套（夜读），白字对比度是设计前提而非变量，模式切换没有可覆盖的槽位。
- **复现**：`node scripts/test-css-build.mjs` 看「没有孤儿声明」；`node scripts/test-visual-fixes.mjs` 看 `[P-153]`。改坏验红：把 `src/style.css` anzhiyu 暗色块的 `}` 提前一行再 `npm run build:css`，孤儿断言报「多余的 }」或「顶层孤儿声明」；把暗色块里任一 `--bn-*` 行删掉，`[P-153]` 报「暗色块没覆盖」。
- **断言**：`scripts/test-css-build.mjs` 新增「没有孤儿声明（花括号配平）」守卫（走产物文本，顶层出现 `prop:value` 或 `}` 不配平即红）；`scripts/test-visual-fixes.mjs` 的 `[P-153]` 增两条：暗色块必须覆盖全部 12 个 `--bn-*` 变量（浅色值漏进暗色即红）、CSS 里每个 `banners/*.webp?v=` 的哈希必须与文件字节一致且文件存在（换图不改哈希 = 边缘一年 immutable 吐旧图）；`src/theme-contract.js` TOK_EXCEPTION.c 的 `--muted` 消费点随死规则删除 165 → 163（TC-44 影响面签字）。
- **出处**：`src/style.css`（anzhiyu 暗色块括号修复、`--bn-skin/--bn-bg/--bn-fg*/--bn-chip*/--bn-bd` 双版变量、四处横幅改 `var(--bn-hero|--bn-arch|--bn-friends|--bn-post)`、`.site-box` 类规则与 `.post-card .meta` / `nav.top button` 死规则删除）、`public/banners/*-light.webp`（四张晨读浅色版）、`scripts/test-css-build.mjs`、`scripts/test-visual-fixes.mjs`、`src/theme-contract.js`；前置 P-153（横幅语言）、P-130（产物链路）。

## P-155 display 写到带 hidden 的元素上会顶掉 UA 隐藏，且 hidden-guard 不认 :is() 选择器

- **现象**：2027-01-01 后台阶段 A 给友链表单加两列网格，`display: grid` 用 `.stat-page :is(.adm-fr-add, .adm-fr-edit)` 写到 form 上——行内编辑表单（`<form class="adm-fr-edit" hidden>`）默认全展开，保存/取消按钮和四条字段直接铺在友链行下面；`node scripts/hidden-guard.mjs --check` 却报「hidden 兜底齐了」。
- **根因**：两层。①作者样式永远赢 UA 样式（与特异度无关），UA 的 `[hidden]{display:none}` 被任何 display 声明顶掉——这正是 hidden-guard 存在的原因（`src/style.css` 1327 行注释），但 guard 的扫描器按「选择器字面含类名 + display 声明」匹配，`:is(.adm-fr-add, .adm-fr-edit)` 里的类名它认不出来，漏判报绿。②修法不是给 guard 打补丁，而是**别让 display 落在带 hidden 的元素上**：网格放到内层 wrapper（`.adm-fr-grid`），外层 form 的 hidden 交给 UA，成本还更低（省掉 `:last-child` placement 规则）。
- **复现**：把 `display: grid` 加回 `.adm-fr-edit`（含 :is 写法）→ `/admin/friends` 编辑表单直接展开；`hidden-guard --check` 不报红。改回 wrapper 方案 → 恢复隐藏。
- **断言**：`scripts/hidden-guard.mjs --check` 已在流程内（谁再给这些元素声明 display 会报红）——但它对 `:is()`/`:where()` 参数里的类名视而不见，**新样式凡是可能落到带 hidden 属性的元素上，一律走内层 wrapper 或 `:not([hidden])` 限定，并在浏览器里实测一眼**，别只信 guard 的绿。
- **出处**：`src/style.css`（`.adm-fr-grid` 规则、`.adm-cmt-toggle` 布局修复、全局 reset 补 `margin: 0`）、`src/admin-pages.js`（友链两个表单改 `.field` + wrapper 结构）；前置 P-087（guard 的来历）。

## 每篇长文末尾的「复现条件 + 断言代码」模板

新写工程实录 / teardown 时，正文末尾附一段（可折叠或直接列）：

```md
### 复现条件

- 环境：<本机 / CI / 线上；Chrome 版本；主题与模式>
- 触发：<一条命令或一个操作序列>
- 期望：<现象>; 实际：<现象>

### 断言代码

\`\`\`bash
node scripts/test-xxx.mjs    # 断言名：…
\`\`\`
```

没有可运行断言的段落不写进「断言代码」——那只是叙述，不是资产。
