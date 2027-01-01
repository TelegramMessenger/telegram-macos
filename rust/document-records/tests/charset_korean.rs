use telegram_document_records::cards;

#[test]
fn spellings_of_euc_kr_and_uhc_are_read() {
    for charset in ["EUC-KR", "EUCKR", "EUC_KR", "CP949", "MS949", "UHC", "KS_C_5601-1987"] {
        let data = format!(
            "BEGIN:VCARD\r\nVERSION:2.1\r\nN:;Alice;;;\r\nFN:Alice\r\n\
             ORG;CHARSET={charset};ENCODING=QUOTED-PRINTABLE:=C7=D1=B1=B9\r\nEND:VCARD\r\n"
        );
        let contacts = cards(data.as_bytes()).unwrap();
        assert_eq!(contacts[0].organization, "한국", "{charset}");
    }
}
