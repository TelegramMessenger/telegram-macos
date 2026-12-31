use crate::stream::{Driver, Released, Woken};

pub enum Device {}

impl Device {
    pub fn open(_: u32, _: u32) -> Option<Self> {
        None
    }
}

impl Driver for Device {
    type Block = ();

    fn block(&self, _: usize) -> Option<()> {
        match *self {}
    }

    fn done(&self, _: &()) -> bool {
        match *self {}
    }

    fn write(&self, _: &mut (), _: &[u8]) -> bool {
        match *self {}
    }

    fn reset(&self) {
        match *self {}
    }

    fn release(&self, _: &mut ()) -> Released {
        match *self {}
    }

    fn close(&self) -> Released {
        match *self {}
    }

    fn set_stopped(&self, _: bool) {
        match *self {}
    }

    fn wait(&self, _: u32) -> Woken {
        match *self {}
    }

    fn nap(&self) {
        match *self {}
    }
}

pub enum Watch {}

impl Watch {
    pub fn open() -> Option<Self> {
        None
    }

    pub fn changed(&self) -> bool {
        match *self {}
    }

    pub fn cancel(&self) {
        match *self {}
    }
}

pub fn default_id() -> Option<Vec<u16>> {
    None
}
