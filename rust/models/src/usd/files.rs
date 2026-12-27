use super::bytes::Bytes;
use super::crate_file;
use super::layer::Layer;
use super::symbols::Symbols;
use crate::Error;
use crate::source::Resources;

const MAX_ARCHIVES: usize = 16;

pub struct Files<'a> {
    limit: usize,
    resources: Option<&'a dyn Resources>,
    archives: Vec<(String, super::archive::Archive<'a>)>,
    pub threads: usize,
    loaded_bytes: usize,
}

pub fn is_archive(bytes: &[u8]) -> bool {
    bytes.starts_with(&[0x50, 0x4b, 0x03, 0x04])
}

pub fn resolve(asset: &str, from_layer: &str) -> Option<String> {
    let mut parts: Vec<&str> = from_layer.split('/').filter(|part| !part.is_empty()).collect();
    parts.pop();
    if asset.starts_with('/') || asset.contains("://") {
        return None;
    }
    for part in asset.split('/').filter(|part| !part.is_empty()) {
        if part == "." {
            continue;
        }
        if part == ".." {
            parts.pop()?;
        } else {
            parts.push(part);
        }
    }
    if parts.is_empty() { None } else { Some(parts.join("/")) }
}

impl<'a> Files<'a> {
    pub fn new(limit: usize, is_package: bool, resources: &'a dyn Resources) -> Files<'a> {
        Files {
            limit,
            resources: if is_package { None } else { Some(resources) },
            archives: Vec::new(),
            loaded_bytes: 0,
            threads: 0,
        }
    }

    pub fn layer(
        &mut self,
        bytes: Bytes<'a>,
        name: &str,
        depth: usize,
        symbols: &mut Symbols,
    ) -> Result<(Layer, String), Error> {
        self.loaded_bytes += bytes.len();
        if self.loaded_bytes / 3 > self.limit {
            return Err(Error::TooLarge);
        }
        if !is_archive(&bytes) {
            let layer = if crate_file::is_crate(&bytes) {
                crate_file::read(&bytes, symbols)?
            } else {
                super::usda::parse_with_threads(&bytes, symbols, self.threads)?
            };
            return Ok((layer, name.to_string()));
        }
        if depth >= 4 || self.archives.len() >= MAX_ARCHIVES {
            return Err(Error::TooComplex);
        }
        let archive = super::archive::Archive::new(bytes)?;
        let folder = if name.is_empty() { String::new() } else { format!("{name}/") };
        let root = archive.root_name().to_string();
        let root_bytes = archive.file(&root).ok_or(Error::EmptyModel)?;
        self.archives.push((folder.clone(), archive));
        self.layer(root_bytes, &format!("{folder}{root}"), depth + 1, symbols)
    }

    pub fn referenced(&mut self, name: &str, symbols: &mut Symbols) -> Result<Option<(Layer, String)>, Error> {
        let Some(bytes) = self.file(name) else { return Ok(None) };
        match self.layer(bytes, name, 0, symbols) {
            Ok(found) => Ok(Some(found)),
            Err(Error::Malformed | Error::UnsupportedFormat | Error::EmptyModel) => Ok(None),
            Err(error) => Err(error),
        }
    }

    pub fn file(&self, name: &str) -> Option<Bytes<'a>> {
        for (folder, archive) in self.archives.iter().rev() {
            if let Some(rest) = name.strip_prefix(folder.as_str())
                && let Some(bytes) = archive.file(rest)
            {
                return Some(bytes);
            }
        }
        self.resources.and_then(|resources| resources.file(name, self.limit)).map(Bytes::new)
    }
}
