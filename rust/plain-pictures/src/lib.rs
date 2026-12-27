#![forbid(unsafe_code)]

mod exposure;
mod limits;
mod netpbm;
mod radiance;
mod rows;
mod text;

pub use netpbm::NetpbmPicture;
pub use radiance::RadiancePicture;
pub use telegram_tiff_pictures::{Plan, Size};

pub type IsCancelled<'a> = &'a (dyn Fn() -> bool + Sync);
pub type Shrink<'a> = &'a dyn Fn(&[u8], Size, &mut [u8], Size) -> bool;
