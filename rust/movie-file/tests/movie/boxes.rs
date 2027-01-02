use std::ops::Range;

pub struct Boxes<'a> {
    pub bytes: &'a [u8],
    entries: Vec<(String, Range<usize>)>,
}

impl<'a> Boxes<'a> {
    pub fn new(bytes: &'a [u8]) -> Self {
        let mut this = Self { bytes, entries: Vec::new() };
        this.read(0..bytes.len(), false);
        this
    }

    fn inside(bytes: &'a [u8], range: Range<usize>) -> Self {
        let mut this = Self { bytes, entries: Vec::new() };
        this.read(range, true);
        this
    }

    pub fn names(&self) -> Vec<&str> {
        self.entries.iter().map(|(name, _)| name.as_str()).collect()
    }

    fn read(&mut self, range: Range<usize>, deep: bool) {
        let mut start = range.start;
        while start + 8 <= range.end {
            let size = self.number(start);
            if size < 8 || start + size > range.end {
                return;
            }
            let name = String::from_utf8_lossy(&self.bytes[start + 4..start + 8]).into_owned();
            let body = start + 8..start + size;
            self.entries.push((name.clone(), body.clone()));
            if deep && matches!(name.as_str(), "trak" | "mdia" | "minf" | "stbl" | "edts") {
                self.read(body, true);
            }
            start += size;
        }
    }

    fn number(&self, start: usize) -> usize {
        u32::from_be_bytes([self.bytes[start], self.bytes[start + 1], self.bytes[start + 2], self.bytes[start + 3]])
            as usize
    }

    fn range(&self, name: &str) -> Option<Range<usize>> {
        self.entries.iter().find(|(n, _)| n == name).map(|(_, r)| r.clone())
    }

    pub fn size(&self, name: &str) -> usize {
        self.range(name).map_or(0, |r| r.len() + 8)
    }

    pub fn body(&self, name: &str) -> Vec<u8> {
        self.range(name).map_or_else(Vec::new, |r| self.bytes[r].to_vec())
    }

    pub fn tracks(&self) -> Vec<Boxes<'a>> {
        let Some(moov) = self.range("moov") else { return Vec::new() };
        Boxes::inside(self.bytes, moov)
            .entries
            .into_iter()
            .filter(|(n, _)| n == "trak")
            .map(|(_, r)| Boxes::inside(self.bytes, r))
            .collect()
    }

    pub fn table(&self, name: &str, width: usize, header_size: usize) -> Vec<Vec<usize>> {
        let Some(range) = self.range(name) else { return Vec::new() };
        (range.start + header_size..range.end)
            .step_by(width * 4)
            .map(|row| (0..width).map(|i| self.number(row + i * 4)).collect())
            .collect()
    }

    pub fn samples(&self) -> Vec<(usize, usize, i64, i64)> {
        let sizes: Vec<usize> = self.table("stsz", 1, 12).into_iter().map(|r| r[0]).collect();
        let durations: Vec<i64> =
            self.table("stts", 2, 8).into_iter().flat_map(|r| std::iter::repeat_n(r[1] as i64, r[0])).collect();
        let delays: Vec<i64> =
            self.table("ctts", 2, 8).into_iter().flat_map(|r| std::iter::repeat_n(r[1] as i64, r[0])).collect();
        let offsets: Vec<usize> = self.table("stco", 1, 8).into_iter().map(|r| r[0]).collect();
        let groups = self.table("stsc", 3, 8);
        let mut samples = Vec::new();
        let mut decoded = 0i64;
        for (chunk, offset) in offsets.into_iter().enumerate() {
            let mut position = offset;
            let count = groups.iter().rfind(|g| g[0] <= chunk + 1).unwrap()[1];
            for _ in 0..count {
                let index = samples.len();
                samples.push((position, sizes[index], decoded, if delays.is_empty() { 0 } else { delays[index] }));
                position += sizes[index];
                decoded += durations[index];
            }
        }
        assert_eq!(samples.len(), sizes.len());
        samples
    }
}
