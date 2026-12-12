#!/usr/bin/env python3
"""Generate App Store editorial title art assets for B2nd PixelBox.

Usage:
    python3 marketing/make_title_art.py

Outputs 4 sizes per language (zh-Hant, en, zh-Hans, ja, ko) as RGB PNGs (no alpha)
and quality-95 JPEGs under ~/Desktop/AppStoreTitleArt/<lang>/, plus safe-zone
debug copies under ~/Desktop/AppStoreTitleArt/_debug/.
Verifies every generated file with macOS `sips` and fails loudly on any mismatch.
"""

from __future__ import annotations

import glob
import os
import shutil
import subprocess
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

REPO_ROOT = Path(__file__).resolve().parent.parent
MASCOT_PATH = REPO_ROOT / "Assets.xcassets" / "PixelBanana.imageset" / "PixelBanana.png"
SHOTS_ROOT = Path.home() / "Desktop" / "AppStoreShots"
OUTPUT_ROOT = Path.home() / "Desktop" / "AppStoreTitleArt"
DEBUG_DIR = OUTPUT_ROOT / "_debug"

SIZES: list[tuple[int, int]] = [
    (5244, 2950),
    (3840, 1646),
    (3840, 2560),
    (1920, 1280),
]

SAFE_WIDTH_FRAC = 0.60
SAFE_HEIGHT_FRAC = 0.70

TAGLINES: dict[str, str] = {
    "zh-Hant": "9 大本機影音與照片工具，一鍵快速處理",
    "en": "9 Native Video & Photo Tools, Built for Speed",
    "zh-Hans": "9 大本机影音与照片工具，一键快速处理",
    "ja": "動画も写真も、9つのツールでサクッと変換",
    "ko": "동영상과 사진을 한 번에, 9가지 네이티브 도구",
}

PILLS: dict[str, list[str]] = {
    "zh-Hant": ["0 廣告", "0 訂閱", "本機處理"],
    "en": ["No Ads", "No Subscriptions", "On-Device"],
    "zh-Hans": ["0 广告", "0 订阅", "本机处理"],
    "ja": ["広告なし", "サブスクなし", "端末内処理"],
    "ko": ["광고 없음", "구독 없음", "기기 내 처리"],
}


def find_pingfang() -> str:
    """Locate macOS PingFang.ttc across System Fonts or MobileAsset directories."""
    candidates = [
        "/System/Library/Fonts/PingFang.ttc",
        *sorted(glob.glob("/System/Library/AssetsV2/**/PingFang.ttc", recursive=True)),
    ]
    for path in candidates:
        if os.path.isfile(path):
            return path
    return "/System/Library/Fonts/STHeiti Medium.ttc"


PINGFANG_PATH = find_pingfang()


def load_title_font(size: int) -> ImageFont.FreeTypeFont:
    """SF Pro Rounded Heavy (fallback to Avenir Next Heavy)."""
    sf_rounded = "/System/Library/Fonts/SFNSRounded.ttf"
    if os.path.isfile(sf_rounded):
        font = ImageFont.truetype(sf_rounded, size=size)
        try:
            font.set_variation_by_name(b"Heavy")
        except Exception:
            pass
        return font
    return ImageFont.truetype("/System/Library/Fonts/Avenir Next.ttc", size=size, index=8)


def load_body_font(lang: str, size: int, semibold: bool = False) -> ImageFont.FreeTypeFont:
    """Per-language CJK-capable font for taglines and glass pills."""
    if lang == "zh-Hant":
        idx = 10 if semibold else 6  # PingFang TC Semibold / Medium
        return ImageFont.truetype(PINGFANG_PATH, size=size, index=idx)
    if lang == "zh-Hans":
        idx = 11 if semibold else 7  # PingFang SC Semibold / Medium
        return ImageFont.truetype(PINGFANG_PATH, size=size, index=idx)
    if lang == "ja":
        ja_font = "/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc"
        if os.path.isfile(ja_font):
            return ImageFont.truetype(ja_font, size=size, index=0)
        return ImageFont.truetype("/System/Library/Fonts/Hiragino Sans GB.ttc", size=size, index=2)
    if lang == "ko":
        idx = 4 if semibold else 2  # Apple SD Gothic Neo SemiBold / Medium
        return ImageFont.truetype("/System/Library/Fonts/AppleSDGothicNeo.ttc", size=size, index=idx)
    # English: SF Pro Rounded Medium/Semibold
    sf_rounded = "/System/Library/Fonts/SFNSRounded.ttf"
    if os.path.isfile(sf_rounded):
        font = ImageFont.truetype(sf_rounded, size=size)
        try:
            font.set_variation_by_name(b"Semibold" if semibold else b"Medium")
        except Exception:
            pass
        return font
    return ImageFont.truetype(PINGFANG_PATH, size=size, index=10 if semibold else 6)


def lerp_rgb(c1: tuple[int, int, int], c2: tuple[int, int, int], t: float) -> tuple[int, int, int]:
    return (
        int(round(c1[0] + (c2[0] - c1[0]) * t)),
        int(round(c1[1] + (c2[1] - c1[1]) * t)),
        int(round(c1[2] + (c2[2] - c1[2]) * t)),
    )


def build_pastel_mesh_background(width: int, height: int) -> Image.Image:
    """Generate a light pastel mesh gradient matching the app's MeshBackdropView.

    Base diagonal gradient: sky blue #DCEBFF -> lavender #EBDDFF -> peach #FFE6D6,
    layered with 3 large soft colour blobs and a 5%-opacity pixel-dot pattern.
    """
    # Render smooth base gradient + blurred blobs at 1/4 resolution for speed and zero banding.
    small_w = max(240, width // 4)
    small_h = max(135, height // 4)

    sky = (220, 235, 255)       # #DCEBFF
    lavender = (235, 221, 255)  # #EBDDFF
    peach = (255, 230, 214)     # #FFE6D6

    base = Image.new("RGB", (small_w, small_h))
    px = base.load()
    denom = float(small_w + small_h - 2)
    for y in range(small_h):
        for x in range(small_w):
            t = (x + y) / denom
            if t < 0.5:
                px[x, y] = lerp_rgb(sky, lavender, t * 2.0)
            else:
                px[x, y] = lerp_rgb(lavender, peach, (t - 0.5) * 2.0)

    canvas_small = base.convert("RGBA")

    # 3 large soft pastel colour blobs
    blobs = Image.new("RGBA", (small_w, small_h), (0, 0, 0, 0))
    bdraw = ImageDraw.Draw(blobs)
    # Soft cyan-sky blob top-left
    bdraw.ellipse(
        (-int(small_w * 0.08), -int(small_h * 0.18), int(small_w * 0.44), int(small_h * 0.62)),
        fill=(145, 218, 255, 115),
    )
    # Soft lavender-violet blob top-center/right
    bdraw.ellipse(
        (int(small_w * 0.34), -int(small_h * 0.20), int(small_w * 0.92), int(small_h * 0.68)),
        fill=(218, 185, 255, 105),
    )
    # Soft warm peach-apricot blob bottom-right
    bdraw.ellipse(
        (int(small_w * 0.48), int(small_h * 0.36), int(small_w * 1.08), int(small_h * 1.18)),
        fill=(255, 198, 152, 120),
    )
    blur_r = max(24, int(round(min(small_w, small_h) * 0.24)))
    blobs = blobs.filter(ImageFilter.GaussianBlur(radius=blur_r))
    canvas_small = Image.alpha_composite(canvas_small, blobs)

    # Upscale cleanly to full target dimensions
    canvas = canvas_small.resize((width, height), Image.Resampling.BICUBIC)

    # Subtle 5% opacity pixel-dot pattern across the full canvas
    step = max(18, int(round(height * 0.016)))
    dot = max(2, int(round(step * 0.14)))
    tile = Image.new("RGBA", (step, step), (0, 0, 0, 0))
    tdraw = ImageDraw.Draw(tile)
    tdraw.rectangle((0, 0, dot - 1, dot - 1), fill=(30, 35, 64, 13))  # ~5% opacity

    dots_layer = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    for y in range(0, height, step):
        for x in range(0, width, step):
            dots_layer.paste(tile, (x, y))
    canvas = Image.alpha_composite(canvas, dots_layer)
    return canvas


def build_clean_phone(screenshot: Image.Image, target_phone_h: int) -> Image.Image:
    """Build a crisp rounded iPhone frame (RGBA, tight bounds, no shadow yet)."""
    scr_src_w, scr_src_h = screenshot.size
    bezel = max(7, int(round(target_phone_h * 0.022)))
    scr_h = target_phone_h - 2 * bezel
    scr_w = int(round(scr_h * (scr_src_w / scr_src_h)))
    phone_w = scr_w + 2 * bezel
    phone_h = target_phone_h

    outer_r = max(16, int(round(phone_w * 0.155)))
    inner_r = max(12, outer_r - bezel)

    phone = Image.new("RGBA", (phone_w, phone_h), (0, 0, 0, 0))
    pdraw = ImageDraw.Draw(phone)

    # Sleek dark-slate titanium frame
    pdraw.rounded_rectangle((0, 0, phone_w - 1, phone_h - 1), radius=outer_r, fill=(28, 32, 48, 255))
    rim_w = max(2, int(round(bezel * 0.16)))
    pdraw.rounded_rectangle(
        (0, 0, phone_w - 1, phone_h - 1),
        radius=outer_r,
        outline=(255, 255, 255, 115),
        width=rim_w,
    )

    # Clipped screenshot
    resized_shot = screenshot.convert("RGBA").resize((scr_w, scr_h), Image.Resampling.LANCZOS)
    mask = Image.new("L", (scr_w, scr_h), 0)
    mdraw = ImageDraw.Draw(mask)
    mdraw.rounded_rectangle((0, 0, scr_w - 1, scr_h - 1), radius=inner_r, fill=255)
    phone.paste(resized_shot, (bezel, bezel), mask)
    return phone


def render_tilted_phone_with_shadow(
    screenshot: Image.Image,
    target_phone_h: int,
    tilt_deg: float,
) -> tuple[Image.Image, tuple[int, int, int, int]]:
    """Render a tilted phone with a soft light-mode drop shadow.

    tilt_deg follows CSS/clockwise convention: negative tilts counter-clockwise (-6 deg),
    positive tilts clockwise (+4 deg).
    Returns (rgba_image, phone_body_bbox_inside_rgba).
    """
    phone = build_clean_phone(screenshot, target_phone_h)
    # PIL rotates counter-clockwise for positive angles, so negate tilt_deg.
    pil_angle = -tilt_deg
    rotated = phone.rotate(pil_angle, resample=Image.Resampling.BICUBIC, expand=True)

    pad = max(24, int(round(target_phone_h * 0.08)))
    cw = rotated.width + 2 * pad
    ch = rotated.height + 2 * pad

    # Build shadow from rotated phone's alpha silhouette
    shadow_layer = Image.new("RGBA", (cw, ch), (0, 0, 0, 0))
    alpha = rotated.getchannel("A")
    shadow_solid = Image.new("RGBA", rotated.size, (30, 35, 64, 58))
    offset_y = max(8, int(round(target_phone_h * 0.022)))
    offset_x = max(4, int(round(target_phone_h * 0.008)))
    shadow_layer.paste(shadow_solid, (pad + offset_x, pad + offset_y), alpha)
    shadow_layer = shadow_layer.filter(ImageFilter.GaussianBlur(radius=max(12, int(round(pad * 0.36)))))

    shadow_layer.alpha_composite(rotated, dest=(pad, pad))

    # Exact body bounding box inside shadow_layer
    body_bbox = rotated.getbbox() or (0, 0, rotated.width, rotated.height)
    shifted_bbox = (
        body_bbox[0] + pad,
        body_bbox[1] + pad,
        body_bbox[2] + pad,
        body_bbox[3] + pad,
    )
    return shadow_layer, shifted_bbox


def measure_text(draw: ImageDraw.ImageDraw, text: str, font: ImageFont.FreeTypeFont) -> tuple[int, int, int, int]:
    bbox = draw.textbbox((0, 0), text, font=font)
    return bbox[2] - bbox[0], bbox[3] - bbox[1], bbox[0], bbox[1]


def fit_font_size(
    draw: ImageDraw.ImageDraw,
    text: str,
    loader,
    start_size: int,
    max_width: int,
    min_size: int = 16,
) -> tuple[ImageFont.FreeTypeFont, int, int]:
    size = start_size
    while size > min_size:
        font = loader(size)
        w, h, _, _ = measure_text(draw, text, font)
        if w <= max_width:
            return font, w, h
        size = max(min_size, int(size * 0.94))
    font = loader(min_size)
    w, h, _, _ = measure_text(draw, text, font)
    return font, w, h


def render_gradient_text(
    text: str,
    font: ImageFont.FreeTypeFont,
    left_rgb: tuple[int, int, int],
    right_rgb: tuple[int, int, int],
) -> tuple[Image.Image, int, int]:
    """Render text filled with a smooth horizontal RGB gradient.

    Returns (rgba_image, bbox_left, bbox_top).
    """
    dummy = ImageDraw.Draw(Image.new("L", (1, 1)))
    bbox = dummy.textbbox((0, 0), text, font=font)
    tw = max(1, bbox[2] - bbox[0])
    th = max(1, bbox[3] - bbox[1])

    mask = Image.new("L", (tw, th), 0)
    mdraw = ImageDraw.Draw(mask)
    mdraw.text((-bbox[0], -bbox[1]), text, font=font, fill=255)

    # 1px-tall horizontal gradient stretched to (tw, th)
    strip = Image.new("RGBA", (tw, 1))
    spx = strip.load()
    denom = max(1, tw - 1)
    for x in range(tw):
        r, g, b = lerp_rgb(left_rgb, right_rgb, x / denom)
        spx[x, 0] = (r, g, b, 255)
    grad = strip.resize((tw, th), Image.Resampling.NEAREST)
    grad.putalpha(mask)
    return grad, bbox[0], bbox[1]


def build_mascot_with_glow(mascot_src: Image.Image, target_h: int) -> tuple[Image.Image, int]:
    """Nearest-neighbour integer upscale of PixelBanana with a soft white glow and subtle shadow."""
    pixel_scale = max(2, target_h // mascot_src.height)
    mw = mascot_src.width * pixel_scale
    mh = mascot_src.height * pixel_scale
    scaled = mascot_src.convert("RGBA").resize((mw, mh), Image.Resampling.NEAREST)

    pad = max(18, int(round(mh * 0.22)))
    layer = Image.new("RGBA", (mw + 2 * pad, mh + 2 * pad), (0, 0, 0, 0))
    alpha = scaled.getchannel("A")

    # Soft white outer glow
    white_glow = Image.new("RGBA", layer.size, (0, 0, 0, 0))
    white_glow.paste(Image.new("RGBA", scaled.size, (255, 255, 255, 220)), (pad, pad), alpha)
    white_glow = white_glow.filter(ImageFilter.GaussianBlur(radius=max(10, int(round(pad * 0.48)))))
    layer = Image.alpha_composite(layer, white_glow)

    # Subtle soft drop shadow underneath
    soft_shadow = Image.new("RGBA", layer.size, (0, 0, 0, 0))
    sy = max(4, int(round(mh * 0.04)))
    soft_shadow.paste(Image.new("RGBA", scaled.size, (30, 35, 64, 48)), (pad, pad + sy), alpha)
    soft_shadow = soft_shadow.filter(ImageFilter.GaussianBlur(radius=max(6, int(round(pad * 0.28)))))
    layer = Image.alpha_composite(layer, soft_shadow)

    layer.alpha_composite(scaled, dest=(pad, pad))
    return layer, pad


def build_glass_pill(text: str, font: ImageFont.FreeTypeFont, pad_x: int, pad_y: int) -> tuple[Image.Image, int]:
    """Render a frosted white glass pill (60% white, thin white border, soft shadow)."""
    dummy = ImageDraw.Draw(Image.new("L", (1, 1)))
    tw, th, tleft, ttop = measure_text(dummy, text, font)
    pw = tw + 2 * pad_x
    ph = th + 2 * pad_y
    radius = ph // 2

    shadow_pad = max(8, int(round(ph * 0.24)))
    layer = Image.new("RGBA", (pw + 2 * shadow_pad, ph + 2 * shadow_pad), (0, 0, 0, 0))

    # Soft shadow
    sdraw = ImageDraw.Draw(layer)
    sy = max(2, int(round(ph * 0.08)))
    sdraw.rounded_rectangle(
        (shadow_pad, shadow_pad + sy, shadow_pad + pw, shadow_pad + ph + sy),
        radius=radius,
        fill=(30, 35, 64, 30),
    )
    layer = layer.filter(ImageFilter.GaussianBlur(radius=max(4, int(round(shadow_pad * 0.42)))))

    # Glass pill fill (white 60% opacity) + crisp thin white border
    pdraw = ImageDraw.Draw(layer)
    pill_box = (shadow_pad, shadow_pad, shadow_pad + pw, shadow_pad + ph)
    pdraw.rounded_rectangle(pill_box, radius=radius, fill=(255, 255, 255, 153))
    border_w = max(1, int(round(ph * 0.035)))
    pdraw.rounded_rectangle(pill_box, radius=radius, outline=(255, 255, 255, 235), width=border_w)

    # Centered text in dark slate
    tx = shadow_pad + (pw - tw) // 2 - tleft
    ty = shadow_pad + (ph - th) // 2 - ttop
    pdraw.text((tx, ty), text, font=font, fill=(30, 35, 64, 240))
    return layer, shadow_pad


def compose_banner(
    mascot_src: Image.Image,
    home_shot: Image.Image,
    speed_shot: Image.Image,
    lang: str,
    width: int,
    height: int,
    debug_safe_zone: bool = False,
) -> Image.Image:
    canvas = build_pastel_mesh_background(width, height)

    # 3840x1646 is the wide search results banner (60% x 70% safe zone);
    # 5244x2950, 3840x2560, and 1920x1280 use a tighter 50% x 70% safe zone
    # with all content strictly inside 26%..74% width so iPhone product page
    # cropping (~55% centered width) never clips the mascot, text, or phones.
    is_wide_search = (width, height) == (3840, 1646)
    safe_w_frac = SAFE_WIDTH_FRAC if is_wide_search else 0.50
    safe_h_frac = SAFE_HEIGHT_FRAC

    safe_w = int(round(width * safe_w_frac))
    safe_h = int(round(height * safe_h_frac))
    safe_x0 = (width - safe_w) // 2
    safe_y0 = (height - safe_h) // 2
    safe_x1 = safe_x0 + safe_w
    safe_y1 = safe_y0 + safe_h

    if is_wide_search:
        content_x0 = safe_x0 + int(round(safe_w * 0.015))
        content_x1 = safe_x1 - int(round(safe_w * 0.015))
    else:
        # Strict 26%..74% horizontal margin inside the 50% safe zone (25%..75%).
        content_x0 = int(round(width * 0.26))
        content_x1 = int(round(width * 0.74))

    content_w = content_x1 - content_x0
    vert_margin = int(round(safe_h * (0.03 if is_wide_search else 0.07)))
    avail_h = safe_h - 2 * vert_margin

    # --- Right block: TWO tilted, slightly overlapped phones ---
    # Compact product-page layouts scale ~30% smaller than the wide search banner.
    max_cluster_w = int(round(content_w * (0.42 if is_wide_search else 0.41)))
    phone_h = int(round(avail_h * (0.82 if is_wide_search else 0.66)))

    while True:
        back_h = int(round(phone_h * 0.93))
        front_rgba, front_bbox = render_tilted_phone_with_shadow(home_shot, phone_h, tilt_deg=-6.0)
        back_rgba, back_bbox = render_tilted_phone_with_shadow(speed_shot, back_h, tilt_deg=4.0)

        front_bw = front_bbox[2] - front_bbox[0]
        front_bh = front_bbox[3] - front_bbox[1]
        back_bw = back_bbox[2] - back_bbox[0]
        back_bh = back_bbox[3] - back_bbox[1]

        dx = int(round(front_bw * 0.56))
        dy = -int(round(phone_h * 0.04))

        cluster_left = 0
        cluster_right = max(front_bw, dx + back_bw)
        cluster_top = min(0, dy)
        cluster_bottom = max(front_bh, dy + back_bh)
        cluster_w = cluster_right - cluster_left
        cluster_h = cluster_bottom - cluster_top

        if cluster_w <= max_cluster_w and cluster_h <= avail_h:
            break
        phone_h = int(phone_h * 0.93)

    column_gap = int(round(content_w * (0.045 if is_wide_search else 0.05)))
    left_w = max(120, content_w - cluster_w - column_gap)

    # --- Left block: Mascot + "B2nd PixelBox" + Tagline + 3 Glass Pills ---
    mascot_target_h = int(round(avail_h * (0.24 if is_wide_search else 0.175)))
    mascot_rgba, mascot_pad = build_mascot_with_glow(mascot_src, mascot_target_h)
    mascot_w = mascot_rgba.width - 2 * mascot_pad
    mascot_h = mascot_rgba.height - 2 * mascot_pad

    draw = ImageDraw.Draw(canvas)

    title_prefix = "B2nd "
    title_suffix = "PixelBox"
    title_full = title_prefix + title_suffix
    title_start = int(round(avail_h * (0.145 if is_wide_search else 0.10)))
    title_font, title_w, title_h = fit_font_size(
        draw, title_full, load_title_font, title_start, int(left_w * 0.98)
    )

    tagline = TAGLINES[lang]
    tag_start = int(round(avail_h * (0.056 if is_wide_search else 0.039)))
    tagline_font, tagline_w, tagline_h = fit_font_size(
        draw, tagline, lambda s: load_body_font(lang, s, semibold=False), tag_start, int(left_w * 0.98)
    )

    pill_texts = PILLS[lang]
    pill_font_size = max(12, int(round(avail_h * (0.038 if is_wide_search else 0.027))))
    pill_gap = max(8, int(round(left_w * 0.022)))
    while True:
        pfont = load_body_font(lang, pill_font_size, semibold=True)
        pad_x = max(10, int(round(pill_font_size * 0.80)))
        pad_y = max(6, int(round(pill_font_size * 0.40)))
        built_pills = [build_glass_pill(t, pfont, pad_x, pad_y) for t in pill_texts]
        total_pills_w = sum(img.width - 2 * sp for img, sp in built_pills) + pill_gap * (len(built_pills) - 1)
        if total_pills_w <= int(left_w * 0.99) or pill_font_size <= 12:
            break
        pill_font_size = max(12, int(pill_font_size * 0.92))
    pills_h = built_pills[0][0].height - 2 * built_pills[0][1]

    # Measure actual left block width so the entire (left + gap + phones) group centers cleanly
    actual_left_w = max(mascot_w, title_w, tagline_w, total_pills_w)
    group_w = actual_left_w + column_gap + cluster_w
    group_x = content_x0 + max(0, (content_w - group_w) // 2)

    left_x = group_x
    cluster_x = left_x + actual_left_w + column_gap
    cluster_y = safe_y0 + (safe_h - cluster_h) // 2

    if not is_wide_search:
        # Assert strict 26%..74% bounds on product-page sizes.
        assert left_x >= content_x0, f"left block overflows 26% bound: {left_x} < {content_x0}"
        assert cluster_x + cluster_w <= content_x1, (
            f"phone cluster overflows 74% bound: {cluster_x + cluster_w} > {content_x1}"
        )

    # Paste back phone (speed tool, +4 deg) first, then front phone (home screen, -6 deg).
    back_body_x = cluster_x + dx - cluster_left
    back_body_y = cluster_y + dy - cluster_top
    canvas.alpha_composite(back_rgba, dest=(back_body_x - back_bbox[0], back_body_y - back_bbox[1]))

    front_body_x = cluster_x - cluster_left
    front_body_y = cluster_y - cluster_top
    canvas.alpha_composite(front_rgba, dest=(front_body_x - front_bbox[0], front_body_y - front_bbox[1]))

    # Vertical stack for left block, centered inside safe_h
    gap_mascot_title = int(round(avail_h * (0.045 if is_wide_search else 0.036)))
    gap_title_tagline = int(round(avail_h * (0.036 if is_wide_search else 0.028)))
    gap_tagline_pills = int(round(avail_h * (0.052 if is_wide_search else 0.040)))

    stack_h = mascot_h + gap_mascot_title + title_h + gap_title_tagline + tagline_h + gap_tagline_pills + pills_h
    stack_y = safe_y0 + (safe_h - stack_h) // 2

    # On compact product-page sizes, center-align mascot, title, tagline, and pills on the text block;
    # on wide 3840x1646, keep mascot centered above the title block as well or left-aligned cleanly.
    if is_wide_search:
        mascot_x = left_x
        title_x = left_x
        tagline_x = left_x
        pills_start_x = left_x
    else:
        block_cx = left_x + actual_left_w // 2
        mascot_x = block_cx - mascot_w // 2
        title_x = block_cx - title_w // 2
        tagline_x = block_cx - tagline_w // 2
        pills_start_x = block_cx - total_pills_w // 2

    # Paste mascot above title
    canvas.alpha_composite(mascot_rgba, dest=(mascot_x - mascot_pad, stack_y - mascot_pad))

    # Draw title
    draw = ImageDraw.Draw(canvas)
    title_y = stack_y + mascot_h + gap_mascot_title
    _, _, title_left, title_top = measure_text(draw, title_full, title_font)
    title_baseline_x = title_x - title_left
    title_baseline_y = title_y - title_top

    draw.text((title_baseline_x, title_baseline_y), title_prefix, font=title_font, fill=(30, 35, 64, 255))

    prefix_advance = int(round(draw.textlength(title_prefix, font=title_font)))
    grad_img, gleft, gtop = render_gradient_text(
        title_suffix, title_font, left_rgb=(255, 184, 0), right_rgb=(255, 102, 0)
    )
    canvas.alpha_composite(grad_img, dest=(title_baseline_x + prefix_advance + gleft, title_baseline_y + gtop))

    # Draw tagline in #4A4F6A
    draw = ImageDraw.Draw(canvas)
    tagline_y = title_y + title_h + gap_title_tagline
    _, _, tag_left, tag_top = measure_text(draw, tagline, tagline_font)
    draw.text((tagline_x - tag_left, tagline_y - tag_top), tagline, font=tagline_font, fill=(74, 79, 106, 255))

    # Paste 3 glass pills
    pills_y = tagline_y + tagline_h + gap_tagline_pills
    px_cursor = pills_start_x
    for pill_img, sp in built_pills:
        canvas.alpha_composite(pill_img, dest=(px_cursor - sp, pills_y - sp))
        px_cursor += (pill_img.width - 2 * sp) + pill_gap

    # Optional safe-zone debug overlays
    if debug_safe_zone:
        draw = ImageDraw.Draw(canvas)
        border = max(4, int(round(min(width, height) * 0.003)))
        pct_w = int(round(safe_w_frac * 100))
        pct_h = int(round(safe_h_frac * 100))
        draw.rectangle(
            (safe_x0, safe_y0, safe_x1, safe_y1),
            outline=(230, 40, 120, 255),
            width=border,
        )
        label_font = load_body_font("en", max(20, int(round(height * 0.022))), semibold=True)
        label = f"SAFE ZONE {pct_w}% x {pct_h}% ({safe_w}x{safe_h})"
        lw, lh, _, lt = measure_text(draw, label, label_font)
        pad = 10
        draw.rectangle(
            (safe_x0, safe_y0, safe_x0 + lw + 2 * pad, safe_y0 + lh + 2 * pad),
            fill=(230, 40, 120, 235),
        )
        draw.text((safe_x0 + pad, safe_y0 + pad - lt), label, font=label_font, fill=(255, 255, 255, 255))

        # On wide 3840x1646, also overlay the inner 50% width guide for checking tight crops.
        if is_wide_search:
            w50 = int(round(width * 0.50))
            x50_0 = (width - w50) // 2
            x50_1 = x50_0 + w50
            draw.rectangle(
                (x50_0, safe_y0, x50_1, safe_y1),
                outline=(0, 140, 255, 255),
                width=border,
            )
            l50 = f"50% CHECK ({w50}x{safe_h})"
            lw2, lh2, _, lt2 = measure_text(draw, l50, label_font)
            draw.rectangle(
                (x50_1 - lw2 - 2 * pad, safe_y0, x50_1, safe_y0 + lh2 + 2 * pad),
                fill=(0, 140, 255, 235),
            )
            draw.text((x50_1 - lw2 - pad, safe_y0 + pad - lt2), l50, font=label_font, fill=(255, 255, 255, 255))

    # Flatten onto opaque RGB (no alpha channel)
    flat = Image.new("RGB", (width, height), (235, 221, 255))
    flat.paste(canvas, (0, 0), canvas.getchannel("A"))
    return flat


def compose_search_banner(
    mascot_src: Image.Image,
    home_shot: Image.Image,
    speed_shot: Image.Image,
    lang: str,
    width: int,
    height: int,
    debug_safe_zone: bool = False,
) -> Image.Image:
    """Vertically stacked Search-results variant for 3840x2560 and 1920x1280.

    Everything sits inside the centered 55% width x 75% height safe zone,
    and nothing is closer than 22% of width to the left or right edge.
    """
    canvas = build_pastel_mesh_background(width, height)

    safe_w = int(round(width * 0.55))
    safe_h = int(round(height * 0.75))
    safe_x0 = (width - safe_w) // 2
    safe_y0 = (height - safe_h) // 2
    safe_x1 = safe_x0 + safe_w
    safe_y1 = safe_y0 + safe_h

    # Enforce >= 22% margin from left/right edges (plus a little breathing room inside 55%).
    min_x = int(round(width * 0.22))
    max_x = int(round(width * 0.78))
    content_x0 = max(min_x, safe_x0 + int(round(safe_w * 0.025)))
    content_x1 = min(max_x, safe_x1 - int(round(safe_w * 0.025)))
    content_w = content_x1 - content_x0
    cx = width // 2

    # 1. Top: two tilted, overlapped phones (~45% of image height), centered horizontally.
    phone_h = int(round(height * 0.44))
    while True:
        back_h = int(round(phone_h * 0.93))
        front_rgba, front_bbox = render_tilted_phone_with_shadow(home_shot, phone_h, tilt_deg=-6.0)
        back_rgba, back_bbox = render_tilted_phone_with_shadow(speed_shot, back_h, tilt_deg=4.0)

        front_bw = front_bbox[2] - front_bbox[0]
        front_bh = front_bbox[3] - front_bbox[1]
        back_bw = back_bbox[2] - back_bbox[0]
        back_bh = back_bbox[3] - back_bbox[1]

        dx = int(round(front_bw * 0.58))
        dy = -int(round(phone_h * 0.03))

        cluster_left = 0
        cluster_right = max(front_bw, dx + back_bw)
        cluster_top = min(0, dy)
        cluster_bottom = max(front_bh, dy + back_bh)
        cluster_w = cluster_right - cluster_left
        cluster_h = cluster_bottom - cluster_top

        if cluster_w <= int(content_w * 0.94) and cluster_h <= int(height * 0.47):
            break
        phone_h = int(phone_h * 0.94)

    # 2. Below phones: small mascot + "B2nd PixelBox" on ONE horizontal line, centered.
    draw = ImageDraw.Draw(canvas)
    title_prefix = "B2nd "
    title_suffix = "PixelBox"
    title_full = title_prefix + title_suffix

    mascot_target_h = int(round(height * 0.072))
    mascot_rgba, mascot_pad = build_mascot_with_glow(mascot_src, mascot_target_h)
    mascot_w = mascot_rgba.width - 2 * mascot_pad
    mascot_h = mascot_rgba.height - 2 * mascot_pad
    mascot_gap = max(14, int(round(mascot_w * 0.30)))

    title_max_w = max(100, int(content_w * 0.96) - mascot_w - mascot_gap)
    title_start = int(round(height * 0.068))
    title_font, title_w, title_h = fit_font_size(
        draw, title_full, load_title_font, title_start, title_max_w
    )
    title_row_w = mascot_w + mascot_gap + title_w
    title_row_h = max(mascot_h, title_h)

    # 3. Tagline below, centered
    tagline = TAGLINES[lang]
    tag_start = int(round(height * 0.028))
    tagline_font, tagline_w, tagline_h = fit_font_size(
        draw, tagline, lambda s: load_body_font(lang, s, semibold=False), tag_start, int(content_w * 0.96)
    )

    # 4. 3 Glass pills at the bottom, centered on one row
    pill_texts = PILLS[lang]
    pill_font_size = max(12, int(round(height * 0.021)))
    pill_gap = max(10, int(round(content_w * 0.02)))
    while True:
        pfont = load_body_font(lang, pill_font_size, semibold=True)
        pad_x = max(10, int(round(pill_font_size * 0.85)))
        pad_y = max(6, int(round(pill_font_size * 0.42)))
        built_pills = [build_glass_pill(t, pfont, pad_x, pad_y) for t in pill_texts]
        total_pills_w = sum(img.width - 2 * sp for img, sp in built_pills) + pill_gap * (len(built_pills) - 1)
        if total_pills_w <= int(content_w * 0.98) or pill_font_size <= 12:
            break
        pill_font_size = max(12, int(pill_font_size * 0.92))
    pills_h = built_pills[0][0].height - 2 * built_pills[0][1]

    # Compute full vertical stack centered inside safe_y0..safe_y1
    gap_phones_title = int(round(height * 0.036))
    gap_title_tagline = int(round(height * 0.022))
    gap_tagline_pills = int(round(height * 0.028))
    stack_h = cluster_h + gap_phones_title + title_row_h + gap_title_tagline + tagline_h + gap_tagline_pills + pills_h
    stack_y = safe_y0 + (safe_h - stack_h) // 2

    # Strict bounds assertions: >= 22% from left/right and inside 75% vertical safe zone.
    max_row_w = max(cluster_w, title_row_w, tagline_w, total_pills_w)
    assert cx - max_row_w // 2 >= min_x, f"Search variant overflows 22% left bound: {cx - max_row_w // 2} < {min_x}"
    assert cx + (max_row_w + 1) // 2 <= max_x, f"Search variant overflows 78% right bound: {cx + max_row_w // 2} > {max_x}"
    assert stack_y >= safe_y0 and stack_y + stack_h <= safe_y1, (
        f"Search variant overflows 75% vertical safe zone: {stack_y}..{stack_y + stack_h} vs {safe_y0}..{safe_y1}"
    )

    # Paste phones centered at top
    cluster_x = cx - cluster_w // 2
    cluster_y = stack_y
    back_body_x = cluster_x + dx - cluster_left
    back_body_y = cluster_y + dy - cluster_top
    canvas.alpha_composite(back_rgba, dest=(back_body_x - back_bbox[0], back_body_y - back_bbox[1]))

    front_body_x = cluster_x - cluster_left
    front_body_y = cluster_y - cluster_top
    canvas.alpha_composite(front_rgba, dest=(front_body_x - front_bbox[0], front_body_y - front_bbox[1]))

    # Paste mascot + "B2nd PixelBox" on one line, vertically centered with each other
    row_x = cx - title_row_w // 2
    row_y = cluster_y + cluster_h + gap_phones_title
    mascot_y = row_y + (title_row_h - mascot_h) // 2
    canvas.alpha_composite(mascot_rgba, dest=(row_x - mascot_pad, mascot_y - mascot_pad))

    draw = ImageDraw.Draw(canvas)
    title_x = row_x + mascot_w + mascot_gap
    title_y = row_y + (title_row_h - title_h) // 2
    _, _, title_left, title_top = measure_text(draw, title_full, title_font)
    title_baseline_x = title_x - title_left
    title_baseline_y = title_y - title_top

    draw.text((title_baseline_x, title_baseline_y), title_prefix, font=title_font, fill=(30, 35, 64, 255))
    prefix_advance = int(round(draw.textlength(title_prefix, font=title_font)))
    grad_img, gleft, gtop = render_gradient_text(
        title_suffix, title_font, left_rgb=(255, 184, 0), right_rgb=(255, 102, 0)
    )
    canvas.alpha_composite(grad_img, dest=(title_baseline_x + prefix_advance + gleft, title_baseline_y + gtop))

    # Draw tagline centered
    draw = ImageDraw.Draw(canvas)
    tagline_y = row_y + title_row_h + gap_title_tagline
    _, _, tag_left, tag_top = measure_text(draw, tagline, tagline_font)
    draw.text((cx - tagline_w // 2 - tag_left, tagline_y - tag_top), tagline, font=tagline_font, fill=(74, 79, 106, 255))

    # Paste 3 glass pills centered
    pills_y = tagline_y + tagline_h + gap_tagline_pills
    px_cursor = cx - total_pills_w // 2
    for pill_img, sp in built_pills:
        canvas.alpha_composite(pill_img, dest=(px_cursor - sp, pills_y - sp))
        px_cursor += (pill_img.width - 2 * sp) + pill_gap

    if debug_safe_zone:
        draw = ImageDraw.Draw(canvas)
        border = max(4, int(round(min(width, height) * 0.003)))
        draw.rectangle((safe_x0, safe_y0, safe_x1, safe_y1), outline=(230, 40, 120, 255), width=border)
        label_font = load_body_font("en", max(20, int(round(height * 0.022))), semibold=True)
        label = f"SEARCH SAFE ZONE 55% x 75% ({safe_w}x{safe_h})"
        lw, lh, _, lt = measure_text(draw, label, label_font)
        pad = 10
        draw.rectangle((safe_x0, safe_y0, safe_x0 + lw + 2 * pad, safe_y0 + lh + 2 * pad), fill=(230, 40, 120, 235))
        draw.text((safe_x0 + pad, safe_y0 + pad - lt), label, font=label_font, fill=(255, 255, 255, 255))

    flat = Image.new("RGB", (width, height), (235, 221, 255))
    flat.paste(canvas, (0, 0), canvas.getchannel("A"))
    return flat


def verify_with_sips(expected: list[tuple[Path, int, int]]) -> None:
    """Verify every generated file with `sips` and fail loudly if dimensions or alpha fail."""
    print("\n--- sips Verification Table ---")
    print(f"{'File':<68} {'Width':>6} {'Height':>6} {'hasAlpha':>8} {'Status':>6}")
    print("-" * 100)
    failures: list[str] = []

    for path, exp_w, exp_h in expected:
        proc = subprocess.run(
            ["sips", "-g", "pixelWidth", "-g", "pixelHeight", "-g", "hasAlpha", str(path)],
            capture_output=True,
            text=True,
            check=True,
        )
        props: dict[str, str] = {}
        for line in proc.stdout.splitlines():
            if ":" in line:
                k, v = line.split(":", 1)
                props[k.strip()] = v.strip()

        got_w = int(props.get("pixelWidth", "-1"))
        got_h = int(props.get("pixelHeight", "-1"))
        has_alpha = props.get("hasAlpha", "unknown").lower()

        ok = (got_w == exp_w) and (got_h == exp_h) and (has_alpha == "no")
        status = "OK" if ok else "FAIL"
        rel = str(path.relative_to(OUTPUT_ROOT))
        print(f"{rel:<68} {got_w:>6} {got_h:>6} {has_alpha:>8} {status:>6}")
        if not ok:
            failures.append(f"{rel}: expected {exp_w}x{exp_h} hasAlpha=no, got {got_w}x{got_h} hasAlpha={has_alpha}")

    if failures:
        raise SystemExit("Verification FAILED:\n  " + "\n  ".join(failures))
    print(f"\nAll {len(expected)} files verified OK (exact dimensions, hasAlpha=no).")


def main() -> None:
    if not MASCOT_PATH.is_file():
        raise SystemExit(f"Missing mascot image: {MASCOT_PATH}")

    # Clear output root first
    if OUTPUT_ROOT.exists():
        shutil.rmtree(OUTPUT_ROOT)
    OUTPUT_ROOT.mkdir(parents=True, exist_ok=True)
    DEBUG_DIR.mkdir(parents=True, exist_ok=True)

    mascot_src = Image.open(MASCOT_PATH).convert("RGBA")
    expected_files: list[tuple[Path, int, int]] = []

    for lang in TAGLINES:
        home_path = SHOTS_ROOT / lang / "iPhone17ProMax_1_home.png"
        speed_path = SHOTS_ROOT / lang / "iPhone17ProMax_2_speed.png"
        if not home_path.is_file():
            raise SystemExit(f"Missing home screenshot: {home_path}")
        if not speed_path.is_file():
            raise SystemExit(f"Missing speed screenshot: {speed_path}")

        home_shot = Image.open(home_path).convert("RGBA")
        speed_shot = Image.open(speed_path).convert("RGBA")

        out_dir = OUTPUT_ROOT / lang
        out_dir.mkdir(parents=True, exist_ok=True)

        for w, h in SIZES:
            img = compose_banner(mascot_src, home_shot, speed_shot, lang, w, h, debug_safe_zone=False)

            png_path = out_dir / f"{lang}_product_{w}x{h}.png"
            img.save(png_path, format="PNG", optimize=True)
            expected_files.append((png_path, w, h))

            jpg_path = out_dir / f"{lang}_product_{w}x{h}.jpg"
            img.save(jpg_path, format="JPEG", quality=95, subsampling=0)
            expected_files.append((jpg_path, w, h))

            if (w, h) in ((5244, 2950), (3840, 2560), (3840, 1646)):
                dbg_img = compose_banner(mascot_src, home_shot, speed_shot, lang, w, h, debug_safe_zone=True)
                dbg_path = DEBUG_DIR / f"{lang}_product_{w}x{h}_debug_safezone.png"
                dbg_img.save(dbg_path, format="PNG", optimize=True)
                expected_files.append((dbg_path, w, h))

        for w, h in ((3840, 2560), (1920, 1280)):
            s_img = compose_search_banner(mascot_src, home_shot, speed_shot, lang, w, h, debug_safe_zone=False)

            s_png = out_dir / f"{lang}_search_{w}x{h}.png"
            s_img.save(s_png, format="PNG", optimize=True)
            expected_files.append((s_png, w, h))

            s_jpg = out_dir / f"{lang}_search_{w}x{h}.jpg"
            s_img.save(s_jpg, format="JPEG", quality=95, subsampling=0)
            expected_files.append((s_jpg, w, h))

            s_dbg = compose_search_banner(mascot_src, home_shot, speed_shot, lang, w, h, debug_safe_zone=True)
            s_dbg_path = DEBUG_DIR / f"{lang}_search_{w}x{h}_debug_safezone.png"
            s_dbg.save(s_dbg_path, format="PNG", optimize=True)
            expected_files.append((s_dbg_path, w, h))

    verify_with_sips(expected_files)


if __name__ == "__main__":
    main()
