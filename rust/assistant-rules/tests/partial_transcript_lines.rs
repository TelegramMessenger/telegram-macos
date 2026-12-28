#![forbid(unsafe_code)]

use telegram_assistant_rules::LiveTranscript;

#[test]
fn joining_the_next_caption_respects_speaker_time_and_character_count() {
    for unit in ["a", "🌷"] {
        let mut live = LiveTranscript::default();
        live.shown(live.next(&unit.repeat(1198), "A", 0.0, 3.0), 42);
        assert_eq!(live.next("b", "A", 4.0, 5.0).id, Some(42));
        assert_eq!(live.next("bb", "A", 4.0, 5.0).id, None);
        assert_eq!(live.next("b", "A", 23.0, 24.0).id, None);
        assert_eq!(live.next("b", "B", 4.0, 5.0).id, None);
    }
}
