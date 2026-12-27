use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_html_preview::{has_markup, is_widget, summarize};

pub fn plain_text(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| Some(summarize(input).text.into_bytes()))
}

pub fn widget(_: u64, input: &[u8], _: &mut [u8]) -> bool {
    is_widget(input)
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
        if !text.ends_with("state: 0 }") {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        Some(find::<Vec<u8>>(id)?.as_ref().clone())
    }

    #[test]
    fn preview_helpers_match_expectations() {
        let html = b"<div class='widget'>One &amp; <b>two</b></div>";
        assert_eq!(answer_bytes(plain_text(0, html)).unwrap(), b"One & two");
        assert!(widget(0, html, &mut []));
        assert!(markup(0, html, &mut []));
        assert!(!widget(0, b"plain", &mut []));
        assert!(!markup(0, b"plain", &mut []));
    }
}
