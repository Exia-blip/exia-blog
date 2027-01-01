#!/usr/bin/env node
/**
 * CSS 发布产物生成：src/style.css（源，带注释）→ public/style.css（产物，剥注释）。
 * 剥离实现与判据都在 scripts/build-css-lib.mjs / test-css-build.mjs。
 *
 *   node scripts/build-css.mjs          生成产物
 *   node scripts/build-css.mjs --check  只校验产物与源同步，不同步退出 1
 *
 * 为什么要有这一步：
 *   源里 285 个注释块、47.6 KB 纯注释（连剥掉后留下的空行与行尾空白，产物
 *   比源少 48,012 B，gzip 从 50,466 → 22,593）。用户下载的 22.6 KB CSS 里，
 *   原本 58% 是写给自己看的现场笔记（P-115/P-116/P-117 的现场记录、每条规则
 *   为什么这么写）。这些字对浏览器一个字节用都没有。
 *   注释留在源里（编辑器里读得到），产物里剥掉。
 *
 * 为什么源放在 src/ 而不是 public/：
 *   public/ 下的文件全部会被 Workers Static Assets 发布。源留在 public 意味着
 *   那份 172 KB 带注释的版本可以被人直接 GET 到，还会被 build-sri 收进 manifest
 *   算一份哈希。src/ 只被 wrangler 打包成 worker 模块，不会被当静态资源发。
 *
 * 为什么产物仍然叫 style.css：
 *   页面里 <link href="/style.css"> 一行都不用改，ASSET_HASH 的 key 不变，
 *   ?v= 与 103 Early Hints 不变，SRI 的取样路径不变。改动面越小越不容易漏。
 *
 * 已串进 build:sri（npm run build:css 单跑也行）：改完 CSS 跑 build:sri
 * 这条既有纪律自动带上产物生成，不会出现「改了源忘了生成」。
 */
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { stripCssComments } from './build-css-lib.mjs';

const ROOT = fileURLToPath(new URL('..', import.meta.url));
const SRC = join(ROOT, 'src/style.css');
const OUT = join(ROOT, 'public/style.css');

const src = readFileSync(SRC, 'utf8');
const out = stripCssComments(src);

if (process.argv.includes('--check')) {
  const cur = existsSync(OUT) ? readFileSync(OUT, 'utf8') : '';
  if (cur === out) {
    console.log(`[css] 产物已同步（产物 ${cur.length} 字符）`);
    process.exit(0);
  }
  console.error('[css] public/style.css 与 src/style.css 不同步，跑 npm run build:css');
  process.exit(1);
}

writeFileSync(OUT, out, 'utf8');
const before = Buffer.byteLength(src);
const after = Buffer.byteLength(out);
console.log(`[css] 写入 public/style.css · ${before} B → ${after} B（剥注释 + 压空白，少 ${before - after} B）`);
