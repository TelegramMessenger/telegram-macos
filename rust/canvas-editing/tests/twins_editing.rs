use telegram_canvas_editing::{Color, Editing, Element, HistoryDirection, SettingTarget, Tool, ToolSettings};
use HistoryDirection::{Redo, Undo};
use SettingTarget::Element as OfElement;

#[derive(Clone, Debug, PartialEq)]
struct Item {
    id: i64,
    text: Option<String>,
    color: Option<Color>,
    size: Option<f64>,
}

impl Element for Item {
    fn id(&self) -> i64 {
        self.id
    }
    fn typed_text(&self) -> Option<&str> {
        self.text.as_deref()
    }
    fn color(&self) -> Option<Color> {
        self.color
    }
    fn size_value(&self) -> Option<f64> {
        self.size
    }
    fn set_color(&mut self, color: Color) {
        self.color = Some(color);
    }
    fn set_size_value(&mut self, size: f64) {
        self.size = Some(size);
    }
}

type Canvas = Editing<&'static str, Item>;

const RED: Color = Color::rgb(0xff0000);
const BLUE: Color = Color::rgb(0x0000ff);

fn canvas() -> Canvas {
    Editing::new(ToolSettings::default(), Vec::new(), Vec::new())
}

fn item(id: i64) -> Item {
    Item { id, text: None, color: Some(Color::WHITE), size: Some(0.5) }
}

fn plain(id: i64) -> Item {
    Item { id, text: None, color: None, size: None }
}

fn typed(id: i64, text: &str) -> Item {
    Item { text: Some(text.to_owned()), ..item(id) }
}

fn stroke(c: &mut Canvas, name: &'static str) {
    c.update(true, |s| std::sync::Arc::make_mut(&mut s.touches).push(name));
}

fn type_text(c: &mut Canvas, text: &str) {
    let id = c.editing_id().expect("a text");
    c.update(false, |s| s.update_entity(id, |e| e.text = Some(text.to_owned())));
}

fn write(c: &mut Canvas, id: i64, text: &str, commit: bool) {
    c.start_text(typed(id, ""));
    type_text(c, text);
    assert!(c.finish_text(commit));
}

fn texts(c: &Canvas) -> Vec<Option<String>> {
    c.entities.iter().map(|e| e.text.clone()).collect()
}

fn ids(c: &Canvas) -> Vec<i64> {
    c.entities.iter().map(|e| e.id).collect()
}

#[test]
fn undo_and_redo_walk_the_steps_and_a_new_step_drops_the_redone_ones() {
    let mut c = canvas();
    assert!(!c.restore(Undo));
    ["a", "b", "c"].into_iter().for_each(|n| stroke(&mut c, n));
    assert!(c.restore(Undo) && c.restore(Undo));
    assert_eq!(*c.touches, ["a"]);
    assert!(c.restore(Redo));
    assert_eq!(*c.touches, ["a", "b"]);
    assert_eq!([c.undo_steps().count(), c.redo_steps().len()], [2, 1]);
    stroke(&mut c, "d");
    assert!(!c.can_redo() && !c.restore(Redo));
    assert_eq!(*c.touches, ["a", "b", "d"]);
}

#[test]
fn only_the_last_hundred_steps_are_kept() {
    let mut c = canvas();
    (1..=103).for_each(|_| stroke(&mut c, "s"));
    assert_eq!(c.undo_steps().count(), 100);
    (0..100).for_each(|_| assert!(c.restore(Undo)));
    assert!(!c.restore(Undo));
    assert_eq!(c.touches.len(), 3);
    (0..100).for_each(|_| assert!(c.restore(Redo)));
    assert!(!c.restore(Redo));
    assert_eq!((c.touches.len(), c.undo_steps().count()), (103, 100));
}

#[test]
fn undo_keeps_the_selection_while_its_element_exists() {
    let mut c = canvas();
    c.add(item(1));
    c.add(item(2));
    assert_eq!(c.selected_id, Some(2));
    c.update(false, |s| s.selected_id = Some(1));
    assert!(c.restore(Undo));
    assert_eq!(c.selected_id, Some(1));
    assert!(c.restore(Undo));
    assert_eq!(c.selected_id, None);
    assert!(c.restore(Redo));
    assert_eq!(c.selected_id, None);
    c.update(false, |s| s.selected_id = Some(9));
    assert_eq!(c.selected_id, None);
}

#[test]
fn dragging_a_slider_is_one_step_for_the_element() {
    let mut c = canvas();
    c.add(item(1));
    for (size, last) in [(0.6, false), (0.7, false), (1.8, true)] {
        assert_eq!(c.set_size(size, last), OfElement);
    }
    assert_eq!((c.current_size(), c.undo_steps().count()), (Some(1.0), 2));
    assert_eq!(c.set_size(-1.0, true), OfElement);
    assert_eq!((c.current_size(), c.undo_steps().count()), (Some(0.0), 3));
    assert_eq!(c.tool_state(), Tool::Pen.default_state());
    assert!(c.restore(Undo) && c.restore(Undo));
    assert_eq!(c.current_size(), Some(0.5));
}

#[test]
fn an_opened_color_picker_starts_a_new_step() {
    let mut c = canvas();
    c.add(item(1));
    assert_eq!(c.set_color(RED, false), OfElement);
    assert_eq!(c.set_color(BLUE, false), OfElement);
    assert_eq!(c.undo_steps().count(), 2);
    c.end_continuous_change();
    assert_eq!(c.set_color(RED, false), OfElement);
    assert_eq!(c.undo_steps().count(), 3);
    assert!(c.restore(Undo));
    assert_eq!(c.current_color(), BLUE);
}

#[test]
fn without_a_selection_color_and_size_belong_to_the_chosen_tool() {
    let mut c = canvas();
    c.start_drawing(Some(Tool::Marker));
    assert_eq!(c.set_color(RED, false), SettingTarget::Tool);
    assert_eq!(c.set_size(1.5, true), SettingTarget::Tool);
    assert_eq!(c.settings().state(Tool::Marker).color, RED);
    assert_eq!(c.settings().state(Tool::Marker).size, 1.0);
    assert_eq!(c.settings().state(Tool::Pen), Tool::Pen.default_state());
    c.start_drawing(None);
    assert_eq!(c.tool(), Tool::Marker);
    assert!(!c.can_undo());
}

#[test]
fn a_color_for_a_tool_without_one_switches_to_the_pen() {
    let mut c = canvas();
    c.start_drawing(Some(Tool::Eraser));
    assert_eq!(c.current_color(), Tool::Pen.default_state().color);
    assert_eq!(c.set_size(0.3, true), SettingTarget::Tool);
    assert_eq!(c.tool(), Tool::Eraser);
    assert_eq!(c.set_color(BLUE, true), SettingTarget::Tool);
    assert_eq!((c.tool(), c.current_color()), (Tool::Pen, BLUE));
    assert_eq!(c.settings().state(Tool::Eraser).color, Color::WHITE);
    assert_eq!(c.settings().state(Tool::Eraser).size, 0.3);
}

#[test]
fn an_element_without_a_color_passes_it_to_the_tool_and_loses_the_selection() {
    let mut c = canvas();
    c.add(plain(1));
    assert_eq!(c.current_size(), None);
    assert_eq!(c.set_color(RED, true), SettingTarget::Tool);
    assert_eq!((c.selected_id, c.drawing_color(), c.undo_steps().count()), (None, RED, 1));
}

#[test]
fn starting_to_draw_drops_the_selection() {
    let mut c = canvas();
    c.add(item(1));
    c.start_drawing(Some(Tool::Neon));
    assert_eq!((c.tool(), c.selected_id), (Tool::Neon, None));
}

#[test]
fn deleting_and_clearing_are_steps_and_drop_the_selection() {
    let mut c = canvas();
    assert!(!c.clear() && !c.delete_selected());
    stroke(&mut c, "a");
    c.add(item(1));
    c.add(item(2));
    c.delete(1);
    assert_eq!(c.selected_id, Some(2));
    assert!(c.delete_selected());
    assert_eq!(c.selected_id, None);
    assert!(c.restore(Undo));
    assert_eq!(ids(&c), [2]);
    c.update(false, |s| s.selected_id = Some(2));
    assert!(c.clear());
    assert_eq!(c.selected_id, None);
    assert!(c.touches.is_empty() && c.entities.is_empty());
    assert!(c.restore(Undo));
    assert_eq!((c.touches.to_vec(), c.entities.to_vec()), (vec!["a"], vec![item(2)]));
}

#[test]
fn strokes_or_elements_alone_can_be_cleared() {
    let mut c = canvas();
    stroke(&mut c, "a");
    assert!(c.clear() && !c.can_clear());
    c.add(item(1));
    assert!(c.clear() && !c.can_clear());
}

#[test]
fn moving_to_the_front_is_a_step() {
    let mut c = canvas();
    (1..=3).for_each(|id| c.add(item(id)));
    c.move_to_front(1);
    assert_eq!(ids(&c), [2, 3, 1]);
    assert!(c.restore(Undo));
    assert_eq!(ids(&c), [1, 2, 3]);
}

#[test]
fn changing_the_selected_element_is_a_step() {
    let mut c = canvas();
    assert!(!c.change_selected(|e| e.color = None));
    assert!(!c.change_selected_text(|e| e.color = None));
    c.add(item(1));
    assert!(!c.change_selected_text(|e| e.color = None));
    assert!(c.change_selected(|e| e.color = Some(RED)));
    assert_eq!((c.current_color(), c.undo_steps().count()), (RED, 2));
}

#[test]
fn a_new_text_is_one_step_with_its_style() {
    let mut c = canvas();
    c.start_text(typed(1, ""));
    type_text(&mut c, "Hel");
    assert!(c.change_selected_text(|e| e.size = Some(0.9)));
    assert_eq!(c.set_color(RED, true), OfElement);
    type_text(&mut c, "Hello");
    assert_eq!(c.selected_id, Some(1));
    assert!(!c.delete_selected());
    c.start_drawing(None);
    assert_eq!(c.current_color(), RED);
    assert!(!c.can_undo() && !c.restore(Undo));
    assert!(c.finish_text(true));
    assert_eq!((c.editing_id(), c.selected_id), (None, Some(1)));
    let steps: Vec<_> = c.undo_steps().collect();
    assert!(steps.len() == 1 && steps[0].touches.is_empty() && steps[0].entities.is_empty());
    assert!(c.change_selected_text(|e| e.size = Some(0.1)));
    assert_eq!(c.undo_steps().count(), 2);
}

#[test]
fn an_unchanged_cancelled_or_empty_text_keeps_the_redone_steps() {
    let mut c = canvas();
    write(&mut c, 1, "First", true);
    stroke(&mut c, "a");
    assert!(c.restore(Undo));
    write(&mut c, 2, "Draft", false);
    write(&mut c, 3, "", true);
    assert!(c.edit_text(1) && !c.edit_text(1));
    assert!(c.finish_text(true) && !c.finish_text(true));
    assert_eq!(texts(&c), [Some("First".to_owned())]);
    assert_eq!(c.undo_steps().count(), 1);
    assert!(c.restore(Redo));
    assert_eq!(*c.touches, ["a"]);
}

#[test]
fn cancelling_an_edited_text_restores_only_that_text() {
    let mut c = canvas();
    write(&mut c, 1, "First", true);
    c.add(item(2));
    assert!(!c.edit_text(2));
    assert!(c.edit_text(1));
    assert_eq!(c.selected_id, Some(1));
    assert!(!c.restore(Undo));
    type_text(&mut c, "Draft");
    c.delete(2);
    let last: Vec<_> = c.undo_steps().last().unwrap().entities.iter().map(|e| e.text.clone()).collect();
    assert_eq!(last, [Some("First".to_owned()), None]);
    assert!(c.finish_text(false));
    assert_eq!(texts(&c), [Some("First".to_owned())]);
    assert_eq!(c.selected_id, Some(1));
    assert!(c.restore(Undo));
    assert_eq!(texts(&c), [Some("First".to_owned()), None]);
}

#[test]
fn emptying_a_text_deletes_it_as_one_step() {
    let mut c = canvas();
    write(&mut c, 1, "First", true);
    assert!(c.edit_text(1));
    type_text(&mut c, "");
    assert!(c.finish_text(true));
    assert!(c.entities.is_empty());
    assert_eq!(c.selected_id, None);
    assert!(c.restore(Undo));
    assert_eq!(texts(&c), [Some("First".to_owned())]);
    write(&mut c, 2, "Second", true);
    let last: Vec<_> = c.undo_steps().last().unwrap().entities.iter().map(|e| e.text.clone()).collect();
    assert_eq!(last, [Some("First".to_owned())]);
}

#[test]
fn moving_an_element_to_the_front_keeps_the_selection() {
    let mut c = canvas();
    (1..=3).for_each(|id| c.add(item(id)));
    c.move_to_front(1);
    assert_eq!(c.selected_id, Some(3));
}

#[test]
fn a_step_while_a_text_is_typed_drops_the_redone_steps() {
    let mut c = canvas();
    c.add(item(2));
    stroke(&mut c, "a");
    assert!(c.restore(Undo));
    c.start_text(typed(1, ""));
    c.delete(2);
    assert!(!c.can_redo());
}

#[test]
fn a_size_for_a_selected_element_without_one_leaves_the_tool_alone() {
    let mut c = canvas();
    c.add(plain(1));
    assert_eq!(c.set_size(0.9, true), OfElement);
    assert_eq!(c.tool_state(), Tool::Pen.default_state());
}
