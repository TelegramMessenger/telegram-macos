use super::{Finding, Line, Severity};

impl<'a> Line<'a> {
    pub(super) fn row_animation(self) -> Finding<'a> {
        self.finding(
            "row-animation",
            Severity::Error,
            "`.animation` on a view inside a list loop animates every frame change the list makes to the row, so it lags behind its neighbours while scrolling.".into(),
            "Delete it. Let the host's structural animation move rows; give inserted and removed rows a `.transition(\"|fade/0.1/easeOut\")` and change data inside `withAnimation(0.25) { … }`.".into(),
            "design/3.4-lists-structural-animation-never-per-row",
        )
    }

    pub(super) fn stretched_mask(self) -> Finding<'a> {
        self.finding(
            "stretched-mask",
            Severity::Error,
            "The masked box is sized by fill or a frame, so the icon stretches to the button size.".into(),
            "Let an invisible `Image(name).opacity(0)` size the box, mask that box, and frame a wrapper: `ZStack { Image(n).opacity(0) }.background(.text).mask(image: n)` inside the framed button.".into(),
            "design/5.4-a-tinted-icon-is-stretched-or-huge",
        )
    }

    pub(super) fn ad_hoc_color(self, color: &str) -> Finding<'a> {
        self.finding(
            "ad-hoc-color",
            Severity::Warning,
            format!("{color} is a fixed colour: it won't follow the day and night themes or the accent.").into(),
            "Use a theme token (`.text`, `.secondary`, `.accent`, `.card`, `.listGray`, …) or a tint such as `color(.accent, 0.12)`.".into(),
            "design/2.9-avoid",
        )
    }

    pub(super) fn bounce(self) -> Finding<'a> {
        self.finding(
            "bounce",
            Severity::Error,
            "A scale bump on a changing value reads as a bounce; the owner removed it explicitly.".into(),
            "Remove the keyframes and roll the digits: `Text(\"\\(count)\").counter()`.".into(),
            "design/5.5-a-number-bounces-when-it-changes",
        )
    }

    pub(super) fn untokenized_spacing(self, literal: &str, token: &str, role: &str) -> Finding<'a> {
        self.finding(
            "untokenized-spacing",
            Severity::Info,
            format!("{literal} plays the role of `{token}` ({role}).").into(),
            format!("Use `{token}` so a change to the shared constant restyles this screen too.").into(),
            "design/2.1-tokens",
        )
    }

    pub(super) fn off_scale_spacing(self, value: usize) -> Finding<'a> {
        self.finding(
            "off-scale-spacing",
            Severity::Info,
            format!("spacing {value} is off the spacing scale.").into(),
            "Use one of 4, 6, 8, 10, 12, 14, 16, 20 or 30 between blocks; small values belong inside a component."
                .into(),
            "design/2.2-spacing-scale",
        )
    }

    pub(super) fn nested_card(self) -> Finding<'a> {
        self.finding(
            "nested-card",
            Severity::Warning,
            "A card inside a card.".into(),
            "Keep one card level; separate rows with `RowSeparator` instead.".into(),
            "design/2.3-cards-and-lists",
        )
    }

    pub(super) fn slow_motion(self, duration: &str) -> Finding<'a> {
        self.finding(
            "slow-motion",
            Severity::Warning,
            format!("A {duration} s animation is slow for UI feedback.").into(),
            "Use 0.2–0.35 s with easeOut for responses.".into(),
            "design/3.1-durations",
        )
    }

    pub(super) fn literal_text(self, literal: &str) -> Finding<'a> {
        self.finding(
            "literal-text",
            Severity::Info,
            format!("\"{literal}\" is shown as typed, in every language.").into(),
            "Add a key to Localizable.strings and use `l10n(\"Key\")`.".into(),
            "design/7-self-review-checklist",
        )
    }

    pub(super) fn missing_states(self) -> Finding<'a> {
        self.finding(
            "missing-states",
            Severity::Warning,
            "The list is fed by a source but the screen has no loading or empty state.".into(),
            "Show `LoadingState()` until the data is ready and `EmptyState(…)` only when it is ready and empty, in the same box so nothing jumps.".into(),
            "design/2.7-empty-loading-and-error-states",
        )
    }
}
