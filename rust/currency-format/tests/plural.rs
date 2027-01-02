use telegram_currency_format::{Form::*, language_code_hash, language_hash, language_prefix_hash, plural_form};

#[test]
fn language_codes() {
    for (code, expected) in [
        ("RU", 0x7275), ("EN_us", 0x656e), ("PT-BR-raw", 0x7074),
        ("sr-Latn-RS", 0x7372), ("sr_Latn-raw", 0x7372), ("pt-BR_foo-raw", 0x742d6272),
        ("abcdE", 0x62636465), ("RU\0extra", 0x7275), ("en_\u{301}ABCD", 0x61626364),
        ("", 0), ("É", language_hash("é")), ("ΔΣ", language_hash("δς")),
        ("en-GB\n", 0x656e), ("en-GB\n-more", language_hash("en-gb\n-more")),
        ("en-foo-raw", 0x656e), ("en-foo-RAW", language_hash("en-foo-raw")),
    ] {
        assert_eq!(language_code_hash(code, ""), expected, "{code}");
    }
    assert_eq!(language_prefix_hash("pt-BR", "PT"), 0x742d6272);
    for region in ["AO", "CH", "CV", "FR", "GQ", "GW", "LU", "MO", "MZ", "PT", "ST", "TL"] {
        assert_eq!(language_code_hash(&format!("PT-Latn-{region}"), region), language_hash("pt-pt"));
    }
}

#[test]
fn known_plural_rules() {
    let cases: &[(&str, &[i32], &[telegram_currency_format::Form])] = &[
        ("ars-SA", &[0, 1, 2, 3, 10, 11, 99, 100, 102, 103], &[Zero, One, Two, Few, Few, Many, Many, Other, Other, Few]),
        ("iw-IL", &[0, 1, 2, 3], &[Other, One, Two, Other]),
        ("ji", &[0, 1, 2], &[Other, One, Other]),
        ("vi-VN", &[0, 1, 2], &[One, One, Other]),
        ("cv", &[0, 1, 2], &[Zero, One, Other]),
        ("blo", &[0, 1, 2], &[Zero, One, Other]),
        ("ru", &[1, 2, 5, 11, 12, 21, i32::MIN, i32::MAX], &[One, Few, Many, Many, Many, One, Other, Many]),
        ("ar", &[0, 1, 2, 3, 10, 11, 99, 100, -1], &[Zero, One, Two, Few, Few, Many, Many, Other, Other]),
        ("cy", &[0, 1, 2, 3, 6, 8], &[Zero, One, Two, Few, Many, Other]),
        ("lv", &[-10, 0, 1, 9, 10, 11, 19, 20, 21, 22], &[Other, Zero, One, Other, Zero, Zero, Zero, Zero, One, Other]),
        ("lv-LV", &[111], &[Zero]),
        ("lv_LV", &[119], &[Zero]),
        ("pt_AO", &[0, 1], &[Other, One]),
        ("ru-RU", &[2], &[Few]),
        ("sr-Latn", &[3], &[Few]),
        ("pt-BR", &[0, 1, 2, 1_000_000], &[One, One, Other, Many]),
        ("pt-PT", &[0, 1, 2, 1_000_000], &[Other, One, Other, Many]),
        ("mt", &[0, 1, 2, 3, 10, 11, 19, 20, 102, 103, 111], &[Few, One, Two, Few, Few, Many, Many, Other, Other, Few, Many]),
        ("fr", &[0, 1, 2, 999_999, 1_000_000, 1_000_001, 2_000_000], &[One, One, Other, Other, Many, Other, Many]),
        ("es", &[0, 1, 2, 999_999, 1_000_000, 1_000_001, 2_000_000], &[Other, One, Other, Other, Many, Other, Many]),
        ("it", &[0, 1, 2, 999_999, 1_000_000, 1_000_001, 2_000_000], &[Other, One, Other, Other, Many, Other, Many]),
        ("ca", &[0, 1, 2, 999_999, 1_000_000, 1_000_001, 2_000_000], &[Other, One, Other, Other, Many, Other, Many]),
        ("is", &[1, 11, 21, 101, 111], &[One, Other, One, One, Other]),
        ("mk", &[1, 11, 21, 111, 121], &[One, Other, One, Other, One]),
        ("es-419", &[1], &[One]),
        ("fr-CA", &[1], &[One]),
        ("en-translationpack", &[1], &[Other]),
        ("en-foo", &[1], &[Other]),
        ("pt-PT", &[i32::MIN, -1_000_000, -2, -1], &[Other, Many, Other, One]),
        ("pt-BR", &[i32::MIN, -1], &[Other, One]),
        ("be", &[4, -10, -1, 112], &[Few, Many, Other, Many]),
        ("hr", &[1, 4, 5, 11, 12, 21, 22, 111], &[One, Few, Other, Other, Other, One, Few, Other]),
        ("lt", &[0, 1, 2, 9, 10, 11, 19, 21, 22, 111, -1], &[Other, One, Few, Few, Other, Other, Other, One, Few, Other, Other]),
        ("ksh", &[0, 1, 2], &[Zero, One, Other]),
        ("lag", &[0, 1, 2], &[Zero, One, Other]),
        ("shi", &[0, 1, 2, 10, 11], &[One, One, Few, Few, Other]),
        ("he", &[0, 1, 2, 3, 10, 20, 21, -10], &[Other, One, Two, Other, Other, Other, Other, Other]),
        ("cs", &[0, 1, 2, 4, 5, 22], &[Other, One, Few, Few, Other, Other]),
        ("sk", &[1, 3, 5], &[One, Few, Other]),
        ("br", &[0, 1, 2, 3, 4, 5, 9, 10, 11, 12, 19, 21, 22, 29, 71, 72, 73, 91, 92, 99, 1_000_000], &[Other, One, Two, Few, Few, Other, Few, Other, Other, Other, Other, One, Two, Few, Other, Other, Other, Other, Other, Other, Many]),
        ("sl", &[0, 1, 2, 3, 4, 5, 101, 102, 104, 105], &[Other, One, Two, Few, Few, Other, One, Two, Few, Other]),
        ("pl", &[0, 1, 2, 4, 5, 11, 12, 14, 21, 22, 25, 112, -1, -10], &[Many, One, Few, Few, Many, Many, Many, Many, Many, Few, Many, Many, Other, Many]),
        ("gd", &[0, 1, 2, 3, 10, 11, 12, 13, 19, 20], &[Other, One, Two, Few, Few, One, Two, Few, Few, Other]),
        ("gv", &[0, 1, 2, 3, 11, 12, 20, 21, 30, 40], &[Few, One, Two, Other, One, Two, Few, One, Other, Few]),
        ("kw", &[0, 1, 2, 3, 22, 23, 41, 42, 81, 100, 1_000, 20_000, 40_000, 100_000, 1_000_000], &[Zero, One, Two, Few, Two, Few, Many, Two, Many, Other, Two, Two, Two, Two, Other]),
        ("fil", &[0, 1, 2, 3, 4, 6, 9, 13, 14, 16, 19, 20], &[One, One, One, One, Other, Other, Other, One, Other, Other, Other, One]),
        ("tl", &[4, 8], &[Other, One]),
        ("gl", &[1, 2, 999_999, 1_000_000, 2_000_000], &[One, Other, Other, Many, Many]),
        ("scn", &[1, 1_000_000], &[One, Many]),
        ("lld", &[1, 2, 999_999, 1_000_000], &[One, Other, Other, Many]),
        ("vec", &[1, 2, 2_000_000], &[One, Other, Many]),
        ("ceb", &[0, 1, 3, 4, 6, 9, 10, 14, 24], &[One, One, One, Other, Other, Other, One, Other, Other]),
        ("sat", &[1, 2, 3], &[One, Two, Other]),
        ("dsb", &[1, 2, 3, 4, 5, 101, 102, 103, 111], &[One, Two, Few, Few, Other, One, Two, Few, Other]),
        ("hsb", &[1, 2, 3, 4, 5, 101, 102, 103, 111], &[One, Two, Few, Few, Other, One, Two, Few, Other]),
        ("sgs", &[1, 2, 3, 9, 10, 11, 12, 19, 21, 22, 102, 111], &[One, Two, Few, Few, Other, Other, Other, Other, One, Few, Few, Other]),
        ("prg", &[0, 1, 9, 10, 11, 19, 20, 21], &[Zero, One, Other, Zero, Zero, Zero, Zero, One]),
        ("ro", &[0, 1, 2, 19, 20, 100, 101, 119, 120], &[Few, One, Few, Few, Other, Other, Few, Few, Other]),
        ("mo", &[2, 20], &[Few, Other]),
        ("ga", &[0, 1, 2, 3, 6, 7, 10, 11], &[Other, One, Two, Few, Few, Many, Many, Other]),
        ("ff", &[0, 1, 2, 1_000_000], &[One, One, Other, Other]),
        ("kab", &[0, 1, 2], &[One, One, Other]),
        ("iu", &[0, 1, 2, 3], &[Other, One, Two, Other]),
        ("sms", &[1, 2, 3], &[One, Two, Other]),
        ("tzm", &[0, 1, 2, 10, 11, 99, 100], &[One, One, Other, Other, One, One, Other]),
        ("de", &[-1, 0, 1, 2, 1_000_000], &[Other, Other, One, Other, Other]),
        ("zu", &[-1], &[Other]),
        ("xx", &[0, 1, 2, i32::MIN, i32::MAX], &[Other, Other, Other, Other, Other]),
    ];
    for &(code, counts, expected) in cases {
        let region = match code {
            "pt_AO" => "AO",
            "pt-PT" => "PT",
            "pt-BR" => "BR",
            _ => "",
        };
        let hash = language_code_hash(code, region);
        assert_eq!(counts.iter().map(|&n| plural_form(hash, n)).collect::<Vec<_>>(), expected, "{code}");
    }
    for (codes, zero) in [
        ("an az bal ce hu ia ie io ka lij sc sd sdh tr ug uz yi", Other),
        ("as bho bn csw doi fa gu hy kn kok pa pcm si tg zu", One),
    ] {
        for code in codes.split_whitespace() {
            let hash = language_code_hash(code, "");
            assert_eq!([0, 1, 2, 11, 21].map(|n| plural_form(hash, n)), [zero, One, Other, Other, Other], "{code}");
        }
    }
}
