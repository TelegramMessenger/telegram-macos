use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_html_preview::{has_markup, summarize};
use telegram_html_widgets::markup::contains_body;

pub fn plain_text(_: u64, input: &[u8]) -> LoomBridgeAnswer {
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
        assert_eq!(answer_bytes(plain_text(0, html)).unwrap(), b"One & two\x01");
        assert!(markup(0, html, &mut []));
        assert_eq!(answer_bytes(plain_text(0, b"plain")).unwrap(), b"plain\0");
        assert_eq!(answer_bytes(plain_text(0, b"")).unwrap(), b"\0");
        assert_eq!(
            answer_bytes(plain_text(0, b"<BoDy>hi\0")).unwrap(),
            b"hi\0\x02"
        );
        assert_eq!(
            answer_bytes(plain_text(0, b"<body class='widget'>")).unwrap(),
            b"\x03"
        );
        assert!(!markup(0, b"plain", &mut []));
    }
}
