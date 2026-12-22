# 「夜读 · Night Atelier」风格变更说明

- **站点**：`https://exia.de5.net`（`Exia-blip/exia-blog`）
- **范围**：2026-12-20 ~ 2026-12-23，从 34 篇排期稿独立插画底图到夜读零橙收尾
- **状态**：已上线；线上体检 **166 通过 / 0 失败**；无新建 tag（仍 `v1.2.16`）
- **最新资产版本**：`mxyx0mxj`（`style.css?v=e8714f7735`）

## 1. 背景与判断

原站是 anzhiyu 主题下的「白卡 + 实心蓝紫渐变块」（分类卡、图标簇、作者卡、订阅卡），与暗色动漫封面抢戏，整体偏后台控制台；同时封面 WebP 把标题烧进图里，卡片下方又排 HTML 标题，头图一眼读到两遍。

风格定为 **「夜读 · Night Atelier」**：一主色三阶，蓝从「填充」退为「强调」，纸面承载内容，列表与头图用无字动漫插画 + HTML 标题，烧录标题卡只留 `og:image` / RSS。

## 2. 分项变更

| 分项 | 内容 | 关键文件 |
|---|---|---|
| 独立插画底图 | 34 篇排期稿按标题逐篇生成 34 张互不相同的日系轻小说插画（蓝紫主调、右侧主体、左侧留白），裁 1200×630 WebP；`base_for()` 优先取独立底图，其余文章仍轮换 4 张预设 | `scripts/anime-bases/scheduled/`、`scripts/gen-title-cards.py` |
| 色板 | 浅 `--bg #f5f7fd` / `--fg #1b2038` / `--muted #626c86` / `--accent #4f5bd5`（4.89:1 过 AA）；深 `--bg #101220` / `--card #191c2f` / `--fg #eef0ff` / `--accent #8b9cff`；灰阶全带蓝调、零中性灰、零橙 | `src/style.css`、`src/theme-contract.js` |
| 去实心蓝块 | `.hb-ico` 描边徽标、`.hero-cat` 纸面 + 1px 细线、作者卡纸面 + 3px 顶线、订阅卡纸面 + 3px 左线、`.hf-more` 纯主色；标题改衬线 `var(--serif)` | `src/style.css` |
| 生效主题块对齐 | `:root[data-theme="anzhiyu"]` 浅/深九槽逐槽对齐夜读基座，删掉 `--serif`/`--sans` 覆写，只保留 `--radius:16px` 形状差异 | `src/style.css` |
| 主题部件块覆盖修复 | 删 `.post-head h1 { font-family: var(--sans) }`（文章页标题此前无衬线）；`.btn.primary` 由旧渐变 `#425aef→#6f8dff` + 重阴影改纯主色 `var(--accent)` | `src/style.css` |
| 零橙 / 无常驻重阴影收尾 | ① 清掉随已下线标签栏留下的 8 条 `--tw` 色相圆点死规则（含橙 `#c47a00` / `#f0b976`，全局无 `var(--tw)` 消费）；② `.md h2::before` 紫渐变 `#b06bff` 改纯主色竖条；③ `.post-card` / `article` / `.comments` / `.toolbar .search input` 去常驻重阴影改 `1px solid var(--line)`，`.post-card:hover` 抬升 2px + 主色细线（120ms） | `src/style.css` |
| 封面分工 | 新增 82 张 1200×630 无字 WebP 到 `public/illustrations/`；补 `display_cover` 字段贯通 `shapePost`、SSR 与客户端 Pjax；`/cards/` 烧录标题卡只留 `og:image` / RSS；`/illustrations/` 进缓存与版本戳白名单 | `scripts/gen-illustrations.py`、`src/cover.js`、`src/api.js`、`src/index.js`、`public/cover.js`、`public/index.html`、`src/assets.js` |
| 断言与文档 | `check-live.mjs` 新增 20 条（`[P-DISPLAY]` 展示图链路与 Pjax 模板、`[P-151]` 十条生效色板与主题部件块）；`test-ux-l3.mjs` `[P-088]` 从「`--tw` 只许在主题块内」收紧为「`--tw` 清零」；`test-cards` / `test-sri` / `check-live` 同步新口径；`PITFALLS.md` P-151 更新 | `scripts/check-live.mjs`、`scripts/test-ux-l3.mjs`、`scripts/test-cards.mjs`、`scripts/test-sri.mjs`、`PITFALLS.md` |

## 3. 关键排查结论

1. **改 `:root` 不等于改线上**：唯一主题 `data-theme="anzhiyu"` 的变量块 (0,2,0) 压过 `:root`，首轮只生效了「去实心蓝块」，色板与衬线标题实际没变。P-151 改为验「生效主题块 == 夜读基座」的关系，不写死色值。
2. **列表封面接通要穿三层**：`shapePost` 把 `cover` 换成轮换预设图，光改 SSR 模板会空转；补 `display_cover` 后服务端、客户端首页、Pjax 翻页三处统一。
3. **P-039 曾验错对象**：只验 `cover` 而真正渲染 `display_cover`，后者 404 也全绿；现已并入可达性检查并验首页 10 张插画全唯一、带 `?v=`、200 + WebP + immutable。
4. **主题部件块是第二层覆盖**：变量块修完仍抓到 `.post-head h1` 无衬线、`.btn.primary` 旧渐变，以及本轮收尾的三处橙/紫/重阴影；现由 P-151 十条一起守住。

## 4. 线上主题块覆盖复查（最终）

解析线上 `style.css` 全部 67 个 `:root[data-theme="anzhiyu"]` 选择器并浏览器实测计算样式，仍写死非 token 值的只剩：

| 规则 | 值 | 判定 |
|---|---|---|
| `:root[data-theme="anzhiyu"]` / `[data-mode="dark"]` | 九槽色值与夜读基座逐槽相等 | 刻意对齐，P-151 验关系 |
| `header.site .inner` / `.hero` | `border: 0` | 形状差异，去通栏边框 |
| `.btn.primary` | `color: #fff` | 主色底白字，对比度过 AA |

其余覆盖全走 `var(--*)` 或 `color-mix`，无未授权色值、无常驻重阴影、无字体覆写。通用层刻意保留的功能语义色（语法高亮 `--tok-n`、待办勾选橙棕、警告点、评论头像色）不属于主题块，未动。

## 5. 验证与闸门

- `npm run build:sri`：CSS gzip **25033 / 26000**（余 967 B，较落地前净减 774 B）
- `npm test`：全量绿；`check:browser`：全量绿
- `npm run check:live`：**166 通过 / 0 失败**（146 → 159 → 163 → 166）
- 注入验证：旧 CSS 命中 10 块橙/紫硬编码 + 8 处 `--tw` + 4 个重阴影块 + `h2` 非纯主色 → 红；坏 `display_cover` → 404 被抓到；恢复后全绿
- 浏览器实测：首页卡片/文章/评论/搜索 `box-shadow: none`、边框 `rgb(223,228,242)`；`.md h2::before` `rgb(79,91,213)` 纯色无渐变；文章页 H1 `Iowan Old Style`

## 6. 提交清单

```
e96bc3d feat(cover): 34 篇排期稿改用逐篇独立动漫插画底图
241f920 feat(style): 夜读 Night Atelier 风格落地 + 列表无字插画分工
53f8d16 fix(style): 列表与头图接通逐篇无字插画 display_cover
c8a512f test(assert): 缩略图断言覆盖 /illustrations/ 版本号与缓存
c1fa8d8 fix(style): 生效主题块对齐夜读色板 + 补线上展示图与色板断言
4ed71c6 fix(style): 解除主题块对文章标题与按钮的覆盖 + 补 Pjax 与部件块断言
4b95ecf fix(style): 夜读零橙与无常驻重阴影收尾 + 补 P-151/P-088 断言
```

设计稿：`exia-blog-style-proposal.html`（工作区根，自包含，明暗可切）；本说明：`docs/NIGHT-ATELIER-CHANGES.md`。
