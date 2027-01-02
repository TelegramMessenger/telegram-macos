use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use telegram_html_preview::{has_markup, summarize};
use telegram_html_widgets::guard::Guard;
use telegram_html_widgets::heights::Sizes;
use telegram_html_widgets::markup::contains_body;
use telegram_html_widgets::store::Store;

pub fn rules(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    match id {
        0 => plain_text(input),
        u64::MAX if input == [1] => keep(|_| 0, || Some(Guard::default())),
        u64::MAX if input == [2] => keep(|_| 0, || Some(Sizes::default())),
        u64::MAX => keep(|_| 0, || Some(Store::default())),
        _ => bytes(|| {
            if let Some(store) = find::<Store>(id) {
                return store.run(input);
            }
            if let Some(sizes) = find::<Sizes>(id) {
                return sizes.run(input);
            }
            find::<Guard>(id)?.run(input)
        }),
    }
}

fn plain_text(input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let summary = summarize(input);
        let mut text = summary.text.into_bytes();
        text.push(u8::from(summary.widget) | (u8::from(contains_body(input)) << 1));
        Some(text)
    })
}

pub fn markup(_: u64, input: &[u8], _: &mut [u8]) -> bool {
    has_markup(input)
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answer_bytes(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        Some(find::<Vec<u8>>(id)?.as_ref().clone())
    }

    #[test]
    fn preview_helpers_match_expectations() {
        let html = b"<div class='widget'>One &amp; <b>two</b></div>";
        assert_eq!(answer_bytes(rules(0, html)).unwrap(), b"One & two\x01");
        assert!(markup(0, html, &mut []));
        assert_eq!(answer_bytes(rules(0, b"plain")).unwrap(), b"plain\0");
        assert_eq!(answer_bytes(rules(0, b"")).unwrap(), b"\0");
        assert_eq!(answer_bytes(rules(0, b"<BoDy>hi\0")).unwrap(), b"hi\0\x02");
        assert_eq!(
            answer_bytes(rules(0, b"<body class='widget'>")).unwrap(),
            b"\x03"
        );
        assert!(!markup(0, b"plain", &mut []));
    }

    #[test]
    fn a_kept_guard_answers_until_it_is_freed() {
        let guard = rules(u64::MAX, &[1]);
        assert_eq!(guard.state, 0);
        assert_eq!(answer_bytes(rules(guard.id, b"\x09chess")).unwrap(), b"\0");
        assert!(loom_bridge::loom_bridge_free(guard.id));
        assert!(answer_bytes(rules(guard.id, b"\x09chess")).is_none());
    }

    #[test]
    fn a_kept_store_answers_until_it_is_freed() {
        let store = rules(u64::MAX, &[0]);
        assert_eq!(store.state, 0);
        assert_eq!(answer_bytes(rules(store.id, &[6])).unwrap(), b"");
        assert!(answer_bytes(rules(store.id, &[0])).is_none());
        assert!(loom_bridge::loom_bridge_free(store.id));
        assert!(answer_bytes(rules(store.id, &[6])).is_none());
    }
}
