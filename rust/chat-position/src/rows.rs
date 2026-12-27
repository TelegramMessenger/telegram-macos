use crate::units::Px;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct RowKey(pub i64);

impl RowKey {
    #[inline]
    pub const fn new(raw: i64) -> Self {
        Self(raw)
    }

    #[inline]
    pub const fn raw(self) -> i64 {
        self.0
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub struct RowFlags(pub u8);

impl RowFlags {
    pub const EMPTY: RowFlags = RowFlags(0);
    pub const NOT_ANCHORABLE: RowFlags = RowFlags(1 << 0);
    pub const DATE_HEADER: RowFlags = RowFlags(1 << 1);
    pub const UNREAD_DIVIDER: RowFlags = RowFlags(1 << 2);
    pub const SPONSORED: RowFlags = RowFlags(1 << 3);
    pub const READING_EXCLUDED: RowFlags = RowFlags((1 << 0) | (1 << 1) | (1 << 2));
    pub const CLEARANCE_EXEMPT: RowFlags = Self::READING_EXCLUDED;

    #[inline]
    pub const fn from_raw(raw: u8) -> Self {
        Self(raw)
    }

    #[inline]
    pub const fn raw_value(self) -> u8 {
        self.0
    }

    #[inline]
    pub const fn contains(self, other: RowFlags) -> bool {
        (self.0 & other.0) == other.0
    }

    #[inline]
    pub const fn is_disjoint(self, other: RowFlags) -> bool {
        (self.0 & other.0) == 0
    }

    #[inline]
    pub const fn union(self, other: RowFlags) -> RowFlags {
        RowFlags(self.0 | other.0)
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct HistoryOrder {
    pub major: i64,
    pub minor: i32,
}

impl HistoryOrder {
    #[inline]
    pub const fn new(major: i64, minor: i32) -> Self {
        Self { major, minor }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct RowSpec {
    pub key: RowKey,
    height_px: Px,
    pub flags: RowFlags,
    pub order: HistoryOrder,
    pub is_arrival: bool,
}

impl RowSpec {
    pub const MAX_HEIGHT_PX: Px = i32::MAX as Px;

    #[inline]
    pub const fn new(key: RowKey, height_px: Px, flags: RowFlags, order: HistoryOrder, is_arrival: bool) -> Self {
        Self { key, height_px: Self::storable_height(height_px), flags, order, is_arrival }
    }

    #[inline]
    pub const fn try_new_exact(
        key: RowKey,
        height_px: Px,
        flags: RowFlags,
        order: HistoryOrder,
        is_arrival: bool,
    ) -> Option<Self> {
        if height_px >= 0 && height_px <= Self::MAX_HEIGHT_PX {
            Some(Self { key, height_px, flags, order, is_arrival })
        } else {
            None
        }
    }

    #[inline]
    pub const fn height_px(&self) -> Px {
        self.height_px
    }

    #[inline]
    pub fn set_height_px(&mut self, height_px: Px) {
        self.height_px = Self::storable_height(height_px);
    }

    #[inline]
    pub const fn storable_height(height_px: Px) -> Px {
        if height_px < 0 {
            0
        } else if height_px > Self::MAX_HEIGHT_PX {
            Self::MAX_HEIGHT_PX
        } else {
            height_px
        }
    }
}
