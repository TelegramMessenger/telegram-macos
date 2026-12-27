use std::fmt;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    UnsupportedFormat,
    TooLarge,
    EmptyModel,
    TooComplex,
    Malformed,
}

impl Error {
    pub fn name(self) -> &'static str {
        match self {
            Error::UnsupportedFormat => "unsupportedFormat",
            Error::TooLarge => "tooLarge",
            Error::EmptyModel => "emptyModel",
            Error::TooComplex => "tooComplex",
            Error::Malformed => "malformed",
        }
    }
}

impl fmt::Display for Error {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(self.name())
    }
}

impl std::error::Error for Error {}
