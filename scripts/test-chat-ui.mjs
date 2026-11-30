// 聊天室前端：纯函数 + 结构契约。
// 用法：node scripts/test-chat-ui.mjs
//
// 轮询这种「行为在时间轴上」的东西，纯函数只能测到算间隔那一步，真正容易写错的
// 是另外三件，所以分开守：
//   ① 可算的（退避、去重、时间、贴底判定）—— 直接调函数；
//   ② 不可算但**能看出形状**的（隐藏时不再排下一次、发完立刻拉、消息不拼 HTML）
//      —— 按源码形态断言，形态变了就红，逼人回来想一遍；
//   ③ 越界的（样式有没有偷偷进主表、pjax 白名单有没有把 /chat 收进去）—— 跨文件对账。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { nextGap, merge, pointLen, fmtClock, parseAt, atBottom, BASE_MS, MAX_MS, MAX_LEN } from '../public/chat.js';
import { badgeText, readSeen, plan } from '../public/chat-badge.js';

const SRC = readFileSync(new URL('../public/chat.js', import.meta.url), 'utf8');
const HTML = readFileSync(new URL('../public/chat.html', import.meta.url), 'utf8');
const CSS = readFileSync(new URL('../src/style.css', import.meta.url), 'utf8');
const PJAX = readFileSync(new URL('../public/pjax.js', import.meta.url), 'utf8');

const cases = [];
const t = (name, fn) => cases.push([name, fn]);

/* ================= 退避 ================= */

t('U-01 退避三档：10 / 20 / 40 秒', () => {
  assert.equal(nextGap(0), BASE_MS);
  assert.equal(nextGap(1), BASE_MS * 2);
  assert.equal(nextGap(2), BASE_MS * 4);
});

t('U-02 到 40 秒就不再涨（省额度不等于放弃实时）', () => {
  assert.equal(nextGap(3), MAX_MS);
  assert.equal(nextGap(99), MAX_MS);
  assert.equal(MAX_MS, BASE_MS * 4);
});

t('U-03 负数/NaN/undefined 都当第 0 档，不产出 NaN 毫秒', () => {
  for (const bad of [-1, NaN, undefined, null, 'x']) {
    assert.equal(nextGap(bad), BASE_MS, String(bad));
  }
});

t('U-04 检查脚本压时间时，封顶跟着基数走而不是死守 40 秒', () => {
  assert.equal(nextGap(0, 300, 1200), 300);
  assert.equal(nextGap(9, 300, 1200), 1200);
});

/* ================= 合并 ================= */

t('U-05 按 id 去重、按 id 升序', () => {
  const a = [{ id: 1 }, { id: 3 }];
  const out = merge(a, [{ id: 2 }, { id: 3 }]);
  assert.deepEqual(out.map((m) => m.id), [1, 2, 3]);
});

t('U-06 同一条重复来十次也只留一份', () => {
  let list = [];
  for (let i = 0; i < 10; i++) list = merge(list, [{ id: 7 }]);
  assert.equal(list.length, 1);
});

t('U-07 已在列表里的对象原样保留（重渲染会让正在看的那条闪一下）', () => {
  const old = { id: 1, body: '旧' };
  const out = merge([old], [{ id: 1, body: '新' }]);
  assert.equal(out[0], old);
});

t('U-08 没有新增时返回原数组引用（调用方靠它判「有没有变化」）', () => {
  const a = [{ id: 1 }];
  assert.equal(merge(a, []), a);
  assert.equal(merge(a, undefined), a);
  assert.equal(merge(a, [{ id: 1 }]), a);
});

t('U-09 没有 id 的脏数据不进列表', () => {
  assert.deepEqual(merge([], [{ id: 1 }, {}, { id: 'x' }]).map((m) => m.id), [1]);
});

/* ================= 长度 / 时间 ================= */

t('U-10 长度按码点：一个 emoji 算 1 字', () => {
  assert.equal(pointLen('👍'), 1);
  assert.equal(pointLen('👍👍'), 2);
  assert.equal(pointLen('你好'), 2);
  assert.equal(pointLen(''), 0);
  assert.equal(pointLen(null), 0);
  assert.equal(pointLen('a'.repeat(MAX_LEN)), MAX_LEN);
});

t('U-11 created_at 是 UTC 裸串，必须补 Z 解析（不补就差 8 小时）', () => {
  const d = parseAt('2026-11-30 16:45:18');
  assert.equal(d.toISOString(), '2026-11-30T16:45:18.000Z');
  const withZ = parseAt('2026-11-30T16:45:18Z');
  assert.equal(withZ.getTime(), d.getTime());
});

t('U-12 解析不出来就给空串，不吐 Invalid Date 到界面', () => {
  assert.equal(parseAt(''), null);
  assert.equal(parseAt('不是时间'), null);
  assert.equal(fmtClock(''), '');
  assert.equal(fmtClock('不是时间'), '');
});

t('U-13 当天只给 HH:MM，跨天补 MM-DD', () => {
  const now = Date.parse('2026-11-30T20:00:00Z');
  assert.match(fmtClock('2026-11-30 16:45:18', now), /^\d\d:\d\d$/);
  assert.match(fmtClock('2026-11-20 16:45:18', now), /^\d\d-\d\d \d\d:\d\d$/);
});

/* ================= 贴底判定 ================= */

t('U-14 贴底判定留 80px 余量：差一两行也算在底部', () => {
  const el = { scrollHeight: 1000, clientHeight: 400 };
  assert.equal(atBottom({ ...el, scrollTop: 600 }), true);
  assert.equal(atBottom({ ...el, scrollTop: 540 }), true, '离底 60px 还是「在看最新」');
  assert.equal(atBottom({ ...el, scrollTop: 400 }), false, '离底 200px 说明人在翻旧消息');
});

t('U-15 没有容器时按贴底处理（别把「拿不到」判成「用户在看上面」）', () => {
  assert.equal(atBottom(null), true);
});

/* ================= 结构契约：隐藏就不发 ================= */

t('U-16 隐藏时不排下一次定时器（不是排了再跳过）', () => {
  const sched = SRC.slice(SRC.indexOf('function schedule()'), SRC.indexOf('async function tick()'));
  assert.ok(/visibilityState === 'hidden'\)\s*return;/.test(sched), 'schedule() 里没有隐藏即返回 —— 隐藏后仍会排下一次');
  assert.ok(/if \(dead \|\| doc\.visibilityState === 'hidden'\) return;[\s\S]*setTimeout/.test(sched), '定时器必须排在隐藏判断之后');
});

t('U-17 切到后台立刻停：清定时器 + 掐掉手上那个请求', () => {
  const vis = SRC.slice(SRC.indexOf('function onVis()'), SRC.indexOf("form.addEventListener('submit'"));
  assert.match(vis, /visibilityState === 'hidden'/, 'onVis 没有隐藏分支');
  assert.match(vis, /clearTimeout\(timer\)/, '隐藏时没清定时器 —— 下一个 tick 还会发一次');
  assert.match(vis, /ctl\.abort\(\)/, '隐藏时没掐掉在途请求');
  assert.match(vis, /step = 0/, '切回前台没复位退避，回来第一眼要等 40 秒');
});

t('U-18 tick 自己也判一次隐藏（双保险：定时器之外别处也不用担心）', () => {
  const tick = SRC.slice(SRC.indexOf('async function tick()'), SRC.indexOf('async function submit()'));
  assert.match(tick, /if \(dead \|\| doc\.visibilityState === 'hidden'\) return;/, 'tick 开头没判隐藏');
});

t('U-19 有新消息退避复位，没新消息才加档', () => {
  assert.match(SRC, /step = grew \? 0 : step \+ 1;/, '退避没有跟着「有没有新消息」走');
});

t('U-20 发完立刻拉一次（自己的消息不能等到下一轮才接上别人的）', () => {
  const sub = SRC.slice(SRC.indexOf('async function submit()'), SRC.indexOf('async function doHide('));
  assert.match(sub, /step = 0;[\s\S]{0,120}?tick\(\);/, '发送成功后没有立刻 tick');
});

t('U-21 消息一律 textContent 渲染，全文件不许出现 innerHTML', () => {
  assert.ok(!/innerHTML/.test(SRC), 'chat.js 里出现了 innerHTML —— 消息是用户写的，拼 HTML 就得指望转义一处不漏');
  assert.match(SRC, /text\.textContent = m\.body;/, '正文不是 textContent 写入的');
});

t('U-22 离开 /chat 被 Pjax 接管时定时器要跟着停', () => {
  assert.match(SRC, /__pjaxScrub\(stop\)/, '没登记 Pjax 清理 —— 从聊天页点首页会留下幽灵轮询');
  assert.match(SRC, /pagehide/, '也没挂 pagehide 兜底');
});

t('U-23 未登录禁用输入，且不靠「发出去被 401 打回来」当校验', () => {
  assert.match(SRC, /input\.disabled = true;/, '初始没禁用输入框');
  assert.match(SRC, /function lock\(/, '没有 lock() —— 401 之后输入框还能继续点');
  assert.match(SRC, /send\.disabled = busy \|\| input\.disabled \|\| !input\.value\.trim\(\)/, '发送按钮没跟着禁用态走');
});

t('U-24 Enter 发送、Shift+Enter 换行，输入法组字时不抢回车', () => {
  assert.match(SRC, /e\.key === 'Enter' && !e\.shiftKey && !e\.isComposing/, '回车规则不对：输入法选词会被当成发送');
});

/* ================= 跨文件对账 ================= */

t('U-25 /chat 不在 Pjax 白名单里（进页面必须整页加载，轮询定时器才不用管换页）', () => {
  const allow = PJAX.slice(PJAX.indexOf('export const ALLOW'), PJAX.indexOf('];', PJAX.indexOf('export const ALLOW')));
  assert.ok(!/chat/.test(allow), 'pjax 白名单把 /chat 收进去了 —— 定时器、滚动位置、输入框状态都得先想清楚');
});

t('U-26 聊天页的样式不进主表（主表只放全站共用的 .chat-dot）', () => {
  /* 唯一允许住在主表里的聊天类是全站红点：页脚与首页侧栏都用它，不是单页部件。
     其余选择器一旦溜进 style.css，说明有人把页面样式挪去了公版 ——
     主表预算只剩一百多字节，那是把整站首屏的字节花在只有一页用得到的东西上。 */
  const banned = ['.chat-log', '.chat-box', '.chat-form', '.chat-top', '.chat-jump', '.chat-lit', '.chat-empty', '.chat-tip', '.chat-toast', '.cm-'];
  const leaked = banned.filter((sel) => CSS.includes(sel));
  assert.deepEqual(leaked, [], `style.css 里出现了聊天页专属选择器：${leaked.join(', ')}`);
  assert.ok(CSS.includes('.chat-dot'), '.chat-dot 是全站共用的，应当在 style.css 里');
  assert.ok(/\.chat-log\{/.test(HTML), 'chat.html 自己的 <style> 里没有 .chat-log —— 页面样式到底写哪去了');
});

t('U-27 页面内联样式不写死颜色（只认 token 与 color-mix）', () => {
  const style = HTML.slice(HTML.indexOf('<style>'), HTML.indexOf('</style>'));
  const hex = [...style.matchAll(/#[0-9a-fA-F]{3,8}\b/g)].map((m) => m[0]);
  assert.deepEqual(hex, [], `内联样式里写死了颜色：${hex.join(', ')} —— 九套主题 + 明暗两态会各露一次馅`);
});

t('U-28 打印时表单与状态灯隐藏、列表取消定高（否则纸上被裁掉半截）', () => {
  const style = HTML.slice(HTML.indexOf('<style>'), HTML.indexOf('</style>'));
  const pr = style.slice(style.indexOf('@media print'));
  for (const sel of ['.chat-form', '.chat-tip', '.chat-lit']) {
    assert.ok(pr.includes(sel), `打印段没隐藏 ${sel}`);
  }
  assert.match(pr, /\.chat-log\{height:auto/, '打印时列表还是定高滚动容器，后面的消息会被裁掉');
});

t('U-29 页面只引一个模块、且不写内联脚本（CSP 下内联脚本要 nonce，能省就省）', () => {
  assert.match(HTML, /<script type="module" src="\/chat.js"><\/script>/, 'chat.js 不是以 module 引的');
  const inline = [...HTML.matchAll(/<script(?![^>]*\bsrc=)[^>]*>[\s\S]*?<\/script>/g)];
  assert.deepEqual(inline.map((m) => m[0].slice(0, 40)), [], '页面里出现内联脚本');
});

/* ================= 未读红点 ================= */

const BADGE = readFileSync(new URL('../public/chat-badge.js', import.meta.url), 'utf8');
const store = (v) => ({ getItem: () => v });

t('B-01 红点字号：满页写 50+，超过 99 写 99+', () => {
  assert.equal(badgeText(1), '1');
  assert.equal(badgeText(9), '9');
  assert.equal(badgeText(99), '99');
  assert.equal(badgeText(100), '99+');
  assert.equal(badgeText(50, true), '50+');
  assert.equal(badgeText(0), '0');
  assert.equal(badgeText(-3), '0');
  assert.equal(badgeText(NaN), '0');
  assert.equal(badgeText('7'), '7');
});

t('B-02 已读游标：没有 / 脏值 / 负数一律当「没来过」', () => {
  assert.equal(readSeen(store(null)), null);
  assert.equal(readSeen(store('')), null);
  assert.equal(readSeen(store('abc')), null);
  assert.equal(readSeen(store('-1')), null);
  assert.equal(readSeen(store('3.5')), null);
  assert.equal(readSeen(store('42')), 42);
  assert.equal(readSeen(store('0')), 0, '0 是合法游标（从最老一条开始算未读）');
});

t('B-03 第一次来不显示红点（否则新访客一进来就是「50+」）', () => {
  assert.equal(plan(null, { last: 99, messages: [{ id: 1 }] }), null);
});

t('B-04 没有新消息就不显示', () => {
  assert.equal(plan(10, { last: 10, messages: [] }), null);
  assert.equal(plan(10, { last: 5, messages: [] }), null, '游标比库还新（数据被清了）也不该冒红点');
});

t('B-05 有新消息才显示，条数就是这一页拿到的条数', () => {
  const p = plan(10, { last: 12, messages: [{ id: 11 }, { id: 12 }] });
  assert.deepEqual(p, { count: 2, more: false });
});

t('B-06 拿满一页时标 more（我们不知道到底还有多少）', () => {
  const many = Array.from({ length: 50 }, (_, i) => ({ id: i + 11 }));
  assert.deepEqual(plan(10, { last: 60, messages: many }), { count: 50, more: true });
});

t('B-07 有新的但一条都取不到时不显示（被隐去 / 越界）', () => {
  assert.equal(plan(10, { last: 12, messages: [] }), null);
  assert.equal(plan(10, null), null);
});

t('B-08 红点每页只打一次请求，绝不定时器', () => {
  assert.ok(!/setTimeout|setInterval/.test(BADGE), 'chat-badge 里出现了定时器 —— 红点会把聊天页的轮询成本复制到每一页');
  const calls = BADGE.match(/fetchImpl\(/g) || [];
  assert.equal(calls.length, 1, `fetchImpl 出现 ${calls.length} 次，应该只有一处`);
});

t('B-09 聊天页自己不挂红点模块（那一页每轮就写回了游标，红点恒为 0）', () => {
  assert.match(BADGE, /!document\.getElementById\('chat-log'\)/, '自动启动没有排除聊天页');
});

t('B-10 隐藏的标签页不拉（切回来会补），且 bfcache 回来要重算', () => {
  assert.match(BADGE, /visibilityState === 'hidden'\) return;/, '后台标签页也会拉一次');
  assert.match(BADGE, /pageshow/, 'bfcache 回来没有重算');
});

t('B-11 聊天页看完/发完把游标写回，且后台时不写', () => {
  assert.match(SRC, /localStorage\.setItem\(SEEN_KEY/, 'chat.js 没写已读游标 —— 别的页面上的红点永远不会消');
  const save = SRC.slice(SRC.indexOf('function saveSeen()'), SRC.indexOf('function syncSend()'));
  assert.match(save, /visibilityState !== 'visible'\) return;/, '在后台标签页里也把游标推进了 —— 那些消息人还没看');
  assert.match(SRC, /import \{ KEY as SEEN_KEY \} from '\.\/chat-badge\.js'/, '游标键名不是从 chat-badge 取的，两处会漂');
});

t('B-12 红点的 hidden 必须压过 .chat-dot 的 display（否则空药丸常驻）', () => {
  assert.match(CSS, /\.chat-dot\[hidden\]\s*\{\s*display:\s*none/, '没有 .chat-dot[hidden] 规则：hidden 会被 .chat-dot 的 display 顶掉');
});

t('B-13 页面内被 hidden 切换的元素不声明 display（否则 UA 那条压不住）', () => {
  /* .chat-jump 是 <button>、.chat-tip 是 <p>，都没写 display，所以 UA 的
     [hidden]{display:none} 压得住，不需要在 chat.html 里再写一遍兜底。
     但这条「碰巧安全」是有条件的：谁给 .chat-tip 加一句 display:flex 做排版，
     登录后那句提示就再也隐藏不掉。旧版判据靠「写死兜底」封这个口，现在改成
     验条件本身 —— 一旦有人加了 display，这里立刻红；hidden-guard 也会在
     --check 里报红并 --fix 补回规则，两道守着同一件事。 */
  const style = HTML.slice(HTML.indexOf('<style>'), HTML.indexOf('</style>'))
    .replace(/\/\*[\s\S]*?\*\//g, '')
    /* 打印块里的 `display:none !important` 只在纸上生效，屏幕上无关 ——
       不剥掉它，这条断言会把「打印时藏起来」误当成「屏幕上顶掉 hidden」。 */
    .replace(/@media\s+print\s*\{[\s\S]*?\n\}/g, '');
  const plain = [...style.matchAll(/([^{}]*\.chat-(?:jump|tip)[^{}]*)\{([^{}]*)\}/g)].filter(
    (m) => !/\[hidden\]/.test(m[1])
  );
  const withDisplay = plain.filter((m) => /display\s*:/.test(m[2]));
  assert.equal(
    withDisplay.length,
    0,
    `.chat-jump / .chat-tip 上写了 display（${withDisplay.map((m) => m[1].trim()).join(', ')}）—— hidden 会被顶掉，要么去掉 display，要么让 hidden-guard 补兜底`
  );
});

let pass = 0;
for (const [name, fn] of cases) {
  try {
    await fn();
    console.log(`  ok  ${name}`);
    pass++;
  } catch (e) {
    console.log(`  FAIL ${name}\n       ${e.message}`);
    process.exitCode = 1;
  }
}
console.log(`\n${pass}/${cases.length} passed`);
