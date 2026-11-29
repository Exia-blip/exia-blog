## 结论

一次导入把 3 条记录写进 D1，第 2 条撞了唯一约束，结果库里剩 1 条。看到这个现象，第一反应通常是「D1 事务有问题」或者「本地和线上不一致」。

两者都不是。真正的原因在调用方式：

| 写法 | 第 2 条失败时库里剩几条 |
|---|---|
| `db.batch([a, b, c])` | **0**（整个 batch 回滚） |
| 循环 `for (…) await db.prepare(…).run()` | **2**（a 和 c 都在） |

`batch()` 是事务性的，循环不是。这不是 D1 的特性，是 SQL 的常识——但当你把「批量写」写成循环、又在循环里吞掉异常时，症状会变成「数据缺了几条，不知道缺在哪」。

为了确认这不是环境差异，我做了一个单文件 Worker 探针，同一份代码分别跑 `wrangler dev --local`（Miniflare）和 `wrangler dev --remote`（真 D1），七组行为对照**全部一致**。本地跑不出来的问题，基本可以排除「SQL 语义差异」这个方向。

## 一、探针：一个文件，两个环境

探针只做一件事：拿一份固定的 SQL 分别用两种调用方式执行，然后数库里的行数。表是临时的，跑完就删。

```js
// 表结构故意带一个 CHECK：比唯一约束触发得更早、错误信息更明确
CREATE TABLE probe_batch (
  id INTEGER PRIMARY KEY,
  v  TEXT NOT NULL CHECK(length(v) > 0)
)
```

三条语句，中间那条传空串：

```js
await db.batch([
  db.prepare("INSERT INTO probe_batch(v) VALUES('a')"),
  db.prepare("INSERT INTO probe_batch(v) VALUES('')"),   // ← 这里炸
  db.prepare("INSERT INTO probe_batch(v) VALUES('c')"),
]);
```

跑法和对比靠两个端口（8792 本地 / 8793 线上），同一份 `index.js`。这一点很重要：如果本地用一份代码、线上用另一份，结论就没法归因。

## 二、两种调用方式的实际差别

### `batch`

```json
{
  "err": "D1_ERROR: CHECK constraint failed: length(v) > 0: SQLITE_CONSTRAINT (extended: SQLITE_CONSTRAINT_CHECK)",
  "count": 0
}
```

第 2 条抛错，整个 batch 抛错，`count` 是 **0**。第一条 `'a'` 也没留下。

### 逐条

```json
{
  "res": ["ok", "err:D1_ERROR: CHECK constraint failed: length(v) > 0: SQLITE_CON…", "ok"],
  "count": 2
}
```

三条各自独立：成功、失败、成功。库里剩 2 条。

这两段输出的差别只有一处：**`count` 是 0 还是 2。** 错误信息完全一样，异常都会被 `try/catch` 接住，日志里看不出区别。如果业务代码写成这样：

```js
for (const row of rows) {
  try {
    await db.prepare('INSERT …').bind(...).run();
  } catch (e) {
    log(e);        // ← 记完就继续
  }
}
```

上线后的现象就是「导入了 1000 条，实际只有 987 条，日志里有 13 条错误，但不知道少的是哪 13 条」。改法只有两条：要么用 `batch()` 让它整体失败，要么在循环里累积失败下标、最后统一返回。

### 为什么错误信息带两段

`SQLITE_CONSTRAINT: SQLITE_CONSTRAINT_CHECK` 是「主错误码 + 扩展错误码」。主码只有 19 种，扩展码才区分得出是哪一类约束（CHECK / FOREIGN KEY / UNIQUE / NOT NULL）。日志里只打印前者会丢信息——`SQLITE_CONSTRAINT` 光看主码分不清是唯一键撞了还是外键没对上。

D1 的错误串把两段都给出来了，这一点比自己拼字符串可靠。

## 三、七组本地/线上对照

「本地过了线上不一定过」这句话对 D1 的 SQL 层并不成立。我把容易出差异的地方都测了一遍：

| 项 | 本地（Miniflare） | 线上（真 D1） | 结论 |
|---|---|---|---|
| `sqlite_version()` | `not authorized to use function` | 同 | 两处都禁用 |
| `'a' LIKE 'A'` | 1 | 1 | 都不区分大小写 |
| `'Ä' LIKE 'ä'` | 0 | 0 | 只对 ASCII 折叠 |
| `'中' LIKE '中'` | 1 | 1 | 中文按字节比 |
| `7 / 2` | 3（`typeof` = integer） | 同 | 整数除法 |
| `7.0 / 2` | 3.5 | 3.5 | 有浮点就按浮点 |
| `json_extract('{"a":1}','$.a')` | 1 | 1 | 都可用 |
| `PRAGMA foreign_keys` | 1 | 1 | 都开着 |
| 插孤儿行（外键不存在） | `FOREIGN KEY constraint failed` | 同 | 都强制 |
| 单语句绑定变量 100 个 | 通过 | 通过 | 上限 100 |
| 单语句绑定变量 101 个 | `too many SQL variables at offset 234` | 同 | 连 offset 都一样 |
| 一次 `batch` 500 条 | 成功，500 行 | 成功，500 行 | 无语句数上限 |

十二项，零差异。连报错的 `offset` 都一致（`at offset 234`），说明两边走的是同一套解析器逻辑。

这条结论的用处是**排除法**：以后遇到「本地能跑、线上报错」，不必先怀疑 D1 的 SQL 语义，可以直接去看网络、绑定、账户权限那一层。

### 真正会不一样的地方

同一份探针里，唯一「本地和线上都失败」的项，恰好说明什么该怀疑：

```text
sqlite_version() → D1_ERROR: not authorized to use function: sqlite_version
```

不是环境差异，是**平台主动禁用的函数白名单**。D1 只放行一部分 SQLite 内置函数，`sqlite_version`、`load_extension`、文件系统相关的都在黑名单里。这类限制本地和线上同时生效，所以你没法用「本地能跑」证明它可用。

需要区分的三层：

| 层 | 本地与线上 | 排查方向 |
|---|---|---|
| SQL 语义（除法、LIKE、json、约束） | 一致 | 不用怀疑 |
| 内置函数白名单 | 一致（都禁） | 查文档，不要试 |
| 网络、账户、限额、时间 | 不一致 | 先怀疑这一层 |

## 四、三个容易记错的具体数字

### 绑定变量上限是 100，不是 999

SQLite 的默认 `SQLITE_MAX_VARIABLE_NUMBER` 在新版本是 32766，很多文章还在写 999。D1 是 **100**。

实测边界很干净：100 过，101 报 `too many SQL variables`。所以「一次插 500 行」不能写成一条 `INSERT … VALUES (?,?),(?,?),…`，要拆成多条语句放进 `batch()`。

这个数字在导入脚本里最容易踩：`rows` 有 300 条，每条 4 个字段，一条语句拼 1200 个占位符——直接报错，而且错误发生在拼完 SQL 之后，看起来像是 SQL 语法问题。

### 外键是开着的

`PRAGMA foreign_keys` 返回 1，插孤儿行直接失败。这和一些本地 SQLite 客户端相反（命令行默认 `OFF`），所以本地用 CLI 试没问题、线上失败的情况是真会发生的。

本站的 `post_tags` 有外键指向 `posts.id`，删文章时如果没有 `ON DELETE CASCADE`，得先删关联表——这条不是设计选择，是平台行为。

### `datetime('now')` 是 UTC

探针在北京时间 23:00 跑，库里写进去的是 `2026-11-29 15:00:00`。八小时差，一天不差。

所以「按天分组」的查询如果直接 `date(created_at)`，跨零点的记录会落到前一天。本站的做法是显示层统一 +8 小时再取日期，库里只存 UTC。这条纪律写在建表那天，但每次写新查询都会想再确认一遍。

## 五、这套结论怎么用

三条可操作的规则：

**写多条必须一起成功的语句，用 `batch()`。** 不要用循环加 try/catch——那是最容易造出「部分写入」的形状，而且失败不会传播。`batch()` 的反面是「一条失败全批失败」，你需要确认业务上要的正是这个。

**导入大批量数据时，按 100 个占位符切块，再放进 `batch()`。** 500 条语句一批是安全的（实测通过），所以切块只需考虑绑定变量数，不用考虑语句数。

**遇到「本地能跑线上报错」，先看作息时间、绑定顺序、账户权限，别先怀疑 SQL。** 十二项对照全部一致这件事，本身就是一个可以省下几小时的结论。

## 六、238ms 里，隧道只占 49ms

上一版这里写着「远程模式的 238ms / 366ms 里有多少是隧道、多少是真 D1，没有拆分」。补上了。

做法是同一份探针加四个端点：`/ping` 完全不碰 D1，`/one` 只做一次 `SELECT 1`，`/b5` 和 `/s5` 做同样的「建表 → 清表 → 写 5 行 → 计数」，唯一差别是一次 `batch` 还是五次 `run`。本机用 keep-alive 单连接串行打 40 次，预热 5 次后取 p50。

| 端点 | 一次请求里的 D1 调用 | 本地 p50 | 远程 p50 | 差 |
|---|---|---|---|---|
| `/ping` | 0 | 4.5 ms | 48.8 ms | 44.3 ms |
| `/one` | 1 | 5.6 ms | 91.0 ms | 85.4 ms |
| `/b5` | 4 | 11.1 ms | 239.0 ms | 227.9 ms |
| `/s5` | 8 | 17.5 ms | 445.7 ms | 428.2 ms |
| `/tx3`（上一版那条） | 4 | 11.7 ms | 234.5 ms | 222.8 ms |

三件事可以直接读出来。

**隧道本身不慢。** `/ping` 全链路上什么都不做，远程 48.8ms、本地 4.5ms，差 44.3ms —— 这一跳包含本机到 wrangler 进程、隧道到 Cloudflare 边缘、Worker 执行、回程。上一版那个 238ms 里，它只占 21%。

**一次 D1 往返约 52ms。** `/s5` 比 `/b5` 多 4 次调用（5 次 `INSERT` 换成 1 次 `batch`），多花 206.7ms，除以 4 是 51.7ms。本地同样多 4 次调用只多 6.4ms，即 1.6ms 一次。差 32 倍 —— 这个倍数才是「远程调试为什么慢」的答案。

**238ms 是往返次数乘出来的。** `/tx3` 一次请求里有 4 次 D1 调用（建表、清表、batch、计数），4 × 46ms ≈ 184ms，加隧道 49ms = 233ms，与实测 234.5ms 对得上。SQL 本身在两条路径上都是毫秒级（本地 `/tx3` 11.7ms）。

这条把上一节的结论推到延迟上：`batch` 不只是「要么全成要么全败」，它还把 N 次网络往返压成 1 次。同样写 5 行，`/b5` 239.0ms、`/s5` 445.7ms —— 慢 87%，一行 SQL 都没变。

远程调试时该数的不是「这条 SQL 快不快」，是「这次请求打了几次库」。

### 这组数不是单次波动

同一端点连跑 40 次，p50 与 p90 的间距都在 6% 以内：

| 端点 | p50 | p90 | 间距 |
|---|---|---|---|
| `/b5` 远程 | 239.0 ms | 250.1 ms | 4.6% |
| `/s5` 远程 | 445.7 ms | 463.8 ms | 4.1% |
| `/ping` 远程 | 48.8 ms | 50.7 ms | 3.9% |

`/s5` 与 `/b5` 相差 206.7ms，比任何一端的抖动都大一个数量级 —— 不是噪声。

一个复现条件要写清楚：我这台机器开着代理环境变量，wrangler 走代理。别人的绝对数字会不同，但「一次往返几十毫秒、请求里的调用次数是主导项」这个量级不会变。

## 七、还没测的两条

- **`batch` 里混 DDL 的原子性**。`CREATE TABLE` 和 `INSERT` 放进同一个 batch 会不会一起回滚，没试。DDL 在 SQLite 里能进事务，但 D1 的 batch 是否允许 DDL 混入，需要单独验。
- **并发请求下的事务隔离**。两个请求同时 `batch` 写同一行，谁赢、会不会 `SQLITE_BUSY`，没测。D1 是单写者模型，但重试策略没验证。

两条都不影响本文的结论，但会决定你把这套方法用到什么场景。

## 怎么自己验一遍

建一个单文件 Worker，绑定你自己的 D1：

```js
export default {
  async fetch(req, env) {
    const db = env.DB;
    await db.prepare('CREATE TABLE IF NOT EXISTS probe (id INTEGER PRIMARY KEY, v TEXT NOT NULL CHECK(length(v) > 0))').run();
    await db.prepare('DELETE FROM probe').run();

    try {
      await db.batch([
        db.prepare("INSERT INTO probe(v) VALUES('a')"),
        db.prepare("INSERT INTO probe(v) VALUES('')"),
        db.prepare("INSERT INTO probe(v) VALUES('c')"),
      ]);
    } catch (e) { console.log(e.message); }

    const { n } = await db.prepare('SELECT COUNT(*) AS n FROM probe').first();
    return new Response('count=' + n);   // 期望 0
  },
};
```

| 要验的事 | 命令 | 期望 |
|---|---|---|
| `batch` 是否原子 | 上面那段，`wrangler dev --local` 后 `curl localhost:8787` | `count=0` |
| 逐条是否不原子 | 把 `batch` 换成三次 `run()`，循环里 `catch` 后继续 | `count=2` |
| 绑定上限 | 一条语句拼 100 / 101 个 `?` | 100 过，101 报 `too many SQL variables` |
| 外键 | 建父子表，插一条指向不存在父行的子行 | `FOREIGN KEY constraint failed` |
| 时间口径 | `SELECT datetime('now')` | 与本地时区差 8 小时（UTC） |
| 本地线上是否一致 | 同样的探针跑 `wrangler dev --remote` | 上述五项结果相同 |
| 一次 D1 往返多少钱 | 不碰库的 `/ping` 与 `SELECT 1` 各打 40 次，取 p50 | 远程差约 42ms，本地差约 1ms |
| batch 省的是延迟还是 CPU | 同样写 5 行，一次 `batch` vs 五次 `run` | 远程 239ms vs 446ms，差的全是 4 次往返 |
