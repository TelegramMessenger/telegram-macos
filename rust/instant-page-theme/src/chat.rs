use crate::{Attributes, Color, Kind, Theme};

#[derive(Clone, Copy, Debug)]
pub struct Metrics {
    pub size: f64,
    pub ascender: f64,
    pub descender: f64,
}

impl Metrics {
    pub fn body_spacing(&self) -> f64 {
        let chat = (self.ascender - self.descender).floor();
        let spacing = (chat * 0.12).floor();
        let rich = (self.ascender + self.descender).floor();
        if rich > 0.0 {
            let required = chat + spacing - rich;
            (if required > 0.0 { required } else { 0.0 } + 0.5) / rich
        } else {
            1.12
        }
    }
}

pub struct Chat<C> {
    pub dark: bool,
    pub incoming: bool,
    pub bubbled: bool,
    pub primary: C,
    pub secondary: C,
    pub link: C,
    pub quote: Option<C>,
    pub incoming_background: C,
    pub outgoing_background: C,
    pub gray_background: C,
    pub border: C,
    pub accent: C,
    pub activity: C,
    pub activity_background: C,
    pub activity_foreground: C,
    pub under_selected: C,
    pub red: C,
}

pub fn chat<C: Color>(colors: &Chat<C>, font: &Metrics) -> Theme<C> {
    let c = colors;
    let (code, border) = if c.bubbled {
        let background = if c.incoming { c.incoming_background } else { c.outgoing_background };
        (background.darker(if c.dark { -0.06 } else { 0.04 }), c.primary.with_alpha(0.15))
    } else {
        (c.gray_background, c.border)
    };
    let accent = if c.incoming { c.accent } else { c.activity };
    let fill = if c.incoming { c.accent } else { c.activity_background };
    let monochrome = c.dark && !c.incoming && c.bubbled;
    let foreground = if c.incoming {
        c.under_selected
    } else if monochrome {
        c.outgoing_background
    } else {
        c.activity_foreground
    };
    let panel = fill.with_alpha(0.1);
    let incoming_light = c.incoming && !c.dark;
    let separator_alpha = if c.dark {
        0.5
    } else if c.incoming {
        0.6
    } else {
        0.65
    };
    let highlight = c.link.with_alpha(0.1);
    Theme {
        kind: if c.dark { Kind::Dark } else { Kind::Light },
        text: [
            Attributes::new(13.0, 0.85, c.secondary),
            Attributes::heading(24.0, 1.0, c.primary),
            Attributes::heading(22.0, 1.0, c.primary),
            Attributes::new(font.size, font.body_spacing(), c.primary),
            Attributes::new(12.0, 1.0, c.secondary),
            Attributes::new(11.0, 1.0, c.secondary),
            Attributes::new(font.size, 1.0, c.primary),
            Attributes::new(14.0, 1.0, c.primary),
        ],
        serif: false,
        background: C::clear(),
        code,
        link: c.link,
        text_highlight: highlight,
        link_highlight: highlight,
        marker: if c.dark { C::rgb(0xffd54f, 1.0).with_alpha(0.35) } else { C::rgb(0xfef3bc, 1.0) },
        panel,
        panel_highlight: fill.with_alpha(0.25),
        panel_primary: if c.incoming { c.primary } else { accent },
        panel_secondary: c.secondary,
        panel_accent: accent,
        table_border: border,
        table_header: if incoming_light { C::rgb(0, 0.05) } else { panel },
        control: fill,
        image_tint: None,
        overlay: if c.dark { C::rgb(0, 0.2) } else { C::rgb(0xffffff, 0.7) },
        separator: c
            .secondary
            .with_alpha(c.secondary.alpha() * separator_alpha)
            .blended(0.3, accent.with_alpha(accent.alpha() * 0.2)),
        quote: c.quote.unwrap_or(c.link),
        danger: if monochrome { accent } else { c.red },
        success: if monochrome { accent } else { C::rgb(if c.dark { 0x30cf30 } else { 0x26972c }, 1.0) },
        checklist_border: if incoming_light { C::rgb(0, 0.1) } else { fill.with_alpha(fill.alpha() * 0.25) },
        checkbox_fill: fill,
        checkbox_foreground: foreground,
    }
}
