import json
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

import checks
import live


def node(name, y, height, path, text="", kind="zstack", **attrs):
    return dict(id=name, path=path, frame=[0, y, 300, height], text=text, kind=kind, **attrs)


def history(*extra, offset=0, field=108, flights=None, message="plain", previous="Probe 130"):
    items = [
        node("m4", 0, 50, "@0.1"),
        node("", 8, 15, "@0.1.1", previous, "text"),
        node("m5", 50, 50, "@0.2"),
        node("", 65, 15, "@0.2.1", message, "text"),
        node("composer.bounds", field, 40, "@1"),
        *extra,
    ]
    return live.Page(dict(offset=offset, flights=flights or {}, loom=[dict(elements=items),
                     dict(elements=[node("", 0, 14, "@0.2.1", message, "text")], origin=[40, 10])]))


def ready_history():
    return history(node("editable-content", 108, 40, "@2"),
                   node("tabs", 120, 40, "@3"),
                   message=checks.LAST)


class ReportTests(unittest.TestCase):
    def test_incomplete_start_never_runs_checks(self):
        for frames in ((history(message=checks.LAST),),
                       (ready_history(), history(message=checks.LAST))):
            with self.subTest(frames=len(frames)), tempfile.TemporaryDirectory() as folder:
                out = Path(folder)
                args = SimpleNamespace(only=["open"], app=out, output=out,
                                       channel=False, without=[], hard=False, rate=None)
                driver = live.Desktop(args, out)
                driver.page = frames[-1]
                driver.start = Mock()
                driver.wait = Mock()
                driver.read = Mock(side_effect=list(frames) + [frames[-1]])
                driver.stop = Mock()
                scenario = Mock()
                with patch.object(live, "Desktop", return_value=driver), patch.dict(checks.CASES, open=scenario), patch("builtins.print"):
                    with self.assertRaisesRegex(live.Failure, "startup.*not ready"):
                        checks.run(args)
                report = json.loads((out / "checks.json").read_text(encoding="utf-8"))
                self.assertEqual(report["checks"], [])
                self.assertIn("not ready", report["startupError"])
                scenario.assert_not_called()
                driver.stop.assert_called_once_with()

    def test_startup_error_is_reported_without_claiming_a_check_ran(self):
        for stage, error in (("start", live.Failure("TelegramHost exited 7")),
                             ("read", ValueError("bad startup tree")),
                             ("wait", OSError(" "))):
            with self.subTest(stage=stage), tempfile.TemporaryDirectory() as folder:
                out = Path(folder)
                args = SimpleNamespace(only=["open", "scroll"], app=out, output=out,
                                       channel=False, without=[], hard=False, rate=None)
                driver = live.Desktop(args, out)
                driver.start = Mock()
                driver.wait = Mock()
                driver.read = Mock(return_value=ready_history())
                driver.stop = Mock()
                getattr(driver, stage).side_effect = error
                with patch.object(live, "Desktop", return_value=driver), patch("builtins.print"):
                    with self.assertRaises(type(error)):
                        checks.run(args)
                report = json.loads((out / "checks.json").read_text(encoding="utf-8"))
                self.assertEqual(report["checks"], [])
                self.assertEqual(report["startupError"], str(error).strip() or type(error).__name__)
                driver.stop.assert_called_once_with()

    def test_successful_start_preserves_the_report_shape(self):
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder)
            args = SimpleNamespace(only=["open"], app=out, output=out,
                                   channel=False, without=[], hard=False, rate=None)
            driver = live.Desktop(args, out)
            driver.page = history(message=checks.LAST)
            driver.start = Mock()
            driver.wait = Mock()
            driver.read = Mock(return_value=ready_history())
            driver.stop = Mock()
            scenario = Mock()
            with patch.object(live, "Desktop", return_value=driver), patch.dict(checks.CASES, open=scenario), patch("builtins.print"):
                self.assertEqual(checks.run(args), 0)
            report = json.loads((out / "checks.json").read_text(encoding="utf-8"))
            self.assertNotIn("startupError", report)
            self.assertEqual(len(report["checks"]), 1)
            self.assertEqual(report["checks"][0]["error"], "")
            scenario.assert_called_once_with(driver)
            driver.stop.assert_called_once_with()

    def failed_scroll(self, out, error, shot):
        args = SimpleNamespace(only=["scroll"], app=out, output=out, channel=False, without=[], hard=False, rate=None)
        driver = live.Desktop(args, out)
        driver.page = history(node("history", 0, 100, "@0"))
        driver.start = Mock()
        driver.wait = Mock()
        driver.read = Mock(return_value=ready_history())
        driver.event = Mock(side_effect=[error, shot])
        with patch.object(live, "Desktop", return_value=driver), patch("builtins.print"):
            self.assertEqual(checks.run(args), 1)
        return json.loads((out / "checks.json").read_text(encoding="utf-8"))["checks"][0]

    def test_silent_failure_is_not_a_pass(self):
        with tempfile.TemporaryDirectory() as folder:
            for message in ("", " \t\n"):
                with self.subTest(message=message):
                    result = self.failed_scroll(Path(folder), ValueError(message), b"")
                    self.assertIn("ValueError", result["error"])
                    self.assertEqual(result["lastAction"], "scroll history")

    def test_reused_output_only_reports_a_fresh_picture(self):
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder)
            path = out / "scroll.png"
            path.write_bytes(b"previous")
            result = self.failed_scroll(out, live.Failure("stalled"), b"")
            self.assertEqual(result["error"], "stalled")
            self.assertEqual(result["picture"], "")
            self.assertEqual(path.read_bytes(), b"previous")
            result = self.failed_scroll(out, live.Failure("stalled"), b"\x89PNGnew")
            self.assertEqual(result["picture"], path.name)
            self.assertEqual(path.read_bytes(), b"\x89PNGnew")


class CheckTests(unittest.TestCase):
    def test_message_count_excludes_sidebar_hidden_and_offscreen_rows(self):
        p = history(node("m6", 100, 50, "@0.3", offscreen=True),
                    node("", 112, 15, "@0.3.1", "plain", "text"),
                    node("", 2, 14, "@0.1.2", "plain", "text", visible=False))
        self.assertEqual(checks.row(p, "plain").id, "m5")
        self.assertEqual(p.shown[-1].frame, (40, 10, 300, 14))
        checks.bottom(p)

    def test_duplicate_or_blank_rows_fail(self):
        p = history(node("", 10, 15, "@0.1.2", "plain", "text"))
        with self.assertRaises(live.Failure):
            checks.row(p, "plain")
        with self.assertRaises(live.Failure):
            checks.bottom(history(message=""))

    def test_scroll_waits_for_one_last_probe_in_the_last_row(self):
        end = history(message=checks.LAST)

        def run(*frames):
            d = live.Driver(None, None)
            d.page = end
            d.scroll = Mock()
            d.wait = Mock()
            older = [dict(loom=[dict(elements=[node("m4", 0, 50, "@0"),
                                              node("", 8, 15, "@0.1", f"Probe {n}", "text")])])
                     for n in (100, 70, 40)]
            d.tree = Mock(side_effect=older + [p.meta for p in frames] + [frames[-1].meta] * 3)
            with patch.object(live, "time") as clock:
                clock.monotonic.side_effect = range(20)
                checks.scroll(d)
            self.assertEqual(d.tree.call_count, len(older) + len(frames))

        run(end)
        gap = history(message=checks.LAST, field=263)
        with self.assertRaisesRegex(live.Failure, "history to field gap 163 pt"):
            run(gap)
        run(gap, end)
        for text in ("stale", checks.LAST):
            bad = history(node("m6", 100, 50, "@0.3"), node("", 110, 15, "@0.3.1", text, "text"),
                          message=checks.LAST, field=158)
            with self.subTest(text=text), self.assertRaisesRegex(live.Failure, "last row"):
                run(bad)
            with self.subTest(transient=text):
                run(bad, end)

    def test_theme_waits_for_a_known_history_theme(self):
        def page(dark, *, native=False):
            p = history(node("history", 0, 100, "@history"),
                        node("settings", 160, 30, "@settings", "Settings"), message=checks.LAST)
            if dark is not None:
                (p.meta if native else p.meta["loom"][0])["dark"] = dark
            return p

        def run(initial, *, native=False, modal=False, final=True):
            start = page(initial, native=native)
            menu = live.Page(dict(loom=[dict(elements=[node("toggle", 0, 25, "@menu",
                "Disable Dark Mode" if initial else "Enable Dark Mode")])]))
            empty = live.Page(dict(loom=[]))
            dialog = live.Page(dict(loom=[dict(elements=[node("modal.title", 0, 20, "@d", "Night Mode"),
                node("primary", 20, 20, "@d.1", "Disable")])]))
            end = page(not initial if final else initial, native=native)
            frames = [menu, empty, page(None), page(initial, native=native)]
            if modal:
                frames.extend([dialog, empty])
            frames.extend([end] * 100)
            driver = live.Driver(None, None)
            driver.page = start
            driver.pointer = Mock()
            driver.wait = Mock()
            driver.tree = Mock(side_effect=[p.meta for p in frames])
            with patch.object(live, "time") as clock:
                clock.monotonic.side_effect = [i / 10 for i in range(500)]
                if final:
                    checks.theme(driver)
                    self.assertGreaterEqual(driver.tree.call_count, 5 + 2 * modal)
                    self.assertEqual(driver.pointer.call_count, 2 + modal)
                else:
                    with self.assertRaisesRegex(live.Failure, "history did not change theme"):
                        checks.theme(driver)

        for initial in (False, True):
            for native in (False, True):
                with self.subTest(initial=initial, native=native):
                    run(initial, native=native)
                    run(initial, native=native, final=False)
        run(True, native=True, modal=True)

    def test_mac_resize_requires_a_complete_gesture_and_history_telemetry(self):
        page = history(node("history", 0, 100, "@history"), message=checks.LAST)

        def frame(width, rows=None):
            return [0, 0, 0, 0, [], [], 0, 1, dict(bounds=[0, 0, width, 100, 800, 600],
                rows=[[1, 1]] if rows is None else rows)]

        def run(samples, interrupted=False):
            driver = live.Mac(None, None)
            driver.page = page
            driver.dev = Mock(return_value=dict(samples=samples, interrupted=interrupted))
            driver.read = Mock(return_value=page)
            checks.resize(driver)
            return driver

        complete = [frame(300), frame(350)]
        self.assertEqual(run(complete).read.call_count, 1)
        with self.subTest(case="interrupted"), self.assertRaisesRegex(live.Failure, "resize gesture.*interrupted"):
            run(complete, interrupted=True)
        for missing in ([0] * 8, [0] * 8 + [{}], [0] * 8 + [{"bounds": [0, 0]}],
                        [0] * 8 + [{"bounds": [0, 0, 350, 100, 800, 600]}]):
            with self.subTest(missing=missing), self.assertRaisesRegex(live.Failure, "missing.*history telemetry"):
                run([complete[0], missing, complete[1]])
        with self.subTest(case="no samples"), self.assertRaisesRegex(live.Failure, "missing.*history telemetry"):
            run([])
        with self.subTest(case="empty resized rows"), self.assertRaisesRegex(live.Failure, "empty or missing resized history"):
            run([frame(300), frame(350, rows=[])])

    def test_end_rejects_overlap_gap_and_scroll_displacement(self):
        for p in (history(field=96), history(field=195), history(offset=40)):
            with self.subTest(page=p.summary()), self.assertRaises(live.Failure):
                checks.bottom(p)
        with self.assertRaises(live.Failure):
            checks.continuous(history(node("m6", 128, 30, "@0.3"), node("", 128, 30, "@0.3.1", "more")))

    def test_landing_needs_the_new_rows_own_motion_and_a_stable_result(self):
        def check(early, late):
            driver = SimpleNamespace(native=True, expect=lambda *args: early, wait=lambda delay: None, read=lambda predicate: late)
            checks.landed(driver, lambda p: p.messages("plain"), "text")
        good = history(flights={"5": [42, 20, 0]})
        check(good, history())
        for p in (history(), history(flights={"4": [42, 20, 0]}), history(flights={"5": [0, 0, 0]})):
            with self.assertRaises(live.Failure):
                check(p, good)
        with self.assertRaises(live.Failure):
            check(good, history(message="gone"))

    def test_dismissing_the_alert_or_removing_only_one_target_is_not_deletion(self):
        targets = ["first", "second"]
        neighbor = node("", 18, 14, "@0.1.3", checks.LAST, "text")
        self.assertFalse(checks.deleted(history(neighbor, message="second"), targets))
        self.assertFalse(checks.deleted(history(neighbor, node("primary", 0, 40, "@2")), targets))
        self.assertFalse(checks.deleted(history(neighbor, node("count", 0, 40, "@2", "1 message selected")), targets))
        self.assertTrue(checks.deleted(history(neighbor), targets))

    def test_delete_restores_the_last_message_after_arrivals(self):
        def tail(p):
            return p.messages("staysafe")

        def after(text):
            return history(node("m6", 100, 50, "@0.3"), node("", 110, 15, "@0.3.1", text, "text"),
                           message=checks.LAST, field=158)

        for targets in (["erase"], ["first", "second"]):
            checks.verify_deletion(after("staysafe"), targets, {130, 131}, tail)
            checks.verify_deletion(history(message=checks.LAST), targets, {130, 131}, None)
            for p in (history(message=checks.LAST), after("stale")):
                with self.subTest(targets=targets, page=p.summary()), self.assertRaisesRegex(live.Failure, "last row"):
                    checks.verify_deletion(p, targets, {130, 131}, tail)

    def test_reply_waits_for_the_pointer_on_the_reply_item(self):
        item = node("menu.0", 10, 28, "@2", "Reply", role="menuItem", tappable=True)
        menu = history(item)
        other = history(item, node("", 41, 26, "@3.0", hovered=True))
        other.meta["loom"][1]["elements"].append(node("", 11, 26, "@2.0", hovered=True))
        wrong = history(dict(item, text="Copy", hovered=True))
        inactive = history(dict(item, tappable=False, hovered=True))
        ready = history(dict(item, frame=[0, 20, 300, 28]), node("", 21, 26, "@2.0", hovered=True))
        accessory = history(node("accessory.panel", 100, 38, "@3", checks.LAST))
        sent = history(node("", 76, 15, "@0.2.2", checks.LAST), message="response", flights={"5": [42, 18, 0]})
        for driver in (live.Desktop, live.Mac):
            d = driver(None, None)
            d.page = history(message=checks.LAST)
            d.wait = Mock()
            d.pointer = Mock()
            d.type, d.submit = Mock(), Mock()
            frames = [] if d.native else [menu, other, wrong, inactive, ready]
            frames.extend([accessory, history(node("k7.send.tap", 106, 20, "@4")), sent, sent])
            d.tree = Mock(side_effect=[p.meta for p in frames])
            with patch.object(live, "time") as clock:
                clock.monotonic.side_effect = (i / 10 for i in range(40))
                checks.reply(d)
            d.type.assert_called_once_with("response")
            d.submit.assert_called_once_with()
            gestures = [(e.id, g, e.frame[1]) for (e, g), _ in d.pointer.call_args_list]
            self.assertEqual(gestures, [("m5", "double", 50)] if d.native else
                             [("", "menu", 65), ("menu.0", "hover", 10), ("menu.0", "press", 20)])

    def check_forward(self, driver, *destinations):
        d = driver(None, None)
        d.page = history(message=checks.LAST)
        d.pointer = Mock()
        d.wait = Mock()
        if d.native:
            d.dev = Mock()
        frames = [] if d.native else [history(node("menu.8", 0, 28, "@2", "Select", "button"))]
        frames.extend([history(node("count", 0, 28, "@2", "1 message selected"),
                               node("k8.forward", 0, 28, "@3", "Forward", "button")),
                       history(node("peer:7770001", 0, 28, "@2")), history(node(checks.SAVED, 0, 28, "@2"))])
        frames.extend(destinations)
        d.tree = Mock(side_effect=[p.meta for p in frames + [frames[-1]] * 2])
        with patch.object(live, "time") as clock:
            clock.monotonic.side_effect = range(20)
            checks.forward(d)
        self.assertEqual(d.tree.call_count, len(frames))

    def test_forward_waits_for_the_sender_on_the_saved_probe(self):
        def saved(*extra, author="Station 1", previous="Yesterday", visible=True, title="Saved Messages"):
            return history(node("title|title", 0, 30, "@2", title),
                           node("senderName-5", 51, 14, "@0.2.2", author, "text", visible=visible),
                           *extra, message=checks.LAST, previous=previous)

        other = node("senderName-4", 1, 14, "@0.1.2", "Station 1", "text")
        for driver in (live.Desktop, live.Mac):
            with self.subTest(driver=driver):
                self.check_forward(driver, saved())
                self.check_forward(driver, saved(previous="Probe 130"), saved())
                self.check_forward(driver, saved(visible=False), saved())
                self.check_forward(driver, saved(previous=checks.LAST), saved())
            for reason, bad in [
                ("typed copy", saved(other, visible=False)),
                ("wrong sender", saved(other, author="Station 2")),
                ("stale history", saved(previous="Probe 130")),
                ("wrong chat", saved(title="Stress Lab")),
                ("duplicate", saved(previous=checks.LAST)),
                ("later row", saved(node("m6", 100, 50, "@0.3"), node("", 108, 15, "@0.3.1", "other", "text"))),
            ]:
                with self.subTest(driver=driver, reason=reason), self.assertRaises(live.Failure):
                    self.check_forward(driver, bad)

    def test_toolbar_action_excludes_menu_and_alert_text(self):
        p = history(node("k8.delete", 10, 25, "@2", "Delete", "button"),
                    node("menu.0", 10, 25, "@3", "Delete", "button"),
                    node("", 10, 25, "@4.1", "Delete", "text"))
        self.assertEqual(checks.selection_action(p, "Delete").id, "k8.delete")

    def test_seed_has_a_local_image_and_video_and_a_distinct_last_message(self):
        rows = checks.history()
        self.assertEqual(len(rows), checks.COUNT)
        self.assertEqual(rows[-1]["text"], checks.LAST)
        for number, kind in ((127, "videos"), (129, "photos")):
            self.assertEqual(rows[number - 1]["kind"], kind)
            self.assertGreaterEqual(number * 37 % 100, 72)

    def check_switch(self, *, bad_stop=None, wrong_probe=False, arrival=False, sent=False, topics=False):
        def page(lab, text, comments):
            controls = [node("title|title", 0, 30, "@0", "Stress Lab" if lab else "Stress Channel"),
                        node("editable-content", 108, 40, "@1") if lab else node("action", 108, 40, "@1", "Mute")]
            items = [node("m5", 0, 100, "@0.1"), node("", 8, 15, "@0.1.1", text, "text"),
                     node("composer.bounds", 108, 40, "@1")]
            if comments:
                items.append(node("comments-5", 58, 42, "@0.1.2"))
            return dict(loom=[dict(elements=items), dict(elements=controls)])

        probe = "Probe 1" if arrival else checks.LAST
        text = "plain" if sent else "staysafe" if arrival else probe
        d = live.Driver(None, None)
        d.page = live.Page(page(True, text, False))
        d.wait = lambda delay: None
        if arrival:
            d.channel_probe = probe
            d.lab_tail = lambda p: p.messages("staysafe")
        if sent:
            d.native = True
            d.tree = lambda: page(True, text, False)
            with self.assertRaisesRegex(live.Failure, "no field-to-row flight"):
                checks.landed(d, lambda p: p.messages("plain"), "text")
        visits, reads, back = [], [], []

        def press(name):
            if name == "header-back":
                back.append(name)
            else:
                visits.append(name)

        def tree():
            stop = len(visits)
            lab = visits[-1] == checks.LAB
            reads.append(stop)
            if stop == bad_stop and wrong_probe:
                return page(lab, "Probe 92", not lab)
            if stop == bad_stop or reads.count(stop) == 1:
                return page(lab, probe if lab else text, lab)
            raw = page(lab, text if lab else probe, not lab)
            if topics and stop == 2 and reads.count(stop) > 2:
                controls = raw["loom"][1]["elements"]
                controls.append(node(checks.CHANNEL, 160, 70, "@2"))
                if len(back) < 2:
                    controls.extend([node("header-back", 50, 30, "@3"), node("header-forum", 0, 50, "@4")])
            return raw

        d.press = press
        d.tree = tree
        with patch.object(live, "time") as clock:
            clock.monotonic.side_effect = range(30)
            checks.switch(d)
        if bad_stop is None:
            self.assertTrue(all(reads.count(i) >= 2 for i in range(1, 5)))
        self.assertEqual(visits, [checks.CHANNEL, checks.LAB] * 2)
        self.assertEqual(len(back), 2 if topics else 0)

    def test_switch_rejects_stale_histories_at_each_stop(self):
        for stop in range(1, 5):
            for wrong_probe in (False, True):
                with self.subTest(stop=stop, wrong_probe=wrong_probe), self.assertRaises(live.Failure):
                    self.check_switch(bad_stop=stop, wrong_probe=wrong_probe)

    def test_switch_waits_for_rows_after_the_header_changes(self):
        self.check_switch()
        self.check_switch(arrival=True)
        self.check_switch(sent=True)

    def test_switch_handles_topics_opening_after_the_lab_rows(self):
        self.check_switch(topics=True)

    def check_viewer(self, kind, number, captions, *, native=False, toolbar=False):
        chat = dict(elements=[
            node("m5", 0, 200, "@0.1"),
            node("", 0, 169, "@0.1.0", kind="image" if kind == "photo" else "media"),
            node("", 175, 20, "@0.1.1", f"Probe {number}", "text"),
            node("composer.bounds", 208, 40, "@1"),
        ])
        driver = Mock(page=live.Page(dict(loom=[chat])), native=native)
        driver.expect.return_value = driver.page
        frames = iter(captions)

        def viewer():
            if driver.close_viewer.called:
                return None if native else driver.page
            text = next(frames, captions[-1])
            panel = dict(elements=[
                node("captionBox", 0, 40, "@0.0", visible=not toolbar or bool(text)),
                node("captionScroll", 0, 40, "@0.1", kind="scroll", visible=bool(text)),
                node("caption.7", 8, 20, "@0.1.1", text, "text", visible=bool(text)),
            ])
            if toolbar:
                panel["elements"].extend([node("navigation", 0, 400, "@1"), node("background", 300, 100, "@2")])
            return live.Page(dict(loom=[panel] if native else [chat, panel]))

        driver.viewer.side_effect = viewer
        with patch.object(checks, "time") as clock:
            clock.monotonic.side_effect = range(10)
            checks.view_media(driver, kind, number)
        driver.close_viewer.assert_called_once_with()
        if toolbar:
            hovers = [c.args[0].id for c in driver.press.call_args_list if c.args[1:] == ("hover",)]
            self.assertEqual(hovers, [] if native else ["background"])

    def test_desktop_gallery_reveals_the_caption_over_the_toolbar(self):
        for native in (False, True):
            self.check_viewer("photo", 129, ["", "Probe 129"], native=native, toolbar=True)

    def test_gallery_does_not_read_the_probe_from_the_chat_behind_it(self):
        for kind, number in (("photo", 129), ("video", 127)):
            for caption in ("Probe 128", ""):
                with self.subTest(kind=kind, caption=caption), self.assertRaisesRegex(live.Failure, f"Probe {number}"):
                    self.check_viewer(kind, number, [caption])

    def test_gallery_waits_for_its_own_caption(self):
        self.check_viewer("photo", 129, ["Probe 129"])
        self.check_viewer("video", 127, ["", "Probe 127"], native=True)

    def check_switch(self, *, bad_stop=None, wrong_probe=False, arrival=False, sent=False, topics=False, native=False):
        def page(lab, text, comments):
            controls = [node("title|title", 0, 30, "@0", "Stress Lab" if lab else "Stress Channel"),
                        node("editable-content", 108, 40, "@1") if lab else node("action", 108, 40, "@1", "Mute")]
            items = [node("m5", 0, 100, "@0.1"), node("", 8, 15, "@0.1.1", text, "text"),
                     node("composer.bounds", 108, 40, "@1")]
            if comments:
                items.append(node("comments-5", 58, 42, "@0.1.2"))
            return dict(loom=[dict(elements=items), dict(elements=controls)])

        probe = "Probe 1" if arrival else checks.LAST
        text = "plain" if sent else "staysafe" if arrival else probe
        d = live.Driver(None, None)
        d.native = native
        d.page = live.Page(page(True, text, False))
        d.wait = lambda delay: None
        if arrival:
            d.channel_probe = probe
            d.lab_tail = lambda p: p.messages("staysafe")
        if sent:
            d.native = True
            d.tree = lambda: page(True, text, False)
            with self.assertRaisesRegex(live.Failure, "no field-to-row flight"):
                checks.landed(d, lambda p: p.messages("plain"), "text")
        visits, reads, back = [], [], []
        hover = []

        def press(name, gesture="press"):
            if name == "header-back":
                back.append(name)
            elif gesture == "hover":
                self.assertFalse(d.native)
                self.assertEqual(name, checks.CHANNEL)
                hover.append(len(reads))
            else:
                if topics and len(visits) == 2 and not d.native:
                    self.assertTrue(hover and len(reads) >= hover[-1] + 2, "channel still covered by topics")
                visits.append(name)

        def tree():
            stop = len(visits)
            lab = visits[-1] == checks.LAB
            reads.append(stop)
            if stop == bad_stop and wrong_probe:
                return page(lab, "Probe 92", not lab)
            if stop == bad_stop or reads.count(stop) == 1:
                return page(lab, probe if lab else text, lab)
            raw = page(lab, text if lab else probe, not lab)
            if topics and stop == 2 and reads.count(stop) > 2:
                controls = raw["loom"][1]["elements"]
                controls.append(node(checks.CHANNEL, 160, 70, "@2"))
                if len(back) < 2:
                    controls.extend([node("header-back", 50, 30, "@3"), node("header-forum", 0, 50, "@4")])
                elif hover:
                    path = "@2.0" if len(reads) >= hover[-1] + 2 else "@3.0"
                    controls.append(node("", 170, 20, path, probe, "text", hovered=True))
            return raw

        d.press = press
        d.tree = tree
        with patch.object(live, "time") as clock:
            clock.monotonic.side_effect = range(30)
            checks.switch(d)
        if bad_stop is None:
            self.assertTrue(all(reads.count(i) >= 2 for i in range(1, 5)))
        self.assertEqual(visits, [checks.CHANNEL, checks.LAB] * 2)
        self.assertEqual(len(back), 2 if topics else 0)

    def test_switch_rejects_stale_histories_at_each_stop(self):
        for stop in range(1, 5):
            for wrong_probe in (False, True):
                with self.subTest(stop=stop, wrong_probe=wrong_probe), self.assertRaises(live.Failure):
                    self.check_switch(bad_stop=stop, wrong_probe=wrong_probe)

    def test_switch_waits_for_rows_after_the_header_changes(self):
        self.check_switch()
        self.check_switch(arrival=True)
        self.check_switch(sent=True)

    def test_switch_handles_topics_opening_after_the_lab_rows(self):
        self.check_switch(topics=True)
        self.check_switch(topics=True, native=True)
