use std::thread;
use telegram_images::pdf_scan::{self, Filter, PdfStreamScan};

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
