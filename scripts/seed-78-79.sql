-- 由 scripts/seed-78-79.mjs 生成，勿手改
-- 第 78~79 篇：每周两篇（周六 / 周三 09:00 北京时间 = 01:00 UTC），重放幂等
-- INSERT 带 html_content / cover_body：与 src/api.js 新建路径同口径

INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('theme-no-localstorage-theme', '主题不再读 localStorage：把旧 HTML 复活的最后一个入口掐掉', '## 结论

「打开正常、刷新就乱」的链条里有**两个入口**：一个在服务端——旧 HTML 内联的主题白名单；一个在浏览器——`localStorage` 里多年积攒的旧主题 id。上一轮把 `stale-while-revalidate` 从 86400 砍到 60 秒，压住的是前一个；这一轮直接把后一个拆掉：主题引导不再读 `localStorage.x_theme`。

改动落在 `src/themeboot.js`，核心只有两行。改之前：

```js
var t=null,m=null;
try{t=localStorage.getItem(''x_theme'');m=localStorage.getItem(''x_mode'')}catch(e){}
t=pv||t||g.theme||''paper'';
if(ids.length&&ids.indexOf(t)<0)t=g.theme||''paper'';
```

改之后：

```js
var m=null;
try{m=localStorage.getItem(''x_mode'')}catch(e){}
var t=pv||g.theme||''anzhiyu'';
```

主题只认服务端下发的当前值 `g.theme`，加上显式的 `?theme=` 预览；明暗三档 `x_mode` 是有意的交互，原样保留。

## 一、为什么砍缓存窗口还不够

[打开正常、刷新就乱](/p/stale-html-two-sources)那篇把成因拆成了三层，其中第三层是：旧 HTML 里的 `THEME_BOOT` 带着**部署当时**的 `__THEME_IDS__` 白名单，浏览器里存着的已下架 id 用这份老名单过了校验，`data-theme` 被写成一套没有 CSS 的皮肤，`:root[data-theme="anzhiyu"] main.home .picks{display:none}` 随之失效，精选区显形。

`stale-while-revalidate` 86400→60 只是把这个窗口从一天压到一分钟。但 HTML 的 `s-maxage` 仍是 300 秒，也就是说每次部署后的五分钟内，老副本在任何节点都还是合法的；跨地域传播时 60 秒也不算宽裕。只要「老名单能判新 id」这条逻辑还在，就总有一个时间窗能触发降级。

真正该问的是：**为什么浏览器里的一个历史偏好，能决定服务端当前 CSS 的解读方式？**

答案没有道理，它是九套主题时代的残留。站点现在只有 `anzhiyu` 一套，`INLINE_THEMES=[''anzhiyu'']`，没有风格切换入口，只有页脚的明暗三档。`x_theme` 这个键早就没有写入方了——它只被读，不被写。一个只被读的旧键，却能把整站带进没有样式的状态，这本身就是该删的东西。

## 二、拆掉的到底是哪一步

把原来的表达式拆开看，它做了四件事：

| 片段 | 作用 | 现在还需要吗 |
|---|---|---|
| `pv` | `?theme=<id>` 临时预览 | 保留，调试入口 |
| `t=localStorage.getItem(''x_theme'')` | 读本地主题偏好 | **删**，已无写入方 |
| `g.theme` | 服务端下发的站点当前主题 | 保留，主题唯一真源 |
| `ids.indexOf(t)<0 → g.theme` | 用随 HTML 缓存的名单校验偏好 | 不再需要——偏好已不存在 |

删掉第二行之后，第三行和第四行的关系也变了：`ids` 现在只服务于 `pv` 的预览校验，不再参与决定常规访问的 `data-theme`。这意味着即便某份 stale HTML 里的白名单还是九套时代的老名单，它最多影响一个显式输入的 `?theme=`——那是用户当场敲的，不是历史残留，误判了刷新一次就没了。

值得单独说的是兜底值从 `''paper''` 变成了 `''anzhiyu''`。九套时代默认主题是纸韵，现在的站点默认只有安知鱼。旧代码在 `g.theme` 缺失时把 `data-theme` 写成 `paper`，而主表里早就没有 `paper` 的变量块；这又是一处「代码还在，样式已删」的错位。新值直接写死当前主题，和 `SITE_THEME` 同源。

## 三、一个被引爆的旧指纹

改完跑 `npm test`，挂在一个看似无关的地方：

```text
AssertionError [ERR_ASSERTION]: 服务端引导脚本缺 localStorage.getItem(''x_theme'')
    at scripts/test-admin-nav.mjs:204
```

`test-admin-nav.mjs` 拿 `"localStorage.getItem(''x_theme'')"` 当**指纹**，判断主题引导脚本有没有被注入到统计页和健康检查页。脚本里删掉了这句，指纹自然就断了——功能没坏，是断言认错了标记。

这类断言有个通病：它检查的是「实现长什么样」，不是「行为对不对」。实现一改，它就红，红得毫无信息量。修法是把指纹换成同样必备、且这次没被删的 `localStorage.getItem(''x_mode'')`——明暗三档还在三页生效，拿它当标记既准确又稳定。第 7 节那段注释也一并改掉，否则下一个人会照着「首帧前读 localStorage 偏好」的旧描述，把 `x_theme` 再加回来。

同一处逻辑在 `scripts/shot-audit.mjs` / `scripts/shots.mjs` 里还有 `setItem(''x_theme'',''paper'')`，是截图脚本模拟主题用的。现在写了也没人读，但无害，留着不动——删它属于另一件事，不该混在这次改动里。

## 四、断言怎么锁

新增 `scripts/test-theme-contract.mjs` 的 `TC-48`，三条判据：

```js
t(''TC-48 [P-148] 引导不读 x_theme，陈旧主题 id 无法复活'', () => {
  assert.doesNotMatch(THEME_BOOT, /getItem\(\s*[''"]x_theme[''"]\s*\)/,
    ''引导脚本又读 x_theme 了：旧 id 会随 stale HTML 复活'');
  for (const stale of [''tessera'', ''paper'', ''ink'', ''zzzz'']) {
    const { attrs, created } = boot({ x_theme: stale }, '''', siteDefaults);
    assert.equal(attrs[''data-theme''], DEFAULT_THEME, `陈旧主题 id ${stale} 不应改写 data-theme`);
    assert.equal(created.length, 0, `${stale} 不该触发独立主题 CSS 请求`);
  }
  const dark = boot({ x_theme: ''paper'', x_mode: ''dark'' }, '''', siteDefaults);
  assert.equal(dark.attrs[''data-mode''], ''dark'', ''x_mode 是真功能，必须继续生效'');
});
```

第一条守源码，后两条守行为。第三条是专门留的反向闸门——如果哪天有人图省事把整个 `try{...}catch` 一起删了，`x_mode` 会跟着没了，页脚的明暗三档在三页之间跳回系统色，那就是另一个「别的页黑、这三页白」。

改坏验证做了两遍：把 `x_theme` 读取恢复，TC-48 立刻红（47 通过 1 失败）；还原，48 通过 0 失败。全量 `npm test` EXIT 0，`check:browser` 22 通过 0 失败。

## 五、剩下的架构遗留

这次拆的是本地入口，**服务端入口还在**：`__THEME_IDS__` 和 `__THEME_DEFAULT__` 仍然是内联脚本的一部分，随 HTML 一起进边缘缓存。如果哪天服务端真的换了站点主题，老 HTML 里的 `g.theme` 仍是旧值，会重新带出一套不匹配的 `data-theme`。当前站点主题固定、不提供切换入口，所以这个窗口暂时打不开。

彻底解的方向是把主题专属规则从 `[data-theme="anzhiyu"]` 选择器里提出来，变成 `:root` 上的基准样式——CSS 不再依赖 `data-theme` 属性的值，HTML 再旧也只有一个渲染结果。那要动整张主样式表的结构，还要重跑 SRI、体积预算和全部视觉断言，属于单独的一次大改。记在 P-148 里，这次没做。

## 六、复现条件与验证

要复现修复前的现象：

1. 让浏览器 `localStorage.x_theme` 存一个已下架 id，比如 `tessera`；
2. 让服务端下发一份白名单仍含 `tessera` 的旧 HTML（把 `stale-while-revalidate` 暂时调回大值，或直接用那份 HTML 文件起本地服务）；
3. 刷新首页，看 `getComputedStyle(document.querySelector(''main.home .picks'')).display`——`block` 是降级态，`none` 才是正常。

修复后第 1 步失效：不管 `x_theme` 存什么，脚本都不读它。TC-48 用 `node:vm` 的沙箱直接跑 `THEME_BOOT`，把四个陈旧 id 逐个塞进模拟的 `localStorage`，这是不需要真浏览器就能锁住回归的路径。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>「打开正常、刷新就乱」的链条里有<strong>两个入口</strong>：一个在服务端——旧 HTML 内联的主题白名单；一个在浏览器——<code>localStorage</code> 里多年积攒的旧主题 id。上一轮把 <code>stale-while-revalidate</code> 从 86400 砍到 60 秒，压住的是前一个；这一轮直接把后一个拆掉：主题引导不再读 <code>localStorage.x_theme</code>。</p>
<p>改动落在 <code>src/themeboot.js</code>，核心只有两行。改之前：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">var</span> t=<span class="tok-k">null</span>,m=<span class="tok-k">null</span>;
<span class="tok-k">try</span>{t=localStorage.<span class="tok-f">getItem</span>(<span class="tok-s">&#39;x_theme&#39;</span>);m=localStorage.<span class="tok-f">getItem</span>(<span class="tok-s">&#39;x_mode&#39;</span>)}<span class="tok-k">catch</span>(e){}
t=pv||t||g.theme||<span class="tok-s">&#39;paper&#39;</span>;
<span class="tok-k">if</span>(ids.length&amp;&amp;ids.<span class="tok-f">indexOf</span>(t)&lt;<span class="tok-n">0</span>)t=g.theme||<span class="tok-s">&#39;paper&#39;</span>;</code></pre></div>
<p>改之后：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">var</span> m=<span class="tok-k">null</span>;
<span class="tok-k">try</span>{m=localStorage.<span class="tok-f">getItem</span>(<span class="tok-s">&#39;x_mode&#39;</span>)}<span class="tok-k">catch</span>(e){}
<span class="tok-k">var</span> t=pv||g.theme||<span class="tok-s">&#39;anzhiyu&#39;</span>;</code></pre></div>
<p>主题只认服务端下发的当前值 <code>g.theme</code>，加上显式的 <code>?theme=</code> 预览；明暗三档 <code>x_mode</code> 是有意的交互，原样保留。</p>
<h2 id="一-为什么砍缓存窗口还不够"><a class="h-anchor" href="#一-为什么砍缓存窗口还不够">#</a>一、为什么砍缓存窗口还不够</h2>
<p><a href="/p/stale-html-two-sources">打开正常、刷新就乱</a>那篇把成因拆成了三层，其中第三层是：旧 HTML 里的 <code>THEME_BOOT</code> 带着<strong>部署当时</strong>的 <code>__THEME_IDS__</code> 白名单，浏览器里存着的已下架 id 用这份老名单过了校验，<code>data-theme</code> 被写成一套没有 CSS 的皮肤，<code>:root[data-theme=&quot;anzhiyu&quot;] main.home .picks{display:none}</code> 随之失效，精选区显形。</p>
<p><code>stale-while-revalidate</code> 86400→60 只是把这个窗口从一天压到一分钟。但 HTML 的 <code>s-maxage</code> 仍是 300 秒，也就是说每次部署后的五分钟内，老副本在任何节点都还是合法的；跨地域传播时 60 秒也不算宽裕。只要「老名单能判新 id」这条逻辑还在，就总有一个时间窗能触发降级。</p>
<p>真正该问的是：<strong>为什么浏览器里的一个历史偏好，能决定服务端当前 CSS 的解读方式？</strong></p>
<p>答案没有道理，它是九套主题时代的残留。站点现在只有 <code>anzhiyu</code> 一套，<code>INLINE_THEMES=[&#39;anzhiyu&#39;]</code>，没有风格切换入口，只有页脚的明暗三档。<code>x_theme</code> 这个键早就没有写入方了——它只被读，不被写。一个只被读的旧键，却能把整站带进没有样式的状态，这本身就是该删的东西。</p>
<h2 id="二-拆掉的到底是哪一步"><a class="h-anchor" href="#二-拆掉的到底是哪一步">#</a>二、拆掉的到底是哪一步</h2>
<p>把原来的表达式拆开看，它做了四件事：</p>
<div class="table-wrap"><table><thead><tr><th>片段</th><th>作用</th><th>现在还需要吗</th></tr></thead><tbody><tr><td><code>pv</code></td><td><code>?theme=&lt;id&gt;</code> 临时预览</td><td>保留，调试入口</td></tr><tr><td><code>t=localStorage.getItem(&#39;x_theme&#39;)</code></td><td>读本地主题偏好</td><td><strong>删</strong>，已无写入方</td></tr><tr><td><code>g.theme</code></td><td>服务端下发的站点当前主题</td><td>保留，主题唯一真源</td></tr><tr><td><code>ids.indexOf(t)&lt;0 → g.theme</code></td><td>用随 HTML 缓存的名单校验偏好</td><td>不再需要——偏好已不存在</td></tr></tbody></table></div>
<p>删掉第二行之后，第三行和第四行的关系也变了：<code>ids</code> 现在只服务于 <code>pv</code> 的预览校验，不再参与决定常规访问的 <code>data-theme</code>。这意味着即便某份 stale HTML 里的白名单还是九套时代的老名单，它最多影响一个显式输入的 <code>?theme=</code>——那是用户当场敲的，不是历史残留，误判了刷新一次就没了。</p>
<p>值得单独说的是兜底值从 <code>&#39;paper&#39;</code> 变成了 <code>&#39;anzhiyu&#39;</code>。九套时代默认主题是纸韵，现在的站点默认只有安知鱼。旧代码在 <code>g.theme</code> 缺失时把 <code>data-theme</code> 写成 <code>paper</code>，而主表里早就没有 <code>paper</code> 的变量块；这又是一处「代码还在，样式已删」的错位。新值直接写死当前主题，和 <code>SITE_THEME</code> 同源。</p>
<h2 id="三-一个被引爆的旧指纹"><a class="h-anchor" href="#三-一个被引爆的旧指纹">#</a>三、一个被引爆的旧指纹</h2>
<p>改完跑 <code>npm test</code>，挂在一个看似无关的地方：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">AssertionError [ERR_ASSERTION]: 服务端引导脚本缺 localStorage.getItem(&#39;x_theme&#39;)
    at scripts/test-admin-nav.mjs:204</code></pre></div>
<p><code>test-admin-nav.mjs</code> 拿 <code>&quot;localStorage.getItem(&#39;x_theme&#39;)&quot;</code> 当<strong>指纹</strong>，判断主题引导脚本有没有被注入到统计页和健康检查页。脚本里删掉了这句，指纹自然就断了——功能没坏，是断言认错了标记。</p>
<p>这类断言有个通病：它检查的是「实现长什么样」，不是「行为对不对」。实现一改，它就红，红得毫无信息量。修法是把指纹换成同样必备、且这次没被删的 <code>localStorage.getItem(&#39;x_mode&#39;)</code>——明暗三档还在三页生效，拿它当标记既准确又稳定。第 7 节那段注释也一并改掉，否则下一个人会照着「首帧前读 localStorage 偏好」的旧描述，把 <code>x_theme</code> 再加回来。</p>
<p>同一处逻辑在 <code>scripts/shot-audit.mjs</code> / <code>scripts/shots.mjs</code> 里还有 <code>setItem(&#39;x_theme&#39;,&#39;paper&#39;)</code>，是截图脚本模拟主题用的。现在写了也没人读，但无害，留着不动——删它属于另一件事，不该混在这次改动里。</p>
<h2 id="四-断言怎么锁"><a class="h-anchor" href="#四-断言怎么锁">#</a>四、断言怎么锁</h2>
<p>新增 <code>scripts/test-theme-contract.mjs</code> 的 <code>TC-48</code>，三条判据：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">t</span>(<span class="tok-s">&#39;TC-48 [P-148] 引导不读 x_theme，陈旧主题 id 无法复活&#39;</span>, () =&gt; {
  assert.<span class="tok-f">doesNotMatch</span>(THEME_BOOT, /getItem\(\s*[<span class="tok-s">&#39;&quot;]x_theme[&#39;</span>&quot;]\s*\)/,
    <span class="tok-s">&#39;引导脚本又读 x_theme 了：旧 id 会随 stale HTML 复活&#39;</span>);
  <span class="tok-k">for</span> (<span class="tok-k">const</span> stale <span class="tok-k">of</span> [<span class="tok-s">&#39;tessera&#39;</span>, <span class="tok-s">&#39;paper&#39;</span>, <span class="tok-s">&#39;ink&#39;</span>, <span class="tok-s">&#39;zzzz&#39;</span>]) {
    <span class="tok-k">const</span> { attrs, created } = <span class="tok-f">boot</span>({ x_theme: stale }, <span class="tok-s">&#39;&#39;</span>, siteDefaults);
    assert.<span class="tok-f">equal</span>(attrs[<span class="tok-s">&#39;data-theme&#39;</span>], DEFAULT_THEME, <span class="tok-s">`陈旧主题 id ${stale} 不应改写 data-theme`</span>);
    assert.<span class="tok-f">equal</span>(created.length, <span class="tok-n">0</span>, <span class="tok-s">`${stale} 不该触发独立主题 CSS 请求`</span>);
  }
  <span class="tok-k">const</span> dark = <span class="tok-f">boot</span>({ x_theme: <span class="tok-s">&#39;paper&#39;</span>, x_mode: <span class="tok-s">&#39;dark&#39;</span> }, <span class="tok-s">&#39;&#39;</span>, siteDefaults);
  assert.<span class="tok-f">equal</span>(dark.attrs[<span class="tok-s">&#39;data-mode&#39;</span>], <span class="tok-s">&#39;dark&#39;</span>, <span class="tok-s">&#39;x_mode 是真功能，必须继续生效&#39;</span>);
});</code></pre></div>
<p>第一条守源码，后两条守行为。第三条是专门留的反向闸门——如果哪天有人图省事把整个 <code>try{...}catch</code> 一起删了，<code>x_mode</code> 会跟着没了，页脚的明暗三档在三页之间跳回系统色，那就是另一个「别的页黑、这三页白」。</p>
<p>改坏验证做了两遍：把 <code>x_theme</code> 读取恢复，TC-48 立刻红（47 通过 1 失败）；还原，48 通过 0 失败。全量 <code>npm test</code> EXIT 0，<code>check:browser</code> 22 通过 0 失败。</p>
<h2 id="五-剩下的架构遗留"><a class="h-anchor" href="#五-剩下的架构遗留">#</a>五、剩下的架构遗留</h2>
<p>这次拆的是本地入口，<strong>服务端入口还在</strong>：<code>__THEME_IDS__</code> 和 <code>__THEME_DEFAULT__</code> 仍然是内联脚本的一部分，随 HTML 一起进边缘缓存。如果哪天服务端真的换了站点主题，老 HTML 里的 <code>g.theme</code> 仍是旧值，会重新带出一套不匹配的 <code>data-theme</code>。当前站点主题固定、不提供切换入口，所以这个窗口暂时打不开。</p>
<p>彻底解的方向是把主题专属规则从 <code>[data-theme=&quot;anzhiyu&quot;]</code> 选择器里提出来，变成 <code>:root</code> 上的基准样式——CSS 不再依赖 <code>data-theme</code> 属性的值，HTML 再旧也只有一个渲染结果。那要动整张主样式表的结构，还要重跑 SRI、体积预算和全部视觉断言，属于单独的一次大改。记在 P-148 里，这次没做。</p>
<h2 id="六-复现条件与验证"><a class="h-anchor" href="#六-复现条件与验证">#</a>六、复现条件与验证</h2>
<p>要复现修复前的现象：</p>
<ol><li>让浏览器 <code>localStorage.x_theme</code> 存一个已下架 id，比如 <code>tessera</code>；</li><li>让服务端下发一份白名单仍含 <code>tessera</code> 的旧 HTML（把 <code>stale-while-revalidate</code> 暂时调回大值，或直接用那份 HTML 文件起本地服务）；</li><li>刷新首页，看 <code>getComputedStyle(document.querySelector(&#39;main.home .picks&#39;)).display</code>——<code>block</code> 是降级态，<code>none</code> 才是正常。</li></ol>
<p>修复后第 1 步失效：不管 <code>x_theme</code> 存什么，脚本都不读它。TC-48 用 <code>node:vm</code> 的沙箱直接跑 <code>THEME_BOOT</code>，把四个陈旧 id 逐个塞进模拟的 <code>localStorage</code>，这是不需要真浏览器就能锁住回归的路径。</p>', '', 'log', '刷新后整站降级的链条有两个入口：服务端旧 HTML 内联的主题白名单，以及浏览器 localStorage 里多年积攒的旧主题 id。把 stale-while-revalidate 从 86400 砍到 60 只压住了前者；这次直接拆掉后者——主题引导不再读 x_theme，只认服务端下发的当前值 + 显式 ?theme= 预览，明暗三档 x_mode 保留。改动两行，却引爆了 test-admin-nav 拿 x_theme 当注入指纹的旧断言，同步换成 x_mode。新增 TC-48：源码不得读 x_theme、四个陈旧 id 都不能改写 data-theme、x_mode 仍生效；改坏实测红、还原绿。剩余架构遗留是 __THEME_IDS__ 仍随 HTML 缓存，彻底解要把主题规则提到 :root。',
        '', 0, 0, 0, 1, '2027-04-17 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '主题不再读 localStorage：把旧 HTML 复活的最后一个入口掐掉', content = '## 结论

「打开正常、刷新就乱」的链条里有**两个入口**：一个在服务端——旧 HTML 内联的主题白名单；一个在浏览器——`localStorage` 里多年积攒的旧主题 id。上一轮把 `stale-while-revalidate` 从 86400 砍到 60 秒，压住的是前一个；这一轮直接把后一个拆掉：主题引导不再读 `localStorage.x_theme`。

改动落在 `src/themeboot.js`，核心只有两行。改之前：

```js
var t=null,m=null;
try{t=localStorage.getItem(''x_theme'');m=localStorage.getItem(''x_mode'')}catch(e){}
t=pv||t||g.theme||''paper'';
if(ids.length&&ids.indexOf(t)<0)t=g.theme||''paper'';
```

改之后：

```js
var m=null;
try{m=localStorage.getItem(''x_mode'')}catch(e){}
var t=pv||g.theme||''anzhiyu'';
```

主题只认服务端下发的当前值 `g.theme`，加上显式的 `?theme=` 预览；明暗三档 `x_mode` 是有意的交互，原样保留。

## 一、为什么砍缓存窗口还不够

[打开正常、刷新就乱](/p/stale-html-two-sources)那篇把成因拆成了三层，其中第三层是：旧 HTML 里的 `THEME_BOOT` 带着**部署当时**的 `__THEME_IDS__` 白名单，浏览器里存着的已下架 id 用这份老名单过了校验，`data-theme` 被写成一套没有 CSS 的皮肤，`:root[data-theme="anzhiyu"] main.home .picks{display:none}` 随之失效，精选区显形。

`stale-while-revalidate` 86400→60 只是把这个窗口从一天压到一分钟。但 HTML 的 `s-maxage` 仍是 300 秒，也就是说每次部署后的五分钟内，老副本在任何节点都还是合法的；跨地域传播时 60 秒也不算宽裕。只要「老名单能判新 id」这条逻辑还在，就总有一个时间窗能触发降级。

真正该问的是：**为什么浏览器里的一个历史偏好，能决定服务端当前 CSS 的解读方式？**

答案没有道理，它是九套主题时代的残留。站点现在只有 `anzhiyu` 一套，`INLINE_THEMES=[''anzhiyu'']`，没有风格切换入口，只有页脚的明暗三档。`x_theme` 这个键早就没有写入方了——它只被读，不被写。一个只被读的旧键，却能把整站带进没有样式的状态，这本身就是该删的东西。

## 二、拆掉的到底是哪一步

把原来的表达式拆开看，它做了四件事：

| 片段 | 作用 | 现在还需要吗 |
|---|---|---|
| `pv` | `?theme=<id>` 临时预览 | 保留，调试入口 |
| `t=localStorage.getItem(''x_theme'')` | 读本地主题偏好 | **删**，已无写入方 |
| `g.theme` | 服务端下发的站点当前主题 | 保留，主题唯一真源 |
| `ids.indexOf(t)<0 → g.theme` | 用随 HTML 缓存的名单校验偏好 | 不再需要——偏好已不存在 |

删掉第二行之后，第三行和第四行的关系也变了：`ids` 现在只服务于 `pv` 的预览校验，不再参与决定常规访问的 `data-theme`。这意味着即便某份 stale HTML 里的白名单还是九套时代的老名单，它最多影响一个显式输入的 `?theme=`——那是用户当场敲的，不是历史残留，误判了刷新一次就没了。

值得单独说的是兜底值从 `''paper''` 变成了 `''anzhiyu''`。九套时代默认主题是纸韵，现在的站点默认只有安知鱼。旧代码在 `g.theme` 缺失时把 `data-theme` 写成 `paper`，而主表里早就没有 `paper` 的变量块；这又是一处「代码还在，样式已删」的错位。新值直接写死当前主题，和 `SITE_THEME` 同源。

## 三、一个被引爆的旧指纹

改完跑 `npm test`，挂在一个看似无关的地方：

```text
AssertionError [ERR_ASSERTION]: 服务端引导脚本缺 localStorage.getItem(''x_theme'')
    at scripts/test-admin-nav.mjs:204
```

`test-admin-nav.mjs` 拿 `"localStorage.getItem(''x_theme'')"` 当**指纹**，判断主题引导脚本有没有被注入到统计页和健康检查页。脚本里删掉了这句，指纹自然就断了——功能没坏，是断言认错了标记。

这类断言有个通病：它检查的是「实现长什么样」，不是「行为对不对」。实现一改，它就红，红得毫无信息量。修法是把指纹换成同样必备、且这次没被删的 `localStorage.getItem(''x_mode'')`——明暗三档还在三页生效，拿它当标记既准确又稳定。第 7 节那段注释也一并改掉，否则下一个人会照着「首帧前读 localStorage 偏好」的旧描述，把 `x_theme` 再加回来。

同一处逻辑在 `scripts/shot-audit.mjs` / `scripts/shots.mjs` 里还有 `setItem(''x_theme'',''paper'')`，是截图脚本模拟主题用的。现在写了也没人读，但无害，留着不动——删它属于另一件事，不该混在这次改动里。

## 四、断言怎么锁

新增 `scripts/test-theme-contract.mjs` 的 `TC-48`，三条判据：

```js
t(''TC-48 [P-148] 引导不读 x_theme，陈旧主题 id 无法复活'', () => {
  assert.doesNotMatch(THEME_BOOT, /getItem\(\s*[''"]x_theme[''"]\s*\)/,
    ''引导脚本又读 x_theme 了：旧 id 会随 stale HTML 复活'');
  for (const stale of [''tessera'', ''paper'', ''ink'', ''zzzz'']) {
    const { attrs, created } = boot({ x_theme: stale }, '''', siteDefaults);
    assert.equal(attrs[''data-theme''], DEFAULT_THEME, `陈旧主题 id ${stale} 不应改写 data-theme`);
    assert.equal(created.length, 0, `${stale} 不该触发独立主题 CSS 请求`);
  }
  const dark = boot({ x_theme: ''paper'', x_mode: ''dark'' }, '''', siteDefaults);
  assert.equal(dark.attrs[''data-mode''], ''dark'', ''x_mode 是真功能，必须继续生效'');
});
```

第一条守源码，后两条守行为。第三条是专门留的反向闸门——如果哪天有人图省事把整个 `try{...}catch` 一起删了，`x_mode` 会跟着没了，页脚的明暗三档在三页之间跳回系统色，那就是另一个「别的页黑、这三页白」。

改坏验证做了两遍：把 `x_theme` 读取恢复，TC-48 立刻红（47 通过 1 失败）；还原，48 通过 0 失败。全量 `npm test` EXIT 0，`check:browser` 22 通过 0 失败。

## 五、剩下的架构遗留

这次拆的是本地入口，**服务端入口还在**：`__THEME_IDS__` 和 `__THEME_DEFAULT__` 仍然是内联脚本的一部分，随 HTML 一起进边缘缓存。如果哪天服务端真的换了站点主题，老 HTML 里的 `g.theme` 仍是旧值，会重新带出一套不匹配的 `data-theme`。当前站点主题固定、不提供切换入口，所以这个窗口暂时打不开。

彻底解的方向是把主题专属规则从 `[data-theme="anzhiyu"]` 选择器里提出来，变成 `:root` 上的基准样式——CSS 不再依赖 `data-theme` 属性的值，HTML 再旧也只有一个渲染结果。那要动整张主样式表的结构，还要重跑 SRI、体积预算和全部视觉断言，属于单独的一次大改。记在 P-148 里，这次没做。

## 六、复现条件与验证

要复现修复前的现象：

1. 让浏览器 `localStorage.x_theme` 存一个已下架 id，比如 `tessera`；
2. 让服务端下发一份白名单仍含 `tessera` 的旧 HTML（把 `stale-while-revalidate` 暂时调回大值，或直接用那份 HTML 文件起本地服务）；
3. 刷新首页，看 `getComputedStyle(document.querySelector(''main.home .picks'')).display`——`block` 是降级态，`none` 才是正常。

修复后第 1 步失效：不管 `x_theme` 存什么，脚本都不读它。TC-48 用 `node:vm` 的沙箱直接跑 `THEME_BOOT`，把四个陈旧 id 逐个塞进模拟的 `localStorage`，这是不需要真浏览器就能锁住回归的路径。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>「打开正常、刷新就乱」的链条里有<strong>两个入口</strong>：一个在服务端——旧 HTML 内联的主题白名单；一个在浏览器——<code>localStorage</code> 里多年积攒的旧主题 id。上一轮把 <code>stale-while-revalidate</code> 从 86400 砍到 60 秒，压住的是前一个；这一轮直接把后一个拆掉：主题引导不再读 <code>localStorage.x_theme</code>。</p>
<p>改动落在 <code>src/themeboot.js</code>，核心只有两行。改之前：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">var</span> t=<span class="tok-k">null</span>,m=<span class="tok-k">null</span>;
<span class="tok-k">try</span>{t=localStorage.<span class="tok-f">getItem</span>(<span class="tok-s">&#39;x_theme&#39;</span>);m=localStorage.<span class="tok-f">getItem</span>(<span class="tok-s">&#39;x_mode&#39;</span>)}<span class="tok-k">catch</span>(e){}
t=pv||t||g.theme||<span class="tok-s">&#39;paper&#39;</span>;
<span class="tok-k">if</span>(ids.length&amp;&amp;ids.<span class="tok-f">indexOf</span>(t)&lt;<span class="tok-n">0</span>)t=g.theme||<span class="tok-s">&#39;paper&#39;</span>;</code></pre></div>
<p>改之后：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">var</span> m=<span class="tok-k">null</span>;
<span class="tok-k">try</span>{m=localStorage.<span class="tok-f">getItem</span>(<span class="tok-s">&#39;x_mode&#39;</span>)}<span class="tok-k">catch</span>(e){}
<span class="tok-k">var</span> t=pv||g.theme||<span class="tok-s">&#39;anzhiyu&#39;</span>;</code></pre></div>
<p>主题只认服务端下发的当前值 <code>g.theme</code>，加上显式的 <code>?theme=</code> 预览；明暗三档 <code>x_mode</code> 是有意的交互，原样保留。</p>
<h2 id="一-为什么砍缓存窗口还不够"><a class="h-anchor" href="#一-为什么砍缓存窗口还不够">#</a>一、为什么砍缓存窗口还不够</h2>
<p><a href="/p/stale-html-two-sources">打开正常、刷新就乱</a>那篇把成因拆成了三层，其中第三层是：旧 HTML 里的 <code>THEME_BOOT</code> 带着<strong>部署当时</strong>的 <code>__THEME_IDS__</code> 白名单，浏览器里存着的已下架 id 用这份老名单过了校验，<code>data-theme</code> 被写成一套没有 CSS 的皮肤，<code>:root[data-theme=&quot;anzhiyu&quot;] main.home .picks{display:none}</code> 随之失效，精选区显形。</p>
<p><code>stale-while-revalidate</code> 86400→60 只是把这个窗口从一天压到一分钟。但 HTML 的 <code>s-maxage</code> 仍是 300 秒，也就是说每次部署后的五分钟内，老副本在任何节点都还是合法的；跨地域传播时 60 秒也不算宽裕。只要「老名单能判新 id」这条逻辑还在，就总有一个时间窗能触发降级。</p>
<p>真正该问的是：<strong>为什么浏览器里的一个历史偏好，能决定服务端当前 CSS 的解读方式？</strong></p>
<p>答案没有道理，它是九套主题时代的残留。站点现在只有 <code>anzhiyu</code> 一套，<code>INLINE_THEMES=[&#39;anzhiyu&#39;]</code>，没有风格切换入口，只有页脚的明暗三档。<code>x_theme</code> 这个键早就没有写入方了——它只被读，不被写。一个只被读的旧键，却能把整站带进没有样式的状态，这本身就是该删的东西。</p>
<h2 id="二-拆掉的到底是哪一步"><a class="h-anchor" href="#二-拆掉的到底是哪一步">#</a>二、拆掉的到底是哪一步</h2>
<p>把原来的表达式拆开看，它做了四件事：</p>
<div class="table-wrap"><table><thead><tr><th>片段</th><th>作用</th><th>现在还需要吗</th></tr></thead><tbody><tr><td><code>pv</code></td><td><code>?theme=&lt;id&gt;</code> 临时预览</td><td>保留，调试入口</td></tr><tr><td><code>t=localStorage.getItem(&#39;x_theme&#39;)</code></td><td>读本地主题偏好</td><td><strong>删</strong>，已无写入方</td></tr><tr><td><code>g.theme</code></td><td>服务端下发的站点当前主题</td><td>保留，主题唯一真源</td></tr><tr><td><code>ids.indexOf(t)&lt;0 → g.theme</code></td><td>用随 HTML 缓存的名单校验偏好</td><td>不再需要——偏好已不存在</td></tr></tbody></table></div>
<p>删掉第二行之后，第三行和第四行的关系也变了：<code>ids</code> 现在只服务于 <code>pv</code> 的预览校验，不再参与决定常规访问的 <code>data-theme</code>。这意味着即便某份 stale HTML 里的白名单还是九套时代的老名单，它最多影响一个显式输入的 <code>?theme=</code>——那是用户当场敲的，不是历史残留，误判了刷新一次就没了。</p>
<p>值得单独说的是兜底值从 <code>&#39;paper&#39;</code> 变成了 <code>&#39;anzhiyu&#39;</code>。九套时代默认主题是纸韵，现在的站点默认只有安知鱼。旧代码在 <code>g.theme</code> 缺失时把 <code>data-theme</code> 写成 <code>paper</code>，而主表里早就没有 <code>paper</code> 的变量块；这又是一处「代码还在，样式已删」的错位。新值直接写死当前主题，和 <code>SITE_THEME</code> 同源。</p>
<h2 id="三-一个被引爆的旧指纹"><a class="h-anchor" href="#三-一个被引爆的旧指纹">#</a>三、一个被引爆的旧指纹</h2>
<p>改完跑 <code>npm test</code>，挂在一个看似无关的地方：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">AssertionError [ERR_ASSERTION]: 服务端引导脚本缺 localStorage.getItem(&#39;x_theme&#39;)
    at scripts/test-admin-nav.mjs:204</code></pre></div>
<p><code>test-admin-nav.mjs</code> 拿 <code>&quot;localStorage.getItem(&#39;x_theme&#39;)&quot;</code> 当<strong>指纹</strong>，判断主题引导脚本有没有被注入到统计页和健康检查页。脚本里删掉了这句，指纹自然就断了——功能没坏，是断言认错了标记。</p>
<p>这类断言有个通病：它检查的是「实现长什么样」，不是「行为对不对」。实现一改，它就红，红得毫无信息量。修法是把指纹换成同样必备、且这次没被删的 <code>localStorage.getItem(&#39;x_mode&#39;)</code>——明暗三档还在三页生效，拿它当标记既准确又稳定。第 7 节那段注释也一并改掉，否则下一个人会照着「首帧前读 localStorage 偏好」的旧描述，把 <code>x_theme</code> 再加回来。</p>
<p>同一处逻辑在 <code>scripts/shot-audit.mjs</code> / <code>scripts/shots.mjs</code> 里还有 <code>setItem(&#39;x_theme&#39;,&#39;paper&#39;)</code>，是截图脚本模拟主题用的。现在写了也没人读，但无害，留着不动——删它属于另一件事，不该混在这次改动里。</p>
<h2 id="四-断言怎么锁"><a class="h-anchor" href="#四-断言怎么锁">#</a>四、断言怎么锁</h2>
<p>新增 <code>scripts/test-theme-contract.mjs</code> 的 <code>TC-48</code>，三条判据：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">t</span>(<span class="tok-s">&#39;TC-48 [P-148] 引导不读 x_theme，陈旧主题 id 无法复活&#39;</span>, () =&gt; {
  assert.<span class="tok-f">doesNotMatch</span>(THEME_BOOT, /getItem\(\s*[<span class="tok-s">&#39;&quot;]x_theme[&#39;</span>&quot;]\s*\)/,
    <span class="tok-s">&#39;引导脚本又读 x_theme 了：旧 id 会随 stale HTML 复活&#39;</span>);
  <span class="tok-k">for</span> (<span class="tok-k">const</span> stale <span class="tok-k">of</span> [<span class="tok-s">&#39;tessera&#39;</span>, <span class="tok-s">&#39;paper&#39;</span>, <span class="tok-s">&#39;ink&#39;</span>, <span class="tok-s">&#39;zzzz&#39;</span>]) {
    <span class="tok-k">const</span> { attrs, created } = <span class="tok-f">boot</span>({ x_theme: stale }, <span class="tok-s">&#39;&#39;</span>, siteDefaults);
    assert.<span class="tok-f">equal</span>(attrs[<span class="tok-s">&#39;data-theme&#39;</span>], DEFAULT_THEME, <span class="tok-s">`陈旧主题 id ${stale} 不应改写 data-theme`</span>);
    assert.<span class="tok-f">equal</span>(created.length, <span class="tok-n">0</span>, <span class="tok-s">`${stale} 不该触发独立主题 CSS 请求`</span>);
  }
  <span class="tok-k">const</span> dark = <span class="tok-f">boot</span>({ x_theme: <span class="tok-s">&#39;paper&#39;</span>, x_mode: <span class="tok-s">&#39;dark&#39;</span> }, <span class="tok-s">&#39;&#39;</span>, siteDefaults);
  assert.<span class="tok-f">equal</span>(dark.attrs[<span class="tok-s">&#39;data-mode&#39;</span>], <span class="tok-s">&#39;dark&#39;</span>, <span class="tok-s">&#39;x_mode 是真功能，必须继续生效&#39;</span>);
});</code></pre></div>
<p>第一条守源码，后两条守行为。第三条是专门留的反向闸门——如果哪天有人图省事把整个 <code>try{...}catch</code> 一起删了，<code>x_mode</code> 会跟着没了，页脚的明暗三档在三页之间跳回系统色，那就是另一个「别的页黑、这三页白」。</p>
<p>改坏验证做了两遍：把 <code>x_theme</code> 读取恢复，TC-48 立刻红（47 通过 1 失败）；还原，48 通过 0 失败。全量 <code>npm test</code> EXIT 0，<code>check:browser</code> 22 通过 0 失败。</p>
<h2 id="五-剩下的架构遗留"><a class="h-anchor" href="#五-剩下的架构遗留">#</a>五、剩下的架构遗留</h2>
<p>这次拆的是本地入口，<strong>服务端入口还在</strong>：<code>__THEME_IDS__</code> 和 <code>__THEME_DEFAULT__</code> 仍然是内联脚本的一部分，随 HTML 一起进边缘缓存。如果哪天服务端真的换了站点主题，老 HTML 里的 <code>g.theme</code> 仍是旧值，会重新带出一套不匹配的 <code>data-theme</code>。当前站点主题固定、不提供切换入口，所以这个窗口暂时打不开。</p>
<p>彻底解的方向是把主题专属规则从 <code>[data-theme=&quot;anzhiyu&quot;]</code> 选择器里提出来，变成 <code>:root</code> 上的基准样式——CSS 不再依赖 <code>data-theme</code> 属性的值，HTML 再旧也只有一个渲染结果。那要动整张主样式表的结构，还要重跑 SRI、体积预算和全部视觉断言，属于单独的一次大改。记在 P-148 里，这次没做。</p>
<h2 id="六-复现条件与验证"><a class="h-anchor" href="#六-复现条件与验证">#</a>六、复现条件与验证</h2>
<p>要复现修复前的现象：</p>
<ol><li>让浏览器 <code>localStorage.x_theme</code> 存一个已下架 id，比如 <code>tessera</code>；</li><li>让服务端下发一份白名单仍含 <code>tessera</code> 的旧 HTML（把 <code>stale-while-revalidate</code> 暂时调回大值，或直接用那份 HTML 文件起本地服务）；</li><li>刷新首页，看 <code>getComputedStyle(document.querySelector(&#39;main.home .picks&#39;)).display</code>——<code>block</code> 是降级态，<code>none</code> 才是正常。</li></ol>
<p>修复后第 1 步失效：不管 <code>x_theme</code> 存什么，脚本都不读它。TC-48 用 <code>node:vm</code> 的沙箱直接跑 <code>THEME_BOOT</code>，把四个陈旧 id 逐个塞进模拟的 <code>localStorage</code>，这是不需要真浏览器就能锁住回归的路径。</p>', cover_body = '',
                 summary = '刷新后整站降级的链条有两个入口：服务端旧 HTML 内联的主题白名单，以及浏览器 localStorage 里多年积攒的旧主题 id。把 stale-while-revalidate 从 86400 砍到 60 只压住了前者；这次直接拆掉后者——主题引导不再读 x_theme，只认服务端下发的当前值 + 显式 ?theme= 预览，明暗三档 x_mode 保留。改动两行，却引爆了 test-admin-nav 拿 x_theme 当注入指纹的旧断言，同步换成 x_mode。新增 TC-48：源码不得读 x_theme、四个陈旧 id 都不能改写 data-theme、x_mode 仍生效；改坏实测红、还原绿。剩余架构遗留是 __THEME_IDS__ 仍随 HTML 缓存，彻底解要把主题规则提到 :root。', category = 'log',
                 published_at = '2027-04-17 01:00:00', updated_at = datetime('now')
  WHERE slug = 'theme-no-localstorage-theme';

INSERT INTO tags (name) VALUES ('theme') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'theme-no-localstorage-theme' AND t.name = 'theme';
INSERT INTO tags (name) VALUES ('cache') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'theme-no-localstorage-theme' AND t.name = 'cache';
INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'theme-no-localstorage-theme' AND t.name = 'cloudflare';
INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'theme-no-localstorage-theme' AND t.name = 'testing';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('browser-check-port-auto', '别让测试连到别人的站：自动选端口 + 站点指纹', '## 结论

上次排查「11 组断言同时红」给出的临时解法是 `CI_PORT=9123`——换一个空闲端口。它有效，但把负担留给了人：每次跑之前都得记住这个环境变量，忘了就再红一遍。

这次把两件事做进工具里：

1. 不指定端口时向操作系统要一个空闲端口，不再碰 8788 这种固定号；
2. 服务「起来了」不能只看 `r.ok`，还要确认返回的是**本站**，否则直接报错退出，不让 11 组断言打在别人的站上。

改完不带任何端口环境变量跑 `npm run check:browser`，22 组通过 0 失败。

## 一、临时解法为什么不收口

[11 组断言同时红](/p/browser-check-port-collision)那篇把成因写清楚了：8788 被另一个工作区的 `workerd` 占着，8899 被 `mock-upstream.mjs` 占着，`ci-browser.mjs` 打印了「起 wrangler dev」，但没验证服务是不是真的起来了。断言照跑，全部连到别人的 Hugo 站上——那站的 `canonical` 指向 `blog-err.pages.dev`，样式表是 `/scss/style.min…css`。

当时的修法是人工换端口。问题在于：

- 这个知识只存在于一篇博客和一条记忆里，工具本身没变；
- 下一个空闲端口也会被占（这台机器上 8899 就被占了两次）；
- 就算端口空着，如果有人显式给了 `BASE` 指向错的地方，`r.ok` 照样为真，还是全红。

「全组同时红 → 先查端口」是有效的**排查判据**，但不是合格的**工具行为**。工具该自己保证连的是自己。

## 二、向系统要端口

`scripts/ci-browser.mjs` 原来写死：

```js
const PORT = process.env.CI_PORT || ''8788'';
const BASE = process.env.BASE || `http://127.0.0.1:${PORT}`;
```

固定号的问题不是「8788 不好」，而是**任何固定号都可能被占**。解法是让内核分配：

```js
import { createServer } from ''node:net'';

const freePort = () => new Promise((resolve, reject) => {
  const s = createServer();
  s.once(''error'', reject);
  s.listen(0, ''127.0.0.1'', () => {
    const p = s.address().port;
    s.close(() => resolve(p));
  });
});

const PORT = process.env.CI_PORT || (process.env.BASE ? null : await freePort());
const BASE = process.env.BASE || `http://127.0.0.1:${PORT}`;
```

`listen(0)` 的语义是「给我一个当前可用的端口」，由内核从临时端口区间挑，不存在「挑重复了」的情况。拿到之后立刻 `close()` 释放，几毫秒后 `wrangler dev` 用同一个号监听——中间有极小的时间窗，但在单机测试里可以忽略；真撞上了 `waitReady` 会等不到服务而超时，不会静默连错。

显式优先级保留了：

| 环境变量 | 行为 |
|---|---|
| 都不给 | 自动端口 |
| `CI_PORT=xxxx` | 用指定端口，老行为不变 |
| `BASE=...` | 复用现成服务，`PORT` 置空，不启动新服务 |
| `--no-server` | 同样复用 `BASE`，不启不关 |

这样 CI 里的固定端口配置、本地调试的复用场景，都不受影响。

## 三、`r.ok` 不是就绪信号

只换端口只解决了一半。原来的 `waitReady` 是这样判就绪的：

```js
const r = await fetch(`${BASE}/`, { signal: AbortSignal.timeout(2000) });
if (r.ok) return true;
```

问题很清楚：**别人的站也返回 200**。端口上有任何 HTTP 服务，`r.ok` 就成立，接着 11 组断言全都打错目标。

现在多走一步，读一次正文验指纹：

```js
if (html.includes(''/style.css?v='')) return true;
const title = (html.match(/<title>([^<]*)<\/title>/i) || [])[1] || ''无标题'';
throw new Error(`BASE ${BASE} 不是本站（<title>${title}</title>）：换 CI_PORT 或检查 BASE`);
```

指纹选 `/style.css?v=`，因为本站所有服务端直出页面都走版本化样式表（这是[静态资源一律带版本号](/p/stale-html-two-sources)那条硬要求的结果），而那台 Hugo 站是 `/scss/style.min.<hash>.css`。报错信息里带上对方的 `<title>`，一眼就能确认连到了谁。

这个检查放在 `waitReady` 里而不是单独一步，是因为它是「服务可用」定义的一部分：一个返回 200 但不是本站的服务，对这组断言来说就等于没起来。放在外层做，就得在每条检查脚本里重复一次。

## 四、验证

不带任何端口环境变量跑：

```text
npm run check:browser
...
22 通过，0 失败
```

这次没有 `CI_PORT=9123`，也没有换端口的手工动作。全量 `npm test` EXIT 0，`check-pitfalls` 对账通过。

反向验证也做了：把 `BASE` 指向那台 Hugo 站的 8788 端口，期望它在 `waitReady` 阶段就报「不是本站」而不是跑完 11 组全红。这条没有写进自动断言——它依赖本机恰好有另一个服务占着端口，属于环境相关，写死反而会在干净的 CI 上假红。判据留在 P-148 的「排查陷阱」条目里。

## 五、两个层次的教训

这件事和[主题降级](/p/stale-html-two-sources)看起来是两个问题，其实是同一种：**判据的输入不是你以为的那个东西**。

主题那次，判据是「白名单里有这个 id 就算合法」，但输入白名单来自一份可能已经过期的 HTML。端口这次，判据是「返回 200 就算就绪」，但输入可能来自别人的进程。两者的修法也一样——不是把判据写得更复杂，而是换一个不会骗人的输入：主题改成服务端当前值，就绪改成站点指纹。

线上那次用了三层防御（缓存窗口、SW 更新、computed style 断言）才收干净，因为缓存层和浏览器层各自持有一份副本。测试工具只有一层，所以两层就够：端口自己挑、目标自己认。

## 六、复现条件与验证

要在修复前复现，需要一台机器上 8788 被别的服务占着，并且那个服务对 `/` 返回 200：

```bash
# 让别的工作区的 workerd 占住 8788，然后
npm run check:browser     # 11 组全红，其中含没改过的顶栏/搜索/评论
```

修复后同样条件下不带参数跑，`freePort()` 会拿到另一个端口，指纹校验确认是本站，全绿。

验证链路：`node scripts/ci-browser.mjs` 自身无单测，靠实跑覆盖——`npm test` 的 Node 层断言不启动浏览器，只有 `check:browser` 会真正走 `freePort()` 和 `waitReady()` 两条路径。所以这两处逻辑的回归只能靠 `check:browser` 本身发现，这也是为什么「全组同时红」必须当成工具故障而不是代码故障来查。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>上次排查「11 组断言同时红」给出的临时解法是 <code>CI_PORT=9123</code>——换一个空闲端口。它有效，但把负担留给了人：每次跑之前都得记住这个环境变量，忘了就再红一遍。</p>
<p>这次把两件事做进工具里：</p>
<ol><li>不指定端口时向操作系统要一个空闲端口，不再碰 8788 这种固定号；</li><li>服务「起来了」不能只看 <code>r.ok</code>，还要确认返回的是<strong>本站</strong>，否则直接报错退出，不让 11 组断言打在别人的站上。</li></ol>
<p>改完不带任何端口环境变量跑 <code>npm run check:browser</code>，22 组通过 0 失败。</p>
<h2 id="一-临时解法为什么不收口"><a class="h-anchor" href="#一-临时解法为什么不收口">#</a>一、临时解法为什么不收口</h2>
<p><a href="/p/browser-check-port-collision">11 组断言同时红</a>那篇把成因写清楚了：8788 被另一个工作区的 <code>workerd</code> 占着，8899 被 <code>mock-upstream.mjs</code> 占着，<code>ci-browser.mjs</code> 打印了「起 wrangler dev」，但没验证服务是不是真的起来了。断言照跑，全部连到别人的 Hugo 站上——那站的 <code>canonical</code> 指向 <code>blog-err.pages.dev</code>，样式表是 <code>/scss/style.min…css</code>。</p>
<p>当时的修法是人工换端口。问题在于：</p>
<ul><li>这个知识只存在于一篇博客和一条记忆里，工具本身没变；</li><li>下一个空闲端口也会被占（这台机器上 8899 就被占了两次）；</li><li>就算端口空着，如果有人显式给了 <code>BASE</code> 指向错的地方，<code>r.ok</code> 照样为真，还是全红。</li></ul>
<p>「全组同时红 → 先查端口」是有效的<strong>排查判据</strong>，但不是合格的<strong>工具行为</strong>。工具该自己保证连的是自己。</p>
<h2 id="二-向系统要端口"><a class="h-anchor" href="#二-向系统要端口">#</a>二、向系统要端口</h2>
<p><code>scripts/ci-browser.mjs</code> 原来写死：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> PORT = process.env.CI_PORT || <span class="tok-s">&#39;8788&#39;</span>;
<span class="tok-k">const</span> BASE = process.env.BASE || <span class="tok-s">`http://127.0.0.1:${PORT}`</span>;</code></pre></div>
<p>固定号的问题不是「8788 不好」，而是<strong>任何固定号都可能被占</strong>。解法是让内核分配：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">import</span> { createServer } <span class="tok-k">from</span> <span class="tok-s">&#39;node:net&#39;</span>;

<span class="tok-k">const</span> freePort = () =&gt; <span class="tok-k">new</span> <span class="tok-f">Promise</span>((resolve, reject) =&gt; {
  <span class="tok-k">const</span> s = <span class="tok-f">createServer</span>();
  s.<span class="tok-f">once</span>(<span class="tok-s">&#39;error&#39;</span>, reject);
  s.<span class="tok-f">listen</span>(<span class="tok-n">0</span>, <span class="tok-s">&#39;127.0.0.1&#39;</span>, () =&gt; {
    <span class="tok-k">const</span> p = s.<span class="tok-f">address</span>().port;
    s.<span class="tok-f">close</span>(() =&gt; <span class="tok-f">resolve</span>(p));
  });
});

<span class="tok-k">const</span> PORT = process.env.CI_PORT || (process.env.BASE ? <span class="tok-k">null</span> : <span class="tok-k">await</span> <span class="tok-f">freePort</span>());
<span class="tok-k">const</span> BASE = process.env.BASE || <span class="tok-s">`http://127.0.0.1:${PORT}`</span>;</code></pre></div>
<p><code>listen(0)</code> 的语义是「给我一个当前可用的端口」，由内核从临时端口区间挑，不存在「挑重复了」的情况。拿到之后立刻 <code>close()</code> 释放，几毫秒后 <code>wrangler dev</code> 用同一个号监听——中间有极小的时间窗，但在单机测试里可以忽略；真撞上了 <code>waitReady</code> 会等不到服务而超时，不会静默连错。</p>
<p>显式优先级保留了：</p>
<div class="table-wrap"><table><thead><tr><th>环境变量</th><th>行为</th></tr></thead><tbody><tr><td>都不给</td><td>自动端口</td></tr><tr><td><code>CI_PORT=xxxx</code></td><td>用指定端口，老行为不变</td></tr><tr><td><code>BASE=...</code></td><td>复用现成服务，<code>PORT</code> 置空，不启动新服务</td></tr><tr><td><code>--no-server</code></td><td>同样复用 <code>BASE</code>，不启不关</td></tr></tbody></table></div>
<p>这样 CI 里的固定端口配置、本地调试的复用场景，都不受影响。</p>
<h2 id="三-r-ok-不是就绪信号"><a class="h-anchor" href="#三-r-ok-不是就绪信号">#</a>三、<code>r.ok</code> 不是就绪信号</h2>
<p>只换端口只解决了一半。原来的 <code>waitReady</code> 是这样判就绪的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> r = <span class="tok-k">await</span> <span class="tok-f">fetch</span>(<span class="tok-s">`${BASE}/`</span>, { signal: AbortSignal.<span class="tok-f">timeout</span>(<span class="tok-n">2000</span>) });
<span class="tok-k">if</span> (r.ok) <span class="tok-k">return</span> <span class="tok-k">true</span>;</code></pre></div>
<p>问题很清楚：<strong>别人的站也返回 200</strong>。端口上有任何 HTTP 服务，<code>r.ok</code> 就成立，接着 11 组断言全都打错目标。</p>
<p>现在多走一步，读一次正文验指纹：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (html.<span class="tok-f">includes</span>(<span class="tok-s">&#39;/style.css?v=&#39;</span>)) <span class="tok-k">return</span> <span class="tok-k">true</span>;
<span class="tok-k">const</span> title = (html.<span class="tok-f">match</span>(/&lt;title&gt;([^&lt;]*)&lt;\/title&gt;/i) || [])[<span class="tok-n">1</span>] || <span class="tok-s">&#39;无标题&#39;</span>;
<span class="tok-k">throw</span> <span class="tok-k">new</span> <span class="tok-f">Error</span>(<span class="tok-s">`BASE ${BASE} 不是本站（&lt;title&gt;${title}&lt;/title&gt;）：换 CI_PORT 或检查 BASE`</span>);</code></pre></div>
<p>指纹选 <code>/style.css?v=</code>，因为本站所有服务端直出页面都走版本化样式表（这是<a href="/p/stale-html-two-sources">静态资源一律带版本号</a>那条硬要求的结果），而那台 Hugo 站是 <code>/scss/style.min.&lt;hash&gt;.css</code>。报错信息里带上对方的 <code>&lt;title&gt;</code>，一眼就能确认连到了谁。</p>
<p>这个检查放在 <code>waitReady</code> 里而不是单独一步，是因为它是「服务可用」定义的一部分：一个返回 200 但不是本站的服务，对这组断言来说就等于没起来。放在外层做，就得在每条检查脚本里重复一次。</p>
<h2 id="四-验证"><a class="h-anchor" href="#四-验证">#</a>四、验证</h2>
<p>不带任何端口环境变量跑：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">npm run check:browser
...
22 通过，0 失败</code></pre></div>
<p>这次没有 <code>CI_PORT=9123</code>，也没有换端口的手工动作。全量 <code>npm test</code> EXIT 0，<code>check-pitfalls</code> 对账通过。</p>
<p>反向验证也做了：把 <code>BASE</code> 指向那台 Hugo 站的 8788 端口，期望它在 <code>waitReady</code> 阶段就报「不是本站」而不是跑完 11 组全红。这条没有写进自动断言——它依赖本机恰好有另一个服务占着端口，属于环境相关，写死反而会在干净的 CI 上假红。判据留在 P-148 的「排查陷阱」条目里。</p>
<h2 id="五-两个层次的教训"><a class="h-anchor" href="#五-两个层次的教训">#</a>五、两个层次的教训</h2>
<p>这件事和<a href="/p/stale-html-two-sources">主题降级</a>看起来是两个问题，其实是同一种：<strong>判据的输入不是你以为的那个东西</strong>。</p>
<p>主题那次，判据是「白名单里有这个 id 就算合法」，但输入白名单来自一份可能已经过期的 HTML。端口这次，判据是「返回 200 就算就绪」，但输入可能来自别人的进程。两者的修法也一样——不是把判据写得更复杂，而是换一个不会骗人的输入：主题改成服务端当前值，就绪改成站点指纹。</p>
<p>线上那次用了三层防御（缓存窗口、SW 更新、computed style 断言）才收干净，因为缓存层和浏览器层各自持有一份副本。测试工具只有一层，所以两层就够：端口自己挑、目标自己认。</p>
<h2 id="六-复现条件与验证"><a class="h-anchor" href="#六-复现条件与验证">#</a>六、复现条件与验证</h2>
<p>要在修复前复现，需要一台机器上 8788 被别的服务占着，并且那个服务对 <code>/</code> 返回 200：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 让别的工作区的 workerd 占住 8788，然后</span>
<span class="tok-k">npm</span> run check:browser     <span class="tok-c"># 11 组全红，其中含没改过的顶栏/搜索/评论</span></code></pre></div>
<p>修复后同样条件下不带参数跑，<code>freePort()</code> 会拿到另一个端口，指纹校验确认是本站，全绿。</p>
<p>验证链路：<code>node scripts/ci-browser.mjs</code> 自身无单测，靠实跑覆盖——<code>npm test</code> 的 Node 层断言不启动浏览器，只有 <code>check:browser</code> 会真正走 <code>freePort()</code> 和 <code>waitReady()</code> 两条路径。所以这两处逻辑的回归只能靠 <code>check:browser</code> 本身发现，这也是为什么「全组同时红」必须当成工具故障而不是代码故障来查。</p>', '', 'log', '上次给出「全红先查端口」的临时解法 CI_PORT=9123，有效但把负担留给人。这次把两件事做进 ci-browser.mjs：没给 CI_PORT 时用 node:net 的 listen(0) 向系统要空闲端口，不再碰固定号；waitReady 不再只看 r.ok（别人的站也返回 200），而是读正文验 /style.css?v= 指纹，连错直接报出对方 title 并退出。显式 CI_PORT / BASE / --no-server 行为不变。不带任何端口环境变量跑 check:browser 22 通过 0 失败。教训与主题降级同源：判据的输入不是你以为的那个东西。',
        '', 0, 0, 0, 1, '2027-04-21 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '别让测试连到别人的站：自动选端口 + 站点指纹', content = '## 结论

上次排查「11 组断言同时红」给出的临时解法是 `CI_PORT=9123`——换一个空闲端口。它有效，但把负担留给了人：每次跑之前都得记住这个环境变量，忘了就再红一遍。

这次把两件事做进工具里：

1. 不指定端口时向操作系统要一个空闲端口，不再碰 8788 这种固定号；
2. 服务「起来了」不能只看 `r.ok`，还要确认返回的是**本站**，否则直接报错退出，不让 11 组断言打在别人的站上。

改完不带任何端口环境变量跑 `npm run check:browser`，22 组通过 0 失败。

## 一、临时解法为什么不收口

[11 组断言同时红](/p/browser-check-port-collision)那篇把成因写清楚了：8788 被另一个工作区的 `workerd` 占着，8899 被 `mock-upstream.mjs` 占着，`ci-browser.mjs` 打印了「起 wrangler dev」，但没验证服务是不是真的起来了。断言照跑，全部连到别人的 Hugo 站上——那站的 `canonical` 指向 `blog-err.pages.dev`，样式表是 `/scss/style.min…css`。

当时的修法是人工换端口。问题在于：

- 这个知识只存在于一篇博客和一条记忆里，工具本身没变；
- 下一个空闲端口也会被占（这台机器上 8899 就被占了两次）；
- 就算端口空着，如果有人显式给了 `BASE` 指向错的地方，`r.ok` 照样为真，还是全红。

「全组同时红 → 先查端口」是有效的**排查判据**，但不是合格的**工具行为**。工具该自己保证连的是自己。

## 二、向系统要端口

`scripts/ci-browser.mjs` 原来写死：

```js
const PORT = process.env.CI_PORT || ''8788'';
const BASE = process.env.BASE || `http://127.0.0.1:${PORT}`;
```

固定号的问题不是「8788 不好」，而是**任何固定号都可能被占**。解法是让内核分配：

```js
import { createServer } from ''node:net'';

const freePort = () => new Promise((resolve, reject) => {
  const s = createServer();
  s.once(''error'', reject);
  s.listen(0, ''127.0.0.1'', () => {
    const p = s.address().port;
    s.close(() => resolve(p));
  });
});

const PORT = process.env.CI_PORT || (process.env.BASE ? null : await freePort());
const BASE = process.env.BASE || `http://127.0.0.1:${PORT}`;
```

`listen(0)` 的语义是「给我一个当前可用的端口」，由内核从临时端口区间挑，不存在「挑重复了」的情况。拿到之后立刻 `close()` 释放，几毫秒后 `wrangler dev` 用同一个号监听——中间有极小的时间窗，但在单机测试里可以忽略；真撞上了 `waitReady` 会等不到服务而超时，不会静默连错。

显式优先级保留了：

| 环境变量 | 行为 |
|---|---|
| 都不给 | 自动端口 |
| `CI_PORT=xxxx` | 用指定端口，老行为不变 |
| `BASE=...` | 复用现成服务，`PORT` 置空，不启动新服务 |
| `--no-server` | 同样复用 `BASE`，不启不关 |

这样 CI 里的固定端口配置、本地调试的复用场景，都不受影响。

## 三、`r.ok` 不是就绪信号

只换端口只解决了一半。原来的 `waitReady` 是这样判就绪的：

```js
const r = await fetch(`${BASE}/`, { signal: AbortSignal.timeout(2000) });
if (r.ok) return true;
```

问题很清楚：**别人的站也返回 200**。端口上有任何 HTTP 服务，`r.ok` 就成立，接着 11 组断言全都打错目标。

现在多走一步，读一次正文验指纹：

```js
if (html.includes(''/style.css?v='')) return true;
const title = (html.match(/<title>([^<]*)<\/title>/i) || [])[1] || ''无标题'';
throw new Error(`BASE ${BASE} 不是本站（<title>${title}</title>）：换 CI_PORT 或检查 BASE`);
```

指纹选 `/style.css?v=`，因为本站所有服务端直出页面都走版本化样式表（这是[静态资源一律带版本号](/p/stale-html-two-sources)那条硬要求的结果），而那台 Hugo 站是 `/scss/style.min.<hash>.css`。报错信息里带上对方的 `<title>`，一眼就能确认连到了谁。

这个检查放在 `waitReady` 里而不是单独一步，是因为它是「服务可用」定义的一部分：一个返回 200 但不是本站的服务，对这组断言来说就等于没起来。放在外层做，就得在每条检查脚本里重复一次。

## 四、验证

不带任何端口环境变量跑：

```text
npm run check:browser
...
22 通过，0 失败
```

这次没有 `CI_PORT=9123`，也没有换端口的手工动作。全量 `npm test` EXIT 0，`check-pitfalls` 对账通过。

反向验证也做了：把 `BASE` 指向那台 Hugo 站的 8788 端口，期望它在 `waitReady` 阶段就报「不是本站」而不是跑完 11 组全红。这条没有写进自动断言——它依赖本机恰好有另一个服务占着端口，属于环境相关，写死反而会在干净的 CI 上假红。判据留在 P-148 的「排查陷阱」条目里。

## 五、两个层次的教训

这件事和[主题降级](/p/stale-html-two-sources)看起来是两个问题，其实是同一种：**判据的输入不是你以为的那个东西**。

主题那次，判据是「白名单里有这个 id 就算合法」，但输入白名单来自一份可能已经过期的 HTML。端口这次，判据是「返回 200 就算就绪」，但输入可能来自别人的进程。两者的修法也一样——不是把判据写得更复杂，而是换一个不会骗人的输入：主题改成服务端当前值，就绪改成站点指纹。

线上那次用了三层防御（缓存窗口、SW 更新、computed style 断言）才收干净，因为缓存层和浏览器层各自持有一份副本。测试工具只有一层，所以两层就够：端口自己挑、目标自己认。

## 六、复现条件与验证

要在修复前复现，需要一台机器上 8788 被别的服务占着，并且那个服务对 `/` 返回 200：

```bash
# 让别的工作区的 workerd 占住 8788，然后
npm run check:browser     # 11 组全红，其中含没改过的顶栏/搜索/评论
```

修复后同样条件下不带参数跑，`freePort()` 会拿到另一个端口，指纹校验确认是本站，全绿。

验证链路：`node scripts/ci-browser.mjs` 自身无单测，靠实跑覆盖——`npm test` 的 Node 层断言不启动浏览器，只有 `check:browser` 会真正走 `freePort()` 和 `waitReady()` 两条路径。所以这两处逻辑的回归只能靠 `check:browser` 本身发现，这也是为什么「全组同时红」必须当成工具故障而不是代码故障来查。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>上次排查「11 组断言同时红」给出的临时解法是 <code>CI_PORT=9123</code>——换一个空闲端口。它有效，但把负担留给了人：每次跑之前都得记住这个环境变量，忘了就再红一遍。</p>
<p>这次把两件事做进工具里：</p>
<ol><li>不指定端口时向操作系统要一个空闲端口，不再碰 8788 这种固定号；</li><li>服务「起来了」不能只看 <code>r.ok</code>，还要确认返回的是<strong>本站</strong>，否则直接报错退出，不让 11 组断言打在别人的站上。</li></ol>
<p>改完不带任何端口环境变量跑 <code>npm run check:browser</code>，22 组通过 0 失败。</p>
<h2 id="一-临时解法为什么不收口"><a class="h-anchor" href="#一-临时解法为什么不收口">#</a>一、临时解法为什么不收口</h2>
<p><a href="/p/browser-check-port-collision">11 组断言同时红</a>那篇把成因写清楚了：8788 被另一个工作区的 <code>workerd</code> 占着，8899 被 <code>mock-upstream.mjs</code> 占着，<code>ci-browser.mjs</code> 打印了「起 wrangler dev」，但没验证服务是不是真的起来了。断言照跑，全部连到别人的 Hugo 站上——那站的 <code>canonical</code> 指向 <code>blog-err.pages.dev</code>，样式表是 <code>/scss/style.min…css</code>。</p>
<p>当时的修法是人工换端口。问题在于：</p>
<ul><li>这个知识只存在于一篇博客和一条记忆里，工具本身没变；</li><li>下一个空闲端口也会被占（这台机器上 8899 就被占了两次）；</li><li>就算端口空着，如果有人显式给了 <code>BASE</code> 指向错的地方，<code>r.ok</code> 照样为真，还是全红。</li></ul>
<p>「全组同时红 → 先查端口」是有效的<strong>排查判据</strong>，但不是合格的<strong>工具行为</strong>。工具该自己保证连的是自己。</p>
<h2 id="二-向系统要端口"><a class="h-anchor" href="#二-向系统要端口">#</a>二、向系统要端口</h2>
<p><code>scripts/ci-browser.mjs</code> 原来写死：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> PORT = process.env.CI_PORT || <span class="tok-s">&#39;8788&#39;</span>;
<span class="tok-k">const</span> BASE = process.env.BASE || <span class="tok-s">`http://127.0.0.1:${PORT}`</span>;</code></pre></div>
<p>固定号的问题不是「8788 不好」，而是<strong>任何固定号都可能被占</strong>。解法是让内核分配：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">import</span> { createServer } <span class="tok-k">from</span> <span class="tok-s">&#39;node:net&#39;</span>;

<span class="tok-k">const</span> freePort = () =&gt; <span class="tok-k">new</span> <span class="tok-f">Promise</span>((resolve, reject) =&gt; {
  <span class="tok-k">const</span> s = <span class="tok-f">createServer</span>();
  s.<span class="tok-f">once</span>(<span class="tok-s">&#39;error&#39;</span>, reject);
  s.<span class="tok-f">listen</span>(<span class="tok-n">0</span>, <span class="tok-s">&#39;127.0.0.1&#39;</span>, () =&gt; {
    <span class="tok-k">const</span> p = s.<span class="tok-f">address</span>().port;
    s.<span class="tok-f">close</span>(() =&gt; <span class="tok-f">resolve</span>(p));
  });
});

<span class="tok-k">const</span> PORT = process.env.CI_PORT || (process.env.BASE ? <span class="tok-k">null</span> : <span class="tok-k">await</span> <span class="tok-f">freePort</span>());
<span class="tok-k">const</span> BASE = process.env.BASE || <span class="tok-s">`http://127.0.0.1:${PORT}`</span>;</code></pre></div>
<p><code>listen(0)</code> 的语义是「给我一个当前可用的端口」，由内核从临时端口区间挑，不存在「挑重复了」的情况。拿到之后立刻 <code>close()</code> 释放，几毫秒后 <code>wrangler dev</code> 用同一个号监听——中间有极小的时间窗，但在单机测试里可以忽略；真撞上了 <code>waitReady</code> 会等不到服务而超时，不会静默连错。</p>
<p>显式优先级保留了：</p>
<div class="table-wrap"><table><thead><tr><th>环境变量</th><th>行为</th></tr></thead><tbody><tr><td>都不给</td><td>自动端口</td></tr><tr><td><code>CI_PORT=xxxx</code></td><td>用指定端口，老行为不变</td></tr><tr><td><code>BASE=...</code></td><td>复用现成服务，<code>PORT</code> 置空，不启动新服务</td></tr><tr><td><code>--no-server</code></td><td>同样复用 <code>BASE</code>，不启不关</td></tr></tbody></table></div>
<p>这样 CI 里的固定端口配置、本地调试的复用场景，都不受影响。</p>
<h2 id="三-r-ok-不是就绪信号"><a class="h-anchor" href="#三-r-ok-不是就绪信号">#</a>三、<code>r.ok</code> 不是就绪信号</h2>
<p>只换端口只解决了一半。原来的 <code>waitReady</code> 是这样判就绪的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> r = <span class="tok-k">await</span> <span class="tok-f">fetch</span>(<span class="tok-s">`${BASE}/`</span>, { signal: AbortSignal.<span class="tok-f">timeout</span>(<span class="tok-n">2000</span>) });
<span class="tok-k">if</span> (r.ok) <span class="tok-k">return</span> <span class="tok-k">true</span>;</code></pre></div>
<p>问题很清楚：<strong>别人的站也返回 200</strong>。端口上有任何 HTTP 服务，<code>r.ok</code> 就成立，接着 11 组断言全都打错目标。</p>
<p>现在多走一步，读一次正文验指纹：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (html.<span class="tok-f">includes</span>(<span class="tok-s">&#39;/style.css?v=&#39;</span>)) <span class="tok-k">return</span> <span class="tok-k">true</span>;
<span class="tok-k">const</span> title = (html.<span class="tok-f">match</span>(/&lt;title&gt;([^&lt;]*)&lt;\/title&gt;/i) || [])[<span class="tok-n">1</span>] || <span class="tok-s">&#39;无标题&#39;</span>;
<span class="tok-k">throw</span> <span class="tok-k">new</span> <span class="tok-f">Error</span>(<span class="tok-s">`BASE ${BASE} 不是本站（&lt;title&gt;${title}&lt;/title&gt;）：换 CI_PORT 或检查 BASE`</span>);</code></pre></div>
<p>指纹选 <code>/style.css?v=</code>，因为本站所有服务端直出页面都走版本化样式表（这是<a href="/p/stale-html-two-sources">静态资源一律带版本号</a>那条硬要求的结果），而那台 Hugo 站是 <code>/scss/style.min.&lt;hash&gt;.css</code>。报错信息里带上对方的 <code>&lt;title&gt;</code>，一眼就能确认连到了谁。</p>
<p>这个检查放在 <code>waitReady</code> 里而不是单独一步，是因为它是「服务可用」定义的一部分：一个返回 200 但不是本站的服务，对这组断言来说就等于没起来。放在外层做，就得在每条检查脚本里重复一次。</p>
<h2 id="四-验证"><a class="h-anchor" href="#四-验证">#</a>四、验证</h2>
<p>不带任何端口环境变量跑：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">npm run check:browser
...
22 通过，0 失败</code></pre></div>
<p>这次没有 <code>CI_PORT=9123</code>，也没有换端口的手工动作。全量 <code>npm test</code> EXIT 0，<code>check-pitfalls</code> 对账通过。</p>
<p>反向验证也做了：把 <code>BASE</code> 指向那台 Hugo 站的 8788 端口，期望它在 <code>waitReady</code> 阶段就报「不是本站」而不是跑完 11 组全红。这条没有写进自动断言——它依赖本机恰好有另一个服务占着端口，属于环境相关，写死反而会在干净的 CI 上假红。判据留在 P-148 的「排查陷阱」条目里。</p>
<h2 id="五-两个层次的教训"><a class="h-anchor" href="#五-两个层次的教训">#</a>五、两个层次的教训</h2>
<p>这件事和<a href="/p/stale-html-two-sources">主题降级</a>看起来是两个问题，其实是同一种：<strong>判据的输入不是你以为的那个东西</strong>。</p>
<p>主题那次，判据是「白名单里有这个 id 就算合法」，但输入白名单来自一份可能已经过期的 HTML。端口这次，判据是「返回 200 就算就绪」，但输入可能来自别人的进程。两者的修法也一样——不是把判据写得更复杂，而是换一个不会骗人的输入：主题改成服务端当前值，就绪改成站点指纹。</p>
<p>线上那次用了三层防御（缓存窗口、SW 更新、computed style 断言）才收干净，因为缓存层和浏览器层各自持有一份副本。测试工具只有一层，所以两层就够：端口自己挑、目标自己认。</p>
<h2 id="六-复现条件与验证"><a class="h-anchor" href="#六-复现条件与验证">#</a>六、复现条件与验证</h2>
<p>要在修复前复现，需要一台机器上 8788 被别的服务占着，并且那个服务对 <code>/</code> 返回 200：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 让别的工作区的 workerd 占住 8788，然后</span>
<span class="tok-k">npm</span> run check:browser     <span class="tok-c"># 11 组全红，其中含没改过的顶栏/搜索/评论</span></code></pre></div>
<p>修复后同样条件下不带参数跑，<code>freePort()</code> 会拿到另一个端口，指纹校验确认是本站，全绿。</p>
<p>验证链路：<code>node scripts/ci-browser.mjs</code> 自身无单测，靠实跑覆盖——<code>npm test</code> 的 Node 层断言不启动浏览器，只有 <code>check:browser</code> 会真正走 <code>freePort()</code> 和 <code>waitReady()</code> 两条路径。所以这两处逻辑的回归只能靠 <code>check:browser</code> 本身发现，这也是为什么「全组同时红」必须当成工具故障而不是代码故障来查。</p>', cover_body = '',
                 summary = '上次给出「全红先查端口」的临时解法 CI_PORT=9123，有效但把负担留给人。这次把两件事做进 ci-browser.mjs：没给 CI_PORT 时用 node:net 的 listen(0) 向系统要空闲端口，不再碰固定号；waitReady 不再只看 r.ok（别人的站也返回 200），而是读正文验 /style.css?v= 指纹，连错直接报出对方 title 并退出。显式 CI_PORT / BASE / --no-server 行为不变。不带任何端口环境变量跑 check:browser 22 通过 0 失败。教训与主题降级同源：判据的输入不是你以为的那个东西。', category = 'log',
                 published_at = '2027-04-21 01:00:00', updated_at = datetime('now')
  WHERE slug = 'browser-check-port-auto';

INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'browser-check-port-auto' AND t.name = 'testing';
INSERT INTO tags (name) VALUES ('puppeteer') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'browser-check-port-auto' AND t.name = 'puppeteer';
INSERT INTO tags (name) VALUES ('ci') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'browser-check-port-auto' AND t.name = 'ci';
INSERT INTO tags (name) VALUES ('tooling') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'browser-check-port-auto' AND t.name = 'tooling';
