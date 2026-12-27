#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Budget {
    Initial,
    Doubled,
}

impl Budget {
    pub fn engine(version: [u32; 3]) -> Self {
        if version < [1, 8, 0] { Self::Initial } else { Self::Doubled }
    }

    fn scale(self) -> usize {
        match self {
            Self::Initial => 1,
            Self::Doubled => 2,
        }
    }

    pub fn resources(self) -> Resources {
        let scale = self.scale();
        Resources {
            source_bytes: scale * (64 << 10),
            package_bytes: scale * (8 << 20),
            document_bytes: scale << 20,
            model_assets: scale * 16,
            model_clips: scale * 32,
            audio_assets: scale * 32,
            audio_bytes: scale * (6 << 20),
            decoded_audio_bytes: scale * (48 << 20),
            asset_hashes: scale * 64,
        }
    }

    pub fn admit<'a>(self, sizes: &[(&'a str, usize)]) -> Result<(), Admission<'a>> {
        let limits = self.resources();
        let total = sizes.iter().try_fold(0usize, |n, (_, size)| n.checked_add(*size)).ok_or(Admission::Overflow)?;
        if total > limits.package_bytes {
            return Err(Admission::Package { total, fits_doubled: total <= Self::Doubled.resources().package_bytes });
        }
        if sizes.iter().any(|(path, _)| !path.is_ascii()) {
            return Err(Admission::NotAscii);
        }
        if let Some(&(path, bytes)) = sizes
            .iter()
            .filter(|&&(path, bytes)| {
                bytes > limits.source_bytes && !path.starts_with("assets/") && path != "signature.json"
            })
            .min_by_key(|&&(path, _)| path)
        {
            return Err(Admission::Source {
                path,
                bytes,
                fits_doubled: bytes <= Self::Doubled.resources().source_bytes,
            });
        }
        Ok(())
    }
}

pub struct Resources {
    pub source_bytes: usize,
    pub package_bytes: usize,
    pub document_bytes: usize,
    pub model_assets: usize,
    pub model_clips: usize,
    pub audio_assets: usize,
    pub audio_bytes: usize,
    pub decoded_audio_bytes: usize,
    pub asset_hashes: usize,
}

#[derive(Debug, PartialEq)]
pub enum Admission<'a> {
    Overflow,
    NotAscii,
    Package { total: usize, fits_doubled: bool },
    Source { path: &'a str, bytes: usize, fits_doubled: bool },
}

#[derive(Default)]
pub struct Counts {
    pub nodes: usize,
    pub expressions: usize,
    pub actions: usize,
    pub sources: usize,
    pub state_slots: usize,
}

#[derive(Debug, PartialEq)]
pub struct Overrun {
    pub resource: &'static str,
    pub count: usize,
    pub limit: usize,
    pub fits_doubled: bool,
}

pub fn overrun(version: [u32; 3], counts: &Counts) -> Option<Overrun> {
    let scale = Budget::engine(version).scale();
    let limits = [
        ("nodes", counts.nodes, 1024),
        ("expressions", counts.expressions, 4096),
        ("actions", counts.actions, 512),
        ("sources", counts.sources, 32),
        ("state slots", counts.state_slots, 256),
    ];
    let (resource, count, initial) = limits.into_iter().find(|&(_, count, limit)| count > scale * limit)?;
    Some(Overrun {
        resource,
        count,
        limit: scale * initial,
        fits_doubled: limits.iter().all(|&(_, n, max)| n <= 2 * max),
    })
}
