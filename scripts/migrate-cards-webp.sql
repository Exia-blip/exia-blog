-- 2026-12-20 标题卡 PNG → WebP（动漫底图）。
-- 幂等：已迁移的行 WHERE 不匹配，重复执行无副作用。
UPDATE posts SET cover = substr(cover, 1, length(cover) - 4) || '.webp'
WHERE cover LIKE '/cards/%.png';
