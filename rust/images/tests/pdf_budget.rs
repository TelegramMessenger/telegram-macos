mod budget_cases;

use budget_cases::Case;
use telegram_images::pdf_budget::{
    Ask, Entry, Key, MAXIMUM_OBJECTS, Message, Object, PdfBudget, Refusal, Value, WorkingSet,
};

#[test]
fn recorded_answers_of_swift() {
    let recorded = include_str!("pdf_budget.txt");
    assert!(recorded.lines().count() >= 200);
    for (number, line) in recorded.lines().enumerate() {
        let (case, expected) = line.split_once('\t').expect("case and answer");
        assert_eq!(Case::parse(case).answer(), expected, "line {}", number + 1);
    }
}

#[test]
fn reserves_up_to_the_limit_and_asks_for_the_shared_budget() {
    let mut set = WorkingSet::new(10, |more| more < 8);
    assert_eq!(set.reserve(-1), Err(Refusal::Limit));
    assert_eq!(set.reserve(11), Err(Refusal::Limit));
    assert_eq!(set.reserve(0), Ok(()));
    assert_eq!(set.reserve(8), Err(Refusal::Busy));
    assert_eq!(set.reserve(7), Ok(()));
    assert_eq!(set.reserve(4), Err(Refusal::Limit));
    assert_eq!(set.bytes(), 7);
}

fn nested(counts: &[usize], parent: bool) -> (Option<Ask>, usize) {
    let dictionary =
        |at: usize| Value::Dictionary(Object { identity: at as u64, count: counts[at], handle: at as u64 });
    let mut budget = PdfBudget::new(0);
    let mut message = Message::Page(dictionary(0));
    let mut read = 0;
    loop {
        let ask = budget.step(message).and_then(|asks| asks.last().copied());
        let entries = match ask {
            Some(Ask::Dictionary(at)) => {
                let at = at as usize;
                let mut entries: Vec<Entry> = vec![(Key::Other, Value::Null); counts[at]];
                if at + 1 < counts.len() {
                    entries[0].1 = dictionary(at + 1);
                }
                if at == 0 && parent {
                    entries[counts[0] - 1].0 = Key::Parent;
                }
                read += entries.len();
                entries
            }
            Some(Ask::Ancestor(_)) => vec![(Key::Other, Value::Absent), (Key::Other, Value::Absent)],
            _ => return (ask, read),
        };
        message = Message::Reply(entries);
    }
}

#[test]
fn entries_that_wait_in_outer_dictionaries_leave_less_room() {
    assert_eq!(nested(&[16300; 62], false), (Some(Ask::Refuse), 16300));
    let half = MAXIMUM_OBJECTS / 2;
    assert_eq!(nested(&[half, half - 1, 1], false), (Some(Ask::Done), MAXIMUM_OBJECTS));
    assert_eq!(nested(&[half, half, 1], false), (Some(Ask::Refuse), MAXIMUM_OBJECTS));
    assert_eq!(nested(&[MAXIMUM_OBJECTS, 1], true), (Some(Ask::Done), MAXIMUM_OBJECTS + 1));
    assert_eq!(nested(&[MAXIMUM_OBJECTS, 1], false), (Some(Ask::Refuse), MAXIMUM_OBJECTS));
}

#[test]
fn items_that_wait_in_an_outer_array_leave_less_room() {
    let object = |count| Object { identity: 1, count, handle: 0 };
    let inner = |count| {
        let mut budget = PdfBudget::new(0);
        let outer = Value::Array(object(MAXIMUM_OBJECTS - 2));
        let mut items = vec![(Key::Other, Value::Null); 256];
        items[0].1 = Value::Array(object(count));
        budget.step(Message::Page(Value::Dictionary(object(1)))).unwrap();
        budget.step(Message::Reply(vec![(Key::Other, outer)])).unwrap();
        budget.step(Message::Reply(items)).unwrap()
    };
    assert_eq!(inner(1), [Ask::List(0, 0)]);
    assert_eq!(inner(2), [Ask::Refuse]);
}
