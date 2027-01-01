use telegram_document_records::cards;

#[test]
fn baltic_vietnamese_and_thai_windows_character_sets_are_read() {
    for (charset, bytes, name) in [
        ("Windows-1257", "=D0=61=72=FB=6E=61=73", "Šarūnas"),
        ("cp1257", "=D0=61=72=FB=6E=61=73", "Šarūnas"),
        ("windows-1258", "=D0=E3=6E=67", "Đăng"),
        ("CP1258", "=D0=E3=6E=67", "Đăng"),
        ("windows-874", "=CA=C1=AA=D2=C2", "สมชาย"),
        ("CP874", "=CA=C1=AA=D2=C2", "สมชาย"),
    ] {
        let data = format!(
            "BEGIN:VCARD\r\nVERSION:2.1\r\nN:;Alice;;;\r\nFN:Alice\r\n\
             ORG;CHARSET={charset};ENCODING=QUOTED-PRINTABLE:{bytes}\r\nEND:VCARD\r\n"
        );
        let contacts = cards(data.as_bytes()).unwrap();
        assert_eq!(contacts[0].organization, name, "{charset}");
    }
}
