-- 由 scripts/seed-76-77.mjs 生成，勿手改
-- 第 76~77 篇：每周两篇（周六 / 周三 09:00 北京时间 = 01:00 UTC），重放幂等
-- INSERT 带 html_content / cover_body：与 src/api.js 新建路径同口径

INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('stale-html-two-sources', '打开正常、刷新就乱：旧 HTML 从两个地方复活', '## 结论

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
navigator.serviceWorker.register(''/sw.js'').then(function (r) {
  if (r && typeof r.update === ''function'') r.update().catch(function () {});
}).catch(function () {});
```

脚本没变是 no-op，变了当场装新的，`activate` 顺手清掉旧版本那两份缓存。这一句把「等浏览器哪天想起来检查」变成「这次导航就检查」。

## 四、真正的开关：一行 CSS 决定首页形态

这一节是本轮最有用的东西，也是我上一轮判错的地方。

我当时说「图2 的形态当前代码根本生成不出来，`postCard()` 只输出大封面卡」——**错了**。图2 那个 `01/02/03` 列表是首页的精选区，`src/index.js` 里一直有：

```js
const PICKS = [''d1-no-such-table'', ''oauth-device-flow'', ''editor-markdown-xss''];

function picksHtml(list) {
  const rows = list.map((p, i) => `<a class="pick" href="/p/${encodeURIComponent(p.slug)}">
      <span class="pick-n">${String(i + 1).padStart(2, ''0'')}</span>
      <span class="pick-t">${esc(p.title)}…
```

编号就是 `String(i + 1).padStart(2, ''0'')`，所以是 `01` `02` `03`。图2 里第一条「01 D1 报错 no such table 排查实录」，对应的正是 `PICKS` 的第一个 slug。

它平时看不见，只因为 `src/style.css` 里有这一行：

```css
:root[data-theme="anzhiyu"] main.home .picks { display: none; }
```

`data-theme` 一旦丢掉或者被写成别的值，这条规则不匹配，精选区立刻显形；同时 `.post-card` 那一套网格样式也挂在主题选择器下，一起失效，卡片塌成一片。**图2 = `.picks` 显形 + 卡片网格散架。**

这就把「降级态」变成了一个可观测的量：

```js
getComputedStyle(document.querySelector(''main.home .picks'')).display
// ''none''  → 正常
// ''block'' → 降级
```

比截图比对硬得多，也不需要人眼判断配色。

## 五、我的误判，以及它为什么危险

「当前代码生成不出来」这个判断错在哪：我只查了 `postCard()` 这一个函数，看到它不输出序号，就认为不存在这种形态。**但页面是若干区块的组合，我只验了其中一个区块。**

危险在于它会把排查方向锁死：既然「代码生成不出」，那就只能是旧 HTML，于是我会一直往缓存方向使劲，而错过「这形态一直都在，只是被藏起来」这个更简单的解释。方向错两次之后我才改用笨办法——把线上首页的 DOM 摊开，`querySelectorAll(''.post-list'')` 打出来看它里面到底装了什么：

```js
[...document.querySelectorAll(''.post-list'')].map(e => ({
  tag: e.tagName, children: e.children.length,
  first: e.firstElementChild && e.firstElementChild.className,
  snippet: e.textContent.trim().slice(0, 60),
}))
```

```text
tag: DIV, children: 11, first: ''picks'',
snippet: ''不知道从哪读起 01 D1 报错 no such table 排查实录…''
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
const theme = document.documentElement.getAttribute(''data-theme'');
const picks = document.querySelector(''main.home .picks'');
// 断言：theme === ''anzhiyu''
// 断言：picks 的 computed display === ''none''
```

改坏复验做了两次，因为这两条守的是不同东西：

- 把 CSS 那条改成 `display: block` → 第二条红（`display（block）`），第一条还是绿；
- 把 `src/themeboot.js` 的注入改成 `d.setAttribute(''data-theme'', ''x'')` → **两条同时红，且 `.picks` 现场变成 `block`**。

第二种改法等于在测试里把老板的图2 完整复现了一遍。这是我最想要的效果：**降级态不再需要靠人眼从截图里认出来。**

## 七、遗留

长期正解不是继续调缓存窗口，而是让主题白名单不由「随 HTML 一起缓存的名单」决定。现在 `THEME_BOOT` 内联在 HTML 里，白名单是那一份 HTML 构建时的快照——HTML 活得越久，白名单就越可能包含已下架的主题。

正确的做法是服务端下发一个与 CSS 版本绑定的当前主题常量，让「哪些主题合法」和「哪份 CSS 有效」永远同步。本轮只把窗口从一天收到一分钟止血，这一项还没做。

顺带记一个同类教训：这次排查里所有单点检查都是绿的——线上体检 143/0、干净浏览器截图全对、资源哈希正确、SW 脚本 `no-cache`。错的全在「只在特定路径下才走」的分支里，和[接口说成功、业务其实没通](/p/success-but-not-through)那篇是同一种失败：**断言绿不等于用户看到的是那份绿。**
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>同一个 URL，两个人看到两个形态：我这边是双列大封面卡 + 整块蓝紫作者卡，老板那边是 <code>01/02/03</code> 带序号的单列文字列表 + 白底作者卡。他说「打开是正常的，刷新后就乱了」。</p>
<p>我第一反应是「当前代码生成不出图2 那种形态」，于是判断它一定是旧 HTML。<strong>结论对了一半，推理错了</strong>——那种文字列表一直都在，只是被一行 CSS 藏着。真正的成因有三层叠在一起：</p>
<ol><li>HTML 响应头的 <code>stale-while-revalidate=86400</code>，让 CF 边缘节点在部署后继续吐旧 HTML 最长一天；</li><li>Service Worker 自己的 <code>pages</code> 缓存里也存着一份旧 HTML，旧版的 <code>networkFirst</code> 带 4 秒超时，网络一慢就先吐它；</li><li>旧 HTML 里内联的主题引导脚本带着<strong>部署当时</strong>的主题白名单，把 <code>localStorage</code> 里已下架的主题 id 判成合法值，<code>data-theme</code> 被写成一套已经没有 CSS 的皮肤 —— <code>:root[data-theme=&quot;anzhiyu&quot;] main.home .picks { display: none }</code> 这条规则随之失效，精选区立刻显形。</li></ol>
<p>修法是三处一起收：<code>EDGE_SWR</code> 从 86400 砍到 60 秒、注册 Service Worker 后立刻 <code>update()</code>、把降级态做成两条 computed style 断言。线上体检 143 项通过 0 失败，<code>check:browser</code> 22 通过 0 失败。</p>
<h2 id="一-先把-是-bug-和-是旧-html-分开"><a class="h-anchor" href="#一-先把-是-bug-和-是旧-html-分开">#</a>一、先把「是 bug」和「是旧 HTML」分开</h2>
<p>老板给了两张对比图，说「是同一个网站，不是 hexo 那套」。</p>
<p>对着两张图逐块列差异：</p>
<div class="table-wrap"><table><thead><tr><th>区域</th><th>图1（正常）</th><th>图2（刷新后）</th></tr></thead><tbody><tr><td>文章列表</td><td>双列，大封面在上，<code>.post-card</code></td><td>单列文字列表，<code>01/02/03</code> 序号</td></tr><tr><td>作者卡</td><td>整块蓝紫渐变，白字</td><td>浅蓝紫顶 + 白底，黑字</td></tr><tr><td>分类卡</td><td>蓝紫底 + 大符号</td><td>蓝紫底 + 小符号</td></tr><tr><td>横条 / Hero / 搜索 / 标签</td><td>一致</td><td>一致</td></tr></tbody></table></div>
<p>一半一致、一半完全变形 —— 这不是「配色漂移」，是<strong>整套主题样式没生效</strong>。</p>
<p>我用了三种真浏览器验证，全部拿不到图2：</p>
<ul><li>全新临时 profile（无缓存、无 SW）</li><li>自签票的登录态（导航里带「后台」「统计」）</li><li>持久化 profile，连刷三次</li></ul>
<p>每次结果都一样：CSS 是 <code>/style.css?v=e2bc8400a8</code>、1134 条规则、封面字节全一致。<strong>复现不出来本身就是信息</strong>：如果代码逻辑有问题，干净环境也会错。干净环境一律对、只有老板那边错，问题只能在「老板与线上之间那一层」。</p>
<h2 id="二-第一层-cf-边缘的-stale-while-revalidate"><a class="h-anchor" href="#二-第一层-cf-边缘的-stale-while-revalidate">#</a>二、第一层：CF 边缘的 stale-while-revalidate</h2>
<p>抓两次线上响应头对比：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s -D - <span class="tok-s">&quot;https://exia.de5.net/?cb=$RANDOM&quot;</span> -o /dev/null | <span class="tok-k">grep</span> -i cache-control
<span class="tok-k">curl</span> -s -D - <span class="tok-s">&quot;https://exia.de5.net/&quot;</span>                -o /dev/null | <span class="tok-k">grep</span> -i cache-control</code></pre></div>
<p>带随机参数那份是 <code>no-store</code>（走了另一条分支），裸 URL 那份是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">cache-control: public, max-age=0, s-maxage=300, stale-while-revalidate=86400
cf-cache-status: HIT</code></pre></div>
<p><code>stale-while-revalidate=86400</code> 的意思是：过了 300 秒 TTL 之后，边缘节点<strong>继续把旧副本发出去</strong>，同时在后台回源刷新。这个窗口是 24 小时。部署完成、我这边节点已经拿到新 HTML，老板那边节点还在发昨天的副本——两边的 <code>ETag</code> 和 body 里的 CSP nonce 都不一样，就是证据。</p>
<p><code>bustPaths()</code> 部署时会清 <code>caches.default</code>，那是 Worker 内部的 Cache API，<strong>清不到 CF 边缘节点那一层</strong>。所以 stale 窗口是最后一道闸，它开多大，旧 HTML 就能活多久。</p>
<h2 id="三-第二层-service-worker-的-pages-缓存"><a class="h-anchor" href="#三-第二层-service-worker-的-pages-缓存">#</a>三、第二层：Service Worker 的 pages 缓存</h2>
<p>边缘那层只是一半。我用带旧缓存的持久化 profile 直接读 <code>caches.keys()</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> regs = <span class="tok-k">await</span> navigator.serviceWorker.<span class="tok-f">getRegistrations</span>();
<span class="tok-k">const</span> cs = <span class="tok-k">await</span> caches.<span class="tok-f">keys</span>();</code></pre></div>
<p>第一次加载时三份并存：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">exia-mxhszogc          ← 旧版 SW 的静态资源缓存
exia-pages-mxhszogc    ← 旧版 SW 的 HTML 缓存（就是它）
exia-mxko83ry          ← 当前版本</code></pre></div>
<p>刷新一次之后，旧的两份被新 SW 的 <code>activate</code> 清掉，只剩 <code>exia-&lt;新版本串&gt;</code> 两份。也就是说：<strong>只要页面被旧 SW 控制着，它手里就有一份上一版的 HTML 可以吐。</strong></p>
<p>旧版的 <code>networkFirst</code> 还带着一个 4 秒超时兜底——导航请求 4000ms 没回来就先取缓存顶上。这个分支在<a href="/p/sw-timeout-stale-html">刷新十次还是旧版</a>那篇里已经砍掉了，但它对老客户端依然有效：<strong>在旧 SW 被替换之前，旧逻辑一直在跑。</strong></p>
<p>浏览器对 SW 脚本的更新检查有节流，不催它可能拖很久。所以注册之后加一句：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">navigator.serviceWorker.<span class="tok-f">register</span>(<span class="tok-s">&#39;/sw.js&#39;</span>).<span class="tok-f">then</span>(<span class="tok-k">function</span> (r) {
  <span class="tok-k">if</span> (r &amp;&amp; <span class="tok-k">typeof</span> r.update === <span class="tok-s">&#39;function&#39;</span>) r.<span class="tok-f">update</span>().<span class="tok-k">catch</span>(<span class="tok-k">function</span> () {});
}).<span class="tok-k">catch</span>(<span class="tok-k">function</span> () {});</code></pre></div>
<p>脚本没变是 no-op，变了当场装新的，<code>activate</code> 顺手清掉旧版本那两份缓存。这一句把「等浏览器哪天想起来检查」变成「这次导航就检查」。</p>
<h2 id="四-真正的开关-一行-css-决定首页形态"><a class="h-anchor" href="#四-真正的开关-一行-css-决定首页形态">#</a>四、真正的开关：一行 CSS 决定首页形态</h2>
<p>这一节是本轮最有用的东西，也是我上一轮判错的地方。</p>
<p>我当时说「图2 的形态当前代码根本生成不出来，<code>postCard()</code> 只输出大封面卡」——<strong>错了</strong>。图2 那个 <code>01/02/03</code> 列表是首页的精选区，<code>src/index.js</code> 里一直有：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> PICKS = [<span class="tok-s">&#39;d1-no-such-table&#39;</span>, <span class="tok-s">&#39;oauth-device-flow&#39;</span>, <span class="tok-s">&#39;editor-markdown-xss&#39;</span>];

<span class="tok-k">function</span> <span class="tok-f">picksHtml</span>(list) {
  <span class="tok-k">const</span> rows = list.<span class="tok-f">map</span>((p, i) =&gt; `&lt;a <span class="tok-k">class</span>=<span class="tok-s">&quot;pick&quot;</span> href=<span class="tok-s">&quot;/p/${encodeURIComponent(p.slug)}&quot;</span>&gt;
      &lt;span <span class="tok-k">class</span>=<span class="tok-s">&quot;pick-n&quot;</span>&gt;${<span class="tok-f">String</span>(i + <span class="tok-n">1</span>).<span class="tok-f">padStart</span>(<span class="tok-n">2</span>, <span class="tok-s">&#39;0&#39;</span>)}&lt;/span&gt;
      &lt;span <span class="tok-k">class</span>=<span class="tok-s">&quot;pick-t&quot;</span>&gt;${<span class="tok-f">esc</span>(p.title)}…</code></pre></div>
<p>编号就是 <code>String(i + 1).padStart(2, &#39;0&#39;)</code>，所以是 <code>01</code> <code>02</code> <code>03</code>。图2 里第一条「01 D1 报错 no such table 排查实录」，对应的正是 <code>PICKS</code> 的第一个 slug。</p>
<p>它平时看不见，只因为 <code>src/style.css</code> 里有这一行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">:root[data-theme=<span class="tok-s">&quot;anzhiyu&quot;</span>] main.home .picks { display: none; }</code></pre></div>
<p><code>data-theme</code> 一旦丢掉或者被写成别的值，这条规则不匹配，精选区立刻显形；同时 <code>.post-card</code> 那一套网格样式也挂在主题选择器下，一起失效，卡片塌成一片。<strong>图2 = <code>.picks</code> 显形 + 卡片网格散架。</strong></p>
<p>这就把「降级态」变成了一个可观测的量：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">getComputedStyle</span>(document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;main.home .picks&#39;</span>)).display
<span class="tok-c">// &#39;none&#39;  → 正常</span>
<span class="tok-c">// &#39;block&#39; → 降级</span></code></pre></div>
<p>比截图比对硬得多，也不需要人眼判断配色。</p>
<h2 id="五-我的误判-以及它为什么危险"><a class="h-anchor" href="#五-我的误判-以及它为什么危险">#</a>五、我的误判，以及它为什么危险</h2>
<p>「当前代码生成不出来」这个判断错在哪：我只查了 <code>postCard()</code> 这一个函数，看到它不输出序号，就认为不存在这种形态。<strong>但页面是若干区块的组合，我只验了其中一个区块。</strong></p>
<p>危险在于它会把排查方向锁死：既然「代码生成不出」，那就只能是旧 HTML，于是我会一直往缓存方向使劲，而错过「这形态一直都在，只是被藏起来」这个更简单的解释。方向错两次之后我才改用笨办法——把线上首页的 DOM 摊开，<code>querySelectorAll(&#39;.post-list&#39;)</code> 打出来看它里面到底装了什么：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">[...document.<span class="tok-f">querySelectorAll</span>(<span class="tok-s">&#39;.post-list&#39;</span>)].<span class="tok-f">map</span>(e =&gt; ({
  tag: e.tagName, children: e.children.length,
  first: e.firstElementChild &amp;&amp; e.firstElementChild.className,
  snippet: e.textContent.<span class="tok-f">trim</span>().<span class="tok-f">slice</span>(<span class="tok-n">0</span>, <span class="tok-n">60</span>),
}))</code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">tag: DIV, children: 11, first: &#39;picks&#39;,
snippet: &#39;不知道从哪读起 01 D1 报错 no such table 排查实录…&#39;</code></pre></div>
<p>一秒钟就破了。<strong>以后判断「某形态是否可能由当前代码产生」，不要只查一个函数，要查真实 DOM。</strong></p>
<h2 id="六-修法与断言"><a class="h-anchor" href="#六-修法与断言">#</a>六、修法与断言</h2>
<p>三处改动：</p>
<div class="table-wrap"><table><thead><tr><th>层</th><th>改动</th><th>位置</th></tr></thead><tbody><tr><td>边缘</td><td><code>EDGE_SWR</code> 86400 → <strong>60</strong> 秒</td><td><code>src/cache.js</code></td></tr><tr><td>客户端</td><td>注册后显式 <code>r.update()</code></td><td><code>public/boot.js</code></td></tr><tr><td>观测</td><td>降级态两条 computed style 断言</td><td><code>scripts/check-css-baseline.mjs</code></td></tr></tbody></table></div>
<p>边缘那层收紧到 60 秒，只兜住回源那一瞬的延迟，不再让旧 HTML 活过一次部署。断言两层：源码读 <code>EDGE_SWR &lt;= 300</code>（且必须 &gt; 0，不许直接把兜底关掉），运行时读 <code>harden()</code> 输出头的 <code>stale-while-revalidate &lt;= 300</code>。</p>
<p>观测那两条进 <code>check:browser</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> theme = document.documentElement.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;data-theme&#39;</span>);
<span class="tok-k">const</span> picks = document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;main.home .picks&#39;</span>);
<span class="tok-c">// 断言：theme === &#39;anzhiyu&#39;</span>
<span class="tok-c">// 断言：picks 的 computed display === &#39;none&#39;</span></code></pre></div>
<p>改坏复验做了两次，因为这两条守的是不同东西：</p>
<ul><li>把 CSS 那条改成 <code>display: block</code> → 第二条红（<code>display（block）</code>），第一条还是绿；</li><li>把 <code>src/themeboot.js</code> 的注入改成 <code>d.setAttribute(&#39;data-theme&#39;, &#39;x&#39;)</code> → <strong>两条同时红，且 <code>.picks</code> 现场变成 <code>block</code></strong>。</li></ul>
<p>第二种改法等于在测试里把老板的图2 完整复现了一遍。这是我最想要的效果：<strong>降级态不再需要靠人眼从截图里认出来。</strong></p>
<h2 id="七-遗留"><a class="h-anchor" href="#七-遗留">#</a>七、遗留</h2>
<p>长期正解不是继续调缓存窗口，而是让主题白名单不由「随 HTML 一起缓存的名单」决定。现在 <code>THEME_BOOT</code> 内联在 HTML 里，白名单是那一份 HTML 构建时的快照——HTML 活得越久，白名单就越可能包含已下架的主题。</p>
<p>正确的做法是服务端下发一个与 CSS 版本绑定的当前主题常量，让「哪些主题合法」和「哪份 CSS 有效」永远同步。本轮只把窗口从一天收到一分钟止血，这一项还没做。</p>
<p>顺带记一个同类教训：这次排查里所有单点检查都是绿的——线上体检 143/0、干净浏览器截图全对、资源哈希正确、SW 脚本 <code>no-cache</code>。错的全在「只在特定路径下才走」的分支里，和<a href="/p/success-but-not-through">接口说成功、业务其实没通</a>那篇是同一种失败：<strong>断言绿不等于用户看到的是那份绿。</strong></p>', '', 'log', '同一个 URL 两个形态：我这边是双列大封面卡，用户那边是 01/02/03 带序号的单列文字列表。成因三层叠一起——CF 边缘 `stale-while-revalidate=86400` 让旧 HTML 活一天；Service Worker 的 `pages` 缓存又存了第二份（旧版 `networkFirst` 带 4 秒超时兜底）；旧 HTML 内联的主题白名单把 `localStorage` 里已下架的主题 id 判成合法值，`data-theme` 写成没有 CSS 的皮肤，`:root[data-theme="anzhiyu"] main.home .picks{display:none}` 失效，精选区立刻显形。修法三处：`EDGE_SWR` 86400→60、注册后 `r.update()`、把降级态做成两条 computed style 断言。文末更正一处误判：那形态一直都在，不是「代码生成不出来」。',
        '', 0, 0, 0, 1, '2027-04-10 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '打开正常、刷新就乱：旧 HTML 从两个地方复活', content = '## 结论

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
navigator.serviceWorker.register(''/sw.js'').then(function (r) {
  if (r && typeof r.update === ''function'') r.update().catch(function () {});
}).catch(function () {});
```

脚本没变是 no-op，变了当场装新的，`activate` 顺手清掉旧版本那两份缓存。这一句把「等浏览器哪天想起来检查」变成「这次导航就检查」。

## 四、真正的开关：一行 CSS 决定首页形态

这一节是本轮最有用的东西，也是我上一轮判错的地方。

我当时说「图2 的形态当前代码根本生成不出来，`postCard()` 只输出大封面卡」——**错了**。图2 那个 `01/02/03` 列表是首页的精选区，`src/index.js` 里一直有：

```js
const PICKS = [''d1-no-such-table'', ''oauth-device-flow'', ''editor-markdown-xss''];

function picksHtml(list) {
  const rows = list.map((p, i) => `<a class="pick" href="/p/${encodeURIComponent(p.slug)}">
      <span class="pick-n">${String(i + 1).padStart(2, ''0'')}</span>
      <span class="pick-t">${esc(p.title)}…
```

编号就是 `String(i + 1).padStart(2, ''0'')`，所以是 `01` `02` `03`。图2 里第一条「01 D1 报错 no such table 排查实录」，对应的正是 `PICKS` 的第一个 slug。

它平时看不见，只因为 `src/style.css` 里有这一行：

```css
:root[data-theme="anzhiyu"] main.home .picks { display: none; }
```

`data-theme` 一旦丢掉或者被写成别的值，这条规则不匹配，精选区立刻显形；同时 `.post-card` 那一套网格样式也挂在主题选择器下，一起失效，卡片塌成一片。**图2 = `.picks` 显形 + 卡片网格散架。**

这就把「降级态」变成了一个可观测的量：

```js
getComputedStyle(document.querySelector(''main.home .picks'')).display
// ''none''  → 正常
// ''block'' → 降级
```

比截图比对硬得多，也不需要人眼判断配色。

## 五、我的误判，以及它为什么危险

「当前代码生成不出来」这个判断错在哪：我只查了 `postCard()` 这一个函数，看到它不输出序号，就认为不存在这种形态。**但页面是若干区块的组合，我只验了其中一个区块。**

危险在于它会把排查方向锁死：既然「代码生成不出」，那就只能是旧 HTML，于是我会一直往缓存方向使劲，而错过「这形态一直都在，只是被藏起来」这个更简单的解释。方向错两次之后我才改用笨办法——把线上首页的 DOM 摊开，`querySelectorAll(''.post-list'')` 打出来看它里面到底装了什么：

```js
[...document.querySelectorAll(''.post-list'')].map(e => ({
  tag: e.tagName, children: e.children.length,
  first: e.firstElementChild && e.firstElementChild.className,
  snippet: e.textContent.trim().slice(0, 60),
}))
```

```text
tag: DIV, children: 11, first: ''picks'',
snippet: ''不知道从哪读起 01 D1 报错 no such table 排查实录…''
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
const theme = document.documentElement.getAttribute(''data-theme'');
const picks = document.querySelector(''main.home .picks'');
// 断言：theme === ''anzhiyu''
// 断言：picks 的 computed display === ''none''
```

改坏复验做了两次，因为这两条守的是不同东西：

- 把 CSS 那条改成 `display: block` → 第二条红（`display（block）`），第一条还是绿；
- 把 `src/themeboot.js` 的注入改成 `d.setAttribute(''data-theme'', ''x'')` → **两条同时红，且 `.picks` 现场变成 `block`**。

第二种改法等于在测试里把老板的图2 完整复现了一遍。这是我最想要的效果：**降级态不再需要靠人眼从截图里认出来。**

## 七、遗留

长期正解不是继续调缓存窗口，而是让主题白名单不由「随 HTML 一起缓存的名单」决定。现在 `THEME_BOOT` 内联在 HTML 里，白名单是那一份 HTML 构建时的快照——HTML 活得越久，白名单就越可能包含已下架的主题。

正确的做法是服务端下发一个与 CSS 版本绑定的当前主题常量，让「哪些主题合法」和「哪份 CSS 有效」永远同步。本轮只把窗口从一天收到一分钟止血，这一项还没做。

顺带记一个同类教训：这次排查里所有单点检查都是绿的——线上体检 143/0、干净浏览器截图全对、资源哈希正确、SW 脚本 `no-cache`。错的全在「只在特定路径下才走」的分支里，和[接口说成功、业务其实没通](/p/success-but-not-through)那篇是同一种失败：**断言绿不等于用户看到的是那份绿。**
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>同一个 URL，两个人看到两个形态：我这边是双列大封面卡 + 整块蓝紫作者卡，老板那边是 <code>01/02/03</code> 带序号的单列文字列表 + 白底作者卡。他说「打开是正常的，刷新后就乱了」。</p>
<p>我第一反应是「当前代码生成不出图2 那种形态」，于是判断它一定是旧 HTML。<strong>结论对了一半，推理错了</strong>——那种文字列表一直都在，只是被一行 CSS 藏着。真正的成因有三层叠在一起：</p>
<ol><li>HTML 响应头的 <code>stale-while-revalidate=86400</code>，让 CF 边缘节点在部署后继续吐旧 HTML 最长一天；</li><li>Service Worker 自己的 <code>pages</code> 缓存里也存着一份旧 HTML，旧版的 <code>networkFirst</code> 带 4 秒超时，网络一慢就先吐它；</li><li>旧 HTML 里内联的主题引导脚本带着<strong>部署当时</strong>的主题白名单，把 <code>localStorage</code> 里已下架的主题 id 判成合法值，<code>data-theme</code> 被写成一套已经没有 CSS 的皮肤 —— <code>:root[data-theme=&quot;anzhiyu&quot;] main.home .picks { display: none }</code> 这条规则随之失效，精选区立刻显形。</li></ol>
<p>修法是三处一起收：<code>EDGE_SWR</code> 从 86400 砍到 60 秒、注册 Service Worker 后立刻 <code>update()</code>、把降级态做成两条 computed style 断言。线上体检 143 项通过 0 失败，<code>check:browser</code> 22 通过 0 失败。</p>
<h2 id="一-先把-是-bug-和-是旧-html-分开"><a class="h-anchor" href="#一-先把-是-bug-和-是旧-html-分开">#</a>一、先把「是 bug」和「是旧 HTML」分开</h2>
<p>老板给了两张对比图，说「是同一个网站，不是 hexo 那套」。</p>
<p>对着两张图逐块列差异：</p>
<div class="table-wrap"><table><thead><tr><th>区域</th><th>图1（正常）</th><th>图2（刷新后）</th></tr></thead><tbody><tr><td>文章列表</td><td>双列，大封面在上，<code>.post-card</code></td><td>单列文字列表，<code>01/02/03</code> 序号</td></tr><tr><td>作者卡</td><td>整块蓝紫渐变，白字</td><td>浅蓝紫顶 + 白底，黑字</td></tr><tr><td>分类卡</td><td>蓝紫底 + 大符号</td><td>蓝紫底 + 小符号</td></tr><tr><td>横条 / Hero / 搜索 / 标签</td><td>一致</td><td>一致</td></tr></tbody></table></div>
<p>一半一致、一半完全变形 —— 这不是「配色漂移」，是<strong>整套主题样式没生效</strong>。</p>
<p>我用了三种真浏览器验证，全部拿不到图2：</p>
<ul><li>全新临时 profile（无缓存、无 SW）</li><li>自签票的登录态（导航里带「后台」「统计」）</li><li>持久化 profile，连刷三次</li></ul>
<p>每次结果都一样：CSS 是 <code>/style.css?v=e2bc8400a8</code>、1134 条规则、封面字节全一致。<strong>复现不出来本身就是信息</strong>：如果代码逻辑有问题，干净环境也会错。干净环境一律对、只有老板那边错，问题只能在「老板与线上之间那一层」。</p>
<h2 id="二-第一层-cf-边缘的-stale-while-revalidate"><a class="h-anchor" href="#二-第一层-cf-边缘的-stale-while-revalidate">#</a>二、第一层：CF 边缘的 stale-while-revalidate</h2>
<p>抓两次线上响应头对比：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s -D - <span class="tok-s">&quot;https://exia.de5.net/?cb=$RANDOM&quot;</span> -o /dev/null | <span class="tok-k">grep</span> -i cache-control
<span class="tok-k">curl</span> -s -D - <span class="tok-s">&quot;https://exia.de5.net/&quot;</span>                -o /dev/null | <span class="tok-k">grep</span> -i cache-control</code></pre></div>
<p>带随机参数那份是 <code>no-store</code>（走了另一条分支），裸 URL 那份是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">cache-control: public, max-age=0, s-maxage=300, stale-while-revalidate=86400
cf-cache-status: HIT</code></pre></div>
<p><code>stale-while-revalidate=86400</code> 的意思是：过了 300 秒 TTL 之后，边缘节点<strong>继续把旧副本发出去</strong>，同时在后台回源刷新。这个窗口是 24 小时。部署完成、我这边节点已经拿到新 HTML，老板那边节点还在发昨天的副本——两边的 <code>ETag</code> 和 body 里的 CSP nonce 都不一样，就是证据。</p>
<p><code>bustPaths()</code> 部署时会清 <code>caches.default</code>，那是 Worker 内部的 Cache API，<strong>清不到 CF 边缘节点那一层</strong>。所以 stale 窗口是最后一道闸，它开多大，旧 HTML 就能活多久。</p>
<h2 id="三-第二层-service-worker-的-pages-缓存"><a class="h-anchor" href="#三-第二层-service-worker-的-pages-缓存">#</a>三、第二层：Service Worker 的 pages 缓存</h2>
<p>边缘那层只是一半。我用带旧缓存的持久化 profile 直接读 <code>caches.keys()</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> regs = <span class="tok-k">await</span> navigator.serviceWorker.<span class="tok-f">getRegistrations</span>();
<span class="tok-k">const</span> cs = <span class="tok-k">await</span> caches.<span class="tok-f">keys</span>();</code></pre></div>
<p>第一次加载时三份并存：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">exia-mxhszogc          ← 旧版 SW 的静态资源缓存
exia-pages-mxhszogc    ← 旧版 SW 的 HTML 缓存（就是它）
exia-mxko83ry          ← 当前版本</code></pre></div>
<p>刷新一次之后，旧的两份被新 SW 的 <code>activate</code> 清掉，只剩 <code>exia-&lt;新版本串&gt;</code> 两份。也就是说：<strong>只要页面被旧 SW 控制着，它手里就有一份上一版的 HTML 可以吐。</strong></p>
<p>旧版的 <code>networkFirst</code> 还带着一个 4 秒超时兜底——导航请求 4000ms 没回来就先取缓存顶上。这个分支在<a href="/p/sw-timeout-stale-html">刷新十次还是旧版</a>那篇里已经砍掉了，但它对老客户端依然有效：<strong>在旧 SW 被替换之前，旧逻辑一直在跑。</strong></p>
<p>浏览器对 SW 脚本的更新检查有节流，不催它可能拖很久。所以注册之后加一句：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">navigator.serviceWorker.<span class="tok-f">register</span>(<span class="tok-s">&#39;/sw.js&#39;</span>).<span class="tok-f">then</span>(<span class="tok-k">function</span> (r) {
  <span class="tok-k">if</span> (r &amp;&amp; <span class="tok-k">typeof</span> r.update === <span class="tok-s">&#39;function&#39;</span>) r.<span class="tok-f">update</span>().<span class="tok-k">catch</span>(<span class="tok-k">function</span> () {});
}).<span class="tok-k">catch</span>(<span class="tok-k">function</span> () {});</code></pre></div>
<p>脚本没变是 no-op，变了当场装新的，<code>activate</code> 顺手清掉旧版本那两份缓存。这一句把「等浏览器哪天想起来检查」变成「这次导航就检查」。</p>
<h2 id="四-真正的开关-一行-css-决定首页形态"><a class="h-anchor" href="#四-真正的开关-一行-css-决定首页形态">#</a>四、真正的开关：一行 CSS 决定首页形态</h2>
<p>这一节是本轮最有用的东西，也是我上一轮判错的地方。</p>
<p>我当时说「图2 的形态当前代码根本生成不出来，<code>postCard()</code> 只输出大封面卡」——<strong>错了</strong>。图2 那个 <code>01/02/03</code> 列表是首页的精选区，<code>src/index.js</code> 里一直有：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> PICKS = [<span class="tok-s">&#39;d1-no-such-table&#39;</span>, <span class="tok-s">&#39;oauth-device-flow&#39;</span>, <span class="tok-s">&#39;editor-markdown-xss&#39;</span>];

<span class="tok-k">function</span> <span class="tok-f">picksHtml</span>(list) {
  <span class="tok-k">const</span> rows = list.<span class="tok-f">map</span>((p, i) =&gt; `&lt;a <span class="tok-k">class</span>=<span class="tok-s">&quot;pick&quot;</span> href=<span class="tok-s">&quot;/p/${encodeURIComponent(p.slug)}&quot;</span>&gt;
      &lt;span <span class="tok-k">class</span>=<span class="tok-s">&quot;pick-n&quot;</span>&gt;${<span class="tok-f">String</span>(i + <span class="tok-n">1</span>).<span class="tok-f">padStart</span>(<span class="tok-n">2</span>, <span class="tok-s">&#39;0&#39;</span>)}&lt;/span&gt;
      &lt;span <span class="tok-k">class</span>=<span class="tok-s">&quot;pick-t&quot;</span>&gt;${<span class="tok-f">esc</span>(p.title)}…</code></pre></div>
<p>编号就是 <code>String(i + 1).padStart(2, &#39;0&#39;)</code>，所以是 <code>01</code> <code>02</code> <code>03</code>。图2 里第一条「01 D1 报错 no such table 排查实录」，对应的正是 <code>PICKS</code> 的第一个 slug。</p>
<p>它平时看不见，只因为 <code>src/style.css</code> 里有这一行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">:root[data-theme=<span class="tok-s">&quot;anzhiyu&quot;</span>] main.home .picks { display: none; }</code></pre></div>
<p><code>data-theme</code> 一旦丢掉或者被写成别的值，这条规则不匹配，精选区立刻显形；同时 <code>.post-card</code> 那一套网格样式也挂在主题选择器下，一起失效，卡片塌成一片。<strong>图2 = <code>.picks</code> 显形 + 卡片网格散架。</strong></p>
<p>这就把「降级态」变成了一个可观测的量：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">getComputedStyle</span>(document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;main.home .picks&#39;</span>)).display
<span class="tok-c">// &#39;none&#39;  → 正常</span>
<span class="tok-c">// &#39;block&#39; → 降级</span></code></pre></div>
<p>比截图比对硬得多，也不需要人眼判断配色。</p>
<h2 id="五-我的误判-以及它为什么危险"><a class="h-anchor" href="#五-我的误判-以及它为什么危险">#</a>五、我的误判，以及它为什么危险</h2>
<p>「当前代码生成不出来」这个判断错在哪：我只查了 <code>postCard()</code> 这一个函数，看到它不输出序号，就认为不存在这种形态。<strong>但页面是若干区块的组合，我只验了其中一个区块。</strong></p>
<p>危险在于它会把排查方向锁死：既然「代码生成不出」，那就只能是旧 HTML，于是我会一直往缓存方向使劲，而错过「这形态一直都在，只是被藏起来」这个更简单的解释。方向错两次之后我才改用笨办法——把线上首页的 DOM 摊开，<code>querySelectorAll(&#39;.post-list&#39;)</code> 打出来看它里面到底装了什么：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">[...document.<span class="tok-f">querySelectorAll</span>(<span class="tok-s">&#39;.post-list&#39;</span>)].<span class="tok-f">map</span>(e =&gt; ({
  tag: e.tagName, children: e.children.length,
  first: e.firstElementChild &amp;&amp; e.firstElementChild.className,
  snippet: e.textContent.<span class="tok-f">trim</span>().<span class="tok-f">slice</span>(<span class="tok-n">0</span>, <span class="tok-n">60</span>),
}))</code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">tag: DIV, children: 11, first: &#39;picks&#39;,
snippet: &#39;不知道从哪读起 01 D1 报错 no such table 排查实录…&#39;</code></pre></div>
<p>一秒钟就破了。<strong>以后判断「某形态是否可能由当前代码产生」，不要只查一个函数，要查真实 DOM。</strong></p>
<h2 id="六-修法与断言"><a class="h-anchor" href="#六-修法与断言">#</a>六、修法与断言</h2>
<p>三处改动：</p>
<div class="table-wrap"><table><thead><tr><th>层</th><th>改动</th><th>位置</th></tr></thead><tbody><tr><td>边缘</td><td><code>EDGE_SWR</code> 86400 → <strong>60</strong> 秒</td><td><code>src/cache.js</code></td></tr><tr><td>客户端</td><td>注册后显式 <code>r.update()</code></td><td><code>public/boot.js</code></td></tr><tr><td>观测</td><td>降级态两条 computed style 断言</td><td><code>scripts/check-css-baseline.mjs</code></td></tr></tbody></table></div>
<p>边缘那层收紧到 60 秒，只兜住回源那一瞬的延迟，不再让旧 HTML 活过一次部署。断言两层：源码读 <code>EDGE_SWR &lt;= 300</code>（且必须 &gt; 0，不许直接把兜底关掉），运行时读 <code>harden()</code> 输出头的 <code>stale-while-revalidate &lt;= 300</code>。</p>
<p>观测那两条进 <code>check:browser</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> theme = document.documentElement.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;data-theme&#39;</span>);
<span class="tok-k">const</span> picks = document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;main.home .picks&#39;</span>);
<span class="tok-c">// 断言：theme === &#39;anzhiyu&#39;</span>
<span class="tok-c">// 断言：picks 的 computed display === &#39;none&#39;</span></code></pre></div>
<p>改坏复验做了两次，因为这两条守的是不同东西：</p>
<ul><li>把 CSS 那条改成 <code>display: block</code> → 第二条红（<code>display（block）</code>），第一条还是绿；</li><li>把 <code>src/themeboot.js</code> 的注入改成 <code>d.setAttribute(&#39;data-theme&#39;, &#39;x&#39;)</code> → <strong>两条同时红，且 <code>.picks</code> 现场变成 <code>block</code></strong>。</li></ul>
<p>第二种改法等于在测试里把老板的图2 完整复现了一遍。这是我最想要的效果：<strong>降级态不再需要靠人眼从截图里认出来。</strong></p>
<h2 id="七-遗留"><a class="h-anchor" href="#七-遗留">#</a>七、遗留</h2>
<p>长期正解不是继续调缓存窗口，而是让主题白名单不由「随 HTML 一起缓存的名单」决定。现在 <code>THEME_BOOT</code> 内联在 HTML 里，白名单是那一份 HTML 构建时的快照——HTML 活得越久，白名单就越可能包含已下架的主题。</p>
<p>正确的做法是服务端下发一个与 CSS 版本绑定的当前主题常量，让「哪些主题合法」和「哪份 CSS 有效」永远同步。本轮只把窗口从一天收到一分钟止血，这一项还没做。</p>
<p>顺带记一个同类教训：这次排查里所有单点检查都是绿的——线上体检 143/0、干净浏览器截图全对、资源哈希正确、SW 脚本 <code>no-cache</code>。错的全在「只在特定路径下才走」的分支里，和<a href="/p/success-but-not-through">接口说成功、业务其实没通</a>那篇是同一种失败：<strong>断言绿不等于用户看到的是那份绿。</strong></p>', cover_body = '',
                 summary = '同一个 URL 两个形态：我这边是双列大封面卡，用户那边是 01/02/03 带序号的单列文字列表。成因三层叠一起——CF 边缘 `stale-while-revalidate=86400` 让旧 HTML 活一天；Service Worker 的 `pages` 缓存又存了第二份（旧版 `networkFirst` 带 4 秒超时兜底）；旧 HTML 内联的主题白名单把 `localStorage` 里已下架的主题 id 判成合法值，`data-theme` 写成没有 CSS 的皮肤，`:root[data-theme="anzhiyu"] main.home .picks{display:none}` 失效，精选区立刻显形。修法三处：`EDGE_SWR` 86400→60、注册后 `r.update()`、把降级态做成两条 computed style 断言。文末更正一处误判：那形态一直都在，不是「代码生成不出来」。', category = 'log',
                 published_at = '2027-04-10 01:00:00', updated_at = datetime('now')
  WHERE slug = 'stale-html-two-sources';

INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'stale-html-two-sources' AND t.name = 'cloudflare';
INSERT INTO tags (name) VALUES ('workers') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'stale-html-two-sources' AND t.name = 'workers';
INSERT INTO tags (name) VALUES ('cache') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'stale-html-two-sources' AND t.name = 'cache';
INSERT INTO tags (name) VALUES ('css') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'stale-html-two-sources' AND t.name = 'css';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('browser-check-port-collision', '11 组断言同时红：端口被别的工作区占了', '## 结论

改完 Service Worker 注册逻辑，跑 `npm run check:browser`，**11 组断言全红**，包括我一个字都没碰过的顶栏换行、搜索高亮、评论折叠、音乐球、聊天室。

第一反应是「改坏了」。但如果一个改动能把顶栏、搜索、评论同时搞崩，那它早就不是「一个改动」了。

真正的原因是端口：`check:browser` 默认起本地 Worker 在 `127.0.0.1:8788`，而这台机器上 8788 已经被**另一个工作区**的 `workerd` 占着，8899 被一个 `mock-upstream.mjs` 占着。测试脚本起不来自己的服务，断言就全跑到了别人的站上——那个站是 Hugo 构建的，`canonical` 写着 `blog-err.pages.dev`，样式表是 `/scss/style.min.982ea4cc….css`。

判据只有一条：**全组同时红，且红的组里包含未改动的功能 → 先查端口，别查代码。**

## 一、全红的样子

失败清单长这样：

```text
FAIL  Service Worker 注册成功      15s 内没 ready
FAIL  作用域覆盖全站
FAIL  脚本地址是 /sw.js
FAIL  已接管当前页（controller 存在）    controlled=undefined
FAIL  预缓存里有 style.css          共 0 条
FAIL  断网后仍能打开（命中缓存页）           net::ERR_INTERNET_DISCONNECTED
...
✗ 10 项 Service Worker 断言失败

失败 8 组：顶栏不换行 / 搜索高亮 / 空结果 / 评论 / 阅读百分比 /
         代码横滚 / CSS 基线 computed style / DOM 基线 / Pjax /
         音乐球 / 聊天室 / Service Worker
```

`check:browser` 一共 11 组，红了 8 组，其中 5 组报「跳过」或者内部崩溃。剩下的 computed style 基线的输出是这样的：

```text
[首页] http://127.0.0.1:8788/
pass  [P-016] body 背景不透明（rgb(245, 245, 250)）
FAIL  [P-016] h1 字号 16px ≥ 24px
FAIL  [P-016] --accent 有值（空）
FAIL  [P-016] 主样式表已加载（0 张）
```

`--accent` 是空、主样式表 0 张 —— **我的站上不可能出现这种情况**：整个 `style.css` 的第一段就是 `:root` 里的变量表，`--accent` 空意味着 CSS 压根没加载。而 `body` 背景又有值 `rgb(245, 245, 250)`，说明 CSS 加载了，只是不是我的那份。

## 二、为什么不怀疑端口

因为报错长得太像真问题。`Cannot read properties of null (reading ''querySelectorAll'')`、`Waiting failed: 15000ms exceeded` —— 这些都指向「选择器找不到元素」，第一反应自然是模板变了或者 DOM 结构不对。

而且 `check:browser` 前面几步是成功的：

```text
[1/3] 灌夹具 → 本地 D1
建表（schema.sql）…
🚣 33 commands executed successfully.
[2/3] 起 wrangler dev :8788
[3/3] 跑 11 组断言
```

`wrangler dev` 那行打出来了，看起来服务起来了。实际上它没能占用 8788（端口被占），但脚本没有检查这一条，接着就跑断言，连到了别人的服务。

这就是「流水线看起来成功了」的经典形态：每一步都打印了，没有一步验证「我起的服务真的是我的」。

## 三、证据：两个进程

`curl` 一下 8788 返回的是什么：

```bash
curl -s http://127.0.0.1:8788/ | head -c 400
```

```html
<!doctype html><html lang=zh-CN dir=ltr><head><meta charset=utf-8>
<meta name=description content="逆向分析、二进制与协议拆解、Cloudflare 部署和硬件折腾的实操笔记…">
<link rel=canonical href=https://blog-err.pages.dev/>
<link rel=stylesheet href=/scss/style.min.982ea4cc3157ddfa4510fa89835a3b2c469cf86ff4cc617a6b2deefa58e570ea.css>
...
<meta name=generator content="Hugo 0.171.2">
```

Hugo 0.171.2、`/scss/style.min…css`、`canonical` 指 `blog-err.pages.dev`。**这不是我的站。**

查端口归属：

```powershell
Get-NetTCPConnection -LocalPort 8788 -State Listen |
  Select-Object -ExpandProperty OwningProcess |
  ForEach-Object { Get-CimInstance Win32_Process -Filter "ProcessId=$_" }
```

```text
ProcessId   : 16672
Name        : workerd.exe
CommandLine : ...\2026-12-08-20-28-58\blog\comments\node_modules\@cloudflare\workerd-windows-64\bin\workerd.exe
              serve --binary --experimental --socket-addr=entry=127.0.0.1:8788 ...
```

另一个工作区（`2026-12-08-20-28-58/blog/comments`）的评论系统 dev server，一直挂着没关。

8899 同理，占用者是一个 `mock-upstream.mjs`。我尝试换到 8899 重跑，结果更隐蔽：`curl` 返回的不是 HTML，是

```json
{"method":"GET","pathname":"/","search":"","body":"","headers":{...}}
```

一个转发回显服务。断言拿到这个 JSON，于是 `document.querySelectorAll` 全是 `null`。

第三次换到 9123（先确认空闲），全绿：

```text
pass  Service Worker 注册成功
pass  建了带版本号的 exia- 缓存         exia-02a138fe-dc9b-4105-8e2f-a3b01a38
pass  预缓存里有 style.css          共 15 条
pass  断网后仍能打开（命中缓存页）           status=200 len=36927
全部通过
```

## 四、判据：全组同时红

这次排查值得固化的不是「用 9123」，而是一条判断顺序：

```text
1. 红的组里有没有我这次没改动过的功能？
   ├─ 有 → 极可能不是代码问题，先验证「测试连到的是不是自己的服务」
   └─ 没有 → 按正常怀疑链走
2. 快速验证：curl 首页，看 title / canonical / 样式表路径是不是自己的
   ├─ 不是 → 端口冲突或服务未启动，换端口重跑
   └─ 是   → 回来查代码
```

第 2 步的判据要选**只有自己站才有的东西**。`<title>` 不够（大家都有），`--accent` 变量、`/style.css?v=` 这种内容哈希链接、CSP nonce 才是自己的指纹。

我这轮选的是最省的一个：`curl -s http://127.0.0.1:PORT/ | grep -oE ''<link[^>]*stylesheet[^>]*>''`。看到 `/scss/style.min…` 就该停手了。

## 五、封住这个坑

`scripts/ci-browser.mjs` 本来就支持端口参数：

```js
const PORT = process.env.CI_PORT || ''8788'';
const BASE = process.env.BASE || `http://127.0.0.1:${PORT}`;
```

所以修法只有使用习惯加一条文档：**跑之前先挑一个确认空闲的端口**。

```bash
for p in 9123 9457 9678; do
  if ! netstat -ano | grep -q ":$p .*LISTENING"; then echo "空闲: $p"; break; fi
done
CI_PORT=9123 npm run check:browser
```

更彻底的方案是让脚本自己在启动后验一次指纹（比如 `curl` 自己的 `/style.css?v=` 是否 200），不匹配就直接报错退出，而不是继续跑 11 组。这个我没做——本轮只把判据写进 `PITFALLS.md` 和长期记忆，避免下次再花四十分钟。

## 六、为什么「假红」比真 bug 更贵

真 bug 至少方向是对的，假红会让你怀疑自己刚写的每一行。

这次我差点去改 `boot.js` 里那段 `controllerchange` 的 reload 判断——因为 SW 那 10 条断言红得太整齐，看着就像注册逻辑写错了。如果真改了，就会在一个本来就正确的逻辑上引入新问题，而且下次跑（换个端口）会全绿，等于**改坏了一次却没有任何测试告诉你**。

这和「假绿」是同一个问题的两面：假绿让你以为没问题，假红让你以为有大问题。两者都源于**判据的输入不是你以为的那个东西**——假绿常是空集当全集（一条断言都没跑，报告里写「全部通过」），这次是别人的服务当自己的服务（服务没起来，断言照样跑完）。

## 七、顺手留下的东西

同一轮里加了两条真正有价值的判据，跟端口无关，但都落在 `check:browser` 里：

```js
// scripts/check-css-baseline.mjs
const theme = document.documentElement.getAttribute(''data-theme'');
const picks = document.querySelector(''main.home .picks'');
// 断言 theme === ''anzhiyu''
// 断言 picks 的 computed display === ''none''
```

它们守的是[旧 HTML 从两个地方复活](/p/stale-html-two-sources)那个降级态：`data-theme` 一丢，`main.home .picks` 就从 `none` 变成 `block`，那条 `01/02/03` 文字列表当场显形。

改坏复验的时候正好撞上端口问题，第一条红被误判成「我的断言写错了」。这也算个提醒：**验证断言有效性的第一件事，是先确认它跑在正确的环境里。**
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>改完 Service Worker 注册逻辑，跑 <code>npm run check:browser</code>，<strong>11 组断言全红</strong>，包括我一个字都没碰过的顶栏换行、搜索高亮、评论折叠、音乐球、聊天室。</p>
<p>第一反应是「改坏了」。但如果一个改动能把顶栏、搜索、评论同时搞崩，那它早就不是「一个改动」了。</p>
<p>真正的原因是端口：<code>check:browser</code> 默认起本地 Worker 在 <code>127.0.0.1:8788</code>，而这台机器上 8788 已经被<strong>另一个工作区</strong>的 <code>workerd</code> 占着，8899 被一个 <code>mock-upstream.mjs</code> 占着。测试脚本起不来自己的服务，断言就全跑到了别人的站上——那个站是 Hugo 构建的，<code>canonical</code> 写着 <code>blog-err.pages.dev</code>，样式表是 <code>/scss/style.min.982ea4cc….css</code>。</p>
<p>判据只有一条：<strong>全组同时红，且红的组里包含未改动的功能 → 先查端口，别查代码。</strong></p>
<h2 id="一-全红的样子"><a class="h-anchor" href="#一-全红的样子">#</a>一、全红的样子</h2>
<p>失败清单长这样：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">FAIL  Service Worker 注册成功      15s 内没 ready
FAIL  作用域覆盖全站
FAIL  脚本地址是 /sw.js
FAIL  已接管当前页（controller 存在）    controlled=undefined
FAIL  预缓存里有 style.css          共 0 条
FAIL  断网后仍能打开（命中缓存页）           net::ERR_INTERNET_DISCONNECTED
...
✗ 10 项 Service Worker 断言失败

失败 8 组：顶栏不换行 / 搜索高亮 / 空结果 / 评论 / 阅读百分比 /
         代码横滚 / CSS 基线 computed style / DOM 基线 / Pjax /
         音乐球 / 聊天室 / Service Worker</code></pre></div>
<p><code>check:browser</code> 一共 11 组，红了 8 组，其中 5 组报「跳过」或者内部崩溃。剩下的 computed style 基线的输出是这样的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">[首页] http://127.0.0.1:8788/
pass  [P-016] body 背景不透明（rgb(245, 245, 250)）
FAIL  [P-016] h1 字号 16px ≥ 24px
FAIL  [P-016] --accent 有值（空）
FAIL  [P-016] 主样式表已加载（0 张）</code></pre></div>
<p><code>--accent</code> 是空、主样式表 0 张 —— <strong>我的站上不可能出现这种情况</strong>：整个 <code>style.css</code> 的第一段就是 <code>:root</code> 里的变量表，<code>--accent</code> 空意味着 CSS 压根没加载。而 <code>body</code> 背景又有值 <code>rgb(245, 245, 250)</code>，说明 CSS 加载了，只是不是我的那份。</p>
<h2 id="二-为什么不怀疑端口"><a class="h-anchor" href="#二-为什么不怀疑端口">#</a>二、为什么不怀疑端口</h2>
<p>因为报错长得太像真问题。<code>Cannot read properties of null (reading &#39;querySelectorAll&#39;)</code>、<code>Waiting failed: 15000ms exceeded</code> —— 这些都指向「选择器找不到元素」，第一反应自然是模板变了或者 DOM 结构不对。</p>
<p>而且 <code>check:browser</code> 前面几步是成功的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">[1/3] 灌夹具 → 本地 D1
建表（schema.sql）…
🚣 33 commands executed successfully.
[2/3] 起 wrangler dev :8788
[3/3] 跑 11 组断言</code></pre></div>
<p><code>wrangler dev</code> 那行打出来了，看起来服务起来了。实际上它没能占用 8788（端口被占），但脚本没有检查这一条，接着就跑断言，连到了别人的服务。</p>
<p>这就是「流水线看起来成功了」的经典形态：每一步都打印了，没有一步验证「我起的服务真的是我的」。</p>
<h2 id="三-证据-两个进程"><a class="h-anchor" href="#三-证据-两个进程">#</a>三、证据：两个进程</h2>
<p><code>curl</code> 一下 8788 返回的是什么：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s http:<span class="tok-c">//127.0.0.1:8788/ | head -c 400</span></code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">html</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-html">&lt;!doctype html&gt;&lt;html lang=zh-CN dir=ltr&gt;&lt;head&gt;&lt;meta charset=utf-<span class="tok-n">8</span>&gt;
&lt;meta name=description content=<span class="tok-s">&quot;逆向分析、二进制与协议拆解、Cloudflare 部署和硬件折腾的实操笔记…&quot;</span>&gt;
&lt;link rel=canonical href=https:<span class="tok-c">//blog-err.pages.dev/&gt;</span>
&lt;link rel=stylesheet href=/scss/style.min.<span class="tok-n">982ea4cc3157ddfa4510fa89835a3b2c469cf86ff4cc617a6b2deefa58e570ea.css</span>&gt;
...
&lt;meta name=generator content=<span class="tok-s">&quot;Hugo 0.171.2&quot;</span>&gt;</code></pre></div>
<p>Hugo 0.171.2、<code>/scss/style.min…css</code>、<code>canonical</code> 指 <code>blog-err.pages.dev</code>。<strong>这不是我的站。</strong></p>
<p>查端口归属：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">powershell</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-powershell">Get-NetTCPConnection -LocalPort <span class="tok-n">8788</span> -State Listen |
  Select-Object -ExpandProperty OwningProcess |
  ForEach-Object { Get-CimInstance Win32_Process -Filter <span class="tok-s">&quot;ProcessId=$_&quot;</span> }</code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">ProcessId   : 16672
Name        : workerd.exe
CommandLine : ...\2026-12-08-20-28-58\blog\comments\node_modules\@cloudflare\workerd-windows-64\bin\workerd.exe
              serve --binary --experimental --socket-addr=entry=127.0.0.1:8788 ...</code></pre></div>
<p>另一个工作区（<code>2026-12-08-20-28-58/blog/comments</code>）的评论系统 dev server，一直挂着没关。</p>
<p>8899 同理，占用者是一个 <code>mock-upstream.mjs</code>。我尝试换到 8899 重跑，结果更隐蔽：<code>curl</code> 返回的不是 HTML，是</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json">{<span class="tok-s">&quot;method&quot;</span>:<span class="tok-s">&quot;GET&quot;</span>,<span class="tok-s">&quot;pathname&quot;</span>:<span class="tok-s">&quot;/&quot;</span>,<span class="tok-s">&quot;search&quot;</span>:<span class="tok-s">&quot;&quot;</span>,<span class="tok-s">&quot;body&quot;</span>:<span class="tok-s">&quot;&quot;</span>,<span class="tok-s">&quot;headers&quot;</span>:{...}}</code></pre></div>
<p>一个转发回显服务。断言拿到这个 JSON，于是 <code>document.querySelectorAll</code> 全是 <code>null</code>。</p>
<p>第三次换到 9123（先确认空闲），全绿：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">pass  Service Worker 注册成功
pass  建了带版本号的 exia- 缓存         exia-02a138fe-dc9b-4105-8e2f-a3b01a38
pass  预缓存里有 style.css          共 15 条
pass  断网后仍能打开（命中缓存页）           status=200 len=36927
全部通过</code></pre></div>
<h2 id="四-判据-全组同时红"><a class="h-anchor" href="#四-判据-全组同时红">#</a>四、判据：全组同时红</h2>
<p>这次排查值得固化的不是「用 9123」，而是一条判断顺序：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">1. 红的组里有没有我这次没改动过的功能？
   ├─ 有 → 极可能不是代码问题，先验证「测试连到的是不是自己的服务」
   └─ 没有 → 按正常怀疑链走
2. 快速验证：curl 首页，看 title / canonical / 样式表路径是不是自己的
   ├─ 不是 → 端口冲突或服务未启动，换端口重跑
   └─ 是   → 回来查代码</code></pre></div>
<p>第 2 步的判据要选<strong>只有自己站才有的东西</strong>。<code>&lt;title&gt;</code> 不够（大家都有），<code>--accent</code> 变量、<code>/style.css?v=</code> 这种内容哈希链接、CSP nonce 才是自己的指纹。</p>
<p>我这轮选的是最省的一个：<code>curl -s http://127.0.0.1:PORT/ | grep -oE &#39;&lt;link[^&gt;]*stylesheet[^&gt;]*&gt;&#39;</code>。看到 <code>/scss/style.min…</code> 就该停手了。</p>
<h2 id="五-封住这个坑"><a class="h-anchor" href="#五-封住这个坑">#</a>五、封住这个坑</h2>
<p><code>scripts/ci-browser.mjs</code> 本来就支持端口参数：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> PORT = process.env.CI_PORT || <span class="tok-s">&#39;8788&#39;</span>;
<span class="tok-k">const</span> BASE = process.env.BASE || <span class="tok-s">`http://127.0.0.1:${PORT}`</span>;</code></pre></div>
<p>所以修法只有使用习惯加一条文档：<strong>跑之前先挑一个确认空闲的端口</strong>。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">for</span> p in <span class="tok-n">9123</span> <span class="tok-n">9457</span> <span class="tok-n">9678</span>; <span class="tok-k">do</span>
  <span class="tok-k">if</span> ! netstat -ano | <span class="tok-k">grep</span> -q <span class="tok-s">&quot;:$p .*LISTENING&quot;</span>; <span class="tok-k">then</span> <span class="tok-k">echo</span> <span class="tok-s">&quot;空闲: $p&quot;</span>; break; <span class="tok-k">fi</span>
<span class="tok-k">done</span>
CI_PORT=<span class="tok-n">9123</span> <span class="tok-k">npm</span> run check:browser</code></pre></div>
<p>更彻底的方案是让脚本自己在启动后验一次指纹（比如 <code>curl</code> 自己的 <code>/style.css?v=</code> 是否 200），不匹配就直接报错退出，而不是继续跑 11 组。这个我没做——本轮只把判据写进 <code>PITFALLS.md</code> 和长期记忆，避免下次再花四十分钟。</p>
<h2 id="六-为什么-假红-比真-bug-更贵"><a class="h-anchor" href="#六-为什么-假红-比真-bug-更贵">#</a>六、为什么「假红」比真 bug 更贵</h2>
<p>真 bug 至少方向是对的，假红会让你怀疑自己刚写的每一行。</p>
<p>这次我差点去改 <code>boot.js</code> 里那段 <code>controllerchange</code> 的 reload 判断——因为 SW 那 10 条断言红得太整齐，看着就像注册逻辑写错了。如果真改了，就会在一个本来就正确的逻辑上引入新问题，而且下次跑（换个端口）会全绿，等于<strong>改坏了一次却没有任何测试告诉你</strong>。</p>
<p>这和「假绿」是同一个问题的两面：假绿让你以为没问题，假红让你以为有大问题。两者都源于<strong>判据的输入不是你以为的那个东西</strong>——假绿常是空集当全集（一条断言都没跑，报告里写「全部通过」），这次是别人的服务当自己的服务（服务没起来，断言照样跑完）。</p>
<h2 id="七-顺手留下的东西"><a class="h-anchor" href="#七-顺手留下的东西">#</a>七、顺手留下的东西</h2>
<p>同一轮里加了两条真正有价值的判据，跟端口无关，但都落在 <code>check:browser</code> 里：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// scripts/check-css-baseline.mjs</span>
<span class="tok-k">const</span> theme = document.documentElement.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;data-theme&#39;</span>);
<span class="tok-k">const</span> picks = document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;main.home .picks&#39;</span>);
<span class="tok-c">// 断言 theme === &#39;anzhiyu&#39;</span>
<span class="tok-c">// 断言 picks 的 computed display === &#39;none&#39;</span></code></pre></div>
<p>它们守的是<a href="/p/stale-html-two-sources">旧 HTML 从两个地方复活</a>那个降级态：<code>data-theme</code> 一丢，<code>main.home .picks</code> 就从 <code>none</code> 变成 <code>block</code>，那条 <code>01/02/03</code> 文字列表当场显形。</p>
<p>改坏复验的时候正好撞上端口问题，第一条红被误判成「我的断言写错了」。这也算个提醒：<strong>验证断言有效性的第一件事，是先确认它跑在正确的环境里。</strong></p>', '', 'log', '改完 Service Worker 注册跑 `check:browser`，11 组红了 8 组，连一个字没碰过的顶栏、搜索、评论、音乐球一起红。原因是 8788 被另一个工作区的 `workerd` 占着、8899 被 `mock-upstream.mjs` 占着，`ci-browser.mjs` 打印了「起 wrangler dev」却没验证起没起来，断言全跑到别人的站上——那站是 Hugo 构建的，样式表 `/scss/style.min…css`，`--accent` 为空、主样式表 0 张。判据只有一条：全组同时红且含未改动功能 → 先 `curl` 首页验自己的指纹（内容哈希样式表 / CSP nonce），再查代码。换到空闲端口 9123 全绿。',
        '', 0, 0, 0, 1, '2027-04-14 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '11 组断言同时红：端口被别的工作区占了', content = '## 结论

改完 Service Worker 注册逻辑，跑 `npm run check:browser`，**11 组断言全红**，包括我一个字都没碰过的顶栏换行、搜索高亮、评论折叠、音乐球、聊天室。

第一反应是「改坏了」。但如果一个改动能把顶栏、搜索、评论同时搞崩，那它早就不是「一个改动」了。

真正的原因是端口：`check:browser` 默认起本地 Worker 在 `127.0.0.1:8788`，而这台机器上 8788 已经被**另一个工作区**的 `workerd` 占着，8899 被一个 `mock-upstream.mjs` 占着。测试脚本起不来自己的服务，断言就全跑到了别人的站上——那个站是 Hugo 构建的，`canonical` 写着 `blog-err.pages.dev`，样式表是 `/scss/style.min.982ea4cc….css`。

判据只有一条：**全组同时红，且红的组里包含未改动的功能 → 先查端口，别查代码。**

## 一、全红的样子

失败清单长这样：

```text
FAIL  Service Worker 注册成功      15s 内没 ready
FAIL  作用域覆盖全站
FAIL  脚本地址是 /sw.js
FAIL  已接管当前页（controller 存在）    controlled=undefined
FAIL  预缓存里有 style.css          共 0 条
FAIL  断网后仍能打开（命中缓存页）           net::ERR_INTERNET_DISCONNECTED
...
✗ 10 项 Service Worker 断言失败

失败 8 组：顶栏不换行 / 搜索高亮 / 空结果 / 评论 / 阅读百分比 /
         代码横滚 / CSS 基线 computed style / DOM 基线 / Pjax /
         音乐球 / 聊天室 / Service Worker
```

`check:browser` 一共 11 组，红了 8 组，其中 5 组报「跳过」或者内部崩溃。剩下的 computed style 基线的输出是这样的：

```text
[首页] http://127.0.0.1:8788/
pass  [P-016] body 背景不透明（rgb(245, 245, 250)）
FAIL  [P-016] h1 字号 16px ≥ 24px
FAIL  [P-016] --accent 有值（空）
FAIL  [P-016] 主样式表已加载（0 张）
```

`--accent` 是空、主样式表 0 张 —— **我的站上不可能出现这种情况**：整个 `style.css` 的第一段就是 `:root` 里的变量表，`--accent` 空意味着 CSS 压根没加载。而 `body` 背景又有值 `rgb(245, 245, 250)`，说明 CSS 加载了，只是不是我的那份。

## 二、为什么不怀疑端口

因为报错长得太像真问题。`Cannot read properties of null (reading ''querySelectorAll'')`、`Waiting failed: 15000ms exceeded` —— 这些都指向「选择器找不到元素」，第一反应自然是模板变了或者 DOM 结构不对。

而且 `check:browser` 前面几步是成功的：

```text
[1/3] 灌夹具 → 本地 D1
建表（schema.sql）…
🚣 33 commands executed successfully.
[2/3] 起 wrangler dev :8788
[3/3] 跑 11 组断言
```

`wrangler dev` 那行打出来了，看起来服务起来了。实际上它没能占用 8788（端口被占），但脚本没有检查这一条，接着就跑断言，连到了别人的服务。

这就是「流水线看起来成功了」的经典形态：每一步都打印了，没有一步验证「我起的服务真的是我的」。

## 三、证据：两个进程

`curl` 一下 8788 返回的是什么：

```bash
curl -s http://127.0.0.1:8788/ | head -c 400
```

```html
<!doctype html><html lang=zh-CN dir=ltr><head><meta charset=utf-8>
<meta name=description content="逆向分析、二进制与协议拆解、Cloudflare 部署和硬件折腾的实操笔记…">
<link rel=canonical href=https://blog-err.pages.dev/>
<link rel=stylesheet href=/scss/style.min.982ea4cc3157ddfa4510fa89835a3b2c469cf86ff4cc617a6b2deefa58e570ea.css>
...
<meta name=generator content="Hugo 0.171.2">
```

Hugo 0.171.2、`/scss/style.min…css`、`canonical` 指 `blog-err.pages.dev`。**这不是我的站。**

查端口归属：

```powershell
Get-NetTCPConnection -LocalPort 8788 -State Listen |
  Select-Object -ExpandProperty OwningProcess |
  ForEach-Object { Get-CimInstance Win32_Process -Filter "ProcessId=$_" }
```

```text
ProcessId   : 16672
Name        : workerd.exe
CommandLine : ...\2026-12-08-20-28-58\blog\comments\node_modules\@cloudflare\workerd-windows-64\bin\workerd.exe
              serve --binary --experimental --socket-addr=entry=127.0.0.1:8788 ...
```

另一个工作区（`2026-12-08-20-28-58/blog/comments`）的评论系统 dev server，一直挂着没关。

8899 同理，占用者是一个 `mock-upstream.mjs`。我尝试换到 8899 重跑，结果更隐蔽：`curl` 返回的不是 HTML，是

```json
{"method":"GET","pathname":"/","search":"","body":"","headers":{...}}
```

一个转发回显服务。断言拿到这个 JSON，于是 `document.querySelectorAll` 全是 `null`。

第三次换到 9123（先确认空闲），全绿：

```text
pass  Service Worker 注册成功
pass  建了带版本号的 exia- 缓存         exia-02a138fe-dc9b-4105-8e2f-a3b01a38
pass  预缓存里有 style.css          共 15 条
pass  断网后仍能打开（命中缓存页）           status=200 len=36927
全部通过
```

## 四、判据：全组同时红

这次排查值得固化的不是「用 9123」，而是一条判断顺序：

```text
1. 红的组里有没有我这次没改动过的功能？
   ├─ 有 → 极可能不是代码问题，先验证「测试连到的是不是自己的服务」
   └─ 没有 → 按正常怀疑链走
2. 快速验证：curl 首页，看 title / canonical / 样式表路径是不是自己的
   ├─ 不是 → 端口冲突或服务未启动，换端口重跑
   └─ 是   → 回来查代码
```

第 2 步的判据要选**只有自己站才有的东西**。`<title>` 不够（大家都有），`--accent` 变量、`/style.css?v=` 这种内容哈希链接、CSP nonce 才是自己的指纹。

我这轮选的是最省的一个：`curl -s http://127.0.0.1:PORT/ | grep -oE ''<link[^>]*stylesheet[^>]*>''`。看到 `/scss/style.min…` 就该停手了。

## 五、封住这个坑

`scripts/ci-browser.mjs` 本来就支持端口参数：

```js
const PORT = process.env.CI_PORT || ''8788'';
const BASE = process.env.BASE || `http://127.0.0.1:${PORT}`;
```

所以修法只有使用习惯加一条文档：**跑之前先挑一个确认空闲的端口**。

```bash
for p in 9123 9457 9678; do
  if ! netstat -ano | grep -q ":$p .*LISTENING"; then echo "空闲: $p"; break; fi
done
CI_PORT=9123 npm run check:browser
```

更彻底的方案是让脚本自己在启动后验一次指纹（比如 `curl` 自己的 `/style.css?v=` 是否 200），不匹配就直接报错退出，而不是继续跑 11 组。这个我没做——本轮只把判据写进 `PITFALLS.md` 和长期记忆，避免下次再花四十分钟。

## 六、为什么「假红」比真 bug 更贵

真 bug 至少方向是对的，假红会让你怀疑自己刚写的每一行。

这次我差点去改 `boot.js` 里那段 `controllerchange` 的 reload 判断——因为 SW 那 10 条断言红得太整齐，看着就像注册逻辑写错了。如果真改了，就会在一个本来就正确的逻辑上引入新问题，而且下次跑（换个端口）会全绿，等于**改坏了一次却没有任何测试告诉你**。

这和「假绿」是同一个问题的两面：假绿让你以为没问题，假红让你以为有大问题。两者都源于**判据的输入不是你以为的那个东西**——假绿常是空集当全集（一条断言都没跑，报告里写「全部通过」），这次是别人的服务当自己的服务（服务没起来，断言照样跑完）。

## 七、顺手留下的东西

同一轮里加了两条真正有价值的判据，跟端口无关，但都落在 `check:browser` 里：

```js
// scripts/check-css-baseline.mjs
const theme = document.documentElement.getAttribute(''data-theme'');
const picks = document.querySelector(''main.home .picks'');
// 断言 theme === ''anzhiyu''
// 断言 picks 的 computed display === ''none''
```

它们守的是[旧 HTML 从两个地方复活](/p/stale-html-two-sources)那个降级态：`data-theme` 一丢，`main.home .picks` 就从 `none` 变成 `block`，那条 `01/02/03` 文字列表当场显形。

改坏复验的时候正好撞上端口问题，第一条红被误判成「我的断言写错了」。这也算个提醒：**验证断言有效性的第一件事，是先确认它跑在正确的环境里。**
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>改完 Service Worker 注册逻辑，跑 <code>npm run check:browser</code>，<strong>11 组断言全红</strong>，包括我一个字都没碰过的顶栏换行、搜索高亮、评论折叠、音乐球、聊天室。</p>
<p>第一反应是「改坏了」。但如果一个改动能把顶栏、搜索、评论同时搞崩，那它早就不是「一个改动」了。</p>
<p>真正的原因是端口：<code>check:browser</code> 默认起本地 Worker 在 <code>127.0.0.1:8788</code>，而这台机器上 8788 已经被<strong>另一个工作区</strong>的 <code>workerd</code> 占着，8899 被一个 <code>mock-upstream.mjs</code> 占着。测试脚本起不来自己的服务，断言就全跑到了别人的站上——那个站是 Hugo 构建的，<code>canonical</code> 写着 <code>blog-err.pages.dev</code>，样式表是 <code>/scss/style.min.982ea4cc….css</code>。</p>
<p>判据只有一条：<strong>全组同时红，且红的组里包含未改动的功能 → 先查端口，别查代码。</strong></p>
<h2 id="一-全红的样子"><a class="h-anchor" href="#一-全红的样子">#</a>一、全红的样子</h2>
<p>失败清单长这样：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">FAIL  Service Worker 注册成功      15s 内没 ready
FAIL  作用域覆盖全站
FAIL  脚本地址是 /sw.js
FAIL  已接管当前页（controller 存在）    controlled=undefined
FAIL  预缓存里有 style.css          共 0 条
FAIL  断网后仍能打开（命中缓存页）           net::ERR_INTERNET_DISCONNECTED
...
✗ 10 项 Service Worker 断言失败

失败 8 组：顶栏不换行 / 搜索高亮 / 空结果 / 评论 / 阅读百分比 /
         代码横滚 / CSS 基线 computed style / DOM 基线 / Pjax /
         音乐球 / 聊天室 / Service Worker</code></pre></div>
<p><code>check:browser</code> 一共 11 组，红了 8 组，其中 5 组报「跳过」或者内部崩溃。剩下的 computed style 基线的输出是这样的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">[首页] http://127.0.0.1:8788/
pass  [P-016] body 背景不透明（rgb(245, 245, 250)）
FAIL  [P-016] h1 字号 16px ≥ 24px
FAIL  [P-016] --accent 有值（空）
FAIL  [P-016] 主样式表已加载（0 张）</code></pre></div>
<p><code>--accent</code> 是空、主样式表 0 张 —— <strong>我的站上不可能出现这种情况</strong>：整个 <code>style.css</code> 的第一段就是 <code>:root</code> 里的变量表，<code>--accent</code> 空意味着 CSS 压根没加载。而 <code>body</code> 背景又有值 <code>rgb(245, 245, 250)</code>，说明 CSS 加载了，只是不是我的那份。</p>
<h2 id="二-为什么不怀疑端口"><a class="h-anchor" href="#二-为什么不怀疑端口">#</a>二、为什么不怀疑端口</h2>
<p>因为报错长得太像真问题。<code>Cannot read properties of null (reading &#39;querySelectorAll&#39;)</code>、<code>Waiting failed: 15000ms exceeded</code> —— 这些都指向「选择器找不到元素」，第一反应自然是模板变了或者 DOM 结构不对。</p>
<p>而且 <code>check:browser</code> 前面几步是成功的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">[1/3] 灌夹具 → 本地 D1
建表（schema.sql）…
🚣 33 commands executed successfully.
[2/3] 起 wrangler dev :8788
[3/3] 跑 11 组断言</code></pre></div>
<p><code>wrangler dev</code> 那行打出来了，看起来服务起来了。实际上它没能占用 8788（端口被占），但脚本没有检查这一条，接着就跑断言，连到了别人的服务。</p>
<p>这就是「流水线看起来成功了」的经典形态：每一步都打印了，没有一步验证「我起的服务真的是我的」。</p>
<h2 id="三-证据-两个进程"><a class="h-anchor" href="#三-证据-两个进程">#</a>三、证据：两个进程</h2>
<p><code>curl</code> 一下 8788 返回的是什么：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s http:<span class="tok-c">//127.0.0.1:8788/ | head -c 400</span></code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">html</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-html">&lt;!doctype html&gt;&lt;html lang=zh-CN dir=ltr&gt;&lt;head&gt;&lt;meta charset=utf-<span class="tok-n">8</span>&gt;
&lt;meta name=description content=<span class="tok-s">&quot;逆向分析、二进制与协议拆解、Cloudflare 部署和硬件折腾的实操笔记…&quot;</span>&gt;
&lt;link rel=canonical href=https:<span class="tok-c">//blog-err.pages.dev/&gt;</span>
&lt;link rel=stylesheet href=/scss/style.min.<span class="tok-n">982ea4cc3157ddfa4510fa89835a3b2c469cf86ff4cc617a6b2deefa58e570ea.css</span>&gt;
...
&lt;meta name=generator content=<span class="tok-s">&quot;Hugo 0.171.2&quot;</span>&gt;</code></pre></div>
<p>Hugo 0.171.2、<code>/scss/style.min…css</code>、<code>canonical</code> 指 <code>blog-err.pages.dev</code>。<strong>这不是我的站。</strong></p>
<p>查端口归属：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">powershell</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-powershell">Get-NetTCPConnection -LocalPort <span class="tok-n">8788</span> -State Listen |
  Select-Object -ExpandProperty OwningProcess |
  ForEach-Object { Get-CimInstance Win32_Process -Filter <span class="tok-s">&quot;ProcessId=$_&quot;</span> }</code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">ProcessId   : 16672
Name        : workerd.exe
CommandLine : ...\2026-12-08-20-28-58\blog\comments\node_modules\@cloudflare\workerd-windows-64\bin\workerd.exe
              serve --binary --experimental --socket-addr=entry=127.0.0.1:8788 ...</code></pre></div>
<p>另一个工作区（<code>2026-12-08-20-28-58/blog/comments</code>）的评论系统 dev server，一直挂着没关。</p>
<p>8899 同理，占用者是一个 <code>mock-upstream.mjs</code>。我尝试换到 8899 重跑，结果更隐蔽：<code>curl</code> 返回的不是 HTML，是</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json">{<span class="tok-s">&quot;method&quot;</span>:<span class="tok-s">&quot;GET&quot;</span>,<span class="tok-s">&quot;pathname&quot;</span>:<span class="tok-s">&quot;/&quot;</span>,<span class="tok-s">&quot;search&quot;</span>:<span class="tok-s">&quot;&quot;</span>,<span class="tok-s">&quot;body&quot;</span>:<span class="tok-s">&quot;&quot;</span>,<span class="tok-s">&quot;headers&quot;</span>:{...}}</code></pre></div>
<p>一个转发回显服务。断言拿到这个 JSON，于是 <code>document.querySelectorAll</code> 全是 <code>null</code>。</p>
<p>第三次换到 9123（先确认空闲），全绿：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">pass  Service Worker 注册成功
pass  建了带版本号的 exia- 缓存         exia-02a138fe-dc9b-4105-8e2f-a3b01a38
pass  预缓存里有 style.css          共 15 条
pass  断网后仍能打开（命中缓存页）           status=200 len=36927
全部通过</code></pre></div>
<h2 id="四-判据-全组同时红"><a class="h-anchor" href="#四-判据-全组同时红">#</a>四、判据：全组同时红</h2>
<p>这次排查值得固化的不是「用 9123」，而是一条判断顺序：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">1. 红的组里有没有我这次没改动过的功能？
   ├─ 有 → 极可能不是代码问题，先验证「测试连到的是不是自己的服务」
   └─ 没有 → 按正常怀疑链走
2. 快速验证：curl 首页，看 title / canonical / 样式表路径是不是自己的
   ├─ 不是 → 端口冲突或服务未启动，换端口重跑
   └─ 是   → 回来查代码</code></pre></div>
<p>第 2 步的判据要选<strong>只有自己站才有的东西</strong>。<code>&lt;title&gt;</code> 不够（大家都有），<code>--accent</code> 变量、<code>/style.css?v=</code> 这种内容哈希链接、CSP nonce 才是自己的指纹。</p>
<p>我这轮选的是最省的一个：<code>curl -s http://127.0.0.1:PORT/ | grep -oE &#39;&lt;link[^&gt;]*stylesheet[^&gt;]*&gt;&#39;</code>。看到 <code>/scss/style.min…</code> 就该停手了。</p>
<h2 id="五-封住这个坑"><a class="h-anchor" href="#五-封住这个坑">#</a>五、封住这个坑</h2>
<p><code>scripts/ci-browser.mjs</code> 本来就支持端口参数：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> PORT = process.env.CI_PORT || <span class="tok-s">&#39;8788&#39;</span>;
<span class="tok-k">const</span> BASE = process.env.BASE || <span class="tok-s">`http://127.0.0.1:${PORT}`</span>;</code></pre></div>
<p>所以修法只有使用习惯加一条文档：<strong>跑之前先挑一个确认空闲的端口</strong>。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">for</span> p in <span class="tok-n">9123</span> <span class="tok-n">9457</span> <span class="tok-n">9678</span>; <span class="tok-k">do</span>
  <span class="tok-k">if</span> ! netstat -ano | <span class="tok-k">grep</span> -q <span class="tok-s">&quot;:$p .*LISTENING&quot;</span>; <span class="tok-k">then</span> <span class="tok-k">echo</span> <span class="tok-s">&quot;空闲: $p&quot;</span>; break; <span class="tok-k">fi</span>
<span class="tok-k">done</span>
CI_PORT=<span class="tok-n">9123</span> <span class="tok-k">npm</span> run check:browser</code></pre></div>
<p>更彻底的方案是让脚本自己在启动后验一次指纹（比如 <code>curl</code> 自己的 <code>/style.css?v=</code> 是否 200），不匹配就直接报错退出，而不是继续跑 11 组。这个我没做——本轮只把判据写进 <code>PITFALLS.md</code> 和长期记忆，避免下次再花四十分钟。</p>
<h2 id="六-为什么-假红-比真-bug-更贵"><a class="h-anchor" href="#六-为什么-假红-比真-bug-更贵">#</a>六、为什么「假红」比真 bug 更贵</h2>
<p>真 bug 至少方向是对的，假红会让你怀疑自己刚写的每一行。</p>
<p>这次我差点去改 <code>boot.js</code> 里那段 <code>controllerchange</code> 的 reload 判断——因为 SW 那 10 条断言红得太整齐，看着就像注册逻辑写错了。如果真改了，就会在一个本来就正确的逻辑上引入新问题，而且下次跑（换个端口）会全绿，等于<strong>改坏了一次却没有任何测试告诉你</strong>。</p>
<p>这和「假绿」是同一个问题的两面：假绿让你以为没问题，假红让你以为有大问题。两者都源于<strong>判据的输入不是你以为的那个东西</strong>——假绿常是空集当全集（一条断言都没跑，报告里写「全部通过」），这次是别人的服务当自己的服务（服务没起来，断言照样跑完）。</p>
<h2 id="七-顺手留下的东西"><a class="h-anchor" href="#七-顺手留下的东西">#</a>七、顺手留下的东西</h2>
<p>同一轮里加了两条真正有价值的判据，跟端口无关，但都落在 <code>check:browser</code> 里：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// scripts/check-css-baseline.mjs</span>
<span class="tok-k">const</span> theme = document.documentElement.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;data-theme&#39;</span>);
<span class="tok-k">const</span> picks = document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;main.home .picks&#39;</span>);
<span class="tok-c">// 断言 theme === &#39;anzhiyu&#39;</span>
<span class="tok-c">// 断言 picks 的 computed display === &#39;none&#39;</span></code></pre></div>
<p>它们守的是<a href="/p/stale-html-two-sources">旧 HTML 从两个地方复活</a>那个降级态：<code>data-theme</code> 一丢，<code>main.home .picks</code> 就从 <code>none</code> 变成 <code>block</code>，那条 <code>01/02/03</code> 文字列表当场显形。</p>
<p>改坏复验的时候正好撞上端口问题，第一条红被误判成「我的断言写错了」。这也算个提醒：<strong>验证断言有效性的第一件事，是先确认它跑在正确的环境里。</strong></p>', cover_body = '',
                 summary = '改完 Service Worker 注册跑 `check:browser`，11 组红了 8 组，连一个字没碰过的顶栏、搜索、评论、音乐球一起红。原因是 8788 被另一个工作区的 `workerd` 占着、8899 被 `mock-upstream.mjs` 占着，`ci-browser.mjs` 打印了「起 wrangler dev」却没验证起没起来，断言全跑到别人的站上——那站是 Hugo 构建的，样式表 `/scss/style.min…css`，`--accent` 为空、主样式表 0 张。判据只有一条：全组同时红且含未改动功能 → 先 `curl` 首页验自己的指纹（内容哈希样式表 / CSP nonce），再查代码。换到空闲端口 9123 全绿。', category = 'log',
                 published_at = '2027-04-14 01:00:00', updated_at = datetime('now')
  WHERE slug = 'browser-check-port-collision';

INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'browser-check-port-collision' AND t.name = 'testing';
INSERT INTO tags (name) VALUES ('puppeteer') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'browser-check-port-collision' AND t.name = 'puppeteer';
INSERT INTO tags (name) VALUES ('ci') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'browser-check-port-collision' AND t.name = 'ci';
INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'browser-check-port-collision' AND t.name = 'cloudflare';
