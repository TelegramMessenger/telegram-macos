use crate::{Device, clean, description, trim};
use std::cmp::Ordering;
use std::collections::HashSet;
use telegram_characters::{canonical, cluster_end};

#[derive(Default)]
pub struct PhysicalCamera<'a> {
    pub key: &'a str,
    pub instance: Option<&'a str>,
    pub references: &'a [Reference<'a>],
    pub friendly_name: Option<&'a str>,
    pub instance_name: Option<&'a str>,
    pub instance_description: Option<&'a str>,
}

#[derive(Default)]
pub struct Reference<'a> {
    pub linked: bool,
    pub friendly_name: Option<&'a str>,
    pub parameter_name: Option<&'a str>,
}

#[derive(Default)]
pub struct DirectShow<'a> {
    pub key: &'a str,
    pub friendly_name: Option<&'a str>,
    pub path: Option<&'a str>,
}

const KERNEL: &str = r"\\?\";
const CLASS: &str = "##?#";

fn prefix(text: &str, marker: &str) -> bool {
    text.starts_with(marker) && cluster_end(text, marker.len() - 1) == marker.len()
}

fn kernel_link(text: &str) -> bool {
    prefix(text, KERNEL) || prefix(text, CLASS)
}

fn lowercased(text: &str) -> String {
    text.chars().flat_map(char::to_lowercase).collect()
}

fn camera_key(raw: &str) -> String {
    let lower = lowercased(trim(raw));
    let path = if kernel_link(&lower) { &lower[4..] } else { &lower };
    let path = path.split_once("#{").map_or(path, |(left, _)| left);
    canonical(&path.replace('#', r"\")).into_owned()
}

fn physical(row: &PhysicalCamera<'_>, seen: &mut HashSet<String>) -> Option<Device> {
    let reference = row.references.iter().find(|r| r.linked)?;
    let instance = clean(row.instance);
    let fallback = instance.as_deref().unwrap_or(row.key);
    let key = camera_key(fallback);
    if key.is_empty() || !seen.insert(key) {
        return None;
    }
    let id = if prefix(row.key, CLASS) { format!("{KERNEL}{}", &row.key[4..]) } else { fallback.to_owned() };
    let name = [
        reference.friendly_name,
        reference.parameter_name,
        row.friendly_name,
        instance.as_ref().and(row.instance_name),
        instance.as_ref().and(row.instance_description),
    ]
    .into_iter()
    .find_map(description)
    .unwrap_or_else(|| fallback.to_owned());
    Some(Device { id, name })
}

fn valid_key(key: &str) -> bool {
    let mut at = 0;
    while at < key.len() {
        let end = cluster_end(key, at);
        if matches!(&key[at..end], "\0" | r"\") {
            return false;
        }
        at = end;
    }
    !key.is_empty()
}

pub fn cameras(
    sorted_physical: &[PhysicalCamera<'_>],
    sorted_virtual: &[DirectShow<'_>],
    compare: impl Fn(&Device, &Device) -> Ordering,
) -> Vec<Device> {
    let (physical, virtuals) = cameras_split(sorted_physical, sorted_virtual, compare);
    physical.into_iter().chain(virtuals).collect()
}

pub fn cameras_split(
    sorted_physical: &[PhysicalCamera<'_>],
    sorted_virtual: &[DirectShow<'_>],
    compare: impl Fn(&Device, &Device) -> Ordering,
) -> (Vec<Device>, Vec<Device>) {
    let mut seen = HashSet::new();
    let mut physical_devices: Vec<_> = sorted_physical.iter().filter_map(|row| physical(row, &mut seen)).collect();
    physical_devices.sort_by(&compare);
    let mut virtual_ids = HashSet::new();
    let mut virtual_devices = Vec::new();
    for row in sorted_virtual {
        if !valid_key(row.key) {
            continue;
        }
        let Some(name) = clean(row.friendly_name) else { continue };
        let (id, key) = if let Some(path) = clean(row.path) {
            let key = camera_key(&path);
            if key.is_empty() || seen.contains(&key) || kernel_link(&path) {
                continue;
            }
            (path, key)
        } else {
            let id = lowercased(row.key);
            let key = canonical(&id).into_owned();
            (id, key)
        };
        if virtual_ids.insert(key) {
            virtual_devices.push(Device { id, name })
        }
    }
    virtual_devices.sort_by(compare);
    (physical_devices, virtual_devices)
}
