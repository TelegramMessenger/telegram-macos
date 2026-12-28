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

fn clean_ascii_title(text: &[u8], output: &mut [u8]) -> usize {
    let prefix = &text[..text.len().min(output.len())];
    let printable = |b: &u8| (b' '..=b'~').contains(b);
    if prefix.iter().all(printable) {
        output[..prefix.len()].copy_from_slice(prefix);
        return prefix.len();
    }
    let mut count = 0;
    for &byte in text.iter().filter(|b| printable(b)).take(output.len()) {
        output[count] = byte;
        count += 1;
    }
    count
}

pub fn ascii_menu_title_wire(count: u64, mut input: &[u8], output: &mut [u8]) -> bool {
    let Ok(count) = usize::try_from(count) else {
        return false;
    };
    if !(1..=256).contains(&count) || output.len() != count * 258 {
        return false;
    }
    for record in output.chunks_exact_mut(258) {
        let Some((length, rest)) = input.split_first_chunk::<2>() else {
            return false;
        };
        let length = usize::from(u16::from_le_bytes(*length));
        if length > 4096 {
            return false;
        }
        let Some((title, rest)) = rest.split_at_checked(length) else {
            return false;
        };
        if !title.is_ascii() {
            return false;
        }
        input = rest;
        let (header, bytes) = record.split_first_chunk_mut::<2>().unwrap();
        let n = clean_ascii_title(title, bytes);
        *header = (n as u16).to_le_bytes();
    }
    input.is_empty()
}

fn clean_title(text: &str, category: &impl Fn(char) -> Category) -> String {
    const MAX_UNITS: usize = 256;
    if text.len() <= MAX_UNITS && text.bytes().all(|b| (b' '..=b'~').contains(&b)) {
        return text.to_owned();
    }
    if text.is_ascii() {
        let mut bytes = [0; MAX_UNITS];
        let count = clean_ascii_title(text.as_bytes(), &mut bytes);
        return String::from_utf8_lossy(&bytes[..count]).into_owned();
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
