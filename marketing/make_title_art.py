#!/usr/bin/env python3
"""Generate App Store title art assets for B2nd PixelBox.

Usage:
    python3 marketing/make_title_art.py

Outputs 4 sizes per language (zh-Hant, en, zh-Hans, ja, ko) as RGB PNGs (no alpha)
plus a safe-zone debug copy of each 3840x1646 image under:
    ~/Desktop/AppStoreTitleArt/<lang>/
"""

from __future__ import annotations

import glob
import os
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

REPO_ROOT = Path(__file__).resolve().parent.parent
BG_SOURCE = REPO_ROOT / "marketing" / "title-art" / "bg_source.jpg"
MASCOT_PATH = REPO_ROOT / "Assets.xcassets" / "PixelBanana.imageset" / "PixelBanana.png"
SHOTS_ROOT = Path.home() / "Desktop" / "AppStoreShots"
OUTPUT_ROOT = Path.home() / "Desktop" / "AppStoreTitleArt"

SIZES: list[tuple[int, int]] = [
    (5244, 2950),
    (3840, 1646),
    (3840, 2560),
    (1920, 1280),
]

SAFE_WIDTH_FRAC = 0.60
SAFE_HEIGHT_FRAC = 0.70

TAGLINES: dict[str, str] = {
    "zh-Hant": "0 廣告・0 訂閱・100% 本機處理",
    "en": "No Ads · No Subscriptions · 100% On-Device",
    "zh-Hans": "0 广告・0 订阅・100% 本机处理",
    "ja": "広告なし・サブスクなし・端末内で処理",
    "ko": "광고 없음 · 구독 없음 · 기기에서 처리",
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
    """Bold monospace font for the B2nd PixelBox title."""
    return ImageFont.truetype("/System/Library/Fonts/Menlo.ttc", size=size, index=1)


def load_tagline_font(lang: str, size: int) -> ImageFont.FreeTypeFont:
    """Per-language CJK-capable font for taglines."""
    if lang == "zh-Hant":
        return ImageFont.truetype(PINGFANG_PATH, size=size, index=10)  # PingFang TC Semibold
    if lang == "zh-Hans":
        return ImageFont.truetype(PINGFANG_PATH, size=size, index=11)  # PingFang SC Semibold
    if lang == "ja":
        ja_font = "/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc"
        if os.path.isfile(ja_font):
            return ImageFont.truetype(ja_font, size=size, index=0)
        return ImageFont.truetype("/System/Library/Fonts/Hiragino Sans GB.ttc", size=size, index=2)
    if lang == "ko":
        return ImageFont.truetype("/System/Library/Fonts/AppleSDGothicNeo.ttc", size=size, index=4)
    # English
    return ImageFont.truetype(PINGFANG_PATH, size=size, index=10)


def fit_background(bg: Image.Image, target_w: int, target_h: int) -> Image.Image:
    """Center-crop and upscale the night-sky background to fill (target_w, target_h)."""
    src_w, src_h = bg.size
    target_ratio = target_w / target_h
    src_ratio = src_w / src_h

    if src_ratio > target_ratio:
        crop_h = src_h
        crop_w = int(round(src_h * target_ratio))
    else:
        crop_w = src_w
        crop_h = int(round(src_w / target_ratio))

    left = (src_w - crop_w) // 2
    top = (src_h - crop_h) // 2
    cropped = bg.crop((left, top, left + crop_w, top + crop_h))
    return cropped.resize((target_w, target_h), Image.Resampling.LANCZOS).convert("RGBA")


def build_phone_frame(screenshot: Image.Image, target_phone_h: int) -> tuple[Image.Image, int]:
    """Render the screenshot inside a sleek rounded iPhone frame with a soft drop shadow.

    Returns (rgba_image_including_shadow_padding, shadow_pad).
    """
    scr_src_w, scr_src_h = screenshot.size
    bezel = max(8, int(round(target_phone_h * 0.022)))
    scr_h = target_phone_h - 2 * bezel
    scr_w = int(round(scr_h * (scr_src_w / scr_src_h)))
    phone_w = scr_w + 2 * bezel
    phone_h = target_phone_h

    outer_r = max(16, int(round(phone_w * 0.155)))
    inner_r = max(12, outer_r - bezel)

    shadow_pad = max(24, int(round(phone_w * 0.14)))
    canvas_w = phone_w + 2 * shadow_pad
    canvas_h = phone_h + 2 * shadow_pad

    # Soft drop shadow
    shadow_layer = Image.new("RGBA", (canvas_w, canvas_h), (0, 0, 0, 0))
    sdraw = ImageDraw.Draw(shadow_layer)
    shadow_offset_y = max(6, int(round(phone_h * 0.015)))
    sdraw.rounded_rectangle(
        (
            shadow_pad,
            shadow_pad + shadow_offset_y,
            shadow_pad + phone_w,
            shadow_pad + phone_h + shadow_offset_y,
        ),
        radius=outer_r,
        fill=(6, 4, 18, 175),
    )
    shadow_layer = shadow_layer.filter(ImageFilter.GaussianBlur(radius=max(10, int(shadow_pad * 0.45))))

    # Phone body
    body_draw = ImageDraw.Draw(shadow_layer)
    body_box = (shadow_pad, shadow_pad, shadow_pad + phone_w, shadow_pad + phone_h)
    body_draw.rounded_rectangle(body_box, radius=outer_r, fill=(18, 18, 28, 255))

    # Subtle metallic rim highlight
    rim_width = max(2, int(round(bezel * 0.16)))
    body_draw.rounded_rectangle(
        body_box,
        radius=outer_r,
        outline=(210, 200, 255, 85),
        width=rim_width,
    )

    # Clipped screenshot
    resized_shot = screenshot.convert("RGBA").resize((scr_w, scr_h), Image.Resampling.LANCZOS)
    mask = Image.new("L", (scr_w, scr_h), 0)
    mdraw = ImageDraw.Draw(mask)
    mdraw.rounded_rectangle((0, 0, scr_w - 1, scr_h - 1), radius=inner_r, fill=255)

    shadow_layer.paste(resized_shot, (shadow_pad + bezel, shadow_pad + bezel), mask)
    return shadow_layer, shadow_pad


def measure_text(draw: ImageDraw.ImageDraw, text: str, font: ImageFont.FreeTypeFont) -> tuple[int, int, int, int]:
    """Return (width, height, bbox_left, bbox_top) for the rendered text."""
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
    """Shrink font size until text fits within max_width."""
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


def draw_text_with_shadow(
    draw: ImageDraw.ImageDraw,
    xy: tuple[int, int],
    text: str,
    font: ImageFont.FreeTypeFont,
    fill: tuple[int, int, int, int],
    shadow_offset: int,
) -> None:
    x, y = xy
    draw.text((x + shadow_offset, y + shadow_offset), text, font=font, fill=(6, 4, 20, 190))
    draw.text((x, y), text, font=font, fill=fill)


def compose_banner(
    bg_src: Image.Image,
    mascot_src: Image.Image,
    screenshot_src: Image.Image,
    lang: str,
    width: int,
    height: int,
    debug_safe_zone: bool = False,
) -> Image.Image:
    canvas = fit_background(bg_src, width, height)

    # Safe zone: centered 60% width x centered 70% height
    safe_w = int(round(width * SAFE_WIDTH_FRAC))
    safe_h = int(round(height * SAFE_HEIGHT_FRAC))
    safe_x0 = (width - safe_w) // 2
    safe_y0 = (height - safe_h) // 2
    safe_x1 = safe_x0 + safe_w
    safe_y1 = safe_y0 + safe_h

    # Right side: rounded iPhone frame strictly inside safe zone
    phone_h = int(round(safe_h * 0.92))
    phone_rgba, shadow_pad = build_phone_frame(screenshot_src, phone_h)
    phone_w = phone_rgba.width - 2 * shadow_pad

    right_margin = int(round(safe_w * 0.015))
    phone_x = safe_x1 - right_margin - phone_w
    phone_y = safe_y0 + (safe_h - phone_h) // 2

    # Subtle ambient glow behind the phone
    glow_layer = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    gdraw = ImageDraw.Draw(glow_layer)
    gx_pad = int(phone_w * 0.18)
    gy_pad = int(phone_h * 0.08)
    gdraw.ellipse(
        (phone_x - gx_pad, phone_y - gy_pad, phone_x + phone_w + gx_pad, phone_y + phone_h + gy_pad),
        fill=(135, 90, 255, 42),
    )
    glow_layer = glow_layer.filter(ImageFilter.GaussianBlur(radius=max(24, int(safe_h * 0.08))))
    canvas = Image.alpha_composite(canvas, glow_layer)

    # Paste phone with shadow
    canvas.alpha_composite(phone_rgba, dest=(phone_x - shadow_pad, phone_y - shadow_pad))

    # Left side: pixel banana mascot + "B2nd PixelBox" title + tagline
    left_margin = int(round(safe_w * 0.015))
    column_gap = int(round(safe_w * 0.05))
    left_x = safe_x0 + left_margin
    left_w = max(100, phone_x - column_gap - left_x)

    # Nearest-neighbour integer upscale of the 27x32 pixel banana mascot
    mascot_target_h = int(round(safe_h * 0.28))
    pixel_scale = max(2, mascot_target_h // mascot_src.height)
    mascot_w = mascot_src.width * pixel_scale
    mascot_h = mascot_src.height * pixel_scale
    mascot_scaled = mascot_src.convert("RGBA").resize(
        (mascot_w, mascot_h), Image.Resampling.NEAREST
    )

    draw = ImageDraw.Draw(canvas)

    # Title sizing: "B2nd PixelBox"
    title_prefix = "B2nd "
    title_suffix = "PixelBox"
    title_full = title_prefix + title_suffix
    title_start_px = int(round(safe_h * 0.14))
    title_font, title_w, title_h = fit_font_size(
        draw, title_full, load_title_font, title_start_px, int(left_w * 0.98)
    )

    # Tagline sizing
    tagline = TAGLINES[lang]
    tagline_start_px = int(round(safe_h * 0.056))
    tagline_font, tagline_w, tagline_h = fit_font_size(
        draw, tagline, lambda s: load_tagline_font(lang, s), tagline_start_px, int(left_w * 0.98)
    )

    # Vertical layout of left stack inside safe zone
    gap_mascot_title = int(round(safe_h * 0.045))
    bar_h = max(4, int(round(safe_h * 0.008)))
    bar_w = min(int(left_w * 0.24), max(64, int(title_w * 0.26)))
    gap_title_bar = int(round(safe_h * 0.032))
    gap_bar_tagline = int(round(safe_h * 0.032))

    stack_h = mascot_h + gap_mascot_title + title_h + gap_title_bar + bar_h + gap_bar_tagline + tagline_h
    stack_y = safe_y0 + (safe_h - stack_h) // 2

    # Warm glow behind mascot
    mglow = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    mgdraw = ImageDraw.Draw(mglow)
    mg_r = int(max(mascot_w, mascot_h) * 0.65)
    mcx = left_x + mascot_w // 2
    mcy = stack_y + mascot_h // 2
    mgdraw.ellipse((mcx - mg_r, mcy - mg_r, mcx + mg_r, mcy + mg_r), fill=(255, 200, 70, 50))
    mglow = mglow.filter(ImageFilter.GaussianBlur(radius=max(16, int(mascot_h * 0.25))))
    canvas = Image.alpha_composite(canvas, mglow)
    canvas.alpha_composite(mascot_scaled, dest=(left_x, stack_y))

    draw = ImageDraw.Draw(canvas)

    # Draw title: "B2nd " in warm banana gold, "PixelBox" in crisp white
    title_y = stack_y + mascot_h + gap_mascot_title
    _, _, _, title_top = measure_text(draw, title_full, title_font)
    title_draw_y = title_y - title_top
    shadow_px = max(3, int(round(title_h * 0.06)))

    prefix_w = int(round(draw.textlength(title_prefix, font=title_font)))
    draw_text_with_shadow(draw, (left_x, title_draw_y), title_prefix, title_font, (255, 214, 77, 255), shadow_px)
    draw_text_with_shadow(draw, (left_x + prefix_w, title_draw_y), title_suffix, title_font, (255, 255, 255, 255), shadow_px)

    # Crisp pixel accent divider bar
    bar_y = title_y + title_h + gap_title_bar
    draw.rectangle((left_x, bar_y, left_x + bar_w, bar_y + bar_h), fill=(255, 214, 77, 235))

    # Draw tagline
    tagline_y = bar_y + bar_h + gap_bar_tagline
    _, _, _, tag_top = measure_text(draw, tagline, tagline_font)
    tag_shadow = max(2, int(round(tagline_h * 0.08)))
    draw_text_with_shadow(
        draw,
        (left_x, tagline_y - tag_top),
        tagline,
        tagline_font,
        (235, 232, 255, 255),
        tag_shadow,
    )

    if debug_safe_zone:
        border = max(4, int(round(min(width, height) * 0.003)))
        draw.rectangle(
            (safe_x0, safe_y0, safe_x1, safe_y1),
            outline=(0, 255, 220, 255),
            width=border,
        )
        label_font = load_title_font(max(20, int(round(height * 0.022))))
        label = f"SAFE ZONE 60% x 70% ({safe_w}x{safe_h})"
        lw, lh, _, lt = measure_text(draw, label, label_font)
        pad = 10
        draw.rectangle(
            (safe_x0, safe_y0, safe_x0 + lw + 2 * pad, safe_y0 + lh + 2 * pad),
            fill=(0, 255, 220, 220),
        )
        draw.text((safe_x0 + pad, safe_y0 + pad - lt), label, font=label_font, fill=(10, 10, 24, 255))

    return canvas.convert("RGB")


def main() -> None:
    if not BG_SOURCE.is_file():
        raise SystemExit(f"Missing background image: {BG_SOURCE}")
    if not MASCOT_PATH.is_file():
        raise SystemExit(f"Missing mascot image: {MASCOT_PATH}")

    bg_src = Image.open(BG_SOURCE).convert("RGBA")
    mascot_src = Image.open(MASCOT_PATH).convert("RGBA")

    generated: list[Path] = []
    for lang in TAGLINES:
        shot_path = SHOTS_ROOT / lang / "iPhone17ProMax_1_home.png"
        if not shot_path.is_file():
            raise SystemExit(f"Missing screenshot: {shot_path}")
        shot_src = Image.open(shot_path).convert("RGBA")

        out_dir = OUTPUT_ROOT / lang
        out_dir.mkdir(parents=True, exist_ok=True)

        for w, h in SIZES:
            out_path = out_dir / f"{lang}_{w}x{h}.png"
            img = compose_banner(bg_src, mascot_src, shot_src, lang, w, h, debug_safe_zone=False)
            img.save(out_path, format="PNG", optimize=True)
            generated.append(out_path)

            if (w, h) == (3840, 1646):
                dbg_path = out_dir / f"{lang}_{w}x{h}_debug_safezone.png"
                dbg = compose_banner(bg_src, mascot_src, shot_src, lang, w, h, debug_safe_zone=True)
                dbg.save(dbg_path, format="PNG", optimize=True)
                generated.append(dbg_path)

    print(f"Generated {len(generated)} files under {OUTPUT_ROOT}:")
    for p in generated:
        print(f"  {p}")


if __name__ == "__main__":
    main()
