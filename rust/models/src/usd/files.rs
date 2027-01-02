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
        self.count_bytes(bytes.len())?;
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

    fn count_bytes(&mut self, size: usize) -> Result<(), Error> {
        self.loaded_bytes += size;
        if self.loaded_bytes / 3 > self.limit { Err(Error::TooLarge) } else { Ok(()) }
    }

    fn member(&mut self, package: &str, member: &str, symbols: &mut Symbols) -> Result<(Layer, String), Error> {
        let folder = format!("{package}/");
        let bytes = if let Some((_, archive)) = self.archives.iter().find(|(path, _)| path == &folder) {
            archive.file(member)
        } else {
            let bytes = self.packaged(package).ok_or(Error::EmptyModel)?;
            if self.archives.len() >= MAX_ARCHIVES {
                return Err(Error::TooComplex);
            }
            self.count_bytes(bytes.len())?;
            let archive = super::archive::Archive::new(bytes)?;
            let selected = archive.file(member);
            self.archives.push((folder.clone(), archive));
            selected
        };
        self.layer(bytes.ok_or(Error::EmptyModel)?, &format!("{folder}{member}"), 1, symbols)
    }

    pub fn referenced(&mut self, name: &str, symbols: &mut Symbols) -> Result<Option<(Layer, String)>, Error> {
        let layer = if let Some((package, member)) = name.strip_suffix(']').and_then(|path| path.split_once('['))
            && package.as_bytes().last_chunk::<5>().is_some_and(|suffix| suffix.eq_ignore_ascii_case(b".usdz"))
        {
            self.member(package, member, symbols)
        } else {
            let Some(bytes) = self.file(name) else { return Ok(None) };
            self.layer(bytes, name, 0, symbols)
        };
        match layer {
            Ok(found) => Ok(Some(found)),
            Err(Error::Malformed | Error::UnsupportedFormat | Error::EmptyModel) => Ok(None),
            Err(error) => Err(error),
        }
    }

    fn packaged(&self, name: &str) -> Option<Bytes<'a>> {
        for (folder, archive) in self.archives.iter().rev() {
            if let Some(rest) = name.strip_prefix(folder.as_str())
                && let Some(bytes) = archive.file(rest)
            {
                return Some(bytes);
            }
        }
        None
    }

    pub fn file(&self, name: &str) -> Option<Bytes<'a>> {
        self.packaged(name)
            .or_else(|| self.resources.and_then(|resources| resources.file(name, self.limit)).map(Bytes::new))
    }
}
