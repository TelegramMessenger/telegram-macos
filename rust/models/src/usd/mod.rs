mod archive;
mod compression;
#[cfg(test)]
mod counted_tests;
mod crate_file;
mod cursor;
mod files;
mod gprim;
mod layer;
mod material;
mod mesh;
mod scene;
mod skeleton;
mod skin;
mod stage;
mod symbols;
mod transform;
mod usda;
mod value;

pub mod dump;

use crate::{Error, Limits, Payload, Resources};

pub fn payload(bytes: &[u8], limits: Limits, resources: &dyn Resources) -> Result<Payload, Error> {
    scene::payload(bytes, limits, resources)
}
