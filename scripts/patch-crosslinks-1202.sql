-- 补内链 → /p/cors-preflight-cost，由 scripts/patch-crosslinks-1202.mjs 生成（2026-12-02 12:38:24）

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
<h2 id="六-整理成一张检查表"><a class="h-anchor" href="#六-整理成一张检查表">#</a>六、整理成一张检查表</h2>
<p>上线前对一遍，五项都过才算配好：</p>
<div class="table-wrap"><table><thead><tr><th>检查项</th><th>怎么看</th><th>期望</th></tr></thead><tbody><tr><td>zone 的 Browser Cache TTL</td><td>Dashboard → Caching → Configuration</td><td>Respect Existing Headers</td></tr><tr><td>浏览器实际收到的头</td><td><code>curl -sI https://your.site/</code></td><td><code>max-age=0</code>（和你代码一致）</td></tr><tr><td>边缘是否命中</td><td>同上，看 <code>CF-Cache-Status</code></td><td>第二次请求起是 <code>HIT</code></td></tr><tr><td>Worker 内副本口径</td><td>搜代码里所有 <code>cache-control</code> 赋值</td><td>只有一处生成，其余引用常量</td></tr><tr><td>主动清理是否生效</td><td>改一篇文章后立刻刷新</td><td>立即看到新版，不等 5 分钟</td></tr></tbody></table></div>
<p>第五项最能暴露问题：如果改完文章要等一会儿才看到，说明 <code>bustPaths</code> 没覆盖到那条路径——而它看起来是对的原因，往往是「清了列表页，没清文章页」。</p>
<h2 id="七-怎么自己验一遍"><a class="h-anchor" href="#七-怎么自己验一遍">#</a>七、怎么自己验一遍</h2>
<ol><li><code>curl -sI https://your.site/</code> 打三次，看 <code>CF-Cache-Status</code> 从无到 <code>HIT</code> 再到 <code>HIT</code>，记下 <code>Age</code> 的增长。</li><li><code>curl -sI</code> 再打一次，重点看 <code>cache-control</code> 里的 <code>max-age</code> 是不是你写的值。不是，就去查 zone 的 Browser Cache TTL。</li><li>在 Worker 里临时加一个 <code>/__cache-debug</code> 路由，返回 <code>pageCacheControl()</code> 的字符串和当前 <code>caches.default.match()</code> 是否命中。两边对不上就是口径分叉。</li><li>改一篇文章的标题，立刻用无痕窗口刷新列表页和文章页，都应该立即看到新标题。要等，就是 <code>bustPaths</code> 漏了路径。</li><li>临时加上 <code>no-transform</code>，对比响应体大小。你会看到 Brotli 关掉之后的真实差距——本站是 8KB 到 25KB。</li></ol>
<p>这三层里，第一层（浏览器）和第二层（CF 边缘）的正确性靠配置，第三层（Worker 内）靠代码一致性。配置错了表现为「所有人都看不到更新」，代码分叉了表现为「有的人快有的人慢」。两种症状完全不同，别混着查。</p>
<p>相关：一次渲染到底要花几次往返，是另一条线，<a href="/p/worker-render-549-to-96">《Worker 渲染从 549ms 到 96ms》</a>把它拆成了预热、并发、缓存三块；图片这条链路的缓存口径单独写在<a href="/p/r2-image-pipeline">《R2 图片链路》</a>。</p>
<p>浏览器层还藏着一个不写在页面头里的缓存：CORS 预检结果也会按 <code>Access-Control-Max-Age</code> 存一段时间，存住的那几百秒里一个 <code>OPTIONS</code> 都不发。<a href="/p/cors-preflight-cost">《CORS 预检不是每个请求都发》</a>里 7 秒间隔打三次只花一次预检，就是这么来的。</p>', updated_at = '2026-12-02 12:38:24' WHERE slug = 'three-layer-cache';
SELECT slug, instr(html_content, '/p/cors-preflight-cost') AS link_at, length(html_content) AS len, updated_at FROM posts WHERE slug = 'three-layer-cache';

UPDATE posts SET content = '## 结论

SameSite 比的是 site，不是 origin。`a.example.com` 和 `b.example.com` 是两个 origin、一个 site，两者之间的请求**根本不进入 SameSite 的判断**。绝大多数「明明是同域却不发 cookie」的误判，都是把这两件事当成了同一件。

未声明 `SameSite` 的 cookie，Chrome 从 80（2020-02-04）起按 `Lax` 处理。但有一个例外：cookie 写入后 **2 分钟内**，跨站顶级 POST 也会带上。这个宽限只对「什么都没写」的 cookie 生效——显式写 `SameSite=Lax` 反而比不写更严，宽限直接消失。

`Lax` 的判定只有一条：**顶级导航 + 安全方法**。地址栏回车、点超链接、302 跳转、`<form method="get">` 都算；跨站 `POST` 表单不算；iframe、`img`、`script`、`fetch` 这类子资源请求一律不算。所以 Lax 放行的是「用户主动跳过来」，拦住的是「别人页面上的东西顺手拿你的身份」。

`Strict` 连第一条也不给。从搜索结果点进来的那一次导航不带 cookie，服务端渲染出未登录页面，刷新一次才登录——因为刷新是同站导航。这是 Strict 最典型的体验坑，不是 bug。

`None` 必须同时带 `Secure`，否则浏览器直接丢弃整条 cookie，连存都不存。跨站 iframe 嵌入、跨站带凭证 API 调用只有这一个选项，它也是第三方 cookie 收缩里最先被打掉的一类。

## 一、site 是 eTLD+1，origin 是三元组

`origin` 的定义是 `scheme + host + port`，三者任一不同就是不同 origin。`site` 的定义是 `scheme + eTLD+1`，其中 eTLD+1 指公共后缀再加一级，比如 `example.com`、`example.co.uk`。

两个概念差在哪：`origin` 精确到端口，`site` 只到可注册域名。`https://a.example.com:8443` 和 `https://b.example.com` 是两个 origin、一个 site。

| 组合 | 例子 | 同 site？ | 同 origin？ | 算跨站？ |
|---|---|---|---|---|
| 同 site 同 origin | `https://a.example.com/x` 与 `https://a.example.com/y` | 是 | 是 | 否 |
| 同 site 不同 origin（子域） | `https://a.example.com` 与 `https://b.example.com` | 是 | 否 | 否 |
| 同 site 不同 origin（端口） | `https://a.example.com` 与 `https://a.example.com:8443` | 是 | 否 | 否 |
| 同 host 不同 scheme | `http://a.example.com` 与 `https://a.example.com` | 否 | 否 | **是** |
| 不同 site | `https://a.example.com` 与 `https://a.example.org` | 否 | 否 | 是 |

第四行值得单独说：`http` 与 `https` 之间现在算跨站。浏览器把 scheme 也算进 site 的比较（schemeful same-site），所以从 `http://exia.de5.net` 跳到 `https://exia.de5.net`，Lax 的判断是「跨站顶级 GET 导航」——恰好放行，看起来像同站，其实走了跨站那条分支。哪天规则再收紧，这一条就是隐藏的断裂点。

第三行也反直觉：端口不同不影响 site。`localhost:3000` 和 `localhost:3001` 同 site，`fetch` 互调时 SameSite 不参与判断，但 CORS 会拦——这是两个独立的闸，别指望一个能替另一个。

判断一次请求落在哪一行，不用猜。浏览器会在请求上带 `Sec-Fetch-Site`，取值四个：`same-origin`、`same-site`、`cross-site`、`none`。地址栏输入是 `none`，点站内链接是 `same-origin`，`a.example.com` 跳到 `b.example.com` 是 `same-site`，跳到 `example.org` 是 `cross-site`。这个头的算法和 SameSite 用的是同一套 site 判定，所以在 Network 里看到它，就等于看到了浏览器的判断结果。它对不上你的预期时，错的一定是预期。

拿本站的具体域名举例。主站是 `exia.de5.net`，eTLD+1 是 `de5.net`。如果哪天加一台图床 `img.de5.net`：

- 从 `exia.de5.net` 请求 `img.de5.net` 的图片，**同站**，SameSite 完全不吭声。
- 但 `sid` 这条 cookie 是在 `exia.de5.net` 上写的，没有写 `Domain=`，浏览器按 **host-only** 存，只回给 `exia.de5.net` 这一个主机名。`img.de5.net` 一个字节都收不到。

第二种情况的锅不在 SameSite，在 `Domain` 属性缺失。我见过太多人这时候去改 SameSite，改成 `None; Secure` 依然不发，因为跨子域共享靠的是 `Domain=de5.net`，跟 SameSite 是两个维度。加 `Domain` 之后 cookie 会发给 `de5.net` 下所有子域，任何一台子域被接管，会话就一起没了——这才是要不要加的真实取舍。

## 二、默认值是 Lax，但规范和浏览器说的不是一回事

读 RFC 6265bis 会发现，`SameSite` 缺省时的规范默认值是 `None`。读 Chrome 的行为会发现，缺省时按 `Lax` 处理。两条都对，问的不是同一个对象：规范定义的是「属性缺失时如何解释」，浏览器加的是「没写就替你补一个 Lax」的策略层。

这个差别有实际后果。如果你的服务端依赖「不写就是 None」，那在所有现代浏览器上都是错的；如果你的服务端依赖「不写就是 Lax」，那在极老的客户端和非浏览器 HTTP 客户端上又不成立。

`Lax + POST` 的 2 分钟宽限是这段历史里最容易漏掉的一笔。它存在的原因很具体：很多 SSO 流程是「第三方站点 → POST 回你的站点」，如果不给窗口，Chrome 80 上线当天会打断一大批登录。于是 Chromium 留了一个口子——**创建时间在 2 分钟内的 cookie，跨站顶级 POST 也带上**。

关键在「创建时间」。不是请求时间，是 cookie 自己的年龄。用户在你的登录页停留超过 2 分钟再去第三方发起 POST，这条 cookie 就不带了。

还有一条更少人知道：这个宽限只对**没有写 SameSite 属性**的 cookie 生效。一旦你显式写了 `SameSite=Lax`，浏览器认为你已经表过态，宽限取消。所以「我写了 Lax，应该和默认一样吧」是错的——写出来比不写更严格，恰恰会把那 2 分钟弄丢。

| 请求形态 | 未声明（按 Lax + 宽限） | 显式 `Lax` | `Strict` | `None; Secure` |
|---|---|---|---|---|
| 同站任意请求 | 带 | 带 | 带 | 带 |
| 跨站顶级导航 GET | 带 | 带 | **不带** | 带 |
| 跨站顶级导航 POST | 2 分钟内带，之后不带 | **不带** | 不带 | 带 |
| 跨站 iframe / img / script / fetch | 不带 | 不带 | 不带 | 带 |

## 三、Lax 的边界画在「顶级导航 + 安全方法」

`Lax` 的规则可以压成一句话：这个请求是不是**用户主动把整个页面导航过去**，并且用的是**安全方法**。

安全方法指 `GET`、`HEAD`、`OPTIONS`、`TRACE`——定义上的意思是「不改变服务端状态」，`POST` 不在里面。

按这个规则过一遍常见场景：

- 地址栏输入网址、点书签、点别人页面上的 `<a href>`，都是顶级 GET 导航，带。
- 302 / 303 跳转链，只要发起方是顶级导航，链上每一跳仍按顶级导航算，带。OAuth 回调就活在这一条上。
- 跨站的 `<form method="post">` 自动提交，不带。这一条挡住了大量 CSRF。
- 页面里 `<iframe src>`、`<img src>`、`<script src>`、`fetch()`、`XHR`，全部不带，因为它们不是导航，是子资源。

第三条和第四条合起来，就是 Lax 的设计意图：拦住「别的站点偷偷用你的身份发请求」，放行「用户自己点过来」。代价是 GET 型的跨站请求仍然带 cookie，所以任何**用 GET 改状态**的接口在 Lax 下依然是敞开的。CSRF 防护不能只靠 SameSite，这条老结论没变。

302 那条要多说一句。判断「是不是顶级导航」看的是发起请求的上下文，不是看目标。第三方站点 302 到你的回调地址，浏览器把这次跳转当作导航的延续，`Sec-Fetch-Site` 会标成 `cross-site`，但导航类型仍是 `navigate`，Lax 放行。这也是为什么 Lax 能当 OAuth 的默认选项——换成 Strict 就死。

## 四、Strict：从搜索引擎点进来是未登录

`Strict` 在任何跨站请求上都不带 cookie，包括顶级导航。规则干净，体验有坑。

用户从搜索结果点进来，第一跳是 `cross-site` 的顶级导航，`Strict` 下浏览器不带 `sid`。服务端拿不到会话，按匿名叫渲染，页面右上角显示「登录」。页面加载完之后，页面里的同站子请求（头像接口、未读计数）会带上 cookie——因为那些是同站请求。用户看到的是一个自相矛盾的状态：内容区知道你的偏好，头部说你没登录。

刷新一次就对了，因为刷新是同站导航，cookie 带上，服务端重新渲染。这个「刷新才好」的形态太典型了，凡是听到这个描述，基本可以先怀疑 Strict。

那 Strict 还值不值得用。看 cookie 干什么：

- 会话 cookie 用 Strict，等于给所有外链入口加了一道「看起来没登录」的门。搜索结果、社交分享、邮件里的链接，全部中招。入口流量越大，损失越明显。
- 只对高风险动作生效的 cookie（比如二次验证的临时票据、CSRF token）用 Strict 是合理的，因为这些动作本来就发生在站内，用户不会从外站直接 POST 过来。
- 想要「外链进来也带、但只在站内导航才带」这种中间态，只能自己拼：一条 Lax 的会话 cookie 负责「认得出你」，一条 Strict 的标记 cookie 负责「确认这是一次站内发起的敏感操作」。

两条 cookie 的写法是这样的：

```js
// 会话用 Lax：外链点进来也能认出来
res.headers.append(''set-cookie'',
  `sid=${token}; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=2592000`);
// 敏感动作的票据用 Strict：只有站内导航才带得过来
res.headers.append(''set-cookie'',
  `op=${nonce}; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=600`);
```

删文章、改邮箱这类操作要求两条同时在。从外站直接点进来时，`sid` 在、`op` 不在，服务端能识别出「这是一次外来入口」，于是先跳一次站内页把 `op` 补上，再放行——用户多看到一次跳转，但不会在「看起来未登录」的状态里操作。这套东西的成本不在代码，在每一次新增敏感接口时都要记得同时校验两条，漏一次就等于没做。

本站没上这套，因为删改动作全部走 `/api/*` 的 `POST` + 同源校验，Strict 那层没有额外的收益。

## 五、None 必须配 Secure，否则整条被丢

`SameSite=None` 的意思是「跨站也发」。这个能力太强，规范给它绑了一个前置条件：必须同时有 `Secure`，也就是只能走 HTTPS。

不满足会怎样：**整条 cookie 不被存储**。不是「存了但不发」，是浏览器在解析 `Set-Cookie` 那一步就拒绝了。表现是 DevTools 的 Application 面板里根本找不到这条 cookie，Network 里那条响应带 `Set-Cookie`，但下一跳请求的 `Cookie` 头是空的。

Chrome 会在这条响应上给一条警告，大意是「这条 Set-Cookie 被拦了，因为它带了 SameSite=None 却没有 Secure，而 SameSite=None 要求 Secure」。看到这句话，不用怀疑别的，先把 `Secure` 补上。

三种写法的完整形态：

```http
# 站内会话，默认值即可。不要写 Domain，host-only 更安全
Set-Cookie: sid=eyJ1aWQiOjEyfQ; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=2592000

# 需要跨站嵌入时：None 和 Secure 必须成对，缺一个整条失效
Set-Cookie: sid=eyJ1aWQiOjEyfQ; Path=/; HttpOnly; Secure; SameSite=None; Max-Age=2592000

# 想跨子域共享：加 Domain。加完 de5.net 下所有子域都会收到
Set-Cookie: sid=eyJ1aWQiOjEyfQ; Domain=de5.net; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=2592000
```

`None` 的生存空间在收窄。Safari 和 Firefox 默认就拦第三方 cookie，Chrome 的限制分阶段推进、后来改成以用户选择为主，各家节奏不一致，具体以官方公告为准。能确定的是方向：`SameSite=None` 这一类的第三方 cookie 是第一批被处理的，因为它同时具备「跨站可见」和「长期存在」两个特征，是追踪链路最依赖的形态。

真要跨站嵌入又有正当理由，现在的做法是 CHIPS：`SameSite=None; Secure; Partitioned`，cookie 按顶层站点分区，每个嵌入方拿到的是独立的一份，跨站追踪就断了。代价是被嵌入方换一个宿主站就换一份状态，适合「嵌在别人页面里的客服窗口」，不适合「全站单点登录」。

## 六、SameSite 挡不住的那一半

把 Lax 当成 CSRF 的完整答案，会漏掉三块。

**第一块：GET 型的写操作。** Lax 只按方法分类，不看接口语义。`<a href="https://exia.de5.net/post/3/delete">点我看猫</a>` 是一次跨站顶级 GET 导航，带 cookie，服务端如果真在这条路由上删了东西，SameSite 一点没帮上忙。同理 `/logout?next=...` 这类用 GET 实现的登出，任何第三方页面都能把你踢下线——危害不大，但说明「改状态必须 POST」不是代码风格，是安全前提。

**第二块：2 分钟的宽限。** 用户刚在第三方站点完成一次授权，2 分钟内那张跨站 POST 表单会带着你刚写的 cookie 一起提交。这个窗口原本是为了不打断 SSO，代价是跨站 POST 在最关键的 2 分钟里是通的。显式写 `SameSite=Lax` 能关掉它，这也是第二节说「写出来比不写更严」的实际意义——如果你的站点是 Strict 派，把 Lax 写死反而能消掉这个窗口。

**第三块：子域能往主域种 cookie。** `img.de5.net` 返回一条 `Set-Cookie: sid=xxx; Domain=de5.net; Path=/`，浏览器会接受——`de5.net` 是该 host 的后缀，合法。于是 `sid` 这个名字在 `exia.de5.net` 上出现了两条作用域不同的 cookie，之后每个请求都会把两条一起放进 `Cookie` 头。

哪条生效取决于顺序。浏览器按 `Path` 长度降序排，同长度按创建时间升序；`src/utils.js` 的 `parseCookies` 是逐段赋值、后出现的覆盖前面的，所以最终取到的是排在最后那条。`Path=/` 已经是最短的一档，长度上分不出胜负，剩下的变量就是创建时间——**后写入的那条排在后面，也就是胜出的那条**。注入方只要让自己的写入发生在主站之后，就能赢；它不需要抢第一次，等会话刷新时再种一次就行。这套手法叫 cookie tossing：攻击者不需要攻破主站，只需要控制任意一个子域，或者一个已经废弃、CNAME 还指着的子域。SameSite 在这件事上完全不发音，因为 `img.de5.net` 和 `exia.de5.net` 是同站，跨站判断根本没启动。

第三块的解法是 `__Host-` 前缀：

```http
# 前缀强制三件事：必须 Secure、必须 Path=/、必须不带 Domain
Set-Cookie: __Host-sid=eyJ1aWQiOjEyfQ; Path=/; Secure; HttpOnly; SameSite=Lax
```

浏览器在看到 `__Host-` 前缀时会校验这三条，缺一条就拒绝存储，带 `Domain=` 直接拒。于是 `img.de5.net` 没办法把 `__Host-sid` 种到 `exia.de5.net` 上：带 `Domain=de5.net` 会被浏览器打回，不带 `Domain` 只能种给它自己那个主机名，主站收不到。代价是这条 cookie 永远只属于一个主机名，跨子域共享和它互斥。本站目前没用这个前缀，`sid` 还是裸名，能改但会影响已经发出去的 30 天会话（改了等于所有人重新登录一次），所以先记着。

这三块合起来说明一件事：SameSite 是纵深防御里的一层，不是边界本身。它能挡住「浏览器替你自动附上身份」的大部分场景，挡不住「接口自己用 GET 改状态」和「同站内的越权写入」。

## 七、和 CORS 是两套闸，报错各不相同

SameSite 决定**请求发出去时带不带 cookie**，CORS 决定**响应回来之后 JS 能不能读**。两件事发生在不同时刻，报错也完全不同。混在一起排查，最常见的结局是改了一边、另一边还在拦。

带凭证的跨站 `fetch` 要同时满足三个条件：

```js
// 前端：默认值是 same-origin，跨站必须显式写 include
const res = await fetch(''https://api.de5.net/whoami'', {
  method: ''GET'',
  credentials: ''include'',           // 少了这一行，请求照发，cookie 不带
  headers: { accept: ''application/json'' },
});
console.log(await res.json());      // 服务端回显这次实际收到的 cookie 名
```

```http
# 服务端：Origin 必须回具体值，不能是 *
Access-Control-Allow-Origin: https://exia.de5.net
Access-Control-Allow-Credentials: true
Vary: Origin
```

第三个条件藏在细节里：`Allow-Origin` 不能是 `*`。星号的含义是「任何源都能读」，而带凭证的响应一旦允许任何源读，等于把会话数据广播出去，所以规范直接禁止这个组合。

预检这一段还有个容易忽略的分工。只有当请求「不是简单请求」时才会先发 `OPTIONS`——带 `content-type: application/json` 就属于不是，因为 JSON 不在允许的三个类型里（只有 `application/x-www-form-urlencoded`、`multipart/form-data`、`text/plain`）。预检本身不带 cookie，所以它检验的是「服务端允不允许这个源发这种请求」，凭证校验发生在紧随其后的第二次请求上。

这带来一个缓存陷阱：如果响应里没有 `Vary: Origin`，CDN 会把「给 A 站看的 `Allow-Origin: https://a.example.com`」缓存下来，回给 B 站。表现是 CORS 时好时坏，刷新几次又能过。本站有边缘缓存，这条不是假设——凡是按 `Origin` 变头的响应，`Vary` 必须写全，否则缓存层会把一个访客的答案发给所有人。

| 缺哪个条件 | 请求带 cookie 了吗 | 现象 / 报错 |
|---|---|---|
| 前端没写 `credentials: ''include''` | 没带 | 请求 200，响应正常，但 `Set-Cookie` 被忽略，JS 无任何报错 |
| `Allow-Origin` 写成 `*` | 带了 | 响应被拦，控制台报 `Allow-Origin` 在 `include` 模式下不能是通配符 |
| 有 `Allow-Origin`，缺 `Allow-Credentials: true` | 带了 | 响应被拦，控制台说凭证模式是 `include`，但该响应头为空 |
| 服务端全对，但 cookie 是 `SameSite=Lax` | **没带** | CORS 全绿、状态 200、服务端认为你没登录 |

最后一行是这一节的重点。前三行的失败都在控制台里有字，第四行**没有任何报错**：CORS 检查的是「这个源能不能读这个响应」，而这条响应本身是合法的、可读的，只是里面的业务逻辑说「未登录」。于是现象变成「接口 200，返回 `{"user":null}`」，往前端和往后端互相甩锅。

反过来还有一个更阴的版本：cookie 没带上，CORS 反而更容易通过。因为不带凭证的请求只校验 `Allow-Origin`，`*` 也合法。所以「我把 `Allow-Origin` 改成 `*` 之后不报错了」不是修好了，是把凭证彻底关了——请求能通，身份没了。

排查顺序建议倒过来：先在 Network 的请求头里确认 `Cookie` 到底有没有出现，再看响应头。`Cookie` 空着就往下查 SameSite 和 `Domain`，`Cookie` 有值但 JS 读不到才轮到 CORS。方向反了会白改半天。

## 八、本站真实用的是哪一档

`src/utils.js` 里那个 `setCookie` 把属性写死了：

```js
export function setCookie(name, value, opts = {}) {
  const parts = [`${name}=${encodeURIComponent(value)}`, ''Path=/'', ''HttpOnly'', ''SameSite=Lax''];
  if (opts.maxAge !== undefined) parts.push(`Max-Age=${opts.maxAge}`);
  if (opts.secure !== false) parts.push(''Secure'');
  return parts.join(''; '');
}
```

`SameSite=Lax` 是硬编码的，`Secure` 默认开。`src/auth.js` 第 237 行用它写会话：

```js
headers.append(''set-cookie'', setCookie(COOKIE, token, { maxAge: 60 * 60 * 24 * 30 }));
```

`COOKIE` 是 `sid`，有效期 30 天，`Path=/`，`HttpOnly`，`Secure`，`SameSite=Lax`，**没有 `Domain`**。最后这一点意味着它是 host-only 的，只回给 `exia.de5.net`，任何子域都拿不到。

选 Lax 的理由不是「默认值省事」，是 OAuth 回调走不通 Strict。登录流程是这样的：`/login` 写一条 `oauth_state`，302 到 GitHub；用户在 GitHub 授权完，GitHub 302 回 `https://exia.de5.net/auth/callback?code=...&state=...`。这一跳是**跨站的顶级 GET 导航**。

- Lax：带上 `oauth_state`，`state` 对得上，换 token，写 `sid`。
- Strict：不带 `oauth_state`，`state` 为空，校验失败，用户 100% 看到「登录状态已失效」。

这是 Strict 在本站唯一但致命的坏处。同一段逻辑在 `src/auth.js` 的 131、132 行写了两条 cookie，`oauth_state` 和 `oauth_next`，都是 `SameSite=Lax; Max-Age=600; Secure`，600 秒跟 code 的寿命对齐。回调成功后 238、239 行立刻把它们置空。

顺带说一条跟 SameSite 无关、但同一个坑位的东西：`src/cache.js` 的 `edgePut` 在写入缓存副本前有一行

```js
headers.delete(''set-cookie'');
```

这行必须有。边缘缓存是给所有匿名访客复用的，如果某个响应带着 `Set-Cookie: sid=...` 被存进去，下一个访客就会收到别人的会话。SameSite 管的是「这条 cookie 该发给谁」，缓存管的是「这条响应该给谁看」，两个边界都得守。

评论区的 `cmt_did` 也是同一条路：`src/api.js` 第 807 行用 `setCookie` 写设备 id，同样落成 `SameSite=Lax`。现在没有任何跨站嵌入场景，这样写没问题。如果哪天把评论区做成可嵌入的 iframe 给别人的站用，`cmt_did` 在 Lax 下永远不会发出去，防重复评论会直接失效——那时候要改成 `None; Secure; Partitioned`，同时接受「每个宿主站一份独立 id」的后果。

## 九、几个容易判错的边界

**IP 地址没有 eTLD+1。** 访问 `http://1.2.3.4` 时，site 就是这个 IP 本身（不含端口）。所以 `1.2.3.4:8080` 与 `1.2.3.4:80` 同 site，`1.2.3.4` 与 `5.6.7.8` 跨站。用 IP 做本地联调时，SameSite 的判断和用域名完全不是一回事。

**公共后缀列表决定 eTLD+1，不是「最后两段」。** `a.github.io` 与 `b.github.io` 看起来同域，实际上 `github.io` 在公共后缀列表里，两者的 eTLD+1 分别是 `a.github.io` 和 `b.github.io`，属于**不同 site**。同理 `example.co.uk` 的 eTLD+1 是 `example.co.uk`，不是 `co.uk`。这条决定了「把测试环境放在别人的二级域下」时，cookie 一定不共享。

**`localhost` 与 `127.0.0.1` 是两个 site。** 两个都没有可注册域名，各按自身 host 算。想在本机做跨站实验，这是最省事的一对：`localhost:3000` 与 `127.0.0.1:3001` 天然跨站，不用改 hosts。

**同站不同端口不触发 SameSite。** `localhost:3000` 与 `localhost:3001` 同 site（端口不属于 site 的组成部分），但 CORS 会拦——`origin` 含端口。这个组合刚好把两套闸拆开看：SameSite 沉默，CORS 报错。

**`Path` 不是安全边界。** `Path=/admin` 只约束「浏览器往哪些路径发」，不阻止同源的其他路径通过 `document.cookie` 读到它（`HttpOnly` 才阻止）。把它当权限用，等于没设防。

## 十、一条清单

下次遇到「cookie 该带没带」，按这个顺序排：

1. 先确认是不是跨站。比 eTLD+1，不要比 host。同站不同子域的问题跟 SameSite 无关，去查 `Domain` 属性和 host-only。
2. 看那条 cookie 的 `SameSite` 到底是 `Lax`、`Strict`、`None` 还是真·没写。没写和写了 Lax 在 2 分钟宽限上行为不同。
3. 判断请求形态：顶级导航还是子资源，GET 还是 POST。Lax 只认「顶级导航 + 安全方法」。
4. `None` 的必须回头看有没有 `Secure`。没有就是整条不存在，不是不发。
5. 最后才看 CORS。`Cookie` 头空着的时候，CORS 配得再对也没用。

## 怎么自己验一遍

先说清楚工具的能力边界：`curl` 能看服务端发了什么，看不到浏览器会怎么筛。`curl` 不是浏览器，没有 SameSite 策略，你给它 `-b` 它就发，不管是不是跨站。

第一步，看服务端到底写了哪些属性：

```bash
# 只看响应头。登录入口会 302 到 GitHub，所以跟一次跳转没必要，看第一跳就够了
curl -sI https://exia.de5.net/login | grep -i ''^set-cookie''
```

按 `src/auth.js` 第 131、132 行的写法，这两条响应头应该是这样（值截断了）：

```text
set-cookie: oauth_state=3f2a...; Path=/; HttpOnly; SameSite=Lax; Max-Age=600; Secure
set-cookie: oauth_next=%2Fp%2Fsamesite-behavior; Path=/; HttpOnly; SameSite=Lax; Max-Age=600; Secure
```

两条都在，属性齐全。这一步能确认的只有「服务端没写错」，跨站会不会被拦，要到浏览器里看。

再发一次，把来源伪装成外站：

```bash
# 带上外站的 Origin 和 Referer，响应和上面一模一样
curl -sI https://exia.de5.net/login \
  -H ''Origin: https://example.org'' \
  -H ''Referer: https://example.org/post'' | grep -i ''^set-cookie''
```

```text
set-cookie: oauth_state=3f2a...; Path=/; HttpOnly; SameSite=Lax; Max-Age=600; Secure
```

同一条 `Set-Cookie`，一个字都没变。服务端不看 `Origin`，只负责把属性写出来；存不存、什么时候带，由浏览器收到响应之后自己算。所以在 `curl` 里永远复现不出「跨站 cookie 不发送」——这也是为什么这类问题必须开浏览器。`curl -b ''sid=abc''` 手动塞进去的 cookie，它一样照发，不管你把 `Referer` 写成什么。

第二步，在真实浏览器里看存储。打开 DevTools → Application → 左侧 Storage → Cookies → 选中 `https://exia.de5.net`。表格里有一列 `SameSite`，值只会是 `Lax`、`Strict`、`None` 或空白。空白表示这条 cookie 在落盘时没有该属性，浏览器会按 Lax 解释——但别指望它替你补上，服务端该写的还是要写。

同一张表里再看三列：`Domain` 为空表示 host-only（只发主站），`HttpOnly` 打勾表示 JS 读不到，`Secure` 打勾表示只走 HTTPS。这三列加 `SameSite` 一列，cookie 的发送条件就全了。

第三步，看请求实际带了什么。Network → 选一条请求 → Headers → Request Headers 里的 `Cookie`。有值就是带了，没这一行就是没带。想看被 SameSite 挡掉的那几条，在 Network 的请求详情里切到 Cookies 子面板，被拦的会单独标出来；Application → Cookies 面板上有个 `Show filtered out request cookies` 的开关，打开后能看到「存在但没发」的 cookie，这一栏最有用——它把「没有这条 cookie」和「有这条但被拦了」分开了，而这两种情况的修法完全不同。

要在控制台里一次打印「到底带了哪几条」，得让服务端回显，因为 `HttpOnly` 的那条 JS 永远读不到：

```js
// 页面控制台里跑：对比「服务端收到什么」和「JS 看得见什么」
const probe = async (url) => {
  const r = await fetch(url, { credentials: ''include'' });   // 跨站时 include 才有意义
  const j = await r.json();                                  // 服务端回显 cookie 名数组
  const js = document.cookie.split('';'')
    .map((s) => s.trim().split(''='')[0]).filter(Boolean);
  console.log(url);
  console.log(''  服务端收到:'', j.names, `共 ${j.count} 条`);
  console.log(''  JS 可见  :'', js);
};

await probe(''/api/whoami'');                       // 同站：两条都应该在
await probe(''https://api.example.net/whoami'');    // 不同 site：Lax 那条不该出现
```

服务端那一侧只要能回显 `request.headers.get(''cookie'')` 里出现的名字就够了，不需要解析值：

```js
// Worker 侧：把这次请求实际收到的 cookie 名回显出来
export default {
  async fetch(req) {
    const raw = req.headers.get(''cookie'') || '''';
    const names = raw.split('';'').map((s) => s.trim().split(''='')[0]).filter(Boolean);
    const origin = req.headers.get(''origin'') || '''';
    return new Response(JSON.stringify({ names, count: names.length }), {
      headers: {
        ''content-type'': ''application/json'',
        // 带凭证时只能回具体 Origin，* 会被浏览器拒掉，所以把请求里的 Origin 原样回写
        ''access-control-allow-origin'': origin,
        ''access-control-allow-credentials'': ''true'',
        vary: ''Origin'',
      },
    });
  },
};
```

两行输出的差值就是 `HttpOnly` 的条目；两个 URL 的差值就是 SameSite 拦掉的部分。同站那次如果 `服务端收到` 是空的，问题一定不在 SameSite，去查 `Path` 和 `Domain`——这两条在 set 的时候就决定了 cookie 会不会被送到这个路径和这个主机。

第四步，做一次对照。本机起两个服务：`http://localhost:3000` 写 cookie 并渲染一个页面，页面里 `fetch(''http://127.0.0.1:3001/echo'', { credentials: ''include'' })`；`127.0.0.1:3001` 把收到的 `Cookie` 头原样回显。按 site 的定义，`localhost` 与 `127.0.0.1` 是两个 site，这次请求算跨站，Lax 下 cookie 不会出现，回显是空的。把目标换成 `http://localhost:3001/echo`，同 site 不同 origin，cookie 会出现——如果两边都监听在同一台机器上、代码完全一样，唯一的变量就是 host。

这一步我只在纸面上推过，没在三个独立注册域名上跑过完整对照。按规范和浏览器实现应当如此，结论到推断为止；要拿真数，得有两个真实域名和一份证书，本机这对只能验机制、验不了「公共后缀列表」那一层。

SameSite 的坑几乎都不在三种取值本身，在它前面那一步：**这条请求到底算不算跨站**。这一步判错，后面三种取值推得再细都是白推。

相关：系列上一篇是[《JWT 的 exp 到底在哪一层被校验》](/p/jwt-exp-verify)，讲凭证本身；这一篇讲凭证怎么被浏览器带出去。SameSite 决定「带不带」，跨域读取走的是另一套闸，而带 cookie 的跨域请求还要过 CORS 那三个条件——[《评论区防滥用》](/p/comment-anti-spam)里那段表单提交的鉴权就是两套闸同时生效的例子。预检那一步的成本单独写了一篇：[《CORS 预检不是每个请求都发》](/p/cors-preflight-cost)把四种间隔下 OPTIONS 的实测次数都列了出来。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>SameSite 比的是 site，不是 origin。<code>a.example.com</code> 和 <code>b.example.com</code> 是两个 origin、一个 site，两者之间的请求<strong>根本不进入 SameSite 的判断</strong>。绝大多数「明明是同域却不发 cookie」的误判，都是把这两件事当成了同一件。</p>
<p>未声明 <code>SameSite</code> 的 cookie，Chrome 从 80（2020-02-04）起按 <code>Lax</code> 处理。但有一个例外：cookie 写入后 <strong>2 分钟内</strong>，跨站顶级 POST 也会带上。这个宽限只对「什么都没写」的 cookie 生效——显式写 <code>SameSite=Lax</code> 反而比不写更严，宽限直接消失。</p>
<p><code>Lax</code> 的判定只有一条：<strong>顶级导航 + 安全方法</strong>。地址栏回车、点超链接、302 跳转、<code>&lt;form method=&quot;get&quot;&gt;</code> 都算；跨站 <code>POST</code> 表单不算；iframe、<code>img</code>、<code>script</code>、<code>fetch</code> 这类子资源请求一律不算。所以 Lax 放行的是「用户主动跳过来」，拦住的是「别人页面上的东西顺手拿你的身份」。</p>
<p><code>Strict</code> 连第一条也不给。从搜索结果点进来的那一次导航不带 cookie，服务端渲染出未登录页面，刷新一次才登录——因为刷新是同站导航。这是 Strict 最典型的体验坑，不是 bug。</p>
<p><code>None</code> 必须同时带 <code>Secure</code>，否则浏览器直接丢弃整条 cookie，连存都不存。跨站 iframe 嵌入、跨站带凭证 API 调用只有这一个选项，它也是第三方 cookie 收缩里最先被打掉的一类。</p>
<h2 id="一-site-是-etld-1-origin-是三元组"><a class="h-anchor" href="#一-site-是-etld-1-origin-是三元组">#</a>一、site 是 eTLD+1，origin 是三元组</h2>
<p><code>origin</code> 的定义是 <code>scheme + host + port</code>，三者任一不同就是不同 origin。<code>site</code> 的定义是 <code>scheme + eTLD+1</code>，其中 eTLD+1 指公共后缀再加一级，比如 <code>example.com</code>、<code>example.co.uk</code>。</p>
<p>两个概念差在哪：<code>origin</code> 精确到端口，<code>site</code> 只到可注册域名。<code>https://a.example.com:8443</code> 和 <code>https://b.example.com</code> 是两个 origin、一个 site。</p>
<div class="table-wrap"><table><thead><tr><th>组合</th><th>例子</th><th>同 site？</th><th>同 origin？</th><th>算跨站？</th></tr></thead><tbody><tr><td>同 site 同 origin</td><td><code>https://a.example.com/x</code> 与 <code>https://a.example.com/y</code></td><td>是</td><td>是</td><td>否</td></tr><tr><td>同 site 不同 origin（子域）</td><td><code>https://a.example.com</code> 与 <code>https://b.example.com</code></td><td>是</td><td>否</td><td>否</td></tr><tr><td>同 site 不同 origin（端口）</td><td><code>https://a.example.com</code> 与 <code>https://a.example.com:8443</code></td><td>是</td><td>否</td><td>否</td></tr><tr><td>同 host 不同 scheme</td><td><code>http://a.example.com</code> 与 <code>https://a.example.com</code></td><td>否</td><td>否</td><td><strong>是</strong></td></tr><tr><td>不同 site</td><td><code>https://a.example.com</code> 与 <code>https://a.example.org</code></td><td>否</td><td>否</td><td>是</td></tr></tbody></table></div>
<p>第四行值得单独说：<code>http</code> 与 <code>https</code> 之间现在算跨站。浏览器把 scheme 也算进 site 的比较（schemeful same-site），所以从 <code>http://exia.de5.net</code> 跳到 <code>https://exia.de5.net</code>，Lax 的判断是「跨站顶级 GET 导航」——恰好放行，看起来像同站，其实走了跨站那条分支。哪天规则再收紧，这一条就是隐藏的断裂点。</p>
<p>第三行也反直觉：端口不同不影响 site。<code>localhost:3000</code> 和 <code>localhost:3001</code> 同 site，<code>fetch</code> 互调时 SameSite 不参与判断，但 CORS 会拦——这是两个独立的闸，别指望一个能替另一个。</p>
<p>判断一次请求落在哪一行，不用猜。浏览器会在请求上带 <code>Sec-Fetch-Site</code>，取值四个：<code>same-origin</code>、<code>same-site</code>、<code>cross-site</code>、<code>none</code>。地址栏输入是 <code>none</code>，点站内链接是 <code>same-origin</code>，<code>a.example.com</code> 跳到 <code>b.example.com</code> 是 <code>same-site</code>，跳到 <code>example.org</code> 是 <code>cross-site</code>。这个头的算法和 SameSite 用的是同一套 site 判定，所以在 Network 里看到它，就等于看到了浏览器的判断结果。它对不上你的预期时，错的一定是预期。</p>
<p>拿本站的具体域名举例。主站是 <code>exia.de5.net</code>，eTLD+1 是 <code>de5.net</code>。如果哪天加一台图床 <code>img.de5.net</code>：</p>
<ul><li>从 <code>exia.de5.net</code> 请求 <code>img.de5.net</code> 的图片，<strong>同站</strong>，SameSite 完全不吭声。</li><li>但 <code>sid</code> 这条 cookie 是在 <code>exia.de5.net</code> 上写的，没有写 <code>Domain=</code>，浏览器按 <strong>host-only</strong> 存，只回给 <code>exia.de5.net</code> 这一个主机名。<code>img.de5.net</code> 一个字节都收不到。</li></ul>
<p>第二种情况的锅不在 SameSite，在 <code>Domain</code> 属性缺失。我见过太多人这时候去改 SameSite，改成 <code>None; Secure</code> 依然不发，因为跨子域共享靠的是 <code>Domain=de5.net</code>，跟 SameSite 是两个维度。加 <code>Domain</code> 之后 cookie 会发给 <code>de5.net</code> 下所有子域，任何一台子域被接管，会话就一起没了——这才是要不要加的真实取舍。</p>
<h2 id="二-默认值是-lax-但规范和浏览器说的不是一回事"><a class="h-anchor" href="#二-默认值是-lax-但规范和浏览器说的不是一回事">#</a>二、默认值是 Lax，但规范和浏览器说的不是一回事</h2>
<p>读 RFC 6265bis 会发现，<code>SameSite</code> 缺省时的规范默认值是 <code>None</code>。读 Chrome 的行为会发现，缺省时按 <code>Lax</code> 处理。两条都对，问的不是同一个对象：规范定义的是「属性缺失时如何解释」，浏览器加的是「没写就替你补一个 Lax」的策略层。</p>
<p>这个差别有实际后果。如果你的服务端依赖「不写就是 None」，那在所有现代浏览器上都是错的；如果你的服务端依赖「不写就是 Lax」，那在极老的客户端和非浏览器 HTTP 客户端上又不成立。</p>
<p><code>Lax + POST</code> 的 2 分钟宽限是这段历史里最容易漏掉的一笔。它存在的原因很具体：很多 SSO 流程是「第三方站点 → POST 回你的站点」，如果不给窗口，Chrome 80 上线当天会打断一大批登录。于是 Chromium 留了一个口子——<strong>创建时间在 2 分钟内的 cookie，跨站顶级 POST 也带上</strong>。</p>
<p>关键在「创建时间」。不是请求时间，是 cookie 自己的年龄。用户在你的登录页停留超过 2 分钟再去第三方发起 POST，这条 cookie 就不带了。</p>
<p>还有一条更少人知道：这个宽限只对<strong>没有写 SameSite 属性</strong>的 cookie 生效。一旦你显式写了 <code>SameSite=Lax</code>，浏览器认为你已经表过态，宽限取消。所以「我写了 Lax，应该和默认一样吧」是错的——写出来比不写更严格，恰恰会把那 2 分钟弄丢。</p>
<div class="table-wrap"><table><thead><tr><th>请求形态</th><th>未声明（按 Lax + 宽限）</th><th>显式 <code>Lax</code></th><th><code>Strict</code></th><th><code>None; Secure</code></th></tr></thead><tbody><tr><td>同站任意请求</td><td>带</td><td>带</td><td>带</td><td>带</td></tr><tr><td>跨站顶级导航 GET</td><td>带</td><td>带</td><td><strong>不带</strong></td><td>带</td></tr><tr><td>跨站顶级导航 POST</td><td>2 分钟内带，之后不带</td><td><strong>不带</strong></td><td>不带</td><td>带</td></tr><tr><td>跨站 iframe / img / script / fetch</td><td>不带</td><td>不带</td><td>不带</td><td>带</td></tr></tbody></table></div>
<h2 id="三-lax-的边界画在-顶级导航-安全方法"><a class="h-anchor" href="#三-lax-的边界画在-顶级导航-安全方法">#</a>三、Lax 的边界画在「顶级导航 + 安全方法」</h2>
<p><code>Lax</code> 的规则可以压成一句话：这个请求是不是<strong>用户主动把整个页面导航过去</strong>，并且用的是<strong>安全方法</strong>。</p>
<p>安全方法指 <code>GET</code>、<code>HEAD</code>、<code>OPTIONS</code>、<code>TRACE</code>——定义上的意思是「不改变服务端状态」，<code>POST</code> 不在里面。</p>
<p>按这个规则过一遍常见场景：</p>
<ul><li>地址栏输入网址、点书签、点别人页面上的 <code>&lt;a href&gt;</code>，都是顶级 GET 导航，带。</li><li>302 / 303 跳转链，只要发起方是顶级导航，链上每一跳仍按顶级导航算，带。OAuth 回调就活在这一条上。</li><li>跨站的 <code>&lt;form method=&quot;post&quot;&gt;</code> 自动提交，不带。这一条挡住了大量 CSRF。</li><li>页面里 <code>&lt;iframe src&gt;</code>、<code>&lt;img src&gt;</code>、<code>&lt;script src&gt;</code>、<code>fetch()</code>、<code>XHR</code>，全部不带，因为它们不是导航，是子资源。</li></ul>
<p>第三条和第四条合起来，就是 Lax 的设计意图：拦住「别的站点偷偷用你的身份发请求」，放行「用户自己点过来」。代价是 GET 型的跨站请求仍然带 cookie，所以任何<strong>用 GET 改状态</strong>的接口在 Lax 下依然是敞开的。CSRF 防护不能只靠 SameSite，这条老结论没变。</p>
<p>302 那条要多说一句。判断「是不是顶级导航」看的是发起请求的上下文，不是看目标。第三方站点 302 到你的回调地址，浏览器把这次跳转当作导航的延续，<code>Sec-Fetch-Site</code> 会标成 <code>cross-site</code>，但导航类型仍是 <code>navigate</code>，Lax 放行。这也是为什么 Lax 能当 OAuth 的默认选项——换成 Strict 就死。</p>
<h2 id="四-strict-从搜索引擎点进来是未登录"><a class="h-anchor" href="#四-strict-从搜索引擎点进来是未登录">#</a>四、Strict：从搜索引擎点进来是未登录</h2>
<p><code>Strict</code> 在任何跨站请求上都不带 cookie，包括顶级导航。规则干净，体验有坑。</p>
<p>用户从搜索结果点进来，第一跳是 <code>cross-site</code> 的顶级导航，<code>Strict</code> 下浏览器不带 <code>sid</code>。服务端拿不到会话，按匿名叫渲染，页面右上角显示「登录」。页面加载完之后，页面里的同站子请求（头像接口、未读计数）会带上 cookie——因为那些是同站请求。用户看到的是一个自相矛盾的状态：内容区知道你的偏好，头部说你没登录。</p>
<p>刷新一次就对了，因为刷新是同站导航，cookie 带上，服务端重新渲染。这个「刷新才好」的形态太典型了，凡是听到这个描述，基本可以先怀疑 Strict。</p>
<p>那 Strict 还值不值得用。看 cookie 干什么：</p>
<ul><li>会话 cookie 用 Strict，等于给所有外链入口加了一道「看起来没登录」的门。搜索结果、社交分享、邮件里的链接，全部中招。入口流量越大，损失越明显。</li><li>只对高风险动作生效的 cookie（比如二次验证的临时票据、CSRF token）用 Strict 是合理的，因为这些动作本来就发生在站内，用户不会从外站直接 POST 过来。</li><li>想要「外链进来也带、但只在站内导航才带」这种中间态，只能自己拼：一条 Lax 的会话 cookie 负责「认得出你」，一条 Strict 的标记 cookie 负责「确认这是一次站内发起的敏感操作」。</li></ul>
<p>两条 cookie 的写法是这样的：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 会话用 Lax：外链点进来也能认出来</span>
res.headers.<span class="tok-f">append</span>(<span class="tok-s">&#39;set-cookie&#39;</span>,
  <span class="tok-s">`sid=${token}; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=2592000`</span>);
<span class="tok-c">// 敏感动作的票据用 Strict：只有站内导航才带得过来</span>
res.headers.<span class="tok-f">append</span>(<span class="tok-s">&#39;set-cookie&#39;</span>,
  <span class="tok-s">`op=${nonce}; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=600`</span>);</code></pre></div>
<p>删文章、改邮箱这类操作要求两条同时在。从外站直接点进来时，<code>sid</code> 在、<code>op</code> 不在，服务端能识别出「这是一次外来入口」，于是先跳一次站内页把 <code>op</code> 补上，再放行——用户多看到一次跳转，但不会在「看起来未登录」的状态里操作。这套东西的成本不在代码，在每一次新增敏感接口时都要记得同时校验两条，漏一次就等于没做。</p>
<p>本站没上这套，因为删改动作全部走 <code>/api/*</code> 的 <code>POST</code> + 同源校验，Strict 那层没有额外的收益。</p>
<h2 id="五-none-必须配-secure-否则整条被丢"><a class="h-anchor" href="#五-none-必须配-secure-否则整条被丢">#</a>五、None 必须配 Secure，否则整条被丢</h2>
<p><code>SameSite=None</code> 的意思是「跨站也发」。这个能力太强，规范给它绑了一个前置条件：必须同时有 <code>Secure</code>，也就是只能走 HTTPS。</p>
<p>不满足会怎样：<strong>整条 cookie 不被存储</strong>。不是「存了但不发」，是浏览器在解析 <code>Set-Cookie</code> 那一步就拒绝了。表现是 DevTools 的 Application 面板里根本找不到这条 cookie，Network 里那条响应带 <code>Set-Cookie</code>，但下一跳请求的 <code>Cookie</code> 头是空的。</p>
<p>Chrome 会在这条响应上给一条警告，大意是「这条 Set-Cookie 被拦了，因为它带了 SameSite=None 却没有 Secure，而 SameSite=None 要求 Secure」。看到这句话，不用怀疑别的，先把 <code>Secure</code> 补上。</p>
<p>三种写法的完整形态：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">http</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-http"># 站内会话，默认值即可。不要写 Domain，host-only 更安全
Set-Cookie: sid=eyJ1aWQiOjEyfQ; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=<span class="tok-n">2592000</span>

# 需要跨站嵌入时：None 和 Secure 必须成对，缺一个整条失效
Set-Cookie: sid=eyJ1aWQiOjEyfQ; Path=/; HttpOnly; Secure; SameSite=None; Max-Age=<span class="tok-n">2592000</span>

# 想跨子域共享：加 Domain。加完 de5.net 下所有子域都会收到
Set-Cookie: sid=eyJ1aWQiOjEyfQ; Domain=de5.net; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=<span class="tok-n">2592000</span></code></pre></div>
<p><code>None</code> 的生存空间在收窄。Safari 和 Firefox 默认就拦第三方 cookie，Chrome 的限制分阶段推进、后来改成以用户选择为主，各家节奏不一致，具体以官方公告为准。能确定的是方向：<code>SameSite=None</code> 这一类的第三方 cookie 是第一批被处理的，因为它同时具备「跨站可见」和「长期存在」两个特征，是追踪链路最依赖的形态。</p>
<p>真要跨站嵌入又有正当理由，现在的做法是 CHIPS：<code>SameSite=None; Secure; Partitioned</code>，cookie 按顶层站点分区，每个嵌入方拿到的是独立的一份，跨站追踪就断了。代价是被嵌入方换一个宿主站就换一份状态，适合「嵌在别人页面里的客服窗口」，不适合「全站单点登录」。</p>
<h2 id="六-samesite-挡不住的那一半"><a class="h-anchor" href="#六-samesite-挡不住的那一半">#</a>六、SameSite 挡不住的那一半</h2>
<p>把 Lax 当成 CSRF 的完整答案，会漏掉三块。</p>
<p><strong>第一块：GET 型的写操作。</strong> Lax 只按方法分类，不看接口语义。<code>&lt;a href=&quot;https://exia.de5.net/post/3/delete&quot;&gt;点我看猫&lt;/a&gt;</code> 是一次跨站顶级 GET 导航，带 cookie，服务端如果真在这条路由上删了东西，SameSite 一点没帮上忙。同理 <code>/logout?next=...</code> 这类用 GET 实现的登出，任何第三方页面都能把你踢下线——危害不大，但说明「改状态必须 POST」不是代码风格，是安全前提。</p>
<p><strong>第二块：2 分钟的宽限。</strong> 用户刚在第三方站点完成一次授权，2 分钟内那张跨站 POST 表单会带着你刚写的 cookie 一起提交。这个窗口原本是为了不打断 SSO，代价是跨站 POST 在最关键的 2 分钟里是通的。显式写 <code>SameSite=Lax</code> 能关掉它，这也是第二节说「写出来比不写更严」的实际意义——如果你的站点是 Strict 派，把 Lax 写死反而能消掉这个窗口。</p>
<p><strong>第三块：子域能往主域种 cookie。</strong> <code>img.de5.net</code> 返回一条 <code>Set-Cookie: sid=xxx; Domain=de5.net; Path=/</code>，浏览器会接受——<code>de5.net</code> 是该 host 的后缀，合法。于是 <code>sid</code> 这个名字在 <code>exia.de5.net</code> 上出现了两条作用域不同的 cookie，之后每个请求都会把两条一起放进 <code>Cookie</code> 头。</p>
<p>哪条生效取决于顺序。浏览器按 <code>Path</code> 长度降序排，同长度按创建时间升序；<code>src/utils.js</code> 的 <code>parseCookies</code> 是逐段赋值、后出现的覆盖前面的，所以最终取到的是排在最后那条。<code>Path=/</code> 已经是最短的一档，长度上分不出胜负，剩下的变量就是创建时间——<strong>后写入的那条排在后面，也就是胜出的那条</strong>。注入方只要让自己的写入发生在主站之后，就能赢；它不需要抢第一次，等会话刷新时再种一次就行。这套手法叫 cookie tossing：攻击者不需要攻破主站，只需要控制任意一个子域，或者一个已经废弃、CNAME 还指着的子域。SameSite 在这件事上完全不发音，因为 <code>img.de5.net</code> 和 <code>exia.de5.net</code> 是同站，跨站判断根本没启动。</p>
<p>第三块的解法是 <code>__Host-</code> 前缀：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">http</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-http"># 前缀强制三件事：必须 Secure、必须 Path=/、必须不带 Domain
Set-Cookie: __Host-sid=eyJ1aWQiOjEyfQ; Path=/; Secure; HttpOnly; SameSite=Lax</code></pre></div>
<p>浏览器在看到 <code>__Host-</code> 前缀时会校验这三条，缺一条就拒绝存储，带 <code>Domain=</code> 直接拒。于是 <code>img.de5.net</code> 没办法把 <code>__Host-sid</code> 种到 <code>exia.de5.net</code> 上：带 <code>Domain=de5.net</code> 会被浏览器打回，不带 <code>Domain</code> 只能种给它自己那个主机名，主站收不到。代价是这条 cookie 永远只属于一个主机名，跨子域共享和它互斥。本站目前没用这个前缀，<code>sid</code> 还是裸名，能改但会影响已经发出去的 30 天会话（改了等于所有人重新登录一次），所以先记着。</p>
<p>这三块合起来说明一件事：SameSite 是纵深防御里的一层，不是边界本身。它能挡住「浏览器替你自动附上身份」的大部分场景，挡不住「接口自己用 GET 改状态」和「同站内的越权写入」。</p>
<h2 id="七-和-cors-是两套闸-报错各不相同"><a class="h-anchor" href="#七-和-cors-是两套闸-报错各不相同">#</a>七、和 CORS 是两套闸，报错各不相同</h2>
<p>SameSite 决定<strong>请求发出去时带不带 cookie</strong>，CORS 决定<strong>响应回来之后 JS 能不能读</strong>。两件事发生在不同时刻，报错也完全不同。混在一起排查，最常见的结局是改了一边、另一边还在拦。</p>
<p>带凭证的跨站 <code>fetch</code> 要同时满足三个条件：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 前端：默认值是 same-origin，跨站必须显式写 include</span>
<span class="tok-k">const</span> res = <span class="tok-k">await</span> <span class="tok-f">fetch</span>(<span class="tok-s">&#39;https://api.de5.net/whoami&#39;</span>, {
  method: <span class="tok-s">&#39;GET&#39;</span>,
  credentials: <span class="tok-s">&#39;include&#39;</span>,           <span class="tok-c">// 少了这一行，请求照发，cookie 不带</span>
  headers: { accept: <span class="tok-s">&#39;application/json&#39;</span> },
});
console.<span class="tok-f">log</span>(<span class="tok-k">await</span> res.<span class="tok-f">json</span>());      <span class="tok-c">// 服务端回显这次实际收到的 cookie 名</span></code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">http</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-http"># 服务端：Origin 必须回具体值，不能是 *
Access-Control-Allow-Origin: https:<span class="tok-c">//exia.de5.net</span>
Access-Control-Allow-Credentials: <span class="tok-k">true</span>
Vary: Origin</code></pre></div>
<p>第三个条件藏在细节里：<code>Allow-Origin</code> 不能是 <code>*</code>。星号的含义是「任何源都能读」，而带凭证的响应一旦允许任何源读，等于把会话数据广播出去，所以规范直接禁止这个组合。</p>
<p>预检这一段还有个容易忽略的分工。只有当请求「不是简单请求」时才会先发 <code>OPTIONS</code>——带 <code>content-type: application/json</code> 就属于不是，因为 JSON 不在允许的三个类型里（只有 <code>application/x-www-form-urlencoded</code>、<code>multipart/form-data</code>、<code>text/plain</code>）。预检本身不带 cookie，所以它检验的是「服务端允不允许这个源发这种请求」，凭证校验发生在紧随其后的第二次请求上。</p>
<p>这带来一个缓存陷阱：如果响应里没有 <code>Vary: Origin</code>，CDN 会把「给 A 站看的 <code>Allow-Origin: https://a.example.com</code>」缓存下来，回给 B 站。表现是 CORS 时好时坏，刷新几次又能过。本站有边缘缓存，这条不是假设——凡是按 <code>Origin</code> 变头的响应，<code>Vary</code> 必须写全，否则缓存层会把一个访客的答案发给所有人。</p>
<div class="table-wrap"><table><thead><tr><th>缺哪个条件</th><th>请求带 cookie 了吗</th><th>现象 / 报错</th></tr></thead><tbody><tr><td>前端没写 <code>credentials: &#39;include&#39;</code></td><td>没带</td><td>请求 200，响应正常，但 <code>Set-Cookie</code> 被忽略，JS 无任何报错</td></tr><tr><td><code>Allow-Origin</code> 写成 <code>*</code></td><td>带了</td><td>响应被拦，控制台报 <code>Allow-Origin</code> 在 <code>include</code> 模式下不能是通配符</td></tr><tr><td>有 <code>Allow-Origin</code>，缺 <code>Allow-Credentials: true</code></td><td>带了</td><td>响应被拦，控制台说凭证模式是 <code>include</code>，但该响应头为空</td></tr><tr><td>服务端全对，但 cookie 是 <code>SameSite=Lax</code></td><td><strong>没带</strong></td><td>CORS 全绿、状态 200、服务端认为你没登录</td></tr></tbody></table></div>
<p>最后一行是这一节的重点。前三行的失败都在控制台里有字，第四行<strong>没有任何报错</strong>：CORS 检查的是「这个源能不能读这个响应」，而这条响应本身是合法的、可读的，只是里面的业务逻辑说「未登录」。于是现象变成「接口 200，返回 <code>{&quot;user&quot;:null}</code>」，往前端和往后端互相甩锅。</p>
<p>反过来还有一个更阴的版本：cookie 没带上，CORS 反而更容易通过。因为不带凭证的请求只校验 <code>Allow-Origin</code>，<code>*</code> 也合法。所以「我把 <code>Allow-Origin</code> 改成 <code>*</code> 之后不报错了」不是修好了，是把凭证彻底关了——请求能通，身份没了。</p>
<p>排查顺序建议倒过来：先在 Network 的请求头里确认 <code>Cookie</code> 到底有没有出现，再看响应头。<code>Cookie</code> 空着就往下查 SameSite 和 <code>Domain</code>，<code>Cookie</code> 有值但 JS 读不到才轮到 CORS。方向反了会白改半天。</p>
<h2 id="八-本站真实用的是哪一档"><a class="h-anchor" href="#八-本站真实用的是哪一档">#</a>八、本站真实用的是哪一档</h2>
<p><code>src/utils.js</code> 里那个 <code>setCookie</code> 把属性写死了：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">function</span> <span class="tok-f">setCookie</span>(name, value, opts = {}) {
  <span class="tok-k">const</span> parts = [<span class="tok-s">`${name}=${encodeURIComponent(value)}`</span>, <span class="tok-s">&#39;Path=/&#39;</span>, <span class="tok-s">&#39;HttpOnly&#39;</span>, <span class="tok-s">&#39;SameSite=Lax&#39;</span>];
  <span class="tok-k">if</span> (opts.maxAge !== <span class="tok-k">undefined</span>) parts.<span class="tok-f">push</span>(<span class="tok-s">`Max-Age=${opts.maxAge}`</span>);
  <span class="tok-k">if</span> (opts.secure !== <span class="tok-k">false</span>) parts.<span class="tok-f">push</span>(<span class="tok-s">&#39;Secure&#39;</span>);
  <span class="tok-k">return</span> parts.<span class="tok-f">join</span>(<span class="tok-s">&#39;; &#39;</span>);
}</code></pre></div>
<p><code>SameSite=Lax</code> 是硬编码的，<code>Secure</code> 默认开。<code>src/auth.js</code> 第 237 行用它写会话：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">headers.<span class="tok-f">append</span>(<span class="tok-s">&#39;set-cookie&#39;</span>, <span class="tok-f">setCookie</span>(COOKIE, token, { maxAge: <span class="tok-n">60</span> * <span class="tok-n">60</span> * <span class="tok-n">24</span> * <span class="tok-n">30</span> }));</code></pre></div>
<p><code>COOKIE</code> 是 <code>sid</code>，有效期 30 天，<code>Path=/</code>，<code>HttpOnly</code>，<code>Secure</code>，<code>SameSite=Lax</code>，<strong>没有 <code>Domain</code></strong>。最后这一点意味着它是 host-only 的，只回给 <code>exia.de5.net</code>，任何子域都拿不到。</p>
<p>选 Lax 的理由不是「默认值省事」，是 OAuth 回调走不通 Strict。登录流程是这样的：<code>/login</code> 写一条 <code>oauth_state</code>，302 到 GitHub；用户在 GitHub 授权完，GitHub 302 回 <code>https://exia.de5.net/auth/callback?code=...&amp;state=...</code>。这一跳是<strong>跨站的顶级 GET 导航</strong>。</p>
<ul><li>Lax：带上 <code>oauth_state</code>，<code>state</code> 对得上，换 token，写 <code>sid</code>。</li><li>Strict：不带 <code>oauth_state</code>，<code>state</code> 为空，校验失败，用户 100% 看到「登录状态已失效」。</li></ul>
<p>这是 Strict 在本站唯一但致命的坏处。同一段逻辑在 <code>src/auth.js</code> 的 131、132 行写了两条 cookie，<code>oauth_state</code> 和 <code>oauth_next</code>，都是 <code>SameSite=Lax; Max-Age=600; Secure</code>，600 秒跟 code 的寿命对齐。回调成功后 238、239 行立刻把它们置空。</p>
<p>顺带说一条跟 SameSite 无关、但同一个坑位的东西：<code>src/cache.js</code> 的 <code>edgePut</code> 在写入缓存副本前有一行</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js">headers.<span class="tok-k">delete</span>(<span class="tok-s">&#39;set-cookie&#39;</span>);</code></pre></div>
<p>这行必须有。边缘缓存是给所有匿名访客复用的，如果某个响应带着 <code>Set-Cookie: sid=...</code> 被存进去，下一个访客就会收到别人的会话。SameSite 管的是「这条 cookie 该发给谁」，缓存管的是「这条响应该给谁看」，两个边界都得守。</p>
<p>评论区的 <code>cmt_did</code> 也是同一条路：<code>src/api.js</code> 第 807 行用 <code>setCookie</code> 写设备 id，同样落成 <code>SameSite=Lax</code>。现在没有任何跨站嵌入场景，这样写没问题。如果哪天把评论区做成可嵌入的 iframe 给别人的站用，<code>cmt_did</code> 在 Lax 下永远不会发出去，防重复评论会直接失效——那时候要改成 <code>None; Secure; Partitioned</code>，同时接受「每个宿主站一份独立 id」的后果。</p>
<h2 id="九-几个容易判错的边界"><a class="h-anchor" href="#九-几个容易判错的边界">#</a>九、几个容易判错的边界</h2>
<p><strong>IP 地址没有 eTLD+1。</strong> 访问 <code>http://1.2.3.4</code> 时，site 就是这个 IP 本身（不含端口）。所以 <code>1.2.3.4:8080</code> 与 <code>1.2.3.4:80</code> 同 site，<code>1.2.3.4</code> 与 <code>5.6.7.8</code> 跨站。用 IP 做本地联调时，SameSite 的判断和用域名完全不是一回事。</p>
<p><strong>公共后缀列表决定 eTLD+1，不是「最后两段」。</strong> <code>a.github.io</code> 与 <code>b.github.io</code> 看起来同域，实际上 <code>github.io</code> 在公共后缀列表里，两者的 eTLD+1 分别是 <code>a.github.io</code> 和 <code>b.github.io</code>，属于<strong>不同 site</strong>。同理 <code>example.co.uk</code> 的 eTLD+1 是 <code>example.co.uk</code>，不是 <code>co.uk</code>。这条决定了「把测试环境放在别人的二级域下」时，cookie 一定不共享。</p>
<p><strong><code>localhost</code> 与 <code>127.0.0.1</code> 是两个 site。</strong> 两个都没有可注册域名，各按自身 host 算。想在本机做跨站实验，这是最省事的一对：<code>localhost:3000</code> 与 <code>127.0.0.1:3001</code> 天然跨站，不用改 hosts。</p>
<p><strong>同站不同端口不触发 SameSite。</strong> <code>localhost:3000</code> 与 <code>localhost:3001</code> 同 site（端口不属于 site 的组成部分），但 CORS 会拦——<code>origin</code> 含端口。这个组合刚好把两套闸拆开看：SameSite 沉默，CORS 报错。</p>
<p><strong><code>Path</code> 不是安全边界。</strong> <code>Path=/admin</code> 只约束「浏览器往哪些路径发」，不阻止同源的其他路径通过 <code>document.cookie</code> 读到它（<code>HttpOnly</code> 才阻止）。把它当权限用，等于没设防。</p>
<h2 id="十-一条清单"><a class="h-anchor" href="#十-一条清单">#</a>十、一条清单</h2>
<p>下次遇到「cookie 该带没带」，按这个顺序排：</p>
<ol><li>先确认是不是跨站。比 eTLD+1，不要比 host。同站不同子域的问题跟 SameSite 无关，去查 <code>Domain</code> 属性和 host-only。</li><li>看那条 cookie 的 <code>SameSite</code> 到底是 <code>Lax</code>、<code>Strict</code>、<code>None</code> 还是真·没写。没写和写了 Lax 在 2 分钟宽限上行为不同。</li><li>判断请求形态：顶级导航还是子资源，GET 还是 POST。Lax 只认「顶级导航 + 安全方法」。</li><li><code>None</code> 的必须回头看有没有 <code>Secure</code>。没有就是整条不存在，不是不发。</li><li>最后才看 CORS。<code>Cookie</code> 头空着的时候，CORS 配得再对也没用。</li></ol>
<h2 id="怎么自己验一遍"><a class="h-anchor" href="#怎么自己验一遍">#</a>怎么自己验一遍</h2>
<p>先说清楚工具的能力边界：<code>curl</code> 能看服务端发了什么，看不到浏览器会怎么筛。<code>curl</code> 不是浏览器，没有 SameSite 策略，你给它 <code>-b</code> 它就发，不管是不是跨站。</p>
<p>第一步，看服务端到底写了哪些属性：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 只看响应头。登录入口会 302 到 GitHub，所以跟一次跳转没必要，看第一跳就够了</span>
<span class="tok-k">curl</span> -sI https:<span class="tok-c">//exia.de5.net/login | grep -i &#39;^set-cookie&#39;</span></code></pre></div>
<p>按 <code>src/auth.js</code> 第 131、132 行的写法，这两条响应头应该是这样（值截断了）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">set-cookie: oauth_state=3f2a...; Path=/; HttpOnly; SameSite=Lax; Max-Age=600; Secure
set-cookie: oauth_next=%2Fp%2Fsamesite-behavior; Path=/; HttpOnly; SameSite=Lax; Max-Age=600; Secure</code></pre></div>
<p>两条都在，属性齐全。这一步能确认的只有「服务端没写错」，跨站会不会被拦，要到浏览器里看。</p>
<p>再发一次，把来源伪装成外站：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 带上外站的 Origin 和 Referer，响应和上面一模一样</span>
<span class="tok-k">curl</span> -sI https:<span class="tok-c">//exia.de5.net/login \</span>
  -H <span class="tok-s">&#39;Origin: https://example.org&#39;</span> \
  -H <span class="tok-s">&#39;Referer: https://example.org/post&#39;</span> | <span class="tok-k">grep</span> -i <span class="tok-s">&#39;^set-cookie&#39;</span></code></pre></div>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">set-cookie: oauth_state=3f2a...; Path=/; HttpOnly; SameSite=Lax; Max-Age=600; Secure</code></pre></div>
<p>同一条 <code>Set-Cookie</code>，一个字都没变。服务端不看 <code>Origin</code>，只负责把属性写出来；存不存、什么时候带，由浏览器收到响应之后自己算。所以在 <code>curl</code> 里永远复现不出「跨站 cookie 不发送」——这也是为什么这类问题必须开浏览器。<code>curl -b &#39;sid=abc&#39;</code> 手动塞进去的 cookie，它一样照发，不管你把 <code>Referer</code> 写成什么。</p>
<p>第二步，在真实浏览器里看存储。打开 DevTools → Application → 左侧 Storage → Cookies → 选中 <code>https://exia.de5.net</code>。表格里有一列 <code>SameSite</code>，值只会是 <code>Lax</code>、<code>Strict</code>、<code>None</code> 或空白。空白表示这条 cookie 在落盘时没有该属性，浏览器会按 Lax 解释——但别指望它替你补上，服务端该写的还是要写。</p>
<p>同一张表里再看三列：<code>Domain</code> 为空表示 host-only（只发主站），<code>HttpOnly</code> 打勾表示 JS 读不到，<code>Secure</code> 打勾表示只走 HTTPS。这三列加 <code>SameSite</code> 一列，cookie 的发送条件就全了。</p>
<p>第三步，看请求实际带了什么。Network → 选一条请求 → Headers → Request Headers 里的 <code>Cookie</code>。有值就是带了，没这一行就是没带。想看被 SameSite 挡掉的那几条，在 Network 的请求详情里切到 Cookies 子面板，被拦的会单独标出来；Application → Cookies 面板上有个 <code>Show filtered out request cookies</code> 的开关，打开后能看到「存在但没发」的 cookie，这一栏最有用——它把「没有这条 cookie」和「有这条但被拦了」分开了，而这两种情况的修法完全不同。</p>
<p>要在控制台里一次打印「到底带了哪几条」，得让服务端回显，因为 <code>HttpOnly</code> 的那条 JS 永远读不到：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 页面控制台里跑：对比「服务端收到什么」和「JS 看得见什么」</span>
<span class="tok-k">const</span> probe = <span class="tok-k">async</span> (url) =&gt; {
  <span class="tok-k">const</span> r = <span class="tok-k">await</span> <span class="tok-f">fetch</span>(url, { credentials: <span class="tok-s">&#39;include&#39;</span> });   <span class="tok-c">// 跨站时 include 才有意义</span>
  <span class="tok-k">const</span> j = <span class="tok-k">await</span> r.<span class="tok-f">json</span>();                                  <span class="tok-c">// 服务端回显 cookie 名数组</span>
  <span class="tok-k">const</span> js = document.cookie.<span class="tok-f">split</span>(<span class="tok-s">&#39;;&#39;</span>)
    .<span class="tok-f">map</span>((s) =&gt; s.<span class="tok-f">trim</span>().<span class="tok-f">split</span>(<span class="tok-s">&#39;=&#39;</span>)[<span class="tok-n">0</span>]).<span class="tok-f">filter</span>(Boolean);
  console.<span class="tok-f">log</span>(url);
  console.<span class="tok-f">log</span>(<span class="tok-s">&#39;  服务端收到:&#39;</span>, j.names, <span class="tok-s">`共 ${j.count} 条`</span>);
  console.<span class="tok-f">log</span>(<span class="tok-s">&#39;  JS 可见  :&#39;</span>, js);
};

<span class="tok-k">await</span> <span class="tok-f">probe</span>(<span class="tok-s">&#39;/api/whoami&#39;</span>);                       <span class="tok-c">// 同站：两条都应该在</span>
<span class="tok-k">await</span> <span class="tok-f">probe</span>(<span class="tok-s">&#39;https://api.example.net/whoami&#39;</span>);    <span class="tok-c">// 不同 site：Lax 那条不该出现</span></code></pre></div>
<p>服务端那一侧只要能回显 <code>request.headers.get(&#39;cookie&#39;)</code> 里出现的名字就够了，不需要解析值：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// Worker 侧：把这次请求实际收到的 cookie 名回显出来</span>
<span class="tok-k">export</span> <span class="tok-k">default</span> {
  <span class="tok-k">async</span> <span class="tok-f">fetch</span>(req) {
    <span class="tok-k">const</span> raw = req.headers.<span class="tok-k">get</span>(<span class="tok-s">&#39;cookie&#39;</span>) || <span class="tok-s">&#39;&#39;</span>;
    <span class="tok-k">const</span> names = raw.<span class="tok-f">split</span>(<span class="tok-s">&#39;;&#39;</span>).<span class="tok-f">map</span>((s) =&gt; s.<span class="tok-f">trim</span>().<span class="tok-f">split</span>(<span class="tok-s">&#39;=&#39;</span>)[<span class="tok-n">0</span>]).<span class="tok-f">filter</span>(Boolean);
    <span class="tok-k">const</span> origin = req.headers.<span class="tok-k">get</span>(<span class="tok-s">&#39;origin&#39;</span>) || <span class="tok-s">&#39;&#39;</span>;
    <span class="tok-k">return</span> <span class="tok-k">new</span> <span class="tok-f">Response</span>(JSON.<span class="tok-f">stringify</span>({ names, count: names.length }), {
      headers: {
        <span class="tok-s">&#39;content-type&#39;</span>: <span class="tok-s">&#39;application/json&#39;</span>,
        <span class="tok-c">// 带凭证时只能回具体 Origin，* 会被浏览器拒掉，所以把请求里的 Origin 原样回写</span>
        <span class="tok-s">&#39;access-control-allow-origin&#39;</span>: origin,
        <span class="tok-s">&#39;access-control-allow-credentials&#39;</span>: <span class="tok-s">&#39;true&#39;</span>,
        vary: <span class="tok-s">&#39;Origin&#39;</span>,
      },
    });
  },
};</code></pre></div>
<p>两行输出的差值就是 <code>HttpOnly</code> 的条目；两个 URL 的差值就是 SameSite 拦掉的部分。同站那次如果 <code>服务端收到</code> 是空的，问题一定不在 SameSite，去查 <code>Path</code> 和 <code>Domain</code>——这两条在 set 的时候就决定了 cookie 会不会被送到这个路径和这个主机。</p>
<p>第四步，做一次对照。本机起两个服务：<code>http://localhost:3000</code> 写 cookie 并渲染一个页面，页面里 <code>fetch(&#39;http://127.0.0.1:3001/echo&#39;, { credentials: &#39;include&#39; })</code>；<code>127.0.0.1:3001</code> 把收到的 <code>Cookie</code> 头原样回显。按 site 的定义，<code>localhost</code> 与 <code>127.0.0.1</code> 是两个 site，这次请求算跨站，Lax 下 cookie 不会出现，回显是空的。把目标换成 <code>http://localhost:3001/echo</code>，同 site 不同 origin，cookie 会出现——如果两边都监听在同一台机器上、代码完全一样，唯一的变量就是 host。</p>
<p>这一步我只在纸面上推过，没在三个独立注册域名上跑过完整对照。按规范和浏览器实现应当如此，结论到推断为止；要拿真数，得有两个真实域名和一份证书，本机这对只能验机制、验不了「公共后缀列表」那一层。</p>
<p>SameSite 的坑几乎都不在三种取值本身，在它前面那一步：<strong>这条请求到底算不算跨站</strong>。这一步判错，后面三种取值推得再细都是白推。</p>
<p>相关：系列上一篇是<a href="/p/jwt-exp-verify">《JWT 的 exp 到底在哪一层被校验》</a>，讲凭证本身；这一篇讲凭证怎么被浏览器带出去。SameSite 决定「带不带」，跨域读取走的是另一套闸，而带 cookie 的跨域请求还要过 CORS 那三个条件——<a href="/p/comment-anti-spam">《评论区防滥用》</a>里那段表单提交的鉴权就是两套闸同时生效的例子。预检那一步的成本单独写了一篇：<a href="/p/cors-preflight-cost">《CORS 预检不是每个请求都发》</a>把四种间隔下 OPTIONS 的实测次数都列了出来。</p>', updated_at = '2026-12-02 12:38:24' WHERE slug = 'samesite-behavior';
SELECT slug, instr(html_content, '/p/cors-preflight-cost') AS link_at, length(html_content) AS len, updated_at FROM posts WHERE slug = 'samesite-behavior';

