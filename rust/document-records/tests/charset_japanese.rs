use telegram_document_records::cards;

#[test]
fn japanese_windows_and_kanji_names_of_shift_jis_are_read() {
    for charset in ["SHIFT_JIS", "MS_KANJI", "CSSHIFTJIS", "WINDOWS-31J", "CP932", "MS932", "X-SJIS"] {
        let data = format!(
            "BEGIN:VCARD\r\nVERSION:2.1\r\nN:;Alice;;;\r\nFN:Alice\r\n\
             ORG;CHARSET={charset};ENCODING=QUOTED-PRINTABLE:=8E=52=93=63\r\nEND:VCARD\r\n"
        );
        let contacts = cards(data.as_bytes()).unwrap();
        assert_eq!(contacts[0].organization, "山田", "{charset}");
    }
}
