"""Renders a preview grid of every theme preset in theme.dart.

Run from the repo root:  python3 tool/theme_preset_preview.py
Writes docs/theme_presets_preview.png.

Each column is flooded with that preset's own `surface` so the canvas colour -
the thing that used to be identical across every theme - is the largest area on
screen. Cards sit on `surfaceContainer` above it, exactly as in the app.
"""

import os
from PIL import Image, ImageDraw, ImageFont

PRESETS = {
    "Aurora / 极光青": {
        "light": dict(primary="0E7C99", onPrimary="FFFFFF", pc="D3EDF5", opc="07434F",
                      surface="F6F7F8", sc="EFF1F3", scl="FFFFFF", sch="E4E7EA",
                      onSurface="15201F", onsv="64706D", outline="8B9693", ov="DDE2E0"),
        "dark": dict(primary="5CC8E4", onPrimary="00303B", pc="134350", opc="B6E8F7",
                     surface="101413", sc="181D1C", scl="1C2221", sch="262D2B",
                     onSurface="E9EFED", onsv="9BA6A3", outline="7E8987", ov="333B39"),
    },
    "Amber / 暖砂橙": {
        "light": dict(primary="AE6319", onPrimary="FFFFFF", pc="FBEBD6", opc="5C3307",
                      surface="FAF8F4", sc="F3EFE7", scl="FFFDF9", sch="EAE3D7",
                      onSurface="201A12", onsv="756C5F", outline="9C9184", ov="E6DED1"),
        "dark": dict(primary="F0A860", onPrimary="3A1F00", pc="523100", opc="FFDDB4",
                     surface="16130F", sc="1F1B16", scl="241F19", sch="2E2822",
                     onSurface="F2EBE1", onsv="AAA094", outline="8A8074", ov="3B342C"),
    },
    "Indigo / 深海靛": {
        "light": dict(primary="4A54C4", onPrimary="FFFFFF", pc="E2E3FB", opc="1A1F63",
                      surface="F7F7FB", sc="EFEFF7", scl="FFFFFF", sch="E3E3EE",
                      onSurface="17182A", onsv="6A6B84", outline="8E8FA6", ov="DFDFEB"),
        "dark": dict(primary="9EA6FF", onPrimary="0B1050", pc="242A7A", opc="CBD0FF",
                     surface="0F1019", sc="171825", scl="1C1D2B", sch="262838",
                     onSurface="E8E9F5", onsv="9B9DB6", outline="7F819A", ov="313244"),
    },
    "Forest / 林野绿": {
        "light": dict(primary="2C6E49", onPrimary="FFFFFF", pc="D9EFDF", opc="0E3B22",
                      surface="F8FAF7", sc="F0F4EE", scl="FFFFFF", sch="E4EAE1",
                      onSurface="16211A", onsv="657169", outline="8D998F", ov="DFE5DC"),
        "dark": dict(primary="7FD89E", onPrimary="00391C", pc="12492B", opc="BDF4CD",
                     surface="0F1511", sc="171E19", scl="1B231D", sch="252E27",
                     onSurface="E8F1EA", onsv="98A69C", outline="7B897F", ov="323B34"),
    },
    "Rose / 雾玫红": {
        "light": dict(primary="B03A62", onPrimary="FFFFFF", pc="FCE4EC", opc="5C1029",
                      surface="FCF8F9", sc="F6EEF0", scl="FFFFFF", sch="EEE0E4",
                      onSurface="22161A", onsv="7A696F", outline="9E8A91", ov="EBDCE0"),
        "dark": dict(primary="FF9FB6", onPrimary="4C0520", pc="71152F", opc="FFD9E2",
                     surface="171012", sc="201719", scl="251A1D", sch="312327",
                     onSurface="F6E7EA", onsv="B19AA0", outline="937D83", ov="3D2E32"),
    },
    "Mono / 素墨灰": {
        "light": dict(primary="2B2F33", onPrimary="FFFFFF", pc="E6E8EA", opc="14171A",
                      surface="F8F9FA", sc="F0F2F4", scl="FFFFFF", sch="E2E5E8",
                      onSurface="17191B", onsv="6B6F73", outline="8E9296", ov="DCDFE2"),
        "dark": dict(primary="DDE1E5", onPrimary="15181A", pc="34393D", opc="E9EDF0",
                     surface="101213", sc="181B1D", scl="1D2022", sch="272A2D",
                     onSurface="ECEEF0", onsv="A0A5A9", outline="83888C", ov="32363A"),
    },
    "Crimson / 朱砂红": {
        "light": dict(primary="B3261E", onPrimary="FFFFFF", pc="FBDAD7", opc="5C0E08",
                      surface="FBF7F6", sc="F4EDEC", scl="FFFDFC", sch="ECE2E0",
                      onSurface="211413", onsv="7A6866", outline="9D8A88", ov="E7D9D6"),
        "dark": dict(primary="FFB4AB", onPrimary="3A0906", pc="6E1A14", opc="FFDAD6",
                     surface="160F0E", sc="1F1716", scl="241B1A", sch="2E2423",
                     onSurface="F3E5E3", onsv="AF9E9B", outline="8A7976", ov="3C302E"),
    },
    "Violet / 藤萝紫": {
        "light": dict(primary="7048B6", onPrimary="FFFFFF", pc="EDE0FA", opc="3B1A6B",
                      surface="FAF7FC", sc="F2EDF7", scl="FFFFFF", sch="E8E0F0",
                      onSurface="1B1424", onsv="6E6280", outline="9184A3", ov="E3D9EE"),
        "dark": dict(primary="CFAEFF", onPrimary="2A0A5C", pc="4A2485", opc="EADDFF",
                     surface="120F18", sc="1A1722", scl="1F1B27", sch="292431",
                     onSurface="EAE3F2", onsv="A69BB5", outline="857A93", ov="383043"),
    },
    "Cobalt / 湛空蓝": {
        "light": dict(primary="155FCF", onPrimary="FFFFFF", pc="D8E6FC", opc="0A3A7A",
                      surface="F7F9FD", sc="EFF3FA", scl="FFFFFF", sch="E1E8F4",
                      onSurface="121A26", onsv="5F6B7C", outline="8492A5", ov="D9E1EC"),
        "dark": dict(primary="9ECAFF", onPrimary="00295E", pc="0E3C82", opc="D6E3FF",
                     surface="0E1116", sc="161B21", scl="1B202A", sch="242B36",
                     onSurface="E3E8F0", onsv="93A0B2", outline="7A8798", ov="303845"),
    },
    "Mint / 青薄荷": {
        "light": dict(primary="0E8168", onPrimary="FFFFFF", pc="D0F0E5", opc="00473A",
                      surface="F6FBF9", sc="EEF6F3", scl="FFFFFF", sch="DFEBE6",
                      onSurface="0E1D19", onsv="5C6E68", outline="82958E", ov="D6E4DE"),
        "dark": dict(primary="6EDBBE", onPrimary="003829", pc="0E5141", opc="A8F2DA",
                     surface="0C1311", sc="141B19", scl="19201E", sch="222B28",
                     onSurface="DFEAE6", onsv="91A29C", outline="788A83", ov="2E3936"),
    },
    "Mocha / 咖啡棕": {
        "light": dict(primary="7A5533", onPrimary="FFFFFF", pc="F2E3D5", opc="42270F",
                      surface="FBF8F4", sc="F4EEE7", scl="FFFDFA", sch="EAE1D6",
                      onSurface="1F1812", onsv="73675B", outline="97897B", ov="E5D9CC"),
        "dark": dict(primary="E3BE94", onPrimary="44280A", pc="5E3F1F", opc="FFDDBB",
                     surface="14110E", sc="1D1915", scl="221D19", sch="2C2621",
                     onSurface="EFE5DA", onsv="A99C8E", outline="887B6E", ov="3A332C"),
    },
    "Olive / 橄榄绿": {
        "light": dict(primary="676B1E", onPrimary="FFFFFF", pc="EAEBC9", opc="353700",
                      surface="FAFAF4", sc="F2F2E9", scl="FFFFFA", sch="E7E7DA",
                      onSurface="1C1C12", onsv="6A6B58", outline="8E8F7B", ov="E0E0D0"),
        "dark": dict(primary="CBCF7E", onPrimary="323500", pc="4A4D0E", opc="E7EBA9",
                     surface="121309", sc="1A1B11", scl="1F2015", sch="282A1D",
                     onSurface="E7E8DB", onsv="9A9C89", outline="828472", ov="313324"),
    },
}

S = 2                      # supersample factor
COL_W = 226
COL_H = 228
GAP = 12
MARGIN = 16
PER_ROW = 6                # presets per row; 12 presets -> two rows per section

FONT_CANDIDATES = [
    "/System/Library/Fonts/Hiragino Sans GB.ttc",
    "/System/Library/Fonts/STHeiti Medium.ttc",
    "/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
    "/System/Library/Fonts/Helvetica.ttc",
]


def c(hexstr):
    return "#" + hexstr


def font(size):
    for path in FONT_CANDIDATES:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size * S, index=0)
            except Exception:
                continue
    return ImageFont.load_default()


def draw_column(draw, x, y, pal, dark_mode):
    """One preset: flooded canvas, a card group, an accent row, a chip row."""
    surface = c(pal["surface"])
    sc = c(pal["sc"])
    scl = c(pal["scl"])
    sch = c(pal["sch"])
    on_surface = c(pal["onSurface"])
    onsv = c(pal["onsv"])
    primary = c(pal["primary"])
    on_primary = c(pal["onPrimary"])
    pc = c(pal["pc"])
    opc = c(pal["opc"])
    ov = c(pal["ov"])

    w, h = COL_W * S, COL_H * S
    # The whole column is the scaffold: this is the colour that used to be
    # identical for all six themes.
    draw.rounded_rectangle([x, y, x + w, y + h], radius=10 * S, fill=surface, outline=ov, width=1 * S)

    pad = 10 * S
    inner_x = x + pad
    inner_w = w - pad * 2

    # --- fake title bar -------------------------------------------------
    draw.rounded_rectangle([inner_x, y + pad, inner_x + 58 * S, y + pad + 7 * S],
                           radius=3 * S, fill=on_surface)
    draw.ellipse([x + w - pad - 10 * S, y + pad - 1 * S, x + w - pad, y + pad + 9 * S], fill=primary)

    # --- card group 1: three rows ---------------------------------------
    card_y = y + pad + 18 * S
    card_h = 92 * S
    draw.rounded_rectangle([inner_x, card_y, inner_x + inner_w, card_y + card_h],
                           radius=9 * S, fill=sc)
    for i in range(3):
        ry = card_y + 10 * S + i * 26 * S
        # icon tile
        draw.rounded_rectangle([inner_x + 9 * S, ry, inner_x + 33 * S, ry + 18 * S],
                              radius=5 * S, fill=scl)
        draw.ellipse([inner_x + 15 * S, ry + 5 * S, inner_x + 27 * S, ry + 13 * S], fill=primary)
        # labels
        draw.rounded_rectangle([inner_x + 40 * S, ry + 3 * S, inner_x + 104 * S, ry + 8 * S],
                               radius=2 * S, fill=on_surface)
        draw.rounded_rectangle([inner_x + 40 * S, ry + 11 * S, inner_x + 78 * S, ry + 15 * S],
                               radius=2 * S, fill=onsv)
        # trailing value chip
        draw.rounded_rectangle([inner_x + inner_w - 40 * S, ry + 2 * S, inner_x + inner_w - 9 * S, ry + 16 * S],
                               radius=4 * S, fill=sch)

    # --- accent strip: primary button + primary container chip ----------
    strip_y = card_y + card_h + 10 * S
    draw.rounded_rectangle([inner_x, strip_y, inner_x + 84 * S, strip_y + 20 * S],
                           radius=6 * S, fill=primary)
    draw.rounded_rectangle([inner_x + 16 * S, strip_y + 8 * S, inner_x + 68 * S, strip_y + 12 * S],
                           radius=2 * S, fill=on_primary)
    draw.rounded_rectangle([inner_x + 92 * S, strip_y, inner_x + inner_w, strip_y + 20 * S],
                           radius=6 * S, fill=pc)
    draw.rounded_rectangle([inner_x + 104 * S, strip_y + 8 * S, inner_x + inner_w - 12 * S, strip_y + 12 * S],
                           radius=2 * S, fill=opc)

    # --- segmented control (selected = primary) --------------------------
    seg_y = strip_y + 28 * S
    draw.rounded_rectangle([inner_x, seg_y, inner_x + inner_w, seg_y + 18 * S], radius=9 * S, fill=sch)
    draw.rounded_rectangle([inner_x + 2 * S, seg_y + 2 * S, inner_x + 70 * S, seg_y + 16 * S],
                           radius=7 * S, fill=primary)

    # --- bottom nav: one selected tab, three idle ones -------------------
    nav_y = y + h - pad - 20 * S
    draw.rounded_rectangle([inner_x, nav_y, inner_x + inner_w, nav_y + 20 * S],
                           radius=10 * S, fill=sc)
    step = inner_w / 4
    for i in range(4):
        cx = inner_x + step * (i + 0.5)
        if i == 0:
            draw.rounded_rectangle([cx - 15 * S, nav_y + 5 * S, cx + 15 * S, nav_y + 15 * S],
                                   radius=5 * S, fill=pc)
            draw.ellipse([cx - 3 * S, nav_y + 8 * S, cx + 3 * S, nav_y + 14 * S], fill=opc)
        else:
            draw.ellipse([cx - 3 * S, nav_y + 8 * S, cx + 3 * S, nav_y + 14 * S], fill=onsv)


def main():
    names = list(PRESETS.keys())
    per_row = min(PER_ROW, len(names))
    rows = (len(names) + per_row - 1) // per_row
    total_w = MARGIN * S * 2 + per_row * COL_W * S + (per_row - 1) * GAP * S
    head_h = 56 * S
    sect_h = 22 * S
    label_h = 20 * S
    row_h = label_h + COL_H * S + GAP * S
    total_h = head_h + (sect_h + row_h * rows + GAP * S) * 2 + MARGIN * S

    img = Image.new("RGB", (total_w, total_h), "#FFFFFF")
    draw = ImageDraw.Draw(img)

    draw.text((MARGIN * S, 11 * S), "LivePool  |  %d theme presets  (light + dark)" % len(names),
              font=font(17), fill="#111111")
    draw.text((MARGIN * S, 30 * S), "大面积底色就是 surface，卡片在其上一层 surfaceContainer",
              font=font(10), fill="#888888")

    y = head_h
    for section, dark_mode in (("LIGHT", False), ("DARK", True)):
        draw.text((MARGIN * S, y), section, font=font(11), fill="#9A9A9A")
        y += sect_h
        for i, name in enumerate(names):
            col = i % per_row
            row = i // per_row
            x = MARGIN * S + col * (COL_W * S + GAP * S)
            ry = y + row * row_h
            draw.text((x + 2 * S, ry), name, font=font(11), fill="#333333")
            draw_column(draw, x, ry + label_h, PRESETS[name]["dark" if dark_mode else "light"], dark_mode)
        y += row_h * rows + GAP * S

    out = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                       "docs", "theme_presets_preview.png")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    img.save(out, "PNG")
    print("wrote", out, img.size)


if __name__ == "__main__":
    main()