# Changelog

本文件记录 `Exia-blip/exia-blog` 的实质变更。版本真源为 git tag + GitHub Release（当前最新 tag：`v1.2.16`），`package.json` 的 `version` 不参与发版。风格与封面的详细设计过程见 [`docs/NIGHT-ATELIER-CHANGES.md`](docs/NIGHT-ATELIER-CHANGES.md)。

## [Unreleased] — 2026-12-27

对应 `v1.2.16` 之后的 9 次提交（`e96bc3d` .. `8b1f840`）：全站动漫插画封面体系、唯一风格「夜读 · Night Atelier」落地，以及 README 全量重写。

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

### Verification

- `npm run build:sri`：CSS gzip 25281 / 26000 B（余 719 B）。
- `npm test`、`npm run check:browser`：全绿（新增 7 条断言均已改坏验红或已在旧现场验证会红）。
- `npm run check:live`：线上基线 **167 通过 / 0 失败**；新「待上线 slug 不出死链」断言在旧线上代码下正确报红 3 个 slug，本地 dev 下通过；D1 存量回填 `--check` 0 空行。

## [v1.2.16] — 2026-12-20

- 全站封面换日系轻小说插画风格，标题卡 PNG → WebP + 6 张预设底图（`1b407e7`）。
