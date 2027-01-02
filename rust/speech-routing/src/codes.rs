fn base_code<'a>(identifier: &str, buffer: &'a mut [u8; 3]) -> Option<&'a str> {
    if !identifier.is_ascii() {
        return None;
    }
    let base = identifier.split(['-', '_']).find(|part| !part.is_empty())?;
    if !(2..=3).contains(&base.len()) || !base.bytes().all(|byte| byte.is_ascii_alphabetic()) {
        return None;
    }
    let bytes = &mut buffer[..base.len()];
    bytes.copy_from_slice(base.as_bytes());
    bytes.make_ascii_lowercase();
    match std::str::from_utf8(bytes).ok()? {
        "nb" | "nn" => Some("no"),
        code => Some(code),
    }
}

pub fn language_code(identifier: &str) -> Option<String> {
    base_code(identifier, &mut [0; 3]).map(str::to_owned)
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
        if base_code(code, &mut [0; 3]) != Some(language) {
            continue;
        }
        let lower = code.to_ascii_lowercase();
        if !seen.contains(&lower) {
            seen.push(lower);
            own.push(code);
        }
    }
    if own.len() < 2 {
        return own;
    }
    let tagged = format!("{language}-{script}");
    let preferred = seen
        .iter()
        .position(|code| code == language)
        .or_else(|| seen.iter().position(|code| code.replace('_', "-") == tagged))
        .unwrap_or(0);
    own[..=preferred].rotate_right(1);
    own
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
            let preferred = picked.and_then(|(_, picked)| {
                choices.iter().find(|code| code.eq_ignore_ascii_case(picked)).or_else(|| {
                    let normalize = |byte: u8| if byte == b'_' { b'-' } else { byte.to_ascii_lowercase() };
                    choices.iter().find(|code| code.bytes().map(normalize).eq(picked.bytes().map(normalize)))
                })
            });
            preferred.or_else(|| choices.first()).copied()
        })
        .collect()
}
