use crate::{Bucket, Entry, Ids, Known, Records, Refusal};
use std::collections::HashMap;

pub struct Term<'a> {
    pub text: &'a str,
    pub phrase: bool,
}

pub struct Hit<'a> {
    pub id: &'a str,
    pub score: f64,
    pub parts: &'a [f64],
    pub title: &'a str,
    pub text: &'a str,
    pub excerpt: &'a str,
}

pub struct Card<'a> {
    pub entry: &'a Entry<'a>,
    pub returns: Option<String>,
}

pub struct Document<'a> {
    pub id: &'a str,
    pub title: &'a str,
    pub bytes: usize,
    pub excerpt: &'a str,
    pub text: Option<&'a str>,
}

pub struct Reply<'a> {
    pub matches: Vec<Card<'a>>,
    pub none: Option<String>,
    pub records: Vec<(&'a str, String)>,
    pub images: Option<&'a str>,
    pub topics: &'a [&'a str],
    pub docs: Vec<Document<'a>>,
    pub read: Option<&'a str>,
}

pub struct Catalog<'a> {
    pub entries: &'a [Entry<'a>],
    pub known: &'a [Known<'a>],
    pub topics: &'a [&'a str],
    pub read: &'a str,
    pub images: &'a str,
}

pub struct Lookup<'a> {
    catalog: Catalog<'a>,
    by_id: HashMap<&'a str, &'a Entry<'a>>,
    providers: [usize; 2],
}

struct Candidate<'a> {
    entry: &'a Entry<'a>,
    score: f64,
    parts: &'a [f64],
    base: f64,
}

impl<'a> Lookup<'a> {
    pub fn new(catalog: Catalog<'a>) -> Result<Self, Refusal> {
        let mut by_id = HashMap::with_capacity(catalog.entries.len());
        let mut providers = [0, 0];
        for entry in catalog.entries {
            if !entry.id.is_ascii() {
                return Err(Refusal::TextComparison);
            }
            by_id.entry(entry.id).or_insert(entry);
            if entry.bucket == Bucket::Point {
                providers[0] += usize::from(entry.provides.peer);
                providers[1] += usize::from(entry.provides.message);
            }
        }
        Ok(Self { catalog, by_id, providers })
    }

    pub fn entry(&self, id: &str) -> Result<Option<&'a Entry<'a>>, Refusal> {
        if !id.is_ascii() {
            return Err(Refusal::TextComparison);
        }
        Ok(self.by_id.get(id).copied())
    }

    pub fn reply(
        &self,
        query: &str,
        terms: &[Term<'_>],
        hits: &[Hit<'a>],
        size: impl FnOnce(&Reply<'_>) -> usize,
    ) -> Result<Reply<'a>, Refusal> {
        use Bucket::*;
        let mut chosen = Vec::with_capacity(13);
        for entry in self.catalog.entries {
            if entry.bucket == Unavailable && entry.covered(terms)? {
                chosen.push((entry, 1e9));
                if chosen.len() == 2 {
                    break;
                }
            }
        }
        let mut pools = [const { Vec::new() }; Other as usize + 1];
        let mut documents = Vec::new();
        let mut best = 0.0_f64;
        for hit in hits.iter().take(400) {
            if !hit.score.is_finite() || hit.score < 0.0 {
                return Err(Refusal::InvalidScore);
            }
            match self.entry(hit.id)? {
                None => documents.push(hit),
                Some(entry) if entry.bucket != Unavailable => {
                    if hit.parts.len() > terms.len() {
                        return Err(Refusal::PartCount);
                    }
                    if hit.parts.iter().any(|p| !p.is_finite() || *p < 0.0) {
                        return Err(Refusal::InvalidScore);
                    }
                    best = best.max(hit.score);
                    pools[entry.bucket as usize].push(Candidate {
                        entry,
                        score: hit.score,
                        parts: hit.parts,
                        base: 0.0,
                    });
                }
                _ => {}
            }
        }
        let mut needed = Ids::default();
        let mut strongest = Vec::<f64>::new();
        let mut weights = Vec::new();
        for (bucket, limit) in [(Data, 5), (Image, 1), (Point, 2), (Starter, 1), (Other, 2)] {
            let pool = &mut pools[bucket as usize];
            let mut top = 0.0_f64;
            for c in pool.iter_mut() {
                if bucket == Point {
                    let mut bonus = 0.0;
                    let ids = c.entry.provides;
                    if needed.peer && ids.peer {
                        bonus += c.score * 1.5 / self.providers[0] as f64;
                    }
                    if needed.message && ids.message {
                        bonus += c.score * 1.5 / self.providers[1] as f64;
                    }
                    c.score += bonus;
                    if !c.score.is_finite() {
                        return Err(Refusal::InvalidScore);
                    }
                }
                top = top.max(c.score);
            }
            pool.retain(|c| c.score >= top * 0.35 && c.score >= best * 0.15);
            if pool.is_empty() {
                continue;
            }
            strongest.clear();
            strongest.resize(terms.len(), 0.0);
            for c in pool.iter_mut() {
                let mut sum = 0.0;
                for (s, &part) in strongest.iter_mut().zip(c.parts) {
                    *s = s.max(part);
                    sum += part;
                }
                c.base = c.score - sum;
            }
            weights.clear();
            weights.resize(terms.len(), 1.0);
            for picked in 0..limit.min(pool.len()) {
                let mut index = 0;
                let mut maximum = f64::NEG_INFINITY;
                for (i, c) in pool.iter().enumerate() {
                    let mut value = c.base;
                    for (&part, &weight) in c.parts.iter().zip(&weights) {
                        value += part * weight;
                    }
                    if !value.is_finite() {
                        return Err(Refusal::InvalidScore);
                    }
                    if value > maximum {
                        maximum = value;
                        index = i;
                    }
                }
                let pick = pool.remove(index);
                for (i, &part) in pick.parts.iter().enumerate() {
                    if part >= strongest[i] * 0.5 && part > 0.0 {
                        weights[i] *= 0.5;
                    }
                }
                if bucket == Data && picked < 2 {
                    needed.peer |= pick.entry.needs.peer;
                    needed.message |= pick.entry.needs.message;
                }
                chosen.push((pick.entry, pick.score));
            }
        }
        chosen.sort_by(|a, b| if a.1 == b.1 { std::cmp::Ordering::Equal } else { b.1.total_cmp(&a.1) });
        let mut matches = Vec::with_capacity(chosen.len());
        let mut records = Records::new(self.catalog.known);
        for (entry, _) in chosen {
            matches.push(Card { entry, returns: entry.sample.map(|s| records.shape(s)).transpose()? });
        }
        let records = records.definitions()?;
        let images =
            (!records.is_empty() && !matches.iter().any(|m| m.entry.bucket == Image)).then_some(self.catalog.images);
        let none = matches.is_empty().then(|| {
            format!(
                "Nothing in the add-on API matches \"{query}\". Tell the user plainly what isn't available \
                     and offer the closest thing from addon_capabilities topic telegram or points."
            )
        });
        let threshold = best.max(documents.first().map_or(0.0, |h| h.score)) * 0.3;
        let mut docs = vec![];
        let mut first = None;
        for hit in documents.into_iter().filter(|h| h.score >= threshold).take(4) {
            first.get_or_insert(hit.text);
            docs.push(Document {
                id: hit.id,
                title: hit.title,
                bytes: hit.text.len(),
                excerpt: hit.excerpt,
                text: None,
            });
        }
        let mut reply = Reply {
            matches,
            none,
            records,
            images,
            topics: self.catalog.topics,
            docs,
            read: first.map(|_| self.catalog.read),
        };
        if let Some(text) = first
            && size(&reply).saturating_add(text.len()) <= 5800
        {
            reply.docs[0].text = Some(text);
        }
        Ok(reply)
    }
}
