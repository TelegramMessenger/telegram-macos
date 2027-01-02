use telegram_document_records::cards;

#[test]
fn group_names_ignore_case_but_labels_keep_their_spelling() {
    let data = b"BEGIN:VCARD\r\nVERSION:4.0\r\nFN:Sam\r\n\
        item1.EMAIL:sam@example.org\r\nITEM2.EMAIL:other@example.org\r\n\
        item2.X-ABLabel:Home\r\nITEM1.X-ABLabel:Studio A\r\nEND:VCARD\r\n";
    let contacts = cards(data).unwrap();
    let fields = &contacts[0].fields;
    assert_eq!(fields[0].label.as_deref(), Some("Studio A"));
    assert_eq!(fields[1].label.as_deref(), Some("Home"));
}

#[test]
fn an_empty_structured_name_does_not_displace_the_formatted_name() {
    for names in ["FN:Alice Example", "FN:Alice Example\r\nN:;;;;", "N:;;;;\r\nFN:Alice Example"] {
        let data = format!("BEGIN:VCARD\r\nVERSION:3.0\r\n{names}\r\nTEL:1\r\nEND:VCARD\r\n");
        let parsed = cards(data.as_bytes()).unwrap();
        assert_eq!(parsed[0].given_name, "Alice");
        assert_eq!(parsed[0].family_name, "Example");
    }
}

#[test]
fn marks_in_graphemes_and_quoted_parameters_do_not_split_fields() {
    let joined = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Пет;\u{301}ров;А\u{600};нна\u{37e}J;;\r\n\
                  ORG:a\\\u{301};b\r\nTITLE:c\\n\u{301}\\\\n\\\r\nTEL:1\r\nEND:VCARD\r\n";
    let parsed = cards(joined.as_bytes()).unwrap();
    let card = &parsed[0];
    assert_eq!(card.family_name, "Пет;\u{301}ров");
    assert_eq!(card.given_name, "А\u{600};нна");
    assert_eq!(card.middle_name, "J");
    assert_eq!(card.organization, "a\\\u{301}");
    assert_eq!(card.job_title, "cn\u{301}\\n");

    let quoted = "BEGIN:VCARD\r\nVERSION:3.0\r\nTITLE;X=\"a:b;c\":Lead: design\r\n\
                  item1.EMAIL;TYPE=\"home,work\":a@b.c\r\nitem1.X-ABLabel:Дача\r\nTEL\u{37e}TYPE=CELL:2\r\n\
                  TEL:1\r\nEND:VCARD\r\n";
    let parsed = cards(quoted.as_bytes()).unwrap();
    assert_eq!(parsed[0].job_title, "Lead: design");
    let labels: Vec<_> = parsed[0].fields.iter().map(|field| field.label.as_deref()).collect();
    assert_eq!(labels, [Some("_$!<Mobile>!$_"), Some(""), Some("Дача")]);
}
