use telegram_document_records::cards;

#[test]
fn other_iso_8859_character_sets_of_contact_cards_are_read() {
    for (charset, bytes, name) in [
        ("ISO-8859-3", "=A1=61=6C=20=47=B1=61=72=67=B1=75=72", "Ħal Għargħur"),
        ("LATIN3", "=A1=61=6C=20=47=B1=61=72=67=B1=75=72", "Ħal Għargħur"),
        ("ISO-8859-4", "=AE=69=65=BE=69=72=62=61=73", "Žiežirbas"),
        ("iso8859-4", "=AE=69=65=BE=69=72=62=61=73", "Žiežirbas"),
        ("ISO-8859-6", "=E5=D1=CD=C8=C7", "مرحبا"),
        ("ISO-8859-8", "=F9=EC=E5=ED", "שלום"),
        ("ISO-8859-10", "=C5=73=65=20=53=F8=72=65=6E=73=65=6E", "Åse Sørensen"),
        ("ISO-8859-13", "=D0=61=72=FB=6E=61=73", "Šarūnas"),
        ("LATIN7", "=D0=61=72=FB=6E=61=73", "Šarūnas"),
        ("ISO-8859-14", "=D0=79=6E", "Ŵyn"),
        ("ISO-8859-16", "=AA=74=65=66=61=6E=20=42=72=E3=69=6C=E3", "Ștefan Brăilă"),
    ] {
        let data = format!(
            "BEGIN:VCARD\r\nVERSION:2.1\r\nN:;Alice;;;\r\nFN:Alice\r\n\
             ORG;CHARSET={charset};ENCODING=QUOTED-PRINTABLE:{bytes}\r\nEND:VCARD\r\n"
        );
        let contacts = cards(data.as_bytes()).unwrap();
        assert_eq!(contacts[0].organization, name, "{charset}");
    }
}
