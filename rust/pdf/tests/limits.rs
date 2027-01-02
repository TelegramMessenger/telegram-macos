#![forbid(unsafe_code)]

mod support;

use std::cell::Cell;
use support::{Blocks, GREEN, RED, check, file, hex_bytes, sample};
use telegram_pdf::Document;

const REST: &str = " 1 0 0 rg 30 0 10 20 re f";
const IMAGE: &str = "/XObject<</I 5 0 R>>";
const DRAW: &str = "q 20 0 0 20 0 0 cm /I Do Q";
const SHADING: &str = "/Shading<</S<</ShadingType 2/ColorSpace/DeviceGray/Coords[0 0 40 0]/Function 5 0 R>>>>";
const TYPE0_FONT: &str = "/Font<</F<</Subtype/Type0/BaseFont/T/Encoding 5 0 R/DescendantFonts[<</Subtype/CIDFontType2/BaseFont/T>>]>>>>";

fn check_rest(data: &[u8]) {
    check(data, &[(35, 10, RED)], 3);
}

fn check_work(data: &[u8], looks: usize) {
    let is_drawing = Cell::new(false);
    let count = Cell::new(0usize);
    let cancel = || {
        if is_drawing.get() {
            count.set(count.get() + 1);
        }
        count.get() >= looks
    };
    let mut document = Document::with_options(data, &cancel, &(), &Blocks).expect("document");
    is_drawing.set(true);
    assert!(document.pixels(0, 40, 20).is_none());
    assert_eq!(count.get(), looks);
}

fn big(value: u32) -> [u8; 4] {
    value.to_be_bytes()
}

fn scan(parts: &[(u8, Vec<u8>)]) -> Vec<u8> {
    let mut bytes = Vec::new();
    for (index, (kind, body)) in parts.iter().enumerate() {
        bytes.extend(big(index as u32));
        bytes.extend([*kind, 0, 1]);
        bytes.extend(big(body.len() as u32));
        bytes.extend_from_slice(body);
    }
    bytes
}

fn sheet(side: u32) -> (u8, Vec<u8>) {
    let mut body = Vec::with_capacity(19);
    body.extend(big(side));
    body.extend(big(side));
    body.extend([0; 11]);
    (48, body)
}

#[test]
fn large_numbers_in_colors_and_pictures() {
    let indexed = "/ColorSpace<</C[/Indexed/DeviceRGB 1<000000FFFFFF>]>>";
    for index in ["1000000000000000000000", "-1000000000000000000000", "9223372036854775807"] {
        check_rest(&file(&format!("/C cs {index} sc 0 0 20 20 re f{REST}"), indexed, "", &[], 40, 20, ""));
    }
    let flat = [("<</Subtype/Image/Width 1/Height 16/ColorSpace/DeviceGray/BitsPerComponent 8>>", Some([9u8; 16].as_slice()))];
    check_rest(&file(&format!("q 40 0 0 .00000000000000001 0 9.5 cm /I Do Q{REST}"), IMAGE, "", &flat, 40, 20, ""));
    for size in [
        "/Width 9223372036854775807/Height 9223372036854775807",
        "/Width 4294967296/Height 4294967296",
        "/Width -5/Height 5",
        "/Width 0/Height 1",
    ] {
        let header = format!("<</Subtype/Image{size}/ColorSpace/DeviceGray/BitsPerComponent 8>>");
        check_rest(&file(&format!("{DRAW}{REST}"), IMAGE, "", &[(&header, Some(&[0]))], 40, 20, ""));
    }
}

#[test]
fn large_numbers_in_patterns_and_functions() {
    let huge = format!("[.1 0 0 .1 1{} 0]", "0".repeat(308));
    let tiny = format!(".{}1", "0".repeat(299));
    for (step, matrix) in [("9", huge.as_str()), (tiny.as_str(), "[1 0 0 1 0 0]")] {
        let header = format!(
            "<</PatternType 1/PaintType 1/TilingType 1/BBox[0 0 9 9]/XStep {step}/YStep {step}/Resources<<>>/Matrix{matrix}>>"
        );
        check_rest(&file(
            &format!("/Pattern cs /P scn 0 0 20 20 re f /DeviceRGB cs{REST}"),
            "/Pattern<</P 5 0 R>>",
            "",
            &[(&header, Some(b"0 0 1 1 re f"))],
            40,
            20,
            "",
        ));
    }
    let sampled = "<</FunctionType 0/Domain[0 1 0 1 0 1 0 1 0 1]/Range[0 1]/BitsPerSample 1/Size[65536 65536 65536 65536 65536]>>";
    check_rest(&file(&format!("/S sh{REST}"), SHADING, "", &[(sampled, Some(&[0, 0, 0, 0]))], 40, 20, ""));
}

#[test]
fn large_numbers_in_fonts() {
    let text = format!("BT /F 20 Tf (A) Tj ET{REST}");
    let widths = "5 ".repeat(300);
    for number in ["9223372036854774784", "9223372036854775807", "-9223372036854775808"] {
        let simple = format!("/Font<</F<</Subtype/Type1/BaseFont/T/FirstChar {number}/Widths[{widths}]>>>>");
        check_rest(&file(&text, &simple, "", &[], 40, 20, ""));
        let cases = [
            (format!("/W[{number}[{widths}]]"), "/Identity-H", String::new()),
            (format!("/W[0 {number} 5]/W2[{number}[5 5 5]]"), "/Identity-V", String::new()),
            (String::new(), "/Identity-H", format!("1 beginbfrange {number} 9000000000000000000 [<0041>] endbfrange")),
            (
                String::new(),
                " 5 0 R",
                format!("1 begincodespacerange <0000> <FFFF> endcodespacerange 1 begincidrange <0000> <FFFF> {number} endcidrange"),
            ),
        ];
        for (keys, encoding, map) in cases {
            let font = format!(
                "/Font<</F<</Subtype/Type0/BaseFont/T/Encoding{encoding}/ToUnicode 5 0 R/DescendantFonts[<</Subtype/CIDFontType2/BaseFont/T{keys}>>]>>>>"
            );
            let data = file(&text, &font, "", &[("<<>>", Some(map.as_bytes()))], 40, 20, "");
            check_rest(&data);
            assert!(Document::open(&data, &Blocks).unwrap().text(0).is_some());
        }
    }
}

#[test]
fn large_numbers_in_the_table_of_objects() {
    let pad = vec![b' '; 200];
    for number in ["9223372036854774784", "9223372036854775807", "-9223372036854775808"] {
        let mut prev = pad.clone();
        prev.extend(file(REST, "", "", &[], 40, 20, &format!("/Prev {number}")));
        check_rest(&prev);
        let mut xref_stm = pad.clone();
        xref_stm.extend(file(REST, "", "", &[], 40, 20, &format!("/XRefStm {number}")));
        check_rest(&xref_stm);
        let base = String::from_utf8(sample(REST)).unwrap();
        let head = base.split("startxref").next().unwrap();
        let mut bad_start = pad.clone();
        bad_start.extend(format!("{head}startxref\n{number}\n%%EOF").as_bytes());
        check_rest(&bad_start);
    }
}

#[test]
fn large_numbers_in_scans() {
    let symbols = hex_bytes("00010000000800000008fffffffda7dffffff6bf7fffffdafdffffff6bf7fffffdafdffffff6bf7fffffdafdffffff6bf7fffffdafe00200");
    let table = hex_bytes("0e0000000000000042010100c08050301c10090502c180d0703c20110904c28150b05c30190d06c381d0f07c40211108c48251309c5029150ac582d170bc6031190cc68351b0dc70391d0ec783d1f0fc7e3f1f8fcfc0");
    for part in [(0u8, symbols), (53u8, table), sheet(0xffff_ffff)] {
        let stream = scan(&[sheet(64), part]);
        let header = "<</Subtype/Image/Width 64/Height 64/ColorSpace/DeviceGray/BitsPerComponent 1/Filter/JBIG2Decode>>";
        check_rest(&file(&format!("{DRAW}{REST}"), IMAGE, "", &[(header, Some(&stream))], 40, 20, ""));
    }
}

#[test]
fn pages_and_functions_that_hold_themselves() {
    let pages = String::from_utf8(file(REST, "", "", &[("[<</Kids 5 0 R>><</Kids 5 0 R>>3 0 R]", None)], 40, 20, ""))
        .unwrap()
        .replace("/Kids[3 0 R]", "/Kids 5 0 R ")
        .into_bytes();
    assert!(Document::open(&pages, &Blocks).is_some());
    let joined = format!("<</FunctionType 3/Domain[0 1]/Bounds[]/Encode[0 1]/Functions[{}]>>", "5 0 R ".repeat(60));
    check_rest(&file(&format!("/S sh{REST}"), SHADING, "", &[(&joined, None)], 40, 20, ""));
}

#[test]
fn streams_whose_length_is_in_the_next_stream() {
    let owned: Vec<String> = (5..20000).map(|n| format!("<</Length {} 0 R>>\nstream\nx\nendstream", n + 1)).collect();
    let chain: Vec<(&str, Option<&[u8]>)> = owned.iter().map(|s| (s.as_str(), None)).collect();
    check_rest(&file(&format!("/I Do{REST}"), IMAGE, "", &chain, 40, 20, ""));
}

#[test]
fn repair_is_not_quadratic() {
    let base = String::from_utf8(sample(REST)).unwrap();
    let page = base.split("xref\n0").next().unwrap();
    let mut padded = page.to_owned();
    padded.push_str(&"9 0 obj <</Length 5>>\nstream\n".repeat(30000));
    check_rest(padded.as_bytes());
    let trailers = format!("%PDF-1.7\n{}", "trailer<<".repeat(100_000));
    assert!(Document::open(trailers.as_bytes(), &Blocks).is_none());
    let comments = format!("%PDF-1.7\n{}", "1 %".repeat(300_000));
    assert!(Document::open(comments.as_bytes(), &Blocks).is_none());
}

#[test]
fn streams_without_an_end_are_counted() {
    let mut bytes = b"%PDF-1.7\n".to_vec();
    for i in 1..=30000 {
        bytes.extend(format!("{i} 0 obj<<>>stream\nx endobj\n").as_bytes());
    }
    let looks = Cell::new(0usize);
    let cancel = || {
        looks.set(looks.get() + 1);
        looks.get() >= 20
    };
    assert!(Document::with_options(&bytes, &cancel, &(), &Blocks).is_none());
    assert_eq!(looks.get(), 20);
}

#[test]
fn long_names_and_lists_are_cut() {
    let name = format!("/{}", "a".repeat(1 << 20));
    check_rest(&file(
        &format!("{}{REST}", "/F 1 Tf ".repeat(300)),
        "/Font<</F<</Subtype/Type1/BaseFont 5 0 R>>>>",
        "",
        &[(&name, None)],
        40,
        20,
        "",
    ));
    let glyphs = "/Font<</F<</Subtype/Type3/FontMatrix[1 0 0 1 0 0]/CharProcs<</b 4 0 R>>/Encoding<</Differences[65 5 0 R]>>>>>>";
    check_rest(&file(
        &format!("BT /F 1 Tf ({}) Tj ET{REST}", "A".repeat(30000)),
        glyphs,
        "",
        &[(&name, None)],
        40,
        20,
        "",
    ));
    let many_filters = format!("[{}]", "/ ".repeat(1 << 19));
    let filters = [("<</Subtype/Form/BBox[0 0 9 9]/Filter 6 0 R>>", Some([0u8].as_slice())), (many_filters.as_str(), None)];
    check_rest(&file(&format!("{}{REST}", "/I Do ".repeat(3000)), IMAGE, "", &filters, 40, 20, ""));
    let shades = "/Shading<</S<</ShadingType 2/ColorSpace/DeviceGray/Coords[0 0 1 1]/Function 6 0 R>>>>";
    let part = "<</FunctionType 3/Domain[0 1]/Encode 5 0 R/Bounds";
    let encode = format!("[{}]", "0 ".repeat(1 << 19));
    let outer = format!("{part}[{}]/Functions[{}]>>", "0 ".repeat(399), "7 0 R ".repeat(400));
    let inner = format!("{part}[]/Functions[8 0 R]>>");
    let parts = [
        (encode.as_str(), None),
        (outer.as_str(), None),
        (inner.as_str(), None),
        ("<</FunctionType 2/Domain[0 1]/N 1>>", None),
    ];
    check_rest(&file(&format!("/S sh{REST}"), shades, "", &parts, 40, 20, ""));
}

#[test]
fn forms_that_draw_themselves_are_drawn_once() {
    let twice = [("<</Subtype/Form/BBox[0 0 40 20]/Resources<</XObject<</I 5 0 R>>>>>>", Some(b"/I Do /I Do 0 1 0 rg 0 0 20 20 re f".as_slice()))];
    check(&file(&format!("/I Do{REST}"), IMAGE, "", &twice, 40, 20, ""), &[(10, 10, GREEN), (35, 10, RED)], 3);
}

#[test]
fn negative_characters() {
    let map = b"1 begincodespacerange <00> <FF> endcodespacerange 1 begincidchar <41> -5 endcidchar";
    let data = file(&format!("BT /F 20 Tf (A) Tj ET{REST}"), TYPE0_FONT, "", &[("<</UseCMap/GBK-EUC-H>>", Some(map.as_slice()))], 40, 20, "");
    check_rest(&data);
    assert!(Document::open(&data, &Blocks).unwrap().text(0).is_some());
}

#[test]
fn codes_without_bytes() {
    for range in ["<> <>", "<00> <>", "<> <FFFF>", "<0000000000> <FFFFFFFFFF>"] {
        let cmap = format!("1 begincodespacerange {range} endcodespacerange");
        check_rest(&file(
            &format!("BT /F 20 Tf (AB) Tj ET{REST}"),
            TYPE0_FONT,
            "",
            &[("<<>>", Some(cmap.as_bytes()))],
            40,
            20,
            "",
        ));
    }
}

#[test]
fn functions_are_counted() {
    let program = format!("{{ {} pop pop 0.5 }}", "2 copy mul sin exch cos add dup ".repeat(700));
    let function = [("<</FunctionType 4/Domain[0 1 0 1]/Range[0 1]>>", Some(program.as_bytes()))];
    check_work(
        &file(
            &"/S sh ".repeat(20000),
            "/Shading<</S<</ShadingType 1/ColorSpace/DeviceGray/Function 5 0 R>>>>",
            "",
            &function,
            40,
            20,
            "",
        ),
        3,
    );
    check_work(
        &file(
            &format!("/C cs {}", ".3 .4 scn .1 .7 scn ".repeat(20000)),
            "/ColorSpace<</C[/DeviceN[/A/B]/DeviceGray 5 0 R]>>",
            "",
            &function,
            40,
            20,
            "",
        ),
        3,
    );
}

#[test]
fn streams_without_filters_are_counted() {
    let spaces = vec![b' '; 1 << 20];
    check_work(&file(&"/I Do ".repeat(2000), IMAGE, "", &[("<</Subtype/Form/BBox[0 0 9 9]>>", Some(&spaces))], 40, 20, ""), 3);
}

#[test]
fn extra_scans_of_photos_are_counted() {
    let mut photo = vec![0xff, 0xd8, 0xff, 0xdb, 0, 67, 0];
    photo.extend([1u8; 64]);
    photo.extend([0xff, 0xc2, 0, 11, 8, 8, 0, 8, 0, 1, 1, 0x11, 0, 0xff, 0xc4, 0, 20, 0, 1]);
    photo.extend([0u8; 16]);
    for _ in 0..2000 {
        photo.extend([0xff, 0xda, 0, 8, 1, 1, 0, 0, 0, 0]);
    }
    photo.extend([0xff, 0xd9]);
    let header = "<</Subtype/Image/Width 2048/Height 2048/ColorSpace/DeviceGray/BitsPerComponent 8/Filter/DCTDecode>>";
    check_work(&file(DRAW, IMAGE, "", &[(header, Some(&photo))], 40, 20, ""), 3);
}

#[test]
fn masks_do_not_make_pictures_larger() {
    let zeros = vec![0u8; 60000];
    let objects = [
        ("<</Subtype/Image/Width 60000/Height 1/SMask 6 0 R/ColorSpace/DeviceGray/BitsPerComponent 8>>", Some(zeros.as_slice())),
        ("<</Subtype/Image/Width 1/Height 60000/ColorSpace/DeviceGray/BitsPerComponent 8>>", Some(zeros.as_slice())),
    ];
    check_rest(&file(&format!("{DRAW}{REST}"), IMAGE, "", &objects, 40, 20, ""));
}

#[test]
fn pictures_without_data_are_counted() {
    let objects = [("<</Subtype/Image/Width 16000/Height 16000/ColorSpace/DeviceCMYK/BitsPerComponent 16>>", Some(&[][..]))];
    check_rest(&file(&format!("{DRAW}{REST}"), IMAGE, "", &objects, 40, 20, ""));
}

#[test]
fn regions_of_scans_are_counted() {
    let mut region = Vec::new();
    region.extend(big(4000));
    region.extend(big(4000));
    region.extend([0u8; 10]);
    region.extend([3, 0xff, 0xfd, 0xff, 2, 0xfe, 0xfe, 0xfe]);
    region.extend([0u8; 9]);
    let mut with_regions = vec![sheet(4000)];
    with_regions.extend(vec![(38u8, region); 2000]);
    let sheets = vec![sheet(8000); 2000];
    let header = "<</Subtype/Image/Width 64/Height 64/ColorSpace/DeviceGray/BitsPerComponent 1/Filter/JBIG2Decode>>";
    for parts in [with_regions, sheets] {
        let bytes = scan(&parts);
        check_work(&file(DRAW, IMAGE, "", &[(header, Some(&bytes))], 40, 20, ""), 3);
    }
}

#[test]
fn long_paths_and_texts_are_counted() {
    let path = format!("0 0 m {}S", "0 300000 40 -300000 40 0 c 0 300000 40 -300000 0 0 c ".repeat(20000));
    check_work(&sample(&path), 3);
    let text = format!("BT /F 1 Tf ({}) Tj ET", "A".repeat(1 << 21));
    check_work(&file(&text, "/Font<</F<</Subtype/Type1/BaseFont/T>>>>", "", &[], 40, 20, ""), 3);
}

#[test]
fn cancelled_files_stop() {
    let data = sample(REST);
    assert!(Document::with_options(&data, &|| true, &(), &Blocks).is_none());
    let is_cancelled = Cell::new(false);
    let cancel = || is_cancelled.get();
    let mut document = Document::with_options(&data, &cancel, &(), &Blocks).expect("document");
    assert!(document.pixels(0, 40, 20).is_some());
    is_cancelled.set(true);
    assert!(Document::with_options(&data, &cancel, &(), &Blocks).is_none());
}
