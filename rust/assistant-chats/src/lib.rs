#![forbid(unsafe_code)]

mod answer;

pub use answer::{Answer, CardState, HistoryEdit, Record, Speaker};

use std::cmp::Reverse;
use std::collections::HashSet;
use std::hash::Hash;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Place {
    Window,
    Panel,
    Editor(i32),
}

/// The places that show one chat. `editor` is the editor of that same chat.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Places {
    pub window: bool,
    pub panel: bool,
    pub editor: bool,
}

impl Places {
    pub fn of(viewers: i64, is_in_editor: bool, is_in_panel: bool, belongs_to_panel: bool) -> Self {
        let is_leaving_panel = belongs_to_panel && !is_in_panel;
        let counted = i64::from(is_in_editor) + i64::from(is_in_panel) + i64::from(is_leaving_panel);
        Self { window: viewers > counted, panel: is_in_panel, editor: is_in_editor }
    }

    fn is_shown(self, chat: i32, besides: Option<Place>) -> bool {
        (self.window && besides != Some(Place::Window))
            || (self.panel && besides != Some(Place::Panel))
            || (self.editor && besides != Some(Place::Editor(chat)))
    }
}

/// `Project` is equal for two chats when their project names are equal in Swift.
#[derive(Clone, Copy, Debug)]
pub struct Chat<Project> {
    pub id: i32,
    pub project: Option<Project>,
    pub created: i32,
    pub updated: i32,
    pub unread: i64,
    pub is_main: bool,
    pub is_disposable: bool,
    pub is_temporary: bool,
    pub is_blank: bool,
    pub is_empty: bool,
    pub places: Places,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Edit<Project> {
    Remove(i32),
    StartOver(i32),
    Create(Option<Project>),
}

#[derive(Clone, Copy, Debug)]
pub struct ChatList<'a, Project> {
    chats: &'a [Chat<Project>],
    current: i32,
}

impl<'a, Project: Clone + Eq + Hash> ChatList<'a, Project> {
    pub fn new(chats: &'a [Chat<Project>], current: i32) -> Self {
        Self { chats, current }
    }

    fn unused(&self, include: impl Fn(&Chat<Project>) -> bool) -> Vec<&'a Chat<Project>> {
        let is_unused = |chat: &&Chat<Project>| chat.is_disposable && chat.unread == 0 && chat.is_blank && include(chat);
        let mut unused: Vec<_> = self.chats.iter().filter(is_unused).collect();
        unused.sort_by_key(|chat| Reverse(chat.updated));
        unused
    }

    pub fn fresh(&self, project: Option<Project>, place: Option<Place>, shared: bool) -> Vec<Edit<Project>> {
        let empty = self.unused(|_| true);
        let is_free = |chat: &Chat<Project>| !chat.places.is_shown(chat.id, place);
        let can_be_shared = |chat: &Chat<Project>| chat.is_empty && !chat.places.editor;
        let reused = empty
            .iter()
            .find(|chat| chat.project == project && (is_free(chat) || shared && can_be_shared(chat)))
            .map(|chat| chat.id);
        let left = empty.iter().filter(|chat| Some(chat.id) != reused && is_free(chat));
        let mut edits: Vec<_> = left.map(|chat| Edit::Remove(chat.id)).collect();
        edits.push(match reused {
            Some(id) => Edit::StartOver(id),
            None => Edit::Create(project),
        });
        edits
    }

    pub fn spare(&self) -> Vec<Edit<Project>> {
        let mut empty = self.unused(|chat| chat.id != self.current && !chat.places.is_shown(chat.id, None));
        if empty.is_empty() {
            return Vec::new();
        }
        let is_open = |chat: &&Chat<Project>| chat.id == self.current && chat.is_disposable && chat.is_empty;
        let mut kept: HashSet<Option<&Project>> = HashSet::new();
        kept.extend(self.chats.iter().find(is_open).map(|chat| chat.project.as_ref()));
        empty.retain(|chat| !kept.insert(chat.project.as_ref()));
        empty.iter().map(|chat| Edit::Remove(chat.id)).collect()
    }

    pub fn left_temporary(&self, place: Option<Place>, replaces_current: bool) -> Vec<Edit<Project>> {
        let is_left = |chat: &&Chat<Project>| {
            chat.is_temporary && (replaces_current || chat.id != self.current) && !chat.places.is_shown(chat.id, place)
        };
        self.chats.iter().filter(is_left).map(|chat| Edit::Remove(chat.id)).collect()
    }

    /// The places that have no chat after chat `id`, shown in `places`, is removed.
    pub fn emptied(&self, id: i32, places: Places) -> Places {
        Places { window: places.window || (id == self.current && !places.panel), ..places }
    }

    /// The chat that has this number and this time of creation.
    pub fn same(&self, id: i32, created: i32) -> Option<&'a Chat<Project>> {
        self.chats.iter().find(|chat| chat.id == id && chat.created == created)
    }

    /// The chat that gets what was sent for a key: `has_key` tells whose key it is.
    pub fn receiver(
        &self,
        has_key: impl Fn(&Chat<Project>) -> bool,
        is_temporary_key: bool,
        is_progress: bool,
    ) -> Option<i32> {
        if let Some(chat) = self.chats.iter().find(|chat| has_key(chat)) {
            return Some(chat.id);
        }
        if is_progress && is_temporary_key {
            return None;
        }
        self.chats.iter().find(|chat| chat.is_main).map(|chat| chat.id)
    }
}
