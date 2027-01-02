use telegram_canvas_editing::{
    Command, Content, Item, Session, Setup, StrokeEffect, Tool, ToolSettings, Touch, action, flag, wire,
};

const IMAGE: [f64; 2] = [1000.0, 1000.0];

fn open(touches: Vec<Touch>, items: Vec<Item>) -> Session {
    Session::new(Setup {
        view: [500.0, 500.0],
        image: IMAGE,
        settings: ToolSettings::default(),
        max_links: 3,
        max_reactions: 1,
        touches,
        items,
    })
}

fn old(number: u64) -> Touch {
    Touch { number, action: action::DRAW }
}

fn draw(session: &mut Session, number: u64, y: f64) -> Vec<u64> {
    let mut released = Vec::new();
    released.extend(session.step(Command::Down { point: [50.0, y], clicks: 1, number }).released);
    released.extend(session.step(Command::Drag { point: [150.0, y] }).released);
    released.extend(session.step(Command::Up).released);
    released
}

fn numbers(session: &Session) -> Vec<u64> {
    session.editing.touches.iter().map(|touch| touch.number).collect()
}

#[test]
fn a_new_stroke_instead_of_redo_releases_the_undone_one_once() {
    let mut s = open(vec![], vec![]);
    assert!(draw(&mut s, 1, 40.0).is_empty());
    assert!(draw(&mut s, 2, 60.0).is_empty());
    assert!(s.step(Command::Undo).released.is_empty());
    assert_eq!(draw(&mut s, 3, 80.0), [2]);
    assert_eq!(numbers(&s), [1, 3]);
    assert!(s.step(Command::Undo).released.is_empty());
    assert!(s.step(Command::Redo).released.is_empty());
    assert_eq!(s.step(Command::Close).released, [1, 3]);
}

#[test]
fn clear_keeps_the_strokes_until_no_step_needs_them() {
    let mut s = open(vec![old(7)], vec![]);
    assert!(s.step(Command::Clear).released.is_empty());
    assert!(s.step(Command::Undo).released.is_empty());
    assert_eq!(numbers(&s), [7]);
    assert!(s.step(Command::Redo).released.is_empty());
    let mut released = Vec::new();
    for number in 100..201 {
        released.extend(draw(&mut s, number, 40.0));
        released.extend(s.step(Command::Undo).released);
        released.extend(s.step(Command::Redo).released);
    }
    assert_eq!(released, [7]);
}

#[test]
fn a_step_after_close_does_nothing() {
    let mut s = open(vec![old(1)], vec![]);
    assert_eq!(s.step(Command::Close).released, [1]);
    let after = s.step(Command::Close);
    assert_eq!((after.flags, after.released.len()), (flag::CLOSED, 0));
    assert!(draw(&mut s, 2, 40.0).is_empty());
    assert!(s.step(Command::Clear).released.is_empty());
    assert_eq!(numbers(&s), [1]);
}

#[test]
fn an_arrow_without_a_head_is_released_at_once() {
    let mut s = open(vec![], vec![]);
    s.step(Command::Tool { tool: Some(Tool::Arrow) });
    s.step(Command::Down { point: [50.0, 50.0], clicks: 1, number: 4 });
    let up = s.step(Command::Up);
    assert_eq!((up.stroke, up.released), (Some(StrokeEffect::Drop), vec![4]));
    assert!(numbers(&s).is_empty());
}

#[test]
fn a_held_pointer_fills_under_a_new_number_and_releases_the_drawn_one() {
    let mut s = open(vec![], vec![]);
    s.step(Command::Down { point: [50.0, 50.0], clicks: 1, number: 1 });
    let held = s.step(Command::Hold { number: 2 });
    assert!(matches!(held.stroke, Some(StrokeEffect::Fill(fill)) if fill.action == action::FILL && fill.number == 2));
    assert_eq!(held.released, [1]);
    assert_eq!(numbers(&s), [2]);
}

#[test]
fn a_point_of_a_stroke_answers_with_the_point_alone() {
    let mut s = open(vec![], vec![]);
    s.step(Command::Down { point: [50.0, 50.0], clicks: 1, number: 1 });
    let mut output = vec![0; 8 * (wire::STEP_WORDS + 1)];
    let mut drag: Vec<u64> = vec![1];
    drag.extend(bits(&[150.0, 60.0]));
    assert!(wire::step(&mut s, &words(&drag), &mut output));
    let origin = s.viewport.frame().origin;
    let mut expected = vec![4, flag::POINT_ONLY];
    expected.extend(bits(&[150.0 - origin[0], 60.0 - origin[1]]));
    assert_eq!(output[..32], words(&expected));
}

fn words(values: &[u64]) -> Vec<u8> {
    values.iter().flat_map(|word| word.to_ne_bytes()).collect()
}

fn bits(values: &[f64]) -> impl Iterator<Item = u64> {
    values.iter().map(|value| value.to_bits())
}

#[test]
fn the_elements_of_an_old_draft_open_and_are_listed_as_they_were() {
    let mut input: Vec<u64> = bits(&[500.0, 500.0, 1000.0, 1000.0]).collect();
    input.push(0);
    for tool in Tool::ALL {
        let state = tool.default_state();
        input.push(1);
        input.extend(bits(&[state.color.red, state.color.green, state.color.blue, state.color.alpha, state.size]));
    }
    input.extend([3, 1, 1, 9, u64::from(action::BLUR), 1]);
    let start = input.len();
    input.extend([(-5_i64).cast_unsigned(), 11, 1]);
    input.extend(bits(&[10.0, 20.0, 2.0, 0.5]));
    input.push(1);
    input.extend(bits(&[1000.0, 1000.0, 0.0, 0.0, 250.0, 125.0]));
    input.push(0);
    let item = input[start..].to_vec();
    let session = wire::open(&words(&input)).expect("a session");
    assert!(session.needs_blur());
    assert!(!session.has_changes());
    assert!(matches!(session.editing.entities[0].content, Content::Sticker { base: [250.0, 125.0], .. }));
    let mut listed = vec![0; 400];
    assert!(wire::list(&session, &mut listed));
    let mut expected = vec![0, 1, 9, u64::from(action::BLUR), 1];
    expected.extend(item);
    expected[0] = expected.len() as u64;
    assert_eq!(listed[..expected.len() * 8], words(&expected));
}

#[test]
fn a_damaged_input_is_refused_and_a_small_buffer_changes_nothing() {
    assert!(wire::open(&[0; 9]).is_none());
    assert!(wire::open(&words(&[u64::MAX; 40])).is_none());
    assert!(wire::command(&words(&[1, 0])).is_none());
    assert!(wire::command(&words(&[35, 0, 0, u64::MAX])).is_none());
    let mut s = open(vec![old(1)], vec![]);
    assert!(!wire::step(&mut s, &words(&[17]), &mut [0; 64]));
    assert_eq!(numbers(&s), [1]);
    assert!(wire::step(&mut s, &words(&[17]), &mut vec![0; 8 * (wire::STEP_WORDS + 1)]));
    assert!(numbers(&s).is_empty());
}

#[test]
fn a_sticker_at_the_center_of_a_long_screenshot_stays_centered_on_the_saved_image() {
    for image in [[1080.0, 16000.0], [16000.0, 1080.0]] {
        let mut s = Session::new(Setup {
            view: [600.0, 600.0],
            image,
            settings: ToolSettings::default(),
            max_links: 3,
            max_reactions: 1,
            touches: vec![],
            items: vec![],
        });
        s.step(Command::AddSticker { id: 1, payload: 1, image: [512.0, 512.0], point: None });
        assert_eq!(s.editing.entities[0].position, image.map(|side| side / 2.0));
    }
}

#[test]
fn a_new_object_does_not_land_on_another_one() {
    let shape = |id| Command::AddShape {
        id,
        kind: 0,
        size: [250.0, 190.0],
        line_width: 0.15,
        tail: [0.0, 0.0],
        half: 0.0,
    };
    let sticker = |id: i64| Command::AddSticker { id, payload: id as u64, image: [512.0, 512.0], point: None };
    let places = |s: &Session| s.editing.entities.iter().map(|item| item.position).collect::<Vec<_>>();
    for add in [&shape as &dyn Fn(i64) -> Command, &sticker] {
        let mut s = open(vec![], vec![]);
        for id in 1..=7 {
            s.step(add(id));
        }
        assert_eq!(places(&s), [500.0, 600.0, 700.0, 800.0, 900.0, 1000.0, 400.0].map(|side| [side, side]));
        s.step(Command::Delete { id: 3 });
        s.step(add(8));
        assert_eq!(places(&s)[6], [700.0, 700.0]);
    }
    let mut s = open(vec![], vec![]);
    for id in 1..=4 {
        s.step(Command::AddText { id });
        s.step(Command::Typed { string: "a".to_owned(), measured: [80.0, 100.0] });
    }
    assert_eq!(places(&s), [500.0, 600.0, 700.0, 800.0].map(|height| [500.0, height]));
    let mut s = open(vec![], vec![]);
    s.step(Command::Pinch { magnification: 2.0, point: [250.0, 250.0], ended: true });
    for id in 1..=6 {
        s.step(sticker(id));
    }
    assert_eq!(places(&s)[..3], [500.0, 600.0, 400.0].map(|side| [side, side]));
    assert!(places(&s).as_flattened().iter().all(|side| (1000.0 / 3.0..=2000.0 / 3.0).contains(side)));
    let arrow = |id| Command::AddShape { id, kind: 4, size: [0.0, 0.0], line_width: 0.3, tail: [0.0, 0.0], half: 100.0 };
    let mut s = open(vec![], vec![]);
    s.step(arrow(1));
    s.step(Command::Down { point: [225.0, 250.0], clicks: 1, number: 1 });
    s.step(Command::Drag { point: [225.0, 150.0] });
    s.step(Command::Up);
    s.step(Command::Deselect);
    assert!(matches!(&s.editing.entities[0].content, Content::Vector(arrow) if arrow.start[1] < 400.0));
    s.step(arrow(2));
    assert_eq!(places(&s)[1], [500.0, 500.0]);
}

#[test]
fn a_copy_does_not_land_on_another_object_or_outside_the_photo() {
    let places = |s: &Session| s.editing.entities.iter().map(|item| item.position).collect::<Vec<_>>();
    let sticker = |point| Command::AddSticker { id: 1, payload: 1, image: [512.0, 512.0], point: Some(point) };
    let mut s = open(vec![], vec![]);
    s.step(sticker([250.0, 250.0]));
    for new in 2..=4 {
        s.step(Command::Duplicate { id: 1, new });
    }
    assert_eq!(places(&s), [500.0, 600.0, 700.0, 800.0].map(|side| [side, side]));
    for (point, copy) in [
        ([475.0, 475.0], [850.0, 850.0]),
        ([475.0, 250.0], [850.0, 400.0]),
        ([25.0, 475.0], [150.0, 850.0]),
        ([475.0, 25.0], [850.0, 150.0]),
    ] {
        let mut s = open(vec![], vec![]);
        s.step(sticker(point));
        s.step(Command::Duplicate { id: 1, new: 2 });
        assert_eq!(places(&s), [point.map(|side| side * 2.0), copy]);
    }
    let arrow = Command::AddShape { id: 1, kind: 4, size: [0.0, 0.0], line_width: 0.3, tail: [0.0, 0.0], half: 100.0 };
    let mut s = open(vec![], vec![]);
    s.step(arrow);
    s.step(Command::Duplicate { id: 1, new: 2 });
    s.step(Command::Duplicate { id: 1, new: 3 });
    let starts = s.editing.entities.iter().map(|item| match &item.content {
        Content::Vector(arrow) => arrow.start,
        _ => [0.0, 0.0],
    });
    assert_eq!(starts.collect::<Vec<_>>(), [[400.0, 500.0], [500.0, 600.0], [600.0, 700.0]]);
}

fn answered(session: &mut Session, code: u64, values: &[f64]) -> (u64, u64) {
    let input: Vec<u8> = [code].into_iter().chain(values.iter().map(|value| value.to_bits())).flat_map(u64::to_ne_bytes).collect();
    let mut output = vec![0; 8 * (wire::STEP_WORDS + 4)];
    assert!(wire::step(session, &input, &mut output));
    let word = |index: usize| u64::from_ne_bytes(output[index * 8..][..8].try_into().unwrap());
    (word(0), word(1))
}

#[test]
fn undo_during_a_sticker_drag_retires_the_old_pointer() {
    let mut s = open(vec![], vec![]);
    s.step(Command::AddSticker { id: 1, payload: 1, image: [512.0, 512.0], point: None });
    let down = words(&[0, 250_f64.to_bits(), 250_f64.to_bits(), 1, 2]);
    let mut output = vec![0; 8 * (wire::STEP_WORDS + 4)];
    assert!(wire::step(&mut s, &down, &mut output));
    answered(&mut s, 1, &[350.0, 250.0]);
    let moved = s.editing.entities[0].position;
    assert_ne!(moved, [500.0, 500.0]);
    answered(&mut s, 15, &[]);
    assert_eq!(s.editing.entities[0].position, [500.0, 500.0]);
    for x in [360.0, 370.0] {
        answered(&mut s, 1, &[x, 250.0]);
        assert_eq!(s.editing.entities[0].position, [500.0, 500.0]);
    }
    answered(&mut s, 2, &[]);
    answered(&mut s, 16, &[]);
    assert_eq!(s.editing.entities[0].position, moved);
    answered(&mut s, 15, &[]);
    assert!(wire::step(&mut s, &down, &mut output));
    answered(&mut s, 1, &[350.0, 250.0]);
    answered(&mut s, 2, &[]);
    assert_eq!(s.editing.entities[0].position, moved);
    assert!(!s.editing.can_redo());
}

#[test]
fn undo_during_a_pinch_retires_the_old_gesture() {
    let mut s = open(vec![], vec![]);
    s.step(Command::AddSticker { id: 1, payload: 1, image: [512.0, 512.0], point: None });
    let before = s.editing.entities[0].scale;
    s.step(Command::Pinch { magnification: 0.5, point: [250.0, 250.0], ended: false });
    let pinched = s.editing.entities[0].scale;
    assert_ne!(pinched, before);
    s.step(Command::Undo);
    assert_eq!(s.editing.entities[0].scale, before);
    assert!(s.editing.can_redo());
    s.step(Command::Pinch { magnification: 0.25, point: [250.0, 250.0], ended: true });
    let again = s.editing.entities[0].scale;
    assert_ne!(again, before);
    assert!(!s.editing.can_redo());
    s.step(Command::Undo);
    assert_eq!(s.editing.entities[0].scale, before);
    s.step(Command::Redo);
    assert_eq!(s.editing.entities[0].scale, again);
}

#[test]
fn undo_during_a_size_scrub_retires_the_old_gesture() {
    let mut s = open(vec![], vec![]);
    s.step(Command::AddShape { id: 1, kind: 0, size: [200.0, 200.0], line_width: 0.3, tail: [0.0, 0.0], half: 0.0 });
    let width = |s: &Session| match &s.editing.entities[0].content {
        Content::Shape(shape) => shape.line_width,
        _ => unreachable!(),
    };
    s.step(Command::Size { value: 0.5, last: false });
    assert_eq!(width(&s), 0.5);
    s.step(Command::Undo);
    assert_eq!(width(&s), 0.3);
    s.step(Command::Size { value: 0.7, last: true });
    assert_eq!(width(&s), 0.7);
    assert!(!s.editing.can_redo());
    s.step(Command::Undo);
    assert_eq!(width(&s), 0.3);
    s.step(Command::Redo);
    assert_eq!(width(&s), 0.7);
}

#[test]
fn a_copy_made_while_typing_ends_the_typing_first() {
    let mut s = open(vec![], vec![]);
    s.step(Command::AddText { id: 1 });
    s.step(Command::Typed { string: "hi".to_owned(), measured: [80.0, 100.0] });
    s.step(Command::Duplicate { id: 1, new: 2 });
    assert_eq!(s.editing.editing_id(), None);
    assert_eq!(s.editing.selected_id, Some(2));
    assert_eq!(s.editing.entities.len(), 2);
    assert!(s.selection().is_some());
    s.step(Command::Undo);
    assert_eq!(s.editing.entities.len(), 1);
    s.step(Command::Undo);
    assert_eq!(s.editing.entities.len(), 0);
    let mut s = open(vec![], vec![]);
    s.step(Command::AddText { id: 1 });
    s.step(Command::Duplicate { id: 1, new: 2 });
    assert_eq!(s.editing.editing_id(), None);
    assert_eq!(s.editing.entities.len(), 0);
}

#[test]
fn a_step_that_changes_nothing_answers_with_the_flag_alone() {
    let mut s = open(vec![], vec![]);
    let (words, flags) = answered(&mut s, 8, &[500.0, 500.0]);
    assert!(words > 2 && flags & flag::UNCHANGED == 0);
    assert_eq!(answered(&mut s, 8, &[500.0, 500.0]), (2, flag::UNCHANGED));
    assert_eq!(answered(&mut s, 1, &[10.0, 10.0]), (2, flag::UNCHANGED));
    assert_eq!(answered(&mut s, 2, &[]), (2, flag::UNCHANGED));
    let (words, flags) = answered(&mut s, 8, &[600.0, 500.0]);
    assert!(words > 2 && flags & flag::UNCHANGED == 0);
    assert_eq!(answered(&mut s, 8, &[600.0, 500.0]), (2, flag::UNCHANGED));
}
