## 结论

改完 Service Worker 注册逻辑，跑 `npm run check:browser`，**11 组断言全红**，包括我一个字都没碰过的顶栏换行、搜索高亮、评论折叠、音乐球、聊天室。

第一反应是「改坏了」。但如果一个改动能把顶栏、搜索、评论同时搞崩，那它早就不是「一个改动」了。

真正的原因是端口：`check:browser` 默认起本地 Worker 在 `127.0.0.1:8788`，而这台机器上 8788 已经被**另一个工作区**的 `workerd` 占着，8899 被一个 `mock-upstream.mjs` 占着。测试脚本起不来自己的服务，断言就全跑到了别人的站上——那个站是 Hugo 构建的，`canonical` 写着 `blog-err.pages.dev`，样式表是 `/scss/style.min.982ea4cc….css`。

判据只有一条：**全组同时红，且红的组里包含未改动的功能 → 先查端口，别查代码。**

## 一、全红的样子

失败清单长这样：

```text
FAIL  Service Worker 注册成功      15s 内没 ready
FAIL  作用域覆盖全站
FAIL  脚本地址是 /sw.js
FAIL  已接管当前页（controller 存在）    controlled=undefined
FAIL  预缓存里有 style.css          共 0 条
FAIL  断网后仍能打开（命中缓存页）           net::ERR_INTERNET_DISCONNECTED
...
✗ 10 项 Service Worker 断言失败

失败 8 组：顶栏不换行 / 搜索高亮 / 空结果 / 评论 / 阅读百分比 /
         代码横滚 / CSS 基线 computed style / DOM 基线 / Pjax /
         音乐球 / 聊天室 / Service Worker
```

`check:browser` 一共 11 组，红了 8 组，其中 5 组报「跳过」或者内部崩溃。剩下的 computed style 基线的输出是这样的：

```text
[首页] http://127.0.0.1:8788/
pass  [P-016] body 背景不透明（rgb(245, 245, 250)）
FAIL  [P-016] h1 字号 16px ≥ 24px
FAIL  [P-016] --accent 有值（空）
FAIL  [P-016] 主样式表已加载（0 张）
```

`--accent` 是空、主样式表 0 张 —— **我的站上不可能出现这种情况**：整个 `style.css` 的第一段就是 `:root` 里的变量表，`--accent` 空意味着 CSS 压根没加载。而 `body` 背景又有值 `rgb(245, 245, 250)`，说明 CSS 加载了，只是不是我的那份。

## 二、为什么不怀疑端口

因为报错长得太像真问题。`Cannot read properties of null (reading 'querySelectorAll')`、`Waiting failed: 15000ms exceeded` —— 这些都指向「选择器找不到元素」，第一反应自然是模板变了或者 DOM 结构不对。

而且 `check:browser` 前面几步是成功的：

```text
[1/3] 灌夹具 → 本地 D1
建表（schema.sql）…
🚣 33 commands executed successfully.
[2/3] 起 wrangler dev :8788
[3/3] 跑 11 组断言
```

`wrangler dev` 那行打出来了，看起来服务起来了。实际上它没能占用 8788（端口被占），但脚本没有检查这一条，接着就跑断言，连到了别人的服务。

这就是「流水线看起来成功了」的经典形态：每一步都打印了，没有一步验证「我起的服务真的是我的」。

## 三、证据：两个进程

`curl` 一下 8788 返回的是什么：

```bash
curl -s http://127.0.0.1:8788/ | head -c 400
```

```html
<!doctype html><html lang=zh-CN dir=ltr><head><meta charset=utf-8>
<meta name=description content="逆向分析、二进制与协议拆解、Cloudflare 部署和硬件折腾的实操笔记…">
<link rel=canonical href=https://blog-err.pages.dev/>
<link rel=stylesheet href=/scss/style.min.982ea4cc3157ddfa4510fa89835a3b2c469cf86ff4cc617a6b2deefa58e570ea.css>
...
<meta name=generator content="Hugo 0.171.2">
```

Hugo 0.171.2、`/scss/style.min…css`、`canonical` 指 `blog-err.pages.dev`。**这不是我的站。**

查端口归属：

```powershell
Get-NetTCPConnection -LocalPort 8788 -State Listen |
  Select-Object -ExpandProperty OwningProcess |
  ForEach-Object { Get-CimInstance Win32_Process -Filter "ProcessId=$_" }
```

```text
ProcessId   : 16672
Name        : workerd.exe
CommandLine : ...\2026-12-08-20-28-58\blog\comments\node_modules\@cloudflare\workerd-windows-64\bin\workerd.exe
              serve --binary --experimental --socket-addr=entry=127.0.0.1:8788 ...
```

另一个工作区（`2026-12-08-20-28-58/blog/comments`）的评论系统 dev server，一直挂着没关。

8899 同理，占用者是一个 `mock-upstream.mjs`。我尝试换到 8899 重跑，结果更隐蔽：`curl` 返回的不是 HTML，是

```json
{"method":"GET","pathname":"/","search":"","body":"","headers":{...}}
```

一个转发回显服务。断言拿到这个 JSON，于是 `document.querySelectorAll` 全是 `null`。

第三次换到 9123（先确认空闲），全绿：

```text
pass  Service Worker 注册成功
pass  建了带版本号的 exia- 缓存         exia-02a138fe-dc9b-4105-8e2f-a3b01a38
pass  预缓存里有 style.css          共 15 条
pass  断网后仍能打开（命中缓存页）           status=200 len=36927
全部通过
```

## 四、判据：全组同时红

这次排查值得固化的不是「用 9123」，而是一条判断顺序：

```text
1. 红的组里有没有我这次没改动过的功能？
   ├─ 有 → 极可能不是代码问题，先验证「测试连到的是不是自己的服务」
   └─ 没有 → 按正常怀疑链走
2. 快速验证：curl 首页，看 title / canonical / 样式表路径是不是自己的
   ├─ 不是 → 端口冲突或服务未启动，换端口重跑
   └─ 是   → 回来查代码
```

第 2 步的判据要选**只有自己站才有的东西**。`<title>` 不够（大家都有），`--accent` 变量、`/style.css?v=` 这种内容哈希链接、CSP nonce 才是自己的指纹。

我这轮选的是最省的一个：`curl -s http://127.0.0.1:PORT/ | grep -oE '<link[^>]*stylesheet[^>]*>'`。看到 `/scss/style.min…` 就该停手了。

## 五、封住这个坑

`scripts/ci-browser.mjs` 本来就支持端口参数：

```js
const PORT = process.env.CI_PORT || '8788';
const BASE = process.env.BASE || `http://127.0.0.1:${PORT}`;
```

所以修法只有使用习惯加一条文档：**跑之前先挑一个确认空闲的端口**。

```bash
for p in 9123 9457 9678; do
  if ! netstat -ano | grep -q ":$p .*LISTENING"; then echo "空闲: $p"; break; fi
done
CI_PORT=9123 npm run check:browser
```

更彻底的方案是让脚本自己在启动后验一次指纹（比如 `curl` 自己的 `/style.css?v=` 是否 200），不匹配就直接报错退出，而不是继续跑 11 组。这个我没做——本轮只把判据写进 `PITFALLS.md` 和长期记忆，避免下次再花四十分钟。

## 六、为什么「假红」比真 bug 更贵

真 bug 至少方向是对的，假红会让你怀疑自己刚写的每一行。

这次我差点去改 `boot.js` 里那段 `controllerchange` 的 reload 判断——因为 SW 那 10 条断言红得太整齐，看着就像注册逻辑写错了。如果真改了，就会在一个本来就正确的逻辑上引入新问题，而且下次跑（换个端口）会全绿，等于**改坏了一次却没有任何测试告诉你**。

这和「假绿」是同一个问题的两面：假绿让你以为没问题，假红让你以为有大问题。两者都源于**判据的输入不是你以为的那个东西**——假绿常是空集当全集（一条断言都没跑，报告里写「全部通过」），这次是别人的服务当自己的服务（服务没起来，断言照样跑完）。

## 七、顺手留下的东西

同一轮里加了两条真正有价值的判据，跟端口无关，但都落在 `check:browser` 里：

```js
// scripts/check-css-baseline.mjs
const theme = document.documentElement.getAttribute('data-theme');
const picks = document.querySelector('main.home .picks');
// 断言 theme === 'anzhiyu'
// 断言 picks 的 computed display === 'none'
```

它们守的是[旧 HTML 从两个地方复活](/p/stale-html-two-sources)那个降级态：`data-theme` 一丢，`main.home .picks` 就从 `none` 变成 `block`，那条 `01/02/03` 文字列表当场显形。

改坏复验的时候正好撞上端口问题，第一条红被误判成「我的断言写错了」。这也算个提醒：**验证断言有效性的第一件事，是先确认它跑在正确的环境里。**
