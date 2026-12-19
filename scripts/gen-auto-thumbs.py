#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
生成 6 张自动头图（文章没有正文图时轮流使用）。

设计约束（2026-12-20 起改为动漫底图）：
- 底图是 scripts/anime-bases/thumb-N.webp 六张日系轻小说插画（蓝紫主调），
  六张场景各不相同，靠画面本身区分；右上角保留编号点阵作为辅助识别。
- 无文字（中文字体不可靠，跨机器渲染会走形）
- 1200×784，接近列表缩略图 208×136 的 1.53:1，同一张也能直接当 og:image
- 同一篇文章永远同一张（由 cover.js 的 id 取模决定），不随浏览变化
- 两种规格各出一份：
    auto-N.jpg   1200×784  给 og:image / RSS / 社交卡片（WebP 在部分平台不吃）
    auto-N.webp   216×156  给列表缩略图（108×78 的 2 倍，比例与 CSS 盒子一致，不靠 object-fit 裁）
- PALETTES 保留为色板锚点：取色兜底与色相断言（P-147）都认这套蓝紫色阶，
  画在底图上的编号点阵也用它，不引入第二色系。

用法：python scripts/gen-auto-thumbs.py
输出：public/thumbs/auto-1.jpg … auto-6.jpg  +  auto-1.webp … auto-6.webp
"""
import math
import os
from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H = 1200, 784
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'public', 'thumbs')
BASES = os.path.join(ROOT, 'scripts', 'anime-bases')

# (光斑主色, 光斑辅色, 符号, 符号色)
# 全站唯一套色：安知鱼主色 #425aef 一套蓝紫色阶，六张只靠明暗 + 符号区分，不靠色相。
# 旧版六张是蓝/紫粉/绿青/橙粉/蓝紫/蓝灰 —— 并排在列表里是六色拼盘，
# 文章页 applyCoverAccent 还会从封面取色覆盖 --accent，每篇主色都不一样。
# 光斑是低饱和的雾，符号是唯一的高对比元素 —— 缩到 208px 时只剩符号这个形。
# 强调色全部落在主色系（#425aef / 深一档 #3b5bdb），保证取色兜底也回到同一色相。
PALETTES = [
    ('#93a8f5', '#b6c4f7', '{}', '#425aef'),
    ('#a3a9ee', '#8b9cff', '</>', '#3b5bdb'),
    ('#8fa4f2', '#aebcf7', '#', '#425aef'),
    ('#b0baf5', '#93b8ff', '//', '#3b5bdb'),
    ('#9bb0f3', '#8b9cff', '[]', '#425aef'),
    ('#a8b4f6', '#93b8ff', '=>', '#3b5bdb'),
]

BASE_TOP = (246, 248, 253)
BASE_BOTTOM = (235, 240, 250)


def hex_rgb(h):
    h = h.lstrip('#')
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def darken(c, f=0.52):
    """浅底上画线画字要用同色系的深版本，否则什么都看不见"""
    return tuple(int(round(v * f)) for v in c)


def font(size):
    """等宽字体优先；找不到就退回默认位图字体（只是不要崩）"""
    for name in ('consolab.ttf', 'consola.ttf', 'courbd.ttf', 'arialbd.ttf'):
        for root in (os.path.join(os.environ.get('WINDIR', 'C:/Windows'), 'Fonts'),
                     '/usr/share/fonts/truetype/dejavu',
                     '/System/Library/Fonts/Supplemental'):
            p = os.path.join(root, name)
            if os.path.exists(p):
                try:
                    return ImageFont.truetype(p, size)
                except Exception:
                    pass
    return ImageFont.load_default()


def gradient_base():
    img = Image.new('RGB', (W, H), BASE_TOP)
    d = ImageDraw.Draw(img)
    for y in range(H):
        d.line([(0, y), (W, y)], fill=lerp(BASE_TOP, BASE_BOTTOM, y / (H - 1)))
    return img


def glow(img, cx, cy, radius, color, strength):
    """低成本径向光斑：低分辨率算衰减再放大，天然平滑，不需要大半径高斯"""
    sw, sh = W // 6, H // 6
    small = Image.new('L', (sw, sh), 0)
    px = small.load()
    scx, scy, sr = cx / 6.0, cy / 6.0, radius / 6.0
    for y in range(sh):
        dy = y - scy
        for x in range(sw):
            dx = x - scx
            dd = math.sqrt(dx * dx + dy * dy) / sr
            if dd < 1.0:
                # 平滑的二次衰减，中心不打死
                px[x, y] = int(255 * strength * (1.0 - dd) ** 2.2)
    mask = small.resize((W, H), Image.BICUBIC)
    layer = Image.new('RGB', (W, H), color)
    return Image.composite(layer, img, mask.point(lambda v: int(v * 0.85)))


def grid(img, step=48, alpha=11):
    layer = Image.new('RGBA', (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for x in range(0, W, step):
        d.line([(x, 0), (x, H)], fill=(60, 78, 110, alpha))
    for y in range(0, H, step):
        d.line([(0, y), (W, y)], fill=(60, 78, 110, alpha))
    out = img.convert('RGBA')
    out.alpha_composite(layer)
    return out.convert('RGB')


def noise(img, amount=4):
    """轻微颗粒，压掉渐变的 banding（JPEG 量化后尤其明显）"""
    import random
    rnd = random.Random(20261108)
    px = img.load()
    for y in range(0, H, 2):
        for x in range(0, W, 2):
            n = rnd.randint(-amount, amount)
            r, g, b = px[x, y]
            px[x, y] = (max(0, min(255, r + n)), max(0, min(255, g + n)), max(0, min(255, b + n)))
    return img


def draw_marks(img, idx, c1, c2, symbol, accent):
    layer = Image.new('RGBA', (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    m1, m2 = darken(c1, 0.62), darken(c2, 0.40)

    # 左上：短横线 + 端点圆
    d.line([(72, 96), (196, 96)], fill=m1 + (170,), width=3)
    d.ellipse([68, 92, 76, 100], fill=m2 + (235,))
    d.line([(72, 118), (128, 118)], fill=m1 + (80,), width=2)

    # 右上：6 点编号，当前张亮起
    for i in range(len(PALETTES)):
        x = W - 72 - (len(PALETTES) - 1 - i) * 22
        if i == idx - 1:
            d.ellipse([x - 5, 91, x + 5, 101], fill=m2 + (245,))
        else:
            d.ellipse([x - 3, 93, x + 3, 99], fill=(60, 78, 110, 52))

    # 动漫底图自带画面，不再叠大号符号 / 左下短线 / 底部色带 —— 那些是几何版的
    # 识别语言，盖在插画上只会显脏。六张靠画面本身区分，点阵只做辅助。

    return Image.alpha_composite(img.convert('RGBA'), layer).convert('RGB')


def vignette(img):
    """四角压暗，让中心光斑更聚焦"""
    sw, sh = W // 8, H // 8
    small = Image.new('L', (sw, sh), 0)
    px = small.load()
    for y in range(sh):
        for x in range(sw):
            nx = (x / (sw - 1)) * 2 - 1
            ny = (y / (sh - 1)) * 2 - 1
            dd = min(1.0, math.sqrt(nx * nx * 0.9 + ny * ny * 1.1))
            px[x, y] = int(86 * (dd ** 2.6))
    mask = small.resize((W, H), Image.BICUBIC)
    dark = Image.new('RGB', (W, H), (205, 213, 228))
    return Image.composite(dark, img, mask)


def load_anime_base(i):
    path = os.path.join(BASES, f'thumb-{i}.webp')
    if not os.path.exists(path):
        return gradient_base()
    im = Image.open(path).convert('RGB')
    return im.resize((W, H), Image.LANCZOS) if im.size != (W, H) else im


# 六张底图的平均色相必须收敛到同一目标：P-147 像素层要求 B-R / B-G 极差 < 5，
# 否则六张并排在列表里就成了六色拼盘（几何版当年就是这么翻车的）。
# 不同场景的插画天然有色相差（星空偏蓝、雨夜偏紫），这里把每张按通道线性拉齐，
# 保留明暗与画面细节，只把色相锚回主色一套。
TARGET_BR, TARGET_BG = 30.0, 30.0


def align_hue(img):
    small = img.resize((32, 32))
    px = list(small.getdata())
    n = len(px)
    ar = sum(p[0] for p in px) / n
    ag = sum(p[1] for p in px) / n
    ab = sum(p[2] for p in px) / n
    # 目标：b-r=TARGET_BR, b-g=TARGET_BG。保持 b 不变，调 r/g 到目标差值。
    tr = ab - TARGET_BR
    tg = ab - TARGET_BG
    # r/g 不能为负，必要时整体抬 b
    lift = max(0.0, -tr + 1, -tg + 1)
    tr += lift
    tg += lift
    tb = ab + lift
    sr = max(0.01, tr / ar) if ar > 0 else 1.0
    sg = max(0.01, tg / ag) if ag > 0 else 1.0
    sb = max(0.01, tb / ab) if ab > 0 else 1.0
    return img.convert('RGB').point(
        [min(255, int(v * sr)) for v in range(256)] +
        [min(255, int(v * sg)) for v in range(256)] +
        [min(255, int(v * sb)) for v in range(256)]
    )


def build(i):
    c1h, c2h, sym, ach = PALETTES[i - 1]
    c1, c2, accent = hex_rgb(c1h), hex_rgb(c2h), hex_rgb(ach)

    img = align_hue(load_anime_base(i))
    # 动漫底图自带画面，不再叠几何光斑/网格/灰色暗角（那些会把插画洗脏）。
    # 只留右上角编号点阵：六张差异靠画面本身，点阵是列表里的小辅助识别。
    img = draw_marks(img, i, c1, c2, sym, accent)
    img = img.filter(ImageFilter.SMOOTH)

    os.makedirs(OUT, exist_ok=True)
    path = os.path.join(OUT, f'auto-{i}.jpg')
    img.save(path, 'JPEG', quality=84, optimize=True, progressive=True, subsampling=1)

    # 列表缩略图：显示尺寸 208×136，出 2 倍图给高分屏，再大就是白传
    webp = os.path.join(OUT, f'auto-{i}.webp')
    img.resize((216, 156), Image.LANCZOS).save(webp, 'WEBP', quality=82, method=6)
    return (path, os.path.getsize(path)), (webp, os.path.getsize(webp))


if __name__ == '__main__':
    total_jpg = total_webp = 0
    for i in range(1, len(PALETTES) + 1):
        (p1, s1), (p2, s2) = build(i)
        total_jpg += s1
        total_webp += s2
        print(f'{os.path.basename(p1):14s} {s1 / 1024:6.1f} KB    {os.path.basename(p2):14s} {s2 / 1024:6.1f} KB')
    print(f'{"JPG 合计":12s} {total_jpg / 1024:6.1f} KB    {"WebP 合计":12s} {total_webp / 1024:6.1f} KB')
