use super::symbols::{EMPTY, Sym, Symbols};
use super::value::Value;
use crate::Error;
use std::collections::HashMap;
use std::rc::Rc;

pub const MAX_PRIMS: usize = 100_000;
pub const MAX_DEPTH: usize = 64;
pub const MAX_PATH_BYTES: usize = 1024;

pub struct Budget {
    pub values: usize,
}

impl Budget {
    pub const STANDARD: usize = 1 << 24;

    pub fn standard() -> Budget {
        Budget { values: Budget::STANDARD }
    }

    pub fn take(&mut self, count: usize) -> Result<(), Error> {
        if count > self.values {
            return Err(Error::TooComplex);
        }
        self.values -= count;
        Ok(())
    }
}

pub struct SymMap<T> {
    entries: Vec<(Sym, T)>,
    index: Option<HashMap<Sym, u32>>,
}

impl<T> Default for SymMap<T> {
    fn default() -> SymMap<T> {
        SymMap { entries: Vec::new(), index: None }
    }
}

impl<T> SymMap<T> {
    const LINEAR: usize = 12;

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    fn position(&self, key: Sym) -> Option<usize> {
        #[cfg(test)]
        counted::KEY_STEPS.set(counted::KEY_STEPS.get() + self.index.as_ref().map_or(self.entries.len(), |_| 1));
        match &self.index {
            Some(index) => index.get(&key).map(|&at| at as usize),
            None => self.entries.iter().position(|entry| entry.0 == key),
        }
    }

    pub fn get(&self, key: Sym) -> Option<&T> {
        self.position(key).map(|at| &self.entries[at].1)
    }

    pub fn get_mut(&mut self, key: Sym) -> Option<&mut T> {
        self.position(key).map(|at| &mut self.entries[at].1)
    }

    pub fn insert(&mut self, key: Sym, value: T) {
        if let Some(at) = self.position(key) {
            self.entries[at].1 = value;
            return;
        }
        self.entries.push((key, value));
        match &mut self.index {
            Some(index) => {
                index.insert(key, (self.entries.len() - 1) as u32);
            }
            None if self.entries.len() > SymMap::<T>::LINEAR => {
                self.index = Some(self.entries.iter().enumerate().map(|(at, entry)| (entry.0, at as u32)).collect());
            }
            None => {}
        }
    }

    pub fn entry_or_default(&mut self, key: Sym) -> &mut T
    where
        T: Default,
    {
        if self.position(key).is_none() {
            self.insert(key, T::default());
        }
        let at = self.position(key).unwrap_or(0);
        &mut self.entries[at].1
    }

    pub fn iter(&self) -> impl Iterator<Item = &(Sym, T)> {
        self.entries.iter()
    }

    pub fn into_entries(self) -> Vec<(Sym, T)> {
        self.entries
    }
}

#[cfg(test)]
pub mod counted {
    use std::cell::Cell;

    thread_local! {
        pub static KEY_STEPS: Cell<usize> = const { Cell::new(0) };
        pub static CHILD_SORTS: Cell<usize> = const { Cell::new(0) };
        pub static PATH_TEXTS: Cell<usize> = const { Cell::new(0) };
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Specifier {
    Define,
    Over,
    Abstract,
}

#[derive(Default)]
pub struct Property {
    pub value: Option<Rc<Value>>,
    pub samples: Vec<(f64, Rc<Value>)>,
    pub targets: Option<Rc<Value>>,
    pub is_relationship: bool,
    pub overrides_descendants: bool,
    pub interpolation: Option<Sym>,
    pub element_size: Option<usize>,
    pub type_name: Sym,
}

impl Property {
    pub fn apply_metadata(&mut self, name: &str, value: &Value, symbols: &Symbols) {
        match name {
            "interpolation" => {
                if let Some(text) = value.text() {
                    self.interpolation = Some(text);
                }
            }
            "elementSize" => {
                if let Some(size) = value.double()
                    && (1.0..=4096.0).contains(&size)
                {
                    self.element_size = Some(size as usize);
                }
            }
            "bindMaterialAs" => {
                self.overrides_descendants =
                    value.text().is_some_and(|text| symbols.text(text) == "strongerThanDescendants");
            }
            _ => {}
        }
    }
}

pub struct PrimSpec {
    pub name: Sym,
    pub parent: u32,
    pub alias: Option<u32>,
    pub path_len: u32,
    pub specifier: Specifier,
    pub type_name: Sym,
    pub metadata: SymMap<Rc<Value>>,
    pub properties: SymMap<Property>,
    pub children: Vec<u32>,
    pub variants: SymMap<SymMap<u32>>,
}

pub struct Layer {
    pub metadata: SymMap<Rc<Value>>,
    pub prims: Vec<PrimSpec>,
    pub child_index: HashMap<(u32, Sym), u32>,
}

impl Layer {
    pub fn new() -> Layer {
        Layer {
            metadata: SymMap::default(),
            prims: vec![PrimSpec {
                name: EMPTY,
                parent: 0,
                alias: None,
                path_len: 1,
                specifier: Specifier::Define,
                type_name: EMPTY,
                metadata: SymMap::default(),
                properties: SymMap::default(),
                children: Vec::new(),
                variants: SymMap::default(),
            }],
            child_index: HashMap::new(),
        }
    }

    pub fn path(&self, prim: u32, symbols: &Symbols) -> String {
        let mut index = prim as usize;
        while let Some(alias) = self.prims[index].alias {
            index = alias as usize;
        }
        let mut names = Vec::new();
        while index != 0 {
            names.push(self.prims[index].name);
            index = self.prims[index].parent as usize;
            while let Some(alias) = self.prims[index].alias {
                index = alias as usize;
            }
        }
        let mut text = String::from("/");
        for &name in names.iter().rev() {
            if text != "/" {
                text.push('/');
            }
            text.push_str(symbols.text(name));
        }
        text
    }

    fn add(&mut self, name: Sym, parent: u32, alias: Option<u32>, path_len: usize, limit: usize) -> Result<u32, Error> {
        if self.prims.len() >= limit || path_len > MAX_PATH_BYTES {
            return Err(Error::TooComplex);
        }
        self.prims.push(PrimSpec {
            name,
            parent,
            alias,
            path_len: path_len as u32,
            specifier: Specifier::Over,
            type_name: EMPTY,
            metadata: SymMap::default(),
            properties: SymMap::default(),
            children: Vec::new(),
            variants: SymMap::default(),
        });
        Ok((self.prims.len() - 1) as u32)
    }

    pub fn child(&mut self, parent: u32, name: Sym, symbols: &Symbols, limit: usize) -> Result<u32, Error> {
        if let Some(&existing) = self.child_index.get(&(parent, name)) {
            return Ok(existing);
        }
        let parent_len = self.prims[parent as usize].path_len as usize;
        let name_len = symbols.text(name).len();
        let path_len = if parent_len == 1 { 1 + name_len } else { parent_len + 1 + name_len };
        let index = self.add(name, parent, None, path_len, limit)?;
        self.prims[parent as usize].children.push(index);
        self.child_index.insert((parent, name), index);
        Ok(index)
    }

    pub fn variant(&mut self, owner: u32, set: Sym, name: Sym, limit: usize) -> Result<u32, Error> {
        let owner_prim = &self.prims[owner as usize];
        if let Some(&existing) = owner_prim.variants.get(set).and_then(|names| names.get(name)) {
            return Ok(existing);
        }
        let (owner_name, path_len) = (owner_prim.name, owner_prim.path_len as usize);
        let index = self.add(owner_name, owner, Some(owner), path_len, limit)?;
        self.prims[owner as usize].variants.entry_or_default(set).insert(name, index);
        Ok(index)
    }

    pub fn prim_at(&self, path: &str, symbols: &Symbols) -> Option<u32> {
        let mut index = 0u32;
        for part in path.split('/').filter(|part| !part.is_empty()) {
            let name = symbols.find(part)?;
            index = *self.child_index.get(&(index, name))?;
        }
        Some(index)
    }
}
