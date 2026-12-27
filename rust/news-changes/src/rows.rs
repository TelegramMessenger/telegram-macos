use std::ops::Range;

pub struct Edit<'a> {
    pub deleted: &'a [usize],
    pub inserted: &'a [(usize, f64)],
    pub updated: &'a [(usize, f64)],
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Source {
    Previous(usize),
    Inserted(usize),
    Updated(usize),
}

#[derive(Debug, PartialEq)]
pub struct Layout {
    pub sources: Vec<Source>,
    pub offsets: Vec<f64>,
    pub total_height: f64,
    pub placement_changed: bool,
    pub changes_heights: bool,
    pub touches: bool,
    pub visible: Range<usize>,
}

impl Edit<'_> {
    fn order(&self, count: usize) -> Vec<Source> {
        let mut deleted = self.deleted.to_vec();
        deleted.sort_unstable();
        let mut deletions = deleted.into_iter().peekable();
        let mut previous = 0..count;
        let mut kept = previous.by_ref().filter_map(|i| {
            if deletions.next_if(|&index| index <= i).is_some() {
                None
            } else {
                Some(Source::Previous(i))
            }
        });
        let mut inserts: Vec<_> = (0..self.inserted.len()).collect();
        inserts.sort_by_key(|&i| self.inserted[i].0);
        let mut order = Vec::with_capacity(count + inserts.len());
        let mut displaced = Vec::new();
        let mut split = inserts.len();
        while split > 0 && self.inserted[inserts[split - 1]].0 >= count + split - 1 {
            split -= 1;
        }
        for &i in &inserts[..split] {
            let at = self.inserted[i].0;
            while order.len() < at {
                let Some(row) = displaced.pop().or_else(|| kept.next()) else {
                    break;
                };
                order.push(row);
            }
            if let Some(slot) = order.get_mut(at) {
                displaced.push(std::mem::replace(slot, Source::Inserted(i)));
            } else {
                order.push(Source::Inserted(i));
            }
        }
        order.extend(displaced.into_iter().rev());
        if self.deleted.len() > count / 4 {
            order.extend(kept);
        } else {
            let mut start = previous.start;
            for at in deletions {
                if at >= count || start >= count {
                    break;
                }
                order.extend((start..at).map(Source::Previous));
                start = start.max(at) + 1;
            }
            order.extend((start..count).map(Source::Previous));
        }
        order.extend(inserts[split..].iter().copied().map(Source::Inserted));
        for (i, &(at, _)) in self.updated.iter().enumerate() {
            if let Some(slot) = order.get_mut(at) {
                *slot = Source::Updated(i);
            }
        }
        order
    }

    pub fn apply(
        &self,
        heights: &[f64],
        offsets: &[f64],
        total_height: f64,
        shown: Option<Range<usize>>,
        viewport: Range<f64>,
    ) -> Layout {
        let last = shown.map_or(0, |range| range.end);
        let mut touches =
            self.deleted.iter().any(|&i| i < last) || self.inserted.iter().any(|&(i, _)| i < last);
        let mut changes_heights = !self.deleted.is_empty() || !self.inserted.is_empty();
        for &(i, height) in self.updated {
            if let Some(old) = heights.get(i) {
                if (old - height).abs() > 0.5 {
                    touches |= i < last;
                    changes_heights = true;
                }
            } else {
                changes_heights = true;
            }
        }

        let sources = self.order(heights.len());
        let height = |i: usize| match sources[i] {
            Source::Previous(index) => heights[index],
            Source::Inserted(index) => self.inserted[index].1,
            Source::Updated(index) => self.updated[index].1,
        };
        let mut y = 0.0;
        let mut placed = Vec::with_capacity(sources.len());
        let mut placement_changed = offsets.len() != sources.len();
        for i in 0..sources.len() {
            placement_changed |= offsets.get(i) != Some(&y);
            placed.push(y);
            y += height(i);
        }
        let mut start = 0;
        let mut end = placed.len();
        while start < end {
            let mid = start + (end - start) / 2;
            if placed[mid] + height(mid) <= viewport.start {
                start = mid + 1;
            } else {
                end = mid;
            }
        }
        while end < placed.len() && placed[end] < viewport.end {
            end += 1;
        }
        Layout {
            sources,
            offsets: placed,
            total_height: y,
            placement_changed: placement_changed || total_height != y,
            changes_heights,
            touches,
            visible: start..end,
        }
    }
}
