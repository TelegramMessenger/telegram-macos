use telegram_document_records::cards;

#[test]
fn a_note_mentioning_quoted_printable_does_not_absorb_the_next_field() {
    let data = b"BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Sam\r\n\
        NOTE:Quoted-printable escapes =\r\nTEL:123\r\n\
        TITLE:Quoted-printable =\r\nEMAIL:sam@example.org\r\nEND:VCARD\r\n";
    let cards = cards(data).unwrap();
    let values: Vec<_> = cards[0].fields.iter().map(|field| field.value.as_ref()).collect();
    assert_eq!(values, ["123", "sam@example.org"]);
    assert_eq!(cards[0].job_title, "Quoted-printable =");
}

#[test]
fn a_folded_encoding_and_a_bare_encoding_still_allow_soft_breaks() {
    let data = b"BEGIN:VCARD\r\nVERSION:2.1\r\nFN:Sam\r\n\
        TITLE;ENCODING=\r\n QUOTED-PRINTABLE:Co=\r\nordinator\r\n\
        ORG;QUOTED-PRINTABLE:Exam=\r\nple\r\nEND:VCARD\r\n";
    let cards = cards(data).unwrap();
    assert_eq!(cards[0].job_title, "Coordinator");
    assert_eq!(cards[0].organization, "Example");
}
