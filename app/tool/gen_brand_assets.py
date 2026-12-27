"""从 PF 桌面端品牌资产生成 Android 图标与启动图。

源：PF 仓库（唯一品牌来源，禁止另画）：
- crates/app/assets/icon/pi-flash-512.png（黑底白标）→ launcher 图标
- crates/app/assets/icons/logo-marks.svg（几何）→ 启动页 logo（Flutter 侧直接画 svg）

启动页对齐桌面启动页（crates/app/src/startup.rs splash_view）：
底色 #202020 深炭灰 + 居中 logo-marks，盒 106dp，颜色 #A1A1A1，无转圈无文字。
（墨迹占盒 51.7% ⇒ 墨迹高 ~55dp，同桌面注释。）

产物（app/android/app/src/main/res/）：
- mipmap-*/ic_launcher.png               传统图标（48dp 基准）
- mipmap-*/ic_launcher_foreground.png    自适应图标前景（108dp 画布）
- drawable-*/launch_logo.png             启动 logo（106dp 盒、#A1A1A1）
- values/colors.xml                      pf_splash_bg / ic_launcher_background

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

# 桌面启动页令牌（appearance/startup.rs splash_view）
SPLASH_BG = '#202020'
SPLASH_LOGO = (0xA1, 0xA1, 0xA1)   # 0xa1a1a1
SPLASH_LOGO_BOX_DP = 106           # 盒 106 = 原始 88 的 1.2 倍
SPLASH_LOGO_INK_FRAC = 0.517       # 墨迹占盒 51.7%（v5 裸标）⇒ 墨迹高 ~55dp
# Android 12+ 系统 SplashScreen 把 animatedIcon 当 288dp 盒缩放渲染，
# 预-12 的 windowBackground 按 intrinsic dp 画：两种都把 PNG 画成 288dp 盒，
# 墨迹保持 55dp（= 106*0.517），与桌面 splash_view / Flutter 启动页同大。
LAUNCH_LOGO_CANVAS_DP = 288


def ink_alpha(src: Image.Image) -> Image.Image:
    """黑底白标 → alpha 掩膜（白=不透明）。"""
    return src.convert('L')


def tinted_marks(src: Image.Image, color: tuple, alpha: float = 1.0) -> Image.Image:
    """黑底白标 → 纯色 logo（透明底，逐像素 alpha 取自灰度）。"""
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


def clean(dir_rel: str) -> None:
    """删掉旧版本残留（如 drawable-night-*）。"""
    import shutil
    path = os.path.join(RES, dir_rel)
    if os.path.isdir(path):
        shutil.rmtree(path)
        print('removed', dir_rel)


def main() -> None:
    src_path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_SRC
    src = Image.open(src_path).convert('RGB')

    # 启动 logo：透明底 #A1A1A1 标，画布 288dp，墨迹高 55dp（同桌面 106 盒）
    marks = tinted_marks(src, SPLASH_LOGO)
    alpha = ink_alpha(src)
    tight = marks.crop(alpha.getbbox())  # 墨迹紧裁（335x226 比例）
    for name, scale in DENSITIES.items():
        box_px = round(LAUNCH_LOGO_CANVAS_DP * scale)
        ink_h = round(SPLASH_LOGO_BOX_DP * SPLASH_LOGO_INK_FRAC * scale)
        ink_w = round(ink_h * tight.width / tight.height)
        canvas = Image.new('RGBA', (box_px, box_px), (0, 0, 0, 0))
        scaled = tight.resize((ink_w, ink_h), Image.LANCZOS)
        canvas.alpha_composite(
            scaled, ((box_px - ink_w) // 2, (box_px - ink_h) // 2))
        write_png(canvas, f'drawable-{name}/launch_logo.png')

        # 传统 mipmap 图标：整张 512 直接缩（黑底白标=桌面 exe 同款 tile）
        legacy_px = round(48 * scale)
        write_png(src.resize((legacy_px, legacy_px), Image.LANCZOS),
                  f'mipmap-{name}/ic_launcher.png')

        # 自适应图标前景：108dp 画布。墨迹宽 50%（闪电斜体尖端距圆边留
        # 3~4dp 呼吸感）；光学下移 2%（P 的视觉质心偏上、闪电尖端朝上，
        # 几何居中看着「顶上边悬下边」，下移后上留白略大于下留白才正）。
        marks_white = tinted_marks(src, (255, 255, 255), 1.0)
        alpha_w = marks_white.getchannel('A').point(lambda a: 255 if a > 8 else 0)
        tight_w = marks_white.crop(alpha_w.getbbox())
        fg_px = round(108 * scale)
        fg = Image.new('RGBA', (fg_px, fg_px), (0, 0, 0, 0))
        target_w = round(fg_px * 0.50)
        target_h = round(target_w * tight_w.height / tight_w.width)
        scaled_w = tight_w.resize((target_w, target_h), Image.LANCZOS)
        bias = round(fg_px * 0.01)  # 光学下移 ~1dp（2% 会偏下）
        fg.alpha_composite(
            scaled_w,
            ((fg_px - target_w) // 2, (fg_px - target_h) // 2 + bias))
        write_png(fg, f'mipmap-{name}/ic_launcher_foreground.png')

    # 去掉旧版本按主题日夜生成的残留
    for suffix in ('-night',):
        clean(f'drawable{suffix}-mdpi')
        clean(f'drawable{suffix}-hdpi')
        clean(f'drawable{suffix}-xhdpi')
        clean(f'drawable{suffix}-xxhdpi')
        clean(f'drawable{suffix}-xxxhdpi')
        clean(f'values{suffix}')

    colors = os.path.join(RES, 'values', 'colors.xml')
    os.makedirs(os.path.dirname(colors), exist_ok=True)
    with open(colors, 'w', encoding='utf-8', newline='\n') as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n'
                '<resources>\n'
                f'    <color name="pf_splash_bg">{SPLASH_BG}</color>\n'
                '    <color name="ic_launcher_background">#000000</color>\n'
                '</resources>\n')
    print('wrote values/colors.xml')


if __name__ == '__main__':
    main()
