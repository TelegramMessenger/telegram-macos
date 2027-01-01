use telegram_document_records::cards;

#[test]
fn windows_and_unix_names_of_gbk_and_gb2312_are_read() {
    for charset in ["GB2312", "CP936", "WINDOWS-936", "MS936", "X-GBK", "EUC-CN", "CSGB2312"] {
        let data = format!(
            "BEGIN:VCARD\r\nVERSION:2.1\r\nN:;Alice;;;\r\nFN:Alice\r\n\
             ORG;CHARSET={charset};ENCODING=QUOTED-PRINTABLE:=C4=E3=BA=C3\r\nEND:VCARD\r\n"
        );
        let contacts = cards(data.as_bytes()).unwrap();
        assert_eq!(contacts[0].organization, "你好", "{charset}");
    }
}
