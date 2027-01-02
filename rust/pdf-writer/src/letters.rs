use crate::Host;
use crate::typeface::Typeface;
use std::borrow::Cow;
use std::collections::HashMap;
use std::ops::RangeInclusive;

const SHAPED_SCRIPTS: [RangeInclusive<char>; 14] = [
    '\u{590}'..='\u{8FF}',
    '\u{900}'..='\u{DFF}',
    '\u{E00}'..='\u{FFF}',
    '\u{1000}'..='\u{109F}',
    '\u{1700}'..='\u{18AF}',
    '\u{1900}'..='\u{1C7F}',
    '\u{202B}'..='\u{202B}',
    '\u{202E}'..='\u{202E}',
    '\u{2067}'..='\u{2067}',
    '\u{A800}'..='\u{AAFF}',
    '\u{FB1D}'..='\u{FDFF}',
    '\u{FE70}'..='\u{FEFE}',
    '\u{10800}'..='\u{11FFF}',
    '\u{1E800}'..='\u{1EFFF}',
];
const COMMON: usize = 0x590;

pub fn needs_shaping(text: &str) -> bool {
    let is_shaped = |scalar: char| scalar >= '\u{590}' && SHAPED_SCRIPTS.iter().any(|script| script.contains(&scalar));
    !text.is_ascii() && text.chars().any(is_shaped)
}

/// Every non-ASCII opening bracket (general category Ps) that the list above does not name: none may end a line.
const OPENING_BRACKETS: &str = "\u{f3a}\u{f3c}\u{169b}\u{201a}\u{201e}\u{2045}\u{207d}\u{208d}\u{2308}\u{230a}\u{2768}\u{276a}\u{276c}\u{276e}\u{2770}\u{2772}\u{2774}\u{27c5}\u{27e6}\u{27e8}\u{27ea}\u{27ec}\u{27ee}\u{2983}\u{2985}\u{2987}\u{2989}\u{298b}\u{298d}\u{298f}\u{2991}\u{2993}\u{2995}\u{2997}\u{29d8}\u{29da}\u{29fc}\u{2e22}\u{2e24}\u{2e26}\u{2e28}\u{2e42}\u{2e55}\u{2e57}\u{2e59}\u{2e5b}\u{fd3f}\u{fe17}\u{fe35}\u{fe37}\u{fe39}\u{fe3b}\u{fe3d}\u{fe3f}\u{fe41}\u{fe43}\u{fe47}\u{fe59}\u{fe5b}\u{fe5d}\u{2329}";
/// Every non-ASCII closing bracket (Pe) that the list above does not name, and the small and vertical forms of the
/// comma, full stop, colon and exclamation marks: none may start a line.
const CLOSING_BRACKETS: &str = "\u{f3b}\u{f3d}\u{169c}\u{2046}\u{207e}\u{208e}\u{2309}\u{230b}\u{2769}\u{276b}\u{276d}\u{276f}\u{2771}\u{2773}\u{2775}\u{27c6}\u{27e7}\u{27e9}\u{27eb}\u{27ed}\u{27ef}\u{2984}\u{2986}\u{2988}\u{298a}\u{298c}\u{298e}\u{2990}\u{2992}\u{2994}\u{2996}\u{2998}\u{29d9}\u{29db}\u{29fd}\u{2e23}\u{2e25}\u{2e27}\u{2e29}\u{2e56}\u{2e58}\u{2e5a}\u{2e5c}\u{fd3e}\u{fe18}\u{fe36}\u{fe38}\u{fe3a}\u{fe3c}\u{fe3e}\u{fe40}\u{fe42}\u{fe44}\u{fe48}\u{fe5a}\u{fe5c}\u{fe5e}\u{232a}\u{fe50}\u{fe51}\u{fe52}\u{fe54}\u{fe55}\u{fe56}\u{fe57}\u{fe10}\u{fe11}\u{fe12}\u{fe13}\u{fe14}\u{fe15}\u{fe16}";

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Kind {
    #[default]
    Unknown,
    Missing,
    Plain,
    Space,
    WideSpace,
    Tab,
    Hyphen,
    Ideograph,
    Opening,
    Closing,
}

impl Kind {
    pub fn is_space(self) -> bool {
        matches!(self, Self::Space | Self::WideSpace)
    }

    pub fn can_break_before(self, next: Self) -> bool {
        self != Self::Opening
            && next != Self::Closing
            && (matches!(
                self,
                Self::Space | Self::WideSpace | Self::Tab | Self::Hyphen | Self::Ideograph | Self::Closing
            ) || matches!(next, Self::Ideograph | Self::WideSpace | Self::Opening))
    }
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Letter {
    pub advance: f64,
    pub code: u32,
    pub count: u32,
    pub face: u32,
    pub kind: Kind,
}

#[derive(Default)]
struct Letters<'t> {
    common: Vec<Letter>,
    others: HashMap<&'t str, Letter>,
    absent: HashMap<&'t str, Letter>,
}

pub struct Fonts<'t, 'a> {
    pub typefaces: Vec<Typeface<'a>>,
    pub parts: Vec<(u16, f64)>,
    loaded: HashMap<usize, Option<usize>>,
    fallbacks: HashMap<(char, usize), Option<usize>>,
    primaries: HashMap<usize, usize>,
    letters: Vec<Letters<'t>>,
}

impl<'t, 'a> Fonts<'t, 'a> {
    pub fn new() -> Self {
        Self {
            typefaces: Vec::new(),
            parts: Vec::new(),
            loaded: HashMap::new(),
            fallbacks: HashMap::new(),
            primaries: HashMap::new(),
            letters: Vec::new(),
        }
    }

    pub fn primary(&mut self, font: usize, host: &mut impl Host<'a>) -> Option<usize> {
        if let Some(&face) = self.primaries.get(&font) {
            return Some(face);
        }
        let named = host.font_file(font).and_then(|file| self.load(file, host));
        let face = match named {
            Some(face) => face,
            None => {
                let file = host.plain_font_file(font)?;
                self.load(file, host)?
            }
        };
        self.primaries.insert(font, face);
        Some(face)
    }

    fn load(&mut self, file: usize, host: &mut impl Host<'a>) -> Option<usize> {
        if let Some(&known) = self.loaded.get(&file) {
            return known;
        }
        let index = host.open(file).and_then(|font| Typeface::new(file, font)).map(|typeface| {
            self.typefaces.push(typeface);
            self.letters.push(Letters::default());
            self.typefaces.len() - 1
        });
        self.loaded.insert(file, index);
        index
    }

    fn fallback(&mut self, scalar: char, font: usize, host: &mut impl Host<'a>) -> Option<usize> {
        if let Some(&known) = self.fallbacks.get(&(scalar, font)) {
            return known;
        }
        let found = host.font_file_containing(scalar, font).and_then(|file| self.load(file, host));
        self.fallbacks.insert((scalar, font), found);
        found
    }

    #[inline]
    pub fn letter(
        &mut self,
        cluster: &'t str,
        first: char,
        face: usize,
        font: usize,
        host: &mut impl Host<'a>,
    ) -> Option<Letter> {
        let letter = self.own_letter(cluster, first, face, host)?;
        match letter.kind {
            Kind::Missing => self.missing_letter(cluster, first, face, font, char::from_u32(letter.code)?, host),
            _ => Some(letter),
        }
    }

    fn missing_letter(
        &mut self,
        cluster: &'t str,
        first: char,
        face: usize,
        font: usize,
        missing: char,
        host: &mut impl Host<'a>,
    ) -> Option<Letter> {
        if let Some(other) = self.fallback(missing, font, host) {
            let letter = self.own_letter(cluster, first, other, host)?;
            if letter.kind != Kind::Missing {
                return Some(letter);
            }
        }
        if let Some(&letter) = self.letters[face].absent.get(cluster) {
            return Some(letter);
        }
        let letter = self.shaped(cluster, first, face, vec![(0, cluster.to_owned())])?;
        self.letters[face].absent.insert(cluster, letter);
        Some(letter)
    }

    #[inline]
    fn own_letter(&mut self, cluster: &'t str, first: char, face: usize, host: &mut impl Host<'a>) -> Option<Letter> {
        let letters = &self.letters[face];
        let is_common = (first as usize) < COMMON && cluster.len() == first.len_utf8();
        let known = if is_common { letters.common.get(first as usize) } else { letters.others.get(cluster) };
        if let Some(&letter) = known.filter(|letter| letter.kind != Kind::Unknown) {
            return Some(letter);
        }
        let letter = self.new_letter(cluster, first, face, host)?;
        let letters = &mut self.letters[face];
        if is_common {
            letters.common.resize(COMMON, Letter::default());
            letters.common[first as usize] = letter;
        } else {
            letters.others.insert(cluster, letter);
        }
        Some(letter)
    }

    #[cold]
    fn new_letter(&mut self, cluster: &str, first: char, face: usize, host: &mut impl Host<'a>) -> Option<Letter> {
        let letter = Letter { face: face as u32, ..Letter::default() };
        if cluster == "\t" || first.is_control() || first == '\u{FFFC}' {
            let kind = if cluster == "\t" { Kind::Tab } else { Kind::Plain };
            return Some(Letter { kind, ..letter });
        }
        let composed = if cluster.is_ascii() { cluster.into() } else { Cow::Owned(host.composed(cluster)) };
        match self.typefaces[face].shape(cluster, &composed) {
            Some(shape) => self.shaped(cluster, first, face, shape),
            None => {
                let missing = self.typefaces[face].missing(cluster).unwrap_or(first);
                Some(Letter { kind: Kind::Missing, code: missing.into(), ..letter })
            }
        }
    }

    fn shaped(&mut self, cluster: &str, first: char, face: usize, shape: Vec<(u16, String)>) -> Option<Letter> {
        let start = self.parts.len();
        let typeface = &mut self.typefaces[face];
        for (glyph, text) in shape {
            let advance = typeface.font.advance(glyph);
            self.parts.push((typeface.code(glyph, &text)?, advance));
        }
        let kind = match first {
            '\u{A0}' | '\u{202F}' | '\u{2007}' => Kind::Plain,
            '\u{3000}' => Kind::WideSpace,
            '〈' | '《' | '「' | '『' | '【' | '〔' | '〖' | '〘' | '〚' | '〝' | '（' | '［' | '｛' | '｟' | '｢' => {
                Kind::Opening
            }
            '、' | '。' | '〉' | '》' | '」' | '』' | '】' | '〕' | '〗' | '〙' | '〛' | '〞' | '〟' | '！' | '）'
            | '，' | '．' | '：' | '；' | '？' | '］' | '｝' | '｠' | '｡' | '｣' | '､' | '…' | '‥' | '‼' | '⁇' | '⁈' | '⁉'
            | '・' | 'ー' | '々' | '〻' | '〜' | '゠' | '゛' | '゜' | 'ゝ' | 'ゞ' | 'ヽ' | 'ヾ'
            | 'ぁ' | 'ぃ' | 'ぅ' | 'ぇ' | 'ぉ' | 'っ' | 'ゃ' | 'ゅ' | 'ょ' | 'ゎ' | 'ゕ' | 'ゖ'
            | 'ァ' | 'ィ' | 'ゥ' | 'ェ' | 'ォ' | 'ッ' | 'ャ' | 'ュ' | 'ョ' | 'ヮ' | 'ヵ' | 'ヶ'
            | '\u{31F0}'..='\u{31FF}' => Kind::Closing,
            '\u{2E80}'..='\u{9FFF}'
            | '\u{AC00}'..='\u{D7AF}'
            | '\u{F900}'..='\u{FAFF}'
            | '\u{FF00}'..='\u{FF60}'
            | '\u{20000}'..='\u{3FFFF}' => Kind::Ideograph,
            _ if OPENING_BRACKETS.contains(first) => Kind::Opening,
            _ if CLOSING_BRACKETS.contains(first) => Kind::Closing,
            _ if first.is_whitespace() => Kind::Space,
            _ if cluster == "-" => Kind::Hyphen,
            _ => Kind::Plain,
        };
        let letter = Letter { face: face as u32, kind, ..Letter::default() };
        Some(match self.parts[start..] {
            [(code, advance)] => {
                self.parts.truncate(start);
                Letter { advance, code: code.into(), count: 1, ..letter }
            }
            [] => letter,
            _ => Letter { code: start as u32, count: (self.parts.len() - start) as u32, ..letter },
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::test_font::TestFont;

    const PLAIN: usize = usize::MAX;

    struct Files<'a>(&'a [Vec<u8>]);

    impl<'a> Host<'a> for Files<'a> {
        fn font_file(&mut self, font: usize) -> Option<usize> {
            Some(font)
        }

        fn plain_font_file(&mut self, _: usize) -> Option<usize> {
            Some(PLAIN)
        }

        fn font_file_containing(&mut self, _: char, _: usize) -> Option<usize> {
            Some(PLAIN - 1)
        }

        fn open(&mut self, file: usize) -> Option<&'a [u8]> {
            self.0.get(PLAIN - file).map(Vec::as_slice)
        }

        fn composed(&mut self, letter: &str) -> String {
            letter.replace("a\u{327}", "b")
        }
    }

    #[test]
    fn letters_are_kept_for_each_face_and_not_for_each_requested_font() {
        let files = [TestFont::new("ab\u{308}").bytes(), TestFont::new("漢").bytes()];
        let (mut host, mut fonts) = (Files(&files), Fonts::new());
        for font in 0..1000 {
            let face = fonts.primary(font, &mut host).expect("a face");
            for cluster in ["a", "b", "漢", "字", "a\u{301}", "b\u{308}"] {
                let first = cluster.chars().next().expect("a letter");
                assert!(fonts.letter(cluster, first, face, font, &mut host).is_some());
            }
        }
        assert_eq!((fonts.typefaces.len(), fonts.letters.len(), fonts.parts.len()), (2, 2, 2));
        let kept = |letters: &Letters| [letters.common.len(), letters.others.len(), letters.absent.len()];
        assert_eq!(fonts.letters.iter().map(kept).collect::<Vec<_>>(), [[COMMON, 4, 2], [0, 3, 0]]);
    }

    #[test]
    fn the_caller_composes_letters() {
        let files = [TestFont::new("a\u{327}b").bytes()];
        let (mut host, mut fonts) = (Files(&files), Fonts::new());
        let face = fonts.primary(0, &mut host).expect("a face");
        let letter = fonts.letter("a\u{327}", 'a', face, 0, &mut host).expect("a letter");
        let typeface = &fonts.typefaces[face];
        let code = &typeface.codes[letter.code as usize];
        assert_eq!((letter.count, code.glyph, typeface.text_of(code)), (1, 3, "a\u{327}"));
    }

    #[test]
    fn a_rare_letter_takes_the_room_of_one() {
        let text: String = (0x3400..0x2_0000).step_by(256).filter_map(char::from_u32).collect();
        let files = [TestFont::new(&text).bytes()];
        let (mut host, mut fonts) = (Files(&files), Fonts::new());
        let face = fonts.primary(0, &mut host).expect("a face");
        for (at, first) in text.char_indices() {
            assert!(fonts.letter(&text[at..at + first.len_utf8()], first, face, 0, &mut host).is_some());
        }
        assert_eq!(fonts.letters[face].others.len(), text.chars().count());
        assert!(fonts.letters[face].common.is_empty());
    }
}
