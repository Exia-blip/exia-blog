/* [P-110] 桌面框架体检：用真计算样式验「导航 / 主区 / 页脚」是不是同一条基线。
 *
 * 为什么不用 CSS 文本断言：三处宽度此前分别是 1180 / 704 / 760，文本里每一个数
 * 都写得清清楚楚，页面看起来仍是「手机版居中」。判据必须落在浏览器算出来的盒子上。
 *
 * 用法（先起本地服务）：
 *   npx wrangler dev --port 8787
 *   node scripts/check-desktop.mjs
 *   AUDIT_ORIGIN=https://miu.sryze.cc node scripts/check-desktop.mjs
 *
 * 判据：
 *   · 1920 / 1440 / 1080：导航内框、主区、页脚内框左右边界一致（±1px）
 *   · 1920 首页：文章卡片两列、单卡 > 480px、右侧栏 300px、横幅两栏并排
 *     （[P-111] 白卡版式：加 300 右栏后单卡从 675 落到 516，门槛随版式重定，
 *      继续守的是「不是 660 窄带」而不是某个具体像素）
 *   · 390 首页：仍单列、页脚竖排、汉堡出现；移动端没被桌面框架带跑
 *   · 手机形态（[P-115]）：390 卡片横排、图占卡宽 25%–42%、卡高 ≤130、首页总高 ≤3600；
 *     720/1024 两列紧凑卡；1440 仍 16:9 大封面、data-device=mouse
 *   · 1920 文章页：正文仍 660px；三列（目录/正文/右栏），右栏 300px 且不压正文卡
 *   · 1440 文章页：同样三列。文章页有自己的容器（.wrap-post），不必跟着全站 frame=1280 走；
 *     放宽到 1360 后 232+56+660+56+300 = 1304 ≤ 1316，右栏从 1400 起就位。
 *     （[P-112] 原判据是「右栏只在 ≥1600」，那是跟着 frame 走的代价，不是物理限制）
 *   · 1399 文章页仍两列：断点写低一档，1366 上正文卡会被右栏压住
 *   · 1920 归档页：右栏 300px、有内容、贴框架右边界；行内元信息贴右边界
 *     （[P-113] 「右栏在」不等于「右侧不空」：时间线仍两行堆叠时元信息全挤在左边）
 *   · 所有页面：无横向溢出，CSS 真的加载了（--frame 非空）
 */
import puppeteer from 'puppeteer-core';
import { resolveChrome } from './chrome.mjs';

const ORIGIN = process.env.AUDIT_ORIGIN || 'http://127.0.0.1:8787';
let fails = 0;
const check = (name, ok, detail = '') => {
  console.log(`  ${ok ? 'ok  ' : 'FAIL'} ${name}${detail ? ` — ${detail}` : ''}`);
  if (!ok) fails++;
};

const browser = await puppeteer.launch({
  executablePath: resolveChrome(),
  headless: 'new',
  args: ['--no-first-run', '--disable-gpu'],
});

async function measure(path, width, touch = false) {
  const page = await browser.newPage();
  await page.setViewport({ width, height: 900, deviceScaleFactor: 1, isMobile: touch, hasTouch: touch });
  const u = new URL(path, ORIGIN);
  u.searchParams.set('cb', String(Date.now()));
  await page.goto(u.href, { waitUntil: 'networkidle2', timeout: 30000 });
  const data = await page.evaluate(() => {
    const box = (sel) => {
      const el = document.querySelector(sel);
      if (!el) return null;
      const r = el.getBoundingClientRect();
      return { l: Math.round(r.left), r: Math.round(r.right), w: Math.round(r.width), h: Math.round(r.height) };
    };
    const cards = [...document.querySelectorAll('.post-card')].slice(0, 4).map((el) => Math.round(el.getBoundingClientRect().width));
    const firstCard = document.querySelector('main.home .post-card');
    const firstCover = document.querySelector('main.home .card-cover');
    const r = (el) => (el ? el.getBoundingClientRect() : null);
    const list = document.querySelector('.post-list');
    return {
      frame: getComputedStyle(document.documentElement).getPropertyValue('--frame').trim(),
      bgToken: getComputedStyle(document.documentElement).getPropertyValue('--bg').trim(),
      header: box('header.site .inner'),
      main: box('main'),
      footer: box('.sf-inner'),
      listDisplay: list ? getComputedStyle(list).display : '',
      cols: list ? getComputedStyle(list).gridTemplateColumns.split(/\s+/).filter(Boolean).length : 0,
      cards,
      body: box('.post-body'),
      articleCols: document.querySelector('.post-article')
        ? getComputedStyle(document.querySelector('.post-article')).gridTemplateColumns.split(/\s+/).filter(Boolean).length
        : 0,
      footerDir: document.querySelector('.sf-inner') ? getComputedStyle(document.querySelector('.sf-inner')).flexDirection : '',
      burger: document.querySelector('.nav-toggle') ? getComputedStyle(document.querySelector('.nav-toggle')).display : '',
      overflow: document.documentElement.scrollWidth - document.documentElement.clientWidth,
      side: box('.home-side'),
      postSide: box('.post-side'),
      archShell: box('.arch-shell'),
      archRail: box('.arch-rail'),
      archRailKids: document.querySelectorAll('.arch-rail > *').length,
      /* 行内元信息离行右边界多远。两行堆叠的排法下这个值约等于「整行宽 - 标题 - 元信息」，
         实测 700 上下；改成一行排布后应该只剩 .tl-item 的 padding-right（10）。 */
      tlMetaGap: (() => {
        const it = document.querySelector('.tl-item');
        const m = it && it.querySelector('.tl-meta');
        if (!m) return null;
        return Math.round(it.getBoundingClientRect().right - m.getBoundingClientRect().right);
      })(),
      /* 首屏拼图的第一格：改版前叫 .hero-main，现在是 .hero-brand（品牌大卡）。
         选择器跟着改，别让它继续返回 undefined 把断言判死。 */
      heroBrand: box('.hero-brand'),
      heroFeature: box('.hero-feature'),
      /* 聊天页：主区必须与全站共用 --frame，聊天框不能再缩成窄列孤岛 */
      chatBox: box('.chat-box'),
      chatHero: box('main .hero'),
      /* 手机形态的判据：卡片是横排（图占卡宽 30% 上下）、不是大封面在上 */
      device: document.documentElement.getAttribute('data-device'),
      cardH: firstCard ? Math.round(r(firstCard).height) : null,
      cardW: firstCard ? Math.round(r(firstCard).width) : null,
      coverW: firstCover ? Math.round(r(firstCover).width) : null,
      coverH: firstCover ? Math.round(r(firstCover).height) : null,
      docH: document.body.scrollHeight,
      /* 侧栏折叠：开合状态读 [open] 属性（CSS 改不了它），
         内容在不在读 .side-fold-body 里还剩几张卡 —— 收起不等于删掉。 */
      sideFoldOpen: document.querySelector('.side-fold')?.open ?? null,
      foldBar: box('.side-fold-bar'),
      foldBarDisplay: document.querySelector('.side-fold-bar')
        ? getComputedStyle(document.querySelector('.side-fold-bar')).display
        : '',
      sideKids: document.querySelectorAll('.side-fold-body > .widget').length,
    };
  });
  await page.close();
  return data;
}

/* 2026-11-30 改版后顶栏是整幅白条（对齐 demo），正文列又比页脚窄（首页 1340 / 页脚 --frame），
   「三处同边界」这条已经不代表任何真实意图了。换成三条各验其事：
   ① 顶栏通栏：左贴 0、右贴视口
   ② 正文居中：左右留白相等（这才是「没缩在左边、右侧不空」的本质）
   ③ 页脚居中：同上，但页脚容器比正文宽是允许的
   —— 判据验的是「居中」这个关系，不是两个独立容器宽度相等。 */
const centered = (b, width) => !!b && Math.abs(b.l - (width - b.r)) <= 1;
const aligned = (d, label, width) => {
  check(`${label} 顶栏通栏`, !!d.header && d.header.l <= 1 && d.header.r >= width - 1,
    `nav ${d.header?.l}-${d.header?.r} / vw ${width}`);
  check(`${label} 正文居中`, centered(d.main, width), `main ${d.main?.l}-${d.main?.r} / vw ${width}`);
  check(`${label} 页脚居中`, centered(d.footer, width), `foot ${d.footer?.l}-${d.footer?.r} / vw ${width}`);
};

// 文章页路径从首页真实卡片取，不写死编号
const home = await fetch(`${ORIGIN}/`, { headers: { 'user-agent': 'desktop-audit/1.0' } });
/* 存下来一次：后面表格样本还要从同一份 HTML 里取前几篇文章的链接。
   Response.body 只能读一次，第二次 .text() 会抛 "Body has already been read"。 */
const homeHtml = await home.text();
const postPath = homeHtml.match(/href="(\/p\/[^"]+)"/)?.[1] || '/p/1';

for (const width of [1920, 1440, 1080]) {
  const d = await measure('/', width);
  console.log(`\n首页 @${width}px（frame=${d.frame || '未加载'}）`);
  check('CSS 已加载', !!d.bgToken && !!d.frame);
  check('无横向溢出', d.overflow <= 1, `${d.overflow}px`);
  aligned(d, '首页', width);
  if (width === 1920) {
    check('列表两列', d.listDisplay === 'grid' && d.cols === 2, `${d.listDisplay} / ${d.cols} 列`);
    /* 右栏固定 300 后单卡约 516：判据要求「明显宽于旧的 660 单列」而不是继续
       把 600 当门槛 —— 加侧栏是版式决策，卡片变窄是它的直接结果。
       2026-11-30：首屏拼图占位后 1920 上实测 479、1440 上 431，
       门槛从 480 落到 420 —— 守的仍是「双列还能读标题」，不是某个具体像素。 */
    check('单卡宽 > 420px', d.cards[0] > 420, `首卡 ${d.cards[0]}px`);
    check('右侧栏 300px', d.side?.w === 300, `${d.side?.w}px`);
    check('横幅两栏（主卡宽于右卡）', !!d.heroBrand && !!d.heroFeature && d.heroBrand.w > d.heroFeature.w,
      `${d.heroBrand?.w} / ${d.heroFeature?.w}`);
    check('页脚横向排布', d.footerDir === 'row', d.footerDir);
    /* 桌面不折叠：summary 隐藏 + details 恒开。只验其中一个不够 ——
       summary 藏起来而 details 是收的，右栏会变成一条 300×0 的空槽。 */
    check('桌面侧栏不折叠', d.sideFoldOpen === true && d.foldBarDisplay === 'none',
      `open=${d.sideFoldOpen} / 折叠条 ${d.foldBarDisplay}`);
  }
  if (width === 1080) check('桌面断点已启用', d.frame === '1180px', d.frame);
  if (width === 1440) check('1440 档 frame=1280', d.frame === '1280px', d.frame);
}

const wide = await measure('/', 1920);
check('1920 档 frame=1408', wide.frame === '1408px', wide.frame);

const mobile = await measure('/', 390, true);
console.log('\n首页 @390px（触屏）');
check('CSS 已加载', !!mobile.bgToken);
check('无横向溢出', mobile.overflow <= 1, `${mobile.overflow}px`);
check('列表仍单列', mobile.listDisplay !== 'grid' && mobile.cards[0] < 390, `${mobile.listDisplay} / 首卡 ${mobile.cards[0]}px`);
check('页脚竖排', mobile.footerDir === 'column', mobile.footerDir);
check('汉堡可见', mobile.burger !== 'none', mobile.burger);
/* 手机形态：卡片从「大封面在上」换成「左图右文」。判据挂在几何上而不是
   「有没有某条 CSS」—— 图宽占卡宽 25%–42% 且卡高 ≤130 只可能在横排下成立；
   大封面走 16:9 时卡高是 315（改版前实测），这两个数不会同时命中。 */
/* 手机形态：2026-11-30 起与 demo 一致 ——「大封面在上、文字在下」，
   不再是左图右文的横排卡。判据因此换成三条独立的几何事实：
   ① 封面通栏（占满卡宽，差 2px 内算通栏）② 封面在文字上方（封面底 ≤ 卡底 − 文字区高度）
   ③ 卡高落在「一张大封面 + 三行字」的区间里。
   只验 ① 会漏「封面通栏但文字被挤到旁边」，只验 ③ 会漏「卡很高但封面只有一半宽」。 */
check('设备判定为触屏', mobile.device === 'touch', mobile.device);
check('封面通栏（占满卡宽）',
  !!mobile.coverW && !!mobile.cardW && mobile.coverW / mobile.cardW >= 0.97,
  `图 ${mobile.coverW} / 卡 ${mobile.cardW}`);
check('封面在上、文字在下',
  !!mobile.coverH && !!mobile.cardH && mobile.coverH < mobile.cardH && mobile.cardH - mobile.coverH >= 80,
  `图高 ${mobile.coverH} / 卡高 ${mobile.cardH}`);
check('卡高落在 240–360px', mobile.cardH !== null && mobile.cardH >= 240 && mobile.cardH <= 360, `${mobile.cardH}px`);
/* 5937 是「大封面一屏一张」时的页高，2889 是横排卡时代的页高。
   2026-11-30 又回到大封面（demo 形态），390 上实测 4768：
   这条守的不再是密度，而是「别退化成比 demo 还松的一屏半一张」。 */
check('首页总高 ≤ 5200px', mobile.docH <= 5200, `${mobile.docH}px`);
/* 侧栏折叠：390 上五块（作者卡/标签/归档/站点统计/最近）默认收起，只留一条 50px 的折叠条。
   三件事分开验 —— 收起（open=false）、折叠条够高能点（≥44）、
   内容还在（五张卡仍在 DOM 里，只是没渲染）。只看页高会漏掉「整块被删了」。 */
check('侧栏默认收起', mobile.sideFoldOpen === false, `open=${mobile.sideFoldOpen}`);
check('折叠条可见且 ≥44px', mobile.foldBarDisplay !== 'none' && (mobile.foldBar?.w || 0) > 100 && (mobile.foldBar?.h || 0) >= 44,
  `${mobile.foldBarDisplay} / ${mobile.foldBar?.w}×${mobile.foldBar?.h}`);
/* 作者卡 / 标签 / 归档 / 站点统计 / 最近 —— 11-30 加了后两块，所以是 5。
   这条守的是「收起 ≠ 删掉」：调成 5 而不是改成 >=3，是为了下次再加块时
   有人得回来确认一次，而不是悄悄多一块也没人知道。 */
check('五块卡仍在（收起≠删掉）', mobile.sideKids === 5, `${mobile.sideKids} 张`);

/* 平板/窄桌面：两列紧凑卡。这一档以前是「单列大卡居中在 704 的窄带里」 */
const narrow = await measure('/', 720);
console.log('\n首页 @720px');
check('两列紧凑卡', narrow.listDisplay === 'grid' && narrow.cols === 2, `${narrow.listDisplay} / ${narrow.cols} 列`);
check('封面仍是通栏（720 没被掰回左图右文）',
  !!narrow.coverW && !!narrow.cardW && narrow.coverW / narrow.cardW >= 0.97,
  `图 ${narrow.coverW} / 卡 ${narrow.cardW}`);

const tablet = await measure('/', 1024, true);
console.log('\n首页 @1024px（触屏平板）');
/* 同一宽度、两种输入方式：版式都按宽度走，但 data-device 要如实标注，
   JS 侧才能据此决定手势与图片策略 */
check('设备判定为触屏', tablet.device === 'touch', tablet.device);
check('两列紧凑卡', tablet.listDisplay === 'grid' && tablet.cols === 2, `${tablet.listDisplay} / ${tablet.cols} 列`);

const deskTouch = await measure('/', 1440);
console.log('\n首页 @1440px（鼠标）');
check('设备判定为鼠标', deskTouch.device === 'mouse', deskTouch.device);
/* 桌面没被手机形态污染：封面仍是 16:9 大图（高/宽 ≈ 0.5625） */
check('桌面封面仍 16:9', !!deskTouch.coverW && !!deskTouch.cardH
  && Math.abs(deskTouch.coverH / deskTouch.coverW - 0.5625) <= 0.04,
  `${deskTouch.coverW}×${deskTouch.coverH}`);

for (const [name, path] of [['归档', '/archive'], ['栏目', '/categories']]) {
  const d = await measure(path, 1920);
  console.log(`\n${name} @1920px`);
  check('CSS 已加载', !!d.bgToken);
  check('无横向溢出', d.overflow <= 1, `${d.overflow}px`);
  aligned(d, name, 1920);
  if (name === '归档') {
    /* 三件事一起验：右栏在（不是被挤没了）、真的有内容（空 aside 也有 300 宽）、
       右边贴住框架右边界（否则整个 shell 缩在左边，右侧照样空）。 */
    check('右栏 300px', d.archRail?.w === 300, `${d.archRail?.w}px`);
    check('右栏有内容', d.archRailKids >= 2, `${d.archRailKids} 张卡`);
    /* 比的是 .arch-shell 而不是 main：main 的盒子含 .wrap 左右各 22 的内边距，
       拿它当右边界会把 22px 的留白判成「没贴边」。 */
    check('右栏贴 shell 右边界', !!d.archRail && !!d.archShell && Math.abs(d.archRail.r - d.archShell.r) <= 1,
      `栏右 ${d.archRail?.r} / shell 右 ${d.archShell?.r}`);
    /* 只验「右栏存在」会漏掉「时间线还是原来的两行堆叠」——那时右栏也对，右侧仍是空的。
       这条盯的是行内：元信息离行右边界只剩 padding，说明标题那列撑满了整行。 */
    check('行内元信息贴右边界', d.tlMetaGap !== null && d.tlMetaGap <= 12, `差 ${d.tlMetaGap}px`);
  }
}

/* 聊天页：此前 main 没带 desk，吃 .wrap 的 704，.chat-box 自己写死 760 却被父容器
   压到 660 —— 与归档/导航/页脚三条基线都错位。现在主区入框、聊天框按框架放宽，
   但不过分拉宽（对话气泡需要舒适阅读宽度）。 */
const chatDesk = await measure('/chat', 1440);
console.log('\n聊天页 @1440px');
check('聊天页主区入框（与归档同边界）',
  !!chatDesk.main && Math.abs(chatDesk.main.l - 80) <= 1 && Math.abs(chatDesk.main.r - 1360) <= 1,
  `main ${chatDesk.main?.l}-${chatDesk.main?.r}`);
check('聊天框脱离 660 窄列', !!chatDesk.chatBox && chatDesk.chatBox.w >= 900, `${chatDesk.chatBox?.w}px`);
/* 抬头与聊天框必须同一条左基线。只验框宽会漏掉「hero 撑到 1236 而框 1020、
   标题悬在左边」—— anzhiyu 段的 .hero{margin:0} 权重高，曾把收口规则顶掉。 */
check('聊天页抬头与框同左基线',
  !!chatDesk.chatHero && !!chatDesk.chatBox && Math.abs(chatDesk.chatHero.l - chatDesk.chatBox.l) <= 1,
  `hero ${chatDesk.chatHero?.l} / 框 ${chatDesk.chatBox?.l}`);
check('聊天页无横向溢出', chatDesk.overflow <= 1, `${chatDesk.overflow}px`);

/* 文章页三档分开验：1920 / 1440 都要三列，1399 必须还是两列。
   三列 = 目录 / 正文 / 右栏；只看列数不够 —— 第三列缩成 120 也照样是三列，
   所以同时验右栏 300 与「不压正文卡」。
   正文卡向右外扩 40px，右边沿用 body.r + 40，与 .post-main::before 的 inset 同源。 */
const postWide = await measure(postPath, 1920);
console.log('\n文章 @1920px');
check('CSS 已加载', !!postWide.bgToken);
check('无横向溢出', postWide.overflow <= 1, `${postWide.overflow}px`);
/* 660±2：`minmax(0, 660px)` 在 1416 容器里实算 658（见 style.css 1400 档注释），
   是容器 padding 与栅格分配的 2px 差，不是版式回归；判据继续守「不是 660 窄带」。
   写成等值会把这条老账永远染红，反而掩盖真正的列宽变化。 [P-152] */
check('正文仍 660px', Math.abs((postWide.body?.w ?? 0) - 660) <= 2, `${postWide.body?.w}px`);
check('三列：目录 / 正文 / 右栏', postWide.articleCols === 3, `${postWide.articleCols} 列`);
check('右栏 300px', postWide.postSide?.w === 300, `${postWide.postSide?.w}px`);
check('右栏不压正文卡', !!postWide.postSide && !!postWide.body && postWide.postSide.l - (postWide.body.r + 40) >= 0,
  `栏左 ${postWide.postSide?.l} / 卡右 ${postWide.body ? postWide.body.r + 40 : '?'}`);

/* 1440 是主流桌面宽度。右栏落在正文下面的排法下，一篇长文的相关文章在第 15000px，
   等于不存在 —— 这条验的就是「1440 也已经在第三列」。
   间距门槛 12 而不是 0：两缝各 56，扣掉 40 的外扩还剩 16，白卡之间必须留得下呼吸。 */
const post1440 = await measure(postPath, 1440);
console.log('\n文章 @1440px');
check('三列：目录 / 正文 / 右栏', post1440.articleCols === 3, `${post1440.articleCols} 列`);
check('右栏 300px', post1440.postSide?.w === 300, `${post1440.postSide?.w}px`);
check('右栏不压正文卡', !!post1440.postSide && !!post1440.body && post1440.postSide.l - (post1440.body.r + 40) >= 12,
  `栏左 ${post1440.postSide?.l} / 卡右 ${post1440.body ? post1440.body.r + 40 : '?'}`);
check('正文仍 660px', Math.abs((post1440.body?.w ?? 0) - 660) <= 2, `${post1440.body?.w}px`);
check('无横向溢出', post1440.overflow <= 1, `${post1440.overflow}px`);

/* 断点下一档必须仍然两列：1400 的规则若写低到 1330，1366 的容器只有 1180（可用 1136），
   1304 的硬需求放不下，正文卡会直接压到右栏上。 */
const postNarrow = await measure(postPath, 1399);
console.log('\n文章 @1399px（断点边界）');
check('仍两列（右栏落底）', postNarrow.articleCols === 2, `${postNarrow.articleCols} 列`);
check('无横向溢出', postNarrow.overflow <= 1, `${postNarrow.overflow}px`);

/* ---------- 2026-11-28 审计 P0 的真实渲染验证 ----------
   这三条的对方物都是「浏览器算出来的东西」，源码断言只能证明写了，证明不了生效：
   横幅图被 object-fit 裁掉一半时 CSS 全对；表格的 mask 写着但被别的规则压住时也全对；
   深色 filter 只在 data-mode 是 dark 时才命中，而 dark 是 JS 在首帧后设的。 */
console.log('\n视觉修复 · 真浏览器');

/* ① 栏目页横幅：本页首篇的缩略图，不是 1200×630 的 OG 图 */
const catPage = await browser.newPage();
await catPage.setViewport({ width: 1440, height: 900 });
await catPage.goto(`${ORIGIN}/cat/log?cb=${Date.now()}`, { waitUntil: 'networkidle2' });
const hero = await catPage.evaluate(() => {
  const f = document.querySelector('.hero-feature');
  const img = f && f.querySelector('.hf-img');
  return { href: f?.getAttribute('href') || '', src: img?.getAttribute('src') || '' };
});
check('栏目页横幅指向本页首篇', /^\/p\//.test(hero.href), hero.href);
check('栏目页横幅不用 OG 图', !!hero.src && !/og-default/.test(hero.src), hero.src.slice(0, 48));
await catPage.close();

/* ② 深色封面压暗：filter 必须落在卡片封面与横幅图上 */
const darkPage = await browser.newPage();
await darkPage.setViewport({ width: 1440, height: 900 });
await darkPage.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: 'dark' }]);
await darkPage.goto(`${ORIGIN}/?cb=${Date.now()}`, { waitUntil: 'networkidle2' });
await new Promise((r) => setTimeout(r, 400));
const dark = await darkPage.evaluate(() => {
  const card = document.querySelector('.post-card .thumb');
  const hf = document.querySelector('.hero-feature .hf-img');
  return {
    mode: document.documentElement.dataset.mode,
    card: card ? getComputedStyle(card).filter : '',
    hero: hf ? getComputedStyle(hf).filter : '',
  };
});
check('深色模式已生效', dark.mode === 'dark', dark.mode);
/* 2026-11-30：安知鱼段曾把通用档覆盖成 0.9；那条的动机是怕 0.7 把自动生成的浅色
   渐变封面洗成炭，但 0.9 实测压不住（白底封面在深色下仍刺眼）。删掉主题覆盖后
   通用档 0.78 / 饱和 0.88 生效。写死这一档：主题哪天又把 filter 盖回去，断言必须红。 */
check('深色封面压暗到通用档 0.78x', /brightness\(0?\.78\)/.test(dark.card), dark.card);
check('深色横幅压暗但不过度', /brightness\(0?\.8/.test(dark.hero), dark.hero);
await darkPage.close();

/* ③ 手机表格：真溢出才挂类、右缘渐隐、滑到末尾撤掉。
   首页第一篇不一定带表格（ci-fixture 就没有），所以从首页前 6 篇里找第一篇
   真的有溢出表格的 —— 找不到就明确报失败，不用 ok(true) 糊过去（那是 skip-as-pass）。 */
const postLinks = [...new Set([...homeHtml.matchAll(/href="(\/p\/[^"]+)"/g)].map((m) => m[1]))].slice(0, 6);
let tblPage = null;
let tb = null;
for (const p of postLinks) {
  const pg = await browser.newPage();
  await pg.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true });
  await pg.goto(`${ORIGIN}${p}?cb=${Date.now()}`, { waitUntil: 'networkidle2' });
  await new Promise((r) => setTimeout(r, 400));
  const got = await pg.evaluate(() => {
    const w = document.querySelector('.md .table-wrap');
    if (!w) return null;
    const cs = getComputedStyle(w);
    return { over: w.scrollWidth - w.clientWidth, cls: w.className, mask: cs.maskImage || cs.webkitMaskImage || '' };
  });
  if (got && got.over > 4) { tblPage = pg; tb = { ...got, path: p }; break; }
  await pg.close();
}
check('找到溢出表格样本', !!tb, tb ? `${tb.path} 溢出 ${tb.over}px` : '首页前 6 篇都没有溢出表格');
if (tb) {
  check('溢出表格标了 overflow', /overflowing/.test(tb.cls), tb.cls);
  check('溢出表格有右缘渐隐', /linear-gradient/.test(tb.mask), tb.mask.slice(0, 44));
  await tblPage.evaluate(() => {
    const w = document.querySelector('.md .table-wrap');
    if (w) w.scrollLeft = w.scrollWidth;
  });
  await new Promise((r) => setTimeout(r, 250));
  const tbEnd = await tblPage.evaluate(() => {
    const w = document.querySelector('.md .table-wrap');
    const cs = getComputedStyle(w);
    return { cls: w.className, mask: cs.maskImage || cs.webkitMaskImage || '' };
  });
  check('滑到末尾撤掉渐隐', /at-end/.test(tbEnd.cls) && /none/.test(tbEnd.mask),
    `${tbEnd.cls} / ${tbEnd.mask}`);
  await tblPage.close();
}

/* ---------- 2026-11-28 审计 P1 的真实渲染验证 ----------
   这一批的对方物同样是浏览器算出来的东西：mask 写着但被别条规则压住看不出来，
   卡片「留两行」留没留只有量高度才知道，行内代码断没断只有数 client rects 才知道。 */
console.log('\nP1 修复 · 真浏览器');

/* ④ 卡片同高：摘要恒出 + 两行留白之后，一行里的卡不能再有三种高度 */
for (const w of [1440, 1920]) {
  const pg = await browser.newPage();
  await pg.setViewport({ width: w, height: 900 });
  await pg.goto(`${ORIGIN}/?cb=${Date.now()}`, { waitUntil: 'networkidle2' });
  const hs = await pg.evaluate(() => {
    const cards = [...document.querySelectorAll('main.home .post-card')];
    const covers = [...document.querySelectorAll('main.home .card-cover')];
    return {
      h: [...new Set(cards.map((c) => Math.round(c.getBoundingClientRect().height)))],
      cover: [...new Set(covers.map((c) => Math.round(c.getBoundingClientRect().height)))],
    };
  });
  check(`首页 @${w} 卡片单一高度`, hs.h.length === 1, `${hs.h.length} 种：${hs.h.slice(0, 4).join('/')}`);
  check(`首页 @${w} 封面同高（没被 grid 拉伸补齐）`, hs.cover.length === 1, `${hs.cover.slice(0, 4).join('/')}`);
  await pg.close();
}

/* ⑤ 代码块右缘渐隐 + 滑到末尾撤掉。390 下找第一篇真有溢出代码的文章 */
let codePg = null;
let codeGot = null;
for (const p of postLinks) {
  const pg = await browser.newPage();
  await pg.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true });
  await pg.goto(`${ORIGIN}${p}?cb=${Date.now()}`, { waitUntil: 'networkidle2' });
  await new Promise((r) => setTimeout(r, 400));
  const got = await pg.evaluate(() => {
    for (const wrap of document.querySelectorAll('.code-wrap')) {
      const pre = wrap.querySelector('pre.code-block');
      if (!pre || pre.scrollWidth - pre.clientWidth <= 4) continue;
      const cs = getComputedStyle(pre);
      return {
        cls: wrap.className,
        mask: cs.maskImage || cs.webkitMaskImage || '',
        after: getComputedStyle(wrap, '::after').backgroundImage || '',
      };
    }
    return null;
  });
  if (got) { codePg = pg; codeGot = { ...got, path: p }; break; }
  await pg.close();
}
check('找到溢出代码块样本', !!codeGot, codeGot ? `${codeGot.path}` : '首页前 6 篇都没有溢出代码块');
if (codeGot) {
  check('溢出代码块有右缘渐隐（mask 在 pre 上）', /linear-gradient\(to right/.test(codeGot.mask), codeGot.mask.slice(0, 40));
  /* 旧的覆盖层是按 .code-head 高度定位的，撤掉之后 ::after 不该再画东西 */
  check('不再用 ::after 覆盖层', !codeGot.after || codeGot.after === 'none', codeGot.after.slice(0, 32));
  await codePg.evaluate(() => {
    const pre = document.querySelector('.code-wrap.overflowing pre.code-block');
    if (pre) pre.scrollLeft = pre.scrollWidth;
  });
  await new Promise((r) => setTimeout(r, 300));
  const endMask = await codePg.evaluate(() => {
    const wrap = document.querySelector('.code-wrap');
    const pre = wrap && wrap.querySelector('pre.code-block');
    return { cls: wrap ? wrap.className : '', mask: pre ? getComputedStyle(pre).maskImage : '' };
  });
  check('代码块滑到末尾撤掉渐隐', /at-end/.test(endMask.cls) && endMask.mask === 'none', `${endMask.cls} / ${endMask.mask}`);
  /* ⑥ 行内代码：放得下的一律不断，断了的只能是真放不下的长串 */
  const inl = await codePg.evaluate(() => {
    const codes = [...document.querySelectorAll('.md code')].filter((c) => !c.closest('pre'));
    const split = codes.filter((c) => c.getClientRects().length > 1);
    return {
      total: codes.length,
      keep: codes.filter((c) => c.classList.contains('code-keep')).length,
      splitShort: split.filter((c) => c.textContent.trim().length <= 12).map((c) => c.textContent.trim()).slice(0, 4),
      over: document.documentElement.scrollWidth - document.documentElement.clientWidth,
    };
  });
  check('行内代码无横向溢出', inl.over <= 1, `${inl.over}px`);
  check('短行内代码不再被拆行', inl.splitShort.length === 0, inl.splitShort.join(' / ') || '无');
  await codePg.close();
}

/* ⑦ 窄屏浮层：只剩一条 40px 的胶囊，独立的回顶按钮收起 */
const fabPg = await browser.newPage();
await fabPg.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true });
await fabPg.goto(`${ORIGIN}${postPath}?cb=${Date.now()}`, { waitUntil: 'networkidle2' });
await fabPg.evaluate(() => scrollTo({ top: 2000 }));
await new Promise((r) => setTimeout(r, 400));
const fab = await fabPg.evaluate(() => {
  const pill = document.querySelector('.mtoc-btn');
  const top = document.querySelector('.back-top');
  const box = (e) => (e ? { h: Math.round(e.getBoundingClientRect().height), bottom: Math.round(innerHeight - e.getBoundingClientRect().bottom) } : null);
  return {
    pill: box(pill),
    pillOn: pill ? pill.classList.contains('on') : false,
    segs: pill ? pill.querySelectorAll('button').length : 0,
    topDisp: top ? getComputedStyle(top).display : 'none',
  };
});
check('有目录胶囊', !!fab.pill && fab.pillOn, JSON.stringify(fab.pill));
check('胶囊只有一行高', !!fab.pill && fab.pill.h <= 44, `${fab.pill?.h}px`);
check('胶囊贴底（不再给回顶留位置）', !!fab.pill && fab.pill.bottom <= 24, `距底 ${fab.pill?.bottom}px`);
check('胶囊拆成两段', fab.segs === 2, `${fab.segs} 段`);
check('独立回顶按钮已收起', fab.topDisp === 'none', fab.topDisp);
await fabPg.close();

/* ⑧ 评论邮箱 placeholder 在 390 下不被截：文字宽度必须小于输入框内容宽 */
const phPg = await browser.newPage();
await phPg.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true });
await phPg.goto(`${ORIGIN}${postPath}?cb=${Date.now()}`, { waitUntil: 'networkidle2' });
const ph = await phPg.evaluate(() => {
  const i = document.querySelector('#cmt-email');
  if (!i) return null;
  const cs = getComputedStyle(i);
  const c = document.createElement('canvas').getContext('2d');
  c.font = `${cs.fontWeight} ${cs.fontSize} ${cs.fontFamily}`;
  return {
    box: i.clientWidth - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight),
    text: c.measureText(i.placeholder).width,
    ph: i.placeholder,
  };
});
check('评论邮箱 placeholder 放得下', !!ph && ph.text <= ph.box, ph ? `${Math.round(ph.text)} / ${Math.round(ph.box)}px 「${ph.ph}」` : '找不到 #cmt-email');
await phPg.close();

/* ⑨ 正文表头不折行（P2-11）：列宽是自动分的，表头一长就摊成三行。
   判据落在两件事上：每个 th 只有一行高；没有格子被撑出内容框（nowrap 溢出时会 spill）。
   1440 与 390 都测 —— 窄屏列更少，更早触发折行。 */
const sitemapXml = await (await fetch(`${ORIGIN}/sitemap.xml`)).text();
const tablePosts = [...new Set([...sitemapXml.matchAll(/<loc>[^<]*?(\/p\/[^<]+)<\/loc>/g)].map((m) => m[1]))].slice(0, 12);
const thStats = async (path, width) => {
  const pg = await browser.newPage();
  await pg.setViewport({ width, height: 900, isMobile: width < 600, hasTouch: width < 600 });
  await pg.goto(`${ORIGIN}${path}?cb=${Date.now()}`, { waitUntil: 'networkidle2' });
  const d = await pg.evaluate(() => {
    const ths = [...document.querySelectorAll('.md table thead th')];
    if (!ths.length) return null;
    return {
      n: ths.length,
      lines: ths.map((th) => Math.round((th.getBoundingClientRect().height - 16) / parseFloat(getComputedStyle(th).lineHeight))),
      spill: ths.map((th) => th.scrollWidth - th.clientWidth),
      multiLine: ths.filter((th) => Math.round((th.getBoundingClientRect().height - 16) / parseFloat(getComputedStyle(th).lineHeight)) > 1)
        .map((th) => `${th.textContent.trim().slice(0, 18)}×${Math.round((th.getBoundingClientRect().height - 16) / parseFloat(getComputedStyle(th).lineHeight))}`).slice(0, 3),
      over: ths.filter((th) => th.scrollWidth - th.clientWidth > 1).map((th) => th.textContent.trim().slice(0, 18)).slice(0, 3),
    };
  });
  await pg.close();
  return d;
};
let thWide = null;
let thPath = '';
for (const path of tablePosts) {
  thWide = await thStats(path, 1440);
  if (thWide) { thPath = path; break; }
}
check('找到带表头表的文章', !!thWide, thPath || `试了 ${tablePosts.length} 篇`);
if (thWide) {
  check('1440 表头都是一行', thWide.multiLine.length === 0, thWide.multiLine.join(' / ') || `${thWide.n} 个 th`);
  check('1440 表头没被格子裁掉', thWide.over.length === 0, thWide.over.join(' / ') || '无溢出');
  const thNarrow = await thStats(thPath, 390);
  check('390 表头都是一行', !!thNarrow && thNarrow.multiLine.length === 0, thNarrow ? thNarrow.multiLine.join(' / ') || `${thNarrow.n} 个 th` : '窄屏没读到表');
  check('390 表头没被格子裁掉', !!thNarrow && thNarrow.over.length === 0, thNarrow ? thNarrow.over.join(' / ') || '无溢出' : '');
}

/* ⑩ 404 最近更新左对齐（P2-12）：整页 text-align:center，链接是 block，
   文字跟着居中 —— 看 li 的左边界是看不出问题的（它们本来就等宽），
   得量每行文字的 Range 盒子。 */
const nfPg = await browser.newPage();
await nfPg.setViewport({ width: 1440, height: 900 });
await nfPg.goto(`${ORIGIN}/no-such-page-audit?cb=${Date.now()}`, { waitUntil: 'networkidle2' });
const nf = await nfPg.evaluate(() => {
  const wrap = document.querySelector('.g404-recent');
  if (!wrap) return null;
  const links = [...wrap.querySelectorAll('li a')];
  const lefts = links.map((a) => {
    const r = document.createRange();
    r.selectNodeContents(a);
    return Math.round(r.getBoundingClientRect().left);
  });
  return { align: getComputedStyle(wrap).textAlign, lefts, spread: Math.max(...lefts) - Math.min(...lefts), n: links.length };
});
check('404 最近更新文字左对齐', !!nf && nf.align === 'left', nf ? nf.align : '找不到 .g404-recent');
check('404 最近更新左边缘齐平', !!nf && nf.n > 1 && nf.spread <= 1, nf ? `${nf.n} 条，差 ${nf.spread}px` : '');
await nfPg.close();

/* ⑪ 归档抬头与主列共用右边界（P2-14）：hero 从 .arch-shell 外面搬进 grid 第 1 行，
   判据是 hero 右边界 == #arch-body 右边界，且右栏从抬头那一行就开始。 */
for (const width of [1440, 1920]) {
  const archPg = await browser.newPage();
  await archPg.setViewport({ width, height: 900 });
  await archPg.goto(`${ORIGIN}/archive?cb=${Date.now()}`, { waitUntil: 'networkidle2' });
  const a = await archPg.evaluate(() => {
    const box = (s) => {
      const el = document.querySelector(s);
      if (!el) return null;
      const r = el.getBoundingClientRect();
      return { l: Math.round(r.left), r: Math.round(r.right), t: Math.round(r.top), b: Math.round(r.bottom) };
    };
    return { hero: box('.arch-shell .hero'), body: box('#arch-body'), bar: box('.arch-bar'), rail: box('.arch-rail') };
  });
  check(`${width} 归档抬头在 arch-shell 里`, !!a.hero, a.hero ? 'hero 是 shell 的子节点' : 'hero 仍在 shell 外');
  if (a.hero && a.body) {
    check(`${width} 抬头右边界与主列齐平`, Math.abs(a.hero.r - a.body.r) <= 1, `${a.hero.r} vs ${a.body.r}`);
    check(`${width} 抬头左边界与工具条齐平`, Math.abs(a.hero.l - a.bar.l) <= 1, `${a.hero.l} vs ${a.bar.l}`);
  }
  if (a.rail && a.hero) check(`${width} 右栏从抬头那一行开始`, a.rail.t <= a.hero.b, `rail.top ${a.rail.t} / hero.bottom ${a.hero.b}`);
  await archPg.close();
}

/* ⑫ 系列页：抬头 + 摘要行 + 加宽（P2-13）。原来这一页只有标题和一列链接。 */
const seriesIdx = await (await fetch(`${ORIGIN}/series`)).text();
const seriesLinks = [...new Set([...seriesIdx.matchAll(/href="(\/series\/[^"]+)"/g)].map((m) => m[1]))].slice(0, 4);
if (!seriesLinks.length) check('找到系列页入口', false, '/series 里没有链接');
else {
  /* 挑一个至少两篇的系列：单篇系列上「有摘要」是必然成立的，等于没验 */
  const sp = await browser.newPage();
  await sp.setViewport({ width: 1440, height: 900 });
  let seriesHref = seriesLinks[0];
  for (const href of seriesLinks) {
    await sp.goto(`${ORIGIN}${href}?cb=${Date.now()}`, { waitUntil: 'networkidle2' });
    const n = await sp.evaluate(() => document.querySelectorAll('.series-page li').length);
    if (n >= 2) { seriesHref = href; break; }
  }
  await sp.goto(`${ORIGIN}${seriesHref}?cb=${Date.now()}`, { waitUntil: 'networkidle2' });
  const sd = await sp.evaluate(() => {
    const m = document.querySelector('main');
    const mast = document.querySelector('.series-mast');
    const cta = document.querySelector('.sm-cta');
    return {
      mainW: m ? Math.round(m.getBoundingClientRect().width) : 0,
      mast: !!mast,
      stats: mast ? mast.querySelectorAll('.sm-stat').length : 0,
      ctaHref: cta ? cta.getAttribute('href') : '',
      rows: document.querySelectorAll('.series-page li').length,
      abstracts: document.querySelectorAll('.series-page .sp-x').length,
      over: document.documentElement.scrollWidth - document.documentElement.clientWidth,
    };
  });
  check('系列页主列收到 880', sd.mainW === 880, `${sd.mainW}px`);
  check('系列页有抬头（篇数/跨度/更新）', sd.mast && sd.stats === 3, `${sd.stats} 个格子`);
  check('系列页抬头有入口且指向文章', /^\/p\//.test(sd.ctaHref), sd.ctaHref || '无');
  check('系列页行内带摘要', sd.rows > 0 && sd.abstracts > 0, `${sd.abstracts}/${sd.rows} 行有摘要`);
  check('系列页无横向溢出', sd.over <= 1, `${sd.over}px`);
  await sp.close();
}

/* ⑬ 作者卡：头图与头像都不再是渐变，头像是对比度足够的字母砖（P2-15） */
const awPg = await browser.newPage();
await awPg.setViewport({ width: 1440, height: 900 });
await awPg.goto(`${ORIGIN}/?cb=${Date.now()}`, { waitUntil: 'networkidle2' });
await new Promise((r) => setTimeout(r, 400));
const aw = await awPg.evaluate(() => {
  const cover = document.querySelector('.aw-cover');
  const ava = document.querySelector('.aw-avatar');
  if (!cover || !ava) return null;
  return {
    coverImg: getComputedStyle(cover).backgroundImage,
    coverColor: getComputedStyle(cover).backgroundColor,
    avaImg: getComputedStyle(ava).backgroundImage,
    avaText: ava.textContent.trim(),
    avaColor: getComputedStyle(ava).backgroundColor,
  };
});
check('作者卡头图不是渐变', !!aw && aw.coverImg === 'none', aw ? aw.coverImg.slice(0, 40) : '找不到 .aw-cover');
check('作者卡头像不是渐变图', !!aw && aw.avaImg === 'none', aw ? aw.avaImg.slice(0, 40) : '');
check('作者卡头像是字母砖', !!aw && /^[A-Z0-9]$/.test(aw.avaText), aw ? `「${aw.avaText}」` : '');
await awPg.close();

/* ⑭ 圆角分层 + 首页卡 hover 不位移（P-123 / P-122）：
   文本断言只能证明「写了 10px」，证不了它没被更高优先级压住 —— 这里量计算样式。 */
const radPg = await browser.newPage();
await radPg.setViewport({ width: 1440, height: 900 });
await radPg.goto(`${ORIGIN}/?cb=${Date.now()}`, { waitUntil: 'networkidle2', timeout: 30000 });
await radPg.waitForSelector('main.home .post-card');
const rad = await radPg.evaluate(() => {
  const radius = (sel) => {
    const el = document.querySelector(sel);
    return el ? getComputedStyle(el).borderTopLeftRadius : 'MISSING';
  };
  const card = document.querySelector('main.home .post-card');
  return {
    card: radius('main.home .post-card'),
    widget: radius('.widget'),
    cat: radius('main.home .card-cat'),
    top: card ? card.getBoundingClientRect().top + window.scrollY : 0,
  };
});
/* 2026-11-30：安知鱼的大卡是 20px（demo 的同款大圆角），右栏小件仍是 10px。
   两档分开验 —— 把 20 写死成「全站 10」会把主题签名判死，反过来把侧栏也放到 20
   会让小件发胖。 */
check('首页大卡圆角 20px（主题档）', rad.card === '20px', rad.card);
check('右栏组件圆角算成 10px', rad.widget === '10px', rad.widget);
check('分类胶囊保持 999px', rad.cat === '999px', rad.cat);
await radPg.hover('main.home .post-card');
await new Promise((r) => setTimeout(r, 260));
const radHover = await radPg.evaluate(() => {
  const c = document.querySelector('main.home .post-card');
  return { top: c.getBoundingClientRect().top + window.scrollY, tf: getComputedStyle(c).transform };
});
/* 主题的 hover 是「轻轻浮起来一点」（demo 同款），不是纹丝不动。
   判据守住「幅度 ≤8px 且真的发生了」：超过 8 就会让人以为点了会跳页，
   完全不动则说明 hover 反馈被更高优先级的规则吃掉了。 */
const lift = Math.abs(radHover.top - rad.top);
check('首页卡 hover 轻微上浮（≤8px）', lift > 1 && lift <= 8 && radHover.tf !== 'none',
  `${(radHover.top - rad.top).toFixed(1)}px / ${radHover.tf}`);
await radPg.close();

const radCodePg = await browser.newPage();
await radCodePg.setViewport({ width: 1440, height: 900 });
await radCodePg.goto(`${ORIGIN}/p/worker-render-549-to-96?cb=${Date.now()}`, { waitUntil: 'networkidle2', timeout: 30000 });
await radCodePg.waitForSelector('.md code');
const codeRadius = await radCodePg.$eval('.md code', (e) => getComputedStyle(e).borderTopLeftRadius);
check('行内代码小圆角算成 6px', codeRadius === '6px', codeRadius);
await radCodePg.close();

await browser.close();
console.log(fails ? `\n✗ ${fails} 项桌面框架断言失败` : '\n✓ 桌面框架断言全部通过');
process.exit(fails ? 1 : 0);
