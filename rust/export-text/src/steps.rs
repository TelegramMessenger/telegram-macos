#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ExportUpdate {
    Progress,
    Encrypting,
    Completed { has_failed_chats: bool, encrypted: bool },
    Failed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ExportEffect {
    Finish { success: bool },
    ShowPassword,
    HideBanner,
    Reveal,
    ReportCompleted,
    ReportFailure,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ExportState {
    is_account: bool,
    update: Option<ExportUpdate>,
    is_finished: bool,
}

impl ExportState {
    pub fn new(is_account: bool) -> Self {
        Self { is_account, update: None, is_finished: false }
    }

    pub fn update(&self) -> Option<ExportUpdate> {
        self.update
    }

    pub fn is_finished(&self) -> bool {
        self.is_finished
    }

    pub fn apply(&mut self, update: ExportUpdate) -> Vec<ExportEffect> {
        use ExportEffect::{Finish, HideBanner, ReportCompleted, ReportFailure, Reveal, ShowPassword};
        if self.is_finished {
            return Vec::new();
        }
        self.update = Some(update);
        match update {
            ExportUpdate::Progress | ExportUpdate::Encrypting => Vec::new(),
            ExportUpdate::Completed { has_failed_chats, encrypted } => {
                self.is_finished = true;
                let mut effects = Vec::new();
                if encrypted {
                    effects.push(ShowPassword);
                }
                if has_failed_chats {
                    effects.push(Finish { success: false });
                    return effects;
                }
                effects.extend([Finish { success: true }, HideBanner]);
                if !encrypted {
                    effects.extend([Reveal, ReportCompleted]);
                }
                effects
            }
            ExportUpdate::Failed => {
                self.is_finished = true;
                if self.is_account {
                    vec![Finish { success: false }]
                } else {
                    vec![ReportFailure, Finish { success: false }, HideBanner]
                }
            }
        }
    }

    pub fn cancel(&mut self) -> Vec<ExportEffect> {
        if !self.is_finished {
            self.is_finished = true;
            return vec![ExportEffect::Finish { success: false }, ExportEffect::HideBanner];
        }
        let has_ended = matches!(self.update, Some(ExportUpdate::Completed { .. } | ExportUpdate::Failed));
        if self.is_account && has_ended { vec![ExportEffect::HideBanner] } else { Vec::new() }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct MessageOrder {
    pub timestamp: i32,
    pub namespace: i32,
    pub id: i32,
    pub peer: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ExportStep {
    Skip,
    Export,
    Stop,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct EarlierPage {
    pub candidates: Vec<(MessageOrder, bool)>,
    pub has_more_earlier: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ExportSelection {
    pub from: Option<i32>,
    pub until: Option<i32>,
    pub lower_bound: Option<MessageOrder>,
    pub limit: Option<i64>,
}

impl ExportSelection {
    pub fn covers_whole_chat(&self) -> bool {
        self.from.is_none() && self.until.is_none() && self.limit.is_none()
    }

    pub fn is_filled(&self, exported: i64) -> bool {
        self.limit.is_some_and(|limit| exported >= limit)
    }

    pub fn step(&self, message: MessageOrder, is_exportable: bool, exported: i64) -> ExportStep {
        if self.is_filled(exported) || self.until.is_some_and(|until| message.timestamp >= until) {
            return ExportStep::Stop;
        }
        let is_early = self.from.is_some_and(|from| message.timestamp < from)
            || self.lower_bound.is_some_and(|lower| message < lower);
        if is_early || !is_exportable { ExportStep::Skip } else { ExportStep::Export }
    }

    pub fn newest(
        count: i64,
        from: Option<i32>,
        until: Option<i32>,
        mut load_earlier: impl FnMut(Option<MessageOrder>) -> Option<EarlierPage>,
    ) -> Option<Self> {
        let mut found = 0;
        let mut oldest = None;
        let mut edge: Option<MessageOrder> = None;
        while found < count {
            let mut fresh = load_earlier(edge)?;
            fresh.candidates.retain(|&(message, _)| edge.is_none_or(|edge| message < edge));
            fresh.candidates.sort_unstable_by_key(|&(message, _)| std::cmp::Reverse(message));
            let mut has_reached_from = false;
            for &(message, is_exportable) in &fresh.candidates {
                if until.is_some_and(|until| message.timestamp >= until) {
                    continue;
                }
                if from.is_some_and(|from| message.timestamp < from) {
                    has_reached_from = true;
                    break;
                }
                if !is_exportable {
                    continue;
                }
                found += 1;
                oldest = Some(message);
                if found == count {
                    break;
                }
            }
            let Some(&(lowest, _)) = fresh.candidates.last() else { break };
            if has_reached_from || !fresh.has_more_earlier {
                break;
            }
            edge = Some(lowest);
        }
        Some(Self { from, until, lower_bound: oldest, limit: Some(found) })
    }
}
