#!/usr/bin/env node
/* 主色跟随封面：真跑浏览器侧同一份纯函数，不复制算法。
   断言只依赖输出的 hex 与 WCAG 对比度，便于将来重算实现时不动测试。 */
import assert from 'node:assert/strict';
import { computeAccent, DEFAULT_ACCENT } from '../public/accent-from-cover.js';

let pass = 0;
const fails = [];
const t = (name, fn) => {
  try {
    fn();
    pass++;
    console.log(`  ok   ${name}`);
  } catch (e) {
    fails.push(name);
    console.log(`  FAIL ${name} — ${e.message.split('\n')[0]}`);
  }
};

const rgb = (hex) => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16));
const lum = (hex) => {
  const ch = (v) => {
    const s = v / 255;
    return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
  };
  const [r, g, b] = rgb(hex);
  return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b);
};
const contrast = (hex) => 1.05 / (lum(hex) + 0.05);
const close = (a, b, tol = 6) =>
  rgb(a).every((v, i) => Math.abs(v - rgb(b)[i]) <= tol);

t('蓝色封面保持安知鱼主色 #425aef', () => {
  const got = computeAccent(66, 90, 239);
  assert.ok(close(got.accent, DEFAULT_ACCENT), `实际 ${got.accent}`);
  assert.ok(contrast(got.accent) >= 4.5, `对比度不足：${contrast(got.accent)}`);
});

t('纯白封面被压暗到 4.5:1 以上', () => {
  const got = computeAccent(255, 255, 255).accent;
  assert.ok(contrast(got) >= 4.5, `实际 ${got} / ${contrast(got)}`);
  assert.ok(lum(got) < 0.2, `没压暗：${got}`);
});

t('浅色封面同样被压暗且色相不丢', () => {
  for (const [r, g, b] of [[245, 245, 245], [255, 236, 179], [200, 230, 255]]) {
    const got = computeAccent(r, g, b).accent;
    assert.ok(contrast(got) >= 4.5, `${r},${g},${b} → ${got} 对比度 ${contrast(got)}`);
    assert.ok(lum(got) < lum('#ffffff'));
  }
});

t('黑色封面不崩且对比度拉满', () => {
  const got = computeAccent(0, 0, 0).accent;
  assert.equal(got, '#000000');
  assert.ok(contrast(got) >= 4.5);
});

t('高饱和封面也不会产出不可读链接', () => {
  for (const [r, g, b] of [[255, 0, 0], [255, 255, 0], [0, 200, 120], [128, 64, 192]]) {
    const got = computeAccent(r, g, b).accent;
    assert.ok(/^#[0-9a-f]{6}$/.test(got), got);
    assert.ok(contrast(got) >= 4.5, `${r},${g},${b} → ${got} 对比度 ${contrast(got)}`);
  }
});

t('soft 始终是 accent 的浅色版', () => {
  const { accent, soft } = computeAccent(66, 90, 239);
  assert.ok(lum(soft) > lum(accent), `${soft} 不比 ${accent} 浅`);
  assert.ok(contrast(soft) < 2, `soft 太深：${soft}`);
});

t('非法输入回落主题默认色', () => {
  const bad = [NaN, undefined, null, '255', Infinity, -Infinity, -1, 256, {}, [], true];
  for (const v of bad) {
    assert.equal(computeAccent(v, 0, 0).accent, DEFAULT_ACCENT, `输入 ${String(v)}`);
    assert.equal(computeAccent(0, v, 0).accent, DEFAULT_ACCENT, `输入 ${String(v)}`);
    assert.equal(computeAccent(0, 0, v).accent, DEFAULT_ACCENT, `输入 ${String(v)}`);
  }
});

console.log(`\n[accent-from-cover] PASS  ${pass} passed, ${fails.length} failed`);
if (fails.length) {
  console.log(fails.map((f) => '   · ' + f).join('\n'));
  process.exit(1);
}
