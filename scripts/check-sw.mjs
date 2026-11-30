#!/usr/bin/env node
/**
 * Service Worker 的真浏览器断言。
 *
 *   node scripts/check-sw.mjs [BASE]        # 默认 http://127.0.0.1:8787
 *
 * 为什么必须有这一层：SW 的行为在 Node 里测不出来 —— 它只在浏览器里跑，
 * 而它坏了的样子又特别安静（缓存没写进去、离线白屏、API 被缓存后登录串号）。
 * 静态断言只能证明「代码里写了 skipWaiting」，证明不了「装上了、缓存里有东西、
 * 断网后还能打开」。
 *
 * 三条独立事实：
 *   ① 注册成功且真的接管了这一页（controller 存在）
 *   ② 预缓存真的落盘（缓存里能数到 style.css 与图标），且 /api 一个都没进去
 *   ③ 断网后重新导航，仍然能拿到内容（缓存页或离线页），不是网络错误
 *
 * 跑完自己清理：注销 SW + 删掉所有 cache，避免影响同一个浏览器实例里的后续检查。
 */
import puppeteer from 'puppeteer-core';
import { resolveChrome } from './chrome.mjs';
import { report } from './pitfall-check.mjs';

const BASE = (process.argv[2] || process.env.BASE || 'http://127.0.0.1:8787').replace(/\/$/, '');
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
  await page.goto(`${BASE}/?cb=${Date.now()}`, { waitUntil: 'networkidle2', timeout: 45000 });

  /* 注册是 load 之后 1.2s 才发起的（见 boot.js），所以这里等的是 ready，
     不是「页面一打开就有 controller」。 */
  const reg = await page.evaluate(async () => {
    if (!('serviceWorker' in navigator)) return { ok: false, why: 'navigator.serviceWorker 不存在' };
    try {
      const r = await Promise.race([
        navigator.serviceWorker.ready,
        new Promise((_, rej) => setTimeout(() => rej(new Error('15s 内没 ready')), 15000)),
      ]);
      // claim 之后 controller 才指向这个 SW；再等一小会儿，别把时序当失败
      for (let i = 0; i < 20 && !navigator.serviceWorker.controller; i++) {
        await new Promise((res) => setTimeout(res, 200));
      }
      return {
        ok: true,
        scope: r.scope,
        script: (r.active && r.active.scriptURL) || '',
        state: r.active && r.active.state,
        controlled: !!navigator.serviceWorker.controller,
      };
    } catch (e) {
      return { ok: false, why: e.message };
    }
  });

  check('Service Worker 注册成功', reg.ok, reg.ok ? '' : reg.why);
  check('作用域覆盖全站', reg.ok && /\/$/.test(reg.scope || ''), reg.scope || '');
  check('脚本地址是 /sw.js', reg.ok && /\/sw\.js$/.test(reg.script || ''), reg.script || '');
  check('已接管当前页（controller 存在）', reg.ok && reg.controlled === true, `controlled=${reg.controlled}`);
  check('状态为 activated', reg.ok && reg.state === 'activated', reg.state || '');

  /* 缓存盘点：install 里是逐个 add、失败不阻塞，所以要等一会儿再数，
     而且要允许「图标没下来」这种局部失败 —— 判据落在「JS/CSS 进来了」。 */
  const cache = await page.evaluate(async () => {
    const out = { names: [], entries: [], api: [], hasCss: false, hasIcon: false };
    const names = await caches.keys();
    out.names = names.filter((n) => n.indexOf('exia-') === 0);
    for (const n of out.names) {
      const c = await caches.open(n);
      const keys = await c.keys();
      out.entries.push(...keys.map((k) => new URL(k.url).pathname + new URL(k.url).search));
    }
    out.api = out.entries.filter((u) => u.indexOf('/api/') === 0 || u.indexOf('/auth/') === 0 || u.indexOf('/admin') === 0);
    out.hasCss = out.entries.some((u) => u.indexOf('/style.css') === 0);
    out.hasIcon = out.entries.some((u) => u.indexOf('/icon-') === 0);
    return out;
  });

  check('建了带版本号的 exia- 缓存', cache.names.length >= 1, cache.names.join(', '));
  check('预缓存里有 style.css', cache.hasCss, `共 ${cache.entries.length} 条`);
  check('预缓存里有图标', cache.hasIcon, cache.entries.filter((u) => u.indexOf('/icon-') === 0).join(', '));
  check('缓存里没有 /api /auth /admin', cache.api.length === 0, cache.api.join(', '));

  /* 断网重导航。offline 模式下 fetch 会直接抛，正好走 SW 的兜底分支：
     这一页刚才访问过，所以期望拿到缓存副本（而不是离线页）。 */
  await page.setOfflineMode(true);
  let offlineOk = false;
  let offlineNote = '';
  try {
    const res = await page.goto(`${BASE}/`, { waitUntil: 'domcontentloaded', timeout: 20000 });
    const status = res ? res.status() : 0;
    const text = await page.content();
    const isOfflinePage = text.indexOf('现在连不上网络') >= 0;
    offlineOk = status === 200 && !isOfflinePage && text.length > 2000;
    offlineNote = `status=${status} len=${text.length}${isOfflinePage ? ' (离线页)' : ''}`;
  } catch (e) {
    offlineNote = e.message.split('\n')[0];
  }
  check('断网后仍能打开（命中缓存页）', offlineOk, offlineNote);

  /* 换一个没访问过的地址：应该落到离线页而不是浏览器错误页。 */
  await page.setOfflineMode(true);
  let offlinePageOk = false;
  let note2 = '';
  try {
    await page.goto(`${BASE}/p/never-visited-${Date.now()}`, { waitUntil: 'domcontentloaded', timeout: 20000 });
    const t = await page.content();
    offlinePageOk = t.indexOf('现在连不上网络') >= 0 || t.length > 2000;
    note2 = `len=${t.length}`;
  } catch (e) {
    note2 = e.message.split('\n')[0];
  }
  check('没缓存的地址退到离线页，不是网络错误页', offlinePageOk, note2);
} finally {
  /* 清理：注销 + 清缓存。留着会让同一 profile 里的后续检查命中 SW 缓存。 */
  try {
    await page?.setOfflineMode(false);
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

console.log(bad ? `\n✗ ${bad} 项 Service Worker 断言失败` : '');
process.exit(bad ? 1 : 0);
