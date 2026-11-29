/* 玻璃碎片背景 —— 「玻璃」主题的视觉签名。
   纯净底色上漂浮的半透明碎片，绕竖轴缓慢翻面（用 scale(cos) 近似）、鼠标视差、滚动漂移。

   为什么要自己写而不是引 three.js：站点 CSP 只放行同源脚本，且这里要的是 2D 图层不是 3D 场景；
   Canvas 2D 零依赖、限帧 30fps、标签页隐藏即停，比常驻满帧的 WebGL 省电一个量级。

   三条省电约定：prefers-reduced-motion 只画静态一帧；页面隐藏取消 rAF；打印前撤掉画布
   （fixed 画布会被打成一整块灰底）。 */
(function () {
  'use strict';

  var root = document.documentElement;
  var canvas = null;
  var ctx = null;
  var raf = 0;
  var W = 0;
  var H = 0;
  var dpr = 1;
  var shards = [];
  var tx = 0;
  var ty = 0;
  var mx = 0;
  var my = 0;
  var sy = 0;
  var last = -1e9;
  var running = false;

  var reduce = false;
  try {
    reduce = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  } catch (e) {}

  /* 蓝家族：与 --accent 同源，深浅两套按模式切换 */
  var PAL_LIGHT = [
    [66, 90, 239],
    [99, 125, 255],
    [143, 163, 255],
    [198, 208, 255]
  ];
  var PAL_DARK = [
    [96, 118, 250],
    [127, 149, 255],
    [168, 184, 255],
    [210, 219, 255]
  ];

  var isDark = function () {
    var m = root.getAttribute('data-mode');
    if (m === 'dark') return true;
    if (m === 'light') return false;
    try {
      return window.matchMedia('(prefers-color-scheme: dark)').matches;
    } catch (e) {
      return false;
    }
  };

  function build() {
    var n = W < 720 ? 10 : W < 1100 ? 16 : 28;
    shards = [];
    for (var i = 0; i < n; i++) {
      var sides = 3 + (i % 3);
      var pts = [];
      for (var k = 0; k < sides; k++) {
        var a = (k / sides) * Math.PI * 2 - Math.PI / 2;
        var r = 0.62 + Math.random() * 0.38;
        pts.push([Math.cos(a) * r, Math.sin(a) * r]);
      }
      shards.push({
        x: Math.random(),
        y: Math.random(),
        s: 34 + Math.random() * 88,
        pts: pts,
        rot: Math.random() * Math.PI * 2,
        spin: (Math.random() - 0.5) * 0.07,
        flip: 0.18 + Math.random() * 0.42,
        ph: Math.random() * 6.283,
        alpha: 0.075 + Math.random() * 0.085,
        par: 0.2 + Math.random() * 1.1,
        c: i % 4
      });
    }
    /* 远的先画：par 越大视差越强，视觉上更靠前 */
    shards.sort(function (a, b) {
      return a.par - b.par;
    });
  }

  function resize() {
    dpr = Math.min(window.devicePixelRatio || 1, 2);
    W = window.innerWidth;
    H = window.innerHeight;
    canvas.width = Math.round(W * dpr);
    canvas.height = Math.round(H * dpr);
    canvas.style.width = W + 'px';
    canvas.style.height = H + 'px';
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    build();
  }

  function draw(ts) {
    var t = ts / 1000;
    var pal = isDark() ? PAL_DARK : PAL_LIGHT;
    ctx.clearRect(0, 0, W, H);

    mx += (tx - mx) * 0.055;
    my += (ty - my) * 0.055;

    for (var i = 0; i < shards.length; i++) {
      var s = shards[i];
      var f = Math.cos(t * s.flip + s.ph);
      /* 侧面几乎成一条线时跳过：画了也看不见，白费一次 fill+stroke */
      if (Math.abs(f) < 0.05) continue;

      var px = s.x * W + mx * s.par * 26 + Math.sin(t * 0.11 + s.ph) * 16;
      var py = s.y * H + my * s.par * 26 + Math.cos(t * 0.09 + s.ph) * 12 - sy * s.par * 0.14;
      px = ((px % W) + W) % W;
      py = ((py % H) + H) % H;

      ctx.save();
      ctx.translate(px, py);
      ctx.rotate(s.rot + t * s.spin);
      ctx.scale(f, 1);
      ctx.beginPath();
      for (var k = 0; k < s.pts.length; k++) {
        var p = s.pts[k];
        if (k === 0) ctx.moveTo(p[0] * s.s, p[1] * s.s);
        else ctx.lineTo(p[0] * s.s, p[1] * s.s);
      }
      ctx.closePath();

      var c = pal[s.c];
      var a = s.alpha * (0.35 + Math.abs(f) * 0.65);
      var rgb = c[0] + ',' + c[1] + ',' + c[2];
      ctx.fillStyle = 'rgba(' + rgb + ',' + a.toFixed(3) + ')';
      ctx.fill();
      ctx.strokeStyle = 'rgba(' + rgb + ',' + (a * 2.2).toFixed(3) + ')';
      ctx.lineWidth = 1;
      ctx.stroke();
      ctx.restore();
    }
  }

  function loop(ts) {
    if (!running) return;
    raf = requestAnimationFrame(loop);
    /* 30fps 上限：翻面这种慢动作用不着 60 帧，省一半电 */
    if (ts - last < 33) return;
    last = ts;
    draw(ts);
  }

  function mount() {
    if (canvas) return;
    canvas = document.createElement('canvas');
    canvas.className = 'tessera-bg';
    canvas.setAttribute('aria-hidden', 'true');
    canvas.style.cssText =
      'position:fixed;inset:0;z-index:-1;pointer-events:none;opacity:.9;print-color-adjust:exact';
    (document.body || root).appendChild(canvas);
    ctx = canvas.getContext('2d');
    if (!ctx) {
      canvas.parentNode.removeChild(canvas);
      canvas = null;
      return;
    }
    resize();
    tx = mx = W / 2;
    ty = my = H / 2;
  }

  function start() {
    if (running) return;
    if (!canvas) mount();
    if (!canvas) return;
    running = true;
    last = -1e9;
    if (reduce) {
      draw(0);
      return;
    }
    raf = requestAnimationFrame(loop);
  }

  function stop() {
    running = false;
    if (raf) cancelAnimationFrame(raf);
    raf = 0;
  }

  function teardown() {
    stop();
    if (canvas && canvas.parentNode) canvas.parentNode.removeChild(canvas);
    canvas = null;
    ctx = null;
  }

  /* 标题滚动切换：下滑时博客名让位给文章名，悬停反向显示「返回首页」。
     这条是交互钩子，样式用 inline style 补，不占主题文件那 2000 B 的硬预算
     —— 主题表只管配色，行为归脚本。 */
  function initTitleSwap() {
    var h1 = document.querySelector('.post-head h1');
    var brand = document.querySelector('header.site .brand');
    var nameEl = brand && brand.querySelector('.brand-name');
    if (!h1 || !nameEl) return;
    var title = (h1.textContent || '').trim().slice(0, 40);
    if (!title) return;

    var titleEl = document.createElement('span');
    titleEl.className = 'nav-page-title';
    titleEl.setAttribute('aria-hidden', 'true');
    titleEl.textContent = title;
    titleEl.style.cssText =
      'position:absolute;left:36px;top:0;line-height:58px;max-width:240px;' +
      'overflow:hidden;white-space:nowrap;text-overflow:ellipsis;pointer-events:none;' +
      'opacity:0;transform:translateY(100%);transition:opacity .25s,transform .25s';
    nameEl.style.transition = 'opacity .25s,transform .25s';
    brand.style.position = 'relative';
    brand.appendChild(titleEl);

    var scrolled = false;
    var hovered = false;
    function apply() {
      var swapped = scrolled && !hovered;
      nameEl.style.opacity = swapped ? '0' : '1';
      nameEl.style.transform = swapped ? 'translateY(-100%)' : 'none';
      titleEl.style.opacity = swapped ? '1' : '0';
      titleEl.style.transform = swapped ? 'none' : 'translateY(100%)';
      titleEl.textContent = hovered && scrolled ? '返回首页' : title;
    }
    function onScroll() {
      var next = (window.pageYOffset || 0) > 120;
      if (next === scrolled) return;
      scrolled = next;
      apply();
    }
    brand.addEventListener('mouseenter', function () {
      hovered = true;
      apply();
    });
    brand.addEventListener('mouseleave', function () {
      hovered = false;
      apply();
    });
    window.addEventListener('scroll', onScroll, { passive: true });
    onScroll();
  }

  var want = function () {
    return root.getAttribute('data-theme') === 'tessera';
  };

  function sync() {
    if (want()) start();
    else teardown();
  }

  try {
    new MutationObserver(sync).observe(root, {
      attributes: true,
      attributeFilter: ['data-theme', 'data-mode']
    });
  } catch (e) {}

  window.addEventListener(
    'resize',
    function () {
      if (!canvas) return;
      resize();
      if (reduce) draw(0);
    },
    { passive: true }
  );

  window.addEventListener(
    'mousemove',
    function (e) {
      if (!canvas) return;
      tx = e.clientX;
      ty = e.clientY;
    },
    { passive: true }
  );

  window.addEventListener(
    'scroll',
    function () {
      sy = window.pageYOffset || 0;
    },
    { passive: true }
  );

  document.addEventListener('visibilitychange', function () {
    if (document.hidden) stop();
    else if (want()) start();
  });

  window.addEventListener('beforeprint', teardown);
  window.addEventListener('afterprint', sync);

  sync();
  if (want()) initTitleSwap();
})();
