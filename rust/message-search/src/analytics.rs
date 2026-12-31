use crate::Batch;
use crate::letters::{Lowered, lowered, words};
use crate::text::{count, long_enough, lower, normalized};
use std::collections::HashMap;
use std::ops::RangeInclusive;

pub const MEDIA: [&str; 11] =
    ["textOnly", "photo", "video", "file", "voice", "music", "link", "gif", "poll", "sticker", "other"];

pub struct Sender<'a> {
    pub id: &'a str,
    pub title: &'a str,
    pub count: usize,
    pub share: f64,
}

#[derive(Default)]
pub struct Analytics<'a> {
    pub scanned: usize,
    pub truncated: bool,
    pub earliest: Option<i64>,
    pub latest: Option<i64>,
    pub days: Vec<(String, usize)>,
    pub hours: [usize; 24],
    pub senders: Vec<Sender<'a>>,
    pub top_words: Vec<(String, usize)>,
    pub media: [usize; MEDIA.len()],
    pub total_words: usize,
    pub average_chars: f64,
}

impl<'a> Batch<'a> {
    pub fn analytics(&self, dates: RangeInclusive<i64>, max_messages: i64, top_words: i64) -> Analytics<'a> {
        let mut stats = Analytics::default();
        let mut days = HashMap::<i64, usize>::new();
        let mut senders = HashMap::new();
        let mut frequencies = HashMap::new();
        let mut chars = 0;
        let mut buffer = String::new();
        for message in self.messages.iter().filter(|m| dates.contains(&m.timestamp)) {
            if stats.scanned == max_messages.clamp(1, 5000) as usize {
                stats.truncated = true;
                break;
            }
            stats.scanned += 1;
            let time = message.timestamp;
            stats.earliest = Some(stats.earliest.unwrap_or(time).min(time));
            stats.latest = Some(stats.latest.unwrap_or(time).max(time));
            *days.entry(time.div_euclid(86400)).or_default() += 1usize;
            stats.hours[(time.rem_euclid(86400) / 3600) as usize] += 1;
            let id = message.sender.unwrap_or("unknown");
            let sender = senders.entry(normalized(id)).or_insert((0, (id, message.sender_title)));
            sender.0 += 1;

            let text = self.body(message);
            let lowered = lowered::<false>(text, &mut buffer);
            let stand_alone = lowered.as_ref().is_some_and(|lowered| lowered.stand_alone);
            chars += if stand_alone { text.chars().count() } else { count(text) };
            let mut add_word = |key: &str, word: &str| {
                stats.total_words += 1;
                if !long_enough(key, stand_alone) || stop_word(key) {
                    return;
                }
                if let Some((n, _)) = frequencies.get_mut(key) {
                    *n += 1;
                } else if frequencies.len() < 8000 {
                    frequencies.insert(key.to_owned(), (1, word.to_owned()));
                }
            };
            if let Some(Lowered { text, .. }) = lowered {
                words(text).for_each(|word| add_word(word, word));
            } else {
                let lowercase = lower(text);
                let keys = normalized(&lowercase);
                for (key, word) in words(&keys).zip(words(&lowercase)) {
                    add_word(key, word);
                }
            }

            let mut add = |kind: &str| {
                let index = MEDIA.iter().position(|&name| name == kind).unwrap_or(MEDIA.len() - 1);
                stats.media[index] += 1;
            };
            if message.kinds.is_empty() && !message.link {
                add("textOnly");
            }
            for &kind in message.kinds {
                add(kind);
            }
            if message.link {
                add("link");
            }
        }
        let mut dates = HashMap::new();
        for (day, n) in days {
            *dates.entry(date(day)).or_insert(0) += n;
        }
        stats.days = dates.into_iter().collect();
        stats.days.sort_unstable();
        stats.days.drain(..stats.days.len().saturating_sub(180));
        let denominator = stats.scanned.max(1) as f64;
        stats.average_chars = chars as f64 / denominator;
        stats.senders = top(senders, 50)
            .map(|(count, (id, title))| Sender { id, title, count, share: count as f64 / denominator })
            .collect();
        stats.top_words = top(frequencies, top_words.clamp(1, 50) as usize).map(|(n, word)| (word, n)).collect();
        stats
    }
}

fn top<K: Ord, T>(counts: HashMap<K, (usize, T)>, limit: usize) -> impl Iterator<Item = (usize, T)> {
    let mut entries: Vec<_> = counts.into_iter().collect();
    let order = |a: &(K, (usize, T)), b: &(K, (usize, T))| b.1.0.cmp(&a.1.0).then_with(|| a.0.cmp(&b.0));
    if entries.len() > limit {
        entries.select_nth_unstable_by(limit, order);
        entries.truncate(limit);
    }
    entries.sort_unstable_by(order);
    entries.into_iter().map(|(_, entry)| entry)
}

fn stop_word(word: &str) -> bool {
    matches!(
        word,
        "the"
            | "and"
            | "for"
            | "that"
            | "this"
            | "with"
            | "from"
            | "have"
            | "are"
            | "was"
            | "were"
            | "not"
            | "but"
            | "you"
            | "your"
            | "can"
            | "will"
            | "just"
            | "has"
            | "had"
            | "our"
            | "out"
            | "all"
            | "its"
            | "they"
            | "them"
            | "been"
            | "into"
            | "about"
            | "there"
            | "what"
            | "when"
            | "where"
            | "which"
            | "who"
            | "how"
            | "more"
            | "some"
            | "also"
            | "than"
    )
}

fn date(days: i64) -> String {
    let z = days + 719468;
    let era = z.div_euclid(146097);
    let day = z.rem_euclid(146097);
    let year = (day - day / 1460 + day / 36524 - day / 146096) / 365;
    let ordinal = day - (365 * year + year / 4 - year / 100);
    let march_month = (5 * ordinal + 2) / 153;
    let day = ordinal - (153 * march_month + 2) / 5 + 1;
    let month = (march_month + 2) % 12 + 1;
    let year = (year + era * 400 + i64::from(month <= 2)) as i32;
    format!("{year:04}-{month:02}-{day:02}")
}
