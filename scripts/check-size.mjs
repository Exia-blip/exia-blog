#!/usr/bin/env node
// 构建后运行：node scripts/check-size.mjs [CSS目录 ...] [--write-baseline]
// 无依赖。默认扫 public + public/theme（本站 CSS 的实际分布）。
// 与 scripts/test-css-budget.mjs 共用本文件实现，预算只有一份。
//
// 为什么不是 gzip ≤3KB / 原始 ≤12KB：本站 style.css 覆盖 455 个类（7 套主题 + 后台
// + 代码块/灯箱/评论/编辑器），实测 gzip -9 37626 B、原始 142039 B。硬套 3KB
// 等于删 90% 样式重写视觉系统。预算按实测定，留约 3.7% 余量。
// 主题文件单独按原始字节守（最大 1420 B，给 2000 B 上限）。
//
// 体积预算的重点不是「现在够小」，而是「不许变大」：基线记录每个文件的 gzip 字节，
// 之后任何一次涨超 +10% 就判失败。基线首次写入不算失败，但提交进仓库后 CI 即开始守门。
// 基线放 scripts/ 而不是 public/ —— 后者会被 Workers Assets 当静态资源发布。
//
// 2026-11-28：桌面框架（导航/列表/页脚共用宽度，列表双列）把主表推到实测 39301 B，
// 原 39000 只剩 74 B 余量，扛不住一次有意的布局改动。上限按实测调到 39600（留 299 B）。
// 同日整站换安知鱼风（banner / 双列大封面卡 / 300px 侧栏 / 白卡文章页）实测 41691 B，
// 再调到 42500（留 809 B）。相对守卫从旧基线 37626 起算已是 +10.8%，整站版式换代
// 属于「有意变大」，因此把基线重置到本次实测值 —— 不是把闸门拆掉：绝对上限仍在，
// 重置后的基线继续守未来 +10%。历史文章里的 39000 是当时的真值，不要回填改写。
//
// 同一轮的后半段（横幅/作者卡改吃 --brand，深色态压暗）把主表推到 42394 B，42500 只剩
// 106 B，又回到「一次小改动就撞线」。上限重定 43000，基线跟着重置到 42394 —— 仍是一次
// 有意改动内部的调整，不是放宽：基线一变，+10% 的守卫就从这个新起点重新算。
//
// 文章页加右栏（系列目录 + 相关文章）再推 1233 B 到 43627，上限 45500、基线 43627。
// 三次连续上台阶都发生在同一次改版里，所以每次都重置基线而不是把 +10% 改成 +30%：
// 守卫的斜率没动，起点跟着产品走。
//
// 归档页右栏（概览卡 + 最新文章 + 时间线宽屏单行）第四次 +1047 到 44674。
// 这次 45500 只剩 826 B，按老规矩重定 47000 + 基线 44674 —— 但到这里该收手了：
// 连续四次重置说明「一次改动一次重定」本身在掩盖增长，下一次再撞线要先把
// 无用的死规则清一遍（历史主题残留、后台专用样式），而不是继续抬上限。
//
// 【第五次：2026-11-28 手机形态】上限 47000 → 48000（实测 47247）。
// 这次不是零散膨胀，是一整套新排法：1079 以下换成左图右文的紧凑卡（含 600/720
// 两条断点、触屏 hover 收口、缩略图按卡宽比例），gzip +1.5 KB 里几乎全是新规则。
// 只顺手删了一条确实死了的（main.home .tagbar + .tagbar：#tagbar 已 display:none，
// 相邻选择器选中的那条 margin 永远不生效），省下的字节可以忽略。
//
// 所以这次按上面那条给自己留下的规矩记账：**下一次再撞线，必须先做一轮死规则清理
// 再谈抬上限**。
//
// 【2026-11-28 手机侧栏折叠，清账】上面记的两处已清干净，三头一起：
//   ① 首页 #tagbar：模板里的 div 删了、renderListBars 的 <!--TAGBAR--> 分支删了、
//      loadTags() 的填充删了、`main.home #tagbar{display:none}` 删了。SSR 一直在拼、
//      客户端一直在填、CSS 一直在藏 —— 三条链都没有产物，是纯耗。
//   ② .bar-label 两个 span：SSR 不再输出，`.bar-label` 全局规则与首页那条 display:none 一起删。
//   连带删掉的还有 `.tagbar + .tagbar`（第二条栏没了，相邻选择器永远不命中）。
// 折算下来 gzip 少了约 300 B，折叠新增约 900 B（details 结构 + 折叠条 + 两条媒体查询），
// 净 +594 → 47851。**上限没有动，仍是 48000**：这次增长是有意的功能，不是膨胀。
// 余量只剩 149 B，下一次再动 CSS 必须先看这里 —— 别顺手把上限当默认答案。
//
// 【第六次：2026-11-28 审计 P1 五条】上限 48000 → 49000（实测 48681）。
// 先按上面那条规矩清死规则，再谈抬：
//   ① 代码块的右缘渐隐从 ::after 覆盖层换成 mask（P-119），覆盖层与它的
//      `.md .code-wrap{position:relative}` 一起删了 —— 覆盖层还要按 .code-head 的
//      高度定位，没有头部的块本来就错位，等于删掉一段「只在部分情况下对」的规则。
//   ② 按「CSS 里出现的类名 × 全仓库引用」扫了一遍零引用类名：**0 个**。
//      唯一命中 ava-t0..t9 是 avatar.js 的 `ava-t${hashTone(name)}` 拼出来的动态名，
//      不是死类。这次没有可清的存货了。
// 新增的五条全是真规则：代码块 mask（4 条）、行内代码两档（3 条 + 媒体查询）、
// 卡片留两行（1 条 + 媒体查询）、评论表单窄屏单列、目录+回顶胶囊（8 条）。gzip +1.4 KB。
//
// 【第七次：2026-11-28 审计 P2 五条】上限 49000 → 50500（实测 49890）。
// 同一天第二次抬，所以先按规矩清：
//   ① 零引用类名再扫一遍：仍是 0 个（ava-t0..t9 是 avatar.js 拼出来的动态名）。
//   ② 顺手清掉两处真空转：`.series-page li:first-child{border-top:none}` —— 行线画在
//      `a` 上，li 根本没有边框，这条永远不命中，顶上于是叠了列表自身那条 border-top，
//      两条 1px 并排；`.aw-dot` 的 span 在模板里留了两年，CSS 里从没有过对应规则。
//   ③ 这次新增的五条：表头 nowrap（1 条）、404 列表左对齐（4 条）、作者卡头图
//      与头像底色（2 条）、系列抬头 + 摘要行 + 加宽（9 条）、归档 hero 进 grid（grid-row 改写）。
// 剩下的差额只能靠抬上限。**这是同一天第二次，下次再撞线必须先删功能或改结构，
// 不许把这条当自动续期** —— 50 KB 的 gzip CSS 已经是这个站的上限，再涨就要拆成
// 按页拆分的多份样式（会被 CSP 的 style-src 与 SRI 一起牵动，不是改个数字的事）。

import { readFileSync, readdirSync, existsSync, writeFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { gzipSync } from 'node:zlib';
import { fileURLToPath } from 'node:url';

const ROOT = fileURLToPath(new URL('..', import.meta.url));
const BASELINE = join(ROOT, 'scripts/.size-baseline.json');
const GROWTH = 1.1;
const LIMITS = {
  /* 【第八次：2026-11-29 计量对象变了，不是又一次抬上限】
     以前量的是 public/style.css —— 那份文件同时是源和产物，285 个注释块
     （48,012 B，gzip 后 27.9 KB）全在用户下载的字节里。现在源拆到 src/style.css，
     public/style.css 只是剥注释的产物（124,100 B / gzip 22,593 B）。
     **上限从 50500 降到 26000**：这是紧缩，不是放宽。余量 3,407 B ≈ +15%，
     和历史上每档的余量比例同量级。
     注意：源文件的大小**不设闸**——注释多的代价是仓库体积，不是用户流量。
     真要让产物变小，看 build-css.mjs 还能做什么，而不是删注释。

     【第九次：2026-12-01 音乐球 —— 没抬上限，也没删掉任何规则】
     侧栏月历 + 站点统计把实测推到 25777，26000 只剩 223 B。按上面那条规矩
     先做死规则清理：按「CSS 里的类名 × 全仓库引用」把 528 个类名全扫了一遍，
     零引用的 17 个全是动态拼接（ava-t0..t9 来自 `ava-t${hashTone(name)}`、
     hc-* 来自 `hc-${c.slug}`）或只活在已删组件注释里的字样
     （tessera-bg / theme-anim / tw-w2 / tw-w3 / sk-thumb）—— 一个能删的都没有。
     于是换了方向：音乐球的样式随部件注入（public/music.js 里的 CSS 字符串），
     没配曲目的站一个字节都不下载。主表上限仍是 26000，实测 25777。
     由此定一条界：**开关型的部件（有配置才出现）样式不进主表**。
     剩下那 223 B 是留给既有组件微调的，不是给新功能的。 */
  mainGzip: 26000,   // public/style.css（剥注释产物），gzip -9；2026-11-29 实测 22593
  themeRaw: 2000,    // public/theme/*.css，每个文件的原始字节
};

const gz = (buf) => gzipSync(buf, { level: 9 }).length;

function collect(dirs) {
  const out = [];
  for (const dir of dirs) {
    const abs = dir.startsWith('/') ? dir : join(ROOT, dir);
    /* public/ 下现在只有 style.css 一个主表（源在 src/，不进这个目录）。
       这里量的必须是**产物**：量源等于把注释算进用户流量，闸门就白守了。
       2026-11-30 起没有 public/theme/（唯一主题内联在主表里），目录不存在就跳过。 */
    if (!existsSync(abs)) continue;
    for (const name of readdirSync(abs).filter((n) => n.endsWith('.css')).sort()) {
      const path = join(abs, name);
      if (!statSync(path).isFile()) continue;
      out.push({ name, path, raw: readFileSync(path), isTheme: dir.endsWith('theme') });
    }
  }
  if (!out.length) throw new Error(`没有找到 CSS 文件：${dirs.join(', ')}`);
  return out;
}

export function checkSize({ dirs = ['public', 'public/theme'], log = console.log, writeBaseline = false } = {}) {
  const files = collect(dirs);
  const current = Object.fromEntries(files.map((f) => [f.name, gz(f.raw)]));
  let base = null;
  if (existsSync(BASELINE)) base = JSON.parse(readFileSync(BASELINE, 'utf8'));
  if (writeBaseline || !base) {
    writeFileSync(BASELINE, JSON.stringify(current, null, 2) + '\n');
    log('· 已写入基线 scripts/.size-baseline.json（本次不因增长判失败）');
    base = current;
  }

  log('[CSS 体积预算] 绝对值守底，基线守「不许变大」');
  let fail = 0;
  const check = (ok, msg) => { log(`  ${ok ? 'pass' : 'FAIL'} ${msg}`); if (!ok) fail++; };
  for (const f of files) {
    const size = gz(f.raw);
    const limit = f.isTheme ? null : LIMITS.mainGzip;
    const rawLimit = f.isTheme ? LIMITS.themeRaw : null;
    const absOk = (limit === null || size <= limit) && (rawLimit === null || f.raw.length <= rawLimit);
    check(absOk, f.isTheme
      ? `${f.name.padEnd(18)} 原始 ${f.raw.length} B ≤ ${rawLimit} B`
      : `${f.name.padEnd(18)} gzip ${size} B ≤ ${limit} B（原始 ${f.raw.length} B）`);
    if (!f.isTheme && /\r\n/.test(f.raw.toString('utf8'))) {
      fail++;
      log('  FAIL 主样式必须 LF 行尾（内容哈希对字节敏感，CRLF 会让本地绿 CI 红）');
    }
    const b = base[f.name];
    if (b) {
      const grown = size > b * GROWTH;
      check(!grown, `${f.name.padEnd(18)} 相对基线 ${((size / b - 1) * 100).toFixed(1)}%（阈值 +10%）`);
    }
  }
  log(fail ? `\n✗ ${fail} 项超出体积预算` : '\n✓ 体积预算达标');
  return { fail, files: files.length };
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const args = process.argv.slice(2);
  const dirs = args.filter((a) => !a.startsWith('--'));
  try {
    process.exit(checkSize({ dirs: dirs.length ? dirs : undefined, writeBaseline: args.includes('--write-baseline') }).fail ? 1 : 0);
  } catch (err) {
    console.error(`✗ 体积检查无法运行：${err.message}`);
    process.exit(1);
  }
}
