use telegram_document_records::{FieldKind, cards, contact, limits::CONTACT_FIELDS_OF_A_KIND};

#[test]
fn evolution_calendar_and_web_addresses_are_links_in_card_order() {
    let data = b"BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Sam\r\n\
        URL:https://example.org/\r\nCALURI:https://example.org/work.ics\r\n\
        item1.CALURI:https://example.org/team.ics\r\nitem1.X-ABLabel:Team\r\n\
        FBURL:https://example.org/busy.ifb\r\nX-EVOLUTION-BLOG-URL:https://example.org/blog\r\n\
        X-EVOLUTION-VIDEO-URL:https://example.org/room;id=2\r\n\
        CALURI:\r\nFBURL:https://\r\nX-EVOLUTION-BLOG-URL-NOTE:https://example.org/note\r\nEND:VCARD\r\n";
    let parsed = cards(data).unwrap();
    let links: Vec<_> = parsed[0].of_kind(FieldKind::Link).collect();
    let values: Vec<_> = links.iter().map(|field| field.value.as_ref()).collect();
    assert_eq!(values, [
        "https://example.org/",
        "https://example.org/work.ics",
        "https://example.org/team.ics",
        "https://example.org/busy.ifb",
        "https://example.org/blog",
        "https://example.org/room;id=2",
    ]);
    assert_eq!(links[0].label.as_deref(), Some("_$!<HomePage>!$_"));
    assert_eq!(links[1].label.as_deref(), Some(""));
    assert_eq!(links[2].label.as_deref(), Some("Team"));
}

#[test]
fn calendar_links_count_toward_the_same_limit_as_homepages() {
    for count in [CONTACT_FIELDS_OF_A_KIND - 1, CONTACT_FIELDS_OF_A_KIND] {
        let urls = "URL:https://example.org/\r\n".repeat(count);
        let data = format!("BEGIN:VCARD\r\nVERSION:4.0\r\nFN:Sam\r\n{urls}CALURI:https://example.org/work.ics\r\nEND:VCARD\r\n");
        assert_eq!(contact(data.as_bytes(), |_| None).is_some(), count < CONTACT_FIELDS_OF_A_KIND);
    }
}

#[test]
fn a_calendar_request_address_is_a_link_in_card_order() {
    let data = b"BEGIN:VCARD\r\nVERSION:4.0\r\nFN:Sam\r\nURL:https://example.org/\r\n\
        CALADRURI:https://example.org/invite\r\nitem1.CALADRURI;PREF=1:http://example.org/team\r\n\
        item1.X-ABLabel:Team\r\nCALADRURI:mailto:sam@example.org\r\nCALADRURI:\r\nCALADRURI-NOTE:https://example.org/note\r\nEND:VCARD\r\n";
    let parsed = cards(data).unwrap();
    let links: Vec<_> = parsed[0].of_kind(FieldKind::Link).collect();
    let values: Vec<_> = links.iter().map(|field| field.value.as_ref()).collect();
    assert_eq!(values, ["http://example.org/team", "https://example.org/", "https://example.org/invite"]);
    assert_eq!(links[0].label.as_deref(), Some("Team"));
    assert_eq!(links[2].label.as_deref(), Some(""));
}
