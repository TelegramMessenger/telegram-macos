use super::layer::Layer;
use super::layer::counted::{CHILD_SORTS, KEY_STEPS, PATH_TEXTS};
use super::symbols::Symbols;
use super::{crate_file, usda};
use std::rc::Rc;

const TOKEN: u64 = 11;
const DICTIONARY: u64 = 31;
const PATH_LIST: u64 = 34;
const TOKEN_VECTOR: u64 = 41;
const INLINED: u64 = 1 << 62;
const PRIM: i32 = 6;
const PSEUDO_ROOT: i32 = 7;
const RELATIONSHIP: i32 = 8;

#[derive(Default)]
struct Crate {
    tokens: Vec<String>,
    strings: Vec<u32>,
    fields: Vec<(u32, u64)>,
    field_sets: Vec<i32>,
    specs: Vec<[i32; 3]>,
    blob: Vec<u8>,
}

fn word(out: &mut Vec<u8>, value: usize) {
    out.extend_from_slice(&(value as u64).to_le_bytes());
}

fn literals(data: &[u8]) -> Vec<u8> {
    let mut block = vec![0, (data.len().min(15) << 4) as u8];
    if data.len() >= 15 {
        let mut rest = data.len() - 15;
        while rest >= 255 {
            block.push(255);
            rest -= 255;
        }
        block.push(rest as u8);
    }
    block.extend_from_slice(data);
    let mut out = Vec::new();
    word(&mut out, block.len());
    out.extend(block);
    out
}

fn integers(values: &[i32]) -> Vec<u8> {
    let mut data = vec![0; 4];
    data.extend(vec![0xff; (values.len() * 2).div_ceil(8)]);
    let mut previous = 0i32;
    for &value in values {
        data.extend_from_slice(&value.wrapping_sub(previous).to_le_bytes());
        previous = value;
    }
    literals(&data)
}

impl Crate {
    fn token(&mut self, text: &str) -> u32 {
        let found = self.tokens.iter().position(|token| token == text);
        found.unwrap_or_else(|| {
            self.tokens.push(text.to_string());
            self.tokens.len() - 1
        }) as u32
    }

    fn put(&mut self, data: &[u8]) -> u64 {
        let at = 88 + self.blob.len() as u64;
        self.blob.extend_from_slice(data);
        at
    }

    fn list(&mut self, header: &[u8], items: &[u32]) -> u64 {
        let mut data = header.to_vec();
        word(&mut data, items.len());
        for item in items {
            data.extend_from_slice(&item.to_le_bytes());
        }
        self.put(&data)
    }

    fn field_set(&mut self, fields: &[(&str, u64)]) -> i32 {
        let start = self.field_sets.len() as i32;
        for &(name, representation) in fields {
            let name = self.token(name);
            self.field_sets.push(self.fields.len() as i32);
            self.fields.push((name, representation));
        }
        self.field_sets.push(-1);
        start
    }

    fn read(mut self, children: &[&str], properties: &[&str]) -> (Layer, Symbols) {
        let mut elements = vec![0];
        elements.extend(children.iter().map(|name| self.token(name) as i32));
        elements.extend(properties.iter().map(|name| -(self.token(name) as i32)));
        let count = elements.len();
        let mut jumps = vec![0; count];
        jumps[0] = -1;
        jumps[count - 1] = -2;
        if !properties.is_empty() {
            jumps[children.len()] = -1;
        }

        let text: Vec<u8> = self.tokens.iter().flat_map(|token| token.bytes().chain([0])).collect();
        let mut tokens = Vec::new();
        word(&mut tokens, self.tokens.len());
        word(&mut tokens, text.len());
        tokens.extend(literals(&text));
        let mut strings = Vec::new();
        word(&mut strings, self.strings.len());
        strings.extend(self.strings.iter().flat_map(|string| string.to_le_bytes()));
        let mut fields = Vec::new();
        word(&mut fields, self.fields.len());
        fields.extend(integers(&self.fields.iter().map(|field| field.0 as i32).collect::<Vec<_>>()));
        fields.extend(literals(&self.fields.iter().flat_map(|field| field.1.to_le_bytes()).collect::<Vec<_>>()));
        let mut field_sets = Vec::new();
        word(&mut field_sets, self.field_sets.len());
        field_sets.extend(integers(&self.field_sets));
        let mut paths = Vec::new();
        word(&mut paths, count);
        word(&mut paths, count);
        paths.extend(integers(&(0..count as i32).collect::<Vec<_>>()));
        paths.extend(integers(&elements));
        paths.extend(integers(&jumps));
        let mut specs = Vec::new();
        word(&mut specs, self.specs.len());
        for column in 0..3 {
            specs.extend(integers(&self.specs.iter().map(|spec| spec[column]).collect::<Vec<_>>()));
        }

        let mut data = vec![0; 88];
        data.extend(&self.blob);
        let mut table = Vec::new();
        let names = ["TOKENS", "STRINGS", "FIELDS", "FIELDSETS", "PATHS", "SPECS"];
        word(&mut table, names.len());
        for (name, body) in names.iter().zip([tokens, strings, fields, field_sets, paths, specs]) {
            let mut padded = [0; 16];
            padded[..name.len()].copy_from_slice(name.as_bytes());
            table.extend(padded);
            word(&mut table, data.len());
            word(&mut table, body.len());
            data.extend(body);
        }
        let start = data.len() as u64;
        data.extend(table);
        data[..8].copy_from_slice(b"PXR-USDC");
        data[9] = 8;
        data[16..24].copy_from_slice(&start.to_le_bytes());

        let mut symbols = Symbols::new();
        let layer = crate_file::read(&data, &mut symbols).expect("crate");
        (layer, symbols)
    }
}

#[test]
fn an_empty_list_of_children_sorts_nothing() {
    let mut file = Crate::default();
    let nothing = file.list(&[], &[]);
    let empty = file.field_set(&[("primChildren", TOKEN_VECTOR << 48 | nothing)]);
    file.specs = vec![[0, empty, PSEUDO_ROOT]; 100];
    CHILD_SORTS.set(0);
    file.read(&["a", "b"], &[]);
    assert_eq!(CHILD_SORTS.get(), 0);
}

#[test]
fn a_list_two_specs_share_is_read_once_and_copied_to_neither() {
    let mut file = Crate::default();
    let targets = file.list(&[3], &[1; 100]);
    let prim = file.field_set(&[]);
    let relationship = file.field_set(&[("targetPaths", PATH_LIST << 48 | targets)]);
    file.specs = vec![[1, prim, PRIM], [2, relationship, RELATIONSHIP], [3, relationship, RELATIONSHIP]];
    PATH_TEXTS.set(0);
    let (layer, symbols) = file.read(&["P"], &["r", "s"]);
    assert_eq!(PATH_TEXTS.get(), 1);
    let target = |name: &str| {
        let property = layer.prims[1].properties.get(symbols.find(name).expect("name")).expect("property");
        property.targets.clone().expect("targets")
    };
    assert!(Rc::ptr_eq(&target("r"), &target("s")));
}

#[test]
fn keys_of_a_binary_dictionary_are_found_by_an_index() {
    let mut file = Crate::default();
    let mut data = Vec::new();
    word(&mut data, 1000);
    for index in 0..1000u32 {
        let key = file.token(&format!("k{index}"));
        file.strings.push(key);
        data.extend_from_slice(&index.to_le_bytes());
        word(&mut data, 8);
        data.extend_from_slice(&(TOKEN << 48 | INLINED | u64::from(key)).to_le_bytes());
    }
    let at = file.put(&data);
    let root = file.field_set(&[("customData", DICTIONARY << 48 | at)]);
    file.specs = vec![[0, root, PSEUDO_ROOT]];
    KEY_STEPS.set(0);
    file.read(&["a"], &[]);
    assert!((1000..3000).contains(&KEY_STEPS.get()), "{}", KEY_STEPS.get());
}

#[test]
fn keys_and_variants_of_text_are_found_by_an_index() {
    let keys: String = (0..1000).map(|index| format!("int k{index} = 1\n")).collect();
    let sets: String = (0..1000).map(|index| format!("variantSet \"s{index}\" = {{ \"a\" {{ }} }}\n")).collect();
    let names: String = (0..1000).map(|index| format!("\"v{index}\" {{ }}\n")).collect();
    for body in [
        format!("def \"A\" (\n customData = {{\n{keys}}}\n) {{\n}}\n"),
        format!("def \"A\" {{\n{sets}}}\n"),
        format!("def \"A\" {{\nvariantSet \"s\" = {{\n{names}}}\n}}\n"),
    ] {
        KEY_STEPS.set(0);
        usda::parse(format!("#usda 1.0\n{body}").as_bytes(), &mut Symbols::new()).expect("layer");
        assert!((1000..10_000).contains(&KEY_STEPS.get()), "{}", KEY_STEPS.get());
    }
}
