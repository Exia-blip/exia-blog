// 聊天室接口层的判定与边界。纯函数 + 假 D1 真跑 handleApi，两种都测。
// 用法：node scripts/test-chat.mjs
//
// 重点不在「能发出一条消息」，在这几件容易写错的事：
//   ① 长度按码点数：'👍'.length 是 2，用 .length 限 500 会让 emoji 多的人
//      平白少一半额度；
//   ② ip 桶只做日上限，不查间隔、不判重复 —— 一条 NAT 后面的人互不认识，
//      拿别人的上一句来判我重复，会莫名其妙拒掉正常发言；
//   ③ 额度在落库成功后才记：被 400/429 拒掉的请求不占次数（和评论同口径）；
//   ④ 昵称头像入库即快照，is_admin 却是 join 现取 —— 管理员身份可收回，
//      历史消息不该永久顶着管理员标。
import assert from 'node:assert/strict';
import { handleApi } from '../src/api.js';
import { signToken } from '../src/utils.js';
import {
  cleanBody,
  judgeChat,
  MAX_LEN,
  GAP_SEC,
  DAY_MAX,
  IP_DAY_MAX,
  DUP_MAX,
  PAGE,
} from '../src/chat.js';
import { dayKey } from '../src/antispam.js';

const SECRET = 'test-key';
const at = (iso) => Math.floor(Date.parse(iso) / 1000);
const NOW_ISO = '2026-11-09T10:00:00Z'; // 北京 18:00
const now = at(NOW_ISO);
const today = dayKey(now);

const uRec = (o = {}) => ({ k: 'user:7', day: today, hits: 1, last_ts: now - 60, last_msg: '上一条', dup: 1, until_ts: 0, banned: 0, ...o });
const iRec = (o = {}) => ({ k: 'ip:1.2.3.4', day: today, hits: 1, last_ts: now - 60, last_msg: '', dup: 1, until_ts: 0, banned: 0, ...o });

/* ---------- 假 D1：只认本端点会发出的那几条 SQL ---------- */
const fakeDb = (rows = {}) => {
  const calls = [];
  const db = {
    calls,
    prepare(sql) {
      const st = {
        sql,
        args: [],
        bind(...a) {
          st.args = a;
          return st;
        },
        async first() {
          calls.push({ kind: 'first', sql: st.sql, args: st.args });
          if (/FROM users WHERE id/.test(sql)) {
            return rows.user === undefined
              ? { id: 7, login: 'boss', name: '老板', avatar: 'https://x/a.png', email: '', is_admin: 1 }
              : rows.user;
          }
          if (/FROM chat_messages WHERE id/.test(sql)) return (rows.byId || {})[st.args[0]] ?? null;
          if (/MAX\(id\)/.test(sql)) return { n: rows.maxId ?? 0 };
          return null;
        },
        async all() {
          calls.push({ kind: 'all', sql: st.sql, args: st.args });
          if (/FROM chat_guard/.test(sql)) return { results: rows.guard || [] };
          if (/FROM chat_messages/.test(sql)) return { results: rows.list || [] };
          return { results: [] };
        },
        async run() {
          calls.push({ kind: 'run', sql: st.sql, args: st.args });
          if (/INSERT INTO chat_messages/.test(sql)) return { meta: { changes: 1, last_row_id: rows.newId ?? 101 } };
          return { meta: { changes: 1 } };
        },
      };
      return st;
    },
    async batch(list) {
      for (const s of list) calls.push({ kind: 'batch', sql: s.sql, args: s.args });
      return list.map(() => ({ meta: { changes: 1 } }));
    },
  };
  return db;
};

const call = async (method, path, { body, db, user = true, ip = '1.2.3.4', query = '' } = {}) => {
  const env = { DB: db || fakeDb(), SESSION_SECRET: SECRET };
  const headers = { 'cf-connecting-ip': ip };
  if (body !== undefined) headers['content-type'] = 'application/json';
  if (user) headers.cookie = `sid=${encodeURIComponent(await signToken(SECRET, { uid: 7 }, 120))}`;
  const url = `https://exia.de5.net/api/chat${path}${query}`;
  const req = new Request(url, {
    method,
    headers,
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { res: await handleApi(env, req, new URL(url), {}), db: env.DB };
};

const cases = [];
const t = (name, fn) => cases.push([name, fn]);

/* ================= 内容清洗 ================= */

t('C-01 空串、纯空白都不要', () => {
  for (const v of ['', '   ', '\n\n\t ']) {
    assert.equal(cleanBody(v).ok, false, JSON.stringify(v));
  }
});

t('C-02 非字符串当成格式不对，不抛异常', () => {
  for (const v of [undefined, null, 1, {}, ['x']]) {
    const r = cleanBody(v);
    assert.equal(r.ok, false, JSON.stringify(v));
    assert.match(r.error, /格式/);
  }
});

t('C-03 CRLF 归一成 LF，首尾空白裁掉', () => {
  const r = cleanBody('  第一行\r\n第二行\r第三行  ');
  assert.equal(r.ok, true);
  assert.equal(r.text, '第一行\n第二行\n第三行');
});

t('C-04 控制字符拒收，但制表符和换行放行', () => {
  assert.equal(cleanBody('坏\u0007东西').ok, false);
  assert.equal(cleanBody('坏\u0000东西').ok, false);
  assert.equal(cleanBody('坏\u007f东西').ok, false);
  assert.equal(cleanBody('甲\t乙\n丙').ok, true);
});

t('C-05 长度上限按码点数：300 个 emoji 过得去', () => {
  const s = '👍'.repeat(300); // .length === 600，码点 300
  assert.equal(s.length, 600, '这条断言本身的前提变了，下面就没意义了');
  assert.equal(cleanBody(s).ok, true, '用 .length 判会在这里误杀');
});

t('C-06 刚好 500 码点放行，501 拒', () => {
  assert.equal(cleanBody('字'.repeat(MAX_LEN)).ok, true);
  const r = cleanBody('字'.repeat(MAX_LEN + 1));
  assert.equal(r.ok, false);
  assert.match(r.error, new RegExp(String(MAX_LEN)));
});

/* ================= 判定顺序与额度 ================= */

t('J-01 没有任何记录就放行', () => {
  assert.equal(judgeChat({}, now, '你好').ok, true);
});

t('J-02 禁言（until_ts 未来）→ 403，retry 是剩余秒数', () => {
  const v = judgeChat({ user: uRec({ until_ts: now + 120 }) }, now, '你好');
  assert.equal(v.ok, false);
  assert.equal(v.status, 403);
  assert.equal(v.retry, 120);
});

t('J-03 禁言到期就放行', () => {
  assert.equal(judgeChat({ user: uRec({ until_ts: now - 1 }) }, now, '你好').ok, true);
});

t('J-04 banned=1 直接 403，不看额度', () => {
  const v = judgeChat({ user: uRec({ banned: 1 }) }, now, '你好');
  assert.equal(v.status, 403);
});

t('J-05 日额度打满 → 429，retry 指向本地零点', () => {
  const v = judgeChat({ user: uRec({ hits: DAY_MAX, last_ts: now - 999 }) }, now, '你好');
  assert.equal(v.status, 429);
  assert.match(v.error, new RegExp(String(DAY_MAX)));
  assert.ok(v.retry > 0 && v.retry <= 86400);
});

t('J-06 跨天后额度归零：昨天打满不影响今天', () => {
  const rec = uRec({ day: dayKey(now - 86400), hits: DAY_MAX, last_ts: now - 999 });
  assert.equal(judgeChat({ user: rec }, now, '你好').ok, true);
});

t('J-07 间隔不足 → 429，retry 是差额', () => {
  const v = judgeChat({ user: uRec({ last_ts: now - (GAP_SEC - 1) }) }, now, '你好');
  assert.equal(v.status, 429);
  assert.equal(v.retry, 1);
});

t('J-08 刚好满间隔放行', () => {
  assert.equal(judgeChat({ user: uRec({ last_ts: now - GAP_SEC }) }, now, '你好').ok, true);
});

t('J-09 库里时间在未来（改过机器时间）不把人永久锁死', () => {
  assert.equal(judgeChat({ user: uRec({ last_ts: now + 600 }) }, now, '你好').ok, true);
});

t('J-10 ip 桶不查间隔：同一条 NAT 后面别人刚发过，我照样能发', () => {
  const recs = { user: uRec({ last_ts: now - 600 }), ip: iRec({ last_ts: now - 1 }) };
  assert.equal(judgeChat(recs, now, '你好').ok, true);
});

t('J-11 ip 日上限按 3 个账号打满算', () => {
  assert.equal(judgeChat({ ip: iRec({ hits: DAY_MAX }) }, now, '你好').ok, true, '一个 IP 一家三口，不能按单人额度卡');
  const v = judgeChat({ ip: iRec({ hits: IP_DAY_MAX }) }, now, '你好');
  assert.equal(v.status, 429);
});

t('J-12 ip 上的 last_msg 不参与重复判定', () => {
  const recs = { user: uRec({ last_msg: '不一样' }), ip: iRec({ last_msg: '别人说过的话', dup: 9 }) };
  assert.equal(judgeChat(recs, now, '别人说过的话').ok, true);
});

t('J-13 连着第 3 条一模一样才拒（第 2 条是手滑，不是刷屏）', () => {
  assert.equal(judgeChat({ user: uRec({ last_msg: '好', dup: 1 }) }, now, '好').ok, true, '第 2 条应该放行');
  const v = judgeChat({ user: uRec({ last_msg: '好', dup: DUP_MAX }) }, now, '好');
  assert.equal(v.ok, false);
  assert.match(v.error, /刚发过/);
});

t('J-14 重复判定跨天不算：昨天同样的一句不影响今天', () => {
  const rec = uRec({ day: dayKey(now - 86400), last_msg: '好', dup: 9, last_ts: now - 999 });
  assert.equal(judgeChat({ user: rec }, now, '好').ok, true);
});

/* ================= 真跑 handleApi ================= */

t('A-01 未登录发言 → 401，且一条都没写', async () => {
  const { res, db } = await call('POST', '', { body: { body: '你好' }, user: false });
  assert.equal(res.status, 401);
  assert.ok(!db.calls.some((c) => /INSERT INTO chat_messages/.test(c.sql)), '未登录也入库了');
});

t('A-02 未登录也能看历史（读是公开的）', async () => {
  const { res } = await call('GET', '', { user: false, db: fakeDb({ list: [] }) });
  assert.equal(res.status, 200);
  assert.equal((await res.json()).ok, true);
});

t('A-03 after 参数非法就 400，不拿它去查库', async () => {
  for (const bad of ['abc', '-1', '1.5']) {
    const { res, db } = await call('GET', '', { query: `?after=${encodeURIComponent(bad)}`, db: fakeDb({ list: [] }) });
    assert.equal(res.status, 400, `after=${bad} 应该被拒`);
    assert.ok(!db.calls.some((c) => /FROM chat_messages/.test(c.sql)), `after=${bad} 仍然查了库`);
  }
});

// [P-142] 空游标不能变成 0：Number('') === 0，游标会静默退化成「从最老一条开始」
t('A-03b 空的 after 当「没给」，退回最近一页而不是 400', async () => {
  const { res, db } = await call('GET', '', { query: '?after=', db: fakeDb({ list: [], maxId: 0 }) });
  assert.equal(res.status, 200, '前端拼 ?after=${last} 时空串很常见，不该变成报错');
  const q = db.calls.find((c) => /FROM chat_messages m/.test(c.sql));
  assert.match(q.sql, /ORDER BY m.id DESC/, '空 after 应该走「最近一页」那条');
});

t('A-04 首次打开：取最近一页，且按时间升序吐出来', async () => {
  const rows = [
    { id: 9, user_id: 7, name: 'B', avatar: '', body: '后', created_at: 'x', is_admin: 0 },
    { id: 8, user_id: 1, name: 'A', avatar: '', body: '前', created_at: 'w', is_admin: 1 },
  ];
  const { res } = await call('GET', '', { db: fakeDb({ list: rows, maxId: 9 }) });
  const j = await res.json();
  assert.deepEqual(j.messages.map((m) => m.id), [8, 9], '库里 DESC 取的，吐出去必须翻回 ASC');
  assert.equal(j.last, 9);
  assert.equal(j.messages[0].is_admin, true);
  assert.equal(j.messages[1].mine, true, '自己发的要标 mine');
  assert.equal(j.messages[0].mine, false);
});

t('A-05 列表里不吐 ip（只吐给人看的字段）', async () => {
  const rows = [{ id: 1, user_id: 7, name: 'A', avatar: '', body: 'x', created_at: 't', is_admin: 0, ip: '9.9.9.9' }];
  const { res } = await call('GET', '', { db: fakeDb({ list: rows, maxId: 1 }) });
  const j = await res.json();
  assert.equal('ip' in j.messages[0], false);
  assert.deepEqual(Object.keys(j.messages[0]).sort(), ['avatar', 'body', 'created_at', 'id', 'is_admin', 'mine', 'name']);
});

t('A-06 正常发一条：昵称头像按发消息那一刻快照', async () => {
  const { res, db } = await call('POST', '', { body: { body: '  你好  ' }, db: fakeDb({ newId: 321 }) });
  assert.equal(res.status, 200);
  const j = await res.json();
  assert.equal(j.id, 321);
  assert.equal(j.message.body, '你好', '入库/回显都该是裁好的');
  const ins = db.calls.find((c) => /INSERT INTO chat_messages/.test(c.sql));
  assert.ok(ins, '没有 INSERT');
  assert.deepEqual(ins.args.slice(0, 4), [7, '老板', 'https://x/a.png', '你好']);
  assert.equal(ins.args[4], '1.2.3.4', 'ip 要落库（事后排查用）');
});

t('A-07 额度在落库之后才记（顺序断言，不靠读注释）', async () => {
  const { db } = await call('POST', '', { body: { body: '你好' } });
  const iMsg = db.calls.findIndex((c) => /INSERT INTO chat_messages/.test(c.sql));
  const iGuard = db.calls.findIndex((c) => /INSERT INTO chat_guard/.test(c.sql));
  assert.ok(iMsg >= 0 && iGuard >= 0, '两条写入都要发生');
  assert.ok(iMsg < iGuard, '先记账后落库 —— 被拒的请求会白占额度');
});

t('A-08 命中日额度 → 429 + retry-after，且一个字都没落库、也没记账', async () => {
  /* [P-143] 这里的额度行必须按**真实当下**造：走 handleApi 就绕不过 chatSend 里的
     Date.now()，用固定的 NOW_ISO 会落在别的日期上，额度被当成昨天的而清零 ——
     断言会「因为测试自己过期」变绿。 */
  const nowReal = Math.floor(Date.now() / 1000);
  const db = fakeDb({ guard: [uRec({ day: dayKey(nowReal), hits: DAY_MAX, last_ts: nowReal - 999 })] });
  const { res } = await call('POST', '', { body: { body: '你好' }, db });
  assert.equal(res.status, 429);
  assert.ok(Number(res.headers.get('retry-after')) > 0);
  assert.equal(res.headers.get('cache-control'), 'no-store');
  assert.ok(!db.calls.some((c) => /INSERT INTO chat_messages/.test(c.sql)), '被拒了还入库');
  assert.ok(!db.calls.some((c) => /INSERT INTO chat_guard/.test(c.sql)), '被拒了还占额度');
});

t('A-09 超长 / 控制字符 → 400，同样不落库', async () => {
  for (const bad of ['字'.repeat(MAX_LEN + 1), '坏\u0007东西']) {
    const db = fakeDb();
    const { res } = await call('POST', '', { body: { body: bad }, db });
    assert.equal(res.status, 400);
    assert.ok(!db.calls.some((c) => /INSERT INTO chat_messages/.test(c.sql)));
  }
});

t('A-10 额度表是 chat_guard，绝不碰评论那桶', async () => {
  const { db } = await call('POST', '', { body: { body: '你好' } });
  assert.ok(!db.calls.some((c) => /comment_guard/.test(c.sql)), '聊天把评论额度吃了');
});

t('A-11 一页最多 PAGE 条，不把整个库拉出来', async () => {
  const { res: _, db } = await call('GET', '');
  const q = db.calls.find((c) => /FROM chat_messages m/.test(c.sql));
  assert.ok(q, '没查列表');
  assert.equal(q.args[q.args.length - 1], PAGE);
});

/* ================= 管理员隐去 ================= */

t('H-01 非管理员不能隐去', async () => {
  const db = fakeDb({ user: { id: 7, login: 'guest', name: 'g', avatar: '', is_admin: 0 } });
  const { res } = await call('POST', '/hide', { body: { id: 5 }, db });
  assert.equal(res.status, 403);
  assert.ok(!db.calls.some((c) => /UPDATE chat_messages/.test(c.sql)), '非管理员也改了状态');
});

t('H-02 管理员隐去：行留着，状态改 hidden，记一条审计', async () => {
  const db = fakeDb({ byId: { 5: { id: 5, status: 'ok', body: '刷屏内容' } } });
  const { res } = await call('POST', '/hide', { body: { id: 5 }, db });
  assert.equal(res.status, 200);
  const j = await res.json();
  assert.equal(j.status, 'hidden');
  assert.equal(j.changed, true);
  const upd = db.calls.find((c) => /UPDATE chat_messages SET status/.test(c.sql));
  assert.deepEqual(upd.args, ['hidden', 5]);
  assert.ok(db.calls.some((c) => /INSERT INTO audit_log/.test(c.sql)), '隐去要留审计');
  assert.ok(!db.calls.some((c) => /DELETE FROM chat_messages/.test(c.sql)), '隐去不是删除');
});

t('H-03 恢复：hidden:false 回到 ok', async () => {
  const db = fakeDb({ byId: { 5: { id: 5, status: 'hidden', body: 'x' } } });
  const { res } = await call('POST', '/hide', { body: { id: 5, hidden: false }, db });
  assert.equal((await res.json()).status, 'ok');
});

t('H-04 已经是要的状态就不写库（重复点不该产生写入）', async () => {
  const db = fakeDb({ byId: { 5: { id: 5, status: 'hidden', body: 'x' } } });
  const { res } = await call('POST', '/hide', { body: { id: 5 }, db });
  const j = await res.json();
  assert.equal(j.changed, false);
  assert.ok(!db.calls.some((c) => /UPDATE chat_messages/.test(c.sql)));
});

t('H-05 消息不存在 → 404，不是静默成功', async () => {
  const { res } = await call('POST', '/hide', { body: { id: 999 } });
  assert.equal(res.status, 404);
});

t('H-06 缺 id / id 非法 → 400', async () => {
  for (const bad of [{}, { id: 'abc' }, { id: 0 }, { id: -3 }]) {
    const { res } = await call('POST', '/hide', { body: bad });
    assert.equal(res.status, 400, JSON.stringify(bad));
  }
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
