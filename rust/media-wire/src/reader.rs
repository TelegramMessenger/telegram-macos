/// What is left of a request.
pub(crate) struct Reader<'a>(pub &'a [u8]);

impl<'a> Reader<'a> {
    pub fn array<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (head, rest) = self.0.split_first_chunk::<N>()?;
        self.0 = rest;
        Some(*head)
    }

    pub fn bool(&mut self) -> Option<bool> {
        match self.array::<1>()? {
            [0] => Some(false),
            [1] => Some(true),
            _ => None,
        }
    }

    pub fn int(&mut self, low: i32, high: i32) -> Option<i32> {
        Some(i32::from_be_bytes(self.array()?)).filter(|value| (low..=high).contains(value))
    }

    pub fn long(&mut self, low: i64, high: i64) -> Option<i64> {
        Some(i64::from_be_bytes(self.array()?)).filter(|value| (low..=high).contains(value))
    }

    pub fn count(&mut self, maximum: usize) -> Option<usize> {
        let count = u32::from_be_bytes(self.array()?) as usize;
        (count <= maximum).then_some(count)
    }

    /// A length of four bytes and that many bytes.
    pub fn bytes(&mut self, maximum: usize) -> Option<&'a [u8]> {
        let count = self.count(maximum)?;
        let (head, rest) = self.0.split_at_checked(count)?;
        self.0 = rest;
        Some(head)
    }
}
