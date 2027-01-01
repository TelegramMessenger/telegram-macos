use telegram_document_records::*;

#[test]
fn a_phone_written_as_an_address_is_the_number() {
    let card = b"BEGIN:VCARD\r\nVERSION:4.0\r\nN:Example;Alice;;;\r\nTEL;VALUE=uri;TYPE=cell:tel:+1-415-555-0101\r\nTEL;VALUE=uri:TEL:+14155550102;ext=7\r\nTEL;VALUE=uri:tel:\r\nTEL:+14155550103\r\nTEL:911\r\nEND:VCARD\r\n";
    let expected = ["+1-415-555-0101", "+14155550102;ext=7", "+14155550103", "911"];
    let values = |contact: &Contact| contact.fields.iter().map(|field| field.value.to_string()).collect::<Vec<_>>();
    let mut formatted = Vec::new();
    let opened = contact(card, |number| {
        formatted.push(number.to_owned());
        Some(number.to_owned())
    });
    assert_eq!(values(&opened.unwrap()), expected);
    assert_eq!(formatted, expected);
    assert_eq!(values(&cards(card).unwrap()[0]), expected);
}
