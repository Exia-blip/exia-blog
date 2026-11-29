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

const url = process.argv[2];
if (!url || !/^https?:\/\//.test(url)) {
  console.error('用法: node scripts/measure-bytes.mjs https://example.com/');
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
          'user-agent': 'measure-bytes/1.0',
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

const rounds = [
  ['identity（等于 curl 默认，不协商压缩）', 'identity'],
  ['gzip, br（等于浏览器 / fetch）', 'gzip, br'],
];

console.log(`\n${url}\n${'-'.repeat(72)}`);
let identitySha = null;

for (const [label, ae] of rounds) {
  const r = await fetchRaw(url, ae);
  const plain = decode(r.raw, r.headers['content-encoding']);
  const chars = plain.toString('utf8').length;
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
  console.log(`  etag               ${h.etag || '-'}`);
  console.log(`  sha256[0:16]       ${sha(plain)}`);

  if (ae === 'identity') identitySha = sha(plain);
  else if (identitySha && identitySha !== sha(plain)) {
    console.log(`  ⚠️ 与 identity 轮内容不一致（${identitySha} vs ${sha(plain)}）—— 两个出口/两个时间点的产物不同`);
  }
}
console.log();
