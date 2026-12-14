-- 由 scripts/seed-82.mjs 生成，勿手改
-- 第 82 篇：周六 09:00 北京时间（01:00 UTC），重放幂等
-- INSERT 带 html_content / cover_body：与 src/api.js 新建路径同口径

INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('hero-mask-one-neutral-color', '整套配色都收敛了，为什么还有一块灰的：遮罩层这个隐形调色参与者', '## 结论

六张封面收敛到蓝紫一套、作者卡/分类卡/订阅卡全换主色之后，首页还是有一块灰的——右侧"最新"大卡的遮罩。它用的是 `rgba(0,0,0,.66)`，一层中性黑盖在蓝紫封面上，把整张图洗成灰黑。这是全站最后一处中性色块。

改法一行：遮罩换成主色深阶 `rgba(18,24,78,.74)`。深蓝紫压暗同样托得住白字，还让封面保留主色相。然后加两层断言——静态层验源码里遮罩每个 rgb 都在蓝紫色阶，真值层验浏览器算出来的 computed 渐变也是蓝紫。两层都做了改坏复验：改回黑，两层同时红；还原，立刻绿。

真正值得记的不是这一行颜色，而是**为什么收敛做了一轮又一轮还漏它**：前面几轮盯的都是"色板常量"和"卡片背景"这类显式的颜色来源，遮罩这种"叠在图上、只起压暗作用"的层不在视线里。它是通过截图比对才被发现的——不是通过读代码。

## 一、先看清单：到底还有几处散色

动手前先真机截图，把首页从上到下看一遍，而不是直接改。截图里六张封面是淡紫、淡蓝——一开始我以为是散色，查了色板才发现冤枉：

```
PALETTES = [
    (''#93a8f5'', ''#b6c4f7'', ''{}'',  ''#425aef''),
    (''#a3a9ee'', ''#8b9cff'', ''</>'', ''#3b5bdb''),
    ...
]
```

六张的光斑色全在蓝紫色阶，`test-cover-palette.mjs` 的像素层断言（每张 `B-R>=12 && B-G>=12`，六张离散度 <5）也全绿。淡紫和淡蓝是**同一色阶的明暗差**，不是色相差。这和[首页四组色块收敛](/p/home-palette-one-scale)那次是同一个判断口径：先问是明度差还是色相差，别见颜色不一样就喊乱。

排除封面之后，全站 `rgba(0,0,0,x)` 的清单只剩三类：

| 位置 | 值 | 性质 |
|---|---|---|
| `--shadow` | `rgba(0,0,0,.4)` | 阴影，不是色块 |
| `.hf-title` 的 text-shadow | `rgba(0,0,0,.35)` | 文字投影，让白字在图上清楚 |
| `.hf-mask` | `linear-gradient(... rgba(0,0,0,.66))` | **整块面积的颜色** ← 问题在这 |

前两个是效果，第三个才是颜色。判据就在这：**看的是它铺不铺满一块面积，不是它带不带黑色分量**。阴影和投影叠上去你看不到"一块颜色"，遮罩铺满整张 292px 高的卡片，你看到的就是一块灰。

## 二、为什么是黑遮罩：它的原始任务

`.hf-mask` 压在"最新"卡封面上，任务只有一个——让叠在图上的白色标题读得清。封面上半部留白（渐变第一站 alpha 0），下半部压暗（第二站 alpha .66），白字落在暗区。

这个任务本身没错，选黑色是最省事的压暗方式。问题在于封面换了色系之后，它就成了一个**隐形的调色参与者**：

```css
/* 改前 */
.hf-mask { background: linear-gradient(180deg, rgba(0,0,0,0) 32%, rgba(0,0,0,.66)); }

/* 改后 */
.hf-mask { background: linear-gradient(180deg, rgba(18,24,78,0) 32%, rgba(18,24,78,.74)); }
```

黑色是"减去所有颜色"，所以不管封面是什么色相，盖上去都趋向灰黑。换成深蓝紫则是"保留蓝紫、只降明度"——封面还是蓝紫，白字照样压得住。alpha 从 .66 提到 .74，是因为深蓝紫本身比纯黑亮，稍微加深一点补回对比度。

这里有个细节值得写下来：**深阶没有用 `var(--accent)`**。浅色模式下 `--accent` 是 `#425aef`，偏亮，叠在浅封面上压不住白字；深色模式下又是 `#8b9cff`，更亮。遮罩要的是"固定够暗的主色深阶"，不是"跟着主题走的主色"——它和主题联动的收益没有，反而会在浅色模式下失效。所以写死 `rgba(18,24,78,...)`。

## 三、两层断言：源码写了，和浏览器真算出来

只改颜色不写断言，等于没改——下次谁把它调回黑色，肉眼又要过一遍截图。加两层，是因为它们各自会漏掉对方能抓的东西。

**第一层（静态，进 `npm test`）**：从 `public/style.css` 取 `.hf-mask` 的花括号内容，抓里面每个 `rgb(...)`/`rgba(...)`，验 `B-R>=12 && B-G>=12`：

```js
const mask = rule(''.hf-mask'');
const rgbs = [...mask.matchAll(/rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/g)]
  .map((m) => [Number(m[1]), Number(m[2]), Number(m[3])]);
assert.ok(rgbs.length >= 2, ''遮罩渐变没有两个色标'');
for (const [r, g, b] of rgbs) {
  assert.ok(b - r >= 12 && b - g >= 12, ''遮罩色不在蓝紫色阶'');
}
```

为什么只查"没有 `rgba(0,0,0)`"不够：那会放过 `rgba(30,30,30)` 这类深灰。为什么只查"有 `linear-gradient`"不够：任何颜色都能过。必须验色相关系。

**第二层（真值，进 `check:browser`）**：在 `check-css-baseline.mjs` 里量 `.hf-mask` 的 computed `backgroundImage`，同样拆 rgb 验色阶。这一层抓的是"源码写了但被更高优先级规则盖掉"——源码层永远绿，浏览器里其实是黑的。

这里踩了个位置坑：一开始我把真值断言写进 `check-desktop.mjs`，它连的是**线上** ORIGIN。本地改了 CSS 还没部署，跑它就假红，而且它不在 `check:browser` 里，CI 根本不跑。正确位置是 `check-css-baseline.mjs`——本地 dev server 起服务后量，CI 里由 `ci-browser.mjs` 调用。判据放在能跑到正确产物的地方，否则它测的是另一个东西，等于[空断言](/p/gate-only-covered-the-honest-half)。

## 四、改坏复验：断言要能红才算断言

写完断言不验证它会红，是这几次反复强调的纪律。这次两层都做了：

1. 把 `src/style.css` 的遮罩改回 `rgba(0,0,0,.66)`，重建产物；
2. 静态断言报 `rgb(0,0,0) 不在蓝紫色阶 (B-R=0 B-G=0)`；
3. 真浏览器断言报 `computed 渐变 rgba(0,0,0,...)`，CSS 基线那一组红；
4. 还原、重建，两层同时绿。

改坏复验踩了个坑值得单独记：`build:sri` 会从 `src/style.css` **重新生成** `public/style.css`。我第一次只改了 `public/style.css` 去模拟改坏，结果 `build:sri` 一跑就把改动覆盖了，断言照旧全绿——假绿。改坏实验必须改**源文件**，不是产物。这和[CI 夹具同形靶子](/p/ci-fixture-same-shape-target)那次"判据输入必须是你以为的那个东西"是同一类陷阱：你以为在测改坏后的产物，实际测的是被重建覆盖掉的旧产物。

## 五、上线与验真

部署走完整 `npm run deploy` 闸门，这次部署前后 `check:live` 都是 146 通过 0 失败，没撞缓存窗口假红。上线后没有只信测试，又做了三件产物级核对：

```bash
# 线上 CSS 的遮罩字节
curl -s "https://exia.de5.net/style.css?v=282bfb0d2e" | grep -oE ''\.hf-mask[^}]*\}''
# → rgba(18, 24, 78, 0) 32%, rgba(18, 24, 78, 0.74)

# 黑遮罩残留计数
curl -s "https://exia.de5.net/style.css?v=282bfb0d2e" | grep -c "rgba(0, 0, 0, 0.66)"
# → 0

# 线上产物与本地逐字节比对
cmp -s <(curl -s "...") public/style.css && echo IDENTICAL
```

真浏览器再量一次线上 computed 样式：`linear-gradient(rgba(18,24,78,0) 32%, rgba(18,24,78,.74))`，`data-theme=anzhiyu`。截图确认最新卡回到蓝紫色系，白字清楚。

测试说"改对了"和产物说"改对了"是两件事。[部署后体检假红](/p/post-deploy-check-false-red)那篇讲的是怎么识别环境噪声，这篇讲的是另一头——噪声之外，还要确认你改的那一行真的到了线上、真的被浏览器算成了你要的颜色。

## 复现条件 + 断言代码

**复现**：随便找一张淡色蓝紫封面叠 `rgba(0,0,0,.66)`，取遮罩区中心像素，B-R 会从封面的 +20 左右掉到个位数——色相被黑色抹平。换成 `rgba(18,24,78,.74)` 后 B-R 仍在 +12 以上，色相保留。

**断言**：

- `scripts/test-visual-fixes.mjs`：`最新卡遮罩走主色深阶，不把蓝紫封面洗成灰黑` —— `.hf-mask` 每个 rgb 满足 `B-R>=12 && B-G>=12`，进 `npm test`；
- `scripts/check-css-baseline.mjs`：`[P-147] 最新卡遮罩算成蓝紫色阶，不洗成灰黑` —— computed `backgroundImage` 每个 rgb 同判据，进 `check:browser`。

**出处**：`src/style.css` 的 `.hf-mask`（黑→主色深阶）、产物与 `src/assets.gen.js`、`test-visual-fixes.mjs`、`check-css-baseline.mjs`。commit `b9df1da`，Version ID `8f44df34-1d39-4e0d-82ff-a1fb0320a7ad`，asset `mxni40tx`。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>六张封面收敛到蓝紫一套、作者卡/分类卡/订阅卡全换主色之后，首页还是有一块灰的——右侧&quot;最新&quot;大卡的遮罩。它用的是 <code>rgba(0,0,0,.66)</code>，一层中性黑盖在蓝紫封面上，把整张图洗成灰黑。这是全站最后一处中性色块。</p>
<p>改法一行：遮罩换成主色深阶 <code>rgba(18,24,78,.74)</code>。深蓝紫压暗同样托得住白字，还让封面保留主色相。然后加两层断言——静态层验源码里遮罩每个 rgb 都在蓝紫色阶，真值层验浏览器算出来的 computed 渐变也是蓝紫。两层都做了改坏复验：改回黑，两层同时红；还原，立刻绿。</p>
<p>真正值得记的不是这一行颜色，而是<strong>为什么收敛做了一轮又一轮还漏它</strong>：前面几轮盯的都是&quot;色板常量&quot;和&quot;卡片背景&quot;这类显式的颜色来源，遮罩这种&quot;叠在图上、只起压暗作用&quot;的层不在视线里。它是通过截图比对才被发现的——不是通过读代码。</p>
<h2 id="一-先看清单-到底还有几处散色"><a class="h-anchor" href="#一-先看清单-到底还有几处散色">#</a>一、先看清单：到底还有几处散色</h2>
<p>动手前先真机截图，把首页从上到下看一遍，而不是直接改。截图里六张封面是淡紫、淡蓝——一开始我以为是散色，查了色板才发现冤枉：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">PALETTES = [
    (&#39;#93a8f5&#39;, &#39;#b6c4f7&#39;, &#39;{}&#39;,  &#39;#425aef&#39;),
    (&#39;#a3a9ee&#39;, &#39;#8b9cff&#39;, &#39;&lt;/&gt;&#39;, &#39;#3b5bdb&#39;),
    ...
]</code></pre></div>
<p>六张的光斑色全在蓝紫色阶，<code>test-cover-palette.mjs</code> 的像素层断言（每张 <code>B-R&gt;=12 &amp;&amp; B-G&gt;=12</code>，六张离散度 &lt;5）也全绿。淡紫和淡蓝是<strong>同一色阶的明暗差</strong>，不是色相差。这和<a href="/p/home-palette-one-scale">首页四组色块收敛</a>那次是同一个判断口径：先问是明度差还是色相差，别见颜色不一样就喊乱。</p>
<p>排除封面之后，全站 <code>rgba(0,0,0,x)</code> 的清单只剩三类：</p>
<div class="table-wrap"><table><thead><tr><th>位置</th><th>值</th><th>性质</th></tr></thead><tbody><tr><td><code>--shadow</code></td><td><code>rgba(0,0,0,.4)</code></td><td>阴影，不是色块</td></tr><tr><td><code>.hf-title</code> 的 text-shadow</td><td><code>rgba(0,0,0,.35)</code></td><td>文字投影，让白字在图上清楚</td></tr><tr><td><code>.hf-mask</code></td><td><code>linear-gradient(... rgba(0,0,0,.66))</code></td><td><strong>整块面积的颜色</strong> ← 问题在这</td></tr></tbody></table></div>
<p>前两个是效果，第三个才是颜色。判据就在这：<strong>看的是它铺不铺满一块面积，不是它带不带黑色分量</strong>。阴影和投影叠上去你看不到&quot;一块颜色&quot;，遮罩铺满整张 292px 高的卡片，你看到的就是一块灰。</p>
<h2 id="二-为什么是黑遮罩-它的原始任务"><a class="h-anchor" href="#二-为什么是黑遮罩-它的原始任务">#</a>二、为什么是黑遮罩：它的原始任务</h2>
<p><code>.hf-mask</code> 压在&quot;最新&quot;卡封面上，任务只有一个——让叠在图上的白色标题读得清。封面上半部留白（渐变第一站 alpha 0），下半部压暗（第二站 alpha .66），白字落在暗区。</p>
<p>这个任务本身没错，选黑色是最省事的压暗方式。问题在于封面换了色系之后，它就成了一个<strong>隐形的调色参与者</strong>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css"><span class="tok-c">/* 改前 */</span>
.hf-mask { background: linear-<span class="tok-f">gradient</span>(<span class="tok-n">180deg</span>, <span class="tok-f">rgba</span>(<span class="tok-n">0</span>,<span class="tok-n">0</span>,<span class="tok-n">0</span>,<span class="tok-n">0</span>) <span class="tok-n">32</span>%, <span class="tok-f">rgba</span>(<span class="tok-n">0</span>,<span class="tok-n">0</span>,<span class="tok-n">0</span>,.<span class="tok-n">66</span>)); }

<span class="tok-c">/* 改后 */</span>
.hf-mask { background: linear-<span class="tok-f">gradient</span>(<span class="tok-n">180deg</span>, <span class="tok-f">rgba</span>(<span class="tok-n">18</span>,<span class="tok-n">24</span>,<span class="tok-n">78</span>,<span class="tok-n">0</span>) <span class="tok-n">32</span>%, <span class="tok-f">rgba</span>(<span class="tok-n">18</span>,<span class="tok-n">24</span>,<span class="tok-n">78</span>,.<span class="tok-n">74</span>)); }</code></pre></div>
<p>黑色是&quot;减去所有颜色&quot;，所以不管封面是什么色相，盖上去都趋向灰黑。换成深蓝紫则是&quot;保留蓝紫、只降明度&quot;——封面还是蓝紫，白字照样压得住。alpha 从 .66 提到 .74，是因为深蓝紫本身比纯黑亮，稍微加深一点补回对比度。</p>
<p>这里有个细节值得写下来：<strong>深阶没有用 <code>var(--accent)</code></strong>。浅色模式下 <code>--accent</code> 是 <code>#425aef</code>，偏亮，叠在浅封面上压不住白字；深色模式下又是 <code>#8b9cff</code>，更亮。遮罩要的是&quot;固定够暗的主色深阶&quot;，不是&quot;跟着主题走的主色&quot;——它和主题联动的收益没有，反而会在浅色模式下失效。所以写死 <code>rgba(18,24,78,...)</code>。</p>
<h2 id="三-两层断言-源码写了-和浏览器真算出来"><a class="h-anchor" href="#三-两层断言-源码写了-和浏览器真算出来">#</a>三、两层断言：源码写了，和浏览器真算出来</h2>
<p>只改颜色不写断言，等于没改——下次谁把它调回黑色，肉眼又要过一遍截图。加两层，是因为它们各自会漏掉对方能抓的东西。</p>
<p><strong>第一层（静态，进 <code>npm test</code>）</strong>：从 <code>public/style.css</code> 取 <code>.hf-mask</code> 的花括号内容，抓里面每个 <code>rgb(...)</code>/<code>rgba(...)</code>，验 <code>B-R&gt;=12 &amp;&amp; B-G&gt;=12</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> mask = <span class="tok-f">rule</span>(<span class="tok-s">&#39;.hf-mask&#39;</span>);
<span class="tok-k">const</span> rgbs = [...mask.<span class="tok-f">matchAll</span>(/rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/g)]
  .<span class="tok-f">map</span>((m) =&gt; [<span class="tok-f">Number</span>(m[<span class="tok-n">1</span>]), <span class="tok-f">Number</span>(m[<span class="tok-n">2</span>]), <span class="tok-f">Number</span>(m[<span class="tok-n">3</span>])]);
assert.<span class="tok-f">ok</span>(rgbs.length &gt;= <span class="tok-n">2</span>, <span class="tok-s">&#39;遮罩渐变没有两个色标&#39;</span>);
<span class="tok-k">for</span> (<span class="tok-k">const</span> [r, g, b] <span class="tok-k">of</span> rgbs) {
  assert.<span class="tok-f">ok</span>(b - r &gt;= <span class="tok-n">12</span> &amp;&amp; b - g &gt;= <span class="tok-n">12</span>, <span class="tok-s">&#39;遮罩色不在蓝紫色阶&#39;</span>);
}</code></pre></div>
<p>为什么只查&quot;没有 <code>rgba(0,0,0)</code>&quot;不够：那会放过 <code>rgba(30,30,30)</code> 这类深灰。为什么只查&quot;有 <code>linear-gradient</code>&quot;不够：任何颜色都能过。必须验色相关系。</p>
<p><strong>第二层（真值，进 <code>check:browser</code>）</strong>：在 <code>check-css-baseline.mjs</code> 里量 <code>.hf-mask</code> 的 computed <code>backgroundImage</code>，同样拆 rgb 验色阶。这一层抓的是&quot;源码写了但被更高优先级规则盖掉&quot;——源码层永远绿，浏览器里其实是黑的。</p>
<p>这里踩了个位置坑：一开始我把真值断言写进 <code>check-desktop.mjs</code>，它连的是<strong>线上</strong> ORIGIN。本地改了 CSS 还没部署，跑它就假红，而且它不在 <code>check:browser</code> 里，CI 根本不跑。正确位置是 <code>check-css-baseline.mjs</code>——本地 dev server 起服务后量，CI 里由 <code>ci-browser.mjs</code> 调用。判据放在能跑到正确产物的地方，否则它测的是另一个东西，等于<a href="/p/gate-only-covered-the-honest-half">空断言</a>。</p>
<h2 id="四-改坏复验-断言要能红才算断言"><a class="h-anchor" href="#四-改坏复验-断言要能红才算断言">#</a>四、改坏复验：断言要能红才算断言</h2>
<p>写完断言不验证它会红，是这几次反复强调的纪律。这次两层都做了：</p>
<ol><li>把 <code>src/style.css</code> 的遮罩改回 <code>rgba(0,0,0,.66)</code>，重建产物；</li><li>静态断言报 <code>rgb(0,0,0) 不在蓝紫色阶 (B-R=0 B-G=0)</code>；</li><li>真浏览器断言报 <code>computed 渐变 rgba(0,0,0,...)</code>，CSS 基线那一组红；</li><li>还原、重建，两层同时绿。</li></ol>
<p>改坏复验踩了个坑值得单独记：<code>build:sri</code> 会从 <code>src/style.css</code> <strong>重新生成</strong> <code>public/style.css</code>。我第一次只改了 <code>public/style.css</code> 去模拟改坏，结果 <code>build:sri</code> 一跑就把改动覆盖了，断言照旧全绿——假绿。改坏实验必须改<strong>源文件</strong>，不是产物。这和<a href="/p/ci-fixture-same-shape-target">CI 夹具同形靶子</a>那次&quot;判据输入必须是你以为的那个东西&quot;是同一类陷阱：你以为在测改坏后的产物，实际测的是被重建覆盖掉的旧产物。</p>
<h2 id="五-上线与验真"><a class="h-anchor" href="#五-上线与验真">#</a>五、上线与验真</h2>
<p>部署走完整 <code>npm run deploy</code> 闸门，这次部署前后 <code>check:live</code> 都是 146 通过 0 失败，没撞缓存窗口假红。上线后没有只信测试，又做了三件产物级核对：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 线上 CSS 的遮罩字节</span>
<span class="tok-k">curl</span> -s <span class="tok-s">&quot;https://exia.de5.net/style.css?v=282bfb0d2e&quot;</span> | <span class="tok-k">grep</span> -oE <span class="tok-s">&#39;\.hf-mask[^}]*\}&#39;</span>
<span class="tok-c"># → rgba(18, 24, 78, 0) 32%, rgba(18, 24, 78, 0.74)</span>

<span class="tok-c"># 黑遮罩残留计数</span>
<span class="tok-k">curl</span> -s <span class="tok-s">&quot;https://exia.de5.net/style.css?v=282bfb0d2e&quot;</span> | <span class="tok-k">grep</span> -c <span class="tok-s">&quot;rgba(0, 0, 0, 0.66)&quot;</span>
<span class="tok-c"># → 0</span>

<span class="tok-c"># 线上产物与本地逐字节比对</span>
cmp -s &lt;(<span class="tok-k">curl</span> -s <span class="tok-s">&quot;...&quot;</span>) public/style.css &amp;&amp; <span class="tok-k">echo</span> IDENTICAL</code></pre></div>
<p>真浏览器再量一次线上 computed 样式：<code>linear-gradient(rgba(18,24,78,0) 32%, rgba(18,24,78,.74))</code>，<code>data-theme=anzhiyu</code>。截图确认最新卡回到蓝紫色系，白字清楚。</p>
<p>测试说&quot;改对了&quot;和产物说&quot;改对了&quot;是两件事。<a href="/p/post-deploy-check-false-red">部署后体检假红</a>那篇讲的是怎么识别环境噪声，这篇讲的是另一头——噪声之外，还要确认你改的那一行真的到了线上、真的被浏览器算成了你要的颜色。</p>
<h2 id="复现条件-断言代码"><a class="h-anchor" href="#复现条件-断言代码">#</a>复现条件 + 断言代码</h2>
<p><strong>复现</strong>：随便找一张淡色蓝紫封面叠 <code>rgba(0,0,0,.66)</code>，取遮罩区中心像素，B-R 会从封面的 +20 左右掉到个位数——色相被黑色抹平。换成 <code>rgba(18,24,78,.74)</code> 后 B-R 仍在 +12 以上，色相保留。</p>
<p><strong>断言</strong>：</p>
<ul><li><code>scripts/test-visual-fixes.mjs</code>：<code>最新卡遮罩走主色深阶，不把蓝紫封面洗成灰黑</code> —— <code>.hf-mask</code> 每个 rgb 满足 <code>B-R&gt;=12 &amp;&amp; B-G&gt;=12</code>，进 <code>npm test</code>；</li><li><code>scripts/check-css-baseline.mjs</code>：<code>[P-147] 最新卡遮罩算成蓝紫色阶，不洗成灰黑</code> —— computed <code>backgroundImage</code> 每个 rgb 同判据，进 <code>check:browser</code>。</li></ul>
<p><strong>出处</strong>：<code>src/style.css</code> 的 <code>.hf-mask</code>（黑→主色深阶）、产物与 <code>src/assets.gen.js</code>、<code>test-visual-fixes.mjs</code>、<code>check-css-baseline.mjs</code>。commit <code>b9df1da</code>，Version ID <code>8f44df34-1d39-4e0d-82ff-a1fb0320a7ad</code>，asset <code>mxni40tx</code>。</p>', '', 'log', '六张封面收敛到蓝紫一套、作者卡/分类卡/订阅卡全换主色之后，首页仍有一块灰——右侧"最新"大卡的遮罩 .hf-mask 用 rgba(0,0,0,.66)，中性黑盖在蓝紫封面上把整张图洗成灰黑，是全站最后一处中性色块。改成主色深阶 rgba(18,24,78,.74)，白字对比度不降、封面保留色相，且深阶写死不用 var(--accent)——浅色模式 accent 偏亮压不住白字。加两层断言：静态层验源码遮罩每个 rgb 在蓝紫色阶，真值层验浏览器 computed 渐变同为蓝紫；两层都改坏复验通过。关键坑：build:sri 会从 src/style.css 重建产物，改坏实验只改 public/style.css 会被覆盖成假绿，必须改源文件。附全站 rgba(0,0,0,x) 清单——阴影/文字投影是效果不是颜色，判据看它铺不铺满面积。',
        '', 0, 0, 0, 1, '2027-05-02 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '整套配色都收敛了，为什么还有一块灰的：遮罩层这个隐形调色参与者', content = '## 结论

六张封面收敛到蓝紫一套、作者卡/分类卡/订阅卡全换主色之后，首页还是有一块灰的——右侧"最新"大卡的遮罩。它用的是 `rgba(0,0,0,.66)`，一层中性黑盖在蓝紫封面上，把整张图洗成灰黑。这是全站最后一处中性色块。

改法一行：遮罩换成主色深阶 `rgba(18,24,78,.74)`。深蓝紫压暗同样托得住白字，还让封面保留主色相。然后加两层断言——静态层验源码里遮罩每个 rgb 都在蓝紫色阶，真值层验浏览器算出来的 computed 渐变也是蓝紫。两层都做了改坏复验：改回黑，两层同时红；还原，立刻绿。

真正值得记的不是这一行颜色，而是**为什么收敛做了一轮又一轮还漏它**：前面几轮盯的都是"色板常量"和"卡片背景"这类显式的颜色来源，遮罩这种"叠在图上、只起压暗作用"的层不在视线里。它是通过截图比对才被发现的——不是通过读代码。

## 一、先看清单：到底还有几处散色

动手前先真机截图，把首页从上到下看一遍，而不是直接改。截图里六张封面是淡紫、淡蓝——一开始我以为是散色，查了色板才发现冤枉：

```
PALETTES = [
    (''#93a8f5'', ''#b6c4f7'', ''{}'',  ''#425aef''),
    (''#a3a9ee'', ''#8b9cff'', ''</>'', ''#3b5bdb''),
    ...
]
```

六张的光斑色全在蓝紫色阶，`test-cover-palette.mjs` 的像素层断言（每张 `B-R>=12 && B-G>=12`，六张离散度 <5）也全绿。淡紫和淡蓝是**同一色阶的明暗差**，不是色相差。这和[首页四组色块收敛](/p/home-palette-one-scale)那次是同一个判断口径：先问是明度差还是色相差，别见颜色不一样就喊乱。

排除封面之后，全站 `rgba(0,0,0,x)` 的清单只剩三类：

| 位置 | 值 | 性质 |
|---|---|---|
| `--shadow` | `rgba(0,0,0,.4)` | 阴影，不是色块 |
| `.hf-title` 的 text-shadow | `rgba(0,0,0,.35)` | 文字投影，让白字在图上清楚 |
| `.hf-mask` | `linear-gradient(... rgba(0,0,0,.66))` | **整块面积的颜色** ← 问题在这 |

前两个是效果，第三个才是颜色。判据就在这：**看的是它铺不铺满一块面积，不是它带不带黑色分量**。阴影和投影叠上去你看不到"一块颜色"，遮罩铺满整张 292px 高的卡片，你看到的就是一块灰。

## 二、为什么是黑遮罩：它的原始任务

`.hf-mask` 压在"最新"卡封面上，任务只有一个——让叠在图上的白色标题读得清。封面上半部留白（渐变第一站 alpha 0），下半部压暗（第二站 alpha .66），白字落在暗区。

这个任务本身没错，选黑色是最省事的压暗方式。问题在于封面换了色系之后，它就成了一个**隐形的调色参与者**：

```css
/* 改前 */
.hf-mask { background: linear-gradient(180deg, rgba(0,0,0,0) 32%, rgba(0,0,0,.66)); }

/* 改后 */
.hf-mask { background: linear-gradient(180deg, rgba(18,24,78,0) 32%, rgba(18,24,78,.74)); }
```

黑色是"减去所有颜色"，所以不管封面是什么色相，盖上去都趋向灰黑。换成深蓝紫则是"保留蓝紫、只降明度"——封面还是蓝紫，白字照样压得住。alpha 从 .66 提到 .74，是因为深蓝紫本身比纯黑亮，稍微加深一点补回对比度。

这里有个细节值得写下来：**深阶没有用 `var(--accent)`**。浅色模式下 `--accent` 是 `#425aef`，偏亮，叠在浅封面上压不住白字；深色模式下又是 `#8b9cff`，更亮。遮罩要的是"固定够暗的主色深阶"，不是"跟着主题走的主色"——它和主题联动的收益没有，反而会在浅色模式下失效。所以写死 `rgba(18,24,78,...)`。

## 三、两层断言：源码写了，和浏览器真算出来

只改颜色不写断言，等于没改——下次谁把它调回黑色，肉眼又要过一遍截图。加两层，是因为它们各自会漏掉对方能抓的东西。

**第一层（静态，进 `npm test`）**：从 `public/style.css` 取 `.hf-mask` 的花括号内容，抓里面每个 `rgb(...)`/`rgba(...)`，验 `B-R>=12 && B-G>=12`：

```js
const mask = rule(''.hf-mask'');
const rgbs = [...mask.matchAll(/rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/g)]
  .map((m) => [Number(m[1]), Number(m[2]), Number(m[3])]);
assert.ok(rgbs.length >= 2, ''遮罩渐变没有两个色标'');
for (const [r, g, b] of rgbs) {
  assert.ok(b - r >= 12 && b - g >= 12, ''遮罩色不在蓝紫色阶'');
}
```

为什么只查"没有 `rgba(0,0,0)`"不够：那会放过 `rgba(30,30,30)` 这类深灰。为什么只查"有 `linear-gradient`"不够：任何颜色都能过。必须验色相关系。

**第二层（真值，进 `check:browser`）**：在 `check-css-baseline.mjs` 里量 `.hf-mask` 的 computed `backgroundImage`，同样拆 rgb 验色阶。这一层抓的是"源码写了但被更高优先级规则盖掉"——源码层永远绿，浏览器里其实是黑的。

这里踩了个位置坑：一开始我把真值断言写进 `check-desktop.mjs`，它连的是**线上** ORIGIN。本地改了 CSS 还没部署，跑它就假红，而且它不在 `check:browser` 里，CI 根本不跑。正确位置是 `check-css-baseline.mjs`——本地 dev server 起服务后量，CI 里由 `ci-browser.mjs` 调用。判据放在能跑到正确产物的地方，否则它测的是另一个东西，等于[空断言](/p/gate-only-covered-the-honest-half)。

## 四、改坏复验：断言要能红才算断言

写完断言不验证它会红，是这几次反复强调的纪律。这次两层都做了：

1. 把 `src/style.css` 的遮罩改回 `rgba(0,0,0,.66)`，重建产物；
2. 静态断言报 `rgb(0,0,0) 不在蓝紫色阶 (B-R=0 B-G=0)`；
3. 真浏览器断言报 `computed 渐变 rgba(0,0,0,...)`，CSS 基线那一组红；
4. 还原、重建，两层同时绿。

改坏复验踩了个坑值得单独记：`build:sri` 会从 `src/style.css` **重新生成** `public/style.css`。我第一次只改了 `public/style.css` 去模拟改坏，结果 `build:sri` 一跑就把改动覆盖了，断言照旧全绿——假绿。改坏实验必须改**源文件**，不是产物。这和[CI 夹具同形靶子](/p/ci-fixture-same-shape-target)那次"判据输入必须是你以为的那个东西"是同一类陷阱：你以为在测改坏后的产物，实际测的是被重建覆盖掉的旧产物。

## 五、上线与验真

部署走完整 `npm run deploy` 闸门，这次部署前后 `check:live` 都是 146 通过 0 失败，没撞缓存窗口假红。上线后没有只信测试，又做了三件产物级核对：

```bash
# 线上 CSS 的遮罩字节
curl -s "https://exia.de5.net/style.css?v=282bfb0d2e" | grep -oE ''\.hf-mask[^}]*\}''
# → rgba(18, 24, 78, 0) 32%, rgba(18, 24, 78, 0.74)

# 黑遮罩残留计数
curl -s "https://exia.de5.net/style.css?v=282bfb0d2e" | grep -c "rgba(0, 0, 0, 0.66)"
# → 0

# 线上产物与本地逐字节比对
cmp -s <(curl -s "...") public/style.css && echo IDENTICAL
```

真浏览器再量一次线上 computed 样式：`linear-gradient(rgba(18,24,78,0) 32%, rgba(18,24,78,.74))`，`data-theme=anzhiyu`。截图确认最新卡回到蓝紫色系，白字清楚。

测试说"改对了"和产物说"改对了"是两件事。[部署后体检假红](/p/post-deploy-check-false-red)那篇讲的是怎么识别环境噪声，这篇讲的是另一头——噪声之外，还要确认你改的那一行真的到了线上、真的被浏览器算成了你要的颜色。

## 复现条件 + 断言代码

**复现**：随便找一张淡色蓝紫封面叠 `rgba(0,0,0,.66)`，取遮罩区中心像素，B-R 会从封面的 +20 左右掉到个位数——色相被黑色抹平。换成 `rgba(18,24,78,.74)` 后 B-R 仍在 +12 以上，色相保留。

**断言**：

- `scripts/test-visual-fixes.mjs`：`最新卡遮罩走主色深阶，不把蓝紫封面洗成灰黑` —— `.hf-mask` 每个 rgb 满足 `B-R>=12 && B-G>=12`，进 `npm test`；
- `scripts/check-css-baseline.mjs`：`[P-147] 最新卡遮罩算成蓝紫色阶，不洗成灰黑` —— computed `backgroundImage` 每个 rgb 同判据，进 `check:browser`。

**出处**：`src/style.css` 的 `.hf-mask`（黑→主色深阶）、产物与 `src/assets.gen.js`、`test-visual-fixes.mjs`、`check-css-baseline.mjs`。commit `b9df1da`，Version ID `8f44df34-1d39-4e0d-82ff-a1fb0320a7ad`，asset `mxni40tx`。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>六张封面收敛到蓝紫一套、作者卡/分类卡/订阅卡全换主色之后，首页还是有一块灰的——右侧&quot;最新&quot;大卡的遮罩。它用的是 <code>rgba(0,0,0,.66)</code>，一层中性黑盖在蓝紫封面上，把整张图洗成灰黑。这是全站最后一处中性色块。</p>
<p>改法一行：遮罩换成主色深阶 <code>rgba(18,24,78,.74)</code>。深蓝紫压暗同样托得住白字，还让封面保留主色相。然后加两层断言——静态层验源码里遮罩每个 rgb 都在蓝紫色阶，真值层验浏览器算出来的 computed 渐变也是蓝紫。两层都做了改坏复验：改回黑，两层同时红；还原，立刻绿。</p>
<p>真正值得记的不是这一行颜色，而是<strong>为什么收敛做了一轮又一轮还漏它</strong>：前面几轮盯的都是&quot;色板常量&quot;和&quot;卡片背景&quot;这类显式的颜色来源，遮罩这种&quot;叠在图上、只起压暗作用&quot;的层不在视线里。它是通过截图比对才被发现的——不是通过读代码。</p>
<h2 id="一-先看清单-到底还有几处散色"><a class="h-anchor" href="#一-先看清单-到底还有几处散色">#</a>一、先看清单：到底还有几处散色</h2>
<p>动手前先真机截图，把首页从上到下看一遍，而不是直接改。截图里六张封面是淡紫、淡蓝——一开始我以为是散色，查了色板才发现冤枉：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">PALETTES = [
    (&#39;#93a8f5&#39;, &#39;#b6c4f7&#39;, &#39;{}&#39;,  &#39;#425aef&#39;),
    (&#39;#a3a9ee&#39;, &#39;#8b9cff&#39;, &#39;&lt;/&gt;&#39;, &#39;#3b5bdb&#39;),
    ...
]</code></pre></div>
<p>六张的光斑色全在蓝紫色阶，<code>test-cover-palette.mjs</code> 的像素层断言（每张 <code>B-R&gt;=12 &amp;&amp; B-G&gt;=12</code>，六张离散度 &lt;5）也全绿。淡紫和淡蓝是<strong>同一色阶的明暗差</strong>，不是色相差。这和<a href="/p/home-palette-one-scale">首页四组色块收敛</a>那次是同一个判断口径：先问是明度差还是色相差，别见颜色不一样就喊乱。</p>
<p>排除封面之后，全站 <code>rgba(0,0,0,x)</code> 的清单只剩三类：</p>
<div class="table-wrap"><table><thead><tr><th>位置</th><th>值</th><th>性质</th></tr></thead><tbody><tr><td><code>--shadow</code></td><td><code>rgba(0,0,0,.4)</code></td><td>阴影，不是色块</td></tr><tr><td><code>.hf-title</code> 的 text-shadow</td><td><code>rgba(0,0,0,.35)</code></td><td>文字投影，让白字在图上清楚</td></tr><tr><td><code>.hf-mask</code></td><td><code>linear-gradient(... rgba(0,0,0,.66))</code></td><td><strong>整块面积的颜色</strong> ← 问题在这</td></tr></tbody></table></div>
<p>前两个是效果，第三个才是颜色。判据就在这：<strong>看的是它铺不铺满一块面积，不是它带不带黑色分量</strong>。阴影和投影叠上去你看不到&quot;一块颜色&quot;，遮罩铺满整张 292px 高的卡片，你看到的就是一块灰。</p>
<h2 id="二-为什么是黑遮罩-它的原始任务"><a class="h-anchor" href="#二-为什么是黑遮罩-它的原始任务">#</a>二、为什么是黑遮罩：它的原始任务</h2>
<p><code>.hf-mask</code> 压在&quot;最新&quot;卡封面上，任务只有一个——让叠在图上的白色标题读得清。封面上半部留白（渐变第一站 alpha 0），下半部压暗（第二站 alpha .66），白字落在暗区。</p>
<p>这个任务本身没错，选黑色是最省事的压暗方式。问题在于封面换了色系之后，它就成了一个<strong>隐形的调色参与者</strong>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css"><span class="tok-c">/* 改前 */</span>
.hf-mask { background: linear-<span class="tok-f">gradient</span>(<span class="tok-n">180deg</span>, <span class="tok-f">rgba</span>(<span class="tok-n">0</span>,<span class="tok-n">0</span>,<span class="tok-n">0</span>,<span class="tok-n">0</span>) <span class="tok-n">32</span>%, <span class="tok-f">rgba</span>(<span class="tok-n">0</span>,<span class="tok-n">0</span>,<span class="tok-n">0</span>,.<span class="tok-n">66</span>)); }

<span class="tok-c">/* 改后 */</span>
.hf-mask { background: linear-<span class="tok-f">gradient</span>(<span class="tok-n">180deg</span>, <span class="tok-f">rgba</span>(<span class="tok-n">18</span>,<span class="tok-n">24</span>,<span class="tok-n">78</span>,<span class="tok-n">0</span>) <span class="tok-n">32</span>%, <span class="tok-f">rgba</span>(<span class="tok-n">18</span>,<span class="tok-n">24</span>,<span class="tok-n">78</span>,.<span class="tok-n">74</span>)); }</code></pre></div>
<p>黑色是&quot;减去所有颜色&quot;，所以不管封面是什么色相，盖上去都趋向灰黑。换成深蓝紫则是&quot;保留蓝紫、只降明度&quot;——封面还是蓝紫，白字照样压得住。alpha 从 .66 提到 .74，是因为深蓝紫本身比纯黑亮，稍微加深一点补回对比度。</p>
<p>这里有个细节值得写下来：<strong>深阶没有用 <code>var(--accent)</code></strong>。浅色模式下 <code>--accent</code> 是 <code>#425aef</code>，偏亮，叠在浅封面上压不住白字；深色模式下又是 <code>#8b9cff</code>，更亮。遮罩要的是&quot;固定够暗的主色深阶&quot;，不是&quot;跟着主题走的主色&quot;——它和主题联动的收益没有，反而会在浅色模式下失效。所以写死 <code>rgba(18,24,78,...)</code>。</p>
<h2 id="三-两层断言-源码写了-和浏览器真算出来"><a class="h-anchor" href="#三-两层断言-源码写了-和浏览器真算出来">#</a>三、两层断言：源码写了，和浏览器真算出来</h2>
<p>只改颜色不写断言，等于没改——下次谁把它调回黑色，肉眼又要过一遍截图。加两层，是因为它们各自会漏掉对方能抓的东西。</p>
<p><strong>第一层（静态，进 <code>npm test</code>）</strong>：从 <code>public/style.css</code> 取 <code>.hf-mask</code> 的花括号内容，抓里面每个 <code>rgb(...)</code>/<code>rgba(...)</code>，验 <code>B-R&gt;=12 &amp;&amp; B-G&gt;=12</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> mask = <span class="tok-f">rule</span>(<span class="tok-s">&#39;.hf-mask&#39;</span>);
<span class="tok-k">const</span> rgbs = [...mask.<span class="tok-f">matchAll</span>(/rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/g)]
  .<span class="tok-f">map</span>((m) =&gt; [<span class="tok-f">Number</span>(m[<span class="tok-n">1</span>]), <span class="tok-f">Number</span>(m[<span class="tok-n">2</span>]), <span class="tok-f">Number</span>(m[<span class="tok-n">3</span>])]);
assert.<span class="tok-f">ok</span>(rgbs.length &gt;= <span class="tok-n">2</span>, <span class="tok-s">&#39;遮罩渐变没有两个色标&#39;</span>);
<span class="tok-k">for</span> (<span class="tok-k">const</span> [r, g, b] <span class="tok-k">of</span> rgbs) {
  assert.<span class="tok-f">ok</span>(b - r &gt;= <span class="tok-n">12</span> &amp;&amp; b - g &gt;= <span class="tok-n">12</span>, <span class="tok-s">&#39;遮罩色不在蓝紫色阶&#39;</span>);
}</code></pre></div>
<p>为什么只查&quot;没有 <code>rgba(0,0,0)</code>&quot;不够：那会放过 <code>rgba(30,30,30)</code> 这类深灰。为什么只查&quot;有 <code>linear-gradient</code>&quot;不够：任何颜色都能过。必须验色相关系。</p>
<p><strong>第二层（真值，进 <code>check:browser</code>）</strong>：在 <code>check-css-baseline.mjs</code> 里量 <code>.hf-mask</code> 的 computed <code>backgroundImage</code>，同样拆 rgb 验色阶。这一层抓的是&quot;源码写了但被更高优先级规则盖掉&quot;——源码层永远绿，浏览器里其实是黑的。</p>
<p>这里踩了个位置坑：一开始我把真值断言写进 <code>check-desktop.mjs</code>，它连的是<strong>线上</strong> ORIGIN。本地改了 CSS 还没部署，跑它就假红，而且它不在 <code>check:browser</code> 里，CI 根本不跑。正确位置是 <code>check-css-baseline.mjs</code>——本地 dev server 起服务后量，CI 里由 <code>ci-browser.mjs</code> 调用。判据放在能跑到正确产物的地方，否则它测的是另一个东西，等于<a href="/p/gate-only-covered-the-honest-half">空断言</a>。</p>
<h2 id="四-改坏复验-断言要能红才算断言"><a class="h-anchor" href="#四-改坏复验-断言要能红才算断言">#</a>四、改坏复验：断言要能红才算断言</h2>
<p>写完断言不验证它会红，是这几次反复强调的纪律。这次两层都做了：</p>
<ol><li>把 <code>src/style.css</code> 的遮罩改回 <code>rgba(0,0,0,.66)</code>，重建产物；</li><li>静态断言报 <code>rgb(0,0,0) 不在蓝紫色阶 (B-R=0 B-G=0)</code>；</li><li>真浏览器断言报 <code>computed 渐变 rgba(0,0,0,...)</code>，CSS 基线那一组红；</li><li>还原、重建，两层同时绿。</li></ol>
<p>改坏复验踩了个坑值得单独记：<code>build:sri</code> 会从 <code>src/style.css</code> <strong>重新生成</strong> <code>public/style.css</code>。我第一次只改了 <code>public/style.css</code> 去模拟改坏，结果 <code>build:sri</code> 一跑就把改动覆盖了，断言照旧全绿——假绿。改坏实验必须改<strong>源文件</strong>，不是产物。这和<a href="/p/ci-fixture-same-shape-target">CI 夹具同形靶子</a>那次&quot;判据输入必须是你以为的那个东西&quot;是同一类陷阱：你以为在测改坏后的产物，实际测的是被重建覆盖掉的旧产物。</p>
<h2 id="五-上线与验真"><a class="h-anchor" href="#五-上线与验真">#</a>五、上线与验真</h2>
<p>部署走完整 <code>npm run deploy</code> 闸门，这次部署前后 <code>check:live</code> 都是 146 通过 0 失败，没撞缓存窗口假红。上线后没有只信测试，又做了三件产物级核对：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 线上 CSS 的遮罩字节</span>
<span class="tok-k">curl</span> -s <span class="tok-s">&quot;https://exia.de5.net/style.css?v=282bfb0d2e&quot;</span> | <span class="tok-k">grep</span> -oE <span class="tok-s">&#39;\.hf-mask[^}]*\}&#39;</span>
<span class="tok-c"># → rgba(18, 24, 78, 0) 32%, rgba(18, 24, 78, 0.74)</span>

<span class="tok-c"># 黑遮罩残留计数</span>
<span class="tok-k">curl</span> -s <span class="tok-s">&quot;https://exia.de5.net/style.css?v=282bfb0d2e&quot;</span> | <span class="tok-k">grep</span> -c <span class="tok-s">&quot;rgba(0, 0, 0, 0.66)&quot;</span>
<span class="tok-c"># → 0</span>

<span class="tok-c"># 线上产物与本地逐字节比对</span>
cmp -s &lt;(<span class="tok-k">curl</span> -s <span class="tok-s">&quot;...&quot;</span>) public/style.css &amp;&amp; <span class="tok-k">echo</span> IDENTICAL</code></pre></div>
<p>真浏览器再量一次线上 computed 样式：<code>linear-gradient(rgba(18,24,78,0) 32%, rgba(18,24,78,.74))</code>，<code>data-theme=anzhiyu</code>。截图确认最新卡回到蓝紫色系，白字清楚。</p>
<p>测试说&quot;改对了&quot;和产物说&quot;改对了&quot;是两件事。<a href="/p/post-deploy-check-false-red">部署后体检假红</a>那篇讲的是怎么识别环境噪声，这篇讲的是另一头——噪声之外，还要确认你改的那一行真的到了线上、真的被浏览器算成了你要的颜色。</p>
<h2 id="复现条件-断言代码"><a class="h-anchor" href="#复现条件-断言代码">#</a>复现条件 + 断言代码</h2>
<p><strong>复现</strong>：随便找一张淡色蓝紫封面叠 <code>rgba(0,0,0,.66)</code>，取遮罩区中心像素，B-R 会从封面的 +20 左右掉到个位数——色相被黑色抹平。换成 <code>rgba(18,24,78,.74)</code> 后 B-R 仍在 +12 以上，色相保留。</p>
<p><strong>断言</strong>：</p>
<ul><li><code>scripts/test-visual-fixes.mjs</code>：<code>最新卡遮罩走主色深阶，不把蓝紫封面洗成灰黑</code> —— <code>.hf-mask</code> 每个 rgb 满足 <code>B-R&gt;=12 &amp;&amp; B-G&gt;=12</code>，进 <code>npm test</code>；</li><li><code>scripts/check-css-baseline.mjs</code>：<code>[P-147] 最新卡遮罩算成蓝紫色阶，不洗成灰黑</code> —— computed <code>backgroundImage</code> 每个 rgb 同判据，进 <code>check:browser</code>。</li></ul>
<p><strong>出处</strong>：<code>src/style.css</code> 的 <code>.hf-mask</code>（黑→主色深阶）、产物与 <code>src/assets.gen.js</code>、<code>test-visual-fixes.mjs</code>、<code>check-css-baseline.mjs</code>。commit <code>b9df1da</code>，Version ID <code>8f44df34-1d39-4e0d-82ff-a1fb0320a7ad</code>，asset <code>mxni40tx</code>。</p>', cover_body = '',
                 summary = '六张封面收敛到蓝紫一套、作者卡/分类卡/订阅卡全换主色之后，首页仍有一块灰——右侧"最新"大卡的遮罩 .hf-mask 用 rgba(0,0,0,.66)，中性黑盖在蓝紫封面上把整张图洗成灰黑，是全站最后一处中性色块。改成主色深阶 rgba(18,24,78,.74)，白字对比度不降、封面保留色相，且深阶写死不用 var(--accent)——浅色模式 accent 偏亮压不住白字。加两层断言：静态层验源码遮罩每个 rgb 在蓝紫色阶，真值层验浏览器 computed 渐变同为蓝紫；两层都改坏复验通过。关键坑：build:sri 会从 src/style.css 重建产物，改坏实验只改 public/style.css 会被覆盖成假绿，必须改源文件。附全站 rgba(0,0,0,x) 清单——阴影/文字投影是效果不是颜色，判据看它铺不铺满面积。', category = 'log',
                 published_at = '2027-05-02 01:00:00', updated_at = datetime('now')
  WHERE slug = 'hero-mask-one-neutral-color';

INSERT INTO tags (name) VALUES ('css') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'hero-mask-one-neutral-color' AND t.name = 'css';
INSERT INTO tags (name) VALUES ('design') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'hero-mask-one-neutral-color' AND t.name = 'design';
INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'hero-mask-one-neutral-color' AND t.name = 'testing';
INSERT INTO tags (name) VALUES ('puppeteer') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'hero-mask-one-neutral-color' AND t.name = 'puppeteer';
