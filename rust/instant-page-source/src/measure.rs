use crate::blocks::{legacy_task, list_direction, rtl};
use crate::{Block, Paragraph};

pub struct Column {
    pub width: f64,
    pub inset: f64,
    pub scale: f64,
    pub pixel: f64,
    pub rtl: bool,
    pub compact: bool,
    pub expanded: bool,
}

impl Column {
    pub fn request(&self, block: &Block<'_>) -> Option<Vec<f64>> {
        let Self { width, inset, scale, pixel, .. } = *self;
        if ![width, inset, scale, pixel].into_iter().all(f64::is_finite) || scale <= 0.0 || pixel <= 0.0 {
            return None;
        }
        let available = width - inset * 2.0;
        let mut plan = vec![0.0, inset, available, 0.0, 0.0, 0.0, 0.0, 0.0];
        match block {
            Block::Text(style, _) => {
                plan[0] = match style {
                    Paragraph::Header | Paragraph::Title => 1.0,
                    Paragraph::Subheader | Paragraph::Subtitle => 2.0,
                    Paragraph::Kicker => 3.0,
                    Paragraph::Body => 4.0,
                    Paragraph::Thinking => return None,
                    Paragraph::Footer => 5.0,
                    Paragraph::Heading(level) => {
                        plan[3] = f64::from(*level);
                        6.0
                    }
                };
            }
            Block::Divider => {
                let line = (width / 2.0).floor();
                plan[..4].copy_from_slice(&[7.0, ((width - line) / 2.0).floor(), line, pixel]);
            }
            Block::Code { language, .. } => {
                let header = if language.trim().is_empty() { 0.0 } else { 22.0 };
                plan[..7].copy_from_slice(&[8.0, inset, available - 18.0, header, 9.0, 6.0, available]);
            }
            Block::PullQuote(..) => {
                let metric = |n: f64| (n * (15.0 / 17.0) * scale).floor() / scale;
                let pad = metric(30.0);
                let outer = available.max(1.0);
                plan[..7].copy_from_slice(&[
                    9.0,
                    inset + pad,
                    (outer - 2.0 * pad).max(1.0),
                    pad,
                    outer,
                    metric(12.0),
                    metric(3.0),
                ]);
            }
            Block::Quote { children, collapsed, .. } => {
                let trailing = if *collapsed { 26.0 } else { 16.0 };
                let right = children.iter().any(|b| match b {
                    Block::Text(Paragraph::Thinking, _) => false,
                    Block::Text(_, text) | Block::Code { text, .. } => text.plain().chars().any(rtl),
                    Block::List { .. } | Block::Quote { .. } => b.direction(0) == Some(true),
                    _ => false,
                });
                let x = inset + if right { trailing } else { 9.0 };
                let mode = if *collapsed && !self.expanded {
                    3.0
                } else if matches!(&children[..], [] | [Block::Text(Paragraph::Body, _)]) {
                    0.0
                } else {
                    -1.0
                };
                plan =
                    vec![10.0, x, (available - 9.0 - trailing).max(1.0), mode, f64::from(right), 6.0, 10.0, available];
            }
            Block::List { ordered, items } => {
                let right = self.rtl || list_direction(items, 0).unwrap_or(false);
                plan[0] = 11.0;
                plan[3] = f64::from(right);
                plan[4] = if self.compact { 4.0 } else { 18.0 };
                let explicit = items.iter().any(|i| !i.number.is_empty() && legacy_task(i.number).is_none());
                for (index, item) in items.iter().enumerate() {
                    let old = legacy_task(item.number);
                    let task = item.checked.or(old).map_or(-1.0, f64::from);
                    let label = if !ordered {
                        -2.0
                    } else if !explicit {
                        (index + 1) as f64
                    } else if item.number.is_empty() || old.is_some() {
                        -1.0
                    } else {
                        0.0
                    };
                    plan.extend([task, label]);
                }
            }
            _ => return None,
        }
        Some(plan)
    }
}

pub fn place(metrics: &[f64]) -> Option<Vec<f64>> {
    if !metrics.iter().all(|v| v.is_finite()) {
        return None;
    }
    let answer = match *metrics {
        [8.0, top, bottom, height, header] => {
            let above = (6.0 - top).max(0.0);
            let below = (6.0 - bottom).max(0.0);
            [above, below, header + above, header + above + height + below]
        }
        [9.0, measured, limit, pad, outer] => {
            let pill = (measured.max(1.0).min(limit) + 2.0 * pad).min(outer);
            [pill, (pill - 2.0 * pad).max(1.0), 0.0, 0.0]
        }
        [10.0, height, overhead, folded] => {
            let full = height + (6.0 - overhead).max(0.0);
            [if folded != 0.0 { full.max(24.0) } else { full }, 0.0, 0.0, 0.0]
        }
        [11.0, inset, available, widest, digit, right] => {
            let marker = widest.max(22.0);
            let bullet = marker - ((digit.ceil() + 1.0) / 2.0).floor() - 2.0;
            let column = marker + 8.0;
            [if right != 0.0 { inset } else { inset + column }, available - column, marker, bullet]
        }
        [12.0, width, inset, right, marker, bullet, task, number, origin, center, ink] => {
            let (left, w, h, mid) = if task >= 0.0 {
                (0.0, 18.0, 18.0, center)
            } else if number >= 0.0 {
                (marker - number, number, 20.0, center)
            } else {
                (bullet, 4.0, 4.0, ink)
            };
            let x = if right == 0.0 {
                inset + left
            } else if task >= 0.0 {
                width - inset - w
            } else if number >= 0.0 {
                width - inset - marker
            } else {
                width - inset - left - w
            };
            [x, if mid < 0.0 { origin } else { (mid - h / 2.0).floor() }, w, h]
        }
        [13.0, pad, top, bottom, height, caption, gap, last] => {
            let y = (pad - top).max(0.0);
            let region = y + height + (pad - bottom).max(0.0);
            let credit = y + height + gap;
            [y, region, credit, credit + caption + (pad - last).max(0.0)]
        }
        [14.0, width, inset, image] => {
            if image > width - 2.0 * inset { [0.0, width, inset, image + 2.0 * inset] } else { [inset, image, 0.0, image] }
        }
        [15.0, width, inset, scale, rtl, title_width, title_height, body] if scale > 0.0 => {
            let height = (title_height + 15.0).max(36.0);
            let x = if rtl == 0.0 { inset + 23.0 } else { width - inset - 23.0 - title_width };
            [x, ((height - title_height) * 0.5 * scale).floor() / scale, height, height + body]
        }
        [16.0, width, inset, bleed, count] if count >= 1.0 => {
            let available = width - 2.0 * inset + 2.0 * bleed;
            let columns = (available / 150.0).round().min(count).max(1.0);
            let side = ((available - 2.0 * (columns - 1.0)) / columns).floor();
            [inset - bleed, available, columns, side]
        }
        [17.0, width, inset, grid_width, grid_height, title, pixel, reserve] => {
            let visible = width + inset * 2.0;
            let caption = if title < 0.0 { 0.0 } else { title.ceil() + 6.0 };
            let height = grid_height + caption;
            [visible, caption, height, if grid_width - visible > pixel { height + reserve } else { height }]
        }
        _ => return None,
    };
    Some(answer.to_vec())
}
