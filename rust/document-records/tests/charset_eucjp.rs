use telegram_document_records::cards;

#[test]
fn spellings_of_euc_jp_are_read() {
    for charset in ["EUC-JP", "EUCJP", "EUC_JP", "X-EUC-JP", "UJIS", "CSEUCPKDFMTJAPANESE"] {
        let data = format!(
            "BEGIN:VCARD\r\nVERSION:2.1\r\nN:;Alice;;;\r\nFN:Alice\r\n\
             ORG;CHARSET={charset};ENCODING=QUOTED-PRINTABLE:=BB=B3=C5=C4\r\nEND:VCARD\r\n"
        );
        let contacts = cards(data.as_bytes()).unwrap();
        assert_eq!(contacts[0].organization, "山田", "{charset}");
    }
}
