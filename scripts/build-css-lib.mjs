/* CSS 注释剥离的唯一实现。build-css.mjs（生成产物）与 test-css-build.mjs（验产物）
   都从这里取 —— 两份实现迟早不同步。
 *
 * 用逐字符状态机而不是正则：
 *   正则 /\*[\s\S]*?\*\// 在字符串里出现 "/*" 时会误伤（content:"/*" 之类）。
 *   现在实测字符串内 0 处，但这是数据性质、不是代码保证。状态机顺带把
 *   单双引号与反斜杠转义一起处理。
 */

/** 剥掉注释，并压掉行首缩进、行尾空白与空行（浏览器不需要缩进，可读性靠 src 源文件） */
export function stripCssComments(css) {
  let out = '';
  let i = 0;
  let quote = null; // 当前所在的字符串引号（' 或 "）
  while (i < css.length) {
    const c = css[i];
    const n = css[i + 1];
    if (quote) {
      out += c;
      if (c === '\\') { out += css[i + 1] || ''; i += 2; continue; }
      if (c === quote) quote = null;
      i++;
      continue;
    }
    if (c === '/' && n === '*') {
      const end = css.indexOf('*/', i + 2);
      const stop = end === -1 ? css.length : end + 2;
      /* 注释前后是否「贴着行首/行尾」：是的话连整行一起去掉，不留空行 */
      const lineStart = out.lastIndexOf('\n') + 1;
      const beforeBlank = out.slice(lineStart).trim() === '';
      const rest = css.slice(stop).match(/^[ \t]*\r?\n/);
      if (beforeBlank && rest) {
        out = out.slice(0, lineStart);
        i = stop + rest[0].length;
      } else {
        out += ' ';
        i = stop;
      }
      continue;
    }
    if (c === '"' || c === "'") { quote = c; out += c; i++; continue; }
    out += c;
    i++;
  }
  return out
    .replace(/^[ \t]+/gm, '')
    .replace(/[ \t]+\n/g, '\n')
    .replace(/\n{2,}/g, '\n')
    .replace(/\s+$/, '\n');
}

/** 空白归一：用于「语义等价」判据，剥注释后两边应逐字符相等 */
export function normalizeCss(css) {
  return stripCssComments(css).replace(/\s+/g, ' ').trim();
}
