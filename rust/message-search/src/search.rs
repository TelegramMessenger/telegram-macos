use crate::letters::Needle;
use crate::text::{Body, lower, normalized, ranking_key, ranking_words, snippet};
use crate::{Batch, Message};
use std::borrow::Cow;
use std::collections::{HashMap, HashSet};
use std::hash::{BuildHasherDefault, Hasher};
use std::ops::{Range, RangeInclusive};

/// Multiply-rotate hasher over eight-byte words for the peer set of one search.
#[derive(Default)]
struct PeerHasher(u64);

impl PeerHasher {
    #[inline(always)]
    fn add(&mut self, word: u64) {
        self.0 = (self.0.rotate_left(5) ^ word).wrapping_mul(0x517c_c1b7_2722_0a95);
    }
}

impl Hasher for PeerHasher {
    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        let (words, tail) = bytes.as_chunks::<8>();
        for &word in words {
            self.add(u64::from_le_bytes(word));
        }
        if !tail.is_empty() {
            self.add(if let Some(last) = bytes.last_chunk::<8>() {
                u64::from_le_bytes(*last)
            } else if let (Some(low), Some(high)) = (tail.first_chunk::<4>(), tail.last_chunk::<4>()) {
                u64::from(u32::from_le_bytes(*low)) | u64::from(u32::from_le_bytes(*high)) << 32
            } else {
                u64::from(tail[0]) | u64::from(tail[tail.len() / 2]) << 8 | u64::from(tail[tail.len() - 1]) << 16
            });
        }
    }

    #[inline]
    fn write_u8(&mut self, value: u8) {
        self.add(u64::from(value));
    }

    #[inline]
    fn finish(&self) -> u64 {
        self.0.rotate_left(26)
    }
}

pub struct Search<'a> {
    pub query: &'a str,
    pub peers: Option<&'a [&'a str]>,
    pub filter: &'a str,
    pub dates: RangeInclusive<i64>,
    pub count: i64,
    pub offset: i64,
    pub reference: Option<i64>,
}

impl Default for Search<'_> {
    fn default() -> Self {
        Self {
            query: "",
            peers: None,
            filter: "all",
            dates: i64::MIN..=i64::MAX,
            count: 30,
            offset: 0,
            reference: None,
        }
    }
}

#[derive(Default)]
pub struct Page<'a> {
    pub scanned: usize,
    pub truncated: bool,
    pub next_offset: Option<usize>,
    pub terms: Vec<String>,
    pub hits: Vec<Hit<'a>>,
}

pub struct Hit<'a> {
    pub index: usize,
    pub score: f64,
    pub terms: Vec<usize>,
    pub snippet: Cow<'a, str>,
}

struct Candidate {
    index: usize,
    length: usize,
    matches: Range<usize>,
    position: usize,
    phrase: bool,
    score: f64,
}

impl<'a> Batch<'a> {
    pub fn search(&self, search: &Search) -> Page<'a> {
        let mut page = Page::default();
        let lower_query = lower(search.query.trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}'));
        let query = ranking_key(&lower_query);
        let fold_greek = query.contains(['σ', 'μ']);
        let mut terms: Vec<_> = ranking_words(&lower_query).map(|word| (ranking_key(word), word)).collect();
        terms.sort_by(|a, b| a.0.cmp(&b.0));
        terms.dedup_by(|a, b| a.0 == b.0);
        if terms.is_empty() {
            return page;
        }
        let peers = search.peers.map(|ids| {
            let mut set = HashSet::with_capacity_and_hasher(ids.len(), BuildHasherDefault::<PeerHasher>::default());
            set.extend(ids.iter().map(|id| normalized(id)));
            set
        });
        let mut newest = search.reference.unwrap_or(0);
        let mut counts = vec![0usize; terms.len()];
        let mut frequencies = vec![0usize; terms.len()];
        let mut matches = Vec::new();
        let mut candidates = Vec::new();
        let mut total_length = 0;
        let mut buffer = String::new();
        let needles: Vec<_> = terms.iter().map(|(term, _)| Needle::new(term)).collect();
        let phrase = Needle::new(&query);
        let mut alternatives: HashMap<_, usize> = needles
            .iter()
            .filter(|n| n.has_double_s())
            .map(|n| (whole_word(Cow::Borrowed(n.text())), 0))
            .collect();
        let mut len_mask = 0u64;
        let mut first_bytes = [0u64; 4];
        for (k, _) in &terms {
            let l = k.len();
            if l < 64 {
                len_mask |= 1u64 << l;
            }
            if let Some(&b) = k.as_bytes().first() {
                first_bytes[usize::from(b >> 6)] |= 1u64 << (b & 63);
            }
        }
        let all_short = terms.iter().all(|(k, _)| k.len() < 64);
        let term_map = (terms.len() >= 4).then(|| {
            let mut map = HashMap::with_capacity_and_hasher(terms.len(), BuildHasherDefault::<PeerHasher>::default());
            for (i, (key, _)) in terms.iter().enumerate() {
                map.insert(key.as_ref(), i);
            }
            map
        });
        let filter = Filter::parse(search.filter);
        for (index, message) in self.messages.iter().enumerate() {
            let text = self.body(message);
            if !search.dates.contains(&message.timestamp)
                || peers.as_ref().is_some_and(|ids| !ids.contains(&normalized(message.peer)))
                || !filter.matches(message, text)
            {
                continue;
            }
            if page.scanned == 10_000 {
                page.truncated = true;
                break;
            }
            page.scanned += 1;
            newest = newest.max(message.timestamp);

            let body = Body::new(text, &mut buffer, fold_greek).for_terms(needles.len());
            let mut hits = needles
                .iter()
                .enumerate()
                .filter_map(|(i, needle)| body.position(needle).map(|offset| (i, offset)))
                .peekable();
            let Some(&(_, position)) = hits.peek() else { continue };
            let mut length = 0;
            frequencies.fill(0);
            let has_alternatives = !alternatives.is_empty();
            if has_alternatives {
                alternatives.values_mut().for_each(|n| *n = 0);
            }
            let mut tally = |word: &str| {
                length += 1;
                let wlen = word.len();
                let len_ok = if wlen < 64 {
                    len_mask & (1u64 << wlen) != 0
                } else {
                    !all_short
                };
                if len_ok {
                    let b = word.as_bytes()[0];
                    if first_bytes[usize::from(b >> 6)] & (1u64 << (b & 63)) != 0 {
                        if let [(key, _)] = terms.as_slice() {
                            frequencies[0] += usize::from(word == key.as_ref());
                        } else if let Some(map) = &term_map {
                            if let Some(&i) = map.get(word) {
                                frequencies[i] += 1;
                            }
                        } else if let Some(i) = terms.iter().position(|(key, _)| key.as_ref() == word) {
                            frequencies[i] += 1;
                        }
                    }
                }
                if has_alternatives
                    && (word.contains('ß') || word.contains("ss"))
                    && let Some(n) = alternatives.get_mut(whole_word(Cow::Borrowed(word)).as_ref())
                {
                    *n += 1;
                }
            };
            if let Some(words) = body.original_words() {
                for word in words {
                    tally(word.as_ref());
                }
            } else {
                for word in body.direct_words() {
                    tally(word);
                }
            }
            let start = matches.len();
            for (i, _) in hits {
                let mut frequency = frequencies[i];
                if frequency == 0 && needles[i].has_double_s() {
                    let key = whole_word(Cow::Borrowed(needles[i].text()));
                    frequency = alternatives.get(key.as_ref()).copied().unwrap_or(0);
                }
                matches.push((i, frequency.max(1)));
                counts[i] += 1;
            }
            let phrase = terms.len() == 1 && terms[0].0 == query || body.position(&phrase).is_some();
            total_length += length;
            candidates.push(Candidate { index, length, matches: start..matches.len(), position, phrase, score: 0.0 });
        }
        if candidates.is_empty() {
            return page;
        }
        let average = total_length.max(1) as f64 / candidates.len() as f64;
        let weights: Vec<_> =
            counts.iter().map(|&n| ((page.scanned as f64 - n as f64 + 0.5) / (n as f64 + 0.5) + 1.0).ln()).collect();
        let mut last_title = None;
        let mut title_match = false;
        for candidate in &mut candidates {
            let message = &self.messages[candidate.index];
            let length = candidate.length.max(1) as f64;
            let mut score = 0.0;
            for &(term, frequency) in &matches[candidate.matches.clone()] {
                let tf = frequency as f64;
                score += weights[term] * (tf * 2.2) / (tf + 1.2 * (0.25 + 0.75 * length / average));
            }
            if candidate.phrase {
                score += 2.5;
            }
            if terms.len() > 1 && candidate.matches.len() == terms.len() {
                score += 1.5;
            }
            if last_title != Some(message.title) {
                title_match = Body::new(message.title, &mut buffer, fold_greek).position(&phrase).is_some();
                last_title = Some(message.title);
            }
            if title_match {
                score += 0.5;
            }
            let days = newest.abs_diff(message.timestamp) as f64 / 86400.0;
            score += 0.5 / (1.0 + days / 30.0);
            candidate.score = (score * 1000.0).round() / 1000.0;
        }
        let rank = |a: &Candidate, b: &Candidate| {
            let (left, right) = (&self.messages[a.index], &self.messages[b.index]);
            b.score
                .total_cmp(&a.score)
                .then_with(|| right.timestamp.cmp(&left.timestamp))
                .then_with(|| normalized(right.id).cmp(&normalized(left.id)))
                .then_with(|| a.index.cmp(&b.index))
        };
        let start = (search.offset.clamp(0, candidates.len() as i64)) as usize;
        let end = (start + search.count.clamp(1, 200) as usize).min(candidates.len());
        page.next_offset = (end < candidates.len()).then_some(end);
        page.terms = terms.iter().map(|&(_, word)| word.to_owned()).collect();
        if start == end {
            return page;
        }
        if !candidates.is_sorted_by(|a, b| rank(a, b).is_le()) {
            if end < candidates.len() {
                candidates.select_nth_unstable_by(end, rank);
            }
            if start > 0 {
                candidates[..end].select_nth_unstable_by(start - 1, rank);
            }
            candidates[start..end].sort_unstable_by(rank);
        }
        page.hits = candidates[start..end]
            .iter()
            .map(|c| Hit {
                index: c.index,
                score: c.score,
                terms: matches[c.matches.clone()].iter().map(|m| m.0).collect(),
                snippet: snippet(self.body(&self.messages[c.index]), c.position),
            })
            .collect();
        page
    }
}

fn whole_word(word: Cow<'_, str>) -> Cow<'_, str> {
    if word.contains('ß') { Cow::Owned(word.replace('ß', "ss")) } else { word }
}

#[derive(Clone, Copy)]
enum Filter {
    All,
    Photos,
    Videos,
    Media,
    Files,
    Music,
    Voice,
    Links,
    Gifs,
    Polls,
}

impl Filter {
    fn parse(filter: &str) -> Self {
        match filter {
            "photos" => Self::Photos,
            "videos" => Self::Videos,
            "media" => Self::Media,
            "files" => Self::Files,
            "music" => Self::Music,
            "voice" | "voiceOrVideo" => Self::Voice,
            "links" => Self::Links,
            "gifs" => Self::Gifs,
            "polls" => Self::Polls,
            _ => Self::All,
        }
    }

    #[inline]
    fn matches(self, message: &Message, text: &str) -> bool {
        let has = |kind| message.kinds.contains(&kind);
        match self {
            Self::Photos => has("photo"),
            Self::Videos => has("video"),
            Self::Media => has("photo") || has("video"),
            Self::Files => has("file"),
            Self::Music => has("music"),
            Self::Voice => has("voice"),
            Self::Links => message.link || text.contains("http://") || text.contains("https://"),
            Self::Gifs => has("gif"),
            Self::Polls => has("poll"),
            Self::All => true,
        }
    }
}
