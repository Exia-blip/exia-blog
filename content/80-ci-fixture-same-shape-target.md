## 结论

`check:browser` 里有一条断言验「主题降级时 `.picks` 会显形」。它上线当天在真浏览器里改坏 CSS 验证过——把 `:root[data-theme="anzhiyu"] main.home .picks{display:none}` 改成 `display:block`，断言立刻红；把 `data-theme` 注入改成不存在的值，两条判据一起红。可第二天 CI 还是红了，报的是同一个 `.picks`：

```text
FAIL  .picks 被主题规则隐藏（absent）
```

不是规则失效，是**元素根本不在**。线上首页有那三篇精选文章，CI 夹具只灌了 `ci-fixture` 和 `ci-plain`，`picksHtml([])` 返回空串，DOM 里没有 `.picks`，`getComputedStyle` 自然拿不到东西。

修法不是放宽断言，是在元素缺失时往 `main.home` 注入一个**同形靶子**再量。验的还是那条 CSS 规则作用，主题真降级时靶子照样显形。

## 一、断言验的和夹具给的，不是同一个东西

这条断言最初是这么写的：

```js
const picks = document.querySelector('main.home .picks');
return { picksDisplay: picks ? getComputedStyle(picks).display : 'absent' };
// ...
report('P-148', `.picks 被主题规则隐藏（${r.picksDisplay}）`, r.picksDisplay === 'none');
```

设计意图很清楚：`none` 是正常，`block` 是降级。它确实是降级态的单点判据——[打开正常、刷新就乱](/p/stale-html-two-sources)那篇把整条链拆过，`.picks` 就是那张 `01/02/03` 文字列表，靠这一行 CSS 藏着。

问题出在 "DOM 里有 `.picks`" 这个**没写出来的前提**。首页渲染模板里，精选区的内容来自一个固定清单：

```js
const PICKS = ['success-but-not-through', 'three-layer-cache', 'pjax-hidden-target'];
```

三篇 slug 任一不在库里，或夹具没灌，那段 HTML 就是空串。CI 的 D1 夹具只有两篇测试文，`PICKS` 一篇都不匹配 → `picksHtml([])` → 空 → 没有元素 → `picksDisplay='absent'` → 断言红。

这和[隐藏链接导致 Pjax 点不动](/p/pjax-hidden-target)是同一类问题：那次断言按 DOM 顺序挑了个 `a.pick`，元素在但尺寸 0×0，Puppeteer 点不了；这次元素压根不在。两次都不是页面错了，是**断言假设「线上有的东西，夹具里也有」**。

## 二、注入同形靶子

修法在断言侧，和 Pjax 那次的处理同构：

```js
let picks = document.querySelector('main.home .picks');
let picksInjected = false;
if (!picks) {
  const home = document.querySelector('main.home');
  if (home) {
    picks = document.createElement('section');
    picks.className = 'picks';
    picks.innerHTML = '<div class="picks-kicker"></div>';
    home.appendChild(picks);
    picksInjected = true;
  }
}
```

关键是**同形**：靶子的 class 和结构足以让 `:root[data-theme="anzhiyu"] main.home .picks{display:none}` 这条选择器命中，又能被 `getComputedStyle` 量出 `display`。它不模拟内容，只模拟「选择器需要的那个元素」。

注意靶子只在元素缺失时注入。线上三篇精选都在，用真实元素量；CI 夹具缺，用靶子量。两条路径验的是同一条 CSS 规则，不是两份不同的判据。`picksInjected` 一并返回，方便排查时区分这次量的是真实节点还是补的靶子。

## 三、为什么不放松判据

面对 `absent`，最省事的改法是：

```js
r.picksDisplay === 'none' || r.picksDisplay === 'absent'
```

一行就能让 CI 变绿，但它把断言变成了**空集恒真**——元素不在也算通过，等于这条判据在夹具环境里彻底失效。下次 CSS 真被改坏，CI 不会告诉你。

注入靶子的做法保留了判据的严格性：

| 场景 | 元素来源 | 正常态 | 降级态 |
|---|---|---|---|
| 线上 / 夹具齐全 | 真实 `.picks` | `none` | `block` |
| CI 夹具缺精选 | 注入的靶子 | `none` | `block` |

两种来源下，降级都能被抓到。这才是「判据不放松」的意思——不是把通过条件写死，而是保证失败条件在每条路径上都成立。

之前整理过三种典型的假绿：空集恒真、判据更弱、判据输入是它自己那一步的产物。这次如果选了 `|| 'absent'`，就正好踩中第一种——元素不在也算通过，和空集恒真一模一样。

## 四、CI 自己把它修了

这条修复的 commit 不是我手工提交的：

```text
71adc9f fix: 自动修复 CI [P-148] .picks 判据——CI 夹具无精选文章致元素 absent，注入同形靶子验 CSS 关系
Author: Exia <exia@users.noreply.github.com>
```

仓库挂着每小时跑一次的自动化：读 GitHub Actions 的失败日志 → 分清「判据错」还是「真 bug」→ 修 → `npm test` + `check:browser` → commit + push，但**不部署、不发版**。这次它判成判据错，因为失败项是 `absent` 而不是 `block`，且线上同样的断言是绿的。

这个分工是故意的：CI 红属于工具链故障，不该等人肉发现；但发版是有副作用的动作，必须留给人。自动化修完只提交，部署闸门照旧由 `npm run deploy` 走完整流程。

## 五、复现条件与验证

复现修复前的红：

1. 让本地 D1 夹具只含 `ci-fixture` / `ci-plain`，不包含 `PICKS` 三篇；
2. 跑 `CI_PORT=<空闲> npm run check:browser`；
3. 看 CSS 基线那组报 `FAIL .picks 被主题规则隐藏（absent）`。

修完后同样条件下全绿。反向验证也做过——把 CSS 规则改成 `display:block`，注入靶子照样报 `block`，断言红；这说明靶子不是摆设。

真正需要小心的不是这次红，而是**下次别把它改回去**。判据注释里写清了「验的是 CSS 规则生效，不是夹具恰好有那三篇文章」，就是给后来者留的刹车。
