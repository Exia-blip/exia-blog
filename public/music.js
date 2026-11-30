/* 音乐球：右下角一颗悬浮按钮 + 一个播放列表面板。
 *
 * 三件事为什么要这么办：
 *
 * 1) 样式随部件注入，不进 src/style.css。
 *    主表有 26000 B 的 gzip 预算，而这个部件只有开了播放列表的站才需要 ——
 *    把它的 ~900 B 塞进每个访客都要下载的主表里，等于让不听的站也付这笔钱。
 *    注入时机是「确认有曲目之后」，没有曲目连一个字节的样式都不会落地。
 *    这也是全站唯一允许自带样式的部件：它的 CSS 生命周期就是它自己的。
 *
 * 2) 曲目来自 /music.json，空数组就等于「没有这个功能」。
 *    一个点了不响的按钮比没有按钮更糟，所以宁可整块不渲染。
 *    判断放在 fetch 之后，不在 SSR —— 曲目是静态资源，改完刷新即生效。
 *
 * 3) 不自动播放。带声音的 autoplay 在现代浏览器里一律被拦，
 *    硬试的结果是首次点击时列表里多一条控制台报错。播放只由用户手势发起。
 */
const SOURCE = '/music.json';
const LS_KEY = 'x_music';
const MAX_TRACKS = 200;

/** 曲目归一：只认有 src 的条目，标题缺省用文件名。脏数据一律过滤掉，不抛错。 */
export function pickTracks(data) {
  const list = (data && Array.isArray(data.tracks) ? data.tracks : []).slice(0, MAX_TRACKS);
  return list
    .filter((t) => t && typeof t.src === 'string' && t.src.trim())
    .map((t) => {
      const src = t.src.trim();
      const fallback = src.split('/').pop().split('?')[0].replace(/\.[a-z0-9]+$/i, '');
      return {
        src,
        title: String(t.title || fallback || '未命名').slice(0, 80),
        artist: String(t.artist || '').slice(0, 60),
      };
    });
}

/** 上一首/下一首：两端环绕。len<=0 时恒为 0，别让空列表算出 -1。 */
export function stepIndex(cur, len, delta) {
  if (!(len > 0)) return 0;
  const i = Number(cur) || 0;
  return (i + delta + len * 2) % len;
}

/** 秒 → m:ss。非数或负数按 0 处理：audio 的 duration 在元数据到位前是 NaN。 */
export function fmtTime(sec) {
  const s = Number(sec);
  const t = Number.isFinite(s) && s > 0 ? Math.floor(s) : 0;
  return `${Math.floor(t / 60)}:${String(t % 60).padStart(2, '0')}`;
}

/* 面板与按钮的样式。用站点已有的 token，深浅色跟着主题走，
   不在这里写死颜色 —— 写死的话切到深色主题就是一块白板。 */
const CSS = `
.mu{position:fixed;left:18px;bottom:18px;z-index:60;font-family:var(--sans,system-ui,sans-serif)}
.mu-ball{width:44px;height:44px;border-radius:999px;border:1px solid var(--line);background:var(--card);color:var(--accent);display:grid;place-items:center;cursor:pointer;box-shadow:0 8px 20px -10px rgba(20,30,60,.45);transition:transform .18s ease,border-color .18s ease}
.mu-ball:hover{transform:translateY(-2px);border-color:var(--accent)}
.mu-ball:focus-visible{outline:2px solid var(--accent);outline-offset:2px}
.mu-ball.on{background:var(--accent);border-color:var(--accent);color:#fff}
.mu-panel{position:absolute;left:0;bottom:52px;width:252px;max-height:min(60vh,420px);display:flex;flex-direction:column;background:var(--card);border:1px solid var(--line);border-radius:var(--radius);box-shadow:0 18px 40px -24px rgba(20,30,60,.55);overflow:hidden}
.mu-panel[hidden]{display:none}
.mu-head{display:flex;align-items:center;gap:8px;padding:10px 12px;border-bottom:1px solid var(--line);font:600 13px/1 var(--sans,system-ui,sans-serif);color:var(--fg)}
.mu-x{margin-left:auto;width:24px;height:24px;border:0;border-radius:6px;background:none;color:var(--muted);font-size:16px;line-height:1;cursor:pointer}
.mu-x:hover{background:var(--bg-soft);color:var(--fg)}
.mu-list{margin:0;padding:6px;list-style:none;overflow:auto;flex:1}
.mu-list button{display:block;width:100%;padding:8px 10px;border:0;border-radius:10px;background:none;color:var(--fg);text-align:left;font:13px/1.4 var(--sans,system-ui,sans-serif);cursor:pointer}
.mu-list button:hover{background:var(--bg-soft)}
.mu-list button.on{background:var(--accent-soft);color:var(--accent)}
.mu-list i{display:block;margin-top:2px;font:11px/1.2 var(--sans,system-ui,sans-serif);font-style:normal;color:var(--muted)}
.mu-bar{display:flex;align-items:center;gap:8px;padding:10px 12px;border-top:1px solid var(--line)}
.mu-play{flex:1;padding:7px 0;border:0;border-radius:999px;background:var(--accent);color:#fff;font:600 12.5px/1 var(--sans,system-ui,sans-serif);cursor:pointer}
.mu-play:disabled{opacity:.5;cursor:default}
.mu-prev,.mu-next{width:28px;height:28px;border:1px solid var(--line);border-radius:999px;background:none;color:var(--fg);font-size:12px;line-height:1;cursor:pointer}
.mu-time{margin-left:auto;font:12px/1 var(--mono,monospace);font-variant-numeric:tabular-nums;color:var(--muted)}
@media (max-width:720px){.mu{left:12px;bottom:12px}.mu-panel{width:min(252px,calc(100vw - 24px))}}
@media (prefers-reduced-motion:reduce){.mu-ball{transition:none}.mu-ball:hover{transform:none}}
`;

const BALL_ICON =
  '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 18V6l10-2v12"/><circle cx="6.5" cy="18" r="2.5"/><circle cx="16.5" cy="16" r="2.5"/></svg>';

function read() {
  try {
    return JSON.parse(localStorage.getItem(LS_KEY) || '{}') || {};
  } catch (e) {
    return {};
  }
}

function write(v) {
  try {
    localStorage.setItem(LS_KEY, JSON.stringify(v));
  } catch (e) {}
}

/* 当前挂着的部件。null 表示「没有曲目，什么都不该出现」。
   换成对象而不是一堆模块级变量，是为了让「就地更新」和「整块撤掉」都只有一条路径。 */
let ui = null;
let timer = 0;
let lastCheck = 0;

const REFRESH_MS = 60000; // 后台对清单的间隔：清单是配置文件，不是数据流
const OPEN_MS = 3000;     // 打开面板时的最短重取间隔，防止连点刷请求

/** 取一次清单。返回 null 表示「这次没取到」，与「取到了空清单」是两件事 ——
 *  前者要保持现状（网络抖一下不该把正在听的曲子撤走），后者才该撤。 */
async function fetchTracks() {
  try {
    const res = await fetch(SOURCE, { credentials: 'same-origin', cache: 'no-store' });
    if (!res.ok) return null;
    return pickTracks(await res.json());
  } catch (e) {
    return null;
  }
}

/** 两份清单是不是同一份：只比 src 序列。
 *  标题改了也算「变了」—— 但它不该触发重载音频，所以判等刻意只看 src。 */
function sameList(a, b) {
  return a.length === b.length && a.every((t, i) => t.src === b[i].src);
}

function esc(s) {
  return String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
}

function unmount() {
  if (!ui) return;
  ui.destroy();
  ui = null;
}

function mount(list) {
  const style = document.createElement('style');
  style.textContent = CSS;
  document.head.appendChild(style);

  const root = document.createElement('div');
  root.className = 'mu';
  root.innerHTML =
    `<button class="mu-ball" type="button" aria-expanded="false" aria-label="播放列表">${BALL_ICON}</button>` +
    `<div class="mu-panel" hidden><div class="mu-head">播放列表<button class="mu-x" type="button" aria-label="收起">×</button></div>` +
    `<ol class="mu-list"></ol><div class="mu-bar">` +
    `<button class="mu-prev" type="button" aria-label="上一首">‹</button>` +
    `<button class="mu-play" type="button">播放</button>` +
    `<button class="mu-next" type="button" aria-label="下一首">›</button>` +
    `<span class="mu-time">0:00 / 0:00</span></div></div>`;
  document.body.appendChild(root);

  const audio = new Audio();
  audio.preload = 'none';
  audio.className = 'mu-a';
  /* 挂进 DOM 而不是当游离对象：不带 controls 的 <audio> 在 UA 样式里就是
     display:none，不会占位；挂上去才看得见「这一页确实有唯一的播放器」，
     检查也能直接对它断言（游离节点在 DOM 里根本查不到）。 */
  root.appendChild(audio);

  const ball = root.querySelector('.mu-ball');
  const panel = root.querySelector('.mu-panel');
  const listEl = root.querySelector('.mu-list');
  const playBtn = root.querySelector('.mu-play');
  const timeEl = root.querySelector('.mu-time');

  let tracks = list;
  const saved = read();
  let cur = Math.min(Math.max(0, Number(saved.i) || 0), tracks.length - 1);
  if (saved.v >= 0 && saved.v <= 1) audio.volume = saved.v;

  /* 只在「换歌」时写 src。给同一个值重复赋值也会让浏览器重新加载音频，
     而 paint 会被 play/pause 事件调用 —— 不判这一下，暂停一次再播就从头开始。 */
  let loadedSrc = '';

  function paintList() {
    listEl.innerHTML = tracks
      .map(
        (t, i) =>
          `<li><button type="button" data-i="${i}"${i === cur ? ' class="on"' : ''}>${esc(t.title)}` +
          (t.artist ? `<i>${esc(t.artist)}</i>` : '') +
          `</button></li>`
      )
      .join('');
  }

  function paint() {
    const t = tracks[cur];
    if (!t) return;
    if (loadedSrc !== t.src) {
      loadedSrc = t.src;
      audio.src = t.src;
    }
    listEl.querySelectorAll('button').forEach((b) => b.classList.toggle('on', Number(b.dataset.i) === cur));
    playBtn.textContent = audio.paused ? '播放' : '暂停';
    ball.classList.toggle('on', !audio.paused);
    ball.setAttribute('aria-label', `播放列表（当前：${t.title}）`);
    write({ i: cur, v: audio.volume });
  }

  function play() {
    /* play() 返回 promise，被浏览器拦下来时只 reject、不抛 —— 不接住会留下
       一条未处理的 rejection，看着像页面出错。 */
    const p = audio.play();
    if (p && p.catch) p.catch(() => {});
  }

  function open(on) {
    panel.hidden = !on;
    ball.setAttribute('aria-expanded', String(on));
  }

  ball.addEventListener('click', () => {
    const willOpen = panel.hidden;
    open(willOpen);
    /* 打开面板顺手对一次清单：这是用户唯一会主动关心「有没有新歌」的时刻，
       比等 60 秒的定时器更贴合意图。节流在 refresh 里。 */
    if (willOpen) refresh();
  });
  root.querySelector('.mu-x').addEventListener('click', () => {
    open(false);
    ball.focus();
  });
  listEl.addEventListener('click', (e) => {
    const b = e.target.closest('button[data-i]');
    if (!b) return;
    cur = Number(b.dataset.i) || 0;
    paint();
    play();
  });
  playBtn.addEventListener('click', () => {
    if (audio.paused) play();
    else audio.pause();
  });
  root.querySelector('.mu-prev').addEventListener('click', () => {
    cur = stepIndex(cur, tracks.length, -1);
    paint();
    play();
  });
  root.querySelector('.mu-next').addEventListener('click', () => {
    cur = stepIndex(cur, tracks.length, 1);
    paint();
    play();
  });

  audio.addEventListener('play', paint);
  audio.addEventListener('pause', paint);
  audio.addEventListener('ended', () => {
    /* 到列表末尾就停，不循环整张表：读者多半是拿它当背景音，
       一首完了还在响反而要去手动关。 */
    if (cur >= tracks.length - 1) {
      paint();
      return;
    }
    cur = stepIndex(cur, tracks.length, 1);
    paint();
    play();
  });
  audio.addEventListener('timeupdate', () => {
    timeEl.textContent = `${fmtTime(audio.currentTime)} / ${fmtTime(audio.duration)}`;
  });
  audio.addEventListener('error', () => {
    timeEl.textContent = '这首歌加载不了';
  });

  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && !panel.hidden) {
      open(false);
      ball.focus();
    }
  });
  document.addEventListener('click', (e) => {
    if (panel.hidden || root.contains(e.target)) return;
    open(false);
  });

  paintList();
  paint();

  ui = {
    tracks: () => tracks,
    /* 就地换清单：正在放的那首如果还在新清单里，就接着放（不重载、不断音）；
       不在了就停下，别让播放器指着一个已经不存在的地址。 */
    apply(next) {
      const keep = loadedSrc;
      tracks = next;
      const at = tracks.findIndex((t) => t.src === keep);
      cur = at >= 0 ? at : Math.min(cur, tracks.length - 1);
      if (at < 0) {
        audio.pause();
        loadedSrc = '';
      }
      paintList();
      paint();
    },
    destroy() {
      try {
        audio.pause();
        audio.removeAttribute('src');
        root.remove();
        style.remove();
      } catch (e) {}
    },
  };
}

/** 对一次清单。force=true 跳过节流。
 *  三种结局：没取到（保持现状）／一样（什么都不做）／变了（就地更新或整块撤掉）。 */
async function refresh(force) {
  const now = Date.now();
  if (!force && now - lastCheck < OPEN_MS) return;
  lastCheck = now;
  const next = await fetchTracks();
  if (!next) return;
  if (!ui) {
    if (next.length) mount(next);
    return;
  }
  if (sameList(ui.tracks(), next)) return;
  if (!next.length) {
    unmount();
    return;
  }
  ui.apply(next);
}

function start() {
  refresh(true);
  /* 标签页切回来时对一次：读者在别的标签里改了 music.json，回来就该看到新清单，
     而不是必须刷新整页 —— 「改配置要刷新」是这次特意去掉的。
     定时器只在前台跑，后台标签页不发请求。 */
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') refresh();
  });
  timer = setInterval(() => {
    if (document.visibilityState === 'visible') refresh();
  }, REFRESH_MS);
}

if (typeof document !== 'undefined' && typeof window !== 'undefined') {
  /* 空闲时再取清单：它只是点缀，不该跟首屏抢带宽。
     没有 requestIdleCallback 的浏览器退 1.4s 后跑，和 boot.js 的统计上报同口径。 */
  const boot = () => {
    const idle = window.requestIdleCallback || ((cb) => setTimeout(cb, 1400));
    idle(start);
  };
  if (document.readyState === 'complete') boot();
  else window.addEventListener('load', boot, { once: true });
}
