"""CrashBox 图标生成器。

用法：
    python Tools/make_icons.py --raw <原始设计稿.png>   # 从设计稿重建（含主图标）
    python Tools/make_icons.py                         # 只从现有主图标派生变体

原理：
  1. 原始设计稿是「白底 + 深色圆角矩形」，圆角抗锯齿带宽约 6px，
     亮度从 255 一路降到 43。阈值法会漏掉这段，表现为四角一圈灰弧。
     所以用**有符号距离场**：已知圆角半径 r，凡是到边界距离 > -18 的
     像素整片替换（覆盖白底 + 过渡带 + 抗锯齿弧），内部 18px 以里不碰。

  2. 背景不是纯色，是渐变。用二阶多项式对「非线条、非外部」像素拟合，
     得到 B，替换进蒙膜区。不钳位 —— 钳位会在角落造断层。

  3. 派生配色变体时，对整张图套**单调分段 LUT**，只改背景亮度区间：
         背景 0..BG    → [bottom, top]
         过渡 BG..L1   → 线性接到 L1
         线条 L1..255  → 完全不变
     单调性保证任意两像素的相对关系被保持，数学上不可能产生新边。
     LUT 不单调（bottom > top）会在背景里造出反相色带，生成后必须断言。

  4. 彩色变体用 Lab 的 ab 通道着色，L 保持不变 —— 亮度和对比度等于灰度版，
     只是加了色相。比直接 RGB 乘法更可控（后者会压暗亮部）。
"""
import argparse
import io
import json
import os

import numpy as np
from PIL import Image, ImageFilter

SIZE = 1024
PREVIEW = 240

BG = 46.0          # 源图背景上限（实测）
L1 = 82.0          # 线条起点（实测）
CORNER_R = 169     # 源图圆角半径（实测：y=0 内缩 166）
CLEAR_BAND = 18    # 距离场余量，须大于抗锯齿带宽（6px）

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, 'Assets.xcassets')
MAIN_ICON = os.path.join(ASSETS, 'AppIcon.appiconset', 'icon-1024.png')


# ---------------------------------------------------------------- 距离场

def signed_dist(radius=CORNER_R, size=SIZE):
    yy, xx = np.mgrid[0:size, 0:size].astype(float)
    cx = cy = (size - 1) / 2.0
    half = size / 2.0
    dx = np.maximum(np.abs(xx - cx) - (half - radius), 0.0)
    dy = np.maximum(np.abs(yy - cy) - (half - radius), 0.0)
    return np.sqrt(dx * dx + dy * dy) - radius


def fit_gradient(L, dist):
    """二阶多项式拟合背景。只用内部、非线条像素。"""
    h = w = SIZE
    coarse = np.array(
        Image.fromarray(L.clip(0, 255).astype(np.uint8), mode='L')
        .filter(ImageFilter.MedianFilter(21))
    ).astype(float)
    is_line = (L - coarse) > 12
    valid = (~is_line) & (L < 70) & (dist < -CLEAR_BAND - 10)

    ys, xs = np.nonzero(valid)
    ny = ys / (h - 1)
    nx = xs / (w - 1)
    basis = np.stack([np.ones_like(nx), nx, ny, nx * nx, nx * ny, ny * ny], axis=1)

    yy, xx = np.mgrid[0:h, 0:w]
    NY = yy / (h - 1)
    NX = xx / (w - 1)
    full = np.stack([np.ones_like(NX), NX, NY, NX * NX, NX * NY, NY * NY], axis=-1)

    coef, *_ = np.linalg.lstsq(basis, L[ys, xs], rcond=None)
    resid = basis @ coef - L[ys, xs]
    print('  拟合像素 %d  残差 std=%.2f' % (len(ys), resid.std()))
    return np.clip(full @ coef, 0, 255)


def rebuild_from_raw(path):
    """从白底设计稿重建满幅图标。"""
    im = Image.open(path).convert('RGB')
    if im.size != (SIZE, SIZE):
        im = im.resize((SIZE, SIZE), Image.LANCZOS)
    L = np.array(im).astype(float).mean(axis=2)

    dist = signed_dist()
    B = fit_gradient(L, dist)

    mask = (dist > -CLEAR_BAND).astype(np.uint8) * 255
    mi = Image.fromarray(mask, mode='L').filter(ImageFilter.GaussianBlur(2.0))
    m = np.array(mi).astype(float) / 255.0

    out = np.clip(m * B + (1 - m) * L, 0, 255)

    # 残留白弧检测
    row = out[5, :260]
    peaks = [x for x in range(8, 252)
             if row[x] - row[x - 8] > 10 and row[x] - row[x + 8] > 10]
    if peaks:
        print('  ⚠ y=5 行仍有残留弧，x =', peaks[:6])
    else:
        print('  ✓ 无残留白弧')
    return out


# ---------------------------------------------------------------- 灰度 LUT

def build_lut(top, bottom, gamma):
    lut = np.arange(256, dtype=float)
    t = np.clip(lut / BG, 0, 1)
    bg_mapped = bottom + (top - bottom) * (t ** gamma)
    out = np.where(lut <= BG, bg_mapped, 0.0)

    seg = (lut > BG) & (lut <= L1)
    u = (lut[seg] - BG) / (L1 - BG)
    out[seg] = top + (L1 - top) * u

    out[lut > L1] = lut[lut > L1]
    out = np.clip(out, 0, 255)

    if not np.all(np.diff(out) >= -1e-9):
        raise ValueError('LUT 不单调（top=%.1f bottom=%.1f），会造出反相色带'
                         % (top, bottom))
    return out


# ---------------------------------------------------------------- Lab 着色
#
# 在 Lab 空间给 ab 通道加偏移，L 保持原样。
# 好处：亮度关系完全保留 → 线条对比度不变，不会因为着色变灰。
# D65 白点。

_RGB2XYZ = np.array([
    [0.4124564, 0.3575761, 0.1804375],
    [0.2126729, 0.7151522, 0.0721750],
    [0.0193339, 0.1191920, 0.9503041],
])
_XYZ2RGB = np.linalg.inv(_RGB2XYZ)
_WHITE = np.array([0.95047, 1.0, 1.08883])


def _f(t):
    return np.where(t > 0.008856, np.cbrt(t), 7.787 * t + 16.0 / 116.0)


def _finv(t):
    return np.where(t > 0.206893, t ** 3, (t - 16.0 / 116.0) / 7.787)


def rgb_to_lab(rgb):
    """rgb 归一化到 0..1。"""
    xyz = rgb @ _RGB2XYZ.T / _WHITE
    fx, fy, fz = _f(xyz[..., 0]), _f(xyz[..., 1]), _f(xyz[..., 2])
    L = 116.0 * fy - 16.0
    a = 500.0 * (fx - fy)
    b = 200.0 * (fy - fz)
    return np.stack([L, a, b], axis=-1)


def lab_to_rgb(lab):
    L, a, b = lab[..., 0], lab[..., 1], lab[..., 2]
    fy = (L + 16.0) / 116.0
    fx = fy + a / 500.0
    fz = fy - b / 200.0
    xyz = np.stack([fx, fy, fz], axis=-1)
    xyz = _finv(xyz) * _WHITE
    rgb = xyz @ _XYZ2RGB.T
    return np.clip(rgb, 0, 1)


def tint(gray, a_shift, b_shift):
    """给灰度图着色。gray 是 0..255 的 2D 数组。"""
    g = np.clip(gray / 255.0, 0, 1)
    rgb = np.stack([g, g, g], axis=-1)
    lab = rgb_to_lab(rgb)
    lab[..., 1] += a_shift
    lab[..., 2] += b_shift
    return lab_to_rgb(lab) * 255.0


# ---------------------------------------------------------------- 变体表
#
# 参考主流深色图标的配色习惯：低饱和、中高明度，色相彼此拉开。
#   a>0 偏红/品红，a<0 偏绿；b>0 偏黄，b<0 偏蓝。
#
# 灰度族（tint = None）：只改背景亮度区间
# 彩色族：先按灰度配方做底，再加 ab 偏移

VARIANTS = [
    # ---- 灰阶（主图标是墨黑，不在此表）----
    dict(id='AppIcon-Deep',     zh='深空',   top=16.0,  bottom=0.0,  gamma=1.75),
    dict(id='AppIcon-Charcoal', zh='炭灰',   top=60.0,  bottom=14.0, gamma=1.10),
    dict(id='AppIcon-Slate',    zh='石板',   top=76.0,  bottom=30.0, gamma=1.00),

    # ---- 彩色族：都基于一个偏亮的底，保证明暗层次看得清 ----
    dict(id='AppIcon-Indigo',   zh='靛蓝',   top=72.0,  bottom=18.0, gamma=1.15, tint=(-2.0, -22.0)),
    dict(id='AppIcon-Violet',   zh='暮紫',   top=76.0,  bottom=20.0, gamma=1.15, tint=(14.0, -20.0)),
    dict(id='AppIcon-Teal',     zh='青岚',   top=68.0,  bottom=16.0, gamma=1.15, tint=(-18.0, -6.0)),
    dict(id='AppIcon-Forest',   zh='松绿',   top=64.0,  bottom=14.0, gamma=1.15, tint=(-22.0, 10.0)),
    dict(id='AppIcon-Ember',    zh='焰橙',   top=74.0,  bottom=18.0, gamma=1.15, tint=(12.0, 20.0)),
    dict(id='AppIcon-Rose',     zh='绯红',   top=76.0,  bottom=20.0, gamma=1.15, tint=(24.0, 4.0)),
    dict(id='AppIcon-Steel',    zh='钢青',   top=70.0,  bottom=22.0, gamma=1.05, tint=(-6.0, -12.0)),
]


# ---------------------------------------------------------------- 写文件

def save_appiconset(name, rgb_img):
    d = os.path.join(ASSETS, name + '.appiconset')
    os.makedirs(d, exist_ok=True)
    p = os.path.join(d, 'icon-1024.png')
    Image.fromarray(rgb_img.round().clip(0, 255).astype(np.uint8), 'RGB').save(
        p, 'PNG', optimize=True)
    with io.open(os.path.join(d, 'Contents.json'), 'w',
                 encoding='utf-8', newline='\n') as f:
        json.dump({
            'images': [{'filename': 'icon-1024.png', 'idiom': 'universal',
                        'platform': 'ios', 'size': '1024x1024'}],
            'info': {'author': 'xcode', 'version': 1},
        }, f, ensure_ascii=False, indent=2)
        f.write('\n')
    return p


def save_imageset(name, rgb_img):
    d = os.path.join(ASSETS, name + '.imageset')
    os.makedirs(d, exist_ok=True)
    im = Image.fromarray(rgb_img.round().clip(0, 255).astype(np.uint8), 'RGB')
    im.resize((PREVIEW, PREVIEW), Image.LANCZOS).save(
        os.path.join(d, 'preview.png'), 'PNG', optimize=True)
    with io.open(os.path.join(d, 'Contents.json'), 'w',
                 encoding='utf-8', newline='\n') as f:
        json.dump({
            'images': [{'filename': 'preview.png', 'idiom': 'universal', 'scale': '1x'}],
            'info': {'author': 'xcode', 'version': 1},
        }, f, ensure_ascii=False, indent=2)
        f.write('\n')


def arc_peaks(L):
    row = L[5, :260]
    return [x for x in range(8, 252)
            if row[x] - row[x - 8] > 10 and row[x] - row[x + 8] > 10][:5]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--raw', help='原始白底设计稿，重建主图标')
    args = ap.parse_args()

    if args.raw:
        print('从设计稿重建主图标...')
        base = rebuild_from_raw(args.raw)
        p = save_appiconset('AppIcon', np.stack([base, base, base], -1))
        print('  AppIcon (墨黑) %.1f KB' % (os.path.getsize(p) / 1024))
        save_imageset('IconPreviewDefault', np.stack([base, base, base], -1))
    else:
        print('读取现有主图标...')
        im = Image.open(MAIN_ICON).convert('RGB')
        if im.size != (SIZE, SIZE):
            im = im.resize((SIZE, SIZE), Image.LANCZOS)
        base = np.array(im).astype(float).mean(axis=2)

    print('  主图标四角: %s' % ' '.join('%.0f' % base[y, x]
                                        for y, x in [(2, 2), (2, -3), (-3, 2), (-3, -3)]))
    print('  y=5 残留弧: %s' % (arc_peaks(base) or '无'))

    print()
    print('%-22s %-6s %7s  %s' % ('资源名', '名称', '大小', '状态'))
    print('-' * 68)

    for v in VARIANTS:
        lut = build_lut(v['top'], v['bottom'], v['gamma'])
        gray = lut[np.clip(base.astype(int), 0, 255)]

        if v.get('tint'):
            a_shift, b_shift = v['tint']
            rgb = tint(gray, a_shift, b_shift)
        else:
            rgb = np.stack([gray, gray, gray], -1)

        p = save_appiconset(v['id'], rgb)
        save_imageset('IconPreview' + v['id'].replace('AppIcon-', ''), rgb)

        L = rgb.mean(axis=2)
        corners = '/'.join('%.0f' % L[y, x] for y, x in [(2, 2), (2, -3), (-3, 2), (-3, -3)])
        status = 'OK' if not arc_peaks(L) else '有残留弧!'

        print('%-22s %-6s %6.0f KB  角=%s  %s'
              % (v['id'], v['zh'], os.path.getsize(p) / 1024, corners, status))

    print()
    print('共 %d 个备选 + 1 个主图标' % len(VARIANTS))


if __name__ == '__main__':
    main()
