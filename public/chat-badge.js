/* 聊天室未读红点（全站，除聊天页本身）。
 *
 * 口径：每页**只打一次** /api/chat?after=<已读游标>，不轮询。
 *   红点回答的是「上次之后有没有人说话」，不是实时未读数；为它轮询等于把
 *   聊天页的成本复制到每一次页面浏览上（一篇公众号级别的文章页一天几百次访问，
 *   那就是几百次白刷）。要实时，人在聊天页里已经有轮询了。
 *
 * 为什么记在 localStorage 而不是服务端：
 *   未读是「这个浏览器看到哪了」，同一账号在手机和电脑上天然不同步 ——
 *   存服务端就得给 chat 加一张 per-user 游标表，再处理多设备互相清未读的怪事。
 *   换设备看到红点、点进去就清，这个行为本身就是对的。
 *
 * 首次访问不显示红点：没有游标时直接返回。否则每个新访客一进来就看到
 * 「50+」，那不是未读，是「你还没来过」。
 */
export const KEY = 'x_chat_seen';
export const PAGE = 50; // 与服务端 src/chat.js 的 PAGE 一致：拿满一页说明可能还有更多

/** 红点上的字。拿满一页（more）时写「50+」，不是精确数 —— 我们确实不知道总数。 */
export function badgeText(n, more = false) {
  const v = Math.max(0, Math.floor(Number(n) || 0));
  if (more) return `${v}+`;
  return v > 99 ? '99+' : String(v);
}

/** 读已读游标。没有 / 非法 / 存了脏东西都当「没来过」。 */
export function readSeen(store) {
  try {
    const raw = store && store.getItem(KEY);
    if (raw == null || raw === '') return null;
    const n = Number(raw);
    return Number.isInteger(n) && n >= 0 ? n : null;
  } catch {
    // localStorage 在隐私模式/被禁用时会抛 —— 红点不该因为读不到而报错
    return null;
  }
}

/** 纯函数：要不要显示、显示多少。res 是 /api/chat 的原样返回。 */
export function plan(seen, res) {
  if (seen == null) return null;
  const last = Number(res && res.last) || 0;
  const list = res && Array.isArray(res.messages) ? res.messages : [];
  if (last <= seen) return null; // 没有新的
  if (!list.length) return null; // 有新的但这一页拿不到（被隐去、或游标在旧数据里）
  return { count: list.length, more: list.length >= PAGE };
}

/** 把结果画到所有 [data-chat-dot] 上。返回 plan 的结果（测试要看）。 */
export async function refresh({ doc = document, store = globalThis.localStorage, fetchImpl = globalThis.fetch } = {}) {
  const dots = [...doc.querySelectorAll('[data-chat-dot]')];
  if (!dots.length) return null;

  const seen = readSeen(store);
  let p = null;
  if (seen != null) {
    try {
      const res = await fetchImpl(`/api/chat?after=${seen}`, {
        credentials: 'same-origin',
        headers: { accept: 'application/json' },
      });
      if (res.ok) p = plan(seen, await res.json());
    } catch {
      // 拿不到就不显示：红点是提示，不是状态机，失败时安静地不出现
      p = null;
    }
  }

  for (const el of dots) {
    if (p) {
      el.textContent = badgeText(p.count, p.more);
      el.hidden = false;
    } else {
      el.textContent = '';
      el.hidden = true;
    }
  }
  return p;
}

function start() {
  const run = () => {
    // 后台标签页不白打一次；切回来时 pageshow/visibilitychange 会补上
    if (document.visibilityState === 'hidden') return;
    refresh().catch(() => {});
  };
  run();
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') run();
  });
  // bfcache 回来时页面不会重新执行脚本，红点得重算
  globalThis.addEventListener?.('pageshow', (e) => {
    if (e && e.persisted) run();
  });
}

/* 聊天页自己不挂这个模块：它每轮轮询结束时会把已读游标写回去，
   红点在那儿恒为 0，多打一次请求没有意义。 */
if (typeof document !== 'undefined' && document.querySelector('[data-chat-dot]') && !document.getElementById('chat-log')) {
  start();
}
