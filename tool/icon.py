"""Draws Canto's icon for every platform: an open book made of sound bars.

    python3 tool/icon.py [preview.png]

Needs Pillow. With an argument it also saves a sheet to look at.
"""
import math
import os
import sys

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BLACK, WHITE = '#000000', '#FFFFFF'

# Everything is measured on a square of 1024.
WIDE = 74
STEP = 106


def bars():
    """The bars from left to right: middle, top and bottom."""
    out = []
    for i in range(-3, 4):
        x = 512 + i * STEP
        away = abs(i) / 3
        # The upper and lower edge of a page: low at the spine, highest in the
        # middle of the page, and a little lower again outside.
        lift = 86 * math.sin(away * math.pi * .78)
        top, bottom = 356 - lift, 760 - lift
        if i == 0:
            top += 4
            bottom += 4
        out.append((x, top, bottom))
    return out


def draw(ink, ground, size, scale=1.0):
    """A square picture, drawn large and made smaller for soft edges."""
    n = 2048
    big = Image.new('RGBA', (n, n), ground or (0, 0, 0, 0))
    pen = ImageDraw.Draw(big)

    def at(v):
        return (512 + (v - 512) * scale) * n / 1024

    for x, top, bottom in bars():
        pen.rounded_rectangle(
            [at(x - WIDE / 2), at(top), at(x + WIDE / 2), at(bottom)],
            WIDE / 2 * scale * n / 1024, fill=ink)
    return big.resize((size, size), Image.LANCZOS)


def rounded(image, inset, radius):
    """The shape macOS and older Android versions expect from the app itself."""
    n = image.width
    mask = Image.new('L', (n * 4, n * 4), 0)
    edge = n * 4 * inset
    ImageDraw.Draw(mask).rounded_rectangle(
        [edge, edge, n * 4 - edge, n * 4 - edge], n * 4 * radius, fill=255)
    out = Image.new('RGBA', (n, n), (0, 0, 0, 0))
    out.paste(image, (0, 0), mask.resize((n, n), Image.LANCZOS))
    return out


def vector(ink, scale, dp):
    """An Android drawable. Launchers cut the outer third of its canvas off."""
    out = ['<vector xmlns:android="http://schemas.android.com/apk/res/android"',
           f'    android:width="{dp}dp" android:height="{dp}dp"',
           '    android:viewportWidth="1024" android:viewportHeight="1024">',
           '    <group android:pivotX="512" android:pivotY="512"'
           f' android:scaleX="{scale}" android:scaleY="{scale}">']
    r = WIDE / 2
    for x, top, bottom in bars():
        path = (f'M{x - r:g} {top + r:.0f}A{r:g} {r:g} 0 0 1 {x + r:g} {top + r:.0f}'
                f'L{x + r:g} {bottom - r:.0f}A{r:g} {r:g} 0 0 1 {x - r:g} {bottom - r:.0f}Z')
        out.append(f'        <path android:pathData="{path}" android:fillColor="{ink}" />')
    return '\n'.join(out + ['    </group>', '</vector>', ''])


def put(path, image):
    path = f'{ROOT}/{path}'
    os.makedirs(os.path.dirname(path), exist_ok=True)
    image.save(path, optimize=True)


def write(path, text):
    path = f'{ROOT}/{path}'
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', encoding='utf-8') as file:
        file.write(text)


def main():
    # iOS picks one for its light, dark and tinted home screens.
    ios = 'ios/Runner/Assets.xcassets/AppIcon.appiconset'
    put(f'{ios}/light.png', draw(BLACK, WHITE, 1024).convert('RGB'))
    put(f'{ios}/dark.png', draw(WHITE, '#111111', 1024).convert('RGB'))
    put(f'{ios}/tinted.png', draw(WHITE, BLACK, 1024).convert('RGB'))

    mac = rounded(draw(BLACK, WHITE, 1024, .84), 100 / 1024, 185 / 1024)
    for size in (16, 32, 64, 128, 256, 512, 1024):
        put(f'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{size}.png',
            mac.resize((size, size), Image.LANCZOS))

    res = 'android/app/src/main/res'
    write(f'{res}/drawable/ic_launcher_foreground.xml', vector(BLACK, .62, 108))
    write(f'{res}/drawable/ic_notification.xml', vector(WHITE, 1.2, 24))
    write(f'{res}/mipmap-anydpi-v26/ic_launcher.xml',
          '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
          '    <background android:drawable="@android:color/white" />\n'
          '    <foreground android:drawable="@drawable/ic_launcher_foreground" />\n'
          '    <monochrome android:drawable="@drawable/ic_launcher_foreground" />\n'
          '</adaptive-icon>\n')
    for name, size in (('mdpi', 48), ('hdpi', 72), ('xhdpi', 96), ('xxhdpi', 144), ('xxxhdpi', 192)):
        put(f'{res}/mipmap-{name}/ic_launcher.png',
            rounded(draw(BLACK, WHITE, size * 4), .04, .2).resize((size, size), Image.LANCZOS))

    for size in (192, 512):
        put(f'web/icons/Icon-{size}.png', rounded(draw(BLACK, WHITE, size), 0, .22))
        put(f'web/icons/Icon-maskable-{size}.png', draw(BLACK, WHITE, size, .84).convert('RGB'))
    # Seen on light and dark tabs.
    put('web/favicon.png', rounded(draw(BLACK, WHITE, 64, 1.15), 0, .2))

    if len(sys.argv) > 1:
        sheet = Image.new('RGB', (1000, 260), '#8899AA')
        for i, (ink, ground) in enumerate(((BLACK, WHITE), (WHITE, '#111111'))):
            icon = rounded(draw(ink, ground, 200), 0, .22)
            sheet.paste(icon, (30 + i * 230, 30), icon)
        sheet.paste(mac.resize((220, 220)), (490, 20), mac.resize((220, 220)))
        for i, size in enumerate((64, 32, 16)):
            icon = mac.resize((size, size), Image.LANCZOS)
            sheet.paste(icon, (730 + i * 80, 40), icon)
        sheet.save(sys.argv[1])


if __name__ == '__main__':
    main()
