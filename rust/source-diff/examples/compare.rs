use std::io::{Read, Write};

type Files<'a> = Vec<(&'a str, &'a [u8])>;

fn number(bytes: &mut &[u8]) -> Option<usize> {
    let (head, rest) = bytes.split_first_chunk::<4>()?;
    *bytes = rest;
    Some(u32::from_le_bytes(*head) as usize)
}

fn blob<'a>(bytes: &mut &'a [u8]) -> Option<&'a [u8]> {
    let length = number(bytes)?;
    let (head, rest) = bytes.split_at_checked(length)?;
    *bytes = rest;
    Some(head)
}

fn files<'a>(bytes: &mut &'a [u8]) -> Option<Files<'a>> {
    (0..number(bytes)?).map(|_| Some((std::str::from_utf8(blob(bytes)?).ok()?, blob(bytes)?))).collect()
}

fn main() -> std::io::Result<()> {
    let mut input = Vec::new();
    std::io::stdin().read_to_end(&mut input)?;
    let mut bytes = input.as_slice();
    let mut output = std::io::BufWriter::new(std::io::stdout().lock());
    while !bytes.is_empty() {
        let (old, new) = files(&mut bytes).zip(files(&mut bytes)).ok_or(std::io::ErrorKind::InvalidData)?;
        let answer = telegram_source_diff::unified(&old, &new).ok_or(std::io::ErrorKind::InvalidInput)?;
        output.write_all(&(answer.len() as u32).to_le_bytes())?;
        output.write_all(answer.as_bytes())?;
    }
    output.flush()
}
