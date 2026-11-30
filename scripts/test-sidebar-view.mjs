// 侧栏「归档月历 + 站点统计」的离线断言。
//
// 这两块最容易错的地方全在纯函数里，而不是 SQL：
//   ① 月份归属（UTC 切片会把北京时间每月 1 号 0–8 点发的文章算进上个月）
//   ② 空数据（博客刚建、或 SQL 挂了）不能吐「0 篇 / 0 天」这种像是在报错的数字
//   ③ 条数上限（右栏只能放 8 格）
//   ④ 转义（月份与计数进 HTML 的路径）
// 所以这里直接喂构造数据，不连 D1 —— SQL 那层的闸门由 check-counts-live 兜。
import assert from 'node:assert/strict';
import { monthTiles, statItems, daysSince, MONTH_TILES } from '../src/sidebar-view.js';
import { report } from './pitfall-check.mjs';

let bad = 0;
const t = (name, fn) => {
  let ok = true;
  let msg = '';
  try {
    fn();
  } catch (e) {
    ok = false;
    msg = e.message.split('\n')[0];
  }
  if (!ok) bad++;
  report('', name, ok, msg);
};

t('月历：一格 = 月份 + 篇数，链接落到该年归档页', () => {
  const html = monthTiles([{ ym: '2026-11', c: 7 }]);
  assert.match(html, /href="\/archive\/2026"/, '年份链接没指向 /archive/<年>');
  assert.match(html, /<b>11 月<\/b>/, '月份标签没渲染成「11 月」');
  assert.match(html, /<i>7 篇<\/i>/, '篇数没渲染');
});

t('月历：前导零去掉（09 月写成 9 月，不写成 09）', () => {
  assert.match(monthTiles([{ ym: '2026-09', c: 2 }]), /<b>9 月<\/b>/);
});

t(`月历：最多 ${MONTH_TILES} 格，多的截掉（不截会挤掉「最近」）`, () => {
  const rows = Array.from({ length: 14 }, (_, i) => ({ ym: `2026-${String(12 - (i % 12)).padStart(2, '0')}`, c: i }));
  const n = (monthTiles(rows).match(/class="sm"/g) || []).length;
  assert.equal(n, MONTH_TILES);
});

t('月历：空数据吐空串，不留占位噪声', () => {
  assert.equal(monthTiles([]), '');
  assert.equal(monthTiles(undefined), '');
  assert.equal(monthTiles(null), '');
});

t('月历：ym 坏了不崩，退回 /archive', () => {
  const html = monthTiles([{ ym: 'garbage', c: 1 }]);
  assert.match(html, /href="\/archive"/);
  assert.ok(!/undefined/.test(html), '渲染出了 undefined');
});

t('天数：按北京时间数自然日，含首尾两天', () => {
  // 2026-11-30 16:30Z = 北京时间 12-01 00:30 → 与 12-01 12:00Z 是同一天
  const now = Date.parse('2026-12-01T12:00:00Z');
  assert.equal(daysSince('2026-11-30 16:30:00', now), 1);
  assert.equal(daysSince('2026-11-30 10:00:00', now), 2); // 北京 18:00，前一天
});

t('天数：解析不出日期返回 0（调用方据此不显示该项）', () => {
  assert.equal(daysSince('', Date.now()), 0);
  assert.equal(daysSince(null, Date.now()), 0);
});

t('天数：时钟回拨（首篇在未来）不返回负数', () => {
  const now = Date.parse('2026-11-01T00:00:00Z');
  assert.equal(daysSince('2027-01-01 00:00:00', now), 0);
});

t('统计：四项都齐时按 文章/栏目/标签/运行 输出', () => {
  const html = statItems({ total: 22, first_at: '2026-06-01 00:00:00', cats: 4, tags: 105 }, Date.parse('2026-11-30T12:00:00Z'));
  for (const s of ['文章', '栏目', '标签', '运行']) assert.ok(html.includes(s), `缺「${s}」`);
  assert.match(html, /<b>22<\/b>文章/);
  assert.match(html, /<b>105<\/b>标签/);
  assert.match(html, /<b>\d+ 天<\/b>运行/);
});

t('统计：0 的项不渲染（显示「0 个标签」等于告诉读者站坏了）', () => {
  const html = statItems({ total: 3, first_at: '', cats: 0, tags: 0 });
  assert.ok(!/标签/.test(html), '标签为 0 时仍渲染了');
  assert.ok(!/运行/.test(html), '拿不到首篇日期时仍渲染了运行天数');
  assert.match(html, /文章/);
});

t('统计：数字进 HTML 前转义（计数来自 DB，不假设它干净）', () => {
  const html = statItems({ total: '<script>x</script>', cats: 4 });
  assert.ok(!/<script>/.test(html), 'total 原样注入了 HTML');
});

console.log(bad ? `\n✗ ${bad} 项侧栏视图断言失败` : '');
process.exit(bad ? 1 : 0);
