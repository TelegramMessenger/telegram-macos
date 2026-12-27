use std::sync::{
    Arc,
    atomic::{AtomicUsize, Ordering::Relaxed},
};

pub const PAGE_WORK: usize = 1 << 31;
pub const MOST_HELD: usize = 512 << 20;
const STEP: usize = 1 << 22;

pub fn whole(value: f64, low: i64, high: i64) -> Option<i64> {
    let value = value.trunc();
    (value >= low as f64 && value <= high as f64).then_some(value as i64)
}

pub fn nearest(value: f64, low: i64, high: i64) -> i64 {
    if value.is_nan() || value <= low as f64 {
        low
    } else if value >= high as f64 {
        high
    } else {
        value as i64
    }
}

pub fn product(factors: &[usize], limit: usize) -> Option<usize> {
    let (first, others) = factors.split_first()?;
    others.iter().try_fold(*first, |n, &factor| n.checked_mul(factor).filter(|&x| x <= limit)).filter(|&x| x <= limit)
}

pub struct Budget<'a> {
    cancelled: &'a dyn Fn() -> bool,
    left: usize,
    next: usize,
    data: usize,
    stopped: bool,
    held: Arc<AtomicUsize>,
}

pub struct Hold {
    held: Arc<AtomicUsize>,
    count: usize,
}

impl Drop for Hold {
    fn drop(&mut self) {
        self.held.fetch_sub(self.count, Relaxed);
    }
}

impl<'a> Budget<'a> {
    pub fn new(work: usize, cancelled: &'a dyn Fn() -> bool) -> Self {
        Self { cancelled, left: work, next: work, data: MOST_HELD, stopped: false, held: Arc::default() }
    }

    pub fn left(&self) -> usize {
        self.left
    }
    pub fn data(&self) -> usize {
        self.data
    }
    pub fn stopped(&self) -> bool {
        self.stopped
    }

    pub fn charge(&mut self, amount: usize, times: usize) -> bool {
        self.spend(amount.saturating_mul(times))
    }

    pub fn spend(&mut self, amount: usize) -> bool {
        self.left = self.left.saturating_sub(amount);
        if self.left != 0 && self.left <= self.next {
            self.next = self.left.saturating_sub(STEP);
            if (self.cancelled)() {
                self.stopped = true;
                self.left = 0;
            }
        }
        self.left != 0
    }

    pub fn take(&mut self, count: usize) -> bool {
        if count > self.data {
            return false;
        }
        self.data -= count;
        self.spend(count)
    }

    pub fn hold(&self, count: usize) -> Option<Hold> {
        if count > MOST_HELD - self.held.load(Relaxed) {
            return None;
        }
        self.held.fetch_add(count, Relaxed);
        Some(Hold { held: self.held.clone(), count })
    }
}
