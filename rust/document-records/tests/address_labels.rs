use telegram_document_records::cards;

#[test]
fn a_formatted_postal_address_does_not_replace_the_address_type() {
    let data = b"BEGIN:VCARD\r\nVERSION:4.0\r\nFN:Sam\r\n\
        ADR;TYPE=home;LABEL=\"1 Main St: Flat 2\":;;1 Main St;York;;;UK\r\n\
        ADR;LABEL=\"Office; West\";TYPE=work:;;Office;London;;;UK\r\n\
        ADR;LABEL=Depot:;;Depot;;;;\r\nEND:VCARD\r\n";
    let cards = cards(data).unwrap();
    let fields = &cards[0].fields;
    assert_eq!(fields[0].label.as_deref(), Some("_$!<Home>!$_"));
    assert_eq!(fields[0].value, "1 Main St\nYork\nUK");
    assert_eq!(fields[1].label.as_deref(), Some("_$!<Work>!$_"));
    assert_eq!(fields[2].label.as_deref(), Some(""));
}
