// 友链探测的 SSRF 闸门：内网/回环/元数据地址绝不能被 Worker 主动请求。
// probe 的逐跳跟随无法在纯 node 里跑（依赖 fetch 3xx 与 Workers 运行时），
// 但闸门本体 isBlockedHost 是纯函数，穷举常见绕过写法即可。
// 用法：node scripts/test-cron.mjs
import assert from 'node:assert/strict';
import { isBlockedHost, friendProbeResult, checkFriends } from '../src/cron.js';

let pass = 0;
const fails = [];
const t = async (name, fn) => {
  try {
    await fn();
    pass++;
    console.log(`  ok  ${name}`);
  } catch (e) {
    fails.push(name);
    console.log(`  FAIL ${name} — ${e.message}`);
  }
};

await t('公网域名放行', () => {
  for (const h of ['example.com', 'github.com', 'cloudflare.com', 'npmjs.org']) {
    assert.equal(isBlockedHost(h), false, h);
  }
});

await t('回环地址全段拦截', () => {
  for (const h of ['localhost', 'foo.localhost', '127.0.0.1', '127.255.255.255', '::1', '[::1]', '::']) {
    assert.equal(isBlockedHost(h), true, h);
  }
});

await t('私有网段拦截', () => {
  for (const h of ['10.0.0.1', '10.255.255.255', '172.16.0.1', '172.31.255.254', '192.168.1.1', '100.64.0.1', '0.0.0.0']) {
    assert.equal(isBlockedHost(h), true, h);
  }
});

await t('172.16/12 边界：段外不误杀', () => {
  assert.equal(isBlockedHost('172.15.255.255'), false);
  assert.equal(isBlockedHost('172.32.0.1'), false);
});

await t('169.254 元数据地址与 IPv4-mapped IPv6 拦截', () => {
  for (const h of ['169.254.169.254', '169.254.1.1', '::ffff:127.0.0.1', '::ffff:169.254.169.254']) {
    assert.equal(isBlockedHost(h), true, h);
  }
});

await t('IPv6 本地段拦截（fc00::/7、fe80::/10）', () => {
  for (const h of ['fc00::1', 'fd00::1', 'fe80::1', 'febf::1', '[fd12::abcd]']) {
    assert.equal(isBlockedHost(h), true, h);
  }
});

await t('本地后缀域名拦截', () => {
  for (const h of ['printer.local', 'host.internal', 'svc.local.']) {
    assert.equal(isBlockedHost(h), true, h);
  }
});

await t('大小写与空白归一化后仍拦截', () => {
  assert.equal(isBlockedHost('  LOCALHOST  '), true);
  assert.equal(isBlockedHost('[FD00::1]'), true);
});

await t('主站正常但头像 404 时标 warn 并带头像状态码', () => {
  const r = friendProbeResult({ status: 1, code: 200 }, { status: 2, code: 404 });
  assert.equal(r.status, 2);
  assert.equal(r.code, 404);
  assert.equal(r.avatarBad, true);
});

await t('主站和头像都正常时保持健康', () => {
  const r = friendProbeResult({ status: 1, code: 200 }, { status: 1, code: 0, note: 'self' });
  assert.equal(r.status, 1);
  assert.equal(r.avatarBad, false);
});

await t('主站已挂时不被头像结果盖掉', () => {
  const r = friendProbeResult({ status: 2, code: 530 }, { status: 2, code: 404 });
  assert.equal(r.status, 2);
  assert.equal(r.code, 530);
  assert.equal(r.avatarBad, false);
});

await t('friendProbeResult 把所选那一方的 ms 一起带出来', () => {
  assert.equal(friendProbeResult({ status: 1, code: 200, ms: 33 }, null).ms, 33);
  const bad = friendProbeResult({ status: 1, code: 200, ms: 33 }, { status: 2, code: 404, ms: 12 });
  assert.equal(bad.ms, 12);
  const down = friendProbeResult({ status: 0, code: 0, ms: 8001, note: 'TimeoutError' }, { status: 2, code: 404, ms: 12 });
  assert.equal(down.ms, 8001);
});

/* 2026-12-30：friendProbeResult 漏返回 ms → checkFriends 把 undefined 绑进 latency_ms，
   D1 抛 D1_TYPE_ERROR，每 20 分钟一轮的友链巡检整轮崩在 batch 写入、checked_at 停在三天前。
   用假 D1 + 假 fetch 真跑一遍 checkFriends：bind 里出现 undefined 就按 D1 的方式拒掉。 */
await t('checkFriends 写回 D1 的五个绑定值全部有定义，checked_at 是这一刻', async () => {
  const rows = [
    { id: 1, url: 'https://alpha.example.com', avatar: '', status: 1 },
    { id: 2, url: 'https://beta.example.com', avatar: 'https://beta.example.com/a.png', status: 1 },
  ];
  const updates = [];
  const rejectUndefined = (args) => {
    if (args.some((v) => v === undefined)) {
      throw new Error("D1_TYPE_ERROR: Type 'undefined' not supported for value 'undefined'");
    }
  };
  const env = {
    DB: {
      prepare(sql) {
        return {
          bind(...args) {
            return {
              all: async () => {
                rejectUndefined(args);
                return { results: rows };
              },
              run: async () => {
                rejectUndefined(args);
                if (/^UPDATE friends SET status/.test(sql)) updates.push(args);
                return {};
              },
            };
          },
        };
      },
      async batch(stmts) {
        return Promise.all(stmts.map((s) => s.run()));
      },
    },
  };
  const realFetch = globalThis.fetch;
  globalThis.fetch = async () => ({ status: 200, headers: { get: () => null }, body: null });
  try {
    const before = Date.now();
    const r = await checkFriends(env);
    assert.equal(r.checked, 2);
    assert.equal(updates.length, 2, '两条友链都要写回');
    for (const a of updates) {
      assert.equal(a.length, 5, 'UPDATE 绑定 5 个占位符');
      assert.ok(a.every((v) => v !== undefined && v !== null), `bind 里不能有 undefined/null：${JSON.stringify(a)}`);
      assert.equal(a[0], 1);
      assert.equal(a[1], 200);
      assert.equal(typeof a[2], 'number', 'latency_ms 必须是数字');
      assert.ok(a[2] >= 0);
      assert.match(a[3], /^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/);
      const ts = Date.parse(a[3].replace(' ', 'T') + 'Z');
      assert.ok(Math.abs(ts - before) < 60000, `checked_at 不是当下：${a[3]}`);
    }
  } finally {
    globalThis.fetch = realFetch;
  }
});

console.log(`\n${pass} passed, ${fails.length} failed`);
if (fails.length) process.exit(1);
