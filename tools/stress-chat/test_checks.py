import unittest
from types import SimpleNamespace
from unittest.mock import Mock, patch

import checks
import live


def node(name, y, height, path, text="", kind="zstack", **attrs):
    return dict(id=name, path=path, frame=[0, y, 300, height], text=text, kind=kind, **attrs)


def history(*extra, offset=0, field=108, flights=None, message="plain"):
    items = [
        node("m4", 0, 50, "@0.1"),
        node("", 8, 15, "@0.1.1", "Probe 130", "text"),
        node("m5", 50, 50, "@0.2"),
        node("", 65, 15, "@0.2.1", message, "text"),
        node("composer.bounds", field, 40, "@1"),
        *extra,
    ]
    return live.Page(dict(offset=offset, flights=flights or {}, loom=[dict(elements=items),
                     dict(elements=[node("", 0, 14, "@0.2.1", message, "text")], origin=[40, 10])]))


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

    def check_viewer(self, kind, number, captions, *, native=False):
        chat = dict(elements=[
            node("m5", 0, 200, "@0.1"),
            node("", 0, 169, "@0.1.0", kind="image" if kind == "photo" else "media"),
            node("", 175, 20, "@0.1.1", f"Probe {number}", "text"),
            node("composer.bounds", 208, 40, "@1"),
        ])
        driver = Mock(page=live.Page(dict(loom=[chat])))
        driver.expect.return_value = driver.page
        frames = iter(captions)

        def viewer():
            if driver.close_viewer.called:
                return None if native else driver.page
            text = next(frames, captions[-1])
            panel = dict(elements=[
                node("captionBox", 0, 40, "@0.0"),
                node("captionScroll", 0, 40, "@0.1", kind="scroll", visible=bool(text)),
                node("caption.7", 8, 20, "@0.1.1", text, "text", visible=bool(text)),
            ])
            return live.Page(dict(loom=[panel] if native else [chat, panel]))

        driver.viewer.side_effect = viewer
        with patch.object(checks, "time") as clock:
            clock.monotonic.side_effect = range(10)
            checks.view_media(driver, kind, number)
        driver.close_viewer.assert_called_once_with()

    def test_gallery_does_not_read_the_probe_from_the_chat_behind_it(self):
        for kind, number in (("photo", 129), ("video", 127)):
            for caption in ("Probe 128", ""):
                with self.subTest(kind=kind, caption=caption), self.assertRaisesRegex(live.Failure, f"Probe {number}"):
                    self.check_viewer(kind, number, [caption])

    def test_gallery_waits_for_its_own_caption(self):
        self.check_viewer("photo", 129, ["Probe 129"])
        self.check_viewer("video", 127, ["", "Probe 127"], native=True)
