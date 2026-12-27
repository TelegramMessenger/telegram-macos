pub enum Route {
    Continue,
    Wait,
    Horizontal,
    Other,
}

#[derive(Default)]
pub struct Wheel {
    pub targeted: bool,
    pub forwarding: bool,
    pending: usize,
}

pub enum Delivery {
    Queue,
    Current(bool),
    Flush { count: usize, horizontal: bool },
}

impl Wheel {
    pub fn reset(&mut self) {
        self.pending = 0;
        self.targeted = false
    }

    pub fn route(
        &mut self,
        single: bool,
        starts: bool,
        enabled: bool,
        inside: impl FnOnce() -> bool,
        decide: impl FnOnce() -> Route,
        horizontal: impl FnOnce() -> bool,
    ) -> Delivery {
        let continuing = !single && !starts && (self.targeted || self.pending > 0);
        if self.forwarding || !enabled || !(inside() || continuing) {
            return Delivery::Current(false);
        }
        let target = match decide() {
            Route::Continue => return Delivery::Current(self.targeted),
            Route::Wait => {
                self.pending += 1;
                return Delivery::Queue;
            }
            Route::Horizontal => horizontal(),
            Route::Other => false,
        };
        if single {
            return Delivery::Current(target);
        }
        self.targeted = target;
        Delivery::Flush { count: std::mem::take(&mut self.pending), horizontal: target }
    }
}
