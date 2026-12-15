-- 由 scripts/seed-34-54.mjs 生成，勿手改
-- 21 篇存量全文草稿：2027-05-05 起每周三一篇（UTC 01:00 = 北京 09:00），重放幂等
-- INSERT 带 html_content / cover_body：与 src/api.js 新建路径同口径

INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('css-minimal-set-tradeoffs', '样式表也做减法：3KB 最小集的取舍与三个明说的没做', '## 结论

样式表最后没砍到 3KB。gzip 之后 37626 字节，原始 142039 字节。

有人给过我一份很完整的方案：按层拆 CSS，只留变量层和基线层，砍到首屏 8KB、gzip 3KB，再用一条 CI 断言锁死。我照着做了一轮侦察，砍不下来。

砍不下来不是执行不力。3KB 差了 12 倍——那套预算是给单页模板定的；本站这张表覆盖 455 个类名、5 套独立主题文件、后台全套、代码块、灯箱、评论、编辑器，压到 3KB 等于重写整套视觉系统，不是优化。

砍不下来，于是做了件更值得写的事：写个脚本，让它以后涨不回去。

原理很粗暴——构建后 gzip 一遍，算字节，超过预算就非零退出。但真正让它活下来的是两个细节：

**第一次运行只写基线，不失败。** 如果上手第一分钟就报红，这个脚本会在当天被注释掉。它先记住现状，从第二次起才开始守门。

**只守会变的那个字节。** 体积断言的第三条是 LF 行尾。行尾决定字节，字节决定内容哈希；本地 CRLF、CI checkout 出 LF，就会出现"本地体积绿、CI integrity 红"。这条比阈值更难想到，也最容易被当成凑数。

这跟我在[渲染器那篇](/p/editor-markdown-xss)里坚持"先转义后拼装"是同一种取舍：不做全面防护，只在会出事的地方立一道能被验证的墙。那篇是"我怎么保证不注入"，这篇是"我怎么保证不骗自己"。

所以这篇写的是**没做的三件事**，以及**真正做的一件事**。每个数字都写明口径和来源，算不出来的就说推断。

## 一、"3KB"这个数是从哪来的

方案里的算法很具体：`gzip -c public/style.css | wc -c`，超过 3072 就 fail。对应的是 96ms 渲染预算——我 11-18 那篇[Worker 渲染从 549ms 到 96ms](/p/worker-render-549-to-96)里拆过那 96ms 的去向，其中没有"下载大段 CSS"这一项，因为样式表走的是 `?v=` 内容哈希 + 一年强缓存 + 103 Early Hints，冷访问也只占一次 RTT。

这里要先把两份预算分开，不然容易鸡同鸭讲：

| 口径 | 数值 | 实测位置 |
|---|---|---|
| 样式表原始字节 | 142039 B | `wc -c public/style.css`，工作区 LF |
| gzip -9（Node zlib 口径） | 37626 B | `zlib.gzipSync(buf, {level:9}).length` |
| gzip -9（shell 口径） | 37104 B | `gzip -9 -c public/style.css \| wc -c` |
| brotli 默认档 | 30119 B | `brotli -c public/style.css \| wc -c` |
| 5 套主题 CSS 合计 | 6313 B | `public/theme/*.css` |

两个 gzip 数字差 500 字节，不是谁算错了——Node 的 `zlib.gzipSync` 和 shell 的 `gzip -9` 用的是两套实现，压缩比不同。写进断言的必须是同一套口径，否则本地绿、CI 红，这种事我今年已经踩过一次，见[CI 连红 4 次那篇](/p/crlf-sri-ci-red)。最后选了 Node 口径，因为断言本身就在 Node 里跑。

顺带一提，方案里那句"CLS 归零"也不完全准确。首页 CLS 是 0，文章页仍是 0.0147~0.0342，在 good 区间但不是零。这个数字在[CLS 从 0.0176 到 0](/p/cls-empty-slots)那篇里写清过三处空位的来源，这里不重复。

## 二、没做一：3KB 最小集

判断一条规则能不能留，方案给了三个问题：我站有这个 DOM 吗？删掉会不会 CLS 回升？它是否只服务于模板自己的示例页？这三个问题我都认，但把答案套到本站，删到最后剩下的不是 3KB，而是一个功能残缺的站。

455 个类名不是全在首屏。里面有一整套后台 `/admin` 的审计、历史、友链、评论表格，有代码块的 folded/gutter/复制按钮，有灯箱浮层，有 5 套主题各自的强调色覆盖。这些加起来占了大头，而它们服务的页面根本不在"首屏 CSS"的语境里——后台页不加载 `app.js`，灯箱到第一次点击才 `createElement`。

真正该问的不是"能不能压到 3KB"，而是**压到 3KB 之后，哪些现成功能没了**。答案很明确：全都没了。这就是取舍，不是懒。

我没有把这件事含糊过去，而是写进了 `scripts/test-css-budget.mjs` 的文件头注释：基线 142039 B / gzip 37626 B、预算 39000 B、为什么不用 3KB。以后谁想改这个阈值，得先改注释、在 commit message 里写明原因。断言锁的是"别越抄越多"，不是"达到一个本站从来没达到过的数字"。

## 三、没做二：用 grep 差集自动删样式

方案给的命令很漂亮：抓模板里出现过的 class，抓 CSS 里定义的选择器，`comm` 一下，差集就是可删清单。我实跑了，跑出 54 个"定义但没用"的类，然后逐个核了一遍——**54 个全是误判**。

举三个例子：

- `code-block`：源码里写的是 `` `<pre class="code-block${long ? '' has-ln'' : ''''}">` ``。静态扫描看到 `class="code-block` 后面跟着插值符号，把这个 token 丢掉了，于是判定这个类没人用。实际上它在 `public/md.js` 里天天输出。
- `tw-t0` ~ `tw-t9`：标签色相是按名字哈希算出来的，运行时拼成 `tw-t${hash}`。源码里永远搜不到 `tw-t0` 这个完整字符串，但 CSS 里必须有这 10 条定义。
- `site-box`：是编辑器里 `<section class="view view-card" id="site-box">`，类名在 `class` 里、选择器在 `#id` 上，两套抽取规则各看一半，交集对不上。

这个误判不是实现细节问题，是方法本身不适配本站的渲染方式。本站大量 class 是 SSR 模板字符串拼出来的，`grep` 看的是源码文本，浏览器看的是渲染后的 DOM，两者之间隔着一层插值。按那份清单删，删掉的恰好是动态生成、搜不到字面量的那部分——也就是最不该动的部分。

所以差集只用来**读**，不用来**删**。它是很好的体检报告，是很坏的手术刀。

## 四、没做三：Web Font、`light-dark()`、统一强调色

这三项都是"看着高级、实际是回归源"的类型，各自有不同的代价。

**Web Font。** 方案说如果一定要用，用 `size-adjust` + `ascent-override` 做度量匹配。这是对的，但前提是你得先有一个必须用的字。本站正文走系统字体栈（`--sans` / `--serif` / `--mono` 三个变量，5 套主题各自覆盖），中文字体自托管的体积代价不可逆——一套常用中文字库动辄几 MB，且加载时机不受你控制，度量匹配只能减轻 CLS，不能让它回到零。没有非用不可的理由，就不引入这个变量。

**`color-scheme: light dark` + `light-dark()`。** 方案里说"别靠 JS 切换，还能省一段阻塞脚本和闪烁"。本站现在是 7 套可选主题（亮/暗 + 5 个主题文件），切换靠临时 class + `transitionend` 兜底，见[主题切换只闪一下](/p/theme-transition-class)。换成 `light-dark()` 等于把 7 套压回 2 套，省下的那段 JS 不到 1KB，代价是砍掉 5 套主题。不划算。

**统一强调色。** 这个本站其实已经做了，只是形态不同：强调色只落在当前导航项、标签 hover、目录高亮三处，其余胶囊一律中性描边。标签的色相是按名字哈希的 5px 圆点、不参与胶囊底色——这是 11 月视觉收敛后定下的，多标签同屏上色会互相打架。再加一个统一强调色，等于把刚收敛掉的冲突请回来。

## 五、真正做的：两道断言

最后落地的只有两道守门，都在 commit `5d096a6`。

**第一道：体积预算**（`scripts/test-css-budget.mjs`，接进 `npm test`）

```text
主样式 gzip -9 37626 B ≤ 预算 39000 B
5 套主题共 6313 B ≤ 预算 7000 B
主样式为 LF 行尾（体积口径与 CI checkout 一致）
```

余量 3.7%。初版我设的是 38000，只留 1%——跑通之后立刻发现这数字会变成噪音，以后动一行 CSS 就红，红几次人就会把它调大，阈值就形同虚设。改成 39000 是为了让它真能挡住"整份模板拷进来"那种量级的变化，同时不挡正常迭代。

第三条 LF 断言不是凑数。行尾决定字节，字节决定内容哈希，这件事在[CRLF 那篇](/p/crlf-sri-ci-red)里已经写过一遍。

**第二道：computed style 基线**（`scripts/check-css-baseline.mjs`，接进 CI 浏览器断言）

```text
body 背景不透明（rgba 的 alpha === 1）
h1 字号 ≥ 24px
--accent 有值
主样式表已加载
```

阈值按实测定，不按建议定。方案写的是"h1 ≥ 28px"，但本站首页 h1 实测就是 **27px**，文章页 30px——照抄 28px，CI 第一次就红，然后我会被迫去改字号，改字号就改布局，这就从"加断言"滑向"为了断言改样式"了。取 24px 的理由是：CSS 全部加载失败时，h1 回落到浏览器默认 16px，24px 这条线能抓到；正常状态离它有 3px 以上余量，不会误报。

背景只断 alpha，不断具体颜色。本地 CI 是亮色 `rgb(247,249,254)`，线上是暗色 `rgb(24,23,29)`，两边都验过。绑死颜色值会让断言跟主题走，主题一换就红——那是把回归检测变成了主题检测。

这两条断言在真实浏览器里跑（不是解析 CSS 文本），因为 CSS 加载失败、变量被覆盖、样式表 404 这几种情况，解析文本看不出来，只有 computed style 能抓到。这和[结构化数据自指](/p/ld-self-reference)那篇是同一套思路：能断言的就别靠人眼。

## 六、字体这一条线也已经是收口状态

方案里说中英混排字体是"唯一还能明显提升质感的变量"。核过现状之后，我的判断是：这条线也已经收口了，不需要再动。

- 正文系统字体栈，无 `@font-face`，无 Google Fonts，无 `@import`。线上首屏"无第三方子资源"本来就有断言守着（`check-live` 85 条之一），新增任何外部字体请求都会红。
- 数字对齐已经做了：`body.editor-page, body.stat-page` 上 `tabular-nums lining-nums`，阅读进度的百分比单独也有。正文段落用了 `font-feature-settings: kern/liga`，标题 `text-wrap: balance`，正文和列表 `text-wrap: pretty`。
- `pretty` 只作用在正文，没挂到代码块——代码块需要缩进对齐，挂上去会破坏对齐。这条边界方案里也提了，我们落地时就是这么做的。

没有要补的，就不补。"省掉的全是等待"这句话反过来也成立：加进去的每一条外部请求，都是一个新的等待点。

## 七、停手

到这一轮，工程侧的指标是：TTFB P50 215ms、首页 LCP 桌面 244ms / 移动 852~964ms、`npm test` 全绿、`check:live` 85/85、27 条 XSS 探针快照、样式体积与 computed style 两道新断言。继续抠 CSS 的边际收益已经趋近于零。

剩下的短板不在样式，在内容——18 篇里的实测数字散在各处，没有一张能检索的对照表。哪些数字是实测、哪些是推断、采集脚本在哪、口径是什么，现在要靠翻文章才能找到。那才是别人抄不走的东西，也是下一步真正值得做的事。

这篇的取舍写在这里，是为了以后有人问"为什么你的 CSS 不按 3KB 标准做"时，不用再解释一遍。明说的没做，也是一种交付。

#css #performance #testing #debugging
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>样式表最后没砍到 3KB。gzip 之后 37626 字节，原始 142039 字节。</p>
<p>有人给过我一份很完整的方案：按层拆 CSS，只留变量层和基线层，砍到首屏 8KB、gzip 3KB，再用一条 CI 断言锁死。我照着做了一轮侦察，砍不下来。</p>
<p>砍不下来不是执行不力。3KB 差了 12 倍——那套预算是给单页模板定的；本站这张表覆盖 455 个类名、5 套独立主题文件、后台全套、代码块、灯箱、评论、编辑器，压到 3KB 等于重写整套视觉系统，不是优化。</p>
<p>砍不下来，于是做了件更值得写的事：写个脚本，让它以后涨不回去。</p>
<p>原理很粗暴——构建后 gzip 一遍，算字节，超过预算就非零退出。但真正让它活下来的是两个细节：</p>
<p><strong>第一次运行只写基线，不失败。</strong> 如果上手第一分钟就报红，这个脚本会在当天被注释掉。它先记住现状，从第二次起才开始守门。</p>
<p><strong>只守会变的那个字节。</strong> 体积断言的第三条是 LF 行尾。行尾决定字节，字节决定内容哈希；本地 CRLF、CI checkout 出 LF，就会出现&quot;本地体积绿、CI integrity 红&quot;。这条比阈值更难想到，也最容易被当成凑数。</p>
<p>这跟我在<a href="/p/editor-markdown-xss">渲染器那篇</a>里坚持&quot;先转义后拼装&quot;是同一种取舍：不做全面防护，只在会出事的地方立一道能被验证的墙。那篇是&quot;我怎么保证不注入&quot;，这篇是&quot;我怎么保证不骗自己&quot;。</p>
<p>所以这篇写的是<strong>没做的三件事</strong>，以及<strong>真正做的一件事</strong>。每个数字都写明口径和来源，算不出来的就说推断。</p>
<h2 id="一-3kb-这个数是从哪来的"><a class="h-anchor" href="#一-3kb-这个数是从哪来的">#</a>一、&quot;3KB&quot;这个数是从哪来的</h2>
<p>方案里的算法很具体：<code>gzip -c public/style.css | wc -c</code>，超过 3072 就 fail。对应的是 96ms 渲染预算——我 11-18 那篇<a href="/p/worker-render-549-to-96">Worker 渲染从 549ms 到 96ms</a>里拆过那 96ms 的去向，其中没有&quot;下载大段 CSS&quot;这一项，因为样式表走的是 <code>?v=</code> 内容哈希 + 一年强缓存 + 103 Early Hints，冷访问也只占一次 RTT。</p>
<p>这里要先把两份预算分开，不然容易鸡同鸭讲：</p>
<div class="table-wrap"><table><thead><tr><th>口径</th><th>数值</th><th>实测位置</th></tr></thead><tbody><tr><td>样式表原始字节</td><td>142039 B</td><td><code>wc -c public/style.css</code>，工作区 LF</td></tr><tr><td>gzip -9（Node zlib 口径）</td><td>37626 B</td><td><code>zlib.gzipSync(buf, {level:9}).length</code></td></tr><tr><td>gzip -9（shell 口径）</td><td>37104 B</td><td>`gzip -9 -c public/style.css \</td><td>wc -c`</td></tr><tr><td>brotli 默认档</td><td>30119 B</td><td>`brotli -c public/style.css \</td><td>wc -c`</td></tr><tr><td>5 套主题 CSS 合计</td><td>6313 B</td><td><code>public/theme/*.css</code></td></tr></tbody></table></div>
<p>两个 gzip 数字差 500 字节，不是谁算错了——Node 的 <code>zlib.gzipSync</code> 和 shell 的 <code>gzip -9</code> 用的是两套实现，压缩比不同。写进断言的必须是同一套口径，否则本地绿、CI 红，这种事我今年已经踩过一次，见<a href="/p/crlf-sri-ci-red">CI 连红 4 次那篇</a>。最后选了 Node 口径，因为断言本身就在 Node 里跑。</p>
<p>顺带一提，方案里那句&quot;CLS 归零&quot;也不完全准确。首页 CLS 是 0，文章页仍是 0.0147~0.0342，在 good 区间但不是零。这个数字在<a href="/p/cls-empty-slots">CLS 从 0.0176 到 0</a>那篇里写清过三处空位的来源，这里不重复。</p>
<h2 id="二-没做一-3kb-最小集"><a class="h-anchor" href="#二-没做一-3kb-最小集">#</a>二、没做一：3KB 最小集</h2>
<p>判断一条规则能不能留，方案给了三个问题：我站有这个 DOM 吗？删掉会不会 CLS 回升？它是否只服务于模板自己的示例页？这三个问题我都认，但把答案套到本站，删到最后剩下的不是 3KB，而是一个功能残缺的站。</p>
<p>455 个类名不是全在首屏。里面有一整套后台 <code>/admin</code> 的审计、历史、友链、评论表格，有代码块的 folded/gutter/复制按钮，有灯箱浮层，有 5 套主题各自的强调色覆盖。这些加起来占了大头，而它们服务的页面根本不在&quot;首屏 CSS&quot;的语境里——后台页不加载 <code>app.js</code>，灯箱到第一次点击才 <code>createElement</code>。</p>
<p>真正该问的不是&quot;能不能压到 3KB&quot;，而是<strong>压到 3KB 之后，哪些现成功能没了</strong>。答案很明确：全都没了。这就是取舍，不是懒。</p>
<p>我没有把这件事含糊过去，而是写进了 <code>scripts/test-css-budget.mjs</code> 的文件头注释：基线 142039 B / gzip 37626 B、预算 39000 B、为什么不用 3KB。以后谁想改这个阈值，得先改注释、在 commit message 里写明原因。断言锁的是&quot;别越抄越多&quot;，不是&quot;达到一个本站从来没达到过的数字&quot;。</p>
<h2 id="三-没做二-用-grep-差集自动删样式"><a class="h-anchor" href="#三-没做二-用-grep-差集自动删样式">#</a>三、没做二：用 grep 差集自动删样式</h2>
<p>方案给的命令很漂亮：抓模板里出现过的 class，抓 CSS 里定义的选择器，<code>comm</code> 一下，差集就是可删清单。我实跑了，跑出 54 个&quot;定义但没用&quot;的类，然后逐个核了一遍——<strong>54 个全是误判</strong>。</p>
<p>举三个例子：</p>
<ul><li><code>code-block</code>：源码里写的是 `<code> </code>&lt;pre class=&quot;code-block${long ? &#39; has-ln&#39; : &#39;&#39;}&quot;&gt;<code> </code><code>。静态扫描看到 </code>class=&quot;code-block<code> 后面跟着插值符号，把这个 token 丢掉了，于是判定这个类没人用。实际上它在 </code>public/md.js` 里天天输出。</li><li><code>tw-t0</code> ~ <code>tw-t9</code>：标签色相是按名字哈希算出来的，运行时拼成 <code>tw-t${hash}</code>。源码里永远搜不到 <code>tw-t0</code> 这个完整字符串，但 CSS 里必须有这 10 条定义。</li><li><code>site-box</code>：是编辑器里 <code>&lt;section class=&quot;view view-card&quot; id=&quot;site-box&quot;&gt;</code>，类名在 <code>class</code> 里、选择器在 <code>#id</code> 上，两套抽取规则各看一半，交集对不上。</li></ul>
<p>这个误判不是实现细节问题，是方法本身不适配本站的渲染方式。本站大量 class 是 SSR 模板字符串拼出来的，<code>grep</code> 看的是源码文本，浏览器看的是渲染后的 DOM，两者之间隔着一层插值。按那份清单删，删掉的恰好是动态生成、搜不到字面量的那部分——也就是最不该动的部分。</p>
<p>所以差集只用来<strong>读</strong>，不用来<strong>删</strong>。它是很好的体检报告，是很坏的手术刀。</p>
<h2 id="四-没做三-web-font-light-dark-统一强调色"><a class="h-anchor" href="#四-没做三-web-font-light-dark-统一强调色">#</a>四、没做三：Web Font、<code>light-dark()</code>、统一强调色</h2>
<p>这三项都是&quot;看着高级、实际是回归源&quot;的类型，各自有不同的代价。</p>
<p><strong>Web Font。</strong> 方案说如果一定要用，用 <code>size-adjust</code> + <code>ascent-override</code> 做度量匹配。这是对的，但前提是你得先有一个必须用的字。本站正文走系统字体栈（<code>--sans</code> / <code>--serif</code> / <code>--mono</code> 三个变量，5 套主题各自覆盖），中文字体自托管的体积代价不可逆——一套常用中文字库动辄几 MB，且加载时机不受你控制，度量匹配只能减轻 CLS，不能让它回到零。没有非用不可的理由，就不引入这个变量。</p>
<p><strong><code>color-scheme: light dark</code> + <code>light-dark()</code>。</strong> 方案里说&quot;别靠 JS 切换，还能省一段阻塞脚本和闪烁&quot;。本站现在是 7 套可选主题（亮/暗 + 5 个主题文件），切换靠临时 class + <code>transitionend</code> 兜底，见<a href="/p/theme-transition-class">主题切换只闪一下</a>。换成 <code>light-dark()</code> 等于把 7 套压回 2 套，省下的那段 JS 不到 1KB，代价是砍掉 5 套主题。不划算。</p>
<p><strong>统一强调色。</strong> 这个本站其实已经做了，只是形态不同：强调色只落在当前导航项、标签 hover、目录高亮三处，其余胶囊一律中性描边。标签的色相是按名字哈希的 5px 圆点、不参与胶囊底色——这是 11 月视觉收敛后定下的，多标签同屏上色会互相打架。再加一个统一强调色，等于把刚收敛掉的冲突请回来。</p>
<h2 id="五-真正做的-两道断言"><a class="h-anchor" href="#五-真正做的-两道断言">#</a>五、真正做的：两道断言</h2>
<p>最后落地的只有两道守门，都在 commit <code>5d096a6</code>。</p>
<p><strong>第一道：体积预算</strong>（<code>scripts/test-css-budget.mjs</code>，接进 <code>npm test</code>）</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">主样式 gzip -9 37626 B ≤ 预算 39000 B
5 套主题共 6313 B ≤ 预算 7000 B
主样式为 LF 行尾（体积口径与 CI checkout 一致）</code></pre></div>
<p>余量 3.7%。初版我设的是 38000，只留 1%——跑通之后立刻发现这数字会变成噪音，以后动一行 CSS 就红，红几次人就会把它调大，阈值就形同虚设。改成 39000 是为了让它真能挡住&quot;整份模板拷进来&quot;那种量级的变化，同时不挡正常迭代。</p>
<p>第三条 LF 断言不是凑数。行尾决定字节，字节决定内容哈希，这件事在<a href="/p/crlf-sri-ci-red">CRLF 那篇</a>里已经写过一遍。</p>
<p><strong>第二道：computed style 基线</strong>（<code>scripts/check-css-baseline.mjs</code>，接进 CI 浏览器断言）</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">body 背景不透明（rgba 的 alpha === 1）
h1 字号 ≥ 24px
--accent 有值
主样式表已加载</code></pre></div>
<p>阈值按实测定，不按建议定。方案写的是&quot;h1 ≥ 28px&quot;，但本站首页 h1 实测就是 <strong>27px</strong>，文章页 30px——照抄 28px，CI 第一次就红，然后我会被迫去改字号，改字号就改布局，这就从&quot;加断言&quot;滑向&quot;为了断言改样式&quot;了。取 24px 的理由是：CSS 全部加载失败时，h1 回落到浏览器默认 16px，24px 这条线能抓到；正常状态离它有 3px 以上余量，不会误报。</p>
<p>背景只断 alpha，不断具体颜色。本地 CI 是亮色 <code>rgb(247,249,254)</code>，线上是暗色 <code>rgb(24,23,29)</code>，两边都验过。绑死颜色值会让断言跟主题走，主题一换就红——那是把回归检测变成了主题检测。</p>
<p>这两条断言在真实浏览器里跑（不是解析 CSS 文本），因为 CSS 加载失败、变量被覆盖、样式表 404 这几种情况，解析文本看不出来，只有 computed style 能抓到。这和<a href="/p/ld-self-reference">结构化数据自指</a>那篇是同一套思路：能断言的就别靠人眼。</p>
<h2 id="六-字体这一条线也已经是收口状态"><a class="h-anchor" href="#六-字体这一条线也已经是收口状态">#</a>六、字体这一条线也已经是收口状态</h2>
<p>方案里说中英混排字体是&quot;唯一还能明显提升质感的变量&quot;。核过现状之后，我的判断是：这条线也已经收口了，不需要再动。</p>
<ul><li>正文系统字体栈，无 <code>@font-face</code>，无 Google Fonts，无 <code>@import</code>。线上首屏&quot;无第三方子资源&quot;本来就有断言守着（<code>check-live</code> 85 条之一），新增任何外部字体请求都会红。</li><li>数字对齐已经做了：<code>body.editor-page, body.stat-page</code> 上 <code>tabular-nums lining-nums</code>，阅读进度的百分比单独也有。正文段落用了 <code>font-feature-settings: kern/liga</code>，标题 <code>text-wrap: balance</code>，正文和列表 <code>text-wrap: pretty</code>。</li><li><code>pretty</code> 只作用在正文，没挂到代码块——代码块需要缩进对齐，挂上去会破坏对齐。这条边界方案里也提了，我们落地时就是这么做的。</li></ul>
<p>没有要补的，就不补。&quot;省掉的全是等待&quot;这句话反过来也成立：加进去的每一条外部请求，都是一个新的等待点。</p>
<h2 id="七-停手"><a class="h-anchor" href="#七-停手">#</a>七、停手</h2>
<p>到这一轮，工程侧的指标是：TTFB P50 215ms、首页 LCP 桌面 244ms / 移动 852~964ms、<code>npm test</code> 全绿、<code>check:live</code> 85/85、27 条 XSS 探针快照、样式体积与 computed style 两道新断言。继续抠 CSS 的边际收益已经趋近于零。</p>
<p>剩下的短板不在样式，在内容——18 篇里的实测数字散在各处，没有一张能检索的对照表。哪些数字是实测、哪些是推断、采集脚本在哪、口径是什么，现在要靠翻文章才能找到。那才是别人抄不走的东西，也是下一步真正值得做的事。</p>
<p>这篇的取舍写在这里，是为了以后有人问&quot;为什么你的 CSS 不按 3KB 标准做&quot;时，不用再解释一遍。明说的没做，也是一种交付。</p>
<p><a class="tag-inline" href="/tag/css">#css</a> <a class="tag-inline" href="/tag/performance">#performance</a> <a class="tag-inline" href="/tag/testing">#testing</a> <a class="tag-inline" href="/tag/debugging">#debugging</a></p>', '', 'log', '一份把 CSS 砍到首屏 8KB、gzip 3KB 的方案摆在面前，照着侦察一轮后发现砍不下来——本站 gzip 实测 37626 字节，差 12 倍。差集法找出的 54 个"死类"全是 SSR 插值类名误判。于是改成写好脚本让体积涨不回去：构建后 gzip 算字节、超预算非零退出，第一次只写基线不失败。',
        '', 0, 0, 0, 1, '2027-05-05 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '样式表也做减法：3KB 最小集的取舍与三个明说的没做', content = '## 结论

样式表最后没砍到 3KB。gzip 之后 37626 字节，原始 142039 字节。

有人给过我一份很完整的方案：按层拆 CSS，只留变量层和基线层，砍到首屏 8KB、gzip 3KB，再用一条 CI 断言锁死。我照着做了一轮侦察，砍不下来。

砍不下来不是执行不力。3KB 差了 12 倍——那套预算是给单页模板定的；本站这张表覆盖 455 个类名、5 套独立主题文件、后台全套、代码块、灯箱、评论、编辑器，压到 3KB 等于重写整套视觉系统，不是优化。

砍不下来，于是做了件更值得写的事：写个脚本，让它以后涨不回去。

原理很粗暴——构建后 gzip 一遍，算字节，超过预算就非零退出。但真正让它活下来的是两个细节：

**第一次运行只写基线，不失败。** 如果上手第一分钟就报红，这个脚本会在当天被注释掉。它先记住现状，从第二次起才开始守门。

**只守会变的那个字节。** 体积断言的第三条是 LF 行尾。行尾决定字节，字节决定内容哈希；本地 CRLF、CI checkout 出 LF，就会出现"本地体积绿、CI integrity 红"。这条比阈值更难想到，也最容易被当成凑数。

这跟我在[渲染器那篇](/p/editor-markdown-xss)里坚持"先转义后拼装"是同一种取舍：不做全面防护，只在会出事的地方立一道能被验证的墙。那篇是"我怎么保证不注入"，这篇是"我怎么保证不骗自己"。

所以这篇写的是**没做的三件事**，以及**真正做的一件事**。每个数字都写明口径和来源，算不出来的就说推断。

## 一、"3KB"这个数是从哪来的

方案里的算法很具体：`gzip -c public/style.css | wc -c`，超过 3072 就 fail。对应的是 96ms 渲染预算——我 11-18 那篇[Worker 渲染从 549ms 到 96ms](/p/worker-render-549-to-96)里拆过那 96ms 的去向，其中没有"下载大段 CSS"这一项，因为样式表走的是 `?v=` 内容哈希 + 一年强缓存 + 103 Early Hints，冷访问也只占一次 RTT。

这里要先把两份预算分开，不然容易鸡同鸭讲：

| 口径 | 数值 | 实测位置 |
|---|---|---|
| 样式表原始字节 | 142039 B | `wc -c public/style.css`，工作区 LF |
| gzip -9（Node zlib 口径） | 37626 B | `zlib.gzipSync(buf, {level:9}).length` |
| gzip -9（shell 口径） | 37104 B | `gzip -9 -c public/style.css \| wc -c` |
| brotli 默认档 | 30119 B | `brotli -c public/style.css \| wc -c` |
| 5 套主题 CSS 合计 | 6313 B | `public/theme/*.css` |

两个 gzip 数字差 500 字节，不是谁算错了——Node 的 `zlib.gzipSync` 和 shell 的 `gzip -9` 用的是两套实现，压缩比不同。写进断言的必须是同一套口径，否则本地绿、CI 红，这种事我今年已经踩过一次，见[CI 连红 4 次那篇](/p/crlf-sri-ci-red)。最后选了 Node 口径，因为断言本身就在 Node 里跑。

顺带一提，方案里那句"CLS 归零"也不完全准确。首页 CLS 是 0，文章页仍是 0.0147~0.0342，在 good 区间但不是零。这个数字在[CLS 从 0.0176 到 0](/p/cls-empty-slots)那篇里写清过三处空位的来源，这里不重复。

## 二、没做一：3KB 最小集

判断一条规则能不能留，方案给了三个问题：我站有这个 DOM 吗？删掉会不会 CLS 回升？它是否只服务于模板自己的示例页？这三个问题我都认，但把答案套到本站，删到最后剩下的不是 3KB，而是一个功能残缺的站。

455 个类名不是全在首屏。里面有一整套后台 `/admin` 的审计、历史、友链、评论表格，有代码块的 folded/gutter/复制按钮，有灯箱浮层，有 5 套主题各自的强调色覆盖。这些加起来占了大头，而它们服务的页面根本不在"首屏 CSS"的语境里——后台页不加载 `app.js`，灯箱到第一次点击才 `createElement`。

真正该问的不是"能不能压到 3KB"，而是**压到 3KB 之后，哪些现成功能没了**。答案很明确：全都没了。这就是取舍，不是懒。

我没有把这件事含糊过去，而是写进了 `scripts/test-css-budget.mjs` 的文件头注释：基线 142039 B / gzip 37626 B、预算 39000 B、为什么不用 3KB。以后谁想改这个阈值，得先改注释、在 commit message 里写明原因。断言锁的是"别越抄越多"，不是"达到一个本站从来没达到过的数字"。

## 三、没做二：用 grep 差集自动删样式

方案给的命令很漂亮：抓模板里出现过的 class，抓 CSS 里定义的选择器，`comm` 一下，差集就是可删清单。我实跑了，跑出 54 个"定义但没用"的类，然后逐个核了一遍——**54 个全是误判**。

举三个例子：

- `code-block`：源码里写的是 `` `<pre class="code-block${long ? '' has-ln'' : ''''}">` ``。静态扫描看到 `class="code-block` 后面跟着插值符号，把这个 token 丢掉了，于是判定这个类没人用。实际上它在 `public/md.js` 里天天输出。
- `tw-t0` ~ `tw-t9`：标签色相是按名字哈希算出来的，运行时拼成 `tw-t${hash}`。源码里永远搜不到 `tw-t0` 这个完整字符串，但 CSS 里必须有这 10 条定义。
- `site-box`：是编辑器里 `<section class="view view-card" id="site-box">`，类名在 `class` 里、选择器在 `#id` 上，两套抽取规则各看一半，交集对不上。

这个误判不是实现细节问题，是方法本身不适配本站的渲染方式。本站大量 class 是 SSR 模板字符串拼出来的，`grep` 看的是源码文本，浏览器看的是渲染后的 DOM，两者之间隔着一层插值。按那份清单删，删掉的恰好是动态生成、搜不到字面量的那部分——也就是最不该动的部分。

所以差集只用来**读**，不用来**删**。它是很好的体检报告，是很坏的手术刀。

## 四、没做三：Web Font、`light-dark()`、统一强调色

这三项都是"看着高级、实际是回归源"的类型，各自有不同的代价。

**Web Font。** 方案说如果一定要用，用 `size-adjust` + `ascent-override` 做度量匹配。这是对的，但前提是你得先有一个必须用的字。本站正文走系统字体栈（`--sans` / `--serif` / `--mono` 三个变量，5 套主题各自覆盖），中文字体自托管的体积代价不可逆——一套常用中文字库动辄几 MB，且加载时机不受你控制，度量匹配只能减轻 CLS，不能让它回到零。没有非用不可的理由，就不引入这个变量。

**`color-scheme: light dark` + `light-dark()`。** 方案里说"别靠 JS 切换，还能省一段阻塞脚本和闪烁"。本站现在是 7 套可选主题（亮/暗 + 5 个主题文件），切换靠临时 class + `transitionend` 兜底，见[主题切换只闪一下](/p/theme-transition-class)。换成 `light-dark()` 等于把 7 套压回 2 套，省下的那段 JS 不到 1KB，代价是砍掉 5 套主题。不划算。

**统一强调色。** 这个本站其实已经做了，只是形态不同：强调色只落在当前导航项、标签 hover、目录高亮三处，其余胶囊一律中性描边。标签的色相是按名字哈希的 5px 圆点、不参与胶囊底色——这是 11 月视觉收敛后定下的，多标签同屏上色会互相打架。再加一个统一强调色，等于把刚收敛掉的冲突请回来。

## 五、真正做的：两道断言

最后落地的只有两道守门，都在 commit `5d096a6`。

**第一道：体积预算**（`scripts/test-css-budget.mjs`，接进 `npm test`）

```text
主样式 gzip -9 37626 B ≤ 预算 39000 B
5 套主题共 6313 B ≤ 预算 7000 B
主样式为 LF 行尾（体积口径与 CI checkout 一致）
```

余量 3.7%。初版我设的是 38000，只留 1%——跑通之后立刻发现这数字会变成噪音，以后动一行 CSS 就红，红几次人就会把它调大，阈值就形同虚设。改成 39000 是为了让它真能挡住"整份模板拷进来"那种量级的变化，同时不挡正常迭代。

第三条 LF 断言不是凑数。行尾决定字节，字节决定内容哈希，这件事在[CRLF 那篇](/p/crlf-sri-ci-red)里已经写过一遍。

**第二道：computed style 基线**（`scripts/check-css-baseline.mjs`，接进 CI 浏览器断言）

```text
body 背景不透明（rgba 的 alpha === 1）
h1 字号 ≥ 24px
--accent 有值
主样式表已加载
```

阈值按实测定，不按建议定。方案写的是"h1 ≥ 28px"，但本站首页 h1 实测就是 **27px**，文章页 30px——照抄 28px，CI 第一次就红，然后我会被迫去改字号，改字号就改布局，这就从"加断言"滑向"为了断言改样式"了。取 24px 的理由是：CSS 全部加载失败时，h1 回落到浏览器默认 16px，24px 这条线能抓到；正常状态离它有 3px 以上余量，不会误报。

背景只断 alpha，不断具体颜色。本地 CI 是亮色 `rgb(247,249,254)`，线上是暗色 `rgb(24,23,29)`，两边都验过。绑死颜色值会让断言跟主题走，主题一换就红——那是把回归检测变成了主题检测。

这两条断言在真实浏览器里跑（不是解析 CSS 文本），因为 CSS 加载失败、变量被覆盖、样式表 404 这几种情况，解析文本看不出来，只有 computed style 能抓到。这和[结构化数据自指](/p/ld-self-reference)那篇是同一套思路：能断言的就别靠人眼。

## 六、字体这一条线也已经是收口状态

方案里说中英混排字体是"唯一还能明显提升质感的变量"。核过现状之后，我的判断是：这条线也已经收口了，不需要再动。

- 正文系统字体栈，无 `@font-face`，无 Google Fonts，无 `@import`。线上首屏"无第三方子资源"本来就有断言守着（`check-live` 85 条之一），新增任何外部字体请求都会红。
- 数字对齐已经做了：`body.editor-page, body.stat-page` 上 `tabular-nums lining-nums`，阅读进度的百分比单独也有。正文段落用了 `font-feature-settings: kern/liga`，标题 `text-wrap: balance`，正文和列表 `text-wrap: pretty`。
- `pretty` 只作用在正文，没挂到代码块——代码块需要缩进对齐，挂上去会破坏对齐。这条边界方案里也提了，我们落地时就是这么做的。

没有要补的，就不补。"省掉的全是等待"这句话反过来也成立：加进去的每一条外部请求，都是一个新的等待点。

## 七、停手

到这一轮，工程侧的指标是：TTFB P50 215ms、首页 LCP 桌面 244ms / 移动 852~964ms、`npm test` 全绿、`check:live` 85/85、27 条 XSS 探针快照、样式体积与 computed style 两道新断言。继续抠 CSS 的边际收益已经趋近于零。

剩下的短板不在样式，在内容——18 篇里的实测数字散在各处，没有一张能检索的对照表。哪些数字是实测、哪些是推断、采集脚本在哪、口径是什么，现在要靠翻文章才能找到。那才是别人抄不走的东西，也是下一步真正值得做的事。

这篇的取舍写在这里，是为了以后有人问"为什么你的 CSS 不按 3KB 标准做"时，不用再解释一遍。明说的没做，也是一种交付。

#css #performance #testing #debugging
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>样式表最后没砍到 3KB。gzip 之后 37626 字节，原始 142039 字节。</p>
<p>有人给过我一份很完整的方案：按层拆 CSS，只留变量层和基线层，砍到首屏 8KB、gzip 3KB，再用一条 CI 断言锁死。我照着做了一轮侦察，砍不下来。</p>
<p>砍不下来不是执行不力。3KB 差了 12 倍——那套预算是给单页模板定的；本站这张表覆盖 455 个类名、5 套独立主题文件、后台全套、代码块、灯箱、评论、编辑器，压到 3KB 等于重写整套视觉系统，不是优化。</p>
<p>砍不下来，于是做了件更值得写的事：写个脚本，让它以后涨不回去。</p>
<p>原理很粗暴——构建后 gzip 一遍，算字节，超过预算就非零退出。但真正让它活下来的是两个细节：</p>
<p><strong>第一次运行只写基线，不失败。</strong> 如果上手第一分钟就报红，这个脚本会在当天被注释掉。它先记住现状，从第二次起才开始守门。</p>
<p><strong>只守会变的那个字节。</strong> 体积断言的第三条是 LF 行尾。行尾决定字节，字节决定内容哈希；本地 CRLF、CI checkout 出 LF，就会出现&quot;本地体积绿、CI integrity 红&quot;。这条比阈值更难想到，也最容易被当成凑数。</p>
<p>这跟我在<a href="/p/editor-markdown-xss">渲染器那篇</a>里坚持&quot;先转义后拼装&quot;是同一种取舍：不做全面防护，只在会出事的地方立一道能被验证的墙。那篇是&quot;我怎么保证不注入&quot;，这篇是&quot;我怎么保证不骗自己&quot;。</p>
<p>所以这篇写的是<strong>没做的三件事</strong>，以及<strong>真正做的一件事</strong>。每个数字都写明口径和来源，算不出来的就说推断。</p>
<h2 id="一-3kb-这个数是从哪来的"><a class="h-anchor" href="#一-3kb-这个数是从哪来的">#</a>一、&quot;3KB&quot;这个数是从哪来的</h2>
<p>方案里的算法很具体：<code>gzip -c public/style.css | wc -c</code>，超过 3072 就 fail。对应的是 96ms 渲染预算——我 11-18 那篇<a href="/p/worker-render-549-to-96">Worker 渲染从 549ms 到 96ms</a>里拆过那 96ms 的去向，其中没有&quot;下载大段 CSS&quot;这一项，因为样式表走的是 <code>?v=</code> 内容哈希 + 一年强缓存 + 103 Early Hints，冷访问也只占一次 RTT。</p>
<p>这里要先把两份预算分开，不然容易鸡同鸭讲：</p>
<div class="table-wrap"><table><thead><tr><th>口径</th><th>数值</th><th>实测位置</th></tr></thead><tbody><tr><td>样式表原始字节</td><td>142039 B</td><td><code>wc -c public/style.css</code>，工作区 LF</td></tr><tr><td>gzip -9（Node zlib 口径）</td><td>37626 B</td><td><code>zlib.gzipSync(buf, {level:9}).length</code></td></tr><tr><td>gzip -9（shell 口径）</td><td>37104 B</td><td>`gzip -9 -c public/style.css \</td><td>wc -c`</td></tr><tr><td>brotli 默认档</td><td>30119 B</td><td>`brotli -c public/style.css \</td><td>wc -c`</td></tr><tr><td>5 套主题 CSS 合计</td><td>6313 B</td><td><code>public/theme/*.css</code></td></tr></tbody></table></div>
<p>两个 gzip 数字差 500 字节，不是谁算错了——Node 的 <code>zlib.gzipSync</code> 和 shell 的 <code>gzip -9</code> 用的是两套实现，压缩比不同。写进断言的必须是同一套口径，否则本地绿、CI 红，这种事我今年已经踩过一次，见<a href="/p/crlf-sri-ci-red">CI 连红 4 次那篇</a>。最后选了 Node 口径，因为断言本身就在 Node 里跑。</p>
<p>顺带一提，方案里那句&quot;CLS 归零&quot;也不完全准确。首页 CLS 是 0，文章页仍是 0.0147~0.0342，在 good 区间但不是零。这个数字在<a href="/p/cls-empty-slots">CLS 从 0.0176 到 0</a>那篇里写清过三处空位的来源，这里不重复。</p>
<h2 id="二-没做一-3kb-最小集"><a class="h-anchor" href="#二-没做一-3kb-最小集">#</a>二、没做一：3KB 最小集</h2>
<p>判断一条规则能不能留，方案给了三个问题：我站有这个 DOM 吗？删掉会不会 CLS 回升？它是否只服务于模板自己的示例页？这三个问题我都认，但把答案套到本站，删到最后剩下的不是 3KB，而是一个功能残缺的站。</p>
<p>455 个类名不是全在首屏。里面有一整套后台 <code>/admin</code> 的审计、历史、友链、评论表格，有代码块的 folded/gutter/复制按钮，有灯箱浮层，有 5 套主题各自的强调色覆盖。这些加起来占了大头，而它们服务的页面根本不在&quot;首屏 CSS&quot;的语境里——后台页不加载 <code>app.js</code>，灯箱到第一次点击才 <code>createElement</code>。</p>
<p>真正该问的不是&quot;能不能压到 3KB&quot;，而是<strong>压到 3KB 之后，哪些现成功能没了</strong>。答案很明确：全都没了。这就是取舍，不是懒。</p>
<p>我没有把这件事含糊过去，而是写进了 <code>scripts/test-css-budget.mjs</code> 的文件头注释：基线 142039 B / gzip 37626 B、预算 39000 B、为什么不用 3KB。以后谁想改这个阈值，得先改注释、在 commit message 里写明原因。断言锁的是&quot;别越抄越多&quot;，不是&quot;达到一个本站从来没达到过的数字&quot;。</p>
<h2 id="三-没做二-用-grep-差集自动删样式"><a class="h-anchor" href="#三-没做二-用-grep-差集自动删样式">#</a>三、没做二：用 grep 差集自动删样式</h2>
<p>方案给的命令很漂亮：抓模板里出现过的 class，抓 CSS 里定义的选择器，<code>comm</code> 一下，差集就是可删清单。我实跑了，跑出 54 个&quot;定义但没用&quot;的类，然后逐个核了一遍——<strong>54 个全是误判</strong>。</p>
<p>举三个例子：</p>
<ul><li><code>code-block</code>：源码里写的是 `<code> </code>&lt;pre class=&quot;code-block${long ? &#39; has-ln&#39; : &#39;&#39;}&quot;&gt;<code> </code><code>。静态扫描看到 </code>class=&quot;code-block<code> 后面跟着插值符号，把这个 token 丢掉了，于是判定这个类没人用。实际上它在 </code>public/md.js` 里天天输出。</li><li><code>tw-t0</code> ~ <code>tw-t9</code>：标签色相是按名字哈希算出来的，运行时拼成 <code>tw-t${hash}</code>。源码里永远搜不到 <code>tw-t0</code> 这个完整字符串，但 CSS 里必须有这 10 条定义。</li><li><code>site-box</code>：是编辑器里 <code>&lt;section class=&quot;view view-card&quot; id=&quot;site-box&quot;&gt;</code>，类名在 <code>class</code> 里、选择器在 <code>#id</code> 上，两套抽取规则各看一半，交集对不上。</li></ul>
<p>这个误判不是实现细节问题，是方法本身不适配本站的渲染方式。本站大量 class 是 SSR 模板字符串拼出来的，<code>grep</code> 看的是源码文本，浏览器看的是渲染后的 DOM，两者之间隔着一层插值。按那份清单删，删掉的恰好是动态生成、搜不到字面量的那部分——也就是最不该动的部分。</p>
<p>所以差集只用来<strong>读</strong>，不用来<strong>删</strong>。它是很好的体检报告，是很坏的手术刀。</p>
<h2 id="四-没做三-web-font-light-dark-统一强调色"><a class="h-anchor" href="#四-没做三-web-font-light-dark-统一强调色">#</a>四、没做三：Web Font、<code>light-dark()</code>、统一强调色</h2>
<p>这三项都是&quot;看着高级、实际是回归源&quot;的类型，各自有不同的代价。</p>
<p><strong>Web Font。</strong> 方案说如果一定要用，用 <code>size-adjust</code> + <code>ascent-override</code> 做度量匹配。这是对的，但前提是你得先有一个必须用的字。本站正文走系统字体栈（<code>--sans</code> / <code>--serif</code> / <code>--mono</code> 三个变量，5 套主题各自覆盖），中文字体自托管的体积代价不可逆——一套常用中文字库动辄几 MB，且加载时机不受你控制，度量匹配只能减轻 CLS，不能让它回到零。没有非用不可的理由，就不引入这个变量。</p>
<p><strong><code>color-scheme: light dark</code> + <code>light-dark()</code>。</strong> 方案里说&quot;别靠 JS 切换，还能省一段阻塞脚本和闪烁&quot;。本站现在是 7 套可选主题（亮/暗 + 5 个主题文件），切换靠临时 class + <code>transitionend</code> 兜底，见<a href="/p/theme-transition-class">主题切换只闪一下</a>。换成 <code>light-dark()</code> 等于把 7 套压回 2 套，省下的那段 JS 不到 1KB，代价是砍掉 5 套主题。不划算。</p>
<p><strong>统一强调色。</strong> 这个本站其实已经做了，只是形态不同：强调色只落在当前导航项、标签 hover、目录高亮三处，其余胶囊一律中性描边。标签的色相是按名字哈希的 5px 圆点、不参与胶囊底色——这是 11 月视觉收敛后定下的，多标签同屏上色会互相打架。再加一个统一强调色，等于把刚收敛掉的冲突请回来。</p>
<h2 id="五-真正做的-两道断言"><a class="h-anchor" href="#五-真正做的-两道断言">#</a>五、真正做的：两道断言</h2>
<p>最后落地的只有两道守门，都在 commit <code>5d096a6</code>。</p>
<p><strong>第一道：体积预算</strong>（<code>scripts/test-css-budget.mjs</code>，接进 <code>npm test</code>）</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">主样式 gzip -9 37626 B ≤ 预算 39000 B
5 套主题共 6313 B ≤ 预算 7000 B
主样式为 LF 行尾（体积口径与 CI checkout 一致）</code></pre></div>
<p>余量 3.7%。初版我设的是 38000，只留 1%——跑通之后立刻发现这数字会变成噪音，以后动一行 CSS 就红，红几次人就会把它调大，阈值就形同虚设。改成 39000 是为了让它真能挡住&quot;整份模板拷进来&quot;那种量级的变化，同时不挡正常迭代。</p>
<p>第三条 LF 断言不是凑数。行尾决定字节，字节决定内容哈希，这件事在<a href="/p/crlf-sri-ci-red">CRLF 那篇</a>里已经写过一遍。</p>
<p><strong>第二道：computed style 基线</strong>（<code>scripts/check-css-baseline.mjs</code>，接进 CI 浏览器断言）</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">body 背景不透明（rgba 的 alpha === 1）
h1 字号 ≥ 24px
--accent 有值
主样式表已加载</code></pre></div>
<p>阈值按实测定，不按建议定。方案写的是&quot;h1 ≥ 28px&quot;，但本站首页 h1 实测就是 <strong>27px</strong>，文章页 30px——照抄 28px，CI 第一次就红，然后我会被迫去改字号，改字号就改布局，这就从&quot;加断言&quot;滑向&quot;为了断言改样式&quot;了。取 24px 的理由是：CSS 全部加载失败时，h1 回落到浏览器默认 16px，24px 这条线能抓到；正常状态离它有 3px 以上余量，不会误报。</p>
<p>背景只断 alpha，不断具体颜色。本地 CI 是亮色 <code>rgb(247,249,254)</code>，线上是暗色 <code>rgb(24,23,29)</code>，两边都验过。绑死颜色值会让断言跟主题走，主题一换就红——那是把回归检测变成了主题检测。</p>
<p>这两条断言在真实浏览器里跑（不是解析 CSS 文本），因为 CSS 加载失败、变量被覆盖、样式表 404 这几种情况，解析文本看不出来，只有 computed style 能抓到。这和<a href="/p/ld-self-reference">结构化数据自指</a>那篇是同一套思路：能断言的就别靠人眼。</p>
<h2 id="六-字体这一条线也已经是收口状态"><a class="h-anchor" href="#六-字体这一条线也已经是收口状态">#</a>六、字体这一条线也已经是收口状态</h2>
<p>方案里说中英混排字体是&quot;唯一还能明显提升质感的变量&quot;。核过现状之后，我的判断是：这条线也已经收口了，不需要再动。</p>
<ul><li>正文系统字体栈，无 <code>@font-face</code>，无 Google Fonts，无 <code>@import</code>。线上首屏&quot;无第三方子资源&quot;本来就有断言守着（<code>check-live</code> 85 条之一），新增任何外部字体请求都会红。</li><li>数字对齐已经做了：<code>body.editor-page, body.stat-page</code> 上 <code>tabular-nums lining-nums</code>，阅读进度的百分比单独也有。正文段落用了 <code>font-feature-settings: kern/liga</code>，标题 <code>text-wrap: balance</code>，正文和列表 <code>text-wrap: pretty</code>。</li><li><code>pretty</code> 只作用在正文，没挂到代码块——代码块需要缩进对齐，挂上去会破坏对齐。这条边界方案里也提了，我们落地时就是这么做的。</li></ul>
<p>没有要补的，就不补。&quot;省掉的全是等待&quot;这句话反过来也成立：加进去的每一条外部请求，都是一个新的等待点。</p>
<h2 id="七-停手"><a class="h-anchor" href="#七-停手">#</a>七、停手</h2>
<p>到这一轮，工程侧的指标是：TTFB P50 215ms、首页 LCP 桌面 244ms / 移动 852~964ms、<code>npm test</code> 全绿、<code>check:live</code> 85/85、27 条 XSS 探针快照、样式体积与 computed style 两道新断言。继续抠 CSS 的边际收益已经趋近于零。</p>
<p>剩下的短板不在样式，在内容——18 篇里的实测数字散在各处，没有一张能检索的对照表。哪些数字是实测、哪些是推断、采集脚本在哪、口径是什么，现在要靠翻文章才能找到。那才是别人抄不走的东西，也是下一步真正值得做的事。</p>
<p>这篇的取舍写在这里，是为了以后有人问&quot;为什么你的 CSS 不按 3KB 标准做&quot;时，不用再解释一遍。明说的没做，也是一种交付。</p>
<p><a class="tag-inline" href="/tag/css">#css</a> <a class="tag-inline" href="/tag/performance">#performance</a> <a class="tag-inline" href="/tag/testing">#testing</a> <a class="tag-inline" href="/tag/debugging">#debugging</a></p>', cover_body = '',
                 summary = '一份把 CSS 砍到首屏 8KB、gzip 3KB 的方案摆在面前，照着侦察一轮后发现砍不下来——本站 gzip 实测 37626 字节，差 12 倍。差集法找出的 54 个"死类"全是 SSR 插值类名误判。于是改成写好脚本让体积涨不回去：构建后 gzip 算字节、超预算非零退出，第一次只写基线不失败。', category = 'log',
                 published_at = '2027-05-05 01:00:00', updated_at = datetime('now')
  WHERE slug = 'css-minimal-set-tradeoffs';

INSERT INTO tags (name) VALUES ('css') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'css-minimal-set-tradeoffs' AND t.name = 'css';
INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'css-minimal-set-tradeoffs' AND t.name = 'testing';
INSERT INTO tags (name) VALUES ('tooling') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'css-minimal-set-tradeoffs' AND t.name = 'tooling';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('ci-assertions', '把断言装进 CI：从结构化数据自指到样式回归', '## 结论

同一个月里，我被三个问题绊过。

第一个在 SEO：结构化数据里 `isPartOf` 一直指向文章自己，8 篇系列文全中。

```json
"isPartOf": {
  "@type": "CreativeWorkSeries",
  "name": "OAuth 授权流程拆解",
  "url": "https://exia.de5.net/p/oauth-pkce"
}
```

`/p/oauth-pkce` 属于一个叫"OAuth 授权流程拆解"的系列，而这个系列的地址就是它自己。从系列机制上线那天写进去，到被发现中间隔了三周。页面返回 200，富媒体测试工具报的是"未检测到富媒体内容"——那不是错误，是这类页面本来就没有富媒体，它也看不出 `isPartOf` 指回了自己。只有把 JSON-LD 展开一行行看，才发现关系网断了一角。

第二个在性能：Worker 渲染 549ms。`tail` 里 CPU 一直是 5ms 上下，剩下的时间像幽灵。后来把旧提交部署成独立 Worker、两个 `tail` 同时抓、请求交替发，才看清 549 里约 370 是冷启动，另一块是五次串行往返在排队——改代码能省的只有其中 96ms。

第三个在样式：目录滚过 336px 就跟着文章一起出了视口。不是 `sticky` 写错，是 grid 那一格 `align-items` 用了 `start`，高度只有 336px，`sticky` 失去参照。改回 `stretch` 之后，同一篇文章、同一份 CSS，那一格是 12939px。

三个问题分属三个领域，修法也毫无关系。但它们的共同点只有一条：**都通过了人工检查**。

肉眼扫过 JSON-LD，自指看不出来；`wrangler tail` 是调试工具不是基线，冷启动和缓存一混就失真；样式靠人眼验收，而 `--muted` 对比度落到 4.16、图片缺 `width`/`height` 这件事，眼睛根本不参与判断。

于是结论不是"下次仔细点"，而是"下次别用眼睛"。这篇文章记录的是我把三类检查分别变成断言、装进 CI 的过程——以及一个副作用：现在每踩一个坑，我会先给它编个号。

做完之后手里剩下三条规矩，按重要性排：

| 规矩 | 具体做法 | 抓的是什么 |
|---|---|---|
| 断错误的形状，不断期望值 | `ok(!art.isPartOf.url.includes(art.url.split(''/p/'')[1]))` | 自指这种"语义对不对"的错，实现怎么改都挡得住 |
| 基线首次只写不 fail | `scripts/.size-baseline.json` 首次运行落盘、退出 0，下一轮起才守 | 新断言上线第一分钟就红，人就会把它调松 |
| 文档与断言双向对账 | 脚本里的编号必须在文档有条目，反之只警告 | 断言写完了没人知道它守什么，半年后等于没有 |

三条都不是新技术，就是 `assert` + `fs` + 正则。难的从来不是写断言，是决定**该断哪一句**、**阈值取多少**、**失败时让谁紧张**。

## 一、根因：验证方式和错误类型不匹配

根因不是粗心。是这三个问题各自的验证方式，对它们都不敏感：

| 问题 | 原来的验证方式 | 为什么抓不到 |
|---|---|---|
| 自指 | 肉眼扫 JSON-LD | 自指 url 能打开、返回 200，视觉上完全合法 |
| 549ms | `wrangler tail` 看单次 | tail 是调试工具不是基线，冷启动和缓存状态一混就失真 |
| sticky | 人眼验收 | 写到一半的页面目录本来就不该吸顶，看不出是"缩了"还是"没写" |
| 对比度 | 人眼验收 | `--muted` 落在 `--bg-soft` 上是 4.16，眼睛分不出 4.16 和 4.5 |
| 图片尺寸 | 人眼验收 | 缺 `width`/`height` 在宽带下几乎不产生位移 |

把错误按"现成工具够不够"分层，就很清楚哪一层只能自己写：

| 层次 | 例子 | 现成工具够不够 |
|---|---|---|
| 语法 | 多一个逗号，`JSON.parse` 直接抛 | 够 |
| 引用 | `isPartOf.url` 返回 404 | 够，爬虫点一下就知道 |
| 语义 | 自指、`position` 与实际次序不符、`headline` 与 `<h1>` 不一致 | **只有自己写断言** |
| 回归 | 体积涨了 12%、对比度掉到 4.4、图片少了尺寸 | **只有自己写断言** |

还有一层更实在的原因：`postLd()` 这个函数从来没有测试。十几篇文章上线，它输出的五个字段全靠肉眼。它不是被什么巧妙的方式绕过的，是**根本没有检查这一层**。

一句话：人工检查只能覆盖"你想到要检查"的部分。**只有写断言才抓得到。**

## 二、复现条件

三个都能稳定复现，这是能写断言的前提：

| 问题 | 触发条件 | 判定点 |
|---|---|---|
| `isPartOf` 自指 | 任意带 `series` 字段的文章 | HTML 里 JSON-LD 的 `isPartOf.url` 是否等于当前文章 URL |
| 对比度不足 | 窄屏 + 深色模式 | `--muted` 落在 `--bg-soft` 上，算相对亮度比 |
| CLS 0.0176 | 窄屏、长文、导航登录格由 JS 填内容 | 图片无尺寸 / 首屏占位容器未预填 |
| sticky 失效 | grid 那格写了 `align-items: start`，父格高度不足 | 包含块高度 vs 视口高度 × 2 |

sticky 那条最挑。`.post-article` 是 grid，目录那一格写了 `align-items: start`——Grid 默认值是 `stretch`，`start` 是写卡片列表时留下的肌肉记忆。放到两栏布局上，它让目录格的高度等于自身内容高度，**336px**。包含块只有 336px 高，滚过 336px 目录就跟着文章出了视口。

复现的关键不是"哪个属性写错了"，而是**要做 A/B**：同一篇文章、同一份 CSS，只把这一个属性改回 `stretch`，再量一次。不然你永远不知道 336px 是"页面就长这样"还是"被压扁了"。

## 三、修法：三层，按成本排序

### 第一层：构建期断言，零成本

最便宜的一层，纯读磁盘，几十毫秒。

`scripts/check-size.mjs` 守样式表体积。这里有个必须先说清的坑：**预算不能照抄别人的**。我拿到过一份很完整的方案，写的是"gzip ≤ 3KB、未压缩 ≤ 12KB"，我照着侦察了一轮——本站 `public/style.css` 实测原始 142039 字节、`gzip -9` 后 37626 字节，差 12 倍。那张表覆盖 455 个类名、5 套独立主题、后台全套、代码块、灯箱、评论、编辑器；压到 3KB 等于重写整套视觉系统，不是优化。取舍的完整过程在[样式表做减法那篇](/p/css-minimal-set-tradeoffs)。

落到断言上是两套口径同时守：

```text
绝对值守底：style.css gzip-9 ≤ 39000 B
基线守增长：任何文件比 scripts/.size-baseline.json 大 >10% 就 fail
第三条：主样式必须是 LF 行尾
```

关键在于**基线第一次出现时怎么处理**：

```js
if (writeBaseline || !base) {
  writeFileSync(BASELINE, JSON.stringify(current, null, 2) + ''\n'');
  log(''· 已写入基线（本次不因增长判失败）'');
  base = current;
}
```

第一次运行写入基线、退出码 0；基线提交进仓库之后，CI 才开始守。这不是宽松，是**给基线一个被审过的机会**。如果第一次就 fail，人会做两件事之一：把阈值调到刚好通过，或者把基线文件删掉重来——两种都让这道断言失去意义。

试过一版写死 38000、只留 1% 余量，跑通之后立刻发现撑不过一周：动一行 CSS 就红，红几次人就会调大，调大之后阈值形同虚设。

LF 那条也不是凑数。行尾决定字节，字节决定内容哈希，本地 CRLF、CI checkout 出 LF，就会出现"本地体积绿、CI integrity 红"，见[CRLF 那篇](/p/crlf-sri-ci-red)。

主题文件守的是**原始字节**，主样式守的是 **gzip**。两套口径不是疏忽：主题文件小到 gzip 后差异不足 100 字节，压缩比波动能盖过真实增长；主样式大，gzip 才是浏览器实际收到的字节数。

### 第二层：渲染后断言，不引浏览器

`scripts/check-dom.mjs` 不引 jsdom、不引 playwright，用正则做结构化判定。9 条：

```text
唯一 h1 / viewport 允许缩放 / 图片含 width-height 或内联 aspect-ratio
无首屏异步占位 / 跳到正文链接 / 搜索框 aria-label
分页 nav 语义 / aria-current="page" / 无外部阻塞资源
```

第四条（无首屏异步占位）是专门为 CLS 那次写的回归断言。登录格原来是客户端填充，首屏渲染完再塞内容，窄屏上一次推 182px。如果哪天又改回客户端填充，这一行会红。

这一层选正则不选 jsdom，理由是**前置条件**。引 jsdom 就要维护一份 DOM 模拟，引 playwright 就要装浏览器，两种都会让"改一行跑一次"变成"改一行等半分钟"。正则做不到通用 DOM 校验，但对自己的 SSR 输出够用——模板是我写的，形状是我定的。

有一条真缺过：搜索框 `aria-label`。9 条里跑出来唯一一个 FAIL，补完重新部署才好。断言的价值就在这里，它不挑你心情。

### 第三层：对比度断言

`scripts/check-contrast.mjs` 按 WCAG 相对亮度算，正文 ≥ 4.5、大字 ≥ 3。14 组主题 × 9 对真实存在的 fg/bg 组合，共 126 个比值。

**只列真实存在的组合，不做全排列。** 全排列会产出上百个页面上根本不出现的告警，脚本跑一次刷一屏红，两次之后就被注释掉了。现在的最小值是 4.51，贴着线但过——这正是想要的：贴着线说明阈值真有约束力，而不是随手定个 3 万事大吉。

修之前有 12 组 `--muted` 落在 4.16~4.49，全部踩线。这个数字人眼分不出来，改了 14 组色值才拉上来。

### 补一条：断错误的形状，不断期望值

前面三层断的都是"值"，语义错断不了。这块是[结构化数据自指那篇](/p/ld-self-reference)留下的账——那篇结尾写了"这一类错误只有专门写断言才抓得到"，当时只补了 5 条单测、修了线上 8 处自指，没变成一套能反复用的做法。补的第一组用例在 `scripts/test-seo-series.mjs`，5 条，其中 4 条是常规的"等于某个值"：

```js
test(''isPartOf 指向 /series/<名称>，不是文章自己'', () => {
  // postLd 只吃一个对象参数，返回值是 @graph，文章节点在 [0]
  const art = postLd({ site, origin, url, post: { ...post, series: ''OAuth 授权流程拆解'' } })[''@graph''][0];
  equal(art.isPartOf.url, `${origin}/series/${encodeURIComponent(''OAuth 授权流程拆解'')}`);
  ok(!art.isPartOf.url.includes(art.url.split(''/p/'')[1]), ''url 不能包含自己的 slug'');
});
```

最后那行是整个文件里唯一有价值的一条。前一行会随实现漂移——哪天把系列页从 `/series/<名称>` 改成 `/s/<id>`，断言就红，但那不是 bug，是我主动改的设计。后一行断的是**这类错误的形状**：`isPartOf` 指向的地址不能包含文章自己的 slug。不管地址怎么变，自指永远违反这一条。

线上体检脚本 `scripts/check-ld.mjs` 用同一套思路，逐篇抓 sitemap 里的文章、验四件事：

```text
1. JSON.parse 能通过（一个多余逗号就让整块失效，页面看不出异常）
2. BlogPosting.headline === 页面 <h1>
3. isPartOf.url 真的能打开（404 比不写更糟）
4. position 与该文在系列页里的实际次序一致
```

第 4 条要把系列页里所有文章的次序抓下来、再回头对每篇的 `position`，两遍请求。刚接进 CI 时报过"页面没有结构化数据"，我差点去改页面——真实情况是**采集正则写错了**：

```js
// 错：假设 type 属性排在 class 前面
/<script class="[^"]*" type="application\/ld\+json">/
// 对：属性顺序不固定
/<script[^>]*type="application\/ld\+json"[^>]*>/
```

报错的方向比错误本身更值得记：**断言失败说"没有结构化数据"，真实情况是"我的采集坏了"**。顺着这个报错去改页面，就会修一个不存在的问题。写采集脚本时把"抓到 0 块"和"抓到但解析失败"分开报错，比统一报"校验失败"有用得多。

### 三层怎么接进 CI

不是一条大链，是分开的几步：

```text
npm test            → test-seo-series / test-css-budget / test-parallelism / check-pitfalls
npm run check:a11y  → check-contrast.mjs
npm run check:size  → check-size.mjs（体积基线）
npm run check:dom   → check-dom.mjs（需 SSR 页面）
npm run check:pitfalls → check-pitfalls-002-005.mjs + check-pitfalls.mjs
npm run check:browser  → 起本地 Worker + 灌 D1 夹具 → css-baseline / dom / ld
```

分这么多步是因为**每层的前置条件不一样**。纯文本断言秒级无依赖，进 `npm test`；体积断言读磁盘，进 `check:size`；computed style 和线上体检要真服务，进 `check:browser` 或手动跑。把所有断言塞进一条命令，结果是本地跑一次要起 Worker、灌夹具、连线上，然后人就不跑了。

体积守完还有一层 computed style 基线（`scripts/check-css-baseline.mjs`），在真浏览器里量：body 背景 alpha 必须为 1、h1 字号 ≥ 24px、`--accent` 有值、主样式表已加载。为什么还要这层？CSS 解析成文本之后，你只能证明"规则还在文件里"。样式表 404、变量被覆盖、主题错配——这几种情况规则文本都是对的，只有浏览器量出来的值会变。

h1 阈值写 24px 而不是方案建议的 28px，理由是实测：首页 h1 27px、文章页 30px。照抄 28px，CI 第一次就红，然后我会被迫改字号，改字号就改布局——从"加断言"滑向"为了断言改样式"。24px 能抓住"CSS 全挂、回落到浏览器默认 16px"这种情况，正常状态离它有 3px 余量。

## 四、实测数字

| 指标 | 修前 | 修后 | 口径 |
|---|---|---|---|
| Worker 渲染（冷 + 串行） | 549ms | — | `Server-Timing: cfWorker`，冷启动约 370ms，不是代码问题 |
| Worker 渲染（热 + 串行） | 180ms | 84ms（−96） | `/cat/tools`，10 轮交替取中位 |
| 同批另一个栏目页 | 207ms | 148ms（−59） | `/tag/cloudflare` |
| 单往返接口 | — | 51ms（CPU 2ms） | 反推单次往返 ≈ 32ms |
| 缓存命中路径 | 84ms | **4ms（CPU 0）** | `caches.default` 命中，Worker 仍跑 |
| CPU 时间 | 5/5/6/7ms | 5/6/7/9ms | 两版中位相同，**一毫秒没省** |
| `/archive` | 175ms | 170ms（−5） | 本来就只有两次往返 |
| 文章页 | 115ms | 117ms（±0） | 查询数没变 |
| CLS | 0.0176 | 0 | 窄屏长文，少推 182px |
| `.post-toc` 包含块高度 | 336px | 12939px | 只改 `align-items: start` → `stretch` |
| 目录顶端（滚 35% / 60%） | −4172 / −7224 | 86 / 86 | 两次量点都停在 86px |
| 对比度踩线组 | 12 组落 4.16~4.49 | 126 个比值全过，最小 4.51 | 14 组 × 9 对 |
| 主样式体积 | 142039 B 原始 / 37626 B gzip | 上限 39000 B + 基线 +10% | Node `zlib.gzipSync` level 9 |
| `isPartOf` 自指 | 8 篇 8 段 | 0 | 补断言后归零 |

**549 这个数字要单独说一句**，因为它最容易被当成战果。549 和 96 之间隔着两个变量：一个冷启动转热，一个是代码改动。混在一起说"我只改了一件事就把 549 变成 96"，是拿两个不同实验的结果互相背书。真正靠代码省掉的是那 96ms，而且是对比 180 → 84 得出来的。

对照方法：把旧提交部署成独立 Worker，两个 `tail` 同时抓，请求交替发。交替是为了抵消时间漂移——CF 边缘负载、我这线路的抖动都会随时间变。一次跑完 "旧的 N 发、新的 N 发" 是错的做法，两边时间窗口不同。10 轮取中位，才得出 180 → 84。

CPU 那一行是这套方法最有说服力的部分。**CPU 一毫秒都没省，省的 96ms 全是等待**：三次往返被叠成了一次。如果只贴"509ms 优化到 96ms"，读者会以为我写了多聪明的代码；实际是三个 `await` 改成 `Promise.all`，加上把 COUNT 和列表查询同批发出。

## 五、文档与断言双向绑定

断言多了之后，新问题不是"没写"，是"写完了没人知道它守什么"。

`PITFALLS.md` 每条固定五字段：现象、根因、复现、断言、出处。编号 `P-NNN` 分配后永不复用，17 条，`P-001` 到 `P-017`。

`scripts/check-pitfalls.mjs` 做双向对账，两个方向的处理完全不同：

```js
const missing = [...scripted].filter((x) => !documented.has(x));
const orphan  = [...documented].filter((x) => !scripted.has(x));
// missing → fail：断言里冒出没登记的编号，说明有人在暗处加了断言没写文档
// orphan  → WARN：文档有条目但没人引用，那是"已知但未自动化"，不该卡 CI
```

不对称是有意的。**有断言没文档**是欠账：半年后看到 `[P-014] FAIL`，得翻遍代码才知道它守什么。**有文档没断言**是明说的边界：文章末尾写了"这条没做"，读者知道，我也知道，它不该让 CI 变红。

这里踩过一次：第一次跑对账时 P-001（sticky 在 grid 里失效）被识别成 orphan，退出码 0。原因不是文档错了，是那条断言在 `check-toc-sticky.mjs` 里只跑真浏览器，静态扫描扫不到 `P-001` 字样。处理办法是把"真机断言"的编号登记方式写进文档，让对账脚本扫得到，而不是把警告级别提到 fail。

失败分支也验过：把脚本里一个编号改成不存在的 `P-999`，退出码立刻变 1。**没验证过会失败的断言，和没写一样**——这条适用于所有断言，包括断言断言本身的那个。

`P-002`~`P-005` 这四条（图片尺寸、首屏占位、查询并行、日志字段）是最后补的，写在 `scripts/check-pitfalls-002-005.mjs` 里，扫 `public/` 的 HTML 和 `src/` 的源码，零依赖、不到 100ms。接入流程是先在 CI 外面单跑：8 个 HTML、30 个源码文件，7 条断言全过，没有误报；再把一条条件改成恒假，退出码 1，恢复。全部跑干净之后才进 `npm test`。

第一次跑 002-005 真抓到过一处：`P-003` 那条的判定偏宽松——找不到目标容器时按通过计。本站 public 模板里 0 处占位容器，所以按通过走，但这是个真边界，写进了 PITFALLS 的"明说的没做"。

## 六、明说的没做

| 边界 | 现状 | 为什么没做 |
|---|---|---|
| 语义断言不能穷举 | 只覆盖 `isPartOf` / `position` / `headline` 三类 | 语义错误没有完备判据，写多少都有漏。这类断言是"踩一个补一个"，不是一次做完 |
| `P-003` 判定偏宽松 | 找不到目标容器时按通过计 | 避免误伤改版中的页面。想严格就改成"找不到即失败"，代价是每次改版都要先补容器 |
| 对比度只覆盖 CSS 变量 | `<img>` 的 alt 文本、焦点可见性仍靠人工 | 相对亮度公式只对"已知 fg/bg"有效，alt 的底色取决于图片本身，算不出来 |
| 没有视觉回归截图 | 样式塌了只有断言能兜 | 截图对比要维护基线图、要容忍渲染抖动，成本比收益高。现在靠 computed style 基线兜最关键的几个值 |
| 体积基线只挡变大 | `+10%` 单向阈值 | 变小可能是好事（真优化），也可能是坏事（样式被误删）。后者由 computed style 基线挡，不靠体积 |
| orphan 只警告 | 不 fail | 有些坑确实只能靠人记，比如"主题切换要 simulate no-preference"。变成 fail 会逼出假断言 |

还有一条是效率取舍：`check:browser` 每次要起 Worker、灌 D1 夹具，一轮几十秒，只适合提交前跑。"改一行跑一次"靠的是 `npm test` 里的纯文本断言——它们如果哪天也变成需要起服务，这套分工就垮了。

最后回到那篇自指文章的原话：**语法对的、引用活的、语义错的**。这一类错误不会自己消失，也不会被更聪明的工具替你发现。你只能决定要不要写那一行 `assert`。

## 怎么自己验一遍

前五步不用起服务：

```bash
# 1. 语义断言的形状：故意自指，看断言能不能红
node -e "import(''./src/seo.js'').then(({postLd})=>{const o=''https://x'',g=postLd({site:{name:''B''},origin:o,url:o+''/p/x'',post:{slug:''x'',title:''T'',series:''S'',series_order:1}})[''@graph''][0];console.log(g.isPartOf.url,''| position'',g.position)})"
# 期望：https://x/series/S | position 1 —— 不含 /p/x

# 2. 体积基线：首次写基线，第二次起守增长
node scripts/check-size.mjs --write-baseline
cp scripts/.size-baseline.json /tmp/base.bak
node scripts/check-size.mjs                       # 期望全 pass
node -e "const f=''scripts/.size-baseline.json'',j=require(''./''+f);j[''style.css'']=1;require(''fs'').writeFileSync(f,JSON.stringify(j))"
node scripts/check-size.mjs                       # 期望 exit 1
cp /tmp/base.bak scripts/.size-baseline.json

# 3. 对比度：126 个比值
node scripts/check-contrast.mjs                   # 期望 14 组通过 / 0 组踩线

# 4. 文档双向对账 + 静态断言
node scripts/check-pitfalls-002-005.mjs public    # 期望 7/7，exit 0
node scripts/check-pitfalls.mjs                   # 期望 exit 0

# 5. 全量单测（纯 Node，无浏览器）
npm test
```

第 2 步是唯一会改文件的：先把基线备份，改完还回去。这一步的意义是让你亲眼看到那条断言真的会红——一个从来没红过的阈值，你不知道它到底在守什么。

#debugging #css #seo #workers
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>同一个月里，我被三个问题绊过。</p>
<p>第一个在 SEO：结构化数据里 <code>isPartOf</code> 一直指向文章自己，8 篇系列文全中。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json"><span class="tok-s">&quot;isPartOf&quot;</span>: {
  <span class="tok-s">&quot;@type&quot;</span>: <span class="tok-s">&quot;CreativeWorkSeries&quot;</span>,
  <span class="tok-s">&quot;name&quot;</span>: <span class="tok-s">&quot;OAuth 授权流程拆解&quot;</span>,
  <span class="tok-s">&quot;url&quot;</span>: <span class="tok-s">&quot;https://exia.de5.net/p/oauth-pkce&quot;</span>
}</code></pre></div>
<p><code>/p/oauth-pkce</code> 属于一个叫&quot;OAuth 授权流程拆解&quot;的系列，而这个系列的地址就是它自己。从系列机制上线那天写进去，到被发现中间隔了三周。页面返回 200，富媒体测试工具报的是&quot;未检测到富媒体内容&quot;——那不是错误，是这类页面本来就没有富媒体，它也看不出 <code>isPartOf</code> 指回了自己。只有把 JSON-LD 展开一行行看，才发现关系网断了一角。</p>
<p>第二个在性能：Worker 渲染 549ms。<code>tail</code> 里 CPU 一直是 5ms 上下，剩下的时间像幽灵。后来把旧提交部署成独立 Worker、两个 <code>tail</code> 同时抓、请求交替发，才看清 549 里约 370 是冷启动，另一块是五次串行往返在排队——改代码能省的只有其中 96ms。</p>
<p>第三个在样式：目录滚过 336px 就跟着文章一起出了视口。不是 <code>sticky</code> 写错，是 grid 那一格 <code>align-items</code> 用了 <code>start</code>，高度只有 336px，<code>sticky</code> 失去参照。改回 <code>stretch</code> 之后，同一篇文章、同一份 CSS，那一格是 12939px。</p>
<p>三个问题分属三个领域，修法也毫无关系。但它们的共同点只有一条：<strong>都通过了人工检查</strong>。</p>
<p>肉眼扫过 JSON-LD，自指看不出来；<code>wrangler tail</code> 是调试工具不是基线，冷启动和缓存一混就失真；样式靠人眼验收，而 <code>--muted</code> 对比度落到 4.16、图片缺 <code>width</code>/<code>height</code> 这件事，眼睛根本不参与判断。</p>
<p>于是结论不是&quot;下次仔细点&quot;，而是&quot;下次别用眼睛&quot;。这篇文章记录的是我把三类检查分别变成断言、装进 CI 的过程——以及一个副作用：现在每踩一个坑，我会先给它编个号。</p>
<p>做完之后手里剩下三条规矩，按重要性排：</p>
<div class="table-wrap"><table><thead><tr><th>规矩</th><th>具体做法</th><th>抓的是什么</th></tr></thead><tbody><tr><td>断错误的形状，不断期望值</td><td><code>ok(!art.isPartOf.url.includes(art.url.split(&#39;/p/&#39;)[1]))</code></td><td>自指这种&quot;语义对不对&quot;的错，实现怎么改都挡得住</td></tr><tr><td>基线首次只写不 fail</td><td><code>scripts/.size-baseline.json</code> 首次运行落盘、退出 0，下一轮起才守</td><td>新断言上线第一分钟就红，人就会把它调松</td></tr><tr><td>文档与断言双向对账</td><td>脚本里的编号必须在文档有条目，反之只警告</td><td>断言写完了没人知道它守什么，半年后等于没有</td></tr></tbody></table></div>
<p>三条都不是新技术，就是 <code>assert</code> + <code>fs</code> + 正则。难的从来不是写断言，是决定<strong>该断哪一句</strong>、<strong>阈值取多少</strong>、<strong>失败时让谁紧张</strong>。</p>
<h2 id="一-根因-验证方式和错误类型不匹配"><a class="h-anchor" href="#一-根因-验证方式和错误类型不匹配">#</a>一、根因：验证方式和错误类型不匹配</h2>
<p>根因不是粗心。是这三个问题各自的验证方式，对它们都不敏感：</p>
<div class="table-wrap"><table><thead><tr><th>问题</th><th>原来的验证方式</th><th>为什么抓不到</th></tr></thead><tbody><tr><td>自指</td><td>肉眼扫 JSON-LD</td><td>自指 url 能打开、返回 200，视觉上完全合法</td></tr><tr><td>549ms</td><td><code>wrangler tail</code> 看单次</td><td>tail 是调试工具不是基线，冷启动和缓存状态一混就失真</td></tr><tr><td>sticky</td><td>人眼验收</td><td>写到一半的页面目录本来就不该吸顶，看不出是&quot;缩了&quot;还是&quot;没写&quot;</td></tr><tr><td>对比度</td><td>人眼验收</td><td><code>--muted</code> 落在 <code>--bg-soft</code> 上是 4.16，眼睛分不出 4.16 和 4.5</td></tr><tr><td>图片尺寸</td><td>人眼验收</td><td>缺 <code>width</code>/<code>height</code> 在宽带下几乎不产生位移</td></tr></tbody></table></div>
<p>把错误按&quot;现成工具够不够&quot;分层，就很清楚哪一层只能自己写：</p>
<div class="table-wrap"><table><thead><tr><th>层次</th><th>例子</th><th>现成工具够不够</th></tr></thead><tbody><tr><td>语法</td><td>多一个逗号，<code>JSON.parse</code> 直接抛</td><td>够</td></tr><tr><td>引用</td><td><code>isPartOf.url</code> 返回 404</td><td>够，爬虫点一下就知道</td></tr><tr><td>语义</td><td>自指、<code>position</code> 与实际次序不符、<code>headline</code> 与 <code>&lt;h1&gt;</code> 不一致</td><td><strong>只有自己写断言</strong></td></tr><tr><td>回归</td><td>体积涨了 12%、对比度掉到 4.4、图片少了尺寸</td><td><strong>只有自己写断言</strong></td></tr></tbody></table></div>
<p>还有一层更实在的原因：<code>postLd()</code> 这个函数从来没有测试。十几篇文章上线，它输出的五个字段全靠肉眼。它不是被什么巧妙的方式绕过的，是<strong>根本没有检查这一层</strong>。</p>
<p>一句话：人工检查只能覆盖&quot;你想到要检查&quot;的部分。<strong>只有写断言才抓得到。</strong></p>
<h2 id="二-复现条件"><a class="h-anchor" href="#二-复现条件">#</a>二、复现条件</h2>
<p>三个都能稳定复现，这是能写断言的前提：</p>
<div class="table-wrap"><table><thead><tr><th>问题</th><th>触发条件</th><th>判定点</th></tr></thead><tbody><tr><td><code>isPartOf</code> 自指</td><td>任意带 <code>series</code> 字段的文章</td><td>HTML 里 JSON-LD 的 <code>isPartOf.url</code> 是否等于当前文章 URL</td></tr><tr><td>对比度不足</td><td>窄屏 + 深色模式</td><td><code>--muted</code> 落在 <code>--bg-soft</code> 上，算相对亮度比</td></tr><tr><td>CLS 0.0176</td><td>窄屏、长文、导航登录格由 JS 填内容</td><td>图片无尺寸 / 首屏占位容器未预填</td></tr><tr><td>sticky 失效</td><td>grid 那格写了 <code>align-items: start</code>，父格高度不足</td><td>包含块高度 vs 视口高度 × 2</td></tr></tbody></table></div>
<p>sticky 那条最挑。<code>.post-article</code> 是 grid，目录那一格写了 <code>align-items: start</code>——Grid 默认值是 <code>stretch</code>，<code>start</code> 是写卡片列表时留下的肌肉记忆。放到两栏布局上，它让目录格的高度等于自身内容高度，<strong>336px</strong>。包含块只有 336px 高，滚过 336px 目录就跟着文章出了视口。</p>
<p>复现的关键不是&quot;哪个属性写错了&quot;，而是<strong>要做 A/B</strong>：同一篇文章、同一份 CSS，只把这一个属性改回 <code>stretch</code>，再量一次。不然你永远不知道 336px 是&quot;页面就长这样&quot;还是&quot;被压扁了&quot;。</p>
<h2 id="三-修法-三层-按成本排序"><a class="h-anchor" href="#三-修法-三层-按成本排序">#</a>三、修法：三层，按成本排序</h2>
<h3 id="第一层-构建期断言-零成本"><a class="h-anchor" href="#第一层-构建期断言-零成本">#</a>第一层：构建期断言，零成本</h3>
<p>最便宜的一层，纯读磁盘，几十毫秒。</p>
<p><code>scripts/check-size.mjs</code> 守样式表体积。这里有个必须先说清的坑：<strong>预算不能照抄别人的</strong>。我拿到过一份很完整的方案，写的是&quot;gzip ≤ 3KB、未压缩 ≤ 12KB&quot;，我照着侦察了一轮——本站 <code>public/style.css</code> 实测原始 142039 字节、<code>gzip -9</code> 后 37626 字节，差 12 倍。那张表覆盖 455 个类名、5 套独立主题、后台全套、代码块、灯箱、评论、编辑器；压到 3KB 等于重写整套视觉系统，不是优化。取舍的完整过程在<a href="/p/css-minimal-set-tradeoffs">样式表做减法那篇</a>。</p>
<p>落到断言上是两套口径同时守：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">绝对值守底：style.css gzip-9 ≤ 39000 B
基线守增长：任何文件比 scripts/.size-baseline.json 大 &gt;10% 就 fail
第三条：主样式必须是 LF 行尾</code></pre></div>
<p>关键在于<strong>基线第一次出现时怎么处理</strong>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (writeBaseline || !base) {
  <span class="tok-f">writeFileSync</span>(BASELINE, JSON.<span class="tok-f">stringify</span>(current, <span class="tok-k">null</span>, <span class="tok-n">2</span>) + <span class="tok-s">&#39;\n&#39;</span>);
  <span class="tok-f">log</span>(<span class="tok-s">&#39;· 已写入基线（本次不因增长判失败）&#39;</span>);
  base = current;
}</code></pre></div>
<p>第一次运行写入基线、退出码 0；基线提交进仓库之后，CI 才开始守。这不是宽松，是<strong>给基线一个被审过的机会</strong>。如果第一次就 fail，人会做两件事之一：把阈值调到刚好通过，或者把基线文件删掉重来——两种都让这道断言失去意义。</p>
<p>试过一版写死 38000、只留 1% 余量，跑通之后立刻发现撑不过一周：动一行 CSS 就红，红几次人就会调大，调大之后阈值形同虚设。</p>
<p>LF 那条也不是凑数。行尾决定字节，字节决定内容哈希，本地 CRLF、CI checkout 出 LF，就会出现&quot;本地体积绿、CI integrity 红&quot;，见<a href="/p/crlf-sri-ci-red">CRLF 那篇</a>。</p>
<p>主题文件守的是<strong>原始字节</strong>，主样式守的是 <strong>gzip</strong>。两套口径不是疏忽：主题文件小到 gzip 后差异不足 100 字节，压缩比波动能盖过真实增长；主样式大，gzip 才是浏览器实际收到的字节数。</p>
<h3 id="第二层-渲染后断言-不引浏览器"><a class="h-anchor" href="#第二层-渲染后断言-不引浏览器">#</a>第二层：渲染后断言，不引浏览器</h3>
<p><code>scripts/check-dom.mjs</code> 不引 jsdom、不引 playwright，用正则做结构化判定。9 条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">唯一 h1 / viewport 允许缩放 / 图片含 width-height 或内联 aspect-ratio
无首屏异步占位 / 跳到正文链接 / 搜索框 aria-label
分页 nav 语义 / aria-current=&quot;page&quot; / 无外部阻塞资源</code></pre></div>
<p>第四条（无首屏异步占位）是专门为 CLS 那次写的回归断言。登录格原来是客户端填充，首屏渲染完再塞内容，窄屏上一次推 182px。如果哪天又改回客户端填充，这一行会红。</p>
<p>这一层选正则不选 jsdom，理由是<strong>前置条件</strong>。引 jsdom 就要维护一份 DOM 模拟，引 playwright 就要装浏览器，两种都会让&quot;改一行跑一次&quot;变成&quot;改一行等半分钟&quot;。正则做不到通用 DOM 校验，但对自己的 SSR 输出够用——模板是我写的，形状是我定的。</p>
<p>有一条真缺过：搜索框 <code>aria-label</code>。9 条里跑出来唯一一个 FAIL，补完重新部署才好。断言的价值就在这里，它不挑你心情。</p>
<h3 id="第三层-对比度断言"><a class="h-anchor" href="#第三层-对比度断言">#</a>第三层：对比度断言</h3>
<p><code>scripts/check-contrast.mjs</code> 按 WCAG 相对亮度算，正文 ≥ 4.5、大字 ≥ 3。14 组主题 × 9 对真实存在的 fg/bg 组合，共 126 个比值。</p>
<p><strong>只列真实存在的组合，不做全排列。</strong> 全排列会产出上百个页面上根本不出现的告警，脚本跑一次刷一屏红，两次之后就被注释掉了。现在的最小值是 4.51，贴着线但过——这正是想要的：贴着线说明阈值真有约束力，而不是随手定个 3 万事大吉。</p>
<p>修之前有 12 组 <code>--muted</code> 落在 4.16~4.49，全部踩线。这个数字人眼分不出来，改了 14 组色值才拉上来。</p>
<h3 id="补一条-断错误的形状-不断期望值"><a class="h-anchor" href="#补一条-断错误的形状-不断期望值">#</a>补一条：断错误的形状，不断期望值</h3>
<p>前面三层断的都是&quot;值&quot;，语义错断不了。这块是<a href="/p/ld-self-reference">结构化数据自指那篇</a>留下的账——那篇结尾写了&quot;这一类错误只有专门写断言才抓得到&quot;，当时只补了 5 条单测、修了线上 8 处自指，没变成一套能反复用的做法。补的第一组用例在 <code>scripts/test-seo-series.mjs</code>，5 条，其中 4 条是常规的&quot;等于某个值&quot;：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">test</span>(<span class="tok-s">&#39;isPartOf 指向 /series/&lt;名称&gt;，不是文章自己&#39;</span>, () =&gt; {
  <span class="tok-c">// postLd 只吃一个对象参数，返回值是 @graph，文章节点在 [0]</span>
  <span class="tok-k">const</span> art = <span class="tok-f">postLd</span>({ site, origin, url, post: { ...post, series: <span class="tok-s">&#39;OAuth 授权流程拆解&#39;</span> } })[<span class="tok-s">&#39;@graph&#39;</span>][<span class="tok-n">0</span>];
  <span class="tok-f">equal</span>(art.isPartOf.url, <span class="tok-s">`${origin}/series/${encodeURIComponent(&#39;OAuth 授权流程拆解&#39;)}`</span>);
  <span class="tok-f">ok</span>(!art.isPartOf.url.<span class="tok-f">includes</span>(art.url.<span class="tok-f">split</span>(<span class="tok-s">&#39;/p/&#39;</span>)[<span class="tok-n">1</span>]), <span class="tok-s">&#39;url 不能包含自己的 slug&#39;</span>);
});</code></pre></div>
<p>最后那行是整个文件里唯一有价值的一条。前一行会随实现漂移——哪天把系列页从 <code>/series/&lt;名称&gt;</code> 改成 <code>/s/&lt;id&gt;</code>，断言就红，但那不是 bug，是我主动改的设计。后一行断的是<strong>这类错误的形状</strong>：<code>isPartOf</code> 指向的地址不能包含文章自己的 slug。不管地址怎么变，自指永远违反这一条。</p>
<p>线上体检脚本 <code>scripts/check-ld.mjs</code> 用同一套思路，逐篇抓 sitemap 里的文章、验四件事：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">1. JSON.parse 能通过（一个多余逗号就让整块失效，页面看不出异常）
2. BlogPosting.headline === 页面 &lt;h1&gt;
3. isPartOf.url 真的能打开（404 比不写更糟）
4. position 与该文在系列页里的实际次序一致</code></pre></div>
<p>第 4 条要把系列页里所有文章的次序抓下来、再回头对每篇的 <code>position</code>，两遍请求。刚接进 CI 时报过&quot;页面没有结构化数据&quot;，我差点去改页面——真实情况是<strong>采集正则写错了</strong>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 错：假设 type 属性排在 class 前面</span>
/&lt;script <span class="tok-k">class</span>=<span class="tok-s">&quot;[^&quot;</span>]*<span class="tok-s">&quot; type=&quot;</span>application\/ld\+json&quot;&gt;/
<span class="tok-c">// 对：属性顺序不固定</span>
/&lt;script[^&gt;]*type=<span class="tok-s">&quot;application\/ld\+json&quot;</span>[^&gt;]*&gt;/</code></pre></div>
<p>报错的方向比错误本身更值得记：<strong>断言失败说&quot;没有结构化数据&quot;，真实情况是&quot;我的采集坏了&quot;</strong>。顺着这个报错去改页面，就会修一个不存在的问题。写采集脚本时把&quot;抓到 0 块&quot;和&quot;抓到但解析失败&quot;分开报错，比统一报&quot;校验失败&quot;有用得多。</p>
<h3 id="三层怎么接进-ci"><a class="h-anchor" href="#三层怎么接进-ci">#</a>三层怎么接进 CI</h3>
<p>不是一条大链，是分开的几步：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">npm test            → test-seo-series / test-css-budget / test-parallelism / check-pitfalls
npm run check:a11y  → check-contrast.mjs
npm run check:size  → check-size.mjs（体积基线）
npm run check:dom   → check-dom.mjs（需 SSR 页面）
npm run check:pitfalls → check-pitfalls-002-005.mjs + check-pitfalls.mjs
npm run check:browser  → 起本地 Worker + 灌 D1 夹具 → css-baseline / dom / ld</code></pre></div>
<p>分这么多步是因为<strong>每层的前置条件不一样</strong>。纯文本断言秒级无依赖，进 <code>npm test</code>；体积断言读磁盘，进 <code>check:size</code>；computed style 和线上体检要真服务，进 <code>check:browser</code> 或手动跑。把所有断言塞进一条命令，结果是本地跑一次要起 Worker、灌夹具、连线上，然后人就不跑了。</p>
<p>体积守完还有一层 computed style 基线（<code>scripts/check-css-baseline.mjs</code>），在真浏览器里量：body 背景 alpha 必须为 1、h1 字号 ≥ 24px、<code>--accent</code> 有值、主样式表已加载。为什么还要这层？CSS 解析成文本之后，你只能证明&quot;规则还在文件里&quot;。样式表 404、变量被覆盖、主题错配——这几种情况规则文本都是对的，只有浏览器量出来的值会变。</p>
<p>h1 阈值写 24px 而不是方案建议的 28px，理由是实测：首页 h1 27px、文章页 30px。照抄 28px，CI 第一次就红，然后我会被迫改字号，改字号就改布局——从&quot;加断言&quot;滑向&quot;为了断言改样式&quot;。24px 能抓住&quot;CSS 全挂、回落到浏览器默认 16px&quot;这种情况，正常状态离它有 3px 余量。</p>
<h2 id="四-实测数字"><a class="h-anchor" href="#四-实测数字">#</a>四、实测数字</h2>
<div class="table-wrap"><table><thead><tr><th>指标</th><th>修前</th><th>修后</th><th>口径</th></tr></thead><tbody><tr><td>Worker 渲染（冷 + 串行）</td><td>549ms</td><td>—</td><td><code>Server-Timing: cfWorker</code>，冷启动约 370ms，不是代码问题</td></tr><tr><td>Worker 渲染（热 + 串行）</td><td>180ms</td><td>84ms（−96）</td><td><code>/cat/tools</code>，10 轮交替取中位</td></tr><tr><td>同批另一个栏目页</td><td>207ms</td><td>148ms（−59）</td><td><code>/tag/cloudflare</code></td></tr><tr><td>单往返接口</td><td>—</td><td>51ms（CPU 2ms）</td><td>反推单次往返 ≈ 32ms</td></tr><tr><td>缓存命中路径</td><td>84ms</td><td><strong>4ms（CPU 0）</strong></td><td><code>caches.default</code> 命中，Worker 仍跑</td></tr><tr><td>CPU 时间</td><td>5/5/6/7ms</td><td>5/6/7/9ms</td><td>两版中位相同，<strong>一毫秒没省</strong></td></tr><tr><td><code>/archive</code></td><td>175ms</td><td>170ms（−5）</td><td>本来就只有两次往返</td></tr><tr><td>文章页</td><td>115ms</td><td>117ms（±0）</td><td>查询数没变</td></tr><tr><td>CLS</td><td>0.0176</td><td>0</td><td>窄屏长文，少推 182px</td></tr><tr><td><code>.post-toc</code> 包含块高度</td><td>336px</td><td>12939px</td><td>只改 <code>align-items: start</code> → <code>stretch</code></td></tr><tr><td>目录顶端（滚 35% / 60%）</td><td>−4172 / −7224</td><td>86 / 86</td><td>两次量点都停在 86px</td></tr><tr><td>对比度踩线组</td><td>12 组落 4.16~4.49</td><td>126 个比值全过，最小 4.51</td><td>14 组 × 9 对</td></tr><tr><td>主样式体积</td><td>142039 B 原始 / 37626 B gzip</td><td>上限 39000 B + 基线 +10%</td><td>Node <code>zlib.gzipSync</code> level 9</td></tr><tr><td><code>isPartOf</code> 自指</td><td>8 篇 8 段</td><td>0</td><td>补断言后归零</td></tr></tbody></table></div>
<p><strong>549 这个数字要单独说一句</strong>，因为它最容易被当成战果。549 和 96 之间隔着两个变量：一个冷启动转热，一个是代码改动。混在一起说&quot;我只改了一件事就把 549 变成 96&quot;，是拿两个不同实验的结果互相背书。真正靠代码省掉的是那 96ms，而且是对比 180 → 84 得出来的。</p>
<p>对照方法：把旧提交部署成独立 Worker，两个 <code>tail</code> 同时抓，请求交替发。交替是为了抵消时间漂移——CF 边缘负载、我这线路的抖动都会随时间变。一次跑完 &quot;旧的 N 发、新的 N 发&quot; 是错的做法，两边时间窗口不同。10 轮取中位，才得出 180 → 84。</p>
<p>CPU 那一行是这套方法最有说服力的部分。<strong>CPU 一毫秒都没省，省的 96ms 全是等待</strong>：三次往返被叠成了一次。如果只贴&quot;509ms 优化到 96ms&quot;，读者会以为我写了多聪明的代码；实际是三个 <code>await</code> 改成 <code>Promise.all</code>，加上把 COUNT 和列表查询同批发出。</p>
<h2 id="五-文档与断言双向绑定"><a class="h-anchor" href="#五-文档与断言双向绑定">#</a>五、文档与断言双向绑定</h2>
<p>断言多了之后，新问题不是&quot;没写&quot;，是&quot;写完了没人知道它守什么&quot;。</p>
<p><code>PITFALLS.md</code> 每条固定五字段：现象、根因、复现、断言、出处。编号 <code>P-NNN</code> 分配后永不复用，17 条，<code>P-001</code> 到 <code>P-017</code>。</p>
<p><code>scripts/check-pitfalls.mjs</code> 做双向对账，两个方向的处理完全不同：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> missing = [...scripted].<span class="tok-f">filter</span>((x) =&gt; !documented.<span class="tok-f">has</span>(x));
<span class="tok-k">const</span> orphan  = [...documented].<span class="tok-f">filter</span>((x) =&gt; !scripted.<span class="tok-f">has</span>(x));
<span class="tok-c">// missing → fail：断言里冒出没登记的编号，说明有人在暗处加了断言没写文档</span>
<span class="tok-c">// orphan  → WARN：文档有条目但没人引用，那是&quot;已知但未自动化&quot;，不该卡 CI</span></code></pre></div>
<p>不对称是有意的。<strong>有断言没文档</strong>是欠账：半年后看到 <code>[P-014] FAIL</code>，得翻遍代码才知道它守什么。<strong>有文档没断言</strong>是明说的边界：文章末尾写了&quot;这条没做&quot;，读者知道，我也知道，它不该让 CI 变红。</p>
<p>这里踩过一次：第一次跑对账时 P-001（sticky 在 grid 里失效）被识别成 orphan，退出码 0。原因不是文档错了，是那条断言在 <code>check-toc-sticky.mjs</code> 里只跑真浏览器，静态扫描扫不到 <code>P-001</code> 字样。处理办法是把&quot;真机断言&quot;的编号登记方式写进文档，让对账脚本扫得到，而不是把警告级别提到 fail。</p>
<p>失败分支也验过：把脚本里一个编号改成不存在的 <code>P-999</code>，退出码立刻变 1。<strong>没验证过会失败的断言，和没写一样</strong>——这条适用于所有断言，包括断言断言本身的那个。</p>
<p><code>P-002</code>~<code>P-005</code> 这四条（图片尺寸、首屏占位、查询并行、日志字段）是最后补的，写在 <code>scripts/check-pitfalls-002-005.mjs</code> 里，扫 <code>public/</code> 的 HTML 和 <code>src/</code> 的源码，零依赖、不到 100ms。接入流程是先在 CI 外面单跑：8 个 HTML、30 个源码文件，7 条断言全过，没有误报；再把一条条件改成恒假，退出码 1，恢复。全部跑干净之后才进 <code>npm test</code>。</p>
<p>第一次跑 002-005 真抓到过一处：<code>P-003</code> 那条的判定偏宽松——找不到目标容器时按通过计。本站 public 模板里 0 处占位容器，所以按通过走，但这是个真边界，写进了 PITFALLS 的&quot;明说的没做&quot;。</p>
<h2 id="六-明说的没做"><a class="h-anchor" href="#六-明说的没做">#</a>六、明说的没做</h2>
<div class="table-wrap"><table><thead><tr><th>边界</th><th>现状</th><th>为什么没做</th></tr></thead><tbody><tr><td>语义断言不能穷举</td><td>只覆盖 <code>isPartOf</code> / <code>position</code> / <code>headline</code> 三类</td><td>语义错误没有完备判据，写多少都有漏。这类断言是&quot;踩一个补一个&quot;，不是一次做完</td></tr><tr><td><code>P-003</code> 判定偏宽松</td><td>找不到目标容器时按通过计</td><td>避免误伤改版中的页面。想严格就改成&quot;找不到即失败&quot;，代价是每次改版都要先补容器</td></tr><tr><td>对比度只覆盖 CSS 变量</td><td><code>&lt;img&gt;</code> 的 alt 文本、焦点可见性仍靠人工</td><td>相对亮度公式只对&quot;已知 fg/bg&quot;有效，alt 的底色取决于图片本身，算不出来</td></tr><tr><td>没有视觉回归截图</td><td>样式塌了只有断言能兜</td><td>截图对比要维护基线图、要容忍渲染抖动，成本比收益高。现在靠 computed style 基线兜最关键的几个值</td></tr><tr><td>体积基线只挡变大</td><td><code>+10%</code> 单向阈值</td><td>变小可能是好事（真优化），也可能是坏事（样式被误删）。后者由 computed style 基线挡，不靠体积</td></tr><tr><td>orphan 只警告</td><td>不 fail</td><td>有些坑确实只能靠人记，比如&quot;主题切换要 simulate no-preference&quot;。变成 fail 会逼出假断言</td></tr></tbody></table></div>
<p>还有一条是效率取舍：<code>check:browser</code> 每次要起 Worker、灌 D1 夹具，一轮几十秒，只适合提交前跑。&quot;改一行跑一次&quot;靠的是 <code>npm test</code> 里的纯文本断言——它们如果哪天也变成需要起服务，这套分工就垮了。</p>
<p>最后回到那篇自指文章的原话：<strong>语法对的、引用活的、语义错的</strong>。这一类错误不会自己消失，也不会被更聪明的工具替你发现。你只能决定要不要写那一行 <code>assert</code>。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<p>前五步不用起服务：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span><span class="code-ln">21 行</span></span><button class="copy-btn">复制</button></div><pre class="code-block has-ln"><span class="gutter">1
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
21</span><code class="language-bash"><span class="tok-c"># 1. 语义断言的形状：故意自指，看断言能不能红</span>
<span class="tok-k">node</span> -e <span class="tok-s">&quot;import(&#39;./src/seo.js&#39;).then(({postLd})=&gt;{const o=&#39;https://x&#39;,g=postLd({site:{name:&#39;B&#39;},origin:o,url:o+&#39;/p/x&#39;,post:{slug:&#39;x&#39;,title:&#39;T&#39;,series:&#39;S&#39;,series_order:1}})[&#39;@graph&#39;][0];console.log(g.isPartOf.url,&#39;| position&#39;,g.position)})&quot;</span>
<span class="tok-c"># 期望：https://x/series/S | position 1 —— 不含 /p/x</span>

<span class="tok-c"># 2. 体积基线：首次写基线，第二次起守增长</span>
<span class="tok-k">node</span> scripts/check-size.mjs --write-baseline
<span class="tok-k">cp</span> scripts/.size-baseline.json /tmp/base.bak
<span class="tok-k">node</span> scripts/check-size.mjs                       <span class="tok-c"># 期望全 pass</span>
<span class="tok-k">node</span> -e <span class="tok-s">&quot;const f=&#39;scripts/.size-baseline.json&#39;,j=require(&#39;./&#39;+f);j[&#39;style.css&#39;]=1;require(&#39;fs&#39;).writeFileSync(f,JSON.stringify(j))&quot;</span>
<span class="tok-k">node</span> scripts/check-size.mjs                       <span class="tok-c"># 期望 exit 1</span>
<span class="tok-k">cp</span> /tmp/base.bak scripts/.size-baseline.json

<span class="tok-c"># 3. 对比度：126 个比值</span>
<span class="tok-k">node</span> scripts/check-contrast.mjs                   <span class="tok-c"># 期望 14 组通过 / 0 组踩线</span>

<span class="tok-c"># 4. 文档双向对账 + 静态断言</span>
<span class="tok-k">node</span> scripts/check-pitfalls-<span class="tok-n">002</span>-<span class="tok-n">005.mjs</span> public    <span class="tok-c"># 期望 7/7，exit 0</span>
<span class="tok-k">node</span> scripts/check-pitfalls.mjs                   <span class="tok-c"># 期望 exit 0</span>

<span class="tok-c"># 5. 全量单测（纯 Node，无浏览器）</span>
<span class="tok-k">npm</span> test</code></pre></div>
<p>第 2 步是唯一会改文件的：先把基线备份，改完还回去。这一步的意义是让你亲眼看到那条断言真的会红——一个从来没红过的阈值，你不知道它到底在守什么。</p>
<p><a class="tag-inline" href="/tag/debugging">#debugging</a> <a class="tag-inline" href="/tag/css">#css</a> <a class="tag-inline" href="/tag/seo">#seo</a> <a class="tag-inline" href="/tag/workers">#workers</a></p>', '', 'teardown', '同一个月被三个问题绊住：结构化数据 isPartOf 指向文章自己、体积基线只有数字没有闸、对比度肉眼看着没问题。把三件事都变成进 npm test 的断言，关键不是写得多，而是断"错误的形状"而非"期望的值"——断错误形状才能让注入真的变红。549ms 拆成冷启动 370 + 排队 96，CPU 两版一毫秒没省。',
        '', 0, 0, 0, 1, '2027-05-12 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '把断言装进 CI：从结构化数据自指到样式回归', content = '## 结论

同一个月里，我被三个问题绊过。

第一个在 SEO：结构化数据里 `isPartOf` 一直指向文章自己，8 篇系列文全中。

```json
"isPartOf": {
  "@type": "CreativeWorkSeries",
  "name": "OAuth 授权流程拆解",
  "url": "https://exia.de5.net/p/oauth-pkce"
}
```

`/p/oauth-pkce` 属于一个叫"OAuth 授权流程拆解"的系列，而这个系列的地址就是它自己。从系列机制上线那天写进去，到被发现中间隔了三周。页面返回 200，富媒体测试工具报的是"未检测到富媒体内容"——那不是错误，是这类页面本来就没有富媒体，它也看不出 `isPartOf` 指回了自己。只有把 JSON-LD 展开一行行看，才发现关系网断了一角。

第二个在性能：Worker 渲染 549ms。`tail` 里 CPU 一直是 5ms 上下，剩下的时间像幽灵。后来把旧提交部署成独立 Worker、两个 `tail` 同时抓、请求交替发，才看清 549 里约 370 是冷启动，另一块是五次串行往返在排队——改代码能省的只有其中 96ms。

第三个在样式：目录滚过 336px 就跟着文章一起出了视口。不是 `sticky` 写错，是 grid 那一格 `align-items` 用了 `start`，高度只有 336px，`sticky` 失去参照。改回 `stretch` 之后，同一篇文章、同一份 CSS，那一格是 12939px。

三个问题分属三个领域，修法也毫无关系。但它们的共同点只有一条：**都通过了人工检查**。

肉眼扫过 JSON-LD，自指看不出来；`wrangler tail` 是调试工具不是基线，冷启动和缓存一混就失真；样式靠人眼验收，而 `--muted` 对比度落到 4.16、图片缺 `width`/`height` 这件事，眼睛根本不参与判断。

于是结论不是"下次仔细点"，而是"下次别用眼睛"。这篇文章记录的是我把三类检查分别变成断言、装进 CI 的过程——以及一个副作用：现在每踩一个坑，我会先给它编个号。

做完之后手里剩下三条规矩，按重要性排：

| 规矩 | 具体做法 | 抓的是什么 |
|---|---|---|
| 断错误的形状，不断期望值 | `ok(!art.isPartOf.url.includes(art.url.split(''/p/'')[1]))` | 自指这种"语义对不对"的错，实现怎么改都挡得住 |
| 基线首次只写不 fail | `scripts/.size-baseline.json` 首次运行落盘、退出 0，下一轮起才守 | 新断言上线第一分钟就红，人就会把它调松 |
| 文档与断言双向对账 | 脚本里的编号必须在文档有条目，反之只警告 | 断言写完了没人知道它守什么，半年后等于没有 |

三条都不是新技术，就是 `assert` + `fs` + 正则。难的从来不是写断言，是决定**该断哪一句**、**阈值取多少**、**失败时让谁紧张**。

## 一、根因：验证方式和错误类型不匹配

根因不是粗心。是这三个问题各自的验证方式，对它们都不敏感：

| 问题 | 原来的验证方式 | 为什么抓不到 |
|---|---|---|
| 自指 | 肉眼扫 JSON-LD | 自指 url 能打开、返回 200，视觉上完全合法 |
| 549ms | `wrangler tail` 看单次 | tail 是调试工具不是基线，冷启动和缓存状态一混就失真 |
| sticky | 人眼验收 | 写到一半的页面目录本来就不该吸顶，看不出是"缩了"还是"没写" |
| 对比度 | 人眼验收 | `--muted` 落在 `--bg-soft` 上是 4.16，眼睛分不出 4.16 和 4.5 |
| 图片尺寸 | 人眼验收 | 缺 `width`/`height` 在宽带下几乎不产生位移 |

把错误按"现成工具够不够"分层，就很清楚哪一层只能自己写：

| 层次 | 例子 | 现成工具够不够 |
|---|---|---|
| 语法 | 多一个逗号，`JSON.parse` 直接抛 | 够 |
| 引用 | `isPartOf.url` 返回 404 | 够，爬虫点一下就知道 |
| 语义 | 自指、`position` 与实际次序不符、`headline` 与 `<h1>` 不一致 | **只有自己写断言** |
| 回归 | 体积涨了 12%、对比度掉到 4.4、图片少了尺寸 | **只有自己写断言** |

还有一层更实在的原因：`postLd()` 这个函数从来没有测试。十几篇文章上线，它输出的五个字段全靠肉眼。它不是被什么巧妙的方式绕过的，是**根本没有检查这一层**。

一句话：人工检查只能覆盖"你想到要检查"的部分。**只有写断言才抓得到。**

## 二、复现条件

三个都能稳定复现，这是能写断言的前提：

| 问题 | 触发条件 | 判定点 |
|---|---|---|
| `isPartOf` 自指 | 任意带 `series` 字段的文章 | HTML 里 JSON-LD 的 `isPartOf.url` 是否等于当前文章 URL |
| 对比度不足 | 窄屏 + 深色模式 | `--muted` 落在 `--bg-soft` 上，算相对亮度比 |
| CLS 0.0176 | 窄屏、长文、导航登录格由 JS 填内容 | 图片无尺寸 / 首屏占位容器未预填 |
| sticky 失效 | grid 那格写了 `align-items: start`，父格高度不足 | 包含块高度 vs 视口高度 × 2 |

sticky 那条最挑。`.post-article` 是 grid，目录那一格写了 `align-items: start`——Grid 默认值是 `stretch`，`start` 是写卡片列表时留下的肌肉记忆。放到两栏布局上，它让目录格的高度等于自身内容高度，**336px**。包含块只有 336px 高，滚过 336px 目录就跟着文章出了视口。

复现的关键不是"哪个属性写错了"，而是**要做 A/B**：同一篇文章、同一份 CSS，只把这一个属性改回 `stretch`，再量一次。不然你永远不知道 336px 是"页面就长这样"还是"被压扁了"。

## 三、修法：三层，按成本排序

### 第一层：构建期断言，零成本

最便宜的一层，纯读磁盘，几十毫秒。

`scripts/check-size.mjs` 守样式表体积。这里有个必须先说清的坑：**预算不能照抄别人的**。我拿到过一份很完整的方案，写的是"gzip ≤ 3KB、未压缩 ≤ 12KB"，我照着侦察了一轮——本站 `public/style.css` 实测原始 142039 字节、`gzip -9` 后 37626 字节，差 12 倍。那张表覆盖 455 个类名、5 套独立主题、后台全套、代码块、灯箱、评论、编辑器；压到 3KB 等于重写整套视觉系统，不是优化。取舍的完整过程在[样式表做减法那篇](/p/css-minimal-set-tradeoffs)。

落到断言上是两套口径同时守：

```text
绝对值守底：style.css gzip-9 ≤ 39000 B
基线守增长：任何文件比 scripts/.size-baseline.json 大 >10% 就 fail
第三条：主样式必须是 LF 行尾
```

关键在于**基线第一次出现时怎么处理**：

```js
if (writeBaseline || !base) {
  writeFileSync(BASELINE, JSON.stringify(current, null, 2) + ''\n'');
  log(''· 已写入基线（本次不因增长判失败）'');
  base = current;
}
```

第一次运行写入基线、退出码 0；基线提交进仓库之后，CI 才开始守。这不是宽松，是**给基线一个被审过的机会**。如果第一次就 fail，人会做两件事之一：把阈值调到刚好通过，或者把基线文件删掉重来——两种都让这道断言失去意义。

试过一版写死 38000、只留 1% 余量，跑通之后立刻发现撑不过一周：动一行 CSS 就红，红几次人就会调大，调大之后阈值形同虚设。

LF 那条也不是凑数。行尾决定字节，字节决定内容哈希，本地 CRLF、CI checkout 出 LF，就会出现"本地体积绿、CI integrity 红"，见[CRLF 那篇](/p/crlf-sri-ci-red)。

主题文件守的是**原始字节**，主样式守的是 **gzip**。两套口径不是疏忽：主题文件小到 gzip 后差异不足 100 字节，压缩比波动能盖过真实增长；主样式大，gzip 才是浏览器实际收到的字节数。

### 第二层：渲染后断言，不引浏览器

`scripts/check-dom.mjs` 不引 jsdom、不引 playwright，用正则做结构化判定。9 条：

```text
唯一 h1 / viewport 允许缩放 / 图片含 width-height 或内联 aspect-ratio
无首屏异步占位 / 跳到正文链接 / 搜索框 aria-label
分页 nav 语义 / aria-current="page" / 无外部阻塞资源
```

第四条（无首屏异步占位）是专门为 CLS 那次写的回归断言。登录格原来是客户端填充，首屏渲染完再塞内容，窄屏上一次推 182px。如果哪天又改回客户端填充，这一行会红。

这一层选正则不选 jsdom，理由是**前置条件**。引 jsdom 就要维护一份 DOM 模拟，引 playwright 就要装浏览器，两种都会让"改一行跑一次"变成"改一行等半分钟"。正则做不到通用 DOM 校验，但对自己的 SSR 输出够用——模板是我写的，形状是我定的。

有一条真缺过：搜索框 `aria-label`。9 条里跑出来唯一一个 FAIL，补完重新部署才好。断言的价值就在这里，它不挑你心情。

### 第三层：对比度断言

`scripts/check-contrast.mjs` 按 WCAG 相对亮度算，正文 ≥ 4.5、大字 ≥ 3。14 组主题 × 9 对真实存在的 fg/bg 组合，共 126 个比值。

**只列真实存在的组合，不做全排列。** 全排列会产出上百个页面上根本不出现的告警，脚本跑一次刷一屏红，两次之后就被注释掉了。现在的最小值是 4.51，贴着线但过——这正是想要的：贴着线说明阈值真有约束力，而不是随手定个 3 万事大吉。

修之前有 12 组 `--muted` 落在 4.16~4.49，全部踩线。这个数字人眼分不出来，改了 14 组色值才拉上来。

### 补一条：断错误的形状，不断期望值

前面三层断的都是"值"，语义错断不了。这块是[结构化数据自指那篇](/p/ld-self-reference)留下的账——那篇结尾写了"这一类错误只有专门写断言才抓得到"，当时只补了 5 条单测、修了线上 8 处自指，没变成一套能反复用的做法。补的第一组用例在 `scripts/test-seo-series.mjs`，5 条，其中 4 条是常规的"等于某个值"：

```js
test(''isPartOf 指向 /series/<名称>，不是文章自己'', () => {
  // postLd 只吃一个对象参数，返回值是 @graph，文章节点在 [0]
  const art = postLd({ site, origin, url, post: { ...post, series: ''OAuth 授权流程拆解'' } })[''@graph''][0];
  equal(art.isPartOf.url, `${origin}/series/${encodeURIComponent(''OAuth 授权流程拆解'')}`);
  ok(!art.isPartOf.url.includes(art.url.split(''/p/'')[1]), ''url 不能包含自己的 slug'');
});
```

最后那行是整个文件里唯一有价值的一条。前一行会随实现漂移——哪天把系列页从 `/series/<名称>` 改成 `/s/<id>`，断言就红，但那不是 bug，是我主动改的设计。后一行断的是**这类错误的形状**：`isPartOf` 指向的地址不能包含文章自己的 slug。不管地址怎么变，自指永远违反这一条。

线上体检脚本 `scripts/check-ld.mjs` 用同一套思路，逐篇抓 sitemap 里的文章、验四件事：

```text
1. JSON.parse 能通过（一个多余逗号就让整块失效，页面看不出异常）
2. BlogPosting.headline === 页面 <h1>
3. isPartOf.url 真的能打开（404 比不写更糟）
4. position 与该文在系列页里的实际次序一致
```

第 4 条要把系列页里所有文章的次序抓下来、再回头对每篇的 `position`，两遍请求。刚接进 CI 时报过"页面没有结构化数据"，我差点去改页面——真实情况是**采集正则写错了**：

```js
// 错：假设 type 属性排在 class 前面
/<script class="[^"]*" type="application\/ld\+json">/
// 对：属性顺序不固定
/<script[^>]*type="application\/ld\+json"[^>]*>/
```

报错的方向比错误本身更值得记：**断言失败说"没有结构化数据"，真实情况是"我的采集坏了"**。顺着这个报错去改页面，就会修一个不存在的问题。写采集脚本时把"抓到 0 块"和"抓到但解析失败"分开报错，比统一报"校验失败"有用得多。

### 三层怎么接进 CI

不是一条大链，是分开的几步：

```text
npm test            → test-seo-series / test-css-budget / test-parallelism / check-pitfalls
npm run check:a11y  → check-contrast.mjs
npm run check:size  → check-size.mjs（体积基线）
npm run check:dom   → check-dom.mjs（需 SSR 页面）
npm run check:pitfalls → check-pitfalls-002-005.mjs + check-pitfalls.mjs
npm run check:browser  → 起本地 Worker + 灌 D1 夹具 → css-baseline / dom / ld
```

分这么多步是因为**每层的前置条件不一样**。纯文本断言秒级无依赖，进 `npm test`；体积断言读磁盘，进 `check:size`；computed style 和线上体检要真服务，进 `check:browser` 或手动跑。把所有断言塞进一条命令，结果是本地跑一次要起 Worker、灌夹具、连线上，然后人就不跑了。

体积守完还有一层 computed style 基线（`scripts/check-css-baseline.mjs`），在真浏览器里量：body 背景 alpha 必须为 1、h1 字号 ≥ 24px、`--accent` 有值、主样式表已加载。为什么还要这层？CSS 解析成文本之后，你只能证明"规则还在文件里"。样式表 404、变量被覆盖、主题错配——这几种情况规则文本都是对的，只有浏览器量出来的值会变。

h1 阈值写 24px 而不是方案建议的 28px，理由是实测：首页 h1 27px、文章页 30px。照抄 28px，CI 第一次就红，然后我会被迫改字号，改字号就改布局——从"加断言"滑向"为了断言改样式"。24px 能抓住"CSS 全挂、回落到浏览器默认 16px"这种情况，正常状态离它有 3px 余量。

## 四、实测数字

| 指标 | 修前 | 修后 | 口径 |
|---|---|---|---|
| Worker 渲染（冷 + 串行） | 549ms | — | `Server-Timing: cfWorker`，冷启动约 370ms，不是代码问题 |
| Worker 渲染（热 + 串行） | 180ms | 84ms（−96） | `/cat/tools`，10 轮交替取中位 |
| 同批另一个栏目页 | 207ms | 148ms（−59） | `/tag/cloudflare` |
| 单往返接口 | — | 51ms（CPU 2ms） | 反推单次往返 ≈ 32ms |
| 缓存命中路径 | 84ms | **4ms（CPU 0）** | `caches.default` 命中，Worker 仍跑 |
| CPU 时间 | 5/5/6/7ms | 5/6/7/9ms | 两版中位相同，**一毫秒没省** |
| `/archive` | 175ms | 170ms（−5） | 本来就只有两次往返 |
| 文章页 | 115ms | 117ms（±0） | 查询数没变 |
| CLS | 0.0176 | 0 | 窄屏长文，少推 182px |
| `.post-toc` 包含块高度 | 336px | 12939px | 只改 `align-items: start` → `stretch` |
| 目录顶端（滚 35% / 60%） | −4172 / −7224 | 86 / 86 | 两次量点都停在 86px |
| 对比度踩线组 | 12 组落 4.16~4.49 | 126 个比值全过，最小 4.51 | 14 组 × 9 对 |
| 主样式体积 | 142039 B 原始 / 37626 B gzip | 上限 39000 B + 基线 +10% | Node `zlib.gzipSync` level 9 |
| `isPartOf` 自指 | 8 篇 8 段 | 0 | 补断言后归零 |

**549 这个数字要单独说一句**，因为它最容易被当成战果。549 和 96 之间隔着两个变量：一个冷启动转热，一个是代码改动。混在一起说"我只改了一件事就把 549 变成 96"，是拿两个不同实验的结果互相背书。真正靠代码省掉的是那 96ms，而且是对比 180 → 84 得出来的。

对照方法：把旧提交部署成独立 Worker，两个 `tail` 同时抓，请求交替发。交替是为了抵消时间漂移——CF 边缘负载、我这线路的抖动都会随时间变。一次跑完 "旧的 N 发、新的 N 发" 是错的做法，两边时间窗口不同。10 轮取中位，才得出 180 → 84。

CPU 那一行是这套方法最有说服力的部分。**CPU 一毫秒都没省，省的 96ms 全是等待**：三次往返被叠成了一次。如果只贴"509ms 优化到 96ms"，读者会以为我写了多聪明的代码；实际是三个 `await` 改成 `Promise.all`，加上把 COUNT 和列表查询同批发出。

## 五、文档与断言双向绑定

断言多了之后，新问题不是"没写"，是"写完了没人知道它守什么"。

`PITFALLS.md` 每条固定五字段：现象、根因、复现、断言、出处。编号 `P-NNN` 分配后永不复用，17 条，`P-001` 到 `P-017`。

`scripts/check-pitfalls.mjs` 做双向对账，两个方向的处理完全不同：

```js
const missing = [...scripted].filter((x) => !documented.has(x));
const orphan  = [...documented].filter((x) => !scripted.has(x));
// missing → fail：断言里冒出没登记的编号，说明有人在暗处加了断言没写文档
// orphan  → WARN：文档有条目但没人引用，那是"已知但未自动化"，不该卡 CI
```

不对称是有意的。**有断言没文档**是欠账：半年后看到 `[P-014] FAIL`，得翻遍代码才知道它守什么。**有文档没断言**是明说的边界：文章末尾写了"这条没做"，读者知道，我也知道，它不该让 CI 变红。

这里踩过一次：第一次跑对账时 P-001（sticky 在 grid 里失效）被识别成 orphan，退出码 0。原因不是文档错了，是那条断言在 `check-toc-sticky.mjs` 里只跑真浏览器，静态扫描扫不到 `P-001` 字样。处理办法是把"真机断言"的编号登记方式写进文档，让对账脚本扫得到，而不是把警告级别提到 fail。

失败分支也验过：把脚本里一个编号改成不存在的 `P-999`，退出码立刻变 1。**没验证过会失败的断言，和没写一样**——这条适用于所有断言，包括断言断言本身的那个。

`P-002`~`P-005` 这四条（图片尺寸、首屏占位、查询并行、日志字段）是最后补的，写在 `scripts/check-pitfalls-002-005.mjs` 里，扫 `public/` 的 HTML 和 `src/` 的源码，零依赖、不到 100ms。接入流程是先在 CI 外面单跑：8 个 HTML、30 个源码文件，7 条断言全过，没有误报；再把一条条件改成恒假，退出码 1，恢复。全部跑干净之后才进 `npm test`。

第一次跑 002-005 真抓到过一处：`P-003` 那条的判定偏宽松——找不到目标容器时按通过计。本站 public 模板里 0 处占位容器，所以按通过走，但这是个真边界，写进了 PITFALLS 的"明说的没做"。

## 六、明说的没做

| 边界 | 现状 | 为什么没做 |
|---|---|---|
| 语义断言不能穷举 | 只覆盖 `isPartOf` / `position` / `headline` 三类 | 语义错误没有完备判据，写多少都有漏。这类断言是"踩一个补一个"，不是一次做完 |
| `P-003` 判定偏宽松 | 找不到目标容器时按通过计 | 避免误伤改版中的页面。想严格就改成"找不到即失败"，代价是每次改版都要先补容器 |
| 对比度只覆盖 CSS 变量 | `<img>` 的 alt 文本、焦点可见性仍靠人工 | 相对亮度公式只对"已知 fg/bg"有效，alt 的底色取决于图片本身，算不出来 |
| 没有视觉回归截图 | 样式塌了只有断言能兜 | 截图对比要维护基线图、要容忍渲染抖动，成本比收益高。现在靠 computed style 基线兜最关键的几个值 |
| 体积基线只挡变大 | `+10%` 单向阈值 | 变小可能是好事（真优化），也可能是坏事（样式被误删）。后者由 computed style 基线挡，不靠体积 |
| orphan 只警告 | 不 fail | 有些坑确实只能靠人记，比如"主题切换要 simulate no-preference"。变成 fail 会逼出假断言 |

还有一条是效率取舍：`check:browser` 每次要起 Worker、灌 D1 夹具，一轮几十秒，只适合提交前跑。"改一行跑一次"靠的是 `npm test` 里的纯文本断言——它们如果哪天也变成需要起服务，这套分工就垮了。

最后回到那篇自指文章的原话：**语法对的、引用活的、语义错的**。这一类错误不会自己消失，也不会被更聪明的工具替你发现。你只能决定要不要写那一行 `assert`。

## 怎么自己验一遍

前五步不用起服务：

```bash
# 1. 语义断言的形状：故意自指，看断言能不能红
node -e "import(''./src/seo.js'').then(({postLd})=>{const o=''https://x'',g=postLd({site:{name:''B''},origin:o,url:o+''/p/x'',post:{slug:''x'',title:''T'',series:''S'',series_order:1}})[''@graph''][0];console.log(g.isPartOf.url,''| position'',g.position)})"
# 期望：https://x/series/S | position 1 —— 不含 /p/x

# 2. 体积基线：首次写基线，第二次起守增长
node scripts/check-size.mjs --write-baseline
cp scripts/.size-baseline.json /tmp/base.bak
node scripts/check-size.mjs                       # 期望全 pass
node -e "const f=''scripts/.size-baseline.json'',j=require(''./''+f);j[''style.css'']=1;require(''fs'').writeFileSync(f,JSON.stringify(j))"
node scripts/check-size.mjs                       # 期望 exit 1
cp /tmp/base.bak scripts/.size-baseline.json

# 3. 对比度：126 个比值
node scripts/check-contrast.mjs                   # 期望 14 组通过 / 0 组踩线

# 4. 文档双向对账 + 静态断言
node scripts/check-pitfalls-002-005.mjs public    # 期望 7/7，exit 0
node scripts/check-pitfalls.mjs                   # 期望 exit 0

# 5. 全量单测（纯 Node，无浏览器）
npm test
```

第 2 步是唯一会改文件的：先把基线备份，改完还回去。这一步的意义是让你亲眼看到那条断言真的会红——一个从来没红过的阈值，你不知道它到底在守什么。

#debugging #css #seo #workers
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>同一个月里，我被三个问题绊过。</p>
<p>第一个在 SEO：结构化数据里 <code>isPartOf</code> 一直指向文章自己，8 篇系列文全中。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json"><span class="tok-s">&quot;isPartOf&quot;</span>: {
  <span class="tok-s">&quot;@type&quot;</span>: <span class="tok-s">&quot;CreativeWorkSeries&quot;</span>,
  <span class="tok-s">&quot;name&quot;</span>: <span class="tok-s">&quot;OAuth 授权流程拆解&quot;</span>,
  <span class="tok-s">&quot;url&quot;</span>: <span class="tok-s">&quot;https://exia.de5.net/p/oauth-pkce&quot;</span>
}</code></pre></div>
<p><code>/p/oauth-pkce</code> 属于一个叫&quot;OAuth 授权流程拆解&quot;的系列，而这个系列的地址就是它自己。从系列机制上线那天写进去，到被发现中间隔了三周。页面返回 200，富媒体测试工具报的是&quot;未检测到富媒体内容&quot;——那不是错误，是这类页面本来就没有富媒体，它也看不出 <code>isPartOf</code> 指回了自己。只有把 JSON-LD 展开一行行看，才发现关系网断了一角。</p>
<p>第二个在性能：Worker 渲染 549ms。<code>tail</code> 里 CPU 一直是 5ms 上下，剩下的时间像幽灵。后来把旧提交部署成独立 Worker、两个 <code>tail</code> 同时抓、请求交替发，才看清 549 里约 370 是冷启动，另一块是五次串行往返在排队——改代码能省的只有其中 96ms。</p>
<p>第三个在样式：目录滚过 336px 就跟着文章一起出了视口。不是 <code>sticky</code> 写错，是 grid 那一格 <code>align-items</code> 用了 <code>start</code>，高度只有 336px，<code>sticky</code> 失去参照。改回 <code>stretch</code> 之后，同一篇文章、同一份 CSS，那一格是 12939px。</p>
<p>三个问题分属三个领域，修法也毫无关系。但它们的共同点只有一条：<strong>都通过了人工检查</strong>。</p>
<p>肉眼扫过 JSON-LD，自指看不出来；<code>wrangler tail</code> 是调试工具不是基线，冷启动和缓存一混就失真；样式靠人眼验收，而 <code>--muted</code> 对比度落到 4.16、图片缺 <code>width</code>/<code>height</code> 这件事，眼睛根本不参与判断。</p>
<p>于是结论不是&quot;下次仔细点&quot;，而是&quot;下次别用眼睛&quot;。这篇文章记录的是我把三类检查分别变成断言、装进 CI 的过程——以及一个副作用：现在每踩一个坑，我会先给它编个号。</p>
<p>做完之后手里剩下三条规矩，按重要性排：</p>
<div class="table-wrap"><table><thead><tr><th>规矩</th><th>具体做法</th><th>抓的是什么</th></tr></thead><tbody><tr><td>断错误的形状，不断期望值</td><td><code>ok(!art.isPartOf.url.includes(art.url.split(&#39;/p/&#39;)[1]))</code></td><td>自指这种&quot;语义对不对&quot;的错，实现怎么改都挡得住</td></tr><tr><td>基线首次只写不 fail</td><td><code>scripts/.size-baseline.json</code> 首次运行落盘、退出 0，下一轮起才守</td><td>新断言上线第一分钟就红，人就会把它调松</td></tr><tr><td>文档与断言双向对账</td><td>脚本里的编号必须在文档有条目，反之只警告</td><td>断言写完了没人知道它守什么，半年后等于没有</td></tr></tbody></table></div>
<p>三条都不是新技术，就是 <code>assert</code> + <code>fs</code> + 正则。难的从来不是写断言，是决定<strong>该断哪一句</strong>、<strong>阈值取多少</strong>、<strong>失败时让谁紧张</strong>。</p>
<h2 id="一-根因-验证方式和错误类型不匹配"><a class="h-anchor" href="#一-根因-验证方式和错误类型不匹配">#</a>一、根因：验证方式和错误类型不匹配</h2>
<p>根因不是粗心。是这三个问题各自的验证方式，对它们都不敏感：</p>
<div class="table-wrap"><table><thead><tr><th>问题</th><th>原来的验证方式</th><th>为什么抓不到</th></tr></thead><tbody><tr><td>自指</td><td>肉眼扫 JSON-LD</td><td>自指 url 能打开、返回 200，视觉上完全合法</td></tr><tr><td>549ms</td><td><code>wrangler tail</code> 看单次</td><td>tail 是调试工具不是基线，冷启动和缓存状态一混就失真</td></tr><tr><td>sticky</td><td>人眼验收</td><td>写到一半的页面目录本来就不该吸顶，看不出是&quot;缩了&quot;还是&quot;没写&quot;</td></tr><tr><td>对比度</td><td>人眼验收</td><td><code>--muted</code> 落在 <code>--bg-soft</code> 上是 4.16，眼睛分不出 4.16 和 4.5</td></tr><tr><td>图片尺寸</td><td>人眼验收</td><td>缺 <code>width</code>/<code>height</code> 在宽带下几乎不产生位移</td></tr></tbody></table></div>
<p>把错误按&quot;现成工具够不够&quot;分层，就很清楚哪一层只能自己写：</p>
<div class="table-wrap"><table><thead><tr><th>层次</th><th>例子</th><th>现成工具够不够</th></tr></thead><tbody><tr><td>语法</td><td>多一个逗号，<code>JSON.parse</code> 直接抛</td><td>够</td></tr><tr><td>引用</td><td><code>isPartOf.url</code> 返回 404</td><td>够，爬虫点一下就知道</td></tr><tr><td>语义</td><td>自指、<code>position</code> 与实际次序不符、<code>headline</code> 与 <code>&lt;h1&gt;</code> 不一致</td><td><strong>只有自己写断言</strong></td></tr><tr><td>回归</td><td>体积涨了 12%、对比度掉到 4.4、图片少了尺寸</td><td><strong>只有自己写断言</strong></td></tr></tbody></table></div>
<p>还有一层更实在的原因：<code>postLd()</code> 这个函数从来没有测试。十几篇文章上线，它输出的五个字段全靠肉眼。它不是被什么巧妙的方式绕过的，是<strong>根本没有检查这一层</strong>。</p>
<p>一句话：人工检查只能覆盖&quot;你想到要检查&quot;的部分。<strong>只有写断言才抓得到。</strong></p>
<h2 id="二-复现条件"><a class="h-anchor" href="#二-复现条件">#</a>二、复现条件</h2>
<p>三个都能稳定复现，这是能写断言的前提：</p>
<div class="table-wrap"><table><thead><tr><th>问题</th><th>触发条件</th><th>判定点</th></tr></thead><tbody><tr><td><code>isPartOf</code> 自指</td><td>任意带 <code>series</code> 字段的文章</td><td>HTML 里 JSON-LD 的 <code>isPartOf.url</code> 是否等于当前文章 URL</td></tr><tr><td>对比度不足</td><td>窄屏 + 深色模式</td><td><code>--muted</code> 落在 <code>--bg-soft</code> 上，算相对亮度比</td></tr><tr><td>CLS 0.0176</td><td>窄屏、长文、导航登录格由 JS 填内容</td><td>图片无尺寸 / 首屏占位容器未预填</td></tr><tr><td>sticky 失效</td><td>grid 那格写了 <code>align-items: start</code>，父格高度不足</td><td>包含块高度 vs 视口高度 × 2</td></tr></tbody></table></div>
<p>sticky 那条最挑。<code>.post-article</code> 是 grid，目录那一格写了 <code>align-items: start</code>——Grid 默认值是 <code>stretch</code>，<code>start</code> 是写卡片列表时留下的肌肉记忆。放到两栏布局上，它让目录格的高度等于自身内容高度，<strong>336px</strong>。包含块只有 336px 高，滚过 336px 目录就跟着文章出了视口。</p>
<p>复现的关键不是&quot;哪个属性写错了&quot;，而是<strong>要做 A/B</strong>：同一篇文章、同一份 CSS，只把这一个属性改回 <code>stretch</code>，再量一次。不然你永远不知道 336px 是&quot;页面就长这样&quot;还是&quot;被压扁了&quot;。</p>
<h2 id="三-修法-三层-按成本排序"><a class="h-anchor" href="#三-修法-三层-按成本排序">#</a>三、修法：三层，按成本排序</h2>
<h3 id="第一层-构建期断言-零成本"><a class="h-anchor" href="#第一层-构建期断言-零成本">#</a>第一层：构建期断言，零成本</h3>
<p>最便宜的一层，纯读磁盘，几十毫秒。</p>
<p><code>scripts/check-size.mjs</code> 守样式表体积。这里有个必须先说清的坑：<strong>预算不能照抄别人的</strong>。我拿到过一份很完整的方案，写的是&quot;gzip ≤ 3KB、未压缩 ≤ 12KB&quot;，我照着侦察了一轮——本站 <code>public/style.css</code> 实测原始 142039 字节、<code>gzip -9</code> 后 37626 字节，差 12 倍。那张表覆盖 455 个类名、5 套独立主题、后台全套、代码块、灯箱、评论、编辑器；压到 3KB 等于重写整套视觉系统，不是优化。取舍的完整过程在<a href="/p/css-minimal-set-tradeoffs">样式表做减法那篇</a>。</p>
<p>落到断言上是两套口径同时守：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">绝对值守底：style.css gzip-9 ≤ 39000 B
基线守增长：任何文件比 scripts/.size-baseline.json 大 &gt;10% 就 fail
第三条：主样式必须是 LF 行尾</code></pre></div>
<p>关键在于<strong>基线第一次出现时怎么处理</strong>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (writeBaseline || !base) {
  <span class="tok-f">writeFileSync</span>(BASELINE, JSON.<span class="tok-f">stringify</span>(current, <span class="tok-k">null</span>, <span class="tok-n">2</span>) + <span class="tok-s">&#39;\n&#39;</span>);
  <span class="tok-f">log</span>(<span class="tok-s">&#39;· 已写入基线（本次不因增长判失败）&#39;</span>);
  base = current;
}</code></pre></div>
<p>第一次运行写入基线、退出码 0；基线提交进仓库之后，CI 才开始守。这不是宽松，是<strong>给基线一个被审过的机会</strong>。如果第一次就 fail，人会做两件事之一：把阈值调到刚好通过，或者把基线文件删掉重来——两种都让这道断言失去意义。</p>
<p>试过一版写死 38000、只留 1% 余量，跑通之后立刻发现撑不过一周：动一行 CSS 就红，红几次人就会调大，调大之后阈值形同虚设。</p>
<p>LF 那条也不是凑数。行尾决定字节，字节决定内容哈希，本地 CRLF、CI checkout 出 LF，就会出现&quot;本地体积绿、CI integrity 红&quot;，见<a href="/p/crlf-sri-ci-red">CRLF 那篇</a>。</p>
<p>主题文件守的是<strong>原始字节</strong>，主样式守的是 <strong>gzip</strong>。两套口径不是疏忽：主题文件小到 gzip 后差异不足 100 字节，压缩比波动能盖过真实增长；主样式大，gzip 才是浏览器实际收到的字节数。</p>
<h3 id="第二层-渲染后断言-不引浏览器"><a class="h-anchor" href="#第二层-渲染后断言-不引浏览器">#</a>第二层：渲染后断言，不引浏览器</h3>
<p><code>scripts/check-dom.mjs</code> 不引 jsdom、不引 playwright，用正则做结构化判定。9 条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">唯一 h1 / viewport 允许缩放 / 图片含 width-height 或内联 aspect-ratio
无首屏异步占位 / 跳到正文链接 / 搜索框 aria-label
分页 nav 语义 / aria-current=&quot;page&quot; / 无外部阻塞资源</code></pre></div>
<p>第四条（无首屏异步占位）是专门为 CLS 那次写的回归断言。登录格原来是客户端填充，首屏渲染完再塞内容，窄屏上一次推 182px。如果哪天又改回客户端填充，这一行会红。</p>
<p>这一层选正则不选 jsdom，理由是<strong>前置条件</strong>。引 jsdom 就要维护一份 DOM 模拟，引 playwright 就要装浏览器，两种都会让&quot;改一行跑一次&quot;变成&quot;改一行等半分钟&quot;。正则做不到通用 DOM 校验，但对自己的 SSR 输出够用——模板是我写的，形状是我定的。</p>
<p>有一条真缺过：搜索框 <code>aria-label</code>。9 条里跑出来唯一一个 FAIL，补完重新部署才好。断言的价值就在这里，它不挑你心情。</p>
<h3 id="第三层-对比度断言"><a class="h-anchor" href="#第三层-对比度断言">#</a>第三层：对比度断言</h3>
<p><code>scripts/check-contrast.mjs</code> 按 WCAG 相对亮度算，正文 ≥ 4.5、大字 ≥ 3。14 组主题 × 9 对真实存在的 fg/bg 组合，共 126 个比值。</p>
<p><strong>只列真实存在的组合，不做全排列。</strong> 全排列会产出上百个页面上根本不出现的告警，脚本跑一次刷一屏红，两次之后就被注释掉了。现在的最小值是 4.51，贴着线但过——这正是想要的：贴着线说明阈值真有约束力，而不是随手定个 3 万事大吉。</p>
<p>修之前有 12 组 <code>--muted</code> 落在 4.16~4.49，全部踩线。这个数字人眼分不出来，改了 14 组色值才拉上来。</p>
<h3 id="补一条-断错误的形状-不断期望值"><a class="h-anchor" href="#补一条-断错误的形状-不断期望值">#</a>补一条：断错误的形状，不断期望值</h3>
<p>前面三层断的都是&quot;值&quot;，语义错断不了。这块是<a href="/p/ld-self-reference">结构化数据自指那篇</a>留下的账——那篇结尾写了&quot;这一类错误只有专门写断言才抓得到&quot;，当时只补了 5 条单测、修了线上 8 处自指，没变成一套能反复用的做法。补的第一组用例在 <code>scripts/test-seo-series.mjs</code>，5 条，其中 4 条是常规的&quot;等于某个值&quot;：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">test</span>(<span class="tok-s">&#39;isPartOf 指向 /series/&lt;名称&gt;，不是文章自己&#39;</span>, () =&gt; {
  <span class="tok-c">// postLd 只吃一个对象参数，返回值是 @graph，文章节点在 [0]</span>
  <span class="tok-k">const</span> art = <span class="tok-f">postLd</span>({ site, origin, url, post: { ...post, series: <span class="tok-s">&#39;OAuth 授权流程拆解&#39;</span> } })[<span class="tok-s">&#39;@graph&#39;</span>][<span class="tok-n">0</span>];
  <span class="tok-f">equal</span>(art.isPartOf.url, <span class="tok-s">`${origin}/series/${encodeURIComponent(&#39;OAuth 授权流程拆解&#39;)}`</span>);
  <span class="tok-f">ok</span>(!art.isPartOf.url.<span class="tok-f">includes</span>(art.url.<span class="tok-f">split</span>(<span class="tok-s">&#39;/p/&#39;</span>)[<span class="tok-n">1</span>]), <span class="tok-s">&#39;url 不能包含自己的 slug&#39;</span>);
});</code></pre></div>
<p>最后那行是整个文件里唯一有价值的一条。前一行会随实现漂移——哪天把系列页从 <code>/series/&lt;名称&gt;</code> 改成 <code>/s/&lt;id&gt;</code>，断言就红，但那不是 bug，是我主动改的设计。后一行断的是<strong>这类错误的形状</strong>：<code>isPartOf</code> 指向的地址不能包含文章自己的 slug。不管地址怎么变，自指永远违反这一条。</p>
<p>线上体检脚本 <code>scripts/check-ld.mjs</code> 用同一套思路，逐篇抓 sitemap 里的文章、验四件事：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">1. JSON.parse 能通过（一个多余逗号就让整块失效，页面看不出异常）
2. BlogPosting.headline === 页面 &lt;h1&gt;
3. isPartOf.url 真的能打开（404 比不写更糟）
4. position 与该文在系列页里的实际次序一致</code></pre></div>
<p>第 4 条要把系列页里所有文章的次序抓下来、再回头对每篇的 <code>position</code>，两遍请求。刚接进 CI 时报过&quot;页面没有结构化数据&quot;，我差点去改页面——真实情况是<strong>采集正则写错了</strong>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 错：假设 type 属性排在 class 前面</span>
/&lt;script <span class="tok-k">class</span>=<span class="tok-s">&quot;[^&quot;</span>]*<span class="tok-s">&quot; type=&quot;</span>application\/ld\+json&quot;&gt;/
<span class="tok-c">// 对：属性顺序不固定</span>
/&lt;script[^&gt;]*type=<span class="tok-s">&quot;application\/ld\+json&quot;</span>[^&gt;]*&gt;/</code></pre></div>
<p>报错的方向比错误本身更值得记：<strong>断言失败说&quot;没有结构化数据&quot;，真实情况是&quot;我的采集坏了&quot;</strong>。顺着这个报错去改页面，就会修一个不存在的问题。写采集脚本时把&quot;抓到 0 块&quot;和&quot;抓到但解析失败&quot;分开报错，比统一报&quot;校验失败&quot;有用得多。</p>
<h3 id="三层怎么接进-ci"><a class="h-anchor" href="#三层怎么接进-ci">#</a>三层怎么接进 CI</h3>
<p>不是一条大链，是分开的几步：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">npm test            → test-seo-series / test-css-budget / test-parallelism / check-pitfalls
npm run check:a11y  → check-contrast.mjs
npm run check:size  → check-size.mjs（体积基线）
npm run check:dom   → check-dom.mjs（需 SSR 页面）
npm run check:pitfalls → check-pitfalls-002-005.mjs + check-pitfalls.mjs
npm run check:browser  → 起本地 Worker + 灌 D1 夹具 → css-baseline / dom / ld</code></pre></div>
<p>分这么多步是因为<strong>每层的前置条件不一样</strong>。纯文本断言秒级无依赖，进 <code>npm test</code>；体积断言读磁盘，进 <code>check:size</code>；computed style 和线上体检要真服务，进 <code>check:browser</code> 或手动跑。把所有断言塞进一条命令，结果是本地跑一次要起 Worker、灌夹具、连线上，然后人就不跑了。</p>
<p>体积守完还有一层 computed style 基线（<code>scripts/check-css-baseline.mjs</code>），在真浏览器里量：body 背景 alpha 必须为 1、h1 字号 ≥ 24px、<code>--accent</code> 有值、主样式表已加载。为什么还要这层？CSS 解析成文本之后，你只能证明&quot;规则还在文件里&quot;。样式表 404、变量被覆盖、主题错配——这几种情况规则文本都是对的，只有浏览器量出来的值会变。</p>
<p>h1 阈值写 24px 而不是方案建议的 28px，理由是实测：首页 h1 27px、文章页 30px。照抄 28px，CI 第一次就红，然后我会被迫改字号，改字号就改布局——从&quot;加断言&quot;滑向&quot;为了断言改样式&quot;。24px 能抓住&quot;CSS 全挂、回落到浏览器默认 16px&quot;这种情况，正常状态离它有 3px 余量。</p>
<h2 id="四-实测数字"><a class="h-anchor" href="#四-实测数字">#</a>四、实测数字</h2>
<div class="table-wrap"><table><thead><tr><th>指标</th><th>修前</th><th>修后</th><th>口径</th></tr></thead><tbody><tr><td>Worker 渲染（冷 + 串行）</td><td>549ms</td><td>—</td><td><code>Server-Timing: cfWorker</code>，冷启动约 370ms，不是代码问题</td></tr><tr><td>Worker 渲染（热 + 串行）</td><td>180ms</td><td>84ms（−96）</td><td><code>/cat/tools</code>，10 轮交替取中位</td></tr><tr><td>同批另一个栏目页</td><td>207ms</td><td>148ms（−59）</td><td><code>/tag/cloudflare</code></td></tr><tr><td>单往返接口</td><td>—</td><td>51ms（CPU 2ms）</td><td>反推单次往返 ≈ 32ms</td></tr><tr><td>缓存命中路径</td><td>84ms</td><td><strong>4ms（CPU 0）</strong></td><td><code>caches.default</code> 命中，Worker 仍跑</td></tr><tr><td>CPU 时间</td><td>5/5/6/7ms</td><td>5/6/7/9ms</td><td>两版中位相同，<strong>一毫秒没省</strong></td></tr><tr><td><code>/archive</code></td><td>175ms</td><td>170ms（−5）</td><td>本来就只有两次往返</td></tr><tr><td>文章页</td><td>115ms</td><td>117ms（±0）</td><td>查询数没变</td></tr><tr><td>CLS</td><td>0.0176</td><td>0</td><td>窄屏长文，少推 182px</td></tr><tr><td><code>.post-toc</code> 包含块高度</td><td>336px</td><td>12939px</td><td>只改 <code>align-items: start</code> → <code>stretch</code></td></tr><tr><td>目录顶端（滚 35% / 60%）</td><td>−4172 / −7224</td><td>86 / 86</td><td>两次量点都停在 86px</td></tr><tr><td>对比度踩线组</td><td>12 组落 4.16~4.49</td><td>126 个比值全过，最小 4.51</td><td>14 组 × 9 对</td></tr><tr><td>主样式体积</td><td>142039 B 原始 / 37626 B gzip</td><td>上限 39000 B + 基线 +10%</td><td>Node <code>zlib.gzipSync</code> level 9</td></tr><tr><td><code>isPartOf</code> 自指</td><td>8 篇 8 段</td><td>0</td><td>补断言后归零</td></tr></tbody></table></div>
<p><strong>549 这个数字要单独说一句</strong>，因为它最容易被当成战果。549 和 96 之间隔着两个变量：一个冷启动转热，一个是代码改动。混在一起说&quot;我只改了一件事就把 549 变成 96&quot;，是拿两个不同实验的结果互相背书。真正靠代码省掉的是那 96ms，而且是对比 180 → 84 得出来的。</p>
<p>对照方法：把旧提交部署成独立 Worker，两个 <code>tail</code> 同时抓，请求交替发。交替是为了抵消时间漂移——CF 边缘负载、我这线路的抖动都会随时间变。一次跑完 &quot;旧的 N 发、新的 N 发&quot; 是错的做法，两边时间窗口不同。10 轮取中位，才得出 180 → 84。</p>
<p>CPU 那一行是这套方法最有说服力的部分。<strong>CPU 一毫秒都没省，省的 96ms 全是等待</strong>：三次往返被叠成了一次。如果只贴&quot;509ms 优化到 96ms&quot;，读者会以为我写了多聪明的代码；实际是三个 <code>await</code> 改成 <code>Promise.all</code>，加上把 COUNT 和列表查询同批发出。</p>
<h2 id="五-文档与断言双向绑定"><a class="h-anchor" href="#五-文档与断言双向绑定">#</a>五、文档与断言双向绑定</h2>
<p>断言多了之后，新问题不是&quot;没写&quot;，是&quot;写完了没人知道它守什么&quot;。</p>
<p><code>PITFALLS.md</code> 每条固定五字段：现象、根因、复现、断言、出处。编号 <code>P-NNN</code> 分配后永不复用，17 条，<code>P-001</code> 到 <code>P-017</code>。</p>
<p><code>scripts/check-pitfalls.mjs</code> 做双向对账，两个方向的处理完全不同：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> missing = [...scripted].<span class="tok-f">filter</span>((x) =&gt; !documented.<span class="tok-f">has</span>(x));
<span class="tok-k">const</span> orphan  = [...documented].<span class="tok-f">filter</span>((x) =&gt; !scripted.<span class="tok-f">has</span>(x));
<span class="tok-c">// missing → fail：断言里冒出没登记的编号，说明有人在暗处加了断言没写文档</span>
<span class="tok-c">// orphan  → WARN：文档有条目但没人引用，那是&quot;已知但未自动化&quot;，不该卡 CI</span></code></pre></div>
<p>不对称是有意的。<strong>有断言没文档</strong>是欠账：半年后看到 <code>[P-014] FAIL</code>，得翻遍代码才知道它守什么。<strong>有文档没断言</strong>是明说的边界：文章末尾写了&quot;这条没做&quot;，读者知道，我也知道，它不该让 CI 变红。</p>
<p>这里踩过一次：第一次跑对账时 P-001（sticky 在 grid 里失效）被识别成 orphan，退出码 0。原因不是文档错了，是那条断言在 <code>check-toc-sticky.mjs</code> 里只跑真浏览器，静态扫描扫不到 <code>P-001</code> 字样。处理办法是把&quot;真机断言&quot;的编号登记方式写进文档，让对账脚本扫得到，而不是把警告级别提到 fail。</p>
<p>失败分支也验过：把脚本里一个编号改成不存在的 <code>P-999</code>，退出码立刻变 1。<strong>没验证过会失败的断言，和没写一样</strong>——这条适用于所有断言，包括断言断言本身的那个。</p>
<p><code>P-002</code>~<code>P-005</code> 这四条（图片尺寸、首屏占位、查询并行、日志字段）是最后补的，写在 <code>scripts/check-pitfalls-002-005.mjs</code> 里，扫 <code>public/</code> 的 HTML 和 <code>src/</code> 的源码，零依赖、不到 100ms。接入流程是先在 CI 外面单跑：8 个 HTML、30 个源码文件，7 条断言全过，没有误报；再把一条条件改成恒假，退出码 1，恢复。全部跑干净之后才进 <code>npm test</code>。</p>
<p>第一次跑 002-005 真抓到过一处：<code>P-003</code> 那条的判定偏宽松——找不到目标容器时按通过计。本站 public 模板里 0 处占位容器，所以按通过走，但这是个真边界，写进了 PITFALLS 的&quot;明说的没做&quot;。</p>
<h2 id="六-明说的没做"><a class="h-anchor" href="#六-明说的没做">#</a>六、明说的没做</h2>
<div class="table-wrap"><table><thead><tr><th>边界</th><th>现状</th><th>为什么没做</th></tr></thead><tbody><tr><td>语义断言不能穷举</td><td>只覆盖 <code>isPartOf</code> / <code>position</code> / <code>headline</code> 三类</td><td>语义错误没有完备判据，写多少都有漏。这类断言是&quot;踩一个补一个&quot;，不是一次做完</td></tr><tr><td><code>P-003</code> 判定偏宽松</td><td>找不到目标容器时按通过计</td><td>避免误伤改版中的页面。想严格就改成&quot;找不到即失败&quot;，代价是每次改版都要先补容器</td></tr><tr><td>对比度只覆盖 CSS 变量</td><td><code>&lt;img&gt;</code> 的 alt 文本、焦点可见性仍靠人工</td><td>相对亮度公式只对&quot;已知 fg/bg&quot;有效，alt 的底色取决于图片本身，算不出来</td></tr><tr><td>没有视觉回归截图</td><td>样式塌了只有断言能兜</td><td>截图对比要维护基线图、要容忍渲染抖动，成本比收益高。现在靠 computed style 基线兜最关键的几个值</td></tr><tr><td>体积基线只挡变大</td><td><code>+10%</code> 单向阈值</td><td>变小可能是好事（真优化），也可能是坏事（样式被误删）。后者由 computed style 基线挡，不靠体积</td></tr><tr><td>orphan 只警告</td><td>不 fail</td><td>有些坑确实只能靠人记，比如&quot;主题切换要 simulate no-preference&quot;。变成 fail 会逼出假断言</td></tr></tbody></table></div>
<p>还有一条是效率取舍：<code>check:browser</code> 每次要起 Worker、灌 D1 夹具，一轮几十秒，只适合提交前跑。&quot;改一行跑一次&quot;靠的是 <code>npm test</code> 里的纯文本断言——它们如果哪天也变成需要起服务，这套分工就垮了。</p>
<p>最后回到那篇自指文章的原话：<strong>语法对的、引用活的、语义错的</strong>。这一类错误不会自己消失，也不会被更聪明的工具替你发现。你只能决定要不要写那一行 <code>assert</code>。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<p>前五步不用起服务：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span><span class="code-ln">21 行</span></span><button class="copy-btn">复制</button></div><pre class="code-block has-ln"><span class="gutter">1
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
21</span><code class="language-bash"><span class="tok-c"># 1. 语义断言的形状：故意自指，看断言能不能红</span>
<span class="tok-k">node</span> -e <span class="tok-s">&quot;import(&#39;./src/seo.js&#39;).then(({postLd})=&gt;{const o=&#39;https://x&#39;,g=postLd({site:{name:&#39;B&#39;},origin:o,url:o+&#39;/p/x&#39;,post:{slug:&#39;x&#39;,title:&#39;T&#39;,series:&#39;S&#39;,series_order:1}})[&#39;@graph&#39;][0];console.log(g.isPartOf.url,&#39;| position&#39;,g.position)})&quot;</span>
<span class="tok-c"># 期望：https://x/series/S | position 1 —— 不含 /p/x</span>

<span class="tok-c"># 2. 体积基线：首次写基线，第二次起守增长</span>
<span class="tok-k">node</span> scripts/check-size.mjs --write-baseline
<span class="tok-k">cp</span> scripts/.size-baseline.json /tmp/base.bak
<span class="tok-k">node</span> scripts/check-size.mjs                       <span class="tok-c"># 期望全 pass</span>
<span class="tok-k">node</span> -e <span class="tok-s">&quot;const f=&#39;scripts/.size-baseline.json&#39;,j=require(&#39;./&#39;+f);j[&#39;style.css&#39;]=1;require(&#39;fs&#39;).writeFileSync(f,JSON.stringify(j))&quot;</span>
<span class="tok-k">node</span> scripts/check-size.mjs                       <span class="tok-c"># 期望 exit 1</span>
<span class="tok-k">cp</span> /tmp/base.bak scripts/.size-baseline.json

<span class="tok-c"># 3. 对比度：126 个比值</span>
<span class="tok-k">node</span> scripts/check-contrast.mjs                   <span class="tok-c"># 期望 14 组通过 / 0 组踩线</span>

<span class="tok-c"># 4. 文档双向对账 + 静态断言</span>
<span class="tok-k">node</span> scripts/check-pitfalls-<span class="tok-n">002</span>-<span class="tok-n">005.mjs</span> public    <span class="tok-c"># 期望 7/7，exit 0</span>
<span class="tok-k">node</span> scripts/check-pitfalls.mjs                   <span class="tok-c"># 期望 exit 0</span>

<span class="tok-c"># 5. 全量单测（纯 Node，无浏览器）</span>
<span class="tok-k">npm</span> test</code></pre></div>
<p>第 2 步是唯一会改文件的：先把基线备份，改完还回去。这一步的意义是让你亲眼看到那条断言真的会红——一个从来没红过的阈值，你不知道它到底在守什么。</p>
<p><a class="tag-inline" href="/tag/debugging">#debugging</a> <a class="tag-inline" href="/tag/css">#css</a> <a class="tag-inline" href="/tag/seo">#seo</a> <a class="tag-inline" href="/tag/workers">#workers</a></p>', cover_body = '',
                 summary = '同一个月被三个问题绊住：结构化数据 isPartOf 指向文章自己、体积基线只有数字没有闸、对比度肉眼看着没问题。把三件事都变成进 npm test 的断言，关键不是写得多，而是断"错误的形状"而非"期望的值"——断错误形状才能让注入真的变红。549ms 拆成冷启动 370 + 排队 96，CPU 两版一毫秒没省。', category = 'teardown',
                 published_at = '2027-05-12 01:00:00', updated_at = datetime('now')
  WHERE slug = 'ci-assertions';

INSERT INTO tags (name) VALUES ('ci') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'ci-assertions' AND t.name = 'ci';
INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'ci-assertions' AND t.name = 'testing';
INSERT INTO tags (name) VALUES ('seo') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'ci-assertions' AND t.name = 'seo';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('contrast-assert', '对比度断言：30 行脚本替你盯住黑白灰', '## 结论

对比度是最容易"看着没问题"的一类回归。灰阶差一档，肉眼看不出；主题多一套，漏掉的那套没人点开；改一个 `--muted`，你能想到的页面都对了，想不到的那两个已经踩线。

本站有 6 套主题 × 明暗 = 14 组变量、9 对真实存在的角色配色，一共 126 个比值。我写了一个不依赖浏览器的脚本，读 CSS 变量、算 WCAG 比值、逐对比 4.5:1，30 行核心逻辑，跑一次不到 100ms。它第一次跑就抓到 12 组 `--muted` 掉到 4.16~4.49——都在 good 和 fail 之间那条最容易被眼睛放过的带里。

这篇讲的是三件事：为什么"把 CSS 里所有变量塞进一张表"是假断言、14 组主题怎么按选择器分块解析、以及阈值和角色对为什么必须按实际用途定而不是按规范全排列。

## 一、现象：肉眼看着没问题，数字在踩线

起因是[样式表做减法那篇](/p/css-minimal-set-tradeoffs)里那句"7 套主题"——我顺手去核每个主题的 `--muted`，发现某个暗色主题里的日期文字是 `#9a9a9a` 配 `#141518` 背景。看着是舒服的灰，算出来 4.23:1，低于 WCAG AA 正文要求的 4.5:1。

问题在于 `--muted` 在本站用在 11.5~14.5px 的日期、标签、面包屑、卡片元信息上。这不是"大字"，不能按 3:1 的大字口径放行。它属正文级，一律得按 4.5 守。

更难的是这类错**不会在单一主题上暴露**。默认亮色主题是对的，你切到自己常用的暗色也是对的，出错的是某个不常用的主题 × 某个模式。7 套主题 × 2 模式，人工逐对点开核一遍，得记住 126 个位置——没人会这么干。

于是第一版脚本我写得很朴素：把 CSS 里所有 `--xxx` 变量抓出来，所有前景色和所有背景色做全排列，每对算一次比值。跑出来的结果有 200 多条，一大半是 `--fg on --accent` 这种站上根本不存在的组合——全站没有任何一处写 `background: var(--accent)`。这些告警没人会去处理，看两次就关掉了。**一个产生大量假告警的检查，等于没有检查。**

## 二、根因：全局表覆盖，只测到最后一套主题

第一版还有个更隐蔽的错：`--muted` 在每套主题里都定义了一遍。我用一个全局 map 收集，后面的定义覆盖前面的，最后只留下最后一套主题的值。跑出来全绿，我以为没问题——实际上只测了最后一套。

这是"假断言"里最坏的一种：它给你绿色，让你以为被守住了。

修法是按选择器块分主题解析，不合并：

```js
for (const m of text.matchAll(/([^{}]*\{[^{}]*\})/g)) {
  const sel = m[1].slice(0, m[1].indexOf(''{'')).trim();
  if (!sel.startsWith('':root'')) continue;
  const vars = {};
  for (const v of m[1].matchAll(/(--[\w-]+)\s*:\s*([^;]+);/g)) vars[v[1]] = v[2].trim();
  if (Object.keys(vars).length) out.push({ sel, vars });
}
```

每块 `{}` 单独存成 `{sel, vars}`，不写进同一个 map。主题名从 `:root[data-theme="forest"]` 这样的选择器里正则提取，明暗从 `:root[data-mode="dark"]` 和 `:root[data-theme="forest"][data-mode="dark"]` 里取。最后按"基础变量 → 明暗覆盖 → 主题覆盖 → 主题明暗覆盖"的顺序合并出 14 组变量：

```js
const combos = [
  [''page(默认)'', ''light''], [''page(默认)'', ''dark''],
  ...themes.flatMap((t) => [[t, ''light''], [t, ''dark'']]),
];
```

14 组不是猜的，是从 CSS 里实际出现的 `data-theme` 值数出来的。加一套主题，组数自动 +2，不用改脚本。

还有一层：CSS 里的变量值未必是 `#hex`。本站同时存在三种写法：

| 写法 | 例子 | 解析方式 |
|---|---|---|
| `#hex` | `#9a9a9a` | 3/4/6/8 位都展开成 RGB |
| `rgb()/rgba()` | `rgb(154 154 154)` | 取前三个通道，忽略 alpha |
| `hsl()` | `hsl(220 12% 62%)` | HSL → RGB 标准转换 |
| `light-dark(亮, 暗)` | `light-dark(#2b2b2f, #d6d6da)` | 按当前模式取一个分支 |
| `var(--x, fallback)` | `var(--muted, #888)` | 递归展开，带循环引用检测 |

`light-dark()` 必须用模式解，不能把两个值都当字符串比较。`var()` 递归要带 `seen` 集合——本站没有循环引用，但脚本是通用的，真遇到就得退出而不是无限递归。`color-mix()` 和 `currentColor` 解不出来，直接跳过并计为不可解析，不猜。

## 三、实测数字：修之前 12 组踩线

第一次跑（修色值之前）的结果：

| 组合范围 | 踩线角色 | 比值区间 | 阈值 |
|---|---|---|---|
| 12 组（多种主题 × 明暗） | `--muted` on 各背景 | 4.16~4.49 | 4.5 |
| 全部 14 组 | 正文 `--fg`、`--fg-soft` | 全部 > 7 | 4.5 |
| 全部 14 组 | `--accent` 相关 | 修复后最低 4.51 | 4.5 |

修完再跑，同样的 126 对，全部达标。最低的一对是 `forest·light` 的标签 hover 4.51，离阈值只有 0.01——这个数字我很在意，因为它说明阈值不是随便定的宽松线：稍微调深一点强调色，这条就会红。

修法不是把 `--muted` 统一调亮。每套主题的背景不同，需要的提亮幅度也不同，我是按脚本输出的 12 组失败值逐个调、逐个重跑，直到全绿。纯靠肉眼调会出现"这套亮了那套又暗了"，因为一个变量在多套主题里各有独立定义。

修完之后脚本输出：

```text
[P-015] 14 组通过 / 0 组踩线
✓ 对比度全部达标
```

`--verbose` 会把 126 条逐对打出来，用来排查"到底是哪一对最接近阈值"。这个模式不进 CI 默认输出——126 行日志淹没在其他断言里，等于没有日志。

## 四、修法：只列真实存在的角色对

PAIRS 表是整个脚本的核心，也是它和"通用对比度检查器"的区别：

```js
const PAIRS = [
  [''--fg'', ''--bg'', ''正文'', MIN],
  [''--fg-soft'', ''--bg'', ''次要正文'', MIN],
  [''--muted'', ''--bg'', ''日期/标签/面包屑'', MIN],
  [''--fg'', ''--bg-soft'', ''卡片正文'', MIN],
  [''--muted'', ''--bg-soft'', ''卡片内次要文字'', MIN],
  [''--fg'', ''--card'', ''卡片标题'', MIN],
  [''--muted'', ''--card'', ''卡片内元信息'', MIN],
  [''--accent'', ''--bg'', ''强调色/当前导航'', MIN],
  [''--accent'', ''--bg-soft'', ''标签 hover'', MIN],
];
```

9 对，每一对都对应站上一个真实的设计决策。"日期/标签/面包屑"这个 label 不是注释，是给人看的定位信息——断言失败时输出的是 `anzhiyu·dark 日期/标签/面包屑: --muted on --bg = 4.23 (需 4.5)`，一眼知道去哪儿改。

为什么不做全排列：站上有 5~6 个前景变量、3~4 个背景变量，全排列 20 多对 × 14 组主题 = 300 多条，其中大部分组合在页面上不存在。告警多到一定程度，人就会开始忽略全部告警——这是安全检查和可访问性检查共同的失败模式。

为什么 `--accent` 只和背景配、不和 `--fg` 配：全站没有任何一处写 `background: var(--accent)`，强调色只出现在文字、边框、导航下划线和 5px 圆点上。要是哪天真做了实底强调按钮，PAIRS 里得加一行 `--fg-on-accent`——但那时按钮本身也得定义专用前景变量，不能拿现有 `--fg` 凑。

阈值 4.5:1 是 WCAG AA 正文标准，大字（≥18pt 或 ≥14pt 粗体）可以放松到 3:1。本站 `--muted` 用在 11.5~14.5px 上，不够大字门槛，所以一律 4.5。脚本里留了 `MIN_LARGE = 3` 的常量，但没有对应的 PAIRS 条目——没到用的时候就不写，写了不用就是噪音。

## 五、怎么接进 CI

脚本本身零依赖，只用 Node 内置的 `fs` / `path`，解析和比值计算都是自己写的 30 行。接法两条：

```json
"test:contrast": "node scripts/test-contrast.mjs",
"check:a11y": "node scripts/check-contrast.mjs"
```

`test-contrast.mjs` 是单测版本，import 同一个 `checkContrast()` 实现，断言 `fail === 0`——共用实现是为了避免两套 PAIRS 漂移。CI 里两条都跑，一条进 `npm test`，一条进 `npm run check`。

失败时退出码 1，输出直接给到具体值和位置：

```text
FAIL forest·light     标签 hover: --accent on --bg-soft = 4.31 (需 4.5)

[P-015] 13 组通过 / 1 组踩线
✗ 对比度不达标
```

不会只说"对比度不达标"然后让你自己去查。

脚本还有个边界：`dirs` 参数默认扫 `public` + `public/theme`，也就是 CSS 的实际分布。传别的目录就只扫那个目录——这个口子是给将来拆 CSS 文件用的，现在没拆，见[样式表那篇](/p/css-minimal-set-tradeoffs)里的取舍。

## 六、明说的没做

| 没做的 | 现状 | 边界在哪 |
|---|---|---|
| 图片上的文字对比度 | 不检查 | 需要读图、取像素，超出"读 CSS 变量"的范围。本站图片上不叠文字，没有使用场景 |
| 动态状态的对比度 | 只测静态变量 | `:hover`、`:focus`、`:disabled` 里的颜色变化不在这 14 组里。9 对角色里有"标签 hover"，但它取的是 `--accent` 的静态值 |
| `color-mix()` / `currentColor` | 跳过并计不可解析 | 本站 CSS 里出现了，但不在 PAIRS 涉及的变量上。真要支持，得实现一个完整的 CSS 颜色解析器，成本远超收益 |
| alpha 通道 | `rgba()` 只取前三通道 | 本站前景色都是不透明的；半透明文字的对比度得和背后的实际像素算，静态分析做不到 |
| 自动化修色值 | 只报告，不改 CSS | 提亮多少由人决定——它是设计决策，不是数学题。脚本给数字，不给答案 |

还有一条元层面的边界：对比度达标不等于可访问性达标。键盘焦点顺序、屏幕阅读器标签、触控目标尺寸、减少动画偏好，这些是[另一组断言](/p/theme-transition-class)的事。这篇只守颜色这一个维度，守得窄才守得住。

## 怎么自己验一遍

```bash
# 1. 全量跑，期望 126 条 pass、退出码 0
node scripts/check-contrast.mjs

# 2. 逐对看数字，找最接近阈值的那一对
node scripts/check-contrast.mjs --verbose | sort -t= -k2 -n | head -10

# 3. 失败分支：临时把某主题 --muted 调暗，期望 exit 1 + 具体值
cp public/theme/forest.css /tmp/forest.bak
# 手动把 --muted 改暗一档，例如 #7a7a80 → #6a6a70
node scripts/check-contrast.mjs       # 期望 FAIL，指出组合、角色、比值
cp /tmp/forest.bak public/theme/forest.css

# 4. 确认单测和体检脚本共用同一套实现
grep -n "checkContrast" scripts/test-contrast.mjs scripts/check-contrast.mjs
# 期望：两边 import 自同一个文件，没有各自维护的 PAIRS
```

第 2 步的 `sort` 只对 `--verbose` 输出有效，按等号后的比值升序排。它告诉你哪一对离阈值最近——下次改配色时先动那些有余量的，别碰贴线的。

#accessibility #css #testing #contrast
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>对比度是最容易&quot;看着没问题&quot;的一类回归。灰阶差一档，肉眼看不出；主题多一套，漏掉的那套没人点开；改一个 <code>--muted</code>，你能想到的页面都对了，想不到的那两个已经踩线。</p>
<p>本站有 6 套主题 × 明暗 = 14 组变量、9 对真实存在的角色配色，一共 126 个比值。我写了一个不依赖浏览器的脚本，读 CSS 变量、算 WCAG 比值、逐对比 4.5:1，30 行核心逻辑，跑一次不到 100ms。它第一次跑就抓到 12 组 <code>--muted</code> 掉到 4.16~4.49——都在 good 和 fail 之间那条最容易被眼睛放过的带里。</p>
<p>这篇讲的是三件事：为什么&quot;把 CSS 里所有变量塞进一张表&quot;是假断言、14 组主题怎么按选择器分块解析、以及阈值和角色对为什么必须按实际用途定而不是按规范全排列。</p>
<h2 id="一-现象-肉眼看着没问题-数字在踩线"><a class="h-anchor" href="#一-现象-肉眼看着没问题-数字在踩线">#</a>一、现象：肉眼看着没问题，数字在踩线</h2>
<p>起因是<a href="/p/css-minimal-set-tradeoffs">样式表做减法那篇</a>里那句&quot;7 套主题&quot;——我顺手去核每个主题的 <code>--muted</code>，发现某个暗色主题里的日期文字是 <code>#9a9a9a</code> 配 <code>#141518</code> 背景。看着是舒服的灰，算出来 4.23:1，低于 WCAG AA 正文要求的 4.5:1。</p>
<p>问题在于 <code>--muted</code> 在本站用在 11.5~14.5px 的日期、标签、面包屑、卡片元信息上。这不是&quot;大字&quot;，不能按 3:1 的大字口径放行。它属正文级，一律得按 4.5 守。</p>
<p>更难的是这类错<strong>不会在单一主题上暴露</strong>。默认亮色主题是对的，你切到自己常用的暗色也是对的，出错的是某个不常用的主题 × 某个模式。7 套主题 × 2 模式，人工逐对点开核一遍，得记住 126 个位置——没人会这么干。</p>
<p>于是第一版脚本我写得很朴素：把 CSS 里所有 <code>--xxx</code> 变量抓出来，所有前景色和所有背景色做全排列，每对算一次比值。跑出来的结果有 200 多条，一大半是 <code>--fg on --accent</code> 这种站上根本不存在的组合——全站没有任何一处写 <code>background: var(--accent)</code>。这些告警没人会去处理，看两次就关掉了。<strong>一个产生大量假告警的检查，等于没有检查。</strong></p>
<h2 id="二-根因-全局表覆盖-只测到最后一套主题"><a class="h-anchor" href="#二-根因-全局表覆盖-只测到最后一套主题">#</a>二、根因：全局表覆盖，只测到最后一套主题</h2>
<p>第一版还有个更隐蔽的错：<code>--muted</code> 在每套主题里都定义了一遍。我用一个全局 map 收集，后面的定义覆盖前面的，最后只留下最后一套主题的值。跑出来全绿，我以为没问题——实际上只测了最后一套。</p>
<p>这是&quot;假断言&quot;里最坏的一种：它给你绿色，让你以为被守住了。</p>
<p>修法是按选择器块分主题解析，不合并：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">for</span> (<span class="tok-k">const</span> m <span class="tok-k">of</span> text.<span class="tok-f">matchAll</span>(/([^{}]*\{[^{}]*\})/g)) {
  <span class="tok-k">const</span> sel = m[<span class="tok-n">1</span>].<span class="tok-f">slice</span>(<span class="tok-n">0</span>, m[<span class="tok-n">1</span>].<span class="tok-f">indexOf</span>(<span class="tok-s">&#39;{&#39;</span>)).<span class="tok-f">trim</span>();
  <span class="tok-k">if</span> (!sel.<span class="tok-f">startsWith</span>(<span class="tok-s">&#39;:root&#39;</span>)) <span class="tok-k">continue</span>;
  <span class="tok-k">const</span> vars = {};
  <span class="tok-k">for</span> (<span class="tok-k">const</span> v <span class="tok-k">of</span> m[<span class="tok-n">1</span>].<span class="tok-f">matchAll</span>(/(--[\w-]+)\s*:\s*([^;]+);/g)) vars[v[<span class="tok-n">1</span>]] = v[<span class="tok-n">2</span>].<span class="tok-f">trim</span>();
  <span class="tok-k">if</span> (Object.<span class="tok-f">keys</span>(vars).length) out.<span class="tok-f">push</span>({ sel, vars });
}</code></pre></div>
<p>每块 <code>{}</code> 单独存成 <code>{sel, vars}</code>，不写进同一个 map。主题名从 <code>:root[data-theme=&quot;forest&quot;]</code> 这样的选择器里正则提取，明暗从 <code>:root[data-mode=&quot;dark&quot;]</code> 和 <code>:root[data-theme=&quot;forest&quot;][data-mode=&quot;dark&quot;]</code> 里取。最后按&quot;基础变量 → 明暗覆盖 → 主题覆盖 → 主题明暗覆盖&quot;的顺序合并出 14 组变量：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> combos = [
  [<span class="tok-s">&#39;page(默认)&#39;</span>, <span class="tok-s">&#39;light&#39;</span>], [<span class="tok-s">&#39;page(默认)&#39;</span>, <span class="tok-s">&#39;dark&#39;</span>],
  ...themes.<span class="tok-f">flatMap</span>((t) =&gt; [[t, <span class="tok-s">&#39;light&#39;</span>], [t, <span class="tok-s">&#39;dark&#39;</span>]]),
];</code></pre></div>
<p>14 组不是猜的，是从 CSS 里实际出现的 <code>data-theme</code> 值数出来的。加一套主题，组数自动 +2，不用改脚本。</p>
<p>还有一层：CSS 里的变量值未必是 <code>#hex</code>。本站同时存在三种写法：</p>
<div class="table-wrap"><table><thead><tr><th>写法</th><th>例子</th><th>解析方式</th></tr></thead><tbody><tr><td><code>#hex</code></td><td><code>#9a9a9a</code></td><td>3/4/6/8 位都展开成 RGB</td></tr><tr><td><code>rgb()/rgba()</code></td><td><code>rgb(154 154 154)</code></td><td>取前三个通道，忽略 alpha</td></tr><tr><td><code>hsl()</code></td><td><code>hsl(220 12% 62%)</code></td><td>HSL → RGB 标准转换</td></tr><tr><td><code>light-dark(亮, 暗)</code></td><td><code>light-dark(#2b2b2f, #d6d6da)</code></td><td>按当前模式取一个分支</td></tr><tr><td><code>var(--x, fallback)</code></td><td><code>var(--muted, #888)</code></td><td>递归展开，带循环引用检测</td></tr></tbody></table></div>
<p><code>light-dark()</code> 必须用模式解，不能把两个值都当字符串比较。<code>var()</code> 递归要带 <code>seen</code> 集合——本站没有循环引用，但脚本是通用的，真遇到就得退出而不是无限递归。<code>color-mix()</code> 和 <code>currentColor</code> 解不出来，直接跳过并计为不可解析，不猜。</p>
<h2 id="三-实测数字-修之前-12-组踩线"><a class="h-anchor" href="#三-实测数字-修之前-12-组踩线">#</a>三、实测数字：修之前 12 组踩线</h2>
<p>第一次跑（修色值之前）的结果：</p>
<div class="table-wrap"><table><thead><tr><th>组合范围</th><th>踩线角色</th><th>比值区间</th><th>阈值</th></tr></thead><tbody><tr><td>12 组（多种主题 × 明暗）</td><td><code>--muted</code> on 各背景</td><td>4.16~4.49</td><td>4.5</td></tr><tr><td>全部 14 组</td><td>正文 <code>--fg</code>、<code>--fg-soft</code></td><td>全部 &gt; 7</td><td>4.5</td></tr><tr><td>全部 14 组</td><td><code>--accent</code> 相关</td><td>修复后最低 4.51</td><td>4.5</td></tr></tbody></table></div>
<p>修完再跑，同样的 126 对，全部达标。最低的一对是 <code>forest·light</code> 的标签 hover 4.51，离阈值只有 0.01——这个数字我很在意，因为它说明阈值不是随便定的宽松线：稍微调深一点强调色，这条就会红。</p>
<p>修法不是把 <code>--muted</code> 统一调亮。每套主题的背景不同，需要的提亮幅度也不同，我是按脚本输出的 12 组失败值逐个调、逐个重跑，直到全绿。纯靠肉眼调会出现&quot;这套亮了那套又暗了&quot;，因为一个变量在多套主题里各有独立定义。</p>
<p>修完之后脚本输出：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">[P-015] 14 组通过 / 0 组踩线
✓ 对比度全部达标</code></pre></div>
<p><code>--verbose</code> 会把 126 条逐对打出来，用来排查&quot;到底是哪一对最接近阈值&quot;。这个模式不进 CI 默认输出——126 行日志淹没在其他断言里，等于没有日志。</p>
<h2 id="四-修法-只列真实存在的角色对"><a class="h-anchor" href="#四-修法-只列真实存在的角色对">#</a>四、修法：只列真实存在的角色对</h2>
<p>PAIRS 表是整个脚本的核心，也是它和&quot;通用对比度检查器&quot;的区别：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> PAIRS = [
  [<span class="tok-s">&#39;--fg&#39;</span>, <span class="tok-s">&#39;--bg&#39;</span>, <span class="tok-s">&#39;正文&#39;</span>, MIN],
  [<span class="tok-s">&#39;--fg-soft&#39;</span>, <span class="tok-s">&#39;--bg&#39;</span>, <span class="tok-s">&#39;次要正文&#39;</span>, MIN],
  [<span class="tok-s">&#39;--muted&#39;</span>, <span class="tok-s">&#39;--bg&#39;</span>, <span class="tok-s">&#39;日期/标签/面包屑&#39;</span>, MIN],
  [<span class="tok-s">&#39;--fg&#39;</span>, <span class="tok-s">&#39;--bg-soft&#39;</span>, <span class="tok-s">&#39;卡片正文&#39;</span>, MIN],
  [<span class="tok-s">&#39;--muted&#39;</span>, <span class="tok-s">&#39;--bg-soft&#39;</span>, <span class="tok-s">&#39;卡片内次要文字&#39;</span>, MIN],
  [<span class="tok-s">&#39;--fg&#39;</span>, <span class="tok-s">&#39;--card&#39;</span>, <span class="tok-s">&#39;卡片标题&#39;</span>, MIN],
  [<span class="tok-s">&#39;--muted&#39;</span>, <span class="tok-s">&#39;--card&#39;</span>, <span class="tok-s">&#39;卡片内元信息&#39;</span>, MIN],
  [<span class="tok-s">&#39;--accent&#39;</span>, <span class="tok-s">&#39;--bg&#39;</span>, <span class="tok-s">&#39;强调色/当前导航&#39;</span>, MIN],
  [<span class="tok-s">&#39;--accent&#39;</span>, <span class="tok-s">&#39;--bg-soft&#39;</span>, <span class="tok-s">&#39;标签 hover&#39;</span>, MIN],
];</code></pre></div>
<p>9 对，每一对都对应站上一个真实的设计决策。&quot;日期/标签/面包屑&quot;这个 label 不是注释，是给人看的定位信息——断言失败时输出的是 <code>anzhiyu·dark 日期/标签/面包屑: --muted on --bg = 4.23 (需 4.5)</code>，一眼知道去哪儿改。</p>
<p>为什么不做全排列：站上有 5~6 个前景变量、3~4 个背景变量，全排列 20 多对 × 14 组主题 = 300 多条，其中大部分组合在页面上不存在。告警多到一定程度，人就会开始忽略全部告警——这是安全检查和可访问性检查共同的失败模式。</p>
<p>为什么 <code>--accent</code> 只和背景配、不和 <code>--fg</code> 配：全站没有任何一处写 <code>background: var(--accent)</code>，强调色只出现在文字、边框、导航下划线和 5px 圆点上。要是哪天真做了实底强调按钮，PAIRS 里得加一行 <code>--fg-on-accent</code>——但那时按钮本身也得定义专用前景变量，不能拿现有 <code>--fg</code> 凑。</p>
<p>阈值 4.5:1 是 WCAG AA 正文标准，大字（≥18pt 或 ≥14pt 粗体）可以放松到 3:1。本站 <code>--muted</code> 用在 11.5~14.5px 上，不够大字门槛，所以一律 4.5。脚本里留了 <code>MIN_LARGE = 3</code> 的常量，但没有对应的 PAIRS 条目——没到用的时候就不写，写了不用就是噪音。</p>
<h2 id="五-怎么接进-ci"><a class="h-anchor" href="#五-怎么接进-ci">#</a>五、怎么接进 CI</h2>
<p>脚本本身零依赖，只用 Node 内置的 <code>fs</code> / <code>path</code>，解析和比值计算都是自己写的 30 行。接法两条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json"><span class="tok-s">&quot;test:contrast&quot;</span>: <span class="tok-s">&quot;node scripts/test-contrast.mjs&quot;</span>,
<span class="tok-s">&quot;check:a11y&quot;</span>: <span class="tok-s">&quot;node scripts/check-contrast.mjs&quot;</span></code></pre></div>
<p><code>test-contrast.mjs</code> 是单测版本，import 同一个 <code>checkContrast()</code> 实现，断言 <code>fail === 0</code>——共用实现是为了避免两套 PAIRS 漂移。CI 里两条都跑，一条进 <code>npm test</code>，一条进 <code>npm run check</code>。</p>
<p>失败时退出码 1，输出直接给到具体值和位置：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">FAIL forest·light     标签 hover: --accent on --bg-soft = 4.31 (需 4.5)

[P-015] 13 组通过 / 1 组踩线
✗ 对比度不达标</code></pre></div>
<p>不会只说&quot;对比度不达标&quot;然后让你自己去查。</p>
<p>脚本还有个边界：<code>dirs</code> 参数默认扫 <code>public</code> + <code>public/theme</code>，也就是 CSS 的实际分布。传别的目录就只扫那个目录——这个口子是给将来拆 CSS 文件用的，现在没拆，见<a href="/p/css-minimal-set-tradeoffs">样式表那篇</a>里的取舍。</p>
<h2 id="六-明说的没做"><a class="h-anchor" href="#六-明说的没做">#</a>六、明说的没做</h2>
<div class="table-wrap"><table><thead><tr><th>没做的</th><th>现状</th><th>边界在哪</th></tr></thead><tbody><tr><td>图片上的文字对比度</td><td>不检查</td><td>需要读图、取像素，超出&quot;读 CSS 变量&quot;的范围。本站图片上不叠文字，没有使用场景</td></tr><tr><td>动态状态的对比度</td><td>只测静态变量</td><td><code>:hover</code>、<code>:focus</code>、<code>:disabled</code> 里的颜色变化不在这 14 组里。9 对角色里有&quot;标签 hover&quot;，但它取的是 <code>--accent</code> 的静态值</td></tr><tr><td><code>color-mix()</code> / <code>currentColor</code></td><td>跳过并计不可解析</td><td>本站 CSS 里出现了，但不在 PAIRS 涉及的变量上。真要支持，得实现一个完整的 CSS 颜色解析器，成本远超收益</td></tr><tr><td>alpha 通道</td><td><code>rgba()</code> 只取前三通道</td><td>本站前景色都是不透明的；半透明文字的对比度得和背后的实际像素算，静态分析做不到</td></tr><tr><td>自动化修色值</td><td>只报告，不改 CSS</td><td>提亮多少由人决定——它是设计决策，不是数学题。脚本给数字，不给答案</td></tr></tbody></table></div>
<p>还有一条元层面的边界：对比度达标不等于可访问性达标。键盘焦点顺序、屏幕阅读器标签、触控目标尺寸、减少动画偏好，这些是<a href="/p/theme-transition-class">另一组断言</a>的事。这篇只守颜色这一个维度，守得窄才守得住。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 1. 全量跑，期望 126 条 pass、退出码 0</span>
<span class="tok-k">node</span> scripts/check-contrast.mjs

<span class="tok-c"># 2. 逐对看数字，找最接近阈值的那一对</span>
<span class="tok-k">node</span> scripts/check-contrast.mjs --verbose | sort -t= -k2 -n | head -<span class="tok-n">10</span>

<span class="tok-c"># 3. 失败分支：临时把某主题 --muted 调暗，期望 exit 1 + 具体值</span>
<span class="tok-k">cp</span> public/theme/forest.css /tmp/forest.bak
<span class="tok-c"># 手动把 --muted 改暗一档，例如 #7a7a80 → #6a6a70</span>
<span class="tok-k">node</span> scripts/check-contrast.mjs       <span class="tok-c"># 期望 FAIL，指出组合、角色、比值</span>
<span class="tok-k">cp</span> /tmp/forest.bak public/theme/forest.css

<span class="tok-c"># 4. 确认单测和体检脚本共用同一套实现</span>
<span class="tok-k">grep</span> -n <span class="tok-s">&quot;checkContrast&quot;</span> scripts/test-contrast.mjs scripts/check-contrast.mjs
<span class="tok-c"># 期望：两边 import 自同一个文件，没有各自维护的 PAIRS</span></code></pre></div>
<p>第 2 步的 <code>sort</code> 只对 <code>--verbose</code> 输出有效，按等号后的比值升序排。它告诉你哪一对离阈值最近——下次改配色时先动那些有余量的，别碰贴线的。</p>
<p><a class="tag-inline" href="/tag/accessibility">#accessibility</a> <a class="tag-inline" href="/tag/css">#css</a> <a class="tag-inline" href="/tag/testing">#testing</a> <a class="tag-inline" href="/tag/contrast">#contrast</a></p>', '', 'log', '对比度是最容易"看着没问题"的回归。本站 6 套主题×明暗=14 组变量、9 对角色配色、126 个比值，一个不依赖浏览器的脚本读 CSS 变量算 WCAG 比值，跑一次不到 100ms。第一次就抓到 12 组 --muted 落在 4.16~4.49 的踩线带。讲的是为什么"把所有变量塞进一张表"是假断言、14 组怎么按选择器分块解析。',
        '', 0, 0, 0, 1, '2027-05-19 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '对比度断言：30 行脚本替你盯住黑白灰', content = '## 结论

对比度是最容易"看着没问题"的一类回归。灰阶差一档，肉眼看不出；主题多一套，漏掉的那套没人点开；改一个 `--muted`，你能想到的页面都对了，想不到的那两个已经踩线。

本站有 6 套主题 × 明暗 = 14 组变量、9 对真实存在的角色配色，一共 126 个比值。我写了一个不依赖浏览器的脚本，读 CSS 变量、算 WCAG 比值、逐对比 4.5:1，30 行核心逻辑，跑一次不到 100ms。它第一次跑就抓到 12 组 `--muted` 掉到 4.16~4.49——都在 good 和 fail 之间那条最容易被眼睛放过的带里。

这篇讲的是三件事：为什么"把 CSS 里所有变量塞进一张表"是假断言、14 组主题怎么按选择器分块解析、以及阈值和角色对为什么必须按实际用途定而不是按规范全排列。

## 一、现象：肉眼看着没问题，数字在踩线

起因是[样式表做减法那篇](/p/css-minimal-set-tradeoffs)里那句"7 套主题"——我顺手去核每个主题的 `--muted`，发现某个暗色主题里的日期文字是 `#9a9a9a` 配 `#141518` 背景。看着是舒服的灰，算出来 4.23:1，低于 WCAG AA 正文要求的 4.5:1。

问题在于 `--muted` 在本站用在 11.5~14.5px 的日期、标签、面包屑、卡片元信息上。这不是"大字"，不能按 3:1 的大字口径放行。它属正文级，一律得按 4.5 守。

更难的是这类错**不会在单一主题上暴露**。默认亮色主题是对的，你切到自己常用的暗色也是对的，出错的是某个不常用的主题 × 某个模式。7 套主题 × 2 模式，人工逐对点开核一遍，得记住 126 个位置——没人会这么干。

于是第一版脚本我写得很朴素：把 CSS 里所有 `--xxx` 变量抓出来，所有前景色和所有背景色做全排列，每对算一次比值。跑出来的结果有 200 多条，一大半是 `--fg on --accent` 这种站上根本不存在的组合——全站没有任何一处写 `background: var(--accent)`。这些告警没人会去处理，看两次就关掉了。**一个产生大量假告警的检查，等于没有检查。**

## 二、根因：全局表覆盖，只测到最后一套主题

第一版还有个更隐蔽的错：`--muted` 在每套主题里都定义了一遍。我用一个全局 map 收集，后面的定义覆盖前面的，最后只留下最后一套主题的值。跑出来全绿，我以为没问题——实际上只测了最后一套。

这是"假断言"里最坏的一种：它给你绿色，让你以为被守住了。

修法是按选择器块分主题解析，不合并：

```js
for (const m of text.matchAll(/([^{}]*\{[^{}]*\})/g)) {
  const sel = m[1].slice(0, m[1].indexOf(''{'')).trim();
  if (!sel.startsWith('':root'')) continue;
  const vars = {};
  for (const v of m[1].matchAll(/(--[\w-]+)\s*:\s*([^;]+);/g)) vars[v[1]] = v[2].trim();
  if (Object.keys(vars).length) out.push({ sel, vars });
}
```

每块 `{}` 单独存成 `{sel, vars}`，不写进同一个 map。主题名从 `:root[data-theme="forest"]` 这样的选择器里正则提取，明暗从 `:root[data-mode="dark"]` 和 `:root[data-theme="forest"][data-mode="dark"]` 里取。最后按"基础变量 → 明暗覆盖 → 主题覆盖 → 主题明暗覆盖"的顺序合并出 14 组变量：

```js
const combos = [
  [''page(默认)'', ''light''], [''page(默认)'', ''dark''],
  ...themes.flatMap((t) => [[t, ''light''], [t, ''dark'']]),
];
```

14 组不是猜的，是从 CSS 里实际出现的 `data-theme` 值数出来的。加一套主题，组数自动 +2，不用改脚本。

还有一层：CSS 里的变量值未必是 `#hex`。本站同时存在三种写法：

| 写法 | 例子 | 解析方式 |
|---|---|---|
| `#hex` | `#9a9a9a` | 3/4/6/8 位都展开成 RGB |
| `rgb()/rgba()` | `rgb(154 154 154)` | 取前三个通道，忽略 alpha |
| `hsl()` | `hsl(220 12% 62%)` | HSL → RGB 标准转换 |
| `light-dark(亮, 暗)` | `light-dark(#2b2b2f, #d6d6da)` | 按当前模式取一个分支 |
| `var(--x, fallback)` | `var(--muted, #888)` | 递归展开，带循环引用检测 |

`light-dark()` 必须用模式解，不能把两个值都当字符串比较。`var()` 递归要带 `seen` 集合——本站没有循环引用，但脚本是通用的，真遇到就得退出而不是无限递归。`color-mix()` 和 `currentColor` 解不出来，直接跳过并计为不可解析，不猜。

## 三、实测数字：修之前 12 组踩线

第一次跑（修色值之前）的结果：

| 组合范围 | 踩线角色 | 比值区间 | 阈值 |
|---|---|---|---|
| 12 组（多种主题 × 明暗） | `--muted` on 各背景 | 4.16~4.49 | 4.5 |
| 全部 14 组 | 正文 `--fg`、`--fg-soft` | 全部 > 7 | 4.5 |
| 全部 14 组 | `--accent` 相关 | 修复后最低 4.51 | 4.5 |

修完再跑，同样的 126 对，全部达标。最低的一对是 `forest·light` 的标签 hover 4.51，离阈值只有 0.01——这个数字我很在意，因为它说明阈值不是随便定的宽松线：稍微调深一点强调色，这条就会红。

修法不是把 `--muted` 统一调亮。每套主题的背景不同，需要的提亮幅度也不同，我是按脚本输出的 12 组失败值逐个调、逐个重跑，直到全绿。纯靠肉眼调会出现"这套亮了那套又暗了"，因为一个变量在多套主题里各有独立定义。

修完之后脚本输出：

```text
[P-015] 14 组通过 / 0 组踩线
✓ 对比度全部达标
```

`--verbose` 会把 126 条逐对打出来，用来排查"到底是哪一对最接近阈值"。这个模式不进 CI 默认输出——126 行日志淹没在其他断言里，等于没有日志。

## 四、修法：只列真实存在的角色对

PAIRS 表是整个脚本的核心，也是它和"通用对比度检查器"的区别：

```js
const PAIRS = [
  [''--fg'', ''--bg'', ''正文'', MIN],
  [''--fg-soft'', ''--bg'', ''次要正文'', MIN],
  [''--muted'', ''--bg'', ''日期/标签/面包屑'', MIN],
  [''--fg'', ''--bg-soft'', ''卡片正文'', MIN],
  [''--muted'', ''--bg-soft'', ''卡片内次要文字'', MIN],
  [''--fg'', ''--card'', ''卡片标题'', MIN],
  [''--muted'', ''--card'', ''卡片内元信息'', MIN],
  [''--accent'', ''--bg'', ''强调色/当前导航'', MIN],
  [''--accent'', ''--bg-soft'', ''标签 hover'', MIN],
];
```

9 对，每一对都对应站上一个真实的设计决策。"日期/标签/面包屑"这个 label 不是注释，是给人看的定位信息——断言失败时输出的是 `anzhiyu·dark 日期/标签/面包屑: --muted on --bg = 4.23 (需 4.5)`，一眼知道去哪儿改。

为什么不做全排列：站上有 5~6 个前景变量、3~4 个背景变量，全排列 20 多对 × 14 组主题 = 300 多条，其中大部分组合在页面上不存在。告警多到一定程度，人就会开始忽略全部告警——这是安全检查和可访问性检查共同的失败模式。

为什么 `--accent` 只和背景配、不和 `--fg` 配：全站没有任何一处写 `background: var(--accent)`，强调色只出现在文字、边框、导航下划线和 5px 圆点上。要是哪天真做了实底强调按钮，PAIRS 里得加一行 `--fg-on-accent`——但那时按钮本身也得定义专用前景变量，不能拿现有 `--fg` 凑。

阈值 4.5:1 是 WCAG AA 正文标准，大字（≥18pt 或 ≥14pt 粗体）可以放松到 3:1。本站 `--muted` 用在 11.5~14.5px 上，不够大字门槛，所以一律 4.5。脚本里留了 `MIN_LARGE = 3` 的常量，但没有对应的 PAIRS 条目——没到用的时候就不写，写了不用就是噪音。

## 五、怎么接进 CI

脚本本身零依赖，只用 Node 内置的 `fs` / `path`，解析和比值计算都是自己写的 30 行。接法两条：

```json
"test:contrast": "node scripts/test-contrast.mjs",
"check:a11y": "node scripts/check-contrast.mjs"
```

`test-contrast.mjs` 是单测版本，import 同一个 `checkContrast()` 实现，断言 `fail === 0`——共用实现是为了避免两套 PAIRS 漂移。CI 里两条都跑，一条进 `npm test`，一条进 `npm run check`。

失败时退出码 1，输出直接给到具体值和位置：

```text
FAIL forest·light     标签 hover: --accent on --bg-soft = 4.31 (需 4.5)

[P-015] 13 组通过 / 1 组踩线
✗ 对比度不达标
```

不会只说"对比度不达标"然后让你自己去查。

脚本还有个边界：`dirs` 参数默认扫 `public` + `public/theme`，也就是 CSS 的实际分布。传别的目录就只扫那个目录——这个口子是给将来拆 CSS 文件用的，现在没拆，见[样式表那篇](/p/css-minimal-set-tradeoffs)里的取舍。

## 六、明说的没做

| 没做的 | 现状 | 边界在哪 |
|---|---|---|
| 图片上的文字对比度 | 不检查 | 需要读图、取像素，超出"读 CSS 变量"的范围。本站图片上不叠文字，没有使用场景 |
| 动态状态的对比度 | 只测静态变量 | `:hover`、`:focus`、`:disabled` 里的颜色变化不在这 14 组里。9 对角色里有"标签 hover"，但它取的是 `--accent` 的静态值 |
| `color-mix()` / `currentColor` | 跳过并计不可解析 | 本站 CSS 里出现了，但不在 PAIRS 涉及的变量上。真要支持，得实现一个完整的 CSS 颜色解析器，成本远超收益 |
| alpha 通道 | `rgba()` 只取前三通道 | 本站前景色都是不透明的；半透明文字的对比度得和背后的实际像素算，静态分析做不到 |
| 自动化修色值 | 只报告，不改 CSS | 提亮多少由人决定——它是设计决策，不是数学题。脚本给数字，不给答案 |

还有一条元层面的边界：对比度达标不等于可访问性达标。键盘焦点顺序、屏幕阅读器标签、触控目标尺寸、减少动画偏好，这些是[另一组断言](/p/theme-transition-class)的事。这篇只守颜色这一个维度，守得窄才守得住。

## 怎么自己验一遍

```bash
# 1. 全量跑，期望 126 条 pass、退出码 0
node scripts/check-contrast.mjs

# 2. 逐对看数字，找最接近阈值的那一对
node scripts/check-contrast.mjs --verbose | sort -t= -k2 -n | head -10

# 3. 失败分支：临时把某主题 --muted 调暗，期望 exit 1 + 具体值
cp public/theme/forest.css /tmp/forest.bak
# 手动把 --muted 改暗一档，例如 #7a7a80 → #6a6a70
node scripts/check-contrast.mjs       # 期望 FAIL，指出组合、角色、比值
cp /tmp/forest.bak public/theme/forest.css

# 4. 确认单测和体检脚本共用同一套实现
grep -n "checkContrast" scripts/test-contrast.mjs scripts/check-contrast.mjs
# 期望：两边 import 自同一个文件，没有各自维护的 PAIRS
```

第 2 步的 `sort` 只对 `--verbose` 输出有效，按等号后的比值升序排。它告诉你哪一对离阈值最近——下次改配色时先动那些有余量的，别碰贴线的。

#accessibility #css #testing #contrast
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>对比度是最容易&quot;看着没问题&quot;的一类回归。灰阶差一档，肉眼看不出；主题多一套，漏掉的那套没人点开；改一个 <code>--muted</code>，你能想到的页面都对了，想不到的那两个已经踩线。</p>
<p>本站有 6 套主题 × 明暗 = 14 组变量、9 对真实存在的角色配色，一共 126 个比值。我写了一个不依赖浏览器的脚本，读 CSS 变量、算 WCAG 比值、逐对比 4.5:1，30 行核心逻辑，跑一次不到 100ms。它第一次跑就抓到 12 组 <code>--muted</code> 掉到 4.16~4.49——都在 good 和 fail 之间那条最容易被眼睛放过的带里。</p>
<p>这篇讲的是三件事：为什么&quot;把 CSS 里所有变量塞进一张表&quot;是假断言、14 组主题怎么按选择器分块解析、以及阈值和角色对为什么必须按实际用途定而不是按规范全排列。</p>
<h2 id="一-现象-肉眼看着没问题-数字在踩线"><a class="h-anchor" href="#一-现象-肉眼看着没问题-数字在踩线">#</a>一、现象：肉眼看着没问题，数字在踩线</h2>
<p>起因是<a href="/p/css-minimal-set-tradeoffs">样式表做减法那篇</a>里那句&quot;7 套主题&quot;——我顺手去核每个主题的 <code>--muted</code>，发现某个暗色主题里的日期文字是 <code>#9a9a9a</code> 配 <code>#141518</code> 背景。看着是舒服的灰，算出来 4.23:1，低于 WCAG AA 正文要求的 4.5:1。</p>
<p>问题在于 <code>--muted</code> 在本站用在 11.5~14.5px 的日期、标签、面包屑、卡片元信息上。这不是&quot;大字&quot;，不能按 3:1 的大字口径放行。它属正文级，一律得按 4.5 守。</p>
<p>更难的是这类错<strong>不会在单一主题上暴露</strong>。默认亮色主题是对的，你切到自己常用的暗色也是对的，出错的是某个不常用的主题 × 某个模式。7 套主题 × 2 模式，人工逐对点开核一遍，得记住 126 个位置——没人会这么干。</p>
<p>于是第一版脚本我写得很朴素：把 CSS 里所有 <code>--xxx</code> 变量抓出来，所有前景色和所有背景色做全排列，每对算一次比值。跑出来的结果有 200 多条，一大半是 <code>--fg on --accent</code> 这种站上根本不存在的组合——全站没有任何一处写 <code>background: var(--accent)</code>。这些告警没人会去处理，看两次就关掉了。<strong>一个产生大量假告警的检查，等于没有检查。</strong></p>
<h2 id="二-根因-全局表覆盖-只测到最后一套主题"><a class="h-anchor" href="#二-根因-全局表覆盖-只测到最后一套主题">#</a>二、根因：全局表覆盖，只测到最后一套主题</h2>
<p>第一版还有个更隐蔽的错：<code>--muted</code> 在每套主题里都定义了一遍。我用一个全局 map 收集，后面的定义覆盖前面的，最后只留下最后一套主题的值。跑出来全绿，我以为没问题——实际上只测了最后一套。</p>
<p>这是&quot;假断言&quot;里最坏的一种：它给你绿色，让你以为被守住了。</p>
<p>修法是按选择器块分主题解析，不合并：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">for</span> (<span class="tok-k">const</span> m <span class="tok-k">of</span> text.<span class="tok-f">matchAll</span>(/([^{}]*\{[^{}]*\})/g)) {
  <span class="tok-k">const</span> sel = m[<span class="tok-n">1</span>].<span class="tok-f">slice</span>(<span class="tok-n">0</span>, m[<span class="tok-n">1</span>].<span class="tok-f">indexOf</span>(<span class="tok-s">&#39;{&#39;</span>)).<span class="tok-f">trim</span>();
  <span class="tok-k">if</span> (!sel.<span class="tok-f">startsWith</span>(<span class="tok-s">&#39;:root&#39;</span>)) <span class="tok-k">continue</span>;
  <span class="tok-k">const</span> vars = {};
  <span class="tok-k">for</span> (<span class="tok-k">const</span> v <span class="tok-k">of</span> m[<span class="tok-n">1</span>].<span class="tok-f">matchAll</span>(/(--[\w-]+)\s*:\s*([^;]+);/g)) vars[v[<span class="tok-n">1</span>]] = v[<span class="tok-n">2</span>].<span class="tok-f">trim</span>();
  <span class="tok-k">if</span> (Object.<span class="tok-f">keys</span>(vars).length) out.<span class="tok-f">push</span>({ sel, vars });
}</code></pre></div>
<p>每块 <code>{}</code> 单独存成 <code>{sel, vars}</code>，不写进同一个 map。主题名从 <code>:root[data-theme=&quot;forest&quot;]</code> 这样的选择器里正则提取，明暗从 <code>:root[data-mode=&quot;dark&quot;]</code> 和 <code>:root[data-theme=&quot;forest&quot;][data-mode=&quot;dark&quot;]</code> 里取。最后按&quot;基础变量 → 明暗覆盖 → 主题覆盖 → 主题明暗覆盖&quot;的顺序合并出 14 组变量：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> combos = [
  [<span class="tok-s">&#39;page(默认)&#39;</span>, <span class="tok-s">&#39;light&#39;</span>], [<span class="tok-s">&#39;page(默认)&#39;</span>, <span class="tok-s">&#39;dark&#39;</span>],
  ...themes.<span class="tok-f">flatMap</span>((t) =&gt; [[t, <span class="tok-s">&#39;light&#39;</span>], [t, <span class="tok-s">&#39;dark&#39;</span>]]),
];</code></pre></div>
<p>14 组不是猜的，是从 CSS 里实际出现的 <code>data-theme</code> 值数出来的。加一套主题，组数自动 +2，不用改脚本。</p>
<p>还有一层：CSS 里的变量值未必是 <code>#hex</code>。本站同时存在三种写法：</p>
<div class="table-wrap"><table><thead><tr><th>写法</th><th>例子</th><th>解析方式</th></tr></thead><tbody><tr><td><code>#hex</code></td><td><code>#9a9a9a</code></td><td>3/4/6/8 位都展开成 RGB</td></tr><tr><td><code>rgb()/rgba()</code></td><td><code>rgb(154 154 154)</code></td><td>取前三个通道，忽略 alpha</td></tr><tr><td><code>hsl()</code></td><td><code>hsl(220 12% 62%)</code></td><td>HSL → RGB 标准转换</td></tr><tr><td><code>light-dark(亮, 暗)</code></td><td><code>light-dark(#2b2b2f, #d6d6da)</code></td><td>按当前模式取一个分支</td></tr><tr><td><code>var(--x, fallback)</code></td><td><code>var(--muted, #888)</code></td><td>递归展开，带循环引用检测</td></tr></tbody></table></div>
<p><code>light-dark()</code> 必须用模式解，不能把两个值都当字符串比较。<code>var()</code> 递归要带 <code>seen</code> 集合——本站没有循环引用，但脚本是通用的，真遇到就得退出而不是无限递归。<code>color-mix()</code> 和 <code>currentColor</code> 解不出来，直接跳过并计为不可解析，不猜。</p>
<h2 id="三-实测数字-修之前-12-组踩线"><a class="h-anchor" href="#三-实测数字-修之前-12-组踩线">#</a>三、实测数字：修之前 12 组踩线</h2>
<p>第一次跑（修色值之前）的结果：</p>
<div class="table-wrap"><table><thead><tr><th>组合范围</th><th>踩线角色</th><th>比值区间</th><th>阈值</th></tr></thead><tbody><tr><td>12 组（多种主题 × 明暗）</td><td><code>--muted</code> on 各背景</td><td>4.16~4.49</td><td>4.5</td></tr><tr><td>全部 14 组</td><td>正文 <code>--fg</code>、<code>--fg-soft</code></td><td>全部 &gt; 7</td><td>4.5</td></tr><tr><td>全部 14 组</td><td><code>--accent</code> 相关</td><td>修复后最低 4.51</td><td>4.5</td></tr></tbody></table></div>
<p>修完再跑，同样的 126 对，全部达标。最低的一对是 <code>forest·light</code> 的标签 hover 4.51，离阈值只有 0.01——这个数字我很在意，因为它说明阈值不是随便定的宽松线：稍微调深一点强调色，这条就会红。</p>
<p>修法不是把 <code>--muted</code> 统一调亮。每套主题的背景不同，需要的提亮幅度也不同，我是按脚本输出的 12 组失败值逐个调、逐个重跑，直到全绿。纯靠肉眼调会出现&quot;这套亮了那套又暗了&quot;，因为一个变量在多套主题里各有独立定义。</p>
<p>修完之后脚本输出：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">[P-015] 14 组通过 / 0 组踩线
✓ 对比度全部达标</code></pre></div>
<p><code>--verbose</code> 会把 126 条逐对打出来，用来排查&quot;到底是哪一对最接近阈值&quot;。这个模式不进 CI 默认输出——126 行日志淹没在其他断言里，等于没有日志。</p>
<h2 id="四-修法-只列真实存在的角色对"><a class="h-anchor" href="#四-修法-只列真实存在的角色对">#</a>四、修法：只列真实存在的角色对</h2>
<p>PAIRS 表是整个脚本的核心，也是它和&quot;通用对比度检查器&quot;的区别：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> PAIRS = [
  [<span class="tok-s">&#39;--fg&#39;</span>, <span class="tok-s">&#39;--bg&#39;</span>, <span class="tok-s">&#39;正文&#39;</span>, MIN],
  [<span class="tok-s">&#39;--fg-soft&#39;</span>, <span class="tok-s">&#39;--bg&#39;</span>, <span class="tok-s">&#39;次要正文&#39;</span>, MIN],
  [<span class="tok-s">&#39;--muted&#39;</span>, <span class="tok-s">&#39;--bg&#39;</span>, <span class="tok-s">&#39;日期/标签/面包屑&#39;</span>, MIN],
  [<span class="tok-s">&#39;--fg&#39;</span>, <span class="tok-s">&#39;--bg-soft&#39;</span>, <span class="tok-s">&#39;卡片正文&#39;</span>, MIN],
  [<span class="tok-s">&#39;--muted&#39;</span>, <span class="tok-s">&#39;--bg-soft&#39;</span>, <span class="tok-s">&#39;卡片内次要文字&#39;</span>, MIN],
  [<span class="tok-s">&#39;--fg&#39;</span>, <span class="tok-s">&#39;--card&#39;</span>, <span class="tok-s">&#39;卡片标题&#39;</span>, MIN],
  [<span class="tok-s">&#39;--muted&#39;</span>, <span class="tok-s">&#39;--card&#39;</span>, <span class="tok-s">&#39;卡片内元信息&#39;</span>, MIN],
  [<span class="tok-s">&#39;--accent&#39;</span>, <span class="tok-s">&#39;--bg&#39;</span>, <span class="tok-s">&#39;强调色/当前导航&#39;</span>, MIN],
  [<span class="tok-s">&#39;--accent&#39;</span>, <span class="tok-s">&#39;--bg-soft&#39;</span>, <span class="tok-s">&#39;标签 hover&#39;</span>, MIN],
];</code></pre></div>
<p>9 对，每一对都对应站上一个真实的设计决策。&quot;日期/标签/面包屑&quot;这个 label 不是注释，是给人看的定位信息——断言失败时输出的是 <code>anzhiyu·dark 日期/标签/面包屑: --muted on --bg = 4.23 (需 4.5)</code>，一眼知道去哪儿改。</p>
<p>为什么不做全排列：站上有 5~6 个前景变量、3~4 个背景变量，全排列 20 多对 × 14 组主题 = 300 多条，其中大部分组合在页面上不存在。告警多到一定程度，人就会开始忽略全部告警——这是安全检查和可访问性检查共同的失败模式。</p>
<p>为什么 <code>--accent</code> 只和背景配、不和 <code>--fg</code> 配：全站没有任何一处写 <code>background: var(--accent)</code>，强调色只出现在文字、边框、导航下划线和 5px 圆点上。要是哪天真做了实底强调按钮，PAIRS 里得加一行 <code>--fg-on-accent</code>——但那时按钮本身也得定义专用前景变量，不能拿现有 <code>--fg</code> 凑。</p>
<p>阈值 4.5:1 是 WCAG AA 正文标准，大字（≥18pt 或 ≥14pt 粗体）可以放松到 3:1。本站 <code>--muted</code> 用在 11.5~14.5px 上，不够大字门槛，所以一律 4.5。脚本里留了 <code>MIN_LARGE = 3</code> 的常量，但没有对应的 PAIRS 条目——没到用的时候就不写，写了不用就是噪音。</p>
<h2 id="五-怎么接进-ci"><a class="h-anchor" href="#五-怎么接进-ci">#</a>五、怎么接进 CI</h2>
<p>脚本本身零依赖，只用 Node 内置的 <code>fs</code> / <code>path</code>，解析和比值计算都是自己写的 30 行。接法两条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json"><span class="tok-s">&quot;test:contrast&quot;</span>: <span class="tok-s">&quot;node scripts/test-contrast.mjs&quot;</span>,
<span class="tok-s">&quot;check:a11y&quot;</span>: <span class="tok-s">&quot;node scripts/check-contrast.mjs&quot;</span></code></pre></div>
<p><code>test-contrast.mjs</code> 是单测版本，import 同一个 <code>checkContrast()</code> 实现，断言 <code>fail === 0</code>——共用实现是为了避免两套 PAIRS 漂移。CI 里两条都跑，一条进 <code>npm test</code>，一条进 <code>npm run check</code>。</p>
<p>失败时退出码 1，输出直接给到具体值和位置：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">FAIL forest·light     标签 hover: --accent on --bg-soft = 4.31 (需 4.5)

[P-015] 13 组通过 / 1 组踩线
✗ 对比度不达标</code></pre></div>
<p>不会只说&quot;对比度不达标&quot;然后让你自己去查。</p>
<p>脚本还有个边界：<code>dirs</code> 参数默认扫 <code>public</code> + <code>public/theme</code>，也就是 CSS 的实际分布。传别的目录就只扫那个目录——这个口子是给将来拆 CSS 文件用的，现在没拆，见<a href="/p/css-minimal-set-tradeoffs">样式表那篇</a>里的取舍。</p>
<h2 id="六-明说的没做"><a class="h-anchor" href="#六-明说的没做">#</a>六、明说的没做</h2>
<div class="table-wrap"><table><thead><tr><th>没做的</th><th>现状</th><th>边界在哪</th></tr></thead><tbody><tr><td>图片上的文字对比度</td><td>不检查</td><td>需要读图、取像素，超出&quot;读 CSS 变量&quot;的范围。本站图片上不叠文字，没有使用场景</td></tr><tr><td>动态状态的对比度</td><td>只测静态变量</td><td><code>:hover</code>、<code>:focus</code>、<code>:disabled</code> 里的颜色变化不在这 14 组里。9 对角色里有&quot;标签 hover&quot;，但它取的是 <code>--accent</code> 的静态值</td></tr><tr><td><code>color-mix()</code> / <code>currentColor</code></td><td>跳过并计不可解析</td><td>本站 CSS 里出现了，但不在 PAIRS 涉及的变量上。真要支持，得实现一个完整的 CSS 颜色解析器，成本远超收益</td></tr><tr><td>alpha 通道</td><td><code>rgba()</code> 只取前三通道</td><td>本站前景色都是不透明的；半透明文字的对比度得和背后的实际像素算，静态分析做不到</td></tr><tr><td>自动化修色值</td><td>只报告，不改 CSS</td><td>提亮多少由人决定——它是设计决策，不是数学题。脚本给数字，不给答案</td></tr></tbody></table></div>
<p>还有一条元层面的边界：对比度达标不等于可访问性达标。键盘焦点顺序、屏幕阅读器标签、触控目标尺寸、减少动画偏好，这些是<a href="/p/theme-transition-class">另一组断言</a>的事。这篇只守颜色这一个维度，守得窄才守得住。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 1. 全量跑，期望 126 条 pass、退出码 0</span>
<span class="tok-k">node</span> scripts/check-contrast.mjs

<span class="tok-c"># 2. 逐对看数字，找最接近阈值的那一对</span>
<span class="tok-k">node</span> scripts/check-contrast.mjs --verbose | sort -t= -k2 -n | head -<span class="tok-n">10</span>

<span class="tok-c"># 3. 失败分支：临时把某主题 --muted 调暗，期望 exit 1 + 具体值</span>
<span class="tok-k">cp</span> public/theme/forest.css /tmp/forest.bak
<span class="tok-c"># 手动把 --muted 改暗一档，例如 #7a7a80 → #6a6a70</span>
<span class="tok-k">node</span> scripts/check-contrast.mjs       <span class="tok-c"># 期望 FAIL，指出组合、角色、比值</span>
<span class="tok-k">cp</span> /tmp/forest.bak public/theme/forest.css

<span class="tok-c"># 4. 确认单测和体检脚本共用同一套实现</span>
<span class="tok-k">grep</span> -n <span class="tok-s">&quot;checkContrast&quot;</span> scripts/test-contrast.mjs scripts/check-contrast.mjs
<span class="tok-c"># 期望：两边 import 自同一个文件，没有各自维护的 PAIRS</span></code></pre></div>
<p>第 2 步的 <code>sort</code> 只对 <code>--verbose</code> 输出有效，按等号后的比值升序排。它告诉你哪一对离阈值最近——下次改配色时先动那些有余量的，别碰贴线的。</p>
<p><a class="tag-inline" href="/tag/accessibility">#accessibility</a> <a class="tag-inline" href="/tag/css">#css</a> <a class="tag-inline" href="/tag/testing">#testing</a> <a class="tag-inline" href="/tag/contrast">#contrast</a></p>', cover_body = '',
                 summary = '对比度是最容易"看着没问题"的回归。本站 6 套主题×明暗=14 组变量、9 对角色配色、126 个比值，一个不依赖浏览器的脚本读 CSS 变量算 WCAG 比值，跑一次不到 100ms。第一次就抓到 12 组 --muted 落在 4.16~4.49 的踩线带。讲的是为什么"把所有变量塞进一张表"是假断言、14 组怎么按选择器分块解析。', category = 'log',
                 published_at = '2027-05-19 01:00:00', updated_at = datetime('now')
  WHERE slug = 'contrast-assert';

INSERT INTO tags (name) VALUES ('css') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'contrast-assert' AND t.name = 'css';
INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'contrast-assert' AND t.name = 'testing';
INSERT INTO tags (name) VALUES ('design') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'contrast-assert' AND t.name = 'design';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('fourth-layer-data-plane', '评论区防滥用的第四层：发出来也白发', '## 结论

[评论防滥用那篇](/p/comment-anti-spam)写的是三层：蜜罐、Turnstile、D1 限额，按"拒一次攻击花多少钱"从低到高排。当时结尾留了一句"垃圾评论存在的意义之一就是收割邮箱"，但没把它当层写——因为它不拒任何请求，它让攻击**没有收益**。

按成本排序，它其实是最便宜的一层：一次对象解构，零网络、零数据库。但它不在请求路径上，而在响应路径上，所以从来没被算进那张三层的表。补上之后是四层，前三层管"让垃圾发不出来"，第四层管"发出来了也白发"。

| 层 | 位置 | 一次的成本 | 失败方向 |
|---|---|---|---|
| 1 蜜罐 `hp` | 请求入口 | 一次 trim | fail-closed |
| 2 Turnstile siteverify | 请求中 | 一次跨网 HTTPS | fail-open |
| 3 D1 限额 | 请求中 | 一次 SELECT + batch 写 | fail-closed |
| **4 数据面剥字段** | **响应出口** | **一次对象解构** | **不涉及失败** |

第四层的关键不是"藏邮箱"，是**任何人拿到的公开数据里根本没有邮箱和 IP**。这是接口层的事实，不是页面层的遮掩。

## 一、现象：垃圾评论一半冲着邮箱来

写那三层的时候，我的注意力全在"怎么挡住提交"。蜜罐挡不跑 JS 的填表机，Turnstile 挡浏览器脚本，D1 限额挡真人刷屏——三层加起来不到 200 行，看着够用了。

但翻了一下自己收到的垃圾评论样本，动机分两类：一类是发外链（SEO  spam），一类是留邮箱等回电（服务推销）。第二类里，有些留言内容写得相当认真——它会夸这篇文章、问一个像样的问题，然后在联系字段留一个看起来很私人的邮箱。它不是想让你点它的链接，是想让你**回信**。

这就把防线打偏了：我用三层把"发出来"变难，但没动"发出来的东西有没有用"。只要公开列表接口把邮箱原样吐出去，脚本发十条垃圾、九条被挡、一条漏网，那一条的邮箱照样进采集器的库。**挡住 90% 的提交，等于把剩下 10% 的价值提高了 10 倍**——因为同行都被挡在外面了。

而且邮箱比 IP 更容易变现。IP 主要用来定位，邮箱可以直接进营销列表。一个每天被抓几百个邮箱的地址，不用多久就会出现在各种"技术博主联系名录"里。

## 二、根因：字段是整行返回的，谁在前端删谁天真

评论列表的 SQL 本来就是整行查：

```sql
SELECT id, parent_id, name, email, website, content, is_admin, ip, created_at
FROM comments
WHERE post_id = ? AND status = ''approved''
ORDER BY created_at ASC
```

为什么连 `ip` 一起查？因为管理端要显示"封 IP"按钮，得知道每条评论的 IP。`is_admin` 也是——管理员的评论要带标记。这些字段对后台是有用的，于是接口就一并返回了。

问题出在"一并返回"之后的处理。最初的写法是前端判断身份，是管理员就显示邮箱，否则不显示：

```js
// 错：数据在响应里，只是前端不渲染
{isAdm && <a href={`mailto:${c.email}`}>{c.email}</a>}
```

这不是防护，是**把钥匙挂在门上然后贴上"非管理员勿进"**。任何人打开 DevTools 的 Network 面板，响应 JSON 里每个邮箱都好好躺着。爬虫根本不需要渲染页面，直接读接口。

正确的做法是在接口出口就把字段摘掉——而且是在身份判断的同一行：

```js
const isAdm = !!(user && user.is_admin);
const rows = isAdm ? results : results.map(({ email, ip, ...rest }) => rest);
```

两行，没有新依赖，没有额外查询。管理员拿到全字段，游客拿到剥掉 `email` 和 `ip` 的副本。注意是 `...rest` 新对象，不是 `delete row.email`——后者会改到 D1 返回的原始对象，虽然这里没复用，但养成不改源对象的习惯能吃掉一整类"改 A 影响 B"的 bug。

## 三、实测：游客视角的响应长什么样

线上跑一次真实请求，响应体是：

```json
{
  "ok": true,
  "total": 1,
  "comments": [{
    "id": 9,
    "parent_id": null,
    "name": "石井探针",
    "website": "",
    "content": "防滥用探针：这条会在验证后被删除。",
    "is_admin": 0,
    "created_at": "2026-11-11 16:07:11",
    "replies": []
  }]
}
```

没有 `email`，没有 `ip`。管理员视图里邮箱渲染成一个 `mailto:` 链接（title 写"联系邮箱，仅管理员可见"），IP 只用于"封 IP"这个动作。两种身份，同一条 SQL，同一段响应代码，出口处一次分叉。

对照一下如果没剥字段，同样的响应会多出两个键：

| 字段 | 游客响应（现状） | 管理员响应 |
|---|---|---|
| `email` | 不存在 | `probe@example.com` |
| `ip` | 不存在 | `203.0.113.x` |
| `name` / `content` / `created_at` | 有 | 有 |

"不存在"和"前端隐藏"的差别，用一个命令就能验：

```bash
curl -s https://exia.de5.net/api/comments?slug=d1-no-such-table | grep -o ''email''
# 期望：无输出
```

如果这条命令有输出，说明防护退回前端了。

## 四、为什么它是"层"而不是"顺手做的脱敏"

把字段剥掉这件事，成本是零、复杂度是零，看起来不像一层防线。我把它算进四层的理由有两个。

第一，**它挡的是一整类攻击的收益，不是某一类攻击的入口**。前三层是过滤器：拦截特定的请求特征。第四层是价值清零：不管请求用什么特征进来，出去的数据里都没有可收割的东西。垃圾邮件发送者拿不到邮箱，这条评论对他就是零——他不会为了"让别人的博客多一条评论"花一分钱。

第二，**它的失败模式和前三层正交**。Turnstile 挂了会 fail-open，蜜罐被学会了就失效，D1 限额会被换 IP 绕过——这三层各有各的绕法。数据面剥字段没有"绕过"这个概念：要么字段在响应里（全站所有人都能拿到），要么不在（谁都拿不到）。它不依赖任何请求特征、不依赖第三方服务、不依赖状态。

这也是为什么它不能替代前三层：它不减少请求量。一个每天发一万条垃圾的脚本，照样吃你的 Worker 请求额度和 D1 写入配额。所以是四层叠加，不是四选一。

## 五、和邮箱混淆那条线的闭合

数据面剥字段只解决了接口泄露。页面上的邮箱是另一条路——页脚、About 页、文章署名，任何一个写死的 `mailto:` 都是公开可抓的。

本站的做法是全站邮箱混淆：源码里不出现明文地址，由 `src/utils.js` 在 SSR 时生成，或者由客户端脚本从片段拼出来。这条线写在[关于页](/p/about)里，这里不重复。

两条线合起来才是完整的：

| 泄露路径 | 防护 | 验证方式 |
|---|---|---|
| 评论接口返回 `email`/`ip` | 出口按身份剥字段 | `curl` 响应里搜 `email` |
| 页面 HTML 里的明文邮箱 | SSR / 客户端混淆 | `curl` 页面源码搜 `@` |
| 管理后台的邮箱显示 | 保留 `mailto:`，但后台要求登录 | 未登录访问 `/admin` 被拦 |

第三条是刻意保留的明文：管理员需要能点开邮箱回信，这是真实功能。保护它的是后台的登录门槛，不是混淆——**把管理员自己也混淆掉，就为了一个不存在的威胁，是拿可用性换安全感**。

## 六、明说的没做

| 没做的 | 现状 | 边界 |
|---|---|---|
| 邮箱格式校验的严格度 | 只验有没有 `@` | 故意不严格。真发垃圾的人会用真邮箱，严格的格式检查只挡手滑的正常读者 |
| `website` 字段的去协议化 | 只放行 http/https，无协议补 `https:` | 不做 URL 预览，不渲染卡片，没有 SSRF 面 |
| 评论里的邮箱自动回复 | 没有 | 加了就等于给垃圾评论者一个"你的内容被投递成功"的信号，反而鼓励发送 |
| 按邮箱去重的频率限制 | 限额只用 IP + 设备 cookie 两把钥匙 | 邮箱太容易换，拿它当限额键等于没有限额。第四层不碰请求路径 |
| 导出评论时脱敏 | D1 导出文件里有完整邮箱 | 备份是管理员行为，导出文件不公开；但真要发给别人做分析，得先手工脱敏 |

还有一条属于权衡：**`banned` 永久、没有解封入口**。误封只能进 D1 改 `banned = 0`。第四层不解决这个——它不识别谁是好人是坏人，它只是让所有人拿到的公开数据一样干净。

## 怎么自己验一遍

```bash
# 1. 游客视角：响应里不应出现 email / ip
curl -s ''https://exia.de5.net/api/comments?slug=d1-no-such-table'' > /tmp/c.json
grep -o ''"email"\|"ip"'' /tmp/c.json    # 期望：无输出
node -e "const j=require(''/tmp/c.json''); console.log(Object.keys(j.comments[0]||{}))"
# 期望：id, parent_id, name, website, content, is_admin, created_at, replies

# 2. 页面源码里不应有明文邮箱
curl -s https://exia.de5.net/ | grep -o ''[a-zA-Z0-9._-]*@[a-zA-Z0-9.-]*'' | head
# 期望：无输出（或只有 CSS/JS 里的 @media、@font-face）

# 3. 后端断言：确认剥字段逻辑在
grep -n "results.map(({ email, ip, ...rest })" src/api.js
# 期望：命中，且前面一行是 isAdm 判断

# 4. 全量单测
npm test
```

第 1 步的 `slug` 换成任意一个有评论的文章。如果那篇没评论，`comments` 是空数组，这步就测不到东西——先用管理后台发一条探针评论再验。

#security #privacy #comments #api
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p><a href="/p/comment-anti-spam">评论防滥用那篇</a>写的是三层：蜜罐、Turnstile、D1 限额，按&quot;拒一次攻击花多少钱&quot;从低到高排。当时结尾留了一句&quot;垃圾评论存在的意义之一就是收割邮箱&quot;，但没把它当层写——因为它不拒任何请求，它让攻击<strong>没有收益</strong>。</p>
<p>按成本排序，它其实是最便宜的一层：一次对象解构，零网络、零数据库。但它不在请求路径上，而在响应路径上，所以从来没被算进那张三层的表。补上之后是四层，前三层管&quot;让垃圾发不出来&quot;，第四层管&quot;发出来了也白发&quot;。</p>
<div class="table-wrap"><table><thead><tr><th>层</th><th>位置</th><th>一次的成本</th><th>失败方向</th></tr></thead><tbody><tr><td>1 蜜罐 <code>hp</code></td><td>请求入口</td><td>一次 trim</td><td>fail-closed</td></tr><tr><td>2 Turnstile siteverify</td><td>请求中</td><td>一次跨网 HTTPS</td><td>fail-open</td></tr><tr><td>3 D1 限额</td><td>请求中</td><td>一次 SELECT + batch 写</td><td>fail-closed</td></tr><tr><td><strong>4 数据面剥字段</strong></td><td><strong>响应出口</strong></td><td><strong>一次对象解构</strong></td><td><strong>不涉及失败</strong></td></tr></tbody></table></div>
<p>第四层的关键不是&quot;藏邮箱&quot;，是<strong>任何人拿到的公开数据里根本没有邮箱和 IP</strong>。这是接口层的事实，不是页面层的遮掩。</p>
<h2 id="一-现象-垃圾评论一半冲着邮箱来"><a class="h-anchor" href="#一-现象-垃圾评论一半冲着邮箱来">#</a>一、现象：垃圾评论一半冲着邮箱来</h2>
<p>写那三层的时候，我的注意力全在&quot;怎么挡住提交&quot;。蜜罐挡不跑 JS 的填表机，Turnstile 挡浏览器脚本，D1 限额挡真人刷屏——三层加起来不到 200 行，看着够用了。</p>
<p>但翻了一下自己收到的垃圾评论样本，动机分两类：一类是发外链（SEO  spam），一类是留邮箱等回电（服务推销）。第二类里，有些留言内容写得相当认真——它会夸这篇文章、问一个像样的问题，然后在联系字段留一个看起来很私人的邮箱。它不是想让你点它的链接，是想让你<strong>回信</strong>。</p>
<p>这就把防线打偏了：我用三层把&quot;发出来&quot;变难，但没动&quot;发出来的东西有没有用&quot;。只要公开列表接口把邮箱原样吐出去，脚本发十条垃圾、九条被挡、一条漏网，那一条的邮箱照样进采集器的库。<strong>挡住 90% 的提交，等于把剩下 10% 的价值提高了 10 倍</strong>——因为同行都被挡在外面了。</p>
<p>而且邮箱比 IP 更容易变现。IP 主要用来定位，邮箱可以直接进营销列表。一个每天被抓几百个邮箱的地址，不用多久就会出现在各种&quot;技术博主联系名录&quot;里。</p>
<h2 id="二-根因-字段是整行返回的-谁在前端删谁天真"><a class="h-anchor" href="#二-根因-字段是整行返回的-谁在前端删谁天真">#</a>二、根因：字段是整行返回的，谁在前端删谁天真</h2>
<p>评论列表的 SQL 本来就是整行查：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">sql</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-sql">SELECT id, parent_id, name, email, website, content, is_admin, ip, created_at
FROM comments
WHERE post_id = ? AND status = <span class="tok-s">&#39;approved&#39;</span>
ORDER BY created_at ASC</code></pre></div>
<p>为什么连 <code>ip</code> 一起查？因为管理端要显示&quot;封 IP&quot;按钮，得知道每条评论的 IP。<code>is_admin</code> 也是——管理员的评论要带标记。这些字段对后台是有用的，于是接口就一并返回了。</p>
<p>问题出在&quot;一并返回&quot;之后的处理。最初的写法是前端判断身份，是管理员就显示邮箱，否则不显示：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 错：数据在响应里，只是前端不渲染</span>
{isAdm &amp;&amp; &lt;a href={<span class="tok-s">`mailto:${c.email}`</span>}&gt;{c.email}&lt;/a&gt;}</code></pre></div>
<p>这不是防护，是<strong>把钥匙挂在门上然后贴上&quot;非管理员勿进&quot;</strong>。任何人打开 DevTools 的 Network 面板，响应 JSON 里每个邮箱都好好躺着。爬虫根本不需要渲染页面，直接读接口。</p>
<p>正确的做法是在接口出口就把字段摘掉——而且是在身份判断的同一行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> isAdm = !!(user &amp;&amp; user.is_admin);
<span class="tok-k">const</span> rows = isAdm ? results : results.<span class="tok-f">map</span>(({ email, ip, ...rest }) =&gt; rest);</code></pre></div>
<p>两行，没有新依赖，没有额外查询。管理员拿到全字段，游客拿到剥掉 <code>email</code> 和 <code>ip</code> 的副本。注意是 <code>...rest</code> 新对象，不是 <code>delete row.email</code>——后者会改到 D1 返回的原始对象，虽然这里没复用，但养成不改源对象的习惯能吃掉一整类&quot;改 A 影响 B&quot;的 bug。</p>
<h2 id="三-实测-游客视角的响应长什么样"><a class="h-anchor" href="#三-实测-游客视角的响应长什么样">#</a>三、实测：游客视角的响应长什么样</h2>
<p>线上跑一次真实请求，响应体是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json">{
  <span class="tok-s">&quot;ok&quot;</span>: <span class="tok-k">true</span>,
  <span class="tok-s">&quot;total&quot;</span>: <span class="tok-n">1</span>,
  <span class="tok-s">&quot;comments&quot;</span>: [{
    <span class="tok-s">&quot;id&quot;</span>: <span class="tok-n">9</span>,
    <span class="tok-s">&quot;parent_id&quot;</span>: <span class="tok-k">null</span>,
    <span class="tok-s">&quot;name&quot;</span>: <span class="tok-s">&quot;石井探针&quot;</span>,
    <span class="tok-s">&quot;website&quot;</span>: <span class="tok-s">&quot;&quot;</span>,
    <span class="tok-s">&quot;content&quot;</span>: <span class="tok-s">&quot;防滥用探针：这条会在验证后被删除。&quot;</span>,
    <span class="tok-s">&quot;is_admin&quot;</span>: <span class="tok-n">0</span>,
    <span class="tok-s">&quot;created_at&quot;</span>: <span class="tok-s">&quot;2026-11-11 16:07:11&quot;</span>,
    <span class="tok-s">&quot;replies&quot;</span>: []
  }]
}</code></pre></div>
<p>没有 <code>email</code>，没有 <code>ip</code>。管理员视图里邮箱渲染成一个 <code>mailto:</code> 链接（title 写&quot;联系邮箱，仅管理员可见&quot;），IP 只用于&quot;封 IP&quot;这个动作。两种身份，同一条 SQL，同一段响应代码，出口处一次分叉。</p>
<p>对照一下如果没剥字段，同样的响应会多出两个键：</p>
<div class="table-wrap"><table><thead><tr><th>字段</th><th>游客响应（现状）</th><th>管理员响应</th></tr></thead><tbody><tr><td><code>email</code></td><td>不存在</td><td><code>probe@example.com</code></td></tr><tr><td><code>ip</code></td><td>不存在</td><td><code>203.0.113.x</code></td></tr><tr><td><code>name</code> / <code>content</code> / <code>created_at</code></td><td>有</td><td>有</td></tr></tbody></table></div>
<p>&quot;不存在&quot;和&quot;前端隐藏&quot;的差别，用一个命令就能验：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s https:<span class="tok-c">//exia.de5.net/api/comments?slug=d1-no-such-table | grep -o &#39;email&#39;</span>
<span class="tok-c"># 期望：无输出</span></code></pre></div>
<p>如果这条命令有输出，说明防护退回前端了。</p>
<h2 id="四-为什么它是-层-而不是-顺手做的脱敏"><a class="h-anchor" href="#四-为什么它是-层-而不是-顺手做的脱敏">#</a>四、为什么它是&quot;层&quot;而不是&quot;顺手做的脱敏&quot;</h2>
<p>把字段剥掉这件事，成本是零、复杂度是零，看起来不像一层防线。我把它算进四层的理由有两个。</p>
<p>第一，<strong>它挡的是一整类攻击的收益，不是某一类攻击的入口</strong>。前三层是过滤器：拦截特定的请求特征。第四层是价值清零：不管请求用什么特征进来，出去的数据里都没有可收割的东西。垃圾邮件发送者拿不到邮箱，这条评论对他就是零——他不会为了&quot;让别人的博客多一条评论&quot;花一分钱。</p>
<p>第二，<strong>它的失败模式和前三层正交</strong>。Turnstile 挂了会 fail-open，蜜罐被学会了就失效，D1 限额会被换 IP 绕过——这三层各有各的绕法。数据面剥字段没有&quot;绕过&quot;这个概念：要么字段在响应里（全站所有人都能拿到），要么不在（谁都拿不到）。它不依赖任何请求特征、不依赖第三方服务、不依赖状态。</p>
<p>这也是为什么它不能替代前三层：它不减少请求量。一个每天发一万条垃圾的脚本，照样吃你的 Worker 请求额度和 D1 写入配额。所以是四层叠加，不是四选一。</p>
<h2 id="五-和邮箱混淆那条线的闭合"><a class="h-anchor" href="#五-和邮箱混淆那条线的闭合">#</a>五、和邮箱混淆那条线的闭合</h2>
<p>数据面剥字段只解决了接口泄露。页面上的邮箱是另一条路——页脚、About 页、文章署名，任何一个写死的 <code>mailto:</code> 都是公开可抓的。</p>
<p>本站的做法是全站邮箱混淆：源码里不出现明文地址，由 <code>src/utils.js</code> 在 SSR 时生成，或者由客户端脚本从片段拼出来。这条线写在<a href="/p/about">关于页</a>里，这里不重复。</p>
<p>两条线合起来才是完整的：</p>
<div class="table-wrap"><table><thead><tr><th>泄露路径</th><th>防护</th><th>验证方式</th></tr></thead><tbody><tr><td>评论接口返回 <code>email</code>/<code>ip</code></td><td>出口按身份剥字段</td><td><code>curl</code> 响应里搜 <code>email</code></td></tr><tr><td>页面 HTML 里的明文邮箱</td><td>SSR / 客户端混淆</td><td><code>curl</code> 页面源码搜 <code>@</code></td></tr><tr><td>管理后台的邮箱显示</td><td>保留 <code>mailto:</code>，但后台要求登录</td><td>未登录访问 <code>/admin</code> 被拦</td></tr></tbody></table></div>
<p>第三条是刻意保留的明文：管理员需要能点开邮箱回信，这是真实功能。保护它的是后台的登录门槛，不是混淆——<strong>把管理员自己也混淆掉，就为了一个不存在的威胁，是拿可用性换安全感</strong>。</p>
<h2 id="六-明说的没做"><a class="h-anchor" href="#六-明说的没做">#</a>六、明说的没做</h2>
<div class="table-wrap"><table><thead><tr><th>没做的</th><th>现状</th><th>边界</th></tr></thead><tbody><tr><td>邮箱格式校验的严格度</td><td>只验有没有 <code>@</code></td><td>故意不严格。真发垃圾的人会用真邮箱，严格的格式检查只挡手滑的正常读者</td></tr><tr><td><code>website</code> 字段的去协议化</td><td>只放行 http/https，无协议补 <code>https:</code></td><td>不做 URL 预览，不渲染卡片，没有 SSRF 面</td></tr><tr><td>评论里的邮箱自动回复</td><td>没有</td><td>加了就等于给垃圾评论者一个&quot;你的内容被投递成功&quot;的信号，反而鼓励发送</td></tr><tr><td>按邮箱去重的频率限制</td><td>限额只用 IP + 设备 cookie 两把钥匙</td><td>邮箱太容易换，拿它当限额键等于没有限额。第四层不碰请求路径</td></tr><tr><td>导出评论时脱敏</td><td>D1 导出文件里有完整邮箱</td><td>备份是管理员行为，导出文件不公开；但真要发给别人做分析，得先手工脱敏</td></tr></tbody></table></div>
<p>还有一条属于权衡：<strong><code>banned</code> 永久、没有解封入口</strong>。误封只能进 D1 改 <code>banned = 0</code>。第四层不解决这个——它不识别谁是好人是坏人，它只是让所有人拿到的公开数据一样干净。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 1. 游客视角：响应里不应出现 email / ip</span>
<span class="tok-k">curl</span> -s <span class="tok-s">&#39;https://exia.de5.net/api/comments?slug=d1-no-such-table&#39;</span> &gt; /tmp/c.json
<span class="tok-k">grep</span> -o <span class="tok-s">&#39;&quot;email&quot;\|&quot;ip&quot;&#39;</span> /tmp/c.json    <span class="tok-c"># 期望：无输出</span>
<span class="tok-k">node</span> -e <span class="tok-s">&quot;const j=require(&#39;/tmp/c.json&#39;); console.log(Object.keys(j.comments[0]||{}))&quot;</span>
<span class="tok-c"># 期望：id, parent_id, name, website, content, is_admin, created_at, replies</span>

<span class="tok-c"># 2. 页面源码里不应有明文邮箱</span>
<span class="tok-k">curl</span> -s https:<span class="tok-c">//exia.de5.net/ | grep -o &#39;[a-zA-Z0-9._-]*@[a-zA-Z0-9.-]*&#39; | head</span>
<span class="tok-c"># 期望：无输出（或只有 CSS/JS 里的 @media、@font-face）</span>

<span class="tok-c"># 3. 后端断言：确认剥字段逻辑在</span>
<span class="tok-k">grep</span> -n <span class="tok-s">&quot;results.map(({ email, ip, ...rest })&quot;</span> src/api.js
<span class="tok-c"># 期望：命中，且前面一行是 isAdm 判断</span>

<span class="tok-c"># 4. 全量单测</span>
<span class="tok-k">npm</span> test</code></pre></div>
<p>第 1 步的 <code>slug</code> 换成任意一个有评论的文章。如果那篇没评论，<code>comments</code> 是空数组，这步就测不到东西——先用管理后台发一条探针评论再验。</p>
<p><a class="tag-inline" href="/tag/security">#security</a> <a class="tag-inline" href="/tag/privacy">#privacy</a> <a class="tag-inline" href="/tag/comments">#comments</a> <a class="tag-inline" href="/tag/api">#api</a></p>', '', 'tools', '评论防滥用三层是蜜罐、Turnstile、D1 限额，按"拒一次攻击花多少钱"排序。第四层不在请求入口而在响应出口：垃圾评论的意义是收割邮箱，那就让 email/ip 根本不进响应。一次对象解构零成本——按成本排序的层，最省的那层往往被漏掉。',
        '', 0, 0, 0, 1, '2027-05-26 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '评论区防滥用的第四层：发出来也白发', content = '## 结论

[评论防滥用那篇](/p/comment-anti-spam)写的是三层：蜜罐、Turnstile、D1 限额，按"拒一次攻击花多少钱"从低到高排。当时结尾留了一句"垃圾评论存在的意义之一就是收割邮箱"，但没把它当层写——因为它不拒任何请求，它让攻击**没有收益**。

按成本排序，它其实是最便宜的一层：一次对象解构，零网络、零数据库。但它不在请求路径上，而在响应路径上，所以从来没被算进那张三层的表。补上之后是四层，前三层管"让垃圾发不出来"，第四层管"发出来了也白发"。

| 层 | 位置 | 一次的成本 | 失败方向 |
|---|---|---|---|
| 1 蜜罐 `hp` | 请求入口 | 一次 trim | fail-closed |
| 2 Turnstile siteverify | 请求中 | 一次跨网 HTTPS | fail-open |
| 3 D1 限额 | 请求中 | 一次 SELECT + batch 写 | fail-closed |
| **4 数据面剥字段** | **响应出口** | **一次对象解构** | **不涉及失败** |

第四层的关键不是"藏邮箱"，是**任何人拿到的公开数据里根本没有邮箱和 IP**。这是接口层的事实，不是页面层的遮掩。

## 一、现象：垃圾评论一半冲着邮箱来

写那三层的时候，我的注意力全在"怎么挡住提交"。蜜罐挡不跑 JS 的填表机，Turnstile 挡浏览器脚本，D1 限额挡真人刷屏——三层加起来不到 200 行，看着够用了。

但翻了一下自己收到的垃圾评论样本，动机分两类：一类是发外链（SEO  spam），一类是留邮箱等回电（服务推销）。第二类里，有些留言内容写得相当认真——它会夸这篇文章、问一个像样的问题，然后在联系字段留一个看起来很私人的邮箱。它不是想让你点它的链接，是想让你**回信**。

这就把防线打偏了：我用三层把"发出来"变难，但没动"发出来的东西有没有用"。只要公开列表接口把邮箱原样吐出去，脚本发十条垃圾、九条被挡、一条漏网，那一条的邮箱照样进采集器的库。**挡住 90% 的提交，等于把剩下 10% 的价值提高了 10 倍**——因为同行都被挡在外面了。

而且邮箱比 IP 更容易变现。IP 主要用来定位，邮箱可以直接进营销列表。一个每天被抓几百个邮箱的地址，不用多久就会出现在各种"技术博主联系名录"里。

## 二、根因：字段是整行返回的，谁在前端删谁天真

评论列表的 SQL 本来就是整行查：

```sql
SELECT id, parent_id, name, email, website, content, is_admin, ip, created_at
FROM comments
WHERE post_id = ? AND status = ''approved''
ORDER BY created_at ASC
```

为什么连 `ip` 一起查？因为管理端要显示"封 IP"按钮，得知道每条评论的 IP。`is_admin` 也是——管理员的评论要带标记。这些字段对后台是有用的，于是接口就一并返回了。

问题出在"一并返回"之后的处理。最初的写法是前端判断身份，是管理员就显示邮箱，否则不显示：

```js
// 错：数据在响应里，只是前端不渲染
{isAdm && <a href={`mailto:${c.email}`}>{c.email}</a>}
```

这不是防护，是**把钥匙挂在门上然后贴上"非管理员勿进"**。任何人打开 DevTools 的 Network 面板，响应 JSON 里每个邮箱都好好躺着。爬虫根本不需要渲染页面，直接读接口。

正确的做法是在接口出口就把字段摘掉——而且是在身份判断的同一行：

```js
const isAdm = !!(user && user.is_admin);
const rows = isAdm ? results : results.map(({ email, ip, ...rest }) => rest);
```

两行，没有新依赖，没有额外查询。管理员拿到全字段，游客拿到剥掉 `email` 和 `ip` 的副本。注意是 `...rest` 新对象，不是 `delete row.email`——后者会改到 D1 返回的原始对象，虽然这里没复用，但养成不改源对象的习惯能吃掉一整类"改 A 影响 B"的 bug。

## 三、实测：游客视角的响应长什么样

线上跑一次真实请求，响应体是：

```json
{
  "ok": true,
  "total": 1,
  "comments": [{
    "id": 9,
    "parent_id": null,
    "name": "石井探针",
    "website": "",
    "content": "防滥用探针：这条会在验证后被删除。",
    "is_admin": 0,
    "created_at": "2026-11-11 16:07:11",
    "replies": []
  }]
}
```

没有 `email`，没有 `ip`。管理员视图里邮箱渲染成一个 `mailto:` 链接（title 写"联系邮箱，仅管理员可见"），IP 只用于"封 IP"这个动作。两种身份，同一条 SQL，同一段响应代码，出口处一次分叉。

对照一下如果没剥字段，同样的响应会多出两个键：

| 字段 | 游客响应（现状） | 管理员响应 |
|---|---|---|
| `email` | 不存在 | `probe@example.com` |
| `ip` | 不存在 | `203.0.113.x` |
| `name` / `content` / `created_at` | 有 | 有 |

"不存在"和"前端隐藏"的差别，用一个命令就能验：

```bash
curl -s https://exia.de5.net/api/comments?slug=d1-no-such-table | grep -o ''email''
# 期望：无输出
```

如果这条命令有输出，说明防护退回前端了。

## 四、为什么它是"层"而不是"顺手做的脱敏"

把字段剥掉这件事，成本是零、复杂度是零，看起来不像一层防线。我把它算进四层的理由有两个。

第一，**它挡的是一整类攻击的收益，不是某一类攻击的入口**。前三层是过滤器：拦截特定的请求特征。第四层是价值清零：不管请求用什么特征进来，出去的数据里都没有可收割的东西。垃圾邮件发送者拿不到邮箱，这条评论对他就是零——他不会为了"让别人的博客多一条评论"花一分钱。

第二，**它的失败模式和前三层正交**。Turnstile 挂了会 fail-open，蜜罐被学会了就失效，D1 限额会被换 IP 绕过——这三层各有各的绕法。数据面剥字段没有"绕过"这个概念：要么字段在响应里（全站所有人都能拿到），要么不在（谁都拿不到）。它不依赖任何请求特征、不依赖第三方服务、不依赖状态。

这也是为什么它不能替代前三层：它不减少请求量。一个每天发一万条垃圾的脚本，照样吃你的 Worker 请求额度和 D1 写入配额。所以是四层叠加，不是四选一。

## 五、和邮箱混淆那条线的闭合

数据面剥字段只解决了接口泄露。页面上的邮箱是另一条路——页脚、About 页、文章署名，任何一个写死的 `mailto:` 都是公开可抓的。

本站的做法是全站邮箱混淆：源码里不出现明文地址，由 `src/utils.js` 在 SSR 时生成，或者由客户端脚本从片段拼出来。这条线写在[关于页](/p/about)里，这里不重复。

两条线合起来才是完整的：

| 泄露路径 | 防护 | 验证方式 |
|---|---|---|
| 评论接口返回 `email`/`ip` | 出口按身份剥字段 | `curl` 响应里搜 `email` |
| 页面 HTML 里的明文邮箱 | SSR / 客户端混淆 | `curl` 页面源码搜 `@` |
| 管理后台的邮箱显示 | 保留 `mailto:`，但后台要求登录 | 未登录访问 `/admin` 被拦 |

第三条是刻意保留的明文：管理员需要能点开邮箱回信，这是真实功能。保护它的是后台的登录门槛，不是混淆——**把管理员自己也混淆掉，就为了一个不存在的威胁，是拿可用性换安全感**。

## 六、明说的没做

| 没做的 | 现状 | 边界 |
|---|---|---|
| 邮箱格式校验的严格度 | 只验有没有 `@` | 故意不严格。真发垃圾的人会用真邮箱，严格的格式检查只挡手滑的正常读者 |
| `website` 字段的去协议化 | 只放行 http/https，无协议补 `https:` | 不做 URL 预览，不渲染卡片，没有 SSRF 面 |
| 评论里的邮箱自动回复 | 没有 | 加了就等于给垃圾评论者一个"你的内容被投递成功"的信号，反而鼓励发送 |
| 按邮箱去重的频率限制 | 限额只用 IP + 设备 cookie 两把钥匙 | 邮箱太容易换，拿它当限额键等于没有限额。第四层不碰请求路径 |
| 导出评论时脱敏 | D1 导出文件里有完整邮箱 | 备份是管理员行为，导出文件不公开；但真要发给别人做分析，得先手工脱敏 |

还有一条属于权衡：**`banned` 永久、没有解封入口**。误封只能进 D1 改 `banned = 0`。第四层不解决这个——它不识别谁是好人是坏人，它只是让所有人拿到的公开数据一样干净。

## 怎么自己验一遍

```bash
# 1. 游客视角：响应里不应出现 email / ip
curl -s ''https://exia.de5.net/api/comments?slug=d1-no-such-table'' > /tmp/c.json
grep -o ''"email"\|"ip"'' /tmp/c.json    # 期望：无输出
node -e "const j=require(''/tmp/c.json''); console.log(Object.keys(j.comments[0]||{}))"
# 期望：id, parent_id, name, website, content, is_admin, created_at, replies

# 2. 页面源码里不应有明文邮箱
curl -s https://exia.de5.net/ | grep -o ''[a-zA-Z0-9._-]*@[a-zA-Z0-9.-]*'' | head
# 期望：无输出（或只有 CSS/JS 里的 @media、@font-face）

# 3. 后端断言：确认剥字段逻辑在
grep -n "results.map(({ email, ip, ...rest })" src/api.js
# 期望：命中，且前面一行是 isAdm 判断

# 4. 全量单测
npm test
```

第 1 步的 `slug` 换成任意一个有评论的文章。如果那篇没评论，`comments` 是空数组，这步就测不到东西——先用管理后台发一条探针评论再验。

#security #privacy #comments #api
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p><a href="/p/comment-anti-spam">评论防滥用那篇</a>写的是三层：蜜罐、Turnstile、D1 限额，按&quot;拒一次攻击花多少钱&quot;从低到高排。当时结尾留了一句&quot;垃圾评论存在的意义之一就是收割邮箱&quot;，但没把它当层写——因为它不拒任何请求，它让攻击<strong>没有收益</strong>。</p>
<p>按成本排序，它其实是最便宜的一层：一次对象解构，零网络、零数据库。但它不在请求路径上，而在响应路径上，所以从来没被算进那张三层的表。补上之后是四层，前三层管&quot;让垃圾发不出来&quot;，第四层管&quot;发出来了也白发&quot;。</p>
<div class="table-wrap"><table><thead><tr><th>层</th><th>位置</th><th>一次的成本</th><th>失败方向</th></tr></thead><tbody><tr><td>1 蜜罐 <code>hp</code></td><td>请求入口</td><td>一次 trim</td><td>fail-closed</td></tr><tr><td>2 Turnstile siteverify</td><td>请求中</td><td>一次跨网 HTTPS</td><td>fail-open</td></tr><tr><td>3 D1 限额</td><td>请求中</td><td>一次 SELECT + batch 写</td><td>fail-closed</td></tr><tr><td><strong>4 数据面剥字段</strong></td><td><strong>响应出口</strong></td><td><strong>一次对象解构</strong></td><td><strong>不涉及失败</strong></td></tr></tbody></table></div>
<p>第四层的关键不是&quot;藏邮箱&quot;，是<strong>任何人拿到的公开数据里根本没有邮箱和 IP</strong>。这是接口层的事实，不是页面层的遮掩。</p>
<h2 id="一-现象-垃圾评论一半冲着邮箱来"><a class="h-anchor" href="#一-现象-垃圾评论一半冲着邮箱来">#</a>一、现象：垃圾评论一半冲着邮箱来</h2>
<p>写那三层的时候，我的注意力全在&quot;怎么挡住提交&quot;。蜜罐挡不跑 JS 的填表机，Turnstile 挡浏览器脚本，D1 限额挡真人刷屏——三层加起来不到 200 行，看着够用了。</p>
<p>但翻了一下自己收到的垃圾评论样本，动机分两类：一类是发外链（SEO  spam），一类是留邮箱等回电（服务推销）。第二类里，有些留言内容写得相当认真——它会夸这篇文章、问一个像样的问题，然后在联系字段留一个看起来很私人的邮箱。它不是想让你点它的链接，是想让你<strong>回信</strong>。</p>
<p>这就把防线打偏了：我用三层把&quot;发出来&quot;变难，但没动&quot;发出来的东西有没有用&quot;。只要公开列表接口把邮箱原样吐出去，脚本发十条垃圾、九条被挡、一条漏网，那一条的邮箱照样进采集器的库。<strong>挡住 90% 的提交，等于把剩下 10% 的价值提高了 10 倍</strong>——因为同行都被挡在外面了。</p>
<p>而且邮箱比 IP 更容易变现。IP 主要用来定位，邮箱可以直接进营销列表。一个每天被抓几百个邮箱的地址，不用多久就会出现在各种&quot;技术博主联系名录&quot;里。</p>
<h2 id="二-根因-字段是整行返回的-谁在前端删谁天真"><a class="h-anchor" href="#二-根因-字段是整行返回的-谁在前端删谁天真">#</a>二、根因：字段是整行返回的，谁在前端删谁天真</h2>
<p>评论列表的 SQL 本来就是整行查：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">sql</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-sql">SELECT id, parent_id, name, email, website, content, is_admin, ip, created_at
FROM comments
WHERE post_id = ? AND status = <span class="tok-s">&#39;approved&#39;</span>
ORDER BY created_at ASC</code></pre></div>
<p>为什么连 <code>ip</code> 一起查？因为管理端要显示&quot;封 IP&quot;按钮，得知道每条评论的 IP。<code>is_admin</code> 也是——管理员的评论要带标记。这些字段对后台是有用的，于是接口就一并返回了。</p>
<p>问题出在&quot;一并返回&quot;之后的处理。最初的写法是前端判断身份，是管理员就显示邮箱，否则不显示：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 错：数据在响应里，只是前端不渲染</span>
{isAdm &amp;&amp; &lt;a href={<span class="tok-s">`mailto:${c.email}`</span>}&gt;{c.email}&lt;/a&gt;}</code></pre></div>
<p>这不是防护，是<strong>把钥匙挂在门上然后贴上&quot;非管理员勿进&quot;</strong>。任何人打开 DevTools 的 Network 面板，响应 JSON 里每个邮箱都好好躺着。爬虫根本不需要渲染页面，直接读接口。</p>
<p>正确的做法是在接口出口就把字段摘掉——而且是在身份判断的同一行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> isAdm = !!(user &amp;&amp; user.is_admin);
<span class="tok-k">const</span> rows = isAdm ? results : results.<span class="tok-f">map</span>(({ email, ip, ...rest }) =&gt; rest);</code></pre></div>
<p>两行，没有新依赖，没有额外查询。管理员拿到全字段，游客拿到剥掉 <code>email</code> 和 <code>ip</code> 的副本。注意是 <code>...rest</code> 新对象，不是 <code>delete row.email</code>——后者会改到 D1 返回的原始对象，虽然这里没复用，但养成不改源对象的习惯能吃掉一整类&quot;改 A 影响 B&quot;的 bug。</p>
<h2 id="三-实测-游客视角的响应长什么样"><a class="h-anchor" href="#三-实测-游客视角的响应长什么样">#</a>三、实测：游客视角的响应长什么样</h2>
<p>线上跑一次真实请求，响应体是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">json</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-json">{
  <span class="tok-s">&quot;ok&quot;</span>: <span class="tok-k">true</span>,
  <span class="tok-s">&quot;total&quot;</span>: <span class="tok-n">1</span>,
  <span class="tok-s">&quot;comments&quot;</span>: [{
    <span class="tok-s">&quot;id&quot;</span>: <span class="tok-n">9</span>,
    <span class="tok-s">&quot;parent_id&quot;</span>: <span class="tok-k">null</span>,
    <span class="tok-s">&quot;name&quot;</span>: <span class="tok-s">&quot;石井探针&quot;</span>,
    <span class="tok-s">&quot;website&quot;</span>: <span class="tok-s">&quot;&quot;</span>,
    <span class="tok-s">&quot;content&quot;</span>: <span class="tok-s">&quot;防滥用探针：这条会在验证后被删除。&quot;</span>,
    <span class="tok-s">&quot;is_admin&quot;</span>: <span class="tok-n">0</span>,
    <span class="tok-s">&quot;created_at&quot;</span>: <span class="tok-s">&quot;2026-11-11 16:07:11&quot;</span>,
    <span class="tok-s">&quot;replies&quot;</span>: []
  }]
}</code></pre></div>
<p>没有 <code>email</code>，没有 <code>ip</code>。管理员视图里邮箱渲染成一个 <code>mailto:</code> 链接（title 写&quot;联系邮箱，仅管理员可见&quot;），IP 只用于&quot;封 IP&quot;这个动作。两种身份，同一条 SQL，同一段响应代码，出口处一次分叉。</p>
<p>对照一下如果没剥字段，同样的响应会多出两个键：</p>
<div class="table-wrap"><table><thead><tr><th>字段</th><th>游客响应（现状）</th><th>管理员响应</th></tr></thead><tbody><tr><td><code>email</code></td><td>不存在</td><td><code>probe@example.com</code></td></tr><tr><td><code>ip</code></td><td>不存在</td><td><code>203.0.113.x</code></td></tr><tr><td><code>name</code> / <code>content</code> / <code>created_at</code></td><td>有</td><td>有</td></tr></tbody></table></div>
<p>&quot;不存在&quot;和&quot;前端隐藏&quot;的差别，用一个命令就能验：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s https:<span class="tok-c">//exia.de5.net/api/comments?slug=d1-no-such-table | grep -o &#39;email&#39;</span>
<span class="tok-c"># 期望：无输出</span></code></pre></div>
<p>如果这条命令有输出，说明防护退回前端了。</p>
<h2 id="四-为什么它是-层-而不是-顺手做的脱敏"><a class="h-anchor" href="#四-为什么它是-层-而不是-顺手做的脱敏">#</a>四、为什么它是&quot;层&quot;而不是&quot;顺手做的脱敏&quot;</h2>
<p>把字段剥掉这件事，成本是零、复杂度是零，看起来不像一层防线。我把它算进四层的理由有两个。</p>
<p>第一，<strong>它挡的是一整类攻击的收益，不是某一类攻击的入口</strong>。前三层是过滤器：拦截特定的请求特征。第四层是价值清零：不管请求用什么特征进来，出去的数据里都没有可收割的东西。垃圾邮件发送者拿不到邮箱，这条评论对他就是零——他不会为了&quot;让别人的博客多一条评论&quot;花一分钱。</p>
<p>第二，<strong>它的失败模式和前三层正交</strong>。Turnstile 挂了会 fail-open，蜜罐被学会了就失效，D1 限额会被换 IP 绕过——这三层各有各的绕法。数据面剥字段没有&quot;绕过&quot;这个概念：要么字段在响应里（全站所有人都能拿到），要么不在（谁都拿不到）。它不依赖任何请求特征、不依赖第三方服务、不依赖状态。</p>
<p>这也是为什么它不能替代前三层：它不减少请求量。一个每天发一万条垃圾的脚本，照样吃你的 Worker 请求额度和 D1 写入配额。所以是四层叠加，不是四选一。</p>
<h2 id="五-和邮箱混淆那条线的闭合"><a class="h-anchor" href="#五-和邮箱混淆那条线的闭合">#</a>五、和邮箱混淆那条线的闭合</h2>
<p>数据面剥字段只解决了接口泄露。页面上的邮箱是另一条路——页脚、About 页、文章署名，任何一个写死的 <code>mailto:</code> 都是公开可抓的。</p>
<p>本站的做法是全站邮箱混淆：源码里不出现明文地址，由 <code>src/utils.js</code> 在 SSR 时生成，或者由客户端脚本从片段拼出来。这条线写在<a href="/p/about">关于页</a>里，这里不重复。</p>
<p>两条线合起来才是完整的：</p>
<div class="table-wrap"><table><thead><tr><th>泄露路径</th><th>防护</th><th>验证方式</th></tr></thead><tbody><tr><td>评论接口返回 <code>email</code>/<code>ip</code></td><td>出口按身份剥字段</td><td><code>curl</code> 响应里搜 <code>email</code></td></tr><tr><td>页面 HTML 里的明文邮箱</td><td>SSR / 客户端混淆</td><td><code>curl</code> 页面源码搜 <code>@</code></td></tr><tr><td>管理后台的邮箱显示</td><td>保留 <code>mailto:</code>，但后台要求登录</td><td>未登录访问 <code>/admin</code> 被拦</td></tr></tbody></table></div>
<p>第三条是刻意保留的明文：管理员需要能点开邮箱回信，这是真实功能。保护它的是后台的登录门槛，不是混淆——<strong>把管理员自己也混淆掉，就为了一个不存在的威胁，是拿可用性换安全感</strong>。</p>
<h2 id="六-明说的没做"><a class="h-anchor" href="#六-明说的没做">#</a>六、明说的没做</h2>
<div class="table-wrap"><table><thead><tr><th>没做的</th><th>现状</th><th>边界</th></tr></thead><tbody><tr><td>邮箱格式校验的严格度</td><td>只验有没有 <code>@</code></td><td>故意不严格。真发垃圾的人会用真邮箱，严格的格式检查只挡手滑的正常读者</td></tr><tr><td><code>website</code> 字段的去协议化</td><td>只放行 http/https，无协议补 <code>https:</code></td><td>不做 URL 预览，不渲染卡片，没有 SSRF 面</td></tr><tr><td>评论里的邮箱自动回复</td><td>没有</td><td>加了就等于给垃圾评论者一个&quot;你的内容被投递成功&quot;的信号，反而鼓励发送</td></tr><tr><td>按邮箱去重的频率限制</td><td>限额只用 IP + 设备 cookie 两把钥匙</td><td>邮箱太容易换，拿它当限额键等于没有限额。第四层不碰请求路径</td></tr><tr><td>导出评论时脱敏</td><td>D1 导出文件里有完整邮箱</td><td>备份是管理员行为，导出文件不公开；但真要发给别人做分析，得先手工脱敏</td></tr></tbody></table></div>
<p>还有一条属于权衡：<strong><code>banned</code> 永久、没有解封入口</strong>。误封只能进 D1 改 <code>banned = 0</code>。第四层不解决这个——它不识别谁是好人是坏人，它只是让所有人拿到的公开数据一样干净。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 1. 游客视角：响应里不应出现 email / ip</span>
<span class="tok-k">curl</span> -s <span class="tok-s">&#39;https://exia.de5.net/api/comments?slug=d1-no-such-table&#39;</span> &gt; /tmp/c.json
<span class="tok-k">grep</span> -o <span class="tok-s">&#39;&quot;email&quot;\|&quot;ip&quot;&#39;</span> /tmp/c.json    <span class="tok-c"># 期望：无输出</span>
<span class="tok-k">node</span> -e <span class="tok-s">&quot;const j=require(&#39;/tmp/c.json&#39;); console.log(Object.keys(j.comments[0]||{}))&quot;</span>
<span class="tok-c"># 期望：id, parent_id, name, website, content, is_admin, created_at, replies</span>

<span class="tok-c"># 2. 页面源码里不应有明文邮箱</span>
<span class="tok-k">curl</span> -s https:<span class="tok-c">//exia.de5.net/ | grep -o &#39;[a-zA-Z0-9._-]*@[a-zA-Z0-9.-]*&#39; | head</span>
<span class="tok-c"># 期望：无输出（或只有 CSS/JS 里的 @media、@font-face）</span>

<span class="tok-c"># 3. 后端断言：确认剥字段逻辑在</span>
<span class="tok-k">grep</span> -n <span class="tok-s">&quot;results.map(({ email, ip, ...rest })&quot;</span> src/api.js
<span class="tok-c"># 期望：命中，且前面一行是 isAdm 判断</span>

<span class="tok-c"># 4. 全量单测</span>
<span class="tok-k">npm</span> test</code></pre></div>
<p>第 1 步的 <code>slug</code> 换成任意一个有评论的文章。如果那篇没评论，<code>comments</code> 是空数组，这步就测不到东西——先用管理后台发一条探针评论再验。</p>
<p><a class="tag-inline" href="/tag/security">#security</a> <a class="tag-inline" href="/tag/privacy">#privacy</a> <a class="tag-inline" href="/tag/comments">#comments</a> <a class="tag-inline" href="/tag/api">#api</a></p>', cover_body = '',
                 summary = '评论防滥用三层是蜜罐、Turnstile、D1 限额，按"拒一次攻击花多少钱"排序。第四层不在请求入口而在响应出口：垃圾评论的意义是收割邮箱，那就让 email/ip 根本不进响应。一次对象解构零成本——按成本排序的层，最省的那层往往被漏掉。', category = 'tools',
                 published_at = '2027-05-26 01:00:00', updated_at = datetime('now')
  WHERE slug = 'fourth-layer-data-plane';

INSERT INTO tags (name) VALUES ('security') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'fourth-layer-data-plane' AND t.name = 'security';
INSERT INTO tags (name) VALUES ('http') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'fourth-layer-data-plane' AND t.name = 'http';
INSERT INTO tags (name) VALUES ('debugging') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'fourth-layer-data-plane' AND t.name = 'debugging';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('svg-sandbox-implementation', 'SVG 沙箱实现：响应头之下的三个判断', '## 结论

[R2 图片链路那篇](/p/r2-image-pipeline)写到 SVG 时，贴了加固前后的响应头，然后跳过了实现本身——"沙箱实现长什么样、为什么要同时判 content-type 和扩展名、为什么用户上传的 SVG 和自家占位图用同一条 CSP"。这三件事比响应头本身更值得写，因为响应头只是结果，判断逻辑才是能抄走的东西。

一句话概括修法：**SVG 是文档不是图片，贴进 `<img>` 时浏览器会沙箱化它，单独打开时不会**——同一份字节，两种执行上下文。加固是在 `/img/` 出口按类型加响应头，把"单独打开"这个上下文也降级成"只能看"。桶里的文件一个字不改。

实现只有十几行，但里面有三个判断是踩过坑才定下来的，下面逐条拆。

## 一、现象：一份合法的 SVG，能在站点 origin 上跑脚本

`/img/` 是本站所有图片的代理出口。上传走 R2 预签名直传，读取一律走这个代理——不给直链的理由在[图片链路那篇](/p/r2-image-pipeline)里说过，主要是缓存口径和换存储时可搬迁。

`IMAGE_TYPES` 里留着 `image/svg+xml`，因为矢量图对技术文章有真实用处：流程图、架构图、坐标轴，放大不糊，体积还小。

问题在于 SVG 同时是 XML 文档。浏览器用 `<img src="x.svg">` 加载时，会把它当图片处理，脚本不执行；但**直接访问 `https://exia.de5.net/img/u/xxx.svg`** 时，浏览器按文档渲染，里面的 `<script>` 就跑，而且 `location.origin` 是本站。

写这篇之前，出口的响应头是这样的：

```http
HTTP/1.1 200 OK
Content-Type: image/svg+xml
Cache-Control: public, max-age=31536000, immutable
x-content-type-options: nosniff
x-frame-options: DENY
```

看着挺严，其实两个头都没挡住这件事：

| 头 | 挡什么 | 为什么不挡 SVG 脚本 |
|---|---|---|
| `nosniff` | 浏览器按声明的类型解释，不猜 | content-type 本来就是对的 `image/svg+xml`，没什么可猜 |
| `x-frame-options: DENY` | 禁止被 iframe 嵌 | 脚本是**顶层导航**执行的，不是被嵌 |

我传了一个带 `<script>document.title="SVG_RAN"</script>` 的测试文件上去，直开，标题真的变了。

攻击链接起来是这样：

```text
/api/upload-url 的门槛是 requireUser —— 任何登录用户都能上传
→ 上传拿到 /img/u/xxx.svg
→ 把链接发给管理员，诱导点开
→ 脚本在 https://exia.de5.net 这个 origin 上执行
→ 调同源接口：发文章、封 IP、读评论里的 IP，全都可以
```

会话 cookie 是 `HttpOnly` 的，偷不走。但**根本不需要偷**——脚本在同源上下文里，`fetch` 自动带上 cookie，直接就能调接口。这是存储型 XSS 的标准形态，只是入口不是文本，是文件类型。

和[渲染器那篇](/p/editor-markdown-xss)的差别值得说清：那篇防的是"文本里的标签被当标签执行"，靠转义；这里转义完全不管用，因为文件本身就是合法的 `image/svg+xml`，一个字符都不用改。**转义管文字，沙箱管文件类型**，两条路各自堵各自的洞。

## 二、修法：在出口加 CSP，桶里文件不动

实现在 `src/index.js` 的 `imageResponse()` 里，加在原有类型处理之后、`Response` 构造之前：

```js
/* SVG 是文档不是图片：直接访问这个 URL 时浏览器会执行里面的 <script>，
   而这个 URL 跟站点同源（贴进 <img> 时没事，单独打开就成了一次存储型 XSS）。
   sandbox + default-src ''none'' 把它降级成只能看：脚本不跑、外部资源不加载、
   顶层导航被禁。key 的扩展名也认一遍 —— content-type 不可信，两个判据取并集。 */
const isSvg = ct === ''image/svg+xml'' || ext === ''svg'';
if (isSvg) {
  if (ct !== ''image/svg+xml'') {
    /* key 说 svg、元数据说别的：以 key 为准。内容是矢量图时按 image/png 发出去
       会渲染失败，而按 svg 发最多是「多加了沙箱」，两种错法的代价差一个数量级。 */
    ct = ''image/svg+xml'';
  }
  headers.set(''content-type'', ct);
  headers.set(''content-security-policy'', "default-src ''none''; style-src ''unsafe-inline''; sandbox");
  headers.set(''content-disposition'', ''inline'');
}
```

三行响应头，各有分工：

| 头 | 作用 |
|---|---|
| `content-security-policy: default-src ''none''` | 掐掉所有外部资源加载——图片、脚本、样式表、字体、connect 全部禁止 |
| `style-src ''unsafe-inline''` | 放行 SVG 内部的 `<style>` 元素，否则很多矢量图的渐变和动画会失效 |
| `sandbox` | 文档失去脚本能力，顶层导航被禁——即使 CSP 被绕过，这一层还在 |
| `content-disposition: inline` | 明确"在页面里显示"，不是附件下载 |

为什么留 `style-src ''unsafe-inline''`：`default-src ''none''` 太狠，会把 SVG 内部的 `<style>` 一起掐掉。很多工具导出的矢量图把渐变、滤镜定义在内联 `<style>` 里，禁掉就变成黑白线框。放行内联样式不增加执行面——CSS 不能执行脚本，也不能发网络请求（`default-src ''none''` 还管着）。

为什么同时写 CSP 和 sandbox：纵深防御，两者关的不是同一扇门。CSP 管"能加载什么资源"，sandbox 管"能做什么动作"（脚本、导航、表单提交、弹窗）。哪天 CSP 语法写错被浏览器忽略，sandbox 还在。

## 三、三个判断，都是踩出来的

### 1. content-type 不可信，扩展名也认一遍

`const isSvg = ct === ''image/svg+xml'' || ext === ''svg''` —— 两个判据取**并集**，不是只信 content-type。

R2 对象的 `contentType` 元数据是上传时客户端声明的。声明错了、被人故意写错、或者某些 SDK 默认传 `application/octet-stream`，都会让 `ct` 不等于 `image/svg+xml`。这时候如果只看 `ct`，SVG 会带着错误的类型发出去：

- 按 `image/png` 发：浏览器按 PNG 解析 SVG 字节，渲染失败，显示裂图；
- 按 `application/octet-stream` 发：裸类型可能被浏览器嗅探成 HTML，执行面反而更大。

所以 key 的扩展名也认。两者不一致时以 key 为准：

```js
if (ct !== ''image/svg+xml'') ct = ''image/svg+xml'';
```

理由写在注释里了：**按 svg 发最多是"多加了沙箱"（渲染正常），按 png 发是渲染失败**。两种错法的代价差一个数量级，选代价小的那边。

### 2. 自家占位图也走同一条 CSP

`missingImage()` 是图片不存在时回的占位 SVG——回 404 会让 `<img>` 画成裂图图标，一篇长文里几个碎框比留白难看。这张图是本站自己写的，内容是固定的矩形加几根线，没有任何用户可控部分。

按理不需要沙箱。但实现里还是加了：

```js
''content-security-policy'': "default-src ''none''; style-src ''unsafe-inline''; sandbox",
```

理由不是"这张图危险"，是**让一条规则覆盖所有 SVG 出口**：

> 占位图内容是自己写的，但一条规则覆盖所有 SVG 出口，以后改这张图的人就不用再想一遍"这里要不要加"——策略统一比逐个推理可靠。

这是安全实现里很值钱的一个习惯：不要依赖"这段内容现在是安全的"，要依赖"不管内容是什么，出口都按同一策略处理"。人会换，图会改，规则不变。

### 3. 被拒绝的类型走另一条路，不共用

`SAFE_IMG_MIME` 白名单之外的类型不进上面的 SVG 分支，而是单独处理：

```js
headers.set(''content-type'', ''application/octet-stream'');
headers.set(''content-disposition'', ''attachment'');
headers.set(''x-img-rejected'', rejected);
headers.set(''x-content-type-options'', ''nosniff'');
headers.set(''x-img-type'', ''rejected'');
return new Response(obj.body, { headers });
```

`attachment` 让浏览器下载而不是渲染，`nosniff` 禁止嗅探，`x-img-type: rejected` 是给出口那层的信号——注释里写得很清楚："万一以后有人往 `imageResponse` 里加了能产出 HTML 的分支，出口也不会替它签名。"

这条纵深防御是后来补的。单纯降级到 `octet-stream` 已经够了，但如果将来有人加了新分支，只测了"类型合法"没测"类型安全"，就可能把 HTML 从这条路上送出去。`x-img-type` 让出口层能分辨"这是图片请求"和"这是被拒的请求"，不让它们混在一起。

## 四、实测：加固前后

同一个测试文件，加固前：

```http
Content-Type: image/svg+xml
Cache-Control: public, max-age=31536000, immutable
x-content-type-options: nosniff
x-frame-options: DENY
```

直开后 `document.title` 变成 `SVG_RAN`。

加固后：

```http
Content-Type: image/svg+xml
Content-Disposition: inline
content-security-policy: default-src ''none''; style-src ''unsafe-inline''; sandbox
x-content-type-options: nosniff
x-img-type: image/svg+xml
```

同样的文件，直开后标题不变，脚本没跑。

对照组是位图（`/img/avatar/u36541432-96`，`image/jpeg`）：没有 CSP，没有 `Content-Disposition`。位图不是文档，加这些头是噪音——**每条策略都要有它挡的东西，挡不住任何东西的头只会让响应头表变长**。

封面层还有一半：`src/cover.js` 里正文首图如果是 `.svg` 就直接弃用，退回预设图。

```js
if (/\.svg(\?|#|$)/i.test(url)) return '''';
```

这不是安全考虑，是显示考虑：208×136 的缩略图框里塞矢量图，要么糊、要么被裁得看不出是什么。一列卡片里混着清晰和糊的，比全糊还难看。安全靠出口沙箱，显示靠封面过滤，两条线互不替代。

## 五、明说的没做

[R2 那篇](/p/r2-image-pipeline)结尾列了三笔账，这里续一条更细的边界表：

| 没做的 | 现状 | 边界 |
|---|---|---|
| 上传时检查 SVG 内容 | 只看声明的 MIME，不扫文件里的 `<script>` | 出口沙箱已经让脚本跑不起来；再扫内容是重复投入。真要扫，得防 XML 实体展开和 XXE，那是另一个量级的工程 |
| 上传大小的服务端上限 | 客户端拦 12MB，头像 4MB，`/upload-url` 只验 MIME 不验大小 | 签名在 PUT 之前发出，那时还不知道文件多大。要补得把 `content-length` 写进签名头 |
| SVG 改名成 `.png` 上传 | 能存进去 | 浏览器按 png 解 + `nosniff`，执行面关着；白占配额没人管 |
| 正文大图多尺寸 | 只有封面做了 416px 缩略版 | 手机读者仍在下 1600px 原图。`srcset` 要服务端出多份，属于"知道该做还没做" |
| iframe 里的 SVG | `x-frame-options: DENY` 只挡本站页面被嵌 | SVG 文档自身的 sandbox 已经禁止被导航；不额外测第三方 embedding 场景 |

还有一条元层面的：**这个沙箱只在浏览器里成立**。如果某个阅读器把 SVG 下载下来用别的渲染器打开，CSP 头可能被忽略。本站的 RSS enclosure 和 `og:image` 都只用位图，不走这条路——那是[封面那篇](/p/rss-enclosure-cover)定的规矩，不是巧合。

## 怎么自己验一遍

```bash
# 1. 找一张站内 SVG（有就测，没有就先传一张测试图）
curl -sI ''https://exia.de5.net/img/u/xxx.svg'' | grep -iE ''content-(type|disposition)|content-security-policy|x-img-type''
# 期望：CSP 含 sandbox、content-disposition: inline、x-img-type: image/svg+xml

# 2. 位图对照组不应有 CSP
curl -sI ''https://exia.de5.net/img/avatar/u36541432-96'' | grep -i ''content-security-policy''
# 期望：无输出

# 3. 被拒类型的出口
curl -sI ''https://exia.de5.net/img/u/not-an-image.exe'' | grep -iE ''content-disposition|x-img-rejected|x-img-type''
# 期望：attachment、rejected

# 4. 本地断言：确认沙箱逻辑在源码里
grep -n "default-src ''none''; style-src ''unsafe-inline''; sandbox" src/index.js
# 期望：至少两处（用户 SVG + 自家占位图）

# 5. 全量单测
npm test
```

第 1 步的关键不是头"有没有"，是 `sandbox` 这个 token 必须出现在 CSP 里。只有 `default-src ''none''` 而缺 `sandbox` 时，脚本仍可能被内联执行——CSP 的 `script-src` 没显式设置时，`default-src` 兜底是对的，但 sandbox 提供的是另一层独立机制，两层都在才稳。

#svg #security #csp #r2
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p><a href="/p/r2-image-pipeline">R2 图片链路那篇</a>写到 SVG 时，贴了加固前后的响应头，然后跳过了实现本身——&quot;沙箱实现长什么样、为什么要同时判 content-type 和扩展名、为什么用户上传的 SVG 和自家占位图用同一条 CSP&quot;。这三件事比响应头本身更值得写，因为响应头只是结果，判断逻辑才是能抄走的东西。</p>
<p>一句话概括修法：<strong>SVG 是文档不是图片，贴进 <code>&lt;img&gt;</code> 时浏览器会沙箱化它，单独打开时不会</strong>——同一份字节，两种执行上下文。加固是在 <code>/img/</code> 出口按类型加响应头，把&quot;单独打开&quot;这个上下文也降级成&quot;只能看&quot;。桶里的文件一个字不改。</p>
<p>实现只有十几行，但里面有三个判断是踩过坑才定下来的，下面逐条拆。</p>
<h2 id="一-现象-一份合法的-svg-能在站点-origin-上跑脚本"><a class="h-anchor" href="#一-现象-一份合法的-svg-能在站点-origin-上跑脚本">#</a>一、现象：一份合法的 SVG，能在站点 origin 上跑脚本</h2>
<p><code>/img/</code> 是本站所有图片的代理出口。上传走 R2 预签名直传，读取一律走这个代理——不给直链的理由在<a href="/p/r2-image-pipeline">图片链路那篇</a>里说过，主要是缓存口径和换存储时可搬迁。</p>
<p><code>IMAGE_TYPES</code> 里留着 <code>image/svg+xml</code>，因为矢量图对技术文章有真实用处：流程图、架构图、坐标轴，放大不糊，体积还小。</p>
<p>问题在于 SVG 同时是 XML 文档。浏览器用 <code>&lt;img src=&quot;x.svg&quot;&gt;</code> 加载时，会把它当图片处理，脚本不执行；但<strong>直接访问 <code>https://exia.de5.net/img/u/xxx.svg</code></strong> 时，浏览器按文档渲染，里面的 <code>&lt;script&gt;</code> 就跑，而且 <code>location.origin</code> 是本站。</p>
<p>写这篇之前，出口的响应头是这样的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">http</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-http">HTTP/<span class="tok-n">1.1</span> <span class="tok-n">200</span> OK
Content-Type: image/svg+xml
Cache-Control: public, max-age=<span class="tok-n">31536000</span>, immutable
x-content-type-options: nosniff
x-frame-options: DENY</code></pre></div>
<p>看着挺严，其实两个头都没挡住这件事：</p>
<div class="table-wrap"><table><thead><tr><th>头</th><th>挡什么</th><th>为什么不挡 SVG 脚本</th></tr></thead><tbody><tr><td><code>nosniff</code></td><td>浏览器按声明的类型解释，不猜</td><td>content-type 本来就是对的 <code>image/svg+xml</code>，没什么可猜</td></tr><tr><td><code>x-frame-options: DENY</code></td><td>禁止被 iframe 嵌</td><td>脚本是<strong>顶层导航</strong>执行的，不是被嵌</td></tr></tbody></table></div>
<p>我传了一个带 <code>&lt;script&gt;document.title=&quot;SVG_RAN&quot;&lt;/script&gt;</code> 的测试文件上去，直开，标题真的变了。</p>
<p>攻击链接起来是这样：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">/api/upload-url 的门槛是 requireUser —— 任何登录用户都能上传
→ 上传拿到 /img/u/xxx.svg
→ 把链接发给管理员，诱导点开
→ 脚本在 https://exia.de5.net 这个 origin 上执行
→ 调同源接口：发文章、封 IP、读评论里的 IP，全都可以</code></pre></div>
<p>会话 cookie 是 <code>HttpOnly</code> 的，偷不走。但<strong>根本不需要偷</strong>——脚本在同源上下文里，<code>fetch</code> 自动带上 cookie，直接就能调接口。这是存储型 XSS 的标准形态，只是入口不是文本，是文件类型。</p>
<p>和<a href="/p/editor-markdown-xss">渲染器那篇</a>的差别值得说清：那篇防的是&quot;文本里的标签被当标签执行&quot;，靠转义；这里转义完全不管用，因为文件本身就是合法的 <code>image/svg+xml</code>，一个字符都不用改。<strong>转义管文字，沙箱管文件类型</strong>，两条路各自堵各自的洞。</p>
<h2 id="二-修法-在出口加-csp-桶里文件不动"><a class="h-anchor" href="#二-修法-在出口加-csp-桶里文件不动">#</a>二、修法：在出口加 CSP，桶里文件不动</h2>
<p>实现在 <code>src/index.js</code> 的 <code>imageResponse()</code> 里，加在原有类型处理之后、<code>Response</code> 构造之前：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* SVG 是文档不是图片：直接访问这个 URL 时浏览器会执行里面的 &lt;script&gt;，
   而这个 URL 跟站点同源（贴进 &lt;img&gt; 时没事，单独打开就成了一次存储型 XSS）。
   sandbox + default-src &#39;none&#39; 把它降级成只能看：脚本不跑、外部资源不加载、
   顶层导航被禁。key 的扩展名也认一遍 —— content-type 不可信，两个判据取并集。 */</span>
<span class="tok-k">const</span> isSvg = ct === <span class="tok-s">&#39;image/svg+xml&#39;</span> || ext === <span class="tok-s">&#39;svg&#39;</span>;
<span class="tok-k">if</span> (isSvg) {
  <span class="tok-k">if</span> (ct !== <span class="tok-s">&#39;image/svg+xml&#39;</span>) {
    <span class="tok-c">/* key 说 svg、元数据说别的：以 key 为准。内容是矢量图时按 image/png 发出去
       会渲染失败，而按 svg 发最多是「多加了沙箱」，两种错法的代价差一个数量级。 */</span>
    ct = <span class="tok-s">&#39;image/svg+xml&#39;</span>;
  }
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;content-type&#39;</span>, ct);
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;content-security-policy&#39;</span>, <span class="tok-s">&quot;default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; sandbox&quot;</span>);
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;content-disposition&#39;</span>, <span class="tok-s">&#39;inline&#39;</span>);
}</code></pre></div>
<p>三行响应头，各有分工：</p>
<div class="table-wrap"><table><thead><tr><th>头</th><th>作用</th></tr></thead><tbody><tr><td><code>content-security-policy: default-src &#39;none&#39;</code></td><td>掐掉所有外部资源加载——图片、脚本、样式表、字体、connect 全部禁止</td></tr><tr><td><code>style-src &#39;unsafe-inline&#39;</code></td><td>放行 SVG 内部的 <code>&lt;style&gt;</code> 元素，否则很多矢量图的渐变和动画会失效</td></tr><tr><td><code>sandbox</code></td><td>文档失去脚本能力，顶层导航被禁——即使 CSP 被绕过，这一层还在</td></tr><tr><td><code>content-disposition: inline</code></td><td>明确&quot;在页面里显示&quot;，不是附件下载</td></tr></tbody></table></div>
<p>为什么留 <code>style-src &#39;unsafe-inline&#39;</code>：<code>default-src &#39;none&#39;</code> 太狠，会把 SVG 内部的 <code>&lt;style&gt;</code> 一起掐掉。很多工具导出的矢量图把渐变、滤镜定义在内联 <code>&lt;style&gt;</code> 里，禁掉就变成黑白线框。放行内联样式不增加执行面——CSS 不能执行脚本，也不能发网络请求（<code>default-src &#39;none&#39;</code> 还管着）。</p>
<p>为什么同时写 CSP 和 sandbox：纵深防御，两者关的不是同一扇门。CSP 管&quot;能加载什么资源&quot;，sandbox 管&quot;能做什么动作&quot;（脚本、导航、表单提交、弹窗）。哪天 CSP 语法写错被浏览器忽略，sandbox 还在。</p>
<h2 id="三-三个判断-都是踩出来的"><a class="h-anchor" href="#三-三个判断-都是踩出来的">#</a>三、三个判断，都是踩出来的</h2>
<h3 id="1-content-type-不可信-扩展名也认一遍"><a class="h-anchor" href="#1-content-type-不可信-扩展名也认一遍">#</a>1. content-type 不可信，扩展名也认一遍</h3>
<p><code>const isSvg = ct === &#39;image/svg+xml&#39; || ext === &#39;svg&#39;</code> —— 两个判据取<strong>并集</strong>，不是只信 content-type。</p>
<p>R2 对象的 <code>contentType</code> 元数据是上传时客户端声明的。声明错了、被人故意写错、或者某些 SDK 默认传 <code>application/octet-stream</code>，都会让 <code>ct</code> 不等于 <code>image/svg+xml</code>。这时候如果只看 <code>ct</code>，SVG 会带着错误的类型发出去：</p>
<ul><li>按 <code>image/png</code> 发：浏览器按 PNG 解析 SVG 字节，渲染失败，显示裂图；</li><li>按 <code>application/octet-stream</code> 发：裸类型可能被浏览器嗅探成 HTML，执行面反而更大。</li></ul>
<p>所以 key 的扩展名也认。两者不一致时以 key 为准：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (ct !== <span class="tok-s">&#39;image/svg+xml&#39;</span>) ct = <span class="tok-s">&#39;image/svg+xml&#39;</span>;</code></pre></div>
<p>理由写在注释里了：<strong>按 svg 发最多是&quot;多加了沙箱&quot;（渲染正常），按 png 发是渲染失败</strong>。两种错法的代价差一个数量级，选代价小的那边。</p>
<h3 id="2-自家占位图也走同一条-csp"><a class="h-anchor" href="#2-自家占位图也走同一条-csp">#</a>2. 自家占位图也走同一条 CSP</h3>
<p><code>missingImage()</code> 是图片不存在时回的占位 SVG——回 404 会让 <code>&lt;img&gt;</code> 画成裂图图标，一篇长文里几个碎框比留白难看。这张图是本站自己写的，内容是固定的矩形加几根线，没有任何用户可控部分。</p>
<p>按理不需要沙箱。但实现里还是加了：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-s">&#39;content-security-policy&#39;</span>: <span class="tok-s">&quot;default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; sandbox&quot;</span>,</code></pre></div>
<p>理由不是&quot;这张图危险&quot;，是<strong>让一条规则覆盖所有 SVG 出口</strong>：</p>
<blockquote><p>占位图内容是自己写的，但一条规则覆盖所有 SVG 出口，以后改这张图的人就不用再想一遍&quot;这里要不要加&quot;——策略统一比逐个推理可靠。</p></blockquote>
<p>这是安全实现里很值钱的一个习惯：不要依赖&quot;这段内容现在是安全的&quot;，要依赖&quot;不管内容是什么，出口都按同一策略处理&quot;。人会换，图会改，规则不变。</p>
<h3 id="3-被拒绝的类型走另一条路-不共用"><a class="h-anchor" href="#3-被拒绝的类型走另一条路-不共用">#</a>3. 被拒绝的类型走另一条路，不共用</h3>
<p><code>SAFE_IMG_MIME</code> 白名单之外的类型不进上面的 SVG 分支，而是单独处理：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;content-type&#39;</span>, <span class="tok-s">&#39;application/octet-stream&#39;</span>);
headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;content-disposition&#39;</span>, <span class="tok-s">&#39;attachment&#39;</span>);
headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;x-img-rejected&#39;</span>, rejected);
headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;x-content-type-options&#39;</span>, <span class="tok-s">&#39;nosniff&#39;</span>);
headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;x-img-type&#39;</span>, <span class="tok-s">&#39;rejected&#39;</span>);
<span class="tok-k">return</span> <span class="tok-k">new</span> <span class="tok-f">Response</span>(obj.body, { headers });</code></pre></div>
<p><code>attachment</code> 让浏览器下载而不是渲染，<code>nosniff</code> 禁止嗅探，<code>x-img-type: rejected</code> 是给出口那层的信号——注释里写得很清楚：&quot;万一以后有人往 <code>imageResponse</code> 里加了能产出 HTML 的分支，出口也不会替它签名。&quot;</p>
<p>这条纵深防御是后来补的。单纯降级到 <code>octet-stream</code> 已经够了，但如果将来有人加了新分支，只测了&quot;类型合法&quot;没测&quot;类型安全&quot;，就可能把 HTML 从这条路上送出去。<code>x-img-type</code> 让出口层能分辨&quot;这是图片请求&quot;和&quot;这是被拒的请求&quot;，不让它们混在一起。</p>
<h2 id="四-实测-加固前后"><a class="h-anchor" href="#四-实测-加固前后">#</a>四、实测：加固前后</h2>
<p>同一个测试文件，加固前：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">http</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-http">Content-Type: image/svg+xml
Cache-Control: public, max-age=<span class="tok-n">31536000</span>, immutable
x-content-type-options: nosniff
x-frame-options: DENY</code></pre></div>
<p>直开后 <code>document.title</code> 变成 <code>SVG_RAN</code>。</p>
<p>加固后：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">http</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-http">Content-Type: image/svg+xml
Content-Disposition: inline
content-security-policy: default-src <span class="tok-s">&#39;none&#39;</span>; style-src <span class="tok-s">&#39;unsafe-inline&#39;</span>; sandbox
x-content-type-options: nosniff
x-img-type: image/svg+xml</code></pre></div>
<p>同样的文件，直开后标题不变，脚本没跑。</p>
<p>对照组是位图（<code>/img/avatar/u36541432-96</code>，<code>image/jpeg</code>）：没有 CSP，没有 <code>Content-Disposition</code>。位图不是文档，加这些头是噪音——<strong>每条策略都要有它挡的东西，挡不住任何东西的头只会让响应头表变长</strong>。</p>
<p>封面层还有一半：<code>src/cover.js</code> 里正文首图如果是 <code>.svg</code> 就直接弃用，退回预设图。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (/\.<span class="tok-f">svg</span>(\?|#|$)/i.<span class="tok-f">test</span>(url)) <span class="tok-k">return</span> <span class="tok-s">&#39;&#39;</span>;</code></pre></div>
<p>这不是安全考虑，是显示考虑：208×136 的缩略图框里塞矢量图，要么糊、要么被裁得看不出是什么。一列卡片里混着清晰和糊的，比全糊还难看。安全靠出口沙箱，显示靠封面过滤，两条线互不替代。</p>
<h2 id="五-明说的没做"><a class="h-anchor" href="#五-明说的没做">#</a>五、明说的没做</h2>
<p><a href="/p/r2-image-pipeline">R2 那篇</a>结尾列了三笔账，这里续一条更细的边界表：</p>
<div class="table-wrap"><table><thead><tr><th>没做的</th><th>现状</th><th>边界</th></tr></thead><tbody><tr><td>上传时检查 SVG 内容</td><td>只看声明的 MIME，不扫文件里的 <code>&lt;script&gt;</code></td><td>出口沙箱已经让脚本跑不起来；再扫内容是重复投入。真要扫，得防 XML 实体展开和 XXE，那是另一个量级的工程</td></tr><tr><td>上传大小的服务端上限</td><td>客户端拦 12MB，头像 4MB，<code>/upload-url</code> 只验 MIME 不验大小</td><td>签名在 PUT 之前发出，那时还不知道文件多大。要补得把 <code>content-length</code> 写进签名头</td></tr><tr><td>SVG 改名成 <code>.png</code> 上传</td><td>能存进去</td><td>浏览器按 png 解 + <code>nosniff</code>，执行面关着；白占配额没人管</td></tr><tr><td>正文大图多尺寸</td><td>只有封面做了 416px 缩略版</td><td>手机读者仍在下 1600px 原图。<code>srcset</code> 要服务端出多份，属于&quot;知道该做还没做&quot;</td></tr><tr><td>iframe 里的 SVG</td><td><code>x-frame-options: DENY</code> 只挡本站页面被嵌</td><td>SVG 文档自身的 sandbox 已经禁止被导航；不额外测第三方 embedding 场景</td></tr></tbody></table></div>
<p>还有一条元层面的：<strong>这个沙箱只在浏览器里成立</strong>。如果某个阅读器把 SVG 下载下来用别的渲染器打开，CSP 头可能被忽略。本站的 RSS enclosure 和 <code>og:image</code> 都只用位图，不走这条路——那是<a href="/p/rss-enclosure-cover">封面那篇</a>定的规矩，不是巧合。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 1. 找一张站内 SVG（有就测，没有就先传一张测试图）</span>
<span class="tok-k">curl</span> -sI <span class="tok-s">&#39;https://exia.de5.net/img/u/xxx.svg&#39;</span> | <span class="tok-k">grep</span> -iE <span class="tok-s">&#39;content-(type|disposition)|content-security-policy|x-img-type&#39;</span>
<span class="tok-c"># 期望：CSP 含 sandbox、content-disposition: inline、x-img-type: image/svg+xml</span>

<span class="tok-c"># 2. 位图对照组不应有 CSP</span>
<span class="tok-k">curl</span> -sI <span class="tok-s">&#39;https://exia.de5.net/img/avatar/u36541432-96&#39;</span> | <span class="tok-k">grep</span> -i <span class="tok-s">&#39;content-security-policy&#39;</span>
<span class="tok-c"># 期望：无输出</span>

<span class="tok-c"># 3. 被拒类型的出口</span>
<span class="tok-k">curl</span> -sI <span class="tok-s">&#39;https://exia.de5.net/img/u/not-an-image.exe&#39;</span> | <span class="tok-k">grep</span> -iE <span class="tok-s">&#39;content-disposition|x-img-rejected|x-img-type&#39;</span>
<span class="tok-c"># 期望：attachment、rejected</span>

<span class="tok-c"># 4. 本地断言：确认沙箱逻辑在源码里</span>
<span class="tok-k">grep</span> -n <span class="tok-s">&quot;default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; sandbox&quot;</span> src/index.js
<span class="tok-c"># 期望：至少两处（用户 SVG + 自家占位图）</span>

<span class="tok-c"># 5. 全量单测</span>
<span class="tok-k">npm</span> test</code></pre></div>
<p>第 1 步的关键不是头&quot;有没有&quot;，是 <code>sandbox</code> 这个 token 必须出现在 CSP 里。只有 <code>default-src &#39;none&#39;</code> 而缺 <code>sandbox</code> 时，脚本仍可能被内联执行——CSP 的 <code>script-src</code> 没显式设置时，<code>default-src</code> 兜底是对的，但 sandbox 提供的是另一层独立机制，两层都在才稳。</p>
<p><a class="tag-inline" href="/tag/svg">#svg</a> <a class="tag-inline" href="/tag/security">#security</a> <a class="tag-inline" href="/tag/csp">#csp</a> <a class="tag-inline" href="/tag/r2">#r2</a></p>', '', 'tools', '加固后的响应头只是结果，判断逻辑才是能抄走的东西。三件事：content-type 与扩展名取并集才算拒绝、用户上传的 SVG 与自家占位图走同一条 CSP、被拒类型单独出口带 x-img-type。把"为什么这么判"写清楚，响应头才不是照抄的魔法字符串。',
        '', 0, 0, 0, 1, '2027-06-02 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = 'SVG 沙箱实现：响应头之下的三个判断', content = '## 结论

[R2 图片链路那篇](/p/r2-image-pipeline)写到 SVG 时，贴了加固前后的响应头，然后跳过了实现本身——"沙箱实现长什么样、为什么要同时判 content-type 和扩展名、为什么用户上传的 SVG 和自家占位图用同一条 CSP"。这三件事比响应头本身更值得写，因为响应头只是结果，判断逻辑才是能抄走的东西。

一句话概括修法：**SVG 是文档不是图片，贴进 `<img>` 时浏览器会沙箱化它，单独打开时不会**——同一份字节，两种执行上下文。加固是在 `/img/` 出口按类型加响应头，把"单独打开"这个上下文也降级成"只能看"。桶里的文件一个字不改。

实现只有十几行，但里面有三个判断是踩过坑才定下来的，下面逐条拆。

## 一、现象：一份合法的 SVG，能在站点 origin 上跑脚本

`/img/` 是本站所有图片的代理出口。上传走 R2 预签名直传，读取一律走这个代理——不给直链的理由在[图片链路那篇](/p/r2-image-pipeline)里说过，主要是缓存口径和换存储时可搬迁。

`IMAGE_TYPES` 里留着 `image/svg+xml`，因为矢量图对技术文章有真实用处：流程图、架构图、坐标轴，放大不糊，体积还小。

问题在于 SVG 同时是 XML 文档。浏览器用 `<img src="x.svg">` 加载时，会把它当图片处理，脚本不执行；但**直接访问 `https://exia.de5.net/img/u/xxx.svg`** 时，浏览器按文档渲染，里面的 `<script>` 就跑，而且 `location.origin` 是本站。

写这篇之前，出口的响应头是这样的：

```http
HTTP/1.1 200 OK
Content-Type: image/svg+xml
Cache-Control: public, max-age=31536000, immutable
x-content-type-options: nosniff
x-frame-options: DENY
```

看着挺严，其实两个头都没挡住这件事：

| 头 | 挡什么 | 为什么不挡 SVG 脚本 |
|---|---|---|
| `nosniff` | 浏览器按声明的类型解释，不猜 | content-type 本来就是对的 `image/svg+xml`，没什么可猜 |
| `x-frame-options: DENY` | 禁止被 iframe 嵌 | 脚本是**顶层导航**执行的，不是被嵌 |

我传了一个带 `<script>document.title="SVG_RAN"</script>` 的测试文件上去，直开，标题真的变了。

攻击链接起来是这样：

```text
/api/upload-url 的门槛是 requireUser —— 任何登录用户都能上传
→ 上传拿到 /img/u/xxx.svg
→ 把链接发给管理员，诱导点开
→ 脚本在 https://exia.de5.net 这个 origin 上执行
→ 调同源接口：发文章、封 IP、读评论里的 IP，全都可以
```

会话 cookie 是 `HttpOnly` 的，偷不走。但**根本不需要偷**——脚本在同源上下文里，`fetch` 自动带上 cookie，直接就能调接口。这是存储型 XSS 的标准形态，只是入口不是文本，是文件类型。

和[渲染器那篇](/p/editor-markdown-xss)的差别值得说清：那篇防的是"文本里的标签被当标签执行"，靠转义；这里转义完全不管用，因为文件本身就是合法的 `image/svg+xml`，一个字符都不用改。**转义管文字，沙箱管文件类型**，两条路各自堵各自的洞。

## 二、修法：在出口加 CSP，桶里文件不动

实现在 `src/index.js` 的 `imageResponse()` 里，加在原有类型处理之后、`Response` 构造之前：

```js
/* SVG 是文档不是图片：直接访问这个 URL 时浏览器会执行里面的 <script>，
   而这个 URL 跟站点同源（贴进 <img> 时没事，单独打开就成了一次存储型 XSS）。
   sandbox + default-src ''none'' 把它降级成只能看：脚本不跑、外部资源不加载、
   顶层导航被禁。key 的扩展名也认一遍 —— content-type 不可信，两个判据取并集。 */
const isSvg = ct === ''image/svg+xml'' || ext === ''svg'';
if (isSvg) {
  if (ct !== ''image/svg+xml'') {
    /* key 说 svg、元数据说别的：以 key 为准。内容是矢量图时按 image/png 发出去
       会渲染失败，而按 svg 发最多是「多加了沙箱」，两种错法的代价差一个数量级。 */
    ct = ''image/svg+xml'';
  }
  headers.set(''content-type'', ct);
  headers.set(''content-security-policy'', "default-src ''none''; style-src ''unsafe-inline''; sandbox");
  headers.set(''content-disposition'', ''inline'');
}
```

三行响应头，各有分工：

| 头 | 作用 |
|---|---|
| `content-security-policy: default-src ''none''` | 掐掉所有外部资源加载——图片、脚本、样式表、字体、connect 全部禁止 |
| `style-src ''unsafe-inline''` | 放行 SVG 内部的 `<style>` 元素，否则很多矢量图的渐变和动画会失效 |
| `sandbox` | 文档失去脚本能力，顶层导航被禁——即使 CSP 被绕过，这一层还在 |
| `content-disposition: inline` | 明确"在页面里显示"，不是附件下载 |

为什么留 `style-src ''unsafe-inline''`：`default-src ''none''` 太狠，会把 SVG 内部的 `<style>` 一起掐掉。很多工具导出的矢量图把渐变、滤镜定义在内联 `<style>` 里，禁掉就变成黑白线框。放行内联样式不增加执行面——CSS 不能执行脚本，也不能发网络请求（`default-src ''none''` 还管着）。

为什么同时写 CSP 和 sandbox：纵深防御，两者关的不是同一扇门。CSP 管"能加载什么资源"，sandbox 管"能做什么动作"（脚本、导航、表单提交、弹窗）。哪天 CSP 语法写错被浏览器忽略，sandbox 还在。

## 三、三个判断，都是踩出来的

### 1. content-type 不可信，扩展名也认一遍

`const isSvg = ct === ''image/svg+xml'' || ext === ''svg''` —— 两个判据取**并集**，不是只信 content-type。

R2 对象的 `contentType` 元数据是上传时客户端声明的。声明错了、被人故意写错、或者某些 SDK 默认传 `application/octet-stream`，都会让 `ct` 不等于 `image/svg+xml`。这时候如果只看 `ct`，SVG 会带着错误的类型发出去：

- 按 `image/png` 发：浏览器按 PNG 解析 SVG 字节，渲染失败，显示裂图；
- 按 `application/octet-stream` 发：裸类型可能被浏览器嗅探成 HTML，执行面反而更大。

所以 key 的扩展名也认。两者不一致时以 key 为准：

```js
if (ct !== ''image/svg+xml'') ct = ''image/svg+xml'';
```

理由写在注释里了：**按 svg 发最多是"多加了沙箱"（渲染正常），按 png 发是渲染失败**。两种错法的代价差一个数量级，选代价小的那边。

### 2. 自家占位图也走同一条 CSP

`missingImage()` 是图片不存在时回的占位 SVG——回 404 会让 `<img>` 画成裂图图标，一篇长文里几个碎框比留白难看。这张图是本站自己写的，内容是固定的矩形加几根线，没有任何用户可控部分。

按理不需要沙箱。但实现里还是加了：

```js
''content-security-policy'': "default-src ''none''; style-src ''unsafe-inline''; sandbox",
```

理由不是"这张图危险"，是**让一条规则覆盖所有 SVG 出口**：

> 占位图内容是自己写的，但一条规则覆盖所有 SVG 出口，以后改这张图的人就不用再想一遍"这里要不要加"——策略统一比逐个推理可靠。

这是安全实现里很值钱的一个习惯：不要依赖"这段内容现在是安全的"，要依赖"不管内容是什么，出口都按同一策略处理"。人会换，图会改，规则不变。

### 3. 被拒绝的类型走另一条路，不共用

`SAFE_IMG_MIME` 白名单之外的类型不进上面的 SVG 分支，而是单独处理：

```js
headers.set(''content-type'', ''application/octet-stream'');
headers.set(''content-disposition'', ''attachment'');
headers.set(''x-img-rejected'', rejected);
headers.set(''x-content-type-options'', ''nosniff'');
headers.set(''x-img-type'', ''rejected'');
return new Response(obj.body, { headers });
```

`attachment` 让浏览器下载而不是渲染，`nosniff` 禁止嗅探，`x-img-type: rejected` 是给出口那层的信号——注释里写得很清楚："万一以后有人往 `imageResponse` 里加了能产出 HTML 的分支，出口也不会替它签名。"

这条纵深防御是后来补的。单纯降级到 `octet-stream` 已经够了，但如果将来有人加了新分支，只测了"类型合法"没测"类型安全"，就可能把 HTML 从这条路上送出去。`x-img-type` 让出口层能分辨"这是图片请求"和"这是被拒的请求"，不让它们混在一起。

## 四、实测：加固前后

同一个测试文件，加固前：

```http
Content-Type: image/svg+xml
Cache-Control: public, max-age=31536000, immutable
x-content-type-options: nosniff
x-frame-options: DENY
```

直开后 `document.title` 变成 `SVG_RAN`。

加固后：

```http
Content-Type: image/svg+xml
Content-Disposition: inline
content-security-policy: default-src ''none''; style-src ''unsafe-inline''; sandbox
x-content-type-options: nosniff
x-img-type: image/svg+xml
```

同样的文件，直开后标题不变，脚本没跑。

对照组是位图（`/img/avatar/u36541432-96`，`image/jpeg`）：没有 CSP，没有 `Content-Disposition`。位图不是文档，加这些头是噪音——**每条策略都要有它挡的东西，挡不住任何东西的头只会让响应头表变长**。

封面层还有一半：`src/cover.js` 里正文首图如果是 `.svg` 就直接弃用，退回预设图。

```js
if (/\.svg(\?|#|$)/i.test(url)) return '''';
```

这不是安全考虑，是显示考虑：208×136 的缩略图框里塞矢量图，要么糊、要么被裁得看不出是什么。一列卡片里混着清晰和糊的，比全糊还难看。安全靠出口沙箱，显示靠封面过滤，两条线互不替代。

## 五、明说的没做

[R2 那篇](/p/r2-image-pipeline)结尾列了三笔账，这里续一条更细的边界表：

| 没做的 | 现状 | 边界 |
|---|---|---|
| 上传时检查 SVG 内容 | 只看声明的 MIME，不扫文件里的 `<script>` | 出口沙箱已经让脚本跑不起来；再扫内容是重复投入。真要扫，得防 XML 实体展开和 XXE，那是另一个量级的工程 |
| 上传大小的服务端上限 | 客户端拦 12MB，头像 4MB，`/upload-url` 只验 MIME 不验大小 | 签名在 PUT 之前发出，那时还不知道文件多大。要补得把 `content-length` 写进签名头 |
| SVG 改名成 `.png` 上传 | 能存进去 | 浏览器按 png 解 + `nosniff`，执行面关着；白占配额没人管 |
| 正文大图多尺寸 | 只有封面做了 416px 缩略版 | 手机读者仍在下 1600px 原图。`srcset` 要服务端出多份，属于"知道该做还没做" |
| iframe 里的 SVG | `x-frame-options: DENY` 只挡本站页面被嵌 | SVG 文档自身的 sandbox 已经禁止被导航；不额外测第三方 embedding 场景 |

还有一条元层面的：**这个沙箱只在浏览器里成立**。如果某个阅读器把 SVG 下载下来用别的渲染器打开，CSP 头可能被忽略。本站的 RSS enclosure 和 `og:image` 都只用位图，不走这条路——那是[封面那篇](/p/rss-enclosure-cover)定的规矩，不是巧合。

## 怎么自己验一遍

```bash
# 1. 找一张站内 SVG（有就测，没有就先传一张测试图）
curl -sI ''https://exia.de5.net/img/u/xxx.svg'' | grep -iE ''content-(type|disposition)|content-security-policy|x-img-type''
# 期望：CSP 含 sandbox、content-disposition: inline、x-img-type: image/svg+xml

# 2. 位图对照组不应有 CSP
curl -sI ''https://exia.de5.net/img/avatar/u36541432-96'' | grep -i ''content-security-policy''
# 期望：无输出

# 3. 被拒类型的出口
curl -sI ''https://exia.de5.net/img/u/not-an-image.exe'' | grep -iE ''content-disposition|x-img-rejected|x-img-type''
# 期望：attachment、rejected

# 4. 本地断言：确认沙箱逻辑在源码里
grep -n "default-src ''none''; style-src ''unsafe-inline''; sandbox" src/index.js
# 期望：至少两处（用户 SVG + 自家占位图）

# 5. 全量单测
npm test
```

第 1 步的关键不是头"有没有"，是 `sandbox` 这个 token 必须出现在 CSP 里。只有 `default-src ''none''` 而缺 `sandbox` 时，脚本仍可能被内联执行——CSP 的 `script-src` 没显式设置时，`default-src` 兜底是对的，但 sandbox 提供的是另一层独立机制，两层都在才稳。

#svg #security #csp #r2
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p><a href="/p/r2-image-pipeline">R2 图片链路那篇</a>写到 SVG 时，贴了加固前后的响应头，然后跳过了实现本身——&quot;沙箱实现长什么样、为什么要同时判 content-type 和扩展名、为什么用户上传的 SVG 和自家占位图用同一条 CSP&quot;。这三件事比响应头本身更值得写，因为响应头只是结果，判断逻辑才是能抄走的东西。</p>
<p>一句话概括修法：<strong>SVG 是文档不是图片，贴进 <code>&lt;img&gt;</code> 时浏览器会沙箱化它，单独打开时不会</strong>——同一份字节，两种执行上下文。加固是在 <code>/img/</code> 出口按类型加响应头，把&quot;单独打开&quot;这个上下文也降级成&quot;只能看&quot;。桶里的文件一个字不改。</p>
<p>实现只有十几行，但里面有三个判断是踩过坑才定下来的，下面逐条拆。</p>
<h2 id="一-现象-一份合法的-svg-能在站点-origin-上跑脚本"><a class="h-anchor" href="#一-现象-一份合法的-svg-能在站点-origin-上跑脚本">#</a>一、现象：一份合法的 SVG，能在站点 origin 上跑脚本</h2>
<p><code>/img/</code> 是本站所有图片的代理出口。上传走 R2 预签名直传，读取一律走这个代理——不给直链的理由在<a href="/p/r2-image-pipeline">图片链路那篇</a>里说过，主要是缓存口径和换存储时可搬迁。</p>
<p><code>IMAGE_TYPES</code> 里留着 <code>image/svg+xml</code>，因为矢量图对技术文章有真实用处：流程图、架构图、坐标轴，放大不糊，体积还小。</p>
<p>问题在于 SVG 同时是 XML 文档。浏览器用 <code>&lt;img src=&quot;x.svg&quot;&gt;</code> 加载时，会把它当图片处理，脚本不执行；但<strong>直接访问 <code>https://exia.de5.net/img/u/xxx.svg</code></strong> 时，浏览器按文档渲染，里面的 <code>&lt;script&gt;</code> 就跑，而且 <code>location.origin</code> 是本站。</p>
<p>写这篇之前，出口的响应头是这样的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">http</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-http">HTTP/<span class="tok-n">1.1</span> <span class="tok-n">200</span> OK
Content-Type: image/svg+xml
Cache-Control: public, max-age=<span class="tok-n">31536000</span>, immutable
x-content-type-options: nosniff
x-frame-options: DENY</code></pre></div>
<p>看着挺严，其实两个头都没挡住这件事：</p>
<div class="table-wrap"><table><thead><tr><th>头</th><th>挡什么</th><th>为什么不挡 SVG 脚本</th></tr></thead><tbody><tr><td><code>nosniff</code></td><td>浏览器按声明的类型解释，不猜</td><td>content-type 本来就是对的 <code>image/svg+xml</code>，没什么可猜</td></tr><tr><td><code>x-frame-options: DENY</code></td><td>禁止被 iframe 嵌</td><td>脚本是<strong>顶层导航</strong>执行的，不是被嵌</td></tr></tbody></table></div>
<p>我传了一个带 <code>&lt;script&gt;document.title=&quot;SVG_RAN&quot;&lt;/script&gt;</code> 的测试文件上去，直开，标题真的变了。</p>
<p>攻击链接起来是这样：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">/api/upload-url 的门槛是 requireUser —— 任何登录用户都能上传
→ 上传拿到 /img/u/xxx.svg
→ 把链接发给管理员，诱导点开
→ 脚本在 https://exia.de5.net 这个 origin 上执行
→ 调同源接口：发文章、封 IP、读评论里的 IP，全都可以</code></pre></div>
<p>会话 cookie 是 <code>HttpOnly</code> 的，偷不走。但<strong>根本不需要偷</strong>——脚本在同源上下文里，<code>fetch</code> 自动带上 cookie，直接就能调接口。这是存储型 XSS 的标准形态，只是入口不是文本，是文件类型。</p>
<p>和<a href="/p/editor-markdown-xss">渲染器那篇</a>的差别值得说清：那篇防的是&quot;文本里的标签被当标签执行&quot;，靠转义；这里转义完全不管用，因为文件本身就是合法的 <code>image/svg+xml</code>，一个字符都不用改。<strong>转义管文字，沙箱管文件类型</strong>，两条路各自堵各自的洞。</p>
<h2 id="二-修法-在出口加-csp-桶里文件不动"><a class="h-anchor" href="#二-修法-在出口加-csp-桶里文件不动">#</a>二、修法：在出口加 CSP，桶里文件不动</h2>
<p>实现在 <code>src/index.js</code> 的 <code>imageResponse()</code> 里，加在原有类型处理之后、<code>Response</code> 构造之前：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* SVG 是文档不是图片：直接访问这个 URL 时浏览器会执行里面的 &lt;script&gt;，
   而这个 URL 跟站点同源（贴进 &lt;img&gt; 时没事，单独打开就成了一次存储型 XSS）。
   sandbox + default-src &#39;none&#39; 把它降级成只能看：脚本不跑、外部资源不加载、
   顶层导航被禁。key 的扩展名也认一遍 —— content-type 不可信，两个判据取并集。 */</span>
<span class="tok-k">const</span> isSvg = ct === <span class="tok-s">&#39;image/svg+xml&#39;</span> || ext === <span class="tok-s">&#39;svg&#39;</span>;
<span class="tok-k">if</span> (isSvg) {
  <span class="tok-k">if</span> (ct !== <span class="tok-s">&#39;image/svg+xml&#39;</span>) {
    <span class="tok-c">/* key 说 svg、元数据说别的：以 key 为准。内容是矢量图时按 image/png 发出去
       会渲染失败，而按 svg 发最多是「多加了沙箱」，两种错法的代价差一个数量级。 */</span>
    ct = <span class="tok-s">&#39;image/svg+xml&#39;</span>;
  }
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;content-type&#39;</span>, ct);
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;content-security-policy&#39;</span>, <span class="tok-s">&quot;default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; sandbox&quot;</span>);
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;content-disposition&#39;</span>, <span class="tok-s">&#39;inline&#39;</span>);
}</code></pre></div>
<p>三行响应头，各有分工：</p>
<div class="table-wrap"><table><thead><tr><th>头</th><th>作用</th></tr></thead><tbody><tr><td><code>content-security-policy: default-src &#39;none&#39;</code></td><td>掐掉所有外部资源加载——图片、脚本、样式表、字体、connect 全部禁止</td></tr><tr><td><code>style-src &#39;unsafe-inline&#39;</code></td><td>放行 SVG 内部的 <code>&lt;style&gt;</code> 元素，否则很多矢量图的渐变和动画会失效</td></tr><tr><td><code>sandbox</code></td><td>文档失去脚本能力，顶层导航被禁——即使 CSP 被绕过，这一层还在</td></tr><tr><td><code>content-disposition: inline</code></td><td>明确&quot;在页面里显示&quot;，不是附件下载</td></tr></tbody></table></div>
<p>为什么留 <code>style-src &#39;unsafe-inline&#39;</code>：<code>default-src &#39;none&#39;</code> 太狠，会把 SVG 内部的 <code>&lt;style&gt;</code> 一起掐掉。很多工具导出的矢量图把渐变、滤镜定义在内联 <code>&lt;style&gt;</code> 里，禁掉就变成黑白线框。放行内联样式不增加执行面——CSS 不能执行脚本，也不能发网络请求（<code>default-src &#39;none&#39;</code> 还管着）。</p>
<p>为什么同时写 CSP 和 sandbox：纵深防御，两者关的不是同一扇门。CSP 管&quot;能加载什么资源&quot;，sandbox 管&quot;能做什么动作&quot;（脚本、导航、表单提交、弹窗）。哪天 CSP 语法写错被浏览器忽略，sandbox 还在。</p>
<h2 id="三-三个判断-都是踩出来的"><a class="h-anchor" href="#三-三个判断-都是踩出来的">#</a>三、三个判断，都是踩出来的</h2>
<h3 id="1-content-type-不可信-扩展名也认一遍"><a class="h-anchor" href="#1-content-type-不可信-扩展名也认一遍">#</a>1. content-type 不可信，扩展名也认一遍</h3>
<p><code>const isSvg = ct === &#39;image/svg+xml&#39; || ext === &#39;svg&#39;</code> —— 两个判据取<strong>并集</strong>，不是只信 content-type。</p>
<p>R2 对象的 <code>contentType</code> 元数据是上传时客户端声明的。声明错了、被人故意写错、或者某些 SDK 默认传 <code>application/octet-stream</code>，都会让 <code>ct</code> 不等于 <code>image/svg+xml</code>。这时候如果只看 <code>ct</code>，SVG 会带着错误的类型发出去：</p>
<ul><li>按 <code>image/png</code> 发：浏览器按 PNG 解析 SVG 字节，渲染失败，显示裂图；</li><li>按 <code>application/octet-stream</code> 发：裸类型可能被浏览器嗅探成 HTML，执行面反而更大。</li></ul>
<p>所以 key 的扩展名也认。两者不一致时以 key 为准：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (ct !== <span class="tok-s">&#39;image/svg+xml&#39;</span>) ct = <span class="tok-s">&#39;image/svg+xml&#39;</span>;</code></pre></div>
<p>理由写在注释里了：<strong>按 svg 发最多是&quot;多加了沙箱&quot;（渲染正常），按 png 发是渲染失败</strong>。两种错法的代价差一个数量级，选代价小的那边。</p>
<h3 id="2-自家占位图也走同一条-csp"><a class="h-anchor" href="#2-自家占位图也走同一条-csp">#</a>2. 自家占位图也走同一条 CSP</h3>
<p><code>missingImage()</code> 是图片不存在时回的占位 SVG——回 404 会让 <code>&lt;img&gt;</code> 画成裂图图标，一篇长文里几个碎框比留白难看。这张图是本站自己写的，内容是固定的矩形加几根线，没有任何用户可控部分。</p>
<p>按理不需要沙箱。但实现里还是加了：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-s">&#39;content-security-policy&#39;</span>: <span class="tok-s">&quot;default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; sandbox&quot;</span>,</code></pre></div>
<p>理由不是&quot;这张图危险&quot;，是<strong>让一条规则覆盖所有 SVG 出口</strong>：</p>
<blockquote><p>占位图内容是自己写的，但一条规则覆盖所有 SVG 出口，以后改这张图的人就不用再想一遍&quot;这里要不要加&quot;——策略统一比逐个推理可靠。</p></blockquote>
<p>这是安全实现里很值钱的一个习惯：不要依赖&quot;这段内容现在是安全的&quot;，要依赖&quot;不管内容是什么，出口都按同一策略处理&quot;。人会换，图会改，规则不变。</p>
<h3 id="3-被拒绝的类型走另一条路-不共用"><a class="h-anchor" href="#3-被拒绝的类型走另一条路-不共用">#</a>3. 被拒绝的类型走另一条路，不共用</h3>
<p><code>SAFE_IMG_MIME</code> 白名单之外的类型不进上面的 SVG 分支，而是单独处理：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;content-type&#39;</span>, <span class="tok-s">&#39;application/octet-stream&#39;</span>);
headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;content-disposition&#39;</span>, <span class="tok-s">&#39;attachment&#39;</span>);
headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;x-img-rejected&#39;</span>, rejected);
headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;x-content-type-options&#39;</span>, <span class="tok-s">&#39;nosniff&#39;</span>);
headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;x-img-type&#39;</span>, <span class="tok-s">&#39;rejected&#39;</span>);
<span class="tok-k">return</span> <span class="tok-k">new</span> <span class="tok-f">Response</span>(obj.body, { headers });</code></pre></div>
<p><code>attachment</code> 让浏览器下载而不是渲染，<code>nosniff</code> 禁止嗅探，<code>x-img-type: rejected</code> 是给出口那层的信号——注释里写得很清楚：&quot;万一以后有人往 <code>imageResponse</code> 里加了能产出 HTML 的分支，出口也不会替它签名。&quot;</p>
<p>这条纵深防御是后来补的。单纯降级到 <code>octet-stream</code> 已经够了，但如果将来有人加了新分支，只测了&quot;类型合法&quot;没测&quot;类型安全&quot;，就可能把 HTML 从这条路上送出去。<code>x-img-type</code> 让出口层能分辨&quot;这是图片请求&quot;和&quot;这是被拒的请求&quot;，不让它们混在一起。</p>
<h2 id="四-实测-加固前后"><a class="h-anchor" href="#四-实测-加固前后">#</a>四、实测：加固前后</h2>
<p>同一个测试文件，加固前：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">http</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-http">Content-Type: image/svg+xml
Cache-Control: public, max-age=<span class="tok-n">31536000</span>, immutable
x-content-type-options: nosniff
x-frame-options: DENY</code></pre></div>
<p>直开后 <code>document.title</code> 变成 <code>SVG_RAN</code>。</p>
<p>加固后：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">http</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-http">Content-Type: image/svg+xml
Content-Disposition: inline
content-security-policy: default-src <span class="tok-s">&#39;none&#39;</span>; style-src <span class="tok-s">&#39;unsafe-inline&#39;</span>; sandbox
x-content-type-options: nosniff
x-img-type: image/svg+xml</code></pre></div>
<p>同样的文件，直开后标题不变，脚本没跑。</p>
<p>对照组是位图（<code>/img/avatar/u36541432-96</code>，<code>image/jpeg</code>）：没有 CSP，没有 <code>Content-Disposition</code>。位图不是文档，加这些头是噪音——<strong>每条策略都要有它挡的东西，挡不住任何东西的头只会让响应头表变长</strong>。</p>
<p>封面层还有一半：<code>src/cover.js</code> 里正文首图如果是 <code>.svg</code> 就直接弃用，退回预设图。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (/\.<span class="tok-f">svg</span>(\?|#|$)/i.<span class="tok-f">test</span>(url)) <span class="tok-k">return</span> <span class="tok-s">&#39;&#39;</span>;</code></pre></div>
<p>这不是安全考虑，是显示考虑：208×136 的缩略图框里塞矢量图，要么糊、要么被裁得看不出是什么。一列卡片里混着清晰和糊的，比全糊还难看。安全靠出口沙箱，显示靠封面过滤，两条线互不替代。</p>
<h2 id="五-明说的没做"><a class="h-anchor" href="#五-明说的没做">#</a>五、明说的没做</h2>
<p><a href="/p/r2-image-pipeline">R2 那篇</a>结尾列了三笔账，这里续一条更细的边界表：</p>
<div class="table-wrap"><table><thead><tr><th>没做的</th><th>现状</th><th>边界</th></tr></thead><tbody><tr><td>上传时检查 SVG 内容</td><td>只看声明的 MIME，不扫文件里的 <code>&lt;script&gt;</code></td><td>出口沙箱已经让脚本跑不起来；再扫内容是重复投入。真要扫，得防 XML 实体展开和 XXE，那是另一个量级的工程</td></tr><tr><td>上传大小的服务端上限</td><td>客户端拦 12MB，头像 4MB，<code>/upload-url</code> 只验 MIME 不验大小</td><td>签名在 PUT 之前发出，那时还不知道文件多大。要补得把 <code>content-length</code> 写进签名头</td></tr><tr><td>SVG 改名成 <code>.png</code> 上传</td><td>能存进去</td><td>浏览器按 png 解 + <code>nosniff</code>，执行面关着；白占配额没人管</td></tr><tr><td>正文大图多尺寸</td><td>只有封面做了 416px 缩略版</td><td>手机读者仍在下 1600px 原图。<code>srcset</code> 要服务端出多份，属于&quot;知道该做还没做&quot;</td></tr><tr><td>iframe 里的 SVG</td><td><code>x-frame-options: DENY</code> 只挡本站页面被嵌</td><td>SVG 文档自身的 sandbox 已经禁止被导航；不额外测第三方 embedding 场景</td></tr></tbody></table></div>
<p>还有一条元层面的：<strong>这个沙箱只在浏览器里成立</strong>。如果某个阅读器把 SVG 下载下来用别的渲染器打开，CSP 头可能被忽略。本站的 RSS enclosure 和 <code>og:image</code> 都只用位图，不走这条路——那是<a href="/p/rss-enclosure-cover">封面那篇</a>定的规矩，不是巧合。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 1. 找一张站内 SVG（有就测，没有就先传一张测试图）</span>
<span class="tok-k">curl</span> -sI <span class="tok-s">&#39;https://exia.de5.net/img/u/xxx.svg&#39;</span> | <span class="tok-k">grep</span> -iE <span class="tok-s">&#39;content-(type|disposition)|content-security-policy|x-img-type&#39;</span>
<span class="tok-c"># 期望：CSP 含 sandbox、content-disposition: inline、x-img-type: image/svg+xml</span>

<span class="tok-c"># 2. 位图对照组不应有 CSP</span>
<span class="tok-k">curl</span> -sI <span class="tok-s">&#39;https://exia.de5.net/img/avatar/u36541432-96&#39;</span> | <span class="tok-k">grep</span> -i <span class="tok-s">&#39;content-security-policy&#39;</span>
<span class="tok-c"># 期望：无输出</span>

<span class="tok-c"># 3. 被拒类型的出口</span>
<span class="tok-k">curl</span> -sI <span class="tok-s">&#39;https://exia.de5.net/img/u/not-an-image.exe&#39;</span> | <span class="tok-k">grep</span> -iE <span class="tok-s">&#39;content-disposition|x-img-rejected|x-img-type&#39;</span>
<span class="tok-c"># 期望：attachment、rejected</span>

<span class="tok-c"># 4. 本地断言：确认沙箱逻辑在源码里</span>
<span class="tok-k">grep</span> -n <span class="tok-s">&quot;default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; sandbox&quot;</span> src/index.js
<span class="tok-c"># 期望：至少两处（用户 SVG + 自家占位图）</span>

<span class="tok-c"># 5. 全量单测</span>
<span class="tok-k">npm</span> test</code></pre></div>
<p>第 1 步的关键不是头&quot;有没有&quot;，是 <code>sandbox</code> 这个 token 必须出现在 CSP 里。只有 <code>default-src &#39;none&#39;</code> 而缺 <code>sandbox</code> 时，脚本仍可能被内联执行——CSP 的 <code>script-src</code> 没显式设置时，<code>default-src</code> 兜底是对的，但 sandbox 提供的是另一层独立机制，两层都在才稳。</p>
<p><a class="tag-inline" href="/tag/svg">#svg</a> <a class="tag-inline" href="/tag/security">#security</a> <a class="tag-inline" href="/tag/csp">#csp</a> <a class="tag-inline" href="/tag/r2">#r2</a></p>', cover_body = '',
                 summary = '加固后的响应头只是结果，判断逻辑才是能抄走的东西。三件事：content-type 与扩展名取并集才算拒绝、用户上传的 SVG 与自家占位图走同一条 CSP、被拒类型单独出口带 x-img-type。把"为什么这么判"写清楚，响应头才不是照抄的魔法字符串。', category = 'tools',
                 published_at = '2027-06-02 01:00:00', updated_at = datetime('now')
  WHERE slug = 'svg-sandbox-implementation';

INSERT INTO tags (name) VALUES ('security') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'svg-sandbox-implementation' AND t.name = 'security';
INSERT INTO tags (name) VALUES ('r2') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'svg-sandbox-implementation' AND t.name = 'r2';
INSERT INTO tags (name) VALUES ('xss') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'svg-sandbox-implementation' AND t.name = 'xss';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('nul-placeholder-collision', '渲染器的 NUL 占位符：重复显示自己的代码块', '## 结论

[编辑器渲染器那篇](/p/editor-markdown-xss)结尾列了三个还在的缺陷，其中两个已经被修掉或降级，只剩一个还成立：**围栏代码块在块解析阶段被换成 `\u0000CB0\u0000` 这样的占位符，正文里如果能写出一个裸 NUL 加同样形状的文本，就会把 `blocks` 数组里的块再插一遍。**

我拿真实渲染器复现了：一段正文里放一个代码块，再在后面写一行 `\u0000CB0\u0000`，渲染结果里 `const a = 1;` 出现 **2 次**。危害上限是"重复显示自己的代码块"——`blocks` 数组里只有渲染器自己生成的东西，注入不了任意 HTML。浏览器 textarea 也基本拿不到裸 NUL，所以这个洞留在那里没修。

这篇写的是为什么它是缺陷、为什么危害有限、以及**什么条件下它会从"无害的怪现象"变成真问题**——那三个条件现在都不成立，但每个都可能因为一次无关改动而成立。

## 一、现象：同一段代码渲染出两份

先看复现。用本站真实渲染器（`public/md.js`，SSR 和编辑器预览引用同一份）：

```js
import { renderBody } from ''./public/md.js'';

const src = ''```js\nconst a = 1;\n```\n\n paragraphs \n\n\u0000CB0\u0000\n\n尾'';
const out = renderBody(src);
console.log((out.match(/const a = 1;/g) || []).length);
```

输出：

```text
2
```

渲染出来的 HTML 里，`<div class="code-wrap">` 出现两次，中间夹着一个 `<p> paragraphs </p>`。第二份代码块不是高亮引擎生成的，是**块解析器把正文里那行占位符当成了"第 0 个代码块的引用"，直接从 `blocks[0]` 里取出来又插了一遍**。

裸 NUL 单独嵌在一行中间（`前\u0000CB0\u0000后`）不会触发——占位符正则要求它整行独占。所以复现条件比"能输入 NUL"更窄：**得是一整行 `\u0000CB0\u0000`**。

## 二、根因：用内容里的哨兵值当内部标记

渲染器处理围栏代码块的流程分两步。第一步，把代码块从正文里抠出来，换成占位符：

```js
// public/md.js —— 块解析阶段
text = text.replace(/```([\w+#.\-]*)[ \t]*\n([\s\S]*?)```/g, (_, lang, code) => {
  // ……构造高亮后的 HTML……
  blocks.push(`<div class="code-wrap" ...>...</div>`);
  return `\n\u0000CB${blocks.length - 1}\u0000\n`;
});
```

第二步，逐行处理剩余正文，看到占位符就从 `blocks` 里取回：

```js
const cb = line.match(/^\u0000CB(\d+)\u0000$/);
if (cb) {
  flush();
  out.push(blocks[+cb[1]]);   // ← 这里不检查这一行是不是"自己放的"
  i++;
  continue;
}
```

问题就在那行注释的潜台词：**`out.push(blocks[+cb[1]])` 不检查这个占位符是不是渲染器自己放进去的**。它假设"任何长得像 `\u0000CB<n>\u0000` 的行，都是我在第一步放的"。

这个假设在正常情况下成立——用户输入的正文里不会有裸 NUL。但"正常情况"是环境给定的，不是代码保证的。一旦有别的东西能往 `text` 里塞 NUL，这个假设就破了。

这是"用内容里的哨兵值当内部标记"这类设计的通病。它把**内部状态**和**用户数据**放在同一个字符串里，靠"用户不会输入这个值"来区分。这跟 SQL 拼接靠"用户不会输入单引号"是同一种思路——只不过这里的后果轻得多。

## 三、为什么危害有限：blocks 里只有自己生成的东西

判断一个注入点危不危险，要看**能注入什么**，而不只是**能触发什么**。

这里的 `blocks` 数组只装渲染器自己生成的内容：

```js
blocks.push(
  `<div class="code-wrap" data-lang="${esc(l)}" data-lines="${lines}">` +
    `<div class="code-head">...</div>` +
    `<pre class="code-block${long ? '' has-ln'' : ''''}">${gutter}<code class="language-${esc(l)}">${body}</code></pre></div>`
);
```

`lang` 经过 `esc()`，`code` 经过 `highlight()`（它自己内部再转义）。数组里没有一处直接拼用户原文。所以即使攻击者能让占位符触发，拿到的也只是"再显示一次某段代码块"——而那段代码块的内容本来就在页面上显示过一次了。

对比一下[渲染器那篇](/p/editor-markdown-xss)里真正危险的 `#tag` bug：早期实现拿正则对整个 HTML 扫，把 `<a>` 插进 `alt="..."` 里。那次能撕开属性边界，是因为**替换动作发生在 HTML 字符串上**，而 HTML 是树不是字符串。这次只是从数组里取回一段已经构造好的字符串，没有二次解析，撕不开任何东西。

还有一道环境层面的锁：浏览器 `<textarea>` 基本拿不到裸 NUL。用户在编辑器里敲键盘，输入的是可见字符；`value` 里出现 `\u0000` 只能来自粘贴特殊内容、程序化赋值，或者某个中间层把数据污染了。本站编辑器的输入路径是 textarea + Monaco，两者都不产 NUL。

三个条件叠起来，现状是：**能触发的场景很窄，触发了也没额外收益**。这就是它留在"明说的没做"里而不修的理由。

## 四、什么条件下它会变成真问题

没修不等于永远不用修。下面三个条件，任意成立一个，这个洞的价值就变了：

| 条件 | 现在的状态 | 变了之后会怎样 |
|---|---|---|
| `blocks` 里出现用户可控内容 | 只有渲染器生成的高亮 HTML | 如果以后加了 raw HTML 块、自定义容器、或者第三方插件往 `blocks` 里 push 东西，重复插入就变成重复执行 |
| 输入路径能产生裸 NUL | textarea + Monaco 都不产 | 如果加了富文本粘贴、从 Office/网页导入、或者 API 直接接收文章正文（现在就有 `/api/posts`，但走的是同一套渲染），污染面就打开了 |
| 占位符格式被猜到 | `\u0000CB0\u0000` 是内部约定，不在文档里 | 一旦有人在文章里公开这个技巧，好奇的人会试——危害仍有限，但日志里会出现无法解释的重复块 |

第一条是最危险的。它不需要改渲染器的占位符逻辑，只要某个"看起来无关"的功能往 `blocks` 数组里塞了别的东西，这个洞就从"重复显示"升级成"重复渲染任意内容"。

写在这里是为了让未来改那段代码的人知道：`blocks` 是一个**信任边界**，不是普通的临时数组。往里 push 任何东西之前，得先想清楚"如果被重复取用两次，会怎样"。

## 五、修法（没做，但写清楚）

真要修，成本很低——在块解析开始时给占位符加一个随机前缀，只对本次渲染有效：

```js
const TOKEN = Math.random().toString(36).slice(2);   // 每次渲染不同
const PH = (n) => `\u0000${TOKEN}CB${n}\u0000`;
const PH_RE = new RegExp(`^\\u0000${TOKEN}CB(\\d+)\\u0000$`);
```

攻击者猜不到本次渲染的 `TOKEN`，正文里就无法伪造占位符。代价是每次渲染都建一个正则对象——本站文章渲染频率很低（SSR + LRU 缓存），这点开销可以忽略。

第二个方案是给占位符行加一个"已发出"的标记：解析时维护一个 Set，只有第一轮 `replace` 产生的占位符在 Set 里，取用时检查并删除。状态和字符串分离，不依赖"猜不到"。这个方案更严谨，但要多维护一份状态。

我没做，因为上面三个条件都不成立。**为一个不存在的攻击面加代码，本身就是一种负担**——多出来的正则和多出来的 Set 都要被读懂、被维护、被下一个改代码的人怀疑"这有什么用"。这与[样式表做减法那篇](/p/css-minimal-set-tradeoffs)里"明说的没做，也是一种交付"是同一个判断。

## 六、和另外两个缺陷的关系

那篇文里原本列的三个缺陷，当前状态是：

| 缺陷 | 现在 | 出处 |
|---|---|---|
| 同名标题锚点会撞 | **已修**：`seenIds` Map 去重，第二个输出 `标题a-2` | `public/md.js` 的 `const seenIds = new Map()` |
| 表格 `:--` 左对齐不认 | 仍成立，但因左对齐是 `<td>` 默认值，渲染无差别 | 语法支持不全，不影响效果 |
| NUL 占位符可伪造 | 仍成立，本文主题 | 危害上限是重复显示自己的代码块 |

第一个被修掉的原因值得记：不是为了安全，是因为长文里真的出现了同名小标题，目录跳转只会到第一个——这是**功能缺陷**触发的修复，不是安全审计。这也说明"明说的没做"不是永久清单：使用场景出现了就修，没出现就留着，比提前修所有假想问题更省。

顺带一提，那个 `seenIds` 的实现就在使用它的函数顶部，注释写的是"同名标题要各自有 id，否则第二个锚点永远指向第一个"。半年后有人看到这行，能立刻知道它为什么在——这比留一个"已修 NUL 占位符"的 commit message 有用得多。

## 七、明说的没做（这篇自己的）

| 没做的 | 现状 | 边界 |
|---|---|---|
| 27 条 XSS 探针里加一条 NUL 用例 | 没有 | 探针是"只打印不判定"的观察工具，加一条不会让断言变绿或变红。真要守，得加成 `test-md.mjs` 里的断言——但断言的是"当前无害"，未来 `blocks` 一变就得改 |
| 修占位符冲突 | 没修 | 三个触发条件都不成立。写清条件比提前写代码有用 |
| 输入层过滤 NUL | 没有 | 在 textarea / Monaco / API 三处都过滤，成本高且会改变原文。宁可在渲染器里防，但渲染器也没防 |
| 给 `blocks` 加类型约束 | 没有 | 它是纯数组，什么都能 push。真要约束得改成带标签的对象结构，改动面太大 |

还有一条元层面的：**这篇不是"漏洞披露"，是"设计债务记录"**。它之所以值得写，不是因为危害大，是因为它示范了"怎么判断一个洞要不要修"——看能注入什么、看触发条件、看未来什么变化会让它升级。这三个问题比"修没修"更值得留下来。

## 怎么自己验一遍

```bash
# 1. 复现当前缺陷（期望输出 2）
node --input-type=module -e "
import { renderBody } from ''./public/md.js'';
const src=''\`\`\`js\nconst a = 1;\n\`\`\`\n\n paragraphs \n\n\u0000CB0\u0000\n\n尾'';
const out=renderBody(src);
console.log(''代码块出现次数:'', (out.match(/const a = 1;/g)||[]).length);
"

# 2. 裸 NUL 嵌在行中不触发（期望输出 0 个 code-wrap）
node --input-type=module -e "
import { renderBody } from ''./public/md.js'';
console.log(renderBody(''前\u0000CB0\u0000后''));
"

# 3. 确认同名锚点已修
grep -n "seenIds" public/md.js
# 期望：命中 Map 定义与去重逻辑

# 4. 确认 blocks 里没有用户原文直拼
grep -n "blocks.push" public/md.js
# 期望：每处都经过 esc() 或 highlight()

# 5. 全量单测（含 27 条 XSS 探针快照）
npm test
```

第 1 步的输出是 `2`，不是 bug 报告里该有的"期望 1"——这篇记录的就是现状。等哪天它变成 `1`，说明有人修了，那时把这篇的"没做"改成"已修"，并写清触发了上面三个条件里的哪一个。

#markdown #rendering #security #debugging
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p><a href="/p/editor-markdown-xss">编辑器渲染器那篇</a>结尾列了三个还在的缺陷，其中两个已经被修掉或降级，只剩一个还成立：<strong>围栏代码块在块解析阶段被换成 <code>\u0000CB0\u0000</code> 这样的占位符，正文里如果能写出一个裸 NUL 加同样形状的文本，就会把 <code>blocks</code> 数组里的块再插一遍。</strong></p>
<p>我拿真实渲染器复现了：一段正文里放一个代码块，再在后面写一行 <code>\u0000CB0\u0000</code>，渲染结果里 <code>const a = 1;</code> 出现 <strong>2 次</strong>。危害上限是&quot;重复显示自己的代码块&quot;——<code>blocks</code> 数组里只有渲染器自己生成的东西，注入不了任意 HTML。浏览器 textarea 也基本拿不到裸 NUL，所以这个洞留在那里没修。</p>
<p>这篇写的是为什么它是缺陷、为什么危害有限、以及<strong>什么条件下它会从&quot;无害的怪现象&quot;变成真问题</strong>——那三个条件现在都不成立，但每个都可能因为一次无关改动而成立。</p>
<h2 id="一-现象-同一段代码渲染出两份"><a class="h-anchor" href="#一-现象-同一段代码渲染出两份">#</a>一、现象：同一段代码渲染出两份</h2>
<p>先看复现。用本站真实渲染器（<code>public/md.js</code>，SSR 和编辑器预览引用同一份）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">import</span> { renderBody } <span class="tok-k">from</span> <span class="tok-s">&#39;./public/md.js&#39;</span>;

<span class="tok-k">const</span> src = &#39;</code></pre></div>
<p>js\nconst a = 1;\n```\n\n paragraphs \n\n\u0000CB0\u0000\n\n尾&#39;;<br>const out = renderBody(src);<br>console.log((out.match(/const a = 1;/g) || []).length);</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">
输出：
</code></pre></div>
<p>text<br>2</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">
渲染出来的 HTML 里，`&lt;div class=&quot;code-wrap&quot;&gt;` 出现两次，中间夹着一个 `&lt;p&gt; paragraphs &lt;/p&gt;`。第二份代码块不是高亮引擎生成的，是**块解析器把正文里那行占位符当成了&quot;第 0 个代码块的引用&quot;，直接从 `blocks[0]` 里取出来又插了一遍**。

裸 NUL 单独嵌在一行中间（`前\u0000CB0\u0000后`）不会触发——占位符正则要求它整行独占。所以复现条件比&quot;能输入 NUL&quot;更窄：**得是一整行 `\u0000CB0\u0000`**。

## 二、根因：用内容里的哨兵值当内部标记

渲染器处理围栏代码块的流程分两步。第一步，把代码块从正文里抠出来，换成占位符：
</code></pre></div>
<p>js<br>// public/md.js —— 块解析阶段<br>text = text.replace(/``<code>([\w+#.\-]*)[ \t]*\n([\s\S]*?)</code>``/g, (_, lang, code) =&gt; {<br>  // ……构造高亮后的 HTML……<br>  blocks.push(<code>&lt;div class=&quot;code-wrap&quot; ...&gt;...&lt;/div&gt;</code>);<br>  return <code>\n\u0000CB${blocks.length - 1}\u0000\n</code>;<br>});</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">
第二步，逐行处理剩余正文，看到占位符就从 `blocks` 里取回：
</code></pre></div>
<p>js<br>const cb = line.match(/^\u0000CB(\d+)\u0000$/);<br>if (cb) {<br>  flush();<br>  out.push(blocks[+cb[1]]);   // ← 这里不检查这一行是不是&quot;自己放的&quot;<br>  i++;<br>  continue;<br>}</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">
问题就在那行注释的潜台词：**`out.push(blocks[+cb[1]])` 不检查这个占位符是不是渲染器自己放进去的**。它假设&quot;任何长得像 `\u0000CB&lt;n&gt;\u0000` 的行，都是我在第一步放的&quot;。

这个假设在正常情况下成立——用户输入的正文里不会有裸 NUL。但&quot;正常情况&quot;是环境给定的，不是代码保证的。一旦有别的东西能往 `text` 里塞 NUL，这个假设就破了。

这是&quot;用内容里的哨兵值当内部标记&quot;这类设计的通病。它把**内部状态**和**用户数据**放在同一个字符串里，靠&quot;用户不会输入这个值&quot;来区分。这跟 SQL 拼接靠&quot;用户不会输入单引号&quot;是同一种思路——只不过这里的后果轻得多。

## 三、为什么危害有限：blocks 里只有自己生成的东西

判断一个注入点危不危险，要看**能注入什么**，而不只是**能触发什么**。

这里的 `blocks` 数组只装渲染器自己生成的内容：
</code></pre></div>
<p>js<br>blocks.push(<br>  <code>&lt;div class=&quot;code-wrap&quot; data-lang=&quot;${esc(l)}&quot; data-lines=&quot;${lines}&quot;&gt;</code> +<br>    <code>&lt;div class=&quot;code-head&quot;&gt;...&lt;/div&gt;</code> +<br>    <code>&lt;pre class=&quot;code-block${long ? &#39; has-ln&#39; : &#39;&#39;}&quot;&gt;${gutter}&lt;code class=&quot;language-${esc(l)}&quot;&gt;${body}&lt;/code&gt;&lt;/pre&gt;&lt;/div&gt;</code><br>);</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span><span class="code-ln">27 行</span></span><button class="copy-btn">复制</button></div><pre class="code-block has-ln"><span class="gutter">1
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
24
25
26
27</span><code class="language-text">
`lang` 经过 `esc()`，`code` 经过 `highlight()`（它自己内部再转义）。数组里没有一处直接拼用户原文。所以即使攻击者能让占位符触发，拿到的也只是&quot;再显示一次某段代码块&quot;——而那段代码块的内容本来就在页面上显示过一次了。

对比一下[渲染器那篇](/p/editor-markdown-xss)里真正危险的 `#tag` bug：早期实现拿正则对整个 HTML 扫，把 `&lt;a&gt;` 插进 `alt=&quot;...&quot;` 里。那次能撕开属性边界，是因为**替换动作发生在 HTML 字符串上**，而 HTML 是树不是字符串。这次只是从数组里取回一段已经构造好的字符串，没有二次解析，撕不开任何东西。

还有一道环境层面的锁：浏览器 `&lt;textarea&gt;` 基本拿不到裸 NUL。用户在编辑器里敲键盘，输入的是可见字符；`value` 里出现 `\u0000` 只能来自粘贴特殊内容、程序化赋值，或者某个中间层把数据污染了。本站编辑器的输入路径是 textarea + Monaco，两者都不产 NUL。

三个条件叠起来，现状是：**能触发的场景很窄，触发了也没额外收益**。这就是它留在&quot;明说的没做&quot;里而不修的理由。

## 四、什么条件下它会变成真问题

没修不等于永远不用修。下面三个条件，任意成立一个，这个洞的价值就变了：

| 条件 | 现在的状态 | 变了之后会怎样 |
|---|---|---|
| `blocks` 里出现用户可控内容 | 只有渲染器生成的高亮 HTML | 如果以后加了 raw HTML 块、自定义容器、或者第三方插件往 `blocks` 里 push 东西，重复插入就变成重复执行 |
| 输入路径能产生裸 NUL | textarea + Monaco 都不产 | 如果加了富文本粘贴、从 Office/网页导入、或者 API 直接接收文章正文（现在就有 `/api/posts`，但走的是同一套渲染），污染面就打开了 |
| 占位符格式被猜到 | `\u0000CB0\u0000` 是内部约定，不在文档里 | 一旦有人在文章里公开这个技巧，好奇的人会试——危害仍有限，但日志里会出现无法解释的重复块 |

第一条是最危险的。它不需要改渲染器的占位符逻辑，只要某个&quot;看起来无关&quot;的功能往 `blocks` 数组里塞了别的东西，这个洞就从&quot;重复显示&quot;升级成&quot;重复渲染任意内容&quot;。

写在这里是为了让未来改那段代码的人知道：`blocks` 是一个**信任边界**，不是普通的临时数组。往里 push 任何东西之前，得先想清楚&quot;如果被重复取用两次，会怎样&quot;。

## 五、修法（没做，但写清楚）

真要修，成本很低——在块解析开始时给占位符加一个随机前缀，只对本次渲染有效：
</code></pre></div>
<p>js<br>const TOKEN = Math.random().toString(36).slice(2);   // 每次渲染不同<br>const PH = (n) =&gt; <code>\u0000${TOKEN}CB${n}\u0000</code>;<br>const PH_RE = new RegExp(<code>^\\u0000${TOKEN}CB(\\d+)\\u0000$</code>);</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span><span class="code-ln">34 行</span></span><button class="copy-btn">复制</button></div><pre class="code-block has-ln"><span class="gutter">1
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
24
25
26
27
28
29
30
31
32
33
34</span><code class="language-text">
攻击者猜不到本次渲染的 `TOKEN`，正文里就无法伪造占位符。代价是每次渲染都建一个正则对象——本站文章渲染频率很低（SSR + LRU 缓存），这点开销可以忽略。

第二个方案是给占位符行加一个&quot;已发出&quot;的标记：解析时维护一个 Set，只有第一轮 `replace` 产生的占位符在 Set 里，取用时检查并删除。状态和字符串分离，不依赖&quot;猜不到&quot;。这个方案更严谨，但要多维护一份状态。

我没做，因为上面三个条件都不成立。**为一个不存在的攻击面加代码，本身就是一种负担**——多出来的正则和多出来的 Set 都要被读懂、被维护、被下一个改代码的人怀疑&quot;这有什么用&quot;。这与[样式表做减法那篇](/p/css-minimal-set-tradeoffs)里&quot;明说的没做，也是一种交付&quot;是同一个判断。

## 六、和另外两个缺陷的关系

那篇文里原本列的三个缺陷，当前状态是：

| 缺陷 | 现在 | 出处 |
|---|---|---|
| 同名标题锚点会撞 | **已修**：`seenIds` Map 去重，第二个输出 `标题a-2` | `public/md.js` 的 `const seenIds = new Map()` |
| 表格 `:--` 左对齐不认 | 仍成立，但因左对齐是 `&lt;td&gt;` 默认值，渲染无差别 | 语法支持不全，不影响效果 |
| NUL 占位符可伪造 | 仍成立，本文主题 | 危害上限是重复显示自己的代码块 |

第一个被修掉的原因值得记：不是为了安全，是因为长文里真的出现了同名小标题，目录跳转只会到第一个——这是**功能缺陷**触发的修复，不是安全审计。这也说明&quot;明说的没做&quot;不是永久清单：使用场景出现了就修，没出现就留着，比提前修所有假想问题更省。

顺带一提，那个 `seenIds` 的实现就在使用它的函数顶部，注释写的是&quot;同名标题要各自有 id，否则第二个锚点永远指向第一个&quot;。半年后有人看到这行，能立刻知道它为什么在——这比留一个&quot;已修 NUL 占位符&quot;的 commit message 有用得多。

## 七、明说的没做（这篇自己的）

| 没做的 | 现状 | 边界 |
|---|---|---|
| 27 条 XSS 探针里加一条 NUL 用例 | 没有 | 探针是&quot;只打印不判定&quot;的观察工具，加一条不会让断言变绿或变红。真要守，得加成 `test-md.mjs` 里的断言——但断言的是&quot;当前无害&quot;，未来 `blocks` 一变就得改 |
| 修占位符冲突 | 没修 | 三个触发条件都不成立。写清条件比提前写代码有用 |
| 输入层过滤 NUL | 没有 | 在 textarea / Monaco / API 三处都过滤，成本高且会改变原文。宁可在渲染器里防，但渲染器也没防 |
| 给 `blocks` 加类型约束 | 没有 | 它是纯数组，什么都能 push。真要约束得改成带标签的对象结构，改动面太大 |

还有一条元层面的：**这篇不是&quot;漏洞披露&quot;，是&quot;设计债务记录&quot;**。它之所以值得写，不是因为危害大，是因为它示范了&quot;怎么判断一个洞要不要修&quot;——看能注入什么、看触发条件、看未来什么变化会让它升级。这三个问题比&quot;修没修&quot;更值得留下来。

## 怎么自己验一遍
</code></pre></div>
<p>bash</p>
<h1 id="1-复现当前缺陷-期望输出-2"><a class="h-anchor" href="#1-复现当前缺陷-期望输出-2">#</a>1. 复现当前缺陷（期望输出 2）</h1>
<p>node --input-type=module -e &quot;<br>import { renderBody } from &#39;./public/md.js&#39;;<br>const src=&#39;\<code>\</code>\<code>js\nconst a = 1;\n\</code>\<code>\</code>\n\n paragraphs \n\n\u0000CB0\u0000\n\n尾&#39;;<br>const out=renderBody(src);<br>console.log(&#39;代码块出现次数:&#39;, (out.match(/const a = 1;/g)||[]).length);<br>&quot;</p>
<h1 id="2-裸-nul-嵌在行中不触发-期望输出-0-个-code-wrap"><a class="h-anchor" href="#2-裸-nul-嵌在行中不触发-期望输出-0-个-code-wrap">#</a>2. 裸 NUL 嵌在行中不触发（期望输出 0 个 code-wrap）</h1>
<p>node --input-type=module -e &quot;<br>import { renderBody } from &#39;./public/md.js&#39;;<br>console.log(renderBody(&#39;前\u0000CB0\u0000后&#39;));<br>&quot;</p>
<h1 id="3-确认同名锚点已修"><a class="h-anchor" href="#3-确认同名锚点已修">#</a>3. 确认同名锚点已修</h1>
<p>grep -n &quot;seenIds&quot; public/md.js</p>
<h1 id="期望-命中-map-定义与去重逻辑"><a class="h-anchor" href="#期望-命中-map-定义与去重逻辑">#</a>期望：命中 Map 定义与去重逻辑</h1>
<h1 id="4-确认-blocks-里没有用户原文直拼"><a class="h-anchor" href="#4-确认-blocks-里没有用户原文直拼">#</a>4. 确认 blocks 里没有用户原文直拼</h1>
<p>grep -n &quot;blocks.push&quot; public/md.js</p>
<h1 id="期望-每处都经过-esc-或-highlight"><a class="h-anchor" href="#期望-每处都经过-esc-或-highlight">#</a>期望：每处都经过 esc() 或 highlight()</h1>
<h1 id="5-全量单测-含-27-条-xss-探针快照"><a class="h-anchor" href="#5-全量单测-含-27-条-xss-探针快照">#</a>5. 全量单测（含 27 条 XSS 探针快照）</h1>
<p>npm test<br>```</p>
<p>第 1 步的输出是 <code>2</code>，不是 bug 报告里该有的&quot;期望 1&quot;——这篇记录的就是现状。等哪天它变成 <code>1</code>，说明有人修了，那时把这篇的&quot;没做&quot;改成&quot;已修&quot;，并写清触发了上面三个条件里的哪一个。</p>
<p><a class="tag-inline" href="/tag/markdown">#markdown</a> <a class="tag-inline" href="/tag/rendering">#rendering</a> <a class="tag-inline" href="/tag/security">#security</a> <a class="tag-inline" href="/tag/debugging">#debugging</a></p>', '', 'teardown', '围栏代码块在块解析阶段被换成 \u0000CB0\u0000 占位符，正文里若能写出裸 NUL 加同形状文本，就会把 blocks 数组里的块再插一遍。真实复现：一段代码块+一行占位符 → 出现 2 次。讲危害上限、三个升级条件，以及同名锚点已修的对照。',
        '', 0, 0, 0, 1, '2027-06-09 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '渲染器的 NUL 占位符：重复显示自己的代码块', content = '## 结论

[编辑器渲染器那篇](/p/editor-markdown-xss)结尾列了三个还在的缺陷，其中两个已经被修掉或降级，只剩一个还成立：**围栏代码块在块解析阶段被换成 `\u0000CB0\u0000` 这样的占位符，正文里如果能写出一个裸 NUL 加同样形状的文本，就会把 `blocks` 数组里的块再插一遍。**

我拿真实渲染器复现了：一段正文里放一个代码块，再在后面写一行 `\u0000CB0\u0000`，渲染结果里 `const a = 1;` 出现 **2 次**。危害上限是"重复显示自己的代码块"——`blocks` 数组里只有渲染器自己生成的东西，注入不了任意 HTML。浏览器 textarea 也基本拿不到裸 NUL，所以这个洞留在那里没修。

这篇写的是为什么它是缺陷、为什么危害有限、以及**什么条件下它会从"无害的怪现象"变成真问题**——那三个条件现在都不成立，但每个都可能因为一次无关改动而成立。

## 一、现象：同一段代码渲染出两份

先看复现。用本站真实渲染器（`public/md.js`，SSR 和编辑器预览引用同一份）：

```js
import { renderBody } from ''./public/md.js'';

const src = ''```js\nconst a = 1;\n```\n\n paragraphs \n\n\u0000CB0\u0000\n\n尾'';
const out = renderBody(src);
console.log((out.match(/const a = 1;/g) || []).length);
```

输出：

```text
2
```

渲染出来的 HTML 里，`<div class="code-wrap">` 出现两次，中间夹着一个 `<p> paragraphs </p>`。第二份代码块不是高亮引擎生成的，是**块解析器把正文里那行占位符当成了"第 0 个代码块的引用"，直接从 `blocks[0]` 里取出来又插了一遍**。

裸 NUL 单独嵌在一行中间（`前\u0000CB0\u0000后`）不会触发——占位符正则要求它整行独占。所以复现条件比"能输入 NUL"更窄：**得是一整行 `\u0000CB0\u0000`**。

## 二、根因：用内容里的哨兵值当内部标记

渲染器处理围栏代码块的流程分两步。第一步，把代码块从正文里抠出来，换成占位符：

```js
// public/md.js —— 块解析阶段
text = text.replace(/```([\w+#.\-]*)[ \t]*\n([\s\S]*?)```/g, (_, lang, code) => {
  // ……构造高亮后的 HTML……
  blocks.push(`<div class="code-wrap" ...>...</div>`);
  return `\n\u0000CB${blocks.length - 1}\u0000\n`;
});
```

第二步，逐行处理剩余正文，看到占位符就从 `blocks` 里取回：

```js
const cb = line.match(/^\u0000CB(\d+)\u0000$/);
if (cb) {
  flush();
  out.push(blocks[+cb[1]]);   // ← 这里不检查这一行是不是"自己放的"
  i++;
  continue;
}
```

问题就在那行注释的潜台词：**`out.push(blocks[+cb[1]])` 不检查这个占位符是不是渲染器自己放进去的**。它假设"任何长得像 `\u0000CB<n>\u0000` 的行，都是我在第一步放的"。

这个假设在正常情况下成立——用户输入的正文里不会有裸 NUL。但"正常情况"是环境给定的，不是代码保证的。一旦有别的东西能往 `text` 里塞 NUL，这个假设就破了。

这是"用内容里的哨兵值当内部标记"这类设计的通病。它把**内部状态**和**用户数据**放在同一个字符串里，靠"用户不会输入这个值"来区分。这跟 SQL 拼接靠"用户不会输入单引号"是同一种思路——只不过这里的后果轻得多。

## 三、为什么危害有限：blocks 里只有自己生成的东西

判断一个注入点危不危险，要看**能注入什么**，而不只是**能触发什么**。

这里的 `blocks` 数组只装渲染器自己生成的内容：

```js
blocks.push(
  `<div class="code-wrap" data-lang="${esc(l)}" data-lines="${lines}">` +
    `<div class="code-head">...</div>` +
    `<pre class="code-block${long ? '' has-ln'' : ''''}">${gutter}<code class="language-${esc(l)}">${body}</code></pre></div>`
);
```

`lang` 经过 `esc()`，`code` 经过 `highlight()`（它自己内部再转义）。数组里没有一处直接拼用户原文。所以即使攻击者能让占位符触发，拿到的也只是"再显示一次某段代码块"——而那段代码块的内容本来就在页面上显示过一次了。

对比一下[渲染器那篇](/p/editor-markdown-xss)里真正危险的 `#tag` bug：早期实现拿正则对整个 HTML 扫，把 `<a>` 插进 `alt="..."` 里。那次能撕开属性边界，是因为**替换动作发生在 HTML 字符串上**，而 HTML 是树不是字符串。这次只是从数组里取回一段已经构造好的字符串，没有二次解析，撕不开任何东西。

还有一道环境层面的锁：浏览器 `<textarea>` 基本拿不到裸 NUL。用户在编辑器里敲键盘，输入的是可见字符；`value` 里出现 `\u0000` 只能来自粘贴特殊内容、程序化赋值，或者某个中间层把数据污染了。本站编辑器的输入路径是 textarea + Monaco，两者都不产 NUL。

三个条件叠起来，现状是：**能触发的场景很窄，触发了也没额外收益**。这就是它留在"明说的没做"里而不修的理由。

## 四、什么条件下它会变成真问题

没修不等于永远不用修。下面三个条件，任意成立一个，这个洞的价值就变了：

| 条件 | 现在的状态 | 变了之后会怎样 |
|---|---|---|
| `blocks` 里出现用户可控内容 | 只有渲染器生成的高亮 HTML | 如果以后加了 raw HTML 块、自定义容器、或者第三方插件往 `blocks` 里 push 东西，重复插入就变成重复执行 |
| 输入路径能产生裸 NUL | textarea + Monaco 都不产 | 如果加了富文本粘贴、从 Office/网页导入、或者 API 直接接收文章正文（现在就有 `/api/posts`，但走的是同一套渲染），污染面就打开了 |
| 占位符格式被猜到 | `\u0000CB0\u0000` 是内部约定，不在文档里 | 一旦有人在文章里公开这个技巧，好奇的人会试——危害仍有限，但日志里会出现无法解释的重复块 |

第一条是最危险的。它不需要改渲染器的占位符逻辑，只要某个"看起来无关"的功能往 `blocks` 数组里塞了别的东西，这个洞就从"重复显示"升级成"重复渲染任意内容"。

写在这里是为了让未来改那段代码的人知道：`blocks` 是一个**信任边界**，不是普通的临时数组。往里 push 任何东西之前，得先想清楚"如果被重复取用两次，会怎样"。

## 五、修法（没做，但写清楚）

真要修，成本很低——在块解析开始时给占位符加一个随机前缀，只对本次渲染有效：

```js
const TOKEN = Math.random().toString(36).slice(2);   // 每次渲染不同
const PH = (n) => `\u0000${TOKEN}CB${n}\u0000`;
const PH_RE = new RegExp(`^\\u0000${TOKEN}CB(\\d+)\\u0000$`);
```

攻击者猜不到本次渲染的 `TOKEN`，正文里就无法伪造占位符。代价是每次渲染都建一个正则对象——本站文章渲染频率很低（SSR + LRU 缓存），这点开销可以忽略。

第二个方案是给占位符行加一个"已发出"的标记：解析时维护一个 Set，只有第一轮 `replace` 产生的占位符在 Set 里，取用时检查并删除。状态和字符串分离，不依赖"猜不到"。这个方案更严谨，但要多维护一份状态。

我没做，因为上面三个条件都不成立。**为一个不存在的攻击面加代码，本身就是一种负担**——多出来的正则和多出来的 Set 都要被读懂、被维护、被下一个改代码的人怀疑"这有什么用"。这与[样式表做减法那篇](/p/css-minimal-set-tradeoffs)里"明说的没做，也是一种交付"是同一个判断。

## 六、和另外两个缺陷的关系

那篇文里原本列的三个缺陷，当前状态是：

| 缺陷 | 现在 | 出处 |
|---|---|---|
| 同名标题锚点会撞 | **已修**：`seenIds` Map 去重，第二个输出 `标题a-2` | `public/md.js` 的 `const seenIds = new Map()` |
| 表格 `:--` 左对齐不认 | 仍成立，但因左对齐是 `<td>` 默认值，渲染无差别 | 语法支持不全，不影响效果 |
| NUL 占位符可伪造 | 仍成立，本文主题 | 危害上限是重复显示自己的代码块 |

第一个被修掉的原因值得记：不是为了安全，是因为长文里真的出现了同名小标题，目录跳转只会到第一个——这是**功能缺陷**触发的修复，不是安全审计。这也说明"明说的没做"不是永久清单：使用场景出现了就修，没出现就留着，比提前修所有假想问题更省。

顺带一提，那个 `seenIds` 的实现就在使用它的函数顶部，注释写的是"同名标题要各自有 id，否则第二个锚点永远指向第一个"。半年后有人看到这行，能立刻知道它为什么在——这比留一个"已修 NUL 占位符"的 commit message 有用得多。

## 七、明说的没做（这篇自己的）

| 没做的 | 现状 | 边界 |
|---|---|---|
| 27 条 XSS 探针里加一条 NUL 用例 | 没有 | 探针是"只打印不判定"的观察工具，加一条不会让断言变绿或变红。真要守，得加成 `test-md.mjs` 里的断言——但断言的是"当前无害"，未来 `blocks` 一变就得改 |
| 修占位符冲突 | 没修 | 三个触发条件都不成立。写清条件比提前写代码有用 |
| 输入层过滤 NUL | 没有 | 在 textarea / Monaco / API 三处都过滤，成本高且会改变原文。宁可在渲染器里防，但渲染器也没防 |
| 给 `blocks` 加类型约束 | 没有 | 它是纯数组，什么都能 push。真要约束得改成带标签的对象结构，改动面太大 |

还有一条元层面的：**这篇不是"漏洞披露"，是"设计债务记录"**。它之所以值得写，不是因为危害大，是因为它示范了"怎么判断一个洞要不要修"——看能注入什么、看触发条件、看未来什么变化会让它升级。这三个问题比"修没修"更值得留下来。

## 怎么自己验一遍

```bash
# 1. 复现当前缺陷（期望输出 2）
node --input-type=module -e "
import { renderBody } from ''./public/md.js'';
const src=''\`\`\`js\nconst a = 1;\n\`\`\`\n\n paragraphs \n\n\u0000CB0\u0000\n\n尾'';
const out=renderBody(src);
console.log(''代码块出现次数:'', (out.match(/const a = 1;/g)||[]).length);
"

# 2. 裸 NUL 嵌在行中不触发（期望输出 0 个 code-wrap）
node --input-type=module -e "
import { renderBody } from ''./public/md.js'';
console.log(renderBody(''前\u0000CB0\u0000后''));
"

# 3. 确认同名锚点已修
grep -n "seenIds" public/md.js
# 期望：命中 Map 定义与去重逻辑

# 4. 确认 blocks 里没有用户原文直拼
grep -n "blocks.push" public/md.js
# 期望：每处都经过 esc() 或 highlight()

# 5. 全量单测（含 27 条 XSS 探针快照）
npm test
```

第 1 步的输出是 `2`，不是 bug 报告里该有的"期望 1"——这篇记录的就是现状。等哪天它变成 `1`，说明有人修了，那时把这篇的"没做"改成"已修"，并写清触发了上面三个条件里的哪一个。

#markdown #rendering #security #debugging
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p><a href="/p/editor-markdown-xss">编辑器渲染器那篇</a>结尾列了三个还在的缺陷，其中两个已经被修掉或降级，只剩一个还成立：<strong>围栏代码块在块解析阶段被换成 <code>\u0000CB0\u0000</code> 这样的占位符，正文里如果能写出一个裸 NUL 加同样形状的文本，就会把 <code>blocks</code> 数组里的块再插一遍。</strong></p>
<p>我拿真实渲染器复现了：一段正文里放一个代码块，再在后面写一行 <code>\u0000CB0\u0000</code>，渲染结果里 <code>const a = 1;</code> 出现 <strong>2 次</strong>。危害上限是&quot;重复显示自己的代码块&quot;——<code>blocks</code> 数组里只有渲染器自己生成的东西，注入不了任意 HTML。浏览器 textarea 也基本拿不到裸 NUL，所以这个洞留在那里没修。</p>
<p>这篇写的是为什么它是缺陷、为什么危害有限、以及<strong>什么条件下它会从&quot;无害的怪现象&quot;变成真问题</strong>——那三个条件现在都不成立，但每个都可能因为一次无关改动而成立。</p>
<h2 id="一-现象-同一段代码渲染出两份"><a class="h-anchor" href="#一-现象-同一段代码渲染出两份">#</a>一、现象：同一段代码渲染出两份</h2>
<p>先看复现。用本站真实渲染器（<code>public/md.js</code>，SSR 和编辑器预览引用同一份）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">import</span> { renderBody } <span class="tok-k">from</span> <span class="tok-s">&#39;./public/md.js&#39;</span>;

<span class="tok-k">const</span> src = &#39;</code></pre></div>
<p>js\nconst a = 1;\n```\n\n paragraphs \n\n\u0000CB0\u0000\n\n尾&#39;;<br>const out = renderBody(src);<br>console.log((out.match(/const a = 1;/g) || []).length);</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">
输出：
</code></pre></div>
<p>text<br>2</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">
渲染出来的 HTML 里，`&lt;div class=&quot;code-wrap&quot;&gt;` 出现两次，中间夹着一个 `&lt;p&gt; paragraphs &lt;/p&gt;`。第二份代码块不是高亮引擎生成的，是**块解析器把正文里那行占位符当成了&quot;第 0 个代码块的引用&quot;，直接从 `blocks[0]` 里取出来又插了一遍**。

裸 NUL 单独嵌在一行中间（`前\u0000CB0\u0000后`）不会触发——占位符正则要求它整行独占。所以复现条件比&quot;能输入 NUL&quot;更窄：**得是一整行 `\u0000CB0\u0000`**。

## 二、根因：用内容里的哨兵值当内部标记

渲染器处理围栏代码块的流程分两步。第一步，把代码块从正文里抠出来，换成占位符：
</code></pre></div>
<p>js<br>// public/md.js —— 块解析阶段<br>text = text.replace(/``<code>([\w+#.\-]*)[ \t]*\n([\s\S]*?)</code>``/g, (_, lang, code) =&gt; {<br>  // ……构造高亮后的 HTML……<br>  blocks.push(<code>&lt;div class=&quot;code-wrap&quot; ...&gt;...&lt;/div&gt;</code>);<br>  return <code>\n\u0000CB${blocks.length - 1}\u0000\n</code>;<br>});</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">
第二步，逐行处理剩余正文，看到占位符就从 `blocks` 里取回：
</code></pre></div>
<p>js<br>const cb = line.match(/^\u0000CB(\d+)\u0000$/);<br>if (cb) {<br>  flush();<br>  out.push(blocks[+cb[1]]);   // ← 这里不检查这一行是不是&quot;自己放的&quot;<br>  i++;<br>  continue;<br>}</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">
问题就在那行注释的潜台词：**`out.push(blocks[+cb[1]])` 不检查这个占位符是不是渲染器自己放进去的**。它假设&quot;任何长得像 `\u0000CB&lt;n&gt;\u0000` 的行，都是我在第一步放的&quot;。

这个假设在正常情况下成立——用户输入的正文里不会有裸 NUL。但&quot;正常情况&quot;是环境给定的，不是代码保证的。一旦有别的东西能往 `text` 里塞 NUL，这个假设就破了。

这是&quot;用内容里的哨兵值当内部标记&quot;这类设计的通病。它把**内部状态**和**用户数据**放在同一个字符串里，靠&quot;用户不会输入这个值&quot;来区分。这跟 SQL 拼接靠&quot;用户不会输入单引号&quot;是同一种思路——只不过这里的后果轻得多。

## 三、为什么危害有限：blocks 里只有自己生成的东西

判断一个注入点危不危险，要看**能注入什么**，而不只是**能触发什么**。

这里的 `blocks` 数组只装渲染器自己生成的内容：
</code></pre></div>
<p>js<br>blocks.push(<br>  <code>&lt;div class=&quot;code-wrap&quot; data-lang=&quot;${esc(l)}&quot; data-lines=&quot;${lines}&quot;&gt;</code> +<br>    <code>&lt;div class=&quot;code-head&quot;&gt;...&lt;/div&gt;</code> +<br>    <code>&lt;pre class=&quot;code-block${long ? &#39; has-ln&#39; : &#39;&#39;}&quot;&gt;${gutter}&lt;code class=&quot;language-${esc(l)}&quot;&gt;${body}&lt;/code&gt;&lt;/pre&gt;&lt;/div&gt;</code><br>);</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span><span class="code-ln">27 行</span></span><button class="copy-btn">复制</button></div><pre class="code-block has-ln"><span class="gutter">1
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
24
25
26
27</span><code class="language-text">
`lang` 经过 `esc()`，`code` 经过 `highlight()`（它自己内部再转义）。数组里没有一处直接拼用户原文。所以即使攻击者能让占位符触发，拿到的也只是&quot;再显示一次某段代码块&quot;——而那段代码块的内容本来就在页面上显示过一次了。

对比一下[渲染器那篇](/p/editor-markdown-xss)里真正危险的 `#tag` bug：早期实现拿正则对整个 HTML 扫，把 `&lt;a&gt;` 插进 `alt=&quot;...&quot;` 里。那次能撕开属性边界，是因为**替换动作发生在 HTML 字符串上**，而 HTML 是树不是字符串。这次只是从数组里取回一段已经构造好的字符串，没有二次解析，撕不开任何东西。

还有一道环境层面的锁：浏览器 `&lt;textarea&gt;` 基本拿不到裸 NUL。用户在编辑器里敲键盘，输入的是可见字符；`value` 里出现 `\u0000` 只能来自粘贴特殊内容、程序化赋值，或者某个中间层把数据污染了。本站编辑器的输入路径是 textarea + Monaco，两者都不产 NUL。

三个条件叠起来，现状是：**能触发的场景很窄，触发了也没额外收益**。这就是它留在&quot;明说的没做&quot;里而不修的理由。

## 四、什么条件下它会变成真问题

没修不等于永远不用修。下面三个条件，任意成立一个，这个洞的价值就变了：

| 条件 | 现在的状态 | 变了之后会怎样 |
|---|---|---|
| `blocks` 里出现用户可控内容 | 只有渲染器生成的高亮 HTML | 如果以后加了 raw HTML 块、自定义容器、或者第三方插件往 `blocks` 里 push 东西，重复插入就变成重复执行 |
| 输入路径能产生裸 NUL | textarea + Monaco 都不产 | 如果加了富文本粘贴、从 Office/网页导入、或者 API 直接接收文章正文（现在就有 `/api/posts`，但走的是同一套渲染），污染面就打开了 |
| 占位符格式被猜到 | `\u0000CB0\u0000` 是内部约定，不在文档里 | 一旦有人在文章里公开这个技巧，好奇的人会试——危害仍有限，但日志里会出现无法解释的重复块 |

第一条是最危险的。它不需要改渲染器的占位符逻辑，只要某个&quot;看起来无关&quot;的功能往 `blocks` 数组里塞了别的东西，这个洞就从&quot;重复显示&quot;升级成&quot;重复渲染任意内容&quot;。

写在这里是为了让未来改那段代码的人知道：`blocks` 是一个**信任边界**，不是普通的临时数组。往里 push 任何东西之前，得先想清楚&quot;如果被重复取用两次，会怎样&quot;。

## 五、修法（没做，但写清楚）

真要修，成本很低——在块解析开始时给占位符加一个随机前缀，只对本次渲染有效：
</code></pre></div>
<p>js<br>const TOKEN = Math.random().toString(36).slice(2);   // 每次渲染不同<br>const PH = (n) =&gt; <code>\u0000${TOKEN}CB${n}\u0000</code>;<br>const PH_RE = new RegExp(<code>^\\u0000${TOKEN}CB(\\d+)\\u0000$</code>);</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span><span class="code-ln">34 行</span></span><button class="copy-btn">复制</button></div><pre class="code-block has-ln"><span class="gutter">1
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
24
25
26
27
28
29
30
31
32
33
34</span><code class="language-text">
攻击者猜不到本次渲染的 `TOKEN`，正文里就无法伪造占位符。代价是每次渲染都建一个正则对象——本站文章渲染频率很低（SSR + LRU 缓存），这点开销可以忽略。

第二个方案是给占位符行加一个&quot;已发出&quot;的标记：解析时维护一个 Set，只有第一轮 `replace` 产生的占位符在 Set 里，取用时检查并删除。状态和字符串分离，不依赖&quot;猜不到&quot;。这个方案更严谨，但要多维护一份状态。

我没做，因为上面三个条件都不成立。**为一个不存在的攻击面加代码，本身就是一种负担**——多出来的正则和多出来的 Set 都要被读懂、被维护、被下一个改代码的人怀疑&quot;这有什么用&quot;。这与[样式表做减法那篇](/p/css-minimal-set-tradeoffs)里&quot;明说的没做，也是一种交付&quot;是同一个判断。

## 六、和另外两个缺陷的关系

那篇文里原本列的三个缺陷，当前状态是：

| 缺陷 | 现在 | 出处 |
|---|---|---|
| 同名标题锚点会撞 | **已修**：`seenIds` Map 去重，第二个输出 `标题a-2` | `public/md.js` 的 `const seenIds = new Map()` |
| 表格 `:--` 左对齐不认 | 仍成立，但因左对齐是 `&lt;td&gt;` 默认值，渲染无差别 | 语法支持不全，不影响效果 |
| NUL 占位符可伪造 | 仍成立，本文主题 | 危害上限是重复显示自己的代码块 |

第一个被修掉的原因值得记：不是为了安全，是因为长文里真的出现了同名小标题，目录跳转只会到第一个——这是**功能缺陷**触发的修复，不是安全审计。这也说明&quot;明说的没做&quot;不是永久清单：使用场景出现了就修，没出现就留着，比提前修所有假想问题更省。

顺带一提，那个 `seenIds` 的实现就在使用它的函数顶部，注释写的是&quot;同名标题要各自有 id，否则第二个锚点永远指向第一个&quot;。半年后有人看到这行，能立刻知道它为什么在——这比留一个&quot;已修 NUL 占位符&quot;的 commit message 有用得多。

## 七、明说的没做（这篇自己的）

| 没做的 | 现状 | 边界 |
|---|---|---|
| 27 条 XSS 探针里加一条 NUL 用例 | 没有 | 探针是&quot;只打印不判定&quot;的观察工具，加一条不会让断言变绿或变红。真要守，得加成 `test-md.mjs` 里的断言——但断言的是&quot;当前无害&quot;，未来 `blocks` 一变就得改 |
| 修占位符冲突 | 没修 | 三个触发条件都不成立。写清条件比提前写代码有用 |
| 输入层过滤 NUL | 没有 | 在 textarea / Monaco / API 三处都过滤，成本高且会改变原文。宁可在渲染器里防，但渲染器也没防 |
| 给 `blocks` 加类型约束 | 没有 | 它是纯数组，什么都能 push。真要约束得改成带标签的对象结构，改动面太大 |

还有一条元层面的：**这篇不是&quot;漏洞披露&quot;，是&quot;设计债务记录&quot;**。它之所以值得写，不是因为危害大，是因为它示范了&quot;怎么判断一个洞要不要修&quot;——看能注入什么、看触发条件、看未来什么变化会让它升级。这三个问题比&quot;修没修&quot;更值得留下来。

## 怎么自己验一遍
</code></pre></div>
<p>bash</p>
<h1 id="1-复现当前缺陷-期望输出-2"><a class="h-anchor" href="#1-复现当前缺陷-期望输出-2">#</a>1. 复现当前缺陷（期望输出 2）</h1>
<p>node --input-type=module -e &quot;<br>import { renderBody } from &#39;./public/md.js&#39;;<br>const src=&#39;\<code>\</code>\<code>js\nconst a = 1;\n\</code>\<code>\</code>\n\n paragraphs \n\n\u0000CB0\u0000\n\n尾&#39;;<br>const out=renderBody(src);<br>console.log(&#39;代码块出现次数:&#39;, (out.match(/const a = 1;/g)||[]).length);<br>&quot;</p>
<h1 id="2-裸-nul-嵌在行中不触发-期望输出-0-个-code-wrap"><a class="h-anchor" href="#2-裸-nul-嵌在行中不触发-期望输出-0-个-code-wrap">#</a>2. 裸 NUL 嵌在行中不触发（期望输出 0 个 code-wrap）</h1>
<p>node --input-type=module -e &quot;<br>import { renderBody } from &#39;./public/md.js&#39;;<br>console.log(renderBody(&#39;前\u0000CB0\u0000后&#39;));<br>&quot;</p>
<h1 id="3-确认同名锚点已修"><a class="h-anchor" href="#3-确认同名锚点已修">#</a>3. 确认同名锚点已修</h1>
<p>grep -n &quot;seenIds&quot; public/md.js</p>
<h1 id="期望-命中-map-定义与去重逻辑"><a class="h-anchor" href="#期望-命中-map-定义与去重逻辑">#</a>期望：命中 Map 定义与去重逻辑</h1>
<h1 id="4-确认-blocks-里没有用户原文直拼"><a class="h-anchor" href="#4-确认-blocks-里没有用户原文直拼">#</a>4. 确认 blocks 里没有用户原文直拼</h1>
<p>grep -n &quot;blocks.push&quot; public/md.js</p>
<h1 id="期望-每处都经过-esc-或-highlight"><a class="h-anchor" href="#期望-每处都经过-esc-或-highlight">#</a>期望：每处都经过 esc() 或 highlight()</h1>
<h1 id="5-全量单测-含-27-条-xss-探针快照"><a class="h-anchor" href="#5-全量单测-含-27-条-xss-探针快照">#</a>5. 全量单测（含 27 条 XSS 探针快照）</h1>
<p>npm test<br>```</p>
<p>第 1 步的输出是 <code>2</code>，不是 bug 报告里该有的&quot;期望 1&quot;——这篇记录的就是现状。等哪天它变成 <code>1</code>，说明有人修了，那时把这篇的&quot;没做&quot;改成&quot;已修&quot;，并写清触发了上面三个条件里的哪一个。</p>
<p><a class="tag-inline" href="/tag/markdown">#markdown</a> <a class="tag-inline" href="/tag/rendering">#rendering</a> <a class="tag-inline" href="/tag/security">#security</a> <a class="tag-inline" href="/tag/debugging">#debugging</a></p>', cover_body = '',
                 summary = '围栏代码块在块解析阶段被换成 \u0000CB0\u0000 占位符，正文里若能写出裸 NUL 加同形状文本，就会把 blocks 数组里的块再插一遍。真实复现：一段代码块+一行占位符 → 出现 2 次。讲危害上限、三个升级条件，以及同名锚点已修的对照。', category = 'teardown',
                 published_at = '2027-06-09 01:00:00', updated_at = datetime('now')
  WHERE slug = 'nul-placeholder-collision';

INSERT INTO tags (name) VALUES ('security') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'nul-placeholder-collision' AND t.name = 'security';
INSERT INTO tags (name) VALUES ('markdown') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'nul-placeholder-collision' AND t.name = 'markdown';
INSERT INTO tags (name) VALUES ('xss') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'nul-placeholder-collision' AND t.name = 'xss';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('independent-worker-ab', '一次迁移：把旧提交部署成独立 Worker 做对照', '## 结论

[Worker 渲染从 549ms 到 96ms 那篇](/p/worker-render-549-to-96)里有一节讲"怎么做出一个可信的对照"，当时只写了四步操作和一张结果表。这次单独成篇，因为那四步里藏着一套可以搬到任何 A/B 上的方法——**把旧版本部署成独立 Worker，绑同一个 D1、同一份静态资源，两个 tail 同时抓，请求交替发**。

不用这套方法，你拿到的"优化前 vs 优化后"数字基本不可信：中间隔着三天、几次 CF 侧变更、几十次部署、你的线路在早晚高峰的抖动。任何一项都足以吃掉你想证明的那 96ms。

这套方法的核心不是技术难度——`git worktree` 加一个改了名字的 `wrangler.jsonc` 而已——是**三个约束同时成立**：同一份数据、同一段时间、同一条线路。少一个，对照就退化成"两个不同实验的结果互相背书"，而那正是我写那篇时要拆穿的东西。

## 一、现象：改之前的数字，没法跟改之后比

11-09 部署完，我抓到的第一条 `Server-Timing` 是 `cfWorker;dur=549`，同一版本另一个页面 752。那天我很自然地把它记成"渲染耗时 549ms"。

11-12 改完并发，同样栏目页 `/cat/tools` 变成 84 到 96。看起来是省了 450ms。

但把这两组数字放在一起说"我优化掉了 450ms"，是有问题的：

| 干扰变量 | 具体是什么 | 能造成多大偏差 |
|---|---|---|
| 冷启动 | 549 是部署后第一发，isolate 还没热 | ~370ms |
| 时间漂移 | 三天里 CF 边缘负载、我这条线路都在变 | 几十 ms |
| 部署叠加 | 中间几十次部署，不止改了并发 | 无法单独归因 |
| 缓存状态 | 第一次是 MISS，后面可能命中了 LRU | 84 → 4ms 的量级 |

最要命的是第一条。同一个版本预热之后再测，549 掉到 180——**369ms 是平台的冷启动，不是代码**。如果我拿 549 和 84 直接比，等于把冷启动的钱算进了并发改造的功劳里。

所以第一步不是部署旧版本，是**先把尺子校准**：把 549 拆成冷启动、排队、渲染三块钱。

| 测量 | 数字 | 归因 |
|---|---|---|
| 部署后第一发（冷 isolate + 串行查询） | 549ms | 冷启动 ~370 + 排队 ~96 + 渲染十几毫秒 |
| 同版本，预热之后（串行查询） | 180ms | 全是排队 |
| 改动之后（并发查询） | 84ms | 1 次往返 + 5ms CPU |
| 缓存命中 | 4ms | 不进 Worker |

真正可以靠写代码省掉的是中间那 96ms。冷启动那块，改代码省不掉——**这是"别在冷启动时判断性能"的另一种说法**。

## 二、根因： A/B 里最贵的是"同一段时间"

校准完尺子，新问题来了：怎么证明"串行 180、并发 84"不是时间漂移？

常见的做法是先记下改之前的数，改完再测一次。这在性能实验里几乎总是错的——你不知道中间发生了什么。CF 边缘的负载、机房到 D1 的链路、你家的 Wi-Fi、甚至浏览器版本更新，都会动。

要消除时间漂移，只有一个办法：**让两个版本在同一时刻接受测试**。

我用的办法是把旧版本部署成独立 Worker。

### 第一步：worktree 检出父提交

```bash
git worktree add /tmp/blog-old 8e29df2
```

`8e29df2` 是并发改造的父提交——代码停在"还没并行"的那一刻。用 `worktree` 而不是 `git checkout`，是因为工作区里还在跑新版，我不想切来切去；worktree 给你一个独立的目录，两份代码同时存在。

这里有个容易踩的坑：**父提交要选对**。并发改造可能横跨好几个 commit（改 index.js、改 api.js、改测试），父提交必须是"第一个改动之前"的那个点。选早了，对照的是更早的版本；选晚了，部分改动已经混进去，`−96ms` 会被稀释。

### 第二步：复制配置，只改名字和触发器

```bash
cp wrangler.jsonc /tmp/blog-old/wrangler.perfold.jsonc
# 只改两处：
#   name: exia-blog → exia-blog-perf-old
#   删掉 triggers（别让两个 Worker 都去跑友链巡检）
```

两处改动，都有明确理由：

- **改 name**：Worker 名字是全局唯一的，不改会覆盖线上版本。这是最直接的"别把实验搞成事故"。
- **删 triggers**：原来的配置里有 cron 触发器，友链巡检每 20 分钟跑一轮。两个 Worker 都挂着，就会对同一批友链发两倍的探测请求——既污染数据，又可能对别人的站点造成骚扰。**对照实验的副作用也要对照**。

其他一切保持原样：同一个 D1 binding、同一份 R2、同一套静态资源。

### 第三步：部署

```bash
wrangler deploy -c wrangler.perfold.jsonc
```

线上流量一点不受影响——`exia-blog-perf-old.workers.dev` 是一个全新的域名，只有我知道。

这一步的关键是**绑同一个 D1**。如果旧 Worker 绑的是本地模拟库或者另一个数据库，查询的数据量和索引状态就不一样，测出来的差异里混着"数据不同"的功劳。同库同机房，才是干净的 A/B。

### 第四步：两个 tail 同时抓，请求交替发

```bash
# 终端 1
wrangler tail exia-blog-perf-old --format json > /tmp/old.log
# 终端 2
wrangler tail exia-blog --format json > /tmp/new.log
```

然后 **交替**发请求：先打旧版一次，再打新版一次，循环 10 轮。每轮之间不加人为等待——连续打，让两个版本经历几乎相同的边缘状态。

为什么要交替，而不是"先打 10 次旧的，再打 10 次新的"：因为线路抖动和边缘负载是**随时间连续变化**的。前 10 次和后 10 次之间如果正好赶上一波抖动，整组数据就偏了。交替发让两个版本共享同一段抖动，差异里只剩下版本本身。

这是从统计学的"配对实验"借来的思路：不是比两组的均值，是比每一对内部的差值。10 轮下来取中位数，而不是平均值——中位数对单次异常值不敏感，一次 522 不会毁掉整组数据。

## 三、实测：数字与它说的事

10 轮交替，两个 tail 的 `cpuTime` 与墙钟时间对齐后：

| 页面 | 串行（旧） | 并发（新） | 差 |
|---|---|---|---|
| `/cat/tools` | 180ms | **84ms** | −96 |
| `/tag/cloudflare` | 207ms | **148ms** | −59 |
| `/archive` | 175ms | 170ms | −5 |
| `/p/comment-anti-spam` | 115ms | 117ms | ±0 |

同一轮里 CPU 时间：

| 版本 | 四个页面的 cpuTime |
|---|---|
| 串行（旧） | 5、5、6、7ms |
| 并发（新） | 5、6、7、9ms |

**两版 CPU 一样。**

这是整组数据里最重要的一行。它把"优化"这个词拆开了：并发没有让任何一行代码变快，CPU 一毫秒都没省（新版甚至略高，在噪声内）。省下来的 96ms，是三次往返的等待被叠到了一起。

四个页面的差异也很有意思。省得最多的是首页（120ms），因为它原本有五次往返要排：站点设置、COUNT、主查询、标签、精选位。文章页几乎没变（±0），因为它本来就只有两三次查询，并行空间小。**如果只看一个页面就下结论"并发能省 96ms"，你会把它套到所有页面上，然后在文章页上困惑为什么没效果。**

TTFB 那边（21 次采样取中位数，减去静态地板）独立验证了同一件事：

| 页面 | 串行 | 并发 | 差 |
|---|---|---|---|
| 首页 | 200ms（272 − 72） | 80ms（149 − 69） | −120 |
| `/cat/tools` | 168ms（240 − 72） | 66ms（135 − 69） | −102 |
| `/archive` | 189ms | 157ms | −32 |
| 文章页 | 128ms | 111ms | −17 |

两个独立指标（`Server-Timing` 和 TTFB）指向同一方向，且幅度接近——这才敢下结论。单一指标的变化可能是测量误差，两个指标一致变化，误差解释不了。

## 四、反推：单次往返多少钱

有了干净的 96ms，可以做一件单看新版本做不到的事：**反推单次 D1 往返的成本**。

`/cat/tools` 原来五次串行，改成一批并发，省了 96ms。假设省下的是四次等待的叠加（第一次往返无论如何都要付），那么：

```text
96ms ÷ 3 次 ≈ 32ms / 次
```

用一个只发一次往返的接口验证（`/api/settings`，只查站点设置）：中位数 34ms。和推导值差 2ms，在抖动范围内。

这个反推在[存储延迟实测](/p/d1-kv-r2-latency)那篇里被更严格的实验取代了——那次用临时 Worker 绑同一个 D1，每项打 24 个样本，得到 D1 查询 p50 44.4ms。数字比这里的 32ms 大，因为口径不同：那里测的是 Worker 内 `performance.now()` 包围的单次调用，这里测的是"五次串行 vs 一批并发"的总差值，包含能重叠的部分。**两个数不矛盾，是两把尺子**——写下来是为了以后有人拿 32ms 去质疑 44.4ms 时，能直接指出口径差异。

## 五、这套方法什么时候不适用

独立的旧 Worker 不是万能的，有四类场景它帮不上：

| 场景 | 为什么不行 | 替代办法 |
|---|---|---|
| 改动涉及 schema | 旧代码跑在新表上会报错，跑在旧表上就不是同一份数据 | 先迁移到兼容结构，再部署旧版；或者用迁移脚本建两个库 |
| 改动涉及静态资源 | 旧 Worker 绑的是同一份 assets，改了 CSS/JS 就不再是"只有代码不同" | 用 `?v=` 内容哈希区分版本，保证两版拿到不同的文件 |
| 想测冷启动 | 两个 Worker 都热了，测不到 isolate 初始化的差异 | 每次改一个全新名字部署，只打第一发（那是[549ms 的来源](/p/worker-render-549-to-96)） |
| 改动涉及边缘配置 | Cache Rule、WAF、路由规则按 zone 生效，两个 Worker 共享同一套 | 建独立 zone 或独立域名，成本高，通常不值得 |

还有一条操作层面的：**实验完要收干净**。worktree 要 `git worktree remove /tmp/blog-old`，独立 Worker 要 `wrangler delete exia-blog-perf-old`，临时配置别留在仓库里。这次的 `wrangler.perfold.jsonc` 就没进 git——实验配置混进正式仓库，下次部署时手一抖用错了文件，是另一种事故。

## 六、明说的没做

| 没做的 | 现状 | 边界 |
|---|---|---|
| 统计显著性检验 | 10 轮取中位数，没算 p 值 | 差值 96ms、组内抖动十几 ms，量级差得够远。如果差异在噪声里，该做的是加样本不是算 p 值 |
| 多次重复实验 | 只做了一轮 | 间隔一周重跑一次更有说服力，但那周的 CF 变更会变成新变量。边际收益低于成本 |
| 公开旧 Worker 地址 | 只有我知道 | 它是实验产物，不是产品；暴露出去会被当成第二个站点索引，反而污染 SEO |
| 对照数据库副本 | 绑的是线上同一个 D1 | 实验期间没有写入（友链巡检已删），所以安全。如果测的是写路径，必须建副本 |
| 自动化的 A/B 脚本 | 全手工 | 这套流程只在性能优化时用，做成一个需要维护的工具不划算。步骤写在文章里，下次照着敲 |

最后一条元层面的：**这套方法最值钱的地方是"把噪声关在外面"，不是"证明我改对了"**。10 轮交替跑完，我得到的不只是" −96ms"，还有一个可复用的判断力——以后看到任何"优化前后"的数字，先问一句：这两个数是在同一段时间、同一份数据上测的吗？如果答案是"不知道"，那个数字就不该被信。

## 怎么自己验一遍

没有旧 Worker 可查了（实验完已删除），但方法可以完整复盘：

```bash
# 1. 确认父提交存在
git cat-file -t 8e29df2
# 期望：commit（如果仓库历史被 rewrite 过，这条会失败——那时用 git log 找并发改造前的最后一个提交）

# 2. 复现 worktree 流程（不部署，只建目录看代码差异）
git worktree add /tmp/blog-old 8e29df2
diff -u /tmp/blog-old/src/index.js src/index.js | head -40
# 期望：能看到 listP / Promise.all 那一带的改动

# 3. 确认实验配置没留在仓库里
ls wrangler.perfold.jsonc 2>/dev/null
# 期望：不存在

# 4. 收干净
git worktree remove /tmp/blog-old

# 5. 看原始数据在文章里的位置
grep -n "180ms\|84ms\|10 轮\|8e29df2" content/13-worker-render-549-to-96.md
```

第 2 步能跑通，就说明这套方法的前提成立——你确实能在任意历史提交上起一个独立环境。剩下的只是部署、交替发、取中位数。

#cloudflare #performance #debugging #methodology
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p><a href="/p/worker-render-549-to-96">Worker 渲染从 549ms 到 96ms 那篇</a>里有一节讲&quot;怎么做出一个可信的对照&quot;，当时只写了四步操作和一张结果表。这次单独成篇，因为那四步里藏着一套可以搬到任何 A/B 上的方法——<strong>把旧版本部署成独立 Worker，绑同一个 D1、同一份静态资源，两个 tail 同时抓，请求交替发</strong>。</p>
<p>不用这套方法，你拿到的&quot;优化前 vs 优化后&quot;数字基本不可信：中间隔着三天、几次 CF 侧变更、几十次部署、你的线路在早晚高峰的抖动。任何一项都足以吃掉你想证明的那 96ms。</p>
<p>这套方法的核心不是技术难度——<code>git worktree</code> 加一个改了名字的 <code>wrangler.jsonc</code> 而已——是<strong>三个约束同时成立</strong>：同一份数据、同一段时间、同一条线路。少一个，对照就退化成&quot;两个不同实验的结果互相背书&quot;，而那正是我写那篇时要拆穿的东西。</p>
<h2 id="一-现象-改之前的数字-没法跟改之后比"><a class="h-anchor" href="#一-现象-改之前的数字-没法跟改之后比">#</a>一、现象：改之前的数字，没法跟改之后比</h2>
<p>11-09 部署完，我抓到的第一条 <code>Server-Timing</code> 是 <code>cfWorker;dur=549</code>，同一版本另一个页面 752。那天我很自然地把它记成&quot;渲染耗时 549ms&quot;。</p>
<p>11-12 改完并发，同样栏目页 <code>/cat/tools</code> 变成 84 到 96。看起来是省了 450ms。</p>
<p>但把这两组数字放在一起说&quot;我优化掉了 450ms&quot;，是有问题的：</p>
<div class="table-wrap"><table><thead><tr><th>干扰变量</th><th>具体是什么</th><th>能造成多大偏差</th></tr></thead><tbody><tr><td>冷启动</td><td>549 是部署后第一发，isolate 还没热</td><td>~370ms</td></tr><tr><td>时间漂移</td><td>三天里 CF 边缘负载、我这条线路都在变</td><td>几十 ms</td></tr><tr><td>部署叠加</td><td>中间几十次部署，不止改了并发</td><td>无法单独归因</td></tr><tr><td>缓存状态</td><td>第一次是 MISS，后面可能命中了 LRU</td><td>84 → 4ms 的量级</td></tr></tbody></table></div>
<p>最要命的是第一条。同一个版本预热之后再测，549 掉到 180——<strong>369ms 是平台的冷启动，不是代码</strong>。如果我拿 549 和 84 直接比，等于把冷启动的钱算进了并发改造的功劳里。</p>
<p>所以第一步不是部署旧版本，是<strong>先把尺子校准</strong>：把 549 拆成冷启动、排队、渲染三块钱。</p>
<div class="table-wrap"><table><thead><tr><th>测量</th><th>数字</th><th>归因</th></tr></thead><tbody><tr><td>部署后第一发（冷 isolate + 串行查询）</td><td>549ms</td><td>冷启动 ~370 + 排队 ~96 + 渲染十几毫秒</td></tr><tr><td>同版本，预热之后（串行查询）</td><td>180ms</td><td>全是排队</td></tr><tr><td>改动之后（并发查询）</td><td>84ms</td><td>1 次往返 + 5ms CPU</td></tr><tr><td>缓存命中</td><td>4ms</td><td>不进 Worker</td></tr></tbody></table></div>
<p>真正可以靠写代码省掉的是中间那 96ms。冷启动那块，改代码省不掉——<strong>这是&quot;别在冷启动时判断性能&quot;的另一种说法</strong>。</p>
<h2 id="二-根因-a-b-里最贵的是-同一段时间"><a class="h-anchor" href="#二-根因-a-b-里最贵的是-同一段时间">#</a>二、根因： A/B 里最贵的是&quot;同一段时间&quot;</h2>
<p>校准完尺子，新问题来了：怎么证明&quot;串行 180、并发 84&quot;不是时间漂移？</p>
<p>常见的做法是先记下改之前的数，改完再测一次。这在性能实验里几乎总是错的——你不知道中间发生了什么。CF 边缘的负载、机房到 D1 的链路、你家的 Wi-Fi、甚至浏览器版本更新，都会动。</p>
<p>要消除时间漂移，只有一个办法：<strong>让两个版本在同一时刻接受测试</strong>。</p>
<p>我用的办法是把旧版本部署成独立 Worker。</p>
<h3 id="第一步-worktree-检出父提交"><a class="h-anchor" href="#第一步-worktree-检出父提交">#</a>第一步：worktree 检出父提交</h3>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">git</span> worktree add /tmp/blog-old <span class="tok-n">8e29df2</span></code></pre></div>
<p><code>8e29df2</code> 是并发改造的父提交——代码停在&quot;还没并行&quot;的那一刻。用 <code>worktree</code> 而不是 <code>git checkout</code>，是因为工作区里还在跑新版，我不想切来切去；worktree 给你一个独立的目录，两份代码同时存在。</p>
<p>这里有个容易踩的坑：<strong>父提交要选对</strong>。并发改造可能横跨好几个 commit（改 index.js、改 api.js、改测试），父提交必须是&quot;第一个改动之前&quot;的那个点。选早了，对照的是更早的版本；选晚了，部分改动已经混进去，<code>−96ms</code> 会被稀释。</p>
<h3 id="第二步-复制配置-只改名字和触发器"><a class="h-anchor" href="#第二步-复制配置-只改名字和触发器">#</a>第二步：复制配置，只改名字和触发器</h3>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">cp</span> wrangler.jsonc /tmp/blog-old/wrangler.perfold.jsonc
<span class="tok-c"># 只改两处：</span>
<span class="tok-c">#   name: exia-blog → exia-blog-perf-old</span>
<span class="tok-c">#   删掉 triggers（别让两个 Worker 都去跑友链巡检）</span></code></pre></div>
<p>两处改动，都有明确理由：</p>
<ul><li><strong>改 name</strong>：Worker 名字是全局唯一的，不改会覆盖线上版本。这是最直接的&quot;别把实验搞成事故&quot;。</li><li><strong>删 triggers</strong>：原来的配置里有 cron 触发器，友链巡检每 20 分钟跑一轮。两个 Worker 都挂着，就会对同一批友链发两倍的探测请求——既污染数据，又可能对别人的站点造成骚扰。<strong>对照实验的副作用也要对照</strong>。</li></ul>
<p>其他一切保持原样：同一个 D1 binding、同一份 R2、同一套静态资源。</p>
<h3 id="第三步-部署"><a class="h-anchor" href="#第三步-部署">#</a>第三步：部署</h3>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash">wrangler deploy -c wrangler.perfold.jsonc</code></pre></div>
<p>线上流量一点不受影响——<code>exia-blog-perf-old.workers.dev</code> 是一个全新的域名，只有我知道。</p>
<p>这一步的关键是<strong>绑同一个 D1</strong>。如果旧 Worker 绑的是本地模拟库或者另一个数据库，查询的数据量和索引状态就不一样，测出来的差异里混着&quot;数据不同&quot;的功劳。同库同机房，才是干净的 A/B。</p>
<h3 id="第四步-两个-tail-同时抓-请求交替发"><a class="h-anchor" href="#第四步-两个-tail-同时抓-请求交替发">#</a>第四步：两个 tail 同时抓，请求交替发</h3>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 终端 1</span>
wrangler tail exia-blog-perf-old --format json &gt; /tmp/old.log
<span class="tok-c"># 终端 2</span>
wrangler tail exia-blog --format json &gt; /tmp/new.log</code></pre></div>
<p>然后 <strong>交替</strong>发请求：先打旧版一次，再打新版一次，循环 10 轮。每轮之间不加人为等待——连续打，让两个版本经历几乎相同的边缘状态。</p>
<p>为什么要交替，而不是&quot;先打 10 次旧的，再打 10 次新的&quot;：因为线路抖动和边缘负载是<strong>随时间连续变化</strong>的。前 10 次和后 10 次之间如果正好赶上一波抖动，整组数据就偏了。交替发让两个版本共享同一段抖动，差异里只剩下版本本身。</p>
<p>这是从统计学的&quot;配对实验&quot;借来的思路：不是比两组的均值，是比每一对内部的差值。10 轮下来取中位数，而不是平均值——中位数对单次异常值不敏感，一次 522 不会毁掉整组数据。</p>
<h2 id="三-实测-数字与它说的事"><a class="h-anchor" href="#三-实测-数字与它说的事">#</a>三、实测：数字与它说的事</h2>
<p>10 轮交替，两个 tail 的 <code>cpuTime</code> 与墙钟时间对齐后：</p>
<div class="table-wrap"><table><thead><tr><th>页面</th><th>串行（旧）</th><th>并发（新）</th><th>差</th></tr></thead><tbody><tr><td><code>/cat/tools</code></td><td>180ms</td><td><strong>84ms</strong></td><td>−96</td></tr><tr><td><code>/tag/cloudflare</code></td><td>207ms</td><td><strong>148ms</strong></td><td>−59</td></tr><tr><td><code>/archive</code></td><td>175ms</td><td>170ms</td><td>−5</td></tr><tr><td><code>/p/comment-anti-spam</code></td><td>115ms</td><td>117ms</td><td>±0</td></tr></tbody></table></div>
<p>同一轮里 CPU 时间：</p>
<div class="table-wrap"><table><thead><tr><th>版本</th><th>四个页面的 cpuTime</th></tr></thead><tbody><tr><td>串行（旧）</td><td>5、5、6、7ms</td></tr><tr><td>并发（新）</td><td>5、6、7、9ms</td></tr></tbody></table></div>
<p><strong>两版 CPU 一样。</strong></p>
<p>这是整组数据里最重要的一行。它把&quot;优化&quot;这个词拆开了：并发没有让任何一行代码变快，CPU 一毫秒都没省（新版甚至略高，在噪声内）。省下来的 96ms，是三次往返的等待被叠到了一起。</p>
<p>四个页面的差异也很有意思。省得最多的是首页（120ms），因为它原本有五次往返要排：站点设置、COUNT、主查询、标签、精选位。文章页几乎没变（±0），因为它本来就只有两三次查询，并行空间小。<strong>如果只看一个页面就下结论&quot;并发能省 96ms&quot;，你会把它套到所有页面上，然后在文章页上困惑为什么没效果。</strong></p>
<p>TTFB 那边（21 次采样取中位数，减去静态地板）独立验证了同一件事：</p>
<div class="table-wrap"><table><thead><tr><th>页面</th><th>串行</th><th>并发</th><th>差</th></tr></thead><tbody><tr><td>首页</td><td>200ms（272 − 72）</td><td>80ms（149 − 69）</td><td>−120</td></tr><tr><td><code>/cat/tools</code></td><td>168ms（240 − 72）</td><td>66ms（135 − 69）</td><td>−102</td></tr><tr><td><code>/archive</code></td><td>189ms</td><td>157ms</td><td>−32</td></tr><tr><td>文章页</td><td>128ms</td><td>111ms</td><td>−17</td></tr></tbody></table></div>
<p>两个独立指标（<code>Server-Timing</code> 和 TTFB）指向同一方向，且幅度接近——这才敢下结论。单一指标的变化可能是测量误差，两个指标一致变化，误差解释不了。</p>
<h2 id="四-反推-单次往返多少钱"><a class="h-anchor" href="#四-反推-单次往返多少钱">#</a>四、反推：单次往返多少钱</h2>
<p>有了干净的 96ms，可以做一件单看新版本做不到的事：<strong>反推单次 D1 往返的成本</strong>。</p>
<p><code>/cat/tools</code> 原来五次串行，改成一批并发，省了 96ms。假设省下的是四次等待的叠加（第一次往返无论如何都要付），那么：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">96ms ÷ 3 次 ≈ 32ms / 次</code></pre></div>
<p>用一个只发一次往返的接口验证（<code>/api/settings</code>，只查站点设置）：中位数 34ms。和推导值差 2ms，在抖动范围内。</p>
<p>这个反推在<a href="/p/d1-kv-r2-latency">存储延迟实测</a>那篇里被更严格的实验取代了——那次用临时 Worker 绑同一个 D1，每项打 24 个样本，得到 D1 查询 p50 44.4ms。数字比这里的 32ms 大，因为口径不同：那里测的是 Worker 内 <code>performance.now()</code> 包围的单次调用，这里测的是&quot;五次串行 vs 一批并发&quot;的总差值，包含能重叠的部分。<strong>两个数不矛盾，是两把尺子</strong>——写下来是为了以后有人拿 32ms 去质疑 44.4ms 时，能直接指出口径差异。</p>
<h2 id="五-这套方法什么时候不适用"><a class="h-anchor" href="#五-这套方法什么时候不适用">#</a>五、这套方法什么时候不适用</h2>
<p>独立的旧 Worker 不是万能的，有四类场景它帮不上：</p>
<div class="table-wrap"><table><thead><tr><th>场景</th><th>为什么不行</th><th>替代办法</th></tr></thead><tbody><tr><td>改动涉及 schema</td><td>旧代码跑在新表上会报错，跑在旧表上就不是同一份数据</td><td>先迁移到兼容结构，再部署旧版；或者用迁移脚本建两个库</td></tr><tr><td>改动涉及静态资源</td><td>旧 Worker 绑的是同一份 assets，改了 CSS/JS 就不再是&quot;只有代码不同&quot;</td><td>用 <code>?v=</code> 内容哈希区分版本，保证两版拿到不同的文件</td></tr><tr><td>想测冷启动</td><td>两个 Worker 都热了，测不到 isolate 初始化的差异</td><td>每次改一个全新名字部署，只打第一发（那是<a href="/p/worker-render-549-to-96">549ms 的来源</a>）</td></tr><tr><td>改动涉及边缘配置</td><td>Cache Rule、WAF、路由规则按 zone 生效，两个 Worker 共享同一套</td><td>建独立 zone 或独立域名，成本高，通常不值得</td></tr></tbody></table></div>
<p>还有一条操作层面的：<strong>实验完要收干净</strong>。worktree 要 <code>git worktree remove /tmp/blog-old</code>，独立 Worker 要 <code>wrangler delete exia-blog-perf-old</code>，临时配置别留在仓库里。这次的 <code>wrangler.perfold.jsonc</code> 就没进 git——实验配置混进正式仓库，下次部署时手一抖用错了文件，是另一种事故。</p>
<h2 id="六-明说的没做"><a class="h-anchor" href="#六-明说的没做">#</a>六、明说的没做</h2>
<div class="table-wrap"><table><thead><tr><th>没做的</th><th>现状</th><th>边界</th></tr></thead><tbody><tr><td>统计显著性检验</td><td>10 轮取中位数，没算 p 值</td><td>差值 96ms、组内抖动十几 ms，量级差得够远。如果差异在噪声里，该做的是加样本不是算 p 值</td></tr><tr><td>多次重复实验</td><td>只做了一轮</td><td>间隔一周重跑一次更有说服力，但那周的 CF 变更会变成新变量。边际收益低于成本</td></tr><tr><td>公开旧 Worker 地址</td><td>只有我知道</td><td>它是实验产物，不是产品；暴露出去会被当成第二个站点索引，反而污染 SEO</td></tr><tr><td>对照数据库副本</td><td>绑的是线上同一个 D1</td><td>实验期间没有写入（友链巡检已删），所以安全。如果测的是写路径，必须建副本</td></tr><tr><td>自动化的 A/B 脚本</td><td>全手工</td><td>这套流程只在性能优化时用，做成一个需要维护的工具不划算。步骤写在文章里，下次照着敲</td></tr></tbody></table></div>
<p>最后一条元层面的：<strong>这套方法最值钱的地方是&quot;把噪声关在外面&quot;，不是&quot;证明我改对了&quot;</strong>。10 轮交替跑完，我得到的不只是&quot; −96ms&quot;，还有一个可复用的判断力——以后看到任何&quot;优化前后&quot;的数字，先问一句：这两个数是在同一段时间、同一份数据上测的吗？如果答案是&quot;不知道&quot;，那个数字就不该被信。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<p>没有旧 Worker 可查了（实验完已删除），但方法可以完整复盘：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 1. 确认父提交存在</span>
<span class="tok-k">git</span> <span class="tok-k">cat</span>-file -t <span class="tok-n">8e29df2</span>
<span class="tok-c"># 期望：commit（如果仓库历史被 rewrite 过，这条会失败——那时用 git log 找并发改造前的最后一个提交）</span>

<span class="tok-c"># 2. 复现 worktree 流程（不部署，只建目录看代码差异）</span>
<span class="tok-k">git</span> worktree add /tmp/blog-old <span class="tok-n">8e29df2</span>
diff -u /tmp/blog-old/src/index.js src/index.js | head -<span class="tok-n">40</span>
<span class="tok-c"># 期望：能看到 listP / Promise.all 那一带的改动</span>

<span class="tok-c"># 3. 确认实验配置没留在仓库里</span>
<span class="tok-k">ls</span> wrangler.perfold.jsonc <span class="tok-n">2</span>&gt;/dev/null
<span class="tok-c"># 期望：不存在</span>

<span class="tok-c"># 4. 收干净</span>
<span class="tok-k">git</span> worktree remove /tmp/blog-old

<span class="tok-c"># 5. 看原始数据在文章里的位置</span>
<span class="tok-k">grep</span> -n <span class="tok-s">&quot;180ms\|84ms\|10 轮\|8e29df2&quot;</span> content/<span class="tok-n">13</span>-worker-render-<span class="tok-n">549</span>-to-<span class="tok-n">96.md</span></code></pre></div>
<p>第 2 步能跑通，就说明这套方法的前提成立——你确实能在任意历史提交上起一个独立环境。剩下的只是部署、交替发、取中位数。</p>
<p><a class="tag-inline" href="/tag/cloudflare">#cloudflare</a> <a class="tag-inline" href="/tag/performance">#performance</a> <a class="tag-inline" href="/tag/debugging">#debugging</a> <a class="tag-inline" href="/tag/methodology">#methodology</a></p>', '', 'site', '把旧版本部署成独立 Worker、绑同一个 D1 和静态资源、两个 tail 同时抓、请求交替发——一套能搬到任何 A/B 上的方法。git worktree 从父提交起、worker 改名但共用 D1，180→84ms，CPU 两版都是 5~9ms。可信对照的关键不是数字，是两版除了版本本身没有别的差异。',
        '', 0, 0, 0, 1, '2027-06-16 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '一次迁移：把旧提交部署成独立 Worker 做对照', content = '## 结论

[Worker 渲染从 549ms 到 96ms 那篇](/p/worker-render-549-to-96)里有一节讲"怎么做出一个可信的对照"，当时只写了四步操作和一张结果表。这次单独成篇，因为那四步里藏着一套可以搬到任何 A/B 上的方法——**把旧版本部署成独立 Worker，绑同一个 D1、同一份静态资源，两个 tail 同时抓，请求交替发**。

不用这套方法，你拿到的"优化前 vs 优化后"数字基本不可信：中间隔着三天、几次 CF 侧变更、几十次部署、你的线路在早晚高峰的抖动。任何一项都足以吃掉你想证明的那 96ms。

这套方法的核心不是技术难度——`git worktree` 加一个改了名字的 `wrangler.jsonc` 而已——是**三个约束同时成立**：同一份数据、同一段时间、同一条线路。少一个，对照就退化成"两个不同实验的结果互相背书"，而那正是我写那篇时要拆穿的东西。

## 一、现象：改之前的数字，没法跟改之后比

11-09 部署完，我抓到的第一条 `Server-Timing` 是 `cfWorker;dur=549`，同一版本另一个页面 752。那天我很自然地把它记成"渲染耗时 549ms"。

11-12 改完并发，同样栏目页 `/cat/tools` 变成 84 到 96。看起来是省了 450ms。

但把这两组数字放在一起说"我优化掉了 450ms"，是有问题的：

| 干扰变量 | 具体是什么 | 能造成多大偏差 |
|---|---|---|
| 冷启动 | 549 是部署后第一发，isolate 还没热 | ~370ms |
| 时间漂移 | 三天里 CF 边缘负载、我这条线路都在变 | 几十 ms |
| 部署叠加 | 中间几十次部署，不止改了并发 | 无法单独归因 |
| 缓存状态 | 第一次是 MISS，后面可能命中了 LRU | 84 → 4ms 的量级 |

最要命的是第一条。同一个版本预热之后再测，549 掉到 180——**369ms 是平台的冷启动，不是代码**。如果我拿 549 和 84 直接比，等于把冷启动的钱算进了并发改造的功劳里。

所以第一步不是部署旧版本，是**先把尺子校准**：把 549 拆成冷启动、排队、渲染三块钱。

| 测量 | 数字 | 归因 |
|---|---|---|
| 部署后第一发（冷 isolate + 串行查询） | 549ms | 冷启动 ~370 + 排队 ~96 + 渲染十几毫秒 |
| 同版本，预热之后（串行查询） | 180ms | 全是排队 |
| 改动之后（并发查询） | 84ms | 1 次往返 + 5ms CPU |
| 缓存命中 | 4ms | 不进 Worker |

真正可以靠写代码省掉的是中间那 96ms。冷启动那块，改代码省不掉——**这是"别在冷启动时判断性能"的另一种说法**。

## 二、根因： A/B 里最贵的是"同一段时间"

校准完尺子，新问题来了：怎么证明"串行 180、并发 84"不是时间漂移？

常见的做法是先记下改之前的数，改完再测一次。这在性能实验里几乎总是错的——你不知道中间发生了什么。CF 边缘的负载、机房到 D1 的链路、你家的 Wi-Fi、甚至浏览器版本更新，都会动。

要消除时间漂移，只有一个办法：**让两个版本在同一时刻接受测试**。

我用的办法是把旧版本部署成独立 Worker。

### 第一步：worktree 检出父提交

```bash
git worktree add /tmp/blog-old 8e29df2
```

`8e29df2` 是并发改造的父提交——代码停在"还没并行"的那一刻。用 `worktree` 而不是 `git checkout`，是因为工作区里还在跑新版，我不想切来切去；worktree 给你一个独立的目录，两份代码同时存在。

这里有个容易踩的坑：**父提交要选对**。并发改造可能横跨好几个 commit（改 index.js、改 api.js、改测试），父提交必须是"第一个改动之前"的那个点。选早了，对照的是更早的版本；选晚了，部分改动已经混进去，`−96ms` 会被稀释。

### 第二步：复制配置，只改名字和触发器

```bash
cp wrangler.jsonc /tmp/blog-old/wrangler.perfold.jsonc
# 只改两处：
#   name: exia-blog → exia-blog-perf-old
#   删掉 triggers（别让两个 Worker 都去跑友链巡检）
```

两处改动，都有明确理由：

- **改 name**：Worker 名字是全局唯一的，不改会覆盖线上版本。这是最直接的"别把实验搞成事故"。
- **删 triggers**：原来的配置里有 cron 触发器，友链巡检每 20 分钟跑一轮。两个 Worker 都挂着，就会对同一批友链发两倍的探测请求——既污染数据，又可能对别人的站点造成骚扰。**对照实验的副作用也要对照**。

其他一切保持原样：同一个 D1 binding、同一份 R2、同一套静态资源。

### 第三步：部署

```bash
wrangler deploy -c wrangler.perfold.jsonc
```

线上流量一点不受影响——`exia-blog-perf-old.workers.dev` 是一个全新的域名，只有我知道。

这一步的关键是**绑同一个 D1**。如果旧 Worker 绑的是本地模拟库或者另一个数据库，查询的数据量和索引状态就不一样，测出来的差异里混着"数据不同"的功劳。同库同机房，才是干净的 A/B。

### 第四步：两个 tail 同时抓，请求交替发

```bash
# 终端 1
wrangler tail exia-blog-perf-old --format json > /tmp/old.log
# 终端 2
wrangler tail exia-blog --format json > /tmp/new.log
```

然后 **交替**发请求：先打旧版一次，再打新版一次，循环 10 轮。每轮之间不加人为等待——连续打，让两个版本经历几乎相同的边缘状态。

为什么要交替，而不是"先打 10 次旧的，再打 10 次新的"：因为线路抖动和边缘负载是**随时间连续变化**的。前 10 次和后 10 次之间如果正好赶上一波抖动，整组数据就偏了。交替发让两个版本共享同一段抖动，差异里只剩下版本本身。

这是从统计学的"配对实验"借来的思路：不是比两组的均值，是比每一对内部的差值。10 轮下来取中位数，而不是平均值——中位数对单次异常值不敏感，一次 522 不会毁掉整组数据。

## 三、实测：数字与它说的事

10 轮交替，两个 tail 的 `cpuTime` 与墙钟时间对齐后：

| 页面 | 串行（旧） | 并发（新） | 差 |
|---|---|---|---|
| `/cat/tools` | 180ms | **84ms** | −96 |
| `/tag/cloudflare` | 207ms | **148ms** | −59 |
| `/archive` | 175ms | 170ms | −5 |
| `/p/comment-anti-spam` | 115ms | 117ms | ±0 |

同一轮里 CPU 时间：

| 版本 | 四个页面的 cpuTime |
|---|---|
| 串行（旧） | 5、5、6、7ms |
| 并发（新） | 5、6、7、9ms |

**两版 CPU 一样。**

这是整组数据里最重要的一行。它把"优化"这个词拆开了：并发没有让任何一行代码变快，CPU 一毫秒都没省（新版甚至略高，在噪声内）。省下来的 96ms，是三次往返的等待被叠到了一起。

四个页面的差异也很有意思。省得最多的是首页（120ms），因为它原本有五次往返要排：站点设置、COUNT、主查询、标签、精选位。文章页几乎没变（±0），因为它本来就只有两三次查询，并行空间小。**如果只看一个页面就下结论"并发能省 96ms"，你会把它套到所有页面上，然后在文章页上困惑为什么没效果。**

TTFB 那边（21 次采样取中位数，减去静态地板）独立验证了同一件事：

| 页面 | 串行 | 并发 | 差 |
|---|---|---|---|
| 首页 | 200ms（272 − 72） | 80ms（149 − 69） | −120 |
| `/cat/tools` | 168ms（240 − 72） | 66ms（135 − 69） | −102 |
| `/archive` | 189ms | 157ms | −32 |
| 文章页 | 128ms | 111ms | −17 |

两个独立指标（`Server-Timing` 和 TTFB）指向同一方向，且幅度接近——这才敢下结论。单一指标的变化可能是测量误差，两个指标一致变化，误差解释不了。

## 四、反推：单次往返多少钱

有了干净的 96ms，可以做一件单看新版本做不到的事：**反推单次 D1 往返的成本**。

`/cat/tools` 原来五次串行，改成一批并发，省了 96ms。假设省下的是四次等待的叠加（第一次往返无论如何都要付），那么：

```text
96ms ÷ 3 次 ≈ 32ms / 次
```

用一个只发一次往返的接口验证（`/api/settings`，只查站点设置）：中位数 34ms。和推导值差 2ms，在抖动范围内。

这个反推在[存储延迟实测](/p/d1-kv-r2-latency)那篇里被更严格的实验取代了——那次用临时 Worker 绑同一个 D1，每项打 24 个样本，得到 D1 查询 p50 44.4ms。数字比这里的 32ms 大，因为口径不同：那里测的是 Worker 内 `performance.now()` 包围的单次调用，这里测的是"五次串行 vs 一批并发"的总差值，包含能重叠的部分。**两个数不矛盾，是两把尺子**——写下来是为了以后有人拿 32ms 去质疑 44.4ms 时，能直接指出口径差异。

## 五、这套方法什么时候不适用

独立的旧 Worker 不是万能的，有四类场景它帮不上：

| 场景 | 为什么不行 | 替代办法 |
|---|---|---|
| 改动涉及 schema | 旧代码跑在新表上会报错，跑在旧表上就不是同一份数据 | 先迁移到兼容结构，再部署旧版；或者用迁移脚本建两个库 |
| 改动涉及静态资源 | 旧 Worker 绑的是同一份 assets，改了 CSS/JS 就不再是"只有代码不同" | 用 `?v=` 内容哈希区分版本，保证两版拿到不同的文件 |
| 想测冷启动 | 两个 Worker 都热了，测不到 isolate 初始化的差异 | 每次改一个全新名字部署，只打第一发（那是[549ms 的来源](/p/worker-render-549-to-96)） |
| 改动涉及边缘配置 | Cache Rule、WAF、路由规则按 zone 生效，两个 Worker 共享同一套 | 建独立 zone 或独立域名，成本高，通常不值得 |

还有一条操作层面的：**实验完要收干净**。worktree 要 `git worktree remove /tmp/blog-old`，独立 Worker 要 `wrangler delete exia-blog-perf-old`，临时配置别留在仓库里。这次的 `wrangler.perfold.jsonc` 就没进 git——实验配置混进正式仓库，下次部署时手一抖用错了文件，是另一种事故。

## 六、明说的没做

| 没做的 | 现状 | 边界 |
|---|---|---|
| 统计显著性检验 | 10 轮取中位数，没算 p 值 | 差值 96ms、组内抖动十几 ms，量级差得够远。如果差异在噪声里，该做的是加样本不是算 p 值 |
| 多次重复实验 | 只做了一轮 | 间隔一周重跑一次更有说服力，但那周的 CF 变更会变成新变量。边际收益低于成本 |
| 公开旧 Worker 地址 | 只有我知道 | 它是实验产物，不是产品；暴露出去会被当成第二个站点索引，反而污染 SEO |
| 对照数据库副本 | 绑的是线上同一个 D1 | 实验期间没有写入（友链巡检已删），所以安全。如果测的是写路径，必须建副本 |
| 自动化的 A/B 脚本 | 全手工 | 这套流程只在性能优化时用，做成一个需要维护的工具不划算。步骤写在文章里，下次照着敲 |

最后一条元层面的：**这套方法最值钱的地方是"把噪声关在外面"，不是"证明我改对了"**。10 轮交替跑完，我得到的不只是" −96ms"，还有一个可复用的判断力——以后看到任何"优化前后"的数字，先问一句：这两个数是在同一段时间、同一份数据上测的吗？如果答案是"不知道"，那个数字就不该被信。

## 怎么自己验一遍

没有旧 Worker 可查了（实验完已删除），但方法可以完整复盘：

```bash
# 1. 确认父提交存在
git cat-file -t 8e29df2
# 期望：commit（如果仓库历史被 rewrite 过，这条会失败——那时用 git log 找并发改造前的最后一个提交）

# 2. 复现 worktree 流程（不部署，只建目录看代码差异）
git worktree add /tmp/blog-old 8e29df2
diff -u /tmp/blog-old/src/index.js src/index.js | head -40
# 期望：能看到 listP / Promise.all 那一带的改动

# 3. 确认实验配置没留在仓库里
ls wrangler.perfold.jsonc 2>/dev/null
# 期望：不存在

# 4. 收干净
git worktree remove /tmp/blog-old

# 5. 看原始数据在文章里的位置
grep -n "180ms\|84ms\|10 轮\|8e29df2" content/13-worker-render-549-to-96.md
```

第 2 步能跑通，就说明这套方法的前提成立——你确实能在任意历史提交上起一个独立环境。剩下的只是部署、交替发、取中位数。

#cloudflare #performance #debugging #methodology
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p><a href="/p/worker-render-549-to-96">Worker 渲染从 549ms 到 96ms 那篇</a>里有一节讲&quot;怎么做出一个可信的对照&quot;，当时只写了四步操作和一张结果表。这次单独成篇，因为那四步里藏着一套可以搬到任何 A/B 上的方法——<strong>把旧版本部署成独立 Worker，绑同一个 D1、同一份静态资源，两个 tail 同时抓，请求交替发</strong>。</p>
<p>不用这套方法，你拿到的&quot;优化前 vs 优化后&quot;数字基本不可信：中间隔着三天、几次 CF 侧变更、几十次部署、你的线路在早晚高峰的抖动。任何一项都足以吃掉你想证明的那 96ms。</p>
<p>这套方法的核心不是技术难度——<code>git worktree</code> 加一个改了名字的 <code>wrangler.jsonc</code> 而已——是<strong>三个约束同时成立</strong>：同一份数据、同一段时间、同一条线路。少一个，对照就退化成&quot;两个不同实验的结果互相背书&quot;，而那正是我写那篇时要拆穿的东西。</p>
<h2 id="一-现象-改之前的数字-没法跟改之后比"><a class="h-anchor" href="#一-现象-改之前的数字-没法跟改之后比">#</a>一、现象：改之前的数字，没法跟改之后比</h2>
<p>11-09 部署完，我抓到的第一条 <code>Server-Timing</code> 是 <code>cfWorker;dur=549</code>，同一版本另一个页面 752。那天我很自然地把它记成&quot;渲染耗时 549ms&quot;。</p>
<p>11-12 改完并发，同样栏目页 <code>/cat/tools</code> 变成 84 到 96。看起来是省了 450ms。</p>
<p>但把这两组数字放在一起说&quot;我优化掉了 450ms&quot;，是有问题的：</p>
<div class="table-wrap"><table><thead><tr><th>干扰变量</th><th>具体是什么</th><th>能造成多大偏差</th></tr></thead><tbody><tr><td>冷启动</td><td>549 是部署后第一发，isolate 还没热</td><td>~370ms</td></tr><tr><td>时间漂移</td><td>三天里 CF 边缘负载、我这条线路都在变</td><td>几十 ms</td></tr><tr><td>部署叠加</td><td>中间几十次部署，不止改了并发</td><td>无法单独归因</td></tr><tr><td>缓存状态</td><td>第一次是 MISS，后面可能命中了 LRU</td><td>84 → 4ms 的量级</td></tr></tbody></table></div>
<p>最要命的是第一条。同一个版本预热之后再测，549 掉到 180——<strong>369ms 是平台的冷启动，不是代码</strong>。如果我拿 549 和 84 直接比，等于把冷启动的钱算进了并发改造的功劳里。</p>
<p>所以第一步不是部署旧版本，是<strong>先把尺子校准</strong>：把 549 拆成冷启动、排队、渲染三块钱。</p>
<div class="table-wrap"><table><thead><tr><th>测量</th><th>数字</th><th>归因</th></tr></thead><tbody><tr><td>部署后第一发（冷 isolate + 串行查询）</td><td>549ms</td><td>冷启动 ~370 + 排队 ~96 + 渲染十几毫秒</td></tr><tr><td>同版本，预热之后（串行查询）</td><td>180ms</td><td>全是排队</td></tr><tr><td>改动之后（并发查询）</td><td>84ms</td><td>1 次往返 + 5ms CPU</td></tr><tr><td>缓存命中</td><td>4ms</td><td>不进 Worker</td></tr></tbody></table></div>
<p>真正可以靠写代码省掉的是中间那 96ms。冷启动那块，改代码省不掉——<strong>这是&quot;别在冷启动时判断性能&quot;的另一种说法</strong>。</p>
<h2 id="二-根因-a-b-里最贵的是-同一段时间"><a class="h-anchor" href="#二-根因-a-b-里最贵的是-同一段时间">#</a>二、根因： A/B 里最贵的是&quot;同一段时间&quot;</h2>
<p>校准完尺子，新问题来了：怎么证明&quot;串行 180、并发 84&quot;不是时间漂移？</p>
<p>常见的做法是先记下改之前的数，改完再测一次。这在性能实验里几乎总是错的——你不知道中间发生了什么。CF 边缘的负载、机房到 D1 的链路、你家的 Wi-Fi、甚至浏览器版本更新，都会动。</p>
<p>要消除时间漂移，只有一个办法：<strong>让两个版本在同一时刻接受测试</strong>。</p>
<p>我用的办法是把旧版本部署成独立 Worker。</p>
<h3 id="第一步-worktree-检出父提交"><a class="h-anchor" href="#第一步-worktree-检出父提交">#</a>第一步：worktree 检出父提交</h3>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">git</span> worktree add /tmp/blog-old <span class="tok-n">8e29df2</span></code></pre></div>
<p><code>8e29df2</code> 是并发改造的父提交——代码停在&quot;还没并行&quot;的那一刻。用 <code>worktree</code> 而不是 <code>git checkout</code>，是因为工作区里还在跑新版，我不想切来切去；worktree 给你一个独立的目录，两份代码同时存在。</p>
<p>这里有个容易踩的坑：<strong>父提交要选对</strong>。并发改造可能横跨好几个 commit（改 index.js、改 api.js、改测试），父提交必须是&quot;第一个改动之前&quot;的那个点。选早了，对照的是更早的版本；选晚了，部分改动已经混进去，<code>−96ms</code> 会被稀释。</p>
<h3 id="第二步-复制配置-只改名字和触发器"><a class="h-anchor" href="#第二步-复制配置-只改名字和触发器">#</a>第二步：复制配置，只改名字和触发器</h3>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">cp</span> wrangler.jsonc /tmp/blog-old/wrangler.perfold.jsonc
<span class="tok-c"># 只改两处：</span>
<span class="tok-c">#   name: exia-blog → exia-blog-perf-old</span>
<span class="tok-c">#   删掉 triggers（别让两个 Worker 都去跑友链巡检）</span></code></pre></div>
<p>两处改动，都有明确理由：</p>
<ul><li><strong>改 name</strong>：Worker 名字是全局唯一的，不改会覆盖线上版本。这是最直接的&quot;别把实验搞成事故&quot;。</li><li><strong>删 triggers</strong>：原来的配置里有 cron 触发器，友链巡检每 20 分钟跑一轮。两个 Worker 都挂着，就会对同一批友链发两倍的探测请求——既污染数据，又可能对别人的站点造成骚扰。<strong>对照实验的副作用也要对照</strong>。</li></ul>
<p>其他一切保持原样：同一个 D1 binding、同一份 R2、同一套静态资源。</p>
<h3 id="第三步-部署"><a class="h-anchor" href="#第三步-部署">#</a>第三步：部署</h3>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash">wrangler deploy -c wrangler.perfold.jsonc</code></pre></div>
<p>线上流量一点不受影响——<code>exia-blog-perf-old.workers.dev</code> 是一个全新的域名，只有我知道。</p>
<p>这一步的关键是<strong>绑同一个 D1</strong>。如果旧 Worker 绑的是本地模拟库或者另一个数据库，查询的数据量和索引状态就不一样，测出来的差异里混着&quot;数据不同&quot;的功劳。同库同机房，才是干净的 A/B。</p>
<h3 id="第四步-两个-tail-同时抓-请求交替发"><a class="h-anchor" href="#第四步-两个-tail-同时抓-请求交替发">#</a>第四步：两个 tail 同时抓，请求交替发</h3>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 终端 1</span>
wrangler tail exia-blog-perf-old --format json &gt; /tmp/old.log
<span class="tok-c"># 终端 2</span>
wrangler tail exia-blog --format json &gt; /tmp/new.log</code></pre></div>
<p>然后 <strong>交替</strong>发请求：先打旧版一次，再打新版一次，循环 10 轮。每轮之间不加人为等待——连续打，让两个版本经历几乎相同的边缘状态。</p>
<p>为什么要交替，而不是&quot;先打 10 次旧的，再打 10 次新的&quot;：因为线路抖动和边缘负载是<strong>随时间连续变化</strong>的。前 10 次和后 10 次之间如果正好赶上一波抖动，整组数据就偏了。交替发让两个版本共享同一段抖动，差异里只剩下版本本身。</p>
<p>这是从统计学的&quot;配对实验&quot;借来的思路：不是比两组的均值，是比每一对内部的差值。10 轮下来取中位数，而不是平均值——中位数对单次异常值不敏感，一次 522 不会毁掉整组数据。</p>
<h2 id="三-实测-数字与它说的事"><a class="h-anchor" href="#三-实测-数字与它说的事">#</a>三、实测：数字与它说的事</h2>
<p>10 轮交替，两个 tail 的 <code>cpuTime</code> 与墙钟时间对齐后：</p>
<div class="table-wrap"><table><thead><tr><th>页面</th><th>串行（旧）</th><th>并发（新）</th><th>差</th></tr></thead><tbody><tr><td><code>/cat/tools</code></td><td>180ms</td><td><strong>84ms</strong></td><td>−96</td></tr><tr><td><code>/tag/cloudflare</code></td><td>207ms</td><td><strong>148ms</strong></td><td>−59</td></tr><tr><td><code>/archive</code></td><td>175ms</td><td>170ms</td><td>−5</td></tr><tr><td><code>/p/comment-anti-spam</code></td><td>115ms</td><td>117ms</td><td>±0</td></tr></tbody></table></div>
<p>同一轮里 CPU 时间：</p>
<div class="table-wrap"><table><thead><tr><th>版本</th><th>四个页面的 cpuTime</th></tr></thead><tbody><tr><td>串行（旧）</td><td>5、5、6、7ms</td></tr><tr><td>并发（新）</td><td>5、6、7、9ms</td></tr></tbody></table></div>
<p><strong>两版 CPU 一样。</strong></p>
<p>这是整组数据里最重要的一行。它把&quot;优化&quot;这个词拆开了：并发没有让任何一行代码变快，CPU 一毫秒都没省（新版甚至略高，在噪声内）。省下来的 96ms，是三次往返的等待被叠到了一起。</p>
<p>四个页面的差异也很有意思。省得最多的是首页（120ms），因为它原本有五次往返要排：站点设置、COUNT、主查询、标签、精选位。文章页几乎没变（±0），因为它本来就只有两三次查询，并行空间小。<strong>如果只看一个页面就下结论&quot;并发能省 96ms&quot;，你会把它套到所有页面上，然后在文章页上困惑为什么没效果。</strong></p>
<p>TTFB 那边（21 次采样取中位数，减去静态地板）独立验证了同一件事：</p>
<div class="table-wrap"><table><thead><tr><th>页面</th><th>串行</th><th>并发</th><th>差</th></tr></thead><tbody><tr><td>首页</td><td>200ms（272 − 72）</td><td>80ms（149 − 69）</td><td>−120</td></tr><tr><td><code>/cat/tools</code></td><td>168ms（240 − 72）</td><td>66ms（135 − 69）</td><td>−102</td></tr><tr><td><code>/archive</code></td><td>189ms</td><td>157ms</td><td>−32</td></tr><tr><td>文章页</td><td>128ms</td><td>111ms</td><td>−17</td></tr></tbody></table></div>
<p>两个独立指标（<code>Server-Timing</code> 和 TTFB）指向同一方向，且幅度接近——这才敢下结论。单一指标的变化可能是测量误差，两个指标一致变化，误差解释不了。</p>
<h2 id="四-反推-单次往返多少钱"><a class="h-anchor" href="#四-反推-单次往返多少钱">#</a>四、反推：单次往返多少钱</h2>
<p>有了干净的 96ms，可以做一件单看新版本做不到的事：<strong>反推单次 D1 往返的成本</strong>。</p>
<p><code>/cat/tools</code> 原来五次串行，改成一批并发，省了 96ms。假设省下的是四次等待的叠加（第一次往返无论如何都要付），那么：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">96ms ÷ 3 次 ≈ 32ms / 次</code></pre></div>
<p>用一个只发一次往返的接口验证（<code>/api/settings</code>，只查站点设置）：中位数 34ms。和推导值差 2ms，在抖动范围内。</p>
<p>这个反推在<a href="/p/d1-kv-r2-latency">存储延迟实测</a>那篇里被更严格的实验取代了——那次用临时 Worker 绑同一个 D1，每项打 24 个样本，得到 D1 查询 p50 44.4ms。数字比这里的 32ms 大，因为口径不同：那里测的是 Worker 内 <code>performance.now()</code> 包围的单次调用，这里测的是&quot;五次串行 vs 一批并发&quot;的总差值，包含能重叠的部分。<strong>两个数不矛盾，是两把尺子</strong>——写下来是为了以后有人拿 32ms 去质疑 44.4ms 时，能直接指出口径差异。</p>
<h2 id="五-这套方法什么时候不适用"><a class="h-anchor" href="#五-这套方法什么时候不适用">#</a>五、这套方法什么时候不适用</h2>
<p>独立的旧 Worker 不是万能的，有四类场景它帮不上：</p>
<div class="table-wrap"><table><thead><tr><th>场景</th><th>为什么不行</th><th>替代办法</th></tr></thead><tbody><tr><td>改动涉及 schema</td><td>旧代码跑在新表上会报错，跑在旧表上就不是同一份数据</td><td>先迁移到兼容结构，再部署旧版；或者用迁移脚本建两个库</td></tr><tr><td>改动涉及静态资源</td><td>旧 Worker 绑的是同一份 assets，改了 CSS/JS 就不再是&quot;只有代码不同&quot;</td><td>用 <code>?v=</code> 内容哈希区分版本，保证两版拿到不同的文件</td></tr><tr><td>想测冷启动</td><td>两个 Worker 都热了，测不到 isolate 初始化的差异</td><td>每次改一个全新名字部署，只打第一发（那是<a href="/p/worker-render-549-to-96">549ms 的来源</a>）</td></tr><tr><td>改动涉及边缘配置</td><td>Cache Rule、WAF、路由规则按 zone 生效，两个 Worker 共享同一套</td><td>建独立 zone 或独立域名，成本高，通常不值得</td></tr></tbody></table></div>
<p>还有一条操作层面的：<strong>实验完要收干净</strong>。worktree 要 <code>git worktree remove /tmp/blog-old</code>，独立 Worker 要 <code>wrangler delete exia-blog-perf-old</code>，临时配置别留在仓库里。这次的 <code>wrangler.perfold.jsonc</code> 就没进 git——实验配置混进正式仓库，下次部署时手一抖用错了文件，是另一种事故。</p>
<h2 id="六-明说的没做"><a class="h-anchor" href="#六-明说的没做">#</a>六、明说的没做</h2>
<div class="table-wrap"><table><thead><tr><th>没做的</th><th>现状</th><th>边界</th></tr></thead><tbody><tr><td>统计显著性检验</td><td>10 轮取中位数，没算 p 值</td><td>差值 96ms、组内抖动十几 ms，量级差得够远。如果差异在噪声里，该做的是加样本不是算 p 值</td></tr><tr><td>多次重复实验</td><td>只做了一轮</td><td>间隔一周重跑一次更有说服力，但那周的 CF 变更会变成新变量。边际收益低于成本</td></tr><tr><td>公开旧 Worker 地址</td><td>只有我知道</td><td>它是实验产物，不是产品；暴露出去会被当成第二个站点索引，反而污染 SEO</td></tr><tr><td>对照数据库副本</td><td>绑的是线上同一个 D1</td><td>实验期间没有写入（友链巡检已删），所以安全。如果测的是写路径，必须建副本</td></tr><tr><td>自动化的 A/B 脚本</td><td>全手工</td><td>这套流程只在性能优化时用，做成一个需要维护的工具不划算。步骤写在文章里，下次照着敲</td></tr></tbody></table></div>
<p>最后一条元层面的：<strong>这套方法最值钱的地方是&quot;把噪声关在外面&quot;，不是&quot;证明我改对了&quot;</strong>。10 轮交替跑完，我得到的不只是&quot; −96ms&quot;，还有一个可复用的判断力——以后看到任何&quot;优化前后&quot;的数字，先问一句：这两个数是在同一段时间、同一份数据上测的吗？如果答案是&quot;不知道&quot;，那个数字就不该被信。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<p>没有旧 Worker 可查了（实验完已删除），但方法可以完整复盘：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 1. 确认父提交存在</span>
<span class="tok-k">git</span> <span class="tok-k">cat</span>-file -t <span class="tok-n">8e29df2</span>
<span class="tok-c"># 期望：commit（如果仓库历史被 rewrite 过，这条会失败——那时用 git log 找并发改造前的最后一个提交）</span>

<span class="tok-c"># 2. 复现 worktree 流程（不部署，只建目录看代码差异）</span>
<span class="tok-k">git</span> worktree add /tmp/blog-old <span class="tok-n">8e29df2</span>
diff -u /tmp/blog-old/src/index.js src/index.js | head -<span class="tok-n">40</span>
<span class="tok-c"># 期望：能看到 listP / Promise.all 那一带的改动</span>

<span class="tok-c"># 3. 确认实验配置没留在仓库里</span>
<span class="tok-k">ls</span> wrangler.perfold.jsonc <span class="tok-n">2</span>&gt;/dev/null
<span class="tok-c"># 期望：不存在</span>

<span class="tok-c"># 4. 收干净</span>
<span class="tok-k">git</span> worktree remove /tmp/blog-old

<span class="tok-c"># 5. 看原始数据在文章里的位置</span>
<span class="tok-k">grep</span> -n <span class="tok-s">&quot;180ms\|84ms\|10 轮\|8e29df2&quot;</span> content/<span class="tok-n">13</span>-worker-render-<span class="tok-n">549</span>-to-<span class="tok-n">96.md</span></code></pre></div>
<p>第 2 步能跑通，就说明这套方法的前提成立——你确实能在任意历史提交上起一个独立环境。剩下的只是部署、交替发、取中位数。</p>
<p><a class="tag-inline" href="/tag/cloudflare">#cloudflare</a> <a class="tag-inline" href="/tag/performance">#performance</a> <a class="tag-inline" href="/tag/debugging">#debugging</a> <a class="tag-inline" href="/tag/methodology">#methodology</a></p>', cover_body = '',
                 summary = '把旧版本部署成独立 Worker、绑同一个 D1 和静态资源、两个 tail 同时抓、请求交替发——一套能搬到任何 A/B 上的方法。git worktree 从父提交起、worker 改名但共用 D1，180→84ms，CPU 两版都是 5~9ms。可信对照的关键不是数字，是两版除了版本本身没有别的差异。', category = 'site',
                 published_at = '2027-06-16 01:00:00', updated_at = datetime('now')
  WHERE slug = 'independent-worker-ab';

INSERT INTO tags (name) VALUES ('workers') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'independent-worker-ab' AND t.name = 'workers';
INSERT INTO tags (name) VALUES ('performance') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'independent-worker-ab' AND t.name = 'performance';
INSERT INTO tags (name) VALUES ('deploy') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'independent-worker-ab' AND t.name = 'deploy';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('rin-vs-selfhosted', '同一套 Cloudflare 全家桶，两种极端：Rin 与我自研站的三处分野', '## 结论

Rin 和这套站押的是同一个假设：Cloudflare Pages 托管前端、Workers 跑后端、D1 存数据、R2 放图片。都免服务器、免备案，都只需要一个指向 Cloudflare 的域名。

但两个项目的目标几乎是相反的。Rin 要的是"任何人一条命令开箱即用"，我要的是"每一行我都知道它在干什么"。

这个差别不体现在技术选型上——选型反而高度重合。它体现在**谁来保证它不悄悄坏**：Rin 的答案是类型系统和测试覆盖率，我的答案是十几个盯线上现象的断言。

先把硬数字摆出来，两边都来自各自仓库的公开文件：

| | Rin | 这套站 |
|---|---|---|
| 运行时依赖 | server 15 个 + client 42 个 | **0**（`package.json` 里没有这个字段） |
| 构建期依赖 | turbo、wrangler、typescript 等 | 3 个（`puppeteer-core` / `sharp` / `wrangler`） |
| 语言 | TypeScript，端到端共享类型 | 纯 JavaScript，无类型检查 |
| 代码规模 | Bun 工作区四包（client / server / packages / cli） | `src/` 30 个文件 8647 行 + `public/` 两个大文件 1139 行 |
| 协议 / 热度 | MIT，3151 star（2026-11-23 快照） | 私有仓库，18 篇线上文章 |

**我没有部署运行过 Rin。** 下面所有关于它的描述都来自 README、`package.json`、`.env.example` 和 GitHub API，来源逐条列在文末。真实行为以它仓库的最新代码为准，我读到的版本是 `0.3.0`。

## 一、同一套假设，两种实现

| 维度 | Rin | 这套站 |
|---|---|---|
| 前端 | Pages + React 18.2 + Tailwind 3.4 + Vite 6 | Worker 直出 HTML，无前端框架 |
| 后端 | Workers + **Hono 4.12** | 单 Worker，手写路由分发 |
| 数据库 | D1 + Drizzle ORM 0.30 + drizzle-kit | D1 裸查，`prepare().bind()` |
| 图片 | R2 / S3 直传（`aws4fetch`），生成链接 | 上传直传、读取走 `/img/` 代理、SVG 单独沙箱 |
| 构建 | Turbo 1.13 + Bun 1.3 工作区 | 近乎零构建，`build:sri` 只算内容哈希 |
| Markdown | unified / remark / rehype 管线 | 自研渲染器 `public/md.js`，622 行 |
| XSS 防护 | `rehype-sanitize`（成熟库） | 自研白名单 + 先转义后拼装，不引 sanitize |
| 认证 | GitHub OAuth + 账号密码，首个注册者即管理员 | 单管理员登录格 + OAuth 回调 |
| 部署 | `bun run deploy`：建 D1、跑迁移、部署前后端 | `npm run deploy`：先全量单测，再 `wrangler deploy` |

先说一个容易看错的地方：**Rin 的后端是 Hono，不是 Elysia。** 我在别的资料里见过把它写成 Elysia 的说法，`server/package.json` 里写的是 `"hono": "^4.12.2"`。这类错误在技术对比里很常见，也是我为什么把每条来源都列出来的原因。

依赖数量那一行值得停一下。57 个运行时依赖对 0，看起来像"谁更克制"的比拼，其实不是。Rin 要开箱支持多用户、i18n、Monaco 编辑器、Mermaid、图片处理、S3 兼容存储，这些能力本身就意味着一堆包。**我的 0 依赖不是因为更聪明，是因为我把这些能力全砍掉了**——没有多用户、没有 i18n、没有富文本编辑器、图片处理用 `sharp` 在构建期做掉。

0 依赖换来的东西是具体的：运行时没有供应链面（构建期还剩 3 个，见上表），升级不跟任何上游 breaking change，出问题时栈里只有我自己写的代码。代价同样具体：所有轮子都得自己造，而且**没人替我修**。

### 关于 Drizzle 的那点讽刺

有一层对比我一开始写错了，得先纠正。

Rin 用 drizzle-kit 管迁移（`db:gen` → 生成 SQL → 随部署执行）。我的站踩过一个坑：本地 D1 和远端 D1 是**两个实例**，`schema.sql` 和 migrations 各描述一遍表结构，漂移过一次（`friends` 表缺 `http_status` / `latency_ms`，线上却有三个索引没记），详见[no such table 那篇](/p/d1-no-such-table)。

直觉结论是"用 ORM 也没用"，但这句话不准确。Drizzle 解决的是**schema 只有一处描述**，这恰好是我那类漂移的根因；它不解决的是"两个实例、两份状态"。后者跟 ORM 无关，任何工具都替不了。

我最后做的是在 `node:sqlite` 内存库重放全部迁移、比对建出来的结构（`scripts/test-schema.mjs`）。这件事 Drizzle 用类型系统做了一半，我用运行时比对做另一半。**不是替代关系，是同一件事的两个手工版本。**

## 二、功能几乎一一对应，差别在"你怎么知道它坏了"

Rin 的 README 列的每一条，我这边几乎都有对应实现。四组摆在一起看，分野就出来了：

| 功能 | Rin 的表述 | 我这边的表述 |
|---|---|---|
| 自动保存 | "Local drafts are saved automatically in real-time, with isolation between different articles" | 本地直写不防抖、云端 3 秒单句柄、响应带版本号才清 dirty |
| 友链检测 | "The backend automatically checks link availability every 20 minutes" | 50 次 fetch 是累计计数、403 与 530 分三态、同 zone 回 522 |
| 图片 | "Drag-and-drop or paste images to upload directly to S3-compatible storage, with automatic link generation" | `/img/` 代理、key 白名单、SVG 沙箱的 CSP 与 content-type 判定 |
| 评论 | "Reply to comments or moderate them with delete functionality" | 蜜罐 + Turnstile + D1 三层按成本排序 + 响应出口脱敏 |

左边是**功能声明**，右边是**失效条件**。

差别不在谁写得好看。功能声明回答"它能不能用"，失效条件回答"它什么时候不能用、不能用的时候长什么样"。后者才是半夜被叫醒时你需要的东西。

举一个最小的例子。Rin 的友链检测写"每 20 分钟检查一次可用性"，这句话完全正确，也完全不够用。我的那版里，三个问题必须先有答案才能写代码：

- **50 次 fetch 是累计计数还是并发计数？** Workers 单次 invocation 的 subrequest 上限是 50（免费计划），付费计划高得多，但免费额度才是 cron 的真实约束。计数是累计的——包括本函数之前发过的请求。所以必须串行发、自己数，到 40 就停，留 10 次余量。
- **403 算挂了吗？** 不算，但也不能当"正常"。很多站开了 WAF，机器人访问一律 403，人访问正常。所以状态不是二分，是三态：`0` 网络层没通、`1` 拿到 2xx/3xx、`2` 拿到了响应但状态异常。403 落进 `2`，跟"连不上"的 `0` 分开——否则半个友链圈都会被判成挂。
- **同 zone 的请求会怎样？** 会回 522，实测 37ms 就返回。Worker 请求自己所在的 zone，走的是同一套边缘逻辑，超时就自己咬自己。所以自己域名必须先排除，不能靠超时兜。

这三条都不在"每 20 分钟检查一次"这句话里，但每一条都能让那个 cron 变成噪音源或者永久失效。

反过来说，Rin 那边没有这些记录，**不代表它没处理**——它可能有更简洁的实现，只是没写进 README。我读不到它的内部判断，就不替它下结论。

## 三、质量保障：他守代码正确性，我守线上现象

这一节必须先说清楚：**Rin 的 CI 比我完整，这是事实，不是客套。**

它的四条 workflow 分工明确：

```text
ci.yml      → tsc 类型检查 + 格式校验
test.yml    → server + client 全量测试，带覆盖率（lcov）
build.yml   → 构建，触发部署
deploy.yml  → 部署到 Pages + Workers
```

加上 `turbo check` / `turbo format:check` / `bun test --coverage`，这是工程化该有的样子。我的站没有类型检查（纯 JS）、没有覆盖率统计、没有 client/server 分层测试——因为我没有 client/server 之分。

但两边断言覆盖的东西不重叠，这点值得说清：

| | Rin 的断言覆盖 | 我的断言覆盖 |
|---|---|---|
| 对象 | 代码行为 | 线上现象 |
| 例子 | 函数返回值、组件渲染、API 响应体 | `isPartOf` 指向自己的 URL、`--muted` 对比度 4.16、sticky 包含块 336px |
| 失败形态 | 测试变红 | **测试照绿，线上悄悄不对** |
| 谁先发现 | 开发者，提交前 | 我，几周后，靠抓 HTML |

第三行是关键。`isPartOf` 自指那件事，所有单测都是绿的——那个字段确实输出了、语法确实合法、URL 确实能打开。它错在**语义**，而语义不在任何单测的断言范围内。同类还有：CLS 0.0176（页面能正常打开）、sticky 失效（目录还在，只是不吸顶）、subrequest 计数取在派发那一刻（日志里有值，只是值是 0）。

这些错误的共同点是**不会让任何测试变红**。它们需要一个更笨的东西盯着：把线上 HTML 抓下来，用正则和字符串比对。

我的那套断言里，最土的一条是：

```js
ok(!art.isPartOf.url.includes(art.url.split(''/p/'')[1]), ''url 不能包含自己的 slug'');
```

它断的不是"等于 `/series/xxx`"，而是"不能包含自己的 slug"。前者会随实现漂移，后者断的是错误形状——系列页地址怎么改，自指永远违反这一条。这个思路和"只测函数返回值"是两种世界观：一个假设未来不会变，一个假设实现一定会变。

**两边是互补关系，不是替代。** 如果哪天要把这两套合并，正确顺序是：先用他的类型和单测把代码正确性焊死，再用我的线上断言抓语义和回归。反过来不成立——线上断言抓不到逻辑分支，单测也抓不到语义错误。

## 四、值得抄的一处：配置优先级

`.env.example` 这个文件，绝大多数项目写得敷衍。Rin 这份值得单独拿出来说。

三点：

**一、分区注释。** 文件按"站点配置 / 后端配置 / 敏感配置 / 数据库配置"分块，每块之间用 `# ====` 隔开。看一遍就知道哪几项必填、哪几项可以留空。

**二、每项都写明默认值。** 不是"留空则用默认"，而是：

```text
# 网站描述（默认：A lightweight personal blogging system）
# DESCRIPTION=A lightweight personal blogging system
```

注释行被 `#` 掉了，所以不填就是默认；要看默认值是什么，直接读被注释掉那一行。这比"默认值见文档"少一次跳转。

**三、配置优先级写明白了。**

```text
# 配置优先级：设置页面 > 环境变量 > 默认值
```

这一行是整份文件里最有价值的。它回答了"我改了环境变量为什么没生效"——因为设置页面的值优先。我见过太多项目在这一层含糊，最后所有人都在猜。

**我的站现在是环境变量优先，且只有环境变量。** 单人维护时这没问题：改配置就是改 `wrangler.jsonc` 再部署。但如果哪天开放给第二个人用，"环境变量压过设置页"就会变成一个反复解释的坑——用户在后台改了站名，刷新发现没变，因为 `.env` 里写死了。

这条我记下来了，暂时不改。它是"开放给第二个人"这个前提才成立的重构，不是现在该做的事。

## 五、不能抄的一处：第一个注册的人就是管理员

Rin 的 README 写得很明白：

```text
The first registered user becomes an administrator,
while subsequent users join as regular members.
```

对一个自己部署、域名只有自己知道的实例来说，这个设计没问题——第一个注册的就是你。但它的前提是"部署完立刻去注册"。

`.env.example` 里还有第二层：

```text
# 管理员账号密码（用于账号密码登录，如果不配置 GitHub OAuth 则必须设置）
# 默认账号: admin
# 默认密码: admin123
ADMIN_USERNAME=admin
ADMIN_PASSWORD=admin123
...
JWT_SECRET=your-jwt-secret-key
```

要说得精确：**这些是模板默认值，不是泄露的真实密钥。** 文件头也注明了"敏感配置（会被加密存储）"，说明这些值落库时会加密。这不是安全漏洞，是一个**默认凭据**。

但默认凭据的风险是具体的：部署者如果没配 GitHub OAuth、也没改这两行，实例就是"admin / admin123 可登录 + JWT 密钥为公开字符串"。对一个公网可达的地址，这等于把管理员席位放在门口。

组合起来更要注意：**首位注册者即管理员** + **默认凭据可用**。如果站点先被人发现、后被你注册，两个入口都通向同一个位置。

我的站没有这个面，因为**根本没有注册入口**：单管理员，账号在环境变量里，登录格只认那一个。少一个功能，也少一整类风险。

这不是说 Rin 做得差。开源项目要开箱即用，默认值必须存在，否则新人第一步就卡住。"默认值 + 文档警告"是标准做法，我只是在说：**这套默认值不能原样搬到公网**。抄之前先看清它假设了什么。

## 六、明说的没做

这篇的边界比正文重要，因为它是二手观察：

| 没做 | 原因 | 影响 |
|---|---|---|
| 部署运行 Rin | 只读公开文件 | 性能、真实交互、边界行为都未验证 |
| 跑它的测试套件 | 没 clone | 不知道覆盖率具体百分比，只知道有 lcov 输出 |
| 做性能对比 | 页面结构、请求数、功能集都不同 | 比 LCP 或 TTFB 不公平，结论不可用 |
| 验证"Rin 当脚手架 + 接我的渲染器" | 没做 | 这条只是可行性推断，不是实测结论 |
| 逐条对照功能实现 | 只读了 README 与两个 `package.json` | 它可能有更完善的实现，只是没写进文档 |

还有一条要主动交代：**star 数、依赖数量、代码行数都是 2026-11-23 的快照。** Rin 在活跃维护（最后 push 11-15），我这边也在改，这些数字半年后都会过期。写对比文最危险的地方就是把快照当常量。

最后是一个判断，不是事实：Rin 的 README 回答"它能做什么"，这套站的十几篇文章回答"它什么时候会坏"。前者决定你要不要用，后者决定你用起来会不会半夜被叫醒。两个问题都重要，只是问的人不同。

## 怎么自己复核

所有引用都能在这几个位置找到，不用信我：

```bash
# 技术栈与功能清单
https://github.com/openRin/Rin/blob/main/README.md

# 多包结构、Turbo、Bun、部署脚本
https://github.com/openRin/Rin/blob/main/package.json
# server 15 个运行时依赖，Hono 而非 Elysia
https://github.com/openRin/Rin/blob/main/server/package.json
# client 42 个运行时依赖，含 rehype-sanitize
https://github.com/openRin/Rin/blob/main/client/package.json

# 配置优先级、默认凭据
https://github.com/openRin/Rin/blob/main/.env.example

# star / license / 最后提交时间
https://api.github.com/repos/openRin/Rin
```

我这边对应的数字是现成的：

```bash
node -e "console.log(require(''./package.json'').dependencies)"   # undefined（没有这个字段）
wc -l src/*.js | tail -1                                        # 8647
ls src/*.js | wc -l                                             # 30
node scripts/check-pitfalls.mjs                                 # 17 条断言与文档对账
```

#cloudflare #architecture #comparison #opensource
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>Rin 和这套站押的是同一个假设：Cloudflare Pages 托管前端、Workers 跑后端、D1 存数据、R2 放图片。都免服务器、免备案，都只需要一个指向 Cloudflare 的域名。</p>
<p>但两个项目的目标几乎是相反的。Rin 要的是&quot;任何人一条命令开箱即用&quot;，我要的是&quot;每一行我都知道它在干什么&quot;。</p>
<p>这个差别不体现在技术选型上——选型反而高度重合。它体现在<strong>谁来保证它不悄悄坏</strong>：Rin 的答案是类型系统和测试覆盖率，我的答案是十几个盯线上现象的断言。</p>
<p>先把硬数字摆出来，两边都来自各自仓库的公开文件：</p>
<div class="table-wrap"><table><thead><tr><th></th><th>Rin</th><th>这套站</th></tr></thead><tbody><tr><td>运行时依赖</td><td>server 15 个 + client 42 个</td><td><strong>0</strong>（<code>package.json</code> 里没有这个字段）</td></tr><tr><td>构建期依赖</td><td>turbo、wrangler、typescript 等</td><td>3 个（<code>puppeteer-core</code> / <code>sharp</code> / <code>wrangler</code>）</td></tr><tr><td>语言</td><td>TypeScript，端到端共享类型</td><td>纯 JavaScript，无类型检查</td></tr><tr><td>代码规模</td><td>Bun 工作区四包（client / server / packages / cli）</td><td><code>src/</code> 30 个文件 8647 行 + <code>public/</code> 两个大文件 1139 行</td></tr><tr><td>协议 / 热度</td><td>MIT，3151 star（2026-11-23 快照）</td><td>私有仓库，18 篇线上文章</td></tr></tbody></table></div>
<p><strong>我没有部署运行过 Rin。</strong> 下面所有关于它的描述都来自 README、<code>package.json</code>、<code>.env.example</code> 和 GitHub API，来源逐条列在文末。真实行为以它仓库的最新代码为准，我读到的版本是 <code>0.3.0</code>。</p>
<h2 id="一-同一套假设-两种实现"><a class="h-anchor" href="#一-同一套假设-两种实现">#</a>一、同一套假设，两种实现</h2>
<div class="table-wrap"><table><thead><tr><th>维度</th><th>Rin</th><th>这套站</th></tr></thead><tbody><tr><td>前端</td><td>Pages + React 18.2 + Tailwind 3.4 + Vite 6</td><td>Worker 直出 HTML，无前端框架</td></tr><tr><td>后端</td><td>Workers + <strong>Hono 4.12</strong></td><td>单 Worker，手写路由分发</td></tr><tr><td>数据库</td><td>D1 + Drizzle ORM 0.30 + drizzle-kit</td><td>D1 裸查，<code>prepare().bind()</code></td></tr><tr><td>图片</td><td>R2 / S3 直传（<code>aws4fetch</code>），生成链接</td><td>上传直传、读取走 <code>/img/</code> 代理、SVG 单独沙箱</td></tr><tr><td>构建</td><td>Turbo 1.13 + Bun 1.3 工作区</td><td>近乎零构建，<code>build:sri</code> 只算内容哈希</td></tr><tr><td>Markdown</td><td>unified / remark / rehype 管线</td><td>自研渲染器 <code>public/md.js</code>，622 行</td></tr><tr><td>XSS 防护</td><td><code>rehype-sanitize</code>（成熟库）</td><td>自研白名单 + 先转义后拼装，不引 sanitize</td></tr><tr><td>认证</td><td>GitHub OAuth + 账号密码，首个注册者即管理员</td><td>单管理员登录格 + OAuth 回调</td></tr><tr><td>部署</td><td><code>bun run deploy</code>：建 D1、跑迁移、部署前后端</td><td><code>npm run deploy</code>：先全量单测，再 <code>wrangler deploy</code></td></tr></tbody></table></div>
<p>先说一个容易看错的地方：<strong>Rin 的后端是 Hono，不是 Elysia。</strong> 我在别的资料里见过把它写成 Elysia 的说法，<code>server/package.json</code> 里写的是 <code>&quot;hono&quot;: &quot;^4.12.2&quot;</code>。这类错误在技术对比里很常见，也是我为什么把每条来源都列出来的原因。</p>
<p>依赖数量那一行值得停一下。57 个运行时依赖对 0，看起来像&quot;谁更克制&quot;的比拼，其实不是。Rin 要开箱支持多用户、i18n、Monaco 编辑器、Mermaid、图片处理、S3 兼容存储，这些能力本身就意味着一堆包。<strong>我的 0 依赖不是因为更聪明，是因为我把这些能力全砍掉了</strong>——没有多用户、没有 i18n、没有富文本编辑器、图片处理用 <code>sharp</code> 在构建期做掉。</p>
<p>0 依赖换来的东西是具体的：运行时没有供应链面（构建期还剩 3 个，见上表），升级不跟任何上游 breaking change，出问题时栈里只有我自己写的代码。代价同样具体：所有轮子都得自己造，而且<strong>没人替我修</strong>。</p>
<h3 id="关于-drizzle-的那点讽刺"><a class="h-anchor" href="#关于-drizzle-的那点讽刺">#</a>关于 Drizzle 的那点讽刺</h3>
<p>有一层对比我一开始写错了，得先纠正。</p>
<p>Rin 用 drizzle-kit 管迁移（<code>db:gen</code> → 生成 SQL → 随部署执行）。我的站踩过一个坑：本地 D1 和远端 D1 是<strong>两个实例</strong>，<code>schema.sql</code> 和 migrations 各描述一遍表结构，漂移过一次（<code>friends</code> 表缺 <code>http_status</code> / <code>latency_ms</code>，线上却有三个索引没记），详见<a href="/p/d1-no-such-table">no such table 那篇</a>。</p>
<p>直觉结论是&quot;用 ORM 也没用&quot;，但这句话不准确。Drizzle 解决的是<strong>schema 只有一处描述</strong>，这恰好是我那类漂移的根因；它不解决的是&quot;两个实例、两份状态&quot;。后者跟 ORM 无关，任何工具都替不了。</p>
<p>我最后做的是在 <code>node:sqlite</code> 内存库重放全部迁移、比对建出来的结构（<code>scripts/test-schema.mjs</code>）。这件事 Drizzle 用类型系统做了一半，我用运行时比对做另一半。<strong>不是替代关系，是同一件事的两个手工版本。</strong></p>
<h2 id="二-功能几乎一一对应-差别在-你怎么知道它坏了"><a class="h-anchor" href="#二-功能几乎一一对应-差别在-你怎么知道它坏了">#</a>二、功能几乎一一对应，差别在&quot;你怎么知道它坏了&quot;</h2>
<p>Rin 的 README 列的每一条，我这边几乎都有对应实现。四组摆在一起看，分野就出来了：</p>
<div class="table-wrap"><table><thead><tr><th>功能</th><th>Rin 的表述</th><th>我这边的表述</th></tr></thead><tbody><tr><td>自动保存</td><td>&quot;Local drafts are saved automatically in real-time, with isolation between different articles&quot;</td><td>本地直写不防抖、云端 3 秒单句柄、响应带版本号才清 dirty</td></tr><tr><td>友链检测</td><td>&quot;The backend automatically checks link availability every 20 minutes&quot;</td><td>50 次 fetch 是累计计数、403 与 530 分三态、同 zone 回 522</td></tr><tr><td>图片</td><td>&quot;Drag-and-drop or paste images to upload directly to S3-compatible storage, with automatic link generation&quot;</td><td><code>/img/</code> 代理、key 白名单、SVG 沙箱的 CSP 与 content-type 判定</td></tr><tr><td>评论</td><td>&quot;Reply to comments or moderate them with delete functionality&quot;</td><td>蜜罐 + Turnstile + D1 三层按成本排序 + 响应出口脱敏</td></tr></tbody></table></div>
<p>左边是<strong>功能声明</strong>，右边是<strong>失效条件</strong>。</p>
<p>差别不在谁写得好看。功能声明回答&quot;它能不能用&quot;，失效条件回答&quot;它什么时候不能用、不能用的时候长什么样&quot;。后者才是半夜被叫醒时你需要的东西。</p>
<p>举一个最小的例子。Rin 的友链检测写&quot;每 20 分钟检查一次可用性&quot;，这句话完全正确，也完全不够用。我的那版里，三个问题必须先有答案才能写代码：</p>
<ul><li><strong>50 次 fetch 是累计计数还是并发计数？</strong> Workers 单次 invocation 的 subrequest 上限是 50（免费计划），付费计划高得多，但免费额度才是 cron 的真实约束。计数是累计的——包括本函数之前发过的请求。所以必须串行发、自己数，到 40 就停，留 10 次余量。</li><li><strong>403 算挂了吗？</strong> 不算，但也不能当&quot;正常&quot;。很多站开了 WAF，机器人访问一律 403，人访问正常。所以状态不是二分，是三态：<code>0</code> 网络层没通、<code>1</code> 拿到 2xx/3xx、<code>2</code> 拿到了响应但状态异常。403 落进 <code>2</code>，跟&quot;连不上&quot;的 <code>0</code> 分开——否则半个友链圈都会被判成挂。</li><li><strong>同 zone 的请求会怎样？</strong> 会回 522，实测 37ms 就返回。Worker 请求自己所在的 zone，走的是同一套边缘逻辑，超时就自己咬自己。所以自己域名必须先排除，不能靠超时兜。</li></ul>
<p>这三条都不在&quot;每 20 分钟检查一次&quot;这句话里，但每一条都能让那个 cron 变成噪音源或者永久失效。</p>
<p>反过来说，Rin 那边没有这些记录，<strong>不代表它没处理</strong>——它可能有更简洁的实现，只是没写进 README。我读不到它的内部判断，就不替它下结论。</p>
<h2 id="三-质量保障-他守代码正确性-我守线上现象"><a class="h-anchor" href="#三-质量保障-他守代码正确性-我守线上现象">#</a>三、质量保障：他守代码正确性，我守线上现象</h2>
<p>这一节必须先说清楚：<strong>Rin 的 CI 比我完整，这是事实，不是客套。</strong></p>
<p>它的四条 workflow 分工明确：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">ci.yml      → tsc 类型检查 + 格式校验
test.yml    → server + client 全量测试，带覆盖率（lcov）
build.yml   → 构建，触发部署
deploy.yml  → 部署到 Pages + Workers</code></pre></div>
<p>加上 <code>turbo check</code> / <code>turbo format:check</code> / <code>bun test --coverage</code>，这是工程化该有的样子。我的站没有类型检查（纯 JS）、没有覆盖率统计、没有 client/server 分层测试——因为我没有 client/server 之分。</p>
<p>但两边断言覆盖的东西不重叠，这点值得说清：</p>
<div class="table-wrap"><table><thead><tr><th></th><th>Rin 的断言覆盖</th><th>我的断言覆盖</th></tr></thead><tbody><tr><td>对象</td><td>代码行为</td><td>线上现象</td></tr><tr><td>例子</td><td>函数返回值、组件渲染、API 响应体</td><td><code>isPartOf</code> 指向自己的 URL、<code>--muted</code> 对比度 4.16、sticky 包含块 336px</td></tr><tr><td>失败形态</td><td>测试变红</td><td><strong>测试照绿，线上悄悄不对</strong></td></tr><tr><td>谁先发现</td><td>开发者，提交前</td><td>我，几周后，靠抓 HTML</td></tr></tbody></table></div>
<p>第三行是关键。<code>isPartOf</code> 自指那件事，所有单测都是绿的——那个字段确实输出了、语法确实合法、URL 确实能打开。它错在<strong>语义</strong>，而语义不在任何单测的断言范围内。同类还有：CLS 0.0176（页面能正常打开）、sticky 失效（目录还在，只是不吸顶）、subrequest 计数取在派发那一刻（日志里有值，只是值是 0）。</p>
<p>这些错误的共同点是<strong>不会让任何测试变红</strong>。它们需要一个更笨的东西盯着：把线上 HTML 抓下来，用正则和字符串比对。</p>
<p>我的那套断言里，最土的一条是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">ok</span>(!art.isPartOf.url.<span class="tok-f">includes</span>(art.url.<span class="tok-f">split</span>(<span class="tok-s">&#39;/p/&#39;</span>)[<span class="tok-n">1</span>]), <span class="tok-s">&#39;url 不能包含自己的 slug&#39;</span>);</code></pre></div>
<p>它断的不是&quot;等于 <code>/series/xxx</code>&quot;，而是&quot;不能包含自己的 slug&quot;。前者会随实现漂移，后者断的是错误形状——系列页地址怎么改，自指永远违反这一条。这个思路和&quot;只测函数返回值&quot;是两种世界观：一个假设未来不会变，一个假设实现一定会变。</p>
<p><strong>两边是互补关系，不是替代。</strong> 如果哪天要把这两套合并，正确顺序是：先用他的类型和单测把代码正确性焊死，再用我的线上断言抓语义和回归。反过来不成立——线上断言抓不到逻辑分支，单测也抓不到语义错误。</p>
<h2 id="四-值得抄的一处-配置优先级"><a class="h-anchor" href="#四-值得抄的一处-配置优先级">#</a>四、值得抄的一处：配置优先级</h2>
<p><code>.env.example</code> 这个文件，绝大多数项目写得敷衍。Rin 这份值得单独拿出来说。</p>
<p>三点：</p>
<p><strong>一、分区注释。</strong> 文件按&quot;站点配置 / 后端配置 / 敏感配置 / 数据库配置&quot;分块，每块之间用 <code># ====</code> 隔开。看一遍就知道哪几项必填、哪几项可以留空。</p>
<p><strong>二、每项都写明默认值。</strong> 不是&quot;留空则用默认&quot;，而是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text"># 网站描述（默认：A lightweight personal blogging system）
# DESCRIPTION=A lightweight personal blogging system</code></pre></div>
<p>注释行被 <code>#</code> 掉了，所以不填就是默认；要看默认值是什么，直接读被注释掉那一行。这比&quot;默认值见文档&quot;少一次跳转。</p>
<p><strong>三、配置优先级写明白了。</strong></p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text"># 配置优先级：设置页面 &gt; 环境变量 &gt; 默认值</code></pre></div>
<p>这一行是整份文件里最有价值的。它回答了&quot;我改了环境变量为什么没生效&quot;——因为设置页面的值优先。我见过太多项目在这一层含糊，最后所有人都在猜。</p>
<p><strong>我的站现在是环境变量优先，且只有环境变量。</strong> 单人维护时这没问题：改配置就是改 <code>wrangler.jsonc</code> 再部署。但如果哪天开放给第二个人用，&quot;环境变量压过设置页&quot;就会变成一个反复解释的坑——用户在后台改了站名，刷新发现没变，因为 <code>.env</code> 里写死了。</p>
<p>这条我记下来了，暂时不改。它是&quot;开放给第二个人&quot;这个前提才成立的重构，不是现在该做的事。</p>
<h2 id="五-不能抄的一处-第一个注册的人就是管理员"><a class="h-anchor" href="#五-不能抄的一处-第一个注册的人就是管理员">#</a>五、不能抄的一处：第一个注册的人就是管理员</h2>
<p>Rin 的 README 写得很明白：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">The first registered user becomes an administrator,
while subsequent users join as regular members.</code></pre></div>
<p>对一个自己部署、域名只有自己知道的实例来说，这个设计没问题——第一个注册的就是你。但它的前提是&quot;部署完立刻去注册&quot;。</p>
<p><code>.env.example</code> 里还有第二层：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text"># 管理员账号密码（用于账号密码登录，如果不配置 GitHub OAuth 则必须设置）
# 默认账号: admin
# 默认密码: admin123
ADMIN_USERNAME=admin
ADMIN_PASSWORD=admin123
...
JWT_SECRET=your-jwt-secret-key</code></pre></div>
<p>要说得精确：<strong>这些是模板默认值，不是泄露的真实密钥。</strong> 文件头也注明了&quot;敏感配置（会被加密存储）&quot;，说明这些值落库时会加密。这不是安全漏洞，是一个<strong>默认凭据</strong>。</p>
<p>但默认凭据的风险是具体的：部署者如果没配 GitHub OAuth、也没改这两行，实例就是&quot;admin / admin123 可登录 + JWT 密钥为公开字符串&quot;。对一个公网可达的地址，这等于把管理员席位放在门口。</p>
<p>组合起来更要注意：<strong>首位注册者即管理员</strong> + <strong>默认凭据可用</strong>。如果站点先被人发现、后被你注册，两个入口都通向同一个位置。</p>
<p>我的站没有这个面，因为<strong>根本没有注册入口</strong>：单管理员，账号在环境变量里，登录格只认那一个。少一个功能，也少一整类风险。</p>
<p>这不是说 Rin 做得差。开源项目要开箱即用，默认值必须存在，否则新人第一步就卡住。&quot;默认值 + 文档警告&quot;是标准做法，我只是在说：<strong>这套默认值不能原样搬到公网</strong>。抄之前先看清它假设了什么。</p>
<h2 id="六-明说的没做"><a class="h-anchor" href="#六-明说的没做">#</a>六、明说的没做</h2>
<p>这篇的边界比正文重要，因为它是二手观察：</p>
<div class="table-wrap"><table><thead><tr><th>没做</th><th>原因</th><th>影响</th></tr></thead><tbody><tr><td>部署运行 Rin</td><td>只读公开文件</td><td>性能、真实交互、边界行为都未验证</td></tr><tr><td>跑它的测试套件</td><td>没 clone</td><td>不知道覆盖率具体百分比，只知道有 lcov 输出</td></tr><tr><td>做性能对比</td><td>页面结构、请求数、功能集都不同</td><td>比 LCP 或 TTFB 不公平，结论不可用</td></tr><tr><td>验证&quot;Rin 当脚手架 + 接我的渲染器&quot;</td><td>没做</td><td>这条只是可行性推断，不是实测结论</td></tr><tr><td>逐条对照功能实现</td><td>只读了 README 与两个 <code>package.json</code></td><td>它可能有更完善的实现，只是没写进文档</td></tr></tbody></table></div>
<p>还有一条要主动交代：<strong>star 数、依赖数量、代码行数都是 2026-11-23 的快照。</strong> Rin 在活跃维护（最后 push 11-15），我这边也在改，这些数字半年后都会过期。写对比文最危险的地方就是把快照当常量。</p>
<p>最后是一个判断，不是事实：Rin 的 README 回答&quot;它能做什么&quot;，这套站的十几篇文章回答&quot;它什么时候会坏&quot;。前者决定你要不要用，后者决定你用起来会不会半夜被叫醒。两个问题都重要，只是问的人不同。</p>
<h2 id="怎么自己复核"><a class="h-anchor" href="#怎么自己复核">#</a>怎么自己复核</h2>
<p>所有引用都能在这几个位置找到，不用信我：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 技术栈与功能清单</span>
https:<span class="tok-c">//github.com/openRin/Rin/blob/main/README.md</span>

<span class="tok-c"># 多包结构、Turbo、Bun、部署脚本</span>
https:<span class="tok-c">//github.com/openRin/Rin/blob/main/package.json</span>
<span class="tok-c"># server 15 个运行时依赖，Hono 而非 Elysia</span>
https:<span class="tok-c">//github.com/openRin/Rin/blob/main/server/package.json</span>
<span class="tok-c"># client 42 个运行时依赖，含 rehype-sanitize</span>
https:<span class="tok-c">//github.com/openRin/Rin/blob/main/client/package.json</span>

<span class="tok-c"># 配置优先级、默认凭据</span>
https:<span class="tok-c">//github.com/openRin/Rin/blob/main/.env.example</span>

<span class="tok-c"># star / license / 最后提交时间</span>
https:<span class="tok-c">//api.github.com/repos/openRin/Rin</span></code></pre></div>
<p>我这边对应的数字是现成的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> -e <span class="tok-s">&quot;console.log(require(&#39;./package.json&#39;).dependencies)&quot;</span>   <span class="tok-c"># undefined（没有这个字段）</span>
wc -l src/*.js | tail -<span class="tok-n">1</span>                                        <span class="tok-c"># 8647</span>
<span class="tok-k">ls</span> src/*.js | wc -l                                             <span class="tok-c"># 30</span>
<span class="tok-k">node</span> scripts/check-pitfalls.mjs                                 <span class="tok-c"># 17 条断言与文档对账</span></code></pre></div>
<p><a class="tag-inline" href="/tag/cloudflare">#cloudflare</a> <a class="tag-inline" href="/tag/architecture">#architecture</a> <a class="tag-inline" href="/tag/comparison">#comparison</a> <a class="tag-inline" href="/tag/opensource">#opensource</a></p>', '', 'teardown', 'Rin 和本站押同一个假设：Pages 托管前端、Workers 跑后端、D1 存数据、R2 放图片。分野在三处——运行时依赖 15+42 vs 0；配置优先级"设置页>环境变量>默认值"可抄，首注册即管理员+admin/admin123 默认凭据不可抄；友链三态 0/1/2 里 403 落 2 不落 0。来源全是公开文件，未部署运行 Rin。',
        '', 0, 0, 0, 1, '2027-06-23 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '同一套 Cloudflare 全家桶，两种极端：Rin 与我自研站的三处分野', content = '## 结论

Rin 和这套站押的是同一个假设：Cloudflare Pages 托管前端、Workers 跑后端、D1 存数据、R2 放图片。都免服务器、免备案，都只需要一个指向 Cloudflare 的域名。

但两个项目的目标几乎是相反的。Rin 要的是"任何人一条命令开箱即用"，我要的是"每一行我都知道它在干什么"。

这个差别不体现在技术选型上——选型反而高度重合。它体现在**谁来保证它不悄悄坏**：Rin 的答案是类型系统和测试覆盖率，我的答案是十几个盯线上现象的断言。

先把硬数字摆出来，两边都来自各自仓库的公开文件：

| | Rin | 这套站 |
|---|---|---|
| 运行时依赖 | server 15 个 + client 42 个 | **0**（`package.json` 里没有这个字段） |
| 构建期依赖 | turbo、wrangler、typescript 等 | 3 个（`puppeteer-core` / `sharp` / `wrangler`） |
| 语言 | TypeScript，端到端共享类型 | 纯 JavaScript，无类型检查 |
| 代码规模 | Bun 工作区四包（client / server / packages / cli） | `src/` 30 个文件 8647 行 + `public/` 两个大文件 1139 行 |
| 协议 / 热度 | MIT，3151 star（2026-11-23 快照） | 私有仓库，18 篇线上文章 |

**我没有部署运行过 Rin。** 下面所有关于它的描述都来自 README、`package.json`、`.env.example` 和 GitHub API，来源逐条列在文末。真实行为以它仓库的最新代码为准，我读到的版本是 `0.3.0`。

## 一、同一套假设，两种实现

| 维度 | Rin | 这套站 |
|---|---|---|
| 前端 | Pages + React 18.2 + Tailwind 3.4 + Vite 6 | Worker 直出 HTML，无前端框架 |
| 后端 | Workers + **Hono 4.12** | 单 Worker，手写路由分发 |
| 数据库 | D1 + Drizzle ORM 0.30 + drizzle-kit | D1 裸查，`prepare().bind()` |
| 图片 | R2 / S3 直传（`aws4fetch`），生成链接 | 上传直传、读取走 `/img/` 代理、SVG 单独沙箱 |
| 构建 | Turbo 1.13 + Bun 1.3 工作区 | 近乎零构建，`build:sri` 只算内容哈希 |
| Markdown | unified / remark / rehype 管线 | 自研渲染器 `public/md.js`，622 行 |
| XSS 防护 | `rehype-sanitize`（成熟库） | 自研白名单 + 先转义后拼装，不引 sanitize |
| 认证 | GitHub OAuth + 账号密码，首个注册者即管理员 | 单管理员登录格 + OAuth 回调 |
| 部署 | `bun run deploy`：建 D1、跑迁移、部署前后端 | `npm run deploy`：先全量单测，再 `wrangler deploy` |

先说一个容易看错的地方：**Rin 的后端是 Hono，不是 Elysia。** 我在别的资料里见过把它写成 Elysia 的说法，`server/package.json` 里写的是 `"hono": "^4.12.2"`。这类错误在技术对比里很常见，也是我为什么把每条来源都列出来的原因。

依赖数量那一行值得停一下。57 个运行时依赖对 0，看起来像"谁更克制"的比拼，其实不是。Rin 要开箱支持多用户、i18n、Monaco 编辑器、Mermaid、图片处理、S3 兼容存储，这些能力本身就意味着一堆包。**我的 0 依赖不是因为更聪明，是因为我把这些能力全砍掉了**——没有多用户、没有 i18n、没有富文本编辑器、图片处理用 `sharp` 在构建期做掉。

0 依赖换来的东西是具体的：运行时没有供应链面（构建期还剩 3 个，见上表），升级不跟任何上游 breaking change，出问题时栈里只有我自己写的代码。代价同样具体：所有轮子都得自己造，而且**没人替我修**。

### 关于 Drizzle 的那点讽刺

有一层对比我一开始写错了，得先纠正。

Rin 用 drizzle-kit 管迁移（`db:gen` → 生成 SQL → 随部署执行）。我的站踩过一个坑：本地 D1 和远端 D1 是**两个实例**，`schema.sql` 和 migrations 各描述一遍表结构，漂移过一次（`friends` 表缺 `http_status` / `latency_ms`，线上却有三个索引没记），详见[no such table 那篇](/p/d1-no-such-table)。

直觉结论是"用 ORM 也没用"，但这句话不准确。Drizzle 解决的是**schema 只有一处描述**，这恰好是我那类漂移的根因；它不解决的是"两个实例、两份状态"。后者跟 ORM 无关，任何工具都替不了。

我最后做的是在 `node:sqlite` 内存库重放全部迁移、比对建出来的结构（`scripts/test-schema.mjs`）。这件事 Drizzle 用类型系统做了一半，我用运行时比对做另一半。**不是替代关系，是同一件事的两个手工版本。**

## 二、功能几乎一一对应，差别在"你怎么知道它坏了"

Rin 的 README 列的每一条，我这边几乎都有对应实现。四组摆在一起看，分野就出来了：

| 功能 | Rin 的表述 | 我这边的表述 |
|---|---|---|
| 自动保存 | "Local drafts are saved automatically in real-time, with isolation between different articles" | 本地直写不防抖、云端 3 秒单句柄、响应带版本号才清 dirty |
| 友链检测 | "The backend automatically checks link availability every 20 minutes" | 50 次 fetch 是累计计数、403 与 530 分三态、同 zone 回 522 |
| 图片 | "Drag-and-drop or paste images to upload directly to S3-compatible storage, with automatic link generation" | `/img/` 代理、key 白名单、SVG 沙箱的 CSP 与 content-type 判定 |
| 评论 | "Reply to comments or moderate them with delete functionality" | 蜜罐 + Turnstile + D1 三层按成本排序 + 响应出口脱敏 |

左边是**功能声明**，右边是**失效条件**。

差别不在谁写得好看。功能声明回答"它能不能用"，失效条件回答"它什么时候不能用、不能用的时候长什么样"。后者才是半夜被叫醒时你需要的东西。

举一个最小的例子。Rin 的友链检测写"每 20 分钟检查一次可用性"，这句话完全正确，也完全不够用。我的那版里，三个问题必须先有答案才能写代码：

- **50 次 fetch 是累计计数还是并发计数？** Workers 单次 invocation 的 subrequest 上限是 50（免费计划），付费计划高得多，但免费额度才是 cron 的真实约束。计数是累计的——包括本函数之前发过的请求。所以必须串行发、自己数，到 40 就停，留 10 次余量。
- **403 算挂了吗？** 不算，但也不能当"正常"。很多站开了 WAF，机器人访问一律 403，人访问正常。所以状态不是二分，是三态：`0` 网络层没通、`1` 拿到 2xx/3xx、`2` 拿到了响应但状态异常。403 落进 `2`，跟"连不上"的 `0` 分开——否则半个友链圈都会被判成挂。
- **同 zone 的请求会怎样？** 会回 522，实测 37ms 就返回。Worker 请求自己所在的 zone，走的是同一套边缘逻辑，超时就自己咬自己。所以自己域名必须先排除，不能靠超时兜。

这三条都不在"每 20 分钟检查一次"这句话里，但每一条都能让那个 cron 变成噪音源或者永久失效。

反过来说，Rin 那边没有这些记录，**不代表它没处理**——它可能有更简洁的实现，只是没写进 README。我读不到它的内部判断，就不替它下结论。

## 三、质量保障：他守代码正确性，我守线上现象

这一节必须先说清楚：**Rin 的 CI 比我完整，这是事实，不是客套。**

它的四条 workflow 分工明确：

```text
ci.yml      → tsc 类型检查 + 格式校验
test.yml    → server + client 全量测试，带覆盖率（lcov）
build.yml   → 构建，触发部署
deploy.yml  → 部署到 Pages + Workers
```

加上 `turbo check` / `turbo format:check` / `bun test --coverage`，这是工程化该有的样子。我的站没有类型检查（纯 JS）、没有覆盖率统计、没有 client/server 分层测试——因为我没有 client/server 之分。

但两边断言覆盖的东西不重叠，这点值得说清：

| | Rin 的断言覆盖 | 我的断言覆盖 |
|---|---|---|
| 对象 | 代码行为 | 线上现象 |
| 例子 | 函数返回值、组件渲染、API 响应体 | `isPartOf` 指向自己的 URL、`--muted` 对比度 4.16、sticky 包含块 336px |
| 失败形态 | 测试变红 | **测试照绿，线上悄悄不对** |
| 谁先发现 | 开发者，提交前 | 我，几周后，靠抓 HTML |

第三行是关键。`isPartOf` 自指那件事，所有单测都是绿的——那个字段确实输出了、语法确实合法、URL 确实能打开。它错在**语义**，而语义不在任何单测的断言范围内。同类还有：CLS 0.0176（页面能正常打开）、sticky 失效（目录还在，只是不吸顶）、subrequest 计数取在派发那一刻（日志里有值，只是值是 0）。

这些错误的共同点是**不会让任何测试变红**。它们需要一个更笨的东西盯着：把线上 HTML 抓下来，用正则和字符串比对。

我的那套断言里，最土的一条是：

```js
ok(!art.isPartOf.url.includes(art.url.split(''/p/'')[1]), ''url 不能包含自己的 slug'');
```

它断的不是"等于 `/series/xxx`"，而是"不能包含自己的 slug"。前者会随实现漂移，后者断的是错误形状——系列页地址怎么改，自指永远违反这一条。这个思路和"只测函数返回值"是两种世界观：一个假设未来不会变，一个假设实现一定会变。

**两边是互补关系，不是替代。** 如果哪天要把这两套合并，正确顺序是：先用他的类型和单测把代码正确性焊死，再用我的线上断言抓语义和回归。反过来不成立——线上断言抓不到逻辑分支，单测也抓不到语义错误。

## 四、值得抄的一处：配置优先级

`.env.example` 这个文件，绝大多数项目写得敷衍。Rin 这份值得单独拿出来说。

三点：

**一、分区注释。** 文件按"站点配置 / 后端配置 / 敏感配置 / 数据库配置"分块，每块之间用 `# ====` 隔开。看一遍就知道哪几项必填、哪几项可以留空。

**二、每项都写明默认值。** 不是"留空则用默认"，而是：

```text
# 网站描述（默认：A lightweight personal blogging system）
# DESCRIPTION=A lightweight personal blogging system
```

注释行被 `#` 掉了，所以不填就是默认；要看默认值是什么，直接读被注释掉那一行。这比"默认值见文档"少一次跳转。

**三、配置优先级写明白了。**

```text
# 配置优先级：设置页面 > 环境变量 > 默认值
```

这一行是整份文件里最有价值的。它回答了"我改了环境变量为什么没生效"——因为设置页面的值优先。我见过太多项目在这一层含糊，最后所有人都在猜。

**我的站现在是环境变量优先，且只有环境变量。** 单人维护时这没问题：改配置就是改 `wrangler.jsonc` 再部署。但如果哪天开放给第二个人用，"环境变量压过设置页"就会变成一个反复解释的坑——用户在后台改了站名，刷新发现没变，因为 `.env` 里写死了。

这条我记下来了，暂时不改。它是"开放给第二个人"这个前提才成立的重构，不是现在该做的事。

## 五、不能抄的一处：第一个注册的人就是管理员

Rin 的 README 写得很明白：

```text
The first registered user becomes an administrator,
while subsequent users join as regular members.
```

对一个自己部署、域名只有自己知道的实例来说，这个设计没问题——第一个注册的就是你。但它的前提是"部署完立刻去注册"。

`.env.example` 里还有第二层：

```text
# 管理员账号密码（用于账号密码登录，如果不配置 GitHub OAuth 则必须设置）
# 默认账号: admin
# 默认密码: admin123
ADMIN_USERNAME=admin
ADMIN_PASSWORD=admin123
...
JWT_SECRET=your-jwt-secret-key
```

要说得精确：**这些是模板默认值，不是泄露的真实密钥。** 文件头也注明了"敏感配置（会被加密存储）"，说明这些值落库时会加密。这不是安全漏洞，是一个**默认凭据**。

但默认凭据的风险是具体的：部署者如果没配 GitHub OAuth、也没改这两行，实例就是"admin / admin123 可登录 + JWT 密钥为公开字符串"。对一个公网可达的地址，这等于把管理员席位放在门口。

组合起来更要注意：**首位注册者即管理员** + **默认凭据可用**。如果站点先被人发现、后被你注册，两个入口都通向同一个位置。

我的站没有这个面，因为**根本没有注册入口**：单管理员，账号在环境变量里，登录格只认那一个。少一个功能，也少一整类风险。

这不是说 Rin 做得差。开源项目要开箱即用，默认值必须存在，否则新人第一步就卡住。"默认值 + 文档警告"是标准做法，我只是在说：**这套默认值不能原样搬到公网**。抄之前先看清它假设了什么。

## 六、明说的没做

这篇的边界比正文重要，因为它是二手观察：

| 没做 | 原因 | 影响 |
|---|---|---|
| 部署运行 Rin | 只读公开文件 | 性能、真实交互、边界行为都未验证 |
| 跑它的测试套件 | 没 clone | 不知道覆盖率具体百分比，只知道有 lcov 输出 |
| 做性能对比 | 页面结构、请求数、功能集都不同 | 比 LCP 或 TTFB 不公平，结论不可用 |
| 验证"Rin 当脚手架 + 接我的渲染器" | 没做 | 这条只是可行性推断，不是实测结论 |
| 逐条对照功能实现 | 只读了 README 与两个 `package.json` | 它可能有更完善的实现，只是没写进文档 |

还有一条要主动交代：**star 数、依赖数量、代码行数都是 2026-11-23 的快照。** Rin 在活跃维护（最后 push 11-15），我这边也在改，这些数字半年后都会过期。写对比文最危险的地方就是把快照当常量。

最后是一个判断，不是事实：Rin 的 README 回答"它能做什么"，这套站的十几篇文章回答"它什么时候会坏"。前者决定你要不要用，后者决定你用起来会不会半夜被叫醒。两个问题都重要，只是问的人不同。

## 怎么自己复核

所有引用都能在这几个位置找到，不用信我：

```bash
# 技术栈与功能清单
https://github.com/openRin/Rin/blob/main/README.md

# 多包结构、Turbo、Bun、部署脚本
https://github.com/openRin/Rin/blob/main/package.json
# server 15 个运行时依赖，Hono 而非 Elysia
https://github.com/openRin/Rin/blob/main/server/package.json
# client 42 个运行时依赖，含 rehype-sanitize
https://github.com/openRin/Rin/blob/main/client/package.json

# 配置优先级、默认凭据
https://github.com/openRin/Rin/blob/main/.env.example

# star / license / 最后提交时间
https://api.github.com/repos/openRin/Rin
```

我这边对应的数字是现成的：

```bash
node -e "console.log(require(''./package.json'').dependencies)"   # undefined（没有这个字段）
wc -l src/*.js | tail -1                                        # 8647
ls src/*.js | wc -l                                             # 30
node scripts/check-pitfalls.mjs                                 # 17 条断言与文档对账
```

#cloudflare #architecture #comparison #opensource
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>Rin 和这套站押的是同一个假设：Cloudflare Pages 托管前端、Workers 跑后端、D1 存数据、R2 放图片。都免服务器、免备案，都只需要一个指向 Cloudflare 的域名。</p>
<p>但两个项目的目标几乎是相反的。Rin 要的是&quot;任何人一条命令开箱即用&quot;，我要的是&quot;每一行我都知道它在干什么&quot;。</p>
<p>这个差别不体现在技术选型上——选型反而高度重合。它体现在<strong>谁来保证它不悄悄坏</strong>：Rin 的答案是类型系统和测试覆盖率，我的答案是十几个盯线上现象的断言。</p>
<p>先把硬数字摆出来，两边都来自各自仓库的公开文件：</p>
<div class="table-wrap"><table><thead><tr><th></th><th>Rin</th><th>这套站</th></tr></thead><tbody><tr><td>运行时依赖</td><td>server 15 个 + client 42 个</td><td><strong>0</strong>（<code>package.json</code> 里没有这个字段）</td></tr><tr><td>构建期依赖</td><td>turbo、wrangler、typescript 等</td><td>3 个（<code>puppeteer-core</code> / <code>sharp</code> / <code>wrangler</code>）</td></tr><tr><td>语言</td><td>TypeScript，端到端共享类型</td><td>纯 JavaScript，无类型检查</td></tr><tr><td>代码规模</td><td>Bun 工作区四包（client / server / packages / cli）</td><td><code>src/</code> 30 个文件 8647 行 + <code>public/</code> 两个大文件 1139 行</td></tr><tr><td>协议 / 热度</td><td>MIT，3151 star（2026-11-23 快照）</td><td>私有仓库，18 篇线上文章</td></tr></tbody></table></div>
<p><strong>我没有部署运行过 Rin。</strong> 下面所有关于它的描述都来自 README、<code>package.json</code>、<code>.env.example</code> 和 GitHub API，来源逐条列在文末。真实行为以它仓库的最新代码为准，我读到的版本是 <code>0.3.0</code>。</p>
<h2 id="一-同一套假设-两种实现"><a class="h-anchor" href="#一-同一套假设-两种实现">#</a>一、同一套假设，两种实现</h2>
<div class="table-wrap"><table><thead><tr><th>维度</th><th>Rin</th><th>这套站</th></tr></thead><tbody><tr><td>前端</td><td>Pages + React 18.2 + Tailwind 3.4 + Vite 6</td><td>Worker 直出 HTML，无前端框架</td></tr><tr><td>后端</td><td>Workers + <strong>Hono 4.12</strong></td><td>单 Worker，手写路由分发</td></tr><tr><td>数据库</td><td>D1 + Drizzle ORM 0.30 + drizzle-kit</td><td>D1 裸查，<code>prepare().bind()</code></td></tr><tr><td>图片</td><td>R2 / S3 直传（<code>aws4fetch</code>），生成链接</td><td>上传直传、读取走 <code>/img/</code> 代理、SVG 单独沙箱</td></tr><tr><td>构建</td><td>Turbo 1.13 + Bun 1.3 工作区</td><td>近乎零构建，<code>build:sri</code> 只算内容哈希</td></tr><tr><td>Markdown</td><td>unified / remark / rehype 管线</td><td>自研渲染器 <code>public/md.js</code>，622 行</td></tr><tr><td>XSS 防护</td><td><code>rehype-sanitize</code>（成熟库）</td><td>自研白名单 + 先转义后拼装，不引 sanitize</td></tr><tr><td>认证</td><td>GitHub OAuth + 账号密码，首个注册者即管理员</td><td>单管理员登录格 + OAuth 回调</td></tr><tr><td>部署</td><td><code>bun run deploy</code>：建 D1、跑迁移、部署前后端</td><td><code>npm run deploy</code>：先全量单测，再 <code>wrangler deploy</code></td></tr></tbody></table></div>
<p>先说一个容易看错的地方：<strong>Rin 的后端是 Hono，不是 Elysia。</strong> 我在别的资料里见过把它写成 Elysia 的说法，<code>server/package.json</code> 里写的是 <code>&quot;hono&quot;: &quot;^4.12.2&quot;</code>。这类错误在技术对比里很常见，也是我为什么把每条来源都列出来的原因。</p>
<p>依赖数量那一行值得停一下。57 个运行时依赖对 0，看起来像&quot;谁更克制&quot;的比拼，其实不是。Rin 要开箱支持多用户、i18n、Monaco 编辑器、Mermaid、图片处理、S3 兼容存储，这些能力本身就意味着一堆包。<strong>我的 0 依赖不是因为更聪明，是因为我把这些能力全砍掉了</strong>——没有多用户、没有 i18n、没有富文本编辑器、图片处理用 <code>sharp</code> 在构建期做掉。</p>
<p>0 依赖换来的东西是具体的：运行时没有供应链面（构建期还剩 3 个，见上表），升级不跟任何上游 breaking change，出问题时栈里只有我自己写的代码。代价同样具体：所有轮子都得自己造，而且<strong>没人替我修</strong>。</p>
<h3 id="关于-drizzle-的那点讽刺"><a class="h-anchor" href="#关于-drizzle-的那点讽刺">#</a>关于 Drizzle 的那点讽刺</h3>
<p>有一层对比我一开始写错了，得先纠正。</p>
<p>Rin 用 drizzle-kit 管迁移（<code>db:gen</code> → 生成 SQL → 随部署执行）。我的站踩过一个坑：本地 D1 和远端 D1 是<strong>两个实例</strong>，<code>schema.sql</code> 和 migrations 各描述一遍表结构，漂移过一次（<code>friends</code> 表缺 <code>http_status</code> / <code>latency_ms</code>，线上却有三个索引没记），详见<a href="/p/d1-no-such-table">no such table 那篇</a>。</p>
<p>直觉结论是&quot;用 ORM 也没用&quot;，但这句话不准确。Drizzle 解决的是<strong>schema 只有一处描述</strong>，这恰好是我那类漂移的根因；它不解决的是&quot;两个实例、两份状态&quot;。后者跟 ORM 无关，任何工具都替不了。</p>
<p>我最后做的是在 <code>node:sqlite</code> 内存库重放全部迁移、比对建出来的结构（<code>scripts/test-schema.mjs</code>）。这件事 Drizzle 用类型系统做了一半，我用运行时比对做另一半。<strong>不是替代关系，是同一件事的两个手工版本。</strong></p>
<h2 id="二-功能几乎一一对应-差别在-你怎么知道它坏了"><a class="h-anchor" href="#二-功能几乎一一对应-差别在-你怎么知道它坏了">#</a>二、功能几乎一一对应，差别在&quot;你怎么知道它坏了&quot;</h2>
<p>Rin 的 README 列的每一条，我这边几乎都有对应实现。四组摆在一起看，分野就出来了：</p>
<div class="table-wrap"><table><thead><tr><th>功能</th><th>Rin 的表述</th><th>我这边的表述</th></tr></thead><tbody><tr><td>自动保存</td><td>&quot;Local drafts are saved automatically in real-time, with isolation between different articles&quot;</td><td>本地直写不防抖、云端 3 秒单句柄、响应带版本号才清 dirty</td></tr><tr><td>友链检测</td><td>&quot;The backend automatically checks link availability every 20 minutes&quot;</td><td>50 次 fetch 是累计计数、403 与 530 分三态、同 zone 回 522</td></tr><tr><td>图片</td><td>&quot;Drag-and-drop or paste images to upload directly to S3-compatible storage, with automatic link generation&quot;</td><td><code>/img/</code> 代理、key 白名单、SVG 沙箱的 CSP 与 content-type 判定</td></tr><tr><td>评论</td><td>&quot;Reply to comments or moderate them with delete functionality&quot;</td><td>蜜罐 + Turnstile + D1 三层按成本排序 + 响应出口脱敏</td></tr></tbody></table></div>
<p>左边是<strong>功能声明</strong>，右边是<strong>失效条件</strong>。</p>
<p>差别不在谁写得好看。功能声明回答&quot;它能不能用&quot;，失效条件回答&quot;它什么时候不能用、不能用的时候长什么样&quot;。后者才是半夜被叫醒时你需要的东西。</p>
<p>举一个最小的例子。Rin 的友链检测写&quot;每 20 分钟检查一次可用性&quot;，这句话完全正确，也完全不够用。我的那版里，三个问题必须先有答案才能写代码：</p>
<ul><li><strong>50 次 fetch 是累计计数还是并发计数？</strong> Workers 单次 invocation 的 subrequest 上限是 50（免费计划），付费计划高得多，但免费额度才是 cron 的真实约束。计数是累计的——包括本函数之前发过的请求。所以必须串行发、自己数，到 40 就停，留 10 次余量。</li><li><strong>403 算挂了吗？</strong> 不算，但也不能当&quot;正常&quot;。很多站开了 WAF，机器人访问一律 403，人访问正常。所以状态不是二分，是三态：<code>0</code> 网络层没通、<code>1</code> 拿到 2xx/3xx、<code>2</code> 拿到了响应但状态异常。403 落进 <code>2</code>，跟&quot;连不上&quot;的 <code>0</code> 分开——否则半个友链圈都会被判成挂。</li><li><strong>同 zone 的请求会怎样？</strong> 会回 522，实测 37ms 就返回。Worker 请求自己所在的 zone，走的是同一套边缘逻辑，超时就自己咬自己。所以自己域名必须先排除，不能靠超时兜。</li></ul>
<p>这三条都不在&quot;每 20 分钟检查一次&quot;这句话里，但每一条都能让那个 cron 变成噪音源或者永久失效。</p>
<p>反过来说，Rin 那边没有这些记录，<strong>不代表它没处理</strong>——它可能有更简洁的实现，只是没写进 README。我读不到它的内部判断，就不替它下结论。</p>
<h2 id="三-质量保障-他守代码正确性-我守线上现象"><a class="h-anchor" href="#三-质量保障-他守代码正确性-我守线上现象">#</a>三、质量保障：他守代码正确性，我守线上现象</h2>
<p>这一节必须先说清楚：<strong>Rin 的 CI 比我完整，这是事实，不是客套。</strong></p>
<p>它的四条 workflow 分工明确：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">ci.yml      → tsc 类型检查 + 格式校验
test.yml    → server + client 全量测试，带覆盖率（lcov）
build.yml   → 构建，触发部署
deploy.yml  → 部署到 Pages + Workers</code></pre></div>
<p>加上 <code>turbo check</code> / <code>turbo format:check</code> / <code>bun test --coverage</code>，这是工程化该有的样子。我的站没有类型检查（纯 JS）、没有覆盖率统计、没有 client/server 分层测试——因为我没有 client/server 之分。</p>
<p>但两边断言覆盖的东西不重叠，这点值得说清：</p>
<div class="table-wrap"><table><thead><tr><th></th><th>Rin 的断言覆盖</th><th>我的断言覆盖</th></tr></thead><tbody><tr><td>对象</td><td>代码行为</td><td>线上现象</td></tr><tr><td>例子</td><td>函数返回值、组件渲染、API 响应体</td><td><code>isPartOf</code> 指向自己的 URL、<code>--muted</code> 对比度 4.16、sticky 包含块 336px</td></tr><tr><td>失败形态</td><td>测试变红</td><td><strong>测试照绿，线上悄悄不对</strong></td></tr><tr><td>谁先发现</td><td>开发者，提交前</td><td>我，几周后，靠抓 HTML</td></tr></tbody></table></div>
<p>第三行是关键。<code>isPartOf</code> 自指那件事，所有单测都是绿的——那个字段确实输出了、语法确实合法、URL 确实能打开。它错在<strong>语义</strong>，而语义不在任何单测的断言范围内。同类还有：CLS 0.0176（页面能正常打开）、sticky 失效（目录还在，只是不吸顶）、subrequest 计数取在派发那一刻（日志里有值，只是值是 0）。</p>
<p>这些错误的共同点是<strong>不会让任何测试变红</strong>。它们需要一个更笨的东西盯着：把线上 HTML 抓下来，用正则和字符串比对。</p>
<p>我的那套断言里，最土的一条是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">ok</span>(!art.isPartOf.url.<span class="tok-f">includes</span>(art.url.<span class="tok-f">split</span>(<span class="tok-s">&#39;/p/&#39;</span>)[<span class="tok-n">1</span>]), <span class="tok-s">&#39;url 不能包含自己的 slug&#39;</span>);</code></pre></div>
<p>它断的不是&quot;等于 <code>/series/xxx</code>&quot;，而是&quot;不能包含自己的 slug&quot;。前者会随实现漂移，后者断的是错误形状——系列页地址怎么改，自指永远违反这一条。这个思路和&quot;只测函数返回值&quot;是两种世界观：一个假设未来不会变，一个假设实现一定会变。</p>
<p><strong>两边是互补关系，不是替代。</strong> 如果哪天要把这两套合并，正确顺序是：先用他的类型和单测把代码正确性焊死，再用我的线上断言抓语义和回归。反过来不成立——线上断言抓不到逻辑分支，单测也抓不到语义错误。</p>
<h2 id="四-值得抄的一处-配置优先级"><a class="h-anchor" href="#四-值得抄的一处-配置优先级">#</a>四、值得抄的一处：配置优先级</h2>
<p><code>.env.example</code> 这个文件，绝大多数项目写得敷衍。Rin 这份值得单独拿出来说。</p>
<p>三点：</p>
<p><strong>一、分区注释。</strong> 文件按&quot;站点配置 / 后端配置 / 敏感配置 / 数据库配置&quot;分块，每块之间用 <code># ====</code> 隔开。看一遍就知道哪几项必填、哪几项可以留空。</p>
<p><strong>二、每项都写明默认值。</strong> 不是&quot;留空则用默认&quot;，而是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text"># 网站描述（默认：A lightweight personal blogging system）
# DESCRIPTION=A lightweight personal blogging system</code></pre></div>
<p>注释行被 <code>#</code> 掉了，所以不填就是默认；要看默认值是什么，直接读被注释掉那一行。这比&quot;默认值见文档&quot;少一次跳转。</p>
<p><strong>三、配置优先级写明白了。</strong></p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text"># 配置优先级：设置页面 &gt; 环境变量 &gt; 默认值</code></pre></div>
<p>这一行是整份文件里最有价值的。它回答了&quot;我改了环境变量为什么没生效&quot;——因为设置页面的值优先。我见过太多项目在这一层含糊，最后所有人都在猜。</p>
<p><strong>我的站现在是环境变量优先，且只有环境变量。</strong> 单人维护时这没问题：改配置就是改 <code>wrangler.jsonc</code> 再部署。但如果哪天开放给第二个人用，&quot;环境变量压过设置页&quot;就会变成一个反复解释的坑——用户在后台改了站名，刷新发现没变，因为 <code>.env</code> 里写死了。</p>
<p>这条我记下来了，暂时不改。它是&quot;开放给第二个人&quot;这个前提才成立的重构，不是现在该做的事。</p>
<h2 id="五-不能抄的一处-第一个注册的人就是管理员"><a class="h-anchor" href="#五-不能抄的一处-第一个注册的人就是管理员">#</a>五、不能抄的一处：第一个注册的人就是管理员</h2>
<p>Rin 的 README 写得很明白：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">The first registered user becomes an administrator,
while subsequent users join as regular members.</code></pre></div>
<p>对一个自己部署、域名只有自己知道的实例来说，这个设计没问题——第一个注册的就是你。但它的前提是&quot;部署完立刻去注册&quot;。</p>
<p><code>.env.example</code> 里还有第二层：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text"># 管理员账号密码（用于账号密码登录，如果不配置 GitHub OAuth 则必须设置）
# 默认账号: admin
# 默认密码: admin123
ADMIN_USERNAME=admin
ADMIN_PASSWORD=admin123
...
JWT_SECRET=your-jwt-secret-key</code></pre></div>
<p>要说得精确：<strong>这些是模板默认值，不是泄露的真实密钥。</strong> 文件头也注明了&quot;敏感配置（会被加密存储）&quot;，说明这些值落库时会加密。这不是安全漏洞，是一个<strong>默认凭据</strong>。</p>
<p>但默认凭据的风险是具体的：部署者如果没配 GitHub OAuth、也没改这两行，实例就是&quot;admin / admin123 可登录 + JWT 密钥为公开字符串&quot;。对一个公网可达的地址，这等于把管理员席位放在门口。</p>
<p>组合起来更要注意：<strong>首位注册者即管理员</strong> + <strong>默认凭据可用</strong>。如果站点先被人发现、后被你注册，两个入口都通向同一个位置。</p>
<p>我的站没有这个面，因为<strong>根本没有注册入口</strong>：单管理员，账号在环境变量里，登录格只认那一个。少一个功能，也少一整类风险。</p>
<p>这不是说 Rin 做得差。开源项目要开箱即用，默认值必须存在，否则新人第一步就卡住。&quot;默认值 + 文档警告&quot;是标准做法，我只是在说：<strong>这套默认值不能原样搬到公网</strong>。抄之前先看清它假设了什么。</p>
<h2 id="六-明说的没做"><a class="h-anchor" href="#六-明说的没做">#</a>六、明说的没做</h2>
<p>这篇的边界比正文重要，因为它是二手观察：</p>
<div class="table-wrap"><table><thead><tr><th>没做</th><th>原因</th><th>影响</th></tr></thead><tbody><tr><td>部署运行 Rin</td><td>只读公开文件</td><td>性能、真实交互、边界行为都未验证</td></tr><tr><td>跑它的测试套件</td><td>没 clone</td><td>不知道覆盖率具体百分比，只知道有 lcov 输出</td></tr><tr><td>做性能对比</td><td>页面结构、请求数、功能集都不同</td><td>比 LCP 或 TTFB 不公平，结论不可用</td></tr><tr><td>验证&quot;Rin 当脚手架 + 接我的渲染器&quot;</td><td>没做</td><td>这条只是可行性推断，不是实测结论</td></tr><tr><td>逐条对照功能实现</td><td>只读了 README 与两个 <code>package.json</code></td><td>它可能有更完善的实现，只是没写进文档</td></tr></tbody></table></div>
<p>还有一条要主动交代：<strong>star 数、依赖数量、代码行数都是 2026-11-23 的快照。</strong> Rin 在活跃维护（最后 push 11-15），我这边也在改，这些数字半年后都会过期。写对比文最危险的地方就是把快照当常量。</p>
<p>最后是一个判断，不是事实：Rin 的 README 回答&quot;它能做什么&quot;，这套站的十几篇文章回答&quot;它什么时候会坏&quot;。前者决定你要不要用，后者决定你用起来会不会半夜被叫醒。两个问题都重要，只是问的人不同。</p>
<h2 id="怎么自己复核"><a class="h-anchor" href="#怎么自己复核">#</a>怎么自己复核</h2>
<p>所有引用都能在这几个位置找到，不用信我：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 技术栈与功能清单</span>
https:<span class="tok-c">//github.com/openRin/Rin/blob/main/README.md</span>

<span class="tok-c"># 多包结构、Turbo、Bun、部署脚本</span>
https:<span class="tok-c">//github.com/openRin/Rin/blob/main/package.json</span>
<span class="tok-c"># server 15 个运行时依赖，Hono 而非 Elysia</span>
https:<span class="tok-c">//github.com/openRin/Rin/blob/main/server/package.json</span>
<span class="tok-c"># client 42 个运行时依赖，含 rehype-sanitize</span>
https:<span class="tok-c">//github.com/openRin/Rin/blob/main/client/package.json</span>

<span class="tok-c"># 配置优先级、默认凭据</span>
https:<span class="tok-c">//github.com/openRin/Rin/blob/main/.env.example</span>

<span class="tok-c"># star / license / 最后提交时间</span>
https:<span class="tok-c">//api.github.com/repos/openRin/Rin</span></code></pre></div>
<p>我这边对应的数字是现成的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> -e <span class="tok-s">&quot;console.log(require(&#39;./package.json&#39;).dependencies)&quot;</span>   <span class="tok-c"># undefined（没有这个字段）</span>
wc -l src/*.js | tail -<span class="tok-n">1</span>                                        <span class="tok-c"># 8647</span>
<span class="tok-k">ls</span> src/*.js | wc -l                                             <span class="tok-c"># 30</span>
<span class="tok-k">node</span> scripts/check-pitfalls.mjs                                 <span class="tok-c"># 17 条断言与文档对账</span></code></pre></div>
<p><a class="tag-inline" href="/tag/cloudflare">#cloudflare</a> <a class="tag-inline" href="/tag/architecture">#architecture</a> <a class="tag-inline" href="/tag/comparison">#comparison</a> <a class="tag-inline" href="/tag/opensource">#opensource</a></p>', cover_body = '',
                 summary = 'Rin 和本站押同一个假设：Pages 托管前端、Workers 跑后端、D1 存数据、R2 放图片。分野在三处——运行时依赖 15+42 vs 0；配置优先级"设置页>环境变量>默认值"可抄，首注册即管理员+admin/admin123 默认凭据不可抄；友链三态 0/1/2 里 403 落 2 不落 0。来源全是公开文件，未部署运行 Rin。', category = 'teardown',
                 published_at = '2027-06-23 01:00:00', updated_at = datetime('now')
  WHERE slug = 'rin-vs-selfhosted';

INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'rin-vs-selfhosted' AND t.name = 'cloudflare';
INSERT INTO tags (name) VALUES ('workers') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'rin-vs-selfhosted' AND t.name = 'workers';
INSERT INTO tags (name) VALUES ('d1') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'rin-vs-selfhosted' AND t.name = 'd1';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('route-boundaries-from-rin', '抄 Rin 的结构，最后只抄成了一条断言', '## 结论

一份"把 Rin 的结构抄过来"的建议，我照着做了。结论是：它的目录值得看，但能直接搬的**只有一条**——路由边界的断言。

另外两条（`services/` 垂直切分、`@rin/api` 契约）一条落不了地、一条不适用。而支撑这些判断的四个事实里，有三个不对，其中 `3KB CSS` 这个数字我在两份材料里都见过，两次都不是真的。

这篇记的是核对过程、抄的那一条、以及它抄过来之后**先红了一次**这件事。

## 一、先核事实：四条说法，三条不成立

材料里的事实我逐条去仓库里查了，口径是 `2026-11-23` 的 `main` 分支。

| # | 材料说法 | 核实结果 | 依据 |
|---|---|---|---|
| 1 | `runtime/` 三个 handler 分离 | **成立**，比描述更彻底 | `_worker.ts` **720 字节 / 19 行**，三个 handler 各一行转发 |
| 2 | Webhook 支持新评论 + 新友链申请、GET/POST、模板变量、自定义头 | **成立**，实际更宽 | 7 种方法、7 个变量，官方文档逐条列了 |
| 3 | 服务端用 unified/remark/rehype 做 **HTML→Markdown** 转换**和 sanitize** | **三处错** | 见下 |
| 4 | 每个功能一个 service，加个目录加一行注册 | **不成立** | `services/` 是横切能力，`features/` 只有一个文件 |
| 5 | 首屏 CSS gzip ≤ 3KB | **不成立** | 实测 gzip 37626 B、原始 142039 B |
| 6 | 它在快速变动期，下次上游合并就是一次手动移植 | **过度推断** | 21 个月一次大重构，正式版已 8 个月 |
| 7 | 客户端 react-markdown + KaTeX + Mermaid + 代码高亮 | **成立** | 依赖全在，`@tailwindcss/typography` 确实会接管排版 |
| 8 | v0.3.0 四条破坏性变更 | **成立**，逐字对得上 | 见下 |

### `3KB CSS` 错在哪

真实数字：`style.css` 单份全站表，**原始 142039 字节、gzip 37626 字节**，上限 39000 加基线 +10%。这是《样式表也做减法》那篇实测过并明确否定的方案——3KB 那套预算是给单页模板定的，差 12 倍。

写评论文章最容易犯的错，是把对方的宣传语和自己的能力混着说。这条如果发出去，第一次有人来对账就会崩。

### `services/` 不是功能层

材料写的是"每个功能一个 service，注册为子路由"。实际：

```
server/src/services/          8 个文件
  feed.ts          25040 B    文章列表 / 详情
  config-health.ts 14774 B    配置体检
  favicon.ts        9774 B
  sitemap.ts        8490 B
  feed-ai-summary.ts 4551 B
  storage.ts        4546 B
  config-compat-tasks.ts 3873 B
  tag.ts            3701 B

server/src/features/          1 个文件
  feed/repository.ts 2791 B
```

`services/` 装的是 feed、sitemap、tag、storage、favicon、config-health 这类**横切能力**；`features/` 里只有 `feed/repository.ts` 一个文件，是"把数据访问从 service 里拆出来"这件事**刚做完 feed 一个**。

所以"service 模式：每个功能一个目录 + 一行注册"描述的是**设计意图**，不是现状。真正的路由装配在 `core/register-routes.ts`（1437 字节），配 `register-middlewares.ts`（637 字节）。

这不是挑刺。它直接决定了"抄 services/"这条建议能不能落地——**你要抄的那个目录，装的不是你以为的东西**。

### sanitize 在客户端，服务端方向是反的

材料说"服务端用 unified/remark/rehype 做 HTML→Markdown 转换和 sanitize"。三处都要改：

**方向。** 服务端从 `remark-parse` 起手，链条是 `remark-parse → remark-gfm → remark-rehype → rehype-stringify`，输出 HTML。这是 **MD→HTML**。

**HTML→MD 是另一个包。** `html-to-md ^0.8.5`，配合 v0.3.0 加的 WordPress 导入用。跟渲染管线不是一回事。

**sanitize 不在服务端。** 服务端依赖里没有 `rehype-sanitize`。它在 **client** 的依赖里：`rehype-sanitize ^6.0.0` + `rehype-raw ^7.0.0` 配对出现——`raw` 放原始 HTML 进来，`sanitize` 负责洗。

这三处合起来说明一件事，而且是对材料结论有利的一件事：**要保住"敢让读者敲 `<script>`"那条测试，得换的不是一个函数，是整条管线**。它和"先转义后拼装"确实不能并存。这点材料说对了，只是理由建在错的事实上。

### 21 个月不算"快速变动期"

| 版本 | 日期 |
|---|---|
| v0.2.0 | 2024-06-07 |
| v0.3.0-rc.1 | 2026-03-06 |
| v0.3.0 | 2026-03-12 |

从 0.2 到 0.3 隔了 **21 个月**，一次大重构，而且 `v0.3.0` 是**正式版**，到今天已 8 个月。日常 commit 很活跃（最后 push `2026-11-15`，3151 star / 2574 fork / 83 open issues），但"破坏性变更"和"日常合并"是两件事。

材料引的官方原话是准的——`downstream forks with custom auth, deployment, or API wrappers should validate their integrations before treating it as production-ready`。但那是**针对预发布版本**的提醒，不是"每次合并都要手动移植"。把 21 个月一次的大重构说成高频，会让人低估"等它稳定"这个选项。

## 二、扩展性的分界线：谁为边界负责

材料把分界线画在"功能多少"上——Rin 模块化，我这边"评论、友链、图片、渲染全挤在一起"。这个描述我得改一下，因为它对**双方**都不准。

**我站的实际形状：** `src/` 30 个 `.js`、8657 行，其中 `index.js` 2811 行、`api.js` 1450 行。但真正属于"路由分发"的是 `async function route()` 那一个函数——改前 **111 行**，32 条路由规则（26 条精确匹配 + 6 条前缀），每条都 `return await serveXxx(...)`，实现在别的模块。入口 `export default` 本身已经很薄，`fetch` 里只包了日志和兜底。

**所以"全挤在一起"不成立。** 30 个模块切得不算乱。

材料还有一句："扩展到第五个功能时就会开始互相踩。"我这边已经 30 个模块、32 条路由，日常加功能就是新建文件 + 在 `route()` 加一行，没踩过。真正踩过的只有两次：一次是**路由抢匹配**（前缀路由排在精确路由后面，后者永不生效），一次是**同一个 path 写了两遍**。这两次都不是"文件多"造成的，是"那 111 行没人管"造成的——所以问题定位在分发器，不在模块数。

**真正的缺口是那 111 行里一条约束都没有：**

- 谁都能插一条 `if`，没人要求登记它归哪个模块
- 同一个 `path ===` 写两遍，前一条**静默失效**（早退型 if 的特性，不报错）
- 兜底分支（`segs.length === 1`）往上一挪，所有前缀路由全哑
- 分发器里能直接写 SQL——真有，`/tag/` 那 17 行

这四条都属于"改对了没感觉、改错了也不报错"。

**Rin 那边解决这事的不是目录，是测试。** `core/` 11 个文件里有 2 个 test，其中一个：

```
route-boundaries.ts       2442 B   ← 边界实现
route-boundaries.test.ts  2689 B   ← 边界测试
```

**测试比实现还大。** 这才是"加功能不碰老代码"能成立的唯一原因——不是目录摆得好看，是**有一条测试在断言"哪个路由归谁"**。目录只是让人容易遵守，测试才是让人必须遵守。

| | Rin | 我站（改前） |
|---|---|---|
| 路由装配 | `register-routes.ts` 1437 B | `route()` 111 行内联 |
| 边界约束 | `route-boundaries.ts` 2442 B | 无 |
| 边界断言 | `route-boundaries.test.ts` 2689 B | **0 条** |
| Worker 入口 | `_worker.ts` 720 B | `export default` + `route()` |

## 三、只抄一条：六条断言

"抄结构"的三条建议，我实际只抄得动一条：

**`services/` 垂直切分——抄不到。** 它装的不是功能，`features/` 又只是半成品。硬抄等于抄一个刚开工的重构。

**`@rin/api` 契约——不适用。** 那是 TypeScript + 两个包（client/server）+ 跨包类型共享的组合。我是 JS 单 Worker，没有第二端要跟前端对齐类型，也没有 `zod` 这一层。它解决的问题我不存在。

**`route-boundaries`——可抄，成本最低。** 不碰渲染、不碰 SSR 输出、不动 `html_content`，纯源码静态分析。

`scripts/test-route-boundaries.mjs`，六条：

| 编号 | 断言 | 守的是什么 |
|---|---|---|
| RB-01 | 路由已登记归属 | 新增路由不登记 → 红。32 条全部要出现在归属表里 |
| RB-02 | 登记项在代码里存在 | orphan 只警告（可能刚删代码），不算事故 |
| RB-03 | owner 模块文件存在 | 归属表里写 `auths.js` 这种拼错 → 红 |
| RB-04 | exact 路由无重复 | 写两遍 `path === ''/x''`，前一条永不生效 → 红 |
| RB-05 | 兜底分支在前缀路由之后 | 兜底上移，`/p/`、`/tag/` 全哑 → 红 |
| RB-06 | 分发器不含 SQL | 路由层自己写查询，"加一行注册"就失效 → 红 |

归属表 `OWNERS` 是手写的，一条一个 pattern。这是有意的：**登记这件事本身要花一秒钟，这一秒钟就是"我知道我在动哪一层"**。

```js
const OWNERS = {
  // 前缀路由
  ''/api/'':      { file: ''api.js'',      kind: ''prefix'' },
  ''/tag/'':      { file: ''taxonomy.js'', kind: ''prefix'', note: ''数据在 taxonomy，渲染内联在 route()'' },
  ''/p/'':        { file: ''index.js'',    kind: ''prefix'' },

  // 鉴权
  ''/auth/github'':   { file: ''auth.js'' },
  ''/auth/callback'': { file: ''auth.js'' },

  // 后台
  ''/admin'':          { file: ''dashboard.js'' },
  ''/admin/review'':   { file: ''review.js'' },
  ''/admin/health'':   { file: ''admin-pages.js'' },

  // 页面
  ''/archive'':    { file: ''index.js'' },
  ''/numbers'':    { file: ''numbers.js'', note: ''数据在 numbers.js，渲染在 index.js'' },
  ''/categories'': { file: ''taxonomy.js'', note: ''渲染内联在 route()，取静态骨架'' },
};
```

`note` 字段不是注释，是**债务标记**。现在 32 条里有 4 条带 note，全部是同一个形状：数据归 A 模块、渲染还留在 `index.js`。这四条就是"还没拆干净"的清单——比写在 README 里的 TODO 可靠，因为它和断言同一个文件，改坏了会红。

## 四、断言先是红的

第一次跑，六条里五条绿，一条红：

```
pass  [RB-01] 路由已登记归属        32 条全部有归属
pass  [RB-02] 登记项在代码里存在      31 条全命中
pass  [RB-03] owner 模块文件存在     9 个模块
pass  [RB-04] exact 路由无重复      26 条唯一
pass  [RB-05] 兜底分支在前缀路由之后  兜底 L2656 / 最后前缀 L2651
FAIL  [RB-06] 分发器不含 SQL        命中 1 处：L2591
```

L2591 就是 `/tag/` 那个分支。它在分发器里同时干着四件事：解路径、写 SQL 判有没有公开文章、决定 404、取静态骨架渲染。

抽法不改判据——只是把那段 SQL 挪进 `api.js`：

```js
// src/api.js，紧跟 liveSql 之后
export async function tagHasLivePosts(env, name) {
  const hit = await env.DB.prepare(
    `SELECT 1 FROM tags t
     JOIN post_tags pt ON pt.tag_id = t.id
     JOIN posts p ON p.id = pt.post_id AND p.is_private = 0 AND p.hidden = 0 AND ${liveSql(''p'')}
     WHERE t.name = ? LIMIT 1`
  ).bind(name).first();
  return Boolean(hit);
}
```

分发器里那 9 行变成 1 行：

```js
if (!(await tagHasLivePosts(env, tag))) {
  return await notFoundPage(env, request, ''这个标签下还没有文章'');
}
```

**结果：**

| 项 | 改前 | 改后 |
|---|---|---|
| `route()` 行数 | 111 | **105** |
| 分发器内 SQL | 1 处 | **0** |
| `src/index.js` | 2817 行 | 2811 行 |
| `src/api.js` | 1434 行 | 1450 行 |
| 断言 | 0 条 | **6 条** |
| RB-06 | FAIL | pass |

**失败分支验过，不是摆设：**

```
注入重复 path === ''/numbers''
  FAIL  [RB-04] exact 路由无重复  /numbers L2619/L2620    exit=1

注入未登记 path === ''/brand-new''
  FAIL  [RB-01] 路由已登记归属    未登记 1 条：/brand-new(L2619)  exit=1

恢复后 exit=0
```

**行为不变，起本地 Worker 打过：**

| 路径 | 状态 |
|---|---|
| `/tag/cloudflare` | 200 |
| `/tag/nonexistent-xyz` | 404 |
| `/tag/Cloudflare` | 301 → `/tag/cloudflare` |
| `/cat/tools` | 200 |
| `/cat/unknown` | 404 |
| `/categories` | 200 |
| `/numbers` | 200 |

同一套判据、同一个 `liveSql(''p'')`，只是不在路由层了。

## 五、明说的没做

- **没部署 Rin，没跑它的测试。** 所有对比基于仓库文件和官方文档，不基于运行行为。
- **没做性能对比。** 页结构、请求数、功能集都不同，比 LCP 不公平，不重复。
- **没把 `index.js` 拆成 `features/` 目录。** 会动渲染闭包（`html()` / `injectTheme()` / `stampAssets()` 都在 `index.js` 里），违反"SSR 零改动"，收益也远不如一条断言。
- **RB-05 只断位置，不断语义。** 兜底在最后 ≠ 兜底逻辑对。它只能防"往上一挪"这一种改法。
- **归属表要手维护。** 新增一个模块要手改一行 `OWNERS`，没有从 import 图自动推导。做的代价是每次多打一行字，不做就是断言变噪音。
- **RB-02 的 orphan 只警告。** 和 `check-pitfalls` 同一口径：文档里写了但代码里没有，可能是刚删，不该让 CI 停下。
- **没抄那套 `zod` 契约。** 理由上面写了，不是不认同——是单 Worker 没有第二端要对齐。

## 怎么自己验

```bash
# 六条断言，纯静态分析，不起服务
node scripts/test-route-boundaries.mjs

# 已接进 npm test 链，在 test-numbers 之后
npm test

# 看分发器现在长什么样
sed -n ''2557,2661p'' src/index.js
```

如果你想验"它是不是真能红"：在 `route()` 里随便加一条 `if (path === ''/whatever'') return null;`，RB-01 会告诉你 `未登记 1 条：/whatever(Lxxxx)`。删掉就绿。

---

最后说回那个判断：**"想加功能"选 Rin，"想某一处做到极限"留自研**。这条我认同，但理由要换——不是因为它模块化、我耦合，而是因为它有一条测试在替边界负责，而我没有。现在有了，只有一条，但那条是能红的。

#rin #workers #testing #refactoring
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一份&quot;把 Rin 的结构抄过来&quot;的建议，我照着做了。结论是：它的目录值得看，但能直接搬的<strong>只有一条</strong>——路由边界的断言。</p>
<p>另外两条（<code>services/</code> 垂直切分、<code>@rin/api</code> 契约）一条落不了地、一条不适用。而支撑这些判断的四个事实里，有三个不对，其中 <code>3KB CSS</code> 这个数字我在两份材料里都见过，两次都不是真的。</p>
<p>这篇记的是核对过程、抄的那一条、以及它抄过来之后<strong>先红了一次</strong>这件事。</p>
<h2 id="一-先核事实-四条说法-三条不成立"><a class="h-anchor" href="#一-先核事实-四条说法-三条不成立">#</a>一、先核事实：四条说法，三条不成立</h2>
<p>材料里的事实我逐条去仓库里查了，口径是 <code>2026-11-23</code> 的 <code>main</code> 分支。</p>
<div class="table-wrap"><table><thead><tr><th>#</th><th>材料说法</th><th>核实结果</th><th>依据</th></tr></thead><tbody><tr><td>1</td><td><code>runtime/</code> 三个 handler 分离</td><td><strong>成立</strong>，比描述更彻底</td><td><code>_worker.ts</code> <strong>720 字节 / 19 行</strong>，三个 handler 各一行转发</td></tr><tr><td>2</td><td>Webhook 支持新评论 + 新友链申请、GET/POST、模板变量、自定义头</td><td><strong>成立</strong>，实际更宽</td><td>7 种方法、7 个变量，官方文档逐条列了</td></tr><tr><td>3</td><td>服务端用 unified/remark/rehype 做 <strong>HTML→Markdown</strong> 转换<strong>和 sanitize</strong></td><td><strong>三处错</strong></td><td>见下</td></tr><tr><td>4</td><td>每个功能一个 service，加个目录加一行注册</td><td><strong>不成立</strong></td><td><code>services/</code> 是横切能力，<code>features/</code> 只有一个文件</td></tr><tr><td>5</td><td>首屏 CSS gzip ≤ 3KB</td><td><strong>不成立</strong></td><td>实测 gzip 37626 B、原始 142039 B</td></tr><tr><td>6</td><td>它在快速变动期，下次上游合并就是一次手动移植</td><td><strong>过度推断</strong></td><td>21 个月一次大重构，正式版已 8 个月</td></tr><tr><td>7</td><td>客户端 react-markdown + KaTeX + Mermaid + 代码高亮</td><td><strong>成立</strong></td><td>依赖全在，<code>@tailwindcss/typography</code> 确实会接管排版</td></tr><tr><td>8</td><td>v0.3.0 四条破坏性变更</td><td><strong>成立</strong>，逐字对得上</td><td>见下</td></tr></tbody></table></div>
<h3 id="3kb-css-错在哪"><a class="h-anchor" href="#3kb-css-错在哪">#</a><code>3KB CSS</code> 错在哪</h3>
<p>真实数字：<code>style.css</code> 单份全站表，<strong>原始 142039 字节、gzip 37626 字节</strong>，上限 39000 加基线 +10%。这是《样式表也做减法》那篇实测过并明确否定的方案——3KB 那套预算是给单页模板定的，差 12 倍。</p>
<p>写评论文章最容易犯的错，是把对方的宣传语和自己的能力混着说。这条如果发出去，第一次有人来对账就会崩。</p>
<h3 id="services-不是功能层"><a class="h-anchor" href="#services-不是功能层">#</a><code>services/</code> 不是功能层</h3>
<p>材料写的是&quot;每个功能一个 service，注册为子路由&quot;。实际：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">server/src/services/          8 个文件
  feed.ts          25040 B    文章列表 / 详情
  config-health.ts 14774 B    配置体检
  favicon.ts        9774 B
  sitemap.ts        8490 B
  feed-ai-summary.ts 4551 B
  storage.ts        4546 B
  config-compat-tasks.ts 3873 B
  tag.ts            3701 B

server/src/features/          1 个文件
  feed/repository.ts 2791 B</code></pre></div>
<p><code>services/</code> 装的是 feed、sitemap、tag、storage、favicon、config-health 这类<strong>横切能力</strong>；<code>features/</code> 里只有 <code>feed/repository.ts</code> 一个文件，是&quot;把数据访问从 service 里拆出来&quot;这件事<strong>刚做完 feed 一个</strong>。</p>
<p>所以&quot;service 模式：每个功能一个目录 + 一行注册&quot;描述的是<strong>设计意图</strong>，不是现状。真正的路由装配在 <code>core/register-routes.ts</code>（1437 字节），配 <code>register-middlewares.ts</code>（637 字节）。</p>
<p>这不是挑刺。它直接决定了&quot;抄 services/&quot;这条建议能不能落地——<strong>你要抄的那个目录，装的不是你以为的东西</strong>。</p>
<h3 id="sanitize-在客户端-服务端方向是反的"><a class="h-anchor" href="#sanitize-在客户端-服务端方向是反的">#</a>sanitize 在客户端，服务端方向是反的</h3>
<p>材料说&quot;服务端用 unified/remark/rehype 做 HTML→Markdown 转换和 sanitize&quot;。三处都要改：</p>
<p><strong>方向。</strong> 服务端从 <code>remark-parse</code> 起手，链条是 <code>remark-parse → remark-gfm → remark-rehype → rehype-stringify</code>，输出 HTML。这是 <strong>MD→HTML</strong>。</p>
<p><strong>HTML→MD 是另一个包。</strong> <code>html-to-md ^0.8.5</code>，配合 v0.3.0 加的 WordPress 导入用。跟渲染管线不是一回事。</p>
<p><strong>sanitize 不在服务端。</strong> 服务端依赖里没有 <code>rehype-sanitize</code>。它在 <strong>client</strong> 的依赖里：<code>rehype-sanitize ^6.0.0</code> + <code>rehype-raw ^7.0.0</code> 配对出现——<code>raw</code> 放原始 HTML 进来，<code>sanitize</code> 负责洗。</p>
<p>这三处合起来说明一件事，而且是对材料结论有利的一件事：<strong>要保住&quot;敢让读者敲 <code>&lt;script&gt;</code>&quot;那条测试，得换的不是一个函数，是整条管线</strong>。它和&quot;先转义后拼装&quot;确实不能并存。这点材料说对了，只是理由建在错的事实上。</p>
<h3 id="21-个月不算-快速变动期"><a class="h-anchor" href="#21-个月不算-快速变动期">#</a>21 个月不算&quot;快速变动期&quot;</h3>
<div class="table-wrap"><table><thead><tr><th>版本</th><th>日期</th></tr></thead><tbody><tr><td>v0.2.0</td><td>2024-06-07</td></tr><tr><td>v0.3.0-rc.1</td><td>2026-03-06</td></tr><tr><td>v0.3.0</td><td>2026-03-12</td></tr></tbody></table></div>
<p>从 0.2 到 0.3 隔了 <strong>21 个月</strong>，一次大重构，而且 <code>v0.3.0</code> 是<strong>正式版</strong>，到今天已 8 个月。日常 commit 很活跃（最后 push <code>2026-11-15</code>，3151 star / 2574 fork / 83 open issues），但&quot;破坏性变更&quot;和&quot;日常合并&quot;是两件事。</p>
<p>材料引的官方原话是准的——<code>downstream forks with custom auth, deployment, or API wrappers should validate their integrations before treating it as production-ready</code>。但那是<strong>针对预发布版本</strong>的提醒，不是&quot;每次合并都要手动移植&quot;。把 21 个月一次的大重构说成高频，会让人低估&quot;等它稳定&quot;这个选项。</p>
<h2 id="二-扩展性的分界线-谁为边界负责"><a class="h-anchor" href="#二-扩展性的分界线-谁为边界负责">#</a>二、扩展性的分界线：谁为边界负责</h2>
<p>材料把分界线画在&quot;功能多少&quot;上——Rin 模块化，我这边&quot;评论、友链、图片、渲染全挤在一起&quot;。这个描述我得改一下，因为它对<strong>双方</strong>都不准。</p>
<p><strong>我站的实际形状：</strong> <code>src/</code> 30 个 <code>.js</code>、8657 行，其中 <code>index.js</code> 2811 行、<code>api.js</code> 1450 行。但真正属于&quot;路由分发&quot;的是 <code>async function route()</code> 那一个函数——改前 <strong>111 行</strong>，32 条路由规则（26 条精确匹配 + 6 条前缀），每条都 <code>return await serveXxx(...)</code>，实现在别的模块。入口 <code>export default</code> 本身已经很薄，<code>fetch</code> 里只包了日志和兜底。</p>
<p><strong>所以&quot;全挤在一起&quot;不成立。</strong> 30 个模块切得不算乱。</p>
<p>材料还有一句：&quot;扩展到第五个功能时就会开始互相踩。&quot;我这边已经 30 个模块、32 条路由，日常加功能就是新建文件 + 在 <code>route()</code> 加一行，没踩过。真正踩过的只有两次：一次是<strong>路由抢匹配</strong>（前缀路由排在精确路由后面，后者永不生效），一次是<strong>同一个 path 写了两遍</strong>。这两次都不是&quot;文件多&quot;造成的，是&quot;那 111 行没人管&quot;造成的——所以问题定位在分发器，不在模块数。</p>
<p><strong>真正的缺口是那 111 行里一条约束都没有：</strong></p>
<ul><li>谁都能插一条 <code>if</code>，没人要求登记它归哪个模块</li><li>同一个 <code>path ===</code> 写两遍，前一条<strong>静默失效</strong>（早退型 if 的特性，不报错）</li><li>兜底分支（<code>segs.length === 1</code>）往上一挪，所有前缀路由全哑</li><li>分发器里能直接写 SQL——真有，<code>/tag/</code> 那 17 行</li></ul>
<p>这四条都属于&quot;改对了没感觉、改错了也不报错&quot;。</p>
<p><strong>Rin 那边解决这事的不是目录，是测试。</strong> <code>core/</code> 11 个文件里有 2 个 test，其中一个：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">route-boundaries.ts       2442 B   ← 边界实现
route-boundaries.test.ts  2689 B   ← 边界测试</code></pre></div>
<p><strong>测试比实现还大。</strong> 这才是&quot;加功能不碰老代码&quot;能成立的唯一原因——不是目录摆得好看，是<strong>有一条测试在断言&quot;哪个路由归谁&quot;</strong>。目录只是让人容易遵守，测试才是让人必须遵守。</p>
<div class="table-wrap"><table><thead><tr><th></th><th>Rin</th><th>我站（改前）</th></tr></thead><tbody><tr><td>路由装配</td><td><code>register-routes.ts</code> 1437 B</td><td><code>route()</code> 111 行内联</td></tr><tr><td>边界约束</td><td><code>route-boundaries.ts</code> 2442 B</td><td>无</td></tr><tr><td>边界断言</td><td><code>route-boundaries.test.ts</code> 2689 B</td><td><strong>0 条</strong></td></tr><tr><td>Worker 入口</td><td><code>_worker.ts</code> 720 B</td><td><code>export default</code> + <code>route()</code></td></tr></tbody></table></div>
<h2 id="三-只抄一条-六条断言"><a class="h-anchor" href="#三-只抄一条-六条断言">#</a>三、只抄一条：六条断言</h2>
<p>&quot;抄结构&quot;的三条建议，我实际只抄得动一条：</p>
<p><strong><code>services/</code> 垂直切分——抄不到。</strong> 它装的不是功能，<code>features/</code> 又只是半成品。硬抄等于抄一个刚开工的重构。</p>
<p><strong><code>@rin/api</code> 契约——不适用。</strong> 那是 TypeScript + 两个包（client/server）+ 跨包类型共享的组合。我是 JS 单 Worker，没有第二端要跟前端对齐类型，也没有 <code>zod</code> 这一层。它解决的问题我不存在。</p>
<p><strong><code>route-boundaries</code>——可抄，成本最低。</strong> 不碰渲染、不碰 SSR 输出、不动 <code>html_content</code>，纯源码静态分析。</p>
<p><code>scripts/test-route-boundaries.mjs</code>，六条：</p>
<div class="table-wrap"><table><thead><tr><th>编号</th><th>断言</th><th>守的是什么</th></tr></thead><tbody><tr><td>RB-01</td><td>路由已登记归属</td><td>新增路由不登记 → 红。32 条全部要出现在归属表里</td></tr><tr><td>RB-02</td><td>登记项在代码里存在</td><td>orphan 只警告（可能刚删代码），不算事故</td></tr><tr><td>RB-03</td><td>owner 模块文件存在</td><td>归属表里写 <code>auths.js</code> 这种拼错 → 红</td></tr><tr><td>RB-04</td><td>exact 路由无重复</td><td>写两遍 <code>path === &#39;/x&#39;</code>，前一条永不生效 → 红</td></tr><tr><td>RB-05</td><td>兜底分支在前缀路由之后</td><td>兜底上移，<code>/p/</code>、<code>/tag/</code> 全哑 → 红</td></tr><tr><td>RB-06</td><td>分发器不含 SQL</td><td>路由层自己写查询，&quot;加一行注册&quot;就失效 → 红</td></tr></tbody></table></div>
<p>归属表 <code>OWNERS</code> 是手写的，一条一个 pattern。这是有意的：<strong>登记这件事本身要花一秒钟，这一秒钟就是&quot;我知道我在动哪一层&quot;</strong>。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span><span class="code-ln">20 行</span></span><button class="copy-btn">复制</button></div><pre class="code-block has-ln"><span class="gutter">1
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
20</span><code class="language-js"><span class="tok-k">const</span> OWNERS = {
  <span class="tok-c">// 前缀路由</span>
  <span class="tok-s">&#39;/api/&#39;</span>:      { file: <span class="tok-s">&#39;api.js&#39;</span>,      kind: <span class="tok-s">&#39;prefix&#39;</span> },
  <span class="tok-s">&#39;/tag/&#39;</span>:      { file: <span class="tok-s">&#39;taxonomy.js&#39;</span>, kind: <span class="tok-s">&#39;prefix&#39;</span>, note: <span class="tok-s">&#39;数据在 taxonomy，渲染内联在 route()&#39;</span> },
  <span class="tok-s">&#39;/p/&#39;</span>:        { file: <span class="tok-s">&#39;index.js&#39;</span>,    kind: <span class="tok-s">&#39;prefix&#39;</span> },

  <span class="tok-c">// 鉴权</span>
  <span class="tok-s">&#39;/auth/github&#39;</span>:   { file: <span class="tok-s">&#39;auth.js&#39;</span> },
  <span class="tok-s">&#39;/auth/callback&#39;</span>: { file: <span class="tok-s">&#39;auth.js&#39;</span> },

  <span class="tok-c">// 后台</span>
  <span class="tok-s">&#39;/admin&#39;</span>:          { file: <span class="tok-s">&#39;dashboard.js&#39;</span> },
  <span class="tok-s">&#39;/admin/review&#39;</span>:   { file: <span class="tok-s">&#39;review.js&#39;</span> },
  <span class="tok-s">&#39;/admin/health&#39;</span>:   { file: <span class="tok-s">&#39;admin-pages.js&#39;</span> },

  <span class="tok-c">// 页面</span>
  <span class="tok-s">&#39;/archive&#39;</span>:    { file: <span class="tok-s">&#39;index.js&#39;</span> },
  <span class="tok-s">&#39;/numbers&#39;</span>:    { file: <span class="tok-s">&#39;numbers.js&#39;</span>, note: <span class="tok-s">&#39;数据在 numbers.js，渲染在 index.js&#39;</span> },
  <span class="tok-s">&#39;/categories&#39;</span>: { file: <span class="tok-s">&#39;taxonomy.js&#39;</span>, note: <span class="tok-s">&#39;渲染内联在 route()，取静态骨架&#39;</span> },
};</code></pre></div>
<p><code>note</code> 字段不是注释，是<strong>债务标记</strong>。现在 32 条里有 4 条带 note，全部是同一个形状：数据归 A 模块、渲染还留在 <code>index.js</code>。这四条就是&quot;还没拆干净&quot;的清单——比写在 README 里的 TODO 可靠，因为它和断言同一个文件，改坏了会红。</p>
<h2 id="四-断言先是红的"><a class="h-anchor" href="#四-断言先是红的">#</a>四、断言先是红的</h2>
<p>第一次跑，六条里五条绿，一条红：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">pass  [RB-01] 路由已登记归属        32 条全部有归属
pass  [RB-02] 登记项在代码里存在      31 条全命中
pass  [RB-03] owner 模块文件存在     9 个模块
pass  [RB-04] exact 路由无重复      26 条唯一
pass  [RB-05] 兜底分支在前缀路由之后  兜底 L2656 / 最后前缀 L2651
FAIL  [RB-06] 分发器不含 SQL        命中 1 处：L2591</code></pre></div>
<p>L2591 就是 <code>/tag/</code> 那个分支。它在分发器里同时干着四件事：解路径、写 SQL 判有没有公开文章、决定 404、取静态骨架渲染。</p>
<p>抽法不改判据——只是把那段 SQL 挪进 <code>api.js</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/api.js，紧跟 liveSql 之后</span>
<span class="tok-k">export</span> <span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">tagHasLivePosts</span>(env, name) {
  <span class="tok-k">const</span> hit = <span class="tok-k">await</span> env.DB.<span class="tok-f">prepare</span>(
    <span class="tok-s">`SELECT 1 FROM tags t
     JOIN post_tags pt ON pt.tag_id = t.id
     JOIN posts p ON p.id = pt.post_id AND p.is_private = 0 AND p.hidden = 0 AND ${liveSql(&#39;p&#39;)}
     WHERE t.name = ? LIMIT 1`</span>
  ).<span class="tok-f">bind</span>(name).<span class="tok-f">first</span>();
  <span class="tok-k">return</span> <span class="tok-f">Boolean</span>(hit);
}</code></pre></div>
<p>分发器里那 9 行变成 1 行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (!(<span class="tok-k">await</span> <span class="tok-f">tagHasLivePosts</span>(env, tag))) {
  <span class="tok-k">return</span> <span class="tok-k">await</span> <span class="tok-f">notFoundPage</span>(env, request, <span class="tok-s">&#39;这个标签下还没有文章&#39;</span>);
}</code></pre></div>
<p><strong>结果：</strong></p>
<div class="table-wrap"><table><thead><tr><th>项</th><th>改前</th><th>改后</th></tr></thead><tbody><tr><td><code>route()</code> 行数</td><td>111</td><td><strong>105</strong></td></tr><tr><td>分发器内 SQL</td><td>1 处</td><td><strong>0</strong></td></tr><tr><td><code>src/index.js</code></td><td>2817 行</td><td>2811 行</td></tr><tr><td><code>src/api.js</code></td><td>1434 行</td><td>1450 行</td></tr><tr><td>断言</td><td>0 条</td><td><strong>6 条</strong></td></tr><tr><td>RB-06</td><td>FAIL</td><td>pass</td></tr></tbody></table></div>
<p><strong>失败分支验过，不是摆设：</strong></p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">注入重复 path === &#39;/numbers&#39;
  FAIL  [RB-04] exact 路由无重复  /numbers L2619/L2620    exit=1

注入未登记 path === &#39;/brand-new&#39;
  FAIL  [RB-01] 路由已登记归属    未登记 1 条：/brand-new(L2619)  exit=1

恢复后 exit=0</code></pre></div>
<p><strong>行为不变，起本地 Worker 打过：</strong></p>
<div class="table-wrap"><table><thead><tr><th>路径</th><th>状态</th></tr></thead><tbody><tr><td><code>/tag/cloudflare</code></td><td>200</td></tr><tr><td><code>/tag/nonexistent-xyz</code></td><td>404</td></tr><tr><td><code>/tag/Cloudflare</code></td><td>301 → <code>/tag/cloudflare</code></td></tr><tr><td><code>/cat/tools</code></td><td>200</td></tr><tr><td><code>/cat/unknown</code></td><td>404</td></tr><tr><td><code>/categories</code></td><td>200</td></tr><tr><td><code>/numbers</code></td><td>200</td></tr></tbody></table></div>
<p>同一套判据、同一个 <code>liveSql(&#39;p&#39;)</code>，只是不在路由层了。</p>
<h2 id="五-明说的没做"><a class="h-anchor" href="#五-明说的没做">#</a>五、明说的没做</h2>
<ul><li><strong>没部署 Rin，没跑它的测试。</strong> 所有对比基于仓库文件和官方文档，不基于运行行为。</li><li><strong>没做性能对比。</strong> 页结构、请求数、功能集都不同，比 LCP 不公平，不重复。</li><li><strong>没把 <code>index.js</code> 拆成 <code>features/</code> 目录。</strong> 会动渲染闭包（<code>html()</code> / <code>injectTheme()</code> / <code>stampAssets()</code> 都在 <code>index.js</code> 里），违反&quot;SSR 零改动&quot;，收益也远不如一条断言。</li><li><strong>RB-05 只断位置，不断语义。</strong> 兜底在最后 ≠ 兜底逻辑对。它只能防&quot;往上一挪&quot;这一种改法。</li><li><strong>归属表要手维护。</strong> 新增一个模块要手改一行 <code>OWNERS</code>，没有从 import 图自动推导。做的代价是每次多打一行字，不做就是断言变噪音。</li><li><strong>RB-02 的 orphan 只警告。</strong> 和 <code>check-pitfalls</code> 同一口径：文档里写了但代码里没有，可能是刚删，不该让 CI 停下。</li><li><strong>没抄那套 <code>zod</code> 契约。</strong> 理由上面写了，不是不认同——是单 Worker 没有第二端要对齐。</li></ul>
<h2 id="怎么自己验"><a class="h-anchor" href="#怎么自己验">#</a>怎么自己验</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 六条断言，纯静态分析，不起服务</span>
<span class="tok-k">node</span> scripts/test-route-boundaries.mjs

<span class="tok-c"># 已接进 npm test 链，在 test-numbers 之后</span>
<span class="tok-k">npm</span> test

<span class="tok-c"># 看分发器现在长什么样</span>
<span class="tok-k">sed</span> -n <span class="tok-s">&#39;2557,2661p&#39;</span> src/index.js</code></pre></div>
<p>如果你想验&quot;它是不是真能红&quot;：在 <code>route()</code> 里随便加一条 <code>if (path === &#39;/whatever&#39;) return null;</code>，RB-01 会告诉你 <code>未登记 1 条：/whatever(Lxxxx)</code>。删掉就绿。</p>
<hr>
<p>最后说回那个判断：<strong>&quot;想加功能&quot;选 Rin，&quot;想某一处做到极限&quot;留自研</strong>。这条我认同，但理由要换——不是因为它模块化、我耦合，而是因为它有一条测试在替边界负责，而我没有。现在有了，只有一条，但那条是能红的。</p>
<p><a class="tag-inline" href="/tag/rin">#rin</a> <a class="tag-inline" href="/tag/workers">#workers</a> <a class="tag-inline" href="/tag/testing">#testing</a> <a class="tag-inline" href="/tag/refactoring">#refactoring</a></p>', '', 'site', '一份"把 Rin 结构抄过来"的建议，照做后结论是能直接搬的只有一条——路由边界断言。Rin 的 route-boundaries.test.ts 2689 字节比实现 2442 字节还大；services/ 装横切能力不是功能；sanitize 在 client 不在 server。新增 RB-01~06 已进 npm test，路由 111→105 行、分发器内 SQL 归零。',
        '', 0, 0, 0, 1, '2027-06-30 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '抄 Rin 的结构，最后只抄成了一条断言', content = '## 结论

一份"把 Rin 的结构抄过来"的建议，我照着做了。结论是：它的目录值得看，但能直接搬的**只有一条**——路由边界的断言。

另外两条（`services/` 垂直切分、`@rin/api` 契约）一条落不了地、一条不适用。而支撑这些判断的四个事实里，有三个不对，其中 `3KB CSS` 这个数字我在两份材料里都见过，两次都不是真的。

这篇记的是核对过程、抄的那一条、以及它抄过来之后**先红了一次**这件事。

## 一、先核事实：四条说法，三条不成立

材料里的事实我逐条去仓库里查了，口径是 `2026-11-23` 的 `main` 分支。

| # | 材料说法 | 核实结果 | 依据 |
|---|---|---|---|
| 1 | `runtime/` 三个 handler 分离 | **成立**，比描述更彻底 | `_worker.ts` **720 字节 / 19 行**，三个 handler 各一行转发 |
| 2 | Webhook 支持新评论 + 新友链申请、GET/POST、模板变量、自定义头 | **成立**，实际更宽 | 7 种方法、7 个变量，官方文档逐条列了 |
| 3 | 服务端用 unified/remark/rehype 做 **HTML→Markdown** 转换**和 sanitize** | **三处错** | 见下 |
| 4 | 每个功能一个 service，加个目录加一行注册 | **不成立** | `services/` 是横切能力，`features/` 只有一个文件 |
| 5 | 首屏 CSS gzip ≤ 3KB | **不成立** | 实测 gzip 37626 B、原始 142039 B |
| 6 | 它在快速变动期，下次上游合并就是一次手动移植 | **过度推断** | 21 个月一次大重构，正式版已 8 个月 |
| 7 | 客户端 react-markdown + KaTeX + Mermaid + 代码高亮 | **成立** | 依赖全在，`@tailwindcss/typography` 确实会接管排版 |
| 8 | v0.3.0 四条破坏性变更 | **成立**，逐字对得上 | 见下 |

### `3KB CSS` 错在哪

真实数字：`style.css` 单份全站表，**原始 142039 字节、gzip 37626 字节**，上限 39000 加基线 +10%。这是《样式表也做减法》那篇实测过并明确否定的方案——3KB 那套预算是给单页模板定的，差 12 倍。

写评论文章最容易犯的错，是把对方的宣传语和自己的能力混着说。这条如果发出去，第一次有人来对账就会崩。

### `services/` 不是功能层

材料写的是"每个功能一个 service，注册为子路由"。实际：

```
server/src/services/          8 个文件
  feed.ts          25040 B    文章列表 / 详情
  config-health.ts 14774 B    配置体检
  favicon.ts        9774 B
  sitemap.ts        8490 B
  feed-ai-summary.ts 4551 B
  storage.ts        4546 B
  config-compat-tasks.ts 3873 B
  tag.ts            3701 B

server/src/features/          1 个文件
  feed/repository.ts 2791 B
```

`services/` 装的是 feed、sitemap、tag、storage、favicon、config-health 这类**横切能力**；`features/` 里只有 `feed/repository.ts` 一个文件，是"把数据访问从 service 里拆出来"这件事**刚做完 feed 一个**。

所以"service 模式：每个功能一个目录 + 一行注册"描述的是**设计意图**，不是现状。真正的路由装配在 `core/register-routes.ts`（1437 字节），配 `register-middlewares.ts`（637 字节）。

这不是挑刺。它直接决定了"抄 services/"这条建议能不能落地——**你要抄的那个目录，装的不是你以为的东西**。

### sanitize 在客户端，服务端方向是反的

材料说"服务端用 unified/remark/rehype 做 HTML→Markdown 转换和 sanitize"。三处都要改：

**方向。** 服务端从 `remark-parse` 起手，链条是 `remark-parse → remark-gfm → remark-rehype → rehype-stringify`，输出 HTML。这是 **MD→HTML**。

**HTML→MD 是另一个包。** `html-to-md ^0.8.5`，配合 v0.3.0 加的 WordPress 导入用。跟渲染管线不是一回事。

**sanitize 不在服务端。** 服务端依赖里没有 `rehype-sanitize`。它在 **client** 的依赖里：`rehype-sanitize ^6.0.0` + `rehype-raw ^7.0.0` 配对出现——`raw` 放原始 HTML 进来，`sanitize` 负责洗。

这三处合起来说明一件事，而且是对材料结论有利的一件事：**要保住"敢让读者敲 `<script>`"那条测试，得换的不是一个函数，是整条管线**。它和"先转义后拼装"确实不能并存。这点材料说对了，只是理由建在错的事实上。

### 21 个月不算"快速变动期"

| 版本 | 日期 |
|---|---|
| v0.2.0 | 2024-06-07 |
| v0.3.0-rc.1 | 2026-03-06 |
| v0.3.0 | 2026-03-12 |

从 0.2 到 0.3 隔了 **21 个月**，一次大重构，而且 `v0.3.0` 是**正式版**，到今天已 8 个月。日常 commit 很活跃（最后 push `2026-11-15`，3151 star / 2574 fork / 83 open issues），但"破坏性变更"和"日常合并"是两件事。

材料引的官方原话是准的——`downstream forks with custom auth, deployment, or API wrappers should validate their integrations before treating it as production-ready`。但那是**针对预发布版本**的提醒，不是"每次合并都要手动移植"。把 21 个月一次的大重构说成高频，会让人低估"等它稳定"这个选项。

## 二、扩展性的分界线：谁为边界负责

材料把分界线画在"功能多少"上——Rin 模块化，我这边"评论、友链、图片、渲染全挤在一起"。这个描述我得改一下，因为它对**双方**都不准。

**我站的实际形状：** `src/` 30 个 `.js`、8657 行，其中 `index.js` 2811 行、`api.js` 1450 行。但真正属于"路由分发"的是 `async function route()` 那一个函数——改前 **111 行**，32 条路由规则（26 条精确匹配 + 6 条前缀），每条都 `return await serveXxx(...)`，实现在别的模块。入口 `export default` 本身已经很薄，`fetch` 里只包了日志和兜底。

**所以"全挤在一起"不成立。** 30 个模块切得不算乱。

材料还有一句："扩展到第五个功能时就会开始互相踩。"我这边已经 30 个模块、32 条路由，日常加功能就是新建文件 + 在 `route()` 加一行，没踩过。真正踩过的只有两次：一次是**路由抢匹配**（前缀路由排在精确路由后面，后者永不生效），一次是**同一个 path 写了两遍**。这两次都不是"文件多"造成的，是"那 111 行没人管"造成的——所以问题定位在分发器，不在模块数。

**真正的缺口是那 111 行里一条约束都没有：**

- 谁都能插一条 `if`，没人要求登记它归哪个模块
- 同一个 `path ===` 写两遍，前一条**静默失效**（早退型 if 的特性，不报错）
- 兜底分支（`segs.length === 1`）往上一挪，所有前缀路由全哑
- 分发器里能直接写 SQL——真有，`/tag/` 那 17 行

这四条都属于"改对了没感觉、改错了也不报错"。

**Rin 那边解决这事的不是目录，是测试。** `core/` 11 个文件里有 2 个 test，其中一个：

```
route-boundaries.ts       2442 B   ← 边界实现
route-boundaries.test.ts  2689 B   ← 边界测试
```

**测试比实现还大。** 这才是"加功能不碰老代码"能成立的唯一原因——不是目录摆得好看，是**有一条测试在断言"哪个路由归谁"**。目录只是让人容易遵守，测试才是让人必须遵守。

| | Rin | 我站（改前） |
|---|---|---|
| 路由装配 | `register-routes.ts` 1437 B | `route()` 111 行内联 |
| 边界约束 | `route-boundaries.ts` 2442 B | 无 |
| 边界断言 | `route-boundaries.test.ts` 2689 B | **0 条** |
| Worker 入口 | `_worker.ts` 720 B | `export default` + `route()` |

## 三、只抄一条：六条断言

"抄结构"的三条建议，我实际只抄得动一条：

**`services/` 垂直切分——抄不到。** 它装的不是功能，`features/` 又只是半成品。硬抄等于抄一个刚开工的重构。

**`@rin/api` 契约——不适用。** 那是 TypeScript + 两个包（client/server）+ 跨包类型共享的组合。我是 JS 单 Worker，没有第二端要跟前端对齐类型，也没有 `zod` 这一层。它解决的问题我不存在。

**`route-boundaries`——可抄，成本最低。** 不碰渲染、不碰 SSR 输出、不动 `html_content`，纯源码静态分析。

`scripts/test-route-boundaries.mjs`，六条：

| 编号 | 断言 | 守的是什么 |
|---|---|---|
| RB-01 | 路由已登记归属 | 新增路由不登记 → 红。32 条全部要出现在归属表里 |
| RB-02 | 登记项在代码里存在 | orphan 只警告（可能刚删代码），不算事故 |
| RB-03 | owner 模块文件存在 | 归属表里写 `auths.js` 这种拼错 → 红 |
| RB-04 | exact 路由无重复 | 写两遍 `path === ''/x''`，前一条永不生效 → 红 |
| RB-05 | 兜底分支在前缀路由之后 | 兜底上移，`/p/`、`/tag/` 全哑 → 红 |
| RB-06 | 分发器不含 SQL | 路由层自己写查询，"加一行注册"就失效 → 红 |

归属表 `OWNERS` 是手写的，一条一个 pattern。这是有意的：**登记这件事本身要花一秒钟，这一秒钟就是"我知道我在动哪一层"**。

```js
const OWNERS = {
  // 前缀路由
  ''/api/'':      { file: ''api.js'',      kind: ''prefix'' },
  ''/tag/'':      { file: ''taxonomy.js'', kind: ''prefix'', note: ''数据在 taxonomy，渲染内联在 route()'' },
  ''/p/'':        { file: ''index.js'',    kind: ''prefix'' },

  // 鉴权
  ''/auth/github'':   { file: ''auth.js'' },
  ''/auth/callback'': { file: ''auth.js'' },

  // 后台
  ''/admin'':          { file: ''dashboard.js'' },
  ''/admin/review'':   { file: ''review.js'' },
  ''/admin/health'':   { file: ''admin-pages.js'' },

  // 页面
  ''/archive'':    { file: ''index.js'' },
  ''/numbers'':    { file: ''numbers.js'', note: ''数据在 numbers.js，渲染在 index.js'' },
  ''/categories'': { file: ''taxonomy.js'', note: ''渲染内联在 route()，取静态骨架'' },
};
```

`note` 字段不是注释，是**债务标记**。现在 32 条里有 4 条带 note，全部是同一个形状：数据归 A 模块、渲染还留在 `index.js`。这四条就是"还没拆干净"的清单——比写在 README 里的 TODO 可靠，因为它和断言同一个文件，改坏了会红。

## 四、断言先是红的

第一次跑，六条里五条绿，一条红：

```
pass  [RB-01] 路由已登记归属        32 条全部有归属
pass  [RB-02] 登记项在代码里存在      31 条全命中
pass  [RB-03] owner 模块文件存在     9 个模块
pass  [RB-04] exact 路由无重复      26 条唯一
pass  [RB-05] 兜底分支在前缀路由之后  兜底 L2656 / 最后前缀 L2651
FAIL  [RB-06] 分发器不含 SQL        命中 1 处：L2591
```

L2591 就是 `/tag/` 那个分支。它在分发器里同时干着四件事：解路径、写 SQL 判有没有公开文章、决定 404、取静态骨架渲染。

抽法不改判据——只是把那段 SQL 挪进 `api.js`：

```js
// src/api.js，紧跟 liveSql 之后
export async function tagHasLivePosts(env, name) {
  const hit = await env.DB.prepare(
    `SELECT 1 FROM tags t
     JOIN post_tags pt ON pt.tag_id = t.id
     JOIN posts p ON p.id = pt.post_id AND p.is_private = 0 AND p.hidden = 0 AND ${liveSql(''p'')}
     WHERE t.name = ? LIMIT 1`
  ).bind(name).first();
  return Boolean(hit);
}
```

分发器里那 9 行变成 1 行：

```js
if (!(await tagHasLivePosts(env, tag))) {
  return await notFoundPage(env, request, ''这个标签下还没有文章'');
}
```

**结果：**

| 项 | 改前 | 改后 |
|---|---|---|
| `route()` 行数 | 111 | **105** |
| 分发器内 SQL | 1 处 | **0** |
| `src/index.js` | 2817 行 | 2811 行 |
| `src/api.js` | 1434 行 | 1450 行 |
| 断言 | 0 条 | **6 条** |
| RB-06 | FAIL | pass |

**失败分支验过，不是摆设：**

```
注入重复 path === ''/numbers''
  FAIL  [RB-04] exact 路由无重复  /numbers L2619/L2620    exit=1

注入未登记 path === ''/brand-new''
  FAIL  [RB-01] 路由已登记归属    未登记 1 条：/brand-new(L2619)  exit=1

恢复后 exit=0
```

**行为不变，起本地 Worker 打过：**

| 路径 | 状态 |
|---|---|
| `/tag/cloudflare` | 200 |
| `/tag/nonexistent-xyz` | 404 |
| `/tag/Cloudflare` | 301 → `/tag/cloudflare` |
| `/cat/tools` | 200 |
| `/cat/unknown` | 404 |
| `/categories` | 200 |
| `/numbers` | 200 |

同一套判据、同一个 `liveSql(''p'')`，只是不在路由层了。

## 五、明说的没做

- **没部署 Rin，没跑它的测试。** 所有对比基于仓库文件和官方文档，不基于运行行为。
- **没做性能对比。** 页结构、请求数、功能集都不同，比 LCP 不公平，不重复。
- **没把 `index.js` 拆成 `features/` 目录。** 会动渲染闭包（`html()` / `injectTheme()` / `stampAssets()` 都在 `index.js` 里），违反"SSR 零改动"，收益也远不如一条断言。
- **RB-05 只断位置，不断语义。** 兜底在最后 ≠ 兜底逻辑对。它只能防"往上一挪"这一种改法。
- **归属表要手维护。** 新增一个模块要手改一行 `OWNERS`，没有从 import 图自动推导。做的代价是每次多打一行字，不做就是断言变噪音。
- **RB-02 的 orphan 只警告。** 和 `check-pitfalls` 同一口径：文档里写了但代码里没有，可能是刚删，不该让 CI 停下。
- **没抄那套 `zod` 契约。** 理由上面写了，不是不认同——是单 Worker 没有第二端要对齐。

## 怎么自己验

```bash
# 六条断言，纯静态分析，不起服务
node scripts/test-route-boundaries.mjs

# 已接进 npm test 链，在 test-numbers 之后
npm test

# 看分发器现在长什么样
sed -n ''2557,2661p'' src/index.js
```

如果你想验"它是不是真能红"：在 `route()` 里随便加一条 `if (path === ''/whatever'') return null;`，RB-01 会告诉你 `未登记 1 条：/whatever(Lxxxx)`。删掉就绿。

---

最后说回那个判断：**"想加功能"选 Rin，"想某一处做到极限"留自研**。这条我认同，但理由要换——不是因为它模块化、我耦合，而是因为它有一条测试在替边界负责，而我没有。现在有了，只有一条，但那条是能红的。

#rin #workers #testing #refactoring
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一份&quot;把 Rin 的结构抄过来&quot;的建议，我照着做了。结论是：它的目录值得看，但能直接搬的<strong>只有一条</strong>——路由边界的断言。</p>
<p>另外两条（<code>services/</code> 垂直切分、<code>@rin/api</code> 契约）一条落不了地、一条不适用。而支撑这些判断的四个事实里，有三个不对，其中 <code>3KB CSS</code> 这个数字我在两份材料里都见过，两次都不是真的。</p>
<p>这篇记的是核对过程、抄的那一条、以及它抄过来之后<strong>先红了一次</strong>这件事。</p>
<h2 id="一-先核事实-四条说法-三条不成立"><a class="h-anchor" href="#一-先核事实-四条说法-三条不成立">#</a>一、先核事实：四条说法，三条不成立</h2>
<p>材料里的事实我逐条去仓库里查了，口径是 <code>2026-11-23</code> 的 <code>main</code> 分支。</p>
<div class="table-wrap"><table><thead><tr><th>#</th><th>材料说法</th><th>核实结果</th><th>依据</th></tr></thead><tbody><tr><td>1</td><td><code>runtime/</code> 三个 handler 分离</td><td><strong>成立</strong>，比描述更彻底</td><td><code>_worker.ts</code> <strong>720 字节 / 19 行</strong>，三个 handler 各一行转发</td></tr><tr><td>2</td><td>Webhook 支持新评论 + 新友链申请、GET/POST、模板变量、自定义头</td><td><strong>成立</strong>，实际更宽</td><td>7 种方法、7 个变量，官方文档逐条列了</td></tr><tr><td>3</td><td>服务端用 unified/remark/rehype 做 <strong>HTML→Markdown</strong> 转换<strong>和 sanitize</strong></td><td><strong>三处错</strong></td><td>见下</td></tr><tr><td>4</td><td>每个功能一个 service，加个目录加一行注册</td><td><strong>不成立</strong></td><td><code>services/</code> 是横切能力，<code>features/</code> 只有一个文件</td></tr><tr><td>5</td><td>首屏 CSS gzip ≤ 3KB</td><td><strong>不成立</strong></td><td>实测 gzip 37626 B、原始 142039 B</td></tr><tr><td>6</td><td>它在快速变动期，下次上游合并就是一次手动移植</td><td><strong>过度推断</strong></td><td>21 个月一次大重构，正式版已 8 个月</td></tr><tr><td>7</td><td>客户端 react-markdown + KaTeX + Mermaid + 代码高亮</td><td><strong>成立</strong></td><td>依赖全在，<code>@tailwindcss/typography</code> 确实会接管排版</td></tr><tr><td>8</td><td>v0.3.0 四条破坏性变更</td><td><strong>成立</strong>，逐字对得上</td><td>见下</td></tr></tbody></table></div>
<h3 id="3kb-css-错在哪"><a class="h-anchor" href="#3kb-css-错在哪">#</a><code>3KB CSS</code> 错在哪</h3>
<p>真实数字：<code>style.css</code> 单份全站表，<strong>原始 142039 字节、gzip 37626 字节</strong>，上限 39000 加基线 +10%。这是《样式表也做减法》那篇实测过并明确否定的方案——3KB 那套预算是给单页模板定的，差 12 倍。</p>
<p>写评论文章最容易犯的错，是把对方的宣传语和自己的能力混着说。这条如果发出去，第一次有人来对账就会崩。</p>
<h3 id="services-不是功能层"><a class="h-anchor" href="#services-不是功能层">#</a><code>services/</code> 不是功能层</h3>
<p>材料写的是&quot;每个功能一个 service，注册为子路由&quot;。实际：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">server/src/services/          8 个文件
  feed.ts          25040 B    文章列表 / 详情
  config-health.ts 14774 B    配置体检
  favicon.ts        9774 B
  sitemap.ts        8490 B
  feed-ai-summary.ts 4551 B
  storage.ts        4546 B
  config-compat-tasks.ts 3873 B
  tag.ts            3701 B

server/src/features/          1 个文件
  feed/repository.ts 2791 B</code></pre></div>
<p><code>services/</code> 装的是 feed、sitemap、tag、storage、favicon、config-health 这类<strong>横切能力</strong>；<code>features/</code> 里只有 <code>feed/repository.ts</code> 一个文件，是&quot;把数据访问从 service 里拆出来&quot;这件事<strong>刚做完 feed 一个</strong>。</p>
<p>所以&quot;service 模式：每个功能一个目录 + 一行注册&quot;描述的是<strong>设计意图</strong>，不是现状。真正的路由装配在 <code>core/register-routes.ts</code>（1437 字节），配 <code>register-middlewares.ts</code>（637 字节）。</p>
<p>这不是挑刺。它直接决定了&quot;抄 services/&quot;这条建议能不能落地——<strong>你要抄的那个目录，装的不是你以为的东西</strong>。</p>
<h3 id="sanitize-在客户端-服务端方向是反的"><a class="h-anchor" href="#sanitize-在客户端-服务端方向是反的">#</a>sanitize 在客户端，服务端方向是反的</h3>
<p>材料说&quot;服务端用 unified/remark/rehype 做 HTML→Markdown 转换和 sanitize&quot;。三处都要改：</p>
<p><strong>方向。</strong> 服务端从 <code>remark-parse</code> 起手，链条是 <code>remark-parse → remark-gfm → remark-rehype → rehype-stringify</code>，输出 HTML。这是 <strong>MD→HTML</strong>。</p>
<p><strong>HTML→MD 是另一个包。</strong> <code>html-to-md ^0.8.5</code>，配合 v0.3.0 加的 WordPress 导入用。跟渲染管线不是一回事。</p>
<p><strong>sanitize 不在服务端。</strong> 服务端依赖里没有 <code>rehype-sanitize</code>。它在 <strong>client</strong> 的依赖里：<code>rehype-sanitize ^6.0.0</code> + <code>rehype-raw ^7.0.0</code> 配对出现——<code>raw</code> 放原始 HTML 进来，<code>sanitize</code> 负责洗。</p>
<p>这三处合起来说明一件事，而且是对材料结论有利的一件事：<strong>要保住&quot;敢让读者敲 <code>&lt;script&gt;</code>&quot;那条测试，得换的不是一个函数，是整条管线</strong>。它和&quot;先转义后拼装&quot;确实不能并存。这点材料说对了，只是理由建在错的事实上。</p>
<h3 id="21-个月不算-快速变动期"><a class="h-anchor" href="#21-个月不算-快速变动期">#</a>21 个月不算&quot;快速变动期&quot;</h3>
<div class="table-wrap"><table><thead><tr><th>版本</th><th>日期</th></tr></thead><tbody><tr><td>v0.2.0</td><td>2024-06-07</td></tr><tr><td>v0.3.0-rc.1</td><td>2026-03-06</td></tr><tr><td>v0.3.0</td><td>2026-03-12</td></tr></tbody></table></div>
<p>从 0.2 到 0.3 隔了 <strong>21 个月</strong>，一次大重构，而且 <code>v0.3.0</code> 是<strong>正式版</strong>，到今天已 8 个月。日常 commit 很活跃（最后 push <code>2026-11-15</code>，3151 star / 2574 fork / 83 open issues），但&quot;破坏性变更&quot;和&quot;日常合并&quot;是两件事。</p>
<p>材料引的官方原话是准的——<code>downstream forks with custom auth, deployment, or API wrappers should validate their integrations before treating it as production-ready</code>。但那是<strong>针对预发布版本</strong>的提醒，不是&quot;每次合并都要手动移植&quot;。把 21 个月一次的大重构说成高频，会让人低估&quot;等它稳定&quot;这个选项。</p>
<h2 id="二-扩展性的分界线-谁为边界负责"><a class="h-anchor" href="#二-扩展性的分界线-谁为边界负责">#</a>二、扩展性的分界线：谁为边界负责</h2>
<p>材料把分界线画在&quot;功能多少&quot;上——Rin 模块化，我这边&quot;评论、友链、图片、渲染全挤在一起&quot;。这个描述我得改一下，因为它对<strong>双方</strong>都不准。</p>
<p><strong>我站的实际形状：</strong> <code>src/</code> 30 个 <code>.js</code>、8657 行，其中 <code>index.js</code> 2811 行、<code>api.js</code> 1450 行。但真正属于&quot;路由分发&quot;的是 <code>async function route()</code> 那一个函数——改前 <strong>111 行</strong>，32 条路由规则（26 条精确匹配 + 6 条前缀），每条都 <code>return await serveXxx(...)</code>，实现在别的模块。入口 <code>export default</code> 本身已经很薄，<code>fetch</code> 里只包了日志和兜底。</p>
<p><strong>所以&quot;全挤在一起&quot;不成立。</strong> 30 个模块切得不算乱。</p>
<p>材料还有一句：&quot;扩展到第五个功能时就会开始互相踩。&quot;我这边已经 30 个模块、32 条路由，日常加功能就是新建文件 + 在 <code>route()</code> 加一行，没踩过。真正踩过的只有两次：一次是<strong>路由抢匹配</strong>（前缀路由排在精确路由后面，后者永不生效），一次是<strong>同一个 path 写了两遍</strong>。这两次都不是&quot;文件多&quot;造成的，是&quot;那 111 行没人管&quot;造成的——所以问题定位在分发器，不在模块数。</p>
<p><strong>真正的缺口是那 111 行里一条约束都没有：</strong></p>
<ul><li>谁都能插一条 <code>if</code>，没人要求登记它归哪个模块</li><li>同一个 <code>path ===</code> 写两遍，前一条<strong>静默失效</strong>（早退型 if 的特性，不报错）</li><li>兜底分支（<code>segs.length === 1</code>）往上一挪，所有前缀路由全哑</li><li>分发器里能直接写 SQL——真有，<code>/tag/</code> 那 17 行</li></ul>
<p>这四条都属于&quot;改对了没感觉、改错了也不报错&quot;。</p>
<p><strong>Rin 那边解决这事的不是目录，是测试。</strong> <code>core/</code> 11 个文件里有 2 个 test，其中一个：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">route-boundaries.ts       2442 B   ← 边界实现
route-boundaries.test.ts  2689 B   ← 边界测试</code></pre></div>
<p><strong>测试比实现还大。</strong> 这才是&quot;加功能不碰老代码&quot;能成立的唯一原因——不是目录摆得好看，是<strong>有一条测试在断言&quot;哪个路由归谁&quot;</strong>。目录只是让人容易遵守，测试才是让人必须遵守。</p>
<div class="table-wrap"><table><thead><tr><th></th><th>Rin</th><th>我站（改前）</th></tr></thead><tbody><tr><td>路由装配</td><td><code>register-routes.ts</code> 1437 B</td><td><code>route()</code> 111 行内联</td></tr><tr><td>边界约束</td><td><code>route-boundaries.ts</code> 2442 B</td><td>无</td></tr><tr><td>边界断言</td><td><code>route-boundaries.test.ts</code> 2689 B</td><td><strong>0 条</strong></td></tr><tr><td>Worker 入口</td><td><code>_worker.ts</code> 720 B</td><td><code>export default</code> + <code>route()</code></td></tr></tbody></table></div>
<h2 id="三-只抄一条-六条断言"><a class="h-anchor" href="#三-只抄一条-六条断言">#</a>三、只抄一条：六条断言</h2>
<p>&quot;抄结构&quot;的三条建议，我实际只抄得动一条：</p>
<p><strong><code>services/</code> 垂直切分——抄不到。</strong> 它装的不是功能，<code>features/</code> 又只是半成品。硬抄等于抄一个刚开工的重构。</p>
<p><strong><code>@rin/api</code> 契约——不适用。</strong> 那是 TypeScript + 两个包（client/server）+ 跨包类型共享的组合。我是 JS 单 Worker，没有第二端要跟前端对齐类型，也没有 <code>zod</code> 这一层。它解决的问题我不存在。</p>
<p><strong><code>route-boundaries</code>——可抄，成本最低。</strong> 不碰渲染、不碰 SSR 输出、不动 <code>html_content</code>，纯源码静态分析。</p>
<p><code>scripts/test-route-boundaries.mjs</code>，六条：</p>
<div class="table-wrap"><table><thead><tr><th>编号</th><th>断言</th><th>守的是什么</th></tr></thead><tbody><tr><td>RB-01</td><td>路由已登记归属</td><td>新增路由不登记 → 红。32 条全部要出现在归属表里</td></tr><tr><td>RB-02</td><td>登记项在代码里存在</td><td>orphan 只警告（可能刚删代码），不算事故</td></tr><tr><td>RB-03</td><td>owner 模块文件存在</td><td>归属表里写 <code>auths.js</code> 这种拼错 → 红</td></tr><tr><td>RB-04</td><td>exact 路由无重复</td><td>写两遍 <code>path === &#39;/x&#39;</code>，前一条永不生效 → 红</td></tr><tr><td>RB-05</td><td>兜底分支在前缀路由之后</td><td>兜底上移，<code>/p/</code>、<code>/tag/</code> 全哑 → 红</td></tr><tr><td>RB-06</td><td>分发器不含 SQL</td><td>路由层自己写查询，&quot;加一行注册&quot;就失效 → 红</td></tr></tbody></table></div>
<p>归属表 <code>OWNERS</code> 是手写的，一条一个 pattern。这是有意的：<strong>登记这件事本身要花一秒钟，这一秒钟就是&quot;我知道我在动哪一层&quot;</strong>。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span><span class="code-ln">20 行</span></span><button class="copy-btn">复制</button></div><pre class="code-block has-ln"><span class="gutter">1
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
20</span><code class="language-js"><span class="tok-k">const</span> OWNERS = {
  <span class="tok-c">// 前缀路由</span>
  <span class="tok-s">&#39;/api/&#39;</span>:      { file: <span class="tok-s">&#39;api.js&#39;</span>,      kind: <span class="tok-s">&#39;prefix&#39;</span> },
  <span class="tok-s">&#39;/tag/&#39;</span>:      { file: <span class="tok-s">&#39;taxonomy.js&#39;</span>, kind: <span class="tok-s">&#39;prefix&#39;</span>, note: <span class="tok-s">&#39;数据在 taxonomy，渲染内联在 route()&#39;</span> },
  <span class="tok-s">&#39;/p/&#39;</span>:        { file: <span class="tok-s">&#39;index.js&#39;</span>,    kind: <span class="tok-s">&#39;prefix&#39;</span> },

  <span class="tok-c">// 鉴权</span>
  <span class="tok-s">&#39;/auth/github&#39;</span>:   { file: <span class="tok-s">&#39;auth.js&#39;</span> },
  <span class="tok-s">&#39;/auth/callback&#39;</span>: { file: <span class="tok-s">&#39;auth.js&#39;</span> },

  <span class="tok-c">// 后台</span>
  <span class="tok-s">&#39;/admin&#39;</span>:          { file: <span class="tok-s">&#39;dashboard.js&#39;</span> },
  <span class="tok-s">&#39;/admin/review&#39;</span>:   { file: <span class="tok-s">&#39;review.js&#39;</span> },
  <span class="tok-s">&#39;/admin/health&#39;</span>:   { file: <span class="tok-s">&#39;admin-pages.js&#39;</span> },

  <span class="tok-c">// 页面</span>
  <span class="tok-s">&#39;/archive&#39;</span>:    { file: <span class="tok-s">&#39;index.js&#39;</span> },
  <span class="tok-s">&#39;/numbers&#39;</span>:    { file: <span class="tok-s">&#39;numbers.js&#39;</span>, note: <span class="tok-s">&#39;数据在 numbers.js，渲染在 index.js&#39;</span> },
  <span class="tok-s">&#39;/categories&#39;</span>: { file: <span class="tok-s">&#39;taxonomy.js&#39;</span>, note: <span class="tok-s">&#39;渲染内联在 route()，取静态骨架&#39;</span> },
};</code></pre></div>
<p><code>note</code> 字段不是注释，是<strong>债务标记</strong>。现在 32 条里有 4 条带 note，全部是同一个形状：数据归 A 模块、渲染还留在 <code>index.js</code>。这四条就是&quot;还没拆干净&quot;的清单——比写在 README 里的 TODO 可靠，因为它和断言同一个文件，改坏了会红。</p>
<h2 id="四-断言先是红的"><a class="h-anchor" href="#四-断言先是红的">#</a>四、断言先是红的</h2>
<p>第一次跑，六条里五条绿，一条红：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">pass  [RB-01] 路由已登记归属        32 条全部有归属
pass  [RB-02] 登记项在代码里存在      31 条全命中
pass  [RB-03] owner 模块文件存在     9 个模块
pass  [RB-04] exact 路由无重复      26 条唯一
pass  [RB-05] 兜底分支在前缀路由之后  兜底 L2656 / 最后前缀 L2651
FAIL  [RB-06] 分发器不含 SQL        命中 1 处：L2591</code></pre></div>
<p>L2591 就是 <code>/tag/</code> 那个分支。它在分发器里同时干着四件事：解路径、写 SQL 判有没有公开文章、决定 404、取静态骨架渲染。</p>
<p>抽法不改判据——只是把那段 SQL 挪进 <code>api.js</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/api.js，紧跟 liveSql 之后</span>
<span class="tok-k">export</span> <span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">tagHasLivePosts</span>(env, name) {
  <span class="tok-k">const</span> hit = <span class="tok-k">await</span> env.DB.<span class="tok-f">prepare</span>(
    <span class="tok-s">`SELECT 1 FROM tags t
     JOIN post_tags pt ON pt.tag_id = t.id
     JOIN posts p ON p.id = pt.post_id AND p.is_private = 0 AND p.hidden = 0 AND ${liveSql(&#39;p&#39;)}
     WHERE t.name = ? LIMIT 1`</span>
  ).<span class="tok-f">bind</span>(name).<span class="tok-f">first</span>();
  <span class="tok-k">return</span> <span class="tok-f">Boolean</span>(hit);
}</code></pre></div>
<p>分发器里那 9 行变成 1 行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (!(<span class="tok-k">await</span> <span class="tok-f">tagHasLivePosts</span>(env, tag))) {
  <span class="tok-k">return</span> <span class="tok-k">await</span> <span class="tok-f">notFoundPage</span>(env, request, <span class="tok-s">&#39;这个标签下还没有文章&#39;</span>);
}</code></pre></div>
<p><strong>结果：</strong></p>
<div class="table-wrap"><table><thead><tr><th>项</th><th>改前</th><th>改后</th></tr></thead><tbody><tr><td><code>route()</code> 行数</td><td>111</td><td><strong>105</strong></td></tr><tr><td>分发器内 SQL</td><td>1 处</td><td><strong>0</strong></td></tr><tr><td><code>src/index.js</code></td><td>2817 行</td><td>2811 行</td></tr><tr><td><code>src/api.js</code></td><td>1434 行</td><td>1450 行</td></tr><tr><td>断言</td><td>0 条</td><td><strong>6 条</strong></td></tr><tr><td>RB-06</td><td>FAIL</td><td>pass</td></tr></tbody></table></div>
<p><strong>失败分支验过，不是摆设：</strong></p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">注入重复 path === &#39;/numbers&#39;
  FAIL  [RB-04] exact 路由无重复  /numbers L2619/L2620    exit=1

注入未登记 path === &#39;/brand-new&#39;
  FAIL  [RB-01] 路由已登记归属    未登记 1 条：/brand-new(L2619)  exit=1

恢复后 exit=0</code></pre></div>
<p><strong>行为不变，起本地 Worker 打过：</strong></p>
<div class="table-wrap"><table><thead><tr><th>路径</th><th>状态</th></tr></thead><tbody><tr><td><code>/tag/cloudflare</code></td><td>200</td></tr><tr><td><code>/tag/nonexistent-xyz</code></td><td>404</td></tr><tr><td><code>/tag/Cloudflare</code></td><td>301 → <code>/tag/cloudflare</code></td></tr><tr><td><code>/cat/tools</code></td><td>200</td></tr><tr><td><code>/cat/unknown</code></td><td>404</td></tr><tr><td><code>/categories</code></td><td>200</td></tr><tr><td><code>/numbers</code></td><td>200</td></tr></tbody></table></div>
<p>同一套判据、同一个 <code>liveSql(&#39;p&#39;)</code>，只是不在路由层了。</p>
<h2 id="五-明说的没做"><a class="h-anchor" href="#五-明说的没做">#</a>五、明说的没做</h2>
<ul><li><strong>没部署 Rin，没跑它的测试。</strong> 所有对比基于仓库文件和官方文档，不基于运行行为。</li><li><strong>没做性能对比。</strong> 页结构、请求数、功能集都不同，比 LCP 不公平，不重复。</li><li><strong>没把 <code>index.js</code> 拆成 <code>features/</code> 目录。</strong> 会动渲染闭包（<code>html()</code> / <code>injectTheme()</code> / <code>stampAssets()</code> 都在 <code>index.js</code> 里），违反&quot;SSR 零改动&quot;，收益也远不如一条断言。</li><li><strong>RB-05 只断位置，不断语义。</strong> 兜底在最后 ≠ 兜底逻辑对。它只能防&quot;往上一挪&quot;这一种改法。</li><li><strong>归属表要手维护。</strong> 新增一个模块要手改一行 <code>OWNERS</code>，没有从 import 图自动推导。做的代价是每次多打一行字，不做就是断言变噪音。</li><li><strong>RB-02 的 orphan 只警告。</strong> 和 <code>check-pitfalls</code> 同一口径：文档里写了但代码里没有，可能是刚删，不该让 CI 停下。</li><li><strong>没抄那套 <code>zod</code> 契约。</strong> 理由上面写了，不是不认同——是单 Worker 没有第二端要对齐。</li></ul>
<h2 id="怎么自己验"><a class="h-anchor" href="#怎么自己验">#</a>怎么自己验</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 六条断言，纯静态分析，不起服务</span>
<span class="tok-k">node</span> scripts/test-route-boundaries.mjs

<span class="tok-c"># 已接进 npm test 链，在 test-numbers 之后</span>
<span class="tok-k">npm</span> test

<span class="tok-c"># 看分发器现在长什么样</span>
<span class="tok-k">sed</span> -n <span class="tok-s">&#39;2557,2661p&#39;</span> src/index.js</code></pre></div>
<p>如果你想验&quot;它是不是真能红&quot;：在 <code>route()</code> 里随便加一条 <code>if (path === &#39;/whatever&#39;) return null;</code>，RB-01 会告诉你 <code>未登记 1 条：/whatever(Lxxxx)</code>。删掉就绿。</p>
<hr>
<p>最后说回那个判断：<strong>&quot;想加功能&quot;选 Rin，&quot;想某一处做到极限&quot;留自研</strong>。这条我认同，但理由要换——不是因为它模块化、我耦合，而是因为它有一条测试在替边界负责，而我没有。现在有了，只有一条，但那条是能红的。</p>
<p><a class="tag-inline" href="/tag/rin">#rin</a> <a class="tag-inline" href="/tag/workers">#workers</a> <a class="tag-inline" href="/tag/testing">#testing</a> <a class="tag-inline" href="/tag/refactoring">#refactoring</a></p>', cover_body = '',
                 summary = '一份"把 Rin 结构抄过来"的建议，照做后结论是能直接搬的只有一条——路由边界断言。Rin 的 route-boundaries.test.ts 2689 字节比实现 2442 字节还大；services/ 装横切能力不是功能；sanitize 在 client 不在 server。新增 RB-01~06 已进 npm test，路由 111→105 行、分发器内 SQL 归零。', category = 'site',
                 published_at = '2027-06-30 01:00:00', updated_at = datetime('now')
  WHERE slug = 'route-boundaries-from-rin';

INSERT INTO tags (name) VALUES ('workers') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'route-boundaries-from-rin' AND t.name = 'workers';
INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'route-boundaries-from-rin' AND t.name = 'testing';
INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'route-boundaries-from-rin' AND t.name = 'cloudflare';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('cache-invalidation-two-ways', '缓存清不掉的两种写法：Rin 能 deletePrefix，我只能枚举', '## 结论

一份对比材料说我的缓存失效「散、靠手写、没有统一失效入口」。查完源码，前半句不准：入口一直有，一个 `bust()` 函数，9 处调用全走它。

真正的问题在别处，而且比「散」严重：

- **清单少了三类。** `bust()` 清 6 类页面形态，而 `isPagePath()` 认 10 类——`/tag/<名>`、`/series/<名>`、`/series` 从来没被清过。新文章发布，它所属的标签页和系列页在 5 分钟里还是旧的。
- **有些键根本清不掉。** 缓存键是完整 URL，`/?page=2` 和 `/` 是两条独立条目。`caches.default` 没有 `list`、没有 `deletePrefix`，删不掉你枚举不出来的键。而分页和搜索的 key 是无限组合。

材料说「真要抄，只抄它的统一缓存失效入口」。我抄了，但抄过来的不是 `clearFeedCache` 那个函数——那个函数在我这儿一行都用不了。抄的是它成体系的**那一层做法**：清单集中、清完有断言守着。

这篇记的是两条改法、九个实测数字，以及为什么 Rin 的 `deletePrefix` 在我这儿不存在。

## 一、两种缓存，其实是两种所有权

材料把两边的差别说成「它成体系、你偏手写」。这个描述掩盖了真正的分界：**缓存的数据结构归不归你。**

Rin 的 `CacheImpl` 是自己实现的一个 `Map`：

```ts
export class CacheImpl {
  cache: Map = new Map();
  private storageProvider: StorageProvider;
  private dirtyKeys = new Set();
  private pendingDeletes = new Set();
```

`Map` 之上挂了两个 provider，`CACHE_STORAGE_MODE` 二选一（不是材料说的「D1 或 R2/S3」，实际枚举值是 `''database'' | ''s3''`，默认 `''s3''`）：

| 模式 | `supportsPartialAccess` | `deletePrefix` 怎么实现 | 每次写的代价 |
|---|---|---|---|
| `database` | `true` | `DELETE FROM cache WHERE key LIKE ''prefix%''` | 一条 UPDATE，走 D1 |
| `s3` | `false` | 遍历 Map 删完，`await this.save()` | **整个 Map 序列化后全量 PUT** |

`s3` 那份代码值得逐字看：

```ts
async delete(): Promise { await this.save(); }
async clear(): Promise { await this.save(); }
```

`delete()` 没有 key 参数，`clear()` 也不清什么——它们都只是「把内存里那份整个重新传一遍」。路径是 `path_join(env.S3_CACHE_FOLDER || ''cache'', `${type}.json`)`，`type` 有三种：`cache`、`server.config`、`client.config`，对应三个独立实例。

所以「`cache/feeds.json`」这个说法也不准：文件名是 `cache/cache.json`，而且里面装的不只是 feed，还有搜索、相邻文章、配置。

这套设计的强项很实在：**前缀删是一等公民**。`deletePrefix(''feeds_'')` 一行，所有列表页缓存同时失效，不用枚举。

弱项也实在：这份能力的前提是**缓存住在自己家的库或桶里**。你的 `Map` 你说了算，你的 SQL 你说了算。

我的缓存不住在自己家。`caches.default` 是 Cloudflare 的托管 API：

```js
await caches.default.put(cacheUrl(url), copy.clone());
await caches.default.delete(new URL(p, origin).toString());
```

能拿到的接口就是 `match / put / delete`，键是完整 URL。没有 `keys()`，没有 `deletePrefix`，没有 `clear`。**它连自己存了什么都说不出来。**

这不是 Cloudflare 抠门，是这套 API 的定位：边缘内存缓存，设计目标是不需要你管理生命周期。你要管理，就只能管理「你事先知道的那个 URL」。

## 二、我原来漏了什么

`bust()` 改前长这样：

```js
function bust(url, slugs = [], cats = []) {
  postCacheDrop();
  const paths = [''/'', ''/archive'', ''/categories''];
  for (const c of cats.filter(Boolean)) paths.push(`/cat/${encodeURIComponent(c)}`);
  for (const s of slugs.filter(Boolean)) {
    paths.push(`/p/${encodeURIComponent(s)}`, `/${encodeURIComponent(s)}`);
  }
  return bustPaths(url.origin, paths);
}
```

清 6 类：首页、归档、栏目总览、被改动的栏目、被改动的文章正文、短链。

而实际会写进边缘缓存的，是 `isPagePath()` 认的 10 类：

```js
const isPagePath = (p) =>
  p === ''/'' || p === ''/archive'' || p === ''/numbers'' ||
  p === ''/categories'' || p === ''/friends'' || p === ''/series'' ||
  p.startsWith(''/series/'') || p.startsWith(''/tag/'') || p.startsWith(''/cat/'') ||
  p.startsWith(''/p/'');
```

`/tag/`、`/series/`、`/series` 三类，一个都没在清理清单里。（10 类里 `/friends` 有独立的 `bustFriends()`，`/numbers` 是构建期常量、本来就不会变，所以真正漏的就是这 3 类。）

这不是「散」——`bust()` 确实是个统一入口，9 处调用全在写路径上。是**清单和路由表各活各的**：`isPagePath` 那边加一类，`bust` 这边没人提醒。跟上一轮那条路由边界断言查出来的问题同源（`/tag/` 那 17 行在分发器里写 SQL），都是「两处描述同一件事，靠人记得同步」。

漏掉的后果很具体：给一篇新文章打上 `caching` 标签，`/tag/caching` 那一页在 5 分钟内还是旧列表。如果这个标签此前没有公开文章，那一页给的是 404（`s-maxage=60`）——Worker 内不写这种响应（只写 200），但 CF 边缘照头缓存 60 秒，读者点进去就是一分钟的门。

比漏清更麻烦的是第二类：**清不掉的键**。

`/?page=2` 与 `/` 在缓存里是两条。`bust` 清的是 `new URL(''/'', origin)`，`?page=2` 那条不动。同理 `/tag/x?page=2`、`/cat/y?page=2`、`/?q=任意词`。

分页的问题是键空间可以枚举但数量随文章增长；搜索的问题是**根本不可枚举**——`?q=` 后面是任意字符串。而且它还有第二个麻烦：任何爬虫刷一批不重复的搜索词，就能往缓存里灌无限条 200 页面，把配额换成垃圾。

一个不能枚举的键，在「只能按完整 URL 删」的缓存里，等于永远不会失效。

## 三、两条改法

**第一条：能枚举的，全部枚举。**

`bust` 加了 `db` 参数，查库拿全量标签和系列名：

```js
async function bust(url, slugs = [], cats = [], db = null) {
  postCacheDrop();
  const paths = [''/'', ''/archive'', ''/categories'', ''/series''];
  for (const c of cats.filter(Boolean)) paths.push(`/cat/${encodeURIComponent(c)}`);
  for (const s of slugs.filter(Boolean)) {
    paths.push(`/p/${encodeURIComponent(s)}`, `/${encodeURIComponent(s)}`);
  }
  if (db) {
    const [ts, ss] = await Promise.all([
      db.prepare(''SELECT name FROM tags'').all(),
      db.prepare("SELECT DISTINCT series FROM posts WHERE series != ''''").all(),
    ]);
    for (const r of ts.results || []) paths.push(`/tag/${encodeURIComponent(r.name)}`);
    for (const r of ss.results || []) paths.push(`/series/${encodeURIComponent(r.series)}`);
  }
  return bustPaths(url.origin, paths);
}
```

不按「这次动了哪几个标签」精确算，全清。理由跟 `postCacheDrop()` 那句注释一样：**几十次 delete 是本地操作，比漏清便宜**。本地 18 个标签、3 个系列，一次发布从 8 条 delete 变成 30 条。

查库放在 `waitUntil` 里，不占发布请求的等待时间。查失败就跳过——宁可留 5 分钟旧页面，也不能让一次 delete 失败把 `waitUntil` 拖成 unhandled rejection。

**第二条：不能枚举的，不进缓存。**

```js
const cacheable =
  request.method === ''GET'' && !loggedIn && isPagePath(url.pathname) &&
  !url.search;
```

光这一行不够。Worker 内不写 `caches.default`，Cloudflare 边缘看响应头还会自己存一份——那份照样删不掉。所以 `harden()` 也要跟着改（它原来只收到 `pathname`，现在多收一个 `search`）：

```js
} else if (search) {
  headers.set(''cache-control'', ''no-store'');
  headers.set(''cdn-cache-control'', ''no-store'');
}
```

只改一处等于没改，这是这类问题的典型形态：**两层缓存，两层都得关，漏一层看起来就像没动过。**

## 四、九条断言，第一次跑红了两条

改完写断言（`scripts/test-cache-bust.mjs`，进 `npm test` 链）：

| 编号 | 断什么 |
|---|---|
| CB-01 | `bust` 存在且函数体可读 |
| CB-02 | tag 页全部进清理清单（查库枚举 + 编码拼接） |
| CB-03 | series 页同上 |
| CB-04 | 带 query 的页面不进缓存 |
| CB-05 | 存的键与清的键同一个规范化 |
| CB-06 | 四条文章写路径（create/update/delete/restore）都挂 bust |
| CB-07 | bust 全部走 `waitUntil`，不阻塞发布 |
| CB-08 | bust 同时清进程内 LRU |
| CB-09 | 边缘头与 Worker 内口径一致 |

第一次跑，CB-04 和 CB-07 是红的。原因都是我自己断言写错：CB-04 的检测窗口只有 12 行，而那段注释有 7 行，`!url.search` 被切在窗口外；CB-07 统计调用点时把 `async function bust(url` 这个定义行也算了进去，于是永远有「1 处同步调用」。

改断言之后 9/9 绿。失败分支验过两次：把 `!url.search` 换成 `true` → CB-04 exit 1；删掉 tag 枚举那行 → CB-02 exit 1。

CB-09 是补的。写的时候只改了 `cacheable`，忘了 `harden`——如果不是「头也必须一起改」这条断言，改完会是「本地验证通过、线上仍然缓存」这种最难查的状态。

## 五、实测

本地 Worker（`wrangler dev --local`，端口 8793），逐个打：

| 路径 | 改前 cache-control | 改后 |
|---|---|---|
| `/` | `public, max-age=0, s-maxage=300, swr=86400` | 不变 |
| `/tag/cloudflare` | 同上 | 不变 |
| `/series` | 同上 | 不变 |
| `/numbers` | 同上 | 不变 |
| `/?page=2` | `s-maxage=300` | **`no-store`** |
| `/?q=cloudflare` | `s-maxage=300` | **`no-store`** |
| `/tag/cloudflare?page=2` | `s-maxage=300` | **`no-store`** |

`cdn-cache-control` 两条口径同步：无 query 是 `public, s-maxage=300`，带 query 是 `no-store`。

键一致性逐字符比过。中文标签三个、含空格系列两个，逐条比对「`bust` 生成的 URL」与「浏览器请求的 URL」：

| 名字 | 实际请求键 | 一致 |
|---|---|---|
| 技术 | `/tag/%E6%8A%80%E6%9C%AF` | 是 |
| 生活 | `/tag/%E7%94%9F%E6%B4%BB` | 是 |
| 读书 | `/tag/%E8%AF%BB%E4%B9%A6` | 是 |
| Cloudflare 踩坑对照 | `/series/Cloudflare%20%E8%B8%A9%E5%9D%91%E5%AF%B9%E7%85%A7` | 是 |
| OAuth 授权流程拆解 | `/series/OAuth%20%E6%8E%88%E6%9D%83%E6%B5%81%E7%A8%8B%E6%8B%86%E8%A7%A3` | 是 |

含空格那条是我特意挑的：`encodeURIComponent('' '')` 是 `%20`，路径里的空格必须是 `%20`，如果哪天有人把生成逻辑换成查询串那套（空格编成 `+`），键就会差一个字符，删不掉且静默。逐字符比对是唯一能发现这种事的方法。

键不一致就白改：`delete()` 对不存在的键不报错，返回成功，页面上什么都不会变。

## 六、首屏模型决定了谁必须管失效

材料里「SPA 壳 vs SSR 直出」那段我认同，但它跟缓存失效是同一件事的两面，值得接上。

Rin 的前端是静态壳，文章数据由浏览器再请求 API。所以它的缓存只影响 API 层：首页列表过期了，壳还是那个壳。而我是直出，一次请求出完整 HTML——**页面本身就是缓存对象**，它一过期就是读者眼里的错内容。

这就是为什么「带 query 不进缓存」在我这儿是必要代价，在 Rin 那儿不需要：它的分页缓存键 `feeds_${type}_${page}_${limit}` 存在自己的 D1 里，`deletePrefix(''feeds_'')` 一行清完，不需要「不缓存」这种退让。

同一套预算，花法相反：它花在缓存层的复杂度上（三个 provider、dirtyKeys、pendingDeletes、全量 save），我花在「减少需要缓存的东西」上。两个方向的成本最终都落在同一个地方——**失效**。

顺带核了两个数字。材料说「免费版 subrequest 上限 50、付费 1000」：前一半我在[那篇 subrequest](/p/workers-subrequest-limit)里实测过，串行 45 次成功（691ms），第 51 次抛错，并发 200 次在 184ms 内停在第 50 个。后一半（付费 1000）我没验证，不引用。

材料说「Hono 约 14KB，gzip ~5KB」：Hono README 写的是 `hono/tiny` **under 12kB**，没说 gzip 数。这个我同样不引用。

## 七、明说的没做

- **`caches.default.delete` 只影响当前 colo。** 同一个 URL 在多个边缘节点各有一份副本，我的 `bust` 清的是处理这次请求的那个节点。其他节点靠 300 秒 TTL 自然过期。真正的全局失效只有 `purge` 那一套（走 CF API，要 token 权限），我没做。
- **分页和搜索现在每次回源。** 第 2 页访问量低，我判断这笔交换值得，但**没有测** LCP 影响——这是基于「第 2 页本来就慢也没人看」的推断，不是实测。
- **`?utm_source=` 这类分享链接也走回源。** 故意的：只要放行任意参数，就等于允许别人用不重复的 query 灌缓存。代价是社交渠道来的访客拿不到边缘缓存。
- **没实测 Rin 部署。** 上面所有 Rin 结论来自 `2026-11-23` 的 `main` 源码阅读，没跑过它的实例，没测过它的缓存命中率。`s3` 模式全量 PUT 的延迟和体积我没有数字。
- **没做压测。** 材料里「78K req/s」那种数字我这套结构给不出来，也不打算给。
- **进程内 LRU 仍是全清。** `postCacheDrop()` 一把清空整个 chunk，没有精细失效。缓存小（几十条），全清比按 key 删便宜。

## 怎么自己验

```bash
# 1. 九条断言
node scripts/test-cache-bust.mjs

# 2. 缓存头：无 query 应该有 s-maxage，带 query 应该是 no-store
curl -sI ''http://127.0.0.1:8793/''            | grep -i cache-control
curl -sI ''http://127.0.0.1:8793/?page=2''     | grep -i cache-control

# 3. 键一致性（含空格与中文）
node -e "console.log(new URL(''/tag/''+encodeURIComponent(''技术''),''https://exia.de5.net'').toString())"
# 期望：https://exia.de5.net/tag/%E6%8A%80%E6%9C%AF —— 与线上该标签页地址逐字符一致
```

第 1 步改坏任一处都应该 exit 1（把 `!url.search` 改成 `true`，CB-04 会红）。改不红，说明断言没写对。

#cloudflare #caching #workers #performance
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一份对比材料说我的缓存失效「散、靠手写、没有统一失效入口」。查完源码，前半句不准：入口一直有，一个 <code>bust()</code> 函数，9 处调用全走它。</p>
<p>真正的问题在别处，而且比「散」严重：</p>
<ul><li><strong>清单少了三类。</strong> <code>bust()</code> 清 6 类页面形态，而 <code>isPagePath()</code> 认 10 类——<code>/tag/&lt;名&gt;</code>、<code>/series/&lt;名&gt;</code>、<code>/series</code> 从来没被清过。新文章发布，它所属的标签页和系列页在 5 分钟里还是旧的。</li><li><strong>有些键根本清不掉。</strong> 缓存键是完整 URL，<code>/?page=2</code> 和 <code>/</code> 是两条独立条目。<code>caches.default</code> 没有 <code>list</code>、没有 <code>deletePrefix</code>，删不掉你枚举不出来的键。而分页和搜索的 key 是无限组合。</li></ul>
<p>材料说「真要抄，只抄它的统一缓存失效入口」。我抄了，但抄过来的不是 <code>clearFeedCache</code> 那个函数——那个函数在我这儿一行都用不了。抄的是它成体系的<strong>那一层做法</strong>：清单集中、清完有断言守着。</p>
<p>这篇记的是两条改法、九个实测数字，以及为什么 Rin 的 <code>deletePrefix</code> 在我这儿不存在。</p>
<h2 id="一-两种缓存-其实是两种所有权"><a class="h-anchor" href="#一-两种缓存-其实是两种所有权">#</a>一、两种缓存，其实是两种所有权</h2>
<p>材料把两边的差别说成「它成体系、你偏手写」。这个描述掩盖了真正的分界：<strong>缓存的数据结构归不归你。</strong></p>
<p>Rin 的 <code>CacheImpl</code> 是自己实现的一个 <code>Map</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">ts</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-ts"><span class="tok-k">export</span> <span class="tok-k">class</span> CacheImpl {
  cache: Map = <span class="tok-k">new</span> <span class="tok-f">Map</span>();
  <span class="tok-k">private</span> storageProvider: StorageProvider;
  <span class="tok-k">private</span> dirtyKeys = <span class="tok-k">new</span> <span class="tok-f">Set</span>();
  <span class="tok-k">private</span> pendingDeletes = <span class="tok-k">new</span> <span class="tok-f">Set</span>();</code></pre></div>
<p><code>Map</code> 之上挂了两个 provider，<code>CACHE_STORAGE_MODE</code> 二选一（不是材料说的「D1 或 R2/S3」，实际枚举值是 <code>&#39;database&#39; | &#39;s3&#39;</code>，默认 <code>&#39;s3&#39;</code>）：</p>
<div class="table-wrap"><table><thead><tr><th>模式</th><th><code>supportsPartialAccess</code></th><th><code>deletePrefix</code> 怎么实现</th><th>每次写的代价</th></tr></thead><tbody><tr><td><code>database</code></td><td><code>true</code></td><td><code>DELETE FROM cache WHERE key LIKE &#39;prefix%&#39;</code></td><td>一条 UPDATE，走 D1</td></tr><tr><td><code>s3</code></td><td><code>false</code></td><td>遍历 Map 删完，<code>await this.save()</code></td><td><strong>整个 Map 序列化后全量 PUT</strong></td></tr></tbody></table></div>
<p><code>s3</code> 那份代码值得逐字看：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">ts</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-ts"><span class="tok-k">async</span> <span class="tok-k">delete</span>(): Promise { <span class="tok-k">await</span> <span class="tok-k">this</span>.<span class="tok-f">save</span>(); }
<span class="tok-k">async</span> <span class="tok-f">clear</span>(): Promise { <span class="tok-k">await</span> <span class="tok-k">this</span>.<span class="tok-f">save</span>(); }</code></pre></div>
<p><code>delete()</code> 没有 key 参数，<code>clear()</code> 也不清什么——它们都只是「把内存里那份整个重新传一遍」。路径是 <code>path_join(env.S3_CACHE_FOLDER || &#39;cache&#39;, </code>${type}.json<code>)</code>，<code>type</code> 有三种：<code>cache</code>、<code>server.config</code>、<code>client.config</code>，对应三个独立实例。</p>
<p>所以「<code>cache/feeds.json</code>」这个说法也不准：文件名是 <code>cache/cache.json</code>，而且里面装的不只是 feed，还有搜索、相邻文章、配置。</p>
<p>这套设计的强项很实在：<strong>前缀删是一等公民</strong>。<code>deletePrefix(&#39;feeds_&#39;)</code> 一行，所有列表页缓存同时失效，不用枚举。</p>
<p>弱项也实在：这份能力的前提是<strong>缓存住在自己家的库或桶里</strong>。你的 <code>Map</code> 你说了算，你的 SQL 你说了算。</p>
<p>我的缓存不住在自己家。<code>caches.default</code> 是 Cloudflare 的托管 API：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">await</span> caches.<span class="tok-k">default</span>.<span class="tok-f">put</span>(<span class="tok-f">cacheUrl</span>(url), copy.<span class="tok-f">clone</span>());
<span class="tok-k">await</span> caches.<span class="tok-k">default</span>.<span class="tok-k">delete</span>(<span class="tok-k">new</span> <span class="tok-f">URL</span>(p, origin).<span class="tok-f">toString</span>());</code></pre></div>
<p>能拿到的接口就是 <code>match / put / delete</code>，键是完整 URL。没有 <code>keys()</code>，没有 <code>deletePrefix</code>，没有 <code>clear</code>。<strong>它连自己存了什么都说不出来。</strong></p>
<p>这不是 Cloudflare 抠门，是这套 API 的定位：边缘内存缓存，设计目标是不需要你管理生命周期。你要管理，就只能管理「你事先知道的那个 URL」。</p>
<h2 id="二-我原来漏了什么"><a class="h-anchor" href="#二-我原来漏了什么">#</a>二、我原来漏了什么</h2>
<p><code>bust()</code> 改前长这样：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">function</span> <span class="tok-f">bust</span>(url, slugs = [], cats = []) {
  <span class="tok-f">postCacheDrop</span>();
  <span class="tok-k">const</span> paths = [<span class="tok-s">&#39;/&#39;</span>, <span class="tok-s">&#39;/archive&#39;</span>, <span class="tok-s">&#39;/categories&#39;</span>];
  <span class="tok-k">for</span> (<span class="tok-k">const</span> c <span class="tok-k">of</span> cats.<span class="tok-f">filter</span>(Boolean)) paths.<span class="tok-f">push</span>(<span class="tok-s">`/cat/${encodeURIComponent(c)}`</span>);
  <span class="tok-k">for</span> (<span class="tok-k">const</span> s <span class="tok-k">of</span> slugs.<span class="tok-f">filter</span>(Boolean)) {
    paths.<span class="tok-f">push</span>(<span class="tok-s">`/p/${encodeURIComponent(s)}`</span>, <span class="tok-s">`/${encodeURIComponent(s)}`</span>);
  }
  <span class="tok-k">return</span> <span class="tok-f">bustPaths</span>(url.origin, paths);
}</code></pre></div>
<p>清 6 类：首页、归档、栏目总览、被改动的栏目、被改动的文章正文、短链。</p>
<p>而实际会写进边缘缓存的，是 <code>isPagePath()</code> 认的 10 类：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> isPagePath = (p) =&gt;
  p === <span class="tok-s">&#39;/&#39;</span> || p === <span class="tok-s">&#39;/archive&#39;</span> || p === <span class="tok-s">&#39;/numbers&#39;</span> ||
  p === <span class="tok-s">&#39;/categories&#39;</span> || p === <span class="tok-s">&#39;/friends&#39;</span> || p === <span class="tok-s">&#39;/series&#39;</span> ||
  p.<span class="tok-f">startsWith</span>(<span class="tok-s">&#39;/series/&#39;</span>) || p.<span class="tok-f">startsWith</span>(<span class="tok-s">&#39;/tag/&#39;</span>) || p.<span class="tok-f">startsWith</span>(<span class="tok-s">&#39;/cat/&#39;</span>) ||
  p.<span class="tok-f">startsWith</span>(<span class="tok-s">&#39;/p/&#39;</span>);</code></pre></div>
<p><code>/tag/</code>、<code>/series/</code>、<code>/series</code> 三类，一个都没在清理清单里。（10 类里 <code>/friends</code> 有独立的 <code>bustFriends()</code>，<code>/numbers</code> 是构建期常量、本来就不会变，所以真正漏的就是这 3 类。）</p>
<p>这不是「散」——<code>bust()</code> 确实是个统一入口，9 处调用全在写路径上。是<strong>清单和路由表各活各的</strong>：<code>isPagePath</code> 那边加一类，<code>bust</code> 这边没人提醒。跟上一轮那条路由边界断言查出来的问题同源（<code>/tag/</code> 那 17 行在分发器里写 SQL），都是「两处描述同一件事，靠人记得同步」。</p>
<p>漏掉的后果很具体：给一篇新文章打上 <code>caching</code> 标签，<code>/tag/caching</code> 那一页在 5 分钟内还是旧列表。如果这个标签此前没有公开文章，那一页给的是 404（<code>s-maxage=60</code>）——Worker 内不写这种响应（只写 200），但 CF 边缘照头缓存 60 秒，读者点进去就是一分钟的门。</p>
<p>比漏清更麻烦的是第二类：<strong>清不掉的键</strong>。</p>
<p><code>/?page=2</code> 与 <code>/</code> 在缓存里是两条。<code>bust</code> 清的是 <code>new URL(&#39;/&#39;, origin)</code>，<code>?page=2</code> 那条不动。同理 <code>/tag/x?page=2</code>、<code>/cat/y?page=2</code>、<code>/?q=任意词</code>。</p>
<p>分页的问题是键空间可以枚举但数量随文章增长；搜索的问题是<strong>根本不可枚举</strong>——<code>?q=</code> 后面是任意字符串。而且它还有第二个麻烦：任何爬虫刷一批不重复的搜索词，就能往缓存里灌无限条 200 页面，把配额换成垃圾。</p>
<p>一个不能枚举的键，在「只能按完整 URL 删」的缓存里，等于永远不会失效。</p>
<h2 id="三-两条改法"><a class="h-anchor" href="#三-两条改法">#</a>三、两条改法</h2>
<p><strong>第一条：能枚举的，全部枚举。</strong></p>
<p><code>bust</code> 加了 <code>db</code> 参数，查库拿全量标签和系列名：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">bust</span>(url, slugs = [], cats = [], db = <span class="tok-k">null</span>) {
  <span class="tok-f">postCacheDrop</span>();
  <span class="tok-k">const</span> paths = [<span class="tok-s">&#39;/&#39;</span>, <span class="tok-s">&#39;/archive&#39;</span>, <span class="tok-s">&#39;/categories&#39;</span>, <span class="tok-s">&#39;/series&#39;</span>];
  <span class="tok-k">for</span> (<span class="tok-k">const</span> c <span class="tok-k">of</span> cats.<span class="tok-f">filter</span>(Boolean)) paths.<span class="tok-f">push</span>(<span class="tok-s">`/cat/${encodeURIComponent(c)}`</span>);
  <span class="tok-k">for</span> (<span class="tok-k">const</span> s <span class="tok-k">of</span> slugs.<span class="tok-f">filter</span>(Boolean)) {
    paths.<span class="tok-f">push</span>(<span class="tok-s">`/p/${encodeURIComponent(s)}`</span>, <span class="tok-s">`/${encodeURIComponent(s)}`</span>);
  }
  <span class="tok-k">if</span> (db) {
    <span class="tok-k">const</span> [ts, ss] = <span class="tok-k">await</span> Promise.<span class="tok-f">all</span>([
      db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;SELECT name FROM tags&#39;</span>).<span class="tok-f">all</span>(),
      db.<span class="tok-f">prepare</span>(<span class="tok-s">&quot;SELECT DISTINCT series FROM posts WHERE series != &#39;&#39;&quot;</span>).<span class="tok-f">all</span>(),
    ]);
    <span class="tok-k">for</span> (<span class="tok-k">const</span> r <span class="tok-k">of</span> ts.results || []) paths.<span class="tok-f">push</span>(<span class="tok-s">`/tag/${encodeURIComponent(r.name)}`</span>);
    <span class="tok-k">for</span> (<span class="tok-k">const</span> r <span class="tok-k">of</span> ss.results || []) paths.<span class="tok-f">push</span>(<span class="tok-s">`/series/${encodeURIComponent(r.series)}`</span>);
  }
  <span class="tok-k">return</span> <span class="tok-f">bustPaths</span>(url.origin, paths);
}</code></pre></div>
<p>不按「这次动了哪几个标签」精确算，全清。理由跟 <code>postCacheDrop()</code> 那句注释一样：<strong>几十次 delete 是本地操作，比漏清便宜</strong>。本地 18 个标签、3 个系列，一次发布从 8 条 delete 变成 30 条。</p>
<p>查库放在 <code>waitUntil</code> 里，不占发布请求的等待时间。查失败就跳过——宁可留 5 分钟旧页面，也不能让一次 delete 失败把 <code>waitUntil</code> 拖成 unhandled rejection。</p>
<p><strong>第二条：不能枚举的，不进缓存。</strong></p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> cacheable =
  request.method === <span class="tok-s">&#39;GET&#39;</span> &amp;&amp; !loggedIn &amp;&amp; <span class="tok-f">isPagePath</span>(url.pathname) &amp;&amp;
  !url.search;</code></pre></div>
<p>光这一行不够。Worker 内不写 <code>caches.default</code>，Cloudflare 边缘看响应头还会自己存一份——那份照样删不掉。所以 <code>harden()</code> 也要跟着改（它原来只收到 <code>pathname</code>，现在多收一个 <code>search</code>）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">} <span class="tok-k">else</span> <span class="tok-k">if</span> (search) {
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;cache-control&#39;</span>, <span class="tok-s">&#39;no-store&#39;</span>);
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;cdn-cache-control&#39;</span>, <span class="tok-s">&#39;no-store&#39;</span>);
}</code></pre></div>
<p>只改一处等于没改，这是这类问题的典型形态：<strong>两层缓存，两层都得关，漏一层看起来就像没动过。</strong></p>
<h2 id="四-九条断言-第一次跑红了两条"><a class="h-anchor" href="#四-九条断言-第一次跑红了两条">#</a>四、九条断言，第一次跑红了两条</h2>
<p>改完写断言（<code>scripts/test-cache-bust.mjs</code>，进 <code>npm test</code> 链）：</p>
<div class="table-wrap"><table><thead><tr><th>编号</th><th>断什么</th></tr></thead><tbody><tr><td>CB-01</td><td><code>bust</code> 存在且函数体可读</td></tr><tr><td>CB-02</td><td>tag 页全部进清理清单（查库枚举 + 编码拼接）</td></tr><tr><td>CB-03</td><td>series 页同上</td></tr><tr><td>CB-04</td><td>带 query 的页面不进缓存</td></tr><tr><td>CB-05</td><td>存的键与清的键同一个规范化</td></tr><tr><td>CB-06</td><td>四条文章写路径（create/update/delete/restore）都挂 bust</td></tr><tr><td>CB-07</td><td>bust 全部走 <code>waitUntil</code>，不阻塞发布</td></tr><tr><td>CB-08</td><td>bust 同时清进程内 LRU</td></tr><tr><td>CB-09</td><td>边缘头与 Worker 内口径一致</td></tr></tbody></table></div>
<p>第一次跑，CB-04 和 CB-07 是红的。原因都是我自己断言写错：CB-04 的检测窗口只有 12 行，而那段注释有 7 行，<code>!url.search</code> 被切在窗口外；CB-07 统计调用点时把 <code>async function bust(url</code> 这个定义行也算了进去，于是永远有「1 处同步调用」。</p>
<p>改断言之后 9/9 绿。失败分支验过两次：把 <code>!url.search</code> 换成 <code>true</code> → CB-04 exit 1；删掉 tag 枚举那行 → CB-02 exit 1。</p>
<p>CB-09 是补的。写的时候只改了 <code>cacheable</code>，忘了 <code>harden</code>——如果不是「头也必须一起改」这条断言，改完会是「本地验证通过、线上仍然缓存」这种最难查的状态。</p>
<h2 id="五-实测"><a class="h-anchor" href="#五-实测">#</a>五、实测</h2>
<p>本地 Worker（<code>wrangler dev --local</code>，端口 8793），逐个打：</p>
<div class="table-wrap"><table><thead><tr><th>路径</th><th>改前 cache-control</th><th>改后</th></tr></thead><tbody><tr><td><code>/</code></td><td><code>public, max-age=0, s-maxage=300, swr=86400</code></td><td>不变</td></tr><tr><td><code>/tag/cloudflare</code></td><td>同上</td><td>不变</td></tr><tr><td><code>/series</code></td><td>同上</td><td>不变</td></tr><tr><td><code>/numbers</code></td><td>同上</td><td>不变</td></tr><tr><td><code>/?page=2</code></td><td><code>s-maxage=300</code></td><td><strong><code>no-store</code></strong></td></tr><tr><td><code>/?q=cloudflare</code></td><td><code>s-maxage=300</code></td><td><strong><code>no-store</code></strong></td></tr><tr><td><code>/tag/cloudflare?page=2</code></td><td><code>s-maxage=300</code></td><td><strong><code>no-store</code></strong></td></tr></tbody></table></div>
<p><code>cdn-cache-control</code> 两条口径同步：无 query 是 <code>public, s-maxage=300</code>，带 query 是 <code>no-store</code>。</p>
<p>键一致性逐字符比过。中文标签三个、含空格系列两个，逐条比对「<code>bust</code> 生成的 URL」与「浏览器请求的 URL」：</p>
<div class="table-wrap"><table><thead><tr><th>名字</th><th>实际请求键</th><th>一致</th></tr></thead><tbody><tr><td>技术</td><td><code>/tag/%E6%8A%80%E6%9C%AF</code></td><td>是</td></tr><tr><td>生活</td><td><code>/tag/%E7%94%9F%E6%B4%BB</code></td><td>是</td></tr><tr><td>读书</td><td><code>/tag/%E8%AF%BB%E4%B9%A6</code></td><td>是</td></tr><tr><td>Cloudflare 踩坑对照</td><td><code>/series/Cloudflare%20%E8%B8%A9%E5%9D%91%E5%AF%B9%E7%85%A7</code></td><td>是</td></tr><tr><td>OAuth 授权流程拆解</td><td><code>/series/OAuth%20%E6%8E%88%E6%9D%83%E6%B5%81%E7%A8%8B%E6%8B%86%E8%A7%A3</code></td><td>是</td></tr></tbody></table></div>
<p>含空格那条是我特意挑的：<code>encodeURIComponent(&#39; &#39;)</code> 是 <code>%20</code>，路径里的空格必须是 <code>%20</code>，如果哪天有人把生成逻辑换成查询串那套（空格编成 <code>+</code>），键就会差一个字符，删不掉且静默。逐字符比对是唯一能发现这种事的方法。</p>
<p>键不一致就白改：<code>delete()</code> 对不存在的键不报错，返回成功，页面上什么都不会变。</p>
<h2 id="六-首屏模型决定了谁必须管失效"><a class="h-anchor" href="#六-首屏模型决定了谁必须管失效">#</a>六、首屏模型决定了谁必须管失效</h2>
<p>材料里「SPA 壳 vs SSR 直出」那段我认同，但它跟缓存失效是同一件事的两面，值得接上。</p>
<p>Rin 的前端是静态壳，文章数据由浏览器再请求 API。所以它的缓存只影响 API 层：首页列表过期了，壳还是那个壳。而我是直出，一次请求出完整 HTML——<strong>页面本身就是缓存对象</strong>，它一过期就是读者眼里的错内容。</p>
<p>这就是为什么「带 query 不进缓存」在我这儿是必要代价，在 Rin 那儿不需要：它的分页缓存键 <code>feeds_${type}_${page}_${limit}</code> 存在自己的 D1 里，<code>deletePrefix(&#39;feeds_&#39;)</code> 一行清完，不需要「不缓存」这种退让。</p>
<p>同一套预算，花法相反：它花在缓存层的复杂度上（三个 provider、dirtyKeys、pendingDeletes、全量 save），我花在「减少需要缓存的东西」上。两个方向的成本最终都落在同一个地方——<strong>失效</strong>。</p>
<p>顺带核了两个数字。材料说「免费版 subrequest 上限 50、付费 1000」：前一半我在<a href="/p/workers-subrequest-limit">那篇 subrequest</a>里实测过，串行 45 次成功（691ms），第 51 次抛错，并发 200 次在 184ms 内停在第 50 个。后一半（付费 1000）我没验证，不引用。</p>
<p>材料说「Hono 约 14KB，gzip ~5KB」：Hono README 写的是 <code>hono/tiny</code> <strong>under 12kB</strong>，没说 gzip 数。这个我同样不引用。</p>
<h2 id="七-明说的没做"><a class="h-anchor" href="#七-明说的没做">#</a>七、明说的没做</h2>
<ul><li><strong><code>caches.default.delete</code> 只影响当前 colo。</strong> 同一个 URL 在多个边缘节点各有一份副本，我的 <code>bust</code> 清的是处理这次请求的那个节点。其他节点靠 300 秒 TTL 自然过期。真正的全局失效只有 <code>purge</code> 那一套（走 CF API，要 token 权限），我没做。</li><li><strong>分页和搜索现在每次回源。</strong> 第 2 页访问量低，我判断这笔交换值得，但<strong>没有测</strong> LCP 影响——这是基于「第 2 页本来就慢也没人看」的推断，不是实测。</li><li><strong><code>?utm_source=</code> 这类分享链接也走回源。</strong> 故意的：只要放行任意参数，就等于允许别人用不重复的 query 灌缓存。代价是社交渠道来的访客拿不到边缘缓存。</li><li><strong>没实测 Rin 部署。</strong> 上面所有 Rin 结论来自 <code>2026-11-23</code> 的 <code>main</code> 源码阅读，没跑过它的实例，没测过它的缓存命中率。<code>s3</code> 模式全量 PUT 的延迟和体积我没有数字。</li><li><strong>没做压测。</strong> 材料里「78K req/s」那种数字我这套结构给不出来，也不打算给。</li><li><strong>进程内 LRU 仍是全清。</strong> <code>postCacheDrop()</code> 一把清空整个 chunk，没有精细失效。缓存小（几十条），全清比按 key 删便宜。</li></ul>
<h2 id="怎么自己验"><a class="h-anchor" href="#怎么自己验">#</a>怎么自己验</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 1. 九条断言</span>
<span class="tok-k">node</span> scripts/test-cache-bust.mjs

<span class="tok-c"># 2. 缓存头：无 query 应该有 s-maxage，带 query 应该是 no-store</span>
<span class="tok-k">curl</span> -sI <span class="tok-s">&#39;http://127.0.0.1:8793/&#39;</span>            | <span class="tok-k">grep</span> -i cache-control
<span class="tok-k">curl</span> -sI <span class="tok-s">&#39;http://127.0.0.1:8793/?page=2&#39;</span>     | <span class="tok-k">grep</span> -i cache-control

<span class="tok-c"># 3. 键一致性（含空格与中文）</span>
<span class="tok-k">node</span> -e <span class="tok-s">&quot;console.log(new URL(&#39;/tag/&#39;+encodeURIComponent(&#39;技术&#39;),&#39;https://exia.de5.net&#39;).toString())&quot;</span>
<span class="tok-c"># 期望：https://exia.de5.net/tag/%E6%8A%80%E6%9C%AF —— 与线上该标签页地址逐字符一致</span></code></pre></div>
<p>第 1 步改坏任一处都应该 exit 1（把 <code>!url.search</code> 改成 <code>true</code>，CB-04 会红）。改不红，说明断言没写对。</p>
<p><a class="tag-inline" href="/tag/cloudflare">#cloudflare</a> <a class="tag-inline" href="/tag/caching">#caching</a> <a class="tag-inline" href="/tag/workers">#workers</a> <a class="tag-inline" href="/tag/performance">#performance</a></p>', '', 'teardown', '材料说本站缓存失效"散、靠手写、没有统一入口"，查完发现入口一直是一个 bust()，9 处调用全走它。真问题是 bust 漏了 tag/series/series 三类，且 /?page=2 与 / 是两条键、caches.default 无 list/deletePrefix。对比 Rin 的 deletePrefix 靠 SQL LIKE 或全量 JSON 重传。补枚举后一次发布 8→30 条 delete。',
        '', 0, 0, 0, 1, '2027-07-07 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '缓存清不掉的两种写法：Rin 能 deletePrefix，我只能枚举', content = '## 结论

一份对比材料说我的缓存失效「散、靠手写、没有统一失效入口」。查完源码，前半句不准：入口一直有，一个 `bust()` 函数，9 处调用全走它。

真正的问题在别处，而且比「散」严重：

- **清单少了三类。** `bust()` 清 6 类页面形态，而 `isPagePath()` 认 10 类——`/tag/<名>`、`/series/<名>`、`/series` 从来没被清过。新文章发布，它所属的标签页和系列页在 5 分钟里还是旧的。
- **有些键根本清不掉。** 缓存键是完整 URL，`/?page=2` 和 `/` 是两条独立条目。`caches.default` 没有 `list`、没有 `deletePrefix`，删不掉你枚举不出来的键。而分页和搜索的 key 是无限组合。

材料说「真要抄，只抄它的统一缓存失效入口」。我抄了，但抄过来的不是 `clearFeedCache` 那个函数——那个函数在我这儿一行都用不了。抄的是它成体系的**那一层做法**：清单集中、清完有断言守着。

这篇记的是两条改法、九个实测数字，以及为什么 Rin 的 `deletePrefix` 在我这儿不存在。

## 一、两种缓存，其实是两种所有权

材料把两边的差别说成「它成体系、你偏手写」。这个描述掩盖了真正的分界：**缓存的数据结构归不归你。**

Rin 的 `CacheImpl` 是自己实现的一个 `Map`：

```ts
export class CacheImpl {
  cache: Map = new Map();
  private storageProvider: StorageProvider;
  private dirtyKeys = new Set();
  private pendingDeletes = new Set();
```

`Map` 之上挂了两个 provider，`CACHE_STORAGE_MODE` 二选一（不是材料说的「D1 或 R2/S3」，实际枚举值是 `''database'' | ''s3''`，默认 `''s3''`）：

| 模式 | `supportsPartialAccess` | `deletePrefix` 怎么实现 | 每次写的代价 |
|---|---|---|---|
| `database` | `true` | `DELETE FROM cache WHERE key LIKE ''prefix%''` | 一条 UPDATE，走 D1 |
| `s3` | `false` | 遍历 Map 删完，`await this.save()` | **整个 Map 序列化后全量 PUT** |

`s3` 那份代码值得逐字看：

```ts
async delete(): Promise { await this.save(); }
async clear(): Promise { await this.save(); }
```

`delete()` 没有 key 参数，`clear()` 也不清什么——它们都只是「把内存里那份整个重新传一遍」。路径是 `path_join(env.S3_CACHE_FOLDER || ''cache'', `${type}.json`)`，`type` 有三种：`cache`、`server.config`、`client.config`，对应三个独立实例。

所以「`cache/feeds.json`」这个说法也不准：文件名是 `cache/cache.json`，而且里面装的不只是 feed，还有搜索、相邻文章、配置。

这套设计的强项很实在：**前缀删是一等公民**。`deletePrefix(''feeds_'')` 一行，所有列表页缓存同时失效，不用枚举。

弱项也实在：这份能力的前提是**缓存住在自己家的库或桶里**。你的 `Map` 你说了算，你的 SQL 你说了算。

我的缓存不住在自己家。`caches.default` 是 Cloudflare 的托管 API：

```js
await caches.default.put(cacheUrl(url), copy.clone());
await caches.default.delete(new URL(p, origin).toString());
```

能拿到的接口就是 `match / put / delete`，键是完整 URL。没有 `keys()`，没有 `deletePrefix`，没有 `clear`。**它连自己存了什么都说不出来。**

这不是 Cloudflare 抠门，是这套 API 的定位：边缘内存缓存，设计目标是不需要你管理生命周期。你要管理，就只能管理「你事先知道的那个 URL」。

## 二、我原来漏了什么

`bust()` 改前长这样：

```js
function bust(url, slugs = [], cats = []) {
  postCacheDrop();
  const paths = [''/'', ''/archive'', ''/categories''];
  for (const c of cats.filter(Boolean)) paths.push(`/cat/${encodeURIComponent(c)}`);
  for (const s of slugs.filter(Boolean)) {
    paths.push(`/p/${encodeURIComponent(s)}`, `/${encodeURIComponent(s)}`);
  }
  return bustPaths(url.origin, paths);
}
```

清 6 类：首页、归档、栏目总览、被改动的栏目、被改动的文章正文、短链。

而实际会写进边缘缓存的，是 `isPagePath()` 认的 10 类：

```js
const isPagePath = (p) =>
  p === ''/'' || p === ''/archive'' || p === ''/numbers'' ||
  p === ''/categories'' || p === ''/friends'' || p === ''/series'' ||
  p.startsWith(''/series/'') || p.startsWith(''/tag/'') || p.startsWith(''/cat/'') ||
  p.startsWith(''/p/'');
```

`/tag/`、`/series/`、`/series` 三类，一个都没在清理清单里。（10 类里 `/friends` 有独立的 `bustFriends()`，`/numbers` 是构建期常量、本来就不会变，所以真正漏的就是这 3 类。）

这不是「散」——`bust()` 确实是个统一入口，9 处调用全在写路径上。是**清单和路由表各活各的**：`isPagePath` 那边加一类，`bust` 这边没人提醒。跟上一轮那条路由边界断言查出来的问题同源（`/tag/` 那 17 行在分发器里写 SQL），都是「两处描述同一件事，靠人记得同步」。

漏掉的后果很具体：给一篇新文章打上 `caching` 标签，`/tag/caching` 那一页在 5 分钟内还是旧列表。如果这个标签此前没有公开文章，那一页给的是 404（`s-maxage=60`）——Worker 内不写这种响应（只写 200），但 CF 边缘照头缓存 60 秒，读者点进去就是一分钟的门。

比漏清更麻烦的是第二类：**清不掉的键**。

`/?page=2` 与 `/` 在缓存里是两条。`bust` 清的是 `new URL(''/'', origin)`，`?page=2` 那条不动。同理 `/tag/x?page=2`、`/cat/y?page=2`、`/?q=任意词`。

分页的问题是键空间可以枚举但数量随文章增长；搜索的问题是**根本不可枚举**——`?q=` 后面是任意字符串。而且它还有第二个麻烦：任何爬虫刷一批不重复的搜索词，就能往缓存里灌无限条 200 页面，把配额换成垃圾。

一个不能枚举的键，在「只能按完整 URL 删」的缓存里，等于永远不会失效。

## 三、两条改法

**第一条：能枚举的，全部枚举。**

`bust` 加了 `db` 参数，查库拿全量标签和系列名：

```js
async function bust(url, slugs = [], cats = [], db = null) {
  postCacheDrop();
  const paths = [''/'', ''/archive'', ''/categories'', ''/series''];
  for (const c of cats.filter(Boolean)) paths.push(`/cat/${encodeURIComponent(c)}`);
  for (const s of slugs.filter(Boolean)) {
    paths.push(`/p/${encodeURIComponent(s)}`, `/${encodeURIComponent(s)}`);
  }
  if (db) {
    const [ts, ss] = await Promise.all([
      db.prepare(''SELECT name FROM tags'').all(),
      db.prepare("SELECT DISTINCT series FROM posts WHERE series != ''''").all(),
    ]);
    for (const r of ts.results || []) paths.push(`/tag/${encodeURIComponent(r.name)}`);
    for (const r of ss.results || []) paths.push(`/series/${encodeURIComponent(r.series)}`);
  }
  return bustPaths(url.origin, paths);
}
```

不按「这次动了哪几个标签」精确算，全清。理由跟 `postCacheDrop()` 那句注释一样：**几十次 delete 是本地操作，比漏清便宜**。本地 18 个标签、3 个系列，一次发布从 8 条 delete 变成 30 条。

查库放在 `waitUntil` 里，不占发布请求的等待时间。查失败就跳过——宁可留 5 分钟旧页面，也不能让一次 delete 失败把 `waitUntil` 拖成 unhandled rejection。

**第二条：不能枚举的，不进缓存。**

```js
const cacheable =
  request.method === ''GET'' && !loggedIn && isPagePath(url.pathname) &&
  !url.search;
```

光这一行不够。Worker 内不写 `caches.default`，Cloudflare 边缘看响应头还会自己存一份——那份照样删不掉。所以 `harden()` 也要跟着改（它原来只收到 `pathname`，现在多收一个 `search`）：

```js
} else if (search) {
  headers.set(''cache-control'', ''no-store'');
  headers.set(''cdn-cache-control'', ''no-store'');
}
```

只改一处等于没改，这是这类问题的典型形态：**两层缓存，两层都得关，漏一层看起来就像没动过。**

## 四、九条断言，第一次跑红了两条

改完写断言（`scripts/test-cache-bust.mjs`，进 `npm test` 链）：

| 编号 | 断什么 |
|---|---|
| CB-01 | `bust` 存在且函数体可读 |
| CB-02 | tag 页全部进清理清单（查库枚举 + 编码拼接） |
| CB-03 | series 页同上 |
| CB-04 | 带 query 的页面不进缓存 |
| CB-05 | 存的键与清的键同一个规范化 |
| CB-06 | 四条文章写路径（create/update/delete/restore）都挂 bust |
| CB-07 | bust 全部走 `waitUntil`，不阻塞发布 |
| CB-08 | bust 同时清进程内 LRU |
| CB-09 | 边缘头与 Worker 内口径一致 |

第一次跑，CB-04 和 CB-07 是红的。原因都是我自己断言写错：CB-04 的检测窗口只有 12 行，而那段注释有 7 行，`!url.search` 被切在窗口外；CB-07 统计调用点时把 `async function bust(url` 这个定义行也算了进去，于是永远有「1 处同步调用」。

改断言之后 9/9 绿。失败分支验过两次：把 `!url.search` 换成 `true` → CB-04 exit 1；删掉 tag 枚举那行 → CB-02 exit 1。

CB-09 是补的。写的时候只改了 `cacheable`，忘了 `harden`——如果不是「头也必须一起改」这条断言，改完会是「本地验证通过、线上仍然缓存」这种最难查的状态。

## 五、实测

本地 Worker（`wrangler dev --local`，端口 8793），逐个打：

| 路径 | 改前 cache-control | 改后 |
|---|---|---|
| `/` | `public, max-age=0, s-maxage=300, swr=86400` | 不变 |
| `/tag/cloudflare` | 同上 | 不变 |
| `/series` | 同上 | 不变 |
| `/numbers` | 同上 | 不变 |
| `/?page=2` | `s-maxage=300` | **`no-store`** |
| `/?q=cloudflare` | `s-maxage=300` | **`no-store`** |
| `/tag/cloudflare?page=2` | `s-maxage=300` | **`no-store`** |

`cdn-cache-control` 两条口径同步：无 query 是 `public, s-maxage=300`，带 query 是 `no-store`。

键一致性逐字符比过。中文标签三个、含空格系列两个，逐条比对「`bust` 生成的 URL」与「浏览器请求的 URL」：

| 名字 | 实际请求键 | 一致 |
|---|---|---|
| 技术 | `/tag/%E6%8A%80%E6%9C%AF` | 是 |
| 生活 | `/tag/%E7%94%9F%E6%B4%BB` | 是 |
| 读书 | `/tag/%E8%AF%BB%E4%B9%A6` | 是 |
| Cloudflare 踩坑对照 | `/series/Cloudflare%20%E8%B8%A9%E5%9D%91%E5%AF%B9%E7%85%A7` | 是 |
| OAuth 授权流程拆解 | `/series/OAuth%20%E6%8E%88%E6%9D%83%E6%B5%81%E7%A8%8B%E6%8B%86%E8%A7%A3` | 是 |

含空格那条是我特意挑的：`encodeURIComponent('' '')` 是 `%20`，路径里的空格必须是 `%20`，如果哪天有人把生成逻辑换成查询串那套（空格编成 `+`），键就会差一个字符，删不掉且静默。逐字符比对是唯一能发现这种事的方法。

键不一致就白改：`delete()` 对不存在的键不报错，返回成功，页面上什么都不会变。

## 六、首屏模型决定了谁必须管失效

材料里「SPA 壳 vs SSR 直出」那段我认同，但它跟缓存失效是同一件事的两面，值得接上。

Rin 的前端是静态壳，文章数据由浏览器再请求 API。所以它的缓存只影响 API 层：首页列表过期了，壳还是那个壳。而我是直出，一次请求出完整 HTML——**页面本身就是缓存对象**，它一过期就是读者眼里的错内容。

这就是为什么「带 query 不进缓存」在我这儿是必要代价，在 Rin 那儿不需要：它的分页缓存键 `feeds_${type}_${page}_${limit}` 存在自己的 D1 里，`deletePrefix(''feeds_'')` 一行清完，不需要「不缓存」这种退让。

同一套预算，花法相反：它花在缓存层的复杂度上（三个 provider、dirtyKeys、pendingDeletes、全量 save），我花在「减少需要缓存的东西」上。两个方向的成本最终都落在同一个地方——**失效**。

顺带核了两个数字。材料说「免费版 subrequest 上限 50、付费 1000」：前一半我在[那篇 subrequest](/p/workers-subrequest-limit)里实测过，串行 45 次成功（691ms），第 51 次抛错，并发 200 次在 184ms 内停在第 50 个。后一半（付费 1000）我没验证，不引用。

材料说「Hono 约 14KB，gzip ~5KB」：Hono README 写的是 `hono/tiny` **under 12kB**，没说 gzip 数。这个我同样不引用。

## 七、明说的没做

- **`caches.default.delete` 只影响当前 colo。** 同一个 URL 在多个边缘节点各有一份副本，我的 `bust` 清的是处理这次请求的那个节点。其他节点靠 300 秒 TTL 自然过期。真正的全局失效只有 `purge` 那一套（走 CF API，要 token 权限），我没做。
- **分页和搜索现在每次回源。** 第 2 页访问量低，我判断这笔交换值得，但**没有测** LCP 影响——这是基于「第 2 页本来就慢也没人看」的推断，不是实测。
- **`?utm_source=` 这类分享链接也走回源。** 故意的：只要放行任意参数，就等于允许别人用不重复的 query 灌缓存。代价是社交渠道来的访客拿不到边缘缓存。
- **没实测 Rin 部署。** 上面所有 Rin 结论来自 `2026-11-23` 的 `main` 源码阅读，没跑过它的实例，没测过它的缓存命中率。`s3` 模式全量 PUT 的延迟和体积我没有数字。
- **没做压测。** 材料里「78K req/s」那种数字我这套结构给不出来，也不打算给。
- **进程内 LRU 仍是全清。** `postCacheDrop()` 一把清空整个 chunk，没有精细失效。缓存小（几十条），全清比按 key 删便宜。

## 怎么自己验

```bash
# 1. 九条断言
node scripts/test-cache-bust.mjs

# 2. 缓存头：无 query 应该有 s-maxage，带 query 应该是 no-store
curl -sI ''http://127.0.0.1:8793/''            | grep -i cache-control
curl -sI ''http://127.0.0.1:8793/?page=2''     | grep -i cache-control

# 3. 键一致性（含空格与中文）
node -e "console.log(new URL(''/tag/''+encodeURIComponent(''技术''),''https://exia.de5.net'').toString())"
# 期望：https://exia.de5.net/tag/%E6%8A%80%E6%9C%AF —— 与线上该标签页地址逐字符一致
```

第 1 步改坏任一处都应该 exit 1（把 `!url.search` 改成 `true`，CB-04 会红）。改不红，说明断言没写对。

#cloudflare #caching #workers #performance
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一份对比材料说我的缓存失效「散、靠手写、没有统一失效入口」。查完源码，前半句不准：入口一直有，一个 <code>bust()</code> 函数，9 处调用全走它。</p>
<p>真正的问题在别处，而且比「散」严重：</p>
<ul><li><strong>清单少了三类。</strong> <code>bust()</code> 清 6 类页面形态，而 <code>isPagePath()</code> 认 10 类——<code>/tag/&lt;名&gt;</code>、<code>/series/&lt;名&gt;</code>、<code>/series</code> 从来没被清过。新文章发布，它所属的标签页和系列页在 5 分钟里还是旧的。</li><li><strong>有些键根本清不掉。</strong> 缓存键是完整 URL，<code>/?page=2</code> 和 <code>/</code> 是两条独立条目。<code>caches.default</code> 没有 <code>list</code>、没有 <code>deletePrefix</code>，删不掉你枚举不出来的键。而分页和搜索的 key 是无限组合。</li></ul>
<p>材料说「真要抄，只抄它的统一缓存失效入口」。我抄了，但抄过来的不是 <code>clearFeedCache</code> 那个函数——那个函数在我这儿一行都用不了。抄的是它成体系的<strong>那一层做法</strong>：清单集中、清完有断言守着。</p>
<p>这篇记的是两条改法、九个实测数字，以及为什么 Rin 的 <code>deletePrefix</code> 在我这儿不存在。</p>
<h2 id="一-两种缓存-其实是两种所有权"><a class="h-anchor" href="#一-两种缓存-其实是两种所有权">#</a>一、两种缓存，其实是两种所有权</h2>
<p>材料把两边的差别说成「它成体系、你偏手写」。这个描述掩盖了真正的分界：<strong>缓存的数据结构归不归你。</strong></p>
<p>Rin 的 <code>CacheImpl</code> 是自己实现的一个 <code>Map</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">ts</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-ts"><span class="tok-k">export</span> <span class="tok-k">class</span> CacheImpl {
  cache: Map = <span class="tok-k">new</span> <span class="tok-f">Map</span>();
  <span class="tok-k">private</span> storageProvider: StorageProvider;
  <span class="tok-k">private</span> dirtyKeys = <span class="tok-k">new</span> <span class="tok-f">Set</span>();
  <span class="tok-k">private</span> pendingDeletes = <span class="tok-k">new</span> <span class="tok-f">Set</span>();</code></pre></div>
<p><code>Map</code> 之上挂了两个 provider，<code>CACHE_STORAGE_MODE</code> 二选一（不是材料说的「D1 或 R2/S3」，实际枚举值是 <code>&#39;database&#39; | &#39;s3&#39;</code>，默认 <code>&#39;s3&#39;</code>）：</p>
<div class="table-wrap"><table><thead><tr><th>模式</th><th><code>supportsPartialAccess</code></th><th><code>deletePrefix</code> 怎么实现</th><th>每次写的代价</th></tr></thead><tbody><tr><td><code>database</code></td><td><code>true</code></td><td><code>DELETE FROM cache WHERE key LIKE &#39;prefix%&#39;</code></td><td>一条 UPDATE，走 D1</td></tr><tr><td><code>s3</code></td><td><code>false</code></td><td>遍历 Map 删完，<code>await this.save()</code></td><td><strong>整个 Map 序列化后全量 PUT</strong></td></tr></tbody></table></div>
<p><code>s3</code> 那份代码值得逐字看：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">ts</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-ts"><span class="tok-k">async</span> <span class="tok-k">delete</span>(): Promise { <span class="tok-k">await</span> <span class="tok-k">this</span>.<span class="tok-f">save</span>(); }
<span class="tok-k">async</span> <span class="tok-f">clear</span>(): Promise { <span class="tok-k">await</span> <span class="tok-k">this</span>.<span class="tok-f">save</span>(); }</code></pre></div>
<p><code>delete()</code> 没有 key 参数，<code>clear()</code> 也不清什么——它们都只是「把内存里那份整个重新传一遍」。路径是 <code>path_join(env.S3_CACHE_FOLDER || &#39;cache&#39;, </code>${type}.json<code>)</code>，<code>type</code> 有三种：<code>cache</code>、<code>server.config</code>、<code>client.config</code>，对应三个独立实例。</p>
<p>所以「<code>cache/feeds.json</code>」这个说法也不准：文件名是 <code>cache/cache.json</code>，而且里面装的不只是 feed，还有搜索、相邻文章、配置。</p>
<p>这套设计的强项很实在：<strong>前缀删是一等公民</strong>。<code>deletePrefix(&#39;feeds_&#39;)</code> 一行，所有列表页缓存同时失效，不用枚举。</p>
<p>弱项也实在：这份能力的前提是<strong>缓存住在自己家的库或桶里</strong>。你的 <code>Map</code> 你说了算，你的 SQL 你说了算。</p>
<p>我的缓存不住在自己家。<code>caches.default</code> 是 Cloudflare 的托管 API：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">await</span> caches.<span class="tok-k">default</span>.<span class="tok-f">put</span>(<span class="tok-f">cacheUrl</span>(url), copy.<span class="tok-f">clone</span>());
<span class="tok-k">await</span> caches.<span class="tok-k">default</span>.<span class="tok-k">delete</span>(<span class="tok-k">new</span> <span class="tok-f">URL</span>(p, origin).<span class="tok-f">toString</span>());</code></pre></div>
<p>能拿到的接口就是 <code>match / put / delete</code>，键是完整 URL。没有 <code>keys()</code>，没有 <code>deletePrefix</code>，没有 <code>clear</code>。<strong>它连自己存了什么都说不出来。</strong></p>
<p>这不是 Cloudflare 抠门，是这套 API 的定位：边缘内存缓存，设计目标是不需要你管理生命周期。你要管理，就只能管理「你事先知道的那个 URL」。</p>
<h2 id="二-我原来漏了什么"><a class="h-anchor" href="#二-我原来漏了什么">#</a>二、我原来漏了什么</h2>
<p><code>bust()</code> 改前长这样：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">function</span> <span class="tok-f">bust</span>(url, slugs = [], cats = []) {
  <span class="tok-f">postCacheDrop</span>();
  <span class="tok-k">const</span> paths = [<span class="tok-s">&#39;/&#39;</span>, <span class="tok-s">&#39;/archive&#39;</span>, <span class="tok-s">&#39;/categories&#39;</span>];
  <span class="tok-k">for</span> (<span class="tok-k">const</span> c <span class="tok-k">of</span> cats.<span class="tok-f">filter</span>(Boolean)) paths.<span class="tok-f">push</span>(<span class="tok-s">`/cat/${encodeURIComponent(c)}`</span>);
  <span class="tok-k">for</span> (<span class="tok-k">const</span> s <span class="tok-k">of</span> slugs.<span class="tok-f">filter</span>(Boolean)) {
    paths.<span class="tok-f">push</span>(<span class="tok-s">`/p/${encodeURIComponent(s)}`</span>, <span class="tok-s">`/${encodeURIComponent(s)}`</span>);
  }
  <span class="tok-k">return</span> <span class="tok-f">bustPaths</span>(url.origin, paths);
}</code></pre></div>
<p>清 6 类：首页、归档、栏目总览、被改动的栏目、被改动的文章正文、短链。</p>
<p>而实际会写进边缘缓存的，是 <code>isPagePath()</code> 认的 10 类：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> isPagePath = (p) =&gt;
  p === <span class="tok-s">&#39;/&#39;</span> || p === <span class="tok-s">&#39;/archive&#39;</span> || p === <span class="tok-s">&#39;/numbers&#39;</span> ||
  p === <span class="tok-s">&#39;/categories&#39;</span> || p === <span class="tok-s">&#39;/friends&#39;</span> || p === <span class="tok-s">&#39;/series&#39;</span> ||
  p.<span class="tok-f">startsWith</span>(<span class="tok-s">&#39;/series/&#39;</span>) || p.<span class="tok-f">startsWith</span>(<span class="tok-s">&#39;/tag/&#39;</span>) || p.<span class="tok-f">startsWith</span>(<span class="tok-s">&#39;/cat/&#39;</span>) ||
  p.<span class="tok-f">startsWith</span>(<span class="tok-s">&#39;/p/&#39;</span>);</code></pre></div>
<p><code>/tag/</code>、<code>/series/</code>、<code>/series</code> 三类，一个都没在清理清单里。（10 类里 <code>/friends</code> 有独立的 <code>bustFriends()</code>，<code>/numbers</code> 是构建期常量、本来就不会变，所以真正漏的就是这 3 类。）</p>
<p>这不是「散」——<code>bust()</code> 确实是个统一入口，9 处调用全在写路径上。是<strong>清单和路由表各活各的</strong>：<code>isPagePath</code> 那边加一类，<code>bust</code> 这边没人提醒。跟上一轮那条路由边界断言查出来的问题同源（<code>/tag/</code> 那 17 行在分发器里写 SQL），都是「两处描述同一件事，靠人记得同步」。</p>
<p>漏掉的后果很具体：给一篇新文章打上 <code>caching</code> 标签，<code>/tag/caching</code> 那一页在 5 分钟内还是旧列表。如果这个标签此前没有公开文章，那一页给的是 404（<code>s-maxage=60</code>）——Worker 内不写这种响应（只写 200），但 CF 边缘照头缓存 60 秒，读者点进去就是一分钟的门。</p>
<p>比漏清更麻烦的是第二类：<strong>清不掉的键</strong>。</p>
<p><code>/?page=2</code> 与 <code>/</code> 在缓存里是两条。<code>bust</code> 清的是 <code>new URL(&#39;/&#39;, origin)</code>，<code>?page=2</code> 那条不动。同理 <code>/tag/x?page=2</code>、<code>/cat/y?page=2</code>、<code>/?q=任意词</code>。</p>
<p>分页的问题是键空间可以枚举但数量随文章增长；搜索的问题是<strong>根本不可枚举</strong>——<code>?q=</code> 后面是任意字符串。而且它还有第二个麻烦：任何爬虫刷一批不重复的搜索词，就能往缓存里灌无限条 200 页面，把配额换成垃圾。</p>
<p>一个不能枚举的键，在「只能按完整 URL 删」的缓存里，等于永远不会失效。</p>
<h2 id="三-两条改法"><a class="h-anchor" href="#三-两条改法">#</a>三、两条改法</h2>
<p><strong>第一条：能枚举的，全部枚举。</strong></p>
<p><code>bust</code> 加了 <code>db</code> 参数，查库拿全量标签和系列名：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">bust</span>(url, slugs = [], cats = [], db = <span class="tok-k">null</span>) {
  <span class="tok-f">postCacheDrop</span>();
  <span class="tok-k">const</span> paths = [<span class="tok-s">&#39;/&#39;</span>, <span class="tok-s">&#39;/archive&#39;</span>, <span class="tok-s">&#39;/categories&#39;</span>, <span class="tok-s">&#39;/series&#39;</span>];
  <span class="tok-k">for</span> (<span class="tok-k">const</span> c <span class="tok-k">of</span> cats.<span class="tok-f">filter</span>(Boolean)) paths.<span class="tok-f">push</span>(<span class="tok-s">`/cat/${encodeURIComponent(c)}`</span>);
  <span class="tok-k">for</span> (<span class="tok-k">const</span> s <span class="tok-k">of</span> slugs.<span class="tok-f">filter</span>(Boolean)) {
    paths.<span class="tok-f">push</span>(<span class="tok-s">`/p/${encodeURIComponent(s)}`</span>, <span class="tok-s">`/${encodeURIComponent(s)}`</span>);
  }
  <span class="tok-k">if</span> (db) {
    <span class="tok-k">const</span> [ts, ss] = <span class="tok-k">await</span> Promise.<span class="tok-f">all</span>([
      db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;SELECT name FROM tags&#39;</span>).<span class="tok-f">all</span>(),
      db.<span class="tok-f">prepare</span>(<span class="tok-s">&quot;SELECT DISTINCT series FROM posts WHERE series != &#39;&#39;&quot;</span>).<span class="tok-f">all</span>(),
    ]);
    <span class="tok-k">for</span> (<span class="tok-k">const</span> r <span class="tok-k">of</span> ts.results || []) paths.<span class="tok-f">push</span>(<span class="tok-s">`/tag/${encodeURIComponent(r.name)}`</span>);
    <span class="tok-k">for</span> (<span class="tok-k">const</span> r <span class="tok-k">of</span> ss.results || []) paths.<span class="tok-f">push</span>(<span class="tok-s">`/series/${encodeURIComponent(r.series)}`</span>);
  }
  <span class="tok-k">return</span> <span class="tok-f">bustPaths</span>(url.origin, paths);
}</code></pre></div>
<p>不按「这次动了哪几个标签」精确算，全清。理由跟 <code>postCacheDrop()</code> 那句注释一样：<strong>几十次 delete 是本地操作，比漏清便宜</strong>。本地 18 个标签、3 个系列，一次发布从 8 条 delete 变成 30 条。</p>
<p>查库放在 <code>waitUntil</code> 里，不占发布请求的等待时间。查失败就跳过——宁可留 5 分钟旧页面，也不能让一次 delete 失败把 <code>waitUntil</code> 拖成 unhandled rejection。</p>
<p><strong>第二条：不能枚举的，不进缓存。</strong></p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> cacheable =
  request.method === <span class="tok-s">&#39;GET&#39;</span> &amp;&amp; !loggedIn &amp;&amp; <span class="tok-f">isPagePath</span>(url.pathname) &amp;&amp;
  !url.search;</code></pre></div>
<p>光这一行不够。Worker 内不写 <code>caches.default</code>，Cloudflare 边缘看响应头还会自己存一份——那份照样删不掉。所以 <code>harden()</code> 也要跟着改（它原来只收到 <code>pathname</code>，现在多收一个 <code>search</code>）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">} <span class="tok-k">else</span> <span class="tok-k">if</span> (search) {
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;cache-control&#39;</span>, <span class="tok-s">&#39;no-store&#39;</span>);
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;cdn-cache-control&#39;</span>, <span class="tok-s">&#39;no-store&#39;</span>);
}</code></pre></div>
<p>只改一处等于没改，这是这类问题的典型形态：<strong>两层缓存，两层都得关，漏一层看起来就像没动过。</strong></p>
<h2 id="四-九条断言-第一次跑红了两条"><a class="h-anchor" href="#四-九条断言-第一次跑红了两条">#</a>四、九条断言，第一次跑红了两条</h2>
<p>改完写断言（<code>scripts/test-cache-bust.mjs</code>，进 <code>npm test</code> 链）：</p>
<div class="table-wrap"><table><thead><tr><th>编号</th><th>断什么</th></tr></thead><tbody><tr><td>CB-01</td><td><code>bust</code> 存在且函数体可读</td></tr><tr><td>CB-02</td><td>tag 页全部进清理清单（查库枚举 + 编码拼接）</td></tr><tr><td>CB-03</td><td>series 页同上</td></tr><tr><td>CB-04</td><td>带 query 的页面不进缓存</td></tr><tr><td>CB-05</td><td>存的键与清的键同一个规范化</td></tr><tr><td>CB-06</td><td>四条文章写路径（create/update/delete/restore）都挂 bust</td></tr><tr><td>CB-07</td><td>bust 全部走 <code>waitUntil</code>，不阻塞发布</td></tr><tr><td>CB-08</td><td>bust 同时清进程内 LRU</td></tr><tr><td>CB-09</td><td>边缘头与 Worker 内口径一致</td></tr></tbody></table></div>
<p>第一次跑，CB-04 和 CB-07 是红的。原因都是我自己断言写错：CB-04 的检测窗口只有 12 行，而那段注释有 7 行，<code>!url.search</code> 被切在窗口外；CB-07 统计调用点时把 <code>async function bust(url</code> 这个定义行也算了进去，于是永远有「1 处同步调用」。</p>
<p>改断言之后 9/9 绿。失败分支验过两次：把 <code>!url.search</code> 换成 <code>true</code> → CB-04 exit 1；删掉 tag 枚举那行 → CB-02 exit 1。</p>
<p>CB-09 是补的。写的时候只改了 <code>cacheable</code>，忘了 <code>harden</code>——如果不是「头也必须一起改」这条断言，改完会是「本地验证通过、线上仍然缓存」这种最难查的状态。</p>
<h2 id="五-实测"><a class="h-anchor" href="#五-实测">#</a>五、实测</h2>
<p>本地 Worker（<code>wrangler dev --local</code>，端口 8793），逐个打：</p>
<div class="table-wrap"><table><thead><tr><th>路径</th><th>改前 cache-control</th><th>改后</th></tr></thead><tbody><tr><td><code>/</code></td><td><code>public, max-age=0, s-maxage=300, swr=86400</code></td><td>不变</td></tr><tr><td><code>/tag/cloudflare</code></td><td>同上</td><td>不变</td></tr><tr><td><code>/series</code></td><td>同上</td><td>不变</td></tr><tr><td><code>/numbers</code></td><td>同上</td><td>不变</td></tr><tr><td><code>/?page=2</code></td><td><code>s-maxage=300</code></td><td><strong><code>no-store</code></strong></td></tr><tr><td><code>/?q=cloudflare</code></td><td><code>s-maxage=300</code></td><td><strong><code>no-store</code></strong></td></tr><tr><td><code>/tag/cloudflare?page=2</code></td><td><code>s-maxage=300</code></td><td><strong><code>no-store</code></strong></td></tr></tbody></table></div>
<p><code>cdn-cache-control</code> 两条口径同步：无 query 是 <code>public, s-maxage=300</code>，带 query 是 <code>no-store</code>。</p>
<p>键一致性逐字符比过。中文标签三个、含空格系列两个，逐条比对「<code>bust</code> 生成的 URL」与「浏览器请求的 URL」：</p>
<div class="table-wrap"><table><thead><tr><th>名字</th><th>实际请求键</th><th>一致</th></tr></thead><tbody><tr><td>技术</td><td><code>/tag/%E6%8A%80%E6%9C%AF</code></td><td>是</td></tr><tr><td>生活</td><td><code>/tag/%E7%94%9F%E6%B4%BB</code></td><td>是</td></tr><tr><td>读书</td><td><code>/tag/%E8%AF%BB%E4%B9%A6</code></td><td>是</td></tr><tr><td>Cloudflare 踩坑对照</td><td><code>/series/Cloudflare%20%E8%B8%A9%E5%9D%91%E5%AF%B9%E7%85%A7</code></td><td>是</td></tr><tr><td>OAuth 授权流程拆解</td><td><code>/series/OAuth%20%E6%8E%88%E6%9D%83%E6%B5%81%E7%A8%8B%E6%8B%86%E8%A7%A3</code></td><td>是</td></tr></tbody></table></div>
<p>含空格那条是我特意挑的：<code>encodeURIComponent(&#39; &#39;)</code> 是 <code>%20</code>，路径里的空格必须是 <code>%20</code>，如果哪天有人把生成逻辑换成查询串那套（空格编成 <code>+</code>），键就会差一个字符，删不掉且静默。逐字符比对是唯一能发现这种事的方法。</p>
<p>键不一致就白改：<code>delete()</code> 对不存在的键不报错，返回成功，页面上什么都不会变。</p>
<h2 id="六-首屏模型决定了谁必须管失效"><a class="h-anchor" href="#六-首屏模型决定了谁必须管失效">#</a>六、首屏模型决定了谁必须管失效</h2>
<p>材料里「SPA 壳 vs SSR 直出」那段我认同，但它跟缓存失效是同一件事的两面，值得接上。</p>
<p>Rin 的前端是静态壳，文章数据由浏览器再请求 API。所以它的缓存只影响 API 层：首页列表过期了，壳还是那个壳。而我是直出，一次请求出完整 HTML——<strong>页面本身就是缓存对象</strong>，它一过期就是读者眼里的错内容。</p>
<p>这就是为什么「带 query 不进缓存」在我这儿是必要代价，在 Rin 那儿不需要：它的分页缓存键 <code>feeds_${type}_${page}_${limit}</code> 存在自己的 D1 里，<code>deletePrefix(&#39;feeds_&#39;)</code> 一行清完，不需要「不缓存」这种退让。</p>
<p>同一套预算，花法相反：它花在缓存层的复杂度上（三个 provider、dirtyKeys、pendingDeletes、全量 save），我花在「减少需要缓存的东西」上。两个方向的成本最终都落在同一个地方——<strong>失效</strong>。</p>
<p>顺带核了两个数字。材料说「免费版 subrequest 上限 50、付费 1000」：前一半我在<a href="/p/workers-subrequest-limit">那篇 subrequest</a>里实测过，串行 45 次成功（691ms），第 51 次抛错，并发 200 次在 184ms 内停在第 50 个。后一半（付费 1000）我没验证，不引用。</p>
<p>材料说「Hono 约 14KB，gzip ~5KB」：Hono README 写的是 <code>hono/tiny</code> <strong>under 12kB</strong>，没说 gzip 数。这个我同样不引用。</p>
<h2 id="七-明说的没做"><a class="h-anchor" href="#七-明说的没做">#</a>七、明说的没做</h2>
<ul><li><strong><code>caches.default.delete</code> 只影响当前 colo。</strong> 同一个 URL 在多个边缘节点各有一份副本，我的 <code>bust</code> 清的是处理这次请求的那个节点。其他节点靠 300 秒 TTL 自然过期。真正的全局失效只有 <code>purge</code> 那一套（走 CF API，要 token 权限），我没做。</li><li><strong>分页和搜索现在每次回源。</strong> 第 2 页访问量低，我判断这笔交换值得，但<strong>没有测</strong> LCP 影响——这是基于「第 2 页本来就慢也没人看」的推断，不是实测。</li><li><strong><code>?utm_source=</code> 这类分享链接也走回源。</strong> 故意的：只要放行任意参数，就等于允许别人用不重复的 query 灌缓存。代价是社交渠道来的访客拿不到边缘缓存。</li><li><strong>没实测 Rin 部署。</strong> 上面所有 Rin 结论来自 <code>2026-11-23</code> 的 <code>main</code> 源码阅读，没跑过它的实例，没测过它的缓存命中率。<code>s3</code> 模式全量 PUT 的延迟和体积我没有数字。</li><li><strong>没做压测。</strong> 材料里「78K req/s」那种数字我这套结构给不出来，也不打算给。</li><li><strong>进程内 LRU 仍是全清。</strong> <code>postCacheDrop()</code> 一把清空整个 chunk，没有精细失效。缓存小（几十条），全清比按 key 删便宜。</li></ul>
<h2 id="怎么自己验"><a class="h-anchor" href="#怎么自己验">#</a>怎么自己验</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 1. 九条断言</span>
<span class="tok-k">node</span> scripts/test-cache-bust.mjs

<span class="tok-c"># 2. 缓存头：无 query 应该有 s-maxage，带 query 应该是 no-store</span>
<span class="tok-k">curl</span> -sI <span class="tok-s">&#39;http://127.0.0.1:8793/&#39;</span>            | <span class="tok-k">grep</span> -i cache-control
<span class="tok-k">curl</span> -sI <span class="tok-s">&#39;http://127.0.0.1:8793/?page=2&#39;</span>     | <span class="tok-k">grep</span> -i cache-control

<span class="tok-c"># 3. 键一致性（含空格与中文）</span>
<span class="tok-k">node</span> -e <span class="tok-s">&quot;console.log(new URL(&#39;/tag/&#39;+encodeURIComponent(&#39;技术&#39;),&#39;https://exia.de5.net&#39;).toString())&quot;</span>
<span class="tok-c"># 期望：https://exia.de5.net/tag/%E6%8A%80%E6%9C%AF —— 与线上该标签页地址逐字符一致</span></code></pre></div>
<p>第 1 步改坏任一处都应该 exit 1（把 <code>!url.search</code> 改成 <code>true</code>，CB-04 会红）。改不红，说明断言没写对。</p>
<p><a class="tag-inline" href="/tag/cloudflare">#cloudflare</a> <a class="tag-inline" href="/tag/caching">#caching</a> <a class="tag-inline" href="/tag/workers">#workers</a> <a class="tag-inline" href="/tag/performance">#performance</a></p>', cover_body = '',
                 summary = '材料说本站缓存失效"散、靠手写、没有统一入口"，查完发现入口一直是一个 bust()，9 处调用全走它。真问题是 bust 漏了 tag/series/series 三类，且 /?page=2 与 / 是两条键、caches.default 无 list/deletePrefix。对比 Rin 的 deletePrefix 靠 SQL LIKE 或全量 JSON 重传。补枚举后一次发布 8→30 条 delete。', category = 'teardown',
                 published_at = '2027-07-07 01:00:00', updated_at = datetime('now')
  WHERE slug = 'cache-invalidation-two-ways';

INSERT INTO tags (name) VALUES ('cache') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'cache-invalidation-two-ways' AND t.name = 'cache';
INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'cache-invalidation-two-ways' AND t.name = 'cloudflare';
INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'cache-invalidation-two-ways' AND t.name = 'testing';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('security-layers-stocktake', '我以为我没有权限层：一次安全对比里被推翻的四条判断', '## 结论

一份安全对比材料给了四条判断。我照着代码和线上库逐条查了一遍，结果是**两条对、一条半对、一条完全反了**。

| 材料的判断 | 查证结果 |
|---|---|
| 渲染层我不靠库、靠顺序，失败会明显坏 | 对。而且比材料说的还多一道自研白名单 |
| 我没有 JWT、没有权限表，所以没有提权类漏洞 | **错**。`users` 表、`is_admin`、30 天 JWT 全在，线上有 2 行数据 |
| 防滥用我有三层，Rin 只有登录门槛 | 对，但三层全在计费之后，所以挡不住额度 |
| 边缘层两边都空着 | 对。而且这层根本不在仓库里，wrangler 管不到 |
| CSP 两边都没强调 | **错**。线上 13 条指令 + 每次不同的 nonce，`check:live` 里有两条断言守着 |

最难看的是第二节那条：材料批评 Rin「第一个登录的用户自动获得管理员权限」，而我的 `src/auth.js` 里写着同一行代码。

这一轮实际改了四处：

1. 请求体闸门（64KB / 1MB / 8MB 三档，按路由）
2. Turnstile 复核 `hostname` 与 `action`
3. `DEPLOY.md` 补边缘层清单（WAF 速率限制）
4. `DEPLOY.md` 补被入侵后的存量清理预案

新增 `scripts/test-body-limit.mjs`，13 条断言，已进 `npm test` 链。

## 一、渲染层：两种失败方式，不是两种安全等级

材料把我的路线描述成「抠码 → 转义 → 拼装」，把 Rin 描述成「解锁器 + sanitizer 白名单」。前半句只说了一半。

实际是三段：

| 段 | 文件 | 作用 |
|---|---|---|
| 生成 | `public/md.js` | Markdown → HTML，代码块占位符先抽走再回填 |
| 消毒 | `src/clean.js` | 自研白名单：`TAG_OK` 51 个标签、`ATTR_BY_TAG` 逐标签放行属性、`on*` 一律丢、`BAD_BLOCK` 先整块删 `script/iframe/svg/math` |
| 快照 | `scripts/test-md-snapshot.mjs` | 27 条 XSS 探针渲染结果钉死成 JSON，一条不一致就红 |

所以不是「不引 sanitize 库所以只靠顺序」，是「不引库，自己写了一个白名单，再叠一层顺序保证」。这两件事的失败方式不一样：

- 顺序错了（比如有人把转义挪到拼装之后），白名单还在，能兜住大部分形状；
- 白名单漏了（比如新加一个允许标签忘了收属性），顺序还在，探针可能抓到；
- 两个都错，才是洞。

Rin 那边只有一层：`rehype-sanitize` 的白名单。它在客户端（`client/` 的 `rehype-sanitize ^6`），服务端方向是 HTML→Markdown。这一层的性质是：**配漏了不报错**。测试照样绿，线上静默放行。材料那句「OWASP: sanitizing doesn''t cover everything」指的是这个——不是白名单不好，是它一旦错，错得没有声音。

我的做法换来的正是这个：错误有声音。代价也真实：**27 条探针是唯一的保险**。所以 `test-md-snapshot.mjs` 里有一条断言是先于内容比对跑的：

```js
assert.equal(probes.length, 27, ''探针集合应为 27 条'');
```

谁删一条、改一条名字，先红在这里，不会出现「探针少了但全绿」的假象。这条比任何一条渲染断言都重要。

## 二、身份层：我有，而且和 Rin 同一个写法

材料原文：

> 你站上没有多用户、没有 JWT、没有权限表——首页那个「登录」只有一个登录格。这不是缺陷，是攻击面取舍：你没有「权限提升」这一类漏洞，因为压根没有权限。

查 `src/auth.js`：

```js
const token = await signToken(env.SESSION_SECRET, { uid: user.id, admin: user.is_admin }, 60 * 60 * 24 * 30);
headers.append(''set-cookie'', setCookie(COOKIE, token, { maxAge: 60 * 60 * 24 * 30 }));
```

JWT，HS256，30 天，HttpOnly + SameSite=Lax + Secure。`users` 表有 `github_id / login / name / avatar / email / is_admin / created_at`。`requireAdmin()` 查库拿 `is_admin`，不是信 token 里的字段。

线上库实测（`wrangler d1 execute --remote`，只读）：

| id | login | is_admin | created_at |
|---|---|---|---|
| 1 | Exia-blip | 1 | 2026-10-30 16:50:54 |
| 2 | aizheni13 | 0 | 2026-11-15 13:39:47 |

两行。一行管理员，一行普通用户。所以「没有权限层」这句话是错的，连「只有一个登录格」这个观察都过期了——登录之后能发文章（待审）、能上传图片、能调 AI 摘要，这是一整套权限分级。

真正该记的是上游那一行：

```js
const isFirst = count.c === 0;
// ...
isFirst ? 1 : 0,
```

**第一个登录的用户自动成为管理员。** 和材料批评 Rin 的那条，一字不差。

我这边窗口已经关了：id=1 是 2026-10-30 我自己建的。机制没关——清库、换库、开新实例，窗口立刻重开，而且第一个到达的人拿走整站写权限。这不是理论风险，是部署顺序问题。

跟 Rin 比，我在这一层只有一处真的更好：**权限以 DB 为准**。签发时 token 里塞了 `admin`，但 `currentUser()` 每次都回库：

```js
const user = await env.DB.prepare(''SELECT id, login, name, avatar, email, is_admin FROM users WHERE id = ?'')
  .bind(payload.uid)
  .first();
```

`payload.admin` 在代码里没有任何读取点。所以撤权限是立即生效的，不用等 30 天 token 过期。Rin 的 `setup.ts` 把 `id/username/admin` 挂到请求上下文，那一份来源是 token 还是库，材料没写清，我不替它下结论。

差的地方也明确：**退出只清 cookie**，服务端没有吊销名单。cookie 被复制走，30 天内依然有效，唯一止血手段是换 `SESSION_SECRET`——那会一次性踢掉所有人，包括我自己。

还有一处材料没提、但比上面两条更值钱：普通用户的门槛是「有一个 GitHub 账号」。登录后 `/upload` 可以直接往 R2 写 4MB 以内的文件，`/posts/:id/summary` 可以调 Workers AI。这两处都没有频率限制。材料说 Rin「挡不住登录了然后狂发」，我这边是「挡不住登录了然后狂传」——同一个病。

## 三、防滥用：三层都在，但都站在计费之后

现有三层按成本排序，材料这段描述是准的：

| 层 | 触发条件 | 成本 | 失败取向 |
|---|---|---|---|
| 蜜罐字段 `hp` | 被填就 400 | 一次字符串判断 | closed |
| Turnstile | 只有配齐两把 key 才发一次跨网请求 | 一次 HTTPS 往返 | open（不可达时降级放行） |
| D1 限额 | IP 60 秒一条、每天 10 条；设备每天 10 条，UTC+8 换天 | 两条 D1 读 | closed |

这轮补了两处。

### 3.1 请求体闸门

材料点的是「请求体大小限制」。这里有个必须先说清的前提：**请求进到 Worker 那一刻就已经开始计费**，所以闸门省的不是额度，是 CPU 和内存——一个 100MB 的包被 `request.json()` 整个读进 128MB 的 isolate，是免费送给攻击者的 OOM。

两道：

- `bodyTooLarge()` 只看 `content-length`，一次 header 读，便宜，但客户端可以谎报，也能用 chunked 不给；
- `readJsonLimited()` 按流边读边数，超了立刻 `cancel()`，谎报绕不过去。

按路由分档，因为一刀切会把编辑器保存和图片上传一起挡死：

| 路由 | 上限 | 依据 |
|---|---|---|
| `/comments`、`/pv`、`/ev`、其余默认 | 64KB | 评论正文字符上限 2000，全放汉字也只有约 6KB |
| `/posts`、`/posts/:id` | 1MB | 正文 + 元数据，线上最长一篇 21664 字符（约 65KB 上限） |
| `/upload`、`/upload-url`、`/settings/avatar` | 8MB | 单图上限 4MB，留一倍余量 |

`/comments` 是全站唯一「匿名人可以往里灌数据」的入口，所以它走的是按流那道：`content-length` 谎报成 3 字节、实际传 50MB，`request.json()` 照样全读，`readJsonLimited()` 不会。

实测断流位置：喂一个 1MB 的流，它在 **73728 字节**、第 9 块就停了——读了 7.2%，剩下 92.8% 一个字节没读。

`scripts/test-body-limit.mjs` 13 条，其中 BL-04 守的就是这个：

```js
assert.ok(pulls() <= 12, `读了 ${pulls()} 块，说明没有及时断流`);
```

以后谁把 `readJsonLimited()` 换回 `request.json()`，这条会红。

### 3.2 Turnstile 的 hostname / action

材料这条是对的，我原来的实现只看了 `d.success`：

```js
if (d.success) return { ok: true };
```

`siteverify` 回 success 只证明「有一枚有效 token 被兑换了」。`sitekey` 是公开的，任何人可以在自己的页面上渲染同一个 sitekey、过验证、把 token 拿来打我的接口。不核对出处，这一层的真实语义是「任何人的真人都能替你投票」，不是「这个站的真人」。

两项都在 siteverify 的响应里，核对它们不用再发一次请求：

```js
if (expect.host && d.hostname !== expect.host) { /* 拒 */ }
if (expect.action && d.action !== expect.action) { /* 拒 */ }
```

严格相等，缺字段按不匹配。放宽成「有就比」的写法，攻击者只要挑一条不返回该字段的路径就能整体绕过。`host` 从 `siteOrigin(env, request)` 派生（和 canonical / og:image / RSS 同一个源），`action` 前端传 `''comment''`，两边写死同一个字符串 `TURNSTILE_ACTION`。

BL-10 / BL-11 / BL-12 三条分别守：别站签发的 token、同一 sitekey 的别的 widget、响应里缺字段。

### 3.3 一条原理

应用内的限流保护的是**数据正确性**，保护不了**额度**。D1 每次查询都算行读、每次 subrequest 都算调用，限额表写在 D1 里，攻击者打到限额之前已经烧掉了几十次行读。真正挡额度的在更外层，也就是下一节。

## 四、边缘层：两边都空着，而且这层不在代码里

Cloudflare 的防护从外到内：DDoS 托管规则 → WAF 自定义规则 / 速率限制 → Access → Worker → 应用内校验。我的三层全部在最里面。

这是它和应用内限流唯一、也是最大的区别：**WAF 拦下的请求根本不进 Worker**，不计 CPU、不计 D1 行读、不计 subrequest。

这一层 wrangler 管不了——`wrangler.jsonc` 里没有也不可能有 WAF 规则，API token 也没有 Zone 写权限。所以只能手工配，配置本身就不可能进版本库。这就是为什么「两边都空着」：它不是疏忽，是这条路的默认状态。

已写进 `DEPLOY.md` 第 6 节，含免费版的真实约束（1 条速率限制、计数窗口固定 10 秒、匹配字段有限，以面板当前版本为准）和建议规则：

| 项 | 值 |
|---|---|
| 匹配 | `http.request.uri.path in {"/api/comments" "/api/pv" "/api/ev"}` |
| 计数 | 同 IP / 10 秒 / > 20 次 |
| 动作 | 先 `Log` 观察 3–7 天，再切 `Block` |

先记录再拦截的顺序不能反。WAF 是 IP 维度的，而 CGNAT 后面可能坐着整个小区——直接拦，误伤的是「同一个小区的所有读者」。这个误伤在日志里看得见，在拦截模式下只能靠投诉发现。

## 五、材料让我补的两条，一条早就有了

材料第六节说「CSP 你俩都没强调」。这条对 Rin 可能成立，对我这里不成立。线上实测（`curl -sI` 打文章页）：

```
content-security-policy: default-src ''self''; script-src ''self'' ''nonce-4d4faacdeb63990442fbb57859518948'';
  style-src ''self'' ''unsafe-inline''; img-src ''self'' data: blob: https:; font-src ''self'' data:;
  connect-src ''self''; media-src ''self'' https:; frame-src ''self'' https://www.youtube.com ...;
  object-src ''none''; base-uri ''self''; form-action ''self''; frame-ancestors ''none'';
  upgrade-insecure-requests
```

13 条指令，`script-src` 没有 `unsafe-inline`，每次请求 nonce 都不同。这是 12-17 那篇写的 CSP nonce 方案，`scripts/check-live.mjs` 里有两条断言（`有 CSP` / `CSP 带 nonce`），另有一条守「304 不带新 nonce」——304 没有 body，配一个新 nonce 会让缓存里的 HTML 和头对不上。

Cookie 那半条也早就有：`setCookie()` 默认 `HttpOnly; SameSite=Lax; Secure`，退出走 `clearCookie()` 同一个形状。

真缺的是第二条：**被入侵后的存量清理**。存储型 XSS 的前提是库里已经有脏数据，这时候改代码不会让存量变干净。`DEPLOY.md` 第 7 节写了五步：截断入口 → 找注入源（`posts.content` / `comments.content` / `audit_log` 三处扫）→ 备份再逐条改（不 DELETE，留证）→ 换 `SESSION_SECRET` 吊销所有 30 天会话 → 把这次漏进去的形状加进 27 条探针。最后一步是唯一能让「同一种形状换个写法回来」被提前发现的。

## 六、把一份 16 项清单逐条对账

同一天又拿到一份「按收益/成本排序」的落地清单。逐条查完，**6 项早已存在、3 项本轮新做、4 项按取舍不做**，剩下的是只能手工配、或者编号已经撞了。

| 清单项 | 状态 | 依据 |
|---|---|---|
| WAF 速率限制，先记录后拦截 | 未开 | 只能 Dashboard，代码层补不了；已写 `DEPLOY.md` |
| 托管规则 + Bot Fight Mode | 未开 | 同上。与蜜罐互补：蜜罐抓不跑 JS 的填表机，托管规则抓已知 IP 与指纹 |
| `READONLY_MODE` 运行时降级 | **本轮新增** | `api.js` 的 `readonlyMode()`，写方法 503、读放行，判定在鉴权之前 |
| CSP 响应头 | 早已有 | 13 条指令 + 每请求 nonce，不是「完全没有」 |
| Cookie `HttpOnly`/`Secure`/`Lax` | 早已有 | `utils.js` 的 `setCookie()` 默认值 |
| 去掉 `style-src ''unsafe-inline''` | 不做 | Markdown 的 `style` 属性（表格对齐）依赖它；`clean.js` 的 `attrFilter` 只放行 `text-align`，等于用白名单收窄而不是删掉 |
| 写接口流水线收口成一条 | 部分 | 闸门在入口、Turnstile 在评论、限额在 `antispam.js`。没做成单函数，因为 11 个 handler 的鉴权级别不同（匿名 / 用户 / 管理员），强行统一会变成一串 if |
| `Content-Type` 校验 | 未做 | 客户端 `fetch` 不一定设这个头，加了会先把自家编辑器打死；要做得先统一所有调用方 |
| 请求体大小限制 | **已做** | 64KB / 1MB / 8MB 三档，流式截断 |
| Turnstile 核对 hostname + action | **已做** | 严格相等，缺字段即拒 |
| 限流用 D1 单条 upsert | 早已是 | `record()` 就是 `INSERT … ON CONFLICT(k) DO UPDATE`，没有 KV 的读改写竞态 |
| 顺序守护断言 | **本轮新增** | `test-md-guard.mjs`，变异测试 + `s = esc(s);` 位置哨兵 |
| 响应头断言 | 早已有，本轮补强 | `check:live` 有 CSP/nonce 两条；本轮加 P-020 守 Turnstile 联动 |
| 蜜罐命中返回 200 假成功 | 不做 | 与站上立场冲突：11 号写明说「应该返回 400 而不是静默成功」——假成功会让误填的真人以为发出来了 |
| 给蜜罐/CSP 编 P-009、P-010 | 编号已占用 | P-009 是 CRLF/SRI，P-010 是 103 preload。改用 P-018/019/020 |
| D1 导出到 R2，保留 7 份滚动 | 早已有 | `backup-upload.mjs` 的 `KEEP = 7` + `backups/_manifest.json`；`backup-drill.mjs` 演练 |

本轮新做的那三条各有一句话值得留下：

- **只读开关写在入口、且在鉴权之前。** 降级时要省的正是那一次 `users` 查询；写进业务 handler 里，等于出事时还在花额度。
- **变异测试证明的是「断言会红」，不是「输出没变」。** 把 `esc` 换成恒等函数，27 条探针红了 7 条；拆掉协议白名单，红 3 条。这条比快照更强的点在于：快照错了会跟着一起错，变异不会。
- **顺序只能靠位置断言守。** `s = esc(s);` 必须早于 `IMG_RE` / `LINK_RE` 的替换。删掉那一行，对照组立刻红 6 条——这是全文唯一一条直接测「顺序」而非「结果」的断言。

## 明说的没做

1. **WAF 没开。** `DEPLOY.md` 只写了怎么配，配没配、误伤率多少，我这里没有数据。面板上有没有历史规则我也没查（token 读不到）。
2. **闸门只有单测，没有线上并发实测。** 73728 字节是本地 Node 的 `ReadableStream` 跑出来的，workerd 的流实现如果有差异，这个数字会变；上限本身不受影响。
3. **`/upload` 和 AI 摘要没限流。** 已识别，这轮没改。改之前要先定一件事：普通用户该不该有上传权？如果答案是「不该」，正确的修法是收权限，不是加计数。
4. **Turnstile 仍然 off。** 两把 key 都没配，所以 hostname / action 核对在线上一次都没跑过，只在单测里 stub 过 `fetch`。
5. **只读开关没有线上演练。** 6 条断言跑的是本地 `handleApi()`，`wrangler secret put READONLY_MODE` 之后线上到底是 503 还是被边缘缓存挡住，没验过。
6. **没做渗透测试，Rin 也没部署。** 材料里关于 Rin 的细节（`setup.ts` 挂上下文、`permission` 0/1、私密文章、`.env.example` 的 `admin/admin123`）我没独立复核，按材料口径引用；本文所有关于本站的结论都来自仓库代码与线上 D1 只读查询。

一个收束。

材料最后说「你的安全性来自『我知道哪一行会出事，并给它写了断言』」。这句话我认，但这次真正被记下来的不是它，是另一件事：**我对自己系统的记忆也是错的**。我以为自己没有权限层，理由还挺充分——「首页只有一个登录格」。查完 `users` 表才发现，我不仅有，还写着和对手一样的那个 `isFirst ? 1 : 0`。

断言能守住代码，守不住「我以为」。后者只能靠真去查一次。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一份安全对比材料给了四条判断。我照着代码和线上库逐条查了一遍，结果是<strong>两条对、一条半对、一条完全反了</strong>。</p>
<div class="table-wrap"><table><thead><tr><th>材料的判断</th><th>查证结果</th></tr></thead><tbody><tr><td>渲染层我不靠库、靠顺序，失败会明显坏</td><td>对。而且比材料说的还多一道自研白名单</td></tr><tr><td>我没有 JWT、没有权限表，所以没有提权类漏洞</td><td><strong>错</strong>。<code>users</code> 表、<code>is_admin</code>、30 天 JWT 全在，线上有 2 行数据</td></tr><tr><td>防滥用我有三层，Rin 只有登录门槛</td><td>对，但三层全在计费之后，所以挡不住额度</td></tr><tr><td>边缘层两边都空着</td><td>对。而且这层根本不在仓库里，wrangler 管不到</td></tr><tr><td>CSP 两边都没强调</td><td><strong>错</strong>。线上 13 条指令 + 每次不同的 nonce，<code>check:live</code> 里有两条断言守着</td></tr></tbody></table></div>
<p>最难看的是第二节那条：材料批评 Rin「第一个登录的用户自动获得管理员权限」，而我的 <code>src/auth.js</code> 里写着同一行代码。</p>
<p>这一轮实际改了四处：</p>
<ol><li>请求体闸门（64KB / 1MB / 8MB 三档，按路由）</li><li>Turnstile 复核 <code>hostname</code> 与 <code>action</code></li><li><code>DEPLOY.md</code> 补边缘层清单（WAF 速率限制）</li><li><code>DEPLOY.md</code> 补被入侵后的存量清理预案</li></ol>
<p>新增 <code>scripts/test-body-limit.mjs</code>，13 条断言，已进 <code>npm test</code> 链。</p>
<h2 id="一-渲染层-两种失败方式-不是两种安全等级"><a class="h-anchor" href="#一-渲染层-两种失败方式-不是两种安全等级">#</a>一、渲染层：两种失败方式，不是两种安全等级</h2>
<p>材料把我的路线描述成「抠码 → 转义 → 拼装」，把 Rin 描述成「解锁器 + sanitizer 白名单」。前半句只说了一半。</p>
<p>实际是三段：</p>
<div class="table-wrap"><table><thead><tr><th>段</th><th>文件</th><th>作用</th></tr></thead><tbody><tr><td>生成</td><td><code>public/md.js</code></td><td>Markdown → HTML，代码块占位符先抽走再回填</td></tr><tr><td>消毒</td><td><code>src/clean.js</code></td><td>自研白名单：<code>TAG_OK</code> 51 个标签、<code>ATTR_BY_TAG</code> 逐标签放行属性、<code>on*</code> 一律丢、<code>BAD_BLOCK</code> 先整块删 <code>script/iframe/svg/math</code></td></tr><tr><td>快照</td><td><code>scripts/test-md-snapshot.mjs</code></td><td>27 条 XSS 探针渲染结果钉死成 JSON，一条不一致就红</td></tr></tbody></table></div>
<p>所以不是「不引 sanitize 库所以只靠顺序」，是「不引库，自己写了一个白名单，再叠一层顺序保证」。这两件事的失败方式不一样：</p>
<ul><li>顺序错了（比如有人把转义挪到拼装之后），白名单还在，能兜住大部分形状；</li><li>白名单漏了（比如新加一个允许标签忘了收属性），顺序还在，探针可能抓到；</li><li>两个都错，才是洞。</li></ul>
<p>Rin 那边只有一层：<code>rehype-sanitize</code> 的白名单。它在客户端（<code>client/</code> 的 <code>rehype-sanitize ^6</code>），服务端方向是 HTML→Markdown。这一层的性质是：<strong>配漏了不报错</strong>。测试照样绿，线上静默放行。材料那句「OWASP: sanitizing doesn&#39;t cover everything」指的是这个——不是白名单不好，是它一旦错，错得没有声音。</p>
<p>我的做法换来的正是这个：错误有声音。代价也真实：<strong>27 条探针是唯一的保险</strong>。所以 <code>test-md-snapshot.mjs</code> 里有一条断言是先于内容比对跑的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">assert.<span class="tok-f">equal</span>(probes.length, <span class="tok-n">27</span>, <span class="tok-s">&#39;探针集合应为 27 条&#39;</span>);</code></pre></div>
<p>谁删一条、改一条名字，先红在这里，不会出现「探针少了但全绿」的假象。这条比任何一条渲染断言都重要。</p>
<h2 id="二-身份层-我有-而且和-rin-同一个写法"><a class="h-anchor" href="#二-身份层-我有-而且和-rin-同一个写法">#</a>二、身份层：我有，而且和 Rin 同一个写法</h2>
<p>材料原文：</p>
<blockquote><p>你站上没有多用户、没有 JWT、没有权限表——首页那个「登录」只有一个登录格。这不是缺陷，是攻击面取舍：你没有「权限提升」这一类漏洞，因为压根没有权限。</p></blockquote>
<p>查 <code>src/auth.js</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> token = <span class="tok-k">await</span> <span class="tok-f">signToken</span>(env.SESSION_SECRET, { uid: user.id, admin: user.is_admin }, <span class="tok-n">60</span> * <span class="tok-n">60</span> * <span class="tok-n">24</span> * <span class="tok-n">30</span>);
headers.<span class="tok-f">append</span>(<span class="tok-s">&#39;set-cookie&#39;</span>, <span class="tok-f">setCookie</span>(COOKIE, token, { maxAge: <span class="tok-n">60</span> * <span class="tok-n">60</span> * <span class="tok-n">24</span> * <span class="tok-n">30</span> }));</code></pre></div>
<p>JWT，HS256，30 天，HttpOnly + SameSite=Lax + Secure。<code>users</code> 表有 <code>github_id / login / name / avatar / email / is_admin / created_at</code>。<code>requireAdmin()</code> 查库拿 <code>is_admin</code>，不是信 token 里的字段。</p>
<p>线上库实测（<code>wrangler d1 execute --remote</code>，只读）：</p>
<div class="table-wrap"><table><thead><tr><th>id</th><th>login</th><th>is_admin</th><th>created_at</th></tr></thead><tbody><tr><td>1</td><td>Exia-blip</td><td>1</td><td>2026-10-30 16:50:54</td></tr><tr><td>2</td><td>aizheni13</td><td>0</td><td>2026-11-15 13:39:47</td></tr></tbody></table></div>
<p>两行。一行管理员，一行普通用户。所以「没有权限层」这句话是错的，连「只有一个登录格」这个观察都过期了——登录之后能发文章（待审）、能上传图片、能调 AI 摘要，这是一整套权限分级。</p>
<p>真正该记的是上游那一行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> isFirst = count.c === <span class="tok-n">0</span>;
<span class="tok-c">// ...</span>
isFirst ? <span class="tok-n">1</span> : <span class="tok-n">0</span>,</code></pre></div>
<p><strong>第一个登录的用户自动成为管理员。</strong> 和材料批评 Rin 的那条，一字不差。</p>
<p>我这边窗口已经关了：id=1 是 2026-10-30 我自己建的。机制没关——清库、换库、开新实例，窗口立刻重开，而且第一个到达的人拿走整站写权限。这不是理论风险，是部署顺序问题。</p>
<p>跟 Rin 比，我在这一层只有一处真的更好：<strong>权限以 DB 为准</strong>。签发时 token 里塞了 <code>admin</code>，但 <code>currentUser()</code> 每次都回库：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> user = <span class="tok-k">await</span> env.DB.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;SELECT id, login, name, avatar, email, is_admin FROM users WHERE id = ?&#39;</span>)
  .<span class="tok-f">bind</span>(payload.uid)
  .<span class="tok-f">first</span>();</code></pre></div>
<p><code>payload.admin</code> 在代码里没有任何读取点。所以撤权限是立即生效的，不用等 30 天 token 过期。Rin 的 <code>setup.ts</code> 把 <code>id/username/admin</code> 挂到请求上下文，那一份来源是 token 还是库，材料没写清，我不替它下结论。</p>
<p>差的地方也明确：<strong>退出只清 cookie</strong>，服务端没有吊销名单。cookie 被复制走，30 天内依然有效，唯一止血手段是换 <code>SESSION_SECRET</code>——那会一次性踢掉所有人，包括我自己。</p>
<p>还有一处材料没提、但比上面两条更值钱：普通用户的门槛是「有一个 GitHub 账号」。登录后 <code>/upload</code> 可以直接往 R2 写 4MB 以内的文件，<code>/posts/:id/summary</code> 可以调 Workers AI。这两处都没有频率限制。材料说 Rin「挡不住登录了然后狂发」，我这边是「挡不住登录了然后狂传」——同一个病。</p>
<h2 id="三-防滥用-三层都在-但都站在计费之后"><a class="h-anchor" href="#三-防滥用-三层都在-但都站在计费之后">#</a>三、防滥用：三层都在，但都站在计费之后</h2>
<p>现有三层按成本排序，材料这段描述是准的：</p>
<div class="table-wrap"><table><thead><tr><th>层</th><th>触发条件</th><th>成本</th><th>失败取向</th></tr></thead><tbody><tr><td>蜜罐字段 <code>hp</code></td><td>被填就 400</td><td>一次字符串判断</td><td>closed</td></tr><tr><td>Turnstile</td><td>只有配齐两把 key 才发一次跨网请求</td><td>一次 HTTPS 往返</td><td>open（不可达时降级放行）</td></tr><tr><td>D1 限额</td><td>IP 60 秒一条、每天 10 条；设备每天 10 条，UTC+8 换天</td><td>两条 D1 读</td><td>closed</td></tr></tbody></table></div>
<p>这轮补了两处。</p>
<h3 id="3-1-请求体闸门"><a class="h-anchor" href="#3-1-请求体闸门">#</a>3.1 请求体闸门</h3>
<p>材料点的是「请求体大小限制」。这里有个必须先说清的前提：<strong>请求进到 Worker 那一刻就已经开始计费</strong>，所以闸门省的不是额度，是 CPU 和内存——一个 100MB 的包被 <code>request.json()</code> 整个读进 128MB 的 isolate，是免费送给攻击者的 OOM。</p>
<p>两道：</p>
<ul><li><code>bodyTooLarge()</code> 只看 <code>content-length</code>，一次 header 读，便宜，但客户端可以谎报，也能用 chunked 不给；</li><li><code>readJsonLimited()</code> 按流边读边数，超了立刻 <code>cancel()</code>，谎报绕不过去。</li></ul>
<p>按路由分档，因为一刀切会把编辑器保存和图片上传一起挡死：</p>
<div class="table-wrap"><table><thead><tr><th>路由</th><th>上限</th><th>依据</th></tr></thead><tbody><tr><td><code>/comments</code>、<code>/pv</code>、<code>/ev</code>、其余默认</td><td>64KB</td><td>评论正文字符上限 2000，全放汉字也只有约 6KB</td></tr><tr><td><code>/posts</code>、<code>/posts/:id</code></td><td>1MB</td><td>正文 + 元数据，线上最长一篇 21664 字符（约 65KB 上限）</td></tr><tr><td><code>/upload</code>、<code>/upload-url</code>、<code>/settings/avatar</code></td><td>8MB</td><td>单图上限 4MB，留一倍余量</td></tr></tbody></table></div>
<p><code>/comments</code> 是全站唯一「匿名人可以往里灌数据」的入口，所以它走的是按流那道：<code>content-length</code> 谎报成 3 字节、实际传 50MB，<code>request.json()</code> 照样全读，<code>readJsonLimited()</code> 不会。</p>
<p>实测断流位置：喂一个 1MB 的流，它在 <strong>73728 字节</strong>、第 9 块就停了——读了 7.2%，剩下 92.8% 一个字节没读。</p>
<p><code>scripts/test-body-limit.mjs</code> 13 条，其中 BL-04 守的就是这个：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">assert.<span class="tok-f">ok</span>(<span class="tok-f">pulls</span>() &lt;= <span class="tok-n">12</span>, <span class="tok-s">`读了 ${pulls()} 块，说明没有及时断流`</span>);</code></pre></div>
<p>以后谁把 <code>readJsonLimited()</code> 换回 <code>request.json()</code>，这条会红。</p>
<h3 id="3-2-turnstile-的-hostname-action"><a class="h-anchor" href="#3-2-turnstile-的-hostname-action">#</a>3.2 Turnstile 的 hostname / action</h3>
<p>材料这条是对的，我原来的实现只看了 <code>d.success</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (d.success) <span class="tok-k">return</span> { ok: <span class="tok-k">true</span> };</code></pre></div>
<p><code>siteverify</code> 回 success 只证明「有一枚有效 token 被兑换了」。<code>sitekey</code> 是公开的，任何人可以在自己的页面上渲染同一个 sitekey、过验证、把 token 拿来打我的接口。不核对出处，这一层的真实语义是「任何人的真人都能替你投票」，不是「这个站的真人」。</p>
<p>两项都在 siteverify 的响应里，核对它们不用再发一次请求：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (expect.host &amp;&amp; d.hostname !== expect.host) { <span class="tok-c">/* 拒 */</span> }
<span class="tok-k">if</span> (expect.action &amp;&amp; d.action !== expect.action) { <span class="tok-c">/* 拒 */</span> }</code></pre></div>
<p>严格相等，缺字段按不匹配。放宽成「有就比」的写法，攻击者只要挑一条不返回该字段的路径就能整体绕过。<code>host</code> 从 <code>siteOrigin(env, request)</code> 派生（和 canonical / og:image / RSS 同一个源），<code>action</code> 前端传 <code>&#39;comment&#39;</code>，两边写死同一个字符串 <code>TURNSTILE_ACTION</code>。</p>
<p>BL-10 / BL-11 / BL-12 三条分别守：别站签发的 token、同一 sitekey 的别的 widget、响应里缺字段。</p>
<h3 id="3-3-一条原理"><a class="h-anchor" href="#3-3-一条原理">#</a>3.3 一条原理</h3>
<p>应用内的限流保护的是<strong>数据正确性</strong>，保护不了<strong>额度</strong>。D1 每次查询都算行读、每次 subrequest 都算调用，限额表写在 D1 里，攻击者打到限额之前已经烧掉了几十次行读。真正挡额度的在更外层，也就是下一节。</p>
<h2 id="四-边缘层-两边都空着-而且这层不在代码里"><a class="h-anchor" href="#四-边缘层-两边都空着-而且这层不在代码里">#</a>四、边缘层：两边都空着，而且这层不在代码里</h2>
<p>Cloudflare 的防护从外到内：DDoS 托管规则 → WAF 自定义规则 / 速率限制 → Access → Worker → 应用内校验。我的三层全部在最里面。</p>
<p>这是它和应用内限流唯一、也是最大的区别：<strong>WAF 拦下的请求根本不进 Worker</strong>，不计 CPU、不计 D1 行读、不计 subrequest。</p>
<p>这一层 wrangler 管不了——<code>wrangler.jsonc</code> 里没有也不可能有 WAF 规则，API token 也没有 Zone 写权限。所以只能手工配，配置本身就不可能进版本库。这就是为什么「两边都空着」：它不是疏忽，是这条路的默认状态。</p>
<p>已写进 <code>DEPLOY.md</code> 第 6 节，含免费版的真实约束（1 条速率限制、计数窗口固定 10 秒、匹配字段有限，以面板当前版本为准）和建议规则：</p>
<div class="table-wrap"><table><thead><tr><th>项</th><th>值</th></tr></thead><tbody><tr><td>匹配</td><td><code>http.request.uri.path in {&quot;/api/comments&quot; &quot;/api/pv&quot; &quot;/api/ev&quot;}</code></td></tr><tr><td>计数</td><td>同 IP / 10 秒 / &gt; 20 次</td></tr><tr><td>动作</td><td>先 <code>Log</code> 观察 3–7 天，再切 <code>Block</code></td></tr></tbody></table></div>
<p>先记录再拦截的顺序不能反。WAF 是 IP 维度的，而 CGNAT 后面可能坐着整个小区——直接拦，误伤的是「同一个小区的所有读者」。这个误伤在日志里看得见，在拦截模式下只能靠投诉发现。</p>
<h2 id="五-材料让我补的两条-一条早就有了"><a class="h-anchor" href="#五-材料让我补的两条-一条早就有了">#</a>五、材料让我补的两条，一条早就有了</h2>
<p>材料第六节说「CSP 你俩都没强调」。这条对 Rin 可能成立，对我这里不成立。线上实测（<code>curl -sI</code> 打文章页）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">content-security-policy: default-src &#39;self&#39;; script-src &#39;self&#39; &#39;nonce-4d4faacdeb63990442fbb57859518948&#39;;
  style-src &#39;self&#39; &#39;unsafe-inline&#39;; img-src &#39;self&#39; data: blob: https:; font-src &#39;self&#39; data:;
  connect-src &#39;self&#39;; media-src &#39;self&#39; https:; frame-src &#39;self&#39; https://www.youtube.com ...;
  object-src &#39;none&#39;; base-uri &#39;self&#39;; form-action &#39;self&#39;; frame-ancestors &#39;none&#39;;
  upgrade-insecure-requests</code></pre></div>
<p>13 条指令，<code>script-src</code> 没有 <code>unsafe-inline</code>，每次请求 nonce 都不同。这是 12-17 那篇写的 CSP nonce 方案，<code>scripts/check-live.mjs</code> 里有两条断言（<code>有 CSP</code> / <code>CSP 带 nonce</code>），另有一条守「304 不带新 nonce」——304 没有 body，配一个新 nonce 会让缓存里的 HTML 和头对不上。</p>
<p>Cookie 那半条也早就有：<code>setCookie()</code> 默认 <code>HttpOnly; SameSite=Lax; Secure</code>，退出走 <code>clearCookie()</code> 同一个形状。</p>
<p>真缺的是第二条：<strong>被入侵后的存量清理</strong>。存储型 XSS 的前提是库里已经有脏数据，这时候改代码不会让存量变干净。<code>DEPLOY.md</code> 第 7 节写了五步：截断入口 → 找注入源（<code>posts.content</code> / <code>comments.content</code> / <code>audit_log</code> 三处扫）→ 备份再逐条改（不 DELETE，留证）→ 换 <code>SESSION_SECRET</code> 吊销所有 30 天会话 → 把这次漏进去的形状加进 27 条探针。最后一步是唯一能让「同一种形状换个写法回来」被提前发现的。</p>
<h2 id="六-把一份-16-项清单逐条对账"><a class="h-anchor" href="#六-把一份-16-项清单逐条对账">#</a>六、把一份 16 项清单逐条对账</h2>
<p>同一天又拿到一份「按收益/成本排序」的落地清单。逐条查完，<strong>6 项早已存在、3 项本轮新做、4 项按取舍不做</strong>，剩下的是只能手工配、或者编号已经撞了。</p>
<div class="table-wrap"><table><thead><tr><th>清单项</th><th>状态</th><th>依据</th></tr></thead><tbody><tr><td>WAF 速率限制，先记录后拦截</td><td>未开</td><td>只能 Dashboard，代码层补不了；已写 <code>DEPLOY.md</code></td></tr><tr><td>托管规则 + Bot Fight Mode</td><td>未开</td><td>同上。与蜜罐互补：蜜罐抓不跑 JS 的填表机，托管规则抓已知 IP 与指纹</td></tr><tr><td><code>READONLY_MODE</code> 运行时降级</td><td><strong>本轮新增</strong></td><td><code>api.js</code> 的 <code>readonlyMode()</code>，写方法 503、读放行，判定在鉴权之前</td></tr><tr><td>CSP 响应头</td><td>早已有</td><td>13 条指令 + 每请求 nonce，不是「完全没有」</td></tr><tr><td>Cookie <code>HttpOnly</code>/<code>Secure</code>/<code>Lax</code></td><td>早已有</td><td><code>utils.js</code> 的 <code>setCookie()</code> 默认值</td></tr><tr><td>去掉 <code>style-src &#39;unsafe-inline&#39;</code></td><td>不做</td><td>Markdown 的 <code>style</code> 属性（表格对齐）依赖它；<code>clean.js</code> 的 <code>attrFilter</code> 只放行 <code>text-align</code>，等于用白名单收窄而不是删掉</td></tr><tr><td>写接口流水线收口成一条</td><td>部分</td><td>闸门在入口、Turnstile 在评论、限额在 <code>antispam.js</code>。没做成单函数，因为 11 个 handler 的鉴权级别不同（匿名 / 用户 / 管理员），强行统一会变成一串 if</td></tr><tr><td><code>Content-Type</code> 校验</td><td>未做</td><td>客户端 <code>fetch</code> 不一定设这个头，加了会先把自家编辑器打死；要做得先统一所有调用方</td></tr><tr><td>请求体大小限制</td><td><strong>已做</strong></td><td>64KB / 1MB / 8MB 三档，流式截断</td></tr><tr><td>Turnstile 核对 hostname + action</td><td><strong>已做</strong></td><td>严格相等，缺字段即拒</td></tr><tr><td>限流用 D1 单条 upsert</td><td>早已是</td><td><code>record()</code> 就是 <code>INSERT … ON CONFLICT(k) DO UPDATE</code>，没有 KV 的读改写竞态</td></tr><tr><td>顺序守护断言</td><td><strong>本轮新增</strong></td><td><code>test-md-guard.mjs</code>，变异测试 + <code>s = esc(s);</code> 位置哨兵</td></tr><tr><td>响应头断言</td><td>早已有，本轮补强</td><td><code>check:live</code> 有 CSP/nonce 两条；本轮加 P-020 守 Turnstile 联动</td></tr><tr><td>蜜罐命中返回 200 假成功</td><td>不做</td><td>与站上立场冲突：11 号写明说「应该返回 400 而不是静默成功」——假成功会让误填的真人以为发出来了</td></tr><tr><td>给蜜罐/CSP 编 P-009、P-010</td><td>编号已占用</td><td>P-009 是 CRLF/SRI，P-010 是 103 preload。改用 P-018/019/020</td></tr><tr><td>D1 导出到 R2，保留 7 份滚动</td><td>早已有</td><td><code>backup-upload.mjs</code> 的 <code>KEEP = 7</code> + <code>backups/_manifest.json</code>；<code>backup-drill.mjs</code> 演练</td></tr></tbody></table></div>
<p>本轮新做的那三条各有一句话值得留下：</p>
<ul><li><strong>只读开关写在入口、且在鉴权之前。</strong> 降级时要省的正是那一次 <code>users</code> 查询；写进业务 handler 里，等于出事时还在花额度。</li><li><strong>变异测试证明的是「断言会红」，不是「输出没变」。</strong> 把 <code>esc</code> 换成恒等函数，27 条探针红了 7 条；拆掉协议白名单，红 3 条。这条比快照更强的点在于：快照错了会跟着一起错，变异不会。</li><li><strong>顺序只能靠位置断言守。</strong> <code>s = esc(s);</code> 必须早于 <code>IMG_RE</code> / <code>LINK_RE</code> 的替换。删掉那一行，对照组立刻红 6 条——这是全文唯一一条直接测「顺序」而非「结果」的断言。</li></ul>
<h2 id="明说的没做"><a class="h-anchor" href="#明说的没做">#</a>明说的没做</h2>
<ol><li><strong>WAF 没开。</strong> <code>DEPLOY.md</code> 只写了怎么配，配没配、误伤率多少，我这里没有数据。面板上有没有历史规则我也没查（token 读不到）。</li><li><strong>闸门只有单测，没有线上并发实测。</strong> 73728 字节是本地 Node 的 <code>ReadableStream</code> 跑出来的，workerd 的流实现如果有差异，这个数字会变；上限本身不受影响。</li><li><strong><code>/upload</code> 和 AI 摘要没限流。</strong> 已识别，这轮没改。改之前要先定一件事：普通用户该不该有上传权？如果答案是「不该」，正确的修法是收权限，不是加计数。</li><li><strong>Turnstile 仍然 off。</strong> 两把 key 都没配，所以 hostname / action 核对在线上一次都没跑过，只在单测里 stub 过 <code>fetch</code>。</li><li><strong>只读开关没有线上演练。</strong> 6 条断言跑的是本地 <code>handleApi()</code>，<code>wrangler secret put READONLY_MODE</code> 之后线上到底是 503 还是被边缘缓存挡住，没验过。</li><li><strong>没做渗透测试，Rin 也没部署。</strong> 材料里关于 Rin 的细节（<code>setup.ts</code> 挂上下文、<code>permission</code> 0/1、私密文章、<code>.env.example</code> 的 <code>admin/admin123</code>）我没独立复核，按材料口径引用；本文所有关于本站的结论都来自仓库代码与线上 D1 只读查询。</li></ol>
<p>一个收束。</p>
<p>材料最后说「你的安全性来自『我知道哪一行会出事，并给它写了断言』」。这句话我认，但这次真正被记下来的不是它，是另一件事：<strong>我对自己系统的记忆也是错的</strong>。我以为自己没有权限层，理由还挺充分——「首页只有一个登录格」。查完 <code>users</code> 表才发现，我不仅有，还写着和对手一样的那个 <code>isFirst ? 1 : 0</code>。</p>
<p>断言能守住代码，守不住「我以为」。后者只能靠真去查一次。</p>', '', 'teardown', '四条判断逐条对代码和线上库查，结果两条对、一条半对、一条完全反了。本站有 users 表、is_admin、30 天 JWT，isFirst?1:0 与 Rin 同款；权限以 DB 为准、撤权即时生效；请求体闸门 1MB 流读 73728 字节即断流（7.2%）；Turnstile hostname/action 严格相等、缺字段即拒。',
        '', 0, 0, 0, 1, '2027-07-14 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '我以为我没有权限层：一次安全对比里被推翻的四条判断', content = '## 结论

一份安全对比材料给了四条判断。我照着代码和线上库逐条查了一遍，结果是**两条对、一条半对、一条完全反了**。

| 材料的判断 | 查证结果 |
|---|---|
| 渲染层我不靠库、靠顺序，失败会明显坏 | 对。而且比材料说的还多一道自研白名单 |
| 我没有 JWT、没有权限表，所以没有提权类漏洞 | **错**。`users` 表、`is_admin`、30 天 JWT 全在，线上有 2 行数据 |
| 防滥用我有三层，Rin 只有登录门槛 | 对，但三层全在计费之后，所以挡不住额度 |
| 边缘层两边都空着 | 对。而且这层根本不在仓库里，wrangler 管不到 |
| CSP 两边都没强调 | **错**。线上 13 条指令 + 每次不同的 nonce，`check:live` 里有两条断言守着 |

最难看的是第二节那条：材料批评 Rin「第一个登录的用户自动获得管理员权限」，而我的 `src/auth.js` 里写着同一行代码。

这一轮实际改了四处：

1. 请求体闸门（64KB / 1MB / 8MB 三档，按路由）
2. Turnstile 复核 `hostname` 与 `action`
3. `DEPLOY.md` 补边缘层清单（WAF 速率限制）
4. `DEPLOY.md` 补被入侵后的存量清理预案

新增 `scripts/test-body-limit.mjs`，13 条断言，已进 `npm test` 链。

## 一、渲染层：两种失败方式，不是两种安全等级

材料把我的路线描述成「抠码 → 转义 → 拼装」，把 Rin 描述成「解锁器 + sanitizer 白名单」。前半句只说了一半。

实际是三段：

| 段 | 文件 | 作用 |
|---|---|---|
| 生成 | `public/md.js` | Markdown → HTML，代码块占位符先抽走再回填 |
| 消毒 | `src/clean.js` | 自研白名单：`TAG_OK` 51 个标签、`ATTR_BY_TAG` 逐标签放行属性、`on*` 一律丢、`BAD_BLOCK` 先整块删 `script/iframe/svg/math` |
| 快照 | `scripts/test-md-snapshot.mjs` | 27 条 XSS 探针渲染结果钉死成 JSON，一条不一致就红 |

所以不是「不引 sanitize 库所以只靠顺序」，是「不引库，自己写了一个白名单，再叠一层顺序保证」。这两件事的失败方式不一样：

- 顺序错了（比如有人把转义挪到拼装之后），白名单还在，能兜住大部分形状；
- 白名单漏了（比如新加一个允许标签忘了收属性），顺序还在，探针可能抓到；
- 两个都错，才是洞。

Rin 那边只有一层：`rehype-sanitize` 的白名单。它在客户端（`client/` 的 `rehype-sanitize ^6`），服务端方向是 HTML→Markdown。这一层的性质是：**配漏了不报错**。测试照样绿，线上静默放行。材料那句「OWASP: sanitizing doesn''t cover everything」指的是这个——不是白名单不好，是它一旦错，错得没有声音。

我的做法换来的正是这个：错误有声音。代价也真实：**27 条探针是唯一的保险**。所以 `test-md-snapshot.mjs` 里有一条断言是先于内容比对跑的：

```js
assert.equal(probes.length, 27, ''探针集合应为 27 条'');
```

谁删一条、改一条名字，先红在这里，不会出现「探针少了但全绿」的假象。这条比任何一条渲染断言都重要。

## 二、身份层：我有，而且和 Rin 同一个写法

材料原文：

> 你站上没有多用户、没有 JWT、没有权限表——首页那个「登录」只有一个登录格。这不是缺陷，是攻击面取舍：你没有「权限提升」这一类漏洞，因为压根没有权限。

查 `src/auth.js`：

```js
const token = await signToken(env.SESSION_SECRET, { uid: user.id, admin: user.is_admin }, 60 * 60 * 24 * 30);
headers.append(''set-cookie'', setCookie(COOKIE, token, { maxAge: 60 * 60 * 24 * 30 }));
```

JWT，HS256，30 天，HttpOnly + SameSite=Lax + Secure。`users` 表有 `github_id / login / name / avatar / email / is_admin / created_at`。`requireAdmin()` 查库拿 `is_admin`，不是信 token 里的字段。

线上库实测（`wrangler d1 execute --remote`，只读）：

| id | login | is_admin | created_at |
|---|---|---|---|
| 1 | Exia-blip | 1 | 2026-10-30 16:50:54 |
| 2 | aizheni13 | 0 | 2026-11-15 13:39:47 |

两行。一行管理员，一行普通用户。所以「没有权限层」这句话是错的，连「只有一个登录格」这个观察都过期了——登录之后能发文章（待审）、能上传图片、能调 AI 摘要，这是一整套权限分级。

真正该记的是上游那一行：

```js
const isFirst = count.c === 0;
// ...
isFirst ? 1 : 0,
```

**第一个登录的用户自动成为管理员。** 和材料批评 Rin 的那条，一字不差。

我这边窗口已经关了：id=1 是 2026-10-30 我自己建的。机制没关——清库、换库、开新实例，窗口立刻重开，而且第一个到达的人拿走整站写权限。这不是理论风险，是部署顺序问题。

跟 Rin 比，我在这一层只有一处真的更好：**权限以 DB 为准**。签发时 token 里塞了 `admin`，但 `currentUser()` 每次都回库：

```js
const user = await env.DB.prepare(''SELECT id, login, name, avatar, email, is_admin FROM users WHERE id = ?'')
  .bind(payload.uid)
  .first();
```

`payload.admin` 在代码里没有任何读取点。所以撤权限是立即生效的，不用等 30 天 token 过期。Rin 的 `setup.ts` 把 `id/username/admin` 挂到请求上下文，那一份来源是 token 还是库，材料没写清，我不替它下结论。

差的地方也明确：**退出只清 cookie**，服务端没有吊销名单。cookie 被复制走，30 天内依然有效，唯一止血手段是换 `SESSION_SECRET`——那会一次性踢掉所有人，包括我自己。

还有一处材料没提、但比上面两条更值钱：普通用户的门槛是「有一个 GitHub 账号」。登录后 `/upload` 可以直接往 R2 写 4MB 以内的文件，`/posts/:id/summary` 可以调 Workers AI。这两处都没有频率限制。材料说 Rin「挡不住登录了然后狂发」，我这边是「挡不住登录了然后狂传」——同一个病。

## 三、防滥用：三层都在，但都站在计费之后

现有三层按成本排序，材料这段描述是准的：

| 层 | 触发条件 | 成本 | 失败取向 |
|---|---|---|---|
| 蜜罐字段 `hp` | 被填就 400 | 一次字符串判断 | closed |
| Turnstile | 只有配齐两把 key 才发一次跨网请求 | 一次 HTTPS 往返 | open（不可达时降级放行） |
| D1 限额 | IP 60 秒一条、每天 10 条；设备每天 10 条，UTC+8 换天 | 两条 D1 读 | closed |

这轮补了两处。

### 3.1 请求体闸门

材料点的是「请求体大小限制」。这里有个必须先说清的前提：**请求进到 Worker 那一刻就已经开始计费**，所以闸门省的不是额度，是 CPU 和内存——一个 100MB 的包被 `request.json()` 整个读进 128MB 的 isolate，是免费送给攻击者的 OOM。

两道：

- `bodyTooLarge()` 只看 `content-length`，一次 header 读，便宜，但客户端可以谎报，也能用 chunked 不给；
- `readJsonLimited()` 按流边读边数，超了立刻 `cancel()`，谎报绕不过去。

按路由分档，因为一刀切会把编辑器保存和图片上传一起挡死：

| 路由 | 上限 | 依据 |
|---|---|---|
| `/comments`、`/pv`、`/ev`、其余默认 | 64KB | 评论正文字符上限 2000，全放汉字也只有约 6KB |
| `/posts`、`/posts/:id` | 1MB | 正文 + 元数据，线上最长一篇 21664 字符（约 65KB 上限） |
| `/upload`、`/upload-url`、`/settings/avatar` | 8MB | 单图上限 4MB，留一倍余量 |

`/comments` 是全站唯一「匿名人可以往里灌数据」的入口，所以它走的是按流那道：`content-length` 谎报成 3 字节、实际传 50MB，`request.json()` 照样全读，`readJsonLimited()` 不会。

实测断流位置：喂一个 1MB 的流，它在 **73728 字节**、第 9 块就停了——读了 7.2%，剩下 92.8% 一个字节没读。

`scripts/test-body-limit.mjs` 13 条，其中 BL-04 守的就是这个：

```js
assert.ok(pulls() <= 12, `读了 ${pulls()} 块，说明没有及时断流`);
```

以后谁把 `readJsonLimited()` 换回 `request.json()`，这条会红。

### 3.2 Turnstile 的 hostname / action

材料这条是对的，我原来的实现只看了 `d.success`：

```js
if (d.success) return { ok: true };
```

`siteverify` 回 success 只证明「有一枚有效 token 被兑换了」。`sitekey` 是公开的，任何人可以在自己的页面上渲染同一个 sitekey、过验证、把 token 拿来打我的接口。不核对出处，这一层的真实语义是「任何人的真人都能替你投票」，不是「这个站的真人」。

两项都在 siteverify 的响应里，核对它们不用再发一次请求：

```js
if (expect.host && d.hostname !== expect.host) { /* 拒 */ }
if (expect.action && d.action !== expect.action) { /* 拒 */ }
```

严格相等，缺字段按不匹配。放宽成「有就比」的写法，攻击者只要挑一条不返回该字段的路径就能整体绕过。`host` 从 `siteOrigin(env, request)` 派生（和 canonical / og:image / RSS 同一个源），`action` 前端传 `''comment''`，两边写死同一个字符串 `TURNSTILE_ACTION`。

BL-10 / BL-11 / BL-12 三条分别守：别站签发的 token、同一 sitekey 的别的 widget、响应里缺字段。

### 3.3 一条原理

应用内的限流保护的是**数据正确性**，保护不了**额度**。D1 每次查询都算行读、每次 subrequest 都算调用，限额表写在 D1 里，攻击者打到限额之前已经烧掉了几十次行读。真正挡额度的在更外层，也就是下一节。

## 四、边缘层：两边都空着，而且这层不在代码里

Cloudflare 的防护从外到内：DDoS 托管规则 → WAF 自定义规则 / 速率限制 → Access → Worker → 应用内校验。我的三层全部在最里面。

这是它和应用内限流唯一、也是最大的区别：**WAF 拦下的请求根本不进 Worker**，不计 CPU、不计 D1 行读、不计 subrequest。

这一层 wrangler 管不了——`wrangler.jsonc` 里没有也不可能有 WAF 规则，API token 也没有 Zone 写权限。所以只能手工配，配置本身就不可能进版本库。这就是为什么「两边都空着」：它不是疏忽，是这条路的默认状态。

已写进 `DEPLOY.md` 第 6 节，含免费版的真实约束（1 条速率限制、计数窗口固定 10 秒、匹配字段有限，以面板当前版本为准）和建议规则：

| 项 | 值 |
|---|---|
| 匹配 | `http.request.uri.path in {"/api/comments" "/api/pv" "/api/ev"}` |
| 计数 | 同 IP / 10 秒 / > 20 次 |
| 动作 | 先 `Log` 观察 3–7 天，再切 `Block` |

先记录再拦截的顺序不能反。WAF 是 IP 维度的，而 CGNAT 后面可能坐着整个小区——直接拦，误伤的是「同一个小区的所有读者」。这个误伤在日志里看得见，在拦截模式下只能靠投诉发现。

## 五、材料让我补的两条，一条早就有了

材料第六节说「CSP 你俩都没强调」。这条对 Rin 可能成立，对我这里不成立。线上实测（`curl -sI` 打文章页）：

```
content-security-policy: default-src ''self''; script-src ''self'' ''nonce-4d4faacdeb63990442fbb57859518948'';
  style-src ''self'' ''unsafe-inline''; img-src ''self'' data: blob: https:; font-src ''self'' data:;
  connect-src ''self''; media-src ''self'' https:; frame-src ''self'' https://www.youtube.com ...;
  object-src ''none''; base-uri ''self''; form-action ''self''; frame-ancestors ''none'';
  upgrade-insecure-requests
```

13 条指令，`script-src` 没有 `unsafe-inline`，每次请求 nonce 都不同。这是 12-17 那篇写的 CSP nonce 方案，`scripts/check-live.mjs` 里有两条断言（`有 CSP` / `CSP 带 nonce`），另有一条守「304 不带新 nonce」——304 没有 body，配一个新 nonce 会让缓存里的 HTML 和头对不上。

Cookie 那半条也早就有：`setCookie()` 默认 `HttpOnly; SameSite=Lax; Secure`，退出走 `clearCookie()` 同一个形状。

真缺的是第二条：**被入侵后的存量清理**。存储型 XSS 的前提是库里已经有脏数据，这时候改代码不会让存量变干净。`DEPLOY.md` 第 7 节写了五步：截断入口 → 找注入源（`posts.content` / `comments.content` / `audit_log` 三处扫）→ 备份再逐条改（不 DELETE，留证）→ 换 `SESSION_SECRET` 吊销所有 30 天会话 → 把这次漏进去的形状加进 27 条探针。最后一步是唯一能让「同一种形状换个写法回来」被提前发现的。

## 六、把一份 16 项清单逐条对账

同一天又拿到一份「按收益/成本排序」的落地清单。逐条查完，**6 项早已存在、3 项本轮新做、4 项按取舍不做**，剩下的是只能手工配、或者编号已经撞了。

| 清单项 | 状态 | 依据 |
|---|---|---|
| WAF 速率限制，先记录后拦截 | 未开 | 只能 Dashboard，代码层补不了；已写 `DEPLOY.md` |
| 托管规则 + Bot Fight Mode | 未开 | 同上。与蜜罐互补：蜜罐抓不跑 JS 的填表机，托管规则抓已知 IP 与指纹 |
| `READONLY_MODE` 运行时降级 | **本轮新增** | `api.js` 的 `readonlyMode()`，写方法 503、读放行，判定在鉴权之前 |
| CSP 响应头 | 早已有 | 13 条指令 + 每请求 nonce，不是「完全没有」 |
| Cookie `HttpOnly`/`Secure`/`Lax` | 早已有 | `utils.js` 的 `setCookie()` 默认值 |
| 去掉 `style-src ''unsafe-inline''` | 不做 | Markdown 的 `style` 属性（表格对齐）依赖它；`clean.js` 的 `attrFilter` 只放行 `text-align`，等于用白名单收窄而不是删掉 |
| 写接口流水线收口成一条 | 部分 | 闸门在入口、Turnstile 在评论、限额在 `antispam.js`。没做成单函数，因为 11 个 handler 的鉴权级别不同（匿名 / 用户 / 管理员），强行统一会变成一串 if |
| `Content-Type` 校验 | 未做 | 客户端 `fetch` 不一定设这个头，加了会先把自家编辑器打死；要做得先统一所有调用方 |
| 请求体大小限制 | **已做** | 64KB / 1MB / 8MB 三档，流式截断 |
| Turnstile 核对 hostname + action | **已做** | 严格相等，缺字段即拒 |
| 限流用 D1 单条 upsert | 早已是 | `record()` 就是 `INSERT … ON CONFLICT(k) DO UPDATE`，没有 KV 的读改写竞态 |
| 顺序守护断言 | **本轮新增** | `test-md-guard.mjs`，变异测试 + `s = esc(s);` 位置哨兵 |
| 响应头断言 | 早已有，本轮补强 | `check:live` 有 CSP/nonce 两条；本轮加 P-020 守 Turnstile 联动 |
| 蜜罐命中返回 200 假成功 | 不做 | 与站上立场冲突：11 号写明说「应该返回 400 而不是静默成功」——假成功会让误填的真人以为发出来了 |
| 给蜜罐/CSP 编 P-009、P-010 | 编号已占用 | P-009 是 CRLF/SRI，P-010 是 103 preload。改用 P-018/019/020 |
| D1 导出到 R2，保留 7 份滚动 | 早已有 | `backup-upload.mjs` 的 `KEEP = 7` + `backups/_manifest.json`；`backup-drill.mjs` 演练 |

本轮新做的那三条各有一句话值得留下：

- **只读开关写在入口、且在鉴权之前。** 降级时要省的正是那一次 `users` 查询；写进业务 handler 里，等于出事时还在花额度。
- **变异测试证明的是「断言会红」，不是「输出没变」。** 把 `esc` 换成恒等函数，27 条探针红了 7 条；拆掉协议白名单，红 3 条。这条比快照更强的点在于：快照错了会跟着一起错，变异不会。
- **顺序只能靠位置断言守。** `s = esc(s);` 必须早于 `IMG_RE` / `LINK_RE` 的替换。删掉那一行，对照组立刻红 6 条——这是全文唯一一条直接测「顺序」而非「结果」的断言。

## 明说的没做

1. **WAF 没开。** `DEPLOY.md` 只写了怎么配，配没配、误伤率多少，我这里没有数据。面板上有没有历史规则我也没查（token 读不到）。
2. **闸门只有单测，没有线上并发实测。** 73728 字节是本地 Node 的 `ReadableStream` 跑出来的，workerd 的流实现如果有差异，这个数字会变；上限本身不受影响。
3. **`/upload` 和 AI 摘要没限流。** 已识别，这轮没改。改之前要先定一件事：普通用户该不该有上传权？如果答案是「不该」，正确的修法是收权限，不是加计数。
4. **Turnstile 仍然 off。** 两把 key 都没配，所以 hostname / action 核对在线上一次都没跑过，只在单测里 stub 过 `fetch`。
5. **只读开关没有线上演练。** 6 条断言跑的是本地 `handleApi()`，`wrangler secret put READONLY_MODE` 之后线上到底是 503 还是被边缘缓存挡住，没验过。
6. **没做渗透测试，Rin 也没部署。** 材料里关于 Rin 的细节（`setup.ts` 挂上下文、`permission` 0/1、私密文章、`.env.example` 的 `admin/admin123`）我没独立复核，按材料口径引用；本文所有关于本站的结论都来自仓库代码与线上 D1 只读查询。

一个收束。

材料最后说「你的安全性来自『我知道哪一行会出事，并给它写了断言』」。这句话我认，但这次真正被记下来的不是它，是另一件事：**我对自己系统的记忆也是错的**。我以为自己没有权限层，理由还挺充分——「首页只有一个登录格」。查完 `users` 表才发现，我不仅有，还写着和对手一样的那个 `isFirst ? 1 : 0`。

断言能守住代码，守不住「我以为」。后者只能靠真去查一次。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一份安全对比材料给了四条判断。我照着代码和线上库逐条查了一遍，结果是<strong>两条对、一条半对、一条完全反了</strong>。</p>
<div class="table-wrap"><table><thead><tr><th>材料的判断</th><th>查证结果</th></tr></thead><tbody><tr><td>渲染层我不靠库、靠顺序，失败会明显坏</td><td>对。而且比材料说的还多一道自研白名单</td></tr><tr><td>我没有 JWT、没有权限表，所以没有提权类漏洞</td><td><strong>错</strong>。<code>users</code> 表、<code>is_admin</code>、30 天 JWT 全在，线上有 2 行数据</td></tr><tr><td>防滥用我有三层，Rin 只有登录门槛</td><td>对，但三层全在计费之后，所以挡不住额度</td></tr><tr><td>边缘层两边都空着</td><td>对。而且这层根本不在仓库里，wrangler 管不到</td></tr><tr><td>CSP 两边都没强调</td><td><strong>错</strong>。线上 13 条指令 + 每次不同的 nonce，<code>check:live</code> 里有两条断言守着</td></tr></tbody></table></div>
<p>最难看的是第二节那条：材料批评 Rin「第一个登录的用户自动获得管理员权限」，而我的 <code>src/auth.js</code> 里写着同一行代码。</p>
<p>这一轮实际改了四处：</p>
<ol><li>请求体闸门（64KB / 1MB / 8MB 三档，按路由）</li><li>Turnstile 复核 <code>hostname</code> 与 <code>action</code></li><li><code>DEPLOY.md</code> 补边缘层清单（WAF 速率限制）</li><li><code>DEPLOY.md</code> 补被入侵后的存量清理预案</li></ol>
<p>新增 <code>scripts/test-body-limit.mjs</code>，13 条断言，已进 <code>npm test</code> 链。</p>
<h2 id="一-渲染层-两种失败方式-不是两种安全等级"><a class="h-anchor" href="#一-渲染层-两种失败方式-不是两种安全等级">#</a>一、渲染层：两种失败方式，不是两种安全等级</h2>
<p>材料把我的路线描述成「抠码 → 转义 → 拼装」，把 Rin 描述成「解锁器 + sanitizer 白名单」。前半句只说了一半。</p>
<p>实际是三段：</p>
<div class="table-wrap"><table><thead><tr><th>段</th><th>文件</th><th>作用</th></tr></thead><tbody><tr><td>生成</td><td><code>public/md.js</code></td><td>Markdown → HTML，代码块占位符先抽走再回填</td></tr><tr><td>消毒</td><td><code>src/clean.js</code></td><td>自研白名单：<code>TAG_OK</code> 51 个标签、<code>ATTR_BY_TAG</code> 逐标签放行属性、<code>on*</code> 一律丢、<code>BAD_BLOCK</code> 先整块删 <code>script/iframe/svg/math</code></td></tr><tr><td>快照</td><td><code>scripts/test-md-snapshot.mjs</code></td><td>27 条 XSS 探针渲染结果钉死成 JSON，一条不一致就红</td></tr></tbody></table></div>
<p>所以不是「不引 sanitize 库所以只靠顺序」，是「不引库，自己写了一个白名单，再叠一层顺序保证」。这两件事的失败方式不一样：</p>
<ul><li>顺序错了（比如有人把转义挪到拼装之后），白名单还在，能兜住大部分形状；</li><li>白名单漏了（比如新加一个允许标签忘了收属性），顺序还在，探针可能抓到；</li><li>两个都错，才是洞。</li></ul>
<p>Rin 那边只有一层：<code>rehype-sanitize</code> 的白名单。它在客户端（<code>client/</code> 的 <code>rehype-sanitize ^6</code>），服务端方向是 HTML→Markdown。这一层的性质是：<strong>配漏了不报错</strong>。测试照样绿，线上静默放行。材料那句「OWASP: sanitizing doesn&#39;t cover everything」指的是这个——不是白名单不好，是它一旦错，错得没有声音。</p>
<p>我的做法换来的正是这个：错误有声音。代价也真实：<strong>27 条探针是唯一的保险</strong>。所以 <code>test-md-snapshot.mjs</code> 里有一条断言是先于内容比对跑的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">assert.<span class="tok-f">equal</span>(probes.length, <span class="tok-n">27</span>, <span class="tok-s">&#39;探针集合应为 27 条&#39;</span>);</code></pre></div>
<p>谁删一条、改一条名字，先红在这里，不会出现「探针少了但全绿」的假象。这条比任何一条渲染断言都重要。</p>
<h2 id="二-身份层-我有-而且和-rin-同一个写法"><a class="h-anchor" href="#二-身份层-我有-而且和-rin-同一个写法">#</a>二、身份层：我有，而且和 Rin 同一个写法</h2>
<p>材料原文：</p>
<blockquote><p>你站上没有多用户、没有 JWT、没有权限表——首页那个「登录」只有一个登录格。这不是缺陷，是攻击面取舍：你没有「权限提升」这一类漏洞，因为压根没有权限。</p></blockquote>
<p>查 <code>src/auth.js</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> token = <span class="tok-k">await</span> <span class="tok-f">signToken</span>(env.SESSION_SECRET, { uid: user.id, admin: user.is_admin }, <span class="tok-n">60</span> * <span class="tok-n">60</span> * <span class="tok-n">24</span> * <span class="tok-n">30</span>);
headers.<span class="tok-f">append</span>(<span class="tok-s">&#39;set-cookie&#39;</span>, <span class="tok-f">setCookie</span>(COOKIE, token, { maxAge: <span class="tok-n">60</span> * <span class="tok-n">60</span> * <span class="tok-n">24</span> * <span class="tok-n">30</span> }));</code></pre></div>
<p>JWT，HS256，30 天，HttpOnly + SameSite=Lax + Secure。<code>users</code> 表有 <code>github_id / login / name / avatar / email / is_admin / created_at</code>。<code>requireAdmin()</code> 查库拿 <code>is_admin</code>，不是信 token 里的字段。</p>
<p>线上库实测（<code>wrangler d1 execute --remote</code>，只读）：</p>
<div class="table-wrap"><table><thead><tr><th>id</th><th>login</th><th>is_admin</th><th>created_at</th></tr></thead><tbody><tr><td>1</td><td>Exia-blip</td><td>1</td><td>2026-10-30 16:50:54</td></tr><tr><td>2</td><td>aizheni13</td><td>0</td><td>2026-11-15 13:39:47</td></tr></tbody></table></div>
<p>两行。一行管理员，一行普通用户。所以「没有权限层」这句话是错的，连「只有一个登录格」这个观察都过期了——登录之后能发文章（待审）、能上传图片、能调 AI 摘要，这是一整套权限分级。</p>
<p>真正该记的是上游那一行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> isFirst = count.c === <span class="tok-n">0</span>;
<span class="tok-c">// ...</span>
isFirst ? <span class="tok-n">1</span> : <span class="tok-n">0</span>,</code></pre></div>
<p><strong>第一个登录的用户自动成为管理员。</strong> 和材料批评 Rin 的那条，一字不差。</p>
<p>我这边窗口已经关了：id=1 是 2026-10-30 我自己建的。机制没关——清库、换库、开新实例，窗口立刻重开，而且第一个到达的人拿走整站写权限。这不是理论风险，是部署顺序问题。</p>
<p>跟 Rin 比，我在这一层只有一处真的更好：<strong>权限以 DB 为准</strong>。签发时 token 里塞了 <code>admin</code>，但 <code>currentUser()</code> 每次都回库：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> user = <span class="tok-k">await</span> env.DB.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;SELECT id, login, name, avatar, email, is_admin FROM users WHERE id = ?&#39;</span>)
  .<span class="tok-f">bind</span>(payload.uid)
  .<span class="tok-f">first</span>();</code></pre></div>
<p><code>payload.admin</code> 在代码里没有任何读取点。所以撤权限是立即生效的，不用等 30 天 token 过期。Rin 的 <code>setup.ts</code> 把 <code>id/username/admin</code> 挂到请求上下文，那一份来源是 token 还是库，材料没写清，我不替它下结论。</p>
<p>差的地方也明确：<strong>退出只清 cookie</strong>，服务端没有吊销名单。cookie 被复制走，30 天内依然有效，唯一止血手段是换 <code>SESSION_SECRET</code>——那会一次性踢掉所有人，包括我自己。</p>
<p>还有一处材料没提、但比上面两条更值钱：普通用户的门槛是「有一个 GitHub 账号」。登录后 <code>/upload</code> 可以直接往 R2 写 4MB 以内的文件，<code>/posts/:id/summary</code> 可以调 Workers AI。这两处都没有频率限制。材料说 Rin「挡不住登录了然后狂发」，我这边是「挡不住登录了然后狂传」——同一个病。</p>
<h2 id="三-防滥用-三层都在-但都站在计费之后"><a class="h-anchor" href="#三-防滥用-三层都在-但都站在计费之后">#</a>三、防滥用：三层都在，但都站在计费之后</h2>
<p>现有三层按成本排序，材料这段描述是准的：</p>
<div class="table-wrap"><table><thead><tr><th>层</th><th>触发条件</th><th>成本</th><th>失败取向</th></tr></thead><tbody><tr><td>蜜罐字段 <code>hp</code></td><td>被填就 400</td><td>一次字符串判断</td><td>closed</td></tr><tr><td>Turnstile</td><td>只有配齐两把 key 才发一次跨网请求</td><td>一次 HTTPS 往返</td><td>open（不可达时降级放行）</td></tr><tr><td>D1 限额</td><td>IP 60 秒一条、每天 10 条；设备每天 10 条，UTC+8 换天</td><td>两条 D1 读</td><td>closed</td></tr></tbody></table></div>
<p>这轮补了两处。</p>
<h3 id="3-1-请求体闸门"><a class="h-anchor" href="#3-1-请求体闸门">#</a>3.1 请求体闸门</h3>
<p>材料点的是「请求体大小限制」。这里有个必须先说清的前提：<strong>请求进到 Worker 那一刻就已经开始计费</strong>，所以闸门省的不是额度，是 CPU 和内存——一个 100MB 的包被 <code>request.json()</code> 整个读进 128MB 的 isolate，是免费送给攻击者的 OOM。</p>
<p>两道：</p>
<ul><li><code>bodyTooLarge()</code> 只看 <code>content-length</code>，一次 header 读，便宜，但客户端可以谎报，也能用 chunked 不给；</li><li><code>readJsonLimited()</code> 按流边读边数，超了立刻 <code>cancel()</code>，谎报绕不过去。</li></ul>
<p>按路由分档，因为一刀切会把编辑器保存和图片上传一起挡死：</p>
<div class="table-wrap"><table><thead><tr><th>路由</th><th>上限</th><th>依据</th></tr></thead><tbody><tr><td><code>/comments</code>、<code>/pv</code>、<code>/ev</code>、其余默认</td><td>64KB</td><td>评论正文字符上限 2000，全放汉字也只有约 6KB</td></tr><tr><td><code>/posts</code>、<code>/posts/:id</code></td><td>1MB</td><td>正文 + 元数据，线上最长一篇 21664 字符（约 65KB 上限）</td></tr><tr><td><code>/upload</code>、<code>/upload-url</code>、<code>/settings/avatar</code></td><td>8MB</td><td>单图上限 4MB，留一倍余量</td></tr></tbody></table></div>
<p><code>/comments</code> 是全站唯一「匿名人可以往里灌数据」的入口，所以它走的是按流那道：<code>content-length</code> 谎报成 3 字节、实际传 50MB，<code>request.json()</code> 照样全读，<code>readJsonLimited()</code> 不会。</p>
<p>实测断流位置：喂一个 1MB 的流，它在 <strong>73728 字节</strong>、第 9 块就停了——读了 7.2%，剩下 92.8% 一个字节没读。</p>
<p><code>scripts/test-body-limit.mjs</code> 13 条，其中 BL-04 守的就是这个：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">assert.<span class="tok-f">ok</span>(<span class="tok-f">pulls</span>() &lt;= <span class="tok-n">12</span>, <span class="tok-s">`读了 ${pulls()} 块，说明没有及时断流`</span>);</code></pre></div>
<p>以后谁把 <code>readJsonLimited()</code> 换回 <code>request.json()</code>，这条会红。</p>
<h3 id="3-2-turnstile-的-hostname-action"><a class="h-anchor" href="#3-2-turnstile-的-hostname-action">#</a>3.2 Turnstile 的 hostname / action</h3>
<p>材料这条是对的，我原来的实现只看了 <code>d.success</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (d.success) <span class="tok-k">return</span> { ok: <span class="tok-k">true</span> };</code></pre></div>
<p><code>siteverify</code> 回 success 只证明「有一枚有效 token 被兑换了」。<code>sitekey</code> 是公开的，任何人可以在自己的页面上渲染同一个 sitekey、过验证、把 token 拿来打我的接口。不核对出处，这一层的真实语义是「任何人的真人都能替你投票」，不是「这个站的真人」。</p>
<p>两项都在 siteverify 的响应里，核对它们不用再发一次请求：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (expect.host &amp;&amp; d.hostname !== expect.host) { <span class="tok-c">/* 拒 */</span> }
<span class="tok-k">if</span> (expect.action &amp;&amp; d.action !== expect.action) { <span class="tok-c">/* 拒 */</span> }</code></pre></div>
<p>严格相等，缺字段按不匹配。放宽成「有就比」的写法，攻击者只要挑一条不返回该字段的路径就能整体绕过。<code>host</code> 从 <code>siteOrigin(env, request)</code> 派生（和 canonical / og:image / RSS 同一个源），<code>action</code> 前端传 <code>&#39;comment&#39;</code>，两边写死同一个字符串 <code>TURNSTILE_ACTION</code>。</p>
<p>BL-10 / BL-11 / BL-12 三条分别守：别站签发的 token、同一 sitekey 的别的 widget、响应里缺字段。</p>
<h3 id="3-3-一条原理"><a class="h-anchor" href="#3-3-一条原理">#</a>3.3 一条原理</h3>
<p>应用内的限流保护的是<strong>数据正确性</strong>，保护不了<strong>额度</strong>。D1 每次查询都算行读、每次 subrequest 都算调用，限额表写在 D1 里，攻击者打到限额之前已经烧掉了几十次行读。真正挡额度的在更外层，也就是下一节。</p>
<h2 id="四-边缘层-两边都空着-而且这层不在代码里"><a class="h-anchor" href="#四-边缘层-两边都空着-而且这层不在代码里">#</a>四、边缘层：两边都空着，而且这层不在代码里</h2>
<p>Cloudflare 的防护从外到内：DDoS 托管规则 → WAF 自定义规则 / 速率限制 → Access → Worker → 应用内校验。我的三层全部在最里面。</p>
<p>这是它和应用内限流唯一、也是最大的区别：<strong>WAF 拦下的请求根本不进 Worker</strong>，不计 CPU、不计 D1 行读、不计 subrequest。</p>
<p>这一层 wrangler 管不了——<code>wrangler.jsonc</code> 里没有也不可能有 WAF 规则，API token 也没有 Zone 写权限。所以只能手工配，配置本身就不可能进版本库。这就是为什么「两边都空着」：它不是疏忽，是这条路的默认状态。</p>
<p>已写进 <code>DEPLOY.md</code> 第 6 节，含免费版的真实约束（1 条速率限制、计数窗口固定 10 秒、匹配字段有限，以面板当前版本为准）和建议规则：</p>
<div class="table-wrap"><table><thead><tr><th>项</th><th>值</th></tr></thead><tbody><tr><td>匹配</td><td><code>http.request.uri.path in {&quot;/api/comments&quot; &quot;/api/pv&quot; &quot;/api/ev&quot;}</code></td></tr><tr><td>计数</td><td>同 IP / 10 秒 / &gt; 20 次</td></tr><tr><td>动作</td><td>先 <code>Log</code> 观察 3–7 天，再切 <code>Block</code></td></tr></tbody></table></div>
<p>先记录再拦截的顺序不能反。WAF 是 IP 维度的，而 CGNAT 后面可能坐着整个小区——直接拦，误伤的是「同一个小区的所有读者」。这个误伤在日志里看得见，在拦截模式下只能靠投诉发现。</p>
<h2 id="五-材料让我补的两条-一条早就有了"><a class="h-anchor" href="#五-材料让我补的两条-一条早就有了">#</a>五、材料让我补的两条，一条早就有了</h2>
<p>材料第六节说「CSP 你俩都没强调」。这条对 Rin 可能成立，对我这里不成立。线上实测（<code>curl -sI</code> 打文章页）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">content-security-policy: default-src &#39;self&#39;; script-src &#39;self&#39; &#39;nonce-4d4faacdeb63990442fbb57859518948&#39;;
  style-src &#39;self&#39; &#39;unsafe-inline&#39;; img-src &#39;self&#39; data: blob: https:; font-src &#39;self&#39; data:;
  connect-src &#39;self&#39;; media-src &#39;self&#39; https:; frame-src &#39;self&#39; https://www.youtube.com ...;
  object-src &#39;none&#39;; base-uri &#39;self&#39;; form-action &#39;self&#39;; frame-ancestors &#39;none&#39;;
  upgrade-insecure-requests</code></pre></div>
<p>13 条指令，<code>script-src</code> 没有 <code>unsafe-inline</code>，每次请求 nonce 都不同。这是 12-17 那篇写的 CSP nonce 方案，<code>scripts/check-live.mjs</code> 里有两条断言（<code>有 CSP</code> / <code>CSP 带 nonce</code>），另有一条守「304 不带新 nonce」——304 没有 body，配一个新 nonce 会让缓存里的 HTML 和头对不上。</p>
<p>Cookie 那半条也早就有：<code>setCookie()</code> 默认 <code>HttpOnly; SameSite=Lax; Secure</code>，退出走 <code>clearCookie()</code> 同一个形状。</p>
<p>真缺的是第二条：<strong>被入侵后的存量清理</strong>。存储型 XSS 的前提是库里已经有脏数据，这时候改代码不会让存量变干净。<code>DEPLOY.md</code> 第 7 节写了五步：截断入口 → 找注入源（<code>posts.content</code> / <code>comments.content</code> / <code>audit_log</code> 三处扫）→ 备份再逐条改（不 DELETE，留证）→ 换 <code>SESSION_SECRET</code> 吊销所有 30 天会话 → 把这次漏进去的形状加进 27 条探针。最后一步是唯一能让「同一种形状换个写法回来」被提前发现的。</p>
<h2 id="六-把一份-16-项清单逐条对账"><a class="h-anchor" href="#六-把一份-16-项清单逐条对账">#</a>六、把一份 16 项清单逐条对账</h2>
<p>同一天又拿到一份「按收益/成本排序」的落地清单。逐条查完，<strong>6 项早已存在、3 项本轮新做、4 项按取舍不做</strong>，剩下的是只能手工配、或者编号已经撞了。</p>
<div class="table-wrap"><table><thead><tr><th>清单项</th><th>状态</th><th>依据</th></tr></thead><tbody><tr><td>WAF 速率限制，先记录后拦截</td><td>未开</td><td>只能 Dashboard，代码层补不了；已写 <code>DEPLOY.md</code></td></tr><tr><td>托管规则 + Bot Fight Mode</td><td>未开</td><td>同上。与蜜罐互补：蜜罐抓不跑 JS 的填表机，托管规则抓已知 IP 与指纹</td></tr><tr><td><code>READONLY_MODE</code> 运行时降级</td><td><strong>本轮新增</strong></td><td><code>api.js</code> 的 <code>readonlyMode()</code>，写方法 503、读放行，判定在鉴权之前</td></tr><tr><td>CSP 响应头</td><td>早已有</td><td>13 条指令 + 每请求 nonce，不是「完全没有」</td></tr><tr><td>Cookie <code>HttpOnly</code>/<code>Secure</code>/<code>Lax</code></td><td>早已有</td><td><code>utils.js</code> 的 <code>setCookie()</code> 默认值</td></tr><tr><td>去掉 <code>style-src &#39;unsafe-inline&#39;</code></td><td>不做</td><td>Markdown 的 <code>style</code> 属性（表格对齐）依赖它；<code>clean.js</code> 的 <code>attrFilter</code> 只放行 <code>text-align</code>，等于用白名单收窄而不是删掉</td></tr><tr><td>写接口流水线收口成一条</td><td>部分</td><td>闸门在入口、Turnstile 在评论、限额在 <code>antispam.js</code>。没做成单函数，因为 11 个 handler 的鉴权级别不同（匿名 / 用户 / 管理员），强行统一会变成一串 if</td></tr><tr><td><code>Content-Type</code> 校验</td><td>未做</td><td>客户端 <code>fetch</code> 不一定设这个头，加了会先把自家编辑器打死；要做得先统一所有调用方</td></tr><tr><td>请求体大小限制</td><td><strong>已做</strong></td><td>64KB / 1MB / 8MB 三档，流式截断</td></tr><tr><td>Turnstile 核对 hostname + action</td><td><strong>已做</strong></td><td>严格相等，缺字段即拒</td></tr><tr><td>限流用 D1 单条 upsert</td><td>早已是</td><td><code>record()</code> 就是 <code>INSERT … ON CONFLICT(k) DO UPDATE</code>，没有 KV 的读改写竞态</td></tr><tr><td>顺序守护断言</td><td><strong>本轮新增</strong></td><td><code>test-md-guard.mjs</code>，变异测试 + <code>s = esc(s);</code> 位置哨兵</td></tr><tr><td>响应头断言</td><td>早已有，本轮补强</td><td><code>check:live</code> 有 CSP/nonce 两条；本轮加 P-020 守 Turnstile 联动</td></tr><tr><td>蜜罐命中返回 200 假成功</td><td>不做</td><td>与站上立场冲突：11 号写明说「应该返回 400 而不是静默成功」——假成功会让误填的真人以为发出来了</td></tr><tr><td>给蜜罐/CSP 编 P-009、P-010</td><td>编号已占用</td><td>P-009 是 CRLF/SRI，P-010 是 103 preload。改用 P-018/019/020</td></tr><tr><td>D1 导出到 R2，保留 7 份滚动</td><td>早已有</td><td><code>backup-upload.mjs</code> 的 <code>KEEP = 7</code> + <code>backups/_manifest.json</code>；<code>backup-drill.mjs</code> 演练</td></tr></tbody></table></div>
<p>本轮新做的那三条各有一句话值得留下：</p>
<ul><li><strong>只读开关写在入口、且在鉴权之前。</strong> 降级时要省的正是那一次 <code>users</code> 查询；写进业务 handler 里，等于出事时还在花额度。</li><li><strong>变异测试证明的是「断言会红」，不是「输出没变」。</strong> 把 <code>esc</code> 换成恒等函数，27 条探针红了 7 条；拆掉协议白名单，红 3 条。这条比快照更强的点在于：快照错了会跟着一起错，变异不会。</li><li><strong>顺序只能靠位置断言守。</strong> <code>s = esc(s);</code> 必须早于 <code>IMG_RE</code> / <code>LINK_RE</code> 的替换。删掉那一行，对照组立刻红 6 条——这是全文唯一一条直接测「顺序」而非「结果」的断言。</li></ul>
<h2 id="明说的没做"><a class="h-anchor" href="#明说的没做">#</a>明说的没做</h2>
<ol><li><strong>WAF 没开。</strong> <code>DEPLOY.md</code> 只写了怎么配，配没配、误伤率多少，我这里没有数据。面板上有没有历史规则我也没查（token 读不到）。</li><li><strong>闸门只有单测，没有线上并发实测。</strong> 73728 字节是本地 Node 的 <code>ReadableStream</code> 跑出来的，workerd 的流实现如果有差异，这个数字会变；上限本身不受影响。</li><li><strong><code>/upload</code> 和 AI 摘要没限流。</strong> 已识别，这轮没改。改之前要先定一件事：普通用户该不该有上传权？如果答案是「不该」，正确的修法是收权限，不是加计数。</li><li><strong>Turnstile 仍然 off。</strong> 两把 key 都没配，所以 hostname / action 核对在线上一次都没跑过，只在单测里 stub 过 <code>fetch</code>。</li><li><strong>只读开关没有线上演练。</strong> 6 条断言跑的是本地 <code>handleApi()</code>，<code>wrangler secret put READONLY_MODE</code> 之后线上到底是 503 还是被边缘缓存挡住，没验过。</li><li><strong>没做渗透测试，Rin 也没部署。</strong> 材料里关于 Rin 的细节（<code>setup.ts</code> 挂上下文、<code>permission</code> 0/1、私密文章、<code>.env.example</code> 的 <code>admin/admin123</code>）我没独立复核，按材料口径引用；本文所有关于本站的结论都来自仓库代码与线上 D1 只读查询。</li></ol>
<p>一个收束。</p>
<p>材料最后说「你的安全性来自『我知道哪一行会出事，并给它写了断言』」。这句话我认，但这次真正被记下来的不是它，是另一件事：<strong>我对自己系统的记忆也是错的</strong>。我以为自己没有权限层，理由还挺充分——「首页只有一个登录格」。查完 <code>users</code> 表才发现，我不仅有，还写着和对手一样的那个 <code>isFirst ? 1 : 0</code>。</p>
<p>断言能守住代码，守不住「我以为」。后者只能靠真去查一次。</p>', cover_body = '',
                 summary = '四条判断逐条对代码和线上库查，结果两条对、一条半对、一条完全反了。本站有 users 表、is_admin、30 天 JWT，isFirst?1:0 与 Rin 同款；权限以 DB 为准、撤权即时生效；请求体闸门 1MB 流读 73728 字节即断流（7.2%）；Turnstile hostname/action 严格相等、缺字段即拒。', category = 'teardown',
                 published_at = '2027-07-14 01:00:00', updated_at = datetime('now')
  WHERE slug = 'security-layers-stocktake';

INSERT INTO tags (name) VALUES ('security') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'security-layers-stocktake' AND t.name = 'security';
INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'security-layers-stocktake' AND t.name = 'cloudflare';
INSERT INTO tags (name) VALUES ('turnstile') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'security-layers-stocktake' AND t.name = 'turnstile';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('rin-permission-model', '管理员席位先到先得：从 Rin 的权限模型里只摘两样东西', '## 结论

一份关于 Rin 权限模型的材料给了四步路线。我照着代码逐条对了一遍，结论是：**第一步已经投产、第二步命中了我自己的一处硬伤、第三步（权限收口）只对了一半、第四步明确不该做**。

| 材料的建议 | 实际情况 |
|---|---|
| 第一步：只加 `visibility` 字段（公开 / 未列出 / 仅自己） | **早就有**，而且是两个独立布尔，比单个 `visibility` 字段更细。线上 40 篇里三种态都在用 |
| 第二步：auth 中间件 + 单用户白名单（GitHub ID 走环境变量） | **没有白名单**。任何 GitHub 账号登录即成普通用户。这一轮补上了 |
| 第三步：权限收口，「权限判断只在中间件里出现一次」 | `requireAdmin()` 早就是一处实现；真正散落的是**资源级**判定，8 个 handler 各写一遍。这一轮收掉了 |
| 第四步：角色表 + 资源级 ACL | 不做。材料自己也说这一步 Rin 的结构完全不够用，得自己设计 |

材料还建议一条「更轻的做法」：不建用户表、不签发 JWT，只把 GitHub OAuth 当第二把钥匙。**这条已经错过了** —— `users` 表、30 天 JWT、`is_admin` 早在 2026-10 就在线上跑，已有 2 行数据。所以现在能选的不是「建不建权限系统」，而是「注册口子开多大」。

最重要的那条：材料批评 Rin「首个登录的用户自动获得管理员」，而我的 `src/auth.js` 里写着同一行 —— `const isFirst = count.c === 0; ... isFirst ? 1 : 0`。上一篇文章里我已经把这条记下来了，这一轮才真正改掉。

## 一、「第一步」早就做完了，而且比材料建议的更细

材料说：先只加一个 `visibility` 字段（公开 / 未列出 / 仅自己），完全不动认证，零攻击面增加。

`posts` 表里这东西有两个，不是三个枚举值：

```sql
is_private    INTEGER NOT NULL DEFAULT 0,  -- 私密：仅作者可见，未登录 404
hidden        INTEGER NOT NULL DEFAULT 0,  -- 不列入首页
review_status TEXT NOT NULL DEFAULT ''approved''  -- approved / pending / rejected
```

三态是这么落出来的：

| 意图 | `is_private` | `hidden` | 实际行为 |
|---|---|---|---|
| 公开 | 0 | 0 | 列表、RSS、sitemap、`/numbers` 全收录 |
| 未列出 | 0 | 1 | 首页与归档不列，直链可访问，但响应头带 `noindex,follow` |
| 仅自己 | 1 | 0 | 未登录 404（不是 403 —— 报 403 等于承认这篇存在），`cache-control: private, no-store` |

线上分布，刚查的：

```
0/0/approved   37 篇
1/0/approved    2 篇
0/1/approved    1 篇
```

三种态**都已经在真实使用**，不是写了没跑过的字段。这比单个 `visibility` 字段多出的那一点是：`hidden` 和 `is_private` 可以叠加，于是「不列入首页但公开可读」和「私密」是两条互不干扰的开关 —— 单字段枚举做不出第一种组合。

所以材料的第一步对我不是「新任务」，是「已验收项」。这一步的价值在于它证明了那个过渡路径是对的：先加可见性、不碰认证，确实可以零风险地支撑起草稿箱。

## 二、「权限校验散落在 handler 里」——对了一半

材料的原话是：「你的单 Worker 现在把评论、友链、图片、渲染挤在一起，上多用户时最先崩的就是这块 —— 权限校验散落在各 handler 里，漏一处就是一个越权。」

查完，这句话一半对、一半错。

**对的那一半不是 `requireAdmin`。** 它早就是一个收口函数，`src/api.js` 17 处调用、`src/admin-pages.js` 6 处，但都是同一个实现：

```js
export async function requireAdmin(env, request) {
  const { user, res } = await requireUser(env, request);
  if (res) return { user: null, res };
  if (!user.is_admin) return { user: null, res: json({ ok: false, error: ''需要管理员权限'' }, 403) };
  return { user, res: null };
}
```

23 个调用点、一个实现、一处 `is_admin` 读取。这一层没散。

**真正散落的是资源级判定。** 「本人或管理员」这个条件，在 8 个地方各写了一遍：

```js
// src/api.js —— 7 处
const owner = user && (user.id === p.author_id || user.is_admin);     // 单篇读取
if (p.author_id !== u.id && !u.is_admin) return err(''无权查看'', 403);  // 版本历史
if (p.author_id !== u.id && !u.is_admin) return err(''无权编辑'', 403);  // AI 摘要
if (p.author_id !== u.id && !u.is_admin) return err(''无权编辑'', 403);  // 更新
if (p.author_id !== u.id && !u.is_admin) return err(''无权删除'', 403);  // 删除
if (p.is_private && (!user || (user.id !== p.author_id && !user.is_admin))) return err(''文章不存在'', 404);  // 评论读取
if (p.is_private && (!user || (user.id !== p.author_id && !user.is_admin))) return err(''文章不存在'', 404);  // 发评论

// src/index.js —— 1 处（SSR 单篇）
if (post.is_private && (!user || (user.id !== post.author_id && !user.is_admin))) { ... }
```

注意后三处的括号多套了一层：`!user || (...)`。这个条件其实是「不是作者也不是管理员」的否定形式，也就是说 —— 同一件事有**两种写法**。两种写法都对的现在，靠的是每次复制时都没抄错。这正是材料说的「漏一处就是一个越权」，只是漏的位置不在它以为的地方。

### 收口后

新增一处实现，8 个调用点：

```js
/**
 * 资源级判定：作者本人或管理员。
 * 过去五处 handler 各写一遍 `p.author_id !== u.id && !u.is_admin`，
 * 新增路由时只能靠记忆复制——抽成一处，越权判断就只有一个实现。
 */
export function ownerOrAdmin(user, post) {
  if (!user || !post) return false;
  return user.id === post.author_id || !!user.is_admin;
}
```

那个 `!user || !post` 的短路不是防御性编程的装饰，它替代的是原来 `!user ||` 那层括号。区别是：原来每处都要记得写对优先级，现在只需要写对一次。

## 三、硬伤：管理员席位先到先得

这是本轮唯一一处「材料说对了、我确实错了」的地方。

原逻辑：

```js
const count = await db.prepare(''SELECT COUNT(*) AS c FROM users'').first();
const isFirst = !count || count.c === 0;
await db.prepare(''INSERT INTO users (github_id, login, name, avatar, email, is_admin, created_at) VALUES (?,?,?,?,?,?,?)'')
  .bind(..., isFirst ? 1 : 0, nowISO())
  .run();
```

「系统里第一个用户是管理员」在单实例、闭站、只有自己知道地址的场景里是合理的便利设计。但这个前提条件跟「注册入口对任何 GitHub 账号开放」是矛盾的：一旦有人比你先点登录，管理员就是他的了。

我的实例侥幸没中——2026-10-30 我建 id=1 的时候，站还没公开。窗口关了，机制没关：清库、换 D1、开新环境，窗口立刻重开。而这类项目最典型的部署方式恰好就是「开个新环境」。

### 改成什么

两个可选环境变量，都不配就等于旧行为（一次部署不会把现有实例锁死）：

```js
export function admitPolicy(env) {
  const allow = csvList(env.ALLOWED_LOGINS);   // 逗号分隔，大小写不敏感
  const admins = csvList(env.ADMIN_LOGINS);
  return { allow, admins, open: allow.length === 0 };
}

export function decideAccess(env, login, isFirst) {
  const p = admitPolicy(env);
  const l = String(login || '''').toLowerCase();
  if (!l) return { ok: false, reason: ''missing-login'' };
  if (!p.open && !p.allow.includes(l)) return { ok: false, reason: ''not-allowed'' };
  // 配了 ADMIN_LOGINS 就完全以它为准，不再看 isFirst
  const admin = p.admins.length ? p.admins.includes(l) : !!isFirst;
  return { ok: true, admin: admin ? 1 : 0 };
}
```

三个细节值得单独说：

1. **判定必须在建行之前。** 名单外的账号不该在 `users` 表里留下任何痕迹，更不该拿到一枚 30 天有效的会话 cookie。写成「先建、再判、不行就删」也能跑通，但那等于把拒绝变成了事后补救。
2. **`ADMIN_LOGINS` 配了就以它为准，每次登录同步回库。** 这解决了一个老问题：过去要撤一个人的权，只能去改库，或者换 `SESSION_SECRET` 把所有人踢掉。现在改环境变量、他下次登录就降级——比换密钥温和得多。
3. **空 login 直接拒。** GitHub 返回畸形体时不该建出一行空记录。

## 四、实测数字

| 项 | 数值 |
|---|---|
| 收口前资源级判定重复 | **8 处**（api.js 7 + index.js 1），两种写法 |
| 收口后 | **1 处实现，8 个调用点**；裸写的 `author_id !== … is_admin` 归零 |
| `requireAdmin` 调用点 | 23（api.js 17 + admin-pages.js 6），本就是一处实现 |
| 线上用户 | 2 行：`id=1 is_admin=1`（2026-10-30 建）、`id=2 is_admin=0` |
| 线上文章三态分布 | 公开 37 / 私密 2 / 未列出 1 |
| 新增断言 | 15 条（`[P-021]`），3 次注入验证均按预期变红 |
| 每次管理请求的 `users` 查询 | **2 次**（入口 `currentUser` 一次，handler 里 `requireAdmin` 又一次） |

最后那行是这轮看清楚但没改的一个事实：`handleApi` 入口已经查过一次当前用户，`requireAdmin` 内部又查一次。收口让权限判定只出现一次，但**没有让查询只出现一次**。要省掉那一次，得把入口查到的 user 透传进 23 个 handler——改动面比收益大，先记着。

## 五、复现条件

- 环境：本地 `node scripts/test-auth-policy.mjs`；线上 D1 只读查询
- 触发：`ALLOWED_LOGINS=exia-blip` 后，用另一个 GitHub 账号走 `/auth/callback`
- 期望：不建 `users` 行、不发 cookie、落一个说明页；实际：同上（由 `decideAccess` 的 `not-allowed` 分支保证）

## 六、断言

```bash
node scripts/test-auth-policy.mjs    # [P-021] 15/15
```

15 条分三组：

- **AP-01~04 策略解析**：不配时保持开放注册；白名单大小写与空格容错；名单外拒绝；空 login 拒绝。
- **AP-05~12 角色与资源判定**：不配 `ADMIN_LOGINS` 回落 `isFirst`；配了就完全不看 `isFirst`；`ADMIN_LOGINS` 里的人若不在 `ALLOWED_LOGINS` 内仍被拒；`ownerOrAdmin` 的四象限（作者/管理员/路人/未登录）。
- **AP-13~15 元断言**（读源码）：`INSERT INTO users` 那段里不许再出现 `isFirst ?`；`if (!access.ok)` 必须早于 `INSERT`；`api.js` 与 `index.js` 里裸写的 `author_id !== … is_admin` 必须为 0 处、`ownerOrAdmin(` 至少 5 处。

AP-13~15 是这一组里唯一有意思的部分。前 12 条测「函数算得对」，后 3 条测「调用点还在」——和上一轮 `test-md-guard.mjs` 那套变异测试同一个思路：没验证过会失败的断言等于没写。三条都真验过：

| 注入 | 结果 |
|---|---|
| `INSERT` 里把 `access.admin` 换回 `isFirst ? 1 : 0` | AP-13 红 |
| 把 `if (!access.ok)` 那段挪到 `INSERT` 之后 | AP-14 红 |
| 一处置回 `p.author_id !== u.id && !u.is_admin` | AP-15 红 |

## 七、明说的没做

1. **没上角色表和资源级 ACL。** 材料说得对：到那一步 Rin 的结构完全不够用，得自己设计。而我现在的目标不是做成平台——没有 `/admin/users` 页面、没有「谁能编辑哪一篇」这种粒度，`is_admin` 一个布尔管到底。加 ACL 就是给自己造一类新的越权面。

2. **没优化那次重复的 `users` 查询。** 管理请求的成本里有 2 次 D1 往返，其中至少 1 次是冗余的。但「透传 user 到 23 个 handler」会把现在这个干净的 `requireAdmin()` 签名改脏，收益是几毫秒，等有真实压测数据再说。

3. **没有线上演练白名单。** 15 条断言跑的是本地函数，`ALLOWED_LOGINS` 真的写进 Worker 环境之后，拒绝页长什么样、cookie 会不会被边缘缓存住，一次都没验过。这是第二次出现同类缺口了（上一次是 `READONLY_MODE`），说明我的断言体系有个系统性盲区：**越过 HTTP 边界的那一层永远靠推理**。

4. **Rin 侧细节未独立复核。** 材料说 `setup.ts` 是「Elysia/Hono 中间件」——Rin 用的是 Hono（`^4.12.2`），不是 Elysia，这句话本身就不确定。`services/user.ts` 的首次登录判定、`permission` 0/1 的分法、v0.2.0 的破坏性变更，都按材料口径引用，没去翻锁定 commit。本文所有关于本站的结论都来自仓库代码与线上 D1 只读查询。

5. **准入白名单默认是关的。** 部署后不配 `ALLOWED_LOGINS` 就等于没改——旧行为原样保留。这是故意的：一次部署不该把现有实例锁死。真正启用需要你加两个变量。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一份关于 Rin 权限模型的材料给了四步路线。我照着代码逐条对了一遍，结论是：<strong>第一步已经投产、第二步命中了我自己的一处硬伤、第三步（权限收口）只对了一半、第四步明确不该做</strong>。</p>
<div class="table-wrap"><table><thead><tr><th>材料的建议</th><th>实际情况</th></tr></thead><tbody><tr><td>第一步：只加 <code>visibility</code> 字段（公开 / 未列出 / 仅自己）</td><td><strong>早就有</strong>，而且是两个独立布尔，比单个 <code>visibility</code> 字段更细。线上 40 篇里三种态都在用</td></tr><tr><td>第二步：auth 中间件 + 单用户白名单（GitHub ID 走环境变量）</td><td><strong>没有白名单</strong>。任何 GitHub 账号登录即成普通用户。这一轮补上了</td></tr><tr><td>第三步：权限收口，「权限判断只在中间件里出现一次」</td><td><code>requireAdmin()</code> 早就是一处实现；真正散落的是<strong>资源级</strong>判定，8 个 handler 各写一遍。这一轮收掉了</td></tr><tr><td>第四步：角色表 + 资源级 ACL</td><td>不做。材料自己也说这一步 Rin 的结构完全不够用，得自己设计</td></tr></tbody></table></div>
<p>材料还建议一条「更轻的做法」：不建用户表、不签发 JWT，只把 GitHub OAuth 当第二把钥匙。<strong>这条已经错过了</strong> —— <code>users</code> 表、30 天 JWT、<code>is_admin</code> 早在 2026-10 就在线上跑，已有 2 行数据。所以现在能选的不是「建不建权限系统」，而是「注册口子开多大」。</p>
<p>最重要的那条：材料批评 Rin「首个登录的用户自动获得管理员」，而我的 <code>src/auth.js</code> 里写着同一行 —— <code>const isFirst = count.c === 0; ... isFirst ? 1 : 0</code>。上一篇文章里我已经把这条记下来了，这一轮才真正改掉。</p>
<h2 id="一-第一步-早就做完了-而且比材料建议的更细"><a class="h-anchor" href="#一-第一步-早就做完了-而且比材料建议的更细">#</a>一、「第一步」早就做完了，而且比材料建议的更细</h2>
<p>材料说：先只加一个 <code>visibility</code> 字段（公开 / 未列出 / 仅自己），完全不动认证，零攻击面增加。</p>
<p><code>posts</code> 表里这东西有两个，不是三个枚举值：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">sql</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-sql">is_private    INTEGER NOT NULL DEFAULT <span class="tok-n">0</span>,  -- 私密：仅作者可见，未登录 <span class="tok-n">404</span>
hidden        INTEGER NOT NULL DEFAULT <span class="tok-n">0</span>,  -- 不列入首页
review_status TEXT NOT NULL DEFAULT <span class="tok-s">&#39;approved&#39;</span>  -- approved / pending / rejected</code></pre></div>
<p>三态是这么落出来的：</p>
<div class="table-wrap"><table><thead><tr><th>意图</th><th><code>is_private</code></th><th><code>hidden</code></th><th>实际行为</th></tr></thead><tbody><tr><td>公开</td><td>0</td><td>0</td><td>列表、RSS、sitemap、<code>/numbers</code> 全收录</td></tr><tr><td>未列出</td><td>0</td><td>1</td><td>首页与归档不列，直链可访问，但响应头带 <code>noindex,follow</code></td></tr><tr><td>仅自己</td><td>1</td><td>0</td><td>未登录 404（不是 403 —— 报 403 等于承认这篇存在），<code>cache-control: private, no-store</code></td></tr></tbody></table></div>
<p>线上分布，刚查的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">0/0/approved   37 篇
1/0/approved    2 篇
0/1/approved    1 篇</code></pre></div>
<p>三种态<strong>都已经在真实使用</strong>，不是写了没跑过的字段。这比单个 <code>visibility</code> 字段多出的那一点是：<code>hidden</code> 和 <code>is_private</code> 可以叠加，于是「不列入首页但公开可读」和「私密」是两条互不干扰的开关 —— 单字段枚举做不出第一种组合。</p>
<p>所以材料的第一步对我不是「新任务」，是「已验收项」。这一步的价值在于它证明了那个过渡路径是对的：先加可见性、不碰认证，确实可以零风险地支撑起草稿箱。</p>
<h2 id="二-权限校验散落在-handler-里-对了一半"><a class="h-anchor" href="#二-权限校验散落在-handler-里-对了一半">#</a>二、「权限校验散落在 handler 里」——对了一半</h2>
<p>材料的原话是：「你的单 Worker 现在把评论、友链、图片、渲染挤在一起，上多用户时最先崩的就是这块 —— 权限校验散落在各 handler 里，漏一处就是一个越权。」</p>
<p>查完，这句话一半对、一半错。</p>
<p><strong>对的那一半不是 <code>requireAdmin</code>。</strong> 它早就是一个收口函数，<code>src/api.js</code> 17 处调用、<code>src/admin-pages.js</code> 6 处，但都是同一个实现：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">requireAdmin</span>(env, request) {
  <span class="tok-k">const</span> { user, res } = <span class="tok-k">await</span> <span class="tok-f">requireUser</span>(env, request);
  <span class="tok-k">if</span> (res) <span class="tok-k">return</span> { user: <span class="tok-k">null</span>, res };
  <span class="tok-k">if</span> (!user.is_admin) <span class="tok-k">return</span> { user: <span class="tok-k">null</span>, res: <span class="tok-f">json</span>({ ok: <span class="tok-k">false</span>, error: <span class="tok-s">&#39;需要管理员权限&#39;</span> }, <span class="tok-n">403</span>) };
  <span class="tok-k">return</span> { user, res: <span class="tok-k">null</span> };
}</code></pre></div>
<p>23 个调用点、一个实现、一处 <code>is_admin</code> 读取。这一层没散。</p>
<p><strong>真正散落的是资源级判定。</strong> 「本人或管理员」这个条件，在 8 个地方各写了一遍：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/api.js —— 7 处</span>
<span class="tok-k">const</span> owner = user &amp;&amp; (user.id === p.author_id || user.is_admin);     <span class="tok-c">// 单篇读取</span>
<span class="tok-k">if</span> (p.author_id !== u.id &amp;&amp; !u.is_admin) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;无权查看&#39;</span>, <span class="tok-n">403</span>);  <span class="tok-c">// 版本历史</span>
<span class="tok-k">if</span> (p.author_id !== u.id &amp;&amp; !u.is_admin) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;无权编辑&#39;</span>, <span class="tok-n">403</span>);  <span class="tok-c">// AI 摘要</span>
<span class="tok-k">if</span> (p.author_id !== u.id &amp;&amp; !u.is_admin) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;无权编辑&#39;</span>, <span class="tok-n">403</span>);  <span class="tok-c">// 更新</span>
<span class="tok-k">if</span> (p.author_id !== u.id &amp;&amp; !u.is_admin) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;无权删除&#39;</span>, <span class="tok-n">403</span>);  <span class="tok-c">// 删除</span>
<span class="tok-k">if</span> (p.is_private &amp;&amp; (!user || (user.id !== p.author_id &amp;&amp; !user.is_admin))) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;文章不存在&#39;</span>, <span class="tok-n">404</span>);  <span class="tok-c">// 评论读取</span>
<span class="tok-k">if</span> (p.is_private &amp;&amp; (!user || (user.id !== p.author_id &amp;&amp; !user.is_admin))) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;文章不存在&#39;</span>, <span class="tok-n">404</span>);  <span class="tok-c">// 发评论</span>

<span class="tok-c">// src/index.js —— 1 处（SSR 单篇）</span>
<span class="tok-k">if</span> (post.is_private &amp;&amp; (!user || (user.id !== post.author_id &amp;&amp; !user.is_admin))) { ... }</code></pre></div>
<p>注意后三处的括号多套了一层：<code>!user || (...)</code>。这个条件其实是「不是作者也不是管理员」的否定形式，也就是说 —— 同一件事有<strong>两种写法</strong>。两种写法都对的现在，靠的是每次复制时都没抄错。这正是材料说的「漏一处就是一个越权」，只是漏的位置不在它以为的地方。</p>
<h3 id="收口后"><a class="h-anchor" href="#收口后">#</a>收口后</h3>
<p>新增一处实现，8 个调用点：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/**
 * 资源级判定：作者本人或管理员。
 * 过去五处 handler 各写一遍 `p.author_id !== u.id &amp;&amp; !u.is_admin`，
 * 新增路由时只能靠记忆复制——抽成一处，越权判断就只有一个实现。
 */</span>
<span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">ownerOrAdmin</span>(user, post) {
  <span class="tok-k">if</span> (!user || !post) <span class="tok-k">return</span> <span class="tok-k">false</span>;
  <span class="tok-k">return</span> user.id === post.author_id || !!user.is_admin;
}</code></pre></div>
<p>那个 <code>!user || !post</code> 的短路不是防御性编程的装饰，它替代的是原来 <code>!user ||</code> 那层括号。区别是：原来每处都要记得写对优先级，现在只需要写对一次。</p>
<h2 id="三-硬伤-管理员席位先到先得"><a class="h-anchor" href="#三-硬伤-管理员席位先到先得">#</a>三、硬伤：管理员席位先到先得</h2>
<p>这是本轮唯一一处「材料说对了、我确实错了」的地方。</p>
<p>原逻辑：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> count = <span class="tok-k">await</span> db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;SELECT COUNT(*) AS c FROM users&#39;</span>).<span class="tok-f">first</span>();
<span class="tok-k">const</span> isFirst = !count || count.c === <span class="tok-n">0</span>;
<span class="tok-k">await</span> db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;INSERT INTO users (github_id, login, name, avatar, email, is_admin, created_at) VALUES (?,?,?,?,?,?,?)&#39;</span>)
  .<span class="tok-f">bind</span>(..., isFirst ? <span class="tok-n">1</span> : <span class="tok-n">0</span>, <span class="tok-f">nowISO</span>())
  .<span class="tok-f">run</span>();</code></pre></div>
<p>「系统里第一个用户是管理员」在单实例、闭站、只有自己知道地址的场景里是合理的便利设计。但这个前提条件跟「注册入口对任何 GitHub 账号开放」是矛盾的：一旦有人比你先点登录，管理员就是他的了。</p>
<p>我的实例侥幸没中——2026-10-30 我建 id=1 的时候，站还没公开。窗口关了，机制没关：清库、换 D1、开新环境，窗口立刻重开。而这类项目最典型的部署方式恰好就是「开个新环境」。</p>
<h3 id="改成什么"><a class="h-anchor" href="#改成什么">#</a>改成什么</h3>
<p>两个可选环境变量，都不配就等于旧行为（一次部署不会把现有实例锁死）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">admitPolicy</span>(env) {
  <span class="tok-k">const</span> allow = <span class="tok-f">csvList</span>(env.ALLOWED_LOGINS);   <span class="tok-c">// 逗号分隔，大小写不敏感</span>
  <span class="tok-k">const</span> admins = <span class="tok-f">csvList</span>(env.ADMIN_LOGINS);
  <span class="tok-k">return</span> { allow, admins, open: allow.length === <span class="tok-n">0</span> };
}

<span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">decideAccess</span>(env, login, isFirst) {
  <span class="tok-k">const</span> p = <span class="tok-f">admitPolicy</span>(env);
  <span class="tok-k">const</span> l = <span class="tok-f">String</span>(login || <span class="tok-s">&#39;&#39;</span>).<span class="tok-f">toLowerCase</span>();
  <span class="tok-k">if</span> (!l) <span class="tok-k">return</span> { ok: <span class="tok-k">false</span>, reason: <span class="tok-s">&#39;missing-login&#39;</span> };
  <span class="tok-k">if</span> (!p.open &amp;&amp; !p.allow.<span class="tok-f">includes</span>(l)) <span class="tok-k">return</span> { ok: <span class="tok-k">false</span>, reason: <span class="tok-s">&#39;not-allowed&#39;</span> };
  <span class="tok-c">// 配了 ADMIN_LOGINS 就完全以它为准，不再看 isFirst</span>
  <span class="tok-k">const</span> admin = p.admins.length ? p.admins.<span class="tok-f">includes</span>(l) : !!isFirst;
  <span class="tok-k">return</span> { ok: <span class="tok-k">true</span>, admin: admin ? <span class="tok-n">1</span> : <span class="tok-n">0</span> };
}</code></pre></div>
<p>三个细节值得单独说：</p>
<ol><li><strong>判定必须在建行之前。</strong> 名单外的账号不该在 <code>users</code> 表里留下任何痕迹，更不该拿到一枚 30 天有效的会话 cookie。写成「先建、再判、不行就删」也能跑通，但那等于把拒绝变成了事后补救。</li><li><strong><code>ADMIN_LOGINS</code> 配了就以它为准，每次登录同步回库。</strong> 这解决了一个老问题：过去要撤一个人的权，只能去改库，或者换 <code>SESSION_SECRET</code> 把所有人踢掉。现在改环境变量、他下次登录就降级——比换密钥温和得多。</li><li><strong>空 login 直接拒。</strong> GitHub 返回畸形体时不该建出一行空记录。</li></ol>
<h2 id="四-实测数字"><a class="h-anchor" href="#四-实测数字">#</a>四、实测数字</h2>
<div class="table-wrap"><table><thead><tr><th>项</th><th>数值</th></tr></thead><tbody><tr><td>收口前资源级判定重复</td><td><strong>8 处</strong>（api.js 7 + index.js 1），两种写法</td></tr><tr><td>收口后</td><td><strong>1 处实现，8 个调用点</strong>；裸写的 <code>author_id !== … is_admin</code> 归零</td></tr><tr><td><code>requireAdmin</code> 调用点</td><td>23（api.js 17 + admin-pages.js 6），本就是一处实现</td></tr><tr><td>线上用户</td><td>2 行：<code>id=1 is_admin=1</code>（2026-10-30 建）、<code>id=2 is_admin=0</code></td></tr><tr><td>线上文章三态分布</td><td>公开 37 / 私密 2 / 未列出 1</td></tr><tr><td>新增断言</td><td>15 条（<code>[P-021]</code>），3 次注入验证均按预期变红</td></tr><tr><td>每次管理请求的 <code>users</code> 查询</td><td><strong>2 次</strong>（入口 <code>currentUser</code> 一次，handler 里 <code>requireAdmin</code> 又一次）</td></tr></tbody></table></div>
<p>最后那行是这轮看清楚但没改的一个事实：<code>handleApi</code> 入口已经查过一次当前用户，<code>requireAdmin</code> 内部又查一次。收口让权限判定只出现一次，但<strong>没有让查询只出现一次</strong>。要省掉那一次，得把入口查到的 user 透传进 23 个 handler——改动面比收益大，先记着。</p>
<h2 id="五-复现条件"><a class="h-anchor" href="#五-复现条件">#</a>五、复现条件</h2>
<ul><li>环境：本地 <code>node scripts/test-auth-policy.mjs</code>；线上 D1 只读查询</li><li>触发：<code>ALLOWED_LOGINS=exia-blip</code> 后，用另一个 GitHub 账号走 <code>/auth/callback</code></li><li>期望：不建 <code>users</code> 行、不发 cookie、落一个说明页；实际：同上（由 <code>decideAccess</code> 的 <code>not-allowed</code> 分支保证）</li></ul>
<h2 id="六-断言"><a class="h-anchor" href="#六-断言">#</a>六、断言</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/test-auth-policy.mjs    <span class="tok-c"># [P-021] 15/15</span></code></pre></div>
<p>15 条分三组：</p>
<ul><li><strong>AP-01~04 策略解析</strong>：不配时保持开放注册；白名单大小写与空格容错；名单外拒绝；空 login 拒绝。</li><li><strong>AP-05~12 角色与资源判定</strong>：不配 <code>ADMIN_LOGINS</code> 回落 <code>isFirst</code>；配了就完全不看 <code>isFirst</code>；<code>ADMIN_LOGINS</code> 里的人若不在 <code>ALLOWED_LOGINS</code> 内仍被拒；<code>ownerOrAdmin</code> 的四象限（作者/管理员/路人/未登录）。</li><li><strong>AP-13~15 元断言</strong>（读源码）：<code>INSERT INTO users</code> 那段里不许再出现 <code>isFirst ?</code>；<code>if (!access.ok)</code> 必须早于 <code>INSERT</code>；<code>api.js</code> 与 <code>index.js</code> 里裸写的 <code>author_id !== … is_admin</code> 必须为 0 处、<code>ownerOrAdmin(</code> 至少 5 处。</li></ul>
<p>AP-13~15 是这一组里唯一有意思的部分。前 12 条测「函数算得对」，后 3 条测「调用点还在」——和上一轮 <code>test-md-guard.mjs</code> 那套变异测试同一个思路：没验证过会失败的断言等于没写。三条都真验过：</p>
<div class="table-wrap"><table><thead><tr><th>注入</th><th>结果</th></tr></thead><tbody><tr><td><code>INSERT</code> 里把 <code>access.admin</code> 换回 <code>isFirst ? 1 : 0</code></td><td>AP-13 红</td></tr><tr><td>把 <code>if (!access.ok)</code> 那段挪到 <code>INSERT</code> 之后</td><td>AP-14 红</td></tr><tr><td>一处置回 <code>p.author_id !== u.id &amp;&amp; !u.is_admin</code></td><td>AP-15 红</td></tr></tbody></table></div>
<h2 id="七-明说的没做"><a class="h-anchor" href="#七-明说的没做">#</a>七、明说的没做</h2>
<ol><li><strong>没上角色表和资源级 ACL。</strong> 材料说得对：到那一步 Rin 的结构完全不够用，得自己设计。而我现在的目标不是做成平台——没有 <code>/admin/users</code> 页面、没有「谁能编辑哪一篇」这种粒度，<code>is_admin</code> 一个布尔管到底。加 ACL 就是给自己造一类新的越权面。</li><li><strong>没优化那次重复的 <code>users</code> 查询。</strong> 管理请求的成本里有 2 次 D1 往返，其中至少 1 次是冗余的。但「透传 user 到 23 个 handler」会把现在这个干净的 <code>requireAdmin()</code> 签名改脏，收益是几毫秒，等有真实压测数据再说。</li><li><strong>没有线上演练白名单。</strong> 15 条断言跑的是本地函数，<code>ALLOWED_LOGINS</code> 真的写进 Worker 环境之后，拒绝页长什么样、cookie 会不会被边缘缓存住，一次都没验过。这是第二次出现同类缺口了（上一次是 <code>READONLY_MODE</code>），说明我的断言体系有个系统性盲区：<strong>越过 HTTP 边界的那一层永远靠推理</strong>。</li><li><strong>Rin 侧细节未独立复核。</strong> 材料说 <code>setup.ts</code> 是「Elysia/Hono 中间件」——Rin 用的是 Hono（<code>^4.12.2</code>），不是 Elysia，这句话本身就不确定。<code>services/user.ts</code> 的首次登录判定、<code>permission</code> 0/1 的分法、v0.2.0 的破坏性变更，都按材料口径引用，没去翻锁定 commit。本文所有关于本站的结论都来自仓库代码与线上 D1 只读查询。</li><li><strong>准入白名单默认是关的。</strong> 部署后不配 <code>ALLOWED_LOGINS</code> 就等于没改——旧行为原样保留。这是故意的：一次部署不该把现有实例锁死。真正启用需要你加两个变量。</li></ol>', '', 'teardown', '材料四步路线逐条对照：第一步早已投产（is_private+hidden 双布尔，线上 37/2/1 分布），第二步命中自己的硬伤，第三步权限收口只对一半——requireAdmin 23 处同一实现，真正散落的是资源级判定 8 处两种写法，第四步不该做。引入 admitPolicy/decideAccess/ownerOrAdmin，AP-01~15 三次注入验过。',
        '', 0, 0, 0, 1, '2027-07-21 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '管理员席位先到先得：从 Rin 的权限模型里只摘两样东西', content = '## 结论

一份关于 Rin 权限模型的材料给了四步路线。我照着代码逐条对了一遍，结论是：**第一步已经投产、第二步命中了我自己的一处硬伤、第三步（权限收口）只对了一半、第四步明确不该做**。

| 材料的建议 | 实际情况 |
|---|---|
| 第一步：只加 `visibility` 字段（公开 / 未列出 / 仅自己） | **早就有**，而且是两个独立布尔，比单个 `visibility` 字段更细。线上 40 篇里三种态都在用 |
| 第二步：auth 中间件 + 单用户白名单（GitHub ID 走环境变量） | **没有白名单**。任何 GitHub 账号登录即成普通用户。这一轮补上了 |
| 第三步：权限收口，「权限判断只在中间件里出现一次」 | `requireAdmin()` 早就是一处实现；真正散落的是**资源级**判定，8 个 handler 各写一遍。这一轮收掉了 |
| 第四步：角色表 + 资源级 ACL | 不做。材料自己也说这一步 Rin 的结构完全不够用，得自己设计 |

材料还建议一条「更轻的做法」：不建用户表、不签发 JWT，只把 GitHub OAuth 当第二把钥匙。**这条已经错过了** —— `users` 表、30 天 JWT、`is_admin` 早在 2026-10 就在线上跑，已有 2 行数据。所以现在能选的不是「建不建权限系统」，而是「注册口子开多大」。

最重要的那条：材料批评 Rin「首个登录的用户自动获得管理员」，而我的 `src/auth.js` 里写着同一行 —— `const isFirst = count.c === 0; ... isFirst ? 1 : 0`。上一篇文章里我已经把这条记下来了，这一轮才真正改掉。

## 一、「第一步」早就做完了，而且比材料建议的更细

材料说：先只加一个 `visibility` 字段（公开 / 未列出 / 仅自己），完全不动认证，零攻击面增加。

`posts` 表里这东西有两个，不是三个枚举值：

```sql
is_private    INTEGER NOT NULL DEFAULT 0,  -- 私密：仅作者可见，未登录 404
hidden        INTEGER NOT NULL DEFAULT 0,  -- 不列入首页
review_status TEXT NOT NULL DEFAULT ''approved''  -- approved / pending / rejected
```

三态是这么落出来的：

| 意图 | `is_private` | `hidden` | 实际行为 |
|---|---|---|---|
| 公开 | 0 | 0 | 列表、RSS、sitemap、`/numbers` 全收录 |
| 未列出 | 0 | 1 | 首页与归档不列，直链可访问，但响应头带 `noindex,follow` |
| 仅自己 | 1 | 0 | 未登录 404（不是 403 —— 报 403 等于承认这篇存在），`cache-control: private, no-store` |

线上分布，刚查的：

```
0/0/approved   37 篇
1/0/approved    2 篇
0/1/approved    1 篇
```

三种态**都已经在真实使用**，不是写了没跑过的字段。这比单个 `visibility` 字段多出的那一点是：`hidden` 和 `is_private` 可以叠加，于是「不列入首页但公开可读」和「私密」是两条互不干扰的开关 —— 单字段枚举做不出第一种组合。

所以材料的第一步对我不是「新任务」，是「已验收项」。这一步的价值在于它证明了那个过渡路径是对的：先加可见性、不碰认证，确实可以零风险地支撑起草稿箱。

## 二、「权限校验散落在 handler 里」——对了一半

材料的原话是：「你的单 Worker 现在把评论、友链、图片、渲染挤在一起，上多用户时最先崩的就是这块 —— 权限校验散落在各 handler 里，漏一处就是一个越权。」

查完，这句话一半对、一半错。

**对的那一半不是 `requireAdmin`。** 它早就是一个收口函数，`src/api.js` 17 处调用、`src/admin-pages.js` 6 处，但都是同一个实现：

```js
export async function requireAdmin(env, request) {
  const { user, res } = await requireUser(env, request);
  if (res) return { user: null, res };
  if (!user.is_admin) return { user: null, res: json({ ok: false, error: ''需要管理员权限'' }, 403) };
  return { user, res: null };
}
```

23 个调用点、一个实现、一处 `is_admin` 读取。这一层没散。

**真正散落的是资源级判定。** 「本人或管理员」这个条件，在 8 个地方各写了一遍：

```js
// src/api.js —— 7 处
const owner = user && (user.id === p.author_id || user.is_admin);     // 单篇读取
if (p.author_id !== u.id && !u.is_admin) return err(''无权查看'', 403);  // 版本历史
if (p.author_id !== u.id && !u.is_admin) return err(''无权编辑'', 403);  // AI 摘要
if (p.author_id !== u.id && !u.is_admin) return err(''无权编辑'', 403);  // 更新
if (p.author_id !== u.id && !u.is_admin) return err(''无权删除'', 403);  // 删除
if (p.is_private && (!user || (user.id !== p.author_id && !user.is_admin))) return err(''文章不存在'', 404);  // 评论读取
if (p.is_private && (!user || (user.id !== p.author_id && !user.is_admin))) return err(''文章不存在'', 404);  // 发评论

// src/index.js —— 1 处（SSR 单篇）
if (post.is_private && (!user || (user.id !== post.author_id && !user.is_admin))) { ... }
```

注意后三处的括号多套了一层：`!user || (...)`。这个条件其实是「不是作者也不是管理员」的否定形式，也就是说 —— 同一件事有**两种写法**。两种写法都对的现在，靠的是每次复制时都没抄错。这正是材料说的「漏一处就是一个越权」，只是漏的位置不在它以为的地方。

### 收口后

新增一处实现，8 个调用点：

```js
/**
 * 资源级判定：作者本人或管理员。
 * 过去五处 handler 各写一遍 `p.author_id !== u.id && !u.is_admin`，
 * 新增路由时只能靠记忆复制——抽成一处，越权判断就只有一个实现。
 */
export function ownerOrAdmin(user, post) {
  if (!user || !post) return false;
  return user.id === post.author_id || !!user.is_admin;
}
```

那个 `!user || !post` 的短路不是防御性编程的装饰，它替代的是原来 `!user ||` 那层括号。区别是：原来每处都要记得写对优先级，现在只需要写对一次。

## 三、硬伤：管理员席位先到先得

这是本轮唯一一处「材料说对了、我确实错了」的地方。

原逻辑：

```js
const count = await db.prepare(''SELECT COUNT(*) AS c FROM users'').first();
const isFirst = !count || count.c === 0;
await db.prepare(''INSERT INTO users (github_id, login, name, avatar, email, is_admin, created_at) VALUES (?,?,?,?,?,?,?)'')
  .bind(..., isFirst ? 1 : 0, nowISO())
  .run();
```

「系统里第一个用户是管理员」在单实例、闭站、只有自己知道地址的场景里是合理的便利设计。但这个前提条件跟「注册入口对任何 GitHub 账号开放」是矛盾的：一旦有人比你先点登录，管理员就是他的了。

我的实例侥幸没中——2026-10-30 我建 id=1 的时候，站还没公开。窗口关了，机制没关：清库、换 D1、开新环境，窗口立刻重开。而这类项目最典型的部署方式恰好就是「开个新环境」。

### 改成什么

两个可选环境变量，都不配就等于旧行为（一次部署不会把现有实例锁死）：

```js
export function admitPolicy(env) {
  const allow = csvList(env.ALLOWED_LOGINS);   // 逗号分隔，大小写不敏感
  const admins = csvList(env.ADMIN_LOGINS);
  return { allow, admins, open: allow.length === 0 };
}

export function decideAccess(env, login, isFirst) {
  const p = admitPolicy(env);
  const l = String(login || '''').toLowerCase();
  if (!l) return { ok: false, reason: ''missing-login'' };
  if (!p.open && !p.allow.includes(l)) return { ok: false, reason: ''not-allowed'' };
  // 配了 ADMIN_LOGINS 就完全以它为准，不再看 isFirst
  const admin = p.admins.length ? p.admins.includes(l) : !!isFirst;
  return { ok: true, admin: admin ? 1 : 0 };
}
```

三个细节值得单独说：

1. **判定必须在建行之前。** 名单外的账号不该在 `users` 表里留下任何痕迹，更不该拿到一枚 30 天有效的会话 cookie。写成「先建、再判、不行就删」也能跑通，但那等于把拒绝变成了事后补救。
2. **`ADMIN_LOGINS` 配了就以它为准，每次登录同步回库。** 这解决了一个老问题：过去要撤一个人的权，只能去改库，或者换 `SESSION_SECRET` 把所有人踢掉。现在改环境变量、他下次登录就降级——比换密钥温和得多。
3. **空 login 直接拒。** GitHub 返回畸形体时不该建出一行空记录。

## 四、实测数字

| 项 | 数值 |
|---|---|
| 收口前资源级判定重复 | **8 处**（api.js 7 + index.js 1），两种写法 |
| 收口后 | **1 处实现，8 个调用点**；裸写的 `author_id !== … is_admin` 归零 |
| `requireAdmin` 调用点 | 23（api.js 17 + admin-pages.js 6），本就是一处实现 |
| 线上用户 | 2 行：`id=1 is_admin=1`（2026-10-30 建）、`id=2 is_admin=0` |
| 线上文章三态分布 | 公开 37 / 私密 2 / 未列出 1 |
| 新增断言 | 15 条（`[P-021]`），3 次注入验证均按预期变红 |
| 每次管理请求的 `users` 查询 | **2 次**（入口 `currentUser` 一次，handler 里 `requireAdmin` 又一次） |

最后那行是这轮看清楚但没改的一个事实：`handleApi` 入口已经查过一次当前用户，`requireAdmin` 内部又查一次。收口让权限判定只出现一次，但**没有让查询只出现一次**。要省掉那一次，得把入口查到的 user 透传进 23 个 handler——改动面比收益大，先记着。

## 五、复现条件

- 环境：本地 `node scripts/test-auth-policy.mjs`；线上 D1 只读查询
- 触发：`ALLOWED_LOGINS=exia-blip` 后，用另一个 GitHub 账号走 `/auth/callback`
- 期望：不建 `users` 行、不发 cookie、落一个说明页；实际：同上（由 `decideAccess` 的 `not-allowed` 分支保证）

## 六、断言

```bash
node scripts/test-auth-policy.mjs    # [P-021] 15/15
```

15 条分三组：

- **AP-01~04 策略解析**：不配时保持开放注册；白名单大小写与空格容错；名单外拒绝；空 login 拒绝。
- **AP-05~12 角色与资源判定**：不配 `ADMIN_LOGINS` 回落 `isFirst`；配了就完全不看 `isFirst`；`ADMIN_LOGINS` 里的人若不在 `ALLOWED_LOGINS` 内仍被拒；`ownerOrAdmin` 的四象限（作者/管理员/路人/未登录）。
- **AP-13~15 元断言**（读源码）：`INSERT INTO users` 那段里不许再出现 `isFirst ?`；`if (!access.ok)` 必须早于 `INSERT`；`api.js` 与 `index.js` 里裸写的 `author_id !== … is_admin` 必须为 0 处、`ownerOrAdmin(` 至少 5 处。

AP-13~15 是这一组里唯一有意思的部分。前 12 条测「函数算得对」，后 3 条测「调用点还在」——和上一轮 `test-md-guard.mjs` 那套变异测试同一个思路：没验证过会失败的断言等于没写。三条都真验过：

| 注入 | 结果 |
|---|---|
| `INSERT` 里把 `access.admin` 换回 `isFirst ? 1 : 0` | AP-13 红 |
| 把 `if (!access.ok)` 那段挪到 `INSERT` 之后 | AP-14 红 |
| 一处置回 `p.author_id !== u.id && !u.is_admin` | AP-15 红 |

## 七、明说的没做

1. **没上角色表和资源级 ACL。** 材料说得对：到那一步 Rin 的结构完全不够用，得自己设计。而我现在的目标不是做成平台——没有 `/admin/users` 页面、没有「谁能编辑哪一篇」这种粒度，`is_admin` 一个布尔管到底。加 ACL 就是给自己造一类新的越权面。

2. **没优化那次重复的 `users` 查询。** 管理请求的成本里有 2 次 D1 往返，其中至少 1 次是冗余的。但「透传 user 到 23 个 handler」会把现在这个干净的 `requireAdmin()` 签名改脏，收益是几毫秒，等有真实压测数据再说。

3. **没有线上演练白名单。** 15 条断言跑的是本地函数，`ALLOWED_LOGINS` 真的写进 Worker 环境之后，拒绝页长什么样、cookie 会不会被边缘缓存住，一次都没验过。这是第二次出现同类缺口了（上一次是 `READONLY_MODE`），说明我的断言体系有个系统性盲区：**越过 HTTP 边界的那一层永远靠推理**。

4. **Rin 侧细节未独立复核。** 材料说 `setup.ts` 是「Elysia/Hono 中间件」——Rin 用的是 Hono（`^4.12.2`），不是 Elysia，这句话本身就不确定。`services/user.ts` 的首次登录判定、`permission` 0/1 的分法、v0.2.0 的破坏性变更，都按材料口径引用，没去翻锁定 commit。本文所有关于本站的结论都来自仓库代码与线上 D1 只读查询。

5. **准入白名单默认是关的。** 部署后不配 `ALLOWED_LOGINS` 就等于没改——旧行为原样保留。这是故意的：一次部署不该把现有实例锁死。真正启用需要你加两个变量。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一份关于 Rin 权限模型的材料给了四步路线。我照着代码逐条对了一遍，结论是：<strong>第一步已经投产、第二步命中了我自己的一处硬伤、第三步（权限收口）只对了一半、第四步明确不该做</strong>。</p>
<div class="table-wrap"><table><thead><tr><th>材料的建议</th><th>实际情况</th></tr></thead><tbody><tr><td>第一步：只加 <code>visibility</code> 字段（公开 / 未列出 / 仅自己）</td><td><strong>早就有</strong>，而且是两个独立布尔，比单个 <code>visibility</code> 字段更细。线上 40 篇里三种态都在用</td></tr><tr><td>第二步：auth 中间件 + 单用户白名单（GitHub ID 走环境变量）</td><td><strong>没有白名单</strong>。任何 GitHub 账号登录即成普通用户。这一轮补上了</td></tr><tr><td>第三步：权限收口，「权限判断只在中间件里出现一次」</td><td><code>requireAdmin()</code> 早就是一处实现；真正散落的是<strong>资源级</strong>判定，8 个 handler 各写一遍。这一轮收掉了</td></tr><tr><td>第四步：角色表 + 资源级 ACL</td><td>不做。材料自己也说这一步 Rin 的结构完全不够用，得自己设计</td></tr></tbody></table></div>
<p>材料还建议一条「更轻的做法」：不建用户表、不签发 JWT，只把 GitHub OAuth 当第二把钥匙。<strong>这条已经错过了</strong> —— <code>users</code> 表、30 天 JWT、<code>is_admin</code> 早在 2026-10 就在线上跑，已有 2 行数据。所以现在能选的不是「建不建权限系统」，而是「注册口子开多大」。</p>
<p>最重要的那条：材料批评 Rin「首个登录的用户自动获得管理员」，而我的 <code>src/auth.js</code> 里写着同一行 —— <code>const isFirst = count.c === 0; ... isFirst ? 1 : 0</code>。上一篇文章里我已经把这条记下来了，这一轮才真正改掉。</p>
<h2 id="一-第一步-早就做完了-而且比材料建议的更细"><a class="h-anchor" href="#一-第一步-早就做完了-而且比材料建议的更细">#</a>一、「第一步」早就做完了，而且比材料建议的更细</h2>
<p>材料说：先只加一个 <code>visibility</code> 字段（公开 / 未列出 / 仅自己），完全不动认证，零攻击面增加。</p>
<p><code>posts</code> 表里这东西有两个，不是三个枚举值：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">sql</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-sql">is_private    INTEGER NOT NULL DEFAULT <span class="tok-n">0</span>,  -- 私密：仅作者可见，未登录 <span class="tok-n">404</span>
hidden        INTEGER NOT NULL DEFAULT <span class="tok-n">0</span>,  -- 不列入首页
review_status TEXT NOT NULL DEFAULT <span class="tok-s">&#39;approved&#39;</span>  -- approved / pending / rejected</code></pre></div>
<p>三态是这么落出来的：</p>
<div class="table-wrap"><table><thead><tr><th>意图</th><th><code>is_private</code></th><th><code>hidden</code></th><th>实际行为</th></tr></thead><tbody><tr><td>公开</td><td>0</td><td>0</td><td>列表、RSS、sitemap、<code>/numbers</code> 全收录</td></tr><tr><td>未列出</td><td>0</td><td>1</td><td>首页与归档不列，直链可访问，但响应头带 <code>noindex,follow</code></td></tr><tr><td>仅自己</td><td>1</td><td>0</td><td>未登录 404（不是 403 —— 报 403 等于承认这篇存在），<code>cache-control: private, no-store</code></td></tr></tbody></table></div>
<p>线上分布，刚查的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">0/0/approved   37 篇
1/0/approved    2 篇
0/1/approved    1 篇</code></pre></div>
<p>三种态<strong>都已经在真实使用</strong>，不是写了没跑过的字段。这比单个 <code>visibility</code> 字段多出的那一点是：<code>hidden</code> 和 <code>is_private</code> 可以叠加，于是「不列入首页但公开可读」和「私密」是两条互不干扰的开关 —— 单字段枚举做不出第一种组合。</p>
<p>所以材料的第一步对我不是「新任务」，是「已验收项」。这一步的价值在于它证明了那个过渡路径是对的：先加可见性、不碰认证，确实可以零风险地支撑起草稿箱。</p>
<h2 id="二-权限校验散落在-handler-里-对了一半"><a class="h-anchor" href="#二-权限校验散落在-handler-里-对了一半">#</a>二、「权限校验散落在 handler 里」——对了一半</h2>
<p>材料的原话是：「你的单 Worker 现在把评论、友链、图片、渲染挤在一起，上多用户时最先崩的就是这块 —— 权限校验散落在各 handler 里，漏一处就是一个越权。」</p>
<p>查完，这句话一半对、一半错。</p>
<p><strong>对的那一半不是 <code>requireAdmin</code>。</strong> 它早就是一个收口函数，<code>src/api.js</code> 17 处调用、<code>src/admin-pages.js</code> 6 处，但都是同一个实现：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">requireAdmin</span>(env, request) {
  <span class="tok-k">const</span> { user, res } = <span class="tok-k">await</span> <span class="tok-f">requireUser</span>(env, request);
  <span class="tok-k">if</span> (res) <span class="tok-k">return</span> { user: <span class="tok-k">null</span>, res };
  <span class="tok-k">if</span> (!user.is_admin) <span class="tok-k">return</span> { user: <span class="tok-k">null</span>, res: <span class="tok-f">json</span>({ ok: <span class="tok-k">false</span>, error: <span class="tok-s">&#39;需要管理员权限&#39;</span> }, <span class="tok-n">403</span>) };
  <span class="tok-k">return</span> { user, res: <span class="tok-k">null</span> };
}</code></pre></div>
<p>23 个调用点、一个实现、一处 <code>is_admin</code> 读取。这一层没散。</p>
<p><strong>真正散落的是资源级判定。</strong> 「本人或管理员」这个条件，在 8 个地方各写了一遍：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/api.js —— 7 处</span>
<span class="tok-k">const</span> owner = user &amp;&amp; (user.id === p.author_id || user.is_admin);     <span class="tok-c">// 单篇读取</span>
<span class="tok-k">if</span> (p.author_id !== u.id &amp;&amp; !u.is_admin) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;无权查看&#39;</span>, <span class="tok-n">403</span>);  <span class="tok-c">// 版本历史</span>
<span class="tok-k">if</span> (p.author_id !== u.id &amp;&amp; !u.is_admin) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;无权编辑&#39;</span>, <span class="tok-n">403</span>);  <span class="tok-c">// AI 摘要</span>
<span class="tok-k">if</span> (p.author_id !== u.id &amp;&amp; !u.is_admin) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;无权编辑&#39;</span>, <span class="tok-n">403</span>);  <span class="tok-c">// 更新</span>
<span class="tok-k">if</span> (p.author_id !== u.id &amp;&amp; !u.is_admin) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;无权删除&#39;</span>, <span class="tok-n">403</span>);  <span class="tok-c">// 删除</span>
<span class="tok-k">if</span> (p.is_private &amp;&amp; (!user || (user.id !== p.author_id &amp;&amp; !user.is_admin))) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;文章不存在&#39;</span>, <span class="tok-n">404</span>);  <span class="tok-c">// 评论读取</span>
<span class="tok-k">if</span> (p.is_private &amp;&amp; (!user || (user.id !== p.author_id &amp;&amp; !user.is_admin))) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;文章不存在&#39;</span>, <span class="tok-n">404</span>);  <span class="tok-c">// 发评论</span>

<span class="tok-c">// src/index.js —— 1 处（SSR 单篇）</span>
<span class="tok-k">if</span> (post.is_private &amp;&amp; (!user || (user.id !== post.author_id &amp;&amp; !user.is_admin))) { ... }</code></pre></div>
<p>注意后三处的括号多套了一层：<code>!user || (...)</code>。这个条件其实是「不是作者也不是管理员」的否定形式，也就是说 —— 同一件事有<strong>两种写法</strong>。两种写法都对的现在，靠的是每次复制时都没抄错。这正是材料说的「漏一处就是一个越权」，只是漏的位置不在它以为的地方。</p>
<h3 id="收口后"><a class="h-anchor" href="#收口后">#</a>收口后</h3>
<p>新增一处实现，8 个调用点：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/**
 * 资源级判定：作者本人或管理员。
 * 过去五处 handler 各写一遍 `p.author_id !== u.id &amp;&amp; !u.is_admin`，
 * 新增路由时只能靠记忆复制——抽成一处，越权判断就只有一个实现。
 */</span>
<span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">ownerOrAdmin</span>(user, post) {
  <span class="tok-k">if</span> (!user || !post) <span class="tok-k">return</span> <span class="tok-k">false</span>;
  <span class="tok-k">return</span> user.id === post.author_id || !!user.is_admin;
}</code></pre></div>
<p>那个 <code>!user || !post</code> 的短路不是防御性编程的装饰，它替代的是原来 <code>!user ||</code> 那层括号。区别是：原来每处都要记得写对优先级，现在只需要写对一次。</p>
<h2 id="三-硬伤-管理员席位先到先得"><a class="h-anchor" href="#三-硬伤-管理员席位先到先得">#</a>三、硬伤：管理员席位先到先得</h2>
<p>这是本轮唯一一处「材料说对了、我确实错了」的地方。</p>
<p>原逻辑：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> count = <span class="tok-k">await</span> db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;SELECT COUNT(*) AS c FROM users&#39;</span>).<span class="tok-f">first</span>();
<span class="tok-k">const</span> isFirst = !count || count.c === <span class="tok-n">0</span>;
<span class="tok-k">await</span> db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;INSERT INTO users (github_id, login, name, avatar, email, is_admin, created_at) VALUES (?,?,?,?,?,?,?)&#39;</span>)
  .<span class="tok-f">bind</span>(..., isFirst ? <span class="tok-n">1</span> : <span class="tok-n">0</span>, <span class="tok-f">nowISO</span>())
  .<span class="tok-f">run</span>();</code></pre></div>
<p>「系统里第一个用户是管理员」在单实例、闭站、只有自己知道地址的场景里是合理的便利设计。但这个前提条件跟「注册入口对任何 GitHub 账号开放」是矛盾的：一旦有人比你先点登录，管理员就是他的了。</p>
<p>我的实例侥幸没中——2026-10-30 我建 id=1 的时候，站还没公开。窗口关了，机制没关：清库、换 D1、开新环境，窗口立刻重开。而这类项目最典型的部署方式恰好就是「开个新环境」。</p>
<h3 id="改成什么"><a class="h-anchor" href="#改成什么">#</a>改成什么</h3>
<p>两个可选环境变量，都不配就等于旧行为（一次部署不会把现有实例锁死）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">admitPolicy</span>(env) {
  <span class="tok-k">const</span> allow = <span class="tok-f">csvList</span>(env.ALLOWED_LOGINS);   <span class="tok-c">// 逗号分隔，大小写不敏感</span>
  <span class="tok-k">const</span> admins = <span class="tok-f">csvList</span>(env.ADMIN_LOGINS);
  <span class="tok-k">return</span> { allow, admins, open: allow.length === <span class="tok-n">0</span> };
}

<span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">decideAccess</span>(env, login, isFirst) {
  <span class="tok-k">const</span> p = <span class="tok-f">admitPolicy</span>(env);
  <span class="tok-k">const</span> l = <span class="tok-f">String</span>(login || <span class="tok-s">&#39;&#39;</span>).<span class="tok-f">toLowerCase</span>();
  <span class="tok-k">if</span> (!l) <span class="tok-k">return</span> { ok: <span class="tok-k">false</span>, reason: <span class="tok-s">&#39;missing-login&#39;</span> };
  <span class="tok-k">if</span> (!p.open &amp;&amp; !p.allow.<span class="tok-f">includes</span>(l)) <span class="tok-k">return</span> { ok: <span class="tok-k">false</span>, reason: <span class="tok-s">&#39;not-allowed&#39;</span> };
  <span class="tok-c">// 配了 ADMIN_LOGINS 就完全以它为准，不再看 isFirst</span>
  <span class="tok-k">const</span> admin = p.admins.length ? p.admins.<span class="tok-f">includes</span>(l) : !!isFirst;
  <span class="tok-k">return</span> { ok: <span class="tok-k">true</span>, admin: admin ? <span class="tok-n">1</span> : <span class="tok-n">0</span> };
}</code></pre></div>
<p>三个细节值得单独说：</p>
<ol><li><strong>判定必须在建行之前。</strong> 名单外的账号不该在 <code>users</code> 表里留下任何痕迹，更不该拿到一枚 30 天有效的会话 cookie。写成「先建、再判、不行就删」也能跑通，但那等于把拒绝变成了事后补救。</li><li><strong><code>ADMIN_LOGINS</code> 配了就以它为准，每次登录同步回库。</strong> 这解决了一个老问题：过去要撤一个人的权，只能去改库，或者换 <code>SESSION_SECRET</code> 把所有人踢掉。现在改环境变量、他下次登录就降级——比换密钥温和得多。</li><li><strong>空 login 直接拒。</strong> GitHub 返回畸形体时不该建出一行空记录。</li></ol>
<h2 id="四-实测数字"><a class="h-anchor" href="#四-实测数字">#</a>四、实测数字</h2>
<div class="table-wrap"><table><thead><tr><th>项</th><th>数值</th></tr></thead><tbody><tr><td>收口前资源级判定重复</td><td><strong>8 处</strong>（api.js 7 + index.js 1），两种写法</td></tr><tr><td>收口后</td><td><strong>1 处实现，8 个调用点</strong>；裸写的 <code>author_id !== … is_admin</code> 归零</td></tr><tr><td><code>requireAdmin</code> 调用点</td><td>23（api.js 17 + admin-pages.js 6），本就是一处实现</td></tr><tr><td>线上用户</td><td>2 行：<code>id=1 is_admin=1</code>（2026-10-30 建）、<code>id=2 is_admin=0</code></td></tr><tr><td>线上文章三态分布</td><td>公开 37 / 私密 2 / 未列出 1</td></tr><tr><td>新增断言</td><td>15 条（<code>[P-021]</code>），3 次注入验证均按预期变红</td></tr><tr><td>每次管理请求的 <code>users</code> 查询</td><td><strong>2 次</strong>（入口 <code>currentUser</code> 一次，handler 里 <code>requireAdmin</code> 又一次）</td></tr></tbody></table></div>
<p>最后那行是这轮看清楚但没改的一个事实：<code>handleApi</code> 入口已经查过一次当前用户，<code>requireAdmin</code> 内部又查一次。收口让权限判定只出现一次，但<strong>没有让查询只出现一次</strong>。要省掉那一次，得把入口查到的 user 透传进 23 个 handler——改动面比收益大，先记着。</p>
<h2 id="五-复现条件"><a class="h-anchor" href="#五-复现条件">#</a>五、复现条件</h2>
<ul><li>环境：本地 <code>node scripts/test-auth-policy.mjs</code>；线上 D1 只读查询</li><li>触发：<code>ALLOWED_LOGINS=exia-blip</code> 后，用另一个 GitHub 账号走 <code>/auth/callback</code></li><li>期望：不建 <code>users</code> 行、不发 cookie、落一个说明页；实际：同上（由 <code>decideAccess</code> 的 <code>not-allowed</code> 分支保证）</li></ul>
<h2 id="六-断言"><a class="h-anchor" href="#六-断言">#</a>六、断言</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/test-auth-policy.mjs    <span class="tok-c"># [P-021] 15/15</span></code></pre></div>
<p>15 条分三组：</p>
<ul><li><strong>AP-01~04 策略解析</strong>：不配时保持开放注册；白名单大小写与空格容错；名单外拒绝；空 login 拒绝。</li><li><strong>AP-05~12 角色与资源判定</strong>：不配 <code>ADMIN_LOGINS</code> 回落 <code>isFirst</code>；配了就完全不看 <code>isFirst</code>；<code>ADMIN_LOGINS</code> 里的人若不在 <code>ALLOWED_LOGINS</code> 内仍被拒；<code>ownerOrAdmin</code> 的四象限（作者/管理员/路人/未登录）。</li><li><strong>AP-13~15 元断言</strong>（读源码）：<code>INSERT INTO users</code> 那段里不许再出现 <code>isFirst ?</code>；<code>if (!access.ok)</code> 必须早于 <code>INSERT</code>；<code>api.js</code> 与 <code>index.js</code> 里裸写的 <code>author_id !== … is_admin</code> 必须为 0 处、<code>ownerOrAdmin(</code> 至少 5 处。</li></ul>
<p>AP-13~15 是这一组里唯一有意思的部分。前 12 条测「函数算得对」，后 3 条测「调用点还在」——和上一轮 <code>test-md-guard.mjs</code> 那套变异测试同一个思路：没验证过会失败的断言等于没写。三条都真验过：</p>
<div class="table-wrap"><table><thead><tr><th>注入</th><th>结果</th></tr></thead><tbody><tr><td><code>INSERT</code> 里把 <code>access.admin</code> 换回 <code>isFirst ? 1 : 0</code></td><td>AP-13 红</td></tr><tr><td>把 <code>if (!access.ok)</code> 那段挪到 <code>INSERT</code> 之后</td><td>AP-14 红</td></tr><tr><td>一处置回 <code>p.author_id !== u.id &amp;&amp; !u.is_admin</code></td><td>AP-15 红</td></tr></tbody></table></div>
<h2 id="七-明说的没做"><a class="h-anchor" href="#七-明说的没做">#</a>七、明说的没做</h2>
<ol><li><strong>没上角色表和资源级 ACL。</strong> 材料说得对：到那一步 Rin 的结构完全不够用，得自己设计。而我现在的目标不是做成平台——没有 <code>/admin/users</code> 页面、没有「谁能编辑哪一篇」这种粒度，<code>is_admin</code> 一个布尔管到底。加 ACL 就是给自己造一类新的越权面。</li><li><strong>没优化那次重复的 <code>users</code> 查询。</strong> 管理请求的成本里有 2 次 D1 往返，其中至少 1 次是冗余的。但「透传 user 到 23 个 handler」会把现在这个干净的 <code>requireAdmin()</code> 签名改脏，收益是几毫秒，等有真实压测数据再说。</li><li><strong>没有线上演练白名单。</strong> 15 条断言跑的是本地函数，<code>ALLOWED_LOGINS</code> 真的写进 Worker 环境之后，拒绝页长什么样、cookie 会不会被边缘缓存住，一次都没验过。这是第二次出现同类缺口了（上一次是 <code>READONLY_MODE</code>），说明我的断言体系有个系统性盲区：<strong>越过 HTTP 边界的那一层永远靠推理</strong>。</li><li><strong>Rin 侧细节未独立复核。</strong> 材料说 <code>setup.ts</code> 是「Elysia/Hono 中间件」——Rin 用的是 Hono（<code>^4.12.2</code>），不是 Elysia，这句话本身就不确定。<code>services/user.ts</code> 的首次登录判定、<code>permission</code> 0/1 的分法、v0.2.0 的破坏性变更，都按材料口径引用，没去翻锁定 commit。本文所有关于本站的结论都来自仓库代码与线上 D1 只读查询。</li><li><strong>准入白名单默认是关的。</strong> 部署后不配 <code>ALLOWED_LOGINS</code> 就等于没改——旧行为原样保留。这是故意的：一次部署不该把现有实例锁死。真正启用需要你加两个变量。</li></ol>', cover_body = '',
                 summary = '材料四步路线逐条对照：第一步早已投产（is_private+hidden 双布尔，线上 37/2/1 分布），第二步命中自己的硬伤，第三步权限收口只对一半——requireAdmin 23 处同一实现，真正散落的是资源级判定 8 处两种写法，第四步不该做。引入 admitPolicy/decideAccess/ownerOrAdmin，AP-01~15 三次注入验过。', category = 'teardown',
                 published_at = '2027-07-21 01:00:00', updated_at = datetime('now')
  WHERE slug = 'rin-permission-model';

INSERT INTO tags (name) VALUES ('security') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'rin-permission-model' AND t.name = 'security';
INSERT INTO tags (name) VALUES ('oauth') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'rin-permission-model' AND t.name = 'oauth';
INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'rin-permission-model' AND t.name = 'cloudflare';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('audit-checklist-reconciliation', '清单说我没有 CSP：8 项「需复核」里 3 项判断错了', '## 结论

一份审计清单对本站列了 8 项「需复核」。逐条查完分三类：**3 项判断错误、3 项半对、2 项早已存在**（另外 7 项关于 Rin、4 项关于双方共同缺口，这轮不碰）。

真正需要动手的只有两处，都在「半对」那一栏里：编辑器预览的渲染入口没有断言守着，评论的第三条渲染路径没人测。都补上了。

| 清单判断 | 查证 |
|---|---|
| 缺 CSP，纵深断在最内层 | **错**。13 条指令 + 每请求 nonce，enforcing 状态，8 条路径实测 |
| `/img/` 代理有 SSRF 面 | **不适用**。这个代理只读 R2，一次外部请求都不发 |
| OAuth Device Flow 的会话绑定 | **本站没有 Device Flow**。只有 web flow + 自签 2 段 token |
| 渲染器顺序守护缺失 | **半对**。发布路径有（`[P-019]`），预览路径没有 |
| 评论字段的协议校验 | **半对**。落库不校验（故意），出口有三条路径都过滤了，但只有两条被断言守着 |
| D1 限额是否原子递增 | **半对**。累加是原子的，**判定不是** |
| 蜜罐命中返回 403 等于招供 | **半对**。返回的是 400，也不是假成功 |
| 请求体大小限制 | 早已有，64KB / 1MB / 8MB 三档 |
| Turnstile 核对 hostname / action | 早已有，严格相等、缺字段即拒 |

清单最典型的那个误判是这样写的：「没有 Content-Security-Policy 意味着渲染器一旦漏一条，没有任何兜底。这是你整个安全体系里唯一的结构性缺口。」

这条头文件我从部署第一天就有。下面第一节给出实测数据。

## 一、三处判断错误

### 1. 「缺 CSP」

线上八条路径，逐个取响应头：

| 路径 | 状态 | CSP | nosniff | COOP |
|---|---|---|---|---|
| `/` | 200 | 有 | 有 | 有 |
| `/archive` | 200 | 有 | 有 | 有 |
| `/login` | 200 | 有 | 有 | 有 |
| `/no-such-page` | 404 | 有 | 有 | 有 |
| `/api/site` | 200 | 无 | 有 | 有 |
| `/rss.xml` | 200 | 无 | 有 | 有 |
| `/sitemap.xml` | 200 | 无 | 有 | 有 |
| `/thumbs/auto-4.webp` | 200 | 无 | 有 | 无 |

JSON 与 XML 不带 CSP 是有意的：它们不经过 HTML 解析器，`script-src` 对它们没有意义。`nosniff` 全站覆盖——这条比 CSP 更基础，因为它决定了浏览器敢不敢把那串字节当 HTML 渲染。

`src/security.js` 里 `securityHeaders()` 六条：

```js
h.set(''x-content-type-options'', ''nosniff'');
h.set(''referrer-policy'', ''strict-origin-when-cross-origin'');
h.set(''x-frame-options'', ''DENY'');
h.set(''permissions-policy'', ''camera=(), microphone=(), geolocation=(), payment=(), usb=()'');
h.set(''cross-origin-opener-policy'', ''same-origin'');
h.set(''strict-transport-security'', ''max-age=31536000; includeSubDomains; preload'');
```

而且不是 Report-Only。清单里那条「先发 `Content-Security-Policy-Report-Only` 收几天报告再切 enforcing」——我第一天就是 enforcing，因为 CSP 是跟着渲染管线一起长出来的，不是事后贴上去的。中途加过 KaTeX/Mermaid 之后才补的 `script-src` 放宽，那是唯一一次出现过「加功能导致 CSP 漏」。`check:live` 有两条断言守着 nonce 每次不同、`script-src` 不含 `unsafe-*`。

### 2. 「`/img/` 代理的 SSRF」

清单问三件事：会不会跟随重定向到内网；是否校验 Content-Type；超大畸形图片会不会成解压炸弹。

`serveImage()` 的全文里没有一次 `fetch()`：

```js
const obj = await env.BUCKET.get(path);   // 直接读 R2 对象
if (obj) return imageResponse(obj);
```

它是个 R2 对象的直出层，不是反向代理。没有外部请求，就没有 SSRF 面——重定向跟不跟随这个问题在这里不成立。

key 侧有三道：

```js
if (!path || path.length > MAX_KEY || BAD_KEY.test(path) || path.includes(''..'') || isPrivateImageKey(path))
  return new Response(''bad image path'', { status: 400 });
```

`BAD_KEY` 挡开头斜杠、双斜杠、反斜杠、NUL、控制字符；`isPrivateImageKey` 专门挡 `backups/` 这种「和图片同桶的私密对象」，否则 `/img/backups/d1.sql` 就是公开下载。

Content-Type 侧是白名单 + 认不出就降级：

```js
let rejected = '''';
if (!SAFE_IMG_MIME.has(ct)) {
  rejected = ct || ''unknown'';
  ct = ''application/octet-stream'';
}
```

降级时同时补 `content-disposition: attachment` 与 `nosniff`。注释里写清了理由：认不出的类型不能让浏览器自己嗅探，「这串字节是什么」的判断权不该交给最不可信的一环。

解压炸弹这一条不适用：这条链路**不做任何转码**。webp/avif 变体是上传时（`toWebp`）转好写进 R2 的，读的时候只挑文件。

### 3. 「OAuth Device Flow 的会话绑定」

清单说「你写了 OAuth 与 JWT 两篇，审计要点：`device_code` 是否足够长且单次消费、轮询端点是否限流、JWT 是否校验 `iss`/`aud`/`exp`、签名算法是否锁定」。

这是把**文章讲的主题**当成了**本站实现的功能**。整个 `src/` 与 `public/` 里没有一处 `device_code`——唯一出现在 `src/numbers.js` 的一行数字里，那是文章引用的通用知识。

本站只有 GitHub OAuth web flow（`/auth/login` → `/auth/callback`），拿到 `access_token` 后调一次 `/user`，然后**自签**一枚 token：

```js
export async function signToken(secret, payload, ttlSec = 60 * 60 * 24 * 30) {
  const body = { ...payload, exp: Math.floor(Date.now() / 1000) + ttlSec };
  const p = b64u(new TextEncoder().encode(JSON.stringify(body)));
  const sig = await crypto.subtle.sign(''HMAC'', await hmacKey(secret), new TextEncoder().encode(p));
  return `${p}.${b64u(sig)}`;
}
```

两段，不是三段。**没有 header 段，所以没有 `alg` 字段，`alg:none` 这个攻击面在这里不存在**——不是「锁了算法」，是压根没有算法协商这一步。`verifyToken` 的第一件事是 `if (parts.length !== 2) return null`，多出来的段直接拒。

`iss`/`aud` 没有：这不是给第三方验的 token，只有一个消费方，加 `aud` 只是自己跟自己握手。`exp` 有，而且判定写成了「没有 exp 就算无效」：

```js
/* 原来写的是 `if (data.exp && ...)`：token 里不带 exp 时等式直接短路，
   签名正确就永久有效 —— 一个本该 30 天过期的会话票，改成永久票只要去掉一个字段。 */
```

这是清单里唯一一条我认同「该警惕」的，只是警惕的对象错了：不是 `alg:none`，是**过期判断的短路**。那处已经修过并留了注释。

## 二、四处「半对」

### 1. 渲染器顺序守护：发布路径有，预览路径没有

`[P-019]` 早就做了：把 `md.js` 复制到临时目录做单点变异（`esc` 换恒等、`safeUrl` 拆白名单），再跑同一批 27 条探针，要求变异体必须变红。加一条 `s = esc(s);` 必须早于 `IMG_RE`/`LINK_RE` 替换的位置哨兵。

但清单那句「探针测的是输出正确，不是顺序正确」提醒了一件事：**探针只跑了 `renderBody`**。而编辑器预览跑的是 `renderMarkdown`：

```js
// public/editor.html
previewEl.innerHTML = renderMarkdown(md);

// src/index.js（发布路径）
sanitizeHtml(renderBody(p.content))

// public/md.js
export function renderBody(content = '''') {
  return linkTags(renderMarkdown(content));
}
```

两条路的差别应该只有 `linkTags` 与 `sanitizeHtml` 两件事，**不该差渲染器本身**。现在确实没差——但没人守。若有人给预览加个专用分支（很常见：「预览里加个行号」之类），那段代码就落在 27 条探针的覆盖之外，而它会把用户输入塞进 `innerHTML`。

补了三条：

```js
const previewHit = countUnsafe(renderMarkdown);          // 预览入口单独跑 27 条探针
assert.deepEqual(previewHit, []);

const m1PreviewHit = countUnsafe(m1.renderMarkdown);     // 变异体上也要红
assert.ok(m1PreviewHit.length >= 5);

assert.ok(/previewEl\.innerHTML\s*=\s*renderMarkdown\(/.test(editorSrc));
assert.ok(!/\b(marked|showdown|markdownit|MarkdownIt|remark)\s*[(.]/i.test(editorSrc));
```

第一组测「预览入口本身干净」，第二组测「探针在预览入口也生效」（`esc` 坏掉时预览红 7 条，与发布路径同数），第三组测「没有第二个渲染器」。两次注入都验过：把 `renderMarkdown` 换成 `marked` → 红；在 `editor.html` 里悄悄加一句 `marked('''')` → 红。

**为什么不是给预览加 sanitize。** 三条理由：`renderMarkdown` 本身转义是完整的（27 条探针全过）；`clean.js` 是服务端模块，拉进浏览器要多一份字节；更麻烦的是预览的白名单一旦与 `clean.js` 不同步，预览和成品的样式会不一致——那是最难查的一类 bug。预览层真出问题，受害的是刚粘贴了恶意 md 的作者自己（cookie 是 HttpOnly，偷不走）。风险等级够不上加重资产。

### 2. 评论注入面：三条路径安全，第四条没人守

清单问「评论落库前是否做了协议校验」和「预览与正式渲染是否共用同一条管线」。

第一个问题：**落库不校验，故意的。** `INSERT INTO comments` 那里 `website` 只做 `slice(0, 200)`。理由写在 `safeWebsite()` 的注释里：

```
esc() 能防属性逃逸，但挡不住 href="javascript:..." 这类伪协议——
现代 CSP 会拦执行，但协议本身不该进 DOM。宽松点：无协议的裸域名（example.com）
和协议相对（//example.com）按 https 补齐，其余 scheme 一律判无效。
存储层可能已有历史脏值，所以过滤放在渲染出口（SSR 与客户端共用）。
```

出口过滤比入口校验更强的一点：它能覆盖**已经躺在库里的**脏数据。入口校验只能保护未来的。

第二个问题的答案藏在「有几条出口」里。评论的 `website` 在四处分流：

| # | 位置 | 处理 | 被测了吗 |
|---|---|---|---|
| 1 | SSR `renderComment` | `safeWebsite()` + `esc()` | 有 |
| 2 | 后台待审 `renderCommentsAdmin` | 只输 `esc(name/content/post_title)`，**不显示 website** | 没有 |
| 3 | 客户端 `renderCmt` | `safeWebsite()` + `esc()` | 没有 |
| 4 | API JSON | 原值返回，仅上面三处消费 | 不适用 |

第 3 条是这次才看清楚的：评论提交成功后 `loadComments()` 会用 `comments.map(renderCmt).join('''')` 重绘整个列表，那是**客户端第二套实现**，与服务端的 `renderComment` 靠注释「保持同一份结构」来同步。它确实调了 `safeWebsite`、确实用了 `esc`——但这是我看过才确认的，不是被测试确认的。

补了三条断言：`post.html` 必须从 `/avatar.js` 导入 `safeWebsite`（不许自带副本）、`renderCmt` 的 `href` 必须是 `esc(site)`、后台待审页不许出现 `c.website`（要显示就得走 `safeWebsite`，现在是干脆不显示）。两次注入都红：把 `safeWebsite(c.website)` 换成 `c.website` → 红；在 `post.html` 里复制一份 `safeWebsite` → 红。

### 3. D1 限额：累加原子，判定不原子

清单这条问得最准：「限流用 D1 单条 upsert 完成原子递增，别用 KV 的 get/put——KV 无原子性，并发请求会互相覆盖计数。」

**累加那一半我早就做对了：**

```sql
INSERT INTO comment_guard (k, day, hits, last_ts) VALUES (?, ?, 1, ?)
ON CONFLICT(k) DO UPDATE SET
  hits = CASE WHEN comment_guard.day = ? THEN comment_guard.hits + 1 ELSE 1 END,
  day = ?, last_ts = ?
```

**判定那一半不是。** 完整顺序是：

```
guard()  →  SELECT k, day, hits, last_ts, banned FROM comment_guard   ← 只读
judge()  →  纯函数判定
（业务）  →  INSERT INTO comments
record() →  上面那条 upsert 累加
```

`SELECT` 和 `+1` 之间有窗口。N 个并发请求可以同时读到 `hits=9`（上限 10），全部通过判定，然后各自累加。日上限 10 理论上能被打成 10N。

清单说「确认一下用的是原子 upsert」——确认完了，**只有累加是原子的**。这两件事经常被当成一件。

**为什么不修。** 改成「先单语句原子占位、再写评论」会让被 400 拒掉的请求也计额度——正文里注释写着「落库成功才计额度：被 400 拒掉的请求不占次数」，那是为了不误伤「邮箱填错被拒」的真人。两种语义都要原子，就得加事务或补偿删除。而换来的窗口需要「Turnstile 未配置 + 并发 10 以上」才成立，博客评论场景打不出来。

真正的收紧位置在边缘（WAF 速率限制每秒计数），不在应用层加锁——这条清单自己也说了：应用层限流保护数据正确性，保护不了额度。

所以这轮**不改代码，改断言**：`[P-022]` 断言 `guard()` 体内不许出现 `INSERT`/`UPDATE`、`record()` 必须还是 `hits + 1`。这条守的是「现状就是 check-then-act」这个事实——不是「这样是对的」。哪天有人改成原子占位，它会红，那时同步改条目措辞。

顺带一句 IP 头：`src/antispam.js` 与 `src/api.js` 只读 `cf-connecting-ip`，**没有 `x-forwarded-for` 兜底**。Workers 没有固定源站地址，不存在「绕过边缘直连」的路径，这个头由边缘写入并覆盖客户端传来的同名头。唯一一处 fallback 在 `src/stats.js`（`cf-connecting-ip` 取不到时读 `x-forwarded-for`），那是 PV 统计，伪造的后果是把访问量记到别人头上。

### 4. 蜜罐返回码：不是 403，也不是假成功

清单说「蜜罐命中返回 403 等于招供，应返回假成功」。

实际是：

```js
if (String(body.hp || '''').trim()) return err(''验证没通过，刷新页面再试一次'', 400);
```

400，文案是一句放之四海皆准的话。不是 403（没有「你被拦了」），也不是精确的「蜜罐触发」。

**但没有改成假成功**，这是第三轮被提这件事了，理由还是同一条：假成功会骗到真人。蜜罐在 CSS 里隐藏（`tabindex="-1"` + `aria-hidden`），但屏幕阅读器、自动填充、某些浏览器扩展会往里写值——那类用户收到「评论已发布」然后刷新发现没有，比收到一句模糊的「验证没通过」糟得多。返回 200 + 假成功只对「能读响应体、会调整策略」的机器人有效，而这类机器人本来就会读源码找蜜罐字段在哪里。

## 三、本轮改动

| 文件 | 改动 | 验证 |
|---|---|---|
| `scripts/test-md-guard.mjs` | 预览入口 `renderMarkdown` 单独跑 27 条探针；变异体上也要红；源码守「没有第二个渲染器」 | 两次注入均红；原版预览 0 违反、`esc` 变异后预览红 7 条 |
| `scripts/test-comment-ssr.mjs` | 三条：客户端导入而非复制 `safeWebsite`、`renderCmt` 的 href/正文、后台待审页不显示 website | 两次注入均红；24 条全过 |
| `scripts/test-antispam.mjs` | `[P-022]` 锁「判定非原子」这个事实 | 加一条，14/14 |
| `PITFALLS.md` | 新增 P-022 | 对账 22 条全绿 |

没有改业务代码。这轮所有改动都是断言——因为查完之后发现，清单里「需复核」的六项，代码本身没有一处需要改。

## 四、复现条件

- 环境：本地；`npm test`（不需要 D1、不需要起 Worker）
- 触发：`node scripts/test-md-guard.mjs`；把 `public/editor.html` 里的 `renderMarkdown(` 改成 `marked(`
- 期望：`[P-019] ... 编辑器预览不再走 renderMarkdown`；实际：同上

## 五、断言

```bash
node scripts/test-md-guard.mjs     # [P-019] 预览入口 + 变异
node scripts/test-comment-ssr.mjs  # 24 条（含三条新增）
node scripts/test-antispam.mjs     # 14 条（含 [P-022]）
```

## 六、明说的没做

1. **没修限流的判定原子性。** 理由见 2.3。这是本文唯一一处「看清了但选择不改」的地方，也是唯一一处我承认清单指对了的地方。
2. **没给编辑器预览加 sanitize。** 理由见 2.1。
3. **没做渗透测试。** 这轮全部是代码阅读 + 单测，没有一次真实的并发压测。P-022 里那个「10N」是推理出来的数字，不是测出来的——要测需要构造 20 个并发请求并让 Turnstile 处于关闭状态，那属于改配置的实测，不在这一轮范围。
4. **Rin 侧一项都没复核。** 清单里关于 Rin 的七条（首个用户管理员、明文密钥、客户端 Markdown 白名单、权限两级、缓存竞态、鉴权迁移残留、编辑器上传），全部按材料口径引用。其中「v0.2.0 从 Elysia 换 Hono」这句——Rin 用的是 Hono，不是 Elysia，方向反了。这类细节只有翻锁定 commit 才能定，我没有。
5. **响应头表只测了八条路径。** 没有测 `/api/` 全部端点、没有测带 query 的页面、没有测 `OPTIONS`。要全覆盖应该写成 `check:live` 里的循环断言，而不是人工 curl 一遍。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一份审计清单对本站列了 8 项「需复核」。逐条查完分三类：<strong>3 项判断错误、3 项半对、2 项早已存在</strong>（另外 7 项关于 Rin、4 项关于双方共同缺口，这轮不碰）。</p>
<p>真正需要动手的只有两处，都在「半对」那一栏里：编辑器预览的渲染入口没有断言守着，评论的第三条渲染路径没人测。都补上了。</p>
<div class="table-wrap"><table><thead><tr><th>清单判断</th><th>查证</th></tr></thead><tbody><tr><td>缺 CSP，纵深断在最内层</td><td><strong>错</strong>。13 条指令 + 每请求 nonce，enforcing 状态，8 条路径实测</td></tr><tr><td><code>/img/</code> 代理有 SSRF 面</td><td><strong>不适用</strong>。这个代理只读 R2，一次外部请求都不发</td></tr><tr><td>OAuth Device Flow 的会话绑定</td><td><strong>本站没有 Device Flow</strong>。只有 web flow + 自签 2 段 token</td></tr><tr><td>渲染器顺序守护缺失</td><td><strong>半对</strong>。发布路径有（<code>[P-019]</code>），预览路径没有</td></tr><tr><td>评论字段的协议校验</td><td><strong>半对</strong>。落库不校验（故意），出口有三条路径都过滤了，但只有两条被断言守着</td></tr><tr><td>D1 限额是否原子递增</td><td><strong>半对</strong>。累加是原子的，<strong>判定不是</strong></td></tr><tr><td>蜜罐命中返回 403 等于招供</td><td><strong>半对</strong>。返回的是 400，也不是假成功</td></tr><tr><td>请求体大小限制</td><td>早已有，64KB / 1MB / 8MB 三档</td></tr><tr><td>Turnstile 核对 hostname / action</td><td>早已有，严格相等、缺字段即拒</td></tr></tbody></table></div>
<p>清单最典型的那个误判是这样写的：「没有 Content-Security-Policy 意味着渲染器一旦漏一条，没有任何兜底。这是你整个安全体系里唯一的结构性缺口。」</p>
<p>这条头文件我从部署第一天就有。下面第一节给出实测数据。</p>
<h2 id="一-三处判断错误"><a class="h-anchor" href="#一-三处判断错误">#</a>一、三处判断错误</h2>
<h3 id="1-缺-csp"><a class="h-anchor" href="#1-缺-csp">#</a>1. 「缺 CSP」</h3>
<p>线上八条路径，逐个取响应头：</p>
<div class="table-wrap"><table><thead><tr><th>路径</th><th>状态</th><th>CSP</th><th>nosniff</th><th>COOP</th></tr></thead><tbody><tr><td><code>/</code></td><td>200</td><td>有</td><td>有</td><td>有</td></tr><tr><td><code>/archive</code></td><td>200</td><td>有</td><td>有</td><td>有</td></tr><tr><td><code>/login</code></td><td>200</td><td>有</td><td>有</td><td>有</td></tr><tr><td><code>/no-such-page</code></td><td>404</td><td>有</td><td>有</td><td>有</td></tr><tr><td><code>/api/site</code></td><td>200</td><td>无</td><td>有</td><td>有</td></tr><tr><td><code>/rss.xml</code></td><td>200</td><td>无</td><td>有</td><td>有</td></tr><tr><td><code>/sitemap.xml</code></td><td>200</td><td>无</td><td>有</td><td>有</td></tr><tr><td><code>/thumbs/auto-4.webp</code></td><td>200</td><td>无</td><td>有</td><td>无</td></tr></tbody></table></div>
<p>JSON 与 XML 不带 CSP 是有意的：它们不经过 HTML 解析器，<code>script-src</code> 对它们没有意义。<code>nosniff</code> 全站覆盖——这条比 CSP 更基础，因为它决定了浏览器敢不敢把那串字节当 HTML 渲染。</p>
<p><code>src/security.js</code> 里 <code>securityHeaders()</code> 六条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">h.<span class="tok-k">set</span>(<span class="tok-s">&#39;x-content-type-options&#39;</span>, <span class="tok-s">&#39;nosniff&#39;</span>);
h.<span class="tok-k">set</span>(<span class="tok-s">&#39;referrer-policy&#39;</span>, <span class="tok-s">&#39;strict-origin-when-cross-origin&#39;</span>);
h.<span class="tok-k">set</span>(<span class="tok-s">&#39;x-frame-options&#39;</span>, <span class="tok-s">&#39;DENY&#39;</span>);
h.<span class="tok-k">set</span>(<span class="tok-s">&#39;permissions-policy&#39;</span>, <span class="tok-s">&#39;camera=(), microphone=(), geolocation=(), payment=(), usb=()&#39;</span>);
h.<span class="tok-k">set</span>(<span class="tok-s">&#39;cross-origin-opener-policy&#39;</span>, <span class="tok-s">&#39;same-origin&#39;</span>);
h.<span class="tok-k">set</span>(<span class="tok-s">&#39;strict-transport-security&#39;</span>, <span class="tok-s">&#39;max-age=31536000; includeSubDomains; preload&#39;</span>);</code></pre></div>
<p>而且不是 Report-Only。清单里那条「先发 <code>Content-Security-Policy-Report-Only</code> 收几天报告再切 enforcing」——我第一天就是 enforcing，因为 CSP 是跟着渲染管线一起长出来的，不是事后贴上去的。中途加过 KaTeX/Mermaid 之后才补的 <code>script-src</code> 放宽，那是唯一一次出现过「加功能导致 CSP 漏」。<code>check:live</code> 有两条断言守着 nonce 每次不同、<code>script-src</code> 不含 <code>unsafe-*</code>。</p>
<h3 id="2-img-代理的-ssrf"><a class="h-anchor" href="#2-img-代理的-ssrf">#</a>2. 「<code>/img/</code> 代理的 SSRF」</h3>
<p>清单问三件事：会不会跟随重定向到内网；是否校验 Content-Type；超大畸形图片会不会成解压炸弹。</p>
<p><code>serveImage()</code> 的全文里没有一次 <code>fetch()</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> obj = <span class="tok-k">await</span> env.BUCKET.<span class="tok-k">get</span>(path);   <span class="tok-c">// 直接读 R2 对象</span>
<span class="tok-k">if</span> (obj) <span class="tok-k">return</span> <span class="tok-f">imageResponse</span>(obj);</code></pre></div>
<p>它是个 R2 对象的直出层，不是反向代理。没有外部请求，就没有 SSRF 面——重定向跟不跟随这个问题在这里不成立。</p>
<p>key 侧有三道：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (!path || path.length &gt; MAX_KEY || BAD_KEY.<span class="tok-f">test</span>(path) || path.<span class="tok-f">includes</span>(<span class="tok-s">&#39;..&#39;</span>) || <span class="tok-f">isPrivateImageKey</span>(path))
  <span class="tok-k">return</span> <span class="tok-k">new</span> <span class="tok-f">Response</span>(<span class="tok-s">&#39;bad image path&#39;</span>, { status: <span class="tok-n">400</span> });</code></pre></div>
<p><code>BAD_KEY</code> 挡开头斜杠、双斜杠、反斜杠、NUL、控制字符；<code>isPrivateImageKey</code> 专门挡 <code>backups/</code> 这种「和图片同桶的私密对象」，否则 <code>/img/backups/d1.sql</code> 就是公开下载。</p>
<p>Content-Type 侧是白名单 + 认不出就降级：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">let</span> rejected = <span class="tok-s">&#39;&#39;</span>;
<span class="tok-k">if</span> (!SAFE_IMG_MIME.<span class="tok-f">has</span>(ct)) {
  rejected = ct || <span class="tok-s">&#39;unknown&#39;</span>;
  ct = <span class="tok-s">&#39;application/octet-stream&#39;</span>;
}</code></pre></div>
<p>降级时同时补 <code>content-disposition: attachment</code> 与 <code>nosniff</code>。注释里写清了理由：认不出的类型不能让浏览器自己嗅探，「这串字节是什么」的判断权不该交给最不可信的一环。</p>
<p>解压炸弹这一条不适用：这条链路<strong>不做任何转码</strong>。webp/avif 变体是上传时（<code>toWebp</code>）转好写进 R2 的，读的时候只挑文件。</p>
<h3 id="3-oauth-device-flow-的会话绑定"><a class="h-anchor" href="#3-oauth-device-flow-的会话绑定">#</a>3. 「OAuth Device Flow 的会话绑定」</h3>
<p>清单说「你写了 OAuth 与 JWT 两篇，审计要点：<code>device_code</code> 是否足够长且单次消费、轮询端点是否限流、JWT 是否校验 <code>iss</code>/<code>aud</code>/<code>exp</code>、签名算法是否锁定」。</p>
<p>这是把<strong>文章讲的主题</strong>当成了<strong>本站实现的功能</strong>。整个 <code>src/</code> 与 <code>public/</code> 里没有一处 <code>device_code</code>——唯一出现在 <code>src/numbers.js</code> 的一行数字里，那是文章引用的通用知识。</p>
<p>本站只有 GitHub OAuth web flow（<code>/auth/login</code> → <code>/auth/callback</code>），拿到 <code>access_token</code> 后调一次 <code>/user</code>，然后<strong>自签</strong>一枚 token：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">signToken</span>(secret, payload, ttlSec = <span class="tok-n">60</span> * <span class="tok-n">60</span> * <span class="tok-n">24</span> * <span class="tok-n">30</span>) {
  <span class="tok-k">const</span> body = { ...payload, exp: Math.<span class="tok-f">floor</span>(Date.<span class="tok-f">now</span>() / <span class="tok-n">1000</span>) + ttlSec };
  <span class="tok-k">const</span> p = <span class="tok-f">b64u</span>(<span class="tok-k">new</span> <span class="tok-f">TextEncoder</span>().<span class="tok-f">encode</span>(JSON.<span class="tok-f">stringify</span>(body)));
  <span class="tok-k">const</span> sig = <span class="tok-k">await</span> crypto.subtle.<span class="tok-f">sign</span>(<span class="tok-s">&#39;HMAC&#39;</span>, <span class="tok-k">await</span> <span class="tok-f">hmacKey</span>(secret), <span class="tok-k">new</span> <span class="tok-f">TextEncoder</span>().<span class="tok-f">encode</span>(p));
  <span class="tok-k">return</span> <span class="tok-s">`${p}.${b64u(sig)}`</span>;
}</code></pre></div>
<p>两段，不是三段。<strong>没有 header 段，所以没有 <code>alg</code> 字段，<code>alg:none</code> 这个攻击面在这里不存在</strong>——不是「锁了算法」，是压根没有算法协商这一步。<code>verifyToken</code> 的第一件事是 <code>if (parts.length !== 2) return null</code>，多出来的段直接拒。</p>
<p><code>iss</code>/<code>aud</code> 没有：这不是给第三方验的 token，只有一个消费方，加 <code>aud</code> 只是自己跟自己握手。<code>exp</code> 有，而且判定写成了「没有 exp 就算无效」：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* 原来写的是 `if (data.exp &amp;&amp; ...)`：token 里不带 exp 时等式直接短路，
   签名正确就永久有效 —— 一个本该 30 天过期的会话票，改成永久票只要去掉一个字段。 */</span></code></pre></div>
<p>这是清单里唯一一条我认同「该警惕」的，只是警惕的对象错了：不是 <code>alg:none</code>，是<strong>过期判断的短路</strong>。那处已经修过并留了注释。</p>
<h2 id="二-四处-半对"><a class="h-anchor" href="#二-四处-半对">#</a>二、四处「半对」</h2>
<h3 id="1-渲染器顺序守护-发布路径有-预览路径没有"><a class="h-anchor" href="#1-渲染器顺序守护-发布路径有-预览路径没有">#</a>1. 渲染器顺序守护：发布路径有，预览路径没有</h3>
<p><code>[P-019]</code> 早就做了：把 <code>md.js</code> 复制到临时目录做单点变异（<code>esc</code> 换恒等、<code>safeUrl</code> 拆白名单），再跑同一批 27 条探针，要求变异体必须变红。加一条 <code>s = esc(s);</code> 必须早于 <code>IMG_RE</code>/<code>LINK_RE</code> 替换的位置哨兵。</p>
<p>但清单那句「探针测的是输出正确，不是顺序正确」提醒了一件事：<strong>探针只跑了 <code>renderBody</code></strong>。而编辑器预览跑的是 <code>renderMarkdown</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// public/editor.html</span>
previewEl.innerHTML = <span class="tok-f">renderMarkdown</span>(md);

<span class="tok-c">// src/index.js（发布路径）</span>
<span class="tok-f">sanitizeHtml</span>(<span class="tok-f">renderBody</span>(p.content))

<span class="tok-c">// public/md.js</span>
<span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">renderBody</span>(content = <span class="tok-s">&#39;&#39;</span>) {
  <span class="tok-k">return</span> <span class="tok-f">linkTags</span>(<span class="tok-f">renderMarkdown</span>(content));
}</code></pre></div>
<p>两条路的差别应该只有 <code>linkTags</code> 与 <code>sanitizeHtml</code> 两件事，<strong>不该差渲染器本身</strong>。现在确实没差——但没人守。若有人给预览加个专用分支（很常见：「预览里加个行号」之类），那段代码就落在 27 条探针的覆盖之外，而它会把用户输入塞进 <code>innerHTML</code>。</p>
<p>补了三条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> previewHit = <span class="tok-f">countUnsafe</span>(renderMarkdown);          <span class="tok-c">// 预览入口单独跑 27 条探针</span>
assert.<span class="tok-f">deepEqual</span>(previewHit, []);

<span class="tok-k">const</span> m1PreviewHit = <span class="tok-f">countUnsafe</span>(m1.renderMarkdown);     <span class="tok-c">// 变异体上也要红</span>
assert.<span class="tok-f">ok</span>(m1PreviewHit.length &gt;= <span class="tok-n">5</span>);

assert.<span class="tok-f">ok</span>(/previewEl\.innerHTML\s*=\s*renderMarkdown\(/.<span class="tok-f">test</span>(editorSrc));
assert.<span class="tok-f">ok</span>(!/\<span class="tok-f">b</span>(marked|showdown|markdownit|MarkdownIt|remark)\s*[(.]/i.<span class="tok-f">test</span>(editorSrc));</code></pre></div>
<p>第一组测「预览入口本身干净」，第二组测「探针在预览入口也生效」（<code>esc</code> 坏掉时预览红 7 条，与发布路径同数），第三组测「没有第二个渲染器」。两次注入都验过：把 <code>renderMarkdown</code> 换成 <code>marked</code> → 红；在 <code>editor.html</code> 里悄悄加一句 <code>marked(&#39;&#39;)</code> → 红。</p>
<p><strong>为什么不是给预览加 sanitize。</strong> 三条理由：<code>renderMarkdown</code> 本身转义是完整的（27 条探针全过）；<code>clean.js</code> 是服务端模块，拉进浏览器要多一份字节；更麻烦的是预览的白名单一旦与 <code>clean.js</code> 不同步，预览和成品的样式会不一致——那是最难查的一类 bug。预览层真出问题，受害的是刚粘贴了恶意 md 的作者自己（cookie 是 HttpOnly，偷不走）。风险等级够不上加重资产。</p>
<h3 id="2-评论注入面-三条路径安全-第四条没人守"><a class="h-anchor" href="#2-评论注入面-三条路径安全-第四条没人守">#</a>2. 评论注入面：三条路径安全，第四条没人守</h3>
<p>清单问「评论落库前是否做了协议校验」和「预览与正式渲染是否共用同一条管线」。</p>
<p>第一个问题：<strong>落库不校验，故意的。</strong> <code>INSERT INTO comments</code> 那里 <code>website</code> 只做 <code>slice(0, 200)</code>。理由写在 <code>safeWebsite()</code> 的注释里：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">esc() 能防属性逃逸，但挡不住 href=&quot;javascript:...&quot; 这类伪协议——
现代 CSP 会拦执行，但协议本身不该进 DOM。宽松点：无协议的裸域名（example.com）
和协议相对（//example.com）按 https 补齐，其余 scheme 一律判无效。
存储层可能已有历史脏值，所以过滤放在渲染出口（SSR 与客户端共用）。</code></pre></div>
<p>出口过滤比入口校验更强的一点：它能覆盖<strong>已经躺在库里的</strong>脏数据。入口校验只能保护未来的。</p>
<p>第二个问题的答案藏在「有几条出口」里。评论的 <code>website</code> 在四处分流：</p>
<div class="table-wrap"><table><thead><tr><th>#</th><th>位置</th><th>处理</th><th>被测了吗</th></tr></thead><tbody><tr><td>1</td><td>SSR <code>renderComment</code></td><td><code>safeWebsite()</code> + <code>esc()</code></td><td>有</td></tr><tr><td>2</td><td>后台待审 <code>renderCommentsAdmin</code></td><td>只输 <code>esc(name/content/post_title)</code>，<strong>不显示 website</strong></td><td>没有</td></tr><tr><td>3</td><td>客户端 <code>renderCmt</code></td><td><code>safeWebsite()</code> + <code>esc()</code></td><td>没有</td></tr><tr><td>4</td><td>API JSON</td><td>原值返回，仅上面三处消费</td><td>不适用</td></tr></tbody></table></div>
<p>第 3 条是这次才看清楚的：评论提交成功后 <code>loadComments()</code> 会用 <code>comments.map(renderCmt).join(&#39;&#39;)</code> 重绘整个列表，那是<strong>客户端第二套实现</strong>，与服务端的 <code>renderComment</code> 靠注释「保持同一份结构」来同步。它确实调了 <code>safeWebsite</code>、确实用了 <code>esc</code>——但这是我看过才确认的，不是被测试确认的。</p>
<p>补了三条断言：<code>post.html</code> 必须从 <code>/avatar.js</code> 导入 <code>safeWebsite</code>（不许自带副本）、<code>renderCmt</code> 的 <code>href</code> 必须是 <code>esc(site)</code>、后台待审页不许出现 <code>c.website</code>（要显示就得走 <code>safeWebsite</code>，现在是干脆不显示）。两次注入都红：把 <code>safeWebsite(c.website)</code> 换成 <code>c.website</code> → 红；在 <code>post.html</code> 里复制一份 <code>safeWebsite</code> → 红。</p>
<h3 id="3-d1-限额-累加原子-判定不原子"><a class="h-anchor" href="#3-d1-限额-累加原子-判定不原子">#</a>3. D1 限额：累加原子，判定不原子</h3>
<p>清单这条问得最准：「限流用 D1 单条 upsert 完成原子递增，别用 KV 的 get/put——KV 无原子性，并发请求会互相覆盖计数。」</p>
<p><strong>累加那一半我早就做对了：</strong></p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">sql</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-sql">INSERT INTO comment_guard (k, day, hits, last_ts) VALUES (?, ?, <span class="tok-n">1</span>, ?)
ON <span class="tok-f">CONFLICT</span>(k) DO UPDATE SET
  hits = CASE WHEN comment_guard.day = ? THEN comment_guard.hits + <span class="tok-n">1</span> ELSE <span class="tok-n">1</span> END,
  day = ?, last_ts = ?</code></pre></div>
<p><strong>判定那一半不是。</strong> 完整顺序是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">guard()  →  SELECT k, day, hits, last_ts, banned FROM comment_guard   ← 只读
judge()  →  纯函数判定
（业务）  →  INSERT INTO comments
record() →  上面那条 upsert 累加</code></pre></div>
<p><code>SELECT</code> 和 <code>+1</code> 之间有窗口。N 个并发请求可以同时读到 <code>hits=9</code>（上限 10），全部通过判定，然后各自累加。日上限 10 理论上能被打成 10N。</p>
<p>清单说「确认一下用的是原子 upsert」——确认完了，<strong>只有累加是原子的</strong>。这两件事经常被当成一件。</p>
<p><strong>为什么不修。</strong> 改成「先单语句原子占位、再写评论」会让被 400 拒掉的请求也计额度——正文里注释写着「落库成功才计额度：被 400 拒掉的请求不占次数」，那是为了不误伤「邮箱填错被拒」的真人。两种语义都要原子，就得加事务或补偿删除。而换来的窗口需要「Turnstile 未配置 + 并发 10 以上」才成立，博客评论场景打不出来。</p>
<p>真正的收紧位置在边缘（WAF 速率限制每秒计数），不在应用层加锁——这条清单自己也说了：应用层限流保护数据正确性，保护不了额度。</p>
<p>所以这轮<strong>不改代码，改断言</strong>：<code>[P-022]</code> 断言 <code>guard()</code> 体内不许出现 <code>INSERT</code>/<code>UPDATE</code>、<code>record()</code> 必须还是 <code>hits + 1</code>。这条守的是「现状就是 check-then-act」这个事实——不是「这样是对的」。哪天有人改成原子占位，它会红，那时同步改条目措辞。</p>
<p>顺带一句 IP 头：<code>src/antispam.js</code> 与 <code>src/api.js</code> 只读 <code>cf-connecting-ip</code>，<strong>没有 <code>x-forwarded-for</code> 兜底</strong>。Workers 没有固定源站地址，不存在「绕过边缘直连」的路径，这个头由边缘写入并覆盖客户端传来的同名头。唯一一处 fallback 在 <code>src/stats.js</code>（<code>cf-connecting-ip</code> 取不到时读 <code>x-forwarded-for</code>），那是 PV 统计，伪造的后果是把访问量记到别人头上。</p>
<h3 id="4-蜜罐返回码-不是-403-也不是假成功"><a class="h-anchor" href="#4-蜜罐返回码-不是-403-也不是假成功">#</a>4. 蜜罐返回码：不是 403，也不是假成功</h3>
<p>清单说「蜜罐命中返回 403 等于招供，应返回假成功」。</p>
<p>实际是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (<span class="tok-f">String</span>(body.hp || <span class="tok-s">&#39;&#39;</span>).<span class="tok-f">trim</span>()) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;验证没通过，刷新页面再试一次&#39;</span>, <span class="tok-n">400</span>);</code></pre></div>
<p>400，文案是一句放之四海皆准的话。不是 403（没有「你被拦了」），也不是精确的「蜜罐触发」。</p>
<p><strong>但没有改成假成功</strong>，这是第三轮被提这件事了，理由还是同一条：假成功会骗到真人。蜜罐在 CSS 里隐藏（<code>tabindex=&quot;-1&quot;</code> + <code>aria-hidden</code>），但屏幕阅读器、自动填充、某些浏览器扩展会往里写值——那类用户收到「评论已发布」然后刷新发现没有，比收到一句模糊的「验证没通过」糟得多。返回 200 + 假成功只对「能读响应体、会调整策略」的机器人有效，而这类机器人本来就会读源码找蜜罐字段在哪里。</p>
<h2 id="三-本轮改动"><a class="h-anchor" href="#三-本轮改动">#</a>三、本轮改动</h2>
<div class="table-wrap"><table><thead><tr><th>文件</th><th>改动</th><th>验证</th></tr></thead><tbody><tr><td><code>scripts/test-md-guard.mjs</code></td><td>预览入口 <code>renderMarkdown</code> 单独跑 27 条探针；变异体上也要红；源码守「没有第二个渲染器」</td><td>两次注入均红；原版预览 0 违反、<code>esc</code> 变异后预览红 7 条</td></tr><tr><td><code>scripts/test-comment-ssr.mjs</code></td><td>三条：客户端导入而非复制 <code>safeWebsite</code>、<code>renderCmt</code> 的 href/正文、后台待审页不显示 website</td><td>两次注入均红；24 条全过</td></tr><tr><td><code>scripts/test-antispam.mjs</code></td><td><code>[P-022]</code> 锁「判定非原子」这个事实</td><td>加一条，14/14</td></tr><tr><td><code>PITFALLS.md</code></td><td>新增 P-022</td><td>对账 22 条全绿</td></tr></tbody></table></div>
<p>没有改业务代码。这轮所有改动都是断言——因为查完之后发现，清单里「需复核」的六项，代码本身没有一处需要改。</p>
<h2 id="四-复现条件"><a class="h-anchor" href="#四-复现条件">#</a>四、复现条件</h2>
<ul><li>环境：本地；<code>npm test</code>（不需要 D1、不需要起 Worker）</li><li>触发：<code>node scripts/test-md-guard.mjs</code>；把 <code>public/editor.html</code> 里的 <code>renderMarkdown(</code> 改成 <code>marked(</code></li><li>期望：<code>[P-019] ... 编辑器预览不再走 renderMarkdown</code>；实际：同上</li></ul>
<h2 id="五-断言"><a class="h-anchor" href="#五-断言">#</a>五、断言</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/test-md-guard.mjs     <span class="tok-c"># [P-019] 预览入口 + 变异</span>
<span class="tok-k">node</span> scripts/test-comment-ssr.mjs  <span class="tok-c"># 24 条（含三条新增）</span>
<span class="tok-k">node</span> scripts/test-antispam.mjs     <span class="tok-c"># 14 条（含 [P-022]）</span></code></pre></div>
<h2 id="六-明说的没做"><a class="h-anchor" href="#六-明说的没做">#</a>六、明说的没做</h2>
<ol><li><strong>没修限流的判定原子性。</strong> 理由见 2.3。这是本文唯一一处「看清了但选择不改」的地方，也是唯一一处我承认清单指对了的地方。</li><li><strong>没给编辑器预览加 sanitize。</strong> 理由见 2.1。</li><li><strong>没做渗透测试。</strong> 这轮全部是代码阅读 + 单测，没有一次真实的并发压测。P-022 里那个「10N」是推理出来的数字，不是测出来的——要测需要构造 20 个并发请求并让 Turnstile 处于关闭状态，那属于改配置的实测，不在这一轮范围。</li><li><strong>Rin 侧一项都没复核。</strong> 清单里关于 Rin 的七条（首个用户管理员、明文密钥、客户端 Markdown 白名单、权限两级、缓存竞态、鉴权迁移残留、编辑器上传），全部按材料口径引用。其中「v0.2.0 从 Elysia 换 Hono」这句——Rin 用的是 Hono，不是 Elysia，方向反了。这类细节只有翻锁定 commit 才能定，我没有。</li><li><strong>响应头表只测了八条路径。</strong> 没有测 <code>/api/</code> 全部端点、没有测带 query 的页面、没有测 <code>OPTIONS</code>。要全覆盖应该写成 <code>check:live</code> 里的循环断言，而不是人工 curl 一遍。</li></ol>', '', 'teardown', '8 项需复核逐条查完分三类：3 项判断错误、3 项半对、2 项早已存在。CSP 早就有且 enforcing；/img/ 只读 R2 零 fetch，SSRF 不适用；本站没有 Device Flow，自签 token 两段无 header 所以无 alg:none 面；限流累加原子但判定不原子；蜜罐返回 400 不是 403。只改断言不改业务代码。',
        '', 0, 0, 0, 1, '2027-07-28 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '清单说我没有 CSP：8 项「需复核」里 3 项判断错了', content = '## 结论

一份审计清单对本站列了 8 项「需复核」。逐条查完分三类：**3 项判断错误、3 项半对、2 项早已存在**（另外 7 项关于 Rin、4 项关于双方共同缺口，这轮不碰）。

真正需要动手的只有两处，都在「半对」那一栏里：编辑器预览的渲染入口没有断言守着，评论的第三条渲染路径没人测。都补上了。

| 清单判断 | 查证 |
|---|---|
| 缺 CSP，纵深断在最内层 | **错**。13 条指令 + 每请求 nonce，enforcing 状态，8 条路径实测 |
| `/img/` 代理有 SSRF 面 | **不适用**。这个代理只读 R2，一次外部请求都不发 |
| OAuth Device Flow 的会话绑定 | **本站没有 Device Flow**。只有 web flow + 自签 2 段 token |
| 渲染器顺序守护缺失 | **半对**。发布路径有（`[P-019]`），预览路径没有 |
| 评论字段的协议校验 | **半对**。落库不校验（故意），出口有三条路径都过滤了，但只有两条被断言守着 |
| D1 限额是否原子递增 | **半对**。累加是原子的，**判定不是** |
| 蜜罐命中返回 403 等于招供 | **半对**。返回的是 400，也不是假成功 |
| 请求体大小限制 | 早已有，64KB / 1MB / 8MB 三档 |
| Turnstile 核对 hostname / action | 早已有，严格相等、缺字段即拒 |

清单最典型的那个误判是这样写的：「没有 Content-Security-Policy 意味着渲染器一旦漏一条，没有任何兜底。这是你整个安全体系里唯一的结构性缺口。」

这条头文件我从部署第一天就有。下面第一节给出实测数据。

## 一、三处判断错误

### 1. 「缺 CSP」

线上八条路径，逐个取响应头：

| 路径 | 状态 | CSP | nosniff | COOP |
|---|---|---|---|---|
| `/` | 200 | 有 | 有 | 有 |
| `/archive` | 200 | 有 | 有 | 有 |
| `/login` | 200 | 有 | 有 | 有 |
| `/no-such-page` | 404 | 有 | 有 | 有 |
| `/api/site` | 200 | 无 | 有 | 有 |
| `/rss.xml` | 200 | 无 | 有 | 有 |
| `/sitemap.xml` | 200 | 无 | 有 | 有 |
| `/thumbs/auto-4.webp` | 200 | 无 | 有 | 无 |

JSON 与 XML 不带 CSP 是有意的：它们不经过 HTML 解析器，`script-src` 对它们没有意义。`nosniff` 全站覆盖——这条比 CSP 更基础，因为它决定了浏览器敢不敢把那串字节当 HTML 渲染。

`src/security.js` 里 `securityHeaders()` 六条：

```js
h.set(''x-content-type-options'', ''nosniff'');
h.set(''referrer-policy'', ''strict-origin-when-cross-origin'');
h.set(''x-frame-options'', ''DENY'');
h.set(''permissions-policy'', ''camera=(), microphone=(), geolocation=(), payment=(), usb=()'');
h.set(''cross-origin-opener-policy'', ''same-origin'');
h.set(''strict-transport-security'', ''max-age=31536000; includeSubDomains; preload'');
```

而且不是 Report-Only。清单里那条「先发 `Content-Security-Policy-Report-Only` 收几天报告再切 enforcing」——我第一天就是 enforcing，因为 CSP 是跟着渲染管线一起长出来的，不是事后贴上去的。中途加过 KaTeX/Mermaid 之后才补的 `script-src` 放宽，那是唯一一次出现过「加功能导致 CSP 漏」。`check:live` 有两条断言守着 nonce 每次不同、`script-src` 不含 `unsafe-*`。

### 2. 「`/img/` 代理的 SSRF」

清单问三件事：会不会跟随重定向到内网；是否校验 Content-Type；超大畸形图片会不会成解压炸弹。

`serveImage()` 的全文里没有一次 `fetch()`：

```js
const obj = await env.BUCKET.get(path);   // 直接读 R2 对象
if (obj) return imageResponse(obj);
```

它是个 R2 对象的直出层，不是反向代理。没有外部请求，就没有 SSRF 面——重定向跟不跟随这个问题在这里不成立。

key 侧有三道：

```js
if (!path || path.length > MAX_KEY || BAD_KEY.test(path) || path.includes(''..'') || isPrivateImageKey(path))
  return new Response(''bad image path'', { status: 400 });
```

`BAD_KEY` 挡开头斜杠、双斜杠、反斜杠、NUL、控制字符；`isPrivateImageKey` 专门挡 `backups/` 这种「和图片同桶的私密对象」，否则 `/img/backups/d1.sql` 就是公开下载。

Content-Type 侧是白名单 + 认不出就降级：

```js
let rejected = '''';
if (!SAFE_IMG_MIME.has(ct)) {
  rejected = ct || ''unknown'';
  ct = ''application/octet-stream'';
}
```

降级时同时补 `content-disposition: attachment` 与 `nosniff`。注释里写清了理由：认不出的类型不能让浏览器自己嗅探，「这串字节是什么」的判断权不该交给最不可信的一环。

解压炸弹这一条不适用：这条链路**不做任何转码**。webp/avif 变体是上传时（`toWebp`）转好写进 R2 的，读的时候只挑文件。

### 3. 「OAuth Device Flow 的会话绑定」

清单说「你写了 OAuth 与 JWT 两篇，审计要点：`device_code` 是否足够长且单次消费、轮询端点是否限流、JWT 是否校验 `iss`/`aud`/`exp`、签名算法是否锁定」。

这是把**文章讲的主题**当成了**本站实现的功能**。整个 `src/` 与 `public/` 里没有一处 `device_code`——唯一出现在 `src/numbers.js` 的一行数字里，那是文章引用的通用知识。

本站只有 GitHub OAuth web flow（`/auth/login` → `/auth/callback`），拿到 `access_token` 后调一次 `/user`，然后**自签**一枚 token：

```js
export async function signToken(secret, payload, ttlSec = 60 * 60 * 24 * 30) {
  const body = { ...payload, exp: Math.floor(Date.now() / 1000) + ttlSec };
  const p = b64u(new TextEncoder().encode(JSON.stringify(body)));
  const sig = await crypto.subtle.sign(''HMAC'', await hmacKey(secret), new TextEncoder().encode(p));
  return `${p}.${b64u(sig)}`;
}
```

两段，不是三段。**没有 header 段，所以没有 `alg` 字段，`alg:none` 这个攻击面在这里不存在**——不是「锁了算法」，是压根没有算法协商这一步。`verifyToken` 的第一件事是 `if (parts.length !== 2) return null`，多出来的段直接拒。

`iss`/`aud` 没有：这不是给第三方验的 token，只有一个消费方，加 `aud` 只是自己跟自己握手。`exp` 有，而且判定写成了「没有 exp 就算无效」：

```js
/* 原来写的是 `if (data.exp && ...)`：token 里不带 exp 时等式直接短路，
   签名正确就永久有效 —— 一个本该 30 天过期的会话票，改成永久票只要去掉一个字段。 */
```

这是清单里唯一一条我认同「该警惕」的，只是警惕的对象错了：不是 `alg:none`，是**过期判断的短路**。那处已经修过并留了注释。

## 二、四处「半对」

### 1. 渲染器顺序守护：发布路径有，预览路径没有

`[P-019]` 早就做了：把 `md.js` 复制到临时目录做单点变异（`esc` 换恒等、`safeUrl` 拆白名单），再跑同一批 27 条探针，要求变异体必须变红。加一条 `s = esc(s);` 必须早于 `IMG_RE`/`LINK_RE` 替换的位置哨兵。

但清单那句「探针测的是输出正确，不是顺序正确」提醒了一件事：**探针只跑了 `renderBody`**。而编辑器预览跑的是 `renderMarkdown`：

```js
// public/editor.html
previewEl.innerHTML = renderMarkdown(md);

// src/index.js（发布路径）
sanitizeHtml(renderBody(p.content))

// public/md.js
export function renderBody(content = '''') {
  return linkTags(renderMarkdown(content));
}
```

两条路的差别应该只有 `linkTags` 与 `sanitizeHtml` 两件事，**不该差渲染器本身**。现在确实没差——但没人守。若有人给预览加个专用分支（很常见：「预览里加个行号」之类），那段代码就落在 27 条探针的覆盖之外，而它会把用户输入塞进 `innerHTML`。

补了三条：

```js
const previewHit = countUnsafe(renderMarkdown);          // 预览入口单独跑 27 条探针
assert.deepEqual(previewHit, []);

const m1PreviewHit = countUnsafe(m1.renderMarkdown);     // 变异体上也要红
assert.ok(m1PreviewHit.length >= 5);

assert.ok(/previewEl\.innerHTML\s*=\s*renderMarkdown\(/.test(editorSrc));
assert.ok(!/\b(marked|showdown|markdownit|MarkdownIt|remark)\s*[(.]/i.test(editorSrc));
```

第一组测「预览入口本身干净」，第二组测「探针在预览入口也生效」（`esc` 坏掉时预览红 7 条，与发布路径同数），第三组测「没有第二个渲染器」。两次注入都验过：把 `renderMarkdown` 换成 `marked` → 红；在 `editor.html` 里悄悄加一句 `marked('''')` → 红。

**为什么不是给预览加 sanitize。** 三条理由：`renderMarkdown` 本身转义是完整的（27 条探针全过）；`clean.js` 是服务端模块，拉进浏览器要多一份字节；更麻烦的是预览的白名单一旦与 `clean.js` 不同步，预览和成品的样式会不一致——那是最难查的一类 bug。预览层真出问题，受害的是刚粘贴了恶意 md 的作者自己（cookie 是 HttpOnly，偷不走）。风险等级够不上加重资产。

### 2. 评论注入面：三条路径安全，第四条没人守

清单问「评论落库前是否做了协议校验」和「预览与正式渲染是否共用同一条管线」。

第一个问题：**落库不校验，故意的。** `INSERT INTO comments` 那里 `website` 只做 `slice(0, 200)`。理由写在 `safeWebsite()` 的注释里：

```
esc() 能防属性逃逸，但挡不住 href="javascript:..." 这类伪协议——
现代 CSP 会拦执行，但协议本身不该进 DOM。宽松点：无协议的裸域名（example.com）
和协议相对（//example.com）按 https 补齐，其余 scheme 一律判无效。
存储层可能已有历史脏值，所以过滤放在渲染出口（SSR 与客户端共用）。
```

出口过滤比入口校验更强的一点：它能覆盖**已经躺在库里的**脏数据。入口校验只能保护未来的。

第二个问题的答案藏在「有几条出口」里。评论的 `website` 在四处分流：

| # | 位置 | 处理 | 被测了吗 |
|---|---|---|---|
| 1 | SSR `renderComment` | `safeWebsite()` + `esc()` | 有 |
| 2 | 后台待审 `renderCommentsAdmin` | 只输 `esc(name/content/post_title)`，**不显示 website** | 没有 |
| 3 | 客户端 `renderCmt` | `safeWebsite()` + `esc()` | 没有 |
| 4 | API JSON | 原值返回，仅上面三处消费 | 不适用 |

第 3 条是这次才看清楚的：评论提交成功后 `loadComments()` 会用 `comments.map(renderCmt).join('''')` 重绘整个列表，那是**客户端第二套实现**，与服务端的 `renderComment` 靠注释「保持同一份结构」来同步。它确实调了 `safeWebsite`、确实用了 `esc`——但这是我看过才确认的，不是被测试确认的。

补了三条断言：`post.html` 必须从 `/avatar.js` 导入 `safeWebsite`（不许自带副本）、`renderCmt` 的 `href` 必须是 `esc(site)`、后台待审页不许出现 `c.website`（要显示就得走 `safeWebsite`，现在是干脆不显示）。两次注入都红：把 `safeWebsite(c.website)` 换成 `c.website` → 红；在 `post.html` 里复制一份 `safeWebsite` → 红。

### 3. D1 限额：累加原子，判定不原子

清单这条问得最准：「限流用 D1 单条 upsert 完成原子递增，别用 KV 的 get/put——KV 无原子性，并发请求会互相覆盖计数。」

**累加那一半我早就做对了：**

```sql
INSERT INTO comment_guard (k, day, hits, last_ts) VALUES (?, ?, 1, ?)
ON CONFLICT(k) DO UPDATE SET
  hits = CASE WHEN comment_guard.day = ? THEN comment_guard.hits + 1 ELSE 1 END,
  day = ?, last_ts = ?
```

**判定那一半不是。** 完整顺序是：

```
guard()  →  SELECT k, day, hits, last_ts, banned FROM comment_guard   ← 只读
judge()  →  纯函数判定
（业务）  →  INSERT INTO comments
record() →  上面那条 upsert 累加
```

`SELECT` 和 `+1` 之间有窗口。N 个并发请求可以同时读到 `hits=9`（上限 10），全部通过判定，然后各自累加。日上限 10 理论上能被打成 10N。

清单说「确认一下用的是原子 upsert」——确认完了，**只有累加是原子的**。这两件事经常被当成一件。

**为什么不修。** 改成「先单语句原子占位、再写评论」会让被 400 拒掉的请求也计额度——正文里注释写着「落库成功才计额度：被 400 拒掉的请求不占次数」，那是为了不误伤「邮箱填错被拒」的真人。两种语义都要原子，就得加事务或补偿删除。而换来的窗口需要「Turnstile 未配置 + 并发 10 以上」才成立，博客评论场景打不出来。

真正的收紧位置在边缘（WAF 速率限制每秒计数），不在应用层加锁——这条清单自己也说了：应用层限流保护数据正确性，保护不了额度。

所以这轮**不改代码，改断言**：`[P-022]` 断言 `guard()` 体内不许出现 `INSERT`/`UPDATE`、`record()` 必须还是 `hits + 1`。这条守的是「现状就是 check-then-act」这个事实——不是「这样是对的」。哪天有人改成原子占位，它会红，那时同步改条目措辞。

顺带一句 IP 头：`src/antispam.js` 与 `src/api.js` 只读 `cf-connecting-ip`，**没有 `x-forwarded-for` 兜底**。Workers 没有固定源站地址，不存在「绕过边缘直连」的路径，这个头由边缘写入并覆盖客户端传来的同名头。唯一一处 fallback 在 `src/stats.js`（`cf-connecting-ip` 取不到时读 `x-forwarded-for`），那是 PV 统计，伪造的后果是把访问量记到别人头上。

### 4. 蜜罐返回码：不是 403，也不是假成功

清单说「蜜罐命中返回 403 等于招供，应返回假成功」。

实际是：

```js
if (String(body.hp || '''').trim()) return err(''验证没通过，刷新页面再试一次'', 400);
```

400，文案是一句放之四海皆准的话。不是 403（没有「你被拦了」），也不是精确的「蜜罐触发」。

**但没有改成假成功**，这是第三轮被提这件事了，理由还是同一条：假成功会骗到真人。蜜罐在 CSS 里隐藏（`tabindex="-1"` + `aria-hidden`），但屏幕阅读器、自动填充、某些浏览器扩展会往里写值——那类用户收到「评论已发布」然后刷新发现没有，比收到一句模糊的「验证没通过」糟得多。返回 200 + 假成功只对「能读响应体、会调整策略」的机器人有效，而这类机器人本来就会读源码找蜜罐字段在哪里。

## 三、本轮改动

| 文件 | 改动 | 验证 |
|---|---|---|
| `scripts/test-md-guard.mjs` | 预览入口 `renderMarkdown` 单独跑 27 条探针；变异体上也要红；源码守「没有第二个渲染器」 | 两次注入均红；原版预览 0 违反、`esc` 变异后预览红 7 条 |
| `scripts/test-comment-ssr.mjs` | 三条：客户端导入而非复制 `safeWebsite`、`renderCmt` 的 href/正文、后台待审页不显示 website | 两次注入均红；24 条全过 |
| `scripts/test-antispam.mjs` | `[P-022]` 锁「判定非原子」这个事实 | 加一条，14/14 |
| `PITFALLS.md` | 新增 P-022 | 对账 22 条全绿 |

没有改业务代码。这轮所有改动都是断言——因为查完之后发现，清单里「需复核」的六项，代码本身没有一处需要改。

## 四、复现条件

- 环境：本地；`npm test`（不需要 D1、不需要起 Worker）
- 触发：`node scripts/test-md-guard.mjs`；把 `public/editor.html` 里的 `renderMarkdown(` 改成 `marked(`
- 期望：`[P-019] ... 编辑器预览不再走 renderMarkdown`；实际：同上

## 五、断言

```bash
node scripts/test-md-guard.mjs     # [P-019] 预览入口 + 变异
node scripts/test-comment-ssr.mjs  # 24 条（含三条新增）
node scripts/test-antispam.mjs     # 14 条（含 [P-022]）
```

## 六、明说的没做

1. **没修限流的判定原子性。** 理由见 2.3。这是本文唯一一处「看清了但选择不改」的地方，也是唯一一处我承认清单指对了的地方。
2. **没给编辑器预览加 sanitize。** 理由见 2.1。
3. **没做渗透测试。** 这轮全部是代码阅读 + 单测，没有一次真实的并发压测。P-022 里那个「10N」是推理出来的数字，不是测出来的——要测需要构造 20 个并发请求并让 Turnstile 处于关闭状态，那属于改配置的实测，不在这一轮范围。
4. **Rin 侧一项都没复核。** 清单里关于 Rin 的七条（首个用户管理员、明文密钥、客户端 Markdown 白名单、权限两级、缓存竞态、鉴权迁移残留、编辑器上传），全部按材料口径引用。其中「v0.2.0 从 Elysia 换 Hono」这句——Rin 用的是 Hono，不是 Elysia，方向反了。这类细节只有翻锁定 commit 才能定，我没有。
5. **响应头表只测了八条路径。** 没有测 `/api/` 全部端点、没有测带 query 的页面、没有测 `OPTIONS`。要全覆盖应该写成 `check:live` 里的循环断言，而不是人工 curl 一遍。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一份审计清单对本站列了 8 项「需复核」。逐条查完分三类：<strong>3 项判断错误、3 项半对、2 项早已存在</strong>（另外 7 项关于 Rin、4 项关于双方共同缺口，这轮不碰）。</p>
<p>真正需要动手的只有两处，都在「半对」那一栏里：编辑器预览的渲染入口没有断言守着，评论的第三条渲染路径没人测。都补上了。</p>
<div class="table-wrap"><table><thead><tr><th>清单判断</th><th>查证</th></tr></thead><tbody><tr><td>缺 CSP，纵深断在最内层</td><td><strong>错</strong>。13 条指令 + 每请求 nonce，enforcing 状态，8 条路径实测</td></tr><tr><td><code>/img/</code> 代理有 SSRF 面</td><td><strong>不适用</strong>。这个代理只读 R2，一次外部请求都不发</td></tr><tr><td>OAuth Device Flow 的会话绑定</td><td><strong>本站没有 Device Flow</strong>。只有 web flow + 自签 2 段 token</td></tr><tr><td>渲染器顺序守护缺失</td><td><strong>半对</strong>。发布路径有（<code>[P-019]</code>），预览路径没有</td></tr><tr><td>评论字段的协议校验</td><td><strong>半对</strong>。落库不校验（故意），出口有三条路径都过滤了，但只有两条被断言守着</td></tr><tr><td>D1 限额是否原子递增</td><td><strong>半对</strong>。累加是原子的，<strong>判定不是</strong></td></tr><tr><td>蜜罐命中返回 403 等于招供</td><td><strong>半对</strong>。返回的是 400，也不是假成功</td></tr><tr><td>请求体大小限制</td><td>早已有，64KB / 1MB / 8MB 三档</td></tr><tr><td>Turnstile 核对 hostname / action</td><td>早已有，严格相等、缺字段即拒</td></tr></tbody></table></div>
<p>清单最典型的那个误判是这样写的：「没有 Content-Security-Policy 意味着渲染器一旦漏一条，没有任何兜底。这是你整个安全体系里唯一的结构性缺口。」</p>
<p>这条头文件我从部署第一天就有。下面第一节给出实测数据。</p>
<h2 id="一-三处判断错误"><a class="h-anchor" href="#一-三处判断错误">#</a>一、三处判断错误</h2>
<h3 id="1-缺-csp"><a class="h-anchor" href="#1-缺-csp">#</a>1. 「缺 CSP」</h3>
<p>线上八条路径，逐个取响应头：</p>
<div class="table-wrap"><table><thead><tr><th>路径</th><th>状态</th><th>CSP</th><th>nosniff</th><th>COOP</th></tr></thead><tbody><tr><td><code>/</code></td><td>200</td><td>有</td><td>有</td><td>有</td></tr><tr><td><code>/archive</code></td><td>200</td><td>有</td><td>有</td><td>有</td></tr><tr><td><code>/login</code></td><td>200</td><td>有</td><td>有</td><td>有</td></tr><tr><td><code>/no-such-page</code></td><td>404</td><td>有</td><td>有</td><td>有</td></tr><tr><td><code>/api/site</code></td><td>200</td><td>无</td><td>有</td><td>有</td></tr><tr><td><code>/rss.xml</code></td><td>200</td><td>无</td><td>有</td><td>有</td></tr><tr><td><code>/sitemap.xml</code></td><td>200</td><td>无</td><td>有</td><td>有</td></tr><tr><td><code>/thumbs/auto-4.webp</code></td><td>200</td><td>无</td><td>有</td><td>无</td></tr></tbody></table></div>
<p>JSON 与 XML 不带 CSP 是有意的：它们不经过 HTML 解析器，<code>script-src</code> 对它们没有意义。<code>nosniff</code> 全站覆盖——这条比 CSP 更基础，因为它决定了浏览器敢不敢把那串字节当 HTML 渲染。</p>
<p><code>src/security.js</code> 里 <code>securityHeaders()</code> 六条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">h.<span class="tok-k">set</span>(<span class="tok-s">&#39;x-content-type-options&#39;</span>, <span class="tok-s">&#39;nosniff&#39;</span>);
h.<span class="tok-k">set</span>(<span class="tok-s">&#39;referrer-policy&#39;</span>, <span class="tok-s">&#39;strict-origin-when-cross-origin&#39;</span>);
h.<span class="tok-k">set</span>(<span class="tok-s">&#39;x-frame-options&#39;</span>, <span class="tok-s">&#39;DENY&#39;</span>);
h.<span class="tok-k">set</span>(<span class="tok-s">&#39;permissions-policy&#39;</span>, <span class="tok-s">&#39;camera=(), microphone=(), geolocation=(), payment=(), usb=()&#39;</span>);
h.<span class="tok-k">set</span>(<span class="tok-s">&#39;cross-origin-opener-policy&#39;</span>, <span class="tok-s">&#39;same-origin&#39;</span>);
h.<span class="tok-k">set</span>(<span class="tok-s">&#39;strict-transport-security&#39;</span>, <span class="tok-s">&#39;max-age=31536000; includeSubDomains; preload&#39;</span>);</code></pre></div>
<p>而且不是 Report-Only。清单里那条「先发 <code>Content-Security-Policy-Report-Only</code> 收几天报告再切 enforcing」——我第一天就是 enforcing，因为 CSP 是跟着渲染管线一起长出来的，不是事后贴上去的。中途加过 KaTeX/Mermaid 之后才补的 <code>script-src</code> 放宽，那是唯一一次出现过「加功能导致 CSP 漏」。<code>check:live</code> 有两条断言守着 nonce 每次不同、<code>script-src</code> 不含 <code>unsafe-*</code>。</p>
<h3 id="2-img-代理的-ssrf"><a class="h-anchor" href="#2-img-代理的-ssrf">#</a>2. 「<code>/img/</code> 代理的 SSRF」</h3>
<p>清单问三件事：会不会跟随重定向到内网；是否校验 Content-Type；超大畸形图片会不会成解压炸弹。</p>
<p><code>serveImage()</code> 的全文里没有一次 <code>fetch()</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> obj = <span class="tok-k">await</span> env.BUCKET.<span class="tok-k">get</span>(path);   <span class="tok-c">// 直接读 R2 对象</span>
<span class="tok-k">if</span> (obj) <span class="tok-k">return</span> <span class="tok-f">imageResponse</span>(obj);</code></pre></div>
<p>它是个 R2 对象的直出层，不是反向代理。没有外部请求，就没有 SSRF 面——重定向跟不跟随这个问题在这里不成立。</p>
<p>key 侧有三道：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (!path || path.length &gt; MAX_KEY || BAD_KEY.<span class="tok-f">test</span>(path) || path.<span class="tok-f">includes</span>(<span class="tok-s">&#39;..&#39;</span>) || <span class="tok-f">isPrivateImageKey</span>(path))
  <span class="tok-k">return</span> <span class="tok-k">new</span> <span class="tok-f">Response</span>(<span class="tok-s">&#39;bad image path&#39;</span>, { status: <span class="tok-n">400</span> });</code></pre></div>
<p><code>BAD_KEY</code> 挡开头斜杠、双斜杠、反斜杠、NUL、控制字符；<code>isPrivateImageKey</code> 专门挡 <code>backups/</code> 这种「和图片同桶的私密对象」，否则 <code>/img/backups/d1.sql</code> 就是公开下载。</p>
<p>Content-Type 侧是白名单 + 认不出就降级：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">let</span> rejected = <span class="tok-s">&#39;&#39;</span>;
<span class="tok-k">if</span> (!SAFE_IMG_MIME.<span class="tok-f">has</span>(ct)) {
  rejected = ct || <span class="tok-s">&#39;unknown&#39;</span>;
  ct = <span class="tok-s">&#39;application/octet-stream&#39;</span>;
}</code></pre></div>
<p>降级时同时补 <code>content-disposition: attachment</code> 与 <code>nosniff</code>。注释里写清了理由：认不出的类型不能让浏览器自己嗅探，「这串字节是什么」的判断权不该交给最不可信的一环。</p>
<p>解压炸弹这一条不适用：这条链路<strong>不做任何转码</strong>。webp/avif 变体是上传时（<code>toWebp</code>）转好写进 R2 的，读的时候只挑文件。</p>
<h3 id="3-oauth-device-flow-的会话绑定"><a class="h-anchor" href="#3-oauth-device-flow-的会话绑定">#</a>3. 「OAuth Device Flow 的会话绑定」</h3>
<p>清单说「你写了 OAuth 与 JWT 两篇，审计要点：<code>device_code</code> 是否足够长且单次消费、轮询端点是否限流、JWT 是否校验 <code>iss</code>/<code>aud</code>/<code>exp</code>、签名算法是否锁定」。</p>
<p>这是把<strong>文章讲的主题</strong>当成了<strong>本站实现的功能</strong>。整个 <code>src/</code> 与 <code>public/</code> 里没有一处 <code>device_code</code>——唯一出现在 <code>src/numbers.js</code> 的一行数字里，那是文章引用的通用知识。</p>
<p>本站只有 GitHub OAuth web flow（<code>/auth/login</code> → <code>/auth/callback</code>），拿到 <code>access_token</code> 后调一次 <code>/user</code>，然后<strong>自签</strong>一枚 token：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">signToken</span>(secret, payload, ttlSec = <span class="tok-n">60</span> * <span class="tok-n">60</span> * <span class="tok-n">24</span> * <span class="tok-n">30</span>) {
  <span class="tok-k">const</span> body = { ...payload, exp: Math.<span class="tok-f">floor</span>(Date.<span class="tok-f">now</span>() / <span class="tok-n">1000</span>) + ttlSec };
  <span class="tok-k">const</span> p = <span class="tok-f">b64u</span>(<span class="tok-k">new</span> <span class="tok-f">TextEncoder</span>().<span class="tok-f">encode</span>(JSON.<span class="tok-f">stringify</span>(body)));
  <span class="tok-k">const</span> sig = <span class="tok-k">await</span> crypto.subtle.<span class="tok-f">sign</span>(<span class="tok-s">&#39;HMAC&#39;</span>, <span class="tok-k">await</span> <span class="tok-f">hmacKey</span>(secret), <span class="tok-k">new</span> <span class="tok-f">TextEncoder</span>().<span class="tok-f">encode</span>(p));
  <span class="tok-k">return</span> <span class="tok-s">`${p}.${b64u(sig)}`</span>;
}</code></pre></div>
<p>两段，不是三段。<strong>没有 header 段，所以没有 <code>alg</code> 字段，<code>alg:none</code> 这个攻击面在这里不存在</strong>——不是「锁了算法」，是压根没有算法协商这一步。<code>verifyToken</code> 的第一件事是 <code>if (parts.length !== 2) return null</code>，多出来的段直接拒。</p>
<p><code>iss</code>/<code>aud</code> 没有：这不是给第三方验的 token，只有一个消费方，加 <code>aud</code> 只是自己跟自己握手。<code>exp</code> 有，而且判定写成了「没有 exp 就算无效」：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* 原来写的是 `if (data.exp &amp;&amp; ...)`：token 里不带 exp 时等式直接短路，
   签名正确就永久有效 —— 一个本该 30 天过期的会话票，改成永久票只要去掉一个字段。 */</span></code></pre></div>
<p>这是清单里唯一一条我认同「该警惕」的，只是警惕的对象错了：不是 <code>alg:none</code>，是<strong>过期判断的短路</strong>。那处已经修过并留了注释。</p>
<h2 id="二-四处-半对"><a class="h-anchor" href="#二-四处-半对">#</a>二、四处「半对」</h2>
<h3 id="1-渲染器顺序守护-发布路径有-预览路径没有"><a class="h-anchor" href="#1-渲染器顺序守护-发布路径有-预览路径没有">#</a>1. 渲染器顺序守护：发布路径有，预览路径没有</h3>
<p><code>[P-019]</code> 早就做了：把 <code>md.js</code> 复制到临时目录做单点变异（<code>esc</code> 换恒等、<code>safeUrl</code> 拆白名单），再跑同一批 27 条探针，要求变异体必须变红。加一条 <code>s = esc(s);</code> 必须早于 <code>IMG_RE</code>/<code>LINK_RE</code> 替换的位置哨兵。</p>
<p>但清单那句「探针测的是输出正确，不是顺序正确」提醒了一件事：<strong>探针只跑了 <code>renderBody</code></strong>。而编辑器预览跑的是 <code>renderMarkdown</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// public/editor.html</span>
previewEl.innerHTML = <span class="tok-f">renderMarkdown</span>(md);

<span class="tok-c">// src/index.js（发布路径）</span>
<span class="tok-f">sanitizeHtml</span>(<span class="tok-f">renderBody</span>(p.content))

<span class="tok-c">// public/md.js</span>
<span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">renderBody</span>(content = <span class="tok-s">&#39;&#39;</span>) {
  <span class="tok-k">return</span> <span class="tok-f">linkTags</span>(<span class="tok-f">renderMarkdown</span>(content));
}</code></pre></div>
<p>两条路的差别应该只有 <code>linkTags</code> 与 <code>sanitizeHtml</code> 两件事，<strong>不该差渲染器本身</strong>。现在确实没差——但没人守。若有人给预览加个专用分支（很常见：「预览里加个行号」之类），那段代码就落在 27 条探针的覆盖之外，而它会把用户输入塞进 <code>innerHTML</code>。</p>
<p>补了三条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> previewHit = <span class="tok-f">countUnsafe</span>(renderMarkdown);          <span class="tok-c">// 预览入口单独跑 27 条探针</span>
assert.<span class="tok-f">deepEqual</span>(previewHit, []);

<span class="tok-k">const</span> m1PreviewHit = <span class="tok-f">countUnsafe</span>(m1.renderMarkdown);     <span class="tok-c">// 变异体上也要红</span>
assert.<span class="tok-f">ok</span>(m1PreviewHit.length &gt;= <span class="tok-n">5</span>);

assert.<span class="tok-f">ok</span>(/previewEl\.innerHTML\s*=\s*renderMarkdown\(/.<span class="tok-f">test</span>(editorSrc));
assert.<span class="tok-f">ok</span>(!/\<span class="tok-f">b</span>(marked|showdown|markdownit|MarkdownIt|remark)\s*[(.]/i.<span class="tok-f">test</span>(editorSrc));</code></pre></div>
<p>第一组测「预览入口本身干净」，第二组测「探针在预览入口也生效」（<code>esc</code> 坏掉时预览红 7 条，与发布路径同数），第三组测「没有第二个渲染器」。两次注入都验过：把 <code>renderMarkdown</code> 换成 <code>marked</code> → 红；在 <code>editor.html</code> 里悄悄加一句 <code>marked(&#39;&#39;)</code> → 红。</p>
<p><strong>为什么不是给预览加 sanitize。</strong> 三条理由：<code>renderMarkdown</code> 本身转义是完整的（27 条探针全过）；<code>clean.js</code> 是服务端模块，拉进浏览器要多一份字节；更麻烦的是预览的白名单一旦与 <code>clean.js</code> 不同步，预览和成品的样式会不一致——那是最难查的一类 bug。预览层真出问题，受害的是刚粘贴了恶意 md 的作者自己（cookie 是 HttpOnly，偷不走）。风险等级够不上加重资产。</p>
<h3 id="2-评论注入面-三条路径安全-第四条没人守"><a class="h-anchor" href="#2-评论注入面-三条路径安全-第四条没人守">#</a>2. 评论注入面：三条路径安全，第四条没人守</h3>
<p>清单问「评论落库前是否做了协议校验」和「预览与正式渲染是否共用同一条管线」。</p>
<p>第一个问题：<strong>落库不校验，故意的。</strong> <code>INSERT INTO comments</code> 那里 <code>website</code> 只做 <code>slice(0, 200)</code>。理由写在 <code>safeWebsite()</code> 的注释里：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">esc() 能防属性逃逸，但挡不住 href=&quot;javascript:...&quot; 这类伪协议——
现代 CSP 会拦执行，但协议本身不该进 DOM。宽松点：无协议的裸域名（example.com）
和协议相对（//example.com）按 https 补齐，其余 scheme 一律判无效。
存储层可能已有历史脏值，所以过滤放在渲染出口（SSR 与客户端共用）。</code></pre></div>
<p>出口过滤比入口校验更强的一点：它能覆盖<strong>已经躺在库里的</strong>脏数据。入口校验只能保护未来的。</p>
<p>第二个问题的答案藏在「有几条出口」里。评论的 <code>website</code> 在四处分流：</p>
<div class="table-wrap"><table><thead><tr><th>#</th><th>位置</th><th>处理</th><th>被测了吗</th></tr></thead><tbody><tr><td>1</td><td>SSR <code>renderComment</code></td><td><code>safeWebsite()</code> + <code>esc()</code></td><td>有</td></tr><tr><td>2</td><td>后台待审 <code>renderCommentsAdmin</code></td><td>只输 <code>esc(name/content/post_title)</code>，<strong>不显示 website</strong></td><td>没有</td></tr><tr><td>3</td><td>客户端 <code>renderCmt</code></td><td><code>safeWebsite()</code> + <code>esc()</code></td><td>没有</td></tr><tr><td>4</td><td>API JSON</td><td>原值返回，仅上面三处消费</td><td>不适用</td></tr></tbody></table></div>
<p>第 3 条是这次才看清楚的：评论提交成功后 <code>loadComments()</code> 会用 <code>comments.map(renderCmt).join(&#39;&#39;)</code> 重绘整个列表，那是<strong>客户端第二套实现</strong>，与服务端的 <code>renderComment</code> 靠注释「保持同一份结构」来同步。它确实调了 <code>safeWebsite</code>、确实用了 <code>esc</code>——但这是我看过才确认的，不是被测试确认的。</p>
<p>补了三条断言：<code>post.html</code> 必须从 <code>/avatar.js</code> 导入 <code>safeWebsite</code>（不许自带副本）、<code>renderCmt</code> 的 <code>href</code> 必须是 <code>esc(site)</code>、后台待审页不许出现 <code>c.website</code>（要显示就得走 <code>safeWebsite</code>，现在是干脆不显示）。两次注入都红：把 <code>safeWebsite(c.website)</code> 换成 <code>c.website</code> → 红；在 <code>post.html</code> 里复制一份 <code>safeWebsite</code> → 红。</p>
<h3 id="3-d1-限额-累加原子-判定不原子"><a class="h-anchor" href="#3-d1-限额-累加原子-判定不原子">#</a>3. D1 限额：累加原子，判定不原子</h3>
<p>清单这条问得最准：「限流用 D1 单条 upsert 完成原子递增，别用 KV 的 get/put——KV 无原子性，并发请求会互相覆盖计数。」</p>
<p><strong>累加那一半我早就做对了：</strong></p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">sql</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-sql">INSERT INTO comment_guard (k, day, hits, last_ts) VALUES (?, ?, <span class="tok-n">1</span>, ?)
ON <span class="tok-f">CONFLICT</span>(k) DO UPDATE SET
  hits = CASE WHEN comment_guard.day = ? THEN comment_guard.hits + <span class="tok-n">1</span> ELSE <span class="tok-n">1</span> END,
  day = ?, last_ts = ?</code></pre></div>
<p><strong>判定那一半不是。</strong> 完整顺序是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">guard()  →  SELECT k, day, hits, last_ts, banned FROM comment_guard   ← 只读
judge()  →  纯函数判定
（业务）  →  INSERT INTO comments
record() →  上面那条 upsert 累加</code></pre></div>
<p><code>SELECT</code> 和 <code>+1</code> 之间有窗口。N 个并发请求可以同时读到 <code>hits=9</code>（上限 10），全部通过判定，然后各自累加。日上限 10 理论上能被打成 10N。</p>
<p>清单说「确认一下用的是原子 upsert」——确认完了，<strong>只有累加是原子的</strong>。这两件事经常被当成一件。</p>
<p><strong>为什么不修。</strong> 改成「先单语句原子占位、再写评论」会让被 400 拒掉的请求也计额度——正文里注释写着「落库成功才计额度：被 400 拒掉的请求不占次数」，那是为了不误伤「邮箱填错被拒」的真人。两种语义都要原子，就得加事务或补偿删除。而换来的窗口需要「Turnstile 未配置 + 并发 10 以上」才成立，博客评论场景打不出来。</p>
<p>真正的收紧位置在边缘（WAF 速率限制每秒计数），不在应用层加锁——这条清单自己也说了：应用层限流保护数据正确性，保护不了额度。</p>
<p>所以这轮<strong>不改代码，改断言</strong>：<code>[P-022]</code> 断言 <code>guard()</code> 体内不许出现 <code>INSERT</code>/<code>UPDATE</code>、<code>record()</code> 必须还是 <code>hits + 1</code>。这条守的是「现状就是 check-then-act」这个事实——不是「这样是对的」。哪天有人改成原子占位，它会红，那时同步改条目措辞。</p>
<p>顺带一句 IP 头：<code>src/antispam.js</code> 与 <code>src/api.js</code> 只读 <code>cf-connecting-ip</code>，<strong>没有 <code>x-forwarded-for</code> 兜底</strong>。Workers 没有固定源站地址，不存在「绕过边缘直连」的路径，这个头由边缘写入并覆盖客户端传来的同名头。唯一一处 fallback 在 <code>src/stats.js</code>（<code>cf-connecting-ip</code> 取不到时读 <code>x-forwarded-for</code>），那是 PV 统计，伪造的后果是把访问量记到别人头上。</p>
<h3 id="4-蜜罐返回码-不是-403-也不是假成功"><a class="h-anchor" href="#4-蜜罐返回码-不是-403-也不是假成功">#</a>4. 蜜罐返回码：不是 403，也不是假成功</h3>
<p>清单说「蜜罐命中返回 403 等于招供，应返回假成功」。</p>
<p>实际是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (<span class="tok-f">String</span>(body.hp || <span class="tok-s">&#39;&#39;</span>).<span class="tok-f">trim</span>()) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;验证没通过，刷新页面再试一次&#39;</span>, <span class="tok-n">400</span>);</code></pre></div>
<p>400，文案是一句放之四海皆准的话。不是 403（没有「你被拦了」），也不是精确的「蜜罐触发」。</p>
<p><strong>但没有改成假成功</strong>，这是第三轮被提这件事了，理由还是同一条：假成功会骗到真人。蜜罐在 CSS 里隐藏（<code>tabindex=&quot;-1&quot;</code> + <code>aria-hidden</code>），但屏幕阅读器、自动填充、某些浏览器扩展会往里写值——那类用户收到「评论已发布」然后刷新发现没有，比收到一句模糊的「验证没通过」糟得多。返回 200 + 假成功只对「能读响应体、会调整策略」的机器人有效，而这类机器人本来就会读源码找蜜罐字段在哪里。</p>
<h2 id="三-本轮改动"><a class="h-anchor" href="#三-本轮改动">#</a>三、本轮改动</h2>
<div class="table-wrap"><table><thead><tr><th>文件</th><th>改动</th><th>验证</th></tr></thead><tbody><tr><td><code>scripts/test-md-guard.mjs</code></td><td>预览入口 <code>renderMarkdown</code> 单独跑 27 条探针；变异体上也要红；源码守「没有第二个渲染器」</td><td>两次注入均红；原版预览 0 违反、<code>esc</code> 变异后预览红 7 条</td></tr><tr><td><code>scripts/test-comment-ssr.mjs</code></td><td>三条：客户端导入而非复制 <code>safeWebsite</code>、<code>renderCmt</code> 的 href/正文、后台待审页不显示 website</td><td>两次注入均红；24 条全过</td></tr><tr><td><code>scripts/test-antispam.mjs</code></td><td><code>[P-022]</code> 锁「判定非原子」这个事实</td><td>加一条，14/14</td></tr><tr><td><code>PITFALLS.md</code></td><td>新增 P-022</td><td>对账 22 条全绿</td></tr></tbody></table></div>
<p>没有改业务代码。这轮所有改动都是断言——因为查完之后发现，清单里「需复核」的六项，代码本身没有一处需要改。</p>
<h2 id="四-复现条件"><a class="h-anchor" href="#四-复现条件">#</a>四、复现条件</h2>
<ul><li>环境：本地；<code>npm test</code>（不需要 D1、不需要起 Worker）</li><li>触发：<code>node scripts/test-md-guard.mjs</code>；把 <code>public/editor.html</code> 里的 <code>renderMarkdown(</code> 改成 <code>marked(</code></li><li>期望：<code>[P-019] ... 编辑器预览不再走 renderMarkdown</code>；实际：同上</li></ul>
<h2 id="五-断言"><a class="h-anchor" href="#五-断言">#</a>五、断言</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/test-md-guard.mjs     <span class="tok-c"># [P-019] 预览入口 + 变异</span>
<span class="tok-k">node</span> scripts/test-comment-ssr.mjs  <span class="tok-c"># 24 条（含三条新增）</span>
<span class="tok-k">node</span> scripts/test-antispam.mjs     <span class="tok-c"># 14 条（含 [P-022]）</span></code></pre></div>
<h2 id="六-明说的没做"><a class="h-anchor" href="#六-明说的没做">#</a>六、明说的没做</h2>
<ol><li><strong>没修限流的判定原子性。</strong> 理由见 2.3。这是本文唯一一处「看清了但选择不改」的地方，也是唯一一处我承认清单指对了的地方。</li><li><strong>没给编辑器预览加 sanitize。</strong> 理由见 2.1。</li><li><strong>没做渗透测试。</strong> 这轮全部是代码阅读 + 单测，没有一次真实的并发压测。P-022 里那个「10N」是推理出来的数字，不是测出来的——要测需要构造 20 个并发请求并让 Turnstile 处于关闭状态，那属于改配置的实测，不在这一轮范围。</li><li><strong>Rin 侧一项都没复核。</strong> 清单里关于 Rin 的七条（首个用户管理员、明文密钥、客户端 Markdown 白名单、权限两级、缓存竞态、鉴权迁移残留、编辑器上传），全部按材料口径引用。其中「v0.2.0 从 Elysia 换 Hono」这句——Rin 用的是 Hono，不是 Elysia，方向反了。这类细节只有翻锁定 commit 才能定，我没有。</li><li><strong>响应头表只测了八条路径。</strong> 没有测 <code>/api/</code> 全部端点、没有测带 query 的页面、没有测 <code>OPTIONS</code>。要全覆盖应该写成 <code>check:live</code> 里的循环断言，而不是人工 curl 一遍。</li></ol>', cover_body = '',
                 summary = '8 项需复核逐条查完分三类：3 项判断错误、3 项半对、2 项早已存在。CSP 早就有且 enforcing；/img/ 只读 R2 零 fetch，SSRF 不适用；本站没有 Device Flow，自签 token 两段无 header 所以无 alg:none 面；限流累加原子但判定不原子；蜜罐返回 400 不是 403。只改断言不改业务代码。', category = 'teardown',
                 published_at = '2027-07-28 01:00:00', updated_at = datetime('now')
  WHERE slug = 'audit-checklist-reconciliation';

INSERT INTO tags (name) VALUES ('security') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'audit-checklist-reconciliation' AND t.name = 'security';
INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'audit-checklist-reconciliation' AND t.name = 'cloudflare';
INSERT INTO tags (name) VALUES ('xss') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'audit-checklist-reconciliation' AND t.name = 'xss';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('headers-template-reconciliation', '清单说我完全没有 CSP：六条头逐条打完，只有一条要改', '## 结论

清单给了四类模板、六条响应头、一份 CSP 基线和一套断言编号。实测下来：**六条头全都在，其中四项比 OWASP 基线更严；唯一的真缺口是一条「该有值、而值为 0」的头——`X-XSS-Protection`。**

断言那部分给的是 `P-009`~`P-012`，这四个编号在 2026-11 就被 CRLF/SRI 和 103 preload 占完了。这是第三轮撞车。

| 清单条目 | 实测 |
|---|---|
| HSTS `max-age=63072000; includeSubDomains` | **已有，且更严**：`31536000; includeSubDomains; preload` |
| CSP `script-src ''self''` | **已有，且更严**：`''self'' ''nonce-<每请求随机>''` |
| `X-Frame-Options: deny` | 已有，`DENY` |
| `X-Content-Type-Options: nosniff` | 已有，HTML 与数据路径都有 |
| `Referrer-Policy: no-referrer` | 已有，但是 `strict-origin-when-cross-origin`——**刻意选的，不是抄漏** |
| `X-XSS-Protection: 0` | **没有。这是唯一要改的** |
| 删 `Server` / `X-Powered-By` | `X-Powered-By` 没有；`Server: cloudflare` 是边缘加的，**Worker 删不掉** |
| `P-009`~`P-012` | 编号已占用，新条目顺延到 `P-023`~`P-027` |

## 一、那六条头，逐条对着 OWASP 打一遍

清单说「这是唯一能兜住前面全失守的一层，你现在完全没有」。实际是 2026-10 就在 `src/security.js` 的 `securityHeaders()` 里，四条路径实测：

```
$ curl -sI https://exia.de5.net/ | grep -iE "strict-transport|referrer|x-frame|x-xss|permissions|cross-origin"
Strict-Transport-Security: max-age=31536000; includeSubDomains; preload
cross-origin-opener-policy: same-origin
permissions-policy: camera=(), microphone=(), geolocation=(), payment=(), usb=()
referrer-policy: strict-origin-when-cross-origin
x-content-type-options: nosniff
x-frame-options: DENY
```

和 OWASP 的建议值对比，四项是「本站更严」：

**HSTS** —— OWASP 给 `max-age=63072000; includeSubDomains`（两年）。本站是 `31536000`（一年）**外加 `preload`**。一年是 preload 列表的准入门槛，两年只对「首次访问前的空窗期」有意义；而 `preload` 把域名硬编码进浏览器，等于把这个窗口直接关死。多那一年 max-age 换不到额外收益。

**CSP 的 `script-src`** —— OWASP 基线是 `''self''`，本站是 `''self'' ''nonce-<32 位十六进制>''`，且每次响应不同：

```
content-security-policy: default-src ''self''; script-src ''self'' ''nonce-e7e71c74aa34aa34d552c85f1b6db221''; ...
```

这一条是**实质差别，不是格式差别**。`script-src ''self''` 意味着「本站域名下的任何脚本都能跑」——只要有一个上传点能让攻击者写入 `/x.js`，或者某个静态资源被替换，就破了。nonce 是「只有我这次渲染时盖了章的那几个 `<script>` 能跑」。**照抄 OWASP 那条基线，是把现有防线往下调一档。**

**Permissions-Policy** —— 清单给 `geolocation=(), microphone=(), camera=()` 三项，本站五项，多了 `payment=(), usb=()`。

**COOP** —— 清单没提，本站有 `same-origin`。

唯一比 OWASP 松的是 `Referrer-Policy`：`strict-origin-when-cross-origin` 对 `no-referrer`。这不是抄漏。站内有友链页，出站链接如果一律 `no-referrer`，对方的访问统计会把所有来自本站的流量记成「直接访问」。而 `strict-origin-when-cross-origin` 已经把跨站请求降级成只发 origin、不发路径和查询串——**站内 URL 结构、文章 slug 不会泄露**，这是这个头真正要防的东西。收得更紧的代价是断掉友链的互惠数据，不划算。断言里只守「不是 `unsafe-url`」这一条下限。

## 二、唯一该改的那条：`X-XSS-Protection: 0`

这是清单里我完全认同的一条，也是全站唯一一条「该有值、而值为 0」的头。

老教程清一色写 `1; mode=block`。那个开关打开的是旧引擎的 XSS Auditor，而它会在某些反射场景下被诱导去删页面里的合法片段，反而制造可利用面——OWASP 现在也建议 `0`。现代浏览器已经把这个功能移除了，所以这条头今天只剩一个作用：**给还没移除它的旧引擎一个明确的「关掉」信号**。

有个细节值得说：这条不能靠「不设」来实现。不设的话旧引擎走它自己的默认行为（在若干版本里默认是开着的），只有显式 `0` 才是关。

```js
/* 显式设 0，不是「关掉保护」。
   旧引擎的 XSS Auditor 会在某些反射场景下被诱导去删页面里合法片段，
   反而制造可利用面；现代浏览器已移除该功能，这条只为旧引擎兜底。 */
h.set(''x-xss-protection'', ''0'');
```

## 三、`Server` 头删不掉

清单说「顺手删 `Server` / `X-Powered-By`」。实测只有前者：

```
$ curl -sI https://exia.de5.net/ | grep -iE "^server:|^x-powered-by:"
Server: cloudflare
```

`X-Powered-By` 本来就没有（Worker 不发这个头）。`Server: cloudflare` 是**边缘写入的，不是 Worker 写的**——在 Worker 里 `headers.delete(''server'')` 没有用，因为响应离开 Worker 之后还要过一层边缘，那个头是边缘补的。

这是 Workers 模型的一个固定边界，和前面几轮遇到的「wrangler 管不了 WAF 规则」是同一类：**代码能控制的只有 Worker 出口那一层，边缘那一层只能靠面板。**

## 四、20 条断言，7 处注入全红

清单第四类给的是 `check-dom.mjs` 风格的四条 `check()`。方向对，落点换了——`check-dom` 要跑 SSR Worker，本地不一定起得来；响应头是纯字符串，`securityHeaders()` 是个纯函数，改完立刻能验。

新建 `scripts/test-headers.mjs`，`[P-023]`~`[P-027]` 共 20 条：

| 编号 | 守什么 | 条数 |
|---|---|---|
| `P-023` | 基础六条：HSTS 有效期 ≥1 年含子域、nosniff（两条路径）、XFO `DENY`、Referrer 非 `unsafe-url`、Permissions 三项、COOP | 6 |
| `P-024` | `X-XSS-Protection` 必须是 `0` 或缺省，不许 `1; mode=block`；源码里必须有那一行 | 2 |
| `P-025` | CSP 八条：`script-src` 带 nonce 且无 `unsafe-*`、`object-src ''none''`、`base-uri` 非通配、`frame-ancestors ''none''`、`form-action ''self''`、无裸 `*`、未配 Turnstile 时零放行、无 nonce 路径不发 CSP 但其余头仍在 | 9 |
| `P-026` | `setCookie()` 四属性、`clearCookie()` 含 `Max-Age=0` | 2 |
| `P-027` | ACAO 通配只允许 manifest 一处、全文无 `allow-credentials` | 1 |

**先红后绿**：脚本写完第一次跑是 19/20，唯一红的就是 `P-024` 那条「源码里必须写了 `x-xss-protection: 0`」——因为那时代码里确实没有。加上那一行之后 20/20。这条断言是先证明自己会红、再变绿的，不是写完就绿的。

七处注入逐一验过：

| 注入 | 变红 |
|---|---|
| 删 `x-frame-options` | 2 条 |
| `Referrer-Policy` 改 `unsafe-url` | 1 条 |
| `object-src` 改 `''self''` | 1 条 |
| `X-XSS-Protection` 改回 `1; mode=block` | 2 条 |
| `script-src` 加 `''unsafe-inline''` | 1 条 |
| `setCookie` 去掉 `HttpOnly` | 1 条 |
| `base-uri` 改 `*` | 2 条 |

`check-live` 另补四条，守「代码里设了、边缘也真的发出来了」——纯函数测试永远看不到边缘吃掉头这种情况。这四条**要等部署后才绿**，现在跑是红的，这是预期的。

## 五、材料第三轮撞编号

清单写：

```
check(''P-009'', ''CSP 存在'', ...)
check(''P-010'', ''nosniff 存在'', ...)
check(''P-011'', ''无 X-XSS-Protection'', ...)
check(''P-012'', ''cookie 含 HttpOnly'', ...)
```

`P-009` 是 CRLF/SRI（内容哈希被行尾破坏，本地绿 CI 红），`P-010` 是 103 Early Hints 的 preload 版本号。这两个在 2026-11 就已经分配出去了，编号不复用是这套机制的硬规则——**编号一改，所有历史文章的「失败跳回 P-00X」全部指向错地方**。

新条目顺延到 `P-023`~`P-027`，对账现 27 条全绿。

## 六、WAF 那部分：抄不了，也验不了

清单给的配额是「免费版 0/1 规则、计数特征只能选 IP、Duration 固定 10 秒、自定义规则 5 条」，动作建议先 `Managed Challenge` 观察几天再切 `Block`。

这段我无法核实。`wrangler` 不管 WAF 规则，API token 也没有 Zone 读权限，面板上现在是什么配额、免费版给了几条，只能登录后台看。**清单这些数字如果和你后台显示的不一致，以后台为准**——这就是为什么前面几轮我一直说「WAF 是仓库管不到的那一层」。

能确认的是它和现有三层的关系没变：蜜罐抓不跑 JS 的填表机、Turnstile 抓能跑 JS 但没法过挑战的、D1 限额抓已登录但狂发的。WAF 在这一层外面，拦下的请求不进 Worker，也就不烧额度——**这是应用层任何限流都换不来的**。

## 明说的没做

1. **WAF 和 Bot Fight Mode 一次都没开过。** 没有误伤数据，`DEPLOY.md` 第 6 节那份清单仍然只是清单。
2. **`check-live` 那四条新断言现在是红的**，因为它打的是线上，而 `x-xss-protection: 0` 还没部署。部署后第一次跑才是有意义的。
3. **`img-src` 比 OWASP 基线松一档**：本站是 `''self'' data: blob: https:`，模板给的是 `''self'' data: blob:`。多出来的 `https:` 是为了外链图，代价是图片型回连通道没有被 CSP 关掉。收紧要先把全部外链图迁进 R2，没做。
4. **`style-src ''unsafe-inline''` 仍在。** 清单建议用 nonce 去掉，但那要动 Markdown 的 `style` 属性渲染链（`clean.js` 的 `attrFilter` 现在只放行 `text-align`），不是加个头能解决的。
5. **清单里关于 OWASP 那三个 Workers 实现（单文件 header 对象、`strict-dynamic-csp`、`cf-hardhat`）我没引入。** 本站的头已经写在一个 40 行的 `securityHeaders()` 里，换成别人的中间件只是把同样的字符串搬个地方，还多一个依赖——和「不引 sanitize 库」同一条理由。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>清单给了四类模板、六条响应头、一份 CSP 基线和一套断言编号。实测下来：<strong>六条头全都在，其中四项比 OWASP 基线更严；唯一的真缺口是一条「该有值、而值为 0」的头——<code>X-XSS-Protection</code>。</strong></p>
<p>断言那部分给的是 <code>P-009</code>~<code>P-012</code>，这四个编号在 2026-11 就被 CRLF/SRI 和 103 preload 占完了。这是第三轮撞车。</p>
<div class="table-wrap"><table><thead><tr><th>清单条目</th><th>实测</th></tr></thead><tbody><tr><td>HSTS <code>max-age=63072000; includeSubDomains</code></td><td><strong>已有，且更严</strong>：<code>31536000; includeSubDomains; preload</code></td></tr><tr><td>CSP <code>script-src &#39;self&#39;</code></td><td><strong>已有，且更严</strong>：<code>&#39;self&#39; &#39;nonce-&lt;每请求随机&gt;&#39;</code></td></tr><tr><td><code>X-Frame-Options: deny</code></td><td>已有，<code>DENY</code></td></tr><tr><td><code>X-Content-Type-Options: nosniff</code></td><td>已有，HTML 与数据路径都有</td></tr><tr><td><code>Referrer-Policy: no-referrer</code></td><td>已有，但是 <code>strict-origin-when-cross-origin</code>——<strong>刻意选的，不是抄漏</strong></td></tr><tr><td><code>X-XSS-Protection: 0</code></td><td><strong>没有。这是唯一要改的</strong></td></tr><tr><td>删 <code>Server</code> / <code>X-Powered-By</code></td><td><code>X-Powered-By</code> 没有；<code>Server: cloudflare</code> 是边缘加的，<strong>Worker 删不掉</strong></td></tr><tr><td><code>P-009</code>~<code>P-012</code></td><td>编号已占用，新条目顺延到 <code>P-023</code>~<code>P-027</code></td></tr></tbody></table></div>
<h2 id="一-那六条头-逐条对着-owasp-打一遍"><a class="h-anchor" href="#一-那六条头-逐条对着-owasp-打一遍">#</a>一、那六条头，逐条对着 OWASP 打一遍</h2>
<p>清单说「这是唯一能兜住前面全失守的一层，你现在完全没有」。实际是 2026-10 就在 <code>src/security.js</code> 的 <code>securityHeaders()</code> 里，四条路径实测：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">$ curl -sI https://exia.de5.net/ | grep -iE &quot;strict-transport|referrer|x-frame|x-xss|permissions|cross-origin&quot;
Strict-Transport-Security: max-age=31536000; includeSubDomains; preload
cross-origin-opener-policy: same-origin
permissions-policy: camera=(), microphone=(), geolocation=(), payment=(), usb=()
referrer-policy: strict-origin-when-cross-origin
x-content-type-options: nosniff
x-frame-options: DENY</code></pre></div>
<p>和 OWASP 的建议值对比，四项是「本站更严」：</p>
<p><strong>HSTS</strong> —— OWASP 给 <code>max-age=63072000; includeSubDomains</code>（两年）。本站是 <code>31536000</code>（一年）<strong>外加 <code>preload</code></strong>。一年是 preload 列表的准入门槛，两年只对「首次访问前的空窗期」有意义；而 <code>preload</code> 把域名硬编码进浏览器，等于把这个窗口直接关死。多那一年 max-age 换不到额外收益。</p>
<p><strong>CSP 的 <code>script-src</code></strong> —— OWASP 基线是 <code>&#39;self&#39;</code>，本站是 <code>&#39;self&#39; &#39;nonce-&lt;32 位十六进制&gt;&#39;</code>，且每次响应不同：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">content-security-policy: default-src &#39;self&#39;; script-src &#39;self&#39; &#39;nonce-e7e71c74aa34aa34d552c85f1b6db221&#39;; ...</code></pre></div>
<p>这一条是<strong>实质差别，不是格式差别</strong>。<code>script-src &#39;self&#39;</code> 意味着「本站域名下的任何脚本都能跑」——只要有一个上传点能让攻击者写入 <code>/x.js</code>，或者某个静态资源被替换，就破了。nonce 是「只有我这次渲染时盖了章的那几个 <code>&lt;script&gt;</code> 能跑」。<strong>照抄 OWASP 那条基线，是把现有防线往下调一档。</strong></p>
<p><strong>Permissions-Policy</strong> —— 清单给 <code>geolocation=(), microphone=(), camera=()</code> 三项，本站五项，多了 <code>payment=(), usb=()</code>。</p>
<p><strong>COOP</strong> —— 清单没提，本站有 <code>same-origin</code>。</p>
<p>唯一比 OWASP 松的是 <code>Referrer-Policy</code>：<code>strict-origin-when-cross-origin</code> 对 <code>no-referrer</code>。这不是抄漏。站内有友链页，出站链接如果一律 <code>no-referrer</code>，对方的访问统计会把所有来自本站的流量记成「直接访问」。而 <code>strict-origin-when-cross-origin</code> 已经把跨站请求降级成只发 origin、不发路径和查询串——<strong>站内 URL 结构、文章 slug 不会泄露</strong>，这是这个头真正要防的东西。收得更紧的代价是断掉友链的互惠数据，不划算。断言里只守「不是 <code>unsafe-url</code>」这一条下限。</p>
<h2 id="二-唯一该改的那条-x-xss-protection-0"><a class="h-anchor" href="#二-唯一该改的那条-x-xss-protection-0">#</a>二、唯一该改的那条：<code>X-XSS-Protection: 0</code></h2>
<p>这是清单里我完全认同的一条，也是全站唯一一条「该有值、而值为 0」的头。</p>
<p>老教程清一色写 <code>1; mode=block</code>。那个开关打开的是旧引擎的 XSS Auditor，而它会在某些反射场景下被诱导去删页面里的合法片段，反而制造可利用面——OWASP 现在也建议 <code>0</code>。现代浏览器已经把这个功能移除了，所以这条头今天只剩一个作用：<strong>给还没移除它的旧引擎一个明确的「关掉」信号</strong>。</p>
<p>有个细节值得说：这条不能靠「不设」来实现。不设的话旧引擎走它自己的默认行为（在若干版本里默认是开着的），只有显式 <code>0</code> 才是关。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* 显式设 0，不是「关掉保护」。
   旧引擎的 XSS Auditor 会在某些反射场景下被诱导去删页面里合法片段，
   反而制造可利用面；现代浏览器已移除该功能，这条只为旧引擎兜底。 */</span>
h.<span class="tok-k">set</span>(<span class="tok-s">&#39;x-xss-protection&#39;</span>, <span class="tok-s">&#39;0&#39;</span>);</code></pre></div>
<h2 id="三-server-头删不掉"><a class="h-anchor" href="#三-server-头删不掉">#</a>三、<code>Server</code> 头删不掉</h2>
<p>清单说「顺手删 <code>Server</code> / <code>X-Powered-By</code>」。实测只有前者：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">$ curl -sI https://exia.de5.net/ | grep -iE &quot;^server:|^x-powered-by:&quot;
Server: cloudflare</code></pre></div>
<p><code>X-Powered-By</code> 本来就没有（Worker 不发这个头）。<code>Server: cloudflare</code> 是<strong>边缘写入的，不是 Worker 写的</strong>——在 Worker 里 <code>headers.delete(&#39;server&#39;)</code> 没有用，因为响应离开 Worker 之后还要过一层边缘，那个头是边缘补的。</p>
<p>这是 Workers 模型的一个固定边界，和前面几轮遇到的「wrangler 管不了 WAF 规则」是同一类：<strong>代码能控制的只有 Worker 出口那一层，边缘那一层只能靠面板。</strong></p>
<h2 id="四-20-条断言-7-处注入全红"><a class="h-anchor" href="#四-20-条断言-7-处注入全红">#</a>四、20 条断言，7 处注入全红</h2>
<p>清单第四类给的是 <code>check-dom.mjs</code> 风格的四条 <code>check()</code>。方向对，落点换了——<code>check-dom</code> 要跑 SSR Worker，本地不一定起得来；响应头是纯字符串，<code>securityHeaders()</code> 是个纯函数，改完立刻能验。</p>
<p>新建 <code>scripts/test-headers.mjs</code>，<code>[P-023]</code>~<code>[P-027]</code> 共 20 条：</p>
<div class="table-wrap"><table><thead><tr><th>编号</th><th>守什么</th><th>条数</th></tr></thead><tbody><tr><td><code>P-023</code></td><td>基础六条：HSTS 有效期 ≥1 年含子域、nosniff（两条路径）、XFO <code>DENY</code>、Referrer 非 <code>unsafe-url</code>、Permissions 三项、COOP</td><td>6</td></tr><tr><td><code>P-024</code></td><td><code>X-XSS-Protection</code> 必须是 <code>0</code> 或缺省，不许 <code>1; mode=block</code>；源码里必须有那一行</td><td>2</td></tr><tr><td><code>P-025</code></td><td>CSP 八条：<code>script-src</code> 带 nonce 且无 <code>unsafe-*</code>、<code>object-src &#39;none&#39;</code>、<code>base-uri</code> 非通配、<code>frame-ancestors &#39;none&#39;</code>、<code>form-action &#39;self&#39;</code>、无裸 <code>*</code>、未配 Turnstile 时零放行、无 nonce 路径不发 CSP 但其余头仍在</td><td>9</td></tr><tr><td><code>P-026</code></td><td><code>setCookie()</code> 四属性、<code>clearCookie()</code> 含 <code>Max-Age=0</code></td><td>2</td></tr><tr><td><code>P-027</code></td><td>ACAO 通配只允许 manifest 一处、全文无 <code>allow-credentials</code></td><td>1</td></tr></tbody></table></div>
<p><strong>先红后绿</strong>：脚本写完第一次跑是 19/20，唯一红的就是 <code>P-024</code> 那条「源码里必须写了 <code>x-xss-protection: 0</code>」——因为那时代码里确实没有。加上那一行之后 20/20。这条断言是先证明自己会红、再变绿的，不是写完就绿的。</p>
<p>七处注入逐一验过：</p>
<div class="table-wrap"><table><thead><tr><th>注入</th><th>变红</th></tr></thead><tbody><tr><td>删 <code>x-frame-options</code></td><td>2 条</td></tr><tr><td><code>Referrer-Policy</code> 改 <code>unsafe-url</code></td><td>1 条</td></tr><tr><td><code>object-src</code> 改 <code>&#39;self&#39;</code></td><td>1 条</td></tr><tr><td><code>X-XSS-Protection</code> 改回 <code>1; mode=block</code></td><td>2 条</td></tr><tr><td><code>script-src</code> 加 <code>&#39;unsafe-inline&#39;</code></td><td>1 条</td></tr><tr><td><code>setCookie</code> 去掉 <code>HttpOnly</code></td><td>1 条</td></tr><tr><td><code>base-uri</code> 改 <code>*</code></td><td>2 条</td></tr></tbody></table></div>
<p><code>check-live</code> 另补四条，守「代码里设了、边缘也真的发出来了」——纯函数测试永远看不到边缘吃掉头这种情况。这四条<strong>要等部署后才绿</strong>，现在跑是红的，这是预期的。</p>
<h2 id="五-材料第三轮撞编号"><a class="h-anchor" href="#五-材料第三轮撞编号">#</a>五、材料第三轮撞编号</h2>
<p>清单写：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">check(&#39;P-009&#39;, &#39;CSP 存在&#39;, ...)
check(&#39;P-010&#39;, &#39;nosniff 存在&#39;, ...)
check(&#39;P-011&#39;, &#39;无 X-XSS-Protection&#39;, ...)
check(&#39;P-012&#39;, &#39;cookie 含 HttpOnly&#39;, ...)</code></pre></div>
<p><code>P-009</code> 是 CRLF/SRI（内容哈希被行尾破坏，本地绿 CI 红），<code>P-010</code> 是 103 Early Hints 的 preload 版本号。这两个在 2026-11 就已经分配出去了，编号不复用是这套机制的硬规则——<strong>编号一改，所有历史文章的「失败跳回 P-00X」全部指向错地方</strong>。</p>
<p>新条目顺延到 <code>P-023</code>~<code>P-027</code>，对账现 27 条全绿。</p>
<h2 id="六-waf-那部分-抄不了-也验不了"><a class="h-anchor" href="#六-waf-那部分-抄不了-也验不了">#</a>六、WAF 那部分：抄不了，也验不了</h2>
<p>清单给的配额是「免费版 0/1 规则、计数特征只能选 IP、Duration 固定 10 秒、自定义规则 5 条」，动作建议先 <code>Managed Challenge</code> 观察几天再切 <code>Block</code>。</p>
<p>这段我无法核实。<code>wrangler</code> 不管 WAF 规则，API token 也没有 Zone 读权限，面板上现在是什么配额、免费版给了几条，只能登录后台看。<strong>清单这些数字如果和你后台显示的不一致，以后台为准</strong>——这就是为什么前面几轮我一直说「WAF 是仓库管不到的那一层」。</p>
<p>能确认的是它和现有三层的关系没变：蜜罐抓不跑 JS 的填表机、Turnstile 抓能跑 JS 但没法过挑战的、D1 限额抓已登录但狂发的。WAF 在这一层外面，拦下的请求不进 Worker，也就不烧额度——<strong>这是应用层任何限流都换不来的</strong>。</p>
<h2 id="明说的没做"><a class="h-anchor" href="#明说的没做">#</a>明说的没做</h2>
<ol><li><strong>WAF 和 Bot Fight Mode 一次都没开过。</strong> 没有误伤数据，<code>DEPLOY.md</code> 第 6 节那份清单仍然只是清单。</li><li><strong><code>check-live</code> 那四条新断言现在是红的</strong>，因为它打的是线上，而 <code>x-xss-protection: 0</code> 还没部署。部署后第一次跑才是有意义的。</li><li><strong><code>img-src</code> 比 OWASP 基线松一档</strong>：本站是 <code>&#39;self&#39; data: blob: https:</code>，模板给的是 <code>&#39;self&#39; data: blob:</code>。多出来的 <code>https:</code> 是为了外链图，代价是图片型回连通道没有被 CSP 关掉。收紧要先把全部外链图迁进 R2，没做。</li><li><strong><code>style-src &#39;unsafe-inline&#39;</code> 仍在。</strong> 清单建议用 nonce 去掉，但那要动 Markdown 的 <code>style</code> 属性渲染链（<code>clean.js</code> 的 <code>attrFilter</code> 现在只放行 <code>text-align</code>），不是加个头能解决的。</li><li><strong>清单里关于 OWASP 那三个 Workers 实现（单文件 header 对象、<code>strict-dynamic-csp</code>、<code>cf-hardhat</code>）我没引入。</strong> 本站的头已经写在一个 40 行的 <code>securityHeaders()</code> 里，换成别人的中间件只是把同样的字符串搬个地方，还多一个依赖——和「不引 sanitize 库」同一条理由。</li></ol>', '', 'teardown', '六条头逐条对 OWASP，四项本站更严——HSTS 多 preload、script-src 是 nonce 而非 self，照抄基线等于降档。唯一真缺口是 X-XSS-Protection 该设 0 而没设。Server: cloudflare 边缘写入删不掉。20 条断言先红后绿，7 处注入全红，P-009~P-012 第三轮撞号顺延 P-023~P-027。',
        '', 0, 0, 0, 1, '2027-08-04 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '清单说我完全没有 CSP：六条头逐条打完，只有一条要改', content = '## 结论

清单给了四类模板、六条响应头、一份 CSP 基线和一套断言编号。实测下来：**六条头全都在，其中四项比 OWASP 基线更严；唯一的真缺口是一条「该有值、而值为 0」的头——`X-XSS-Protection`。**

断言那部分给的是 `P-009`~`P-012`，这四个编号在 2026-11 就被 CRLF/SRI 和 103 preload 占完了。这是第三轮撞车。

| 清单条目 | 实测 |
|---|---|
| HSTS `max-age=63072000; includeSubDomains` | **已有，且更严**：`31536000; includeSubDomains; preload` |
| CSP `script-src ''self''` | **已有，且更严**：`''self'' ''nonce-<每请求随机>''` |
| `X-Frame-Options: deny` | 已有，`DENY` |
| `X-Content-Type-Options: nosniff` | 已有，HTML 与数据路径都有 |
| `Referrer-Policy: no-referrer` | 已有，但是 `strict-origin-when-cross-origin`——**刻意选的，不是抄漏** |
| `X-XSS-Protection: 0` | **没有。这是唯一要改的** |
| 删 `Server` / `X-Powered-By` | `X-Powered-By` 没有；`Server: cloudflare` 是边缘加的，**Worker 删不掉** |
| `P-009`~`P-012` | 编号已占用，新条目顺延到 `P-023`~`P-027` |

## 一、那六条头，逐条对着 OWASP 打一遍

清单说「这是唯一能兜住前面全失守的一层，你现在完全没有」。实际是 2026-10 就在 `src/security.js` 的 `securityHeaders()` 里，四条路径实测：

```
$ curl -sI https://exia.de5.net/ | grep -iE "strict-transport|referrer|x-frame|x-xss|permissions|cross-origin"
Strict-Transport-Security: max-age=31536000; includeSubDomains; preload
cross-origin-opener-policy: same-origin
permissions-policy: camera=(), microphone=(), geolocation=(), payment=(), usb=()
referrer-policy: strict-origin-when-cross-origin
x-content-type-options: nosniff
x-frame-options: DENY
```

和 OWASP 的建议值对比，四项是「本站更严」：

**HSTS** —— OWASP 给 `max-age=63072000; includeSubDomains`（两年）。本站是 `31536000`（一年）**外加 `preload`**。一年是 preload 列表的准入门槛，两年只对「首次访问前的空窗期」有意义；而 `preload` 把域名硬编码进浏览器，等于把这个窗口直接关死。多那一年 max-age 换不到额外收益。

**CSP 的 `script-src`** —— OWASP 基线是 `''self''`，本站是 `''self'' ''nonce-<32 位十六进制>''`，且每次响应不同：

```
content-security-policy: default-src ''self''; script-src ''self'' ''nonce-e7e71c74aa34aa34d552c85f1b6db221''; ...
```

这一条是**实质差别，不是格式差别**。`script-src ''self''` 意味着「本站域名下的任何脚本都能跑」——只要有一个上传点能让攻击者写入 `/x.js`，或者某个静态资源被替换，就破了。nonce 是「只有我这次渲染时盖了章的那几个 `<script>` 能跑」。**照抄 OWASP 那条基线，是把现有防线往下调一档。**

**Permissions-Policy** —— 清单给 `geolocation=(), microphone=(), camera=()` 三项，本站五项，多了 `payment=(), usb=()`。

**COOP** —— 清单没提，本站有 `same-origin`。

唯一比 OWASP 松的是 `Referrer-Policy`：`strict-origin-when-cross-origin` 对 `no-referrer`。这不是抄漏。站内有友链页，出站链接如果一律 `no-referrer`，对方的访问统计会把所有来自本站的流量记成「直接访问」。而 `strict-origin-when-cross-origin` 已经把跨站请求降级成只发 origin、不发路径和查询串——**站内 URL 结构、文章 slug 不会泄露**，这是这个头真正要防的东西。收得更紧的代价是断掉友链的互惠数据，不划算。断言里只守「不是 `unsafe-url`」这一条下限。

## 二、唯一该改的那条：`X-XSS-Protection: 0`

这是清单里我完全认同的一条，也是全站唯一一条「该有值、而值为 0」的头。

老教程清一色写 `1; mode=block`。那个开关打开的是旧引擎的 XSS Auditor，而它会在某些反射场景下被诱导去删页面里的合法片段，反而制造可利用面——OWASP 现在也建议 `0`。现代浏览器已经把这个功能移除了，所以这条头今天只剩一个作用：**给还没移除它的旧引擎一个明确的「关掉」信号**。

有个细节值得说：这条不能靠「不设」来实现。不设的话旧引擎走它自己的默认行为（在若干版本里默认是开着的），只有显式 `0` 才是关。

```js
/* 显式设 0，不是「关掉保护」。
   旧引擎的 XSS Auditor 会在某些反射场景下被诱导去删页面里合法片段，
   反而制造可利用面；现代浏览器已移除该功能，这条只为旧引擎兜底。 */
h.set(''x-xss-protection'', ''0'');
```

## 三、`Server` 头删不掉

清单说「顺手删 `Server` / `X-Powered-By`」。实测只有前者：

```
$ curl -sI https://exia.de5.net/ | grep -iE "^server:|^x-powered-by:"
Server: cloudflare
```

`X-Powered-By` 本来就没有（Worker 不发这个头）。`Server: cloudflare` 是**边缘写入的，不是 Worker 写的**——在 Worker 里 `headers.delete(''server'')` 没有用，因为响应离开 Worker 之后还要过一层边缘，那个头是边缘补的。

这是 Workers 模型的一个固定边界，和前面几轮遇到的「wrangler 管不了 WAF 规则」是同一类：**代码能控制的只有 Worker 出口那一层，边缘那一层只能靠面板。**

## 四、20 条断言，7 处注入全红

清单第四类给的是 `check-dom.mjs` 风格的四条 `check()`。方向对，落点换了——`check-dom` 要跑 SSR Worker，本地不一定起得来；响应头是纯字符串，`securityHeaders()` 是个纯函数，改完立刻能验。

新建 `scripts/test-headers.mjs`，`[P-023]`~`[P-027]` 共 20 条：

| 编号 | 守什么 | 条数 |
|---|---|---|
| `P-023` | 基础六条：HSTS 有效期 ≥1 年含子域、nosniff（两条路径）、XFO `DENY`、Referrer 非 `unsafe-url`、Permissions 三项、COOP | 6 |
| `P-024` | `X-XSS-Protection` 必须是 `0` 或缺省，不许 `1; mode=block`；源码里必须有那一行 | 2 |
| `P-025` | CSP 八条：`script-src` 带 nonce 且无 `unsafe-*`、`object-src ''none''`、`base-uri` 非通配、`frame-ancestors ''none''`、`form-action ''self''`、无裸 `*`、未配 Turnstile 时零放行、无 nonce 路径不发 CSP 但其余头仍在 | 9 |
| `P-026` | `setCookie()` 四属性、`clearCookie()` 含 `Max-Age=0` | 2 |
| `P-027` | ACAO 通配只允许 manifest 一处、全文无 `allow-credentials` | 1 |

**先红后绿**：脚本写完第一次跑是 19/20，唯一红的就是 `P-024` 那条「源码里必须写了 `x-xss-protection: 0`」——因为那时代码里确实没有。加上那一行之后 20/20。这条断言是先证明自己会红、再变绿的，不是写完就绿的。

七处注入逐一验过：

| 注入 | 变红 |
|---|---|
| 删 `x-frame-options` | 2 条 |
| `Referrer-Policy` 改 `unsafe-url` | 1 条 |
| `object-src` 改 `''self''` | 1 条 |
| `X-XSS-Protection` 改回 `1; mode=block` | 2 条 |
| `script-src` 加 `''unsafe-inline''` | 1 条 |
| `setCookie` 去掉 `HttpOnly` | 1 条 |
| `base-uri` 改 `*` | 2 条 |

`check-live` 另补四条，守「代码里设了、边缘也真的发出来了」——纯函数测试永远看不到边缘吃掉头这种情况。这四条**要等部署后才绿**，现在跑是红的，这是预期的。

## 五、材料第三轮撞编号

清单写：

```
check(''P-009'', ''CSP 存在'', ...)
check(''P-010'', ''nosniff 存在'', ...)
check(''P-011'', ''无 X-XSS-Protection'', ...)
check(''P-012'', ''cookie 含 HttpOnly'', ...)
```

`P-009` 是 CRLF/SRI（内容哈希被行尾破坏，本地绿 CI 红），`P-010` 是 103 Early Hints 的 preload 版本号。这两个在 2026-11 就已经分配出去了，编号不复用是这套机制的硬规则——**编号一改，所有历史文章的「失败跳回 P-00X」全部指向错地方**。

新条目顺延到 `P-023`~`P-027`，对账现 27 条全绿。

## 六、WAF 那部分：抄不了，也验不了

清单给的配额是「免费版 0/1 规则、计数特征只能选 IP、Duration 固定 10 秒、自定义规则 5 条」，动作建议先 `Managed Challenge` 观察几天再切 `Block`。

这段我无法核实。`wrangler` 不管 WAF 规则，API token 也没有 Zone 读权限，面板上现在是什么配额、免费版给了几条，只能登录后台看。**清单这些数字如果和你后台显示的不一致，以后台为准**——这就是为什么前面几轮我一直说「WAF 是仓库管不到的那一层」。

能确认的是它和现有三层的关系没变：蜜罐抓不跑 JS 的填表机、Turnstile 抓能跑 JS 但没法过挑战的、D1 限额抓已登录但狂发的。WAF 在这一层外面，拦下的请求不进 Worker，也就不烧额度——**这是应用层任何限流都换不来的**。

## 明说的没做

1. **WAF 和 Bot Fight Mode 一次都没开过。** 没有误伤数据，`DEPLOY.md` 第 6 节那份清单仍然只是清单。
2. **`check-live` 那四条新断言现在是红的**，因为它打的是线上，而 `x-xss-protection: 0` 还没部署。部署后第一次跑才是有意义的。
3. **`img-src` 比 OWASP 基线松一档**：本站是 `''self'' data: blob: https:`，模板给的是 `''self'' data: blob:`。多出来的 `https:` 是为了外链图，代价是图片型回连通道没有被 CSP 关掉。收紧要先把全部外链图迁进 R2，没做。
4. **`style-src ''unsafe-inline''` 仍在。** 清单建议用 nonce 去掉，但那要动 Markdown 的 `style` 属性渲染链（`clean.js` 的 `attrFilter` 现在只放行 `text-align`），不是加个头能解决的。
5. **清单里关于 OWASP 那三个 Workers 实现（单文件 header 对象、`strict-dynamic-csp`、`cf-hardhat`）我没引入。** 本站的头已经写在一个 40 行的 `securityHeaders()` 里，换成别人的中间件只是把同样的字符串搬个地方，还多一个依赖——和「不引 sanitize 库」同一条理由。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>清单给了四类模板、六条响应头、一份 CSP 基线和一套断言编号。实测下来：<strong>六条头全都在，其中四项比 OWASP 基线更严；唯一的真缺口是一条「该有值、而值为 0」的头——<code>X-XSS-Protection</code>。</strong></p>
<p>断言那部分给的是 <code>P-009</code>~<code>P-012</code>，这四个编号在 2026-11 就被 CRLF/SRI 和 103 preload 占完了。这是第三轮撞车。</p>
<div class="table-wrap"><table><thead><tr><th>清单条目</th><th>实测</th></tr></thead><tbody><tr><td>HSTS <code>max-age=63072000; includeSubDomains</code></td><td><strong>已有，且更严</strong>：<code>31536000; includeSubDomains; preload</code></td></tr><tr><td>CSP <code>script-src &#39;self&#39;</code></td><td><strong>已有，且更严</strong>：<code>&#39;self&#39; &#39;nonce-&lt;每请求随机&gt;&#39;</code></td></tr><tr><td><code>X-Frame-Options: deny</code></td><td>已有，<code>DENY</code></td></tr><tr><td><code>X-Content-Type-Options: nosniff</code></td><td>已有，HTML 与数据路径都有</td></tr><tr><td><code>Referrer-Policy: no-referrer</code></td><td>已有，但是 <code>strict-origin-when-cross-origin</code>——<strong>刻意选的，不是抄漏</strong></td></tr><tr><td><code>X-XSS-Protection: 0</code></td><td><strong>没有。这是唯一要改的</strong></td></tr><tr><td>删 <code>Server</code> / <code>X-Powered-By</code></td><td><code>X-Powered-By</code> 没有；<code>Server: cloudflare</code> 是边缘加的，<strong>Worker 删不掉</strong></td></tr><tr><td><code>P-009</code>~<code>P-012</code></td><td>编号已占用，新条目顺延到 <code>P-023</code>~<code>P-027</code></td></tr></tbody></table></div>
<h2 id="一-那六条头-逐条对着-owasp-打一遍"><a class="h-anchor" href="#一-那六条头-逐条对着-owasp-打一遍">#</a>一、那六条头，逐条对着 OWASP 打一遍</h2>
<p>清单说「这是唯一能兜住前面全失守的一层，你现在完全没有」。实际是 2026-10 就在 <code>src/security.js</code> 的 <code>securityHeaders()</code> 里，四条路径实测：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">$ curl -sI https://exia.de5.net/ | grep -iE &quot;strict-transport|referrer|x-frame|x-xss|permissions|cross-origin&quot;
Strict-Transport-Security: max-age=31536000; includeSubDomains; preload
cross-origin-opener-policy: same-origin
permissions-policy: camera=(), microphone=(), geolocation=(), payment=(), usb=()
referrer-policy: strict-origin-when-cross-origin
x-content-type-options: nosniff
x-frame-options: DENY</code></pre></div>
<p>和 OWASP 的建议值对比，四项是「本站更严」：</p>
<p><strong>HSTS</strong> —— OWASP 给 <code>max-age=63072000; includeSubDomains</code>（两年）。本站是 <code>31536000</code>（一年）<strong>外加 <code>preload</code></strong>。一年是 preload 列表的准入门槛，两年只对「首次访问前的空窗期」有意义；而 <code>preload</code> 把域名硬编码进浏览器，等于把这个窗口直接关死。多那一年 max-age 换不到额外收益。</p>
<p><strong>CSP 的 <code>script-src</code></strong> —— OWASP 基线是 <code>&#39;self&#39;</code>，本站是 <code>&#39;self&#39; &#39;nonce-&lt;32 位十六进制&gt;&#39;</code>，且每次响应不同：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">content-security-policy: default-src &#39;self&#39;; script-src &#39;self&#39; &#39;nonce-e7e71c74aa34aa34d552c85f1b6db221&#39;; ...</code></pre></div>
<p>这一条是<strong>实质差别，不是格式差别</strong>。<code>script-src &#39;self&#39;</code> 意味着「本站域名下的任何脚本都能跑」——只要有一个上传点能让攻击者写入 <code>/x.js</code>，或者某个静态资源被替换，就破了。nonce 是「只有我这次渲染时盖了章的那几个 <code>&lt;script&gt;</code> 能跑」。<strong>照抄 OWASP 那条基线，是把现有防线往下调一档。</strong></p>
<p><strong>Permissions-Policy</strong> —— 清单给 <code>geolocation=(), microphone=(), camera=()</code> 三项，本站五项，多了 <code>payment=(), usb=()</code>。</p>
<p><strong>COOP</strong> —— 清单没提，本站有 <code>same-origin</code>。</p>
<p>唯一比 OWASP 松的是 <code>Referrer-Policy</code>：<code>strict-origin-when-cross-origin</code> 对 <code>no-referrer</code>。这不是抄漏。站内有友链页，出站链接如果一律 <code>no-referrer</code>，对方的访问统计会把所有来自本站的流量记成「直接访问」。而 <code>strict-origin-when-cross-origin</code> 已经把跨站请求降级成只发 origin、不发路径和查询串——<strong>站内 URL 结构、文章 slug 不会泄露</strong>，这是这个头真正要防的东西。收得更紧的代价是断掉友链的互惠数据，不划算。断言里只守「不是 <code>unsafe-url</code>」这一条下限。</p>
<h2 id="二-唯一该改的那条-x-xss-protection-0"><a class="h-anchor" href="#二-唯一该改的那条-x-xss-protection-0">#</a>二、唯一该改的那条：<code>X-XSS-Protection: 0</code></h2>
<p>这是清单里我完全认同的一条，也是全站唯一一条「该有值、而值为 0」的头。</p>
<p>老教程清一色写 <code>1; mode=block</code>。那个开关打开的是旧引擎的 XSS Auditor，而它会在某些反射场景下被诱导去删页面里的合法片段，反而制造可利用面——OWASP 现在也建议 <code>0</code>。现代浏览器已经把这个功能移除了，所以这条头今天只剩一个作用：<strong>给还没移除它的旧引擎一个明确的「关掉」信号</strong>。</p>
<p>有个细节值得说：这条不能靠「不设」来实现。不设的话旧引擎走它自己的默认行为（在若干版本里默认是开着的），只有显式 <code>0</code> 才是关。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* 显式设 0，不是「关掉保护」。
   旧引擎的 XSS Auditor 会在某些反射场景下被诱导去删页面里合法片段，
   反而制造可利用面；现代浏览器已移除该功能，这条只为旧引擎兜底。 */</span>
h.<span class="tok-k">set</span>(<span class="tok-s">&#39;x-xss-protection&#39;</span>, <span class="tok-s">&#39;0&#39;</span>);</code></pre></div>
<h2 id="三-server-头删不掉"><a class="h-anchor" href="#三-server-头删不掉">#</a>三、<code>Server</code> 头删不掉</h2>
<p>清单说「顺手删 <code>Server</code> / <code>X-Powered-By</code>」。实测只有前者：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">$ curl -sI https://exia.de5.net/ | grep -iE &quot;^server:|^x-powered-by:&quot;
Server: cloudflare</code></pre></div>
<p><code>X-Powered-By</code> 本来就没有（Worker 不发这个头）。<code>Server: cloudflare</code> 是<strong>边缘写入的，不是 Worker 写的</strong>——在 Worker 里 <code>headers.delete(&#39;server&#39;)</code> 没有用，因为响应离开 Worker 之后还要过一层边缘，那个头是边缘补的。</p>
<p>这是 Workers 模型的一个固定边界，和前面几轮遇到的「wrangler 管不了 WAF 规则」是同一类：<strong>代码能控制的只有 Worker 出口那一层，边缘那一层只能靠面板。</strong></p>
<h2 id="四-20-条断言-7-处注入全红"><a class="h-anchor" href="#四-20-条断言-7-处注入全红">#</a>四、20 条断言，7 处注入全红</h2>
<p>清单第四类给的是 <code>check-dom.mjs</code> 风格的四条 <code>check()</code>。方向对，落点换了——<code>check-dom</code> 要跑 SSR Worker，本地不一定起得来；响应头是纯字符串，<code>securityHeaders()</code> 是个纯函数，改完立刻能验。</p>
<p>新建 <code>scripts/test-headers.mjs</code>，<code>[P-023]</code>~<code>[P-027]</code> 共 20 条：</p>
<div class="table-wrap"><table><thead><tr><th>编号</th><th>守什么</th><th>条数</th></tr></thead><tbody><tr><td><code>P-023</code></td><td>基础六条：HSTS 有效期 ≥1 年含子域、nosniff（两条路径）、XFO <code>DENY</code>、Referrer 非 <code>unsafe-url</code>、Permissions 三项、COOP</td><td>6</td></tr><tr><td><code>P-024</code></td><td><code>X-XSS-Protection</code> 必须是 <code>0</code> 或缺省，不许 <code>1; mode=block</code>；源码里必须有那一行</td><td>2</td></tr><tr><td><code>P-025</code></td><td>CSP 八条：<code>script-src</code> 带 nonce 且无 <code>unsafe-*</code>、<code>object-src &#39;none&#39;</code>、<code>base-uri</code> 非通配、<code>frame-ancestors &#39;none&#39;</code>、<code>form-action &#39;self&#39;</code>、无裸 <code>*</code>、未配 Turnstile 时零放行、无 nonce 路径不发 CSP 但其余头仍在</td><td>9</td></tr><tr><td><code>P-026</code></td><td><code>setCookie()</code> 四属性、<code>clearCookie()</code> 含 <code>Max-Age=0</code></td><td>2</td></tr><tr><td><code>P-027</code></td><td>ACAO 通配只允许 manifest 一处、全文无 <code>allow-credentials</code></td><td>1</td></tr></tbody></table></div>
<p><strong>先红后绿</strong>：脚本写完第一次跑是 19/20，唯一红的就是 <code>P-024</code> 那条「源码里必须写了 <code>x-xss-protection: 0</code>」——因为那时代码里确实没有。加上那一行之后 20/20。这条断言是先证明自己会红、再变绿的，不是写完就绿的。</p>
<p>七处注入逐一验过：</p>
<div class="table-wrap"><table><thead><tr><th>注入</th><th>变红</th></tr></thead><tbody><tr><td>删 <code>x-frame-options</code></td><td>2 条</td></tr><tr><td><code>Referrer-Policy</code> 改 <code>unsafe-url</code></td><td>1 条</td></tr><tr><td><code>object-src</code> 改 <code>&#39;self&#39;</code></td><td>1 条</td></tr><tr><td><code>X-XSS-Protection</code> 改回 <code>1; mode=block</code></td><td>2 条</td></tr><tr><td><code>script-src</code> 加 <code>&#39;unsafe-inline&#39;</code></td><td>1 条</td></tr><tr><td><code>setCookie</code> 去掉 <code>HttpOnly</code></td><td>1 条</td></tr><tr><td><code>base-uri</code> 改 <code>*</code></td><td>2 条</td></tr></tbody></table></div>
<p><code>check-live</code> 另补四条，守「代码里设了、边缘也真的发出来了」——纯函数测试永远看不到边缘吃掉头这种情况。这四条<strong>要等部署后才绿</strong>，现在跑是红的，这是预期的。</p>
<h2 id="五-材料第三轮撞编号"><a class="h-anchor" href="#五-材料第三轮撞编号">#</a>五、材料第三轮撞编号</h2>
<p>清单写：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">check(&#39;P-009&#39;, &#39;CSP 存在&#39;, ...)
check(&#39;P-010&#39;, &#39;nosniff 存在&#39;, ...)
check(&#39;P-011&#39;, &#39;无 X-XSS-Protection&#39;, ...)
check(&#39;P-012&#39;, &#39;cookie 含 HttpOnly&#39;, ...)</code></pre></div>
<p><code>P-009</code> 是 CRLF/SRI（内容哈希被行尾破坏，本地绿 CI 红），<code>P-010</code> 是 103 Early Hints 的 preload 版本号。这两个在 2026-11 就已经分配出去了，编号不复用是这套机制的硬规则——<strong>编号一改，所有历史文章的「失败跳回 P-00X」全部指向错地方</strong>。</p>
<p>新条目顺延到 <code>P-023</code>~<code>P-027</code>，对账现 27 条全绿。</p>
<h2 id="六-waf-那部分-抄不了-也验不了"><a class="h-anchor" href="#六-waf-那部分-抄不了-也验不了">#</a>六、WAF 那部分：抄不了，也验不了</h2>
<p>清单给的配额是「免费版 0/1 规则、计数特征只能选 IP、Duration 固定 10 秒、自定义规则 5 条」，动作建议先 <code>Managed Challenge</code> 观察几天再切 <code>Block</code>。</p>
<p>这段我无法核实。<code>wrangler</code> 不管 WAF 规则，API token 也没有 Zone 读权限，面板上现在是什么配额、免费版给了几条，只能登录后台看。<strong>清单这些数字如果和你后台显示的不一致，以后台为准</strong>——这就是为什么前面几轮我一直说「WAF 是仓库管不到的那一层」。</p>
<p>能确认的是它和现有三层的关系没变：蜜罐抓不跑 JS 的填表机、Turnstile 抓能跑 JS 但没法过挑战的、D1 限额抓已登录但狂发的。WAF 在这一层外面，拦下的请求不进 Worker，也就不烧额度——<strong>这是应用层任何限流都换不来的</strong>。</p>
<h2 id="明说的没做"><a class="h-anchor" href="#明说的没做">#</a>明说的没做</h2>
<ol><li><strong>WAF 和 Bot Fight Mode 一次都没开过。</strong> 没有误伤数据，<code>DEPLOY.md</code> 第 6 节那份清单仍然只是清单。</li><li><strong><code>check-live</code> 那四条新断言现在是红的</strong>，因为它打的是线上，而 <code>x-xss-protection: 0</code> 还没部署。部署后第一次跑才是有意义的。</li><li><strong><code>img-src</code> 比 OWASP 基线松一档</strong>：本站是 <code>&#39;self&#39; data: blob: https:</code>，模板给的是 <code>&#39;self&#39; data: blob:</code>。多出来的 <code>https:</code> 是为了外链图，代价是图片型回连通道没有被 CSP 关掉。收紧要先把全部外链图迁进 R2，没做。</li><li><strong><code>style-src &#39;unsafe-inline&#39;</code> 仍在。</strong> 清单建议用 nonce 去掉，但那要动 Markdown 的 <code>style</code> 属性渲染链（<code>clean.js</code> 的 <code>attrFilter</code> 现在只放行 <code>text-align</code>），不是加个头能解决的。</li><li><strong>清单里关于 OWASP 那三个 Workers 实现（单文件 header 对象、<code>strict-dynamic-csp</code>、<code>cf-hardhat</code>）我没引入。</strong> 本站的头已经写在一个 40 行的 <code>securityHeaders()</code> 里，换成别人的中间件只是把同样的字符串搬个地方，还多一个依赖——和「不引 sanitize 库」同一条理由。</li></ol>', cover_body = '',
                 summary = '六条头逐条对 OWASP，四项本站更严——HSTS 多 preload、script-src 是 nonce 而非 self，照抄基线等于降档。唯一真缺口是 X-XSS-Protection 该设 0 而没设。Server: cloudflare 边缘写入删不掉。20 条断言先红后绿，7 处注入全红，P-009~P-012 第三轮撞号顺延 P-023~P-027。', category = 'teardown',
                 published_at = '2027-08-04 01:00:00', updated_at = datetime('now')
  WHERE slug = 'headers-template-reconciliation';

INSERT INTO tags (name) VALUES ('security') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'headers-template-reconciliation' AND t.name = 'security';
INSERT INTO tags (name) VALUES ('http') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'headers-template-reconciliation' AND t.name = 'http';
INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'headers-template-reconciliation' AND t.name = 'cloudflare';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('ghost-green-assertions', '六条断言一直是绿的，因为它们从来没执行过', '## 结论

两个问题分开答，但都不是改代码就能了事的。

**多用户模板**：三个候选都不适合。不是模板差，是**本站的评论是匿名的**——加一张 member 表对匿名评论零作用。要让它有效，得先做「登录才能评论」这个产品决定。那是产品问题，不是权限架构问题。

**CSP 四步**：第 1 步上一轮刚做完，第 2 步（Report-Only）不适用，第 3 步（nonce）2026-10 就上线了，第 4 步的编号又撞了。四步里三步是既成事实。

但材料里**有一条真的戳中了**：nonce 与共享缓存。而在补这条断言的过程中，我发现自己写的六条断言**从来没执行过**——它们一直是绿的。

| 材料条目 | 本站实况 |
|---|---|
| `P-009`~`P-013` 五条断言 | **第四轮撞编号**。P-009=CRLF/SRI、P-010=103 preload，早分配掉了 |
| `!/x-xss-protection/i.test(headers)` | **和它自己第 1 步矛盾**：第 1 步说「建议设 0」，第 4 步断言「不许存在」 |
| 「先发 Report-Only 跑一周」 | 已是 enforcing，不适用 |
| 「第 3 步再上 nonce」 | nonce 2026-10 就在，每请求重生成 |
| 「nonce 不能进共享缓存」 | **说对了，本站违反**——但违反是有意的，见第三节 |
| 「`can(user, action, resource)`」 | 需要第三种资源才有意义，现在抽是空壳 |
| 「role 字段允许用户自改」 | 本站**没有改资料的接口**，`/me` 只有 GET |
| 「`base-uri ''none''`」 | 比本站严，**采纳了** |

## 一、多用户模板：三个候选，缺的是同一件东西

三个候选的定位很清楚：orboro 是 Astro + D1 + R2 + 服务端高亮，Rin 是 React SPA + 两级 permission，Cloudflare Users Framework 是四表 RBAC。

先说最该看的那条——**orboro 的双表隔离**。管理员表和 member 表分家，member 永远进不了 admin 区。这比「一个字段区分两级」安全，因为它把「提权」从「改一个字段」变成「跨表」。

但把它搬到本站，会先撞上一个问题：

**本站的评论区没有账号。** 现在填的是昵称 + 邮箱 + 网站，落库进 `comments`，不关联任何 user。评论治理靠三层——先审后发（`review_status`）、IP + 设备双钥匙限额、蜜罐。

加一张 member 表，能封的是「账号」，而评论区里没有账号可封。要让封禁生效，必须先强制登录才能评论——那是**产品决定**，会把「填个名字就能说话」变成「先注册」。这个站从第一天起就不是社区。

所以双表隔离这条，结构是对的，但落点不在评论，在**未来的投稿者**。而投稿现在是走 `/submit` 待审，投稿者本身不登录。

第二个候选 Rin 的两级 permission，上一轮已经对过账（第 45 篇）：`is_admin` 0/1 本站就有，`isFirst ? 1 : 0` 那行也改成 `decideAccess()` 了。没有可搬的。

第三个 RBAC 四表（`roles` / `permissions` / `user_roles` / `role_permissions`）——现在的动作只有两种：**能进后台**、**能改自己的文章**。给两种动作建四张表，等于用四张表表达一个布尔值。

`can(user, action, resource)` 也是同一个问题。它现在的实现会是：

```js
function can(user, action, resource) {
  if (action === ''admin'') return !!user?.is_admin;
  if (action === ''write'') return ownerOrAdmin(user, resource);
  return false;
}
```

一个 if 套两个已经有名字的函数。`ownerOrAdmin()` 上一轮刚从 8 处散落的裸判定收口（`[P-021]` 的 AP-15 守着不许再出现），再包一层 `can()` 只是把 8 个调用点换成 8 个 `can(u,''write'',p)`，没有减少任何一处需要判断的地方。

材料提的第三个风险——「role 字段允许用户在个人资料里自改」——在本站**不存在**，因为压根没有改资料的接口：

```
$ grep -n "path === ''/me''" src/api.js
622:  if (path === ''/me'' && method === ''GET'') {
```

只有 GET。`/me` 返回自己的整行（含 `email`、`github_id`），前端只用来决定要不要显示「后台」入口。没有 PATCH、没有 PUT、没有 `Object.keys(body)` 动态拼字段。

**结论**：这一部分没有该写的代码。硬写出来只是凑数。真要动，前提是先决定「评论要不要账号」——那是个产品问题，做完再谈权限表。

## 二、CSP 四步：三步是既成事实

材料给的四步路径是对的，只是它假设的是「从零开始」。

| 步骤 | 材料 | 本站 |
|---|---|---|
| 1 集中设头 | 写一个 `securityHeaders(env)` | **已有**，`src/security.js`，40 行 |
| 2 Report-Only 跑一周 | 先发 `-Report-Only` 收报告 | **跳过**：2026-10 起就是 enforcing，13 条指令零违规 |
| 3 上 nonce | 16 字节随机，头带引号属性不带 | **已上线**，`makeNonce()` 是 `crypto.getRandomValues(new Uint8Array(16))`，hex 输出 |
| 4 变成断言 | `P-009`~`P-013` 五条 | 上一轮已做 20 条（`P-023`~`P-027`），本轮再加 7 条 |

第 3 步的三条铁律，逐条对：

**「16 字节密码学随机、每响应重生成」** —— 符合。`makeNonce()` 用 `crypto.getRandomValues`，16 字节 → 32 位 hex。断言里加了一条守它：两次响应的 nonce 必须不同，且必须是 32 位 hex。

材料示例用 `btoa(...)` 输出 base64。base64 比 hex 短 25%（16 字节 → 22 字符 vs 32 字符），对头大小和每个内联 `<script>` 属性都有点用，但这点差别在 br 压缩之后基本消失。不改。

**「头里 `''nonce-xxx''` 带引号，HTML 属性 `nonce="xxx"` 不带，两处字节必须完全一致」** —— 符合。但这一条**之前没有断言**。如果哪天有人给 `applyNonce()` 传了另一个 nonce（比如顺手 `makeNonce()` 一次），结果是：页面所有脚本被 CSP 挡掉，服务器 200，HTML 正常，只有浏览器控制台报错。**从外观看完全正常。**

现在有一条守它，注入验证过：把 `applyNonce(obfuscateEmail(raw), nonce)` 改成 `applyNonce(obfuscateEmail(raw), makeNonce())`，断言立刻红。

**「nonce 过的 HTML 绝不能进共享缓存」** —— 这条本站**违反**。下一节单独说。

## 三、材料唯一戳中的：nonce 与共享缓存

实测四种路径的缓存头：

```
首页     | cc: public, max-age=0, s-maxage=300, stale-while-revalidate=86400
搜索     | cc: no-store
分页     | cc: no-store
后台     | cc: private, no-store
文章页    | cc: public, max-age=0, s-maxage=300, stale-while-revalidate=86400
```

首页和文章页**在边缘缓存 300 秒，而它们带 nonce**。也就是说同一个 nonce 在 5 分钟窗口内被所有访客共用。404 页也一样，`s-maxage=60`。

按材料那条通行规则，这是明确的违反。而且这个违反是**故意的**——全站 `no-store` 会让首屏回到每次回源，而「首屏不回源」是本站反复写的一条立身之本。

既然要缓存，nonce 就必然被共享。这是 CSP 里 `nonce` 相对 `hash` 的固有弱点：hash 是内容决定的、天然可缓存；nonce 是响应决定的、缓存即复用。

**那为什么还能接受？** 因为 nonce 复用本身不是漏洞。漏洞的完整条件是「**nonce 复用 + 反射面**」：攻击者能在某个可缓存页面上注入一个带正确 nonce 的 `<script>`，而那个 nonce 对所有访客有效。没有反射面，知道 nonce 也没用。

所以本站的安全性并不来自「nonce 不共享」，而来自另一件事：**可缓存页面零反射面**。凡是回显用户输入的地方，一律 `no-store`：

- 搜索词、分页 → `harden()` 的 `search` 分支，双层 `no-store`（`cache-control` + `cdn-cache-control`）
- 后台 → `isAdminPath` 分支，`private, no-store`

这两条上一轮就写了。但**「路径参数」这一层之前没查过**——`isPagePath` 里含 `/tag/` `/cat/` `/p/` `/series/`，这些是 path 不是 query，`!url.search` 挡不住。实测：

```
$ curl -sI "https://exia.de5.net/tag/zzz-nonexistent-9271"
status=404 cc=[public, max-age=0, s-maxage=60]

$ curl -s "https://exia.de5.net/tag/%3Cscript%3Ealert(1)%3C%2Fscript%3E" | grep -c "alert(1)"
0
```

不存在的标签返回 404，**不回显注入串**。404 页有 60 秒的边缘缓存，但因为零回显，那 60 秒里共享的 nonce 没有可利用的地方。

这就是「缓存 + nonce」能并存的实际原因：**不是 nonce 安全，是反射面为零**。

补了 7 条断言（`[P-028]`）把这个边界钉住：

| 断言 | 守什么 |
|---|---|
| 带 query 三种（`?q=` `?page=` `?utm_source=`）必须双层 no-store | 反射面入口 |
| `/admin` `/editor` 必须 `private, no-store` + `cdn-cache-control` | 后台不进任何缓存 |
| CSP 里的 nonce === HTML 里每个 `nonce=` 属性 | 材料铁律 2 |
| nonce 是 32 位 hex 且两次响应不同 | 材料铁律 1 |
| `cacheable` 源码必须含 `!url.search` | 防回退（元断言） |
| **可缓存的 HTML 仍然带 nonce**（反方向） | 这是既定设计，改动需同步本文 |

最后一条是故意写反的：它守的不是「对」，是「这是有意的」。哪天有人把可缓存页面的 nonce 摘掉改回 `''self''`，这条会红，提醒同步删掉本文这一节。

## 四、我写的六条断言，从来没执行过

这是本轮真正的发现，而且不是材料指出来的。

写完 `[P-028]` 那六条，跑一遍：27/27 全绿。按规矩做注入验证——把 `harden()` 里搜索分支的两行 `no-store` 换回 `s-maxage=300`。

**没红。**

再注入两处：`applyNonce` 传另一个 nonce、后台去掉 `private`。**都没红。**

去看 `t()`：

```js
function t(name, fn) {
  cases.push(name);
  try {
    fn();          // ← async 用例在这里返回一个 Promise
    pass++;
    console.log(`  ok  ${name}`);
  } catch (e) {    // ← rejected promise 进不了这里
    ...
  }
}
```

那六条用例是 `async` 的（要 `await harden(...)`）。`fn()` 返回一个 rejected promise，同步的 `try/catch` 抓不到它。异常被吞掉，`pass++` 照常执行，输出照常是 `ok`。

**六条断言从来没有执行过判断。** 它们在任何情况下都是绿的——包括该红的时候。

这比上一轮记的 P-019（快照跟着被测代码一起坏）更隐蔽：那一次人还能通过读代码起疑；这一次**断言在语法层面就失效了**，输出里全是 ok，看不出任何异常。

修法是把 `t` 改成 `async`、调用处全部 `await`。改完四处注入全部变红：

| 注入 | 修前 | 修后 |
|---|---|---|
| 搜索页不再 no-store | 0 FAIL（绿） | 1 FAIL |
| `applyNonce` 换另一个 nonce | 0 FAIL（绿） | 1 FAIL |
| 删掉 `!url.search` | 1 FAIL | 1 FAIL |
| 后台去掉 `private` | 0 FAIL（绿） | 1 FAIL |

第三行是同步用例，只有它一直是有效的——这也正是事后能看出问题的线索：四处注入三处不红，说明红的那个不是因为断言对，是因为它恰好是同步的。

补了一条元断言 `[P-029]`：读自身源码，要求 `t()` 是 `async`、`await t(...)` ≥ 20 处。把 `t` 改回同步，脚本**直接崩**（Node 15+ 里未处理的 promise rejection 是抛错退出），而不是变成静默绿。

`[P-029]` 守得住「不要退回旧写法」，守不住「新写的用例忘了 await」。后者只能靠同一条规矩：**新写一条断言，先把它该抓的东西改坏一次，看着它红，再改回来。** 没有别的办法。

## 五、唯一采纳的收紧：`base-uri` 从 `''self''` 到 `''none''`

材料给的第 1 步代码里写 `base-uri ''none''`，本站是 `''self''`。查了一遍：源码和 47 篇文章里没有任何 `<base>` 标签。

那 `''self''` 留着的唯一作用是**给注入的 `<base href>` 留一个合法位置**。收紧到 `''none''`：

```js
/* ''none'' 而不是 ''self''：全站没有任何 <base> 标签（源码与 47 篇文章都不含），
   base 的合法用途为零，剩下的只有「被注入一个 <base href> 改掉所有相对链接」。
   CSP 是最后一道，就该按「前面全失守」写 —— 收紧到 none 零成本。 */
"base-uri ''none''",
```

断言也同步收紧：从「存在且不是 `*`」改成「必须是 `''none''`」。原来那条太宽松，`''self''` 能过。

## 六、编号第四轮撞车

材料给：

```
check(''P-009'', ''CSP 存在'', ...)
check(''P-010'', ''CSP 放行 Turnstile'', ...)
check(''P-011'', ''nosniff 存在'', ...)
check(''P-012'', ''无 X-XSS-Protection'', ...)
check(''P-013'', ''cookie 含 HttpOnly'', ...)
```

`P-009` 是 CRLF/SRI，`P-010` 是 103 Early Hints 的 preload 版本号。这是**第四轮**给这两个编号了。

而且 `P-012` 那条断言和材料自己第 1 步矛盾：第 1 步说「`X-XSS-Protection` 建议设 0」，第 4 步断言 `!/x-xss-protection/i.test(headers)`——不许这个头存在。上一轮已经论证过：**必须显式设 `0`，不能靠不设**，因为不设时旧引擎走自己的默认行为。按 `P-012` 那条断言写，等于把上一轮刚修的东西又拆掉。

五条的具体内容早就被覆盖了：

| 材料断言 | 现在在哪 |
|---|---|
| CSP 存在 | `[P-025]` 九条里的第一条 |
| CSP 放行 Turnstile | `[P-020]` 三处放行 + `[P-025]` 反向「未配时零放行」 |
| nosniff 存在 | `[P-023]` |
| 无 X-XSS-Protection | `[P-024]` —— **但要求是 `0`，不是「不存在」** |
| cookie 含 HttpOnly | `[P-026]` |

对账现 29 条全绿。

## 明说的没做

1. **多用户权限一行没动。** 不是不想做，是做完没有用——评论没账号，封禁无对象。要动先决定「评论要不要登录」，那是产品决定。
2. **nonce 与共享缓存共存没改。** 改成全站 `no-store` 能彻底消掉这个理论缺口，代价是首屏回源；改成 hash 则要预先算出所有内联脚本（analytics tag 和邮件解码脚本是动态拼的，算不出来）。继续保持现状，靠「可缓存页面零反射面」兜着。
3. **`img-src` 仍比 OWASP 多一个 `https:`**，与上一轮同一条理由：外链图。收紧要先迁图。
4. **`/tag/<任意>` 仍会写一条 60 秒的 404 缓存。** 零回显所以不构成 XSS 面，但确实可以用不重复的路径灌一批 60 秒条目。上限是 60 秒窗口内的请求量，不像 `?q=` 那样能无限堆积——后者已经 `no-store`。
5. **`check-live` 上一轮加的 4 条断言还是红的**，因为 `x-xss-protection: 0` 和这一轮的 `base-uri ''none''` 都还没部署。线上现在跑的仍是旧代码。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>两个问题分开答，但都不是改代码就能了事的。</p>
<p><strong>多用户模板</strong>：三个候选都不适合。不是模板差，是<strong>本站的评论是匿名的</strong>——加一张 member 表对匿名评论零作用。要让它有效，得先做「登录才能评论」这个产品决定。那是产品问题，不是权限架构问题。</p>
<p><strong>CSP 四步</strong>：第 1 步上一轮刚做完，第 2 步（Report-Only）不适用，第 3 步（nonce）2026-10 就上线了，第 4 步的编号又撞了。四步里三步是既成事实。</p>
<p>但材料里<strong>有一条真的戳中了</strong>：nonce 与共享缓存。而在补这条断言的过程中，我发现自己写的六条断言<strong>从来没执行过</strong>——它们一直是绿的。</p>
<div class="table-wrap"><table><thead><tr><th>材料条目</th><th>本站实况</th></tr></thead><tbody><tr><td><code>P-009</code>~<code>P-013</code> 五条断言</td><td><strong>第四轮撞编号</strong>。P-009=CRLF/SRI、P-010=103 preload，早分配掉了</td></tr><tr><td><code>!/x-xss-protection/i.test(headers)</code></td><td><strong>和它自己第 1 步矛盾</strong>：第 1 步说「建议设 0」，第 4 步断言「不许存在」</td></tr><tr><td>「先发 Report-Only 跑一周」</td><td>已是 enforcing，不适用</td></tr><tr><td>「第 3 步再上 nonce」</td><td>nonce 2026-10 就在，每请求重生成</td></tr><tr><td>「nonce 不能进共享缓存」</td><td><strong>说对了，本站违反</strong>——但违反是有意的，见第三节</td></tr><tr><td>「<code>can(user, action, resource)</code>」</td><td>需要第三种资源才有意义，现在抽是空壳</td></tr><tr><td>「role 字段允许用户自改」</td><td>本站<strong>没有改资料的接口</strong>，<code>/me</code> 只有 GET</td></tr><tr><td>「<code>base-uri &#39;none&#39;</code>」</td><td>比本站严，<strong>采纳了</strong></td></tr></tbody></table></div>
<h2 id="一-多用户模板-三个候选-缺的是同一件东西"><a class="h-anchor" href="#一-多用户模板-三个候选-缺的是同一件东西">#</a>一、多用户模板：三个候选，缺的是同一件东西</h2>
<p>三个候选的定位很清楚：orboro 是 Astro + D1 + R2 + 服务端高亮，Rin 是 React SPA + 两级 permission，Cloudflare Users Framework 是四表 RBAC。</p>
<p>先说最该看的那条——<strong>orboro 的双表隔离</strong>。管理员表和 member 表分家，member 永远进不了 admin 区。这比「一个字段区分两级」安全，因为它把「提权」从「改一个字段」变成「跨表」。</p>
<p>但把它搬到本站，会先撞上一个问题：</p>
<p><strong>本站的评论区没有账号。</strong> 现在填的是昵称 + 邮箱 + 网站，落库进 <code>comments</code>，不关联任何 user。评论治理靠三层——先审后发（<code>review_status</code>）、IP + 设备双钥匙限额、蜜罐。</p>
<p>加一张 member 表，能封的是「账号」，而评论区里没有账号可封。要让封禁生效，必须先强制登录才能评论——那是<strong>产品决定</strong>，会把「填个名字就能说话」变成「先注册」。这个站从第一天起就不是社区。</p>
<p>所以双表隔离这条，结构是对的，但落点不在评论，在<strong>未来的投稿者</strong>。而投稿现在是走 <code>/submit</code> 待审，投稿者本身不登录。</p>
<p>第二个候选 Rin 的两级 permission，上一轮已经对过账（第 45 篇）：<code>is_admin</code> 0/1 本站就有，<code>isFirst ? 1 : 0</code> 那行也改成 <code>decideAccess()</code> 了。没有可搬的。</p>
<p>第三个 RBAC 四表（<code>roles</code> / <code>permissions</code> / <code>user_roles</code> / <code>role_permissions</code>）——现在的动作只有两种：<strong>能进后台</strong>、<strong>能改自己的文章</strong>。给两种动作建四张表，等于用四张表表达一个布尔值。</p>
<p><code>can(user, action, resource)</code> 也是同一个问题。它现在的实现会是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">function</span> <span class="tok-f">can</span>(user, action, resource) {
  <span class="tok-k">if</span> (action === <span class="tok-s">&#39;admin&#39;</span>) <span class="tok-k">return</span> !!user?.is_admin;
  <span class="tok-k">if</span> (action === <span class="tok-s">&#39;write&#39;</span>) <span class="tok-k">return</span> <span class="tok-f">ownerOrAdmin</span>(user, resource);
  <span class="tok-k">return</span> <span class="tok-k">false</span>;
}</code></pre></div>
<p>一个 if 套两个已经有名字的函数。<code>ownerOrAdmin()</code> 上一轮刚从 8 处散落的裸判定收口（<code>[P-021]</code> 的 AP-15 守着不许再出现），再包一层 <code>can()</code> 只是把 8 个调用点换成 8 个 <code>can(u,&#39;write&#39;,p)</code>，没有减少任何一处需要判断的地方。</p>
<p>材料提的第三个风险——「role 字段允许用户在个人资料里自改」——在本站<strong>不存在</strong>，因为压根没有改资料的接口：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">$ grep -n &quot;path === &#39;/me&#39;&quot; src/api.js
622:  if (path === &#39;/me&#39; &amp;&amp; method === &#39;GET&#39;) {</code></pre></div>
<p>只有 GET。<code>/me</code> 返回自己的整行（含 <code>email</code>、<code>github_id</code>），前端只用来决定要不要显示「后台」入口。没有 PATCH、没有 PUT、没有 <code>Object.keys(body)</code> 动态拼字段。</p>
<p><strong>结论</strong>：这一部分没有该写的代码。硬写出来只是凑数。真要动，前提是先决定「评论要不要账号」——那是个产品问题，做完再谈权限表。</p>
<h2 id="二-csp-四步-三步是既成事实"><a class="h-anchor" href="#二-csp-四步-三步是既成事实">#</a>二、CSP 四步：三步是既成事实</h2>
<p>材料给的四步路径是对的，只是它假设的是「从零开始」。</p>
<div class="table-wrap"><table><thead><tr><th>步骤</th><th>材料</th><th>本站</th></tr></thead><tbody><tr><td>1 集中设头</td><td>写一个 <code>securityHeaders(env)</code></td><td><strong>已有</strong>，<code>src/security.js</code>，40 行</td></tr><tr><td>2 Report-Only 跑一周</td><td>先发 <code>-Report-Only</code> 收报告</td><td><strong>跳过</strong>：2026-10 起就是 enforcing，13 条指令零违规</td></tr><tr><td>3 上 nonce</td><td>16 字节随机，头带引号属性不带</td><td><strong>已上线</strong>，<code>makeNonce()</code> 是 <code>crypto.getRandomValues(new Uint8Array(16))</code>，hex 输出</td></tr><tr><td>4 变成断言</td><td><code>P-009</code>~<code>P-013</code> 五条</td><td>上一轮已做 20 条（<code>P-023</code>~<code>P-027</code>），本轮再加 7 条</td></tr></tbody></table></div>
<p>第 3 步的三条铁律，逐条对：</p>
<p><strong>「16 字节密码学随机、每响应重生成」</strong> —— 符合。<code>makeNonce()</code> 用 <code>crypto.getRandomValues</code>，16 字节 → 32 位 hex。断言里加了一条守它：两次响应的 nonce 必须不同，且必须是 32 位 hex。</p>
<p>材料示例用 <code>btoa(...)</code> 输出 base64。base64 比 hex 短 25%（16 字节 → 22 字符 vs 32 字符），对头大小和每个内联 <code>&lt;script&gt;</code> 属性都有点用，但这点差别在 br 压缩之后基本消失。不改。</p>
<p><strong>「头里 <code>&#39;nonce-xxx&#39;</code> 带引号，HTML 属性 <code>nonce=&quot;xxx&quot;</code> 不带，两处字节必须完全一致」</strong> —— 符合。但这一条<strong>之前没有断言</strong>。如果哪天有人给 <code>applyNonce()</code> 传了另一个 nonce（比如顺手 <code>makeNonce()</code> 一次），结果是：页面所有脚本被 CSP 挡掉，服务器 200，HTML 正常，只有浏览器控制台报错。<strong>从外观看完全正常。</strong></p>
<p>现在有一条守它，注入验证过：把 <code>applyNonce(obfuscateEmail(raw), nonce)</code> 改成 <code>applyNonce(obfuscateEmail(raw), makeNonce())</code>，断言立刻红。</p>
<p><strong>「nonce 过的 HTML 绝不能进共享缓存」</strong> —— 这条本站<strong>违反</strong>。下一节单独说。</p>
<h2 id="三-材料唯一戳中的-nonce-与共享缓存"><a class="h-anchor" href="#三-材料唯一戳中的-nonce-与共享缓存">#</a>三、材料唯一戳中的：nonce 与共享缓存</h2>
<p>实测四种路径的缓存头：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">首页     | cc: public, max-age=0, s-maxage=300, stale-while-revalidate=86400
搜索     | cc: no-store
分页     | cc: no-store
后台     | cc: private, no-store
文章页    | cc: public, max-age=0, s-maxage=300, stale-while-revalidate=86400</code></pre></div>
<p>首页和文章页<strong>在边缘缓存 300 秒，而它们带 nonce</strong>。也就是说同一个 nonce 在 5 分钟窗口内被所有访客共用。404 页也一样，<code>s-maxage=60</code>。</p>
<p>按材料那条通行规则，这是明确的违反。而且这个违反是<strong>故意的</strong>——全站 <code>no-store</code> 会让首屏回到每次回源，而「首屏不回源」是本站反复写的一条立身之本。</p>
<p>既然要缓存，nonce 就必然被共享。这是 CSP 里 <code>nonce</code> 相对 <code>hash</code> 的固有弱点：hash 是内容决定的、天然可缓存；nonce 是响应决定的、缓存即复用。</p>
<p><strong>那为什么还能接受？</strong> 因为 nonce 复用本身不是漏洞。漏洞的完整条件是「<strong>nonce 复用 + 反射面</strong>」：攻击者能在某个可缓存页面上注入一个带正确 nonce 的 <code>&lt;script&gt;</code>，而那个 nonce 对所有访客有效。没有反射面，知道 nonce 也没用。</p>
<p>所以本站的安全性并不来自「nonce 不共享」，而来自另一件事：<strong>可缓存页面零反射面</strong>。凡是回显用户输入的地方，一律 <code>no-store</code>：</p>
<ul><li>搜索词、分页 → <code>harden()</code> 的 <code>search</code> 分支，双层 <code>no-store</code>（<code>cache-control</code> + <code>cdn-cache-control</code>）</li><li>后台 → <code>isAdminPath</code> 分支，<code>private, no-store</code></li></ul>
<p>这两条上一轮就写了。但<strong>「路径参数」这一层之前没查过</strong>——<code>isPagePath</code> 里含 <code>/tag/</code> <code>/cat/</code> <code>/p/</code> <code>/series/</code>，这些是 path 不是 query，<code>!url.search</code> 挡不住。实测：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">$ curl -sI &quot;https://exia.de5.net/tag/zzz-nonexistent-9271&quot;
status=404 cc=[public, max-age=0, s-maxage=60]

$ curl -s &quot;https://exia.de5.net/tag/%3Cscript%3Ealert(1)%3C%2Fscript%3E&quot; | grep -c &quot;alert(1)&quot;
0</code></pre></div>
<p>不存在的标签返回 404，<strong>不回显注入串</strong>。404 页有 60 秒的边缘缓存，但因为零回显，那 60 秒里共享的 nonce 没有可利用的地方。</p>
<p>这就是「缓存 + nonce」能并存的实际原因：<strong>不是 nonce 安全，是反射面为零</strong>。</p>
<p>补了 7 条断言（<code>[P-028]</code>）把这个边界钉住：</p>
<div class="table-wrap"><table><thead><tr><th>断言</th><th>守什么</th></tr></thead><tbody><tr><td>带 query 三种（<code>?q=</code> <code>?page=</code> <code>?utm_source=</code>）必须双层 no-store</td><td>反射面入口</td></tr><tr><td><code>/admin</code> <code>/editor</code> 必须 <code>private, no-store</code> + <code>cdn-cache-control</code></td><td>后台不进任何缓存</td></tr><tr><td>CSP 里的 nonce === HTML 里每个 <code>nonce=</code> 属性</td><td>材料铁律 2</td></tr><tr><td>nonce 是 32 位 hex 且两次响应不同</td><td>材料铁律 1</td></tr><tr><td><code>cacheable</code> 源码必须含 <code>!url.search</code></td><td>防回退（元断言）</td></tr><tr><td><strong>可缓存的 HTML 仍然带 nonce</strong>（反方向）</td><td>这是既定设计，改动需同步本文</td></tr></tbody></table></div>
<p>最后一条是故意写反的：它守的不是「对」，是「这是有意的」。哪天有人把可缓存页面的 nonce 摘掉改回 <code>&#39;self&#39;</code>，这条会红，提醒同步删掉本文这一节。</p>
<h2 id="四-我写的六条断言-从来没执行过"><a class="h-anchor" href="#四-我写的六条断言-从来没执行过">#</a>四、我写的六条断言，从来没执行过</h2>
<p>这是本轮真正的发现，而且不是材料指出来的。</p>
<p>写完 <code>[P-028]</code> 那六条，跑一遍：27/27 全绿。按规矩做注入验证——把 <code>harden()</code> 里搜索分支的两行 <code>no-store</code> 换回 <code>s-maxage=300</code>。</p>
<p><strong>没红。</strong></p>
<p>再注入两处：<code>applyNonce</code> 传另一个 nonce、后台去掉 <code>private</code>。<strong>都没红。</strong></p>
<p>去看 <code>t()</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">function</span> <span class="tok-f">t</span>(name, fn) {
  cases.<span class="tok-f">push</span>(name);
  <span class="tok-k">try</span> {
    <span class="tok-f">fn</span>();          <span class="tok-c">// ← async 用例在这里返回一个 Promise</span>
    pass++;
    console.<span class="tok-f">log</span>(<span class="tok-s">`  ok  ${name}`</span>);
  } <span class="tok-k">catch</span> (e) {    <span class="tok-c">// ← rejected promise 进不了这里</span>
    ...
  }
}</code></pre></div>
<p>那六条用例是 <code>async</code> 的（要 <code>await harden(...)</code>）。<code>fn()</code> 返回一个 rejected promise，同步的 <code>try/catch</code> 抓不到它。异常被吞掉，<code>pass++</code> 照常执行，输出照常是 <code>ok</code>。</p>
<p><strong>六条断言从来没有执行过判断。</strong> 它们在任何情况下都是绿的——包括该红的时候。</p>
<p>这比上一轮记的 P-019（快照跟着被测代码一起坏）更隐蔽：那一次人还能通过读代码起疑；这一次<strong>断言在语法层面就失效了</strong>，输出里全是 ok，看不出任何异常。</p>
<p>修法是把 <code>t</code> 改成 <code>async</code>、调用处全部 <code>await</code>。改完四处注入全部变红：</p>
<div class="table-wrap"><table><thead><tr><th>注入</th><th>修前</th><th>修后</th></tr></thead><tbody><tr><td>搜索页不再 no-store</td><td>0 FAIL（绿）</td><td>1 FAIL</td></tr><tr><td><code>applyNonce</code> 换另一个 nonce</td><td>0 FAIL（绿）</td><td>1 FAIL</td></tr><tr><td>删掉 <code>!url.search</code></td><td>1 FAIL</td><td>1 FAIL</td></tr><tr><td>后台去掉 <code>private</code></td><td>0 FAIL（绿）</td><td>1 FAIL</td></tr></tbody></table></div>
<p>第三行是同步用例，只有它一直是有效的——这也正是事后能看出问题的线索：四处注入三处不红，说明红的那个不是因为断言对，是因为它恰好是同步的。</p>
<p>补了一条元断言 <code>[P-029]</code>：读自身源码，要求 <code>t()</code> 是 <code>async</code>、<code>await t(...)</code> ≥ 20 处。把 <code>t</code> 改回同步，脚本<strong>直接崩</strong>（Node 15+ 里未处理的 promise rejection 是抛错退出），而不是变成静默绿。</p>
<p><code>[P-029]</code> 守得住「不要退回旧写法」，守不住「新写的用例忘了 await」。后者只能靠同一条规矩：<strong>新写一条断言，先把它该抓的东西改坏一次，看着它红，再改回来。</strong> 没有别的办法。</p>
<h2 id="五-唯一采纳的收紧-base-uri-从-self-到-none"><a class="h-anchor" href="#五-唯一采纳的收紧-base-uri-从-self-到-none">#</a>五、唯一采纳的收紧：<code>base-uri</code> 从 <code>&#39;self&#39;</code> 到 <code>&#39;none&#39;</code></h2>
<p>材料给的第 1 步代码里写 <code>base-uri &#39;none&#39;</code>，本站是 <code>&#39;self&#39;</code>。查了一遍：源码和 47 篇文章里没有任何 <code>&lt;base&gt;</code> 标签。</p>
<p>那 <code>&#39;self&#39;</code> 留着的唯一作用是<strong>给注入的 <code>&lt;base href&gt;</code> 留一个合法位置</strong>。收紧到 <code>&#39;none&#39;</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* &#39;none&#39; 而不是 &#39;self&#39;：全站没有任何 &lt;base&gt; 标签（源码与 47 篇文章都不含），
   base 的合法用途为零，剩下的只有「被注入一个 &lt;base href&gt; 改掉所有相对链接」。
   CSP 是最后一道，就该按「前面全失守」写 —— 收紧到 none 零成本。 */</span>
<span class="tok-s">&quot;base-uri &#39;none&#39;&quot;</span>,</code></pre></div>
<p>断言也同步收紧：从「存在且不是 <code>*</code>」改成「必须是 <code>&#39;none&#39;</code>」。原来那条太宽松，<code>&#39;self&#39;</code> 能过。</p>
<h2 id="六-编号第四轮撞车"><a class="h-anchor" href="#六-编号第四轮撞车">#</a>六、编号第四轮撞车</h2>
<p>材料给：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">check(&#39;P-009&#39;, &#39;CSP 存在&#39;, ...)
check(&#39;P-010&#39;, &#39;CSP 放行 Turnstile&#39;, ...)
check(&#39;P-011&#39;, &#39;nosniff 存在&#39;, ...)
check(&#39;P-012&#39;, &#39;无 X-XSS-Protection&#39;, ...)
check(&#39;P-013&#39;, &#39;cookie 含 HttpOnly&#39;, ...)</code></pre></div>
<p><code>P-009</code> 是 CRLF/SRI，<code>P-010</code> 是 103 Early Hints 的 preload 版本号。这是<strong>第四轮</strong>给这两个编号了。</p>
<p>而且 <code>P-012</code> 那条断言和材料自己第 1 步矛盾：第 1 步说「<code>X-XSS-Protection</code> 建议设 0」，第 4 步断言 <code>!/x-xss-protection/i.test(headers)</code>——不许这个头存在。上一轮已经论证过：<strong>必须显式设 <code>0</code>，不能靠不设</strong>，因为不设时旧引擎走自己的默认行为。按 <code>P-012</code> 那条断言写，等于把上一轮刚修的东西又拆掉。</p>
<p>五条的具体内容早就被覆盖了：</p>
<div class="table-wrap"><table><thead><tr><th>材料断言</th><th>现在在哪</th></tr></thead><tbody><tr><td>CSP 存在</td><td><code>[P-025]</code> 九条里的第一条</td></tr><tr><td>CSP 放行 Turnstile</td><td><code>[P-020]</code> 三处放行 + <code>[P-025]</code> 反向「未配时零放行」</td></tr><tr><td>nosniff 存在</td><td><code>[P-023]</code></td></tr><tr><td>无 X-XSS-Protection</td><td><code>[P-024]</code> —— <strong>但要求是 <code>0</code>，不是「不存在」</strong></td></tr><tr><td>cookie 含 HttpOnly</td><td><code>[P-026]</code></td></tr></tbody></table></div>
<p>对账现 29 条全绿。</p>
<h2 id="明说的没做"><a class="h-anchor" href="#明说的没做">#</a>明说的没做</h2>
<ol><li><strong>多用户权限一行没动。</strong> 不是不想做，是做完没有用——评论没账号，封禁无对象。要动先决定「评论要不要登录」，那是产品决定。</li><li><strong>nonce 与共享缓存共存没改。</strong> 改成全站 <code>no-store</code> 能彻底消掉这个理论缺口，代价是首屏回源；改成 hash 则要预先算出所有内联脚本（analytics tag 和邮件解码脚本是动态拼的，算不出来）。继续保持现状，靠「可缓存页面零反射面」兜着。</li><li><strong><code>img-src</code> 仍比 OWASP 多一个 <code>https:</code></strong>，与上一轮同一条理由：外链图。收紧要先迁图。</li><li><strong><code>/tag/&lt;任意&gt;</code> 仍会写一条 60 秒的 404 缓存。</strong> 零回显所以不构成 XSS 面，但确实可以用不重复的路径灌一批 60 秒条目。上限是 60 秒窗口内的请求量，不像 <code>?q=</code> 那样能无限堆积——后者已经 <code>no-store</code>。</li><li><strong><code>check-live</code> 上一轮加的 4 条断言还是红的</strong>，因为 <code>x-xss-protection: 0</code> 和这一轮的 <code>base-uri &#39;none&#39;</code> 都还没部署。线上现在跑的仍是旧代码。</li></ol>', '', 'teardown', '同步 t() 吞掉 async 用例的 rejection，六条断言在原版与三处注入下全绿，靠注入才发现。这是本轮最关键的修复：t() 改 async、26 处调用补 await。nonce 与 s-maxage=300 并存是故意的，安全性来自"可缓存页面零反射面"——/tag/<script> 实测 404 零回显。base-uri 从 self 收到 none。',
        '', 0, 0, 0, 1, '2027-08-11 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '六条断言一直是绿的，因为它们从来没执行过', content = '## 结论

两个问题分开答，但都不是改代码就能了事的。

**多用户模板**：三个候选都不适合。不是模板差，是**本站的评论是匿名的**——加一张 member 表对匿名评论零作用。要让它有效，得先做「登录才能评论」这个产品决定。那是产品问题，不是权限架构问题。

**CSP 四步**：第 1 步上一轮刚做完，第 2 步（Report-Only）不适用，第 3 步（nonce）2026-10 就上线了，第 4 步的编号又撞了。四步里三步是既成事实。

但材料里**有一条真的戳中了**：nonce 与共享缓存。而在补这条断言的过程中，我发现自己写的六条断言**从来没执行过**——它们一直是绿的。

| 材料条目 | 本站实况 |
|---|---|
| `P-009`~`P-013` 五条断言 | **第四轮撞编号**。P-009=CRLF/SRI、P-010=103 preload，早分配掉了 |
| `!/x-xss-protection/i.test(headers)` | **和它自己第 1 步矛盾**：第 1 步说「建议设 0」，第 4 步断言「不许存在」 |
| 「先发 Report-Only 跑一周」 | 已是 enforcing，不适用 |
| 「第 3 步再上 nonce」 | nonce 2026-10 就在，每请求重生成 |
| 「nonce 不能进共享缓存」 | **说对了，本站违反**——但违反是有意的，见第三节 |
| 「`can(user, action, resource)`」 | 需要第三种资源才有意义，现在抽是空壳 |
| 「role 字段允许用户自改」 | 本站**没有改资料的接口**，`/me` 只有 GET |
| 「`base-uri ''none''`」 | 比本站严，**采纳了** |

## 一、多用户模板：三个候选，缺的是同一件东西

三个候选的定位很清楚：orboro 是 Astro + D1 + R2 + 服务端高亮，Rin 是 React SPA + 两级 permission，Cloudflare Users Framework 是四表 RBAC。

先说最该看的那条——**orboro 的双表隔离**。管理员表和 member 表分家，member 永远进不了 admin 区。这比「一个字段区分两级」安全，因为它把「提权」从「改一个字段」变成「跨表」。

但把它搬到本站，会先撞上一个问题：

**本站的评论区没有账号。** 现在填的是昵称 + 邮箱 + 网站，落库进 `comments`，不关联任何 user。评论治理靠三层——先审后发（`review_status`）、IP + 设备双钥匙限额、蜜罐。

加一张 member 表，能封的是「账号」，而评论区里没有账号可封。要让封禁生效，必须先强制登录才能评论——那是**产品决定**，会把「填个名字就能说话」变成「先注册」。这个站从第一天起就不是社区。

所以双表隔离这条，结构是对的，但落点不在评论，在**未来的投稿者**。而投稿现在是走 `/submit` 待审，投稿者本身不登录。

第二个候选 Rin 的两级 permission，上一轮已经对过账（第 45 篇）：`is_admin` 0/1 本站就有，`isFirst ? 1 : 0` 那行也改成 `decideAccess()` 了。没有可搬的。

第三个 RBAC 四表（`roles` / `permissions` / `user_roles` / `role_permissions`）——现在的动作只有两种：**能进后台**、**能改自己的文章**。给两种动作建四张表，等于用四张表表达一个布尔值。

`can(user, action, resource)` 也是同一个问题。它现在的实现会是：

```js
function can(user, action, resource) {
  if (action === ''admin'') return !!user?.is_admin;
  if (action === ''write'') return ownerOrAdmin(user, resource);
  return false;
}
```

一个 if 套两个已经有名字的函数。`ownerOrAdmin()` 上一轮刚从 8 处散落的裸判定收口（`[P-021]` 的 AP-15 守着不许再出现），再包一层 `can()` 只是把 8 个调用点换成 8 个 `can(u,''write'',p)`，没有减少任何一处需要判断的地方。

材料提的第三个风险——「role 字段允许用户在个人资料里自改」——在本站**不存在**，因为压根没有改资料的接口：

```
$ grep -n "path === ''/me''" src/api.js
622:  if (path === ''/me'' && method === ''GET'') {
```

只有 GET。`/me` 返回自己的整行（含 `email`、`github_id`），前端只用来决定要不要显示「后台」入口。没有 PATCH、没有 PUT、没有 `Object.keys(body)` 动态拼字段。

**结论**：这一部分没有该写的代码。硬写出来只是凑数。真要动，前提是先决定「评论要不要账号」——那是个产品问题，做完再谈权限表。

## 二、CSP 四步：三步是既成事实

材料给的四步路径是对的，只是它假设的是「从零开始」。

| 步骤 | 材料 | 本站 |
|---|---|---|
| 1 集中设头 | 写一个 `securityHeaders(env)` | **已有**，`src/security.js`，40 行 |
| 2 Report-Only 跑一周 | 先发 `-Report-Only` 收报告 | **跳过**：2026-10 起就是 enforcing，13 条指令零违规 |
| 3 上 nonce | 16 字节随机，头带引号属性不带 | **已上线**，`makeNonce()` 是 `crypto.getRandomValues(new Uint8Array(16))`，hex 输出 |
| 4 变成断言 | `P-009`~`P-013` 五条 | 上一轮已做 20 条（`P-023`~`P-027`），本轮再加 7 条 |

第 3 步的三条铁律，逐条对：

**「16 字节密码学随机、每响应重生成」** —— 符合。`makeNonce()` 用 `crypto.getRandomValues`，16 字节 → 32 位 hex。断言里加了一条守它：两次响应的 nonce 必须不同，且必须是 32 位 hex。

材料示例用 `btoa(...)` 输出 base64。base64 比 hex 短 25%（16 字节 → 22 字符 vs 32 字符），对头大小和每个内联 `<script>` 属性都有点用，但这点差别在 br 压缩之后基本消失。不改。

**「头里 `''nonce-xxx''` 带引号，HTML 属性 `nonce="xxx"` 不带，两处字节必须完全一致」** —— 符合。但这一条**之前没有断言**。如果哪天有人给 `applyNonce()` 传了另一个 nonce（比如顺手 `makeNonce()` 一次），结果是：页面所有脚本被 CSP 挡掉，服务器 200，HTML 正常，只有浏览器控制台报错。**从外观看完全正常。**

现在有一条守它，注入验证过：把 `applyNonce(obfuscateEmail(raw), nonce)` 改成 `applyNonce(obfuscateEmail(raw), makeNonce())`，断言立刻红。

**「nonce 过的 HTML 绝不能进共享缓存」** —— 这条本站**违反**。下一节单独说。

## 三、材料唯一戳中的：nonce 与共享缓存

实测四种路径的缓存头：

```
首页     | cc: public, max-age=0, s-maxage=300, stale-while-revalidate=86400
搜索     | cc: no-store
分页     | cc: no-store
后台     | cc: private, no-store
文章页    | cc: public, max-age=0, s-maxage=300, stale-while-revalidate=86400
```

首页和文章页**在边缘缓存 300 秒，而它们带 nonce**。也就是说同一个 nonce 在 5 分钟窗口内被所有访客共用。404 页也一样，`s-maxage=60`。

按材料那条通行规则，这是明确的违反。而且这个违反是**故意的**——全站 `no-store` 会让首屏回到每次回源，而「首屏不回源」是本站反复写的一条立身之本。

既然要缓存，nonce 就必然被共享。这是 CSP 里 `nonce` 相对 `hash` 的固有弱点：hash 是内容决定的、天然可缓存；nonce 是响应决定的、缓存即复用。

**那为什么还能接受？** 因为 nonce 复用本身不是漏洞。漏洞的完整条件是「**nonce 复用 + 反射面**」：攻击者能在某个可缓存页面上注入一个带正确 nonce 的 `<script>`，而那个 nonce 对所有访客有效。没有反射面，知道 nonce 也没用。

所以本站的安全性并不来自「nonce 不共享」，而来自另一件事：**可缓存页面零反射面**。凡是回显用户输入的地方，一律 `no-store`：

- 搜索词、分页 → `harden()` 的 `search` 分支，双层 `no-store`（`cache-control` + `cdn-cache-control`）
- 后台 → `isAdminPath` 分支，`private, no-store`

这两条上一轮就写了。但**「路径参数」这一层之前没查过**——`isPagePath` 里含 `/tag/` `/cat/` `/p/` `/series/`，这些是 path 不是 query，`!url.search` 挡不住。实测：

```
$ curl -sI "https://exia.de5.net/tag/zzz-nonexistent-9271"
status=404 cc=[public, max-age=0, s-maxage=60]

$ curl -s "https://exia.de5.net/tag/%3Cscript%3Ealert(1)%3C%2Fscript%3E" | grep -c "alert(1)"
0
```

不存在的标签返回 404，**不回显注入串**。404 页有 60 秒的边缘缓存，但因为零回显，那 60 秒里共享的 nonce 没有可利用的地方。

这就是「缓存 + nonce」能并存的实际原因：**不是 nonce 安全，是反射面为零**。

补了 7 条断言（`[P-028]`）把这个边界钉住：

| 断言 | 守什么 |
|---|---|
| 带 query 三种（`?q=` `?page=` `?utm_source=`）必须双层 no-store | 反射面入口 |
| `/admin` `/editor` 必须 `private, no-store` + `cdn-cache-control` | 后台不进任何缓存 |
| CSP 里的 nonce === HTML 里每个 `nonce=` 属性 | 材料铁律 2 |
| nonce 是 32 位 hex 且两次响应不同 | 材料铁律 1 |
| `cacheable` 源码必须含 `!url.search` | 防回退（元断言） |
| **可缓存的 HTML 仍然带 nonce**（反方向） | 这是既定设计，改动需同步本文 |

最后一条是故意写反的：它守的不是「对」，是「这是有意的」。哪天有人把可缓存页面的 nonce 摘掉改回 `''self''`，这条会红，提醒同步删掉本文这一节。

## 四、我写的六条断言，从来没执行过

这是本轮真正的发现，而且不是材料指出来的。

写完 `[P-028]` 那六条，跑一遍：27/27 全绿。按规矩做注入验证——把 `harden()` 里搜索分支的两行 `no-store` 换回 `s-maxage=300`。

**没红。**

再注入两处：`applyNonce` 传另一个 nonce、后台去掉 `private`。**都没红。**

去看 `t()`：

```js
function t(name, fn) {
  cases.push(name);
  try {
    fn();          // ← async 用例在这里返回一个 Promise
    pass++;
    console.log(`  ok  ${name}`);
  } catch (e) {    // ← rejected promise 进不了这里
    ...
  }
}
```

那六条用例是 `async` 的（要 `await harden(...)`）。`fn()` 返回一个 rejected promise，同步的 `try/catch` 抓不到它。异常被吞掉，`pass++` 照常执行，输出照常是 `ok`。

**六条断言从来没有执行过判断。** 它们在任何情况下都是绿的——包括该红的时候。

这比上一轮记的 P-019（快照跟着被测代码一起坏）更隐蔽：那一次人还能通过读代码起疑；这一次**断言在语法层面就失效了**，输出里全是 ok，看不出任何异常。

修法是把 `t` 改成 `async`、调用处全部 `await`。改完四处注入全部变红：

| 注入 | 修前 | 修后 |
|---|---|---|
| 搜索页不再 no-store | 0 FAIL（绿） | 1 FAIL |
| `applyNonce` 换另一个 nonce | 0 FAIL（绿） | 1 FAIL |
| 删掉 `!url.search` | 1 FAIL | 1 FAIL |
| 后台去掉 `private` | 0 FAIL（绿） | 1 FAIL |

第三行是同步用例，只有它一直是有效的——这也正是事后能看出问题的线索：四处注入三处不红，说明红的那个不是因为断言对，是因为它恰好是同步的。

补了一条元断言 `[P-029]`：读自身源码，要求 `t()` 是 `async`、`await t(...)` ≥ 20 处。把 `t` 改回同步，脚本**直接崩**（Node 15+ 里未处理的 promise rejection 是抛错退出），而不是变成静默绿。

`[P-029]` 守得住「不要退回旧写法」，守不住「新写的用例忘了 await」。后者只能靠同一条规矩：**新写一条断言，先把它该抓的东西改坏一次，看着它红，再改回来。** 没有别的办法。

## 五、唯一采纳的收紧：`base-uri` 从 `''self''` 到 `''none''`

材料给的第 1 步代码里写 `base-uri ''none''`，本站是 `''self''`。查了一遍：源码和 47 篇文章里没有任何 `<base>` 标签。

那 `''self''` 留着的唯一作用是**给注入的 `<base href>` 留一个合法位置**。收紧到 `''none''`：

```js
/* ''none'' 而不是 ''self''：全站没有任何 <base> 标签（源码与 47 篇文章都不含），
   base 的合法用途为零，剩下的只有「被注入一个 <base href> 改掉所有相对链接」。
   CSP 是最后一道，就该按「前面全失守」写 —— 收紧到 none 零成本。 */
"base-uri ''none''",
```

断言也同步收紧：从「存在且不是 `*`」改成「必须是 `''none''`」。原来那条太宽松，`''self''` 能过。

## 六、编号第四轮撞车

材料给：

```
check(''P-009'', ''CSP 存在'', ...)
check(''P-010'', ''CSP 放行 Turnstile'', ...)
check(''P-011'', ''nosniff 存在'', ...)
check(''P-012'', ''无 X-XSS-Protection'', ...)
check(''P-013'', ''cookie 含 HttpOnly'', ...)
```

`P-009` 是 CRLF/SRI，`P-010` 是 103 Early Hints 的 preload 版本号。这是**第四轮**给这两个编号了。

而且 `P-012` 那条断言和材料自己第 1 步矛盾：第 1 步说「`X-XSS-Protection` 建议设 0」，第 4 步断言 `!/x-xss-protection/i.test(headers)`——不许这个头存在。上一轮已经论证过：**必须显式设 `0`，不能靠不设**，因为不设时旧引擎走自己的默认行为。按 `P-012` 那条断言写，等于把上一轮刚修的东西又拆掉。

五条的具体内容早就被覆盖了：

| 材料断言 | 现在在哪 |
|---|---|
| CSP 存在 | `[P-025]` 九条里的第一条 |
| CSP 放行 Turnstile | `[P-020]` 三处放行 + `[P-025]` 反向「未配时零放行」 |
| nosniff 存在 | `[P-023]` |
| 无 X-XSS-Protection | `[P-024]` —— **但要求是 `0`，不是「不存在」** |
| cookie 含 HttpOnly | `[P-026]` |

对账现 29 条全绿。

## 明说的没做

1. **多用户权限一行没动。** 不是不想做，是做完没有用——评论没账号，封禁无对象。要动先决定「评论要不要登录」，那是产品决定。
2. **nonce 与共享缓存共存没改。** 改成全站 `no-store` 能彻底消掉这个理论缺口，代价是首屏回源；改成 hash 则要预先算出所有内联脚本（analytics tag 和邮件解码脚本是动态拼的，算不出来）。继续保持现状，靠「可缓存页面零反射面」兜着。
3. **`img-src` 仍比 OWASP 多一个 `https:`**，与上一轮同一条理由：外链图。收紧要先迁图。
4. **`/tag/<任意>` 仍会写一条 60 秒的 404 缓存。** 零回显所以不构成 XSS 面，但确实可以用不重复的路径灌一批 60 秒条目。上限是 60 秒窗口内的请求量，不像 `?q=` 那样能无限堆积——后者已经 `no-store`。
5. **`check-live` 上一轮加的 4 条断言还是红的**，因为 `x-xss-protection: 0` 和这一轮的 `base-uri ''none''` 都还没部署。线上现在跑的仍是旧代码。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>两个问题分开答，但都不是改代码就能了事的。</p>
<p><strong>多用户模板</strong>：三个候选都不适合。不是模板差，是<strong>本站的评论是匿名的</strong>——加一张 member 表对匿名评论零作用。要让它有效，得先做「登录才能评论」这个产品决定。那是产品问题，不是权限架构问题。</p>
<p><strong>CSP 四步</strong>：第 1 步上一轮刚做完，第 2 步（Report-Only）不适用，第 3 步（nonce）2026-10 就上线了，第 4 步的编号又撞了。四步里三步是既成事实。</p>
<p>但材料里<strong>有一条真的戳中了</strong>：nonce 与共享缓存。而在补这条断言的过程中，我发现自己写的六条断言<strong>从来没执行过</strong>——它们一直是绿的。</p>
<div class="table-wrap"><table><thead><tr><th>材料条目</th><th>本站实况</th></tr></thead><tbody><tr><td><code>P-009</code>~<code>P-013</code> 五条断言</td><td><strong>第四轮撞编号</strong>。P-009=CRLF/SRI、P-010=103 preload，早分配掉了</td></tr><tr><td><code>!/x-xss-protection/i.test(headers)</code></td><td><strong>和它自己第 1 步矛盾</strong>：第 1 步说「建议设 0」，第 4 步断言「不许存在」</td></tr><tr><td>「先发 Report-Only 跑一周」</td><td>已是 enforcing，不适用</td></tr><tr><td>「第 3 步再上 nonce」</td><td>nonce 2026-10 就在，每请求重生成</td></tr><tr><td>「nonce 不能进共享缓存」</td><td><strong>说对了，本站违反</strong>——但违反是有意的，见第三节</td></tr><tr><td>「<code>can(user, action, resource)</code>」</td><td>需要第三种资源才有意义，现在抽是空壳</td></tr><tr><td>「role 字段允许用户自改」</td><td>本站<strong>没有改资料的接口</strong>，<code>/me</code> 只有 GET</td></tr><tr><td>「<code>base-uri &#39;none&#39;</code>」</td><td>比本站严，<strong>采纳了</strong></td></tr></tbody></table></div>
<h2 id="一-多用户模板-三个候选-缺的是同一件东西"><a class="h-anchor" href="#一-多用户模板-三个候选-缺的是同一件东西">#</a>一、多用户模板：三个候选，缺的是同一件东西</h2>
<p>三个候选的定位很清楚：orboro 是 Astro + D1 + R2 + 服务端高亮，Rin 是 React SPA + 两级 permission，Cloudflare Users Framework 是四表 RBAC。</p>
<p>先说最该看的那条——<strong>orboro 的双表隔离</strong>。管理员表和 member 表分家，member 永远进不了 admin 区。这比「一个字段区分两级」安全，因为它把「提权」从「改一个字段」变成「跨表」。</p>
<p>但把它搬到本站，会先撞上一个问题：</p>
<p><strong>本站的评论区没有账号。</strong> 现在填的是昵称 + 邮箱 + 网站，落库进 <code>comments</code>，不关联任何 user。评论治理靠三层——先审后发（<code>review_status</code>）、IP + 设备双钥匙限额、蜜罐。</p>
<p>加一张 member 表，能封的是「账号」，而评论区里没有账号可封。要让封禁生效，必须先强制登录才能评论——那是<strong>产品决定</strong>，会把「填个名字就能说话」变成「先注册」。这个站从第一天起就不是社区。</p>
<p>所以双表隔离这条，结构是对的，但落点不在评论，在<strong>未来的投稿者</strong>。而投稿现在是走 <code>/submit</code> 待审，投稿者本身不登录。</p>
<p>第二个候选 Rin 的两级 permission，上一轮已经对过账（第 45 篇）：<code>is_admin</code> 0/1 本站就有，<code>isFirst ? 1 : 0</code> 那行也改成 <code>decideAccess()</code> 了。没有可搬的。</p>
<p>第三个 RBAC 四表（<code>roles</code> / <code>permissions</code> / <code>user_roles</code> / <code>role_permissions</code>）——现在的动作只有两种：<strong>能进后台</strong>、<strong>能改自己的文章</strong>。给两种动作建四张表，等于用四张表表达一个布尔值。</p>
<p><code>can(user, action, resource)</code> 也是同一个问题。它现在的实现会是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">function</span> <span class="tok-f">can</span>(user, action, resource) {
  <span class="tok-k">if</span> (action === <span class="tok-s">&#39;admin&#39;</span>) <span class="tok-k">return</span> !!user?.is_admin;
  <span class="tok-k">if</span> (action === <span class="tok-s">&#39;write&#39;</span>) <span class="tok-k">return</span> <span class="tok-f">ownerOrAdmin</span>(user, resource);
  <span class="tok-k">return</span> <span class="tok-k">false</span>;
}</code></pre></div>
<p>一个 if 套两个已经有名字的函数。<code>ownerOrAdmin()</code> 上一轮刚从 8 处散落的裸判定收口（<code>[P-021]</code> 的 AP-15 守着不许再出现），再包一层 <code>can()</code> 只是把 8 个调用点换成 8 个 <code>can(u,&#39;write&#39;,p)</code>，没有减少任何一处需要判断的地方。</p>
<p>材料提的第三个风险——「role 字段允许用户在个人资料里自改」——在本站<strong>不存在</strong>，因为压根没有改资料的接口：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">$ grep -n &quot;path === &#39;/me&#39;&quot; src/api.js
622:  if (path === &#39;/me&#39; &amp;&amp; method === &#39;GET&#39;) {</code></pre></div>
<p>只有 GET。<code>/me</code> 返回自己的整行（含 <code>email</code>、<code>github_id</code>），前端只用来决定要不要显示「后台」入口。没有 PATCH、没有 PUT、没有 <code>Object.keys(body)</code> 动态拼字段。</p>
<p><strong>结论</strong>：这一部分没有该写的代码。硬写出来只是凑数。真要动，前提是先决定「评论要不要账号」——那是个产品问题，做完再谈权限表。</p>
<h2 id="二-csp-四步-三步是既成事实"><a class="h-anchor" href="#二-csp-四步-三步是既成事实">#</a>二、CSP 四步：三步是既成事实</h2>
<p>材料给的四步路径是对的，只是它假设的是「从零开始」。</p>
<div class="table-wrap"><table><thead><tr><th>步骤</th><th>材料</th><th>本站</th></tr></thead><tbody><tr><td>1 集中设头</td><td>写一个 <code>securityHeaders(env)</code></td><td><strong>已有</strong>，<code>src/security.js</code>，40 行</td></tr><tr><td>2 Report-Only 跑一周</td><td>先发 <code>-Report-Only</code> 收报告</td><td><strong>跳过</strong>：2026-10 起就是 enforcing，13 条指令零违规</td></tr><tr><td>3 上 nonce</td><td>16 字节随机，头带引号属性不带</td><td><strong>已上线</strong>，<code>makeNonce()</code> 是 <code>crypto.getRandomValues(new Uint8Array(16))</code>，hex 输出</td></tr><tr><td>4 变成断言</td><td><code>P-009</code>~<code>P-013</code> 五条</td><td>上一轮已做 20 条（<code>P-023</code>~<code>P-027</code>），本轮再加 7 条</td></tr></tbody></table></div>
<p>第 3 步的三条铁律，逐条对：</p>
<p><strong>「16 字节密码学随机、每响应重生成」</strong> —— 符合。<code>makeNonce()</code> 用 <code>crypto.getRandomValues</code>，16 字节 → 32 位 hex。断言里加了一条守它：两次响应的 nonce 必须不同，且必须是 32 位 hex。</p>
<p>材料示例用 <code>btoa(...)</code> 输出 base64。base64 比 hex 短 25%（16 字节 → 22 字符 vs 32 字符），对头大小和每个内联 <code>&lt;script&gt;</code> 属性都有点用，但这点差别在 br 压缩之后基本消失。不改。</p>
<p><strong>「头里 <code>&#39;nonce-xxx&#39;</code> 带引号，HTML 属性 <code>nonce=&quot;xxx&quot;</code> 不带，两处字节必须完全一致」</strong> —— 符合。但这一条<strong>之前没有断言</strong>。如果哪天有人给 <code>applyNonce()</code> 传了另一个 nonce（比如顺手 <code>makeNonce()</code> 一次），结果是：页面所有脚本被 CSP 挡掉，服务器 200，HTML 正常，只有浏览器控制台报错。<strong>从外观看完全正常。</strong></p>
<p>现在有一条守它，注入验证过：把 <code>applyNonce(obfuscateEmail(raw), nonce)</code> 改成 <code>applyNonce(obfuscateEmail(raw), makeNonce())</code>，断言立刻红。</p>
<p><strong>「nonce 过的 HTML 绝不能进共享缓存」</strong> —— 这条本站<strong>违反</strong>。下一节单独说。</p>
<h2 id="三-材料唯一戳中的-nonce-与共享缓存"><a class="h-anchor" href="#三-材料唯一戳中的-nonce-与共享缓存">#</a>三、材料唯一戳中的：nonce 与共享缓存</h2>
<p>实测四种路径的缓存头：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">首页     | cc: public, max-age=0, s-maxage=300, stale-while-revalidate=86400
搜索     | cc: no-store
分页     | cc: no-store
后台     | cc: private, no-store
文章页    | cc: public, max-age=0, s-maxage=300, stale-while-revalidate=86400</code></pre></div>
<p>首页和文章页<strong>在边缘缓存 300 秒，而它们带 nonce</strong>。也就是说同一个 nonce 在 5 分钟窗口内被所有访客共用。404 页也一样，<code>s-maxage=60</code>。</p>
<p>按材料那条通行规则，这是明确的违反。而且这个违反是<strong>故意的</strong>——全站 <code>no-store</code> 会让首屏回到每次回源，而「首屏不回源」是本站反复写的一条立身之本。</p>
<p>既然要缓存，nonce 就必然被共享。这是 CSP 里 <code>nonce</code> 相对 <code>hash</code> 的固有弱点：hash 是内容决定的、天然可缓存；nonce 是响应决定的、缓存即复用。</p>
<p><strong>那为什么还能接受？</strong> 因为 nonce 复用本身不是漏洞。漏洞的完整条件是「<strong>nonce 复用 + 反射面</strong>」：攻击者能在某个可缓存页面上注入一个带正确 nonce 的 <code>&lt;script&gt;</code>，而那个 nonce 对所有访客有效。没有反射面，知道 nonce 也没用。</p>
<p>所以本站的安全性并不来自「nonce 不共享」，而来自另一件事：<strong>可缓存页面零反射面</strong>。凡是回显用户输入的地方，一律 <code>no-store</code>：</p>
<ul><li>搜索词、分页 → <code>harden()</code> 的 <code>search</code> 分支，双层 <code>no-store</code>（<code>cache-control</code> + <code>cdn-cache-control</code>）</li><li>后台 → <code>isAdminPath</code> 分支，<code>private, no-store</code></li></ul>
<p>这两条上一轮就写了。但<strong>「路径参数」这一层之前没查过</strong>——<code>isPagePath</code> 里含 <code>/tag/</code> <code>/cat/</code> <code>/p/</code> <code>/series/</code>，这些是 path 不是 query，<code>!url.search</code> 挡不住。实测：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">$ curl -sI &quot;https://exia.de5.net/tag/zzz-nonexistent-9271&quot;
status=404 cc=[public, max-age=0, s-maxage=60]

$ curl -s &quot;https://exia.de5.net/tag/%3Cscript%3Ealert(1)%3C%2Fscript%3E&quot; | grep -c &quot;alert(1)&quot;
0</code></pre></div>
<p>不存在的标签返回 404，<strong>不回显注入串</strong>。404 页有 60 秒的边缘缓存，但因为零回显，那 60 秒里共享的 nonce 没有可利用的地方。</p>
<p>这就是「缓存 + nonce」能并存的实际原因：<strong>不是 nonce 安全，是反射面为零</strong>。</p>
<p>补了 7 条断言（<code>[P-028]</code>）把这个边界钉住：</p>
<div class="table-wrap"><table><thead><tr><th>断言</th><th>守什么</th></tr></thead><tbody><tr><td>带 query 三种（<code>?q=</code> <code>?page=</code> <code>?utm_source=</code>）必须双层 no-store</td><td>反射面入口</td></tr><tr><td><code>/admin</code> <code>/editor</code> 必须 <code>private, no-store</code> + <code>cdn-cache-control</code></td><td>后台不进任何缓存</td></tr><tr><td>CSP 里的 nonce === HTML 里每个 <code>nonce=</code> 属性</td><td>材料铁律 2</td></tr><tr><td>nonce 是 32 位 hex 且两次响应不同</td><td>材料铁律 1</td></tr><tr><td><code>cacheable</code> 源码必须含 <code>!url.search</code></td><td>防回退（元断言）</td></tr><tr><td><strong>可缓存的 HTML 仍然带 nonce</strong>（反方向）</td><td>这是既定设计，改动需同步本文</td></tr></tbody></table></div>
<p>最后一条是故意写反的：它守的不是「对」，是「这是有意的」。哪天有人把可缓存页面的 nonce 摘掉改回 <code>&#39;self&#39;</code>，这条会红，提醒同步删掉本文这一节。</p>
<h2 id="四-我写的六条断言-从来没执行过"><a class="h-anchor" href="#四-我写的六条断言-从来没执行过">#</a>四、我写的六条断言，从来没执行过</h2>
<p>这是本轮真正的发现，而且不是材料指出来的。</p>
<p>写完 <code>[P-028]</code> 那六条，跑一遍：27/27 全绿。按规矩做注入验证——把 <code>harden()</code> 里搜索分支的两行 <code>no-store</code> 换回 <code>s-maxage=300</code>。</p>
<p><strong>没红。</strong></p>
<p>再注入两处：<code>applyNonce</code> 传另一个 nonce、后台去掉 <code>private</code>。<strong>都没红。</strong></p>
<p>去看 <code>t()</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">function</span> <span class="tok-f">t</span>(name, fn) {
  cases.<span class="tok-f">push</span>(name);
  <span class="tok-k">try</span> {
    <span class="tok-f">fn</span>();          <span class="tok-c">// ← async 用例在这里返回一个 Promise</span>
    pass++;
    console.<span class="tok-f">log</span>(<span class="tok-s">`  ok  ${name}`</span>);
  } <span class="tok-k">catch</span> (e) {    <span class="tok-c">// ← rejected promise 进不了这里</span>
    ...
  }
}</code></pre></div>
<p>那六条用例是 <code>async</code> 的（要 <code>await harden(...)</code>）。<code>fn()</code> 返回一个 rejected promise，同步的 <code>try/catch</code> 抓不到它。异常被吞掉，<code>pass++</code> 照常执行，输出照常是 <code>ok</code>。</p>
<p><strong>六条断言从来没有执行过判断。</strong> 它们在任何情况下都是绿的——包括该红的时候。</p>
<p>这比上一轮记的 P-019（快照跟着被测代码一起坏）更隐蔽：那一次人还能通过读代码起疑；这一次<strong>断言在语法层面就失效了</strong>，输出里全是 ok，看不出任何异常。</p>
<p>修法是把 <code>t</code> 改成 <code>async</code>、调用处全部 <code>await</code>。改完四处注入全部变红：</p>
<div class="table-wrap"><table><thead><tr><th>注入</th><th>修前</th><th>修后</th></tr></thead><tbody><tr><td>搜索页不再 no-store</td><td>0 FAIL（绿）</td><td>1 FAIL</td></tr><tr><td><code>applyNonce</code> 换另一个 nonce</td><td>0 FAIL（绿）</td><td>1 FAIL</td></tr><tr><td>删掉 <code>!url.search</code></td><td>1 FAIL</td><td>1 FAIL</td></tr><tr><td>后台去掉 <code>private</code></td><td>0 FAIL（绿）</td><td>1 FAIL</td></tr></tbody></table></div>
<p>第三行是同步用例，只有它一直是有效的——这也正是事后能看出问题的线索：四处注入三处不红，说明红的那个不是因为断言对，是因为它恰好是同步的。</p>
<p>补了一条元断言 <code>[P-029]</code>：读自身源码，要求 <code>t()</code> 是 <code>async</code>、<code>await t(...)</code> ≥ 20 处。把 <code>t</code> 改回同步，脚本<strong>直接崩</strong>（Node 15+ 里未处理的 promise rejection 是抛错退出），而不是变成静默绿。</p>
<p><code>[P-029]</code> 守得住「不要退回旧写法」，守不住「新写的用例忘了 await」。后者只能靠同一条规矩：<strong>新写一条断言，先把它该抓的东西改坏一次，看着它红，再改回来。</strong> 没有别的办法。</p>
<h2 id="五-唯一采纳的收紧-base-uri-从-self-到-none"><a class="h-anchor" href="#五-唯一采纳的收紧-base-uri-从-self-到-none">#</a>五、唯一采纳的收紧：<code>base-uri</code> 从 <code>&#39;self&#39;</code> 到 <code>&#39;none&#39;</code></h2>
<p>材料给的第 1 步代码里写 <code>base-uri &#39;none&#39;</code>，本站是 <code>&#39;self&#39;</code>。查了一遍：源码和 47 篇文章里没有任何 <code>&lt;base&gt;</code> 标签。</p>
<p>那 <code>&#39;self&#39;</code> 留着的唯一作用是<strong>给注入的 <code>&lt;base href&gt;</code> 留一个合法位置</strong>。收紧到 <code>&#39;none&#39;</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* &#39;none&#39; 而不是 &#39;self&#39;：全站没有任何 &lt;base&gt; 标签（源码与 47 篇文章都不含），
   base 的合法用途为零，剩下的只有「被注入一个 &lt;base href&gt; 改掉所有相对链接」。
   CSP 是最后一道，就该按「前面全失守」写 —— 收紧到 none 零成本。 */</span>
<span class="tok-s">&quot;base-uri &#39;none&#39;&quot;</span>,</code></pre></div>
<p>断言也同步收紧：从「存在且不是 <code>*</code>」改成「必须是 <code>&#39;none&#39;</code>」。原来那条太宽松，<code>&#39;self&#39;</code> 能过。</p>
<h2 id="六-编号第四轮撞车"><a class="h-anchor" href="#六-编号第四轮撞车">#</a>六、编号第四轮撞车</h2>
<p>材料给：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">check(&#39;P-009&#39;, &#39;CSP 存在&#39;, ...)
check(&#39;P-010&#39;, &#39;CSP 放行 Turnstile&#39;, ...)
check(&#39;P-011&#39;, &#39;nosniff 存在&#39;, ...)
check(&#39;P-012&#39;, &#39;无 X-XSS-Protection&#39;, ...)
check(&#39;P-013&#39;, &#39;cookie 含 HttpOnly&#39;, ...)</code></pre></div>
<p><code>P-009</code> 是 CRLF/SRI，<code>P-010</code> 是 103 Early Hints 的 preload 版本号。这是<strong>第四轮</strong>给这两个编号了。</p>
<p>而且 <code>P-012</code> 那条断言和材料自己第 1 步矛盾：第 1 步说「<code>X-XSS-Protection</code> 建议设 0」，第 4 步断言 <code>!/x-xss-protection/i.test(headers)</code>——不许这个头存在。上一轮已经论证过：<strong>必须显式设 <code>0</code>，不能靠不设</strong>，因为不设时旧引擎走自己的默认行为。按 <code>P-012</code> 那条断言写，等于把上一轮刚修的东西又拆掉。</p>
<p>五条的具体内容早就被覆盖了：</p>
<div class="table-wrap"><table><thead><tr><th>材料断言</th><th>现在在哪</th></tr></thead><tbody><tr><td>CSP 存在</td><td><code>[P-025]</code> 九条里的第一条</td></tr><tr><td>CSP 放行 Turnstile</td><td><code>[P-020]</code> 三处放行 + <code>[P-025]</code> 反向「未配时零放行」</td></tr><tr><td>nosniff 存在</td><td><code>[P-023]</code></td></tr><tr><td>无 X-XSS-Protection</td><td><code>[P-024]</code> —— <strong>但要求是 <code>0</code>，不是「不存在」</strong></td></tr><tr><td>cookie 含 HttpOnly</td><td><code>[P-026]</code></td></tr></tbody></table></div>
<p>对账现 29 条全绿。</p>
<h2 id="明说的没做"><a class="h-anchor" href="#明说的没做">#</a>明说的没做</h2>
<ol><li><strong>多用户权限一行没动。</strong> 不是不想做，是做完没有用——评论没账号，封禁无对象。要动先决定「评论要不要登录」，那是产品决定。</li><li><strong>nonce 与共享缓存共存没改。</strong> 改成全站 <code>no-store</code> 能彻底消掉这个理论缺口，代价是首屏回源；改成 hash 则要预先算出所有内联脚本（analytics tag 和邮件解码脚本是动态拼的，算不出来）。继续保持现状，靠「可缓存页面零反射面」兜着。</li><li><strong><code>img-src</code> 仍比 OWASP 多一个 <code>https:</code></strong>，与上一轮同一条理由：外链图。收紧要先迁图。</li><li><strong><code>/tag/&lt;任意&gt;</code> 仍会写一条 60 秒的 404 缓存。</strong> 零回显所以不构成 XSS 面，但确实可以用不重复的路径灌一批 60 秒条目。上限是 60 秒窗口内的请求量，不像 <code>?q=</code> 那样能无限堆积——后者已经 <code>no-store</code>。</li><li><strong><code>check-live</code> 上一轮加的 4 条断言还是红的</strong>，因为 <code>x-xss-protection: 0</code> 和这一轮的 <code>base-uri &#39;none&#39;</code> 都还没部署。线上现在跑的仍是旧代码。</li></ol>', cover_body = '',
                 summary = '同步 t() 吞掉 async 用例的 rejection，六条断言在原版与三处注入下全绿，靠注入才发现。这是本轮最关键的修复：t() 改 async、26 处调用补 await。nonce 与 s-maxage=300 并存是故意的，安全性来自"可缓存页面零反射面"——/tag/<script> 实测 404 零回显。base-uri 从 self 收到 none。', category = 'teardown',
                 published_at = '2027-08-11 01:00:00', updated_at = datetime('now')
  WHERE slug = 'ghost-green-assertions';

INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'ghost-green-assertions' AND t.name = 'testing';
INSERT INTO tags (name) VALUES ('security') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'ghost-green-assertions' AND t.name = 'security';
INSERT INTO tags (name) VALUES ('cache') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'ghost-green-assertions' AND t.name = 'cache';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('cms-candidates-reconciliation', '四个 CMS 候选对账：说好的三张权限表，源码里只有一个 role 列', '## 结论

四个候选我先去看了源码，不只看 README。**材料里有一条是硬错**：Cloudcore 的 RBAC 不是 `roles` / `permissions` / `user_roles` 三表，`src/db/schema.ts` 里只有 `cc_users.role` 一个文本列（默认 `''contributor''`），权限是一张写在 `src/types.ts` 里的常量矩阵：

```ts
export type UserRole = ''admin'' | ''editor'' | ''contributor'';
const PERMISSIONS = { ''content:read'': [''admin'',''editor'',''contributor''], ... } as const;
export function hasPermission(role: UserRole, permission: Permission) { ... }
```

没有 `roles` 表，没有 `permissions` 表，没有 `user_roles`。所以「只取它的 D1 schema 和权限表设计」这句，能取到的只有**一个 enum 加一张 `action → role[]` 的映射**。这不是坏事——它恰好证明本站的 `is_admin` 0/1 与它是同构的，升级只需要把列从 `INTEGER` 改成 `TEXT`，不是四张表。

**而材料那条硬约束，在本站抓到了两处真的。**

| 材料条目 | 实测 |
|---|---|
| Cloudcore「roles / permissions / user_roles 三表」 | **不存在**。`cc_users.role` 单列 + `PERMISSIONS` 常量表 |
| EmDash「Cloudflare 官方」 | 仓库在 `emdash-cms/emdash`，不是 `cloudflare/*`。Cloudflare 发起、自用、站台，但不是官方仓库 |
| 「SonicJS 的 definePlugin」 | EmDash 的插件 API **也叫 `definePlugin`**，不是 SonicJS 独有 |
| CFBlog「5 级角色」 | **未能核实**。搜不到这个项目与这套角色的出处，可能是我搜不到，也可能不存在 |
| 四者并列时的 license | flare-stack-blog 是 **GPL-3.0**，其余三个 MIT。抄代码的法律面不同，材料没提 |
| 「权限判断只许在中间件和 can() 里」 | **成立**。`src/index.js:1148` 与 `1156` 两处内联复写了 `ownerOrAdmin`，上一轮的断言没抓到 |
| Better Auth「v1.5+ 直接传 D1 binding」 | **成立**。`betterAuth({ database: env.DB })` |
| 「插件是否沙箱是分水岭」 | 成立。EmDash 用 Dynamic Workers（付费），Node 上是 `workerd` 子进程 |
| 「别用首用户即管理员的模板」 | 成立，flare-stack 的 README 现在仍写着这句 |

## 一、四候选实测

| 项目 | 许可证 | 权限模型（源码为准） | 扩展机制 | 前端 | 对本站的代价 |
|---|---|---|---|---|---|
| EmDash | MIT | passkey 优先 + OAuth + magic link；角色在 admin 里配 | `definePlugin` + capability manifest，跑在 Dynamic Workers | Astro 集成 | 换底座。3KB CSS 与手写渲染器全部作废 |
| SonicJS | MIT | `requireAuth()` / `requireRole(''admin'')` 中间件 | `definePlugin` + `registerPlugins`，两阶段 boot | Hono + HTMX / React 管理端 | 数据结构是 `documents` 通用表，与现有 D1 表差一个数量级 |
| Cloudcore | MIT | `cc_users.role` 单列三值 + `PERMISSIONS` 常量表 | 无插件机制，改内核 | React 18 + Vite + Tailwind + Tiptap | 管理端废掉现有 CSS；README 自己建议生产环境挂在 Cloudflare Access 后面 |
| flare-stack-blog | **GPL-3.0** | Better Auth + 首个用户即管理员 | 主题契约整站替换、Webhook、开放 API | React 19 + Tailwind 4 + TanStack Start | 整个前端换掉，且 GPL 传染 |

三个可证伪点补充：

1. **EmDash 的 star 数对得上**（2026-11-18 快照 14,493）。但「Cloudflare 官方」这个说法会让人以为 `github.com/cloudflare/emdash`，实际不是。它是 Cloudflare 在 2026-04-01 开发者预览时宣布的项目，作者是 Matt Kane（Astro 内容层）与 Matt Taylor，Cloudflare 博客自己在 1.0 之前就迁过去了——「customer zero」是它的背书，不是所有权。
2. **SonicJS 的两阶段 boot 材料没提，而这是抄它时最容易踩的地方**：`register(app)` 必须在构造期同步调用（Hono 在首个请求后锁死路由表，之后再 `app.get()` 静默无效），`onBoot(ctx)` 要等首个请求才跑（那时 `env` 才有 D1/R2 绑定）。本站没有 Hono，也没有「构造期」这个概念，Worker 是 `export default { fetch }`，每次请求进来才拿到 `env`。要抄这个约定，得自己造一个「首次请求时执行一次的初始化」——本质就是 `onBoot`，但得自己写。
3. **SonicJS 的 `CACHE_KV` 是必填绑定**。本站没有 KV。抄它的骨架会顺手引入一个现在不存在的依赖。

## 二、材料错在哪，以及为什么这个错重要

`roles` / `permissions` / `user_roles` 是教科书写法（也是 48 篇里那个「四表 RBAC」模板的形状）。但 Cloudcore 没这么做，SonicJS 也没有——SonicJS 是 `role` 字段加中间件，权限判断写在 `requireRole(''admin'')` 的调用点上。

这不是它们偷懒。**三角色、十来个动作的系统，表驱动是过度设计**：`roles` 表只有三行，`permissions` 表二十行，`user_roles` 每用户一行——三张表的存在意义是「运营能在后台改权限」，而这三个项目都没有做这个界面。它们把权限写死在代码里，改权限要发版。这是有意识的取舍，而且是对的。

对本站的含义：**如果要升级，第一步不是建表，是 `is_admin INTEGER` → `role TEXT`**。这一步的迁移只需要：

```sql
ALTER TABLE users ADD COLUMN role TEXT NOT NULL DEFAULT ''reader'';
UPDATE users SET role = CASE WHEN is_admin = 1 THEN ''admin'' ELSE ''reader'' END;
```

（真做的时候不用 `ALTER`，走 `migrations/NNNN_*.sql`，见下文「明说的没做」。）

建四张表反而是把「改一个字符串」变成「三表 JOIN」——多两次查询、多三个可能不一致的地方，换来的能力（后台改权限）现在没人用。

## 三、那条硬约束，抓到了两处

材料原话：**「权限判断只许出现在中间件和 can() 里，不许散在 handler。散一处漏一处，就是一个越权。」**

上一轮我把 API 层五处 `p.author_id !== u.id && !u.is_admin` 收口成了 `ownerOrAdmin()`，并写了 `AP-15` 断言「源码里裸判定必须已清零」。全绿。

这一轮照着材料重新全站扫了一遍，`src/index.js` 的文章详情页有两处：

```js
// 1148：预排稿闸门
if (!post.is_live && !(user && (user.id === post.author_id || user.is_admin))) {
// 1156：审核闸门
if (post.review_status && post.review_status !== ''approved''
    && !(user && (user.id === post.author_id || user.is_admin))) {
```

两处都是 `ownerOrAdmin` 的手写复制品，注释里还写着「作者与站长例外」。**线上跑了一整轮。**

### 断言为什么没抓到

`AP-15` 的正则长这样：

```js
const bare = /author_id\s*!==\s*[a-z]+\.id\s*&&\s*![a-z]+\.is_admin/;
```

它只认「`!==`、`author_id` 在左、`&&`、`!is_admin`」这一种写法。`index.js` 写的是「`===`、`user.id` 在左、`||`、`is_admin` 不带 `!`」——四个维度全反过来。同一个语义，四种写法，断言只守了一种。

这是假绿的第二种形态。上一轮抓到的是**异步用例被同步 catch 吞掉**（P-029：断言根本没执行）；这一轮是**断言执行了，但只认识一个方向**。前者靠改 `t()` 修，后者改不掉——只要断言是「匹配某个字符串」，就永远有下一个写法绕过它。

修法是换判据：不再问「这个写法在不在」，改问「这个概念出现在哪些文件」。

```js
// AP-15 现在扫全部 src/*.js，逐行找同时含 .author_id + (.id|is_admin) + (===|!==) 的行
for (const f of files) {
  if (f === ''auth.js'') continue;           // ownerOrAdmin 的唯一实现点
  line.match(...) -> offenders.push(`${f}:${i+1}  ${line.trim()}`)
}
assert.deepEqual(offenders, []);
```

SQL 里的 `u.id = p.author_id` 是单等号，天然不命中，不需要排除表名。失败信息直接给文件名加行号，不用猜。

配套加了两条：

- **AP-16**：除 `auth.js` 外，任何文件出现 `is_admin ? ''approved''` 即红。这是第二类散落——新建与更新两处各写了一遍审核态三元（`src/api.js:832`、`922`），语义是「管理员写的稿直接通过，其余待审」。现在收成 `reviewStatusFor(user)`，规则只有一处。它和 `ownerOrAdmin` 分家的理由：那个答「你能不能碰这一行」，这个答「你写的东西要不要排队」。
- **AP-17**：`ownerOrAdmin` 必须 null-safe。因为 SSR 闸门原来自带 `user &&` 保护，换成函数调用后这层保护交给了函数体——`if (!user || !post) return false`。没有这条断言，某天有人「优化」掉那个守卫，未登录访客访问私密文章会直接 500。

验证方式按 P-030 自己写的规矩来：**先把 `index.js` 那行改回旧写法，看着断言红并报出 `index.js:1148`，再改回来。** 注入-变红-回滚，三步都做了。

## 四、为什么还是不引 visibility / can() / 四表

材料建议的落地顺序是「先加 `visibility` 字段 → 再加 auth 中间件 → 权限收口成 `can(user, action, resource)` → 真需要时上 RBAC 四表」。第三条我做了，另外三条都没做，理由分开说。

**`visibility` 不需要加。** 本站已经有三个正交的开关：

| 列 | 管什么 | 谁能改 |
|---|---|---|
| `published_at`（`is_live` 派生） | 到点才可见，用于预排 | 作者（编辑器里设时间） |
| `is_private` | 仅作者与站长可见，未登录 404 | 作者 |
| `review_status` | 待审 / 通过 / 驳回 | 只有站长（`/admin/review`） |
| `hidden` | 列表隐藏但直链可达 | 作者 |

`visibility`（`public` / `unlisted` / `private`）是这三者的另一种切法，加进来必然出现「`visibility=''private''` 但 `review_status=''approved''`」这种要额外定义含义的组合。**一个字段表达不了的语义，加一个字段不会让它变清楚。**

**`can(user, action, resource)` 还是空壳。** 现在全站只有两种判据：资源级的 `ownerOrAdmin(user, post)` 和角色级的 `reviewStatusFor(user)`。`can()` 需要「同一动作在不同资源上含义不同」才划算——比如「删」对文章是作者或站长，对评论是作者或站长，对用户只有站长。第三条现在没有。上一轮的判断没变。

**四表不上。** 见第二节：`role` 一列够用。等真出现第三种角色、且需要「编辑能审别人的稿但不能改设置」这种细分时再说。现在 `is_admin` 只有 0 和 1，本身就是「读者 / 站长」的二分。

## 五、四选一里唯一值得抄的东西

不是表，不是插件系统，是 **`hasPermission(role, action)` 那个形状**：

```ts
const PERMISSIONS = { ''content:publish'': [''admin'',''editor''], ''users:delete'': [''admin''] } as const;
```

好处是**判定变成一个查表**：加角色不改任何 handler，只改一行数组。坏处是它把「资源归属」挤出去了——`canEditContent` 单独写了一个函数，因为「contributor 只能改自己的草稿」不是角色能表达的。

这正好印证了本节之前那两节：**角色能力查表，资源归属走函数，两者别混。** 本站现在就是这个形状（`reviewStatusFor` 是查表退化成一个 `if`，`ownerOrAdmin` 是资源函数），只是没有那张表——两种角色不需要。

至于插件系统：`definePlugin` 的约定（`register` / `onBoot` / 中间件复用）确实是「最小改动拿到插件架构」的方案，但它是为「第三方插件」设计的，而本站没有第三方。真到要写第二个站点的那天再抄，那时的成本与现在一样——三样东西，一百行以内。

## 明说的没做

1. **没有迁移任何四候选的数据或表。** 这一轮改的是两处内联判定和一个三元，没有加表、没有加列、没有加依赖。
2. **`visibility` 没加，`can()` 没建，四表没建。** 理由在第四节，不是排期问题。
3. **Better Auth 没引。** 它确实支持 `database: env.DB` 直传 D1（v1.5+），但会带进 `user` / `session` / `account` / `verification` 四张自己的表，与现有 `users`（`github_id` / `login` / `is_admin`）异构。四表与四表之间至少要一次映射，换来的能力是「多 provider 登录」——现在只有一个 GitHub。
4. **CFBlog 没核实成功。** 「5 级角色（管理员/编辑/作者/投稿者/订阅者）」这套说法我找不到出处。如果是材料作者记混了某个 WordPress 系的角色表，那它不该出现在候选对比里。
5. **`check-live` 的四条还是红的。** 这一轮的改动同样没部署，线上仍是旧代码；部署后 `check-live` 应该转绿，届时再补一轮线上核对。

## 复现条件

- 环境：本机 Node 22，仓库 `main`，无网络依赖的断言（网络部分只用过一次 GitHub API 读 schema，结论已写进正文）
- 触发：`node scripts/test-auth-policy.mjs`
- 期望：`17/17 passed`；把 `src/index.js:1148` 改回 `!(user && (user.id === post.author_id || user.is_admin))` 后期望 16/17 并报出该行
- 实际：一致

## 断言代码

```bash
node scripts/test-auth-policy.mjs   # AP-15 全站白名单扫描 / AP-16 审核态唯一来源 / AP-17 null-safe
npm test                            # 含 PITFALLS 双向对账（30 条）
```
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>四个候选我先去看了源码，不只看 README。<strong>材料里有一条是硬错</strong>：Cloudcore 的 RBAC 不是 <code>roles</code> / <code>permissions</code> / <code>user_roles</code> 三表，<code>src/db/schema.ts</code> 里只有 <code>cc_users.role</code> 一个文本列（默认 <code>&#39;contributor&#39;</code>），权限是一张写在 <code>src/types.ts</code> 里的常量矩阵：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">ts</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-ts"><span class="tok-k">export</span> <span class="tok-k">type</span> UserRole = <span class="tok-s">&#39;admin&#39;</span> | <span class="tok-s">&#39;editor&#39;</span> | <span class="tok-s">&#39;contributor&#39;</span>;
<span class="tok-k">const</span> PERMISSIONS = { <span class="tok-s">&#39;content:read&#39;</span>: [<span class="tok-s">&#39;admin&#39;</span>,<span class="tok-s">&#39;editor&#39;</span>,<span class="tok-s">&#39;contributor&#39;</span>], ... } <span class="tok-k">as</span> <span class="tok-k">const</span>;
<span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">hasPermission</span>(role: UserRole, permission: Permission) { ... }</code></pre></div>
<p>没有 <code>roles</code> 表，没有 <code>permissions</code> 表，没有 <code>user_roles</code>。所以「只取它的 D1 schema 和权限表设计」这句，能取到的只有<strong>一个 enum 加一张 <code>action → role[]</code> 的映射</strong>。这不是坏事——它恰好证明本站的 <code>is_admin</code> 0/1 与它是同构的，升级只需要把列从 <code>INTEGER</code> 改成 <code>TEXT</code>，不是四张表。</p>
<p><strong>而材料那条硬约束，在本站抓到了两处真的。</strong></p>
<div class="table-wrap"><table><thead><tr><th>材料条目</th><th>实测</th></tr></thead><tbody><tr><td>Cloudcore「roles / permissions / user_roles 三表」</td><td><strong>不存在</strong>。<code>cc_users.role</code> 单列 + <code>PERMISSIONS</code> 常量表</td></tr><tr><td>EmDash「Cloudflare 官方」</td><td>仓库在 <code>emdash-cms/emdash</code>，不是 <code>cloudflare/*</code>。Cloudflare 发起、自用、站台，但不是官方仓库</td></tr><tr><td>「SonicJS 的 definePlugin」</td><td>EmDash 的插件 API <strong>也叫 <code>definePlugin</code></strong>，不是 SonicJS 独有</td></tr><tr><td>CFBlog「5 级角色」</td><td><strong>未能核实</strong>。搜不到这个项目与这套角色的出处，可能是我搜不到，也可能不存在</td></tr><tr><td>四者并列时的 license</td><td>flare-stack-blog 是 <strong>GPL-3.0</strong>，其余三个 MIT。抄代码的法律面不同，材料没提</td></tr><tr><td>「权限判断只许在中间件和 can() 里」</td><td><strong>成立</strong>。<code>src/index.js:1148</code> 与 <code>1156</code> 两处内联复写了 <code>ownerOrAdmin</code>，上一轮的断言没抓到</td></tr><tr><td>Better Auth「v1.5+ 直接传 D1 binding」</td><td><strong>成立</strong>。<code>betterAuth({ database: env.DB })</code></td></tr><tr><td>「插件是否沙箱是分水岭」</td><td>成立。EmDash 用 Dynamic Workers（付费），Node 上是 <code>workerd</code> 子进程</td></tr><tr><td>「别用首用户即管理员的模板」</td><td>成立，flare-stack 的 README 现在仍写着这句</td></tr></tbody></table></div>
<h2 id="一-四候选实测"><a class="h-anchor" href="#一-四候选实测">#</a>一、四候选实测</h2>
<div class="table-wrap"><table><thead><tr><th>项目</th><th>许可证</th><th>权限模型（源码为准）</th><th>扩展机制</th><th>前端</th><th>对本站的代价</th></tr></thead><tbody><tr><td>EmDash</td><td>MIT</td><td>passkey 优先 + OAuth + magic link；角色在 admin 里配</td><td><code>definePlugin</code> + capability manifest，跑在 Dynamic Workers</td><td>Astro 集成</td><td>换底座。3KB CSS 与手写渲染器全部作废</td></tr><tr><td>SonicJS</td><td>MIT</td><td><code>requireAuth()</code> / <code>requireRole(&#39;admin&#39;)</code> 中间件</td><td><code>definePlugin</code> + <code>registerPlugins</code>，两阶段 boot</td><td>Hono + HTMX / React 管理端</td><td>数据结构是 <code>documents</code> 通用表，与现有 D1 表差一个数量级</td></tr><tr><td>Cloudcore</td><td>MIT</td><td><code>cc_users.role</code> 单列三值 + <code>PERMISSIONS</code> 常量表</td><td>无插件机制，改内核</td><td>React 18 + Vite + Tailwind + Tiptap</td><td>管理端废掉现有 CSS；README 自己建议生产环境挂在 Cloudflare Access 后面</td></tr><tr><td>flare-stack-blog</td><td><strong>GPL-3.0</strong></td><td>Better Auth + 首个用户即管理员</td><td>主题契约整站替换、Webhook、开放 API</td><td>React 19 + Tailwind 4 + TanStack Start</td><td>整个前端换掉，且 GPL 传染</td></tr></tbody></table></div>
<p>三个可证伪点补充：</p>
<ol><li><strong>EmDash 的 star 数对得上</strong>（2026-11-18 快照 14,493）。但「Cloudflare 官方」这个说法会让人以为 <code>github.com/cloudflare/emdash</code>，实际不是。它是 Cloudflare 在 2026-04-01 开发者预览时宣布的项目，作者是 Matt Kane（Astro 内容层）与 Matt Taylor，Cloudflare 博客自己在 1.0 之前就迁过去了——「customer zero」是它的背书，不是所有权。</li><li><strong>SonicJS 的两阶段 boot 材料没提，而这是抄它时最容易踩的地方</strong>：<code>register(app)</code> 必须在构造期同步调用（Hono 在首个请求后锁死路由表，之后再 <code>app.get()</code> 静默无效），<code>onBoot(ctx)</code> 要等首个请求才跑（那时 <code>env</code> 才有 D1/R2 绑定）。本站没有 Hono，也没有「构造期」这个概念，Worker 是 <code>export default { fetch }</code>，每次请求进来才拿到 <code>env</code>。要抄这个约定，得自己造一个「首次请求时执行一次的初始化」——本质就是 <code>onBoot</code>，但得自己写。</li><li><strong>SonicJS 的 <code>CACHE_KV</code> 是必填绑定</strong>。本站没有 KV。抄它的骨架会顺手引入一个现在不存在的依赖。</li></ol>
<h2 id="二-材料错在哪-以及为什么这个错重要"><a class="h-anchor" href="#二-材料错在哪-以及为什么这个错重要">#</a>二、材料错在哪，以及为什么这个错重要</h2>
<p><code>roles</code> / <code>permissions</code> / <code>user_roles</code> 是教科书写法（也是 48 篇里那个「四表 RBAC」模板的形状）。但 Cloudcore 没这么做，SonicJS 也没有——SonicJS 是 <code>role</code> 字段加中间件，权限判断写在 <code>requireRole(&#39;admin&#39;)</code> 的调用点上。</p>
<p>这不是它们偷懒。<strong>三角色、十来个动作的系统，表驱动是过度设计</strong>：<code>roles</code> 表只有三行，<code>permissions</code> 表二十行，<code>user_roles</code> 每用户一行——三张表的存在意义是「运营能在后台改权限」，而这三个项目都没有做这个界面。它们把权限写死在代码里，改权限要发版。这是有意识的取舍，而且是对的。</p>
<p>对本站的含义：<strong>如果要升级，第一步不是建表，是 <code>is_admin INTEGER</code> → <code>role TEXT</code></strong>。这一步的迁移只需要：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">sql</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-sql">ALTER TABLE users ADD COLUMN role TEXT NOT NULL DEFAULT <span class="tok-s">&#39;reader&#39;</span>;
UPDATE users SET role = CASE WHEN is_admin = <span class="tok-n">1</span> THEN <span class="tok-s">&#39;admin&#39;</span> ELSE <span class="tok-s">&#39;reader&#39;</span> END;</code></pre></div>
<p>（真做的时候不用 <code>ALTER</code>，走 <code>migrations/NNNN_*.sql</code>，见下文「明说的没做」。）</p>
<p>建四张表反而是把「改一个字符串」变成「三表 JOIN」——多两次查询、多三个可能不一致的地方，换来的能力（后台改权限）现在没人用。</p>
<h2 id="三-那条硬约束-抓到了两处"><a class="h-anchor" href="#三-那条硬约束-抓到了两处">#</a>三、那条硬约束，抓到了两处</h2>
<p>材料原话：<strong>「权限判断只许出现在中间件和 can() 里，不许散在 handler。散一处漏一处，就是一个越权。」</strong></p>
<p>上一轮我把 API 层五处 <code>p.author_id !== u.id &amp;&amp; !u.is_admin</code> 收口成了 <code>ownerOrAdmin()</code>，并写了 <code>AP-15</code> 断言「源码里裸判定必须已清零」。全绿。</p>
<p>这一轮照着材料重新全站扫了一遍，<code>src/index.js</code> 的文章详情页有两处：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 1148：预排稿闸门</span>
<span class="tok-k">if</span> (!post.is_live &amp;&amp; !(user &amp;&amp; (user.id === post.author_id || user.is_admin))) {
<span class="tok-c">// 1156：审核闸门</span>
<span class="tok-k">if</span> (post.review_status &amp;&amp; post.review_status !== <span class="tok-s">&#39;approved&#39;</span>
    &amp;&amp; !(user &amp;&amp; (user.id === post.author_id || user.is_admin))) {</code></pre></div>
<p>两处都是 <code>ownerOrAdmin</code> 的手写复制品，注释里还写着「作者与站长例外」。<strong>线上跑了一整轮。</strong></p>
<h3 id="断言为什么没抓到"><a class="h-anchor" href="#断言为什么没抓到">#</a>断言为什么没抓到</h3>
<p><code>AP-15</code> 的正则长这样：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> bare = /author_id\s*!==\s*[a-z]+\.id\s*&amp;&amp;\s*![a-z]+\.is_admin/;</code></pre></div>
<p>它只认「<code>!==</code>、<code>author_id</code> 在左、<code>&amp;&amp;</code>、<code>!is_admin</code>」这一种写法。<code>index.js</code> 写的是「<code>===</code>、<code>user.id</code> 在左、<code>||</code>、<code>is_admin</code> 不带 <code>!</code>」——四个维度全反过来。同一个语义，四种写法，断言只守了一种。</p>
<p>这是假绿的第二种形态。上一轮抓到的是<strong>异步用例被同步 catch 吞掉</strong>（P-029：断言根本没执行）；这一轮是<strong>断言执行了，但只认识一个方向</strong>。前者靠改 <code>t()</code> 修，后者改不掉——只要断言是「匹配某个字符串」，就永远有下一个写法绕过它。</p>
<p>修法是换判据：不再问「这个写法在不在」，改问「这个概念出现在哪些文件」。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// AP-15 现在扫全部 src/*.js，逐行找同时含 .author_id + (.id|is_admin) + (===|!==) 的行</span>
<span class="tok-k">for</span> (<span class="tok-k">const</span> f <span class="tok-k">of</span> files) {
  <span class="tok-k">if</span> (f === <span class="tok-s">&#39;auth.js&#39;</span>) <span class="tok-k">continue</span>;           <span class="tok-c">// ownerOrAdmin 的唯一实现点</span>
  line.<span class="tok-f">match</span>(...) -&gt; offenders.<span class="tok-f">push</span>(<span class="tok-s">`${f}:${i+1}  ${line.trim()}`</span>)
}
assert.<span class="tok-f">deepEqual</span>(offenders, []);</code></pre></div>
<p>SQL 里的 <code>u.id = p.author_id</code> 是单等号，天然不命中，不需要排除表名。失败信息直接给文件名加行号，不用猜。</p>
<p>配套加了两条：</p>
<ul><li><strong>AP-16</strong>：除 <code>auth.js</code> 外，任何文件出现 <code>is_admin ? &#39;approved&#39;</code> 即红。这是第二类散落——新建与更新两处各写了一遍审核态三元（<code>src/api.js:832</code>、<code>922</code>），语义是「管理员写的稿直接通过，其余待审」。现在收成 <code>reviewStatusFor(user)</code>，规则只有一处。它和 <code>ownerOrAdmin</code> 分家的理由：那个答「你能不能碰这一行」，这个答「你写的东西要不要排队」。</li><li><strong>AP-17</strong>：<code>ownerOrAdmin</code> 必须 null-safe。因为 SSR 闸门原来自带 <code>user &amp;&amp;</code> 保护，换成函数调用后这层保护交给了函数体——<code>if (!user || !post) return false</code>。没有这条断言，某天有人「优化」掉那个守卫，未登录访客访问私密文章会直接 500。</li></ul>
<p>验证方式按 P-030 自己写的规矩来：<strong>先把 <code>index.js</code> 那行改回旧写法，看着断言红并报出 <code>index.js:1148</code>，再改回来。</strong> 注入-变红-回滚，三步都做了。</p>
<h2 id="四-为什么还是不引-visibility-can-四表"><a class="h-anchor" href="#四-为什么还是不引-visibility-can-四表">#</a>四、为什么还是不引 visibility / can() / 四表</h2>
<p>材料建议的落地顺序是「先加 <code>visibility</code> 字段 → 再加 auth 中间件 → 权限收口成 <code>can(user, action, resource)</code> → 真需要时上 RBAC 四表」。第三条我做了，另外三条都没做，理由分开说。</p>
<p><strong><code>visibility</code> 不需要加。</strong> 本站已经有三个正交的开关：</p>
<div class="table-wrap"><table><thead><tr><th>列</th><th>管什么</th><th>谁能改</th></tr></thead><tbody><tr><td><code>published_at</code>（<code>is_live</code> 派生）</td><td>到点才可见，用于预排</td><td>作者（编辑器里设时间）</td></tr><tr><td><code>is_private</code></td><td>仅作者与站长可见，未登录 404</td><td>作者</td></tr><tr><td><code>review_status</code></td><td>待审 / 通过 / 驳回</td><td>只有站长（<code>/admin/review</code>）</td></tr><tr><td><code>hidden</code></td><td>列表隐藏但直链可达</td><td>作者</td></tr></tbody></table></div>
<p><code>visibility</code>（<code>public</code> / <code>unlisted</code> / <code>private</code>）是这三者的另一种切法，加进来必然出现「<code>visibility=&#39;private&#39;</code> 但 <code>review_status=&#39;approved&#39;</code>」这种要额外定义含义的组合。<strong>一个字段表达不了的语义，加一个字段不会让它变清楚。</strong></p>
<p><strong><code>can(user, action, resource)</code> 还是空壳。</strong> 现在全站只有两种判据：资源级的 <code>ownerOrAdmin(user, post)</code> 和角色级的 <code>reviewStatusFor(user)</code>。<code>can()</code> 需要「同一动作在不同资源上含义不同」才划算——比如「删」对文章是作者或站长，对评论是作者或站长，对用户只有站长。第三条现在没有。上一轮的判断没变。</p>
<p><strong>四表不上。</strong> 见第二节：<code>role</code> 一列够用。等真出现第三种角色、且需要「编辑能审别人的稿但不能改设置」这种细分时再说。现在 <code>is_admin</code> 只有 0 和 1，本身就是「读者 / 站长」的二分。</p>
<h2 id="五-四选一里唯一值得抄的东西"><a class="h-anchor" href="#五-四选一里唯一值得抄的东西">#</a>五、四选一里唯一值得抄的东西</h2>
<p>不是表，不是插件系统，是 <strong><code>hasPermission(role, action)</code> 那个形状</strong>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">ts</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-ts"><span class="tok-k">const</span> PERMISSIONS = { <span class="tok-s">&#39;content:publish&#39;</span>: [<span class="tok-s">&#39;admin&#39;</span>,<span class="tok-s">&#39;editor&#39;</span>], <span class="tok-s">&#39;users:delete&#39;</span>: [<span class="tok-s">&#39;admin&#39;</span>] } <span class="tok-k">as</span> <span class="tok-k">const</span>;</code></pre></div>
<p>好处是<strong>判定变成一个查表</strong>：加角色不改任何 handler，只改一行数组。坏处是它把「资源归属」挤出去了——<code>canEditContent</code> 单独写了一个函数，因为「contributor 只能改自己的草稿」不是角色能表达的。</p>
<p>这正好印证了本节之前那两节：<strong>角色能力查表，资源归属走函数，两者别混。</strong> 本站现在就是这个形状（<code>reviewStatusFor</code> 是查表退化成一个 <code>if</code>，<code>ownerOrAdmin</code> 是资源函数），只是没有那张表——两种角色不需要。</p>
<p>至于插件系统：<code>definePlugin</code> 的约定（<code>register</code> / <code>onBoot</code> / 中间件复用）确实是「最小改动拿到插件架构」的方案，但它是为「第三方插件」设计的，而本站没有第三方。真到要写第二个站点的那天再抄，那时的成本与现在一样——三样东西，一百行以内。</p>
<h2 id="明说的没做"><a class="h-anchor" href="#明说的没做">#</a>明说的没做</h2>
<ol><li><strong>没有迁移任何四候选的数据或表。</strong> 这一轮改的是两处内联判定和一个三元，没有加表、没有加列、没有加依赖。</li><li><strong><code>visibility</code> 没加，<code>can()</code> 没建，四表没建。</strong> 理由在第四节，不是排期问题。</li><li><strong>Better Auth 没引。</strong> 它确实支持 <code>database: env.DB</code> 直传 D1（v1.5+），但会带进 <code>user</code> / <code>session</code> / <code>account</code> / <code>verification</code> 四张自己的表，与现有 <code>users</code>（<code>github_id</code> / <code>login</code> / <code>is_admin</code>）异构。四表与四表之间至少要一次映射，换来的能力是「多 provider 登录」——现在只有一个 GitHub。</li><li><strong>CFBlog 没核实成功。</strong> 「5 级角色（管理员/编辑/作者/投稿者/订阅者）」这套说法我找不到出处。如果是材料作者记混了某个 WordPress 系的角色表，那它不该出现在候选对比里。</li><li><strong><code>check-live</code> 的四条还是红的。</strong> 这一轮的改动同样没部署，线上仍是旧代码；部署后 <code>check-live</code> 应该转绿，届时再补一轮线上核对。</li></ol>
<h2 id="复现条件"><a class="h-anchor" href="#复现条件">#</a>复现条件</h2>
<ul><li>环境：本机 Node 22，仓库 <code>main</code>，无网络依赖的断言（网络部分只用过一次 GitHub API 读 schema，结论已写进正文）</li><li>触发：<code>node scripts/test-auth-policy.mjs</code></li><li>期望：<code>17/17 passed</code>；把 <code>src/index.js:1148</code> 改回 <code>!(user &amp;&amp; (user.id === post.author_id || user.is_admin))</code> 后期望 16/17 并报出该行</li><li>实际：一致</li></ul>
<h2 id="断言代码"><a class="h-anchor" href="#断言代码">#</a>断言代码</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/test-auth-policy.mjs   <span class="tok-c"># AP-15 全站白名单扫描 / AP-16 审核态唯一来源 / AP-17 null-safe</span>
<span class="tok-k">npm</span> test                            <span class="tok-c"># 含 PITFALLS 双向对账（30 条）</span></code></pre></div>', '', 'teardown', '四候选逐条对源码与 README：Cloudcore 没有 roles/permissions/user_roles 三表，只有 cc_users.role 单列 + PERMISSIONS 常量矩阵；EmDash 插件 API 也叫 definePlugin；flare-stack 是 GPL-3.0；CFBlog 5 级角色核实不到。顺手修了 index.js 两处漏掉的资源级判定——上一轮断言的真缺口。',
        '', 0, 0, 0, 1, '2027-08-18 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '四个 CMS 候选对账：说好的三张权限表，源码里只有一个 role 列', content = '## 结论

四个候选我先去看了源码，不只看 README。**材料里有一条是硬错**：Cloudcore 的 RBAC 不是 `roles` / `permissions` / `user_roles` 三表，`src/db/schema.ts` 里只有 `cc_users.role` 一个文本列（默认 `''contributor''`），权限是一张写在 `src/types.ts` 里的常量矩阵：

```ts
export type UserRole = ''admin'' | ''editor'' | ''contributor'';
const PERMISSIONS = { ''content:read'': [''admin'',''editor'',''contributor''], ... } as const;
export function hasPermission(role: UserRole, permission: Permission) { ... }
```

没有 `roles` 表，没有 `permissions` 表，没有 `user_roles`。所以「只取它的 D1 schema 和权限表设计」这句，能取到的只有**一个 enum 加一张 `action → role[]` 的映射**。这不是坏事——它恰好证明本站的 `is_admin` 0/1 与它是同构的，升级只需要把列从 `INTEGER` 改成 `TEXT`，不是四张表。

**而材料那条硬约束，在本站抓到了两处真的。**

| 材料条目 | 实测 |
|---|---|
| Cloudcore「roles / permissions / user_roles 三表」 | **不存在**。`cc_users.role` 单列 + `PERMISSIONS` 常量表 |
| EmDash「Cloudflare 官方」 | 仓库在 `emdash-cms/emdash`，不是 `cloudflare/*`。Cloudflare 发起、自用、站台，但不是官方仓库 |
| 「SonicJS 的 definePlugin」 | EmDash 的插件 API **也叫 `definePlugin`**，不是 SonicJS 独有 |
| CFBlog「5 级角色」 | **未能核实**。搜不到这个项目与这套角色的出处，可能是我搜不到，也可能不存在 |
| 四者并列时的 license | flare-stack-blog 是 **GPL-3.0**，其余三个 MIT。抄代码的法律面不同，材料没提 |
| 「权限判断只许在中间件和 can() 里」 | **成立**。`src/index.js:1148` 与 `1156` 两处内联复写了 `ownerOrAdmin`，上一轮的断言没抓到 |
| Better Auth「v1.5+ 直接传 D1 binding」 | **成立**。`betterAuth({ database: env.DB })` |
| 「插件是否沙箱是分水岭」 | 成立。EmDash 用 Dynamic Workers（付费），Node 上是 `workerd` 子进程 |
| 「别用首用户即管理员的模板」 | 成立，flare-stack 的 README 现在仍写着这句 |

## 一、四候选实测

| 项目 | 许可证 | 权限模型（源码为准） | 扩展机制 | 前端 | 对本站的代价 |
|---|---|---|---|---|---|
| EmDash | MIT | passkey 优先 + OAuth + magic link；角色在 admin 里配 | `definePlugin` + capability manifest，跑在 Dynamic Workers | Astro 集成 | 换底座。3KB CSS 与手写渲染器全部作废 |
| SonicJS | MIT | `requireAuth()` / `requireRole(''admin'')` 中间件 | `definePlugin` + `registerPlugins`，两阶段 boot | Hono + HTMX / React 管理端 | 数据结构是 `documents` 通用表，与现有 D1 表差一个数量级 |
| Cloudcore | MIT | `cc_users.role` 单列三值 + `PERMISSIONS` 常量表 | 无插件机制，改内核 | React 18 + Vite + Tailwind + Tiptap | 管理端废掉现有 CSS；README 自己建议生产环境挂在 Cloudflare Access 后面 |
| flare-stack-blog | **GPL-3.0** | Better Auth + 首个用户即管理员 | 主题契约整站替换、Webhook、开放 API | React 19 + Tailwind 4 + TanStack Start | 整个前端换掉，且 GPL 传染 |

三个可证伪点补充：

1. **EmDash 的 star 数对得上**（2026-11-18 快照 14,493）。但「Cloudflare 官方」这个说法会让人以为 `github.com/cloudflare/emdash`，实际不是。它是 Cloudflare 在 2026-04-01 开发者预览时宣布的项目，作者是 Matt Kane（Astro 内容层）与 Matt Taylor，Cloudflare 博客自己在 1.0 之前就迁过去了——「customer zero」是它的背书，不是所有权。
2. **SonicJS 的两阶段 boot 材料没提，而这是抄它时最容易踩的地方**：`register(app)` 必须在构造期同步调用（Hono 在首个请求后锁死路由表，之后再 `app.get()` 静默无效），`onBoot(ctx)` 要等首个请求才跑（那时 `env` 才有 D1/R2 绑定）。本站没有 Hono，也没有「构造期」这个概念，Worker 是 `export default { fetch }`，每次请求进来才拿到 `env`。要抄这个约定，得自己造一个「首次请求时执行一次的初始化」——本质就是 `onBoot`，但得自己写。
3. **SonicJS 的 `CACHE_KV` 是必填绑定**。本站没有 KV。抄它的骨架会顺手引入一个现在不存在的依赖。

## 二、材料错在哪，以及为什么这个错重要

`roles` / `permissions` / `user_roles` 是教科书写法（也是 48 篇里那个「四表 RBAC」模板的形状）。但 Cloudcore 没这么做，SonicJS 也没有——SonicJS 是 `role` 字段加中间件，权限判断写在 `requireRole(''admin'')` 的调用点上。

这不是它们偷懒。**三角色、十来个动作的系统，表驱动是过度设计**：`roles` 表只有三行，`permissions` 表二十行，`user_roles` 每用户一行——三张表的存在意义是「运营能在后台改权限」，而这三个项目都没有做这个界面。它们把权限写死在代码里，改权限要发版。这是有意识的取舍，而且是对的。

对本站的含义：**如果要升级，第一步不是建表，是 `is_admin INTEGER` → `role TEXT`**。这一步的迁移只需要：

```sql
ALTER TABLE users ADD COLUMN role TEXT NOT NULL DEFAULT ''reader'';
UPDATE users SET role = CASE WHEN is_admin = 1 THEN ''admin'' ELSE ''reader'' END;
```

（真做的时候不用 `ALTER`，走 `migrations/NNNN_*.sql`，见下文「明说的没做」。）

建四张表反而是把「改一个字符串」变成「三表 JOIN」——多两次查询、多三个可能不一致的地方，换来的能力（后台改权限）现在没人用。

## 三、那条硬约束，抓到了两处

材料原话：**「权限判断只许出现在中间件和 can() 里，不许散在 handler。散一处漏一处，就是一个越权。」**

上一轮我把 API 层五处 `p.author_id !== u.id && !u.is_admin` 收口成了 `ownerOrAdmin()`，并写了 `AP-15` 断言「源码里裸判定必须已清零」。全绿。

这一轮照着材料重新全站扫了一遍，`src/index.js` 的文章详情页有两处：

```js
// 1148：预排稿闸门
if (!post.is_live && !(user && (user.id === post.author_id || user.is_admin))) {
// 1156：审核闸门
if (post.review_status && post.review_status !== ''approved''
    && !(user && (user.id === post.author_id || user.is_admin))) {
```

两处都是 `ownerOrAdmin` 的手写复制品，注释里还写着「作者与站长例外」。**线上跑了一整轮。**

### 断言为什么没抓到

`AP-15` 的正则长这样：

```js
const bare = /author_id\s*!==\s*[a-z]+\.id\s*&&\s*![a-z]+\.is_admin/;
```

它只认「`!==`、`author_id` 在左、`&&`、`!is_admin`」这一种写法。`index.js` 写的是「`===`、`user.id` 在左、`||`、`is_admin` 不带 `!`」——四个维度全反过来。同一个语义，四种写法，断言只守了一种。

这是假绿的第二种形态。上一轮抓到的是**异步用例被同步 catch 吞掉**（P-029：断言根本没执行）；这一轮是**断言执行了，但只认识一个方向**。前者靠改 `t()` 修，后者改不掉——只要断言是「匹配某个字符串」，就永远有下一个写法绕过它。

修法是换判据：不再问「这个写法在不在」，改问「这个概念出现在哪些文件」。

```js
// AP-15 现在扫全部 src/*.js，逐行找同时含 .author_id + (.id|is_admin) + (===|!==) 的行
for (const f of files) {
  if (f === ''auth.js'') continue;           // ownerOrAdmin 的唯一实现点
  line.match(...) -> offenders.push(`${f}:${i+1}  ${line.trim()}`)
}
assert.deepEqual(offenders, []);
```

SQL 里的 `u.id = p.author_id` 是单等号，天然不命中，不需要排除表名。失败信息直接给文件名加行号，不用猜。

配套加了两条：

- **AP-16**：除 `auth.js` 外，任何文件出现 `is_admin ? ''approved''` 即红。这是第二类散落——新建与更新两处各写了一遍审核态三元（`src/api.js:832`、`922`），语义是「管理员写的稿直接通过，其余待审」。现在收成 `reviewStatusFor(user)`，规则只有一处。它和 `ownerOrAdmin` 分家的理由：那个答「你能不能碰这一行」，这个答「你写的东西要不要排队」。
- **AP-17**：`ownerOrAdmin` 必须 null-safe。因为 SSR 闸门原来自带 `user &&` 保护，换成函数调用后这层保护交给了函数体——`if (!user || !post) return false`。没有这条断言，某天有人「优化」掉那个守卫，未登录访客访问私密文章会直接 500。

验证方式按 P-030 自己写的规矩来：**先把 `index.js` 那行改回旧写法，看着断言红并报出 `index.js:1148`，再改回来。** 注入-变红-回滚，三步都做了。

## 四、为什么还是不引 visibility / can() / 四表

材料建议的落地顺序是「先加 `visibility` 字段 → 再加 auth 中间件 → 权限收口成 `can(user, action, resource)` → 真需要时上 RBAC 四表」。第三条我做了，另外三条都没做，理由分开说。

**`visibility` 不需要加。** 本站已经有三个正交的开关：

| 列 | 管什么 | 谁能改 |
|---|---|---|
| `published_at`（`is_live` 派生） | 到点才可见，用于预排 | 作者（编辑器里设时间） |
| `is_private` | 仅作者与站长可见，未登录 404 | 作者 |
| `review_status` | 待审 / 通过 / 驳回 | 只有站长（`/admin/review`） |
| `hidden` | 列表隐藏但直链可达 | 作者 |

`visibility`（`public` / `unlisted` / `private`）是这三者的另一种切法，加进来必然出现「`visibility=''private''` 但 `review_status=''approved''`」这种要额外定义含义的组合。**一个字段表达不了的语义，加一个字段不会让它变清楚。**

**`can(user, action, resource)` 还是空壳。** 现在全站只有两种判据：资源级的 `ownerOrAdmin(user, post)` 和角色级的 `reviewStatusFor(user)`。`can()` 需要「同一动作在不同资源上含义不同」才划算——比如「删」对文章是作者或站长，对评论是作者或站长，对用户只有站长。第三条现在没有。上一轮的判断没变。

**四表不上。** 见第二节：`role` 一列够用。等真出现第三种角色、且需要「编辑能审别人的稿但不能改设置」这种细分时再说。现在 `is_admin` 只有 0 和 1，本身就是「读者 / 站长」的二分。

## 五、四选一里唯一值得抄的东西

不是表，不是插件系统，是 **`hasPermission(role, action)` 那个形状**：

```ts
const PERMISSIONS = { ''content:publish'': [''admin'',''editor''], ''users:delete'': [''admin''] } as const;
```

好处是**判定变成一个查表**：加角色不改任何 handler，只改一行数组。坏处是它把「资源归属」挤出去了——`canEditContent` 单独写了一个函数，因为「contributor 只能改自己的草稿」不是角色能表达的。

这正好印证了本节之前那两节：**角色能力查表，资源归属走函数，两者别混。** 本站现在就是这个形状（`reviewStatusFor` 是查表退化成一个 `if`，`ownerOrAdmin` 是资源函数），只是没有那张表——两种角色不需要。

至于插件系统：`definePlugin` 的约定（`register` / `onBoot` / 中间件复用）确实是「最小改动拿到插件架构」的方案，但它是为「第三方插件」设计的，而本站没有第三方。真到要写第二个站点的那天再抄，那时的成本与现在一样——三样东西，一百行以内。

## 明说的没做

1. **没有迁移任何四候选的数据或表。** 这一轮改的是两处内联判定和一个三元，没有加表、没有加列、没有加依赖。
2. **`visibility` 没加，`can()` 没建，四表没建。** 理由在第四节，不是排期问题。
3. **Better Auth 没引。** 它确实支持 `database: env.DB` 直传 D1（v1.5+），但会带进 `user` / `session` / `account` / `verification` 四张自己的表，与现有 `users`（`github_id` / `login` / `is_admin`）异构。四表与四表之间至少要一次映射，换来的能力是「多 provider 登录」——现在只有一个 GitHub。
4. **CFBlog 没核实成功。** 「5 级角色（管理员/编辑/作者/投稿者/订阅者）」这套说法我找不到出处。如果是材料作者记混了某个 WordPress 系的角色表，那它不该出现在候选对比里。
5. **`check-live` 的四条还是红的。** 这一轮的改动同样没部署，线上仍是旧代码；部署后 `check-live` 应该转绿，届时再补一轮线上核对。

## 复现条件

- 环境：本机 Node 22，仓库 `main`，无网络依赖的断言（网络部分只用过一次 GitHub API 读 schema，结论已写进正文）
- 触发：`node scripts/test-auth-policy.mjs`
- 期望：`17/17 passed`；把 `src/index.js:1148` 改回 `!(user && (user.id === post.author_id || user.is_admin))` 后期望 16/17 并报出该行
- 实际：一致

## 断言代码

```bash
node scripts/test-auth-policy.mjs   # AP-15 全站白名单扫描 / AP-16 审核态唯一来源 / AP-17 null-safe
npm test                            # 含 PITFALLS 双向对账（30 条）
```
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>四个候选我先去看了源码，不只看 README。<strong>材料里有一条是硬错</strong>：Cloudcore 的 RBAC 不是 <code>roles</code> / <code>permissions</code> / <code>user_roles</code> 三表，<code>src/db/schema.ts</code> 里只有 <code>cc_users.role</code> 一个文本列（默认 <code>&#39;contributor&#39;</code>），权限是一张写在 <code>src/types.ts</code> 里的常量矩阵：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">ts</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-ts"><span class="tok-k">export</span> <span class="tok-k">type</span> UserRole = <span class="tok-s">&#39;admin&#39;</span> | <span class="tok-s">&#39;editor&#39;</span> | <span class="tok-s">&#39;contributor&#39;</span>;
<span class="tok-k">const</span> PERMISSIONS = { <span class="tok-s">&#39;content:read&#39;</span>: [<span class="tok-s">&#39;admin&#39;</span>,<span class="tok-s">&#39;editor&#39;</span>,<span class="tok-s">&#39;contributor&#39;</span>], ... } <span class="tok-k">as</span> <span class="tok-k">const</span>;
<span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">hasPermission</span>(role: UserRole, permission: Permission) { ... }</code></pre></div>
<p>没有 <code>roles</code> 表，没有 <code>permissions</code> 表，没有 <code>user_roles</code>。所以「只取它的 D1 schema 和权限表设计」这句，能取到的只有<strong>一个 enum 加一张 <code>action → role[]</code> 的映射</strong>。这不是坏事——它恰好证明本站的 <code>is_admin</code> 0/1 与它是同构的，升级只需要把列从 <code>INTEGER</code> 改成 <code>TEXT</code>，不是四张表。</p>
<p><strong>而材料那条硬约束，在本站抓到了两处真的。</strong></p>
<div class="table-wrap"><table><thead><tr><th>材料条目</th><th>实测</th></tr></thead><tbody><tr><td>Cloudcore「roles / permissions / user_roles 三表」</td><td><strong>不存在</strong>。<code>cc_users.role</code> 单列 + <code>PERMISSIONS</code> 常量表</td></tr><tr><td>EmDash「Cloudflare 官方」</td><td>仓库在 <code>emdash-cms/emdash</code>，不是 <code>cloudflare/*</code>。Cloudflare 发起、自用、站台，但不是官方仓库</td></tr><tr><td>「SonicJS 的 definePlugin」</td><td>EmDash 的插件 API <strong>也叫 <code>definePlugin</code></strong>，不是 SonicJS 独有</td></tr><tr><td>CFBlog「5 级角色」</td><td><strong>未能核实</strong>。搜不到这个项目与这套角色的出处，可能是我搜不到，也可能不存在</td></tr><tr><td>四者并列时的 license</td><td>flare-stack-blog 是 <strong>GPL-3.0</strong>，其余三个 MIT。抄代码的法律面不同，材料没提</td></tr><tr><td>「权限判断只许在中间件和 can() 里」</td><td><strong>成立</strong>。<code>src/index.js:1148</code> 与 <code>1156</code> 两处内联复写了 <code>ownerOrAdmin</code>，上一轮的断言没抓到</td></tr><tr><td>Better Auth「v1.5+ 直接传 D1 binding」</td><td><strong>成立</strong>。<code>betterAuth({ database: env.DB })</code></td></tr><tr><td>「插件是否沙箱是分水岭」</td><td>成立。EmDash 用 Dynamic Workers（付费），Node 上是 <code>workerd</code> 子进程</td></tr><tr><td>「别用首用户即管理员的模板」</td><td>成立，flare-stack 的 README 现在仍写着这句</td></tr></tbody></table></div>
<h2 id="一-四候选实测"><a class="h-anchor" href="#一-四候选实测">#</a>一、四候选实测</h2>
<div class="table-wrap"><table><thead><tr><th>项目</th><th>许可证</th><th>权限模型（源码为准）</th><th>扩展机制</th><th>前端</th><th>对本站的代价</th></tr></thead><tbody><tr><td>EmDash</td><td>MIT</td><td>passkey 优先 + OAuth + magic link；角色在 admin 里配</td><td><code>definePlugin</code> + capability manifest，跑在 Dynamic Workers</td><td>Astro 集成</td><td>换底座。3KB CSS 与手写渲染器全部作废</td></tr><tr><td>SonicJS</td><td>MIT</td><td><code>requireAuth()</code> / <code>requireRole(&#39;admin&#39;)</code> 中间件</td><td><code>definePlugin</code> + <code>registerPlugins</code>，两阶段 boot</td><td>Hono + HTMX / React 管理端</td><td>数据结构是 <code>documents</code> 通用表，与现有 D1 表差一个数量级</td></tr><tr><td>Cloudcore</td><td>MIT</td><td><code>cc_users.role</code> 单列三值 + <code>PERMISSIONS</code> 常量表</td><td>无插件机制，改内核</td><td>React 18 + Vite + Tailwind + Tiptap</td><td>管理端废掉现有 CSS；README 自己建议生产环境挂在 Cloudflare Access 后面</td></tr><tr><td>flare-stack-blog</td><td><strong>GPL-3.0</strong></td><td>Better Auth + 首个用户即管理员</td><td>主题契约整站替换、Webhook、开放 API</td><td>React 19 + Tailwind 4 + TanStack Start</td><td>整个前端换掉，且 GPL 传染</td></tr></tbody></table></div>
<p>三个可证伪点补充：</p>
<ol><li><strong>EmDash 的 star 数对得上</strong>（2026-11-18 快照 14,493）。但「Cloudflare 官方」这个说法会让人以为 <code>github.com/cloudflare/emdash</code>，实际不是。它是 Cloudflare 在 2026-04-01 开发者预览时宣布的项目，作者是 Matt Kane（Astro 内容层）与 Matt Taylor，Cloudflare 博客自己在 1.0 之前就迁过去了——「customer zero」是它的背书，不是所有权。</li><li><strong>SonicJS 的两阶段 boot 材料没提，而这是抄它时最容易踩的地方</strong>：<code>register(app)</code> 必须在构造期同步调用（Hono 在首个请求后锁死路由表，之后再 <code>app.get()</code> 静默无效），<code>onBoot(ctx)</code> 要等首个请求才跑（那时 <code>env</code> 才有 D1/R2 绑定）。本站没有 Hono，也没有「构造期」这个概念，Worker 是 <code>export default { fetch }</code>，每次请求进来才拿到 <code>env</code>。要抄这个约定，得自己造一个「首次请求时执行一次的初始化」——本质就是 <code>onBoot</code>，但得自己写。</li><li><strong>SonicJS 的 <code>CACHE_KV</code> 是必填绑定</strong>。本站没有 KV。抄它的骨架会顺手引入一个现在不存在的依赖。</li></ol>
<h2 id="二-材料错在哪-以及为什么这个错重要"><a class="h-anchor" href="#二-材料错在哪-以及为什么这个错重要">#</a>二、材料错在哪，以及为什么这个错重要</h2>
<p><code>roles</code> / <code>permissions</code> / <code>user_roles</code> 是教科书写法（也是 48 篇里那个「四表 RBAC」模板的形状）。但 Cloudcore 没这么做，SonicJS 也没有——SonicJS 是 <code>role</code> 字段加中间件，权限判断写在 <code>requireRole(&#39;admin&#39;)</code> 的调用点上。</p>
<p>这不是它们偷懒。<strong>三角色、十来个动作的系统，表驱动是过度设计</strong>：<code>roles</code> 表只有三行，<code>permissions</code> 表二十行，<code>user_roles</code> 每用户一行——三张表的存在意义是「运营能在后台改权限」，而这三个项目都没有做这个界面。它们把权限写死在代码里，改权限要发版。这是有意识的取舍，而且是对的。</p>
<p>对本站的含义：<strong>如果要升级，第一步不是建表，是 <code>is_admin INTEGER</code> → <code>role TEXT</code></strong>。这一步的迁移只需要：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">sql</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-sql">ALTER TABLE users ADD COLUMN role TEXT NOT NULL DEFAULT <span class="tok-s">&#39;reader&#39;</span>;
UPDATE users SET role = CASE WHEN is_admin = <span class="tok-n">1</span> THEN <span class="tok-s">&#39;admin&#39;</span> ELSE <span class="tok-s">&#39;reader&#39;</span> END;</code></pre></div>
<p>（真做的时候不用 <code>ALTER</code>，走 <code>migrations/NNNN_*.sql</code>，见下文「明说的没做」。）</p>
<p>建四张表反而是把「改一个字符串」变成「三表 JOIN」——多两次查询、多三个可能不一致的地方，换来的能力（后台改权限）现在没人用。</p>
<h2 id="三-那条硬约束-抓到了两处"><a class="h-anchor" href="#三-那条硬约束-抓到了两处">#</a>三、那条硬约束，抓到了两处</h2>
<p>材料原话：<strong>「权限判断只许出现在中间件和 can() 里，不许散在 handler。散一处漏一处，就是一个越权。」</strong></p>
<p>上一轮我把 API 层五处 <code>p.author_id !== u.id &amp;&amp; !u.is_admin</code> 收口成了 <code>ownerOrAdmin()</code>，并写了 <code>AP-15</code> 断言「源码里裸判定必须已清零」。全绿。</p>
<p>这一轮照着材料重新全站扫了一遍，<code>src/index.js</code> 的文章详情页有两处：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 1148：预排稿闸门</span>
<span class="tok-k">if</span> (!post.is_live &amp;&amp; !(user &amp;&amp; (user.id === post.author_id || user.is_admin))) {
<span class="tok-c">// 1156：审核闸门</span>
<span class="tok-k">if</span> (post.review_status &amp;&amp; post.review_status !== <span class="tok-s">&#39;approved&#39;</span>
    &amp;&amp; !(user &amp;&amp; (user.id === post.author_id || user.is_admin))) {</code></pre></div>
<p>两处都是 <code>ownerOrAdmin</code> 的手写复制品，注释里还写着「作者与站长例外」。<strong>线上跑了一整轮。</strong></p>
<h3 id="断言为什么没抓到"><a class="h-anchor" href="#断言为什么没抓到">#</a>断言为什么没抓到</h3>
<p><code>AP-15</code> 的正则长这样：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> bare = /author_id\s*!==\s*[a-z]+\.id\s*&amp;&amp;\s*![a-z]+\.is_admin/;</code></pre></div>
<p>它只认「<code>!==</code>、<code>author_id</code> 在左、<code>&amp;&amp;</code>、<code>!is_admin</code>」这一种写法。<code>index.js</code> 写的是「<code>===</code>、<code>user.id</code> 在左、<code>||</code>、<code>is_admin</code> 不带 <code>!</code>」——四个维度全反过来。同一个语义，四种写法，断言只守了一种。</p>
<p>这是假绿的第二种形态。上一轮抓到的是<strong>异步用例被同步 catch 吞掉</strong>（P-029：断言根本没执行）；这一轮是<strong>断言执行了，但只认识一个方向</strong>。前者靠改 <code>t()</code> 修，后者改不掉——只要断言是「匹配某个字符串」，就永远有下一个写法绕过它。</p>
<p>修法是换判据：不再问「这个写法在不在」，改问「这个概念出现在哪些文件」。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// AP-15 现在扫全部 src/*.js，逐行找同时含 .author_id + (.id|is_admin) + (===|!==) 的行</span>
<span class="tok-k">for</span> (<span class="tok-k">const</span> f <span class="tok-k">of</span> files) {
  <span class="tok-k">if</span> (f === <span class="tok-s">&#39;auth.js&#39;</span>) <span class="tok-k">continue</span>;           <span class="tok-c">// ownerOrAdmin 的唯一实现点</span>
  line.<span class="tok-f">match</span>(...) -&gt; offenders.<span class="tok-f">push</span>(<span class="tok-s">`${f}:${i+1}  ${line.trim()}`</span>)
}
assert.<span class="tok-f">deepEqual</span>(offenders, []);</code></pre></div>
<p>SQL 里的 <code>u.id = p.author_id</code> 是单等号，天然不命中，不需要排除表名。失败信息直接给文件名加行号，不用猜。</p>
<p>配套加了两条：</p>
<ul><li><strong>AP-16</strong>：除 <code>auth.js</code> 外，任何文件出现 <code>is_admin ? &#39;approved&#39;</code> 即红。这是第二类散落——新建与更新两处各写了一遍审核态三元（<code>src/api.js:832</code>、<code>922</code>），语义是「管理员写的稿直接通过，其余待审」。现在收成 <code>reviewStatusFor(user)</code>，规则只有一处。它和 <code>ownerOrAdmin</code> 分家的理由：那个答「你能不能碰这一行」，这个答「你写的东西要不要排队」。</li><li><strong>AP-17</strong>：<code>ownerOrAdmin</code> 必须 null-safe。因为 SSR 闸门原来自带 <code>user &amp;&amp;</code> 保护，换成函数调用后这层保护交给了函数体——<code>if (!user || !post) return false</code>。没有这条断言，某天有人「优化」掉那个守卫，未登录访客访问私密文章会直接 500。</li></ul>
<p>验证方式按 P-030 自己写的规矩来：<strong>先把 <code>index.js</code> 那行改回旧写法，看着断言红并报出 <code>index.js:1148</code>，再改回来。</strong> 注入-变红-回滚，三步都做了。</p>
<h2 id="四-为什么还是不引-visibility-can-四表"><a class="h-anchor" href="#四-为什么还是不引-visibility-can-四表">#</a>四、为什么还是不引 visibility / can() / 四表</h2>
<p>材料建议的落地顺序是「先加 <code>visibility</code> 字段 → 再加 auth 中间件 → 权限收口成 <code>can(user, action, resource)</code> → 真需要时上 RBAC 四表」。第三条我做了，另外三条都没做，理由分开说。</p>
<p><strong><code>visibility</code> 不需要加。</strong> 本站已经有三个正交的开关：</p>
<div class="table-wrap"><table><thead><tr><th>列</th><th>管什么</th><th>谁能改</th></tr></thead><tbody><tr><td><code>published_at</code>（<code>is_live</code> 派生）</td><td>到点才可见，用于预排</td><td>作者（编辑器里设时间）</td></tr><tr><td><code>is_private</code></td><td>仅作者与站长可见，未登录 404</td><td>作者</td></tr><tr><td><code>review_status</code></td><td>待审 / 通过 / 驳回</td><td>只有站长（<code>/admin/review</code>）</td></tr><tr><td><code>hidden</code></td><td>列表隐藏但直链可达</td><td>作者</td></tr></tbody></table></div>
<p><code>visibility</code>（<code>public</code> / <code>unlisted</code> / <code>private</code>）是这三者的另一种切法，加进来必然出现「<code>visibility=&#39;private&#39;</code> 但 <code>review_status=&#39;approved&#39;</code>」这种要额外定义含义的组合。<strong>一个字段表达不了的语义，加一个字段不会让它变清楚。</strong></p>
<p><strong><code>can(user, action, resource)</code> 还是空壳。</strong> 现在全站只有两种判据：资源级的 <code>ownerOrAdmin(user, post)</code> 和角色级的 <code>reviewStatusFor(user)</code>。<code>can()</code> 需要「同一动作在不同资源上含义不同」才划算——比如「删」对文章是作者或站长，对评论是作者或站长，对用户只有站长。第三条现在没有。上一轮的判断没变。</p>
<p><strong>四表不上。</strong> 见第二节：<code>role</code> 一列够用。等真出现第三种角色、且需要「编辑能审别人的稿但不能改设置」这种细分时再说。现在 <code>is_admin</code> 只有 0 和 1，本身就是「读者 / 站长」的二分。</p>
<h2 id="五-四选一里唯一值得抄的东西"><a class="h-anchor" href="#五-四选一里唯一值得抄的东西">#</a>五、四选一里唯一值得抄的东西</h2>
<p>不是表，不是插件系统，是 <strong><code>hasPermission(role, action)</code> 那个形状</strong>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">ts</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-ts"><span class="tok-k">const</span> PERMISSIONS = { <span class="tok-s">&#39;content:publish&#39;</span>: [<span class="tok-s">&#39;admin&#39;</span>,<span class="tok-s">&#39;editor&#39;</span>], <span class="tok-s">&#39;users:delete&#39;</span>: [<span class="tok-s">&#39;admin&#39;</span>] } <span class="tok-k">as</span> <span class="tok-k">const</span>;</code></pre></div>
<p>好处是<strong>判定变成一个查表</strong>：加角色不改任何 handler，只改一行数组。坏处是它把「资源归属」挤出去了——<code>canEditContent</code> 单独写了一个函数，因为「contributor 只能改自己的草稿」不是角色能表达的。</p>
<p>这正好印证了本节之前那两节：<strong>角色能力查表，资源归属走函数，两者别混。</strong> 本站现在就是这个形状（<code>reviewStatusFor</code> 是查表退化成一个 <code>if</code>，<code>ownerOrAdmin</code> 是资源函数），只是没有那张表——两种角色不需要。</p>
<p>至于插件系统：<code>definePlugin</code> 的约定（<code>register</code> / <code>onBoot</code> / 中间件复用）确实是「最小改动拿到插件架构」的方案，但它是为「第三方插件」设计的，而本站没有第三方。真到要写第二个站点的那天再抄，那时的成本与现在一样——三样东西，一百行以内。</p>
<h2 id="明说的没做"><a class="h-anchor" href="#明说的没做">#</a>明说的没做</h2>
<ol><li><strong>没有迁移任何四候选的数据或表。</strong> 这一轮改的是两处内联判定和一个三元，没有加表、没有加列、没有加依赖。</li><li><strong><code>visibility</code> 没加，<code>can()</code> 没建，四表没建。</strong> 理由在第四节，不是排期问题。</li><li><strong>Better Auth 没引。</strong> 它确实支持 <code>database: env.DB</code> 直传 D1（v1.5+），但会带进 <code>user</code> / <code>session</code> / <code>account</code> / <code>verification</code> 四张自己的表，与现有 <code>users</code>（<code>github_id</code> / <code>login</code> / <code>is_admin</code>）异构。四表与四表之间至少要一次映射，换来的能力是「多 provider 登录」——现在只有一个 GitHub。</li><li><strong>CFBlog 没核实成功。</strong> 「5 级角色（管理员/编辑/作者/投稿者/订阅者）」这套说法我找不到出处。如果是材料作者记混了某个 WordPress 系的角色表，那它不该出现在候选对比里。</li><li><strong><code>check-live</code> 的四条还是红的。</strong> 这一轮的改动同样没部署，线上仍是旧代码；部署后 <code>check-live</code> 应该转绿，届时再补一轮线上核对。</li></ol>
<h2 id="复现条件"><a class="h-anchor" href="#复现条件">#</a>复现条件</h2>
<ul><li>环境：本机 Node 22，仓库 <code>main</code>，无网络依赖的断言（网络部分只用过一次 GitHub API 读 schema，结论已写进正文）</li><li>触发：<code>node scripts/test-auth-policy.mjs</code></li><li>期望：<code>17/17 passed</code>；把 <code>src/index.js:1148</code> 改回 <code>!(user &amp;&amp; (user.id === post.author_id || user.is_admin))</code> 后期望 16/17 并报出该行</li><li>实际：一致</li></ul>
<h2 id="断言代码"><a class="h-anchor" href="#断言代码">#</a>断言代码</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/test-auth-policy.mjs   <span class="tok-c"># AP-15 全站白名单扫描 / AP-16 审核态唯一来源 / AP-17 null-safe</span>
<span class="tok-k">npm</span> test                            <span class="tok-c"># 含 PITFALLS 双向对账（30 条）</span></code></pre></div>', cover_body = '',
                 summary = '四候选逐条对源码与 README：Cloudcore 没有 roles/permissions/user_roles 三表，只有 cc_users.role 单列 + PERMISSIONS 常量矩阵；EmDash 插件 API 也叫 definePlugin；flare-stack 是 GPL-3.0；CFBlog 5 级角色核实不到。顺手修了 index.js 两处漏掉的资源级判定——上一轮断言的真缺口。', category = 'teardown',
                 published_at = '2027-08-18 01:00:00', updated_at = datetime('now')
  WHERE slug = 'cms-candidates-reconciliation';

INSERT INTO tags (name) VALUES ('security') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'cms-candidates-reconciliation' AND t.name = 'security';
INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'cms-candidates-reconciliation' AND t.name = 'cloudflare';
INSERT INTO tags (name) VALUES ('workers') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'cms-candidates-reconciliation' AND t.name = 'workers';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('template-perf-numbers', '模板的 15ms 不是你的 96ms：五个候选里只有一条判断能用', '## 结论

材料的第一条性能实践方向是对的，但它举的那个问题**本站已经有一个更严重的版本，而且是我自己造的**——不是 KV 最终一致，是边缘缓存的 300 秒 TTL 加上两处漏传参数。

这一轮真正改的代码只有两行：

```js
// api.js 审核放行：栏目一起传
ctx.waitUntil(bust(url, [p.slug], [p.category], db));
// api.js 版本回滚：回滚会改栏目，新旧两个都清
ctx.waitUntil(bust(url, [p.slug], [p.category, rev.category], db));
```

原来两处都是 `bust(url, [p.slug], [], db)`。文章本体清了，`/cat/<栏目>` 没清。投稿放行的那一刻是它**第一次**进入栏目列表，栏目页却还压着 300 秒的旧 HTML——作者点进去看不见自己的稿子，以为没发出去。

| 材料条目 | 实测 |
|---|---|
| 「Cloudflare **Northstar** 模板」 | 仓库是 `jroth1111/cloudflare_template`，个人项目，非 Cloudflare 官方；最后提交 2025-12-19，近一年未更新 |
| Northstar「五个里唯一性能与权限边界感都做对」 | Service Binding 那一件事确实做对了。但它带 **Tailwind v4**（`packages/ui` 就是 Tailwind entrypoint），与「保住 3KB CSS」直接冲突 |
| 「DO 的 rateLimit 比 D1 更省 subrequest」 | **错**。DO 调用本身就是一次 subrequest。真正不占 subrequest 的是 `[[ratelimits]]` binding（2025-09 GA，per-PoP，10/60 秒窗） |
| 「TinyMCE 会顶掉你自研渲染器」 | 概念混淆。TinyMCE 是**编辑器**，`md.js` 是**服务端渲染器**；本站编辑器是 textarea + Monaco，不是富文本 |
| 「CSP 先 Report-Only 跑一周」 | **第三次出现了**。上一轮已核过：enforcing 上线已久，退回 Report-Only 是降档 |
| 「你测的 96ms 含渲染」 | 96 是 13 篇里「排队段」的数，不是优化后的总耗时。13 篇正文明确写着「549 → 96 跨了两个实验，属于拿两个不同实验的结果互相背书」——材料在批判别人拿数字当基线的那一条里，自己用了同一个用法 |
| 「KV 写路径主动失效」 | **成立**，而且本站已经在做（`bustPaths` + `postCacheDrop`），只是漏了两个维度 |
| 「首个用户自动管理员该删」 | **成立**，flare-stack README 现在仍写着这句 |
| 「模板的 API 数字不是你的首屏数字」 | **成立**，且是这轮材料里最有用的一条判断 |
| lumi-cms 默认 `admin/123456` | **成立**，README 原话「默认用户: admin / 123456, lumi / 123456」 |
| SonicJS 宣称「零冷启动、API 15–50ms」 | 出自它官网首页的对照表，单位与方法未公开（对比对象是 Strapi/Payload/Directus） |

## 一、五候选，只看与本站冲突的那一列

| 项目 | 权限 | 性能卖点 | 与本站的冲突 |
|---|---|---|---|
| SonicJS (MIT) | `requireAuth()` / `requireRole()` 中间件 | 边缘原生、Hono、`documents` 通用表、HTMX | 表结构差一个数量级；HTMX 换掉现有一切前端交互 |
| flare-stack (GPL-3.0) | Better Auth | SSR + D1 FTS + KV + DO 限流 + Queues | React 19 + Tailwind 4；GPL 传染；首用户即管理员 |
| Cloudcore (MIT) | `role` 单列 + `PERMISSIONS` 常量表 | 块式内容、公开只读 REST | React 管理端；README 建议生产环境挂 Cloudflare Access 后面 |
| CFBlog | 5 级角色 | 状态机、R2、AI slug | **核实不到这个项目**（上一轮已记，本轮仍未找到出处） |
| cf-astro-blog-starter | JWT + Turnstile，单管理员 | `src/middleware.ts` 集中响应头、Astro SSR 直查 D1 | 不是多用户，直接出局 |
| Northstar | Better Auth | Service Binding 拆公开/私有 Worker | 个人仓库、一年未更新、带 Tailwind v4 |

Northstar 值得单独说一句，但和材料说的不一样：**它做对的只有 Service Binding 这一件**，而这一件的价值在本站是负的。理由在第四节。

## 二、材料对的那一条判断，比它自己意识到的更重要

> 「别拿模板的 API 数字当你的首屏数字。」

这是这轮材料里唯一能改变决策的一句话。SonicJS 的「零冷启动、API 15–50ms」测的是**一次 API 响应**；13 篇测的是**一次完整 HTML 直出**，含 4~6 次 D1 查询、Markdown 渲染、模板拼装、nonce 注入。这两件事之间隔着渲染，量级差一个数量级不是异常，是必然。

但紧接着材料就把 96 当成了「你的首屏数字」。13 篇第 3 行的原话是：

> 549 和 96 之间隔着两个变量：一个是冷启动转热，一个才是代码改动。把这俩混在一起说「我只改了一件事就把 549 变成 96」，属于拿两个不同实验的结果互相背书。

所以真要基线，只能重测，而且要用材料第四条自己给的方法：旧提交独立部署、两个 tail 同时抓、请求交替发。这一轮没做，理由见「明说的没做」。

## 三、KV 那条实践：方向对，但本站的问题不在 KV

材料说 `withCache(kv, key, ttl, fn)` 的标准写法是「写路径主动失效，别只靠 TTL」，并提醒 KV 是全球最终一致、传播约 60 秒。

**本站没有 KV。** `wrangler.jsonc` 的绑定只有 `ASSETS` / `DB` / `BUCKET` / `AI` / `CF_VERSION_METADATA`。理由上一轮记过：D1 才是真缓存层，KV 是「读写比极高、能容忍几秒陈旧」的场景——本站的文章列表页有 300 秒边缘缓存，加一层 60 秒的 KV 只是把「旧多久」从 300 秒降到 60 秒，代价是引入一个最终一致的层。

**但「写后读到旧值」这个问题本站有，只是来源不同。**

`src/cache.js` 里：

```js
export const EDGE_TTL = 300;
export const EDGE_SWR = 86400;
```

所有列表页走 `s-maxage=300, stale-while-revalidate=86400`。300 秒内边缘直接吐旧副本，300 秒后先吐 stale 再后台刷新。所以「旧多久」的窗口比 KV 的 60 秒还长——**只不过本站有主动失效，能把这个窗口压到接近零**。

前提是每次写入都把该清的维度清全了。

### 两处没清全

`bust()` 的签名是：

```js
async function bust(url, slugs = [], cats = [], db = null)
```

它拼的清单是：固定的 `/`、`/archive`、`/categories`、`/series`，加上 `slugs` 里每篇的两条路径，加上 `cats` 里每个栏目一条 `/cat/<栏目>`，加上从库里枚举的全部 tag 与全部 series。

tag 和 series 是查库全量枚举的，所以漏不了。**栏目是唯一依赖调用方传参的维度。**

全站九处调用里，两处传了空数组：

| 位置 | 场景 | 后果 |
|---|---|---|
| `api.js:696` | `/api/review/:id` 审核通过/驳回 | 放行前稿件是 `pending`，不在任何列表里；放行那一刻才第一次进 `/cat/<栏目>`，而那一页还压着 300 秒旧 HTML |
| `api.js:1012` | `/api/posts/:id/restore` 版本回滚 | 回滚会连 `category` 一起改回旧值，新旧两个栏目都该清，实际一个都没清 |

第二处更隐蔽：回滚的 UPDATE 语句里明明写着 `category=?`，读的人一眼能看到「栏目变了」，但下一行清缓存只传了 slug。**这两行相邻，中间没有任何东西提示它们不一致。**

### 断言怎么守

`CB-06` 已经在守「四条文章写路径都挂了 bust」，但它守的是**挂了没有**，不是**参数传全没有**。这两件事差一个维度。所以加了 `CB-10`：

```js
// 凡第二参数带 slug 的 bust 调用，第三参数不许为空数组
const emptyCatsWithSlug = api.split(''\n'')
  .filter((l) => /bust\(url,\s*\[[^\]]+\],\s*\[\]/.test(l));
if (emptyCatsWithSlug.length) → FAIL，打印行号
```

判据是**形状**而不是次数：带具体 slug 的写入，必然影响它所属的栏目，所以第三参数不许为空。注入验证：把审核那行改回 `[]`，`CB-10` 红并报 `api.js:698`；改回来，10/10 全绿。

这条断言的价值在于它守的东西**没有任何功能测试能抓到**——漏清时响应是 200、内容正确、只是慢 5 分钟上线。功能测试全绿，人工验收也全绿。

## 四、为什么不上 KV、DO、Service Binding

三样都被材料点名，三样我都查了，三样都不上，理由各不相同。

**KV 不上**：把 300 秒的一致性问题换成 60 秒的一致性问题。本站的写入频率是「一天一篇」，`bustPaths` 一次清几十个 key，成本可忽略；换成 KV 要维护一套 key 命名、TTL、失效三处对齐，收益是「miss 时快几十毫秒」——而 miss 已经被 D1 的进程内 LRU 和边缘缓存挡住了。

**DO 不上，而且材料那句是错的。** 「DO 的 rateLimit 比 D1 更省 subrequest」——Cloudflare 自己的文档把 subrequest 定义为「Worker 发起的每一次 fetch，包括对 D1、R2、KV、Durable Objects 的调用」。DO 调用是 subrequest，D1 查询也是 subrequest，**两者都是 1 次**。DO 真正换来的是「全局单点串行」，代价是每次多一次网络往返（实测报告 10–50ms，冷启 ~100ms）。

对本站的限流：现在是一条 `INSERT ... ON CONFLICT DO UPDATE` 原子递增，1 次写、精确、全局限流（D1 是单一主库）。换 DO 是 1 次 subrequest + 一次往返 + 一个要单独部署和监控的类——纯粹升成本。

材料可能想说的是 **`[[ratelimits]]` binding**：它确实不占 subrequest（不走网络，边缘本地判定），但它是 **per-PoP** 计数，300 多个 PoP 各自算一份，10 秒或 60 秒固定窗口。适合挡「同一个 IP 疯狂刷登录」，不适合「这个账号今天只能发 5 篇」这种精确配额。本站要的是后者。

**Service Binding 不上，但它是五个方案里唯一值得记下来的。** 把 `/api/*` 转到私有 Worker，公开入口只剩页面渲染，私有 Worker 没有公网 URL。Cloudflare 文档说它「零额外延迟、默认同线程、不增加成本」——技术上是干净的。

不做的理由是收益为负：

1. **nonce 要跨 Worker 传。** CSP 的 nonce 在公开 Worker 生成、注入 HTML；私有 Worker 若也要输出任何带脚本的响应，两边必须共享同一个 nonce 来源，否则 CSP 挡掉自己。这会把现在「一次响应内生成」的模型拆成「跨进程对齐」。
2. **缓存键要重新对账。** 现在 `caches.default` 的键是完整 URL，公开 Worker 缓存、私有 Worker 也可能缓存，两份 TTL 不同步时会出现「页面是新的、接口是旧的」。
3. **部署不再原子。** 现在 `wrangler deploy` 一次上去，前后端永远同版本。拆成两个 Worker 就有中间态：新前端配旧接口。

对本站这种「一个 Worker、七个页面、四个写接口」的规模，拆分换来的边界感，抵不上这三条。

## 五、权限那条，第三次出现了

> 「权限判断只许出现在中间件和 can() 里，不许散在 handler。」

上一轮已经把这条落成了断言（`AP-15`：遍历 `src/*.js`，`.author_id` 与 `.id`/`is_admin` 的比较只许出现在 `auth.js`），`AP-16` 守审核态唯一来源，`AP-17` 守 null-safe。17/17 绿。

材料说「这条在加了多用户之后会变成你整套安全体系里最关键的一行」——**方向反了**。越权判定与用户数量无关：`is_admin` 只有 0 和 1 的时候，「能不能改别人的文章」这个问题就已经存在，而且已经有人踩过（上一轮 `index.js` 那两处）。加多用户不会让它变得更重要，只会让漏掉的后果从「改错一篇」变成「改错一个作者的十篇」。

所以这条不是「加了多用户才要守」，是**现在就必须守着，加不加多用户都一样**。

## 明说的没做

1. **没有重测首屏基线。** 材料给的对照方法（旧提交独立部署 + 两个 tail 交替抓）是唯一可信的做法，但它要动线上、要两次部署、要抓够样本，这一轮没做。所以这篇不提供任何新的性能数字，只指出 96 不能当基线用。
2. **KV / DO / Service Binding 一行没加。** `wrangler.jsonc` 的绑定还是五个，没多没少。
3. **CSP 没退回 Report-Only。** 第三次要求，第三次拒绝，理由不变。
4. **CFBlog 仍未核实到。** 两轮都搜不到，如果它真的存在，需要材料给仓库地址。
5. **只修了两处漏传栏目，没做「bust 参数自动化」。** 更彻底的做法是让 `bust()` 自己接收文章行、内部读 `category`，调用方不可能传错。没做的原因是它要改九处调用签名，而 `CB-10` 已经把错误形状挡住了——先让断言守，等下次真需要改 `bust()` 时一起做。
6. **`check-live` 四条仍红。** 本轮改动同样未部署。

## 复现条件

- 环境：本机 Node 22，仓库 `main`
- 触发：`node scripts/test-cache-bust.mjs`
- 期望：`CB-01`~`CB-10` 全绿；把 `api.js` 审核那行改回 `bust(url, [p.slug], [], db)` 后 `CB-10` 红并打印行号
- 实际：一致（注入后报 `api.js:698`，回滚后 10/10）

## 断言代码

```bash
node scripts/test-cache-bust.mjs    # CB-10 单篇写入必须带栏目
node scripts/test-auth-policy.mjs   # AP-15 全站白名单 / AP-16 / AP-17
npm test                            # 含 PITFALLS 双向对账（31 条）
```
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>材料的第一条性能实践方向是对的，但它举的那个问题<strong>本站已经有一个更严重的版本，而且是我自己造的</strong>——不是 KV 最终一致，是边缘缓存的 300 秒 TTL 加上两处漏传参数。</p>
<p>这一轮真正改的代码只有两行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// api.js 审核放行：栏目一起传</span>
ctx.<span class="tok-f">waitUntil</span>(<span class="tok-f">bust</span>(url, [p.slug], [p.category], db));
<span class="tok-c">// api.js 版本回滚：回滚会改栏目，新旧两个都清</span>
ctx.<span class="tok-f">waitUntil</span>(<span class="tok-f">bust</span>(url, [p.slug], [p.category, rev.category], db));</code></pre></div>
<p>原来两处都是 <code>bust(url, [p.slug], [], db)</code>。文章本体清了，<code>/cat/&lt;栏目&gt;</code> 没清。投稿放行的那一刻是它<strong>第一次</strong>进入栏目列表，栏目页却还压着 300 秒的旧 HTML——作者点进去看不见自己的稿子，以为没发出去。</p>
<div class="table-wrap"><table><thead><tr><th>材料条目</th><th>实测</th></tr></thead><tbody><tr><td>「Cloudflare <strong>Northstar</strong> 模板」</td><td>仓库是 <code>jroth1111/cloudflare_template</code>，个人项目，非 Cloudflare 官方；最后提交 2025-12-19，近一年未更新</td></tr><tr><td>Northstar「五个里唯一性能与权限边界感都做对」</td><td>Service Binding 那一件事确实做对了。但它带 <strong>Tailwind v4</strong>（<code>packages/ui</code> 就是 Tailwind entrypoint），与「保住 3KB CSS」直接冲突</td></tr><tr><td>「DO 的 rateLimit 比 D1 更省 subrequest」</td><td><strong>错</strong>。DO 调用本身就是一次 subrequest。真正不占 subrequest 的是 <code>[[ratelimits]]</code> binding（2025-09 GA，per-PoP，10/60 秒窗）</td></tr><tr><td>「TinyMCE 会顶掉你自研渲染器」</td><td>概念混淆。TinyMCE 是<strong>编辑器</strong>，<code>md.js</code> 是<strong>服务端渲染器</strong>；本站编辑器是 textarea + Monaco，不是富文本</td></tr><tr><td>「CSP 先 Report-Only 跑一周」</td><td><strong>第三次出现了</strong>。上一轮已核过：enforcing 上线已久，退回 Report-Only 是降档</td></tr><tr><td>「你测的 96ms 含渲染」</td><td>96 是 13 篇里「排队段」的数，不是优化后的总耗时。13 篇正文明确写着「549 → 96 跨了两个实验，属于拿两个不同实验的结果互相背书」——材料在批判别人拿数字当基线的那一条里，自己用了同一个用法</td></tr><tr><td>「KV 写路径主动失效」</td><td><strong>成立</strong>，而且本站已经在做（<code>bustPaths</code> + <code>postCacheDrop</code>），只是漏了两个维度</td></tr><tr><td>「首个用户自动管理员该删」</td><td><strong>成立</strong>，flare-stack README 现在仍写着这句</td></tr><tr><td>「模板的 API 数字不是你的首屏数字」</td><td><strong>成立</strong>，且是这轮材料里最有用的一条判断</td></tr><tr><td>lumi-cms 默认 <code>admin/123456</code></td><td><strong>成立</strong>，README 原话「默认用户: admin / 123456, lumi / 123456」</td></tr><tr><td>SonicJS 宣称「零冷启动、API 15–50ms」</td><td>出自它官网首页的对照表，单位与方法未公开（对比对象是 Strapi/Payload/Directus）</td></tr></tbody></table></div>
<h2 id="一-五候选-只看与本站冲突的那一列"><a class="h-anchor" href="#一-五候选-只看与本站冲突的那一列">#</a>一、五候选，只看与本站冲突的那一列</h2>
<div class="table-wrap"><table><thead><tr><th>项目</th><th>权限</th><th>性能卖点</th><th>与本站的冲突</th></tr></thead><tbody><tr><td>SonicJS (MIT)</td><td><code>requireAuth()</code> / <code>requireRole()</code> 中间件</td><td>边缘原生、Hono、<code>documents</code> 通用表、HTMX</td><td>表结构差一个数量级；HTMX 换掉现有一切前端交互</td></tr><tr><td>flare-stack (GPL-3.0)</td><td>Better Auth</td><td>SSR + D1 FTS + KV + DO 限流 + Queues</td><td>React 19 + Tailwind 4；GPL 传染；首用户即管理员</td></tr><tr><td>Cloudcore (MIT)</td><td><code>role</code> 单列 + <code>PERMISSIONS</code> 常量表</td><td>块式内容、公开只读 REST</td><td>React 管理端；README 建议生产环境挂 Cloudflare Access 后面</td></tr><tr><td>CFBlog</td><td>5 级角色</td><td>状态机、R2、AI slug</td><td><strong>核实不到这个项目</strong>（上一轮已记，本轮仍未找到出处）</td></tr><tr><td>cf-astro-blog-starter</td><td>JWT + Turnstile，单管理员</td><td><code>src/middleware.ts</code> 集中响应头、Astro SSR 直查 D1</td><td>不是多用户，直接出局</td></tr><tr><td>Northstar</td><td>Better Auth</td><td>Service Binding 拆公开/私有 Worker</td><td>个人仓库、一年未更新、带 Tailwind v4</td></tr></tbody></table></div>
<p>Northstar 值得单独说一句，但和材料说的不一样：<strong>它做对的只有 Service Binding 这一件</strong>，而这一件的价值在本站是负的。理由在第四节。</p>
<h2 id="二-材料对的那一条判断-比它自己意识到的更重要"><a class="h-anchor" href="#二-材料对的那一条判断-比它自己意识到的更重要">#</a>二、材料对的那一条判断，比它自己意识到的更重要</h2>
<blockquote><p>「别拿模板的 API 数字当你的首屏数字。」</p></blockquote>
<p>这是这轮材料里唯一能改变决策的一句话。SonicJS 的「零冷启动、API 15–50ms」测的是<strong>一次 API 响应</strong>；13 篇测的是<strong>一次完整 HTML 直出</strong>，含 4~6 次 D1 查询、Markdown 渲染、模板拼装、nonce 注入。这两件事之间隔着渲染，量级差一个数量级不是异常，是必然。</p>
<p>但紧接着材料就把 96 当成了「你的首屏数字」。13 篇第 3 行的原话是：</p>
<blockquote><p>549 和 96 之间隔着两个变量：一个是冷启动转热，一个才是代码改动。把这俩混在一起说「我只改了一件事就把 549 变成 96」，属于拿两个不同实验的结果互相背书。</p></blockquote>
<p>所以真要基线，只能重测，而且要用材料第四条自己给的方法：旧提交独立部署、两个 tail 同时抓、请求交替发。这一轮没做，理由见「明说的没做」。</p>
<h2 id="三-kv-那条实践-方向对-但本站的问题不在-kv"><a class="h-anchor" href="#三-kv-那条实践-方向对-但本站的问题不在-kv">#</a>三、KV 那条实践：方向对，但本站的问题不在 KV</h2>
<p>材料说 <code>withCache(kv, key, ttl, fn)</code> 的标准写法是「写路径主动失效，别只靠 TTL」，并提醒 KV 是全球最终一致、传播约 60 秒。</p>
<p><strong>本站没有 KV。</strong> <code>wrangler.jsonc</code> 的绑定只有 <code>ASSETS</code> / <code>DB</code> / <code>BUCKET</code> / <code>AI</code> / <code>CF_VERSION_METADATA</code>。理由上一轮记过：D1 才是真缓存层，KV 是「读写比极高、能容忍几秒陈旧」的场景——本站的文章列表页有 300 秒边缘缓存，加一层 60 秒的 KV 只是把「旧多久」从 300 秒降到 60 秒，代价是引入一个最终一致的层。</p>
<p><strong>但「写后读到旧值」这个问题本站有，只是来源不同。</strong></p>
<p><code>src/cache.js</code> 里：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">const</span> EDGE_TTL = <span class="tok-n">300</span>;
<span class="tok-k">export</span> <span class="tok-k">const</span> EDGE_SWR = <span class="tok-n">86400</span>;</code></pre></div>
<p>所有列表页走 <code>s-maxage=300, stale-while-revalidate=86400</code>。300 秒内边缘直接吐旧副本，300 秒后先吐 stale 再后台刷新。所以「旧多久」的窗口比 KV 的 60 秒还长——<strong>只不过本站有主动失效，能把这个窗口压到接近零</strong>。</p>
<p>前提是每次写入都把该清的维度清全了。</p>
<h3 id="两处没清全"><a class="h-anchor" href="#两处没清全">#</a>两处没清全</h3>
<p><code>bust()</code> 的签名是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">bust</span>(url, slugs = [], cats = [], db = <span class="tok-k">null</span>)</code></pre></div>
<p>它拼的清单是：固定的 <code>/</code>、<code>/archive</code>、<code>/categories</code>、<code>/series</code>，加上 <code>slugs</code> 里每篇的两条路径，加上 <code>cats</code> 里每个栏目一条 <code>/cat/&lt;栏目&gt;</code>，加上从库里枚举的全部 tag 与全部 series。</p>
<p>tag 和 series 是查库全量枚举的，所以漏不了。<strong>栏目是唯一依赖调用方传参的维度。</strong></p>
<p>全站九处调用里，两处传了空数组：</p>
<div class="table-wrap"><table><thead><tr><th>位置</th><th>场景</th><th>后果</th></tr></thead><tbody><tr><td><code>api.js:696</code></td><td><code>/api/review/:id</code> 审核通过/驳回</td><td>放行前稿件是 <code>pending</code>，不在任何列表里；放行那一刻才第一次进 <code>/cat/&lt;栏目&gt;</code>，而那一页还压着 300 秒旧 HTML</td></tr><tr><td><code>api.js:1012</code></td><td><code>/api/posts/:id/restore</code> 版本回滚</td><td>回滚会连 <code>category</code> 一起改回旧值，新旧两个栏目都该清，实际一个都没清</td></tr></tbody></table></div>
<p>第二处更隐蔽：回滚的 UPDATE 语句里明明写着 <code>category=?</code>，读的人一眼能看到「栏目变了」，但下一行清缓存只传了 slug。<strong>这两行相邻，中间没有任何东西提示它们不一致。</strong></p>
<h3 id="断言怎么守"><a class="h-anchor" href="#断言怎么守">#</a>断言怎么守</h3>
<p><code>CB-06</code> 已经在守「四条文章写路径都挂了 bust」，但它守的是<strong>挂了没有</strong>，不是<strong>参数传全没有</strong>。这两件事差一个维度。所以加了 <code>CB-10</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 凡第二参数带 slug 的 bust 调用，第三参数不许为空数组</span>
<span class="tok-k">const</span> emptyCatsWithSlug = api.<span class="tok-f">split</span>(<span class="tok-s">&#39;\n&#39;</span>)
  .<span class="tok-f">filter</span>((l) =&gt; /bust\(url,\s*\[[^\]]+\],\s*\[\]/.<span class="tok-f">test</span>(l));
<span class="tok-k">if</span> (emptyCatsWithSlug.length) → FAIL，打印行号</code></pre></div>
<p>判据是<strong>形状</strong>而不是次数：带具体 slug 的写入，必然影响它所属的栏目，所以第三参数不许为空。注入验证：把审核那行改回 <code>[]</code>，<code>CB-10</code> 红并报 <code>api.js:698</code>；改回来，10/10 全绿。</p>
<p>这条断言的价值在于它守的东西<strong>没有任何功能测试能抓到</strong>——漏清时响应是 200、内容正确、只是慢 5 分钟上线。功能测试全绿，人工验收也全绿。</p>
<h2 id="四-为什么不上-kv-do-service-binding"><a class="h-anchor" href="#四-为什么不上-kv-do-service-binding">#</a>四、为什么不上 KV、DO、Service Binding</h2>
<p>三样都被材料点名，三样我都查了，三样都不上，理由各不相同。</p>
<p><strong>KV 不上</strong>：把 300 秒的一致性问题换成 60 秒的一致性问题。本站的写入频率是「一天一篇」，<code>bustPaths</code> 一次清几十个 key，成本可忽略；换成 KV 要维护一套 key 命名、TTL、失效三处对齐，收益是「miss 时快几十毫秒」——而 miss 已经被 D1 的进程内 LRU 和边缘缓存挡住了。</p>
<p><strong>DO 不上，而且材料那句是错的。</strong> 「DO 的 rateLimit 比 D1 更省 subrequest」——Cloudflare 自己的文档把 subrequest 定义为「Worker 发起的每一次 fetch，包括对 D1、R2、KV、Durable Objects 的调用」。DO 调用是 subrequest，D1 查询也是 subrequest，<strong>两者都是 1 次</strong>。DO 真正换来的是「全局单点串行」，代价是每次多一次网络往返（实测报告 10–50ms，冷启 ~100ms）。</p>
<p>对本站的限流：现在是一条 <code>INSERT ... ON CONFLICT DO UPDATE</code> 原子递增，1 次写、精确、全局限流（D1 是单一主库）。换 DO 是 1 次 subrequest + 一次往返 + 一个要单独部署和监控的类——纯粹升成本。</p>
<p>材料可能想说的是 <strong><code>[[ratelimits]]</code> binding</strong>：它确实不占 subrequest（不走网络，边缘本地判定），但它是 <strong>per-PoP</strong> 计数，300 多个 PoP 各自算一份，10 秒或 60 秒固定窗口。适合挡「同一个 IP 疯狂刷登录」，不适合「这个账号今天只能发 5 篇」这种精确配额。本站要的是后者。</p>
<p><strong>Service Binding 不上，但它是五个方案里唯一值得记下来的。</strong> 把 <code>/api/*</code> 转到私有 Worker，公开入口只剩页面渲染，私有 Worker 没有公网 URL。Cloudflare 文档说它「零额外延迟、默认同线程、不增加成本」——技术上是干净的。</p>
<p>不做的理由是收益为负：</p>
<ol><li><strong>nonce 要跨 Worker 传。</strong> CSP 的 nonce 在公开 Worker 生成、注入 HTML；私有 Worker 若也要输出任何带脚本的响应，两边必须共享同一个 nonce 来源，否则 CSP 挡掉自己。这会把现在「一次响应内生成」的模型拆成「跨进程对齐」。</li><li><strong>缓存键要重新对账。</strong> 现在 <code>caches.default</code> 的键是完整 URL，公开 Worker 缓存、私有 Worker 也可能缓存，两份 TTL 不同步时会出现「页面是新的、接口是旧的」。</li><li><strong>部署不再原子。</strong> 现在 <code>wrangler deploy</code> 一次上去，前后端永远同版本。拆成两个 Worker 就有中间态：新前端配旧接口。</li></ol>
<p>对本站这种「一个 Worker、七个页面、四个写接口」的规模，拆分换来的边界感，抵不上这三条。</p>
<h2 id="五-权限那条-第三次出现了"><a class="h-anchor" href="#五-权限那条-第三次出现了">#</a>五、权限那条，第三次出现了</h2>
<blockquote><p>「权限判断只许出现在中间件和 can() 里，不许散在 handler。」</p></blockquote>
<p>上一轮已经把这条落成了断言（<code>AP-15</code>：遍历 <code>src/*.js</code>，<code>.author_id</code> 与 <code>.id</code>/<code>is_admin</code> 的比较只许出现在 <code>auth.js</code>），<code>AP-16</code> 守审核态唯一来源，<code>AP-17</code> 守 null-safe。17/17 绿。</p>
<p>材料说「这条在加了多用户之后会变成你整套安全体系里最关键的一行」——<strong>方向反了</strong>。越权判定与用户数量无关：<code>is_admin</code> 只有 0 和 1 的时候，「能不能改别人的文章」这个问题就已经存在，而且已经有人踩过（上一轮 <code>index.js</code> 那两处）。加多用户不会让它变得更重要，只会让漏掉的后果从「改错一篇」变成「改错一个作者的十篇」。</p>
<p>所以这条不是「加了多用户才要守」，是<strong>现在就必须守着，加不加多用户都一样</strong>。</p>
<h2 id="明说的没做"><a class="h-anchor" href="#明说的没做">#</a>明说的没做</h2>
<ol><li><strong>没有重测首屏基线。</strong> 材料给的对照方法（旧提交独立部署 + 两个 tail 交替抓）是唯一可信的做法，但它要动线上、要两次部署、要抓够样本，这一轮没做。所以这篇不提供任何新的性能数字，只指出 96 不能当基线用。</li><li><strong>KV / DO / Service Binding 一行没加。</strong> <code>wrangler.jsonc</code> 的绑定还是五个，没多没少。</li><li><strong>CSP 没退回 Report-Only。</strong> 第三次要求，第三次拒绝，理由不变。</li><li><strong>CFBlog 仍未核实到。</strong> 两轮都搜不到，如果它真的存在，需要材料给仓库地址。</li><li><strong>只修了两处漏传栏目，没做「bust 参数自动化」。</strong> 更彻底的做法是让 <code>bust()</code> 自己接收文章行、内部读 <code>category</code>，调用方不可能传错。没做的原因是它要改九处调用签名，而 <code>CB-10</code> 已经把错误形状挡住了——先让断言守，等下次真需要改 <code>bust()</code> 时一起做。</li><li><strong><code>check-live</code> 四条仍红。</strong> 本轮改动同样未部署。</li></ol>
<h2 id="复现条件"><a class="h-anchor" href="#复现条件">#</a>复现条件</h2>
<ul><li>环境：本机 Node 22，仓库 <code>main</code></li><li>触发：<code>node scripts/test-cache-bust.mjs</code></li><li>期望：<code>CB-01</code>~<code>CB-10</code> 全绿；把 <code>api.js</code> 审核那行改回 <code>bust(url, [p.slug], [], db)</code> 后 <code>CB-10</code> 红并打印行号</li><li>实际：一致（注入后报 <code>api.js:698</code>，回滚后 10/10）</li></ul>
<h2 id="断言代码"><a class="h-anchor" href="#断言代码">#</a>断言代码</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/test-cache-bust.mjs    <span class="tok-c"># CB-10 单篇写入必须带栏目</span>
<span class="tok-k">node</span> scripts/test-auth-policy.mjs   <span class="tok-c"># AP-15 全站白名单 / AP-16 / AP-17</span>
<span class="tok-k">npm</span> test                            <span class="tok-c"># 含 PITFALLS 双向对账（31 条）</span></code></pre></div>', '', 'teardown', 'Northstar 是个人仓库且带 Tailwind v4，与 3KB CSS 冲突；"DO 更省 subrequest"是错的，DO 调用本身计一次，不占的是 ratelimits binding；TinyMCE 顶掉的是编辑器不是渲染器。材料把 96 当"你的首屏数字"，正好犯了 13 篇批判过的"两个实验互相背书"。唯一能用的是：模板数字不能当自己的基线。',
        '', 0, 0, 0, 1, '2027-08-25 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '模板的 15ms 不是你的 96ms：五个候选里只有一条判断能用', content = '## 结论

材料的第一条性能实践方向是对的，但它举的那个问题**本站已经有一个更严重的版本，而且是我自己造的**——不是 KV 最终一致，是边缘缓存的 300 秒 TTL 加上两处漏传参数。

这一轮真正改的代码只有两行：

```js
// api.js 审核放行：栏目一起传
ctx.waitUntil(bust(url, [p.slug], [p.category], db));
// api.js 版本回滚：回滚会改栏目，新旧两个都清
ctx.waitUntil(bust(url, [p.slug], [p.category, rev.category], db));
```

原来两处都是 `bust(url, [p.slug], [], db)`。文章本体清了，`/cat/<栏目>` 没清。投稿放行的那一刻是它**第一次**进入栏目列表，栏目页却还压着 300 秒的旧 HTML——作者点进去看不见自己的稿子，以为没发出去。

| 材料条目 | 实测 |
|---|---|
| 「Cloudflare **Northstar** 模板」 | 仓库是 `jroth1111/cloudflare_template`，个人项目，非 Cloudflare 官方；最后提交 2025-12-19，近一年未更新 |
| Northstar「五个里唯一性能与权限边界感都做对」 | Service Binding 那一件事确实做对了。但它带 **Tailwind v4**（`packages/ui` 就是 Tailwind entrypoint），与「保住 3KB CSS」直接冲突 |
| 「DO 的 rateLimit 比 D1 更省 subrequest」 | **错**。DO 调用本身就是一次 subrequest。真正不占 subrequest 的是 `[[ratelimits]]` binding（2025-09 GA，per-PoP，10/60 秒窗） |
| 「TinyMCE 会顶掉你自研渲染器」 | 概念混淆。TinyMCE 是**编辑器**，`md.js` 是**服务端渲染器**；本站编辑器是 textarea + Monaco，不是富文本 |
| 「CSP 先 Report-Only 跑一周」 | **第三次出现了**。上一轮已核过：enforcing 上线已久，退回 Report-Only 是降档 |
| 「你测的 96ms 含渲染」 | 96 是 13 篇里「排队段」的数，不是优化后的总耗时。13 篇正文明确写着「549 → 96 跨了两个实验，属于拿两个不同实验的结果互相背书」——材料在批判别人拿数字当基线的那一条里，自己用了同一个用法 |
| 「KV 写路径主动失效」 | **成立**，而且本站已经在做（`bustPaths` + `postCacheDrop`），只是漏了两个维度 |
| 「首个用户自动管理员该删」 | **成立**，flare-stack README 现在仍写着这句 |
| 「模板的 API 数字不是你的首屏数字」 | **成立**，且是这轮材料里最有用的一条判断 |
| lumi-cms 默认 `admin/123456` | **成立**，README 原话「默认用户: admin / 123456, lumi / 123456」 |
| SonicJS 宣称「零冷启动、API 15–50ms」 | 出自它官网首页的对照表，单位与方法未公开（对比对象是 Strapi/Payload/Directus） |

## 一、五候选，只看与本站冲突的那一列

| 项目 | 权限 | 性能卖点 | 与本站的冲突 |
|---|---|---|---|
| SonicJS (MIT) | `requireAuth()` / `requireRole()` 中间件 | 边缘原生、Hono、`documents` 通用表、HTMX | 表结构差一个数量级；HTMX 换掉现有一切前端交互 |
| flare-stack (GPL-3.0) | Better Auth | SSR + D1 FTS + KV + DO 限流 + Queues | React 19 + Tailwind 4；GPL 传染；首用户即管理员 |
| Cloudcore (MIT) | `role` 单列 + `PERMISSIONS` 常量表 | 块式内容、公开只读 REST | React 管理端；README 建议生产环境挂 Cloudflare Access 后面 |
| CFBlog | 5 级角色 | 状态机、R2、AI slug | **核实不到这个项目**（上一轮已记，本轮仍未找到出处） |
| cf-astro-blog-starter | JWT + Turnstile，单管理员 | `src/middleware.ts` 集中响应头、Astro SSR 直查 D1 | 不是多用户，直接出局 |
| Northstar | Better Auth | Service Binding 拆公开/私有 Worker | 个人仓库、一年未更新、带 Tailwind v4 |

Northstar 值得单独说一句，但和材料说的不一样：**它做对的只有 Service Binding 这一件**，而这一件的价值在本站是负的。理由在第四节。

## 二、材料对的那一条判断，比它自己意识到的更重要

> 「别拿模板的 API 数字当你的首屏数字。」

这是这轮材料里唯一能改变决策的一句话。SonicJS 的「零冷启动、API 15–50ms」测的是**一次 API 响应**；13 篇测的是**一次完整 HTML 直出**，含 4~6 次 D1 查询、Markdown 渲染、模板拼装、nonce 注入。这两件事之间隔着渲染，量级差一个数量级不是异常，是必然。

但紧接着材料就把 96 当成了「你的首屏数字」。13 篇第 3 行的原话是：

> 549 和 96 之间隔着两个变量：一个是冷启动转热，一个才是代码改动。把这俩混在一起说「我只改了一件事就把 549 变成 96」，属于拿两个不同实验的结果互相背书。

所以真要基线，只能重测，而且要用材料第四条自己给的方法：旧提交独立部署、两个 tail 同时抓、请求交替发。这一轮没做，理由见「明说的没做」。

## 三、KV 那条实践：方向对，但本站的问题不在 KV

材料说 `withCache(kv, key, ttl, fn)` 的标准写法是「写路径主动失效，别只靠 TTL」，并提醒 KV 是全球最终一致、传播约 60 秒。

**本站没有 KV。** `wrangler.jsonc` 的绑定只有 `ASSETS` / `DB` / `BUCKET` / `AI` / `CF_VERSION_METADATA`。理由上一轮记过：D1 才是真缓存层，KV 是「读写比极高、能容忍几秒陈旧」的场景——本站的文章列表页有 300 秒边缘缓存，加一层 60 秒的 KV 只是把「旧多久」从 300 秒降到 60 秒，代价是引入一个最终一致的层。

**但「写后读到旧值」这个问题本站有，只是来源不同。**

`src/cache.js` 里：

```js
export const EDGE_TTL = 300;
export const EDGE_SWR = 86400;
```

所有列表页走 `s-maxage=300, stale-while-revalidate=86400`。300 秒内边缘直接吐旧副本，300 秒后先吐 stale 再后台刷新。所以「旧多久」的窗口比 KV 的 60 秒还长——**只不过本站有主动失效，能把这个窗口压到接近零**。

前提是每次写入都把该清的维度清全了。

### 两处没清全

`bust()` 的签名是：

```js
async function bust(url, slugs = [], cats = [], db = null)
```

它拼的清单是：固定的 `/`、`/archive`、`/categories`、`/series`，加上 `slugs` 里每篇的两条路径，加上 `cats` 里每个栏目一条 `/cat/<栏目>`，加上从库里枚举的全部 tag 与全部 series。

tag 和 series 是查库全量枚举的，所以漏不了。**栏目是唯一依赖调用方传参的维度。**

全站九处调用里，两处传了空数组：

| 位置 | 场景 | 后果 |
|---|---|---|
| `api.js:696` | `/api/review/:id` 审核通过/驳回 | 放行前稿件是 `pending`，不在任何列表里；放行那一刻才第一次进 `/cat/<栏目>`，而那一页还压着 300 秒旧 HTML |
| `api.js:1012` | `/api/posts/:id/restore` 版本回滚 | 回滚会连 `category` 一起改回旧值，新旧两个栏目都该清，实际一个都没清 |

第二处更隐蔽：回滚的 UPDATE 语句里明明写着 `category=?`，读的人一眼能看到「栏目变了」，但下一行清缓存只传了 slug。**这两行相邻，中间没有任何东西提示它们不一致。**

### 断言怎么守

`CB-06` 已经在守「四条文章写路径都挂了 bust」，但它守的是**挂了没有**，不是**参数传全没有**。这两件事差一个维度。所以加了 `CB-10`：

```js
// 凡第二参数带 slug 的 bust 调用，第三参数不许为空数组
const emptyCatsWithSlug = api.split(''\n'')
  .filter((l) => /bust\(url,\s*\[[^\]]+\],\s*\[\]/.test(l));
if (emptyCatsWithSlug.length) → FAIL，打印行号
```

判据是**形状**而不是次数：带具体 slug 的写入，必然影响它所属的栏目，所以第三参数不许为空。注入验证：把审核那行改回 `[]`，`CB-10` 红并报 `api.js:698`；改回来，10/10 全绿。

这条断言的价值在于它守的东西**没有任何功能测试能抓到**——漏清时响应是 200、内容正确、只是慢 5 分钟上线。功能测试全绿，人工验收也全绿。

## 四、为什么不上 KV、DO、Service Binding

三样都被材料点名，三样我都查了，三样都不上，理由各不相同。

**KV 不上**：把 300 秒的一致性问题换成 60 秒的一致性问题。本站的写入频率是「一天一篇」，`bustPaths` 一次清几十个 key，成本可忽略；换成 KV 要维护一套 key 命名、TTL、失效三处对齐，收益是「miss 时快几十毫秒」——而 miss 已经被 D1 的进程内 LRU 和边缘缓存挡住了。

**DO 不上，而且材料那句是错的。** 「DO 的 rateLimit 比 D1 更省 subrequest」——Cloudflare 自己的文档把 subrequest 定义为「Worker 发起的每一次 fetch，包括对 D1、R2、KV、Durable Objects 的调用」。DO 调用是 subrequest，D1 查询也是 subrequest，**两者都是 1 次**。DO 真正换来的是「全局单点串行」，代价是每次多一次网络往返（实测报告 10–50ms，冷启 ~100ms）。

对本站的限流：现在是一条 `INSERT ... ON CONFLICT DO UPDATE` 原子递增，1 次写、精确、全局限流（D1 是单一主库）。换 DO 是 1 次 subrequest + 一次往返 + 一个要单独部署和监控的类——纯粹升成本。

材料可能想说的是 **`[[ratelimits]]` binding**：它确实不占 subrequest（不走网络，边缘本地判定），但它是 **per-PoP** 计数，300 多个 PoP 各自算一份，10 秒或 60 秒固定窗口。适合挡「同一个 IP 疯狂刷登录」，不适合「这个账号今天只能发 5 篇」这种精确配额。本站要的是后者。

**Service Binding 不上，但它是五个方案里唯一值得记下来的。** 把 `/api/*` 转到私有 Worker，公开入口只剩页面渲染，私有 Worker 没有公网 URL。Cloudflare 文档说它「零额外延迟、默认同线程、不增加成本」——技术上是干净的。

不做的理由是收益为负：

1. **nonce 要跨 Worker 传。** CSP 的 nonce 在公开 Worker 生成、注入 HTML；私有 Worker 若也要输出任何带脚本的响应，两边必须共享同一个 nonce 来源，否则 CSP 挡掉自己。这会把现在「一次响应内生成」的模型拆成「跨进程对齐」。
2. **缓存键要重新对账。** 现在 `caches.default` 的键是完整 URL，公开 Worker 缓存、私有 Worker 也可能缓存，两份 TTL 不同步时会出现「页面是新的、接口是旧的」。
3. **部署不再原子。** 现在 `wrangler deploy` 一次上去，前后端永远同版本。拆成两个 Worker 就有中间态：新前端配旧接口。

对本站这种「一个 Worker、七个页面、四个写接口」的规模，拆分换来的边界感，抵不上这三条。

## 五、权限那条，第三次出现了

> 「权限判断只许出现在中间件和 can() 里，不许散在 handler。」

上一轮已经把这条落成了断言（`AP-15`：遍历 `src/*.js`，`.author_id` 与 `.id`/`is_admin` 的比较只许出现在 `auth.js`），`AP-16` 守审核态唯一来源，`AP-17` 守 null-safe。17/17 绿。

材料说「这条在加了多用户之后会变成你整套安全体系里最关键的一行」——**方向反了**。越权判定与用户数量无关：`is_admin` 只有 0 和 1 的时候，「能不能改别人的文章」这个问题就已经存在，而且已经有人踩过（上一轮 `index.js` 那两处）。加多用户不会让它变得更重要，只会让漏掉的后果从「改错一篇」变成「改错一个作者的十篇」。

所以这条不是「加了多用户才要守」，是**现在就必须守着，加不加多用户都一样**。

## 明说的没做

1. **没有重测首屏基线。** 材料给的对照方法（旧提交独立部署 + 两个 tail 交替抓）是唯一可信的做法，但它要动线上、要两次部署、要抓够样本，这一轮没做。所以这篇不提供任何新的性能数字，只指出 96 不能当基线用。
2. **KV / DO / Service Binding 一行没加。** `wrangler.jsonc` 的绑定还是五个，没多没少。
3. **CSP 没退回 Report-Only。** 第三次要求，第三次拒绝，理由不变。
4. **CFBlog 仍未核实到。** 两轮都搜不到，如果它真的存在，需要材料给仓库地址。
5. **只修了两处漏传栏目，没做「bust 参数自动化」。** 更彻底的做法是让 `bust()` 自己接收文章行、内部读 `category`，调用方不可能传错。没做的原因是它要改九处调用签名，而 `CB-10` 已经把错误形状挡住了——先让断言守，等下次真需要改 `bust()` 时一起做。
6. **`check-live` 四条仍红。** 本轮改动同样未部署。

## 复现条件

- 环境：本机 Node 22，仓库 `main`
- 触发：`node scripts/test-cache-bust.mjs`
- 期望：`CB-01`~`CB-10` 全绿；把 `api.js` 审核那行改回 `bust(url, [p.slug], [], db)` 后 `CB-10` 红并打印行号
- 实际：一致（注入后报 `api.js:698`，回滚后 10/10）

## 断言代码

```bash
node scripts/test-cache-bust.mjs    # CB-10 单篇写入必须带栏目
node scripts/test-auth-policy.mjs   # AP-15 全站白名单 / AP-16 / AP-17
npm test                            # 含 PITFALLS 双向对账（31 条）
```
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>材料的第一条性能实践方向是对的，但它举的那个问题<strong>本站已经有一个更严重的版本，而且是我自己造的</strong>——不是 KV 最终一致，是边缘缓存的 300 秒 TTL 加上两处漏传参数。</p>
<p>这一轮真正改的代码只有两行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// api.js 审核放行：栏目一起传</span>
ctx.<span class="tok-f">waitUntil</span>(<span class="tok-f">bust</span>(url, [p.slug], [p.category], db));
<span class="tok-c">// api.js 版本回滚：回滚会改栏目，新旧两个都清</span>
ctx.<span class="tok-f">waitUntil</span>(<span class="tok-f">bust</span>(url, [p.slug], [p.category, rev.category], db));</code></pre></div>
<p>原来两处都是 <code>bust(url, [p.slug], [], db)</code>。文章本体清了，<code>/cat/&lt;栏目&gt;</code> 没清。投稿放行的那一刻是它<strong>第一次</strong>进入栏目列表，栏目页却还压着 300 秒的旧 HTML——作者点进去看不见自己的稿子，以为没发出去。</p>
<div class="table-wrap"><table><thead><tr><th>材料条目</th><th>实测</th></tr></thead><tbody><tr><td>「Cloudflare <strong>Northstar</strong> 模板」</td><td>仓库是 <code>jroth1111/cloudflare_template</code>，个人项目，非 Cloudflare 官方；最后提交 2025-12-19，近一年未更新</td></tr><tr><td>Northstar「五个里唯一性能与权限边界感都做对」</td><td>Service Binding 那一件事确实做对了。但它带 <strong>Tailwind v4</strong>（<code>packages/ui</code> 就是 Tailwind entrypoint），与「保住 3KB CSS」直接冲突</td></tr><tr><td>「DO 的 rateLimit 比 D1 更省 subrequest」</td><td><strong>错</strong>。DO 调用本身就是一次 subrequest。真正不占 subrequest 的是 <code>[[ratelimits]]</code> binding（2025-09 GA，per-PoP，10/60 秒窗）</td></tr><tr><td>「TinyMCE 会顶掉你自研渲染器」</td><td>概念混淆。TinyMCE 是<strong>编辑器</strong>，<code>md.js</code> 是<strong>服务端渲染器</strong>；本站编辑器是 textarea + Monaco，不是富文本</td></tr><tr><td>「CSP 先 Report-Only 跑一周」</td><td><strong>第三次出现了</strong>。上一轮已核过：enforcing 上线已久，退回 Report-Only 是降档</td></tr><tr><td>「你测的 96ms 含渲染」</td><td>96 是 13 篇里「排队段」的数，不是优化后的总耗时。13 篇正文明确写着「549 → 96 跨了两个实验，属于拿两个不同实验的结果互相背书」——材料在批判别人拿数字当基线的那一条里，自己用了同一个用法</td></tr><tr><td>「KV 写路径主动失效」</td><td><strong>成立</strong>，而且本站已经在做（<code>bustPaths</code> + <code>postCacheDrop</code>），只是漏了两个维度</td></tr><tr><td>「首个用户自动管理员该删」</td><td><strong>成立</strong>，flare-stack README 现在仍写着这句</td></tr><tr><td>「模板的 API 数字不是你的首屏数字」</td><td><strong>成立</strong>，且是这轮材料里最有用的一条判断</td></tr><tr><td>lumi-cms 默认 <code>admin/123456</code></td><td><strong>成立</strong>，README 原话「默认用户: admin / 123456, lumi / 123456」</td></tr><tr><td>SonicJS 宣称「零冷启动、API 15–50ms」</td><td>出自它官网首页的对照表，单位与方法未公开（对比对象是 Strapi/Payload/Directus）</td></tr></tbody></table></div>
<h2 id="一-五候选-只看与本站冲突的那一列"><a class="h-anchor" href="#一-五候选-只看与本站冲突的那一列">#</a>一、五候选，只看与本站冲突的那一列</h2>
<div class="table-wrap"><table><thead><tr><th>项目</th><th>权限</th><th>性能卖点</th><th>与本站的冲突</th></tr></thead><tbody><tr><td>SonicJS (MIT)</td><td><code>requireAuth()</code> / <code>requireRole()</code> 中间件</td><td>边缘原生、Hono、<code>documents</code> 通用表、HTMX</td><td>表结构差一个数量级；HTMX 换掉现有一切前端交互</td></tr><tr><td>flare-stack (GPL-3.0)</td><td>Better Auth</td><td>SSR + D1 FTS + KV + DO 限流 + Queues</td><td>React 19 + Tailwind 4；GPL 传染；首用户即管理员</td></tr><tr><td>Cloudcore (MIT)</td><td><code>role</code> 单列 + <code>PERMISSIONS</code> 常量表</td><td>块式内容、公开只读 REST</td><td>React 管理端；README 建议生产环境挂 Cloudflare Access 后面</td></tr><tr><td>CFBlog</td><td>5 级角色</td><td>状态机、R2、AI slug</td><td><strong>核实不到这个项目</strong>（上一轮已记，本轮仍未找到出处）</td></tr><tr><td>cf-astro-blog-starter</td><td>JWT + Turnstile，单管理员</td><td><code>src/middleware.ts</code> 集中响应头、Astro SSR 直查 D1</td><td>不是多用户，直接出局</td></tr><tr><td>Northstar</td><td>Better Auth</td><td>Service Binding 拆公开/私有 Worker</td><td>个人仓库、一年未更新、带 Tailwind v4</td></tr></tbody></table></div>
<p>Northstar 值得单独说一句，但和材料说的不一样：<strong>它做对的只有 Service Binding 这一件</strong>，而这一件的价值在本站是负的。理由在第四节。</p>
<h2 id="二-材料对的那一条判断-比它自己意识到的更重要"><a class="h-anchor" href="#二-材料对的那一条判断-比它自己意识到的更重要">#</a>二、材料对的那一条判断，比它自己意识到的更重要</h2>
<blockquote><p>「别拿模板的 API 数字当你的首屏数字。」</p></blockquote>
<p>这是这轮材料里唯一能改变决策的一句话。SonicJS 的「零冷启动、API 15–50ms」测的是<strong>一次 API 响应</strong>；13 篇测的是<strong>一次完整 HTML 直出</strong>，含 4~6 次 D1 查询、Markdown 渲染、模板拼装、nonce 注入。这两件事之间隔着渲染，量级差一个数量级不是异常，是必然。</p>
<p>但紧接着材料就把 96 当成了「你的首屏数字」。13 篇第 3 行的原话是：</p>
<blockquote><p>549 和 96 之间隔着两个变量：一个是冷启动转热，一个才是代码改动。把这俩混在一起说「我只改了一件事就把 549 变成 96」，属于拿两个不同实验的结果互相背书。</p></blockquote>
<p>所以真要基线，只能重测，而且要用材料第四条自己给的方法：旧提交独立部署、两个 tail 同时抓、请求交替发。这一轮没做，理由见「明说的没做」。</p>
<h2 id="三-kv-那条实践-方向对-但本站的问题不在-kv"><a class="h-anchor" href="#三-kv-那条实践-方向对-但本站的问题不在-kv">#</a>三、KV 那条实践：方向对，但本站的问题不在 KV</h2>
<p>材料说 <code>withCache(kv, key, ttl, fn)</code> 的标准写法是「写路径主动失效，别只靠 TTL」，并提醒 KV 是全球最终一致、传播约 60 秒。</p>
<p><strong>本站没有 KV。</strong> <code>wrangler.jsonc</code> 的绑定只有 <code>ASSETS</code> / <code>DB</code> / <code>BUCKET</code> / <code>AI</code> / <code>CF_VERSION_METADATA</code>。理由上一轮记过：D1 才是真缓存层，KV 是「读写比极高、能容忍几秒陈旧」的场景——本站的文章列表页有 300 秒边缘缓存，加一层 60 秒的 KV 只是把「旧多久」从 300 秒降到 60 秒，代价是引入一个最终一致的层。</p>
<p><strong>但「写后读到旧值」这个问题本站有，只是来源不同。</strong></p>
<p><code>src/cache.js</code> 里：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">const</span> EDGE_TTL = <span class="tok-n">300</span>;
<span class="tok-k">export</span> <span class="tok-k">const</span> EDGE_SWR = <span class="tok-n">86400</span>;</code></pre></div>
<p>所有列表页走 <code>s-maxage=300, stale-while-revalidate=86400</code>。300 秒内边缘直接吐旧副本，300 秒后先吐 stale 再后台刷新。所以「旧多久」的窗口比 KV 的 60 秒还长——<strong>只不过本站有主动失效，能把这个窗口压到接近零</strong>。</p>
<p>前提是每次写入都把该清的维度清全了。</p>
<h3 id="两处没清全"><a class="h-anchor" href="#两处没清全">#</a>两处没清全</h3>
<p><code>bust()</code> 的签名是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">bust</span>(url, slugs = [], cats = [], db = <span class="tok-k">null</span>)</code></pre></div>
<p>它拼的清单是：固定的 <code>/</code>、<code>/archive</code>、<code>/categories</code>、<code>/series</code>，加上 <code>slugs</code> 里每篇的两条路径，加上 <code>cats</code> 里每个栏目一条 <code>/cat/&lt;栏目&gt;</code>，加上从库里枚举的全部 tag 与全部 series。</p>
<p>tag 和 series 是查库全量枚举的，所以漏不了。<strong>栏目是唯一依赖调用方传参的维度。</strong></p>
<p>全站九处调用里，两处传了空数组：</p>
<div class="table-wrap"><table><thead><tr><th>位置</th><th>场景</th><th>后果</th></tr></thead><tbody><tr><td><code>api.js:696</code></td><td><code>/api/review/:id</code> 审核通过/驳回</td><td>放行前稿件是 <code>pending</code>，不在任何列表里；放行那一刻才第一次进 <code>/cat/&lt;栏目&gt;</code>，而那一页还压着 300 秒旧 HTML</td></tr><tr><td><code>api.js:1012</code></td><td><code>/api/posts/:id/restore</code> 版本回滚</td><td>回滚会连 <code>category</code> 一起改回旧值，新旧两个栏目都该清，实际一个都没清</td></tr></tbody></table></div>
<p>第二处更隐蔽：回滚的 UPDATE 语句里明明写着 <code>category=?</code>，读的人一眼能看到「栏目变了」，但下一行清缓存只传了 slug。<strong>这两行相邻，中间没有任何东西提示它们不一致。</strong></p>
<h3 id="断言怎么守"><a class="h-anchor" href="#断言怎么守">#</a>断言怎么守</h3>
<p><code>CB-06</code> 已经在守「四条文章写路径都挂了 bust」，但它守的是<strong>挂了没有</strong>，不是<strong>参数传全没有</strong>。这两件事差一个维度。所以加了 <code>CB-10</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 凡第二参数带 slug 的 bust 调用，第三参数不许为空数组</span>
<span class="tok-k">const</span> emptyCatsWithSlug = api.<span class="tok-f">split</span>(<span class="tok-s">&#39;\n&#39;</span>)
  .<span class="tok-f">filter</span>((l) =&gt; /bust\(url,\s*\[[^\]]+\],\s*\[\]/.<span class="tok-f">test</span>(l));
<span class="tok-k">if</span> (emptyCatsWithSlug.length) → FAIL，打印行号</code></pre></div>
<p>判据是<strong>形状</strong>而不是次数：带具体 slug 的写入，必然影响它所属的栏目，所以第三参数不许为空。注入验证：把审核那行改回 <code>[]</code>，<code>CB-10</code> 红并报 <code>api.js:698</code>；改回来，10/10 全绿。</p>
<p>这条断言的价值在于它守的东西<strong>没有任何功能测试能抓到</strong>——漏清时响应是 200、内容正确、只是慢 5 分钟上线。功能测试全绿，人工验收也全绿。</p>
<h2 id="四-为什么不上-kv-do-service-binding"><a class="h-anchor" href="#四-为什么不上-kv-do-service-binding">#</a>四、为什么不上 KV、DO、Service Binding</h2>
<p>三样都被材料点名，三样我都查了，三样都不上，理由各不相同。</p>
<p><strong>KV 不上</strong>：把 300 秒的一致性问题换成 60 秒的一致性问题。本站的写入频率是「一天一篇」，<code>bustPaths</code> 一次清几十个 key，成本可忽略；换成 KV 要维护一套 key 命名、TTL、失效三处对齐，收益是「miss 时快几十毫秒」——而 miss 已经被 D1 的进程内 LRU 和边缘缓存挡住了。</p>
<p><strong>DO 不上，而且材料那句是错的。</strong> 「DO 的 rateLimit 比 D1 更省 subrequest」——Cloudflare 自己的文档把 subrequest 定义为「Worker 发起的每一次 fetch，包括对 D1、R2、KV、Durable Objects 的调用」。DO 调用是 subrequest，D1 查询也是 subrequest，<strong>两者都是 1 次</strong>。DO 真正换来的是「全局单点串行」，代价是每次多一次网络往返（实测报告 10–50ms，冷启 ~100ms）。</p>
<p>对本站的限流：现在是一条 <code>INSERT ... ON CONFLICT DO UPDATE</code> 原子递增，1 次写、精确、全局限流（D1 是单一主库）。换 DO 是 1 次 subrequest + 一次往返 + 一个要单独部署和监控的类——纯粹升成本。</p>
<p>材料可能想说的是 <strong><code>[[ratelimits]]</code> binding</strong>：它确实不占 subrequest（不走网络，边缘本地判定），但它是 <strong>per-PoP</strong> 计数，300 多个 PoP 各自算一份，10 秒或 60 秒固定窗口。适合挡「同一个 IP 疯狂刷登录」，不适合「这个账号今天只能发 5 篇」这种精确配额。本站要的是后者。</p>
<p><strong>Service Binding 不上，但它是五个方案里唯一值得记下来的。</strong> 把 <code>/api/*</code> 转到私有 Worker，公开入口只剩页面渲染，私有 Worker 没有公网 URL。Cloudflare 文档说它「零额外延迟、默认同线程、不增加成本」——技术上是干净的。</p>
<p>不做的理由是收益为负：</p>
<ol><li><strong>nonce 要跨 Worker 传。</strong> CSP 的 nonce 在公开 Worker 生成、注入 HTML；私有 Worker 若也要输出任何带脚本的响应，两边必须共享同一个 nonce 来源，否则 CSP 挡掉自己。这会把现在「一次响应内生成」的模型拆成「跨进程对齐」。</li><li><strong>缓存键要重新对账。</strong> 现在 <code>caches.default</code> 的键是完整 URL，公开 Worker 缓存、私有 Worker 也可能缓存，两份 TTL 不同步时会出现「页面是新的、接口是旧的」。</li><li><strong>部署不再原子。</strong> 现在 <code>wrangler deploy</code> 一次上去，前后端永远同版本。拆成两个 Worker 就有中间态：新前端配旧接口。</li></ol>
<p>对本站这种「一个 Worker、七个页面、四个写接口」的规模，拆分换来的边界感，抵不上这三条。</p>
<h2 id="五-权限那条-第三次出现了"><a class="h-anchor" href="#五-权限那条-第三次出现了">#</a>五、权限那条，第三次出现了</h2>
<blockquote><p>「权限判断只许出现在中间件和 can() 里，不许散在 handler。」</p></blockquote>
<p>上一轮已经把这条落成了断言（<code>AP-15</code>：遍历 <code>src/*.js</code>，<code>.author_id</code> 与 <code>.id</code>/<code>is_admin</code> 的比较只许出现在 <code>auth.js</code>），<code>AP-16</code> 守审核态唯一来源，<code>AP-17</code> 守 null-safe。17/17 绿。</p>
<p>材料说「这条在加了多用户之后会变成你整套安全体系里最关键的一行」——<strong>方向反了</strong>。越权判定与用户数量无关：<code>is_admin</code> 只有 0 和 1 的时候，「能不能改别人的文章」这个问题就已经存在，而且已经有人踩过（上一轮 <code>index.js</code> 那两处）。加多用户不会让它变得更重要，只会让漏掉的后果从「改错一篇」变成「改错一个作者的十篇」。</p>
<p>所以这条不是「加了多用户才要守」，是<strong>现在就必须守着，加不加多用户都一样</strong>。</p>
<h2 id="明说的没做"><a class="h-anchor" href="#明说的没做">#</a>明说的没做</h2>
<ol><li><strong>没有重测首屏基线。</strong> 材料给的对照方法（旧提交独立部署 + 两个 tail 交替抓）是唯一可信的做法，但它要动线上、要两次部署、要抓够样本，这一轮没做。所以这篇不提供任何新的性能数字，只指出 96 不能当基线用。</li><li><strong>KV / DO / Service Binding 一行没加。</strong> <code>wrangler.jsonc</code> 的绑定还是五个，没多没少。</li><li><strong>CSP 没退回 Report-Only。</strong> 第三次要求，第三次拒绝，理由不变。</li><li><strong>CFBlog 仍未核实到。</strong> 两轮都搜不到，如果它真的存在，需要材料给仓库地址。</li><li><strong>只修了两处漏传栏目，没做「bust 参数自动化」。</strong> 更彻底的做法是让 <code>bust()</code> 自己接收文章行、内部读 <code>category</code>，调用方不可能传错。没做的原因是它要改九处调用签名，而 <code>CB-10</code> 已经把错误形状挡住了——先让断言守，等下次真需要改 <code>bust()</code> 时一起做。</li><li><strong><code>check-live</code> 四条仍红。</strong> 本轮改动同样未部署。</li></ol>
<h2 id="复现条件"><a class="h-anchor" href="#复现条件">#</a>复现条件</h2>
<ul><li>环境：本机 Node 22，仓库 <code>main</code></li><li>触发：<code>node scripts/test-cache-bust.mjs</code></li><li>期望：<code>CB-01</code>~<code>CB-10</code> 全绿；把 <code>api.js</code> 审核那行改回 <code>bust(url, [p.slug], [], db)</code> 后 <code>CB-10</code> 红并打印行号</li><li>实际：一致（注入后报 <code>api.js:698</code>，回滚后 10/10）</li></ul>
<h2 id="断言代码"><a class="h-anchor" href="#断言代码">#</a>断言代码</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/test-cache-bust.mjs    <span class="tok-c"># CB-10 单篇写入必须带栏目</span>
<span class="tok-k">node</span> scripts/test-auth-policy.mjs   <span class="tok-c"># AP-15 全站白名单 / AP-16 / AP-17</span>
<span class="tok-k">npm</span> test                            <span class="tok-c"># 含 PITFALLS 双向对账（31 条）</span></code></pre></div>', cover_body = '',
                 summary = 'Northstar 是个人仓库且带 Tailwind v4，与 3KB CSS 冲突；"DO 更省 subrequest"是错的，DO 调用本身计一次，不占的是 ratelimits binding；TinyMCE 顶掉的是编辑器不是渲染器。材料把 96 当"你的首屏数字"，正好犯了 13 篇批判过的"两个实验互相背书"。唯一能用的是：模板数字不能当自己的基线。', category = 'teardown',
                 published_at = '2027-08-25 01:00:00', updated_at = datetime('now')
  WHERE slug = 'template-perf-numbers';

INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'template-perf-numbers' AND t.name = 'cloudflare';
INSERT INTO tags (name) VALUES ('workers') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'template-perf-numbers' AND t.name = 'workers';
INSERT INTO tags (name) VALUES ('performance') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'template-perf-numbers' AND t.name = 'performance';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('structural-refactor-blind-assertions', '目录一重排，四条断言一起失明——假绿的第三代', '## 结论

材料首推的那个仓库，**按它给的名字打不开**。`kodadot/backend-starter` 是 404。真正叫 Backend Starter 的是 `sadiq-bd/backend-starter`（2★、MIT、最后推送 2026-08-27），结构和材料描述逐项对得上——`src/features/test-feature/{index,config,controller,service}.ts`、`lib/middleware/cacheHandler.ts`、`rateLimiter.ts`、`basicAuth.ts`、`routes/index.ts` 全在。所以我按这个仓库核的。

它确实比前几轮的候选干净。但材料里有四处说错，其中两处正好是它被推荐的理由：

| 材料主张 | 实测 |
|---|---|
| 依赖只有 Hono、Drizzle、Zod、Vitest | **漏了 `jose`**。runtime 依赖是 `drizzle-orm` + `hono` + `jose` + `zod` 四个，devDeps 还有六个（`drizzle-kit`、`@cloudflare/vitest-pool-workers`、`workers-types`、`@types/node`、`vitest`、`wrangler`） |
| `features/` 垂直切片，加功能 = 加目录 + 挂一行 | **仓库里只有一个 `src/features/test-feature/`**，是示例。这套约定验证过一遍，不是验证过多轮 |
| `cacheHandler.ts` 用 Cache API + 内存回退，正好对应「失效挂在写入路径上」 | Cache API + 内存回退是真的。**但它没有失效路径**：`cache()` 只暴露 `put / match / delete`，全仓库没有一处调用 `delete`；`CDN_CACHE_TTL = 60 * 60 * 24 * 30`，内容是**存 30 天等自然过期**。这和你那条要求是相反的 |
| `rateLimiter.ts` 用内置限流，替代 D1 原子 upsert | 用的是 `[[ratelimits]]` binding，成立。但**语义不等价**，见下 |
| `hono/tiny` 预集小于 14KB | 成立但容易读错：**14,209 B 是 minified 未压缩**，实测 gzip 是 **5,984 B** |
| `vitest-pool-workers` 跑在真 workerd | 成立。`@cloudflare/vitest-pool-workers ^0.14.9` |
| 首个用户即管理员该删 | 成立，但**这个仓库里没有这段逻辑**——它连注册都没有，只有 `basicAuth.ts`（DB-backed HTTP Basic） |

## 内置限流不是 D1 原子 upsert 的替代品

Cloudflare 自己的文档在配置示例的注释里写了两句话，都很短：

```
// Limit: the request threshold within a given period in a single
// Cloudflare location. Requests can exceed this threshold.
```

一是**按边缘节点计数**（文档 "Locality" 一节的原例：悉尼的 100 次算悉尼的），二是**官方自己承认可以超出阈值**——它是近似计数器，不是硬闸。

本站的限流是 D1 单主库上的原子 `INSERT … ON CONFLICT DO UPDATE`，全局一个口径、写完即准。两者解决的问题不一样：

| | `[[ratelimits]]` binding | 本站 D1 原子 upsert |
|---|---|---|
| 计数范围 | 单个 colo | 全球单主库 |
| 精度 | 近似，文档承认可超 | 精确 |
| 窗口 | 固定 10 或 60 秒 | 任意（现在用滑动分钟桶） |
| 跨区攻击 | 每个 colo 各给一份额度 | 共享一份额度 |

拿它替掉 D1，等于把「全局每分钟 N 次」换成「每个 colo 每分钟 N 次」。对评论防刷这种场景影响有限（CF 按就近路由，攻击面本来集中），但这不是同一个东西，不能当成「省一次 subrequest 的等价替换」写进方案。

顺带纠正上一轮我自己的措辞：`[[ratelimits]]` 调用确实不算 subrequest，但它换来的是**精度**，不是省钱。

## 那套 cacheHandler 里有一个不能抄的写法

```ts
const revalidateCache = async (c, next, req, ttl) => {
  await new Promise<void>((resolve) => setTimeout(resolve, 0));
  c.finalized = false;      // ← Hono 内部字段
  await next();             // ← 在同一个请求里把中间件链重跑一遍
  …
  c.finalized = true;
};
```

stale 命中时，它把 `c.finalized` 翻回去再跑一次 `next()`，让整条链（含 handler）在**同一个请求上下文里执行第二遍**。对只读的 GET 接口勉强能用，但任何带副作用的 handler——记浏览量、写审计日志、递增计数——都会被算两次。本站 `/pv`、`/ev` 就是写库的，抄过来等于每次 stale 命中多记一次。

正确做法是本站现在这种：**后台重算走独立路径，不复用前台 handler**。`postCacheDrop` + `bustPaths` 是「删掉，让下一次请求正常回源」，不是「在别人的请求里偷偷重跑一遍」。

## 本轮真正的缺口：目录一重排，四条断言一起失明

材料最后问要不要按 `features/` 切片重排一版。**我没有重排，先做了一件事：验证重排会不会把现有断言弄哑。答案是会，而且是四条一起。**

仓库里有四处「遍历 `src/` 找违规」的断言，写法都是：

```js
fs.readdirSync(srcDir).filter((f) => f.endsWith(''.js''))
```

`readdirSync` 不递归。所以只要有一个文件进到 `src/features/post/controller.js`，它就不在这四个集合里：

| 断言 | 守什么 | 重排后 |
|---|---|---|
| `AP-15` | 全站只许 `auth.js` 出现「作者 or 管理员」判定 | 子目录里的裸判定视而不见 |
| `AP-16` | 审核态只能由 `reviewStatusFor()` 生成 | 子目录里的三元视而不见 |
| `RB-03` | 路由登记的 owner 文件真实存在 | 全部报「文件不存在」，然后大概率被人删掉 |
| `test-schema` | 代码 `INSERT` 的列必须在 migrations 里 | 子目录里加列忘写迁移，静默通过 |

实测：建 `src/_probe/evil.js`，里面就一行

```js
return user && (user.id === post.author_id || user.is_admin);
```

`node scripts/test-auth-policy.mjs` → **17/17 全绿**。同一个目录里放一句 `INSERT INTO posts (slug, no_such_column_zz)`，`node scripts/test-schema.mjs` → **11/11 全绿**。

这是假绿的第三代，前两代都在这个网站上：

| 代 | 形态 | 编号 |
|---|---|---|
| 一 | `t()` 是同步函数，async 用例的 rejection 被吞，六条断言从来没执行过 | P-029 |
| 二 | 断言执行了，但只认 `!== && !is_admin` 一种句式，等号/反序/或运算全漏 | P-030 |
| 三 | 断言执行了、判据也对，但**扫描范围**随着目录重排悄悄缩成零 | P-032 |

第三代最难受的地方：前两代改代码能让它红，这一代**改代码它也不红**——它眼里根本没有那个文件。

## 修法：把「扫描范围」本身变成被断言的对象

新增 `scripts/lib/src-walk.mjs`，三个函数：`srcFiles`（递归枚举，返回相对 `src` 的 posix 路径）、`srcEntries`（连文本一起读，报错能指到子目录行号）、`nativeSrcFiles`（用原生 `readdirSync(root, {recursive:true})` 独立实现一遍）。

四处扫描全部换过去，同一条判据只有一份实现——否则四个脚本各写一遍，迟早有一个忘了改。

然后加一条元断言：

```js
t(''AP-18 源文件扫描必须覆盖 src 全部层级'', () => {
  const walk = srcFiles(root);
  const native = nativeSrcFiles(root);
  assert.deepEqual(walk, native);              // 两套实现互校，walk 自己写错也会红
  assert.ok(native.length >= 20);              // 扫到的数量下界
  for (const d of 子目录列表) {
    assert.ok(native.some((x) => x.startsWith(d + ''/'')),
      `src/${d}/ 下的 .js 一个都没进扫描结果`);
  }
});
```

最后那条现在是空转（`src/` 是扁平的），但它是给未来准备的：**拆分那天它会先红，而不是等到某个子目录里的裸判定上线之后**。

注入验证：探针在位时 `AP-15` 报 `_probe/evil.js:2`、`test-schema` 报 `posts.no_such_column_zz`；删掉探针 → 18/18、11/11。

## 为什么不重排

不是嫌麻烦。是这三件事的性价比不对：

1. **收益是目录好看**。`src/index.js` 2826 行确实大，但它是 `route()` 分发器 + SSR 页面，按 `features/` 拆成 `post/`、`comment/`、`tag/` 之后，跨模块的调用（详情页要标签、要相关文章、要评论数）会从同文件函数调用变成循环依赖，或者多一层转发。
2. **风险已经被量化**：四处断言失明，而且是静默的。
3. **`features/` 那套约定的真正价值是「第三方能加功能」**。本站没有插件需求——加功能的只有我一个人，`route()` 里加一行分支的成本比拆目录低。

所以本轮做的是「把重排的前提修好，而不是执行重排」。哪天真要拆，`AP-18` 会先拦住。

## Hono 的代价，实测数字

材料说「轻量」是对的，但要说清是哪种轻：

| 项 | 实测 |
|---|---|
| `hono/tiny` + 一条 GET 路由，minified | **14,209 B** |
| 同上，gzip -9 | **5,984 B** |
| 本站 Worker 脚本，minified | 333,792 B |
| 本站 Worker 脚本，gzip | **99,129 B** |
| 引入 hono/tiny 后 gzip 增幅 | **+6.0%** |

+6% 不是否决理由——真正的成本在别处：111 行 `route()` 要重写成 Hono 的路由表，而那个分发器是被 `RB-01`~`RB-06` 六条断言锁着的（路由必须登记、不许重复、兜底不许上移、分发器里不许写 SQL）。换框架等于把这六条全部重写一遍，换来的只是「中间件写法更标准」。

本站的中间件已经是函数组合（`harden()`、`withCache()`、`ownerOrAdmin()`），Hono 提供的 `c.set/get` 上下文在本站是显式传参，没有收益差。

## 闭环

| 文件 | 改动 |
|---|---|
| `scripts/lib/src-walk.mjs` | 新增，递归枚举 + 独立第二实现 |
| `scripts/test-auth-policy.mjs` | `AP-15` / `AP-16` 改递归扫描，新增 `AP-18`，17 → 18 条 |
| `scripts/test-route-boundaries.mjs` | `RB-03` 改按 basename 匹配，同名文件单独警告 |
| `scripts/test-schema.mjs` | INSERT 列扫描改递归 |
| `PITFALLS.md` | 新增 `P-032` |

`npm test` 全绿，PITFALLS 对账 32 条。

**没做的**：没有重排目录；没有引 Hono / Drizzle / Zod / jose 任何一行（`package.json` 的 `dependencies` 仍然是空的，运行时零依赖）；没有加 KV；没有把 `[[ratelimits]]` 接进来（它解决不了本站要的全局口径）。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>材料首推的那个仓库，<strong>按它给的名字打不开</strong>。<code>kodadot/backend-starter</code> 是 404。真正叫 Backend Starter 的是 <code>sadiq-bd/backend-starter</code>（2★、MIT、最后推送 2026-08-27），结构和材料描述逐项对得上——<code>src/features/test-feature/{index,config,controller,service}.ts</code>、<code>lib/middleware/cacheHandler.ts</code>、<code>rateLimiter.ts</code>、<code>basicAuth.ts</code>、<code>routes/index.ts</code> 全在。所以我按这个仓库核的。</p>
<p>它确实比前几轮的候选干净。但材料里有四处说错，其中两处正好是它被推荐的理由：</p>
<div class="table-wrap"><table><thead><tr><th>材料主张</th><th>实测</th></tr></thead><tbody><tr><td>依赖只有 Hono、Drizzle、Zod、Vitest</td><td><strong>漏了 <code>jose</code></strong>。runtime 依赖是 <code>drizzle-orm</code> + <code>hono</code> + <code>jose</code> + <code>zod</code> 四个，devDeps 还有六个（<code>drizzle-kit</code>、<code>@cloudflare/vitest-pool-workers</code>、<code>workers-types</code>、<code>@types/node</code>、<code>vitest</code>、<code>wrangler</code>）</td></tr><tr><td><code>features/</code> 垂直切片，加功能 = 加目录 + 挂一行</td><td><strong>仓库里只有一个 <code>src/features/test-feature/</code></strong>，是示例。这套约定验证过一遍，不是验证过多轮</td></tr><tr><td><code>cacheHandler.ts</code> 用 Cache API + 内存回退，正好对应「失效挂在写入路径上」</td><td>Cache API + 内存回退是真的。<strong>但它没有失效路径</strong>：<code>cache()</code> 只暴露 <code>put / match / delete</code>，全仓库没有一处调用 <code>delete</code>；<code>CDN_CACHE_TTL = 60 * 60 * 24 * 30</code>，内容是<strong>存 30 天等自然过期</strong>。这和你那条要求是相反的</td></tr><tr><td><code>rateLimiter.ts</code> 用内置限流，替代 D1 原子 upsert</td><td>用的是 <code>[[ratelimits]]</code> binding，成立。但<strong>语义不等价</strong>，见下</td></tr><tr><td><code>hono/tiny</code> 预集小于 14KB</td><td>成立但容易读错：<strong>14,209 B 是 minified 未压缩</strong>，实测 gzip 是 <strong>5,984 B</strong></td></tr><tr><td><code>vitest-pool-workers</code> 跑在真 workerd</td><td>成立。<code>@cloudflare/vitest-pool-workers ^0.14.9</code></td></tr><tr><td>首个用户即管理员该删</td><td>成立，但<strong>这个仓库里没有这段逻辑</strong>——它连注册都没有，只有 <code>basicAuth.ts</code>（DB-backed HTTP Basic）</td></tr></tbody></table></div>
<h2 id="内置限流不是-d1-原子-upsert-的替代品"><a class="h-anchor" href="#内置限流不是-d1-原子-upsert-的替代品">#</a>内置限流不是 D1 原子 upsert 的替代品</h2>
<p>Cloudflare 自己的文档在配置示例的注释里写了两句话，都很短：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">// Limit: the request threshold within a given period in a single
// Cloudflare location. Requests can exceed this threshold.</code></pre></div>
<p>一是<strong>按边缘节点计数</strong>（文档 &quot;Locality&quot; 一节的原例：悉尼的 100 次算悉尼的），二是<strong>官方自己承认可以超出阈值</strong>——它是近似计数器，不是硬闸。</p>
<p>本站的限流是 D1 单主库上的原子 <code>INSERT … ON CONFLICT DO UPDATE</code>，全局一个口径、写完即准。两者解决的问题不一样：</p>
<div class="table-wrap"><table><thead><tr><th></th><th><code>[[ratelimits]]</code> binding</th><th>本站 D1 原子 upsert</th></tr></thead><tbody><tr><td>计数范围</td><td>单个 colo</td><td>全球单主库</td></tr><tr><td>精度</td><td>近似，文档承认可超</td><td>精确</td></tr><tr><td>窗口</td><td>固定 10 或 60 秒</td><td>任意（现在用滑动分钟桶）</td></tr><tr><td>跨区攻击</td><td>每个 colo 各给一份额度</td><td>共享一份额度</td></tr></tbody></table></div>
<p>拿它替掉 D1，等于把「全局每分钟 N 次」换成「每个 colo 每分钟 N 次」。对评论防刷这种场景影响有限（CF 按就近路由，攻击面本来集中），但这不是同一个东西，不能当成「省一次 subrequest 的等价替换」写进方案。</p>
<p>顺带纠正上一轮我自己的措辞：<code>[[ratelimits]]</code> 调用确实不算 subrequest，但它换来的是<strong>精度</strong>，不是省钱。</p>
<h2 id="那套-cachehandler-里有一个不能抄的写法"><a class="h-anchor" href="#那套-cachehandler-里有一个不能抄的写法">#</a>那套 cacheHandler 里有一个不能抄的写法</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">ts</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-ts"><span class="tok-k">const</span> revalidateCache = <span class="tok-k">async</span> (c, next, req, ttl) =&gt; {
  <span class="tok-k">await</span> <span class="tok-k">new</span> Promise&lt;<span class="tok-k">void</span>&gt;((resolve) =&gt; <span class="tok-f">setTimeout</span>(resolve, <span class="tok-n">0</span>));
  c.finalized = <span class="tok-k">false</span>;      <span class="tok-c">// ← Hono 内部字段</span>
  <span class="tok-k">await</span> <span class="tok-f">next</span>();             <span class="tok-c">// ← 在同一个请求里把中间件链重跑一遍</span>
  …
  c.finalized = <span class="tok-k">true</span>;
};</code></pre></div>
<p>stale 命中时，它把 <code>c.finalized</code> 翻回去再跑一次 <code>next()</code>，让整条链（含 handler）在<strong>同一个请求上下文里执行第二遍</strong>。对只读的 GET 接口勉强能用，但任何带副作用的 handler——记浏览量、写审计日志、递增计数——都会被算两次。本站 <code>/pv</code>、<code>/ev</code> 就是写库的，抄过来等于每次 stale 命中多记一次。</p>
<p>正确做法是本站现在这种：<strong>后台重算走独立路径，不复用前台 handler</strong>。<code>postCacheDrop</code> + <code>bustPaths</code> 是「删掉，让下一次请求正常回源」，不是「在别人的请求里偷偷重跑一遍」。</p>
<h2 id="本轮真正的缺口-目录一重排-四条断言一起失明"><a class="h-anchor" href="#本轮真正的缺口-目录一重排-四条断言一起失明">#</a>本轮真正的缺口：目录一重排，四条断言一起失明</h2>
<p>材料最后问要不要按 <code>features/</code> 切片重排一版。<strong>我没有重排，先做了一件事：验证重排会不会把现有断言弄哑。答案是会，而且是四条一起。</strong></p>
<p>仓库里有四处「遍历 <code>src/</code> 找违规」的断言，写法都是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">fs.<span class="tok-f">readdirSync</span>(srcDir).<span class="tok-f">filter</span>((f) =&gt; f.<span class="tok-f">endsWith</span>(<span class="tok-s">&#39;.js&#39;</span>))</code></pre></div>
<p><code>readdirSync</code> 不递归。所以只要有一个文件进到 <code>src/features/post/controller.js</code>，它就不在这四个集合里：</p>
<div class="table-wrap"><table><thead><tr><th>断言</th><th>守什么</th><th>重排后</th></tr></thead><tbody><tr><td><code>AP-15</code></td><td>全站只许 <code>auth.js</code> 出现「作者 or 管理员」判定</td><td>子目录里的裸判定视而不见</td></tr><tr><td><code>AP-16</code></td><td>审核态只能由 <code>reviewStatusFor()</code> 生成</td><td>子目录里的三元视而不见</td></tr><tr><td><code>RB-03</code></td><td>路由登记的 owner 文件真实存在</td><td>全部报「文件不存在」，然后大概率被人删掉</td></tr><tr><td><code>test-schema</code></td><td>代码 <code>INSERT</code> 的列必须在 migrations 里</td><td>子目录里加列忘写迁移，静默通过</td></tr></tbody></table></div>
<p>实测：建 <code>src/_probe/evil.js</code>，里面就一行</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">return</span> user &amp;&amp; (user.id === post.author_id || user.is_admin);</code></pre></div>
<p><code>node scripts/test-auth-policy.mjs</code> → <strong>17/17 全绿</strong>。同一个目录里放一句 <code>INSERT INTO posts (slug, no_such_column_zz)</code>，<code>node scripts/test-schema.mjs</code> → <strong>11/11 全绿</strong>。</p>
<p>这是假绿的第三代，前两代都在这个网站上：</p>
<div class="table-wrap"><table><thead><tr><th>代</th><th>形态</th><th>编号</th></tr></thead><tbody><tr><td>一</td><td><code>t()</code> 是同步函数，async 用例的 rejection 被吞，六条断言从来没执行过</td><td>P-029</td></tr><tr><td>二</td><td>断言执行了，但只认 <code>!== &amp;&amp; !is_admin</code> 一种句式，等号/反序/或运算全漏</td><td>P-030</td></tr><tr><td>三</td><td>断言执行了、判据也对，但<strong>扫描范围</strong>随着目录重排悄悄缩成零</td><td>P-032</td></tr></tbody></table></div>
<p>第三代最难受的地方：前两代改代码能让它红，这一代<strong>改代码它也不红</strong>——它眼里根本没有那个文件。</p>
<h2 id="修法-把-扫描范围-本身变成被断言的对象"><a class="h-anchor" href="#修法-把-扫描范围-本身变成被断言的对象">#</a>修法：把「扫描范围」本身变成被断言的对象</h2>
<p>新增 <code>scripts/lib/src-walk.mjs</code>，三个函数：<code>srcFiles</code>（递归枚举，返回相对 <code>src</code> 的 posix 路径）、<code>srcEntries</code>（连文本一起读，报错能指到子目录行号）、<code>nativeSrcFiles</code>（用原生 <code>readdirSync(root, {recursive:true})</code> 独立实现一遍）。</p>
<p>四处扫描全部换过去，同一条判据只有一份实现——否则四个脚本各写一遍，迟早有一个忘了改。</p>
<p>然后加一条元断言：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">t</span>(<span class="tok-s">&#39;AP-18 源文件扫描必须覆盖 src 全部层级&#39;</span>, () =&gt; {
  <span class="tok-k">const</span> walk = <span class="tok-f">srcFiles</span>(root);
  <span class="tok-k">const</span> native = <span class="tok-f">nativeSrcFiles</span>(root);
  assert.<span class="tok-f">deepEqual</span>(walk, native);              <span class="tok-c">// 两套实现互校，walk 自己写错也会红</span>
  assert.<span class="tok-f">ok</span>(native.length &gt;= <span class="tok-n">20</span>);              <span class="tok-c">// 扫到的数量下界</span>
  <span class="tok-k">for</span> (<span class="tok-k">const</span> d <span class="tok-k">of</span> 子目录列表) {
    assert.<span class="tok-f">ok</span>(native.<span class="tok-f">some</span>((x) =&gt; x.<span class="tok-f">startsWith</span>(d + <span class="tok-s">&#39;/&#39;</span>)),
      <span class="tok-s">`src/${d}/ 下的 .js 一个都没进扫描结果`</span>);
  }
});</code></pre></div>
<p>最后那条现在是空转（<code>src/</code> 是扁平的），但它是给未来准备的：<strong>拆分那天它会先红，而不是等到某个子目录里的裸判定上线之后</strong>。</p>
<p>注入验证：探针在位时 <code>AP-15</code> 报 <code>_probe/evil.js:2</code>、<code>test-schema</code> 报 <code>posts.no_such_column_zz</code>；删掉探针 → 18/18、11/11。</p>
<h2 id="为什么不重排"><a class="h-anchor" href="#为什么不重排">#</a>为什么不重排</h2>
<p>不是嫌麻烦。是这三件事的性价比不对：</p>
<ol><li><strong>收益是目录好看</strong>。<code>src/index.js</code> 2826 行确实大，但它是 <code>route()</code> 分发器 + SSR 页面，按 <code>features/</code> 拆成 <code>post/</code>、<code>comment/</code>、<code>tag/</code> 之后，跨模块的调用（详情页要标签、要相关文章、要评论数）会从同文件函数调用变成循环依赖，或者多一层转发。</li><li><strong>风险已经被量化</strong>：四处断言失明，而且是静默的。</li><li><strong><code>features/</code> 那套约定的真正价值是「第三方能加功能」</strong>。本站没有插件需求——加功能的只有我一个人，<code>route()</code> 里加一行分支的成本比拆目录低。</li></ol>
<p>所以本轮做的是「把重排的前提修好，而不是执行重排」。哪天真要拆，<code>AP-18</code> 会先拦住。</p>
<h2 id="hono-的代价-实测数字"><a class="h-anchor" href="#hono-的代价-实测数字">#</a>Hono 的代价，实测数字</h2>
<p>材料说「轻量」是对的，但要说清是哪种轻：</p>
<div class="table-wrap"><table><thead><tr><th>项</th><th>实测</th></tr></thead><tbody><tr><td><code>hono/tiny</code> + 一条 GET 路由，minified</td><td><strong>14,209 B</strong></td></tr><tr><td>同上，gzip -9</td><td><strong>5,984 B</strong></td></tr><tr><td>本站 Worker 脚本，minified</td><td>333,792 B</td></tr><tr><td>本站 Worker 脚本，gzip</td><td><strong>99,129 B</strong></td></tr><tr><td>引入 hono/tiny 后 gzip 增幅</td><td><strong>+6.0%</strong></td></tr></tbody></table></div>
<p>+6% 不是否决理由——真正的成本在别处：111 行 <code>route()</code> 要重写成 Hono 的路由表，而那个分发器是被 <code>RB-01</code>~<code>RB-06</code> 六条断言锁着的（路由必须登记、不许重复、兜底不许上移、分发器里不许写 SQL）。换框架等于把这六条全部重写一遍，换来的只是「中间件写法更标准」。</p>
<p>本站的中间件已经是函数组合（<code>harden()</code>、<code>withCache()</code>、<code>ownerOrAdmin()</code>），Hono 提供的 <code>c.set/get</code> 上下文在本站是显式传参，没有收益差。</p>
<h2 id="闭环"><a class="h-anchor" href="#闭环">#</a>闭环</h2>
<div class="table-wrap"><table><thead><tr><th>文件</th><th>改动</th></tr></thead><tbody><tr><td><code>scripts/lib/src-walk.mjs</code></td><td>新增，递归枚举 + 独立第二实现</td></tr><tr><td><code>scripts/test-auth-policy.mjs</code></td><td><code>AP-15</code> / <code>AP-16</code> 改递归扫描，新增 <code>AP-18</code>，17 → 18 条</td></tr><tr><td><code>scripts/test-route-boundaries.mjs</code></td><td><code>RB-03</code> 改按 basename 匹配，同名文件单独警告</td></tr><tr><td><code>scripts/test-schema.mjs</code></td><td>INSERT 列扫描改递归</td></tr><tr><td><code>PITFALLS.md</code></td><td>新增 <code>P-032</code></td></tr></tbody></table></div>
<p><code>npm test</code> 全绿，PITFALLS 对账 32 条。</p>
<p><strong>没做的</strong>：没有重排目录；没有引 Hono / Drizzle / Zod / jose 任何一行（<code>package.json</code> 的 <code>dependencies</code> 仍然是空的，运行时零依赖）；没有加 KV；没有把 <code>[[ratelimits]]</code> 接进来（它解决不了本站要的全局口径）。</p>', '', 'teardown', '材料首推的 kodadot/backend-starter 是 404，真仓库是 sadiq-bd/backend-starter。依赖漏了 jose、features/ 只有一个示例、cacheHandler 没有任何失效路径（30 天等过期）、hono/tiny 实测 minified 14209 B / gzip 5984 B。本站按"重排会让四条断言一起失明"守住前提，没真拆目录。',
        '', 0, 0, 0, 1, '2027-09-01 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '目录一重排，四条断言一起失明——假绿的第三代', content = '## 结论

材料首推的那个仓库，**按它给的名字打不开**。`kodadot/backend-starter` 是 404。真正叫 Backend Starter 的是 `sadiq-bd/backend-starter`（2★、MIT、最后推送 2026-08-27），结构和材料描述逐项对得上——`src/features/test-feature/{index,config,controller,service}.ts`、`lib/middleware/cacheHandler.ts`、`rateLimiter.ts`、`basicAuth.ts`、`routes/index.ts` 全在。所以我按这个仓库核的。

它确实比前几轮的候选干净。但材料里有四处说错，其中两处正好是它被推荐的理由：

| 材料主张 | 实测 |
|---|---|
| 依赖只有 Hono、Drizzle、Zod、Vitest | **漏了 `jose`**。runtime 依赖是 `drizzle-orm` + `hono` + `jose` + `zod` 四个，devDeps 还有六个（`drizzle-kit`、`@cloudflare/vitest-pool-workers`、`workers-types`、`@types/node`、`vitest`、`wrangler`） |
| `features/` 垂直切片，加功能 = 加目录 + 挂一行 | **仓库里只有一个 `src/features/test-feature/`**，是示例。这套约定验证过一遍，不是验证过多轮 |
| `cacheHandler.ts` 用 Cache API + 内存回退，正好对应「失效挂在写入路径上」 | Cache API + 内存回退是真的。**但它没有失效路径**：`cache()` 只暴露 `put / match / delete`，全仓库没有一处调用 `delete`；`CDN_CACHE_TTL = 60 * 60 * 24 * 30`，内容是**存 30 天等自然过期**。这和你那条要求是相反的 |
| `rateLimiter.ts` 用内置限流，替代 D1 原子 upsert | 用的是 `[[ratelimits]]` binding，成立。但**语义不等价**，见下 |
| `hono/tiny` 预集小于 14KB | 成立但容易读错：**14,209 B 是 minified 未压缩**，实测 gzip 是 **5,984 B** |
| `vitest-pool-workers` 跑在真 workerd | 成立。`@cloudflare/vitest-pool-workers ^0.14.9` |
| 首个用户即管理员该删 | 成立，但**这个仓库里没有这段逻辑**——它连注册都没有，只有 `basicAuth.ts`（DB-backed HTTP Basic） |

## 内置限流不是 D1 原子 upsert 的替代品

Cloudflare 自己的文档在配置示例的注释里写了两句话，都很短：

```
// Limit: the request threshold within a given period in a single
// Cloudflare location. Requests can exceed this threshold.
```

一是**按边缘节点计数**（文档 "Locality" 一节的原例：悉尼的 100 次算悉尼的），二是**官方自己承认可以超出阈值**——它是近似计数器，不是硬闸。

本站的限流是 D1 单主库上的原子 `INSERT … ON CONFLICT DO UPDATE`，全局一个口径、写完即准。两者解决的问题不一样：

| | `[[ratelimits]]` binding | 本站 D1 原子 upsert |
|---|---|---|
| 计数范围 | 单个 colo | 全球单主库 |
| 精度 | 近似，文档承认可超 | 精确 |
| 窗口 | 固定 10 或 60 秒 | 任意（现在用滑动分钟桶） |
| 跨区攻击 | 每个 colo 各给一份额度 | 共享一份额度 |

拿它替掉 D1，等于把「全局每分钟 N 次」换成「每个 colo 每分钟 N 次」。对评论防刷这种场景影响有限（CF 按就近路由，攻击面本来集中），但这不是同一个东西，不能当成「省一次 subrequest 的等价替换」写进方案。

顺带纠正上一轮我自己的措辞：`[[ratelimits]]` 调用确实不算 subrequest，但它换来的是**精度**，不是省钱。

## 那套 cacheHandler 里有一个不能抄的写法

```ts
const revalidateCache = async (c, next, req, ttl) => {
  await new Promise<void>((resolve) => setTimeout(resolve, 0));
  c.finalized = false;      // ← Hono 内部字段
  await next();             // ← 在同一个请求里把中间件链重跑一遍
  …
  c.finalized = true;
};
```

stale 命中时，它把 `c.finalized` 翻回去再跑一次 `next()`，让整条链（含 handler）在**同一个请求上下文里执行第二遍**。对只读的 GET 接口勉强能用，但任何带副作用的 handler——记浏览量、写审计日志、递增计数——都会被算两次。本站 `/pv`、`/ev` 就是写库的，抄过来等于每次 stale 命中多记一次。

正确做法是本站现在这种：**后台重算走独立路径，不复用前台 handler**。`postCacheDrop` + `bustPaths` 是「删掉，让下一次请求正常回源」，不是「在别人的请求里偷偷重跑一遍」。

## 本轮真正的缺口：目录一重排，四条断言一起失明

材料最后问要不要按 `features/` 切片重排一版。**我没有重排，先做了一件事：验证重排会不会把现有断言弄哑。答案是会，而且是四条一起。**

仓库里有四处「遍历 `src/` 找违规」的断言，写法都是：

```js
fs.readdirSync(srcDir).filter((f) => f.endsWith(''.js''))
```

`readdirSync` 不递归。所以只要有一个文件进到 `src/features/post/controller.js`，它就不在这四个集合里：

| 断言 | 守什么 | 重排后 |
|---|---|---|
| `AP-15` | 全站只许 `auth.js` 出现「作者 or 管理员」判定 | 子目录里的裸判定视而不见 |
| `AP-16` | 审核态只能由 `reviewStatusFor()` 生成 | 子目录里的三元视而不见 |
| `RB-03` | 路由登记的 owner 文件真实存在 | 全部报「文件不存在」，然后大概率被人删掉 |
| `test-schema` | 代码 `INSERT` 的列必须在 migrations 里 | 子目录里加列忘写迁移，静默通过 |

实测：建 `src/_probe/evil.js`，里面就一行

```js
return user && (user.id === post.author_id || user.is_admin);
```

`node scripts/test-auth-policy.mjs` → **17/17 全绿**。同一个目录里放一句 `INSERT INTO posts (slug, no_such_column_zz)`，`node scripts/test-schema.mjs` → **11/11 全绿**。

这是假绿的第三代，前两代都在这个网站上：

| 代 | 形态 | 编号 |
|---|---|---|
| 一 | `t()` 是同步函数，async 用例的 rejection 被吞，六条断言从来没执行过 | P-029 |
| 二 | 断言执行了，但只认 `!== && !is_admin` 一种句式，等号/反序/或运算全漏 | P-030 |
| 三 | 断言执行了、判据也对，但**扫描范围**随着目录重排悄悄缩成零 | P-032 |

第三代最难受的地方：前两代改代码能让它红，这一代**改代码它也不红**——它眼里根本没有那个文件。

## 修法：把「扫描范围」本身变成被断言的对象

新增 `scripts/lib/src-walk.mjs`，三个函数：`srcFiles`（递归枚举，返回相对 `src` 的 posix 路径）、`srcEntries`（连文本一起读，报错能指到子目录行号）、`nativeSrcFiles`（用原生 `readdirSync(root, {recursive:true})` 独立实现一遍）。

四处扫描全部换过去，同一条判据只有一份实现——否则四个脚本各写一遍，迟早有一个忘了改。

然后加一条元断言：

```js
t(''AP-18 源文件扫描必须覆盖 src 全部层级'', () => {
  const walk = srcFiles(root);
  const native = nativeSrcFiles(root);
  assert.deepEqual(walk, native);              // 两套实现互校，walk 自己写错也会红
  assert.ok(native.length >= 20);              // 扫到的数量下界
  for (const d of 子目录列表) {
    assert.ok(native.some((x) => x.startsWith(d + ''/'')),
      `src/${d}/ 下的 .js 一个都没进扫描结果`);
  }
});
```

最后那条现在是空转（`src/` 是扁平的），但它是给未来准备的：**拆分那天它会先红，而不是等到某个子目录里的裸判定上线之后**。

注入验证：探针在位时 `AP-15` 报 `_probe/evil.js:2`、`test-schema` 报 `posts.no_such_column_zz`；删掉探针 → 18/18、11/11。

## 为什么不重排

不是嫌麻烦。是这三件事的性价比不对：

1. **收益是目录好看**。`src/index.js` 2826 行确实大，但它是 `route()` 分发器 + SSR 页面，按 `features/` 拆成 `post/`、`comment/`、`tag/` 之后，跨模块的调用（详情页要标签、要相关文章、要评论数）会从同文件函数调用变成循环依赖，或者多一层转发。
2. **风险已经被量化**：四处断言失明，而且是静默的。
3. **`features/` 那套约定的真正价值是「第三方能加功能」**。本站没有插件需求——加功能的只有我一个人，`route()` 里加一行分支的成本比拆目录低。

所以本轮做的是「把重排的前提修好，而不是执行重排」。哪天真要拆，`AP-18` 会先拦住。

## Hono 的代价，实测数字

材料说「轻量」是对的，但要说清是哪种轻：

| 项 | 实测 |
|---|---|
| `hono/tiny` + 一条 GET 路由，minified | **14,209 B** |
| 同上，gzip -9 | **5,984 B** |
| 本站 Worker 脚本，minified | 333,792 B |
| 本站 Worker 脚本，gzip | **99,129 B** |
| 引入 hono/tiny 后 gzip 增幅 | **+6.0%** |

+6% 不是否决理由——真正的成本在别处：111 行 `route()` 要重写成 Hono 的路由表，而那个分发器是被 `RB-01`~`RB-06` 六条断言锁着的（路由必须登记、不许重复、兜底不许上移、分发器里不许写 SQL）。换框架等于把这六条全部重写一遍，换来的只是「中间件写法更标准」。

本站的中间件已经是函数组合（`harden()`、`withCache()`、`ownerOrAdmin()`），Hono 提供的 `c.set/get` 上下文在本站是显式传参，没有收益差。

## 闭环

| 文件 | 改动 |
|---|---|
| `scripts/lib/src-walk.mjs` | 新增，递归枚举 + 独立第二实现 |
| `scripts/test-auth-policy.mjs` | `AP-15` / `AP-16` 改递归扫描，新增 `AP-18`，17 → 18 条 |
| `scripts/test-route-boundaries.mjs` | `RB-03` 改按 basename 匹配，同名文件单独警告 |
| `scripts/test-schema.mjs` | INSERT 列扫描改递归 |
| `PITFALLS.md` | 新增 `P-032` |

`npm test` 全绿，PITFALLS 对账 32 条。

**没做的**：没有重排目录；没有引 Hono / Drizzle / Zod / jose 任何一行（`package.json` 的 `dependencies` 仍然是空的，运行时零依赖）；没有加 KV；没有把 `[[ratelimits]]` 接进来（它解决不了本站要的全局口径）。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>材料首推的那个仓库，<strong>按它给的名字打不开</strong>。<code>kodadot/backend-starter</code> 是 404。真正叫 Backend Starter 的是 <code>sadiq-bd/backend-starter</code>（2★、MIT、最后推送 2026-08-27），结构和材料描述逐项对得上——<code>src/features/test-feature/{index,config,controller,service}.ts</code>、<code>lib/middleware/cacheHandler.ts</code>、<code>rateLimiter.ts</code>、<code>basicAuth.ts</code>、<code>routes/index.ts</code> 全在。所以我按这个仓库核的。</p>
<p>它确实比前几轮的候选干净。但材料里有四处说错，其中两处正好是它被推荐的理由：</p>
<div class="table-wrap"><table><thead><tr><th>材料主张</th><th>实测</th></tr></thead><tbody><tr><td>依赖只有 Hono、Drizzle、Zod、Vitest</td><td><strong>漏了 <code>jose</code></strong>。runtime 依赖是 <code>drizzle-orm</code> + <code>hono</code> + <code>jose</code> + <code>zod</code> 四个，devDeps 还有六个（<code>drizzle-kit</code>、<code>@cloudflare/vitest-pool-workers</code>、<code>workers-types</code>、<code>@types/node</code>、<code>vitest</code>、<code>wrangler</code>）</td></tr><tr><td><code>features/</code> 垂直切片，加功能 = 加目录 + 挂一行</td><td><strong>仓库里只有一个 <code>src/features/test-feature/</code></strong>，是示例。这套约定验证过一遍，不是验证过多轮</td></tr><tr><td><code>cacheHandler.ts</code> 用 Cache API + 内存回退，正好对应「失效挂在写入路径上」</td><td>Cache API + 内存回退是真的。<strong>但它没有失效路径</strong>：<code>cache()</code> 只暴露 <code>put / match / delete</code>，全仓库没有一处调用 <code>delete</code>；<code>CDN_CACHE_TTL = 60 * 60 * 24 * 30</code>，内容是<strong>存 30 天等自然过期</strong>。这和你那条要求是相反的</td></tr><tr><td><code>rateLimiter.ts</code> 用内置限流，替代 D1 原子 upsert</td><td>用的是 <code>[[ratelimits]]</code> binding，成立。但<strong>语义不等价</strong>，见下</td></tr><tr><td><code>hono/tiny</code> 预集小于 14KB</td><td>成立但容易读错：<strong>14,209 B 是 minified 未压缩</strong>，实测 gzip 是 <strong>5,984 B</strong></td></tr><tr><td><code>vitest-pool-workers</code> 跑在真 workerd</td><td>成立。<code>@cloudflare/vitest-pool-workers ^0.14.9</code></td></tr><tr><td>首个用户即管理员该删</td><td>成立，但<strong>这个仓库里没有这段逻辑</strong>——它连注册都没有，只有 <code>basicAuth.ts</code>（DB-backed HTTP Basic）</td></tr></tbody></table></div>
<h2 id="内置限流不是-d1-原子-upsert-的替代品"><a class="h-anchor" href="#内置限流不是-d1-原子-upsert-的替代品">#</a>内置限流不是 D1 原子 upsert 的替代品</h2>
<p>Cloudflare 自己的文档在配置示例的注释里写了两句话，都很短：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">// Limit: the request threshold within a given period in a single
// Cloudflare location. Requests can exceed this threshold.</code></pre></div>
<p>一是<strong>按边缘节点计数</strong>（文档 &quot;Locality&quot; 一节的原例：悉尼的 100 次算悉尼的），二是<strong>官方自己承认可以超出阈值</strong>——它是近似计数器，不是硬闸。</p>
<p>本站的限流是 D1 单主库上的原子 <code>INSERT … ON CONFLICT DO UPDATE</code>，全局一个口径、写完即准。两者解决的问题不一样：</p>
<div class="table-wrap"><table><thead><tr><th></th><th><code>[[ratelimits]]</code> binding</th><th>本站 D1 原子 upsert</th></tr></thead><tbody><tr><td>计数范围</td><td>单个 colo</td><td>全球单主库</td></tr><tr><td>精度</td><td>近似，文档承认可超</td><td>精确</td></tr><tr><td>窗口</td><td>固定 10 或 60 秒</td><td>任意（现在用滑动分钟桶）</td></tr><tr><td>跨区攻击</td><td>每个 colo 各给一份额度</td><td>共享一份额度</td></tr></tbody></table></div>
<p>拿它替掉 D1，等于把「全局每分钟 N 次」换成「每个 colo 每分钟 N 次」。对评论防刷这种场景影响有限（CF 按就近路由，攻击面本来集中），但这不是同一个东西，不能当成「省一次 subrequest 的等价替换」写进方案。</p>
<p>顺带纠正上一轮我自己的措辞：<code>[[ratelimits]]</code> 调用确实不算 subrequest，但它换来的是<strong>精度</strong>，不是省钱。</p>
<h2 id="那套-cachehandler-里有一个不能抄的写法"><a class="h-anchor" href="#那套-cachehandler-里有一个不能抄的写法">#</a>那套 cacheHandler 里有一个不能抄的写法</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">ts</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-ts"><span class="tok-k">const</span> revalidateCache = <span class="tok-k">async</span> (c, next, req, ttl) =&gt; {
  <span class="tok-k">await</span> <span class="tok-k">new</span> Promise&lt;<span class="tok-k">void</span>&gt;((resolve) =&gt; <span class="tok-f">setTimeout</span>(resolve, <span class="tok-n">0</span>));
  c.finalized = <span class="tok-k">false</span>;      <span class="tok-c">// ← Hono 内部字段</span>
  <span class="tok-k">await</span> <span class="tok-f">next</span>();             <span class="tok-c">// ← 在同一个请求里把中间件链重跑一遍</span>
  …
  c.finalized = <span class="tok-k">true</span>;
};</code></pre></div>
<p>stale 命中时，它把 <code>c.finalized</code> 翻回去再跑一次 <code>next()</code>，让整条链（含 handler）在<strong>同一个请求上下文里执行第二遍</strong>。对只读的 GET 接口勉强能用，但任何带副作用的 handler——记浏览量、写审计日志、递增计数——都会被算两次。本站 <code>/pv</code>、<code>/ev</code> 就是写库的，抄过来等于每次 stale 命中多记一次。</p>
<p>正确做法是本站现在这种：<strong>后台重算走独立路径，不复用前台 handler</strong>。<code>postCacheDrop</code> + <code>bustPaths</code> 是「删掉，让下一次请求正常回源」，不是「在别人的请求里偷偷重跑一遍」。</p>
<h2 id="本轮真正的缺口-目录一重排-四条断言一起失明"><a class="h-anchor" href="#本轮真正的缺口-目录一重排-四条断言一起失明">#</a>本轮真正的缺口：目录一重排，四条断言一起失明</h2>
<p>材料最后问要不要按 <code>features/</code> 切片重排一版。<strong>我没有重排，先做了一件事：验证重排会不会把现有断言弄哑。答案是会，而且是四条一起。</strong></p>
<p>仓库里有四处「遍历 <code>src/</code> 找违规」的断言，写法都是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">fs.<span class="tok-f">readdirSync</span>(srcDir).<span class="tok-f">filter</span>((f) =&gt; f.<span class="tok-f">endsWith</span>(<span class="tok-s">&#39;.js&#39;</span>))</code></pre></div>
<p><code>readdirSync</code> 不递归。所以只要有一个文件进到 <code>src/features/post/controller.js</code>，它就不在这四个集合里：</p>
<div class="table-wrap"><table><thead><tr><th>断言</th><th>守什么</th><th>重排后</th></tr></thead><tbody><tr><td><code>AP-15</code></td><td>全站只许 <code>auth.js</code> 出现「作者 or 管理员」判定</td><td>子目录里的裸判定视而不见</td></tr><tr><td><code>AP-16</code></td><td>审核态只能由 <code>reviewStatusFor()</code> 生成</td><td>子目录里的三元视而不见</td></tr><tr><td><code>RB-03</code></td><td>路由登记的 owner 文件真实存在</td><td>全部报「文件不存在」，然后大概率被人删掉</td></tr><tr><td><code>test-schema</code></td><td>代码 <code>INSERT</code> 的列必须在 migrations 里</td><td>子目录里加列忘写迁移，静默通过</td></tr></tbody></table></div>
<p>实测：建 <code>src/_probe/evil.js</code>，里面就一行</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">return</span> user &amp;&amp; (user.id === post.author_id || user.is_admin);</code></pre></div>
<p><code>node scripts/test-auth-policy.mjs</code> → <strong>17/17 全绿</strong>。同一个目录里放一句 <code>INSERT INTO posts (slug, no_such_column_zz)</code>，<code>node scripts/test-schema.mjs</code> → <strong>11/11 全绿</strong>。</p>
<p>这是假绿的第三代，前两代都在这个网站上：</p>
<div class="table-wrap"><table><thead><tr><th>代</th><th>形态</th><th>编号</th></tr></thead><tbody><tr><td>一</td><td><code>t()</code> 是同步函数，async 用例的 rejection 被吞，六条断言从来没执行过</td><td>P-029</td></tr><tr><td>二</td><td>断言执行了，但只认 <code>!== &amp;&amp; !is_admin</code> 一种句式，等号/反序/或运算全漏</td><td>P-030</td></tr><tr><td>三</td><td>断言执行了、判据也对，但<strong>扫描范围</strong>随着目录重排悄悄缩成零</td><td>P-032</td></tr></tbody></table></div>
<p>第三代最难受的地方：前两代改代码能让它红，这一代<strong>改代码它也不红</strong>——它眼里根本没有那个文件。</p>
<h2 id="修法-把-扫描范围-本身变成被断言的对象"><a class="h-anchor" href="#修法-把-扫描范围-本身变成被断言的对象">#</a>修法：把「扫描范围」本身变成被断言的对象</h2>
<p>新增 <code>scripts/lib/src-walk.mjs</code>，三个函数：<code>srcFiles</code>（递归枚举，返回相对 <code>src</code> 的 posix 路径）、<code>srcEntries</code>（连文本一起读，报错能指到子目录行号）、<code>nativeSrcFiles</code>（用原生 <code>readdirSync(root, {recursive:true})</code> 独立实现一遍）。</p>
<p>四处扫描全部换过去，同一条判据只有一份实现——否则四个脚本各写一遍，迟早有一个忘了改。</p>
<p>然后加一条元断言：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">t</span>(<span class="tok-s">&#39;AP-18 源文件扫描必须覆盖 src 全部层级&#39;</span>, () =&gt; {
  <span class="tok-k">const</span> walk = <span class="tok-f">srcFiles</span>(root);
  <span class="tok-k">const</span> native = <span class="tok-f">nativeSrcFiles</span>(root);
  assert.<span class="tok-f">deepEqual</span>(walk, native);              <span class="tok-c">// 两套实现互校，walk 自己写错也会红</span>
  assert.<span class="tok-f">ok</span>(native.length &gt;= <span class="tok-n">20</span>);              <span class="tok-c">// 扫到的数量下界</span>
  <span class="tok-k">for</span> (<span class="tok-k">const</span> d <span class="tok-k">of</span> 子目录列表) {
    assert.<span class="tok-f">ok</span>(native.<span class="tok-f">some</span>((x) =&gt; x.<span class="tok-f">startsWith</span>(d + <span class="tok-s">&#39;/&#39;</span>)),
      <span class="tok-s">`src/${d}/ 下的 .js 一个都没进扫描结果`</span>);
  }
});</code></pre></div>
<p>最后那条现在是空转（<code>src/</code> 是扁平的），但它是给未来准备的：<strong>拆分那天它会先红，而不是等到某个子目录里的裸判定上线之后</strong>。</p>
<p>注入验证：探针在位时 <code>AP-15</code> 报 <code>_probe/evil.js:2</code>、<code>test-schema</code> 报 <code>posts.no_such_column_zz</code>；删掉探针 → 18/18、11/11。</p>
<h2 id="为什么不重排"><a class="h-anchor" href="#为什么不重排">#</a>为什么不重排</h2>
<p>不是嫌麻烦。是这三件事的性价比不对：</p>
<ol><li><strong>收益是目录好看</strong>。<code>src/index.js</code> 2826 行确实大，但它是 <code>route()</code> 分发器 + SSR 页面，按 <code>features/</code> 拆成 <code>post/</code>、<code>comment/</code>、<code>tag/</code> 之后，跨模块的调用（详情页要标签、要相关文章、要评论数）会从同文件函数调用变成循环依赖，或者多一层转发。</li><li><strong>风险已经被量化</strong>：四处断言失明，而且是静默的。</li><li><strong><code>features/</code> 那套约定的真正价值是「第三方能加功能」</strong>。本站没有插件需求——加功能的只有我一个人，<code>route()</code> 里加一行分支的成本比拆目录低。</li></ol>
<p>所以本轮做的是「把重排的前提修好，而不是执行重排」。哪天真要拆，<code>AP-18</code> 会先拦住。</p>
<h2 id="hono-的代价-实测数字"><a class="h-anchor" href="#hono-的代价-实测数字">#</a>Hono 的代价，实测数字</h2>
<p>材料说「轻量」是对的，但要说清是哪种轻：</p>
<div class="table-wrap"><table><thead><tr><th>项</th><th>实测</th></tr></thead><tbody><tr><td><code>hono/tiny</code> + 一条 GET 路由，minified</td><td><strong>14,209 B</strong></td></tr><tr><td>同上，gzip -9</td><td><strong>5,984 B</strong></td></tr><tr><td>本站 Worker 脚本，minified</td><td>333,792 B</td></tr><tr><td>本站 Worker 脚本，gzip</td><td><strong>99,129 B</strong></td></tr><tr><td>引入 hono/tiny 后 gzip 增幅</td><td><strong>+6.0%</strong></td></tr></tbody></table></div>
<p>+6% 不是否决理由——真正的成本在别处：111 行 <code>route()</code> 要重写成 Hono 的路由表，而那个分发器是被 <code>RB-01</code>~<code>RB-06</code> 六条断言锁着的（路由必须登记、不许重复、兜底不许上移、分发器里不许写 SQL）。换框架等于把这六条全部重写一遍，换来的只是「中间件写法更标准」。</p>
<p>本站的中间件已经是函数组合（<code>harden()</code>、<code>withCache()</code>、<code>ownerOrAdmin()</code>），Hono 提供的 <code>c.set/get</code> 上下文在本站是显式传参，没有收益差。</p>
<h2 id="闭环"><a class="h-anchor" href="#闭环">#</a>闭环</h2>
<div class="table-wrap"><table><thead><tr><th>文件</th><th>改动</th></tr></thead><tbody><tr><td><code>scripts/lib/src-walk.mjs</code></td><td>新增，递归枚举 + 独立第二实现</td></tr><tr><td><code>scripts/test-auth-policy.mjs</code></td><td><code>AP-15</code> / <code>AP-16</code> 改递归扫描，新增 <code>AP-18</code>，17 → 18 条</td></tr><tr><td><code>scripts/test-route-boundaries.mjs</code></td><td><code>RB-03</code> 改按 basename 匹配，同名文件单独警告</td></tr><tr><td><code>scripts/test-schema.mjs</code></td><td>INSERT 列扫描改递归</td></tr><tr><td><code>PITFALLS.md</code></td><td>新增 <code>P-032</code></td></tr></tbody></table></div>
<p><code>npm test</code> 全绿，PITFALLS 对账 32 条。</p>
<p><strong>没做的</strong>：没有重排目录；没有引 Hono / Drizzle / Zod / jose 任何一行（<code>package.json</code> 的 <code>dependencies</code> 仍然是空的，运行时零依赖）；没有加 KV；没有把 <code>[[ratelimits]]</code> 接进来（它解决不了本站要的全局口径）。</p>', cover_body = '',
                 summary = '材料首推的 kodadot/backend-starter 是 404，真仓库是 sadiq-bd/backend-starter。依赖漏了 jose、features/ 只有一个示例、cacheHandler 没有任何失效路径（30 天等过期）、hono/tiny 实测 minified 14209 B / gzip 5984 B。本站按"重排会让四条断言一起失明"守住前提，没真拆目录。', category = 'teardown',
                 published_at = '2027-09-01 01:00:00', updated_at = datetime('now')
  WHERE slug = 'structural-refactor-blind-assertions';

INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'structural-refactor-blind-assertions' AND t.name = 'testing';
INSERT INTO tags (name) VALUES ('workers') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'structural-refactor-blind-assertions' AND t.name = 'workers';
INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'structural-refactor-blind-assertions' AND t.name = 'cloudflare';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('login-rate-limit', '登录是唯一能打出站请求的入口，而它没有限流', '## 结论

五步里，**四步在本站没有对应物，一步刚好命中一个真缺口**——但命中的那一步指的不是材料以为的地方。

材料第 2 步说「评论和登录分开两个桶，评论被刷不连累登录」。这句话本身是对的。问题是本站评论早就有三层闸门（蜜罐 / D1 限额 / Turnstile），而**登录一个桶都没有**。`/auth/github` 和 `/auth/callback` 全裸，一直如此。

| 材料步骤 | 本站实际情况 |
|---|---|
| 1. 加 `[[ratelimits]]` 三个 binding | 没有 Hono，没有这个 binding。上一轮已核过：它**按 colo 计数**、官方文档自己写着「Requests can exceed this threshold」。不加 |
| 2. 限流中间件 | **命中，但目标错位**。评论有三层闸门，缺的是登录——材料把它当成「要防守的那一端」 |
| 3. 缓存抽象（`/api/tags`、`/api/archive`） | 当时我判成「这两个接口不存在」，**判错了**：两者都在（`api.js:703/708`）。但用处与材料想的相反——`/api/archive` 是冷路径（SSR 已把数据注入 `window.__ARCH__`），`/api/tags` 是热路径（`/categories` 是静态壳）。详见下一篇 |
| 4. 缓存中间件挂只读接口 | 同上，没有可挂的接口 |
| 5. 失效挂在写入路径上 | 早已在做（`bustPaths`）。上一轮刚抓过漏传栏目维度（P-031） |

真正落地的只有一步，而且落点比材料说的更小、更要紧。

## 那行 fail closed，其实是 fail open

```ts
if (failClosed && c.env.ENVIRONMENT === ''production'') {
  return c.json({ error: ''Service temporarily unavailable'' }, 503);
}
return next();   // 本地 dev 放行
```

这段的意图是「生产环境绑定缺失就 503，别裸奔」。但判据是 `ENVIRONMENT === ''production''`。**本站没有 `ENVIRONMENT` 这个变量**——`wrangler.jsonc` 里只有 `SITE_*`、`GITHUB_CLIENT_ID`、`R2_PUBLIC_BASE` 几个。

照抄过来，`undefined === ''production''` 恒为 `false`，于是永远走到 `return next()`。**「fail closed」写成了「除非某个变量恰好等于 production 才 fail closed」，而那个变量不存在。**

这不是本站独有的问题，是所有「靠一个可能没配的开关决定安全行为」的写法的通病。正确方向是反过来：**默认 fail closed，只有显式声明 dev 才放行**。缺配置时宁可 503，也不要静默放行。

本站没有这个问题——不是因为写对了，是因为本站的限流是 D1 查询，没有「binding 缺失」这个状态。但这一条值得记下来，因为它是同一类错误的原型。

## 真正缺的：登录是全站唯一能打出站请求的入口

把全站入口按「能不能被外部触发对外请求」排一遍：

| 入口 | 外部可触发 | 出站请求 | 原有闸门 |
|---|---|---|---|
| 评论 `/api/comments` | 是 | Turnstile siteverify（1 次） | 蜜罐 + D1 限额 + Turnstile |
| 图片 `/img/*` | 是 | **0 次**（只读 R2） | — |
| 友链巡检 | **否**（只有 cron） | 最多 40 次 | 网段黑名单 + 5 跳上限 |
| `/auth/github` | 是 | **0 次**（纯 302） | **无** |
| `/auth/callback` | 是 | **1~3 次**（token 交换、`/user`、`/user/emails`） | **无** |

评论那一行是全站成本最高、防守最厚的；登录这一行成本也不低，但闸门是空的。

两种滥用路径：

1. **刷 `/auth/github`**：每次都是一次 302 到 GitHub 授权页，带着本站的 `client_id`。刷到 GitHub 对本站触发滥用限流，**真实用户就登不进来了**。成本全落在 GitHub，本站一分钱不花。
2. **刷 `/auth/callback`**：`state` 校验只挡「没先走 `/auth/github`」的人——愿意先走一遍的脚本挡不住。过了 state 校验，每次调用都是 1~3 次出站 `fetch`。用无效 code 打，本站照样发出 token 交换请求。

第 2 条还藏着一个更细的问题：如果按评论那套「落库成功才计数」来写登录限流，**失败尝试永远不占额度**，无效 code 可以无限刷。所以登录的计数时机必须和评论相反。

## 实现：零迁移，复用 `comment_guard`

`comment_guard` 的主键是文本 `k`，评论用的是 `ip:1.2.3.4` 和 `dev:<uuid>`。登录用 `auth:ip:1.2.3.4`，同一个表、不同前缀，**不需要新迁移**。`banIp()` 只写 `ip:` 前缀，两套额度不会互相污染。

```js
const LOGIN_KEY = (ip) => `auth:ip:${ip || ''unknown''}`;
export const LOGIN_DAY_MAX = 60;

export async function guardLogin(db, request, nowSec) {
  const ip = clientIp(request);
  const rec = await db
    .prepare(''SELECT k, day, hits, last_ts, banned FROM comment_guard WHERE k = ?'')
    .bind(LOGIN_KEY(ip))
    .first();
  return { ...judge(rec, nowSec, { dayMax: LOGIN_DAY_MAX, checkGap: false }), ip };
}
```

`judge()` 是评论那套纯函数，直接复用。两个参数需要按登录场景调整：

- **`checkGap: false`**：不做「相邻 60 秒」限制。登录重试是正常行为——输错、清 Cookie、换域名、授权页停留超时，卡 60 秒间隔会误伤真人。
- **`dayMax: 60`**：日上限。`/auth/github` 和回调各记一次，一次完整登录消耗 2 次额度，实际是每天 30 次登录。挡的不是「猜 code」（GitHub 的 code 一次性，猜不出来），是出站放大和 `client_id` 滥用。

计数时机：

```js
// loginRedirect：跨域 302 之后（那条只回主域，没打到 GitHub，不该计数）
const nowSec = Math.floor(Date.now() / 1000);
const lg = await guardLogin(env.DB, request, nowSec);
if (!lg.ok) return loginThrottled(lg);
await recordLogin(env.DB, lg.ip, nowSec);
```

```js
// handleCallback：state 校验之后、第一次 fetch 之前
const nowSec = Math.floor(Date.now() / 1000);
const lg = await guardLogin(env.DB, request, nowSec);
if (!lg.ok) return loginThrottled(lg);
await recordLogin(env.DB, lg.ip, nowSec);

const redirect = callbackUrl(env, request);
const tokenRes = await fetch(''https://github.com/login/oauth/access_token'', { … });
```

「state 校验之后」这一条很关键：没带 code、state 不对的请求在更早的地方就 return 了，它们连 GitHub 都没碰到，不该消耗额度。否则攻击者用垃圾请求就能把真人的额度耗尽——那是另一种拒绝服务。

## key 只能用 cf-connecting-ip，本站原来有一条回退

材料这句是对的，而且本站有一处真的踩了：

```js
// src/stats.js 旧写法
const ip = request.headers.get(''cf-connecting-ip'')
        || (request.headers.get(''x-forwarded-for'') || '''').split('','')[0].trim();
```

`x-forwarded-for` 是请求方自己写的头。用来做 UV 去重时，伪造它就能把同一个访客拆成无数个，访客数立刻虚高——不危险，但是假数据。用来做限流 key 时就更糟：每个请求换一个头，就是每个请求一个新桶，限流等于不存在。

线上不存在「拿不到 `cf-connecting-ip`」的情形（CF 边缘必注入），那条回退是纯死代码。现在统一成：

```js
export function clientIp(request) {
  return request.headers.get(''cf-connecting-ip'') || '''';
}
```

拿不到就返回空串，由调用方落到 `unknown` 兜底桶，**绝不回退到任何请求头**。

## 为什么不接 `[[ratelimits]]`

三个理由，按重要性排：

1. **它是 per-colo 的软限**。官方文档在配置注释里写得很直白：`in a single Cloudflare location`、`Requests can exceed this threshold`。本站要的是「同一个 IP 每天 60 次」这个全局口径，不是「每个边缘节点 60 次」。
2. **多一套口径**。D1 已经在精确计数了，再叠一层近似计数，出问题时不知道该看哪个。上一轮的教训就是「同一判据复制两份必然漂移」。
3. **没有收益**。快的那点延迟，在登录这种一天几十次的路径上量不出来。

## 断言：十条，能测行为就不测文本

材料给的收口方式是：

```js
check(''P-014'', ''限流 429 带 Retry-After'', res429.headers.retry_after !== undefined);
check(''P-015'', ''key 用 cf-connecting-ip'', !/x-forwarded-for/.test(limiterSrc));
check(''P-016'', ''生产缺 binding 时 fail closed'', /503/.test(limiterSrc));
check(''P-017'', ''缓存命中带 X-Cache'', /X-Cache/.test(resHit.headers));
```

三个问题：

- `P-014` 这个编号**已经被占了**（image key gate，`npm test` 里能看到 `[P-014] 4 passed`）。本站 PITFALLS 已经到 32 条，材料说的「和前 13 条同一套机制」落后了两轮。顺延为 `P-033`。
- `/503/.test(limiterSrc)` 是「源码里出现 503」——P-030 抓过的同一种假绿：判据只认字面，换个写法（比如用常量 `SERVICE_UNAVAILABLE`）就漏。
- `/X-Cache/.test(resHit.headers)` 更糟：`resHit.headers` 如果是 `Headers` 对象，`String()` 出来是 `[object Headers]`，**永远不含 `X-Cache`**。这条断言要么恒红，要么它的 `resHit` 根本不是真实响应。

我写的十条：

| ID | 判据 | 为什么这么做 |
|---|---|---|
| LG-01 | 两个入口函数体里都有 `guardLogin` / `recordLogin` / `loginThrottled` | 按函数体切片，不按全文——挂了一个漏了另一个是真实场景 |
| LG-02 | 回调里 `recordLogin` 的下标 < 第一次 `fetch` 的下标 | 顺序哨兵，同 P-019 |
| LG-03 | 登录 key 前缀 `auth:ip:`，不等于评论的 `ip:` | 真跑 `guardLogin`，用假 D1 抓 `bind` 参数 |
| LG-04 | 全站没有真正去读 `x-forwarded-for` | 只认 `.get(''x-forwarded-for'')` 和 `[''x-forwarded-for'']` 两种写法，裸词不误伤注释 |
| LG-05 | 带上伪造的 XFF，桶仍由 `cf-connecting-ip` 决定；没有它时落 `unknown` | 行为级证明「XFF 绕不过去」 |
| LG-06 | 日上限恰好 60：到顶拒、差一次放 | 边界，防 off-by-one |
| LG-07 | 换天（UTC+8）额度归零 | `judge` 的 `day` 比较 |
| LG-08 | `recordLogin` 是 `ON CONFLICT DO UPDATE` 原子累加 | 防有人改回 check-then-act |
| LG-09 | `banned=1` 的 IP 走登录限流一样被拒 | 封禁对登录也生效 |
| LG-10 | 429 出口同时返回 `retry-after` | 这条确实是文本判据，但它测的是「同一个出口函数里两件事都要有」，可接受 |

三处注入验证：

| 注入 | 结果 |
|---|---|
| 删掉 `loginRedirect` 里的限流三行 | `LG-01` 红：`loginRedirect 没接 guardLogin` |
| 把 `recordLogin` 挪到 token 交换之后 | `LG-02` 红：`recordLogin 在第一次 fetch 之后（… > …）—— 无效 code 可以无限刷出站请求` |
| 把 `stats.js` 的 XFF 回退加回去 | `LG-04` 红并报 `stats.js:40` |

## 两条没照抄的

**「文章 HTML 走 `Cache-Control: no-store` 或 `private`，因为它带 nonce」**——这条会让本站放弃**全部**边缘缓存。

本站首页和文章页确实带每响应重生成的 nonce，也确实进共享缓存（`s-maxage=300` + `swr=86400`）。这两件事能并存，是因为可缓存的那批页面上**没有任何反射面**：`/tag/<script>` 这类路径 404 且零回显，`/` 与文章页的 nonce 只用于本站自己的内联脚本。前几轮逐条验过。

改成 `no-store` 等于每次访问都回源。本站的首页 HTML 是 33–53KB，压过之后仍有 8–19KB，每一次回源都是 Worker 的 CPU 时间。这一个改动就能把站点打回「每页都跑一遍 SSR」的状态——那才是真正该避免的。

**`kvCache(env.SESSION)`**——本站没有 KV binding，`SESSION` 也不是缓存的用途（那是会话密钥）。这个函数材料全文没定义过，只在调用处出现一次。

## 闭环

| 文件 | 改动 |
|---|---|
| `src/utils.js` | 新增 `clientIp()`，唯一 IP 取法 |
| `src/antispam.js` | 新增 `guardLogin` / `recordLogin` / `LOGIN_DAY_MAX`，复用 `comment_guard` |
| `src/auth.js` | `loginRedirect` 与 `handleCallback` 各接一道限流；`noticePage` 支持自定义状态码；`loginThrottled()` 统一 429 出口 |
| `src/stats.js` | 删掉 `x-forwarded-for` 回退 |
| `scripts/test-login-guard.mjs` | 新增，LG-01~10 |
| `package.json` | `test` 串接新断言 |
| `PITFALLS.md` | 新增 P-033 |

`npm test` 全绿，PITFALLS 对账 33 条。

**没做的**：没加 `[[ratelimits]]` binding（`wrangler.jsonc` 没动）；没引 Hono；`package.json` 的 `dependencies` 仍然是空的；没改文章页缓存策略；没建 KV；没重测首屏基线。`check-live` 那四条仍然红，因为本轮同样没部署。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>五步里，<strong>四步在本站没有对应物，一步刚好命中一个真缺口</strong>——但命中的那一步指的不是材料以为的地方。</p>
<p>材料第 2 步说「评论和登录分开两个桶，评论被刷不连累登录」。这句话本身是对的。问题是本站评论早就有三层闸门（蜜罐 / D1 限额 / Turnstile），而<strong>登录一个桶都没有</strong>。<code>/auth/github</code> 和 <code>/auth/callback</code> 全裸，一直如此。</p>
<div class="table-wrap"><table><thead><tr><th>材料步骤</th><th>本站实际情况</th></tr></thead><tbody><tr><td>1. 加 <code>[[ratelimits]]</code> 三个 binding</td><td>没有 Hono，没有这个 binding。上一轮已核过：它<strong>按 colo 计数</strong>、官方文档自己写着「Requests can exceed this threshold」。不加</td></tr><tr><td>2. 限流中间件</td><td><strong>命中，但目标错位</strong>。评论有三层闸门，缺的是登录——材料把它当成「要防守的那一端」</td></tr><tr><td>3. 缓存抽象（<code>/api/tags</code>、<code>/api/archive</code>）</td><td>当时我判成「这两个接口不存在」，<strong>判错了</strong>：两者都在（<code>api.js:703/708</code>）。但用处与材料想的相反——<code>/api/archive</code> 是冷路径（SSR 已把数据注入 <code>window.__ARCH__</code>），<code>/api/tags</code> 是热路径（<code>/categories</code> 是静态壳）。详见下一篇</td></tr><tr><td>4. 缓存中间件挂只读接口</td><td>同上，没有可挂的接口</td></tr><tr><td>5. 失效挂在写入路径上</td><td>早已在做（<code>bustPaths</code>）。上一轮刚抓过漏传栏目维度（P-031）</td></tr></tbody></table></div>
<p>真正落地的只有一步，而且落点比材料说的更小、更要紧。</p>
<h2 id="那行-fail-closed-其实是-fail-open"><a class="h-anchor" href="#那行-fail-closed-其实是-fail-open">#</a>那行 fail closed，其实是 fail open</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">ts</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-ts"><span class="tok-k">if</span> (failClosed &amp;&amp; c.env.ENVIRONMENT === <span class="tok-s">&#39;production&#39;</span>) {
  <span class="tok-k">return</span> c.<span class="tok-f">json</span>({ error: <span class="tok-s">&#39;Service temporarily unavailable&#39;</span> }, <span class="tok-n">503</span>);
}
<span class="tok-k">return</span> <span class="tok-f">next</span>();   <span class="tok-c">// 本地 dev 放行</span></code></pre></div>
<p>这段的意图是「生产环境绑定缺失就 503，别裸奔」。但判据是 <code>ENVIRONMENT === &#39;production&#39;</code>。<strong>本站没有 <code>ENVIRONMENT</code> 这个变量</strong>——<code>wrangler.jsonc</code> 里只有 <code>SITE_*</code>、<code>GITHUB_CLIENT_ID</code>、<code>R2_PUBLIC_BASE</code> 几个。</p>
<p>照抄过来，<code>undefined === &#39;production&#39;</code> 恒为 <code>false</code>，于是永远走到 <code>return next()</code>。<strong>「fail closed」写成了「除非某个变量恰好等于 production 才 fail closed」，而那个变量不存在。</strong></p>
<p>这不是本站独有的问题，是所有「靠一个可能没配的开关决定安全行为」的写法的通病。正确方向是反过来：<strong>默认 fail closed，只有显式声明 dev 才放行</strong>。缺配置时宁可 503，也不要静默放行。</p>
<p>本站没有这个问题——不是因为写对了，是因为本站的限流是 D1 查询，没有「binding 缺失」这个状态。但这一条值得记下来，因为它是同一类错误的原型。</p>
<h2 id="真正缺的-登录是全站唯一能打出站请求的入口"><a class="h-anchor" href="#真正缺的-登录是全站唯一能打出站请求的入口">#</a>真正缺的：登录是全站唯一能打出站请求的入口</h2>
<p>把全站入口按「能不能被外部触发对外请求」排一遍：</p>
<div class="table-wrap"><table><thead><tr><th>入口</th><th>外部可触发</th><th>出站请求</th><th>原有闸门</th></tr></thead><tbody><tr><td>评论 <code>/api/comments</code></td><td>是</td><td>Turnstile siteverify（1 次）</td><td>蜜罐 + D1 限额 + Turnstile</td></tr><tr><td>图片 <code>/img/*</code></td><td>是</td><td><strong>0 次</strong>（只读 R2）</td><td>—</td></tr><tr><td>友链巡检</td><td><strong>否</strong>（只有 cron）</td><td>最多 40 次</td><td>网段黑名单 + 5 跳上限</td></tr><tr><td><code>/auth/github</code></td><td>是</td><td><strong>0 次</strong>（纯 302）</td><td><strong>无</strong></td></tr><tr><td><code>/auth/callback</code></td><td>是</td><td><strong>1~3 次</strong>（token 交换、<code>/user</code>、<code>/user/emails</code>）</td><td><strong>无</strong></td></tr></tbody></table></div>
<p>评论那一行是全站成本最高、防守最厚的；登录这一行成本也不低，但闸门是空的。</p>
<p>两种滥用路径：</p>
<ol><li><strong>刷 <code>/auth/github</code></strong>：每次都是一次 302 到 GitHub 授权页，带着本站的 <code>client_id</code>。刷到 GitHub 对本站触发滥用限流，<strong>真实用户就登不进来了</strong>。成本全落在 GitHub，本站一分钱不花。</li><li><strong>刷 <code>/auth/callback</code></strong>：<code>state</code> 校验只挡「没先走 <code>/auth/github</code>」的人——愿意先走一遍的脚本挡不住。过了 state 校验，每次调用都是 1~3 次出站 <code>fetch</code>。用无效 code 打，本站照样发出 token 交换请求。</li></ol>
<p>第 2 条还藏着一个更细的问题：如果按评论那套「落库成功才计数」来写登录限流，<strong>失败尝试永远不占额度</strong>，无效 code 可以无限刷。所以登录的计数时机必须和评论相反。</p>
<h2 id="实现-零迁移-复用-comment-guard"><a class="h-anchor" href="#实现-零迁移-复用-comment-guard">#</a>实现：零迁移，复用 <code>comment_guard</code></h2>
<p><code>comment_guard</code> 的主键是文本 <code>k</code>，评论用的是 <code>ip:1.2.3.4</code> 和 <code>dev:&lt;uuid&gt;</code>。登录用 <code>auth:ip:1.2.3.4</code>，同一个表、不同前缀，<strong>不需要新迁移</strong>。<code>banIp()</code> 只写 <code>ip:</code> 前缀，两套额度不会互相污染。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> LOGIN_KEY = (ip) =&gt; <span class="tok-s">`auth:ip:${ip || &#39;unknown&#39;}`</span>;
<span class="tok-k">export</span> <span class="tok-k">const</span> LOGIN_DAY_MAX = <span class="tok-n">60</span>;

<span class="tok-k">export</span> <span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">guardLogin</span>(db, request, nowSec) {
  <span class="tok-k">const</span> ip = <span class="tok-f">clientIp</span>(request);
  <span class="tok-k">const</span> rec = <span class="tok-k">await</span> db
    .<span class="tok-f">prepare</span>(<span class="tok-s">&#39;SELECT k, day, hits, last_ts, banned FROM comment_guard WHERE k = ?&#39;</span>)
    .<span class="tok-f">bind</span>(<span class="tok-f">LOGIN_KEY</span>(ip))
    .<span class="tok-f">first</span>();
  <span class="tok-k">return</span> { ...<span class="tok-f">judge</span>(rec, nowSec, { dayMax: LOGIN_DAY_MAX, checkGap: <span class="tok-k">false</span> }), ip };
}</code></pre></div>
<p><code>judge()</code> 是评论那套纯函数，直接复用。两个参数需要按登录场景调整：</p>
<ul><li><strong><code>checkGap: false</code></strong>：不做「相邻 60 秒」限制。登录重试是正常行为——输错、清 Cookie、换域名、授权页停留超时，卡 60 秒间隔会误伤真人。</li><li><strong><code>dayMax: 60</code></strong>：日上限。<code>/auth/github</code> 和回调各记一次，一次完整登录消耗 2 次额度，实际是每天 30 次登录。挡的不是「猜 code」（GitHub 的 code 一次性，猜不出来），是出站放大和 <code>client_id</code> 滥用。</li></ul>
<p>计数时机：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// loginRedirect：跨域 302 之后（那条只回主域，没打到 GitHub，不该计数）</span>
<span class="tok-k">const</span> nowSec = Math.<span class="tok-f">floor</span>(Date.<span class="tok-f">now</span>() / <span class="tok-n">1000</span>);
<span class="tok-k">const</span> lg = <span class="tok-k">await</span> <span class="tok-f">guardLogin</span>(env.DB, request, nowSec);
<span class="tok-k">if</span> (!lg.ok) <span class="tok-k">return</span> <span class="tok-f">loginThrottled</span>(lg);
<span class="tok-k">await</span> <span class="tok-f">recordLogin</span>(env.DB, lg.ip, nowSec);</code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// handleCallback：state 校验之后、第一次 fetch 之前</span>
<span class="tok-k">const</span> nowSec = Math.<span class="tok-f">floor</span>(Date.<span class="tok-f">now</span>() / <span class="tok-n">1000</span>);
<span class="tok-k">const</span> lg = <span class="tok-k">await</span> <span class="tok-f">guardLogin</span>(env.DB, request, nowSec);
<span class="tok-k">if</span> (!lg.ok) <span class="tok-k">return</span> <span class="tok-f">loginThrottled</span>(lg);
<span class="tok-k">await</span> <span class="tok-f">recordLogin</span>(env.DB, lg.ip, nowSec);

<span class="tok-k">const</span> redirect = <span class="tok-f">callbackUrl</span>(env, request);
<span class="tok-k">const</span> tokenRes = <span class="tok-k">await</span> <span class="tok-f">fetch</span>(<span class="tok-s">&#39;https://github.com/login/oauth/access_token&#39;</span>, { … });</code></pre></div>
<p>「state 校验之后」这一条很关键：没带 code、state 不对的请求在更早的地方就 return 了，它们连 GitHub 都没碰到，不该消耗额度。否则攻击者用垃圾请求就能把真人的额度耗尽——那是另一种拒绝服务。</p>
<h2 id="key-只能用-cf-connecting-ip-本站原来有一条回退"><a class="h-anchor" href="#key-只能用-cf-connecting-ip-本站原来有一条回退">#</a>key 只能用 cf-connecting-ip，本站原来有一条回退</h2>
<p>材料这句是对的，而且本站有一处真的踩了：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/stats.js 旧写法</span>
<span class="tok-k">const</span> ip = request.headers.<span class="tok-k">get</span>(<span class="tok-s">&#39;cf-connecting-ip&#39;</span>)
        || (request.headers.<span class="tok-k">get</span>(<span class="tok-s">&#39;x-forwarded-for&#39;</span>) || <span class="tok-s">&#39;&#39;</span>).<span class="tok-f">split</span>(<span class="tok-s">&#39;,&#39;</span>)[<span class="tok-n">0</span>].<span class="tok-f">trim</span>();</code></pre></div>
<p><code>x-forwarded-for</code> 是请求方自己写的头。用来做 UV 去重时，伪造它就能把同一个访客拆成无数个，访客数立刻虚高——不危险，但是假数据。用来做限流 key 时就更糟：每个请求换一个头，就是每个请求一个新桶，限流等于不存在。</p>
<p>线上不存在「拿不到 <code>cf-connecting-ip</code>」的情形（CF 边缘必注入），那条回退是纯死代码。现在统一成：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">clientIp</span>(request) {
  <span class="tok-k">return</span> request.headers.<span class="tok-k">get</span>(<span class="tok-s">&#39;cf-connecting-ip&#39;</span>) || <span class="tok-s">&#39;&#39;</span>;
}</code></pre></div>
<p>拿不到就返回空串，由调用方落到 <code>unknown</code> 兜底桶，<strong>绝不回退到任何请求头</strong>。</p>
<h2 id="为什么不接-ratelimits"><a class="h-anchor" href="#为什么不接-ratelimits">#</a>为什么不接 <code>[[ratelimits]]</code></h2>
<p>三个理由，按重要性排：</p>
<ol><li><strong>它是 per-colo 的软限</strong>。官方文档在配置注释里写得很直白：<code>in a single Cloudflare location</code>、<code>Requests can exceed this threshold</code>。本站要的是「同一个 IP 每天 60 次」这个全局口径，不是「每个边缘节点 60 次」。</li><li><strong>多一套口径</strong>。D1 已经在精确计数了，再叠一层近似计数，出问题时不知道该看哪个。上一轮的教训就是「同一判据复制两份必然漂移」。</li><li><strong>没有收益</strong>。快的那点延迟，在登录这种一天几十次的路径上量不出来。</li></ol>
<h2 id="断言-十条-能测行为就不测文本"><a class="h-anchor" href="#断言-十条-能测行为就不测文本">#</a>断言：十条，能测行为就不测文本</h2>
<p>材料给的收口方式是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">check</span>(<span class="tok-s">&#39;P-014&#39;</span>, <span class="tok-s">&#39;限流 429 带 Retry-After&#39;</span>, res429.headers.retry_after !== <span class="tok-k">undefined</span>);
<span class="tok-f">check</span>(<span class="tok-s">&#39;P-015&#39;</span>, <span class="tok-s">&#39;key 用 cf-connecting-ip&#39;</span>, !/x-forwarded-<span class="tok-k">for</span>/.<span class="tok-f">test</span>(limiterSrc));
<span class="tok-f">check</span>(<span class="tok-s">&#39;P-016&#39;</span>, <span class="tok-s">&#39;生产缺 binding 时 fail closed&#39;</span>, /<span class="tok-n">503</span>/.<span class="tok-f">test</span>(limiterSrc));
<span class="tok-f">check</span>(<span class="tok-s">&#39;P-017&#39;</span>, <span class="tok-s">&#39;缓存命中带 X-Cache&#39;</span>, /X-Cache/.<span class="tok-f">test</span>(resHit.headers));</code></pre></div>
<p>三个问题：</p>
<ul><li><code>P-014</code> 这个编号<strong>已经被占了</strong>（image key gate，<code>npm test</code> 里能看到 <code>[P-014] 4 passed</code>）。本站 PITFALLS 已经到 32 条，材料说的「和前 13 条同一套机制」落后了两轮。顺延为 <code>P-033</code>。</li><li><code>/503/.test(limiterSrc)</code> 是「源码里出现 503」——P-030 抓过的同一种假绿：判据只认字面，换个写法（比如用常量 <code>SERVICE_UNAVAILABLE</code>）就漏。</li><li><code>/X-Cache/.test(resHit.headers)</code> 更糟：<code>resHit.headers</code> 如果是 <code>Headers</code> 对象，<code>String()</code> 出来是 <code>[object Headers]</code>，<strong>永远不含 <code>X-Cache</code></strong>。这条断言要么恒红，要么它的 <code>resHit</code> 根本不是真实响应。</li></ul>
<p>我写的十条：</p>
<div class="table-wrap"><table><thead><tr><th>ID</th><th>判据</th><th>为什么这么做</th></tr></thead><tbody><tr><td>LG-01</td><td>两个入口函数体里都有 <code>guardLogin</code> / <code>recordLogin</code> / <code>loginThrottled</code></td><td>按函数体切片，不按全文——挂了一个漏了另一个是真实场景</td></tr><tr><td>LG-02</td><td>回调里 <code>recordLogin</code> 的下标 &lt; 第一次 <code>fetch</code> 的下标</td><td>顺序哨兵，同 P-019</td></tr><tr><td>LG-03</td><td>登录 key 前缀 <code>auth:ip:</code>，不等于评论的 <code>ip:</code></td><td>真跑 <code>guardLogin</code>，用假 D1 抓 <code>bind</code> 参数</td></tr><tr><td>LG-04</td><td>全站没有真正去读 <code>x-forwarded-for</code></td><td>只认 <code>.get(&#39;x-forwarded-for&#39;)</code> 和 <code>[&#39;x-forwarded-for&#39;]</code> 两种写法，裸词不误伤注释</td></tr><tr><td>LG-05</td><td>带上伪造的 XFF，桶仍由 <code>cf-connecting-ip</code> 决定；没有它时落 <code>unknown</code></td><td>行为级证明「XFF 绕不过去」</td></tr><tr><td>LG-06</td><td>日上限恰好 60：到顶拒、差一次放</td><td>边界，防 off-by-one</td></tr><tr><td>LG-07</td><td>换天（UTC+8）额度归零</td><td><code>judge</code> 的 <code>day</code> 比较</td></tr><tr><td>LG-08</td><td><code>recordLogin</code> 是 <code>ON CONFLICT DO UPDATE</code> 原子累加</td><td>防有人改回 check-then-act</td></tr><tr><td>LG-09</td><td><code>banned=1</code> 的 IP 走登录限流一样被拒</td><td>封禁对登录也生效</td></tr><tr><td>LG-10</td><td>429 出口同时返回 <code>retry-after</code></td><td>这条确实是文本判据，但它测的是「同一个出口函数里两件事都要有」，可接受</td></tr></tbody></table></div>
<p>三处注入验证：</p>
<div class="table-wrap"><table><thead><tr><th>注入</th><th>结果</th></tr></thead><tbody><tr><td>删掉 <code>loginRedirect</code> 里的限流三行</td><td><code>LG-01</code> 红：<code>loginRedirect 没接 guardLogin</code></td></tr><tr><td>把 <code>recordLogin</code> 挪到 token 交换之后</td><td><code>LG-02</code> 红：<code>recordLogin 在第一次 fetch 之后（… &gt; …）—— 无效 code 可以无限刷出站请求</code></td></tr><tr><td>把 <code>stats.js</code> 的 XFF 回退加回去</td><td><code>LG-04</code> 红并报 <code>stats.js:40</code></td></tr></tbody></table></div>
<h2 id="两条没照抄的"><a class="h-anchor" href="#两条没照抄的">#</a>两条没照抄的</h2>
<p><strong>「文章 HTML 走 <code>Cache-Control: no-store</code> 或 <code>private</code>，因为它带 nonce」</strong>——这条会让本站放弃<strong>全部</strong>边缘缓存。</p>
<p>本站首页和文章页确实带每响应重生成的 nonce，也确实进共享缓存（<code>s-maxage=300</code> + <code>swr=86400</code>）。这两件事能并存，是因为可缓存的那批页面上<strong>没有任何反射面</strong>：<code>/tag/&lt;script&gt;</code> 这类路径 404 且零回显，<code>/</code> 与文章页的 nonce 只用于本站自己的内联脚本。前几轮逐条验过。</p>
<p>改成 <code>no-store</code> 等于每次访问都回源。本站的首页 HTML 是 33–53KB，压过之后仍有 8–19KB，每一次回源都是 Worker 的 CPU 时间。这一个改动就能把站点打回「每页都跑一遍 SSR」的状态——那才是真正该避免的。</p>
<p><strong><code>kvCache(env.SESSION)</code></strong>——本站没有 KV binding，<code>SESSION</code> 也不是缓存的用途（那是会话密钥）。这个函数材料全文没定义过，只在调用处出现一次。</p>
<h2 id="闭环"><a class="h-anchor" href="#闭环">#</a>闭环</h2>
<div class="table-wrap"><table><thead><tr><th>文件</th><th>改动</th></tr></thead><tbody><tr><td><code>src/utils.js</code></td><td>新增 <code>clientIp()</code>，唯一 IP 取法</td></tr><tr><td><code>src/antispam.js</code></td><td>新增 <code>guardLogin</code> / <code>recordLogin</code> / <code>LOGIN_DAY_MAX</code>，复用 <code>comment_guard</code></td></tr><tr><td><code>src/auth.js</code></td><td><code>loginRedirect</code> 与 <code>handleCallback</code> 各接一道限流；<code>noticePage</code> 支持自定义状态码；<code>loginThrottled()</code> 统一 429 出口</td></tr><tr><td><code>src/stats.js</code></td><td>删掉 <code>x-forwarded-for</code> 回退</td></tr><tr><td><code>scripts/test-login-guard.mjs</code></td><td>新增，LG-01~10</td></tr><tr><td><code>package.json</code></td><td><code>test</code> 串接新断言</td></tr><tr><td><code>PITFALLS.md</code></td><td>新增 P-033</td></tr></tbody></table></div>
<p><code>npm test</code> 全绿，PITFALLS 对账 33 条。</p>
<p><strong>没做的</strong>：没加 <code>[[ratelimits]]</code> binding（<code>wrangler.jsonc</code> 没动）；没引 Hono；<code>package.json</code> 的 <code>dependencies</code> 仍然是空的；没改文章页缓存策略；没建 KV；没重测首屏基线。<code>check-live</code> 那四条仍然红，因为本轮同样没部署。</p>', '', 'teardown', '五步里四步在本站无对应物，一步命中真缺口。材料那行 fail closed 其实是 fail open（依赖不存在的 ENVIRONMENT）；CF ratelimits 是 per-colo 软限、官方写明可超阈值；/X-Cache/.test(Headers) 恒假；文章 HTML 走 no-store 会废掉全部边缘缓存。给登录重定向和回调各接一道限流，计数卡在 state 校验后、第一次 fetch 前。',
        '', 0, 0, 0, 1, '2027-09-08 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '登录是唯一能打出站请求的入口，而它没有限流', content = '## 结论

五步里，**四步在本站没有对应物，一步刚好命中一个真缺口**——但命中的那一步指的不是材料以为的地方。

材料第 2 步说「评论和登录分开两个桶，评论被刷不连累登录」。这句话本身是对的。问题是本站评论早就有三层闸门（蜜罐 / D1 限额 / Turnstile），而**登录一个桶都没有**。`/auth/github` 和 `/auth/callback` 全裸，一直如此。

| 材料步骤 | 本站实际情况 |
|---|---|
| 1. 加 `[[ratelimits]]` 三个 binding | 没有 Hono，没有这个 binding。上一轮已核过：它**按 colo 计数**、官方文档自己写着「Requests can exceed this threshold」。不加 |
| 2. 限流中间件 | **命中，但目标错位**。评论有三层闸门，缺的是登录——材料把它当成「要防守的那一端」 |
| 3. 缓存抽象（`/api/tags`、`/api/archive`） | 当时我判成「这两个接口不存在」，**判错了**：两者都在（`api.js:703/708`）。但用处与材料想的相反——`/api/archive` 是冷路径（SSR 已把数据注入 `window.__ARCH__`），`/api/tags` 是热路径（`/categories` 是静态壳）。详见下一篇 |
| 4. 缓存中间件挂只读接口 | 同上，没有可挂的接口 |
| 5. 失效挂在写入路径上 | 早已在做（`bustPaths`）。上一轮刚抓过漏传栏目维度（P-031） |

真正落地的只有一步，而且落点比材料说的更小、更要紧。

## 那行 fail closed，其实是 fail open

```ts
if (failClosed && c.env.ENVIRONMENT === ''production'') {
  return c.json({ error: ''Service temporarily unavailable'' }, 503);
}
return next();   // 本地 dev 放行
```

这段的意图是「生产环境绑定缺失就 503，别裸奔」。但判据是 `ENVIRONMENT === ''production''`。**本站没有 `ENVIRONMENT` 这个变量**——`wrangler.jsonc` 里只有 `SITE_*`、`GITHUB_CLIENT_ID`、`R2_PUBLIC_BASE` 几个。

照抄过来，`undefined === ''production''` 恒为 `false`，于是永远走到 `return next()`。**「fail closed」写成了「除非某个变量恰好等于 production 才 fail closed」，而那个变量不存在。**

这不是本站独有的问题，是所有「靠一个可能没配的开关决定安全行为」的写法的通病。正确方向是反过来：**默认 fail closed，只有显式声明 dev 才放行**。缺配置时宁可 503，也不要静默放行。

本站没有这个问题——不是因为写对了，是因为本站的限流是 D1 查询，没有「binding 缺失」这个状态。但这一条值得记下来，因为它是同一类错误的原型。

## 真正缺的：登录是全站唯一能打出站请求的入口

把全站入口按「能不能被外部触发对外请求」排一遍：

| 入口 | 外部可触发 | 出站请求 | 原有闸门 |
|---|---|---|---|
| 评论 `/api/comments` | 是 | Turnstile siteverify（1 次） | 蜜罐 + D1 限额 + Turnstile |
| 图片 `/img/*` | 是 | **0 次**（只读 R2） | — |
| 友链巡检 | **否**（只有 cron） | 最多 40 次 | 网段黑名单 + 5 跳上限 |
| `/auth/github` | 是 | **0 次**（纯 302） | **无** |
| `/auth/callback` | 是 | **1~3 次**（token 交换、`/user`、`/user/emails`） | **无** |

评论那一行是全站成本最高、防守最厚的；登录这一行成本也不低，但闸门是空的。

两种滥用路径：

1. **刷 `/auth/github`**：每次都是一次 302 到 GitHub 授权页，带着本站的 `client_id`。刷到 GitHub 对本站触发滥用限流，**真实用户就登不进来了**。成本全落在 GitHub，本站一分钱不花。
2. **刷 `/auth/callback`**：`state` 校验只挡「没先走 `/auth/github`」的人——愿意先走一遍的脚本挡不住。过了 state 校验，每次调用都是 1~3 次出站 `fetch`。用无效 code 打，本站照样发出 token 交换请求。

第 2 条还藏着一个更细的问题：如果按评论那套「落库成功才计数」来写登录限流，**失败尝试永远不占额度**，无效 code 可以无限刷。所以登录的计数时机必须和评论相反。

## 实现：零迁移，复用 `comment_guard`

`comment_guard` 的主键是文本 `k`，评论用的是 `ip:1.2.3.4` 和 `dev:<uuid>`。登录用 `auth:ip:1.2.3.4`，同一个表、不同前缀，**不需要新迁移**。`banIp()` 只写 `ip:` 前缀，两套额度不会互相污染。

```js
const LOGIN_KEY = (ip) => `auth:ip:${ip || ''unknown''}`;
export const LOGIN_DAY_MAX = 60;

export async function guardLogin(db, request, nowSec) {
  const ip = clientIp(request);
  const rec = await db
    .prepare(''SELECT k, day, hits, last_ts, banned FROM comment_guard WHERE k = ?'')
    .bind(LOGIN_KEY(ip))
    .first();
  return { ...judge(rec, nowSec, { dayMax: LOGIN_DAY_MAX, checkGap: false }), ip };
}
```

`judge()` 是评论那套纯函数，直接复用。两个参数需要按登录场景调整：

- **`checkGap: false`**：不做「相邻 60 秒」限制。登录重试是正常行为——输错、清 Cookie、换域名、授权页停留超时，卡 60 秒间隔会误伤真人。
- **`dayMax: 60`**：日上限。`/auth/github` 和回调各记一次，一次完整登录消耗 2 次额度，实际是每天 30 次登录。挡的不是「猜 code」（GitHub 的 code 一次性，猜不出来），是出站放大和 `client_id` 滥用。

计数时机：

```js
// loginRedirect：跨域 302 之后（那条只回主域，没打到 GitHub，不该计数）
const nowSec = Math.floor(Date.now() / 1000);
const lg = await guardLogin(env.DB, request, nowSec);
if (!lg.ok) return loginThrottled(lg);
await recordLogin(env.DB, lg.ip, nowSec);
```

```js
// handleCallback：state 校验之后、第一次 fetch 之前
const nowSec = Math.floor(Date.now() / 1000);
const lg = await guardLogin(env.DB, request, nowSec);
if (!lg.ok) return loginThrottled(lg);
await recordLogin(env.DB, lg.ip, nowSec);

const redirect = callbackUrl(env, request);
const tokenRes = await fetch(''https://github.com/login/oauth/access_token'', { … });
```

「state 校验之后」这一条很关键：没带 code、state 不对的请求在更早的地方就 return 了，它们连 GitHub 都没碰到，不该消耗额度。否则攻击者用垃圾请求就能把真人的额度耗尽——那是另一种拒绝服务。

## key 只能用 cf-connecting-ip，本站原来有一条回退

材料这句是对的，而且本站有一处真的踩了：

```js
// src/stats.js 旧写法
const ip = request.headers.get(''cf-connecting-ip'')
        || (request.headers.get(''x-forwarded-for'') || '''').split('','')[0].trim();
```

`x-forwarded-for` 是请求方自己写的头。用来做 UV 去重时，伪造它就能把同一个访客拆成无数个，访客数立刻虚高——不危险，但是假数据。用来做限流 key 时就更糟：每个请求换一个头，就是每个请求一个新桶，限流等于不存在。

线上不存在「拿不到 `cf-connecting-ip`」的情形（CF 边缘必注入），那条回退是纯死代码。现在统一成：

```js
export function clientIp(request) {
  return request.headers.get(''cf-connecting-ip'') || '''';
}
```

拿不到就返回空串，由调用方落到 `unknown` 兜底桶，**绝不回退到任何请求头**。

## 为什么不接 `[[ratelimits]]`

三个理由，按重要性排：

1. **它是 per-colo 的软限**。官方文档在配置注释里写得很直白：`in a single Cloudflare location`、`Requests can exceed this threshold`。本站要的是「同一个 IP 每天 60 次」这个全局口径，不是「每个边缘节点 60 次」。
2. **多一套口径**。D1 已经在精确计数了，再叠一层近似计数，出问题时不知道该看哪个。上一轮的教训就是「同一判据复制两份必然漂移」。
3. **没有收益**。快的那点延迟，在登录这种一天几十次的路径上量不出来。

## 断言：十条，能测行为就不测文本

材料给的收口方式是：

```js
check(''P-014'', ''限流 429 带 Retry-After'', res429.headers.retry_after !== undefined);
check(''P-015'', ''key 用 cf-connecting-ip'', !/x-forwarded-for/.test(limiterSrc));
check(''P-016'', ''生产缺 binding 时 fail closed'', /503/.test(limiterSrc));
check(''P-017'', ''缓存命中带 X-Cache'', /X-Cache/.test(resHit.headers));
```

三个问题：

- `P-014` 这个编号**已经被占了**（image key gate，`npm test` 里能看到 `[P-014] 4 passed`）。本站 PITFALLS 已经到 32 条，材料说的「和前 13 条同一套机制」落后了两轮。顺延为 `P-033`。
- `/503/.test(limiterSrc)` 是「源码里出现 503」——P-030 抓过的同一种假绿：判据只认字面，换个写法（比如用常量 `SERVICE_UNAVAILABLE`）就漏。
- `/X-Cache/.test(resHit.headers)` 更糟：`resHit.headers` 如果是 `Headers` 对象，`String()` 出来是 `[object Headers]`，**永远不含 `X-Cache`**。这条断言要么恒红，要么它的 `resHit` 根本不是真实响应。

我写的十条：

| ID | 判据 | 为什么这么做 |
|---|---|---|
| LG-01 | 两个入口函数体里都有 `guardLogin` / `recordLogin` / `loginThrottled` | 按函数体切片，不按全文——挂了一个漏了另一个是真实场景 |
| LG-02 | 回调里 `recordLogin` 的下标 < 第一次 `fetch` 的下标 | 顺序哨兵，同 P-019 |
| LG-03 | 登录 key 前缀 `auth:ip:`，不等于评论的 `ip:` | 真跑 `guardLogin`，用假 D1 抓 `bind` 参数 |
| LG-04 | 全站没有真正去读 `x-forwarded-for` | 只认 `.get(''x-forwarded-for'')` 和 `[''x-forwarded-for'']` 两种写法，裸词不误伤注释 |
| LG-05 | 带上伪造的 XFF，桶仍由 `cf-connecting-ip` 决定；没有它时落 `unknown` | 行为级证明「XFF 绕不过去」 |
| LG-06 | 日上限恰好 60：到顶拒、差一次放 | 边界，防 off-by-one |
| LG-07 | 换天（UTC+8）额度归零 | `judge` 的 `day` 比较 |
| LG-08 | `recordLogin` 是 `ON CONFLICT DO UPDATE` 原子累加 | 防有人改回 check-then-act |
| LG-09 | `banned=1` 的 IP 走登录限流一样被拒 | 封禁对登录也生效 |
| LG-10 | 429 出口同时返回 `retry-after` | 这条确实是文本判据，但它测的是「同一个出口函数里两件事都要有」，可接受 |

三处注入验证：

| 注入 | 结果 |
|---|---|
| 删掉 `loginRedirect` 里的限流三行 | `LG-01` 红：`loginRedirect 没接 guardLogin` |
| 把 `recordLogin` 挪到 token 交换之后 | `LG-02` 红：`recordLogin 在第一次 fetch 之后（… > …）—— 无效 code 可以无限刷出站请求` |
| 把 `stats.js` 的 XFF 回退加回去 | `LG-04` 红并报 `stats.js:40` |

## 两条没照抄的

**「文章 HTML 走 `Cache-Control: no-store` 或 `private`，因为它带 nonce」**——这条会让本站放弃**全部**边缘缓存。

本站首页和文章页确实带每响应重生成的 nonce，也确实进共享缓存（`s-maxage=300` + `swr=86400`）。这两件事能并存，是因为可缓存的那批页面上**没有任何反射面**：`/tag/<script>` 这类路径 404 且零回显，`/` 与文章页的 nonce 只用于本站自己的内联脚本。前几轮逐条验过。

改成 `no-store` 等于每次访问都回源。本站的首页 HTML 是 33–53KB，压过之后仍有 8–19KB，每一次回源都是 Worker 的 CPU 时间。这一个改动就能把站点打回「每页都跑一遍 SSR」的状态——那才是真正该避免的。

**`kvCache(env.SESSION)`**——本站没有 KV binding，`SESSION` 也不是缓存的用途（那是会话密钥）。这个函数材料全文没定义过，只在调用处出现一次。

## 闭环

| 文件 | 改动 |
|---|---|
| `src/utils.js` | 新增 `clientIp()`，唯一 IP 取法 |
| `src/antispam.js` | 新增 `guardLogin` / `recordLogin` / `LOGIN_DAY_MAX`，复用 `comment_guard` |
| `src/auth.js` | `loginRedirect` 与 `handleCallback` 各接一道限流；`noticePage` 支持自定义状态码；`loginThrottled()` 统一 429 出口 |
| `src/stats.js` | 删掉 `x-forwarded-for` 回退 |
| `scripts/test-login-guard.mjs` | 新增，LG-01~10 |
| `package.json` | `test` 串接新断言 |
| `PITFALLS.md` | 新增 P-033 |

`npm test` 全绿，PITFALLS 对账 33 条。

**没做的**：没加 `[[ratelimits]]` binding（`wrangler.jsonc` 没动）；没引 Hono；`package.json` 的 `dependencies` 仍然是空的；没改文章页缓存策略；没建 KV；没重测首屏基线。`check-live` 那四条仍然红，因为本轮同样没部署。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>五步里，<strong>四步在本站没有对应物，一步刚好命中一个真缺口</strong>——但命中的那一步指的不是材料以为的地方。</p>
<p>材料第 2 步说「评论和登录分开两个桶，评论被刷不连累登录」。这句话本身是对的。问题是本站评论早就有三层闸门（蜜罐 / D1 限额 / Turnstile），而<strong>登录一个桶都没有</strong>。<code>/auth/github</code> 和 <code>/auth/callback</code> 全裸，一直如此。</p>
<div class="table-wrap"><table><thead><tr><th>材料步骤</th><th>本站实际情况</th></tr></thead><tbody><tr><td>1. 加 <code>[[ratelimits]]</code> 三个 binding</td><td>没有 Hono，没有这个 binding。上一轮已核过：它<strong>按 colo 计数</strong>、官方文档自己写着「Requests can exceed this threshold」。不加</td></tr><tr><td>2. 限流中间件</td><td><strong>命中，但目标错位</strong>。评论有三层闸门，缺的是登录——材料把它当成「要防守的那一端」</td></tr><tr><td>3. 缓存抽象（<code>/api/tags</code>、<code>/api/archive</code>）</td><td>当时我判成「这两个接口不存在」，<strong>判错了</strong>：两者都在（<code>api.js:703/708</code>）。但用处与材料想的相反——<code>/api/archive</code> 是冷路径（SSR 已把数据注入 <code>window.__ARCH__</code>），<code>/api/tags</code> 是热路径（<code>/categories</code> 是静态壳）。详见下一篇</td></tr><tr><td>4. 缓存中间件挂只读接口</td><td>同上，没有可挂的接口</td></tr><tr><td>5. 失效挂在写入路径上</td><td>早已在做（<code>bustPaths</code>）。上一轮刚抓过漏传栏目维度（P-031）</td></tr></tbody></table></div>
<p>真正落地的只有一步，而且落点比材料说的更小、更要紧。</p>
<h2 id="那行-fail-closed-其实是-fail-open"><a class="h-anchor" href="#那行-fail-closed-其实是-fail-open">#</a>那行 fail closed，其实是 fail open</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">ts</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-ts"><span class="tok-k">if</span> (failClosed &amp;&amp; c.env.ENVIRONMENT === <span class="tok-s">&#39;production&#39;</span>) {
  <span class="tok-k">return</span> c.<span class="tok-f">json</span>({ error: <span class="tok-s">&#39;Service temporarily unavailable&#39;</span> }, <span class="tok-n">503</span>);
}
<span class="tok-k">return</span> <span class="tok-f">next</span>();   <span class="tok-c">// 本地 dev 放行</span></code></pre></div>
<p>这段的意图是「生产环境绑定缺失就 503，别裸奔」。但判据是 <code>ENVIRONMENT === &#39;production&#39;</code>。<strong>本站没有 <code>ENVIRONMENT</code> 这个变量</strong>——<code>wrangler.jsonc</code> 里只有 <code>SITE_*</code>、<code>GITHUB_CLIENT_ID</code>、<code>R2_PUBLIC_BASE</code> 几个。</p>
<p>照抄过来，<code>undefined === &#39;production&#39;</code> 恒为 <code>false</code>，于是永远走到 <code>return next()</code>。<strong>「fail closed」写成了「除非某个变量恰好等于 production 才 fail closed」，而那个变量不存在。</strong></p>
<p>这不是本站独有的问题，是所有「靠一个可能没配的开关决定安全行为」的写法的通病。正确方向是反过来：<strong>默认 fail closed，只有显式声明 dev 才放行</strong>。缺配置时宁可 503，也不要静默放行。</p>
<p>本站没有这个问题——不是因为写对了，是因为本站的限流是 D1 查询，没有「binding 缺失」这个状态。但这一条值得记下来，因为它是同一类错误的原型。</p>
<h2 id="真正缺的-登录是全站唯一能打出站请求的入口"><a class="h-anchor" href="#真正缺的-登录是全站唯一能打出站请求的入口">#</a>真正缺的：登录是全站唯一能打出站请求的入口</h2>
<p>把全站入口按「能不能被外部触发对外请求」排一遍：</p>
<div class="table-wrap"><table><thead><tr><th>入口</th><th>外部可触发</th><th>出站请求</th><th>原有闸门</th></tr></thead><tbody><tr><td>评论 <code>/api/comments</code></td><td>是</td><td>Turnstile siteverify（1 次）</td><td>蜜罐 + D1 限额 + Turnstile</td></tr><tr><td>图片 <code>/img/*</code></td><td>是</td><td><strong>0 次</strong>（只读 R2）</td><td>—</td></tr><tr><td>友链巡检</td><td><strong>否</strong>（只有 cron）</td><td>最多 40 次</td><td>网段黑名单 + 5 跳上限</td></tr><tr><td><code>/auth/github</code></td><td>是</td><td><strong>0 次</strong>（纯 302）</td><td><strong>无</strong></td></tr><tr><td><code>/auth/callback</code></td><td>是</td><td><strong>1~3 次</strong>（token 交换、<code>/user</code>、<code>/user/emails</code>）</td><td><strong>无</strong></td></tr></tbody></table></div>
<p>评论那一行是全站成本最高、防守最厚的；登录这一行成本也不低，但闸门是空的。</p>
<p>两种滥用路径：</p>
<ol><li><strong>刷 <code>/auth/github</code></strong>：每次都是一次 302 到 GitHub 授权页，带着本站的 <code>client_id</code>。刷到 GitHub 对本站触发滥用限流，<strong>真实用户就登不进来了</strong>。成本全落在 GitHub，本站一分钱不花。</li><li><strong>刷 <code>/auth/callback</code></strong>：<code>state</code> 校验只挡「没先走 <code>/auth/github</code>」的人——愿意先走一遍的脚本挡不住。过了 state 校验，每次调用都是 1~3 次出站 <code>fetch</code>。用无效 code 打，本站照样发出 token 交换请求。</li></ol>
<p>第 2 条还藏着一个更细的问题：如果按评论那套「落库成功才计数」来写登录限流，<strong>失败尝试永远不占额度</strong>，无效 code 可以无限刷。所以登录的计数时机必须和评论相反。</p>
<h2 id="实现-零迁移-复用-comment-guard"><a class="h-anchor" href="#实现-零迁移-复用-comment-guard">#</a>实现：零迁移，复用 <code>comment_guard</code></h2>
<p><code>comment_guard</code> 的主键是文本 <code>k</code>，评论用的是 <code>ip:1.2.3.4</code> 和 <code>dev:&lt;uuid&gt;</code>。登录用 <code>auth:ip:1.2.3.4</code>，同一个表、不同前缀，<strong>不需要新迁移</strong>。<code>banIp()</code> 只写 <code>ip:</code> 前缀，两套额度不会互相污染。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> LOGIN_KEY = (ip) =&gt; <span class="tok-s">`auth:ip:${ip || &#39;unknown&#39;}`</span>;
<span class="tok-k">export</span> <span class="tok-k">const</span> LOGIN_DAY_MAX = <span class="tok-n">60</span>;

<span class="tok-k">export</span> <span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">guardLogin</span>(db, request, nowSec) {
  <span class="tok-k">const</span> ip = <span class="tok-f">clientIp</span>(request);
  <span class="tok-k">const</span> rec = <span class="tok-k">await</span> db
    .<span class="tok-f">prepare</span>(<span class="tok-s">&#39;SELECT k, day, hits, last_ts, banned FROM comment_guard WHERE k = ?&#39;</span>)
    .<span class="tok-f">bind</span>(<span class="tok-f">LOGIN_KEY</span>(ip))
    .<span class="tok-f">first</span>();
  <span class="tok-k">return</span> { ...<span class="tok-f">judge</span>(rec, nowSec, { dayMax: LOGIN_DAY_MAX, checkGap: <span class="tok-k">false</span> }), ip };
}</code></pre></div>
<p><code>judge()</code> 是评论那套纯函数，直接复用。两个参数需要按登录场景调整：</p>
<ul><li><strong><code>checkGap: false</code></strong>：不做「相邻 60 秒」限制。登录重试是正常行为——输错、清 Cookie、换域名、授权页停留超时，卡 60 秒间隔会误伤真人。</li><li><strong><code>dayMax: 60</code></strong>：日上限。<code>/auth/github</code> 和回调各记一次，一次完整登录消耗 2 次额度，实际是每天 30 次登录。挡的不是「猜 code」（GitHub 的 code 一次性，猜不出来），是出站放大和 <code>client_id</code> 滥用。</li></ul>
<p>计数时机：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// loginRedirect：跨域 302 之后（那条只回主域，没打到 GitHub，不该计数）</span>
<span class="tok-k">const</span> nowSec = Math.<span class="tok-f">floor</span>(Date.<span class="tok-f">now</span>() / <span class="tok-n">1000</span>);
<span class="tok-k">const</span> lg = <span class="tok-k">await</span> <span class="tok-f">guardLogin</span>(env.DB, request, nowSec);
<span class="tok-k">if</span> (!lg.ok) <span class="tok-k">return</span> <span class="tok-f">loginThrottled</span>(lg);
<span class="tok-k">await</span> <span class="tok-f">recordLogin</span>(env.DB, lg.ip, nowSec);</code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// handleCallback：state 校验之后、第一次 fetch 之前</span>
<span class="tok-k">const</span> nowSec = Math.<span class="tok-f">floor</span>(Date.<span class="tok-f">now</span>() / <span class="tok-n">1000</span>);
<span class="tok-k">const</span> lg = <span class="tok-k">await</span> <span class="tok-f">guardLogin</span>(env.DB, request, nowSec);
<span class="tok-k">if</span> (!lg.ok) <span class="tok-k">return</span> <span class="tok-f">loginThrottled</span>(lg);
<span class="tok-k">await</span> <span class="tok-f">recordLogin</span>(env.DB, lg.ip, nowSec);

<span class="tok-k">const</span> redirect = <span class="tok-f">callbackUrl</span>(env, request);
<span class="tok-k">const</span> tokenRes = <span class="tok-k">await</span> <span class="tok-f">fetch</span>(<span class="tok-s">&#39;https://github.com/login/oauth/access_token&#39;</span>, { … });</code></pre></div>
<p>「state 校验之后」这一条很关键：没带 code、state 不对的请求在更早的地方就 return 了，它们连 GitHub 都没碰到，不该消耗额度。否则攻击者用垃圾请求就能把真人的额度耗尽——那是另一种拒绝服务。</p>
<h2 id="key-只能用-cf-connecting-ip-本站原来有一条回退"><a class="h-anchor" href="#key-只能用-cf-connecting-ip-本站原来有一条回退">#</a>key 只能用 cf-connecting-ip，本站原来有一条回退</h2>
<p>材料这句是对的，而且本站有一处真的踩了：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/stats.js 旧写法</span>
<span class="tok-k">const</span> ip = request.headers.<span class="tok-k">get</span>(<span class="tok-s">&#39;cf-connecting-ip&#39;</span>)
        || (request.headers.<span class="tok-k">get</span>(<span class="tok-s">&#39;x-forwarded-for&#39;</span>) || <span class="tok-s">&#39;&#39;</span>).<span class="tok-f">split</span>(<span class="tok-s">&#39;,&#39;</span>)[<span class="tok-n">0</span>].<span class="tok-f">trim</span>();</code></pre></div>
<p><code>x-forwarded-for</code> 是请求方自己写的头。用来做 UV 去重时，伪造它就能把同一个访客拆成无数个，访客数立刻虚高——不危险，但是假数据。用来做限流 key 时就更糟：每个请求换一个头，就是每个请求一个新桶，限流等于不存在。</p>
<p>线上不存在「拿不到 <code>cf-connecting-ip</code>」的情形（CF 边缘必注入），那条回退是纯死代码。现在统一成：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">clientIp</span>(request) {
  <span class="tok-k">return</span> request.headers.<span class="tok-k">get</span>(<span class="tok-s">&#39;cf-connecting-ip&#39;</span>) || <span class="tok-s">&#39;&#39;</span>;
}</code></pre></div>
<p>拿不到就返回空串，由调用方落到 <code>unknown</code> 兜底桶，<strong>绝不回退到任何请求头</strong>。</p>
<h2 id="为什么不接-ratelimits"><a class="h-anchor" href="#为什么不接-ratelimits">#</a>为什么不接 <code>[[ratelimits]]</code></h2>
<p>三个理由，按重要性排：</p>
<ol><li><strong>它是 per-colo 的软限</strong>。官方文档在配置注释里写得很直白：<code>in a single Cloudflare location</code>、<code>Requests can exceed this threshold</code>。本站要的是「同一个 IP 每天 60 次」这个全局口径，不是「每个边缘节点 60 次」。</li><li><strong>多一套口径</strong>。D1 已经在精确计数了，再叠一层近似计数，出问题时不知道该看哪个。上一轮的教训就是「同一判据复制两份必然漂移」。</li><li><strong>没有收益</strong>。快的那点延迟，在登录这种一天几十次的路径上量不出来。</li></ol>
<h2 id="断言-十条-能测行为就不测文本"><a class="h-anchor" href="#断言-十条-能测行为就不测文本">#</a>断言：十条，能测行为就不测文本</h2>
<p>材料给的收口方式是：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">check</span>(<span class="tok-s">&#39;P-014&#39;</span>, <span class="tok-s">&#39;限流 429 带 Retry-After&#39;</span>, res429.headers.retry_after !== <span class="tok-k">undefined</span>);
<span class="tok-f">check</span>(<span class="tok-s">&#39;P-015&#39;</span>, <span class="tok-s">&#39;key 用 cf-connecting-ip&#39;</span>, !/x-forwarded-<span class="tok-k">for</span>/.<span class="tok-f">test</span>(limiterSrc));
<span class="tok-f">check</span>(<span class="tok-s">&#39;P-016&#39;</span>, <span class="tok-s">&#39;生产缺 binding 时 fail closed&#39;</span>, /<span class="tok-n">503</span>/.<span class="tok-f">test</span>(limiterSrc));
<span class="tok-f">check</span>(<span class="tok-s">&#39;P-017&#39;</span>, <span class="tok-s">&#39;缓存命中带 X-Cache&#39;</span>, /X-Cache/.<span class="tok-f">test</span>(resHit.headers));</code></pre></div>
<p>三个问题：</p>
<ul><li><code>P-014</code> 这个编号<strong>已经被占了</strong>（image key gate，<code>npm test</code> 里能看到 <code>[P-014] 4 passed</code>）。本站 PITFALLS 已经到 32 条，材料说的「和前 13 条同一套机制」落后了两轮。顺延为 <code>P-033</code>。</li><li><code>/503/.test(limiterSrc)</code> 是「源码里出现 503」——P-030 抓过的同一种假绿：判据只认字面，换个写法（比如用常量 <code>SERVICE_UNAVAILABLE</code>）就漏。</li><li><code>/X-Cache/.test(resHit.headers)</code> 更糟：<code>resHit.headers</code> 如果是 <code>Headers</code> 对象，<code>String()</code> 出来是 <code>[object Headers]</code>，<strong>永远不含 <code>X-Cache</code></strong>。这条断言要么恒红，要么它的 <code>resHit</code> 根本不是真实响应。</li></ul>
<p>我写的十条：</p>
<div class="table-wrap"><table><thead><tr><th>ID</th><th>判据</th><th>为什么这么做</th></tr></thead><tbody><tr><td>LG-01</td><td>两个入口函数体里都有 <code>guardLogin</code> / <code>recordLogin</code> / <code>loginThrottled</code></td><td>按函数体切片，不按全文——挂了一个漏了另一个是真实场景</td></tr><tr><td>LG-02</td><td>回调里 <code>recordLogin</code> 的下标 &lt; 第一次 <code>fetch</code> 的下标</td><td>顺序哨兵，同 P-019</td></tr><tr><td>LG-03</td><td>登录 key 前缀 <code>auth:ip:</code>，不等于评论的 <code>ip:</code></td><td>真跑 <code>guardLogin</code>，用假 D1 抓 <code>bind</code> 参数</td></tr><tr><td>LG-04</td><td>全站没有真正去读 <code>x-forwarded-for</code></td><td>只认 <code>.get(&#39;x-forwarded-for&#39;)</code> 和 <code>[&#39;x-forwarded-for&#39;]</code> 两种写法，裸词不误伤注释</td></tr><tr><td>LG-05</td><td>带上伪造的 XFF，桶仍由 <code>cf-connecting-ip</code> 决定；没有它时落 <code>unknown</code></td><td>行为级证明「XFF 绕不过去」</td></tr><tr><td>LG-06</td><td>日上限恰好 60：到顶拒、差一次放</td><td>边界，防 off-by-one</td></tr><tr><td>LG-07</td><td>换天（UTC+8）额度归零</td><td><code>judge</code> 的 <code>day</code> 比较</td></tr><tr><td>LG-08</td><td><code>recordLogin</code> 是 <code>ON CONFLICT DO UPDATE</code> 原子累加</td><td>防有人改回 check-then-act</td></tr><tr><td>LG-09</td><td><code>banned=1</code> 的 IP 走登录限流一样被拒</td><td>封禁对登录也生效</td></tr><tr><td>LG-10</td><td>429 出口同时返回 <code>retry-after</code></td><td>这条确实是文本判据，但它测的是「同一个出口函数里两件事都要有」，可接受</td></tr></tbody></table></div>
<p>三处注入验证：</p>
<div class="table-wrap"><table><thead><tr><th>注入</th><th>结果</th></tr></thead><tbody><tr><td>删掉 <code>loginRedirect</code> 里的限流三行</td><td><code>LG-01</code> 红：<code>loginRedirect 没接 guardLogin</code></td></tr><tr><td>把 <code>recordLogin</code> 挪到 token 交换之后</td><td><code>LG-02</code> 红：<code>recordLogin 在第一次 fetch 之后（… &gt; …）—— 无效 code 可以无限刷出站请求</code></td></tr><tr><td>把 <code>stats.js</code> 的 XFF 回退加回去</td><td><code>LG-04</code> 红并报 <code>stats.js:40</code></td></tr></tbody></table></div>
<h2 id="两条没照抄的"><a class="h-anchor" href="#两条没照抄的">#</a>两条没照抄的</h2>
<p><strong>「文章 HTML 走 <code>Cache-Control: no-store</code> 或 <code>private</code>，因为它带 nonce」</strong>——这条会让本站放弃<strong>全部</strong>边缘缓存。</p>
<p>本站首页和文章页确实带每响应重生成的 nonce，也确实进共享缓存（<code>s-maxage=300</code> + <code>swr=86400</code>）。这两件事能并存，是因为可缓存的那批页面上<strong>没有任何反射面</strong>：<code>/tag/&lt;script&gt;</code> 这类路径 404 且零回显，<code>/</code> 与文章页的 nonce 只用于本站自己的内联脚本。前几轮逐条验过。</p>
<p>改成 <code>no-store</code> 等于每次访问都回源。本站的首页 HTML 是 33–53KB，压过之后仍有 8–19KB，每一次回源都是 Worker 的 CPU 时间。这一个改动就能把站点打回「每页都跑一遍 SSR」的状态——那才是真正该避免的。</p>
<p><strong><code>kvCache(env.SESSION)</code></strong>——本站没有 KV binding，<code>SESSION</code> 也不是缓存的用途（那是会话密钥）。这个函数材料全文没定义过，只在调用处出现一次。</p>
<h2 id="闭环"><a class="h-anchor" href="#闭环">#</a>闭环</h2>
<div class="table-wrap"><table><thead><tr><th>文件</th><th>改动</th></tr></thead><tbody><tr><td><code>src/utils.js</code></td><td>新增 <code>clientIp()</code>，唯一 IP 取法</td></tr><tr><td><code>src/antispam.js</code></td><td>新增 <code>guardLogin</code> / <code>recordLogin</code> / <code>LOGIN_DAY_MAX</code>，复用 <code>comment_guard</code></td></tr><tr><td><code>src/auth.js</code></td><td><code>loginRedirect</code> 与 <code>handleCallback</code> 各接一道限流；<code>noticePage</code> 支持自定义状态码；<code>loginThrottled()</code> 统一 429 出口</td></tr><tr><td><code>src/stats.js</code></td><td>删掉 <code>x-forwarded-for</code> 回退</td></tr><tr><td><code>scripts/test-login-guard.mjs</code></td><td>新增，LG-01~10</td></tr><tr><td><code>package.json</code></td><td><code>test</code> 串接新断言</td></tr><tr><td><code>PITFALLS.md</code></td><td>新增 P-033</td></tr></tbody></table></div>
<p><code>npm test</code> 全绿，PITFALLS 对账 33 条。</p>
<p><strong>没做的</strong>：没加 <code>[[ratelimits]]</code> binding（<code>wrangler.jsonc</code> 没动）；没引 Hono；<code>package.json</code> 的 <code>dependencies</code> 仍然是空的；没改文章页缓存策略；没建 KV；没重测首屏基线。<code>check-live</code> 那四条仍然红，因为本轮同样没部署。</p>', cover_body = '',
                 summary = '五步里四步在本站无对应物，一步命中真缺口。材料那行 fail closed 其实是 fail open（依赖不存在的 ENVIRONMENT）；CF ratelimits 是 per-colo 软限、官方写明可超阈值；/X-Cache/.test(Headers) 恒假；文章 HTML 走 no-store 会废掉全部边缘缓存。给登录重定向和回调各接一道限流，计数卡在 state 校验后、第一次 fetch 前。', category = 'teardown',
                 published_at = '2027-09-08 01:00:00', updated_at = datetime('now')
  WHERE slug = 'login-rate-limit';

INSERT INTO tags (name) VALUES ('security') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'login-rate-limit' AND t.name = 'security';
INSERT INTO tags (name) VALUES ('oauth') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'login-rate-limit' AND t.name = 'oauth';
INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'login-rate-limit' AND t.name = 'cloudflare';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('src-restructure-false-red', '目录重排的第二层故障：把测试目录排除掉，等于造出一个盲区', '## 结论

这份目录结构里有**七个组件在本站不存在**，一处行为写反，还有一处是我上一轮自己说错的判断。

真正能落地的只有一件事：`/api/tags` 加边缘缓存并进清理清单。而这件事暴露的断言问题，比目录本身重要得多。

## 先纠正我上一轮的那句话

上一轮我写「`/api/tags`、`/api/archive` 这两个接口不存在」。

**存在。** `src/api.js:703` 和 `:708`。我当时的判断只覆盖了页面路径（`/tag`、`/archive`），没往 API 层看一眼就下了结论。

但两个接口的处境完全不同：

| 接口 | 谁在调 | 频率 |
|---|---|---|
| `/api/tags` | `public/categories.html` | **热路径**。`/categories` 是静态壳原样返回（`env.ASSETS.fetch(''/categories'')` 不注入任何东西），标签云完全靠前端拉这个接口 |
| `/api/archive` | `public/archive.html` | **冷路径**。`/archive` 的 SSR 把数据一起吐进 `window.__ARCH__`，前端第一行是 `let DATA = window.__ARCH__ || null`，后面才有 `if (!DATA) return await load();` —— 只有 SSR 挂了才 fallback |

首页的标签栏也是同理：`if (ssrBars.tag) return;`，SSR 直出的 `<!--TAGBAR-->` 已经接住了。

所以材料第 4 步说的「挂 `/api/tags` 和 `/api/archive`」只对了一半 —— 而恰好是它没想到的那一半（`/api/tags`）才是真的。

## 材料里不存在的七个组件

| 材料写的 | 本站实际 |
|---|---|
| `app.ts` + Hono v4 `app.route()` | 零运行时依赖，`dependencies` 是空的。上一轮实测 `hono/tiny` gzip 5,984 B，本站 Worker gzip 99,129 B，引入即 +6.0% |
| `auth/oauth.ts`：Device Flow | **没有 Device Flow**。是标准授权码流程 + `state` cookie |
| `auth/jwt.ts`：验签、`iss`/`aud`/`exp`、算法锁定 | **不是 JWT**。HMAC 两段 `p.s`，`parts.length !== 2` 直接判无效 —— 没有 header 段，也就没有 alg 可锁、没有 iss/aud 可校 |
| `types/env.ts`：含 KV、Ratelimit | binding 只有 `ASSETS` / `DB` / `BUCKET` / `AI` / `CF_VERSION_METADATA` |
| `__tests__/*.test.ts` + vitest | 33 个 `.mjs` 断言脚本，`node scripts/xxx.mjs`，没有测试框架 |
| `/api/comment`、`/api/links`、`/api/auth` | 实际是 `/api/comments`、`/api/friends`、`/auth/github`（登录**不在** `/api` 下） |
| `comments/honeypot.ts`：命中返回 200 假成功 | 返回 **400**（`api.js:1143`）。「不招供」指的是文案含糊，不是状态码撒谎 |

`links/check.ts` 那条「20 分钟一轮」是对的：`crons: ["*/20 * * * *"]`。

## `md.js` 不能搬进 `src/features/posts/render.ts`

`public/md.js` 622 行，是**双端共用**的：

```
src/api.js:18      import { renderBody, ... } from ''../public/md.js'';
src/cover.js:12    import { extractCover } from ''../public/md.js'';
src/index.js:6     import { extractExcerpt, readingTime, renderBody, tocOf } from ''../public/md.js'';
public/editor.html:311   import { renderMarkdown, ... } from ''/md.js'';   ← 浏览器直接加载
```

最后一行是关键：编辑器在浏览器里 `import ''/md.js''`。文件搬进 `src/` 之后，浏览器那一端就 404 了。

顺带一提，「渲染器挤在入口里」也是概念混淆。`index.js` 那 2826 行不是渲染器，是**各页面的布局拼装**（55 个函数：首页、标签页、栏目页、归档、友链、系列、404、后台各页）。markdown 渲染本体早就在独立文件里。这和上一轮那条「TinyMCE 顶掉自研渲染器」属于同一类错误 —— 把编辑器、渲染器、页面拼装三件事混成一件。

## 「feature 之间不许互相 import」在本站直接冲突

材料自己写了：「评论要读文章标题，就在 posts/service.ts 暴露一个查询函数，由 controller 调，别让 comments 直接摸 posts 的表」。

那句话的后半句才是真的边界 —— **表所有权**，不是目录所有权。包一层函数不改变依赖方向，只是让它看起来没有。

本站文章详情页在同一个渲染过程里要：文章本体、作者、标签、系列、相关文章、评论数。拆成两个 feature 之后，`posts/controller` 要调 `comments/service` 拿计数、调 `tags/service` 拿标签 —— 材料那条禁令立刻被违反，或者要再造三层转发。

真正合理的切法是按**数据所有权**切，不是按 URL 切。而本站只有一个人写代码，`route()` 里加一行分支比拆目录便宜两个数量级。

## 这一轮真正修的两件

### 一、排除测试目录，会造出一个盲区（P-034）

上一轮修的是「扫不到」（P-032）：四处 `readdirSync(srcDir).filter(.js)` 不递归，子目录里的裸权限判定 17/17 全绿。

递归修好之后，把测试放进 `src/` 就变成另一种故障。实测：

```bash
mkdir -p src/__tests__ && echo ''export const f = (u,p) => u.id === p.author_id || u.is_admin;'' > src/__tests__/a.spec.js
node scripts/test-auth-policy.mjs
# → 17/18 passed，报 __tests__/a.spec.js:1
```

同一时刻 `src/_probe/evil.js` 报的是真越权。两者在输出里长得一模一样。

**假红比假绿更危险**：假绿让人以为有保护（至少还会怀疑）；假红让人去关断言 —— 而关断言的路径是「给它加个豁免」，一路加下去等于删掉。

修法是显式分家，而不是加豁免：

```js
export const NON_PRODUCT_DIRS = new Set([''__tests__'', ''__mocks__'', ''__fixtures__'', ''test'', ''tests'']);
export function isNonProduct(rel) {
  const segs = String(rel).split(''/'');
  segs.pop();                                  // 文件名不参与判断
  return segs.some((s) => NON_PRODUCT_DIRS.has(s));
}
```

但排除本身制造了盲区：`src/__tests__/` 从此不在四条扫描断言的视野里。所以配套一条 `AP-19` —— 它不看目录名，看 import 边：

```js
t(''AP-19 产品代码不许 import 非产品目录'', () => {
  const leaks = nonProductLeaks(path.join(here, ''..''));
  assert.deepEqual(leaks, [], `产品代码引到了测试/夹具目录：\n${leaks.join(''\n'')}`);
});
```

注入验证：`utils.js` 顶部加 `export { assertOwner } from ''./__tests__/auth.spec.js''` → `AP-19` 红，报 `utils.js:1`。

还有一处细节：`nativeSrcFiles()` 的排除逻辑**故意重写一遍**，不调 `isNonProduct()`。两套实现共用一个判据函数时，判据写错了两边一起错，互校就失去意义。

### 二、`/api/tags` 加缓存，同时必须进 bust（CB-11）

`json()` 的默认是 `cache-control: no-store` —— 这是给鉴权接口用的安全默认，`/api/tags` 一直吃这个默认。它没有用户维度（只查 `is_private = 0 AND hidden = 0`），每次打开 `/categories` 都打一次 D1 三表 JOIN。

改成复用页面那套口径：

```js
if (path === ''/tags'' && method === ''GET'') {
  return json({ ok: true, tags: await tagsData(db) }, 200, { ''cache-control'': pageCacheControl() });
}
```

`pageCacheControl()` = `public, max-age=0, s-maxage=300, stale-while-revalidate=86400`。浏览器每次校验、边缘 5 分钟、过期后先给旧的。不另写数字，是为了让 `CB-09`（边缘头与 Worker 内口径一致）继续守得住。

**必须同一个 commit 加上清理**：

```js
const paths = [''/'', ''/archive'', ''/categories'', ''/series'', ''/api/tags''];
```

理由很具体：`/categories` 的 HTML 里**根本没有标签数据**（静态壳原样返回），只清那一页等于没清。

断言 `CB-11` 的判据做过两轮修正，两次都是我自己踩的坑：

**第一版**只验「识别到的带缓存接口都在清理清单里」。问题是它在**识别集为空时恒真** —— 谁把 `pageCacheControl()` 删了，集合变空，红线自己消失了。这是 P-034 的同族：判据对空输入恒真，等于没有判据。改成写死预期集合：

```js
const EXPECT_CACHED_GETS = [''/tags''];
const setMismatch = cachedGets.sort().join('','') !== EXPECT_CACHED_GETS.sort().join('','');
```

**第二版**直接比 `path` 和 bust 清单，结果把「已清」判成「没清」：分支里的 `path` 是**剥掉 `/api` 前缀**的（`handleApi` 第一行 `replace(/^\/api/, '''')`），而 bust 里写的是完整 URL。补上前缀还不够 —— 那是个隐含前提，得一起验：

```js
const stripApi = /const path = url\.pathname\.replace\(\/\^\\\/api\/, ''''\)/.test(api);
```

哪天路由改成挂在根路径下，这条断言会自己报「前提已失效」，而不是静默永远通过。

注入验证两个方向：删掉 bust 里的 `/api/tags` → 红，报「这些接口缓存了但没清：/api/tags」；删掉 `pageCacheControl()` → 红，报「缓存接口集合变了：实际 [空]，预期 [/tags]」。

## 明说的没做

- **没迁目录**。七个不存在的组件是直接证据：这份结构是按 Hono + Drizzle + KV + vitest 那套写的，搬过来要先补齐它们。
- **`/api/archive` 不加缓存**。冷路径，加了是给一条几乎不跑的路径加复杂度。
- **`/api/posts` 不加缓存**。`?tag=&cat=&q=` 组合无穷，`?q=` 能被刷出无限条 key，清不干净 —— 和 `CB-04`「带 query 的页面根本不进缓存」是同一条理由。
- **没重测首屏**。这一轮的改动没部署，`check-live` 那四条仍然是红的。

## 复现条件

- 环境：本机 Node 20+，无网络依赖
- 触发：`node scripts/test-auth-policy.mjs` / `node scripts/test-cache-bust.mjs`
- 期望：`19/19` 与 `11/11`；实际：一致

## 断言代码

```bash
node scripts/test-auth-policy.mjs    # AP-18 扫描覆盖 / AP-19 非产品目录不可被 import
node scripts/test-cache-bust.mjs     # CB-11 带缓存的接口必须进 bust
```
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>这份目录结构里有<strong>七个组件在本站不存在</strong>，一处行为写反，还有一处是我上一轮自己说错的判断。</p>
<p>真正能落地的只有一件事：<code>/api/tags</code> 加边缘缓存并进清理清单。而这件事暴露的断言问题，比目录本身重要得多。</p>
<h2 id="先纠正我上一轮的那句话"><a class="h-anchor" href="#先纠正我上一轮的那句话">#</a>先纠正我上一轮的那句话</h2>
<p>上一轮我写「<code>/api/tags</code>、<code>/api/archive</code> 这两个接口不存在」。</p>
<p><strong>存在。</strong> <code>src/api.js:703</code> 和 <code>:708</code>。我当时的判断只覆盖了页面路径（<code>/tag</code>、<code>/archive</code>），没往 API 层看一眼就下了结论。</p>
<p>但两个接口的处境完全不同：</p>
<div class="table-wrap"><table><thead><tr><th>接口</th><th>谁在调</th><th>频率</th></tr></thead><tbody><tr><td><code>/api/tags</code></td><td><code>public/categories.html</code></td><td><strong>热路径</strong>。<code>/categories</code> 是静态壳原样返回（<code>env.ASSETS.fetch(&#39;/categories&#39;)</code> 不注入任何东西），标签云完全靠前端拉这个接口</td></tr><tr><td><code>/api/archive</code></td><td><code>public/archive.html</code></td><td><strong>冷路径</strong>。<code>/archive</code> 的 SSR 把数据一起吐进 <code>window.__ARCH__</code>，前端第一行是 `let DATA = window.<strong>ARCH</strong></td><td></td><td>null<code>，后面才有 </code>if (!DATA) return await load();` —— 只有 SSR 挂了才 fallback</td></tr></tbody></table></div>
<p>首页的标签栏也是同理：<code>if (ssrBars.tag) return;</code>，SSR 直出的 <code>&lt;!--TAGBAR--&gt;</code> 已经接住了。</p>
<p>所以材料第 4 步说的「挂 <code>/api/tags</code> 和 <code>/api/archive</code>」只对了一半 —— 而恰好是它没想到的那一半（<code>/api/tags</code>）才是真的。</p>
<h2 id="材料里不存在的七个组件"><a class="h-anchor" href="#材料里不存在的七个组件">#</a>材料里不存在的七个组件</h2>
<div class="table-wrap"><table><thead><tr><th>材料写的</th><th>本站实际</th></tr></thead><tbody><tr><td><code>app.ts</code> + Hono v4 <code>app.route()</code></td><td>零运行时依赖，<code>dependencies</code> 是空的。上一轮实测 <code>hono/tiny</code> gzip 5,984 B，本站 Worker gzip 99,129 B，引入即 +6.0%</td></tr><tr><td><code>auth/oauth.ts</code>：Device Flow</td><td><strong>没有 Device Flow</strong>。是标准授权码流程 + <code>state</code> cookie</td></tr><tr><td><code>auth/jwt.ts</code>：验签、<code>iss</code>/<code>aud</code>/<code>exp</code>、算法锁定</td><td><strong>不是 JWT</strong>。HMAC 两段 <code>p.s</code>，<code>parts.length !== 2</code> 直接判无效 —— 没有 header 段，也就没有 alg 可锁、没有 iss/aud 可校</td></tr><tr><td><code>types/env.ts</code>：含 KV、Ratelimit</td><td>binding 只有 <code>ASSETS</code> / <code>DB</code> / <code>BUCKET</code> / <code>AI</code> / <code>CF_VERSION_METADATA</code></td></tr><tr><td><code>__tests__/*.test.ts</code> + vitest</td><td>33 个 <code>.mjs</code> 断言脚本，<code>node scripts/xxx.mjs</code>，没有测试框架</td></tr><tr><td><code>/api/comment</code>、<code>/api/links</code>、<code>/api/auth</code></td><td>实际是 <code>/api/comments</code>、<code>/api/friends</code>、<code>/auth/github</code>（登录<strong>不在</strong> <code>/api</code> 下）</td></tr><tr><td><code>comments/honeypot.ts</code>：命中返回 200 假成功</td><td>返回 <strong>400</strong>（<code>api.js:1143</code>）。「不招供」指的是文案含糊，不是状态码撒谎</td></tr></tbody></table></div>
<p><code>links/check.ts</code> 那条「20 分钟一轮」是对的：<code>crons: [&quot;*/20 * * * *&quot;]</code>。</p>
<h2 id="md-js-不能搬进-src-features-posts-render-ts"><a class="h-anchor" href="#md-js-不能搬进-src-features-posts-render-ts">#</a><code>md.js</code> 不能搬进 <code>src/features/posts/render.ts</code></h2>
<p><code>public/md.js</code> 622 行，是<strong>双端共用</strong>的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">src/api.js:18      import { renderBody, ... } from &#39;../public/md.js&#39;;
src/cover.js:12    import { extractCover } from &#39;../public/md.js&#39;;
src/index.js:6     import { extractExcerpt, readingTime, renderBody, tocOf } from &#39;../public/md.js&#39;;
public/editor.html:311   import { renderMarkdown, ... } from &#39;/md.js&#39;;   ← 浏览器直接加载</code></pre></div>
<p>最后一行是关键：编辑器在浏览器里 <code>import &#39;/md.js&#39;</code>。文件搬进 <code>src/</code> 之后，浏览器那一端就 404 了。</p>
<p>顺带一提，「渲染器挤在入口里」也是概念混淆。<code>index.js</code> 那 2826 行不是渲染器，是<strong>各页面的布局拼装</strong>（55 个函数：首页、标签页、栏目页、归档、友链、系列、404、后台各页）。markdown 渲染本体早就在独立文件里。这和上一轮那条「TinyMCE 顶掉自研渲染器」属于同一类错误 —— 把编辑器、渲染器、页面拼装三件事混成一件。</p>
<h2 id="feature-之间不许互相-import-在本站直接冲突"><a class="h-anchor" href="#feature-之间不许互相-import-在本站直接冲突">#</a>「feature 之间不许互相 import」在本站直接冲突</h2>
<p>材料自己写了：「评论要读文章标题，就在 posts/service.ts 暴露一个查询函数，由 controller 调，别让 comments 直接摸 posts 的表」。</p>
<p>那句话的后半句才是真的边界 —— <strong>表所有权</strong>，不是目录所有权。包一层函数不改变依赖方向，只是让它看起来没有。</p>
<p>本站文章详情页在同一个渲染过程里要：文章本体、作者、标签、系列、相关文章、评论数。拆成两个 feature 之后，<code>posts/controller</code> 要调 <code>comments/service</code> 拿计数、调 <code>tags/service</code> 拿标签 —— 材料那条禁令立刻被违反，或者要再造三层转发。</p>
<p>真正合理的切法是按<strong>数据所有权</strong>切，不是按 URL 切。而本站只有一个人写代码，<code>route()</code> 里加一行分支比拆目录便宜两个数量级。</p>
<h2 id="这一轮真正修的两件"><a class="h-anchor" href="#这一轮真正修的两件">#</a>这一轮真正修的两件</h2>
<h3 id="一-排除测试目录-会造出一个盲区-p-034"><a class="h-anchor" href="#一-排除测试目录-会造出一个盲区-p-034">#</a>一、排除测试目录，会造出一个盲区（P-034）</h3>
<p>上一轮修的是「扫不到」（P-032）：四处 <code>readdirSync(srcDir).filter(.js)</code> 不递归，子目录里的裸权限判定 17/17 全绿。</p>
<p>递归修好之后，把测试放进 <code>src/</code> 就变成另一种故障。实测：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">mkdir</span> -p src/__tests__ &amp;&amp; <span class="tok-k">echo</span> <span class="tok-s">&#39;export const f = (u,p) =&gt; u.id === p.author_id || u.is_admin;&#39;</span> &gt; src/__tests__/a.spec.js
<span class="tok-k">node</span> scripts/test-auth-policy.mjs
<span class="tok-c"># → 17/18 passed，报 __tests__/a.spec.js:1</span></code></pre></div>
<p>同一时刻 <code>src/_probe/evil.js</code> 报的是真越权。两者在输出里长得一模一样。</p>
<p><strong>假红比假绿更危险</strong>：假绿让人以为有保护（至少还会怀疑）；假红让人去关断言 —— 而关断言的路径是「给它加个豁免」，一路加下去等于删掉。</p>
<p>修法是显式分家，而不是加豁免：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">const</span> NON_PRODUCT_DIRS = <span class="tok-k">new</span> <span class="tok-f">Set</span>([<span class="tok-s">&#39;__tests__&#39;</span>, <span class="tok-s">&#39;__mocks__&#39;</span>, <span class="tok-s">&#39;__fixtures__&#39;</span>, <span class="tok-s">&#39;test&#39;</span>, <span class="tok-s">&#39;tests&#39;</span>]);
<span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">isNonProduct</span>(rel) {
  <span class="tok-k">const</span> segs = <span class="tok-f">String</span>(rel).<span class="tok-f">split</span>(<span class="tok-s">&#39;/&#39;</span>);
  segs.<span class="tok-f">pop</span>();                                  <span class="tok-c">// 文件名不参与判断</span>
  <span class="tok-k">return</span> segs.<span class="tok-f">some</span>((s) =&gt; NON_PRODUCT_DIRS.<span class="tok-f">has</span>(s));
}</code></pre></div>
<p>但排除本身制造了盲区：<code>src/__tests__/</code> 从此不在四条扫描断言的视野里。所以配套一条 <code>AP-19</code> —— 它不看目录名，看 import 边：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">t</span>(<span class="tok-s">&#39;AP-19 产品代码不许 import 非产品目录&#39;</span>, () =&gt; {
  <span class="tok-k">const</span> leaks = <span class="tok-f">nonProductLeaks</span>(path.<span class="tok-f">join</span>(here, <span class="tok-s">&#39;..&#39;</span>));
  assert.<span class="tok-f">deepEqual</span>(leaks, [], <span class="tok-s">`产品代码引到了测试/夹具目录：\n${leaks.join(&#39;\n&#39;)}`</span>);
});</code></pre></div>
<p>注入验证：<code>utils.js</code> 顶部加 <code>export { assertOwner } from &#39;./__tests__/auth.spec.js&#39;</code> → <code>AP-19</code> 红，报 <code>utils.js:1</code>。</p>
<p>还有一处细节：<code>nativeSrcFiles()</code> 的排除逻辑<strong>故意重写一遍</strong>，不调 <code>isNonProduct()</code>。两套实现共用一个判据函数时，判据写错了两边一起错，互校就失去意义。</p>
<h3 id="二-api-tags-加缓存-同时必须进-bust-cb-11"><a class="h-anchor" href="#二-api-tags-加缓存-同时必须进-bust-cb-11">#</a>二、<code>/api/tags</code> 加缓存，同时必须进 bust（CB-11）</h3>
<p><code>json()</code> 的默认是 <code>cache-control: no-store</code> —— 这是给鉴权接口用的安全默认，<code>/api/tags</code> 一直吃这个默认。它没有用户维度（只查 <code>is_private = 0 AND hidden = 0</code>），每次打开 <code>/categories</code> 都打一次 D1 三表 JOIN。</p>
<p>改成复用页面那套口径：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (path === <span class="tok-s">&#39;/tags&#39;</span> &amp;&amp; method === <span class="tok-s">&#39;GET&#39;</span>) {
  <span class="tok-k">return</span> <span class="tok-f">json</span>({ ok: <span class="tok-k">true</span>, tags: <span class="tok-k">await</span> <span class="tok-f">tagsData</span>(db) }, <span class="tok-n">200</span>, { <span class="tok-s">&#39;cache-control&#39;</span>: <span class="tok-f">pageCacheControl</span>() });
}</code></pre></div>
<p><code>pageCacheControl()</code> = <code>public, max-age=0, s-maxage=300, stale-while-revalidate=86400</code>。浏览器每次校验、边缘 5 分钟、过期后先给旧的。不另写数字，是为了让 <code>CB-09</code>（边缘头与 Worker 内口径一致）继续守得住。</p>
<p><strong>必须同一个 commit 加上清理</strong>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> paths = [<span class="tok-s">&#39;/&#39;</span>, <span class="tok-s">&#39;/archive&#39;</span>, <span class="tok-s">&#39;/categories&#39;</span>, <span class="tok-s">&#39;/series&#39;</span>, <span class="tok-s">&#39;/api/tags&#39;</span>];</code></pre></div>
<p>理由很具体：<code>/categories</code> 的 HTML 里<strong>根本没有标签数据</strong>（静态壳原样返回），只清那一页等于没清。</p>
<p>断言 <code>CB-11</code> 的判据做过两轮修正，两次都是我自己踩的坑：</p>
<p><strong>第一版</strong>只验「识别到的带缓存接口都在清理清单里」。问题是它在<strong>识别集为空时恒真</strong> —— 谁把 <code>pageCacheControl()</code> 删了，集合变空，红线自己消失了。这是 P-034 的同族：判据对空输入恒真，等于没有判据。改成写死预期集合：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> EXPECT_CACHED_GETS = [<span class="tok-s">&#39;/tags&#39;</span>];
<span class="tok-k">const</span> setMismatch = cachedGets.<span class="tok-f">sort</span>().<span class="tok-f">join</span>(<span class="tok-s">&#39;,&#39;</span>) !== EXPECT_CACHED_GETS.<span class="tok-f">sort</span>().<span class="tok-f">join</span>(<span class="tok-s">&#39;,&#39;</span>);</code></pre></div>
<p><strong>第二版</strong>直接比 <code>path</code> 和 bust 清单，结果把「已清」判成「没清」：分支里的 <code>path</code> 是<strong>剥掉 <code>/api</code> 前缀</strong>的（<code>handleApi</code> 第一行 <code>replace(/^\/api/, &#39;&#39;)</code>），而 bust 里写的是完整 URL。补上前缀还不够 —— 那是个隐含前提，得一起验：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> stripApi = /<span class="tok-k">const</span> path = url\.pathname\.replace\(\/\^\\\/api\/, <span class="tok-s">&#39;&#39;</span>\)/.<span class="tok-f">test</span>(api);</code></pre></div>
<p>哪天路由改成挂在根路径下，这条断言会自己报「前提已失效」，而不是静默永远通过。</p>
<p>注入验证两个方向：删掉 bust 里的 <code>/api/tags</code> → 红，报「这些接口缓存了但没清：/api/tags」；删掉 <code>pageCacheControl()</code> → 红，报「缓存接口集合变了：实际 [空]，预期 [/tags]」。</p>
<h2 id="明说的没做"><a class="h-anchor" href="#明说的没做">#</a>明说的没做</h2>
<ul><li><strong>没迁目录</strong>。七个不存在的组件是直接证据：这份结构是按 Hono + Drizzle + KV + vitest 那套写的，搬过来要先补齐它们。</li><li><strong><code>/api/archive</code> 不加缓存</strong>。冷路径，加了是给一条几乎不跑的路径加复杂度。</li><li><strong><code>/api/posts</code> 不加缓存</strong>。<code>?tag=&amp;cat=&amp;q=</code> 组合无穷，<code>?q=</code> 能被刷出无限条 key，清不干净 —— 和 <code>CB-04</code>「带 query 的页面根本不进缓存」是同一条理由。</li><li><strong>没重测首屏</strong>。这一轮的改动没部署，<code>check-live</code> 那四条仍然是红的。</li></ul>
<h2 id="复现条件"><a class="h-anchor" href="#复现条件">#</a>复现条件</h2>
<ul><li>环境：本机 Node 20+，无网络依赖</li><li>触发：<code>node scripts/test-auth-policy.mjs</code> / <code>node scripts/test-cache-bust.mjs</code></li><li>期望：<code>19/19</code> 与 <code>11/11</code>；实际：一致</li></ul>
<h2 id="断言代码"><a class="h-anchor" href="#断言代码">#</a>断言代码</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/test-auth-policy.mjs    <span class="tok-c"># AP-18 扫描覆盖 / AP-19 非产品目录不可被 import</span>
<span class="tok-k">node</span> scripts/test-cache-bust.mjs     <span class="tok-c"># CB-11 带缓存的接口必须进 bust</span></code></pre></div>', '', 'teardown', '材料给的目录结构里七个组件本站不存在、蜜罐返回值写反（说 200 假成功，本站 400）、public/md.js 双端共用搬进 src/ 浏览器端就 404。排除测试目录解决了假红，却造出盲区——新增 AP-19 扫产品文件对非产品目录的 import。假红的终点是加豁免，假绿至少还会让人怀疑。',
        '', 0, 0, 0, 1, '2027-09-15 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '目录重排的第二层故障：把测试目录排除掉，等于造出一个盲区', content = '## 结论

这份目录结构里有**七个组件在本站不存在**，一处行为写反，还有一处是我上一轮自己说错的判断。

真正能落地的只有一件事：`/api/tags` 加边缘缓存并进清理清单。而这件事暴露的断言问题，比目录本身重要得多。

## 先纠正我上一轮的那句话

上一轮我写「`/api/tags`、`/api/archive` 这两个接口不存在」。

**存在。** `src/api.js:703` 和 `:708`。我当时的判断只覆盖了页面路径（`/tag`、`/archive`），没往 API 层看一眼就下了结论。

但两个接口的处境完全不同：

| 接口 | 谁在调 | 频率 |
|---|---|---|
| `/api/tags` | `public/categories.html` | **热路径**。`/categories` 是静态壳原样返回（`env.ASSETS.fetch(''/categories'')` 不注入任何东西），标签云完全靠前端拉这个接口 |
| `/api/archive` | `public/archive.html` | **冷路径**。`/archive` 的 SSR 把数据一起吐进 `window.__ARCH__`，前端第一行是 `let DATA = window.__ARCH__ || null`，后面才有 `if (!DATA) return await load();` —— 只有 SSR 挂了才 fallback |

首页的标签栏也是同理：`if (ssrBars.tag) return;`，SSR 直出的 `<!--TAGBAR-->` 已经接住了。

所以材料第 4 步说的「挂 `/api/tags` 和 `/api/archive`」只对了一半 —— 而恰好是它没想到的那一半（`/api/tags`）才是真的。

## 材料里不存在的七个组件

| 材料写的 | 本站实际 |
|---|---|
| `app.ts` + Hono v4 `app.route()` | 零运行时依赖，`dependencies` 是空的。上一轮实测 `hono/tiny` gzip 5,984 B，本站 Worker gzip 99,129 B，引入即 +6.0% |
| `auth/oauth.ts`：Device Flow | **没有 Device Flow**。是标准授权码流程 + `state` cookie |
| `auth/jwt.ts`：验签、`iss`/`aud`/`exp`、算法锁定 | **不是 JWT**。HMAC 两段 `p.s`，`parts.length !== 2` 直接判无效 —— 没有 header 段，也就没有 alg 可锁、没有 iss/aud 可校 |
| `types/env.ts`：含 KV、Ratelimit | binding 只有 `ASSETS` / `DB` / `BUCKET` / `AI` / `CF_VERSION_METADATA` |
| `__tests__/*.test.ts` + vitest | 33 个 `.mjs` 断言脚本，`node scripts/xxx.mjs`，没有测试框架 |
| `/api/comment`、`/api/links`、`/api/auth` | 实际是 `/api/comments`、`/api/friends`、`/auth/github`（登录**不在** `/api` 下） |
| `comments/honeypot.ts`：命中返回 200 假成功 | 返回 **400**（`api.js:1143`）。「不招供」指的是文案含糊，不是状态码撒谎 |

`links/check.ts` 那条「20 分钟一轮」是对的：`crons: ["*/20 * * * *"]`。

## `md.js` 不能搬进 `src/features/posts/render.ts`

`public/md.js` 622 行，是**双端共用**的：

```
src/api.js:18      import { renderBody, ... } from ''../public/md.js'';
src/cover.js:12    import { extractCover } from ''../public/md.js'';
src/index.js:6     import { extractExcerpt, readingTime, renderBody, tocOf } from ''../public/md.js'';
public/editor.html:311   import { renderMarkdown, ... } from ''/md.js'';   ← 浏览器直接加载
```

最后一行是关键：编辑器在浏览器里 `import ''/md.js''`。文件搬进 `src/` 之后，浏览器那一端就 404 了。

顺带一提，「渲染器挤在入口里」也是概念混淆。`index.js` 那 2826 行不是渲染器，是**各页面的布局拼装**（55 个函数：首页、标签页、栏目页、归档、友链、系列、404、后台各页）。markdown 渲染本体早就在独立文件里。这和上一轮那条「TinyMCE 顶掉自研渲染器」属于同一类错误 —— 把编辑器、渲染器、页面拼装三件事混成一件。

## 「feature 之间不许互相 import」在本站直接冲突

材料自己写了：「评论要读文章标题，就在 posts/service.ts 暴露一个查询函数，由 controller 调，别让 comments 直接摸 posts 的表」。

那句话的后半句才是真的边界 —— **表所有权**，不是目录所有权。包一层函数不改变依赖方向，只是让它看起来没有。

本站文章详情页在同一个渲染过程里要：文章本体、作者、标签、系列、相关文章、评论数。拆成两个 feature 之后，`posts/controller` 要调 `comments/service` 拿计数、调 `tags/service` 拿标签 —— 材料那条禁令立刻被违反，或者要再造三层转发。

真正合理的切法是按**数据所有权**切，不是按 URL 切。而本站只有一个人写代码，`route()` 里加一行分支比拆目录便宜两个数量级。

## 这一轮真正修的两件

### 一、排除测试目录，会造出一个盲区（P-034）

上一轮修的是「扫不到」（P-032）：四处 `readdirSync(srcDir).filter(.js)` 不递归，子目录里的裸权限判定 17/17 全绿。

递归修好之后，把测试放进 `src/` 就变成另一种故障。实测：

```bash
mkdir -p src/__tests__ && echo ''export const f = (u,p) => u.id === p.author_id || u.is_admin;'' > src/__tests__/a.spec.js
node scripts/test-auth-policy.mjs
# → 17/18 passed，报 __tests__/a.spec.js:1
```

同一时刻 `src/_probe/evil.js` 报的是真越权。两者在输出里长得一模一样。

**假红比假绿更危险**：假绿让人以为有保护（至少还会怀疑）；假红让人去关断言 —— 而关断言的路径是「给它加个豁免」，一路加下去等于删掉。

修法是显式分家，而不是加豁免：

```js
export const NON_PRODUCT_DIRS = new Set([''__tests__'', ''__mocks__'', ''__fixtures__'', ''test'', ''tests'']);
export function isNonProduct(rel) {
  const segs = String(rel).split(''/'');
  segs.pop();                                  // 文件名不参与判断
  return segs.some((s) => NON_PRODUCT_DIRS.has(s));
}
```

但排除本身制造了盲区：`src/__tests__/` 从此不在四条扫描断言的视野里。所以配套一条 `AP-19` —— 它不看目录名，看 import 边：

```js
t(''AP-19 产品代码不许 import 非产品目录'', () => {
  const leaks = nonProductLeaks(path.join(here, ''..''));
  assert.deepEqual(leaks, [], `产品代码引到了测试/夹具目录：\n${leaks.join(''\n'')}`);
});
```

注入验证：`utils.js` 顶部加 `export { assertOwner } from ''./__tests__/auth.spec.js''` → `AP-19` 红，报 `utils.js:1`。

还有一处细节：`nativeSrcFiles()` 的排除逻辑**故意重写一遍**，不调 `isNonProduct()`。两套实现共用一个判据函数时，判据写错了两边一起错，互校就失去意义。

### 二、`/api/tags` 加缓存，同时必须进 bust（CB-11）

`json()` 的默认是 `cache-control: no-store` —— 这是给鉴权接口用的安全默认，`/api/tags` 一直吃这个默认。它没有用户维度（只查 `is_private = 0 AND hidden = 0`），每次打开 `/categories` 都打一次 D1 三表 JOIN。

改成复用页面那套口径：

```js
if (path === ''/tags'' && method === ''GET'') {
  return json({ ok: true, tags: await tagsData(db) }, 200, { ''cache-control'': pageCacheControl() });
}
```

`pageCacheControl()` = `public, max-age=0, s-maxage=300, stale-while-revalidate=86400`。浏览器每次校验、边缘 5 分钟、过期后先给旧的。不另写数字，是为了让 `CB-09`（边缘头与 Worker 内口径一致）继续守得住。

**必须同一个 commit 加上清理**：

```js
const paths = [''/'', ''/archive'', ''/categories'', ''/series'', ''/api/tags''];
```

理由很具体：`/categories` 的 HTML 里**根本没有标签数据**（静态壳原样返回），只清那一页等于没清。

断言 `CB-11` 的判据做过两轮修正，两次都是我自己踩的坑：

**第一版**只验「识别到的带缓存接口都在清理清单里」。问题是它在**识别集为空时恒真** —— 谁把 `pageCacheControl()` 删了，集合变空，红线自己消失了。这是 P-034 的同族：判据对空输入恒真，等于没有判据。改成写死预期集合：

```js
const EXPECT_CACHED_GETS = [''/tags''];
const setMismatch = cachedGets.sort().join('','') !== EXPECT_CACHED_GETS.sort().join('','');
```

**第二版**直接比 `path` 和 bust 清单，结果把「已清」判成「没清」：分支里的 `path` 是**剥掉 `/api` 前缀**的（`handleApi` 第一行 `replace(/^\/api/, '''')`），而 bust 里写的是完整 URL。补上前缀还不够 —— 那是个隐含前提，得一起验：

```js
const stripApi = /const path = url\.pathname\.replace\(\/\^\\\/api\/, ''''\)/.test(api);
```

哪天路由改成挂在根路径下，这条断言会自己报「前提已失效」，而不是静默永远通过。

注入验证两个方向：删掉 bust 里的 `/api/tags` → 红，报「这些接口缓存了但没清：/api/tags」；删掉 `pageCacheControl()` → 红，报「缓存接口集合变了：实际 [空]，预期 [/tags]」。

## 明说的没做

- **没迁目录**。七个不存在的组件是直接证据：这份结构是按 Hono + Drizzle + KV + vitest 那套写的，搬过来要先补齐它们。
- **`/api/archive` 不加缓存**。冷路径，加了是给一条几乎不跑的路径加复杂度。
- **`/api/posts` 不加缓存**。`?tag=&cat=&q=` 组合无穷，`?q=` 能被刷出无限条 key，清不干净 —— 和 `CB-04`「带 query 的页面根本不进缓存」是同一条理由。
- **没重测首屏**。这一轮的改动没部署，`check-live` 那四条仍然是红的。

## 复现条件

- 环境：本机 Node 20+，无网络依赖
- 触发：`node scripts/test-auth-policy.mjs` / `node scripts/test-cache-bust.mjs`
- 期望：`19/19` 与 `11/11`；实际：一致

## 断言代码

```bash
node scripts/test-auth-policy.mjs    # AP-18 扫描覆盖 / AP-19 非产品目录不可被 import
node scripts/test-cache-bust.mjs     # CB-11 带缓存的接口必须进 bust
```
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>这份目录结构里有<strong>七个组件在本站不存在</strong>，一处行为写反，还有一处是我上一轮自己说错的判断。</p>
<p>真正能落地的只有一件事：<code>/api/tags</code> 加边缘缓存并进清理清单。而这件事暴露的断言问题，比目录本身重要得多。</p>
<h2 id="先纠正我上一轮的那句话"><a class="h-anchor" href="#先纠正我上一轮的那句话">#</a>先纠正我上一轮的那句话</h2>
<p>上一轮我写「<code>/api/tags</code>、<code>/api/archive</code> 这两个接口不存在」。</p>
<p><strong>存在。</strong> <code>src/api.js:703</code> 和 <code>:708</code>。我当时的判断只覆盖了页面路径（<code>/tag</code>、<code>/archive</code>），没往 API 层看一眼就下了结论。</p>
<p>但两个接口的处境完全不同：</p>
<div class="table-wrap"><table><thead><tr><th>接口</th><th>谁在调</th><th>频率</th></tr></thead><tbody><tr><td><code>/api/tags</code></td><td><code>public/categories.html</code></td><td><strong>热路径</strong>。<code>/categories</code> 是静态壳原样返回（<code>env.ASSETS.fetch(&#39;/categories&#39;)</code> 不注入任何东西），标签云完全靠前端拉这个接口</td></tr><tr><td><code>/api/archive</code></td><td><code>public/archive.html</code></td><td><strong>冷路径</strong>。<code>/archive</code> 的 SSR 把数据一起吐进 <code>window.__ARCH__</code>，前端第一行是 `let DATA = window.<strong>ARCH</strong></td><td></td><td>null<code>，后面才有 </code>if (!DATA) return await load();` —— 只有 SSR 挂了才 fallback</td></tr></tbody></table></div>
<p>首页的标签栏也是同理：<code>if (ssrBars.tag) return;</code>，SSR 直出的 <code>&lt;!--TAGBAR--&gt;</code> 已经接住了。</p>
<p>所以材料第 4 步说的「挂 <code>/api/tags</code> 和 <code>/api/archive</code>」只对了一半 —— 而恰好是它没想到的那一半（<code>/api/tags</code>）才是真的。</p>
<h2 id="材料里不存在的七个组件"><a class="h-anchor" href="#材料里不存在的七个组件">#</a>材料里不存在的七个组件</h2>
<div class="table-wrap"><table><thead><tr><th>材料写的</th><th>本站实际</th></tr></thead><tbody><tr><td><code>app.ts</code> + Hono v4 <code>app.route()</code></td><td>零运行时依赖，<code>dependencies</code> 是空的。上一轮实测 <code>hono/tiny</code> gzip 5,984 B，本站 Worker gzip 99,129 B，引入即 +6.0%</td></tr><tr><td><code>auth/oauth.ts</code>：Device Flow</td><td><strong>没有 Device Flow</strong>。是标准授权码流程 + <code>state</code> cookie</td></tr><tr><td><code>auth/jwt.ts</code>：验签、<code>iss</code>/<code>aud</code>/<code>exp</code>、算法锁定</td><td><strong>不是 JWT</strong>。HMAC 两段 <code>p.s</code>，<code>parts.length !== 2</code> 直接判无效 —— 没有 header 段，也就没有 alg 可锁、没有 iss/aud 可校</td></tr><tr><td><code>types/env.ts</code>：含 KV、Ratelimit</td><td>binding 只有 <code>ASSETS</code> / <code>DB</code> / <code>BUCKET</code> / <code>AI</code> / <code>CF_VERSION_METADATA</code></td></tr><tr><td><code>__tests__/*.test.ts</code> + vitest</td><td>33 个 <code>.mjs</code> 断言脚本，<code>node scripts/xxx.mjs</code>，没有测试框架</td></tr><tr><td><code>/api/comment</code>、<code>/api/links</code>、<code>/api/auth</code></td><td>实际是 <code>/api/comments</code>、<code>/api/friends</code>、<code>/auth/github</code>（登录<strong>不在</strong> <code>/api</code> 下）</td></tr><tr><td><code>comments/honeypot.ts</code>：命中返回 200 假成功</td><td>返回 <strong>400</strong>（<code>api.js:1143</code>）。「不招供」指的是文案含糊，不是状态码撒谎</td></tr></tbody></table></div>
<p><code>links/check.ts</code> 那条「20 分钟一轮」是对的：<code>crons: [&quot;*/20 * * * *&quot;]</code>。</p>
<h2 id="md-js-不能搬进-src-features-posts-render-ts"><a class="h-anchor" href="#md-js-不能搬进-src-features-posts-render-ts">#</a><code>md.js</code> 不能搬进 <code>src/features/posts/render.ts</code></h2>
<p><code>public/md.js</code> 622 行，是<strong>双端共用</strong>的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">src/api.js:18      import { renderBody, ... } from &#39;../public/md.js&#39;;
src/cover.js:12    import { extractCover } from &#39;../public/md.js&#39;;
src/index.js:6     import { extractExcerpt, readingTime, renderBody, tocOf } from &#39;../public/md.js&#39;;
public/editor.html:311   import { renderMarkdown, ... } from &#39;/md.js&#39;;   ← 浏览器直接加载</code></pre></div>
<p>最后一行是关键：编辑器在浏览器里 <code>import &#39;/md.js&#39;</code>。文件搬进 <code>src/</code> 之后，浏览器那一端就 404 了。</p>
<p>顺带一提，「渲染器挤在入口里」也是概念混淆。<code>index.js</code> 那 2826 行不是渲染器，是<strong>各页面的布局拼装</strong>（55 个函数：首页、标签页、栏目页、归档、友链、系列、404、后台各页）。markdown 渲染本体早就在独立文件里。这和上一轮那条「TinyMCE 顶掉自研渲染器」属于同一类错误 —— 把编辑器、渲染器、页面拼装三件事混成一件。</p>
<h2 id="feature-之间不许互相-import-在本站直接冲突"><a class="h-anchor" href="#feature-之间不许互相-import-在本站直接冲突">#</a>「feature 之间不许互相 import」在本站直接冲突</h2>
<p>材料自己写了：「评论要读文章标题，就在 posts/service.ts 暴露一个查询函数，由 controller 调，别让 comments 直接摸 posts 的表」。</p>
<p>那句话的后半句才是真的边界 —— <strong>表所有权</strong>，不是目录所有权。包一层函数不改变依赖方向，只是让它看起来没有。</p>
<p>本站文章详情页在同一个渲染过程里要：文章本体、作者、标签、系列、相关文章、评论数。拆成两个 feature 之后，<code>posts/controller</code> 要调 <code>comments/service</code> 拿计数、调 <code>tags/service</code> 拿标签 —— 材料那条禁令立刻被违反，或者要再造三层转发。</p>
<p>真正合理的切法是按<strong>数据所有权</strong>切，不是按 URL 切。而本站只有一个人写代码，<code>route()</code> 里加一行分支比拆目录便宜两个数量级。</p>
<h2 id="这一轮真正修的两件"><a class="h-anchor" href="#这一轮真正修的两件">#</a>这一轮真正修的两件</h2>
<h3 id="一-排除测试目录-会造出一个盲区-p-034"><a class="h-anchor" href="#一-排除测试目录-会造出一个盲区-p-034">#</a>一、排除测试目录，会造出一个盲区（P-034）</h3>
<p>上一轮修的是「扫不到」（P-032）：四处 <code>readdirSync(srcDir).filter(.js)</code> 不递归，子目录里的裸权限判定 17/17 全绿。</p>
<p>递归修好之后，把测试放进 <code>src/</code> 就变成另一种故障。实测：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">mkdir</span> -p src/__tests__ &amp;&amp; <span class="tok-k">echo</span> <span class="tok-s">&#39;export const f = (u,p) =&gt; u.id === p.author_id || u.is_admin;&#39;</span> &gt; src/__tests__/a.spec.js
<span class="tok-k">node</span> scripts/test-auth-policy.mjs
<span class="tok-c"># → 17/18 passed，报 __tests__/a.spec.js:1</span></code></pre></div>
<p>同一时刻 <code>src/_probe/evil.js</code> 报的是真越权。两者在输出里长得一模一样。</p>
<p><strong>假红比假绿更危险</strong>：假绿让人以为有保护（至少还会怀疑）；假红让人去关断言 —— 而关断言的路径是「给它加个豁免」，一路加下去等于删掉。</p>
<p>修法是显式分家，而不是加豁免：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">const</span> NON_PRODUCT_DIRS = <span class="tok-k">new</span> <span class="tok-f">Set</span>([<span class="tok-s">&#39;__tests__&#39;</span>, <span class="tok-s">&#39;__mocks__&#39;</span>, <span class="tok-s">&#39;__fixtures__&#39;</span>, <span class="tok-s">&#39;test&#39;</span>, <span class="tok-s">&#39;tests&#39;</span>]);
<span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">isNonProduct</span>(rel) {
  <span class="tok-k">const</span> segs = <span class="tok-f">String</span>(rel).<span class="tok-f">split</span>(<span class="tok-s">&#39;/&#39;</span>);
  segs.<span class="tok-f">pop</span>();                                  <span class="tok-c">// 文件名不参与判断</span>
  <span class="tok-k">return</span> segs.<span class="tok-f">some</span>((s) =&gt; NON_PRODUCT_DIRS.<span class="tok-f">has</span>(s));
}</code></pre></div>
<p>但排除本身制造了盲区：<code>src/__tests__/</code> 从此不在四条扫描断言的视野里。所以配套一条 <code>AP-19</code> —— 它不看目录名，看 import 边：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-f">t</span>(<span class="tok-s">&#39;AP-19 产品代码不许 import 非产品目录&#39;</span>, () =&gt; {
  <span class="tok-k">const</span> leaks = <span class="tok-f">nonProductLeaks</span>(path.<span class="tok-f">join</span>(here, <span class="tok-s">&#39;..&#39;</span>));
  assert.<span class="tok-f">deepEqual</span>(leaks, [], <span class="tok-s">`产品代码引到了测试/夹具目录：\n${leaks.join(&#39;\n&#39;)}`</span>);
});</code></pre></div>
<p>注入验证：<code>utils.js</code> 顶部加 <code>export { assertOwner } from &#39;./__tests__/auth.spec.js&#39;</code> → <code>AP-19</code> 红，报 <code>utils.js:1</code>。</p>
<p>还有一处细节：<code>nativeSrcFiles()</code> 的排除逻辑<strong>故意重写一遍</strong>，不调 <code>isNonProduct()</code>。两套实现共用一个判据函数时，判据写错了两边一起错，互校就失去意义。</p>
<h3 id="二-api-tags-加缓存-同时必须进-bust-cb-11"><a class="h-anchor" href="#二-api-tags-加缓存-同时必须进-bust-cb-11">#</a>二、<code>/api/tags</code> 加缓存，同时必须进 bust（CB-11）</h3>
<p><code>json()</code> 的默认是 <code>cache-control: no-store</code> —— 这是给鉴权接口用的安全默认，<code>/api/tags</code> 一直吃这个默认。它没有用户维度（只查 <code>is_private = 0 AND hidden = 0</code>），每次打开 <code>/categories</code> 都打一次 D1 三表 JOIN。</p>
<p>改成复用页面那套口径：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">if</span> (path === <span class="tok-s">&#39;/tags&#39;</span> &amp;&amp; method === <span class="tok-s">&#39;GET&#39;</span>) {
  <span class="tok-k">return</span> <span class="tok-f">json</span>({ ok: <span class="tok-k">true</span>, tags: <span class="tok-k">await</span> <span class="tok-f">tagsData</span>(db) }, <span class="tok-n">200</span>, { <span class="tok-s">&#39;cache-control&#39;</span>: <span class="tok-f">pageCacheControl</span>() });
}</code></pre></div>
<p><code>pageCacheControl()</code> = <code>public, max-age=0, s-maxage=300, stale-while-revalidate=86400</code>。浏览器每次校验、边缘 5 分钟、过期后先给旧的。不另写数字，是为了让 <code>CB-09</code>（边缘头与 Worker 内口径一致）继续守得住。</p>
<p><strong>必须同一个 commit 加上清理</strong>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> paths = [<span class="tok-s">&#39;/&#39;</span>, <span class="tok-s">&#39;/archive&#39;</span>, <span class="tok-s">&#39;/categories&#39;</span>, <span class="tok-s">&#39;/series&#39;</span>, <span class="tok-s">&#39;/api/tags&#39;</span>];</code></pre></div>
<p>理由很具体：<code>/categories</code> 的 HTML 里<strong>根本没有标签数据</strong>（静态壳原样返回），只清那一页等于没清。</p>
<p>断言 <code>CB-11</code> 的判据做过两轮修正，两次都是我自己踩的坑：</p>
<p><strong>第一版</strong>只验「识别到的带缓存接口都在清理清单里」。问题是它在<strong>识别集为空时恒真</strong> —— 谁把 <code>pageCacheControl()</code> 删了，集合变空，红线自己消失了。这是 P-034 的同族：判据对空输入恒真，等于没有判据。改成写死预期集合：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> EXPECT_CACHED_GETS = [<span class="tok-s">&#39;/tags&#39;</span>];
<span class="tok-k">const</span> setMismatch = cachedGets.<span class="tok-f">sort</span>().<span class="tok-f">join</span>(<span class="tok-s">&#39;,&#39;</span>) !== EXPECT_CACHED_GETS.<span class="tok-f">sort</span>().<span class="tok-f">join</span>(<span class="tok-s">&#39;,&#39;</span>);</code></pre></div>
<p><strong>第二版</strong>直接比 <code>path</code> 和 bust 清单，结果把「已清」判成「没清」：分支里的 <code>path</code> 是<strong>剥掉 <code>/api</code> 前缀</strong>的（<code>handleApi</code> 第一行 <code>replace(/^\/api/, &#39;&#39;)</code>），而 bust 里写的是完整 URL。补上前缀还不够 —— 那是个隐含前提，得一起验：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> stripApi = /<span class="tok-k">const</span> path = url\.pathname\.replace\(\/\^\\\/api\/, <span class="tok-s">&#39;&#39;</span>\)/.<span class="tok-f">test</span>(api);</code></pre></div>
<p>哪天路由改成挂在根路径下，这条断言会自己报「前提已失效」，而不是静默永远通过。</p>
<p>注入验证两个方向：删掉 bust 里的 <code>/api/tags</code> → 红，报「这些接口缓存了但没清：/api/tags」；删掉 <code>pageCacheControl()</code> → 红，报「缓存接口集合变了：实际 [空]，预期 [/tags]」。</p>
<h2 id="明说的没做"><a class="h-anchor" href="#明说的没做">#</a>明说的没做</h2>
<ul><li><strong>没迁目录</strong>。七个不存在的组件是直接证据：这份结构是按 Hono + Drizzle + KV + vitest 那套写的，搬过来要先补齐它们。</li><li><strong><code>/api/archive</code> 不加缓存</strong>。冷路径，加了是给一条几乎不跑的路径加复杂度。</li><li><strong><code>/api/posts</code> 不加缓存</strong>。<code>?tag=&amp;cat=&amp;q=</code> 组合无穷，<code>?q=</code> 能被刷出无限条 key，清不干净 —— 和 <code>CB-04</code>「带 query 的页面根本不进缓存」是同一条理由。</li><li><strong>没重测首屏</strong>。这一轮的改动没部署，<code>check-live</code> 那四条仍然是红的。</li></ul>
<h2 id="复现条件"><a class="h-anchor" href="#复现条件">#</a>复现条件</h2>
<ul><li>环境：本机 Node 20+，无网络依赖</li><li>触发：<code>node scripts/test-auth-policy.mjs</code> / <code>node scripts/test-cache-bust.mjs</code></li><li>期望：<code>19/19</code> 与 <code>11/11</code>；实际：一致</li></ul>
<h2 id="断言代码"><a class="h-anchor" href="#断言代码">#</a>断言代码</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/test-auth-policy.mjs    <span class="tok-c"># AP-18 扫描覆盖 / AP-19 非产品目录不可被 import</span>
<span class="tok-k">node</span> scripts/test-cache-bust.mjs     <span class="tok-c"># CB-11 带缓存的接口必须进 bust</span></code></pre></div>', cover_body = '',
                 summary = '材料给的目录结构里七个组件本站不存在、蜜罐返回值写反（说 200 假成功，本站 400）、public/md.js 双端共用搬进 src/ 浏览器端就 404。排除测试目录解决了假红，却造出盲区——新增 AP-19 扫产品文件对非产品目录的 import。假红的终点是加豁免，假绿至少还会让人怀疑。', category = 'teardown',
                 published_at = '2027-09-15 01:00:00', updated_at = datetime('now')
  WHERE slug = 'src-restructure-false-red';

INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'src-restructure-false-red' AND t.name = 'testing';
INSERT INTO tags (name) VALUES ('debugging') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'src-restructure-false-red' AND t.name = 'debugging';
INSERT INTO tags (name) VALUES ('cache') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'src-restructure-false-red' AND t.name = 'cache';
INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('cache-key-host-normalization', '缓存键里唯一被请求头决定的，是 host', '## 结论

材料说「键一旦能被请求头、查询串或 cookie 直接决定，就是缓存投毒的入口」——这句对。但它接着给的整套方案（白名单拼键）在本站不成立，因为本站已经用了更彻底的一版：**带 query 的页面一律不进缓存**。

而它指对的方向，在本站碰巧命中一处真缺陷：**缓存键的 host 来自 Host 头**。

## 一、材料的技术主张，逐条核实

| 材料 | 核实结果 |
|---|---|
| `cache.put` 遇到 `Vary: *` 会抛错 | **对**。CF 文档原文列出三个抛错条件：非 GET 请求、206 响应、`Vary: *` |
| 「写错就是线上 500」 | **半对**。抛错对，500 不对 —— 取决于有没有 `try/catch`。本站 `edgePut` 有，所以最多静默不缓存 |
| `cache.put` / `cache.match` 不支持 `stale-while-revalidate` | **对**，文档明写。但本站仍往副本里写 `swr=86400` —— 那是给 **CF 边缘层**看的，Worker 内 `caches.default` 那层不认。两个层不是一回事，代码注释里写着 |
| `Vary: Accept-Encoding` | 本站**零 `Vary` 头**，也不该加：CF 自己按编码存变体；手动加之后 `cache.match(new Request(url))` 的请求不带这个头，匹配行为反而变模糊 |
| 白名单 + 值正则 + 排序 | **只解决了参数名无限，没解决参数值无限**（下节） |
| 断言 P-026~P-030 | **全部撞号**。本站 P-025 是 CSP 松紧、P-026 Cookie 属性、P-027 CORS、P-028 nonce、P-029 异步假绿、P-030 只认一种句式。已 35 条 |

## 二、白名单拼键，在本站会引入一个空间无限的洞

材料的值校验：

```ts
if (v !== null && /^[a-z0-9-]{1,32}$/i.test(v)) parts.push(`${k}=${v}`);
```

`page` 在白名单里，值是纯数字，正则通过。于是 `?page=1` 到 `?page=100000` **每一个都是合法缓存键**。它把「任意字符串能灌满」换成了「任意数字能灌满」，数量级没变。

要让这个方案成立，`page` 必须有上界 —— 而本站恰好**没有**（下一节）。

本站现在的策略是 `!url.search`：带 query 的页面根本不进缓存。代码注释里写了三条理由，第二条就是这条：

```
2) 能灌满。`?q=` 是任意字符串，任何爬虫刷一批不重复的搜索词
   就能往里塞无限条 200 页面，把配额换成垃圾。
```

还有一条材料没提的：**bust 现在是精确删除**。`caches.default.delete(url)` 立刻生效，发完文章刷新就是新的。材料的 KV 版本号方案要等 60 秒传播 —— 用「整批失效的便利」换「写后立刻可见」，对一天一篇的站点是明确的退步。

## 三、真正漏的那处：host 从 Host 头来

`caches.default` 的键是**完整 URL 字符串**，而这条 URL 的 origin 来自请求：

```js
// src/index.js
const url = new URL(request.url);       // ← origin 来自 Host 头
...
const hit = await edgeGet(url);          // 键：https://<Host>/<path>
await edgePut(url, res, EDGE_TTL);       // 同上
```

站点配了 `SITE_ORIGIN = "https://exia.de5.net"`，但这个常量只用于 canonical / og:image / RSS / sitemap，**缓存键不认它**。

后果有两个，第二个更隐蔽：

| 场景 | 结果 |
|---|---|
| 通过 `*.workers.dev` 访问同一篇 | 第二次独立渲染，**另存一条**。命中率减半 |
| 在 `workers.dev` 上发布文章 | `bust(url, ...)` → `bustPaths(url.origin, paths)` → 清的是 `workers.dev` 那套。主域名的缓存**一条没动**，读者要等 300 秒 |

上一轮刚修过「清了页面却没清 `/api/tags`」（P-031：清得不全）。这次是同一个形态，但维度从「清哪些路径」变成了「清哪个 origin」。

修法是一处：`route()` 里把 url 的 origin 归一化，下游全部自动受益。

```js
const reqUrl = new URL(request.url);
const url = new URL(reqUrl.pathname + reqUrl.search, siteOrigin(env, request));
```

`edgeGet` / `edgePut` / `bustPaths` / `handleApi` 用的都是这个 `url`，一次改完。`SITE_ORIGIN` 没配时 `siteOrigin` 回落到请求 origin，行为不变。

断言 `CB-12` 看三件事接没接上，而不是「源码里有没有 `siteOrigin`」：

```js
const keyHostFixed = /const url = new URL\(\s*reqUrl\.pathname \+ reqUrl\.search,\s*siteOrigin\(env, request\)\s*\)/.test(routeHead);
const edgeUsesUrl = /edgeGet\(url\)/.test(idx) && /edgePut\(url,/.test(idx);
const noRawHostKey = !/edge(?:Get|Put)\(\s*new URL\(request\.url\)/.test(idx);
```

注入验证：把 `url` 改回 `new URL(request.url)` → 红，报「多域名会各存一套」。

## 四、顺着「值域」查下去，找到一个 200 的静默故障

材料反复强调「值正则校验（防键注入）」，但它只谈注入，没谈**上界**。本站的上界缺口在这儿：

```js
// 修改前
const page = Math.max(1, parseInt(url.searchParams.get(''page'') || ''1'', 10) || 1);
```

只夹下界。`parseInt(''999999999999999999999'')` 得到 `1e21`，`offset = (page-1) * 10` 变成 `1e22` —— 超出 int64。

实测：

```bash
node --input-type=module -e "
import { DatabaseSync } from ''node:sqlite'';
const db = new DatabaseSync('':memory:'');
db.exec(''create table t(a)'');
db.prepare(''select * from t limit 10 offset ?'').all(1e22);
"
# → datatype mismatch
```

D1 同样报错。而 SSR 的 `listQuery` 把异常兜成 `data: null`，`applyList` 见到 null 就填 `SKELETON`：

```js
function applyList(body, res) {
  if (!res.data) return { body: body.replace(''<!--LIST-->'', SKELETON), list: null };
```

**读者看到的是一张永远「加载中」的骨架屏，状态码 200。** 没有 500、没有错误文案、日志里只有一行 `console.error(''list ssr failed'', e)`。爬虫抓到一张空页。

更麻烦的是这段解析**写了两遍**：`utils.pageParams` 和 `index.listParams`，两处都只夹下界。

修法三条：

```js
export const MAX_PAGE = 10000;

export function pageParams(url, defSize = 10) {
  const rawPage = parseInt(url.searchParams.get(''page'') ?? '''', 10);
  const page = Number.isFinite(rawPage) ? Math.min(MAX_PAGE, Math.max(1, rawPage)) : 1;
  const rawSize = parseInt(url.searchParams.get(''size'') ?? '''', 10);
  const size = Number.isFinite(rawSize) ? Math.min(50, Math.max(1, rawSize)) : defSize;
  return { page, size, offset: (page - 1) * size };
}
```

1. `MAX_PAGE = 10000`（× 50 = 50 万条，够任何个人站用到废弃）。
2. `index.listParams` 删掉自己的解析，改调 `pageParams(url).page`。
3. 顺手把 `n || 默认值` 换成 `Number.isFinite`：原来 `size=0` 落回默认 10、`size=-5` 被夹到 1 —— 同样是非法输入，两种结果。

断言 `QP-01~05`：

| 编号 | 内容 |
|---|---|
| QP-01 | 超大 page 的 offset 必须是安全整数（实测 `1e21`/`MAX_SAFE_INTEGER` 等四种输入） |
| QP-02 | 负数 / 非数字 / 空值 / `0` / `Infinity` 一律回落第 1 页 |
| QP-03 | size 上下界，且 `size=0` 与 `size=-5` 走同一条路 |
| QP-04 | `(MAX_PAGE-1) × 50` 本身不越界（防有人把常量调到 `Number.MAX_SAFE_INTEGER`） |
| QP-05 | 元断言：`src/` 里除 `utils.js` 外不许再出现「从 searchParams 取 page 再转数字」 |

注入验证：`MAX_PAGE` 改成 `Number.MAX_SAFE_INTEGER` → `QP-01`+`QP-04` 双红；`index.js` 恢复裸解析 → `QP-05` 红并报 `index.js:1579`。

## 五、明说的没做

- **没做白名单拼键**。`/tag/x?page=2` 仍然不进缓存。要让它们进，得先解决 `page` 值域 + 清理清单两件事，而收益是「第 2 页每秒几十个请求变几十个」—— 本站没有这个量。
- **没加 `X-Cache` 头**。Worker 只看得到 `caches.default` 这一层，CF 边缘层那部分它感知不到。加一个只反映内层的头，读者会误以为边缘全 MISS。
- **没加 `Vary`**。零 Vary 是当前状态，也是正确状态。
- **没重测首屏**。本轮改动没部署，`check-live` 四条仍红。

## 复现条件

- 环境：Node 22+（`node:sqlite` 的 `DatabaseSync`），无网络
- 触发：`node scripts/test-cache-bust.mjs` / `node scripts/test-query-params.mjs`
- 期望：`12/12` 与 `5/5`；实际：一致

## 断言代码

```bash
node scripts/test-cache-bust.mjs      # CB-12 缓存键的 host 不跟 Host 头走
node scripts/test-query-params.mjs    # QP-01~05 分页参数的值域边界
```
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>材料说「键一旦能被请求头、查询串或 cookie 直接决定，就是缓存投毒的入口」——这句对。但它接着给的整套方案（白名单拼键）在本站不成立，因为本站已经用了更彻底的一版：<strong>带 query 的页面一律不进缓存</strong>。</p>
<p>而它指对的方向，在本站碰巧命中一处真缺陷：<strong>缓存键的 host 来自 Host 头</strong>。</p>
<h2 id="一-材料的技术主张-逐条核实"><a class="h-anchor" href="#一-材料的技术主张-逐条核实">#</a>一、材料的技术主张，逐条核实</h2>
<div class="table-wrap"><table><thead><tr><th>材料</th><th>核实结果</th></tr></thead><tbody><tr><td><code>cache.put</code> 遇到 <code>Vary: *</code> 会抛错</td><td><strong>对</strong>。CF 文档原文列出三个抛错条件：非 GET 请求、206 响应、<code>Vary: *</code></td></tr><tr><td>「写错就是线上 500」</td><td><strong>半对</strong>。抛错对，500 不对 —— 取决于有没有 <code>try/catch</code>。本站 <code>edgePut</code> 有，所以最多静默不缓存</td></tr><tr><td><code>cache.put</code> / <code>cache.match</code> 不支持 <code>stale-while-revalidate</code></td><td><strong>对</strong>，文档明写。但本站仍往副本里写 <code>swr=86400</code> —— 那是给 <strong>CF 边缘层</strong>看的，Worker 内 <code>caches.default</code> 那层不认。两个层不是一回事，代码注释里写着</td></tr><tr><td><code>Vary: Accept-Encoding</code></td><td>本站<strong>零 <code>Vary</code> 头</strong>，也不该加：CF 自己按编码存变体；手动加之后 <code>cache.match(new Request(url))</code> 的请求不带这个头，匹配行为反而变模糊</td></tr><tr><td>白名单 + 值正则 + 排序</td><td><strong>只解决了参数名无限，没解决参数值无限</strong>（下节）</td></tr><tr><td>断言 P-026~P-030</td><td><strong>全部撞号</strong>。本站 P-025 是 CSP 松紧、P-026 Cookie 属性、P-027 CORS、P-028 nonce、P-029 异步假绿、P-030 只认一种句式。已 35 条</td></tr></tbody></table></div>
<h2 id="二-白名单拼键-在本站会引入一个空间无限的洞"><a class="h-anchor" href="#二-白名单拼键-在本站会引入一个空间无限的洞">#</a>二、白名单拼键，在本站会引入一个空间无限的洞</h2>
<p>材料的值校验：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">ts</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-ts"><span class="tok-k">if</span> (v !== <span class="tok-k">null</span> &amp;&amp; /^[a-z0-<span class="tok-n">9</span>-]{<span class="tok-n">1</span>,<span class="tok-n">32</span>}$/i.<span class="tok-f">test</span>(v)) parts.<span class="tok-f">push</span>(<span class="tok-s">`${k}=${v}`</span>);</code></pre></div>
<p><code>page</code> 在白名单里，值是纯数字，正则通过。于是 <code>?page=1</code> 到 <code>?page=100000</code> <strong>每一个都是合法缓存键</strong>。它把「任意字符串能灌满」换成了「任意数字能灌满」，数量级没变。</p>
<p>要让这个方案成立，<code>page</code> 必须有上界 —— 而本站恰好<strong>没有</strong>（下一节）。</p>
<p>本站现在的策略是 <code>!url.search</code>：带 query 的页面根本不进缓存。代码注释里写了三条理由，第二条就是这条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">2) 能灌满。`?q=` 是任意字符串，任何爬虫刷一批不重复的搜索词
   就能往里塞无限条 200 页面，把配额换成垃圾。</code></pre></div>
<p>还有一条材料没提的：<strong>bust 现在是精确删除</strong>。<code>caches.default.delete(url)</code> 立刻生效，发完文章刷新就是新的。材料的 KV 版本号方案要等 60 秒传播 —— 用「整批失效的便利」换「写后立刻可见」，对一天一篇的站点是明确的退步。</p>
<h2 id="三-真正漏的那处-host-从-host-头来"><a class="h-anchor" href="#三-真正漏的那处-host-从-host-头来">#</a>三、真正漏的那处：host 从 Host 头来</h2>
<p><code>caches.default</code> 的键是<strong>完整 URL 字符串</strong>，而这条 URL 的 origin 来自请求：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/index.js</span>
<span class="tok-k">const</span> url = <span class="tok-k">new</span> <span class="tok-f">URL</span>(request.url);       <span class="tok-c">// ← origin 来自 Host 头</span>
...
<span class="tok-k">const</span> hit = <span class="tok-k">await</span> <span class="tok-f">edgeGet</span>(url);          <span class="tok-c">// 键：https://&lt;Host&gt;/&lt;path&gt;</span>
<span class="tok-k">await</span> <span class="tok-f">edgePut</span>(url, res, EDGE_TTL);       <span class="tok-c">// 同上</span></code></pre></div>
<p>站点配了 <code>SITE_ORIGIN = &quot;https://exia.de5.net&quot;</code>，但这个常量只用于 canonical / og:image / RSS / sitemap，<strong>缓存键不认它</strong>。</p>
<p>后果有两个，第二个更隐蔽：</p>
<div class="table-wrap"><table><thead><tr><th>场景</th><th>结果</th></tr></thead><tbody><tr><td>通过 <code>*.workers.dev</code> 访问同一篇</td><td>第二次独立渲染，<strong>另存一条</strong>。命中率减半</td></tr><tr><td>在 <code>workers.dev</code> 上发布文章</td><td><code>bust(url, ...)</code> → <code>bustPaths(url.origin, paths)</code> → 清的是 <code>workers.dev</code> 那套。主域名的缓存<strong>一条没动</strong>，读者要等 300 秒</td></tr></tbody></table></div>
<p>上一轮刚修过「清了页面却没清 <code>/api/tags</code>」（P-031：清得不全）。这次是同一个形态，但维度从「清哪些路径」变成了「清哪个 origin」。</p>
<p>修法是一处：<code>route()</code> 里把 url 的 origin 归一化，下游全部自动受益。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> reqUrl = <span class="tok-k">new</span> <span class="tok-f">URL</span>(request.url);
<span class="tok-k">const</span> url = <span class="tok-k">new</span> <span class="tok-f">URL</span>(reqUrl.pathname + reqUrl.search, <span class="tok-f">siteOrigin</span>(env, request));</code></pre></div>
<p><code>edgeGet</code> / <code>edgePut</code> / <code>bustPaths</code> / <code>handleApi</code> 用的都是这个 <code>url</code>，一次改完。<code>SITE_ORIGIN</code> 没配时 <code>siteOrigin</code> 回落到请求 origin，行为不变。</p>
<p>断言 <code>CB-12</code> 看三件事接没接上，而不是「源码里有没有 <code>siteOrigin</code>」：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> keyHostFixed = /<span class="tok-k">const</span> url = <span class="tok-k">new</span> URL\(\s*reqUrl\.pathname \+ reqUrl\.search,\s*siteOrigin\(env, request\)\s*\)/.<span class="tok-f">test</span>(routeHead);
<span class="tok-k">const</span> edgeUsesUrl = /edgeGet\(url\)/.<span class="tok-f">test</span>(idx) &amp;&amp; /edgePut\(url,/.<span class="tok-f">test</span>(idx);
<span class="tok-k">const</span> noRawHostKey = !/<span class="tok-f">edge</span>(?:Get|Put)\(\s*<span class="tok-k">new</span> URL\(request\.url\)/.<span class="tok-f">test</span>(idx);</code></pre></div>
<p>注入验证：把 <code>url</code> 改回 <code>new URL(request.url)</code> → 红，报「多域名会各存一套」。</p>
<h2 id="四-顺着-值域-查下去-找到一个-200-的静默故障"><a class="h-anchor" href="#四-顺着-值域-查下去-找到一个-200-的静默故障">#</a>四、顺着「值域」查下去，找到一个 200 的静默故障</h2>
<p>材料反复强调「值正则校验（防键注入）」，但它只谈注入，没谈<strong>上界</strong>。本站的上界缺口在这儿：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 修改前</span>
<span class="tok-k">const</span> page = Math.<span class="tok-f">max</span>(<span class="tok-n">1</span>, <span class="tok-f">parseInt</span>(url.searchParams.<span class="tok-k">get</span>(<span class="tok-s">&#39;page&#39;</span>) || <span class="tok-s">&#39;1&#39;</span>, <span class="tok-n">10</span>) || <span class="tok-n">1</span>);</code></pre></div>
<p>只夹下界。<code>parseInt(&#39;999999999999999999999&#39;)</code> 得到 <code>1e21</code>，<code>offset = (page-1) * 10</code> 变成 <code>1e22</code> —— 超出 int64。</p>
<p>实测：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> --input-type=module -e &quot;
import { DatabaseSync } from <span class="tok-s">&#39;node:sqlite&#39;</span>;
const db = new <span class="tok-f">DatabaseSync</span>(<span class="tok-s">&#39;:memory:&#39;</span>);
db.<span class="tok-f">exec</span>(<span class="tok-s">&#39;create table t(a)&#39;</span>);
db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;select * from t limit 10 offset ?&#39;</span>).<span class="tok-f">all</span>(<span class="tok-n">1e22</span>);
&quot;
<span class="tok-c"># → datatype mismatch</span></code></pre></div>
<p>D1 同样报错。而 SSR 的 <code>listQuery</code> 把异常兜成 <code>data: null</code>，<code>applyList</code> 见到 null 就填 <code>SKELETON</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">function</span> <span class="tok-f">applyList</span>(body, res) {
  <span class="tok-k">if</span> (!res.data) <span class="tok-k">return</span> { body: body.<span class="tok-f">replace</span>(<span class="tok-s">&#39;&lt;!--LIST--&gt;&#39;</span>, SKELETON), list: <span class="tok-k">null</span> };</code></pre></div>
<p><strong>读者看到的是一张永远「加载中」的骨架屏，状态码 200。</strong> 没有 500、没有错误文案、日志里只有一行 <code>console.error(&#39;list ssr failed&#39;, e)</code>。爬虫抓到一张空页。</p>
<p>更麻烦的是这段解析<strong>写了两遍</strong>：<code>utils.pageParams</code> 和 <code>index.listParams</code>，两处都只夹下界。</p>
<p>修法三条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">const</span> MAX_PAGE = <span class="tok-n">10000</span>;

<span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">pageParams</span>(url, defSize = <span class="tok-n">10</span>) {
  <span class="tok-k">const</span> rawPage = <span class="tok-f">parseInt</span>(url.searchParams.<span class="tok-k">get</span>(<span class="tok-s">&#39;page&#39;</span>) ?? <span class="tok-s">&#39;&#39;</span>, <span class="tok-n">10</span>);
  <span class="tok-k">const</span> page = Number.<span class="tok-f">isFinite</span>(rawPage) ? Math.<span class="tok-f">min</span>(MAX_PAGE, Math.<span class="tok-f">max</span>(<span class="tok-n">1</span>, rawPage)) : <span class="tok-n">1</span>;
  <span class="tok-k">const</span> rawSize = <span class="tok-f">parseInt</span>(url.searchParams.<span class="tok-k">get</span>(<span class="tok-s">&#39;size&#39;</span>) ?? <span class="tok-s">&#39;&#39;</span>, <span class="tok-n">10</span>);
  <span class="tok-k">const</span> size = Number.<span class="tok-f">isFinite</span>(rawSize) ? Math.<span class="tok-f">min</span>(<span class="tok-n">50</span>, Math.<span class="tok-f">max</span>(<span class="tok-n">1</span>, rawSize)) : defSize;
  <span class="tok-k">return</span> { page, size, offset: (page - <span class="tok-n">1</span>) * size };
}</code></pre></div>
<ol><li><code>MAX_PAGE = 10000</code>（× 50 = 50 万条，够任何个人站用到废弃）。</li><li><code>index.listParams</code> 删掉自己的解析，改调 <code>pageParams(url).page</code>。</li><li>顺手把 <code>n || 默认值</code> 换成 <code>Number.isFinite</code>：原来 <code>size=0</code> 落回默认 10、<code>size=-5</code> 被夹到 1 —— 同样是非法输入，两种结果。</li></ol>
<p>断言 <code>QP-01~05</code>：</p>
<div class="table-wrap"><table><thead><tr><th>编号</th><th>内容</th></tr></thead><tbody><tr><td>QP-01</td><td>超大 page 的 offset 必须是安全整数（实测 <code>1e21</code>/<code>MAX_SAFE_INTEGER</code> 等四种输入）</td></tr><tr><td>QP-02</td><td>负数 / 非数字 / 空值 / <code>0</code> / <code>Infinity</code> 一律回落第 1 页</td></tr><tr><td>QP-03</td><td>size 上下界，且 <code>size=0</code> 与 <code>size=-5</code> 走同一条路</td></tr><tr><td>QP-04</td><td><code>(MAX_PAGE-1) × 50</code> 本身不越界（防有人把常量调到 <code>Number.MAX_SAFE_INTEGER</code>）</td></tr><tr><td>QP-05</td><td>元断言：<code>src/</code> 里除 <code>utils.js</code> 外不许再出现「从 searchParams 取 page 再转数字」</td></tr></tbody></table></div>
<p>注入验证：<code>MAX_PAGE</code> 改成 <code>Number.MAX_SAFE_INTEGER</code> → <code>QP-01</code>+<code>QP-04</code> 双红；<code>index.js</code> 恢复裸解析 → <code>QP-05</code> 红并报 <code>index.js:1579</code>。</p>
<h2 id="五-明说的没做"><a class="h-anchor" href="#五-明说的没做">#</a>五、明说的没做</h2>
<ul><li><strong>没做白名单拼键</strong>。<code>/tag/x?page=2</code> 仍然不进缓存。要让它们进，得先解决 <code>page</code> 值域 + 清理清单两件事，而收益是「第 2 页每秒几十个请求变几十个」—— 本站没有这个量。</li><li><strong>没加 <code>X-Cache</code> 头</strong>。Worker 只看得到 <code>caches.default</code> 这一层，CF 边缘层那部分它感知不到。加一个只反映内层的头，读者会误以为边缘全 MISS。</li><li><strong>没加 <code>Vary</code></strong>。零 Vary 是当前状态，也是正确状态。</li><li><strong>没重测首屏</strong>。本轮改动没部署，<code>check-live</code> 四条仍红。</li></ul>
<h2 id="复现条件"><a class="h-anchor" href="#复现条件">#</a>复现条件</h2>
<ul><li>环境：Node 22+（<code>node:sqlite</code> 的 <code>DatabaseSync</code>），无网络</li><li>触发：<code>node scripts/test-cache-bust.mjs</code> / <code>node scripts/test-query-params.mjs</code></li><li>期望：<code>12/12</code> 与 <code>5/5</code>；实际：一致</li></ul>
<h2 id="断言代码"><a class="h-anchor" href="#断言代码">#</a>断言代码</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/test-cache-bust.mjs      <span class="tok-c"># CB-12 缓存键的 host 不跟 Host 头走</span>
<span class="tok-k">node</span> scripts/test-query-params.mjs    <span class="tok-c"># QP-01~05 分页参数的值域边界</span></code></pre></div>', '', 'teardown', '材料的白名单只解决参数名无限、没解决值域无限（page=1..100000 每个都是合法键）；本站 bust 是精确删除立刻生效，KV 版本号要 60 秒传播。真问题：缓存键的 origin 来自 Host 头，配了 SITE_ORIGIN 但键不认它，两个域名两套缓存、bust 只清一套；?page=1e21 让列表页变成 200 的骨架屏。',
        '', 0, 0, 0, 1, '2027-09-22 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '缓存键里唯一被请求头决定的，是 host', content = '## 结论

材料说「键一旦能被请求头、查询串或 cookie 直接决定，就是缓存投毒的入口」——这句对。但它接着给的整套方案（白名单拼键）在本站不成立，因为本站已经用了更彻底的一版：**带 query 的页面一律不进缓存**。

而它指对的方向，在本站碰巧命中一处真缺陷：**缓存键的 host 来自 Host 头**。

## 一、材料的技术主张，逐条核实

| 材料 | 核实结果 |
|---|---|
| `cache.put` 遇到 `Vary: *` 会抛错 | **对**。CF 文档原文列出三个抛错条件：非 GET 请求、206 响应、`Vary: *` |
| 「写错就是线上 500」 | **半对**。抛错对，500 不对 —— 取决于有没有 `try/catch`。本站 `edgePut` 有，所以最多静默不缓存 |
| `cache.put` / `cache.match` 不支持 `stale-while-revalidate` | **对**，文档明写。但本站仍往副本里写 `swr=86400` —— 那是给 **CF 边缘层**看的，Worker 内 `caches.default` 那层不认。两个层不是一回事，代码注释里写着 |
| `Vary: Accept-Encoding` | 本站**零 `Vary` 头**，也不该加：CF 自己按编码存变体；手动加之后 `cache.match(new Request(url))` 的请求不带这个头，匹配行为反而变模糊 |
| 白名单 + 值正则 + 排序 | **只解决了参数名无限，没解决参数值无限**（下节） |
| 断言 P-026~P-030 | **全部撞号**。本站 P-025 是 CSP 松紧、P-026 Cookie 属性、P-027 CORS、P-028 nonce、P-029 异步假绿、P-030 只认一种句式。已 35 条 |

## 二、白名单拼键，在本站会引入一个空间无限的洞

材料的值校验：

```ts
if (v !== null && /^[a-z0-9-]{1,32}$/i.test(v)) parts.push(`${k}=${v}`);
```

`page` 在白名单里，值是纯数字，正则通过。于是 `?page=1` 到 `?page=100000` **每一个都是合法缓存键**。它把「任意字符串能灌满」换成了「任意数字能灌满」，数量级没变。

要让这个方案成立，`page` 必须有上界 —— 而本站恰好**没有**（下一节）。

本站现在的策略是 `!url.search`：带 query 的页面根本不进缓存。代码注释里写了三条理由，第二条就是这条：

```
2) 能灌满。`?q=` 是任意字符串，任何爬虫刷一批不重复的搜索词
   就能往里塞无限条 200 页面，把配额换成垃圾。
```

还有一条材料没提的：**bust 现在是精确删除**。`caches.default.delete(url)` 立刻生效，发完文章刷新就是新的。材料的 KV 版本号方案要等 60 秒传播 —— 用「整批失效的便利」换「写后立刻可见」，对一天一篇的站点是明确的退步。

## 三、真正漏的那处：host 从 Host 头来

`caches.default` 的键是**完整 URL 字符串**，而这条 URL 的 origin 来自请求：

```js
// src/index.js
const url = new URL(request.url);       // ← origin 来自 Host 头
...
const hit = await edgeGet(url);          // 键：https://<Host>/<path>
await edgePut(url, res, EDGE_TTL);       // 同上
```

站点配了 `SITE_ORIGIN = "https://exia.de5.net"`，但这个常量只用于 canonical / og:image / RSS / sitemap，**缓存键不认它**。

后果有两个，第二个更隐蔽：

| 场景 | 结果 |
|---|---|
| 通过 `*.workers.dev` 访问同一篇 | 第二次独立渲染，**另存一条**。命中率减半 |
| 在 `workers.dev` 上发布文章 | `bust(url, ...)` → `bustPaths(url.origin, paths)` → 清的是 `workers.dev` 那套。主域名的缓存**一条没动**，读者要等 300 秒 |

上一轮刚修过「清了页面却没清 `/api/tags`」（P-031：清得不全）。这次是同一个形态，但维度从「清哪些路径」变成了「清哪个 origin」。

修法是一处：`route()` 里把 url 的 origin 归一化，下游全部自动受益。

```js
const reqUrl = new URL(request.url);
const url = new URL(reqUrl.pathname + reqUrl.search, siteOrigin(env, request));
```

`edgeGet` / `edgePut` / `bustPaths` / `handleApi` 用的都是这个 `url`，一次改完。`SITE_ORIGIN` 没配时 `siteOrigin` 回落到请求 origin，行为不变。

断言 `CB-12` 看三件事接没接上，而不是「源码里有没有 `siteOrigin`」：

```js
const keyHostFixed = /const url = new URL\(\s*reqUrl\.pathname \+ reqUrl\.search,\s*siteOrigin\(env, request\)\s*\)/.test(routeHead);
const edgeUsesUrl = /edgeGet\(url\)/.test(idx) && /edgePut\(url,/.test(idx);
const noRawHostKey = !/edge(?:Get|Put)\(\s*new URL\(request\.url\)/.test(idx);
```

注入验证：把 `url` 改回 `new URL(request.url)` → 红，报「多域名会各存一套」。

## 四、顺着「值域」查下去，找到一个 200 的静默故障

材料反复强调「值正则校验（防键注入）」，但它只谈注入，没谈**上界**。本站的上界缺口在这儿：

```js
// 修改前
const page = Math.max(1, parseInt(url.searchParams.get(''page'') || ''1'', 10) || 1);
```

只夹下界。`parseInt(''999999999999999999999'')` 得到 `1e21`，`offset = (page-1) * 10` 变成 `1e22` —— 超出 int64。

实测：

```bash
node --input-type=module -e "
import { DatabaseSync } from ''node:sqlite'';
const db = new DatabaseSync('':memory:'');
db.exec(''create table t(a)'');
db.prepare(''select * from t limit 10 offset ?'').all(1e22);
"
# → datatype mismatch
```

D1 同样报错。而 SSR 的 `listQuery` 把异常兜成 `data: null`，`applyList` 见到 null 就填 `SKELETON`：

```js
function applyList(body, res) {
  if (!res.data) return { body: body.replace(''<!--LIST-->'', SKELETON), list: null };
```

**读者看到的是一张永远「加载中」的骨架屏，状态码 200。** 没有 500、没有错误文案、日志里只有一行 `console.error(''list ssr failed'', e)`。爬虫抓到一张空页。

更麻烦的是这段解析**写了两遍**：`utils.pageParams` 和 `index.listParams`，两处都只夹下界。

修法三条：

```js
export const MAX_PAGE = 10000;

export function pageParams(url, defSize = 10) {
  const rawPage = parseInt(url.searchParams.get(''page'') ?? '''', 10);
  const page = Number.isFinite(rawPage) ? Math.min(MAX_PAGE, Math.max(1, rawPage)) : 1;
  const rawSize = parseInt(url.searchParams.get(''size'') ?? '''', 10);
  const size = Number.isFinite(rawSize) ? Math.min(50, Math.max(1, rawSize)) : defSize;
  return { page, size, offset: (page - 1) * size };
}
```

1. `MAX_PAGE = 10000`（× 50 = 50 万条，够任何个人站用到废弃）。
2. `index.listParams` 删掉自己的解析，改调 `pageParams(url).page`。
3. 顺手把 `n || 默认值` 换成 `Number.isFinite`：原来 `size=0` 落回默认 10、`size=-5` 被夹到 1 —— 同样是非法输入，两种结果。

断言 `QP-01~05`：

| 编号 | 内容 |
|---|---|
| QP-01 | 超大 page 的 offset 必须是安全整数（实测 `1e21`/`MAX_SAFE_INTEGER` 等四种输入） |
| QP-02 | 负数 / 非数字 / 空值 / `0` / `Infinity` 一律回落第 1 页 |
| QP-03 | size 上下界，且 `size=0` 与 `size=-5` 走同一条路 |
| QP-04 | `(MAX_PAGE-1) × 50` 本身不越界（防有人把常量调到 `Number.MAX_SAFE_INTEGER`） |
| QP-05 | 元断言：`src/` 里除 `utils.js` 外不许再出现「从 searchParams 取 page 再转数字」 |

注入验证：`MAX_PAGE` 改成 `Number.MAX_SAFE_INTEGER` → `QP-01`+`QP-04` 双红；`index.js` 恢复裸解析 → `QP-05` 红并报 `index.js:1579`。

## 五、明说的没做

- **没做白名单拼键**。`/tag/x?page=2` 仍然不进缓存。要让它们进，得先解决 `page` 值域 + 清理清单两件事，而收益是「第 2 页每秒几十个请求变几十个」—— 本站没有这个量。
- **没加 `X-Cache` 头**。Worker 只看得到 `caches.default` 这一层，CF 边缘层那部分它感知不到。加一个只反映内层的头，读者会误以为边缘全 MISS。
- **没加 `Vary`**。零 Vary 是当前状态，也是正确状态。
- **没重测首屏**。本轮改动没部署，`check-live` 四条仍红。

## 复现条件

- 环境：Node 22+（`node:sqlite` 的 `DatabaseSync`），无网络
- 触发：`node scripts/test-cache-bust.mjs` / `node scripts/test-query-params.mjs`
- 期望：`12/12` 与 `5/5`；实际：一致

## 断言代码

```bash
node scripts/test-cache-bust.mjs      # CB-12 缓存键的 host 不跟 Host 头走
node scripts/test-query-params.mjs    # QP-01~05 分页参数的值域边界
```
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>材料说「键一旦能被请求头、查询串或 cookie 直接决定，就是缓存投毒的入口」——这句对。但它接着给的整套方案（白名单拼键）在本站不成立，因为本站已经用了更彻底的一版：<strong>带 query 的页面一律不进缓存</strong>。</p>
<p>而它指对的方向，在本站碰巧命中一处真缺陷：<strong>缓存键的 host 来自 Host 头</strong>。</p>
<h2 id="一-材料的技术主张-逐条核实"><a class="h-anchor" href="#一-材料的技术主张-逐条核实">#</a>一、材料的技术主张，逐条核实</h2>
<div class="table-wrap"><table><thead><tr><th>材料</th><th>核实结果</th></tr></thead><tbody><tr><td><code>cache.put</code> 遇到 <code>Vary: *</code> 会抛错</td><td><strong>对</strong>。CF 文档原文列出三个抛错条件：非 GET 请求、206 响应、<code>Vary: *</code></td></tr><tr><td>「写错就是线上 500」</td><td><strong>半对</strong>。抛错对，500 不对 —— 取决于有没有 <code>try/catch</code>。本站 <code>edgePut</code> 有，所以最多静默不缓存</td></tr><tr><td><code>cache.put</code> / <code>cache.match</code> 不支持 <code>stale-while-revalidate</code></td><td><strong>对</strong>，文档明写。但本站仍往副本里写 <code>swr=86400</code> —— 那是给 <strong>CF 边缘层</strong>看的，Worker 内 <code>caches.default</code> 那层不认。两个层不是一回事，代码注释里写着</td></tr><tr><td><code>Vary: Accept-Encoding</code></td><td>本站<strong>零 <code>Vary</code> 头</strong>，也不该加：CF 自己按编码存变体；手动加之后 <code>cache.match(new Request(url))</code> 的请求不带这个头，匹配行为反而变模糊</td></tr><tr><td>白名单 + 值正则 + 排序</td><td><strong>只解决了参数名无限，没解决参数值无限</strong>（下节）</td></tr><tr><td>断言 P-026~P-030</td><td><strong>全部撞号</strong>。本站 P-025 是 CSP 松紧、P-026 Cookie 属性、P-027 CORS、P-028 nonce、P-029 异步假绿、P-030 只认一种句式。已 35 条</td></tr></tbody></table></div>
<h2 id="二-白名单拼键-在本站会引入一个空间无限的洞"><a class="h-anchor" href="#二-白名单拼键-在本站会引入一个空间无限的洞">#</a>二、白名单拼键，在本站会引入一个空间无限的洞</h2>
<p>材料的值校验：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">ts</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-ts"><span class="tok-k">if</span> (v !== <span class="tok-k">null</span> &amp;&amp; /^[a-z0-<span class="tok-n">9</span>-]{<span class="tok-n">1</span>,<span class="tok-n">32</span>}$/i.<span class="tok-f">test</span>(v)) parts.<span class="tok-f">push</span>(<span class="tok-s">`${k}=${v}`</span>);</code></pre></div>
<p><code>page</code> 在白名单里，值是纯数字，正则通过。于是 <code>?page=1</code> 到 <code>?page=100000</code> <strong>每一个都是合法缓存键</strong>。它把「任意字符串能灌满」换成了「任意数字能灌满」，数量级没变。</p>
<p>要让这个方案成立，<code>page</code> 必须有上界 —— 而本站恰好<strong>没有</strong>（下一节）。</p>
<p>本站现在的策略是 <code>!url.search</code>：带 query 的页面根本不进缓存。代码注释里写了三条理由，第二条就是这条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">2) 能灌满。`?q=` 是任意字符串，任何爬虫刷一批不重复的搜索词
   就能往里塞无限条 200 页面，把配额换成垃圾。</code></pre></div>
<p>还有一条材料没提的：<strong>bust 现在是精确删除</strong>。<code>caches.default.delete(url)</code> 立刻生效，发完文章刷新就是新的。材料的 KV 版本号方案要等 60 秒传播 —— 用「整批失效的便利」换「写后立刻可见」，对一天一篇的站点是明确的退步。</p>
<h2 id="三-真正漏的那处-host-从-host-头来"><a class="h-anchor" href="#三-真正漏的那处-host-从-host-头来">#</a>三、真正漏的那处：host 从 Host 头来</h2>
<p><code>caches.default</code> 的键是<strong>完整 URL 字符串</strong>，而这条 URL 的 origin 来自请求：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/index.js</span>
<span class="tok-k">const</span> url = <span class="tok-k">new</span> <span class="tok-f">URL</span>(request.url);       <span class="tok-c">// ← origin 来自 Host 头</span>
...
<span class="tok-k">const</span> hit = <span class="tok-k">await</span> <span class="tok-f">edgeGet</span>(url);          <span class="tok-c">// 键：https://&lt;Host&gt;/&lt;path&gt;</span>
<span class="tok-k">await</span> <span class="tok-f">edgePut</span>(url, res, EDGE_TTL);       <span class="tok-c">// 同上</span></code></pre></div>
<p>站点配了 <code>SITE_ORIGIN = &quot;https://exia.de5.net&quot;</code>，但这个常量只用于 canonical / og:image / RSS / sitemap，<strong>缓存键不认它</strong>。</p>
<p>后果有两个，第二个更隐蔽：</p>
<div class="table-wrap"><table><thead><tr><th>场景</th><th>结果</th></tr></thead><tbody><tr><td>通过 <code>*.workers.dev</code> 访问同一篇</td><td>第二次独立渲染，<strong>另存一条</strong>。命中率减半</td></tr><tr><td>在 <code>workers.dev</code> 上发布文章</td><td><code>bust(url, ...)</code> → <code>bustPaths(url.origin, paths)</code> → 清的是 <code>workers.dev</code> 那套。主域名的缓存<strong>一条没动</strong>，读者要等 300 秒</td></tr></tbody></table></div>
<p>上一轮刚修过「清了页面却没清 <code>/api/tags</code>」（P-031：清得不全）。这次是同一个形态，但维度从「清哪些路径」变成了「清哪个 origin」。</p>
<p>修法是一处：<code>route()</code> 里把 url 的 origin 归一化，下游全部自动受益。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> reqUrl = <span class="tok-k">new</span> <span class="tok-f">URL</span>(request.url);
<span class="tok-k">const</span> url = <span class="tok-k">new</span> <span class="tok-f">URL</span>(reqUrl.pathname + reqUrl.search, <span class="tok-f">siteOrigin</span>(env, request));</code></pre></div>
<p><code>edgeGet</code> / <code>edgePut</code> / <code>bustPaths</code> / <code>handleApi</code> 用的都是这个 <code>url</code>，一次改完。<code>SITE_ORIGIN</code> 没配时 <code>siteOrigin</code> 回落到请求 origin，行为不变。</p>
<p>断言 <code>CB-12</code> 看三件事接没接上，而不是「源码里有没有 <code>siteOrigin</code>」：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> keyHostFixed = /<span class="tok-k">const</span> url = <span class="tok-k">new</span> URL\(\s*reqUrl\.pathname \+ reqUrl\.search,\s*siteOrigin\(env, request\)\s*\)/.<span class="tok-f">test</span>(routeHead);
<span class="tok-k">const</span> edgeUsesUrl = /edgeGet\(url\)/.<span class="tok-f">test</span>(idx) &amp;&amp; /edgePut\(url,/.<span class="tok-f">test</span>(idx);
<span class="tok-k">const</span> noRawHostKey = !/<span class="tok-f">edge</span>(?:Get|Put)\(\s*<span class="tok-k">new</span> URL\(request\.url\)/.<span class="tok-f">test</span>(idx);</code></pre></div>
<p>注入验证：把 <code>url</code> 改回 <code>new URL(request.url)</code> → 红，报「多域名会各存一套」。</p>
<h2 id="四-顺着-值域-查下去-找到一个-200-的静默故障"><a class="h-anchor" href="#四-顺着-值域-查下去-找到一个-200-的静默故障">#</a>四、顺着「值域」查下去，找到一个 200 的静默故障</h2>
<p>材料反复强调「值正则校验（防键注入）」，但它只谈注入，没谈<strong>上界</strong>。本站的上界缺口在这儿：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 修改前</span>
<span class="tok-k">const</span> page = Math.<span class="tok-f">max</span>(<span class="tok-n">1</span>, <span class="tok-f">parseInt</span>(url.searchParams.<span class="tok-k">get</span>(<span class="tok-s">&#39;page&#39;</span>) || <span class="tok-s">&#39;1&#39;</span>, <span class="tok-n">10</span>) || <span class="tok-n">1</span>);</code></pre></div>
<p>只夹下界。<code>parseInt(&#39;999999999999999999999&#39;)</code> 得到 <code>1e21</code>，<code>offset = (page-1) * 10</code> 变成 <code>1e22</code> —— 超出 int64。</p>
<p>实测：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> --input-type=module -e &quot;
import { DatabaseSync } from <span class="tok-s">&#39;node:sqlite&#39;</span>;
const db = new <span class="tok-f">DatabaseSync</span>(<span class="tok-s">&#39;:memory:&#39;</span>);
db.<span class="tok-f">exec</span>(<span class="tok-s">&#39;create table t(a)&#39;</span>);
db.<span class="tok-f">prepare</span>(<span class="tok-s">&#39;select * from t limit 10 offset ?&#39;</span>).<span class="tok-f">all</span>(<span class="tok-n">1e22</span>);
&quot;
<span class="tok-c"># → datatype mismatch</span></code></pre></div>
<p>D1 同样报错。而 SSR 的 <code>listQuery</code> 把异常兜成 <code>data: null</code>，<code>applyList</code> 见到 null 就填 <code>SKELETON</code>：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">function</span> <span class="tok-f">applyList</span>(body, res) {
  <span class="tok-k">if</span> (!res.data) <span class="tok-k">return</span> { body: body.<span class="tok-f">replace</span>(<span class="tok-s">&#39;&lt;!--LIST--&gt;&#39;</span>, SKELETON), list: <span class="tok-k">null</span> };</code></pre></div>
<p><strong>读者看到的是一张永远「加载中」的骨架屏，状态码 200。</strong> 没有 500、没有错误文案、日志里只有一行 <code>console.error(&#39;list ssr failed&#39;, e)</code>。爬虫抓到一张空页。</p>
<p>更麻烦的是这段解析<strong>写了两遍</strong>：<code>utils.pageParams</code> 和 <code>index.listParams</code>，两处都只夹下界。</p>
<p>修法三条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">const</span> MAX_PAGE = <span class="tok-n">10000</span>;

<span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">pageParams</span>(url, defSize = <span class="tok-n">10</span>) {
  <span class="tok-k">const</span> rawPage = <span class="tok-f">parseInt</span>(url.searchParams.<span class="tok-k">get</span>(<span class="tok-s">&#39;page&#39;</span>) ?? <span class="tok-s">&#39;&#39;</span>, <span class="tok-n">10</span>);
  <span class="tok-k">const</span> page = Number.<span class="tok-f">isFinite</span>(rawPage) ? Math.<span class="tok-f">min</span>(MAX_PAGE, Math.<span class="tok-f">max</span>(<span class="tok-n">1</span>, rawPage)) : <span class="tok-n">1</span>;
  <span class="tok-k">const</span> rawSize = <span class="tok-f">parseInt</span>(url.searchParams.<span class="tok-k">get</span>(<span class="tok-s">&#39;size&#39;</span>) ?? <span class="tok-s">&#39;&#39;</span>, <span class="tok-n">10</span>);
  <span class="tok-k">const</span> size = Number.<span class="tok-f">isFinite</span>(rawSize) ? Math.<span class="tok-f">min</span>(<span class="tok-n">50</span>, Math.<span class="tok-f">max</span>(<span class="tok-n">1</span>, rawSize)) : defSize;
  <span class="tok-k">return</span> { page, size, offset: (page - <span class="tok-n">1</span>) * size };
}</code></pre></div>
<ol><li><code>MAX_PAGE = 10000</code>（× 50 = 50 万条，够任何个人站用到废弃）。</li><li><code>index.listParams</code> 删掉自己的解析，改调 <code>pageParams(url).page</code>。</li><li>顺手把 <code>n || 默认值</code> 换成 <code>Number.isFinite</code>：原来 <code>size=0</code> 落回默认 10、<code>size=-5</code> 被夹到 1 —— 同样是非法输入，两种结果。</li></ol>
<p>断言 <code>QP-01~05</code>：</p>
<div class="table-wrap"><table><thead><tr><th>编号</th><th>内容</th></tr></thead><tbody><tr><td>QP-01</td><td>超大 page 的 offset 必须是安全整数（实测 <code>1e21</code>/<code>MAX_SAFE_INTEGER</code> 等四种输入）</td></tr><tr><td>QP-02</td><td>负数 / 非数字 / 空值 / <code>0</code> / <code>Infinity</code> 一律回落第 1 页</td></tr><tr><td>QP-03</td><td>size 上下界，且 <code>size=0</code> 与 <code>size=-5</code> 走同一条路</td></tr><tr><td>QP-04</td><td><code>(MAX_PAGE-1) × 50</code> 本身不越界（防有人把常量调到 <code>Number.MAX_SAFE_INTEGER</code>）</td></tr><tr><td>QP-05</td><td>元断言：<code>src/</code> 里除 <code>utils.js</code> 外不许再出现「从 searchParams 取 page 再转数字」</td></tr></tbody></table></div>
<p>注入验证：<code>MAX_PAGE</code> 改成 <code>Number.MAX_SAFE_INTEGER</code> → <code>QP-01</code>+<code>QP-04</code> 双红；<code>index.js</code> 恢复裸解析 → <code>QP-05</code> 红并报 <code>index.js:1579</code>。</p>
<h2 id="五-明说的没做"><a class="h-anchor" href="#五-明说的没做">#</a>五、明说的没做</h2>
<ul><li><strong>没做白名单拼键</strong>。<code>/tag/x?page=2</code> 仍然不进缓存。要让它们进，得先解决 <code>page</code> 值域 + 清理清单两件事，而收益是「第 2 页每秒几十个请求变几十个」—— 本站没有这个量。</li><li><strong>没加 <code>X-Cache</code> 头</strong>。Worker 只看得到 <code>caches.default</code> 这一层，CF 边缘层那部分它感知不到。加一个只反映内层的头，读者会误以为边缘全 MISS。</li><li><strong>没加 <code>Vary</code></strong>。零 Vary 是当前状态，也是正确状态。</li><li><strong>没重测首屏</strong>。本轮改动没部署，<code>check-live</code> 四条仍红。</li></ul>
<h2 id="复现条件"><a class="h-anchor" href="#复现条件">#</a>复现条件</h2>
<ul><li>环境：Node 22+（<code>node:sqlite</code> 的 <code>DatabaseSync</code>），无网络</li><li>触发：<code>node scripts/test-cache-bust.mjs</code> / <code>node scripts/test-query-params.mjs</code></li><li>期望：<code>12/12</code> 与 <code>5/5</code>；实际：一致</li></ul>
<h2 id="断言代码"><a class="h-anchor" href="#断言代码">#</a>断言代码</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> scripts/test-cache-bust.mjs      <span class="tok-c"># CB-12 缓存键的 host 不跟 Host 头走</span>
<span class="tok-k">node</span> scripts/test-query-params.mjs    <span class="tok-c"># QP-01~05 分页参数的值域边界</span></code></pre></div>', cover_body = '',
                 summary = '材料的白名单只解决参数名无限、没解决值域无限（page=1..100000 每个都是合法键）；本站 bust 是精确删除立刻生效，KV 版本号要 60 秒传播。真问题：缓存键的 origin 来自 Host 头，配了 SITE_ORIGIN 但键不认它，两个域名两套缓存、bust 只清一套；?page=1e21 让列表页变成 200 的骨架屏。', category = 'teardown',
                 published_at = '2027-09-22 01:00:00', updated_at = datetime('now')
  WHERE slug = 'cache-key-host-normalization';

INSERT INTO tags (name) VALUES ('cache') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'cache-key-host-normalization' AND t.name = 'cache';
INSERT INTO tags (name) VALUES ('cloudflare') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'cache-key-host-normalization' AND t.name = 'cloudflare';
INSERT INTO tags (name) VALUES ('sqlite') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'cache-key-host-normalization' AND t.name = 'sqlite';
