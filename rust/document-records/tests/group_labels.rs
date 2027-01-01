use telegram_document_records::cards;

#[test]
fn group_names_ignore_case_but_labels_keep_their_spelling() {
    let data = b"BEGIN:VCARD\r\nVERSION:4.0\r\nFN:Sam\r\n\
        item1.EMAIL:sam@example.org\r\nITEM2.EMAIL:other@example.org\r\n\
        item2.X-ABLabel:Home\r\nITEM1.X-ABLabel:Studio A\r\nEND:VCARD\r\n";
    let contacts = cards(data).unwrap();
    let fields = &contacts[0].fields;
    assert_eq!(fields[0].label.as_deref(), Some("Studio A"));
    assert_eq!(fields[1].label.as_deref(), Some("Home"));
}
