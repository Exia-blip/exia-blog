-- 由 scripts/seed-84.mjs 生成，勿手改
-- 第 84 篇：周三 09:00 北京时间（01:00 UTC），重放幂等
-- INSERT 带 html_content / cover_body：与 src/api.js 新建路径同口径
-- renderBody 按本文 tags 白名单出正文内联 /tag/ 链接

INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('night-atelier-override-chain', '改 :root 不生效、标题仍旧无衬线：给这个站设计一套配色的三层覆盖链', '## 结论

给这个站设计一套合适的风格，落在「夜读 · Night Atelier」上：一主色三阶，蓝从「填充」退回「强调」，纸面承载内容，列表与头图用无字插画，烧录标题的卡片只留给 `og:image` 和 RSS。整套改动最难的不是挑颜色，是让颜色真正生效——我前后被三层覆盖拦了三次。

第一层是变量覆盖。站点只剩一套主题 `anzhiyu`，`:root[data-theme="anzhiyu"]` 的选择器权重是 (0,2,0)，压过 `:root` 的 (0,1,0)。只改 `:root` 里的九个色槽，首轮上线的实际效果只有「去掉实心蓝块」，色板和衬线标题一个都没变。第二层是部件块：变量对齐之后，`.post-head h1` 还把文章标题按回无衬线，`.btn.primary` 还挂着旧蓝紫渐变和重阴影，`.md h2::before` 还留着紫渐变，8 条早期标签栏的 `--tw` 色相圆点规则也在，其中两条是橙色。第三层在封面数据链：`shapePost` 早就把 `cover` 换成了轮换预设图，光改 SSR 模板取无字插画会取到一条根本没被渲染的字段。

修法是按层拆开处理：九槽在 `:root` 与 `:root[data-theme="anzhiyu"]` 浅深各一份逐槽对齐，删掉旧主题块里的字体覆写；把残留的硬编码色值、渐变、常驻重阴影、`--tw` 死规则全部清零；在数据层补 `display_cover` 贯通 `shapePost`、SSR 和客户端 Pjax。断言也从「验源码里写没写某个色值」改成「验生效主题块与夜读基座的关系」，再加 10 条 `[P-151]` 守部件块。

最终 CSS gzip **25281 / 26000 字节**（余 719 B），`public/illustrations/` 82 张无字插画、`public/cards/` 82 张标题卡、`public/thumbs/` 12 张兜底，线上体检从 146 项涨到 167 项、0 失败。这篇记的是三层覆盖怎么一层层被找出来，以及为什么「设计一套风格」在这个站上头一件事是 CSS 与数据的归因问题。

## 一、先定判断：不是换配色，是换配色在页面里的角色

动手前先看现状。原来的页面是 anzhiyu 主题下的「白卡 + 实心蓝紫渐变块」：分类卡、图标簇、侧栏作者卡、订阅卡各自带一块饱和渐变，配上暗色动漫封面，整页像后台控制台。更刺眼的是封面把标题烧进了 WebP，卡片下方又排了一行 HTML 标题，一眼读到两遍。

所以第一件事不是选新色号，是决定颜色在页面里的分工：

| 参与者 | 改前 | 改后 |
|---|---|---|
| 蓝紫渐变 | 填充大面积卡片、图标簇、按钮 | 退场，只在极少数装饰性地方留痕 |
| 主色 `--accent` | 与多个饱和色块并列 | 唯一强调色，一主色三阶 |
| 纸面 `--card` / `--bg` | 承载内容但被色块抢戏 | 承担全部信息面积 |
| 标题 | 混用无衬线与衬线 | 统一 `var(--serif)` |
| 列表封面 | 烧录标题的标题卡 | 1200×630 无字插画 + HTML 标题 |
| `og:image` / RSS | 与列表共用 | 仍用烧录标题的卡片 |

浅色九槽定为 `--bg #f5f7fd`、`--bg-soft #eef1fb`、`--card #ffffff`、`--fg #1b2038`、`--fg-soft #46506d`、`--muted #626c86`、`--line #dfe4f2`、`--accent #4f5bd5`、`--accent-soft #eaedfd`；深色对应 `--bg #101220`、`--card #191c2f`、`--fg #eef0ff`、`--muted #9199bb`、`--line #2c3150`、`--accent #8b9cff`。灰阶全部带蓝调，不出现中性灰，也不出现橙。浅色主色 `#4f5bd5` 对白底对比度 **4.89:1**，过 WCAG AA。

这个判断本身不新鲜，真正花时间的是后面三件事：让这套色值在唯一生效的主题块里落地、把散落在部件块里的旧色清干净、让列表真的显示出无字插画。我在[首页四组散色收到一套色阶](/p/home-palette-one-scale)里已经写过一次收敛，那次只动了首页的几组渐变，没碰到主题块，所以这次一开始低估了覆盖链。

## 二、权重：改 `:root` 不生效，(0,2,0) 压过 (0,1,0)

第一轮我把新色板写进 `src/style.css` 顶部的 `:root`，顺手去掉实心蓝块，改完跑 `build:sri` 上线。肉眼能看到图标簇变成描边徽标、分类卡变成纸面加 1px 细线、作者卡变成纸面加 3px 顶线——组件形态都对了，但背景和主色还是旧的，文章标题也没变衬线。

原因在样式表末尾的第 2271 行：

```css
:root {                       /* 权重 (0,1,0) */
  --bg: #f5f7fd;
  --accent: #4f5bd5;
}

:root[data-theme="anzhiyu"] { /* 权重 (0,2,0)，实际生效 */
  --bg: 旧值;
  --accent: 旧值;
}
```

九套主题下架之后，`data-theme="anzhiyu"` 这个属性并没有跟着删，它是 `<html>` 上一直存在的服务端默认值，主题boot 只认 `__THEME_DEFAULT__.theme` 和显式 `?theme=`（见[主题不再读 localStorage](/p/theme-no-localstorage-theme)）。于是变量块有两份定义，权重更高的那份覆盖了我刚写的九槽。更隐蔽的是旧块里还覆写了 `--serif` 和 `--sans`，所以连标题字体也跟着回退。

修法是把 `:root` 和 `:root[data-mode="dark"]` 的九槽原样抄进 `:root[data-theme="anzhiyu"]` 与 `:root[data-theme="anzhiyu"][data-mode="dark"]`，逐槽相等；删掉旧主题块对 `--serif` / `--sans` 的覆写，只留 `--radius: 16px` 这个形状差异。两处深浅块我都核了一遍，九槽值是一一对应的，没有哪一槽靠继承碰巧对上。

这件事给断言提了个醒：原来 `[P-151]` 只验「源码里出现了某几个色值」，这种判据在第一轮是**绿的**——色值确实写进了 `:root`，只是没生效。改成验关系：解析线上最终 `style.css` 里生效主题块的九个槽，与 `:root` 夜读基座逐槽比较，必须全等；再验主题块不许覆写 `--serif` / `--sans`。这样「写对了地方」和「写对了值」两件事才都被守住。

## 三、第二层覆盖：变量对了，部件块还在用旧色

九槽对齐之后我又扫了一遍线上 CSS 全部 `:root[data-theme="anzhiyu"]` 规则，当时数出 67 块（现在是 69 块），逐块看它们到底覆盖了什么。变量层已经干净，但部件块里还藏着四类残留。

第一类是字体。`[data-theme="anzhiyu"] .post-head h1 { font-family: var(--sans); }` 把文章页 H1 按回无衬线，而基座里标题走 `var(--serif)`。这条规则权重比 `.post-head h1` 高，只看基座看不出来，浏览器里点开文章页才发现 H1 计算样式是 sans。

第二类是按钮。`.btn.primary` 还挂着旧渐变 `#425aef → #6f8dff` 加一层重阴影。换成纯主色 `var(--accent)`，顺带把阴影去掉。

第三类是橙和紫。随着旧标签栏下线，代码里留了 8 条 `--tw` 色相圆点死规则，包含橙色 `#c47a00` 和 `#f0b976`；全局 `var(--tw)` 消费是 0 处，规则永远不会命中，但一旦按色值扫描就会报「页面还有橙」。另一处是 `.md h2::before`，小标题前那根竖线还画着紫色渐变 `#b06bff`，改成纯 `var(--accent)` 竖条。

第四类是常驻重阴影。`.post-card`、`article`、`.comments`、`.toolbar .search input` 四个容器都常驻一层深阴影，在浅色纸面上像浮着一层灰雾。改成 `1px solid var(--line)`，`.post-card:hover` 抬升 2px 加主色细线，过渡统一 `--t: 120ms`。浏览器实测这四处计算样式 `box-shadow: none`、边框 `rgb(223, 228, 242)`，`.md h2::before` 为 `rgb(79, 91, 213)` 纯色无渐变，文章页 H1 计算字体是 `Iowan Old Style`。

收尾后又对线上 69 个主题选择器块做了一次全量复查，仍写死非 token 值的只剩三处：`header.site .inner` 与 `.hero` 的 `border: 0`（形状差异，去通栏边框）、`.btn.primary` 的 `color: #fff`（主色底白字，对比度过 AA），加上九槽刻意对齐的色值。其余覆盖全走 `var(--*)` 或 `color-mix`。通用层刻意保留的功能语义色——语法高亮 `--tok-n`、待办勾选的橙棕、警告点、评论头像色——不属于主题块，没动。

`[P-151]` 最终收成 10 条断言，除了九槽与字体关系，还锁住「主题部件块不残留旧蓝紫硬编码 / 橙紫圆点与紫渐变 / `--tw` 清零 / 四处无常驻重阴影 / `h2::before` 纯主色」。`[P-088]` 也从「`--tw` 只许在主题块内」收紧成「`--tw` 全站清零」。旧 CSS 喂进这套判据，当场命中 10 块橙紫硬编码、8 处 `--tw`、4 个重阴影块和 1 条非纯色的 `h2::before`。

## 四、第三层覆盖：封面字段与两张图的分工

样式改完，列表封面还是标题卡。这一层的坑不在 CSS，在数据形状。

原先 `src/api.js` 的 `shapePost` 会把 `cover` 字段换成轮换预设图，SSR 与客户端都拿 `cover` 去渲染。所以哪怕把模板里的路径改成 `/illustrations/`，拿到的依旧是那条被 `shapePost` 改写过的旧值；直接改 `cover` 又会污染 `og:image` 和 RSS enclosure 用的标题卡。

解法是分清「展示封面」和「社交封面」两个概念，在数据层补一个 `display_cover`：

```js
// src/cover.js
export const displayCoverOf = (post) => displayCover(coverOf(post));
```

`shapePost` 补 `display_cover: displayCoverOf(p)`，服务端列表/头图读 `display_cover`，文章页 `og:image` 仍读 `ogCoverOf`；客户端 Pjax 的 `card(p)` 也改成 `p.display_cover || displayCover(p.cover)`。三处对齐之后，82 张 1200×630 无字 WebP 放进 `public/illustrations/`，82 张烧录标题的卡片留在 `public/cards/` 只供 `og:image` 与 RSS，`public/thumbs/` 12 张继续兜底。

配套还有两处容易漏的：一是 `/illustrations/` 要进 `src/assets.js` 的缓存白名单和 `STAMP` 戳版本号，否则新图拿不到 `?v=` 的一年 immutable；二是 P-039 之前只验 `cover` 可达，真正渲染的却是 `display_cover`，后者 404 也能全绿——这条判据一并修成验实际展示图，并抽查首页 10 张插画全唯一、带 `?v=`、200、`image/webp`。

封面分工定下来之后，头图不再一眼读到两遍标题，蓝紫也就彻底从「大面积填充」退成了「强调」。这和[遮罩层那个隐形调色参与者](/p/hero-mask-one-neutral-color)是同一类问题：真正决定画面颜色的，往往不是你以为的那块卡片，而是中间那一层数据或遮罩。

## 五、断言要验关系，不要验自己写进去的字面量

这次改风格一共给线上体检加了 20 条断言（`[P-DISPLAY]` 展示图链路与 Pjax 模板、`[P-151]` 十条色板与主题部件块），`check:live` 从 146 项涨到 166 项，加上后来第 6 节 ETag 漂移探测到 167 项。回头看，最有用的不是数量，是三次「判据先写错、再改对」的过程。

第一次是九槽断言只验源码色值，结果改 `:root` 那一轮它绿着，线上却没变。改成比「生效主题块 == 夜读基座」的关系后才抓住权重覆盖。第二次是首页插画断言只验 `cover`，而页面实际渲染 `display_cover`，改成读实际 DOM 的图源和 `?v=` 才抓住字段断层。第三次是 Pjax 模板里的展示封面，模板字符串在首页 HTML 内嵌脚本里，最初几条断言把整段模板字符串当页面扫，误报了两条假红，把正则收窄到渲染函数才稳住。

三条放在一起，共同点是**判据的输入必须是浏览器实际吃到的那份东西**：最终 CSS 的生效块、DOM 里的 `src`、Pjax 渲染函数，而不是源码里我刚刚改过的那一行。这也是[判据只测了诚实的那一半](/p/gate-only-covered-the-honest-half)和[把断言装进 CI](/p/ci-assertions)反复讲过的同一条。

## 六、预算、SRI 与那个 5 分钟窗口

CSS 源 `src/style.css` 经构建产出 `public/style.css`，页面、SRI 与预算只认产物，gzip 上限 26000 字节。夜读落地后是 25033 B（余 967 B），加上数字页待上线样式与友链占位等后续修复，当前是 **25281 B（余 719 B）**。每次改完 CSS 必须跑 `npm run build:sri` 重建产物与哈希；本地 dev 还要清 `.wrangler/state/v3/cache` 再重启，否则旧 integrity 会把新样式整页拦掉，浏览器里表现为整站无样式——这个坑记在 P-131。

还有一次和风格无关的插曲，但正好发生在上线复验里：部署后立刻跑 `check:live`，`HEAD 与 GET 的 ETag 一致 /` 红了一条，旧 `W/"rzz-92391948"` 对新 `W/"rzz-317cf569"`。`pageCacheControl()` 给 HTML 设 `s-maxage=300`，`bustPaths()` 只清 Worker 内 `caches.default`，清不到 Cloudflare 边缘那层，所以部署完 5 分钟内两次请求可能撞不同副本。等窗口过去重跑，167/0。这类窗口假红现在由第 5 节 HEAD/GET 与第 6 节三次 GET 两层漂移探测分开，失败时还会打印「期望 / 实得」ETag（见[部署后体检红了，先别重发](/p/post-deploy-check-false-red)）。

整套风格能稳定留在生产上，靠的不是一次截图满意，是这三层覆盖、20 条线上断言、719 B 预算余量，以及版本化的 `/style.css?v=657a0ab286` + `integrity`。改任何一处颜色或阴影，先跑断言再谈审美。

## 怎么自己验一遍

```bash
#1) 核对生效主题块与基座九槽是否逐槽一致（应为 0 处差异）
cd exia-blog
node -e ''
const s = require("fs").readFileSync("public/style.css", "utf8");
const slots = ["--bg","--bg-soft","--card","--fg","--fg-soft","--muted","--line","--accent","--accent-soft"];
const grab = (block) => slots.map(k => [k, (block.match(new RegExp(k + ":\\s*([^;]+);")) || [])[1]]);
const base = grab(s.match(/^:root\s*\{[\s\S]*?\n\}/m)[0]);
const theme = grab(s.match(/:root\[data-theme="anzhiyu"\]\s*\{[\s\S]*?\n\}/)[0]);
console.log("九槽差异:", base.filter(([k,v], i) => v !== theme[i][1]).length);
console.log("anzhiyu 选择器块:", (s.match(/:root\[data-theme="anzhiyu"\]/g) || []).length);
console.log("--tw 定义/消费:", (s.match(/--tw:/g) || []).length, (s.match(/var\(--tw\)/g) || []).length);
''
#九槽差异: 0
#anzhiyu 选择器块: 69
#--tw 定义/消费: 0 0

#2) 跑线上断言（含 10 条 P-151 与展示图链路）
npm run check:live | grep -E "\[P-151\]|\[P-DISPLAY\]|\[P-010\]"
#期望 [P-010] PASS 167 通过，0 失败

#3) 预算与资源核对
gzip -c public/style.css | wc -c            # 25281，上限 26000
ls public/illustrations | wc -l             # 82
ls public/cards | wc -l                     # 82
```

改坏验证：把 `:root[data-theme="anzhiyu"]` 里任一槽改回旧色，`[P-151] 生效主题浅色块与夜读基座一致` 必红；把一处部件块阴影加回去，`[P-151] 主题块无常驻重阴影` 必红；把列表模板的 `display_cover` 换回 `cover`，`[P-DISPLAY]` 必红。三条都还原后回到 167/0。

**出处**：`src/style.css`（第 8 / 47 / 2271 行的三层定义）、`src/cover.js`、`src/api.js`、`src/index.js`、`public/cover.js`、`src/assets.js`、`scripts/check-live.mjs`（`[P-DISPLAY]` / `[P-151]`）、`scripts/test-ux-l3.mjs`（`[P-088]`）、`docs/NIGHT-ATELIER-CHANGES.md`。提交 `241f920`、`53f8d16`、`c1fa8d8`、`4ed71c6`、`4b95ecf`；风格设计稿 `exia-blog-style-proposal.html`。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>给这个站设计一套合适的风格，落在「夜读 · Night Atelier」上：一主色三阶，蓝从「填充」退回「强调」，纸面承载内容，列表与头图用无字插画，烧录标题的卡片只留给 <code>og:image</code> 和 RSS。整套改动最难的不是挑颜色，是让颜色真正生效——我前后被三层覆盖拦了三次。</p>
<p>第一层是变量覆盖。站点只剩一套主题 <code>anzhiyu</code>，<code>:root[data-theme=&quot;anzhiyu&quot;]</code> 的选择器权重是 (0,2,0)，压过 <code>:root</code> 的 (0,1,0)。只改 <code>:root</code> 里的九个色槽，首轮上线的实际效果只有「去掉实心蓝块」，色板和衬线标题一个都没变。第二层是部件块：变量对齐之后，<code>.post-head h1</code> 还把文章标题按回无衬线，<code>.btn.primary</code> 还挂着旧蓝紫渐变和重阴影，<code>.md h2::before</code> 还留着紫渐变，8 条早期标签栏的 <code>--tw</code> 色相圆点规则也在，其中两条是橙色。第三层在封面数据链：<code>shapePost</code> 早就把 <code>cover</code> 换成了轮换预设图，光改 SSR 模板取无字插画会取到一条根本没被渲染的字段。</p>
<p>修法是按层拆开处理：九槽在 <code>:root</code> 与 <code>:root[data-theme=&quot;anzhiyu&quot;]</code> 浅深各一份逐槽对齐，删掉旧主题块里的字体覆写；把残留的硬编码色值、渐变、常驻重阴影、<code>--tw</code> 死规则全部清零；在数据层补 <code>display_cover</code> 贯通 <code>shapePost</code>、SSR 和客户端 Pjax。断言也从「验源码里写没写某个色值」改成「验生效主题块与夜读基座的关系」，再加 10 条 <code>[P-151]</code> 守部件块。</p>
<p>最终 CSS gzip <strong>25281 / 26000 字节</strong>（余 719 B），<code>public/illustrations/</code> 82 张无字插画、<code>public/cards/</code> 82 张标题卡、<code>public/thumbs/</code> 12 张兜底，线上体检从 146 项涨到 167 项、0 失败。这篇记的是三层覆盖怎么一层层被找出来，以及为什么「设计一套风格」在这个站上头一件事是 CSS 与数据的归因问题。</p>
<h2 id="一-先定判断-不是换配色-是换配色在页面里的角色"><a class="h-anchor" href="#一-先定判断-不是换配色-是换配色在页面里的角色">#</a>一、先定判断：不是换配色，是换配色在页面里的角色</h2>
<p>动手前先看现状。原来的页面是 anzhiyu 主题下的「白卡 + 实心蓝紫渐变块」：分类卡、图标簇、侧栏作者卡、订阅卡各自带一块饱和渐变，配上暗色动漫封面，整页像后台控制台。更刺眼的是封面把标题烧进了 WebP，卡片下方又排了一行 HTML 标题，一眼读到两遍。</p>
<p>所以第一件事不是选新色号，是决定颜色在页面里的分工：</p>
<div class="table-wrap"><table><thead><tr><th>参与者</th><th>改前</th><th>改后</th></tr></thead><tbody><tr><td>蓝紫渐变</td><td>填充大面积卡片、图标簇、按钮</td><td>退场，只在极少数装饰性地方留痕</td></tr><tr><td>主色 <code>--accent</code></td><td>与多个饱和色块并列</td><td>唯一强调色，一主色三阶</td></tr><tr><td>纸面 <code>--card</code> / <code>--bg</code></td><td>承载内容但被色块抢戏</td><td>承担全部信息面积</td></tr><tr><td>标题</td><td>混用无衬线与衬线</td><td>统一 <code>var(--serif)</code></td></tr><tr><td>列表封面</td><td>烧录标题的标题卡</td><td>1200×630 无字插画 + HTML 标题</td></tr><tr><td><code>og:image</code> / RSS</td><td>与列表共用</td><td>仍用烧录标题的卡片</td></tr></tbody></table></div>
<p>浅色九槽定为 <code>--bg #f5f7fd</code>、<code>--bg-soft #eef1fb</code>、<code>--card #ffffff</code>、<code>--fg #1b2038</code>、<code>--fg-soft #46506d</code>、<code>--muted #626c86</code>、<code>--line #dfe4f2</code>、<code>--accent #4f5bd5</code>、<code>--accent-soft #eaedfd</code>；深色对应 <code>--bg #101220</code>、<code>--card #191c2f</code>、<code>--fg #eef0ff</code>、<code>--muted #9199bb</code>、<code>--line #2c3150</code>、<code>--accent #8b9cff</code>。灰阶全部带蓝调，不出现中性灰，也不出现橙。浅色主色 <code>#4f5bd5</code> 对白底对比度 <strong>4.89:1</strong>，过 WCAG AA。</p>
<p>这个判断本身不新鲜，真正花时间的是后面三件事：让这套色值在唯一生效的主题块里落地、把散落在部件块里的旧色清干净、让列表真的显示出无字插画。我在<a href="/p/home-palette-one-scale">首页四组散色收到一套色阶</a>里已经写过一次收敛，那次只动了首页的几组渐变，没碰到主题块，所以这次一开始低估了覆盖链。</p>
<h2 id="二-权重-改-root-不生效-0-2-0-压过-0-1-0"><a class="h-anchor" href="#二-权重-改-root-不生效-0-2-0-压过-0-1-0">#</a>二、权重：改 <code>:root</code> 不生效，(0,2,0) 压过 (0,1,0)</h2>
<p>第一轮我把新色板写进 <code>src/style.css</code> 顶部的 <code>:root</code>，顺手去掉实心蓝块，改完跑 <code>build:sri</code> 上线。肉眼能看到图标簇变成描边徽标、分类卡变成纸面加 1px 细线、作者卡变成纸面加 3px 顶线——组件形态都对了，但背景和主色还是旧的，文章标题也没变衬线。</p>
<p>原因在样式表末尾的第 2271 行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">:root {                       <span class="tok-c">/* 权重 (0,1,0) */</span>
  --bg: #f5f7fd;
  --accent: #<span class="tok-n">4f5bd5</span>;
}

:root[data-theme=<span class="tok-s">&quot;anzhiyu&quot;</span>] { <span class="tok-c">/* 权重 (0,2,0)，实际生效 */</span>
  --bg: 旧值;
  --accent: 旧值;
}</code></pre></div>
<p>九套主题下架之后，<code>data-theme=&quot;anzhiyu&quot;</code> 这个属性并没有跟着删，它是 <code>&lt;html&gt;</code> 上一直存在的服务端默认值，主题boot 只认 <code>__THEME_DEFAULT__.theme</code> 和显式 <code>?theme=</code>（见<a href="/p/theme-no-localstorage-theme">主题不再读 localStorage</a>）。于是变量块有两份定义，权重更高的那份覆盖了我刚写的九槽。更隐蔽的是旧块里还覆写了 <code>--serif</code> 和 <code>--sans</code>，所以连标题字体也跟着回退。</p>
<p>修法是把 <code>:root</code> 和 <code>:root[data-mode=&quot;dark&quot;]</code> 的九槽原样抄进 <code>:root[data-theme=&quot;anzhiyu&quot;]</code> 与 <code>:root[data-theme=&quot;anzhiyu&quot;][data-mode=&quot;dark&quot;]</code>，逐槽相等；删掉旧主题块对 <code>--serif</code> / <code>--sans</code> 的覆写，只留 <code>--radius: 16px</code> 这个形状差异。两处深浅块我都核了一遍，九槽值是一一对应的，没有哪一槽靠继承碰巧对上。</p>
<p>这件事给断言提了个醒：原来 <code>[P-151]</code> 只验「源码里出现了某几个色值」，这种判据在第一轮是<strong>绿的</strong>——色值确实写进了 <code>:root</code>，只是没生效。改成验关系：解析线上最终 <code>style.css</code> 里生效主题块的九个槽，与 <code>:root</code> 夜读基座逐槽比较，必须全等；再验主题块不许覆写 <code>--serif</code> / <code>--sans</code>。这样「写对了地方」和「写对了值」两件事才都被守住。</p>
<h2 id="三-第二层覆盖-变量对了-部件块还在用旧色"><a class="h-anchor" href="#三-第二层覆盖-变量对了-部件块还在用旧色">#</a>三、第二层覆盖：变量对了，部件块还在用旧色</h2>
<p>九槽对齐之后我又扫了一遍线上 CSS 全部 <code>:root[data-theme=&quot;anzhiyu&quot;]</code> 规则，当时数出 67 块（现在是 69 块），逐块看它们到底覆盖了什么。变量层已经干净，但部件块里还藏着四类残留。</p>
<p>第一类是字体。<code>[data-theme=&quot;anzhiyu&quot;] .post-head h1 { font-family: var(--sans); }</code> 把文章页 H1 按回无衬线，而基座里标题走 <code>var(--serif)</code>。这条规则权重比 <code>.post-head h1</code> 高，只看基座看不出来，浏览器里点开文章页才发现 H1 计算样式是 sans。</p>
<p>第二类是按钮。<code>.btn.primary</code> 还挂着旧渐变 <code>#425aef → #6f8dff</code> 加一层重阴影。换成纯主色 <code>var(--accent)</code>，顺带把阴影去掉。</p>
<p>第三类是橙和紫。随着旧标签栏下线，代码里留了 8 条 <code>--tw</code> 色相圆点死规则，包含橙色 <code>#c47a00</code> 和 <code>#f0b976</code>；全局 <code>var(--tw)</code> 消费是 0 处，规则永远不会命中，但一旦按色值扫描就会报「页面还有橙」。另一处是 <code>.md h2::before</code>，小标题前那根竖线还画着紫色渐变 <code>#b06bff</code>，改成纯 <code>var(--accent)</code> 竖条。</p>
<p>第四类是常驻重阴影。<code>.post-card</code>、<code>article</code>、<code>.comments</code>、<code>.toolbar .search input</code> 四个容器都常驻一层深阴影，在浅色纸面上像浮着一层灰雾。改成 <code>1px solid var(--line)</code>，<code>.post-card:hover</code> 抬升 2px 加主色细线，过渡统一 <code>--t: 120ms</code>。浏览器实测这四处计算样式 <code>box-shadow: none</code>、边框 <code>rgb(223, 228, 242)</code>，<code>.md h2::before</code> 为 <code>rgb(79, 91, 213)</code> 纯色无渐变，文章页 H1 计算字体是 <code>Iowan Old Style</code>。</p>
<p>收尾后又对线上 69 个主题选择器块做了一次全量复查，仍写死非 token 值的只剩三处：<code>header.site .inner</code> 与 <code>.hero</code> 的 <code>border: 0</code>（形状差异，去通栏边框）、<code>.btn.primary</code> 的 <code>color: #fff</code>（主色底白字，对比度过 AA），加上九槽刻意对齐的色值。其余覆盖全走 <code>var(--*)</code> 或 <code>color-mix</code>。通用层刻意保留的功能语义色——语法高亮 <code>--tok-n</code>、待办勾选的橙棕、警告点、评论头像色——不属于主题块，没动。</p>
<p><code>[P-151]</code> 最终收成 10 条断言，除了九槽与字体关系，还锁住「主题部件块不残留旧蓝紫硬编码 / 橙紫圆点与紫渐变 / <code>--tw</code> 清零 / 四处无常驻重阴影 / <code>h2::before</code> 纯主色」。<code>[P-088]</code> 也从「<code>--tw</code> 只许在主题块内」收紧成「<code>--tw</code> 全站清零」。旧 CSS 喂进这套判据，当场命中 10 块橙紫硬编码、8 处 <code>--tw</code>、4 个重阴影块和 1 条非纯色的 <code>h2::before</code>。</p>
<h2 id="四-第三层覆盖-封面字段与两张图的分工"><a class="h-anchor" href="#四-第三层覆盖-封面字段与两张图的分工">#</a>四、第三层覆盖：封面字段与两张图的分工</h2>
<p>样式改完，列表封面还是标题卡。这一层的坑不在 CSS，在数据形状。</p>
<p>原先 <code>src/api.js</code> 的 <code>shapePost</code> 会把 <code>cover</code> 字段换成轮换预设图，SSR 与客户端都拿 <code>cover</code> 去渲染。所以哪怕把模板里的路径改成 <code>/illustrations/</code>，拿到的依旧是那条被 <code>shapePost</code> 改写过的旧值；直接改 <code>cover</code> 又会污染 <code>og:image</code> 和 RSS enclosure 用的标题卡。</p>
<p>解法是分清「展示封面」和「社交封面」两个概念，在数据层补一个 <code>display_cover</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/cover.js</span>
<span class="tok-k">export</span> <span class="tok-k">const</span> displayCoverOf = (post) =&gt; <span class="tok-f">displayCover</span>(<span class="tok-f">coverOf</span>(post));</code></pre></div>
<p><code>shapePost</code> 补 <code>display_cover: displayCoverOf(p)</code>，服务端列表/头图读 <code>display_cover</code>，文章页 <code>og:image</code> 仍读 <code>ogCoverOf</code>；客户端 Pjax 的 <code>card(p)</code> 也改成 <code>p.display_cover || displayCover(p.cover)</code>。三处对齐之后，82 张 1200×630 无字 WebP 放进 <code>public/illustrations/</code>，82 张烧录标题的卡片留在 <code>public/cards/</code> 只供 <code>og:image</code> 与 RSS，<code>public/thumbs/</code> 12 张继续兜底。</p>
<p>配套还有两处容易漏的：一是 <code>/illustrations/</code> 要进 <code>src/assets.js</code> 的缓存白名单和 <code>STAMP</code> 戳版本号，否则新图拿不到 <code>?v=</code> 的一年 immutable；二是 P-039 之前只验 <code>cover</code> 可达，真正渲染的却是 <code>display_cover</code>，后者 404 也能全绿——这条判据一并修成验实际展示图，并抽查首页 10 张插画全唯一、带 <code>?v=</code>、200、<code>image/webp</code>。</p>
<p>封面分工定下来之后，头图不再一眼读到两遍标题，蓝紫也就彻底从「大面积填充」退成了「强调」。这和<a href="/p/hero-mask-one-neutral-color">遮罩层那个隐形调色参与者</a>是同一类问题：真正决定画面颜色的，往往不是你以为的那块卡片，而是中间那一层数据或遮罩。</p>
<h2 id="五-断言要验关系-不要验自己写进去的字面量"><a class="h-anchor" href="#五-断言要验关系-不要验自己写进去的字面量">#</a>五、断言要验关系，不要验自己写进去的字面量</h2>
<p>这次改风格一共给线上体检加了 20 条断言（<code>[P-DISPLAY]</code> 展示图链路与 Pjax 模板、<code>[P-151]</code> 十条色板与主题部件块），<code>check:live</code> 从 146 项涨到 166 项，加上后来第 6 节 ETag 漂移探测到 167 项。回头看，最有用的不是数量，是三次「判据先写错、再改对」的过程。</p>
<p>第一次是九槽断言只验源码色值，结果改 <code>:root</code> 那一轮它绿着，线上却没变。改成比「生效主题块 == 夜读基座」的关系后才抓住权重覆盖。第二次是首页插画断言只验 <code>cover</code>，而页面实际渲染 <code>display_cover</code>，改成读实际 DOM 的图源和 <code>?v=</code> 才抓住字段断层。第三次是 Pjax 模板里的展示封面，模板字符串在首页 HTML 内嵌脚本里，最初几条断言把整段模板字符串当页面扫，误报了两条假红，把正则收窄到渲染函数才稳住。</p>
<p>三条放在一起，共同点是<strong>判据的输入必须是浏览器实际吃到的那份东西</strong>：最终 CSS 的生效块、DOM 里的 <code>src</code>、Pjax 渲染函数，而不是源码里我刚刚改过的那一行。这也是<a href="/p/gate-only-covered-the-honest-half">判据只测了诚实的那一半</a>和<a href="/p/ci-assertions">把断言装进 CI</a>反复讲过的同一条。</p>
<h2 id="六-预算-sri-与那个-5-分钟窗口"><a class="h-anchor" href="#六-预算-sri-与那个-5-分钟窗口">#</a>六、预算、SRI 与那个 5 分钟窗口</h2>
<p>CSS 源 <code>src/style.css</code> 经构建产出 <code>public/style.css</code>，页面、SRI 与预算只认产物，gzip 上限 26000 字节。夜读落地后是 25033 B（余 967 B），加上数字页待上线样式与友链占位等后续修复，当前是 <strong>25281 B（余 719 B）</strong>。每次改完 CSS 必须跑 <code>npm run build:sri</code> 重建产物与哈希；本地 dev 还要清 <code>.wrangler/state/v3/cache</code> 再重启，否则旧 integrity 会把新样式整页拦掉，浏览器里表现为整站无样式——这个坑记在 P-131。</p>
<p>还有一次和风格无关的插曲，但正好发生在上线复验里：部署后立刻跑 <code>check:live</code>，<code>HEAD 与 GET 的 ETag 一致 /</code> 红了一条，旧 <code>W/&quot;rzz-92391948&quot;</code> 对新 <code>W/&quot;rzz-317cf569&quot;</code>。<code>pageCacheControl()</code> 给 HTML 设 <code>s-maxage=300</code>，<code>bustPaths()</code> 只清 Worker 内 <code>caches.default</code>，清不到 Cloudflare 边缘那层，所以部署完 5 分钟内两次请求可能撞不同副本。等窗口过去重跑，167/0。这类窗口假红现在由第 5 节 HEAD/GET 与第 6 节三次 GET 两层漂移探测分开，失败时还会打印「期望 / 实得」ETag（见<a href="/p/post-deploy-check-false-red">部署后体检红了，先别重发</a>）。</p>
<p>整套风格能稳定留在生产上，靠的不是一次截图满意，是这三层覆盖、20 条线上断言、719 B 预算余量，以及版本化的 <code>/style.css?v=657a0ab286</code> + <code>integrity</code>。改任何一处颜色或阴影，先跑断言再谈审美。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span><span class="code-ln">24 行</span></span><button class="copy-btn">复制</button></div><pre class="code-block has-ln"><span class="gutter">1
2
3
4
5
6
7
8
9
10
11
12
13
14
15
16
17
18
19
20
21
22
23
24</span><code class="language-bash"><span class="tok-c">#1) 核对生效主题块与基座九槽是否逐槽一致（应为 0 处差异）</span>
<span class="tok-k">cd</span> exia-blog
<span class="tok-k">node</span> -e &#39;
const s = <span class="tok-f">require</span>(<span class="tok-s">&quot;fs&quot;</span>).<span class="tok-f">readFileSync</span>(<span class="tok-s">&quot;public/style.css&quot;</span>, <span class="tok-s">&quot;utf8&quot;</span>);
const slots = [<span class="tok-s">&quot;--bg&quot;</span>,<span class="tok-s">&quot;--bg-soft&quot;</span>,<span class="tok-s">&quot;--card&quot;</span>,<span class="tok-s">&quot;--fg&quot;</span>,<span class="tok-s">&quot;--fg-soft&quot;</span>,<span class="tok-s">&quot;--muted&quot;</span>,<span class="tok-s">&quot;--line&quot;</span>,<span class="tok-s">&quot;--accent&quot;</span>,<span class="tok-s">&quot;--accent-soft&quot;</span>];
const grab = (block) =&gt; slots.<span class="tok-f">map</span>(k =&gt; [k, (block.<span class="tok-f">match</span>(new <span class="tok-f">RegExp</span>(k + <span class="tok-s">&quot;:\\s*([^;]+);&quot;</span>)) || [])[<span class="tok-n">1</span>]]);
const base = <span class="tok-f">grab</span>(s.<span class="tok-f">match</span>(/^:root\s*\{[\s\S]*?\n\}/m)[<span class="tok-n">0</span>]);
const theme = <span class="tok-f">grab</span>(s.<span class="tok-f">match</span>(/:root\[data-theme=<span class="tok-s">&quot;anzhiyu&quot;</span>\]\s*\{[\s\S]*?\n\}/)[<span class="tok-n">0</span>]);
console.<span class="tok-f">log</span>(<span class="tok-s">&quot;九槽差异:&quot;</span>, base.<span class="tok-f">filter</span>(([k,v], i) =&gt; v !== theme[i][<span class="tok-n">1</span>]).length);
console.<span class="tok-f">log</span>(<span class="tok-s">&quot;anzhiyu 选择器块:&quot;</span>, (s.<span class="tok-f">match</span>(/:root\[data-theme=<span class="tok-s">&quot;anzhiyu&quot;</span>\]/g) || []).length);
console.<span class="tok-f">log</span>(<span class="tok-s">&quot;--tw 定义/消费:&quot;</span>, (s.<span class="tok-f">match</span>(/--tw:/g) || []).length, (s.<span class="tok-f">match</span>(/var\(--tw\)/g) || []).length);
&#39;
<span class="tok-c">#九槽差异: 0</span>
<span class="tok-c">#anzhiyu 选择器块: 69</span>
<span class="tok-c">#--tw 定义/消费: 0 0</span>

<span class="tok-c">#2) 跑线上断言（含 10 条 P-151 与展示图链路）</span>
<span class="tok-k">npm</span> run check:live | <span class="tok-k">grep</span> -E <span class="tok-s">&quot;\[P-151\]|\[P-DISPLAY\]|\[P-010\]&quot;</span>
<span class="tok-c">#期望 [P-010] PASS 167 通过，0 失败</span>

<span class="tok-c">#3) 预算与资源核对</span>
gzip -c public/style.css | wc -c            <span class="tok-c"># 25281，上限 26000</span>
<span class="tok-k">ls</span> public/illustrations | wc -l             <span class="tok-c"># 82</span>
<span class="tok-k">ls</span> public/cards | wc -l                     <span class="tok-c"># 82</span></code></pre></div>
<p>改坏验证：把 <code>:root[data-theme=&quot;anzhiyu&quot;]</code> 里任一槽改回旧色，<code>[P-151] 生效主题浅色块与夜读基座一致</code> 必红；把一处部件块阴影加回去，<code>[P-151] 主题块无常驻重阴影</code> 必红；把列表模板的 <code>display_cover</code> 换回 <code>cover</code>，<code>[P-DISPLAY]</code> 必红。三条都还原后回到 167/0。</p>
<p><strong>出处</strong>：<code>src/style.css</code>（第 8 / 47 / 2271 行的三层定义）、<code>src/cover.js</code>、<code>src/api.js</code>、<code>src/index.js</code>、<code>public/cover.js</code>、<code>src/assets.js</code>、<code>scripts/check-live.mjs</code>（<code>[P-DISPLAY]</code> / <code>[P-151]</code>）、<code>scripts/test-ux-l3.mjs</code>（<code>[P-088]</code>）、<code>docs/NIGHT-ATELIER-CHANGES.md</code>。提交 <code>241f920</code>、<code>53f8d16</code>、<code>c1fa8d8</code>、<code>4ed71c6</code>、<code>4b95ecf</code>；风格设计稿 <code>exia-blog-style-proposal.html</code>。</p>', '', 'log', '给站点重做「夜读 Night Atelier」配色时，前后被三层覆盖拦住。第一层：:root[data-theme="anzhiyu"] 权重 (0,2,0) 压过 :root 的 (0,1,0)，只改九槽导致首轮上线只有「去实心蓝块」生效、色板与衬线标题没变；把九槽在浅深主题块逐槽对齐、删掉 --serif/--sans 覆写才落地。第二层：变量对了，部件块仍残留 .post-head h1 无衬线、.btn.primary 旧渐变+重阴影、.md h2::before 紫渐变、8 条 --tw 橙紫圆点死规则与四处常驻重阴影，逐一清零并把 [P-151] 收成 10 条断言。第三层：shapePost 把 cover 换成轮换预设图，列表无字插画必须补 display_cover 贯通 shapePost/SSR/Pjax；/cards/ 82 张烧录标题卡只留 og:image 与 RSS。最终 82 张无字插画、CSS gzip 25281/26000 B、check:live 167/0。',
        '', 0, 0, 0, 1, '2027-10-06 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '改 :root 不生效、标题仍旧无衬线：给这个站设计一套配色的三层覆盖链', content = '## 结论

给这个站设计一套合适的风格，落在「夜读 · Night Atelier」上：一主色三阶，蓝从「填充」退回「强调」，纸面承载内容，列表与头图用无字插画，烧录标题的卡片只留给 `og:image` 和 RSS。整套改动最难的不是挑颜色，是让颜色真正生效——我前后被三层覆盖拦了三次。

第一层是变量覆盖。站点只剩一套主题 `anzhiyu`，`:root[data-theme="anzhiyu"]` 的选择器权重是 (0,2,0)，压过 `:root` 的 (0,1,0)。只改 `:root` 里的九个色槽，首轮上线的实际效果只有「去掉实心蓝块」，色板和衬线标题一个都没变。第二层是部件块：变量对齐之后，`.post-head h1` 还把文章标题按回无衬线，`.btn.primary` 还挂着旧蓝紫渐变和重阴影，`.md h2::before` 还留着紫渐变，8 条早期标签栏的 `--tw` 色相圆点规则也在，其中两条是橙色。第三层在封面数据链：`shapePost` 早就把 `cover` 换成了轮换预设图，光改 SSR 模板取无字插画会取到一条根本没被渲染的字段。

修法是按层拆开处理：九槽在 `:root` 与 `:root[data-theme="anzhiyu"]` 浅深各一份逐槽对齐，删掉旧主题块里的字体覆写；把残留的硬编码色值、渐变、常驻重阴影、`--tw` 死规则全部清零；在数据层补 `display_cover` 贯通 `shapePost`、SSR 和客户端 Pjax。断言也从「验源码里写没写某个色值」改成「验生效主题块与夜读基座的关系」，再加 10 条 `[P-151]` 守部件块。

最终 CSS gzip **25281 / 26000 字节**（余 719 B），`public/illustrations/` 82 张无字插画、`public/cards/` 82 张标题卡、`public/thumbs/` 12 张兜底，线上体检从 146 项涨到 167 项、0 失败。这篇记的是三层覆盖怎么一层层被找出来，以及为什么「设计一套风格」在这个站上头一件事是 CSS 与数据的归因问题。

## 一、先定判断：不是换配色，是换配色在页面里的角色

动手前先看现状。原来的页面是 anzhiyu 主题下的「白卡 + 实心蓝紫渐变块」：分类卡、图标簇、侧栏作者卡、订阅卡各自带一块饱和渐变，配上暗色动漫封面，整页像后台控制台。更刺眼的是封面把标题烧进了 WebP，卡片下方又排了一行 HTML 标题，一眼读到两遍。

所以第一件事不是选新色号，是决定颜色在页面里的分工：

| 参与者 | 改前 | 改后 |
|---|---|---|
| 蓝紫渐变 | 填充大面积卡片、图标簇、按钮 | 退场，只在极少数装饰性地方留痕 |
| 主色 `--accent` | 与多个饱和色块并列 | 唯一强调色，一主色三阶 |
| 纸面 `--card` / `--bg` | 承载内容但被色块抢戏 | 承担全部信息面积 |
| 标题 | 混用无衬线与衬线 | 统一 `var(--serif)` |
| 列表封面 | 烧录标题的标题卡 | 1200×630 无字插画 + HTML 标题 |
| `og:image` / RSS | 与列表共用 | 仍用烧录标题的卡片 |

浅色九槽定为 `--bg #f5f7fd`、`--bg-soft #eef1fb`、`--card #ffffff`、`--fg #1b2038`、`--fg-soft #46506d`、`--muted #626c86`、`--line #dfe4f2`、`--accent #4f5bd5`、`--accent-soft #eaedfd`；深色对应 `--bg #101220`、`--card #191c2f`、`--fg #eef0ff`、`--muted #9199bb`、`--line #2c3150`、`--accent #8b9cff`。灰阶全部带蓝调，不出现中性灰，也不出现橙。浅色主色 `#4f5bd5` 对白底对比度 **4.89:1**，过 WCAG AA。

这个判断本身不新鲜，真正花时间的是后面三件事：让这套色值在唯一生效的主题块里落地、把散落在部件块里的旧色清干净、让列表真的显示出无字插画。我在[首页四组散色收到一套色阶](/p/home-palette-one-scale)里已经写过一次收敛，那次只动了首页的几组渐变，没碰到主题块，所以这次一开始低估了覆盖链。

## 二、权重：改 `:root` 不生效，(0,2,0) 压过 (0,1,0)

第一轮我把新色板写进 `src/style.css` 顶部的 `:root`，顺手去掉实心蓝块，改完跑 `build:sri` 上线。肉眼能看到图标簇变成描边徽标、分类卡变成纸面加 1px 细线、作者卡变成纸面加 3px 顶线——组件形态都对了，但背景和主色还是旧的，文章标题也没变衬线。

原因在样式表末尾的第 2271 行：

```css
:root {                       /* 权重 (0,1,0) */
  --bg: #f5f7fd;
  --accent: #4f5bd5;
}

:root[data-theme="anzhiyu"] { /* 权重 (0,2,0)，实际生效 */
  --bg: 旧值;
  --accent: 旧值;
}
```

九套主题下架之后，`data-theme="anzhiyu"` 这个属性并没有跟着删，它是 `<html>` 上一直存在的服务端默认值，主题boot 只认 `__THEME_DEFAULT__.theme` 和显式 `?theme=`（见[主题不再读 localStorage](/p/theme-no-localstorage-theme)）。于是变量块有两份定义，权重更高的那份覆盖了我刚写的九槽。更隐蔽的是旧块里还覆写了 `--serif` 和 `--sans`，所以连标题字体也跟着回退。

修法是把 `:root` 和 `:root[data-mode="dark"]` 的九槽原样抄进 `:root[data-theme="anzhiyu"]` 与 `:root[data-theme="anzhiyu"][data-mode="dark"]`，逐槽相等；删掉旧主题块对 `--serif` / `--sans` 的覆写，只留 `--radius: 16px` 这个形状差异。两处深浅块我都核了一遍，九槽值是一一对应的，没有哪一槽靠继承碰巧对上。

这件事给断言提了个醒：原来 `[P-151]` 只验「源码里出现了某几个色值」，这种判据在第一轮是**绿的**——色值确实写进了 `:root`，只是没生效。改成验关系：解析线上最终 `style.css` 里生效主题块的九个槽，与 `:root` 夜读基座逐槽比较，必须全等；再验主题块不许覆写 `--serif` / `--sans`。这样「写对了地方」和「写对了值」两件事才都被守住。

## 三、第二层覆盖：变量对了，部件块还在用旧色

九槽对齐之后我又扫了一遍线上 CSS 全部 `:root[data-theme="anzhiyu"]` 规则，当时数出 67 块（现在是 69 块），逐块看它们到底覆盖了什么。变量层已经干净，但部件块里还藏着四类残留。

第一类是字体。`[data-theme="anzhiyu"] .post-head h1 { font-family: var(--sans); }` 把文章页 H1 按回无衬线，而基座里标题走 `var(--serif)`。这条规则权重比 `.post-head h1` 高，只看基座看不出来，浏览器里点开文章页才发现 H1 计算样式是 sans。

第二类是按钮。`.btn.primary` 还挂着旧渐变 `#425aef → #6f8dff` 加一层重阴影。换成纯主色 `var(--accent)`，顺带把阴影去掉。

第三类是橙和紫。随着旧标签栏下线，代码里留了 8 条 `--tw` 色相圆点死规则，包含橙色 `#c47a00` 和 `#f0b976`；全局 `var(--tw)` 消费是 0 处，规则永远不会命中，但一旦按色值扫描就会报「页面还有橙」。另一处是 `.md h2::before`，小标题前那根竖线还画着紫色渐变 `#b06bff`，改成纯 `var(--accent)` 竖条。

第四类是常驻重阴影。`.post-card`、`article`、`.comments`、`.toolbar .search input` 四个容器都常驻一层深阴影，在浅色纸面上像浮着一层灰雾。改成 `1px solid var(--line)`，`.post-card:hover` 抬升 2px 加主色细线，过渡统一 `--t: 120ms`。浏览器实测这四处计算样式 `box-shadow: none`、边框 `rgb(223, 228, 242)`，`.md h2::before` 为 `rgb(79, 91, 213)` 纯色无渐变，文章页 H1 计算字体是 `Iowan Old Style`。

收尾后又对线上 69 个主题选择器块做了一次全量复查，仍写死非 token 值的只剩三处：`header.site .inner` 与 `.hero` 的 `border: 0`（形状差异，去通栏边框）、`.btn.primary` 的 `color: #fff`（主色底白字，对比度过 AA），加上九槽刻意对齐的色值。其余覆盖全走 `var(--*)` 或 `color-mix`。通用层刻意保留的功能语义色——语法高亮 `--tok-n`、待办勾选的橙棕、警告点、评论头像色——不属于主题块，没动。

`[P-151]` 最终收成 10 条断言，除了九槽与字体关系，还锁住「主题部件块不残留旧蓝紫硬编码 / 橙紫圆点与紫渐变 / `--tw` 清零 / 四处无常驻重阴影 / `h2::before` 纯主色」。`[P-088]` 也从「`--tw` 只许在主题块内」收紧成「`--tw` 全站清零」。旧 CSS 喂进这套判据，当场命中 10 块橙紫硬编码、8 处 `--tw`、4 个重阴影块和 1 条非纯色的 `h2::before`。

## 四、第三层覆盖：封面字段与两张图的分工

样式改完，列表封面还是标题卡。这一层的坑不在 CSS，在数据形状。

原先 `src/api.js` 的 `shapePost` 会把 `cover` 字段换成轮换预设图，SSR 与客户端都拿 `cover` 去渲染。所以哪怕把模板里的路径改成 `/illustrations/`，拿到的依旧是那条被 `shapePost` 改写过的旧值；直接改 `cover` 又会污染 `og:image` 和 RSS enclosure 用的标题卡。

解法是分清「展示封面」和「社交封面」两个概念，在数据层补一个 `display_cover`：

```js
// src/cover.js
export const displayCoverOf = (post) => displayCover(coverOf(post));
```

`shapePost` 补 `display_cover: displayCoverOf(p)`，服务端列表/头图读 `display_cover`，文章页 `og:image` 仍读 `ogCoverOf`；客户端 Pjax 的 `card(p)` 也改成 `p.display_cover || displayCover(p.cover)`。三处对齐之后，82 张 1200×630 无字 WebP 放进 `public/illustrations/`，82 张烧录标题的卡片留在 `public/cards/` 只供 `og:image` 与 RSS，`public/thumbs/` 12 张继续兜底。

配套还有两处容易漏的：一是 `/illustrations/` 要进 `src/assets.js` 的缓存白名单和 `STAMP` 戳版本号，否则新图拿不到 `?v=` 的一年 immutable；二是 P-039 之前只验 `cover` 可达，真正渲染的却是 `display_cover`，后者 404 也能全绿——这条判据一并修成验实际展示图，并抽查首页 10 张插画全唯一、带 `?v=`、200、`image/webp`。

封面分工定下来之后，头图不再一眼读到两遍标题，蓝紫也就彻底从「大面积填充」退成了「强调」。这和[遮罩层那个隐形调色参与者](/p/hero-mask-one-neutral-color)是同一类问题：真正决定画面颜色的，往往不是你以为的那块卡片，而是中间那一层数据或遮罩。

## 五、断言要验关系，不要验自己写进去的字面量

这次改风格一共给线上体检加了 20 条断言（`[P-DISPLAY]` 展示图链路与 Pjax 模板、`[P-151]` 十条色板与主题部件块），`check:live` 从 146 项涨到 166 项，加上后来第 6 节 ETag 漂移探测到 167 项。回头看，最有用的不是数量，是三次「判据先写错、再改对」的过程。

第一次是九槽断言只验源码色值，结果改 `:root` 那一轮它绿着，线上却没变。改成比「生效主题块 == 夜读基座」的关系后才抓住权重覆盖。第二次是首页插画断言只验 `cover`，而页面实际渲染 `display_cover`，改成读实际 DOM 的图源和 `?v=` 才抓住字段断层。第三次是 Pjax 模板里的展示封面，模板字符串在首页 HTML 内嵌脚本里，最初几条断言把整段模板字符串当页面扫，误报了两条假红，把正则收窄到渲染函数才稳住。

三条放在一起，共同点是**判据的输入必须是浏览器实际吃到的那份东西**：最终 CSS 的生效块、DOM 里的 `src`、Pjax 渲染函数，而不是源码里我刚刚改过的那一行。这也是[判据只测了诚实的那一半](/p/gate-only-covered-the-honest-half)和[把断言装进 CI](/p/ci-assertions)反复讲过的同一条。

## 六、预算、SRI 与那个 5 分钟窗口

CSS 源 `src/style.css` 经构建产出 `public/style.css`，页面、SRI 与预算只认产物，gzip 上限 26000 字节。夜读落地后是 25033 B（余 967 B），加上数字页待上线样式与友链占位等后续修复，当前是 **25281 B（余 719 B）**。每次改完 CSS 必须跑 `npm run build:sri` 重建产物与哈希；本地 dev 还要清 `.wrangler/state/v3/cache` 再重启，否则旧 integrity 会把新样式整页拦掉，浏览器里表现为整站无样式——这个坑记在 P-131。

还有一次和风格无关的插曲，但正好发生在上线复验里：部署后立刻跑 `check:live`，`HEAD 与 GET 的 ETag 一致 /` 红了一条，旧 `W/"rzz-92391948"` 对新 `W/"rzz-317cf569"`。`pageCacheControl()` 给 HTML 设 `s-maxage=300`，`bustPaths()` 只清 Worker 内 `caches.default`，清不到 Cloudflare 边缘那层，所以部署完 5 分钟内两次请求可能撞不同副本。等窗口过去重跑，167/0。这类窗口假红现在由第 5 节 HEAD/GET 与第 6 节三次 GET 两层漂移探测分开，失败时还会打印「期望 / 实得」ETag（见[部署后体检红了，先别重发](/p/post-deploy-check-false-red)）。

整套风格能稳定留在生产上，靠的不是一次截图满意，是这三层覆盖、20 条线上断言、719 B 预算余量，以及版本化的 `/style.css?v=657a0ab286` + `integrity`。改任何一处颜色或阴影，先跑断言再谈审美。

## 怎么自己验一遍

```bash
#1) 核对生效主题块与基座九槽是否逐槽一致（应为 0 处差异）
cd exia-blog
node -e ''
const s = require("fs").readFileSync("public/style.css", "utf8");
const slots = ["--bg","--bg-soft","--card","--fg","--fg-soft","--muted","--line","--accent","--accent-soft"];
const grab = (block) => slots.map(k => [k, (block.match(new RegExp(k + ":\\s*([^;]+);")) || [])[1]]);
const base = grab(s.match(/^:root\s*\{[\s\S]*?\n\}/m)[0]);
const theme = grab(s.match(/:root\[data-theme="anzhiyu"\]\s*\{[\s\S]*?\n\}/)[0]);
console.log("九槽差异:", base.filter(([k,v], i) => v !== theme[i][1]).length);
console.log("anzhiyu 选择器块:", (s.match(/:root\[data-theme="anzhiyu"\]/g) || []).length);
console.log("--tw 定义/消费:", (s.match(/--tw:/g) || []).length, (s.match(/var\(--tw\)/g) || []).length);
''
#九槽差异: 0
#anzhiyu 选择器块: 69
#--tw 定义/消费: 0 0

#2) 跑线上断言（含 10 条 P-151 与展示图链路）
npm run check:live | grep -E "\[P-151\]|\[P-DISPLAY\]|\[P-010\]"
#期望 [P-010] PASS 167 通过，0 失败

#3) 预算与资源核对
gzip -c public/style.css | wc -c            # 25281，上限 26000
ls public/illustrations | wc -l             # 82
ls public/cards | wc -l                     # 82
```

改坏验证：把 `:root[data-theme="anzhiyu"]` 里任一槽改回旧色，`[P-151] 生效主题浅色块与夜读基座一致` 必红；把一处部件块阴影加回去，`[P-151] 主题块无常驻重阴影` 必红；把列表模板的 `display_cover` 换回 `cover`，`[P-DISPLAY]` 必红。三条都还原后回到 167/0。

**出处**：`src/style.css`（第 8 / 47 / 2271 行的三层定义）、`src/cover.js`、`src/api.js`、`src/index.js`、`public/cover.js`、`src/assets.js`、`scripts/check-live.mjs`（`[P-DISPLAY]` / `[P-151]`）、`scripts/test-ux-l3.mjs`（`[P-088]`）、`docs/NIGHT-ATELIER-CHANGES.md`。提交 `241f920`、`53f8d16`、`c1fa8d8`、`4ed71c6`、`4b95ecf`；风格设计稿 `exia-blog-style-proposal.html`。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>给这个站设计一套合适的风格，落在「夜读 · Night Atelier」上：一主色三阶，蓝从「填充」退回「强调」，纸面承载内容，列表与头图用无字插画，烧录标题的卡片只留给 <code>og:image</code> 和 RSS。整套改动最难的不是挑颜色，是让颜色真正生效——我前后被三层覆盖拦了三次。</p>
<p>第一层是变量覆盖。站点只剩一套主题 <code>anzhiyu</code>，<code>:root[data-theme=&quot;anzhiyu&quot;]</code> 的选择器权重是 (0,2,0)，压过 <code>:root</code> 的 (0,1,0)。只改 <code>:root</code> 里的九个色槽，首轮上线的实际效果只有「去掉实心蓝块」，色板和衬线标题一个都没变。第二层是部件块：变量对齐之后，<code>.post-head h1</code> 还把文章标题按回无衬线，<code>.btn.primary</code> 还挂着旧蓝紫渐变和重阴影，<code>.md h2::before</code> 还留着紫渐变，8 条早期标签栏的 <code>--tw</code> 色相圆点规则也在，其中两条是橙色。第三层在封面数据链：<code>shapePost</code> 早就把 <code>cover</code> 换成了轮换预设图，光改 SSR 模板取无字插画会取到一条根本没被渲染的字段。</p>
<p>修法是按层拆开处理：九槽在 <code>:root</code> 与 <code>:root[data-theme=&quot;anzhiyu&quot;]</code> 浅深各一份逐槽对齐，删掉旧主题块里的字体覆写；把残留的硬编码色值、渐变、常驻重阴影、<code>--tw</code> 死规则全部清零；在数据层补 <code>display_cover</code> 贯通 <code>shapePost</code>、SSR 和客户端 Pjax。断言也从「验源码里写没写某个色值」改成「验生效主题块与夜读基座的关系」，再加 10 条 <code>[P-151]</code> 守部件块。</p>
<p>最终 CSS gzip <strong>25281 / 26000 字节</strong>（余 719 B），<code>public/illustrations/</code> 82 张无字插画、<code>public/cards/</code> 82 张标题卡、<code>public/thumbs/</code> 12 张兜底，线上体检从 146 项涨到 167 项、0 失败。这篇记的是三层覆盖怎么一层层被找出来，以及为什么「设计一套风格」在这个站上头一件事是 CSS 与数据的归因问题。</p>
<h2 id="一-先定判断-不是换配色-是换配色在页面里的角色"><a class="h-anchor" href="#一-先定判断-不是换配色-是换配色在页面里的角色">#</a>一、先定判断：不是换配色，是换配色在页面里的角色</h2>
<p>动手前先看现状。原来的页面是 anzhiyu 主题下的「白卡 + 实心蓝紫渐变块」：分类卡、图标簇、侧栏作者卡、订阅卡各自带一块饱和渐变，配上暗色动漫封面，整页像后台控制台。更刺眼的是封面把标题烧进了 WebP，卡片下方又排了一行 HTML 标题，一眼读到两遍。</p>
<p>所以第一件事不是选新色号，是决定颜色在页面里的分工：</p>
<div class="table-wrap"><table><thead><tr><th>参与者</th><th>改前</th><th>改后</th></tr></thead><tbody><tr><td>蓝紫渐变</td><td>填充大面积卡片、图标簇、按钮</td><td>退场，只在极少数装饰性地方留痕</td></tr><tr><td>主色 <code>--accent</code></td><td>与多个饱和色块并列</td><td>唯一强调色，一主色三阶</td></tr><tr><td>纸面 <code>--card</code> / <code>--bg</code></td><td>承载内容但被色块抢戏</td><td>承担全部信息面积</td></tr><tr><td>标题</td><td>混用无衬线与衬线</td><td>统一 <code>var(--serif)</code></td></tr><tr><td>列表封面</td><td>烧录标题的标题卡</td><td>1200×630 无字插画 + HTML 标题</td></tr><tr><td><code>og:image</code> / RSS</td><td>与列表共用</td><td>仍用烧录标题的卡片</td></tr></tbody></table></div>
<p>浅色九槽定为 <code>--bg #f5f7fd</code>、<code>--bg-soft #eef1fb</code>、<code>--card #ffffff</code>、<code>--fg #1b2038</code>、<code>--fg-soft #46506d</code>、<code>--muted #626c86</code>、<code>--line #dfe4f2</code>、<code>--accent #4f5bd5</code>、<code>--accent-soft #eaedfd</code>；深色对应 <code>--bg #101220</code>、<code>--card #191c2f</code>、<code>--fg #eef0ff</code>、<code>--muted #9199bb</code>、<code>--line #2c3150</code>、<code>--accent #8b9cff</code>。灰阶全部带蓝调，不出现中性灰，也不出现橙。浅色主色 <code>#4f5bd5</code> 对白底对比度 <strong>4.89:1</strong>，过 WCAG AA。</p>
<p>这个判断本身不新鲜，真正花时间的是后面三件事：让这套色值在唯一生效的主题块里落地、把散落在部件块里的旧色清干净、让列表真的显示出无字插画。我在<a href="/p/home-palette-one-scale">首页四组散色收到一套色阶</a>里已经写过一次收敛，那次只动了首页的几组渐变，没碰到主题块，所以这次一开始低估了覆盖链。</p>
<h2 id="二-权重-改-root-不生效-0-2-0-压过-0-1-0"><a class="h-anchor" href="#二-权重-改-root-不生效-0-2-0-压过-0-1-0">#</a>二、权重：改 <code>:root</code> 不生效，(0,2,0) 压过 (0,1,0)</h2>
<p>第一轮我把新色板写进 <code>src/style.css</code> 顶部的 <code>:root</code>，顺手去掉实心蓝块，改完跑 <code>build:sri</code> 上线。肉眼能看到图标簇变成描边徽标、分类卡变成纸面加 1px 细线、作者卡变成纸面加 3px 顶线——组件形态都对了，但背景和主色还是旧的，文章标题也没变衬线。</p>
<p>原因在样式表末尾的第 2271 行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">:root {                       <span class="tok-c">/* 权重 (0,1,0) */</span>
  --bg: #f5f7fd;
  --accent: #<span class="tok-n">4f5bd5</span>;
}

:root[data-theme=<span class="tok-s">&quot;anzhiyu&quot;</span>] { <span class="tok-c">/* 权重 (0,2,0)，实际生效 */</span>
  --bg: 旧值;
  --accent: 旧值;
}</code></pre></div>
<p>九套主题下架之后，<code>data-theme=&quot;anzhiyu&quot;</code> 这个属性并没有跟着删，它是 <code>&lt;html&gt;</code> 上一直存在的服务端默认值，主题boot 只认 <code>__THEME_DEFAULT__.theme</code> 和显式 <code>?theme=</code>（见<a href="/p/theme-no-localstorage-theme">主题不再读 localStorage</a>）。于是变量块有两份定义，权重更高的那份覆盖了我刚写的九槽。更隐蔽的是旧块里还覆写了 <code>--serif</code> 和 <code>--sans</code>，所以连标题字体也跟着回退。</p>
<p>修法是把 <code>:root</code> 和 <code>:root[data-mode=&quot;dark&quot;]</code> 的九槽原样抄进 <code>:root[data-theme=&quot;anzhiyu&quot;]</code> 与 <code>:root[data-theme=&quot;anzhiyu&quot;][data-mode=&quot;dark&quot;]</code>，逐槽相等；删掉旧主题块对 <code>--serif</code> / <code>--sans</code> 的覆写，只留 <code>--radius: 16px</code> 这个形状差异。两处深浅块我都核了一遍，九槽值是一一对应的，没有哪一槽靠继承碰巧对上。</p>
<p>这件事给断言提了个醒：原来 <code>[P-151]</code> 只验「源码里出现了某几个色值」，这种判据在第一轮是<strong>绿的</strong>——色值确实写进了 <code>:root</code>，只是没生效。改成验关系：解析线上最终 <code>style.css</code> 里生效主题块的九个槽，与 <code>:root</code> 夜读基座逐槽比较，必须全等；再验主题块不许覆写 <code>--serif</code> / <code>--sans</code>。这样「写对了地方」和「写对了值」两件事才都被守住。</p>
<h2 id="三-第二层覆盖-变量对了-部件块还在用旧色"><a class="h-anchor" href="#三-第二层覆盖-变量对了-部件块还在用旧色">#</a>三、第二层覆盖：变量对了，部件块还在用旧色</h2>
<p>九槽对齐之后我又扫了一遍线上 CSS 全部 <code>:root[data-theme=&quot;anzhiyu&quot;]</code> 规则，当时数出 67 块（现在是 69 块），逐块看它们到底覆盖了什么。变量层已经干净，但部件块里还藏着四类残留。</p>
<p>第一类是字体。<code>[data-theme=&quot;anzhiyu&quot;] .post-head h1 { font-family: var(--sans); }</code> 把文章页 H1 按回无衬线，而基座里标题走 <code>var(--serif)</code>。这条规则权重比 <code>.post-head h1</code> 高，只看基座看不出来，浏览器里点开文章页才发现 H1 计算样式是 sans。</p>
<p>第二类是按钮。<code>.btn.primary</code> 还挂着旧渐变 <code>#425aef → #6f8dff</code> 加一层重阴影。换成纯主色 <code>var(--accent)</code>，顺带把阴影去掉。</p>
<p>第三类是橙和紫。随着旧标签栏下线，代码里留了 8 条 <code>--tw</code> 色相圆点死规则，包含橙色 <code>#c47a00</code> 和 <code>#f0b976</code>；全局 <code>var(--tw)</code> 消费是 0 处，规则永远不会命中，但一旦按色值扫描就会报「页面还有橙」。另一处是 <code>.md h2::before</code>，小标题前那根竖线还画着紫色渐变 <code>#b06bff</code>，改成纯 <code>var(--accent)</code> 竖条。</p>
<p>第四类是常驻重阴影。<code>.post-card</code>、<code>article</code>、<code>.comments</code>、<code>.toolbar .search input</code> 四个容器都常驻一层深阴影，在浅色纸面上像浮着一层灰雾。改成 <code>1px solid var(--line)</code>，<code>.post-card:hover</code> 抬升 2px 加主色细线，过渡统一 <code>--t: 120ms</code>。浏览器实测这四处计算样式 <code>box-shadow: none</code>、边框 <code>rgb(223, 228, 242)</code>，<code>.md h2::before</code> 为 <code>rgb(79, 91, 213)</code> 纯色无渐变，文章页 H1 计算字体是 <code>Iowan Old Style</code>。</p>
<p>收尾后又对线上 69 个主题选择器块做了一次全量复查，仍写死非 token 值的只剩三处：<code>header.site .inner</code> 与 <code>.hero</code> 的 <code>border: 0</code>（形状差异，去通栏边框）、<code>.btn.primary</code> 的 <code>color: #fff</code>（主色底白字，对比度过 AA），加上九槽刻意对齐的色值。其余覆盖全走 <code>var(--*)</code> 或 <code>color-mix</code>。通用层刻意保留的功能语义色——语法高亮 <code>--tok-n</code>、待办勾选的橙棕、警告点、评论头像色——不属于主题块，没动。</p>
<p><code>[P-151]</code> 最终收成 10 条断言，除了九槽与字体关系，还锁住「主题部件块不残留旧蓝紫硬编码 / 橙紫圆点与紫渐变 / <code>--tw</code> 清零 / 四处无常驻重阴影 / <code>h2::before</code> 纯主色」。<code>[P-088]</code> 也从「<code>--tw</code> 只许在主题块内」收紧成「<code>--tw</code> 全站清零」。旧 CSS 喂进这套判据，当场命中 10 块橙紫硬编码、8 处 <code>--tw</code>、4 个重阴影块和 1 条非纯色的 <code>h2::before</code>。</p>
<h2 id="四-第三层覆盖-封面字段与两张图的分工"><a class="h-anchor" href="#四-第三层覆盖-封面字段与两张图的分工">#</a>四、第三层覆盖：封面字段与两张图的分工</h2>
<p>样式改完，列表封面还是标题卡。这一层的坑不在 CSS，在数据形状。</p>
<p>原先 <code>src/api.js</code> 的 <code>shapePost</code> 会把 <code>cover</code> 字段换成轮换预设图，SSR 与客户端都拿 <code>cover</code> 去渲染。所以哪怕把模板里的路径改成 <code>/illustrations/</code>，拿到的依旧是那条被 <code>shapePost</code> 改写过的旧值；直接改 <code>cover</code> 又会污染 <code>og:image</code> 和 RSS enclosure 用的标题卡。</p>
<p>解法是分清「展示封面」和「社交封面」两个概念，在数据层补一个 <code>display_cover</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/cover.js</span>
<span class="tok-k">export</span> <span class="tok-k">const</span> displayCoverOf = (post) =&gt; <span class="tok-f">displayCover</span>(<span class="tok-f">coverOf</span>(post));</code></pre></div>
<p><code>shapePost</code> 补 <code>display_cover: displayCoverOf(p)</code>，服务端列表/头图读 <code>display_cover</code>，文章页 <code>og:image</code> 仍读 <code>ogCoverOf</code>；客户端 Pjax 的 <code>card(p)</code> 也改成 <code>p.display_cover || displayCover(p.cover)</code>。三处对齐之后，82 张 1200×630 无字 WebP 放进 <code>public/illustrations/</code>，82 张烧录标题的卡片留在 <code>public/cards/</code> 只供 <code>og:image</code> 与 RSS，<code>public/thumbs/</code> 12 张继续兜底。</p>
<p>配套还有两处容易漏的：一是 <code>/illustrations/</code> 要进 <code>src/assets.js</code> 的缓存白名单和 <code>STAMP</code> 戳版本号，否则新图拿不到 <code>?v=</code> 的一年 immutable；二是 P-039 之前只验 <code>cover</code> 可达，真正渲染的却是 <code>display_cover</code>，后者 404 也能全绿——这条判据一并修成验实际展示图，并抽查首页 10 张插画全唯一、带 <code>?v=</code>、200、<code>image/webp</code>。</p>
<p>封面分工定下来之后，头图不再一眼读到两遍标题，蓝紫也就彻底从「大面积填充」退成了「强调」。这和<a href="/p/hero-mask-one-neutral-color">遮罩层那个隐形调色参与者</a>是同一类问题：真正决定画面颜色的，往往不是你以为的那块卡片，而是中间那一层数据或遮罩。</p>
<h2 id="五-断言要验关系-不要验自己写进去的字面量"><a class="h-anchor" href="#五-断言要验关系-不要验自己写进去的字面量">#</a>五、断言要验关系，不要验自己写进去的字面量</h2>
<p>这次改风格一共给线上体检加了 20 条断言（<code>[P-DISPLAY]</code> 展示图链路与 Pjax 模板、<code>[P-151]</code> 十条色板与主题部件块），<code>check:live</code> 从 146 项涨到 166 项，加上后来第 6 节 ETag 漂移探测到 167 项。回头看，最有用的不是数量，是三次「判据先写错、再改对」的过程。</p>
<p>第一次是九槽断言只验源码色值，结果改 <code>:root</code> 那一轮它绿着，线上却没变。改成比「生效主题块 == 夜读基座」的关系后才抓住权重覆盖。第二次是首页插画断言只验 <code>cover</code>，而页面实际渲染 <code>display_cover</code>，改成读实际 DOM 的图源和 <code>?v=</code> 才抓住字段断层。第三次是 Pjax 模板里的展示封面，模板字符串在首页 HTML 内嵌脚本里，最初几条断言把整段模板字符串当页面扫，误报了两条假红，把正则收窄到渲染函数才稳住。</p>
<p>三条放在一起，共同点是<strong>判据的输入必须是浏览器实际吃到的那份东西</strong>：最终 CSS 的生效块、DOM 里的 <code>src</code>、Pjax 渲染函数，而不是源码里我刚刚改过的那一行。这也是<a href="/p/gate-only-covered-the-honest-half">判据只测了诚实的那一半</a>和<a href="/p/ci-assertions">把断言装进 CI</a>反复讲过的同一条。</p>
<h2 id="六-预算-sri-与那个-5-分钟窗口"><a class="h-anchor" href="#六-预算-sri-与那个-5-分钟窗口">#</a>六、预算、SRI 与那个 5 分钟窗口</h2>
<p>CSS 源 <code>src/style.css</code> 经构建产出 <code>public/style.css</code>，页面、SRI 与预算只认产物，gzip 上限 26000 字节。夜读落地后是 25033 B（余 967 B），加上数字页待上线样式与友链占位等后续修复，当前是 <strong>25281 B（余 719 B）</strong>。每次改完 CSS 必须跑 <code>npm run build:sri</code> 重建产物与哈希；本地 dev 还要清 <code>.wrangler/state/v3/cache</code> 再重启，否则旧 integrity 会把新样式整页拦掉，浏览器里表现为整站无样式——这个坑记在 P-131。</p>
<p>还有一次和风格无关的插曲，但正好发生在上线复验里：部署后立刻跑 <code>check:live</code>，<code>HEAD 与 GET 的 ETag 一致 /</code> 红了一条，旧 <code>W/&quot;rzz-92391948&quot;</code> 对新 <code>W/&quot;rzz-317cf569&quot;</code>。<code>pageCacheControl()</code> 给 HTML 设 <code>s-maxage=300</code>，<code>bustPaths()</code> 只清 Worker 内 <code>caches.default</code>，清不到 Cloudflare 边缘那层，所以部署完 5 分钟内两次请求可能撞不同副本。等窗口过去重跑，167/0。这类窗口假红现在由第 5 节 HEAD/GET 与第 6 节三次 GET 两层漂移探测分开，失败时还会打印「期望 / 实得」ETag（见<a href="/p/post-deploy-check-false-red">部署后体检红了，先别重发</a>）。</p>
<p>整套风格能稳定留在生产上，靠的不是一次截图满意，是这三层覆盖、20 条线上断言、719 B 预算余量，以及版本化的 <code>/style.css?v=657a0ab286</code> + <code>integrity</code>。改任何一处颜色或阴影，先跑断言再谈审美。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span><span class="code-ln">24 行</span></span><button class="copy-btn">复制</button></div><pre class="code-block has-ln"><span class="gutter">1
2
3
4
5
6
7
8
9
10
11
12
13
14
15
16
17
18
19
20
21
22
23
24</span><code class="language-bash"><span class="tok-c">#1) 核对生效主题块与基座九槽是否逐槽一致（应为 0 处差异）</span>
<span class="tok-k">cd</span> exia-blog
<span class="tok-k">node</span> -e &#39;
const s = <span class="tok-f">require</span>(<span class="tok-s">&quot;fs&quot;</span>).<span class="tok-f">readFileSync</span>(<span class="tok-s">&quot;public/style.css&quot;</span>, <span class="tok-s">&quot;utf8&quot;</span>);
const slots = [<span class="tok-s">&quot;--bg&quot;</span>,<span class="tok-s">&quot;--bg-soft&quot;</span>,<span class="tok-s">&quot;--card&quot;</span>,<span class="tok-s">&quot;--fg&quot;</span>,<span class="tok-s">&quot;--fg-soft&quot;</span>,<span class="tok-s">&quot;--muted&quot;</span>,<span class="tok-s">&quot;--line&quot;</span>,<span class="tok-s">&quot;--accent&quot;</span>,<span class="tok-s">&quot;--accent-soft&quot;</span>];
const grab = (block) =&gt; slots.<span class="tok-f">map</span>(k =&gt; [k, (block.<span class="tok-f">match</span>(new <span class="tok-f">RegExp</span>(k + <span class="tok-s">&quot;:\\s*([^;]+);&quot;</span>)) || [])[<span class="tok-n">1</span>]]);
const base = <span class="tok-f">grab</span>(s.<span class="tok-f">match</span>(/^:root\s*\{[\s\S]*?\n\}/m)[<span class="tok-n">0</span>]);
const theme = <span class="tok-f">grab</span>(s.<span class="tok-f">match</span>(/:root\[data-theme=<span class="tok-s">&quot;anzhiyu&quot;</span>\]\s*\{[\s\S]*?\n\}/)[<span class="tok-n">0</span>]);
console.<span class="tok-f">log</span>(<span class="tok-s">&quot;九槽差异:&quot;</span>, base.<span class="tok-f">filter</span>(([k,v], i) =&gt; v !== theme[i][<span class="tok-n">1</span>]).length);
console.<span class="tok-f">log</span>(<span class="tok-s">&quot;anzhiyu 选择器块:&quot;</span>, (s.<span class="tok-f">match</span>(/:root\[data-theme=<span class="tok-s">&quot;anzhiyu&quot;</span>\]/g) || []).length);
console.<span class="tok-f">log</span>(<span class="tok-s">&quot;--tw 定义/消费:&quot;</span>, (s.<span class="tok-f">match</span>(/--tw:/g) || []).length, (s.<span class="tok-f">match</span>(/var\(--tw\)/g) || []).length);
&#39;
<span class="tok-c">#九槽差异: 0</span>
<span class="tok-c">#anzhiyu 选择器块: 69</span>
<span class="tok-c">#--tw 定义/消费: 0 0</span>

<span class="tok-c">#2) 跑线上断言（含 10 条 P-151 与展示图链路）</span>
<span class="tok-k">npm</span> run check:live | <span class="tok-k">grep</span> -E <span class="tok-s">&quot;\[P-151\]|\[P-DISPLAY\]|\[P-010\]&quot;</span>
<span class="tok-c">#期望 [P-010] PASS 167 通过，0 失败</span>

<span class="tok-c">#3) 预算与资源核对</span>
gzip -c public/style.css | wc -c            <span class="tok-c"># 25281，上限 26000</span>
<span class="tok-k">ls</span> public/illustrations | wc -l             <span class="tok-c"># 82</span>
<span class="tok-k">ls</span> public/cards | wc -l                     <span class="tok-c"># 82</span></code></pre></div>
<p>改坏验证：把 <code>:root[data-theme=&quot;anzhiyu&quot;]</code> 里任一槽改回旧色，<code>[P-151] 生效主题浅色块与夜读基座一致</code> 必红；把一处部件块阴影加回去，<code>[P-151] 主题块无常驻重阴影</code> 必红；把列表模板的 <code>display_cover</code> 换回 <code>cover</code>，<code>[P-DISPLAY]</code> 必红。三条都还原后回到 167/0。</p>
<p><strong>出处</strong>：<code>src/style.css</code>（第 8 / 47 / 2271 行的三层定义）、<code>src/cover.js</code>、<code>src/api.js</code>、<code>src/index.js</code>、<code>public/cover.js</code>、<code>src/assets.js</code>、<code>scripts/check-live.mjs</code>（<code>[P-DISPLAY]</code> / <code>[P-151]</code>）、<code>scripts/test-ux-l3.mjs</code>（<code>[P-088]</code>）、<code>docs/NIGHT-ATELIER-CHANGES.md</code>。提交 <code>241f920</code>、<code>53f8d16</code>、<code>c1fa8d8</code>、<code>4ed71c6</code>、<code>4b95ecf</code>；风格设计稿 <code>exia-blog-style-proposal.html</code>。</p>', cover_body = '',
                 summary = '给站点重做「夜读 Night Atelier」配色时，前后被三层覆盖拦住。第一层：:root[data-theme="anzhiyu"] 权重 (0,2,0) 压过 :root 的 (0,1,0)，只改九槽导致首轮上线只有「去实心蓝块」生效、色板与衬线标题没变；把九槽在浅深主题块逐槽对齐、删掉 --serif/--sans 覆写才落地。第二层：变量对了，部件块仍残留 .post-head h1 无衬线、.btn.primary 旧渐变+重阴影、.md h2::before 紫渐变、8 条 --tw 橙紫圆点死规则与四处常驻重阴影，逐一清零并把 [P-151] 收成 10 条断言。第三层：shapePost 把 cover 换成轮换预设图，列表无字插画必须补 display_cover 贯通 shapePost/SSR/Pjax；/cards/ 82 张烧录标题卡只留 og:image 与 RSS。最终 82 张无字插画、CSS gzip 25281/26000 B、check:live 167/0。', category = 'log',
                 published_at = '2027-10-06 01:00:00', updated_at = datetime('now')
  WHERE slug = 'night-atelier-override-chain';

INSERT INTO tags (name) VALUES ('css') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'night-atelier-override-chain' AND t.name = 'css';
INSERT INTO tags (name) VALUES ('design') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'night-atelier-override-chain' AND t.name = 'design';
INSERT INTO tags (name) VALUES ('theme') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'night-atelier-override-chain' AND t.name = 'theme';
INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'night-atelier-override-chain' AND t.name = 'testing';
INSERT INTO tags (name) VALUES ('cache') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'night-atelier-override-chain' AND t.name = 'cache';
