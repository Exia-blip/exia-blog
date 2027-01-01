// 主题契约：**这套东西的定义只在这里**。
//
// 一份主题 = 一个 public/theme/<id>.css，里面只许写契约里的变量名。这条线划在哪，
// 决定「换皮」和「改站」的分界：
//
//   契约管（进、出两个方向）
//     · 进：Worker 往 HTML 里注入什么 —— <!--THEME--> 落 __THEME_DEFAULT__ 与默认
//           样式表，<!--THEMEBOOT--> 落引导脚本，data-theme / data-mode 在字节流里定值
//     · 出：CSS 暴露哪些变量名 —— 就是下面这 23 个，主题文件只许覆盖它们
//
//   契约不管（碰了就从换皮变成改站）
//     · 渲染器 public/md.js —— 抠码 / 转义 / 拼装的顺序
//     · 权限与审核 —— liveSql()、review_status、ownerOrAdmin()
//     · 响应头与 CSP —— 主题不许靠内联 <style> 绕过 nonce
//
// 为什么要有这个文件：清单原本抄了四份（settings.js 的 THEME_IDS、theme.js 的
// 面板数组、index.js 的 THEME_COLOR、build-sri 的目录扫描），加第 8 套时改了
// 三处、漏了一处，症状是「后台选了新主题，前台还是旧的」而测试全绿。现在
// THEME_IDS 与 THEME_COLOR 都由资源清单派生，手写的只剩面板那一份文案。

/** 语义色：每套主题必须给全。缺一个不会报错，会静默继承上一套的颜色 —— 最难查。 */
export const CONTRACT_CORE = [
  '--bg',
  '--bg-soft',
  '--card',
  '--fg',
  '--fg-soft',
  '--muted',
  '--line',
  '--accent',
  '--accent-soft',
];

/** 可选槽位：给了就用，不给就继承主表。字体与语法高亮属于「主题可以有自己的口味」。 */
export const CONTRACT_OPTIONAL = [
  '--green',
  '--red',
  '--radius',
  '--shadow',
  '--tok-k',
  '--tok-s',
  '--tok-n',
  '--tok-f',
  '--hero-space',
  '--mono',
  '--sans',
  '--serif',
  /* 只做填充、不做文字：锚橙在纯白上 2.58:1，当 --accent 会过不了 AA（P-054）。 */
  '--brand',
  /* 铺在 --brand 底上的文字色。白字在锚橙上 2.58:1，所以深色态也不能用 --fg 顶。
     单列一个槽位，是为了「换品牌色」时按钮里的字跟着换，而不是写死一个墨蓝。 */
  '--on-brand',
];

/** 契约全集。主题文件里出现清单外的 --x 就是开了后门（[TC-24]）。 */
export const CONTRACT_VARS = new Set([...CONTRACT_CORE, ...CONTRACT_OPTIONAL]);

/** 变量在主题文件里能写什么：算式允许（--serif: var(--sans)），字面色值也行。 */
export const CONTRACT_DECLS = new Set([...CONTRACT_VARS, 'color-scheme']);

/**
 * 内部 token 前缀：`--_xxx` 是主题自己的私有变量，**不进契约、不跨文件**。
 *
 * 为什么要有这个口子：代码块想给 8 类语法角色配色（注释 / 关键字 / 字符串 / 函数 /
 * 类型 / 标签 / 数字 / 变量），契约只有 4 个 `--tok-*` 槽位。剩下的塞进契约，等于
 * 逼八套主题各给 8 个值 —— 那就不叫可选槽位了。放行的代价必须用两条护栏换：
 *   ① 定义与引用只在同一个主题文件里。主表 `style.css` 里出现 `var(--_x)` 就是
 *      全站依赖某套主题的私有变量，换主题整块塌 —— 这跟禁用 --my-shadow 是同一件事。
 *   ② 主表不许定义 `--_x`：结构层持有私有 token，等于留了个把手。
 * 两条都由 TC-24 守着。
 */
export const INTERNAL_PREFIX = '--_';

/**
 * 语法高亮里**没有独立槽位**、借用其他契约变量兜底的那几类。
 *
 * `highlight()` 产出 5 类（k 关键字 / s 字符串 / n 数字 / f 函数 / c 注释），契约只有
 * 4 个 `--tok-*`。第 5 类注释色借用 `--muted`（`style.css:636`）。这个借用本身合理 ——
 * 给注释单开一个槽位，等于逼八套主题各多写一个值，而注释色和「辅助文字」本来就该同色。
 *
 * 但「合理」不等于「不用记」。没有这张表时，规则是「结构层就近找一个变量填上」：
 * 这次找到 `--muted` 恰好对，下次新增第 6 类同样就近找，而没人会去审 ——
 * 它还能同时穿过 TC-37（类别在表里）、P-043（`--muted` 是契约变量）、P-046（不碰主色）三道闸。
 *
 * 因此这张表要求三件事，由 TC-41 守：
 *   ① 键必须是渲染器真的产出的类别（不许开空头）
 *   ② 值必须是契约变量（不许指向不存在的东西）
 *   ③ `style.css` 里该类的 `color` 必须**正是**这个变量（表与代码不许各说一套）
 * 新增第 6 类时要么加 `--tok-x` 槽位，要么在这里登记一行 —— 登记这个动作就是一次 review。
 *
 * `sites` 是第四件事，由 TC-44 守：借用的变量在 `style.css` 里有多少个消费点。
 * 为什么只记数字不记选择器清单 —— `--muted` 今天有 153 处（158 个选择器，color 143 /
 * border-color 5 / background 4 / scrollbar 1）。登记 158 个名字等于每写一行业务 CSS
 * 都要动这份契约，清单没人读、也没人 review；而数字一变就必须来改这里，成本一行，
 * 且报错里会带上按属性的分布，能一眼看出「又在拿辅助文字色当背景」。
 */
export const TOK_EXCEPTION = Object.freeze({
  c: {
    var: '--muted',
    /* style.css 里**含** `var(--muted)` 的声明条数。同一条声明写两次算一点 ——
       影响面的单位是「多少个地方依赖这个值」，一条声明是一个视觉决策。
       加一处就改成 149 —— 那一下就是签字：「我确认把注释色的影响面又扩大了一格」。
       2026-11-26 从 153 降到 151：概览的入口墙拆了（`.dash-tile-d` / `.dash-tile-arrow`
       两条用 --muted 的规则随之删除），影响面是缩小，不是扩大。
       同日从 151 再降到 148：安知鱼整块下架（45 条规则里的 3 处 color: var(--muted)
       随之消失），卡片 hover 的 border-color 也改用 --fg 派生 —— 拿辅助文字色当边框
       本来就是语义错位。
       2026-11-28 回到 154：整站换成安知鱼风，新增 6 处全是文字色（卡片标签、
       侧栏日期、精选说明），没有一处拿它当底色或边框。
       同日 155：归档页右栏「归档概览」的 dt 用 --muted，仍是文字色。
       同日 156：手机侧栏折叠条的三块摘要说明用 --muted，仍是文字色。
       11-28 晚降到 150：清掉 19 条零引用死规则（后台审计/友链徽章/旧编辑器侧栏），
       其中 6 处用 --muted —— 影响面跟着缩小，不是扩大。删的是「HTML 与 JS 里全仓
       都搜不到」的类名，不是改语义。
       11-28 深夜回到 152：系列页抬头加的 `.sm-stat span`（格子底下的「篇连载/时间跨度/
       最近更新」）与行内摘要 `.sp-x` 各一处，都是文字色。
       同日降到 151：首页精选卡的 `.pick-m` 规则随元素一起删除，那处 --muted
       跟着消失 —— 是规则清理，不是拿辅助文字色改做别的语义。
       11-29 深夜回到 153：首页卡片眉标 `.card-kicker` 显式染 --muted
       （原来吃继承的 --fg，12px 全黑比 17px 标题还先跳出来），仍是文字色。
       同夜再 +1 到 154：评论区翻页的 `.cmt-pager .page-info`（「评论 2 / 3 页」），
       也是文字色，与列表页 `.pagination .page-info` 同一个角色。
       11-30 到 159：首页换成 demo 拼图后新增 `.notice-bar`、`.hb-kicker`、
       `.hb-site` 三处文字色，仍是文字，没有拿它当底/边框。
       同日到 161：卡片日期挪到标题下（`.card-kicker .card-date`）与分类条
       「更多 →」（`.catbar-more`）各一处，都是次要文字色。
       同日到 163：侧栏月历的篇数（`.sm i`）与统计项的标签（`.side-nums li`），
       都是右栏里的小字，没有拿 --muted 当底色。
       12-22 到 165：「夜读」风格新增 `.hero-cat b`（分类卡篇数）与 `.side-cta span`
       （订阅卡说明）两处次要文字色，仍是文字，没有拿它当底色或边框。
       2027-01-01 回到 163：死规则清理删掉 `.post-card .meta`（首页卡片
       meta 真类名是 .card-meta，该规则从未命中）与 `nav.top button`
       组选择器（导航里只有 <a>），各带走一处 --muted 文字色。
       同日下线「切换风格」弹窗（只剩一套主题，明暗改走页脚三档/右键菜单），
       `.theme-btn` 与 `.theme-pop`/`tp-*` 共带走 7 处 --muted 消费，降到 156。
       2027-01-02 阶段 B 媒体库网格与日志筛选增强，新增 `.adm-media-code/.adm-media-time`、
       `.adm-audit-n`、`.adm-audit-count` 三处次要文字色，以及筛选无结果的
       `.adm-audit-none td` 一处，回到 160。
       2027-01-02 阶段 C 编辑器工具条：`.ed-tools button` 图标字色由 --muted 提到
       --fg-soft（工具按钮要一眼可辨），少一处，降到 159。 */
    sites: 159,
  },
});

/** 没有独立 CSS 文件的主题：变量与骨架都编在主样式表里。
    只剩安知鱼一套 —— 它的变量块与骨架都在主表，脚本没跑起来时
    由裸 `:root` 兜底（纸韵的色值留在那里，但不再是可选主题）。 */
export const INLINE_THEMES = ['anzhiyu'];

/**
 * 允许用磨砂玻璃（backdrop-filter）的主题白名单。
 *
 * 原来 TC-19 一刀切禁玻璃拟态，理由是「半透明模糊在低端机掉帧，且和纯色底冲突」。
 * 但「玻璃」这套主题的视觉签名恰恰是描边卡叠一层轻微磨砂 —— 一刀切等于让断言替产品做决定。
 * 改成登记制后守护强度没降，只是把判断点从「任何主题都不许」变成「要加玻璃先来这里签字」：
 * ① 名单外的主题写了 backdrop-filter 仍然红；
 * ② 名单内的也只许写在部件块，变量块里写模糊等于让 --bg 自己糊掉。
 * 渐变依旧全禁 —— 纯色分区是全部主题的共同地基，不因一套主题开口子。
 */
export const GLASS_THEMES = [];

/** 主题 id 的合法形态。这个值会拼进 /theme/<id>.css 的 href，也是 ?theme= 的白名单。 */
export const THEME_ID_RE = /^[a-z0-9]{2,16}$/;

/**
 * 从资源清单派生主题 id 列表 —— 加一套主题**不需要**改这里。
 * 顺序没有语义（只用于合法性校验与遍历），面板的展示顺序另算：
 * 中文名与一句描述没法从文件名推出来，那份文案必须手写。
 *
 * @param {Record<string, {v: string, i: string}>} hash src/assets.gen.js 的 ASSET_HASH
 */
export function deriveThemeIds(hash) {
  const fromFiles = Object.keys(hash)
    .filter((f) => f.startsWith('theme/') && f.endsWith('.css'))
    .map((f) => f.slice('theme/'.length, -'.css'.length))
    .filter((id) => THEME_ID_RE.test(id))
    .sort();
  /* 内联主题排前面：纸韵是基准（裸 :root），在主表里，没有独立文件，所以不能靠扫描得到。 */
  return [...INLINE_THEMES, ...fromFiles];
}
