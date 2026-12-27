use crate::{Device, clean, description, role_timestamp, trim};
use std::cmp::Ordering;
use std::collections::HashSet;
use telegram_characters::is_same;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AudioFlow {
    Render,
    Capture,
}

impl AudioFlow {
    fn prefix(self) -> &'static str {
        match self {
            Self::Render => "{0.0.0.00000000}.",
            Self::Capture => "{0.0.1.00000000}.",
        }
    }
}

#[derive(Default)]
pub struct AudioDevice<'a> {
    pub key: &'a str,
    pub state: u32,
    pub friendly_name: Option<&'a str>,
    pub description: Option<&'a str>,
    pub adapter: Option<&'a str>,
    pub roles: [&'a [u8]; 3],
    pub levels: [u32; 3],
}

#[derive(Debug, PartialEq, Eq)]
pub struct Endpoints {
    pub devices: Vec<Device>,
    pub preferred: Option<usize>,
}

pub fn normalized_guid(raw: &str) -> Option<String> {
    let text = trim(raw);
    let mut inner = text.strip_prefix('{')?.strip_suffix('}')?.split('-');
    for width in [8, 4, 4, 4, 12] {
        let group = inner.next()?;
        if group.chars().count() != width
            || !group.chars().all(|c| c.is_ascii_hexdigit() || matches!(c,'０'..='９' | 'Ａ'..='Ｆ' | 'ａ'..='ｆ'))
        {
            return None;
        }
    }
    inner.next().is_none().then(|| text.to_lowercase())
}

pub fn output_guid(id: &str) -> Option<String> {
    normalized_guid(id.strip_prefix(AudioFlow::Render.prefix())?)
}

impl AudioDevice<'_> {
    pub fn friendly_name(&self, fallback: String, contains: &impl Fn(&str, &str) -> bool) -> String {
        if let Some(name) = clean(self.friendly_name) {
            return name;
        }
        match (description(self.description), clean(self.adapter)) {
            (Some(desc), Some(adapter)) if !contains(&desc, &adapter) => format!("{desc} ({adapter})"),
            (Some(name), _) | (None, Some(name)) => name,
            _ => fallback,
        }
    }
}

#[derive(Default, Debug, PartialEq, Eq, PartialOrd, Ord)]
struct Rank {
    roles: [u64; 3],
    levels: [u32; 3],
}

struct Candidate {
    device: Device,
    rank: Rank,
}

fn preferred(list: &[Candidate], communications: Option<&str>, wave: Option<&str>) -> Option<usize> {
    if list.is_empty() {
        return None;
    }
    if let Some(id) = communications {
        return Some(list.iter().position(|c| c.device.id.eq_ignore_ascii_case(id) && id.is_ascii()).unwrap_or(0));
    }
    let best = |eligible: &dyn Fn(&Candidate) -> bool| {
        list.iter()
            .enumerate()
            .filter(|(_, c)| eligible(c))
            .max_by(|(_, a), (_, b)| a.rank.cmp(&b.rank).then_with(|| b.device.id.cmp(&a.device.id)))
            .map(|(i, _)| i)
    };
    if let Some(wave) = clean(wave) {
        if let Some(index) = best(&|c| is_same(&c.device.name, &wave)) {
            return Some(index);
        }
        if wave.encode_utf16().count() >= 31 {
            let prefix_matches = |c: &Candidate| {
                let units: Vec<_> = c.device.name.encode_utf16().take(31).collect();
                is_same(&String::from_utf16_lossy(&units), &wave)
            };
            if let Some(index) = best(&prefix_matches) {
                return Some(index);
            }
        }
    }
    best(&|c| c.rank != Rank::default())
}

pub fn endpoints_for_calls(
    flow: AudioFlow,
    sorted_devices: &[AudioDevice<'_>],
    communications: Option<&str>,
    wave: Option<&str>,
    compare_names: impl Fn(&str, &str) -> Ordering,
    contains_ignoring_case: impl Fn(&str, &str) -> bool,
) -> Endpoints {
    let mut seen = HashSet::new();
    let mut candidates = Vec::new();
    for row in sorted_devices {
        if row.state != 1 {
            continue;
        }
        let Some(key) = normalized_guid(row.key) else { continue };
        let id = format!("{}{key}", flow.prefix());
        if !seen.insert(id.clone()) {
            continue;
        }
        let name = row.friendly_name(key, &contains_ignoring_case);
        let rank = Rank { roles: row.roles.map(role_timestamp), levels: row.levels };
        candidates.push(Candidate { device: Device { id, name }, rank });
    }
    candidates
        .sort_by(|a, b| compare_names(&a.device.name, &b.device.name).then_with(|| a.device.id.cmp(&b.device.id)));
    let preferred = preferred(&candidates, communications, wave);
    Endpoints { devices: candidates.into_iter().map(|c| c.device).collect(), preferred }
}
