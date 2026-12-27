use std::fmt::Write;
use telegram_password_key::{Parameters, blake2b};

pub fn answer(line: &str) -> String {
    let mut fields = line.split_ascii_whitespace();
    let mode = fields.next().unwrap();
    let mut numbers = fields.map(|word| word.parse::<u32>().unwrap());
    let mut next = || numbers.next().unwrap();
    let mut state = u64::from(next());
    let mut bytes = |count: u32| -> Vec<u8> {
        (0..count)
            .map(|_| {
                state = state.wrapping_mul(6364136223846793005).wrapping_add(1);
                (state >> 56) as u8
            })
            .collect()
    };
    let mut answer = String::new();
    let mut output;
    if mode == "B" {
        let input = bytes(next());
        let (left, right) = input.split_at(next() as usize);
        output = vec![0; next() as usize];
        blake2b(&[left, &[], right], &mut output).unwrap();
    } else {
        let password = bytes(next());
        let salt = bytes(next());
        let secret = bytes(next());
        let data = bytes(next());
        output = vec![0; next() as usize];
        let parameters = Parameters { memory_kib: next(), iterations: next(), lanes: next() };
        let start = std::time::Instant::now();
        if parameters.argon2id(&password, &salt, &secret, &data, &mut output).is_err() {
            return "-".to_owned();
        }
        if mode == "T" {
            write!(answer, "{} ", start.elapsed().as_nanos()).unwrap();
        }
    }
    for byte in output {
        write!(answer, "{byte:02x}").unwrap();
    }
    answer
}
