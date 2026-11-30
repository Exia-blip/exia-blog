// 正文图片灯箱守门：静态钩子锁住接线与 a11y，纯函数真跑一次。
// 实现在 public/app.js（全站共用一份，不引第三方、不多一次请求）。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

const ROOT = fileURLToPath(new URL('..', import.meta.url));
const read = (rel) => readFileSync(join(ROOT, rel), 'utf8');
const app = read('public/app.js');
const post = read('public/post.html');
const md = read('public/md.js');
const css = read('public/style.css');

let pass = 0;
const t = (name, fn) => {
  fn();
  pass++;
  console.log(`  ok  ${name}`);
};

const at = app.indexOf('/* ---------- 正文图片灯箱 ----------');
assert.ok(at > 0, 'app.js 里找不到灯箱实现');
const lb = app.slice(at);

t('灯箱实现在 app.js，文章页只做接线', () => {
  assert.ok(lb.includes('export function bindLightbox('), 'app.js 缺 bindLightbox 导出');
  assert.ok(post.includes('bindLightbox();'), '文章页 hydrate 未接线灯箱');
  assert.match(
    post,
    /import\s*\{[^}]*\bbindLightbox\b[^}]*\}\s*from\s*['"]\/app\.js['"]/,
    '文章页没有从 /app.js 导入 bindLightbox'
  );
  assert.ok(!/function ensureLb\(/.test(post), 'post.html 还残留内联灯箱实现（双份遮罩）');
});

t('事件委托 + 正文图片选择器（.md img / .md-img img）', () => {
  assert.match(lb, /addEventListener\('click'/, '缺事件委托');
  assert.match(lb, /\.closest\('\.md-img img, \.md img'\)/, '没认 .md-img img 与 .md img');
  assert.match(lb, /e\.preventDefault\(\)/, '点图没拦默认行为');
});

t('键盘可操作：Esc 关闭 + 左右箭头切换', () => {
  assert.match(lb, /e\.key === 'Escape'/, '缺 Esc 关闭');
  assert.match(lb, /e\.key === 'ArrowLeft'/, '缺 ← 上一张');
  assert.match(lb, /e\.key === 'ArrowRight'/, '缺 → 下一张');
  assert.match(lb, /e\.key === 'Tab'/, '缺焦点锁（Tab 会跑到遮罩外）');
});

t('a11y：role=dialog + aria-modal + 焦点移入并恢复', () => {
  assert.match(lb, /setAttribute\('role', 'dialog'\)/, '遮罩缺 role=dialog');
  assert.match(lb, /setAttribute\('aria-modal', 'true'\)/, '遮罩缺 aria-modal');
  assert.match(lb, /x\.close\.focus\(\)/, '打开时焦点没移进遮罩');
  assert.match(lb, /x\.lastFocus = document\.activeElement/, '没记住触发前的焦点');
  assert.match(lb, /x\.lastFocus\.focus\(\)/, '关闭时焦点没还回去');
  assert.match(lb, /setAttribute\('aria-label', '上一张'\)/, '上一张按钮缺可读名');
  assert.match(lb, /setAttribute\('aria-label', '下一张'\)/, '下一张按钮缺可读名');
});

t('点遮罩关闭 + 图源 data-full 优先、复用 currentSrc', () => {
  assert.match(lb, /e\.target === wrap \|\| e\.target === stage/, '点遮罩没关');
  assert.match(lb, /dataset\?\.full/, '不支持 data-full 指定原图');
  assert.match(lb, /currentSrc \|\| img\.src/, '没复用已选中的 R2 图片 URL');
});

t('灯箱纯 DOM 创建，不碰 SSR / 原图直链', () => {
  const ensureLb = app.match(/function ensureLb\(\)[\s\S]*?\n\}/)?.[0] || '';
  const bindFn = app.match(/export function bindLightbox\([\s\S]*?\n\}/)?.[0] || '';
  assert.ok(ensureLb && bindFn, '灯箱函数块提取失败');
  assert.match(ensureLb, /createElement\('div'\)/, '遮罩应纯 DOM 创建');
  assert.ok(!/innerHTML\s*=/.test(ensureLb), '灯箱不该用 innerHTML 拼结构');
  assert.ok(!/removeAttribute\(['"]href['"]\)/.test(bindFn), '不该删图片外链');
  assert.match(md, /<figure class="md-img">\$\{inline\(line\.trim\(\)\)\}/, 'md.js 不再把图包进 .md-img，灯箱选择器会失效');
  assert.match(md, /<img src="\$\{url\}"/, 'md.js 不再输出带 src 的 <img>，无 JS 时原图直链断了');
});

t('样式齐备：遮罩 / 箭头 / 计数器 / reduced-motion', () => {
  assert.match(css, /\.lb\s*\{[^}]*position:\s*fixed[^}]*z-index:\s*10000/, '缺灯箱遮罩样式');
  assert.match(css, /\.lb-stage\s*\{[^}]*touch-action:\s*none/, '灯箱应关掉手势');
  assert.match(css, /\.lb-nav\s*\{[^}]*position:\s*absolute/, '缺左右箭头样式');
  /* 箭头自身不声明 display，UA 的 [hidden]{display:none} 就够；真加了 display，
     hidden-guard --check 会报红并补回。这里守的是「没有 display」这个前提。 */
  const navRules = css.match(/\.lb-nav[^{}]*\{[^{}]*\}/g) || [];
  const navDisplay = navRules.filter((r) => !/\[hidden\]/.test(r.split('{')[0]) && /display\s*:/.test(r));
  assert.equal(navDisplay.length, 0, '单图时箭头藏不干净：.lb-nav 上写了 display，hidden 会被顶掉');
  assert.match(css, /\.lb-counter\s*\{/, '缺张数计数器样式');
  assert.match(css, /@media \(prefers-reduced-motion: reduce\)\s*\{[^}]*\.lb/, '灯箱未尊重 reduced-motion');
});

t('移动端上滑关闭保留（阈值 64，单指）', () => {
  assert.match(lb, /stage\.addEventListener\(\s*'touchstart'/, '缺 touchstart 起点记录');
  assert.match(lb, /stage\.addEventListener\(\s*'touchend'/, '缺 touchend 位移判断');
  assert.match(lb, /Math\.abs\(dy\)\s*>\s*64/, '上滑关闭阈值缺失');
});

/* 纯函数真跑一次：从 app.js 源码里取出箭头函数体在当前上下文求值。
   不 import 整个 app.js —— 它顶层就摸 DOM 且从 /avatar.js 取绝对路径，
   Node 里加载不起来；这里只验那两个无副作用的函数。 */
const loadArrow = (name) => {
  const m = app.match(new RegExp(`export const ${name} = [^\\n]+`));
  assert.ok(m, `app.js 找不到纯函数 ${name}`);
  const expr = m[0].replace(/^export const \w+ = /, '').replace(/;\s*$/, '');
  return new Function(`return ${expr}`)();
};
const lightboxSrc = loadArrow('lightboxSrc');
const lightboxStep = loadArrow('lightboxStep');

t('lightboxSrc：data-full 显式原图优先', () => {
  assert.equal(
    lightboxSrc({ dataset: { full: '/full.png' }, currentSrc: '/sm.webp', src: '/orig.png' }),
    '/full.png'
  );
});

t('lightboxSrc：无 data-full 时复用 currentSrc，再退回 src', () => {
  assert.equal(lightboxSrc({ dataset: {}, currentSrc: '/sm.webp', src: '/orig.png' }), '/sm.webp');
  assert.equal(lightboxSrc({ dataset: {}, src: '/orig.png' }), '/orig.png');
});

t('lightboxSrc：空值安全，不抛异常', () => {
  assert.equal(lightboxSrc(null), '');
  assert.equal(lightboxSrc(undefined), '');
  assert.equal(lightboxSrc({}), '');
});

t('lightboxStep：左右两端都循环', () => {
  assert.equal(lightboxStep(0, -1, 3), 2, '首张按 ← 应到末张');
  assert.equal(lightboxStep(2, 1, 3), 0, '末张按 → 应回首张');
  assert.equal(lightboxStep(1, 1, 3), 2);
});

t('lightboxStep：单图与空列表不产生 NaN', () => {
  assert.equal(lightboxStep(0, 1, 1), 0);
  assert.equal(lightboxStep(0, -1, 0), 0);
});

console.log(`\nlightbox: ${pass} passed`);
