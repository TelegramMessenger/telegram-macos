use std::ops::Range;

use telegram_chat_position::*;

use super::reference_geometry::ReferenceGeometry;
use super::rng::PositionFuzzRng;

#[derive(Debug)]
pub enum GeometryOp {
    Insert(Vec<RowSpec>, usize),
    RemoveKey(RowKey),
    RemoveRange(Range<usize>),
    SetHeight(RowKey, Px),
    SetFlags(RowKey, RowFlags),
    Rename(RowKey, RowKey),
    Move(RowKey, usize, HistoryOrder),
    ReplaceAll(Vec<RowSpec>),
    Rescale(PixelScale, PixelScale),
}

pub struct GeometryDifferential {
    pub geometry: RowGeometry,
    pub reference: ReferenceGeometry,
    pub rng: PositionFuzzRng,
    pub next_key: i64,
    pub scale: PixelScale,
    pub saved: Option<(RowGeometry, Px, usize, Option<RowHit>)>,
}

impl GeometryDifferential {
    const SPACING: i64 = 1 << 24;

    pub fn new(seed: u64) -> Self {
        let mut this = Self {
            geometry: RowGeometry::with_capacity((seed as usize % 3) * 200),
            reference: ReferenceGeometry::new(),
            rng: PositionFuzzRng::new(seed),
            next_key: 1,
            scale: PixelScale::TWO,
            saved: None,
        };
        let count = this.rng.usize_closed(0..=300);
        let run = this.make_run(count, None, None);
        let _ = this.apply(GeometryOp::Insert(run, 0));
        this
    }

    pub fn next_op(&mut self) -> GeometryOp {
        let count = self.reference.count();
        let roll = self.rng.unit();
        let shrinking = count > 1_200;
        if count == 0 || (roll < 0.30 && !shrinking) {
            let at = self.rng.usize_closed(0..=count);
            let length = if self.rng.chance(0.1) { self.rng.usize_closed(9..=64) } else { self.rng.usize_closed(1..=8) };
            let lower = if at > 0 { Some(self.reference.rows[at - 1].order) } else { None };
            let upper = if at < count { Some(self.reference.rows[at].order) } else { None };
            let mut run = self.make_run(length, lower, upper);
            if count > 0 && self.rng.chance(0.03) {
                let dst = self.rng.usize_range(0..run.len());
                let src = self.rng.usize_range(0..count);
                run[dst].key = self.reference.rows[src].key;
            }
            return GeometryOp::Insert(run, at);
        }
        if roll < 0.44 || (shrinking && roll < 0.6) {
            let k = if self.rng.chance(0.05) { RowKey(-1) } else { self.reference.rows[self.rng.usize_range(0..count)].key };
            return GeometryOp::RemoveKey(k);
        }
        if roll < 0.52 || (shrinking && roll < 0.8) {
            let start = self.rng.usize_range(0..count);
            let len = if self.rng.chance(0.1) { self.rng.usize_closed(1..=200) } else { self.rng.usize_closed(1..=12) };
            return GeometryOp::RemoveRange(start..(start + len).min(count + 2));
        }
        if roll < 0.70 {
            let k = self.reference.rows[self.rng.usize_range(0..count)].key;
            return GeometryOp::SetHeight(k, self.random_height());
        }
        if roll < 0.75 {
            let k = self.reference.rows[self.rng.usize_range(0..count)].key;
            return GeometryOp::SetFlags(k, self.random_flags());
        }
        if roll < 0.80 {
            let k = self.reference.rows[self.rng.usize_range(0..count)].key;
            let to = if self.rng.chance(0.3) { self.reference.rows[self.rng.usize_range(0..count)].key } else { self.mint_key() };
            return GeometryOp::Rename(k, to);
        }
        if roll < 0.95 {
            let from = self.rng.usize_range(0..count);
            let key = self.reference.rows[from].key;
            let remaining = count - 1;
            let to = if self.rng.chance(0.2) {
                if self.rng.chance(0.5) { 0 } else { remaining }
            } else {
                self.rng.usize_closed(0..=remaining)
            };
            let mut others: Vec<HistoryOrder> = self.reference.rows.iter().map(|r| r.order).collect();
            others.remove(from);
            let lo = if to > 0 { Some(others[to - 1]) } else { None };
            let hi = if to < others.len() { Some(others[to]) } else { None };
            return GeometryOp::Move(key, to, Self::order_between(lo, hi, 1, 1));
        }
        if roll < 0.985 {
            let mut rows = Vec::new();
            let all = self.reference.all_rows();
            let filtered: Vec<RowHit> = all.into_iter().filter(|_| self.rng.chance(0.3)).collect();
            let limit = self.rng.usize_closed(0..=400);
            for row in filtered.into_iter().take(limit) {
                if self.rng.chance(0.3) {
                    let c = self.rng.usize_closed(1..=3);
                    rows.extend(self.make_run(c, None, None));
                }
                let h = if self.rng.chance(0.2) { self.random_height() } else { row.height_px() };
                rows.push(RowSpec::new(row.key(), h, row.flags(), row.order(), false));
            }
            let tail = self.rng.usize_closed(0..=200);
            rows.extend(self.make_run(tail, None, None));
            let mut major: i64 = 0;
            for r in &mut rows {
                major += (self.rng.int_closed(0..=3) as i64) * Self::SPACING;
                r.order = HistoryOrder::new(major, 0);
            }
            return GeometryOp::ReplaceAll(rows);
        }
        let choices: Vec<i64> = [1, 2, 3].into_iter().filter(|&f| f != self.scale.factor()).collect();
        GeometryOp::Rescale(self.scale, PixelScale::new(self.rng.pick(&choices)))
    }

    pub fn apply(&mut self, op: GeometryOp) -> Option<String> {
        if self.rng.chance(0.05) {
            self.saved = Some((self.geometry.clone(), self.geometry.total_px(), self.geometry.count(), self.geometry.first()));
        }
        match op {
            GeometryOp::Insert(rows, at) => {
                let inserted = self.geometry.insert(&rows, at as isize);
                let expected = self.reference.insert(&rows, at);
                if inserted != expected {
                    return Some(format!("insert accepted {inserted}, expected {expected}"));
                }
            }
            GeometryOp::RemoveKey(key) => {
                if let Some(f) = Self::same(self.geometry.remove(key), self.reference.remove(key), "remove") {
                    return Some(f);
                }
            }
            GeometryOp::RemoveRange(range) => {
                self.geometry.remove_range((range.start as isize)..(range.end as isize));
                self.reference.remove_range(range);
            }
            GeometryOp::SetHeight(key, h) => {
                let _ = self.geometry.replace_height(key, h);
                self.reference.set_height(key, h);
            }
            GeometryOp::SetFlags(key, flags) => {
                self.geometry.set_flags(key, flags);
                self.reference.set_flags(key, flags);
            }
            GeometryOp::Rename(key, to) => {
                if self.geometry.rename(key, to) != self.reference.rename(key, to) {
                    return Some("rename mismatch".into());
                }
            }
            GeometryOp::Move(key, index, order) => {
                if let Some(hit) = self.geometry.remove(key) {
                    self.geometry.insert(&[RowSpec::new(hit.key(), hit.height_px(), hit.flags(), order, false)], index as isize);
                }
                self.reference.move_row(key, index);
                self.reference.set_order(key, order);
            }
            GeometryOp::ReplaceAll(rows) => {
                self.geometry.replace_all(&rows);
                self.reference.replace_all(&rows);
            }
            GeometryOp::Rescale(from, to) => {
                self.geometry.rescale(from, to);
                self.reference.rescale(from, to);
                self.scale = to;
            }
        }
        None
    }

    pub fn compare_cheaply(&mut self) -> Option<String> {
        if let Some((ref g, tot, cnt, first)) = self.saved {
            if g.total_px() != tot || g.count() != cnt || g.first() != first {
                return Some("CoW snapshot mutated".into());
            }
        }
        if self.geometry.count() != self.reference.count() || self.geometry.total_px() != self.reference.total_px() {
            return Some("count/total mismatch".into());
        }
        if let Some(f) = Self::same(self.geometry.first(), self.reference.first(), "first")
            .or_else(|| Self::same(self.geometry.last(), self.reference.last(), "last"))
        {
            return Some(f);
        }
        let count = self.reference.count();
        let total = self.reference.total_px();
        if count == 0 {
            return if self.geometry.row_at(0).is_some() { Some("row(at: 0) in empty geometry".into()) } else { None };
        }
        for _ in 0..32 {
            let idx = self.rng.usize_range(0..count);
            let expected = self.reference.row_at_index(idx).unwrap();
            let key = expected.key();
            if self.geometry.top_px(key) != Some(expected.top_px())
                || self.geometry.index(key) != Some(expected.index())
                || self.geometry.height_px(key) != Some(expected.height_px())
            {
                return Some(format!("key {} mismatch", key.0));
            }
            if let Some(f) = Self::same(self.geometry.hit(key), Some(expected), "hit") {
                return Some(f);
            }
        }
        for i in 0..32 {
            let y = match i % 4 {
                0 => self.rng.px(-2..=(total + 2)),
                1 => {
                    let idx = self.rng.usize_range(0..count);
                    self.reference.row_at_index(idx).unwrap().top_px()
                }
                2 => {
                    let idx = self.rng.usize_range(0..count);
                    self.reference.row_at_index(idx).unwrap().top_px() - 1
                }
                _ => if self.rng.chance(0.5) { total - 1 } else { total },
            };
            if let Some(f) = Self::same(self.geometry.row_at(y), self.reference.row_at(y), &format!("row(at: {y})")) {
                return Some(f);
            }
        }
        for _ in 0..4 {
            let i = self.rng.usize_range(0..count);
            let expected = self.reference.row_at_index(i).unwrap();
            let hit = self.geometry.hit(expected.key());
            if let Some(f) = Self::same(hit, Some(expected), "hit") {
                return Some(f);
            }
            if let Some(hit) = hit {
                let exp_next = self.reference.row_at_index(i + 1);
                let exp_prev = if i > 0 { self.reference.row_at_index(i - 1) } else { None };
                let by_key = RowHit::new(hit.key(), 0, 0, 0, RowFlags::EMPTY, HistoryOrder::default());
                for hit in [hit, by_key] {
                    if let Some(f) = Self::same(self.geometry.next(&hit), exp_next, "next")
                        .or_else(|| Self::same(self.geometry.previous(&hit), exp_prev, "prev"))
                    {
                        return Some(f);
                    }
                }
            }
        }
        for _ in 0..4 {
            let probe = match self.rng.usize_range(0..4) {
                0 => self.reference.rows[self.rng.usize_range(0..count)].order,
                1 => {
                    let b = self.reference.rows[self.rng.usize_range(0..count)].order;
                    HistoryOrder::new(b.major + self.rng.int_closed(-1..=1) as i64, b.minor)
                }
                2 => HistoryOrder::new(i64::MIN / 2, 0),
                _ => HistoryOrder::new(i64::MAX / 2, 0),
            };
            if let Some(f) = Self::same(self.geometry.lower_bound(probe), self.reference.lower_bound(probe), "lowerBound") {
                return Some(f);
            }
        }
        for _ in 0..4 {
            let y = self.rng.px(-5..=(total + 5));
            let limit = if self.rng.chance(0.5) { 64 } else { self.rng.usize_closed(1..=4) };
            if let Some(f) = Self::same(
                self.geometry.first_reading_anchor(y, limit),
                self.reference.first_reading_anchor(y, limit),
                "anchor",
            ) {
                return Some(f);
            }
        }
        let pin_limit = if self.rng.chance(0.5) { 64 } else { self.rng.usize_closed(1..=3) };
        Self::same(self.geometry.last_pin_target(pin_limit), self.reference.last_pin_target(pin_limit), "lastPinTarget")
    }

    pub fn compare_fully(&mut self) -> Option<String> {
        let expected = self.reference.all_rows();
        let mut actual = Vec::new();
        let mut cursor = self.geometry.first();
        while let Some(hit) = cursor {
            actual.push(hit);
            cursor = self.geometry.next(&hit);
        }
        if actual.len() != expected.len() {
            return Some(format!("walk visited {}, expected {}", actual.len(), expected.len()));
        }
        for (hit, row) in actual.iter().zip(expected.iter()) {
            if let Some(f) = Self::same(Some(*hit), Some(*row), &format!("walk[{}]", row.index())) {
                return Some(f);
            }
            if !self.geometry.contains(row.key()) {
                return Some(format!("contains({}) false", row.key().0));
            }
        }
        let mut cursor = self.geometry.last();
        for row in expected.iter().rev() {
            if let Some(f) = Self::same(cursor, Some(*row), &format!("reverse walk[{}]", row.index())) {
                return Some(f);
            }
            cursor = cursor.and_then(|h| self.geometry.previous(&h));
        }
        Self::same(cursor, None, "before first")
    }

    fn same(a: Option<RowHit>, b: Option<RowHit>, what: &str) -> Option<String> {
        if a == b { None } else { Some(format!("{what}: {a:?} != {b:?}")) }
    }

    fn mint_key(&mut self) -> RowKey {
        let k = RowKey(self.next_key);
        self.next_key += 1;
        k
    }

    fn random_height(&mut self) -> Px {
        if self.rng.chance(0.06) {
            0
        } else if self.rng.chance(0.05) {
            self.rng.px(600..=4_000)
        } else {
            self.rng.px(1..=600)
        }
    }

    fn random_flags(&mut self) -> RowFlags {
        match self.rng.usize_range(0..20) {
            0 | 1 => RowFlags::NOT_ANCHORABLE,
            2 => RowFlags::DATE_HEADER,
            3 => RowFlags::DATE_HEADER.union(RowFlags::NOT_ANCHORABLE),
            4 => RowFlags::UNREAD_DIVIDER,
            5 | 6 => RowFlags::SPONSORED,
            _ => RowFlags::EMPTY,
        }
    }

    fn make_run(&mut self, count: usize, lower: Option<HistoryOrder>, upper: Option<HistoryOrder>) -> Vec<RowSpec> {
        (0..count)
            .map(|i| {
                RowSpec::new(
                    self.mint_key(),
                    self.random_height(),
                    self.random_flags(),
                    Self::order_between(lower, upper, i + 1, count),
                    self.rng.chance(0.1),
                )
            })
            .collect()
    }

    fn order_between(lower: Option<HistoryOrder>, upper: Option<HistoryOrder>, slot: usize, count: usize) -> HistoryOrder {
        let span = ((count + 1) as i64) * Self::SPACING;
        let low = lower.map(|o| o.major).unwrap_or_else(|| upper.map(|o| o.major).unwrap_or(span) - span);
        let high = upper.map(|o| o.major).unwrap_or(low + span);
        HistoryOrder::new(low + (high - low) * (slot as i64) / ((count + 1) as i64), 0)
    }
}
