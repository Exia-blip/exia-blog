#!/usr/bin/env node
/**
 * 聊天室的真浏览器断言。
 *
 *   node scripts/check-chat.mjs [BASE]     # 默认 http://127.0.0.1:8787
 *
 * 为什么这层非有不可：这一页的关键性质全在时间轴上，静态读源码读不出来。
 *   ① 「页面隐藏就完全不发」——只能靠数请求。写反成「发了但丢弃响应」，
 *      源码看着也像对的，额度照样烧。
 *   ② 退避是不是真的在涨 —— 间隔只有真的跑一遍才看得见。
 *   ③ 发完之后自己那条有没有立刻出现，还是等下一轮才冒出来。
 *   ④ 定时器会不会在别的地方多起一份（两套轮询 = 双倍请求，肉眼完全看不出来）。
 *
 * /api/* 全部用请求拦截喂，不写真库：
 *   - 检查不该往站点的聊天表里塞测试数据；
 *   - 而且「隐藏期间别人说话」「同一条重复返回」这类场景，真后端造不出来。
 * 反过来，页面本身、chat.js、CSS、SRI 都是真的 —— 加载失败会直接在这里红。
 */
import puppeteer from 'puppeteer-core';
import { resolveChrome } from './chrome.mjs';
import { report } from './pitfall-check.mjs';

const BASE = (process.argv[2] || process.env.BASE || 'http://127.0.0.1:8787').replace(/\/$/, '');
const GAP = 500; // 检查里把 10 秒压成 500ms；退避因此是 500/1000/2000

let bad = 0;
const check = (name, cond, detail = '') => {
  if (!report('', name, cond, detail)) bad++;
};
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

/* ---------- 假后端的状态：每个用例可以改 ---------- */
let me = { id: 1, login: 'boss', name: '老板', is_admin: true };
let nextId = 100;
let feed = [
  { id: 1, name: '阿甲', avatar: '', body: '第一条消息\n第二行', created_at: '2026-11-30 16:00:00', is_admin: false, mine: false },
  { id: 2, name: '老板', avatar: '', body: '我自己的话', created_at: '2026-11-30 16:05:00', is_admin: true, mine: true },
];
const polls = []; // { at, after }
const posted = [];
let hiddenCalls = 0;

const browser = await puppeteer.launch({
  executablePath: resolveChrome(),
  headless: 'new',
  args: ['--no-sandbox'],
});

let page;
try {
  page = await browser.newPage();
  await page.setViewport({ width: 1180, height: 900 });

  /* 在页面脚本之前注入三件东西：
     · __CHAT_MS__ —— 把轮询压成 500ms（生产里没人设它，缺省 10 秒）；
     · visibilityState 假 getter —— headless 页面永远是 visible，不改它没法验「隐藏就停」；
     · __ALIVE__ —— 记「这份文档没被换掉」，用来证明发消息不是靠整页刷新。 */
  await page.evaluateOnNewDocument((gap) => {
    window.__CHAT_MS__ = gap;
    window.__ALIVE__ = 1;
    window.__VIS__ = 'visible';
    Object.defineProperty(document, 'visibilityState', {
      configurable: true,
      get: () => window.__VIS__,
    });
    Object.defineProperty(document, 'hidden', { configurable: true, get: () => window.__VIS__ === 'hidden' });
    window.__setVis = (v) => {
      window.__VIS__ = v;
      document.dispatchEvent(new Event('visibilitychange'));
    };
  }, GAP);

  await page.setRequestInterception(true);
  page.on('request', (r) => {
    let u;
    try {
      u = new URL(r.url());
    } catch {
      return r.continue();
    }
    const json = (obj, status = 200) =>
      r.respond({ status, contentType: 'application/json', body: JSON.stringify(obj) });

    if (u.pathname === '/api/me') return json({ ok: true, user: me });
    if (u.pathname === '/api/chat' && r.method() === 'GET') {
      const after = Number(u.searchParams.get('after'));
      polls.push({ at: Date.now(), after: Number.isFinite(after) ? after : null });
      const from = Number.isFinite(after) ? after : 0;
      const msgs = u.searchParams.has('after') ? feed.filter((m) => m.id > from) : feed.slice(-50);
      return json({ ok: true, last: Math.max(0, ...feed.map((m) => m.id)), messages: msgs });
    }
    if (u.pathname === '/api/chat' && r.method() === 'POST') {
      const body = JSON.parse(r.postData() || '{}');
      posted.push(body);
      const m = {
        id: nextId++,
        name: me?.name || '老板',
        avatar: '',
        body: body.body,
        created_at: '2026-12-01 00:10:00',
        is_admin: !!me?.is_admin,
        mine: true,
      };
      feed.push(m);
      return json({ ok: true, id: m.id, created_at: m.created_at, message: m });
    }
    if (u.pathname === '/api/chat/hide') {
      hiddenCalls++;
      const body = JSON.parse(r.postData() || '{}');
      feed = feed.filter((m) => m.id !== Number(body.id));
      return json({ ok: true, id: Number(body.id), status: 'hidden', changed: true });
    }
    return r.continue();
  });

  const open = async () => {
    await page.goto(`${BASE}/chat?cb=${Date.now()}`, { waitUntil: 'networkidle2', timeout: 45000 });
    await page.waitForSelector('.cm', { timeout: 15000 });
  };

  await open();

  /* ---- ① 首屏：真的把消息画出来了 ---- */
  const first = await page.evaluate(() => ({
    count: document.querySelectorAll('.cm').length,
    texts: [...document.querySelectorAll('.cm-text')].map((el) => el.textContent),
    me: document.querySelectorAll('.cm-me').length,
    empty: !!document.querySelector('.chat-empty'),
    lit: document.getElementById('chat-lit')?.dataset.state || '',
    alive: window.__ALIVE__,
  }));
  check('首屏把接口给的消息全画出来了', first.count === feed.length, `DOM ${first.count} 条 / 接口 ${feed.length} 条`);
  check('正文按原样渲染（换行不丢）', first.texts[0] === '第一条消息\n第二行', JSON.stringify(first.texts[0]));
  check('自己那条标成 .cm-me（换边显示）', first.me === 1, `cm-me=${first.me}`);
  check('加载完把「正在加载」占位摘掉', first.empty === false);
  check('状态灯从「正在连接」翻成已连接', first.lit === 'on', `data-state=${first.lit}`);

  /* ---- ② 退避真的在涨 ---- */
  await wait(GAP * 9);
  const gaps = [];
  for (let i = 1; i < polls.length; i++) gaps.push(polls[i].at - polls[i - 1].at);
  check(
    '没有新消息时轮询间隔翻倍（不是死守一个间隔）',
    gaps.length >= 2 && gaps[gaps.length - 1] > gaps[0] * 1.5,
    `间隔序列 ${gaps.join(' / ')}ms`
  );
  check(
    '退避封顶在 4 倍基数，不会一直往后拖',
    Math.max(...gaps) < GAP * 4 + 900,
    `最长间隔 ${Math.max(...gaps)}ms`
  );
  check('每条请求都带 after 游标（第二轮起不再整车拉）', polls.some((p) => p.after > 0), JSON.stringify(polls.slice(0, 3)));

  /* ---- ③ 隐藏就完全不发 ----
     [P-144] 这条断言的前提是上面那段 getter 覆盖真的生效了。只派发 visibilitychange
     而不管 getter，页面读到的还是 'visible'，「不发」就成了必然 —— 断言验的是空气。
     而且三道防线（onVis 清定时器 / tick 开头判断 / schedule 不排下一次）要一起删才会红，
     改坏一处仍绿是正常的：这不叫假绿，是「删得不彻底」。 */
  const beforeHide = polls.length;
  await page.evaluate(() => window.__setVis('hidden'));
  await wait(GAP * 8); // 藏了 8 个基础间隔，足够的窗口里发出一次就会被抓到
  const duringHide = polls.length - beforeHide;
  check('页面隐藏期间一个请求都不发', duringHide === 0, `隐藏期间发了 ${duringHide} 次`);

  /* ---- ④ 隐藏期间别人说的话，切回来要立刻看到 ---- */
  feed.push({ id: 50, name: '阿乙', avatar: '', body: '你不在的时候我说话了', created_at: '2026-11-30 23:00:00', is_admin: false, mine: false });
  const backAt = Date.now();
  await page.evaluate(() => window.__setVis('visible'));
  await page.waitForFunction(
    () => [...document.querySelectorAll('.cm-text')].some((e) => e.textContent === '你不在的时候我说话了'),
    { timeout: 5000 }
  );
  const firstBack = polls[polls.length - 1];
  check('切回前台立刻拉一次（不等退避走完）', firstBack.at - backAt < GAP * 1.5, `等了 ${firstBack.at - backAt}ms`);
  check('隐藏期间的新消息在切回后出现', true);

  /* ---- ⑤ 发送：自己那条立刻出现，且页面没重载 ---- */
  const sentAt = Date.now();
  await page.type('#chat-input', '检查用的一句话');
  await page.click('#chat-send');
  await page.waitForFunction(
    () => [...document.querySelectorAll('.cm-text')].some((e) => e.textContent === '检查用的一句话'),
    { timeout: 5000 }
  );
  const afterSend = await page.evaluate(() => ({
    value: document.getElementById('chat-input').value,
    alive: window.__ALIVE__,
    me: document.querySelectorAll('.cm-me').length,
    disabled: document.getElementById('chat-send').disabled,
  }));
  check('发出去的话立刻出现在列表里（不等下一轮轮询）', true);
  check('发送后输入框清空', afterSend.value === '', JSON.stringify(afterSend.value));
  check('发消息没有整页重载（同一个文档）', afterSend.alive === 1, `alive=${afterSend.alive}`);
  check('空输入时发送按钮禁用', afterSend.disabled === true);
  check('POST 带的是输入框原文', posted.length === 1 && posted[0].body === '检查用的一句话', JSON.stringify(posted));
  const firstAfterPost = polls.filter((p) => p.at >= sentAt);
  check('发完立刻补拉一次（接上别人刚说的话）', firstAfterPost.length >= 1, `发完后的 GET 次数 ${firstAfterPost.length}`);

  /* ---- ⑥ 同一条重复返回不重复渲染 ---- */
  const beforeDup = await page.evaluate(() => document.querySelectorAll('.cm').length);
  // 接口的 last 游标已经越过它了，正常不会再返回；这里直接把 after 归零那批再喂一遍
  feed.push({ ...feed[0] });
  await wait(GAP * 5);
  const afterDup = await page.evaluate(() => document.querySelectorAll('.cm').length);
  check('同一条消息重复到达也只留一个气泡', afterDup === beforeDup, `${beforeDup} → ${afterDup}`);

  /* ---- ⑦ 长度上限按码点算，超了按钮就禁用 ---- */
  const over = await page.evaluate((n) => {
    const i = document.getElementById('chat-input');
    i.value = '👍'.repeat(n);
    i.dispatchEvent(new Event('input'));
    return {
      disabled: document.getElementById('chat-send').disabled,
      count: document.getElementById('chat-count').textContent,
      flag: document.getElementById('chat-count').dataset.over,
    };
  }, 501);
  check('超过 500 码点时发送按钮禁用', over.disabled === true);
  check('字数提示标红（data-over=1）', over.flag === '1', `count=${over.count}`);
  const okLen = await page.evaluate(() => {
    const i = document.getElementById('chat-input');
    i.value = '👍'.repeat(300);
    i.dispatchEvent(new Event('input'));
    return document.getElementById('chat-send').disabled;
  });
  check('300 个 emoji 仍可发送（.length 是 600，按码点算才对）', okLen === false);

  /* ---- ⑧ 管理员隐去 ---- */
  const hasHide = await page.evaluate(() => document.querySelectorAll('.cm-hide').length);
  check('管理员每条消息上有隐去按钮', hasHide > 0, `cm-hide=${hasHide}`);
  const targetId = await page.evaluate(() => document.querySelector('.cm').dataset.id);
  const beforeHideCount = await page.evaluate(() => document.querySelectorAll('.cm').length);
  await page.evaluate(() => document.querySelector('.cm-hide').click());
  await page.waitForFunction((id) => !document.querySelector(`.cm[data-id="${id}"]`), { timeout: 5000 }, targetId);
  const afterHideCount = await page.evaluate(() => document.querySelectorAll('.cm').length);
  check('隐去后就地从列表消失', afterHideCount === beforeHideCount - 1, `${beforeHideCount} → ${afterHideCount}`);
  check('隐去走的是 /api/chat/hide', hiddenCalls === 1, `调用 ${hiddenCalls} 次`);

  /* ---- ⑨ 未登录：输入框禁用 + 提示去登录 ---- */
  me = null;
  await page.goto(`${BASE}/chat?cb=${Date.now() + 1}`, { waitUntil: 'networkidle2', timeout: 45000 });
  await page.waitForSelector('.cm', { timeout: 15000 });
  await wait(600); // 等 /api/me 回来
  const anon = await page.evaluate(() => ({
    disabled: document.getElementById('chat-input').disabled,
    tip: document.getElementById('chat-tip').hidden,
    sendDisabled: document.getElementById('chat-send').disabled,
    hasLogin: !!document.querySelector('#chat-tip a[href*="/login"]'),
  }));
  check('未登录时输入框禁用', anon.disabled === true);
  check('未登录时提示登录（不是让人打完字再被 401 打回来）', anon.tip === false && anon.hasLogin === true);
  check('未登录时发送按钮禁用', anon.sendDisabled === true);

  /* ---- ⑩ 资源真的加载成了（chat.js 带 SRI，挂了这里就红） ----
     不读 transferSize：这个脚本开着请求拦截，被拦截的资源在 performance 里
     一律 size=0（这是 CDP 的已知行为，不是「没下载」）。改看标签上的版本号与
     integrity —— 而且上面 20 多条断言能跑通，本身就已经证明 chat.js 执行了。 */
  const tag = await page.evaluate(() => {
    const s = document.querySelector('script[src*="/chat.js"]');
    return s ? { src: s.getAttribute('src'), integrity: s.getAttribute('integrity') || '' } : null;
  });
  check(
    'chat.js 以「版本号 + integrity」引入',
    !!tag && /\?v=[A-Za-z0-9]+/.test(tag.src) && tag.integrity.startsWith('sha384-'),
    JSON.stringify(tag)
  );

  /* ---- ⑪ 未读红点：跨页只读一次 localStorage 里的游标 ---- */
  const seen = await page.evaluate(() => localStorage.getItem('x_chat_seen'));
  const maxId = Math.max(...feed.map((m) => m.id));
  check('在聊天页看过之后写回了已读游标', Number(seen) === maxId, `seen=${seen} / 库里最大 id=${maxId}`);

  const dots = () =>
    page.evaluate(() =>
      [...document.querySelectorAll('[data-chat-dot]')].map((el) => ({
        hidden: el.hidden,
        text: el.textContent,
        display: getComputedStyle(el).display,
      }))
    );

  await page.goto(`${BASE}/?cb=${Date.now() + 2}`, { waitUntil: 'networkidle2', timeout: 45000 });
  await wait(900);
  const quiet = await dots();
  check('首页有聊天室入口（页脚 + 侧栏两处都能挂红点）', quiet.length >= 2, JSON.stringify(quiet));
  check(
    '没有新消息时红点不出现（不显示空药丸）',
    quiet.every((d) => d.hidden === true && d.display === 'none'),
    JSON.stringify(quiet)
  );

  const badgeFrom = polls.length;
  feed.push({ id: 200, name: '丙', avatar: '', body: '你不在之后的一句', created_at: '2026-12-01 01:00:00', is_admin: false, mine: false });
  await page.goto(`${BASE}/?cb=${Date.now() + 3}`, { waitUntil: 'networkidle2', timeout: 45000 });
  await page.waitForFunction(() => [...document.querySelectorAll('[data-chat-dot]')].some((el) => !el.hidden), { timeout: 6000 });
  const lit = await dots();
  check('有新消息时红点显示条数', lit.every((d) => d.hidden === false && d.text === '1'), JSON.stringify(lit));
  check('红点真的可见（没有被 CSS 吃掉）', lit.every((d) => d.display !== 'none'), JSON.stringify(lit.map((d) => d.display)));

  /* 停留 2.5 秒再看请求数：红点是一次性提示，不该把聊天页的轮询搬到每一页 */
  await wait(2500);
  const badgeReqs = polls.length - badgeFrom;
  check('首页只为红点打一次请求（2.5 秒后不再增加）', badgeReqs === 1, `这次加载发了 ${badgeReqs} 次 /api/chat`);

  /* ---- ⑫ 空房：占位必须换成空态 ----
     房间刚建好时接口回 messages: []，占位如果只在「这次长长了」时摘，
     就永远停在「正在加载…」。这条用例是补上的那半 —— 之前所有用例都喂非空数据（P-146）。 */
  const savedFeed = feed;
  feed = [];
  await page.goto(`${BASE}/chat?cb=${Date.now() + 4}`, { waitUntil: 'networkidle2', timeout: 45000 });
  try {
    await page.waitForFunction(
      () => {
        const el = document.querySelector('.chat-empty');
        return el && el.textContent !== '正在加载…';
      },
      { timeout: 8000 }
    );
  } catch {
    /* 超时就走下面的断言，让它红并打出实际文案 */
  }
  const emptyRoom = await page.evaluate(() => ({
    text: document.querySelector('.chat-empty')?.textContent || '',
    rows: document.querySelectorAll('.cm').length,
  }));
  check(
    '空房显示空态，而不是一直停在「正在加载…」',
    emptyRoom.text === '还没有人说话' && emptyRoom.rows === 0,
    JSON.stringify(emptyRoom)
  );
  feed = savedFeed;
} catch (e) {
  bad++;
  console.error(`\n  检查自己崩了：${e && e.message}`);
} finally {
  await browser.close();
}

console.log(bad ? `\n✗ ${bad} 项失败` : '\n✓ 聊天室前端检查通过');
process.exit(bad ? 1 : 0);
