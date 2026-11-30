// 音乐球的离线断言。
//
// 全在纯函数里：曲目归一（脏数据不能把部件画崩）、环绕切歌（空列表不能算出 -1）、
// 时间格式（audio 的 duration 在元数据到位前是 NaN，直接 padStart 会得到 "0:NaN"）。
//
// 另外两条不是纯函数，但同样只能在这里守：
//   ① 没有曲目时必须在注入样式之前就 return —— 主样式表预算只有 26000 B，
//      这个部件的 CSS 是靠「不注入」来不占预算的；顺序写反了就白占了。
//   ② CSS 里用到的每个 --token 都得在 src/style.css 里真的有定义。
//      带 fallback 的写法不会白屏，但会静默丢掉主题配色（深色主题下最明显）。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { pickTracks, stepIndex, fmtTime } from '../public/music.js';
import { report } from './pitfall-check.mjs';

const ROOT = fileURLToPath(new URL('..', import.meta.url));
const SRC = readFileSync(join(ROOT, 'public/music.js'), 'utf8');

let bad = 0;
const t = (name, fn) => {
  let ok = true;
  let msg = '';
  try {
    fn();
  } catch (e) {
    ok = false;
    msg = e.message.split('\n')[0];
  }
  if (!ok) bad++;
  report('', name, ok, msg);
};

t('曲目：没有 src 的条目被丢掉，不抛错', () => {
  const out = pickTracks({ tracks: [{ title: '只有标题' }, null, { src: '  ' }, { src: '/a.mp3' }] });
  assert.equal(out.length, 1);
  assert.equal(out[0].src, '/a.mp3');
});

t('曲目：title 缺省取文件名并去掉扩展名与查询串', () => {
  const out = pickTracks({ tracks: [{ src: '/music/夜曲.mp3?v=abc' }] });
  assert.equal(out[0].title, '夜曲');
});

t('曲目：tracks 不是数组（老格式 / 手写坏了）一律当空', () => {
  assert.deepEqual(pickTracks({ tracks: 'x' }), []);
  assert.deepEqual(pickTracks(null), []);
  assert.deepEqual(pickTracks({}), []);
  assert.deepEqual(pickTracks([]), []);
});

t('曲目：artist 缺省是空串，进模板时不会出现 undefined', () => {
  const out = pickTracks({ tracks: [{ src: '/a.mp3', title: 'A' }] });
  assert.equal(out[0].artist, '');
});

t('曲目：条数有上限，脏清单不能把面板撑成无限长', () => {
  const many = { tracks: Array.from({ length: 500 }, (_, i) => ({ src: `/m/${i}.mp3` })) };
  assert.ok(pickTracks(many).length <= 200, '没有截断');
});

t('切歌：两端环绕', () => {
  assert.equal(stepIndex(0, 3, -1), 2);
  assert.equal(stepIndex(2, 3, 1), 0);
  assert.equal(stepIndex(1, 3, 1), 2);
});

t('切歌：空列表返回 0，不是 -1 / NaN', () => {
  assert.equal(stepIndex(0, 0, 1), 0);
  assert.equal(stepIndex(5, -1, -1), 0);
});

t('切歌：当前索引是脏值（undefined / 字符串）也能算', () => {
  assert.equal(stepIndex(undefined, 2, 1), 1);
  assert.equal(stepIndex('1', 2, 1), 0);
});

t('时间：0 / 65s / 3600s 正常，NaN 与负数退 0:00 而不是 0:NaN', () => {
  assert.equal(fmtTime(0), '0:00');
  assert.equal(fmtTime(65), '1:05');
  assert.equal(fmtTime(3600), '60:00');
  assert.equal(fmtTime(NaN), '0:00');
  assert.equal(fmtTime(-3), '0:00');
  assert.equal(fmtTime(Infinity), '0:00');
  assert.equal(fmtTime(undefined), '0:00');
});

t('没有曲目时在注入样式之前就返回（否则白占主样式表预算）', () => {
  const iEmpty = SRC.indexOf('if (!tracks.length) return;');
  const iStyle = SRC.indexOf("document.createElement('style')");
  assert.ok(iEmpty > 0, '找不到「空清单直接返回」那一行');
  assert.ok(iStyle > 0, '找不到注入样式的代码');
  assert.ok(iEmpty < iStyle, '空清单的 return 在注入样式之后：没配曲目的站也会下载这段 CSS');
});

t('CSS 用到的每个 --token 都在 src/style.css 里有定义', () => {
  const css = readFileSync(join(ROOT, 'src/style.css'), 'utf8');
  const used = [...SRC.matchAll(/var\((--[a-z0-9-]+)/gi)].map((m) => m[1]);
  assert.ok(used.length >= 6, `只找到 ${used.length} 个 token，正则可能失效`);
  const missing = [...new Set(used)].filter((n) => !new RegExp(`${n}\\s*:`).test(css));
  assert.deepEqual(missing, [], `这些 token 在主题里没有定义：${missing.join(', ')}`);
});

t('样式里没有写死颜色（除了 #fff 与 rgba 阴影）', () => {
  const cssPart = SRC.slice(SRC.indexOf('const CSS = `'), SRC.indexOf('`;', SRC.indexOf('const CSS = `')));
  const hex = [...cssPart.matchAll(/#[0-9a-f]{3,8}\b/gi)].map((m) => m[0].toLowerCase());
  const bad = hex.filter((h) => h !== '#fff');
  assert.deepEqual(bad, [], `写死了主题色：${bad.join(', ')}（切深色主题会变成一块白板）`);
});

console.log(bad ? `\n✗ ${bad} 项音乐球断言失败` : '');
process.exit(bad ? 1 : 0);
