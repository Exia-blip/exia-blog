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
  if (recursiveAllFail && answered.length) {
    return { code: 5, why: '权威应答正常、递归失败：不是委派问题，查上游解析器或 53 出口' };
  }
  if (probes.length && answered.length === 0) {
    return { code: 5, why: '本机无法确认 NS 是否应答（UDP 53 可能被拦）' };
  }
  return { code: 0, why: `委派正常（${answered.length}/${probes.length || '?'} 台 NS 应答，递归 NOERROR）` };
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
  console.error('用法: node scripts/check-dns-delegation.mjs <domain> | --selftest');
  process.exit(2);
}

console.log(`\n委派体检 ${domain}\n${'-'.repeat(72)}`);
let info;
try {
  info = await rdap(domain);
} catch (e) {
  console.log(`  RDAP 请求失败：${e.message}（网络问题，不是域名问题）`);
  process.exit(5);
}

if (!info.rdapOk) {
  console.log('  注册局：查不到（404）');
  const v = verdict({ rdapOk: false });
  console.log(`\n退出码 ${v.code}  ${v.why}`);
  process.exit(v.code);
}

console.log(`  注册商            ${info.registrar || '-'}`);
console.log(`  到期              ${info.expiration || '-'}`);
console.log(`  注册局最后变更    ${info.changed || '-'}`);
console.log(`  status            ${info.statuses.join(', ') || '-'}`);
console.log(`  DNSSEC 已签名     ${info.delegationSigned ? '是' : '否'}`);
console.log(`  委派 NS           ${info.ns.join(', ') || '-'}`);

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

const v = verdict({ rdapOk: true, statuses: info.statuses, delegationSigned: info.delegationSigned, recursive: rec, nsProbes });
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
