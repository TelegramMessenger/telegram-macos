use crate::{Color, Tool, ToolSettings, ToolState};
use std::collections::VecDeque;
use std::sync::Arc;

const MOST_STEPS: usize = 100;

pub trait Element: Clone + PartialEq {
    fn id(&self) -> i64;
    fn typed_text(&self) -> Option<&str>;
    fn color(&self) -> Option<Color>;
    fn size_value(&self) -> Option<f64>;
    fn set_color(&mut self, color: Color);
    fn set_size_value(&mut self, size: f64);
}

/// The strokes and objects of one step. The lists are shared until one of them changes.
#[derive(Clone, Debug, PartialEq)]
pub struct Snapshot<S, E> {
    pub touches: Arc<Vec<S>>,
    pub entities: Arc<Vec<E>>,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum HistoryDirection {
    Undo,
    Redo,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum SettingTarget {
    Element,
    Tool,
}

#[derive(Clone, Debug)]
pub struct Editing<S, E> {
    settings: ToolSettings,
    pub touches: Arc<Vec<S>>,
    pub entities: Arc<Vec<E>>,
    pub selected_id: Option<i64>,
    editing_id: Option<i64>,
    undo: VecDeque<Snapshot<S, E>>,
    redo: Vec<Snapshot<S, E>>,
    original_text: Option<E>,
    is_continuous: bool,
    dropped: bool,
}

fn find<E: Element>(entities: &[E], id: i64) -> Option<&E> {
    entities.iter().find(|entity| entity.id() == id)
}

fn change_in<E: Element>(entities: &mut Arc<Vec<E>>, id: i64, change: impl FnOnce(&mut E)) {
    if let Some(index) = entities.iter().position(|entity| entity.id() == id) {
        change(&mut Arc::make_mut(entities)[index]);
    }
}

fn append<E: Element>(entities: &mut Arc<Vec<E>>, entity: E) {
    if Arc::strong_count(entities) == 1 {
        Arc::make_mut(entities).push(entity);
    } else {
        let mut next = Vec::with_capacity(entities.len() + 1);
        next.extend_from_slice(entities);
        next.push(entity);
        *entities = Arc::new(next);
    }
}

fn remove<E: Element>(entities: &mut Arc<Vec<E>>, id: i64) {
    if entities.iter().any(|entity| entity.id() == id) {
        Arc::make_mut(entities).retain(|entity| entity.id() != id);
    }
}

impl<S: Clone, E: Element> Editing<S, E> {
    pub fn new(settings: ToolSettings, touches: Vec<S>, entities: Vec<E>) -> Self {
        Self {
            settings,
            touches: Arc::new(touches),
            entities: Arc::new(entities),
            selected_id: None,
            editing_id: None,
            undo: VecDeque::new(),
            redo: Vec::new(),
            original_text: None,
            is_continuous: false,
            dropped: false,
        }
    }

    pub fn take_dropped(&mut self) -> bool {
        std::mem::take(&mut self.dropped)
    }

    pub fn original_text(&self) -> Option<&E> {
        self.original_text.as_ref()
    }

    pub fn settings(&self) -> &ToolSettings {
        &self.settings
    }

    pub fn editing_id(&self) -> Option<i64> {
        self.editing_id
    }

    /// Oldest step first.
    pub fn undo_steps(&self) -> impl Iterator<Item = &Snapshot<S, E>> {
        self.undo.iter()
    }

    pub fn redo_steps(&self) -> &[Snapshot<S, E>] {
        &self.redo
    }

    pub fn tool(&self) -> Tool {
        self.settings.tool
    }

    pub fn tool_state(&self) -> ToolState {
        self.settings.state(self.tool())
    }

    pub fn drawing_color(&self) -> Color {
        let tool = if self.tool().has_color() { self.tool() } else { Tool::Pen };
        self.settings.state(tool).color
    }

    pub fn current_color(&self) -> Color {
        self.selected().and_then(Element::color).unwrap_or_else(|| self.drawing_color())
    }

    pub fn current_size(&self) -> Option<f64> {
        match self.selected() {
            None => Some(self.tool_state().size),
            Some(entity) => entity.size_value(),
        }
    }

    pub fn can_undo(&self) -> bool {
        !self.undo.is_empty()
    }

    pub fn can_redo(&self) -> bool {
        !self.redo.is_empty()
    }

    pub fn can_clear(&self) -> bool {
        !self.touches.is_empty() || !self.entities.is_empty()
    }

    pub fn snapshot(&self) -> Snapshot<S, E> {
        Snapshot { touches: self.touches.clone(), entities: self.entities.clone() }
    }

    pub fn entity(&self, id: i64) -> Option<&E> {
        find(&self.entities, id)
    }

    /// The object whose text is typed, or else the selected one.
    pub fn selected(&self) -> Option<&E> {
        self.editing_id.or(self.selected_id).and_then(|id| self.entity(id))
    }

    pub fn update_entity(&mut self, id: i64, change: impl FnOnce(&mut E)) {
        change_in(&mut self.entities, id, change);
    }

    fn snapshot_without_typing(&self) -> Snapshot<S, E> {
        let mut snapshot = self.snapshot();
        if let Some(id) = self.editing_id {
            match &self.original_text {
                Some(original) => change_in(&mut snapshot.entities, id, |entity| *entity = original.clone()),
                None => remove(&mut snapshot.entities, id),
            }
        }
        snapshot
    }

    pub fn begin_step(&mut self) {
        let step = self.snapshot_without_typing();
        self.undo.push_back(step);
        while self.undo.len() > MOST_STEPS {
            self.undo.pop_front();
            self.dropped = true;
        }
        self.dropped |= !self.redo.is_empty();
        self.redo.clear();
    }

    pub fn update(&mut self, undoable: bool, change: impl FnOnce(&mut Self)) {
        if undoable {
            self.begin_step();
        }
        change(self);
        if let Some(id) = self.selected_id
            && self.entity(id).is_none()
        {
            self.selected_id = None;
        }
    }

    pub fn restore(&mut self, direction: HistoryDirection) -> bool {
        if self.editing_id.is_some() {
            return false;
        }
        let restored = match direction {
            HistoryDirection::Undo => self.undo.pop_back(),
            HistoryDirection::Redo => self.redo.pop(),
        };
        let Some(restored) = restored else { return false };
        self.is_continuous = false;
        match direction {
            HistoryDirection::Undo => self.redo.push(self.snapshot()),
            HistoryDirection::Redo => self.undo.push_back(self.snapshot()),
        }
        self.update(false, |state| {
            state.touches = restored.touches;
            state.entities = restored.entities;
        });
        true
    }

    fn update_continuously(&mut self, id: i64, is_final: bool, change: impl FnOnce(&mut E)) {
        let undoable = !self.is_continuous && self.editing_id.is_none();
        self.update(undoable, |state| state.update_entity(id, change));
        self.is_continuous = !is_final;
    }

    pub fn end_continuous_change(&mut self) {
        self.is_continuous = false;
    }

    pub fn start_drawing(&mut self, tool: Option<Tool>) {
        self.update(false, |state| {
            if let Some(tool) = tool {
                state.settings.tool = tool;
            }
            state.selected_id = None;
        });
    }

    pub fn set_size(&mut self, size: f64, is_final: bool) -> SettingTarget {
        // Swift's `max(0, min(1, size))`, which gives 1 for NaN.
        let least = if size < 1.0 { size } else { 1.0 };
        let size = if least >= 0.0 { least } else { 0.0 };
        if let Some(id) = self.selected().map(Element::id) {
            self.update_continuously(id, is_final, |entity| entity.set_size_value(size));
            return SettingTarget::Element;
        }
        let tool = self.tool();
        self.settings.state_mut(tool).size = size;
        SettingTarget::Tool
    }

    pub fn set_color(&mut self, color: Color, is_final: bool) -> SettingTarget {
        if let Some(id) = self.selected().filter(|entity| entity.color().is_some()).map(Element::id) {
            self.update_continuously(id, is_final, |entity| entity.set_color(color));
            return SettingTarget::Element;
        }
        let tool = if self.tool().has_color() { self.tool() } else { Tool::Pen };
        self.start_drawing(Some(tool));
        self.settings.state_mut(tool).color = color;
        SettingTarget::Tool
    }

    pub fn add(&mut self, entity: E) {
        self.update(true, |state| {
            state.selected_id = Some(entity.id());
            append(&mut state.entities, entity);
        });
    }

    pub fn delete(&mut self, id: i64) {
        self.update(true, |state| remove(&mut state.entities, id));
    }

    pub fn delete_selected(&mut self) -> bool {
        match self.selected_id {
            Some(id) if self.editing_id.is_none() => {
                self.delete(id);
                true
            }
            _ => false,
        }
    }

    pub fn clear(&mut self) -> bool {
        if !self.can_clear() {
            return false;
        }
        self.update(true, |state| {
            state.touches = Arc::default();
            state.entities = Arc::default();
        });
        true
    }

    pub fn move_to_front(&mut self, id: i64) {
        self.update(true, |state| {
            if let Some(index) = state.entities.iter().position(|entity| entity.id() == id) {
                Arc::make_mut(&mut state.entities)[index..].rotate_left(1);
            }
        });
    }

    pub fn change_selected(&mut self, change: impl FnOnce(&mut E)) -> bool {
        let Some(id) = self.selected().map(Element::id) else { return false };
        self.update(true, |state| state.update_entity(id, change));
        true
    }

    pub fn change_selected_text(&mut self, change: impl FnOnce(&mut E)) -> bool {
        let Some(id) = self.selected().filter(|entity| entity.typed_text().is_some()).map(Element::id) else {
            return false;
        };
        let undoable = self.editing_id.is_none();
        self.update(undoable, |state| state.update_entity(id, change));
        true
    }

    pub fn start_text(&mut self, entity: E) {
        self.selected_id = Some(entity.id());
        self.editing_id = Some(entity.id());
        append(&mut self.entities, entity);
    }

    pub fn edit_text(&mut self, id: i64) -> bool {
        if self.editing_id.is_some() {
            return false;
        }
        let Some(entity) = self.entity(id).filter(|entity| entity.typed_text().is_some()) else { return false };
        self.original_text = Some(entity.clone());
        self.selected_id = Some(id);
        self.editing_id = Some(id);
        true
    }

    pub fn finish_text(&mut self, commit: bool) -> bool {
        let Some(id) = self.editing_id else { return false };
        match self.entity(id).filter(|_| commit) {
            Some(entity) => {
                let is_empty = entity.typed_text().is_some_and(str::is_empty);
                let typed = (!is_empty).then_some(entity);
                if typed != self.original_text.as_ref() {
                    self.begin_step();
                }
                if is_empty {
                    self.dropped = true;
                    remove(&mut self.entities, id);
                }
            }
            None => {
                self.dropped = true;
                self.entities = self.snapshot_without_typing().entities;
            }
        }
        self.original_text = None;
        self.editing_id = None;
        self.selected_id = self.entity(id).map(Element::id);
        true
    }
}
