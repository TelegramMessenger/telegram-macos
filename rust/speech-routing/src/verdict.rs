use crate::routing::{Route, Routing};

const LARGEST_SECONDS: f64 = 1e12;

#[derive(Clone, Copy, Debug)]
pub struct Verdict<'a> {
    pub probabilities: &'a [(&'a str, f32)],
    pub speech_seconds: f64,
}

pub(crate) fn by_probability<'a>(list: impl Iterator<Item = (&'a str, f32)>) -> Vec<(&'a str, f32)> {
    let mut sorted: Vec<_> = list.collect();
    sorted.sort_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal).then_with(|| a.0.cmp(b.0)));
    sorted
}

impl<'a> Verdict<'a> {
    fn is_answerable(&self) -> bool {
        self.speech_seconds.abs() < LARGEST_SECONDS
            && self.probabilities.iter().all(|(name, value)| name.is_ascii() && !value.is_nan())
    }

    pub fn language(&self, minimum: Option<f32>, previous: Option<&str>) -> Option<&'a str> {
        if !self.is_answerable() {
            return None;
        }
        let (name, value) = *by_probability(self.probabilities.iter().copied()).first()?;
        if name == "other" || name == "nospeech" {
            return None;
        }
        let threshold = match minimum {
            Some(minimum) => minimum,
            None if self.speech_seconds < 1.0 => return None,
            None if self.speech_seconds < 2.0 => 0.85,
            None if self.speech_seconds < 5.0 => 0.75,
            None if self.speech_seconds < 10.0 => 0.60,
            None => 0.50,
        };
        let is_switching = previous.is_some_and(|previous| previous != name);
        let needed = if is_switching && 0.80 >= threshold { 0.80 } else { threshold };
        (value >= needed).then_some(name)
    }
}

#[derive(Clone, Debug, Default)]
pub struct CaptionSelection {
    confirmed: Option<String>,
    rating: i64,
    pending: Option<String>,
    evidence: i64,
    elapsed: i64,
}

impl CaptionSelection {
    pub fn route(
        &mut self,
        verdict: Verdict,
        remembered: Option<&str>,
        current: &Route,
        routing: &Routing,
        sure: bool,
    ) -> Option<Route> {
        let resolve = |language: &str| routing.route_for(language, current, sure);
        if self.confirmed.is_none()
            && let Some(remembered) = remembered
            && resolve(remembered).is_some()
        {
            self.confirmed = Some(remembered.into());
            self.rating = 6000;
        }
        let language = verdict.language(None, self.confirmed.as_deref())?;
        let route = resolve(language)?;
        let duration = (verdict.speech_seconds * 1000.0).round() as i64;
        let delta = duration.saturating_sub(self.elapsed).max(0);
        self.elapsed = duration;
        if self.confirmed.as_deref().is_some_and(|confirmed| confirmed != language) {
            let before = if self.pending.as_deref() == Some(language) { self.evidence } else { 0 };
            self.evidence = before.saturating_add(delta);
            self.pending = Some(language.into());
            if self.evidence.saturating_mul(4) < self.rating {
                return None;
            }
            self.rating = self.evidence.min(30_000);
        } else {
            self.rating = self.rating.saturating_add(delta).min(30_000);
        }
        self.pending = None;
        self.confirmed = Some(language.into());
        Some(route)
    }
}
