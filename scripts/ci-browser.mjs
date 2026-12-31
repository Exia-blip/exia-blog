#!/usr/bin/env node
/**
 * 浏览器断言一把跑：本地 Worker + D1 夹具 + 一组页面级检查。
 *
 *   node scripts/ci-browser.mjs                 # 起服务、灌夹具、跑全部
 *   node scripts/ci-browser.mjs --no-server     # 复用已在跑的 BASE，不启动/不关停
 *
 * 为什么需要这一层：这些检查原来只能人肉「先 npm run dev、再挨个 node scripts/check-*.mjs」，
 * 于是没人跑。CI 里缺的不是 Chrome，是一个能自己把服务拉起来、灌好数据、
 * 跑完再收干净的东西 —— 顺序错一步就会得到「页面 404 但测试全绿」。
 */
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { createServer } from 'node:net';

const ROOT = fileURLToPath(new URL('..', import.meta.url));
const WRANGLER = join(ROOT, 'node_modules/wrangler/bin/wrangler.js');

/* 8788/8899 被别的工作区占过时，wrangler 起不来、waitReady 又立刻拿到别人
   的首页（r.ok 为真），11 组断言全红且都指向没改过的代码 —— 排查成本极高。
   没显式给 CI_PORT 时向系统要一个空闲端口，不碰任何固定号。显式给了就照办，
   --no-server 复用现成 BASE 时也照办，两种都不改变老行为。 */
const freePort = () => new Promise((resolve, reject) => {
  const s = createServer();
  s.once('error', reject);
  s.listen(0, '127.0.0.1', () => {
    const p = s.address().port;
    s.close(() => resolve(p));
  });
});

const PORT = process.env.CI_PORT || (process.env.BASE ? null : await freePort());
const BASE = process.env.BASE || `http://127.0.0.1:${PORT}`;
const noServer = process.argv.includes('--no-server');

/* 每条检查都是独立进程：一条挂了不影响后面的，最后统一收口退出码 */
const CHECKS = [
  { name: '顶栏不换行', script: 'check-nav.mjs', args: [`${BASE}/`] },
  {
    name: '搜索高亮 / 空结果 / 评论 / 阅读百分比 / 代码横滚',
    script: 'check-ux.mjs',
    args: [BASE, '--q', '缓存'],
    env: { UX_SLUG: 'ci-fixture', UX_PLAIN_SLUG: 'ci-plain' },
  },
  { name: '滚动件滞回', script: 'check-scroll-ui.mjs', args: [`${BASE}/p/ci-fixture`] },
  { name: '目录吸顶', script: 'check-toc-sticky.mjs', args: [`${BASE}/p/ci-fixture`] },
  { name: 'CSS 基线 computed style', script: 'check-css-baseline.mjs', args: [BASE] },
  // 结构化 DOM 断言必须打真实 SSR 页面：public/index.html 是模板，
  // aria-current 由服务端填充，拿模板跑会假红。
  { name: 'DOM 基线（h1 / CLS / 语义 / 无外链）', script: 'check-dom.mjs', args: [`${BASE}/`] },
  /* Pjax 放在 SW 之前：它自己会注册一次 SW、验完再注销，
     排在 check-sw 后面等于给 check-sw 留一层已经装好的 SW。 */
  { name: 'Pjax（不重载 / 换内容 / 后退 / 与 SW 的边界）', script: 'check-pjax.mjs', args: [BASE] },
  /* 音乐球自己会清 localStorage、只用请求拦截喂曲目，不碰 SW，放 SW 前面。 */
  { name: '音乐球（空清单不渲染 / 样式自带 / 真播 / Pjax 后还在）', script: 'check-music.mjs', args: [BASE] },
  /* 聊天室：/api/* 全用请求拦截喂，不碰真库；页面与 chat.js 是真的。
     它只读不写 SW 与缓存，所以同样可以排在 SW 前面。 */
  { name: '聊天室（轮询退避 / 隐藏不发 / 发送 / 隐去）', script: 'check-chat.mjs', args: [BASE] },
  /* 封面配色（真产物像素）：解 JPEG/WebP 算色相签名，六张必须同一蓝紫色阶。
     放 SW 之前，避免预缓存把产物换掉。npm test 里的同名断言是纯 Node 层，
     不解码像素 —— 两层合起来才既能在无 Chrome 的 CI 常驻，又能验到真字节。 */
  { name: '封面配色六张一套色阶（真像素）', script: 'test-cover-palette.mjs', args: ['--pixels'] },
  /* [P-152] 这两个原来只能人肉「先起 8787、再挨个 node scripts/check-*.mjs」，
     没进任何闸门。横幅接进主题后打印段漏洗、行内代码判据回归，部署前后
     167/0 照样全绿 —— 缺的不是 Chrome，是自动起服务的那一层。
     用 BASE 覆盖 AUDIT_ORIGIN，跟着本脚本自己选的空闲端口跑。 */
  { name: '桌面框架体检（导航/主区/页脚/文章三列/手机形态）', script: 'check-desktop.mjs', args: [], env: { AUDIT_ORIGIN: BASE } },
  { name: '打印样式（13+ 路由 / 后台 / 空壳表单）', script: 'check-print.mjs', args: [], env: { AUDIT_ORIGIN: BASE } },
  // SW 放最后：它会注册/注销 Service Worker、写又清浏览器缓存，
  // 跑在别的检查前面等于给它们换一层网络栈。它自己收尾时也会清干净。
  { name: 'Service Worker（注册 / 预缓存 / 断网）', script: 'check-sw.mjs', args: [BASE] },
];

const run = (script, args, env = {}) =>
  spawnSync(process.execPath, [join(ROOT, 'scripts', script), ...args], {
    cwd: ROOT,
    stdio: 'inherit',
    env: { ...process.env, ...env },
  });

const waitReady = async (ms = 90000) => {
  const t0 = Date.now();
  while (Date.now() - t0 < ms) {
    let html = null;
    try {
      const r = await fetch(`${BASE}/`, { signal: AbortSignal.timeout(2000) });
      if (r.ok) html = await r.text();
    } catch {
      /* 还没起来 */
    }
    if (html !== null) {
      /* 端口上可能是别的工作区的服务：r.ok 为真但页面不是本站，
         让 11 组断言全打错目标。版本化 CSS 链接是本站首屏必有的指纹。 */
      if (html.includes('/style.css?v=')) return true;
      const title = (html.match(/<title>([^<]*)<\/title>/i) || [])[1] || '无标题';
      throw new Error(`BASE ${BASE} 不是本站（<title>${title}</title>）：换 CI_PORT 或检查 BASE`);
    }
    await new Promise((r) => setTimeout(r, 500));
  }
  return false;
};

const stop = (child) => {
  if (!child || child.exitCode !== null) return;
  if (process.platform === 'win32') {
    // wrangler 会再起一个 workerd 子进程，只 kill 父进程会留下占着端口的孤儿
    spawnSync('taskkill', ['/pid', String(child.pid), '/T', '/F'], { stdio: 'ignore' });
  } else {
    child.kill('SIGTERM');
  }
};

console.log(`[1/3] 灌夹具 → 本地 D1`);
const seeded = run('seed-ci.mjs', []);
if (seeded.status !== 0) {
  console.error('夹具写入失败，后面的页面断言没有意义，直接退出');
  process.exit(1);
}

const spawnDev = () => {
  const child = spawn(process.execPath, [WRANGLER, 'dev', '--port', PORT, '--local'], {
    cwd: ROOT,
    stdio: ['ignore', 'pipe', 'pipe'],
    env: { ...process.env, WRANGLER_SEND_METRICS: 'false' },
    detached: process.platform !== 'win32',
  });
  child.stdout.on('data', (d) => (serverLog += d));
  child.stderr.on('data', (d) => (serverLog += d));
  return child;
};

/* [P-152] 组数从 12 增到 14 后，本地 workerd 会在跑完十几组后突然不再响应：
   下一组的第一条 page.goto 30s 超时，之后所有组连着超时，报出来的却是
   「桌面体检 / 打印 / SW 各红一条」，看起来像三处代码回归。
   每组前用首页指纹探一次，死了就重启 dev 再跑 —— 编排层自愈，
   不让服务的寿命伪装成断言失败。 */
const alive = async () => {
  try {
    const r = await fetch(`${BASE}/`, { signal: AbortSignal.timeout(3000) });
    return r.ok && (await r.text()).includes('/style.css?v=');
  } catch { return false; }
};
const ensureServer = async () => {
  if (noServer || (await alive())) return true;
  console.log(`(本地服务无响应，重启 wrangler dev :${PORT})`);
  stop(server);
  await new Promise((r) => setTimeout(r, 1200));  // 等端口从 taskkill 里释放
  serverLog = '';
  server = spawnDev();
  return waitReady();
};

let serverLog = '';
let server = null;
if (!noServer) {
  console.log(`[2/3] 起 wrangler dev :${PORT}`);
  server = spawnDev();

  if (!(await waitReady())) {
    console.error(`服务在 90 秒内没起来。wrangler 输出：\n${serverLog.slice(-2000)}`);
    stop(server);
    process.exit(1);
  }
} else {
  console.log(`[2/3] 复用已有服务 ${BASE}`);
}

console.log(`[3/3] 跑 ${CHECKS.length} 组断言`);
const fails = [];
for (const c of CHECKS) {
  if (!(await ensureServer())) {
    console.error(`服务重启后仍没起来。wrangler 输出：\n${serverLog.slice(-2000)}`);
    fails.push(c.name);
    break;
  }
  console.log(`\n— ${c.name}（${c.script}）`);
  const r = run(c.script, c.args, c.env);
  if (r.status !== 0) fails.push(c.name);
}

stop(server);

console.log(`\n${fails.length ? `失败 ${fails.length} 组：${fails.join(' / ')}` : '全部通过'}`);
if (fails.length) process.exit(1);
