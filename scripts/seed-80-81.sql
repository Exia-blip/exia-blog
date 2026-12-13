-- 由 scripts/seed-80-81.mjs 生成，勿手改
-- 第 80~81 篇：每周两篇（周六 / 周三 09:00 北京时间 = 01:00 UTC），重放幂等
-- INSERT 带 html_content / cover_body：与 src/api.js 新建路径同口径

INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('ci-fixture-same-shape-target', 'CI 夹具里没有那篇文章：断言注入同形靶子，而不是放宽判据', '## 结论

`check:browser` 里有一条断言验「主题降级时 `.picks` 会显形」。它上线当天在真浏览器里改坏 CSS 验证过——把 `:root[data-theme="anzhiyu"] main.home .picks{display:none}` 改成 `display:block`，断言立刻红；把 `data-theme` 注入改成不存在的值，两条判据一起红。可第二天 CI 还是红了，报的是同一个 `.picks`：

```text
FAIL  .picks 被主题规则隐藏（absent）
```

不是规则失效，是**元素根本不在**。线上首页有那三篇精选文章，CI 夹具只灌了 `ci-fixture` 和 `ci-plain`，`picksHtml([])` 返回空串，DOM 里没有 `.picks`，`getComputedStyle` 自然拿不到东西。

修法不是放宽断言，是在元素缺失时往 `main.home` 注入一个**同形靶子**再量。验的还是那条 CSS 规则作用，主题真降级时靶子照样显形。

## 一、断言验的和夹具给的，不是同一个东西

这条断言最初是这么写的：

```js
const picks = document.querySelector(''main.home .picks'');
return { picksDisplay: picks ? getComputedStyle(picks).display : ''absent'' };
// ...
report(''P-148'', `.picks 被主题规则隐藏（${r.picksDisplay}）`, r.picksDisplay === ''none'');
```

设计意图很清楚：`none` 是正常，`block` 是降级。它确实是降级态的单点判据——[打开正常、刷新就乱](/p/stale-html-two-sources)那篇把整条链拆过，`.picks` 就是那张 `01/02/03` 文字列表，靠这一行 CSS 藏着。

问题出在 "DOM 里有 `.picks`" 这个**没写出来的前提**。首页渲染模板里，精选区的内容来自一个固定清单：

```js
const PICKS = [''success-but-not-through'', ''three-layer-cache'', ''pjax-hidden-target''];
```

三篇 slug 任一不在库里，或夹具没灌，那段 HTML 就是空串。CI 的 D1 夹具只有两篇测试文，`PICKS` 一篇都不匹配 → `picksHtml([])` → 空 → 没有元素 → `picksDisplay=''absent''` → 断言红。

这和[隐藏链接导致 Pjax 点不动](/p/pjax-hidden-target)是同一类问题：那次断言按 DOM 顺序挑了个 `a.pick`，元素在但尺寸 0×0，Puppeteer 点不了；这次元素压根不在。两次都不是页面错了，是**断言假设「线上有的东西，夹具里也有」**。

## 二、注入同形靶子

修法在断言侧，和 Pjax 那次的处理同构：

```js
let picks = document.querySelector(''main.home .picks'');
let picksInjected = false;
if (!picks) {
  const home = document.querySelector(''main.home'');
  if (home) {
    picks = document.createElement(''section'');
    picks.className = ''picks'';
    picks.innerHTML = ''<div class="picks-kicker"></div>'';
    home.appendChild(picks);
    picksInjected = true;
  }
}
```

关键是**同形**：靶子的 class 和结构足以让 `:root[data-theme="anzhiyu"] main.home .picks{display:none}` 这条选择器命中，又能被 `getComputedStyle` 量出 `display`。它不模拟内容，只模拟「选择器需要的那个元素」。

注意靶子只在元素缺失时注入。线上三篇精选都在，用真实元素量；CI 夹具缺，用靶子量。两条路径验的是同一条 CSS 规则，不是两份不同的判据。`picksInjected` 一并返回，方便排查时区分这次量的是真实节点还是补的靶子。

## 三、为什么不放松判据

面对 `absent`，最省事的改法是：

```js
r.picksDisplay === ''none'' || r.picksDisplay === ''absent''
```

一行就能让 CI 变绿，但它把断言变成了**空集恒真**——元素不在也算通过，等于这条判据在夹具环境里彻底失效。下次 CSS 真被改坏，CI 不会告诉你。

注入靶子的做法保留了判据的严格性：

| 场景 | 元素来源 | 正常态 | 降级态 |
|---|---|---|---|
| 线上 / 夹具齐全 | 真实 `.picks` | `none` | `block` |
| CI 夹具缺精选 | 注入的靶子 | `none` | `block` |

两种来源下，降级都能被抓到。这才是「判据不放松」的意思——不是把通过条件写死，而是保证失败条件在每条路径上都成立。

之前整理过三种典型的假绿：空集恒真、判据更弱、判据输入是它自己那一步的产物。这次如果选了 `|| ''absent''`，就正好踩中第一种——元素不在也算通过，和空集恒真一模一样。

## 四、CI 自己把它修了

这条修复的 commit 不是我手工提交的：

```text
71adc9f fix: 自动修复 CI [P-148] .picks 判据——CI 夹具无精选文章致元素 absent，注入同形靶子验 CSS 关系
Author: Exia <exia@users.noreply.github.com>
```

仓库挂着每小时跑一次的自动化：读 GitHub Actions 的失败日志 → 分清「判据错」还是「真 bug」→ 修 → `npm test` + `check:browser` → commit + push，但**不部署、不发版**。这次它判成判据错，因为失败项是 `absent` 而不是 `block`，且线上同样的断言是绿的。

这个分工是故意的：CI 红属于工具链故障，不该等人肉发现；但发版是有副作用的动作，必须留给人。自动化修完只提交，部署闸门照旧由 `npm run deploy` 走完整流程。

## 五、复现条件与验证

复现修复前的红：

1. 让本地 D1 夹具只含 `ci-fixture` / `ci-plain`，不包含 `PICKS` 三篇；
2. 跑 `CI_PORT=<空闲> npm run check:browser`；
3. 看 CSS 基线那组报 `FAIL .picks 被主题规则隐藏（absent）`。

修完后同样条件下全绿。反向验证也做过——把 CSS 规则改成 `display:block`，注入靶子照样报 `block`，断言红；这说明靶子不是摆设。

真正需要小心的不是这次红，而是**下次别把它改回去**。判据注释里写清了「验的是 CSS 规则生效，不是夹具恰好有那三篇文章」，就是给后来者留的刹车。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p><code>check:browser</code> 里有一条断言验「主题降级时 <code>.picks</code> 会显形」。它上线当天在真浏览器里改坏 CSS 验证过——把 <code>:root[data-theme=&quot;anzhiyu&quot;] main.home .picks{display:none}</code> 改成 <code>display:block</code>，断言立刻红；把 <code>data-theme</code> 注入改成不存在的值，两条判据一起红。可第二天 CI 还是红了，报的是同一个 <code>.picks</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">FAIL  .picks 被主题规则隐藏（absent）</code></pre></div>
<p>不是规则失效，是<strong>元素根本不在</strong>。线上首页有那三篇精选文章，CI 夹具只灌了 <code>ci-fixture</code> 和 <code>ci-plain</code>，<code>picksHtml([])</code> 返回空串，DOM 里没有 <code>.picks</code>，<code>getComputedStyle</code> 自然拿不到东西。</p>
<p>修法不是放宽断言，是在元素缺失时往 <code>main.home</code> 注入一个<strong>同形靶子</strong>再量。验的还是那条 CSS 规则作用，主题真降级时靶子照样显形。</p>
<h2 id="一-断言验的和夹具给的-不是同一个东西"><a class="h-anchor" href="#一-断言验的和夹具给的-不是同一个东西">#</a>一、断言验的和夹具给的，不是同一个东西</h2>
<p>这条断言最初是这么写的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> picks = document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;main.home .picks&#39;</span>);
<span class="tok-k">return</span> { picksDisplay: picks ? <span class="tok-f">getComputedStyle</span>(picks).display : <span class="tok-s">&#39;absent&#39;</span> };
<span class="tok-c">// ...</span>
<span class="tok-f">report</span>(<span class="tok-s">&#39;P-148&#39;</span>, <span class="tok-s">`.picks 被主题规则隐藏（${r.picksDisplay}）`</span>, r.picksDisplay === <span class="tok-s">&#39;none&#39;</span>);</code></pre></div>
<p>设计意图很清楚：<code>none</code> 是正常，<code>block</code> 是降级。它确实是降级态的单点判据——<a href="/p/stale-html-two-sources">打开正常、刷新就乱</a>那篇把整条链拆过，<code>.picks</code> 就是那张 <code>01/02/03</code> 文字列表，靠这一行 CSS 藏着。</p>
<p>问题出在 &quot;DOM 里有 <code>.picks</code>&quot; 这个<strong>没写出来的前提</strong>。首页渲染模板里，精选区的内容来自一个固定清单：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> PICKS = [<span class="tok-s">&#39;success-but-not-through&#39;</span>, <span class="tok-s">&#39;three-layer-cache&#39;</span>, <span class="tok-s">&#39;pjax-hidden-target&#39;</span>];</code></pre></div>
<p>三篇 slug 任一不在库里，或夹具没灌，那段 HTML 就是空串。CI 的 D1 夹具只有两篇测试文，<code>PICKS</code> 一篇都不匹配 → <code>picksHtml([])</code> → 空 → 没有元素 → <code>picksDisplay=&#39;absent&#39;</code> → 断言红。</p>
<p>这和<a href="/p/pjax-hidden-target">隐藏链接导致 Pjax 点不动</a>是同一类问题：那次断言按 DOM 顺序挑了个 <code>a.pick</code>，元素在但尺寸 0×0，Puppeteer 点不了；这次元素压根不在。两次都不是页面错了，是<strong>断言假设「线上有的东西，夹具里也有」</strong>。</p>
<h2 id="二-注入同形靶子"><a class="h-anchor" href="#二-注入同形靶子">#</a>二、注入同形靶子</h2>
<p>修法在断言侧，和 Pjax 那次的处理同构：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">let</span> picks = document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;main.home .picks&#39;</span>);
<span class="tok-k">let</span> picksInjected = <span class="tok-k">false</span>;
<span class="tok-k">if</span> (!picks) {
  <span class="tok-k">const</span> home = document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;main.home&#39;</span>);
  <span class="tok-k">if</span> (home) {
    picks = document.<span class="tok-f">createElement</span>(<span class="tok-s">&#39;section&#39;</span>);
    picks.className = <span class="tok-s">&#39;picks&#39;</span>;
    picks.innerHTML = <span class="tok-s">&#39;&lt;div class=&quot;picks-kicker&quot;&gt;&lt;/div&gt;&#39;</span>;
    home.<span class="tok-f">appendChild</span>(picks);
    picksInjected = <span class="tok-k">true</span>;
  }
}</code></pre></div>
<p>关键是<strong>同形</strong>：靶子的 class 和结构足以让 <code>:root[data-theme=&quot;anzhiyu&quot;] main.home .picks{display:none}</code> 这条选择器命中，又能被 <code>getComputedStyle</code> 量出 <code>display</code>。它不模拟内容，只模拟「选择器需要的那个元素」。</p>
<p>注意靶子只在元素缺失时注入。线上三篇精选都在，用真实元素量；CI 夹具缺，用靶子量。两条路径验的是同一条 CSS 规则，不是两份不同的判据。<code>picksInjected</code> 一并返回，方便排查时区分这次量的是真实节点还是补的靶子。</p>
<h2 id="三-为什么不放松判据"><a class="h-anchor" href="#三-为什么不放松判据">#</a>三、为什么不放松判据</h2>
<p>面对 <code>absent</code>，最省事的改法是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">r.picksDisplay === <span class="tok-s">&#39;none&#39;</span> || r.picksDisplay === <span class="tok-s">&#39;absent&#39;</span></code></pre></div>
<p>一行就能让 CI 变绿，但它把断言变成了<strong>空集恒真</strong>——元素不在也算通过，等于这条判据在夹具环境里彻底失效。下次 CSS 真被改坏，CI 不会告诉你。</p>
<p>注入靶子的做法保留了判据的严格性：</p>
<div class="table-wrap"><table><thead><tr><th>场景</th><th>元素来源</th><th>正常态</th><th>降级态</th></tr></thead><tbody><tr><td>线上 / 夹具齐全</td><td>真实 <code>.picks</code></td><td><code>none</code></td><td><code>block</code></td></tr><tr><td>CI 夹具缺精选</td><td>注入的靶子</td><td><code>none</code></td><td><code>block</code></td></tr></tbody></table></div>
<p>两种来源下，降级都能被抓到。这才是「判据不放松」的意思——不是把通过条件写死，而是保证失败条件在每条路径上都成立。</p>
<p>之前整理过三种典型的假绿：空集恒真、判据更弱、判据输入是它自己那一步的产物。这次如果选了 <code>|| &#39;absent&#39;</code>，就正好踩中第一种——元素不在也算通过，和空集恒真一模一样。</p>
<h2 id="四-ci-自己把它修了"><a class="h-anchor" href="#四-ci-自己把它修了">#</a>四、CI 自己把它修了</h2>
<p>这条修复的 commit 不是我手工提交的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">71adc9f fix: 自动修复 CI [P-148] .picks 判据——CI 夹具无精选文章致元素 absent，注入同形靶子验 CSS 关系
Author: Exia &lt;exia@users.noreply.github.com&gt;</code></pre></div>
<p>仓库挂着每小时跑一次的自动化：读 GitHub Actions 的失败日志 → 分清「判据错」还是「真 bug」→ 修 → <code>npm test</code> + <code>check:browser</code> → commit + push，但<strong>不部署、不发版</strong>。这次它判成判据错，因为失败项是 <code>absent</code> 而不是 <code>block</code>，且线上同样的断言是绿的。</p>
<p>这个分工是故意的：CI 红属于工具链故障，不该等人肉发现；但发版是有副作用的动作，必须留给人。自动化修完只提交，部署闸门照旧由 <code>npm run deploy</code> 走完整流程。</p>
<h2 id="五-复现条件与验证"><a class="h-anchor" href="#五-复现条件与验证">#</a>五、复现条件与验证</h2>
<p>复现修复前的红：</p>
<ol><li>让本地 D1 夹具只含 <code>ci-fixture</code> / <code>ci-plain</code>，不包含 <code>PICKS</code> 三篇；</li><li>跑 <code>CI_PORT=&lt;空闲&gt; npm run check:browser</code>；</li><li>看 CSS 基线那组报 <code>FAIL .picks 被主题规则隐藏（absent）</code>。</li></ol>
<p>修完后同样条件下全绿。反向验证也做过——把 CSS 规则改成 <code>display:block</code>，注入靶子照样报 <code>block</code>，断言红；这说明靶子不是摆设。</p>
<p>真正需要小心的不是这次红，而是<strong>下次别把它改回去</strong>。判据注释里写清了「验的是 CSS 规则生效，不是夹具恰好有那三篇文章」，就是给后来者留的刹车。</p>', '', 'log', '线上验了无数遍的 .picks 降级断言，第二天 CI 还是红了，报的是 absent 而不是 block。真相是 CI 夹具只灌 ci-fixture/ci-plain，PICKS 三篇一篇都不在，picksHtml([]) 返回空串，DOM 里没有 .picks 可量。修法不是给断言加 || absent（那是空集恒真），而是元素缺失时往 main.home 注入一个同形 section.picks，验的仍是 :root[data-theme=anzhiyu] main.home .picks{display:none} 这条 CSS 规则——主题真降级时靶子照样显形。与 Pjax 隐藏链接是同一类「断言假设线上有的夹具也有」。这次修复由每小时 automation 自动提交（71adc9f），只提交不部署。',
        '', 0, 0, 0, 1, '2027-04-24 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = 'CI 夹具里没有那篇文章：断言注入同形靶子，而不是放宽判据', content = '## 结论

`check:browser` 里有一条断言验「主题降级时 `.picks` 会显形」。它上线当天在真浏览器里改坏 CSS 验证过——把 `:root[data-theme="anzhiyu"] main.home .picks{display:none}` 改成 `display:block`，断言立刻红；把 `data-theme` 注入改成不存在的值，两条判据一起红。可第二天 CI 还是红了，报的是同一个 `.picks`：

```text
FAIL  .picks 被主题规则隐藏（absent）
```

不是规则失效，是**元素根本不在**。线上首页有那三篇精选文章，CI 夹具只灌了 `ci-fixture` 和 `ci-plain`，`picksHtml([])` 返回空串，DOM 里没有 `.picks`，`getComputedStyle` 自然拿不到东西。

修法不是放宽断言，是在元素缺失时往 `main.home` 注入一个**同形靶子**再量。验的还是那条 CSS 规则作用，主题真降级时靶子照样显形。

## 一、断言验的和夹具给的，不是同一个东西

这条断言最初是这么写的：

```js
const picks = document.querySelector(''main.home .picks'');
return { picksDisplay: picks ? getComputedStyle(picks).display : ''absent'' };
// ...
report(''P-148'', `.picks 被主题规则隐藏（${r.picksDisplay}）`, r.picksDisplay === ''none'');
```

设计意图很清楚：`none` 是正常，`block` 是降级。它确实是降级态的单点判据——[打开正常、刷新就乱](/p/stale-html-two-sources)那篇把整条链拆过，`.picks` 就是那张 `01/02/03` 文字列表，靠这一行 CSS 藏着。

问题出在 "DOM 里有 `.picks`" 这个**没写出来的前提**。首页渲染模板里，精选区的内容来自一个固定清单：

```js
const PICKS = [''success-but-not-through'', ''three-layer-cache'', ''pjax-hidden-target''];
```

三篇 slug 任一不在库里，或夹具没灌，那段 HTML 就是空串。CI 的 D1 夹具只有两篇测试文，`PICKS` 一篇都不匹配 → `picksHtml([])` → 空 → 没有元素 → `picksDisplay=''absent''` → 断言红。

这和[隐藏链接导致 Pjax 点不动](/p/pjax-hidden-target)是同一类问题：那次断言按 DOM 顺序挑了个 `a.pick`，元素在但尺寸 0×0，Puppeteer 点不了；这次元素压根不在。两次都不是页面错了，是**断言假设「线上有的东西，夹具里也有」**。

## 二、注入同形靶子

修法在断言侧，和 Pjax 那次的处理同构：

```js
let picks = document.querySelector(''main.home .picks'');
let picksInjected = false;
if (!picks) {
  const home = document.querySelector(''main.home'');
  if (home) {
    picks = document.createElement(''section'');
    picks.className = ''picks'';
    picks.innerHTML = ''<div class="picks-kicker"></div>'';
    home.appendChild(picks);
    picksInjected = true;
  }
}
```

关键是**同形**：靶子的 class 和结构足以让 `:root[data-theme="anzhiyu"] main.home .picks{display:none}` 这条选择器命中，又能被 `getComputedStyle` 量出 `display`。它不模拟内容，只模拟「选择器需要的那个元素」。

注意靶子只在元素缺失时注入。线上三篇精选都在，用真实元素量；CI 夹具缺，用靶子量。两条路径验的是同一条 CSS 规则，不是两份不同的判据。`picksInjected` 一并返回，方便排查时区分这次量的是真实节点还是补的靶子。

## 三、为什么不放松判据

面对 `absent`，最省事的改法是：

```js
r.picksDisplay === ''none'' || r.picksDisplay === ''absent''
```

一行就能让 CI 变绿，但它把断言变成了**空集恒真**——元素不在也算通过，等于这条判据在夹具环境里彻底失效。下次 CSS 真被改坏，CI 不会告诉你。

注入靶子的做法保留了判据的严格性：

| 场景 | 元素来源 | 正常态 | 降级态 |
|---|---|---|---|
| 线上 / 夹具齐全 | 真实 `.picks` | `none` | `block` |
| CI 夹具缺精选 | 注入的靶子 | `none` | `block` |

两种来源下，降级都能被抓到。这才是「判据不放松」的意思——不是把通过条件写死，而是保证失败条件在每条路径上都成立。

之前整理过三种典型的假绿：空集恒真、判据更弱、判据输入是它自己那一步的产物。这次如果选了 `|| ''absent''`，就正好踩中第一种——元素不在也算通过，和空集恒真一模一样。

## 四、CI 自己把它修了

这条修复的 commit 不是我手工提交的：

```text
71adc9f fix: 自动修复 CI [P-148] .picks 判据——CI 夹具无精选文章致元素 absent，注入同形靶子验 CSS 关系
Author: Exia <exia@users.noreply.github.com>
```

仓库挂着每小时跑一次的自动化：读 GitHub Actions 的失败日志 → 分清「判据错」还是「真 bug」→ 修 → `npm test` + `check:browser` → commit + push，但**不部署、不发版**。这次它判成判据错，因为失败项是 `absent` 而不是 `block`，且线上同样的断言是绿的。

这个分工是故意的：CI 红属于工具链故障，不该等人肉发现；但发版是有副作用的动作，必须留给人。自动化修完只提交，部署闸门照旧由 `npm run deploy` 走完整流程。

## 五、复现条件与验证

复现修复前的红：

1. 让本地 D1 夹具只含 `ci-fixture` / `ci-plain`，不包含 `PICKS` 三篇；
2. 跑 `CI_PORT=<空闲> npm run check:browser`；
3. 看 CSS 基线那组报 `FAIL .picks 被主题规则隐藏（absent）`。

修完后同样条件下全绿。反向验证也做过——把 CSS 规则改成 `display:block`，注入靶子照样报 `block`，断言红；这说明靶子不是摆设。

真正需要小心的不是这次红，而是**下次别把它改回去**。判据注释里写清了「验的是 CSS 规则生效，不是夹具恰好有那三篇文章」，就是给后来者留的刹车。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p><code>check:browser</code> 里有一条断言验「主题降级时 <code>.picks</code> 会显形」。它上线当天在真浏览器里改坏 CSS 验证过——把 <code>:root[data-theme=&quot;anzhiyu&quot;] main.home .picks{display:none}</code> 改成 <code>display:block</code>，断言立刻红；把 <code>data-theme</code> 注入改成不存在的值，两条判据一起红。可第二天 CI 还是红了，报的是同一个 <code>.picks</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">FAIL  .picks 被主题规则隐藏（absent）</code></pre></div>
<p>不是规则失效，是<strong>元素根本不在</strong>。线上首页有那三篇精选文章，CI 夹具只灌了 <code>ci-fixture</code> 和 <code>ci-plain</code>，<code>picksHtml([])</code> 返回空串，DOM 里没有 <code>.picks</code>，<code>getComputedStyle</code> 自然拿不到东西。</p>
<p>修法不是放宽断言，是在元素缺失时往 <code>main.home</code> 注入一个<strong>同形靶子</strong>再量。验的还是那条 CSS 规则作用，主题真降级时靶子照样显形。</p>
<h2 id="一-断言验的和夹具给的-不是同一个东西"><a class="h-anchor" href="#一-断言验的和夹具给的-不是同一个东西">#</a>一、断言验的和夹具给的，不是同一个东西</h2>
<p>这条断言最初是这么写的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> picks = document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;main.home .picks&#39;</span>);
<span class="tok-k">return</span> { picksDisplay: picks ? <span class="tok-f">getComputedStyle</span>(picks).display : <span class="tok-s">&#39;absent&#39;</span> };
<span class="tok-c">// ...</span>
<span class="tok-f">report</span>(<span class="tok-s">&#39;P-148&#39;</span>, <span class="tok-s">`.picks 被主题规则隐藏（${r.picksDisplay}）`</span>, r.picksDisplay === <span class="tok-s">&#39;none&#39;</span>);</code></pre></div>
<p>设计意图很清楚：<code>none</code> 是正常，<code>block</code> 是降级。它确实是降级态的单点判据——<a href="/p/stale-html-two-sources">打开正常、刷新就乱</a>那篇把整条链拆过，<code>.picks</code> 就是那张 <code>01/02/03</code> 文字列表，靠这一行 CSS 藏着。</p>
<p>问题出在 &quot;DOM 里有 <code>.picks</code>&quot; 这个<strong>没写出来的前提</strong>。首页渲染模板里，精选区的内容来自一个固定清单：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> PICKS = [<span class="tok-s">&#39;success-but-not-through&#39;</span>, <span class="tok-s">&#39;three-layer-cache&#39;</span>, <span class="tok-s">&#39;pjax-hidden-target&#39;</span>];</code></pre></div>
<p>三篇 slug 任一不在库里，或夹具没灌，那段 HTML 就是空串。CI 的 D1 夹具只有两篇测试文，<code>PICKS</code> 一篇都不匹配 → <code>picksHtml([])</code> → 空 → 没有元素 → <code>picksDisplay=&#39;absent&#39;</code> → 断言红。</p>
<p>这和<a href="/p/pjax-hidden-target">隐藏链接导致 Pjax 点不动</a>是同一类问题：那次断言按 DOM 顺序挑了个 <code>a.pick</code>，元素在但尺寸 0×0，Puppeteer 点不了；这次元素压根不在。两次都不是页面错了，是<strong>断言假设「线上有的东西，夹具里也有」</strong>。</p>
<h2 id="二-注入同形靶子"><a class="h-anchor" href="#二-注入同形靶子">#</a>二、注入同形靶子</h2>
<p>修法在断言侧，和 Pjax 那次的处理同构：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">let</span> picks = document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;main.home .picks&#39;</span>);
<span class="tok-k">let</span> picksInjected = <span class="tok-k">false</span>;
<span class="tok-k">if</span> (!picks) {
  <span class="tok-k">const</span> home = document.<span class="tok-f">querySelector</span>(<span class="tok-s">&#39;main.home&#39;</span>);
  <span class="tok-k">if</span> (home) {
    picks = document.<span class="tok-f">createElement</span>(<span class="tok-s">&#39;section&#39;</span>);
    picks.className = <span class="tok-s">&#39;picks&#39;</span>;
    picks.innerHTML = <span class="tok-s">&#39;&lt;div class=&quot;picks-kicker&quot;&gt;&lt;/div&gt;&#39;</span>;
    home.<span class="tok-f">appendChild</span>(picks);
    picksInjected = <span class="tok-k">true</span>;
  }
}</code></pre></div>
<p>关键是<strong>同形</strong>：靶子的 class 和结构足以让 <code>:root[data-theme=&quot;anzhiyu&quot;] main.home .picks{display:none}</code> 这条选择器命中，又能被 <code>getComputedStyle</code> 量出 <code>display</code>。它不模拟内容，只模拟「选择器需要的那个元素」。</p>
<p>注意靶子只在元素缺失时注入。线上三篇精选都在，用真实元素量；CI 夹具缺，用靶子量。两条路径验的是同一条 CSS 规则，不是两份不同的判据。<code>picksInjected</code> 一并返回，方便排查时区分这次量的是真实节点还是补的靶子。</p>
<h2 id="三-为什么不放松判据"><a class="h-anchor" href="#三-为什么不放松判据">#</a>三、为什么不放松判据</h2>
<p>面对 <code>absent</code>，最省事的改法是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">r.picksDisplay === <span class="tok-s">&#39;none&#39;</span> || r.picksDisplay === <span class="tok-s">&#39;absent&#39;</span></code></pre></div>
<p>一行就能让 CI 变绿，但它把断言变成了<strong>空集恒真</strong>——元素不在也算通过，等于这条判据在夹具环境里彻底失效。下次 CSS 真被改坏，CI 不会告诉你。</p>
<p>注入靶子的做法保留了判据的严格性：</p>
<div class="table-wrap"><table><thead><tr><th>场景</th><th>元素来源</th><th>正常态</th><th>降级态</th></tr></thead><tbody><tr><td>线上 / 夹具齐全</td><td>真实 <code>.picks</code></td><td><code>none</code></td><td><code>block</code></td></tr><tr><td>CI 夹具缺精选</td><td>注入的靶子</td><td><code>none</code></td><td><code>block</code></td></tr></tbody></table></div>
<p>两种来源下，降级都能被抓到。这才是「判据不放松」的意思——不是把通过条件写死，而是保证失败条件在每条路径上都成立。</p>
<p>之前整理过三种典型的假绿：空集恒真、判据更弱、判据输入是它自己那一步的产物。这次如果选了 <code>|| &#39;absent&#39;</code>，就正好踩中第一种——元素不在也算通过，和空集恒真一模一样。</p>
<h2 id="四-ci-自己把它修了"><a class="h-anchor" href="#四-ci-自己把它修了">#</a>四、CI 自己把它修了</h2>
<p>这条修复的 commit 不是我手工提交的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">71adc9f fix: 自动修复 CI [P-148] .picks 判据——CI 夹具无精选文章致元素 absent，注入同形靶子验 CSS 关系
Author: Exia &lt;exia@users.noreply.github.com&gt;</code></pre></div>
<p>仓库挂着每小时跑一次的自动化：读 GitHub Actions 的失败日志 → 分清「判据错」还是「真 bug」→ 修 → <code>npm test</code> + <code>check:browser</code> → commit + push，但<strong>不部署、不发版</strong>。这次它判成判据错，因为失败项是 <code>absent</code> 而不是 <code>block</code>，且线上同样的断言是绿的。</p>
<p>这个分工是故意的：CI 红属于工具链故障，不该等人肉发现；但发版是有副作用的动作，必须留给人。自动化修完只提交，部署闸门照旧由 <code>npm run deploy</code> 走完整流程。</p>
<h2 id="五-复现条件与验证"><a class="h-anchor" href="#五-复现条件与验证">#</a>五、复现条件与验证</h2>
<p>复现修复前的红：</p>
<ol><li>让本地 D1 夹具只含 <code>ci-fixture</code> / <code>ci-plain</code>，不包含 <code>PICKS</code> 三篇；</li><li>跑 <code>CI_PORT=&lt;空闲&gt; npm run check:browser</code>；</li><li>看 CSS 基线那组报 <code>FAIL .picks 被主题规则隐藏（absent）</code>。</li></ol>
<p>修完后同样条件下全绿。反向验证也做过——把 CSS 规则改成 <code>display:block</code>，注入靶子照样报 <code>block</code>，断言红；这说明靶子不是摆设。</p>
<p>真正需要小心的不是这次红，而是<strong>下次别把它改回去</strong>。判据注释里写清了「验的是 CSS 规则生效，不是夹具恰好有那三篇文章」，就是给后来者留的刹车。</p>', cover_body = '',
                 summary = '线上验了无数遍的 .picks 降级断言，第二天 CI 还是红了，报的是 absent 而不是 block。真相是 CI 夹具只灌 ci-fixture/ci-plain，PICKS 三篇一篇都不在，picksHtml([]) 返回空串，DOM 里没有 .picks 可量。修法不是给断言加 || absent（那是空集恒真），而是元素缺失时往 main.home 注入一个同形 section.picks，验的仍是 :root[data-theme=anzhiyu] main.home .picks{display:none} 这条 CSS 规则——主题真降级时靶子照样显形。与 Pjax 隐藏链接是同一类「断言假设线上有的夹具也有」。这次修复由每小时 automation 自动提交（71adc9f），只提交不部署。', category = 'log',
                 published_at = '2027-04-24 01:00:00', updated_at = datetime('now')
  WHERE slug = 'ci-fixture-same-shape-target';

INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'ci-fixture-same-shape-target' AND t.name = 'testing';
INSERT INTO tags (name) VALUES ('ci') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'ci-fixture-same-shape-target' AND t.name = 'ci';
INSERT INTO tags (name) VALUES ('puppeteer') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'ci-fixture-same-shape-target' AND t.name = 'puppeteer';
INSERT INTO tags (name) VALUES ('css') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'ci-fixture-same-shape-target' AND t.name = 'css';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('post-deploy-check-false-red', '部署后体检红了，先别重发：两类与代码无关的假红', '## 结论

`npm run deploy` 跑完，最后一步线上体检红了。代码已经上线，这时候最容易做的错误动作是**立刻重发**——把一次环境噪声当成回归，回滚或再部署一遍，反而把缓存窗口搅得更乱。

实际有两类红与本次改动无关：

1. **ETag / 304 那一族**：页面 `s-maxage=300`，部署后五分钟内边缘可能还在吐旧 HTML，HEAD 与 GET 的 ETag 对不上；
2. **`TypeError: fetch failed`**：体检脚本发请求时网络抖动，一次请求没出去，不是页面坏了。

判据不是「红了多少条」，是**失败项是否全落在缓存时序 / 网络这一族，以及等一会儿重跑是否自己变绿**。这次第一次 `fetch failed`，重跑 143 通过 0 失败；之前另一次 `/archive` 的 ETag 不一致，轮询到 HEAD/GET 的 ETag 对齐后重跑同样全绿。

## 一、双检设计：先取基线，再验收

部署闸门的顺序是固定的：

```text
配置体检 → npm test → 库结构 → 部署前线上体检（取旧版本基线）
        → 带新资源版本号部署 → 部署后线上体检（验收）
```

两次 `check:live` 打的都是主域，但含义完全不同：

| 次序 | 打的是 | 作用 |
|---|---|---|
| 部署前 | 当前线上旧版本 | 基线：分清红项是这次引入的，还是线上本来就有的 |
| 部署后 | 刚上线的版本 | 验收：这次改动到底有没有出问题 |

基线红就该停下先修线上，不能带着已知问题发版。紧急情况下有显式逃生口 `npm run deploy -- --skip-live-precheck`，但跳过之后就没有对照——部署后的红再也无法归类是「新引入」还是「历史遗留」。这个顺序由 `scripts/test-deploy-gates.mjs` 锁住，它查的是调用出现的**次序**，不只是有没有这一句。

所以「部署后红」这句话本身信息量很低。它是红在基线上也红的地方，还是基线上绿、刚变红的？是缓存时序那一族，还是响应头、CSP、缓存规则这类真判据？

## 二、第一类：ETag / 304 缓存窗口

`check:live` 里有一组请求会先发 HEAD 拿 ETag，再用 `If-None-Match` 发 GET 验 304。页面头是 `max-age=0, s-maxage=300`，边缘节点在窗口内可能各自持有不同代的副本：

```text
HEAD /archive  → ETag: "old"
GET  /archive  → ETag: "new"
```

两条请求打到不同边缘副本，ETag 就不一致。这和[三层缓存](/p/three-layer-cache)里讲的分层有关：浏览器那层 `max-age=0` 每次回源校验，但 CF 边缘那层还认 `s-maxage=300`。

这不是代码回归——旧版本部署后同样会撞，只是碰巧没在那五分钟内跑体检。v1.2.8 那次部署完立刻跑是 134/4，四条全是 `/archive` 的 ETag/304；等窗口过后再跑 138/0。

判断方法很直接：轮询等 HEAD 和 GET 的 ETag 对齐，再重跑。

```bash
for i in $(seq 1 16); do
  h=$(curl -sI https://exia.de5.net/archive | grep -i ''^etag'' | tr -d ''\r'' | cut -d'' '' -f2)
  g=$(curl -sD - -o /dev/null https://exia.de5.net/archive | grep -i ''^etag'' | tr -d ''\r'' | cut -d'' '' -f2)
  [ "$h" = "$g" ] && { echo MATCH; break; }
  sleep 20
done
npm run check:live
```

## 三、第二类：`fetch failed`

这次的失败项更短：

```text
TypeError: fetch failed
```

不是断言比对失败，是请求根本没发出去。本机代理当时正在抽风——对 `github.com:443` 的 CONNECT 一直返回 502。体检脚本请求主域时同一条链路也抖了一下，一次 `fetch` 没起来。

这类红的特征是：

- 失败信息是异常而不是「期望 X 实际 Y」；
- 只在某些项出现，其他打同一个域名的项全绿；
- 重跑就好，不需要改任何代码。

处理方式和 ETag 那类一样——重跑。区别是它连等待窗口都不用，纯粹是一次性的网络事件。

## 四、两种错误记法

DEPLOY.md 里专门写了一段，因为这两种记法都会污染后续判断：

**不能记成「曾经失败过」**。把那次红写进基线，下一次部署看到同样的红就会以为是老问题，放过真回归。

**也不能记成「不用管」**。如果失败项里混进一条响应头或 CSP 的断言，那是真回归，用「反正是假红」盖过去就漏掉了。

正确的记法是三层：

1. **当时**：看失败项落在哪一族；缓存/网络族才可能是假红；
2. **随后**：等窗口（ETag 类）或直接重跑（fetch 类）；
3. **最后**：确认重跑全绿，且失败项此前全在那一族里——三者都成立才算假红。

这和[端口假红](/p/browser-check-port-auto)的思路一致：**全组同时红、且包含没改过的功能，先怀疑工具或环境**。区别是这次只有一小组红，其余 140 多项正常，所以不能靠「全红」这个特征来判断，得逐条看失败项的性质。

## 五、判断表

| 现象 | 归类 | 动作 |
|---|---|---|
| HEAD/GET ETag 不一致，304 相关 | 缓存时序 | 等 `s-maxage` 窗口过后重跑 |
| `TypeError: fetch failed`，其他同域名项绿 | 网络抖动 | 直接重跑 |
| 基线也红的项 | 历史遗留 | 不属本次回归，但要先修线上再发版 |
| 响应头 / CSP / 缓存规则 / srcset 实物断言红 | 真回归 | 修代码重发 |
| 11 组全红且含未改动功能 | 测试连错服务 | 查端口与目标指纹 |

最后一行不是这次的情形，放进来是因为它最容易被误判成「部署把站搞崩了」——实际上测试根本没连到本站。

## 六、复现条件与验证

要复现第一类，在刚部署完的五分钟内跑 `curl -sI` 和 `curl -sD -` 各取一次 `/archive` 的 ETag，比较是否一致；不一致时 `npm run check:live` 必红。等窗口过后再跑，143/0。

第二类不好刻意复现，它是代理异常时的副产品。可验证的是**重跑稳定性**：两次连续 `npm run check:live`，若第一次红第二次绿且期间没有改任何代码，就说明红来自环境。

闸门顺序本身有断言守着：`scripts/test-deploy-gates.mjs` 查 `check:live` 在 `wrangler deploy` 前后各出现一次，改 `deploy.mjs` 时顺序错了会红。这条不检查「假红怎么归类」——归类靠人看失败项，工具只保证你有基线可比。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p><code>npm run deploy</code> 跑完，最后一步线上体检红了。代码已经上线，这时候最容易做的错误动作是<strong>立刻重发</strong>——把一次环境噪声当成回归，回滚或再部署一遍，反而把缓存窗口搅得更乱。</p>
<p>实际有两类红与本次改动无关：</p>
<ol><li><strong>ETag / 304 那一族</strong>：页面 <code>s-maxage=300</code>，部署后五分钟内边缘可能还在吐旧 HTML，HEAD 与 GET 的 ETag 对不上；</li><li><strong><code>TypeError: fetch failed</code></strong>：体检脚本发请求时网络抖动，一次请求没出去，不是页面坏了。</li></ol>
<p>判据不是「红了多少条」，是<strong>失败项是否全落在缓存时序 / 网络这一族，以及等一会儿重跑是否自己变绿</strong>。这次第一次 <code>fetch failed</code>，重跑 143 通过 0 失败；之前另一次 <code>/archive</code> 的 ETag 不一致，轮询到 HEAD/GET 的 ETag 对齐后重跑同样全绿。</p>
<h2 id="一-双检设计-先取基线-再验收"><a class="h-anchor" href="#一-双检设计-先取基线-再验收">#</a>一、双检设计：先取基线，再验收</h2>
<p>部署闸门的顺序是固定的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">配置体检 → npm test → 库结构 → 部署前线上体检（取旧版本基线）
        → 带新资源版本号部署 → 部署后线上体检（验收）</code></pre></div>
<p>两次 <code>check:live</code> 打的都是主域，但含义完全不同：</p>
<div class="table-wrap"><table><thead><tr><th>次序</th><th>打的是</th><th>作用</th></tr></thead><tbody><tr><td>部署前</td><td>当前线上旧版本</td><td>基线：分清红项是这次引入的，还是线上本来就有的</td></tr><tr><td>部署后</td><td>刚上线的版本</td><td>验收：这次改动到底有没有出问题</td></tr></tbody></table></div>
<p>基线红就该停下先修线上，不能带着已知问题发版。紧急情况下有显式逃生口 <code>npm run deploy -- --skip-live-precheck</code>，但跳过之后就没有对照——部署后的红再也无法归类是「新引入」还是「历史遗留」。这个顺序由 <code>scripts/test-deploy-gates.mjs</code> 锁住，它查的是调用出现的<strong>次序</strong>，不只是有没有这一句。</p>
<p>所以「部署后红」这句话本身信息量很低。它是红在基线上也红的地方，还是基线上绿、刚变红的？是缓存时序那一族，还是响应头、CSP、缓存规则这类真判据？</p>
<h2 id="二-第一类-etag-304-缓存窗口"><a class="h-anchor" href="#二-第一类-etag-304-缓存窗口">#</a>二、第一类：ETag / 304 缓存窗口</h2>
<p><code>check:live</code> 里有一组请求会先发 HEAD 拿 ETag，再用 <code>If-None-Match</code> 发 GET 验 304。页面头是 <code>max-age=0, s-maxage=300</code>，边缘节点在窗口内可能各自持有不同代的副本：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">HEAD /archive  → ETag: &quot;old&quot;
GET  /archive  → ETag: &quot;new&quot;</code></pre></div>
<p>两条请求打到不同边缘副本，ETag 就不一致。这和<a href="/p/three-layer-cache">三层缓存</a>里讲的分层有关：浏览器那层 <code>max-age=0</code> 每次回源校验，但 CF 边缘那层还认 <code>s-maxage=300</code>。</p>
<p>这不是代码回归——旧版本部署后同样会撞，只是碰巧没在那五分钟内跑体检。v1.2.8 那次部署完立刻跑是 134/4，四条全是 <code>/archive</code> 的 ETag/304；等窗口过后再跑 138/0。</p>
<p>判断方法很直接：轮询等 HEAD 和 GET 的 ETag 对齐，再重跑。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">for</span> i in <span class="tok-f">$</span>(seq <span class="tok-n">1</span> <span class="tok-n">16</span>); <span class="tok-k">do</span>
  h=<span class="tok-f">$</span>(<span class="tok-k">curl</span> -sI https:<span class="tok-c">//exia.de5.net/archive | grep -i &#39;^etag&#39; | tr -d &#39;\r&#39; | cut -d&#39; &#39; -f2)</span>
  g=<span class="tok-f">$</span>(<span class="tok-k">curl</span> -sD - -o /dev/null https:<span class="tok-c">//exia.de5.net/archive | grep -i &#39;^etag&#39; | tr -d &#39;\r&#39; | cut -d&#39; &#39; -f2)</span>
  [ <span class="tok-s">&quot;$h&quot;</span> = <span class="tok-s">&quot;$g&quot;</span> ] &amp;&amp; { <span class="tok-k">echo</span> MATCH; break; }
  sleep <span class="tok-n">20</span>
<span class="tok-k">done</span>
<span class="tok-k">npm</span> run check:live</code></pre></div>
<h2 id="三-第二类-fetch-failed"><a class="h-anchor" href="#三-第二类-fetch-failed">#</a>三、第二类：<code>fetch failed</code></h2>
<p>这次的失败项更短：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">TypeError: fetch failed</code></pre></div>
<p>不是断言比对失败，是请求根本没发出去。本机代理当时正在抽风——对 <code>github.com:443</code> 的 CONNECT 一直返回 502。体检脚本请求主域时同一条链路也抖了一下，一次 <code>fetch</code> 没起来。</p>
<p>这类红的特征是：</p>
<ul><li>失败信息是异常而不是「期望 X 实际 Y」；</li><li>只在某些项出现，其他打同一个域名的项全绿；</li><li>重跑就好，不需要改任何代码。</li></ul>
<p>处理方式和 ETag 那类一样——重跑。区别是它连等待窗口都不用，纯粹是一次性的网络事件。</p>
<h2 id="四-两种错误记法"><a class="h-anchor" href="#四-两种错误记法">#</a>四、两种错误记法</h2>
<p>DEPLOY.md 里专门写了一段，因为这两种记法都会污染后续判断：</p>
<p><strong>不能记成「曾经失败过」</strong>。把那次红写进基线，下一次部署看到同样的红就会以为是老问题，放过真回归。</p>
<p><strong>也不能记成「不用管」</strong>。如果失败项里混进一条响应头或 CSP 的断言，那是真回归，用「反正是假红」盖过去就漏掉了。</p>
<p>正确的记法是三层：</p>
<ol><li><strong>当时</strong>：看失败项落在哪一族；缓存/网络族才可能是假红；</li><li><strong>随后</strong>：等窗口（ETag 类）或直接重跑（fetch 类）；</li><li><strong>最后</strong>：确认重跑全绿，且失败项此前全在那一族里——三者都成立才算假红。</li></ol>
<p>这和<a href="/p/browser-check-port-auto">端口假红</a>的思路一致：<strong>全组同时红、且包含没改过的功能，先怀疑工具或环境</strong>。区别是这次只有一小组红，其余 140 多项正常，所以不能靠「全红」这个特征来判断，得逐条看失败项的性质。</p>
<h2 id="五-判断表"><a class="h-anchor" href="#五-判断表">#</a>五、判断表</h2>
<div class="table-wrap"><table><thead><tr><th>现象</th><th>归类</th><th>动作</th></tr></thead><tbody><tr><td>HEAD/GET ETag 不一致，304 相关</td><td>缓存时序</td><td>等 <code>s-maxage</code> 窗口过后重跑</td></tr><tr><td><code>TypeError: fetch failed</code>，其他同域名项绿</td><td>网络抖动</td><td>直接重跑</td></tr><tr><td>基线也红的项</td><td>历史遗留</td><td>不属本次回归，但要先修线上再发版</td></tr><tr><td>响应头 / CSP / 缓存规则 / srcset 实物断言红</td><td>真回归</td><td>修代码重发</td></tr><tr><td>11 组全红且含未改动功能</td><td>测试连错服务</td><td>查端口与目标指纹</td></tr></tbody></table></div>
<p>最后一行不是这次的情形，放进来是因为它最容易被误判成「部署把站搞崩了」——实际上测试根本没连到本站。</p>
<h2 id="六-复现条件与验证"><a class="h-anchor" href="#六-复现条件与验证">#</a>六、复现条件与验证</h2>
<p>要复现第一类，在刚部署完的五分钟内跑 <code>curl -sI</code> 和 <code>curl -sD -</code> 各取一次 <code>/archive</code> 的 ETag，比较是否一致；不一致时 <code>npm run check:live</code> 必红。等窗口过后再跑，143/0。</p>
<p>第二类不好刻意复现，它是代理异常时的副产品。可验证的是<strong>重跑稳定性</strong>：两次连续 <code>npm run check:live</code>，若第一次红第二次绿且期间没有改任何代码，就说明红来自环境。</p>
<p>闸门顺序本身有断言守着：<code>scripts/test-deploy-gates.mjs</code> 查 <code>check:live</code> 在 <code>wrangler deploy</code> 前后各出现一次，改 <code>deploy.mjs</code> 时顺序错了会红。这条不检查「假红怎么归类」——归类靠人看失败项，工具只保证你有基线可比。</p>', '', 'log', 'npm run deploy 最后一步线上体检红，最危险的动作是立刻回滚重发。两类红与本次改动无关：HEAD/GET 的 ETag/304 不一致（页面 s-maxage=300，部署后五分钟内边缘可能吐旧副本），以及 TypeError: fetch failed（网络抖动，一次请求没发出去）。判据不是红了几条，而是失败项是否全落在缓存时序/网络这一族，等窗口过后再跑是否自己变绿。双检设计先取旧版本基线再验收，基线红该停下；部署后的红要逐条看性质，不能记成「曾经失败过」污染基线，也不能记成「不用管」漏掉真回归。附判断表：哪类等窗口、哪类直接重跑、哪类必须修代码。',
        '', 0, 0, 0, 1, '2027-04-28 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '部署后体检红了，先别重发：两类与代码无关的假红', content = '## 结论

`npm run deploy` 跑完，最后一步线上体检红了。代码已经上线，这时候最容易做的错误动作是**立刻重发**——把一次环境噪声当成回归，回滚或再部署一遍，反而把缓存窗口搅得更乱。

实际有两类红与本次改动无关：

1. **ETag / 304 那一族**：页面 `s-maxage=300`，部署后五分钟内边缘可能还在吐旧 HTML，HEAD 与 GET 的 ETag 对不上；
2. **`TypeError: fetch failed`**：体检脚本发请求时网络抖动，一次请求没出去，不是页面坏了。

判据不是「红了多少条」，是**失败项是否全落在缓存时序 / 网络这一族，以及等一会儿重跑是否自己变绿**。这次第一次 `fetch failed`，重跑 143 通过 0 失败；之前另一次 `/archive` 的 ETag 不一致，轮询到 HEAD/GET 的 ETag 对齐后重跑同样全绿。

## 一、双检设计：先取基线，再验收

部署闸门的顺序是固定的：

```text
配置体检 → npm test → 库结构 → 部署前线上体检（取旧版本基线）
        → 带新资源版本号部署 → 部署后线上体检（验收）
```

两次 `check:live` 打的都是主域，但含义完全不同：

| 次序 | 打的是 | 作用 |
|---|---|---|
| 部署前 | 当前线上旧版本 | 基线：分清红项是这次引入的，还是线上本来就有的 |
| 部署后 | 刚上线的版本 | 验收：这次改动到底有没有出问题 |

基线红就该停下先修线上，不能带着已知问题发版。紧急情况下有显式逃生口 `npm run deploy -- --skip-live-precheck`，但跳过之后就没有对照——部署后的红再也无法归类是「新引入」还是「历史遗留」。这个顺序由 `scripts/test-deploy-gates.mjs` 锁住，它查的是调用出现的**次序**，不只是有没有这一句。

所以「部署后红」这句话本身信息量很低。它是红在基线上也红的地方，还是基线上绿、刚变红的？是缓存时序那一族，还是响应头、CSP、缓存规则这类真判据？

## 二、第一类：ETag / 304 缓存窗口

`check:live` 里有一组请求会先发 HEAD 拿 ETag，再用 `If-None-Match` 发 GET 验 304。页面头是 `max-age=0, s-maxage=300`，边缘节点在窗口内可能各自持有不同代的副本：

```text
HEAD /archive  → ETag: "old"
GET  /archive  → ETag: "new"
```

两条请求打到不同边缘副本，ETag 就不一致。这和[三层缓存](/p/three-layer-cache)里讲的分层有关：浏览器那层 `max-age=0` 每次回源校验，但 CF 边缘那层还认 `s-maxage=300`。

这不是代码回归——旧版本部署后同样会撞，只是碰巧没在那五分钟内跑体检。v1.2.8 那次部署完立刻跑是 134/4，四条全是 `/archive` 的 ETag/304；等窗口过后再跑 138/0。

判断方法很直接：轮询等 HEAD 和 GET 的 ETag 对齐，再重跑。

```bash
for i in $(seq 1 16); do
  h=$(curl -sI https://exia.de5.net/archive | grep -i ''^etag'' | tr -d ''\r'' | cut -d'' '' -f2)
  g=$(curl -sD - -o /dev/null https://exia.de5.net/archive | grep -i ''^etag'' | tr -d ''\r'' | cut -d'' '' -f2)
  [ "$h" = "$g" ] && { echo MATCH; break; }
  sleep 20
done
npm run check:live
```

## 三、第二类：`fetch failed`

这次的失败项更短：

```text
TypeError: fetch failed
```

不是断言比对失败，是请求根本没发出去。本机代理当时正在抽风——对 `github.com:443` 的 CONNECT 一直返回 502。体检脚本请求主域时同一条链路也抖了一下，一次 `fetch` 没起来。

这类红的特征是：

- 失败信息是异常而不是「期望 X 实际 Y」；
- 只在某些项出现，其他打同一个域名的项全绿；
- 重跑就好，不需要改任何代码。

处理方式和 ETag 那类一样——重跑。区别是它连等待窗口都不用，纯粹是一次性的网络事件。

## 四、两种错误记法

DEPLOY.md 里专门写了一段，因为这两种记法都会污染后续判断：

**不能记成「曾经失败过」**。把那次红写进基线，下一次部署看到同样的红就会以为是老问题，放过真回归。

**也不能记成「不用管」**。如果失败项里混进一条响应头或 CSP 的断言，那是真回归，用「反正是假红」盖过去就漏掉了。

正确的记法是三层：

1. **当时**：看失败项落在哪一族；缓存/网络族才可能是假红；
2. **随后**：等窗口（ETag 类）或直接重跑（fetch 类）；
3. **最后**：确认重跑全绿，且失败项此前全在那一族里——三者都成立才算假红。

这和[端口假红](/p/browser-check-port-auto)的思路一致：**全组同时红、且包含没改过的功能，先怀疑工具或环境**。区别是这次只有一小组红，其余 140 多项正常，所以不能靠「全红」这个特征来判断，得逐条看失败项的性质。

## 五、判断表

| 现象 | 归类 | 动作 |
|---|---|---|
| HEAD/GET ETag 不一致，304 相关 | 缓存时序 | 等 `s-maxage` 窗口过后重跑 |
| `TypeError: fetch failed`，其他同域名项绿 | 网络抖动 | 直接重跑 |
| 基线也红的项 | 历史遗留 | 不属本次回归，但要先修线上再发版 |
| 响应头 / CSP / 缓存规则 / srcset 实物断言红 | 真回归 | 修代码重发 |
| 11 组全红且含未改动功能 | 测试连错服务 | 查端口与目标指纹 |

最后一行不是这次的情形，放进来是因为它最容易被误判成「部署把站搞崩了」——实际上测试根本没连到本站。

## 六、复现条件与验证

要复现第一类，在刚部署完的五分钟内跑 `curl -sI` 和 `curl -sD -` 各取一次 `/archive` 的 ETag，比较是否一致；不一致时 `npm run check:live` 必红。等窗口过后再跑，143/0。

第二类不好刻意复现，它是代理异常时的副产品。可验证的是**重跑稳定性**：两次连续 `npm run check:live`，若第一次红第二次绿且期间没有改任何代码，就说明红来自环境。

闸门顺序本身有断言守着：`scripts/test-deploy-gates.mjs` 查 `check:live` 在 `wrangler deploy` 前后各出现一次，改 `deploy.mjs` 时顺序错了会红。这条不检查「假红怎么归类」——归类靠人看失败项，工具只保证你有基线可比。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p><code>npm run deploy</code> 跑完，最后一步线上体检红了。代码已经上线，这时候最容易做的错误动作是<strong>立刻重发</strong>——把一次环境噪声当成回归，回滚或再部署一遍，反而把缓存窗口搅得更乱。</p>
<p>实际有两类红与本次改动无关：</p>
<ol><li><strong>ETag / 304 那一族</strong>：页面 <code>s-maxage=300</code>，部署后五分钟内边缘可能还在吐旧 HTML，HEAD 与 GET 的 ETag 对不上；</li><li><strong><code>TypeError: fetch failed</code></strong>：体检脚本发请求时网络抖动，一次请求没出去，不是页面坏了。</li></ol>
<p>判据不是「红了多少条」，是<strong>失败项是否全落在缓存时序 / 网络这一族，以及等一会儿重跑是否自己变绿</strong>。这次第一次 <code>fetch failed</code>，重跑 143 通过 0 失败；之前另一次 <code>/archive</code> 的 ETag 不一致，轮询到 HEAD/GET 的 ETag 对齐后重跑同样全绿。</p>
<h2 id="一-双检设计-先取基线-再验收"><a class="h-anchor" href="#一-双检设计-先取基线-再验收">#</a>一、双检设计：先取基线，再验收</h2>
<p>部署闸门的顺序是固定的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">配置体检 → npm test → 库结构 → 部署前线上体检（取旧版本基线）
        → 带新资源版本号部署 → 部署后线上体检（验收）</code></pre></div>
<p>两次 <code>check:live</code> 打的都是主域，但含义完全不同：</p>
<div class="table-wrap"><table><thead><tr><th>次序</th><th>打的是</th><th>作用</th></tr></thead><tbody><tr><td>部署前</td><td>当前线上旧版本</td><td>基线：分清红项是这次引入的，还是线上本来就有的</td></tr><tr><td>部署后</td><td>刚上线的版本</td><td>验收：这次改动到底有没有出问题</td></tr></tbody></table></div>
<p>基线红就该停下先修线上，不能带着已知问题发版。紧急情况下有显式逃生口 <code>npm run deploy -- --skip-live-precheck</code>，但跳过之后就没有对照——部署后的红再也无法归类是「新引入」还是「历史遗留」。这个顺序由 <code>scripts/test-deploy-gates.mjs</code> 锁住，它查的是调用出现的<strong>次序</strong>，不只是有没有这一句。</p>
<p>所以「部署后红」这句话本身信息量很低。它是红在基线上也红的地方，还是基线上绿、刚变红的？是缓存时序那一族，还是响应头、CSP、缓存规则这类真判据？</p>
<h2 id="二-第一类-etag-304-缓存窗口"><a class="h-anchor" href="#二-第一类-etag-304-缓存窗口">#</a>二、第一类：ETag / 304 缓存窗口</h2>
<p><code>check:live</code> 里有一组请求会先发 HEAD 拿 ETag，再用 <code>If-None-Match</code> 发 GET 验 304。页面头是 <code>max-age=0, s-maxage=300</code>，边缘节点在窗口内可能各自持有不同代的副本：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">HEAD /archive  → ETag: &quot;old&quot;
GET  /archive  → ETag: &quot;new&quot;</code></pre></div>
<p>两条请求打到不同边缘副本，ETag 就不一致。这和<a href="/p/three-layer-cache">三层缓存</a>里讲的分层有关：浏览器那层 <code>max-age=0</code> 每次回源校验，但 CF 边缘那层还认 <code>s-maxage=300</code>。</p>
<p>这不是代码回归——旧版本部署后同样会撞，只是碰巧没在那五分钟内跑体检。v1.2.8 那次部署完立刻跑是 134/4，四条全是 <code>/archive</code> 的 ETag/304；等窗口过后再跑 138/0。</p>
<p>判断方法很直接：轮询等 HEAD 和 GET 的 ETag 对齐，再重跑。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">for</span> i in <span class="tok-f">$</span>(seq <span class="tok-n">1</span> <span class="tok-n">16</span>); <span class="tok-k">do</span>
  h=<span class="tok-f">$</span>(<span class="tok-k">curl</span> -sI https:<span class="tok-c">//exia.de5.net/archive | grep -i &#39;^etag&#39; | tr -d &#39;\r&#39; | cut -d&#39; &#39; -f2)</span>
  g=<span class="tok-f">$</span>(<span class="tok-k">curl</span> -sD - -o /dev/null https:<span class="tok-c">//exia.de5.net/archive | grep -i &#39;^etag&#39; | tr -d &#39;\r&#39; | cut -d&#39; &#39; -f2)</span>
  [ <span class="tok-s">&quot;$h&quot;</span> = <span class="tok-s">&quot;$g&quot;</span> ] &amp;&amp; { <span class="tok-k">echo</span> MATCH; break; }
  sleep <span class="tok-n">20</span>
<span class="tok-k">done</span>
<span class="tok-k">npm</span> run check:live</code></pre></div>
<h2 id="三-第二类-fetch-failed"><a class="h-anchor" href="#三-第二类-fetch-failed">#</a>三、第二类：<code>fetch failed</code></h2>
<p>这次的失败项更短：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">TypeError: fetch failed</code></pre></div>
<p>不是断言比对失败，是请求根本没发出去。本机代理当时正在抽风——对 <code>github.com:443</code> 的 CONNECT 一直返回 502。体检脚本请求主域时同一条链路也抖了一下，一次 <code>fetch</code> 没起来。</p>
<p>这类红的特征是：</p>
<ul><li>失败信息是异常而不是「期望 X 实际 Y」；</li><li>只在某些项出现，其他打同一个域名的项全绿；</li><li>重跑就好，不需要改任何代码。</li></ul>
<p>处理方式和 ETag 那类一样——重跑。区别是它连等待窗口都不用，纯粹是一次性的网络事件。</p>
<h2 id="四-两种错误记法"><a class="h-anchor" href="#四-两种错误记法">#</a>四、两种错误记法</h2>
<p>DEPLOY.md 里专门写了一段，因为这两种记法都会污染后续判断：</p>
<p><strong>不能记成「曾经失败过」</strong>。把那次红写进基线，下一次部署看到同样的红就会以为是老问题，放过真回归。</p>
<p><strong>也不能记成「不用管」</strong>。如果失败项里混进一条响应头或 CSP 的断言，那是真回归，用「反正是假红」盖过去就漏掉了。</p>
<p>正确的记法是三层：</p>
<ol><li><strong>当时</strong>：看失败项落在哪一族；缓存/网络族才可能是假红；</li><li><strong>随后</strong>：等窗口（ETag 类）或直接重跑（fetch 类）；</li><li><strong>最后</strong>：确认重跑全绿，且失败项此前全在那一族里——三者都成立才算假红。</li></ol>
<p>这和<a href="/p/browser-check-port-auto">端口假红</a>的思路一致：<strong>全组同时红、且包含没改过的功能，先怀疑工具或环境</strong>。区别是这次只有一小组红，其余 140 多项正常，所以不能靠「全红」这个特征来判断，得逐条看失败项的性质。</p>
<h2 id="五-判断表"><a class="h-anchor" href="#五-判断表">#</a>五、判断表</h2>
<div class="table-wrap"><table><thead><tr><th>现象</th><th>归类</th><th>动作</th></tr></thead><tbody><tr><td>HEAD/GET ETag 不一致，304 相关</td><td>缓存时序</td><td>等 <code>s-maxage</code> 窗口过后重跑</td></tr><tr><td><code>TypeError: fetch failed</code>，其他同域名项绿</td><td>网络抖动</td><td>直接重跑</td></tr><tr><td>基线也红的项</td><td>历史遗留</td><td>不属本次回归，但要先修线上再发版</td></tr><tr><td>响应头 / CSP / 缓存规则 / srcset 实物断言红</td><td>真回归</td><td>修代码重发</td></tr><tr><td>11 组全红且含未改动功能</td><td>测试连错服务</td><td>查端口与目标指纹</td></tr></tbody></table></div>
<p>最后一行不是这次的情形，放进来是因为它最容易被误判成「部署把站搞崩了」——实际上测试根本没连到本站。</p>
<h2 id="六-复现条件与验证"><a class="h-anchor" href="#六-复现条件与验证">#</a>六、复现条件与验证</h2>
<p>要复现第一类，在刚部署完的五分钟内跑 <code>curl -sI</code> 和 <code>curl -sD -</code> 各取一次 <code>/archive</code> 的 ETag，比较是否一致；不一致时 <code>npm run check:live</code> 必红。等窗口过后再跑，143/0。</p>
<p>第二类不好刻意复现，它是代理异常时的副产品。可验证的是<strong>重跑稳定性</strong>：两次连续 <code>npm run check:live</code>，若第一次红第二次绿且期间没有改任何代码，就说明红来自环境。</p>
<p>闸门顺序本身有断言守着：<code>scripts/test-deploy-gates.mjs</code> 查 <code>check:live</code> 在 <code>wrangler deploy</code> 前后各出现一次，改 <code>deploy.mjs</code> 时顺序错了会红。这条不检查「假红怎么归类」——归类靠人看失败项，工具只保证你有基线可比。</p>', cover_body = '',
                 summary = 'npm run deploy 最后一步线上体检红，最危险的动作是立刻回滚重发。两类红与本次改动无关：HEAD/GET 的 ETag/304 不一致（页面 s-maxage=300，部署后五分钟内边缘可能吐旧副本），以及 TypeError: fetch failed（网络抖动，一次请求没发出去）。判据不是红了几条，而是失败项是否全落在缓存时序/网络这一族，等窗口过后再跑是否自己变绿。双检设计先取旧版本基线再验收，基线红该停下；部署后的红要逐条看性质，不能记成「曾经失败过」污染基线，也不能记成「不用管」漏掉真回归。附判断表：哪类等窗口、哪类直接重跑、哪类必须修代码。', category = 'log',
                 published_at = '2027-04-28 01:00:00', updated_at = datetime('now')
  WHERE slug = 'post-deploy-check-false-red';

INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'post-deploy-check-false-red' AND t.name = 'cloudflare';
INSERT INTO tags (name) VALUES ('deploy') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'post-deploy-check-false-red' AND t.name = 'deploy';
INSERT INTO tags (name) VALUES ('cache') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'post-deploy-check-false-red' AND t.name = 'cache';
INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'post-deploy-check-false-red' AND t.name = 'testing';
