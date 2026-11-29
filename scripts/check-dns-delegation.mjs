/* 域名委派体检（P-128）：把「打不开」拆成 到期/暂停 / DNSSEC / 权威 NS 不应答 三种。
 *
 * 为什么要有这个：SERVFAIL 是「权威不应答」和「DNSSEC 验不过」共用的返回码，
 * 而 NXDOMAIN 也可能只是 lame delegation 被解析器翻译出来的。光看浏览器报错，
 * 三种成因长得一模一样（事故当天就是这么误判到「域名到期」上的）。
 *
 * 判定顺序（先排除再定罪，不拿单一症状报警）：
 *   ① RDAP 查不到           → 2 未注册 / 已删
 *   ② RDAP status 含 hold   → 3 注册商暂停（到期/欠费/争议）
 *   ③ 委派 NS 一台都不答 SOA → 1 lame delegation（委派指向死 NS）
 *   ④ 权威答得出来但递归全挂 + delegationSigned=true → 4 DNSSEC 验证失败
 *   ⑤ 其余                   → 5 无法判定（本机 53 被拦 / 上游缓存）
 *   ⑥ 四家公共解析器多数取不到 A → 6 分线路不可达（本机能答、用户拿不到）
 *
 * 为什么要有 ⑥：本机探针只代表**一条线路**。2026-11-29 实测 ns2/ns3 对本机能答
 * SOA 也能答 A，而 Google / 阿里 / 腾讯 / DoH 全 SERVFAIL —— 工具对着一个
 * 国内用户全部打不开的域名报了「委派正常」。权威应答 ≠ 公众能解析。
 *
 * 用法：
 *   node scripts/check-dns-delegation.mjs            # 域名取 wrangler.jsonc 的 SITE_ORIGIN
 *   node scripts/check-dns-delegation.mjs sryze.cc
 *   node scripts/check-dns-delegation.mjs --selftest # 用事故快照验判定逻辑（不联网）
 */
import dns from 'node:dns/promises';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

const ROOT = fileURLToPath(new URL('..', import.meta.url));
const HOLD = ['clienthold', 'serverhold', 'pendingdelete', 'redemptionperiod', 'pendingrestore'];

/* ---------- 判定（纯函数，selftest 直接喂） ---------- */
export function verdict(p) {
  if (!p.rdapOk) return { code: 2, why: 'RDAP 查不到该域名：未注册或已删除' };
  const held = (p.statuses || []).filter((s) => HOLD.includes(String(s).toLowerCase()));
  if (held.length) return { code: 3, why: `注册商/注册局状态为 ${held.join(', ')}：域名被挂起` };

  const probes = p.nsProbes || [];
  const answered = probes.filter((x) => x.soa === true);
  const refused = probes.filter((x) => x.soa === false);
  if (probes.length && answered.length === 0 && refused.length === probes.length) {
    return { code: 1, why: `委派到 ${probes.length} 台 NS，53 端口全部不答 SOA（lame delegation）` };
  }
  const recursiveAllFail = (p.recursive || []).every((r) => r !== 0);
  if (recursiveAllFail && answered.length && p.delegationSigned) {
    return { code: 4, why: '权威能答但递归全 SERVFAIL 且 DNSSEC 已签名：DS/DNSKEY 不匹配或 RRSIG 过期' };
  }
  /* 四家公共解析器能不能真取到 A —— 用户视角。
     放在 ④ 之后、⑤ 之前：DNSSEC 失败时公共解析器也会 SERVFAIL，那是 ④ 的原因；
     而 ⑤「权威能答、递归失败」太宽，会把「分线路不可达」也吞进去（2026-11-29 就是），
     ⑥ 比 ⑤ 具体，所以先判。 */
  const rs = p.resolvers || [];
  const rsOk = rs.filter((r) => r.status === 0 && r.count > 0);
  if (rs.length && rsOk.length / rs.length < 0.75) {
    const dead = rs
      .filter((r) => !(r.status === 0 && r.count > 0))
      .map((r) => `${r.label}=${r.status === 0 ? '空答案' : r.status === 2 ? 'SERVFAIL' : r.status === -1 ? '超时' : r.status}`);
    return {
      code: 6,
      why: `${rs.length} 家公共解析器只有 ${rsOk.length} 家取到 A（${dead.join(' ')}）：分线路不可达，本机探针只代表一条线路`,
    };
  }

  if (recursiveAllFail && answered.length) {
    return { code: 5, why: '权威应答正常、递归失败：不是委派问题，查上游解析器或 53 出口' };
  }
  if (probes.length && answered.length === 0) {
    return { code: 5, why: '本机无法确认 NS 是否应答（UDP 53 可能被拦）' };
  }

  return { code: 0, why: `委派正常（${answered.length}/${probes.length || '?'} 台 NS 应答；${rs.length ? `${rsOk.length}/${rs.length} 家公共解析器取到 A` : '未查公共解析器'}）` };
}

/* ---------- 取数 ---------- */
async function rdap(domain) {
  const r = await fetch(`https://rdap.org/domain/${domain}`, {
    headers: {
      accept: 'application/rdap+json, application/json',
      // 不带 UA 时注册局（Verisign）直接 403 —— 与 measure-bytes 同一个坑：先装成人
      'user-agent': 'Mozilla/5.0 (compatible; check-dns-delegation/1.0)',
    },
    signal: AbortSignal.timeout(15000),
  });
  if (r.status === 404) return { rdapOk: false };
  if (!r.ok) throw new Error(`RDAP HTTP ${r.status}`);
  const j = await r.json();
  const ev = Object.fromEntries((j.events || []).map((e) => [e.eventAction, e.eventDate]));
  return {
    rdapOk: true,
    statuses: j.status || [],
    delegationSigned: !!(j.secureDNS && j.secureDNS.delegationSigned),
    ns: (j.nameservers || []).map((n) => String(n.ldhName || '').toLowerCase().replace(/\.$/, '')).filter(Boolean),
    expiration: ev.expiration,
    changed: ev['last changed'],
    registrar: (j.entities || []).map((e) => (e.vcardArray && e.vcardArray[1] ? e.vcardArray[1].find((v) => v[0] === 'fn')?.[3] : null)).filter(Boolean)[0],
  };
}

/* RDAP 只认「可注册域」（eTLD+1）。直接拿 SITE_ORIGIN 的主机名去查，子域一律 404 ——
   2026-11-29 就是这么对着一个活着的域名报了「未注册或已删除」（P-132）。
   不引 PSL：从主机名起逐级去掉最左标签，谁先答就用谁（最多探 3 级，够覆盖 *.de5.net / *.eu.cc 这类）。 */
async function rdapFor(host) {
  const labels = String(host).replace(/\.$/, '').toLowerCase().split('.').filter(Boolean);
  const lastErr = [];
  for (let i = 0; i <= Math.min(2, labels.length - 2); i++) {
    const d = labels.slice(i).join('.');
    const r = await rdap(d);
    if (r.rdapOk) return { ...r, queried: d };
    lastErr.push(d);
  }
  return { rdapOk: false, queried: labels.join('/'), tried: lastErr };
}

async function doh(name, type) {
  const out = [];
  for (const [label, url] of [
    ['cloudflare', `https://cloudflare-dns.com/dns-query?name=${name}&type=${type}`],
    ['google', `https://dns.google/resolve?name=${name}&type=${type}`],
  ]) {
    try {
      const r = await fetch(url, { headers: { accept: 'application/dns-json' }, signal: AbortSignal.timeout(12000) });
      const j = await r.json();
      out.push({ label, status: j.Status, answer: j.Answer || [] });
    } catch (e) {
      out.push({ label, status: -1, answer: [], err: e.code || e.message });
    }
  }
  return out;
}

/* 四家公共解析器查同一条 A 记录 —— 这是「用户视角」，与上面的本机探针互补。
   alidns / dnspod 的 JSON 结构与 Google 一致（Status + Answer[]），Question
   有的是对象不是数组，这里不碰它。 */
async function publicResolvers(domain) {
  const out = [];
  for (const [label, url] of [
    ['cloudflare', `https://cloudflare-dns.com/dns-query?name=${domain}&type=A`],
    ['google', `https://dns.google/resolve?name=${domain}&type=A`],
    ['alidns', `https://dns.alidns.com/resolve?name=${domain}&type=A`],
    ['dnspod', `https://doh.pub/dns-query?name=${domain}&type=A`],
  ]) {
    try {
      const r = await fetch(url, { headers: { accept: 'application/dns-json' }, signal: AbortSignal.timeout(12000) });
      const j = await r.json();
      const count = (j.Answer || []).filter((x) => x.type === 1).length;
      out.push({ label, status: j.Status, count });
    } catch (e) {
      out.push({ label, status: -1, count: 0, err: e.code || e.message });
    }
  }
  return out;
}

async function soaFrom(nsIp, domain) {
  const r = new dns.Resolver({ timeout: 4000, tries: 1 });
  r.setServers([nsIp]);
  try {
    await r.resolveSoa(domain);
    return true;
  } catch (e) {
    if (['ETIMEOUT', 'ESERVFAIL', 'EREFUSED', 'ENOTFOUND', 'ECONNREFUSED', 'EAI_AGAIN'].includes(e.code)) return false;
    return 'unknown';
  }
}

/* ---------- 自检：用事故当天的快照验判定，不联网 ---------- */
function selftest() {
  const cases = [
    ['lame delegation（事故现场）', {
      rdapOk: true, statuses: ['clientDeleteProhibited', 'clientTransferProhibited'], delegationSigned: false,
      recursive: [2, 2],
      nsProbes: [{ soa: false }, { soa: false }, { soa: false }],
    }, 1],
    ['域名不存在', { rdapOk: false }, 2],
    ['clientHold（欠费/争议）', { rdapOk: true, statuses: ['clientHold'], delegationSigned: false, recursive: [2, 2], nsProbes: [] }, 3],
    ['DNSSEC 验不过', {
      rdapOk: true, statuses: [], delegationSigned: true, recursive: [2, 2],
      nsProbes: [{ soa: true }, { soa: true }],
    }, 4],
    // 未签名却递归全挂：权威是好的，问题在上游/缓存 —— 没有这条，delegationSigned 条件就是摆设
    ['未签名但递归全挂（上游问题）', {
      rdapOk: true, statuses: [], delegationSigned: false, recursive: [2, 2],
      nsProbes: [{ soa: true }, { soa: true }],
    }, 5],
    ['健康', {
      rdapOk: true, statuses: [], delegationSigned: false, recursive: [0, 0],
      nsProbes: [{ soa: true }, { soa: true }],
      resolvers: [
        { label: 'cloudflare', status: 0, count: 2 }, { label: 'google', status: 0, count: 2 },
        { label: 'alidns', status: 0, count: 2 }, { label: 'dnspod', status: 0, count: 2 },
      ],
    }, 0],
    /* 2026-11-29 的真实形态：委派指向的 NS 对本机能答 SOA 也能答 A，
       本机那家递归还回 NOERROR，但 Google / 阿里 / 腾讯全 SERVFAIL。
       没有这一条，工具的结论就是「委派正常」—— 而国内用户全部打不开。 */
    ['分线路不可达（本机能答、公众全挂）', {
      rdapOk: true, statuses: [], delegationSigned: false, recursive: [0, 2],
      nsProbes: [{ soa: true }, { soa: true }, { soa: true }],
      resolvers: [
        { label: 'cloudflare', status: 0, count: 2 }, { label: 'google', status: 2, count: 0 },
        { label: 'alidns', status: 2, count: 0 }, { label: 'dnspod', status: 2, count: 0 },
      ],
    }, 6],
    /* NOERROR 但答案空（NODATA）：status 是 0，可是取不到 A —— 用户照样打不开。
       没有这一条，「只看 status 不看 count」的实现会让它判成健康，而这正是
       「判据只等价于更弱的东西」那种假绿。 */
    ['NOERROR 但空答案（NODATA）', {
      rdapOk: true, statuses: [], delegationSigned: false, recursive: [0, 0],
      nsProbes: [{ soa: true }, { soa: true }],
      resolvers: [
        { label: 'cloudflare', status: 0, count: 0 }, { label: 'google', status: 0, count: 0 },
        { label: 'alidns', status: 0, count: 0 }, { label: 'dnspod', status: 0, count: 0 },
      ],
    }, 6],
    /* 四家里三家能解析（1 家挂）仍算健康：单一解析器故障不该判成域名故障 */
    ['四家里一家挂（不低于 75%）', {
      rdapOk: true, statuses: [], delegationSigned: false, recursive: [0, 2],
      nsProbes: [{ soa: true }, { soa: true }],
      resolvers: [
        { label: 'cloudflare', status: 0, count: 2 }, { label: 'google', status: 0, count: 2 },
        { label: 'alidns', status: 0, count: 2 }, { label: 'dnspod', status: 2, count: 0 },
      ],
    }, 0],
  ];
  let bad = 0;
  for (const [name, probe, want] of cases) {
    const got = verdict(probe).code;
    const ok = got === want;
    if (!ok) bad++;
    console.log(`${ok ? 'pass' : 'FAIL'}  ${name}  → 退出码 ${got}（期望 ${want}）${ok ? '' : '  ' + verdict(probe).why}`);
  }
  console.log(bad ? `\n✗ ${bad}/${cases.length} 条判定错` : `\n✓ ${cases.length}/${cases.length} 条判定通过`);
  process.exit(bad ? 1 : 0);
}

/* ---------- 主流程 ---------- */
const argv = process.argv.slice(2);
if (argv.includes('--selftest')) selftest();

let domain = argv.find((a) => !a.startsWith('-'));
if (!domain) {
  const conf = readFileSync(join(ROOT, 'wrangler.jsonc'), 'utf8');
  const m = conf.match(/"SITE_ORIGIN"\s*:\s*"([^"]+)"/);
  domain = m ? new URL(m[1]).hostname : '';
}
if (!domain) {
  console.error('用法: node scripts/check-dns-delegation.mjs <domain> [--watch[=分钟]] | --selftest');
  process.exit(2);
}

console.log(`\n委派体检 ${domain}\n${'-'.repeat(72)}`);
let info;
try {
  info = await rdapFor(domain);
} catch (e) {
  console.log(`  RDAP 请求失败：${e.message}（网络问题，不是域名问题）`);
  process.exit(5);
}

if (!info.rdapOk) {
  console.log(`  注册局：查不到（已试 ${(info.tried || []).join(' / ')}）`);
  const v = verdict({ rdapOk: false });
  console.log(`\n退出码 ${v.code}  ${v.why}`);
  process.exit(v.code);
}
if (info.queried && info.queried !== domain) console.log(`  RDAP 查询对象      ${info.queried}（${domain} 是它的子域）`);

console.log(`  注册商            ${info.registrar || '-'}`);
console.log(`  到期              ${info.expiration || '-'}`);
console.log(`  注册局最后变更    ${info.changed || '-'}`);
console.log(`  status            ${info.statuses.join(', ') || '-'}`);
console.log(`  DNSSEC 已签名     ${info.delegationSigned ? '是' : '否'}`);
console.log(`  委派 NS           ${info.ns.join(', ') || '-'}`);

/* 改完注册局要等生效，人肉反复跑很笨：--watch 先记基线，注册局 NS 一变就接着跑全量。
   判据是「与基线不同」，不写死任何具体 NS 名字 —— 换域/换服务商都不用改脚本。 */
if (argv.includes('--watch')) {
  const mins = Number((argv.find((a) => a.startsWith('--watch=')) || '').split('=')[1]) || 10;
  const baseline = info.ns.slice().sort().join(',');
  const deadline = Date.now() + mins * 60000;
  console.log(`\n  盯委派：最多 ${mins} 分钟，注册局 NS 一变就继续全量体检（Ctrl-C 退出）`);
  for (;;) {
    await new Promise((r) => setTimeout(r, 15000));
    let ns = [];
    try {
      ns = (await rdapFor(domain)).ns || [];
    } catch { /* 网络抖动不算变化 */ }
    const now = ns.slice().sort().join(',');
    const t = new Date().toLocaleTimeString('zh-CN', { hour12: false });
    if (now && now !== baseline) {
      console.log(`  ${t}  ✓ 委派已变 → ${ns.join(', ')}\n`);
      info.ns = ns;
      break;
    }
    console.log(`  ${t}  未变（${ns.join(', ') || '取不到'}）`);
    if (Date.now() > deadline) {
      console.log(`  ${t}  超时：注册局记录仍是 ${baseline}，改的地方可能不是权威那一层\n`);
      break;
    }
  }
}

const recDoh = await doh(domain, 'SOA');
const rec = recDoh.map((x) => x.status);
console.log(`  递归 SOA 状态     ${recDoh.map((x) => `${x.label}=${x.status}`).join('  ')}（0=NOERROR 2=SERVFAIL 3=NXDOMAIN）`);

const nsProbes = [];
for (const ns of info.ns) {
  const a = (await doh(ns, 'A')).flatMap((x) => x.answer.filter((r) => r.type === 1).map((r) => r.data));
  if (!a.length) {
    console.log(`  探测 ${ns}  → 无 A 记录（委派指向不存在的名字）`);
    nsProbes.push({ ns, soa: false });
    continue;
  }
  const soa = await soaFrom(a[0], domain);
  nsProbes.push({ ns, ip: a[0], soa });
  console.log(`  探测 ${ns}  → ${a[0]}  53 端口 SOA：${soa === true ? '应答' : soa === false ? '不答' : '未知'}`);
}

const resolvers = await publicResolvers(domain);
const rsHave = resolvers.filter((r) => r.status === 0 && r.count > 0).length;
console.log(`  公共解析器 A      ${rsHave}/${resolvers.length} 家有 A　${resolvers.map((r) => `${r.label}=${r.status === 0 ? `${r.count} 条` : r.status === 2 ? 'SERVFAIL' : r.status === -1 ? '超时' : r.status}`).join('  ')}`);

const v = verdict({ rdapOk: true, statuses: info.statuses, delegationSigned: info.delegationSigned, recursive: rec, nsProbes, resolvers });
if (v.code === 1) {
  // 事故当天最误导的一幕：浏览器能打开、curl 也能打开，因为某些解析器还压着改委派前的缓存。
  const alive = recDoh.filter((x) => x.status === 0).map((x) => x.label);
  if (alive.length) {
    console.log(`  ⚠️ ${alive.join('/')} 仍返回 NOERROR —— 那是缓存里的旧答案，不是委派修好了。`);
    console.log('     委派 NS 的 TTL 是 172800（48h），缓存陆续过期后会再次全断；别把「现在能打开」当验收。');
  }
}
console.log(`\n退出码 ${v.code}  ${v.why}`);
process.exit(v.code);
