use std::ops::Range;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy)]
pub enum Item {
    Image {
        x: f64,
        width: f64,
        height: f64,
    },
    Formula {
        x: f64,
        width: f64,
        height: f64,
        baseline: f64,
        ascent: f64,
        descent: f64,
    },
    Button {
        x: f64,
        width: f64,
        height: f64,
        baseline: f64,
        ascent: f64,
        descent: f64,
    },
    Emoji {
        x: f64,
        size: f64,
    },
    Spoiler {
        from: f64,
        to: f64,
        descent: f64,
        leading: f64,
    },
    Decoration {
        from: f64,
        to: f64,
        baseline: Option<f64>,
    },
}

pub struct Line<'a> {
    pub width: f64,
    pub blank: bool,
    pub rejected: bool,
    pub items: &'a [Item],
}

#[derive(Default)]
pub struct ScriptMetrics {
    pub extra_ascent: f64,
    pub extra_descent: f64,
    pub extra_spacing: f64,
}

pub struct Text {
    pub ascent: f64,
    pub descent: f64,
    pub spacing_factor: f64,
    pub scale: f64,
    pub width: f64,
    pub true_line_box: bool,
    pub fit_natural_width: bool,
    pub anchor_only: bool,
    pub script: ScriptMetrics,
}

pub struct Layout {
    pub lines: Vec<Rect>,
    pub items: Vec<Rect>,
    pub width: f64,
    pub height: f64,
    pub scroll: bool,
}

impl Text {
    pub fn layout(&self, lines: &[Line<'_>]) -> Layout {
        let pixel = |v: f64| (v * self.scale).floor() / self.scale;
        let h = (self.ascent + self.descent).floor();
        let spacing = (h * self.spacing_factor).floor();
        let gap = spacing - 4.;
        let slack = gap.max(0.);
        let boxed = self.true_line_box;
        let below = if boxed { (-self.descent).max(0.) } else { 0. };
        let inset = if boxed {
            (self.ascent - h).max(0.) + self.script.extra_ascent
        } else {
            0.
        };
        let mut y = inset;
        let mut extra: f64 = 0.;
        let mut tallest: f64 = 0.;
        let mut widest: f64 = 0.;
        let mut images = false;
        let mut frames = Vec::with_capacity(lines.len());
        let mut items = Vec::new();
        for line in lines {
            let previous = extra > 0.;
            extra = 0.;
            let origin = y;
            let mut pictured = false;
            let mut ascent = h;
            let mut descent = below;
            let mut applied = 0.;
            let mut attached = false;
            let start = items.len();
            for &item in line.items {
                let (x, top, width, height) = match item {
                    Item::Image { x, width, height } => {
                        pictured = true;
                        (
                            x,
                            y + if h == 0. {
                                0.
                            } else {
                                pixel((h - height) / 2.)
                            },
                            width,
                            height,
                        )
                    }
                    Item::Formula {
                        x,
                        width,
                        height,
                        baseline,
                        ascent: a,
                        descent: d,
                    }
                    | Item::Button {
                        x,
                        width,
                        height,
                        baseline,
                        ascent: a,
                        descent: d,
                    } => {
                        if boxed {
                            if matches!(item, Item::Formula { .. }) {
                                ascent = ascent.max(height - d);
                                descent = descent.max(d);
                            } else {
                                ascent = ascent.max(a - inset);
                                descent = descent.max(d - slack);
                            }
                        }
                        (x, y + h + baseline - a, width, height)
                    }
                    _ => {
                        items.push(Rect::default());
                        continue;
                    }
                };
                attached = true;
                tallest = tallest.max(height);
                let mut frame = Rect {
                    x,
                    y: top,
                    width,
                    height,
                };
                if !boxed {
                    let delta = y - gap - top - applied;
                    if self.ascent != 0. && delta > 0. {
                        y += delta;
                        applied += delta;
                        frame.y += delta;
                    }
                    if h != 0. {
                        extra = extra.max(frame.y + height - (y + h + gap));
                    }
                }
                items.push(frame);
            }
            let shift = (ascent - h).max(0.);
            if boxed {
                extra = (descent - slack).max(0.);
            }
            for (&item, frame) in line.items.iter().zip(&mut items[start..]) {
                match item {
                    Item::Emoji { x, size } => {
                        *frame = Rect {
                            x,
                            y: pixel(y + h + shift - h / 2. - size / 2.),
                            width: size,
                            height: size,
                        };
                    }
                    Item::Spoiler {
                        from,
                        to,
                        descent,
                        leading,
                    } => {
                        let x = from.min(to).floor();
                        *frame = Rect {
                            x,
                            y: y + shift,
                            width: from.max(to).ceil() - x,
                            height: h + if boxed {
                                (descent - leading).ceil() + 2.
                            } else {
                                0.
                            },
                        };
                    }
                    Item::Decoration { from, to, baseline } => {
                        let a = from.floor();
                        let b = to.ceil();
                        *frame = Rect {
                            x: a.min(b),
                            y: y + shift + baseline.unwrap_or(0.) * 0.6,
                            width: (b - a).abs(),
                            height: if baseline.is_some() {
                                pixel(h * 0.85)
                            } else {
                                h
                            },
                        };
                    }
                    _ if boxed => {
                        frame.y += shift;
                        if matches!(item, Item::Image { .. }) {
                            extra = extra.max(frame.y + frame.height - (y + ascent + slack));
                        }
                    }
                    _ => {}
                }
            }
            if !boxed && line.blank && attached {
                extra += 6_f64.max(spacing / 2.);
            }
            if line.rejected {
                y = origin;
                items.truncate(start);
                continue;
            }
            images |= pictured;
            if previous && extra > 0. {
                y += spacing;
            }
            let height = if !boxed && h == 0. { tallest } else { ascent };
            frames.push(Rect {
                x: 0.,
                y,
                width: line.width,
                height,
            });
            widest = widest.max(line.width);
            let advance = if boxed {
                ascent + spacing + self.script.extra_spacing
            } else {
                h + spacing
            };
            y += advance + extra;
        }
        let scroll = images && widest > self.width + 10.;
        let height = if self.anchor_only {
            0.
        } else {
            frames.last().map_or(0., |r| {
                r.y + r.height + extra + below + if boxed { self.script.extra_descent } else { 0. }
            })
        };
        Layout {
            lines: frames,
            items,
            width: if scroll || self.fit_natural_width {
                widest
            } else {
                self.width
            },
            height,
            scroll,
        }
    }
}

#[derive(Clone, Copy)]
pub struct Width {
    pub minimum: f64,
    pub preferred: f64,
}

pub fn column_widths(
    columns: &mut [f64],
    cells: &[(usize, Width)],
    spans: &[(Range<usize>, Width)],
    width: f64,
    border: f64,
) -> Option<f64> {
    columns.fill(1.);
    let mut preferred = vec![1_f64; columns.len()];
    for &(i, w) in cells {
        let c = columns.get_mut(i)?;
        *c = c.max(w.minimum);
        preferred[i] = preferred[i].max(w.preferred);
    }
    let content = width - border;
    let mut available = columns.iter().fold(content, |v, w| v - w);
    let mut total = preferred.iter().sum::<f64>();
    for (range, w) in spans {
        let low = columns.get_mut(range.clone())?;
        if low.is_empty() {
            return None;
        }
        let high = &mut preferred[range.clone()];
        let n = low.len() as f64;
        let grow_min = ((w.minimum - low.iter().sum::<f64>()).max(0.) / n).floor();
        let grow_max = ((w.preferred - high.iter().sum::<f64>()).max(0.) / n).round();
        for (a, b) in low.iter_mut().zip(high) {
            *a += grow_min;
            *b += grow_max;
            available -= grow_min;
            total += grow_max;
        }
    }
    if available == 0. {
        return Some(width);
    }
    let free = if available > 0. {
        available
    } else {
        columns.copy_from_slice(&preferred);
        content - total
    };
    if free <= 0. {
        return Some(total + border);
    }
    let mut left = free;
    for (c, max) in columns.iter_mut().zip(preferred) {
        let growth = (free * max / total).round().min(left);
        *c += growth;
        left -= growth;
    }
    Some(width)
}

pub enum Vertical {
    Top,
    Middle,
    Bottom,
}

pub struct CellText {
    pub y: f64,
    pub height: f64,
    pub alignment: Vertical,
    pub ascent: f64,
    pub descent: f64,
    pub spacing_factor: f64,
}

pub struct CellLayout {
    pub frame: Rect,
    pub text_width: f64,
    pub text_y: f64,
    pub line_height: f64,
    pub baseline_shift: f64,
}

pub fn cell_height(text: Option<f64>, images: &[f64]) -> Option<f64> {
    images
        .iter()
        .fold(text.map(|h| h.ceil() + 28.), |height, h| {
            let additional = h.ceil() + 28. - 10.;
            Some(height.map_or(additional, |y| y.max(additional)))
        })
}

pub fn align(
    frame: &super::Frame,
    total_width: f64,
    rtl: bool,
    text: Option<&CellText>,
) -> CellLayout {
    let mut result = CellLayout {
        frame: Rect {
            x: if rtl {
                total_width - frame.x - frame.width
            } else {
                frame.x
            },
            y: frame.y,
            width: frame.width,
            height: frame.height,
        },
        text_width: (frame.width - 24.).max(0.),
        text_y: 0.,
        line_height: 0.,
        baseline_shift: 0.,
    };
    if let Some(t) = text {
        result.text_y = t.y
            + match t.alignment {
                Vertical::Top => 14.,
                Vertical::Middle => (frame.height - t.height) / 2.,
                Vertical::Bottom => frame.height - t.height - 14.,
            };
        let h = (t.ascent + t.descent).floor();
        let advance = h + (h * t.spacing_factor).floor();
        if advance > 0. {
            result.line_height = advance;
            result.baseline_shift = h - ((advance - (t.ascent - t.descent)) / 2. + t.ascent);
        }
    }
    result
}
