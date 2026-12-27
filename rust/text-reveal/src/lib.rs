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
    let Some((&first, &last)) = budgets.first().zip(budgets.last()) else {
        return Vec::new();
    };
    let backwards = first > last && budgets.is_sorted_by(|a, b| a >= b);
    let ordered = (backwards || budgets.is_sorted()) && on_grid(first.max(last) as f64);
    let mut lines = lines.iter().map(Measured::new).peekable();
    let mut suffix = Vec::new();
    let mut complete = Reveal::default();
    let mut consumed = 0.0;
    let mut frames: Vec<_> = (0..budgets.len())
        .map(|i| {
            let budget = budgets[if backwards { budgets.len() - 1 - i } else { i }];
            let mut count_left = budget as f64 - consumed;
            while count_left > 0.0 {
                let Some(m) = lines.peek() else { break };
                if !ordered || !m.exact || m.width < 0.0 || !on_grid(m.width) {
                    suffix.extend(lines.by_ref());
                    break;
                }
                if m.width > count_left {
                    break;
                }
                let n = match m.line.content {
                    Content::Characters(chars) => chars.len(),
                    Content::Unmeasured { length, .. } => length as usize,
                };
                complete.count = complete.count.saturating_add(n);
                complete.width = complete.width.max(m.line.visual_right);
                complete.height = complete.height.max(m.line.bottom);
                count_left -= m.width;
                consumed += m.width;
                lines.next();
            }
            let mut result = Reveal { ..complete };
            if count_left <= 0.0 {
                return result;
            }
            let mut size_left = count_left;
            let measured = lines.peek().map_or(suffix.as_slice(), std::slice::from_ref);
            for m in measured {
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
        .collect();
    if backwards {
        frames.reverse();
    }
    frames
}
