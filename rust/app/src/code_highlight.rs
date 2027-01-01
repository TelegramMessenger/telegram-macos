use code_highlight::{Request, Tokenizer, normalized_language};
use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::{Mutex, PoisonError};

struct Highlighter {
    grammars: Vec<u8>,
    tokenizer: Mutex<Option<Tokenizer>>,
}

pub fn open(_: u64, grammars: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let grammars = grammars.to_vec();
            let tokenizer = Mutex::new(Some(Tokenizer::new(grammars.clone())?));
            Some(Highlighter { grammars, tokenizer })
        },
    )
}

pub fn tokenize(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (&length, rest) = input.split_first()?;
        let (language, code) = rest.split_at_checked(usize::from(length))?;
        let language = std::str::from_utf8(language).ok()?;
        let code = std::str::from_utf8(code).ok()?;
        let held = find::<Highlighter>(id)?;
        let mut place = held.tokenizer.lock().unwrap_or_else(PoisonError::into_inner);
        let mut tokenizer = place.take().or_else(|| Tokenizer::new(held.grammars.clone()))?;
        let reply = tokenizer.tokenize(language, code);
        *place = Some(tokenizer);
        reply
    })
}

pub fn request(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(request) = Request::parse(input) else { return false };
    let [language, end, code] = output else { return false };
    *end = 1 + input[0];
    *language = *end - request.language.len() as u8;
    *code = (input.len() - request.code.len()) as u8;
    true
}

pub fn language(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(name) = str::from_utf8(input).ok().and_then(normalized_language) else { return false };
    if name.len() >= output.len() {
        return false;
    }
    output[..name.len()].copy_from_slice(name.as_bytes());
    output[name.len()] = 0;
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::helper_rules::rules;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn request_fields_and_reply_checks_match_swift() {
        let mut name = [0; 65];
        assert!(language(0, b"DiFf-C++", &mut name));
        assert_eq!(&name[..9], b"diff-cpp\0");
        assert!(!language(0, b"", &mut name));
        assert!(!language(0, b"swift", &mut [0; 5]));
        let packet = Request::new("aЖ🐻b", "swift").unwrap().payload();
        let mut bounds = [0; 3];
        assert!(request(0, &packet, &mut bounds));
        assert_eq!(bounds, [1, 6, 10]);
        let valid = |payload: &[u8], reply: &[u8]| {
            let mut bounds = [0; 3];
            request(0, payload, &mut bounds) && {
                let code = &payload[usize::from(bounds[2])..];
                rules(0, &[&[3][..], &(code.len() as u32).to_le_bytes(), code, reply].concat()).state == 0
            }
        };
        assert!(valid(&Request::new("", "swift").unwrap().payload(), &[]));
        for cut in 0..packet.len() {
            assert!(!valid(&packet[..cut], &[]));
        }
        let mut damaged = packet.clone();
        damaged[6] += 1;
        assert!(!valid(&damaged, &[]));
        damaged = packet.clone();
        damaged[10] = 0xff;
        assert!(!valid(&damaged, &[]));
        let check = |words: &[u32]| valid(&packet, &words.iter().flat_map(|v| v.to_le_bytes()).collect::<Vec<_>>());
        assert!(check(&[0, 2, 1, 2, 2, 16, 4, 1, 31]));
        assert!(!valid(&packet, &[0; 11]));
        assert!(!valid(&packet, &[0; 13]));
        for row in [[0, 0, 1], [0, 3, 1], [3, 1, 1], [4, 2, 1], [0, 1, 0], [0, 1, 32], [1, u32::MAX, 1]] {
            assert!(!check(&row));
        }
        assert!(!check(&[0, 2, 1, 1, 1, 1]));
        assert!(!check(&[2, 2, 1, 0, 1, 1]));
        let marked = Request::new("\u{feff}🐻", "c").unwrap().payload();
        let pair = u32::from(cfg!(target_vendor = "apple"));
        let row = |start: u32| [start, 2, 1].map(u32::to_le_bytes).concat();
        assert!(valid(&marked, &row(pair)));
        assert!(!valid(&marked, &row(1 - pair)));
    }

    #[test]
    fn invalid_inputs_are_checked() {
        assert!(id(open(0, &[])).is_none());
        assert!(id(tokenize(u64::MAX, &[5, b's', b'w', b'i', b'f', b't'])).is_none());
        assert!(id(tokenize(0, &[])).is_none());
        assert!(id(tokenize(0, &[10, b'a'])).is_none());
        assert!(id(tokenize(0, &[1, 0xff])).is_none());
    }
}
