// 前端公共层：API 封装 / 时间格式化 / 顶部导航 / 提示
import { avatarSrc } from '/avatar.js';

/* 图片加载失败兜底：CSP 之下不能再用 onerror 内联属性，统一在这里收 */
document.addEventListener(
  'error',
  (e) => {
    const el = e.target;
    if (!(el instanceof HTMLImageElement)) return;
    if (el.classList.contains('brand-avatar')) el.remove();
    else if (el.classList.contains('fav') && el.tagName === 'IMG') {
      /* 友链头像挂了就退回首字母占位，和没填头像的卡片同形，别留一块空白 */
      const nm = el.closest('.friend-card')?.querySelector('.nm');
      const name = nm
        ? [...nm.childNodes].filter((n) => n.nodeType === 3).map((n) => n.textContent).join('').trim()
        : '';
      const ph = document.createElement('span');
      ph.className = 'fav ph';
      ph.setAttribute('aria-hidden', 'true');
      ph.textContent = (name || '?').charAt(0).toUpperCase() || '?';
      el.replaceWith(ph);
    }
  },
  true // error 事件不冒泡，必须捕获阶段
);

export async function api(path, { method = 'GET', body, raw, signal } = {}) {
  const opts = { method, credentials: 'same-origin', headers: {} };
  if (signal) opts.signal = signal;
  if (body instanceof FormData) {
    opts.body = body;
  } else if (body !== undefined) {
    opts.headers['content-type'] = 'application/json';
    opts.body = JSON.stringify(body);
  }
  const res = await fetch(path, opts);
  if (raw) return res;
  let data;
  try {
    data = await res.json();
  } catch {
    data = { ok: false, error: `HTTP ${res.status}` };
  }
  if (!res.ok) throw Object.assign(new Error(data.error || `HTTP ${res.status}`), { status: res.status, data });
  return data;
}

export function fmtDate(s, withTime = false) {
  if (!s) return '';
  const d = new Date(String(s).replace(' ', 'T') + (String(s).includes('Z') ? '' : 'Z'));
  if (isNaN(d)) return s;
  const p = (n) => String(n).padStart(2, '0');
  const base = `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
  return withTime ? `${base} ${p(d.getHours())}:${p(d.getMinutes())}` : base;
}

export function fmtRelative(s) {
  if (!s) return '';
  const d = new Date(String(s).replace(' ', 'T') + (String(s).includes('Z') ? '' : 'Z'));
  if (isNaN(d)) return s;
  // 未来时间（时钟偏差、预排评论）一律说「刚刚」，别出现「-3 分钟前」
  const diff = Math.max(0, (Date.now() - d.getTime()) / 1000);
  if (diff < 60) return '刚刚';
  if (diff < 3600) return `${Math.floor(diff / 60)} 分钟前`;
  if (diff < 86400) return `${Math.floor(diff / 3600)} 小时前`;
  if (diff < 86400 * 30) return `${Math.floor(diff / 86400)} 天前`;
  // 超过一个月还不给「多久前」的话，就只剩一个日期 —— 三年后跟三个月后看着一样
  if (diff < 86400 * 365) return `${Math.floor(diff / (86400 * 30))} 个月前`;
  return `${Math.floor(diff / (86400 * 365))} 年前`;
}

/* 评论时间自愈。
   SSR 画的是「渲染那一刻」的多久前，而这份 HTML 会在边缘缓存最多 5 分钟，
   浏览器还可能再用自己那份 —— 页面开着不动时，「刚刚」可以一直是「刚刚」。
   加载时按 data-t 重算一遍，顺便把绝对时间塞进 title，悬停能看到准点。
   不设置定时器：评论区不常驻屏，每分钟重排一次 DOM 换不来什么。 */
export function refreshRelTimes(root = document) {
  const nodes = root.querySelectorAll('time.when[data-t]');
  for (const el of nodes) {
    const raw = el.getAttribute('data-t');
    const text = fmtRelative(raw);
    if (text && el.textContent.trim() !== text) el.textContent = text;
    el.title = fmtDate(raw, true);
  }
  return nodes.length;
}

/* 长评论折叠。
   阈值按「渲染后的高度」判，不按字数：同样 400 字，中文十二行、英文混排能到三十行，
   再夹一个代码块就更没准。量 scrollHeight 才是用户实际看到的东西。 */
const CMT_CLIP = 220;
export function enhanceComments(root = document) {
  let n = 0;
  for (const el of root.querySelectorAll('.cmt .text')) {
    if (el.dataset.enh === '1') continue;
    el.dataset.enh = '1';
    if (el.scrollHeight <= CMT_CLIP + 24) continue;
    el.classList.add('clipped');
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'cmt-more';
    btn.setAttribute('aria-expanded', 'false');
    btn.textContent = '展开全文';
    btn.addEventListener('click', () => {
      const clipped = el.classList.toggle('clipped');
      btn.textContent = clipped ? '展开全文' : '收起';
      btn.setAttribute('aria-expanded', String(!clipped));
    });
    el.after(btn);
    n++;
  }
  return n;
}

export const esc = (s = '') =>
  String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

let ME;
export async function me() {
  if (ME !== undefined) return ME;
  try {
    const r = await api('/api/me');
    ME = r.user;
  } catch {
    ME = null;
  }
  return ME;
}

export function toast(msg, ms = 2200) {
  let el = document.getElementById('__toast');
  if (!el) {
    el = document.createElement('div');
    el.id = '__toast';
    el.style.cssText =
      'position:fixed;left:50%;bottom:34px;transform:translateX(-50%) translateY(14px);z-index:9999;' +
      'padding:9px 18px;border-radius:999px;background:var(--fg);color:var(--bg);font-size:13.5px;' +
      'opacity:0;transition:.22s;pointer-events:none;box-shadow:0 8px 24px -12px rgba(0,0,0,.5);max-width:80vw;text-align:center';
    document.body.appendChild(el);
  }
  el.textContent = msg;
  requestAnimationFrame(() => {
    el.style.opacity = '1';
    el.style.transform = 'translateX(-50%) translateY(0)';
  });
  clearTimeout(el._t);
  el._t = setTimeout(() => {
    el.style.opacity = '0';
    el.style.transform = 'translateX(-50%) translateY(14px)';
  }, ms);
}

/* 站点信息 */
let SITE;
export async function site() {
  if (SITE) return SITE;
  const boot = window.__SITE__ || {};
  try {
    SITE = await api('/api/site');
  } catch {
    SITE = { name: boot.name || 'Exia Blog', desc: boot.desc || '', avatar: boot.avatar || '' };
  }
  // 首屏已经在 HTML 里注入了头像，接口没回来之前先用它，省一次闪烁
  if (!SITE.avatar && boot.avatar) SITE.avatar = boot.avatar;
  return SITE;
}

/* 顶部导航
   正常情况下 Worker 已经把 <header class="site"> 渲染进 HTML 了，这里只补用户态，
   首屏不会先空一块再长出来；万一没注入（旧缓存 / 直连静态资源）再整块兜底渲染。 */
function userNav(user, active) {
  const isEditor = active === 'editor' || active === 'mine';
  // 统计只有管理员看得到，普通用户连入口都不该出现
  const stats = user.is_admin
    ? `<a href="/admin/stats"${active === 'stats' ? ' class="active"' : ''}>统计</a>`
    : '';
  return `<a href="/editor"${isEditor ? ' class="active"' : ''}>${user.is_admin ? '后台' : '写作'}</a>${stats}
    <a href="/auth/logout" title="退出">${user.avatar ? `<img class="avatar-xs" src="${esc(avatarSrc(user.avatar, 40))}" alt="" loading="lazy" decoding="async">` : '退出'}</a>`;
}

export async function mountHeader(active = '') {
  const host = document.getElementById('site-header');
  const ssr = document.querySelector('header.site');
  const [user, s] = await Promise.all([me(), site()]);
  const siteName = s.name || host?.dataset.site || 'Exia Blog';

  // 标签页标题统一「页面 · 站点名」，SSR 没注入到（静态资源缓存/直连）时前端再兜一层
  const curTitle = document.title.trim();
  if (curTitle !== siteName && !curTitle.includes(siteName)) {
    document.title = !curTitle || curTitle === '首页' ? siteName : `${curTitle} · ${siteName}`;
  }

  if (ssr) {
    const { initSwitcher } = await import('/theme.js');
    const slot = document.getElementById('nav-user');
    if (slot) slot.innerHTML = user ? userNav(user, active) : '<a href="/login">登录</a>';
    initSwitcher();
    initNavToggle();
    return user;
  }

  const { initSwitcher } = await import('/theme.js');
  if (!host) return null;

  const siteDesc = (s.desc || '').trim();
  const links = [
    { href: '/', label: '首页', key: 'home' },
    { href: '/categories', label: '栏目', key: 'categories' },
    { href: '/series', label: '系列', key: 'series' },
    { href: '/archive', label: '归档', key: 'archive' },
    { href: '/friends', label: '友链', key: 'friends' },
    { href: '/about', label: '关于', key: 'about' },
  ];

  const avatar = s.avatar || '';
  // 有头像就显示，没有就退回首字母方块，导航不至于忽宽忽窄
  const brandMark = avatar
    ? `<img class="brand-avatar" src="${esc(avatarSrc(avatar, 64))}" alt="" width="32" height="32" loading="eager" decoding="async">`
    : `<span class="brand-avatar ph" aria-hidden="true">${esc((siteName || 'E').trim().charAt(0).toUpperCase())}</span>`;

  host.outerHTML = `
  <header class="site">
    <div class="inner">
      <a class="brand" href="/">${brandMark}<span class="brand-name">${esc(siteName)}<span class="dot">.</span></span></a>
      ${siteDesc && active !== 'home' ? `<span class="brand-desc" title="${esc(siteDesc)}">${esc(siteDesc)}</span>` : ''}
      <nav class="top" id="site-nav">
        ${links
          .map((l) =>
            `<a href="${l.href}"${active === l.key ? ' class="active" aria-current="page"' : ''}>${l.label}</a>`
          )
          .join('')}
        ${active === 'tag' ? `<span class="active" aria-current="page">#${esc(new URLSearchParams(location.search).get('t') || '')}</span>` : ''}
        <span id="nav-user">${user ? userNav(user, active) : '<a href="/login">登录</a>'}</span>
      </nav>
      <button class="nav-toggle" id="nav-toggle" type="button" aria-label="打开导航" aria-expanded="false" aria-controls="site-nav"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round"><path class="nt-a" d="M4 7h16"/><path class="nt-b" d="M4 12h16"/><path class="nt-c" d="M4 17h16"/></svg></button>
    </div>
  </header>`;
  initSwitcher();
  initNavToggle();
  return user;
}

/* 窄屏汉堡。CSS 在 640 以下把 nav 变成抽屉，这里只管开合。
   桌面端按钮是 display:none，绑了也不会被点到，所以不用判断视口。 */
export function initNavToggle() {
  const btn = document.getElementById('nav-toggle');
  const nav = document.getElementById('site-nav');
  if (!btn || !nav || btn.dataset.bound) return;
  btn.dataset.bound = '1';

  const set = (on) => {
    nav.classList.toggle('open', on);
    btn.classList.toggle('on', on);
    btn.setAttribute('aria-expanded', String(on));
    btn.setAttribute('aria-label', on ? '关闭导航' : '打开导航');
  };
  const close = () => set(false);

  btn.addEventListener('click', (e) => {
    e.stopPropagation();
    set(!nav.classList.contains('open'));
  });
  // 点了链接就收起来：同页锚点不会触发跳转重建，不主动收会一直挂着。
  // 色板也收 —— 主题面板是从底部弹的，抽屉开着会叠成两层背景，看着乱
  nav.addEventListener('click', (e) => {
    if (e.target.closest('a') || e.target.closest('.theme-btn')) close();
  });
  document.addEventListener('click', (e) => {
    if (!nav.contains(e.target) && !btn.contains(e.target)) close();
  });
  addEventListener('keydown', (e) => {
    if (e.key === 'Escape') close();
  });
  // 转屏/拉宽回到桌面布局时，别把 open 状态留在 DOM 上
  addEventListener('resize', () => {
    if (innerWidth > 640) close();
  }, { passive: true });
}

/* 复制代码按钮 */
export function bindCopyButtons(root = document) {
  root.addEventListener('click', (e) => {
    const btn = e.target.closest('[data-copy]');
    if (!btn) return;
    const wrap = btn.closest('.code-wrap');
    const code = wrap?.querySelector('pre.code-block > code:not(.gutter)');
    if (!code) return;
    navigator.clipboard.writeText(code.innerText).then(
      () => {
        btn.textContent = '已复制';
        btn.classList.add('done');
        clearTimeout(btn._t);
        btn._t = setTimeout(() => {
          btn.textContent = '复制';
          btn.classList.remove('done');
        }, 1400);
      },
      () => toast('复制失败')
    );
  });
}

/* 代码块增强：折叠 / 语言提示 / 点行号复制该行。
   全部前端补钩子，不碰 md.js 的 SSR 输出 —— html_content 是落库的，
   改一次渲染就得全量回填，为一个交互不值得。长块（data-lines>=20）才给折叠。 */
const LANG_HINT = {
  js: 'JavaScript', javascript: 'JavaScript', ts: 'TypeScript', typescript: 'TypeScript',
  jsx: 'JSX', tsx: 'TSX', py: 'Python', python: 'Python', sh: 'Shell', bash: 'Bash',
  shell: 'Shell', html: 'HTML', css: 'CSS', json: 'JSON', yaml: 'YAML', yml: 'YAML',
  sql: 'SQL', go: 'Go', rust: 'Rust', java: 'Java', c: 'C', cpp: 'C++', php: 'PHP',
  md: 'Markdown', markdown: 'Markdown', xml: 'XML', diff: 'Diff', dockerfile: 'Dockerfile',
};
export function enhanceCodeBlocks(root = document) {
  root.querySelectorAll('.code-wrap').forEach((wrap) => {
    // 语言徽章 hover 说人话：js → JavaScript，未知语言原样显示
    const lang = wrap.dataset.lang || '';
    const badge = wrap.querySelector('.code-lang');
    if (badge && lang) badge.title = `代码语言：${LANG_HINT[lang.toLowerCase()] || lang}`;

    const pre = wrap.querySelector('pre.code-block');
    const code = wrap && pre && pre.querySelector('code:not(.gutter)');
    if (!pre || !code) return;

    // 长块加折叠按钮，默认展开。按钮进已有的 .code-head，和复制并排。
    if ((+wrap.dataset.lines || 0) >= 20 && !wrap.querySelector('.fold-btn')) {
      const head = wrap.querySelector('.code-head');
      if (head) {
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'fold-btn';
        btn.textContent = '收起';
        btn.setAttribute('aria-expanded', 'true');
        btn.addEventListener('click', () => {
          const folded = wrap.classList.toggle('folded');
          btn.textContent = folded ? '展开' : '收起';
          btn.setAttribute('aria-expanded', String(!folded));
        });
        const copy = head.querySelector('.copy-btn');
        if (copy) head.insertBefore(btn, copy);
        else head.appendChild(btn);
      }
    }

    // 点行号复制那一行：gutter 是纯文本 "1\n2\n..."，用点击处相对顶部的
    // 行高比例定位是第几行，再从 code 的 innerText 取对应行。gutter 本身
    // user-select:none，选中复制本来就不带行号 —— 这里补的是「点一下」的便利。
    const gutter = pre.querySelector('.gutter');
    if (gutter && !gutter._lineBound) {
      gutter._lineBound = true;
      gutter.title = '点行号复制该行';
      gutter.addEventListener('click', (e) => {
        const lines = code.innerText.split('\n');
        if (!lines.length) return;
        // 用 Range 精确定位被点的字符，取其文本里第几个 \n
        let idx = 0;
        const r = document.caretRangeFromPoint ? document.caretRangeFromPoint(e.clientX, e.clientY) : null;
        if (r && gutter.contains(r.startContainer)) {
          const before = gutter.textContent.slice(0, r.startOffset);
          idx = (before.match(/\n/g) || []).length;
        } else {
          // 兜底：按点击 Y 在 gutter 内的比例估算
          const box = gutter.getBoundingClientRect();
          const lh = parseFloat(getComputedStyle(gutter).lineHeight) || 20;
          idx = Math.max(0, Math.min(lines.length - 1, Math.floor((e.clientY - box.top) / lh)));
        }
        const text = lines[idx];
        if (text == null) return;
        navigator.clipboard.writeText(text).then(
          () => toast(`已复制第 ${idx + 1} 行`),
          () => toast('复制失败')
        );
      });
    }
  });
}

/* iframe 懒加载兜底：消毒白名单目前不放行 iframe（clean.js 直接剥），
   站内正文还没有真实嵌入。这里只给将来兜底——哪天放行 B 站/YouTube 视频，
   hydrate 时补 loading=lazy，滚动到附近才拉起播放器，首屏不白拉一份流量。
   只补缺省值，不动已有的 loading 属性；CSS 已限宽的嵌入也不会被这行影响布局。 */
export function lazyIframes(root = document) {
  root.querySelectorAll?.('iframe:not([loading])').forEach((f) => {
    f.setAttribute('loading', 'lazy');
  });
}

/* 代码块横向滚动标记。
   渐隐不能常驻：短代码块根本没有可滚动的量，常驻会让它看起来"右边还有内容"。
   所以按 scrollWidth 判一次，滚到右端再撤掉。scroll 事件不冒泡，只能捕获。
   at-end 要和 overflowing 在同一次判定里落 —— 只在 scroll 回调里写的话，
   首屏就已经滚到末尾的块（编辑器里预览、锚点跳转后）会一直挂着渐隐。 */
export function bindCodeScroll(root = document, sig) {
  const marks = () => {
    for (const wrap of root.querySelectorAll('.code-wrap')) {
      const pre = wrap.querySelector('pre.code-block');
      if (!pre) continue;
      const over = pre.scrollWidth - pre.clientWidth > 4;
      wrap.classList.toggle('overflowing', over);
      wrap.classList.toggle('at-end', !over || pre.scrollLeft + pre.clientWidth >= pre.scrollWidth - 4);
    }
  };
  root.addEventListener(
    'scroll',
    (e) => {
      const pre = e.target;
      if (!pre || pre.tagName !== 'PRE') return;
      const wrap = pre.closest('.code-wrap');
      if (wrap) wrap.classList.toggle('at-end', pre.scrollLeft + pre.clientWidth >= pre.scrollWidth - 4);
    },
    true
  );
  let t = 0;
  addEventListener(
    'resize',
    () => {
      clearTimeout(t);
      t = setTimeout(marks, 180);
    },
    { passive: true, signal: sig }
  );
  marks();
  return marks;
}

/* 行内代码折行：默认整段不折（"Server-Timing" 断在连字符上，胶囊会裂成两截），
   只有「确实放不下」的才放开。所有宽度都量：桌面不再是安全的 —— 基础规则恒为
   nowrap，一整段「`code` 、 `code` …」没有断点，第 84 篇在 1440 下把页面撑到 1822px。
   判据必须是测量而不是字数：等宽字体里全角、连字符、字母占的宽度都不一样，
   按字符数估会把 24 个宽字符当成 24 个窄字符。
   [P-152] 判据是「它自己放不放得进一整行」，不是「这一行里还剩多少地方」：
   后者在「`code`、`code`…」这种顿号链里，会把一个只有 100px 的短胶囊判成 long，
   anywhere 随即在上一行的剩余空间处把它撕成两截（390 实测 `--fg #eef0ff`）。
   段落级断点由 `.md p:has(> code) { overflow-wrap: anywhere }` 提供，
   短胶囊因此能整段挪到下一行；只有自身宽度超过内容宽的才真的需要 anywhere + clone。
   做法：先给全部挂上 nowrap 的测量类 → 一次读布局 → 再一次性回写。
   读写分开只触发两次布局；逐元素「读一个写一个」会踩强制同步布局。 */
export function bindInlineCode(root = document, sig) {
  const mark = () => {
    const items = [...root.querySelectorAll('.md code')].filter((c) => !c.closest('pre'));
    if (!items.length) return;
    for (const c of items) c.classList.add('code-keep');
    /* 所在块的「内容右缘」：clientWidth 不含边框，clientLeft 是左内边距 */
    const blockOf = (el) => {
      for (let n = el.parentElement; n; n = n.parentElement) if (n.clientWidth) return n;
      return null;
    };
    const rows = items.map((c) => {
      const box = blockOf(c);
      if (!box) return { c, fits: true };
      /* nowrap 态下的自身宽度 vs 所在块内容宽：只有单独一行也放不下的
         才放开 anywhere；本行剩余空间不足由段落级断点解决（整段挪行）。 */
      const self = c.getBoundingClientRect().width;
      return { c, fits: self <= box.clientWidth + 1 };
    });
    for (const { c, fits } of rows) {
      c.classList.toggle('code-keep', fits);
      c.classList.toggle('code-long', !fits);
    }
  };
  let t = 0;
  addEventListener(
    'resize',
    () => {
      clearTimeout(t);
      t = setTimeout(mark, 180);
    },
    { passive: true, signal: sig }
  );
  mark();
  return mark;
}

/* 表格横向滚动标记 —— 和代码块同一套判据，但对象不同。
   窄屏 .md table 有 min-width:460（见 style.css 的 max-width:640 段），
   这是为了不把四列压成每列两个字。代价是表格比屏幕宽，而手机不显示滚动条，
   读者会以为最后一列不存在（实测 20 个代码块 17 个溢出、表格同样）。
   所以：真溢出才挂 overflowing，CSS 给右缘渐隐；滑到末尾再撤掉，
   否则最后一列的右边缘会永远糊着一层。 */
export function bindTableScroll(root = document, sig) {
  const marks = () => {
    for (const wrap of root.querySelectorAll('.md .table-wrap')) {
      const over = wrap.scrollWidth - wrap.clientWidth > 4;
      wrap.classList.toggle('overflowing', over);
      wrap.classList.toggle('at-end', !over || wrap.scrollLeft + wrap.clientWidth >= wrap.scrollWidth - 4);
    }
  };
  /* scroll 不冒泡（和代码块一样），只能捕获。容器自己滚，target 就是 .table-wrap。 */
  root.addEventListener(
    'scroll',
    (e) => {
      const w = e.target;
      if (!w || !w.classList || !w.classList.contains('table-wrap')) return;
      w.classList.toggle('at-end', w.scrollLeft + w.clientWidth >= w.scrollWidth - 4);
    },
    true
  );
  let t = 0;
  addEventListener(
    'resize',
    () => {
      clearTimeout(t);
      t = setTimeout(marks, 180);
    },
    { passive: true, signal: sig }
  );
  marks();
  return marks;
}

/* 阅读进度偏好：位置 top/bottom + 开关。存本机，服务端配置不掺和。
   读取时做白名单，localStorage 被塞了脏值也不会给 body 挂上是非 class。 */
const READ_KEY = 'x_readbar';
export function readBarPref() {
  let v = '';
  try { v = localStorage.getItem(READ_KEY); } catch {}
  return v === 'bottom' || v === 'off' ? v : 'top';
}
export function setReadBarPref(v) {
  const next = v === 'bottom' || v === 'off' ? v : 'top';
  try { localStorage.setItem(READ_KEY, next); } catch {}
  document.documentElement.dataset.readbar = next;
  applyReadBarPos();
  return next;
}
/* 把偏好落成 DOM 状态：bar 挪到底部用 class（CSS 只改 top/bottom），
   关掉时直接隐藏整条，百分比角标也一起收 —— 不该关了条线还留个数字。 */
export function applyReadBarPos() {
  const pref = readBarPref();
  document.documentElement.dataset.readbar = pref;
  const bar = document.querySelector('.read-bar');
  const pct = document.querySelector('.read-pct');
  if (bar) bar.classList.toggle('bottom', pref === 'bottom');
  if (bar) bar.classList.toggle('off', pref === 'off');
  if (pct) pct.classList.toggle('off', pref === 'off');
  return pref;
}

/* 阅读进度：顶部一条细线 + 右侧一颗百分比。两者共用同一份几何计算，
   同一次 rAF 里更新 —— 分别挂 scroll 监听会让一条 3000px 的长文每帧算两遍 rect。

   sig 是 Pjax 的「这一代页面」信号：换页时旧的那两个监听必须一起摘，
   否则看五篇文章就攒下五条 scroll 监听，各自对着已经摘掉的节点算 rect。 */
export function bindReadingProgress(root = document.querySelector('.post-body'), sig) {
  if (!root) return;
  let bar = document.querySelector('.read-bar');
  if (!bar) {
    bar = document.createElement('div');
    bar.className = 'read-bar';
    bar.setAttribute('aria-hidden', 'true');
    document.body.appendChild(bar);
  }
  /* 百分比数字给的是「精确一点的进度感」，纯装饰：不参与 Tab 序、不念给屏幕阅读器，
     窄屏直接不显示（正文本来就一屏宽，浮个角标只会挡字）。 */
  let pct = document.querySelector('.read-pct');
  if (!pct) {
    pct = document.createElement('div');
    pct.className = 'read-pct';
    pct.setAttribute('aria-hidden', 'true');
    pct.innerHTML = '<b>0</b><i>%</i>';
    document.body.appendChild(pct);
  }
  const num = pct.querySelector('b');
  applyReadBarPos();
  let raf = 0;
  const sync = () => {
    raf = 0;
    // 关掉时几何计算省掉 —— 元素已经 display:none，算了也看不见
    if (readBarPref() === 'off') return;
    const r = root.getBoundingClientRect();
    // 正文高度减去一屏，才是真正需要滚动的距离；不足一屏就不显示这条线
    const span = r.height - window.innerHeight;
    if (span <= 20) {
      bar.style.opacity = '0';
      bar.style.transform = 'scaleX(0)';
      pct.classList.remove('on');
      return;
    }
    const done = Math.min(1, Math.max(0, -r.top / span));
    bar.style.opacity = '1';
    bar.style.transform = `scaleX(${done.toFixed(4)})`;
    const n = Math.round(done * 100);
    if (num.textContent !== String(n)) num.textContent = String(n);
    // 两头都不显示：开头蹦个「1%」比没有更吵；读完了还挂个「100%」也是噪音，
    // 那条顶部进度条留在满格就够了
    pct.classList.toggle('on', done > 0.02 && done < 0.995);
  };
  const onScroll = () => {
    if (raf) return;
    raf = requestAnimationFrame(sync);
  };
  window.addEventListener('scroll', onScroll, { passive: true, signal: sig });
  window.addEventListener('resize', onScroll, { signal: sig });
  sync();
}

/* 沉浸式状态栏：文章页下滚收顶栏、上滚恢复，顶部全显。
   与阅读进度同一套纪律 —— scroll 里只排 rAF（passive 监听），
   rAF 里才读 scrollY；且只在状态真变化时写一次 class，不做逐帧 DOM 写入。
   .post-body 是文章页判据（首页/归档/后台都没有），没有就直接退出。 */
const IMM_TOP = 8;    // 顶部容差：这一区间一律全显
const IMM_START = 80; // 过这段距离才开始收，免得第一屏微滚就闪
const IMM_DELTA = 6;  // 方向死区：阈值附近微滚保持原状

/* 纯判定：给当前 y / 上一帧 y / 当前隐藏态，返回该不该隐藏。
   lastY 由调用方只在方向确定时更新，所以微小抖动不会逐帧累积成「下滚」。 */
export function shouldHideImmersiveHeader(y, lastY, hidden) {
  if (y <= IMM_TOP) return false;
  const d = y - lastY;
  if (d < -IMM_DELTA) return false; // 上滚：任何位置都恢复
  if (y < IMM_START) return hidden; // 页首附近只保持现状，不主动收起
  if (d > IMM_DELTA) return true;   // 下滚
  return hidden;                    // 微动保持
}

export function bindImmersiveHeader(root = document, sig) {
  if (!root.querySelector('.post-body')) return null;
  const header = root.querySelector('header.site');
  if (!header) return null;
  header.classList.add('immersive');
  let hidden = false;
  let lastY = window.scrollY || window.pageYOffset || 0;
  let raf = 0;
  const sync = () => {
    raf = 0;
    const y = window.scrollY || window.pageYOffset || 0;
    const next = shouldHideImmersiveHeader(y, lastY, hidden);
    // 死区内的微动不更新基准，否则慢慢滚会被拆成若干个小于 6px 的「静止」
    if (y <= IMM_TOP || Math.abs(y - lastY) > IMM_DELTA) lastY = y;
    if (next !== hidden) {
      hidden = next;
      header.classList.toggle('immersive-hidden', hidden);
    }
  };
  const onScroll = () => {
    if (raf) return;
    raf = requestAnimationFrame(sync);
  };
  window.addEventListener('scroll', onScroll, { passive: true, signal: sig });
  sync();
  return () => window.removeEventListener('scroll', onScroll);
}

/* 回到顶部：悬浮圆按钮，七套主题共用 */(function mountBackTop() {
  if (document.querySelector('.back-top')) return;
  const btn = document.createElement('button');
  btn.className = 'back-top';
  btn.type = 'button';
  btn.setAttribute('aria-label', '回到顶部');
  btn.title = '回到顶部';
  btn.innerHTML =
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 19V5"/><path d="m5 12 7-7 7 7"/></svg>';
  document.body.appendChild(btn);

  // 滞回：往下过 400 才露出，回到 320 才收起。
  // 单阈值（>360）在边界上微滚会让按钮一直淡入淡出，看着像动画没完没了地重播
  let shown = false;
  const sync = () => {
    const y = window.scrollY || window.pageYOffset || 0;
    if (!shown && y > 400) shown = true;
    else if (shown && y < 320) shown = false;
    btn.classList.toggle('on', shown);
  };
  window.addEventListener('scroll', sync, { passive: true });
  btn.addEventListener('click', () => window.scrollTo({ top: 0, behavior: 'smooth' }));
  sync();
})();

/* ---------- 正文图片灯箱 ----------
   点正文里的图开大图：Esc / 点遮罩 / 关闭按钮关，← → 切换同页图片。
   放大层纯客户端创建，SSR 与 html_content 一滴不碰；关掉 JS 时图片仍是正文
   里那张 <img>，右键可另存，原图直链不受影响。
   两个纯函数单独导出，test-lightbox.mjs 会真跑一次。 */
/* 图源：data-full 可显式指定原图；否则复用浏览器按 srcset 选好的 currentSrc
   （R2 代理链路，命中已有缓存），再退回 src。 */
export const lightboxSrc = (img) => (img && (img.dataset?.full || img.currentSrc || img.src)) || '';
/* 循环切换下标；len<=0 时恒为 0，空列表不会出现 NaN。 */
export const lightboxStep = (i, d, len) => (len > 0 ? (((i + d) % len) + len) % len : 0);

let lbState = null;
function ensureLb() {
  if (lbState) return lbState;
  const wrap = document.createElement('div');
  wrap.className = 'lb';
  wrap.setAttribute('role', 'dialog');
  wrap.setAttribute('aria-label', '图片预览');
  wrap.setAttribute('aria-modal', 'true');
  wrap.hidden = true;
  const stage = document.createElement('div');
  stage.className = 'lb-stage';
  const im = document.createElement('img');
  im.className = 'lb-img';
  im.alt = '';
  stage.appendChild(im);
  const close = document.createElement('button');
  close.type = 'button';
  close.className = 'lb-close';
  close.setAttribute('aria-label', '关闭预览');
  close.textContent = '✕';
  const prev = document.createElement('button');
  prev.type = 'button';
  prev.className = 'lb-nav lb-prev';
  prev.setAttribute('aria-label', '上一张');
  prev.textContent = '‹';
  const next = document.createElement('button');
  next.type = 'button';
  next.className = 'lb-nav lb-next';
  next.setAttribute('aria-label', '下一张');
  next.textContent = '›';
  const counter = document.createElement('div');
  counter.className = 'lb-counter';
  counter.setAttribute('aria-live', 'polite');
  wrap.append(close, prev, next, counter, stage);
  document.body.appendChild(wrap);
  wrap.addEventListener('click', (e) => {
    if (e.target === wrap || e.target === stage || e.target.closest('.lb-close')) closeLb();
    else if (e.target.closest('.lb-prev')) stepLb(-1);
    else if (e.target.closest('.lb-next')) stepLb(1);
  });
  addEventListener('keydown', (e) => {
    if (wrap.hidden) return;
    if (e.key === 'Escape') {
      e.preventDefault();
      closeLb();
    } else if (e.key === 'ArrowLeft') {
      e.preventDefault();
      stepLb(-1);
    } else if (e.key === 'ArrowRight') {
      e.preventDefault();
      stepLb(1);
    } else if (e.key === 'Tab') {
      // 焦点锁在遮罩里：role=dialog + aria-modal 的键盘部分，别让 Tab 跑到正文
      const items = [close, prev, next].filter((b) => !b.hidden);
      const at = items.indexOf(document.activeElement);
      if (e.shiftKey && at <= 0) {
        e.preventDefault();
        items[items.length - 1]?.focus();
      } else if (!e.shiftKey && at === items.length - 1) {
        e.preventDefault();
        items[0]?.focus();
      }
    }
  });
  /* 移动端上滑关闭：只认单指，passive 监听不拦截页面滚动。
     和 post.html 旧版同一套判据（阈值 64），移过来时不丢手势。 */
  let ty0 = null;
  stage.addEventListener(
    'touchstart',
    (e) => {
      if (e.touches.length !== 1) {
        ty0 = null;
        return;
      }
      ty0 = e.touches[0].clientY;
    },
    { passive: true }
  );
  stage.addEventListener(
    'touchend',
    (e) => {
      if (ty0 == null) return;
      const dy = (e.changedTouches[0]?.clientY ?? ty0) - ty0;
      ty0 = null;
      if (Math.abs(dy) > 64) closeLb();
    },
    { passive: true }
  );
  lbState = { wrap, stage, im, close, prev, next, counter, imgs: [], idx: 0, lastFocus: null };
  return lbState;
}
function paintLb() {
  const x = lbState;
  if (!x || x.wrap.hidden || !x.imgs.length) return;
  const img = x.imgs[x.idx];
  x.im.src = lightboxSrc(img);
  x.im.alt = img.alt || '';
  x.counter.textContent = `${x.idx + 1} / ${x.imgs.length}`;
  x.prev.hidden = x.next.hidden = x.imgs.length < 2;
  x.stage.scrollTop = 0;
  x.stage.scrollLeft = 0;
}
function openLb(imgs, idx) {
  const x = ensureLb();
  x.imgs = imgs;
  x.idx = idx;
  x.lastFocus = document.activeElement; // 关掉后回到触发的那张图
  paintLb();
  x.wrap.hidden = false;
  document.documentElement.style.overflow = 'hidden';
  requestAnimationFrame(() => x.wrap.classList.add('on'));
  x.close.focus();
}
function stepLb(d) {
  if (!lbState || lbState.wrap.hidden) return;
  lbState.idx = lightboxStep(lbState.idx, d, lbState.imgs.length);
  paintLb();
}
function closeLb() {
  if (!lbState || lbState.wrap.hidden) return;
  const x = lbState;
  x.wrap.classList.remove('on');
  document.documentElement.style.overflow = '';
  const hide = () => {
    x.wrap.hidden = true;
  };
  // reduced-motion 下没有淡出过渡，直接隐藏，别留一个看不见还吃事件的层
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) hide();
  else setTimeout(hide, 180);
  if (x.lastFocus && x.lastFocus.focus) x.lastFocus.focus();
}
/* 正文按事件委托挂一次即可（SSR 正文不重排）。取图范围收在 img 所在的 .md 内，
   不把导航头像、评论头像这类正文外的图混进切换序列。 */
export function bindLightbox(root = document) {
  if (root._lbBound) return;
  root._lbBound = true;
  root.addEventListener('click', (e) => {
    const img = e.target.closest('.md-img img, .md img');
    if (!img || !img.closest('.md')) return;
    e.preventDefault();
    const scope = img.closest('.md') || root;
    const imgs = [...scope.querySelectorAll('img')];
    const idx = imgs.indexOf(img);
    if (idx < 0) return;
    openLb(imgs, idx);
  });
}

/* 自定义右键菜单：只接管文章正文（.md.post-body）里的右键，正文外一律放浏览器原生菜单。
   纯前端补钩子，不动 SSR 落库 HTML；样式全由 JS 写 style 属性，HTML 源码保持零内联样式
   （CSP 之下也不能挂 onclick 之类），主题色直接吃 --bg/--fg。 */

/** 纯函数：把菜单左上角夹进视口，右侧/下方放不下就翻到另一侧。
   测试脚本会从源码里抽出这个函数真跑一遍，所以保持无 DOM 依赖。 */
export function contextMenuPos(x, y, w, h, vw, vh, gap = 6) {
  const pad = 8;
  let left = x + gap;
  if (left + w > vw - pad) left = x - w - gap;
  left = Math.min(Math.max(pad, vw - w - pad), Math.max(pad, left));
  let top = y + gap;
  if (top + h > vh - pad) top = y - h - gap;
  top = Math.min(Math.max(pad, vh - h - pad), Math.max(pad, top));
  return { left, top };
}

const CTX_ITEMS = [
  ['link', '复制链接'],
  ['search', '搜索选中文字'],
  ['top', '返回顶部'],
  ['theme', '切换深浅色'],
];
let ctxMenu = null;
let ctxSelection = '';
let ctxLink = '';
let ctxLastFocus = null;

function ensureCtxMenu() {
  if (ctxMenu) return ctxMenu;
  const menu = document.createElement('div');
  menu.id = 'ctx-menu';
  menu.className = 'ctx-menu';
  menu.setAttribute('role', 'menu');
  menu.setAttribute('aria-label', '正文右键菜单');
  menu.tabIndex = -1;
  menu.style.cssText =
    'position:fixed;left:0;top:0;z-index:10000;display:none;min-width:172px;padding:6px;' +
    'border-radius:12px;background:var(--bg,#fff);color:var(--fg,#222);' +
    'border:1px solid var(--line,rgba(128,128,128,.28));' +
    'box-shadow:0 14px 40px -16px rgba(0,0,0,.55);font:14px/1.45 inherit';
  for (const [cmd, label] of CTX_ITEMS) {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'ctx-item';
    b.setAttribute('role', 'menuitem');
    b.tabIndex = -1; // roving tabindex：进菜单后由 JS 聚焦，不塞进页面 Tab 序
    b.dataset.cmd = cmd;
    b.textContent = label;
    b.style.cssText =
      'display:block;width:100%;padding:8px 12px;border:0;border-radius:8px;' +
      'background:transparent;color:inherit;font:inherit;text-align:left;cursor:pointer';
    b.addEventListener('mouseenter', () => { b.style.background = 'var(--hover,rgba(128,128,128,.14))'; });
    b.addEventListener('mouseleave', () => { b.style.background = 'transparent'; });
    menu.appendChild(b);
  }
  menu.addEventListener('click', (e) => {
    const item = e.target.closest?.('[data-cmd]');
    if (!item || !menu.contains(item)) return;
    runCtxCmd(item.dataset.cmd);
  });
  menu.addEventListener('keydown', onCtxKeydown);
  document.body.appendChild(menu);
  ctxMenu = menu;
  return menu;
}

function closeCtxMenu(restoreFocus = false) {
  if (!ctxMenu || ctxMenu.style.display === 'none') return;
  ctxMenu.style.display = 'none';
  if (restoreFocus && ctxLastFocus?.isConnected) ctxLastFocus.focus?.();
  ctxLastFocus = null;
}

function onCtxKeydown(e) {
  const items = [...ctxMenu.querySelectorAll('[role="menuitem"]')];
  const i = items.indexOf(document.activeElement);
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
    e.preventDefault();
    if (items.length) items[(i + (e.key === 'ArrowDown' ? 1 : -1) + items.length) % items.length].focus();
  } else if (e.key === 'Home' || e.key === 'End') {
    e.preventDefault();
    items[e.key === 'Home' ? 0 : items.length - 1]?.focus();
  } else if (e.key === 'Tab') {
    // 不设键盘陷阱：Tab 直接放行走出菜单，顺手收起来
    closeCtxMenu();
  }
  // Ctrl+C / Ctrl+V / Cmd+C / Cmd+V 一律不碰：选中文本还在，原生复制粘贴照常
}

async function runCtxCmd(cmd) {
  closeCtxMenu();
  if (cmd === 'link') {
    try {
      await navigator.clipboard.writeText(ctxLink || location.href);
      toast('链接已复制');
    } catch {
      toast('复制失败');
    }
  } else if (cmd === 'search') {
    /* 本站搜索页就是首页的 ?q=（src/index.js 的 homeContext 只认 path === '/'），
       没有 /search 路由，跳 /search?q= 会 404。 */
    const q = ctxSelection.trim().slice(0, 60);
    if (!q) { toast('请先选中文字'); return; }
    location.href = `/?q=${encodeURIComponent(q)}`;
  } else if (cmd === 'top') {
    window.scrollTo({ top: 0, behavior: 'smooth' });
  } else if (cmd === 'theme') {
    try {
      // theme.js 首屏已由 header 动态 import 过，这里不会再发一次请求
      const { pref, apply } = await import('/theme.js');
      const p = pref();
      apply(p.theme, p.mode === 'dark' ? 'light' : 'dark');
    } catch {
      // 模块加载失败就退化到页脚 Mode 按钮（theme.js 的委托监听照常生效）
      const cur = document.documentElement.dataset.mpref || 'auto';
      document.querySelector(`[data-mode-pick="${cur === 'dark' ? 'light' : 'dark'}"]`)?.click();
    }
  }
}

function onCtxMenu(e) {
  const target = e.target instanceof Element ? e.target : null;
  // 正文范围门控：只有 .md.post-body 内才接管，导航/评论/页脚/编辑器预览继续用原生菜单
  if (!target?.closest('.md.post-body')) return;
  e.preventDefault();
  const sel = window.getSelection();
  ctxSelection = sel && !sel.isCollapsed ? sel.toString() : '';
  const a = target.closest('a');
  ctxLink = a ? a.href : location.href;
  ctxLastFocus = document.activeElement;
  const menu = ensureCtxMenu();
  menu.style.display = 'block';
  // 先显示再量尺寸，否则 offsetWidth/offsetHeight 都是 0
  const pos = contextMenuPos(e.clientX, e.clientY, menu.offsetWidth, menu.offsetHeight, innerWidth, innerHeight);
  menu.style.left = `${pos.left}px`;
  menu.style.top = `${pos.top}px`;
  menu.querySelector('[role="menuitem"]')?.focus();
}

/** 绑定正文右键菜单（模块加载时自动调用一次，重复调用无副作用）。 */
export function initContextMenu(root = document) {
  if (root._ctxBound) return;
  root._ctxBound = true;
  // contextmenu 用委托：正文是 SSR 直出的，客户端不重建这些节点
  root.addEventListener('contextmenu', onCtxMenu);
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') closeCtxMenu(true);
  });
  document.addEventListener('click', (e) => {
    if (!ctxMenu || ctxMenu.style.display === 'none') return;
    if (ctxMenu.contains(e.target)) return;
    closeCtxMenu();
  });
  // 滚动/缩放后菜单会脱离鼠标位置，直接收起比跟着飘更稳
  addEventListener('resize', () => closeCtxMenu(), { passive: true });
  addEventListener('scroll', () => closeCtxMenu(), { passive: true });
}
(function mountContextMenu() {
  initContextMenu();
})();
