use telegram_currency_format::currency;

#[test]
fn chilean_unit_of_account_and_uruguayan_codes_use_their_iso_4217_minor_units() {
    // ISO 4217 / CLDR: CLF and UYW have 4 minor digits, UYI has none.
    assert_eq!(currency("CLF").decimal_digits(), 4);
    assert_eq!(currency("CLF").format(1234567, true), "123.4567 CLF");
    assert_eq!(currency("UYW").minor_units(1.2345), Some(12345));
    assert_eq!(currency("UYW").format(-12345, false), "-1.2345 UYW");
    assert_eq!(currency("UYI").decimal_digits(), 0);
    assert_eq!(currency("UYI").minor_units(1500.0), Some(1500));
    assert_eq!(currency("UYI").format(1500, false), "1,500 UYI");
    // Unknown codes still default to two digits.
    assert_eq!(currency("XYZ").decimal_digits(), 2);
}

#[test]
fn seven_more_codes_use_their_iso_4217_minor_units() {
    // ISO 4217 list of currency codes: XAF has 0 minor units like XOF and XPF; BTN, CVE, KHR, KPW, LAK and TMT have 2.
    assert_eq!(currency("XAF").decimal_digits(), 0);
    assert_eq!(currency("XAF").minor_units(1500.0), Some(1500));
    assert_eq!(currency("XAF").format(1500, false), "1,500F");
    for code in ["BTN", "CVE", "KHR", "KPW", "LAK", "TMT"] {
        assert_eq!(currency(code).decimal_digits(), 2, "{code}");
        assert_eq!(currency(code).minor_units(19.99), Some(1999), "{code}");
    }
    assert_eq!(currency("CVE").format(123456, false), "$1,234.56");
    assert_eq!(currency("TMT").format(123456, false), "1\u{a0}234,56m");
    assert_eq!(currency("BTN").format(123456, false), "Nu. 1,234.56");
    // The codes that were right stay: the standard gives 0 to JPY and KRW, 3 to IQD, 2 to HUF.
    for (code, digits) in [("JPY", 0), ("KRW", 0), ("XOF", 0), ("XPF", 0), ("IQD", 3), ("HUF", 2)] {
        assert_eq!(currency(code).decimal_digits(), digits, "{code}");
    }
}
