use loom_bridge::{LoomBridgeAnswer, bytes};
use std::collections::{BTreeMap, HashMap};
use telegram_pdf_writer::{
    Alignment, Host, Layout, MAXIMUM_OUTLINE_BYTES, Run, Style, document, is_usable, needs_shaping,
};

loom_bridge::border! {
    answer telegram_pdf_write = write;
}

const OWN: u32 = u32::MAX;
const PLAIN: u32 = u32::MAX - 1;
const NO_FILE: u32 = u32::MAX;
const OUTLINE: u32 = u32::MAX - 1;

fn write(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match id {
        0 => written(input),
        1 => needs_shaping(std::str::from_utf8(input).ok()?).then(Vec::new),
        2 => is_usable(input).then(Vec::new),
        _ => None,
    })
}

fn written(mut input: &[u8]) -> Option<Vec<u8>> {
    let [width, height, margin] = numbers(&mut input)?;
    let (maximum_pages, maximum_bytes, length) = (size(&mut input)?, size(&mut input)?, size(&mut input)?);
    let layout = Layout { width, height, margin, maximum_pages, maximum_bytes };
    let text = std::str::from_utf8(take(&mut input, length)?).ok()?;
    let units = text.encode_utf16().count();
    let mut runs: Vec<Run> = Vec::new();
    while runs.last().map_or(0, |run| run.end) < units {
        let next = run(&mut input)?;
        if next.style.font > runs.len() || runs.last().is_some_and(|last| last.end >= next.end) {
            return None;
        }
        runs.push(next);
    }
    let fonts = runs.iter().map(|run| run.style.font as u32 + 1).max().unwrap_or(0);
    let mut answers = Answers { fonts, ..Answers::default() };
    while !input.is_empty() {
        answers.add(&mut input)?;
    }
    let has_outlines = !answers.outlines.is_empty();
    for is_dry in [true, false].into_iter().skip(usize::from(has_outlines)) {
        answers.is_dry = is_dry;
        let file = document(text, &runs, &layout, &mut answers);
        let questions = answers.questions();
        if !questions.is_empty() {
            return Some([0].into_iter().chain(questions.into_iter().flatten().flat_map(u32::to_le_bytes)).collect());
        }
        if !is_dry || file.is_none() {
            return file;
        }
    }
    None
}

fn take<'a>(input: &mut &'a [u8], count: usize) -> Option<&'a [u8]> {
    let (head, rest) = input.split_at_checked(count)?;
    *input = rest;
    Some(head)
}

fn numbers<const N: usize>(input: &mut &[u8]) -> Option<[f64; N]> {
    let (words, _) = take(input, N * 8)?.as_chunks::<8>();
    Some(std::array::from_fn(|index| f64::from_le_bytes(words[index])))
}

fn size(input: &mut &[u8]) -> Option<usize> {
    let word = i64::from_le_bytes(take(input, 8)?.try_into().ok()?);
    usize::try_from(word).ok()
}

fn word(input: &mut &[u8]) -> Option<u32> {
    Some(u32::from_le_bytes(take(input, 4)?.try_into().ok()?))
}

fn run(input: &mut &[u8]) -> Option<Run> {
    let (end, font, flags) = (word(input)? as usize, word(input)? as usize, word(input)?);
    let [size, rise, kern] = numbers(input)?;
    let (color, background) = (numbers(input)?, numbers(input)?);
    let style = Style {
        font,
        size,
        is_italic: flags & 1 != 0,
        color,
        background: (flags & 2 != 0).then_some(background),
        is_underlined: flags & 4 != 0,
        is_struck: flags & 8 != 0,
        rise,
        kern,
        alignment: match flags >> 4 {
            0 => Alignment::Leading,
            1 => Alignment::Center,
            2 => Alignment::Trailing,
            _ => return None,
        },
    };
    Some(Run { end, style })
}

#[derive(Default)]
struct Answers<'a> {
    fonts: u32,
    is_dry: bool,
    known: HashMap<[u32; 2], Option<usize>>,
    files: Vec<&'a [u8]>,
    questions: Vec<[u32; 2]>,
    outlines: BTreeMap<[u32; 2], &'a [u8]>,
    outline_bytes: usize,
    ranges: Vec<[u32; 3]>,
}

impl<'a> Answers<'a> {
    fn add(&mut self, input: &mut &'a [u8]) -> Option<()> {
        let question = [word(input)?, word(input)?];
        let (file, count) = (word(input)?, word(input)? as usize);
        let (bytes, index) = (take(input, count)?, file as usize);
        if file == OUTLINE {
            self.outline_bytes += count;
            let limit = self.files.len() * MAXIMUM_OUTLINE_BYTES;
            if self.outline_bytes > limit || self.known_outline(question, count).is_some() {
                return None;
            }
            let end = question[1] as usize + count;
            let is_inside = |(range, known): &(&[u32; 2], &&[u8])| {
                range[0] == question[0] && range[1] as usize + known.len() <= end
            };
            let inside: Vec<_> =
                self.outlines.range(question..).take_while(is_inside).map(|(&range, _)| range).collect();
            for range in inside {
                self.outlines.remove(&range);
            }
            self.outlines.insert(question, bytes);
            return Some(());
        }
        if file != NO_FILE && index == self.files.len() {
            self.files.push(bytes);
        } else if count > 0 || file != NO_FILE && index > self.files.len() {
            return None;
        }
        self.known.insert(question, (file != NO_FILE).then_some(index)).is_none().then_some(())
    }

    fn questions(&mut self) -> Vec<[u32; 3]> {
        if !self.questions.is_empty() {
            return self.questions.iter().map(|&[font, question]| [font, question, 0]).collect();
        }
        self.ranges.sort_unstable();
        let mut joined: Vec<[u32; 3]> = Vec::new();
        for &[file, start, count] in &self.ranges {
            match joined.last_mut() {
                Some(last) if last[0] == file && start <= last[1] + last[2] => {
                    last[2] = last[2].max(start + count - last[1]);
                }
                _ => joined.push([file, start, count]),
            }
        }
        joined
    }

    fn known_outline(&self, place: [u32; 2], count: usize) -> Option<&'a [u8]> {
        let (range, bytes) = self.outlines.range(..=place).next_back().filter(|(range, _)| range[0] == place[0])?;
        bytes.get((place[1] - range[1]) as usize..)?.get(..count)
    }
}

impl<'a> Host<'a> for Answers<'a> {
    fn font_file(&mut self, font: usize) -> Option<usize> {
        if let Some(&known) = self.known.get(&[font as u32, OWN]) {
            return known;
        }
        self.questions =
            (0..self.fonts).map(|font| [font, OWN]).filter(|font| !self.known.contains_key(font)).collect();
        None
    }

    fn plain_font_file(&mut self, font: usize) -> Option<usize> {
        if let Some(&known) = self.known.get(&[font as u32, PLAIN]) {
            return known;
        }
        if self.known.contains_key(&[font as u32, OWN]) {
            let has_none = |&other: &u32| other == font as u32 || self.known.get(&[other, OWN]) == Some(&None);
            let plain = (0..self.fonts).filter(has_none).map(|font| [font, PLAIN]);
            self.questions = plain.filter(|question| !self.known.contains_key(question)).collect();
        }
        None
    }

    fn font_file_containing(&mut self, character: char, font: usize) -> Option<usize> {
        let question = [font as u32, character.into()];
        let known = self.known.get(&question).copied();
        if known.is_none() {
            self.questions.push(question);
        }
        known?
    }

    fn open(&mut self, file: usize) -> Option<&'a [u8]> {
        self.files.get(file).copied()
    }

    fn outline(&mut self, file: usize, start: usize, count: usize) -> Option<&'a [u8]> {
        let place = [file as u32, start as u32];
        let outline = self.known_outline(place, count);
        if outline.is_none() {
            self.ranges.push([place[0], place[1], count as u32]);
        }
        outline.or(Some(&[]))
    }

    fn compressed(&mut self, bytes: &[u8]) -> Option<Vec<u8>> {
        if self.is_dry {
            return Some(Vec::new());
        }
        telegram_png_writer::compress(bytes, false, false)
    }
}

#[cfg(test)]
#[path = "../../pdf-writer/tests/cases/font.rs"]
mod font;

#[cfg(test)]
mod tests {
    use super::{font::TestFont, *};
    use open_type::Face;

    fn input(text: &str, fonts: &[u32]) -> Vec<u8> {
        let mut input: Vec<u8> = [612.0f64, 792.0, 36.0].into_iter().flat_map(f64::to_le_bytes).collect();
        input.extend([9, 1 << 24, text.len() as i64].into_iter().flat_map(i64::to_le_bytes));
        input.extend_from_slice(text.as_bytes());
        for (index, &font) in fonts.iter().enumerate() {
            let end = if index + 1 == fonts.len() { text.encode_utf16().count() } else { index + 1 };
            input.extend([end as u32, font, 0].into_iter().flat_map(u32::to_le_bytes));
            input.extend([12.0f64, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0].into_iter().flat_map(f64::to_le_bytes));
        }
        input
    }

    fn answer(question: [u32; 2], file: u32, bytes: &[u8]) -> Vec<u8> {
        let words = [question[0], question[1], file, bytes.len() as u32];
        [&words.map(u32::to_le_bytes).concat(), bytes].concat()
    }

    fn questions(input: &[u8]) -> Vec<[u32; 3]> {
        let output = written(input).expect("questions");
        let (words, rest) = output[1..].as_chunks::<4>();
        assert_eq!((output[0], rest.len(), words.len() % 3), (0, 0, 0));
        words.as_chunks::<3>().0.iter().map(|question| question.map(u32::from_le_bytes)).collect()
    }

    fn outlines(input: &[u8], fonts: &[&[u8]]) -> Option<Vec<u8>> {
        let mut answers = Vec::new();
        for [file, start, count] in questions(input) {
            let faces = Face::faces(fonts[file as usize]);
            answers.extend(answer([file, start], OUTLINE, faces[0].bytes(b"glyf", start as usize, count as usize)?));
        }
        Some(answers)
    }

    fn is_file(input: &[u8]) -> bool {
        written(input).is_some_and(|file| file.starts_with(b"%PDF-1.7\n") && file.ends_with(b"%%EOF\n"))
    }

    #[test]
    fn a_file_is_made_when_every_question_has_its_answer() {
        let [first, second] = ["ab", "漢"].map(|characters| TestFont::new(characters).bytes());
        let mut input = input("ab漢漢", &[0, 1, 0]);
        assert_eq!(questions(&input), [[0, OWN, 0], [1, OWN, 0]]);
        input.extend(answer([0, OWN], 0, &first));
        assert_eq!(questions(&input), [[1, OWN, 0]]);
        input.extend(answer([1, OWN], NO_FILE, &[]));
        assert_eq!(questions(&input), [[1, PLAIN, 0]]);
        input.extend(answer([1, PLAIN], 0, &[]));
        assert_eq!(questions(&input), [[0, '漢' as u32, 0]]);
        for (file, bytes) in [(1, &second[..]), (NO_FILE, &[])] {
            let mut whole = [&input[..], &answer([0, '漢' as u32], file, bytes)].concat();
            let outlines = outlines(&whole, &[&first, &second]).expect("outlines");
            whole.extend(&outlines);
            assert!(is_file(&whole));
            for repeated in [answer([0, '漢' as u32], file, &[]), outlines] {
                assert!(written(&[&whole[..], &repeated].concat()).is_none());
            }
            for end in 0..whole.len() {
                assert!(!is_file(&whole[..end]), "{end}");
            }
        }
    }

    #[test]
    fn outlines_are_asked_for_in_joined_ranges_and_their_parts_after_them() {
        let font = TestFont { is_composite: true, ..TestFont::new("abcd") }.bytes();
        let mut input = [input("dc", &[0]), answer([0, OWN], 0, &font)].concat();
        assert_eq!(questions(&input), [[0, 0, 34], [0, 102, 60]]);
        let short = answer([0, 102], OUTLINE, &font[..9]);
        assert_eq!(questions(&[&input[..], &short].concat()), [[0, 0, 34], [0, 102, 60]]);
        assert!(written(&[&input[..], &short, &short].concat()).is_none());
        input.extend(outlines(&input, &[&font]).expect("outlines"));
        assert_eq!(questions(&input), [[0, 34, 68]]);
        input.extend(outlines(&input, &[&font]).expect("parts"));
        assert!(is_file(&input));
    }

    struct Whole<'a>(&'a [u8]);

    impl<'a> Host<'a> for Whole<'a> {
        fn font_file(&mut self, _: usize) -> Option<usize> {
            Some(0)
        }

        fn plain_font_file(&mut self, _: usize) -> Option<usize> {
            None
        }

        fn font_file_containing(&mut self, _: char, _: usize) -> Option<usize> {
            None
        }

        fn open(&mut self, _: usize) -> Option<&'a [u8]> {
            Some(self.0)
        }

        fn compressed(&mut self, bytes: &[u8]) -> Option<Vec<u8>> {
            telegram_png_writer::compress(bytes, false, false)
        }
    }

    fn ranges_until_the_file(text: &str, font: &[u8]) -> Vec<Vec<[u32; 2]>> {
        let mut input = [input(text, &[0]), answer([0, OWN], 0, font)].concat();
        let mut rounds = Vec::new();
        while written(&input).expect("an answer")[0] == 0 {
            rounds.push(questions(&input).iter().map(|&[_, start, count]| [start, count]).collect());
            input.extend(outlines(&input, &[font]).expect("outlines"));
        }
        let layout = Layout { width: 612.0, height: 792.0, margin: 36.0, maximum_pages: 9, maximum_bytes: 1 << 24 };
        let style = Style { font: 0, size: 12.0, ..Style::default() };
        let runs = [Run { end: text.encode_utf16().count(), style }];
        assert_eq!(written(&input), document(text, &runs, &layout, &mut Whole(font)));
        rounds
    }

    #[test]
    fn every_outline_is_asked_for_once_however_the_ranges_overlap() {
        let glyphs: [(usize, usize, &[u16]); 8] = [
            (500, 26, &[3, 11]),
            (0, 1000, &[5]),
            (600, 100, &[7]),
            (700, 100, &[9]),
            (780, 120, &[]),
            (980, 100, &[13]),
            (1060, 100, &[15]),
            (1140, 100, &[]),
        ];
        let (mut outlines, mut places) = (vec![0; 1240], vec![250u16]);
        for (start, count, parts) in glyphs {
            places.extend([(start / 2) as u16, ((start + count) / 2) as u16]);
            let mut at = start + 10;
            outlines[start..start + 2].copy_from_slice(&(if parts.is_empty() { 0u16 } else { 0xFFFF }).to_be_bytes());
            for (index, part) in parts.iter().enumerate() {
                let flags = if index + 1 < parts.len() { 0x20u16 } else { 0 };
                outlines[at..at + 4].copy_from_slice([flags, *part].map(u16::to_be_bytes).as_flattened());
                at += 6;
            }
        }
        places.push(620);
        let mut font = TestFont::new("abcdefghijklmnopq").bytes();
        for (tag, table) in [(b"glyf", outlines), (b"loca", places.into_iter().flat_map(u16::to_be_bytes).collect())] {
            let record = (12..).step_by(16).find(|&at| font[at..at + 4] == *tag).expect("a record");
            let place = [font.len() as u32, table.len() as u32].map(u32::to_be_bytes);
            font[record + 8..record + 16].copy_from_slice(place.as_flattened());
            font.extend(table);
        }
        let rounds = ranges_until_the_file("a", &font);
        assert_eq!(rounds, [vec![[500, 26]], vec![[0, 1080]], vec![[1060, 100]], vec![[1140, 100]]]);
    }

    #[test]
    fn the_file_is_the_one_of_the_whole_font() {
        for (text, letters, rounds) in
            [("a", "abcd", 1), ("db", "abcd", 2), ("hfca", "abcdefgh", 2), ("ea\ne", "abcde", 2)]
        {
            let font = TestFont { is_composite: true, ..TestFont::new(letters) }.bytes();
            assert_eq!(ranges_until_the_file(text, &font).len(), rounds, "{text}");
        }
    }

    #[test]
    fn a_damaged_font_gives_no_file() {
        let font = TestFont { is_composite: true, ..TestFont::new("ab") }.bytes();
        let input = input("b", &[0]);
        for damaged in [&font[..font.len() / 2], &font[..12], &[0; 64], &[]] {
            let mut input = [&input[..], &answer([0, OWN], 0, damaged)].concat();
            assert_eq!(questions(&input), [[0, PLAIN, 0]]);
            input.extend(answer([0, PLAIN], 0, &[]));
            assert!(written(&input).is_none());
        }
        for place in 0..font.len() {
            let mut font = font.clone();
            font[place] = 0xFF;
            let mut input = [&input[..], &answer([0, OWN], 0, &font)].concat();
            let mut rounds = 0;
            while written(&input).is_some_and(|output| output[0] == 0) && questions(&input)[0][2] > 0 {
                let Some(outlines) = outlines(&input, &[&font]) else { break };
                input.extend(outlines);
                rounds += 1;
                assert!(rounds < 10, "{place}");
            }
        }
    }

    #[test]
    fn numbers_from_the_caller_are_never_trusted() {
        let start = input("a", &[0]);
        assert!(written(&input("a", &[1])).is_none());
        assert_eq!(questions(&input("ab", &[0, 1])), [[0, OWN, 0], [1, OWN, 0]]);
        let missing: Vec<u8> = (0..3).flat_map(|font| answer([font, OWN], NO_FILE, &[])).collect();
        let plain = questions(&[input("abc", &[0, 1, 2]), missing].concat());
        assert_eq!(plain, [[0, PLAIN, 0], [1, PLAIN, 0], [2, PLAIN, 0]]);
        assert!(written(&input("ab", &[NO_FILE])).is_none());
        for (place, count) in [(24, 8), (32, 8), (40, 8), (start.len() - 80, 4)] {
            let mut input = start.clone();
            input[place..place + count].fill(0xFF);
            assert!(written(&input).is_none(), "{place}");
        }
        for words in [[0, OWN, 1, 0], [0, OWN, 0, NO_FILE], [0, OWN, NO_FILE, 1]] {
            assert!(written(&[&start[..], &words.map(u32::to_le_bytes).concat(), &[0]].concat()).is_none());
        }
    }

    #[test]
    fn the_small_tables_of_a_font_say_whether_it_is_usable() {
        let state = |embedding| write(2, &TestFont { embedding, ..TestFont::new("a") }.bytes()).state;
        assert_eq!([0, 4, 8, 2, 0x100, 0x200].map(state), [0, 0, 0, 1, 1, 1]);
        assert_eq!(write(2, &[]).state, 1);
    }

    #[test]
    fn an_empty_text_and_the_question_of_shaping_need_no_font() {
        assert!(is_file(&input("", &[])));
        assert!(written(&input("ש", &[0])).is_none());
        for (id, text, state) in [(1, "ש", 0), (1, "a", 1), (1, "", 1), (3, "ש", 1)] {
            assert_eq!(write(id, text.as_bytes()).state, state, "{id} {text}");
        }
        assert_eq!(write(1, &[0xFF]).state, 1);
    }
}
