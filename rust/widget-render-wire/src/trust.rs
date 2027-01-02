use crate::Kind;

pub const TRUST_WINDOW: f64 = 1.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Verdict {
    Deliver,
    DeliverUntrusted,
    Drop,
}

struct Press {
    time: f64,
    position: Option<usize>,
    gestured: bool,
}

pub struct InputTrust {
    input: f64,
    last_press: f64,
    grant: f64,
    press: Option<Press>,
}

fn valid_time(now: f64) -> bool {
    now.is_finite() && now >= 0.0
}

fn valid_stored(value: f64) -> bool {
    value == f64::NEG_INFINITY || valid_time(value)
}

fn within_window(now: f64, since: f64) -> bool {
    valid_time(now) && valid_time(since) && now >= since && now - since <= TRUST_WINDOW
}

impl Default for InputTrust {
    fn default() -> Self {
        Self { input: f64::NEG_INFINITY, last_press: f64::NEG_INFINITY, grant: f64::NEG_INFINITY, press: None }
    }
}

impl InputTrust {
    pub fn from_raw(
        input: f64,
        last_press: f64,
        grant: f64,
        press_time: f64,
        has_press: u8,
        position: u8,
        gestured: u8,
    ) -> Option<Self> {
        if !valid_stored(input) || !valid_stored(last_press) || !valid_stored(grant) || has_press > 1 || gestured > 1 {
            return None;
        }
        let press = if has_press == 0 {
            if press_time != f64::NEG_INFINITY || position != 0xFF || gestured != 0 {
                return None;
            }
            None
        } else {
            if !valid_time(press_time) || (position != 0xFF && position > 5) {
                return None;
            }
            Some(Press {
                time: press_time,
                position: (position != 0xFF).then_some(usize::from(position)),
                gestured: gestured != 0,
            })
        };
        Some(Self { input, last_press, grant, press })
    }

    pub fn to_raw(&self) -> (f64, f64, f64, f64, u8, u8, u8) {
        match &self.press {
            Some(p) => (
                self.input,
                self.last_press,
                self.grant,
                p.time,
                1,
                p.position.map_or(0xFF, |pos| pos as u8),
                u8::from(p.gestured),
            ),
            None => (self.input, self.last_press, self.grant, f64::NEG_INFINITY, 0, 0xFF, 0),
        }
    }

    pub fn receive(&mut self, kind: Kind, now: f64) {
        if !valid_time(now) || (valid_time(self.input) && now < self.input) {
            return;
        }
        self.input = now;
        match kind {
            Kind::Down => {
                self.last_press = now;
                self.press = Some(Press { time: now, position: None, gestured: false });
            }
            Kind::Drag | Kind::Up => {
                self.last_press = now;
                if let Some(p) = &mut self.press {
                    p.time = now;
                }
            }
            _ => {}
        }
    }

    pub fn keys(&mut self, now: f64) {
        if !valid_time(now) || (valid_time(self.input) && now < self.input) {
            return;
        }
        self.input = now;
        self.last_press = now;
    }

    pub fn grant_menu(&mut self, now: f64) {
        if !valid_time(now) || (valid_time(self.grant) && now < self.grant) {
            return;
        }
        self.grant = now;
    }

    pub fn revoke_menu(&mut self) {
        self.grant = f64::NEG_INFINITY;
    }

    pub fn allows_menu(&self, now: f64) -> bool {
        (!valid_time(self.input) || now >= self.input) && within_window(now, self.last_press)
    }

    pub fn admit(&mut self, kind: Option<&str>, event: Option<&str>, trusted: bool, now: f64) -> Verdict {
        use Verdict::*;
        const ORDER: [&str; 6] = ["pointerdown", "mousedown", "pointerup", "mouseup", "click", "dblclick"];
        let not_rewound = !valid_time(self.input) || now >= self.input;
        let press = self.press.as_mut().filter(|p| not_rewound && within_window(now, p.time));
        if kind == Some("gesture") {
            if let Some(p) = press.filter(|p| !p.gestured && p.position.is_none()) {
                p.gestured = true;
                return Deliver;
            }
            return Drop;
        }
        if kind != Some("event") {
            return Deliver;
        }
        if let Some(index) = ORDER.iter().position(|&s| Some(s) == event) {
            if let Some(p) =
                press.filter(|p| trusted && p.position < Some(index) && (index != 5 || p.position == Some(4)))
            {
                p.position = Some(index);
                return Deliver;
            }
            return if index == 0 {
                Drop
            } else if trusted {
                DeliverUntrusted
            } else {
                Deliver
            };
        }
        if event == Some("contextmenu") {
            if not_rewound && within_window(now, self.grant) {
                self.revoke_menu();
                return Deliver;
            }
            return Drop;
        }
        if !trusted {
            return Deliver;
        }
        if not_rewound && within_window(now, self.last_press) {
            Deliver
        } else if not_rewound && within_window(now, self.input) {
            DeliverUntrusted
        } else {
            Drop
        }
    }
}
