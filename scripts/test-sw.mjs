// Service Worker 的离线断言。
//
// SW 一旦配错，症状都是「线上某个用户卡在旧版本 / 离线打不开 / 把 API 缓存了」，
// 而且现场在别人的浏览器里，很难复现。所以这里的策略是：
//   ① 生成器当纯函数测（版本串、预缓存清单、生成物可解析）；
//   ② 路由与响应头用源码断言兜住（真响应由 check:sw 那条 HTTP 断言验）；
//   ③ 三条「绝不能缓存」的边界单独列出来测，因为它们是最贵的错。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { buildServiceWorker, swVersion, precacheList, SW_PATH } from '../src/sw.js';
import { ASSET_HASH } from '../src/assets.gen.js';
import { report } from './pitfall-check.mjs';

const ROOT = new URL('..', import.meta.url);
const read = (p) => readFileSync(new URL(p, ROOT), 'utf8');

let bad = 0;
const t = (name, fn) => {
  let ok = true;
  let msg = '';
  try {
    fn();
  } catch (e) {
    ok = false;
    msg = e.message.split('\n')[0];
  }
  if (!ok) bad++;
  report('', name, ok, msg);
};
const src = () => buildServiceWorker({ version: '2026-11-30-abc', assets: ASSET_HASH, siteName: 'Exia Blog' });

t('版本：部署版本号进缓存名，旧缓存与新缓存必不同名', () => {
  const a = buildServiceWorker({ version: 'v1', assets: ASSET_HASH });
  const b = buildServiceWorker({ version: 'v2', assets: ASSET_HASH });
  assert.match(a, /var CACHE = "exia-v1"/);
  assert.match(b, /var CACHE = "exia-v2"/);
  assert.notEqual(a.match(/var CACHE = "[^"]+"/)[0], b.match(/var CACHE = "[^"]+"/)[0]);
});

t('版本：非法字符剔除（缓存名里不能有引号/斜杠）', () => {
  assert.match(buildServiceWorker({ version: 'a"b/c d', assets: {} }), /var CACHE = "exia-abcd"/);
});

t('版本：没有部署号时退化成 dev-<资源哈希>，且同输入同输出', () => {
  const v1 = swVersion('', ASSET_HASH);
  const v2 = swVersion('', ASSET_HASH);
  assert.equal(v1, v2, '同一份资源算出了两个版本号');
  assert.match(v1, /^dev-[a-z0-9]+$/);
  assert.notEqual(v1, swVersion('', { 'style.css': { v: 'zzz' } }), '资源变了版本却没变');
});

t('预缓存：只收 css/js 与两个图标，不收 2.7MB 的 vendor', () => {
  const list = precacheList(ASSET_HASH);
  assert.ok(list.length >= 8, `预缓存只剩 ${list.length} 项`);
  for (const u of list) {
    assert.match(u, /^\//, `不是站内绝对路径：${u}`);
    assert.ok(!/^\/vendor\//.test(u), 'vendor 被预缓存了：' + u);
  }
  for (const name of Object.keys(ASSET_HASH)) {
    if (/^vendor\//.test(name)) continue;
    assert.ok(list.some((u) => u.startsWith('/' + name + '?v=')), `漏了 ${name}`);
  }
  assert.ok(list.includes('/icon-192.png') && list.includes('/icon-512.png'), '图标没进预缓存');
});

t('预缓存：URL 带内容哈希（改了文件就是新 URL，不会拿到旧副本）', () => {
  const list = precacheList(ASSET_HASH);
  for (const u of list) {
    if (/\.(css|js)$/.test(u.split('?')[0])) assert.match(u, /\?v=[0-9a-z]+$/, `没有 ?v=：${u}`);
  }
});

t('生成物：是可解析的经典脚本，没有 import/export', () => {
  const code = src();
  assert.ok(!/^\s*(import|export)\s/m.test(code), '生成物里出现了模块语法，经典 worker 会直接报错');
  assert.doesNotThrow(() => new Function(code), '生成的 SW 脚本语法不合法');
});

t('安装：逐个 add（不是 addAll）+ 立刻 skipWaiting', () => {
  const code = src();
  assert.match(code, /PRECACHE\.map/);
  assert.ok(!/addAll\(/.test(code), 'addAll 是原子的，一个 404 会让整个版本装不上');
  assert.match(code, /self\.skipWaiting\(\)/);
});

t('激活：清掉不带当前版本串的 exia- 缓存，但保留当前两份', () => {
  const code = src();
  assert.match(code, /k\.indexOf\('exia-'\) === 0 && k !== CACHE && k !== PAGES/);
  assert.match(code, /self\.clients\.claim\(\)/);
});

t('边界：API / 登录 / 后台 / 编辑器 / cdn-cgi 一律不缓存', () => {
  const byp = src().match(/var BYPASS = \[([\s\S]*?)\];/)[1];
  for (const p of ['api', 'auth', 'admin', 'editor', 'cdn-cgi']) {
    assert.ok(new RegExp('\\\\/' + p).test(byp) || byp.includes('/' + p), `BYPASS 里没有 /${p}`);
  }
  /* 判据要的是「这条路径真的会被放行」而不是「正则里有这串字」，所以把生成的
     正则数组取出来真跑一遍匹配。用 new Function 而不是逐字拼正则：
     拼出来的是另一份实现，它和生成物里的那份迟早会漂移。 */
  const rules = new Function('return [' + byp + ']')();
  for (const path of ['/api/posts', '/auth/callback', '/admin', '/editor', '/cdn-cgi/l/email-protection']) {
    assert.ok(rules.some((r) => r.test(path)), `${path} 没被放行，会被 SW 缓存`);
  }
  for (const path of ['/', '/p/hello', '/style.css']) {
    assert.ok(!rules.some((r) => r.test(path)), `${path} 被误判成要放行的路径`);
  }
});

t('边界：带 Range 的请求不拦（/img/ 分片取图会被缓存切成坏图）', () => {
  assert.match(src(), /req\.headers\.has\('range'\)\) return/);
});

t('静态判定：图片/封面/头像算静态，文章页与首页不算', () => {
  const stat = src().match(/var STATIC = \[([\s\S]*?)\];/)[1];
  const rules = new Function('return [' + stat + ']')();
  for (const p of ['/img/abc.webp', '/thumbs/hello.jpg', '/cards/hello.jpg', '/icon-192.png', '/app.js', '/vendor/mermaid.min.js']) {
    assert.ok(rules.some((r) => r.test(p)), `${p} 没被当成静态资源，会走网络`);
  }
  for (const p of ['/', '/p/hello', '/archive', '/cat/log']) {
    assert.ok(!rules.some((r) => r.test(p)), `${p} 被当成静态资源了`);
  }
});

t('导航：只在网络失败时回落缓存，不许超时吐旧 HTML', () => {
  /* 旧 HTML 里的 ?v= 与 integrity 是构建当时的快照。超时回落会把这份旧 HTML
     发给用户：配新 CSS 字节 → SRI 失败整页无样式；配旧 CSS → 「部署了但刷新还是上一版」。
     弱网下每次刷新都超时，就一直停在旧版，刷多少次都一样。 */
  const fn = src().match(/function networkFirst\(req\) \{([\s\S]*?)\n\}/)[1];
  assert.ok(!/setTimeout/.test(fn), 'networkFirst 里还有超时兜底，弱网会吐旧 HTML');
  assert.match(fn, /\.catch\(function \(\) \{[\s\S]*caches\.match\(req\)/, '网络失败时没回落缓存（离线打不开）');
  assert.match(fn, /return offline\(\)/, '缓存也没有时没给离线页');
});

t('缓存策略分两档：?v= 走 cache-first，无版本号的静态走 stale-while-revalidate', () => {
  const code = src();
  /* 版本化资源内容不变 → 命中即用；无版本号的（换封面、换头像 URL 不变）
     必须后台刷新，否则读者永远停在旧图。 */
  assert.match(code, /if \(isStatic\) \{[\s\S]{0,120}cacheFirst\(req\)/);
  assert.match(code, /STATIC\[j\]\.test\(url\.pathname\)\) \{[\s\S]{0,160}staleWhileRevalidate\(req\)/);
  assert.match(code, /function staleWhileRevalidate/);
});

t('离线页：站点名里的尖括号被清掉，不会带出一段标签', () => {
  const code = buildServiceWorker({ version: 'v', assets: {}, siteName: '<img src=x onerror=alert(1)>' });
  const off = JSON.parse(code.match(/var OFFLINE = (".*?");\n/)[1]);
  assert.ok(!/<img/i.test(off), '站点名把标签带进离线页了');
  assert.ok(!/<script/i.test(off), '离线页里出现了 script');
});

t('路由：/sw.js 走生成器，并且响应头是 no-cache + 作用域声明', () => {
  const index = read('src/index.js');
  assert.ok(index.includes('path === SW_PATH'), '入口没有 /sw.js 路由');
  assert.ok(/serveServiceWorker/.test(index), '没有对应的处理函数');
  const fn = index.match(/async function serveServiceWorker[\s\S]*?\n\}/)?.[0] || '';
  assert.match(fn, /'cache-control': 'no-cache'/, 'SW 脚本不能长缓存，否则新版本装不上');
  assert.match(fn, /'service-worker-allowed': '\/'/, '没声明作用域');
  assert.match(fn, /application\/javascript/, 'content-type 不是 JS');
});

t('注册：只在安全上下文注册，且首访不 reload', () => {
  const boot = read('public/boot.js');
  assert.match(boot, /navigator\.serviceWorker\.register\('\/sw\.js'\)/);
  assert.match(boot, /hadController/, '没有「首访不 reload」的判断，首访会白刷一次');
  assert.match(boot, /controllerchange/, '没监听新版本接管');
  assert.match(boot, /localStorage|localhost/, '本地没放行，dev 下没法验');
  /* [P-148] 注册完必须显式 update()。没有这一句，浏览器对 SW 更新的检查
     被节流，旧 SW 会拿着 pages 缓存里的旧 HTML 继续兜底，「打开正常、刷新
     就乱」的窗口能拖到很久。分开两条判据：接没接 then、调没调 update。 */
  assert.match(boot, /\.register\('\/sw\.js'\)\.then\(/, '注册没接 then，拿不到 registration 就调不了 update');
  assert.match(boot, /typeof r\.update === 'function'\) r\.update\(\)/, '注册后没调 update()，旧 SW 换不下来');
});

console.log(bad ? `\n✗ ${bad} 项 SW 断言失败` : '');
process.exit(bad ? 1 : 0);
