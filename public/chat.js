/* 聊天室前端：短轮询 + 发送 + 管理员隐去。
 *
 * 为什么是短轮询而不是 SSE / WebSocket：
 *   免费计划没有 WebSocket，也没有 Durable Objects 能跨实例推消息。SSE 在 Workers 上
 *   只能「每条连接自己 sleep 着查库」，而单次 invocation 的 CPU 只有 10ms —— 那不是
 *   长连接，是把计费单位换成连接数。短轮询是唯一一条不依赖平台特性的路。
 *
 * 两条节流纪律（云额度是硬上限，10 万请求/天）：
 *   1) **页面隐藏就完全不发**，不是「拉长间隔」。隐藏时连定时器都不排，切回来立刻拉一次
 *      并把退避复位 —— 后台标签页一小时发 0 个请求，而不是 90 个。
 *   2) 没新消息就翻倍退避（10→20→40 封顶），一有新消息立刻回到 10s。
 *      聊天真正的成本是「没人说话时的空转」，退避打的是这一段。
 *
 * 轮询用 setTimeout 链而不是 setInterval：间隔要能被新消息动态改小，而且
 * 隐藏时要能「不再排下一次」—— setInterval 做不到后者（清掉再重建就等于 setTimeout）。
 *
 * 与 Pjax 的关系：/chat 不在 pjax.js 的白名单里（进不来），但**离开** /chat 时
 * 点首页/文章会被 Pjax 接管（白名单看的是目标地址）。那时 main 被换掉，
 * 定时器还在跑就是幽灵请求，所以 mount 时登记 __pjaxScrub(stop)。
 */

import { avatarSrc } from './avatar.js';
import { KEY as SEEN_KEY } from './chat-badge.js';

export const MAX_LEN = 500;
export const BASE_MS = 10000;
export const MAX_MS = 40000;
/* 占位块的三态文案。空房和连不上是两件事，别都停在「正在加载…」——
   那句是给「还没拉到」用的，拉到了就该换掉（P-146）。 */
export const LOADING_TEXT = '正在加载…';
export const EMPTY_TEXT = '还没有人说话';
export const FAIL_TEXT = '连不上，稍后自动重试';

/** 第 n 档退避间隔。0 档 = 基线上限，之后翻倍，到 max 封顶。 */
export function nextGap(step, base = BASE_MS, max = MAX_MS) {
  const n = Math.max(0, Math.min(Number(step) || 0, 8));
  return Math.min(base * 2 ** n, max);
}

/** 按 id 去重合并，保持升序。已有对象不替换 —— 重渲染会让正在看的那条闪一下。 */
export function merge(list, incoming) {
  if (!Array.isArray(incoming) || !incoming.length) return list;
  const seen = new Set(list.map((m) => m.id));
  const add = incoming.filter((m) => m && Number.isFinite(Number(m.id)) && !seen.has(Number(m.id)));
  if (!add.length) return list;
  return list.concat(add).sort((a, b) => Number(a.id) - Number(b.id));
}

/** 码点长度 —— '👍'.length 是 2，按 .length 数会让满屏 emoji 少一半额度。 */
export function pointLen(s) {
  return Array.from(String(s == null ? '' : s)).length;
}

/** created_at 是 UTC 裸字符串（'2026-11-30 16:45:18'，没有 Z），不补 Z 会被当本地时间。 */
export function parseAt(s) {
  const raw = String(s || '').trim();
  if (!raw) return null;
  const d = new Date(raw.replace(' ', 'T') + (/[zZ]|[+-]\d\d:\d\d$/.test(raw) ? '' : 'Z'));
  return isNaN(d) ? null : d;
}

/** 气泡上的时间：当天只给 HH:MM，跨天补日期。 */
export function fmtClock(s, now = Date.now()) {
  const d = parseAt(s);
  if (!d) return '';
  const p = (n) => String(n).padStart(2, '0');
  const hm = `${p(d.getHours())}:${p(d.getMinutes())}`;
  const t = new Date(now);
  return d.getFullYear() === t.getFullYear() && d.getMonth() === t.getMonth() && d.getDate() === t.getDate()
    ? hm
    : `${p(d.getMonth() + 1)}-${p(d.getDate())} ${hm}`;
}

/** 滚动条是不是已经贴着底。留 80px 余量：贴底的人在 1~2 行误差内不该被判定为「在看上面」。 */
export function atBottom(el, slack = 80) {
  if (!el) return true;
  return el.scrollHeight - el.scrollTop - el.clientHeight <= slack;
}

export function mountChat(doc = document) {
  const log = doc.getElementById('chat-log');
  const form = doc.getElementById('chat-form');
  const input = doc.getElementById('chat-input');
  const send = doc.getElementById('chat-send');
  const count = doc.getElementById('chat-count');
  const tip = doc.getElementById('chat-tip');
  const lit = doc.getElementById('chat-lit');
  const jump = doc.getElementById('chat-jump');
  if (!log || !form || !input || !send) return null;

  /* 检查脚本靠它把 10 秒压成几百毫秒。生产环境没人设这个值，
     所以这里不是开关，是一处可测性钩子（同 boot.js 的 __ASSET_H__）。 */
  const seed = Number(globalThis.__CHAT_MS__);
  const BASE = Number.isFinite(seed) && seed > 0 ? seed : BASE_MS;
  const MAX = Math.max(BASE, Math.min(seed > 0 ? seed * 4 : MAX_MS, MAX_MS));

  let list = [];
  let last = 0;
  let step = 0;
  let timer = 0;
  let dead = false;
  let busy = false;
  let admin = false;
  let ctl = null;

  function setLit(state, text) {
    if (!lit) return;
    lit.dataset.state = state;
    if (text) lit.textContent = text;
  }

  function scrollBottom(force) {
    if (!force && !atBottom(log)) return;
    log.scrollTop = log.scrollHeight;
  }

  function markJump(on) {
    if (!jump) return;
    jump.hidden = !on;
  }

  function nodeFor(m) {
    const row = doc.createElement('div');
    /* 类名一律写字面量，不拼串：TC-40 的采集器从 `className = 'a' + cond` 里
       读不出名字，判红是「断言失明」，而失明的断言比没有断言更糟（P-065）。 */
    row.className = 'cm';
    if (m.mine) row.classList.add('cm-me');
    row.dataset.id = String(m.id);

    const src = avatarSrc(m.avatar, 60);
    const ava = doc.createElement(src ? 'img' : 'span');
    ava.className = 'cm-ava';
    if (!src) ava.classList.add('ph');
    if (src) {
      ava.src = src;
      ava.alt = '';
      ava.width = 30;
      ava.height = 30;
      ava.loading = 'lazy';
      ava.decoding = 'async';
    } else {
      ava.textContent = String(m.name || '?').trim().charAt(0).toUpperCase() || '?';
    }

    const body = doc.createElement('div');
    body.className = 'cm-body';

    const head = doc.createElement('div');
    head.className = 'cm-head';
    const nm = doc.createElement('span');
    nm.className = 'cm-name';
    nm.textContent = m.name || '匿名';
    head.append(nm);
    if (m.is_admin) {
      const badge = doc.createElement('span');
      badge.className = 'cm-adm';
      badge.textContent = '博主';
      head.append(badge);
    }
    const t = doc.createElement('time');
    t.className = 'cm-time';
    t.textContent = fmtClock(m.created_at);
    head.append(t);

    const text = doc.createElement('div');
    text.className = 'cm-text';
    /* 一律 textContent。消息是用户写的，拼 HTML 就得指望 esc 一处不漏，
       而这页的消息还要参与「隐去/恢复」这类二次操作 —— 没有内联 HTML 就没有这条路。 */
    text.textContent = m.body;

    body.append(head, text);
    row.append(ava, body);

    if (admin) {
      const hide = doc.createElement('button');
      hide.type = 'button';
      hide.className = 'cm-hide';
      hide.title = '隐去这条';
      hide.setAttribute('aria-label', '隐去这条消息');
      hide.textContent = '×';
      hide.addEventListener('click', () => doHide(m.id, hide));
      row.append(hide);
    }
    return row;
  }

  /** 把一批消息并进列表。返回「有没有新增」。 */
  function apply(incoming, serverLast) {
    const stick = atBottom(log);
    const before = list.length;
    list = merge(list, incoming || []);
    for (const m of list.slice(before)) log.append(nodeFor(m));

    const ids = list.map((m) => Number(m.id));
    last = Math.max(last, Number(serverLast) || 0, ids.length ? ids[ids.length - 1] : 0);

    const grew = list.length > before;
    if (grew) {
      if (stick) scrollBottom(true);
      else markJump(true);
    }
    /* 占位块的去留跟「有没有消息」走，不跟「这次长没长」走。
       原来只在 grew 时摘，于是空房（接口回 messages: []）永远停在「正在加载…」——
       房间刚建好那天，每个访客看到的都是这句转不完的话（P-146）。 */
    const ph = log.querySelector('.chat-empty');
    if (list.length) ph?.remove();
    else if (ph && ph.textContent !== EMPTY_TEXT) ph.textContent = EMPTY_TEXT;
    saveSeen();
    return grew;
  }

  /* 已读游标写回 localStorage：别人页脚上那个红点靠它算。
     页面在后台时不写 —— 人在别的标签页，这些消息他还没看，红点该留着。 */
  function saveSeen() {
    if (!last || doc.visibilityState !== 'visible') return;
    try {
      globalThis.localStorage.setItem(SEEN_KEY, String(last));
    } catch {
      // 隐私模式下 localStorage 会抛，红点失效但不该影响发消息
    }
  }

  function syncSend() {
    const n = pointLen(input.value);
    if (count) {
      count.textContent = n ? `${n}/${MAX_LEN}` : '';
      count.dataset.over = n > MAX_LEN ? '1' : '0';
    }
    send.disabled = busy || input.disabled || !input.value.trim() || n > MAX_LEN;
  }

  function schedule() {
    clearTimeout(timer);
    timer = 0;
    // 隐藏时不排下一次：不是「排了但不发」，是根本不排
    if (dead || doc.visibilityState === 'hidden') return;
    timer = setTimeout(tick, nextGap(step, BASE, MAX));
  }

  async function tick() {
    timer = 0;
    if (dead || doc.visibilityState === 'hidden') return;
    ctl = typeof AbortController === 'function' ? new AbortController() : null;
    try {
      const res = await fetch('/api/chat' + (last > 0 ? `?after=${last}` : ''), {
        credentials: 'same-origin',
        headers: { accept: 'application/json' },
        signal: ctl ? ctl.signal : undefined,
      });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const data = await res.json();
      if (dead) return;
      const grew = apply(data.messages, data.last);
      step = grew ? 0 : step + 1;
      setLit('on', '已连接');
    } catch (e) {
      if (dead || (e && e.name === 'AbortError')) return;
      // 拿不到就退避，别在断网时 10 秒一次白烧额度；下次成功会复位
      step += 1;
      setLit('err', '连接不畅，稍后重试');
      /* 一条都没拉到过的话，占位得说清楚是「连不上」，不是「正在加载」。 */
      const ph = log.querySelector('.chat-empty');
      if (!list.length && ph && ph.textContent !== FAIL_TEXT) ph.textContent = FAIL_TEXT;
    }
    schedule();
  }

  async function submit() {
    const raw = input.value;
    if (busy || input.disabled || !raw.trim() || pointLen(raw) > MAX_LEN) return;
    busy = true;
    syncSend();
    try {
      const res = await fetch('/api/chat', {
        method: 'POST',
        credentials: 'same-origin',
        headers: { 'content-type': 'application/json', accept: 'application/json' },
        body: JSON.stringify({ body: raw }),
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok || !data.ok) {
        throw Object.assign(new Error(data.error || `HTTP ${res.status}`), { status: res.status });
      }
      input.value = '';
      if (data.message) apply([data.message], data.id);
      scrollBottom(true);
      markJump(false);
      /* 发完立刻拉一次：这几秒里别人说的话要接上，否则自己的消息会孤零零挂在最后
         直到下一轮到。同时把退避复位 —— 刚有人说话，是最活跃的时候。 */
      step = 0;
      clearTimeout(timer);
      timer = 0;
      tick();
    } catch (e) {
      toast(e.message || '发送失败');
      if (e.status === 401) lock('登录后才能发言');
    } finally {
      busy = false;
      syncSend();
      input.focus({ preventScroll: true });
    }
  }

  async function doHide(id, btn) {
    btn.disabled = true;
    try {
      const res = await fetch('/api/chat/hide', {
        method: 'POST',
        credentials: 'same-origin',
        headers: { 'content-type': 'application/json', accept: 'application/json' },
        body: JSON.stringify({ id }),
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok || !data.ok) throw new Error(data.error || `HTTP ${res.status}`);
      list = list.filter((m) => Number(m.id) !== Number(id));
      log.querySelector(`.cm[data-id="${id}"]`)?.remove();
      toast('已隐去');
    } catch (e) {
      btn.disabled = false;
      toast(e.message || '操作失败');
    }
  }

  let toastEl = null;
  let toastTimer = 0;
  function toast(msg) {
    if (!toastEl) {
      toastEl = doc.createElement('div');
      toastEl.className = 'chat-toast';
      toastEl.setAttribute('role', 'status');
      doc.body.append(toastEl);
    }
    toastEl.textContent = msg;
    toastEl.dataset.on = '1';
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      if (toastEl) toastEl.dataset.on = '0';
    }, 2600);
  }

  function lock(msg) {
    input.disabled = true;
    /* 只把提示露出来，不改它的文字 —— 那行里带着「去登录」的链接（href 带 next=/chat），
       用 textContent 覆写会把链接一起抹掉，只剩一句没有出路的「登录后才能发言」。 */
    if (tip) {
      tip.hidden = false;
      if (msg) tip.title = msg;
    }
    syncSend();
  }

  function onVis() {
    if (doc.visibilityState === 'hidden') {
      // 立刻停：等下一次 tick 再判断就已经多烧一个请求了
      clearTimeout(timer);
      timer = 0;
      if (ctl) ctl.abort();
      ctl = null;
      return;
    }
    step = 0;
    if (!timer && !dead) tick();
  }

  form.addEventListener('submit', (e) => {
    e.preventDefault();
    submit();
  });
  input.addEventListener('input', syncSend);
  input.addEventListener('keydown', (e) => {
    // Enter 发送、Shift+Enter 换行：聊天框里回车换行是最反直觉的那个默认
    if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) {
      e.preventDefault();
      submit();
    }
  });
  jump?.addEventListener('click', () => {
    scrollBottom(true);
    markJump(false);
  });
  doc.addEventListener('visibilitychange', onVis);

  function stop() {
    dead = true;
    clearTimeout(timer);
    timer = 0;
    if (ctl) ctl.abort();
    ctl = null;
    doc.removeEventListener('visibilitychange', onVis);
  }
  // 离开 /chat 被 Pjax 接管时，main 会被换掉，定时器必须跟着停
  if (typeof globalThis.__pjaxScrub === 'function') globalThis.__pjaxScrub(stop);
  globalThis.addEventListener?.('pagehide', stop, { once: true });

  /* 首屏：先问登录态（决定能不能发），再拉第一页。
     两件事并行发出去，谁先回来都行 —— 消息列表不需要等登录态。 */
  input.disabled = true;
  syncSend();
  fetch('/api/me', { credentials: 'same-origin', headers: { accept: 'application/json' } })
    .then((r) => (r.ok ? r.json() : { user: null }))
    .then((d) => {
      const me = d && d.user;
      if (!me) {
        lock('登录后才能发言');
        return;
      }
      admin = !!me.is_admin;
      input.disabled = false;
      if (tip) tip.hidden = true;
      input.placeholder = `以 ${me.name || me.login} 的身份说话…`;
      syncSend();
    })
    .catch(() => lock('登录后才能发言'));

  log.textContent = '';
  const empty = doc.createElement('div');
  empty.className = 'chat-empty';
  empty.textContent = LOADING_TEXT;
  log.append(empty);

  tick();
  return { stop, get list() { return list; } };
}

/* 有容器就自己启：这页只此一处使用，不需要再走 boot.js 的动态 import。
   没有容器（Node 里 import 本模块做单测）就什么都不做。 */
if (typeof document !== 'undefined' && document.getElementById('chat-log')) mountChat();
