use telegram_document_records::cards;

#[test]
fn android_contacts_keeps_a_semicolon_inside_a_street_and_the_country_at_the_end() {
    let data = b"BEGIN:VCARD\r\nVERSION:2.1\r\nFN:Sam\r\n\
        ADR;HOME;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:;;=43=61=66=C3=A9=3B=20=32;=4C=79=6F=6E;;;=46=52\r\n\
        END:VCARD\r\n";
    let cards = cards(data).unwrap();
    assert_eq!(cards[0].fields[0].value, "Café; 2\nLyon\nFR");
}

#[test]
fn an_encoded_semicolon_does_not_move_the_given_name_to_the_middle() {
    let data = b"BEGIN:VCARD\r\nVERSION:2.1\r\n\
        N;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:=4C=C3=A9=61=3B=42;=53=61=6D;;;\r\n\
        ADR;HOME:;;One\\; Two;York;;;UK\r\nEND:VCARD\r\n";
    let cards = cards(data).unwrap();
    assert_eq!(cards[0].family_name, "Léa;B");
    assert_eq!(cards[0].given_name, "Sam");
    assert_eq!(cards[0].fields[0].value, "One; Two\nYork\nUK");
}

#[test]
fn android_contacts_keeps_the_backslash_in_a_house_number() {
    let data = b"BEGIN:VCARD\r\nVERSION:2.1\r\nFN:Sam\r\nTEL;CELL:+12025550123\r\n\
        ADR;HOME;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:;;=31=32=5C=33;=C5=81=C3=B3=64=C5=BA;;;\r\n\
        END:VCARD\r\n";
    let cards = cards(data).unwrap();
    assert_eq!(cards[0].fields[1].value, "12\\3\nŁódź");
}

#[test]
fn a_name_encoded_as_one_value_still_splits_at_its_encoded_separators() {
    let data = b"BEGIN:VCARD\r\nVERSION:2.1\r\n\
        N;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:=4C=C3=A9=61=3B=53=61=6D=3B=3B=3B\r\nEND:VCARD\r\n";
    let cards = cards(data).unwrap();
    assert_eq!(cards[0].family_name, "Léa");
    assert_eq!(cards[0].given_name, "Sam");
}

#[test]
fn android_contacts_keeps_an_encoded_semicolon_inside_a_company_name() {
    let data = b"BEGIN:VCARD\r\nVERSION:2.1\r\nFN:Sam\r\nTEL;CELL:+12025550123\r\n\
        ORG;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:=41=63=6D=65=3B=20=43=6F;=53=61=6C=65=73\r\n\
        END:VCARD\r\n";
    let cards = cards(data).unwrap();
    assert_eq!(cards[0].organization, "Acme; Co");
}

#[test]
fn android_contacts_keeps_the_backslash_in_a_company_name() {
    let data = b"BEGIN:VCARD\r\nVERSION:2.1\r\nFN:Sam\r\nTEL;CELL:+12025550123\r\n\
        ORG;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:=41=5C=42=20=C5=81=C3=B3=64=C5=BA\r\n\
        END:VCARD\r\n";
    let cards = cards(data).unwrap();
    assert_eq!(cards[0].organization, "A\\B Łódź");
}

#[test]
fn android_job_titles_keep_literal_backslashes_before_letters() {
    let data = b"BEGIN:VCARD\r\nVERSION:2.1\r\nFN:Sam\r\n\
        TITLE;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:=43=61=66=C3=A9=5C=4E=6F=72=64=5C=32\r\nEND:VCARD\r\n\
        BEGIN:VCARD\r\nVERSION:2.1\r\nFN:Pat\r\nTITLE:Desk\\nNorth\r\nEND:VCARD\r\n\
        BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Lee\r\nTITLE:Desk\\\\North\r\nEND:VCARD\r\n";
    let parsed = cards(data).unwrap();
    assert_eq!(parsed[0].job_title, "Café\\Nord\\2");
    assert_eq!(parsed[1].job_title, "Desk\nNorth");
    assert_eq!(parsed[2].job_title, "Desk\\North");
}
