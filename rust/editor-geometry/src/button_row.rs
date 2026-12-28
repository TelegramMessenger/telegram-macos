#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Alignment {
    Justify,
    Left,
    Center,
    Right,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Frame {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Style {
    pub is_link: bool,
    pub badge_reserve: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Fit<A> {
    pub attachment: A,
    pub width: f64,
    pub truncated: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Packed<A> {
    pub attachments: Vec<A>,
    pub frames: Vec<Frame>,
    pub total_height: f64,
}

#[derive(Clone, Copy, Debug)]
pub struct ButtonRow {
    pub height: f64,
    pub spacing: f64,
    pub limit: usize,
    pub padding: f64,
    pub minimum_padding: f64,
}

fn larger(first: f64, second: f64) -> f64 {
    if second >= first { second } else { first }
}

fn smaller(first: f64, second: f64) -> f64 {
    if second < first { second } else { first }
}

impl ButtonRow {
    pub fn pack<A>(
        &self,
        count: usize,
        alignment: Alignment,
        width: f64,
        is_rtl: bool,
        mut style: impl FnMut(usize) -> Style,
        mut measure: impl FnMut(usize, f64, f64) -> Fit<A>,
    ) -> Packed<A> {
        let mut packed = Packed { attachments: Vec::new(), frames: Vec::new(), total_height: 0.0 };
        if count == 0 || width.is_nan() || width <= 0.0 {
            return packed;
        }
        let limit = self.limit.max(1);
        packed.attachments.reserve(count);
        packed.frames.reserve(count);
        let mut y = 0.0;
        let mut measure_button = |index: usize, available: f64, attachments: &mut Vec<A>| {
            let style = style(index);
            let mut fit = |inset: f64| {
                let extra = 2.0 * larger(0.0, style.badge_reserve - inset);
                let result = measure(index, larger(0.0, available - extra), inset);
                Fit { width: smaller(available, result.width + extra), ..result }
            };
            let inset = if style.is_link { 0.0 } else { self.padding };
            let mut result = fit(inset);
            if result.truncated && self.minimum_padding < inset {
                result = fit(self.minimum_padding);
            }
            attachments.push(result.attachment);
            result.width
        };

        if alignment == Alignment::Justify {
            for start in (0..count).step_by(limit) {
                let length = (count - start).min(limit);
                let gaps = (length - 1) as f64;
                let gap = if gaps == 0.0 { 0.0 } else { smaller(self.spacing, width / gaps) };
                let cell = larger(0.0, (width - gap * gaps) / length as f64);
                for offset in 0..length {
                    measure_button(start + offset, cell, &mut packed.attachments);
                    let column = if is_rtl { length - 1 - offset } else { offset };
                    packed.frames.push(Frame { x: column as f64 * (cell + gap), y, width: cell, height: self.height });
                }
                y += self.height + self.spacing;
            }
        } else {
            let place_as_measured = alignment == Alignment::Left && !is_rtl;
            let finish_row = |frames: &mut [Frame], widths: f64, y: &mut f64| {
                *y += self.height + self.spacing;
                if place_as_measured {
                    return;
                }
                let row_width = widths + (frames.len() as f64 - 1.0) * self.spacing;
                let slack = larger(0.0, width - row_width);
                let mut x = match alignment {
                    Alignment::Left if is_rtl => slack,
                    Alignment::Right if !is_rtl => slack,
                    Alignment::Center => slack / 2.0,
                    _ => 0.0,
                };
                let length = frames.len();
                for offset in 0..length {
                    let frame = &mut frames[if is_rtl { length - 1 - offset } else { offset }];
                    frame.x = x;
                    x += frame.width + self.spacing;
                }
            };
            let mut start = 0;
            let mut used = 0.0;
            let mut advance = 0.0;
            for index in 0..count {
                let cell = measure_button(index, width, &mut packed.attachments);
                if start < index && (index - start >= limit || used + self.spacing + cell > width) {
                    finish_row(&mut packed.frames[start..], advance, &mut y);
                    advance = 0.0;
                    start = index;
                }
                used = if start == index { cell } else { used + self.spacing + cell };
                packed.frames.push(Frame { x: advance, y, width: cell, height: self.height });
                advance += if place_as_measured { cell + self.spacing } else { cell };
            }
            finish_row(&mut packed.frames[start..], advance, &mut y);
        }
        packed.total_height = larger(0.0, y - self.spacing);
        packed
    }
}

pub fn nearest_index(x: f64, y: f64, frames: &[Frame]) -> Option<usize> {
    let mut best = (!frames.is_empty()).then_some(0);
    let mut best_distance = f64::MAX;
    for (index, frame) in frames.iter().enumerate() {
        let outside = |near: f64, size: f64| {
            let most = larger(-near, 0.0);
            larger(most, near - size)
        };
        let y = y - frame.y;
        let dy = outside(y, frame.height);
        if dy * dy > best_distance {
            continue;
        }
        let x = x - frame.x;
        if x >= 0.0 && x < frame.width && y >= 0.0 && y < frame.height {
            return Some(index);
        }
        let dx = outside(x, frame.width);
        let distance = dx * dx + dy * dy;
        if distance < best_distance {
            (best, best_distance) = (Some(index), distance);
        }
    }
    best
}
