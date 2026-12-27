use telegram_script_arguments::{Kind, Parameter, Value, check, valid};

fn one(kind: Kind) -> [Parameter; 1] {
    [Parameter { kind, omittable: false, nullable: false }]
}

#[test]
fn long_broken_values_are_refused() {
    for piece in ["1", ":", "peer:1:", "t.me/", "/", "?", " ", "-", "custom:", "\u{200B}"] {
        for size in [1 << 20, 2 << 20] {
            let text = piece.repeat(size / piece.len());
            for kind in Kind::ALL {
                assert!(!valid(&Value::Text(&text), *kind), "{kind:?} {piece:?}");
            }
        }
    }
}

#[test]
fn long_lists_are_refused() {
    let items = vec![Value::Text("peer:1:1"); 1 << 20];
    for kind in Kind::ALL {
        assert!(!check(&one(*kind), &[Value::List(items.clone())]));
    }
}
