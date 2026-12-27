use telegram_message_search::{Batch, Message, Search, words};

#[test]
fn words_across_separators_of_different_widths() {
    for separator in [",", "¡", "—", "🙂", "🥝.. "] {
        let text = format!("a{separator}Я{separator}猫{separator}9");
        assert!(words(&text).eq(["a", "Я", "猫", "9"]));
        assert!(words(&format!("{separator}{text}{separator}")).eq(["a", "Я", "猫", "9"]));
        assert_eq!(words(separator).next(), None);
    }
}

#[test]
fn repeated_query_counts_whole_words_in_each_message() {
    let texts = ["cat🙂Cat", "cat—dog", "cats cat"];
    let buffer = texts.concat();
    let mut start = 0;
    let messages = texts.map(|text| {
        let end = start + text.len();
        let message = Message { text: start..end, ..Message::default() };
        start = end;
        message
    });
    let batch = Batch::new(&buffer, &messages).unwrap();
    let page = batch.search(&Search { query: "cat CAT", ..Search::default() });
    assert_eq!(page.terms, ["cat"]);
    assert_eq!(page.hits.len(), 3);
    assert_eq!(page.hits[0].index, 0);
    assert!(page.hits[0].score > page.hits[1].score);
    assert_eq!(page.hits[1].score, page.hits[2].score);
}
