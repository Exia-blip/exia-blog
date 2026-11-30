// 第二档交互守门：复制本文链接 / 搜索快捷键+清除 / 图片灯箱 / 主题过渡。
// 这些纯前端交互没有 SSR 输出可断言，靠静态钩子锁定，防止改样式时误删接线。
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const post = readFileSync('public/post.html', 'utf8');
const app = readFileSync('public/app.js', 'utf8');
const index = readFileSync('public/index.html', 'utf8');
const css = readFileSync('public/style.css', 'utf8');
const theme = readFileSync('public/theme.js', 'utf8');

let pass = 0;
const ok = (n) => { pass++; console.log(`  ok  ${n}`); };

// ---------- ⑥ 复制本文链接 ----------
assert.ok(post.includes("function bindCopyLink()"), '缺 bindCopyLink');
assert.ok(post.includes("bindCopyLink();"), 'hydrate 未接线');
assert.ok(/link\[rel="canonical"\]/.test(post), '没读 canonical —— 会复制错地址');
assert.ok(!/share|weibo|twitter|telegram/i.test(post.match(/bindCopyLink[\s\S]*?\n\}/)?.[0] || ''), '不应夹带社交分享');
ok('复制本文链接只读 canonical，无社交分享');

// ---------- ⑦ 图片灯箱（实现在 app.js，post.html 只接线） ----------
const lbFn = app.match(/export function bindLightbox\([\s\S]*?\n\}/)?.[0] || '';
assert.ok(lbFn, 'app.js 缺 bindLightbox');
assert.ok(post.includes("bindLightbox();"), 'hydrate 未接线灯箱');
assert.match(lbFn, /\.md-img img/, '灯箱应认独立成图的 .md-img');
assert.match(app, /currentSrc \|\| img\.src/, '放大应复用已选中的 R2 图片 URL');
assert.ok(!/innerHTML\s*=/.test(app.match(/function ensureLb\(\)[\s\S]*?\n\}/)?.[0] || ''), '灯箱不该用 innerHTML 拼结构');
assert.ok(/createElement/.test(app.match(/function ensureLb\(\)[\s\S]*?\n\}/)?.[0] || ''), '灯箱应纯 DOM 创建');
assert.match(css, /\.lb\s*\{[^}]*position:\s*fixed[^}]*z-index:\s*10000/, '缺灯箱遮罩样式');
assert.match(css, /\.lb-stage\s*\{[^}]*touch-action:\s*none/, '灯箱应关掉手势（新取舍：无双指缩放）');
assert.ok(!/pinch-zoom/.test(css), '不应再放行双指缩放（新取舍已砍）');
assert.match(css, /@media \(prefers-reduced-motion: reduce\)\s*\{[^}]*\.lb/, '灯箱未尊重 reduced-motion');
// 移动端上滑关闭：touchstart 记起点 + touchend 判位移
assert.match(app, /stage\.addEventListener\(\s*'touchstart'/, '缺 touchstart 起点记录');
assert.match(app, /stage\.addEventListener\(\s*'touchend'/, '缺 touchend 位移判断');
assert.match(app, /Math\.abs\(dy\)\s*>\s*64/, '上滑关闭阈值缺失');
ok('灯箱实现在 app.js，DOM 创建、认 .md-img、上滑关闭 + reduced-motion');

// ---------- ⑧ 主题过渡 ----------
assert.ok(theme.includes('flashTransition()'), 'apply 未触发过渡');
const flash = theme.match(/function flashTransition\(\)[\s\S]*?\n\}/)?.[0] || '';
assert.ok(/prefers-reduced-motion/.test(flash), 'flashTransition 第一道硬开关应是 reduced-motion');
assert.ok(flash.includes("ROOT.classList.add('theme-transition')"), '过渡 class 应挂在 html 根元素');
assert.match(flash, /transitionend/, '应监听 transitionend 自动摘 class');
assert.match(flash, /setTimeout\(done/, 'transitionend 不保证触发，需定时兜底');
assert.match(flash, /e\.target === ROOT/, '只认根元素自身的过渡，别被子元素冒泡误触发');
/* 取整块的 transition 完整值、拆逗号逐段比属性名。原来写成
   /color[^;]*background-color/ 的前缀窗口，对 "color, transform, background-color"
   照样绿 —— 而多过渡一个 transform 就是布局过渡，正是这条要防的东西（P-133）。 */
const ttBlock = css.match(/html\.theme-transition[^{]*\{[^}]*\}/)?.[0] || '';
const ttVal = ttBlock.match(/transition:\s*([^;]+);/)?.[1] || '';
const ttProps = ttVal.split(',').map((s) => s.trim().split(/\s+/)[0]).filter(Boolean).sort();
assert.deepEqual(ttProps, ['background-color', 'color'], `过渡只应碰 color/background-color，实际「${ttProps.join(' + ') || '空'}」`);
assert.ok(!/\bbody\s*\{\s*transition:/.test(css), '不应再留常驻 body transition（首屏会闪）');
ok('主题过渡走 html 临时 class + transitionend/定时兜底，只过渡颜色');

// ---------- ⑨ 搜索快捷键 + 清除 ----------
assert.ok(index.includes('id="q-clear"'), '缺清除按钮');
assert.ok(index.includes('syncClear()'), '清除显隐未接线');
assert.match(index, /e\.key !== '\/'/, '缺 / 快捷键判据');
assert.match(index, /t\.isContentEditable/, '快捷键未排除可编辑区');
assert.match(index, /function applyQuery\(\)/, '清除后应复用查询逻辑');
/* 不写死 `.search-clear[hidden]{display:none}`：按钮自身没声明 display 时，
   UA 那条就够了；真有人给它加了 display，hidden-guard --check 会报红并补回。
   这里守的是那个前提本身。 */
const clearRules = css.match(/\.search-clear[^{}]*\{[^{}]*\}/g) || [];
const clearWithDisplay = clearRules.filter((r) => !/\[hidden\]/.test(r.split('{')[0]) && /display\s*:/.test(r));
assert.equal(clearWithDisplay.length, 0, '.search-clear 上写了 display，hidden 会被顶掉');
ok('搜索 / 快捷键排除输入控件，清除按钮复用查询逻辑');

console.log(`\nux extras: ${pass} passed`);
