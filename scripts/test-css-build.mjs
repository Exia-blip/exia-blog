/* CSS 发布产物（public/style.css）与源（src/style.css）的同步关系。
 *
 * 为什么需要：源里 285 个注释块共 48,012 字节，是写给人看的现场笔记；
 * 页面引用的必须是剥掉注释的产物。这两份文件一旦不同步，现象是
 * 「改了 src/style.css，浏览器里样式没变」—— 页面 200、CSS 200、
 * integrity 也对得上（SRI 算的是产物），只是产物是旧的。
 *
 * 判据里刻意留了两条**不依赖 stripCssComments 输出**的：
 *   - 产物不许出现注释符（注释剥没剥净，与怎么剥无关）
 *   - 声明等距抽样按顺序必须在产物里找得到（抓整块规则被吃掉）
 * 否则「用当前实现生成期望值，再和它自己的产物比」是假绿的第③形态：
 * 剥注释函数写坏了，期望值和产物一起坏，断言永远绿。
 */
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { gzipSync } from 'node:zlib';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { report } from './pitfall-check.mjs';
import { stripCssComments, normalizeCss } from './build-css-lib.mjs';
import { ASSET_HASH } from '../src/assets.gen.js';

const ROOT = fileURLToPath(new URL('..', import.meta.url));
const SRC = join(ROOT, 'src/style.css');
const OUT = join(ROOT, 'public/style.css');

let bad = 0;
const t = (name, fn) => {
  let ok = true;
  let msg = '';
  try {
    fn();
  } catch (e) {
    ok = false;
    msg = e.message;
  }
  if (!ok) bad++;
  report('P-130', name, ok, msg);
};

const src = readFileSync(SRC, 'utf8');
/* 产物缺失时不要在这里抛：那样报的是 fs 的路径错误，读的人第一反应是「路径写错了」。
   留空串，让下面第一条断言说人话。 */
const out = existsSync(OUT) ? readFileSync(OUT, 'utf8') : '';

t('源在 src/style.css（不在 public 里被当静态资源发布）', () => {
  if (!src.length) throw new Error('src/style.css 是空的');
  if (!out) throw new Error('public/style.css 不存在：跑 npm run build:css');
  /* public/ 下只该有一份主表。多出一份的后果不是「多下载一点」：build-sri 会
     给它也算一条 manifest，check:size 会把它当第二个绝对闸对象，SRI 与预算
     从此各算两份，而页面只用其中一份 —— 另一份永远没人发现。 */
  const mains = readdirSync(join(ROOT, 'public')).filter((n) => n.endsWith('.css'));
  if (mains.length !== 1 || mains[0] !== 'style.css') {
    throw new Error(`public/ 下的 css 应该只有 style.css，实际：${mains.join('、') || '（空）'}`);
  }
});

t('产物与源同步（改了源必须跑 npm run build:css）', () => {
  const want = stripCssComments(src);
  if (out !== want) {
    /* 给出最有用的那一句，而不是两个长度 */
    throw new Error(`public/style.css 与 src/style.css 不同步（产物 ${out.length} B / 应为 ${want.length} B）—— 跑 npm run build:css`);
  }
});

t('产物里没有注释（独立判据，不看剥注释实现）', () => {
  const n = (out.match(/\/\*/g) || []).length;
  if (n) throw new Error(`产物里还有 ${n} 处 /* ：注释没剥净`);
});

t('两套剥注释实现归一后一致（抓状态机自己写坏）', () => {
  /* 正则版在字符串含 "/*" 时会误伤，实测源里 0 处；作为对照实现够用。
     两边归一到单空格再比：空白策略不同不该算不一致。 */
  const naive = src.replace(/\/\*[\s\S]*?\*\//g, '');
  const a = normalizeCss(naive);
  const b = normalizeCss(out);
  if (a !== b) {
    let i = 0;
    while (i < a.length && a[i] === b[i]) i++;
    throw new Error(`两套剥离结果在偏移 ${i} 处不同：…${a.slice(Math.max(0, i - 40), i + 40)}…`);
  }
});

t('声明等距抽样按顺序出现在产物里（抓整块规则被吃掉）', () => {
  const decls = src
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .split(';')
    .map((s) => s.replace(/\s+/g, ' ').trim())
    .filter((s) => s.length > 8 && !s.includes('{') && !s.includes('}'));
  if (decls.length < 500) throw new Error(`只切出 ${decls.length} 条声明：切分规则坏了，抽样无效`);
  const step = Math.max(1, Math.floor(decls.length / 40));
  let at = -1;
  const flat = out.replace(/\s+/g, ' ');
  for (let i = 0; i < decls.length; i += step) {
    const next = flat.indexOf(decls[i], at + 1);
    if (next < 0) throw new Error(`产物里找不到第 ${i} 条声明：${decls[i].slice(0, 60)}`);
    if (next < at) throw new Error(`第 ${i} 条声明顺序颠倒：${decls[i].slice(0, 40)}`);
    at = next;
  }
});

t('产物里没有空规则块', () => {
  const m = out.match(/\{\s*\}/g) || [];
  if (m.length) throw new Error(`有 ${m.length} 处空规则块 { }：剥注释时把内容一起吃了`);
});

t('没有孤儿声明（花括号配平，顶层不许出现 prop:value）', () => {
  /* [P-154] 2027-01 实测：anzhiyu 暗色块被提前一个 } 闭合，--tok-* 四行成了顶层孤儿，
     浏览器静默丢弃 —— 暗色代码高亮色从未生效，页面 200、其余断言全绿。
     判据走产物（剥注释后的最终形态），源里注释含 { } 不干扰。 */
  let depth = 0, cur = '';
  const orphans = [];
  for (const ch of out) {
    if (ch === '{') {
      if (depth === 0) {
        const head = cur.trim();
        if (head && !head.startsWith('@') && /;\s*$/.test(head)) {
          orphans.push(head.slice(-80));
        }
      }
      depth++;
      cur = '';
      continue;
    }
    if (ch === '}') {
      if (depth === 0) throw new Error(`多余的 }（花括号不配平）：…${cur.trim().slice(-80)}`);
      depth--;
      cur = '';
      continue;
    }
    if (depth === 0) cur += ch;
  }
  if (depth !== 0) throw new Error(`花括号不配平：还有 ${depth} 个 { 没闭合`);
  if (orphans.length) throw new Error(`${orphans.length} 处顶层孤儿声明（括号提前闭合把变量踢出规则块）：${orphans[0]}`);
});

t('确实变小了（gzip 降幅 ≥ 20%）', () => {
  const a = gzipSync(Buffer.from(src), { level: 9 }).length;
  const b = gzipSync(Buffer.from(out), { level: 9 }).length;
  const pct = (1 - b / a) * 100;
  if (pct < 20) throw new Error(`gzip 只降了 ${pct.toFixed(1)}%：注释没剥掉多少，这道工序白做`);
});

t('页面引用的样式文件都在 ASSET_HASH 里（引用名与产物名同一个）', () => {
  /* 判据不是「模板里写着 /style.css」—— 那样改名只写对一处就过。
     真正要守的是「<link> 里的文件名 == 静态资源清单里的键」，否则浏览器 404、
     整站无样式，而页面照样 200、其他断言全绿。 */
  const index = readFileSync(join(ROOT, 'src/index.js'), 'utf8');
  const refs = [...new Set([...index.matchAll(/<link rel="stylesheet" href="\/([^"?]+\.css)/g)].map((m) => m[1]))];
  if (!refs.length) throw new Error('src/index.js 里找不到任何 <link rel="stylesheet" href="/…css">');
  const missing = refs.filter((r) => !ASSET_HASH[r]);
  if (missing.length) {
    throw new Error(`页面引了清单里没有的样式：${missing.join('、')}（产物 ${OUT.split(/[\\/]/).pop()} 的名字才是键）`);
  }
});

console.log(bad ? `\n✗ CSS 产物断言 ${bad} 项失败` : '\n✓ CSS 产物链路通过');
process.exit(bad ? 1 : 0);
