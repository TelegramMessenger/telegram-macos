use telegram_currency_format::{append_grouped_unsigned_integer, currency, language_hash, plural_form};

pub fn answer(line: &str) -> String {
    let mut fields = line.split_ascii_whitespace();
    let mut word = || fields.next().unwrap();
    match word() {
        "P" => {
            let code = word();
            let entry = currency(if code == "-" { "" } else { code }).unwrap();
            let amount = word().parse().unwrap();
            let trim = word() == "1";
            let value = f64::from_bits(u64::from_str_radix(word(), 16).unwrap());
            let units = entry.minor_units(value).map_or_else(|| "nil".to_owned(), |v| v.to_string());
            format!("{} {units} {}", entry.decimal_digits(), entry.format(amount, trim))
        }
        "L" => {
            let language = language_hash(word());
            let form = plural_form(language, word().parse().unwrap());
            format!("{language} {form:?}").to_ascii_lowercase()
        }
        "G" => {
            let value = word().parse().unwrap();
            let hex = word();
            let bytes: Vec<_> =
                (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect();
            let separator = std::str::from_utf8(&bytes).unwrap();
            let mut out = String::new();
            append_grouped_unsigned_integer(value, separator, &mut out);
            format!("{} {:?}", language_hash(separator), out.as_bytes())
        }
        _ => panic!("unknown case"),
    }
}
