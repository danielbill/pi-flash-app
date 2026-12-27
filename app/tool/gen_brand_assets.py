"""从 PF 桌面端品牌 logo 生成 Android 图标与启动图。

源：PF 仓库 `crates/app/assets/icon/pi-flash-512.png`（黑底白标，唯一品牌来源，禁止另画）。
产物（app/android/app/src/main/res/）：
- mipmap-*/ic_launcher.png                  传统图标（48/72/96/144/192）
- mipmap-*/ic_launcher_foreground.png       自适应图标前景（白标透明底，108dp 画布）
- drawable-*/launch_logo.png                启动界面居中白标（128dp）
- values/colors.xml                         ic_launcher_background = 黑

用法：python tool/gen_brand_assets.py [源 png]
"""
import os
import sys

from PIL import Image

RES = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   'android', 'app', 'src', 'main', 'res')
_APP_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
_REPO_PARENT = os.path.dirname(os.path.dirname(_APP_DIR))  # ai_workspace
DEFAULT_SRC = os.path.join(
    _REPO_PARENT, 'pi-flash', 'crates', 'app', 'assets', 'icon', 'pi-flash-512.png')

DENSITIES = {'mdpi': 1.0, 'hdpi': 1.5, 'xhdpi': 2.0, 'xxhdpi': 3.0, 'xxxhdpi': 4.0}


def white_marks_on_transparent(src: Image.Image) -> Image.Image:
    """黑底白标 → 白标透明底（保留原几何与留白）。"""
    rgba = Image.new('RGBA', src.size)
    px = rgba.load()
    gray = src.convert('L').load()
    w, h = src.size
    for y in range(h):
        for x in range(w):
            v = gray[x, y]
            px[x, y] = (255, 255, 255, v)
    return rgba


def write_png(img: Image.Image, rel_path: str) -> None:
    path = os.path.join(RES, rel_path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, 'PNG')
    print('wrote', rel_path, img.size)


def main() -> None:
    src_path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_SRC
    src = Image.open(src_path).convert('RGB')
    marks = white_marks_on_transparent(src)

    # 裁剪到白标实际 bbox（用于自适应前景 / 启动图精确居中）
    alpha = marks.getchannel('A').point(lambda a: 255 if a > 8 else 0)
    bbox = alpha.getbbox()
    tight = marks.crop(bbox)

    for name, scale in DENSITIES.items():
        # 传统 mipmap 图标：整张 512 直接缩（黑底白标=桌面同款 tile）
        legacy_px = round(48 * scale)
        write_png(src.resize((legacy_px, legacy_px), Image.LANCZOS),
                  f'mipmap-{name}/ic_launcher.png')

        # 自适应图标前景：108dp 画布，标宽占 56%（在 66dp 安全区内）
        fg_px = round(108 * scale)
        fg = Image.new('RGBA', (fg_px, fg_px), (0, 0, 0, 0))
        target_w = round(fg_px * 0.56)
        target_h = round(target_w * tight.height / tight.width)
        scaled = tight.resize((target_w, target_h), Image.LANCZOS)
        fg.alpha_composite(scaled, ((fg_px - target_w) // 2, (fg_px - target_h) // 2))
        write_png(fg, f'mipmap-{name}/ic_launcher_foreground.png')

        # 启动图：黑屏居中白标，128dp 画布，标宽占 68%
        logo_px = round(128 * scale)
        logo = Image.new('RGBA', (logo_px, logo_px), (0, 0, 0, 0))
        lw = round(logo_px * 0.68)
        lh = round(lw * tight.height / tight.width)
        logo.alpha_composite(tight.resize((lw, lh), Image.LANCZOS),
                             ((logo_px - lw) // 2, (logo_px - lh) // 2))
        write_png(logo, f'drawable-{name}/launch_logo.png')

    colors = os.path.join(RES, 'values', 'colors.xml')
    os.makedirs(os.path.dirname(colors), exist_ok=True)
    with open(colors, 'w', encoding='utf-8', newline='\n') as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n'
                '<resources>\n'
                '    <color name="ic_launcher_background">#000000</color>\n'
                '</resources>\n')
    print('wrote values/colors.xml')


if __name__ == '__main__':
    main()
