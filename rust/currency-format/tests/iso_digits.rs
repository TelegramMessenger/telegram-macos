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
