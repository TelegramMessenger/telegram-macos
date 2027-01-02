use crate::{codestream::Area, threads::each};

const BAND: usize = 128;
const STEEP: [f32; 4] = [0.443_506_85, 0.882_911_1, -0.052_980_12, -1.586_134_3];
pub(crate) const LOW: f64 = 1.230_174_104_914_001;

pub(crate) trait Wave: Copy + Default + Send + Sync {
    const STEPS: usize;
    fn value(size: u32, negative: bool, step: f32) -> Self;
    fn lift(step: usize, value: Self, before: Self, after: Self) -> Self;
    fn half(self) -> Self;
    fn whole(self, offset: i32, most: i32, extra: u32) -> u16;
    fn mix(values: [Self; 3]) -> [Self; 3];
}

impl Wave for i32 {
    const STEPS: usize = 2;
    #[inline(always)]
    fn value(size: u32, negative: bool, _: f32) -> Self {
        let value = (size >> 1) as i32;
        if negative { -value } else { value }
    }
    #[inline(always)]
    fn lift(step: usize, value: Self, before: Self, after: Self) -> Self {
        let sum = before.wrapping_add(after);
        if step == 0 { value.wrapping_sub(sum.wrapping_add(2) >> 2) } else { value.wrapping_add(sum >> 1) }
    }
    #[inline(always)]
    fn half(self) -> Self {
        self / 2
    }
    #[inline(always)]
    fn whole(self, offset: i32, most: i32, extra: u32) -> u16 {
        (self.saturating_add(offset).clamp(0, most) >> extra) as u16
    }
    #[inline(always)]
    fn mix([y, u, v]: [Self; 3]) -> [Self; 3] {
        let green = y.wrapping_sub(u.wrapping_add(v) >> 2);
        [v.wrapping_add(green), green, u.wrapping_add(green)]
    }
}

impl Wave for f32 {
    const STEPS: usize = 4;
    #[inline(always)]
    fn value(size: u32, negative: bool, step: f32) -> Self {
        let value = size as f32 * step;
        if negative { -value } else { value }
    }
    #[inline(always)]
    fn lift(step: usize, value: Self, before: Self, after: Self) -> Self {
        value - STEEP[step & 3] * (before + after)
    }
    #[inline(always)]
    fn half(self) -> Self {
        self * 0.5
    }
    #[inline(always)]
    fn whole(self, offset: i32, most: i32, extra: u32) -> u16 {
        ((self + offset as f32 + 0.5).clamp(0., most as f32) as u32 >> extra) as u16
    }
    #[inline(always)]
    fn mix([y, u, v]: [Self; 3]) -> [Self; 3] {
        [y + 1.402 * v, y - 0.344_136 * u - 0.714_136 * v, y + 1.772 * u]
    }
}

fn sweep_step<T: Wave, const STEP: usize>(target: &mut [T], other: &[T], after: bool) {
    let Some(&last) = other.last() else { return };
    let (first, target) = if after { (&mut [][..], target) } else { target.split_at_mut(1) };
    for value in first {
        *value = T::lift(STEP, *value, other[0], other[0]);
    }
    let whole = target.len().min(other.len() - 1);
    let (inner, edge) = target.split_at_mut(whole);
    for ((value, &a), &b) in inner.iter_mut().zip(other).zip(&other[1..]) {
        *value = T::lift(STEP, *value, a, b);
    }
    for value in edge {
        *value = T::lift(STEP, *value, last, last);
    }
}

fn sweep<T: Wave>(step: usize, target: &mut [T], other: &[T], after: bool) {
    match step {
        0 => sweep_step::<T, 0>(target, other, after),
        1 => sweep_step::<T, 1>(target, other, after),
        2 => sweep_step::<T, 2>(target, other, after),
        _ => sweep_step::<T, 3>(target, other, after),
    }
}

fn sweep_rows_step<T: Wave, const STEP: usize>(target: &mut [T], other: &[T], width: usize, after: bool) {
    let count = other.len() / width;
    let row = |index: usize| &other[index.min(count - 1) * width..][..width];
    for (index, target) in target.chunks_exact_mut(width).enumerate() {
        let (a, b) = if after { (index, index + 1) } else { (index.saturating_sub(1), index) };
        let (a, b) = if index == 0 && !after { (0, 0) } else { (a, if b < count { b } else { a }) };
        for ((value, &a), &b) in target.iter_mut().zip(row(a)).zip(row(b)) {
            *value = T::lift(STEP, *value, a, b);
        }
    }
}

fn sweep_rows<T: Wave>(step: usize, target: &mut [T], other: &[T], width: usize, after: bool) {
    match step {
        0 => sweep_rows_step::<T, 0>(target, other, width, after),
        1 => sweep_rows_step::<T, 1>(target, other, width, after),
        2 => sweep_rows_step::<T, 2>(target, other, width, after),
        _ => sweep_rows_step::<T, 3>(target, other, width, after),
    }
}

fn line<T: Wave>(low: &mut [T], high: &mut [T], odd: bool, output: &mut [T]) {
    if output.len() == 1 {
        output[0] = if odd { high[0].half() } else { low[0] };
        return;
    }
    for step in 0..T::STEPS {
        if step % 2 == 0 {
            sweep(step, low, high, odd);
        } else {
            sweep(step, high, low, !odd);
        }
    }
    let (first, second) = if odd { (&*high, &*low) } else { (&*low, &*high) };
    let (pairs, rest) = output.as_chunks_mut::<2>();
    for ((pair, &a), &b) in pairs.iter_mut().zip(first).zip(second) {
        *pair = [a, b];
    }
    if let [last] = rest {
        *last = first[first.len() - 1];
    }
}

pub(crate) struct Bands<'a, T> {
    pub area: Area,
    pub low: &'a [T],
    pub others: [&'a [T]; 3],
}

impl<T: Wave> Bands<'_, T> {
    pub fn join(&self, threads: usize) -> Vec<T> {
        let mut output = vec![T::default(); self.area.count()];
        if !output.is_empty() {
            let width = self.area.width();
            each(
                output.chunks_mut(BAND * width).enumerate(),
                threads,
                || {},
                |(band, output)| self.rows(self.area.top as usize + band * BAND, output),
            );
        }
        output
    }

    fn rows(&self, first: usize, output: &mut [T]) {
        let width = self.area.width();
        let (top, bottom) = (self.area.top as usize, self.area.bottom as usize);
        let odd = self.area.left % 2 == 1;
        let wide = if odd { width / 2 } else { width.div_ceil(2) };
        let last = first + output.len() / width;
        let start = first.saturating_sub(T::STEPS).max(top);
        let end = (last + T::STEPS).min(bottom);
        let mut scratch = vec![T::default(); width];
        let mut half = |rows: std::ops::Range<usize>, low: &[T], high: &[T], skipped: usize| {
            let mut lines = vec![T::default(); rows.len() * width];
            for (row, output) in rows.zip(lines.chunks_exact_mut(width)) {
                let row = row - skipped;
                let (left, right) = scratch.split_at_mut(wide);
                left.copy_from_slice(&low[row * wide..][..wide]);
                right.copy_from_slice(&high[row * (width - wide)..][..width - wide]);
                line(left, right, odd, output);
            }
            lines
        };
        let mut low = half(start.div_ceil(2)..end.div_ceil(2), self.low, self.others[0], top.div_ceil(2));
        let mut high = half(start / 2..end / 2, self.others[1], self.others[2], top / 2);
        if bottom - top == 1 {
            if top % 2 == 1 {
                high.iter_mut().for_each(|value| *value = value.half());
            }
        } else {
            for step in 0..T::STEPS {
                if step % 2 == 0 {
                    sweep_rows(step, &mut low, &high, width, start % 2 == 1);
                } else {
                    sweep_rows(step, &mut high, &low, width, start % 2 == 0);
                }
            }
        }
        for (row, output) in (first..last).zip(output.chunks_exact_mut(width)) {
            let (lines, start) = if row % 2 == 0 { (&low, start.div_ceil(2)) } else { (&high, start / 2) };
            output.copy_from_slice(&lines[(row / 2 - start) * width..][..width]);
        }
    }
}
