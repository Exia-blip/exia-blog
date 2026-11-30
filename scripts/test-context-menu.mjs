// 自定义右键菜单回归：事件委托 / 正文门控 / 四项功能 / a11y / CSP 边界。
// 菜单是纯前端补钩子（SSR 与落库 HTML 都不动），所以只能既看钩子又看真实行为：
// 定位翻转是纯函数，从源码里抽出来在 vm 里真跑一遍，避免「静态字符串对、算法是错的」。
// 用法：node scripts/test-context-menu.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8');
const app = read('public/app.js');
const themeJs = read('public/theme.js');
const server = read('src/index.js');
const pages = ['public/post.html', 'public/index.html', 'public/editor.html'].map(read).join('\n');

const section = app.slice(app.indexOf('/* 自定义右键菜单'));
assert.ok(section.length > 500, 'app.js 里找不到右键菜单实现');

/** 按大括号配对抽函数，避免用 `[\s\S]*?\n}` 这类脆正则漏掉嵌套块。 */
function extractFn(src, name) {
  const start = src.indexOf(`function ${name}(`);
  if (start < 0) return '';
  const brace = src.indexOf('{', start);
  let depth = 0;
  for (let i = brace; i < src.length; i++) {
    if (src[i] === '{') depth++;
    else if (src[i] === '}') {
      depth--;
      if (depth === 0) return src.slice(start, i + 1);
    }
  }
  return '';
}

const cases = [];
const t = (name, fn) => cases.push([name, fn]);

// ---------- 1. 事件委托 + 正文范围门控 ----------
const onCtxMenu = extractFn(section, 'onCtxMenu');
t('contextmenu 走 document 委托，正文节点不逐个绑定', () => {
  assert.match(app, /root\.addEventListener\('contextmenu',\s*onCtxMenu\)/, '缺 contextmenu 委托');
  assert.equal((section.match(/addEventListener\('contextmenu'/g) || []).length, 1, '右键只许有一个全局监听');
  assert.ok(!/\boncontextmenu\s*=/.test(section), '不许用 DOM 内联事件属性');
});

t('只在 .md.post-body 内接管，正文外保留浏览器原生菜单', () => {
  assert.ok(onCtxMenu, '缺 onCtxMenu');
  assert.match(onCtxMenu, /closest\('\.md\.post-body'\)/, '门控必须认文章正文容器');
  assert.match(onCtxMenu, /if \(!target\?\.closest\([^)]*\)\) return;/, '门控未命中时应直接 return');
  assert.match(onCtxMenu, /e\.preventDefault\(\)/, '正文内必须拦掉原生菜单');
  assert.match(server, /class="md post-body"/, '服务端正文容器类名变了，门控会对不上');
  // 编辑器预览也是 .md，但不是正文：不该被接管
  assert.match(read('public/editor.html'), /class="preview md"/, '编辑器预览容器特征变了');
});

// ---------- 2. 四项功能 ----------
const runCtxCmd = extractFn(section, 'runCtxCmd');
t('功能一：复制链接（右键在链接上取该链接，否则取当前地址）', () => {
  assert.ok(runCtxCmd, '缺 runCtxCmd');
  assert.match(runCtxCmd, /navigator\.clipboard\.writeText\(ctxLink \|\| location\.href\)/, '复制目标不对');
  assert.ok(section.includes("['link', '复制链接']"), '缺「复制链接」菜单项');
  assert.match(onCtxMenu, /closest\('a'\)/, '未识别右键处的链接');
});

t('功能二：搜索选中文字，跳本站搜索页并编码关键词', () => {
  assert.ok(section.includes("['search', '搜索选中文字']"), '缺「搜索选中文字」菜单项');
  assert.match(runCtxCmd, /location\.href = `\/\?q=\$\{encodeURIComponent\(q\)\}`/, '搜索 URL 未编码');
  assert.match(runCtxCmd, /ctxSelection\.trim\(\)\.slice\(0, 60\)/, '空选区/超长关键词没处理');
  /* 本站没有 /search 路由：homeContext 只认 path === '/'（见 src/index.js），
     表单也是 action="/" + name="q"。跳 /search?q= 会 404，所以这里守的是真实路由。 */
  assert.match(server, /else if \(path !== '\/'\) return null;/, '搜索页路由变了，需同步菜单 URL');
  assert.match(server, /url\.searchParams\.get\('q'\)/, '服务端不再读 q 参数');
});

t('功能三：返回顶部', () => {
  assert.ok(section.includes("['top', '返回顶部']"), '缺「返回顶部」菜单项');
  assert.match(runCtxCmd, /window\.scrollTo\(\{ top: 0, behavior: 'smooth' \}\)/, '返回顶部未接平滑滚动');
});

t('功能四：切换深浅色，复用 theme.js 的 apply', () => {
  assert.ok(section.includes("['theme', '切换深浅色']"), '缺「切换深浅色」菜单项');
  assert.match(runCtxCmd, /import\('\/theme\.js'\)/, '未复用 theme.js');
  assert.match(runCtxCmd, /apply\(p\.theme, p\.mode === 'dark' \? 'light' : 'dark'\)/, '明暗切换逻辑不对');
  assert.match(runCtxCmd, /data-mode-pick=.*click\(\)/, '缺 [data-mode-pick] 兜底');
  assert.match(themeJs, /export function apply\(/, 'theme.js 不再导出 apply');
  assert.match(themeJs, /export function pref\(/, 'theme.js 不再导出 pref');
});

// ---------- 3. a11y / 关闭行为 / CSP ----------
const onCtxKeydown = extractFn(section, 'onCtxKeydown');
t('role=menu + menuitem 可键盘聚焦，方向键/Home/End 可在项间移动', () => {
  assert.match(section, /setAttribute\('role',\s*'menu'\)/, '容器缺 role=menu');
  assert.match(section, /setAttribute\('role',\s*'menuitem'\)/, '菜单项缺 role=menuitem');
  assert.match(section, /b\.tabIndex = -1/, '菜单项应可脚本聚焦但不进页面 Tab 序');
  assert.ok(onCtxKeydown, '缺 onCtxKeydown');
  assert.match(onCtxKeydown, /ArrowDown.*ArrowUp/, '缺上下键导航');
  assert.match(onCtxKeydown, /Home.*End/, '缺 Home/End 导航');
  assert.match(onCtxMenu, /querySelector\('\[role="menuitem"\]'\)\?\.focus\(\)/, '打开后未聚焦首项');
});

t('不劫持原生复制/粘贴快捷键', () => {
  assert.ok(!/ctrlKey|metaKey|altKey/.test(onCtxKeydown), '方向键处理器不应碰组合键');
  assert.ok(!/key\.toLowerCase\(\)\s*===?\s*['"][cvx]['"]/.test(onCtxKeydown), '不应拦截 C/V/X 键');
  const prevented = onCtxKeydown.match(/if \(e\.key[^\n]*\n\s*e\.preventDefault\(\)/g) || [];
  assert.equal(prevented.length, 2, '只有方向键与 Home/End 两处可以 preventDefault');
  assert.ok(prevented.every((s) => /ArrowDown|ArrowUp|Home|End/.test(s)), 'preventDefault 跑出了导航键分支');
});

t('Esc 与点击外部都关闭，Tab 不设键盘陷阱', () => {
  assert.match(section, /e\.key === 'Escape'/, '缺 Esc 关闭');
  assert.match(section, /closeCtxMenu\(true\)/, 'Esc 应把焦点还给原处');
  assert.match(section, /ctxMenu\.contains\(e\.target\)/, '点外部关闭的判断不对');
  assert.match(onCtxKeydown, /e\.key === 'Tab'/, 'Tab 应放行走出菜单');
});

t('不写内联样式/事件到 HTML 源码，样式只由 JS 动态设置', () => {
  assert.ok(!/id="ctx-menu"/.test(pages), 'HTML 源码里不应有菜单节点');
  assert.ok(!/onclick=|oncontextmenu=/.test(section), '不应有 inline 事件属性');
  assert.match(section, /style\.cssText/, '样式应像 toast() 一样由 JS 写 style');
  assert.ok(!/innerHTML/.test(section), '菜单节点应用 createElement 构建，不走 innerHTML 拼串');
});

// ---------- 4. 纯函数：定位翻转真跑一次 ----------
const posFnSrc = extractFn(app, 'contextMenuPos');
t('定位纯函数可被单独抽出执行（无 DOM 依赖）', () => {
  assert.ok(posFnSrc, '抽不到 contextMenuPos');
});

if (posFnSrc) {
  const pos = runInNewContext(`${posFnSrc}\n;contextMenuPos`, {});
  t('空间充足时贴着鼠标右下方展开', () => {
    const r = pos(100, 120, 180, 160, 1200, 800);
    assert.deepEqual({ left: r.left, top: r.top }, { left: 106, top: 126 });
  });
  t('右侧/下方空间不足时翻到另一侧，不溢出视口', () => {
    const r = pos(1150, 760, 180, 160, 1200, 800);
    assert.ok(r.left < 1150 && r.top < 760, `未翻转：${JSON.stringify(r)}`);
    assert.ok(r.left >= 8 && r.top >= 8, `越过左上边界：${JSON.stringify(r)}`);
    assert.ok(r.left + 180 <= 1200 - 8 && r.top + 160 <= 800 - 8, `越过右下边界：${JSON.stringify(r)}`);
  });
  t('左上角靠边时夹到内边距，不出现负数', () => {
    const r = pos(2, 2, 180, 160, 1200, 800);
    assert.deepEqual({ left: r.left, top: r.top }, { left: 8, top: 8 });
  });
  t('菜单比视口还大时仍落在视口内', () => {
    const r = pos(300, 300, 400, 600, 320, 480);
    assert.equal(r.left, 8);
    assert.equal(r.top, 8);
    assert.ok(Number.isFinite(r.left) && Number.isFinite(r.top));
  });
}

let pass = 0;
for (const [name, fn] of cases) {
  try {
    fn();
    pass++;
    console.log(`  ok  ${name}`);
  } catch (e) {
    console.error(`  FAIL ${name}`);
    console.error(`       ${e.message}`);
    process.exitCode = 1;
  }
}
console.log(`\ncontext-menu: ${pass}/${cases.length} 通过`);
