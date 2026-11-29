-- 标题卡：没有手填封面的文章，用生成的分享图当封面
-- 由 scripts/gen-cards.mjs 生成
UPDATE posts SET cover = '/cards/dns-delegation-blind.png' WHERE slug = 'dns-delegation-blind' AND (cover IS NULL OR cover = '');
UPDATE posts SET cover = '/cards/details-default-open.png' WHERE slug = 'details-default-open' AND (cover IS NULL OR cover = '');
UPDATE posts SET cover = '/cards/theme-token-fallback.png' WHERE slug = 'theme-token-fallback' AND (cover IS NULL OR cover = '');
UPDATE posts SET cover = '/cards/placeholder-svg-200.png' WHERE slug = 'placeholder-svg-200' AND (cover IS NULL OR cover = '');
UPDATE posts SET cover = '/cards/mobile-card-judgment.png' WHERE slug = 'mobile-card-judgment' AND (cover IS NULL OR cover = '');
UPDATE posts SET cover = '/cards/d1-batch-atomicity.png' WHERE slug = 'd1-batch-atomicity' AND (cover IS NULL OR cover = '');
UPDATE posts SET cover = '/cards/css-budget-history.png' WHERE slug = 'css-budget-history' AND (cover IS NULL OR cover = '');
UPDATE posts SET cover = '/cards/nojs-degradation.png' WHERE slug = 'nojs-degradation' AND (cover IS NULL OR cover = '');
