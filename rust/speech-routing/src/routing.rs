use crate::codes::language_code;
use crate::verdict::by_probability;
use std::cmp::Reverse;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Route {
    pub key: String,
    pub candidates: Vec<String>,
    pub languages: Vec<String>,
    pub variants: Vec<(String, String)>,
}

type Group = (String, Vec<String>);

pub struct Routing {
    groups: Vec<Group>,
    installed: Vec<String>,
    variants: Vec<(String, String)>,
}

impl Routing {
    pub fn new(
        groups: Vec<(String, Vec<String>)>,
        installed: Vec<String>,
        mut variants: Vec<(String, String)>,
    ) -> Option<Self> {
        let mut names = groups.iter().flat_map(|(key, languages)| std::iter::once(key).chain(languages));
        let ascii = names.all(|name| name.is_ascii())
            && installed.iter().all(|name| name.is_ascii())
            && variants.iter().all(|(a, b)| a.is_ascii() && b.is_ascii());
        let twice = groups.iter().enumerate().any(|(at, (key, _))| groups[..at].iter().any(|(other, _)| other == key));
        variants.sort();
        (ascii && !twice).then_some(Self { groups, installed, variants })
    }

    fn group(&self, key: &str) -> Option<&[String]> {
        self.groups.iter().find(|(name, _)| name == key).map(|(_, languages)| &languages[..])
    }

    fn holds(&self, key: &str, language: &str) -> bool {
        self.group(key).is_some_and(|languages| languages.iter().any(|name| name == language))
    }

    fn is_installed(&self, key: &str) -> bool {
        self.installed.iter().any(|name| name == key)
    }

    fn rank<'a>(&self, (key, supported): &'a Group, candidates: &[String]) -> (bool, Reverse<usize>, &'a str) {
        let matches = candidates.iter().filter(|language| supported.contains(language)).count();
        (!self.is_installed(key), Reverse(matches), key)
    }

    fn preferred(&self, language: Option<&str>, candidates: &[String]) -> Option<&Group> {
        self.groups
            .iter()
            .filter(|(_, supported)| language.is_none_or(|name| supported.iter().any(|entry| entry == name)))
            .min_by_key(|group| self.rank(group, candidates))
    }

    fn names(&self) -> impl Iterator<Item = &str> {
        self.groups.iter().map(|(key, _)| key.as_str())
    }

    fn found(&self, key: &str, candidates: Vec<String>, languages: Vec<String>) -> Route {
        Route { key: key.into(), candidates, languages, variants: self.variants.clone() }
    }

    pub fn starting(&self, candidates: &[&str], fallback: bool) -> Option<Route> {
        self.starting_with(candidates, fallback, &self.variants)
    }

    fn starting_with(&self, candidates: &[&str], fallback: bool, variants: &[(String, String)]) -> Option<Route> {
        let mut known: Vec<String> = Vec::new();
        for code in candidates.iter().filter_map(|code| language_code(code)) {
            if !known.contains(&code) {
                known.push(code);
            }
        }
        let first = known.iter().find(|language| self.groups.iter().any(|(_, supported)| supported.contains(language)));
        let (key, languages) = match first {
            None => {
                if !fallback {
                    return None;
                }
                let (key, supported) = self.preferred(None, &[])?;
                (key, vec![supported.first()?.clone()])
            }
            Some(first) => {
                let (key, supported) = self.preferred(Some(first), &known)?;
                (key, known.iter().filter(|language| supported.contains(language)).cloned().collect())
            }
        };
        Some(Route { key: key.into(), candidates: known, languages, variants: variants.to_vec() })
    }

    pub fn caption_route(&self, language: &str) -> Option<Route> {
        let label = language_code(language)?;
        let own: Vec<_> = self.variants.iter().filter(|(key, _)| *key == label).cloned().collect();
        self.starting_with(&[&label], false, &own)
    }

    pub fn starting_captions(&self, languages: &[&str]) -> Option<Route> {
        let matches: Vec<Route> = languages.iter().filter_map(|language| self.caption_route(language)).collect();
        if let Some(local) = matches.iter().find(|route| self.is_installed(&route.key)) {
            return Some(local.clone());
        }
        if !self.names().any(|key| self.is_installed(key)) && !matches.is_empty() {
            return matches.into_iter().next();
        }
        self.starting(&[], true)
    }

    pub fn route_for(&self, language: &str, current: &Route, sure: bool) -> Option<Route> {
        if language == "other" || language == "nospeech" {
            return None;
        }
        if self.holds(&current.key, language) {
            return Some(self.found(&current.key, current.candidates.clone(), vec![language.into()]));
        }
        let (key, _) = self.preferred(Some(language), &current.candidates)?;
        let wanted = current.candidates.iter().any(|name| name == language);
        (self.is_installed(key) || sure || wanted)
            .then(|| self.found(key, current.candidates.clone(), vec![language.into()]))
    }

    pub fn route_among(&self, probabilities: &[(&str, f32)], current: &Route, live: bool) -> Option<Route> {
        if probabilities.iter().any(|(name, value)| !name.is_ascii() || value.is_nan()) {
            return None;
        }
        let in_play = |language: &str| current.candidates.iter().chain(&current.languages).any(|name| name == language);
        let heard = by_probability(probabilities.iter().copied().filter(|&(language, probability)| {
            language != "other" && language != "nospeech" && probability >= 0.10 && (!live || in_play(language))
        }));
        let ((key, supported), _) = self
            .groups
            .iter()
            .filter_map(|group @ (_, supported)| {
                let score = heard
                    .iter()
                    .filter(|(language, _)| supported.iter().any(|name| name == language))
                    .fold(0.0f32, |sum, (_, value)| sum + value);
                (score > 0.0).then_some((group, score))
            })
            .min_by(|(a, left), (b, right)| {
                right
                    .total_cmp(left)
                    .then_with(|| self.rank(a, &current.candidates).cmp(&self.rank(b, &current.candidates)))
            })?;
        let mut selected: Vec<String> = heard
            .iter()
            .filter(|(language, _)| supported.iter().any(|name| name == language))
            .map(|&(language, _)| language.into())
            .collect();
        if let Some(active) = current.languages.first()
            && supported.contains(active)
            && !selected.contains(active)
        {
            selected.push(active.clone());
        }
        Some(self.found(key, current.candidates.clone(), selected))
    }
}
