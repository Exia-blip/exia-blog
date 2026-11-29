/* 量一个 URL 的「字节 / 字符」三列，专治「两个数对不上」。
 *
 * 为什么要有这个：curl -w '%{size_download}' 报的是**字节**（且默认不协商压缩），
 * 而 `(await r.text()).length` 报的是 **UTF-16 码元数**——中文在 UTF-8 里 3 字节、
 * 在 JS 字符串里 1 个字符，同一份首页两边能差 6000+。两个数不在一个量纲上，
 * 拿来互相比对只会得出「少了 6KB」这种假结论。
 *
 * 用法：node scripts/measure-bytes.mjs <url> [--cookie=...]
 * 输出：identity / gzip-br 两轮，每轮给 原始字节、解压后字节、JS 字符数、内容 sha256。
 * 比对两个出口是不是同一份内容，看 sha256，不看字节数。
 */
import http from 'node:http';
import https from 'node:https';
import zlib from 'node:zlib';
import crypto from 'node:crypto';

const SELFTEST = process.argv.includes('--selftest');
const url = process.argv[2];
if (!SELFTEST && (!url || !/^https?:\/\//.test(url))) {
  console.error('用法: node scripts/measure-bytes.mjs https://example.com/ | --selftest');
  process.exit(2);
}
const cookie = (process.argv.find((a) => a.startsWith('--cookie=')) || '').slice(9);

function fetchRaw(target, acceptEncoding) {
  return new Promise((resolve, reject) => {
    const u = new URL(target);
    const mod = u.protocol === 'http:' ? http : https;
    const req = mod.request(
      u,
      {
        method: 'GET',
        headers: {
          'user-agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) measure-bytes/1.0',
          // 必须装成浏览器：Cloudflare 只对 Accept 含 text/html 的请求注入 Web Analytics
          // beacon（static.cloudflareinsights.com/beacon.min.js，约 408B）。不带这个头，
          // 同一个 URL 会量到两个数，而且差的正好是这段注入（P-085 那类「两域只差一行」的升级版）。
          accept: 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'accept-encoding': acceptEncoding,
          'cache-control': 'no-cache',
          ...(cookie ? { cookie } : {}),
        },
        timeout: 25000,
      },
      (res) => {
        const chunks = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () =>
          resolve({
            status: res.statusCode,
            headers: res.headers,
            raw: Buffer.concat(chunks),
          }),
        );
      },
    );
    req.on('timeout', () => req.destroy(new Error('timeout 25s')));
    req.on('error', reject);
    req.end();
  });
}

function decode(raw, encoding) {
  const enc = String(encoding || '').toLowerCase();
  try {
    if (enc.includes('br')) return zlib.brotliDecompressSync(raw);
    if (enc.includes('gzip')) return zlib.gunzipSync(raw);
    if (enc.includes('deflate')) return zlib.inflateSync(raw);
  } catch (e) {
    return Buffer.concat([raw, Buffer.from(`\n[decode failed: ${e.code || e.message}]`)]);
  }
  return raw;
}

function sha(buf) {
  return crypto.createHash('sha256').update(buf).digest('hex').slice(0, 16);
}

/* 归一 sha：把「每请求必变」的东西抹平，剩下的才是内容本身。
 *   ① CSP nonce —— 每请求 32 位随机，原始 sha 两次必然不同（拿它当判据会假红）
 *   ② 静态资源 ?v=<asset version> —— 每次部署都变
 *   ③ 绝对域名 —— 换主域时 canonical / og:url / sitemap 全体跟着变
 * 抹平这三样之后，跨出口、跨部署、跨时间点比 sha 才有意义。 */
function normSha(text) {
  const norm = text
    .replace(/nonce-[0-9a-f]{32}/g, 'nonce-X')
    .replace(/([?&]v=)[a-z0-9]+/g, '$1X')
    .replace(/\bhttps?:\/\/[a-z0-9.-]+\.(?:cc|net|dev|com)\b/gi, 'ORIGIN');
  return sha(Buffer.from(norm, 'utf8'));
}

const rounds = [
  ['identity（等于 curl 默认，不协商压缩）', 'identity'],
  ['gzip, br（等于浏览器 / fetch）', 'gzip, br'],
];

/* 自检（P-129）：三个变量各自独立可验，不联网。
 *   ① 字节 - 字符 === 2 × 汉字数（量纲关系是恒等式，不是经验值）
 *   ② 归一 sha 对「只差 nonce / 只差 ?v= / 只差域名」必须相等，对真内容差异必须不等
 *   ③ beacon 正则只认 static.cloudflareinsights.com，普通脚本不命中 */
if (SELFTEST) {
  const BEACON = /<script[^>]*static\.cloudflareinsights\.com[^>]*>/;
  let bad = 0;
  const t = (name, ok, extra = '') => {
    if (!ok) bad++;
    console.log(`${ok ? 'pass' : 'FAIL'}  ${name}${ok ? '' : '  ' + extra}`);
  };

  const zh = '字节和字符不是一个量纲';
  const diff = Buffer.byteLength(zh, 'utf8') - zh.length;
  t('中文串：字节-字符 === 2×汉字数', diff === 2 * zh.length && zh.length === 11, `diff=${diff} len=${zh.length}`);

  const a = '<meta nonce-0123456789abcdef0123456789abcdef><link href="/style.css?v=aa11bb">https://miu.sryze.cc/p/x';
  const b = '<meta nonce-fedcba9876543210fedcba9876543210><link href="/style.css?v=zz99yy">https://exia.de5.net/p/x';
  t('归一 sha：nonce/?v=/域名三样抹平后相等', normSha(a) === normSha(b), `${normSha(a)} vs ${normSha(b)}`);
  t('归一 sha：真内容差异仍不等', normSha(a) !== normSha(a.replace('/p/x', '/p/y')));

  t('beacon 正则命中边缘注入', BEACON.test('<script src="https://static.cloudflareinsights.com/beacon.min.js" integrity="sha512-x"></script>'));
  t('beacon 正则不误伤本站脚本', !BEACON.test('<script src="/app.js?v=1"></script>'));

  console.log(bad ? `\n✗ ${bad} 条自检失败` : '\n✓ 自检通过');
  process.exit(bad ? 1 : 0);
}

console.log(`\n${url}\n${'-'.repeat(72)}`);
let identitySha = null;

for (const [label, ae] of rounds) {
  let r;
  try {
    r = await fetchRaw(url, ae);
  } catch (e) {
    console.log(`\n[${label}]\n  FAILED  ${e.code || e.message}`);
    continue;
  }
  const plain = decode(r.raw, r.headers['content-encoding']);
  const text = plain.toString('utf8');
  const chars = text.length;
  const h = r.headers;

  console.log(`\n[${label}]`);
  console.log(`  HTTP               ${r.status}${h.location ? ' -> ' + h.location : ''}`);
  console.log(`  传输字节 raw       ${r.raw.length.toLocaleString()}   ← curl size_download 报的就是这个`);
  console.log(`  解压后字节 utf8    ${plain.length.toLocaleString()}`);
  console.log(`  JS 字符数 .length  ${chars.toLocaleString()}   ← (await r.text()).length 报的是这个`);
  console.log(`  差（字节-字符）    ${(plain.length - chars).toLocaleString()}   ≈ 2×中文字符数`);
  console.log(`  content-encoding   ${h['content-encoding'] || '(none)'}`);
  console.log(`  content-length     ${h['content-length'] || '(none)'}`);
  console.log(`  cf-cache-status    ${h['cf-cache-status'] || '-'}`);
  const beacon = text.match(/<script[^>]*static\.cloudflareinsights\.com[^>]*>/);
  console.log(`  CF beacon 注入     ${beacon ? `有（${beacon[0].length}B，边缘加的，不属本站产物）` : '无'}`);
  console.log(`  etag               ${h.etag || '-'}`);
  console.log(`  sha256[0:16]       ${sha(plain)}   ← 原始，带 nonce，两次必不同`);
  console.log(`  归一 sha           ${normSha(text)}   ← 去掉 nonce/?v=/域名，跨出口可比`);

  if (ae === 'identity') identitySha = normSha(text);
  else if (identitySha && identitySha !== normSha(text)) {
    console.log(`  ⚠️ 与 identity 轮归一 sha 不一致（${identitySha} vs ${normSha(text)}）—— 同一次抓取里出现两种内容`);
  }
}
console.log();
