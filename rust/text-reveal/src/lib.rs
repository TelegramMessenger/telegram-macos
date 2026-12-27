#![forbid(unsafe_code)]

pub struct Character {
    pub width: f64,
    pub offset: f64,
}

pub enum Content<'a> {
    Characters(&'a [Character]),
    Unmeasured { length: u32, width: f64 },
}

pub struct Line<'a> {
    pub left: f64,
    pub bottom: f64,
    pub visual_right: f64,
    pub content: Content<'a>,
}

#[derive(Default, Debug)]
pub struct Reveal {
    pub count: usize,
    pub width: f64,
    pub height: f64,
}

fn on_grid(width: f64) -> bool {
    let units = width * 65536.0;
    units < (1_u64 << 53) as f64 && units.trunc() == units
}

struct Measured<'a> {
    line: &'a Line<'a>,
    width: f64,
    exact: bool,
}

impl<'a> Measured<'a> {
    fn new(line: &'a Line<'a>) -> Self {
        let mut exact = true;
        let width = match line.content {
            Content::Characters(chars) => {
                let mut sum = 0.0;
                for c in chars {
                    let w = c.width.max(0.0);
                    exact &= on_grid(w);
                    sum += w;
                }
                sum
            }
            Content::Unmeasured { width, .. } => width,
        };
        Self { line, width, exact }
    }
}

pub fn reveal(lines: &[Line<'_>], budgets: &[i64]) -> Vec<Reveal> {
    if budgets.is_empty() {
        return Vec::new();
    }
    let measured: Vec<_> = lines.iter().map(Measured::new).collect();
    budgets
        .iter()
        .map(|&budget| {
            let mut result = Reveal::default();
            let mut count_left = budget as f64;
            let mut size_left = count_left;
            for m in &measured {
                if count_left <= 0.0 && size_left <= 0.0 {
                    break;
                }
                if count_left > 0.0 {
                    let n = match m.line.content {
                        Content::Unmeasured { length, .. } if count_left < m.width => {
                            let fraction = count_left / m.width.max(0.001);
                            count_left = 0.0;
                            (f64::from(length) * fraction) as usize
                        }
                        Content::Unmeasured { length, .. } => {
                            count_left -= m.width;
                            length as usize
                        }
                        Content::Characters(chars)
                            if m.exact && count_left >= m.width && on_grid(count_left) =>
                        {
                            count_left -= m.width;
                            chars.len()
                        }
                        Content::Characters(chars) => {
                            let mut n = 0;
                            for c in chars {
                                let w = c.width.max(0.0);
                                if w > count_left {
                                    count_left = 0.0;
                                    break;
                                }
                                count_left -= w;
                                n += 1;
                            }
                            n
                        }
                    };
                    result.count = result.count.saturating_add(n);
                }
                if size_left > 0.0 {
                    result.height = result.height.max(m.line.bottom);
                    let right = if size_left >= m.width {
                        size_left -= m.width;
                        m.line.visual_right
                    } else {
                        let x = match m.line.content {
                            Content::Unmeasured { .. } => {
                                m.width * (size_left / m.width.max(0.001))
                            }
                            Content::Characters(chars) => {
                                let mut sum = 0.0;
                                chars
                                    .iter()
                                    .find(|c| {
                                        sum += c.width.max(0.0);
                                        sum > size_left
                                    })
                                    .map_or(0.0, |c| c.offset)
                            }
                        };
                        size_left = 0.0;
                        m.line.left + x
                    };
                    result.width = result.width.max(right);
                }
            }
            result
        })
        .collect()
}
