use crate::Kind;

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

impl Default for InputTrust {
    fn default() -> Self {
        Self { input: f64::NEG_INFINITY, last_press: f64::NEG_INFINITY, grant: f64::NEG_INFINITY, press: None }
    }
}

impl InputTrust {
    pub fn receive(&mut self, kind: Kind, now: f64) {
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
        self.input = now;
        self.last_press = now;
    }
    pub fn grant_menu(&mut self, now: f64) {
        self.grant = now;
    }
    pub fn revoke_menu(&mut self) {
        self.grant = f64::NEG_INFINITY;
    }
    pub fn allows_menu(&self, now: f64) -> bool {
        now - self.last_press <= 1.0
    }

    pub fn admit(&mut self, kind: Option<&str>, event: Option<&str>, trusted: bool, now: f64) -> Verdict {
        use Verdict::*;
        const ORDER: [&str; 6] = ["pointerdown", "mousedown", "pointerup", "mouseup", "click", "dblclick"];
        let press = self.press.as_mut().filter(|p| now - p.time <= 1.0);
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
            if now - self.grant <= 1.0 {
                self.revoke_menu();
                return Deliver;
            }
            return Drop;
        }
        if trusted && now - self.last_press > 1.0 {
            if now - self.input <= 1.0 { DeliverUntrusted } else { Drop }
        } else {
            Deliver
        }
    }
}
