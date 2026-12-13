## 结论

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
const PORT = process.env.CI_PORT || '8788';
const BASE = process.env.BASE || `http://127.0.0.1:${PORT}`;
```

固定号的问题不是「8788 不好」，而是**任何固定号都可能被占**。解法是让内核分配：

```js
import { createServer } from 'node:net';

const freePort = () => new Promise((resolve, reject) => {
  const s = createServer();
  s.once('error', reject);
  s.listen(0, '127.0.0.1', () => {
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
if (html.includes('/style.css?v=')) return true;
const title = (html.match(/<title>([^<]*)<\/title>/i) || [])[1] || '无标题';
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
