use crate::File;
use std::sync::{
    Arc,
    atomic::{AtomicUsize, Ordering::Relaxed},
};

pub const PAGE_WORK: usize = 1 << 31;
pub const MOST_HELD: usize = 512 << 20;
const STEP: usize = 1 << 22;
const ROOM: usize = 64 << 20;
const MOST_CHARGES: usize = 1 << 12;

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

#[derive(Clone, Copy, PartialEq)]
enum Charge {
    Data(usize),
    Work(usize),
}

#[derive(Default)]
pub struct Bill {
    charges: Vec<(Charge, usize)>,
    work: usize,
    data: usize,
    paused: usize,
    next: usize,
}

impl Bill {
    pub(crate) fn is_small(&self) -> bool {
        self.data <= ROOM / 64
    }

    fn add(&mut self, charge: Charge) {
        if self.paused != 0 || self.charges.len() > MOST_CHARGES {
            return;
        }
        match charge {
            Charge::Data(count) => self.data += count,
            Charge::Work(amount) => self.work = self.work.saturating_add(amount),
        }
        match self.charges.last_mut() {
            Some((last, times)) if *last == charge => *times += 1,
            _ => self.charges.push((charge, 1)),
        }
    }
}

pub struct Budget<'a> {
    cancelled: &'a dyn Fn() -> bool,
    left: usize,
    next: usize,
    data: usize,
    stopped: bool,
    held: Arc<AtomicUsize>,
    bill: Option<Bill>,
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
        Self { cancelled, left: work, next: work, data: MOST_HELD, stopped: false, held: Arc::default(), bill: None }
    }

    pub fn left(&self) -> usize {
        self.left
    }
    pub fn next(&self) -> usize {
        self.next
    }
    pub fn data(&self) -> usize {
        self.data
    }
    pub fn stopped(&self) -> bool {
        self.stopped
    }
    pub fn restore(&mut self, left: usize, next: usize, data: usize, stopped: bool) {
        self.left = left;
        self.next = next;
        self.data = data;
        self.stopped = stopped;
    }

    pub fn charge(&mut self, amount: usize, times: usize) -> bool {
        self.spend(amount.saturating_mul(times))
    }

    pub fn spend(&mut self, amount: usize) -> bool {
        self.left = self.left.saturating_sub(amount);
        if self.left != 0 && self.left <= self.next {
            self.reach(amount);
        }
        self.left != 0
    }

    #[cold]
    fn reach(&mut self, amount: usize) {
        let next = if let Some(bill) = &mut self.bill {
            bill.add(Charge::Work(amount));
            &mut bill.next
        } else {
            &mut self.next
        };
        if self.left <= *next {
            *next = self.left.saturating_sub(STEP);
            if (self.cancelled)() {
                self.stopped = true;
                self.left = 0;
            }
        }
    }

    pub fn take(&mut self, count: usize) -> bool {
        if count > self.data {
            return false;
        }
        self.data -= count;
        if let Some(bill) = &mut self.bill {
            bill.add(Charge::Data(count));
        }
        self.spend(count)
    }

    pub(crate) fn record<T>(file: &mut File<'a>, work: impl FnOnce(&mut File<'a>) -> T) -> (T, Option<Bill>) {
        let next = std::mem::replace(&mut file.budget.next, usize::MAX);
        file.budget.bill = Some(Bill { next, ..Bill::default() });
        let result = work(file);
        let budget = &mut file.budget;
        (result, budget.void().filter(|bill| budget.left != 0 && bill.charges.len() <= MOST_CHARGES))
    }

    pub(crate) fn pause(&mut self) {
        if let Some(bill) = &mut self.bill {
            bill.paused += 1;
        }
    }

    pub(crate) fn resume(&mut self) {
        if let Some(bill) = &mut self.bill {
            bill.paused -= 1;
        }
    }

    pub(crate) fn void(&mut self) -> Option<Bill> {
        let bill = self.bill.take()?;
        self.next = bill.next;
        Some(bill)
    }

    pub(crate) fn repeat(&mut self, bill: &Bill) -> bool {
        if bill.work >= self.left || bill.data > self.data || self.held.load(Relaxed) > MOST_HELD - ROOM {
            return false;
        }
        for &(charge, times) in &bill.charges {
            for _ in 0..times {
                match charge {
                    Charge::Data(count) => self.data -= count,
                    Charge::Work(amount) => {
                        if !self.spend(amount) {
                            return true;
                        }
                    }
                }
            }
        }
        true
    }

    pub fn hold(&self, count: usize) -> Option<Hold> {
        if count > MOST_HELD - self.held.load(Relaxed) {
            return None;
        }
        self.held.fetch_add(count, Relaxed);
        Some(Hold { held: self.held.clone(), count })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::Cell;

    #[test]
    fn a_repeated_bill_leaves_the_same_work_data_and_questions() {
        let polls = Cell::new(0);
        let count = || {
            polls.set(polls.get() + 1);
            false
        };
        let mut file = File::open(b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>").expect("file");
        file.budget = Budget::new(1 << 25, &count);
        let job = |file: &mut File<'_>| {
            file.budget.take(9000);
            for _ in 0..700 {
                file.budget.spend(12_345);
            }
            file.budget.spend(7);
        };
        job(&mut file);
        let first = (file.budget.left(), file.budget.data(), polls.get());
        file.budget = Budget::new(1 << 25, &count);
        let ((), bill) = Budget::record(&mut file, |file| {
            file.budget.pause();
            file.budget.pause();
            file.budget.spend(0);
            file.budget.resume();
            file.budget.take(0);
            file.budget.resume();
            job(file);
        });
        let bill = bill.expect("bill");
        assert_eq!((file.budget.left(), file.budget.data(), polls.get()), (first.0, first.1, 2 * first.2));
        assert_eq!((bill.charges.len(), bill.work, bill.data), (4, 700 * 12_345 + 9007, 9000));
        polls.set(0);
        file.budget = Budget::new(1 << 25, &count);
        assert!(file.budget.repeat(&bill));
        assert_eq!((file.budget.left(), file.budget.data(), polls.get()), first);
        file.budget = Budget::new(bill.work, &count);
        assert!(!file.budget.repeat(&bill));
        assert_eq!((file.budget.left(), file.budget.data()), (bill.work, MOST_HELD));
        file.budget = Budget::new(1 << 25, &count);
        let hold = file.budget.hold(MOST_HELD - ROOM + 1);
        assert!(!file.budget.repeat(&bill));
        drop(hold);
        assert!(file.budget.repeat(&bill));
    }

    #[test]
    fn long_exhausted_and_voided_bills_are_not_kept() {
        let mut file = File::open(b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>").expect("file");
        let mut bill = |most: usize| {
            file.budget = Budget::new(1 << 25, &|| false);
            Budget::record(&mut file, |file| (0..most).for_each(|i| _ = file.budget.spend(1 + i % 2))).1.is_some()
        };
        assert!(bill(MOST_CHARGES));
        assert!(!bill(MOST_CHARGES + 1));
        assert!(Budget::record(&mut file, |file| file.budget.spend(1 << 26)).1.is_none());
        file.budget = Budget::new(1 << 25, &|| false);
        assert!(Budget::record(&mut file, |file| file.clear_cache()).1.is_none());
    }
}
