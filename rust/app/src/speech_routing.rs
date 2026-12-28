use loom_bridge::{LoomBridgeAnswer, border, bytes, find, keep};
use telegram_speech_routing::{
    Route, Routing, Verdict, allows_download, labels, language_code, ordered, resolve,
    should_refresh,
};

border! {
    answer telegram_speech_routing_open = open_routing;
    answer telegram_speech_routing_codes = run_codes;
    answer telegram_speech_routing_verdict = run_verdict;
}

border! {
    fill telegram_speech_routing_route = run_route;
    fill telegram_speech_routing_policy = run_policy;
}

fn read_u8(rest: &mut &[u8]) -> Option<u8> {
    let (&head, tail) = rest.split_first()?;
    *rest = tail;
    Some(head)
}

fn read_u32(rest: &mut &[u8]) -> Option<usize> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    usize::try_from(u32::from_le_bytes(*head)).ok()
}

fn read_f32(rest: &mut &[u8]) -> Option<f32> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    Some(f32::from_le_bytes(*head))
}

fn read_f64(rest: &mut &[u8]) -> Option<f64> {
    let (head, tail) = rest.split_first_chunk::<8>()?;
    *rest = tail;
    Some(f64::from_le_bytes(*head))
}

fn read_str<'a>(rest: &mut &'a [u8]) -> Option<&'a str> {
    let len = read_u32(rest)?;
    let (head, tail) = rest.split_at_checked(len)?;
    *rest = tail;
    std::str::from_utf8(head).ok()
}

fn read_strs<'a>(rest: &mut &'a [u8]) -> Option<Vec<&'a str>> {
    let count = read_u32(rest)?;
    if count > rest.len() / 4 {
        return None;
    }
    let mut out = Vec::with_capacity(count);
    for _ in 0..count {
        out.push(read_str(rest)?);
    }
    Some(out)
}

fn read_pairs<'a>(rest: &mut &'a [u8]) -> Option<Vec<(&'a str, &'a str)>> {
    let count = read_u32(rest)?;
    if count > rest.len() / 8 {
        return None;
    }
    let mut out = Vec::with_capacity(count);
    for _ in 0..count {
        let a = read_str(rest)?;
        let b = read_str(rest)?;
        out.push((a, b));
    }
    Some(out)
}

fn push_u32(out: &mut Vec<u8>, value: usize) -> Option<()> {
    out.extend_from_slice(&u32::try_from(value).ok()?.to_le_bytes());
    Some(())
}

fn push_str(out: &mut Vec<u8>, text: &str) -> Option<()> {
    push_u32(out, text.len())?;
    out.extend_from_slice(text.as_bytes());
    Some(())
}

fn push_strs<S: AsRef<str>>(out: &mut Vec<u8>, items: &[S]) -> Option<()> {
    push_u32(out, items.len())?;
    for item in items {
        push_str(out, item.as_ref())?;
    }
    Some(())
}

fn write_u32(out: &mut [u8], at: &mut usize, value: usize) -> bool {
    let Ok(v) = u32::try_from(value) else { return false };
    let Some(dst) = out.get_mut(*at..*at + 4) else { return false };
    dst.copy_from_slice(&v.to_le_bytes());
    *at += 4;
    true
}

fn write_str(out: &mut [u8], at: &mut usize, text: &str) -> bool {
    if !write_u32(out, at, text.len()) {
        return false;
    }
    let Some(dst) = out.get_mut(*at..*at + text.len()) else { return false };
    dst.copy_from_slice(text.as_bytes());
    *at += text.len();
    true
}

fn write_strs<S: AsRef<str>>(out: &mut [u8], at: &mut usize, items: &[S]) -> bool {
    if !write_u32(out, at, items.len()) {
        return false;
    }
    items.iter().all(|s| write_str(out, at, s.as_ref()))
}

fn read_route(rest: &mut &[u8]) -> Option<Route> {
    let key = read_str(rest)?.to_owned();
    let candidates = read_strs(rest)?.into_iter().map(str::to_owned).collect();
    let languages = read_strs(rest)?.into_iter().map(str::to_owned).collect();
    Some(Route { key, candidates, languages, variants: Vec::new() })
}

pub fn open_routing(_: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        let group_count = read_u32(&mut input)?;
        if group_count > input.len() / 8 {
            return None;
        }
        let mut groups = Vec::with_capacity(group_count);
        for _ in 0..group_count {
            let key = read_str(&mut input)?.to_owned();
            let langs: Vec<String> = read_strs(&mut input)?.into_iter().map(str::to_owned).collect();
            groups.push((key, langs));
        }
        let installed: Vec<String> = read_strs(&mut input)?.into_iter().map(str::to_owned).collect();
        let variants: Vec<(String, String)> = read_pairs(&mut input)?
            .into_iter()
            .map(|(a, b)| (a.to_owned(), b.to_owned()))
            .collect();
        if !input.is_empty() {
            return None;
        }
        Routing::new(groups, installed, variants)
    })
}

pub fn run_route(id: u64, mut input: &[u8], out: &mut [u8]) -> bool {
    if out.is_empty() {
        return false;
    }
    let Some(routing) = find::<Routing>(id) else {
        out[0] = 0;
        return true;
    };
    let Some(op) = read_u8(&mut input) else { return false };
    let route = match op {
        0 => {
            let Some(langs) = read_strs(&mut input) else { return false };
            if !input.is_empty() {
                return false;
            }
            routing.starting_captions(&langs)
        }
        1 => {
            let Some(lang) = read_str(&mut input) else { return false };
            if !input.is_empty() {
                return false;
            }
            routing.caption_route(lang)
        }
        2 => {
            let Some(fallback) = read_u8(&mut input) else { return false };
            let Some(candidates) = read_strs(&mut input) else { return false };
            if !input.is_empty() {
                return false;
            }
            routing.starting(&candidates, fallback != 0)
        }
        3 => {
            let Some(sure) = read_u8(&mut input) else { return false };
            let Some(lang) = read_str(&mut input) else { return false };
            let Some(current) = read_route(&mut input) else { return false };
            if !input.is_empty() {
                return false;
            }
            routing.route_for(lang, &current, sure != 0)
        }
        4 => {
            let Some(live) = read_u8(&mut input) else { return false };
            let Some(current) = read_route(&mut input) else { return false };
            let Some(count) = read_u32(&mut input) else { return false };
            if count > input.len() / 8 {
                return false;
            }
            let mut probs = Vec::with_capacity(count);
            for _ in 0..count {
                let Some(lang) = read_str(&mut input) else { return false };
                let Some(val) = read_f32(&mut input) else { return false };
                probs.push((lang, val));
            }
            if !input.is_empty() {
                return false;
            }
            routing.route_among(&probs, &current, live != 0)
        }
        _ => return false,
    };
    let Some(r) = route else {
        out[0] = 0;
        return true;
    };
    let mut at = 1usize;
    let send_candidates = op <= 2;
    let send_variants = op <= 1;
    let ok = write_str(out, &mut at, &r.key)
        && (!send_candidates || write_strs(out, &mut at, &r.candidates))
        && write_strs(out, &mut at, &r.languages)
        && (!send_variants
            || (write_u32(out, &mut at, r.variants.len())
                && r.variants.iter().all(|(k, v)| write_str(out, &mut at, k) && write_str(out, &mut at, v))));
    if !ok {
        return false;
    }
    out[0] = 1;
    true
}

pub fn run_policy(op: u64, mut input: &[u8], out: &mut [u8]) -> bool {
    if out.is_empty() {
        return false;
    }
    match op {
        0 => {
            let (Some(a), Some(b), Some(c), Some(d), Some(e)) = (
                read_u8(&mut input),
                read_u8(&mut input),
                read_u8(&mut input),
                read_u8(&mut input),
                read_u8(&mut input),
            ) else {
                return false;
            };
            if !input.is_empty() {
                return false;
            }
            out[0] = u8::from(allows_download(a != 0, b != 0, c != 0, d != 0, e != 0));
            true
        }
        1 => {
            let Some(has_since) = read_u8(&mut input) else { return false };
            let Some(since) = read_f64(&mut input) else { return false };
            let Some(has_in_proc) = read_u8(&mut input) else { return false };
            let Some(in_proc) = read_f64(&mut input) else { return false };
            let Some(cached_age) = read_f64(&mut input) else { return false };
            let Some(flags) = read_u8(&mut input) else { return false };
            if !input.is_empty() {
                return false;
            }
            out[0] = u8::from(should_refresh(
                (has_since != 0).then_some(since),
                (has_in_proc != 0).then_some(in_proc),
                cached_age,
                (flags & 1) != 0,
                (flags & 2) != 0,
                (flags & 4) != 0,
            ));
            true
        }
        _ => false,
    }
}

pub fn run_codes(op: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match op {
        0 => {
            let id = std::str::from_utf8(input).ok()?;
            let mut out = Vec::new();
            match language_code(id) {
                Some(code) => {
                    out.push(1);
                    push_str(&mut out, &code)?;
                }
                None => out.push(0),
            }
            Some(out)
        }
        1 => {
            let codes = read_strs(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            let mut out = Vec::new();
            match labels(&codes) {
                Some(list) => {
                    out.push(1);
                    push_strs(&mut out, &list)?;
                }
                None => out.push(0),
            }
            Some(out)
        }
        2 => {
            let language = read_str(&mut input)?;
            let script = read_str(&mut input)?;
            let codes = read_strs(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            let list = ordered(language, &codes, script);
            let mut out = Vec::new();
            push_strs(&mut out, &list)?;
            Some(out)
        }
        3 => {
            let lang_scripts = read_pairs(&mut input)?;
            let codes = read_strs(&mut input)?;
            let variants = read_pairs(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            let langs: Vec<&str> = lang_scripts.iter().map(|&(l, _)| l).collect();
            let list = resolve(&langs, &codes, &variants, |lang| {
                lang_scripts
                    .iter()
                    .find(|&&(l, _)| l == lang)
                    .map(|&(_, s)| s.to_owned())
                    .unwrap_or_default()
            });
            let mut out = Vec::new();
            push_strs(&mut out, &list)?;
            Some(out)
        }
        _ => None,
    })
}

pub fn run_verdict(_: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let speech_seconds = read_f64(&mut input)?;
        let has_min = read_u8(&mut input)? != 0;
        let min_val = read_f32(&mut input)?;
        let has_prev = read_u8(&mut input)? != 0;
        let prev = if has_prev { Some(read_str(&mut input)?) } else { None };
        let count = read_u32(&mut input)?;
        if count > input.len() / 8 {
            return None;
        }
        let mut probs = Vec::with_capacity(count);
        for _ in 0..count {
            let lang = read_str(&mut input)?;
            let val = read_f32(&mut input)?;
            probs.push((lang, val));
        }
        if !input.is_empty() {
            return None;
        }
        let verdict = Verdict { probabilities: &probs, speech_seconds };
        let mut out = Vec::new();
        match verdict.language(has_min.then_some(min_val), prev) {
            Some(lang) => {
                out.push(1);
                push_str(&mut out, lang)?;
            }
            None => out.push(0),
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes_of(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        let kept = loom_bridge::find::<Vec<u8>>(id)?;
        Some((*kept).clone())
    }

    #[test]
    fn runs_policy_and_codes() {
        let mut out = [0u8; 1];
        assert!(run_policy(0, &[1, 0, 1, 0, 0], &mut out));
        assert_eq!(out[0], 1);
        assert!(run_policy(0, &[1, 0, 1, 1, 0], &mut out));
        assert_eq!(out[0], 0);
        let code = bytes_of(run_codes(0, b"nb-NO")).unwrap();
        assert_eq!(code[0], 1);
        assert_eq!(&code[5..], b"no");
    }
}
