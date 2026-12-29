use telegram_assistant_chats::{Answer, Chat, ChatList, Edit, HistoryEdit, Place, Places};

fn chat(id: i32, project: Option<&str>, updated: i32) -> Chat<&str> {
    Chat {
        id,
        project,
        created: id,
        updated,
        unread: 0,
        is_main: id == 0,
        is_disposable: id != 0,
        is_temporary: false,
        is_blank: true,
        is_empty: true,
        places: Places::default(),
    }
}

#[test]
fn new_chat_takes_the_newest_empty_one_of_its_project() {
    let chats = [chat(0, None, 0), chat(1, None, 1), chat(2, Some("Work"), 2), chat(3, None, 3)];
    let list = ChatList::new(&chats, 3);
    assert_eq!(list.fresh(None, None, true), [Edit::Remove(2), Edit::Remove(1), Edit::StartOver(3)]);
    assert_eq!(list.fresh(Some("Home"), None, true).last(), Some(&Edit::Create(Some("Home"))));
    assert_eq!(list.spare(), [Edit::Remove(1)]);
}

#[test]
fn a_chat_on_screen_stays() {
    let mut chats = [chat(0, None, 0), chat(1, None, 1), chat(2, None, 2)];
    chats[1].places = Places::of(1, true, false, false);
    chats[2].places = Places::of(1, false, true, true);
    let list = ChatList::new(&chats, 0);
    assert_eq!(list.fresh(None, Some(Place::Window), true), [Edit::StartOver(2)]);
    assert_eq!(list.fresh(None, Some(Place::Window), false), [Edit::Create(None)]);
    assert_eq!(list.fresh(None, Some(Place::Editor(1)), false), [Edit::StartOver(1)]);
    assert_eq!(list.spare(), []);
    assert_eq!(list.emptied(0, Places::default()), Places { window: true, ..Places::default() });
}

#[test]
fn places_count_the_screens() {
    let places = |viewers, editor, panel, belongs| {
        let found = Places::of(viewers, editor, panel, belongs);
        [found.window, found.panel, found.editor]
    };
    assert_eq!(places(0, false, false, false), [false, false, false]);
    assert_eq!(places(1, false, true, true), [false, true, false]);
    assert_eq!(places(3, true, true, true), [true, true, true]);
    assert_eq!(places(1, false, false, true), [false, false, false]);
    assert_eq!(places(2, false, false, true), [true, false, false]);
}

#[test]
fn a_temporary_chat_goes_and_its_key_finds_the_main_one() {
    let mut chats = [chat(0, None, 0), chat(1, None, 1)];
    chats[1].is_temporary = true;
    let list = ChatList::new(&chats, 0);
    assert_eq!(list.left_temporary(None, false), [Edit::Remove(1)]);
    assert_eq!(list.receiver(|chat| chat.id == 1, true, false), Some(1));
    assert_eq!(list.receiver(|_| false, true, false), Some(0));
    assert_eq!(list.receiver(|_| false, true, true), None);
    assert!(list.same(1, 1).is_some());
    assert!(list.same(1, 2).is_none());
}

#[allow(dead_code)]
#[path = "../examples/compare.rs"]
mod compare;

/// Cases with the answers of AssistantChatList.swift, written by `compare.py --record`.
#[test]
fn recorded_answers_of_swift() {
    for line in include_str!("swift.txt").lines() {
        let (case, expected) = line.split_once('>').unwrap();
        assert_eq!(compare::answer(case), expected, "{case}");
    }
}

#[allow(dead_code)]
#[path = "../examples/answers.rs"]
mod answers;

#[test]
fn recorded_answer_runs_of_swift() {
    for line in include_str!("swift_answers.txt").split('\n').filter(|line| !line.is_empty()) {
        let (case, expected) = line.split_once('>').unwrap();
        assert_eq!(answers::answer(case), expected, "{case}");
    }
}

#[test]
fn finishing_an_answer_skips_only_complete_characters() {
    for (shown, reply, expected) in [
        ("Résumé", "Résumé done", "done"),
        ("Résumé", "Re\u{301}sume\u{301} done", "done"),
        ("Готов", "Готово", "о"),
        ("Café", "Cafe\u{301}Пример", "Пример"),
        ("Cafe", "Cafe\u{301} done", "Cafe\u{301} done"),
        ("one\r", "one\r\ntwo", "one\r\ntwo"),
        ("a\u{600}", "a\u{600}b", "a\u{600}b"),
        ("a\u{600}", "a\u{600}я", "a\u{600}я"),
        ("한", "한글", "글"),
        ("\u{1100}", "\u{1100}\u{1161} done", "\u{1100}\u{1161} done"),
        ("क्", "क्ष done", "क्ष done"),
        ("👩", "👩‍💻 done", "👩‍💻 done"),
        ("👩\u{200d}", "👩‍💻 done", "👩‍💻 done"),
        ("🇩", "🇩🇪 done", "🇩🇪 done"),
        ("🇩🇪", "🇩🇪🇫🇷", "🇫🇷"),
        ("🇩🇪🇫", "🇩🇪🇫🇷", "🇩🇪🇫🇷"),
    ] {
        let mut answer = Answer::new(0, None, None, None, shown.to_owned());
        assert_eq!(
            answer.finish(reply, None, 1),
            [HistoryEdit::Answer(expected.to_owned(), None, None, None), HistoryEdit::Announce]
        );
    }
}
