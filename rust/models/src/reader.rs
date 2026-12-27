use crate::assembly::Assembly;
use crate::error::Error;
use crate::limits::Limits;
use crate::obj;
use crate::payload::Payload;
use crate::ply;
use crate::source::Resources;
use crate::stl;
use crate::usd;

pub fn read(data: &[u8], format: &str, limits: Limits, resources: &dyn Resources) -> Result<Payload, Error> {
    read_with_threads(data, format, limits, resources, 0)
}

pub fn read_with_threads(
    data: &[u8],
    format: &str,
    limits: Limits,
    resources: &dyn Resources,
    threads: usize,
) -> Result<Payload, Error> {
    if !matches!(format, "obj" | "stl" | "ply" | "usd" | "usda" | "usdc" | "usdz") {
        return Err(Error::UnsupportedFormat);
    }
    if data.len() as u64 > limits.max_file_size {
        return Err(Error::TooLarge);
    }
    if data.is_empty() {
        return Err(Error::EmptyModel);
    }
    if format.starts_with("usd") {
        return usd::payload_with_threads(data, limits, resources, threads);
    }
    let mut assembly = Assembly::new(limits, resources);
    assembly.set_threads(threads);
    match format {
        "obj" => obj::read(data, &mut assembly)?,
        "ply" => ply::read(data, &mut assembly)?,
        "stl" => stl::read(data, &mut assembly, threads)?,
        _ => return Err(Error::UnsupportedFormat),
    }
    assembly.finish(None, Vec::new())
}
