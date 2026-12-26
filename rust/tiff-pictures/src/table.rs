#[derive(Clone, Copy)]
pub struct Levels {
    pub count: usize,
    pub uses: usize,
}

pub enum Table<Value> {
    Full(Vec<Value>),
    Free(Box<dyn Fn(usize) -> Value + Send + Sync>),
}

impl<Value: Copy> Table<Value> {
    pub fn new(levels: Levels, value: impl Fn(usize) -> Value + Send + Sync + 'static) -> Self {
        if levels.uses < levels.count {
            Self::Free(Box::new(value))
        } else {
            Self::Full((0..levels.count).map(value).collect())
        }
    }

    #[inline(always)]
    pub fn at(&self, level: usize) -> Value {
        match self {
            Self::Full(values) => values[level],
            Self::Free(value) => value(level),
        }
    }

    #[inline(always)]
    pub fn read(&self, levels: impl Iterator<Item = usize>, output: &mut [Value]) {
        match self {
            Self::Full(values) => {
                for (output, level) in output.iter_mut().zip(levels) {
                    *output = values[level];
                }
            }
            Self::Free(value) => {
                for (output, level) in output.iter_mut().zip(levels) {
                    *output = value(level);
                }
            }
        }
    }
}
