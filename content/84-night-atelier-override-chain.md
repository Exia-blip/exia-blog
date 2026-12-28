## 结论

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
node -e '
const s = require("fs").readFileSync("public/style.css", "utf8");
const slots = ["--bg","--bg-soft","--card","--fg","--fg-soft","--muted","--line","--accent","--accent-soft"];
const grab = (block) => slots.map(k => [k, (block.match(new RegExp(k + ":\\s*([^;]+);")) || [])[1]]);
const base = grab(s.match(/^:root\s*\{[\s\S]*?\n\}/m)[0]);
const theme = grab(s.match(/:root\[data-theme="anzhiyu"\]\s*\{[\s\S]*?\n\}/)[0]);
console.log("九槽差异:", base.filter(([k,v], i) => v !== theme[i][1]).length);
console.log("anzhiyu 选择器块:", (s.match(/:root\[data-theme="anzhiyu"\]/g) || []).length);
console.log("--tw 定义/消费:", (s.match(/--tw:/g) || []).length, (s.match(/var\(--tw\)/g) || []).length);
'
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
