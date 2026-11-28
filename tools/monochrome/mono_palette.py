#!/usr/bin/env python3
import math
import os
import re
import subprocess
import sys

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
PALETTE_FILE = "packages/ColorPalette/Sources/ColorPalette/ColorPalette.swift"


def srgb_encode(x):
    x = min(max(x, 0.0), 1.0)
    return 12.92 * x if x <= 0.0031308 else 1.055 * x ** (1 / 2.4) - 0.055


def srgb_decode(v):
    return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4


def oklch_to_rgb(L, C=0.0, h=0.0):
    a = C * math.cos(math.radians(h))
    b = C * math.sin(math.radians(h))
    l_ = L + 0.3963377774 * a + 0.2158037573 * b
    m_ = L - 0.1055613458 * a - 0.0638541728 * b
    s_ = L - 0.0894841775 * a - 1.2914855480 * b
    l, m, s = l_ ** 3, m_ ** 3, s_ ** 3
    r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
    g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
    bb = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
    return tuple(round(srgb_encode(c) * 255) for c in (r, g, bb))


def rgb_to_oklch(rgb):
    r, g, b = (srgb_decode(c / 255) for c in rgb)
    l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
    m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
    s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b
    l_, m_, s_ = (math.copysign(abs(v) ** (1 / 3), v) for v in (l, m, s))
    L = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_
    a = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_
    bb = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
    C = math.hypot(a, bb)
    h = math.degrees(math.atan2(bb, a)) % 360
    return L, C, h


def hexs(rgb):
    return "#%02x%02x%02x" % rgb


def parse_hex(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def over(fg, alpha, bg):
    return tuple(round(f * alpha + b * (1 - alpha)) for f, b in zip(fg, bg))


def apca(text, bg):
    def y(rgb):
        r, g, b = (c / 255 for c in rgb)
        return 0.2126729 * r ** 2.4 + 0.7151522 * g ** 2.4 + 0.0721750 * b ** 2.4
    yt, yb = y(text), y(bg)
    thr, clamp = 0.022, 1.414
    yt = yt + (thr - yt) ** clamp if yt < thr else yt
    yb = yb + (thr - yb) ** clamp if yb < thr else yb
    if abs(yb - yt) < 0.0005:
        return 0.0
    if yb > yt:
        sapc = (yb ** 0.56 - yt ** 0.57) * 1.14
        return 0.0 if sapc < 0.1 else (sapc - 0.027) * 100
    sapc = (yb ** 0.65 - yt ** 0.62) * 1.14
    return 0.0 if sapc > -0.1 else (sapc + 0.027) * 100


def wcag(a, b):
    def lum(rgb):
        r, g, bb = (srgb_decode(c / 255) for c in rgb)
        return 0.2126 * r + 0.7152 * g + 0.0722 * bb
    la, lb = lum(a), lum(b)
    hi, lo = max(la, lb), min(la, lb)
    return (hi + 0.05) / (lo + 0.05)


def parse_palette(source, name):
    start = source.index("public let %s = ColorPalette(" % name)
    end = source.index("\n)\n", start)
    block = source[start:end]
    values = {}
    for m in re.finditer(r"(\w+)\s*:\s*\[?NSColor\(0x([0-9a-fA-F]{6})(?:,\s*([0-9.]+))?\)", block):
        values[m.group(1)] = (parse_hex(m.group(2)), float(m.group(3)) if m.group(3) else 1.0)
    return values


def g(L):
    return oklch_to_rgb(L)


DARK = {
    "listBackground": 0.180,
    "chatBackground": 0.200,
    "background": 0.225,
    "grayUI": 0.200,
    "grayHighlight": 0.255,
    "grayBackground": 0.272,
    "selectMessage": 0.262,
    "selectMessageBubble": 0.262,
    "grayForeground": 0.340,
    "border": 0.315,
    "text": 0.925,
    "basicAccent": 0.925,
    "accent": 0.925,
    "link": 0.925,
    "accentIcon": 0.925,
    "badge": 0.925,
    "indicatorColor": 0.925,
    "accentSelect": 0.86,
    "darkGrayText": 0.85,
    "grayText": 0.775,
    "listGrayText": 0.775,
    "grayIcon": 0.775,
    "chatDateText": 0.8,
    "chatDateActive": 0.255,
    "premium": 0.775,
    "badgeMuted": 0.440,
    "selectText": 0.420,
    "monospacedPre": 0.925,
    "monospacedCode": 0.925,
    "bubbleBackground_incoming": 0.272,
    "bubbleBorder_incoming": 0.320,
    "bubbleBackground_outgoing": 0.405,
    "bubbleBorder_outgoing": 0.405,
    "bubbleBackgroundHighlight_incoming": 0.320,
    "bubbleBackgroundHighlight_outgoing": 0.455,
    "textBubble_incoming": 0.925,
    "textBubble_outgoing": 0.955,
    "linkBubble_incoming": 0.925,
    "linkBubble_outgoing": 0.955,
    "monospacedPreBubble_incoming": 0.925,
    "monospacedPreBubble_outgoing": 0.955,
    "monospacedCodeBubble_incoming": 0.925,
    "monospacedCodeBubble_outgoing": 0.955,
    "grayTextBubble_incoming": 0.78,
    "grayTextBubble_outgoing": 0.86,
    "grayIconBubble_incoming": 0.78,
    "grayIconBubble_outgoing": 0.86,
    "accentIconBubble_incoming": 0.78,
    "accentIconBubble_outgoing": 0.88,
    "selectTextBubble_incoming": 0.440,
    "selectTextBubble_outgoing": 0.560,
    "fileActivityBackground": 0.925,
    "fileActivityForeground": 0.225,
    "fileActivityBackgroundBubble_incoming": 0.925,
    "fileActivityForegroundBubble_incoming": 0.272,
    "fileActivityBackgroundBubble_outgoing": 0.955,
    "fileActivityForegroundBubble_outgoing": 0.405,
    "waveformForeground": 0.925,
    "waveformBackgroundBubble_incoming": 0.480,
    "waveformBackgroundBubble_outgoing": 0.600,
    "waveformForegroundBubble_incoming": 0.925,
    "waveformForegroundBubble_outgoing": 0.955,
    "webPreviewActivity": 0.925,
    "webPreviewActivityBubble_incoming": 0.925,
    "webPreviewActivityBubble_outgoing": 0.955,
    "chatReplyTitle": 0.925,
    "chatReplyTextEnabled": 0.925,
    "chatReplyTextDisabled": 0.775,
    "chatReplyTitleBubble_incoming": 0.925,
    "chatReplyTitleBubble_outgoing": 0.955,
    "chatReplyTextEnabledBubble_incoming": 0.925,
    "chatReplyTextEnabledBubble_outgoing": 0.955,
    "chatReplyTextDisabledBubble_incoming": 0.8,
    "chatReplyTextDisabledBubble_outgoing": 0.86,
    "groupPeerNameRed": 0.925,
    "groupPeerNameOrange": 0.925,
    "groupPeerNameViolet": 0.925,
    "groupPeerNameGreen": 0.925,
    "groupPeerNameCyan": 0.925,
    "groupPeerNameLightBlue": 0.925,
    "groupPeerNameBlue": 0.925,
    "revealAction_neutral1_background": 0.420,
    "revealAction_neutral1_foreground": 0.955,
    "revealAction_neutral2_background": 0.500,
    "revealAction_neutral2_foreground": 0.955,
    "revealAction_accent_background": 0.925,
    "revealAction_accent_foreground": 0.225,
    "revealAction_warning_background": 0.500,
    "revealAction_warning_foreground": 0.955,
    "revealAction_inactive_background": 0.360,
    "revealAction_inactive_foreground": 0.925,
    "revealAction_destructive_foreground": 0.955,
    "revealAction_constructive_foreground": 0.955,
}

DARK_ALPHA = {
    "grayTransparent": (0.300, 0.5),
    "waveformBackground": (0.775, 0.7),
}

LIGHT = {
    "listBackground": 0.955,
    "chatBackground": 0.970,
    "background": 0.995,
    "grayUI": 0.980,
    "grayHighlight": 0.968,
    "grayBackground": 0.948,
    "selectMessage": 0.940,
    "selectMessageBubble": 0.940,
    "grayForeground": 0.885,
    "border": 0.915,
    "text": 0.38,
    "basicAccent": 0.38,
    "accent": 0.38,
    "link": 0.38,
    "accentIcon": 0.38,
    "badge": 0.38,
    "indicatorColor": 0.46,
    "accentSelect": 0.42,
    "darkGrayText": 0.46,
    "grayText": 0.56,
    "listGrayText": 0.515,
    "grayIcon": 0.58,
    "chatDateText": 0.54,
    "chatDateActive": 0.995,
    "premium": 0.56,
    "badgeMuted": 0.850,
    "selectText": 0.860,
    "monospacedPre": 0.38,
    "monospacedCode": 0.38,
    "bubbleBackground_incoming": 0.995,
    "bubbleBorder_incoming": 0.900,
    "bubbleBackground_outgoing": 0.905,
    "bubbleBorder_outgoing": 0.905,
    "bubbleBackgroundHighlight_incoming": 0.945,
    "bubbleBackgroundHighlight_outgoing": 0.860,
    "textBubble_incoming": 0.38,
    "textBubble_outgoing": 0.3,
    "linkBubble_incoming": 0.38,
    "linkBubble_outgoing": 0.3,
    "monospacedPreBubble_incoming": 0.38,
    "monospacedPreBubble_outgoing": 0.3,
    "monospacedCodeBubble_incoming": 0.38,
    "monospacedCodeBubble_outgoing": 0.3,
    "grayTextBubble_incoming": 0.54,
    "grayTextBubble_outgoing": 0.48,
    "grayIconBubble_incoming": 0.56,
    "grayIconBubble_outgoing": 0.48,
    "accentIconBubble_incoming": 0.56,
    "accentIconBubble_outgoing": 0.42,
    "selectTextBubble_incoming": 0.860,
    "selectTextBubble_outgoing": 0.800,
    "fileActivityBackground": 0.38,
    "fileActivityForeground": 0.995,
    "fileActivityBackgroundBubble_incoming": 0.38,
    "fileActivityForegroundBubble_incoming": 0.995,
    "fileActivityBackgroundBubble_outgoing": 0.3,
    "fileActivityForegroundBubble_outgoing": 0.905,
    "waveformForeground": 0.38,
    "waveformBackgroundBubble_incoming": 0.780,
    "waveformBackgroundBubble_outgoing": 0.700,
    "waveformForegroundBubble_incoming": 0.38,
    "waveformForegroundBubble_outgoing": 0.3,
    "webPreviewActivity": 0.38,
    "webPreviewActivityBubble_incoming": 0.38,
    "webPreviewActivityBubble_outgoing": 0.3,
    "chatReplyTitle": 0.38,
    "chatReplyTextEnabled": 0.38,
    "chatReplyTextDisabled": 0.56,
    "chatReplyTitleBubble_incoming": 0.38,
    "chatReplyTitleBubble_outgoing": 0.3,
    "chatReplyTextEnabledBubble_incoming": 0.38,
    "chatReplyTextEnabledBubble_outgoing": 0.3,
    "chatReplyTextDisabledBubble_incoming": 0.54,
    "chatReplyTextDisabledBubble_outgoing": 0.48,
    "groupPeerNameRed": 0.38,
    "groupPeerNameOrange": 0.38,
    "groupPeerNameViolet": 0.38,
    "groupPeerNameGreen": 0.38,
    "groupPeerNameCyan": 0.38,
    "groupPeerNameLightBlue": 0.38,
    "groupPeerNameBlue": 0.38,
    "revealAction_neutral1_background": 0.440,
    "revealAction_neutral1_foreground": 0.995,
    "revealAction_neutral2_background": 0.540,
    "revealAction_neutral2_foreground": 0.995,
    "revealAction_accent_background": 0.38,
    "revealAction_accent_foreground": 0.995,
    "revealAction_warning_background": 0.540,
    "revealAction_warning_foreground": 0.995,
    "revealAction_inactive_background": 0.600,
    "revealAction_inactive_foreground": 0.995,
    "revealAction_destructive_foreground": 0.995,
    "revealAction_constructive_foreground": 0.995,
}

LIGHT_ALPHA = {
    "grayTransparent": (0.960, 0.4),
    "waveformBackground": (0.560, 0.7),
}


HUES = {
    "monochromeDarkPalette": {"redUI": (0.680, 0.160, 24)},
    "monochromePalette": {"redUI": (0.600, 0.210, 28)},
}


def build(old, levels, alphas, hues=None):
    new = dict(old)
    for k, (L, C, h) in (hues or {}).items():
        new[k] = (oklch_to_rgb(L, C, h), 1.0)
    for k, L in levels.items():
        if k not in old:
            raise SystemExit("unknown token %s" % k)
        new[k] = (g(L), 1.0)
    for k, (L, a) in alphas.items():
        new[k] = (g(L), a)
    return new


def solid(p, k, under=None):
    rgb, a = p[k]
    if a >= 1.0 or under is None:
        return rgb
    return over(rgb, a, under)


ELEVATED = {True: 0.260, False: None}
LIST_SELECTION = {True: 0.380, False: 0.910}


def is_legacy(p):
    return p["text"][0] in ((0, 0, 0), (255, 255, 255))


def under_selected(p, monochrome_rule):
    accent = p["accent"][0]
    if monochrome_rule:
        return p["background"][0]
    lum = 0.2126 * accent[0] / 255 + 0.7152 * accent[1] / 255 + 0.0722 * accent[2] / 255
    return (0, 0, 0) if lum > 0.8 else (255, 255, 255)


def derived(p, after):
    d = {}
    dark = p["background"][0][0] < 128
    us = under_selected(p, after or not is_legacy(p))
    d["underSelectedColor"] = us
    d["chatListSelected"] = p["accentSelect"][0] if (after or not is_legacy(p)) else over(p["accentSelect"][0], 0.75, p["background"][0])
    accent = p["accent"][0]
    lum = 0.2126 * accent[0] / 255 + 0.7152 * accent[1] / 255 + 0.0722 * accent[2] / 255
    d["switchOn"] = (0x8a, 0x8a, 0x8a) if (lum > 0.8 and after) else ((0x9a, 0x9a, 0x9a) if lum > 0.8 else accent)
    d["knob"] = (255, 255, 255)
    d["white"] = (255, 255, 255)
    d["alertRed"] = over(p["redUI"][0], 0.75, (0, 0, 0))
    if after:
        d["elevated"] = g(ELEVATED[dark]) if ELEVATED[dark] is not None else p["background"][0]
        d["listSel"] = g(LIST_SELECTION[dark])
        d["listSelText"] = p["text"][0]
        d["listSelGray"] = p["darkGrayText"][0]
    else:
        d["elevated"] = p["background"][0]
        d["listSel"] = p["accentSelect"][0] if not is_legacy(p) else d["chatListSelected"]
        d["listSelText"] = us
        d["listSelGray"] = us
    return d


PAIRS = [
    ("Primary text", "text", "background", 75, "text"),
    ("Primary text on settings page", "text", "listBackground", 75, "text"),
    ("Message text, minimalist chat", "text", "chatBackground", 75, "text"),
    ("Secondary text (previews, status)", "grayText", "background", 60, "text"),
    ("Section description (settings)", "listGrayText", "listBackground", 60, "text"),
    ("Timestamp, minimalist chat", "grayText", "chatBackground", 45, "text"),
    ("Strong secondary text", "darkGrayText", "background", 60, "text"),
    ("Gray icon", "grayIcon", "background", 45, "icon"),
    ("Link / accent text", "link", "background", 75, "text"),
    ("Search placeholder", "grayText", "grayBackground", 45, "text"),
    ("Search text", "text", "grayBackground", 75, "text"),
    ("Text on accent (primary button)", "@underSelectedColor", "accent", 75, "text"),
    ("Unread badge number", "background", "badge", 60, "text"),
    ("Muted badge number", "text", "badgeMuted", 60, "text"),
    ("Strong selection (accentSelect) with on-accent text", "@underSelectedColor", "@chatListSelected", 75, "text"),
    ("Selected list row: name (chat list, suggestions, pickers)", "@listSelText", "@listSel", 75, "text"),
    ("Selected list row: secondary text", "@listSelGray", "@listSel", 60, "text"),
    ("Suggestion panel: name", "text", "@elevated", 75, "text"),
    ("Suggestion panel: @username", "grayText", "@elevated", 60, "text"),
    ("Incoming bubble text", "textBubble_incoming", "bubbleBackground_incoming", 75, "text"),
    ("Outgoing bubble text", "textBubble_outgoing", "bubbleBackground_outgoing", 75, "text"),
    ("Incoming bubble link", "linkBubble_incoming", "bubbleBackground_incoming", 75, "text"),
    ("Outgoing bubble link", "linkBubble_outgoing", "bubbleBackground_outgoing", 75, "text"),
    ("Incoming bubble time", "grayTextBubble_incoming", "bubbleBackground_incoming", 45, "text"),
    ("Outgoing bubble time", "grayTextBubble_outgoing", "bubbleBackground_outgoing", 45, "text"),
    ("Outgoing read checks", "accentIconBubble_outgoing", "bubbleBackground_outgoing", 45, "icon"),
    ("Reply title, incoming", "chatReplyTitleBubble_incoming", "bubbleBackground_incoming", 75, "text"),
    ("Reply text (disabled), incoming", "chatReplyTextDisabledBubble_incoming", "bubbleBackground_incoming", 60, "text"),
    ("Reply title, outgoing", "chatReplyTitleBubble_outgoing", "bubbleBackground_outgoing", 75, "text"),
    ("Code text, incoming", "monospacedPreBubble_incoming", "bubbleBackground_incoming", 75, "text"),
    ("Date pill text", "chatDateText", "chatDateActive", 60, "text"),
    ("Selected text (selection)", "text", "selectText", 60, "text"),
    ("Destructive text", "redUI", "background", 40, "text"),
    ("White on a red fill (badges)", "@white", "redUI", 45, "text"),
    ("Alert destructive button (red 75% over black)", "@white", "@alertRed", 60, "text"),
    ("File icon on circle, incoming", "fileActivityForegroundBubble_incoming", "fileActivityBackgroundBubble_incoming", 60, "icon"),
    ("File icon on circle, outgoing", "fileActivityForegroundBubble_outgoing", "fileActivityBackgroundBubble_outgoing", 60, "icon"),
    ("Swipe action: neutral", "revealAction_neutral1_foreground", "revealAction_neutral1_background", 60, "text"),
    ("Swipe action: inactive", "revealAction_inactive_foreground", "revealAction_inactive_background", 60, "text"),
    ("Swipe action: accent", "revealAction_accent_foreground", "revealAction_accent_background", 60, "text"),
]

SURFACES = [
    ("Card over settings page", "background", "listBackground"),
    ("Card over chat", "background", "chatBackground"),
    ("Separator on card", "border", "background"),
    ("Field fill on card", "grayBackground", "background"),
    ("Hover on card", "grayHighlight", "background"),
    ("Incoming bubble on chat", "bubbleBackground_incoming", "chatBackground"),
    ("Outgoing bubble on chat", "bubbleBackground_outgoing", "chatBackground"),
    ("Suggestion panel over input bar", "@elevated", "background"),
    ("Suggestion panel over chat", "@elevated", "chatBackground"),
    ("Selected row on suggestion panel", "@listSel", "@elevated"),
    ("Selected row on chat list", "@listSel", "background"),
    ("Separator on suggestion panel", "border", "@elevated"),
    ("Switch off track on card", "grayForeground", "background"),
    ("Switch on track on card", "@switchOn", "background"),
    ("Switch knob on on-track", "@knob", "@switchOn"),
]


def resolve(p, d, key):
    if key.startswith("@"):
        return d[key[1:]]
    return solid(p, key, p["background"][0])


def table(old, new, dark):
    od, nd = derived(old, False), derived(new, True)
    rows = []
    for title, fg, bg, target, kind in PAIRS:
        o_fg, o_bg = resolve(old, od, fg), resolve(old, od, bg)
        n_fg, n_bg = resolve(new, nd, fg), resolve(new, nd, bg)
        rows.append((title, fg, bg, target, kind, o_fg, o_bg, n_fg, n_bg))
    return rows, od, nd


def fmt_pairs(rows):
    out = []
    out.append("| Pairing | fg / bg | before | Lc / WCAG | after | Lc / WCAG | target |")
    out.append("|---|---|---|---|---|---|---|")
    fails = []
    for title, fg, bg, target, kind, o_fg, o_bg, n_fg, n_bg in rows:
        olc, nlc = apca(o_fg, o_bg), apca(n_fg, n_bg)
        ow, nw = wcag(o_fg, o_bg), wcag(n_fg, n_bg)
        cap = 95 if title.startswith(("Primary text", "Message text", "Incoming bubble text", "Outgoing bubble text")) else 106
        ok = abs(nlc) >= target and nw >= 3.0 and abs(nlc) <= cap
        if not ok:
            fails.append(title)
        out.append("| %s | %s / %s | %s on %s | %.0f / %.1f | %s on %s | %.0f / %.1f | %s%d %s |" % (
            title, fg.lstrip("@"), bg.lstrip("@"), hexs(o_fg), hexs(o_bg), abs(olc), ow, hexs(n_fg), hexs(n_bg), abs(nlc), nw,
            "Lc>=", target, "ok" if ok else "MISS"))
    return out, fails


def fmt_surfaces(old, new, od, nd):
    out = ["| Surface | before | WCAG | after | WCAG | dL (OKLCH) after |", "|---|---|---|---|---|---|"]
    for title, a, b in SURFACES:
        oa, ob = resolve(old, od, a), resolve(old, od, b)
        na, nb = resolve(new, nd, a), resolve(new, nd, b)
        dl = rgb_to_oklch(na)[0] - rgb_to_oklch(nb)[0]
        out.append("| %s | %s / %s | %.2f | %s / %s | %.2f | %+.3f |" % (title, hexs(oa), hexs(ob), wcag(oa, ob), hexs(na), hexs(nb), wcag(na, nb), dl))
    return out


def fmt_tokens(old, new, bgkey_for):
    out = ["| Token | OKLCH after | before | after |", "|---|---|---|---|"]
    for k in sorted(new.keys()):
        if old[k] == new[k]:
            continue
        (orgb, oa), (nrgb, na) = old[k], new[k]
        L, C, h = rgb_to_oklch(nrgb)
        chroma = "%.3f %.0f" % (C, h) if C > 0.005 else "0 0"
        out.append("| %s | oklch(%.3f %s)%s | %s%s | %s%s |" % (k, L, chroma, " / %.2f" % na if na < 1 else "", hexs(orgb), " @%.2f" % oa if oa < 1 else "", hexs(nrgb), " @%.2f" % na if na < 1 else ""))
    return out


def swift_value(rgb, a):
    hx = "0x%02x%02x%02x" % rgb
    if a < 1.0:
        return "NSColor(%s, %s)" % (hx, ("%.2f" % a).rstrip("0").rstrip("."))
    return "NSColor(%s)" % hx


def rewrite_swift(source, name, new):
    start = source.index("public let %s = ColorPalette(" % name)
    end = source.index("\n)\n", start)
    block = source[start:end]

    def repl(m):
        key = m.group(1)
        if key not in new:
            return m.group(0)
        rgb, a = new[key]
        value = swift_value(rgb, a)
        if m.group(0).count("[") and key == "bubbleBackground_outgoing":
            return "%s: [%s]" % (key, value)
        return "%s: %s" % (key, value)

    block = re.sub(r"(\w+)\s*:\s*\[?NSColor\(0x[0-9a-fA-F]{6}(?:,\s*[0-9.]+)?\)\]?", repl, block)
    return source[:start] + block + source[end:]


def main():
    base = sys.argv[sys.argv.index("--base") + 1] if "--base" in sys.argv else "HEAD"
    old_source = subprocess.check_output(["git", "-C", REPO, "-c", "core.commitGraph=false", "show", base + ":" + PALETTE_FILE], text=True)
    report = []
    news = {}
    all_fails = []
    for name, levels, alphas, dark in (("monochromeDarkPalette", DARK, DARK_ALPHA, True), ("monochromePalette", LIGHT, LIGHT_ALPHA, False)):
        old = parse_palette(old_source, name)
        new = build(old, levels, alphas, HUES[name])
        news[name] = new
        rows, od, nd = table(old, new, dark)
        report.append("## %s (%s)\n" % (name, "dark" if dark else "light"))
        report.append("### Text and icon pairings (APCA Lc, WCAG 2 ratio)\n")
        lines, fails = fmt_pairs(rows)
        all_fails += ["%s: %s" % (name, f) for f in fails]
        report += lines
        report.append("\n### Surfaces and non-text contrast\n")
        report += fmt_surfaces(old, new, od, nd)
        report.append("\n### Changed tokens\n")
        report += fmt_tokens(old, new, None)
        report.append("")
    text = "\n".join(report)
    print(text)
    if all_fails:
        print("\nMISSES:\n" + "\n".join(all_fails))
    if "--write" in sys.argv:
        path = REPO + "/" + PALETTE_FILE
        source = open(path).read()
        for name, new in news.items():
            source = rewrite_swift(source, name, new)
        open(path, "w").write(source)
        print("\nwrote " + path)


if __name__ == "__main__":
    main()
