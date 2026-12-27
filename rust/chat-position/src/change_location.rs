use crate::units::Px;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum ChangeLocation {
    End,
    Start,
    At(Px),
    Whole,
    Reflow,
}

impl ChangeLocation {
    #[inline]
    pub const fn map(self, point_px: Px, old_height_px: Px, new_height_px: Px) -> Px {
        let new_height = if new_height_px < 0 { 0i128 } else { new_height_px as i128 };
        let h = old_height_px as i128;
        let p = point_px as i128;
        let delta = new_height - h;
        let point = match self {
            ChangeLocation::End | ChangeLocation::Whole => p,
            ChangeLocation::Start => p + delta,
            ChangeLocation::At(y) => {
                let y = y as i128;
                if p < y {
                    p
                } else if delta < 0 && p < y - delta {
                    y
                } else {
                    p + delta
                }
            }
            ChangeLocation::Reflow => {
                if h <= 0 {
                    return 0;
                }
                let p_pos = if p < 0 { 0 } else { p };
                let scaled = (p_pos * new_height + h / 2) / h;
                return (if scaled < new_height { scaled } else { new_height }) as Px;
            }
        };
        let clamped = if point < 0 {
            0
        } else if point > new_height {
            new_height
        } else {
            point
        };
        clamped as Px
    }

    #[inline]
    pub const fn map_into_regroup(
        self,
        member_offset_px: Px,
        point_px: Px,
        run_height_px: Px,
        new_height_px: Px,
    ) -> Px {
        let combined = (member_offset_px as i128) + (point_px as i128);
        let new_height = if new_height_px < 0 { 0i128 } else { new_height_px as i128 };
        let h = run_height_px as i128;
        let delta = new_height - h;
        let point = match self {
            ChangeLocation::End | ChangeLocation::Whole => combined,
            ChangeLocation::Start => combined + delta,
            ChangeLocation::At(y) => {
                let y = y as i128;
                if combined < y {
                    combined
                } else if delta < 0 && combined < y - delta {
                    y
                } else {
                    combined + delta
                }
            }
            ChangeLocation::Reflow => {
                if h <= 0 {
                    return 0;
                }
                let p_pos = if combined < 0 { 0 } else { combined };
                let scaled = (p_pos * new_height + h / 2) / h;
                return (if scaled < new_height { scaled } else { new_height }) as Px;
            }
        };
        let clamped = if point < 0 {
            0
        } else if point > new_height {
            new_height
        } else {
            point
        };
        clamped as Px
    }
}
