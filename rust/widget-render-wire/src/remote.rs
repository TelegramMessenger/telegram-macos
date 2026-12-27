#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    fn finite(self) -> bool {
        [self.x, self.y, self.width, self.height].into_iter().all(f64::is_finite)
    }

    pub fn normalized(self) -> Self {
        if self.x == f64::INFINITY || self.y == f64::INFINITY {
            return Self { x: f64::INFINITY, y: f64::INFINITY, width: 0.0, height: 0.0 };
        }
        Self {
            x: self.x + if self.width < 0.0 { self.width } else { 0.0 },
            y: self.y + if self.height < 0.0 { self.height } else { 0.0 },
            width: self.width.abs(),
            height: self.height.abs(),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Surface<'a> {
    pub token: &'a str,
    pub rect: Rect,
    pub active: bool,
}

pub fn surfaces<'a>(input: &[Surface<'a>], width: f64, height: f64) -> Vec<Surface<'a>> {
    let mut accepted: Vec<Surface<'a>> = Vec::new();
    for &s in input {
        let r = s.rect;
        if (1..=12).contains(&s.token.len())
            && s.token.bytes().all(|b| b.is_ascii_digit())
            && r.finite()
            && r.width >= 1.0
            && r.height >= 1.0
            && r.width <= width + 1.0
            && r.height <= height + 1.0
            && (r.x + r.width).min(width) - r.x.max(0.0) >= 1.0
            && (r.y + r.height).min(height) - r.y.max(0.0) >= 1.0
            && !accepted.iter().any(|a| a.token == s.token)
        {
            accepted.push(s);
            if accepted.len() == 8 {
                break;
            }
        }
    }
    accepted
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Resize {
    pub old: f64,
    pub new: f64,
    pub top: f64,
    pub bottom: f64,
    pub from: Option<f64>,
    pub to: Option<f64>,
    pub keeps_bottom: bool,
}

impl Resize {
    pub fn bounded(mut self) -> Self {
        fn clamp(n: f64, max: f64) -> f64 {
            if n.is_finite() { n.clamp(0.0, max) } else { 0.0 }
        }
        self.old = clamp(self.old, 16384.0);
        self.new = clamp(self.new, 16384.0);
        let limit = if self.old > self.new { self.old } else { self.new };
        self.top = clamp(self.top, limit);
        self.bottom = clamp(self.bottom, limit);
        self.from = self.from.map(|v| clamp(v, 16384.0));
        self.to = self.to.map(|v| clamp(v, 16384.0));
        self
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct State<'a> {
    pub has_selection: bool,
    pub text: Option<&'a str>,
    pub resize: Option<Resize>,
    pub horizontal: &'a [Rect],
    pub vertical: &'a [Rect],
}

impl State<'_> {
    pub fn bounded(mut self) -> Self {
        self.text = self.text.map(|text| {
            let mut end = text.len().min(1 << 20);
            while !text.is_char_boundary(end) {
                end -= 1;
            }
            &text[..end]
        });
        self.resize = self.resize.map(Resize::bounded);
        self.horizontal = &self.horizontal[..self.horizontal.len().min(256)];
        self.vertical = &self.vertical[..self.vertical.len().min(256)];
        self
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ItemKind {
    Option,
    Header,
    Separator,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Item<S> {
    pub kind: ItemKind,
    pub title: S,
    pub enabled: bool,
    pub selected: bool,
}

#[derive(Debug, PartialEq)]
pub struct Menu {
    pub items: Vec<Item<String>>,
    pub rect: Rect,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Category {
    Control,
    Format,
    LineSeparator,
    ParagraphSeparator,
    PrivateUse,
    Unassigned,
    Other,
}

fn clean_title(text: &str, category: &impl Fn(char) -> Category) -> String {
    const MAX_UNITS: usize = 256;
    if text.len() <= MAX_UNITS && text.bytes().all(|b| (b' '..=b'~').contains(&b)) {
        return text.to_owned();
    }
    let mut title = String::new();
    let mut units = 0;
    for c in text.chars() {
        if c.is_control() || (!c.is_ascii() && category(c) != Category::Other) {
            continue;
        }
        units += c.len_utf16();
        if units > MAX_UNITS {
            break;
        }
        if title.is_empty() {
            title.reserve(text.len().min(MAX_UNITS));
        }
        title.push(c);
    }
    title
}

impl Menu {
    pub fn bounded(
        items: &[Item<&str>],
        rect: Rect,
        width: f64,
        height: f64,
        category: impl Fn(char) -> Category,
    ) -> Option<Self> {
        if !((1..=256).contains(&items.len()) && rect.finite() && width > 0.0 && height > 0.0) {
            return None;
        }
        let clip = |v: f64, bound: f64| if v > 0.0 { v.min(bound) } else { 0.0 };
        let x = clip(rect.x, width);
        let y = clip(rect.y, height);
        let rect = Rect { x, y, width: clip(rect.width, width - x), height: clip(rect.height, height - y) };
        let items = items
            .iter()
            .map(|item| Item {
                kind: item.kind,
                title: clean_title(item.title, &category),
                enabled: item.enabled,
                selected: item.selected,
            })
            .collect();
        Some(Self { items, rect })
    }

    pub fn accepts(&self, choice: i64) -> bool {
        usize::try_from(choice)
            .ok()
            .and_then(|i| self.items.get(i))
            .is_some_and(|item| item.kind == ItemKind::Option && item.enabled)
    }
}
