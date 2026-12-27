#[rustfmt::skip]
pub const WORDS: [&str; 90] = [
    "password", "passcode", "passwort", "qwerty", "qwertz", "azerty", "letmein", "welcome", "monkey", "dragon",
    "master", "sunshine", "princess", "football", "baseball", "soccer", "hockey", "iloveyou", "admin", "login",
    "hello", "shadow", "superman", "batman", "trustno1", "freedom", "whatever", "secret", "summer", "winter",
    "spring", "autumn", "love", "telegram", "google", "apple", "starwars", "pokemon", "killer", "hunter",
    "access", "flower", "computer", "internet", "samsung", "iphone", "pass", "test", "guest", "user",
    "root", "changeme", "default", "family", "friend", "angel", "charlie", "michael", "jordan", "thomas",
    "daniel", "jessica", "ashley", "ranger", "buster", "cookie", "cheese", "banana", "orange", "purple",
    "chocolate", "january", "february", "march", "april", "june", "july", "august", "september", "october",
    "november", "december", "monday", "friday", "sunday", "пароль", "привет", "любовь", "солнышко", "котик",
];

#[rustfmt::skip]
pub const LINES: [&str; 19] = [
    "abcdefghijklmnopqrstuvwxyz", "0123456789", "qwertyuiop", "asdfghjkl", "zxcvbnm", "1qaz", "2wsx",
    "3edc", "4rfv", "5tgb", "6yhn", "7ujm", "8ik", "9ol",
    "0p", "абвгдеёжзийклмнопрстуфхцчшщъыьэюя", "йцукенгшщзхъ", "фывапролджэ", "ячсмитьбю",
];

#[rustfmt::skip]
pub const SUBSTITUTIONS: [(char, &str); 12] = [
    ('@', "a"), ('4', "a"), ('8', "b"), ('3', "e"), ('1', "il"), ('!', "il"), ('|', "il"), ('0', "o"), ('$', "s"), ('5', "s"), ('7', "t"), ('+', "t"),
];

#[rustfmt::skip]
pub const NEWER: [(char, char); 32] = [
    ('\u{558}', '\u{558}'), ('\u{58B}', '\u{58C}'), ('\u{5C8}', '\u{5C9}'), ('\u{208F}', '\u{208F}'), ('\u{209D}', '\u{209F}'),
    ('\u{A7DD}', '\u{A7DD}'), ('\u{A7E2}', '\u{A7E2}'), ('\u{AB6C}', '\u{AB6D}'), ('\u{107BB}', '\u{107BF}'), ('\u{10ECB}', '\u{10ECD}'),
    ('\u{10ED9}', '\u{10EEE}'), ('\u{10EF3}', '\u{10EF3}'), ('\u{10EF5}', '\u{10EF5}'), ('\u{10EF7}', '\u{10EF8}'), ('\u{11B0A}', '\u{11B0A}'),
    ('\u{11DF0}', '\u{11DF1}'), ('\u{1246F}', '\u{1246F}'), ('\u{12475}', '\u{1247F}'), ('\u{12550}', '\u{12686}'), ('\u{18CD6}', '\u{18CDA}'),
    ('\u{18D1F}', '\u{18D20}'), ('\u{18E00}', '\u{19191}'), ('\u{191A0}', '\u{191D2}'), ('\u{1B123}', '\u{1B128}'), ('\u{1B168}', '\u{1B168}'),
    ('\u{1D6A6}', '\u{1D6A6}'), ('\u{1DF1F}', '\u{1DF24}'), ('\u{1DF2B}', '\u{1DF81}'), ('\u{1DF90}', '\u{1DF96}'), ('\u{1DFCD}', '\u{1DFFF}'),
    ('\u{2B81E}', '\u{2B81E}'), ('\u{3D000}', '\u{3FC3F}'),
];

#[rustfmt::skip]
pub const APPLE_LETTERS: [(char, char); 5] = [
    ('\u{F882}', '\u{F882}'), ('\u{F89A}', '\u{F89E}'), ('\u{F8A2}', '\u{F8A7}'), ('\u{F8B8}', '\u{F8B8}'),
    ('\u{F8C1}', '\u{F8D6}'),
];
