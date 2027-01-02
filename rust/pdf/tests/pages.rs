#![forbid(unsafe_code)]

mod support;

use std::cell::Cell;
use telegram_pdf::{
    Document, File,
    budget::{Budget, MOST_HELD, PAGE_WORK},
};

fn page(commands: &str, tree: &str, fields: &str, objects: &str) -> Vec<u8> {
    let size = commands.len();
    format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
         2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 4 2]{tree}>>endobj\n\
         3 0 obj<</Type/Page/Parent 2 0 R/Contents 4 0 R{fields}>>endobj\n\
         4 0 obj<</Length {size}>>stream\n{commands}\nendstream\nendobj\n\
         {objects}\ntrailer<</Root 1 0 R>>\n%%EOF"
    )
    .into_bytes()
}

const WHITE: [u8; 4] = [255; 4];
const RED: [u8; 4] = [255, 0, 0, 255];
const BLUE: [u8; 4] = [0, 0, 255, 255];

#[test]
fn inherited_rotation_and_user_units() {
    for (turn, w, h, first) in [(0, 4, 2, 4), (90, 2, 4, 0), (180, 4, 2, 3), (270, 2, 4, 7)] {
        let data = page("1 0 0 rg 0 0 1 1 re f", &format!("/Rotate {turn}"), "/UserUnit 3", "");
        let mut doc = Document::open(&data, &()).unwrap();
        assert_eq!(doc.page_count(), 1);
        assert_eq!(doc.size(0), Some(((w * 3) as f64, (h * 3) as f64)));
        let mut expected = [WHITE; 8];
        expected[first] = RED;
        assert_eq!(doc.pixels(0, w, h).unwrap(), expected.concat());
    }
}

#[test]
fn a_note_that_does_not_rotate_stays_upright_on_a_turned_page() {
    let look = "5 0 obj<</BBox[0 0 1 1]/Length 14>>stream\n0 0 1 1 re f\n\nendstream\nendobj";
    for (turn, flags, w, h, blue) in [(90, 16, 2, 4, 3), (90, 0, 2, 4, 2), (270, 16, 2, 4, 7), (180, 16, 4, 2, 7)] {
        let note = format!("/Subtype/Stamp/F {flags}/Rect[1 0 2 1]/AP<</N 5 0 R>>");
        let data = page("", &format!("/Rotate {turn}"), &format!("/Annots[<<{note}>>]"), look);
        let mut doc = Document::open(&data, &()).unwrap();
        let mut expected = [WHITE; 8];
        expected[blue] = [0, 0, 0, 255];
        assert_eq!(doc.pixels(0, w, h).unwrap(), expected.concat(), "{turn} {flags}");
    }
}

#[test]
fn blend_modes_leave_the_color_on_an_empty_page() {
    let commands = "0 1 0 rg 2 0 2 2 re f /G gs 0 0 1 rg 0 0 4 2 re f";
    for (mode, mixed) in [
        ("Normal", BLUE),
        ("Multiply", [0, 0, 0, 255]),
        ("Screen", [0, 255, 255, 255]),
        ("Lighten", [0, 255, 255, 255]),
        ("Difference", [0, 255, 255, 255]),
        ("ColorBurn", [0, 255, 0, 255]),
    ] {
        for group in ["", "/Group<</S/Transparency>>"] {
            let fields = format!("{group}/Resources<</ExtGState<</G<</BM/{mode}>>>>>>");
            let data = page(commands, "", &fields, "");
            let mut doc = Document::open(&data, &()).unwrap();
            assert_eq!(doc.pixels(0, 4, 2).unwrap(), [BLUE, BLUE, mixed, mixed].concat().repeat(2), "{mode} {group}");
        }
    }
}

#[test]
fn a_picture_with_its_own_soft_mask_replaces_the_mask_of_the_state() {
    let objects = "5 0 obj<</Subtype/Form/BBox[0 0 4 2]/Group<</S/Transparency/CS/DeviceGray>>/Length 0>>stream\n\nendstream\nendobj\n\
         6 0 obj<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/ASCIIHexDecode/SMask 7 0 R/Length 7>>stream\nFF0000>\nendstream\nendobj\n\
         7 0 obj<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8/Filter/ASCIIHexDecode/Length 3>>stream\nFF>\nendstream\nendobj\n\
         8 0 obj<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/ASCIIHexDecode/Length 7>>stream\n0000FF>\nendstream\nendobj";
    let commands = "/G gs q 2 0 0 2 0 0 cm /I Do Q q 1 0 0 2 2 0 cm /J Do Q 3 0 1 2 re f";
    let resources = "/Resources<</ExtGState<</G<</SMask<</S/Luminosity/G 5 0 R>>>>>>/XObject<</I 6 0 R/J 8 0 R>>>>";
    let data = page(commands, "", resources, objects);
    let mut doc = Document::open(&data, &()).unwrap();
    assert_eq!(doc.pixels(0, 4, 2).unwrap(), [RED, RED, WHITE, WHITE].concat().repeat(2));
}

#[test]
fn a_large_soft_mask_on_a_small_picture_is_sampled_at_the_mask_size() {
    let objects = "5 0 obj<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/ASCIIHexDecode/SMask 6 0 R/Length 7>>stream\nFF0000>\nendstream\nendobj\n\
         6 0 obj<</Subtype/Image/Width 2/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8/Filter/ASCIIHexDecode/Length 5>>stream\nFF00>\nendstream\nendobj";
    let data = page("3 0 0 1 0 0 cm /I Do", "", "/Resources<</XObject<</I 5 0 R>>>>", objects);
    let mut doc = Document::open(&data, &()).unwrap();
    let half = [255, 128, 128, 255];
    assert_eq!(doc.pixels(0, 4, 2).unwrap(), [[WHITE; 4], [RED, half, WHITE, WHITE]].concat().concat());
}

#[test]
fn transfer_functions_of_a_graphics_state_change_the_painted_colors() {
    let objects = "5 0 obj<</FunctionType 2/Domain[0 1]/C0[1]/C1[0]/N 1>>endobj";
    let image = "1 0 0 rg q 4 0 0 2 0 0 cm BI/W 1/H 1/BPC 8/CS/RGB/F/AHx ID ff0000> EI Q";
    let cyan = [0, 255, 255, 255];
    for (commands, entry, color) in [
        ("1 0 0 rg 0 0 4 2 re f", "/TR 5 0 R", cyan),
        ("1 0 0 RG 4 w 0 1 m 4 1 l S", "/TR[5 0 R 5 0 R 5 0 R 5 0 R]", cyan),
        (image, "/TR2 5 0 R", cyan),
        ("1 0 0 rg 0 0 4 2 re f", "/TR 5 0 R/TR2/Default", RED),
    ] {
        let fields = format!("/Resources<</ExtGState<</T<<{entry}>>>>>>");
        let data = page(&format!("/T gs {commands}"), "", &fields, objects);
        let mut doc = Document::open(&data, &()).unwrap();
        assert_eq!(doc.pixels(0, 4, 2).unwrap(), color.repeat(8), "{entry} {commands}");
    }
}

#[test]
fn even_odd_clip_is_scoped_to_save_and_restore() {
    let data = page("q 0 0 4 2 re 1 0 2 2 re W* n 1 0 0 rg 0 0 4 2 re f Q 0 0 1 rg 1 0 1 2 re f", "", "/Group<<>>", "");
    let mut doc = Document::open(&data, &()).unwrap();
    assert_eq!(doc.pixels(0, 4, 2).unwrap(), [RED, BLUE, WHITE, RED].concat().repeat(2));
    assert_eq!(doc.text(0).unwrap(), "");
}

#[test]
fn cancelled_and_invalid_requests_leave_the_next_page_usable() {
    let data = page("1 0 0 rg 0 0 4 2 re f", "", "", "");
    let stopped = Cell::new(false);
    let cancel = || stopped.get();
    let mut doc = Document::with_options(&data, &cancel, &(), &()).unwrap();
    stopped.set(true);
    assert!(doc.pixels(0, 4, 2).is_none());
    assert!(doc.text(0).is_none());
    stopped.set(false);
    for (w, h) in [(0, 1), (1, 0), (4096, 4097), (usize::MAX, usize::MAX)] {
        assert!(doc.pixels(0, w, h).is_none());
    }
    assert!(doc.pixels(1, 1, 1).is_none());
    assert!(doc.text(1).is_none());
    assert!(doc.size(1).is_none());
    assert_eq!(doc.pixels(0, 4, 2).unwrap(), RED.repeat(8));
    assert_eq!(doc.text(0).unwrap(), "");
}

#[test]
fn surface_requires_both_work_and_live_storage() {
    let data = page("", "", "", "");
    let mut file = File::open(&data).unwrap();
    file.budget = Budget::new(8, &|| false);
    assert!(file.paint(0, 4, 2, &()).is_none());
    file.budget = Budget::new(PAGE_WORK, &|| false);
    let hold = file.budget.hold(MOST_HELD - 31).unwrap();
    assert!(file.paint(0, 4, 2, &()).is_none());
    drop(hold);
    let _hold = file.budget.hold(MOST_HELD - 32).unwrap();
    assert_eq!(file.paint(0, 4, 2, &()).unwrap(), WHITE.repeat(8));
    assert_eq!(file.paint(0, 4, 2, &()).unwrap(), WHITE.repeat(8));
}

#[test]
fn extract_spaces_line_breaks_and_missing_fonts() {
    let data = page("BT /Missing 10 Tf 12 TL [(one) -700 (two)] TJ (three) ' ET", "", "", "");
    let mut doc = Document::open(&data, &()).unwrap();
    assert_eq!(doc.text(0).unwrap(), "one two\nthree");
    assert_eq!(doc.pixels(0, 4, 2).unwrap(), WHITE.repeat(8));
    assert_eq!(doc.text(0).unwrap(), "one two\nthree");
}

#[test]
fn type_three_can_draw_and_reenter_its_own_font() {
    let font = "/Resources<</Font<</F 5 0 R>>>>";
    let body = "1 0 0 rg 0 0 1 1 re f BT /F 1 Tf (A) Tj ET";
    let objects = format!(
        "5 0 obj<</Subtype/Type3/Encoding<</Differences[65/A]>>/FontMatrix[1 0 0 1 0 0]\
         /CharProcs<</A 6 0 R>>/FirstChar 65/Widths[1]>>endobj\n\
         6 0 obj<</Length {}>>stream\n{body}\nendstream\nendobj",
        body.len()
    );
    let data = page("BT /F 2 Tf (AA) Tj ET", font, "", &objects);
    let mut doc = Document::open(&data, &()).unwrap();
    assert_eq!(doc.pixels(0, 4, 2).unwrap(), RED.repeat(8));
    assert_eq!(doc.text(0).unwrap(), "AA");
}

#[test]
fn lines_of_an_uncolored_glyph_take_the_text_color() {
    let glyph = "1 0 0 0 1 1 d1 0 1 0 RG 1 w 0 0.5 m 1 0.5 l S";
    let objects = format!(
        "5 0 obj<</Subtype/Type3/Encoding<</Differences[65/A]>>/FontMatrix[1 0 0 1 0 0]\
         /CharProcs<</A 6 0 R>>/FirstChar 65/Widths[1]>>endobj\n\
         6 0 obj<</Length {}>>stream\n{glyph}\nendstream endobj\n",
        glyph.len(),
    );
    let commands = "0 0 1 RG 1 0 0 rg BT /F 2 Tf (A) Tj ET";
    let data = page(commands, "/Resources<</Font<</F 5 0 R>>>>", "", &objects);
    let mut doc = Document::open(&data, &()).unwrap();
    assert_eq!(doc.pixels(0, 4, 2).unwrap(), [RED, RED, WHITE, WHITE].concat().repeat(2));
}

#[test]
fn hidden_text_of_a_painted_font_is_not_drawn() {
    let objects = "5 0 obj<</Subtype/Type3/Encoding<</Differences[65/A]>>/FontMatrix[1 0 0 1 0 0]\
        /CharProcs<</A 6 0 R>>/FirstChar 65/Widths[1]>>endobj\n\
        6 0 obj<</Length 12>>stream\n0 0 1 2 re f\nendstream endobj\n";
    let commands = "BT 1 0 0 rg /F 1 Tf 3 Tr (AA)Tj 0 Tr (A)Tj ET";
    let data = page(commands, "/Resources<</Font<</F 5 0 R>>>>", "", objects);
    let mut doc = Document::open(&data, &()).unwrap();
    assert_eq!(doc.pixels(0, 4, 2).unwrap(), [WHITE, WHITE, RED, WHITE].concat().repeat(2));
    assert_eq!(doc.text(0).unwrap(), "AAA");
}

#[test]
fn appearance_uses_the_selected_state_and_ignores_hidden_notes() {
    let body = "0 0 1 rg 0 0 1 1 re f";
    let appearance = format!("5 0 obj<</BBox[0 0 1 1]/Length {}>>stream\n{body}\nendstream\nendobj", body.len());
    let data = page(
        "1 0 0 rg 0 0 4 2 re f",
        "",
        "/Annots[<</Rect[0 0 2 2]/AS/Yes/AP<</N<</Yes 5 0 R>>>>>> <</Rect[2 0 4 2]/F 2/AP<</N 5 0 R>>>>]",
        &appearance,
    );
    let mut doc = Document::open(&data, &()).unwrap();
    assert_eq!(doc.pixels(0, 4, 2).unwrap(), [BLUE, BLUE, RED, RED].concat().repeat(2));
}

#[test]
fn a_note_without_a_normal_appearance_is_drawn_from_its_own_fields() {
    let look = "5 0 obj<</BBox[0 0 1 1]/Length 0>>stream\n\nendstream\nendobj";
    for appearance in ["/AP<<>>", "/AP<</R 5 0 R>>", "/AP<</D 5 0 R>>"] {
        let note = format!("/Subtype/Highlight/Rect[0 0 2 2]/QuadPoints[0 2 2 2 0 0 2 0]/C[0 0 1]{appearance}");
        let data = page("", "", &format!("/Annots[<<{note}>>]"), look);
        let mut doc = Document::open(&data, &()).unwrap();
        assert_eq!(doc.pixels(0, 4, 2).unwrap(), [BLUE, BLUE, WHITE, WHITE].concat().repeat(2), "{appearance}");
    }
}

#[test]
fn the_function_of_a_mesh_is_applied_between_its_corners() {
    let data = "000000 00 000800 ff 000004 00>";
    let objects = format!(
        "5 0 obj<</ShadingType 4/ColorSpace/DeviceRGB/BitsPerCoordinate 8/BitsPerComponent 8/BitsPerFlag 8\
         /Decode[0 255 0 255 0 1]/Filter/ASCIIHexDecode/Length {}\
         /Function<</FunctionType 3/Domain[0 1]/Bounds[0.25]/Encode[0 1 0 1]/Functions[\
         <</FunctionType 2/Domain[0 1]/C0[1 0 0]/C1[1 0 0]/N 1>>\
         <</FunctionType 2/Domain[0 1]/C0[0 0 1]/C1[0 0 1]/N 1>>]>>>>stream\n{data}\nendstream endobj",
        data.len(),
    );
    let data = page("/S sh", "", "/Resources<</Shading<</S 5 0 R>>>>", &objects);
    let mut doc = Document::open(&data, &()).unwrap();
    assert_eq!(doc.pixels(0, 4, 2).unwrap(), [RED, RED, BLUE, BLUE].concat().repeat(2));
}

#[test]
fn a_free_text_note_without_an_appearance_shows_its_text() {
    let inked = |note: &str| {
        let note = format!("<</Subtype/FreeText/Rect[0 0 2 2]{note}>>");
        let data = page("", "", &format!("/Annots[{note}]"), "");
        let mut doc = Document::open(&data, &support::Blocks).unwrap();
        let pixels = doc.pixels(0, 40, 20).unwrap();
        let red = |rows: std::ops::Range<usize>, columns: std::ops::Range<usize>| {
            rows.flat_map(|y| columns.clone().map(move |x| (y * 40 + x) * 4))
                .any(|at| pixels[at] > 128 && pixels[at + 1] < 128)
        };
        [red(0..10, 0..20), red(10..20, 0..20), red(0..20, 20..40)]
    };
    let look = "/DA(/Helv 0.8 Tf 1 0 0 rg)";
    assert_eq!(inked(&format!("{look}/Contents(A)")), [true, false, false]);
    assert_eq!(inked(&format!("{look}/Contents(A\\rA)")), [true, true, false]);
    assert_eq!(inked(&format!("{look}/Contents(AA AA)")), [true, true, false]);
    assert_eq!(inked(&format!("{look}/Contents<FEFF0416>")), [true, false, false]);
    assert_eq!(inked(&format!("{look}/Contents()")), [false; 3]);
}

#[test]
fn a_note_of_a_switched_off_layer_is_not_drawn_without_an_appearance() {
    let note = "<</Subtype/Highlight/OC 5 0 R/Rect[0 0 2 2]/QuadPoints[0 2 2 2 0 0 2 0]/C[0 0 1]>>";
    let data = page("", "", &format!("/Annots[{note}]"), "5 0 obj<</Type/OCG/Name(A)>>endobj");
    let off = "/Pages 2 0 R/OCProperties<</OCGs[5 0 R]/D<</OFF[5 0 R]>>>>>>";
    let data = String::from_utf8(data).unwrap().replace("/Pages 2 0 R>>", off);
    let mut doc = Document::open(data.as_bytes(), &()).unwrap();
    assert_eq!(doc.pixels(0, 4, 2).unwrap(), WHITE.repeat(8));
}

#[test]
fn a_dotted_line_keeps_its_first_dot() {
    let data = page("0 0 0 RG 0.6 w 1 J [0 1.2] 0 d 0.5 1 m 3.5 1 l S", "", "", "");
    let mut doc = Document::open(&data, &()).unwrap();
    let pixels = doc.pixels(0, 40, 20).unwrap();
    let inked: Vec<bool> = [5, 11, 17, 23, 29].map(|x| pixels[(10 * 40 + x) * 4] < 128).into();
    assert_eq!(inked, [true, false, true, false, true]);
}

#[test]
fn a_point_without_a_line_is_painted_only_with_round_caps() {
    for (cap, path, dot) in [
        (1, "2 1 m", false),
        (1, "2 1 m 0.5 0.2 m 1 0.2 l", false),
        (1, "2 1 m h", true),
        (1, "2 1 m 2 1 l", true),
        (2, "2 1 m", false),
        (2, "2 1 m h", false),
        (2, "2 1 m 2 1 l", false),
        (2, "2 1 m 2 1 2 1 2 1 c", false),
        (2, "2 1 0 0 re", false),
    ] {
        let data = page(&format!("0 0 0 RG 0.8 w {cap} J {path} S"), "", "", "");
        let mut doc = Document::open(&data, &()).unwrap();
        assert_eq!(doc.pixels(0, 40, 20).unwrap()[(10 * 40 + 20) * 4] < 128, dot, "{cap} J {path}");
    }
}

#[test]
fn shading_background_fills_patterns_but_not_the_sh_operator() {
    let objects = "5 0 obj<</ShadingType 2/ColorSpace/DeviceRGB/Background[1 0 0]/Coords[1 0 3 0]\
        /Function<</FunctionType 2/Domain[0 1]/C0[0 0 1]/C1[0 0 1]/N 1>>>>endobj\n\
        6 0 obj<</PatternType 2/Shading 5 0 R>>endobj";
    let fields = "/Resources<</Shading<</S 5 0 R>>/Pattern<</P 6 0 R>>>>";
    for (commands, edge) in [("/S sh", WHITE), ("/Pattern cs /P scn 0 0 4 2 re f", RED)] {
        let data = page(commands, "", fields, objects);
        let mut doc = Document::open(&data, &()).unwrap();
        assert_eq!(doc.pixels(0, 4, 2).unwrap(), [edge, BLUE, BLUE, edge].concat().repeat(2), "{commands}");
    }
}

#[test]
fn layer_rules_decide_what_is_drawn() {
    let cases = [
        ("6 0 R", "/VE[/And 5 0 R 6 0 R]", false),
        ("6 0 R", "/VE[/Or 5 0 R 6 0 R]", true),
        ("6 0 R", "/VE[/Not 6 0 R]/OCGs 6 0 R", true),
        ("6 0 R", "/VE[/Not[/Or 6 0 R 5 0 R]]", false),
        ("6 0 R", "/VE[/And 5 0 R[/Not 6 0 R]]", true),
        ("6 0 R", "/VE[/What 5 0 R]/OCGs 6 0 R", false),
        ("", "/VE[/Not 5 0 R]", false),
        ("", "/OCGs[5 0 R 6 0 R]/P/AnyOff", false),
        ("", "/OCGs[5 0 R 6 0 R]/P/AllOn", true),
    ];
    for (off, rule, shown) in cases {
        let objects = format!(
            "5 0 obj<</Type/OCG/Name(A)>>endobj\n6 0 obj<</Type/OCG/Name(B)>>endobj\n7 0 obj<</Type/OCMD{rule}>>endobj"
        );
        let data = page("/OC /L BDC 1 0 0 rg 0 0 4 2 re f EMC", "", "/Resources<</Properties<</L 7 0 R>>>>", &objects);
        let layers = format!("/Catalog/OCProperties<</OCGs[5 0 R 6 0 R]/D<</OFF[{off}]>>>>");
        let data = String::from_utf8(data).unwrap().replace("/Catalog", &layers).into_bytes();
        let color = if shown { RED } else { WHITE };
        let mut doc = Document::open(&data, &()).unwrap();
        assert_eq!(doc.pixels(0, 4, 2).unwrap(), color.repeat(8), "{off} {rule}");
    }
}

fn form(widget: &str, objects: &str) -> Vec<u8> {
    let data = page("", "", &format!("/Annots[<</Subtype/Widget{widget}>>]"), objects);
    let data = String::from_utf8(data).unwrap();
    let catalog = "/Pages 2 0 R/AcroForm<</DA(/Helv 0.8 Tf 1 0 0 rg)>>>>endobj";
    data.replacen("/Pages 2 0 R>>endobj", catalog, 1).into_bytes()
}

fn red_columns(data: &[u8]) -> [Vec<usize>; 2] {
    let mut doc = Document::open(data, &support::Blocks).unwrap();
    let pixels = doc.pixels(0, 40, 20).unwrap();
    [0..10, 10..20].map(|rows: std::ops::Range<usize>| {
        (0..40)
            .filter(|x| {
                rows.clone().any(|y| {
                    let at = (y * 40 + x) * 4;
                    pixels[at] > 128 && pixels[at + 1] < 128
                })
            })
            .collect()
    })
}

fn inked(widget: &str) -> bool {
    red_columns(&form(widget, "")).iter().any(|row| !row.is_empty())
}

const FIELD: &str = "/Rect[0 0 4 2]/FT/Tx";

#[test]
fn a_form_field_without_an_appearance_shows_its_value() {
    assert!(inked(&format!("{FIELD}/V(A)")));
    assert!(inked(&format!("{FIELD}/V<FEFF0416>")));
    assert!(inked("/Rect[0 0 4 2]/Parent 5 0 R") == false);
    let parent = "5 0 obj<</FT/Tx/V(A)>>endobj";
    assert!(red_columns(&form("/Rect[0 0 4 2]/Parent 5 0 R", parent)).iter().any(|row| !row.is_empty()));
    assert!(!inked(FIELD));
    assert!(!inked("/Rect[0 0 4 2]/FT/Btn/V(A)"));
    assert!(!inked(&format!("{FIELD}/V(A)/AP<</N 9 0 R>>")));
    let without = page("", "", &format!("/Annots[<</Subtype/Widget{FIELD}/V(A)/DA(/Helv 0.8 Tf 1 0 0 rg)>>]"), "");
    assert!(red_columns(&without).iter().all(Vec::is_empty));
}

#[test]
fn a_password_hidden_or_switched_off_field_shows_nothing() {
    for extra in ["/Ff 8192", "/F 2", "/F 32"] {
        assert!(!inked(&format!("{FIELD}/V(A){extra}")), "{extra}");
    }
    let parent = "5 0 obj<</FT/Tx/Ff 8192/V(A)>>endobj";
    assert!(red_columns(&form("/Rect[0 0 4 2]/Parent 5 0 R", parent)).iter().all(Vec::is_empty));
    let layer = "5 0 obj<</Type/OCG/Name(A)>>endobj";
    let data = String::from_utf8(form(&format!("{FIELD}/V(A)/OC 5 0 R"), layer)).unwrap();
    let data = data.replacen("/Type/Catalog", "/Type/Catalog/OCProperties<</OCGs[5 0 R]/D<</OFF[5 0 R]>>>>", 1);
    assert!(red_columns(data.as_bytes()).iter().all(Vec::is_empty));
}

#[test]
fn a_form_field_value_is_aligned_wrapped_and_clipped() {
    let rows = |widget: &str| red_columns(&form(widget, ""));
    let first = |extra: &str| rows(&format!("{FIELD}/V(A){extra}")).concat().into_iter().min().unwrap();
    assert!(first("") < first("/Q 1") && first("/Q 1") < first("/Q 2"));
    let [top, bottom] = rows(&format!("{FIELD}/Ff 4096/V(A\\rA)"));
    assert!(!top.is_empty() && !bottom.is_empty());
    let one = rows(&format!("{FIELD}/V(A)"));
    let cells = rows(&format!("{FIELD}/Ff 16777216/MaxLen 4/V(AAAA)")).concat();
    assert!(cells.iter().any(|&x| x > 30) && !one.concat().iter().any(|&x| x > 30));
    let clipped = rows("/Rect[0 0 2 2]/FT/Tx/V(AAAAAAAA)").concat();
    assert!(!clipped.is_empty() && clipped.iter().all(|&x| x < 20));
}

#[test]
fn a_choice_field_shows_the_chosen_option() {
    let far = |widget: &str| red_columns(&form(widget, "")).concat().into_iter().max();
    let combo = "/Rect[0 0 4 2]/FT/Ch/Ff 131072";
    assert!(far(&format!("{combo}/V(A)")).is_some());
    assert!(far(&format!("{combo}/V(a)/Opt[[(a)(AAAA)]]")) > far(&format!("{combo}/V(a)")));
    let [top, bottom] = red_columns(&form("/Rect[0 0 4 2]/FT/Ch/V[(A)(A)]", ""));
    assert!(!top.is_empty() && !bottom.is_empty());
}
