use crate::color::max;
use crate::shade::Shade;
use std::ops::{Index, IndexMut};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Key {
    BasicAccent,
    Background,
    Text,
    GrayText,
    Link,
    Accent,
    RedUI,
    GreenUI,
    BlackTransparent,
    GrayTransparent,
    GrayUI,
    DarkGrayText,
    AccentSelect,
    SelectText,
    Border,
    GrayBackground,
    GrayForeground,
    GrayIcon,
    AccentIcon,
    BadgeMuted,
    Badge,
    IndicatorColor,
    SelectMessage,
    MonospacedPre,
    MonospacedCode,
    MonospacedPreBubbleIncoming,
    MonospacedPreBubbleOutgoing,
    MonospacedCodeBubbleIncoming,
    MonospacedCodeBubbleOutgoing,
    SelectTextBubbleIncoming,
    SelectTextBubbleOutgoing,
    BubbleBackgroundIncoming,
    BubbleBorderIncoming,
    BubbleBorderOutgoing,
    GrayTextBubbleIncoming,
    GrayTextBubbleOutgoing,
    GrayIconBubbleIncoming,
    GrayIconBubbleOutgoing,
    AccentIconBubbleIncoming,
    AccentIconBubbleOutgoing,
    LinkBubbleIncoming,
    LinkBubbleOutgoing,
    TextBubbleIncoming,
    TextBubbleOutgoing,
    SelectMessageBubble,
    FileActivityBackground,
    FileActivityForeground,
    FileActivityBackgroundBubbleIncoming,
    FileActivityBackgroundBubbleOutgoing,
    FileActivityForegroundBubbleIncoming,
    FileActivityForegroundBubbleOutgoing,
    WaveformBackground,
    WaveformForeground,
    WaveformBackgroundBubbleIncoming,
    WaveformBackgroundBubbleOutgoing,
    WaveformForegroundBubbleIncoming,
    WaveformForegroundBubbleOutgoing,
    WebPreviewActivity,
    WebPreviewActivityBubbleIncoming,
    WebPreviewActivityBubbleOutgoing,
    RedBubbleIncoming,
    RedBubbleOutgoing,
    GreenBubbleIncoming,
    GreenBubbleOutgoing,
    ChatReplyTitle,
    ChatReplyTextEnabled,
    ChatReplyTextDisabled,
    ChatReplyTitleBubbleIncoming,
    ChatReplyTitleBubbleOutgoing,
    ChatReplyTextEnabledBubbleIncoming,
    ChatReplyTextEnabledBubbleOutgoing,
    ChatReplyTextDisabledBubbleIncoming,
    ChatReplyTextDisabledBubbleOutgoing,
    GroupPeerNameRed,
    GroupPeerNameOrange,
    GroupPeerNameViolet,
    GroupPeerNameGreen,
    GroupPeerNameCyan,
    GroupPeerNameLightBlue,
    GroupPeerNameBlue,
    PeerAvatarRedTop,
    PeerAvatarRedBottom,
    PeerAvatarOrangeTop,
    PeerAvatarOrangeBottom,
    PeerAvatarVioletTop,
    PeerAvatarVioletBottom,
    PeerAvatarGreenTop,
    PeerAvatarGreenBottom,
    PeerAvatarCyanTop,
    PeerAvatarCyanBottom,
    PeerAvatarBlueTop,
    PeerAvatarBlueBottom,
    PeerAvatarPinkTop,
    PeerAvatarPinkBottom,
    BubbleBackgroundHighlightIncoming,
    BubbleBackgroundHighlightOutgoing,
    ChatDateActive,
    ChatDateText,
    RevealActionNeutral1Background,
    RevealActionNeutral1Foreground,
    RevealActionNeutral2Background,
    RevealActionNeutral2Foreground,
    RevealActionDestructiveBackground,
    RevealActionDestructiveForeground,
    RevealActionConstructiveBackground,
    RevealActionConstructiveForeground,
    RevealActionAccentBackground,
    RevealActionAccentForeground,
    RevealActionWarningBackground,
    RevealActionWarningForeground,
    RevealActionInactiveBackground,
    RevealActionInactiveForeground,
    ChatBackground,
    ListBackground,
    ListGrayText,
    GrayHighlight,
    FocusAnimationColor,
    Premium,
    Vibrant,
}
use Key::*;

pub const KEYS: usize = Vibrant as usize + 1;

const OPAQUE: [Key; 15] = [
    Background,
    GrayBackground,
    GrayForeground,
    Text,
    Link,
    GrayText,
    Accent,
    TextBubbleIncoming,
    TextBubbleOutgoing,
    GrayTextBubbleIncoming,
    GrayTextBubbleOutgoing,
    BubbleBackgroundIncoming,
    LinkBubbleIncoming,
    LinkBubbleOutgoing,
    ChatBackground,
];

const KEEPS_ALPHA: [Key; 8] = [
    ListBackground,
    ListGrayText,
    GrayHighlight,
    FocusAnimationColor,
    Premium,
    Vibrant,
    SelectMessage,
    SelectMessageBubble,
];

const LEAST_ALPHA: f64 = 0.6;

#[derive(Clone, Debug, PartialEq)]
pub struct Palette {
    pub colors: [Shade; KEYS],
    pub outgoing: Vec<Shade>,
}

impl Index<Key> for Palette {
    type Output = Shade;

    fn index(&self, key: Key) -> &Shade {
        &self.colors[key as usize]
    }
}

impl IndexMut<Key> for Palette {
    fn index_mut(&mut self, key: Key) -> &mut Shade {
        &mut self.colors[key as usize]
    }
}

impl Palette {
    fn set<const N: usize>(&mut self, keys: [Key; N], shade: Shade) {
        keys.into_iter().for_each(|key| self[key] = shade);
    }

    pub fn make_readable(&mut self) {
        OPAQUE.into_iter().for_each(|key| self[key] = self[key].with_alpha(1.0));
        self.outgoing.iter_mut().for_each(|shade| *shade = shade.with_alpha(1.0));
        let (background, incoming) = (self[Background], self[BubbleBackgroundIncoming]);
        self.keep_readable([Link, Text, Accent, AccentIcon, GrayIcon, GrayText, AccentSelect], background);
        self.keep_readable(
            [TextBubbleIncoming, GrayTextBubbleIncoming, GrayIconBubbleIncoming, AccentIconBubbleIncoming],
            incoming,
        );
        if let Some(outgoing) = blend(&self.outgoing) {
            self.keep_readable(
                [TextBubbleOutgoing, GrayTextBubbleOutgoing, GrayIconBubbleOutgoing, AccentIconBubbleOutgoing],
                outgoing,
            );
        }
        let kept = KEEPS_ALPHA.map(|key| self[key]);
        self.colors.iter_mut().for_each(|shade| *shade = shade.with_alpha(max(LEAST_ALPHA, shade.alpha)));
        KEEPS_ALPHA.into_iter().zip(kept).for_each(|(key, shade)| self[key] = shade);
    }

    fn keep_readable<const N: usize>(&mut self, keys: [Key; N], background: Shade) {
        for key in keys {
            if self[key].is_close_to(&background) {
                self[key] = background.readable();
            }
        }
    }

    pub fn take_accent(&mut self, accent: Shade, messages: &[Shade], is_day_classic: bool, is_tinted: bool) {
        let (hue, saturation, brightness) = accent.hsb();
        let adjusted = Shade::hsb_color(hue, saturation, max(brightness, 0.18), 1.0);
        let blended = blend(messages).unwrap_or_else(|| match adjusted.hsb() {
            (hue, saturation, brightness) if is_day_classic => {
                let pale = if saturation > 0.0 { 0.14 } else { 0.0 };
                Shade::hsb_color(hue, pale, 0.79 + brightness * 0.21, 1.0)
            }
            _ => accent,
        });
        self.outgoing = if messages.is_empty() { vec![blended] } else { messages.to_vec() };

        let first = self.outgoing[0];
        let is_light = first.lightness() > 0.75;
        let text = if is_light { Shade::BLACK } else { Shade::WHITE };
        let shade = if is_light { first.multiplied(1.344 * 0.75, 4.554 * 1.1, 0.549) } else { text };
        let secondary = if is_light { shade.with_alpha(0.8) } else { shade };
        let pick = |light, dark| if is_light { light } else { dark };

        self.set(
            [
                Link,
                Accent,
                AccentSelect,
                AccentIcon,
                Badge,
                FileActivityBackground,
                FileActivityBackgroundBubbleIncoming,
                WaveformForeground,
                WaveformForegroundBubbleIncoming,
                WebPreviewActivity,
                ChatReplyTitle,
                ChatReplyTitleBubbleIncoming,
            ],
            accent,
        );
        self.set([MonospacedPreBubbleOutgoing, MonospacedCodeBubbleOutgoing, TextBubbleOutgoing], text);
        self.set(
            [
                GrayTextBubbleOutgoing,
                GrayIconBubbleOutgoing,
                ChatReplyTitleBubbleOutgoing,
                ChatReplyTextDisabledBubbleOutgoing,
            ],
            secondary,
        );
        self.set([AccentIconBubbleOutgoing, LinkBubbleOutgoing], pick(secondary, Shade::WHITE));
        self.set(
            [FileActivityBackgroundBubbleOutgoing, WebPreviewActivityBubbleOutgoing],
            pick(secondary.with_alpha(1.0), Shade::WHITE),
        );
        self[FileActivityForegroundBubbleIncoming] = Shade::WHITE;
        self[FileActivityForegroundBubbleOutgoing] = pick(Shade::WHITE, accent);
        self[WaveformBackgroundBubbleIncoming] = accent.with_alpha(0.6);
        self[WaveformBackgroundBubbleOutgoing] = shade.with_alpha(LEAST_ALPHA);
        self[WaveformForegroundBubbleOutgoing] = pick(secondary, Shade::WHITE.with_alpha(LEAST_ALPHA));
        self[ChatReplyTextEnabledBubbleOutgoing] = pick(text, secondary);
        self[BubbleBorderOutgoing] = blended.with_alpha(0.7);
        self[BubbleBackgroundHighlightOutgoing] = pick(first, blended).multiplied(1.024, 0.9, 0.9);
        if is_light {
            let (_, saturation, brightness) = first.hsb();
            self[SelectTextBubbleOutgoing] = if saturation > 0.0 || brightness * 1.2 <= 1.0 {
                first.darker(-0.2)
            } else {
                first.multiplied(1.0, 1.0, 0.871)
            };
        }
        if is_tinted {
            let tint = |saturation, brightness| adjusted.multiplied(1.024, saturation, brightness);
            let background = tint(0.585, 0.25);
            self[Background] = background;
            self[Border] = tint(0.585, 0.3);
            self.set([GrayBackground, GrayForeground], tint(0.573, 0.18));
            self[BubbleBackgroundIncoming] = tint(0.573, 0.28);
            self.set([BubbleBorderIncoming, BubbleBackgroundHighlightIncoming], tint(0.573, 0.38));
            self[ChatBackground] = tint(0.570, 0.14);
            self[SelectMessage] = tint(0.570, 0.3);
            self[ListBackground] = tint(0.572, 0.16);
            self[GrayHighlight] = background.darker(0.08);
        }
        self.make_readable();
    }

    pub fn changes<'a>(&'a self, before: &'a [Shade; KEYS]) -> impl Iterator<Item = (usize, Shade)> + 'a {
        (0..KEYS).filter(|&at| self.colors[at] != before[at]).map(|at| (at, self.colors[at]))
    }
}

fn blend(shades: &[Shade]) -> Option<Shade> {
    shades.iter().copied().reduce(|blended, shade| blended.blended(0.5, &shade))
}

pub fn media(fill: Shade, text: Shade, accent: Shade) -> impl Iterator<Item = (usize, Shade)> {
    const FILLS: [Key; 8] = [
        Background,
        BubbleBackgroundIncoming,
        BubbleBorderIncoming,
        BubbleBorderOutgoing,
        FileActivityForegroundBubbleIncoming,
        FileActivityForegroundBubbleOutgoing,
        ChatBackground,
        ListBackground,
    ];
    const TEXTS: [Key; 9] = [
        Text,
        MonospacedPreBubbleIncoming,
        MonospacedPreBubbleOutgoing,
        MonospacedCodeBubbleIncoming,
        MonospacedCodeBubbleOutgoing,
        TextBubbleIncoming,
        TextBubbleOutgoing,
        ChatReplyTextEnabledBubbleIncoming,
        ChatReplyTextEnabledBubbleOutgoing,
    ];
    const ACCENTS: [Key; 24] = [
        GrayText,
        Link,
        Accent,
        AccentSelect,
        AccentIcon,
        GrayTextBubbleIncoming,
        GrayTextBubbleOutgoing,
        GrayIconBubbleIncoming,
        GrayIconBubbleOutgoing,
        AccentIconBubbleIncoming,
        AccentIconBubbleOutgoing,
        LinkBubbleIncoming,
        LinkBubbleOutgoing,
        FileActivityBackgroundBubbleIncoming,
        FileActivityBackgroundBubbleOutgoing,
        WaveformForegroundBubbleIncoming,
        WaveformForegroundBubbleOutgoing,
        WebPreviewActivity,
        WebPreviewActivityBubbleIncoming,
        WebPreviewActivityBubbleOutgoing,
        ChatReplyTitleBubbleIncoming,
        ChatReplyTitleBubbleOutgoing,
        ChatReplyTextDisabledBubbleIncoming,
        ChatReplyTextDisabledBubbleOutgoing,
    ];
    const HIGHLIGHTS: [Key; 2] = [BubbleBackgroundHighlightIncoming, BubbleBackgroundHighlightOutgoing];
    let highlight = fill.blended(0.12, &text);
    [(&FILLS[..], fill), (&TEXTS, text), (&ACCENTS, accent), (&HIGHLIGHTS, highlight)]
        .into_iter()
        .flat_map(|(keys, shade)| keys.iter().map(move |&key| (key as usize, shade)))
}
