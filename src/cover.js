// 封面（列表缩略图 / og:image）的唯一来源。
//
// 三层兜底，顺序不能改：
//   1. posts.cover       —— 编辑器里手动指定，最高优先级
//   2. 正文第一张图片     —— 作者在文章里放了图，就拿它当缩略图，不用再管封面
//   3. 预设自动图         —— 一篇纯文字的文章也要有图，不能让列表出现空洞
//
// 第 3 层必须**稳定**：同一篇文章每次渲染都得是同一张。换来换去的话，
// 列表每次刷新都变脸，用户记不住哪篇是哪篇，边缘缓存也会被无谓地打散。
// 分配规则放在 public/cover.js，浏览器端渲染卡片时用的是同一份。

import { extractCover } from '../public/md.js';
import { autoCover, autoThumb, displayCover } from '../public/cover.js';

export { autoCover, autoThumb, displayCover };
export { AUTO_COVER_COUNT } from '../public/cover.js';

/**
 * 正文首图。小图标和矢量图当 208×136 的缩略图只会糊成一块，
 * 这种就直接放弃，退回预设图 —— 宁可统一，不要一列里混着清晰和糊的。
 */
function bodyCoverOf(post) {
  /* 保存 / 回填时算好落库了，直接读这一列。
     列表查询因此可以把 content 整列裁掉 —— 一页 10 篇、每篇几千字，
     为了算一张缩略图去读全部正文，是这个页面最不值的一次传输。 */
  if (post && typeof post.cover_body === 'string') return usableCover(post.cover_body);
  const url = extractCover(post?.content || '');
  if (!url) return '';
  if (!usableCover(url)) return '';
  if (/(^|\/)(favicon|icon[-_.]|emoji)/i.test(url)) return '';
  return url;
}

/** 保存时用：返回该落库的 cover_body（已经是过滤后的结果，空串表示没有可用首图） */
export function bodyCoverFor(content) {
  return bodyCoverOf({ content });
}

/* SVG 不进封面位。它不是位图，没有固定的像素尺寸：塞进 108×78 的缩略图会按
   viewBox 拉伸变形，og:image 更有一半平台直接不渲染。这条规则对「后台手动填的
   cover」同样成立 —— 否则显式填一个 .svg 就绕过去了。
   正文里嵌 SVG 不受影响（<img> 上下文本来就不执行它的脚本），仍然能显示。 */
function usableCover(u) {
  const s = String(u || '').trim();
  if (!s) return '';
  if (/\.svg(\?|#|$)/i.test(s)) return '';
  return s;
}

/** 最终生效的封面地址，永远非空 */
export function coverOf(post) {
  const own = usableCover(post?.cover);
  if (own) return own;
  return bodyCoverOf(post) || autoCover(post);
}

/** 是否走到了预设图（决定 og:image 的尺寸元信息，以及编辑器要不要提示） */
export function isAutoCover(post) {
  if (usableCover(post?.cover)) return false;
  return !bodyCoverOf(post);
}

/**
 * 列表缩略图（208×136 的框）。
 * 预设图有专门的 416px WebP，一张 1.5KB；文章自带图没有多尺寸可挑，只能照原样。
 * og:image / RSS 别用这个 —— 那边要 1200×784 的 JPG。
 */
export function thumbOf(post) {
  if (isAutoCover(post)) return autoThumb(post);
  const c = coverOf(post);
  /* 标题卡是给分享卡片用的 1200×630，塞进 108×78 的方框只会露出半截字。
     列表这时退回抽象预设图：识别靠标题文字，不靠一张被裁过的分享图。 */
  if (isCardCover(post)) return autoThumb(post);
  return c;
}

/** 页面内展示用封面：标题卡映射为同底图无字插画，其余沿用列表缩略图口径 */
export function displayCoverOf(post) {
  if (isCardCover(post)) return displayCover(coverOf(post));
  return thumbOf(post);
}

/** 是不是自动生成的标题卡（决定 og:image 的尺寸与 MIME）
 *  2026-12-20 起标题卡从 PNG 换 WebP：厚涂动漫底图做 PNG 索引色会糊成色块，
 *  WebP q72 同画质 40K 过预算闸门。cards 不进首屏（列表走 WebP 缩略图）。 */
export function isCardCover(post) {
  return /^\/cards\/.+\.webp$/.test(coverOf(post));
}

/* og:image 的完整元信息：地址 + **能确认的** MIME 与尺寸。
   只标三种里确认得了的两种：预设图 1200×784 JPEG、标题卡 1200×630 WebP。
   作者自己传的图尺寸未知（也可能根本不是本站文件），type/w/h 一律 null ——
   标错了平台会按错的框去裁，比不标更糟。

   为什么单独成函数而不是在 index.js 里写三元：那段尺寸元信息原来内联在
   模板里，只能靠字符串断言它在不在，测不了「哪种封面配哪组尺寸」。
   P-032 就是这么失明的：结构一改，断言还在，测的东西没了。 */
export function ogCoverOf(post) {
  const path = coverOf(post);
  if (isAutoCover(post)) return { path, type: 'image/jpeg', w: 1200, h: 784 };
  if (isCardCover(post)) return { path, type: 'image/webp', w: 1200, h: 630 };
  return { path, type: null, w: null, h: null };
}
