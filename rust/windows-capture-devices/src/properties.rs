pub fn role_timestamp(data: &[u8]) -> u64 {
    if let Ok(bytes) = data.try_into() {
        return u64::from_le_bytes(bytes);
    }
    let Ok(bytes): Result<&[u8; 16], _> = data.try_into() else { return 0 };
    let field = |i: usize| u64::from(u16::from_le_bytes([bytes[i], bytes[i + 1]]));
    let (year, month, day) = (field(0), field(2), field(6));
    let (hour, minute, second, ms) = (field(8), field(10), field(12), field(14));
    if !(1601..=9999).contains(&year)
        || !(1..=12).contains(&month)
        || !(1..=31).contains(&day)
        || hour >= 24
        || minute >= 60
        || second >= 60
        || ms >= 1000
    {
        return 0;
    }
    let days = (year * 13 + month) * 32 + day;
    let time = ((hour * 60 + minute) * 60 + second) * 1000 + ms;
    days * 100_000_000 + time
}

pub fn sample_rate(data: &[u8]) -> Option<u32> {
    if data.get(..4)? != 0x41u32.to_le_bytes() {
        return None;
    }
    let rate = u32::from_le_bytes(data.get(12..16)?.try_into().ok()?);
    (8000..=768000).contains(&rate).then_some(rate)
}
