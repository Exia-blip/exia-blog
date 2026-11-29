## 结论

我想做的是「桌面展开、手机收起」。这件事在 CSS 里做不到——`<details>` 的开合状态只由 `open` 属性决定，而 CSS 没有「删属性」的能力。`::details-content` 是实验特性，`content-visibility` 管的是渲染不可见、不改开合状态，`display:none` 到正文上则会把内容一起藏掉。

所以只有一条路：模板里写 `<details open>`，然后用一段脚本在窄屏把 `open` 摘掉。三行就够：

```js
const foldEl = document.getElementById('side-fold');
if (foldEl) {
  const mq = matchMedia('(max-width: 1079px)');
  syncFold = () => { foldEl.open = !mq.matches; };
}
```

但「三行 JS」不是这件事的重点。重点是三个约束：为什么模板必须**带** `open` 而不是不带，为什么开合状态要读 `[open]` 属性而不是读高度，以及为什么断点必须和右侧栏下移用的是同一个数。

实测数据：390px 视口下，JS 开着时侧栏占 60px、页面总高 2511px；把 JS 关掉，`open` 回到模板里那个值，侧栏 710px、页面总高 3162px。差 651px，正好是三块内容（作者卡 / 标签 / 最近）加上折叠条之外的全部高度。

## 一、先确认 CSS 真的不行

这不是「CSS 不方便」，是「CSS 没有这个能力」。逐个排除：

| 方案 | 结果 |
|---|---|
| `details:not([open]) { display: none }` 加在 `<details>` 上 | 内容全没了。`display:none` 作用在 `details` 本身，连 `<summary>` 一起消失，等于整块删除 |
| 用 `::details-content` 控制 | 截至 2026 年仍是实验特性，Firefox 与 Safari 未跟进，且它管的是「内容是匿名盒」的渲染，不改开合语义 |
| `content-visibility: hidden` | 只是跳过渲染，内容仍在无障碍树里、`Ctrl+F` 仍能命中，读屏用户会读到一屏看不见的东西 |
| `details > :not(summary) { display: none }` | 缩略图/文本被藏了，但 `<details>` 仍然「开着」，`▾` 不会变成 `▸`，键盘焦点还能进到被藏的链接里 |

第四条最容易被当成答案：它看起来「视觉上收起了」。但它留下三种坏状态——焦点能进不可见区域、`open` 属性在手，任何读角标的逻辑都会判错、打印时内容消失却没有对应的打印规则。

真相很简单：**开合是 DOM 状态，不是样式状态。** CSS 能根据状态画不同的样子（`[open]` 选择器），但不能改状态本身。

## 二、模板必须带 `open`

这一点反直觉：既然手机要「收起」，为什么模板要写「展开」？

因为要照顾脚本没跑起来的那一半。脚本被拦的情况至少有四种，都真实发生过：CSP 配错把内联脚本挡掉、扩展拦了第三方脚本、网络中断只到 HTML、爬虫不执行 JS。

如果模板写成 `<details>`（不带 `open`），那么脚本没跑的时候，手机和桌面**都**是收起的——桌面用户会看到右边只剩一条 50px 的「站点信息」条，正文旁边一片空白，而且他没有任何理由怀疑这是脚本的锅。

如果模板写 `<details open>`，脚本没跑的时候退回的是**改版前的样子**：三块全部展开，长一点，但内容一个字不少。

所以判据不是「默认值该是收起还是展开」，而是「**脚本失效时，最坏的结果是哪一个**」。多滚 651px 是可用性问题，内容不见是内容问题。选前者。

```html
<aside class="home-side">
  <details class="side-fold" id="side-fold" open>
    <summary class="side-fold-bar">站点信息 <i>作者 · 标签 · 最近</i></summary>
    <div class="side-fold-body">
      <!-- 作者卡 / 标签云 / 最近更新 -->
    </div>
  </details>
</aside>
```

`<summary>` 里那行小字（`作者 · 标签 · 最近`）是收起后唯一的线索。没有它，收起状态就是一个写着「站点信息」的灰条，读者不知道里面有什么、也就不会点开。

## 三、断点必须和右侧栏下移共用同一个

本站的侧栏在 1080 以上是正文右边的 300px 列，1080 以下落到正文下方、并排两格。折叠的断点如果和它不一致，就会出现两种荒唐状态：

- 折叠断点写 768：769~1079 之间侧栏已经在正文下方，但仍然全部展开，读者要滚过三块内容才能看到下一页按钮
- 折叠断点写 1200：1080~1199 之间侧栏还在右边那一列里，却被收成一条 50px 的横条，右栏空出 300px

所以两边都用 `1079`。这个数字本身是「1080 减一」，来自容器宽度推导，不是拍出来的；换布局时两个地方要一起改。这条纪律后来写进了断言：侧栏折叠的 `matchMedia` 值和右栏下移的媒体查询必须是同一个数，改一个漏一个会红。

## 四、判据读 `[open]`，不读高度

改完要验证，最直觉的写法是量高度：

```js
// 别这么写
const h = document.querySelector('.home-side').getBoundingClientRect().height;
expect(h).toBeLessThan(100);
```

这条判据会在三种情况下给出错的绿灯：内容是空的时候高度本来就小；图片没加载完时高度是塌的；某个子元素 `position:absolute` 之后高度归零。它测的是「看上去矮」，不是「收起了」。

可靠的判据只有一个：

```js
expect(document.getElementById('side-fold').hasAttribute('open')).toBe(false);
```

`open` 是布尔属性，`el.open = false` 会把它删掉，`hasAttribute` 直接反映 DOM 状态，和布局、字体、图片加载都无关。

本站的折叠断言就是用这条判据做的，并且做了注入验证：

| 注入 | 期望 | 实际 |
|---|---|---|
| 注释掉 `syncFold()` 调用 | 「手机侧栏默认收起」红 | 红 |
| 把 `≤1079` 的 `display:none` 改成 `flex` | 「桌面侧栏不折叠」红 | 红 |
| 把 `foldEl.open = !mq.matches` 改成恒 `false` | 「桌面侧栏不折叠」红 | 红 |
| 断点改 1200（与右栏不一致） | 断点一致性断言红 | 红 |

第三条值得单独说：恒 `false` 在手机上是对的（收起），只有桌面能抓到它。所以一条「手机收起」的断言不够，必须配一条「桌面不收起」。**只测一侧的断言，等于只写了一半。**

## 五、桌面那一侧：`<summary>` 要藏起来

`<details>` 的 `<summary>` 是自带样式的，桌面如果不处理，会在作者卡上方多出一条 50px 的横条。做法是默认 `display:none`，只在窄屏打开：

```css
.side-fold-bar { display: none; list-style: none; }
.side-fold-bar::-webkit-details-marker { display: none; }

@media (max-width: 1079px) {
  .side-fold-bar {
    display: flex; align-items: center; justify-content: space-between;
    min-height: 50px; padding: 0 14px; margin-bottom: 10px;
    border: 1px solid var(--line); border-radius: 10px;
    background: var(--card); box-shadow: var(--shadow);
    font-size: 14px; font-weight: 700; cursor: pointer;
  }
  .side-fold-bar::after { content: "▾"; transition: transform 0.18s ease; }
  .side-fold[open] .side-fold-bar::after { transform: rotate(180deg); }
}
```

两个细节：

`list-style: none` 和 `::-webkit-details-marker` 要同时写。前者管现代浏览器，后者管老版 WebKit，只写一个会在某些 iOS 版本上多出一个小三角。

`cursor: pointer` 在 `<summary>` 上是必要的——桌面浏览器把它当普通文本，鼠标移上去没有手型，读者不会想到可以点。

`▾` 用 `::after` 生成而不是写进 HTML，是因为它纯装饰：`content` 里的字符不进无障碍树，读屏不会念「下三角」。旋转用 `transform` 而不是换字符，是为了让过渡能连起来。

## 六、开合状态还得跟窗口尺寸同步

只在小屏摘 `open` 是不够的。真机最常见的动作是「竖屏看一眼，转横屏接着看」——转过去宽度跨过 1079，`open` 却还停在摘掉的状态，于是桌面布局下侧栏被收成一条。反向同理：桌面缩窗口到手机宽度，三块内容全部摊开、把正文推得很远。

所以要监听：

```js
const mq = matchMedia('(max-width: 1079px)');
const syncFold = () => { foldEl.open = !mq.matches; };
syncFold();                                  // 首帧先对齐
if (mq.addEventListener) mq.addEventListener('change', syncFold);
```

`mq.addEventListener` 前的判断不是防守性编程，是 Safari 13 及更早只支持 `addListener` 的历史包袱。现在可以不加，但加了不会有副作用，成本一个字符。

`syncFold()` 在注册监听前先调一次是关键：`change` 只在**跨过**断点时触发，首帧不会触发。漏掉这一次，手机首屏会闪一下展开态再收起——因为它先按模板的 `open` 渲染，等脚本跑到这一行才收。

## 七、打印：别加第二段 `@media print`

侧栏在打印时本来就要消失，这条规则早在改版前就存在：

```css
@media print { .home-side { display: none !important; } }
```

改折叠时我一度想再加一段 `@media print { .side-fold-body { display: none } }`，理由是「折叠块在纸上也不该展开」。这是错的：`display:none` 已经作用在父级 `.home-side` 上，子元素根本不在渲染树里，再加一段是纯冗余，而且会让打印样式的层数从一段变成两段——下次谁要改打印，得先搞清楚这两段谁压谁。

本站有一条断言专门守这个：全站 `@media print` 段的数量。加第二段会红。

## 八、代价：一个 details 换来 651px

390px 视口下的实测：

| 状态 | `open` | 侧栏高度 | 页面总高 |
|---|---|---|---|
| JS 开 | false | 60px | 2511px |
| JS 关 | true | 710px | 3162px |

60px 里 50px 是折叠条本身，剩下 10px 是外边距。省下 651px，接近两屏。

代价有三个，都得认：

一是**多一次点击**。标签云和「最近更新」在手机上默认藏起来了。这两块在移动端的点击率本来就不高，但「最近更新」是回访读者最常用的入口，藏起来确实损失一点。

二是**多一段必须存在的脚本**。这段脚本是「桌面展开、手机收起」这个需求的唯一实现，删掉它功能就退回「全部展开」。

三是**`<details>` 的可访问性依赖浏览器实现**。`<summary>` 天然可聚焦、Enter/Space 可切换、屏读会念「已折叠/已展开」，这些都不用自己写。但反过来说，如果你的设计需要一个不能聚焦的标题栏，就得自己接管键盘事件——那时已经不该用 `<details>` 了。

## 怎么自己验一遍

| 要验的事 | 怎么做 | 期望 |
|---|---|---|
| CSS 确实关不掉 | 在 DevTools 里给 `<details>` 加 `display:none` | 连 `<summary>` 一起消失，不是「收起」 |
| 模板带 `open` | `curl -s https://<你的站>/ \| grep -o '<details[^>]*>'` | 看到 `class="side-fold" ... open` |
| 手机收起 | 390px 视口，控制台跑 `document.getElementById('side-fold').hasAttribute('open')` | `false`；侧栏高约 60px |
| 桌面不收起 | 1440px 视口重复上一条 | `true`；`<summary>` 计算值 `display: none` |
| 脚本失效的降级 | DevTools 里禁用 JS 再刷新（或 `curl` 后自己数三块内容） | 三块全展开，内容不缺 |
| 跨断点同步 | 从 390px 拖到 1440px | `open` 变 `true`，不需要刷新 |
| 打印不受影响 | 打印预览 | 侧栏整块消失，且 `@media print` 段没有变多 |
