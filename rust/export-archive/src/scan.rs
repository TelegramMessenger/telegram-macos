use crate::error::Error;
use crate::files::{self, Kind, NOT_FOUND};
use std::path::Path;

pub struct Item {
    pub path: String,
    pub size: u64,
}

pub fn scan(folder: &Path) -> Result<Vec<Item>, Error> {
    if !files::is_folder(folder) {
        return Err(Error::NotAFolder(folder.into()));
    }
    let mut items = Vec::new();
    walk(folder, "", &mut items)?;
    Ok(items)
}

fn walk(folder: &Path, prefix: &str, items: &mut Vec<Item>) -> Result<(), Error> {
    let names = files::names(folder).map_err(|error| Error::io("list", folder, &error))?;
    let names: Result<Vec<String>, _> = names.into_iter().collect();
    let mut names = names.map_err(|path| Error::code("stat", &path, NOT_FOUND))?;
    names.sort_unstable();
    for name in names {
        let path = folder.join(&name);
        let info = files::info(&path, "stat")?;
        let name = format!("{prefix}{name}");
        match info.kind {
            Kind::Folder => walk(&path, &format!("{name}/"), items)?,
            Kind::File => items.push(Item { path: name, size: info.size }),
            Kind::Other => {}
        }
    }
    Ok(())
}
