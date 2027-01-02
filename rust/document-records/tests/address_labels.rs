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

#[test]
fn android_custom_types_show_the_label_without_the_extension_prefix() {
    let data = b"BEGIN:VCARD\r\nVERSION:2.1\r\nFN:Sam\r\n\
        TEL;X-Studio:123\r\nTEL;X-X-Ray:456\r\nTEL;X-:789\r\n\
        EMAIL;x-Studio:sam@example.org\r\nADR;X-Depot:;;Main St;York;;;UK\r\n\
        item1.EMAIL;X-Work:other@example.org\r\nitem1.X-ABLabel:X-Team\r\n\
        ADR;X-OTHER:;;Main St;York;;;UK\r\nEND:VCARD\r\n\
        BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Pat\r\nTEL;TYPE=X-Ray:123\r\nEND:VCARD\r\n";
    let parsed = cards(data).unwrap();
    let labels: Vec<_> = parsed[0].fields.iter().filter_map(|field| field.label.as_deref()).collect();
    assert_eq!(labels, ["Studio", "X-Ray", "X-", "Studio", "X-Team", "Depot", "_$!<Other>!$_"]);
    assert_eq!(parsed[1].fields[0].label.as_deref(), Some("X-Ray"));
}
