## 结论

一条真浏览器断言稳定报 `Node is either not clickable or not an Element`，我第一反应是页面真有一层东西挡住了链接——遮罩、粘性导航、动画未完成，这类原因我全查了一遍，没有一个成立。

真正的靶子根本不在视口里。断言脚本按 DOM 顺序挑「第二篇站内文章链接」当点击目标，第一个命中的是 `a.pick`——「先读这三篇」精选区块里的卡。而这套主题（anzhiyu）的首页把那块整个藏了：`:root[data-theme="anzhiyu"] main.home .picks { display: none; }`。隐藏元素的 `getBoundingClientRect()` 是 0×0，Puppeteer 面对一个没有尺寸的点，只能报「不可点击」。

也就是说：**不是页面挡住了链接，是断言挑了一个看不见的链接**。页面按设计隐藏那块，没错；错的是断言脚本假设「DOM 里有 href 就等于用户能点到」。

修法只在断言侧：选靶时加一条 `getBoundingClientRect()` 宽高都大于 0 的过滤。改完 Pjax 20 条断言全绿，`npm run check:browser` 第一次整体退出 0。

按项目规矩做了反向验证——把过滤去掉，原失败立刻复现（EXIT=1）；加回来，全绿。判据确实抓得住这个 bug，不是写了个恒真的摆设。

这条值得单独写一篇，因为「现象像 A、根因在 B」是最难靠搜索定位的一类：错误信息把人往「遮挡」上引，而真相在「选靶」里。同一形态的另一例是[手机卡片改版里的三次假绿](/p/mobile-card-judgment)——判据量的不是意图，是结果。

## 一、报错现场：为什么说它长得像遮挡

失败信息是 Puppeteer 的 `page.click` 抛出来的：

```text
Error: Node is either not clickable or not an Element
```

这句话的措辞有很强的误导性。「not clickable」在直觉上等于「被挡住了」——有元素压在上面、有 `pointer-events: none`、有半透明蒙层。我按这个方向查了十几分钟：

| 怀疑对象 | 查法 | 结果 |
|---|---|---|
| 粘性导航盖住目标 | 量 `document.elementFromPoint()` | 命中的是别的卡，不是导航 |
| 页面滚动位置不对 | 手动 `scrollIntoView()` 再点 | 依旧失败 |
| 动画未结束、元素在移动 | 关掉过渡再点 | 依旧失败 |
| 元素在视口外 | 读 `getBoundingClientRect().top` | 是个负数（在视口上方） |

第四条其实已经接近真相了，但我当时把它理解成「需要滚过去」，而不是「这块根本不该出现」。差一层。

失败点是 `scripts/check-pjax.mjs` 里动态选出来的第二篇文章链接。断言要验的是 Pjax 的一个边界：注册了 Service Worker 之后，点击站内文章应该走 `fetch` 而不是整页导航。它需要两个靶子——A 是当前页，B 是另一篇文章。A 写死成 CI 夹具里的 `/p/ci-fixture`，B 则是从首页现取的。

## 二、先证明不是自己改坏的

上一步我刚改过首页四组配色的 CSS。样式改动有可能改变布局、进而改变可点击性，所以先排除这个变量。

做法很直接：把 CSS 三个产物 `src/style.css` / `public/style.css` / `src/assets.gen.js` 用 `git stash` 临时撤掉，在改动前的基线上重跑同一条断言。

```bash
git stash push -m css-converge-temp -- src/style.css public/style.css src/assets.gen.js
npm run check:browser
git stash pop
```

基线同样稳定复现。这一步只说明「不是这轮 CSS 引入的」，还不等于「不是页面的问题」——可能是一个更早就存在的页面 bug。所以我继续往下挖，而不是在这里停手说「历史遗留、先不管」。

后来复盘时我在这一点上给自己记了一笔：上一轮结束时我确实停在「基线也红 → 非本次引入 → 留给自动修复」就收工了。老板让再查一次，才定位到根因。**「不是我引入的」和「不用修」是两句话**，前者是归因，后者是决策，不能划等号。

## 三、靶子是怎么选出来的

看断言脚本的选靶逻辑（改动前）：

```js
B = await page.evaluate((a) => {
  const link = [...document.querySelectorAll('a[href^="/p/"]')].find(
    (el) => el.getAttribute('href') !== a && !el.getAttribute('href').includes('?')
  );
  return link ? link.getAttribute('href') : '';
}, A);
```

意图很清楚：从首页所有指向 `/p/...` 的站内链接里，挑一个不是 A、且不带 query 的。这个「动态挑靶」本身是上一轮修过的——CI 夹具库只有两篇文章，本地库有从线上导进来的 51 篇，写死 slug 会在夹具上找不到链接，和 `?page=2` 那类问题同族。

问题出在 `querySelectorAll` 不筛可见性。它按 DOM 顺序返回**所有**匹配元素，包括被 CSS 藏起来的。而首页 DOM 顺序里，排在最前面的 `/p/` 链接恰好是精选区块 `a.pick`。

我在浏览器里把选中的靶子的真实状态打出来：

```js
const info = await page.evaluate((b) => {
  const all = [...document.querySelectorAll('a[href="' + b + '"]')];
  return all.map((el) => {
    const r = el.getBoundingClientRect();
    return {
      rect: [r.x | 0, r.y | 0, r.width | 0, r.height | 0],
      display: getComputedStyle(el).display,
    };
  });
}, B);
```

结果是 `rect: [0, 0, 0, 0]`。宽高都是 0。

## 四、0×0 从哪来：主题把精选块藏了

沿着父链往上量，原因一眼可见：

| 层级 | 类名 | display | 尺寸 |
|---|---|---|---|
| 链接 | `a.pick` | inline | 0×0 |
| 父容器 | `.picks` | **none** | 0×0 |
| 祖先 | `main.home` | block | 正常 |

根因在 `src/style.css`：

```css
/* 精选条是本站自己的入口，demo 没有；首屏要让卡片直接接分类条 */
:root[data-theme="anzhiyu"] main.home .picks { display: none; }
```

这套主题走的是安知鱼 demo 的首页形态——大封面在上，分类条紧接卡片，「先读这三篇」那块 demo 里没有，所以本站把它藏了。这是**刻意的设计**，不是漏写的样式。

于是链条完整了：

1. 断言用 `querySelectorAll` 按 DOM 顺序选靶，不选可见的；
2. 第一个 `/p/` 链接在 `.picks` 里；
3. `.picks` 被主题设为 `display: none`；
4. 隐藏元素没有布局盒，`getBoundingClientRect()` 返回 0×0；
5. `page.click` 找不到可点的区域，抛出「not clickable」。

错误信息说「不可点击」，字面没错——0×0 的元素确实不可点击。它没说的是「因为它是隐形的」，这才是我需要知道的部分。

## 五、修断言，不修页面

页面不用改。改的是断言脚本的选靶条件：

```js
B = await page.evaluate((a) => {
  const link = [...document.querySelectorAll('a[href^="/p/"]')].find((el) => {
    if (el.getAttribute('href') === a || el.getAttribute('href').includes('?')) return false;
    const r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0;
  });
  return link ? link.getAttribute('href') : '';
}, A);
```

只多了一件事：用 `getBoundingClientRect()` 的宽高过滤掉没有布局盒的元素。

为什么用 `getBoundingClientRect()` 而不是别的判据？几个候选：

| 判据 | 能不能挡住这个 bug | 问题 |
|---|---|---|
| `offsetParent !== null` | 能 | `position: fixed` 元素返回 null，会误杀合法靶子 |
| `getComputedStyle(el).display !== 'none'` | 能 | 只看自身，父级 `display:none` 时子元素 computed display 仍是原值，挡不住 |
| `getBoundingClientRect()` 宽高 > 0 | 能 | 旋转元素需小心，但本站文章卡没有旋转 |

第三条直接对应 Puppeteer 能不能点到——它点的是布局盒，不是 CSS 属性。判据和动作在同一层，这是选判据时最该优先的标准。

改完重跑：

```bash
node scripts/check-pjax.mjs http://127.0.0.1:8788
```

Pjax 20 条断言全绿，EXIT=0。

## 六、反向验证：把过滤去掉，看它红

项目有条规矩：新断言或改断言，先改坏看它红，再改回看它绿。只验「改完是绿的」不够——一个恒真的判据改完也是绿的。

我把过滤条件临时替换成 `return true`：

```js
// 临时改坏：不去重、不筛可见性
return true;
```

重跑，原来的失败立刻回来，EXIT=1，报的还是 `not clickable`。然后把备份的修复版拷回去，再跑一次，20 条全绿。

一红一绿之间只差那两行过滤。这证明判据真的在守「靶子必须可见」这件事，而不是碰巧通过了。

跑全量回归收尾：

| 命令 | 结果 |
|---|---|
| `npm test` | EXIT 0 |
| `npm run check:browser` | EXIT 0（首次整体通过） |

修复以 `01dbcf1` 提交并推送，未部署、未发版。

## 怎么自己验一遍

复现和验证这条，最小步骤如下。

1. **起本地服务**（Pjax 断言需要真浏览器 + Service Worker，静态检查验不了）：

   ```bash
   cd exia-blog
   npx wrangler dev --port 8788 --local
   ```

2. **确认靶子问题是可见性，不是遮挡**。在浏览器控制台里列出首页所有 `/p/` 链接的尺寸，看有没有 0×0 的：

   ```js
   [...document.querySelectorAll('a[href^="/p/"]')]
     .filter(el => {
       const r = el.getBoundingClientRect();
       return r.width === 0 || r.height === 0;
     })
     .map(el => ({ href: el.getAttribute('href'), cls: el.className }));
   ```

   在 anzhiyu 主题下，这里会列出 `a.pick` 及其 `/p/` 路径。

3. **跑断言**：`node scripts/check-pjax.mjs http://127.0.0.1:8788`，应全绿。

4. **反向验证**：把 `scripts/check-pjax.mjs` 选靶回调里的宽高过滤改成 `return true`，重跑，应复现 EXIT=1 和 `not clickable`。改回后复跑应全绿。

5. **全量回归**：`npm test && npm run check:browser`，两条都应退出 0。

一个提醒：`check:browser` 需要本地服务在 8787/8788 之一，且无头 Chrome 的默认 `prefers-reduced-motion` 是 `reduce`——这条不影响本断言，但会误伤过渡动画类的检查，遇到「动画没触发」的假红时先想到它。

#cloudflare #workers #debugging #javascript
