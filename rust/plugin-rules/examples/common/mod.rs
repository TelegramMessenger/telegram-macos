use telegram_plugin_rules::{context::Context, document, limits, overlay, payments, updates};

pub fn answer(line: &str) -> String {
    let v: Vec<_> = line.split('|').collect();
    let int = |i: usize| v[i].parse::<usize>().unwrap();
    let yes = |i: usize| v[i] == "1";
    match v[0] {
        "invoice" => {
            use payments::Refusal::*;
            let invoice = payments::Invoice {
                bot_id: v[1].parse().unwrap(),
                currency: v[2],
                amount: v[3].parse().unwrap(),
                recurring: yes(4),
            };
            match payments::verify(yes(5).then_some(&invoice), v[6].parse().ok()) {
                Ok(()) => "ok",
                Err(NoInvoice) => "noInvoice",
                Err(UnknownBot) => "unknownBot",
                Err(OtherBot) => "otherBot",
                Err(NotStars) => "notStars",
                Err(Recurring) => "recurring",
            }
            .to_owned()
        }
        "slug" => match payments::slug(v[1]) {
            Ok(s) => s.to_owned(),
            Err(payments::LinkError::Invalid) => "-".into(),
            Err(payments::LinkError::NeedsUrlComponents) => panic!("unexpected fallback"),
        },
        "source" => {
            let repo = updates::repository(v[1]);
            format!(
                "{} {}",
                repo.is_some() && updates::folder(v[2]),
                repo.is_some() && updates::release_asset(v[3], repo.as_ref())
            )
        }
        "target" => overlay::valid_target(v[1]).to_string(),
        "load" => {
            use overlay::Value::*;
            let number = |i: usize| Number(v[i].parse().unwrap());
            let cell = [("lifetime", number(4))];
            let cells = [Some(cell.as_slice()), Some(&[])];
            let mut fields = vec![("birthRate", number(1)), ("lifetime", number(2)), ("lifetimeRange", number(3))];
            if yes(5) {
                fields.push(("cells", Cells(&cells)));
            }
            overlay::load(&fields).map_or_else(|_| "-".into(), |n| n.to_bits().to_string())
        }
        "text" => {
            let text = v[1].replace('~', "\r\n").repeat(int(2));
            let bytes = |ctx: Context<'_>| ctx.fields(false, false, false).text.unwrap().len();
            format!("{} {}", bytes(Context::Input(&text)), bytes(Context::Command(&text)))
        }
        "budget" => {
            let counts = limits::Counts {
                nodes: int(2),
                expressions: int(3),
                actions: int(4),
                sources: int(5),
                state_slots: int(6),
            };
            limits::overrun([1, int(1) as u32, 0], &counts)
                .map_or_else(|| "-".into(), |e| format!("{} {} (limit {})", e.count, e.resource, e.limit))
        }
        "ops" => {
            use document::Action::*;
            let inner: Vec<_> = (0..int(1)).map(|_| if yes(2) { Timer } else { Other }).collect();
            document::safe(&[IfElse(&[], &[Animate(&inner)])], yes(3)).to_string()
        }
        _ => panic!("unknown case"),
    }
}
