## 结论

登录后进后台，看到的还是部署前的旧样式——不是主题选错，也不是 Service Worker 把整站缓存了。后台页引用的是一条**没带版本号的 `/style.css`**，而前台引用的是 `/style.css?v=e2bc8400a8`。同一个文件，两条 URL，两套缓存策略：前台那条是一年 `immutable`，改版就换哈希；后台那条是 `max-age=300, stale-while-revalidate=3600`，五分钟内浏览器和边缘都还可能吐旧副本。

修法是把后台与统计页的样式表链接统一走一个带内容哈希的 helper `styleCssLink()`，输出 `?v=<hash>` 并同源挂 `integrity`。顺手拆掉了 helper 里那条「缺哈希就退回裸链接」的兜底——那等于把要防的坑留在了代码里。最终线上后台/统计页 13 处引用全部版本化，`npm test` 与 `check:browser` 全绿，部署后线上体检 146 项通过 0 失败，发版 v1.2.13。

## 一、现象与第一次误判

老板的原话是「为什么登录后又回到上一个版本风格乱」。第一反应是主题配置：登录态可能把 `data-theme` 写成了旧值，或者 `localStorage` 里存了旧的明暗档。

先查这条线。主题来源在 `src/themeboot.js`，回退链是 `t=pv||t||g.theme||'paper'`。我一度怀疑静态页注入 `themeBootTag()` 时没带 defaults，`g.theme` 是 undefined，会落到硬编码的 `'paper'`——那是一套早就下架的主题。实测线上 `/login` 与 `/` 的 `__THEME_DEFAULT__` 都是 `anzhiyu`，这条成立不了。

第二个怀疑是 Service Worker 按 URL 缓存，裸链接和带版本号的链接互相污染。查下来 CACHE 键是完整 URL，两条是独立条目，不会串。

方向错了两次之后改成笨办法：把线上每个页面的 `<link rel="stylesheet">` 全抓出来对。差异一眼就出来了。

| 页面 | 样式表引用 | 响应头 |
|---|---|---|
| 首页 / 文章页 | `/style.css?v=e2bc8400a8` | `public, max-age=31536000, immutable` |
| 后台 13 页 + 统计页 | `/style.css` | `public, max-age=300, stale-while-revalidate=3600` |

前台之所以一直是对的，是因为模板里有 `<!--THEME-->` 占位，`injectTheme()` 会调 `stampAssets()` 给资源挂内容哈希。后台是 `html()` 直接拼出来的字符串，没有那个占位，`injectTheme` 提前 return，绕过 `stampAssets`——所以永远拿到裸路径。

## 二、为什么是「登录后」才出现

这条时间线能对上现象：浏览器在部署前访问过裸 `/style.css`，把它连同旧副本存进了缓存。`stale-while-revalidate` 的语义是「先给旧的，后台再去拉新的」——于是刷新之后第一屏仍然是旧样式。等后台更新完再刷一次会变好，但如果部署紧接着发生，或者 SW 也存了一份，就会连续多次看到旧版。之前写[三层缓存怎么排](/p/three-layer-cache)时记过一条：Cloudflare 会把边缘缓存改写成远长于预期的窗口，那次是 4 小时，这次是 5 分钟加 SWR——数字不同，机制一样，**只要 URL 没变，旧副本就有活路**。

前台不受影响的原因是 URL 本身变了：内容哈希从旧值变成 `e2bc8400a8`，对浏览器来说是一个从未访问过的新 URL，没有旧缓存可命中，直接回源拿新文件。这就是内容寻址最值钱的地方——**缓存失效不需要等 TTL，改内容就是改 URL**。

顺带量了一下两条 URL 的真实响应头，确认不是推测：

```bash
curl -sI https://exia.de5.net/style.css | grep -i cache-control
curl -sI 'https://exia.de5.net/style.css?v=e2bc8400a8' | grep -i cache-control
```

```text
Cache-Control: public, max-age=300, stale-while-revalidate=3600
Cache-Control: public, max-age=31536000, immutable
```

## 三、修法：一个 helper 覆盖所有直出页

在 `src/admin-ui.js` 加一个 helper，哈希和 integrity 都从 `src/assets.gen.js` 的 `ASSET_HASH` 取，同源生成，不会错位：

```js
import { ASSET_HASH } from './assets.gen.js';

export function styleCssLink() {
  const h = ASSET_HASH['style.css'];
  if (!h) throw new Error('ASSET_HASH["style.css"] 缺失：先跑 npm run build:sri');
  return `<link rel="stylesheet" href="/style.css?v=${h.v}" integrity="${h.i}">`;
}
```

后台的接口是 `renderAdminShell()`，dashboard、审核、列表、设置等 13 个页面共用它，所以改一处就全覆盖。统计页 `src/stats.js` 是另一条直出路径，单独改一处。两处都把裸 `<link>` 换成 `${styleCssLink()}`。

实测输出与前台完全一致：

```text
<link rel="stylesheet" href="/style.css?v=e2bc8400a8" integrity="sha384-u71AvBkysg63xcERbOMcG1dzSMDAfChSWoaZof+oy+3c/Xw1HQuhVnC0xV3wds6B">
```

全局搜过一遍残留：`src/` 里剩下的两处裸 `/style.css` 在 `src/index.js`，都在 `<!--THEME-->` 模板里，经过 `stampAssets` 改写，安全。 `public/*.html` 全部带 `<!--THEME-->` 占位，没有漏网的静态页。

## 四、兜底分支比裸链接更糟

初版 helper 写的是三元表达式：有哈希就输出版本化链接，没有就退回裸 `<link>`。看着是「稳妥降级」，实际是把这条规则要防的坑原样留在了代码里——`build:sri` 没跑过的时候，页面不会报错，只是静默退回 300 秒缓存，人还以为部署生效了。

改成缺哈希直接抛错。这个错误会在部署前的闸门里先炸开，不会漏到线上。缓存策略这类东西，宁可让构建失败，也不要让线上悄悄回到旧行为。这和[接口说成功、业务其实没通](/p/success-but-not-through)里那三种静默失败是同一类：表面返回一个看似合理的值，实际关键分支没干活，人还以为成了。区别只是那篇讲接口，这篇讲构建产物。

顺带说一下为什么 integrity 必须从同一个 `ASSET_HASH` 里取，而不是另算一遍：SRI 的哈希必须与 URL 里的 `?v=` 指向同一份内容。两处若来自不同构建产物，会出现「URL 是新的、integrity 是旧的」——浏览器照样拒绝加载，症状和这次一模一样。同源取值把这个错位从根上排掉了。之前 CI 被 CRLF 换行戳红过一次，本质也是「产物在两条路径上不一致」，只是那次比的是字节换行符。

## 五、验真：先弄坏再看红

新断言写在 `scripts/test-admin-ui.mjs` 第 ⑨ 条，守三件事：helper 存在、后台壳与统计页都用它、产出同时带 `?v=` 与 `integrity`。收紧后又加了两条反例——两个文件里出现任何裸 `/style.css` 都判红，包括兜底分支；以及缺哈希必须抛错。

按项目规矩做反向验证：把 `throw` 那行临时改回裸链接兜底，断言立刻抛 `AssertionError`，红；还原后 11 条全绿。

然后跑全链路：

| 检查 | 结果 |
|---|---|
| `node scripts/test-admin-ui.mjs` | 11 通过 |
| `npm test` | EXIT 0 |
| `npm run check:browser` | 全绿 |
| 部署前 `check:live` 基线 | 146 通过 / 0 失败 |
| 部署后 `check:live` | 146 通过 / 0 失败 |
| 线上 `/admin`、`/admin/stats` | 302 → `/login?next=...`（鉴权正常） |

线上 Version ID `e3c90317-3aaa-4730-9f71-2c26cb3b348e`，asset `mxhsjiif`。发版 v1.2.13。

## 怎么自己验一遍

1. 打开后台任意页（如 `/admin`），开发者工具里看 `<link rel="stylesheet">`，必须带 `?v=` 和 `integrity`，不能是裸 `/style.css`。
2. `curl -sI 'https://你的域名/style.css?v=<hash>' | grep -i cache-control`，应当是 `max-age=31536000, immutable`。
3. 改一次 CSS 后按 `build:sri → 部署` 的顺序走，确认页面上的 `?v=` 跟着变；没变说明 SRI 清单没重建。
4. 跑 `node scripts/test-admin-ui.mjs`，确认第 ⑨ 条通过；把 helper 里的 `throw` 临时换成裸链接兜底应当报错，还原后恢复。
5. 删掉 `ASSET_HASH['style.css']` 模拟构建缺项，确认页面直接抛错而不是静默降级。

标签：#cloudflare #workers #css #cache
