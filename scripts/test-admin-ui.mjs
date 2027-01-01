// 后台 UI/交互第一批守门：提交防重复锁、统计表格斑马纹、就近表单报错、预览单向滚动同步。
// 全是后台钩子，靠静态接线锁定；同时守住读者侧零污染（post/index/app/md 不出现同名类）。
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const editor = readFileSync('public/editor.html', 'utf8');
const stats = readFileSync('src/stats.js', 'utf8');
const css = readFileSync('public/style.css', 'utf8');
const post = readFileSync('public/post.html', 'utf8');
const index = readFileSync('public/index.html', 'utf8');
const app = readFileSync('public/app.js', 'utf8');
const md = readFileSync('public/md.js', 'utf8');

let pass = 0;
const ok = (n) => { pass++; console.log(`  ok  ${n}`); };

// ① 提交防重复锁：saving 在途置灰 + 文案切换，finally 必解锁，复用 .btn:disabled
assert.match(editor, /function setSaveBusy\(busy, manual = true\)/, '缺 setSaveBusy 或没区分手动/自动');
assert.match(editor, /saveBtn\.disabled = busy/, '置灰未接 disabled');
assert.match(editor, /manual \? '发布中…' : '保存中…'/, '两条文案必须都可达（旧写法 SAVE_LABEL 恒为「发布」，保存中…是死代码）');
assert.ok(!/SAVE_LABEL\.includes\('发布'\)/.test(editor), '不应残留恒真的按钮文案判断');
assert.match(editor, /setSaveBusy\(true, manual\)/, '在途未把 manual 传进状态切换');
assert.match(editor, /if \(d\.saving\) \{ d\.queued = true; return; \}/, '在途重复保存未排队（直接 return 会丢掉这次改动）');
assert.match(editor, /setSaveBusy\(false\)[\s\S]{0,40}\/\/ 成功 \/ 报错都解锁/, 'finally 未解锁');
assert.ok(css.includes('.btn:disabled'), '应复用现有 .btn:disabled 样式');
ok('① 提交防重复锁：上锁/解锁/双文案/在途拦截齐全');

// ② 统计表格斑马纹 + hover：只作用 tbody tr，表头不参与，色值走 --bg-soft
assert.match(stats, /tbody tr:nth-child\(even\)\{background:color-mix\(in srgb,var\(--bg-soft\)/, '斑马纹缺失或未走主题变量');
assert.match(stats, /tbody tr:hover\{background:var\(--bg-soft\)\}/, 'hover 高亮缺失');
assert.ok(!/thead tr:nth-child/.test(stats), '表头不应参与斑马纹');
assert.match(stats, /if \(!rows\.length\) return '<p class="empty">/, '空数据应是 <p> 无 tr');
ok('② 统计表格斑马纹 + hover：作用域正确，空态自然无样式');

// ③ 就近表单报错：槽位 + show/clear 接线 + 空值改内联 + 输入清错 + 无槽位回落 toast
assert.ok(editor.includes('id="site-name-error"'), '站点名缺 .field-error 槽位');
assert.match(editor, /function showFieldError\(inputId, msg\)/, '缺 showFieldError');
assert.match(editor, /if \(!slot\) \{ toast\(msg\)/, '无槽位应回落 toast');
assert.match(editor, /function clearFieldError\(inputId\)/, '缺 clearFieldError');
assert.match(editor, /if \(!name\) \{ showFieldError\('site-name'/, '站点名空值未改内联');
assert.match(editor, /addEventListener\('input', \(\) => clearFieldError\('site-name'\)\)/, '输入未清旧错');
assert.match(css, /\.field-error \{[^}]*color: var\(--red\)/, '报错色未走 --red');
assert.match(css, /input\.invalid, textarea\.invalid \{[^}]*border-color: var\(--red\)/, '红边未走 --red');
ok('③ 就近表单报错：槽位/接线/清错/回落齐全');

// ④ 单向滚动同步：开关默认关、比例映射、只监听编辑区、80ms 防抖、localStorage、resize
assert.ok(editor.includes('id="sync-scroll"'), '缺同步滚动开关');
assert.match(editor, /const KEY = 'ed:sync-scroll'/, '未定义本地偏好键');
assert.match(editor, /localStorage\.getItem\(KEY\)/, '未读取本地偏好');
assert.match(editor, /localStorage\.setItem\(KEY, enabled\(\) \? '1' : '0'\)/, '偏好未持久化');
// Monaco 就绪后编辑器不再是 textarea：滚动量走 metrics() 统一取，再按比例写预览
assert.match(editor, /previewEl\.scrollTop = \(src\.top \/ src\.max\) \* dstMax/, '未按滚动比例映射');
assert.match(editor, /monaco\.onDidScrollChange/, 'Monaco 的滚动没接上同步');
assert.match(editor, /inputEl\.addEventListener\('scroll'/, '只应监听编辑区');
assert.ok(!/previewEl\.addEventListener\('scroll'/.test(editor), '禁止回拉预览造成死循环');
assert.match(editor, /setTimeout\(sync, 80\)/, '缺 80ms 防抖');
assert.match(editor, /if \(src\.max <= 0 \|\| dstMax <= 0\) return/, '短内容不触发');
assert.match(editor, /addEventListener\('resize'/, 'resize 未重算');
assert.match(css, /\.ed-panes\.sync-on \.pane \{ display: flex/, '双栏并排样式缺失');
ok('④ 单向滚动同步：比例映射/防抖/禁回拉/本地偏好/双栏齐全');

// 读者侧零污染：新类名只在后台文件出现，前台三件套不得含同名钩子
const readerSources = post + index + app + md;
for (const cls of ['ed-sync', 'sync-on', 'field-error', 'site-name-error', 'setSaveBusy', 'ed:sync-scroll']) {
  assert.ok(!readerSources.includes(cls), `读者侧出现后台钩子 ${cls}`);
}
ok('读者侧零污染：post/index/app/md 无后台同名钩子');

// ===== 第二批：标签去重计数 / 占位文案 / 窄屏导航过渡 / 空状态文案 =====
// ⑤ 标签去重计数：分母=落库上限 8（taxonomy normalizeTags limit=8），超建议 4 给弱提示、不阻断
assert.match(editor, /const dedupeTags = \(md\) => \[\.\.\.new Set\(extractTags\(md\)\.map\(\(t\) => t\.toLowerCase\(\)\)\)\]/,
  '缺 dedupeTags 去重（小写后去重，防 #Worker/#worker 撞车）');
assert.ok((editor.match(/dedupeTags\(md\)/g) || []).length >= 2, '标签预览与发布自检都应用同一去重口径');
assert.ok(!/const tags = extractTags\(md\)\.map/.test(editor), '不应残留未去重的旧直接赋值');
assert.match(editor, /id="tag-count"/, '标签计数槽位缺失');
assert.match(editor, /const TAG_STORE_MAX = 8/, '分母应为服务端落库上限 8');
assert.match(editor, /const TAG_SUGGEST = 4/, '写作建议阈值应为 4');
assert.match(editor, /\$\{tags\.length\}\/\$\{TAG_STORE_MAX\}/, '计数应为 N/8 格式');
assert.match(editor, /classList\.toggle\('warn', tags\.length > TAG_SUGGEST\)/, '超过建议应标 warn 弱提示');
assert.match(css, /\.ed-tag-count\.warn \{[^}]*var\(--red\)/, '弱提示色未走 --red');
assert.ok(!/\.ed-tag-count\.over/.test(css), '不应残留旧的 .over 强告警样式');
ok('⑤ 标签计数：分母 8/建议 4/warn 弱提示，不阻断');

// ⑥ 占位文案：标题/站点名标必填，摘要/别名/系列/站点描述标可选，不改校验
assert.ok(editor.includes('placeholder="标题（必填）"'), '标题应标必填');
assert.ok(editor.includes('placeholder="必填 · 例如 Exia Blog"'), '站点名应标必填');
for (const p of ['可选，用于RSS和预览', '可选 · 自动生成，建议英文，不可中文', '可选 · 如 自建博客实录', '可选 · 一句话介绍这个站点']) {
  assert.ok(editor.includes(`placeholder="${p}"`), `缺可选标注占位：${p}`);
}
ok('⑥ 占位文案：标题/站点名必填，摘要/别名/系列/站点描述可选');

// ⑦ 窄屏后台导航淡入：absolute + visibility/opacity/translateY，不碰读者侧 nav.top
assert.match(css, /\.admin-nav-wrap \{[\s\S]{0,400}?opacity: 0; visibility: hidden; transform: translateY\(-6px\)/,
  '窄屏后台导航隐藏态缺 opacity/visibility/translateY');
assert.match(css, /\.nav-cb:checked ~ \.admin-nav-wrap \{[\s\S]{0,120}?opacity: 1; visibility: visible/,
  '展开态未恢复可见');
assert.match(css, /\.admin-nav-wrap \{[^}]*transition: opacity \.15s/, '缺 0.15s 过渡');
assert.ok(/@media \(prefers-reduced-motion: reduce\) \{[\s\S]{0,120}?\.admin-nav-wrap \{ transition: none/.test(css),
  '缺 reduced-motion 降级');
assert.ok(!/nav\.top[\s\S]{0,200}?translateY\(-6px\)/.test(css), '不应改动读者侧 nav.top 抽屉');
ok('⑦ 窄屏后台导航淡入：visibility/opacity/位移过渡 + reduced-motion，读者侧未碰');

// ⑧ 空状态文案：报告指定三处文案，无图片
assert.ok(editor.includes('empty-hint') && editor.includes('还没有文章——从上方标题开始写第一篇'), '文章列表空态文案未改');
assert.match(css, /\.cat-list > \.empty-hint \{[^}]*var\(--muted\)/, '空态样式未限定 .cat-list 或未走主题变量');
assert.ok(!/<img|background-image|url\(/.test(editor.match(/<span class="empty-hint">[\s\S]*?<\/span>/)?.[0] || ''), '空态不应引入图片');
assert.ok(stats.includes('还没有记录，有访客访问后会显示在这里'), '统计表空态文案未改');
assert.ok(stats.includes('近 14 天还没有访问记录'), '趋势图空态文案未改');
ok('⑧ 空状态文案：三处友好引导，无图片');

// 读者侧零污染（第二批新类名）
for (const cls of ['ed-tag-count', 'empty-hint', 'dedupeTags', 'TAG_STORE_MAX', 'TAG_SUGGEST']) {
  assert.ok(!readerSources.includes(cls), `读者侧出现后台钩子 ${cls}`);
}
ok('第二批读者侧零污染：新类名不进 post/index/app/md');

/* ⑨ 后台页样式表必须版本化：admin/stats 是 html() 直出、没有 <!--THEME--> 占位，
   不过 stampAssets。裸 /style.css 会按 max-age=300 + stale-while-revalidate 缓存，
   部署后登录进后台 5 分钟内看到的是旧样式（前台带 ?v=，一年 immutable，没这问题）。
   守两件事：后台壳与统计页都走 styleCssLink()，且它产出 ?v= + integrity。 */
const adminUi = readFileSync('src/admin-ui.js', 'utf8');
assert.match(adminUi, /export function styleCssLink\(\)/, '缺 styleCssLink helper');
assert.match(adminUi, /href="\/style\.css\?v=\$\{h\.v\}" integrity="\$\{h\.i\}"/, 'styleCssLink 未同时挂 ?v= 与 integrity');
assert.ok(/\$\{styleCssLink\(\)\}/.test(adminUi), 'renderAdminShell 未用 styleCssLink');
assert.ok(/\$\{styleCssLink\(\)\}/.test(stats), '统计页未用 styleCssLink');
/* 反例：这三处不许再出现裸引用。admin-ui 连「缺哈希时的兜底裸链接」都不许留——
   兜底正好把这条规则要防的坑留在了代码里（build:sri 没跑时装死，线上继续吐旧样式）。 */
assert.ok(!/<link rel="stylesheet" href="\/style\.css">/.test(adminUi), 'admin-ui 仍有裸 /style.css（含兜底分支）');
assert.ok(!/<link rel="stylesheet" href="\/style\.css">/.test(stats), '统计页仍有裸 /style.css');
assert.match(adminUi, /throw new Error\('ASSET_HASH\["style\.css"\] 缺失/, 'styleCssLink 缺哈希时未抛错');
ok('⑨ 后台/统计页样式表版本化（?v= + integrity），不吃 5 分钟旧缓存');

// ⑩ 编辑器工具条分组 + 字号层级（阶段 C）
assert.equal((editor.match(/<span class="ed-sep" aria-hidden="true"><\/span>/g) || []).length, 4, '工具条应有 4 处分组分隔');
assert.equal((editor.match(/data-cmd="/g) || []).length, 12, '工具条命令按钮数量变了');
assert.equal((editor.match(/data-cmd="[a-z]+"[^>]*aria-label="/g) || []).length, 12, '工具按钮都应有 aria-label');
assert.match(css, /\.ed-tools \{[^}]*margin-left: auto[^}]*border: 1px solid var\(--line\)[^}]*background: var\(--card\)/, '工具条未收成右侧卡槽');
assert.match(css, /\.ed-sep \{[^}]*width: 1px; height: 16px;[^}]*background: var\(--line\)/, '分组竖线缺失');
assert.match(css, /\.ed-tools button:focus-visible \{[^}]*outline: 2px solid var\(--accent\)/, '工具按钮缺键盘焦点环');
assert.match(css, /@media \(max-width: 1060px\) \{[\s\S]*?\.ed-tools \{[^}]*overflow-x: auto[^}]*width: 100%; margin-left: 0/, '≤1060 工具条未折成两行独占横滚');
assert.match(css, /\.ed-tab \{[^}]*white-space: nowrap/, '标签页文字会被挤到竖排');
// ⑪ 工具条收起/展开：按钮、收起态、窄屏自动切换
assert.match(editor, /<button[^>]*class="ed-tools-toggle"[^>]*aria-controls="ed-tools"[^>]*aria-expanded="true"/, '工具条缺收起/展开按钮');
assert.match(css, /\.ed-toolbar\.collapsed \.ed-tools \{ display: none; \}/, '收起态未隐藏工具条');
assert.match(css, /\.ed-tools-toggle \{[^}]*width: 30px; height: 30px/, '收起按钮尺寸异常');
assert.match(css, /\.ed-toolbar\.collapsed \.ed-tools-toggle svg \{ transform: rotate\(180deg\)/, '收起后箭头未翻转');
assert.match(css, /@media \(max-width: 1060px\) \{[\s\S]*?\.ed-tools-toggle \{ order: 2; margin-left: auto; \}/, '≤1060 收起按钮未留在首行右侧');
assert.match(editor, /matchMedia\('\(max-width: 860px\)'\)/, '工具条未按窄屏断点自动切换');
assert.match(editor, /mq\.addEventListener\('change', \(e\) => set\(e\.matches\)\)/, '跨断点未自动更新收起态');
assert.match(editor, /btn\.addEventListener\('click', \(\) => set\(!bar\.classList\.contains\('collapsed'\)\)\)/, '收起按钮未接点击切换');
ok('⑪ 工具条收起/展开 + 窄屏自动切换');
// ⑫ 窄屏横滚渐变提示：盖板 local + 阴影 scroll，只有真可滚才露出边缘渐隐
assert.match(css, /@media \(max-width: 1060px\) \{[\s\S]*?\.ed-tools \{[^}]*overflow-x: auto[^}]*no-repeat local,[^}]*no-repeat local,[^}]*no-repeat scroll,[^}]*no-repeat scroll/, '横滚渐变提示缺失或 local/scroll 层序不对');
assert.match(css, /@media \(max-width: 1060px\) \{[\s\S]*?linear-gradient\(90deg,var\(--card\) 30%[^}]*left\/18px/, '左侧盖板必须用卡色渐隐，硬色会撞两主题');
assert.match(css, /@media \(max-width: 1060px\) \{[\s\S]*?radial-gradient\(farthest-side at 100% 50%,rgba\(0,0,0,\.18\)[^}]*right\/12px/, '右侧阴影缺失');
ok('⑫ 横滚边缘渐变提示（盖板 local + 阴影 scroll）');
const sizeOf = (re, sel) => {
  const m = css.match(re);
  assert.ok(m, `找不到 ${sel} 的字号规则`);
  return Number(m[1]);
};
assert.equal(sizeOf(/\.title-input \{[^}]*font-size: (\d+)px/, '.title-input'), 18, '文章标题应为 18px（主标题层级）');
assert.equal(sizeOf(/#md-input \{[^}]*font-size: ([\d.]+)px/, '#md-input'), 15, '写作区应为 15px');
assert.equal(sizeOf(/\.ed-tab \{[^}]*font-size: (\d+)px/, '.ed-tab'), 13, '标签页应为 13px');
assert.equal(sizeOf(/\.ed-tools button \{[^}]*font-size: (\d+)px/, '.ed-tools button'), 13, '工具按钮应为 13px');
assert.equal(sizeOf(/\.pub-switch, \.pub-time \{[^}]*font-size: (\d+)px/, '.pub-switch'), 13, '开关行应为 13px');
assert.equal(sizeOf(/\.publish-card \.field label \{[^}]*font-size: (\d+)px/, '.publish-card label'), 12, '字段标签应为 12px');
assert.equal(sizeOf(/\.pub-time > label, \.pub-time > span:first-child \{[^}]*font-size: (\d+)px/, '.pub-time label'), 12, '定时标签应为 12px');
ok('⑩ 编辑器工具条分组卡槽 + 字号层级 18/15/13/12');

console.log(`\nadmin ui: ${pass} passed`);
