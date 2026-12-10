#!/usr/bin/env node
/**
 * Pjax 的真浏览器断言。
 *
 *   node scripts/check-pjax.mjs [BASE]      # 默认 http://127.0.0.1:8787
 *
 * 为什么必须在浏览器里跑：Pjax 的全部价值就是「文档没重载」。这件事在静态检查里
 * 没有对应物 —— 代码里写着 fetch + replaceWith，也可能因为某个页面脚本抛错、
 * 或者被 Service Worker 抢走，最后变成一次普通整页跳转，而页面看起来一样。
 * 判据只能是一条：点完之后，上一份文档里留下的变量还在不在。
 *
 * 四组事实：
 *   ① 点了文章链接 → 文档没换（标记存活）、地址变了、标题与小标题变了
 *   ② 该页的内联模块真的重跑了（.read-bar 这种只由 hydrate 造出来的东西出现）
 *   ③ 后退能回到首页内容，而不是停在新页上
 *   ④ 带 query 的地址与白名单外地址走原生整页（标记必须消失）
 *   ⑤ 注册了 Service Worker 之后，Pjax 的请求是 fetch 而不是 document，
 *      并且页面 HTML 没有进 exia-pages 缓存 —— 这条就是「不吃导航分支」的证据
 *
 * 跑完自己注销 SW + 清缓存，避免污染同一个浏览器实例里的后续检查。
 */
import puppeteer from 'puppeteer-core';
import { resolveChrome } from './chrome.mjs';
import { report } from './pitfall-check.mjs';

const BASE = (process.argv[2] || process.env.BASE || 'http://127.0.0.1:8787').replace(/\/$/, '');
const HOME = `${BASE}/?cb=${Date.now()}`;
const A = '/p/ci-fixture';
/* ⑤ 的第二篇靶子不写死 slug：本地库有线上导进来的 51 篇，CI 夹具只有两篇，
   写死 /p/css-budget-history 在夹具上连链接都不存在（和上面的 ?page=2 同族）。
   验的是「Pjax 取的页不进 SW 缓存」，具体哪篇无所谓，运行时从首页现取。 */
let B = '';

let bad = 0;
const check = (name, cond, detail = '') => {
  if (!report('', name, cond, detail)) bad++;
};

const browser = await puppeteer.launch({
  executablePath: resolveChrome(),
  headless: 'new',
  args: ['--no-sandbox'],
});

let page;
try {
  page = await browser.newPage();
  await page.setViewport({ width: 1280, height: 900 });

  /* 记录所有请求的类型：判定「没吃导航分支」最直接的一条。 */
  const reqs = [];
  page.on('request', (r) => reqs.push({ url: r.url(), type: r.resourceType() }));

  await page.goto(HOME, { waitUntil: 'networkidle2', timeout: 45000 });
  /* /pjax.js 是动态 import 的，点击可能早于它到达 —— 那一次会整页跳转。
     等标记，别测运气。 */
  await page.waitForFunction(() => document.documentElement.dataset.pjaxReady === '1', { timeout: 15000 });

  const before = await page.evaluate(() => ({
    title: document.title,
    hasReadBar: !!document.querySelector('.read-bar'),
    path: location.pathname,
    navActive: document.querySelectorAll('header.site nav.top a[aria-current]').length,
    brandDesc: !!document.querySelector('header.site .brand-desc'),
  }));
  check('基线：首页没有 .read-bar（它只由文章页的 hydrate 造）', !before.hasReadBar, '');
  check('基线：顶栏高亮着「首页」', before.navActive >= 1, `active=${before.navActive}`);

  await page.evaluate(() => {
    window.__pjaxMark = 'alive';
  });
  await Promise.all([
    page.waitForFunction((p) => location.pathname === p, { timeout: 15000 }, A),
    page.click(`a[href="${A}"]`),
  ]);
  await page.waitForFunction(() => document.documentElement.dataset.pjaxGen >= 1, { timeout: 10000 });
  /* 内联模块插进去之后才开始拉依赖、执行，比换 DOM 晚一拍。
     这里等它跑完再断言 —— 不等的话测到的是网络速度，不是 Pjax 的行为。 */
  let readBarOk = true;
  try {
    await page.waitForFunction(() => !!document.querySelector('.read-bar'), { timeout: 12000 });
  } catch (e) {
    readBarOk = false;
  }

  const after = await page.evaluate(() => ({
    mark: window.__pjaxMark,
    path: location.pathname,
    gen: document.documentElement.dataset.pjaxGen,
    flag: document.documentElement.dataset.pjax,
    title: document.title,
    h1: (document.querySelector('.post-head h1') || document.querySelector('h1') || {}).textContent || '',
    hasBody: !!document.querySelector('.post-body'),
    hasReadBar: !!document.querySelector('.read-bar'),
    navActive: document.querySelectorAll('header.site nav.top a[aria-current]').length,
    brandDesc: !!document.querySelector('header.site .brand-desc'),
  }));

  check('点文章链接后文档没重载（上一份文档的变量还在）', after.mark === 'alive', `mark=${after.mark}`);
  check('地址变成文章页', after.path === A, after.path);
  check('换页计数 +1（这一次真的换了，不是本来就在）', after.gen === '1', `gen=${after.gen}`);
  check('标了 data-pjax（换页由 Pjax 完成）', after.flag === '1', `flag=${after.flag}`);
  check('标题跟着换了', after.title !== before.title && after.title.length > 0, `${before.title} → ${after.title}`);
  check(
    '标题里带上了文章名（服务端 <title> 被同步进 head）',
    after.h1 && after.title.indexOf(after.h1.slice(0, 6)) >= 0,
    `h1=${after.h1.slice(0, 20)} / title=${after.title}`
  );
  check('正文换成了文章内容', after.hasBody === true, '');
  check('文章页的内联模块重跑了（.read-bar 出现）', readBarOk && after.hasReadBar === true, `readBar=${after.hasReadBar}`);
  /* 顶栏是从抓回来的那份 HTML 里换的，不是原地留着旧的那一条。
     两个方向都验：首页那条高亮必须消失（文章页没有对应导航项），
     副标题必须出现（服务端只在非首页才吐 .brand-desc）。 */
  check(
    '顶栏换成了文章页那一份（首页高亮消失、副标题出现）',
    after.navActive === 0 && after.brandDesc === true,
    `active=${after.navActive} brandDesc=${after.brandDesc}`
  );

  /* 请求类型：同一地址只该有 fetch。有 document 就说明这次是整页跳转。 */
  const toA = reqs.filter((r) => r.url.indexOf(`${BASE}${A}`) === 0);
  const asDoc = toA.filter((r) => r.type === 'document');
  const asFetch = toA.filter((r) => r.type === 'fetch');
  check('取 HTML 用的是 fetch，不是 document 导航', asFetch.length > 0 && asDoc.length === 0, `fetch=${asFetch.length} document=${asDoc.length}`);

  /* 后退：Pjax 换页后历史条目属于同一份文档，得自己取回来 */
  await page.evaluate(() => history.back());
  await page.waitForFunction(() => location.pathname === '/', { timeout: 15000 });
  await page.waitForFunction(() => Number(document.documentElement.dataset.pjaxGen) >= 2, { timeout: 10000 });
  const back = await page.evaluate(() => ({
    mark: window.__pjaxMark,
    home: !!document.querySelector('.home-main, #list'),
    gen: document.documentElement.dataset.pjaxGen,
  }));
  check('后退回到首页且内容真的回来了', back.home === true && back.mark === 'alive', `home=${back.home} mark=${back.mark} gen=${back.gen}`);

  /* 带 query 的地址：必须走原生整页（Pjax 接管会把两页塞进同一条历史）。
     靶子 = 一篇真文章 + query，三个条件同时成立才验得到 canPjax() 的 query 分支：
       ① 跨 pathname —— 同页 query 会被「同一页不接管」那条先拦下，query 放行改坏也不红（P-133 判据更弱）；
       ② pathname 在 ALLOW 白名单里 —— 否则「白名单外不接管」先拦下，同样验不到 query；
       ③ 落地是 200 的真读者页 —— 夹具只有两篇，?page=2 是超页 404，
          404 页不放导航也不加载 pjax.js，下一条 /about 断言会在它上面恒真（空集假绿）。
     用 ${A}?pjax-probe=1 一次满足三条，验的是「带 query 走整页」这个关系，
     不是页码取值，也不是分页控件本身。 */
  const probeSel = 'a[data-pjax-query-probe="1"]';
  await page.evaluate((a) => {
    const el = document.createElement('a');
    el.href = `${a}?pjax-probe=1`;
    el.textContent = '带 query 的探针';
    el.setAttribute('data-pjax-query-probe', '1');
    document.body.appendChild(el);
  }, A);
  await Promise.all([
    page.waitForNavigation({ waitUntil: 'domcontentloaded', timeout: 20000 }),
    page.evaluate((sel) => document.querySelector(sel).click(), probeSel),
  ]);
  const paged = await page.evaluate(() => ({
    mark: window.__pjaxMark,
    search: location.search,
    gen: document.documentElement.dataset.pjaxGen,
  }));
  check('带 query 的链接整页跳转（标记消失）', paged.mark === undefined, `mark=${paged.mark}`);
  check('探针地址正确', paged.search.indexOf('pjax-probe=1') >= 0, paged.search);

  /* 白名单外：/about 不是 Pjax 目标，同样整页 */
  await Promise.all([
    page.waitForNavigation({ waitUntil: 'domcontentloaded', timeout: 20000 }),
    page.click('a[href="/about"]'),
  ]);
  const about = await page.evaluate(() => ({ mark: window.__pjaxMark, path: location.pathname }));
  check('白名单外的地址整页跳转（标记消失）', about.mark === undefined && about.path === '/about', `mark=${about.mark} path=${about.path}`);

  /* ---- ⑤ 与 Service Worker 的边界 ----
     这是本次要专门验的一条：Pjax 的 fetch 是普通 GET（req.mode 是 'cors'/'same-origin'），
     不会进 SW 里那条 `req.mode === 'navigate'` 的 network-first 分支。
     两个独立证据：
       a) 浏览器层面这次请求的 resourceType 是 fetch
       b) SW 的 exia-pages 缓存里没有被 Pjax 取过的那一页 */
  await page.goto(HOME, { waitUntil: 'networkidle2', timeout: 45000 });
  await page.waitForFunction(() => document.documentElement.dataset.pjaxReady === '1', { timeout: 15000 });
  const sw = await page.evaluate(async () => {
    try {
      await navigator.serviceWorker.ready;
      for (let i = 0; i < 25 && !navigator.serviceWorker.controller; i++) {
        await new Promise((r) => setTimeout(r, 200));
      }
      const names = (await caches.keys()).filter((n) => n.indexOf('exia-pages-') === 0);
      const keys = [];
      for (const n of names) {
        const c = await caches.open(n);
        keys.push(...(await c.keys()).map((k) => new URL(k.url).pathname));
      }
      return { ok: true, controlled: !!navigator.serviceWorker.controller, names, keys };
    } catch (e) {
      return { ok: false, why: e.message };
    }
  });
  check('Service Worker 已接管（否则这条边界验不了）', sw.ok && sw.controlled === true, sw.ok ? `controlled=${sw.controlled}` : sw.why);

  /* 靶子现取：从当前首页挑一篇非 A 的站内文章链接。CI 夹具只有两篇、
     本地库有线上导进来的 51 篇，写死 slug 会在夹具上找不到（与 ?page=2 同族）。
     必须只挑可见链接：anzhiyu 下 .picks 是 display:none，它的 a.pick 有 href 但
     getBoundingClientRect() 是 0×0，page.click 会报「Node is not clickable」——
     按 DOM 顺序取第一个就撞上它。 */
  B = await page.evaluate((a) => {
    const link = [...document.querySelectorAll('a[href^="/p/"]')].find((el) => {
      if (el.getAttribute('href') === a || el.getAttribute('href').includes('?')) return false;
      const r = el.getBoundingClientRect();
      return r.width > 0 && r.height > 0;
    });
    return link ? link.getAttribute('href') : '';
  }, A);
  if (!B) throw new Error('首页找不到第二篇文章当 SW 边界靶子（夹具不全）');

  const pagesBefore = sw.keys || [];
  reqs.length = 0;
  await Promise.all([
    page.waitForFunction((p) => location.pathname === p, { timeout: 15000 }, B),
    page.click(`a[href="${B}"]`),
  ]);
  await page.waitForFunction(() => Number(document.documentElement.dataset.pjaxGen) >= 1, { timeout: 10000 });

  const pagesAfter = await page.evaluate(async () => {
    const names = (await caches.keys()).filter((n) => n.indexOf('exia-pages-') === 0);
    const keys = [];
    for (const n of names) {
      const c = await caches.open(n);
      keys.push(...(await c.keys()).map((k) => new URL(k.url).pathname));
    }
    return keys;
  });
  const grew = pagesAfter.filter((p) => pagesBefore.indexOf(p) < 0);
  check('Pjax 取过的页面没进 SW 的离线缓存（没走导航分支）', grew.indexOf(B) < 0, `新增 ${grew.length} 条：${grew.slice(0, 3).join(', ')}`);

  const toB = reqs.filter((r) => r.url.indexOf(`${BASE}${B}`) === 0);
  check(
    '这次取 HTML 的请求类型仍是 fetch（不是 document）',
    toB.some((r) => r.type === 'fetch') && !toB.some((r) => r.type === 'document'),
    toB.map((r) => r.type).join(',') || '（没抓到请求）'
  );
} finally {
  try {
    await page?.evaluate(async () => {
      const rs = await navigator.serviceWorker.getRegistrations();
      await Promise.all(rs.map((r) => r.unregister()));
      const keys = await caches.keys();
      await Promise.all(keys.map((k) => caches.delete(k)));
    });
  } catch (e) {
    /* 清理失败不影响判定，只是多留一份缓存 */
  }
  await browser.close();
}

console.log(bad ? `\n✗ ${bad} 项 Pjax 断言失败` : '');
process.exit(bad ? 1 : 0);
