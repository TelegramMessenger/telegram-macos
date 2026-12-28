use crate::{Part, Refusal, characters, transcript};
use std::collections::{HashSet, VecDeque};
use telegram_characters::{canonical, is_same};

pub struct Chunks<T> {
    deferred: VecDeque<T>,
    release: Option<Box<dyn FnOnce()>>,
}

impl<T> Default for Chunks<T> {
    fn default() -> Self {
        Self { deferred: VecDeque::new(), release: None }
    }
}

impl<T> Drop for Chunks<T> {
    fn drop(&mut self) {
        if let Some(release) = self.release.take() {
            release()
        }
    }
}

impl<T> Chunks<T> {
    pub fn add(&mut self, chunk: T, process: impl FnOnce(&T) -> bool) {
        if !self.deferred.is_empty() || !process(&chunk) {
            self.deferred.push_back(chunk)
        }
    }
    pub fn resume(&mut self, mut process: impl FnMut(&T) -> bool) {
        while let Some(item) = self.deferred.front() {
            if !process(item) {
                return;
            }
            self.deferred.pop_front();
        }
        if let Some(release) = self.release.take() {
            release()
        }
    }
    pub fn finish(&mut self, process: impl FnMut(&T) -> bool, release: impl FnOnce() + 'static) {
        self.release = Some(Box::new(release));
        self.resume(process);
    }
}

pub struct Line {
    pub id: Option<i32>,
    pub text: String,
    speaker: String,
    end: f64,
}

#[derive(Default)]
pub struct LiveTranscript {
    pub lines: usize,
    pub speaker_count: usize,
    parts: Vec<Part>,
    speakers: HashSet<String>,
    line: Option<Line>,
}

impl LiveTranscript {
    pub fn keep(&mut self, text: &str, speaker: &str, start: f64) {
        self.parts.push(Part { start, speaker: Some(speaker.into()), text: text.into() });
        self.speakers.insert(canonical(speaker).into_owned());
    }

    pub fn next(&self, text: &str, speaker: &str, start: f64, end: f64) -> Line {
        if let Some(line) = &self.line
            && is_same(&line.speaker, speaker)
            && start - line.end < 20.0
            && (line.text.len() + text.len() < 1200
                || characters(&line.text).chain(characters(text)).nth(1199).is_none())
        {
            return Line { id: line.id, speaker: speaker.into(), text: format!("{} {text}", line.text), end };
        }
        Line { id: None, speaker: speaker.into(), text: text.into(), end }
    }

    pub fn shown(&mut self, mut line: Line, id: i32) {
        self.lines += usize::from(line.id.is_none());
        self.speaker_count = self.speakers.len();
        line.id = Some(id);
        self.line = Some(line);
    }

    pub fn start_new_line(&mut self) {
        self.line = None
    }

    pub fn context(&self, ended: bool) -> Result<String, Refusal> {
        let mut text = transcript(&self.parts)?;
        if text.len() <= 12000 {
            return Ok(text);
        }
        let end = if text.is_ascii() && !text.contains('\r') {
            text.len() - 12000
        } else {
            let skip = characters(&text).count().saturating_sub(12000);
            characters(&text).take(skip).map(str::len).sum()
        };
        if end > 0 {
            text.replace_range(..end, if ended { "" } else { "…\n" });
        }
        Ok(text)
    }
}
