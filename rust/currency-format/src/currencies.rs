use crate::append_grouped_unsigned_integer;
use std::fmt::Write;

#[derive(Clone, Copy, Debug)]
enum Position {
    Left,
    Right,
    LeftSpaced,
    RightSpaced,
}

#[derive(Clone, Copy, Debug)]
pub struct Currency<'a> {
    symbol: &'a str,
    grouping: &'static str,
    decimal: &'static str,
    position: Position,
    digits: u8,
}

impl Currency<'_> {
    pub fn decimal_digits(&self) -> u8 {
        self.digits
    }

    pub fn minor_units(&self, value: f64) -> Option<i64> {
        let rounded = (value * 10u64.pow(self.digits.into()) as f64).round();
        let lower = i64::MIN as f64;
        (lower..-lower).contains(&rounded).then_some(rounded as i64)
    }

    pub fn format(&self, amount: i64, trim_zeros: bool) -> String {
        use Position::*;
        let mut result = String::with_capacity(32 + self.symbol.len());
        if amount < 0 {
            result.push('-');
        }
        if matches!(self.position, Left | LeftSpaced) {
            result.push_str(self.symbol);
        }
        if matches!(self.position, LeftSpaced) {
            result.push(' ');
        }
        let scale = 10u64.pow(self.digits.into());
        let magnitude = amount.unsigned_abs();
        append_grouped_unsigned_integer(magnitude / scale, self.grouping, &mut result);
        let mut fraction = magnitude % scale;
        let mut width = usize::from(self.digits);
        if trim_zeros {
            while width != 0 && fraction.is_multiple_of(10) {
                fraction /= 10;
                width -= 1;
            }
        }
        if width != 0 {
            result.push_str(self.decimal);
            let _ = write!(result, "{fraction:0width$}");
        }
        if matches!(self.position, RightSpaced) {
            result.push(' ');
        }
        if matches!(self.position, Right | RightSpaced) {
            result.push_str(self.symbol);
        }
        result
    }
}

fn table_key(code: &str) -> [u8; 3] {
    let mut key = if code.is_ascii() {
        <[u8; 3]>::try_from(code.as_bytes()).unwrap_or_default()
    } else {
        let upper = code.to_uppercase().replace('\u{212a}', "K");
        <[u8; 3]>::try_from(upper.as_bytes()).unwrap_or_default()
    };
    key.make_ascii_uppercase();
    key
}

pub fn currency(code: &str) -> Currency<'_> {
    use Position::*;
    let key = table_key(code);
    let (symbol, grouping, decimal, position, digits) = match &key {
        b"TON" => ("", ",", ".", Left, 9),
        b"XTR" => ("", ",", ".", Left, 0),
        b"AED" => ("د.إ.\u{200f}", ",", ".", LeftSpaced, 2),
        b"AFN" => ("؋", ",", ".", Left, 2),
        b"ALL" => ("Lek", ".", ",", Right, 2),
        b"AMD" => ("֏", ",", ".", RightSpaced, 2),
        b"ANG" | b"AWG" => ("ƒ", ",", ".", Left, 2),
        b"AOA" => ("Kz", ",", ".", Left, 2),
        b"ARS" | b"COP" => ("$", ".", ",", LeftSpaced, 2),
        b"AUD" | b"BBD" | b"BMD" | b"BSD" | b"CAD" | b"FJD" | b"GYD" | b"KYD" | b"LRD" | b"MXN" | b"NAD" | b"NZD"
        | b"SBD" | b"SGD" | b"SRD" | b"TVD" | b"USD" | b"XCD" => ("$", ",", ".", Left, 2),
        b"AZN" => ("₼", "\u{a0}", ",", RightSpaced, 2),
        b"BAM" => ("КМ", ".", ",", RightSpaced, 2),
        b"BDT" => ("৳", ",", ".", LeftSpaced, 2),
        b"BGN" => ("лв.", "\u{a0}", ",", RightSpaced, 2),
        b"BHD" => ("د.ب.\u{200f}", ",", ".", LeftSpaced, 3),
        b"BIF" => ("FBu", ",", ".", Right, 0),
        b"BND" => ("$", ".", ",", Left, 2),
        b"BOB" => ("Bs", ".", ",", LeftSpaced, 2),
        b"BRL" => ("R$", ".", ",", LeftSpaced, 2),
        b"BTC" => ("Ƀ", ",", ".", Right, 2),
        b"BTN" => ("Nu.", ",", ".", LeftSpaced, 2),
        b"BWP" => ("P", ",", ".", Left, 2),
        b"BYN" => ("BYN", "\u{a0}", ",", RightSpaced, 2),
        b"BYR" => ("р.", "\u{a0}", ",", RightSpaced, 0),
        b"BZD" => ("BZ$", ",", ".", Left, 2),
        b"CDF" => ("FC", ",", ".", Right, 2),
        b"CHF" => ("CHF", "'", ".", RightSpaced, 2),
        b"CLP" => ("$", ".", ",", LeftSpaced, 0),
        b"CNY" => ("¥", ",", ".", Left, 2),
        b"CRC" => ("₡", ".", ",", Left, 2),
        b"CUC" => ("CUC", ",", ".", Left, 2),
        b"CUP" => ("$MN", ",", ".", Left, 2),
        b"CVE" => ("$", ",", ".", Left, 2),
        b"CZK" => ("Kč", "\u{a0}", ",", RightSpaced, 2),
        b"DJF" => ("Fdj", ",", ".", Right, 0),
        b"DKK" => ("kr.", "", ",", RightSpaced, 2),
        b"DOP" => ("RD$", ",", ".", Left, 2),
        b"DZD" => ("د.ج.\u{200f}", ",", ".", LeftSpaced, 2),
        b"EGP" => ("ج.م.\u{200f}", ",", ".", LeftSpaced, 2),
        b"ERN" => ("Nfk", ",", ".", Right, 2),
        b"ETB" => ("ETB", ",", ".", Left, 2),
        b"EUR" => ("€", "\u{a0}", ",", RightSpaced, 2),
        b"FKP" | b"GBP" | b"GIP" | b"SHP" => ("£", ",", ".", Left, 2),
        b"GEL" => ("Lari", "\u{a0}", ",", RightSpaced, 2),
        b"GHS" => ("₵", ",", ".", Left, 2),
        b"GMD" => ("D", ",", ".", Right, 2),
        b"GNF" => ("FG", ",", ".", Right, 0),
        b"GTQ" => ("Q", ",", ".", Left, 2),
        b"HKD" => ("HK$", ",", ".", Left, 2),
        b"HNL" => ("L.", ",", ".", LeftSpaced, 2),
        b"HRK" => ("kn", ".", ",", RightSpaced, 2),
        b"HTG" => ("G", ",", ".", Left, 2),
        b"HUF" => ("Ft", "\u{a0}", ",", RightSpaced, 2),
        b"IDR" => ("Rp", ".", ",", Left, 2),
        b"ILS" => ("₪", ",", ".", LeftSpaced, 2),
        b"INR" => ("₹", ",", ".", Left, 2),
        b"IQD" => ("د.ع.\u{200f}", ",", ".", LeftSpaced, 3),
        b"IRR" => ("﷼", ",", "/", LeftSpaced, 2),
        b"ISK" => ("kr.", ".", ",", RightSpaced, 0),
        b"JMD" => ("J$", ",", ".", Left, 2),
        b"JOD" => ("د.ا.\u{200f}", ",", ".", LeftSpaced, 3),
        b"JPY" => ("¥", ",", ".", Left, 0),
        b"KES" => ("KES", ",", ".", Left, 2),
        b"KGS" => ("сом", "\u{a0}", "-", RightSpaced, 2),
        b"KHR" => ("៛", ",", ".", Right, 2),
        b"KMF" => ("CF", ",", ".", Right, 0),
        b"KRW" => ("₩", ",", ".", Left, 0),
        b"KPW" => ("₩", ",", ".", Left, 2),
        b"KWD" => ("د.ك.\u{200f}", ",", ".", LeftSpaced, 3),
        b"KZT" => ("₸", "\u{a0}", "-", Left, 2),
        b"LAK" => ("₭", ",", ".", Right, 2),
        b"LBP" => ("ل.ل.\u{200f}", ",", ".", LeftSpaced, 2),
        b"LKR" => ("₨", ",", ".", LeftSpaced, 2),
        b"LSL" => ("M", ",", ".", Right, 2),
        b"LYD" => ("د.ل.\u{200f}", ",", ".", Left, 3),
        b"MAD" => ("د.م.\u{200f}", ",", ".", LeftSpaced, 2),
        b"MDL" => ("lei", ",", ".", RightSpaced, 2),
        b"MGA" => ("Ar", ",", ".", Left, 0),
        b"MKD" => ("ден.", ".", ",", RightSpaced, 2),
        b"MMK" | b"PGK" => ("K", ",", ".", Left, 2),
        b"MNT" => ("₮", "\u{a0}", ",", Left, 2),
        b"MOP" => ("MOP$", ",", ".", Left, 2),
        b"MRO" => ("UM", ",", ".", Right, 1),
        b"MTL" => ("₤", ",", ".", Left, 2),
        b"MUR" | b"NPR" | b"PKR" | b"SCR" => ("₨", ",", ".", Left, 2),
        b"MVR" => ("MVR", ",", ".", RightSpaced, 2),
        b"MWK" => ("MK", ",", ".", Left, 2),
        b"MYR" => ("RM", ",", ".", Left, 2),
        b"MZN" => ("MT", ",", ".", Left, 2),
        b"NGN" => ("₦", ",", ".", Left, 2),
        b"NIO" => ("C$", ",", ".", LeftSpaced, 2),
        b"NOK" => ("kr", "\u{a0}", ",", LeftSpaced, 2),
        b"OMR" => ("﷼", ",", ".", LeftSpaced, 3),
        b"PAB" => ("B/.", ",", ".", LeftSpaced, 2),
        b"PEN" => ("S/.", ",", ".", LeftSpaced, 2),
        b"PHP" => ("₱", ",", ".", Left, 2),
        b"PLN" => ("zł", "\u{a0}", ",", RightSpaced, 2),
        b"PYG" => ("₲", ".", ",", LeftSpaced, 0),
        b"QAR" | b"SAR" | b"YER" => ("﷼", ",", ".", LeftSpaced, 2),
        b"RON" => ("lei", ".", ",", RightSpaced, 2),
        b"RSD" => ("Дин.", ".", ",", RightSpaced, 2),
        b"RUB" => ("₽", "\u{a0}", ",", RightSpaced, 2),
        b"RWF" => ("RWF", "\u{a0}", ",", LeftSpaced, 0),
        b"SDD" => ("LSd", ",", ".", Right, 2),
        b"SDG" => ("£\u{200f}", ",", ".", Left, 2),
        b"SEK" => ("kr", ".", ",", RightSpaced, 2),
        b"SLL" => ("Le", ",", ".", Left, 2),
        b"SOS" => ("S", ",", ".", Left, 2),
        b"STD" => ("Db", ",", ".", Left, 2),
        b"SVC" => ("₡", ",", ".", Left, 2),
        b"SYP" => ("£", ",", ".", LeftSpaced, 2),
        b"SZL" => ("E", ",", ".", Left, 2),
        b"THB" => ("฿", ",", ".", Left, 2),
        b"TJS" => ("TJS", "\u{a0}", ";", RightSpaced, 2),
        b"TMT" => ("m", "\u{a0}", ",", Right, 2),
        b"TND" => ("د.ت.\u{200f}", ",", ".", LeftSpaced, 3),
        b"TOP" => ("T$", ",", ".", Left, 2),
        b"TRY" => ("TL", ".", ",", RightSpaced, 2),
        b"TTD" => ("TT$", ",", ".", Left, 2),
        b"TWD" => ("NT$", ",", ".", Left, 2),
        b"TZS" => ("TSh", ",", ".", Left, 2),
        b"UAH" => ("₴", "\u{a0}", ",", Right, 2),
        b"UGX" => ("USh", ",", ".", Left, 0),
        b"UYU" => ("$U", ".", ",", LeftSpaced, 2),
        b"UZS" => ("сўм", "\u{a0}", ",", RightSpaced, 2),
        b"VEB" => ("Bs.", ",", ".", Left, 2),
        b"VEF" => ("Bs. F.", ".", ",", LeftSpaced, 2),
        b"VND" => ("₫", ".", ",", RightSpaced, 0),
        b"VUV" => ("VT", ",", ".", Right, 0),
        b"WON" => ("₩", ",", ".", Left, 2),
        b"WST" => ("WS$", ",", ".", Left, 2),
        b"XAF" => ("F", ",", ".", Right, 0),
        b"XOF" => ("F", "\u{a0}", ",", Right, 0),
        b"XPF" => ("F", ",", ".", Right, 0),
        b"ZAR" => ("R", ",", ".", LeftSpaced, 2),
        b"ZMW" => ("ZK", ",", ".", Left, 2),
        b"UYI" => (code, ",", ".", RightSpaced, 0),
        b"CLF" | b"UYW" => (code, ",", ".", RightSpaced, 4),
        _ => (code, ",", ".", if code.is_empty() { Right } else { RightSpaced }, 2),
    };
    Currency { symbol, grouping, decimal, position, digits }
}
