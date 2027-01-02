#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Color {
    pub red: f64,
    pub green: f64,
    pub blue: f64,
    pub alpha: f64,
}

impl Color {
    pub const WHITE: Self = Self::rgb(0xFF_FFFF);
    pub const BLACK: Self = Self::rgb(0);

    pub const fn rgb(rgb: u32) -> Self {
        Self {
            red: ((rgb >> 16) & 0xff) as f64 / 255.0,
            green: ((rgb >> 8) & 0xff) as f64 / 255.0,
            blue: (rgb & 0xff) as f64 / 255.0,
            alpha: 1.0,
        }
    }

    pub fn lightness(&self) -> f64 {
        0.2126 * self.red + 0.7152 * self.green + 0.0722 * self.blue
    }

    pub fn hex_string(&self) -> String {
        // Swift's `max(0, min(255, x))`, which gives 255 for NaN.
        let byte = |value: f64| {
            let rounded = (value * 255.0).round();
            let least = if rounded < 255.0 { rounded } else { 255.0 };
            (if least >= 0.0 { least } else { 0.0 }) as u32
        };
        const DIGITS: &[u8; 16] = b"0123456789ABCDEF";
        let mut hex = String::with_capacity(6);
        for value in [self.red, self.green, self.blue] {
            let value = byte(value);
            hex.push(char::from(DIGITS[(value >> 4) as usize]));
            hex.push(char::from(DIGITS[(value & 15) as usize]));
        }
        hex
    }

    pub fn with_alpha(&self, alpha: f64) -> Self {
        Self { alpha, ..*self }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ToolState {
    pub color: Color,
    pub size: f64,
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub enum Tool {
    #[default]
    Pen,
    Arrow,
    Marker,
    Neon,
    Blur,
    Eraser,
}

impl Tool {
    pub const ALL: [Self; 6] = [Self::Pen, Self::Arrow, Self::Marker, Self::Neon, Self::Blur, Self::Eraser];

    pub fn has_color(self) -> bool {
        self != Self::Blur && self != Self::Eraser
    }

    pub fn filter_distance(self) -> f64 {
        if self == Self::Marker || self == Self::Neon { 3.0 } else { 2.0 }
    }

    pub fn default_state(self) -> ToolState {
        let (color, size) = match self {
            Self::Pen => (Color::rgb(0xFF_453A), 0.23),
            Self::Arrow => (Color::rgb(0xFF_8A00), 0.23),
            Self::Marker => (Color::rgb(0xFF_D60A), 0.75),
            Self::Neon => (Color::rgb(0x34_C759), 0.4),
            Self::Blur | Self::Eraser => (Color::WHITE, 0.5),
        };
        ToolState { color, size }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ToolSettings {
    pub tool: Tool,
    states: [ToolState; 6],
}

impl Default for ToolSettings {
    fn default() -> Self {
        Self::new(Tool::Pen)
    }
}

impl ToolSettings {
    pub fn new(tool: Tool) -> Self {
        Self { tool, states: Tool::ALL.map(Tool::default_state) }
    }

    /// `saved` has for each tool, in the order of `Tool::ALL`, its red, green, blue, alpha and size,
    /// or nothing when the stored value is missing or is not five numbers.
    pub fn saved(saved: [Option<[f64; 5]>; 6], saved_tool: i64) -> Self {
        let tool = usize::try_from(saved_tool).ok().and_then(|index| Tool::ALL.get(index));
        let mut settings = Self::new(tool.copied().unwrap_or_default());
        for (state, values) in settings.states.iter_mut().zip(saved) {
            if let Some([red, green, blue, alpha, size]) = values {
                let least = if size < 1.0 { size } else { 1.0 };
                let size = if least >= 0.0 { least } else { 0.0 };
                *state = ToolState { color: Color { red, green, blue, alpha }, size };
            }
        }
        settings
    }

    pub fn state(&self, tool: Tool) -> ToolState {
        self.states[tool as usize]
    }

    pub fn state_mut(&mut self, tool: Tool) -> &mut ToolState {
        &mut self.states[tool as usize]
    }

    /// What is stored, in the order of `Tool::ALL`.
    pub fn saved_states(&self) -> [[f64; 5]; 6] {
        self.states.map(|state| [state.color.red, state.color.green, state.color.blue, state.color.alpha, state.size])
    }
}
