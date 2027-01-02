mod common;
use telegram_plugin_composer::*;

#[test]
fn recorded_swift_answers() {
    let answers = include_str!("swift.txt");
    assert_eq!(answers.lines().count(), 400);
    for line in answers.lines() {
        let (seed, expected) = line.split_once(' ').unwrap();
        assert_eq!(common::answer(seed.parse().unwrap()), expected, "seed {seed}");
    }
}

fn access() -> Access {
    Access {
        active: true,
        runtime: true,
        allowed: true,
        background: false,
        frontmost: true,
        visible_peer: true,
        live_window: true,
    }
}

fn chat() -> Composer {
    let mut c = Composer::default();
    c.set_target(Some(1), false, 0.);
    c.peer_changed(1, Some(Peer { title: 7, can_send: true, unread: true }), &access(), 0.);
    c
}

#[test]
fn send_failure_restores_only_an_untouched_field_in_the_same_chat() {
    let mut c = chat();
    assert_eq!(c.submit(" hi ", Some(&access()), 0.2, |_| {}), Submission::Denied(Denial::CheckRecipient));
    assert_eq!(
        c.submit(" hi ", Some(&access()), 0.3, |_| {}),
        Submission::Send { target: 1, text: "hi", typed: " hi " }
    );
    assert_eq!(c.completed(false, true, true), Completion::RestoreText);
    assert_eq!(c.submit("hi", Some(&access()), 0.4, |_| {}), Submission::Denied(Denial::RateLimited));
    c.submit("hi", Some(&access()), 1., |_| {});
    assert_eq!(c.completed(false, false, true), Completion::None);
    c.submit("hi", Some(&access()), 2., |_| {});
    assert!(c.set_target(Some(2), false, 2.).contains(&Command::SaveDraft(1)));
    assert_eq!(c.completed(false, true, true), Completion::None);
}

#[test]
fn burst_and_read_marks_expire_at_the_boundary() {
    let mut c = chat();
    assert_eq!(c.mark_read(&access(), 0.99), None);
    assert_eq!(c.mark_read(&access(), 1.), Some(Command::MarkRead(1)));
    for i in 0..10 {
        assert!(matches!(c.submit("hi", Some(&access()), 1. + f64::from(i) / 2., |_| {}), Submission::Send { .. }));
        assert_eq!(c.completed(true, true, true), Completion::Notify(1));
    }
    assert_eq!(c.submit("hi", Some(&access()), 10.99, |_| {}), Submission::Denied(Denial::RateLimited));
    assert!(matches!(c.submit("hi", Some(&access()), 11., |_| {}), Submission::Send { .. }));
}

#[test]
fn movement_and_command_text_restart_the_delay() {
    let mut c = chat();
    let slot = Slot::parse("composer:plain;monospaced;42;#ffffff;;;!").unwrap();
    c.update_slot(slot, Frame::default(), None, false, 0.);
    assert!(!c.forward_edit("secret"));
    assert!(!c.forward_key("up", "!!escaped"));
    assert!(!c.set_command_text("!x", "draft", 1.));
    assert!(c.set_command_text("!x", "", 1.));
    assert_eq!(c.submit("hi", Some(&access()), 1.2, |_| {}), Submission::Denied(Denial::CheckRecipient));
    assert_eq!(
        c.submit("hi", Some(&access()), 2., |c| {
            c.update_slot(slot, Frame { x: 1., ..Default::default() }, None, false, 2.);
        }),
        Submission::Denied(Denial::CheckRecipient)
    );
    assert_eq!(
        c.submit("hi", Some(&access()), 3., |c| {
            c.update_slot(slot, Frame::default(), Some(Problem::Clipped), false, 3.);
        }),
        Submission::Denied(Denial::Covered)
    );
}

#[test]
fn length_counts_utf16_and_a_command_cannot_replace_a_message() {
    let mut c = chat();
    c.update_slot(Slot::parse("composer:;;;;;;/").unwrap(), Frame::default(), None, false, 0.);
    assert_eq!(c.submit(&"👋".repeat(2049), Some(&access()), 1., |_| {}), Submission::TooLong);
    let text = "👋".repeat(2048);
    assert!(matches!(c.submit(&text, Some(&access()), 1., |_| {}), Submission::Send { .. }));
    assert!(!c.set_command_text("/hello", "hello", 1.));
    assert!(!c.set_command_text("/hello\r\n", "", 1.));
}

#[test]
fn slots_and_samples_have_limits() {
    assert_eq!(Slot::parse(&format!("composer:glass;{}", "x".repeat(256))), Ok(Some(Slot::default())));
    assert_eq!(Slot::parse("composer:;é"), Err(Refusal::NonAsciiSlot));
    assert_eq!(Slot::parse("composer:;;0x1p4"), Err(Refusal::HexadecimalSize));
    assert_eq!(Slot::parse("composer:glass").unwrap().unwrap().minimum_size(), (200., 36.));
    assert_eq!(Slot::default().minimum_size(), (160., 21.));
    let rect = Frame { x: 1., width: 1., height: 1., ..Default::default() };
    assert_eq!(Grid::default().samples(&[0; 7], 2, 1, rect, 2.), Err(Refusal::InvalidImage));
    assert_eq!(Grid::default().samples(&[0, 0, 0, 0, 10, 5, 0, 10], 2, 1, rect, 2.).unwrap(), [Rgb([1., 0.5, 0.])]);
    assert!(resolve(&Slot::default(), &[]).backdrop);
}

#[test]
fn controls_keep_their_ids_and_leave_room_for_the_badge() {
    assert_eq!(removed(&[1, 2, 3], &[3], &[1]), [2]);
    let wide = layout(&[1], &[2, 3], 50.3, 600., 30.);
    assert_eq!(wide.leading, 78.);
    assert_eq!(wide.badge.width, 95.);
    assert_eq!(wide.trailing, 193.);
    assert_eq!(wide.buttons[1].0, 3);
    let narrow = layout(&[1], &[2], 50., 90., 0.);
    assert!(narrow.collapsed);
    assert_eq!(narrow.badge.x, 50.);
    assert_eq!(narrow.buttons[1].1.x, 50.);
}

#[test]
fn pending_focus_waits_for_the_slot_and_expires() {
    for (time, expected) in [(2., true), (2.01, false)] {
        let mut c = chat();
        let slot = Some(Slot::default());
        c.update_slot(slot, Frame::default(), Some(Problem::Hidden), false, 1.);
        assert!(!c.shows_embedded());
        assert!(c.set_target(Some(1), true, 1.).is_empty());
        let commands = c.update_slot(slot, Frame::default(), None, false, time);
        assert_eq!(commands.contains(&Command::Focus), expected);
        assert!(c.shows_embedded());
    }
}

#[test]
fn hidden_peer_detaches_and_a_late_observation_is_ignored() {
    let mut c = chat();
    let hidden = Access { visible_peer: false, ..access() };
    let result = c.submit("draft", Some(&hidden), 1., |_| {});
    let Submission::HiddenPeer { target: 1, commands } = result else { panic!() };
    assert!(commands.contains(&Command::StopObserving));
    assert_eq!(c.target(), None);
    assert!(c.peer_changed(1, None, &access(), 2.).is_empty());
    assert_eq!(c.close(), [Command::ClearDrafts, Command::StopObserving, Command::Close]);
}

#[test]
fn luminance_keeps_exact_channels_and_fractional_neighbors() {
    fn check(v: f64) {
        let c = if v <= 0.03928 { v / 12.92 } else { ((v + 0.055) / 1.055).powf(2.4) };
        let expected = 0.2126 * c + 0.7152 * c + 0.0722 * c;
        assert_eq!(Rgb([v; 3]).luminance().to_bits(), expected.to_bits(), "{v}");
    }
    for byte in 0..=255 {
        for alpha in 1..=255 {
            check(f64::from(byte) / f64::from(alpha));
        }
        let v = f64::from(byte) / 255.;
        check(v.next_down());
        check(v.next_up());
    }
    for value in [-0., 0.03928, 0.03928_f64.next_up(), f64::INFINITY, f64::NEG_INFINITY] {
        check(value);
    }
    assert!(Rgb([f64::NAN; 3]).luminance().is_nan());
}

#[test]
fn only_a_leading_nan_ratio_invalidates_the_minimum() {
    let bright = Rgb([f64::INFINITY; 3]);
    let black = Rgb([0.; 3]);
    let white = Some(Rgb([1.; 3]));
    let slot = Slot { text: Some(bright), placeholder: white, accent: white, ..Slot::default() };
    assert_eq!(resolve(&slot, &[black, bright]).text, bright);
    assert_ne!(resolve(&slot, &[bright, black]).text, bright);
}

#[test]
fn unreadable_or_missing_ink_gets_readable_composer_text() {
    let black = Rgb([0.; 3]);
    let white = Rgb([1.; 3]);
    for (text, background, expected) in [
        (Some(Rgb([5. / 255.; 3])), black, Rgb([0.968; 3])),
        (Some(Rgb([240. / 255.; 3])), white, Rgb([0.0886; 3])),
        (None, black, Rgb([0.968; 3])),
    ] {
        let ink = resolve(&Slot { text, ..Slot::default() }, &[background]).text;
        assert_eq!(ink, expected);
        let a = ink.luminance();
        let b = background.luminance();
        assert!((a.max(b) + 0.05) / (a.min(b) + 0.05) >= 4.5);
    }
}
