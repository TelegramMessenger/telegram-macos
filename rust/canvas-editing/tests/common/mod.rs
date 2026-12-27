//! One line of words is one case; compare.py's Swift program reads the same lines and prints the same answers.
use std::str::SplitWhitespace;
use telegram_canvas_editing::{Color, Editing, Element, HistoryDirection, SettingTarget, Tool, ToolSettings};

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

fn word<'a>(words: &mut SplitWhitespace<'a>) -> &'a str {
    words.next().expect("a word")
}

fn int(words: &mut SplitWhitespace) -> i64 {
    word(words).parse().expect("a number")
}

fn float(words: &mut SplitWhitespace) -> f64 {
    f64::from_bits(u64::from_str_radix(word(words), 16).expect("bits"))
}

fn bits(value: f64) -> String {
    if value.is_nan() { "nan".to_owned() } else { format!("{:x}", value.to_bits()) }
}

fn color(words: &mut SplitWhitespace) -> Color {
    Color { red: float(words), green: float(words), blue: float(words), alpha: float(words) }
}

fn shown_color(color: Color) -> String {
    [color.red, color.green, color.blue, color.alpha].map(bits).join(",")
}

/// id, text ("-" none, "=" empty), then color and size when present
fn item(words: &mut SplitWhitespace) -> Item {
    let id = int(words);
    let text = match word(words) {
        "-" => None,
        "=" => Some(String::new()),
        text => Some(text.to_owned()),
    };
    let color = (int(words) == 1).then(|| color(words));
    let size = (int(words) == 1).then(|| float(words));
    Item { id, text, color, size }
}

fn shown_item(item: &Item) -> String {
    let text = item.text.as_deref().map_or("-", |text| if text.is_empty() { "=" } else { text });
    let color = item.color.map_or("-".to_owned(), shown_color);
    let size = item.size.map_or("-".to_owned(), bits);
    format!("[{} {text} {color} {size}]", item.id)
}

fn tool(words: &mut SplitWhitespace) -> Tool {
    Tool::ALL[usize::try_from(int(words)).expect("a tool")]
}

fn number(value: Option<i64>) -> String {
    value.map_or("-".to_owned(), |value| value.to_string())
}

fn target(target: SettingTarget) -> &'static str {
    if target == SettingTarget::Element { "element" } else { "tool" }
}

pub fn answer(line: &str) -> String {
    let words = &mut line.split_whitespace();
    let mut saved = [None; 6];
    for values in &mut saved {
        *values = (int(words) == 1).then(|| [(); 5].map(|()| float(words)));
    }
    let settings = ToolSettings::saved(saved, int(words));
    let touches: Vec<i64> = (0..int(words)).map(|_| int(words)).collect();
    let items = (0..int(words)).map(|_| item(words)).collect();
    let mut editing = Editing::new(settings, touches, items);
    let mut out = Vec::new();
    for values in editing.settings().saved_states() {
        out.push(values.map(bits).join(","));
    }
    for _ in 0..int(words) {
        let result = match word(words) {
            "undo" => editing.restore(HistoryDirection::Undo).to_string(),
            "redo" => editing.restore(HistoryDirection::Redo).to_string(),
            "step" => {
                editing.begin_step();
                String::new()
            }
            "draw" => {
                let stroke = int(words);
                editing.update(true, |state| std::sync::Arc::make_mut(&mut state.touches).push(stroke));
                String::new()
            }
            "select" => {
                editing.selected_id = (int(words) == 1).then(|| int(words));
                String::new()
            }
            "endcontinuous" => {
                editing.end_continuous_change();
                String::new()
            }
            "tool" => {
                let chosen = (int(words) == 1).then(|| tool(words));
                editing.start_drawing(chosen);
                String::new()
            }
            "size" => {
                let size = float(words);
                target(editing.set_size(size, int(words) == 1)).to_owned()
            }
            "color" => {
                let chosen = color(words);
                target(editing.set_color(chosen, int(words) == 1)).to_owned()
            }
            "add" => {
                editing.add(item(words));
                String::new()
            }
            "delete" => {
                editing.delete(int(words));
                String::new()
            }
            "deleteselected" => editing.delete_selected().to_string(),
            "clear" => editing.clear().to_string(),
            "front" => {
                editing.move_to_front(int(words));
                String::new()
            }
            "change" => {
                let size = float(words);
                editing.change_selected(|item| item.size = Some(size)).to_string()
            }
            "type" => {
                let text = word(words);
                let text = if text == "=" { String::new() } else { text.to_owned() };
                editing.change_selected_text(|item| item.text = Some(text)).to_string()
            }
            "starttext" => {
                editing.start_text(item(words));
                String::new()
            }
            "edittext" => editing.edit_text(int(words)).to_string(),
            _ => editing.finish_text(int(words) == 1).to_string(),
        };
        let items: String = editing.entities.iter().map(shown_item).collect();
        let selected = editing.selected().map_or("-".to_owned(), shown_item);
        let last = |step: Option<&telegram_canvas_editing::Snapshot<i64, Item>>| {
            step.map_or("-".to_owned(), |s| {
                format!("{:?}{}", s.touches, s.entities.iter().map(shown_item).collect::<String>())
            })
        };
        out.push(format!(
            "{result} {:?} {items} {selected} {} {} {} {} {} {} {} {} {} {} {} {} {}",
            editing.touches,
            number(editing.selected_id),
            number(editing.editing_id()),
            editing.tool() as usize,
            bits(editing.tool_state().size),
            shown_color(editing.drawing_color()),
            shown_color(editing.current_color()),
            editing.current_color().hex_string(),
            editing.current_size().map_or("-".to_owned(), bits),
            editing.undo_steps().count(),
            editing.redo_steps().len(),
            editing.can_clear(),
            last(editing.undo_steps().last()),
            last(editing.redo_steps().last()),
        ));
    }
    out.join(";")
}
