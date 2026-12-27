#[allow(dead_code)]
mod corpus;

use telegram_markdown_article::{Message, article};

#[test]
fn every_limit_is_kept_from_both_sides() {
    let is_accepted = |message: &[u8]| {
        Message::read(message).is_some_and(|message| article(&message, |link| Some(link.into())).is_some())
    };
    for limit in corpus::limits::limits() {
        assert!(is_accepted(&limit.within), "{} within", limit.name);
        assert!(!is_accepted(&limit.beyond), "{} beyond", limit.name);
    }
}
