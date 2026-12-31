// 风格（主题）系统：1 套预设 × 浅/深/跟随系统
// 偏好在 localStorage，站点默认值由服务端注入 window.__THEME_DEFAULT__

export const THEMES = [
  { id: 'anzhiyu', name: '安知鱼', desc: '蓝紫 · 悬浮胶囊与大圆角卡', sw: ['#f7f9fe', '#e3e8f4', '#425aef'] },
];

export const MODES = [
  { id: 'auto', name: '跟随系统' },
  { id: 'light', name: '浅色' },
  { id: 'dark', name: '深色' },
];

const K_THEME = 'x_theme';
const K_MODE = 'x_mode';

const ROOT = document.documentElement;

/* 切换瞬间的颜色过渡：给 html 临时挂 theme-transition，CSS 只过渡 color/bg ——
   不碰 width/height/margin 这类布局属性，杜绝 CLS。常态无 transition，
   首屏、滚动、hover 都不会带动画。reduced-motion 是第一道硬开关，直接跳过。 */
let animTimer = 0;
let animOff = null;
function flashTransition() {
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  // 连续切换：先把上一次的监听和定时器撤掉，避免旧回调提前摘掉这次的 class
  if (animOff) { ROOT.removeEventListener('transitionend', animOff); animOff = null; }
  clearTimeout(animTimer);
  ROOT.classList.add('theme-transition');
  const done = () => {
    ROOT.classList.remove('theme-transition');
    if (animOff) { ROOT.removeEventListener('transitionend', animOff); animOff = null; }
    clearTimeout(animTimer);
  };
  // 子元素的过渡会冒泡到 ROOT，只认 ROOT 自身触发的那一次；
  // 只认颜色属性，border/transform 之类不算「这次颜色切换结束」。
  animOff = (e) => {
    if (e.target === ROOT && (e.propertyName === 'color' || e.propertyName === 'background-color')) done();
  };
  ROOT.addEventListener('transitionend', animOff);
  /* transitionend 不保证触发：主题 CSS 还在异步加载、或前后颜色值相同（比如只换
     风格不换明暗）时就没有过渡事件。留一个定时兜底，比 .28s 略长，确保 class 一定被摘掉。 */
  animTimer = setTimeout(done, 400);
}
const DEFAULT = () => (window.__THEME_DEFAULT__ && window.__THEME_DEFAULT__.theme) || 'anzhiyu';
const DEFAULT_MODE = () => (window.__THEME_DEFAULT__ && window.__THEME_DEFAULT__.mode) || 'auto';

export function isValidTheme(id) {
  return THEMES.some((t) => t.id === id);
}

export function isValidMode(id) {
  return MODES.some((m) => m.id === id);
}

/* ?theme=<id> 临时预览：优先级最高，且完全不落盘 —— 刷新还在，是因为参数还在
   URL 上，不是因为我们记住了它。白名单必须与 src/themeboot.js 里那段一致
   （纯字母数字 2–16 位）：这个值会被拼进 /theme/<id>.css 的 href。 */
function previewId() {
  try {
    const t = new URLSearchParams(location.search).get('theme') || '';
    return /^[a-z0-9]{2,16}$/.test(t) ? t : '';
  } catch {
    return '';
  }
}

/** 当前偏好（预览 > 存过 > 站点默认） */
export function pref() {
  let theme = null;
  let mode = null;
  try {
    theme = localStorage.getItem(K_THEME);
    mode = localStorage.getItem(K_MODE);
  } catch {}
  const pv = previewId();
  return {
    theme: isValidTheme(pv) ? pv : isValidTheme(theme) ? theme : ROOT.dataset.theme || DEFAULT(),
    mode: isValidMode(mode) ? mode : ROOT.dataset.mpref || DEFAULT_MODE(),
  };
}

function systemDark() {
  return !!(window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches);
}

/* 主题要不要额外请求，看资源清单，不看主题名：清单里没有 /theme/<id>.css，
   就说明这套变量编在主样式表里（纸韵、安知鱼）。以前这里与 apply() 各写了一份
   主题名判断，加主题必漏一处。 */
function themeAsset(theme) {
  return (window.__ASSET_H__ || {})[`/theme/${theme}.css`] || null;
}

/* 主题样式表现在是按需加载的：style.css 里只有纸韵的 :root，
   其余每套一个 /theme/<id>.css。切到没加载过的主题时先把文件拿到手再改 data-theme，
   反过来的话会有一两帧「变量还是上一套」的错配，比闪一下白更难看。 */
function ensureThemeCss(theme) {
  if (!themeAsset(theme)) return Promise.resolve();
  const id = `tcss-${theme}`;
  if (document.getElementById(id)) return Promise.resolve();
  return new Promise((resolve) => {
    const l = document.createElement('link');
    l.id = id;
    l.rel = 'stylesheet';
    /* integrity 必须在 href 之前设：href 一旦赋值浏览器就开始取资源，
       之后再写 integrity 不会重来一次校验。哈希表由 head 里的内联脚本下发
       （window.__ASSET_H__），没拿到就退化成不带校验的普通请求。 */
    const a = themeAsset(theme) || {};
    if (a.i) l.integrity = a.i;
    l.href = `/theme/${theme}.css${a.v ? `?v=${a.v}` : ''}`;
    // 加载失败也放行：样式缺一份总比点不动强
    l.onload = resolve;
    l.onerror = resolve;
    document.head.appendChild(l);
  });
}

/* SSR 首屏给了两条 theme-color（浅 + 系统暗色兜底）。JS 一旦跑起来，实际模式
   以用户选择为准，不再让浏览器的 prefers-color-scheme 抢着决定顶栏色：
   删掉 media 那条，只留一条并写成当前 --bg。否则用户手动选浅色、系统却是暗色时，
   media 那条会赢，页面亮着而地址栏是黑的 —— 比首屏闪一下更持久的「一眼假」。 */
function syncThemeColor() {
  const metas = document.querySelectorAll('meta[name="theme-color"]');
  for (const meta of metas) {
    if (meta.hasAttribute('media')) {
      meta.remove();
      continue;
    }
    const bg = getComputedStyle(ROOT).getPropertyValue('--bg').trim();
    if (bg) meta.setAttribute('content', bg);
  }
}

/** 应用主题；persist=false 时只改不存（用于"跟随系统"下响应系统变化） */
export function apply(theme, mode, persist = true) {
  if (!isValidTheme(theme)) theme = 'anzhiyu';
  if (!isValidMode(mode)) mode = 'auto';

  const run = () => {
    const dark = mode === 'dark' || (mode === 'auto' && systemDark());
    flashTransition();
    ROOT.setAttribute('data-theme', theme);
    ROOT.setAttribute('data-mode', dark ? 'dark' : 'light');
    ROOT.setAttribute('data-mpref', mode);

    if (persist) {
      try {
        localStorage.setItem(K_THEME, theme);
        localStorage.setItem(K_MODE, mode);
      } catch {}
      dropPreview();
    }
    syncThemeColor();
    syncUI();
    return { theme, mode, dark };
  };

  if (document.getElementById(`tcss-${theme}`) || !themeAsset(theme)) return run();
  ensureThemeCss(theme).then(run);
  // 样式到位前先不动 DOM，返回值只是给调用方一个乐观值
  return { theme, mode, dark: mode === 'dark' || (mode === 'auto' && systemDark()) };
}

/* 手动选过就不再是「预览」了：把 ?theme= 摘掉。
   预览本身不落盘，参数留着的话下次刷新又会跳回预览那套，
   读者会以为自己的选择没生效。 */
function dropPreview() {
  if (!previewId()) return;
  try {
    const u = new URL(location.href);
    u.searchParams.delete('theme');
    history.replaceState(null, '', u.pathname + u.search + u.hash);
  } catch {}
}

/* 页脚明暗三档由 boot.js 委托监听并同步选中态；这里在快捷键/系统变化触发
   apply() 后补一次同步，保证三档按钮与实际 mode 一致。 */
function syncUI() {
  const { mode } = pref();
  document.querySelectorAll('[data-mode-pick]').forEach((el) => {
    el.classList.toggle('on', el.dataset.modePick === mode);
    el.setAttribute('aria-pressed', String(el.dataset.modePick === mode));
  });
}

/* 系统配色变化时，只在"跟随系统"下响应 */
if (window.matchMedia) {
  const mq = window.matchMedia('(prefers-color-scheme: dark)');
  const onChange = () => {
    const p = pref();
    if (p.mode === 'auto') apply(p.theme, 'auto', false);
  };
  mq.addEventListener ? mq.addEventListener('change', onChange) : mq.addListener(onChange);
}
