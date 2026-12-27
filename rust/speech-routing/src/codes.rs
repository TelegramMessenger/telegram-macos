pub fn language_code(identifier: &str) -> Option<String> {
    if !identifier.is_ascii() {
        return None;
    }
    let base = identifier.split(['-', '_']).find(|part| !part.is_empty()).unwrap_or("").to_ascii_lowercase();
    let is_code = (2..=3).contains(&base.len()) && base.bytes().all(|byte| byte.is_ascii_lowercase());
    is_code.then(|| if base == "nb" || base == "nn" { "no".into() } else { base })
}

pub fn labels(codes: &[&str]) -> Option<Vec<String>> {
    let mut labels = Vec::new();
    for code in codes {
        let label = language_code(code)?;
        let mut parts = code.split(['-', '_']);
        let starts = parts.next().is_some_and(|part| !part.is_empty());
        if !starts || !parts.all(|part| !part.is_empty() && part.bytes().all(|byte| byte.is_ascii_alphanumeric())) {
            return None;
        }
        if !labels.contains(&label) {
            labels.push(label);
        }
    }
    (!labels.is_empty()).then_some(labels)
}

pub fn ordered<'a>(language: &str, codes: &[&'a str], script: &str) -> Vec<&'a str> {
    let mut seen = Vec::new();
    let mut own = Vec::new();
    for &code in codes {
        let lower = code.to_ascii_lowercase();
        if language_code(code).as_deref() == Some(language) && !seen.contains(&lower) {
            seen.push(lower);
            own.push(code);
        }
    }
    if own.len() < 2 {
        return own;
    }
    let tagged = format!("{language}-{script}");
    let preferred = own
        .iter()
        .find(|code| code.to_ascii_lowercase() == language)
        .or_else(|| own.iter().find(|code| code.to_ascii_lowercase().replace('_', "-") == tagged))
        .copied()
        .unwrap_or(own[0]);
    let mut result = vec![preferred];
    result.extend(own.iter().copied().filter(|&code| code != preferred));
    result
}

pub fn resolve<'a>(
    languages: &[&str],
    codes: &[&'a str],
    variants: &[(&str, &str)],
    script: impl Fn(&str) -> String,
) -> Vec<&'a str> {
    languages
        .iter()
        .filter_map(|&language| {
            let choices = ordered(language, codes, &script(language));
            let picked = variants.iter().find(|(key, _)| *key == language);
            let exact = picked.and_then(|(_, picked)| choices.iter().find(|code| code.eq_ignore_ascii_case(picked)));
            exact.or_else(|| choices.first()).copied()
        })
        .collect()
}
