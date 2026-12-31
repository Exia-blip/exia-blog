#!/usr/bin/env node
/**
 * [P-152] 「体检接进闸门」这条接线本身要被守住。
 *
 * 2027-01-01 之前 check-desktop / check-print 只能人肉先起 8787 再挨个跑，
 * 于是横幅打印漏洗与行内代码判据回归都从部署前后 167/0 的眼皮底下溜过去。
 * 这里不测页面，只测接线还在不在：被删掉一条，闸门就退回「靠人记得跑」。
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (f) => readFileSync(new URL(`./${f}`, import.meta.url), 'utf8');
const ci = read('ci-browser.mjs');
const print = read('check-print.mjs');
const desktop = read('check-desktop.mjs');
const pkg = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));

let n = 0;
let bad = 0;
const t = (name, fn) => {
  n++;
  try { fn(); console.log(`  ok   ${name}`); }
  catch (e) { bad++; console.log(`  fail ${name}\n       ${e.message.split('\n')[0]}`); }
};
const hits = (text, re) => text.split('\n').filter((l) => !/^\s*(\/\/|\*|\/\*)/.test(l) && re.test(l)).length;

t('两个体检在 ci-browser 的 CHECKS 里，且各自把 AUDIT_ORIGIN 指到 BASE', () => {
  for (const script of ['check-desktop.mjs', 'check-print.mjs']) {
    assert.equal(hits(ci, new RegExp(`script: '${script.replace('.', '\\.')}'[^\\n]*env: \\{ AUDIT_ORIGIN: BASE \\}`)), 1,
      `${script} 没有以 AUDIT_ORIGIN: BASE 接进 CHECKS（会去连 8787 默认端口）`);
  }
});

t('ci-browser 每组前调 ensureServer，服务假死能自愈', () => {
  assert.ok(/const ensureServer = async \(\)/.test(ci), '没有 ensureServer 定义');
  assert.equal(hits(ci, /if \(!\(await ensureServer\(\)\)\)/), 1, '循环里没有每组前的健康检查');
  assert.ok(/const alive = async \(\)/.test(ci) && /includes\('\/style\.css\?v='\)/.test(ci),
    '健康检查不是本站首页指纹，连错站会被当成活着');
});

t('check-print 能跑完 30 页：分批重启 + newPage 失败重连', () => {
  assert.ok(/const freshPage = async \(\)/.test(print), '没有 freshPage 重连');
  assert.ok(/const restartBrowser = async \(\)/.test(print), '没有 restartBrowser 分批');
  assert.equal(hits(print, /routeNo % 8 === 0/), 1, '前台路由没有每 8 页重启');
  assert.equal(hits(print, /adminNo % 8 === 0/), 1, '后台页没有每 8 页重启');
  assert.equal(hits(print, /await freshPage\(\)/), 3, '还有 b.newPage() 没换成 freshPage');
});

t('打印态判据放行接近白的浅灰，但深色横幅仍要报红', () => {
  assert.ok(/const nearWhite = \(c\) =>/.test(print), '没有 nearWhite 分档');
  assert.ok(/Number\(rgb\[i\]\) >= 229/.test(print) && /Number\(srgb\[i\]\) >= 0\.9/.test(print),
    '浅灰阈值不是「各通道 ≥ 0.9」');
  assert.ok(/&& !nearWhite\(c\)/.test(print), 'opaque 没有用 nearWhite 排除浅灰');
  /* 深底（13/16/36）仍要报红：真浏览器注入验过，这里只守判据形状不被写反 */
});

t('660px 老账用 ±2 容差，不再写死等值', () => {
  assert.equal(hits(desktop, /Math\.abs\(\(post(?:Wide|1440)\.body\?\.w \?\? 0\) - 660\) <= 2/), 2,
    '两处正文判据没有都改成 ±2');
  assert.equal(hits(desktop, /body\?\.w === 660/), 0, '还有写死 660 的判据');
});

t('新断言自己已挂进 npm test', () => {
  assert.ok(pkg.scripts.test.includes('test-ci-browser-gates.mjs'), 'npm test 没跑这个守卫');
});

console.log(bad ? `\n✗ ${bad}/${n} 项闸门接线断言失败` : `\n${n} 项闸门接线断言通过`);
process.exit(bad ? 1 : 0);
