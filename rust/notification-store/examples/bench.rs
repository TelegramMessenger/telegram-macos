#![forbid(unsafe_code)]

use std::hint::black_box;
use std::time::Instant;
use telegram_notification_store::*;

fn main() {
    let caps = Capabilities::from_names(&["body", "actions", "body-markup", "sound", "inline-reply"]);
    let request = Request {
        title: "Family",
        subtitle: Some("Alex"),
        body: "Are you free for lunch tomorrow? <12:30> & coffee",
        sound: Some("default"),
        dismiss: Some("Dismiss"),
        reply: Some(Reply { title: "Reply", placeholder: "Message", submit: "Send" }),
    };
    for n in [1, 32, 512] {
        let mut store = Store::default();
        let mut events = 0;
        let start = Instant::now();
        for i in 0..10_000 {
            let key = Key::new(Some(42), &(i % n).to_string());
            let call = Call::new(black_box(request), caps);
            events += black_box(
                store.post(key, &call.actions.iter().map(|(action, _)| *action).collect::<Vec<_>>()).unwrap(),
            )
            .commands
            .len();
            events += black_box(store.acknowledge(i + 1, (i % n + 1) as u32)).events.len();
        }
        let micros = start.elapsed().as_secs_f64() * 100.;
        assert_eq!(events, 20_000);
        assert_eq!(store.delivered().len(), n as usize);
        println!("rust {n} {micros}");
    }
}
