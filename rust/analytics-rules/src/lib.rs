//! Which analytics events may leave the app. The tables come from `docs/analytics/events.yaml`.

mod journey;
mod media;
mod media_edit;
mod recording;
mod sticker;
#[rustfmt::skip]
mod tables;
#[cfg(test)]
mod tests;

use std::sync::OnceLock;

const MAXIMUM_INTEGER: f64 = 9_007_199_254_740_991.0;
const MAXIMUM_STEPS: usize = 50;
const MAXIMUM_METADATA: usize = 64;
const METADATA: u8 = 1;
const UUID: u8 = 2;

pub(crate) enum Rule {
    Values(&'static [&'static str]),
    Boolean,
    Integer,
    Metadata,
    Screen,
    Menu,
    MenuItem,
    Setting,
    SettingValue,
    Flow,
    Outcome,
    Steps,
}

pub(crate) struct Rules {
    params: &'static [(&'static str, Rule)],
    required: &'static [&'static str],
    steps: &'static [&'static str],
    outcomes: &'static [(&'static str, &'static [&'static str])],
    resolution: i64,
}

/// A value of an event. What the character classes of the caller's platform say about a string comes with it.
enum Value<'a> {
    Other,
    Boolean,
    Number(f64),
    Text { flags: u8, text: &'a str },
    List(Vec<Value<'a>>),
}

type Params<'a> = [(&'a str, Value<'a>)];

fn find<T>(table: &'static [(&'static str, T)], name: &str) -> Option<&'static T> {
    table.iter().find(|entry| entry.0 == name).map(|entry| &entry.1)
}

fn value<'a, 'b>(params: &'b Params<'a>, key: &str) -> Option<&'b Value<'a>> {
    params.iter().find(|entry| entry.0 == key).map(|entry| &entry.1)
}

fn string<'a>(value: Option<&Value<'a>>) -> Option<&'a str> {
    match value {
        Some(Value::Text { text, .. }) => Some(text),
        _ => None,
    }
}

fn integer(value: Option<&Value>) -> Option<i64> {
    match value {
        Some(&Value::Number(number)) if (0.0..=MAXIMUM_INTEGER).contains(&number) && number.trunc() == number => {
            Some(number as i64)
        }
        _ => None,
    }
}

fn flow(params: &Params) -> Option<&'static Rules> {
    string(value(params, "flow")).and_then(|name| find(tables::FLOWS, name))
}

fn is_screen(name: &str) -> bool {
    static SORTED: OnceLock<Vec<&'static str>> = OnceLock::new();
    let screens = SORTED.get_or_init(|| {
        let mut screens = tables::SCREENS.to_vec();
        screens.sort_unstable();
        screens
    });
    screens.binary_search(&name).is_ok()
}

fn accepts(value: &Value, rule: &Rule, params: &Params) -> bool {
    let named = |values: &[&str]| string(Some(value)).is_some_and(|text| values.contains(&text));
    let chosen = |key: &str, table: &'static [(&'static str, &'static [&'static str])]| {
        string(self::value(params, key)).and_then(|name| find(table, name)).is_some_and(|values| named(values))
    };
    match rule {
        Rule::Values(values) => named(values),
        Rule::Boolean => matches!(value, Value::Boolean),
        Rule::Integer => integer(Some(value)).is_some(),
        Rule::Metadata => {
            matches!(value, Value::Text { flags, text } if flags & METADATA != 0 && text.len() <= MAXIMUM_METADATA)
        }
        Rule::Screen => string(Some(value)).is_some_and(is_screen),
        Rule::Menu => string(Some(value)).is_some_and(|name| find(tables::MENUS, name).is_some()),
        Rule::MenuItem => chosen("menu", tables::MENUS),
        Rule::Setting => string(Some(value)).is_some_and(|name| find(tables::SETTINGS, name).is_some()),
        Rule::SettingValue => chosen("setting", tables::SETTINGS),
        Rule::Flow => string(Some(value)).is_some_and(|name| find(tables::FLOWS, name).is_some()),
        Rule::Outcome => named(tables::OUTCOMES),
        Rule::Steps => accepts_steps(value, params),
    }
}

fn accepts_steps(list: &Value, params: &Params) -> bool {
    let Value::List(steps) = list else { return false };
    let (Some(flow), Some(count), Some(duration)) =
        (flow(params), integer(value(params, "step_count")), integer(value(params, "duration_ms")))
    else {
        return false;
    };
    let total = steps.len();
    if total > MAXIMUM_STEPS || count < total as i64 || (count != total as i64 && total != MAXIMUM_STEPS) {
        return false;
    }
    if duration % flow.resolution != 0 {
        return false;
    }
    let (mut previous_time, mut previous_step) = (0, None);
    for entry in steps {
        let Value::List(pair) = entry else { return false };
        let [step, time] = pair.as_slice() else { return false };
        let (Some(step), Some(time)) = (string(Some(step)), integer(Some(time))) else { return false };
        if !flow.steps.contains(&step)
            || previous_step == Some(step)
            || time < previous_time
            || time > duration
            || time % flow.resolution != 0
        {
            return false;
        }
        (previous_time, previous_step) = (time, Some(step));
    }
    true
}

/// What is wrong with an event; nothing when it may be reported. The keys come in the order of the answer.
fn problems(name: &str, params: &Params) -> Vec<String> {
    let Some(event) = find(tables::EVENTS, name) else { return vec![format!("unknown event {name}")] };
    let flow = flow(params);
    let own = flow.filter(|_| name == tables::FLOW_END);
    let mut problems = Vec::new();
    for (key, value) in params {
        let rule = find(event.params, key)
            .or_else(|| find(tables::COMMON, key))
            .or_else(|| own.and_then(|own| find(own.params, key)));
        match rule {
            None => problems.push(format!("{name} has unknown param {key}")),
            Some(rule) if !accepts(value, rule, params) => problems.push(format!("{name} has invalid param {key}")),
            Some(_) => {}
        }
    }
    let mut required: Vec<&str> = event.required.to_vec();
    required.extend(own.map_or(&[][..], |own| own.required));
    required.sort_unstable();
    required.dedup();
    for key in required {
        if value(params, key).is_none() {
            problems.push(format!("{name} is missing {key}"));
        }
    }
    if let Some(flow) = flow {
        let outcome = string(value(params, "outcome"));
        for (key, allowed) in flow.outcomes {
            if value(params, key).is_some() && !outcome.is_some_and(|outcome| allowed.contains(&outcome)) {
                problems.push(format!("{name} has incompatible param {key}"));
            }
        }
    }
    let session = value(params, "session_id");
    if session.is_some_and(|session| !matches!(session, Value::Text { flags, .. } if flags & UUID != 0)) {
        problems.push(format!("{name} has invalid session_id"));
    }
    let version = value(params, "schema_version");
    if version.is_some_and(|version| !matches!(version, &Value::Number(number) if number == tables::SCHEMA_VERSION)) {
        problems.push(format!("{name} has invalid schema_version"));
    }
    let platform = value(params, "platform");
    if platform.is_some_and(|platform| string(Some(platform)) != Some(tables::PLATFORM)) {
        problems.push(format!("{name} has invalid platform"));
    }
    problems
}

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn take(&mut self, length: usize) -> Option<&'a [u8]> {
        let (head, tail) = self.0.split_at_checked(length)?;
        self.0 = tail;
        Some(head)
    }

    fn byte(&mut self) -> Option<u8> {
        self.take(1).map(|bytes| bytes[0])
    }

    fn count(&mut self) -> Option<usize> {
        Some(u32::from_le_bytes(self.take(4)?.try_into().ok()?) as usize)
    }

    fn text(&mut self) -> Option<&'a str> {
        let length = self.count()?;
        std::str::from_utf8(self.take(length)?).ok()
    }

    fn value(&mut self, depth: u8) -> Option<Value<'a>> {
        Some(match self.byte()? {
            0 => Value::Other,
            1 => {
                self.byte()?;
                Value::Boolean
            }
            2 => Value::Number(f64::from_le_bytes(self.take(8)?.try_into().ok()?)),
            3 => Value::Text { flags: self.byte()?, text: self.text()? },
            4 => {
                let count = self.count()?;
                let depth = depth.checked_sub(1)?;
                Value::List((0..count).map(|_| self.value(depth)).collect::<Option<_>>()?)
            }
            _ => return None,
        })
    }

    fn end(&self) -> Option<()> {
        self.0.is_empty().then_some(())
    }
}

/// A list inside a list inside the steps is never accepted, so the caller need not send deeper ones.
const DEPTH: u8 = 4;

/// The questions of `AppAnalytics`, one message each; `None` for a message that cannot be read.
///
/// 0: an event and its parameters; the answer lists the problems.
/// 1: a flow, a parameter and a value or none; the answer is whether the flow takes it.
/// 2: a flow and a step; the answer is empty for an unknown flow, else the timing resolution and whether
///    the step is one of the flow's.
/// 3: the state of a recording journey and what happened to it, see `recording`.
/// 4: the same for the journey of a sticker, see `sticker`.
/// 5: the same for the journey of a media edit, see `media_edit`.
/// 6: the same for the journey of media being sent, see `media`.
pub fn answer(message: &[u8]) -> Option<Vec<u8>> {
    let mut reader = Reader(message);
    match reader.byte()? {
        0 => {
            let name = reader.text()?;
            let count = reader.count()?;
            let params =
                (0..count).map(|_| Some((reader.text()?, reader.value(DEPTH)?))).collect::<Option<Vec<_>>>()?;
            reader.end()?;
            let problems = problems(name, &params);
            let mut answer = (problems.len() as u32).to_le_bytes().to_vec();
            for problem in problems {
                answer.extend_from_slice(&(problem.len() as u32).to_le_bytes());
                answer.extend_from_slice(problem.as_bytes());
            }
            Some(answer)
        }
        1 => {
            let (flow, key) = (reader.text()?, reader.text()?);
            let value = match reader.byte()? {
                0 => None,
                _ => Some(reader.value(DEPTH)?),
            };
            reader.end()?;
            let rule = find(tables::FLOWS, flow).and_then(|flow| find(flow.params, key));
            let accepted = rule.is_some_and(|rule| value.is_none_or(|value| accepts(&value, rule, &[])));
            Some(vec![u8::from(accepted)])
        }
        2 => {
            let (flow, step) = (reader.text()?, reader.text()?);
            reader.end()?;
            let Some(flow) = find(tables::FLOWS, flow) else { return Some(Vec::new()) };
            let mut answer = (flow.resolution as u32).to_le_bytes().to_vec();
            answer.push(u8::from(flow.steps.contains(&step)));
            Some(answer)
        }
        3 => recording::answer(reader),
        4 => sticker::answer(reader),
        5 => media_edit::answer(reader),
        6 => media::answer(reader),
        _ => None,
    }
}
