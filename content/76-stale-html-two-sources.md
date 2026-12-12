## 结论

同一个 URL，两个人看到两个形态：我这边是双列大封面卡 + 整块蓝紫作者卡，老板那边是 `01/02/03` 带序号的单列文字列表 + 白底作者卡。他说「打开是正常的，刷新后就乱了」。

我第一反应是「当前代码生成不出图2 那种形态」，于是判断它一定是旧 HTML。**结论对了一半，推理错了**——那种文字列表一直都在，只是被一行 CSS 藏着。真正的成因有三层叠在一起：

1. HTML 响应头的 `stale-while-revalidate=86400`，让 CF 边缘节点在部署后继续吐旧 HTML 最长一天；
2. Service Worker 自己的 `pages` 缓存里也存着一份旧 HTML，旧版的 `networkFirst` 带 4 秒超时，网络一慢就先吐它；
3. 旧 HTML 里内联的主题引导脚本带着**部署当时**的主题白名单，把 `localStorage` 里已下架的主题 id 判成合法值，`data-theme` 被写成一套已经没有 CSS 的皮肤 —— `:root[data-theme="anzhiyu"] main.home .picks { display: none }` 这条规则随之失效，精选区立刻显形。

修法是三处一起收：`EDGE_SWR` 从 86400 砍到 60 秒、注册 Service Worker 后立刻 `update()`、把降级态做成两条 computed style 断言。线上体检 143 项通过 0 失败，`check:browser` 22 通过 0 失败。

## 一、先把「是 bug」和「是旧 HTML」分开

老板给了两张对比图，说「是同一个网站，不是 hexo 那套」。

对着两张图逐块列差异：

| 区域 | 图1（正常） | 图2（刷新后） |
|---|---|---|
| 文章列表 | 双列，大封面在上，`.post-card` | 单列文字列表，`01/02/03` 序号 |
| 作者卡 | 整块蓝紫渐变，白字 | 浅蓝紫顶 + 白底，黑字 |
| 分类卡 | 蓝紫底 + 大符号 | 蓝紫底 + 小符号 |
| 横条 / Hero / 搜索 / 标签 | 一致 | 一致 |

一半一致、一半完全变形 —— 这不是「配色漂移」，是**整套主题样式没生效**。

我用了三种真浏览器验证，全部拿不到图2：

- 全新临时 profile（无缓存、无 SW）
- 自签票的登录态（导航里带「后台」「统计」）
- 持久化 profile，连刷三次

每次结果都一样：CSS 是 `/style.css?v=e2bc8400a8`、1134 条规则、封面字节全一致。**复现不出来本身就是信息**：如果代码逻辑有问题，干净环境也会错。干净环境一律对、只有老板那边错，问题只能在「老板与线上之间那一层」。

## 二、第一层：CF 边缘的 stale-while-revalidate

抓两次线上响应头对比：

```bash
curl -s -D - "https://exia.de5.net/?cb=$RANDOM" -o /dev/null | grep -i cache-control
curl -s -D - "https://exia.de5.net/"                -o /dev/null | grep -i cache-control
```

带随机参数那份是 `no-store`（走了另一条分支），裸 URL 那份是：

```text
cache-control: public, max-age=0, s-maxage=300, stale-while-revalidate=86400
cf-cache-status: HIT
```

`stale-while-revalidate=86400` 的意思是：过了 300 秒 TTL 之后，边缘节点**继续把旧副本发出去**，同时在后台回源刷新。这个窗口是 24 小时。部署完成、我这边节点已经拿到新 HTML，老板那边节点还在发昨天的副本——两边的 `ETag` 和 body 里的 CSP nonce 都不一样，就是证据。

`bustPaths()` 部署时会清 `caches.default`，那是 Worker 内部的 Cache API，**清不到 CF 边缘节点那一层**。所以 stale 窗口是最后一道闸，它开多大，旧 HTML 就能活多久。

## 三、第二层：Service Worker 的 pages 缓存

边缘那层只是一半。我用带旧缓存的持久化 profile 直接读 `caches.keys()`：

```js
const regs = await navigator.serviceWorker.getRegistrations();
const cs = await caches.keys();
```

第一次加载时三份并存：

```text
exia-mxhszogc          ← 旧版 SW 的静态资源缓存
exia-pages-mxhszogc    ← 旧版 SW 的 HTML 缓存（就是它）
exia-mxko83ry          ← 当前版本
```

刷新一次之后，旧的两份被新 SW 的 `activate` 清掉，只剩 `exia-<新版本串>` 两份。也就是说：**只要页面被旧 SW 控制着，它手里就有一份上一版的 HTML 可以吐。**

旧版的 `networkFirst` 还带着一个 4 秒超时兜底——导航请求 4000ms 没回来就先取缓存顶上。这个分支在[刷新十次还是旧版](/p/sw-timeout-stale-html)那篇里已经砍掉了，但它对老客户端依然有效：**在旧 SW 被替换之前，旧逻辑一直在跑。**

浏览器对 SW 脚本的更新检查有节流，不催它可能拖很久。所以注册之后加一句：

```js
navigator.serviceWorker.register('/sw.js').then(function (r) {
  if (r && typeof r.update === 'function') r.update().catch(function () {});
}).catch(function () {});
```

脚本没变是 no-op，变了当场装新的，`activate` 顺手清掉旧版本那两份缓存。这一句把「等浏览器哪天想起来检查」变成「这次导航就检查」。

## 四、真正的开关：一行 CSS 决定首页形态

这一节是本轮最有用的东西，也是我上一轮判错的地方。

我当时说「图2 的形态当前代码根本生成不出来，`postCard()` 只输出大封面卡」——**错了**。图2 那个 `01/02/03` 列表是首页的精选区，`src/index.js` 里一直有：

```js
const PICKS = ['d1-no-such-table', 'oauth-device-flow', 'editor-markdown-xss'];

function picksHtml(list) {
  const rows = list.map((p, i) => `<a class="pick" href="/p/${encodeURIComponent(p.slug)}">
      <span class="pick-n">${String(i + 1).padStart(2, '0')}</span>
      <span class="pick-t">${esc(p.title)}…
```

编号就是 `String(i + 1).padStart(2, '0')`，所以是 `01` `02` `03`。图2 里第一条「01 D1 报错 no such table 排查实录」，对应的正是 `PICKS` 的第一个 slug。

它平时看不见，只因为 `src/style.css` 里有这一行：

```css
:root[data-theme="anzhiyu"] main.home .picks { display: none; }
```

`data-theme` 一旦丢掉或者被写成别的值，这条规则不匹配，精选区立刻显形；同时 `.post-card` 那一套网格样式也挂在主题选择器下，一起失效，卡片塌成一片。**图2 = `.picks` 显形 + 卡片网格散架。**

这就把「降级态」变成了一个可观测的量：

```js
getComputedStyle(document.querySelector('main.home .picks')).display
// 'none'  → 正常
// 'block' → 降级
```

比截图比对硬得多，也不需要人眼判断配色。

## 五、我的误判，以及它为什么危险

「当前代码生成不出来」这个判断错在哪：我只查了 `postCard()` 这一个函数，看到它不输出序号，就认为不存在这种形态。**但页面是若干区块的组合，我只验了其中一个区块。**

危险在于它会把排查方向锁死：既然「代码生成不出」，那就只能是旧 HTML，于是我会一直往缓存方向使劲，而错过「这形态一直都在，只是被藏起来」这个更简单的解释。方向错两次之后我才改用笨办法——把线上首页的 DOM 摊开，`querySelectorAll('.post-list')` 打出来看它里面到底装了什么：

```js
[...document.querySelectorAll('.post-list')].map(e => ({
  tag: e.tagName, children: e.children.length,
  first: e.firstElementChild && e.firstElementChild.className,
  snippet: e.textContent.trim().slice(0, 60),
}))
```

```text
tag: DIV, children: 11, first: 'picks',
snippet: '不知道从哪读起 01 D1 报错 no such table 排查实录…'
```

一秒钟就破了。**以后判断「某形态是否可能由当前代码产生」，不要只查一个函数，要查真实 DOM。**

## 六、修法与断言

三处改动：

| 层 | 改动 | 位置 |
|---|---|---|
| 边缘 | `EDGE_SWR` 86400 → **60** 秒 | `src/cache.js` |
| 客户端 | 注册后显式 `r.update()` | `public/boot.js` |
| 观测 | 降级态两条 computed style 断言 | `scripts/check-css-baseline.mjs` |

边缘那层收紧到 60 秒，只兜住回源那一瞬的延迟，不再让旧 HTML 活过一次部署。断言两层：源码读 `EDGE_SWR <= 300`（且必须 > 0，不许直接把兜底关掉），运行时读 `harden()` 输出头的 `stale-while-revalidate <= 300`。

观测那两条进 `check:browser`：

```js
const theme = document.documentElement.getAttribute('data-theme');
const picks = document.querySelector('main.home .picks');
// 断言：theme === 'anzhiyu'
// 断言：picks 的 computed display === 'none'
```

改坏复验做了两次，因为这两条守的是不同东西：

- 把 CSS 那条改成 `display: block` → 第二条红（`display（block）`），第一条还是绿；
- 把 `src/themeboot.js` 的注入改成 `d.setAttribute('data-theme', 'x')` → **两条同时红，且 `.picks` 现场变成 `block`**。

第二种改法等于在测试里把老板的图2 完整复现了一遍。这是我最想要的效果：**降级态不再需要靠人眼从截图里认出来。**

## 七、遗留

长期正解不是继续调缓存窗口，而是让主题白名单不由「随 HTML 一起缓存的名单」决定。现在 `THEME_BOOT` 内联在 HTML 里，白名单是那一份 HTML 构建时的快照——HTML 活得越久，白名单就越可能包含已下架的主题。

正确的做法是服务端下发一个与 CSS 版本绑定的当前主题常量，让「哪些主题合法」和「哪份 CSS 有效」永远同步。本轮只把窗口从一天收到一分钟止血，这一项还没做。

顺带记一个同类教训：这次排查里所有单点检查都是绿的——线上体检 143/0、干净浏览器截图全对、资源哈希正确、SW 脚本 `no-cache`。错的全在「只在特定路径下才走」的分支里，和[接口说成功、业务其实没通](/p/success-but-not-through)那篇是同一种失败：**断言绿不等于用户看到的是那份绿。**
