/* 横幅 preload（2027-01-02，任务③）：hero/归档/友链/文章抬头都是 CSS 背景图，
   浏览器必须等 CSS 下载+解析完才会发现它们 —— 这是 LCP 前最后一道串行。
   103 Link 头干不了这活：明暗档（x_mode 是 localStorage 偏好，服务端不知道）
   与窄屏分流（≤899px 吃 -sm 图）都得在浏览器端现场判，Link 头只能写死一个 URL，
   猜错就等于替用户白下一份 1920 大图（这正是当初 103 只放 CSS 的理由）。
   所以改成按页注入一小段内联脚本（见 bannerPreloadTag），在 head 解析到
   </head> 之前就把正确档位挂上 preload，早于 CSS 应用。

   这份清单从 src/style.css 的 --bn-* 变量手工同步。唯一真源是 style.css：
   scripts/test-visual-fixes.mjs 会把这里每条 URL 与 CSS、文件字节三面对账，
   改图忘同步这里 = 测试红，不会带着旧哈希上线。 */
export const BANNER_PRELOADS = {
  hero: {
    l: '/banners/home-hero-light.webp?v=898a8ed1',
    lsm: '/banners/home-hero-light-sm.webp?v=2aee90ff',
    d: '/banners/home-hero.webp?v=4e76cd92',
    dsm: '/banners/home-hero-sm.webp?v=530444bc',
  },
  arch: {
    l: '/banners/archive-banner-light.webp?v=92c12dcc',
    lsm: '/banners/archive-banner-light-sm.webp?v=7bbd7627',
    d: '/banners/archive-banner.webp?v=219ca456',
    dsm: '/banners/archive-banner-sm.webp?v=b5e7971e',
  },
  friends: {
    l: '/banners/friends-banner-light.webp?v=89bfd0f2',
    lsm: '/banners/friends-banner-light-sm.webp?v=a888b315',
    d: '/banners/friends-banner.webp?v=d42af43b',
    dsm: '/banners/friends-banner-sm.webp?v=663c1113',
  },
  post: {
    l: '/banners/post-bg-light.webp?v=71c40af8',
    lsm: '/banners/post-bg-light-sm.webp?v=7e38e07a',
    d: '/banners/post-bg.webp?v=a2a074ed',
    dsm: '/banners/post-bg-sm.webp?v=7279ca8a',
  },
};

/* 按页出一行自足的内联脚本。注入点在 injectTheme 的 </head> 前，
   也就是 themeboot（更早的内联脚本）已经跑完之后 —— 所以
   data-theme / data-mode 直接读 <html> 属性即可，那是 CSS 实际吃的
   同一份判定结果，服务端不需要也不应该再猜一遍。
   899 断点与 style.css 的 --bn-* 分流媒体查询同源，改断点必须两处一起改
   （test-visual-fixes 的横幅测试锁两边）。 */
export function bannerPreloadTag(kind) {
  const B = BANNER_PRELOADS[kind];
  if (!B) return '';
  const map = JSON.stringify(B).replace(/</g, '\\u003c');
  return (
    `<script>(function(){var B=${map};var d=document.documentElement;` +
    /* 横幅规则全部挂在 :root[data-theme="anzhiyu"] 底下；将来换主题时
       这里不发 preload —— 别的主题没有这张图，发了就是白下。 */
    `if(d.getAttribute("data-theme")!=="anzhiyu")return;` +
    `var s=window.matchMedia&&matchMedia("(max-width: 899px)").matches;` +
    `var k=d.getAttribute("data-mode")==="dark"?(s?"dsm":"d"):(s?"lsm":"l");` +
    `var e=document.createElement("link");e.rel="preload";e.as="image";` +
    /* 只有首页 hero 是 LCP 元素，给 high；归档/友链/文章抬头的横幅是装饰位，
       默认优先级即可，不跟正文首图（thumbTag 已给 high）抢带宽。
       用 setAttribute 而不是 e.fetchpriority=：后者是 IDL 反射，探针实测
       这份 Chrome 不落 attribute，等于没设（真机验出来的，不是猜的）。 */
    (kind === 'hero' ? `e.setAttribute("fetchpriority","high");` : '') +
    `e.href=B[k];document.head.appendChild(e)})();</script>`
  );
}
