/* 文章页主色跟随封面图。
   只从 og:image 取图，且只处理同域资源：跨域图会让 canvas 被 taint，
   getImageData 直接抛 SecurityError；这里选择静默跳过，而不是给 img 加
   crossorigin 去赌对方 CORS 头（同源图加了 crossorigin 反而会被拦死）。
   取色失败一律不动 CSS 变量，安知鱼主题自己的 #425aef 天然兜底。
   不做颜色过渡动画：prefers-reduced-motion 的用户也不该被闪一下。
   本文件顶层没有 DOM 访问，Node 可以直接 import computeAccent 做单测。 */

export const DEFAULT_ACCENT = '#425aef';
const DEFAULT_SOFT = '#eaf0ff';

const clamp255 = (n) => Math.max(0, Math.min(255, Math.round(n)));
const toHex = (r, g, b) =>
  '#' + [r, g, b].map((v) => clamp255(v).toString(16).padStart(2, '0')).join('');

/* WCAG 2.1 相对亮度；对比度以纯白底 (#fff) 为基准。 */
function relLum(r, g, b) {
  const ch = (v) => {
    const s = v / 255;
    return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
  };
  return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b);
}
const contrastOnWhite = (r, g, b) => 1.05 / (relLum(r, g, b) + 0.05);

/* 向深色方向按比例收，色相不变；每步至少减 2，60 步足够从纯白收敛到 4.5:1。 */
function darkenForContrast(r, g, b) {
  let rr = r, gg = g, bb = b;
  let guard = 0;
  while (contrastOnWhite(rr, gg, bb) < 4.5 && guard++ < 60) {
    rr = Math.max(0, rr - Math.max(2, rr * 0.06));
    gg = Math.max(0, gg - Math.max(2, gg * 0.06));
    bb = Math.max(0, bb - Math.max(2, bb * 0.06));
  }
  return [rr, gg, bb];
}

/* 与背景色混合；t 是背景占比。浅色底用 0.88 白，得到类似 #eaf0ff 的柔和底。 */
function mix(r, g, b, bg, t) {
  return toHex(r + (bg[0] - r) * t, g + (bg[1] - g) * t, b + (bg[2] - b) * t);
}

/**
 * 纯函数：把 0..255 的 RGB 收敛成一组链接可读的强调色。
 * 非法输入（非 number / NaN / Infinity / 越界）一律回落主题默认值。
 * @returns {{accent: string, soft: string}}
 */
export function computeAccent(r, g, b) {
  const ok = [r, g, b].every(
    (v) => typeof v === 'number' && Number.isFinite(v) && v >= 0 && v <= 255
  );
  if (!ok) return { accent: DEFAULT_ACCENT, soft: DEFAULT_SOFT };

  const [rr, gg, bb] = darkenForContrast(r, g, b);
  return {
    accent: toHex(rr, gg, bb),
    soft: mix(rr, gg, bb, [255, 255, 255], 0.88),
  };
}

function isDarkColor(css) {
  const m = String(css).match(/#([0-9a-f]{3,8})\b/i);
  if (!m) return false;
  let h = m[1];
  if (h.length === 3) h = h.split('').map((c) => c + c).join('');
  if (h.length !== 6) return false;
  const lum = relLum(parseInt(h.slice(0, 2), 16), parseInt(h.slice(2, 4), 16), parseInt(h.slice(4, 6), 16));
  return lum < 0.35;
}

/* 取当前页面封面，提取主色并写到根元素。只给文章页调用。 */
export function applyCoverAccent() {
  try {
    const meta = document.querySelector('meta[property="og:image"]');
    const head = document.querySelector('.post-head');
    if (!head && !meta) return;
    const raw = meta && meta.getAttribute('content');
    if (!raw) return;

    const url = new URL(raw, location.href);
    if (url.protocol !== 'http:' && url.protocol !== 'https:') return;
    if (url.origin !== location.origin) return;

    // 暗色主题下白底 4.5:1 的收敛方向会把字压暗，反而伤可读性，
    // 所以暗色保持主题原色，不覆盖。
    const root = document.documentElement;
    if (isDarkColor(getComputedStyle(root).getPropertyValue('--bg'))) return;

    const img = new Image();
    img.decoding = 'async';

    /* Pjax 换页时这颗色必须撤掉：不清的话从文章页退回首页，整站还挂着上一篇
       封面取出来的主色。顺带把还在飞的这次取色标成废弃 —— 图解码完可能已经是
       下一页了，那时候再写变量，写的是别人的页面。 */
    let stale = false;
    if (window.__pjaxScrub) {
      window.__pjaxScrub(() => {
        stale = true;
        root.style.removeProperty('--accent');
        root.style.removeProperty('--accent-soft');
      });
    }

    img.onload = () => {
      if (stale) return;
      try {
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = 32;
        const ctx = canvas.getContext('2d', { willReadFrequently: true });
        if (!ctx) return;
        ctx.drawImage(img, 0, 0, 32, 32);
        const { data } = ctx.getImageData(0, 0, 32, 32);
        let r = 0, g = 0, b = 0, n = 0;
        for (let i = 0; i < data.length; i += 4) {
          if (data[i + 3] < 128) continue;
          r += data[i]; g += data[i + 1]; b += data[i + 2]; n++;
        }
        if (!n) return;
        const { accent, soft } = computeAccent(r / n, g / n, b / n);
        root.style.setProperty('--accent', accent);
        root.style.setProperty('--accent-soft', soft);
      } catch (_) {
        /* getImageData 失败（taint / 解码异常）就保持默认，不抛错 */
      }
    };
    img.onerror = () => {}; // 图片 404 / 加载失败：静默
    img.src = url.href;
  } catch (_) {
    /* URL 非法等：静默 */
  }
}
