-- 由 scripts/seed-83.mjs 生成，勿手改
-- 第 83 篇：周三 09:00 北京时间（01:00 UTC），重放幂等
-- INSERT 带 html_content / cover_body：与 src/api.js 新建路径同口径

INSERT INTO posts (slug, title, content, html_content, cover_body, category, summary, series, series_order,
                   is_private, hidden, author_id, published_at, created_at, updated_at)
VALUES ('replace-dollar-expansion', '正文里的一个 $ 号把整份 head 复制进了页面：String.replace 的替换模式陷阱', '## 结论

线上体检只有一条红：`/p/rss-enclosure-cover` 这一页有两条 `rel="alternate"`，`[P-010]` 从 146 通过掉到 145 通过 1 失败。多出来的不是第二条 RSS 声明，是一整份重复的 `<head>`——它出现在**正文**里。

根因在 SSR 的注入写法：`src/index.js` 里用 `.replace(占位符, 模板字符串)` 把正文拼进页面，模板字符串的 `${...}` 里插入了渲染后的正文。第二个参数是字符串，而字符串里的 `$` 有语法含义。那篇文章正文的表格里用行内代码写了正则字面量 `^image/(png|webp|jpeg|avif|gif)$`，渲染后 `$` 紧贴着收尾的反引号；JS 把 replacement 里的「`$` 接反引号」这组两字符序列展开成「匹配位置之前的所有内容」——从文档开头到 `<main>` 的整份 `<head>`（含 `<title>`、`<meta>`、`<link rel="alternate">`）被重新插进正文。doctype 变成两份，`alternate` 变成两条。

修法不是转义 `$`，是把所有注入点的 replacement 改成函数形式 `() => 模板字符串`。函数返回值原样插入，不做 `$` 展开。`src/index.js` 一共改了 38 处 `.replace`（+47/−41 行）。再补一个守卫脚本 `scripts/test-replace-injection.mjs`：扫描所有「字符串模板 + 含插值」的注入并判红，另加「`$` 接反引号」行为自检；改坏复验时还顺带揪出一处漏网的栏目条注入。部署后线上回到 **146 通过 / 0 失败**。

## 一、145/1：红的是哪一条

`check:live` 的失败摘要就一行：

```text
失败项：
  - [RSS] 每类页面正好一条 rel=alternate
[P-010] FAIL  145 通过，1 失败
```

`curl` 那一页，按标签数：

```bash
curl -s "https://exia.de5.net/p/rss-enclosure-cover" -o p.html
node -e ''const s=require("fs").readFileSync("p.html","utf8");
console.log("doctype", (s.match(/<!doctype html>/gi)||[]).length);
console.log("alternate", (s.match(/rel="alternate"/g)||[]).length);''
# doctype 2
# alternate 2
```

正常的文章页：doctype 1、alternate 1。第一份在文档头部第 12 行，第二份在第 256 行——文章正文中间。`<!doctype html>` 是不可能靠 Markdown 渲染规则凭空长出来的，一定是拼装环节把另一份文档的片段带了进来。

## 二、先排除数据：D1 和渲染都是干净的

我第一反应是查数据：是不是入库时 `html_content` 被污染了，正文里存进了第二份页面。

```sql
SELECT instr(lower(html_content), ''doctype'') AS d,
       instr(lower(html_content), ''alternate'') AS a,
       length(html_content) AS len
FROM posts WHERE slug = ''rss-enclosure-cover'';
-- d = 0 · a = 0
```

再用源文件本地渲染一遍，看是不是 Markdown 渲染器的问题：

```bash
node --input-type=module -e ''
import { readFileSync } from "node:fs";
import { renderBody } from "./public/md.js";
const md = readFileSync("content/25-rss-enclosure-cover.md", "utf8");
const html = renderBody(md);
console.log((html.match(/<!doctype/gi) || []).length, (html.match(/rel="alternate"/g) || []).length);
''
# 0 0
```

两边都干净：库里没有第二份 head，渲染器也不产出它。问题只能在「渲染后的正文怎么被写进整页」这一步——也就是 `servePostPage` 的 SSR 注入。

这里还拐了个弯：`rssAlternate()` 在 `src/index.js` 里本来就有三处调用（静态壳、文章页 SSR、列表页），我一度以为是文章页把这条 link 注了两次。数了一遍那页的 `alternate` 是 2 条，不是 3 条，而且两条的位置差了一大截——不是同一条重复，是一整块内容被复制。这个猜测先放下。

## 三、`$` 接反引号：replacement 里的美元号是语法

把那篇文章的 Markdown 翻出来，问题出在一个表格单元格里：

```markdown
| MIME | 全部匹配 `^image/(png|webp|jpeg|avif|gif)$` | 不看后缀 |
```

渲染之后，代码行内原样保留，变成 `...gif)$` 紧跟着一个反引号。然后 SSR 把整篇正文往模板里拼：

```js
// 改前：字符串形式的 replacement
.replace(/<main class="wrap" id="page"[^>]*>[\s\S]*?<\/main>/,
  `<main class="wrap wrap-post" id="page" tabindex="-1">${article}</main>`)
```

`String.prototype.replace` 的第二个参数是**字符串**时，里面的 `$` 不是普通字符，是替换模式：

| 写法 | 展开成 |
|---|---|
| `$$` | 一个 `$` |
| `$&` | 匹配到的整段子串 |
| `$` 后接反引号 | 匹配位置**之前**的全部字符串 |
| `$''` | 匹配位置**之后**的全部字符串 |
| `$1`…`$99` | 第 n 个捕获组 |

正文里的「`$` 接反引号」正好撞上第三行：展开成「匹配位置之前的所有内容」。这次匹配的位置是 `/<main ...>/`，它之前的内容就是从 `<!doctype html>` 到 `<main>` 的全部——完整的 `<head>` 连带 `alternate`。于是整份 head 被插进正文，页面里因此多出一个 doctype、一条 alternate。

复现只要六行：

```js
const tpl = ''<html><head><link rel="alternate"></head><body><main>旧</main></body></html>'';
const article = ''<div class="md">正则 `^image/(png|gif)$` 收尾</div>'';
const pattern = /<main>[\s\S]*?<\/main>/;

const bad  = tpl.replace(pattern, `<main>${article}</main>`);
const good = tpl.replace(pattern, () => `<main>${article}</main>`);
console.log((bad.match(/<head>/g) || []).length);   // 2
console.log((good.match(/<head>/g) || []).length);  // 1
```

为什么之前几十篇都没炸：触发条件是**用户内容里出现 `$` 紧接反引号**，或 `$&` / `$''` / `$$` 这类序列。不是每篇都有。这篇撞在刀刃上，而且它最近成了首页首篇——`check:live` 抽的正是首页首篇的 `alternate`，所以这条红这时候才露头。

## 四、修法：38 处 replacement 全改成函数形式

函数形式的 replacement 返回值**不做** `$` 展开：

```js
// 改后：函数形式，返回值原样插入
.replace(/<main class="wrap" id="page"[^>]*>[\s\S]*?<\/main>/,
  () => `<main class="wrap wrap-post" id="page" tabindex="-1">${article}</main>`)
```

带捕获组的保持语义，接收匹配组参数：

```js
// 改前
.replace(/(<h1 id="hero-title"[^>]*>)[\s\S]*?(<\/h1>)/, `$1${esc(title)}$2`)
// 改后
.replace(/(<h1 id="hero-title"[^>]*>)[\s\S]*?(<\/h1>)/, (_m, p1, p2) => `${p1}${esc(title)}${p2}`)
```

`git show --numstat 454cdd4`：`src/index.js` **47 增 / 41 删**，38 处 `.replace` 改写。覆盖了文章（SEO、head 脚本、正文）、列表、归档、友链、栏目、标签页、搜索、主题注入、页脚、LD-JSON、统计——凡是第二个参数来自用户内容的地方。

有个直觉上的捷径是「给 `$` 做转义」，走不通：`esc()` 处理的是 `& < > " ''`，`$` 不是 HTML 特殊字符，转义函数压根不碰它。这是**替换语义**层的问题，只能在调用方式上换掉。

## 五、守卫：正则没抓住，括号配平才抓住

断言要能红才算断言——先写守卫，再改坏它验证。

第一版判据想得很省事：`args.match(/`[^`]*\$\{[^`]*`/)`，想直接看出「模板里带插值」。打脸得很直接：把一处改回字符串形式，守卫**还是绿的**。原因是非贪婪的 `[^;]*?` 在 `ld.join(''\n'')` 的内层 `)` 处提前收口，捕获到的参数串是残的。

重写成按括号/引号配平来切参数（`callArgs` + `replacementOf` 两个函数，字符级扫描，遇到引号就跳过），判据只留一条：

```js
// 字符串模板 + 含插值 + 不是箭头函数 → 风险
if (rep.startsWith(''`'') && rep.includes(''${'') && !/^\(?[\w, ]*\)?\s*=>/.test(rep)) {
  risks.push(...);
}
```

纯字面量的 replacement（比如 `''</body>''`）放过——没有用户内容就展开不了。光扫源码还不够，再加一条行为自检：同一段含「`$` 接反引号」的 body，字符串形式 head 数变 2、函数形式保持 1。

改坏复验这次抓到了 **2 处**：一处是我改坏的那行，另一处是漏网的栏目条注入——`''<!--CATBAR-->''` 的 replacement 里拼了 `${rows}`（rows 是栏目名，同样是用户内容），也一起改成函数形式。还原、重跑，绿。守卫脚本 `scripts/test-replace-injection.mjs`（106 行）已进 `npm test`。

这和之前写过的[「判据只测了诚实的那一半」](/p/gate-only-covered-the-honest-half)是一个毛病：正则看着在扫代码，实际扫的是一段被截断的参数串。

## 六、上线与验真

部署前基线本来就在 145/1——这条红正是这次要修的，`deploy.mjs` 的预检会阻断，所以显式走 `npm run deploy -- --skip-live-precheck`（只跳过部署前基线，部署后体检照跑）。

结果：

| 阶段 | P-010 | sitemap |
|---|---|---|
| 部署前基线 | 145 / 1 | — |
| 部署后首检 | 146 / 0 | 13 / 0 |
| 独立复跑 | 146 / 0 | 13 / 0 |

线上再抓一次那篇文章：

```text
doctype 1（原 2）
alternate 1（原 2）
正文 `gif)$` 原样保留
```

正文里的正则没有被改动一个字节——被改的只是它被拼进页面时用的那个 `replace` 的写法。上线后 `check:live` 复跑不再见红，也没撞到部署后缓存窗口的假红（参见[部署后体检红了，先别重发](/p/post-deploy-check-false-red)）。

## 怎么自己验一遍

```bash
# 1) 复现美元号接反引号的展开：字符串形式复制 head、函数形式不复制
node -e ''const tpl="<html><head><link rel=\"alternate\"></head><body><main>旧</main></body></html>";
const a="<div>正则 `^image/(png|gif)$` 收尾</div>";
const bad=tpl.replace(/<main>[\s\S]*?<\/main>/, `<main>${a}</main>`);
const good=tpl.replace(/<main>[\s\S]*?<\/main>/, () => `<main>${a}</main>`);
console.log((bad.match(/<head>/g)||[]).length, (good.match(/<head>/g)||[]).length);''
# 输出 2 1

# 2) 守卫脚本（已进 npm test）
node scripts/test-replace-injection.mjs
# ok  美元号反引号展开行为自检 ...
# ok  SSR 注入全部用函数形式 replacement ...

# 3) 线上文章页：两个计数都该是 1
curl -s "https://exia.de5.net/p/rss-enclosure-cover" -o p.html
node -e ''const s=require("fs").readFileSync("p.html","utf8");
console.log((s.match(/<!doctype html>/gi)||[]).length, (s.match(/rel="alternate"/g)||[]).length);''
# 1 1
```

改坏验证：把 `src/index.js` 里任一处 `() => ...` 改回字符串形式，第 2 步必红，改回即绿。

**出处**：`src/index.js` 的 SSR 注入链、`scripts/test-replace-injection.mjs`、`content/25-rss-enclosure-cover.md`（触发源）。commit `454cdd4`，`v1.2.15`。
', '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>线上体检只有一条红：<code>/p/rss-enclosure-cover</code> 这一页有两条 <code>rel=&quot;alternate&quot;</code>，<code>[P-010]</code> 从 146 通过掉到 145 通过 1 失败。多出来的不是第二条 RSS 声明，是一整份重复的 <code>&lt;head&gt;</code>——它出现在<strong>正文</strong>里。</p>
<p>根因在 SSR 的注入写法：<code>src/index.js</code> 里用 <code>.replace(占位符, 模板字符串)</code> 把正文拼进页面，模板字符串的 <code>${...}</code> 里插入了渲染后的正文。第二个参数是字符串，而字符串里的 <code>$</code> 有语法含义。那篇文章正文的表格里用行内代码写了正则字面量 <code>^image/(png|webp|jpeg|avif|gif)$</code>，渲染后 <code>$</code> 紧贴着收尾的反引号；JS 把 replacement 里的「<code>$</code> 接反引号」这组两字符序列展开成「匹配位置之前的所有内容」——从文档开头到 <code>&lt;main&gt;</code> 的整份 <code>&lt;head&gt;</code>（含 <code>&lt;title&gt;</code>、<code>&lt;meta&gt;</code>、<code>&lt;link rel=&quot;alternate&quot;&gt;</code>）被重新插进正文。doctype 变成两份，<code>alternate</code> 变成两条。</p>
<p>修法不是转义 <code>$</code>，是把所有注入点的 replacement 改成函数形式 <code>() =&gt; 模板字符串</code>。函数返回值原样插入，不做 <code>$</code> 展开。<code>src/index.js</code> 一共改了 38 处 <code>.replace</code>（+47/−41 行）。再补一个守卫脚本 <code>scripts/test-replace-injection.mjs</code>：扫描所有「字符串模板 + 含插值」的注入并判红，另加「<code>$</code> 接反引号」行为自检；改坏复验时还顺带揪出一处漏网的栏目条注入。部署后线上回到 <strong>146 通过 / 0 失败</strong>。</p>
<h2 id="一-145-1-红的是哪一条"><a class="h-anchor" href="#一-145-1-红的是哪一条">#</a>一、145/1：红的是哪一条</h2>
<p><code>check:live</code> 的失败摘要就一行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">失败项：
  - [RSS] 每类页面正好一条 rel=alternate
[P-010] FAIL  145 通过，1 失败</code></pre></div>
<p><code>curl</code> 那一页，按标签数：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s <span class="tok-s">&quot;https://exia.de5.net/p/rss-enclosure-cover&quot;</span> -o p.html
<span class="tok-k">node</span> -e &#39;const s=<span class="tok-f">require</span>(<span class="tok-s">&quot;fs&quot;</span>).<span class="tok-f">readFileSync</span>(<span class="tok-s">&quot;p.html&quot;</span>,<span class="tok-s">&quot;utf8&quot;</span>);
console.<span class="tok-f">log</span>(<span class="tok-s">&quot;doctype&quot;</span>, (s.<span class="tok-f">match</span>(/&lt;!doctype html&gt;/gi)||[]).length);
console.<span class="tok-f">log</span>(<span class="tok-s">&quot;alternate&quot;</span>, (s.<span class="tok-f">match</span>(/rel=<span class="tok-s">&quot;alternate&quot;</span>/g)||[]).length);&#39;
<span class="tok-c"># doctype 2</span>
<span class="tok-c"># alternate 2</span></code></pre></div>
<p>正常的文章页：doctype 1、alternate 1。第一份在文档头部第 12 行，第二份在第 256 行——文章正文中间。<code>&lt;!doctype html&gt;</code> 是不可能靠 Markdown 渲染规则凭空长出来的，一定是拼装环节把另一份文档的片段带了进来。</p>
<h2 id="二-先排除数据-d1-和渲染都是干净的"><a class="h-anchor" href="#二-先排除数据-d1-和渲染都是干净的">#</a>二、先排除数据：D1 和渲染都是干净的</h2>
<p>我第一反应是查数据：是不是入库时 <code>html_content</code> 被污染了，正文里存进了第二份页面。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">sql</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-sql">SELECT <span class="tok-f">instr</span>(<span class="tok-f">lower</span>(html_content), <span class="tok-s">&#39;doctype&#39;</span>) AS d,
       <span class="tok-f">instr</span>(<span class="tok-f">lower</span>(html_content), <span class="tok-s">&#39;alternate&#39;</span>) AS a,
       <span class="tok-f">length</span>(html_content) AS len
FROM posts WHERE slug = <span class="tok-s">&#39;rss-enclosure-cover&#39;</span>;
-- d = <span class="tok-n">0</span> · a = <span class="tok-n">0</span></code></pre></div>
<p>再用源文件本地渲染一遍，看是不是 Markdown 渲染器的问题：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> --input-type=module -e &#39;
import { readFileSync } from <span class="tok-s">&quot;node:fs&quot;</span>;
import { renderBody } from <span class="tok-s">&quot;./public/md.js&quot;</span>;
const md = <span class="tok-f">readFileSync</span>(<span class="tok-s">&quot;content/25-rss-enclosure-cover.md&quot;</span>, <span class="tok-s">&quot;utf8&quot;</span>);
const html = <span class="tok-f">renderBody</span>(md);
console.<span class="tok-f">log</span>((html.<span class="tok-f">match</span>(/&lt;!doctype/gi) || []).length, (html.<span class="tok-f">match</span>(/rel=<span class="tok-s">&quot;alternate&quot;</span>/g) || []).length);
&#39;
<span class="tok-c"># 0 0</span></code></pre></div>
<p>两边都干净：库里没有第二份 head，渲染器也不产出它。问题只能在「渲染后的正文怎么被写进整页」这一步——也就是 <code>servePostPage</code> 的 SSR 注入。</p>
<p>这里还拐了个弯：<code>rssAlternate()</code> 在 <code>src/index.js</code> 里本来就有三处调用（静态壳、文章页 SSR、列表页），我一度以为是文章页把这条 link 注了两次。数了一遍那页的 <code>alternate</code> 是 2 条，不是 3 条，而且两条的位置差了一大截——不是同一条重复，是一整块内容被复制。这个猜测先放下。</p>
<h2 id="三-接反引号-replacement-里的美元号是语法"><a class="h-anchor" href="#三-接反引号-replacement-里的美元号是语法">#</a>三、<code>$</code> 接反引号：replacement 里的美元号是语法</h2>
<p>把那篇文章的 Markdown 翻出来，问题出在一个表格单元格里：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">markdown</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-markdown">| MIME | 全部匹配 <span class="tok-s">`^image/(png|webp|jpeg|avif|gif)$`</span> | 不看后缀 |</code></pre></div>
<p>渲染之后，代码行内原样保留，变成 <code>...gif)$</code> 紧跟着一个反引号。然后 SSR 把整篇正文往模板里拼：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 改前：字符串形式的 replacement</span>
.<span class="tok-f">replace</span>(/&lt;main <span class="tok-k">class</span>=<span class="tok-s">&quot;wrap&quot;</span> id=<span class="tok-s">&quot;page&quot;</span>[^&gt;]*&gt;[\s\S]*?&lt;\/main&gt;/,
  <span class="tok-s">`&lt;main class=&quot;wrap wrap-post&quot; id=&quot;page&quot; tabindex=&quot;-1&quot;&gt;${article}&lt;/main&gt;`</span>)</code></pre></div>
<p><code>String.prototype.replace</code> 的第二个参数是<strong>字符串</strong>时，里面的 <code>$</code> 不是普通字符，是替换模式：</p>
<div class="table-wrap"><table><thead><tr><th>写法</th><th>展开成</th></tr></thead><tbody><tr><td><code>$$</code></td><td>一个 <code>$</code></td></tr><tr><td><code>$&amp;</code></td><td>匹配到的整段子串</td></tr><tr><td><code>$</code> 后接反引号</td><td>匹配位置<strong>之前</strong>的全部字符串</td></tr><tr><td><code>$&#39;</code></td><td>匹配位置<strong>之后</strong>的全部字符串</td></tr><tr><td><code>$1</code>…<code>$99</code></td><td>第 n 个捕获组</td></tr></tbody></table></div>
<p>正文里的「<code>$</code> 接反引号」正好撞上第三行：展开成「匹配位置之前的所有内容」。这次匹配的位置是 <code>/&lt;main ...&gt;/</code>，它之前的内容就是从 <code>&lt;!doctype html&gt;</code> 到 <code>&lt;main&gt;</code> 的全部——完整的 <code>&lt;head&gt;</code> 连带 <code>alternate</code>。于是整份 head 被插进正文，页面里因此多出一个 doctype、一条 alternate。</p>
<p>复现只要六行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> tpl = <span class="tok-s">&#39;&lt;html&gt;&lt;head&gt;&lt;link rel=&quot;alternate&quot;&gt;&lt;/head&gt;&lt;body&gt;&lt;main&gt;旧&lt;/main&gt;&lt;/body&gt;&lt;/html&gt;&#39;</span>;
<span class="tok-k">const</span> article = <span class="tok-s">&#39;&lt;div class=&quot;md&quot;&gt;正则 `^image/(png|gif)$` 收尾&lt;/div&gt;&#39;</span>;
<span class="tok-k">const</span> pattern = /&lt;main&gt;[\s\S]*?&lt;\/main&gt;/;

<span class="tok-k">const</span> bad  = tpl.<span class="tok-f">replace</span>(pattern, <span class="tok-s">`&lt;main&gt;${article}&lt;/main&gt;`</span>);
<span class="tok-k">const</span> good = tpl.<span class="tok-f">replace</span>(pattern, () =&gt; <span class="tok-s">`&lt;main&gt;${article}&lt;/main&gt;`</span>);
console.<span class="tok-f">log</span>((bad.<span class="tok-f">match</span>(/&lt;head&gt;/g) || []).length);   <span class="tok-c">// 2</span>
console.<span class="tok-f">log</span>((good.<span class="tok-f">match</span>(/&lt;head&gt;/g) || []).length);  <span class="tok-c">// 1</span></code></pre></div>
<p>为什么之前几十篇都没炸：触发条件是<strong>用户内容里出现 <code>$</code> 紧接反引号</strong>，或 <code>$&amp;</code> / <code>$&#39;</code> / <code>$$</code> 这类序列。不是每篇都有。这篇撞在刀刃上，而且它最近成了首页首篇——<code>check:live</code> 抽的正是首页首篇的 <code>alternate</code>，所以这条红这时候才露头。</p>
<h2 id="四-修法-38-处-replacement-全改成函数形式"><a class="h-anchor" href="#四-修法-38-处-replacement-全改成函数形式">#</a>四、修法：38 处 replacement 全改成函数形式</h2>
<p>函数形式的 replacement 返回值<strong>不做</strong> <code>$</code> 展开：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 改后：函数形式，返回值原样插入</span>
.<span class="tok-f">replace</span>(/&lt;main <span class="tok-k">class</span>=<span class="tok-s">&quot;wrap&quot;</span> id=<span class="tok-s">&quot;page&quot;</span>[^&gt;]*&gt;[\s\S]*?&lt;\/main&gt;/,
  () =&gt; <span class="tok-s">`&lt;main class=&quot;wrap wrap-post&quot; id=&quot;page&quot; tabindex=&quot;-1&quot;&gt;${article}&lt;/main&gt;`</span>)</code></pre></div>
<p>带捕获组的保持语义，接收匹配组参数：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 改前</span>
.<span class="tok-f">replace</span>(/(&lt;h1 id=<span class="tok-s">&quot;hero-title&quot;</span>[^&gt;]*&gt;)[\s\S]*?(&lt;\/h1&gt;)/, <span class="tok-s">`$1${esc(title)}$2`</span>)
<span class="tok-c">// 改后</span>
.<span class="tok-f">replace</span>(/(&lt;h1 id=<span class="tok-s">&quot;hero-title&quot;</span>[^&gt;]*&gt;)[\s\S]*?(&lt;\/h1&gt;)/, (_m, p1, p2) =&gt; <span class="tok-s">`${p1}${esc(title)}${p2}`</span>)</code></pre></div>
<p><code>git show --numstat 454cdd4</code>：<code>src/index.js</code> <strong>47 增 / 41 删</strong>，38 处 <code>.replace</code> 改写。覆盖了文章（SEO、head 脚本、正文）、列表、归档、友链、栏目、标签页、搜索、主题注入、页脚、LD-JSON、统计——凡是第二个参数来自用户内容的地方。</p>
<p>有个直觉上的捷径是「给 <code>$</code> 做转义」，走不通：<code>esc()</code> 处理的是 <code>&amp; &lt; &gt; &quot; &#39;</code>，<code>$</code> 不是 HTML 特殊字符，转义函数压根不碰它。这是<strong>替换语义</strong>层的问题，只能在调用方式上换掉。</p>
<h2 id="五-守卫-正则没抓住-括号配平才抓住"><a class="h-anchor" href="#五-守卫-正则没抓住-括号配平才抓住">#</a>五、守卫：正则没抓住，括号配平才抓住</h2>
<p>断言要能红才算断言——先写守卫，再改坏它验证。</p>
<p>第一版判据想得很省事：<code>args.match(/</code>[^<code>]*\$\{[^</code>]*<code>/)</code>，想直接看出「模板里带插值」。打脸得很直接：把一处改回字符串形式，守卫<strong>还是绿的</strong>。原因是非贪婪的 <code>[^;]*?</code> 在 <code>ld.join(&#39;\n&#39;)</code> 的内层 <code>)</code> 处提前收口，捕获到的参数串是残的。</p>
<p>重写成按括号/引号配平来切参数（<code>callArgs</code> + <code>replacementOf</code> 两个函数，字符级扫描，遇到引号就跳过），判据只留一条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 字符串模板 + 含插值 + 不是箭头函数 → 风险</span>
<span class="tok-k">if</span> (rep.<span class="tok-f">startsWith</span>(<span class="tok-s">&#39;`&#39;</span>) &amp;&amp; rep.<span class="tok-f">includes</span>(<span class="tok-s">&#39;${&#39;</span>) &amp;&amp; !/^\(?[\w, ]*\)?\s*=&gt;/.<span class="tok-f">test</span>(rep)) {
  risks.<span class="tok-f">push</span>(...);
}</code></pre></div>
<p>纯字面量的 replacement（比如 <code>&#39;&lt;/body&gt;&#39;</code>）放过——没有用户内容就展开不了。光扫源码还不够，再加一条行为自检：同一段含「<code>$</code> 接反引号」的 body，字符串形式 head 数变 2、函数形式保持 1。</p>
<p>改坏复验这次抓到了 <strong>2 处</strong>：一处是我改坏的那行，另一处是漏网的栏目条注入——<code>&#39;&lt;!--CATBAR--&gt;&#39;</code> 的 replacement 里拼了 <code>${rows}</code>（rows 是栏目名，同样是用户内容），也一起改成函数形式。还原、重跑，绿。守卫脚本 <code>scripts/test-replace-injection.mjs</code>（106 行）已进 <code>npm test</code>。</p>
<p>这和之前写过的<a href="/p/gate-only-covered-the-honest-half">「判据只测了诚实的那一半」</a>是一个毛病：正则看着在扫代码，实际扫的是一段被截断的参数串。</p>
<h2 id="六-上线与验真"><a class="h-anchor" href="#六-上线与验真">#</a>六、上线与验真</h2>
<p>部署前基线本来就在 145/1——这条红正是这次要修的，<code>deploy.mjs</code> 的预检会阻断，所以显式走 <code>npm run deploy -- --skip-live-precheck</code>（只跳过部署前基线，部署后体检照跑）。</p>
<p>结果：</p>
<div class="table-wrap"><table><thead><tr><th>阶段</th><th>P-010</th><th>sitemap</th></tr></thead><tbody><tr><td>部署前基线</td><td>145 / 1</td><td>—</td></tr><tr><td>部署后首检</td><td>146 / 0</td><td>13 / 0</td></tr><tr><td>独立复跑</td><td>146 / 0</td><td>13 / 0</td></tr></tbody></table></div>
<p>线上再抓一次那篇文章：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">doctype 1（原 2）
alternate 1（原 2）
正文 `gif)$` 原样保留</code></pre></div>
<p>正文里的正则没有被改动一个字节——被改的只是它被拼进页面时用的那个 <code>replace</code> 的写法。上线后 <code>check:live</code> 复跑不再见红，也没撞到部署后缓存窗口的假红（参见<a href="/p/post-deploy-check-false-red">部署后体检红了，先别重发</a>）。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 1) 复现美元号接反引号的展开：字符串形式复制 head、函数形式不复制</span>
<span class="tok-k">node</span> -e &#39;const tpl=<span class="tok-s">&quot;&lt;html&gt;&lt;head&gt;&lt;link rel=\&quot;alternate\&quot;&gt;&lt;/head&gt;&lt;body&gt;&lt;main&gt;旧&lt;/main&gt;&lt;/body&gt;&lt;/html&gt;&quot;</span>;
const a=<span class="tok-s">&quot;&lt;div&gt;正则 `^image/(png|gif)$` 收尾&lt;/div&gt;&quot;</span>;
const bad=tpl.<span class="tok-f">replace</span>(/&lt;main&gt;[\s\S]*?&lt;\/main&gt;/, <span class="tok-s">`&lt;main&gt;${a}&lt;/main&gt;`</span>);
const good=tpl.<span class="tok-f">replace</span>(/&lt;main&gt;[\s\S]*?&lt;\/main&gt;/, () =&gt; <span class="tok-s">`&lt;main&gt;${a}&lt;/main&gt;`</span>);
console.<span class="tok-f">log</span>((bad.<span class="tok-f">match</span>(/&lt;head&gt;/g)||[]).length, (good.<span class="tok-f">match</span>(/&lt;head&gt;/g)||[]).length);&#39;
<span class="tok-c"># 输出 2 1</span>

<span class="tok-c"># 2) 守卫脚本（已进 npm test）</span>
<span class="tok-k">node</span> scripts/test-replace-injection.mjs
<span class="tok-c"># ok  美元号反引号展开行为自检 ...</span>
<span class="tok-c"># ok  SSR 注入全部用函数形式 replacement ...</span>

<span class="tok-c"># 3) 线上文章页：两个计数都该是 1</span>
<span class="tok-k">curl</span> -s <span class="tok-s">&quot;https://exia.de5.net/p/rss-enclosure-cover&quot;</span> -o p.html
<span class="tok-k">node</span> -e &#39;const s=<span class="tok-f">require</span>(<span class="tok-s">&quot;fs&quot;</span>).<span class="tok-f">readFileSync</span>(<span class="tok-s">&quot;p.html&quot;</span>,<span class="tok-s">&quot;utf8&quot;</span>);
console.<span class="tok-f">log</span>((s.<span class="tok-f">match</span>(/&lt;!doctype html&gt;/gi)||[]).length, (s.<span class="tok-f">match</span>(/rel=<span class="tok-s">&quot;alternate&quot;</span>/g)||[]).length);&#39;
<span class="tok-c"># 1 1</span></code></pre></div>
<p>改坏验证：把 <code>src/index.js</code> 里任一处 <code>() =&gt; ...</code> 改回字符串形式，第 2 步必红，改回即绿。</p>
<p><strong>出处</strong>：<code>src/index.js</code> 的 SSR 注入链、<code>scripts/test-replace-injection.mjs</code>、<code>content/25-rss-enclosure-cover.md</code>（触发源）。commit <code>454cdd4</code>，<code>v1.2.15</code>。</p>', '', 'log', '线上体检从 146/0 掉到 145/1，唯一红是 /p/rss-enclosure-cover 出现两条 rel=alternate。查 D1 的 html_content：doctype 与 alternate 计数都是 0；本地 renderBody 输出也是 0——数据与渲染都干净。根因在 SSR 注入：src/index.js 用字符串形式的 .replace(占位, `<main>${article}</main>`) 拼正文，文章表格里一个正则字面量 ...gif)$ 让 $ 紧贴反引号，replacement 里的 $` 被 String.replace 展开成匹配位置之前的全部内容——从文档开头到 <main> 的整份 <head> 被重新插进正文。修法：src/index.js 38 处 .replace 的 replacement 全改函数形式 () => ...，带捕获组用 (_m,p1,p2)=>...；函数返回值不做 $ 展开。新增守卫 scripts/test-replace-injection.mjs：括号配平切参数、只抓「字符串模板 + 含插值 + 非箭头函数」，加 $` 行为自检；改坏复验必红，并顺带揪出 catbar 一处漏网；已进 npm test。部署后 146/0。',
        '', 0, 0, 0, 1, '2027-09-29 01:00:00', datetime('now'), datetime('now'))
ON CONFLICT(slug) DO NOTHING;

UPDATE posts SET title = '正文里的一个 $ 号把整份 head 复制进了页面：String.replace 的替换模式陷阱', content = '## 结论

线上体检只有一条红：`/p/rss-enclosure-cover` 这一页有两条 `rel="alternate"`，`[P-010]` 从 146 通过掉到 145 通过 1 失败。多出来的不是第二条 RSS 声明，是一整份重复的 `<head>`——它出现在**正文**里。

根因在 SSR 的注入写法：`src/index.js` 里用 `.replace(占位符, 模板字符串)` 把正文拼进页面，模板字符串的 `${...}` 里插入了渲染后的正文。第二个参数是字符串，而字符串里的 `$` 有语法含义。那篇文章正文的表格里用行内代码写了正则字面量 `^image/(png|webp|jpeg|avif|gif)$`，渲染后 `$` 紧贴着收尾的反引号；JS 把 replacement 里的「`$` 接反引号」这组两字符序列展开成「匹配位置之前的所有内容」——从文档开头到 `<main>` 的整份 `<head>`（含 `<title>`、`<meta>`、`<link rel="alternate">`）被重新插进正文。doctype 变成两份，`alternate` 变成两条。

修法不是转义 `$`，是把所有注入点的 replacement 改成函数形式 `() => 模板字符串`。函数返回值原样插入，不做 `$` 展开。`src/index.js` 一共改了 38 处 `.replace`（+47/−41 行）。再补一个守卫脚本 `scripts/test-replace-injection.mjs`：扫描所有「字符串模板 + 含插值」的注入并判红，另加「`$` 接反引号」行为自检；改坏复验时还顺带揪出一处漏网的栏目条注入。部署后线上回到 **146 通过 / 0 失败**。

## 一、145/1：红的是哪一条

`check:live` 的失败摘要就一行：

```text
失败项：
  - [RSS] 每类页面正好一条 rel=alternate
[P-010] FAIL  145 通过，1 失败
```

`curl` 那一页，按标签数：

```bash
curl -s "https://exia.de5.net/p/rss-enclosure-cover" -o p.html
node -e ''const s=require("fs").readFileSync("p.html","utf8");
console.log("doctype", (s.match(/<!doctype html>/gi)||[]).length);
console.log("alternate", (s.match(/rel="alternate"/g)||[]).length);''
# doctype 2
# alternate 2
```

正常的文章页：doctype 1、alternate 1。第一份在文档头部第 12 行，第二份在第 256 行——文章正文中间。`<!doctype html>` 是不可能靠 Markdown 渲染规则凭空长出来的，一定是拼装环节把另一份文档的片段带了进来。

## 二、先排除数据：D1 和渲染都是干净的

我第一反应是查数据：是不是入库时 `html_content` 被污染了，正文里存进了第二份页面。

```sql
SELECT instr(lower(html_content), ''doctype'') AS d,
       instr(lower(html_content), ''alternate'') AS a,
       length(html_content) AS len
FROM posts WHERE slug = ''rss-enclosure-cover'';
-- d = 0 · a = 0
```

再用源文件本地渲染一遍，看是不是 Markdown 渲染器的问题：

```bash
node --input-type=module -e ''
import { readFileSync } from "node:fs";
import { renderBody } from "./public/md.js";
const md = readFileSync("content/25-rss-enclosure-cover.md", "utf8");
const html = renderBody(md);
console.log((html.match(/<!doctype/gi) || []).length, (html.match(/rel="alternate"/g) || []).length);
''
# 0 0
```

两边都干净：库里没有第二份 head，渲染器也不产出它。问题只能在「渲染后的正文怎么被写进整页」这一步——也就是 `servePostPage` 的 SSR 注入。

这里还拐了个弯：`rssAlternate()` 在 `src/index.js` 里本来就有三处调用（静态壳、文章页 SSR、列表页），我一度以为是文章页把这条 link 注了两次。数了一遍那页的 `alternate` 是 2 条，不是 3 条，而且两条的位置差了一大截——不是同一条重复，是一整块内容被复制。这个猜测先放下。

## 三、`$` 接反引号：replacement 里的美元号是语法

把那篇文章的 Markdown 翻出来，问题出在一个表格单元格里：

```markdown
| MIME | 全部匹配 `^image/(png|webp|jpeg|avif|gif)$` | 不看后缀 |
```

渲染之后，代码行内原样保留，变成 `...gif)$` 紧跟着一个反引号。然后 SSR 把整篇正文往模板里拼：

```js
// 改前：字符串形式的 replacement
.replace(/<main class="wrap" id="page"[^>]*>[\s\S]*?<\/main>/,
  `<main class="wrap wrap-post" id="page" tabindex="-1">${article}</main>`)
```

`String.prototype.replace` 的第二个参数是**字符串**时，里面的 `$` 不是普通字符，是替换模式：

| 写法 | 展开成 |
|---|---|
| `$$` | 一个 `$` |
| `$&` | 匹配到的整段子串 |
| `$` 后接反引号 | 匹配位置**之前**的全部字符串 |
| `$''` | 匹配位置**之后**的全部字符串 |
| `$1`…`$99` | 第 n 个捕获组 |

正文里的「`$` 接反引号」正好撞上第三行：展开成「匹配位置之前的所有内容」。这次匹配的位置是 `/<main ...>/`，它之前的内容就是从 `<!doctype html>` 到 `<main>` 的全部——完整的 `<head>` 连带 `alternate`。于是整份 head 被插进正文，页面里因此多出一个 doctype、一条 alternate。

复现只要六行：

```js
const tpl = ''<html><head><link rel="alternate"></head><body><main>旧</main></body></html>'';
const article = ''<div class="md">正则 `^image/(png|gif)$` 收尾</div>'';
const pattern = /<main>[\s\S]*?<\/main>/;

const bad  = tpl.replace(pattern, `<main>${article}</main>`);
const good = tpl.replace(pattern, () => `<main>${article}</main>`);
console.log((bad.match(/<head>/g) || []).length);   // 2
console.log((good.match(/<head>/g) || []).length);  // 1
```

为什么之前几十篇都没炸：触发条件是**用户内容里出现 `$` 紧接反引号**，或 `$&` / `$''` / `$$` 这类序列。不是每篇都有。这篇撞在刀刃上，而且它最近成了首页首篇——`check:live` 抽的正是首页首篇的 `alternate`，所以这条红这时候才露头。

## 四、修法：38 处 replacement 全改成函数形式

函数形式的 replacement 返回值**不做** `$` 展开：

```js
// 改后：函数形式，返回值原样插入
.replace(/<main class="wrap" id="page"[^>]*>[\s\S]*?<\/main>/,
  () => `<main class="wrap wrap-post" id="page" tabindex="-1">${article}</main>`)
```

带捕获组的保持语义，接收匹配组参数：

```js
// 改前
.replace(/(<h1 id="hero-title"[^>]*>)[\s\S]*?(<\/h1>)/, `$1${esc(title)}$2`)
// 改后
.replace(/(<h1 id="hero-title"[^>]*>)[\s\S]*?(<\/h1>)/, (_m, p1, p2) => `${p1}${esc(title)}${p2}`)
```

`git show --numstat 454cdd4`：`src/index.js` **47 增 / 41 删**，38 处 `.replace` 改写。覆盖了文章（SEO、head 脚本、正文）、列表、归档、友链、栏目、标签页、搜索、主题注入、页脚、LD-JSON、统计——凡是第二个参数来自用户内容的地方。

有个直觉上的捷径是「给 `$` 做转义」，走不通：`esc()` 处理的是 `& < > " ''`，`$` 不是 HTML 特殊字符，转义函数压根不碰它。这是**替换语义**层的问题，只能在调用方式上换掉。

## 五、守卫：正则没抓住，括号配平才抓住

断言要能红才算断言——先写守卫，再改坏它验证。

第一版判据想得很省事：`args.match(/`[^`]*\$\{[^`]*`/)`，想直接看出「模板里带插值」。打脸得很直接：把一处改回字符串形式，守卫**还是绿的**。原因是非贪婪的 `[^;]*?` 在 `ld.join(''\n'')` 的内层 `)` 处提前收口，捕获到的参数串是残的。

重写成按括号/引号配平来切参数（`callArgs` + `replacementOf` 两个函数，字符级扫描，遇到引号就跳过），判据只留一条：

```js
// 字符串模板 + 含插值 + 不是箭头函数 → 风险
if (rep.startsWith(''`'') && rep.includes(''${'') && !/^\(?[\w, ]*\)?\s*=>/.test(rep)) {
  risks.push(...);
}
```

纯字面量的 replacement（比如 `''</body>''`）放过——没有用户内容就展开不了。光扫源码还不够，再加一条行为自检：同一段含「`$` 接反引号」的 body，字符串形式 head 数变 2、函数形式保持 1。

改坏复验这次抓到了 **2 处**：一处是我改坏的那行，另一处是漏网的栏目条注入——`''<!--CATBAR-->''` 的 replacement 里拼了 `${rows}`（rows 是栏目名，同样是用户内容），也一起改成函数形式。还原、重跑，绿。守卫脚本 `scripts/test-replace-injection.mjs`（106 行）已进 `npm test`。

这和之前写过的[「判据只测了诚实的那一半」](/p/gate-only-covered-the-honest-half)是一个毛病：正则看着在扫代码，实际扫的是一段被截断的参数串。

## 六、上线与验真

部署前基线本来就在 145/1——这条红正是这次要修的，`deploy.mjs` 的预检会阻断，所以显式走 `npm run deploy -- --skip-live-precheck`（只跳过部署前基线，部署后体检照跑）。

结果：

| 阶段 | P-010 | sitemap |
|---|---|---|
| 部署前基线 | 145 / 1 | — |
| 部署后首检 | 146 / 0 | 13 / 0 |
| 独立复跑 | 146 / 0 | 13 / 0 |

线上再抓一次那篇文章：

```text
doctype 1（原 2）
alternate 1（原 2）
正文 `gif)$` 原样保留
```

正文里的正则没有被改动一个字节——被改的只是它被拼进页面时用的那个 `replace` 的写法。上线后 `check:live` 复跑不再见红，也没撞到部署后缓存窗口的假红（参见[部署后体检红了，先别重发](/p/post-deploy-check-false-red)）。

## 怎么自己验一遍

```bash
# 1) 复现美元号接反引号的展开：字符串形式复制 head、函数形式不复制
node -e ''const tpl="<html><head><link rel=\"alternate\"></head><body><main>旧</main></body></html>";
const a="<div>正则 `^image/(png|gif)$` 收尾</div>";
const bad=tpl.replace(/<main>[\s\S]*?<\/main>/, `<main>${a}</main>`);
const good=tpl.replace(/<main>[\s\S]*?<\/main>/, () => `<main>${a}</main>`);
console.log((bad.match(/<head>/g)||[]).length, (good.match(/<head>/g)||[]).length);''
# 输出 2 1

# 2) 守卫脚本（已进 npm test）
node scripts/test-replace-injection.mjs
# ok  美元号反引号展开行为自检 ...
# ok  SSR 注入全部用函数形式 replacement ...

# 3) 线上文章页：两个计数都该是 1
curl -s "https://exia.de5.net/p/rss-enclosure-cover" -o p.html
node -e ''const s=require("fs").readFileSync("p.html","utf8");
console.log((s.match(/<!doctype html>/gi)||[]).length, (s.match(/rel="alternate"/g)||[]).length);''
# 1 1
```

改坏验证：把 `src/index.js` 里任一处 `() => ...` 改回字符串形式，第 2 步必红，改回即绿。

**出处**：`src/index.js` 的 SSR 注入链、`scripts/test-replace-injection.mjs`、`content/25-rss-enclosure-cover.md`（触发源）。commit `454cdd4`，`v1.2.15`。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>线上体检只有一条红：<code>/p/rss-enclosure-cover</code> 这一页有两条 <code>rel=&quot;alternate&quot;</code>，<code>[P-010]</code> 从 146 通过掉到 145 通过 1 失败。多出来的不是第二条 RSS 声明，是一整份重复的 <code>&lt;head&gt;</code>——它出现在<strong>正文</strong>里。</p>
<p>根因在 SSR 的注入写法：<code>src/index.js</code> 里用 <code>.replace(占位符, 模板字符串)</code> 把正文拼进页面，模板字符串的 <code>${...}</code> 里插入了渲染后的正文。第二个参数是字符串，而字符串里的 <code>$</code> 有语法含义。那篇文章正文的表格里用行内代码写了正则字面量 <code>^image/(png|webp|jpeg|avif|gif)$</code>，渲染后 <code>$</code> 紧贴着收尾的反引号；JS 把 replacement 里的「<code>$</code> 接反引号」这组两字符序列展开成「匹配位置之前的所有内容」——从文档开头到 <code>&lt;main&gt;</code> 的整份 <code>&lt;head&gt;</code>（含 <code>&lt;title&gt;</code>、<code>&lt;meta&gt;</code>、<code>&lt;link rel=&quot;alternate&quot;&gt;</code>）被重新插进正文。doctype 变成两份，<code>alternate</code> 变成两条。</p>
<p>修法不是转义 <code>$</code>，是把所有注入点的 replacement 改成函数形式 <code>() =&gt; 模板字符串</code>。函数返回值原样插入，不做 <code>$</code> 展开。<code>src/index.js</code> 一共改了 38 处 <code>.replace</code>（+47/−41 行）。再补一个守卫脚本 <code>scripts/test-replace-injection.mjs</code>：扫描所有「字符串模板 + 含插值」的注入并判红，另加「<code>$</code> 接反引号」行为自检；改坏复验时还顺带揪出一处漏网的栏目条注入。部署后线上回到 <strong>146 通过 / 0 失败</strong>。</p>
<h2 id="一-145-1-红的是哪一条"><a class="h-anchor" href="#一-145-1-红的是哪一条">#</a>一、145/1：红的是哪一条</h2>
<p><code>check:live</code> 的失败摘要就一行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">失败项：
  - [RSS] 每类页面正好一条 rel=alternate
[P-010] FAIL  145 通过，1 失败</code></pre></div>
<p><code>curl</code> 那一页，按标签数：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s <span class="tok-s">&quot;https://exia.de5.net/p/rss-enclosure-cover&quot;</span> -o p.html
<span class="tok-k">node</span> -e &#39;const s=<span class="tok-f">require</span>(<span class="tok-s">&quot;fs&quot;</span>).<span class="tok-f">readFileSync</span>(<span class="tok-s">&quot;p.html&quot;</span>,<span class="tok-s">&quot;utf8&quot;</span>);
console.<span class="tok-f">log</span>(<span class="tok-s">&quot;doctype&quot;</span>, (s.<span class="tok-f">match</span>(/&lt;!doctype html&gt;/gi)||[]).length);
console.<span class="tok-f">log</span>(<span class="tok-s">&quot;alternate&quot;</span>, (s.<span class="tok-f">match</span>(/rel=<span class="tok-s">&quot;alternate&quot;</span>/g)||[]).length);&#39;
<span class="tok-c"># doctype 2</span>
<span class="tok-c"># alternate 2</span></code></pre></div>
<p>正常的文章页：doctype 1、alternate 1。第一份在文档头部第 12 行，第二份在第 256 行——文章正文中间。<code>&lt;!doctype html&gt;</code> 是不可能靠 Markdown 渲染规则凭空长出来的，一定是拼装环节把另一份文档的片段带了进来。</p>
<h2 id="二-先排除数据-d1-和渲染都是干净的"><a class="h-anchor" href="#二-先排除数据-d1-和渲染都是干净的">#</a>二、先排除数据：D1 和渲染都是干净的</h2>
<p>我第一反应是查数据：是不是入库时 <code>html_content</code> 被污染了，正文里存进了第二份页面。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">sql</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-sql">SELECT <span class="tok-f">instr</span>(<span class="tok-f">lower</span>(html_content), <span class="tok-s">&#39;doctype&#39;</span>) AS d,
       <span class="tok-f">instr</span>(<span class="tok-f">lower</span>(html_content), <span class="tok-s">&#39;alternate&#39;</span>) AS a,
       <span class="tok-f">length</span>(html_content) AS len
FROM posts WHERE slug = <span class="tok-s">&#39;rss-enclosure-cover&#39;</span>;
-- d = <span class="tok-n">0</span> · a = <span class="tok-n">0</span></code></pre></div>
<p>再用源文件本地渲染一遍，看是不是 Markdown 渲染器的问题：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">node</span> --input-type=module -e &#39;
import { readFileSync } from <span class="tok-s">&quot;node:fs&quot;</span>;
import { renderBody } from <span class="tok-s">&quot;./public/md.js&quot;</span>;
const md = <span class="tok-f">readFileSync</span>(<span class="tok-s">&quot;content/25-rss-enclosure-cover.md&quot;</span>, <span class="tok-s">&quot;utf8&quot;</span>);
const html = <span class="tok-f">renderBody</span>(md);
console.<span class="tok-f">log</span>((html.<span class="tok-f">match</span>(/&lt;!doctype/gi) || []).length, (html.<span class="tok-f">match</span>(/rel=<span class="tok-s">&quot;alternate&quot;</span>/g) || []).length);
&#39;
<span class="tok-c"># 0 0</span></code></pre></div>
<p>两边都干净：库里没有第二份 head，渲染器也不产出它。问题只能在「渲染后的正文怎么被写进整页」这一步——也就是 <code>servePostPage</code> 的 SSR 注入。</p>
<p>这里还拐了个弯：<code>rssAlternate()</code> 在 <code>src/index.js</code> 里本来就有三处调用（静态壳、文章页 SSR、列表页），我一度以为是文章页把这条 link 注了两次。数了一遍那页的 <code>alternate</code> 是 2 条，不是 3 条，而且两条的位置差了一大截——不是同一条重复，是一整块内容被复制。这个猜测先放下。</p>
<h2 id="三-接反引号-replacement-里的美元号是语法"><a class="h-anchor" href="#三-接反引号-replacement-里的美元号是语法">#</a>三、<code>$</code> 接反引号：replacement 里的美元号是语法</h2>
<p>把那篇文章的 Markdown 翻出来，问题出在一个表格单元格里：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">markdown</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-markdown">| MIME | 全部匹配 <span class="tok-s">`^image/(png|webp|jpeg|avif|gif)$`</span> | 不看后缀 |</code></pre></div>
<p>渲染之后，代码行内原样保留，变成 <code>...gif)$</code> 紧跟着一个反引号。然后 SSR 把整篇正文往模板里拼：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 改前：字符串形式的 replacement</span>
.<span class="tok-f">replace</span>(/&lt;main <span class="tok-k">class</span>=<span class="tok-s">&quot;wrap&quot;</span> id=<span class="tok-s">&quot;page&quot;</span>[^&gt;]*&gt;[\s\S]*?&lt;\/main&gt;/,
  <span class="tok-s">`&lt;main class=&quot;wrap wrap-post&quot; id=&quot;page&quot; tabindex=&quot;-1&quot;&gt;${article}&lt;/main&gt;`</span>)</code></pre></div>
<p><code>String.prototype.replace</code> 的第二个参数是<strong>字符串</strong>时，里面的 <code>$</code> 不是普通字符，是替换模式：</p>
<div class="table-wrap"><table><thead><tr><th>写法</th><th>展开成</th></tr></thead><tbody><tr><td><code>$$</code></td><td>一个 <code>$</code></td></tr><tr><td><code>$&amp;</code></td><td>匹配到的整段子串</td></tr><tr><td><code>$</code> 后接反引号</td><td>匹配位置<strong>之前</strong>的全部字符串</td></tr><tr><td><code>$&#39;</code></td><td>匹配位置<strong>之后</strong>的全部字符串</td></tr><tr><td><code>$1</code>…<code>$99</code></td><td>第 n 个捕获组</td></tr></tbody></table></div>
<p>正文里的「<code>$</code> 接反引号」正好撞上第三行：展开成「匹配位置之前的所有内容」。这次匹配的位置是 <code>/&lt;main ...&gt;/</code>，它之前的内容就是从 <code>&lt;!doctype html&gt;</code> 到 <code>&lt;main&gt;</code> 的全部——完整的 <code>&lt;head&gt;</code> 连带 <code>alternate</code>。于是整份 head 被插进正文，页面里因此多出一个 doctype、一条 alternate。</p>
<p>复现只要六行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> tpl = <span class="tok-s">&#39;&lt;html&gt;&lt;head&gt;&lt;link rel=&quot;alternate&quot;&gt;&lt;/head&gt;&lt;body&gt;&lt;main&gt;旧&lt;/main&gt;&lt;/body&gt;&lt;/html&gt;&#39;</span>;
<span class="tok-k">const</span> article = <span class="tok-s">&#39;&lt;div class=&quot;md&quot;&gt;正则 `^image/(png|gif)$` 收尾&lt;/div&gt;&#39;</span>;
<span class="tok-k">const</span> pattern = /&lt;main&gt;[\s\S]*?&lt;\/main&gt;/;

<span class="tok-k">const</span> bad  = tpl.<span class="tok-f">replace</span>(pattern, <span class="tok-s">`&lt;main&gt;${article}&lt;/main&gt;`</span>);
<span class="tok-k">const</span> good = tpl.<span class="tok-f">replace</span>(pattern, () =&gt; <span class="tok-s">`&lt;main&gt;${article}&lt;/main&gt;`</span>);
console.<span class="tok-f">log</span>((bad.<span class="tok-f">match</span>(/&lt;head&gt;/g) || []).length);   <span class="tok-c">// 2</span>
console.<span class="tok-f">log</span>((good.<span class="tok-f">match</span>(/&lt;head&gt;/g) || []).length);  <span class="tok-c">// 1</span></code></pre></div>
<p>为什么之前几十篇都没炸：触发条件是<strong>用户内容里出现 <code>$</code> 紧接反引号</strong>，或 <code>$&amp;</code> / <code>$&#39;</code> / <code>$$</code> 这类序列。不是每篇都有。这篇撞在刀刃上，而且它最近成了首页首篇——<code>check:live</code> 抽的正是首页首篇的 <code>alternate</code>，所以这条红这时候才露头。</p>
<h2 id="四-修法-38-处-replacement-全改成函数形式"><a class="h-anchor" href="#四-修法-38-处-replacement-全改成函数形式">#</a>四、修法：38 处 replacement 全改成函数形式</h2>
<p>函数形式的 replacement 返回值<strong>不做</strong> <code>$</code> 展开：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 改后：函数形式，返回值原样插入</span>
.<span class="tok-f">replace</span>(/&lt;main <span class="tok-k">class</span>=<span class="tok-s">&quot;wrap&quot;</span> id=<span class="tok-s">&quot;page&quot;</span>[^&gt;]*&gt;[\s\S]*?&lt;\/main&gt;/,
  () =&gt; <span class="tok-s">`&lt;main class=&quot;wrap wrap-post&quot; id=&quot;page&quot; tabindex=&quot;-1&quot;&gt;${article}&lt;/main&gt;`</span>)</code></pre></div>
<p>带捕获组的保持语义，接收匹配组参数：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 改前</span>
.<span class="tok-f">replace</span>(/(&lt;h1 id=<span class="tok-s">&quot;hero-title&quot;</span>[^&gt;]*&gt;)[\s\S]*?(&lt;\/h1&gt;)/, <span class="tok-s">`$1${esc(title)}$2`</span>)
<span class="tok-c">// 改后</span>
.<span class="tok-f">replace</span>(/(&lt;h1 id=<span class="tok-s">&quot;hero-title&quot;</span>[^&gt;]*&gt;)[\s\S]*?(&lt;\/h1&gt;)/, (_m, p1, p2) =&gt; <span class="tok-s">`${p1}${esc(title)}${p2}`</span>)</code></pre></div>
<p><code>git show --numstat 454cdd4</code>：<code>src/index.js</code> <strong>47 增 / 41 删</strong>，38 处 <code>.replace</code> 改写。覆盖了文章（SEO、head 脚本、正文）、列表、归档、友链、栏目、标签页、搜索、主题注入、页脚、LD-JSON、统计——凡是第二个参数来自用户内容的地方。</p>
<p>有个直觉上的捷径是「给 <code>$</code> 做转义」，走不通：<code>esc()</code> 处理的是 <code>&amp; &lt; &gt; &quot; &#39;</code>，<code>$</code> 不是 HTML 特殊字符，转义函数压根不碰它。这是<strong>替换语义</strong>层的问题，只能在调用方式上换掉。</p>
<h2 id="五-守卫-正则没抓住-括号配平才抓住"><a class="h-anchor" href="#五-守卫-正则没抓住-括号配平才抓住">#</a>五、守卫：正则没抓住，括号配平才抓住</h2>
<p>断言要能红才算断言——先写守卫，再改坏它验证。</p>
<p>第一版判据想得很省事：<code>args.match(/</code>[^<code>]*\$\{[^</code>]*<code>/)</code>，想直接看出「模板里带插值」。打脸得很直接：把一处改回字符串形式，守卫<strong>还是绿的</strong>。原因是非贪婪的 <code>[^;]*?</code> 在 <code>ld.join(&#39;\n&#39;)</code> 的内层 <code>)</code> 处提前收口，捕获到的参数串是残的。</p>
<p>重写成按括号/引号配平来切参数（<code>callArgs</code> + <code>replacementOf</code> 两个函数，字符级扫描，遇到引号就跳过），判据只留一条：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 字符串模板 + 含插值 + 不是箭头函数 → 风险</span>
<span class="tok-k">if</span> (rep.<span class="tok-f">startsWith</span>(<span class="tok-s">&#39;`&#39;</span>) &amp;&amp; rep.<span class="tok-f">includes</span>(<span class="tok-s">&#39;${&#39;</span>) &amp;&amp; !/^\(?[\w, ]*\)?\s*=&gt;/.<span class="tok-f">test</span>(rep)) {
  risks.<span class="tok-f">push</span>(...);
}</code></pre></div>
<p>纯字面量的 replacement（比如 <code>&#39;&lt;/body&gt;&#39;</code>）放过——没有用户内容就展开不了。光扫源码还不够，再加一条行为自检：同一段含「<code>$</code> 接反引号」的 body，字符串形式 head 数变 2、函数形式保持 1。</p>
<p>改坏复验这次抓到了 <strong>2 处</strong>：一处是我改坏的那行，另一处是漏网的栏目条注入——<code>&#39;&lt;!--CATBAR--&gt;&#39;</code> 的 replacement 里拼了 <code>${rows}</code>（rows 是栏目名，同样是用户内容），也一起改成函数形式。还原、重跑，绿。守卫脚本 <code>scripts/test-replace-injection.mjs</code>（106 行）已进 <code>npm test</code>。</p>
<p>这和之前写过的<a href="/p/gate-only-covered-the-honest-half">「判据只测了诚实的那一半」</a>是一个毛病：正则看着在扫代码，实际扫的是一段被截断的参数串。</p>
<h2 id="六-上线与验真"><a class="h-anchor" href="#六-上线与验真">#</a>六、上线与验真</h2>
<p>部署前基线本来就在 145/1——这条红正是这次要修的，<code>deploy.mjs</code> 的预检会阻断，所以显式走 <code>npm run deploy -- --skip-live-precheck</code>（只跳过部署前基线，部署后体检照跑）。</p>
<p>结果：</p>
<div class="table-wrap"><table><thead><tr><th>阶段</th><th>P-010</th><th>sitemap</th></tr></thead><tbody><tr><td>部署前基线</td><td>145 / 1</td><td>—</td></tr><tr><td>部署后首检</td><td>146 / 0</td><td>13 / 0</td></tr><tr><td>独立复跑</td><td>146 / 0</td><td>13 / 0</td></tr></tbody></table></div>
<p>线上再抓一次那篇文章：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">doctype 1（原 2）
alternate 1（原 2）
正文 `gif)$` 原样保留</code></pre></div>
<p>正文里的正则没有被改动一个字节——被改的只是它被拼进页面时用的那个 <code>replace</code> 的写法。上线后 <code>check:live</code> 复跑不再见红，也没撞到部署后缓存窗口的假红（参见<a href="/p/post-deploy-check-false-red">部署后体检红了，先别重发</a>）。</p>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 1) 复现美元号接反引号的展开：字符串形式复制 head、函数形式不复制</span>
<span class="tok-k">node</span> -e &#39;const tpl=<span class="tok-s">&quot;&lt;html&gt;&lt;head&gt;&lt;link rel=\&quot;alternate\&quot;&gt;&lt;/head&gt;&lt;body&gt;&lt;main&gt;旧&lt;/main&gt;&lt;/body&gt;&lt;/html&gt;&quot;</span>;
const a=<span class="tok-s">&quot;&lt;div&gt;正则 `^image/(png|gif)$` 收尾&lt;/div&gt;&quot;</span>;
const bad=tpl.<span class="tok-f">replace</span>(/&lt;main&gt;[\s\S]*?&lt;\/main&gt;/, <span class="tok-s">`&lt;main&gt;${a}&lt;/main&gt;`</span>);
const good=tpl.<span class="tok-f">replace</span>(/&lt;main&gt;[\s\S]*?&lt;\/main&gt;/, () =&gt; <span class="tok-s">`&lt;main&gt;${a}&lt;/main&gt;`</span>);
console.<span class="tok-f">log</span>((bad.<span class="tok-f">match</span>(/&lt;head&gt;/g)||[]).length, (good.<span class="tok-f">match</span>(/&lt;head&gt;/g)||[]).length);&#39;
<span class="tok-c"># 输出 2 1</span>

<span class="tok-c"># 2) 守卫脚本（已进 npm test）</span>
<span class="tok-k">node</span> scripts/test-replace-injection.mjs
<span class="tok-c"># ok  美元号反引号展开行为自检 ...</span>
<span class="tok-c"># ok  SSR 注入全部用函数形式 replacement ...</span>

<span class="tok-c"># 3) 线上文章页：两个计数都该是 1</span>
<span class="tok-k">curl</span> -s <span class="tok-s">&quot;https://exia.de5.net/p/rss-enclosure-cover&quot;</span> -o p.html
<span class="tok-k">node</span> -e &#39;const s=<span class="tok-f">require</span>(<span class="tok-s">&quot;fs&quot;</span>).<span class="tok-f">readFileSync</span>(<span class="tok-s">&quot;p.html&quot;</span>,<span class="tok-s">&quot;utf8&quot;</span>);
console.<span class="tok-f">log</span>((s.<span class="tok-f">match</span>(/&lt;!doctype html&gt;/gi)||[]).length, (s.<span class="tok-f">match</span>(/rel=<span class="tok-s">&quot;alternate&quot;</span>/g)||[]).length);&#39;
<span class="tok-c"># 1 1</span></code></pre></div>
<p>改坏验证：把 <code>src/index.js</code> 里任一处 <code>() =&gt; ...</code> 改回字符串形式，第 2 步必红，改回即绿。</p>
<p><strong>出处</strong>：<code>src/index.js</code> 的 SSR 注入链、<code>scripts/test-replace-injection.mjs</code>、<code>content/25-rss-enclosure-cover.md</code>（触发源）。commit <code>454cdd4</code>，<code>v1.2.15</code>。</p>', cover_body = '',
                 summary = '线上体检从 146/0 掉到 145/1，唯一红是 /p/rss-enclosure-cover 出现两条 rel=alternate。查 D1 的 html_content：doctype 与 alternate 计数都是 0；本地 renderBody 输出也是 0——数据与渲染都干净。根因在 SSR 注入：src/index.js 用字符串形式的 .replace(占位, `<main>${article}</main>`) 拼正文，文章表格里一个正则字面量 ...gif)$ 让 $ 紧贴反引号，replacement 里的 $` 被 String.replace 展开成匹配位置之前的全部内容——从文档开头到 <main> 的整份 <head> 被重新插进正文。修法：src/index.js 38 处 .replace 的 replacement 全改函数形式 () => ...，带捕获组用 (_m,p1,p2)=>...；函数返回值不做 $ 展开。新增守卫 scripts/test-replace-injection.mjs：括号配平切参数、只抓「字符串模板 + 含插值 + 非箭头函数」，加 $` 行为自检；改坏复验必红，并顺带揪出 catbar 一处漏网；已进 npm test。部署后 146/0。', category = 'log',
                 published_at = '2027-09-29 01:00:00', updated_at = datetime('now')
  WHERE slug = 'replace-dollar-expansion';

INSERT INTO tags (name) VALUES ('javascript') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'replace-dollar-expansion' AND t.name = 'javascript';
INSERT INTO tags (name) VALUES ('ssr') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'replace-dollar-expansion' AND t.name = 'ssr';
INSERT INTO tags (name) VALUES ('rss') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'replace-dollar-expansion' AND t.name = 'rss';
INSERT INTO tags (name) VALUES ('regex') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'replace-dollar-expansion' AND t.name = 'regex';
INSERT INTO tags (name) VALUES ('debugging') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'replace-dollar-expansion' AND t.name = 'debugging';
INSERT INTO tags (name) VALUES ('testing') ON CONFLICT(name) DO NOTHING;
INSERT OR IGNORE INTO post_tags (post_id, tag_id)
  SELECT p.id, t.id FROM posts p, tags t WHERE p.slug = 'replace-dollar-expansion' AND t.name = 'testing';
