use std::fmt;
use telegram_zip_archive::Error as ZipError;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Error(String);

impl Error {
    pub(crate) fn new(description: impl Into<String>) -> Self {
        Self(description.into())
    }
}

impl fmt::Display for Error {
    fn fmt(&self, formatter: &mut fmt::Formatter) -> fmt::Result {
        formatter.write_str(&self.0)
    }
}

impl std::error::Error for Error {}

impl From<ZipError> for Error {
    fn from(error: ZipError) -> Self {
        Self(match error {
            ZipError::SizeLimit => "the archive exceeds its size limit".into(),
            ZipError::Unsupported => "the archive uses an unsupported zip feature".into(),
            ZipError::UnexpectedEntry(name) => format!("the archive holds an unexpected or repeated member {name}"),
            ZipError::Malformed | ZipError::Output => "the archive is malformed".into(),
        })
    }
}
