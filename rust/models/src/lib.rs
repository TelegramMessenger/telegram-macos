#![forbid(unsafe_code)]

mod apple;
mod assembly;
mod crease;
mod cursor;
mod encode;
mod error;
mod limits;
mod numbers;
mod obj;
mod parallel;
mod payload;
mod picture;
mod ply;
mod polygon;
mod reader;
mod source;
mod stl;
mod table;
mod validate;

pub mod color;
pub mod math;
pub mod names;
pub mod preview;
pub mod usd;
pub mod viewer;

pub use assembly::Assembly;
pub use error::Error;
pub use limits::Limits;
pub use numbers::{swift_double, swift_float};
pub use payload::{Clip, Joint, Lighting, Material, Mesh, Payload, Texture, Track};
pub use picture::picture;
pub use reader::{read, read_with_threads};
pub use source::{ABSENT, Corner, MeshSource, NoResources, Resources, SkinWeights};
pub use validate::validate;
