## 结论

「打开正常、刷新就乱」的链条里有**两个入口**：一个在服务端——旧 HTML 内联的主题白名单；一个在浏览器——`localStorage` 里多年积攒的旧主题 id。上一轮把 `stale-while-revalidate` 从 86400 砍到 60 秒，压住的是前一个；这一轮直接把后一个拆掉：主题引导不再读 `localStorage.x_theme`。

改动落在 `src/themeboot.js`，核心只有两行。改之前：

```js
var t=null,m=null;
try{t=localStorage.getItem('x_theme');m=localStorage.getItem('x_mode')}catch(e){}
t=pv||t||g.theme||'paper';
if(ids.length&&ids.indexOf(t)<0)t=g.theme||'paper';
```

改之后：

```js
var m=null;
try{m=localStorage.getItem('x_mode')}catch(e){}
var t=pv||g.theme||'anzhiyu';
```

主题只认服务端下发的当前值 `g.theme`，加上显式的 `?theme=` 预览；明暗三档 `x_mode` 是有意的交互，原样保留。

## 一、为什么砍缓存窗口还不够

[打开正常、刷新就乱](/p/stale-html-two-sources)那篇把成因拆成了三层，其中第三层是：旧 HTML 里的 `THEME_BOOT` 带着**部署当时**的 `__THEME_IDS__` 白名单，浏览器里存着的已下架 id 用这份老名单过了校验，`data-theme` 被写成一套没有 CSS 的皮肤，`:root[data-theme="anzhiyu"] main.home .picks{display:none}` 随之失效，精选区显形。

`stale-while-revalidate` 86400→60 只是把这个窗口从一天压到一分钟。但 HTML 的 `s-maxage` 仍是 300 秒，也就是说每次部署后的五分钟内，老副本在任何节点都还是合法的；跨地域传播时 60 秒也不算宽裕。只要「老名单能判新 id」这条逻辑还在，就总有一个时间窗能触发降级。

真正该问的是：**为什么浏览器里的一个历史偏好，能决定服务端当前 CSS 的解读方式？**

答案没有道理，它是九套主题时代的残留。站点现在只有 `anzhiyu` 一套，`INLINE_THEMES=['anzhiyu']`，没有风格切换入口，只有页脚的明暗三档。`x_theme` 这个键早就没有写入方了——它只被读，不被写。一个只被读的旧键，却能把整站带进没有样式的状态，这本身就是该删的东西。

## 二、拆掉的到底是哪一步

把原来的表达式拆开看，它做了四件事：

| 片段 | 作用 | 现在还需要吗 |
|---|---|---|
| `pv` | `?theme=<id>` 临时预览 | 保留，调试入口 |
| `t=localStorage.getItem('x_theme')` | 读本地主题偏好 | **删**，已无写入方 |
| `g.theme` | 服务端下发的站点当前主题 | 保留，主题唯一真源 |
| `ids.indexOf(t)<0 → g.theme` | 用随 HTML 缓存的名单校验偏好 | 不再需要——偏好已不存在 |

删掉第二行之后，第三行和第四行的关系也变了：`ids` 现在只服务于 `pv` 的预览校验，不再参与决定常规访问的 `data-theme`。这意味着即便某份 stale HTML 里的白名单还是九套时代的老名单，它最多影响一个显式输入的 `?theme=`——那是用户当场敲的，不是历史残留，误判了刷新一次就没了。

值得单独说的是兜底值从 `'paper'` 变成了 `'anzhiyu'`。九套时代默认主题是纸韵，现在的站点默认只有安知鱼。旧代码在 `g.theme` 缺失时把 `data-theme` 写成 `paper`，而主表里早就没有 `paper` 的变量块；这又是一处「代码还在，样式已删」的错位。新值直接写死当前主题，和 `SITE_THEME` 同源。

## 三、一个被引爆的旧指纹

改完跑 `npm test`，挂在一个看似无关的地方：

```text
AssertionError [ERR_ASSERTION]: 服务端引导脚本缺 localStorage.getItem('x_theme')
    at scripts/test-admin-nav.mjs:204
```

`test-admin-nav.mjs` 拿 `"localStorage.getItem('x_theme')"` 当**指纹**，判断主题引导脚本有没有被注入到统计页和健康检查页。脚本里删掉了这句，指纹自然就断了——功能没坏，是断言认错了标记。

这类断言有个通病：它检查的是「实现长什么样」，不是「行为对不对」。实现一改，它就红，红得毫无信息量。修法是把指纹换成同样必备、且这次没被删的 `localStorage.getItem('x_mode')`——明暗三档还在三页生效，拿它当标记既准确又稳定。第 7 节那段注释也一并改掉，否则下一个人会照着「首帧前读 localStorage 偏好」的旧描述，把 `x_theme` 再加回来。

同一处逻辑在 `scripts/shot-audit.mjs` / `scripts/shots.mjs` 里还有 `setItem('x_theme','paper')`，是截图脚本模拟主题用的。现在写了也没人读，但无害，留着不动——删它属于另一件事，不该混在这次改动里。

## 四、断言怎么锁

新增 `scripts/test-theme-contract.mjs` 的 `TC-48`，三条判据：

```js
t('TC-48 [P-148] 引导不读 x_theme，陈旧主题 id 无法复活', () => {
  assert.doesNotMatch(THEME_BOOT, /getItem\(\s*['"]x_theme['"]\s*\)/,
    '引导脚本又读 x_theme 了：旧 id 会随 stale HTML 复活');
  for (const stale of ['tessera', 'paper', 'ink', 'zzzz']) {
    const { attrs, created } = boot({ x_theme: stale }, '', siteDefaults);
    assert.equal(attrs['data-theme'], DEFAULT_THEME, `陈旧主题 id ${stale} 不应改写 data-theme`);
    assert.equal(created.length, 0, `${stale} 不该触发独立主题 CSS 请求`);
  }
  const dark = boot({ x_theme: 'paper', x_mode: 'dark' }, '', siteDefaults);
  assert.equal(dark.attrs['data-mode'], 'dark', 'x_mode 是真功能，必须继续生效');
});
```

第一条守源码，后两条守行为。第三条是专门留的反向闸门——如果哪天有人图省事把整个 `try{...}catch` 一起删了，`x_mode` 会跟着没了，页脚的明暗三档在三页之间跳回系统色，那就是另一个「别的页黑、这三页白」。

改坏验证做了两遍：把 `x_theme` 读取恢复，TC-48 立刻红（47 通过 1 失败）；还原，48 通过 0 失败。全量 `npm test` EXIT 0，`check:browser` 22 通过 0 失败。

## 五、剩下的架构遗留

这次拆的是本地入口，**服务端入口还在**：`__THEME_IDS__` 和 `__THEME_DEFAULT__` 仍然是内联脚本的一部分，随 HTML 一起进边缘缓存。如果哪天服务端真的换了站点主题，老 HTML 里的 `g.theme` 仍是旧值，会重新带出一套不匹配的 `data-theme`。当前站点主题固定、不提供切换入口，所以这个窗口暂时打不开。

彻底解的方向是把主题专属规则从 `[data-theme="anzhiyu"]` 选择器里提出来，变成 `:root` 上的基准样式——CSS 不再依赖 `data-theme` 属性的值，HTML 再旧也只有一个渲染结果。那要动整张主样式表的结构，还要重跑 SRI、体积预算和全部视觉断言，属于单独的一次大改。记在 P-148 里，这次没做。

## 六、复现条件与验证

要复现修复前的现象：

1. 让浏览器 `localStorage.x_theme` 存一个已下架 id，比如 `tessera`；
2. 让服务端下发一份白名单仍含 `tessera` 的旧 HTML（把 `stale-while-revalidate` 暂时调回大值，或直接用那份 HTML 文件起本地服务）；
3. 刷新首页，看 `getComputedStyle(document.querySelector('main.home .picks')).display`——`block` 是降级态，`none` 才是正常。

修复后第 1 步失效：不管 `x_theme` 存什么，脚本都不读它。TC-48 用 `node:vm` 的沙箱直接跑 `THEME_BOOT`，把四个陈旧 id 逐个塞进模拟的 `localStorage`，这是不需要真浏览器就能锁住回归的路径。
