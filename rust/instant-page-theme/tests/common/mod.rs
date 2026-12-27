use telegram_instant_page_theme::*;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Ink(pub u32, pub f64, Operation);

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Operation {
    Plain,
    Darker(f64),
    Blend(f64, u32, f64),
}

impl Color for Ink {
    fn rgb(rgb: u32, alpha: f64) -> Self {
        Self(rgb, alpha, Operation::Plain)
    }
    fn clear() -> Self {
        Self::rgb(0, 0.)
    }
    fn alpha(self) -> f64 {
        self.1
    }
    fn with_alpha(self, alpha: f64) -> Self {
        Self::rgb(self.0, alpha)
    }
    fn darker(self, amount: f64) -> Self {
        Self(self.0, self.1, Operation::Darker(amount))
    }
    fn blended(self, fraction: f64, other: Self) -> Self {
        Self(self.0, self.1, Operation::Blend(fraction, other.0, other.1))
    }
}

fn bits(v: f64) -> String {
    if v.is_nan() { "nan".into() } else { format!("{:x}", v.to_bits()) }
}

fn value(ink: Ink) -> String {
    let operation = match ink.2 {
        Operation::Plain => String::new(),
        Operation::Darker(d) => format!("d{}", bits(d)),
        Operation::Blend(f, rgb, a) => format!("b{}:{rgb}:{}", bits(f), bits(a)),
    };
    format!("{}:{}{operation}", ink.0, bits(ink.1))
}

fn describe(a: Attributes<Ink>) -> String {
    format!("{:?} {} {} {:?} {} {}", a.style, bits(a.size), bits(a.spacing), a.weight, a.underline, value(a.color))
        .to_ascii_lowercase()
}

struct Random(u32);

impl Random {
    fn draw(&mut self, n: usize) -> usize {
        self.0 = self.0.wrapping_mul(1664525).wrapping_add(1013904223);
        (self.0 >> 8) as usize % n
    }

    fn flag(&mut self) -> bool {
        self.draw(2) == 1
    }

    fn metric(&mut self) -> f64 {
        let values = [-0., 0., 1., -1., f64::NAN, f64::INFINITY, f64::NEG_INFINITY, f64::MAX, f64::from_bits(1)];
        values.get(self.draw(32)).copied().unwrap_or_else(|| (self.draw(5000) as f64 - 1000.) / 97.)
    }
}

fn ink(id: u32) -> Ink {
    Ink::rgb(id, f64::from(id) / 17.)
}

pub fn answer(seed: u32) -> String {
    use Category::*;
    let mut r = Random(seed);
    let mut p = if r.flag() {
        let font = Metrics { size: r.metric(), ascender: r.metric(), descender: r.metric() };
        chat(
            &Chat {
                dark: r.flag(),
                incoming: r.flag(),
                bubbled: r.flag(),
                quote: r.flag().then_some(ink(14)),
                primary: ink(1),
                secondary: ink(2),
                link: ink(3),
                incoming_background: ink(4),
                outgoing_background: ink(5),
                gray_background: ink(6),
                border: ink(7),
                accent: ink(8),
                activity: ink(9),
                activity_background: ink(10),
                activity_foreground: ink(11),
                under_selected: ink(12),
                red: ink(13),
            },
            &font,
        )
    } else {
        reader([Kind::Light, Kind::Dark, Kind::Sepia, Kind::Gray][r.draw(4)], r.flag())
    };
    if r.flag() {
        p = p.scaled(r.metric(), r.flag())
    }
    let a = p.attributes([Kicker, Header, Subheader, Paragraph, Caption, Credit, Table, Article][r.draw(8)], r.flag());
    let h = p.heading(r.draw(14) as i32 - 3, r.flag());
    let colors = [
        Some(p.background),
        Some(p.code),
        Some(p.link),
        Some(p.text_highlight),
        Some(p.link_highlight),
        Some(p.marker),
        Some(p.panel),
        Some(p.panel_highlight),
        Some(p.panel_primary),
        Some(p.panel_secondary),
        Some(p.panel_accent),
        Some(p.table_border),
        Some(p.table_header),
        Some(p.control),
        p.image_tint,
        Some(p.overlay),
        Some(p.separator),
        Some(p.quote),
        Some(p.danger),
        Some(p.success),
        Some(p.checklist_border),
        Some(p.checkbox_fill),
        Some(p.checkbox_foreground),
    ];
    let color = colors[r.draw(colors.len())].map_or_else(|| "-".into(), value);
    format!("{} {} {} {} {color}", p.kind as u8, p.serif, describe(a), describe(h))
}
