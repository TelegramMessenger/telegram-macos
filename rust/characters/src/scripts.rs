const RAISED_DIGITS: [char; 10] = ['⁰', '¹', '²', '³', '⁴', '⁵', '⁶', '⁷', '⁸', '⁹'];
const LOWERED_DIGITS: [char; 10] = ['₀', '₁', '₂', '₃', '₄', '₅', '₆', '₇', '₈', '₉'];

/// Spells `text` with the raised (`raised`) or lowered digits and signs of
/// Unicode, or returns `None` when a character has no such form.
pub fn shifted(text: &str, raised: bool) -> Option<String> {
    let digits = if raised { &RAISED_DIGITS } else { &LOWERED_DIGITS };
    let mut result = String::with_capacity(text.len() * 3);
    for c in text.chars() {
        result.push(match c {
            '0'..='9' => digits[usize::from(c as u8 - b'0')],
            '+' if raised => '⁺',
            '+' => '₊',
            '-' | '−' if raised => '⁻',
            '-' | '−' => '₋',
            '=' if raised => '⁼',
            '=' => '₌',
            '(' if raised => '⁽',
            '(' => '₍',
            ')' if raised => '⁾',
            ')' => '₎',
            'n' if raised => 'ⁿ',
            'i' if raised => 'ⁱ',
            _ => return None,
        });
    }
    Some(result)
}
