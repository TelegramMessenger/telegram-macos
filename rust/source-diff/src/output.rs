use crate::MAX_OUTPUT;

#[derive(Default)]
pub struct Output {
    text: String,
    size: usize,
    started: bool,
}

impl Output {
    pub fn line(&mut self, parts: &[&str]) -> bool {
        self.size += parts.iter().map(|part| part.len()).sum::<usize>() + 1;
        if self.started {
            self.text.push('\n');
        }
        self.started = true;
        if self.size > MAX_OUTPUT {
            self.text.push('…');
            return false;
        }
        parts.iter().for_each(|part| self.text.push_str(part));
        true
    }

    pub fn finish(self) -> String {
        self.text
    }
}
