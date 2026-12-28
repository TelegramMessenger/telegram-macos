use std::cell::Cell;
use std::rc::Rc;

pub const PIXELS_PER_WORK: usize = 16;
const WORK_OF_A_POINT: usize = 16;
const SHARE_OF_EFFECTS: usize = 3;
const PLAIN_BYTES: usize = 1 << 27;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Limits {
    pub work: usize,
    pub bytes: usize,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Stats {
    pub work: usize,
    pub aside: usize,
    pub effects: usize,
    pub has_room_aside: bool,
    pub has_effects: bool,
}

impl Limits {
    pub const PICTURE: Self = Self { work: 1 << 24, bytes: 1 << 28 };
}

pub struct Hold {
    room: Rc<Cell<usize>>,
    bytes: usize,
}

impl Hold {
    fn new(room: &Rc<Cell<usize>>, bytes: usize) -> Option<Self> {
        room.set(room.get().checked_sub(bytes)?);
        Some(Self { room: Rc::clone(room), bytes })
    }

    pub fn share_a_room(first: &Option<Self>, second: &Option<Self>) -> bool {
        matches!((first, second), (Some(first), Some(second)) if Rc::ptr_eq(&first.room, &second.room))
    }
}

impl Drop for Hold {
    fn drop(&mut self) {
        self.room.set(self.room.get() + self.bytes);
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Mode {
    Plain,
    Aside,
    Effect,
}

struct Account {
    used: u128,
    most: u128,
}

pub struct Budget {
    accounts: [Account; 3],
    mode: Mode,
    is_short: bool,
    leaves_out: bool,
    refusals: usize,
    plain_room: Rc<Cell<usize>>,
    room: Rc<Cell<usize>>,
}

#[derive(Clone, Copy)]
pub struct State {
    used: [u128; 3],
    refusals: usize,
    is_short: bool,
    leaves_out: bool,
}

pub struct Outer {
    mode: Mode,
    is_short: bool,
}

impl Budget {
    pub fn new(limits: Limits) -> Self {
        let work = limits.work as u128;
        Self {
            accounts: [work, work / 4 * 3, work * SHARE_OF_EFFECTS as u128].map(|most| Account { used: 0, most }),
            mode: Mode::Plain,
            is_short: false,
            leaves_out: false,
            refusals: 0,
            plain_room: Rc::new(Cell::new(PLAIN_BYTES)),
            room: Rc::new(Cell::new(limits.bytes)),
        }
    }

    fn account(&mut self) -> &mut Account {
        &mut self.accounts[self.mode as usize]
    }

    fn has(&self, mode: Mode) -> bool {
        let account = &self.accounts[mode as usize];
        account.used <= account.most
    }

    fn is_effect(&self) -> bool {
        self.mode == Mode::Effect
    }

    pub fn is_full(&self) -> bool {
        !self.has(self.mode) || self.is_effect() && self.is_short || self.leaves_out
    }

    pub fn has_room_aside(&self) -> bool {
        if self.is_effect() {
            !self.is_full()
        } else {
            let aside = &self.accounts[Mode::Aside as usize];
            aside.used <= aside.most / 3 * 2
        }
    }

    pub fn has_effects(&self) -> bool {
        self.has(Mode::Effect)
    }

    pub fn left(&self) -> u128 {
        if self.is_full() {
            return 0;
        }
        let account = &self.accounts[self.mode as usize];
        account.most.saturating_sub(account.used)
    }

    pub fn free_bytes(&self) -> usize {
        self.free().get()
    }

    pub fn stats(&self) -> Stats {
        Stats {
            work: self.accounts[Mode::Plain as usize].used.min(usize::MAX as u128) as usize,
            aside: self.accounts[Mode::Aside as usize].used.min(usize::MAX as u128) as usize,
            effects: self.accounts[Mode::Effect as usize].used.min(usize::MAX as u128) as usize,
            has_room_aside: self.has_room_aside(),
            has_effects: self.has_effects(),
        }
    }

    pub fn leaves_out(&self) -> bool {
        self.leaves_out
    }

    pub fn leave_out(&mut self) {
        self.leaves_out = true;
    }

    pub fn refuse(&mut self) {
        self.refusals += 1;
        if self.is_effect() {
            self.is_short = true;
        } else {
            let account = self.account();
            account.used = account.most + 1;
        }
    }

    pub fn allows(&mut self, more: usize) -> bool {
        if self.is_full() {
            return false;
        }
        self.account().used += more as u128;
        !self.is_full()
    }

    pub fn state(&self) -> State {
        State {
            used: self.accounts.each_ref().map(|account| account.used),
            refusals: self.refusals,
            is_short: self.is_short,
            leaves_out: self.leaves_out,
        }
    }

    pub fn undo(&mut self, before: State) -> bool {
        let is_whole = self.spent_since(before).is_some() && !self.is_full();
        self.accounts.iter_mut().zip(before.used).for_each(|(account, used)| account.used = used);
        self.refusals = before.refusals;
        (self.is_short, self.leaves_out) = (before.is_short, before.leaves_out);
        is_whole
    }

    pub fn spent_since(&self, before: State) -> Option<[u128; 3]> {
        let State { used, refusals, .. } = self.state();
        let is_whole = refusals == before.refusals && !self.leaves_out && self.fits([0; 3]);
        is_whole.then(|| [0, 1, 2].map(|account| used[account] - before.used[account]))
    }

    fn fits(&self, more: [u128; 3]) -> bool {
        self.accounts.iter().zip(more).all(|(account, more)| account.used + more <= account.most)
    }

    pub fn spend_again(&mut self, spent: [u128; 3]) -> bool {
        let fits = !self.is_full() && self.fits(spent);
        if fits {
            self.accounts.iter_mut().zip(spent).for_each(|(account, more)| account.used += more);
        }
        fits
    }

    pub fn mode(&self) -> Mode {
        self.mode
    }

    pub fn allows_lines(&mut self, count: usize) -> bool {
        self.allows(if self.is_effect() { count * SHARE_OF_EFFECTS } else { count })
    }

    pub fn allows_points(&mut self, count: usize) -> bool {
        self.allows_lines(count * WORK_OF_A_POINT)
    }

    pub fn points(&self) -> usize {
        let account = &self.accounts[self.mode as usize];
        let left = account.most.saturating_sub(account.used);
        let lines = if self.is_effect() { left / SHARE_OF_EFFECTS as u128 } else { left };
        (lines / WORK_OF_A_POINT as u128) as usize
    }

    pub fn attempt(&mut self) -> Option<Outer> {
        if self.is_full() || !self.has(Mode::Effect) {
            return None;
        }
        let outer = Outer { mode: self.mode, is_short: self.is_short };
        (self.mode, self.is_short) = (Mode::Effect, false);
        Some(outer)
    }

    pub fn finish_attempt(&mut self, outer: Outer) -> bool {
        let is_done = !self.is_full();
        (self.mode, self.is_short) = (outer.mode, outer.is_short);
        is_done
    }

    pub fn aside(&mut self) -> Option<Mode> {
        let outer = self.mode;
        if outer == Mode::Plain {
            if self.is_full() || !self.has(Mode::Aside) {
                return None;
            }
            self.mode = Mode::Aside;
        }
        Some(outer)
    }

    pub fn finish_aside(&mut self, outer: Mode) {
        self.mode = outer;
    }

    pub fn has_room(&self, bytes: usize) -> bool {
        bytes <= self.free().get()
    }

    pub fn hold(&mut self, bytes: usize) -> Option<Hold> {
        let hold = Hold::new(self.free(), bytes);
        if hold.is_none() {
            self.refuse();
        }
        hold
    }

    fn free(&self) -> &Rc<Cell<usize>> {
        if self.is_effect() { &self.room } else { &self.plain_room }
    }
}
