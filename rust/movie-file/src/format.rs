#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Media {
    Video { width: u16, height: u16 },
    Audio { channels: u16, bit_rate: i64 },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TrackFormat {
    media: Media,
    timescale: u32,
    configuration: Vec<u8>,
}

impl TrackFormat {
    pub fn h264(width: i64, height: i64, timescale: i64, configuration: &[u8]) -> Option<Self> {
        let sides = 1..=i64::from(u16::MAX);
        if !sides.contains(&width)
            || !sides.contains(&height)
            || !(1..=1_000_000).contains(&timescale)
            || configuration.first() != Some(&1)
        {
            return None;
        }
        Some(Self {
            media: Media::Video { width: width as u16, height: height as u16 },
            timescale: timescale as u32,
            configuration: configuration.to_vec(),
        })
    }

    pub fn aac(sample_rate: i64, channels: i64, bit_rate: i64, configuration: &[u8]) -> Option<Self> {
        if !(1..=i64::from(u16::MAX)).contains(&sample_rate)
            || !(1..=2).contains(&channels)
            || bit_rate < 0
            || configuration.is_empty()
        {
            return None;
        }
        Some(Self {
            media: Media::Audio { channels: channels as u16, bit_rate },
            timescale: sample_rate as u32,
            configuration: configuration.to_vec(),
        })
    }

    pub fn media(&self) -> Media {
        self.media
    }

    pub fn timescale(&self) -> u32 {
        self.timescale
    }

    pub fn configuration(&self) -> &[u8] {
        &self.configuration
    }

    pub fn is_video(&self) -> bool {
        matches!(self.media, Media::Video { .. })
    }
}
