use crate::languages::LANGUAGES;

/// The main region of a language that isn't named like it.
const PRIMARY_REGIONS: [(&str, &str); 22] = [
    ("en", "us"),
    ("pt", "br"),
    ("zh", "cn"),
    ("ar", "sa"),
    ("uk", "ua"),
    ("ja", "jp"),
    ("ko", "kr"),
    ("sv", "se"),
    ("da", "dk"),
    ("he", "il"),
    ("el", "gr"),
    ("cs", "cz"),
    ("hi", "in"),
    ("vi", "vn"),
    ("ms", "my"),
    ("ca", "es"),
    ("nb", "no"),
    ("yue", "cn"),
    ("wuu", "cn"),
    ("fa", "ir"),
    ("kk", "kz"),
    ("et", "ee"),
];
const ALIASES: [(&str, &str); 3] = [("no", "nb"), ("tl", "fil"), ("iw", "he")];
const REGIONAL_INDICATOR_A: u32 = 0x1F1E6;

fn normalized(identifier: &str) -> String {
    let base = identifier.split('@').next().unwrap_or(identifier);
    base.replace('_', "-").chars().flat_map(char::to_lowercase).collect()
}

fn parts(key: &str) -> impl DoubleEndedIterator<Item = &str> {
    key.split('-').filter(|part| !part.is_empty())
}

fn language(key: &str) -> &str {
    parts(key).next().unwrap_or(key)
}

fn listed(pairs: &[(&str, &'static str)], name: &str) -> Option<&'static str> {
    pairs.iter().find(|(key, _)| *key == name).map(|(_, value)| *value)
}

/// The flag of the region an identifier names.
pub fn flag(identifier: &str) -> Option<String> {
    let key = normalized(identifier);
    let is_region = |part: &&str| part.len() == 2 && part.bytes().all(|byte| byte.is_ascii_lowercase());
    let region = parts(&key).skip(1).filter(is_region).last()?;
    region.bytes().map(|byte| char::from_u32(REGIONAL_INDICATOR_A + u32::from(byte - b'a'))).collect()
}

/// The locales that the system recognizes speech in.
pub struct Locales<'a> {
    supported: Vec<(&'a str, String)>,
    system: Vec<(&'a str, String)>,
}

impl<'a> Locales<'a> {
    pub fn new(supported: &[&'a str], system: &[&'a str]) -> Self {
        let keyed = |names: &[&'a str]| names.iter().map(|&name| (name, normalized(name))).collect();
        Self { supported: keyed(supported), system: keyed(system) }
    }

    fn resolved_key(&self, key: &str) -> Option<&'a str> {
        let of_key = |key: &str| self.supported.iter().find(|(_, supported)| supported == key).map(|(name, _)| *name);
        if let Some(exact) = of_key(key) {
            return Some(exact);
        }
        let mut parts = parts(key);
        let language = parts.next()?;
        let is_match =
            |key: &str| key.strip_prefix(language).is_some_and(|rest| rest.is_empty() || rest.starts_with('-'));
        let matches = || self.supported.iter().filter(|(_, supported)| is_match(supported));
        let in_region = |region: &str| {
            let ends = |key: &str| key.strip_suffix(region).is_some_and(|rest| rest.ends_with('-'));
            matches().find(|(_, supported)| ends(supported)).map(|(name, _)| *name)
        };
        parts
            .next_back()
            .and_then(in_region)
            .or_else(|| of_key(&format!("{language}-{}", listed(&PRIMARY_REGIONS, language).unwrap_or(language))))
            .or_else(|| matches().map(|(name, _)| *name).min())
    }

    /// The supported locale of a language, in the region that the system prefers for it.
    pub fn of_language(&self, codes: &[&str]) -> Option<&'a str> {
        codes.iter().find_map(|code| {
            let key = normalized(code);
            let alias = listed(&ALIASES, &key).map(str::to_owned);
            [Some(key), alias].into_iter().flatten().find_map(|key| {
                let is_regional = key.contains('-');
                let mut own =
                    self.system.iter().filter(|(_, system)| !is_regional && language(system) == language(&key));
                own.find_map(|(_, system)| self.resolved_key(system)).or_else(|| self.resolved_key(&key))
            })
        })
    }

    /// The locales to listen in when no language is chosen: of the suggested languages, the chat and the system.
    pub fn automatic(&self, suggested: &[&str], chat: &str) -> Vec<&'a str> {
        let suggested: Vec<String> = suggested.iter().map(|name| normalized(name)).collect();
        let system = || self.system.iter().map(|(_, key)| key.as_str());
        let chat_key = normalized(chat);
        let regional = system().find(|key| language(key) == language(&chat_key)).unwrap_or(&chat_key);
        let chat = (!chat.is_empty()).then_some(regional);
        let mut languages: Vec<String> = Vec::new();
        let mut result = Vec::new();
        for key in suggested.iter().map(String::as_str).chain(chat).chain(system()) {
            let Some(resolved) = self.resolved_key(key) else { continue };
            let own = language(&normalized(resolved)).to_owned();
            if !languages.contains(&own) {
                languages.push(own);
                result.push(resolved);
            }
        }
        result
    }

    /// The translated languages that speech is recognized in: their places in `LANGUAGES` and their locales.
    pub fn menu(&self) -> Vec<(usize, &'a str)> {
        let mut menu: Vec<(usize, &str)> = Vec::new();
        for (place, (_, codes)) in LANGUAGES.iter().enumerate() {
            if let Some(locale) = self.of_language(codes)
                && menu.iter().all(|(_, known)| *known != locale)
            {
                menu.push((place, locale));
            }
        }
        menu
    }
}
