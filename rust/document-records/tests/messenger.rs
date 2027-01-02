use telegram_document_records::cards;

#[test]
fn apple_contacts_messenger_names_are_decoded_once_before_matching() {
    let data = b"BEGIN:VCARD\r\nVERSION:3.0\r\nN:;Alice;;;\r\nFN:Alice\r\n\
        X-JABBER;type=HOME;type=pref:alice+tag@example.org/Work Mac\r\n\
        IMPP;X-SERVICE-TYPE=Jabber;type=HOME;type=pref:xmpp:alice+tag@example.org/Work%20Mac\r\n\
        IMPP;X-SERVICE-TYPE=Skype;type=WORK:skype:Alice%20Smith\r\n\
        IMPP;X-SERVICE-TYPE=Matrix;type=HOME:x-apple:Zo%C3%AB%2520\r\nEND:VCARD\r\n";
    let contacts = cards(data).unwrap();
    let names = contacts[0].fields.iter().map(|field| field.value.as_ref()).collect::<Vec<_>>();
    assert_eq!(names, ["alice+tag@example.org/Work Mac", "Alice Smith", "Zoë%20"]);
}

#[test]
fn messenger_schemes_of_impp_addresses_get_the_service_name() {
    let data = b"BEGIN:VCARD\r\nVERSION:4.0\r\nFN:Alice\r\n\
        IMPP:icq:123456\r\nIMPP:gtalk:alice@gmail.com\r\nIMPP:msnim:alice@example.org\r\n\
        IMPP:ymsgr:alice_y\r\nIMPP:qq:7654321\r\nEND:VCARD\r\n";
    let contacts = cards(data).unwrap();
    let fields = contacts[0].fields.iter().map(|field| (field.label.as_deref(), field.value.as_ref())).collect::<Vec<_>>();
    assert_eq!(
        fields,
        [
            (Some("ICQ"), "123456"),
            (Some("GoogleTalk"), "alice@gmail.com"),
            (Some("MSN"), "alice@example.org"),
            (Some("Yahoo"), "alice_y"),
            (Some("QQ"), "7654321"),
        ]
    );
}

fn check_pair(field: &str, service: &str, scheme: &str) {
    let data = format!(
        "BEGIN:VCARD\r\nVERSION:3.0\r\nN:;Alice;;;\r\nFN:Alice\r\n{field};type=HOME;type=pref:Alice Smith\r\n\
         IMPP;X-SERVICE-TYPE={service};type=HOME;type=pref:{scheme}:Alice%20Smith\r\nEND:VCARD\r\n"
    );
    let contacts = cards(data.as_bytes()).unwrap();
    let names = contacts[0].fields.iter().map(|field| field.value.as_ref()).collect::<Vec<_>>();
    assert_eq!(names, ["Alice Smith"], "{service}");
}

#[test]
fn aim_matches_the_plain_aim_field() {
    check_pair("X-AIM", "AIM", "aim");
}

#[test]
fn aim_matches_the_plain_icq_field() {
    check_pair("X-ICQ", "ICQ", "aim");
}

#[test]
fn msnim_matches_the_plain_msn_field() {
    check_pair("X-MSN", "MSN", "msnim");
}

#[test]
fn ymsgr_matches_the_plain_yahoo_field() {
    check_pair("X-YAHOO", "Yahoo", "ymsgr");
}

#[test]
fn evolution_writes_gadu_gadu_and_groupwise_addresses() {
    let data = b"BEGIN:VCARD\r\nVERSION:3.0\r\nN:;Alice;;;\r\nFN:Alice\r\n\
        X-GADUGADU;TYPE=HOME:12345678\r\nX-GROUPWISE;TYPE=WORK:alice@example.org\r\nEND:VCARD\r\n";
    let contacts = cards(data).unwrap();
    let fields = contacts[0].fields.iter().map(|field| (field.label.as_deref(), field.value.as_ref())).collect::<Vec<_>>();
    assert_eq!(fields, [(Some("GaduGadu"), "12345678"), (Some("GroupWise"), "alice@example.org")]);
}

#[test]
fn android_contacts_write_google_talk_with_a_space_and_netmeeting() {
    let data = b"BEGIN:VCARD\r\nVERSION:2.1\r\nN:;Alice;;;\r\nFN:Alice\r\n\
        X-GOOGLE TALK;HOME:alice@gmail.com\r\nX-NETMEETING;WORK:alice@example.org\r\nEND:VCARD\r\n";
    let contacts = cards(data).unwrap();
    let fields = contacts[0].fields.iter().map(|field| (field.label.as_deref(), field.value.as_ref())).collect::<Vec<_>>();
    assert_eq!(
        fields,
        [(Some("GoogleTalk"), "alice@gmail.com"), (Some("NetMeeting"), "alice@example.org")]
    );
}

#[test]
fn kaddressbook_keeps_messaging_addresses_and_does_not_repeat_google_talk() {
    for version in ["3.0", "4.0"] {
        let data = format!(
            "BEGIN:VCARD\r\nVERSION:{version}\r\nFN:Alice\r\n\
             X-IRC:alice_irc\r\nX-GTALK:alice@example.org\r\nX-SMS:+12025550123\r\n\
             X-MEANWHILE:alice_work\r\nIMPP:gtalk:alice@example.org\r\n\
             X-IRC-NOTE:private note\r\nX-SKYPE:alice_s\r\nEND:VCARD\r\n"
        );
        let contacts = cards(data.as_bytes()).unwrap();
        let fields = contacts[0].fields.iter().map(|field| (field.label.as_deref(), field.value.as_ref())).collect::<Vec<_>>();
        assert_eq!(fields, [
            (Some("IRC"), "alice_irc"),
            (Some("GoogleTalk"), "alice@example.org"),
            (Some("SMS"), "+12025550123"),
            (Some("Meanwhile"), "alice_work"),
            (Some("Skype"), "alice_s"),
        ]);
    }
}

#[test]
fn twitter_matrix_outlook_and_android_sip_addresses_are_kept() {
    let data = b"BEGIN:VCARD\r\nVERSION:3.0\r\nN:;Alice;;;\r\nFN:Alice\r\n\
        X-TWITTER;TYPE=HOME:alice_t\r\nX-MATRIX;TYPE=HOME:@alice:example.org\r\n\
        X-MS-IMADDRESS:alice@example.com\r\nX-SIP;HOME:alice@sip.example.net\r\n\
        IMPP:matrix:@bob:example.org\r\nIMPP:sip:bob@sip.example.net\r\nEND:VCARD\r\n";
    let contacts = cards(data).unwrap();
    let fields = contacts[0].fields.iter().map(|field| (field.label.as_deref(), field.value.as_ref())).collect::<Vec<_>>();
    assert_eq!(
        fields,
        [
            (Some("Twitter"), "alice_t"),
            (Some("Matrix"), "@alice:example.org"),
            (Some("IM"), "alice@example.com"),
            (Some("SIP"), "alice@sip.example.net"),
            (Some("Matrix"), "@bob:example.org"),
            (Some("SIP"), "bob@sip.example.net"),
        ]
    );
}
