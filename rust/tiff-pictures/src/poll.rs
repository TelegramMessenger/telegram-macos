use crate::host::Host;
use std::sync::atomic::{AtomicBool, Ordering};

pub struct Poll<'a> {
    host: &'a dyn Host,
    was_stopped: AtomicBool,
}

impl<'a> Poll<'a> {
    pub fn new(host: &'a dyn Host) -> Self {
        Self { host, was_stopped: AtomicBool::new(false) }
    }

    pub fn is_stopped(&self) -> bool {
        if !self.was_stopped() && self.host.is_cancelled() {
            self.was_stopped.store(true, Ordering::Relaxed);
        }
        self.was_stopped()
    }

    pub fn was_stopped(&self) -> bool {
        self.was_stopped.load(Ordering::Relaxed)
    }

    pub fn go_on(&self) -> Option<()> {
        (!self.is_stopped()).then_some(())
    }
}
