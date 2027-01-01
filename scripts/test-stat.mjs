// P-127 数字抽取的离线断言。
//
// 守的是「哪些数字能当战果放大」这条判据，不是「正则能匹配数字」：
// 反例占了一半，每条对应一个真实会踩的坑（D1 / R2 / 302 / 304 / 103 / 200 / v0.9 / 2.0）。
// 反例全部取自站内真实标题，不是编的。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { pickStat, splitQty, statText } from '../src/stat.js';
import { report } from './pitfall-check.mjs';

let bad = 0;
async function t(name, fn) {
  try {
    await fn();
    if (!report('P-127', name, true)) bad++;
  } catch (e) {
    if (!report('P-127', name, false, e.message.split('\n')[0])) bad++;
  }
}

/* ---------- 正例：真战果 ---------- */

await t('对比对：549ms 到 96ms', () => {
  const s = pickStat('Worker 渲染从 549ms 到 96ms：我只改了一件事');
  assert.equal(s.kind, 'pair');
  assert.deepEqual(s.from, { num: '549', unit: 'ms' });
  assert.deepEqual(s.to, { num: '96', unit: 'ms' });
  assert.equal(statText(s), '549ms → 96ms');
});

await t('对比对：小数起点 + 裸数字终点', () => {
  const s = pickStat('CLS 从 0.0176 到 0：三个空位把首屏推了 182px');
  assert.equal(s.kind, 'pair');
  assert.deepEqual(s.from, { num: '0.0176', unit: '' });
  assert.deepEqual(s.to, { num: '0', unit: '' });
  assert.equal(statText(s), '0.0176 → 0');
});

await t('单个量：20 分钟 / 10 万', () => {
  assert.deepEqual(pickStat('用 Worker Cron 做友链存活检测：20 分钟一轮，403 不算挂').value, {
    num: '20',
    unit: '分钟',
  });
  assert.deepEqual(pickStat('Workers 免费额度到底能撑多少人：把 10 万次/天换算成真实访问').value, {
    num: '10',
    unit: '万',
  });
});

await t('单个量：1100 次（不是标题里 D1 / R2 的 1 和 2）', () => {
  const s = pickStat('D1、KV、R2 到底谁快：1100 次调用的实测分布');
  assert.deepEqual(s.value, { num: '1100', unit: '次' });
});

await t('单个量：16 行 / 4 次 / 4 小时', () => {
  assert.deepEqual(pickStat('相关推荐上线那天，排序逻辑根本没跑：post.tags 晚赋值 16 行').value, {
    num: '16',
    unit: '行',
  });
  assert.deepEqual(pickStat('CI 连红 4 次：本地绿、线上绿、CI 红，根因是 CRLF').value, { num: '4', unit: '次' });
  assert.deepEqual(pickStat('三层缓存怎么排，才不会被 Cloudflare 改写成 4 小时').value, {
    num: '4',
    unit: '小时',
  });
});

await t('版本号在前时跳过它，继续找后面的真量', () => {
  // 若实现里「第一个候选是版本号就 return null」，这里会拿不到 20 分钟
  const s = pickStat('OAuth 2.0 的刷新链路：20 分钟过期一次');
  assert.equal(s.kind, 'single');
  assert.deepEqual(s.value, { num: '20', unit: '分钟' });
});

/* ---------- 反例：技术专名与状态码 ---------- */

const nonStats = [
  ['D1 报错 no such table 排查实录：本地和远程根本不是一套库', 'D1 里的 1'],
  ['R2 图片链路：上传走直传，读取走代理，svg 走沙箱', 'R2 里的 2'],
  ['评论区防滥用：蜜罐、Turnstile、D1 限额，按成本排序的三层', 'D1 与中文量词「三层」'],
  ['Authorization Code：为什么要绕一个 302 才把 token 给你', '状态码 302'],
  ['CSP nonce 每次请求都换，缓存里的旧页面怎么办：三处配对与一个 304', '状态码 304'],
  ['103 Early Hints 提前下的 CSS 没人用：preload 和 HTML href 差了一个字符串', '状态码 103'],
  ['两个都不报错的错：越界页码 200，MAX 写成了标量', '状态码 200'],
  ['Cloudflare Workers 建站全流程', '完全没有数字'],
  ['HTTP/1.1 与 HTTP/2 的差异', '协议版本号'],
  ['页码从 3 到 5 都返回 200', '两端裸整数的区间'],
  ['v0.9 版本的三个空位把首屏顶了', '字母紧贴的小版本号'],
];

for (const [title, why] of nonStats) {
  await t(`反例不抽取：${why}`, () => {
    assert.equal(pickStat(title), null, `不该从「${title}」里抽数字`);
  });
}

await t('空值安全', () => {
  for (const v of ['', null, undefined, '   ']) assert.equal(pickStat(v), null);
});

/* ---------- 拆单位 ---------- */

await t('splitQty 拆数字与单位，空格不影响', () => {
  assert.deepEqual(splitQty('549ms'), { num: '549', unit: 'ms' });
  assert.deepEqual(splitQty('20 分钟'), { num: '20', unit: '分钟' });
  assert.deepEqual(splitQty('0'), { num: '0', unit: '' });
});

/* ---------- 接线：一份实现，三处消费 ---------- */

const ROOT = new URL('..', import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1');
const read = (p) => readFileSync(ROOT + p, 'utf8');
const idx = read('src/index.js');
const genCards = read('scripts/gen-cards.mjs');
const py = read('scripts/gen-title-cards.py');
const css = read('public/style.css');

await t('抽取实现只有 src/stat.js 一份', () => {
  // 再看一次是否有人为了「省一次 import」把正则抄到模板里。
  // `(?<!` 是抽取规则的特征（前边界 lookbehind），别处不该出现第二份。
  assert.equal((idx.match(/\(\?<!/g) || []).length, 0, 'index.js 里出现了第二套抽取正则');
  assert.equal((genCards.match(/\(\?<!/g) || []).length, 0, 'gen-cards.mjs 里出现了第二套抽取正则');
  assert.match(idx, /import \{ pickStat \} from '\.\/stat\.js';/);
  assert.match(genCards, /import \{ pickStat \} from '\.\.\/src\/stat\.js';/);
  // Python 只排版本，不做抽取：它应当消费 stat 字段，而不是自己再解析标题
  assert.match(py, /stat\.get\('big'\)/, 'Python 没在消费 stat 字段');
  assert.doesNotMatch(py, /pickStat|\(\?<!/, 'Python 里出现了抽取逻辑');
});

await t('文章页读数行在 h1 之前、post-head 之内', () => {
  const head = idx.indexOf('<header class="post-head">');
  const stat = idx.indexOf('${statHtml}', head);
  const h1 = idx.indexOf('<h1>${esc(post.title)}', head);
  assert.ok(head > 0, '找不到 post-head');
  assert.ok(stat > head, 'statHtml 没进 post-head');
  assert.ok(h1 > stat, '读数行必须排在 h1 之前，否则就成了标签');
});

await t('读数行比 h1 小一档（≥8px 落差）', () => {
  /* 判据从「绝对 28–32 档」改成「与 h1 的落差」：绝对档锁的是某次取值的快照，
     h1 一改（32 → 34）它就红，而真正要守的是「数字不当第二个标题」这个关系。
     绝对带只留 20–26 兜底，防两边一起缩到看不出层级。 */
  const m = css.match(/^\.post-stat \{ font: 700 (\d+)px/m);
  assert.ok(m, '找不到 .post-stat 的字号声明');
  const stat = Number(m[1]);
  const at = css.indexOf('.post-head h1 {');
  assert.ok(at > 0, '找不到 .post-head h1 规则');
  const block = css.slice(at, css.indexOf('}', at));
  const h = block.match(/font-size: (\d+)px/);
  assert.ok(h, '.post-head h1 里没有 font-size');
  const h1 = Number(h[1]);
  assert.ok(stat >= 20 && stat <= 26, `读数行 ${stat}px 不在 20–26 带内，太小就不成其为读数行`);
  assert.ok(h1 - stat >= 8, `读数行 ${stat}px 与 h1 ${h1}px 只差 ${h1 - stat}px：两行会抢同一个位置`);
});

await t('读数行只在文章头出现一处规则', () => {
  // 只数顶层 `.post-stat {` 本体；`.post-stat i {` 是子规则，媒体查询里的窄屏覆盖也不算重复定义。
  // 产物去缩进后媒体块内规则也在行首，不能再靠 `^` 区分层级，按花括号深度数。
  let rules = 0;
  for (let i = 0, d = 0; i < css.length; i++) {
    if (d === 0 && (i === 0 || css[i - 1] === '\n') && css.startsWith('.post-stat {', i)) rules++;
    if (css[i] === '{') d++;
    else if (css[i] === '}') d--;
  }
  assert.equal(rules, 1, `.post-stat 本体规则出现 ${rules} 次，重复定义会互相覆盖`);
  assert.equal((idx.match(/class="post-stat"/g) || []).length, 1, '模板里出现多处读数行');
});

console.log(bad ? `\n✗ stat 断言 ${bad} 项失败` : '\n✓ stat 断言全部通过（P-127）');
process.exit(bad ? 1 : 0);
