/* 聊天室接口层：纯判定 + 三个 handler。
 *
 * 为什么和评论不共用一套：
 *   评论是「一篇文章下的留言」，天然分批、天然有上下文；聊天是一条连续流，
 *   同一个人的两条消息在 8 秒内出现是异常，而评论里同一人回两条是常态。
 *   额度、间隔、重复判定三处口径都不同，硬套会两头都不对。所以独立一张表、
 *   独立一桶 key，互不占额度（和登录限流分桶是同一个理由，P-033）。
 *
 * 传输层只有短轮询：免费计划没有 WebSocket，也没有 Durable Objects 能跨实例
 * 推消息；SSE 在 Workers 上只能「每条连接自己 sleep 着查库」，而 CPU 只有 10ms。
 * 所以前端退避拉取（见 public/chat.js），服务端这里只做「比 after 大的给我」，
 * 一条不开长连接的路径，出问题也不会挂住某个 isolate。
 *
 * 判定的顺序就是拒绝理由的优先级，别重排：
 *   登录 → 内容合法（码点长度/控制字符）→ 禁言 → 日额度 → 间隔 → 重复
 * 便宜的先判。日额度读一次表就够（user 与 ip 两行一次 IN 查完）。
 */

import { json, err, nowISO, clientIp } from './utils.js';
import { dayKey, secsToNextDay } from './antispam.js';
import { logAudit } from './audit.js';

/* 长度按**码点**算，不按 .length：'👍'.length === 2，用 .length 限 500 会让
   emoji 多的人平白少一半额度。cleanBody() 里用 Array.from 数。 */
export const MAX_LEN = 500;
export const GAP_SEC = 8; // 同一个人相邻两条的最小间隔
export const DAY_MAX = 80; // 每人每天
/* 同一个 IP 允许多个账号存在（家里、办公室、校园网各一套 NAT），
   所以 IP 的日上限按「3 个账号都打满」给，只用来兜「开一堆小号」这条路。 */
export const IP_DAY_MAX = DAY_MAX * 3;
/* 连着第 3 条一模一样的话才拒：第 1 条是真话，第 2 条是手滑重发，
   第 3 条起才是不看屏幕的刷屏。 */
export const DUP_MAX = 2;
export const PAGE = 50; // 一次最多拿多少条
export const KEEP_ROWS = 2000; // cron 只留最近这么多条

/* 控制字符白名单：只放 \t \n。其余（含 \r、NUL、DEL）一律拒 ——
   它们进 DOM 后会把一行消息撑成诡异形状，或者让日志/通知里出现无法回看的字节。 */
const CTRL_RE = /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/;

/**
 * 纯函数：把客户端丢来的 body 洗成一个可以入库的字符串。
 * @returns {{ok: true, text: string} | {ok: false, error: string}}
 */
export function cleanBody(raw) {
  if (typeof raw !== 'string') return { ok: false, error: '消息格式不对' };
  if (CTRL_RE.test(raw)) return { ok: false, error: '消息里有不可见字符，删掉再发' };
  const text = raw.replace(/\r\n?/g, '\n').trim();
  if (!text) return { ok: false, error: '消息不能为空' };
  const n = Array.from(text).length;
  if (n > MAX_LEN) return { ok: false, error: `消息太长（限 ${MAX_LEN} 字）` };
  return { ok: true, text };
}

/* 单桶判定。checkGap / checkDup 分开是因为 ip 桶只做日上限：
   同一个 NAT 后面的人互不认识，卡他们的间隔等于替别人背锅。 */
function judgeBucket(rec, nowSec, text, { dayMax, checkGap, checkDup }) {
  if (!rec) return { ok: true };
  if (Number(rec.banned) === 1) {
    return { ok: false, status: 403, error: '你被禁言了，如果误伤请联系博主', retry: 3600 };
  }
  const until = Number(rec.until_ts || 0);
  if (until > nowSec) {
    const sec = until - nowSec;
    const mins = Math.ceil(sec / 60);
    return { ok: false, status: 403, error: `你被禁言了，还有约 ${mins} 分钟`, retry: sec };
  }
  const sameDay = rec.day === dayKey(nowSec);
  const hits = sameDay ? Number(rec.hits || 0) : 0;
  if (hits >= dayMax) {
    return {
      ok: false,
      status: 429,
      error: `今天已经发了 ${dayMax} 条，明天再来`,
      retry: secsToNextDay(nowSec),
    };
  }
  if (checkGap && rec.last_ts) {
    const gap = nowSec - Number(rec.last_ts);
    /* gap < 0 说明库里那条时间在未来（换机器/改过时钟），当成没发过放行 ——
       这种脏数据不该把人永久锁在 429 上。 */
    if (gap >= 0 && gap < GAP_SEC) {
      return { ok: false, status: 429, error: `发得太快了，隔 ${GAP_SEC} 秒再发`, retry: GAP_SEC - gap };
    }
  }
  if (checkDup && sameDay && String(rec.last_msg || '') === text && Number(rec.dup || 0) >= DUP_MAX) {
    return { ok: false, status: 429, error: '这句话刚发过了，换一句吧', retry: GAP_SEC };
  }
  return { ok: true };
}

/**
 * 纯函数：两个桶都过了才放行。rec 是 chat_guard 里 user:/ip: 那两行（可能缺）。
 * @param {{user?: object|null, ip?: object|null}} recs
 */
export function judgeChat(recs = {}, nowSec, text) {
  const u = judgeBucket(recs.user, nowSec, text, { dayMax: DAY_MAX, checkGap: true, checkDup: true });
  if (!u.ok) return u;
  const i = judgeBucket(recs.ip, nowSec, text, { dayMax: IP_DAY_MAX, checkGap: false, checkDup: false });
  if (!i.ok) return i;
  return { ok: true };
}

/* ---------------- 读 ---------------- */

const SELECT_COLS = `m.id, m.user_id, m.name, m.avatar, m.body, m.created_at,
  COALESCE(u.is_admin, 0) AS is_admin`;

/* 作者的头像/昵称是**发消息那一刻的快照**（chat_messages 自己那两列），
   但 is_admin 用 join 现取：管理员身份是可收回的，历史消息不该跟着永久顶着
   管理员标。join 挂不上（账号删了）就算普通用户。 */
const SELECT_FROM = `FROM chat_messages m LEFT JOIN users u ON u.id = m.user_id`;

function shape(rows, me) {
  return rows.map((r) => ({
    id: r.id,
    name: r.name,
    avatar: r.avatar,
    body: r.body,
    created_at: r.created_at,
    is_admin: Number(r.is_admin) === 1,
    mine: me > 0 && Number(r.user_id) === me,
  }));
}

/**
 * GET /api/chat?after=<id>
 *   after 给了：只给比它新的（轮询用，升序）
 *   after 没给：给最近一页（首次打开用，也升序）
 * 永远返回 last —— 前端拿它当下一轮的 after，也用来判断「中间断过没有」。
 */
export async function chatList(env, url, user) {
  const db = env.DB;
  /* 空串当「没给」：前端拼 ?after=${last} 时 last 可能是 ''，把它当 400 只会
     制造一堆没法解释的报错。0 是合法的（从最老的一条开始要）。 */
  const raw = String(url.searchParams.get('after') ?? '').trim();
  const me = Number(user?.id || 0);

  let rows;
  if (raw !== '') {
    const after = Number(raw);
    if (!Number.isInteger(after) || after < 0) return err('after 参数不对');
    const r = await db
      .prepare(`SELECT ${SELECT_COLS} ${SELECT_FROM} WHERE m.status = 'ok' AND m.id > ? ORDER BY m.id ASC LIMIT ?`)
      .bind(after, PAGE)
      .all();
    rows = r.results || [];
  } else {
    const r = await db
      .prepare(`SELECT ${SELECT_COLS} ${SELECT_FROM} WHERE m.status = 'ok' ORDER BY m.id DESC LIMIT ?`)
      .bind(PAGE)
      .all();
    rows = (r.results || []).slice().reverse();
  }

  /* last 走 MAX(id) 而不是「最后一条返回的 id」：一页被 LIMIT 截断时，
     用它当游标会让前端停在半路，下一轮又从头拿一遍。
     hidden 的不计入 —— 否则最后一条被隐去后，轮询会一直卡在那个 id 上空转。 */
  const tail = await db.prepare("SELECT COALESCE(MAX(id), 0) AS n FROM chat_messages WHERE status = 'ok'").first();
  return json({ ok: true, last: Number(tail?.n || 0), messages: shape(rows, me) });
}

/* ---------------- 写 ---------------- */

/* 两个桶的记账分开写：
   user 桶记 last_msg/dup（判重复刷屏），ip 桶不记（多人共用一条 IP，
   拿别人的上一句来判我重复，会莫名其妙拒掉正常发言）。 */
const UPSERT_USER = `INSERT INTO chat_guard (k, day, hits, last_ts, last_msg, dup) VALUES (?, ?, 1, ?, ?, 1)
  ON CONFLICT(k) DO UPDATE SET
    hits = CASE WHEN chat_guard.day = ? THEN chat_guard.hits + 1 ELSE 1 END,
    dup  = CASE WHEN chat_guard.last_msg = ? AND chat_guard.day = ? THEN chat_guard.dup + 1 ELSE 1 END,
    day = ?, last_ts = ?, last_msg = ?`;

const UPSERT_IP = `INSERT INTO chat_guard (k, day, hits, last_ts) VALUES (?, ?, 1, ?)
  ON CONFLICT(k) DO UPDATE SET
    hits = CASE WHEN chat_guard.day = ? THEN chat_guard.hits + 1 ELSE 1 END,
    day = ?, last_ts = ?`;

/**
 * POST /api/chat { body }
 * body 由 api.js 用公共的 readBody 读完再传进来 —— 顶层那道 content-length
 * 闸门挡不住谎报长度的包，按流数一遍的那条路只该有一处实现。
 */
export async function chatSend(env, user, request, body) {
  if (!user) return err('登录后才能发言', 401);

  const c = cleanBody(body && body.body);
  if (!c.ok) return err(c.error);

  const db = env.DB;
  const ip = clientIp(request);
  const nowSec = Math.floor(Date.now() / 1000);
  const kUser = `user:${user.id}`;
  const kIp = `ip:${ip}`;

  const { results } = await db
    .prepare('SELECT k, day, hits, last_ts, last_msg, dup, until_ts, banned FROM chat_guard WHERE k IN (?, ?)')
    .bind(kUser, kIp)
    .all();
  const byKey = new Map((results || []).map((r) => [r.k, r]));

  const v = judgeChat({ user: byKey.get(kUser), ip: byKey.get(kIp) }, nowSec, c.text);
  if (!v.ok) {
    return json({ ok: false, error: v.error }, v.status, {
      'cache-control': 'no-store',
      'retry-after': String(Math.max(1, Math.ceil(v.retry || 1))),
    });
  }

  /* 昵称与头像在这里快照下来。以后改了资料，历史消息保持原样 ——
     聊天记录是「当时谁说的」，不该被后来的改名改写。 */
  const name = String(user.name || user.login || '').slice(0, 40);
  const avatar = String(user.avatar || '').slice(0, 500);
  const at = nowISO();
  const info = await db
    .prepare(
      `INSERT INTO chat_messages (user_id, name, avatar, body, status, ip, created_at)
       VALUES (?, ?, ?, ?, 'ok', ?, ?)`
    )
    .bind(Number(user.id), name, avatar, c.text, ip, at)
    .run();
  const id = Number(info.meta?.last_row_id || 0);

  /* 额度在落库成功后才记：被上面任何一条 400/429 拒掉的请求不占次数
     （和评论同一口径）。记账失败不向上抛 —— 消息已经进去了，
     这时候回 500 会让前端以为没发成，而那一条其实看得见。 */
  const day = dayKey(nowSec);
  try {
    await db.batch([
      db.prepare(UPSERT_USER).bind(kUser, day, nowSec, c.text, day, c.text, day, day, nowSec, c.text),
      db.prepare(UPSERT_IP).bind(kIp, day, nowSec, day, day, nowSec),
    ]);
  } catch (e) {
    console.error('[chat] 额度记账失败', e?.message || e);
  }

  return json({
    ok: true,
    id,
    created_at: at,
    message: { id, name, avatar, body: c.text, created_at: at, is_admin: !!user.is_admin, mine: true },
  });
}

/**
 * POST /api/chat/hide { id, hidden }
 * 隐去而不是删除：行留着，管理员事后能翻回来，也不会让别人的回复突然对不上。
 * hidden 缺省为 true —— 这个接口的存在意义就是「藏起来」。
 */
export async function chatHide(env, user, body) {
  const db = env.DB;
  const id = parseInt(body && body.id, 10);
  if (!Number.isInteger(id) || id <= 0) return err('缺少消息 id');
  const hidden = !(body.hidden === false || body.hidden === 0 || body.hidden === '0');

  const row = await db.prepare('SELECT id, status, body FROM chat_messages WHERE id = ?').bind(id).first();
  if (!row) return err('消息不存在', 404);

  const next = hidden ? 'hidden' : 'ok';
  if (row.status === next) return json({ ok: true, id, status: next, changed: false });

  await db.prepare('UPDATE chat_messages SET status = ? WHERE id = ?').bind(next, id).run();
  await logAudit(
    env,
    user,
    hidden ? 'chat.hide' : 'chat.restore',
    'chat',
    String(id),
    hidden ? `隐去：${String(row.body).slice(0, 40)}` : '恢复显示'
  );
  return json({ ok: true, id, status: next, changed: true });
}

/* ---------------- 清理 ---------------- */

/**
 * 只留最近 keep 条，顺手把 7 天没动过的额度行删掉。
 * 按 id 而不是按时间：id 单调，且不受「有人改过机器时间」影响。
 */
export async function pruneChat(env, keep = KEEP_ROWS) {
  const db = env.DB;
  const cut = await db
    .prepare('SELECT COALESCE(MAX(id), 0) - ? AS cut FROM chat_messages')
    .bind(keep)
    .first();
  const limit = Number(cut?.cut || 0);
  let messages = 0;
  if (limit > 0) {
    const out = await db.prepare('DELETE FROM chat_messages WHERE id <= ?').bind(limit).run();
    messages = Number(out.meta?.changes || 0);
  }
  const before = Math.floor(Date.now() / 1000) - 7 * 86400;
  const g = await db.prepare('DELETE FROM chat_guard WHERE last_ts < ? AND banned = 0 AND until_ts = 0').bind(before).run();
  return { messages, guards: Number(g.meta?.changes || 0) };
}
