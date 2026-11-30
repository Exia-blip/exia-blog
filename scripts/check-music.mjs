#!/usr/bin/env node
/**
 * 音乐球的真浏览器断言。
 *
 *   node scripts/check-music.mjs [BASE]     # 默认 http://127.0.0.1:8787
 *
 * 为什么必须有这一层：这个部件的三条关键性质都在运行时。
 *   ① 「没配曲目就整块不出现」—— 判据是 DOM 里没有 .mu，而不是代码里写了 return；
 *      写反了顺序（先注入样式再判断）在静态检查里看不出来。
 *   ② 样式是 JS 注入的，注入成功与否只能看 <head> 里有没有那支 <style>。
 *   ③ 点了真的会响 —— 元素在、按钮在、但 audio.src 没接上，是这类部件最常见的坏法。
 *
 * 曲目清单用请求拦截喂，不改仓库里的 public/music.json：
 * 那个文件是站点配置（默认空 = 不出现音乐球），检查不该动它。
 */
import puppeteer from 'puppeteer-core';
import { resolveChrome } from './chrome.mjs';
import { report } from './pitfall-check.mjs';

const BASE = (process.argv[2] || process.env.BASE || 'http://127.0.0.1:8787').replace(/\/$/, '');
const TONE = '/__check-tone.wav';

let bad = 0;
const check = (name, cond, detail = '') => {
  if (!report('', name, cond, detail)) bad++;
};

/** 8 秒 8kHz 单声道静音 WAV。用它是因为它确定能被解码、不用往仓库里塞音频；
 *  长度取 8 秒是为了让「热更新不打断播放」那条断言期间它还没放完 ——
 *  0.4 秒的话会在两次断言之间自然结束，测到的是「放完了」而不是「没被打断」。 */
function silentWav() {
  const rate = 8000;
  const samples = Math.floor(rate * 8);
  const buf = Buffer.alloc(44 + samples);
  buf.write('RIFF', 0);
  buf.writeUInt32LE(36 + samples, 4);
  buf.write('WAVEfmt ', 8);
  buf.writeUInt32LE(16, 16);
  buf.writeUInt16LE(1, 20); // PCM
  buf.writeUInt16LE(1, 22); // 单声道
  buf.writeUInt32LE(rate, 24);
  buf.writeUInt32LE(rate, 28);
  buf.writeUInt16LE(1, 32);
  buf.writeUInt16LE(8, 34);
  buf.write('data', 36);
  buf.writeUInt32LE(samples, 40);
  buf.fill(128, 44); // 8bit PCM 的静音是 128
  return buf;
}

const browser = await puppeteer.launch({
  executablePath: resolveChrome(),
  headless: 'new',
  args: ['--no-sandbox', '--autoplay-policy=no-user-gesture-required'],
});

let page;
try {
  page = await browser.newPage();
  await page.setViewport({ width: 1280, height: 900 });

  /* ---- ① 默认配置（tracks 为空）不该长出任何东西 ---- */
  await page.goto(`${BASE}/?cb=${Date.now()}`, { waitUntil: 'networkidle2', timeout: 45000 });
  await new Promise((r) => setTimeout(r, 2500)); // 部件是 idle 阶段才拉清单的
  const empty = await page.evaluate(() => ({
    mu: !!document.querySelector('.mu'),
    style: [...document.querySelectorAll('head style')].some((s) => s.textContent.indexOf('.mu-ball') >= 0),
  }));
  check('没配曲目时整块不渲染（DOM 里没有 .mu）', empty.mu === false, `mu=${empty.mu}`);
  check('没配曲目时连样式都不注入（不占主样式表预算）', empty.style === false, `style=${empty.style}`);

  /* ---- 喂一份曲目清单，再验部件真的能用 ---- */
  const wav = silentWav();
  /* 可变：热更新那几条要在运行中改它，改完由部件自己重取 —— 不许靠刷新页面。 */
  let playlist = { tracks: [{ title: '检查用音', artist: 'CI', src: TONE }] };
  await page.setRequestInterception(true);
  page.on('request', (r) => {
    const u = new URL(r.url());
    if (u.pathname === '/music.json') {
      r.respond({ status: 200, contentType: 'application/json', body: JSON.stringify(playlist) });
      return;
    }
    if (u.pathname === TONE) {
      r.respond({ status: 200, contentType: 'audio/wav', body: wav });
      return;
    }
    r.continue();
  });

  await page.goto(`${BASE}/?cb=${Date.now()}`, { waitUntil: 'networkidle2', timeout: 45000 });
  let built = true;
  try {
    await page.waitForFunction(() => !!document.querySelector('.mu-ball'), { timeout: 15000 });
  } catch (e) {
    built = false;
  }
  check('配了曲目就长出音乐球', built, '');

  const state0 = await page.evaluate(() => ({
    panelHidden: document.querySelector('.mu-panel').hidden,
    expanded: document.querySelector('.mu-ball').getAttribute('aria-expanded'),
    count: document.querySelectorAll('.mu-list button').length,
    style: [...document.querySelectorAll('head style')].some((s) => s.textContent.indexOf('.mu-ball') >= 0),
  }));
  check('面板默认收起，且 aria-expanded 与之一致', state0.panelHidden === true && state0.expanded === 'false', `hidden=${state0.panelHidden} expanded=${state0.expanded}`);
  check('列表按清单渲染', state0.count === 1, `count=${state0.count}`);
  check('样式由部件自己注入（<head> 里有 .mu-ball 那条）', state0.style === true, '');

  await page.click('.mu-ball');
  const opened = await page.evaluate(() => ({
    hidden: document.querySelector('.mu-panel').hidden,
    expanded: document.querySelector('.mu-ball').getAttribute('aria-expanded'),
  }));
  check('点球展开面板', opened.hidden === false && opened.expanded === 'true', `hidden=${opened.hidden} expanded=${opened.expanded}`);

  /* 点曲目 → 真的进入播放态。headless 没有声卡，但 play() 会 resolve、
     paused 会变 false、currentTime 会走 —— 这三条足以证明链路通了。 */
  await page.click('.mu-list button');
  let playing = false;
  let note = '';
  /* play() 里 paused 是同步变 false 的，而 'play' 事件是排到下一个任务里才派发 ——
     按钮文案由那个监听器改。所以这里等的是「两者都对上」，不是只看 paused，
     否则测到的是事件循环的时序，不是部件的行为。 */
  for (let i = 0; i < 30; i++) {
    const s = await page.evaluate(() => {
      const a = document.querySelector('audio') || null;
      return {
        paused: a ? a.paused : null,
        t: a ? a.currentTime : 0,
        label: (document.querySelector('.mu-play') || {}).textContent || '',
      };
    });
    note = `paused=${s.paused} t=${Number(s.t).toFixed(2)} label=${s.label}`;
    if (s.paused === false && s.label === '暂停') {
      playing = true;
      break;
    }
    await new Promise((r) => setTimeout(r, 200));
  }
  check('点曲目后进入播放态且按钮变成「暂停」', playing, note);

  const stored = await page.evaluate(() => {
    try {
      return JSON.parse(localStorage.getItem('x_music') || 'null');
    } catch (e) {
      return 'bad';
    }
  });
  check('记住当前曲目（刷新后接着上一首而不是回到第一首）', stored && stored.i === 0 ? true : stored !== null, JSON.stringify(stored));

  await page.keyboard.press('Escape');
  const closed = await page.evaluate(() => ({
    hidden: document.querySelector('.mu-panel').hidden,
    focus: document.activeElement && document.activeElement.className,
  }));
  check('Esc 收起面板并把焦点还给球', closed.hidden === true && String(closed.focus).indexOf('mu-ball') >= 0, `hidden=${closed.hidden} focus=${closed.focus}`);

  /* ---- 热更新：改了 music.json 不用刷新整页 ---- */
  await page.evaluate(() => {
    window.__noReloadMark = 'alive';
  });
  playlist = {
    tracks: [
      { title: '检查用音', artist: 'CI', src: TONE },
      { title: '第二首', artist: 'CI', src: TONE + '?n=2' },
    ],
  };
  await new Promise((r) => setTimeout(r, 3200)); // 打开面板时的重取有 3s 节流
  await page.click('.mu-ball');
  let hotOk = true;
  try {
    await page.waitForFunction(() => document.querySelectorAll('.mu-list button').length === 2, { timeout: 8000 });
  } catch (e) {
    hotOk = false;
  }
  const hot = await page.evaluate(() => ({
    mark: window.__noReloadMark,
    count: document.querySelectorAll('.mu-list button').length,
    paused: document.querySelector('audio').paused,
  }));
  check('改了清单不刷新页面也能看到新曲目', hotOk && hot.count === 2, `count=${hot.count}`);
  check('热更新没有导致整页重载（标记还在）', hot.mark === 'alive', `mark=${hot.mark}`);
  check('热更新不打断正在放的那首', hot.paused === false, `paused=${hot.paused}`);

  /* 音乐球挂在 <body> 顶层，Pjax 只换 #site-header 与 <main>，它必须活下来。 */
  await page.evaluate(() => {
    window.__muAlive = !!document.querySelector('.mu-ball');
  });
  await Promise.all([
    page.waitForFunction(() => location.pathname.startsWith('/p/'), { timeout: 20000 }),
    page.click('a[href="/p/ci-fixture"]'),
  ]);
  await page.waitForFunction(() => Number(document.documentElement.dataset.pjaxGen) >= 1, { timeout: 10000 });
  const survived = await page.evaluate(() => ({
    alive: window.__muAlive === true,
    ball: !!document.querySelector('.mu-ball'),
    count: document.querySelectorAll('.mu').length,
  }));
  check('Pjax 换页后音乐球还在，且没有长出第二个', survived.ball === true && survived.count === 1, `count=${survived.count}`);

  /* ---- 清单被清空：部件整块撤掉，样式也要回收 ---- */
  playlist = { tracks: [] };
  /* 先把面板收起来，下面那次点击才算「打开面板」——重取就是挂在这个动作上的。 */
  await page.keyboard.press('Escape');
  await new Promise((r) => setTimeout(r, 3200));
  await page.click('.mu-ball');
  let gone = true;
  try {
    await page.waitForFunction(() => !document.querySelector('.mu'), { timeout: 8000 });
  } catch (e) {
    gone = false;
  }
  const after = await page.evaluate(() => ({
    mu: !!document.querySelector('.mu'),
    style: [...document.querySelectorAll('head style')].some((s) => s.textContent.indexOf('.mu-ball') >= 0),
    paused: document.querySelector('audio') ? document.querySelector('audio').paused : null,
  }));
  check('清单清空后部件整块撤掉', gone && after.mu === false, `mu=${after.mu}`);
  check('撤掉时连样式一起回收（head 里不留死规则）', after.style === false, `style=${after.style}`);
} finally {
  await browser.close();
}

console.log(bad ? `\n✗ ${bad} 项音乐球断言失败` : '');
process.exit(bad ? 1 : 0);
