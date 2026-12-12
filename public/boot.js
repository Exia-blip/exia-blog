/* 全站启动脚本。
   不挂在任何模块依赖上，用 defer 直接引在 <head>：模块图一断，进度条和统计就没了，
   这两件事恰恰是最不该跟着某个页面逻辑一起坏的。

   两件事：
   1. 导航进度条 —— 站内点击后立刻有反馈。跨文档导航时旧页爬到 88% 停住，
      新页落地后补到 100% 再淡出，中间不会出现「点了没反应」的空白期。
      为什么不用骨架屏：这个站 HTML 是 SSR 的，等待时间本来就短，
      骨架屏反而制造一次「白块闪一下」。
   2. 一次访问上报 —— sendBeacon 走 /api/pv，在 load 之后才发，不进关键路径。 */
(function () {
  'use strict';

  var KEY = 'x_nav_pending';
  var reduce = false;
  try {
    reduce = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  } catch (e) {}

  /* ---------------- Pjax 的代际信号 ----------------
     页面脚本都往 document / window 上挂监听（keydown、popstate、scroll），
     换页时旧的那一批必须摘掉：不摘就会一代攒一代，index → 文章 → index
     之后按一下 / 会触发两次聚焦，看着像「按一下开又关」。

     用 AbortController 而不是记 handler 引用来 removeEventListener：
     一个 signal 能一次摘掉全部，页面脚本只管 `{ signal }`，不用配对。
     定义在这儿而不是 pjax.js 里，是因为模板里的内联模块要用它 ——
     pjax.js 是动态 import 的，可能还没到。 */
  var pageCtl = typeof AbortController === 'function' ? new AbortController() : null;
  window.pjaxScope = function () {
    return pageCtl ? pageCtl.signal : undefined;
  };
  window.__pjaxBump = function () {
    if (!pageCtl) return undefined;
    pageCtl.abort();
    pageCtl = new AbortController();
    return pageCtl.signal;
  };

  /* 页面级「离开时要撤掉的东西」登记处。
     AbortController 只管事件监听，管不了这三类：
       ① 挂在 <body> 上、但不属于 <main> 的元素（.mtoc 那条窄屏目录胶囊）——
          换页时 <main> 整个被换掉，它们留在原地，锚点指向上一篇文章的标题；
       ② 写到 <html> 上的内联 CSS 变量（文章页从封面取的主色）——
          换到首页以后整站还挂着上一篇文章的颜色；
       ③ 异步任务（取色的 Image.onload）回头写进已经过期的页面。
     所以有一个显式的清理钩子，谁造的谁登记，比在 pjax.js 里列一张会腐烂的名单稳。 */
  var scrub = [];
  window.__pjaxScrub = function (fn) {
    if (typeof fn === 'function') scrub.push(fn);
  };
  window.__pjaxCleanup = function () {
    while (scrub.length) {
      try {
        scrub.pop()();
      } catch (e) {}
    }
  };

  /* ---------------- 导航进度条 ---------------- */

  var el = null;
  var slowTimer = 0;
  var fallbackTimer = 0;

  function ensure() {
    if (el && el.isConnected) return el;
    el = document.createElement('div');
    el.className = 'nav-prog';
    el.setAttribute('aria-hidden', 'true');
    (document.body || document.documentElement).appendChild(el);
    return el;
  }

  function begin() {
    var b = ensure();
    clearTimeout(slowTimer);
    b.style.transition = 'none';
    b.style.transform = 'scaleX(0)';
    b.style.opacity = '1';
    if (reduce) {
      // 减少动效的人不需要一条爬行的线，但「正在加载」这件事仍要告诉他们：
      // 直接显示到 90%，落地再收掉，全程没有过渡。
      b.style.transform = 'scaleX(.9)';
      return;
    }
    // 强制一次样式计算，否则下面两段 transition 会被合并成一次跳变
    void b.offsetWidth;
    b.style.transition = 'transform .22s ease-out';
    b.style.transform = 'scaleX(.54)';
    // 后半段故意放慢：真慢的时候也能让人看出「还在走」，而不是卡死在半路
    slowTimer = setTimeout(function () {
      b.style.transition = 'transform 2.2s cubic-bezier(.08, .62, .18, 1)';
      b.style.transform = 'scaleX(.9)';
    }, 230);
  }

  function done() {
    if (!document.querySelector('.nav-prog')) return;
    var b = ensure();
    clearTimeout(slowTimer);
    b.style.transition = 'transform .16s ease-out, opacity .18s ease-out .1s';
    b.style.transform = 'scaleX(1)';
    b.style.opacity = '0';
    setTimeout(function () {
      if (b && b.parentNode) b.parentNode.removeChild(b);
    }, 380);
  }

  function abort() {
    try {
      sessionStorage.removeItem(KEY);
    } catch (e) {}
    clearTimeout(fallbackTimer);
    done();
  }

  /* Pjax 换页成功时由 pjax.js 叫一声：上面那条线是给「跨文档导航」起的，
     这一次并没有跨文档，不主动收尾的话它会一直挂到 4 秒兜底才消失 ——
     现象是「页面已经换好了，顶上还有一条 90% 的线在爬」。 */
  window.__nav = { start: begin, finish: abort };

  // 落地：上一个页面点了链接，这一页就是它的结果
  try {
    if (sessionStorage.getItem(KEY)) {
      sessionStorage.removeItem(KEY);
      // 先让出一帧，否则进度条刚插进 DOM 就被移除，看不到收尾
      requestAnimationFrame(function () {
        requestAnimationFrame(done);
      });
    }
  } catch (e) {}

  document.addEventListener(
    'click',
    function (e) {
      if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
      var a = e.target && e.target.closest ? e.target.closest('a[href]') : null;
      if (!a) return;
      if (a.target === '_blank' || a.hasAttribute('download')) return;
      var raw = a.getAttribute('href');
      if (!raw || raw.charAt(0) === '#' || /^(mailto|tel|javascript):/i.test(raw)) return;
      var u;
      try {
        u = new URL(a.href, location.href);
      } catch (err) {
        return;
      }
      if (u.origin !== location.origin) return;
      // 同页跳转（只改了 hash 或 query 相同）不该起进度条
      if (u.pathname === location.pathname && u.search === location.search) return;
      try {
        sessionStorage.setItem(KEY, '1');
      } catch (err) {}
      begin();
      // 目标页面被拦下（登录确认、客户端路由接管）时，4 秒后自己收掉，不留半条线挂在顶上
      clearTimeout(fallbackTimer);
      fallbackTimer = setTimeout(abort, 4000);
    },
    true
  );

  // 后退/前进：同样是「点了就等」，但 bfcache 恢复时新文档不会重新执行脚本，
  // 所以只处理非 persisted 的跳转
  window.addEventListener('pageshow', function (e) {
    if (e.persisted) {
      try {
        sessionStorage.removeItem(KEY);
      } catch (err) {}
      if (document.querySelector('.nav-prog')) done();
    }
  });

  /* ---------------- 访问统计 ---------------- */

  function track() {
    // 页面已经挂了外部统计（umami），就别再记一份，否则两边数字打架
    if (window.__PV_OFF__) return;
    // 尊重 DNT / GPC：这类请求一个字节都不发
    if (navigator.doNotTrack === '1' || window.doNotTrack === '1' || navigator.globalPrivacyControl) return;
    var payload = JSON.stringify({
      p: location.pathname + location.search,
      r: document.referrer || '',
    });
    try {
      if (navigator.sendBeacon) {
        // Blob 带上 type，服务端才能 request.json()
        navigator.sendBeacon('/api/pv', new Blob([payload], { type: 'application/json' }));
      } else {
        fetch('/api/pv', {
          method: 'POST',
          body: payload,
          headers: { 'content-type': 'application/json' },
          keepalive: true,
          credentials: 'omit',
        }).catch(function () {});
      }
    } catch (e) {}
  }

  function scheduleTrack() {
    // 只统计真实看到页面的人：标签页在后台的，等它真的被切到前台再说
    if (document.visibilityState === 'hidden') {
      document.addEventListener('visibilitychange', function once() {
        if (document.visibilityState === 'visible') {
          document.removeEventListener('visibilitychange', once);
          setTimeout(track, 1200);
        }
      });
      return;
    }
    var idle = window.requestIdleCallback || function (cb) {
      return setTimeout(cb, 1400);
    };
    idle(function () {
      setTimeout(track, 600);
    });
  }

  /* ---------------- 行为事件 ----------------
     三条事件共用一套口径：配了外部统计就不报（否则两边数字打架）、
     DNT/GPC 一票否决、走 sendBeacon 不占关键路径、出错一律吞掉。
     统计挂了不该在控制台留一片红字 —— 那会让人以为页面坏了。 */

  function ev(name, extra) {
    if (window.__PV_OFF__) return;
    if (navigator.doNotTrack === '1' || window.doNotTrack === '1' || navigator.globalPrivacyControl) return;
    var payload = JSON.stringify({ n: name, p: location.pathname + location.search, x: extra || '' });
    try {
      if (navigator.sendBeacon) {
        // 带 type 的 Blob，服务端才能 request.json()
        navigator.sendBeacon('/api/ev', new Blob([payload], { type: 'application/json' }));
      } else {
        fetch('/api/ev', {
          method: 'POST',
          body: payload,
          headers: { 'content-type': 'application/json' },
          keepalive: true,
          credentials: 'omit',
        }).catch(function () {});
      }
    } catch (e) {}
  }
  // 首页的搜索是内联脚本在处理，它需要这一份
  window.__ev = ev;

  /* 阅读完成的口径：正文尾部进入视口 且 从进页面算起停留超过 15 秒。

     只看滚动位置不够 —— 有人一进来就按 End 找文末的链接；
     只看时长也不够 —— 挂着标签页去吃饭，回来就算读完了。
     两个条件同时成立才算，一篇只发一次。

     15 秒是拍出来的：正文中位数约 2000 字，中文阅读速度 300-500 字/分钟，
     读完短篇大概 4 分钟；但「读完」在数据上只需要区分「点进来看一眼就走」
     和「真的在读」，15 秒足够分开这两拨人，又不会被正常的跳读误判成未完成。 */
  function watchRead(sig) {
    var body = document.querySelector('.post-body');
    if (!body) return;

    var start = Date.now();
    var sent = false;
    var ticking = false;

    function check() {
      ticking = false;
      if (sent) return;
      var r = body.getBoundingClientRect();
      var vh = window.innerHeight || 0;
      // 留 80px 余量：别要求精确滚到最后一行，很多文章的末尾是脚注和标签
      if (r.bottom > vh + 80) return;
      if (Date.now() - start < 15000) return;
      sent = true;
      off();
      ev('read');
    }

    function onScroll() {
      if (ticking || sent) return;
      ticking = true;
      window.requestAnimationFrame ? window.requestAnimationFrame(check) : setTimeout(check, 16);
    }

    function off() {
      window.removeEventListener('scroll', onScroll);
      window.removeEventListener('resize', onScroll);
    }

    window.addEventListener('scroll', onScroll, { passive: true, signal: sig });
    window.addEventListener('resize', onScroll, { passive: true, signal: sig });
    // 短文章一进来就到底了，之后再不会有滚动事件 —— 15 秒后自己补一次
    setTimeout(check, 15500);
  }

  /* 图片加载失败。正文图走 /img/，而这张站有个坑：R2 里没有原图时
     Worker 回的是 200 + 占位 SVG，不是 404 —— onerror 根本不会触发。
     所以判据不能只有 error，还要在 load 之后看 naturalWidth：
     占位图固定 320×180，对上了就是「这张图其实没有」。

     两条一起收，才能同时抓住「网络断了」和「R2 里没这个对象」。 */
  function watchImgs() {
    var imgs = document.querySelectorAll('.post-body img');
    for (var i = 0; i < imgs.length; i++) bind(imgs[i]);

    function bind(img) {
      var src = img.getAttribute('src') || '';
      if (src.indexOf('/img/') !== 0) return; // 站外图、自动封面不归这里管

      var done = false;
      function report() {
        if (done) return;
        done = true;
        // 报实际请求的那个地址（picture 选中后 currentSrc 才是真的）
        var u = img.currentSrc || img.src || '';
        u = u.split('?')[0];
        if (u.indexOf(location.origin) === 0) u = u.slice(location.origin.length);
        ev('img-error', u);
      }

      function checkSize() {
        if (img.naturalWidth === 320 && img.naturalHeight === 180) report();
      }

      img.addEventListener('error', report);
      img.addEventListener('load', checkSize);
      // 已经加载完的（缓存命中）不会再发 load，这里补一次。
      // complete 为真但 naturalWidth 为 0 的情况是「还没开始加载」，跳过。
      if (img.complete && img.naturalWidth) checkSize();
    }
  }

  /* ---------------- 页脚明暗三按钮 ----------------
     独立在这里、不塞进 theme.js：404 与系列页只加载 boot.js，不 import theme.js，
     放在模块里那两页会点不动。用事件委托 + 动态 import 复用同一套 apply()，
     过渡动画、localStorage 持久化、theme-color 都跟顶栏面板走一条路，不重复实现。 */
  function syncFootModes(mode) {
    var btns = document.querySelectorAll('.foot-mode[data-mode-pick]');
    for (var i = 0; i < btns.length; i++) {
      var on = btns[i].getAttribute('data-mode-pick') === mode;
      btns[i].classList.toggle('on', on);
      btns[i].setAttribute('aria-pressed', String(on));
    }
  }
  function initFootModes() {
    if (!document.querySelector('.foot-mode')) return;
    var cur = 'auto';
    try { cur = localStorage.getItem('x_mode') || document.documentElement.dataset.mpref || 'auto'; } catch (e) {}
    syncFootModes(cur);
    document.addEventListener('click', function (e) {
      var btn = e.target.closest && e.target.closest('.foot-mode[data-mode-pick]');
      if (!btn) return;
      import('/theme.js').then(function (m) {
        var p = m.pref();
        m.apply(p.theme, btn.getAttribute('data-mode-pick'));
        syncFootModes(btn.getAttribute('data-mode-pick'));
      });
    });
  }
  initFootModes();

  /* ---------------- Mermaid ----------------
     ```mermaid 代码块在 SSR 阶段只是 <pre> 里的源码（无 JS 也能读到原图数据），
     真正的图形由这里按需拉起。放在 boot.js 而不是单独文件：
     boot.js 本来就全站加载，多一个文件就多一次条件请求 + 一个哈希要维护；
     而 vendor 那 2.7MB 只在页面上真有 .mermaid-wrap 时才注入。
     顺序不能反：先有 mermaid 才能渲染，加载失败就保持源码可见 —— 空白比方块字更糟。 */
  /* Mermaid 的入口要可重入：读者页是 SSR 好的，块就在 HTML 里；
     而编辑器预览是动态生成的 —— 页面刚加载时一个块都没有，
     用户写完一段 mermaid 代码块之后才出现。所以这里不「没块就 return」，
     而是把 window.__rerenderMermaid 挂出去，由预览侧主动来叫。
     复制绑定与主题观察推迟到首次真要渲染时，空跑一遍没意义。 */
  function initMermaid() {
    var H = window.__ASSET_H__ || {};
    var a = H['/vendor/mermaid.min.js'] || {};
    var loading = false;
    var loaded = false;
    var wired = false;
    /* 源码 → 已渲染的 SVG，按「明暗模式 + 源码」缓存。
       编辑器预览每敲一次都会重建一遍 preview 的 DOM，节点是新的、类名也是新的；
       没有这层缓存的话，正文里有一张图，之后每一个字符都触发一次 mermaid.render。
       缓存只在这个页面生命周期内有效（换主题时 key 变，自动失效）。 */
    var svgCache = {};

    function wire() {
      if (wired) return;
      wired = true;

      /* 复制按钮：app.js 的 bindCopyButtons 按 .code-wrap 找 <code>，
         mermaid 块没有那个结构，只能自己绑一条。 */
      document.addEventListener('click', function (e) {
        var btn = e.target.closest && e.target.closest('[data-copy-mermaid]');
        if (!btn) return;
        var w = btn.closest('.mermaid-wrap');
        var pre = w && w.querySelector('.mm-src');
        var src = (w && w.getAttribute('data-src')) || (pre ? pre.textContent : '');
        if (!src || !navigator.clipboard) return;
        navigator.clipboard.writeText(src).then(
          function () {
            btn.textContent = '已复制';
            btn.classList.add('done');
            setTimeout(function () {
              btn.textContent = '复制';
              btn.classList.remove('done');
            }, 1400);
          },
          function () {}
        );
      });

      /* 切主题后重绘：mermaid 的配色是 initialize 时定死的，
         不重来一张图会在深色底上留一片白。只在已经画出来之后才重绘，
         避免和首次加载抢同一次渲染。 */
      var lastKey = '';
      new MutationObserver(function () {
        var d = document.documentElement;
        var key = (d.getAttribute('data-mode') || '') + '|' + (d.getAttribute('data-theme') || '');
        if (key === lastKey) return;
        lastKey = key;
        if (loaded && document.querySelector('.mermaid-wrap.is-rendered')) draw(true);
      }).observe(document.documentElement, { attributes: true, attributeFilter: ['data-mode', 'data-theme'] });
    }

    // force=false 时跳过已经画好的（编辑器预览每敲一次都调，全量重绘会卡）
    function draw(force) {
      var m = window.mermaid;
      if (!m) return;
      var dark = document.documentElement.getAttribute('data-mode') === 'dark';
      var cs = getComputedStyle(document.documentElement);
      var font = (cs.getPropertyValue('--font-body') || '').trim();
      try {
        m.initialize({
          startOnLoad: false,
          // strict：禁掉 <script> 与事件属性。笔记里的图不该有执行能力
          securityLevel: 'strict',
          // htmlLabels 关掉，标签走纯 SVG <text>，不产生 foreignObject 里的 HTML
          flowchart: { htmlLabels: false },
          theme: dark ? 'dark' : 'default',
          fontFamily: font || undefined,
        });
      } catch (err) {}

      var list = document.querySelectorAll('.mermaid-wrap');
      var i = 0;
      (function next() {
        if (i >= list.length) return;
        var w = list[i];
        var idx = i++;
        if (!force && w.classList.contains('is-rendered')) return next();
        var body = w.querySelector('.mm-body');
        var pre = w.querySelector('.mm-src');
        // 首次渲染源码在 <pre> 里；重绘时 <pre> 已经被 SVG 顶掉，得从 data-src 拿
        var src = (pre ? pre.textContent : '') || w.getAttribute('data-src') || '';
        if (!body || !src) return next();
        // 源码在 pre 被 SVG 顶掉之前先存一份副本：复制按钮与重绘都要用
        w.setAttribute('data-src', src);
        var ck = (dark ? 'd' : 'l') + '|' + src;
        if (!force && svgCache[ck]) {
          body.innerHTML = svgCache[ck];
          w.classList.add('is-rendered');
          return next();
        }
        w.classList.remove('is-error');
        // render 要一个唯一 id 来放临时容器，重绘时不能撞
        m.render('mmsvg' + idx + '_' + Date.now().toString(36), src)
          .then(function (r) {
            body.innerHTML = r.svg;
            svgCache[ck] = r.svg;
            w.classList.add('is-rendered');
            if (typeof r.bindFunctions === 'function') r.bindFunctions(body);
          })
          .catch(function () {
            // 语法错就明说，别让人对着源码猜哪里少了个箭头
            w.classList.add('is-error');
          })
          .then(next, next);
      })();
    }

    function ensure() {
      if (loaded || loading) return;
      loading = true;
      var s = document.createElement('script');
      s.src = '/vendor/mermaid.min.js' + (a.v ? '?v=' + a.v : '');
      if (a.i) s.integrity = a.i; // 同源资源不加 crossorigin，加了会被 CORS 拦死
      s.onload = function () {
        loaded = true;
        loading = false;
        draw(false);
      };
      s.onerror = function () {
        loading = false;
      };
      document.head.appendChild(s);
    }

    window.__rerenderMermaid = function (force) {
      if (!document.querySelector('.mermaid-wrap')) return;
      wire();
      ensure();
      if (loaded) draw(!!force);
    };
    // 读者页走到这里就该直接开画；编辑器页此时没块，钩子留着等预览
    window.__rerenderMermaid(false);
  }
  initMermaid();

  /* 页面级初始化：首屏跑一次，Pjax 换页后再跑一次。
     放成函数而不是就地执行，是因为换页后这几个绑定必须重来一遍 ——
     它们找的是当时 DOM 里的 .post-body，而这块 DOM 整个被换掉了。 */
  function refreshPage() {
    if (document.querySelector('.post-body')) {
      watchRead(window.pjaxScope());
      watchImgs();
    }
    /* 新页面若带 mermaid 块，这里才有人叫它开画：initMermaid 只在首屏跑过一次，
       它挂出去的 __rerenderMermaid 是留给「块是后来才出现的」这种情况的。 */
    if (typeof window.__rerenderMermaid === 'function') window.__rerenderMermaid(false);
  }
  refreshPage();
  document.addEventListener('pjax:load', refreshPage);

  /* ---------------- Pjax ----------------
     动态 import 而不是 <script src>：pjax.js 是模块（纯函数要能被单测 import），
     而模板里加一行 <script> 意味着 5 份模板各改一次 + 一份 integrity 要维护。

     两条判断：
     1) /admin 与 /editor 是整页应用，自己的路由和 Pjax 是两套东西，不加载。
     2) 加载失败一律吞掉 —— Pjax 是增强。真拿不到就每次整页跳转，
        网站照常能用，控制台也不该为此报红。 */
  (function () {
    var p = location.pathname;
    if (/^\/(admin|editor)(\/|$)/.test(p)) return;
    var H = window.__ASSET_H__ || {};
    var load = function (name) {
      var a = H[name] || {};
      return import(name + (a.v ? '?v=' + a.v : '')).catch(function () {});
    };
    load('/pjax.js');
    /* 音乐球：只在站上真配了曲目时才长出来（/music.json 里 tracks 为空就直接返回，
       连样式都不注入）。样式随部件注入，不占主样式表预算。 */
    load('/music.js');
    /* 未读红点：每页只打一次 /api/chat?after=<游标>，不轮询；聊天页自己不挂
       （那一页每轮结束会写回游标，红点在那儿恒为 0）。 */
    load('/chat-badge.js');
  })();

  /* ---------------- Service Worker（PWA 离线 + 可安装） ----------------
     放在 boot.js：它本来就全站加载、且不挂模块依赖 —— SW 注册挂了不该连累任何页面逻辑。

     三条判断都有具体原因：
     1) 只在安全上下文注册。SW 在 http 的非 localhost 上直接不可用，注册会抛；
        localhost / 127.0.0.1 是浏览器特例，本地要能验，所以放行。
     2) 等 load 之后再注册。它要抢网络和缓存，首屏不该跟它排队。
     3) 只有「之前已经有 controller」时才 reload。第一次访问安装完 SW 会立刻
        claim 当前页，此时 controllerchange 也会触发 —— 不判这一下，首访就会
        白刷一次。有旧的 controller 才说明这是「新版本接管」，刷一次是对的。 */
  if ('serviceWorker' in navigator) {
    var host = location.hostname;
    var secure = location.protocol === 'https:' || host === 'localhost' || host === '127.0.0.1';
    if (secure) {
      var hadController = !!navigator.serviceWorker.controller;
      var reloading = false;
      navigator.serviceWorker.addEventListener('controllerchange', function () {
        if (!hadController || reloading) return;
        reloading = true;
        location.reload();
      });
      var reg = function () {
        navigator.serviceWorker.register('/sw.js').then(function (r) {
          /* 注册成功 ≠ 检查过更新。浏览器对 SW 脚本的更新检查有自己的节流：
             导航时才查、且可能隔很久才比一次字节。不显式 update()，部署后
             读过的标签页会继续用旧 SW —— 旧 SW 手里那份 pages 缓存装着上
             一版 HTML，一旦网络抖动就拿来兜底，「打开正常、刷新就乱」正是
             这个窗口期（P-148）。update() 让它立刻比一次字节：脚本没变是
             no-op，变了当场装新的，activate 顺手清掉旧版本的两份缓存。 */
          if (r && typeof r.update === 'function') r.update().catch(function () {});
        }).catch(function () {});
      };
      if (document.readyState === 'complete') window.setTimeout(reg, 1200);
      else window.addEventListener('load', function () { window.setTimeout(reg, 1200); }, { once: true });
    }
  }

  if (document.readyState === 'complete') scheduleTrack();
  else window.addEventListener('load', scheduleTrack, { once: true });
})();
