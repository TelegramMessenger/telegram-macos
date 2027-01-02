use std::ops::Range;

/// Places of samples in everything that was heard from one speaker.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Sound(Vec<Range<usize>>);

impl Sound {
    pub fn ranges(&self) -> &[Range<usize>] {
        &self.0
    }

    pub(crate) fn len(&self) -> usize {
        self.0.iter().map(Range::len).sum()
    }

    pub(crate) fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    pub(crate) fn first(&self) -> Option<usize> {
        self.0.first().map(|range| range.start)
    }

    pub(crate) fn push(&mut self, range: Range<usize>) {
        match self.0.last_mut() {
            _ if range.is_empty() => {}
            Some(last) if last.end == range.start => last.end = range.end,
            _ => self.0.push(range),
        }
    }

    pub(crate) fn keep_last(&mut self, count: usize) {
        let mut surplus = self.len().saturating_sub(count);
        self.0.retain_mut(|range| {
            let cut = surplus.min(range.len());
            surplus -= cut;
            range.start += cut;
            range.start < range.end
        });
    }

    pub(crate) fn keep_first(&mut self, count: usize) {
        let mut room = count;
        self.0.retain_mut(|range| {
            range.end = range.start + room.min(range.len());
            room -= range.len();
            range.start < range.end
        });
    }

    pub(crate) fn parts(&self, size: usize) -> Vec<Self> {
        let (mut parts, mut part) = (Vec::new(), Self::default());
        for range in &self.0 {
            let mut rest = range.clone();
            while !rest.is_empty() {
                let end = rest.end.min(rest.start + size - part.len());
                part.push(rest.start..end);
                rest.start = end;
                if part.len() == size {
                    parts.push(std::mem::take(&mut part));
                }
            }
        }
        if !part.is_empty() {
            parts.push(part);
        }
        parts
    }
}

impl From<Range<usize>> for Sound {
    fn from(range: Range<usize>) -> Self {
        let mut sound = Self::default();
        sound.push(range);
        sound
    }
}

impl Extend<Range<usize>> for Sound {
    fn extend<T: IntoIterator<Item = Range<usize>>>(&mut self, ranges: T) {
        for range in ranges {
            self.push(range);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn samples_are_cut_and_shared_out_in_their_order() {
        let mut sound = Sound::from(10..20);
        sound.extend([20..25, 30..32, 32..32, 40..50]);
        assert_eq!(sound.ranges(), [10..25, 30..32, 40..50]);
        assert_eq!((sound.len(), sound.first()), (27, Some(10)));
        let parts = sound.parts(16);
        assert_eq!(parts.iter().map(Sound::ranges).collect::<Vec<_>>(), [&[10..25, 30..31][..], &[31..32, 40..50]]);
        let mut first = sound.clone();
        first.keep_first(16);
        assert_eq!(first, parts[0]);
        sound.keep_last(11);
        assert_eq!(sound, parts[1]);
        sound.keep_last(0);
        assert!(sound.is_empty() && sound.parts(16).is_empty());
    }
}
