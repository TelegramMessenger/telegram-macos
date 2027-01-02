#![forbid(unsafe_code)]

mod support;

use support::{BLACK, RED, WHITE, base64_bytes, check, file};

const SIMPLE: &str = "/Encoding/WinAnsiEncoding/FirstChar 65/LastChar 65/Widths[1000]";
const TYPE_ONE: &str = "JSFQUy1BZG9iZUZvbnQtMS4wOiBUCjExIGRpY3QgYmVnaW4gL0ZvbnRJbmZvIDEgZGljdCBkdXAgYmVnaW4gZW5kIHJlYWRvbmx5IGRlZiAvRm9udE5hbWUgL1QgZGVmIC9QYWludFR5cGUgMCBkZWYgL0ZvbnRUeXBlIDEgZGVmIC9Gb250TWF0cml4IFswLjAwMSAwIDAgMC4wMDEgMCAwXSByZWFkb25seSBkZWYgL0VuY29kaW5nIFN0YW5kYXJkRW5jb2RpbmcgZGVmIC9Gb250QkJveCB7MCAwIDEwMDAgMTAwMH0gcmVhZG9ubHkgZGVmIGN1cnJlbnRkaWN0IGVuZApjdXJyZW50ZmlsZSBlZXhlYwrYBU2oFSPSMYhI6xPHNYz8DCAP96FKNm8LmeXgXMQWECa7XQVPdsbWJBFVn0z8J3JzhYWsdwQ1WMwcB6sBt7XdVeM1wp13x5+SOegbeS/cjpTQgcLypW1oh401uACUaq2D/8DiSB/3OB/wHV90j1tG0pv1r7C5zxi1o44iCkvsTPEBnLoMbjj75zRSFnxd/4wHa10iGElQ3lHwSL1ajGVcHvpx5ilIndrkyUkKOK+TZ3qhjhDqP+7wQ3E71FFdMdWCPfL/diKTEtDufxN/rbR1CGq7tIvBUpEosHZnULz52sBxR4aSCBTl2zKBHLArI+ySuu9dW6UylRPspiXMHN/TxS9yJnrZO+QCqooE2vxFSjA4Hgd5NVuvJ5spRQY9RT4cSrNEsYcO8Cjv49Svetp+TecN2F6/va2u47AeKBedgyIy2OB7aXTMGiiLRJQdeNJcSsl+lPggUQVWsU6mNLgGVOxCOKk5jeZd/uPNkywklgZA2BvIOaCLigo7EBrxYbSNPgQv";
const COMPACT: &str = "AQAEAgABAgABAAJUAAECAAEAGB0AAAAuDx0AAAAxER0AAAAGHQAAAEUSAAAAAAAAIgACAgABAAIADA6LFviI+nz8iAYO+nwU+nwV";
const KEYED: &str = "AQAEAgABAgABAAJUAAECAAEAKfgb+ByLDB4dAAAABgwiHQAAAFMPHQAAAFYRHQAAAHMMJB0AAABwDCUAAgIAAQAGAA5BZG9iZUlkZW50aXR5AAAAAAUAAgIAAQACAAwOixb4iPp8/IgGDvp8FPp8FQAAAAABAgABAAwdAAAABh0AAABqEg==";
const TRUE_TYPE: &str = "AAEAAAAHAEAAAgAwY21hcAAMAHQAAAB8AAAALGdseWYE6gTsAAAAqAAAACJoZWFkYQdEzQAAAMwAAAA2aGhlYQXdA+sAAAEEAAAAJGhtdHgH0AAAAAABKAAAAAhsb2NhABEAAAAAATAAAAAGbWF4cAAEAAYAAAE4AAAAIAAAAAEAAwABAAAADAAEACAAAAAEAAQAAQAAAEH//wAAAEH////AAAEAAAAAAAEAAAAAAfQD6AADAAABAQEBAAAAAAH0AAAAAAPoAAD8GAAAAAEAAAABAAAAAAAAXw889QAAA+gAAAAAAAAAAAAAAAAAAAAAAAAAAAH0A+gAAAAIAAIAAAAAAAAAAQAAA+gAAAAAA+gAAAAAAfQAAQAAAAAAAAAAAAAAAAAAAAID6AAAA+gAAAAAAAAAEQAAAAEAAAACAAQAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAA=";

fn check_font(font: &str, file_suffix: &str, text: &str, program: &[u8], more: &[(&str, Option<&[u8]>)]) {
    let resources = format!(
        "/Font<</F<</Type/Font/BaseFont/T/FontDescriptor<</Type/FontDescriptor/FontName/T/Flags 32/FontFile{file_suffix} 5 0 R>>{font}>>>>"
    );
    let wide = format!(
        "/Font<</F<</Type/Font/Subtype/Type0/BaseFont/T/Encoding/Identity-H/DescendantFonts[<</Type/BaseFont/T/CIDSystemInfo<<>>/DW 1000/FontDescriptor<</FontName/T/FontFile{file_suffix} 5 0 R>>{font}>>]>>>>"
    );
    let header = if file_suffix == "3" {
        if font.contains("CID") { "<</Subtype/CIDFontType0C>>" } else { "<</Subtype/Type1C>>" }
    } else {
        "<<>>"
    };
    let mut objects = vec![(header, Some(program))];
    objects.extend_from_slice(more);
    let data = file(
        &format!("BT /F 20 Tf {text} Tj ET"),
        if text.starts_with('<') { &wide } else { &resources },
        "",
        &objects,
        40,
        20,
        "",
    );
    check(&data, &[(4, 10, BLACK), (15, 10, WHITE), (24, 10, BLACK), (35, 10, WHITE)], 3);
}

#[test]
fn type_one_font_is_drawn() {
    check_font(&format!("/Subtype/Type1{SIMPLE}"), "", "(AA)", &base64_bytes(TYPE_ONE), &[]);
}

#[test]
fn compact_font_is_drawn() {
    check_font(&format!("/Subtype/Type1{SIMPLE}"), "3", "(AA)", &base64_bytes(COMPACT), &[]);
}

#[test]
fn compact_font_clips_the_last_char_string_to_the_file() {
    let mut program = base64_bytes(COMPACT);
    program[57] = 255;
    check_font(&format!("/Subtype/Type1{SIMPLE}"), "3", "(AA)", &program, &[]);
}

#[test]
fn ligatures_and_small_capitals_of_a_compact_font_are_drawn() {
    let mut program = base64_bytes(COMPACT);
    assert_eq!((&program[19..25], &program[47..49]), (&[29, 0, 0, 0, 46, 15][..], &[0, 34][..]));
    program[47..49].copy_from_slice(&266u16.to_be_bytes());
    let font = "/Subtype/Type1/FirstChar 65/LastChar 65/Widths[1000]";
    check_font(&format!("{font}/Encoding<</Differences[65/ff]>>"), "3", "(AA)", &program, &[]);
    program[19..25].copy_from_slice(&[28, 0, 46, 15, 140, 16]);
    program[47..49].copy_from_slice(&253u16.to_be_bytes());
    check_font(font, "3", "(AA)", &program, &[]);
}

#[test]
fn compact_font_with_keys_is_drawn() {
    check_font("/Subtype/CIDFontType0", "3", "<00050005>", &base64_bytes(KEYED), &[]);
}

#[test]
fn true_type_font_is_drawn() {
    check_font(&format!("/Subtype/TrueType{SIMPLE}"), "2", "(AA)", &base64_bytes(TRUE_TYPE), &[]);
}

#[test]
fn letters_unknown_to_a_true_type_font_show_its_first_shape() {
    let mut program = base64_bytes(TRUE_TYPE);
    assert_eq!(program[304..310], [0, 0, 0, 0, 0, 17]);
    program[307] = 17;
    for encoding in ["/Encoding/WinAnsiEncoding", ""] {
        let font = format!("/Subtype/TrueType{encoding}/FirstChar 66/LastChar 66/Widths[1000]");
        check_font(&font, "2", "(BB)", &program, &[]);
    }
}

#[test]
fn shapes_of_a_true_type_font_may_be_stored_in_any_order() {
    let mut program = base64_bytes(TRUE_TYPE);
    assert_eq!((&program[28..32], &program[36..44]), (&b"glyf"[..], &[0, 0, 0, 168, 0, 0, 0, 34][..]));
    program[39] -= 8;
    program[43] += 8;
    program[304..310].copy_from_slice(&[0, 21, 0, 4, 0, 0]);
    check_font(&format!("/Subtype/TrueType{SIMPLE}"), "2", "(AA)", &program, &[]);
}

#[test]
fn true_type_font_with_keys_is_drawn() {
    let program = base64_bytes(TRUE_TYPE);
    check_font("/Subtype/CIDFontType2/CIDToGIDMap/Identity", "2", "<00010001>", &program, &[]);
    check_font(
        "/Subtype/CIDFontType2/CIDToGIDMap 6 0 R",
        "2",
        "<00050005>",
        &program,
        &[("<<>>", Some(&[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]))],
    );
}

#[test]
fn damaged_fonts_are_replaced() {
    for (kind, key, program) in [("Type1", "", TYPE_ONE), ("Type1", "3", COMPACT), ("TrueType", "2", TRUE_TYPE)] {
        let whole = base64_bytes(program);
        for count in (0..whole.len()).step_by(7) {
            let font = format!("/Font<</F<</Subtype/{kind}/BaseFont/T/FontDescriptor<</FontFile{key} 5 0 R>>{SIMPLE}>>>>");
            let data = file(
                "BT /F 20 Tf (A) Tj ET 1 0 0 rg 30 0 10 20 re f",
                &font,
                "",
                &[("<</Subtype/Type1C>>", Some(&whole[..count]))],
                40,
                20,
                "",
            );
            check(&data, &[(35, 10, RED)], 3);
        }
    }
}

#[test]
fn lengths_of_type_one_fonts_are_checked() {
    let mut key: u16 = 55665;
    let secret: Vec<u8> = b"xxxx/CharStrings 1 dict /A 9223372036854775806 RD abc ND"
        .iter()
        .map(|&byte| {
            let code = byte ^ (key >> 8) as u8;
            key = key.wrapping_add(u16::from(code)).wrapping_mul(52845).wrapping_add(22719);
            code
        })
        .collect();
    let mut program = b"%!PS\n/Encoding StandardEncoding def eexec ".to_vec();
    program.extend_from_slice(&secret);
    let font = format!("/Font<</F<</Subtype/Type1/BaseFont/T/FontDescriptor<</FontFile 5 0 R>>{SIMPLE}>>>>");
    let data = file("BT /F 20 Tf (A) Tj ET", &font, "", &[("<<>>", Some(&program))], 40, 20, "");
    check(&data, &[(4, 10, BLACK), (15, 10, BLACK), (25, 10, WHITE)], 3);
}
