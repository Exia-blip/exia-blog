/* Pjax：站内点击 → fetch 一份 HTML → 就地换 #site-header / <main> / 内联脚本。
 *
 * 它不是「前端路由」：没有模板、没有状态机、不接管数据。服务端照旧 SSR，
 * 这里只是把「重新解析整个文档 + 重新下载并编译已在缓存里的资源」这一步省掉。
 * 拿到的 HTML 就是真的那一页，换进去就完了 —— 也因此永远不会出现
 * 「路由快照和真实页面不一致」这类前端路由的老问题。
 *
 * 五条边界，每条都对应一种坏法：
 *  1. 有 query 或 hash 的链接一律交给浏览器。本站 ?page= / ?q= 由服务端出页面，
 *     /archive/<年> 由 archive.html 自己的 popstate 管（它 pushState 同一批 URL），
 *     抢过来就是两套历史记录打架。同理 /admin、/editor、/login 不碰 —— 那是整页应用。
 *  2. 只接受白名单路径（ALLOW）。白名单而不是黑名单：新增路由默认是「不进 Pjax」，
 *     坏也是坏成一次整页跳转，而不是坏成白屏。
 *  3. 换页前 dispatch 给页面自己的监听器一个 abort 信号（boot.js 的 pjaxScope）。
 *     不摘旧监听器的话，index → post → index 会攒下两个 keydown 处理器，
 *     各自响应一次同一个按键：焦点抢两次、面板开关两次，症状是「按一下开又关」。
 *  4. fetch 是普通 GET（req.mode !== 'navigate'），所以 Service Worker 里那条
 *     network-first 的导航分支不会被走到 —— 页面 HTML 不会进 exia-pages 缓存。
 *     这是有意的：Pjax 拿到的 HTML 只活在这一份文档里，塞进离线缓存等于用
 *     「一次客户端跳转」污染「离线时该给哪一版」的判据。
 *  5. 任何一步不成立（网络错、不是 HTML、少了 <main>）就退回整页跳转。
 *     Pjax 是增强，不是依赖。
 */

/* 白名单：路径形态固定、且页面上没有自己的 history 逻辑的那几类。
   故意不含 /archive/<年>（archive.html 自己 pushState）与任何带 query 的地址。 */
export const ALLOW = [
  /^\/$/,
  /^\/p\/[^/]+$/,
  /^\/tag\/[^/]+$/,
  /^\/cat\/[^/]+$/,
  /^\/archive$/,
  /^\/categories$/,
  /^\/friends$/,
];

/* 每页各自处理的历史/程序化跳转前缀。白名单已经挡掉了，这里再列一次是因为
   白名单将来可能放宽（比如给 /archive/<年> 开 Pjax），那时候这张表还应该在。 */
const NEVER = /^\/(admin|editor|login|logout|auth|api|cdn-cgi)(\/|$)/;

/**
 * 这个地址能不能用 Pjax 接管。
 * @param {string} href 绝对地址（从 a.href 拿到的）
 * @param {string} cur 当前文档地址（location.href）
 * @returns {boolean}
 */
export function canPjax(href, cur) {
  let u, c;
  try {
    u = new URL(href, cur);
    c = new URL(cur);
  } catch (e) {
    return false;
  }
  if (u.origin !== c.origin) return false;
  /* query / hash 都算「这一页的事，不该换文档」：query 走服务端渲染，
     hash 连请求都不该发。两者交回浏览器最省事也最不会错。 */
  if (u.search || u.hash) return false;
  if (NEVER.test(u.pathname)) return false;
  /* 同一页不接管：点了当前页的链接，浏览器自己也不做事，
     这里接管会白白重放一遍脚本、重置滚动位置。 */
  if (u.pathname === c.pathname) return false;
  return ALLOW.some((re) => re.test(u.pathname));
}

/* 换页时同步的 head 节点。列表是显式的，不用 [data-pjax] 标记去改模板 ——
   模板是 5 份，靠属性标记意味着每加一个 meta 要改 5 处，漏一处就是静默失效。
   这些选择器在 src/index.js 里都是唯一出现的（title 另有 <title> 单独处理）。 */
const HEAD_SEL = [
  'meta[name="description"]',
  'link[rel="canonical"]',
  'meta[property="og:title"]',
  'meta[property="og:description"]',
  'meta[property="og:url"]',
  'meta[name="twitter:title"]',
  'meta[name="twitter:description"]',
];

/** 把 next 里同名节点的可同步属性搬到当前文档。缺一边就跳过 —— 宁可旧值，
 *  也不要把一个空的 og:title 发出去（分享卡片会变成空白标题）。 */
export function syncHead(doc, target = document) {
  for (const sel of HEAD_SEL) {
    const from = doc.querySelector(sel);
    const to = target.querySelector(sel);
    if (!from || !to) continue;
    for (const attr of ['content', 'href']) {
      const v = from.getAttribute(attr);
      if (v !== null) to.setAttribute(attr, v);
    }
  }
  const t = doc.querySelector('title');
  if (t) target.title = t.textContent;
}

/* 当前这一代页面的内联脚本节点。换页时要先把它们摘掉再插新的，
   否则 <body> 里会越攒越多（虽然它们各自是独立模块实例，不影响执行，
   但一堆死节点留在 DOM 里，调试时看着像 bug）。 */
let mounted = [];

/* 当前文档的 CSP nonce。
   本站 script-src 是 nonce 制，动态插入的内联脚本没有这个属性会被直接拦掉 ——
   而且是静默拦掉：不抛错、不阻断 Pjax，只是「页面换过来了，但这一页的脚本没跑」。
   现象是文章页少了阅读进度条、评论框点不动，其余一切正常。

   必须读 .nonce（IDL 属性）而不是 getAttribute('nonce')：浏览器的 nonce 隐藏机制
   会把内容属性抹成空串，防止样式选择器把 nonce 读出去。读属性拿到的是 ''，
   于是「设了 nonce」这一步看起来执行了，实际什么都没设。 */
function nonceOf(target) {
  const s = target.querySelector('script[nonce]');
  return (s && s.nonce) || '';
}

/* 服务端把页面数据注在 <head> 里的内联脚本里：window.__POST__ / __ARCH__ /
   __LIST__ / __FRIENDS__ / __SITE__ / __ASSET_H__ / 主题两个。
   不换这一批，换到文章页之后模块读到的还是上一页的 window.__POST__ ——
   现象是正文位置显示「正文没取到，可能是页面缓存过期了」，而页面 200、标题也对。

   认的是「赋值给 window.__X__」这个形态，不是具体名字：加一种新页面数据时
   不用回来改这里。这批脚本都是同一种形状（一个赋值、无 src），站点范围的
   那几个（__SITE__ / __ASSET_H__）每页值相同，重写一遍没有副作用。 */
const DATA_RE = /^\s*window\.__[A-Z0-9_]+__\s*=/;
let mountedHead = [];

function mountHeadData(doc, target = document) {
  for (const n of mountedHead) n.remove();
  mountedHead = [];
  const nonce = nonceOf(target);
  for (const old of doc.head.querySelectorAll('script')) {
    if (old.getAttribute('src') || !DATA_RE.test(old.textContent)) continue;
    const s = target.createElement('script');
    const type = old.getAttribute('type');
    if (type) s.setAttribute('type', type);
    if (nonce) s.nonce = nonce;
    s.textContent = old.textContent;
    target.head.appendChild(s);
    mountedHead.push(s);
  }
}

function mountScripts(doc, target = document) {
  for (const n of mounted) n.remove();
  mounted = [];
  const nonce = nonceOf(target);
  for (const old of doc.body.querySelectorAll('script')) {
    const s = target.createElement('script');
    for (const a of Array.from(old.attributes)) {
      /* nonce 不能照抄：抓回来那份 HTML 里的 nonce 是那次响应发的，
         和当前文档的 CSP 不是同一个。抄过来等于没有。 */
      if (a.name === 'nonce') continue;
      s.setAttribute(a.name, a.value);
    }
    if (nonce) s.nonce = nonce;
    s.textContent = old.textContent;
    target.body.appendChild(s);
    mounted.push(s);
  }
}

/** 首屏那批内联脚本也要记进来，不然第一次换页时摘不掉它们。 */
export function adopt(target = document) {
  mounted = Array.from(target.body.querySelectorAll('script'));
}

/**
 * 把解析好的文档换进来。返回 false 表示这页换不了（缺 <main>），调用方要回退。
 */
export function swap(doc, target = document) {
  const nextMain = doc.querySelector('main');
  const curMain = target.querySelector('main');
  if (!nextMain || !curMain) return false;

  /* 顶栏也换：导航高亮（aria-current）是服务端按路径算的，
     不换的话从首页点进文章，顶上还高亮着「首页」。
     注意选的是 header.site 而不是 #site-header —— 服务端渲染时那个空 div
     已经被整段 <header class="site"> 顶掉了（见 src/index.js 的 renderHeader），
     #site-header 在成品页面里根本不存在。 */
  const nextHead = doc.querySelector('header.site');
  const curHead = target.querySelector('header.site');
  if (nextHead && curHead) curHead.replaceWith(nextHead);

  curMain.replaceWith(nextMain);
  syncHead(doc, target);

  /* 结构化数据跟着页面走：不换的话，换到文章页后页面自报的还是首页那份
     WebSite 数据。放 <head> 里，所以不在上面那批 body 脚本里。 */
  for (const n of Array.from(target.head.querySelectorAll('script[type="application/ld+json"]'))) n.remove();
  const ld = doc.head.querySelectorAll('script[type="application/ld+json"]');
  if (ld.length) {
    const n2 = nonceOf(target);
    for (const src of ld) {
      const s = target.createElement('script');
      s.setAttribute('type', 'application/ld+json');
      if (n2) s.nonce = n2;
      s.textContent = src.textContent;
      target.head.appendChild(s);
    }
  }

  mountHeadData(doc, target);
  mountScripts(doc, target);
  target.documentElement.dataset.pjax = '1';
  /* 第几次换页。检查靠它判定「这一下真的换了」而不是「本来就在这页」。 */
  const n = Number(target.documentElement.dataset.pjaxGen || 0) + 1;
  target.documentElement.dataset.pjaxGen = String(n);
  return true;
}

function install() {
  const win = window;
  const doc = document;
  adopt(doc);
  /* 给检查用：模块装上了。/pjax.js 是动态 import 的，点击可能早于它到达 ——
     那一次会整页跳转（Pjax 是增强）。断言要先等这个标记，否则测的是运气。 */
  doc.documentElement.dataset.pjaxReady = '1';

  /* 换页是整块替换，浏览器自己的滚动恢复会按「旧文档的滚动位置」去还原，
     在新内容上就是错位。接管过来：滚动位置跟着那次 history 条目走。 */
  let used = false;
  let busy = false;

  function fallback(url) {
    /* 让 boot.js 那条「跨文档导航」的进度条保持有效状态：它已经 setItem 过了，
       整页跳转落地后新页面会自己把进度条收尾。这里什么都不用做。 */
    win.location.assign(url);
  }

  async function go(url, push) {
    if (busy) return;
    busy = true;
    try {
      const res = await fetch(url, { credentials: 'same-origin' });
      const type = res.headers.get('content-type') || '';
      if (!res.ok || type.indexOf('text/html') < 0) throw new Error('not html');
      const html = await res.text();
      const next = new DOMParser().parseFromString(html, 'text/html');
      if (!next.querySelector('main')) throw new Error('no main');

      /* 顺序是有讲究的，三步都在同一个任务里做完，新脚本执行时看到的必然是最终状态：
         ① 先 abort 上一代 —— 新脚本在 mountScripts 里被插入后是「模块」，执行被排到
            当前任务之后，所以它拿 pjaxScope() 时已经是新 signal；
         ② 再改地址 —— post.html 的模块会读 location 取 slug，晚改就取到上一页；
         ③ 最后换 DOM。
         res.url 才是最终地址：/tag/Cloudflare 会被 301 到小写，拿请求地址
         pushState 会让地址栏和真实内容对不上。 */
      if (typeof win.__pjaxBump === 'function') win.__pjaxBump();
      /* 事件监听之外的东西也要撤：<body> 上不属于 <main> 的页面级部件、
         <html> 上的内联变量、还在飞的异步写入。谁造的谁登记（见 boot.js）。 */
      if (typeof win.__pjaxCleanup === 'function') win.__pjaxCleanup();
      if (push) {
        /* 离开这一页之前先把滚动位置记在「正要离开的那条」历史条目上，
           退回它时才还原得回去。 */
        win.history.replaceState({ pjax: 1, y: win.scrollY }, '');
        win.history.pushState({ pjax: 1, y: 0 }, '', res.url || url);
      }
      if (!swap(next)) throw new Error('swap failed');
      used = true;
      /* 焦点交给新正文：读屏软件换页后要能重新落在内容起点，
         键盘 Tab 也不该从文档最顶上重新数一遍。 */
      const main = doc.querySelector('main');
      if (main) {
        if (!main.hasAttribute('tabindex')) main.setAttribute('tabindex', '-1');
        try { main.focus({ preventScroll: true }); } catch (e) {}
      }
      win.scrollTo(0, 0);
      /* 顶上那条进度线是给「跨文档导航」起的，这次没跨文档，得自己收尾。
         不叫这一下的话它会一路挂到 4 秒兜底才消失。 */
      if (win.__nav && typeof win.__nav.finish === 'function') win.__nav.finish();
      doc.dispatchEvent(new CustomEvent('pjax:load', { detail: { url: res.url || url } }));
    } catch (e) {
      fallback(url);
    } finally {
      busy = false;
    }
  }

  doc.addEventListener('click', function (e) {
    /* 页面自己的处理器先跑（它们同样是 document 上的冒泡监听，注册更早），
       已经 preventDefault 的就不再抢 —— 例如归档页的年份切换。 */
    if (e.defaultPrevented) return;
    if (e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    const a = e.target && e.target.closest ? e.target.closest('a[href]') : null;
    if (!a) return;
    if (a.target === '_blank' || a.hasAttribute('download')) return;
    if (a.getAttribute('rel') === 'external' || a.hasAttribute('data-no-pjax')) return;
    const href = a.href;
    if (!href || !canPjax(href, win.location.href)) return;
    e.preventDefault();
    go(href, true);
  });

  win.addEventListener('popstate', function (e) {
    /* 没做过 Pjax 就不接管：那种情况下浏览器自己已经把整份文档换好了。
       做过一次之后，这个文档里所有历史条目都指向「不是当前 DOM 的内容」，
       每一条都得重新取 —— 包括退回最初那个地址。 */
    if (!used) return;
    const st = e.state;
    if (st && st.pjax) {
      go(win.location.href, false).then(function () {
        if (st.y) win.scrollTo(0, st.y);
      });
      return;
    }
    go(win.location.href, false);
  });
}

/* Node 里被 import 时（单测）不要碰 document。 */
if (typeof document !== 'undefined' && typeof window !== 'undefined') install();
