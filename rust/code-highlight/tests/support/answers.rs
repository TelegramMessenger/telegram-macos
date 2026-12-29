use code_highlight::{Recovery, Request, Tokenizer, check_reply, decode, normalized_language};

struct Input<'a>(&'a [u8]);

impl<'a> Input<'a> {
    fn take(&mut self, count: usize) -> &'a [u8] {
        let (head, tail) = self.0.split_at(count);
        self.0 = tail;
        head
    }

    fn byte(&mut self) -> u8 {
        self.take(1)[0]
    }

    fn number(&mut self) -> u32 {
        u32::from_le_bytes(self.take(4).try_into().unwrap())
    }

    fn data(&mut self) -> &'a [u8] {
        let count = self.number() as usize;
        self.take(count)
    }

    fn text(&mut self) -> &'a str {
        str::from_utf8(self.data()).unwrap()
    }
}

fn answer(input: &mut Input, tokenizer: &mut Option<Tokenizer>) -> Option<Vec<u8>> {
    match input.byte() {
        1 => {
            *tokenizer = Tokenizer::new(input.data().to_vec());
            tokenizer.is_some().then(Vec::new)
        }
        2 => {
            let (language, code) = (input.text(), input.text());
            tokenizer.as_mut()?.tokenize(language, code)
        }
        3 => Request::parse(input.data()).map(|request| request.payload()),
        4 => normalized_language(input.text()).map(String::into_bytes),
        5 => {
            let (reply, code) = (input.data(), input.text());
            let mut result = Vec::new();
            let spans = decode(reply, code);
            assert_eq!(check_reply(reply, code), spans.is_some());
            for span in spans? {
                for value in [span.range.start, span.range.len(), span.kind as usize] {
                    result.extend_from_slice(&(value as u32).to_le_bytes());
                }
                result.extend_from_slice(span.kind.theme_key().as_bytes());
            }
            Some(result)
        }
        _ => {
            let (mut state, mut result) = (Recovery::default(), Vec::new());
            for _ in 0..input.number() {
                let action = input.byte();
                let (key, language) = (format!("k{}", input.byte()), format!("l{}", input.byte()));
                let now = f64::from(input.number() as i32) / 64.0;
                match action {
                    0 => result.push(u8::from(state.contains(&key, &language, now))),
                    1 => state.crashed(&key, &language, now),
                    2 => state.record_transient(&key, now),
                    3 => result.push(if state.record_loss(&key, now) { 3 } else { 2 }),
                    _ => state.succeeded(&key),
                }
            }
            Some(result)
        }
    }
}

pub const DIGEST: u64 = 0xcbf2_9ce4_8422_2325;

fn add(digest: &mut u64, bytes: &[u8]) {
    for &byte in bytes {
        *digest = (*digest ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3);
    }
}

pub fn add_answer(digest: &mut u64, answer: Option<&[u8]>) {
    add(digest, &[u8::from(answer.is_some())]);
    if let Some(bytes) = answer {
        add(digest, &(bytes.len() as u32).to_le_bytes());
        add(digest, bytes);
    }
}

pub fn answers(
    name: &str,
    count: u32,
    cases: &[u8],
    tokenizer: &mut Option<Tokenizer>,
    mut each: impl FnMut(u32, Option<&[u8]>),
) -> String {
    let mut input = Input(cases);
    let (mut digest, mut missing) = (DIGEST, 0);
    for index in 0..count {
        let result = answer(&mut input, tokenizer);
        missing += u32::from(result.is_none());
        add_answer(&mut digest, result.as_deref());
        each(index, result.as_deref());
    }
    assert!(input.0.is_empty(), "{name}");
    format!("{name} {count} {missing} {digest:x}")
}
