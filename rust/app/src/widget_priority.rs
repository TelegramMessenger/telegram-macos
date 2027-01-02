use loom_bridge::find;
use std::sync::{Mutex, PoisonError};

const STARTED: u8 = 0;
const VISIBLE: u8 = 1;
const STOPPED: u8 = 2;
const CLOSED: u8 = 3;

#[derive(Default)]
pub struct Priority {
    running: bool,
    shown: bool,
    ended: bool,
    held: bool,
}

impl Priority {
    fn answer(&mut self, event: u8, shown: bool) -> Option<u8> {
        match event {
            STARTED => (self.running, self.shown) = (true, shown),
            VISIBLE => self.shown = shown,
            STOPPED => self.running = false,
            CLOSED => (self.ended, self.held) = (true, false),
            _ => return None,
        }
        let wanted = self.running && self.shown && !self.ended;
        if wanted == self.held {
            return Some(0);
        }
        self.held = wanted;
        Some(if wanted { 1 } else { 2 })
    }
}

pub fn step(id: u64, input: &[u8]) -> Option<Vec<u8>> {
    let [event, shown @ (0 | 1)] = input else {
        return None;
    };
    let held = find::<Mutex<Priority>>(id)?;
    let answer = held.lock().unwrap_or_else(PoisonError::into_inner).answer(*event, *shown == 1)?;
    Some(vec![answer])
}

#[cfg(test)]
mod tests {
    use crate::helper_rules::rules;

    fn open() -> u64 {
        let text = format!("{:?}", rules(0, &[60]));
        text.split(['{', ':', ',']).nth(2).unwrap().trim().parse().unwrap()
    }

    fn send(id: u64, input: &[u8]) -> Option<u8> {
        let answer = rules(id, &[&[61][..], input].concat());
        if answer.state != 0 {
            return None;
        }
        let text = format!("{answer:?}");
        let held = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        loom_bridge::find::<Vec<u8>>(held)?.first().copied()
    }

    #[test]
    fn widget_priority_is_held_only_while_running_shown_and_open() {
        let id = open();
        let changes = [[1, 1], [0, 1], [0, 1], [1, 0], [1, 1], [2, 0], [0, 0], [1, 1], [3, 0], [0, 1], [1, 1]]
            .map(|input| send(id, &input).unwrap());
        assert_eq!(changes, [0, 1, 0, 2, 1, 2, 0, 1, 0, 0, 0]);
    }

    #[test]
    fn widget_priority_messages_outside_their_shape_are_refused() {
        let id = open();
        for input in [&[][..], &[0], &[0, 2], &[4, 1], &[0, 1, 0]] {
            assert_eq!(send(id, input), None, "{input:?}");
        }
        assert_eq!(send(0, &[0, 1]), None);
        assert!(loom_bridge::loom_bridge_free(id));
        assert_eq!(send(id, &[0, 1]), None);
    }
}
