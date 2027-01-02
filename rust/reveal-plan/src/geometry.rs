use super::{Item, Kind, Rect};
use telegram_text_reveal::{Content, Line, Reveal, reveal};

impl Rect {
    pub(super) fn valid(self) -> bool {
        self.width >= 0.0 && self.height >= 0.0 && self.right().is_finite() && self.bottom().is_finite()
    }

    pub(super) fn right(self) -> f64 {
        self.x + self.width
    }
    pub(super) fn bottom(self) -> f64 {
        self.y + self.height
    }

    pub(super) fn union(self, other: Self) -> Self {
        let x = self.x.min(other.x);
        let y = self.y.min(other.y);
        Self { x, y, width: self.right().max(other.right()) - x, height: self.bottom().max(other.bottom()) - y }
    }
}

#[derive(Clone, Copy, PartialEq)]
pub(super) enum State {
    Hidden,
    Full,
    Partial(usize),
}

impl Item<'_> {
    pub(super) fn at(&self, cursor: usize, total: usize, prepared: Option<&Reveal>) -> (State, Option<Rect>) {
        use State::{Full, Hidden, Partial};
        let full = (Full, Some(self.frame));
        let hidden = (Hidden, None);
        if cursor == i64::MAX as usize {
            return full;
        }
        match &self.kind {
            Kind::Thinking => {
                if cursor >= self.start {
                    full
                } else {
                    hidden
                }
            }
            Kind::Other => {
                if cursor >= self.end {
                    full
                } else {
                    hidden
                }
            }
            Kind::Code => {
                if cursor >= self.end {
                    full
                } else if cursor >= self.start {
                    (Partial(0), Some(self.frame))
                } else {
                    hidden
                }
            }
            Kind::Text(lines) => {
                if cursor >= self.end {
                    return (Full, (cursor > self.start).then_some(self.frame));
                }
                if cursor <= self.start {
                    return hidden;
                }
                let partial =
                    |r: &Reveal| (Partial(r.count), Some(Rect { width: r.width, height: r.height, ..self.frame }));
                prepared.map_or_else(|| partial(&reveal(lines, &[(cursor - self.start) as i64])[0]), partial)
            }
            Kind::Table { title_height, rows } => {
                if cursor <= self.start {
                    return hidden;
                }
                if cursor >= self.end {
                    return full;
                }
                let mut height = *title_height;
                for row in rows.iter().take_while(|r| r.start <= cursor) {
                    height = height.max(title_height + row.bottom);
                }
                (Partial(0), Some(Rect { height, ..self.frame }))
            }
            Kind::Details { title_height, body } => {
                let state = if cursor >= total { Full } else { Partial(0) };
                if cursor <= self.start {
                    return (state, None);
                }
                let mut bounds = Rect { height: *title_height, ..self.frame };
                if let Some(inner) = body.iter().filter_map(|i| i.at(cursor, total, None).1).reduce(Rect::union)
                    && inner.width > 0.0
                    && inner.height > 0.0
                {
                    bounds = bounds.union(Rect { x: inner.x + bounds.x, y: inner.y + bounds.bottom(), ..inner });
                }
                (state, Some(bounds))
            }
        }
    }
}

pub(super) fn valid_line(line: &Line<'_>) -> bool {
    line.left.is_finite()
        && line.bottom.is_finite()
        && line.visual_right.is_finite()
        && match line.content {
            Content::Characters(chars) => chars.iter().all(|c| c.width.is_finite() && c.offset.is_finite()),
            Content::Unmeasured { width, .. } => width.is_finite() && width >= 0.0,
        }
}

pub(super) fn valid(items: &[Item<'_>]) -> bool {
    if !items.windows(2).all(|pair| pair[0].end == pair[1].start) {
        return false;
    }
    items.iter().all(|i| {
        let f = i.frame;
        i.start <= i.end
            && i.end <= i64::MAX as usize
            && f.valid()
            && match &i.kind {
                Kind::Text(lines) => lines.iter().all(valid_line),
                Kind::Details { title_height, body } => {
                    title_height.is_finite()
                        && body.first().is_none_or(|b| b.start >= i.start)
                        && body.last().is_none_or(|b| b.end <= i.end)
                        && valid(body)
                }
                Kind::Table { title_height, rows } => {
                    title_height.is_finite()
                        && rows.iter().all(|r| r.bottom.is_finite() && (i.start..=i.end).contains(&r.start))
                        && rows.is_sorted_by_key(|r| r.start)
                }
                _ => true,
            }
    })
}
