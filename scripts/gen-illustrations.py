#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""从卡片底图生成无字插画（1200×630 WebP），供首页卡片与头图展示。

标题卡 public/cards/<slug>.webp 把标题烧进图里，是给 og:image / RSS 用的分享图；
页面内若直接用它，读者会把同一句话读两遍。这里产出同底图的无字版本，
标题交给 HTML 排版。底图选择和 gen-title-cards.py 共用 base_for()，同一篇永远同一张。

用法：python scripts/gen-illustrations.py slugs.txt
"""
import importlib.util
import os
import sys
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
spec = importlib.util.spec_from_file_location('gen_title_cards', os.path.join(HERE, 'gen-title-cards.py'))
gtc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gtc)
base_for, W, H = gtc.base_for, gtc.W, gtc.H

OUT = os.path.join(ROOT, 'public', 'illustrations')


def crop_to_card(im):
    w, h = im.size
    if w / h > W / H:
        nw = int(h * W / H)
        x = (w - nw) // 2
        im = im.crop((x, 0, x + nw, h))
    else:
        nh = int(w / (W / H))
        y = (h - nh) // 2
        im = im.crop((0, y, w, y + nh))
    return im.resize((W, H), Image.LANCZOS)


def main():
    with open(sys.argv[1], encoding='utf-8') as f:
        slugs = [line.strip() for line in f if line.strip()]
    os.makedirs(OUT, exist_ok=True)
    total = 0
    for slug in slugs:
        out = os.path.join(OUT, f'{slug}.webp')
        crop_to_card(Image.open(base_for(slug)).convert('RGB')).save(out, 'WEBP', quality=62, method=6)
        total += os.path.getsize(out)
    print(f'{len(slugs)} 张无字插画 · {total / 1024:.0f} KB')


if __name__ == '__main__':
    main()
