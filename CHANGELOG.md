# Changelog

本文件记录 `Exia-blip/exia-blog` 的实质变更。版本真源为 git tag + GitHub Release（当前最新 tag：`v1.2.17`），`package.json` 的 `version` 不参与发版。风格与封面的详细设计过程见 [`docs/NIGHT-ATELIER-CHANGES.md`](docs/NIGHT-ATELIER-CHANGES.md)。

## [v1.2.17] — 2027-01-02

对应 `v1.2.16` 之后的 40 次提交（`e96bc3d` .. `8dafa34`）：全站动漫插画封面体系、唯一风格「夜读 · Night Atelier」落地（浅/深双版横幅）、部署闸门补体检、读者侧与后台的多轮美化、编辑器工具条重构与收起/展开。

### Added

- **逐篇独立插画底图**：34 篇排期稿按标题分别生成 34 张互不相同的日系轻小说插画底图（`scripts/anime-bases/scheduled/`），1200×630 WebP。
- **无字展示插画**：新增 82 张 1200×630 无字 WebP 插画到 `public/illustrations/`；列表卡与文章头图改为「无字插画 + HTML 标题」，烧录标题卡只保留 `og:image` / RSS enclosure，`/thumbs/` 作兜底。
- **展示图字段贯通**：`display_cover` 贯通 `shapePost`、`src/index.js` SSR、`src/api.js` 与客户端 Pjax（`public/cover.js`、`public/index.html`）；`/illustrations/` 进缓存白名单与 `STAMP` 版本戳。
- **线上断言**：`scripts/check-live.mjs` 新增 20 条（`[P-DISPLAY]` 展示图链路与 Pjax 模板、`[P-151]` 十条生效色板与主题部件块）；`scripts/test-cards.mjs`、`scripts/test-sri.mjs` 同步新口径。
- **文档**：`docs/NIGHT-ATELIER-CHANGES.md` 夜读风格变更说明；本 `CHANGELOG.md`。

### Changed

- **唯一风格「夜读 · Night Atelier」**：浅 `--bg #f5f7fd` / `--fg #1b2038` / `--accent #4f5bd5`，深 `--bg #101220` / `--card #191c2f` / `--fg #eef0ff` / `--accent #8b9cff`；蓝从「填充」退为「强调」，去实心蓝紫渐变块，标题改衬线，无常驻重阴影、零橙。
- **README 重写**：删掉 1129 行旧内容，只留 285 行当前口径（唯一主题、主域 `exia.de5.net`、14 张业务表 / 19 个索引、数字口径、资源版本化等），首页预览图换夜读实拍。
- **P-088 收紧**：`scripts/test-ux-l3.mjs` 从「`--tw` 只许在主题块内」收紧为「`--tw` 清零」。

### Fixed

- 生效主题块 `:root[data-theme="anzhiyu"]` 浅/深九槽逐槽对齐夜读基座，删 `--serif` / `--sans` 覆写，解决「只改 `:root` 线上不生效」。
- 解除主题部件块覆盖：删 `.post-head h1` 无衬线覆写、`.btn.primary` 旧渐变与重阴影改纯主色、清 8 条 `--tw` 色相圆点死规则、`.md h2::before` 紫渐变改纯主色竖条、`.post-card` / `article` / `.comments` / 搜索框去常驻重阴影。
- 修 `shapePost` 把 `cover` 换成预设图导致只改 SSR 模板空转的问题，服务端、客户端首页、Pjax 翻页统一读 `display_cover`。
- P-039 从只验 `cover` 改为验实际渲染的 `display_cover`：可达性 + 首页 10 张插画全唯一、带 `?v=`、200 + WebP + immutable。

### Diagnostics（缓存时序假红）

- 2026-12-27 部署后即时复检出现 ETag/304 组 3 条假红。根因：asset version `mxyx0mxj` → `my4my190` 进 HTML，首页 ETag `W/"rzz-6786d15"` → `W/"rzz-b7c42f88"`；`s-maxage=300` 窗口内 `check-live.mjs` 的两次 GET 撞到不同副本，`etagHit()` 不匹配 → 完整 200 连带「非 304 / 有 body / 新 nonce CSP」三条同时红。窗口过后复跑 166/0。
- `scripts/check-live.mjs` 第 6 节失败时补打「期望 / 实得」ETag：期望 ≠ 实得 = 副本漂移的时序假红，期望 = 实得却回 200 = `etagHit` / `maybe304` 真回归（已用临时坏 ETag 副本改坏验红）；并新增「第 6 节 GET 无 ETag 漂移」独立断言，用额外一次无协商 GET 兜住 304 响应被 CF 剥掉 ETag 的情况，HEAD/GET 与第 6 节 GET 两层都覆盖。`scripts/deploy.mjs` 缓存窗口提示同步补上该条。**不改 `EDGE_TTL=300` / `EDGE_SWR=60`**：`bustPaths()` 只清 Worker 内 `caches.default`，清不到 CF 边缘层，5 分钟窗口是既定设计；判据仍是「窗口后重跑，失败项须全部落在 ETag/304 组」。

### Fixed（2026-12-29 全站审计）

全站死链 / 裂图 / feed 时间扫描发现 4 类既有断言漏检的问题，统一在渲染与运维层修复：

- **`/numbers` 待上线 slug 死链**：`src/index.js` `numbersBody()` 对 `PENDING_SLUGS` 的 3 个存稿 slug（`css-minimal-set-tradeoffs`、`contrast-assert`、`three-layer-cache`）改渲染 `<span class="num-pending">`，不再输出 `/p/` 死链；`scripts/check-numbers-live.mjs` 新增「待上线 slug 不出死链」断言。
- **正文 `#标签` 死链**：`public/md.js` `renderBody(content, { tags })` / `linkTags(html, allowTags)` 按本文 tags 白名单出 `/tag/` 链接，未入库的 `#词` 留纯文本；SSR、API 新建/更新、RSS 与 `scripts/backfill-html.mjs` 全部传入 tags。线上 D1 存量 85 篇已用 `--all` 回填，两篇老文章的 4 条 404 标签链接（`#auth` / `#protocol` / `#layout` / `#browsers`）当场消除，原有 `#jwt` / `#css` 保留。`scripts/test-md.mjs` 新增白名单断言并改坏验红。
- **友链头像失效无人发现 / 裂图空白**：`src/cron.js` 每轮留 8 次配额探外链头像（`AVATAR_LIMIT`，主探测 40 + 头像 8 ≤ 50 上限），抽出纯函数 `friendProbeResult()`，主站正常但头像挂了标 `status=2` 复用「1→非1 提醒」去重；`public/app.js` 的 img error 兜底从隐藏改成首字母占位，和没头像的卡片同形。`scripts/test-cron.mjs` 新增 3 条断言。
- **RSS `lastBuildDate` 滞后**：`src/index.js` 抽出 `rssBuildDate()`，取窗口内最新文章 `pubDate` / `updated_at` / `created_at` 中较新者并夹到 `now`，避免批量排期入库后停在旧的 `updated_at`（实测 11-21 vs 最新 `pubDate` 12-21）。`scripts/test-rss.mjs` 新增 2 条断言。

### Fixed（2027-01-01 阶段 1：补齐两个体检缺口与三处回归）

四张夜读风格图接入后，常规闸门（167/0）没拦住的三处问题；根因是 `check-desktop` / `check-print` 只能人肉先起 8787 再跑，从不进 CI。详见 `PITFALLS.md` P-152。

- **打印横幅漏洗**：归档 / 年份归档 / 友链在 `@media print` 下仍是 `#0d1024` 深底 + `#fff` 白字横幅卡（1180×176），纸上印出大墨块且标题消失。打印段补针对性清洗（背景 none、文字回黑、`min-height`/flex/圆角归零），三页 `hero` 压回 57px 页眉。
- **短行内代码被撕开**：`bindInlineCode` 原量「本行剩余空间」，中文顿号链里短胶囊被判 `code-long` 挂 `anywhere`。改成按「自身能否放进一整行」分档，并给 `.md p:has(> code)` 补段落级任意断点；390–2560 八档实测无横向溢出、短代码零拆行，`code-long` 数 17 → 3。
- **660px 老账**：`minmax(0,660px)` 实算 658，`check-desktop` 判据改 `Math.abs(w-660) <= 2`（不是改容器）。
- **两个体检接进闸门**：`ci-browser.mjs` 的 `CHECKS` 增 `check-desktop.mjs` / `check-print.mjs`，用 `AUDIT_ORIGIN: BASE` 跟着自动端口跑；每组前 `ensureServer()` 探活并重启假死的本地 workerd；`check-print.mjs` 每 8 页重启 Chrome + `freshPage()` 重连，`opaque()` 加 `nearWhite()` 放行打印段刻意的 `#f5f5f5` 代码块浅灰底。
- **接线断言**：`scripts/test-ci-browser-gates.mjs` 六条进 `npm test`，`test-visual-fixes.mjs` 增两条源码守卫；注入验证（删接线 / 撤段落断点 / 判据回退 / 撤打印清洗）各自变红，恢复后全绿。

验证：`npm test` 全绿；`check:browser` 14 组全部通过（含 3 次服务自愈）；CSS gzip 25766 / 26000 B（余 234 B）。

### Changed（2027-01-01 阶段 2：统一四处横幅语言）

四张夜读配图接入后四处各写一套背景（蒙版角度 / 色阶 / 高度 / 内边距 / 对齐都不一致），文章页还是白卡里几乎看不见的淡图。本轮把「夜读横幅语言」收成同一套。详见 `PITFALLS.md` P-153。

- **共用 `--bn-skin`**：并入 `:root[data-theme="anzhiyu"]` 变量块（不新增规则块，避开 TC-06 的 ≤100 条上限），一个变量装两层——底部内缘一道靛紫渐隐线（四处同一签名）+ 92° 左深右浅蒙版（`rgba(8,10,24)` .92 → .58 → .12）。
- **四处对齐**：首页 `.hero-brand`、归档/友链 `.hero`、文章页 `.post-head` 全部吃 `var(--bn-skin)`；圆角 16px（手机 14px）、描边 `1px rgba(24,28,60,.55)`、最小高 176px（手机 136px）、内距 26/30/24（手机 18/20/16）、文字三层（h1 `#fff` / 副标题 `rgba(255,255,255,.82)` / 小标注 `.62`）。
- **文章页抬头变横幅**：`.post-head` 从白卡里淡入改成白卡顶部同款深底横幅（`post-bg.webp` + `--bn-skin` + 白字左对齐贴底），内容按横幅重新着色（读数行 `#c6ccff`、meta / 分隔点半透明白、系列徽章 / 复制链接 / 进度开关玻璃态）；白卡 `.post-main::before` / `.post-tail::before` 圆角改 `var(--radius)` 与 16px 横幅对齐；≤1079 时 margin 收进 -10px；打印段补文章抬头清洗（`check-print` 文章两路由无报警）。
- **归档/友链合并**：两处原重复的 display / flex / padding / border / background 合成一条 `:is(...)` 规则，图 URL 走 `--bn-img` 变量；归档副标题篇数 `#hero-sub b` 保留 ID 权重（否则被通用规则染成深墨色）。
- **预算**：在 234 B 余量里重写整块，最终 CSS gzip 25989 / 26000 B（余 11 B）。
- **守卫**：`scripts/test-visual-fixes.mjs` 增 `[P-153]` 七条（`--bn-skin` 两层定义、四处引用、文章抬头 16px/176px、打印清洗）；注入（蒙版 92→100deg、撤打印 `!important`）各自变红。`PITFALLS.md` 增 P-153。

验证：`npm test` 全绿；`check:browser` 14 组全绿；1440/390 浅深两态截图逐页核对（含带读数行与系列徽章的文章）。

### Changed（2027-01-01 阶段 3：晨读浅色版配图 + 死规则清理）

浅色模式此前也吃夜读深底横幅，整块深底压在浅色页面上。本轮给四张配图做浅色版并双版接线，顺带清死规则腾预算。详见 `PITFALLS.md` P-154。

- **晨读浅色版四张**：`public/banners/*-light.webp`（home-hero / archive / friends / post，1920×1097 WebP，与暗色版同构图），由 ImageGen 从暗色原图改绘。
- **双版一套变量**：浅色为基底（`--bn-skin` 换左实右透浅蒙版托墨字，`--bn-fg/--bn-fg-2/--bn-fg-3/--bn-chip/--bn-chip-bd/--bn-bd/--bn-bg` 七槽浅色值 + 四个图片 URL 变量 `--bn-hero/--bn-arch/--bn-friends/--bn-post`），暗色块覆盖同一组变量 —— 模式切换只换变量值，四处横幅规则零改动；横幅内所有白字/玻璃态硬编码色阶改吃变量。
- **死规则清理**（探针 = 每条选择器进真实渲染页 `querySelector` 实测 + 产出方逐一核对）：`.site-box > summary` 折叠条五条（`#site-box` 是 `<section>` 不是 `<details>`）、`.site-box` 类容器与表单规则（元素只有 id 没有 class）、`.post-card .meta`（真类名是 `.card-meta`，从未命中）、`nav.top button` / `nav.top .theme-btn`（导航三种来源里只有 `<a>`）；CSS gzip 25989 → 25749 B（余 251 B）。
- **修一个真 bug**：anzhiyu 暗色变量块被提前一个 `}` 闭合，`--tok-k/s/n/f` 成顶层孤儿声明被浏览器静默丢弃——暗色代码高亮色从未生效；`test-css-build.mjs` 增「没有孤儿声明（花括号配平）」守卫（P-154）。
- **守卫加码**：`test-visual-fixes.mjs` `[P-153]` 增「暗色块覆盖全部 12 个 `--bn-*` 变量」「每个 `banners/*.webp?v=` 哈希与文件字节一致且文件存在」；`test-theme-contract.mjs` TC-44 `--muted` 消费点 165 → 163 签字。

### Verification（2027-01-01 阶段 3 后）

- `npm test` 全绿；`check:browser` 14 组全绿；CSS gzip 25978 / 26000 B。
- 1440 截图逐页核对浅/深两态：浅色横幅墨字可读、暗色横幅与阶段 2 无回归。

### Changed（2027-01-01 后台阶段 A：死规则清理 + 评论开关/友链表单修复）

- **死选择器探针后台覆盖补全**（26 本地页含全部 admin 路由与 editor 五个 panel + 17 线上页，Chrome 分批自愈）：确认死删三处——`.view-card .view-head h2`（view-head 里只有 span）、`@media print` 的 `.view-head .btn`（view-head 无按钮）、`.cat-list > .tiny`（空态分支实际输出 `.empty-hint`）。其余 68 个后台候选全是条件态/JS 注入态（`sv-pill.bad`、`kv-v.warn/bad`、`adm-hist-*`、`rv-*`、`theme-pop` 等均核实有产出方），保留。
- **评论开关布局修复**：`.adm-cmt-toggle` 去掉 `justify-content: space-between`（勾选框与「开启评论审核」label 曾经一个在左上一个在最右），checkbox 吃 `accent-color: var(--accent)`。
- **友链表单重做**（全后台最糙的一页）：`adm-fr-field` 内联 label 裸 input 改为 editor 同款 `.field` 纵向字段组 + `.adm-fr-grid` 两列网格；**网格必须放在内层 wrapper 上**——`display` 写到带 `hidden` 属性的 `form.adm-fr-edit` 上会顶掉 UA 隐藏规则，编辑表单默认全展开（且 hidden-guard 扫描器不认 `:is()` 写法，漏判报绿）。
- **全局 reset 补 `margin: 0`**：`button, input, textarea, select` 统一清零（此前 checkbox 吃 UA 默认 3px margin，开关行内错位）。

### Verification（2027-01-01 后台阶段 A 后）

- `npm test` 398 绿；`check:browser` 14 组全绿；CSS gzip 25965 / 26000 B（余 35 B）。
- `npm run deploy` 闸门通过：部署后 `check:live` 167/0 + sitemap 13/0 全绿；1440 浅/深两态截图核对评论开关行与友链表单（编辑表单 hidden 恢复正常）。

### Changed（2027-01-01 后台阶段 A 收尾：下线切换风格弹窗 + 行/空态语言）

只剩一套主题后，editor 顶栏的「切换风格」弹窗是页脚明暗三档的复制品。下线它腾出 CSS 预算，把阶段 A 剩余的后台层次一次补齐。

- **弹窗彻底下线**：删 `public/theme.js` 的 `panelHTML`/`open`/`close`/`place`/`initSwitcher`/`buttonHTML` 与 `syncUI` 的 `[data-theme-pick]` 同步，`public/app.js` 与 `public/editor.html` 的调用和按钮，`src/style.css` 的 `.theme-btn`/`.theme-pop`/`tp-*`/640 弹层媒体查询；保留 `THEMES`（站点设置下拉）、`pref`/`apply`/`syncUI`（页脚三档与右键菜单）。TC-44 `--muted` 消费点 163 → 156 签字。
- **行 / 徽章 / 空态语言**：`.kv-row`/`.rv-row`/`.adm-hist-row`/`.adm-audit-table tbody tr` 统一 hover 轻抬；`.sv-pill` 加字重，「公开」改语义绿徽章、私密/不列出改琥珀；`.sv-empty` 改虚线空态卡 + 柔和大圆点 + 居中文案（全后台 12 页共用 `emptyState()`，零 JS 改动）。
- **工作台主次分层**：首张「已发布文章」大卡（1.35fr + 主题色淡底 + 34px 数字），0 值卡数字弱化 `.dash-kpi.zero`。
- **操作日志筛选**：多于一种动作时渲染复用 `.tag`/`.year-filter` 的筛选 chips，点击按 `data-audit-act` 切 `tr.hidden`（不声明 `display`，避开 P-155）。
- **后台文案去黑话**：通知投递页改面向操作者的措辞，去掉 `comments.notify_status`、`WEBHOOK_URL`、`npm run verify:comment-e2e`、本机 dev 等开发细节；工具页仍保留命令速查。

### Verification（2027-01-01 后台阶段 A 收尾后）

- `npm test` 398 绿；`check:browser` 14 组全绿；`hidden-guard --check` 与 `check-pitfalls` 全绿；CSS gzip **25610 / 26000 B（余 390 B）**。
- 1440 浅/深两态 + 390 手机截图逐页核对；浏览器实测日志筛选 chips 点击后仅目标动作行可见。

### Changed（2027-01-02 后台阶段 B：工作台指标卡重构）

- **主指标大卡 + 次要指标紧凑行**：原来 5 张等宽 KPI 里两张 0 值也占大位，视线被平摊。现改为「已发布文章」独占主卡（40px 主色数字 + 右侧「管理文章 →」直达），待审核 / 待发布 / 今日浏览 / 友链在线四项收进一条细线分隔的紧凑指标带（22px 数字）；0 值数字 `.dash-kpi.zero` 弱化，900px 以下紧凑行折 2×2，480px 以下缩字号。
- **待办直达**：`todoBar` 只有非零待办渲染主色带下划线的可点数字（直达对应管理页），0 值只报事实不诱导点击；待审评论链接显式指向 `/admin/comments?status=pending`。
- **守卫**：`test-admin-nav.mjs` / `test-admin-extras.mjs` / `test-admin-atoms.mjs` 锁主卡与紧凑行结构、4 项数量、非零直达与 0 值无链接；注入验红（把 `.dash-kpi-strip` 改名、待办恢复全量出链接）均正确变红。

### Verification（2027-01-02 后台阶段 B 后）

- `npm test` 全绿；`check:browser` 14 组全绿；CSS gzip **25703 / 26000 B（余 297 B）**；TC-44 `--muted` 消费点 156 不变。
- 1440 浅/深两态 + 390 手机截图与 DOM 探针核对：主卡 1030×134、紧凑行 1030×99、四项各 257px、0 值无链接、三态零横向溢出；非零待办链接主色带下划线。
- `npm run deploy` 上线；部署后即时复检 2 条 ETag/304 为已知 `s-maxage=300` 缓存窗口假红，窗口后复跑 `check:live` **167/0 + sitemap 13/0 全绿**。

### Changed（2027-01-02 后台阶段 B 二期：媒体库网格化 + 操作日志组合筛选）

- **媒体库网格化**：媒体页从「列表行 + 打开链接」改成响应式卡片网格（桌面 `auto-fill minmax(150px,1fr)` 6 列，≤560px 收成 2 列 112px 起）；整卡是 `<a target="_blank" rel="noopener noreferrer">` 直达原图，缩略图 4:3 裁切，文件名单行省略，大小/上传时间走 mono 次要色。R2 概览从三行键值改复用工作台紧凑指标条（对象 / 合计 / 读取 三格一行）。页面仍零按钮、只读，空库/读取失败仍分两个状态。
- **操作日志组合筛选**：动作 chips 加每条计数（`全部 25` / `comment.moderation 11`）；新增操作人下拉（仅多于一种操作人时出现）与关键词搜索框（实时过滤，命中行用 `tr.hidden` 切换，不写 `display`）；右侧「显示 N / 共 M 条」随筛选更新，零匹配时显示表内空结果行「没有匹配的记录…」。
- **守卫**：`test-media.mjs` 新增 M-10（网格容器 / 每图一张可点卡片 / 三格概览 / 无旧 kv-row）；`test-admin-extras.mjs` 改为校验真实 HTML 元素（操作人下拉、搜索框、计数、chips 计数、空结果行）与脚本组合筛选接线；`theme-contract.js` TC-44 `--muted` 消费点 156 → 160。
- **验红**：媒体卡片 `<a>` 改 `<div>`、审计计数类改名，两项断言各自变红，恢复后全绿。

### Verification（2027-01-02 后台阶段 B 二期后）

- `npm test` 全绿（含 hidden-guard --check、check-pitfalls）；`check:browser` 全部通过；`check:size` gzip **25982 / 26000 B（余 18 B）**。
- 截图与 DOM 探针：媒体 1440 浅/深 6 列（卡宽 162 / 缩略图高 108、三格概览同一行 top=210）、390 手机 2 列、零按钮、零横向溢出；日志 1440 浅/深 + 390 手机零溢出（表格在 `.sv-table-wrap` 内横滚），chip 点击 + 关键词过滤后可见行与计数同步、无匹配显示提示。
- `npm run deploy` 上线成功（Version ID `0370b44a`）；部署后即时复跑 `check:live` **167/0 + sitemap 13/0 全绿**（未撞缓存窗口）。

### Changed（2027-01-02 CSS 产物保守压缩 + 阶段 C 编辑器工具条与字号层级）

- **CSS 产物压缩（`build-css-lib`）**：`stripCssComments()` 顺带压掉行首缩进、行尾空白与空行，产物保持「单行声明」格式；`public/style.css` raw 140325 B、gzip **25463 / 26000 B**（原 25982，省 519 B gzip，达成 ≤25900 目标）。`src/style.css` 源文件仍保留完整注释与缩进。
- **压后解析兼容**：`test-visual-fixes.mjs` 的触屏段 / 打印段提取改为花括号配平取块，`test-stat.mjs` 的 `.post-stat` 顶层计数改为按花括号深度 + 行首判定，不再依赖缩进。
- **编辑器工具条**（`public/editor.html`、`src/style.css`）：
  - 左侧「编辑 / 预览」改分段控件（卡片底 + 主色文字），同步滚动紧跟其右；12 个 Markdown 工具收进右侧卡槽，4 条细竖线分为「文字（H B I）/ 插入（链接、图片）/ 块结构（引用、列表）/ 代码（行内、代码块、Mermaid）/ 分割线」。
  - 工具按钮 30×28，默认字色由 `--muted` 提到 `--fg-soft`，hover 底色、`:focus-visible` 主色焦点环；12 个按钮补 `aria-label`。≤860px 工具条独占一行横滚。
- **字号层级**：标题输入 16 → 18px；写作区 14.5 → 15px（行高 1.85 → 1.8）；发布卡字段标签 11.5 → 12px；开关行 12.5 → 13px；定时标签 11.5 → 12px、定时输入 12 → 12.5px；标签页 12.5 → 13px、同步开关 11.5 → 12px。层级：标题 18 / 写作 15 / 控件与工具 13 / 标签与辅助 12。
- **守卫**：`test-admin-ui.mjs` ⑩ 新增（4 个 `.ed-sep`、12 个 `data-cmd` 全带 `aria-label`、卡槽与焦点环、窄屏横滚、6 处字号）；注入验红（标题字号 18→16、删一个分隔符）各自变红后恢复。TC-44 `--muted` 160 → 159（工具按钮字色提升到 `--fg-soft`）。

### Changed（2027-01-02 横幅小屏分流：960 宽 -sm 变体）

- 8 张横幅新增 960 宽 `-sm.webp`（原图 1920 宽的 34–43% 体积：归档 199→76 KB、首页 158→57 KB 等），`?v=` 哈希随文件字节（P-153 通用守卫自动核验）。
- `@media (max-width: 899px)` 把 4 个 `--bn-*` URL 变量换成 `-sm` 图，浅/深各 4 条；≥900px 仍吃 1920 原图。不用 `image-set`——它的 1x/2x 是分辨率维度，手机 DPR≥2 会选中 2x 大图档，按视口分流只能覆盖变量。
- 选择器用 `html:root:root`（浅，0,2,1）/ `html:root:root[data-mode="dark"]`（暗，0,3,1）：基底 `:root[data-theme]` 是 (0,2,0)、暗色块 (0,3,0)，`html:root` (0,1,1) 和带主题属性的写法都试过——前者特异性落败（真机漏判），后者会让 TC-06 骨架计数涨到 101。不带 `[data-theme]` 是有意为之，P-153 断言锁死。
- 真机分流矩阵实测（7 组）：390/899 浅深全 `-sm`、900/1440 全原图，断点精确切在 899/900。

### Verification（2027-01-02 横幅分流后）

- `npm test` 全绿（TC-06 100 条不涨）；`check:browser` 22 组通过 0 失败；CSS gzip **25810 / 26000 B**（余 190 B）。
- 注入验红：删 1 条 `-sm` 变量 → P-153 计数断言变红（7≠8），恢复后绿。手机 390 首页/归档浅深截图与 1440 对照视觉无损。
- `npm run deploy` 上线成功（Version ID `cb1070be`，asset version `myddfdr3`）；部署后即时 `check:live` **167/0 + sitemap 13/0 全绿**；线上 CSS 含 899 分流、`-sm` 图 200 可达。

### Verification（2027-01-02 横滚渐变提示后）

- `npm test` 全绿（含新增 ⑫ 断言：盖板 local + 阴影 scroll 层序、卡色盖板、右缘阴影）；注入把 local 改 scroll 后断言正确变红，恢复后全绿。
- 四宽度真机探针：900 放得下（504=504）阴影自动不出现；390/360/320 可滚（422 > 320/290/250），右缘卡色渐隐 + 阴影显示，滚到最右后左缘露出、右缘消失；4 层 background、`local, local, scroll, scroll` 附件实测正确，页面零横向溢出。
- `check:browser` 全部通过；CSS gzip **25652 / 26000 B**（余 348 B）。
- `npm run deploy` 上线成功（Version ID `57710c06`）；部署后即时 `check:live` **167/0 + sitemap 13/0 全绿**。

### Verification（2027-01-02 阶段 C 后）

- `npm test` 全绿；`hidden-guard --check`、`check-pitfalls` 全绿；`check:size` gzip **25463 / 26000 B**（距 25900 目标还有 437 B）。
- `scripts/verify-editor.mjs` 真机验证 **31 passed / 0 failed**（工具条插入、多文档、Monaco 同步不受影响）。
- 1440 浅/深 + 390 手机截图与 DOM 探针：工具栏高 51（桌面）/ 89（手机两行），工具槽 424×34，4 条分组线，零横向溢出；字号实测标题 18、标签 12、开关/标签页/工具 13、写作 15、预览 17。
- `check:browser` 全部通过；`npm run deploy` 上线成功（Version ID `bee09edc`）；部署后即时 `check:live` **167/0 + sitemap 13/0 全绿**（未撞缓存窗口）。

### Changed（2027-01-02 编辑器工具条收起/展开 + 窄屏自动切换）

- **收起/展开按钮**（`public/editor.html`、`src/style.css`）：工具条右侧新增 `.ed-tools-toggle`（30×30，`aria-controls="ed-tools"`、`aria-expanded`、`title`/`aria-label` 随态切换「收起工具条 / 展开工具条」）；收起态 `.ed-toolbar.collapsed` 隐藏 `.ed-tools`、按钮吸右、箭头旋转 180°，焦点环与悬停沿用主色语言。
- **窄屏自动切换**：`initToolbarToggle()` 以 `matchMedia('(max-width: 860px)')` 初始化并监听 `change`，≤860px 进入即收起、回宽屏自动展开；手动点按钮只改当前态，跨断点会被自动态接管。窄屏展开时按钮留在首行右侧（`order: 2; margin-left: auto`），工具槽独占第二行横滚（`order: 3`）。
- **守卫**：`test-admin-ui.mjs` ⑪ 锁按钮标记、收起态隐藏、按钮尺寸、箭头翻转、窄屏 order 与自动切换接线；`verify-editor.mjs` 新增 6 条真机断言（桌面手动收起/展开、390 窄屏自动收起、窄屏手动展开不撑宽、回 1440 自动展开）。注入验红（收起态 `display:none→flex`、删 `change` 监听）各自变红后恢复。

### Verification（2027-01-02 工具条收起/展开后）

- `npm test` 全绿；`check:size` gzip **25557 / 26000 B**（较 25463 +94 B，仍低于 25900 目标 343 B）；TC-44 `--muted` 维持 159。
- `scripts/verify-editor.mjs` 真机验证 **37 passed / 0 failed**（原 31 + 收起/展开 6 条）。
- 1440 浅/深 + 390 截图与 DOM 探针：桌面展开工具槽 424×34、收起后工具栏 49px、按钮始终贴右（x=1354）；390 进入自动收起、手动展开后工具栏 89px、工具槽 322×34 内横滚（scrollW 422）、零横向溢出。
- `check:browser` 全部通过；`npm run deploy` 上线成功（Version ID `aace27bb`）；部署后即时 `check:live` **167/0 + sitemap 13/0 全绿**。

### Fixed（2027-01-02 编辑器工具条临界宽度收口）

- **实测结论**：≤860 窄屏横滚不挤压——按钮恒 30×28、分隔线 1px、工具槽单行 34px 高，只有宽度 <~480 时 scrollWidth 422 才超出 clientWidth（320 宽仍无页面横向溢出）；滚动条隐藏属移动端惯例，末两个工具（Mermaid、分割线）靠滑动到达。
- **修 861–1060 中间宽度**：此前侧栏还在、工具条仍单行，工具卡被压到内部折两行（64px 高、4 条视觉行），标签页文字竖排。新增 `@media (max-width: 1060px)` 仅接管工具条三件套（`flex-wrap`、工具槽 `order:3; width:100%; overflow-x:auto; nowrap`、按钮 `order:2; margin-left:auto`），折成「标签/同步/收起钮 + 工具槽」两行；工具槽 467–630px 宽完整容纳 422px，无需横滚。≤860 的自动收起/展开 JS 阈值保持不变。
- **标签页防竖排**：`.ed-tab` 补 `white-space: nowrap`。
- **守卫**：`test-admin-ui.mjs` ⑩ 媒体查询断言 860 → 1060 并加 `.ed-tab` nowrap 判据（注入改回 860 变红）；`verify-editor.mjs` 新增 900 宽真机断言（工具槽 ≤40px 高、单行不折、标签高 ≤32、无横向溢出）。

### Verification（2027-01-02 临界宽度收口后）

- `npm test` 全绿；CSS gzip **25551 / 26000 B**（比上一版还少 6 B）；`check:browser` 全部通过；`verify-editor.mjs` **38 passed / 0 failed**。
- 17 个宽度实测（1440 → 320）：1440–1100 单行 51px；1024–861 两行 89px、工具槽单行 34px、完整容纳；860–480 自动收起、展开后两行、≥560 无横滚；480–320 自动收起、展开后 tool slot 横滚 422px、按钮 30×28、分隔 1px、无页面溢出。
- `npm run deploy` 上线成功（Version ID `4d85619d`）；部署后即时 `check:live` **167/0 + sitemap 13/0 全绿**。

### Changed（2027-01-02 横幅 preload：CSS 背景图提前进下载队列）

- 四处横幅（首页 hero / 归档 / 友链 / 文章抬头）都是 CSS 背景图，浏览器要等 CSS 下载+解析完才会发现它们——LCP 前最后一道串行。不走 103 Link 头：明暗档（`x_mode` 是 localStorage 偏好，服务端不知道）与 ≤899px 的 `-sm` 分流都得在浏览器端现场判，Link 头只能写死一个 URL，猜错就是替用户白下一份 1920 大图。
- 新增 `src/banners.js`：URL 清单（4 页 × 浅/深 × 大/小屏 16 条）从 `src/style.css` 的 `--bn-*` 变量手工同步，`bannerPreloadTag(kind)` 出一行自足内联脚本——读 themeboot 已写好的 `data-mode` / `data-theme` 属性（与 CSS 同一份判定），`matchMedia('(max-width: 899px)')` 与分流断点同源，createElement 一条 `link[rel=preload][as=image]`。
- 注入点在 `injectTheme` 的 `</head>` 前（`stampAssets` 之后），按 body 标记识别页面（`hero-brand` / `arch-shell` / `friend-apply` / `wrap-post`），不按路由表——路由怎么改都不会多注或漏注；`isPagePath` 守卫把后台/登录排除。replacement 用函数形式（$ 展开陷阱守卫）。
- `fetchpriority="high"` 只给首页 hero（它是 LCP）；归档/友链/文章抬头是装饰位，不与正文首图（`thumbTag` 已 high）抢带宽。**必须 `setAttribute` 写**：`e.fetchpriority=` 的 IDL 赋值在这份 Chrome 不反射成 attribute，等于没设——真机探针实测，不是猜的。
- 守卫：`test-visual-fixes.mjs` 新增两块——清单与 CSS/文件字节三面对账（改图忘同步清单 = 红）、注入脚本判据与 899 断点一致 + 只有 hero 带 `setAttribute("fetchpriority","high")`；注入接线断言（isPagePath、四个 body 标记、函数形式 replacement）。

### Verification（2027-01-02 横幅 preload 后）

- `npm test` 全绿；本地 dev 真机探针 **17/17 通过**：4 页 × 明暗 × 宽窄，`link[rel=preload]` 的 href 与 CSS 实际吃的档位逐组一致，hero 四组 `fp=high`，`/categories` 预载 0 条。
- 防双下载实测：首页 performance entries 里 `/banners/` 请求恰好 1 条——preload 与 CSS 背景图请求被浏览器按同 URL 去重，没有白下。
- 本地踩坑复证：`.wrangler/state/v3/cache` 的 caches.default 落盘缓存跨 dev 重启存活，改 `src/` 后热重载仍吐旧 HTML——清缓存重启后新脚本才出现（与 P-131 同源，别再按「没生效」去查代码）。

### Verification

- `npm run build:sri`：CSS gzip 25281 / 26000 B（余 719 B）。
- `npm test`、`npm run check:browser`：全绿（新增 7 条断言均已改坏验红或已在旧现场验证会红）。
- `npm run check:live`：线上基线 **167 通过 / 0 失败**；新「待上线 slug 不出死链」断言在旧线上代码下正确报红 3 个 slug，本地 dev 下通过；D1 存量回填 `--check` 0 空行。

## [v1.2.16] — 2026-12-20

- 全站封面换日系轻小说插画风格，标题卡 PNG → WebP + 6 张预设底图（`1b407e7`）。
