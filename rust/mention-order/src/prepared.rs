use crate::{Labels, Member, Name, ordered};

pub fn map_prepared(mut input: &[u8], output: &mut [u8]) -> bool {
    fn read<'a>(input: &mut &'a [u8], count: usize) -> Option<&'a [u8]> {
        let (head, tail) = input.split_at_checked(count)?;
        *input = tail;
        Some(head)
    }
    fn word(input: &mut &[u8]) -> Option<i64> {
        Some(i64::from_le_bytes(read(input, 8)?.try_into().ok()?))
    }
    let indices = (|| {
        if input.len() > 64 * 1024 * 1024 { return None; }
        let count = usize::try_from(word(&mut input)?).ok()?;
        let author_count = usize::try_from(word(&mut input)?).ok()?;
        let first = match word(&mut input)? { 0 => { word(&mut input)?; None }, 1 => Some(word(&mut input)?), _ => return None };
        if count > 1 << 20 || author_count > 1 << 20 || output.len() != count.checked_mul(8)? { return None; }
        let authors = (0..author_count).map(|_| word(&mut input)).collect::<Option<Vec<_>>>()?;
        let members = (0..count).map(|_| {
            let id = word(&mut input)?;
            let len = usize::try_from(word(&mut input)?).ok()?;
            let title = std::str::from_utf8(read(&mut input, len)?).ok()?;
            if title.bytes().any(|byte| !byte.is_ascii_alphabetic() && byte != b' ') { return None; }
            Some(Member { id, name: Name::Other { title, fallback: Some("") } })
        }).collect::<Option<Vec<_>>>()?;
        if !input.is_empty() { return None; }
        let indices = ordered(&members, &authors, first, Labels { hidden: "", deleted: "" }).ok()?;
        let mut previous = "";
        for &index in &indices {
            let member = members[index];
            if Some(member.id) == first { continue; }
            let Name::Other { title, .. } = member.name else { return None };
            if !title.is_empty() && title == previous { return None; }
            previous = title;
        }
        Some(indices)
    })();
    let Some(indices) = indices else { return false; };
    for (record, index) in output.chunks_exact_mut(8).zip(indices) {
        record.copy_from_slice(&(index as i64).to_le_bytes());
    }
    true
}
