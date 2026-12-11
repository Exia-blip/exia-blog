-- 由 scripts/seed-74-75.mjs 生成，勿手改
-- 第 74~75 篇：每周两篇（周六 / 周三 09:00 北京时间 = 01:00 UTC），重放幂等
-- INSERT 带 html_content / cover_body：与 src/api.js 新建路径同口径

INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('admin-bare-css-stale', '登录后还是旧版样式：后台页那条没带版本号的 /style.css', '## 结论

登录后进后台，看到的还是部署前的旧样式——不是主题选错，也不是 Service Worker 把整站缓存了。后台页引用的是一条**没带版本号的 `/style.css`**，而前台引用的是 `/style.css?v=e2bc8400a8`。同一个文件，两条 URL，两套缓存策略：前台那条是一年 `immutable`，改版就换哈希；后台那条是 `max-age=300, stale-while-revalidate=3600`，五分钟内浏览器和边缘都还可能吐旧副本。

修法是把后台与统计页的样式表链接统一走一个带内容哈希的 helper `styleCssLink()`，输出 `?v=<hash>` 并同源挂 `integrity`。顺手拆掉了 helper 里那条「缺哈希就退回裸链接」的兜底——那等于把要防的坑留在了代码里。最终线上后台/统计页 13 处引用全部版本化，`npm test` 与 `check:browser` 全绿，部署后线上体检 146 项通过 0 失败，发版 v1.2.13。

## 一、现象与第一次误判

老板的原话是「为什么登录后又回到上一个版本风格乱」。第一反应是主题配置：登录态可能把 `data-theme` 写成了旧值，或者 `localStorage` 里存了旧的明暗档。

先查这条线。主题来源在 `src/themeboot.js`，回退链是 `t=pv||t||g.theme||''paper''`。我一度怀疑静态页注入 `themeBootTag()` 时没带 defaults，`g.theme` 是 undefined，会落到硬编码的 `''paper''`——那是一套早就下架的主题。实测线上 `/login` 与 `/` 的 `__THEME_DEFAULT__` 都是 `anzhiyu`，这条成立不了。

第二个怀疑是 Service Worker 按 URL 缓存，裸链接和带版本号的链接互相污染。查下来 CACHE 键是完整 URL，两条是独立条目，不会串。

方向错了两次之后改成笨办法：把线上每个页面的 `<link rel="stylesheet">` 全抓出来对。差异一眼就出来了。

| 页面 | 样式表引用 | 响应头 |
|---|---|---|
| 首页 / 文章页 | `/style.css?v=e2bc8400a8` | `public, max-age=31536000, immutable` |
| 后台 13 页 + 统计页 | `/style.css` | `public, max-age=300, stale-while-revalidate=3600` |

前台之所以一直是对的，是因为模板里有 `<!--THEME-->` 占位，`injectTheme()` 会调 `stampAssets()` 给资源挂内容哈希。后台是 `html()` 直接拼出来的字符串，没有那个占位，`injectTheme` 提前 return，绕过 `stampAssets`——所以永远拿到裸路径。

## 二、为什么是「登录后」才出现

这条时间线能对上现象：浏览器在部署前访问过裸 `/style.css`，把它连同旧副本存进了缓存。`stale-while-revalidate` 的语义是「先给旧的，后台再去拉新的」——于是刷新之后第一屏仍然是旧样式。等后台更新完再刷一次会变好，但如果部署紧接着发生，或者 SW 也存了一份，就会连续多次看到旧版。之前写[三层缓存怎么排](/p/three-layer-cache)时记过一条：Cloudflare 会把边缘缓存改写成远长于预期的窗口，那次是 4 小时，这次是 5 分钟加 SWR——数字不同，机制一样，**只要 URL 没变，旧副本就有活路**。

前台不受影响的原因是 URL 本身变了：内容哈希从旧值变成 `e2bc8400a8`，对浏览器来说是一个从未访问过的新 URL，没有旧缓存可命中，直接回源拿新文件。这就是内容寻址最值钱的地方——**缓存失效不需要等 TTL，改内容就是改 URL**。

顺带量了一下两条 URL 的真实响应头，确认不是推测：

```bash
curl -sI https://exia.de5.net/style.css | grep -i cache-control
curl -sI ''https://exia.de5.net/style.css?v=e2bc8400a8'' | grep -i cache-control
```

```text
Cache-Control: public, max-age=300, stale-while-revalidate=3600
Cache-Control: public, max-age=31536000, immutable
```

## 三、修法：一个 helper 覆盖所有直出页

在 `src/admin-ui.js` 加一个 helper，哈希和 integrity 都从 `src/assets.gen.js` 的 `ASSET_HASH` 取，同源生成，不会错位：

```js
import { ASSET_HASH } from ''./assets.gen.js'';

export function styleCssLink() {
  const h = ASSET_HASH[''style.css''];
  if (!h) throw new Error(''ASSET_HASH["style.css"] 缺失：先跑 npm run build:sri'');
  return `<link rel="stylesheet" href="/style.css?v=${h.v}" integrity="${h.i}">`;
}
```

后台的接口是 `renderAdminShell()`，dashboard、审核、列表、设置等 13 个页面共用它，所以改一处就全覆盖。统计页 `src/stats.js` 是另一条直出路径，单独改一处。两处都把裸 `<link>` 换成 `${styleCssLink()}`。

实测输出与前台完全一致：

```text
<link rel="stylesheet" href="/style.css?v=e2bc8400a8" integrity="sha384-u71AvBkysg63xcERbOMcG1dzSMDAfChSWoaZof+oy+3c/Xw1HQuhVnC0xV3wds6B">
```

全局搜过一遍残留：`src/` 里剩下的两处裸 `/style.css` 在 `src/index.js`，都在 `<!--THEME-->` 模板里，经过 `stampAssets` 改写，安全。 `public/*.html` 全部带 `<!--THEME-->` 占位，没有漏网的静态页。

## 四、兜底分支比裸链接更糟

初版 helper 写的是三元表达式：有哈希就输出版本化链接，没有就退回裸 `<link>`。看着是「稳妥降级」，实际是把这条规则要防的坑原样留在了代码里——`build:sri` 没跑过的时候，页面不会报错，只是静默退回 300 秒缓存，人还以为部署生效了。

改成缺哈希直接抛错。这个错误会在部署前的闸门里先炸开，不会漏到线上。缓存策略这类东西，宁可让构建失败，也不要让线上悄悄回到旧行为。这和[接口说成功、业务其实没通](/p/success-but-not-through)里那三种静默失败是同一类：表面返回一个看似合理的值，实际关键分支没干活，人还以为成了。区别只是那篇讲接口，这篇讲构建产物。

顺带说一下为什么 integrity 必须从同一个 `ASSET_HASH` 里取，而不是另算一遍：SRI 的哈希必须与 URL 里的 `?v=` 指向同一份内容。两处若来自不同构建产物，会出现「URL 是新的、integrity 是旧的」——浏览器照样拒绝加载，症状和这次一模一样。同源取值把这个错位从根上排掉了。之前 CI 被 CRLF 换行戳红过一次，本质也是「产物在两条路径上不一致」，只是那次比的是字节换行符。

## 五、验真：先弄坏再看红

新断言写在 `scripts/test-admin-ui.mjs` 第 ⑨ 条，守三件事：helper 存在、后台壳与统计页都用它、产出同时带 `?v=` 与 `integrity`。收紧后又加了两条反例——两个文件里出现任何裸 `/style.css` 都判红，包括兜底分支；以及缺哈希必须抛错。

按项目规矩做反向验证：把 `throw` 那行临时改回裸链接兜底，断言立刻抛 `AssertionError`，红；还原后 11 条全绿。

然后跑全链路：

| 检查 | 结果 |
|---|---|
| `node scripts/test-admin-ui.mjs` | 11 通过 |
| `npm test` | EXIT 0 |
| `npm run check:browser` | 全绿 |
| 部署前 `check:live` 基线 | 146 通过 / 0 失败 |
| 部署后 `check:live` | 146 通过 / 0 失败 |
| 线上 `/admin`、`/admin/stats` | 302 → `/login?next=...`（鉴权正常） |

线上 Version ID `e3c90317-3aaa-4730-9f71-2c26cb3b348e`，asset `mxhsjiif`。发版 v1.2.13。

## 怎么自己验一遍

1. 打开后台任意页（如 `/admin`），开发者工具里看 `<link rel="stylesheet">`，必须带 `?v=` 和 `integrity`，不能是裸 `/style.css`。
2. `curl -sI ''https://你的域名/style.css?v=<hash>'' | grep -i cache-control`，应当是 `max-age=31536000, immutable`。
3. 改一次 CSS 后按 `build:sri → 部署` 的顺序走，确认页面上的 `?v=` 跟着变；没变说明 SRI 清单没重建。
4. 跑 `node scripts/test-admin-ui.mjs`，确认第 ⑨ 条通过；把 helper 里的 `throw` 临时换成裸链接兜底应当报错，还原后恢复。
5. 删掉 `ASSET_HASH[''style.css'']` 模拟构建缺项，确认页面直接抛错而不是静默降级。

标签：#cloudflare #workers #css #cache
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>登录后进后台，看到的还是部署前的旧样式——不是主题选错，也不是 Service Worker 把整站缓存了。后台页引用的是一条<strong>没带版本号的 <code>/style.css</code></strong>，而前台引用的是 <code>/style.css?v=e2bc8400a8</code>。同一个文件，两条 URL，两套缓存策略：前台那条是一年 <code>immutable</code>，改版就换哈希；后台那条是 <code>max-age=300, stale-while-revalidate=3600</code>，五分钟内浏览器和边缘都还可能吐旧副本。</p>
<p>修法是把后台与统计页的样式表链接统一走一个带内容哈希的 helper <code>styleCssLink()</code>，输出 <code>?v=&lt;hash&gt;</code> 并同源挂 <code>integrity</code>。顺手拆掉了 helper 里那条「缺哈希就退回裸链接」的兜底——那等于把要防的坑留在了代码里。最终线上后台/统计页 13 处引用全部版本化，<code>npm test</code> 与 <code>check:browser</code> 全绿，部署后线上体检 146 项通过 0 失败，发版 v1.2.13。</p>
<h2 id="一-现象与第一次误判"><a class="h-anchor" href="#一-现象与第一次误判">#</a>一、现象与第一次误判</h2>
<p>老板的原话是「为什么登录后又回到上一个版本风格乱」。第一反应是主题配置：登录态可能把 <code>data-theme</code> 写成了旧值，或者 <code>localStorage</code> 里存了旧的明暗档。</p>
<p>先查这条线。主题来源在 <code>src/themeboot.js</code>，回退链是 <code>t=pv||t||g.theme||&#39;paper&#39;</code>。我一度怀疑静态页注入 <code>themeBootTag()</code> 时没带 defaults，<code>g.theme</code> 是 undefined，会落到硬编码的 <code>&#39;paper&#39;</code>——那是一套早就下架的主题。实测线上 <code>/login</code> 与 <code>/</code> 的 <code>__THEME_DEFAULT__</code> 都是 <code>anzhiyu</code>，这条成立不了。</p>
<p>第二个怀疑是 Service Worker 按 URL 缓存，裸链接和带版本号的链接互相污染。查下来 CACHE 键是完整 URL，两条是独立条目，不会串。</p>
<p>方向错了两次之后改成笨办法：把线上每个页面的 <code>&lt;link rel=&quot;stylesheet&quot;&gt;</code> 全抓出来对。差异一眼就出来了。</p>
<div class="table-wrap"><table><thead><tr><th>页面</th><th>样式表引用</th><th>响应头</th></tr></thead><tbody><tr><td>首页 / 文章页</td><td><code>/style.css?v=e2bc8400a8</code></td><td><code>public, max-age=31536000, immutable</code></td></tr><tr><td>后台 13 页 + 统计页</td><td><code>/style.css</code></td><td><code>public, max-age=300, stale-while-revalidate=3600</code></td></tr></tbody></table></div>
<p>前台之所以一直是对的，是因为模板里有 <code>&lt;!--THEME--&gt;</code> 占位，<code>injectTheme()</code> 会调 <code>stampAssets()</code> 给资源挂内容哈希。后台是 <code>html()</code> 直接拼出来的字符串，没有那个占位，<code>injectTheme</code> 提前 return，绕过 <code>stampAssets</code>——所以永远拿到裸路径。</p>
<h2 id="二-为什么是-登录后-才出现"><a class="h-anchor" href="#二-为什么是-登录后-才出现">#</a>二、为什么是「登录后」才出现</h2>
<p>这条时间线能对上现象：浏览器在部署前访问过裸 <code>/style.css</code>，把它连同旧副本存进了缓存。<code>stale-while-revalidate</code> 的语义是「先给旧的，后台再去拉新的」——于是刷新之后第一屏仍然是旧样式。等后台更新完再刷一次会变好，但如果部署紧接着发生，或者 SW 也存了一份，就会连续多次看到旧版。之前写<a href="/p/three-layer-cache">三层缓存怎么排</a>时记过一条：Cloudflare 会把边缘缓存改写成远长于预期的窗口，那次是 4 小时，这次是 5 分钟加 SWR——数字不同，机制一样，<strong>只要 URL 没变，旧副本就有活路</strong>。</p>
<p>前台不受影响的原因是 URL 本身变了：内容哈希从旧值变成 <code>e2bc8400a8</code>，对浏览器来说是一个从未访问过的新 URL，没有旧缓存可命中，直接回源拿新文件。这就是内容寻址最值钱的地方——<strong>缓存失效不需要等 TTL，改内容就是改 URL</strong>。</p>
<p>顺带量了一下两条 URL 的真实响应头，确认不是推测：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -sI https:<span class="tok-c">//exia.de5.net/style.css | grep -i cache-control</span>
<span class="tok-k">curl</span> -sI <span class="tok-s">&#39;https://exia.de5.net/style.css?v=e2bc8400a8&#39;</span> | <span class="tok-k">grep</span> -i cache-control</code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">Cache-Control: public, max-age=300, stale-while-revalidate=3600
Cache-Control: public, max-age=31536000, immutable</code></pre></div>
<h2 id="三-修法-一个-helper-覆盖所有直出页"><a class="h-anchor" href="#三-修法-一个-helper-覆盖所有直出页">#</a>三、修法：一个 helper 覆盖所有直出页</h2>
<p>在 <code>src/admin-ui.js</code> 加一个 helper，哈希和 integrity 都从 <code>src/assets.gen.js</code> 的 <code>ASSET_HASH</code> 取，同源生成，不会错位：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">import</span> { ASSET_HASH } <span class="tok-k">from</span> <span class="tok-s">&#39;./assets.gen.js&#39;</span>;

<span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">styleCssLink</span>() {
  <span class="tok-k">const</span> h = ASSET_HASH[<span class="tok-s">&#39;style.css&#39;</span>];
  <span class="tok-k">if</span> (!h) <span class="tok-k">throw</span> <span class="tok-k">new</span> <span class="tok-f">Error</span>(<span class="tok-s">&#39;ASSET_HASH[&quot;style.css&quot;] 缺失：先跑 npm run build:sri&#39;</span>);
  <span class="tok-k">return</span> <span class="tok-s">`&lt;link rel=&quot;stylesheet&quot; href=&quot;/style.css?v=${h.v}&quot; integrity=&quot;${h.i}&quot;&gt;`</span>;
}</code></pre></div>
<p>后台的接口是 <code>renderAdminShell()</code>，dashboard、审核、列表、设置等 13 个页面共用它，所以改一处就全覆盖。统计页 <code>src/stats.js</code> 是另一条直出路径，单独改一处。两处都把裸 <code>&lt;link&gt;</code> 换成 <code>${styleCssLink()}</code>。</p>
<p>实测输出与前台完全一致：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">&lt;link rel=&quot;stylesheet&quot; href=&quot;/style.css?v=e2bc8400a8&quot; integrity=&quot;sha384-u71AvBkysg63xcERbOMcG1dzSMDAfChSWoaZof+oy+3c/Xw1HQuhVnC0xV3wds6B&quot;&gt;</code></pre></div>
<p>全局搜过一遍残留：<code>src/</code> 里剩下的两处裸 <code>/style.css</code> 在 <code>src/index.js</code>，都在 <code>&lt;!--THEME--&gt;</code> 模板里，经过 <code>stampAssets</code> 改写，安全。 <code>public/*.html</code> 全部带 <code>&lt;!--THEME--&gt;</code> 占位，没有漏网的静态页。</p>
<h2 id="四-兜底分支比裸链接更糟"><a class="h-anchor" href="#四-兜底分支比裸链接更糟">#</a>四、兜底分支比裸链接更糟</h2>
<p>初版 helper 写的是三元表达式：有哈希就输出版本化链接，没有就退回裸 <code>&lt;link&gt;</code>。看着是「稳妥降级」，实际是把这条规则要防的坑原样留在了代码里——<code>build:sri</code> 没跑过的时候，页面不会报错，只是静默退回 300 秒缓存，人还以为部署生效了。</p>
<p>改成缺哈希直接抛错。这个错误会在部署前的闸门里先炸开，不会漏到线上。缓存策略这类东西，宁可让构建失败，也不要让线上悄悄回到旧行为。这和<a href="/p/success-but-not-through">接口说成功、业务其实没通</a>里那三种静默失败是同一类：表面返回一个看似合理的值，实际关键分支没干活，人还以为成了。区别只是那篇讲接口，这篇讲构建产物。</p>
<p>顺带说一下为什么 integrity 必须从同一个 <code>ASSET_HASH</code> 里取，而不是另算一遍：SRI 的哈希必须与 URL 里的 <code>?v=</code> 指向同一份内容。两处若来自不同构建产物，会出现「URL 是新的、integrity 是旧的」——浏览器照样拒绝加载，症状和这次一模一样。同源取值把这个错位从根上排掉了。之前 CI 被 CRLF 换行戳红过一次，本质也是「产物在两条路径上不一致」，只是那次比的是字节换行符。</p>
<h2 id="五-验真-先弄坏再看红"><a class="h-anchor" href="#五-验真-先弄坏再看红">#</a>五、验真：先弄坏再看红</h2>
<p>新断言写在 <code>scripts/test-admin-ui.mjs</code> 第 ⑨ 条，守三件事：helper 存在、后台壳与统计页都用它、产出同时带 <code>?v=</code> 与 <code>integrity</code>。收紧后又加了两条反例——两个文件里出现任何裸 <code>/style.css</code> 都判红，包括兜底分支；以及缺哈希必须抛错。</p>
<p>按项目规矩做反向验证：把 <code>throw</code> 那行临时改回裸链接兜底，断言立刻抛 <code>AssertionError</code>，红；还原后 11 条全绿。</p>
<p>然后跑全链路：</p>
<div class="table-wrap"><table><thead><tr><th>检查</th><th>结果</th></tr></thead><tbody><tr><td><code>node scripts/test-admin-ui.mjs</code></td><td>11 通过</td></tr><tr><td><code>npm test</code></td><td>EXIT 0</td></tr><tr><td><code>npm run check:browser</code></td><td>全绿</td></tr><tr><td>部署前 <code>check:live</code> 基线</td><td>146 通过 / 0 失败</td></tr><tr><td>部署后 <code>check:live</code></td><td>146 通过 / 0 失败</td></tr><tr><td>线上 <code>/admin</code>、<code>/admin/stats</code></td><td>302 → <code>/login?next=...</code>（鉴权正常）</td></tr></tbody></table></div>
<p>线上 Version ID <code>e3c90317-3aaa-4730-9f71-2c26cb3b348e</code>，asset <code>mxhsjiif</code>。发版 v1.2.13。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<ol><li>打开后台任意页（如 <code>/admin</code>），开发者工具里看 <code>&lt;link rel=&quot;stylesheet&quot;&gt;</code>，必须带 <code>?v=</code> 和 <code>integrity</code>，不能是裸 <code>/style.css</code>。</li><li><code>curl -sI &#39;https://你的域名/style.css?v=&lt;hash&gt;&#39; | grep -i cache-control</code>，应当是 <code>max-age=31536000, immutable</code>。</li><li>改一次 CSS 后按 <code>build:sri → 部署</code> 的顺序走，确认页面上的 <code>?v=</code> 跟着变；没变说明 SRI 清单没重建。</li><li>跑 <code>node scripts/test-admin-ui.mjs</code>，确认第 ⑨ 条通过；把 helper 里的 <code>throw</code> 临时换成裸链接兜底应当报错，还原后恢复。</li><li>删掉 <code>ASSET_HASH[&#39;style.css&#39;]</code> 模拟构建缺项，确认页面直接抛错而不是静默降级。</li></ol>
<p>标签：#cloudflare <a class="tag-inline" href="/tag/workers">#workers</a> <a class="tag-inline" href="/tag/css">#css</a> <a class="tag-inline" href="/tag/cache">#cache</a></p>', '', 'log', '前台样式表是 `/style.css?v=e2bc8400a8`，一年 immutable；后台 13 页和统计页却是裸 `/style.css`，`max-age=300, stale-while-revalidate=3600`。后台是 `html()` 直出、没有 `<!--THEME-->` 占位，绕过 `stampAssets`，所以永远拿不到内容哈希。部署后进后台，浏览器 5 分钟内还在吐旧副本——看到的就是上一版的散色。修法是新增 `styleCssLink()`，从 `ASSET_HASH` 同源取 `?v=` 与 integrity，13 处引用一处覆盖；再把「缺哈希退回裸链接」的兜底改成抛错，不让构建缺项静默降级。断言 ⑨ 守「不许裸引用」，改坏复验红，还原绿。',
        '', 0, 0, 0, 1, '2027-04-03 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '登录后还是旧版样式：后台页那条没带版本号的 /style.css', content = '## 结论

登录后进后台，看到的还是部署前的旧样式——不是主题选错，也不是 Service Worker 把整站缓存了。后台页引用的是一条**没带版本号的 `/style.css`**，而前台引用的是 `/style.css?v=e2bc8400a8`。同一个文件，两条 URL，两套缓存策略：前台那条是一年 `immutable`，改版就换哈希；后台那条是 `max-age=300, stale-while-revalidate=3600`，五分钟内浏览器和边缘都还可能吐旧副本。

修法是把后台与统计页的样式表链接统一走一个带内容哈希的 helper `styleCssLink()`，输出 `?v=<hash>` 并同源挂 `integrity`。顺手拆掉了 helper 里那条「缺哈希就退回裸链接」的兜底——那等于把要防的坑留在了代码里。最终线上后台/统计页 13 处引用全部版本化，`npm test` 与 `check:browser` 全绿，部署后线上体检 146 项通过 0 失败，发版 v1.2.13。

## 一、现象与第一次误判

老板的原话是「为什么登录后又回到上一个版本风格乱」。第一反应是主题配置：登录态可能把 `data-theme` 写成了旧值，或者 `localStorage` 里存了旧的明暗档。

先查这条线。主题来源在 `src/themeboot.js`，回退链是 `t=pv||t||g.theme||''paper''`。我一度怀疑静态页注入 `themeBootTag()` 时没带 defaults，`g.theme` 是 undefined，会落到硬编码的 `''paper''`——那是一套早就下架的主题。实测线上 `/login` 与 `/` 的 `__THEME_DEFAULT__` 都是 `anzhiyu`，这条成立不了。

第二个怀疑是 Service Worker 按 URL 缓存，裸链接和带版本号的链接互相污染。查下来 CACHE 键是完整 URL，两条是独立条目，不会串。

方向错了两次之后改成笨办法：把线上每个页面的 `<link rel="stylesheet">` 全抓出来对。差异一眼就出来了。

| 页面 | 样式表引用 | 响应头 |
|---|---|---|
| 首页 / 文章页 | `/style.css?v=e2bc8400a8` | `public, max-age=31536000, immutable` |
| 后台 13 页 + 统计页 | `/style.css` | `public, max-age=300, stale-while-revalidate=3600` |

前台之所以一直是对的，是因为模板里有 `<!--THEME-->` 占位，`injectTheme()` 会调 `stampAssets()` 给资源挂内容哈希。后台是 `html()` 直接拼出来的字符串，没有那个占位，`injectTheme` 提前 return，绕过 `stampAssets`——所以永远拿到裸路径。

## 二、为什么是「登录后」才出现

这条时间线能对上现象：浏览器在部署前访问过裸 `/style.css`，把它连同旧副本存进了缓存。`stale-while-revalidate` 的语义是「先给旧的，后台再去拉新的」——于是刷新之后第一屏仍然是旧样式。等后台更新完再刷一次会变好，但如果部署紧接着发生，或者 SW 也存了一份，就会连续多次看到旧版。之前写[三层缓存怎么排](/p/three-layer-cache)时记过一条：Cloudflare 会把边缘缓存改写成远长于预期的窗口，那次是 4 小时，这次是 5 分钟加 SWR——数字不同，机制一样，**只要 URL 没变，旧副本就有活路**。

前台不受影响的原因是 URL 本身变了：内容哈希从旧值变成 `e2bc8400a8`，对浏览器来说是一个从未访问过的新 URL，没有旧缓存可命中，直接回源拿新文件。这就是内容寻址最值钱的地方——**缓存失效不需要等 TTL，改内容就是改 URL**。

顺带量了一下两条 URL 的真实响应头，确认不是推测：

```bash
curl -sI https://exia.de5.net/style.css | grep -i cache-control
curl -sI ''https://exia.de5.net/style.css?v=e2bc8400a8'' | grep -i cache-control
```

```text
Cache-Control: public, max-age=300, stale-while-revalidate=3600
Cache-Control: public, max-age=31536000, immutable
```

## 三、修法：一个 helper 覆盖所有直出页

在 `src/admin-ui.js` 加一个 helper，哈希和 integrity 都从 `src/assets.gen.js` 的 `ASSET_HASH` 取，同源生成，不会错位：

```js
import { ASSET_HASH } from ''./assets.gen.js'';

export function styleCssLink() {
  const h = ASSET_HASH[''style.css''];
  if (!h) throw new Error(''ASSET_HASH["style.css"] 缺失：先跑 npm run build:sri'');
  return `<link rel="stylesheet" href="/style.css?v=${h.v}" integrity="${h.i}">`;
}
```

后台的接口是 `renderAdminShell()`，dashboard、审核、列表、设置等 13 个页面共用它，所以改一处就全覆盖。统计页 `src/stats.js` 是另一条直出路径，单独改一处。两处都把裸 `<link>` 换成 `${styleCssLink()}`。

实测输出与前台完全一致：

```text
<link rel="stylesheet" href="/style.css?v=e2bc8400a8" integrity="sha384-u71AvBkysg63xcERbOMcG1dzSMDAfChSWoaZof+oy+3c/Xw1HQuhVnC0xV3wds6B">
```

全局搜过一遍残留：`src/` 里剩下的两处裸 `/style.css` 在 `src/index.js`，都在 `<!--THEME-->` 模板里，经过 `stampAssets` 改写，安全。 `public/*.html` 全部带 `<!--THEME-->` 占位，没有漏网的静态页。

## 四、兜底分支比裸链接更糟

初版 helper 写的是三元表达式：有哈希就输出版本化链接，没有就退回裸 `<link>`。看着是「稳妥降级」，实际是把这条规则要防的坑原样留在了代码里——`build:sri` 没跑过的时候，页面不会报错，只是静默退回 300 秒缓存，人还以为部署生效了。

改成缺哈希直接抛错。这个错误会在部署前的闸门里先炸开，不会漏到线上。缓存策略这类东西，宁可让构建失败，也不要让线上悄悄回到旧行为。这和[接口说成功、业务其实没通](/p/success-but-not-through)里那三种静默失败是同一类：表面返回一个看似合理的值，实际关键分支没干活，人还以为成了。区别只是那篇讲接口，这篇讲构建产物。

顺带说一下为什么 integrity 必须从同一个 `ASSET_HASH` 里取，而不是另算一遍：SRI 的哈希必须与 URL 里的 `?v=` 指向同一份内容。两处若来自不同构建产物，会出现「URL 是新的、integrity 是旧的」——浏览器照样拒绝加载，症状和这次一模一样。同源取值把这个错位从根上排掉了。之前 CI 被 CRLF 换行戳红过一次，本质也是「产物在两条路径上不一致」，只是那次比的是字节换行符。

## 五、验真：先弄坏再看红

新断言写在 `scripts/test-admin-ui.mjs` 第 ⑨ 条，守三件事：helper 存在、后台壳与统计页都用它、产出同时带 `?v=` 与 `integrity`。收紧后又加了两条反例——两个文件里出现任何裸 `/style.css` 都判红，包括兜底分支；以及缺哈希必须抛错。

按项目规矩做反向验证：把 `throw` 那行临时改回裸链接兜底，断言立刻抛 `AssertionError`，红；还原后 11 条全绿。

然后跑全链路：

| 检查 | 结果 |
|---|---|
| `node scripts/test-admin-ui.mjs` | 11 通过 |
| `npm test` | EXIT 0 |
| `npm run check:browser` | 全绿 |
| 部署前 `check:live` 基线 | 146 通过 / 0 失败 |
| 部署后 `check:live` | 146 通过 / 0 失败 |
| 线上 `/admin`、`/admin/stats` | 302 → `/login?next=...`（鉴权正常） |

线上 Version ID `e3c90317-3aaa-4730-9f71-2c26cb3b348e`，asset `mxhsjiif`。发版 v1.2.13。

## 怎么自己验一遍

1. 打开后台任意页（如 `/admin`），开发者工具里看 `<link rel="stylesheet">`，必须带 `?v=` 和 `integrity`，不能是裸 `/style.css`。
2. `curl -sI ''https://你的域名/style.css?v=<hash>'' | grep -i cache-control`，应当是 `max-age=31536000, immutable`。
3. 改一次 CSS 后按 `build:sri → 部署` 的顺序走，确认页面上的 `?v=` 跟着变；没变说明 SRI 清单没重建。
4. 跑 `node scripts/test-admin-ui.mjs`，确认第 ⑨ 条通过；把 helper 里的 `throw` 临时换成裸链接兜底应当报错，还原后恢复。
5. 删掉 `ASSET_HASH[''style.css'']` 模拟构建缺项，确认页面直接抛错而不是静默降级。

标签：#cloudflare #workers #css #cache
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>登录后进后台，看到的还是部署前的旧样式——不是主题选错，也不是 Service Worker 把整站缓存了。后台页引用的是一条<strong>没带版本号的 <code>/style.css</code></strong>，而前台引用的是 <code>/style.css?v=e2bc8400a8</code>。同一个文件，两条 URL，两套缓存策略：前台那条是一年 <code>immutable</code>，改版就换哈希；后台那条是 <code>max-age=300, stale-while-revalidate=3600</code>，五分钟内浏览器和边缘都还可能吐旧副本。</p>
<p>修法是把后台与统计页的样式表链接统一走一个带内容哈希的 helper <code>styleCssLink()</code>，输出 <code>?v=&lt;hash&gt;</code> 并同源挂 <code>integrity</code>。顺手拆掉了 helper 里那条「缺哈希就退回裸链接」的兜底——那等于把要防的坑留在了代码里。最终线上后台/统计页 13 处引用全部版本化，<code>npm test</code> 与 <code>check:browser</code> 全绿，部署后线上体检 146 项通过 0 失败，发版 v1.2.13。</p>
<h2 id="一-现象与第一次误判"><a class="h-anchor" href="#一-现象与第一次误判">#</a>一、现象与第一次误判</h2>
<p>老板的原话是「为什么登录后又回到上一个版本风格乱」。第一反应是主题配置：登录态可能把 <code>data-theme</code> 写成了旧值，或者 <code>localStorage</code> 里存了旧的明暗档。</p>
<p>先查这条线。主题来源在 <code>src/themeboot.js</code>，回退链是 <code>t=pv||t||g.theme||&#39;paper&#39;</code>。我一度怀疑静态页注入 <code>themeBootTag()</code> 时没带 defaults，<code>g.theme</code> 是 undefined，会落到硬编码的 <code>&#39;paper&#39;</code>——那是一套早就下架的主题。实测线上 <code>/login</code> 与 <code>/</code> 的 <code>__THEME_DEFAULT__</code> 都是 <code>anzhiyu</code>，这条成立不了。</p>
<p>第二个怀疑是 Service Worker 按 URL 缓存，裸链接和带版本号的链接互相污染。查下来 CACHE 键是完整 URL，两条是独立条目，不会串。</p>
<p>方向错了两次之后改成笨办法：把线上每个页面的 <code>&lt;link rel=&quot;stylesheet&quot;&gt;</code> 全抓出来对。差异一眼就出来了。</p>
<div class="table-wrap"><table><thead><tr><th>页面</th><th>样式表引用</th><th>响应头</th></tr></thead><tbody><tr><td>首页 / 文章页</td><td><code>/style.css?v=e2bc8400a8</code></td><td><code>public, max-age=31536000, immutable</code></td></tr><tr><td>后台 13 页 + 统计页</td><td><code>/style.css</code></td><td><code>public, max-age=300, stale-while-revalidate=3600</code></td></tr></tbody></table></div>
<p>前台之所以一直是对的，是因为模板里有 <code>&lt;!--THEME--&gt;</code> 占位，<code>injectTheme()</code> 会调 <code>stampAssets()</code> 给资源挂内容哈希。后台是 <code>html()</code> 直接拼出来的字符串，没有那个占位，<code>injectTheme</code> 提前 return，绕过 <code>stampAssets</code>——所以永远拿到裸路径。</p>
<h2 id="二-为什么是-登录后-才出现"><a class="h-anchor" href="#二-为什么是-登录后-才出现">#</a>二、为什么是「登录后」才出现</h2>
<p>这条时间线能对上现象：浏览器在部署前访问过裸 <code>/style.css</code>，把它连同旧副本存进了缓存。<code>stale-while-revalidate</code> 的语义是「先给旧的，后台再去拉新的」——于是刷新之后第一屏仍然是旧样式。等后台更新完再刷一次会变好，但如果部署紧接着发生，或者 SW 也存了一份，就会连续多次看到旧版。之前写<a href="/p/three-layer-cache">三层缓存怎么排</a>时记过一条：Cloudflare 会把边缘缓存改写成远长于预期的窗口，那次是 4 小时，这次是 5 分钟加 SWR——数字不同，机制一样，<strong>只要 URL 没变，旧副本就有活路</strong>。</p>
<p>前台不受影响的原因是 URL 本身变了：内容哈希从旧值变成 <code>e2bc8400a8</code>，对浏览器来说是一个从未访问过的新 URL，没有旧缓存可命中，直接回源拿新文件。这就是内容寻址最值钱的地方——<strong>缓存失效不需要等 TTL，改内容就是改 URL</strong>。</p>
<p>顺带量了一下两条 URL 的真实响应头，确认不是推测：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -sI https:<span class="tok-c">//exia.de5.net/style.css | grep -i cache-control</span>
<span class="tok-k">curl</span> -sI <span class="tok-s">&#39;https://exia.de5.net/style.css?v=e2bc8400a8&#39;</span> | <span class="tok-k">grep</span> -i cache-control</code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">Cache-Control: public, max-age=300, stale-while-revalidate=3600
Cache-Control: public, max-age=31536000, immutable</code></pre></div>
<h2 id="三-修法-一个-helper-覆盖所有直出页"><a class="h-anchor" href="#三-修法-一个-helper-覆盖所有直出页">#</a>三、修法：一个 helper 覆盖所有直出页</h2>
<p>在 <code>src/admin-ui.js</code> 加一个 helper，哈希和 integrity 都从 <code>src/assets.gen.js</code> 的 <code>ASSET_HASH</code> 取，同源生成，不会错位：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">import</span> { ASSET_HASH } <span class="tok-k">from</span> <span class="tok-s">&#39;./assets.gen.js&#39;</span>;

<span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">styleCssLink</span>() {
  <span class="tok-k">const</span> h = ASSET_HASH[<span class="tok-s">&#39;style.css&#39;</span>];
  <span class="tok-k">if</span> (!h) <span class="tok-k">throw</span> <span class="tok-k">new</span> <span class="tok-f">Error</span>(<span class="tok-s">&#39;ASSET_HASH[&quot;style.css&quot;] 缺失：先跑 npm run build:sri&#39;</span>);
  <span class="tok-k">return</span> <span class="tok-s">`&lt;link rel=&quot;stylesheet&quot; href=&quot;/style.css?v=${h.v}&quot; integrity=&quot;${h.i}&quot;&gt;`</span>;
}</code></pre></div>
<p>后台的接口是 <code>renderAdminShell()</code>，dashboard、审核、列表、设置等 13 个页面共用它，所以改一处就全覆盖。统计页 <code>src/stats.js</code> 是另一条直出路径，单独改一处。两处都把裸 <code>&lt;link&gt;</code> 换成 <code>${styleCssLink()}</code>。</p>
<p>实测输出与前台完全一致：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">&lt;link rel=&quot;stylesheet&quot; href=&quot;/style.css?v=e2bc8400a8&quot; integrity=&quot;sha384-u71AvBkysg63xcERbOMcG1dzSMDAfChSWoaZof+oy+3c/Xw1HQuhVnC0xV3wds6B&quot;&gt;</code></pre></div>
<p>全局搜过一遍残留：<code>src/</code> 里剩下的两处裸 <code>/style.css</code> 在 <code>src/index.js</code>，都在 <code>&lt;!--THEME--&gt;</code> 模板里，经过 <code>stampAssets</code> 改写，安全。 <code>public/*.html</code> 全部带 <code>&lt;!--THEME--&gt;</code> 占位，没有漏网的静态页。</p>
<h2 id="四-兜底分支比裸链接更糟"><a class="h-anchor" href="#四-兜底分支比裸链接更糟">#</a>四、兜底分支比裸链接更糟</h2>
<p>初版 helper 写的是三元表达式：有哈希就输出版本化链接，没有就退回裸 <code>&lt;link&gt;</code>。看着是「稳妥降级」，实际是把这条规则要防的坑原样留在了代码里——<code>build:sri</code> 没跑过的时候，页面不会报错，只是静默退回 300 秒缓存，人还以为部署生效了。</p>
<p>改成缺哈希直接抛错。这个错误会在部署前的闸门里先炸开，不会漏到线上。缓存策略这类东西，宁可让构建失败，也不要让线上悄悄回到旧行为。这和<a href="/p/success-but-not-through">接口说成功、业务其实没通</a>里那三种静默失败是同一类：表面返回一个看似合理的值，实际关键分支没干活，人还以为成了。区别只是那篇讲接口，这篇讲构建产物。</p>
<p>顺带说一下为什么 integrity 必须从同一个 <code>ASSET_HASH</code> 里取，而不是另算一遍：SRI 的哈希必须与 URL 里的 <code>?v=</code> 指向同一份内容。两处若来自不同构建产物，会出现「URL 是新的、integrity 是旧的」——浏览器照样拒绝加载，症状和这次一模一样。同源取值把这个错位从根上排掉了。之前 CI 被 CRLF 换行戳红过一次，本质也是「产物在两条路径上不一致」，只是那次比的是字节换行符。</p>
<h2 id="五-验真-先弄坏再看红"><a class="h-anchor" href="#五-验真-先弄坏再看红">#</a>五、验真：先弄坏再看红</h2>
<p>新断言写在 <code>scripts/test-admin-ui.mjs</code> 第 ⑨ 条，守三件事：helper 存在、后台壳与统计页都用它、产出同时带 <code>?v=</code> 与 <code>integrity</code>。收紧后又加了两条反例——两个文件里出现任何裸 <code>/style.css</code> 都判红，包括兜底分支；以及缺哈希必须抛错。</p>
<p>按项目规矩做反向验证：把 <code>throw</code> 那行临时改回裸链接兜底，断言立刻抛 <code>AssertionError</code>，红；还原后 11 条全绿。</p>
<p>然后跑全链路：</p>
<div class="table-wrap"><table><thead><tr><th>检查</th><th>结果</th></tr></thead><tbody><tr><td><code>node scripts/test-admin-ui.mjs</code></td><td>11 通过</td></tr><tr><td><code>npm test</code></td><td>EXIT 0</td></tr><tr><td><code>npm run check:browser</code></td><td>全绿</td></tr><tr><td>部署前 <code>check:live</code> 基线</td><td>146 通过 / 0 失败</td></tr><tr><td>部署后 <code>check:live</code></td><td>146 通过 / 0 失败</td></tr><tr><td>线上 <code>/admin</code>、<code>/admin/stats</code></td><td>302 → <code>/login?next=...</code>（鉴权正常）</td></tr></tbody></table></div>
<p>线上 Version ID <code>e3c90317-3aaa-4730-9f71-2c26cb3b348e</code>，asset <code>mxhsjiif</code>。发版 v1.2.13。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<ol><li>打开后台任意页（如 <code>/admin</code>），开发者工具里看 <code>&lt;link rel=&quot;stylesheet&quot;&gt;</code>，必须带 <code>?v=</code> 和 <code>integrity</code>，不能是裸 <code>/style.css</code>。</li><li><code>curl -sI &#39;https://你的域名/style.css?v=&lt;hash&gt;&#39; | grep -i cache-control</code>，应当是 <code>max-age=31536000, immutable</code>。</li><li>改一次 CSS 后按 <code>build:sri → 部署</code> 的顺序走，确认页面上的 <code>?v=</code> 跟着变；没变说明 SRI 清单没重建。</li><li>跑 <code>node scripts/test-admin-ui.mjs</code>，确认第 ⑨ 条通过；把 helper 里的 <code>throw</code> 临时换成裸链接兜底应当报错，还原后恢复。</li><li>删掉 <code>ASSET_HASH[&#39;style.css&#39;]</code> 模拟构建缺项，确认页面直接抛错而不是静默降级。</li></ol>
<p>标签：#cloudflare <a class="tag-inline" href="/tag/workers">#workers</a> <a class="tag-inline" href="/tag/css">#css</a> <a class="tag-inline" href="/tag/cache">#cache</a></p>', cover_body = '',
                 summary = '前台样式表是 `/style.css?v=e2bc8400a8`，一年 immutable；后台 13 页和统计页却是裸 `/style.css`，`max-age=300, stale-while-revalidate=3600`。后台是 `html()` 直出、没有 `<!--THEME-->` 占位，绕过 `stampAssets`，所以永远拿不到内容哈希。部署后进后台，浏览器 5 分钟内还在吐旧副本——看到的就是上一版的散色。修法是新增 `styleCssLink()`，从 `ASSET_HASH` 同源取 `?v=` 与 integrity，13 处引用一处覆盖；再把「缺哈希退回裸链接」的兜底改成抛错，不让构建缺项静默降级。断言 ⑨ 守「不许裸引用」，改坏复验红，还原绿。', category = 'log',
                 published_at = '2027-04-03 01:00:00', updated_at = datetime('now')
  WHERE slug = 'admin-bare-css-stale';

INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'admin-bare-css-stale' AND t.name = 'cloudflare';
INSERT INTO tags (name) VALUES ('workers') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'admin-bare-css-stale' AND t.name = 'workers';
INSERT INTO tags (name) VALUES ('css') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'admin-bare-css-stale' AND t.name = 'css';
INSERT INTO tags (name) VALUES ('cache') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'admin-bare-css-stale' AND t.name = 'cache';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('sw-timeout-stale-html', '刷新十次还是旧版：Service Worker 的 4 秒超时把 HTML 换成了缓存', '## 结论

部署完成、线上体检全绿、干净浏览器里每一页都是新样式，但用户那边「刷新多少次还是上一版」——根因不在部署，也不在缓存头，而在 Service Worker 的导航策略里一个 4 秒超时兜底。弱网下导航请求超过 4000ms 没拿到响应，它就从缓存里取一份旧 HTML 顶上。旧 HTML 里写死的是**构建当时**的 `?v=` 和 `integrity`，于是必然错位：要么旧 HTML 配新 CSS 字节，SRI 校验失败、整页无样式；要么旧 HTML 配浏览器里那份 immutable 的旧 CSS，渲染出上一版。弱网每次都超时，每次都回落，刷多少次都一样。

修法是砍掉超时分支：`networkFirst` 只在 fetch 真正失败（断网、DNS、TLS）时才回落缓存，其余情况一律等网络结果。慢总比旧好。新增断言守住「函数体里不许再出现 `setTimeout`」，改坏复验能红。部署后线上 `/sw.js` 实测缓存名 `exia-mxhszogc`、无 `setTimeout`，线上体检 146 项通过 0 失败，发版 v1.2.14。

## 一、先确认线上到底是不是新版

老板反馈「刷新后还是一样风格乱」时，我刚发完 v1.2.13，线上体检 146/0。第一件事不是改代码，是拿证据区分「线上没更新」和「用户拿到的不是线上那份」。

用干净浏览器（无缓存、无 SW 控制）把关键页面截了一遍：首页、归档、`/admin`、`/editor`、深色模式首页。全部是新样式，样式表引用都是 `/style.css?v=e2bc8400a8`。后台页响应头 `private, no-store`，不进边缘缓存。线上各页 HTML 的 `s-maxage=300, stale-while-revalidate=86400`——边缘会按 300 秒 TTL 缓存，但五分钟和「永远旧版」不是一个量级。

结论：线上是对的。问题出在用户与线上之间那一层——Service Worker。

## 二、旧 HTML 和新 CSS 天生不兼容

关键证据来自一个反直觉的实验：拿旧版本的 `?v=` 去请求线上 CSS，看返回的到底是什么。

v1.2.11 的 HTML 里，样式表链接是 `?v=e3eee9ac35`，对应的 integrity 是 `sha384-VjDaOBPv5yvcxSOy2hj6p4LhttRxcO5GRsLhNCOMvWnV2UQcK4aQiJoAezYmgkBB`。而现在请求这个旧 URL：

```bash
curl -s ''https://exia.de5.net/style.css?v=e3eee9ac35'' -o /tmp/oldhash.css
node -e "const fs=require(''fs''),c=require(''crypto'');console.log(''bytes'',fs.statSync(''/tmp/oldhash.css'').size);console.log(''sha384-''+c.createHash(''sha384'').update(fs.readFileSync(''/tmp/oldhash.css'')).digest(''base64''))"
```

```text
bytes 140545
sha384-u71AvBkysg63xcERbOMcG1dzSMDAfChSWoaZof+oy+3c/Xw1HQuhVnC0xV3wds6B
```

返回的是**新字节 140545**，哈希和旧 HTML 里写死的 integrity 对不上。浏览器拿到这份 CSS 会直接因 SRI 校验失败而拒绝加载，整页退回无样式状态——这就是「风格乱」最刺眼的那一种形态。

换个角度：如果浏览器本地还存着旧 `?v=` 那份 immutable 副本，就不回源、直接用旧字节，页面渲染成上一版。两种路径都不对，区别只是乱法不同。

根子在于 `?v=` 是内容哈希、CSS 又标了 immutable，这套组合要求 **HTML 必须是新的**：HTML 是快照，CSS 是内容，快照过期了就一定错位。之前写[三层缓存怎么排](/p/three-layer-cache)时把这个约束讲过——HTML 短 TTL、静态资源长 TTL 且带哈希，两层必须配套——但代码里留了个兜底在悄悄违反它。

这类失败最烦的地方在于，所有单点检查都是绿的：线上体检 146/0、干净浏览器截图全对、后台页 `no-store`、资源哈希正确。错的是**弱网路径下才走的那 4 秒分支**，而它恰好是给人擦屁股用的。和[接口说成功、业务其实没通](/p/success-but-not-through)里那句判断一样：返回成功不等于事办成了，断言绿不等于用户看到的是那份绿。

## 三、4 秒超时兜底

`src/sw.js` 的 `networkFirst` 原本是这样：fetch 发出去，同时起一个 4000ms 定时器；4 秒内没回来就 `caches.match(req)` 取缓存里的 HTML 顶上，网络结果晚到也丢弃。

```js
var timer = setTimeout(function () {
  done = true;
  caches.match(req).then(function (hit) { resolve(hit || offline()); });
}, 4000);
```

这个兜底是为了首屏观感——网络慢时先给点东西看。但它和上面的约束正面冲突：**HTML 不是可以随便拿旧副本顶的资源**。图片晚一秒没关系，HTML 里的资源哈希晚一版就是错位。

弱网环境下 4000ms 很容易触发。每次刷新都超时，每次都拿缓存里的旧 HTML，于是「刷多少次都一样」——不是用户没刷成功，是每次都被兜底送回了旧快照。

## 四、改成只在真失败时回落

```js
function networkFirst(req) {
  return fetch(req).then(function (res) {
    if (fresh(res)) {
      var copy = res.clone();
      caches.open(PAGES).then(function (c) {
        return c.put(req, copy).then(function () { return trim(PAGES, MAX_PAGES); });
      }).catch(function () {});
    }
    return res;
  }).catch(function () {
    return caches.match(req).then(function (hit) { return hit || offline(); })
      .catch(function () { return offline(); });
  });
}
```

只有 fetch 抛错（断网、DNS、TLS）才回落缓存，缓存也没有就给离线页。网络慢就等着，不再拿旧 HTML 糊弄。这里接受一个取舍：弱网首屏会变慢，但换来的是「刷新一次就是新版」。

我特意没有改成「超时给一个不带资源哈希的简版 HTML」。那条路看着两全，实际是把问题挪了个位置：简版页面加载完还得再拉一次完整 HTML，弱网下等于把一次慢请求变成两次；而且简版本身也要有样式，样式从哪来又绕回同一个问题。也没有把超时时间从 4000ms 调大——调大只是让触发概率变低，4000ms 能触发的环境，6000ms 照样会触发，弱网不会因为你多等两秒就变好。**要么不给旧快照，要么承认它会错位，中间没有折中**。

改之前还核过一件事：SW 的缓存名带部署版本串，新版本激活时会清掉不带当前串的旧缓存。所以旧 HTML 不是永久赖在缓存里——问题是弱网下它每次都被优先取出来，清缓存那一刻之前，用户一直看到的是它。

顺带说明离线场景为什么仍然成立：缓存里那份旧 HTML 配的是同一个旧 `?v=` 的 CSS 缓存副本，两者年代一致，SRI 对得上，离线页面不会错位。错位只发生在「HTML 旧、CSS 新」这种混搭上，而超时兜底正是制造混搭的元凶。

## 五、验真与发版

断言写在 `scripts/test-sw.mjs`，用正则把 `networkFirst` 函数体抠出来单独查：

```js
const fn = src().match(/function networkFirst\(req\) \{([\s\S]*?)\n\}/)[1];
assert.ok(!/setTimeout/.test(fn), ''networkFirst 里还有超时兜底'');
assert.match(fn, /\.catch\(function \(\) \{[\s\S]*caches\.match\(req\)/, ''网络失败时没回落缓存'');
assert.match(fn, /return offline\(\)/, ''缓存也没有时没给离线页'');
```

按规矩先弄坏再看红：临时塞一个 `setTimeout`，断言报 FAIL；去掉后 pass。

| 检查 | 结果 |
|---|---|
| `node scripts/test-sw.mjs` | 全绿 |
| `npm test` | EXIT 0 |
| 部署前 `check:live` 基线 | 146 通过 / 0 失败 |
| 部署后即时 `check:live` | 143 通过 / 3 失败（ETag/304，缓存窗口假红） |
| 窗口过后复跑 | 146 通过 / 0 失败 |
| 线上 `/sw.js` | `var CACHE = "exia-mxhszogc"`，函数体无 `setTimeout` |

部署后即时那三条红是文档里记过的判例：`s-maxage=300` 窗口里 ETag/304 组的假红，没重发，等窗口过再验就全绿。线上 Version ID `c6f85f67-f729-4b5f-b438-df4f9712c2d2`，asset `mxhszogc`，发版 v1.2.14。

## 怎么自己验一遍

1. 开发者工具 → Application → Service Workers，看当前 SW 的 `Cache Storage`，缓存名应带本次部署的版本串。
2. 在 DevTools 的 Network 面板把节流调成 Slow 3G，刷新首页，确认拿到的是带新 `?v=` 的 HTML，不是缓存快照。
3. `curl -s https://你的域名/sw.js | grep -c setTimeout`，应为 `0`；`grep ''var CACHE =''` 应显示新版本串。
4. 拿一个旧 `?v=` 请求 CSS，算 sha384，确认它等于当前 CSS 的哈希而不是旧 integrity 里的值——这正是「旧 HTML 必然错位」的证据。
5. 跑 `node scripts/test-sw.mjs`，再临时往 `networkFirst` 里塞一个 `setTimeout`，确认断言报错，还原后恢复。

标签：#cloudflare #workers #javascript #cache
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>部署完成、线上体检全绿、干净浏览器里每一页都是新样式，但用户那边「刷新多少次还是上一版」——根因不在部署，也不在缓存头，而在 Service Worker 的导航策略里一个 4 秒超时兜底。弱网下导航请求超过 4000ms 没拿到响应，它就从缓存里取一份旧 HTML 顶上。旧 HTML 里写死的是<strong>构建当时</strong>的 <code>?v=</code> 和 <code>integrity</code>，于是必然错位：要么旧 HTML 配新 CSS 字节，SRI 校验失败、整页无样式；要么旧 HTML 配浏览器里那份 immutable 的旧 CSS，渲染出上一版。弱网每次都超时，每次都回落，刷多少次都一样。</p>
<p>修法是砍掉超时分支：<code>networkFirst</code> 只在 fetch 真正失败（断网、DNS、TLS）时才回落缓存，其余情况一律等网络结果。慢总比旧好。新增断言守住「函数体里不许再出现 <code>setTimeout</code>」，改坏复验能红。部署后线上 <code>/sw.js</code> 实测缓存名 <code>exia-mxhszogc</code>、无 <code>setTimeout</code>，线上体检 146 项通过 0 失败，发版 v1.2.14。</p>
<h2 id="一-先确认线上到底是不是新版"><a class="h-anchor" href="#一-先确认线上到底是不是新版">#</a>一、先确认线上到底是不是新版</h2>
<p>老板反馈「刷新后还是一样风格乱」时，我刚发完 v1.2.13，线上体检 146/0。第一件事不是改代码，是拿证据区分「线上没更新」和「用户拿到的不是线上那份」。</p>
<p>用干净浏览器（无缓存、无 SW 控制）把关键页面截了一遍：首页、归档、<code>/admin</code>、<code>/editor</code>、深色模式首页。全部是新样式，样式表引用都是 <code>/style.css?v=e2bc8400a8</code>。后台页响应头 <code>private, no-store</code>，不进边缘缓存。线上各页 HTML 的 <code>s-maxage=300, stale-while-revalidate=86400</code>——边缘会按 300 秒 TTL 缓存，但五分钟和「永远旧版」不是一个量级。</p>
<p>结论：线上是对的。问题出在用户与线上之间那一层——Service Worker。</p>
<h2 id="二-旧-html-和新-css-天生不兼容"><a class="h-anchor" href="#二-旧-html-和新-css-天生不兼容">#</a>二、旧 HTML 和新 CSS 天生不兼容</h2>
<p>关键证据来自一个反直觉的实验：拿旧版本的 <code>?v=</code> 去请求线上 CSS，看返回的到底是什么。</p>
<p>v1.2.11 的 HTML 里，样式表链接是 <code>?v=e3eee9ac35</code>，对应的 integrity 是 <code>sha384-VjDaOBPv5yvcxSOy2hj6p4LhttRxcO5GRsLhNCOMvWnV2UQcK4aQiJoAezYmgkBB</code>。而现在请求这个旧 URL：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s <span class="tok-s">&#39;https://exia.de5.net/style.css?v=e3eee9ac35&#39;</span> -o /tmp/oldhash.css
<span class="tok-k">node</span> -e <span class="tok-s">&quot;const fs=require(&#39;fs&#39;),c=require(&#39;crypto&#39;);console.log(&#39;bytes&#39;,fs.statSync(&#39;/tmp/oldhash.css&#39;).size);console.log(&#39;sha384-&#39;+c.createHash(&#39;sha384&#39;).update(fs.readFileSync(&#39;/tmp/oldhash.css&#39;)).digest(&#39;base64&#39;))&quot;</span></code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">bytes 140545
sha384-u71AvBkysg63xcERbOMcG1dzSMDAfChSWoaZof+oy+3c/Xw1HQuhVnC0xV3wds6B</code></pre></div>
<p>返回的是<strong>新字节 140545</strong>，哈希和旧 HTML 里写死的 integrity 对不上。浏览器拿到这份 CSS 会直接因 SRI 校验失败而拒绝加载，整页退回无样式状态——这就是「风格乱」最刺眼的那一种形态。</p>
<p>换个角度：如果浏览器本地还存着旧 <code>?v=</code> 那份 immutable 副本，就不回源、直接用旧字节，页面渲染成上一版。两种路径都不对，区别只是乱法不同。</p>
<p>根子在于 <code>?v=</code> 是内容哈希、CSS 又标了 immutable，这套组合要求 <strong>HTML 必须是新的</strong>：HTML 是快照，CSS 是内容，快照过期了就一定错位。之前写<a href="/p/three-layer-cache">三层缓存怎么排</a>时把这个约束讲过——HTML 短 TTL、静态资源长 TTL 且带哈希，两层必须配套——但代码里留了个兜底在悄悄违反它。</p>
<p>这类失败最烦的地方在于，所有单点检查都是绿的：线上体检 146/0、干净浏览器截图全对、后台页 <code>no-store</code>、资源哈希正确。错的是<strong>弱网路径下才走的那 4 秒分支</strong>，而它恰好是给人擦屁股用的。和<a href="/p/success-but-not-through">接口说成功、业务其实没通</a>里那句判断一样：返回成功不等于事办成了，断言绿不等于用户看到的是那份绿。</p>
<h2 id="三-4-秒超时兜底"><a class="h-anchor" href="#三-4-秒超时兜底">#</a>三、4 秒超时兜底</h2>
<p><code>src/sw.js</code> 的 <code>networkFirst</code> 原本是这样：fetch 发出去，同时起一个 4000ms 定时器；4 秒内没回来就 <code>caches.match(req)</code> 取缓存里的 HTML 顶上，网络结果晚到也丢弃。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">var</span> timer = <span class="tok-f">setTimeout</span>(<span class="tok-k">function</span> () {
  done = <span class="tok-k">true</span>;
  caches.<span class="tok-f">match</span>(req).<span class="tok-f">then</span>(<span class="tok-k">function</span> (hit) { <span class="tok-f">resolve</span>(hit || <span class="tok-f">offline</span>()); });
}, <span class="tok-n">4000</span>);</code></pre></div>
<p>这个兜底是为了首屏观感——网络慢时先给点东西看。但它和上面的约束正面冲突：<strong>HTML 不是可以随便拿旧副本顶的资源</strong>。图片晚一秒没关系，HTML 里的资源哈希晚一版就是错位。</p>
<p>弱网环境下 4000ms 很容易触发。每次刷新都超时，每次都拿缓存里的旧 HTML，于是「刷多少次都一样」——不是用户没刷成功，是每次都被兜底送回了旧快照。</p>
<h2 id="四-改成只在真失败时回落"><a class="h-anchor" href="#四-改成只在真失败时回落">#</a>四、改成只在真失败时回落</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">function</span> <span class="tok-f">networkFirst</span>(req) {
  <span class="tok-k">return</span> <span class="tok-f">fetch</span>(req).<span class="tok-f">then</span>(<span class="tok-k">function</span> (res) {
    <span class="tok-k">if</span> (<span class="tok-f">fresh</span>(res)) {
      <span class="tok-k">var</span> copy = res.<span class="tok-f">clone</span>();
      caches.<span class="tok-f">open</span>(PAGES).<span class="tok-f">then</span>(<span class="tok-k">function</span> (c) {
        <span class="tok-k">return</span> c.<span class="tok-f">put</span>(req, copy).<span class="tok-f">then</span>(<span class="tok-k">function</span> () { <span class="tok-k">return</span> <span class="tok-f">trim</span>(PAGES, MAX_PAGES); });
      }).<span class="tok-k">catch</span>(<span class="tok-k">function</span> () {});
    }
    <span class="tok-k">return</span> res;
  }).<span class="tok-k">catch</span>(<span class="tok-k">function</span> () {
    <span class="tok-k">return</span> caches.<span class="tok-f">match</span>(req).<span class="tok-f">then</span>(<span class="tok-k">function</span> (hit) { <span class="tok-k">return</span> hit || <span class="tok-f">offline</span>(); })
      .<span class="tok-k">catch</span>(<span class="tok-k">function</span> () { <span class="tok-k">return</span> <span class="tok-f">offline</span>(); });
  });
}</code></pre></div>
<p>只有 fetch 抛错（断网、DNS、TLS）才回落缓存，缓存也没有就给离线页。网络慢就等着，不再拿旧 HTML 糊弄。这里接受一个取舍：弱网首屏会变慢，但换来的是「刷新一次就是新版」。</p>
<p>我特意没有改成「超时给一个不带资源哈希的简版 HTML」。那条路看着两全，实际是把问题挪了个位置：简版页面加载完还得再拉一次完整 HTML，弱网下等于把一次慢请求变成两次；而且简版本身也要有样式，样式从哪来又绕回同一个问题。也没有把超时时间从 4000ms 调大——调大只是让触发概率变低，4000ms 能触发的环境，6000ms 照样会触发，弱网不会因为你多等两秒就变好。<strong>要么不给旧快照，要么承认它会错位，中间没有折中</strong>。</p>
<p>改之前还核过一件事：SW 的缓存名带部署版本串，新版本激活时会清掉不带当前串的旧缓存。所以旧 HTML 不是永久赖在缓存里——问题是弱网下它每次都被优先取出来，清缓存那一刻之前，用户一直看到的是它。</p>
<p>顺带说明离线场景为什么仍然成立：缓存里那份旧 HTML 配的是同一个旧 <code>?v=</code> 的 CSS 缓存副本，两者年代一致，SRI 对得上，离线页面不会错位。错位只发生在「HTML 旧、CSS 新」这种混搭上，而超时兜底正是制造混搭的元凶。</p>
<h2 id="五-验真与发版"><a class="h-anchor" href="#五-验真与发版">#</a>五、验真与发版</h2>
<p>断言写在 <code>scripts/test-sw.mjs</code>，用正则把 <code>networkFirst</code> 函数体抠出来单独查：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> fn = <span class="tok-f">src</span>().<span class="tok-f">match</span>(/<span class="tok-k">function</span> networkFirst\(req\) \{([\s\S]*?)\n\}/)[<span class="tok-n">1</span>];
assert.<span class="tok-f">ok</span>(!/setTimeout/.<span class="tok-f">test</span>(fn), <span class="tok-s">&#39;networkFirst 里还有超时兜底&#39;</span>);
assert.<span class="tok-f">match</span>(fn, /\.<span class="tok-k">catch</span>\(<span class="tok-k">function</span> \(\) \{[\s\S]*caches\.match\(req\)/, <span class="tok-s">&#39;网络失败时没回落缓存&#39;</span>);
assert.<span class="tok-f">match</span>(fn, /<span class="tok-k">return</span> offline\(\)/, <span class="tok-s">&#39;缓存也没有时没给离线页&#39;</span>);</code></pre></div>
<p>按规矩先弄坏再看红：临时塞一个 <code>setTimeout</code>，断言报 FAIL；去掉后 pass。</p>
<div class="table-wrap"><table><thead><tr><th>检查</th><th>结果</th></tr></thead><tbody><tr><td><code>node scripts/test-sw.mjs</code></td><td>全绿</td></tr><tr><td><code>npm test</code></td><td>EXIT 0</td></tr><tr><td>部署前 <code>check:live</code> 基线</td><td>146 通过 / 0 失败</td></tr><tr><td>部署后即时 <code>check:live</code></td><td>143 通过 / 3 失败（ETag/304，缓存窗口假红）</td></tr><tr><td>窗口过后复跑</td><td>146 通过 / 0 失败</td></tr><tr><td>线上 <code>/sw.js</code></td><td><code>var CACHE = &quot;exia-mxhszogc&quot;</code>，函数体无 <code>setTimeout</code></td></tr></tbody></table></div>
<p>部署后即时那三条红是文档里记过的判例：<code>s-maxage=300</code> 窗口里 ETag/304 组的假红，没重发，等窗口过再验就全绿。线上 Version ID <code>c6f85f67-f729-4b5f-b438-df4f9712c2d2</code>，asset <code>mxhszogc</code>，发版 v1.2.14。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<ol><li>开发者工具 → Application → Service Workers，看当前 SW 的 <code>Cache Storage</code>，缓存名应带本次部署的版本串。</li><li>在 DevTools 的 Network 面板把节流调成 Slow 3G，刷新首页，确认拿到的是带新 <code>?v=</code> 的 HTML，不是缓存快照。</li><li><code>curl -s https://你的域名/sw.js | grep -c setTimeout</code>，应为 <code>0</code>；<code>grep &#39;var CACHE =&#39;</code> 应显示新版本串。</li><li>拿一个旧 <code>?v=</code> 请求 CSS，算 sha384，确认它等于当前 CSS 的哈希而不是旧 integrity 里的值——这正是「旧 HTML 必然错位」的证据。</li><li>跑 <code>node scripts/test-sw.mjs</code>，再临时往 <code>networkFirst</code> 里塞一个 <code>setTimeout</code>，确认断言报错，还原后恢复。</li></ol>
<p>标签：#cloudflare <a class="tag-inline" href="/tag/workers">#workers</a> <a class="tag-inline" href="/tag/javascript">#javascript</a> <a class="tag-inline" href="/tag/cache">#cache</a></p>', '', 'log', '线上体检 146/0、干净浏览器每页都是新样式，用户那边却「刷新多少次还是上一版」。根因在 SW 的 `networkFirst`：导航 4000ms 没响应就 `caches.match()` 取旧 HTML 顶上。HTML 里的 `?v=` 和 integrity 是构建快照，旧 HTML 配新 CSS 字节 → SRI 失败整页无样式；配浏览器里 immutable 的旧 CSS → 渲染上一版。实测旧 `?v=e3eee9ac35` 现在返回 140545 B 的新字节、sha384 与旧 integrity 对不上。修法是砍掉超时分支，只在 fetch 真失败时回落缓存，慢总比旧好。断言守「函数体不许出现 setTimeout」，改坏复验红。发版 v1.2.14。',
        '', 0, 0, 0, 1, '2027-04-07 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '刷新十次还是旧版：Service Worker 的 4 秒超时把 HTML 换成了缓存', content = '## 结论

部署完成、线上体检全绿、干净浏览器里每一页都是新样式，但用户那边「刷新多少次还是上一版」——根因不在部署，也不在缓存头，而在 Service Worker 的导航策略里一个 4 秒超时兜底。弱网下导航请求超过 4000ms 没拿到响应，它就从缓存里取一份旧 HTML 顶上。旧 HTML 里写死的是**构建当时**的 `?v=` 和 `integrity`，于是必然错位：要么旧 HTML 配新 CSS 字节，SRI 校验失败、整页无样式；要么旧 HTML 配浏览器里那份 immutable 的旧 CSS，渲染出上一版。弱网每次都超时，每次都回落，刷多少次都一样。

修法是砍掉超时分支：`networkFirst` 只在 fetch 真正失败（断网、DNS、TLS）时才回落缓存，其余情况一律等网络结果。慢总比旧好。新增断言守住「函数体里不许再出现 `setTimeout`」，改坏复验能红。部署后线上 `/sw.js` 实测缓存名 `exia-mxhszogc`、无 `setTimeout`，线上体检 146 项通过 0 失败，发版 v1.2.14。

## 一、先确认线上到底是不是新版

老板反馈「刷新后还是一样风格乱」时，我刚发完 v1.2.13，线上体检 146/0。第一件事不是改代码，是拿证据区分「线上没更新」和「用户拿到的不是线上那份」。

用干净浏览器（无缓存、无 SW 控制）把关键页面截了一遍：首页、归档、`/admin`、`/editor`、深色模式首页。全部是新样式，样式表引用都是 `/style.css?v=e2bc8400a8`。后台页响应头 `private, no-store`，不进边缘缓存。线上各页 HTML 的 `s-maxage=300, stale-while-revalidate=86400`——边缘会按 300 秒 TTL 缓存，但五分钟和「永远旧版」不是一个量级。

结论：线上是对的。问题出在用户与线上之间那一层——Service Worker。

## 二、旧 HTML 和新 CSS 天生不兼容

关键证据来自一个反直觉的实验：拿旧版本的 `?v=` 去请求线上 CSS，看返回的到底是什么。

v1.2.11 的 HTML 里，样式表链接是 `?v=e3eee9ac35`，对应的 integrity 是 `sha384-VjDaOBPv5yvcxSOy2hj6p4LhttRxcO5GRsLhNCOMvWnV2UQcK4aQiJoAezYmgkBB`。而现在请求这个旧 URL：

```bash
curl -s ''https://exia.de5.net/style.css?v=e3eee9ac35'' -o /tmp/oldhash.css
node -e "const fs=require(''fs''),c=require(''crypto'');console.log(''bytes'',fs.statSync(''/tmp/oldhash.css'').size);console.log(''sha384-''+c.createHash(''sha384'').update(fs.readFileSync(''/tmp/oldhash.css'')).digest(''base64''))"
```

```text
bytes 140545
sha384-u71AvBkysg63xcERbOMcG1dzSMDAfChSWoaZof+oy+3c/Xw1HQuhVnC0xV3wds6B
```

返回的是**新字节 140545**，哈希和旧 HTML 里写死的 integrity 对不上。浏览器拿到这份 CSS 会直接因 SRI 校验失败而拒绝加载，整页退回无样式状态——这就是「风格乱」最刺眼的那一种形态。

换个角度：如果浏览器本地还存着旧 `?v=` 那份 immutable 副本，就不回源、直接用旧字节，页面渲染成上一版。两种路径都不对，区别只是乱法不同。

根子在于 `?v=` 是内容哈希、CSS 又标了 immutable，这套组合要求 **HTML 必须是新的**：HTML 是快照，CSS 是内容，快照过期了就一定错位。之前写[三层缓存怎么排](/p/three-layer-cache)时把这个约束讲过——HTML 短 TTL、静态资源长 TTL 且带哈希，两层必须配套——但代码里留了个兜底在悄悄违反它。

这类失败最烦的地方在于，所有单点检查都是绿的：线上体检 146/0、干净浏览器截图全对、后台页 `no-store`、资源哈希正确。错的是**弱网路径下才走的那 4 秒分支**，而它恰好是给人擦屁股用的。和[接口说成功、业务其实没通](/p/success-but-not-through)里那句判断一样：返回成功不等于事办成了，断言绿不等于用户看到的是那份绿。

## 三、4 秒超时兜底

`src/sw.js` 的 `networkFirst` 原本是这样：fetch 发出去，同时起一个 4000ms 定时器；4 秒内没回来就 `caches.match(req)` 取缓存里的 HTML 顶上，网络结果晚到也丢弃。

```js
var timer = setTimeout(function () {
  done = true;
  caches.match(req).then(function (hit) { resolve(hit || offline()); });
}, 4000);
```

这个兜底是为了首屏观感——网络慢时先给点东西看。但它和上面的约束正面冲突：**HTML 不是可以随便拿旧副本顶的资源**。图片晚一秒没关系，HTML 里的资源哈希晚一版就是错位。

弱网环境下 4000ms 很容易触发。每次刷新都超时，每次都拿缓存里的旧 HTML，于是「刷多少次都一样」——不是用户没刷成功，是每次都被兜底送回了旧快照。

## 四、改成只在真失败时回落

```js
function networkFirst(req) {
  return fetch(req).then(function (res) {
    if (fresh(res)) {
      var copy = res.clone();
      caches.open(PAGES).then(function (c) {
        return c.put(req, copy).then(function () { return trim(PAGES, MAX_PAGES); });
      }).catch(function () {});
    }
    return res;
  }).catch(function () {
    return caches.match(req).then(function (hit) { return hit || offline(); })
      .catch(function () { return offline(); });
  });
}
```

只有 fetch 抛错（断网、DNS、TLS）才回落缓存，缓存也没有就给离线页。网络慢就等着，不再拿旧 HTML 糊弄。这里接受一个取舍：弱网首屏会变慢，但换来的是「刷新一次就是新版」。

我特意没有改成「超时给一个不带资源哈希的简版 HTML」。那条路看着两全，实际是把问题挪了个位置：简版页面加载完还得再拉一次完整 HTML，弱网下等于把一次慢请求变成两次；而且简版本身也要有样式，样式从哪来又绕回同一个问题。也没有把超时时间从 4000ms 调大——调大只是让触发概率变低，4000ms 能触发的环境，6000ms 照样会触发，弱网不会因为你多等两秒就变好。**要么不给旧快照，要么承认它会错位，中间没有折中**。

改之前还核过一件事：SW 的缓存名带部署版本串，新版本激活时会清掉不带当前串的旧缓存。所以旧 HTML 不是永久赖在缓存里——问题是弱网下它每次都被优先取出来，清缓存那一刻之前，用户一直看到的是它。

顺带说明离线场景为什么仍然成立：缓存里那份旧 HTML 配的是同一个旧 `?v=` 的 CSS 缓存副本，两者年代一致，SRI 对得上，离线页面不会错位。错位只发生在「HTML 旧、CSS 新」这种混搭上，而超时兜底正是制造混搭的元凶。

## 五、验真与发版

断言写在 `scripts/test-sw.mjs`，用正则把 `networkFirst` 函数体抠出来单独查：

```js
const fn = src().match(/function networkFirst\(req\) \{([\s\S]*?)\n\}/)[1];
assert.ok(!/setTimeout/.test(fn), ''networkFirst 里还有超时兜底'');
assert.match(fn, /\.catch\(function \(\) \{[\s\S]*caches\.match\(req\)/, ''网络失败时没回落缓存'');
assert.match(fn, /return offline\(\)/, ''缓存也没有时没给离线页'');
```

按规矩先弄坏再看红：临时塞一个 `setTimeout`，断言报 FAIL；去掉后 pass。

| 检查 | 结果 |
|---|---|
| `node scripts/test-sw.mjs` | 全绿 |
| `npm test` | EXIT 0 |
| 部署前 `check:live` 基线 | 146 通过 / 0 失败 |
| 部署后即时 `check:live` | 143 通过 / 3 失败（ETag/304，缓存窗口假红） |
| 窗口过后复跑 | 146 通过 / 0 失败 |
| 线上 `/sw.js` | `var CACHE = "exia-mxhszogc"`，函数体无 `setTimeout` |

部署后即时那三条红是文档里记过的判例：`s-maxage=300` 窗口里 ETag/304 组的假红，没重发，等窗口过再验就全绿。线上 Version ID `c6f85f67-f729-4b5f-b438-df4f9712c2d2`，asset `mxhszogc`，发版 v1.2.14。

## 怎么自己验一遍

1. 开发者工具 → Application → Service Workers，看当前 SW 的 `Cache Storage`，缓存名应带本次部署的版本串。
2. 在 DevTools 的 Network 面板把节流调成 Slow 3G，刷新首页，确认拿到的是带新 `?v=` 的 HTML，不是缓存快照。
3. `curl -s https://你的域名/sw.js | grep -c setTimeout`，应为 `0`；`grep ''var CACHE =''` 应显示新版本串。
4. 拿一个旧 `?v=` 请求 CSS，算 sha384，确认它等于当前 CSS 的哈希而不是旧 integrity 里的值——这正是「旧 HTML 必然错位」的证据。
5. 跑 `node scripts/test-sw.mjs`，再临时往 `networkFirst` 里塞一个 `setTimeout`，确认断言报错，还原后恢复。

标签：#cloudflare #workers #javascript #cache
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>部署完成、线上体检全绿、干净浏览器里每一页都是新样式，但用户那边「刷新多少次还是上一版」——根因不在部署，也不在缓存头，而在 Service Worker 的导航策略里一个 4 秒超时兜底。弱网下导航请求超过 4000ms 没拿到响应，它就从缓存里取一份旧 HTML 顶上。旧 HTML 里写死的是<strong>构建当时</strong>的 <code>?v=</code> 和 <code>integrity</code>，于是必然错位：要么旧 HTML 配新 CSS 字节，SRI 校验失败、整页无样式；要么旧 HTML 配浏览器里那份 immutable 的旧 CSS，渲染出上一版。弱网每次都超时，每次都回落，刷多少次都一样。</p>
<p>修法是砍掉超时分支：<code>networkFirst</code> 只在 fetch 真正失败（断网、DNS、TLS）时才回落缓存，其余情况一律等网络结果。慢总比旧好。新增断言守住「函数体里不许再出现 <code>setTimeout</code>」，改坏复验能红。部署后线上 <code>/sw.js</code> 实测缓存名 <code>exia-mxhszogc</code>、无 <code>setTimeout</code>，线上体检 146 项通过 0 失败，发版 v1.2.14。</p>
<h2 id="一-先确认线上到底是不是新版"><a class="h-anchor" href="#一-先确认线上到底是不是新版">#</a>一、先确认线上到底是不是新版</h2>
<p>老板反馈「刷新后还是一样风格乱」时，我刚发完 v1.2.13，线上体检 146/0。第一件事不是改代码，是拿证据区分「线上没更新」和「用户拿到的不是线上那份」。</p>
<p>用干净浏览器（无缓存、无 SW 控制）把关键页面截了一遍：首页、归档、<code>/admin</code>、<code>/editor</code>、深色模式首页。全部是新样式，样式表引用都是 <code>/style.css?v=e2bc8400a8</code>。后台页响应头 <code>private, no-store</code>，不进边缘缓存。线上各页 HTML 的 <code>s-maxage=300, stale-while-revalidate=86400</code>——边缘会按 300 秒 TTL 缓存，但五分钟和「永远旧版」不是一个量级。</p>
<p>结论：线上是对的。问题出在用户与线上之间那一层——Service Worker。</p>
<h2 id="二-旧-html-和新-css-天生不兼容"><a class="h-anchor" href="#二-旧-html-和新-css-天生不兼容">#</a>二、旧 HTML 和新 CSS 天生不兼容</h2>
<p>关键证据来自一个反直觉的实验：拿旧版本的 <code>?v=</code> 去请求线上 CSS，看返回的到底是什么。</p>
<p>v1.2.11 的 HTML 里，样式表链接是 <code>?v=e3eee9ac35</code>，对应的 integrity 是 <code>sha384-VjDaOBPv5yvcxSOy2hj6p4LhttRxcO5GRsLhNCOMvWnV2UQcK4aQiJoAezYmgkBB</code>。而现在请求这个旧 URL：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s <span class="tok-s">&#39;https://exia.de5.net/style.css?v=e3eee9ac35&#39;</span> -o /tmp/oldhash.css
<span class="tok-k">node</span> -e <span class="tok-s">&quot;const fs=require(&#39;fs&#39;),c=require(&#39;crypto&#39;);console.log(&#39;bytes&#39;,fs.statSync(&#39;/tmp/oldhash.css&#39;).size);console.log(&#39;sha384-&#39;+c.createHash(&#39;sha384&#39;).update(fs.readFileSync(&#39;/tmp/oldhash.css&#39;)).digest(&#39;base64&#39;))&quot;</span></code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">bytes 140545
sha384-u71AvBkysg63xcERbOMcG1dzSMDAfChSWoaZof+oy+3c/Xw1HQuhVnC0xV3wds6B</code></pre></div>
<p>返回的是<strong>新字节 140545</strong>，哈希和旧 HTML 里写死的 integrity 对不上。浏览器拿到这份 CSS 会直接因 SRI 校验失败而拒绝加载，整页退回无样式状态——这就是「风格乱」最刺眼的那一种形态。</p>
<p>换个角度：如果浏览器本地还存着旧 <code>?v=</code> 那份 immutable 副本，就不回源、直接用旧字节，页面渲染成上一版。两种路径都不对，区别只是乱法不同。</p>
<p>根子在于 <code>?v=</code> 是内容哈希、CSS 又标了 immutable，这套组合要求 <strong>HTML 必须是新的</strong>：HTML 是快照，CSS 是内容，快照过期了就一定错位。之前写<a href="/p/three-layer-cache">三层缓存怎么排</a>时把这个约束讲过——HTML 短 TTL、静态资源长 TTL 且带哈希，两层必须配套——但代码里留了个兜底在悄悄违反它。</p>
<p>这类失败最烦的地方在于，所有单点检查都是绿的：线上体检 146/0、干净浏览器截图全对、后台页 <code>no-store</code>、资源哈希正确。错的是<strong>弱网路径下才走的那 4 秒分支</strong>，而它恰好是给人擦屁股用的。和<a href="/p/success-but-not-through">接口说成功、业务其实没通</a>里那句判断一样：返回成功不等于事办成了，断言绿不等于用户看到的是那份绿。</p>
<h2 id="三-4-秒超时兜底"><a class="h-anchor" href="#三-4-秒超时兜底">#</a>三、4 秒超时兜底</h2>
<p><code>src/sw.js</code> 的 <code>networkFirst</code> 原本是这样：fetch 发出去，同时起一个 4000ms 定时器；4 秒内没回来就 <code>caches.match(req)</code> 取缓存里的 HTML 顶上，网络结果晚到也丢弃。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">var</span> timer = <span class="tok-f">setTimeout</span>(<span class="tok-k">function</span> () {
  done = <span class="tok-k">true</span>;
  caches.<span class="tok-f">match</span>(req).<span class="tok-f">then</span>(<span class="tok-k">function</span> (hit) { <span class="tok-f">resolve</span>(hit || <span class="tok-f">offline</span>()); });
}, <span class="tok-n">4000</span>);</code></pre></div>
<p>这个兜底是为了首屏观感——网络慢时先给点东西看。但它和上面的约束正面冲突：<strong>HTML 不是可以随便拿旧副本顶的资源</strong>。图片晚一秒没关系，HTML 里的资源哈希晚一版就是错位。</p>
<p>弱网环境下 4000ms 很容易触发。每次刷新都超时，每次都拿缓存里的旧 HTML，于是「刷多少次都一样」——不是用户没刷成功，是每次都被兜底送回了旧快照。</p>
<h2 id="四-改成只在真失败时回落"><a class="h-anchor" href="#四-改成只在真失败时回落">#</a>四、改成只在真失败时回落</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">function</span> <span class="tok-f">networkFirst</span>(req) {
  <span class="tok-k">return</span> <span class="tok-f">fetch</span>(req).<span class="tok-f">then</span>(<span class="tok-k">function</span> (res) {
    <span class="tok-k">if</span> (<span class="tok-f">fresh</span>(res)) {
      <span class="tok-k">var</span> copy = res.<span class="tok-f">clone</span>();
      caches.<span class="tok-f">open</span>(PAGES).<span class="tok-f">then</span>(<span class="tok-k">function</span> (c) {
        <span class="tok-k">return</span> c.<span class="tok-f">put</span>(req, copy).<span class="tok-f">then</span>(<span class="tok-k">function</span> () { <span class="tok-k">return</span> <span class="tok-f">trim</span>(PAGES, MAX_PAGES); });
      }).<span class="tok-k">catch</span>(<span class="tok-k">function</span> () {});
    }
    <span class="tok-k">return</span> res;
  }).<span class="tok-k">catch</span>(<span class="tok-k">function</span> () {
    <span class="tok-k">return</span> caches.<span class="tok-f">match</span>(req).<span class="tok-f">then</span>(<span class="tok-k">function</span> (hit) { <span class="tok-k">return</span> hit || <span class="tok-f">offline</span>(); })
      .<span class="tok-k">catch</span>(<span class="tok-k">function</span> () { <span class="tok-k">return</span> <span class="tok-f">offline</span>(); });
  });
}</code></pre></div>
<p>只有 fetch 抛错（断网、DNS、TLS）才回落缓存，缓存也没有就给离线页。网络慢就等着，不再拿旧 HTML 糊弄。这里接受一个取舍：弱网首屏会变慢，但换来的是「刷新一次就是新版」。</p>
<p>我特意没有改成「超时给一个不带资源哈希的简版 HTML」。那条路看着两全，实际是把问题挪了个位置：简版页面加载完还得再拉一次完整 HTML，弱网下等于把一次慢请求变成两次；而且简版本身也要有样式，样式从哪来又绕回同一个问题。也没有把超时时间从 4000ms 调大——调大只是让触发概率变低，4000ms 能触发的环境，6000ms 照样会触发，弱网不会因为你多等两秒就变好。<strong>要么不给旧快照，要么承认它会错位，中间没有折中</strong>。</p>
<p>改之前还核过一件事：SW 的缓存名带部署版本串，新版本激活时会清掉不带当前串的旧缓存。所以旧 HTML 不是永久赖在缓存里——问题是弱网下它每次都被优先取出来，清缓存那一刻之前，用户一直看到的是它。</p>
<p>顺带说明离线场景为什么仍然成立：缓存里那份旧 HTML 配的是同一个旧 <code>?v=</code> 的 CSS 缓存副本，两者年代一致，SRI 对得上，离线页面不会错位。错位只发生在「HTML 旧、CSS 新」这种混搭上，而超时兜底正是制造混搭的元凶。</p>
<h2 id="五-验真与发版"><a class="h-anchor" href="#五-验真与发版">#</a>五、验真与发版</h2>
<p>断言写在 <code>scripts/test-sw.mjs</code>，用正则把 <code>networkFirst</code> 函数体抠出来单独查：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> fn = <span class="tok-f">src</span>().<span class="tok-f">match</span>(/<span class="tok-k">function</span> networkFirst\(req\) \{([\s\S]*?)\n\}/)[<span class="tok-n">1</span>];
assert.<span class="tok-f">ok</span>(!/setTimeout/.<span class="tok-f">test</span>(fn), <span class="tok-s">&#39;networkFirst 里还有超时兜底&#39;</span>);
assert.<span class="tok-f">match</span>(fn, /\.<span class="tok-k">catch</span>\(<span class="tok-k">function</span> \(\) \{[\s\S]*caches\.match\(req\)/, <span class="tok-s">&#39;网络失败时没回落缓存&#39;</span>);
assert.<span class="tok-f">match</span>(fn, /<span class="tok-k">return</span> offline\(\)/, <span class="tok-s">&#39;缓存也没有时没给离线页&#39;</span>);</code></pre></div>
<p>按规矩先弄坏再看红：临时塞一个 <code>setTimeout</code>，断言报 FAIL；去掉后 pass。</p>
<div class="table-wrap"><table><thead><tr><th>检查</th><th>结果</th></tr></thead><tbody><tr><td><code>node scripts/test-sw.mjs</code></td><td>全绿</td></tr><tr><td><code>npm test</code></td><td>EXIT 0</td></tr><tr><td>部署前 <code>check:live</code> 基线</td><td>146 通过 / 0 失败</td></tr><tr><td>部署后即时 <code>check:live</code></td><td>143 通过 / 3 失败（ETag/304，缓存窗口假红）</td></tr><tr><td>窗口过后复跑</td><td>146 通过 / 0 失败</td></tr><tr><td>线上 <code>/sw.js</code></td><td><code>var CACHE = &quot;exia-mxhszogc&quot;</code>，函数体无 <code>setTimeout</code></td></tr></tbody></table></div>
<p>部署后即时那三条红是文档里记过的判例：<code>s-maxage=300</code> 窗口里 ETag/304 组的假红，没重发，等窗口过再验就全绿。线上 Version ID <code>c6f85f67-f729-4b5f-b438-df4f9712c2d2</code>，asset <code>mxhszogc</code>，发版 v1.2.14。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<ol><li>开发者工具 → Application → Service Workers，看当前 SW 的 <code>Cache Storage</code>，缓存名应带本次部署的版本串。</li><li>在 DevTools 的 Network 面板把节流调成 Slow 3G，刷新首页，确认拿到的是带新 <code>?v=</code> 的 HTML，不是缓存快照。</li><li><code>curl -s https://你的域名/sw.js | grep -c setTimeout</code>，应为 <code>0</code>；<code>grep &#39;var CACHE =&#39;</code> 应显示新版本串。</li><li>拿一个旧 <code>?v=</code> 请求 CSS，算 sha384，确认它等于当前 CSS 的哈希而不是旧 integrity 里的值——这正是「旧 HTML 必然错位」的证据。</li><li>跑 <code>node scripts/test-sw.mjs</code>，再临时往 <code>networkFirst</code> 里塞一个 <code>setTimeout</code>，确认断言报错，还原后恢复。</li></ol>
<p>标签：#cloudflare <a class="tag-inline" href="/tag/workers">#workers</a> <a class="tag-inline" href="/tag/javascript">#javascript</a> <a class="tag-inline" href="/tag/cache">#cache</a></p>', cover_body = '',
                 summary = '线上体检 146/0、干净浏览器每页都是新样式，用户那边却「刷新多少次还是上一版」。根因在 SW 的 `networkFirst`：导航 4000ms 没响应就 `caches.match()` 取旧 HTML 顶上。HTML 里的 `?v=` 和 integrity 是构建快照，旧 HTML 配新 CSS 字节 → SRI 失败整页无样式；配浏览器里 immutable 的旧 CSS → 渲染上一版。实测旧 `?v=e3eee9ac35` 现在返回 140545 B 的新字节、sha384 与旧 integrity 对不上。修法是砍掉超时分支，只在 fetch 真失败时回落缓存，慢总比旧好。断言守「函数体不许出现 setTimeout」，改坏复验红。发版 v1.2.14。', category = 'log',
                 published_at = '2027-04-07 01:00:00', updated_at = datetime('now')
  WHERE slug = 'sw-timeout-stale-html';

INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'sw-timeout-stale-html' AND t.name = 'cloudflare';
INSERT INTO tags (name) VALUES ('workers') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'sw-timeout-stale-html' AND t.name = 'workers';
INSERT INTO tags (name) VALUES ('javascript') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'sw-timeout-stale-html' AND t.name = 'javascript';
INSERT INTO tags (name) VALUES ('cache') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'sw-timeout-stale-html' AND t.name = 'cache';
