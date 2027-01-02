/// Spells `text` with the raised (`raised`) or lowered digits and signs of
/// Unicode, or returns `None` when a character has no such form.
pub fn shifted(text: &str, raised: bool) -> Option<String> {
    text.chars()
        .map(|c| {
            let (digits, signs) = if raised {
                ("⁰¹²³⁴⁵⁶⁷⁸⁹", "⁺⁻⁻⁼⁽⁾ⁿⁱ")
            } else {
                ("₀₁₂₃₄₅₆₇₈₉", "₊₋₋₌₍₎")
            };
            match c.to_digit(10) {
                Some(digit) => digits.chars().nth(digit as usize),
                None => "+-−=()ni".chars().zip(signs.chars()).find(|pair| pair.0 == c).map(|pair| pair.1),
            }
        })
        .collect()
}
