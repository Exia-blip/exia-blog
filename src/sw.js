/* Service Worker 的生成器 + 版本与预缓存清单的计算。
 *
 * 为什么不是 public/sw.js 静态文件：缓存名必须跟着**这次部署**变，否则新代码
 * 上线后老 SW 还在用旧缓存名、旧预缓存表，读者要么拿不到新 CSS，要么永远不更新。
 * 版本号（assetVersion）和每个资源的内容哈希（ASSET_HASH）都是运行时才确定的，
 * 所以这里在请求时拼出脚本，路由见 src/index.js 的 /sw.js。
 *
 * 三条硬约束（都是本站既有约定，改动前先读 DEPLOY.md）：
 *   1. 不缓存 HTML 的「当前版本」以外的东西：导航走网络优先，缓存只做离线兜底。
 *   2. /api、/auth、/admin、/editor、/cdn-cgi 一律不碰 —— 那些响应带权限与
 *      no-store 语义，缓存它们等于把别人的会话发给下一个人。
 *   3. 带 Range 的请求不碰：/img/ 的 R2 分片取图走 Range，缓存整份再切片会坏图。
 */

/** 预缓存哪些文件：只挑首屏与全站都会用到的 js/css，外加两个图标。
 *  vendor/mermaid.min.js（2.7MB）故意排除 —— 它只在有图表的页面按需加载，
 *  预缓存会让每个新访客多下 2.7MB。 */
const PRECACHE_EXT = /\.(css|js)$/;
const PRECACHE_SKIP = /^vendor\//;

export const SW_PATH = '/sw.js';

/** 缓存名里的版本串。线上有 SITE_VERSION / CF_VERSION_METADATA.id，
 *  本地开发两者都没有 —— 那就用资源哈希拼一个稳定的短串，
 *  这样本地每次改 JS/CSS 也会换缓存名，不会拿着旧缓存在那里怀疑人生。 */
export function swVersion(envVersion, assets) {
  const v = String(envVersion || '').trim();
  if (v) return v.replace(/[^\w.-]/g, '').slice(0, 32) || 'v';
  const src = Object.keys(assets || {})
    .sort()
    .map((k) => k + ':' + ((assets[k] && assets[k].v) || ''))
    .join('|');
  let x = 0;
  for (let i = 0; i < src.length; i++) x = (x * 31 + src.charCodeAt(i)) >>> 0;
  return 'dev-' + x.toString(36);
}

/** 预缓存清单。URL 带 ?v=<内容哈希>：文件名不变、内容变了就是另一个 URL，
 *  于是 cache-first 也不会拿到旧文件，改版不需要「靠版本号整体失效」。 */
export function precacheList(assets) {
  const files = Object.keys(assets || {})
    .filter((name) => PRECACHE_EXT.test(name) && !PRECACHE_SKIP.test(name))
    .sort()
    .map((name) => `/${name}?v=${assets[name].v}`);
  return files.concat(['/icon-192.png', '/icon-512.png']);
}

/** 离线页。内联在 SW 里而不是另开一个路由：
 *  离线时正是「一个请求都发不出去」的时候，把离线页做成一个要请求的资源是自相矛盾的。 */
function offlineHtml(siteName) {
  const name = String(siteName || 'Exia Blog').replace(/[<>&"]/g, '');
  return (
    '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">' +
    '<meta name="viewport" content="width=device-width,initial-scale=1">' +
    '<title>离线 · ' +
    name +
    '</title><style>' +
    'html,body{height:100%;margin:0}' +
    'body{display:flex;align-items:center;justify-content:center;background:#f7f9fe;color:#1f2d3d;' +
    'font:15px/1.7 -apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC","Microsoft YaHei",sans-serif}' +
    '.o{max-width:340px;padding:28px 24px;text-align:center;background:#fff;border-radius:16px;' +
    'box-shadow:0 1px 2px rgba(30,50,120,.06),0 24px 40px -32px rgba(30,50,120,.4)}' +
    '.o b{display:block;font-size:17px;margin-bottom:6px}' +
    '.o p{margin:0 0 16px;color:#6b7280;font-size:13.5px}' +
    '.o a{display:inline-block;padding:8px 16px;border-radius:999px;background:#425aef;color:#fff;' +
    'text-decoration:none;font-size:13px}' +
    '</style></head><body><div class="o"><b>现在连不上网络</b>' +
    '<p>这一页没存过离线副本。等网络回来后刷新即可。</p>' +
    '<a href="/">回首页</a></div></body></html>'
  );
}

/**
 * 生成 /sw.js 的脚本文本。
 * @param {{version?: string, assets?: object, siteName?: string, maxPages?: number}} opts
 */
export function buildServiceWorker({ version = '', assets = {}, siteName = '', maxPages = 40 } = {}) {
  const ver = swVersion(version, assets);
  const cache = 'exia-' + ver;
  const pages = 'exia-pages-' + ver;
  const precache = precacheList(assets);
  /* 用 JSON.stringify 而不是手写引号：清单里有 ?v= 与斜杠，拼错了就是 install 全挂。 */
  const precacheJson = JSON.stringify(precache);
  const offline = JSON.stringify(offlineHtml(siteName));
  const max = Math.max(5, Math.min(200, Number(maxPages) || 40));

  return `/* 由 src/sw.js 在请求时生成，不要手改这个文件本身。版本 ${ver} */
'use strict';
var CACHE = ${JSON.stringify(cache)};
var PAGES = ${JSON.stringify(pages)};
var PRECACHE = ${precacheJson};
var OFFLINE = ${offline};
var MAX_PAGES = ${max};

/* 这些前缀一律不插手：带权限、带 no-store、或者是运行时自己管的路径。
   /sw.js 自己也在浏览器层面被豁免，这里写不写都无所谓，写了更清楚。 */
var BYPASS = [/^\\/api\\//, /^\\/auth\\//, /^\\/admin/, /^\\/editor/, /^\\/cdn-cgi\\//, /^\\/sw\\.js/];

/* 只缓存「值得缓存的静态资源」。已知的前缀 + 带 ?v= 的版本化资源
   （?v= 就是内容哈希，同一个 URL 的内容永不改变，可以 cache-first）。 */
var STATIC = [/^\\/style\\.css$/, /^\\/[\\w.-]+\\.js$/, /^\\/vendor\\//, /^\\/thumbs\\//, /^\\/cards\\//,
  /^\\/img\\//, /^\\/icon-\\d+\\.png$/, /^\\/og-[\\w.-]+\\.(jpg|png|webp)$/, /^\\/avatar/];

function fresh(res) {
  return res && (res.ok || res.type === 'opaque');
}

function trim(name, max) {
  return caches.open(name).then(function (c) {
    return c.keys().then(function (keys) {
      if (keys.length <= max) return;
      return Promise.all(keys.slice(0, keys.length - max).map(function (k) { return c.delete(k); }));
    });
  });
}

function offline() {
  return new Response(OFFLINE, {
    status: 200,
    headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' },
  });
}

/* 导航：网络优先（4 秒拿不到就先用缓存顶上）。HTML 不做 cache-first ——
   本站 HTML 每次都带新的资源哈希，用旧 HTML 会去请求已经不存在的旧 ?v= 资源。 */
function networkFirst(req) {
  var net = fetch(req).then(function (res) {
    if (fresh(res)) {
      var copy = res.clone();
      caches.open(PAGES).then(function (c) {
        return c.put(req, copy).then(function () { return trim(PAGES, MAX_PAGES); });
      }).catch(function () {});
    }
    return res;
  });
  net.catch(function () {});
  return new Promise(function (resolve, reject) {
    var done = false;
    var timer = setTimeout(function () {
      done = true;
      caches.match(req).then(function (hit) { resolve(hit || offline()); }).catch(function () { resolve(offline()); });
    }, 4000);
    net.then(function (res) {
      if (done) return;
      done = true;
      clearTimeout(timer);
      resolve(res);
    }, function (err) {
      if (done) return;
      done = true;
      clearTimeout(timer);
      caches.match(req).then(function (hit) { resolve(hit || offline()); }).catch(function () { resolve(offline()); });
    });
  });
}

function cacheFirst(req) {
  return caches.match(req).then(function (hit) {
    if (hit) return hit;
    return fetch(req).then(function (res) {
      if (fresh(res)) {
        var copy = res.clone();
        caches.open(CACHE).then(function (c) { return c.put(req, copy); }).catch(function () {});
      }
      return res;
    });
  });
}

/* 先给缓存、后台再拉一份更新。用在「URL 不变但内容会变」的资源上：
   /img/<key>、/thumbs/<slug>、/cards/<slug> —— 换图不会换 key。
   纯 cache-first 会让换过的封面在读者的浏览器里永远停在旧图，
   而纯网络优先又会让每张图都等一次往返。 */
function staleWhileRevalidate(req) {
  return caches.open(CACHE).then(function (c) {
    return c.match(req).then(function (hit) {
      var net = fetch(req).then(function (res) {
        if (fresh(res)) c.put(req, res.clone()).catch(function () {});
        return res;
      });
      if (hit) {
        net.catch(function () {});
        return hit;
      }
      return net;
    });
  });
}

self.addEventListener('install', function (e) {
  e.waitUntil(
    caches.open(CACHE).then(function (c) {
      /* 逐个 add 而不是 addAll：addAll 是原子的，一个 404 会让整次安装失败、
         于是永远装不上新版本。预缓存是「尽量有」，缺一两张图不该挡住升级。 */
      return Promise.all(PRECACHE.map(function (u) {
        return c.add(new Request(u, { cache: 'reload' })).catch(function () {});
      }));
    }).then(function () { return self.skipWaiting(); })
  );
});

self.addEventListener('activate', function (e) {
  e.waitUntil(
    caches.keys().then(function (keys) {
      /* 旧版本的两类缓存一起清：名字里不带当前版本串的就是上一轮部署的。 */
      return Promise.all(keys.filter(function (k) {
        return k.indexOf('exia-') === 0 && k !== CACHE && k !== PAGES;
      }).map(function (k) { return caches.delete(k); }));
    }).then(function () { return self.clients.claim(); })
  );
});

self.addEventListener('message', function (e) {
  if (e.data === 'SKIP_WAITING') self.skipWaiting();
});

self.addEventListener('fetch', function (e) {
  var req = e.request;
  if (req.method !== 'GET') return;
  var url;
  try { url = new URL(req.url); } catch (err) { return; }
  if (url.origin !== self.location.origin) return;
  for (var i = 0; i < BYPASS.length; i++) if (BYPASS[i].test(url.pathname)) return;
  /* Range 请求直接放行：/img/ 的分片取图靠它，缓存整份会破坏 206 语义。 */
  if (req.headers.has('range')) return;

  if (req.mode === 'navigate') {
    e.respondWith(networkFirst(req));
    return;
  }
  var isStatic = url.searchParams.has('v');
  if (isStatic) {
    /* 带 ?v= 的是版本化资源（?v 就是内容哈希）：同一 URL 内容永不改变，
       cache-first 最省一次往返。 */
    e.respondWith(cacheFirst(req));
    return;
  }
  for (var j = 0; j < STATIC.length; j++) {
    if (STATIC[j].test(url.pathname)) {
      /* 其余静态资源 URL 不变但内容会变（换封面、换头像），走 stale-while-revalidate。 */
      e.respondWith(staleWhileRevalidate(req));
      return;
    }
  }
});
`;
}
