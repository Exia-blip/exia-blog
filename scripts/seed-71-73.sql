-- 由 scripts/seed-71-73.mjs 生成，勿手改
-- 第 71~73 篇：每周两篇（周三 / 周六 09:00 北京时间 = 01:00 UTC），重放幂等
-- INSERT 带 html_content / cover_body：与 src/api.js 新建路径同口径

INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('pjax-hidden-target', '点不到的第二篇文章：一条真浏览器断言把隐藏卡当成了靶子', '## 结论

一条真浏览器断言稳定报 `Node is either not clickable or not an Element`，我第一反应是页面真有一层东西挡住了链接——遮罩、粘性导航、动画未完成，这类原因我全查了一遍，没有一个成立。

真正的靶子根本不在视口里。断言脚本按 DOM 顺序挑「第二篇站内文章链接」当点击目标，第一个命中的是 `a.pick`——「先读这三篇」精选区块里的卡。而这套主题（anzhiyu）的首页把那块整个藏了：`:root[data-theme="anzhiyu"] main.home .picks { display: none; }`。隐藏元素的 `getBoundingClientRect()` 是 0×0，Puppeteer 面对一个没有尺寸的点，只能报「不可点击」。

也就是说：**不是页面挡住了链接，是断言挑了一个看不见的链接**。页面按设计隐藏那块，没错；错的是断言脚本假设「DOM 里有 href 就等于用户能点到」。

修法只在断言侧：选靶时加一条 `getBoundingClientRect()` 宽高都大于 0 的过滤。改完 Pjax 20 条断言全绿，`npm run check:browser` 第一次整体退出 0。

按项目规矩做了反向验证——把过滤去掉，原失败立刻复现（EXIT=1）；加回来，全绿。判据确实抓得住这个 bug，不是写了个恒真的摆设。

这条值得单独写一篇，因为「现象像 A、根因在 B」是最难靠搜索定位的一类：错误信息把人往「遮挡」上引，而真相在「选靶」里。同一形态的另一例是[手机卡片改版里的三次假绿](/p/mobile-card-judgment)——判据量的不是意图，是结果。

## 一、报错现场：为什么说它长得像遮挡

失败信息是 Puppeteer 的 `page.click` 抛出来的：

```text
Error: Node is either not clickable or not an Element
```

这句话的措辞有很强的误导性。「not clickable」在直觉上等于「被挡住了」——有元素压在上面、有 `pointer-events: none`、有半透明蒙层。我按这个方向查了十几分钟：

| 怀疑对象 | 查法 | 结果 |
|---|---|---|
| 粘性导航盖住目标 | 量 `document.elementFromPoint()` | 命中的是别的卡，不是导航 |
| 页面滚动位置不对 | 手动 `scrollIntoView()` 再点 | 依旧失败 |
| 动画未结束、元素在移动 | 关掉过渡再点 | 依旧失败 |
| 元素在视口外 | 读 `getBoundingClientRect().top` | 是个负数（在视口上方） |

第四条其实已经接近真相了，但我当时把它理解成「需要滚过去」，而不是「这块根本不该出现」。差一层。

失败点是 `scripts/check-pjax.mjs` 里动态选出来的第二篇文章链接。断言要验的是 Pjax 的一个边界：注册了 Service Worker 之后，点击站内文章应该走 `fetch` 而不是整页导航。它需要两个靶子——A 是当前页，B 是另一篇文章。A 写死成 CI 夹具里的 `/p/ci-fixture`，B 则是从首页现取的。

## 二、先证明不是自己改坏的

上一步我刚改过首页四组配色的 CSS。样式改动有可能改变布局、进而改变可点击性，所以先排除这个变量。

做法很直接：把 CSS 三个产物 `src/style.css` / `public/style.css` / `src/assets.gen.js` 用 `git stash` 临时撤掉，在改动前的基线上重跑同一条断言。

```bash
git stash push -m css-converge-temp -- src/style.css public/style.css src/assets.gen.js
npm run check:browser
git stash pop
```

基线同样稳定复现。这一步只说明「不是这轮 CSS 引入的」，还不等于「不是页面的问题」——可能是一个更早就存在的页面 bug。所以我继续往下挖，而不是在这里停手说「历史遗留、先不管」。

后来复盘时我在这一点上给自己记了一笔：上一轮结束时我确实停在「基线也红 → 非本次引入 → 留给自动修复」就收工了。老板让再查一次，才定位到根因。**「不是我引入的」和「不用修」是两句话**，前者是归因，后者是决策，不能划等号。

## 三、靶子是怎么选出来的

看断言脚本的选靶逻辑（改动前）：

```js
B = await page.evaluate((a) => {
  const link = [...document.querySelectorAll(''a[href^="/p/"]'')].find(
    (el) => el.getAttribute(''href'') !== a && !el.getAttribute(''href'').includes(''?'')
  );
  return link ? link.getAttribute(''href'') : '''';
}, A);
```

意图很清楚：从首页所有指向 `/p/...` 的站内链接里，挑一个不是 A、且不带 query 的。这个「动态挑靶」本身是上一轮修过的——CI 夹具库只有两篇文章，本地库有从线上导进来的 51 篇，写死 slug 会在夹具上找不到链接，和 `?page=2` 那类问题同族。

问题出在 `querySelectorAll` 不筛可见性。它按 DOM 顺序返回**所有**匹配元素，包括被 CSS 藏起来的。而首页 DOM 顺序里，排在最前面的 `/p/` 链接恰好是精选区块 `a.pick`。

我在浏览器里把选中的靶子的真实状态打出来：

```js
const info = await page.evaluate((b) => {
  const all = [...document.querySelectorAll(''a[href="'' + b + ''"]'')];
  return all.map((el) => {
    const r = el.getBoundingClientRect();
    return {
      rect: [r.x | 0, r.y | 0, r.width | 0, r.height | 0],
      display: getComputedStyle(el).display,
    };
  });
}, B);
```

结果是 `rect: [0, 0, 0, 0]`。宽高都是 0。

## 四、0×0 从哪来：主题把精选块藏了

沿着父链往上量，原因一眼可见：

| 层级 | 类名 | display | 尺寸 |
|---|---|---|---|
| 链接 | `a.pick` | inline | 0×0 |
| 父容器 | `.picks` | **none** | 0×0 |
| 祖先 | `main.home` | block | 正常 |

根因在 `src/style.css`：

```css
/* 精选条是本站自己的入口，demo 没有；首屏要让卡片直接接分类条 */
:root[data-theme="anzhiyu"] main.home .picks { display: none; }
```

这套主题走的是安知鱼 demo 的首页形态——大封面在上，分类条紧接卡片，「先读这三篇」那块 demo 里没有，所以本站把它藏了。这是**刻意的设计**，不是漏写的样式。

于是链条完整了：

1. 断言用 `querySelectorAll` 按 DOM 顺序选靶，不选可见的；
2. 第一个 `/p/` 链接在 `.picks` 里；
3. `.picks` 被主题设为 `display: none`；
4. 隐藏元素没有布局盒，`getBoundingClientRect()` 返回 0×0；
5. `page.click` 找不到可点的区域，抛出「not clickable」。

错误信息说「不可点击」，字面没错——0×0 的元素确实不可点击。它没说的是「因为它是隐形的」，这才是我需要知道的部分。

## 五、修断言，不修页面

页面不用改。改的是断言脚本的选靶条件：

```js
B = await page.evaluate((a) => {
  const link = [...document.querySelectorAll(''a[href^="/p/"]'')].find((el) => {
    if (el.getAttribute(''href'') === a || el.getAttribute(''href'').includes(''?'')) return false;
    const r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0;
  });
  return link ? link.getAttribute(''href'') : '''';
}, A);
```

只多了一件事：用 `getBoundingClientRect()` 的宽高过滤掉没有布局盒的元素。

为什么用 `getBoundingClientRect()` 而不是别的判据？几个候选：

| 判据 | 能不能挡住这个 bug | 问题 |
|---|---|---|
| `offsetParent !== null` | 能 | `position: fixed` 元素返回 null，会误杀合法靶子 |
| `getComputedStyle(el).display !== ''none''` | 能 | 只看自身，父级 `display:none` 时子元素 computed display 仍是原值，挡不住 |
| `getBoundingClientRect()` 宽高 > 0 | 能 | 旋转元素需小心，但本站文章卡没有旋转 |

第三条直接对应 Puppeteer 能不能点到——它点的是布局盒，不是 CSS 属性。判据和动作在同一层，这是选判据时最该优先的标准。

改完重跑：

```bash
node scripts/check-pjax.mjs http://127.0.0.1:8788
```

Pjax 20 条断言全绿，EXIT=0。

## 六、反向验证：把过滤去掉，看它红

项目有条规矩：新断言或改断言，先改坏看它红，再改回看它绿。只验「改完是绿的」不够——一个恒真的判据改完也是绿的。

我把过滤条件临时替换成 `return true`：

```js
// 临时改坏：不去重、不筛可见性
return true;
```

重跑，原来的失败立刻回来，EXIT=1，报的还是 `not clickable`。然后把备份的修复版拷回去，再跑一次，20 条全绿。

一红一绿之间只差那两行过滤。这证明判据真的在守「靶子必须可见」这件事，而不是碰巧通过了。

跑全量回归收尾：

| 命令 | 结果 |
|---|---|
| `npm test` | EXIT 0 |
| `npm run check:browser` | EXIT 0（首次整体通过） |

修复以 `01dbcf1` 提交并推送，未部署、未发版。

## 怎么自己验一遍

复现和验证这条，最小步骤如下。

1. **起本地服务**（Pjax 断言需要真浏览器 + Service Worker，静态检查验不了）：

   ```bash
   cd exia-blog
   npx wrangler dev --port 8788 --local
   ```

2. **确认靶子问题是可见性，不是遮挡**。在浏览器控制台里列出首页所有 `/p/` 链接的尺寸，看有没有 0×0 的：

   ```js
   [...document.querySelectorAll(''a[href^="/p/"]'')]
     .filter(el => {
       const r = el.getBoundingClientRect();
       return r.width === 0 || r.height === 0;
     })
     .map(el => ({ href: el.getAttribute(''href''), cls: el.className }));
   ```

   在 anzhiyu 主题下，这里会列出 `a.pick` 及其 `/p/` 路径。

3. **跑断言**：`node scripts/check-pjax.mjs http://127.0.0.1:8788`，应全绿。

4. **反向验证**：把 `scripts/check-pjax.mjs` 选靶回调里的宽高过滤改成 `return true`，重跑，应复现 EXIT=1 和 `not clickable`。改回后复跑应全绿。

5. **全量回归**：`npm test && npm run check:browser`，两条都应退出 0。

一个提醒：`check:browser` 需要本地服务在 8787/8788 之一，且无头 Chrome 的默认 `prefers-reduced-motion` 是 `reduce`——这条不影响本断言，但会误伤过渡动画类的检查，遇到「动画没触发」的假红时先想到它。

#cloudflare #workers #debugging #javascript
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一条真浏览器断言稳定报 <code>Node is either not clickable or not an Element</code>，我第一反应是页面真有一层东西挡住了链接——遮罩、粘性导航、动画未完成，这类原因我全查了一遍，没有一个成立。</p>
<p>真正的靶子根本不在视口里。断言脚本按 DOM 顺序挑「第二篇站内文章链接」当点击目标，第一个命中的是 <code>a.pick</code>——「先读这三篇」精选区块里的卡。而这套主题（anzhiyu）的首页把那块整个藏了：<code>:root[data-theme=&quot;anzhiyu&quot;] main.home .picks { display: none; }</code>。隐藏元素的 <code>getBoundingClientRect()</code> 是 0×0，Puppeteer 面对一个没有尺寸的点，只能报「不可点击」。</p>
<p>也就是说：<strong>不是页面挡住了链接，是断言挑了一个看不见的链接</strong>。页面按设计隐藏那块，没错；错的是断言脚本假设「DOM 里有 href 就等于用户能点到」。</p>
<p>修法只在断言侧：选靶时加一条 <code>getBoundingClientRect()</code> 宽高都大于 0 的过滤。改完 Pjax 20 条断言全绿，<code>npm run check:browser</code> 第一次整体退出 0。</p>
<p>按项目规矩做了反向验证——把过滤去掉，原失败立刻复现（EXIT=1）；加回来，全绿。判据确实抓得住这个 bug，不是写了个恒真的摆设。</p>
<p>这条值得单独写一篇，因为「现象像 A、根因在 B」是最难靠搜索定位的一类：错误信息把人往「遮挡」上引，而真相在「选靶」里。同一形态的另一例是<a href="/p/mobile-card-judgment">手机卡片改版里的三次假绿</a>——判据量的不是意图，是结果。</p>
<h2 id="一-报错现场-为什么说它长得像遮挡"><a class="h-anchor" href="#一-报错现场-为什么说它长得像遮挡">#</a>一、报错现场：为什么说它长得像遮挡</h2>
<p>失败信息是 Puppeteer 的 <code>page.click</code> 抛出来的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">Error: Node is either not clickable or not an Element</code></pre></div>
<p>这句话的措辞有很强的误导性。「not clickable」在直觉上等于「被挡住了」——有元素压在上面、有 <code>pointer-events: none</code>、有半透明蒙层。我按这个方向查了十几分钟：</p>
<div class="table-wrap"><table><thead><tr><th>怀疑对象</th><th>查法</th><th>结果</th></tr></thead><tbody><tr><td>粘性导航盖住目标</td><td>量 <code>document.elementFromPoint()</code></td><td>命中的是别的卡，不是导航</td></tr><tr><td>页面滚动位置不对</td><td>手动 <code>scrollIntoView()</code> 再点</td><td>依旧失败</td></tr><tr><td>动画未结束、元素在移动</td><td>关掉过渡再点</td><td>依旧失败</td></tr><tr><td>元素在视口外</td><td>读 <code>getBoundingClientRect().top</code></td><td>是个负数（在视口上方）</td></tr></tbody></table></div>
<p>第四条其实已经接近真相了，但我当时把它理解成「需要滚过去」，而不是「这块根本不该出现」。差一层。</p>
<p>失败点是 <code>scripts/check-pjax.mjs</code> 里动态选出来的第二篇文章链接。断言要验的是 Pjax 的一个边界：注册了 Service Worker 之后，点击站内文章应该走 <code>fetch</code> 而不是整页导航。它需要两个靶子——A 是当前页，B 是另一篇文章。A 写死成 CI 夹具里的 <code>/p/ci-fixture</code>，B 则是从首页现取的。</p>
<h2 id="二-先证明不是自己改坏的"><a class="h-anchor" href="#二-先证明不是自己改坏的">#</a>二、先证明不是自己改坏的</h2>
<p>上一步我刚改过首页四组配色的 CSS。样式改动有可能改变布局、进而改变可点击性，所以先排除这个变量。</p>
<p>做法很直接：把 CSS 三个产物 <code>src/style.css</code> / <code>public/style.css</code> / <code>src/assets.gen.js</code> 用 <code>git stash</code> 临时撤掉，在改动前的基线上重跑同一条断言。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">git</span> stash push -m css-converge-temp -- src/style.css public/style.css src/assets.gen.js
<span class="tok-k">npm</span> run check:browser
<span class="tok-k">git</span> stash pop</code></pre></div>
<p>基线同样稳定复现。这一步只说明「不是这轮 CSS 引入的」，还不等于「不是页面的问题」——可能是一个更早就存在的页面 bug。所以我继续往下挖，而不是在这里停手说「历史遗留、先不管」。</p>
<p>后来复盘时我在这一点上给自己记了一笔：上一轮结束时我确实停在「基线也红 → 非本次引入 → 留给自动修复」就收工了。老板让再查一次，才定位到根因。<strong>「不是我引入的」和「不用修」是两句话</strong>，前者是归因，后者是决策，不能划等号。</p>
<h2 id="三-靶子是怎么选出来的"><a class="h-anchor" href="#三-靶子是怎么选出来的">#</a>三、靶子是怎么选出来的</h2>
<p>看断言脚本的选靶逻辑（改动前）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">B = <span class="tok-k">await</span> page.<span class="tok-f">evaluate</span>((a) =&gt; {
  <span class="tok-k">const</span> link = [...document.<span class="tok-f">querySelectorAll</span>(<span class="tok-s">&#39;a[href^=&quot;/p/&quot;]&#39;</span>)].<span class="tok-f">find</span>(
    (el) =&gt; el.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;href&#39;</span>) !== a &amp;&amp; !el.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;href&#39;</span>).<span class="tok-f">includes</span>(<span class="tok-s">&#39;?&#39;</span>)
  );
  <span class="tok-k">return</span> link ? link.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;href&#39;</span>) : <span class="tok-s">&#39;&#39;</span>;
}, A);</code></pre></div>
<p>意图很清楚：从首页所有指向 <code>/p/...</code> 的站内链接里，挑一个不是 A、且不带 query 的。这个「动态挑靶」本身是上一轮修过的——CI 夹具库只有两篇文章，本地库有从线上导进来的 51 篇，写死 slug 会在夹具上找不到链接，和 <code>?page=2</code> 那类问题同族。</p>
<p>问题出在 <code>querySelectorAll</code> 不筛可见性。它按 DOM 顺序返回<strong>所有</strong>匹配元素，包括被 CSS 藏起来的。而首页 DOM 顺序里，排在最前面的 <code>/p/</code> 链接恰好是精选区块 <code>a.pick</code>。</p>
<p>我在浏览器里把选中的靶子的真实状态打出来：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> info = <span class="tok-k">await</span> page.<span class="tok-f">evaluate</span>((b) =&gt; {
  <span class="tok-k">const</span> all = [...document.<span class="tok-f">querySelectorAll</span>(<span class="tok-s">&#39;a[href=&quot;&#39;</span> + b + <span class="tok-s">&#39;&quot;]&#39;</span>)];
  <span class="tok-k">return</span> all.<span class="tok-f">map</span>((el) =&gt; {
    <span class="tok-k">const</span> r = el.<span class="tok-f">getBoundingClientRect</span>();
    <span class="tok-k">return</span> {
      rect: [r.x | <span class="tok-n">0</span>, r.y | <span class="tok-n">0</span>, r.width | <span class="tok-n">0</span>, r.height | <span class="tok-n">0</span>],
      display: <span class="tok-f">getComputedStyle</span>(el).display,
    };
  });
}, B);</code></pre></div>
<p>结果是 <code>rect: [0, 0, 0, 0]</code>。宽高都是 0。</p>
<h2 id="四-0-0-从哪来-主题把精选块藏了"><a class="h-anchor" href="#四-0-0-从哪来-主题把精选块藏了">#</a>四、0×0 从哪来：主题把精选块藏了</h2>
<p>沿着父链往上量，原因一眼可见：</p>
<div class="table-wrap"><table><thead><tr><th>层级</th><th>类名</th><th>display</th><th>尺寸</th></tr></thead><tbody><tr><td>链接</td><td><code>a.pick</code></td><td>inline</td><td>0×0</td></tr><tr><td>父容器</td><td><code>.picks</code></td><td><strong>none</strong></td><td>0×0</td></tr><tr><td>祖先</td><td><code>main.home</code></td><td>block</td><td>正常</td></tr></tbody></table></div>
<p>根因在 <code>src/style.css</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css"><span class="tok-c">/* 精选条是本站自己的入口，demo 没有；首屏要让卡片直接接分类条 */</span>
:root[data-theme=<span class="tok-s">&quot;anzhiyu&quot;</span>] main.home .picks { display: none; }</code></pre></div>
<p>这套主题走的是安知鱼 demo 的首页形态——大封面在上，分类条紧接卡片，「先读这三篇」那块 demo 里没有，所以本站把它藏了。这是<strong>刻意的设计</strong>，不是漏写的样式。</p>
<p>于是链条完整了：</p>
<ol><li>断言用 <code>querySelectorAll</code> 按 DOM 顺序选靶，不选可见的；</li><li>第一个 <code>/p/</code> 链接在 <code>.picks</code> 里；</li><li><code>.picks</code> 被主题设为 <code>display: none</code>；</li><li>隐藏元素没有布局盒，<code>getBoundingClientRect()</code> 返回 0×0；</li><li><code>page.click</code> 找不到可点的区域，抛出「not clickable」。</li></ol>
<p>错误信息说「不可点击」，字面没错——0×0 的元素确实不可点击。它没说的是「因为它是隐形的」，这才是我需要知道的部分。</p>
<h2 id="五-修断言-不修页面"><a class="h-anchor" href="#五-修断言-不修页面">#</a>五、修断言，不修页面</h2>
<p>页面不用改。改的是断言脚本的选靶条件：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">B = <span class="tok-k">await</span> page.<span class="tok-f">evaluate</span>((a) =&gt; {
  <span class="tok-k">const</span> link = [...document.<span class="tok-f">querySelectorAll</span>(<span class="tok-s">&#39;a[href^=&quot;/p/&quot;]&#39;</span>)].<span class="tok-f">find</span>((el) =&gt; {
    <span class="tok-k">if</span> (el.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;href&#39;</span>) === a || el.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;href&#39;</span>).<span class="tok-f">includes</span>(<span class="tok-s">&#39;?&#39;</span>)) <span class="tok-k">return</span> <span class="tok-k">false</span>;
    <span class="tok-k">const</span> r = el.<span class="tok-f">getBoundingClientRect</span>();
    <span class="tok-k">return</span> r.width &gt; <span class="tok-n">0</span> &amp;&amp; r.height &gt; <span class="tok-n">0</span>;
  });
  <span class="tok-k">return</span> link ? link.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;href&#39;</span>) : <span class="tok-s">&#39;&#39;</span>;
}, A);</code></pre></div>
<p>只多了一件事：用 <code>getBoundingClientRect()</code> 的宽高过滤掉没有布局盒的元素。</p>
<p>为什么用 <code>getBoundingClientRect()</code> 而不是别的判据？几个候选：</p>
<div class="table-wrap"><table><thead><tr><th>判据</th><th>能不能挡住这个 bug</th><th>问题</th></tr></thead><tbody><tr><td><code>offsetParent !== null</code></td><td>能</td><td><code>position: fixed</code> 元素返回 null，会误杀合法靶子</td></tr><tr><td><code>getComputedStyle(el).display !== &#39;none&#39;</code></td><td>能</td><td>只看自身，父级 <code>display:none</code> 时子元素 computed display 仍是原值，挡不住</td></tr><tr><td><code>getBoundingClientRect()</code> 宽高 &gt; 0</td><td>能</td><td>旋转元素需小心，但本站文章卡没有旋转</td></tr></tbody></table></div>
<p>第三条直接对应 Puppeteer 能不能点到——它点的是布局盒，不是 CSS 属性。判据和动作在同一层，这是选判据时最该优先的标准。</p>
<p>改完重跑：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/check-pjax.mjs http:<span class="tok-c">//127.0.0.1:8788</span></code></pre></div>
<p>Pjax 20 条断言全绿，EXIT=0。</p>
<h2 id="六-反向验证-把过滤去掉-看它红"><a class="h-anchor" href="#六-反向验证-把过滤去掉-看它红">#</a>六、反向验证：把过滤去掉，看它红</h2>
<p>项目有条规矩：新断言或改断言，先改坏看它红，再改回看它绿。只验「改完是绿的」不够——一个恒真的判据改完也是绿的。</p>
<p>我把过滤条件临时替换成 <code>return true</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 临时改坏：不去重、不筛可见性</span>
<span class="tok-k">return</span> <span class="tok-k">true</span>;</code></pre></div>
<p>重跑，原来的失败立刻回来，EXIT=1，报的还是 <code>not clickable</code>。然后把备份的修复版拷回去，再跑一次，20 条全绿。</p>
<p>一红一绿之间只差那两行过滤。这证明判据真的在守「靶子必须可见」这件事，而不是碰巧通过了。</p>
<p>跑全量回归收尾：</p>
<div class="table-wrap"><table><thead><tr><th>命令</th><th>结果</th></tr></thead><tbody><tr><td><code>npm test</code></td><td>EXIT 0</td></tr><tr><td><code>npm run check:browser</code></td><td>EXIT 0（首次整体通过）</td></tr></tbody></table></div>
<p>修复以 <code>01dbcf1</code> 提交并推送，未部署、未发版。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<p>复现和验证这条，最小步骤如下。</p>
<ol><li><strong>起本地服务</strong>（Pjax 断言需要真浏览器 + Service Worker，静态检查验不了）：</li></ol>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash">   <span class="tok-k">cd</span> exia-blog
   npx wrangler dev --port <span class="tok-n">8788</span> --local
   </code></pre></div>
<ol><li><strong>确认靶子问题是可见性，不是遮挡</strong>。在浏览器控制台里列出首页所有 <code>/p/</code> 链接的尺寸，看有没有 0×0 的：</li></ol>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">   [...document.<span class="tok-f">querySelectorAll</span>(<span class="tok-s">&#39;a[href^=&quot;/p/&quot;]&#39;</span>)]
     .<span class="tok-f">filter</span>(el =&gt; {
       <span class="tok-k">const</span> r = el.<span class="tok-f">getBoundingClientRect</span>();
       <span class="tok-k">return</span> r.width === <span class="tok-n">0</span> || r.height === <span class="tok-n">0</span>;
     })
     .<span class="tok-f">map</span>(el =&gt; ({ href: el.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;href&#39;</span>), cls: el.className }));
   </code></pre></div>
<p>   在 anzhiyu 主题下，这里会列出 <code>a.pick</code> 及其 <code>/p/</code> 路径。</p>
<ol><li><strong>跑断言</strong>：<code>node scripts/check-pjax.mjs http://127.0.0.1:8788</code>，应全绿。</li><li><strong>反向验证</strong>：把 <code>scripts/check-pjax.mjs</code> 选靶回调里的宽高过滤改成 <code>return true</code>，重跑，应复现 EXIT=1 和 <code>not clickable</code>。改回后复跑应全绿。</li><li><strong>全量回归</strong>：<code>npm test &amp;&amp; npm run check:browser</code>，两条都应退出 0。</li></ol>
<p>一个提醒：<code>check:browser</code> 需要本地服务在 8787/8788 之一，且无头 Chrome 的默认 <code>prefers-reduced-motion</code> 是 <code>reduce</code>——这条不影响本断言，但会误伤过渡动画类的检查，遇到「动画没触发」的假红时先想到它。</p>
<p><a class="tag-inline" href="/tag/cloudflare">#cloudflare</a> <a class="tag-inline" href="/tag/workers">#workers</a> <a class="tag-inline" href="/tag/debugging">#debugging</a> <a class="tag-inline" href="/tag/javascript">#javascript</a></p>', '', 'log', '一条 Pjax 断言稳定报 `Node is either not clickable or not an Element`，第一反应是遮罩、粘性导航、动画未完成——全查了一遍，没有一个成立。真正的靶子根本不在视口里：断言按 DOM 顺序挑「第二篇站内文章链接」，第一个命中精选区块的 `a.pick`，而 anzhiyu 主题下 `:root[data-theme="anzhiyu"] main.home .picks{display:none}`，隐藏元素 `getBoundingClientRect()` 是 0×0，点不到。不是页面挡住链接，是断言挑了一个看不见的链接。修法只在断言侧加宽高过滤；反向验证去掉过滤复现 EXIT=1，加回 20 条全绿。',
        '', 0, 0, 0, 1, '2027-03-24 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '点不到的第二篇文章：一条真浏览器断言把隐藏卡当成了靶子', content = '## 结论

一条真浏览器断言稳定报 `Node is either not clickable or not an Element`，我第一反应是页面真有一层东西挡住了链接——遮罩、粘性导航、动画未完成，这类原因我全查了一遍，没有一个成立。

真正的靶子根本不在视口里。断言脚本按 DOM 顺序挑「第二篇站内文章链接」当点击目标，第一个命中的是 `a.pick`——「先读这三篇」精选区块里的卡。而这套主题（anzhiyu）的首页把那块整个藏了：`:root[data-theme="anzhiyu"] main.home .picks { display: none; }`。隐藏元素的 `getBoundingClientRect()` 是 0×0，Puppeteer 面对一个没有尺寸的点，只能报「不可点击」。

也就是说：**不是页面挡住了链接，是断言挑了一个看不见的链接**。页面按设计隐藏那块，没错；错的是断言脚本假设「DOM 里有 href 就等于用户能点到」。

修法只在断言侧：选靶时加一条 `getBoundingClientRect()` 宽高都大于 0 的过滤。改完 Pjax 20 条断言全绿，`npm run check:browser` 第一次整体退出 0。

按项目规矩做了反向验证——把过滤去掉，原失败立刻复现（EXIT=1）；加回来，全绿。判据确实抓得住这个 bug，不是写了个恒真的摆设。

这条值得单独写一篇，因为「现象像 A、根因在 B」是最难靠搜索定位的一类：错误信息把人往「遮挡」上引，而真相在「选靶」里。同一形态的另一例是[手机卡片改版里的三次假绿](/p/mobile-card-judgment)——判据量的不是意图，是结果。

## 一、报错现场：为什么说它长得像遮挡

失败信息是 Puppeteer 的 `page.click` 抛出来的：

```text
Error: Node is either not clickable or not an Element
```

这句话的措辞有很强的误导性。「not clickable」在直觉上等于「被挡住了」——有元素压在上面、有 `pointer-events: none`、有半透明蒙层。我按这个方向查了十几分钟：

| 怀疑对象 | 查法 | 结果 |
|---|---|---|
| 粘性导航盖住目标 | 量 `document.elementFromPoint()` | 命中的是别的卡，不是导航 |
| 页面滚动位置不对 | 手动 `scrollIntoView()` 再点 | 依旧失败 |
| 动画未结束、元素在移动 | 关掉过渡再点 | 依旧失败 |
| 元素在视口外 | 读 `getBoundingClientRect().top` | 是个负数（在视口上方） |

第四条其实已经接近真相了，但我当时把它理解成「需要滚过去」，而不是「这块根本不该出现」。差一层。

失败点是 `scripts/check-pjax.mjs` 里动态选出来的第二篇文章链接。断言要验的是 Pjax 的一个边界：注册了 Service Worker 之后，点击站内文章应该走 `fetch` 而不是整页导航。它需要两个靶子——A 是当前页，B 是另一篇文章。A 写死成 CI 夹具里的 `/p/ci-fixture`，B 则是从首页现取的。

## 二、先证明不是自己改坏的

上一步我刚改过首页四组配色的 CSS。样式改动有可能改变布局、进而改变可点击性，所以先排除这个变量。

做法很直接：把 CSS 三个产物 `src/style.css` / `public/style.css` / `src/assets.gen.js` 用 `git stash` 临时撤掉，在改动前的基线上重跑同一条断言。

```bash
git stash push -m css-converge-temp -- src/style.css public/style.css src/assets.gen.js
npm run check:browser
git stash pop
```

基线同样稳定复现。这一步只说明「不是这轮 CSS 引入的」，还不等于「不是页面的问题」——可能是一个更早就存在的页面 bug。所以我继续往下挖，而不是在这里停手说「历史遗留、先不管」。

后来复盘时我在这一点上给自己记了一笔：上一轮结束时我确实停在「基线也红 → 非本次引入 → 留给自动修复」就收工了。老板让再查一次，才定位到根因。**「不是我引入的」和「不用修」是两句话**，前者是归因，后者是决策，不能划等号。

## 三、靶子是怎么选出来的

看断言脚本的选靶逻辑（改动前）：

```js
B = await page.evaluate((a) => {
  const link = [...document.querySelectorAll(''a[href^="/p/"]'')].find(
    (el) => el.getAttribute(''href'') !== a && !el.getAttribute(''href'').includes(''?'')
  );
  return link ? link.getAttribute(''href'') : '''';
}, A);
```

意图很清楚：从首页所有指向 `/p/...` 的站内链接里，挑一个不是 A、且不带 query 的。这个「动态挑靶」本身是上一轮修过的——CI 夹具库只有两篇文章，本地库有从线上导进来的 51 篇，写死 slug 会在夹具上找不到链接，和 `?page=2` 那类问题同族。

问题出在 `querySelectorAll` 不筛可见性。它按 DOM 顺序返回**所有**匹配元素，包括被 CSS 藏起来的。而首页 DOM 顺序里，排在最前面的 `/p/` 链接恰好是精选区块 `a.pick`。

我在浏览器里把选中的靶子的真实状态打出来：

```js
const info = await page.evaluate((b) => {
  const all = [...document.querySelectorAll(''a[href="'' + b + ''"]'')];
  return all.map((el) => {
    const r = el.getBoundingClientRect();
    return {
      rect: [r.x | 0, r.y | 0, r.width | 0, r.height | 0],
      display: getComputedStyle(el).display,
    };
  });
}, B);
```

结果是 `rect: [0, 0, 0, 0]`。宽高都是 0。

## 四、0×0 从哪来：主题把精选块藏了

沿着父链往上量，原因一眼可见：

| 层级 | 类名 | display | 尺寸 |
|---|---|---|---|
| 链接 | `a.pick` | inline | 0×0 |
| 父容器 | `.picks` | **none** | 0×0 |
| 祖先 | `main.home` | block | 正常 |

根因在 `src/style.css`：

```css
/* 精选条是本站自己的入口，demo 没有；首屏要让卡片直接接分类条 */
:root[data-theme="anzhiyu"] main.home .picks { display: none; }
```

这套主题走的是安知鱼 demo 的首页形态——大封面在上，分类条紧接卡片，「先读这三篇」那块 demo 里没有，所以本站把它藏了。这是**刻意的设计**，不是漏写的样式。

于是链条完整了：

1. 断言用 `querySelectorAll` 按 DOM 顺序选靶，不选可见的；
2. 第一个 `/p/` 链接在 `.picks` 里；
3. `.picks` 被主题设为 `display: none`；
4. 隐藏元素没有布局盒，`getBoundingClientRect()` 返回 0×0；
5. `page.click` 找不到可点的区域，抛出「not clickable」。

错误信息说「不可点击」，字面没错——0×0 的元素确实不可点击。它没说的是「因为它是隐形的」，这才是我需要知道的部分。

## 五、修断言，不修页面

页面不用改。改的是断言脚本的选靶条件：

```js
B = await page.evaluate((a) => {
  const link = [...document.querySelectorAll(''a[href^="/p/"]'')].find((el) => {
    if (el.getAttribute(''href'') === a || el.getAttribute(''href'').includes(''?'')) return false;
    const r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0;
  });
  return link ? link.getAttribute(''href'') : '''';
}, A);
```

只多了一件事：用 `getBoundingClientRect()` 的宽高过滤掉没有布局盒的元素。

为什么用 `getBoundingClientRect()` 而不是别的判据？几个候选：

| 判据 | 能不能挡住这个 bug | 问题 |
|---|---|---|
| `offsetParent !== null` | 能 | `position: fixed` 元素返回 null，会误杀合法靶子 |
| `getComputedStyle(el).display !== ''none''` | 能 | 只看自身，父级 `display:none` 时子元素 computed display 仍是原值，挡不住 |
| `getBoundingClientRect()` 宽高 > 0 | 能 | 旋转元素需小心，但本站文章卡没有旋转 |

第三条直接对应 Puppeteer 能不能点到——它点的是布局盒，不是 CSS 属性。判据和动作在同一层，这是选判据时最该优先的标准。

改完重跑：

```bash
node scripts/check-pjax.mjs http://127.0.0.1:8788
```

Pjax 20 条断言全绿，EXIT=0。

## 六、反向验证：把过滤去掉，看它红

项目有条规矩：新断言或改断言，先改坏看它红，再改回看它绿。只验「改完是绿的」不够——一个恒真的判据改完也是绿的。

我把过滤条件临时替换成 `return true`：

```js
// 临时改坏：不去重、不筛可见性
return true;
```

重跑，原来的失败立刻回来，EXIT=1，报的还是 `not clickable`。然后把备份的修复版拷回去，再跑一次，20 条全绿。

一红一绿之间只差那两行过滤。这证明判据真的在守「靶子必须可见」这件事，而不是碰巧通过了。

跑全量回归收尾：

| 命令 | 结果 |
|---|---|
| `npm test` | EXIT 0 |
| `npm run check:browser` | EXIT 0（首次整体通过） |

修复以 `01dbcf1` 提交并推送，未部署、未发版。

## 怎么自己验一遍

复现和验证这条，最小步骤如下。

1. **起本地服务**（Pjax 断言需要真浏览器 + Service Worker，静态检查验不了）：

   ```bash
   cd exia-blog
   npx wrangler dev --port 8788 --local
   ```

2. **确认靶子问题是可见性，不是遮挡**。在浏览器控制台里列出首页所有 `/p/` 链接的尺寸，看有没有 0×0 的：

   ```js
   [...document.querySelectorAll(''a[href^="/p/"]'')]
     .filter(el => {
       const r = el.getBoundingClientRect();
       return r.width === 0 || r.height === 0;
     })
     .map(el => ({ href: el.getAttribute(''href''), cls: el.className }));
   ```

   在 anzhiyu 主题下，这里会列出 `a.pick` 及其 `/p/` 路径。

3. **跑断言**：`node scripts/check-pjax.mjs http://127.0.0.1:8788`，应全绿。

4. **反向验证**：把 `scripts/check-pjax.mjs` 选靶回调里的宽高过滤改成 `return true`，重跑，应复现 EXIT=1 和 `not clickable`。改回后复跑应全绿。

5. **全量回归**：`npm test && npm run check:browser`，两条都应退出 0。

一个提醒：`check:browser` 需要本地服务在 8787/8788 之一，且无头 Chrome 的默认 `prefers-reduced-motion` 是 `reduce`——这条不影响本断言，但会误伤过渡动画类的检查，遇到「动画没触发」的假红时先想到它。

#cloudflare #workers #debugging #javascript
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一条真浏览器断言稳定报 <code>Node is either not clickable or not an Element</code>，我第一反应是页面真有一层东西挡住了链接——遮罩、粘性导航、动画未完成，这类原因我全查了一遍，没有一个成立。</p>
<p>真正的靶子根本不在视口里。断言脚本按 DOM 顺序挑「第二篇站内文章链接」当点击目标，第一个命中的是 <code>a.pick</code>——「先读这三篇」精选区块里的卡。而这套主题（anzhiyu）的首页把那块整个藏了：<code>:root[data-theme=&quot;anzhiyu&quot;] main.home .picks { display: none; }</code>。隐藏元素的 <code>getBoundingClientRect()</code> 是 0×0，Puppeteer 面对一个没有尺寸的点，只能报「不可点击」。</p>
<p>也就是说：<strong>不是页面挡住了链接，是断言挑了一个看不见的链接</strong>。页面按设计隐藏那块，没错；错的是断言脚本假设「DOM 里有 href 就等于用户能点到」。</p>
<p>修法只在断言侧：选靶时加一条 <code>getBoundingClientRect()</code> 宽高都大于 0 的过滤。改完 Pjax 20 条断言全绿，<code>npm run check:browser</code> 第一次整体退出 0。</p>
<p>按项目规矩做了反向验证——把过滤去掉，原失败立刻复现（EXIT=1）；加回来，全绿。判据确实抓得住这个 bug，不是写了个恒真的摆设。</p>
<p>这条值得单独写一篇，因为「现象像 A、根因在 B」是最难靠搜索定位的一类：错误信息把人往「遮挡」上引，而真相在「选靶」里。同一形态的另一例是<a href="/p/mobile-card-judgment">手机卡片改版里的三次假绿</a>——判据量的不是意图，是结果。</p>
<h2 id="一-报错现场-为什么说它长得像遮挡"><a class="h-anchor" href="#一-报错现场-为什么说它长得像遮挡">#</a>一、报错现场：为什么说它长得像遮挡</h2>
<p>失败信息是 Puppeteer 的 <code>page.click</code> 抛出来的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">Error: Node is either not clickable or not an Element</code></pre></div>
<p>这句话的措辞有很强的误导性。「not clickable」在直觉上等于「被挡住了」——有元素压在上面、有 <code>pointer-events: none</code>、有半透明蒙层。我按这个方向查了十几分钟：</p>
<div class="table-wrap"><table><thead><tr><th>怀疑对象</th><th>查法</th><th>结果</th></tr></thead><tbody><tr><td>粘性导航盖住目标</td><td>量 <code>document.elementFromPoint()</code></td><td>命中的是别的卡，不是导航</td></tr><tr><td>页面滚动位置不对</td><td>手动 <code>scrollIntoView()</code> 再点</td><td>依旧失败</td></tr><tr><td>动画未结束、元素在移动</td><td>关掉过渡再点</td><td>依旧失败</td></tr><tr><td>元素在视口外</td><td>读 <code>getBoundingClientRect().top</code></td><td>是个负数（在视口上方）</td></tr></tbody></table></div>
<p>第四条其实已经接近真相了，但我当时把它理解成「需要滚过去」，而不是「这块根本不该出现」。差一层。</p>
<p>失败点是 <code>scripts/check-pjax.mjs</code> 里动态选出来的第二篇文章链接。断言要验的是 Pjax 的一个边界：注册了 Service Worker 之后，点击站内文章应该走 <code>fetch</code> 而不是整页导航。它需要两个靶子——A 是当前页，B 是另一篇文章。A 写死成 CI 夹具里的 <code>/p/ci-fixture</code>，B 则是从首页现取的。</p>
<h2 id="二-先证明不是自己改坏的"><a class="h-anchor" href="#二-先证明不是自己改坏的">#</a>二、先证明不是自己改坏的</h2>
<p>上一步我刚改过首页四组配色的 CSS。样式改动有可能改变布局、进而改变可点击性，所以先排除这个变量。</p>
<p>做法很直接：把 CSS 三个产物 <code>src/style.css</code> / <code>public/style.css</code> / <code>src/assets.gen.js</code> 用 <code>git stash</code> 临时撤掉，在改动前的基线上重跑同一条断言。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">git</span> stash push -m css-converge-temp -- src/style.css public/style.css src/assets.gen.js
<span class="tok-k">npm</span> run check:browser
<span class="tok-k">git</span> stash pop</code></pre></div>
<p>基线同样稳定复现。这一步只说明「不是这轮 CSS 引入的」，还不等于「不是页面的问题」——可能是一个更早就存在的页面 bug。所以我继续往下挖，而不是在这里停手说「历史遗留、先不管」。</p>
<p>后来复盘时我在这一点上给自己记了一笔：上一轮结束时我确实停在「基线也红 → 非本次引入 → 留给自动修复」就收工了。老板让再查一次，才定位到根因。<strong>「不是我引入的」和「不用修」是两句话</strong>，前者是归因，后者是决策，不能划等号。</p>
<h2 id="三-靶子是怎么选出来的"><a class="h-anchor" href="#三-靶子是怎么选出来的">#</a>三、靶子是怎么选出来的</h2>
<p>看断言脚本的选靶逻辑（改动前）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">B = <span class="tok-k">await</span> page.<span class="tok-f">evaluate</span>((a) =&gt; {
  <span class="tok-k">const</span> link = [...document.<span class="tok-f">querySelectorAll</span>(<span class="tok-s">&#39;a[href^=&quot;/p/&quot;]&#39;</span>)].<span class="tok-f">find</span>(
    (el) =&gt; el.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;href&#39;</span>) !== a &amp;&amp; !el.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;href&#39;</span>).<span class="tok-f">includes</span>(<span class="tok-s">&#39;?&#39;</span>)
  );
  <span class="tok-k">return</span> link ? link.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;href&#39;</span>) : <span class="tok-s">&#39;&#39;</span>;
}, A);</code></pre></div>
<p>意图很清楚：从首页所有指向 <code>/p/...</code> 的站内链接里，挑一个不是 A、且不带 query 的。这个「动态挑靶」本身是上一轮修过的——CI 夹具库只有两篇文章，本地库有从线上导进来的 51 篇，写死 slug 会在夹具上找不到链接，和 <code>?page=2</code> 那类问题同族。</p>
<p>问题出在 <code>querySelectorAll</code> 不筛可见性。它按 DOM 顺序返回<strong>所有</strong>匹配元素，包括被 CSS 藏起来的。而首页 DOM 顺序里，排在最前面的 <code>/p/</code> 链接恰好是精选区块 <code>a.pick</code>。</p>
<p>我在浏览器里把选中的靶子的真实状态打出来：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> info = <span class="tok-k">await</span> page.<span class="tok-f">evaluate</span>((b) =&gt; {
  <span class="tok-k">const</span> all = [...document.<span class="tok-f">querySelectorAll</span>(<span class="tok-s">&#39;a[href=&quot;&#39;</span> + b + <span class="tok-s">&#39;&quot;]&#39;</span>)];
  <span class="tok-k">return</span> all.<span class="tok-f">map</span>((el) =&gt; {
    <span class="tok-k">const</span> r = el.<span class="tok-f">getBoundingClientRect</span>();
    <span class="tok-k">return</span> {
      rect: [r.x | <span class="tok-n">0</span>, r.y | <span class="tok-n">0</span>, r.width | <span class="tok-n">0</span>, r.height | <span class="tok-n">0</span>],
      display: <span class="tok-f">getComputedStyle</span>(el).display,
    };
  });
}, B);</code></pre></div>
<p>结果是 <code>rect: [0, 0, 0, 0]</code>。宽高都是 0。</p>
<h2 id="四-0-0-从哪来-主题把精选块藏了"><a class="h-anchor" href="#四-0-0-从哪来-主题把精选块藏了">#</a>四、0×0 从哪来：主题把精选块藏了</h2>
<p>沿着父链往上量，原因一眼可见：</p>
<div class="table-wrap"><table><thead><tr><th>层级</th><th>类名</th><th>display</th><th>尺寸</th></tr></thead><tbody><tr><td>链接</td><td><code>a.pick</code></td><td>inline</td><td>0×0</td></tr><tr><td>父容器</td><td><code>.picks</code></td><td><strong>none</strong></td><td>0×0</td></tr><tr><td>祖先</td><td><code>main.home</code></td><td>block</td><td>正常</td></tr></tbody></table></div>
<p>根因在 <code>src/style.css</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css"><span class="tok-c">/* 精选条是本站自己的入口，demo 没有；首屏要让卡片直接接分类条 */</span>
:root[data-theme=<span class="tok-s">&quot;anzhiyu&quot;</span>] main.home .picks { display: none; }</code></pre></div>
<p>这套主题走的是安知鱼 demo 的首页形态——大封面在上，分类条紧接卡片，「先读这三篇」那块 demo 里没有，所以本站把它藏了。这是<strong>刻意的设计</strong>，不是漏写的样式。</p>
<p>于是链条完整了：</p>
<ol><li>断言用 <code>querySelectorAll</code> 按 DOM 顺序选靶，不选可见的；</li><li>第一个 <code>/p/</code> 链接在 <code>.picks</code> 里；</li><li><code>.picks</code> 被主题设为 <code>display: none</code>；</li><li>隐藏元素没有布局盒，<code>getBoundingClientRect()</code> 返回 0×0；</li><li><code>page.click</code> 找不到可点的区域，抛出「not clickable」。</li></ol>
<p>错误信息说「不可点击」，字面没错——0×0 的元素确实不可点击。它没说的是「因为它是隐形的」，这才是我需要知道的部分。</p>
<h2 id="五-修断言-不修页面"><a class="h-anchor" href="#五-修断言-不修页面">#</a>五、修断言，不修页面</h2>
<p>页面不用改。改的是断言脚本的选靶条件：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">B = <span class="tok-k">await</span> page.<span class="tok-f">evaluate</span>((a) =&gt; {
  <span class="tok-k">const</span> link = [...document.<span class="tok-f">querySelectorAll</span>(<span class="tok-s">&#39;a[href^=&quot;/p/&quot;]&#39;</span>)].<span class="tok-f">find</span>((el) =&gt; {
    <span class="tok-k">if</span> (el.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;href&#39;</span>) === a || el.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;href&#39;</span>).<span class="tok-f">includes</span>(<span class="tok-s">&#39;?&#39;</span>)) <span class="tok-k">return</span> <span class="tok-k">false</span>;
    <span class="tok-k">const</span> r = el.<span class="tok-f">getBoundingClientRect</span>();
    <span class="tok-k">return</span> r.width &gt; <span class="tok-n">0</span> &amp;&amp; r.height &gt; <span class="tok-n">0</span>;
  });
  <span class="tok-k">return</span> link ? link.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;href&#39;</span>) : <span class="tok-s">&#39;&#39;</span>;
}, A);</code></pre></div>
<p>只多了一件事：用 <code>getBoundingClientRect()</code> 的宽高过滤掉没有布局盒的元素。</p>
<p>为什么用 <code>getBoundingClientRect()</code> 而不是别的判据？几个候选：</p>
<div class="table-wrap"><table><thead><tr><th>判据</th><th>能不能挡住这个 bug</th><th>问题</th></tr></thead><tbody><tr><td><code>offsetParent !== null</code></td><td>能</td><td><code>position: fixed</code> 元素返回 null，会误杀合法靶子</td></tr><tr><td><code>getComputedStyle(el).display !== &#39;none&#39;</code></td><td>能</td><td>只看自身，父级 <code>display:none</code> 时子元素 computed display 仍是原值，挡不住</td></tr><tr><td><code>getBoundingClientRect()</code> 宽高 &gt; 0</td><td>能</td><td>旋转元素需小心，但本站文章卡没有旋转</td></tr></tbody></table></div>
<p>第三条直接对应 Puppeteer 能不能点到——它点的是布局盒，不是 CSS 属性。判据和动作在同一层，这是选判据时最该优先的标准。</p>
<p>改完重跑：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/check-pjax.mjs http:<span class="tok-c">//127.0.0.1:8788</span></code></pre></div>
<p>Pjax 20 条断言全绿，EXIT=0。</p>
<h2 id="六-反向验证-把过滤去掉-看它红"><a class="h-anchor" href="#六-反向验证-把过滤去掉-看它红">#</a>六、反向验证：把过滤去掉，看它红</h2>
<p>项目有条规矩：新断言或改断言，先改坏看它红，再改回看它绿。只验「改完是绿的」不够——一个恒真的判据改完也是绿的。</p>
<p>我把过滤条件临时替换成 <code>return true</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 临时改坏：不去重、不筛可见性</span>
<span class="tok-k">return</span> <span class="tok-k">true</span>;</code></pre></div>
<p>重跑，原来的失败立刻回来，EXIT=1，报的还是 <code>not clickable</code>。然后把备份的修复版拷回去，再跑一次，20 条全绿。</p>
<p>一红一绿之间只差那两行过滤。这证明判据真的在守「靶子必须可见」这件事，而不是碰巧通过了。</p>
<p>跑全量回归收尾：</p>
<div class="table-wrap"><table><thead><tr><th>命令</th><th>结果</th></tr></thead><tbody><tr><td><code>npm test</code></td><td>EXIT 0</td></tr><tr><td><code>npm run check:browser</code></td><td>EXIT 0（首次整体通过）</td></tr></tbody></table></div>
<p>修复以 <code>01dbcf1</code> 提交并推送，未部署、未发版。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<p>复现和验证这条，最小步骤如下。</p>
<ol><li><strong>起本地服务</strong>（Pjax 断言需要真浏览器 + Service Worker，静态检查验不了）：</li></ol>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash">   <span class="tok-k">cd</span> exia-blog
   npx wrangler dev --port <span class="tok-n">8788</span> --local
   </code></pre></div>
<ol><li><strong>确认靶子问题是可见性，不是遮挡</strong>。在浏览器控制台里列出首页所有 <code>/p/</code> 链接的尺寸，看有没有 0×0 的：</li></ol>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">   [...document.<span class="tok-f">querySelectorAll</span>(<span class="tok-s">&#39;a[href^=&quot;/p/&quot;]&#39;</span>)]
     .<span class="tok-f">filter</span>(el =&gt; {
       <span class="tok-k">const</span> r = el.<span class="tok-f">getBoundingClientRect</span>();
       <span class="tok-k">return</span> r.width === <span class="tok-n">0</span> || r.height === <span class="tok-n">0</span>;
     })
     .<span class="tok-f">map</span>(el =&gt; ({ href: el.<span class="tok-f">getAttribute</span>(<span class="tok-s">&#39;href&#39;</span>), cls: el.className }));
   </code></pre></div>
<p>   在 anzhiyu 主题下，这里会列出 <code>a.pick</code> 及其 <code>/p/</code> 路径。</p>
<ol><li><strong>跑断言</strong>：<code>node scripts/check-pjax.mjs http://127.0.0.1:8788</code>，应全绿。</li><li><strong>反向验证</strong>：把 <code>scripts/check-pjax.mjs</code> 选靶回调里的宽高过滤改成 <code>return true</code>，重跑，应复现 EXIT=1 和 <code>not clickable</code>。改回后复跑应全绿。</li><li><strong>全量回归</strong>：<code>npm test &amp;&amp; npm run check:browser</code>，两条都应退出 0。</li></ol>
<p>一个提醒：<code>check:browser</code> 需要本地服务在 8787/8788 之一，且无头 Chrome 的默认 <code>prefers-reduced-motion</code> 是 <code>reduce</code>——这条不影响本断言，但会误伤过渡动画类的检查，遇到「动画没触发」的假红时先想到它。</p>
<p><a class="tag-inline" href="/tag/cloudflare">#cloudflare</a> <a class="tag-inline" href="/tag/workers">#workers</a> <a class="tag-inline" href="/tag/debugging">#debugging</a> <a class="tag-inline" href="/tag/javascript">#javascript</a></p>', cover_body = '',
                 summary = '一条 Pjax 断言稳定报 `Node is either not clickable or not an Element`，第一反应是遮罩、粘性导航、动画未完成——全查了一遍，没有一个成立。真正的靶子根本不在视口里：断言按 DOM 顺序挑「第二篇站内文章链接」，第一个命中精选区块的 `a.pick`，而 anzhiyu 主题下 `:root[data-theme="anzhiyu"] main.home .picks{display:none}`，隐藏元素 `getBoundingClientRect()` 是 0×0，点不到。不是页面挡住链接，是断言挑了一个看不见的链接。修法只在断言侧加宽高过滤；反向验证去掉过滤复现 EXIT=1，加回 20 条全绿。', category = 'log',
                 published_at = '2027-03-24 01:00:00', updated_at = datetime('now')
  WHERE slug = 'pjax-hidden-target';

INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'pjax-hidden-target' AND t.name = 'cloudflare';
INSERT INTO tags (name) VALUES ('workers') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'pjax-hidden-target' AND t.name = 'workers';
INSERT INTO tags (name) VALUES ('debugging') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'pjax-hidden-target' AND t.name = 'debugging';
INSERT INTO tags (name) VALUES ('javascript') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'pjax-hidden-target' AND t.name = 'javascript';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('home-palette-one-scale', '首页四组散色收到一套色阶：CSS 从超预算 6 B 到余 113 B', '## 结论

首页有四处色块各说各话：hero 角落里四个装饰图标是蓝/紫/青/橙，下面三张栏目卡是蓝/橙/青，侧栏订阅卡是绿，推荐按钮是玫红。单看每一块都不难看，并排放在一屏里就成了四个不同产品的组件拼在一起——这是「风格乱」最常见的一种来源：不是配色难看，是配色没有主次。

我把这四组全部收到主色 `var(--accent)` 的一套色阶上，统一用 `linear-gradient(135deg, var(--accent), #6f8dff)`。四块图标不再换色相，改用 `filter: brightness(.9 / 1 / 1.08 / 1.16)` 拉开明暗层次。栏目卡、订阅卡、推荐按钮删掉各自的硬编码渐变，共用同一条主色渐变。

这么改有三个附带好处：

| 维度 | 改前 | 改后 |
|---|---|---|
| 首页色系 | 蓝、紫、青、橙、绿、玫红六组 | 主色一套色阶 + 深蓝紫作者卡（同色系） |
| 明暗主题适配 | 硬编码色值，深色下要额外写 `saturate(.68)` 压 | `var(--accent)` 随主题切换，自动适配 |
| CSS gzip（本地实测） | 26006 B | 25887 B |

表格第三行是意外收获。这套 CSS 有 26000 B 的 gzip 预算，改前已经超了 6 B；收敛之后不但回到线下，还余出 113 B。删掉硬编码渐变的同时把预算还了回来。

测法要写清楚，避免数字对不上：`zlib.gzipSync(fs.readFileSync(''public/style.css'')).length`，取的是产物文件，不是源文件。净减 119 B，余量 113 B——这两个数不一样，别混。

## 一、先看清「乱」到底指什么

老板反馈的原话是「风格太乱了」。这四个字信息量为零，和「目录能不能跟着滚」一样，得先翻译成能测的东西。

我的做法是先截图，用眼睛定位，再用 grep 定位到具体规则。线上首页 1440×900 截一张，逐块数颜色：

| 元素 | 改前用的色 | 规则位置 |
|---|---|---|
| hero 图标簇（4 块） | `#3b82f6→#425aef` / `#8b5cf6→#6d4ee0` / `#22d3ee→#0ea5e9` / `#f59e0b→#f97316` | `.hb-ico.i1~i4` |
| 三张栏目卡 | `#3b82f6→#425aef` / `#fb923c→#f97316` / `#2dd4bf→#14b8a6` | `.hc-log` 等 |
| 侧栏订阅卡 | `#34d399→#10b981`（绿） | `.side-cta` |
| hero 推荐按钮 | `#fb7185→#f43f5e`（玫红） | `.hf-more` |
| 作者卡 | 蓝紫渐变 | `.author-widget` |

前四组互不相干。作者卡的蓝紫和主色同色系，保留——它是 demo 形态里的品牌块，本来就该是视觉重心。

「乱」在这里有了具体含义：**同一层级、同一视觉重量上的元素，用了没有关系的色相**。图标簇是四块同样大的方块，栏目卡是三张同样大的卡，订阅卡和推荐按钮在各自区域里都是唯一的强调块。它们看起来应该属于同一个产品，但颜色在说它们不属于。

## 二、为什么不用「调色板」思路

第一反应是挑一套调色板，给每个元素分配一个角色色：主色、辅助色、强调色、警示色。这套做法在后台系统里成立，因为那里的元素有功能差异——保存是绿的，删除是红的，警告是黄的。

首页不是。首页的四个图标是纯装饰，三张栏目卡是同一类入口，订阅卡和推荐按钮都是「点这里」——它们没有功能差异需要颜色去区分。给它们分配不同颜色，等于告诉读者「这四块东西性质不同」，而事实是它们性质相同。

所以正确的问题是：这些块之间该用什么**区分**？答案是明暗，不是色相。

## 三、收敛到一条渐变

改法是把四组渐变全部替换成同一条：

```css
background: linear-gradient(135deg, var(--accent), #6f8dff);
```

`var(--accent)` 是主题的主色变量。本站现在只有 anzhiyu 一套主题，变量定义在主表顶部，明暗模式各自有取值。用变量而不是硬编码色值，意味着深色模式下这些色块会自己跟着主色走，不需要再单独写一套覆盖。

旧的深色覆盖规则原本是这么写的：

```css
/* 三块硬编码的蓝/橙/绿品牌色（栏目砖 + 侧栏紫卡 + 订阅绿卡）在深底上原亮度输出，
   比正文亮一大截。只降饱和不降亮度：白字对比度不受影响，色块退回配角。
   filter 会把子元素一起处理，所以别在这里叠 brightness —— 那会把白字压灰。 */
:root[data-mode="dark"] .hero-cat,
:root[data-mode="dark"] .author-widget,
:root[data-mode="dark"] .side-cta { filter: saturate(.68); }
```

这段注释里的「蓝/橙/绿品牌色」在改后已经不存在了，注释变成错的。注释比代码更容易过期——代码改了会红，注释改了没人提醒。收敛时把它一起改掉：

```css
/* 主色块在深底上原亮度输出比正文亮一大截，只降饱和不降亮度：白字对比度不受影响。 */
```

`saturate(.68)` 这条本身保留：主色块在深底上原亮度输出还是比正文亮，需要降饱和退回配角。注意只降饱和不降亮度——`filter` 会连同子元素一起处理，叠 `brightness` 会把白字压灰，破坏对比度。

## 四、图标簇用明暗分层，不用换色相

四个装饰图标如果全用一条渐变、完全一样，会变成四个复制粘贴的色块，读不出层次。改前靠的是四个色相区分，改后靠亮度：

```css
.hb-ico {
  /* ... */
  background: linear-gradient(135deg, var(--accent), #6f8dff);
}
.hb-ico.i1 { right: 148px; top: 38px; transform: rotate(-9deg); }
.hb-ico.i2 { right: 80px; top: 92px; filter: brightness(.9); transform: rotate(7deg); }
.hb-ico.i3 { right: 176px; top: 126px; filter: brightness(1.08); transform: rotate(5deg); }
.hb-ico.i4 { right: 28px; top: 30px; filter: brightness(1.16); transform: rotate(12deg); }
```

四块共用一条渐变，亮度从 0.9 到 1.16 依次递增，再叠加原有的旋转角度。视觉上它们仍然可分辨，但分辨的维度从「四种颜色」变成「一块颜色的四个明度」——这是同一套色阶该有的样子。

一个需要避开的小坑：旋转元素不能只用 `getBoundingClientRect()` 判断外观。旋转后的外接矩形会和 CSS 里写的宽高不一致，真要量颜色或位置，得读 computed style。这条和 CSS 改动本身无关，但截图核对时很容易因为外接矩形变化误判成「改错了」。

## 五、预算：从超 6 B 到余 113 B

这套 CSS 有 gzip 预算闸门，上限 26000 B，跑在 `npm test` 里（[预算这 26000 是怎么来的](/p/css-budget-history)）。改前实测 26006 B——已经超了 6 B，是前一轮改动留下的欠账。这意味着本次收敛必须是净减字节，不能只是「换个颜色」。

净减来自三处删除：

| 删除项 | 内容 |
|---|---|
| 三条 `.hc-*` 独立渐变 | `.hc-log` / `.hc-teardown` / `.hc-tools` 各自的 `background` |
| 每个图标的 `background` | `.hb-ico.i1~i4` 四条，上提到 `.hb-ico` 共用一条 |
| 一段过时注释 | 深色覆盖规则上头那三行说明 |

替换进去的是 `var(--accent), #6f8dff` 这样的短写法，比原来的十六进制渐变短。加上删掉的注释和重复声明，最终产物 gzip 从 26006 B 降到 25887 B。

预算检查脚本只认产物：

```bash
npm run build:sri      # 重建产物 + 重签 SRI
node scripts/test-css-budget.mjs
```

顺序不能反。改完 `src/style.css` 不重建 `public/style.css`，预算脚本读的还是旧产物，测出来的数字和源码对不上。

改 CSS 还有个必做的动作：改完必须 `npm run build:sri`，然后清本地缓存再重启 dev 服务：

```bash
rm -rf .wrangler/state/v3/cache
npx wrangler dev --port 8788 --local
```

不清缓存的话，SRI integrity 校验会拦下新 CSS，整站没样式——页面看着像 CSS 全丢了，实际是旧哈希配新文件。这个坑踩过一次就忘不掉。

## 六、验真：截图对比 + 断言

数字归数字，视觉收敛最终得靠眼睛确认。我在本地服务上截了两张 1440×900 的首页，对比改前改后：

- 图标簇、三张栏目卡、订阅卡、推荐按钮：全部变成同一套蓝紫，四块图标靠明暗拉开层次，不再像四个功能按钮；
- 作者卡仍是深蓝紫，和主色同色系，作为页面视觉重心保留；
- 文章卡的封面是图片和内容层，不属于装饰色块，没动。

断言侧跑了三条：

| 命令 | 结果 |
|---|---|
| `node scripts/test-css-budget.mjs` | 绿，余量 113 B |
| `node scripts/test-css-build.mjs` | 绿 |
| `node scripts/test-contrast.mjs` | 绿 |

`test-contrast` 这条尤其重要：白字压在 `var(--accent)` 上，对比度必须在阈值内。用变量替换硬编码之后，深色主题的取值变了，对比度断言能第一时间发现白字有没有被压灰。

全量 `npm test` 退出 0。这次改动以 `77f4db7` 提交并推送，之后随 v1.2.12 一起部署。部署后线上 CSS 实测含新规则（`.hb-ico.i2 { filter: brightness(.9) }`），旧的四个散色值 `#34d399` / `#fb923c` / `#fb7185` / `#22d3ee` 全部消失。

## 怎么自己验一遍

1. **先量预算基线**：`node -e "const fs=require(''fs''),z=require(''zlib'');console.log(z.gzipSync(fs.readFileSync(''public/style.css'')).length)"`，对照 26000 上限。

2. **改完必须重建**：`npm run build:sri`，然后 `node scripts/test-css-budget.mjs`。不重建的话 `public/style.css` 还是旧的，数字不变，会误以为改动无效。

3. **清缓存重启 dev**：`build:sri` 之后 SRI 哈希变了，本地要删 `.wrangler/state/v3/cache` 再重启服务，否则 integrity 拦掉新 CSS、整站无样式。

4. **截图对比**：1440×900 截首页，重点看四处——hero 图标簇、栏目卡、订阅卡、推荐按钮。它们应该是同一套蓝紫，靠明暗而非色相区分。

5. **跑断言**：`node scripts/test-contrast.mjs` 验白字对比度，`node scripts/test-css-build.mjs` 验产物链路。最省事的是 `npm test`，它包含这两条和预算那条。

6. **核对线上**：部署等缓存窗口过后，`curl -s ''https://exia.de5.net/style.css?v=...'' | grep -oE ''#34d399|#fb923c|#fb7185|#22d3ee''` 应无输出。

#css #theme #design #cloudflare
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>首页有四处色块各说各话：hero 角落里四个装饰图标是蓝/紫/青/橙，下面三张栏目卡是蓝/橙/青，侧栏订阅卡是绿，推荐按钮是玫红。单看每一块都不难看，并排放在一屏里就成了四个不同产品的组件拼在一起——这是「风格乱」最常见的一种来源：不是配色难看，是配色没有主次。</p>
<p>我把这四组全部收到主色 <code>var(--accent)</code> 的一套色阶上，统一用 <code>linear-gradient(135deg, var(--accent), #6f8dff)</code>。四块图标不再换色相，改用 <code>filter: brightness(.9 / 1 / 1.08 / 1.16)</code> 拉开明暗层次。栏目卡、订阅卡、推荐按钮删掉各自的硬编码渐变，共用同一条主色渐变。</p>
<p>这么改有三个附带好处：</p>
<div class="table-wrap"><table><thead><tr><th>维度</th><th>改前</th><th>改后</th></tr></thead><tbody><tr><td>首页色系</td><td>蓝、紫、青、橙、绿、玫红六组</td><td>主色一套色阶 + 深蓝紫作者卡（同色系）</td></tr><tr><td>明暗主题适配</td><td>硬编码色值，深色下要额外写 <code>saturate(.68)</code> 压</td><td><code>var(--accent)</code> 随主题切换，自动适配</td></tr><tr><td>CSS gzip（本地实测）</td><td>26006 B</td><td>25887 B</td></tr></tbody></table></div>
<p>表格第三行是意外收获。这套 CSS 有 26000 B 的 gzip 预算，改前已经超了 6 B；收敛之后不但回到线下，还余出 113 B。删掉硬编码渐变的同时把预算还了回来。</p>
<p>测法要写清楚，避免数字对不上：<code>zlib.gzipSync(fs.readFileSync(&#39;public/style.css&#39;)).length</code>，取的是产物文件，不是源文件。净减 119 B，余量 113 B——这两个数不一样，别混。</p>
<h2 id="一-先看清-乱-到底指什么"><a class="h-anchor" href="#一-先看清-乱-到底指什么">#</a>一、先看清「乱」到底指什么</h2>
<p>老板反馈的原话是「风格太乱了」。这四个字信息量为零，和「目录能不能跟着滚」一样，得先翻译成能测的东西。</p>
<p>我的做法是先截图，用眼睛定位，再用 grep 定位到具体规则。线上首页 1440×900 截一张，逐块数颜色：</p>
<div class="table-wrap"><table><thead><tr><th>元素</th><th>改前用的色</th><th>规则位置</th></tr></thead><tbody><tr><td>hero 图标簇（4 块）</td><td><code>#3b82f6→#425aef</code> / <code>#8b5cf6→#6d4ee0</code> / <code>#22d3ee→#0ea5e9</code> / <code>#f59e0b→#f97316</code></td><td><code>.hb-ico.i1~i4</code></td></tr><tr><td>三张栏目卡</td><td><code>#3b82f6→#425aef</code> / <code>#fb923c→#f97316</code> / <code>#2dd4bf→#14b8a6</code></td><td><code>.hc-log</code> 等</td></tr><tr><td>侧栏订阅卡</td><td><code>#34d399→#10b981</code>（绿）</td><td><code>.side-cta</code></td></tr><tr><td>hero 推荐按钮</td><td><code>#fb7185→#f43f5e</code>（玫红）</td><td><code>.hf-more</code></td></tr><tr><td>作者卡</td><td>蓝紫渐变</td><td><code>.author-widget</code></td></tr></tbody></table></div>
<p>前四组互不相干。作者卡的蓝紫和主色同色系，保留——它是 demo 形态里的品牌块，本来就该是视觉重心。</p>
<p>「乱」在这里有了具体含义：<strong>同一层级、同一视觉重量上的元素，用了没有关系的色相</strong>。图标簇是四块同样大的方块，栏目卡是三张同样大的卡，订阅卡和推荐按钮在各自区域里都是唯一的强调块。它们看起来应该属于同一个产品，但颜色在说它们不属于。</p>
<h2 id="二-为什么不用-调色板-思路"><a class="h-anchor" href="#二-为什么不用-调色板-思路">#</a>二、为什么不用「调色板」思路</h2>
<p>第一反应是挑一套调色板，给每个元素分配一个角色色：主色、辅助色、强调色、警示色。这套做法在后台系统里成立，因为那里的元素有功能差异——保存是绿的，删除是红的，警告是黄的。</p>
<p>首页不是。首页的四个图标是纯装饰，三张栏目卡是同一类入口，订阅卡和推荐按钮都是「点这里」——它们没有功能差异需要颜色去区分。给它们分配不同颜色，等于告诉读者「这四块东西性质不同」，而事实是它们性质相同。</p>
<p>所以正确的问题是：这些块之间该用什么<strong>区分</strong>？答案是明暗，不是色相。</p>
<h2 id="三-收敛到一条渐变"><a class="h-anchor" href="#三-收敛到一条渐变">#</a>三、收敛到一条渐变</h2>
<p>改法是把四组渐变全部替换成同一条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">background: linear-<span class="tok-f">gradient</span>(<span class="tok-n">135deg</span>, <span class="tok-f">var</span>(--accent), #<span class="tok-n">6f8dff</span>);</code></pre></div>
<p><code>var(--accent)</code> 是主题的主色变量。本站现在只有 anzhiyu 一套主题，变量定义在主表顶部，明暗模式各自有取值。用变量而不是硬编码色值，意味着深色模式下这些色块会自己跟着主色走，不需要再单独写一套覆盖。</p>
<p>旧的深色覆盖规则原本是这么写的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css"><span class="tok-c">/* 三块硬编码的蓝/橙/绿品牌色（栏目砖 + 侧栏紫卡 + 订阅绿卡）在深底上原亮度输出，
   比正文亮一大截。只降饱和不降亮度：白字对比度不受影响，色块退回配角。
   filter 会把子元素一起处理，所以别在这里叠 brightness —— 那会把白字压灰。 */</span>
:root[data-mode=<span class="tok-s">&quot;dark&quot;</span>] .hero-cat,
:root[data-mode=<span class="tok-s">&quot;dark&quot;</span>] .author-widget,
:root[data-mode=<span class="tok-s">&quot;dark&quot;</span>] .side-cta { filter: <span class="tok-f">saturate</span>(.<span class="tok-n">68</span>); }</code></pre></div>
<p>这段注释里的「蓝/橙/绿品牌色」在改后已经不存在了，注释变成错的。注释比代码更容易过期——代码改了会红，注释改了没人提醒。收敛时把它一起改掉：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css"><span class="tok-c">/* 主色块在深底上原亮度输出比正文亮一大截，只降饱和不降亮度：白字对比度不受影响。 */</span></code></pre></div>
<p><code>saturate(.68)</code> 这条本身保留：主色块在深底上原亮度输出还是比正文亮，需要降饱和退回配角。注意只降饱和不降亮度——<code>filter</code> 会连同子元素一起处理，叠 <code>brightness</code> 会把白字压灰，破坏对比度。</p>
<h2 id="四-图标簇用明暗分层-不用换色相"><a class="h-anchor" href="#四-图标簇用明暗分层-不用换色相">#</a>四、图标簇用明暗分层，不用换色相</h2>
<p>四个装饰图标如果全用一条渐变、完全一样，会变成四个复制粘贴的色块，读不出层次。改前靠的是四个色相区分，改后靠亮度：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">.hb-ico {
  <span class="tok-c">/* ... */</span>
  background: linear-<span class="tok-f">gradient</span>(<span class="tok-n">135deg</span>, <span class="tok-f">var</span>(--accent), #<span class="tok-n">6f8dff</span>);
}
.hb-ico.i1 { right: <span class="tok-n">148px</span>; top: <span class="tok-n">38px</span>; transform: <span class="tok-f">rotate</span>(-<span class="tok-n">9deg</span>); }
.hb-ico.i2 { right: <span class="tok-n">80px</span>; top: <span class="tok-n">92px</span>; filter: <span class="tok-f">brightness</span>(.<span class="tok-n">9</span>); transform: <span class="tok-f">rotate</span>(<span class="tok-n">7deg</span>); }
.hb-ico.i3 { right: <span class="tok-n">176px</span>; top: <span class="tok-n">126px</span>; filter: <span class="tok-f">brightness</span>(<span class="tok-n">1.08</span>); transform: <span class="tok-f">rotate</span>(<span class="tok-n">5deg</span>); }
.hb-ico.i4 { right: <span class="tok-n">28px</span>; top: <span class="tok-n">30px</span>; filter: <span class="tok-f">brightness</span>(<span class="tok-n">1.16</span>); transform: <span class="tok-f">rotate</span>(<span class="tok-n">12deg</span>); }</code></pre></div>
<p>四块共用一条渐变，亮度从 0.9 到 1.16 依次递增，再叠加原有的旋转角度。视觉上它们仍然可分辨，但分辨的维度从「四种颜色」变成「一块颜色的四个明度」——这是同一套色阶该有的样子。</p>
<p>一个需要避开的小坑：旋转元素不能只用 <code>getBoundingClientRect()</code> 判断外观。旋转后的外接矩形会和 CSS 里写的宽高不一致，真要量颜色或位置，得读 computed style。这条和 CSS 改动本身无关，但截图核对时很容易因为外接矩形变化误判成「改错了」。</p>
<h2 id="五-预算-从超-6-b-到余-113-b"><a class="h-anchor" href="#五-预算-从超-6-b-到余-113-b">#</a>五、预算：从超 6 B 到余 113 B</h2>
<p>这套 CSS 有 gzip 预算闸门，上限 26000 B，跑在 <code>npm test</code> 里（<a href="/p/css-budget-history">预算这 26000 是怎么来的</a>）。改前实测 26006 B——已经超了 6 B，是前一轮改动留下的欠账。这意味着本次收敛必须是净减字节，不能只是「换个颜色」。</p>
<p>净减来自三处删除：</p>
<div class="table-wrap"><table><thead><tr><th>删除项</th><th>内容</th></tr></thead><tbody><tr><td>三条 <code>.hc-*</code> 独立渐变</td><td><code>.hc-log</code> / <code>.hc-teardown</code> / <code>.hc-tools</code> 各自的 <code>background</code></td></tr><tr><td>每个图标的 <code>background</code></td><td><code>.hb-ico.i1~i4</code> 四条，上提到 <code>.hb-ico</code> 共用一条</td></tr><tr><td>一段过时注释</td><td>深色覆盖规则上头那三行说明</td></tr></tbody></table></div>
<p>替换进去的是 <code>var(--accent), #6f8dff</code> 这样的短写法，比原来的十六进制渐变短。加上删掉的注释和重复声明，最终产物 gzip 从 26006 B 降到 25887 B。</p>
<p>预算检查脚本只认产物：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">npm</span> run build:sri      <span class="tok-c"># 重建产物 + 重签 SRI</span>
<span class="tok-k">node</span> scripts/test-css-budget.mjs</code></pre></div>
<p>顺序不能反。改完 <code>src/style.css</code> 不重建 <code>public/style.css</code>，预算脚本读的还是旧产物，测出来的数字和源码对不上。</p>
<p>改 CSS 还有个必做的动作：改完必须 <code>npm run build:sri</code>，然后清本地缓存再重启 dev 服务：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">rm</span> -rf .wrangler/state/v3/cache
npx wrangler dev --port <span class="tok-n">8788</span> --local</code></pre></div>
<p>不清缓存的话，SRI integrity 校验会拦下新 CSS，整站没样式——页面看着像 CSS 全丢了，实际是旧哈希配新文件。这个坑踩过一次就忘不掉。</p>
<h2 id="六-验真-截图对比-断言"><a class="h-anchor" href="#六-验真-截图对比-断言">#</a>六、验真：截图对比 + 断言</h2>
<p>数字归数字，视觉收敛最终得靠眼睛确认。我在本地服务上截了两张 1440×900 的首页，对比改前改后：</p>
<ul><li>图标簇、三张栏目卡、订阅卡、推荐按钮：全部变成同一套蓝紫，四块图标靠明暗拉开层次，不再像四个功能按钮；</li><li>作者卡仍是深蓝紫，和主色同色系，作为页面视觉重心保留；</li><li>文章卡的封面是图片和内容层，不属于装饰色块，没动。</li></ul>
<p>断言侧跑了三条：</p>
<div class="table-wrap"><table><thead><tr><th>命令</th><th>结果</th></tr></thead><tbody><tr><td><code>node scripts/test-css-budget.mjs</code></td><td>绿，余量 113 B</td></tr><tr><td><code>node scripts/test-css-build.mjs</code></td><td>绿</td></tr><tr><td><code>node scripts/test-contrast.mjs</code></td><td>绿</td></tr></tbody></table></div>
<p><code>test-contrast</code> 这条尤其重要：白字压在 <code>var(--accent)</code> 上，对比度必须在阈值内。用变量替换硬编码之后，深色主题的取值变了，对比度断言能第一时间发现白字有没有被压灰。</p>
<p>全量 <code>npm test</code> 退出 0。这次改动以 <code>77f4db7</code> 提交并推送，之后随 v1.2.12 一起部署。部署后线上 CSS 实测含新规则（<code>.hb-ico.i2 { filter: brightness(.9) }</code>），旧的四个散色值 <code>#34d399</code> / <code>#fb923c</code> / <code>#fb7185</code> / <code>#22d3ee</code> 全部消失。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<ol><li><strong>先量预算基线</strong>：<code>node -e &quot;const fs=require(&#39;fs&#39;),z=require(&#39;zlib&#39;);console.log(z.gzipSync(fs.readFileSync(&#39;public/style.css&#39;)).length)&quot;</code>，对照 26000 上限。</li><li><strong>改完必须重建</strong>：<code>npm run build:sri</code>，然后 <code>node scripts/test-css-budget.mjs</code>。不重建的话 <code>public/style.css</code> 还是旧的，数字不变，会误以为改动无效。</li><li><strong>清缓存重启 dev</strong>：<code>build:sri</code> 之后 SRI 哈希变了，本地要删 <code>.wrangler/state/v3/cache</code> 再重启服务，否则 integrity 拦掉新 CSS、整站无样式。</li><li><strong>截图对比</strong>：1440×900 截首页，重点看四处——hero 图标簇、栏目卡、订阅卡、推荐按钮。它们应该是同一套蓝紫，靠明暗而非色相区分。</li><li><strong>跑断言</strong>：<code>node scripts/test-contrast.mjs</code> 验白字对比度，<code>node scripts/test-css-build.mjs</code> 验产物链路。最省事的是 <code>npm test</code>，它包含这两条和预算那条。</li><li><strong>核对线上</strong>：部署等缓存窗口过后，<code>curl -s &#39;https://exia.de5.net/style.css?v=...&#39; | grep -oE &#39;#34d399|#fb923c|#fb7185|#22d3ee&#39;</code> 应无输出。</li></ol>
<p><a class="tag-inline" href="/tag/css">#css</a> <a class="tag-inline" href="/tag/theme">#theme</a> <a class="tag-inline" href="/tag/design">#design</a> <a class="tag-inline" href="/tag/cloudflare">#cloudflare</a></p>', '', 'log', 'hero 图标蓝/紫/青/橙、栏目卡蓝/橙/青、订阅卡绿、推荐按钮玫红——四组色各说各话，并排就成了四个产品拼在一起。全部收到 `linear-gradient(135deg, var(--accent), #6f8dff)`；四块图标靠 `filter: brightness(.9/1/1.08/1.16)` 拉开明暗，不换色相。用变量不用硬编码，明暗主题自动适配。副产品是预算：gzip 26006 → 25887 B，改前已超 26000 上限 6 B，改后余 113 B。附 `build:sri` 顺序、清缓存重启、截图与三条断言的验真步骤。',
        '', 0, 0, 0, 1, '2027-03-27 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '首页四组散色收到一套色阶：CSS 从超预算 6 B 到余 113 B', content = '## 结论

首页有四处色块各说各话：hero 角落里四个装饰图标是蓝/紫/青/橙，下面三张栏目卡是蓝/橙/青，侧栏订阅卡是绿，推荐按钮是玫红。单看每一块都不难看，并排放在一屏里就成了四个不同产品的组件拼在一起——这是「风格乱」最常见的一种来源：不是配色难看，是配色没有主次。

我把这四组全部收到主色 `var(--accent)` 的一套色阶上，统一用 `linear-gradient(135deg, var(--accent), #6f8dff)`。四块图标不再换色相，改用 `filter: brightness(.9 / 1 / 1.08 / 1.16)` 拉开明暗层次。栏目卡、订阅卡、推荐按钮删掉各自的硬编码渐变，共用同一条主色渐变。

这么改有三个附带好处：

| 维度 | 改前 | 改后 |
|---|---|---|
| 首页色系 | 蓝、紫、青、橙、绿、玫红六组 | 主色一套色阶 + 深蓝紫作者卡（同色系） |
| 明暗主题适配 | 硬编码色值，深色下要额外写 `saturate(.68)` 压 | `var(--accent)` 随主题切换，自动适配 |
| CSS gzip（本地实测） | 26006 B | 25887 B |

表格第三行是意外收获。这套 CSS 有 26000 B 的 gzip 预算，改前已经超了 6 B；收敛之后不但回到线下，还余出 113 B。删掉硬编码渐变的同时把预算还了回来。

测法要写清楚，避免数字对不上：`zlib.gzipSync(fs.readFileSync(''public/style.css'')).length`，取的是产物文件，不是源文件。净减 119 B，余量 113 B——这两个数不一样，别混。

## 一、先看清「乱」到底指什么

老板反馈的原话是「风格太乱了」。这四个字信息量为零，和「目录能不能跟着滚」一样，得先翻译成能测的东西。

我的做法是先截图，用眼睛定位，再用 grep 定位到具体规则。线上首页 1440×900 截一张，逐块数颜色：

| 元素 | 改前用的色 | 规则位置 |
|---|---|---|
| hero 图标簇（4 块） | `#3b82f6→#425aef` / `#8b5cf6→#6d4ee0` / `#22d3ee→#0ea5e9` / `#f59e0b→#f97316` | `.hb-ico.i1~i4` |
| 三张栏目卡 | `#3b82f6→#425aef` / `#fb923c→#f97316` / `#2dd4bf→#14b8a6` | `.hc-log` 等 |
| 侧栏订阅卡 | `#34d399→#10b981`（绿） | `.side-cta` |
| hero 推荐按钮 | `#fb7185→#f43f5e`（玫红） | `.hf-more` |
| 作者卡 | 蓝紫渐变 | `.author-widget` |

前四组互不相干。作者卡的蓝紫和主色同色系，保留——它是 demo 形态里的品牌块，本来就该是视觉重心。

「乱」在这里有了具体含义：**同一层级、同一视觉重量上的元素，用了没有关系的色相**。图标簇是四块同样大的方块，栏目卡是三张同样大的卡，订阅卡和推荐按钮在各自区域里都是唯一的强调块。它们看起来应该属于同一个产品，但颜色在说它们不属于。

## 二、为什么不用「调色板」思路

第一反应是挑一套调色板，给每个元素分配一个角色色：主色、辅助色、强调色、警示色。这套做法在后台系统里成立，因为那里的元素有功能差异——保存是绿的，删除是红的，警告是黄的。

首页不是。首页的四个图标是纯装饰，三张栏目卡是同一类入口，订阅卡和推荐按钮都是「点这里」——它们没有功能差异需要颜色去区分。给它们分配不同颜色，等于告诉读者「这四块东西性质不同」，而事实是它们性质相同。

所以正确的问题是：这些块之间该用什么**区分**？答案是明暗，不是色相。

## 三、收敛到一条渐变

改法是把四组渐变全部替换成同一条：

```css
background: linear-gradient(135deg, var(--accent), #6f8dff);
```

`var(--accent)` 是主题的主色变量。本站现在只有 anzhiyu 一套主题，变量定义在主表顶部，明暗模式各自有取值。用变量而不是硬编码色值，意味着深色模式下这些色块会自己跟着主色走，不需要再单独写一套覆盖。

旧的深色覆盖规则原本是这么写的：

```css
/* 三块硬编码的蓝/橙/绿品牌色（栏目砖 + 侧栏紫卡 + 订阅绿卡）在深底上原亮度输出，
   比正文亮一大截。只降饱和不降亮度：白字对比度不受影响，色块退回配角。
   filter 会把子元素一起处理，所以别在这里叠 brightness —— 那会把白字压灰。 */
:root[data-mode="dark"] .hero-cat,
:root[data-mode="dark"] .author-widget,
:root[data-mode="dark"] .side-cta { filter: saturate(.68); }
```

这段注释里的「蓝/橙/绿品牌色」在改后已经不存在了，注释变成错的。注释比代码更容易过期——代码改了会红，注释改了没人提醒。收敛时把它一起改掉：

```css
/* 主色块在深底上原亮度输出比正文亮一大截，只降饱和不降亮度：白字对比度不受影响。 */
```

`saturate(.68)` 这条本身保留：主色块在深底上原亮度输出还是比正文亮，需要降饱和退回配角。注意只降饱和不降亮度——`filter` 会连同子元素一起处理，叠 `brightness` 会把白字压灰，破坏对比度。

## 四、图标簇用明暗分层，不用换色相

四个装饰图标如果全用一条渐变、完全一样，会变成四个复制粘贴的色块，读不出层次。改前靠的是四个色相区分，改后靠亮度：

```css
.hb-ico {
  /* ... */
  background: linear-gradient(135deg, var(--accent), #6f8dff);
}
.hb-ico.i1 { right: 148px; top: 38px; transform: rotate(-9deg); }
.hb-ico.i2 { right: 80px; top: 92px; filter: brightness(.9); transform: rotate(7deg); }
.hb-ico.i3 { right: 176px; top: 126px; filter: brightness(1.08); transform: rotate(5deg); }
.hb-ico.i4 { right: 28px; top: 30px; filter: brightness(1.16); transform: rotate(12deg); }
```

四块共用一条渐变，亮度从 0.9 到 1.16 依次递增，再叠加原有的旋转角度。视觉上它们仍然可分辨，但分辨的维度从「四种颜色」变成「一块颜色的四个明度」——这是同一套色阶该有的样子。

一个需要避开的小坑：旋转元素不能只用 `getBoundingClientRect()` 判断外观。旋转后的外接矩形会和 CSS 里写的宽高不一致，真要量颜色或位置，得读 computed style。这条和 CSS 改动本身无关，但截图核对时很容易因为外接矩形变化误判成「改错了」。

## 五、预算：从超 6 B 到余 113 B

这套 CSS 有 gzip 预算闸门，上限 26000 B，跑在 `npm test` 里（[预算这 26000 是怎么来的](/p/css-budget-history)）。改前实测 26006 B——已经超了 6 B，是前一轮改动留下的欠账。这意味着本次收敛必须是净减字节，不能只是「换个颜色」。

净减来自三处删除：

| 删除项 | 内容 |
|---|---|
| 三条 `.hc-*` 独立渐变 | `.hc-log` / `.hc-teardown` / `.hc-tools` 各自的 `background` |
| 每个图标的 `background` | `.hb-ico.i1~i4` 四条，上提到 `.hb-ico` 共用一条 |
| 一段过时注释 | 深色覆盖规则上头那三行说明 |

替换进去的是 `var(--accent), #6f8dff` 这样的短写法，比原来的十六进制渐变短。加上删掉的注释和重复声明，最终产物 gzip 从 26006 B 降到 25887 B。

预算检查脚本只认产物：

```bash
npm run build:sri      # 重建产物 + 重签 SRI
node scripts/test-css-budget.mjs
```

顺序不能反。改完 `src/style.css` 不重建 `public/style.css`，预算脚本读的还是旧产物，测出来的数字和源码对不上。

改 CSS 还有个必做的动作：改完必须 `npm run build:sri`，然后清本地缓存再重启 dev 服务：

```bash
rm -rf .wrangler/state/v3/cache
npx wrangler dev --port 8788 --local
```

不清缓存的话，SRI integrity 校验会拦下新 CSS，整站没样式——页面看着像 CSS 全丢了，实际是旧哈希配新文件。这个坑踩过一次就忘不掉。

## 六、验真：截图对比 + 断言

数字归数字，视觉收敛最终得靠眼睛确认。我在本地服务上截了两张 1440×900 的首页，对比改前改后：

- 图标簇、三张栏目卡、订阅卡、推荐按钮：全部变成同一套蓝紫，四块图标靠明暗拉开层次，不再像四个功能按钮；
- 作者卡仍是深蓝紫，和主色同色系，作为页面视觉重心保留；
- 文章卡的封面是图片和内容层，不属于装饰色块，没动。

断言侧跑了三条：

| 命令 | 结果 |
|---|---|
| `node scripts/test-css-budget.mjs` | 绿，余量 113 B |
| `node scripts/test-css-build.mjs` | 绿 |
| `node scripts/test-contrast.mjs` | 绿 |

`test-contrast` 这条尤其重要：白字压在 `var(--accent)` 上，对比度必须在阈值内。用变量替换硬编码之后，深色主题的取值变了，对比度断言能第一时间发现白字有没有被压灰。

全量 `npm test` 退出 0。这次改动以 `77f4db7` 提交并推送，之后随 v1.2.12 一起部署。部署后线上 CSS 实测含新规则（`.hb-ico.i2 { filter: brightness(.9) }`），旧的四个散色值 `#34d399` / `#fb923c` / `#fb7185` / `#22d3ee` 全部消失。

## 怎么自己验一遍

1. **先量预算基线**：`node -e "const fs=require(''fs''),z=require(''zlib'');console.log(z.gzipSync(fs.readFileSync(''public/style.css'')).length)"`，对照 26000 上限。

2. **改完必须重建**：`npm run build:sri`，然后 `node scripts/test-css-budget.mjs`。不重建的话 `public/style.css` 还是旧的，数字不变，会误以为改动无效。

3. **清缓存重启 dev**：`build:sri` 之后 SRI 哈希变了，本地要删 `.wrangler/state/v3/cache` 再重启服务，否则 integrity 拦掉新 CSS、整站无样式。

4. **截图对比**：1440×900 截首页，重点看四处——hero 图标簇、栏目卡、订阅卡、推荐按钮。它们应该是同一套蓝紫，靠明暗而非色相区分。

5. **跑断言**：`node scripts/test-contrast.mjs` 验白字对比度，`node scripts/test-css-build.mjs` 验产物链路。最省事的是 `npm test`，它包含这两条和预算那条。

6. **核对线上**：部署等缓存窗口过后，`curl -s ''https://exia.de5.net/style.css?v=...'' | grep -oE ''#34d399|#fb923c|#fb7185|#22d3ee''` 应无输出。

#css #theme #design #cloudflare
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>首页有四处色块各说各话：hero 角落里四个装饰图标是蓝/紫/青/橙，下面三张栏目卡是蓝/橙/青，侧栏订阅卡是绿，推荐按钮是玫红。单看每一块都不难看，并排放在一屏里就成了四个不同产品的组件拼在一起——这是「风格乱」最常见的一种来源：不是配色难看，是配色没有主次。</p>
<p>我把这四组全部收到主色 <code>var(--accent)</code> 的一套色阶上，统一用 <code>linear-gradient(135deg, var(--accent), #6f8dff)</code>。四块图标不再换色相，改用 <code>filter: brightness(.9 / 1 / 1.08 / 1.16)</code> 拉开明暗层次。栏目卡、订阅卡、推荐按钮删掉各自的硬编码渐变，共用同一条主色渐变。</p>
<p>这么改有三个附带好处：</p>
<div class="table-wrap"><table><thead><tr><th>维度</th><th>改前</th><th>改后</th></tr></thead><tbody><tr><td>首页色系</td><td>蓝、紫、青、橙、绿、玫红六组</td><td>主色一套色阶 + 深蓝紫作者卡（同色系）</td></tr><tr><td>明暗主题适配</td><td>硬编码色值，深色下要额外写 <code>saturate(.68)</code> 压</td><td><code>var(--accent)</code> 随主题切换，自动适配</td></tr><tr><td>CSS gzip（本地实测）</td><td>26006 B</td><td>25887 B</td></tr></tbody></table></div>
<p>表格第三行是意外收获。这套 CSS 有 26000 B 的 gzip 预算，改前已经超了 6 B；收敛之后不但回到线下，还余出 113 B。删掉硬编码渐变的同时把预算还了回来。</p>
<p>测法要写清楚，避免数字对不上：<code>zlib.gzipSync(fs.readFileSync(&#39;public/style.css&#39;)).length</code>，取的是产物文件，不是源文件。净减 119 B，余量 113 B——这两个数不一样，别混。</p>
<h2 id="一-先看清-乱-到底指什么"><a class="h-anchor" href="#一-先看清-乱-到底指什么">#</a>一、先看清「乱」到底指什么</h2>
<p>老板反馈的原话是「风格太乱了」。这四个字信息量为零，和「目录能不能跟着滚」一样，得先翻译成能测的东西。</p>
<p>我的做法是先截图，用眼睛定位，再用 grep 定位到具体规则。线上首页 1440×900 截一张，逐块数颜色：</p>
<div class="table-wrap"><table><thead><tr><th>元素</th><th>改前用的色</th><th>规则位置</th></tr></thead><tbody><tr><td>hero 图标簇（4 块）</td><td><code>#3b82f6→#425aef</code> / <code>#8b5cf6→#6d4ee0</code> / <code>#22d3ee→#0ea5e9</code> / <code>#f59e0b→#f97316</code></td><td><code>.hb-ico.i1~i4</code></td></tr><tr><td>三张栏目卡</td><td><code>#3b82f6→#425aef</code> / <code>#fb923c→#f97316</code> / <code>#2dd4bf→#14b8a6</code></td><td><code>.hc-log</code> 等</td></tr><tr><td>侧栏订阅卡</td><td><code>#34d399→#10b981</code>（绿）</td><td><code>.side-cta</code></td></tr><tr><td>hero 推荐按钮</td><td><code>#fb7185→#f43f5e</code>（玫红）</td><td><code>.hf-more</code></td></tr><tr><td>作者卡</td><td>蓝紫渐变</td><td><code>.author-widget</code></td></tr></tbody></table></div>
<p>前四组互不相干。作者卡的蓝紫和主色同色系，保留——它是 demo 形态里的品牌块，本来就该是视觉重心。</p>
<p>「乱」在这里有了具体含义：<strong>同一层级、同一视觉重量上的元素，用了没有关系的色相</strong>。图标簇是四块同样大的方块，栏目卡是三张同样大的卡，订阅卡和推荐按钮在各自区域里都是唯一的强调块。它们看起来应该属于同一个产品，但颜色在说它们不属于。</p>
<h2 id="二-为什么不用-调色板-思路"><a class="h-anchor" href="#二-为什么不用-调色板-思路">#</a>二、为什么不用「调色板」思路</h2>
<p>第一反应是挑一套调色板，给每个元素分配一个角色色：主色、辅助色、强调色、警示色。这套做法在后台系统里成立，因为那里的元素有功能差异——保存是绿的，删除是红的，警告是黄的。</p>
<p>首页不是。首页的四个图标是纯装饰，三张栏目卡是同一类入口，订阅卡和推荐按钮都是「点这里」——它们没有功能差异需要颜色去区分。给它们分配不同颜色，等于告诉读者「这四块东西性质不同」，而事实是它们性质相同。</p>
<p>所以正确的问题是：这些块之间该用什么<strong>区分</strong>？答案是明暗，不是色相。</p>
<h2 id="三-收敛到一条渐变"><a class="h-anchor" href="#三-收敛到一条渐变">#</a>三、收敛到一条渐变</h2>
<p>改法是把四组渐变全部替换成同一条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">background: linear-<span class="tok-f">gradient</span>(<span class="tok-n">135deg</span>, <span class="tok-f">var</span>(--accent), #<span class="tok-n">6f8dff</span>);</code></pre></div>
<p><code>var(--accent)</code> 是主题的主色变量。本站现在只有 anzhiyu 一套主题，变量定义在主表顶部，明暗模式各自有取值。用变量而不是硬编码色值，意味着深色模式下这些色块会自己跟着主色走，不需要再单独写一套覆盖。</p>
<p>旧的深色覆盖规则原本是这么写的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css"><span class="tok-c">/* 三块硬编码的蓝/橙/绿品牌色（栏目砖 + 侧栏紫卡 + 订阅绿卡）在深底上原亮度输出，
   比正文亮一大截。只降饱和不降亮度：白字对比度不受影响，色块退回配角。
   filter 会把子元素一起处理，所以别在这里叠 brightness —— 那会把白字压灰。 */</span>
:root[data-mode=<span class="tok-s">&quot;dark&quot;</span>] .hero-cat,
:root[data-mode=<span class="tok-s">&quot;dark&quot;</span>] .author-widget,
:root[data-mode=<span class="tok-s">&quot;dark&quot;</span>] .side-cta { filter: <span class="tok-f">saturate</span>(.<span class="tok-n">68</span>); }</code></pre></div>
<p>这段注释里的「蓝/橙/绿品牌色」在改后已经不存在了，注释变成错的。注释比代码更容易过期——代码改了会红，注释改了没人提醒。收敛时把它一起改掉：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css"><span class="tok-c">/* 主色块在深底上原亮度输出比正文亮一大截，只降饱和不降亮度：白字对比度不受影响。 */</span></code></pre></div>
<p><code>saturate(.68)</code> 这条本身保留：主色块在深底上原亮度输出还是比正文亮，需要降饱和退回配角。注意只降饱和不降亮度——<code>filter</code> 会连同子元素一起处理，叠 <code>brightness</code> 会把白字压灰，破坏对比度。</p>
<h2 id="四-图标簇用明暗分层-不用换色相"><a class="h-anchor" href="#四-图标簇用明暗分层-不用换色相">#</a>四、图标簇用明暗分层，不用换色相</h2>
<p>四个装饰图标如果全用一条渐变、完全一样，会变成四个复制粘贴的色块，读不出层次。改前靠的是四个色相区分，改后靠亮度：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">.hb-ico {
  <span class="tok-c">/* ... */</span>
  background: linear-<span class="tok-f">gradient</span>(<span class="tok-n">135deg</span>, <span class="tok-f">var</span>(--accent), #<span class="tok-n">6f8dff</span>);
}
.hb-ico.i1 { right: <span class="tok-n">148px</span>; top: <span class="tok-n">38px</span>; transform: <span class="tok-f">rotate</span>(-<span class="tok-n">9deg</span>); }
.hb-ico.i2 { right: <span class="tok-n">80px</span>; top: <span class="tok-n">92px</span>; filter: <span class="tok-f">brightness</span>(.<span class="tok-n">9</span>); transform: <span class="tok-f">rotate</span>(<span class="tok-n">7deg</span>); }
.hb-ico.i3 { right: <span class="tok-n">176px</span>; top: <span class="tok-n">126px</span>; filter: <span class="tok-f">brightness</span>(<span class="tok-n">1.08</span>); transform: <span class="tok-f">rotate</span>(<span class="tok-n">5deg</span>); }
.hb-ico.i4 { right: <span class="tok-n">28px</span>; top: <span class="tok-n">30px</span>; filter: <span class="tok-f">brightness</span>(<span class="tok-n">1.16</span>); transform: <span class="tok-f">rotate</span>(<span class="tok-n">12deg</span>); }</code></pre></div>
<p>四块共用一条渐变，亮度从 0.9 到 1.16 依次递增，再叠加原有的旋转角度。视觉上它们仍然可分辨，但分辨的维度从「四种颜色」变成「一块颜色的四个明度」——这是同一套色阶该有的样子。</p>
<p>一个需要避开的小坑：旋转元素不能只用 <code>getBoundingClientRect()</code> 判断外观。旋转后的外接矩形会和 CSS 里写的宽高不一致，真要量颜色或位置，得读 computed style。这条和 CSS 改动本身无关，但截图核对时很容易因为外接矩形变化误判成「改错了」。</p>
<h2 id="五-预算-从超-6-b-到余-113-b"><a class="h-anchor" href="#五-预算-从超-6-b-到余-113-b">#</a>五、预算：从超 6 B 到余 113 B</h2>
<p>这套 CSS 有 gzip 预算闸门，上限 26000 B，跑在 <code>npm test</code> 里（<a href="/p/css-budget-history">预算这 26000 是怎么来的</a>）。改前实测 26006 B——已经超了 6 B，是前一轮改动留下的欠账。这意味着本次收敛必须是净减字节，不能只是「换个颜色」。</p>
<p>净减来自三处删除：</p>
<div class="table-wrap"><table><thead><tr><th>删除项</th><th>内容</th></tr></thead><tbody><tr><td>三条 <code>.hc-*</code> 独立渐变</td><td><code>.hc-log</code> / <code>.hc-teardown</code> / <code>.hc-tools</code> 各自的 <code>background</code></td></tr><tr><td>每个图标的 <code>background</code></td><td><code>.hb-ico.i1~i4</code> 四条，上提到 <code>.hb-ico</code> 共用一条</td></tr><tr><td>一段过时注释</td><td>深色覆盖规则上头那三行说明</td></tr></tbody></table></div>
<p>替换进去的是 <code>var(--accent), #6f8dff</code> 这样的短写法，比原来的十六进制渐变短。加上删掉的注释和重复声明，最终产物 gzip 从 26006 B 降到 25887 B。</p>
<p>预算检查脚本只认产物：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">npm</span> run build:sri      <span class="tok-c"># 重建产物 + 重签 SRI</span>
<span class="tok-k">node</span> scripts/test-css-budget.mjs</code></pre></div>
<p>顺序不能反。改完 <code>src/style.css</code> 不重建 <code>public/style.css</code>，预算脚本读的还是旧产物，测出来的数字和源码对不上。</p>
<p>改 CSS 还有个必做的动作：改完必须 <code>npm run build:sri</code>，然后清本地缓存再重启 dev 服务：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">rm</span> -rf .wrangler/state/v3/cache
npx wrangler dev --port <span class="tok-n">8788</span> --local</code></pre></div>
<p>不清缓存的话，SRI integrity 校验会拦下新 CSS，整站没样式——页面看着像 CSS 全丢了，实际是旧哈希配新文件。这个坑踩过一次就忘不掉。</p>
<h2 id="六-验真-截图对比-断言"><a class="h-anchor" href="#六-验真-截图对比-断言">#</a>六、验真：截图对比 + 断言</h2>
<p>数字归数字，视觉收敛最终得靠眼睛确认。我在本地服务上截了两张 1440×900 的首页，对比改前改后：</p>
<ul><li>图标簇、三张栏目卡、订阅卡、推荐按钮：全部变成同一套蓝紫，四块图标靠明暗拉开层次，不再像四个功能按钮；</li><li>作者卡仍是深蓝紫，和主色同色系，作为页面视觉重心保留；</li><li>文章卡的封面是图片和内容层，不属于装饰色块，没动。</li></ul>
<p>断言侧跑了三条：</p>
<div class="table-wrap"><table><thead><tr><th>命令</th><th>结果</th></tr></thead><tbody><tr><td><code>node scripts/test-css-budget.mjs</code></td><td>绿，余量 113 B</td></tr><tr><td><code>node scripts/test-css-build.mjs</code></td><td>绿</td></tr><tr><td><code>node scripts/test-contrast.mjs</code></td><td>绿</td></tr></tbody></table></div>
<p><code>test-contrast</code> 这条尤其重要：白字压在 <code>var(--accent)</code> 上，对比度必须在阈值内。用变量替换硬编码之后，深色主题的取值变了，对比度断言能第一时间发现白字有没有被压灰。</p>
<p>全量 <code>npm test</code> 退出 0。这次改动以 <code>77f4db7</code> 提交并推送，之后随 v1.2.12 一起部署。部署后线上 CSS 实测含新规则（<code>.hb-ico.i2 { filter: brightness(.9) }</code>），旧的四个散色值 <code>#34d399</code> / <code>#fb923c</code> / <code>#fb7185</code> / <code>#22d3ee</code> 全部消失。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<ol><li><strong>先量预算基线</strong>：<code>node -e &quot;const fs=require(&#39;fs&#39;),z=require(&#39;zlib&#39;);console.log(z.gzipSync(fs.readFileSync(&#39;public/style.css&#39;)).length)&quot;</code>，对照 26000 上限。</li><li><strong>改完必须重建</strong>：<code>npm run build:sri</code>，然后 <code>node scripts/test-css-budget.mjs</code>。不重建的话 <code>public/style.css</code> 还是旧的，数字不变，会误以为改动无效。</li><li><strong>清缓存重启 dev</strong>：<code>build:sri</code> 之后 SRI 哈希变了，本地要删 <code>.wrangler/state/v3/cache</code> 再重启服务，否则 integrity 拦掉新 CSS、整站无样式。</li><li><strong>截图对比</strong>：1440×900 截首页，重点看四处——hero 图标簇、栏目卡、订阅卡、推荐按钮。它们应该是同一套蓝紫，靠明暗而非色相区分。</li><li><strong>跑断言</strong>：<code>node scripts/test-contrast.mjs</code> 验白字对比度，<code>node scripts/test-css-build.mjs</code> 验产物链路。最省事的是 <code>npm test</code>，它包含这两条和预算那条。</li><li><strong>核对线上</strong>：部署等缓存窗口过后，<code>curl -s &#39;https://exia.de5.net/style.css?v=...&#39; | grep -oE &#39;#34d399|#fb923c|#fb7185|#22d3ee&#39;</code> 应无输出。</li></ol>
<p><a class="tag-inline" href="/tag/css">#css</a> <a class="tag-inline" href="/tag/theme">#theme</a> <a class="tag-inline" href="/tag/design">#design</a> <a class="tag-inline" href="/tag/cloudflare">#cloudflare</a></p>', cover_body = '',
                 summary = 'hero 图标蓝/紫/青/橙、栏目卡蓝/橙/青、订阅卡绿、推荐按钮玫红——四组色各说各话，并排就成了四个产品拼在一起。全部收到 `linear-gradient(135deg, var(--accent), #6f8dff)`；四块图标靠 `filter: brightness(.9/1/1.08/1.16)` 拉开明暗，不换色相。用变量不用硬编码，明暗主题自动适配。副产品是预算：gzip 26006 → 25887 B，改前已超 26000 上限 6 B，改后余 113 B。附 `build:sri` 顺序、清缓存重启、截图与三条断言的验真步骤。', category = 'log',
                 published_at = '2027-03-27 01:00:00', updated_at = datetime('now')
  WHERE slug = 'home-palette-one-scale';

INSERT INTO tags (name) VALUES ('css') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'home-palette-one-scale' AND t.name = 'css';
INSERT INTO tags (name) VALUES ('theme') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'home-palette-one-scale' AND t.name = 'theme';
INSERT INTO tags (name) VALUES ('design') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'home-palette-one-scale' AND t.name = 'design';
INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'home-palette-one-scale' AND t.name = 'cloudflare';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('hidden-guard-discovery', '按类名盘点的 hidden 清单，天生看不见没类名的元素', '## 结论

一张按类名列的 hidden 兜底清单，查了两轮、14 条规则全绿，编辑器里的空头像照样露在外面。原因不是规则写错，是**这张清单从源头就装不下那个元素**——`<img id="ava-img" alt="" hidden>` 没有 class，只有 id。按 `grep 类名` 盘点的方法，它根本不会出现在表里。「14 条都有兜底」这句话对它是个无效命题。

实测现象很具体：52×52 的 `.ava-drop` 网格里，那张本该隐藏的空 img 占掉第一行 50×16，「＋」号被顶到 y=25，而居中位置应该是 y=17。改完之后 `display: none`、`＋` 回到 y=17。

我把「手写类名登记表」整个换成了一个脚本 `scripts/hidden-guard.mjs`。它不再问「哪些类名要兜底」，而是自动发现「哪些元素靠 `hidden` 属性切换」，从两个通道扫：

| 通道 | 发现什么 | 例子 |
|---|---|---|
| A：HTML 字面量 | 标记里写死的 `hidden` 属性 | `<img id="ava-img" hidden>` |
| B：JS 切换点 | `x.hidden = false` 这类赋值，回溯到 `$(''id'')` / `getElementById` / `querySelector` / `createElement+className` | 搜索清空按钮 |

发现之后不是无脑补规则，而是按**选择器命中 + CSS 权重**判断：作者样式给元素写的 `display` 权重必须大于等于 UA 的 `[hidden]`（0,1,0）才会顶掉它。`img{display:block}` 权重 0,0,1，压不住，不用补；`.ava-drop img` 权重 0,1,1，压得住，必须补。权重不够的不补——CSS 预算只剩三位数，多补一条是真金白银。

`--check` 挂在 `npm test` 里，有缺口就 exit 1。改坏复验过：删掉 `.ava-drop [hidden]`，脚本报「补 `#ava-img[hidden]`」并退出 1；恢复即绿。

## 一、假绿的形状：判据的作用域小于事实的作用域

这个 bug 最值得写下来的不是修法，是它的形状。

我原来的方法是：

1. `grep -rn ''\.hidden'' public/ src/` 找出所有跟 hidden 相关的类名；
2. 按类名分组，逐个回查主表 CSS 有没有对应的 `[hidden]{display:none}` 兜底；
3. 14 条全有，判据绿。

三步都做对了，结论却是错的。错在第 1 步的作用域：`grep 类名` 只能看见**有类名**的元素。`#ava-img` 只有 id，从清单的最源头就不存在。

这类假绿和之前写过的[「断言从来没执行过」](/p/ghost-green-assertions)不是一回事。那里是异步 rejection 被同步 catch 吞了，断言压根没跑；这里是断言跑了、也绿了，但它检查的集合比真实集合小。**全绿只等于「我查过的那部分绿」**，而不等于「全站绿」。

判断一个自动检查有没有这个毛病，只需问一句：它的输入集合是怎么来的？如果是「某类名/某前缀/某模式的元素」，那么不符合这个模式的元素天然是盲区。真要覆盖全集，输入得来自更宽的事实源——DOM 属性、JS 读写点，而不是命名约定。

## 二、现象：为什么一张空图片会把「＋」顶下去

先看用户看到的东西。编辑器里的头像上传区 `.ava-drop` 是 52×52 的网格，中间一个「＋」。按设计，未上传时那张 `<img id="ava-img" hidden>` 应该是隐藏的。

实测：

| 状态 | `hidden` 属性 | computed `display` | 「＋」的 y 坐标 |
|---|---|---|---|
| 修前 | true | `block` | 25 |
| 修后 | true | `none` | 17 |

`hidden` 属性明明在，为什么 `display` 还是 `block`？因为 CSS 里写了：

```css
.ava-drop img { display: block; }
```

UA 样式表里的 `[hidden] { display: none }` 权重是 (0,1,0)，而 `.ava-drop img` 是 (0,1,1)——作者样式权重更高，把 UA 的隐藏规则顶掉了。属性还在，效果没了。这是 `hidden` 最隐蔽的失效方式：DOM 里看属性是对的，渲染出来却是可见的。

## 三、通道 A：从 HTML 字面量发现

第一个通道直接解析 HTML 标记里的 `hidden` 属性，不管元素有没有 class、叫什么名字：

```js
// 概念示意：脚本实际用 parseHtml 提取带 hidden 的起始标签
const re = /<([a-z][\w-]*)\b([^>]*)>/gi;
// 检查属性串里有没有独立的 hidden 单词，命中就记录标签名 + id + class
```

这一步能捞到 `#ava-img` 这类「只有 id、写死 hidden」的元素。它也是数量最多的一类——编辑器头像、搜索清空按钮、各种占位提示，都是模板里写死 `hidden`、JS 里改属性。

为什么不用 `document.querySelectorAll(''[hidden]'')` 在浏览器里跑？因为这是个静态检查，挂在 `npm test` 里，没有浏览器环境。脚本读的是源文件文本，用正则解析标记。这带来一个取舍：它看不见 JS 动态创建、运行时才加上 `hidden` 的元素——那部分交给通道 B。

## 四、通道 B：从 JS 切换点回溯

第二个通道扫 `.hidden =` 赋值。但光找到赋值语句还不够，得知道它操作的是哪个元素：

```js
x.hidden = false;
```

`x` 是什么？脚本做变量回溯，认四种来源：

| 来源写法 | 解析出的目标 |
|---|---|
| `$(''id'')` / `getElementById(''id'')` | `#id` |
| `querySelector(''.cls'')` | `.cls` |
| `querySelectorAll(''.cls'')` | `.cls`（批量） |
| `createElement(''div'')` + `el.className = ''x''` | `.x` |

回溯不出来的归到「未定位」，只提示、不判红。它们大多是业务对象的字段（`d.hidden = checked`），不是 DOM 元素——强行把它们当元素处理会造出一堆假红。

这个通道补上的是「模板里没有 hidden、靠 JS 切换」的元素。举个典型：某个提示条默认显示，点「知道了」之后 `tip.hidden = true`。模板里搜不到 `hidden` 字面量，通道 A 会漏，通道 B 能抓到赋值点。

## 五、判定：权重，不是「看到 hidden 就补」

发现元素之后，脚本不直接补规则——那会让规则数爆炸，还会撞上 CSS 预算。判定分两步：

1. **选择器命中**：主表里有没有 `display` 声明命中这个元素；
2. **权重比较**：这条声明的权重是否 ≥ UA 的 `[hidden]`（0,1,0）。

只有「命中且权重更高」才补。权重算法按 CSS 规则来：id 计 (1,0,0)，class/属性/伪类计 (0,1,0)，元素/伪元素计 (0,0,1)。

用 P-145 里的两个真实例子：

| 作者样式 | 权重 | 能否顶掉 `[hidden]` | 是否补 |
|---|---|---|---|
| `img { display: block }` | (0,0,1) | 不能 | 不补 |
| `.ava-drop img { display: block }` | (0,1,1) | 能 | 补 `.ava-drop [hidden]` |

补的时候提高特异性，让兜底规则压过那条 `display`：

```css
.ava-drop [hidden] { display: none; }
```

(0,1,1) 对 (0,1,1)，同权重时后写的胜出——所以脚本把补出来的规则统一放在文件**末尾**的标记区里。标记区是整块重写的，手改会被下次 `--fix` 覆盖：

```css
/* @hidden-guard begin —— 由 scripts/hidden-guard.mjs 生成，手改会被下次 --fix 覆盖 */
/* @hidden-guard end */
```

## 六、脚本怎么用

三种模式，对应三种场景：

```bash
node scripts/hidden-guard.mjs             # 体检 + 报告，不改文件
node scripts/hidden-guard.mjs --fix       # 自动补规则并重建 SRI
node scripts/hidden-guard.mjs --check     # CI：有缺口就 exit 1
node scripts/hidden-guard.mjs --verbose   # 连判定为「安全」的也逐条列出
```

`--fix` 会重建 SRI，这点很重要：补规则改的是 `public/style.css` 或主表产物，SRI 哈希必须跟着变，否则 integrity 拦掉新 CSS、整站无样式。

`--check` 挂在 `npm test` 里：

```json
"test": "... && node scripts/hidden-guard.mjs --check && ..."
```

它守的是「当前所有靠 hidden 切换的元素都有兜底」这件事。以后谁给某个带 `hidden` 的元素配了 `display`，`npm test` 当场红，不用等到有人在编辑器里发现那张空图片又露出来了。

## 七、改坏复验

新判据要验它真能抓 bug，不能只看绿。做法是人为制造缺口：

1. 从主表删掉 `.ava-drop [hidden]` 这条规则；
2. 跑 `node scripts/hidden-guard.mjs --check`；
3. 预期输出报出需要补的 `#ava-img[hidden]`，退出码 1；
4. 恢复规则，再跑，退出码 0。

我按这个流程过了一遍，红绿都符合预期。这条也算回答了「怎么证明脚本不是恒真」——它能因为规则缺失而红，说明判据真的在看规则在不在。

顺带一提，这个脚本和 `test-chat-ui.mjs` / `test-lightbox.mjs` 里的几条断言是分工关系：那几条守「`.chat-jump` / `.chat-tip` 上不许写 `display`」这个**前提**，hidden-guard 守「万一写了，兜底还在」这个**结果**。前者让问题不发生，后者让问题发生了也能被自动发现。两层都留着。

## 怎么自己验一遍

1. **体检当前状态**：`node scripts/hidden-guard.mjs --verbose`，逐条看哪些元素被判为安全、哪些需要兜底。

2. **确认盲区元素进来了**：在输出里找 `#ava-img`。它在的话，说明通道 A 的 HTML 属性扫描生效了——这正是旧的手写清单漏掉的那个。

3. **验证 A 通道不依赖类名**：临时给某个 `<img id="x" hidden>` 加上 `display`（不带 class），重跑应报缺口。它能报，说明判据看的是属性和权重，不是类名清单。

4. **改坏复验**：删掉 `.ava-drop [hidden]`，跑 `node scripts/hidden-guard.mjs --check`，应退出 1 并报 `#ava-img[hidden]`；恢复后退出 0。

5. **验 CI 接线**：`grep hidden-guard package.json`，应看到 `--check` 出现在 `test` 脚本里。没接上等于白写——本地能跑、CI 不跑的脚本等于没有。

6. **验 `--fix` 的副作用**：`--fix` 之后要确认 SRI 清单也变了（`src/assets.gen.js` 的哈希更新），否则新 CSS 会被 integrity 拦掉。

#javascript #css #testing #debugging
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一张按类名列的 hidden 兜底清单，查了两轮、14 条规则全绿，编辑器里的空头像照样露在外面。原因不是规则写错，是<strong>这张清单从源头就装不下那个元素</strong>——<code>&lt;img id=&quot;ava-img&quot; alt=&quot;&quot; hidden&gt;</code> 没有 class，只有 id。按 <code>grep 类名</code> 盘点的方法，它根本不会出现在表里。「14 条都有兜底」这句话对它是个无效命题。</p>
<p>实测现象很具体：52×52 的 <code>.ava-drop</code> 网格里，那张本该隐藏的空 img 占掉第一行 50×16，「＋」号被顶到 y=25，而居中位置应该是 y=17。改完之后 <code>display: none</code>、<code>＋</code> 回到 y=17。</p>
<p>我把「手写类名登记表」整个换成了一个脚本 <code>scripts/hidden-guard.mjs</code>。它不再问「哪些类名要兜底」，而是自动发现「哪些元素靠 <code>hidden</code> 属性切换」，从两个通道扫：</p>
<div class="table-wrap"><table><thead><tr><th>通道</th><th>发现什么</th><th>例子</th></tr></thead><tbody><tr><td>A：HTML 字面量</td><td>标记里写死的 <code>hidden</code> 属性</td><td><code>&lt;img id=&quot;ava-img&quot; hidden&gt;</code></td></tr><tr><td>B：JS 切换点</td><td><code>x.hidden = false</code> 这类赋值，回溯到 <code>$(&#39;id&#39;)</code> / <code>getElementById</code> / <code>querySelector</code> / <code>createElement+className</code></td><td>搜索清空按钮</td></tr></tbody></table></div>
<p>发现之后不是无脑补规则，而是按<strong>选择器命中 + CSS 权重</strong>判断：作者样式给元素写的 <code>display</code> 权重必须大于等于 UA 的 <code>[hidden]</code>（0,1,0）才会顶掉它。<code>img{display:block}</code> 权重 0,0,1，压不住，不用补；<code>.ava-drop img</code> 权重 0,1,1，压得住，必须补。权重不够的不补——CSS 预算只剩三位数，多补一条是真金白银。</p>
<p><code>--check</code> 挂在 <code>npm test</code> 里，有缺口就 exit 1。改坏复验过：删掉 <code>.ava-drop [hidden]</code>，脚本报「补 <code>#ava-img[hidden]</code>」并退出 1；恢复即绿。</p>
<h2 id="一-假绿的形状-判据的作用域小于事实的作用域"><a class="h-anchor" href="#一-假绿的形状-判据的作用域小于事实的作用域">#</a>一、假绿的形状：判据的作用域小于事实的作用域</h2>
<p>这个 bug 最值得写下来的不是修法，是它的形状。</p>
<p>我原来的方法是：</p>
<ol><li><code>grep -rn &#39;\.hidden&#39; public/ src/</code> 找出所有跟 hidden 相关的类名；</li><li>按类名分组，逐个回查主表 CSS 有没有对应的 <code>[hidden]{display:none}</code> 兜底；</li><li>14 条全有，判据绿。</li></ol>
<p>三步都做对了，结论却是错的。错在第 1 步的作用域：<code>grep 类名</code> 只能看见<strong>有类名</strong>的元素。<code>#ava-img</code> 只有 id，从清单的最源头就不存在。</p>
<p>这类假绿和之前写过的<a href="/p/ghost-green-assertions">「断言从来没执行过」</a>不是一回事。那里是异步 rejection 被同步 catch 吞了，断言压根没跑；这里是断言跑了、也绿了，但它检查的集合比真实集合小。<strong>全绿只等于「我查过的那部分绿」</strong>，而不等于「全站绿」。</p>
<p>判断一个自动检查有没有这个毛病，只需问一句：它的输入集合是怎么来的？如果是「某类名/某前缀/某模式的元素」，那么不符合这个模式的元素天然是盲区。真要覆盖全集，输入得来自更宽的事实源——DOM 属性、JS 读写点，而不是命名约定。</p>
<h2 id="二-现象-为什么一张空图片会把-顶下去"><a class="h-anchor" href="#二-现象-为什么一张空图片会把-顶下去">#</a>二、现象：为什么一张空图片会把「＋」顶下去</h2>
<p>先看用户看到的东西。编辑器里的头像上传区 <code>.ava-drop</code> 是 52×52 的网格，中间一个「＋」。按设计，未上传时那张 <code>&lt;img id=&quot;ava-img&quot; hidden&gt;</code> 应该是隐藏的。</p>
<p>实测：</p>
<div class="table-wrap"><table><thead><tr><th>状态</th><th><code>hidden</code> 属性</th><th>computed <code>display</code></th><th>「＋」的 y 坐标</th></tr></thead><tbody><tr><td>修前</td><td>true</td><td><code>block</code></td><td>25</td></tr><tr><td>修后</td><td>true</td><td><code>none</code></td><td>17</td></tr></tbody></table></div>
<p><code>hidden</code> 属性明明在，为什么 <code>display</code> 还是 <code>block</code>？因为 CSS 里写了：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">.ava-drop img { display: block; }</code></pre></div>
<p>UA 样式表里的 <code>[hidden] { display: none }</code> 权重是 (0,1,0)，而 <code>.ava-drop img</code> 是 (0,1,1)——作者样式权重更高，把 UA 的隐藏规则顶掉了。属性还在，效果没了。这是 <code>hidden</code> 最隐蔽的失效方式：DOM 里看属性是对的，渲染出来却是可见的。</p>
<h2 id="三-通道-a-从-html-字面量发现"><a class="h-anchor" href="#三-通道-a-从-html-字面量发现">#</a>三、通道 A：从 HTML 字面量发现</h2>
<p>第一个通道直接解析 HTML 标记里的 <code>hidden</code> 属性，不管元素有没有 class、叫什么名字：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 概念示意：脚本实际用 parseHtml 提取带 hidden 的起始标签</span>
<span class="tok-k">const</span> re = /&lt;([a-z][\w-]*)\<span class="tok-f">b</span>([^&gt;]*)&gt;/gi;
<span class="tok-c">// 检查属性串里有没有独立的 hidden 单词，命中就记录标签名 + id + class</span></code></pre></div>
<p>这一步能捞到 <code>#ava-img</code> 这类「只有 id、写死 hidden」的元素。它也是数量最多的一类——编辑器头像、搜索清空按钮、各种占位提示，都是模板里写死 <code>hidden</code>、JS 里改属性。</p>
<p>为什么不用 <code>document.querySelectorAll(&#39;[hidden]&#39;)</code> 在浏览器里跑？因为这是个静态检查，挂在 <code>npm test</code> 里，没有浏览器环境。脚本读的是源文件文本，用正则解析标记。这带来一个取舍：它看不见 JS 动态创建、运行时才加上 <code>hidden</code> 的元素——那部分交给通道 B。</p>
<h2 id="四-通道-b-从-js-切换点回溯"><a class="h-anchor" href="#四-通道-b-从-js-切换点回溯">#</a>四、通道 B：从 JS 切换点回溯</h2>
<p>第二个通道扫 <code>.hidden =</code> 赋值。但光找到赋值语句还不够，得知道它操作的是哪个元素：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">x.hidden = <span class="tok-k">false</span>;</code></pre></div>
<p><code>x</code> 是什么？脚本做变量回溯，认四种来源：</p>
<div class="table-wrap"><table><thead><tr><th>来源写法</th><th>解析出的目标</th></tr></thead><tbody><tr><td><code>$(&#39;id&#39;)</code> / <code>getElementById(&#39;id&#39;)</code></td><td><code>#id</code></td></tr><tr><td><code>querySelector(&#39;.cls&#39;)</code></td><td><code>.cls</code></td></tr><tr><td><code>querySelectorAll(&#39;.cls&#39;)</code></td><td><code>.cls</code>（批量）</td></tr><tr><td><code>createElement(&#39;div&#39;)</code> + <code>el.className = &#39;x&#39;</code></td><td><code>.x</code></td></tr></tbody></table></div>
<p>回溯不出来的归到「未定位」，只提示、不判红。它们大多是业务对象的字段（<code>d.hidden = checked</code>），不是 DOM 元素——强行把它们当元素处理会造出一堆假红。</p>
<p>这个通道补上的是「模板里没有 hidden、靠 JS 切换」的元素。举个典型：某个提示条默认显示，点「知道了」之后 <code>tip.hidden = true</code>。模板里搜不到 <code>hidden</code> 字面量，通道 A 会漏，通道 B 能抓到赋值点。</p>
<h2 id="五-判定-权重-不是-看到-hidden-就补"><a class="h-anchor" href="#五-判定-权重-不是-看到-hidden-就补">#</a>五、判定：权重，不是「看到 hidden 就补」</h2>
<p>发现元素之后，脚本不直接补规则——那会让规则数爆炸，还会撞上 CSS 预算。判定分两步：</p>
<ol><li><strong>选择器命中</strong>：主表里有没有 <code>display</code> 声明命中这个元素；</li><li><strong>权重比较</strong>：这条声明的权重是否 ≥ UA 的 <code>[hidden]</code>（0,1,0）。</li></ol>
<p>只有「命中且权重更高」才补。权重算法按 CSS 规则来：id 计 (1,0,0)，class/属性/伪类计 (0,1,0)，元素/伪元素计 (0,0,1)。</p>
<p>用 P-145 里的两个真实例子：</p>
<div class="table-wrap"><table><thead><tr><th>作者样式</th><th>权重</th><th>能否顶掉 <code>[hidden]</code></th><th>是否补</th></tr></thead><tbody><tr><td><code>img { display: block }</code></td><td>(0,0,1)</td><td>不能</td><td>不补</td></tr><tr><td><code>.ava-drop img { display: block }</code></td><td>(0,1,1)</td><td>能</td><td>补 <code>.ava-drop [hidden]</code></td></tr></tbody></table></div>
<p>补的时候提高特异性，让兜底规则压过那条 <code>display</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">.ava-drop [hidden] { display: none; }</code></pre></div>
<p>(0,1,1) 对 (0,1,1)，同权重时后写的胜出——所以脚本把补出来的规则统一放在文件<strong>末尾</strong>的标记区里。标记区是整块重写的，手改会被下次 <code>--fix</code> 覆盖：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css"><span class="tok-c">/* @hidden-guard begin —— 由 scripts/hidden-guard.mjs 生成，手改会被下次 --fix 覆盖 */</span>
<span class="tok-c">/* @hidden-guard end */</span></code></pre></div>
<h2 id="六-脚本怎么用"><a class="h-anchor" href="#六-脚本怎么用">#</a>六、脚本怎么用</h2>
<p>三种模式，对应三种场景：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/hidden-guard.mjs             <span class="tok-c"># 体检 + 报告，不改文件</span>
<span class="tok-k">node</span> scripts/hidden-guard.mjs --fix       <span class="tok-c"># 自动补规则并重建 SRI</span>
<span class="tok-k">node</span> scripts/hidden-guard.mjs --check     <span class="tok-c"># CI：有缺口就 exit 1</span>
<span class="tok-k">node</span> scripts/hidden-guard.mjs --verbose   <span class="tok-c"># 连判定为「安全」的也逐条列出</span></code></pre></div>
<p><code>--fix</code> 会重建 SRI，这点很重要：补规则改的是 <code>public/style.css</code> 或主表产物，SRI 哈希必须跟着变，否则 integrity 拦掉新 CSS、整站无样式。</p>
<p><code>--check</code> 挂在 <code>npm test</code> 里：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json"><span class="tok-s">&quot;test&quot;</span>: <span class="tok-s">&quot;... &amp;&amp; node scripts/hidden-guard.mjs --check &amp;&amp; ...&quot;</span></code></pre></div>
<p>它守的是「当前所有靠 hidden 切换的元素都有兜底」这件事。以后谁给某个带 <code>hidden</code> 的元素配了 <code>display</code>，<code>npm test</code> 当场红，不用等到有人在编辑器里发现那张空图片又露出来了。</p>
<h2 id="七-改坏复验"><a class="h-anchor" href="#七-改坏复验">#</a>七、改坏复验</h2>
<p>新判据要验它真能抓 bug，不能只看绿。做法是人为制造缺口：</p>
<ol><li>从主表删掉 <code>.ava-drop [hidden]</code> 这条规则；</li><li>跑 <code>node scripts/hidden-guard.mjs --check</code>；</li><li>预期输出报出需要补的 <code>#ava-img[hidden]</code>，退出码 1；</li><li>恢复规则，再跑，退出码 0。</li></ol>
<p>我按这个流程过了一遍，红绿都符合预期。这条也算回答了「怎么证明脚本不是恒真」——它能因为规则缺失而红，说明判据真的在看规则在不在。</p>
<p>顺带一提，这个脚本和 <code>test-chat-ui.mjs</code> / <code>test-lightbox.mjs</code> 里的几条断言是分工关系：那几条守「<code>.chat-jump</code> / <code>.chat-tip</code> 上不许写 <code>display</code>」这个<strong>前提</strong>，hidden-guard 守「万一写了，兜底还在」这个<strong>结果</strong>。前者让问题不发生，后者让问题发生了也能被自动发现。两层都留着。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<ol><li><strong>体检当前状态</strong>：<code>node scripts/hidden-guard.mjs --verbose</code>，逐条看哪些元素被判为安全、哪些需要兜底。</li><li><strong>确认盲区元素进来了</strong>：在输出里找 <code>#ava-img</code>。它在的话，说明通道 A 的 HTML 属性扫描生效了——这正是旧的手写清单漏掉的那个。</li><li><strong>验证 A 通道不依赖类名</strong>：临时给某个 <code>&lt;img id=&quot;x&quot; hidden&gt;</code> 加上 <code>display</code>（不带 class），重跑应报缺口。它能报，说明判据看的是属性和权重，不是类名清单。</li><li><strong>改坏复验</strong>：删掉 <code>.ava-drop [hidden]</code>，跑 <code>node scripts/hidden-guard.mjs --check</code>，应退出 1 并报 <code>#ava-img[hidden]</code>；恢复后退出 0。</li><li><strong>验 CI 接线</strong>：<code>grep hidden-guard package.json</code>，应看到 <code>--check</code> 出现在 <code>test</code> 脚本里。没接上等于白写——本地能跑、CI 不跑的脚本等于没有。</li><li><strong>验 <code>--fix</code> 的副作用</strong>：<code>--fix</code> 之后要确认 SRI 清单也变了（<code>src/assets.gen.js</code> 的哈希更新），否则新 CSS 会被 integrity 拦掉。</li></ol>
<p><a class="tag-inline" href="/tag/javascript">#javascript</a> <a class="tag-inline" href="/tag/css">#css</a> <a class="tag-inline" href="/tag/testing">#testing</a> <a class="tag-inline" href="/tag/debugging">#debugging</a></p>', '', 'tools', '14 条 hidden 兜底规则逐条都在、判据全绿，编辑器里 `<img id="ava-img" hidden>` 照样露着——因为它只有 id 没有 class，`grep 类名` 的盘点从最源头就看不见它。实测：52×52 网格里那张 50×16 的空 img 把「＋」顶到 y=25（应为 17）。换成 `scripts/hidden-guard.mjs` 自动发现：A 通道解析 HTML 的 hidden 属性（不论类名），B 通道回溯 JS 的 `.hidden=` 赋值；判定用选择器命中 + CSS 权重，`img{display:block}`(0,0,1) 压不住不补，`.ava-drop img`(0,1,1) 压得住才补。`--check` 进 npm test，改坏复验 EXIT=1。',
        '', 0, 0, 0, 1, '2027-03-31 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '按类名盘点的 hidden 清单，天生看不见没类名的元素', content = '## 结论

一张按类名列的 hidden 兜底清单，查了两轮、14 条规则全绿，编辑器里的空头像照样露在外面。原因不是规则写错，是**这张清单从源头就装不下那个元素**——`<img id="ava-img" alt="" hidden>` 没有 class，只有 id。按 `grep 类名` 盘点的方法，它根本不会出现在表里。「14 条都有兜底」这句话对它是个无效命题。

实测现象很具体：52×52 的 `.ava-drop` 网格里，那张本该隐藏的空 img 占掉第一行 50×16，「＋」号被顶到 y=25，而居中位置应该是 y=17。改完之后 `display: none`、`＋` 回到 y=17。

我把「手写类名登记表」整个换成了一个脚本 `scripts/hidden-guard.mjs`。它不再问「哪些类名要兜底」，而是自动发现「哪些元素靠 `hidden` 属性切换」，从两个通道扫：

| 通道 | 发现什么 | 例子 |
|---|---|---|
| A：HTML 字面量 | 标记里写死的 `hidden` 属性 | `<img id="ava-img" hidden>` |
| B：JS 切换点 | `x.hidden = false` 这类赋值，回溯到 `$(''id'')` / `getElementById` / `querySelector` / `createElement+className` | 搜索清空按钮 |

发现之后不是无脑补规则，而是按**选择器命中 + CSS 权重**判断：作者样式给元素写的 `display` 权重必须大于等于 UA 的 `[hidden]`（0,1,0）才会顶掉它。`img{display:block}` 权重 0,0,1，压不住，不用补；`.ava-drop img` 权重 0,1,1，压得住，必须补。权重不够的不补——CSS 预算只剩三位数，多补一条是真金白银。

`--check` 挂在 `npm test` 里，有缺口就 exit 1。改坏复验过：删掉 `.ava-drop [hidden]`，脚本报「补 `#ava-img[hidden]`」并退出 1；恢复即绿。

## 一、假绿的形状：判据的作用域小于事实的作用域

这个 bug 最值得写下来的不是修法，是它的形状。

我原来的方法是：

1. `grep -rn ''\.hidden'' public/ src/` 找出所有跟 hidden 相关的类名；
2. 按类名分组，逐个回查主表 CSS 有没有对应的 `[hidden]{display:none}` 兜底；
3. 14 条全有，判据绿。

三步都做对了，结论却是错的。错在第 1 步的作用域：`grep 类名` 只能看见**有类名**的元素。`#ava-img` 只有 id，从清单的最源头就不存在。

这类假绿和之前写过的[「断言从来没执行过」](/p/ghost-green-assertions)不是一回事。那里是异步 rejection 被同步 catch 吞了，断言压根没跑；这里是断言跑了、也绿了，但它检查的集合比真实集合小。**全绿只等于「我查过的那部分绿」**，而不等于「全站绿」。

判断一个自动检查有没有这个毛病，只需问一句：它的输入集合是怎么来的？如果是「某类名/某前缀/某模式的元素」，那么不符合这个模式的元素天然是盲区。真要覆盖全集，输入得来自更宽的事实源——DOM 属性、JS 读写点，而不是命名约定。

## 二、现象：为什么一张空图片会把「＋」顶下去

先看用户看到的东西。编辑器里的头像上传区 `.ava-drop` 是 52×52 的网格，中间一个「＋」。按设计，未上传时那张 `<img id="ava-img" hidden>` 应该是隐藏的。

实测：

| 状态 | `hidden` 属性 | computed `display` | 「＋」的 y 坐标 |
|---|---|---|---|
| 修前 | true | `block` | 25 |
| 修后 | true | `none` | 17 |

`hidden` 属性明明在，为什么 `display` 还是 `block`？因为 CSS 里写了：

```css
.ava-drop img { display: block; }
```

UA 样式表里的 `[hidden] { display: none }` 权重是 (0,1,0)，而 `.ava-drop img` 是 (0,1,1)——作者样式权重更高，把 UA 的隐藏规则顶掉了。属性还在，效果没了。这是 `hidden` 最隐蔽的失效方式：DOM 里看属性是对的，渲染出来却是可见的。

## 三、通道 A：从 HTML 字面量发现

第一个通道直接解析 HTML 标记里的 `hidden` 属性，不管元素有没有 class、叫什么名字：

```js
// 概念示意：脚本实际用 parseHtml 提取带 hidden 的起始标签
const re = /<([a-z][\w-]*)\b([^>]*)>/gi;
// 检查属性串里有没有独立的 hidden 单词，命中就记录标签名 + id + class
```

这一步能捞到 `#ava-img` 这类「只有 id、写死 hidden」的元素。它也是数量最多的一类——编辑器头像、搜索清空按钮、各种占位提示，都是模板里写死 `hidden`、JS 里改属性。

为什么不用 `document.querySelectorAll(''[hidden]'')` 在浏览器里跑？因为这是个静态检查，挂在 `npm test` 里，没有浏览器环境。脚本读的是源文件文本，用正则解析标记。这带来一个取舍：它看不见 JS 动态创建、运行时才加上 `hidden` 的元素——那部分交给通道 B。

## 四、通道 B：从 JS 切换点回溯

第二个通道扫 `.hidden =` 赋值。但光找到赋值语句还不够，得知道它操作的是哪个元素：

```js
x.hidden = false;
```

`x` 是什么？脚本做变量回溯，认四种来源：

| 来源写法 | 解析出的目标 |
|---|---|
| `$(''id'')` / `getElementById(''id'')` | `#id` |
| `querySelector(''.cls'')` | `.cls` |
| `querySelectorAll(''.cls'')` | `.cls`（批量） |
| `createElement(''div'')` + `el.className = ''x''` | `.x` |

回溯不出来的归到「未定位」，只提示、不判红。它们大多是业务对象的字段（`d.hidden = checked`），不是 DOM 元素——强行把它们当元素处理会造出一堆假红。

这个通道补上的是「模板里没有 hidden、靠 JS 切换」的元素。举个典型：某个提示条默认显示，点「知道了」之后 `tip.hidden = true`。模板里搜不到 `hidden` 字面量，通道 A 会漏，通道 B 能抓到赋值点。

## 五、判定：权重，不是「看到 hidden 就补」

发现元素之后，脚本不直接补规则——那会让规则数爆炸，还会撞上 CSS 预算。判定分两步：

1. **选择器命中**：主表里有没有 `display` 声明命中这个元素；
2. **权重比较**：这条声明的权重是否 ≥ UA 的 `[hidden]`（0,1,0）。

只有「命中且权重更高」才补。权重算法按 CSS 规则来：id 计 (1,0,0)，class/属性/伪类计 (0,1,0)，元素/伪元素计 (0,0,1)。

用 P-145 里的两个真实例子：

| 作者样式 | 权重 | 能否顶掉 `[hidden]` | 是否补 |
|---|---|---|---|
| `img { display: block }` | (0,0,1) | 不能 | 不补 |
| `.ava-drop img { display: block }` | (0,1,1) | 能 | 补 `.ava-drop [hidden]` |

补的时候提高特异性，让兜底规则压过那条 `display`：

```css
.ava-drop [hidden] { display: none; }
```

(0,1,1) 对 (0,1,1)，同权重时后写的胜出——所以脚本把补出来的规则统一放在文件**末尾**的标记区里。标记区是整块重写的，手改会被下次 `--fix` 覆盖：

```css
/* @hidden-guard begin —— 由 scripts/hidden-guard.mjs 生成，手改会被下次 --fix 覆盖 */
/* @hidden-guard end */
```

## 六、脚本怎么用

三种模式，对应三种场景：

```bash
node scripts/hidden-guard.mjs             # 体检 + 报告，不改文件
node scripts/hidden-guard.mjs --fix       # 自动补规则并重建 SRI
node scripts/hidden-guard.mjs --check     # CI：有缺口就 exit 1
node scripts/hidden-guard.mjs --verbose   # 连判定为「安全」的也逐条列出
```

`--fix` 会重建 SRI，这点很重要：补规则改的是 `public/style.css` 或主表产物，SRI 哈希必须跟着变，否则 integrity 拦掉新 CSS、整站无样式。

`--check` 挂在 `npm test` 里：

```json
"test": "... && node scripts/hidden-guard.mjs --check && ..."
```

它守的是「当前所有靠 hidden 切换的元素都有兜底」这件事。以后谁给某个带 `hidden` 的元素配了 `display`，`npm test` 当场红，不用等到有人在编辑器里发现那张空图片又露出来了。

## 七、改坏复验

新判据要验它真能抓 bug，不能只看绿。做法是人为制造缺口：

1. 从主表删掉 `.ava-drop [hidden]` 这条规则；
2. 跑 `node scripts/hidden-guard.mjs --check`；
3. 预期输出报出需要补的 `#ava-img[hidden]`，退出码 1；
4. 恢复规则，再跑，退出码 0。

我按这个流程过了一遍，红绿都符合预期。这条也算回答了「怎么证明脚本不是恒真」——它能因为规则缺失而红，说明判据真的在看规则在不在。

顺带一提，这个脚本和 `test-chat-ui.mjs` / `test-lightbox.mjs` 里的几条断言是分工关系：那几条守「`.chat-jump` / `.chat-tip` 上不许写 `display`」这个**前提**，hidden-guard 守「万一写了，兜底还在」这个**结果**。前者让问题不发生，后者让问题发生了也能被自动发现。两层都留着。

## 怎么自己验一遍

1. **体检当前状态**：`node scripts/hidden-guard.mjs --verbose`，逐条看哪些元素被判为安全、哪些需要兜底。

2. **确认盲区元素进来了**：在输出里找 `#ava-img`。它在的话，说明通道 A 的 HTML 属性扫描生效了——这正是旧的手写清单漏掉的那个。

3. **验证 A 通道不依赖类名**：临时给某个 `<img id="x" hidden>` 加上 `display`（不带 class），重跑应报缺口。它能报，说明判据看的是属性和权重，不是类名清单。

4. **改坏复验**：删掉 `.ava-drop [hidden]`，跑 `node scripts/hidden-guard.mjs --check`，应退出 1 并报 `#ava-img[hidden]`；恢复后退出 0。

5. **验 CI 接线**：`grep hidden-guard package.json`，应看到 `--check` 出现在 `test` 脚本里。没接上等于白写——本地能跑、CI 不跑的脚本等于没有。

6. **验 `--fix` 的副作用**：`--fix` 之后要确认 SRI 清单也变了（`src/assets.gen.js` 的哈希更新），否则新 CSS 会被 integrity 拦掉。

#javascript #css #testing #debugging
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一张按类名列的 hidden 兜底清单，查了两轮、14 条规则全绿，编辑器里的空头像照样露在外面。原因不是规则写错，是<strong>这张清单从源头就装不下那个元素</strong>——<code>&lt;img id=&quot;ava-img&quot; alt=&quot;&quot; hidden&gt;</code> 没有 class，只有 id。按 <code>grep 类名</code> 盘点的方法，它根本不会出现在表里。「14 条都有兜底」这句话对它是个无效命题。</p>
<p>实测现象很具体：52×52 的 <code>.ava-drop</code> 网格里，那张本该隐藏的空 img 占掉第一行 50×16，「＋」号被顶到 y=25，而居中位置应该是 y=17。改完之后 <code>display: none</code>、<code>＋</code> 回到 y=17。</p>
<p>我把「手写类名登记表」整个换成了一个脚本 <code>scripts/hidden-guard.mjs</code>。它不再问「哪些类名要兜底」，而是自动发现「哪些元素靠 <code>hidden</code> 属性切换」，从两个通道扫：</p>
<div class="table-wrap"><table><thead><tr><th>通道</th><th>发现什么</th><th>例子</th></tr></thead><tbody><tr><td>A：HTML 字面量</td><td>标记里写死的 <code>hidden</code> 属性</td><td><code>&lt;img id=&quot;ava-img&quot; hidden&gt;</code></td></tr><tr><td>B：JS 切换点</td><td><code>x.hidden = false</code> 这类赋值，回溯到 <code>$(&#39;id&#39;)</code> / <code>getElementById</code> / <code>querySelector</code> / <code>createElement+className</code></td><td>搜索清空按钮</td></tr></tbody></table></div>
<p>发现之后不是无脑补规则，而是按<strong>选择器命中 + CSS 权重</strong>判断：作者样式给元素写的 <code>display</code> 权重必须大于等于 UA 的 <code>[hidden]</code>（0,1,0）才会顶掉它。<code>img{display:block}</code> 权重 0,0,1，压不住，不用补；<code>.ava-drop img</code> 权重 0,1,1，压得住，必须补。权重不够的不补——CSS 预算只剩三位数，多补一条是真金白银。</p>
<p><code>--check</code> 挂在 <code>npm test</code> 里，有缺口就 exit 1。改坏复验过：删掉 <code>.ava-drop [hidden]</code>，脚本报「补 <code>#ava-img[hidden]</code>」并退出 1；恢复即绿。</p>
<h2 id="一-假绿的形状-判据的作用域小于事实的作用域"><a class="h-anchor" href="#一-假绿的形状-判据的作用域小于事实的作用域">#</a>一、假绿的形状：判据的作用域小于事实的作用域</h2>
<p>这个 bug 最值得写下来的不是修法，是它的形状。</p>
<p>我原来的方法是：</p>
<ol><li><code>grep -rn &#39;\.hidden&#39; public/ src/</code> 找出所有跟 hidden 相关的类名；</li><li>按类名分组，逐个回查主表 CSS 有没有对应的 <code>[hidden]{display:none}</code> 兜底；</li><li>14 条全有，判据绿。</li></ol>
<p>三步都做对了，结论却是错的。错在第 1 步的作用域：<code>grep 类名</code> 只能看见<strong>有类名</strong>的元素。<code>#ava-img</code> 只有 id，从清单的最源头就不存在。</p>
<p>这类假绿和之前写过的<a href="/p/ghost-green-assertions">「断言从来没执行过」</a>不是一回事。那里是异步 rejection 被同步 catch 吞了，断言压根没跑；这里是断言跑了、也绿了，但它检查的集合比真实集合小。<strong>全绿只等于「我查过的那部分绿」</strong>，而不等于「全站绿」。</p>
<p>判断一个自动检查有没有这个毛病，只需问一句：它的输入集合是怎么来的？如果是「某类名/某前缀/某模式的元素」，那么不符合这个模式的元素天然是盲区。真要覆盖全集，输入得来自更宽的事实源——DOM 属性、JS 读写点，而不是命名约定。</p>
<h2 id="二-现象-为什么一张空图片会把-顶下去"><a class="h-anchor" href="#二-现象-为什么一张空图片会把-顶下去">#</a>二、现象：为什么一张空图片会把「＋」顶下去</h2>
<p>先看用户看到的东西。编辑器里的头像上传区 <code>.ava-drop</code> 是 52×52 的网格，中间一个「＋」。按设计，未上传时那张 <code>&lt;img id=&quot;ava-img&quot; hidden&gt;</code> 应该是隐藏的。</p>
<p>实测：</p>
<div class="table-wrap"><table><thead><tr><th>状态</th><th><code>hidden</code> 属性</th><th>computed <code>display</code></th><th>「＋」的 y 坐标</th></tr></thead><tbody><tr><td>修前</td><td>true</td><td><code>block</code></td><td>25</td></tr><tr><td>修后</td><td>true</td><td><code>none</code></td><td>17</td></tr></tbody></table></div>
<p><code>hidden</code> 属性明明在，为什么 <code>display</code> 还是 <code>block</code>？因为 CSS 里写了：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">.ava-drop img { display: block; }</code></pre></div>
<p>UA 样式表里的 <code>[hidden] { display: none }</code> 权重是 (0,1,0)，而 <code>.ava-drop img</code> 是 (0,1,1)——作者样式权重更高，把 UA 的隐藏规则顶掉了。属性还在，效果没了。这是 <code>hidden</code> 最隐蔽的失效方式：DOM 里看属性是对的，渲染出来却是可见的。</p>
<h2 id="三-通道-a-从-html-字面量发现"><a class="h-anchor" href="#三-通道-a-从-html-字面量发现">#</a>三、通道 A：从 HTML 字面量发现</h2>
<p>第一个通道直接解析 HTML 标记里的 <code>hidden</code> 属性，不管元素有没有 class、叫什么名字：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 概念示意：脚本实际用 parseHtml 提取带 hidden 的起始标签</span>
<span class="tok-k">const</span> re = /&lt;([a-z][\w-]*)\<span class="tok-f">b</span>([^&gt;]*)&gt;/gi;
<span class="tok-c">// 检查属性串里有没有独立的 hidden 单词，命中就记录标签名 + id + class</span></code></pre></div>
<p>这一步能捞到 <code>#ava-img</code> 这类「只有 id、写死 hidden」的元素。它也是数量最多的一类——编辑器头像、搜索清空按钮、各种占位提示，都是模板里写死 <code>hidden</code>、JS 里改属性。</p>
<p>为什么不用 <code>document.querySelectorAll(&#39;[hidden]&#39;)</code> 在浏览器里跑？因为这是个静态检查，挂在 <code>npm test</code> 里，没有浏览器环境。脚本读的是源文件文本，用正则解析标记。这带来一个取舍：它看不见 JS 动态创建、运行时才加上 <code>hidden</code> 的元素——那部分交给通道 B。</p>
<h2 id="四-通道-b-从-js-切换点回溯"><a class="h-anchor" href="#四-通道-b-从-js-切换点回溯">#</a>四、通道 B：从 JS 切换点回溯</h2>
<p>第二个通道扫 <code>.hidden =</code> 赋值。但光找到赋值语句还不够，得知道它操作的是哪个元素：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">x.hidden = <span class="tok-k">false</span>;</code></pre></div>
<p><code>x</code> 是什么？脚本做变量回溯，认四种来源：</p>
<div class="table-wrap"><table><thead><tr><th>来源写法</th><th>解析出的目标</th></tr></thead><tbody><tr><td><code>$(&#39;id&#39;)</code> / <code>getElementById(&#39;id&#39;)</code></td><td><code>#id</code></td></tr><tr><td><code>querySelector(&#39;.cls&#39;)</code></td><td><code>.cls</code></td></tr><tr><td><code>querySelectorAll(&#39;.cls&#39;)</code></td><td><code>.cls</code>（批量）</td></tr><tr><td><code>createElement(&#39;div&#39;)</code> + <code>el.className = &#39;x&#39;</code></td><td><code>.x</code></td></tr></tbody></table></div>
<p>回溯不出来的归到「未定位」，只提示、不判红。它们大多是业务对象的字段（<code>d.hidden = checked</code>），不是 DOM 元素——强行把它们当元素处理会造出一堆假红。</p>
<p>这个通道补上的是「模板里没有 hidden、靠 JS 切换」的元素。举个典型：某个提示条默认显示，点「知道了」之后 <code>tip.hidden = true</code>。模板里搜不到 <code>hidden</code> 字面量，通道 A 会漏，通道 B 能抓到赋值点。</p>
<h2 id="五-判定-权重-不是-看到-hidden-就补"><a class="h-anchor" href="#五-判定-权重-不是-看到-hidden-就补">#</a>五、判定：权重，不是「看到 hidden 就补」</h2>
<p>发现元素之后，脚本不直接补规则——那会让规则数爆炸，还会撞上 CSS 预算。判定分两步：</p>
<ol><li><strong>选择器命中</strong>：主表里有没有 <code>display</code> 声明命中这个元素；</li><li><strong>权重比较</strong>：这条声明的权重是否 ≥ UA 的 <code>[hidden]</code>（0,1,0）。</li></ol>
<p>只有「命中且权重更高」才补。权重算法按 CSS 规则来：id 计 (1,0,0)，class/属性/伪类计 (0,1,0)，元素/伪元素计 (0,0,1)。</p>
<p>用 P-145 里的两个真实例子：</p>
<div class="table-wrap"><table><thead><tr><th>作者样式</th><th>权重</th><th>能否顶掉 <code>[hidden]</code></th><th>是否补</th></tr></thead><tbody><tr><td><code>img { display: block }</code></td><td>(0,0,1)</td><td>不能</td><td>不补</td></tr><tr><td><code>.ava-drop img { display: block }</code></td><td>(0,1,1)</td><td>能</td><td>补 <code>.ava-drop [hidden]</code></td></tr></tbody></table></div>
<p>补的时候提高特异性，让兜底规则压过那条 <code>display</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css">.ava-drop [hidden] { display: none; }</code></pre></div>
<p>(0,1,1) 对 (0,1,1)，同权重时后写的胜出——所以脚本把补出来的规则统一放在文件<strong>末尾</strong>的标记区里。标记区是整块重写的，手改会被下次 <code>--fix</code> 覆盖：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">css</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-css"><span class="tok-c">/* @hidden-guard begin —— 由 scripts/hidden-guard.mjs 生成，手改会被下次 --fix 覆盖 */</span>
<span class="tok-c">/* @hidden-guard end */</span></code></pre></div>
<h2 id="六-脚本怎么用"><a class="h-anchor" href="#六-脚本怎么用">#</a>六、脚本怎么用</h2>
<p>三种模式，对应三种场景：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/hidden-guard.mjs             <span class="tok-c"># 体检 + 报告，不改文件</span>
<span class="tok-k">node</span> scripts/hidden-guard.mjs --fix       <span class="tok-c"># 自动补规则并重建 SRI</span>
<span class="tok-k">node</span> scripts/hidden-guard.mjs --check     <span class="tok-c"># CI：有缺口就 exit 1</span>
<span class="tok-k">node</span> scripts/hidden-guard.mjs --verbose   <span class="tok-c"># 连判定为「安全」的也逐条列出</span></code></pre></div>
<p><code>--fix</code> 会重建 SRI，这点很重要：补规则改的是 <code>public/style.css</code> 或主表产物，SRI 哈希必须跟着变，否则 integrity 拦掉新 CSS、整站无样式。</p>
<p><code>--check</code> 挂在 <code>npm test</code> 里：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json"><span class="tok-s">&quot;test&quot;</span>: <span class="tok-s">&quot;... &amp;&amp; node scripts/hidden-guard.mjs --check &amp;&amp; ...&quot;</span></code></pre></div>
<p>它守的是「当前所有靠 hidden 切换的元素都有兜底」这件事。以后谁给某个带 <code>hidden</code> 的元素配了 <code>display</code>，<code>npm test</code> 当场红，不用等到有人在编辑器里发现那张空图片又露出来了。</p>
<h2 id="七-改坏复验"><a class="h-anchor" href="#七-改坏复验">#</a>七、改坏复验</h2>
<p>新判据要验它真能抓 bug，不能只看绿。做法是人为制造缺口：</p>
<ol><li>从主表删掉 <code>.ava-drop [hidden]</code> 这条规则；</li><li>跑 <code>node scripts/hidden-guard.mjs --check</code>；</li><li>预期输出报出需要补的 <code>#ava-img[hidden]</code>，退出码 1；</li><li>恢复规则，再跑，退出码 0。</li></ol>
<p>我按这个流程过了一遍，红绿都符合预期。这条也算回答了「怎么证明脚本不是恒真」——它能因为规则缺失而红，说明判据真的在看规则在不在。</p>
<p>顺带一提，这个脚本和 <code>test-chat-ui.mjs</code> / <code>test-lightbox.mjs</code> 里的几条断言是分工关系：那几条守「<code>.chat-jump</code> / <code>.chat-tip</code> 上不许写 <code>display</code>」这个<strong>前提</strong>，hidden-guard 守「万一写了，兜底还在」这个<strong>结果</strong>。前者让问题不发生，后者让问题发生了也能被自动发现。两层都留着。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<ol><li><strong>体检当前状态</strong>：<code>node scripts/hidden-guard.mjs --verbose</code>，逐条看哪些元素被判为安全、哪些需要兜底。</li><li><strong>确认盲区元素进来了</strong>：在输出里找 <code>#ava-img</code>。它在的话，说明通道 A 的 HTML 属性扫描生效了——这正是旧的手写清单漏掉的那个。</li><li><strong>验证 A 通道不依赖类名</strong>：临时给某个 <code>&lt;img id=&quot;x&quot; hidden&gt;</code> 加上 <code>display</code>（不带 class），重跑应报缺口。它能报，说明判据看的是属性和权重，不是类名清单。</li><li><strong>改坏复验</strong>：删掉 <code>.ava-drop [hidden]</code>，跑 <code>node scripts/hidden-guard.mjs --check</code>，应退出 1 并报 <code>#ava-img[hidden]</code>；恢复后退出 0。</li><li><strong>验 CI 接线</strong>：<code>grep hidden-guard package.json</code>，应看到 <code>--check</code> 出现在 <code>test</code> 脚本里。没接上等于白写——本地能跑、CI 不跑的脚本等于没有。</li><li><strong>验 <code>--fix</code> 的副作用</strong>：<code>--fix</code> 之后要确认 SRI 清单也变了（<code>src/assets.gen.js</code> 的哈希更新），否则新 CSS 会被 integrity 拦掉。</li></ol>
<p><a class="tag-inline" href="/tag/javascript">#javascript</a> <a class="tag-inline" href="/tag/css">#css</a> <a class="tag-inline" href="/tag/testing">#testing</a> <a class="tag-inline" href="/tag/debugging">#debugging</a></p>', cover_body = '',
                 summary = '14 条 hidden 兜底规则逐条都在、判据全绿，编辑器里 `<img id="ava-img" hidden>` 照样露着——因为它只有 id 没有 class，`grep 类名` 的盘点从最源头就看不见它。实测：52×52 网格里那张 50×16 的空 img 把「＋」顶到 y=25（应为 17）。换成 `scripts/hidden-guard.mjs` 自动发现：A 通道解析 HTML 的 hidden 属性（不论类名），B 通道回溯 JS 的 `.hidden=` 赋值；判定用选择器命中 + CSS 权重，`img{display:block}`(0,0,1) 压不住不补，`.ava-drop img`(0,1,1) 压得住才补。`--check` 进 npm test，改坏复验 EXIT=1。', category = 'tools',
                 published_at = '2027-03-31 01:00:00', updated_at = datetime('now')
  WHERE slug = 'hidden-guard-discovery';

INSERT INTO tags (name) VALUES ('javascript') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'hidden-guard-discovery' AND t.name = 'javascript';
INSERT INTO tags (name) VALUES ('css') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'hidden-guard-discovery' AND t.name = 'css';
INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'hidden-guard-discovery' AND t.name = 'testing';
INSERT INTO tags (name) VALUES ('debugging') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'hidden-guard-discovery' AND t.name = 'debugging';
