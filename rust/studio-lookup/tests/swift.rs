mod common;
use common::*;
use telegram_studio_lookup::*;

#[test]
fn recorded_replies() {
    let names: Vec<_> = (0..31).map(|i| i.to_string()).collect();
    let catalog = entries(&names[..24]);
    let index = lookup(&catalog);
    let lines = include_str!("swift.txt");
    assert_eq!(lines.lines().count(), 400);
    for line in lines.lines() {
        let (n, want) = line.split_once(" => ").unwrap();
        assert_eq!(answer(&names, &index, n.parse().unwrap()), want, "case {n}");
    }
}

#[test]
fn card_field_order_and_content() {
    let card = [
        ("z", Field::Bool(true)),
        ("name", Field::Text("👩‍💻 שלום e\u{301}\r\n")),
        ("kind", Field::Text("demo")),
        ("points", Field::List(&["a", "b"])),
        ("records", Field::Record(&[("Q", "q"), ("P", "p")])),
        ("a", Field::Text("end")),
    ];
    assert_eq!(
        card_text(&card).unwrap(),
        "kind: demo\nname: 👩‍💻 שלום e\u{301}\r\n\nrecords P: {p}\nrecords Q: {q}\npoints: a, b\na: end\nz: true"
    );
    assert_eq!(card_text(&[card[0], card[0]]), Err(Refusal::DuplicateField));
    assert_eq!(card_text(&[("é", Field::Bool(true))]), Err(Refusal::TextComparison));
    assert_eq!(card_text(&[]).unwrap(), "");
}

#[test]
fn section_indexes_fields_and_uses_the_first_known_shape() {
    use Sample::*;
    let names = ["id".to_string()];
    let mut rows = entries(&names);
    let e = &mut rows[0];
    e.sample = Some(List(&[Record(&[("body", Record(&[("id", String("message:12"))])), ("text", Null)])]));
    e.normal = "message";
    e.live = true;
    e.choices = &["one", "two"];
    let section = e.section(&[("Post", &["text", "body"]), ("Again", &["body", "text"]), ("Body", &["id"])]).unwrap();
    assert_eq!(section.keywords, "message one two");
    assert_eq!(section.prior, 1.05);
    assert_eq!(section.title, "demo");
    assert_eq!(
        section.text,
        "name: demo\nreturns: [Post]\nrecords Body: {id: MessageID}\nrecords Post: {body: Body, text?}\nFields: body id text"
    );
    let mut records = Records::new(&[]);
    assert_eq!(records.shape(Record(&[("a", Record(&[("b", Record(&[]))]))])).unwrap(), "{a: {b: {…}}}");
    assert_eq!(records.shape(Record(&[("a", Int), ("a", Double)])), Err(Refusal::DuplicateField));
    assert_eq!(records.shape(List(&[])).unwrap(), "[]");
    for (sample, text) in [
        (String("media:b"), "MediaID"),
        (String("x"), "String"),
        (Spans, "Text"),
        (Bool, "Bool"),
        (Null, "nil"),
        (Double, "Double"),
        (Int, "Int"),
    ] {
        assert_eq!(records.shape(sample).unwrap(), text);
    }
}

#[test]
fn an_excerpt_ends_at_punctuation_followed_by_a_space() {
    let text = "  At 1.5 points!  Why? Next.";
    assert_eq!(first_sentences(text, 0).unwrap(), "");
    assert_eq!(first_sentences(text, 1).unwrap(), "At 1.5 points!");
    assert_eq!(first_sentences(text, 2).unwrap(), "At 1.5 points! Why?");
    assert_eq!(first_sentences("\tYes?\tNo. ", 1).unwrap(), "Yes?\tNo.");
    assert_eq!(first_sentences("A. é", 1), Err(Refusal::TextComparison));
}

#[test]
fn parameters_and_examples() {
    let mut needs = Ids::default();
    needs.require("peerId", true, false);
    needs.require("peerId", false, true);
    needs.require("messageId", false, false);
    assert!(needs.message && !needs.peer);
    let p = Parameter { name: "kind", kind: "String", choices: &["a", "b"], nullable: true, omittable: true };
    assert_eq!(signature("api", &[p]), "api([kind: \"a\"|\"b\"?])");
    assert_eq!(
        read_use("api.chats.", "state data = f(\"peer:2:42\", \"message:2:42:0:7\")"),
        "state chats = f(context.peerId, context.messageId)"
    );
    assert_eq!(first_sentences(" A.  B? C", 2).unwrap(), "A. B?");
    assert_eq!(first_sentences("ق", 1), Err(Refusal::TextComparison));
    assert_eq!(images_line(&[("a", "icon", &["x", "y"])], 32), "Image(a) icon [x|y]; at most 32 px.");
}

#[test]
fn empty_and_document_budget() {
    let index = lookup(&[]);
    let long = "🧪".repeat(65536);
    let reply = index.reply(&long, &[], &[], |_| panic!()).unwrap();
    assert!(reply.none.unwrap().contains(&long));
    assert!(reply.read.is_none());
    let doc = Hit { id: "doc", score: -0.0, parts: &[], title: "t", text: "é", excerpt: "e" };
    for (used, full) in [(5798, true), (5799, false), (usize::MAX, false)] {
        let r = index
            .reply("", &[], std::slice::from_ref(&doc), |r| {
                assert_eq!(r.docs[0].bytes, 2);
                used
            })
            .unwrap();
        assert_eq!(r.docs[0].text.is_some(), full);
        assert_eq!(r.read, Some("read"));
    }
}

#[test]
fn phrase_validation_keeps_the_first_match_and_empty_coverage_rules() {
    let names: Vec<_> = (0..24).map(|i| i.to_string()).collect();
    let mut catalog = entries(&names);
    let entry = &mut catalog[0];
    let other = [Term { text: "é", phrase: true }];
    entry.covers = &[];
    assert_eq!(entry.covered(&other), Ok(false));
    entry.covers = &[&["photo"], &["é"]];
    assert_eq!(entry.covered(&[Term { text: "photo", phrase: true }]), Ok(true));
    assert_eq!(entry.covered(&other), Err(Refusal::TextComparison));
    assert_eq!(entry.covered(&[]), Err(Refusal::TextComparison));
}

#[test]
fn ties_duplicates_and_invalid_rows() {
    let names = vec!["x".into(), "y".into(), "x".into()];
    let mut rows = entries(&names);
    for e in &mut rows {
        e.bucket = Bucket::Data
    }
    let index = lookup(&rows);
    assert!(std::ptr::eq(index.entry("x").unwrap().unwrap(), &rows[0]));
    let mut list = hits(&names, &[[0.0; 3]; 2], 0);
    list[0].score = -0.0;
    list[1].score = 0.0;
    let r = index.reply("", &terms(1), &list, |_| 0).unwrap();
    assert_eq!(r.matches[0].entry.id, "x");
    assert!(matches!(index.reply("", &[], &list, |_| 0), Err(Refusal::PartCount)));
    for score in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -1.0] {
        list[0].score = score;
        assert!(matches!(index.reply("", &terms(1), &list, |_| 0), Err(Refusal::InvalidScore)));
    }
}

#[test]
fn ranking_reuses_scores_but_resets_weights_between_buckets() {
    let names = ["a", "b", "c", "d", "e", "f"].map(str::to_owned);
    let mut rows = entries(&names);
    for (i, e) in rows.iter_mut().enumerate() {
        e.bucket = if i < 3 { Bucket::Data } else { Bucket::Other };
    }
    let index = lookup(&rows);
    let x = [100.0, 0.0, 0.0];
    let y = [0.0, 100.0, 0.0];
    let parts = [x, x, y, x, y, [0.0, 0.0, 100.0]];
    let mut list = hits(&names, &parts, 0);
    for hit in &mut list {
        hit.score = 100.0;
    }
    let reply = index.reply("", &terms(1), &list, |_| 0).unwrap();
    assert_eq!(reply.matches.iter().map(|m| m.entry.id).collect::<Vec<_>>(), ["a", "c", "b", "d", "e"]);
}

#[test]
fn only_retained_candidates_must_have_finite_weighted_scores() {
    let names = ["a", "b"].map(str::to_owned);
    let mut rows = entries(&names);
    for e in &mut rows {
        e.bucket = Bucket::Data;
    }
    let index = lookup(&rows);
    let mut list = hits(&names, &[[f64::MAX; 3], [0.0; 3]], 0);
    let reply = index.reply("", &terms(1), &list, |_| 0).unwrap();
    assert_eq!(reply.matches.len(), 1);
    assert_eq!(reply.matches[0].entry.id, "b");
    list[0].score = list[1].score;
    assert!(matches!(index.reply("", &terms(1), &list, |_| 0), Err(Refusal::InvalidScore)));
}

#[test]
fn parameter_choices_preserve_empty_values_and_the_cutoff() {
    let show = |choices: &[&str]| {
        signature("f", &[Parameter { name: "v", kind: "String", choices, nullable: true, omittable: true }])
    };
    assert_eq!(show(&["red", "", "green"]), "f([v: \"red\"|\"\"|\"green\"?])");
    assert_eq!(show(&["x"; 14]).matches('"').count(), 28);
    assert_eq!(show(&["x"; 15]), "f([v: String?])");
    assert_eq!(show(&[]), "f([v: String?])");
}
