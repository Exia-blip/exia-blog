-- 补内链（pillar 入链 + pillar 自身补 4 链），由 scripts/patch-crosslinks-1209.mjs 生成（2026-12-09 13:15:40）

UPDATE posts SET content = '11-09 那天部署完，我抓到的第一条 `Server-Timing` 是 `cfWorker;dur=549`，同一个版本另一个页面是 `752`。今天同一个栏目页 `/cat/tools`，同样的探针，`84` 到 `96`。

数字没造假，但标题这句话是**不严谨**的。549 和 96 之间隔着两个变量：一个是冷启动转热，一个才是代码改动。把这俩混在一起说"我只改了一件事就把 549 变成 96"，属于拿两个不同实验的结果互相背书。

所以这篇分两半：先把尺子校准，把 549 拆成"冷启动"和"排队"两块钱；再讲那件唯一改对的事——它省下的正好是 96ms，而不是 450ms。

先说结论：

| 阶段 | /cat/tools 的 Worker 执行时间 | 这块是谁的钱 |
|---|---|---|
| 11-09 部署后第一发（冷 isolate + 串行查询） | 549ms | 冷启动 ~370 + 排队 ~96 + 渲染十几毫秒 |
| 同版本，预热之后（串行查询） | 180ms | 全是排队 |
| 改动之后（并发查询） | 84ms | 1 次往返 + 5ms CPU |

真正可以靠写代码省掉的是中间那 96ms。冷启动那块，改代码省不掉。

## 一、先校准尺子：`cfWorker` 是好尺子，但不是一直有

`Server-Timing: cfWorker;dur=549` 这个头不是我们写的，是 Cloudflare 加的，意思是"这一发请求在 Worker 里待了 549 毫秒"。它最接近"渲染耗时"这个概念，所以当时我拿它做记录。

问题是它现在在线上抓不到了：

```bash
curl -s -o /dev/null -D - "https://exia.de5.net/cat/tools?x=$RANDOM" | grep -i server-timing
# 没有输出
```

今天同一台 Worker、同一个 URL，这个头不见了。可能是平台侧策略变了，也可能是压缩/缓存路径上被吃掉了。不管原因是什么，结论是：**别把一次性的观察当成长期监控**。你三个月后想复现，得有个不依赖平台施舍的尺子。

这篇里所有数字都用另外两种尺子量，都能自己跑：

**尺子 A：TTFB 减静态资源地板。** TTFB 里混着网络往返，直接比会掺水。先量一个静态文件的 TTFB（它由边缘直接吐，不含 Worker 逻辑），这一段就是"网络+边缘"的地板，减掉之后剩下的才是 Worker 的时间。

```bash
# 地板：静态资源，边缘直接返回
curl -s -o /dev/null -w "%{time_starttransfer}\n" "https://exia.de5.net/style.css?f=$RANDOM"
# 待测页面，带随机参数强制绕过缓存
curl -s -o /dev/null -w "%{time_starttransfer}\n" "https://exia.de5.net/cat/tools?x=$RANDOM"
```

**尺子 B：`wrangler tail` 的 `wallTime` / `cpuTime`。** 这是 Worker 自己报的账，比任何外部探针都准，而且能把"耗时"和"算力"分开：

```bash
npx wrangler tail --format json
# 每个事件里带 wallTime（墙钟）和 cpuTime（CPU 毫秒）
```

第一次看到这两个数并排出现时，我盯着看了一会儿：

```
/cat/tools   wallTime 84   cpuTime 5
```

一个页面渲染花了 84 毫秒，其中 CPU 只占 5 毫秒。**94% 的时间在等。** 等什么？等数据库。

这不是 Workers 的问题，是任何"请求-响应"式数据库都有的账：你的代码没事干，它只是在等对面把结果送回来。

## 二、一页 HTML 到底要几次数据库往返

在改成并发之前，`/cat/tools` 这一页在 `injectTheme` 里的取数是这样的（这是改动前的代码，我后来把它原样部署成一个独立 Worker 来做对照，见第四节）：

```js
// 改动前：一个 await 接一个 await
const s = await getSite(env);
body = fillSeo(body, s, url);
// ...
const { body: listed, list } = await renderList(env, body, url); // 里面还有三次
body = await renderCats(env, listed);                            // 里面还有两次
```

拆开数一下往返次数：

| 顺序 | 查询 | 干什么 |
|---|---|---|
| 1 | `getSite()` | 读 `settings` 表拿站名、主题、头像 |
| 2 | `SELECT COUNT(*)` | 算这个栏目一共几篇（分页要用） |
| 3 | 主查询 `SELECT p.*, ...` | 取当页 10 篇 |
| 4 | `attachTags()` | 把这 10 篇的标签一次性捞回来 |
| 5 | `catCounts()` | 四个栏目各几篇 |

五次往返，一次接一次。假设单程 30ms，这一页光"等"就是 150ms 起步。

而 `renderCats()` 里还有第六次（标签云），只有 `/categories` 页才走。首页更惨，多了 `pickPosts()` 那一次，五次。

关键在于：**这五次之间没有任何依赖。** count 不需要 post 列表，标签不需要栏目计数，站点设置更不需要等任何东西。它们只是被写在了五个连续的 `await` 后面，于是排队了。

## 三、改法：把"互不依赖"变成"同时发出"

改动就一处，`injectTheme` 的取数部分：

```js
/* 这一页要的三份数据互不依赖：站点设置、文章列表、栏目/标签计数。
   以前是一个 await 接一个，线上冷启动 cfWorker 跑到 500ms+ 大部分耗在这串行上。
   现在先全部发出去，最慢的那条决定总时长。 */
const siteP = getSite(env);
const catsP = body.includes(''<!--CATS-->'') ? catCounts(env) : Promise.resolve(new Map());
const tagsP = body.includes(''<!--TAGS-->'') ? tagsData(env.DB).catch(() => []) : Promise.resolve(null);
// 列表只依赖模板和 URL，不依赖站点设置，所以这里就能先发车
const listP = listQuery(env, url);

const [s, counts, tags] = await Promise.all([siteP, catsP, tagsP]);
```

注意这里是"先拿到 Promise，再在需要的地方 await"，不是 `await Promise.all([...])` 一把梭。区别在于：`s` 要用来拼 `<head>`，`listP` 的结果要等模板替换完才用得上。先把请求发出去，等真需要数据时再 await，中间那段拼字符串的时间就被利用起来了。

`listPosts` 内部还有一层同样的排队：

```js
/* COUNT 和主查询互不依赖，一起发出去。
   以前是先 await COUNT 再 await 列表，冷启动时两个往返叠加，
   等于把 D1 的延迟翻了一倍。 */
const [{ results }, totalRow] = await Promise.all([
  db.prepare(`SELECT p.*, ${AUTHOR_COLS}, ${TAG_AGG}, ... LIMIT ? OFFSET ?`).bind(...args, size, offset).all(),
  db.prepare(`SELECT COUNT(*) AS c FROM posts p WHERE ${whereSql}`).bind(...args).first(),
]);
```

### 这里踩了一个不那么显然的坑

第一版我是直接把 `renderList` 整个塞进 `Promise.all` 的，结果页面渲染出来"上半部分正常，列表区一片空白"。原因不是查询失败，而是**顺序**：

`injectTheme` 是一串字符串替换：先换 `<!--THEME-->`、再换 `site-header`、再换 `<!--LIST-->`。如果 `renderList` 在替换还没发生的时候就把 `body` 复制走，它拿到的是一份半成品，返回时又把前面已经替换好的内容整个盖回去。

所以改成了两半：

- `listQuery(env, url)`：只查数据库，不碰 HTML，所以能和别人一起并发；
- `applyList(body, res)`：纯字符串替换，必须等前面的替换全部做完再跑。

**并发改造的真实难点不是 `Promise.all` 怎么写，是"哪一段是纯取数、哪一段必须按顺序"。** 把有副作用的字符串处理也塞进去，就会出现"能跑但内容是旧的"这种最难查的 bug。

### 标签那一次不是并发，是"少一次"

标签原本是第二次往返：先查 10 篇文章，再用 `post_id IN (?,?,...)` 捞标签。这次直接内联进主查询：

```js
/* 标签用相关子查询一次带出，替代「先查 posts 再 attachTags」的第二次往返。
   char(31) 是 US（unit separator），标签名里不可能出现，拿来当分隔符比逗号安全 —— 标签本身允许逗号。 */
const TAG_AGG = `(SELECT GROUP_CONCAT(t.name, char(31)) FROM post_tags pt JOIN tags t ON t.id = pt.tag_id WHERE pt.post_id = p.id) AS tag_str`;
const splitTagStr = (s) => (s ? String(s).split(''\u001f'').filter(Boolean) : []);
```

这一条和 `Promise.all` 是两种不同性质的动作，很容易混为一谈：

- `Promise.all`：往返次数不变，但把等待叠在一起了，省的是**时间**；
- 内联子查询：往返次数少了一次，省的是**次数**（顺带也省时间）。

真到了瓶颈，省次数比省时间更值钱——因为次数有天花板。这一点第六节会说。

### 并发不是免费的：每条都要能自己兜住

`Promise.all` 有个特性：任何一条 reject，整体立刻 reject。首页五条查询里只要有一条 SQL 挂了，整个页面 500。所以每条都单独兜：

```js
const tagsP = body.includes(''<!--TAGS-->'') ? tagsData(env.DB).catch(() => []) : Promise.resolve(null);
```

`catCounts` 里有 `try/catch` 返回空 Map，`listQuery` 里有 `try/catch` 返回 `data: null`（然后渲染骨架），`getSite` 里有 `try/catch` 回退到环境变量。**并发写法把"一个查询失败"从"一个区块空白"升级成了"整页白屏"**，兜底必须补在这之前。

## 四、A/B 怎么做的：把旧代码部署成另一个 Worker

只对比"改之前记得的数字"和"改之后现在的数字"是没有说服力的——中间还隔着 3 天、一次 CF 侧变更、几十次部署。

所以做了个真对照：

1. `git worktree add /tmp/blog-old 8e29df2`，检出并发改造的**父提交**；
2. 复制一份 `wrangler.jsonc`，只把 `name` 改成 `exia-blog-perf-old`，去掉 `triggers`（别让两个 Worker 都去跑友链巡检）；
3. `wrangler deploy -c wrangler.perfold.jsonc` —— 独立 Worker，绑同一个 D1、同一份静态资源，**线上流量一点不受影响**；
4. 两个终端同时 `wrangler tail --format json`，然后**交替**发请求：先打旧版一次，再打新版一次，循环 10 轮。

交替发是为了抵消时间漂移（CF 边缘的负载、我这条线路的抖动，都会随时间变）。10 轮下来取中位数：

| 页面 | 串行（旧） | 并发（新） | 差 |
|---|---|---|---|
| `/cat/tools` | 180ms | **84ms** | −96 |
| `/tag/cloudflare` | 207ms | **148ms** | −59 |
| `/archive` | 175ms | 170ms | −5 |
| `/p/comment-anti-spam` | 115ms | 117ms | ±0 |

同一轮里 CPU 时间是：旧版 5、5、6、7ms，新版 5、6、7、9ms。**两版一样。**

这就是这次改动最干净的一句总结：

> 并发没有让任何一行代码变快，CPU 一毫秒都没省。省下来的 96ms，是三次往返的等待被叠到了一起。

TTFB 那边（21 次采样取中位数，减去静态地板）也对得上：

| 页面 | 串行 | 并发 | 差 |
|---|---|---|---|
| 首页 | 200ms（272 − 72） | 80ms（149 − 69） | −120 |
| `/cat/tools` | 168ms（240 − 72） | 66ms（135 − 69） | −102 |
| `/archive` | 189ms | 157ms | −32 |
| 文章页 | 128ms | 111ms | −17 |

首页省得最多（120ms），因为它原本有五次往返要排：站点设置、COUNT、主查询、标签、精选位。

## 五、为什么省下的不是"SQL 时间"

这里有个反直觉的点，值得单独说：**并发查询并不会让 D1 查得更快。**

D1 的文档写得很直白：

> Each individual D1 database is inherently single-threaded, and processes queries one at a time.

单个库是单线程的，查询是一条一条处理的。你并发发五条过去，它们还是排队执行，只是队伍在**对面**排，不在你这边排。

那省下来的 96ms 是什么？是**每条查询的固定开销**——建请求、走网络、序列化结果、回来。这部分是纯等待，跟数据库在不在忙没关系。

所以可以反推单次往返的成本：96ms ÷ 3 次 ≈ **32ms**。再用一个只发一次往返的接口验证：

```bash
curl -s -o /dev/null -w "%{time_starttransfer}\n" "https://exia.de5.net/api/posts?page=1&size=1&z=$RANDOM"
```

`/api/posts` 里是两条并发查询（列表 + COUNT）+ 一点点 JSON 序列化：

```
/api/posts   wallTime 51   cpuTime 2
```

51ms 里 CPU 占 2ms，剩下 49ms 就是"一次往返 + 出结果"。和反推的 32ms 一个量级（这个接口结果集更小、但含 TLS 之后的额外开销），对得上。

**推论：并发数不是越多越好。** D1 每个 Worker 调用最多同时开 6 条连接，超过就排到下一批。把 20 条查询塞进 `Promise.all`，第 7 条开始照样等，只是你看不见。真要压次数，该用的是 `db.batch()`——多条语句一次请求，把"每次请求的固定开销"付一遍。

我们这个站点的量级（一页 5 次往返、16 篇文章）还犯不上上 batch，但知道这条线在哪，比"能并发就并发"有用。

## 六、两个页面纹丝不动，这才是最有信息量的部分

看第四节的表：`/archive` 只省了 5ms，文章页 ±0。

不是并发没用，是**这两个页面压根不在那个 `Promise.all` 里**。那次提交只动了列表页那条链（`renderList` / `renderCats`），归档页和文章页的取数代码一行没改，自然一动不动。

文章页当时的顺序是这样：

```js
const post = await env.DB.prepare(`SELECT p.*, ... WHERE p.slug = ?`).bind(slug).first();      // D1 第 1 次
const tpl = await assetText(env, request, ''/post'');                                            // 模板走 ASSETS，不是 D1
const [{ results: tagRows }, { results: cmtRows }] = await Promise.all([...]);                  // D1 第 2 次，标签与评论已经并发
if (post.series) { /* 系列目录 */ }                                                            // 这篇没有系列归属，不发起
const site = await getSite(env);                                                                // 30 秒进程内缓存，多数请求不落库
```

**我一开始把这段数成了"四次数据库往返"，这是错的。** 数 `await` 不等于数往返：`series` 只有文章属于某个系列时才发，`getSite()` 有 30 秒进程内缓存。对一篇没有系列归属的文章，真实往返是 **2 次**——正文一次，标签与评论一次。

所以 115ms 不是四次排队，是：2 次 D1 往返（按 32ms/次算约 64ms）+ 一次模板读取 + 渲染与响应。

那空间在哪？在**依赖深度**。第 2 次往返之所以不能跟第 1 次合并，是因为要先拿到 `post.id` 才能去查 `post_tags` 和 `comments`。

把关联条件从 id 换成 slug，这几条查询就不再互相等待：

```js
const [post, tagRes, cmtRes, seriesRes, site, tpl] = await Promise.all([
  env.DB.prepare(`... FROM posts p LEFT JOIN users u ON u.id = p.author_id WHERE p.slug = ?`).bind(slug).first(),
  env.DB.prepare(`... JOIN posts p ON p.id = pt.post_id WHERE p.slug = ?`).bind(slug).all(),
  env.DB.prepare(`... JOIN posts p ON p.id = c.post_id WHERE p.slug = ?`).bind(slug).all(),
  env.DB.prepare(`... WHERE series = (SELECT series FROM posts WHERE slug = ?)`).bind(slug).all(),
  getSite(env),
  assetText(env, request, ''/post''),
]);
```

同一 URL、同样绕开缓存、各取中位：**127ms → 86ms**（p10 79、p90 89）。

这里有个能复用的判断：**并发的单位不是"查询"，是"依赖链"**。同样是这四条 SQL，只把绑定参数的来源从 `post.id` 换成 `slug`，串行就变并行，代码行数几乎没变。

归档页更值得说。它只有两次往返，但照样 170ms，因为第一次查询本身重：

```js
// src/api.js
`SELECT p.*, ${AUTHOR_COLS}, (SELECT COUNT(*) FROM comments c WHERE c.post_id = p.id) AS comment_count
 FROM posts p ${AUTHOR_JOIN} WHERE ... LIMIT 2000`
```

`p.*` 把正文一起查出来了。这个站当时 14 篇公开文章，正文合计 **79KB**（最长一篇 12KB）。归档页要渲染的只是 14 个标题，却把 79KB 正文全搬了一遍，然后 `attachTags()` 再补一次往返。

改成只取需要的列，阅读时长用 SQL 现算（口径必须和 `readingTime()` 一致，否则归档显示 26 分钟、文章页显示 24 分钟）：

```sql
SELECT p.id, p.slug, p.title, p.summary, p.cover, p.category, p.published_at, p.created_at,
       length(replace(replace(replace(replace(COALESCE(p.content,''''), char(32), ''''), char(10), ''''), char(13), ''''), char(9), '''')) AS content_len
FROM posts p ...
```

实测 **175ms → 159ms**。省得不算多，因为它本来就只有两次往返，减掉的是一次查询里的传输量而不是一次排队。

两条结论：

1. **并发的收益 = 被并发的次数 × 单次往返成本。** 没有 await 可叠的页面，改多少 `Promise.all` 都是 0。
2. **单条慢查询不会因为并发变快。** 归档页 170ms 里能靠并发省的只有一次，剩下的大头是搬了 79KB 不该搬的数据，只能改 SQL。

上面这两处都是后来真做了才有的数字。写第六节初稿时我按"数 await"预估过一个"115ms → 约 70ms"，实际做出来是 86ms——**预估方向对，幅度偏乐观**，因为省掉的那次往返只有 32ms 上下，剩下的是渲染和响应，那部分动不了。

## 七、另一半：`s-maxage` 和 `s-maxage` 之外的那个参数

标题说"改了一件事"，其实同一个提交里还动了一组缓存参数。它和并发是两个完全不同的杠杆，得分开说：

```js
// src/cache.js
- export const EDGE_TTL = 60;
- export const EDGE_SWR = 600;
+ export const EDGE_TTL = 300;
+ export const EDGE_SWR = 86400;
```

**`s-maxage` 拦的是"多久回源一次"。** 60 秒意味着同一个 URL 每分钟最多渲染一次；300 秒意味着每五分钟一次。五个访客在五分钟内打开同一篇文章：改前渲染 5 次，改后 1 次。这不是"变快了"，是"根本没渲染"。

这也是为什么它比并发更便宜：并发把 180 降到 84，缓存把 84 降到 **4**。实测命中路径：

```
/cat/tools   wallTime 4   cpuTime 0
```

Worker 还是跑了（`caches.default` 的命中在 Worker 内部，不是 CF 边缘层），但只花了 4 毫秒——查缓存、返回、结束。CPU 0 毫秒。

**`stale-while-revalidate` 拦的是"过期那一刻的访客"。** 这两个参数经常被当成一回事，其实分工完全不同：

| 参数 | 管什么 | 过期之后 |
|---|---|---|
| `s-maxage=300` | 300 秒内直接用缓存，不回源 | 300 秒一到，缓存"过期" |
| `stale-while-revalidate=86400` | 过期后**一天内**仍然先把旧副本给访客，同时在后台刷新 | 一天之后，才轮到访客真的等一次渲染 |

原来的 `600` 意味着：一个页面只要超过 10 分钟没人访问，下一个访客就得结结实实等一次渲染（84–180ms）。而这个站的实际情况是——大部分文章一天也没几个访客。**`600` 等于对绝大多数页面从来没生效过。** 换成 `86400` 之后，哪怕这篇文昨天被读过、今天第一个访客来，拿到的也是旧副本（几毫秒），刷新在后台进行。

所以这两个数改的方向不一样：`s-maxage` 决定"省多少次渲染"，`swr` 决定"省不省掉过期那一刻的那一次等待"。

### 顺手发现的一处不一致

我们的边缘缓存其实是两层：CF 自己的 HTTP 缓存，和 Worker 里的 `caches.default`。两层的口径没对齐：

```js
export async function edgePut(url, res, ttl) {
  const headers = new Headers(res.headers);
  headers.set(''cache-control'', `public, s-maxage=${ttl}`);   // 这里把 swr 写丢了
  ...
}
```

存进 Worker 缓存的副本只有 `s-maxage`，没有 `stale-while-revalidate`。所以严格说：**`swr=86400` 只对 CF 边缘那一层生效，Worker 内的那层仍是硬 TTL，300 秒一到必须等一次渲染。**

实际影响不大（Worker 那层命中只要 4ms，回源一次也就 84ms），但两套口径不一致这件事本身是个隐患：以后调参数时，你以为改了一处，其实只改了一半。

还有一个实测出来的观察：这套 HTML 现在**只有首页会在 CF 边缘出 `CF-Cache-Status: HIT`**，`/cat/*`、`/p/*`、`/archive` 全是 `DYNAMIC`（没有这个头）。也就是说，实际在兜底的几乎全是 Worker 内那层 `caches.default`。因为这个观察，上面那处不一致就不是"影响不大"了，而是**主力那一层没有 SWR**。

改法是把两个参数都从同一组常量里传，写副本时跟出给浏览器的响应头对齐：

```js
export async function edgePut(url, res, ttl = EDGE_TTL, swr = EDGE_SWR) {
  const headers = new Headers(res.headers);
  headers.set(''cache-control'', `public, s-maxage=${ttl}, stale-while-revalidate=${swr}`);
  ...
}

export const pageCacheControl = () =>
  `public, max-age=0, s-maxage=${EDGE_TTL}, stale-while-revalidate=${EDGE_SWR}`;
```

现在改 `EDGE_TTL` 一处，两层一起变。以前是改了一处、另一处悄悄留着旧值——这类问题不会报错，只会让你在半年后排查"为什么偶尔有一次慢请求"。

这里只对齐了两层。还有更外面的一层：浏览器拿到的 `max-age=0` 到底能不能生效，取决于 zone 上那个会把 HTML 压成 4 小时的 Browser Cache TTL。四层合起来的判断顺序和检查表，整理在[《三层缓存怎么排，才不会被 Cloudflare 改写成 4 小时》](/p/three-layer-cache)。

### 一个不要碰的参数

```js
/* 注意：别加 no-transform。
   实测它会连带关掉 Cloudflare 的 Brotli —— 首页 HTML 从 8KB 涨回 25KB，
   为了挡一个 20KB 的 RUM 脚本反而多传 17KB，这笔账是亏的。 */
```

缓存头和压缩是连着的。`no-transform` 看着无害（"别改我的内容"），实际会把边缘压缩一起关掉。这类参数只能实测，看文档看不出来。

## 八、验收：三条命令，别只看一个数

改性能最容易犯的错是"改完觉得快了"。给三个可复现的检查，顺序是从外到内：

```bash
# 1) 缓存有没有生效：命中时应该是 4ms 级别，且 cache-control 里有 s-maxage=300
curl -s -o /dev/null -D - "https://exia.de5.net/cat/tools" | grep -iE "cache-control|cf-cache-status"

# 2) 未命中的真实渲染成本：TTFB 减静态地板
curl -s -o /dev/null -w "page %{time_starttransfer}\n" "https://exia.de5.net/cat/tools?x=$RANDOM"
curl -s -o /dev/null -w "floor %{time_starttransfer}\n" "https://exia.de5.net/style.css?f=$RANDOM"

# 3) 内部账：wallTime 与 cpuTime 的比值
npx wrangler tail --format json
```

第 3 条最有价值。`wallTime` 高、`cpuTime` 低，说明你在等 I/O，去查往返次数；两个都高，才是代码本身重（渲染、正则、序列化）。**分不清这两件事，就会去优化错的地方**——比如给一个 CPU 只花 5ms 的页面做"减少字符串拼接"。

## 九、回头看，这次改动到底改对了什么

把数字按因果拆开：

| 从 | 到 | 原因 | 能不能靠代码复制 |
|---|---|---|---|
| 549ms | 180ms | 冷 isolate 转热（部署后第一发：建连接、站点设置缓存为空、预编译语句还没热） | 不能。这是平台行为，只能靠"别在冷启动时判断性能" |
| 180ms | 84ms | 五次串行往返 → 一次 | 能。数 `await` 的个数就行 |
| 84ms | 4ms | 缓存命中 | 能，但代价是内容更新的延迟（我们用主动清缓存补上） |

那次提交真正教会我的不是 `Promise.all` 的写法——那个谁都会——而是**怎么判断一页该有几次往返**：

1. 把这页要的数据列出来；
2. 画依赖箭头：谁的结果是谁的输入；
3. 没有箭头指向它的，全部并发；
4. 有箭头指向它的，串行，且放在越后面越好；
5. 能从 SQL 里一次带出来的，别发第二次（`GROUP_CONCAT` 那一条）。

按这个流程数，一页 HTML 的往返次数应该等于**依赖链的深度**，不是查询的条数。`/cat/tools` 的依赖深度是 1，理想值就是 1 次——现在做到了。文章页理论上也是 1（正文取到之后其余全部无关），但当时被「必须先有 id」卡成了 2；把绑定参数换成 slug 之后才真的落到 1 次，86ms。

这个流程有个前提：**只数真正会执行的往返**。`await` 摆在代码里不代表这次请求会走它——它可能在 `if` 里，可能被进程内缓存挡住。我最初数错就是因为没区分这两件事。

至于标题里那个 549 → 96：数字是真的，但它跨了两个实验。写成"我只改了一件事"会让人以为并发能省 450ms，然后照着做一遍发现只省了 90ms，最后得出"网上文章都是假的"的结论。

**一页 CPU 只花 5ms、却要 180ms 才吐出来，问题一定不在你的代码里，在你等的那几次网络里。** 先把 `await` 的个数数清楚，再谈优化。

同一年在断言上也遇到一次「两个实验混成一个结论」：原文清单被别人再去重、扫描器少算 31 条规则，两个消费者都还绿。判据不能挂在自己要检验的那步转换的产物上——那次逐层注入的记录写在[接口说成功，业务其实没通](/p/success-but-not-through)。

这篇只讲一条线（一次渲染的往返）。整站从域名到上线的六段骨架，按顺序挂在[《Cloudflare Workers 建站全流程》](/p/workers-blog-pillar)那一页，这里是它的第五段。
', html_content = '<p>11-09 那天部署完，我抓到的第一条 <code>Server-Timing</code> 是 <code>cfWorker;dur=549</code>，同一个版本另一个页面是 <code>752</code>。今天同一个栏目页 <code>/cat/tools</code>，同样的探针，<code>84</code> 到 <code>96</code>。</p>
<p>数字没造假，但标题这句话是<strong>不严谨</strong>的。549 和 96 之间隔着两个变量：一个是冷启动转热，一个才是代码改动。把这俩混在一起说&quot;我只改了一件事就把 549 变成 96&quot;，属于拿两个不同实验的结果互相背书。</p>
<p>所以这篇分两半：先把尺子校准，把 549 拆成&quot;冷启动&quot;和&quot;排队&quot;两块钱；再讲那件唯一改对的事——它省下的正好是 96ms，而不是 450ms。</p>
<p>先说结论：</p>
<div class="table-wrap"><table><thead><tr><th>阶段</th><th>/cat/tools 的 Worker 执行时间</th><th>这块是谁的钱</th></tr></thead><tbody><tr><td>11-09 部署后第一发（冷 isolate + 串行查询）</td><td>549ms</td><td>冷启动 ~370 + 排队 ~96 + 渲染十几毫秒</td></tr><tr><td>同版本，预热之后（串行查询）</td><td>180ms</td><td>全是排队</td></tr><tr><td>改动之后（并发查询）</td><td>84ms</td><td>1 次往返 + 5ms CPU</td></tr></tbody></table></div>
<p>真正可以靠写代码省掉的是中间那 96ms。冷启动那块，改代码省不掉。</p>
<h2 id="一-先校准尺子-cfworker-是好尺子-但不是一直有"><a class="h-anchor" href="#一-先校准尺子-cfworker-是好尺子-但不是一直有">#</a>一、先校准尺子：<code>cfWorker</code> 是好尺子，但不是一直有</h2>
<p><code>Server-Timing: cfWorker;dur=549</code> 这个头不是我们写的，是 Cloudflare 加的，意思是&quot;这一发请求在 Worker 里待了 549 毫秒&quot;。它最接近&quot;渲染耗时&quot;这个概念，所以当时我拿它做记录。</p>
<p>问题是它现在在线上抓不到了：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s -o /dev/null -D - <span class="tok-s">&quot;https://exia.de5.net/cat/tools?x=$RANDOM&quot;</span> | <span class="tok-k">grep</span> -i server-timing
<span class="tok-c"># 没有输出</span></code></pre></div>
<p>今天同一台 Worker、同一个 URL，这个头不见了。可能是平台侧策略变了，也可能是压缩/缓存路径上被吃掉了。不管原因是什么，结论是：<strong>别把一次性的观察当成长期监控</strong>。你三个月后想复现，得有个不依赖平台施舍的尺子。</p>
<p>这篇里所有数字都用另外两种尺子量，都能自己跑：</p>
<p><strong>尺子 A：TTFB 减静态资源地板。</strong> TTFB 里混着网络往返，直接比会掺水。先量一个静态文件的 TTFB（它由边缘直接吐，不含 Worker 逻辑），这一段就是&quot;网络+边缘&quot;的地板，减掉之后剩下的才是 Worker 的时间。</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 地板：静态资源，边缘直接返回</span>
<span class="tok-k">curl</span> -s -o /dev/null -w <span class="tok-s">&quot;%{time_starttransfer}\n&quot;</span> <span class="tok-s">&quot;https://exia.de5.net/style.css?f=$RANDOM&quot;</span>
<span class="tok-c"># 待测页面，带随机参数强制绕过缓存</span>
<span class="tok-k">curl</span> -s -o /dev/null -w <span class="tok-s">&quot;%{time_starttransfer}\n&quot;</span> <span class="tok-s">&quot;https://exia.de5.net/cat/tools?x=$RANDOM&quot;</span></code></pre></div>
<p><strong>尺子 B：<code>wrangler tail</code> 的 <code>wallTime</code> / <code>cpuTime</code>。</strong> 这是 Worker 自己报的账，比任何外部探针都准，而且能把&quot;耗时&quot;和&quot;算力&quot;分开：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash">npx wrangler tail --format json
<span class="tok-c"># 每个事件里带 wallTime（墙钟）和 cpuTime（CPU 毫秒）</span></code></pre></div>
<p>第一次看到这两个数并排出现时，我盯着看了一会儿：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">/cat/tools   wallTime 84   cpuTime 5</code></pre></div>
<p>一个页面渲染花了 84 毫秒，其中 CPU 只占 5 毫秒。<strong>94% 的时间在等。</strong> 等什么？等数据库。</p>
<p>这不是 Workers 的问题，是任何&quot;请求-响应&quot;式数据库都有的账：你的代码没事干，它只是在等对面把结果送回来。</p>
<h2 id="二-一页-html-到底要几次数据库往返"><a class="h-anchor" href="#二-一页-html-到底要几次数据库往返">#</a>二、一页 HTML 到底要几次数据库往返</h2>
<p>在改成并发之前，<code>/cat/tools</code> 这一页在 <code>injectTheme</code> 里的取数是这样的（这是改动前的代码，我后来把它原样部署成一个独立 Worker 来做对照，见第四节）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 改动前：一个 await 接一个 await</span>
<span class="tok-k">const</span> s = <span class="tok-k">await</span> <span class="tok-f">getSite</span>(env);
body = <span class="tok-f">fillSeo</span>(body, s, url);
<span class="tok-c">// ...</span>
<span class="tok-k">const</span> { body: listed, list } = <span class="tok-k">await</span> <span class="tok-f">renderList</span>(env, body, url); <span class="tok-c">// 里面还有三次</span>
body = <span class="tok-k">await</span> <span class="tok-f">renderCats</span>(env, listed);                            <span class="tok-c">// 里面还有两次</span></code></pre></div>
<p>拆开数一下往返次数：</p>
<div class="table-wrap"><table><thead><tr><th>顺序</th><th>查询</th><th>干什么</th></tr></thead><tbody><tr><td>1</td><td><code>getSite()</code></td><td>读 <code>settings</code> 表拿站名、主题、头像</td></tr><tr><td>2</td><td><code>SELECT COUNT(*)</code></td><td>算这个栏目一共几篇（分页要用）</td></tr><tr><td>3</td><td>主查询 <code>SELECT p.*, ...</code></td><td>取当页 10 篇</td></tr><tr><td>4</td><td><code>attachTags()</code></td><td>把这 10 篇的标签一次性捞回来</td></tr><tr><td>5</td><td><code>catCounts()</code></td><td>四个栏目各几篇</td></tr></tbody></table></div>
<p>五次往返，一次接一次。假设单程 30ms，这一页光&quot;等&quot;就是 150ms 起步。</p>
<p>而 <code>renderCats()</code> 里还有第六次（标签云），只有 <code>/categories</code> 页才走。首页更惨，多了 <code>pickPosts()</code> 那一次，五次。</p>
<p>关键在于：<strong>这五次之间没有任何依赖。</strong> count 不需要 post 列表，标签不需要栏目计数，站点设置更不需要等任何东西。它们只是被写在了五个连续的 <code>await</code> 后面，于是排队了。</p>
<h2 id="三-改法-把-互不依赖-变成-同时发出"><a class="h-anchor" href="#三-改法-把-互不依赖-变成-同时发出">#</a>三、改法：把&quot;互不依赖&quot;变成&quot;同时发出&quot;</h2>
<p>改动就一处，<code>injectTheme</code> 的取数部分：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* 这一页要的三份数据互不依赖：站点设置、文章列表、栏目/标签计数。
   以前是一个 await 接一个，线上冷启动 cfWorker 跑到 500ms+ 大部分耗在这串行上。
   现在先全部发出去，最慢的那条决定总时长。 */</span>
<span class="tok-k">const</span> siteP = <span class="tok-f">getSite</span>(env);
<span class="tok-k">const</span> catsP = body.<span class="tok-f">includes</span>(<span class="tok-s">&#39;&lt;!--CATS--&gt;&#39;</span>) ? <span class="tok-f">catCounts</span>(env) : Promise.<span class="tok-f">resolve</span>(<span class="tok-k">new</span> <span class="tok-f">Map</span>());
<span class="tok-k">const</span> tagsP = body.<span class="tok-f">includes</span>(<span class="tok-s">&#39;&lt;!--TAGS--&gt;&#39;</span>) ? <span class="tok-f">tagsData</span>(env.DB).<span class="tok-k">catch</span>(() =&gt; []) : Promise.<span class="tok-f">resolve</span>(<span class="tok-k">null</span>);
<span class="tok-c">// 列表只依赖模板和 URL，不依赖站点设置，所以这里就能先发车</span>
<span class="tok-k">const</span> listP = <span class="tok-f">listQuery</span>(env, url);

<span class="tok-k">const</span> [s, counts, tags] = <span class="tok-k">await</span> Promise.<span class="tok-f">all</span>([siteP, catsP, tagsP]);</code></pre></div>
<p>注意这里是&quot;先拿到 Promise，再在需要的地方 await&quot;，不是 <code>await Promise.all([...])</code> 一把梭。区别在于：<code>s</code> 要用来拼 <code>&lt;head&gt;</code>，<code>listP</code> 的结果要等模板替换完才用得上。先把请求发出去，等真需要数据时再 await，中间那段拼字符串的时间就被利用起来了。</p>
<p><code>listPosts</code> 内部还有一层同样的排队：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* COUNT 和主查询互不依赖，一起发出去。
   以前是先 await COUNT 再 await 列表，冷启动时两个往返叠加，
   等于把 D1 的延迟翻了一倍。 */</span>
<span class="tok-k">const</span> [{ results }, totalRow] = <span class="tok-k">await</span> Promise.<span class="tok-f">all</span>([
  db.<span class="tok-f">prepare</span>(<span class="tok-s">`SELECT p.*, ${AUTHOR_COLS}, ${TAG_AGG}, ... LIMIT ? OFFSET ?`</span>).<span class="tok-f">bind</span>(...args, size, offset).<span class="tok-f">all</span>(),
  db.<span class="tok-f">prepare</span>(<span class="tok-s">`SELECT COUNT(*) AS c FROM posts p WHERE ${whereSql}`</span>).<span class="tok-f">bind</span>(...args).<span class="tok-f">first</span>(),
]);</code></pre></div>
<h3 id="这里踩了一个不那么显然的坑"><a class="h-anchor" href="#这里踩了一个不那么显然的坑">#</a>这里踩了一个不那么显然的坑</h3>
<p>第一版我是直接把 <code>renderList</code> 整个塞进 <code>Promise.all</code> 的，结果页面渲染出来&quot;上半部分正常，列表区一片空白&quot;。原因不是查询失败，而是<strong>顺序</strong>：</p>
<p><code>injectTheme</code> 是一串字符串替换：先换 <code>&lt;!--THEME--&gt;</code>、再换 <code>site-header</code>、再换 <code>&lt;!--LIST--&gt;</code>。如果 <code>renderList</code> 在替换还没发生的时候就把 <code>body</code> 复制走，它拿到的是一份半成品，返回时又把前面已经替换好的内容整个盖回去。</p>
<p>所以改成了两半：</p>
<ul><li><code>listQuery(env, url)</code>：只查数据库，不碰 HTML，所以能和别人一起并发；</li><li><code>applyList(body, res)</code>：纯字符串替换，必须等前面的替换全部做完再跑。</li></ul>
<p><strong>并发改造的真实难点不是 <code>Promise.all</code> 怎么写，是&quot;哪一段是纯取数、哪一段必须按顺序&quot;。</strong> 把有副作用的字符串处理也塞进去，就会出现&quot;能跑但内容是旧的&quot;这种最难查的 bug。</p>
<h3 id="标签那一次不是并发-是-少一次"><a class="h-anchor" href="#标签那一次不是并发-是-少一次">#</a>标签那一次不是并发，是&quot;少一次&quot;</h3>
<p>标签原本是第二次往返：先查 10 篇文章，再用 <code>post_id IN (?,?,...)</code> 捞标签。这次直接内联进主查询：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* 标签用相关子查询一次带出，替代「先查 posts 再 attachTags」的第二次往返。
   char(31) 是 US（unit separator），标签名里不可能出现，拿来当分隔符比逗号安全 —— 标签本身允许逗号。 */</span>
<span class="tok-k">const</span> TAG_AGG = <span class="tok-s">`(SELECT GROUP_CONCAT(t.name, char(31)) FROM post_tags pt JOIN tags t ON t.id = pt.tag_id WHERE pt.post_id = p.id) AS tag_str`</span>;
<span class="tok-k">const</span> splitTagStr = (s) =&gt; (s ? <span class="tok-f">String</span>(s).<span class="tok-f">split</span>(<span class="tok-s">&#39;\u001f&#39;</span>).<span class="tok-f">filter</span>(Boolean) : []);</code></pre></div>
<p>这一条和 <code>Promise.all</code> 是两种不同性质的动作，很容易混为一谈：</p>
<ul><li><code>Promise.all</code>：往返次数不变，但把等待叠在一起了，省的是<strong>时间</strong>；</li><li>内联子查询：往返次数少了一次，省的是<strong>次数</strong>（顺带也省时间）。</li></ul>
<p>真到了瓶颈，省次数比省时间更值钱——因为次数有天花板。这一点第六节会说。</p>
<h3 id="并发不是免费的-每条都要能自己兜住"><a class="h-anchor" href="#并发不是免费的-每条都要能自己兜住">#</a>并发不是免费的：每条都要能自己兜住</h3>
<p><code>Promise.all</code> 有个特性：任何一条 reject，整体立刻 reject。首页五条查询里只要有一条 SQL 挂了，整个页面 500。所以每条都单独兜：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> tagsP = body.<span class="tok-f">includes</span>(<span class="tok-s">&#39;&lt;!--TAGS--&gt;&#39;</span>) ? <span class="tok-f">tagsData</span>(env.DB).<span class="tok-k">catch</span>(() =&gt; []) : Promise.<span class="tok-f">resolve</span>(<span class="tok-k">null</span>);</code></pre></div>
<p><code>catCounts</code> 里有 <code>try/catch</code> 返回空 Map，<code>listQuery</code> 里有 <code>try/catch</code> 返回 <code>data: null</code>（然后渲染骨架），<code>getSite</code> 里有 <code>try/catch</code> 回退到环境变量。<strong>并发写法把&quot;一个查询失败&quot;从&quot;一个区块空白&quot;升级成了&quot;整页白屏&quot;</strong>，兜底必须补在这之前。</p>
<h2 id="四-a-b-怎么做的-把旧代码部署成另一个-worker"><a class="h-anchor" href="#四-a-b-怎么做的-把旧代码部署成另一个-worker">#</a>四、A/B 怎么做的：把旧代码部署成另一个 Worker</h2>
<p>只对比&quot;改之前记得的数字&quot;和&quot;改之后现在的数字&quot;是没有说服力的——中间还隔着 3 天、一次 CF 侧变更、几十次部署。</p>
<p>所以做了个真对照：</p>
<ol><li><code>git worktree add /tmp/blog-old 8e29df2</code>，检出并发改造的<strong>父提交</strong>；</li><li>复制一份 <code>wrangler.jsonc</code>，只把 <code>name</code> 改成 <code>exia-blog-perf-old</code>，去掉 <code>triggers</code>（别让两个 Worker 都去跑友链巡检）；</li><li><code>wrangler deploy -c wrangler.perfold.jsonc</code> —— 独立 Worker，绑同一个 D1、同一份静态资源，<strong>线上流量一点不受影响</strong>；</li><li>两个终端同时 <code>wrangler tail --format json</code>，然后<strong>交替</strong>发请求：先打旧版一次，再打新版一次，循环 10 轮。</li></ol>
<p>交替发是为了抵消时间漂移（CF 边缘的负载、我这条线路的抖动，都会随时间变）。10 轮下来取中位数：</p>
<div class="table-wrap"><table><thead><tr><th>页面</th><th>串行（旧）</th><th>并发（新）</th><th>差</th></tr></thead><tbody><tr><td><code>/cat/tools</code></td><td>180ms</td><td><strong>84ms</strong></td><td>−96</td></tr><tr><td><code>/tag/cloudflare</code></td><td>207ms</td><td><strong>148ms</strong></td><td>−59</td></tr><tr><td><code>/archive</code></td><td>175ms</td><td>170ms</td><td>−5</td></tr><tr><td><code>/p/comment-anti-spam</code></td><td>115ms</td><td>117ms</td><td>±0</td></tr></tbody></table></div>
<p>同一轮里 CPU 时间是：旧版 5、5、6、7ms，新版 5、6、7、9ms。<strong>两版一样。</strong></p>
<p>这就是这次改动最干净的一句总结：</p>
<blockquote><p>并发没有让任何一行代码变快，CPU 一毫秒都没省。省下来的 96ms，是三次往返的等待被叠到了一起。</p></blockquote>
<p>TTFB 那边（21 次采样取中位数，减去静态地板）也对得上：</p>
<div class="table-wrap"><table><thead><tr><th>页面</th><th>串行</th><th>并发</th><th>差</th></tr></thead><tbody><tr><td>首页</td><td>200ms（272 − 72）</td><td>80ms（149 − 69）</td><td>−120</td></tr><tr><td><code>/cat/tools</code></td><td>168ms（240 − 72）</td><td>66ms（135 − 69）</td><td>−102</td></tr><tr><td><code>/archive</code></td><td>189ms</td><td>157ms</td><td>−32</td></tr><tr><td>文章页</td><td>128ms</td><td>111ms</td><td>−17</td></tr></tbody></table></div>
<p>首页省得最多（120ms），因为它原本有五次往返要排：站点设置、COUNT、主查询、标签、精选位。</p>
<h2 id="五-为什么省下的不是-sql-时间"><a class="h-anchor" href="#五-为什么省下的不是-sql-时间">#</a>五、为什么省下的不是&quot;SQL 时间&quot;</h2>
<p>这里有个反直觉的点，值得单独说：<strong>并发查询并不会让 D1 查得更快。</strong></p>
<p>D1 的文档写得很直白：</p>
<blockquote><p>Each individual D1 database is inherently single-threaded, and processes queries one at a time.</p></blockquote>
<p>单个库是单线程的，查询是一条一条处理的。你并发发五条过去，它们还是排队执行，只是队伍在<strong>对面</strong>排，不在你这边排。</p>
<p>那省下来的 96ms 是什么？是<strong>每条查询的固定开销</strong>——建请求、走网络、序列化结果、回来。这部分是纯等待，跟数据库在不在忙没关系。</p>
<p>所以可以反推单次往返的成本：96ms ÷ 3 次 ≈ <strong>32ms</strong>。再用一个只发一次往返的接口验证：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-k">curl</span> -s -o /dev/null -w <span class="tok-s">&quot;%{time_starttransfer}\n&quot;</span> <span class="tok-s">&quot;https://exia.de5.net/api/posts?page=1&amp;size=1&amp;z=$RANDOM&quot;</span></code></pre></div>
<p><code>/api/posts</code> 里是两条并发查询（列表 + COUNT）+ 一点点 JSON 序列化：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">/api/posts   wallTime 51   cpuTime 2</code></pre></div>
<p>51ms 里 CPU 占 2ms，剩下 49ms 就是&quot;一次往返 + 出结果&quot;。和反推的 32ms 一个量级（这个接口结果集更小、但含 TLS 之后的额外开销），对得上。</p>
<p><strong>推论：并发数不是越多越好。</strong> D1 每个 Worker 调用最多同时开 6 条连接，超过就排到下一批。把 20 条查询塞进 <code>Promise.all</code>，第 7 条开始照样等，只是你看不见。真要压次数，该用的是 <code>db.batch()</code>——多条语句一次请求，把&quot;每次请求的固定开销&quot;付一遍。</p>
<p>我们这个站点的量级（一页 5 次往返、16 篇文章）还犯不上上 batch，但知道这条线在哪，比&quot;能并发就并发&quot;有用。</p>
<h2 id="六-两个页面纹丝不动-这才是最有信息量的部分"><a class="h-anchor" href="#六-两个页面纹丝不动-这才是最有信息量的部分">#</a>六、两个页面纹丝不动，这才是最有信息量的部分</h2>
<p>看第四节的表：<code>/archive</code> 只省了 5ms，文章页 ±0。</p>
<p>不是并发没用，是<strong>这两个页面压根不在那个 <code>Promise.all</code> 里</strong>。那次提交只动了列表页那条链（<code>renderList</code> / <code>renderCats</code>），归档页和文章页的取数代码一行没改，自然一动不动。</p>
<p>文章页当时的顺序是这样：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> post = <span class="tok-k">await</span> env.DB.<span class="tok-f">prepare</span>(<span class="tok-s">`SELECT p.*, ... WHERE p.slug = ?`</span>).<span class="tok-f">bind</span>(slug).<span class="tok-f">first</span>();      <span class="tok-c">// D1 第 1 次</span>
<span class="tok-k">const</span> tpl = <span class="tok-k">await</span> <span class="tok-f">assetText</span>(env, request, <span class="tok-s">&#39;/post&#39;</span>);                                            <span class="tok-c">// 模板走 ASSETS，不是 D1</span>
<span class="tok-k">const</span> [{ results: tagRows }, { results: cmtRows }] = <span class="tok-k">await</span> Promise.<span class="tok-f">all</span>([...]);                  <span class="tok-c">// D1 第 2 次，标签与评论已经并发</span>
<span class="tok-k">if</span> (post.series) { <span class="tok-c">/* 系列目录 */</span> }                                                            <span class="tok-c">// 这篇没有系列归属，不发起</span>
<span class="tok-k">const</span> site = <span class="tok-k">await</span> <span class="tok-f">getSite</span>(env);                                                                <span class="tok-c">// 30 秒进程内缓存，多数请求不落库</span></code></pre></div>
<p><strong>我一开始把这段数成了&quot;四次数据库往返&quot;，这是错的。</strong> 数 <code>await</code> 不等于数往返：<code>series</code> 只有文章属于某个系列时才发，<code>getSite()</code> 有 30 秒进程内缓存。对一篇没有系列归属的文章，真实往返是 <strong>2 次</strong>——正文一次，标签与评论一次。</p>
<p>所以 115ms 不是四次排队，是：2 次 D1 往返（按 32ms/次算约 64ms）+ 一次模板读取 + 渲染与响应。</p>
<p>那空间在哪？在<strong>依赖深度</strong>。第 2 次往返之所以不能跟第 1 次合并，是因为要先拿到 <code>post.id</code> 才能去查 <code>post_tags</code> 和 <code>comments</code>。</p>
<p>把关联条件从 id 换成 slug，这几条查询就不再互相等待：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">const</span> [post, tagRes, cmtRes, seriesRes, site, tpl] = <span class="tok-k">await</span> Promise.<span class="tok-f">all</span>([
  env.DB.<span class="tok-f">prepare</span>(<span class="tok-s">`... FROM posts p LEFT JOIN users u ON u.id = p.author_id WHERE p.slug = ?`</span>).<span class="tok-f">bind</span>(slug).<span class="tok-f">first</span>(),
  env.DB.<span class="tok-f">prepare</span>(<span class="tok-s">`... JOIN posts p ON p.id = pt.post_id WHERE p.slug = ?`</span>).<span class="tok-f">bind</span>(slug).<span class="tok-f">all</span>(),
  env.DB.<span class="tok-f">prepare</span>(<span class="tok-s">`... JOIN posts p ON p.id = c.post_id WHERE p.slug = ?`</span>).<span class="tok-f">bind</span>(slug).<span class="tok-f">all</span>(),
  env.DB.<span class="tok-f">prepare</span>(<span class="tok-s">`... WHERE series = (SELECT series FROM posts WHERE slug = ?)`</span>).<span class="tok-f">bind</span>(slug).<span class="tok-f">all</span>(),
  <span class="tok-f">getSite</span>(env),
  <span class="tok-f">assetText</span>(env, request, <span class="tok-s">&#39;/post&#39;</span>),
]);</code></pre></div>
<p>同一 URL、同样绕开缓存、各取中位：<strong>127ms → 86ms</strong>（p10 79、p90 89）。</p>
<p>这里有个能复用的判断：<strong>并发的单位不是&quot;查询&quot;，是&quot;依赖链&quot;</strong>。同样是这四条 SQL，只把绑定参数的来源从 <code>post.id</code> 换成 <code>slug</code>，串行就变并行，代码行数几乎没变。</p>
<p>归档页更值得说。它只有两次往返，但照样 170ms，因为第一次查询本身重：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/api.js</span>
<span class="tok-s">`SELECT p.*, ${AUTHOR_COLS}, (SELECT COUNT(*) FROM comments c WHERE c.post_id = p.id) AS comment_count
 FROM posts p ${AUTHOR_JOIN} WHERE ... LIMIT 2000`</span></code></pre></div>
<p><code>p.*</code> 把正文一起查出来了。这个站当时 14 篇公开文章，正文合计 <strong>79KB</strong>（最长一篇 12KB）。归档页要渲染的只是 14 个标题，却把 79KB 正文全搬了一遍，然后 <code>attachTags()</code> 再补一次往返。</p>
<p>改成只取需要的列，阅读时长用 SQL 现算（口径必须和 <code>readingTime()</code> 一致，否则归档显示 26 分钟、文章页显示 24 分钟）：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">sql</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-sql">SELECT p.id, p.slug, p.title, p.summary, p.cover, p.category, p.published_at, p.created_at,
       <span class="tok-f">length</span>(<span class="tok-f">replace</span>(<span class="tok-f">replace</span>(<span class="tok-f">replace</span>(<span class="tok-f">replace</span>(<span class="tok-f">COALESCE</span>(p.content,<span class="tok-s">&#39;&#39;</span>), <span class="tok-f">char</span>(<span class="tok-n">32</span>), <span class="tok-s">&#39;&#39;</span>), <span class="tok-f">char</span>(<span class="tok-n">10</span>), <span class="tok-s">&#39;&#39;</span>), <span class="tok-f">char</span>(<span class="tok-n">13</span>), <span class="tok-s">&#39;&#39;</span>), <span class="tok-f">char</span>(<span class="tok-n">9</span>), <span class="tok-s">&#39;&#39;</span>)) AS content_len
FROM posts p ...</code></pre></div>
<p>实测 <strong>175ms → 159ms</strong>。省得不算多，因为它本来就只有两次往返，减掉的是一次查询里的传输量而不是一次排队。</p>
<p>两条结论：</p>
<ol><li><strong>并发的收益 = 被并发的次数 × 单次往返成本。</strong> 没有 await 可叠的页面，改多少 <code>Promise.all</code> 都是 0。</li><li><strong>单条慢查询不会因为并发变快。</strong> 归档页 170ms 里能靠并发省的只有一次，剩下的大头是搬了 79KB 不该搬的数据，只能改 SQL。</li></ol>
<p>上面这两处都是后来真做了才有的数字。写第六节初稿时我按&quot;数 await&quot;预估过一个&quot;115ms → 约 70ms&quot;，实际做出来是 86ms——<strong>预估方向对，幅度偏乐观</strong>，因为省掉的那次往返只有 32ms 上下，剩下的是渲染和响应，那部分动不了。</p>
<h2 id="七-另一半-s-maxage-和-s-maxage-之外的那个参数"><a class="h-anchor" href="#七-另一半-s-maxage-和-s-maxage-之外的那个参数">#</a>七、另一半：<code>s-maxage</code> 和 <code>s-maxage</code> 之外的那个参数</h2>
<p>标题说&quot;改了一件事&quot;，其实同一个提交里还动了一组缓存参数。它和并发是两个完全不同的杠杆，得分开说：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// src/cache.js</span>
- <span class="tok-k">export</span> <span class="tok-k">const</span> EDGE_TTL = <span class="tok-n">60</span>;
- <span class="tok-k">export</span> <span class="tok-k">const</span> EDGE_SWR = <span class="tok-n">600</span>;
+ <span class="tok-k">export</span> <span class="tok-k">const</span> EDGE_TTL = <span class="tok-n">300</span>;
+ <span class="tok-k">export</span> <span class="tok-k">const</span> EDGE_SWR = <span class="tok-n">86400</span>;</code></pre></div>
<p><strong><code>s-maxage</code> 拦的是&quot;多久回源一次&quot;。</strong> 60 秒意味着同一个 URL 每分钟最多渲染一次；300 秒意味着每五分钟一次。五个访客在五分钟内打开同一篇文章：改前渲染 5 次，改后 1 次。这不是&quot;变快了&quot;，是&quot;根本没渲染&quot;。</p>
<p>这也是为什么它比并发更便宜：并发把 180 降到 84，缓存把 84 降到 <strong>4</strong>。实测命中路径：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">text</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-text">/cat/tools   wallTime 4   cpuTime 0</code></pre></div>
<p>Worker 还是跑了（<code>caches.default</code> 的命中在 Worker 内部，不是 CF 边缘层），但只花了 4 毫秒——查缓存、返回、结束。CPU 0 毫秒。</p>
<p><strong><code>stale-while-revalidate</code> 拦的是&quot;过期那一刻的访客&quot;。</strong> 这两个参数经常被当成一回事，其实分工完全不同：</p>
<div class="table-wrap"><table><thead><tr><th>参数</th><th>管什么</th><th>过期之后</th></tr></thead><tbody><tr><td><code>s-maxage=300</code></td><td>300 秒内直接用缓存，不回源</td><td>300 秒一到，缓存&quot;过期&quot;</td></tr><tr><td><code>stale-while-revalidate=86400</code></td><td>过期后<strong>一天内</strong>仍然先把旧副本给访客，同时在后台刷新</td><td>一天之后，才轮到访客真的等一次渲染</td></tr></tbody></table></div>
<p>原来的 <code>600</code> 意味着：一个页面只要超过 10 分钟没人访问，下一个访客就得结结实实等一次渲染（84–180ms）。而这个站的实际情况是——大部分文章一天也没几个访客。<strong><code>600</code> 等于对绝大多数页面从来没生效过。</strong> 换成 <code>86400</code> 之后，哪怕这篇文昨天被读过、今天第一个访客来，拿到的也是旧副本（几毫秒），刷新在后台进行。</p>
<p>所以这两个数改的方向不一样：<code>s-maxage</code> 决定&quot;省多少次渲染&quot;，<code>swr</code> 决定&quot;省不省掉过期那一刻的那一次等待&quot;。</p>
<h3 id="顺手发现的一处不一致"><a class="h-anchor" href="#顺手发现的一处不一致">#</a>顺手发现的一处不一致</h3>
<p>我们的边缘缓存其实是两层：CF 自己的 HTTP 缓存，和 Worker 里的 <code>caches.default</code>。两层的口径没对齐：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">edgePut</span>(url, res, ttl) {
  <span class="tok-k">const</span> headers = <span class="tok-k">new</span> <span class="tok-f">Headers</span>(res.headers);
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;cache-control&#39;</span>, <span class="tok-s">`public, s-maxage=${ttl}`</span>);   <span class="tok-c">// 这里把 swr 写丢了</span>
  ...
}</code></pre></div>
<p>存进 Worker 缓存的副本只有 <code>s-maxage</code>，没有 <code>stale-while-revalidate</code>。所以严格说：<strong><code>swr=86400</code> 只对 CF 边缘那一层生效，Worker 内的那层仍是硬 TTL，300 秒一到必须等一次渲染。</strong></p>
<p>实际影响不大（Worker 那层命中只要 4ms，回源一次也就 84ms），但两套口径不一致这件事本身是个隐患：以后调参数时，你以为改了一处，其实只改了一半。</p>
<p>还有一个实测出来的观察：这套 HTML 现在<strong>只有首页会在 CF 边缘出 <code>CF-Cache-Status: HIT</code></strong>，<code>/cat/*</code>、<code>/p/*</code>、<code>/archive</code> 全是 <code>DYNAMIC</code>（没有这个头）。也就是说，实际在兜底的几乎全是 Worker 内那层 <code>caches.default</code>。因为这个观察，上面那处不一致就不是&quot;影响不大&quot;了，而是<strong>主力那一层没有 SWR</strong>。</p>
<p>改法是把两个参数都从同一组常量里传，写副本时跟出给浏览器的响应头对齐：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-k">export</span> <span class="tok-k">async</span> <span class="tok-k">function</span> <span class="tok-f">edgePut</span>(url, res, ttl = EDGE_TTL, swr = EDGE_SWR) {
  <span class="tok-k">const</span> headers = <span class="tok-k">new</span> <span class="tok-f">Headers</span>(res.headers);
  headers.<span class="tok-k">set</span>(<span class="tok-s">&#39;cache-control&#39;</span>, <span class="tok-s">`public, s-maxage=${ttl}, stale-while-revalidate=${swr}`</span>);
  ...
}

<span class="tok-k">export</span> <span class="tok-k">const</span> pageCacheControl = () =&gt;
  <span class="tok-s">`public, max-age=0, s-maxage=${EDGE_TTL}, stale-while-revalidate=${EDGE_SWR}`</span>;</code></pre></div>
<p>现在改 <code>EDGE_TTL</code> 一处，两层一起变。以前是改了一处、另一处悄悄留着旧值——这类问题不会报错，只会让你在半年后排查&quot;为什么偶尔有一次慢请求&quot;。</p>
<p>这里只对齐了两层。还有更外面的一层：浏览器拿到的 <code>max-age=0</code> 到底能不能生效，取决于 zone 上那个会把 HTML 压成 4 小时的 Browser Cache TTL。四层合起来的判断顺序和检查表，整理在<a href="/p/three-layer-cache">《三层缓存怎么排，才不会被 Cloudflare 改写成 4 小时》</a>。</p>
<h3 id="一个不要碰的参数"><a class="h-anchor" href="#一个不要碰的参数">#</a>一个不要碰的参数</h3>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">/* 注意：别加 no-transform。
   实测它会连带关掉 Cloudflare 的 Brotli —— 首页 HTML 从 8KB 涨回 25KB，
   为了挡一个 20KB 的 RUM 脚本反而多传 17KB，这笔账是亏的。 */</span></code></pre></div>
<p>缓存头和压缩是连着的。<code>no-transform</code> 看着无害（&quot;别改我的内容&quot;），实际会把边缘压缩一起关掉。这类参数只能实测，看文档看不出来。</p>
<h2 id="八-验收-三条命令-别只看一个数"><a class="h-anchor" href="#八-验收-三条命令-别只看一个数">#</a>八、验收：三条命令，别只看一个数</h2>
<p>改性能最容易犯的错是&quot;改完觉得快了&quot;。给三个可复现的检查，顺序是从外到内：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">bash</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-bash"><span class="tok-c"># 1) 缓存有没有生效：命中时应该是 4ms 级别，且 cache-control 里有 s-maxage=300</span>
<span class="tok-k">curl</span> -s -o /dev/null -D - <span class="tok-s">&quot;https://exia.de5.net/cat/tools&quot;</span> | <span class="tok-k">grep</span> -iE <span class="tok-s">&quot;cache-control|cf-cache-status&quot;</span>

<span class="tok-c"># 2) 未命中的真实渲染成本：TTFB 减静态地板</span>
<span class="tok-k">curl</span> -s -o /dev/null -w <span class="tok-s">&quot;page %{time_starttransfer}\n&quot;</span> <span class="tok-s">&quot;https://exia.de5.net/cat/tools?x=$RANDOM&quot;</span>
<span class="tok-k">curl</span> -s -o /dev/null -w <span class="tok-s">&quot;floor %{time_starttransfer}\n&quot;</span> <span class="tok-s">&quot;https://exia.de5.net/style.css?f=$RANDOM&quot;</span>

<span class="tok-c"># 3) 内部账：wallTime 与 cpuTime 的比值</span>
npx wrangler tail --format json</code></pre></div>
<p>第 3 条最有价值。<code>wallTime</code> 高、<code>cpuTime</code> 低，说明你在等 I/O，去查往返次数；两个都高，才是代码本身重（渲染、正则、序列化）。<strong>分不清这两件事，就会去优化错的地方</strong>——比如给一个 CPU 只花 5ms 的页面做&quot;减少字符串拼接&quot;。</p>
<h2 id="九-回头看-这次改动到底改对了什么"><a class="h-anchor" href="#九-回头看-这次改动到底改对了什么">#</a>九、回头看，这次改动到底改对了什么</h2>
<p>把数字按因果拆开：</p>
<div class="table-wrap"><table><thead><tr><th>从</th><th>到</th><th>原因</th><th>能不能靠代码复制</th></tr></thead><tbody><tr><td>549ms</td><td>180ms</td><td>冷 isolate 转热（部署后第一发：建连接、站点设置缓存为空、预编译语句还没热）</td><td>不能。这是平台行为，只能靠&quot;别在冷启动时判断性能&quot;</td></tr><tr><td>180ms</td><td>84ms</td><td>五次串行往返 → 一次</td><td>能。数 <code>await</code> 的个数就行</td></tr><tr><td>84ms</td><td>4ms</td><td>缓存命中</td><td>能，但代价是内容更新的延迟（我们用主动清缓存补上）</td></tr></tbody></table></div>
<p>那次提交真正教会我的不是 <code>Promise.all</code> 的写法——那个谁都会——而是<strong>怎么判断一页该有几次往返</strong>：</p>
<ol><li>把这页要的数据列出来；</li><li>画依赖箭头：谁的结果是谁的输入；</li><li>没有箭头指向它的，全部并发；</li><li>有箭头指向它的，串行，且放在越后面越好；</li><li>能从 SQL 里一次带出来的，别发第二次（<code>GROUP_CONCAT</code> 那一条）。</li></ol>
<p>按这个流程数，一页 HTML 的往返次数应该等于<strong>依赖链的深度</strong>，不是查询的条数。<code>/cat/tools</code> 的依赖深度是 1，理想值就是 1 次——现在做到了。文章页理论上也是 1（正文取到之后其余全部无关），但当时被「必须先有 id」卡成了 2；把绑定参数换成 slug 之后才真的落到 1 次，86ms。</p>
<p>这个流程有个前提：<strong>只数真正会执行的往返</strong>。<code>await</code> 摆在代码里不代表这次请求会走它——它可能在 <code>if</code> 里，可能被进程内缓存挡住。我最初数错就是因为没区分这两件事。</p>
<p>至于标题里那个 549 → 96：数字是真的，但它跨了两个实验。写成&quot;我只改了一件事&quot;会让人以为并发能省 450ms，然后照着做一遍发现只省了 90ms，最后得出&quot;网上文章都是假的&quot;的结论。</p>
<p><strong>一页 CPU 只花 5ms、却要 180ms 才吐出来，问题一定不在你的代码里，在你等的那几次网络里。</strong> 先把 <code>await</code> 的个数数清楚，再谈优化。</p>
<p>同一年在断言上也遇到一次「两个实验混成一个结论」：原文清单被别人再去重、扫描器少算 31 条规则，两个消费者都还绿。判据不能挂在自己要检验的那步转换的产物上——那次逐层注入的记录写在<a href="/p/success-but-not-through">接口说成功，业务其实没通</a>。</p>
<p>这篇只讲一条线（一次渲染的往返）。整站从域名到上线的六段骨架，按顺序挂在<a href="/p/workers-blog-pillar">《Cloudflare Workers 建站全流程》</a>那一页，这里是它的第五段。</p>', updated_at = '2026-12-09 13:15:40' WHERE slug = 'worker-render-549-to-96';
SELECT slug, instr(html_content, '/p/workers-blog-pillar') AS link_at, length(html_content) AS len, updated_at FROM posts WHERE slug = 'worker-render-549-to-96';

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
<h2 id="六-整理成一张检查表"><a class="h-anchor" href="#六-整理成一张检查表">#</a>六、整理成一张检查表</h2>
<p>上线前对一遍，五项都过才算配好：</p>
<div class="table-wrap"><table><thead><tr><th>检查项</th><th>怎么看</th><th>期望</th></tr></thead><tbody><tr><td>zone 的 Browser Cache TTL</td><td>Dashboard → Caching → Configuration</td><td>Respect Existing Headers</td></tr><tr><td>浏览器实际收到的头</td><td><code>curl -sI https://your.site/</code></td><td><code>max-age=0</code>（和你代码一致）</td></tr><tr><td>边缘是否命中</td><td>同上，看 <code>CF-Cache-Status</code></td><td>第二次请求起是 <code>HIT</code></td></tr><tr><td>Worker 内副本口径</td><td>搜代码里所有 <code>cache-control</code> 赋值</td><td>只有一处生成，其余引用常量</td></tr><tr><td>主动清理是否生效</td><td>改一篇文章后立刻刷新</td><td>立即看到新版，不等 5 分钟</td></tr></tbody></table></div>
<p>第五项最能暴露问题：如果改完文章要等一会儿才看到，说明 <code>bustPaths</code> 没覆盖到那条路径——而它看起来是对的原因，往往是「清了列表页，没清文章页」。</p>
<h2 id="七-怎么自己验一遍"><a class="h-anchor" href="#七-怎么自己验一遍">#</a>七、怎么自己验一遍</h2>
<ol><li><code>curl -sI https://your.site/</code> 打三次，看 <code>CF-Cache-Status</code> 从无到 <code>HIT</code> 再到 <code>HIT</code>，记下 <code>Age</code> 的增长。</li><li><code>curl -sI</code> 再打一次，重点看 <code>cache-control</code> 里的 <code>max-age</code> 是不是你写的值。不是，就去查 zone 的 Browser Cache TTL。</li><li>在 Worker 里临时加一个 <code>/__cache-debug</code> 路由，返回 <code>pageCacheControl()</code> 的字符串和当前 <code>caches.default.match()</code> 是否命中。两边对不上就是口径分叉。</li><li>改一篇文章的标题，立刻用无痕窗口刷新列表页和文章页，都应该立即看到新标题。要等，就是 <code>bustPaths</code> 漏了路径。</li><li>临时加上 <code>no-transform</code>，对比响应体大小。你会看到 Brotli 关掉之后的真实差距——本站是 8KB 到 25KB。</li></ol>
<p>这三层里，第一层（浏览器）和第二层（CF 边缘）的正确性靠配置，第三层（Worker 内）靠代码一致性。配置错了表现为「所有人都看不到更新」，代码分叉了表现为「有的人快有的人慢」。两种症状完全不同，别混着查。</p>
<p>相关：一次渲染到底要花几次往返，是另一条线，<a href="/p/worker-render-549-to-96">《Worker 渲染从 549ms 到 96ms》</a>把它拆成了预热、并发、缓存三块；图片这条链路的缓存口径单独写在<a href="/p/r2-image-pipeline">《R2 图片链路》</a>。</p>
<p>浏览器层还藏着一个不写在页面头里的缓存：CORS 预检结果也会按 <code>Access-Control-Max-Age</code> 存一段时间，存住的那几百秒里一个 <code>OPTIONS</code> 都不发。<a href="/p/cors-preflight-cost">《CORS 预检不是每个请求都发》</a>里 7 秒间隔打三次只花一次预检，就是这么来的。</p>
<p>如果是从搜索直接进来的：这篇是整站骨架里的一段，上游是渲染与 SSR，下游是上线后的巡检。<a href="/p/workers-blog-pillar">《Cloudflare Workers 建站全流程》</a>按「域名→数据→存储→渲染→缓存→上线」把 25 篇排成了目录，先看目录再回头，比顺着一篇篇读省时间。</p>', updated_at = '2026-12-09 13:15:40' WHERE slug = 'three-layer-cache';
SELECT slug, instr(html_content, '/p/workers-blog-pillar') AS link_at, length(html_content) AS len, updated_at FROM posts WHERE slug = 'three-layer-cache';

UPDATE posts SET content = '## 结论

这个站是一个跑在单台 Cloudflare Worker 上的博客：没有服务器、没有构建步骤、没有数据库服务器，全部在 Cloudflare 的免费额度内。25 篇文章、一个后台编辑器、一套评论系统，一起塞在同一个 Worker 里。

| 层 | 用什么 | 为什么是它 |
|---|---|---|
| 入口 | Worker + Static Assets | HTML 要服务端渲染，CSS/JS 走静态资源（不吃请求配额） |
| 数据 | D1（SQLite） | 要 JOIN、要事务、要 `ORDER BY`，KV 做不了 |
| 文件 | R2 | 图片只写一次读多次，出网免费 |
| 热点 | Worker 内 `caches.default` + CF 边缘 | 让 1000 个访客只有 1 个打到源站 |
| 内容 | Markdown 存 D1 字段 | 不想为改一个字跑一次构建 |

这套东西的能力上限和成本下限都很清楚：**每天 10 万次 Worker 请求、每次 10ms CPU、50 个 subrequest**。文字博客能一直跑在里面，一旦开始做图片处理或者重计算就会撞墙。

下面是这套架构的完整路径，按「从零到有读者」的顺序排。每一段都指向对应的详文，这里只写取舍。

## 一、从域名到第一个 200

最先撞上的不是代码问题，是部署问题。`wrangler deploy` 的报错文案几乎不说人话——「Authentication error」可能是 token 权限不对，「Script startup timed out」可能是你在模块顶层 `await` 了一个网络请求。

六条最常见的报错，以及它们背后真正的原因，整理在[《wrangler deploy 失败对照》](/p/wrangler-deploy-errors)里。那篇的用法是反着查：**先搜报错原文，再看原因**，不要顺着读。

部署成功之后紧接着是「本地能跑，线上 500」。这类问题八成是同一个原因：在模块作用域里缓存了不该缓存的东西。Worker 的 isolate 会在请求之间复用，但有一些对象绑定了请求上下文，跨请求使用会直接抛 `Cannot perform I/O on behalf of a different request`。这条写在[《Worker 里不能跨请求缓存的东西》](/p/workers-io-different-request)里。

第三个必踩的是 subrequest：一次调用最多 50 个 `fetch`（含 D1、KV、R2 调用）。串行 45 次成功、51 次抛错，这个边界[实测过](/p/workers-subrequest-limit)。

这一段的三篇都是「报错对照」，适合出问题时查，不适合通读。

## 二、数据层：为什么是 D1 而不是 KV

最初想用 KV 存文章，因为「KV 快」。实测之后放弃了这个想法：

| 操作 | p50 | 适用性 |
|---|---|---|
| KV 读（命中） | 3.6ms | 极快，但只对热 key 成立 |
| KV 读（未命中） | 265.4ms | 比 D1 慢 6 倍 |
| D1 任意查询 | 约 44ms | 稳定，不随查询复杂度变化 |

一个博客的文章列表、标签关联、评论、系列排序，全都是关系型查询。KV 只有 `get(key)`，要查「某个标签下的所有文章」得自己维护索引，而且每加一篇文章都要改十几份索引——这个维护成本比 44ms 的延迟贵得多。

完整的实测数据和选型表在[《D1、KV、R2 到底谁快》](/p/d1-kv-r2-latency)。

D1 有一个特性必须提前知道：**它的成本在往返次数上，不在查询复杂度上。** `SELECT 1` 和带 `ORDER BY` 的十行查询，耗时差不到 1ms。所以优化方向不是把 SQL 写得更好，是把多次查询压成一次：

```js
// 5 次串行 await = 5 次往返 = 220ms 的固定成本
// 1 次 Promise.all = 1 次往返窗口
const [post, tags, comments, series, site] = await Promise.all([...]);
```

这个改造把文章页 TTFB 从 127ms 压到 86ms，具体做法见[《Worker 渲染从 549ms 到 96ms》](/p/worker-render-549-to-96)。

建库时第一个坑是 `D1_ERROR: no such table`——它不代表表没建，可能是 `wrangler d1 execute` 连到了本地库而不是远程库。[实录在这](/p/d1-no-such-table)。

## 三、文件与图片：R2 的正确用法

R2 的读延迟 76ms，比 D1 还慢。它的价值不在快，在**出网免费**：10GB 存储、每月 100 万次写入、1000 万次读取，不花钱。图片站用它是划算的，用它做实时读写的缓存是灾难。

本站的图片链路是三段：

| 环节 | 走哪 | 为什么 |
|---|---|---|
| 上传 | 前端拿签名 URL 直传 R2 | 不经过 Worker，避开 279ms 的 PUT 延迟和请求体限制 |
| 读取 | `/img/` 代理 + 边缘缓存 | 只有冷请求付 76ms，之后边缘命中 |
| SVG | 沙箱域名 | SVG 能带脚本，不能和主站同源 |

完整实现（含 `toWebp()` 压缩、尺寸变体）在[《R2 图片链路：上传走直传，读取走代理，svg 走沙箱》](/p/r2-image-pipeline)。

## 四、渲染：SSR 与三支防线

所有页面都是服务端渲染的 HTML，不是前端拿到空 `<div>` 再填。原因有两个：首屏不闪，以及搜索引擎看到的和用户看到的是同一份。

渲染 Markdown 是这个站最危险的一段代码。用户写的内容里可以有 `<script>`、可以有 `javascript:` 链接、可以有 `![ #tag ](/a.png)` 这种借 alt 属性注入的写法。防法不是「过滤危险字符」，是**先转义，再拼装**：整段内容先做 HTML 实体转义，然后把白名单语法（标题、粗体、链接、代码块）从转义后的文本里「挖」出来重新拼成标签。

27 条探针跑下来，这套做法在[《实时预览敢让你敲 `<script>`》](/p/editor-markdown-xss)里有完整代码和用例。

没转义会怎样？第一次撞上去的时候，模板字符串里少写一个 `esc()`，页面直接把 `${esc(p.title)}` 这段源码印了出来——那一刻才知道「模板里看起来像变量」的东西，浏览器只当它是文本。[完整的三支防线和 27 条探针](/p/editor-markdown-xss)。

编辑器的另一个设计是自动保存：停手三秒存草稿，Ctrl+S 立刻存，两套触发共用一条防抖链路。跑在浏览器的 `beforeunload` 和 `visibilitychange` 上，为什么这两个事件都要监听，[那篇](/p/editor-autosave)里有踩坑记录。

排版上还有一个不报错的：目录明明设了 `position: sticky`，就是不跟着滚。第一反应查 sticky 语法，实际错在父容器 `align-items: start` 让列高塌成内容高，没有可滚的余量。[那篇](/p/sticky-toc-grid-align-items)是从「查属性」拐到「查父容器」的误判过程——这个站里这一类比语法错误多。

## 五、缓存与性能

三层缓存怎么排，是这套架构里最容易配错的部分：

```http
Cache-Control: public, max-age=0, s-maxage=300, stale-while-revalidate=86400
```

- `max-age=0`：浏览器每次回源校验（用 `ETag` 换 `304`），保证改了字立刻能看到
- `s-maxage=300`：边缘存 5 分钟
- `stale-while-revalidate=86400`：过期后先给旧的、后台刷新，回源延迟不落在用户身上

三个值分别管三层。任何一层配错，症状都不一样：浏览器层被 zone 的 Browser Cache TTL 改写，表现是「所有人都看不到更新」；Worker 内副本和边缘副本口径不一致，表现是「有时秒开有时 300ms」。

[《三层缓存怎么排，才不会被 CF 改写成 4 小时》](/p/three-layer-cache)把三层拆开讲了，包括 `no-transform` 会连带关掉 Brotli 这种反直觉的发现（首页从 8KB 涨回 25KB）。

缓存管的是「多久能看到」，另一件事是「看到的时候会不会跳」。首屏 CLS 从 0.0176 降到 0，差别只是三个本该占位的空槽没预留高度，一开始就把内容推了 182px——[实测在这里](/p/cls-empty-slots)。这两件事不能互相替代：缓存配错是所有人都看到旧页面，高度没留是所有人都看到页面抖一下。

## 六、上线之后：监控、搜索、评论

**友链巡检**：每 20 分钟一轮，50 个站并发检查。403 不算挂（很多站挡爬虫但活着），530/522 才算。这个任务跑在 Cron Trigger 上，代码在[《用 Worker Cron 做友链存活检测》](/p/worker-cron-friend-check)。

**搜索收录**：`sitemap.xml` 和 `rss.xml` 都是服务端生成的，`lastmod` 用 `updated_at`。这里有一条纪律：**不要为了刷 `lastmod` 改空格和标点**，被判定为无效 `lastmod` 之后，整站的 `lastmod` 信号都会被忽略。

除了 sitemap，结构化数据也要盯：`JSON-LD` 里 `isPartOf` 指向文章自己会形成一个 url 循环，爬虫照收、控制台不报错，全靠一条断言才抓出来——[那个自指](/p/ld-self-reference)。所以线上检查脚本里有一条：同一份 `@graph` 里不许出现自己指向自己的节点。

**评论**：三层防线，按成本排序——蜜罐（0 成本，挡住最笨的脚本）、Turnstile（免费，挡住没有浏览器环境的自动化）、D1 限额（挡住通过验证之后的行为滥用）。第三层最重要，因为前两层都过了的「人」依然可能一天发 500 条。[完整实现](/p/comment-anti-spam)、[Turnstile 的边界在哪](/p/turnstile-what-it-blocks)。

**静默失败**：这个站最常见的故障形状不是 500，是「接口返回成功、业务没落地」——发布返回 200 但缓存键没对上，审核放行但栏目页还压着旧 HTML，断言跑完了但被一个同步 `catch` 吞掉了 rejection。[三种静默失败和一条停手线](/p/success-but-not-through)写了怎么区分「真的通了」与「看起来通了」，判据是落地后的库内状态，不是返回码。

**预算**：这些加起来要花多少额度，[《Workers 免费额度到底能撑多少人》](/p/workers-free-tier-limits)做了换算——关键是静态资源不算 Worker 请求，这条让文字站的额度极其宽裕。

## 七、这套架构的代价

写清楚它不适合什么，比写它适合什么有用：

| 限制 | 数值 | 意味着 |
|---|---|---|
| CPU 时间 | 10ms / 请求 | 不能做图片处理、不能解析大 JSON、不能跑复杂模板循环 |
| subrequest | 50 / 请求 | 一次渲染超过 50 次存储调用就会抛错 |
| 同时出站连接 | 6 | 并发查询上限就是 6，第 7 个会排队 |
| D1 单库 | 500MB（免费） | 文字够用很久，存二进制文件会很快见底 |
| D1 并发 | 单库单线程 | 查询排队，写入不能高频 |

如果哪天要加「上传后自动生成三种尺寸的缩略图」，这套就跑不动了——那需要 CPU 或者外部服务。届时的做法是把图片处理挪到 R2 + Cloudflare Images 或者一个独立的容器，Worker 只负责发签名 URL。

## 八、按什么顺序读

不是所有人都有时间读 25 篇。按目的分三条路径：

**想照抄一套能跑的博客** → 依次读：deploy 报错对照 → D1 那篇 → SSR/Markdown 转义 → R2 图片 → 三层缓存。这五篇是骨架，其余是补丁。

**正在踩某个具体的坑** → 直接搜报错原文。`no such table`、`Cannot perform I/O`、`Too many subrequests`、`Body has already been used`、`Error 1101/1102` 都在站内有过记录。

**想理解协议本身** → OAuth 四篇（[Authorization Code](/p/oauth-auth-code)、[PKCE](/p/oauth-pkce)、[Device Flow](/p/oauth-device-flow)、[token 生命周期](/p/oauth-token-lifecycle)）是入口，之后核验系列的 [JWT exp](/p/jwt-exp-verify)、[SameSite](/p/samesite-behavior)、[CORS 预检](/p/cors-preflight-cost)、[Turnstile](/p/turnstile-what-it-blocks)接在后面。

这个页面会随新文章更新，不另开新 URL——它是一份活的目录，不是一篇一次性的文章。
', html_content = '<h2 id="结论"><a class="h-anchor" href="#结论">#</a>结论</h2>
<p>这个站是一个跑在单台 Cloudflare Worker 上的博客：没有服务器、没有构建步骤、没有数据库服务器，全部在 Cloudflare 的免费额度内。25 篇文章、一个后台编辑器、一套评论系统，一起塞在同一个 Worker 里。</p>
<div class="table-wrap"><table><thead><tr><th>层</th><th>用什么</th><th>为什么是它</th></tr></thead><tbody><tr><td>入口</td><td>Worker + Static Assets</td><td>HTML 要服务端渲染，CSS/JS 走静态资源（不吃请求配额）</td></tr><tr><td>数据</td><td>D1（SQLite）</td><td>要 JOIN、要事务、要 <code>ORDER BY</code>，KV 做不了</td></tr><tr><td>文件</td><td>R2</td><td>图片只写一次读多次，出网免费</td></tr><tr><td>热点</td><td>Worker 内 <code>caches.default</code> + CF 边缘</td><td>让 1000 个访客只有 1 个打到源站</td></tr><tr><td>内容</td><td>Markdown 存 D1 字段</td><td>不想为改一个字跑一次构建</td></tr></tbody></table></div>
<p>这套东西的能力上限和成本下限都很清楚：<strong>每天 10 万次 Worker 请求、每次 10ms CPU、50 个 subrequest</strong>。文字博客能一直跑在里面，一旦开始做图片处理或者重计算就会撞墙。</p>
<p>下面是这套架构的完整路径，按「从零到有读者」的顺序排。每一段都指向对应的详文，这里只写取舍。</p>
<h2 id="一-从域名到第一个-200"><a class="h-anchor" href="#一-从域名到第一个-200">#</a>一、从域名到第一个 200</h2>
<p>最先撞上的不是代码问题，是部署问题。<code>wrangler deploy</code> 的报错文案几乎不说人话——「Authentication error」可能是 token 权限不对，「Script startup timed out」可能是你在模块顶层 <code>await</code> 了一个网络请求。</p>
<p>六条最常见的报错，以及它们背后真正的原因，整理在<a href="/p/wrangler-deploy-errors">《wrangler deploy 失败对照》</a>里。那篇的用法是反着查：<strong>先搜报错原文，再看原因</strong>，不要顺着读。</p>
<p>部署成功之后紧接着是「本地能跑，线上 500」。这类问题八成是同一个原因：在模块作用域里缓存了不该缓存的东西。Worker 的 isolate 会在请求之间复用，但有一些对象绑定了请求上下文，跨请求使用会直接抛 <code>Cannot perform I/O on behalf of a different request</code>。这条写在<a href="/p/workers-io-different-request">《Worker 里不能跨请求缓存的东西》</a>里。</p>
<p>第三个必踩的是 subrequest：一次调用最多 50 个 <code>fetch</code>（含 D1、KV、R2 调用）。串行 45 次成功、51 次抛错，这个边界<a href="/p/workers-subrequest-limit">实测过</a>。</p>
<p>这一段的三篇都是「报错对照」，适合出问题时查，不适合通读。</p>
<h2 id="二-数据层-为什么是-d1-而不是-kv"><a class="h-anchor" href="#二-数据层-为什么是-d1-而不是-kv">#</a>二、数据层：为什么是 D1 而不是 KV</h2>
<p>最初想用 KV 存文章，因为「KV 快」。实测之后放弃了这个想法：</p>
<div class="table-wrap"><table><thead><tr><th>操作</th><th>p50</th><th>适用性</th></tr></thead><tbody><tr><td>KV 读（命中）</td><td>3.6ms</td><td>极快，但只对热 key 成立</td></tr><tr><td>KV 读（未命中）</td><td>265.4ms</td><td>比 D1 慢 6 倍</td></tr><tr><td>D1 任意查询</td><td>约 44ms</td><td>稳定，不随查询复杂度变化</td></tr></tbody></table></div>
<p>一个博客的文章列表、标签关联、评论、系列排序，全都是关系型查询。KV 只有 <code>get(key)</code>，要查「某个标签下的所有文章」得自己维护索引，而且每加一篇文章都要改十几份索引——这个维护成本比 44ms 的延迟贵得多。</p>
<p>完整的实测数据和选型表在<a href="/p/d1-kv-r2-latency">《D1、KV、R2 到底谁快》</a>。</p>
<p>D1 有一个特性必须提前知道：<strong>它的成本在往返次数上，不在查询复杂度上。</strong> <code>SELECT 1</code> 和带 <code>ORDER BY</code> 的十行查询，耗时差不到 1ms。所以优化方向不是把 SQL 写得更好，是把多次查询压成一次：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">js</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-js"><span class="tok-c">// 5 次串行 await = 5 次往返 = 220ms 的固定成本</span>
<span class="tok-c">// 1 次 Promise.all = 1 次往返窗口</span>
<span class="tok-k">const</span> [post, tags, comments, series, site] = <span class="tok-k">await</span> Promise.<span class="tok-f">all</span>([...]);</code></pre></div>
<p>这个改造把文章页 TTFB 从 127ms 压到 86ms，具体做法见<a href="/p/worker-render-549-to-96">《Worker 渲染从 549ms 到 96ms》</a>。</p>
<p>建库时第一个坑是 <code>D1_ERROR: no such table</code>——它不代表表没建，可能是 <code>wrangler d1 execute</code> 连到了本地库而不是远程库。<a href="/p/d1-no-such-table">实录在这</a>。</p>
<h2 id="三-文件与图片-r2-的正确用法"><a class="h-anchor" href="#三-文件与图片-r2-的正确用法">#</a>三、文件与图片：R2 的正确用法</h2>
<p>R2 的读延迟 76ms，比 D1 还慢。它的价值不在快，在<strong>出网免费</strong>：10GB 存储、每月 100 万次写入、1000 万次读取，不花钱。图片站用它是划算的，用它做实时读写的缓存是灾难。</p>
<p>本站的图片链路是三段：</p>
<div class="table-wrap"><table><thead><tr><th>环节</th><th>走哪</th><th>为什么</th></tr></thead><tbody><tr><td>上传</td><td>前端拿签名 URL 直传 R2</td><td>不经过 Worker，避开 279ms 的 PUT 延迟和请求体限制</td></tr><tr><td>读取</td><td><code>/img/</code> 代理 + 边缘缓存</td><td>只有冷请求付 76ms，之后边缘命中</td></tr><tr><td>SVG</td><td>沙箱域名</td><td>SVG 能带脚本，不能和主站同源</td></tr></tbody></table></div>
<p>完整实现（含 <code>toWebp()</code> 压缩、尺寸变体）在<a href="/p/r2-image-pipeline">《R2 图片链路：上传走直传，读取走代理，svg 走沙箱》</a>。</p>
<h2 id="四-渲染-ssr-与三支防线"><a class="h-anchor" href="#四-渲染-ssr-与三支防线">#</a>四、渲染：SSR 与三支防线</h2>
<p>所有页面都是服务端渲染的 HTML，不是前端拿到空 <code>&lt;div&gt;</code> 再填。原因有两个：首屏不闪，以及搜索引擎看到的和用户看到的是同一份。</p>
<p>渲染 Markdown 是这个站最危险的一段代码。用户写的内容里可以有 <code>&lt;script&gt;</code>、可以有 <code>javascript:</code> 链接、可以有 <code>![ #tag ](/a.png)</code> 这种借 alt 属性注入的写法。防法不是「过滤危险字符」，是<strong>先转义，再拼装</strong>：整段内容先做 HTML 实体转义，然后把白名单语法（标题、粗体、链接、代码块）从转义后的文本里「挖」出来重新拼成标签。</p>
<p>27 条探针跑下来，这套做法在<a href="/p/editor-markdown-xss">《实时预览敢让你敲 <code>&lt;script&gt;</code>》</a>里有完整代码和用例。</p>
<p>没转义会怎样？第一次撞上去的时候，模板字符串里少写一个 <code>esc()</code>，页面直接把 <code>${esc(p.title)}</code> 这段源码印了出来——那一刻才知道「模板里看起来像变量」的东西，浏览器只当它是文本。<a href="/p/editor-markdown-xss">完整的三支防线和 27 条探针</a>。</p>
<p>编辑器的另一个设计是自动保存：停手三秒存草稿，Ctrl+S 立刻存，两套触发共用一条防抖链路。跑在浏览器的 <code>beforeunload</code> 和 <code>visibilitychange</code> 上，为什么这两个事件都要监听，<a href="/p/editor-autosave">那篇</a>里有踩坑记录。</p>
<p>排版上还有一个不报错的：目录明明设了 <code>position: sticky</code>，就是不跟着滚。第一反应查 sticky 语法，实际错在父容器 <code>align-items: start</code> 让列高塌成内容高，没有可滚的余量。<a href="/p/sticky-toc-grid-align-items">那篇</a>是从「查属性」拐到「查父容器」的误判过程——这个站里这一类比语法错误多。</p>
<h2 id="五-缓存与性能"><a class="h-anchor" href="#五-缓存与性能">#</a>五、缓存与性能</h2>
<p>三层缓存怎么排，是这套架构里最容易配错的部分：</p>
<div class="code-wrap"><div class="code-head"><span class="code-meta"><span class="code-lang">http</span></span><button class="copy-btn">复制</button></div><pre class="code-block"><code class="language-http">Cache-Control: public, max-age=<span class="tok-n">0</span>, s-maxage=<span class="tok-n">300</span>, stale-while-revalidate=<span class="tok-n">86400</span></code></pre></div>
<ul><li><code>max-age=0</code>：浏览器每次回源校验（用 <code>ETag</code> 换 <code>304</code>），保证改了字立刻能看到</li><li><code>s-maxage=300</code>：边缘存 5 分钟</li><li><code>stale-while-revalidate=86400</code>：过期后先给旧的、后台刷新，回源延迟不落在用户身上</li></ul>
<p>三个值分别管三层。任何一层配错，症状都不一样：浏览器层被 zone 的 Browser Cache TTL 改写，表现是「所有人都看不到更新」；Worker 内副本和边缘副本口径不一致，表现是「有时秒开有时 300ms」。</p>
<p><a href="/p/three-layer-cache">《三层缓存怎么排，才不会被 CF 改写成 4 小时》</a>把三层拆开讲了，包括 <code>no-transform</code> 会连带关掉 Brotli 这种反直觉的发现（首页从 8KB 涨回 25KB）。</p>
<p>缓存管的是「多久能看到」，另一件事是「看到的时候会不会跳」。首屏 CLS 从 0.0176 降到 0，差别只是三个本该占位的空槽没预留高度，一开始就把内容推了 182px——<a href="/p/cls-empty-slots">实测在这里</a>。这两件事不能互相替代：缓存配错是所有人都看到旧页面，高度没留是所有人都看到页面抖一下。</p>
<h2 id="六-上线之后-监控-搜索-评论"><a class="h-anchor" href="#六-上线之后-监控-搜索-评论">#</a>六、上线之后：监控、搜索、评论</h2>
<p><strong>友链巡检</strong>：每 20 分钟一轮，50 个站并发检查。403 不算挂（很多站挡爬虫但活着），530/522 才算。这个任务跑在 Cron Trigger 上，代码在<a href="/p/worker-cron-friend-check">《用 Worker Cron 做友链存活检测》</a>。</p>
<p><strong>搜索收录</strong>：<code>sitemap.xml</code> 和 <code>rss.xml</code> 都是服务端生成的，<code>lastmod</code> 用 <code>updated_at</code>。这里有一条纪律：<strong>不要为了刷 <code>lastmod</code> 改空格和标点</strong>，被判定为无效 <code>lastmod</code> 之后，整站的 <code>lastmod</code> 信号都会被忽略。</p>
<p>除了 sitemap，结构化数据也要盯：<code>JSON-LD</code> 里 <code>isPartOf</code> 指向文章自己会形成一个 url 循环，爬虫照收、控制台不报错，全靠一条断言才抓出来——<a href="/p/ld-self-reference">那个自指</a>。所以线上检查脚本里有一条：同一份 <code>@graph</code> 里不许出现自己指向自己的节点。</p>
<p><strong>评论</strong>：三层防线，按成本排序——蜜罐（0 成本，挡住最笨的脚本）、Turnstile（免费，挡住没有浏览器环境的自动化）、D1 限额（挡住通过验证之后的行为滥用）。第三层最重要，因为前两层都过了的「人」依然可能一天发 500 条。<a href="/p/comment-anti-spam">完整实现</a>、<a href="/p/turnstile-what-it-blocks">Turnstile 的边界在哪</a>。</p>
<p><strong>静默失败</strong>：这个站最常见的故障形状不是 500，是「接口返回成功、业务没落地」——发布返回 200 但缓存键没对上，审核放行但栏目页还压着旧 HTML，断言跑完了但被一个同步 <code>catch</code> 吞掉了 rejection。<a href="/p/success-but-not-through">三种静默失败和一条停手线</a>写了怎么区分「真的通了」与「看起来通了」，判据是落地后的库内状态，不是返回码。</p>
<p><strong>预算</strong>：这些加起来要花多少额度，<a href="/p/workers-free-tier-limits">《Workers 免费额度到底能撑多少人》</a>做了换算——关键是静态资源不算 Worker 请求，这条让文字站的额度极其宽裕。</p>
<h2 id="七-这套架构的代价"><a class="h-anchor" href="#七-这套架构的代价">#</a>七、这套架构的代价</h2>
<p>写清楚它不适合什么，比写它适合什么有用：</p>
<div class="table-wrap"><table><thead><tr><th>限制</th><th>数值</th><th>意味着</th></tr></thead><tbody><tr><td>CPU 时间</td><td>10ms / 请求</td><td>不能做图片处理、不能解析大 JSON、不能跑复杂模板循环</td></tr><tr><td>subrequest</td><td>50 / 请求</td><td>一次渲染超过 50 次存储调用就会抛错</td></tr><tr><td>同时出站连接</td><td>6</td><td>并发查询上限就是 6，第 7 个会排队</td></tr><tr><td>D1 单库</td><td>500MB（免费）</td><td>文字够用很久，存二进制文件会很快见底</td></tr><tr><td>D1 并发</td><td>单库单线程</td><td>查询排队，写入不能高频</td></tr></tbody></table></div>
<p>如果哪天要加「上传后自动生成三种尺寸的缩略图」，这套就跑不动了——那需要 CPU 或者外部服务。届时的做法是把图片处理挪到 R2 + Cloudflare Images 或者一个独立的容器，Worker 只负责发签名 URL。</p>
<h2 id="八-按什么顺序读"><a class="h-anchor" href="#八-按什么顺序读">#</a>八、按什么顺序读</h2>
<p>不是所有人都有时间读 25 篇。按目的分三条路径：</p>
<p><strong>想照抄一套能跑的博客</strong> → 依次读：deploy 报错对照 → D1 那篇 → SSR/Markdown 转义 → R2 图片 → 三层缓存。这五篇是骨架，其余是补丁。</p>
<p><strong>正在踩某个具体的坑</strong> → 直接搜报错原文。<code>no such table</code>、<code>Cannot perform I/O</code>、<code>Too many subrequests</code>、<code>Body has already been used</code>、<code>Error 1101/1102</code> 都在站内有过记录。</p>
<p><strong>想理解协议本身</strong> → OAuth 四篇（<a href="/p/oauth-auth-code">Authorization Code</a>、<a href="/p/oauth-pkce">PKCE</a>、<a href="/p/oauth-device-flow">Device Flow</a>、<a href="/p/oauth-token-lifecycle">token 生命周期</a>）是入口，之后核验系列的 <a href="/p/jwt-exp-verify">JWT exp</a>、<a href="/p/samesite-behavior">SameSite</a>、<a href="/p/cors-preflight-cost">CORS 预检</a>、<a href="/p/turnstile-what-it-blocks">Turnstile</a>接在后面。</p>
<p>这个页面会随新文章更新，不另开新 URL——它是一份活的目录，不是一篇一次性的文章。</p>', updated_at = '2026-12-09 13:15:40' WHERE slug = 'workers-blog-pillar';
SELECT slug, instr(html_content, '/p/success-but-not-through') AS link_at, length(html_content) AS len, updated_at FROM posts WHERE slug = 'workers-blog-pillar';

