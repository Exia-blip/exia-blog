// 上下篇（上一篇 / 下一篇）的位置与形态。
// 2026-11-29 从正文卡底部搬进右栏：判据落"调用点在哪"而不是"输出长什么样"，
// 因为这次改动的本质就是位置，输出结构几乎没动。
// 用法：node scripts/test-side-nav.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { renderAdjacent } from '../src/index.js';

let bad = 0;
const t = (name, fn) => {
  try {
    fn();
    console.log('  ok  ' + name);
  } catch (e) {
    console.log('  FAIL ' + name + ' — ' + e.message);
    bad++;
    process.exitCode = 1;
  }
};

const row = (slug, over = {}) => ({
  slug,
  title: '标题 ' + slug,
  category: 'log',
  published_at: '2026-11-01 00:00:00',
  ...over,
});
const list = [row('a'), row('b'), row('c')];

console.log('上下篇');

/* ---------- 该出现什么 ---------- */

t('中间一篇：前后都有，两张卡', () => {
  const h = renderAdjacent(list[1], list, []);
  assert.ok(h.includes('class="adj prev"'), '缺上一篇');
  assert.ok(h.includes('class="adj next"'), '缺下一篇');
  assert.ok(!h.includes(' post-adjacent single'), '两侧都有时不该是单列');
});

t('首篇只有下一篇，收成单列', () => {
  const h = renderAdjacent(list[0], list, []);
  assert.ok(!h.includes('class="adj prev"'), '首篇不该有上一篇');
  assert.ok(h.includes('class="adj next"'), '首篇该有下一篇');
  assert.ok(h.includes('post-adjacent single'), '单侧该收成 single');
});

t('末篇只有上一篇，收成单列', () => {
  const h = renderAdjacent(list[2], list, []);
  assert.ok(h.includes('class="adj prev"'), '末篇该有上一篇');
  assert.ok(!h.includes('class="adj next"'), '末篇不该有下一篇');
});

t('每张卡带「日期 · 栏目」，不是只有标题', () => {
  const h = renderAdjacent(list[1], list, []);
  const m = h.match(/<span class="adj-m">([^<]*)<\/span>/g) || [];
  assert.equal(m.length, 2, '两张卡都该有元信息行');
  assert.match(m[0], /·\s*\S/, '元信息里该有日期与栏目');
});

/* ---------- 不该出现什么 ---------- */

t('系列文（≥2 篇）不渲染：系列目录里已经有跳转', () => {
  const h = renderAdjacent(row('b', { series: '编辑器实战' }), list, [{ slug: 'a' }, { slug: 'b' }]);
  assert.equal(h, '');
});

t('系列只有 1 篇时仍渲染 —— 否则那篇彻底没有出口', () => {
  const h = renderAdjacent(row('b', { series: '独苗' }), list, [{ slug: 'b' }]);
  assert.ok(h.includes('class="post-adjacent'), '单篇系列被误判成有目录');
});

t('同栏目只有自己一篇：整块不渲染，不留空壳', () => {
  assert.equal(renderAdjacent(list[0], [list[0]], []), '');
  assert.equal(renderAdjacent(list[0], [], []), '');
});

t('当前文章不在列表里（脏数据）：不渲染，不瞎猜邻居', () => {
  assert.equal(renderAdjacent(row('zzz'), list, []), '');
});

/* ---------- 内容安全 ---------- */

t('标题与 slug 都过转义，不直接拼进 HTML', () => {
  /* 恶意串挂在"邻居"身上：挂在当前文章上它根本不进输出，断言会假绿 */
  const evil = [row('a', { title: '<img src=x onerror=alert(1)>' }), row('b'), row('c')];
  const h = renderAdjacent(evil[1], evil, []);
  assert.ok(!h.includes('<img src=x'), '标题里的标签漏进 HTML');
  assert.ok(h.includes('&lt;img'), '标题没按实体转义');
});

t('slug 进 URL 前 encodeURIComponent', () => {
  const weird = [row('a/b c', { title: '斜杠' }), row('b'), row('z')];
  const h = renderAdjacent(weird[1], weird, []);
  assert.ok(h.includes('href="/p/a%2Fb%20c"'), 'slug 未编码：' + h.slice(0, 80));
});

/* ---------- 位置：这次改动的正题 ---------- */

const src = readFileSync(new URL('../src/index.js', import.meta.url), 'utf8');

t('renderAdjacent 全文只有"定义 + 一处调用"', () => {
  const n = (src.match(/renderAdjacent\(/g) || []).length;
  assert.equal(n, 2, `出现 ${n} 次：多处调用会让同一页出现两套「上一篇/下一篇」`);
});

t('调用点在右栏的 side 拼接里，不在正文卡模板里', () => {
  const sideLine = src.split('\n').find((l) => l.trimStart().startsWith('const side ='));
  assert.ok(sideLine, '找不到 const side = 这一行');
  assert.ok(sideLine.includes('renderAdjacent(post, sameCat, seriesPosts)'), 'side 里没有上下篇');
  const mainStart = src.indexOf('<div class="post-main">');
  const asideStart = src.indexOf('<aside class="post-side"');
  assert.ok(mainStart > 0 && asideStart > mainStart, '找不到正文卡 / 右栏的边界');
  const mainHtml = src.slice(mainStart, asideStart);
  assert.ok(!mainHtml.includes('renderAdjacent('), '正文卡里又冒出一份，会和右栏重复');
});

t('右栏两块的顺序：相关 → 上下篇，且系列目录不许再进右栏', () => {
  const sideLine = src.split('\n').find((l) => l.trimStart().startsWith('const side ='));
  /* 以前这里写成 iSeries < iRelated && iRelated < iAdj，系列退出右栏后
     indexOf 返回 -1，-1 < iRelated 恒真 —— 判据照样绿（P-133 的同类）。
     系列是「必须不在」，用否定断言；顺序只比剩下两块。 */
  assert.ok(!sideLine.includes('renderSeries('), '系列目录又进右栏了：同页会出现两个 id="series"');
  const iRelated = sideLine.indexOf('renderRelated(');
  const iAdj = sideLine.indexOf('renderAdjacent(');
  assert.ok(iRelated >= 0 && iAdj >= 0, `side 缺块：related=${iRelated} adjacent=${iAdj}`);
  assert.ok(iRelated < iAdj, `顺序错：${iRelated}/${iAdj}`);
});

t('系列目录全页只渲染一次（正文那份，id 唯一）', () => {
  const calls = src.split('\n').filter((l) => l.includes('renderSeries(') && !l.includes('function renderSeries'));
  assert.equal(calls.length, 1, `renderSeries 调用点应只有一个，实际 ${calls.length} 处`);
  assert.ok(calls[0].includes('${renderSeries(post, seriesPosts)}'), '正文里的调用点不见了');
});

t('卡头是可视 h2，且它就是这块导航的可访问名', () => {
  const h = renderAdjacent(list[1], list, []);
  assert.match(h, /aria-labelledby="post-adjacent-h"/, 'nav 没挂 aria-labelledby');
  assert.match(h, /<h2 class="adj-h" id="post-adjacent-h">上下篇<\/h2>/, '卡头缺失或 id 对不上');
});

/* ---------- 样式：右栏里必须单列 ---------- */

const css = readFileSync(new URL('../src/style.css', import.meta.url), 'utf8');

t('右栏里的上下篇被覆盖成单列白卡', () => {
  const i = css.indexOf('.post-side > .post-adjacent {');
  assert.ok(i > 0, '没有 .post-side > .post-adjacent 覆盖块');
  const block = css.slice(i, css.indexOf('}', i));
  /* 取完整值再比，不能用 /1fr/ 前缀匹配 —— 写成 1fr 1fr 它照样绿（实测过） */
  const m = block.match(/grid-template-columns:\s*([^;]+);/);
  assert.ok(m, '覆盖块没写列数');
  assert.equal(m[1].trim(), '1fr', `应为单列，实际「${m[1].trim()}」：300px 里两列各 144px`);
  assert.ok(/background:\s*var\(--card\)/.test(block), '没套白卡底，会浮在页面底色上');
});

if (!bad) console.log('\n全部通过');
