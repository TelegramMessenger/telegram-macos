use code_highlight::{SUPPORTED, Tokenizer};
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
            Some(Highlighter {
                grammars,
                tokenizer,
            })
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
        let mut place = held
            .tokenizer
            .lock()
            .unwrap_or_else(PoisonError::into_inner);
        let mut tokenizer = place
            .take()
            .or_else(|| Tokenizer::new(held.grammars.clone()))?;
        let reply = tokenizer.tokenize(language, code);
        *place = Some(tokenizer);
        reply
    })
}

pub fn languages(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| input.is_empty().then(|| SUPPORTED.join("\n").into_bytes()))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    fn answer_bytes(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        Some(find::<Vec<u8>>(id(answer)?)?.as_ref().clone())
    }

    #[test]
    fn languages_and_invalid_inputs_are_checked() {
        let list = answer_bytes(languages(0, &[])).unwrap();
        assert!(std::str::from_utf8(&list).unwrap().lines().count() > 400);
        assert!(id(languages(0, &[1])).is_none());
        assert!(id(open(0, &[])).is_none());
        assert!(id(tokenize(u64::MAX, &[5, b's', b'w', b'i', b'f', b't'])).is_none());
        assert!(id(tokenize(0, &[])).is_none());
        assert!(id(tokenize(0, &[10, b'a'])).is_none());
        assert!(id(tokenize(0, &[1, 0xff])).is_none());
    }
}
