"""从 PF 桌面端品牌资产生成 Android 图标与启动图。

源：PF 仓库（唯一品牌来源，禁止另画）：
- crates/app/assets/icon/pi-flash-512.png（黑底白标）→ launcher 图标
- crates/app/assets/icons/logo-marks.svg（几何）→ 启动页水印

启动页对齐桌面「加载页」规范（session/mod.rs loading_body + new_session.rs
logo_backdrop）：主题色底（浅 mist #f4f8f7 / 深 night owl #011627）+ 文字色
低 alpha 水印（浅 6%=0x10、深 10%=0x1a）。

产物（app/android/app/src/main/res/）：
- mipmap-*/ic_launcher.png               传统图标（48dp 基准）
- mipmap-*/ic_launcher_foreground.png    自适应图标前景（108dp 画布）
- drawable-*/launch_logo.png             启动水印（浅色变体）
- drawable-night-*/launch_logo.png       启动水印（深色变体）
- values[-night]/colors.xml              pf_splash_bg / ic_launcher_background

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

# 桌面 PF 主题令牌（appearance/theme.rs）：底色与文字色
BG_LIGHT = (0xF4, 0xF8, 0xF7)   # mist bg
BG_DARK = (0x01, 0x16, 0x27)    # night owl bg
TEXT_LIGHT = (0x20, 0x2E, 0x2B)  # mist text
TEXT_DARK = (0xD6, 0xDE, 0xEB)   # night owl text
ALPHA_LIGHT = 0x10 / 255.0       # logo_backdrop 浅色 6%
ALPHA_DARK = 0x1A / 255.0        # logo_backdrop 深色 10%


def tinted_marks(src: Image.Image, color: tuple, alpha: float) -> Image.Image:
    """黑底白标 → 纯色低 alpha 水印（透明底）。"""
    out = Image.new('RGBA', src.size)
    px = out.load()
    gray = src.convert('L').load()
    w, h = src.size
    for y in range(h):
        for x in range(w):
            a = round(gray[x, y] * alpha)
            px[x, y] = (color[0], color[1], color[2], a)
    return out


def write_png(img: Image.Image, rel_path: str) -> None:
    path = os.path.join(RES, rel_path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, 'PNG')
    print('wrote', rel_path, img.size)


def main() -> None:
    src_path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_SRC
    src = Image.open(src_path).convert('RGB')

    # 启动水印：文字色低 alpha（浅 6% / 深 10%），尺寸对齐桌面 32% 视口高
    light_marks = tinted_marks(src, TEXT_LIGHT, ALPHA_LIGHT)
    dark_marks = tinted_marks(src, TEXT_DARK, ALPHA_DARK)
    for name, scale in DENSITIES.items():
        splash_px = round(300 * scale)  # 水印盒 ≈ 视口高 32%（Pixel 6 ~914dp 高）
        write_png(light_marks.resize((splash_px, splash_px), Image.LANCZOS),
                  f'drawable-{name}/launch_logo.png')
        write_png(dark_marks.resize((splash_px, splash_px), Image.LANCZOS),
                  f'drawable-night-{name}/launch_logo.png')

        # 传统 mipmap 图标：整张 512 直接缩（黑底白标=桌面 exe 同款 tile）
        legacy_px = round(48 * scale)
        write_png(src.resize((legacy_px, legacy_px), Image.LANCZOS),
                  f'mipmap-{name}/ic_launcher.png')

        # 自适应图标前景：108dp 画布，标宽占 56%（在 66dp 安全区内）
        marks_white = tinted_marks(src, (255, 255, 255), 1.0)
        alpha = marks_white.getchannel('A').point(lambda a: 255 if a > 8 else 0)
        tight = marks_white.crop(alpha.getbbox())
        fg_px = round(108 * scale)
        fg = Image.new('RGBA', (fg_px, fg_px), (0, 0, 0, 0))
        target_w = round(fg_px * 0.56)
        target_h = round(target_w * tight.height / tight.width)
        scaled = tight.resize((target_w, target_h), Image.LANCZOS)
        fg.alpha_composite(scaled, ((fg_px - target_w) // 2, (fg_px - target_h) // 2))
        write_png(fg, f'mipmap-{name}/ic_launcher_foreground.png')

    for suffix, bg in (('', BG_LIGHT), ('-night', BG_DARK)):
        colors = os.path.join(RES, f'values{suffix}', 'colors.xml')
        os.makedirs(os.path.dirname(colors), exist_ok=True)
        hexv = '#%02X%02X%02X' % bg
        with open(colors, 'w', encoding='utf-8', newline='\n') as f:
            f.write('<?xml version="1.0" encoding="utf-8"?>\n'
                    '<resources>\n'
                    f'    <color name="pf_splash_bg">{hexv}</color>\n'
                    '    <color name="ic_launcher_background">#000000</color>\n'
                    '</resources>\n')
        print('wrote', f'values{suffix}/colors.xml')


if __name__ == '__main__':
    main()
