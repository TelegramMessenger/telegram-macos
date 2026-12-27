#[derive(Clone, Copy, Debug)]
pub struct DeltaLimits {
    pub entries: usize,
    pub table_bytes: usize,
    pub file_bytes: usize,
    pub path_bytes: usize,
    pub name_bytes: usize,
}

impl Default for DeltaLimits {
    fn default() -> Self {
        Self {
            entries: 100_000,
            table_bytes: 64 << 20,
            file_bytes: 1 << 30,
            path_bytes: 1024,
            name_bytes: 255,
        }
    }
}

impl DeltaLimits {
    pub(crate) fn bounded(self) -> Self {
        let maximum = Self::default();
        Self {
            entries: self.entries.min(maximum.entries),
            table_bytes: self.table_bytes.min(maximum.table_bytes),
            file_bytes: self.file_bytes.min(maximum.file_bytes),
            path_bytes: self.path_bytes.min(maximum.path_bytes),
            name_bytes: self.name_bytes.min(maximum.name_bytes),
        }
    }

    pub fn is_safe_component(&self, name: &[u8]) -> bool {
        !matches!(name, b"" | b"." | b"..")
            && name.len() <= self.name_bytes
            && name.iter().all(|&b| b >= 0x20 && b != 0x7f && b != b'/')
    }

    pub fn is_safe_entry_path(&self, path: &[u8]) -> bool {
        path.len() < self.path_bytes / 2
            && path
                .split(|&b| b == b'/')
                .all(|part| self.is_safe_component(part))
    }
}

pub fn is_safe_name(name: &[u8]) -> bool {
    DeltaLimits::default().is_safe_component(name)
        && !name.contains(&b'"')
        && !name.contains(&b'\\')
}

pub fn output_within_limits(
    source_bytes: u64,
    source_entries: u64,
    bytes: u64,
    entries: u64,
) -> bool {
    bytes.saturating_sub(source_bytes) <= 2 << 30
        && entries.saturating_sub(source_entries) <= DeltaLimits::default().entries as u64
}
