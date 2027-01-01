use telegram_document_records::cards;

#[test]
fn a_yearless_birthday_keeps_its_date_with_or_without_a_time() {
    for value in ["--0229", "--0229T120000Z", "--0229T233000-0500"] {
        let data = format!("BEGIN:VCARD\r\nVERSION:4.0\r\nFN:Sam\r\nBDAY:{value}\r\nEND:VCARD\r\n");
        let contacts = cards(data.as_bytes()).unwrap();
        let day = contacts[0].birthday.as_ref().unwrap();
        assert_eq!((day.year, day.month, day.day), (None, Some(2), Some(29)));
    }
}

#[test]
fn a_birthday_repeated_as_text_keeps_the_date() {
    let data = "BEGIN:VCARD\r\nVERSION:4.0\r\nFN:Sam\r\nBDAY;ALTID=1:20160801\r\nBDAY;ALTID=1;VALUE=text:2016-08-01\r\nEND:VCARD\r\n";
    let contacts = cards(data.as_bytes()).unwrap();
    let day = contacts[0].birthday.as_ref().unwrap();
    assert_eq!((day.year, day.month, day.day), (Some(2016), Some(8), Some(1)));
}
