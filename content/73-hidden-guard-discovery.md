## 结论

一张按类名列的 hidden 兜底清单，查了两轮、14 条规则全绿，编辑器里的空头像照样露在外面。原因不是规则写错，是**这张清单从源头就装不下那个元素**——`<img id="ava-img" alt="" hidden>` 没有 class，只有 id。按 `grep 类名` 盘点的方法，它根本不会出现在表里。「14 条都有兜底」这句话对它是个无效命题。

实测现象很具体：52×52 的 `.ava-drop` 网格里，那张本该隐藏的空 img 占掉第一行 50×16，「＋」号被顶到 y=25，而居中位置应该是 y=17。改完之后 `display: none`、`＋` 回到 y=17。

我把「手写类名登记表」整个换成了一个脚本 `scripts/hidden-guard.mjs`。它不再问「哪些类名要兜底」，而是自动发现「哪些元素靠 `hidden` 属性切换」，从两个通道扫：

| 通道 | 发现什么 | 例子 |
|---|---|---|
| A：HTML 字面量 | 标记里写死的 `hidden` 属性 | `<img id="ava-img" hidden>` |
| B：JS 切换点 | `x.hidden = false` 这类赋值，回溯到 `$('id')` / `getElementById` / `querySelector` / `createElement+className` | 搜索清空按钮 |

发现之后不是无脑补规则，而是按**选择器命中 + CSS 权重**判断：作者样式给元素写的 `display` 权重必须大于等于 UA 的 `[hidden]`（0,1,0）才会顶掉它。`img{display:block}` 权重 0,0,1，压不住，不用补；`.ava-drop img` 权重 0,1,1，压得住，必须补。权重不够的不补——CSS 预算只剩三位数，多补一条是真金白银。

`--check` 挂在 `npm test` 里，有缺口就 exit 1。改坏复验过：删掉 `.ava-drop [hidden]`，脚本报「补 `#ava-img[hidden]`」并退出 1；恢复即绿。

## 一、假绿的形状：判据的作用域小于事实的作用域

这个 bug 最值得写下来的不是修法，是它的形状。

我原来的方法是：

1. `grep -rn '\.hidden' public/ src/` 找出所有跟 hidden 相关的类名；
2. 按类名分组，逐个回查主表 CSS 有没有对应的 `[hidden]{display:none}` 兜底；
3. 14 条全有，判据绿。

三步都做对了，结论却是错的。错在第 1 步的作用域：`grep 类名` 只能看见**有类名**的元素。`#ava-img` 只有 id，从清单的最源头就不存在。

这类假绿和之前写过的[「断言从来没执行过」](/p/ghost-green-assertions)不是一回事。那里是异步 rejection 被同步 catch 吞了，断言压根没跑；这里是断言跑了、也绿了，但它检查的集合比真实集合小。**全绿只等于「我查过的那部分绿」**，而不等于「全站绿」。

判断一个自动检查有没有这个毛病，只需问一句：它的输入集合是怎么来的？如果是「某类名/某前缀/某模式的元素」，那么不符合这个模式的元素天然是盲区。真要覆盖全集，输入得来自更宽的事实源——DOM 属性、JS 读写点，而不是命名约定。

## 二、现象：为什么一张空图片会把「＋」顶下去

先看用户看到的东西。编辑器里的头像上传区 `.ava-drop` 是 52×52 的网格，中间一个「＋」。按设计，未上传时那张 `<img id="ava-img" hidden>` 应该是隐藏的。

实测：

| 状态 | `hidden` 属性 | computed `display` | 「＋」的 y 坐标 |
|---|---|---|---|
| 修前 | true | `block` | 25 |
| 修后 | true | `none` | 17 |

`hidden` 属性明明在，为什么 `display` 还是 `block`？因为 CSS 里写了：

```css
.ava-drop img { display: block; }
```

UA 样式表里的 `[hidden] { display: none }` 权重是 (0,1,0)，而 `.ava-drop img` 是 (0,1,1)——作者样式权重更高，把 UA 的隐藏规则顶掉了。属性还在，效果没了。这是 `hidden` 最隐蔽的失效方式：DOM 里看属性是对的，渲染出来却是可见的。

## 三、通道 A：从 HTML 字面量发现

第一个通道直接解析 HTML 标记里的 `hidden` 属性，不管元素有没有 class、叫什么名字：

```js
// 概念示意：脚本实际用 parseHtml 提取带 hidden 的起始标签
const re = /<([a-z][\w-]*)\b([^>]*)>/gi;
// 检查属性串里有没有独立的 hidden 单词，命中就记录标签名 + id + class
```

这一步能捞到 `#ava-img` 这类「只有 id、写死 hidden」的元素。它也是数量最多的一类——编辑器头像、搜索清空按钮、各种占位提示，都是模板里写死 `hidden`、JS 里改属性。

为什么不用 `document.querySelectorAll('[hidden]')` 在浏览器里跑？因为这是个静态检查，挂在 `npm test` 里，没有浏览器环境。脚本读的是源文件文本，用正则解析标记。这带来一个取舍：它看不见 JS 动态创建、运行时才加上 `hidden` 的元素——那部分交给通道 B。

## 四、通道 B：从 JS 切换点回溯

第二个通道扫 `.hidden =` 赋值。但光找到赋值语句还不够，得知道它操作的是哪个元素：

```js
x.hidden = false;
```

`x` 是什么？脚本做变量回溯，认四种来源：

| 来源写法 | 解析出的目标 |
|---|---|
| `$('id')` / `getElementById('id')` | `#id` |
| `querySelector('.cls')` | `.cls` |
| `querySelectorAll('.cls')` | `.cls`（批量） |
| `createElement('div')` + `el.className = 'x'` | `.x` |

回溯不出来的归到「未定位」，只提示、不判红。它们大多是业务对象的字段（`d.hidden = checked`），不是 DOM 元素——强行把它们当元素处理会造出一堆假红。

这个通道补上的是「模板里没有 hidden、靠 JS 切换」的元素。举个典型：某个提示条默认显示，点「知道了」之后 `tip.hidden = true`。模板里搜不到 `hidden` 字面量，通道 A 会漏，通道 B 能抓到赋值点。

## 五、判定：权重，不是「看到 hidden 就补」

发现元素之后，脚本不直接补规则——那会让规则数爆炸，还会撞上 CSS 预算。判定分两步：

1. **选择器命中**：主表里有没有 `display` 声明命中这个元素；
2. **权重比较**：这条声明的权重是否 ≥ UA 的 `[hidden]`（0,1,0）。

只有「命中且权重更高」才补。权重算法按 CSS 规则来：id 计 (1,0,0)，class/属性/伪类计 (0,1,0)，元素/伪元素计 (0,0,1)。

用 P-145 里的两个真实例子：

| 作者样式 | 权重 | 能否顶掉 `[hidden]` | 是否补 |
|---|---|---|---|
| `img { display: block }` | (0,0,1) | 不能 | 不补 |
| `.ava-drop img { display: block }` | (0,1,1) | 能 | 补 `.ava-drop [hidden]` |

补的时候提高特异性，让兜底规则压过那条 `display`：

```css
.ava-drop [hidden] { display: none; }
```

(0,1,1) 对 (0,1,1)，同权重时后写的胜出——所以脚本把补出来的规则统一放在文件**末尾**的标记区里。标记区是整块重写的，手改会被下次 `--fix` 覆盖：

```css
/* @hidden-guard begin —— 由 scripts/hidden-guard.mjs 生成，手改会被下次 --fix 覆盖 */
/* @hidden-guard end */
```

## 六、脚本怎么用

三种模式，对应三种场景：

```bash
node scripts/hidden-guard.mjs             # 体检 + 报告，不改文件
node scripts/hidden-guard.mjs --fix       # 自动补规则并重建 SRI
node scripts/hidden-guard.mjs --check     # CI：有缺口就 exit 1
node scripts/hidden-guard.mjs --verbose   # 连判定为「安全」的也逐条列出
```

`--fix` 会重建 SRI，这点很重要：补规则改的是 `public/style.css` 或主表产物，SRI 哈希必须跟着变，否则 integrity 拦掉新 CSS、整站无样式。

`--check` 挂在 `npm test` 里：

```json
"test": "... && node scripts/hidden-guard.mjs --check && ..."
```

它守的是「当前所有靠 hidden 切换的元素都有兜底」这件事。以后谁给某个带 `hidden` 的元素配了 `display`，`npm test` 当场红，不用等到有人在编辑器里发现那张空图片又露出来了。

## 七、改坏复验

新判据要验它真能抓 bug，不能只看绿。做法是人为制造缺口：

1. 从主表删掉 `.ava-drop [hidden]` 这条规则；
2. 跑 `node scripts/hidden-guard.mjs --check`；
3. 预期输出报出需要补的 `#ava-img[hidden]`，退出码 1；
4. 恢复规则，再跑，退出码 0。

我按这个流程过了一遍，红绿都符合预期。这条也算回答了「怎么证明脚本不是恒真」——它能因为规则缺失而红，说明判据真的在看规则在不在。

顺带一提，这个脚本和 `test-chat-ui.mjs` / `test-lightbox.mjs` 里的几条断言是分工关系：那几条守「`.chat-jump` / `.chat-tip` 上不许写 `display`」这个**前提**，hidden-guard 守「万一写了，兜底还在」这个**结果**。前者让问题不发生，后者让问题发生了也能被自动发现。两层都留着。

## 怎么自己验一遍

1. **体检当前状态**：`node scripts/hidden-guard.mjs --verbose`，逐条看哪些元素被判为安全、哪些需要兜底。

2. **确认盲区元素进来了**：在输出里找 `#ava-img`。它在的话，说明通道 A 的 HTML 属性扫描生效了——这正是旧的手写清单漏掉的那个。

3. **验证 A 通道不依赖类名**：临时给某个 `<img id="x" hidden>` 加上 `display`（不带 class），重跑应报缺口。它能报，说明判据看的是属性和权重，不是类名清单。

4. **改坏复验**：删掉 `.ava-drop [hidden]`，跑 `node scripts/hidden-guard.mjs --check`，应退出 1 并报 `#ava-img[hidden]`；恢复后退出 0。

5. **验 CI 接线**：`grep hidden-guard package.json`，应看到 `--check` 出现在 `test` 脚本里。没接上等于白写——本地能跑、CI 不跑的脚本等于没有。

6. **验 `--fix` 的副作用**：`--fix` 之后要确认 SRI 清单也变了（`src/assets.gen.js` 的哈希更新），否则新 CSS 会被 integrity 拦掉。

#javascript #css #testing #debugging
