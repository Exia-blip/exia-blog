# Exia Blog

<p>
  <img src="https://img.shields.io/badge/CI-GitHub%20Actions-blue?logo=githubactions&logoColor=white" alt="CI: GitHub Actions">
  <img src="https://img.shields.io/github/v/tag/Exia-blip/exia-blog?label=version" alt="latest git tag">
  <img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT">
  <img src="https://img.shields.io/badge/Cloudflare-Workers-F38020?logo=cloudflare&logoColor=white" alt="Cloudflare Workers">
  <img src="https://img.shields.io/badge/%E8%BF%90%E8%A1%8C%E6%97%B6%E4%BE%9D%E8%B5%96-0-brightgreen.svg" alt="zero runtime dependencies">
</p>

**在线：[exia.de5.net](https://exia.de5.net)** — 旧域仍绑同一个 Worker，canonical 一律归一到主域。

跑在 Cloudflare 全家桶上的个人博客系统：**Workers + D1 + R2 + Workers AI + Static Assets**。没有服务器、没有运行时依赖、不需要备案，把域名托管到 Cloudflare 即可上线。视觉风格为「夜读 · Night Atelier」，整套站点只有这一套主题。

<img src="docs/preview.webp" alt="Exia 的博客 首页（夜读 Night Atelier）" width="100%">

## 目录

| 上手 | 深入 |
|---|---|
| [功能](#功能) · [风格与封面](#风格与封面) · [目录结构](#目录结构) · [本地开发](#本地开发) · [部署](#部署) · [后台](#后台) | [换域名 / 换账号](#换域名--换账号) · [安全与缓存](#安全与缓存) · [数字口径](#数字口径) · [测试与自检](#测试与自检) · [文档索引](#文档索引) |

## 功能

| 能力 | 实现 |
|---|---|
| GitHub OAuth 登录 | HMAC-SHA256 签名 cookie（无状态，不查库）；管理员由 `ADMIN_LOGINS` 指定，空库引导用 `BOOTSTRAP_TOKEN`，**不按登录顺序发放** |
| 文章写作 / 编辑 | `/editor` 多篇同开、页签切换，正文 / 撤销栈 / 光标各篇独立；Monaco 作为显示层，`textarea` 始终是数据源，CDN 拉不到就退回原生 textarea |
| 实时保存 | 输入即写 `localStorage`（按文档分键），停输 3 秒自动落库，`Ctrl/Cmd + S` 立即保存 |
| Markdown 同构渲染 | `public/md.js` 同时被 Worker 与浏览器 import：编辑器预览与线上输出一致；内置零依赖语法高亮、mermaid 按需渲染、无 JS 时显示源码 |
| AI 摘要 | 保存 / 发布时生成导语，同时用于文章页、列表简介、SEO description 与 RSS；可手动改写或重新生成 |
| 封面与插画 | `posts.cover` → 正文首图 → 预设图三层兜底；列表与头图走无字动漫插画 + HTML 标题，烧录标题卡只留 `og:image` / RSS（见下节） |
| 定时发布 / 投稿审核 | 未来 `published_at` 到点自动进首页 / RSS / sitemap；普通用户发文进 `pending`，管理员在 `/admin/review` 通过后公开 |
| 私密文章 / 不列入首页 | 仅作者可见（未登录访问 404 不泄露存在性）；`hidden` 可让文章线上直达但不进列表 |
| 图片上传 | 拖拽 / 粘贴，SigV4 presigned PUT 直传 R2（S3 兼容），自动插入 Markdown；未配 S3 凭据则回退 Worker 中转，读图走 `/img/<key>` 代理 |
| 评论 | 两级回复树、游客可评、博主标记、管理员可删；Turnstile 人机验证、垃圾评论打分、先审后发开关，新评论经 webhook 推企微 / 飞书 / Slack / Discord |
| 友链 | `/friends` 申请与管理；Cron 每 20 分钟巡检，卡片小圆点三态（通 / 异常 / 拿不到响应），悬停看 HTTP 码与耗时 |
| 聊天室 | `/chat` 短轮询、页面隐藏自动停请求、侧栏入口与未读红点 |
| 内容出口 | 分类 `/cat/`、标签 `/tag/`、栏目总览 `/categories`、归档 `/archive`、搜索 `?q=`、系列、数字专栏、RSS（带 `content:encoded` 全文）、sitemap、`/llms.txt` |
| 数据治理 | D1 结构版本化（`migrations/`）、文章版本历史（每篇最近 30 版）、操作审计 `/admin/audit`、自建 PV 统计 `/admin/stats` |

## 风格与封面

**唯一主题 `anzhiyu`（夜读 · Night Atelier）**：无主题切换入口，只保留页脚明暗三档（跟随系统 / 浅色 / 深色）。主题名不读 `localStorage.x_theme`，由服务端 `__THEME_DEFAULT__.theme` 定值；`x_mode` 明暗仍读本地。色板一主色三阶，浅 `--accent #4f5bd5`、深 `#8b9cff`，蓝只做强调与细线，纸面承载内容，无常驻重阴影、零橙。

**封面分工**（`src/cover.js` / `public/cover.js`）：

| 路径 | 用途 | 说明 |
|---|---|---|
| `/illustrations/<slug>.webp` | 首页卡片、头图、Pjax 重绘 | 1200×630 无字动漫插画，标题由 HTML 排版，杜绝双标题 |
| `/cards/<slug>.webp` | `og:image`、RSS enclosure | 同底图烧录标题的分享卡 |
| `/thumbs/auto-N.webp` | 手填图之前的兜底缩略图 | 416×272 WebP，按文章 id 稳定轮换 |
| `/thumbs/auto-N.jpg` | 预设图大图 | 1200×784 JPEG，给 og 用 |

服务端 `shapePost` 与客户端共用 `display_cover` 映射，SSR 与 Pjax 不会闪回带字卡。34 篇排期稿各有一张独立生成的动漫插画底图；其余文章按 slug 从预设底图稳定轮换。完整设计决策与变更记录见 [`docs/NIGHT-ATELIER-CHANGES.md`](docs/NIGHT-ATELIER-CHANGES.md)。

## 目录结构

```
exia-blog/
├── wrangler.jsonc        # Workers / D1 / R2 / AI / Cron / 静态资源绑定
├── schema.sql            # D1 建表副本，与 migrations/ 等价（test-schema 锁）
├── migrations/           # 结构变更唯一来源，0001 为基线
├── cors.json             # R2 CORS（直传需要）
├── src/
│   ├── index.js          # 入口：路由、SSR meta / 主题注入、图片代理、RSS
│   ├── api.js            # 全部 API
│   ├── routes.js         # 路由与常规页面分发
│   ├── auth.js           # GitHub OAuth + 签名会话
│   ├── admin-ui.js       # 后台页面骨架与 styleCssLink()
│   ├── admin-pages.js    # 后台页面渲染
│   ├── cover.js          # 封面三层兜底 + display_cover / ogCoverOf
│   ├── style.css         # 夜读色板与全部样式源（→ public/style.css）
│   ├── cache.js          # 边缘缓存策略（HTML EDGE_SWR=60）
│   ├── assets.js         # 静态资源缓存与 ?v= 版本戳
│   ├── assets.gen.js     # build:sri 生成的哈希 / integrity 清单
│   ├── theme-contract.js # 主题契约与 token 白名单
│   ├── themeboot.js      # data-theme / data-mode 首屏引导
│   ├── cron.js           # 友链巡检 + 评论补推 / 清理
│   ├── spam.js           # 垃圾评论打分
│   ├── s3.js / ai.js / webhook.js / chat.js / stats.js / ...
│   └── sw.js             # Service Worker（networkFirst，不做超时回落旧 HTML）
├── public/
│   ├── index.html / post.html / editor.html / archive.html / categories.html
│   ├── chat.html / friends.html / login.html / 404.html
│   ├── md.js             # Markdown 渲染器（前后端同构）
│   ├── cover.js          # 封面分配规则（前后端同构）
│   ├── theme.js          # 明暗三档切换面板
│   ├── app.js / pjax.js / boot.js / style.css
│   ├── illustrations/    # 86 张无字插画（列表 / 头图）
│   ├── cards/            # 86 张烧录标题卡（og / RSS）
│   ├── thumbs/           # 预设图与自动缩略图
│   ├── banners/          # 全站风格图（首页头图 / 文章页背景 / 归档 / 友链，WebP）
│   └── vendor/           # 自托管前端依赖
├── content/              # 文章 Markdown 源稿 + EDITORIAL.md 排期登记
├── scripts/              # 测试、部署闸门、卡片生成、数据迁移与体检脚本
├── docs/                 # 预览图与夜读变更说明
├── DEPLOY.md             # 部署与 CI 判据真源
├── PITFALLS.md           # 踩坑与断言编号登记
└── THEME-CONTRACT.md     # 主题契约说明
```

## 本地开发

需要 Node.js 18+ 与已登录的 Wrangler：

```bash
npm install
npm run db:init:local      # 本地 D1 应用全部迁移
npm run dev                # wrangler dev，默认 http://127.0.0.1:8787
```

改 `src/style.css` 后必须重建产物与 SRI，并清掉本地缓存再重启 dev，否则 integrity 会拦掉新 CSS（P-131）：

```bash
npm run build:sri
rm -rf .wrangler/state/v3/cache
```

改 `public/md.js` / `src/clean.js` / `src/cover.js` 后跑 `npm run backfill:html -- --all` 回填正文 HTML。

## 部署

完整判据与 CI 自动修复规则见 [`DEPLOY.md`](DEPLOY.md) 第 0 节。生产发版统一走 `npm run deploy`（`scripts/deploy.mjs`），它已硬化这些闸门：环境预检 → `npm test` → `check:schema` → `check:live` 取基线 → `wrangler deploy` → 再跑 `check:live` 对照。步骤顺序由 `scripts/test-deploy-gates.mjs` 锁住。

### 0. 前置

- Cloudflare 账号，域名 NS 已托管到 Cloudflare
- 一个 GitHub 账号（建 OAuth App，Callback 填 `https://你的域名/auth/callback`）

```bash
npm install
npx wrangler login
npx wrangler d1 create blog-db     # 把 database_id 填进 wrangler.jsonc
npx wrangler r2 bucket create blog-images
npm run db:init                    # 应用 migrations/
```

### 1. 配置 `wrangler.jsonc` 的 vars

```jsonc
"vars": {
  "SITE_NAME": "Exia 的博客",
  "SITE_DESC": "写字的地方",
  "SITE_ORIGIN": "https://你的域名",   // 只写 scheme + host，不带路径和末尾斜杠
  "SITE_THEME": "anzhiyu",
  "SITE_MODE": "auto",
  "GITHUB_CLIENT_ID": "你的 Client ID",
  "R2_PUBLIC_BASE": ""
}
```

换域名只改 `SITE_ORIGIN` 这一行再部署，脚本统一读 `scripts/site-origin.mjs`。

### 2. 写 secrets

```bash
node -e "console.log(require('crypto').randomBytes(32).toString('base64url'))" | npx wrangler secret put SESSION_SECRET
npx wrangler secret put GITHUB_CLIENT_SECRET

# 可选：R2 直传（不配则走 Worker 中转）
npx wrangler secret put R2_ACCOUNT_ID
npx wrangler secret put R2_ACCESS_KEY_ID
npx wrangler secret put R2_SECRET_ACCESS_KEY
npx wrangler secret put R2_BUCKET_NAME

# 可选：评论通知 / 人机验证 / 管理员名单
npx wrangler secret put WEBHOOK_URL
npx wrangler secret put BOOTSTRAP_TOKEN
```

`secret put` 在脚本里会卡等待输入，用 `printf '%s' '值' | npx wrangler secret put NAME` 传值。通知与 Turnstile 推荐先走 `npm run setup:webhook -- '<url>'` / `npm run setup:turnstile -- '<sitekey>' '<secret>'`，写入前用真实请求验一遍。

### 3. 上线

```bash
npm run preflight
npm run deploy
```

若需 R2 直传，把 `cors.json` 的域名改成你的，再 `npx wrangler r2 bucket cors put blog-images --file=./cors.json`。

**刚部署完 5 分钟内** `check:live` 可能撞 `s-maxage=300` 边缘缓存窗口，只报 ETag / 304 那一组假红，等窗口过再跑即可；`npm run deploy -- --skip-live-precheck` 是显式逃生口（仅用于已知基线会因新判据故意判红的场景）。

### 4. 改表结构

结构变更只走 `migrations/NNNN_*.sql`（`IF NOT EXISTS`；破坏性语句必须带 `-- @allow-destructive`），`schema.sql` 是副本：

```bash
npm run schema:plan          # 看还有哪些迁移没应用
npm run schema:apply:local   # 本地验证（跑两次应 No migrations to apply）
npm run schema:apply         # 应用线上
npm run check:schema         # 确认线上结构与 migrations 一致
```

## 后台

入口 `/admin`，所有子页在四栏侧栏里（概览 / 内容 / 系统 / 工具）：

| 路径 | 用途 |
|---|---|
| `/editor` | 文章编辑、定时发布、版本历史、分类、站点设置、图片上传 |
| `/admin` | 工作台：待办条（待审评论 / 24h 待发 / 友链异常 / 通知失败）+ 五个 KPI |
| `/admin/review` | 投稿审核 |
| `/admin/comments` | 评论处置与先审后发 |
| `/admin/friends` | 友链管理与手动探测 |
| `/admin/audit` | 操作审计（只读） |
| `/admin/stats` | 自建访问统计 |

管理员席位由 `ADMIN_LOGINS`（逗号分隔的 GitHub login）或空库时的 `BOOTSTRAP_TOKEN` 授予，库里有行之后引导令牌自动失效。

## 换域名 / 换账号

**换域名（同一个 Cloudflare 账号）不需要搬数据。** D1 和 R2 绑在账号上，跟域名无关。只需三步：

1. `wrangler.jsonc` 的 `SITE_ORIGIN` 改成新域名
2. CF Dashboard 给 Worker 绑新域名
3. GitHub OAuth App 的 Callback URL 改成 `新域名/auth/callback`

**旧域别急着解绑**：301 是 Worker 打的，解绑之后旧域既没有内容也没有跳转，历史外链全断；留着绑定即可，`src/cron.js` 的 `LEGACY_SELF_HOSTS` 已把它排除友链自检。运行时代码从 `SITE_ORIGIN` / canonical 派生域名，唯一要动的是 D1 里指向旧域名的本站友链数据（后台改，属数据不属代码），`npm run migrate:plan` 会打印清单。

**换账号 / 灾备重建**才要搬数据：

```bash
npm run migrate:export                    # 旧账号导出 D1 全库 + 配置快照 + R2 图片命令清单
npm run migrate:import -- --apply          # 新账号灌 D1（不加 --apply 是 dry-run）
sh backups/<日期>/r2-get.sh               # 旧账号登录态下拉图
sh backups/<日期>/r2-put.sh               # 新账号登录态下灌图
npm run make:variants                     # 重生成变体
npx wrangler secret put SESSION_SECRET
npx wrangler secret put GITHUB_CLIENT_SECRET
npm run deploy
```

`manifest.json` 只记 secrets 的**名字**不记值，密钥必须在新账号重新 `put`。导出目录含文章全文与用户邮箱，`.gitignore` 已排除，别外传。

D1 → R2 滚动备份（保留 7 份）：`node scripts/backup-upload.mjs --dry-run` / `node scripts/backup-upload.mjs` / `node scripts/backup-drill.mjs`。备份写在同桶 `backups/` 前缀，`/img/backups/*` 已被 `isPrivateImageKey()` 挡住，不会公开读取。

库结构以 `migrations/` 建出来的为准（当前 **14 张业务表 / 19 个索引**，`scripts/test-docs-numbers.mjs` 会拿这个数和 DDL 对账）。库里另外三张表不是本站的：`d1_migrations`、`sqlite_sequence`、`_cf_KV`；用 `sqlite_master` 数出来是 17，别拿这个数字对账。

## 安全与缓存

- **CSP nonce 制**；JSON / XML 不带 CSP；`nosniff` 全站；`X-XSS-Protection: 0`；`Access-Control-Allow-Origin: *` 只许 manifest；`X-Frame-Options: DENY`
- **资源级判定只有 `ownerOrAdmin()`**；会话是无状态签名 cookie，没有服务端吊销，要踢人改 `SESSION_SECRET`
- **静态资源版本化**：任何页面引用 `/style.css` 必须带 `?v=<内容哈希>`（服务端直出页用 `src/admin-ui.js` 的 `styleCssLink()`）；带版本号一年 immutable，裸链接只有 `max-age=300, stale-while-revalidate=3600`
- **HTML `EDGE_SWR=60`**（`src/cache.js`）：防止 CF 国内节点跨天吐旧 HTML 让下架配置复活；Service Worker 走 `networkFirst`，超时不回落旧 HTML
- **SSR 注入用户内容一律函数形式 replacement**：`.replace(占位, () => ...)`，避免 `$&` / `` $` `` / `$'` / `$$` 被当替换模式展开；`scripts/test-replace-injection.mjs` 守着
- **时区**：库里存 UTC 裸字符串；给人看的日期走 `localDay()` / `localParts()`（固定 UTC+8），喂机器的 JSON-LD / sitemap / RSS 保持 UTC
- **输入防护**：登录 `?next=` 开放重定向、评论 website 伪协议、canonical 域名派生、搜索 LIKE 通配符转义，分别由 `safeNext()` / `safeWebsite()` / `siteOrigin()` / `searchMatch()` 统一收口

## 数字口径

这份文档里出现的「篇」有三种含义，对不上不是数据错了，是口径不同。看数字前先认口径：

| 说法 | 指什么 | 来源 |
|---|---|---|
| **已发布** | 到点可见：`published_at <= now` + `is_private=0` + `hidden=0` + `review_status='approved'` | `/api/posts` 的 `total`、sitemap 条数、RSS `<item>` 条数、首页分页的 `pages` |
| **全库** | `posts` 表的行数，含私密、未列出、待审、未到点的定时稿 | `SELECT COUNT(*) FROM posts` |
| **第 N 篇** | `content/` 下的文件编号，写作顺序，与发布日期无关 | 文件名前缀、`EDITORIAL.md` |

三处必须一致的是**已发布**这一口径：`/api/posts` 的 `total`、`sitemap.xml` 的 `/p/` 条数、`rss.xml` 的 `<item>` 条数。任何一处不同都说明某个查询漏了闸门（`timeGateSql()` / `review_status` / `is_private`），`check:live` 有断言守着。

表数同理：`check:schema` 报的是**业务表**，`sqlite_master` 会把 `d1_migrations`、`sqlite_sequence`、`_cf_KV` 一起数进来。

## 测试与自检

```bash
npm test              # 全量单测 + 文档数字对账 + PITFALLS 双向对账（CI check job）
npm run check:browser # 页面级浏览器断言（CI browser job，自动选空闲端口）
npm run check:live    # 线上体检：主站 + sitemap + 数字一致性 + 计数一致性
npm run check         # a11y 对比度 + CSS 体积预算 + PITFALLS 对账
```

CSS 预算：产物 `public/style.css` gzip ≤ 26000 B；`src/style.css` 是源，页面 / SRI / 预算只认产物。

## 文档索引

| 文档 | 内容 |
|---|---|
| [`DEPLOY.md`](DEPLOY.md) | 部署自检清单、CI 变红自动定位与修复判据（判据真源） |
| [`PITFALLS.md`](PITFALLS.md) | 踩坑长文与断言编号登记（P- / TC- / AP- 系列）；缓存、ETag/304、CLS、时区、友链 SSRF、评论防滥用、图片变体与 SVG 沙箱等实现细节都在里面 |
| [`THEME-CONTRACT.md`](THEME-CONTRACT.md) | 主题契约、变量槽位与渲染边界 |
| [`docs/NIGHT-ATELIER-CHANGES.md`](docs/NIGHT-ATELIER-CHANGES.md) | 夜读 Night Atelier 风格变更说明 |
| [`CHANGELOG.md`](CHANGELOG.md) | 变更记录（版本真源为 git tag + Release） |
| [`content/EDITORIAL.md`](content/EDITORIAL.md) | 文章登记与排期 |

License: MIT — 见 [`LICENSE`](LICENSE)。
