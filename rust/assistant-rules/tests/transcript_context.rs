#![forbid(unsafe_code)]

use telegram_assistant_rules::LiveTranscript;

#[test]
fn the_context_limit_counts_clusters_and_keeps_the_live_marker() {
    for unit in ["x", "e\u{301}", "\r\n"] {
        let mut live = LiveTranscript::default();
        let tail = unit.repeat(12000);
        live.keep(&tail, "Sam", 0.0);
        assert_eq!(live.context(true).unwrap(), tail);
        assert_eq!(live.context(false).unwrap(), format!("…\n{tail}"));
    }
    let mut live = LiveTranscript::default();
    live.keep("Здравствуйте", "Sam", 0.0);
    assert_eq!(live.context(false).unwrap(), "[00:00] Sam: Здравствуйте");
}
