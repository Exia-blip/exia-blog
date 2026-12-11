## 结论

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
curl -s 'https://exia.de5.net/style.css?v=e3eee9ac35' -o /tmp/oldhash.css
node -e "const fs=require('fs'),c=require('crypto');console.log('bytes',fs.statSync('/tmp/oldhash.css').size);console.log('sha384-'+c.createHash('sha384').update(fs.readFileSync('/tmp/oldhash.css')).digest('base64'))"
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
assert.ok(!/setTimeout/.test(fn), 'networkFirst 里还有超时兜底');
assert.match(fn, /\.catch\(function \(\) \{[\s\S]*caches\.match\(req\)/, '网络失败时没回落缓存');
assert.match(fn, /return offline\(\)/, '缓存也没有时没给离线页');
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
3. `curl -s https://你的域名/sw.js | grep -c setTimeout`，应为 `0`；`grep 'var CACHE ='` 应显示新版本串。
4. 拿一个旧 `?v=` 请求 CSS，算 sha384，确认它等于当前 CSS 的哈希而不是旧 integrity 里的值——这正是「旧 HTML 必然错位」的证据。
5. 跑 `node scripts/test-sw.mjs`，再临时往 `networkFirst` 里塞一个 `setTimeout`，确认断言报错，还原后恢复。

标签：#cloudflare #workers #javascript #cache
