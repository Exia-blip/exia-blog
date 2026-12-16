-- 补内链（指向 rss-enclosure-cover），由 scripts/patch-crosslinks-1216.mjs 生成（2026-12-16 15:05:04）

UPDATE posts SET content = '## 结论

图片这件事拆开是三段，每段一个决策：**写**（预签名直传 R2，Worker 中转只做兜底）、**读**（一律走 `/img/` 代理，不给直链）、**选**（封面三层兜底，同一篇永远同一张）。三个都定了之后，还剩一个当时没想清楚的问题：`image/svg+xml` 到底放不放行。

放行了，但补了一道沙箱——这是写这篇文章时才发现漏掉的，前后响应头都贴在第四节。

## 一、写：签名直传，中转只做兜底

上传接口先问 R2 能不能直接收：

```js
  if (path === ''/upload-url'' && method === ''POST'') {
    const { res } = await requireUser(env, request);
    if (res) return res;

    const body = await request.json();
    const type = String(body.type || ''image/png'');
    if (!IMAGE_TYPES[type]) return err(''只支持 jpg/png/gif/webp/svg/avif'');

    const key = makeKey(body.name);
    try {
      const uploadUrl = await presignPut(env, key);
      return json({ ok: true, mode: ''direct'', key, uploadUrl, publicUrl });
    } catch {
      // 没配 S3 凭据 -> 走 Worker 中转
      return json({ ok: true, mode: ''proxy'', key, publicUrl });
    }
  }
```

`direct` 模式下，Worker 只做一件事：算一个 15 分钟有效的 PUT 签名。图片字节从浏览器直接进 R2，一个都不经过 Worker。这不是省事，是省三样东西——请求体大小、CPU 时间、子请求额度。

签名是自己搓的，`src/s3.js` 八十五行，纯 WebCrypto，没引 aws-sdk。理由很土：为了一个 PUT 装一整套 SDK，打包体积和冷启动都不值。SigV4 的密钥派生是四个 HMAC 串起来，先用 AWS 文档里的标准向量验一遍再谈别的：

```
$ node --input-type=module -e "import {deriveSigningKey,_hex} from ''./src/s3.js''; \
  console.log(_hex(await deriveSigningKey(''wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY'',''20150830'',''us-east-1'',''iam'')))"
derived  c4afb1cc5771d871763a393e44b703571b55cc28424d1a5e86da6ed3c154a4b9
expected c4afb1cc5771d871763a393e44b703571b55cc28424d1a5e86da6ed3c154a4b9
```

一模一样。这一步花五分钟，省掉后面所有"到底是我签错了还是 R2 不认"的排查。

前端拿到 URL 先试直传，挂了再退回中转：

```js
    if (r.mode === ''direct'') {
      try {
        const put = await fetch(r.uploadUrl, { method: ''PUT'',
          headers: { ''content-type'': file.type }, body: file });
        if (!put.ok) throw new Error(''R2 直传失败 '' + put.status);
      } catch (err) {
        // 直传失败（多半是 R2 CORS 没配）时回退到 Worker 中转
        const fd = new FormData(); fd.append(''file'', file);
        const r2 = await api(''/api/upload'', { method: ''POST'', body: fd });
        r.publicUrl = r2.publicUrl;
      }
    }
```

留这条退路是因为**直传依赖 R2 桶的 CORS 配置**，而那个配置在 Cloudflare 面板里改，改错了整条上传链路立刻全挂，报错还只说一个 `CORS error`。中转路径慢（图片过一遍 Worker），但它只依赖自己的域名，永远能用。慢的可用，比快的不可用强。

## 二、读：一律走 `/img/` 代理

R2 桶可以开公开域名，直连 `pub-xxx.r2.dev`。我没开，`R2_PUBLIC_BASE` 留空，所以写入正文的地址长这样：`/img/u/202611/abc123.png`。

```js
  const base = env.R2_PUBLIC_BASE ? env.R2_PUBLIC_BASE.replace(/\/$/, '''') : '''';
  const publicUrl = base ? `${base}/${key}` : `/img/${key}`;
```

代理层就这么几行：

```js
async function serveImage(env, key) {
  const obj = await env.BUCKET.get(decodeURIComponent(key));
  if (!obj) return new Response(''404 Not Found'', { status: 404 });

  const headers = new Headers();
  obj.writeHttpMetadata(headers);
  headers.set(''etag'', obj.httpEtag);
  headers.set(''cache-control'', ''public, max-age=31536000, immutable'');
  // …svg 的额外处理，见第四节
  return new Response(obj.body, { headers });
}
```

四条理由，按重要性排：

1. **地址里没有域名。** 今天走 `/img/`，明天想换图床、换桶、加一层图片处理，正文一个字节都不用改。直链把域名焊死在一百多篇文章里，换一次就是一次全站正则。
2. **同源。** 图片跟页面一个 origin，没有 CORS，`referrer` 也不会把读者来源泄给第三方存储。
3. **能在响应上加头。** 第四节那条 CSP 就是这么加上去的——直链模式下连改的地方都没有。
4. **`R2_PUBLIC_BASE` 是开关，不是架构。** 真要直连，改一个环境变量，`/img/` 这条路自动让位。

代价是每个图片请求过一次 Worker。但 `immutable` 一年 + CF 对 `svg/png/jpg` 这类扩展名默认缓存，绝大多数请求在边缘就返回了，回源只在第一次和缓存被清的时候。这个代价我认。

## 三、`toWebp()` 的 8% 门槛

上传前在浏览器里转 WebP，省的是访客流量和 Worker 出口。这套逻辑和 [编辑器自动保存那篇](/p/editor-autosave) 里 `toWebp()` 的注释是同一份，搬到上传链路上之后多了一个判断：上传是一次性的，转坏了没机会重来，所以短路只往"放弃转换"的方向走。这段代码里有四个短路，比转换本身重要：

```js
  if (!/^image\/(jpeg|png)$/.test(file.type)) return file;   // gif 会丢动画，svg 是矢量，都不碰
  const scale = Math.min(1, maxSide / Math.max(bmp.width, bmp.height));
  if (scale === 1 && file.size < 200 * 1024) return file;    // 本来就小，不折腾
  const blob = await new Promise((ok) => cv.toBlob(ok, ''image/webp'', quality));
  if (!blob || blob.size >= file.size * 0.92) return file;   // 省不到 8% 就不换格式
```

第三条是这篇最想说的：**转完不比原图小 8% 的，直接放弃**。已经压过一轮的截图、纯色 UI 图，转 WebP 经常只小 2% 甚至更大（WebP 无损模式对已经优化的 PNG 没优势）。为了 2% 换一个格式，代价是"图片名和扩展名对不上"、"老工具打不开"这些长期麻烦。

参数是长边 1600、质量 0.82。1600 的依据是正文栏 720px，两倍屏 1440，再留一点余量——不是"越大越好"，是"刚好够清晰"。

最后两个兜底：`createImageBitmap` 不存在（老浏览器）就直接传原图，`toBlob` 返回 null 也传原图。图片上传失败比图片没压缩严重得多。

## 四、SVG：放行，但先补一道沙箱

`IMAGE_TYPES` 里留着 `image/svg+xml`，因为矢量图对技术文章有真实用处：流程图、架构图、坐标轴，放大不糊，体积还小。

问题在于 **SVG 不是图片，是文档**。浏览器用 `<img>` 加载它时沙箱化，不执行脚本；但**直接访问那个 URL** 时，它就按 HTML 一样渲染——里面的 `<script>` 会跑，而且跑在 `https://exia.de5.net` 这个 origin 上。

写这篇之前，`/img/` 的响应是这样的：

```
HTTP/1.1 200 OK
Content-Type: image/svg+xml
Cache-Control: public, max-age=31536000, immutable
x-content-type-options: nosniff
x-frame-options: DENY
```

没有 CSP。我传了一个带 `<script>document.title="SVG_RAN"</script>` 的测试文件上去，直开就能执行（nosniff 拦不住，因为 content-type 本来就是对的；`x-frame-options` 只挡 iframe）。

链子是这样接的：`/api/upload-url` 的门槛是 `requireUser`，**任何登录用户都能上传**；上传完拿到 `/img/u/xxx.svg`；把链接发给管理员点开；脚本就以管理员的身份调同源接口——发文章、封 IP、读评论里的 IP 全都可以。会话 cookie 是 `HttpOnly` 的，偷不走，但根本不需要偷。

这和 [渲染器那篇](/p/editor-markdown-xss) 是同一个问题换个入口：那篇防的是"文本里的标签被当标签执行"，靠转义；这里转义完全不管用，因为文件本身就是合法的 `image/svg+xml`，一个字符都不用改。**转义管文字，沙箱管文件类型**，两条路各自堵各自的洞。

修法是在代理层按 content-type 加头，桶里的文件一个都不动：

```js
  const ct = (headers.get(''content-type'') || '''').toLowerCase();
  if (ct.includes(''svg'')) {
    headers.set(''content-security-policy'', "default-src ''none''; style-src ''unsafe-inline''; sandbox");
    headers.set(''content-disposition'', ''inline'');
  }
```

`sandbox` 让文档失去脚本能力，`default-src ''none''` 顺手掐掉外部资源。改完再测，同一个文件：

```
Content-Type: image/svg+xml
Content-Disposition: inline
content-security-policy: default-src ''none''; style-src ''unsafe-inline''; sandbox
x-content-type-options: nosniff
```

对照组（`/img/avatar/u36541432-96`，`image/jpeg`）没有这条 CSP——位图不需要，加上是噪音。

同一件事在封面层还有一半：`src/cover.js` 里正文首图如果是 `.svg` 就直接弃用，退回预设图。

```js
  if (/\.svg(\?|#|$)/i.test(url)) return '''';
  if (/(^|\/)(favicon|icon[-_.]|emoji)/i.test(url)) return '''';
```

不是安全考虑，是显示考虑：208×136 的缩略图框里塞一张矢量图，要么糊、要么被裁得看不出是什么。一列卡片里混着清晰和糊的，比全糊还难看。

## 五、封面三层兜底

`coverOf()` 的顺序不能改：

1. `posts.cover` —— 编辑器里手动指定，最高优先级；
2. 正文第一张图 —— 作者放图了就自动拿来当缩略图，不用再管封面；
3. 预设图 —— 纯文字文章也得有图，列表不能出现空洞。

第三层必须**稳定**：`/thumbs/auto-${(id % 6) + 1}.jpg`，id 单调递增，新文章天然轮到下一张，相邻卡片不会撞同一张；同一篇文章永远同一张（用 slug 哈希兜没有 id 的场景）。这条规则放在 `public/cover.js`，服务端和浏览器 import 同一份——不然 hydrate 时缩略图会闪一下换脸。

列表卡片用的是 416×272 的 WebP 版，一张约 1.5KB；`og:image` 和 RSS 仍然要 1200×784 的 JPG。同一张图两个尺寸，按用途取，不是为了省事全用大的。

这套 `coverOf()` 的取值顺序后来也直接决定了订阅流里的卡片封面：RSS 阅读器只认 `<enclosure>`，不读正文首图，而第三层预设图在 RSS 里被主动跳过，只放前两层，MIME 按真实后缀给。具体实测和取舍见 [RSS 阅读器卡片封面那篇](/p/rss-enclosure-cover)。

## 六、还欠的三笔账

1. **直传路径没有服务端大小上限。** 客户端拦 12MB（`if (file.size > 12 * 1024 * 1024)`），头像接口拦 4MB，但 `/upload-url` 只验 MIME 不验大小——因为签名在 PUT 之前就发出去了，那时还不知道文件多大。真要补，得把 `content-length` 写进签名头（或者用 R2 的对象大小约束）。现在的兜底是 R2 配额本身。
2. **正文大图没有多尺寸。** 只有封面做了 416px 缩略版，正文里的图只有原图一张，手机读者在下载 1600px 的图。`srcset` 需要服务端出多份，属于"知道该做、还没做"。
3. **上传只看声明的 MIME，不看文件头。** 把 SVG 改名成 `.png` 声明 `image/png` 能存进去，浏览器按 png 解 + `nosniff`，执行面是关着的；但白占配额这件事没人管。

这三条都不影响现在能用。写下来是为了下次别当它们不存在。

## 下一篇

编辑器系列到这篇收口。下一篇回到服务端：评论防滥用那三层——蜜罐、D1 限额（IP + 设备 cookie 双钥匙，UTC+8 换天）、可选 Turnstile，以及为什么"蜜罐被填了"应该返回 400 而不是静默成功。

#cloudflare #r2 #xss
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>图片这件事拆开是三段，每段一个决策：<strong>写</strong>（预签名直传 R2，Worker 中转只做兜底）、<strong>读</strong>（一律走 <code>/img/</code> 代理，不给直链）、<strong>选</strong>（封面三层兜底，同一篇永远同一张）。三个都定了之后，还剩一个当时没想清楚的问题：<code>image/svg+xml</code> 到底放不放行。</p>
<p>放行了，但补了一道沙箱——这是写这篇文章时才发现漏掉的，前后响应头都贴在第四节。</p>
<h2 id="一-写-签名直传-中转只做兜底"><a class="h-anchor" href="#一-写-签名直传-中转只做兜底">#</a>一、写：签名直传，中转只做兜底</h2>
<p>上传接口先问 R2 能不能直接收：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">  <span class="tok-k">if</span> (path === <span class="tok-s">&#39;/upload-url&#39;</span> &amp;&amp; method === <span class="tok-s">&#39;POST&#39;</span>) {
    <span class="tok-k">const</span> { res } = <span class="tok-k">await</span> <span class="tok-f">requireUser</span>(env, request);
    <span class="tok-k">if</span> (res) <span class="tok-k">return</span> res;

    <span class="tok-k">const</span> body = <span class="tok-k">await</span> request.<span class="tok-f">json</span>();
    <span class="tok-k">const</span> type = <span class="tok-f">String</span>(body.type || <span class="tok-s">&#39;image/png&#39;</span>);
    <span class="tok-k">if</span> (!IMAGE_TYPES[type]) <span class="tok-k">return</span> <span class="tok-f">err</span>(<span class="tok-s">&#39;只支持 jpg/png/gif/webp/svg/avif&#39;</span>);

    <span class="tok-k">const</span> key = <span class="tok-f">makeKey</span>(body.name);
    <span class="tok-k">try</span> {
      <span class="tok-k">const</span> uploadUrl = <span class="tok-k">await</span> <span class="tok-f">presignPut</span>(env, key);
      <span class="tok-k">return</span> <span class="tok-f">json</span>({ ok: <span class="tok-k">true</span>, mode: <span class="tok-s">&#39;direct&#39;</span>, key, uploadUrl, publicUrl });
    } <span class="tok-k">catch</span> {
      <span class="tok-c">// 没配 S3 凭据 -&gt; 走 Worker 中转</span>
      <span class="tok-k">return</span> <span class="tok-f">json</span>({ ok: <span class="tok-k">true</span>, mode: <span class="tok-s">&#39;proxy&#39;</span>, key, publicUrl });
    }
  }</code></pre></div>
<p><code>direct</code> 模式下，Worker 只做一件事：算一个 15 分钟有效的 PUT 签名。图片字节从浏览器直接进 R2，一个都不经过 Worker。这不是省事，是省三样东西——请求体大小、CPU 时间、子请求额度。</p>
<p>签名是自己搓的，<code>src/s3.js</code> 八十五行，纯 WebCrypto，没引 aws-sdk。理由很土：为了一个 PUT 装一整套 SDK，打包体积和冷启动都不值。SigV4 的密钥派生是四个 HMAC 串起来，先用 AWS 文档里的标准向量验一遍再谈别的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">$ node --input-type=module -e &quot;import {deriveSigningKey,_hex} from &#39;./src/s3.js&#39;; \
  console.log(_hex(await deriveSigningKey(&#39;wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY&#39;,&#39;20150830&#39;,&#39;us-east-1&#39;,&#39;iam&#39;)))&quot;
derived  c4afb1cc5771d871763a393e44b703571b55cc28424d1a5e86da6ed3c154a4b9
expected c4afb1cc5771d871763a393e44b703571b55cc28424d1a5e86da6ed3c154a4b9</code></pre></div>
<p>一模一样。这一步花五分钟，省掉后面所有&quot;到底是我签错了还是 R2 不认&quot;的排查。</p>
<p>前端拿到 URL 先试直传，挂了再退回中转：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">    <span class="tok-k">if</span> (r.mode === <span class="tok-s">&#39;direct&#39;</span>) {
      <span class="tok-k">try</span> {
        <span class="tok-k">const</span> put = <span class="tok-k">await</span> <span class="tok-f">fetch</span>(r.uploadUrl, { method: <span class="tok-s">&#39;PUT&#39;</span>,
          headers: { <span class="tok-s">&#39;content-type&#39;</span>: file.type }, body: file });
        <span class="tok-k">if</span> (!put.ok) <span class="tok-k">throw</span> <span class="tok-k">new</span> <span class="tok-f">Error</span>(<span class="tok-s">&#39;R2 直传失败 &#39;</span> + put.status);
      } <span class="tok-k">catch</span> (err) {
        <span class="tok-c">// 直传失败（多半是 R2 CORS 没配）时回退到 Worker 中转</span>
        <span class="tok-k">const</span> fd = <span class="tok-k">new</span> <span class="tok-f">FormData</span>(); fd.<span class="tok-f">append</span>(<span class="tok-s">&#39;file&#39;</span>, file);
        <span class="tok-k">const</span> r2 = <span class="tok-k">await</span> <span class="tok-f">api</span>(<span class="tok-s">&#39;/api/upload&#39;</span>, { method: <span class="tok-s">&#39;POST&#39;</span>, body: fd });
        r.publicUrl = r2.publicUrl;
      }
    }</code></pre></div>
<p>留这条退路是因为<strong>直传依赖 R2 桶的 CORS 配置</strong>，而那个配置在 Cloudflare 面板里改，改错了整条上传链路立刻全挂，报错还只说一个 <code>CORS error</code>。中转路径慢（图片过一遍 Worker），但它只依赖自己的域名，永远能用。慢的可用，比快的不可用强。</p>
<h2 id="二-读-一律走-img-代理"><a class="h-anchor" href="#二-读-一律走-img-代理">#</a>二、读：一律走 <code>/img/</code> 代理</h2>
<p>R2 桶可以开公开域名，直连 <code>pub-xxx.r2.dev</code>。我没开，<code>R2_PUBLIC_BASE</code> 留空，所以写入正文的地址长这样：<code>/img/u/202611/abc123.png</code>。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">  <span class="tok-k">const</span> base = env.R2_PUBLIC_BASE ? env.R2_PUBLIC_BASE.<span class="tok-f">replace</span>(/\/$/, <span class="tok-s">&#39;&#39;</span>) : <span class="tok-s">&#39;&#39;</span>;
  <span class="tok-k">const</span> publicUrl = base ? <span class="tok-s">`${base}/${key}`</span> : <span class="tok-s">`/img/${key}`</span>;</code></pre></div>
<p>代理层就这么几行：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">serveImage</span>(env, key) {
  <span class="tok-k">const</span> obj = <span class="tok-k">await</span> env.BUCKET.<span class="tok-k">get</span>(<span class="tok-f">decodeURIComponent</span>(key));
  <span class="tok-k">if</span> (!obj) <span class="tok-k">return</span> <span class="tok-k">new</span> <span class="tok-f">Response</span>(<span class="tok-s">&#39;404 Not Found&#39;</span>, { status: <span class="tok-n">404</span> });

  <span class="tok-k">const</span> headers = <span class="tok-k">new</span> <span class="tok-f">Headers</span>();
  obj.<span class="tok-f">writeHttpMetadata</span>(headers);
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;etag&#39;</span>, obj.httpEtag);
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;cache-control&#39;</span>, <span class="tok-s">&#39;public, max-age=31536000, immutable&#39;</span>);
  <span class="tok-c">// …svg 的额外处理，见第四节</span>
  <span class="tok-k">return</span> <span class="tok-k">new</span> <span class="tok-f">Response</span>(obj.body, { headers });
}</code></pre></div>
<p>四条理由，按重要性排：</p>
<ol><li><strong>地址里没有域名。</strong> 今天走 <code>/img/</code>，明天想换图床、换桶、加一层图片处理，正文一个字节都不用改。直链把域名焊死在一百多篇文章里，换一次就是一次全站正则。</li><li><strong>同源。</strong> 图片跟页面一个 origin，没有 CORS，<code>referrer</code> 也不会把读者来源泄给第三方存储。</li><li><strong>能在响应上加头。</strong> 第四节那条 CSP 就是这么加上去的——直链模式下连改的地方都没有。</li><li><strong><code>R2_PUBLIC_BASE</code> 是开关，不是架构。</strong> 真要直连，改一个环境变量，<code>/img/</code> 这条路自动让位。</li></ol>
<p>代价是每个图片请求过一次 Worker。但 <code>immutable</code> 一年 + CF 对 <code>svg/png/jpg</code> 这类扩展名默认缓存，绝大多数请求在边缘就返回了，回源只在第一次和缓存被清的时候。这个代价我认。</p>
<h2 id="三-towebp-的-8-门槛"><a class="h-anchor" href="#三-towebp-的-8-门槛">#</a>三、<code>toWebp()</code> 的 8% 门槛</h2>
<p>上传前在浏览器里转 WebP，省的是访客流量和 Worker 出口。这套逻辑和 <a href="/p/editor-autosave">编辑器自动保存那篇</a> 里 <code>toWebp()</code> 的注释是同一份，搬到上传链路上之后多了一个判断：上传是一次性的，转坏了没机会重来，所以短路只往&quot;放弃转换&quot;的方向走。这段代码里有四个短路，比转换本身重要：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">  <span class="tok-k">if</span> (!/^image\/(jpeg|png)$/.<span class="tok-f">test</span>(file.type)) <span class="tok-k">return</span> file;   <span class="tok-c">// gif 会丢动画，svg 是矢量，都不碰</span>
  <span class="tok-k">const</span> scale = Math.<span class="tok-f">min</span>(<span class="tok-n">1</span>, maxSide / Math.<span class="tok-f">max</span>(bmp.width, bmp.height));
  <span class="tok-k">if</span> (scale === <span class="tok-n">1</span> &amp;&amp; file.size &lt; <span class="tok-n">200</span> * <span class="tok-n">1024</span>) <span class="tok-k">return</span> file;    <span class="tok-c">// 本来就小，不折腾</span>
  <span class="tok-k">const</span> blob = <span class="tok-k">await</span> <span class="tok-k">new</span> <span class="tok-f">Promise</span>((ok) =&gt; cv.<span class="tok-f">toBlob</span>(ok, <span class="tok-s">&#39;image/webp&#39;</span>, quality));
  <span class="tok-k">if</span> (!blob || blob.size &gt;= file.size * <span class="tok-n">0.92</span>) <span class="tok-k">return</span> file;   <span class="tok-c">// 省不到 8% 就不换格式</span></code></pre></div>
<p>第三条是这篇最想说的：<strong>转完不比原图小 8% 的，直接放弃</strong>。已经压过一轮的截图、纯色 UI 图，转 WebP 经常只小 2% 甚至更大（WebP 无损模式对已经优化的 PNG 没优势）。为了 2% 换一个格式，代价是&quot;图片名和扩展名对不上&quot;、&quot;老工具打不开&quot;这些长期麻烦。</p>
<p>参数是长边 1600、质量 0.82。1600 的依据是正文栏 720px，两倍屏 1440，再留一点余量——不是&quot;越大越好&quot;，是&quot;刚好够清晰&quot;。</p>
<p>最后两个兜底：<code>createImageBitmap</code> 不存在（老浏览器）就直接传原图，<code>toBlob</code> 返回 null 也传原图。图片上传失败比图片没压缩严重得多。</p>
<h2 id="四-svg-放行-但先补一道沙箱"><a class="h-anchor" href="#四-svg-放行-但先补一道沙箱">#</a>四、SVG：放行，但先补一道沙箱</h2>
<p><code>IMAGE_TYPES</code> 里留着 <code>image/svg+xml</code>，因为矢量图对技术文章有真实用处：流程图、架构图、坐标轴，放大不糊，体积还小。</p>
<p>问题在于 <strong>SVG 不是图片，是文档</strong>。浏览器用 <code>&lt;img&gt;</code> 加载它时沙箱化，不执行脚本；但<strong>直接访问那个 URL</strong> 时，它就按 HTML 一样渲染——里面的 <code>&lt;script&gt;</code> 会跑，而且跑在 <code>https://exia.de5.net</code> 这个 origin 上。</p>
<p>写这篇之前，<code>/img/</code> 的响应是这样的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">HTTP/1.1 200 OK
Content-Type: image/svg+xml
Cache-Control: public, max-age=31536000, immutable
x-content-type-options: nosniff
x-frame-options: DENY</code></pre></div>
<p>没有 CSP。我传了一个带 <code>&lt;script&gt;document.title=&quot;SVG_RAN&quot;&lt;/script&gt;</code> 的测试文件上去，直开就能执行（nosniff 拦不住，因为 content-type 本来就是对的；<code>x-frame-options</code> 只挡 iframe）。</p>
<p>链子是这样接的：<code>/api/upload-url</code> 的门槛是 <code>requireUser</code>，<strong>任何登录用户都能上传</strong>；上传完拿到 <code>/img/u/xxx.svg</code>；把链接发给管理员点开；脚本就以管理员的身份调同源接口——发文章、封 IP、读评论里的 IP 全都可以。会话 cookie 是 <code>HttpOnly</code> 的，偷不走，但根本不需要偷。</p>
<p>这和 <a href="/p/editor-markdown-xss">渲染器那篇</a> 是同一个问题换个入口：那篇防的是&quot;文本里的标签被当标签执行&quot;，靠转义；这里转义完全不管用，因为文件本身就是合法的 <code>image/svg+xml</code>，一个字符都不用改。<strong>转义管文字，沙箱管文件类型</strong>，两条路各自堵各自的洞。</p>
<p>修法是在代理层按 content-type 加头，桶里的文件一个都不动：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">  <span class="tok-k">const</span> ct = (headers.<span class="tok-k">get</span>(<span class="tok-s">&#39;content-type&#39;</span>) || <span class="tok-s">&#39;&#39;</span>).<span class="tok-f">toLowerCase</span>();
  <span class="tok-k">if</span> (ct.<span class="tok-f">includes</span>(<span class="tok-s">&#39;svg&#39;</span>)) {
    headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;content-security-policy&#39;</span>, <span class="tok-s">&quot;default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; sandbox&quot;</span>);
    headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;content-disposition&#39;</span>, <span class="tok-s">&#39;inline&#39;</span>);
  }</code></pre></div>
<p><code>sandbox</code> 让文档失去脚本能力，<code>default-src &#39;none&#39;</code> 顺手掐掉外部资源。改完再测，同一个文件：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">Content-Type: image/svg+xml
Content-Disposition: inline
content-security-policy: default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; sandbox
x-content-type-options: nosniff</code></pre></div>
<p>对照组（<code>/img/avatar/u36541432-96</code>，<code>image/jpeg</code>）没有这条 CSP——位图不需要，加上是噪音。</p>
<p>同一件事在封面层还有一半：<code>src/cover.js</code> 里正文首图如果是 <code>.svg</code> 就直接弃用，退回预设图。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">  <span class="tok-k">if</span> (/\.<span class="tok-f">svg</span>(\?|#|$)/i.<span class="tok-f">test</span>(url)) <span class="tok-k">return</span> <span class="tok-s">&#39;&#39;</span>;
  <span class="tok-k">if</span> (/(^|\/)(favicon|icon[-_.]|emoji)/i.<span class="tok-f">test</span>(url)) <span class="tok-k">return</span> <span class="tok-s">&#39;&#39;</span>;</code></pre></div>
<p>不是安全考虑，是显示考虑：208×136 的缩略图框里塞一张矢量图，要么糊、要么被裁得看不出是什么。一列卡片里混着清晰和糊的，比全糊还难看。</p>
<h2 id="五-封面三层兜底"><a class="h-anchor" href="#五-封面三层兜底">#</a>五、封面三层兜底</h2>
<p><code>coverOf()</code> 的顺序不能改：</p>
<ol><li><code>posts.cover</code> —— 编辑器里手动指定，最高优先级；</li><li>正文第一张图 —— 作者放图了就自动拿来当缩略图，不用再管封面；</li><li>预设图 —— 纯文字文章也得有图，列表不能出现空洞。</li></ol>
<p>第三层必须<strong>稳定</strong>：<code>/thumbs/auto-${(id % 6) + 1}.jpg</code>，id 单调递增，新文章天然轮到下一张，相邻卡片不会撞同一张；同一篇文章永远同一张（用 slug 哈希兜没有 id 的场景）。这条规则放在 <code>public/cover.js</code>，服务端和浏览器 import 同一份——不然 hydrate 时缩略图会闪一下换脸。</p>
<p>列表卡片用的是 416×272 的 WebP 版，一张约 1.5KB；<code>og:image</code> 和 RSS 仍然要 1200×784 的 JPG。同一张图两个尺寸，按用途取，不是为了省事全用大的。</p>
<p>这套 <code>coverOf()</code> 的取值顺序后来也直接决定了订阅流里的卡片封面：RSS 阅读器只认 <code>&lt;enclosure&gt;</code>，不读正文首图，而第三层预设图在 RSS 里被主动跳过，只放前两层，MIME 按真实后缀给。具体实测和取舍见 <a href="/p/rss-enclosure-cover">RSS 阅读器卡片封面那篇</a>。</p>
<h2 id="六-还欠的三笔账"><a class="h-anchor" href="#六-还欠的三笔账">#</a>六、还欠的三笔账</h2>
<ol><li><strong>直传路径没有服务端大小上限。</strong> 客户端拦 12MB（<code>if (file.size &gt; 12 * 1024 * 1024)</code>），头像接口拦 4MB，但 <code>/upload-url</code> 只验 MIME 不验大小——因为签名在 PUT 之前就发出去了，那时还不知道文件多大。真要补，得把 <code>content-length</code> 写进签名头（或者用 R2 的对象大小约束）。现在的兜底是 R2 配额本身。</li><li><strong>正文大图没有多尺寸。</strong> 只有封面做了 416px 缩略版，正文里的图只有原图一张，手机读者在下载 1600px 的图。<code>srcset</code> 需要服务端出多份，属于&quot;知道该做、还没做&quot;。</li><li><strong>上传只看声明的 MIME，不看文件头。</strong> 把 SVG 改名成 <code>.png</code> 声明 <code>image/png</code> 能存进去，浏览器按 png 解 + <code>nosniff</code>，执行面是关着的；但白占配额这件事没人管。</li></ol>
<p>这三条都不影响现在能用。写下来是为了下次别当它们不存在。</p>
<h2 id="下一篇"><a class="h-anchor" href="#下一篇">#</a>下一篇</h2>
<p>编辑器系列到这篇收口。下一篇回到服务端：评论防滥用那三层——蜜罐、D1 限额（IP + 设备 cookie 双钥匙，UTC+8 换天）、可选 Turnstile，以及为什么&quot;蜜罐被填了&quot;应该返回 400 而不是静默成功。</p>
<p><a class="tag-inline" href="/tag/cloudflare">#cloudflare</a> <a class="tag-inline" href="/tag/r2">#r2</a> <a class="tag-inline" href="/tag/xss">#xss</a></p>', updated_at = '2026-12-16 15:05:04' WHERE slug = 'r2-image-pipeline';
SELECT slug, instr(html_content, '/p/rss-enclosure-cover') AS link_at, length(html_content) AS len, updated_at FROM posts WHERE slug = 'r2-image-pipeline';

UPDATE posts SET content = '## 结论

一个 HTML 页面从 Cloudflare 到用户，中间有**三层缓存**，每层各看一个不同的头：

| 层 | 谁在判 | 看哪个头 | 本站取值 | 失效后行为 |
|---|---|---|---|---|
| 浏览器 | 浏览器自己 | `max-age` | `0` | 每次都回源校验 |
| CF 边缘 | Cloudflare | `s-maxage` + Cache Rule | `300` | 过期后仍可用旧副本（`swr`） |
| Worker 内 | `caches.default` | 写入时你自己设的头 | `300` | 同上 |

三层里最容易出事的是第一层，但它不归你管——**归 Cloudflare 的 zone 设置管**。那里有一个叫 Browser Cache TTL 的开关，默认不是「尊重源站头」。它一旦设成 4 小时，你代码里写的 `max-age=0` 会被改写成 `max-age=14400`，结果就是：文章发出去，读者最长 4 小时看不到。

第二容易出事的是第三层。我自己的代码在这里丢过一个头，症状是「同一篇文章，有时秒开，有时 300ms」，查了两天才定位到。

真正的线上响应头长这样（对 `exia.de5.net` 实测）：

```http
HTTP/1.1 200 OK
CF-Cache-Status: HIT
Age: 22
Cache-Control: public, max-age=0, s-maxage=300, stale-while-revalidate=86400
```

`CF-Cache-Status: HIT` + `Age: 22` 说明边缘命中了，这份副本 22 秒前被存进去。`max-age=0` 说明浏览器不会把它存下来，下次访问还得来问一遍。

下面把三层拆开，每一层说清楚「为什么是这个值」和「设错了会怎样」。

## 一、浏览器层：`max-age=0` 是故意的，不是漏配

看响应头会觉得奇怪：既然边缘缓存了 5 分钟，为什么不让浏览器也缓存 5 分钟？那样不是更省？

因为你控制不了「用户什么时候想看新内容」。

假设 `max-age=300`，读者在 10:00 打开了一篇文章，作者 10:01 改了个错字，读者 10:03 刷新——浏览器直接拿本地副本，看不到改动，而且他不知道为什么。更糟的是如果他点了页面上的「刷新」，浏览器仍然可能用本地副本（普通刷新会带 `If-Modified-Since` 去校验，但强缓存期内连校验都不发）。

`max-age=0` 的效果是：浏览器每次都带着 `If-None-Match` 回源问一句「变了没」。没变就返回 `304`，只有几百字节：

```http
GET /p/some-post HTTP/1.1
If-None-Match: "48a8180f9c6207cdb31b0fafc87e2455"

HTTP/1.1 304 Not Modified
CF-Cache-Status: HIT
```

这 304 是边缘回的，打到 Worker 的概率很低——前提是 Cache Rule 正确。所以「每次都回源」的真实成本不是每次跑一遍 SSR，是每次在边缘确认一次。

这条链路有个前提：**`ETag` 必须真的随内容变化。** 如果页面内容变了但 ETag 没变，浏览器会一直拿旧副本，而且它自己不知道。本站的 ETag 是响应体的哈希，内容变则变，这点是可靠的。

## 二、zone 设置：那个会把你 `max-age` 吃掉 4 小时的开关

Cloudflare 的 **Browser Cache TTL**（在 Caching → Configuration 里）有三个选项：

| 选项 | 行为 | 对你写的头 |
|---|---|---|
| Respect Existing Headers | 不改 | 原样透传 |
| 2 hours / 4 hours / 8 hours / ... | 强制改写 | `max-age` 被替换成该秒数 |
| No override | 同 Respect | 原样透传 |

选「4 hours」的时候，你返回 `max-age=0`，用户收到的是 `max-age=14400`。这个改写发生在 Cloudflare 的响应处理链上，你的 Worker 日志里看不到，`curl` 直接打 Worker 也看不到——只有经过 Cloudflare 代理的响应才有。

这就是「本地测试一切正常，上线后用户说改了看不到」的典型来源。而且它有个很迷惑的特征：**同一篇文章，新访客能看到新版，老访客看不到**。因为新访客本地没有副本。

判断方法很简单，直接看线上响应头：

```bash
curl -sI https://your.site/p/some-post | grep -i cache-control
```

如果输出里的 `max-age` 不是你代码里写的值，就是被 zone 改写了。

本站现在的输出是 `max-age=0`，和代码一致，说明 zone 那边设的是 Respect Existing Headers。这个设置必须和代码一起检查，只改一边没有意义。

## 三、边缘层：`s-maxage` 加 `swr`，两个数分工不同

```js
// src/cache.js
export const EDGE_TTL = 300;
export const EDGE_SWR = 86400;

export const pageCacheControl = () =>
  `public, max-age=0, s-maxage=${EDGE_TTL}, stale-while-revalidate=${EDGE_SWR}`;
```

`s-maxage=300`：边缘存 5 分钟。这 5 分钟内，1000 个访客只有第 1 个打到 Worker。

`stale-while-revalidate=86400`：5 分钟过期后，边缘**不阻塞**，直接把旧副本发给用户，同时在后台去源站拿新的。拿回来之后下一个人就是新的。

这两个数配合的效果：

| 距离上次回源 | 用户拿到 | 用户等待 | 源站压力 |
|---|---|---|---|
| 0~5 分钟 | 缓存副本 | 0 | 0 |
| 5 分钟~24 小时 | 稍微旧的副本 | 0（后台刷新） | 每次过期后 1 次 |
| 超过 24 小时 | 必须等新的 | 一次 SSR 的时间 | 1 次 |

所以真正会「等」的场景，是**一个页面超过 24 小时没人访问**之后的第一位访客。这种情况下 `swr` 保不住，得老老实实渲染一遍。

关键在于：**内容更新不靠等 TTL。** 发布、改文、删文都会主动清缓存：

```js
// src/cache.js
export async function bustPaths(origin, paths) {
  const c = caches.default;
  await Promise.all(
    paths.filter(Boolean).map(async (p) => {
      try {
        await c.delete(new URL(p, origin).toString());
      } catch {}
    })
  );
}
```

因为能主动清，`s-maxage` 才敢放宽到 300 秒。如果只能等过期，这个值就得压到 30 秒以内，回源次数涨 10 倍，Worker CPU 时间也跟着涨。

## 四、Worker 内层：我在这里丢过一个头，症状是「有时快有时慢」

第三层是 Worker 自己的 `caches.default`。它在边缘缓存之外又存了一份，作用是「同一次请求里，多个地方要用同一份 HTML 时不用重复渲染」，以及「CF 边缘没命中但 Worker 内命中了」的兜底。

问题出在写入副本的这段：

```js
// 改之前：只写了 s-maxage
headers.set(''cache-control'', `public, s-maxage=${ttl}`);

// 改之后：swr 一起写进去
headers.set(''cache-control'', `public, s-maxage=${ttl}, stale-while-revalidate=${swr}`);
```

看起来只是少了个头，实际后果是**同一个页面存在两条缓存口径**：

| 路径 | 看到的 Cache-Control | 过期后 |
|---|---|---|
| 回给浏览器的响应（CF 边缘判定） | 带 `swr=86400` | 给旧副本，后台刷新 |
| Worker 内 `caches.default` 的副本 | 只有 `s-maxage=300` | 硬失效，必须回源 |

于是同一篇文章，走不同路径的延迟不一样。表现出来就是「有时秒开、有时 300ms」，而且没法稳定复现——取决于这次请求命中的是哪一层、那一层是不是刚过期。

这个 bug 难查的原因是：**两条路径都对，只是不一致。** 单独看任何一段代码都找不出错，必须把两处的头对照着看。

修完之后，`ttl` 和 `swr` 都改成从同一组常量来（`EDGE_TTL`、`EDGE_SWR`），改一处两边同步，杜绝再次分叉。

## 五、顺手实测出来的两件事

**一、`no-transform` 会关掉 Brotli。**

有一阵子想在响应里加 `no-transform` 防止运营商压缩，加上之后首页 HTML 从 8KB 涨回 25KB。原因是 `no-transform` 会连带阻止 Cloudflare 的 Brotli 压缩——为了挡一个 20KB 的 RUM 脚本，反而多传 17KB。

这条现在写在 `src/cache.js` 的注释里：

```js
/* 注意：别加 no-transform。
   实测它会连带关掉 Cloudflare 的 Brotli —— 首页 HTML 从 8KB 涨回 25KB，
   为了挡一个 20KB 的 RUM 脚本反而多传 17KB，这笔账是亏的。 */
```

**二、首次 MISS 时不返回 `cf-cache-status`。**

连续打三次 `/tag/cloudflare`，第一次的响应里**没有** `CF-Cache-Status` 这个头，第二、三次都是 `HIT`。

这不是 bug，是 Cloudflare 在「这个请求没经过缓存判定」时干脆不带这个头。写监控脚本时要注意：把「缺少该头」当成 MISS 处理，否则第一次访问会被判成「未知状态」，监控图上就会出现莫名其妙的空档。

`/rss.xml` 则是另一个情况：

```http
HTTP/1.1 200 OK
Cache-Control: public, max-age=600, stale-while-revalidate=3600
（没有 CF-Cache-Status）
```

连着打十次都没有。原因是 Cache Rule 只匹配了 HTML 路径，`rss.xml` 不在规则里——它虽然写了 `s-maxage`，但 Cloudflare 对默认不缓存的扩展名不会因为这个头就改变主意（需要 Cache Rule 或 `cacheEverything`）。所以 RSS 每次都是真回源。

要不要给它也加进 Cache Rule？可以，但 RSS 的更新频率比 HTML 更需要「即时」，而且读者是用阅读器定时拉取，量很小。现在的取舍是**不加**，让它每次现算。

后来往 `rss.xml` 里加 `<enclosure>` 封面时，这个「每次真回源」的取舍省掉了一层缓存失效：改完模板，下一次拉取就是新 feed，不用等 edge 过期。具体过程见 [RSS 阅读器卡片封面那篇](/p/rss-enclosure-cover)。

## 六、整理成一张检查表

上线前对一遍，五项都过才算配好：

| 检查项 | 怎么看 | 期望 |
|---|---|---|
| zone 的 Browser Cache TTL | Dashboard → Caching → Configuration | Respect Existing Headers |
| 浏览器实际收到的头 | `curl -sI https://your.site/` | `max-age=0`（和你代码一致） |
| 边缘是否命中 | 同上，看 `CF-Cache-Status` | 第二次请求起是 `HIT` |
| Worker 内副本口径 | 搜代码里所有 `cache-control` 赋值 | 只有一处生成，其余引用常量 |
| 主动清理是否生效 | 改一篇文章后立刻刷新 | 立即看到新版，不等 5 分钟 |

第五项最能暴露问题：如果改完文章要等一会儿才看到，说明 `bustPaths` 没覆盖到那条路径——而它看起来是对的原因，往往是「清了列表页，没清文章页」。

## 七、怎么自己验一遍

1. `curl -sI https://your.site/` 打三次，看 `CF-Cache-Status` 从无到 `HIT` 再到 `HIT`，记下 `Age` 的增长。
2. `curl -sI` 再打一次，重点看 `cache-control` 里的 `max-age` 是不是你写的值。不是，就去查 zone 的 Browser Cache TTL。
3. 在 Worker 里临时加一个 `/__cache-debug` 路由，返回 `pageCacheControl()` 的字符串和当前 `caches.default.match()` 是否命中。两边对不上就是口径分叉。
4. 改一篇文章的标题，立刻用无痕窗口刷新列表页和文章页，都应该立即看到新标题。要等，就是 `bustPaths` 漏了路径。
5. 临时加上 `no-transform`，对比响应体大小。你会看到 Brotli 关掉之后的真实差距——本站是 8KB 到 25KB。

这三层里，第一层（浏览器）和第二层（CF 边缘）的正确性靠配置，第三层（Worker 内）靠代码一致性。配置错了表现为「所有人都看不到更新」，代码分叉了表现为「有的人快有的人慢」。两种症状完全不同，别混着查。

相关：一次渲染到底要花几次往返，是另一条线，[《Worker 渲染从 549ms 到 96ms》](/p/worker-render-549-to-96)把它拆成了预热、并发、缓存三块；图片这条链路的缓存口径单独写在[《R2 图片链路》](/p/r2-image-pipeline)。

浏览器层还藏着一个不写在页面头里的缓存：CORS 预检结果也会按 `Access-Control-Max-Age` 存一段时间，存住的那几百秒里一个 `OPTIONS` 都不发。[《CORS 预检不是每个请求都发》](/p/cors-preflight-cost)里 7 秒间隔打三次只花一次预检，就是这么来的。

如果是从搜索直接进来的：这篇是整站骨架里的一段，上游是渲染与 SSR，下游是上线后的巡检。[《Cloudflare Workers 建站全流程》](/p/workers-blog-pillar)按「域名→数据→存储→渲染→缓存→上线」把 25 篇排成了目录，先看目录再回头，比顺着一篇篇读省时间。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>一个 HTML 页面从 Cloudflare 到用户，中间有<strong>三层缓存</strong>，每层各看一个不同的头：</p>
<div class="table-wrap"><table><thead><tr><th>层</th><th>谁在判</th><th>看哪个头</th><th>本站取值</th><th>失效后行为</th></tr></thead><tbody><tr><td>浏览器</td><td>浏览器自己</td><td><code>max-age</code></td><td><code>0</code></td><td>每次都回源校验</td></tr><tr><td>CF 边缘</td><td>Cloudflare</td><td><code>s-maxage</code> + Cache Rule</td><td><code>300</code></td><td>过期后仍可用旧副本（<code>swr</code>）</td></tr><tr><td>Worker 内</td><td><code>caches.default</code></td><td>写入时你自己设的头</td><td><code>300</code></td><td>同上</td></tr></tbody></table></div>
<p>三层里最容易出事的是第一层，但它不归你管——<strong>归 Cloudflare 的 zone 设置管</strong>。那里有一个叫 Browser Cache TTL 的开关，默认不是「尊重源站头」。它一旦设成 4 小时，你代码里写的 <code>max-age=0</code> 会被改写成 <code>max-age=14400</code>，结果就是：文章发出去，读者最长 4 小时看不到。</p>
<p>第二容易出事的是第三层。我自己的代码在这里丢过一个头，症状是「同一篇文章，有时秒开，有时 300ms」，查了两天才定位到。</p>
<p>真正的线上响应头长这样（对 <code>exia.de5.net</code> 实测）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">http</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-http">HTTP/<span class="tok-n">1.1</span> <span class="tok-n">200</span> OK
CF-Cache-Status: HIT
Age: <span class="tok-n">22</span>
Cache-Control: public, max-age=<span class="tok-n">0</span>, s-maxage=<span class="tok-n">300</span>, stale-while-revalidate=<span class="tok-n">86400</span></code></pre></div>
<p><code>CF-Cache-Status: HIT</code> + <code>Age: 22</code> 说明边缘命中了，这份副本 22 秒前被存进去。<code>max-age=0</code> 说明浏览器不会把它存下来，下次访问还得来问一遍。</p>
<p>下面把三层拆开，每一层说清楚「为什么是这个值」和「设错了会怎样」。</p>
<h2 id="一-浏览器层-max-age-0-是故意的-不是漏配"><a class="h-anchor" href="#一-浏览器层-max-age-0-是故意的-不是漏配">#</a>一、浏览器层：<code>max-age=0</code> 是故意的，不是漏配</h2>
<p>看响应头会觉得奇怪：既然边缘缓存了 5 分钟，为什么不让浏览器也缓存 5 分钟？那样不是更省？</p>
<p>因为你控制不了「用户什么时候想看新内容」。</p>
<p>假设 <code>max-age=300</code>，读者在 10:00 打开了一篇文章，作者 10:01 改了个错字，读者 10:03 刷新——浏览器直接拿本地副本，看不到改动，而且他不知道为什么。更糟的是如果他点了页面上的「刷新」，浏览器仍然可能用本地副本（普通刷新会带 <code>If-Modified-Since</code> 去校验，但强缓存期内连校验都不发）。</p>
<p><code>max-age=0</code> 的效果是：浏览器每次都带着 <code>If-None-Match</code> 回源问一句「变了没」。没变就返回 <code>304</code>，只有几百字节：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">http</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-http">GET /p/some-post HTTP/<span class="tok-n">1.1</span>
If-None-Match: <span class="tok-s">&quot;48a8180f9c6207cdb31b0fafc87e2455&quot;</span>

HTTP/<span class="tok-n">1.1</span> <span class="tok-n">304</span> Not Modified
CF-Cache-Status: HIT</code></pre></div>
<p>这 304 是边缘回的，打到 Worker 的概率很低——前提是 Cache Rule 正确。所以「每次都回源」的真实成本不是每次跑一遍 SSR，是每次在边缘确认一次。</p>
<p>这条链路有个前提：<strong><code>ETag</code> 必须真的随内容变化。</strong> 如果页面内容变了但 ETag 没变，浏览器会一直拿旧副本，而且它自己不知道。本站的 ETag 是响应体的哈希，内容变则变，这点是可靠的。</p>
<h2 id="二-zone-设置-那个会把你-max-age-吃掉-4-小时的开关"><a class="h-anchor" href="#二-zone-设置-那个会把你-max-age-吃掉-4-小时的开关">#</a>二、zone 设置：那个会把你 <code>max-age</code> 吃掉 4 小时的开关</h2>
<p>Cloudflare 的 <strong>Browser Cache TTL</strong>（在 Caching → Configuration 里）有三个选项：</p>
<div class="table-wrap"><table><thead><tr><th>选项</th><th>行为</th><th>对你写的头</th></tr></thead><tbody><tr><td>Respect Existing Headers</td><td>不改</td><td>原样透传</td></tr><tr><td>2 hours / 4 hours / 8 hours / ...</td><td>强制改写</td><td><code>max-age</code> 被替换成该秒数</td></tr><tr><td>No override</td><td>同 Respect</td><td>原样透传</td></tr></tbody></table></div>
<p>选「4 hours」的时候，你返回 <code>max-age=0</code>，用户收到的是 <code>max-age=14400</code>。这个改写发生在 Cloudflare 的响应处理链上，你的 Worker 日志里看不到，<code>curl</code> 直接打 Worker 也看不到——只有经过 Cloudflare 代理的响应才有。</p>
<p>这就是「本地测试一切正常，上线后用户说改了看不到」的典型来源。而且它有个很迷惑的特征：<strong>同一篇文章，新访客能看到新版，老访客看不到</strong>。因为新访客本地没有副本。</p>
<p>判断方法很简单，直接看线上响应头：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -sI https:<span class="tok-c">//your.site/p/some-post | grep -i cache-control</span></code></pre></div>
<p>如果输出里的 <code>max-age</code> 不是你代码里写的值，就是被 zone 改写了。</p>
<p>本站现在的输出是 <code>max-age=0</code>，和代码一致，说明 zone 那边设的是 Respect Existing Headers。这个设置必须和代码一起检查，只改一边没有意义。</p>
<h2 id="三-边缘层-s-maxage-加-swr-两个数分工不同"><a class="h-anchor" href="#三-边缘层-s-maxage-加-swr-两个数分工不同">#</a>三、边缘层：<code>s-maxage</code> 加 <code>swr</code>，两个数分工不同</h2>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/cache.js</span>
<span class="tok-k">export</span> <span class="tok-k">const</span> EDGE_TTL = <span class="tok-n">300</span>;
<span class="tok-k">export</span> <span class="tok-k">const</span> EDGE_SWR = <span class="tok-n">86400</span>;

<span class="tok-k">export</span> <span class="tok-k">const</span> pageCacheControl = () =&gt;
  <span class="tok-s">`public, max-age=0, s-maxage=${EDGE_TTL}, stale-while-revalidate=${EDGE_SWR}`</span>;</code></pre></div>
<p><code>s-maxage=300</code>：边缘存 5 分钟。这 5 分钟内，1000 个访客只有第 1 个打到 Worker。</p>
<p><code>stale-while-revalidate=86400</code>：5 分钟过期后，边缘<strong>不阻塞</strong>，直接把旧副本发给用户，同时在后台去源站拿新的。拿回来之后下一个人就是新的。</p>
<p>这两个数配合的效果：</p>
<div class="table-wrap"><table><thead><tr><th>距离上次回源</th><th>用户拿到</th><th>用户等待</th><th>源站压力</th></tr></thead><tbody><tr><td>0~5 分钟</td><td>缓存副本</td><td>0</td><td>0</td></tr><tr><td>5 分钟~24 小时</td><td>稍微旧的副本</td><td>0（后台刷新）</td><td>每次过期后 1 次</td></tr><tr><td>超过 24 小时</td><td>必须等新的</td><td>一次 SSR 的时间</td><td>1 次</td></tr></tbody></table></div>
<p>所以真正会「等」的场景，是<strong>一个页面超过 24 小时没人访问</strong>之后的第一位访客。这种情况下 <code>swr</code> 保不住，得老老实实渲染一遍。</p>
<p>关键在于：<strong>内容更新不靠等 TTL。</strong> 发布、改文、删文都会主动清缓存：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/cache.js</span>
<span class="tok-k">export</span> <span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">bustPaths</span>(origin, paths) {
  <span class="tok-k">const</span> c = caches.<span class="tok-k">default</span>;
  <span class="tok-k">await</span> Promise.<span class="tok-f">all</span>(
    paths.<span class="tok-f">filter</span>(Boolean).<span class="tok-f">map</span>(<span class="tok-k">async</span> (p) =&gt; {
      <span class="tok-k">try</span> {
        <span class="tok-k">await</span> c.<span class="tok-k">delete</span>(<span class="tok-k">new</span> <span class="tok-f">URL</span>(p, origin).<span class="tok-f">toString</span>());
      } <span class="tok-k">catch</span> {}
    })
  );
}</code></pre></div>
<p>因为能主动清，<code>s-maxage</code> 才敢放宽到 300 秒。如果只能等过期，这个值就得压到 30 秒以内，回源次数涨 10 倍，Worker CPU 时间也跟着涨。</p>
<h2 id="四-worker-内层-我在这里丢过一个头-症状是-有时快有时慢"><a class="h-anchor" href="#四-worker-内层-我在这里丢过一个头-症状是-有时快有时慢">#</a>四、Worker 内层：我在这里丢过一个头，症状是「有时快有时慢」</h2>
<p>第三层是 Worker 自己的 <code>caches.default</code>。它在边缘缓存之外又存了一份，作用是「同一次请求里，多个地方要用同一份 HTML 时不用重复渲染」，以及「CF 边缘没命中但 Worker 内命中了」的兜底。</p>
<p>问题出在写入副本的这段：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 改之前：只写了 s-maxage</span>
headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;cache-control&#39;</span>, <span class="tok-s">`public, s-maxage=${ttl}`</span>);

<span class="tok-c">// 改之后：swr 一起写进去</span>
headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;cache-control&#39;</span>, <span class="tok-s">`public, s-maxage=${ttl}, stale-while-revalidate=${swr}`</span>);</code></pre></div>
<p>看起来只是少了个头，实际后果是<strong>同一个页面存在两条缓存口径</strong>：</p>
<div class="table-wrap"><table><thead><tr><th>路径</th><th>看到的 Cache-Control</th><th>过期后</th></tr></thead><tbody><tr><td>回给浏览器的响应（CF 边缘判定）</td><td>带 <code>swr=86400</code></td><td>给旧副本，后台刷新</td></tr><tr><td>Worker 内 <code>caches.default</code> 的副本</td><td>只有 <code>s-maxage=300</code></td><td>硬失效，必须回源</td></tr></tbody></table></div>
<p>于是同一篇文章，走不同路径的延迟不一样。表现出来就是「有时秒开、有时 300ms」，而且没法稳定复现——取决于这次请求命中的是哪一层、那一层是不是刚过期。</p>
<p>这个 bug 难查的原因是：<strong>两条路径都对，只是不一致。</strong> 单独看任何一段代码都找不出错，必须把两处的头对照着看。</p>
<p>修完之后，<code>ttl</code> 和 <code>swr</code> 都改成从同一组常量来（<code>EDGE_TTL</code>、<code>EDGE_SWR</code>），改一处两边同步，杜绝再次分叉。</p>
<h2 id="五-顺手实测出来的两件事"><a class="h-anchor" href="#五-顺手实测出来的两件事">#</a>五、顺手实测出来的两件事</h2>
<p><strong>一、<code>no-transform</code> 会关掉 Brotli。</strong></p>
<p>有一阵子想在响应里加 <code>no-transform</code> 防止运营商压缩，加上之后首页 HTML 从 8KB 涨回 25KB。原因是 <code>no-transform</code> 会连带阻止 Cloudflare 的 Brotli 压缩——为了挡一个 20KB 的 RUM 脚本，反而多传 17KB。</p>
<p>这条现在写在 <code>src/cache.js</code> 的注释里：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* 注意：别加 no-transform。
   实测它会连带关掉 Cloudflare 的 Brotli —— 首页 HTML 从 8KB 涨回 25KB，
   为了挡一个 20KB 的 RUM 脚本反而多传 17KB，这笔账是亏的。 */</span></code></pre></div>
<p><strong>二、首次 MISS 时不返回 <code>cf-cache-status</code>。</strong></p>
<p>连续打三次 <code>/tag/cloudflare</code>，第一次的响应里<strong>没有</strong> <code>CF-Cache-Status</code> 这个头，第二、三次都是 <code>HIT</code>。</p>
<p>这不是 bug，是 Cloudflare 在「这个请求没经过缓存判定」时干脆不带这个头。写监控脚本时要注意：把「缺少该头」当成 MISS 处理，否则第一次访问会被判成「未知状态」，监控图上就会出现莫名其妙的空档。</p>
<p><code>/rss.xml</code> 则是另一个情况：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">http</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-http">HTTP/<span class="tok-n">1.1</span> <span class="tok-n">200</span> OK
Cache-Control: public, max-age=<span class="tok-n">600</span>, stale-while-revalidate=<span class="tok-n">3600</span>
（没有 CF-Cache-Status）</code></pre></div>
<p>连着打十次都没有。原因是 Cache Rule 只匹配了 HTML 路径，<code>rss.xml</code> 不在规则里——它虽然写了 <code>s-maxage</code>，但 Cloudflare 对默认不缓存的扩展名不会因为这个头就改变主意（需要 Cache Rule 或 <code>cacheEverything</code>）。所以 RSS 每次都是真回源。</p>
<p>要不要给它也加进 Cache Rule？可以，但 RSS 的更新频率比 HTML 更需要「即时」，而且读者是用阅读器定时拉取，量很小。现在的取舍是<strong>不加</strong>，让它每次现算。</p>
<p>后来往 <code>rss.xml</code> 里加 <code>&lt;enclosure&gt;</code> 封面时，这个「每次真回源」的取舍省掉了一层缓存失效：改完模板，下一次拉取就是新 feed，不用等 edge 过期。具体过程见 <a href="/p/rss-enclosure-cover">RSS 阅读器卡片封面那篇</a>。</p>
<h2 id="六-整理成一张检查表"><a class="h-anchor" href="#六-整理成一张检查表">#</a>六、整理成一张检查表</h2>
<p>上线前对一遍，五项都过才算配好：</p>
<div class="table-wrap"><table><thead><tr><th>检查项</th><th>怎么看</th><th>期望</th></tr></thead><tbody><tr><td>zone 的 Browser Cache TTL</td><td>Dashboard → Caching → Configuration</td><td>Respect Existing Headers</td></tr><tr><td>浏览器实际收到的头</td><td><code>curl -sI https://your.site/</code></td><td><code>max-age=0</code>（和你代码一致）</td></tr><tr><td>边缘是否命中</td><td>同上，看 <code>CF-Cache-Status</code></td><td>第二次请求起是 <code>HIT</code></td></tr><tr><td>Worker 内副本口径</td><td>搜代码里所有 <code>cache-control</code> 赋值</td><td>只有一处生成，其余引用常量</td></tr><tr><td>主动清理是否生效</td><td>改一篇文章后立刻刷新</td><td>立即看到新版，不等 5 分钟</td></tr></tbody></table></div>
<p>第五项最能暴露问题：如果改完文章要等一会儿才看到，说明 <code>bustPaths</code> 没覆盖到那条路径——而它看起来是对的原因，往往是「清了列表页，没清文章页」。</p>
<h2 id="七-怎么自己验一遍"><a class="h-anchor" href="#七-怎么自己验一遍">#</a>七、怎么自己验一遍</h2>
<ol><li><code>curl -sI https://your.site/</code> 打三次，看 <code>CF-Cache-Status</code> 从无到 <code>HIT</code> 再到 <code>HIT</code>，记下 <code>Age</code> 的增长。</li><li><code>curl -sI</code> 再打一次，重点看 <code>cache-control</code> 里的 <code>max-age</code> 是不是你写的值。不是，就去查 zone 的 Browser Cache TTL。</li><li>在 Worker 里临时加一个 <code>/__cache-debug</code> 路由，返回 <code>pageCacheControl()</code> 的字符串和当前 <code>caches.default.match()</code> 是否命中。两边对不上就是口径分叉。</li><li>改一篇文章的标题，立刻用无痕窗口刷新列表页和文章页，都应该立即看到新标题。要等，就是 <code>bustPaths</code> 漏了路径。</li><li>临时加上 <code>no-transform</code>，对比响应体大小。你会看到 Brotli 关掉之后的真实差距——本站是 8KB 到 25KB。</li></ol>
<p>这三层里，第一层（浏览器）和第二层（CF 边缘）的正确性靠配置，第三层（Worker 内）靠代码一致性。配置错了表现为「所有人都看不到更新」，代码分叉了表现为「有的人快有的人慢」。两种症状完全不同，别混着查。</p>
<p>相关：一次渲染到底要花几次往返，是另一条线，<a href="/p/worker-render-549-to-96">《Worker 渲染从 549ms 到 96ms》</a>把它拆成了预热、并发、缓存三块；图片这条链路的缓存口径单独写在<a href="/p/r2-image-pipeline">《R2 图片链路》</a>。</p>
<p>浏览器层还藏着一个不写在页面头里的缓存：CORS 预检结果也会按 <code>Access-Control-Max-Age</code> 存一段时间，存住的那几百秒里一个 <code>OPTIONS</code> 都不发。<a href="/p/cors-preflight-cost">《CORS 预检不是每个请求都发》</a>里 7 秒间隔打三次只花一次预检，就是这么来的。</p>
<p>如果是从搜索直接进来的：这篇是整站骨架里的一段，上游是渲染与 SSR，下游是上线后的巡检。<a href="/p/workers-blog-pillar">《Cloudflare Workers 建站全流程》</a>按「域名→数据→存储→渲染→缓存→上线」把 25 篇排成了目录，先看目录再回头，比顺着一篇篇读省时间。</p>', updated_at = '2026-12-16 15:05:04' WHERE slug = 'three-layer-cache';
SELECT slug, instr(html_content, '/p/rss-enclosure-cover') AS link_at, length(html_content) AS len, updated_at FROM posts WHERE slug = 'three-layer-cache';

