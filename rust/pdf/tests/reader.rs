use std::cell::Cell;
use telegram_pdf::{
    Dict, File, Lexer, MAX_INPUT, MAX_PIXELS, Object, Reference, Unpack,
    budget::{Budget, MOST_HELD, PAGE_WORK, nearest, product, whole},
};

const SIMPLE:&[u8]=b"%PDF-1.5\n1 0 obj<</Type/Catalog/Pages 2 0 R>>\n2 0 obj<</Type/Pages/Kids[3 0 R 2 0 R 3 0 R]/MediaBox[100 300 0 0]/Rotate -90/CropBox[10 5 90 600]/Resources<</F 9 0 R>>>>\n3 0 obj<</Type/Page/UserUnit 2/Contents 4 0 R>>\n4 7 obj<</Length 4 0 R>>stream \r\nabc\r\nendstream endobj";
const ROOT: &[u8] = b"%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n";

#[test]
fn inherited_boxes_resources_and_repaired_stream() {
    let mut file = File::open(SIMPLE).expect("repaired tree");
    assert_eq!(file.pages.len(), 1);
    assert_eq!(file.size(0), Some((590., 160.)));
    assert_eq!(file.size(1), None);
    let page = &file.pages[0];
    assert_eq!(page.turns, 3);
    assert!(page.dictionary.get("UserUnit").is_none());
    assert_eq!(page.resources.get("F").and_then(Object::reference), Some(Reference { number: 9, generation: 0 }));
    let contents = page.dictionary.get("Contents").cloned();
    let stream = file.stream(contents.as_ref()).expect("stream");
    assert_eq!(stream.reference.generation, 7);
    assert_eq!(&*file.plain(&stream), b"abc");
    assert_eq!(file.data(&stream).as_deref(), Some(b"abc".as_slice()));
}

#[test]
fn lexer_preserves_offsets_cost_and_limits() {
    let mut lex = Lexer::new(b"%x\r\n<</A 5 /#41[1 2 R (a(b)\\n\\053\\777) <e a 3> junk]>>", true);
    let Some(Object::Dictionary(d)) = lex.next() else { panic!() };
    assert_eq!(d.pairs().len(), 1);
    let Some(Object::Array(a)) = d.get("A") else { panic!() };
    assert_eq!(a[0].reference(), Some(Reference { number: 1, generation: 2 }));
    assert_eq!(a[1].string(), Some(&b"a(b)\n+\xff"[..]));
    assert_eq!(a[2].string(), Some(&[234, 48][..]));
    assert_eq!(a.len(), 3);
    assert_eq!(lex.made, 11);
    let huge = [b"/".as_slice(), &vec![b'x'; 1 << 20], b" ", &[b'y'; 300]].concat();
    let mut lex = Lexer::new(&huge, true);
    assert_eq!(lex.next().and_then(|o| o.name().map(str::len)), Some(128));
    assert_eq!(lex.next().and_then(|o| o.word().map(str::len)), Some(64));
    let deep = [&[b'['; 65][..], b"1", &[b']'; 65]].concat();
    assert!(Lexer::new(&deep, true).next().is_none());
    let mut lex = Lexer::new(b"(123456789012345678901234)", true);
    assert!(lex.next().is_some());
    assert_eq!(lex.made, 2);
}

#[test]
fn a_dictionary_opened_twice_keeps_its_keys_and_stream() {
    let data =
        b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>endobj\n2 0 obj <<\n<<\n/Length 3>>stream\nabc\nendstream endobj\n";
    let mut file = File::open(data).unwrap();
    let Object::Stream(stream) = file.load(2) else { panic!("stream") };
    assert_eq!(&*stream.bytes, b"abc");
}

#[test]
fn reference_and_stream_cycles_terminate() {
    let mut data = ROOT.to_vec();
    data.extend_from_slice(b"2 0 obj<</Type/Page/Contents 3 0 R>>\n");
    for i in 3..2000 {
        data.extend(format!("{i} 0 obj<</Length {} 0 R>>stream\nx\nendstream endobj\n", i + 1).as_bytes())
    }
    data.extend_from_slice(b"2000 0 obj 2001 0 R\n2001 0 obj 2000 0 R");
    let mut file = File::open(&data).expect("long chain");
    let Object::Stream(stream) = file.load(3) else { panic!() };
    assert_eq!(&*stream.bytes, b"x");
    assert!(matches!(file.resolve(Some(&Object::Reference(Reference { number: 2000, generation: 9 }))), Object::Null));
}

#[test]
fn a_page_listed_twice_is_shown_twice_when_the_tree_counts_it() {
    let mut data = ROOT.to_vec();
    data.extend_from_slice(b"2 0 obj<</Type/Pages/Count 5/Kids[3 0 R 3 0 R 2 0 R 4 0 R]>>endobj\n");
    data.extend_from_slice(b"3 0 obj<</Type/Page/MediaBox[0 0 10 20]>>endobj\n");
    data.extend_from_slice(b"4 0 obj<</Type/Pages/Kids[5 0 R 4 0 R 3 0 R 5 0 R]>>endobj\n");
    data.extend_from_slice(b"5 0 obj<</Type/Page/MediaBox[0 0 30 40]>>endobj\n");
    let file = File::open(&data).expect("repeated pages");
    let sizes: Vec<_> = (0..file.pages.len()).filter_map(|index| file.size(index)).collect();
    assert_eq!(sizes, [(10., 20.), (10., 20.), (30., 40.), (10., 20.), (30., 40.)]);
}

#[test]
fn sizes_arithmetic_and_memory_guards() {
    assert_eq!(MAX_INPUT, 64 << 20);
    assert_eq!(MAX_PIXELS, 1 << 24);
    assert!(File::open(&vec![0; MAX_INPUT + 1]).is_none());
    assert_eq!(product(&[16, 16, 4], 1024), Some(1024));
    assert_eq!(product(&[usize::MAX, 2], usize::MAX), None);
    assert_eq!(product(&[10, 11], 109), None);
    assert_eq!(whole(-3.9, -3, 3), Some(-3));
    assert_eq!(whole(f64::INFINITY, -3, 3), None);
    assert_eq!(nearest(f64::NAN, -5, 9), -5);
    assert_eq!(nearest(99., -5, 9), 9);
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    assert!(!budget.take(MOST_HELD + 1));
    let hold = budget.hold(MOST_HELD).expect("fits");
    assert!(budget.hold(1).is_none());
    assert!(budget.hold(usize::MAX).is_none());
    drop(hold);
    assert!(budget.hold(1).is_some());
    assert!(budget.take(MOST_HELD));
    assert!(!budget.take(1));
    assert!(!budget.charge(usize::MAX, usize::MAX));
    assert!(!budget.stopped());
}

#[test]
fn cancellation_has_the_same_cadence() {
    let calls = Cell::new(0);
    let cancel = || {
        calls.set(calls.get() + 1);
        calls.get() == 2
    };
    let mut budget = Budget::new(PAGE_WORK, &cancel);
    assert!(budget.spend(1));
    assert!(budget.spend((1 << 22) - 1));
    assert!(!budget.spend(1));
    assert!(budget.stopped());
    assert!(!budget.spend(0));
    assert_eq!(calls.get(), 2);
    assert!(File::with_options(SIMPLE, &|| true, &()).is_none());
}

#[test]
fn malformed_streams_charge_the_full_scan() {
    let mut input = b"%PDF-1.7\n".to_vec();
    for i in 1..=30000 {
        input.extend(format!("{i} 0 obj<<>>stream\nx endobj\n").as_bytes())
    }
    let calls = Cell::new(0);
    let cancel = || {
        calls.set(calls.get() + 1);
        calls.get() >= 20
    };
    assert!(File::with_options(&input, &cancel, &()).is_none());
    assert_eq!(calls.get(), 20);
}

#[test]
fn limits_on_pages_and_numeric_lists() {
    let mut input = ROOT.to_vec();
    input.extend_from_slice(b"2 0 obj<</Kids[");
    input.extend(b"<<>>".repeat(100_001));
    input.extend_from_slice(b"]>>\n3 0 obj[");
    input.extend(b"7 ".repeat(65537));
    input.extend_from_slice(b"]");
    let mut file = File::open(&input).expect("direct pages");
    assert_eq!(file.pages.len(), 100000);
    let list = file.load(3);
    assert_eq!(file.numbers(Some(&list)).map(|v| v.len()), Some(65536));
}

#[test]
fn decoded_bytes_are_charged_and_limited() {
    struct Expand;
    impl Unpack for Expand {
        fn unpack(
            &self,
            filter: &str,
            input: &[u8],
            _: &Dict<'_>,
            limit: usize,
            _: &mut Budget<'_>,
        ) -> Option<Vec<u8>> {
            assert_eq!(filter, "FlateDecode");
            assert_eq!(input, b"X");
            assert!(limit <= 256 << 20);
            Some(vec![0; 4096])
        }
    }
    let mut data = SIMPLE.to_vec();
    data.extend_from_slice(b"\n5 0 obj<</Length 1/Filter/FlateDecode>>stream\nX\nendstream endobj\n6 0 obj<</Filter[/Crypt /Crypt /Crypt /Crypt /Crypt /Crypt /Crypt /Crypt /Crypt]>>stream\nX\nendstream");
    let mut file = File::with_options(&data, &|| false, &Expand).expect("file");
    let Object::Stream(stream) = file.load(5) else { panic!() };
    let Object::Stream(many) = file.load(6) else { panic!() };
    assert!(file.data(&many).is_none());
    assert_eq!(file.data(&stream).map(|d| d.len()), Some(4096));
    assert_eq!(file.budget.data(), MOST_HELD - 4096);
    file.budget = Budget::new(PAGE_WORK, &|| false);
    assert!(file.budget.take(MOST_HELD - 4095));
    assert!(file.data(&stream).is_none());
}
#[test]
fn total_tokens_and_array_items_are_separate_limits() {
    let mut input = vec![b'['];
    input.extend(b"0 ".repeat((1 << 20) + 1));
    input.push(b']');
    assert!(Lexer::new(&input, true).next().is_none());
    for (references, limit) in [(true, 1 << 21), (false, 1 << 24)] {
        let mut lexer = Lexer::new(b"true false", references);
        lexer.made = limit - 1;
        assert!(matches!(lexer.next(), Some(Object::Bool(true))));
        assert!(lexer.next().is_none());
    }
}

#[test]
fn visited_nodes_and_retained_values_have_separate_caps() {
    let mut input = ROOT.to_vec();
    input.extend_from_slice(b"2 0 obj<</Kids[<<>> ");
    input.extend(b"2 0 R ".repeat(200_001));
    input.extend_from_slice(b"<<>>]>>");
    let file = File::open(&input).expect("first page");
    assert_eq!(file.pages.len(), 1);
    let mut input = ROOT.to_vec();
    input.extend_from_slice(b"2 0 obj<</Resources<</Values[");
    input.extend(b"0 ".repeat(4094));
    input.extend_from_slice(b"]>>/Kids[");
    input.extend(b"<<>>".repeat(1100));
    input.extend_from_slice(b"]>>");
    let file = File::open(&input).expect("shared resources");
    assert_eq!(file.pages.len(), 1024);
}

#[test]
fn header_offsets_depth_and_sparse_object_numbers_are_bounded() {
    let input = [&vec![b' '; 4091][..], SIMPLE].concat();
    assert!(File::open(&input).is_some());
    assert!(File::open(&[b" ".as_slice(), &input].concat()).is_none());
    let mut data = ROOT.to_vec();
    data.extend_from_slice(b"2 0 obj<</Kids[<<>> 3 0 R]>>\n");
    for n in 3..=70 {
        data.extend(format!("{n} 0 obj<</Kids[{} 0 R]>>\n", n + 1).as_bytes());
    }
    data.extend_from_slice(b"71 0 obj<</Type/Page>>\n999999999 0 obj 456\n");
    let mut file = File::open(&data).expect("first page");
    assert_eq!(file.pages.len(), 1);
    assert_eq!(file.load(999_999_999).integer(), Some(456));
    assert!(matches!(file.load(usize::MAX), Object::Null));
}

#[test]
fn object_resolution_stops_after_32_hops() {
    let mut data = SIMPLE.to_vec();
    for n in 10..42 {
        data.extend(format!("\n{n} 0 obj {} 0 R", n + 1).as_bytes())
    }
    data.extend_from_slice(b"\n42 0 obj 123");
    let mut file = File::open(&data).expect("chain");
    let reference = |number| Object::Reference(Reference { number, generation: 0 });
    assert_eq!(file.integer(Some(&reference(11))), None);
    assert_eq!(file.integer(Some(&reference(12))), Some(123));
}

#[test]
fn code_tables_and_glyph_suffixes() {
    use telegram_pdf::names::GLYPHS;
    assert_eq!(GLYPHS.scalar("A.alt"), Some('A'));
    assert_eq!(GLYPHS.scalar("u1F604"), Some('😄'));
    assert_eq!(GLYPHS.scalar("uniD800"), None);
    assert_eq!(GLYPHS.name('■'), Some("H18533"));
    assert_eq!(GLYPHS.placed(36), Some('A'));
    assert_eq!(GLYPHS.placed(usize::MAX), None);
}

#[test]
fn a_repair_while_a_pack_is_read_gives_the_pages_of_swift() {
    let order = b"%PDF-1.7\n1 0 obj<</Pages 2 0 R>>\nendobj\n2 0 obj<</Kids[7 0 R 8 0 R]>>\nendobj\n8 0 obj<</Type/Page/MediaBox[0 0 8 8]>>\nendobj\n5 0 obj<</N -1/First 9 0 R/Length 1>>stream\nx\nendstream\nendobj\n9 0 obj 1\nendobj\n8 0 obj<</Kids[<<>><<>><<>>]>>\nendobj\n99 0 obj<</W[1 4 1]/Index[1 2 5 1 7 3]/Root 1 0 R/Length 36>>stream\n\x01\x00\x00\x00\x09\x00\x01\x00\x00\x00(\x00\x01\x00\x00\x00|\x00\x02\x00\x00\x00\x05\x00\x01\x00\x00\x00M\x00\x01\x00\x00\x00\xbe\x00\nendstreamendobj\nstartxref\n242\n%%EOF";
    let nested = b"%PDF-1.7\n1 0 obj<</Pages 2 0 R>>\nendobj\n2 0 obj<</Kids[7 0 R 8 0 R]>>\nendobj\n8 0 obj<</Type/Page/MediaBox[0 0 8 8]>>\nendobj\n5 0 obj<</N 99999999/First 4/Length 9 0 R>>stream\nx\nendstream\nendobj\n9 0 obj 1\nendobj\n5 0 obj<</Type/ObjStm/N 1/First 4/Length 36>>stream\n7 0 <</Type/Page/MediaBox[0 0 7 7]>>\nendstream\nendobj\n99 0 obj<</W[1 4 1]/Index[1 2 5 1 7 3]/Root 1 0 R/Length 36>>stream\n\x01\x00\x00\x00\x09\x00\x01\x00\x00\x00(\x00\x01\x00\x00\x00|\x00\x02\x00\x00\x00\x05\x00\x01\x00\x00\x00M\x00\x01\x00\x00\x00\xc4\x00\nendstreamendobj\nstartxref\n316\n%%EOF";
    assert_eq!(File::open(order).map(|file| file.pages.len()), Some(3));
    assert_eq!(File::open(nested).map(|file| file.pages.len()), Some(1));
}

#[test]
fn repair_finds_object_and_trailer_across_block_edges() {
    for padding in 0..64 {
        let mut bytes = ROOT.to_vec();
        bytes.resize(bytes.len() + 96 + padding, b'x');
        bytes.extend(b">2 0 obj<</Kids[3 0 R]>>endobj\n3 0 obj<</MediaBox[0 0 42 21]>>endobj");
        bytes.extend([b'x'; 96]);
        bytes.extend(b"\ntrailer<</Root 1 0 R/Size 4>>");
        let file = File::open(&bytes).unwrap();
        assert_eq!(file.size(0), Some((42., 21.)));
        assert_eq!(file.trailer["Size"].integer(), Some(4));
    }
}

#[test]
fn blanks_read_again_and_again_use_up_the_budget() {
    let (streams, blanks) = (100, 100_000);
    let mut spaces = ROOT.to_vec();
    let kids: String = (3..3 + streams).map(|n| format!("{n} 0 R ")).collect();
    spaces.extend(format!("2 0 obj<</Kids[{kids}]>>endobj\n").as_bytes());
    let row = "0000003 0 obj<</Length 000000000>>stream\n".len();
    let end = streams * row + 1;
    for n in 0..streams {
        spaces.extend(format!("{:07} 0 obj<</Length {:09}>>stream\n", n + 3, end - (n + 1) * row).as_bytes());
    }
    spaces.push(b'x');
    spaces.extend(vec![b' '; blanks]);
    spaces.extend_from_slice(b"endstream endobj\ntrailer<</Root 1 0 R>>\n");

    let head: String = (0..streams).map(|n| format!("{} 0 ", 10 + n)).collect();
    let mut pack = ROOT.to_vec();
    let length = head.len() + 2 + blanks;
    pack.extend(
        format!(
            "2 0 obj<<>>endobj\n3 0 obj<</Type/ObjStm/N {streams}/First {}/Length {length}>>stream\n{head}5 ",
            head.len()
        )
        .as_bytes(),
    );
    pack.extend(vec![b' '; blanks]);
    pack.extend_from_slice(b"\nendstream endobj\ntrailer<</Root 1 0 R>>\n");

    for data in [spaces, pack] {
        let mut file = File::open(&data).expect("file");
        for number in 3..200 {
            file.load(number);
        }
        assert!((1 << 27) + data.len() * 12 - file.budget.left() > streams * blanks);
    }
}

#[test]
fn a_long_name_is_cut_and_the_next_token_follows() {
    let head = "a".repeat(127);
    let tail = "a".repeat(1 << 20);
    let cases = [
        (format!("{head}#42#43{tail}"), format!("{head}B")),
        (format!("{head}x#42rest"), format!("{head}x")),
        (format!("{head}#C3#A9"), format!("{head}\u{fffd}")),
    ];
    for (body, expected) in cases {
        let bytes = format!("/{body} 1");
        let mut lexer = Lexer::new(bytes.as_bytes(), true);
        assert_eq!(lexer.next().and_then(|o| o.name().map(str::to_owned)), Some(expected));
        assert_eq!(lexer.next().and_then(|o| o.integer()), Some(1));
    }
}
