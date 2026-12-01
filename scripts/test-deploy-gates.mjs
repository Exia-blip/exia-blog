/* 发版路径闸门顺序：顺序错了等于没闸。
   三类错法都不报错、只是「看起来部署成功了」：
   1. 线上体检只放在部署后 —— 部署后一堆红分不清是新代码还是老问题，白回滚一轮；
   2. 部署前体检放在 wrangler deploy 之后 —— 补跑的是新版本，基线是假的；
   3. 没有逃生口 —— 线上有已知小红又必须紧急发版时，人只能去改脚本。
   判据查的是源码里的**出现次序**，不是「有没有这句话」。
*/
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const src = readFileSync(new URL('./deploy.mjs', import.meta.url), 'utf8');

const at = (needle) => {
  const i = src.indexOf(needle);
  assert.ok(i >= 0, `deploy.mjs 里找不到「${needle}」`);
  return i;
};

let n = 0;
let bad = 0;
const t = (name, fn) => {
  n++;
  try {
    fn();
    console.log(`  ok   ${name}`);
  } catch (e) {
    bad++;
    console.log(`  fail ${name}\n       ${e.message.split('\n')[0]}`);
  }
};

t('闸门顺序：建 SRI → 配置体检 → 全量测试 → 库结构 → 线上体检基线 → 部署', () => {
  const order = [
    'scripts/build-sri.mjs',
    'scripts/check-env.mjs',
    "'npm test'",
    "['scripts/schema.mjs', 'check']",
    "execSync('npm run check:live'",
    '--var SITE_VERSION:',
  ];
  const idx = order.map(at);
  for (let i = 1; i < idx.length; i++) {
    assert.ok(idx[i] > idx[i - 1], `「${order[i]}」跑在「${order[i - 1]}」前面了`);
  }
});

t('线上体检跑两次：部署前取基线，部署后验新版本', () => {
  /* 只数 execSync 调用，注释里那句「重跑 npm run check:live」不算。 */
  const calls = src.match(/execSync\('npm run check:live'/g)?.length;
  assert.equal(calls, 2, `check:live 实际执行 ${calls} 次，应正好两次`);
});

t('部署前体检失败默认阻断，不是警告放行', () => {
  const pre = src.indexOf('部署前线上体检：先取当前线上版本的基线');
  assert.ok(pre > 0, '没有部署前体检段落');
  const seg = src.slice(pre, src.indexOf('--var SITE_VERSION:'));
  assert.ok(/process\.exit\(1\)/.test(seg), '部署前体检失败没有 exit(1)，等于只警告');
});

t('逃生口要显式：--skip-live-precheck 或 SKIP_LIVE_PRECHECK=1', () => {
  assert.ok(/--skip-live-precheck/.test(src), '没有 --skip-live-precheck');
  assert.ok(/SKIP_LIVE_PRECHECK/.test(src), '没有 SKIP_LIVE_PRECHECK 环境变量');
});

t('跳过基线时，部署后失败提示不能再说「基线是绿的」', () => {
  const tail = src.slice(src.indexOf('线上体检失败'));
  assert.ok(/if \(!skipPrecheck\)/.test(tail), '无条件说基线是绿的，跳过体检时会误导');
});

console.log(bad ? `\n✗ ${bad}/${n} 项发版闸门断言失败` : `\n${n} 项发版闸门断言通过`);
process.exit(bad ? 1 : 0);
