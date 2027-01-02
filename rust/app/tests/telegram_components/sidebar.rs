use super::*;
#[test]
fn floating_takeover_detaches_before_pane_finishes() {
    for disappearing in [false, true] {
        let s = screen("EntertainmentUI", "entertainment.sidebar");
        let calls = bindings(&s, &["chats.canSend"]);
        let mut p = Page::open(&s.document, Trust::App, &[], &calls, Default::default());
        for event in ["paneWillAppear", "paneMounted", "paneDidAppear"] {
            assert!(p.session.has_handler(event));
            p.handle(event, &[false.into()]);
        }
        assert!(p.find("picker").is_some());
        let mut events = Vec::new();
        if disappearing {
            p.handle("paneWillDisappear", &[true.into()]);
            events.extend(p.emitted());
        }
        p.handle("pickerWillFloat", &[]);
        events.extend(p.emitted());
        assert!(p.find("picker").is_none());
        assert_eq!(
            events,
            [("willDisappear".into(), vec![disappearing.into()]), ("didDisappear".into(), vec![disappearing.into()])]
        );
        assert!(p.session.has_handler("paneDidDisappear"));
        p.handle("paneDidDisappear", &[true.into()]);
        assert!(p.emitted().is_empty());
    }
}
