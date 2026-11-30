-- 聊天室：消息 + 额度，两张表。
--
-- 为什么是轮询而不是 WebSocket / SSE（这决定表怎么设计）：
--   免费计划不开放 WebSocket 长连接，也没有 Durable Objects —— 没有跨实例通道，
--   A 实例上挂着的推送就送不到 B 实例写进来的新消息。SSE 在 Workers 上能返回流，
--   但没有 DO 时每个连接只能自己 sleep 去查库，而 CPU 只有 10ms。
--   所以传输层是短轮询（退避表见 src/chat.js），表就必须支持「按 id 增量取」。
--
-- 为什么只有两张：
--   · 不加 room 列。现在只有一个大厅，恒为 'lobby' 的前缀只是给索引徒增一列；
--     真要多房间时 ALTER TABLE ADD COLUMN 在 D1 上是轻操作，不是破坏性迁移。
--   · 禁言/拉黑塞进 chat_guard：k = 'user:<id>'，配 until_ts（临时禁言）与 banned。
--     不另立 chat_mute 表 —— 少一张表就少一套查询和一处口径。
--   · 已读位置放客户端 localStorage，不落库。聊天室不是私信，多设备不同步可接受。
--
-- 索引为什么只有两个：主读路径 `WHERE status='ok' AND id > ? ORDER BY id LIMIT 50`
-- 走主键区间扫描，status 是低基数列放索引前缀没有收益。另外两个索引分别服务
-- 「管理员看被隐藏的」和「看某个人的消息」。

CREATE TABLE IF NOT EXISTS chat_messages (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  -- 写权限定死「必须登录」，所以这里恒有值。仍允许 NULL：删号后行要留着，
  -- 靠 name/avatar 快照继续显示，不能因为用户没了就整屏消失
  user_id     INTEGER,
  name        TEXT NOT NULL,                    -- 快照（同 comments 的做法：改昵称不篡改历史）
  avatar      TEXT NOT NULL DEFAULT '',         -- 快照，存原始 avatar 值，渲染时走 avatarSrc
  body        TEXT NOT NULL,                    -- 纯文本，渲染时转义；不接受 HTML
  status      TEXT NOT NULL DEFAULT 'ok',       -- ok 公开 / hidden 管理员隐藏（行留着，举报处理要留痕）
  ip          TEXT NOT NULL DEFAULT '',
  created_at  TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX IF NOT EXISTS idx_chat_status ON chat_messages(status, id);
CREATE INDEX IF NOT EXISTS idx_chat_user   ON chat_messages(user_id);

-- 额度表。和 comment_guard 形状接近，但多了三列，都是聊天特有的：
--   last_msg  上一句原文，用来判「同一句连发」（评论不需要，聊天刷屏就这一招）
--   dup       同一句连续出现的次数
--   until_ts  临时禁言到什么时候（管理员点「闭嘴一小时」）。
-- 刻意不复用 comment_guard：两边额度独立，混在一个桶里会让聊天刷屏吃掉评论额度。
CREATE TABLE IF NOT EXISTS chat_guard (
  k         TEXT PRIMARY KEY,                   -- 'user:<id>' 或 'ip:<addr>'
  day       TEXT NOT NULL DEFAULT '',
  hits      INTEGER NOT NULL DEFAULT 0,
  last_ts   INTEGER NOT NULL DEFAULT 0,
  last_msg  TEXT NOT NULL DEFAULT '',
  dup       INTEGER NOT NULL DEFAULT 0,
  until_ts  INTEGER NOT NULL DEFAULT 0,
  banned    INTEGER NOT NULL DEFAULT 0
);
