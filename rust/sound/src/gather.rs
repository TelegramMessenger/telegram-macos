#[derive(Clone, Debug)]
pub struct Gather<T, const N: usize> {
    held: [T; N],
    filled: usize,
}

impl<T: Copy + Default, const N: usize> Default for Gather<T, N> {
    fn default() -> Self {
        Self { held: [T::default(); N], filled: 0 }
    }
}

impl<T: Copy + Default, const N: usize> Gather<T, N> {
    pub fn next<'a>(&'a mut self, input: &'a [T]) -> (usize, Option<&'a [T; N]>) {
        if self.filled == 0
            && let Some(whole) = input.first_chunk::<N>()
        {
            return (N, Some(whole));
        }
        let taken = input.len().min(N - self.filled);
        self.held[self.filled..][..taken].copy_from_slice(&input[..taken]);
        self.filled += taken;
        if self.filled < N {
            return (taken, None);
        }
        self.filled = 0;
        (taken, Some(&self.held))
    }

    pub fn held(&self) -> &[T] {
        &self.held[..self.filled]
    }

    pub fn clear(&mut self) {
        self.filled = 0;
    }

    pub fn padded(&mut self) -> &[T; N] {
        self.held[self.filled..].fill(T::default());
        self.filled = 0;
        &self.held
    }
}
