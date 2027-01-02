use std::ops::Not;

use super::{style, text::Budget};
use crate::{
    Refused,
    letters::{is_punctuation, is_space},
};

pub(super) struct Wrap {
    pub(super) opener: usize,
    pub(super) closer: usize,
    pub(super) style: u16,
    pub(super) length: usize,
}

struct Run {
    mark: u8,
    length: usize,
    opens: bool,
    closes: bool,
    token: usize,
    left: usize,
    previous: Option<usize>,
    next: usize,
}

#[derive(Default)]
pub(super) struct Delimiters {
    runs: Vec<Run>,
}

impl Delimiters {
    pub(super) fn count(&self) -> usize {
        self.runs.len()
    }

    pub(super) fn clear(&mut self) {
        self.runs.clear();
    }

    pub(super) fn add(&mut self, mark: u8, length: usize, sides: [char; 2], token: usize) {
        let [before, after] = sides;
        let is_open_before = is_space(before) || is_punctuation(before);
        let is_open_after = is_space(after) || is_punctuation(after);
        let ends_left = !is_space(after) && (is_open_before || !is_punctuation(after));
        let ends_right = !is_space(before) && (is_open_after || !is_punctuation(before));
        let is_word = mark == b'_';
        let opens = ends_left && (!is_word || !ends_right || is_punctuation(before));
        let closes = ends_right && (!is_word || !ends_left || is_punctuation(after));
        if opens || closes {
            let index = self.runs.len();
            self.runs.push(Run {
                mark,
                length,
                opens,
                closes,
                token,
                left: length,
                previous: index.checked_sub(1),
                next: index + 1,
            });
        }
    }

    pub(super) fn resolve(
        &mut self,
        bottom: usize,
        budget: &mut Budget,
        mut wrap: impl FnMut(Wrap),
    ) -> Result<(), Refused> {
        let mut searched = [[[bottom; 2]; 3]; 3];
        let mut closer = bottom;
        while closer < self.runs.len() {
            budget.spend(1)?;
            let Run { mark, length, opens, closes, token, previous, next, .. } = self.runs[closer];
            if !closes {
                closer = next;
                continue;
            }
            let kind = match mark {
                b'*' => 0,
                b'_' => 1,
                _ => 2,
            };
            let floor = &mut searched[kind][length % 3][usize::from(opens)];
            let mut opener = previous.filter(|&opener| opener >= *floor);
            while let Some(index) = opener
                && !self.matches(index, closer)
            {
                budget.spend(1)?;
                opener = self.runs[index].previous.filter(|&opener| opener >= *floor);
            }
            let Some(opener) = opener else {
                *floor = closer;
                if !opens {
                    self.remove(closer, bottom);
                }
                closer = next;
                continue;
            };
            self.runs[opener].next = closer;
            self.runs[closer].previous = Some(opener);
            let is_strikethrough = mark == b'~';
            if is_strikethrough && length != self.runs[opener].length {
                self.remove(opener, bottom);
                self.remove(closer, bottom);
                closer = next;
                continue;
            }
            let most = self.runs[closer].left.min(self.runs[opener].left).min(2);
            let (length, style) = match most {
                _ if is_strikethrough => (length, style::STRIKETHROUGH),
                2 => (2, style::STRONG),
                _ => (most, style::EMPHASIS),
            };
            wrap(Wrap { opener: self.runs[opener].token, closer: token, style, length });
            self.runs[opener].left -= length;
            self.runs[closer].left -= length;
            if self.runs[opener].left == 0 {
                self.remove(opener, bottom);
            }
            if self.runs[closer].left == 0 {
                self.remove(closer, bottom);
                closer = next;
            }
        }
        self.runs.truncate(bottom);
        Ok(())
    }

    fn matches(&self, opener: usize, closer: usize) -> bool {
        let [opener, closer] = [&self.runs[opener], &self.runs[closer]];
        let is_plain = (closer.opens || opener.closes).not();
        opener.opens
            && opener.mark == closer.mark
            && (is_plain || closer.length.is_multiple_of(3) || !(opener.length + closer.length).is_multiple_of(3))
    }

    fn remove(&mut self, index: usize, bottom: usize) {
        let Run { previous, next, .. } = self.runs[index];
        if let Some(previous) = previous.filter(|&previous| previous >= bottom) {
            self.runs[previous].next = next;
        }
        if let Some(run) = self.runs.get_mut(next) {
            run.previous = previous;
        }
    }
}
