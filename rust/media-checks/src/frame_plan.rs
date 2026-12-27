use crate::limits::{MAXIMUM_PICTURE_SIDE, valid_dimensions};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Size {
    pub width: f64,
    pub height: f64,
}

impl Size {
    pub const ZERO: Self = Self { width: 0.0, height: 0.0 };

    pub const fn new(width: f64, height: f64) -> Self {
        Self { width, height }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FrameFormat {
    Bgra,
    VideoRangeNV12,
    Other,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Conversion {
    Bgra,
    Transfer,
    OrientedNV12 { rotated: bool, resample: bool },
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct FramePlan {
    pub conversion: Conversion,
    pub transfer_size: Size,
}

impl FramePlan {
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        width: i64,
        height: i64,
        output: Size,
        format: FrameFormat,
        a: f64,
        b: f64,
        c: f64,
        d: f64,
    ) -> Option<Self> {
        let max_side = f64::from(MAXIMUM_PICTURE_SIDE);
        if !valid_dimensions(width, height)
            || !a.is_finite()
            || !b.is_finite()
            || !c.is_finite()
            || !d.is_finite()
            || (a == 0.0 && b == 0.0 && c == 0.0 && d == 0.0)
            || output.width.round() != output.width
            || output.height.round() != output.height
            || !(1.0..=max_side).contains(&output.width)
            || !(1.0..=max_side).contains(&output.height)
        {
            return None;
        }
        let source = Size::new(width as f64, height as f64);
        let rotated = a == 0.0 && d == 0.0;
        if format == FrameFormat::VideoRangeNV12 && (rotated || (b == 0.0 && c == 0.0)) {
            let transfer_size = if rotated { Size::new(output.height, output.width) } else { output };
            let resample = transfer_size.width == source.width && transfer_size.height == source.height;
            Some(Self { conversion: Conversion::OrientedNV12 { rotated, resample }, transfer_size })
        } else {
            let conversion = if format == FrameFormat::Bgra { Conversion::Bgra } else { Conversion::Transfer };
            Some(Self { conversion, transfer_size: source })
        }
    }

    pub fn fit(bounds: Size, maximum: Size) -> Option<(f64, Size)> {
        if !bounds.width.is_finite()
            || !bounds.height.is_finite()
            || bounds.width <= 0.0
            || bounds.height <= 0.0
            || !maximum.width.is_finite()
            || !maximum.height.is_finite()
            || maximum.width <= 0.0
            || maximum.height <= 0.0
        {
            return None;
        }
        let scale = 1.0_f64.min(maximum.width / bounds.width).min(maximum.height / bounds.height);
        if !(scale > 0.0) {
            return None;
        }
        let mut width = 1.0_f64.max(bounds.width.trunc());
        let mut height = 1.0_f64.max(bounds.height.trunc());
        if scale < 1.0 {
            if bounds.width / maximum.width >= bounds.height / maximum.height {
                width = 1.0_f64.max(bounds.width.min(maximum.width).trunc());
                height = (width / f64::from((bounds.width / bounds.height) as f32)).trunc();
            } else {
                height = 1.0_f64.max(bounds.height.min(maximum.height).trunc());
                width = (height / f64::from((bounds.height / bounds.width) as f32)).trunc();
            }
        }
        let limit = i64::MAX as f64;
        if !(width < limit && height < limit) {
            return None;
        }
        Some((scale, Size::new(1.0_f64.max(width), 1.0_f64.max(height))))
    }
}
