use crate::{Refusal, characters, trimmed};
use std::collections::{HashMap, HashSet};
use std::fmt::Write;
use telegram_characters::{canonical, is_same};

#[derive(Debug)]
pub struct Part {
    pub start: f64,
    pub speaker: Option<String>,
    pub text: String,
}

fn integer(time: f64) -> Result<i64, Refusal> {
    if (i64::MIN as f64..-(i64::MIN as f64)).contains(&time) { Ok(time as i64) } else { Err(Refusal::InvalidTime) }
}

pub fn transcript(parts: &[Part]) -> Result<String, Refusal> {
    let mut last = f64::NEG_INFINITY;
    let mut ordered = true;
    let mut bytes = 0;
    for part in parts {
        integer(part.start)?;
        ordered &= part.start >= last;
        last = part.start;
        bytes += part.text.len() + 1;
    }
    let mut text = String::with_capacity(bytes);
    if ordered {
        append_parts(&mut text, parts);
    } else {
        let mut sorted: Vec<_> = parts.iter().collect();
        sorted.sort_by(|a, b| a.start.partial_cmp(&b.start).unwrap_or(std::cmp::Ordering::Equal));
        append_parts(&mut text, sorted);
    }
    Ok(text)
}

fn two_digits(text: &mut String, number: u8) {
    text.push(char::from(b'0' + number / 10));
    text.push(char::from(b'0' + number % 10));
}

fn append_parts<'a>(text: &mut String, parts: impl IntoIterator<Item = &'a Part>) {
    let mut previous: Option<Option<&str>> = None;
    for p in parts {
        let speaker = p.speaker.as_deref();
        let same = match (previous, speaker) {
            (Some(Some(a)), Some(b)) => is_same(a, b),
            (Some(None), None) => true,
            _ => false,
        };
        if !same {
            if previous.is_some() {
                text.push('\n')
            }
            let seconds = p.start as i64;
            if (0..6000).contains(&seconds) {
                text.push('[');
                two_digits(text, (seconds / 60) as u8);
                text.push(':');
                two_digits(text, (seconds % 60) as u8);
                text.push(']');
            } else {
                let _ = write!(text, "[{:02}:{:02}]", (seconds / 60) as i32, seconds % 60);
            }
            if let Some(name) = speaker {
                text.push(' ');
                text.push_str(name);
                text.push(':')
            }
            previous = Some(speaker);
        }
        text.push(' ');
        text.push_str(&p.text);
    }
}

pub fn file_name(id: u128) -> String {
    let hex = format!("{id:032x}");
    format!("call-in-progress-{}-{}-{}-{}-{}.json", &hex[..8], &hex[8..12], &hex[12..16], &hex[16..20], &hex[20..])
}

pub fn interrupted<'a>(names: &[&'a str], live: &HashSet<&str>) -> Result<Vec<&'a str>, Refusal> {
    if names.iter().chain(live).any(|s| !s.is_ascii()) {
        return Err(Refusal::NonAsciiName);
    }
    let mut result: Vec<_> = names
        .iter()
        .copied()
        .filter(|&s| {
            (s == "call-in-progress.json" || s.starts_with("call-in-progress-") && s.ends_with(".json"))
                && !live.contains(s)
        })
        .collect();
    result.sort_unstable();
    Ok(result)
}

#[derive(Debug, PartialEq, Eq)]
pub enum News {
    NothingHeard(i64),
    NotTranscribed(String, i64),
    Writing(i64),
    CutOff,
    CutOffUnheard,
}
#[derive(Debug, PartialEq, Eq)]
pub enum Ending {
    Wait,
    Say(News),
    Ask(String, News),
}

pub struct Journal {
    pub heading: String,
    pub started: f64,
    pub agent: Option<i64>,
    pub agent_name: Option<String>,
    pub parts: Vec<Part>,
}

impl Journal {
    pub fn minutes(&self) -> Result<i64, Refusal> {
        let mut latest = None;
        for part in &self.parts {
            if !part.start.is_finite() {
                return Err(Refusal::InvalidTime);
            }
            latest = Some(part.start.max(latest.unwrap_or(part.start)));
        }
        integer(latest.unwrap_or(0.0) / 60.0)?.checked_add(1).ok_or(Refusal::InvalidTime)
    }

    pub fn cut_off(&self, date: &str) -> Result<Ending, Refusal> {
        if self.parts.is_empty() {
            return Ok(Ending::Say(News::CutOffUnheard));
        }
        Ok(Ending::Ask(
            self.prompt(
                date,
                self.minutes()?,
                " Telegram quit before the call ended, so the transcript stops early; say so in the notes.",
            )?,
            News::CutOff,
        ))
    }

    fn prompt(&self, date: &str, minutes: i64, note: &str) -> Result<String, Refusal> {
        let heading = &self.heading;
        let text = transcript(&self.parts)?;
        Ok(format!(
            r#"[Call transcript · {heading} · {date} · {minutes} min]
{text}
[End of transcript]

This is a Whisper transcript of the user's Telegram call, recorded on their Mac. Lines are labelled with who was speaking: in group calls from Telegram's speaking indicator, in one-to-one calls from the user's microphone versus the call audio ("You" is the user). Labels can be wrong when people talk over each other. Write the notes in the language people spoke on the call; if parts of the transcript look like a mistranscription in the wrong language, say what the call was likely about instead of translating the garble.{note} Write the call notes now, following your instructions, and show them as a widget without asking: summary, key points, decisions, action items as checkboxes, and the speaker-labelled transcript in a collapsible section (keep the start and the end if all of it doesn't fit). Keep the transcript for follow-up questions."#
        ))
    }
}

pub struct CallNotes {
    pub journal: Journal,
    pub language: Option<String>,
    votes: HashMap<String, u8>,
}

impl CallNotes {
    pub fn new(journal: Journal) -> Self {
        Self { journal, language: None, votes: HashMap::new() }
    }

    pub fn hear(
        &mut self,
        text: &str,
        language: Option<&str>,
        speaker: Option<&str>,
        start: f64,
        invented: impl FnOnce(&str) -> bool,
    ) -> bool {
        let words = trimmed(text);
        if words.is_empty() || invented(words) {
            return false;
        }
        if self.language.is_none()
            && let Some(language) = language
            && characters(words).nth(19).is_some()
        {
            let count = self.votes.entry(canonical(language).into_owned()).or_default();
            *count += 1;
            if *count == 3 {
                self.language = Some(language.into())
            }
        }
        self.journal.parts.push(Part { start, speaker: speaker.map(str::to_owned), text: words.into() });
        true
    }

    pub fn agent_removed(&mut self, id: i64) -> bool {
        if self.journal.agent != Some(id) {
            return false;
        }
        self.journal.agent = None;
        true
    }

    pub fn end(&self, seconds: f64, failure: Option<&str>, date: &str, locked: bool) -> Result<Ending, Refusal> {
        if locked {
            return Ok(Ending::Wait);
        }
        let minutes = integer((seconds / 60.0).round())?.max(1);
        if self.journal.parts.is_empty() {
            return Ok(Ending::Say(match failure {
                Some(s) => News::NotTranscribed(s.into(), minutes),
                None => News::NothingHeard(minutes),
            }));
        }
        Ok(Ending::Ask(self.journal.prompt(date, minutes, "")?, News::Writing(minutes)))
    }
}

#[derive(Default)]
pub struct CallState {
    pub mic_enabled: bool,
    pub speakers: Vec<String>,
    failed: bool,
}

impl CallState {
    pub fn speaker(&self) -> Result<Option<String>, Refusal> {
        if self.speakers.is_empty() {
            return Ok(None);
        }
        if self.speakers.iter().any(|name| !name.is_ascii()) {
            return Err(Refusal::NonAsciiName);
        }
        let mut names: Vec<_> = self.speakers.iter().map(String::as_str).collect();
        names.sort_unstable();
        Ok(Some(names.join(" & ")))
    }
    pub fn fails_for_first_time(&mut self) -> bool {
        !std::mem::replace(&mut self.failed, true)
    }
}
