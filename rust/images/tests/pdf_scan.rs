use std::thread;
use telegram_images::pdf_scan::{self, Filter, PdfStreamScan, Structure};

fn on_small_stack(work: impl FnOnce() + Send + 'static) {
    thread::Builder::new().stack_size(512 * 1024).spawn(work).unwrap().join().unwrap();
}

#[test]
fn pdf_scan_finds_structures_and_hides_filters() {
    let data = b"1 0 obj\n<< /Type /XRef /Length 3 /Filter /FlateDecode >>\nstream\nabc\nendstream\nendobj\n\
                 2 0 obj\n<< /Length 3 /Filter /FlateDecode >>\nstream\nabc\nendstream\nendobj\n";
    let scan = PdfStreamScan::parse(data).unwrap();
    assert_eq!(scan.structures.len(), 1);
    assert_eq!(scan.structures[0].filter, Filter::Flate);
    assert_eq!(scan.structures[0].length, Some(3));
    let mut hidden = data.to_vec();
    scan.hide(&mut hidden);
    assert_eq!(hidden.windows(6).filter(|window| window == b"FilteX").count(), 1);
    assert!(scan.hides(0..data.len()));
    assert!(!scan.hides(0..10));
    assert!(pdf_scan::hides_filter(&hidden));
}

#[test]
fn pdf_scan_numbers_do_not_overflow() {
    for (length, fits) in [
        ("99999999999999999999", false),
        ("-99999999999999999999", false),
        ("9223372036854775807", true),
        ("-9223372036854775808", true),
        ("9223372036854775808", false),
    ] {
        let data = format!("1 0 obj\n<< /Length {length} /Type /XRef >>\nstream\nabc\nendstream\n");
        let scan = PdfStreamScan::parse(data.as_bytes()).unwrap();
        let structure = scan.structures[0];
        assert_eq!(structure.length.is_some(), fits);
        let _ = pdf_scan::encoded_bytes(structure, data.as_bytes());
    }
}

#[test]
fn pdf_scan_deepest_nesting_on_a_small_stack() {
    on_small_stack(|| {
        for depth in [10, 100_000, 3_000_000] {
            let mut data = b"1 0 obj\n".to_vec();
            data.extend(b"<<".repeat(depth));
            data.extend(b">>".repeat(depth));
            data.extend(b"\nstream\nabc");
            let scan = PdfStreamScan::parse(&data).unwrap();
            assert!(scan.structures.is_empty());
            let mut broken = b"1 0 obj\n".to_vec();
            broken.extend(b"[<<".repeat(depth));
            broken.extend(b">>\nstream\nabc");
            assert!(PdfStreamScan::parse(&broken).is_none());
        }
    });
}

#[test]
fn pdf_scan_work_follows_the_input() {
    on_small_stack(|| {
        let lookalike = b"stream".repeat(1 << 20);
        let scan = PdfStreamScan::parse(&lookalike).unwrap();
        assert!(scan.structures.is_empty());
        let spaced = b"x\n  stream  ".repeat(1 << 18);
        assert!(PdfStreamScan::parse(&spaced).unwrap().structures.is_empty());
        let names = b"1 0 obj\n<< /Filter /FlateDecode >>\nstream\nabc\nendstream\n".repeat(1 << 14);
        let scan = PdfStreamScan::parse(&names).unwrap();
        let mut hidden = names.clone();
        scan.hide(&mut hidden);
        assert_eq!(hidden.windows(6).filter(|window| window == b"FilteX").count(), 1 << 14);
    });
}

#[test]
fn pdf_scan_finds_the_keyword_at_every_offset() {
    for padding in 0..100 {
        let mut data = b"1 0 obj\n<< /Length 3 /Filter /FlateDecode >>".to_vec();
        data.extend(std::iter::repeat_n(b' ', padding));
        data.extend_from_slice(b"\nstream\nabc");
        let scan = PdfStreamScan::parse(&data).unwrap();
        assert!(scan.hides(0..data.len()), "{padding}");
        let cut = data.len() - b"\nabc".len() - 1;
        assert!(!PdfStreamScan::parse(&data[..cut]).unwrap().hides(0..cut), "{padding}");
    }
}

#[test]
fn pdf_scan_xref_filter_forms() {
    for (filter, expected) in [
        ("", Filter::None),
        ("/Filter /FlateDecode", Filter::Flate),
        ("/Filter /Fl", Filter::Flate),
        ("/Filter /DCTDecode", Filter::Other),
        ("/Filter [/FlateDecode]", Filter::Flate),
        ("/Filter [/FlateDecode /FlateDecode]", Filter::Other),
        ("/Filter [/FlateDecode /DCTDecode]", Filter::Other),
        ("/Filter 2 0 R", Filter::Other),
        ("/Filter 2 0 R /Filter /FlateDecode", Filter::Other),
    ] {
        let text = format!("1 0 obj\n<< /Type /XRef {filter} >>\nstream\nabc\nendstream\nendobj\n");
        let scan = PdfStreamScan::parse(text.as_bytes()).unwrap();
        assert_eq!(scan.structures[0].filter, expected, "{filter}");
    }
}

#[test]
fn pdf_scan_object_stream_names_parameters_and_lengths() {
    for (dictionary, filter, length) in [
        ("/Type /ObjStm /Fi#6cter /FlateDecode", Filter::Other, None),
        ("/Type /ObjStm /Filter << /FlateDecode >>", Filter::Other, None),
        ("/Type /ObjStm /Filter /FlateDecode /DecodeParms 2 0 R", Filter::Other, None),
        ("/Type /ObjStm /Filter /FlateDecode /DP << /Columns 513 >>", Filter::Other, None),
        ("/Type /Obj#53tm /Length 3", Filter::None, Some(3)),
        ("/Type /ObjStm /Note ( /Filter /DCTDecode ) /Filter /FlateDecode % /Filter /DCTDecode\n", Filter::Flate, None),
        ("/Type /ObjStm /Length 12", Filter::None, Some(12)),
        ("/Type /ObjStm /Length 2 0 R", Filter::None, None),
        ("/Type /ObjStm /Length /Unknown", Filter::None, None),
    ] {
        let text = format!("1 0 obj\n<< {dictionary} >>\nstream\nabc\nendstream\nendobj\n");
        let scan = PdfStreamScan::parse(text.as_bytes()).unwrap();
        let first = &scan.structures[0];
        assert_eq!((first.filter, first.length), (filter, length), "{dictionary}");
    }
}

#[test]
fn pdf_scan_distinguishes_malformed_objects_from_non_streams() {
    for text in [
        "<< /Length 3 >>\nstream\nabc",
        "1 0 obj\n<< /Length 3 >>\nstream abc",
        "1 0 obj\n<< /Length 3 >>\nstream\tabc",
        "1 0 obj\n< /Length 3 >>\nstream\nabc",
        "1 0 obj\n<< /Length (abc >>\nstream\nabc",
    ] {
        assert!(PdfStreamScan::parse(text.as_bytes()).is_none(), "{text:?}");
    }
    for text in [
        "1 0 obj\n<< /Length 3 >>\nstream",
        "1 0 obj\n<< /Length 3 >>\nstream\nabc",
        "1 0 obj\n<< /Length 3 >\nstream\nabc",
        "plain stream text",
    ] {
        assert!(PdfStreamScan::parse(text.as_bytes()).unwrap().structures.is_empty(), "{text:?}");
    }
}

fn object(dictionary: &str, body: &str, line_ending: &str) -> Vec<u8> {
    format!("1 0 obj\n<< {dictionary} >>\nstream{line_ending}{body}\nendstream\nendobj\n").into_bytes()
}

fn structure(dictionary: &str) -> Structure {
    PdfStreamScan::parse(&object(dictionary, "abc", "\n")).unwrap().structures[0]
}

fn hidden(data: &[u8]) -> Vec<u8> {
    let mut hidden = data.to_vec();
    PdfStreamScan::parse(data).unwrap().hide(&mut hidden);
    hidden
}

fn renamed(text: &str) -> Vec<u8> {
    text.replace("/Filter", "/FilteX").into_bytes()
}

fn position(data: &[u8], word: &[u8]) -> usize {
    data.windows(word.len()).position(|window| window == word).unwrap()
}

#[test]
fn ordinary_stream_leaves_bytes_unchanged() {
    let data = object("/Length 3", "abc", "\n");
    let scan = PdfStreamScan::parse(&data).unwrap();
    assert_eq!(hidden(&data), data);
    assert!(scan.structures.is_empty());
    assert!(!pdf_scan::hides_filter(&data));
    assert!(!scan.hides(0..data.len()));
}

#[test]
fn direct_flate_name_is_hidden_in_place() {
    let data = object("/Length 3 /Filter /FlateDecode", "abc", "\n");
    let scan = PdfStreamScan::parse(&data).unwrap();
    assert_eq!(hidden(&data), renamed(std::str::from_utf8(&data).unwrap()));
    assert!(!pdf_scan::hides_filter(&data));
    assert!(pdf_scan::hides_filter(&hidden(&data)));
    let name = position(&data, b"/Filter") + 1;
    assert!(scan.hides(name..name + 6));
    assert!(!scan.hides(0..name));
    assert!(!scan.hides(name + 6..data.len()));
}

#[test]
fn object_stream_structure_keeps_filter_kind_length_and_body_start() {
    for line_ending in ["\n", "\r\n", "\r"] {
        let data = object("/Type /ObjStm /Length 3 /Filter /FlateDecode", "abc", line_ending);
        let structure = PdfStreamScan::parse(&data).unwrap().structures[0];
        assert_eq!(structure.start, position(&data, b"stream") + 6 + line_ending.len(), "{line_ending:?}");
        assert_eq!((structure.filter, structure.length), (Filter::Flate, Some(3)), "{line_ending:?}");
        assert_eq!(hidden(&data)[structure.start], b'a', "{line_ending:?}");
    }
}

#[test]
fn multiple_indirect_escaped_nested_and_unknown_filters_are_other() {
    for (filter, expected) in [
        ("", Filter::None),
        ("/Filter /FlateDecode", Filter::Flate),
        ("/Filter /Fl", Filter::Flate),
        ("/Filter /DCTDecode", Filter::Other),
        ("/Filter [/FlateDecode]", Filter::Flate),
        ("/Filter [/FlateDecode /FlateDecode]", Filter::Other),
        ("/Filter [/FlateDecode /DCTDecode]", Filter::Other),
        ("/Filter 2 0 R", Filter::Other),
        ("/Filter 2 0 R /Filter /FlateDecode", Filter::Other),
    ] {
        assert_eq!(structure(&format!("/Type /XRef {filter}")).filter, expected, "{filter}");
    }
    for filter in [
        "/Fi#6cter /FlateDecode",
        "/Filter << /FlateDecode >>",
        "/Filter /FlateDecode /DecodeParms 2 0 R",
        "/Filter /FlateDecode /DP << /Columns 513 >>",
    ] {
        assert_eq!(structure(&format!("/Type /ObjStm {filter}")).filter, Filter::Other, "{filter}");
    }
}

#[test]
fn escaped_structure_names_are_recognized() {
    let value = structure("/Type /Obj#53tm /Length 3");
    assert_eq!((value.filter, value.length), (Filter::None, Some(3)));
}

#[test]
fn filter_tokens_inside_strings_and_comments_do_not_count() {
    let value = structure("/Type /ObjStm /Note ( /Filter /DCTDecode ) /Filter /FlateDecode % /Filter /DCTDecode\n");
    assert_eq!(value.filter, Filter::Flate);
}

#[test]
fn lengths_come_only_from_single_direct_numbers() {
    assert_eq!(structure("/Type /ObjStm /Length 12").length, Some(12));
    assert_eq!(structure("/Type /ObjStm /Length 2 0 R").length, None);
    assert_eq!(structure("/Type /ObjStm /Length /Unknown").length, None);
}

#[test]
fn encoded_bytes_use_declared_length_and_stream_terminator() {
    let data = object("/Type /ObjStm /Length 2", "abcdef", "\n");
    let structure = PdfStreamScan::parse(&data).unwrap().structures[0];
    assert_eq!(pdf_scan::encoded_bytes(structure, &data), 7);
    let open = b"1 0 obj\n<< /Type /ObjStm /Length 500 >>\nstream\nabc";
    let structure = PdfStreamScan::parse(open).unwrap().structures[0];
    assert_eq!(pdf_scan::encoded_bytes(structure, open), open.len() - structure.start);
}

#[test]
fn malformed_objects_are_rejected() {
    for text in [
        "<< /Length 3 >>\nstream\nabc",
        "1 0 obj\n<< /Length 3 >>\nstream abc",
        "1 0 obj\n<< /Length 3 >>\nstream\tabc",
        "1 0 obj\n< /Length 3 >>\nstream\nabc",
        "1 0 obj\n<< /Length (abc >>\nstream\nabc",
    ] {
        assert!(PdfStreamScan::parse(text.as_bytes()).is_none(), "{text}");
    }
}

#[test]
fn bytes_that_do_not_form_stream_syntax_are_ignored() {
    for text in [
        "1 0 obj\n<< /Length 3 >>\nstream",
        "1 0 obj\n<< /Length 3 >>\nstream\nabc",
        "1 0 obj\n<< /Length 3 >\nstream\nabc",
        "plain stream text",
    ] {
        assert!(PdfStreamScan::parse(text.as_bytes()).unwrap().structures.is_empty(), "{text}");
    }
}

#[test]
fn stream_tokens_inside_bodies_do_not_start_dictionaries() {
    let data = object("/Length 20 /Filter /FlateDecode", "abc stream xyz", "\n");
    assert!(hidden(&data).windows(7).any(|window| window == b"/FilteX"));
    assert!(PdfStreamScan::parse(&data).unwrap().structures.is_empty());
}

#[test]
fn stream_keyword_is_found_at_every_distance() {
    for before in 0..13 {
        for after in 0..13 {
            let (spaces, body) = (" ".repeat(before), "x".repeat(after));
            let text = format!(
                "1 0 obj\n<< /Filter /Fl >>{spaces}stream\n{body}\nendstream\nendobj\n\
                 2 0 obj\n<< /Filter /DCTDecode >>\nstream\nabc\nendstream\nendobj\n"
            );
            assert_eq!(hidden(text.as_bytes()), renamed(&text), "{text}");
        }
    }
}

#[test]
fn parts_of_the_keyword_before_it_do_not_hide_it() {
    for part in [
        "s",
        "st",
        "str",
        "stre",
        "strea",
        "stream",
        "tream",
        "eam",
        "am",
        "m",
        "sst",
        "strstr",
        "streastrea",
        "ssssss",
        "mmmmmm",
        "Stream",
        "stxeam",
        "strexm",
        "xtream",
        "\u{e9}m",
    ] {
        for space in 0..6 {
            let spaces = " ".repeat(space);
            let text = format!("1 0 obj\n<< /Filter /Fl >> %{spaces}{part}\nstream\n{part}\nendstream\nendobj\n");
            assert_eq!(hidden(text.as_bytes()), renamed(&text), "{text}");
        }
    }
}

#[test]
fn words_like_the_keyword_do_not_start_streams() {
    for word in ["xtream", "sxream", "stxeam", "strxam", "strexm", "streax", "Stream", "system", "stream"] {
        for space in 0..6 {
            let spaces = " ".repeat(space);
            let text = format!("{spaces}1 0 obj\n<< /Filter /Fl >>\n{word}\nabc\nendstream\nendobj\n");
            let expected = if word == "stream" { renamed(&text) } else { text.clone().into_bytes() };
            assert_eq!(hidden(text.as_bytes()), expected, "{text}");
        }
    }
}

#[test]
fn every_stream_of_a_document_is_read() {
    let (mut text, mut expected) = ("%PDF-1.5\n".to_owned(), Vec::new());
    for index in 1..=40 {
        let kind = if index % 3 == 0 { "/Type /ObjStm " } else { "" };
        text += &format!("{index} 0 obj\n<< {kind}/Length {index} /Filter /FlateDecode >>\r\nstream\r\n");
        if index % 3 == 0 {
            expected.push((text.len(), Filter::Flate, Some(index)));
        }
        text += &"stream ".repeat(index as usize % 5);
        text += "\r\nendstream\r\nendobj\r\n";
    }
    let scan = PdfStreamScan::parse(text.as_bytes()).unwrap();
    let found: Vec<_> = scan.structures.iter().map(|value| (value.start, value.filter, value.length)).collect();
    assert_eq!(found, expected);
    let hidden = hidden(text.as_bytes());
    assert_eq!(hidden.iter().filter(|&&byte| byte == b'X').count(), 27);
    assert_eq!(hidden.len(), text.len());
}

#[test]
fn data_shorter_than_the_keyword_has_no_streams() {
    for text in ["", "m", "strea", "tream", "stream", "xstream"] {
        assert_eq!(hidden(text.as_bytes()), text.as_bytes(), "{text}");
        assert!(PdfStreamScan::parse(text.as_bytes()).unwrap().structures.is_empty(), "{text}");
    }
}

#[test]
fn hides_filter_and_endstream_match_across_block_boundaries() {
    for offset in 0..=100 {
        let mut data = vec![b'a'; offset + 12];
        assert!(!pdf_scan::hides_filter(&data), "{offset}");
        data[offset..offset + 6].copy_from_slice(b"FilteX");
        assert!(pdf_scan::hides_filter(&data), "{offset}");

        let mut body = vec![b'e'; 1 + offset + 16];
        let structure = Structure { start: 1, filter: Filter::Flate, length: Some(1) };
        assert_eq!(pdf_scan::encoded_bytes(structure, &body), body.len() - 1, "{offset}");
        body[1 + offset..1 + offset + 9].copy_from_slice(b"endstream");
        assert_eq!(pdf_scan::encoded_bytes(structure, &body), offset.max(1), "{offset}");
    }
    for pattern in [b"FFFFFF", b"FixteX", b"FiltaX"] {
        let mut data = pattern.repeat(20);
        assert!(!pdf_scan::hides_filter(&data));
        data.extend_from_slice(b"FilteX");
        assert!(pdf_scan::hides_filter(&data));
    }
    assert!(!pdf_scan::hides_filter(b""));
    assert!(!pdf_scan::hides_filter(b"Filte"));
    assert!(pdf_scan::hides_filter(b"FilteX"));
}
