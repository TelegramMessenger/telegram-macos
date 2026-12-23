from pathlib import Path, PureWindowsPath
import runpy
import unittest

tool = runpy.run_path(str(Path(__file__).with_name("convert")))
lint = tool["lint"]


def rewrite(text, imported=(), fonts=None):
    doc = lint["Document"]("screen.loom", text, lint["parse_text"](text), None)
    return tool["convert"](doc, imported, fonts)[0]


class ConvertTests(unittest.TestCase):
    def test_explicit_windows_screen_uses_the_git_document_key(self):
        root = PureWindowsPath("C:/repo")
        key = "packages/Example/Sources/Example/Loom/home.loom"
        self.assertEqual(tool["screen_key"](root / key, root), key)
        self.assertIsNone(tool["screen_key"](root.parent / key, root))

    def test_telegram_point_sizes_follow_role_and_ink(self):
        fonts = tool["telegram_fonts"]()
        for raw, role in [
            ('size: 13', 'secondary'),
            ('size: 11.5', 'caption'),
            ('size: 14, weight: "regular"', 'rowValue'),
            ('size: 14, weight: .medium', 'title, tone: .secondary'),
            ('size: 12, weight: .medium', 'calloutStrong, tone: .secondary'),
            ('size: 20, weight: .bold', 'display, tone: .secondary'),
        ]:
            source = f'Text(l10n("k", f(a, b))).font({raw}).color(.secondary).lineLimit(2).id("title")'
            target = f'Label(text: l10n("k", f(a, b)), role: .{role}).lineLimit(2).id("title")'
            self.assertEqual(rewrite(source), source)
            self.assertEqual(rewrite(source, fonts=fonts), target)
            self.assertEqual(rewrite(target, fonts=fonts), target)

    def test_telegram_point_sizes_skip_uncertain_styles(self):
        fonts = tool["telegram_fonts"]()
        for style in [
            'size: 13.1', 'size: 12, weight: weight', 'size: 13, weight: .bold',
            'size: width', 'size: 14, design: .rounded', 'size: 15', 'size: 14 + 1', 'size: 13, weight: .semibold',
        ]:
            text = f'Text(value).font({style}).color(.text)'
            self.assertEqual(rewrite(text, fonts=fonts), text)
        for tail in [
            '.fontWeight(.medium)', '.accessibility(role: "none")', '.markdown()',
            '.onTap { emit("tap") }', '.onLink { navigate.link(url) }', '.bold()',
        ]:
            text = 'Text(value).font(size: 13).color(.text)' + tail
            self.assertEqual(rewrite(text, fonts=fonts), text)
        text = 'Text(value).font(size: 13).color(.text)'
        self.assertEqual(rewrite(text, {"Label"}, fonts), text)
        warning = 'Text(l10n("NewSessionReview.Item.Text", row.device, row.location)).font(size: 13).color(.secondary)'
        self.assertEqual(rewrite(warning, fonts=fonts), warning)

    def test_nested_arguments_and_layout(self):
        source = 'Text(l10n("k", f(a, b))).font(.body).color(.listGray).lineLimit(2).id("title")'
        target = 'Label(text: l10n("k", f(a, b)), role: .primary, tone: .muted).lineLimit(2).id("title")'
        self.assertEqual(rewrite(source), target)
        self.assertEqual(rewrite(target), target)

    def test_weight_and_multiple_views(self):
        source = 'VStack { Text(a).font("row").fontWeight(.medium).color(.text); Divider().color("separator@0.5") }'
        target = 'VStack { Label(text: a, role: .title); Separator(role: .subtle) }'
        self.assertEqual(rewrite(source), target)
        self.assertEqual(rewrite('Divider().padding(h: 5)'), 'Separator().padding(h: 5)')

    def test_circle_avatar_preserves_layout_and_accessibility(self):
        suffix = '.margin(trailing: 5).accessibility("", role: "none").id("avatar.from")'
        for argument, size, radius in [
            ("avatars[0]", "45", "22.5"),
            ("info.peer.avatar", "size", "size / 2"),
            ("row.leftAvatar", "20", "10"),
            ('"peer:" + story.peerId', "15", "7.5"),
        ]:
            with self.subTest(argument=argument):
                source = (f'Image({argument}).frame(width: {size}, height: {size})\n'
                          f'    .cornerRadius({radius}).clip()' + suffix)
                target = f'Avatar(image: {argument}, size: {size}, shape: .circle)' + suffix
                self.assertEqual(rewrite(source), target)
                self.assertEqual(rewrite(target), target)
                self.assertEqual(rewrite(source, {"Avatar"}), source)

    def test_only_explicit_avatar_circles(self):
        circle = '.frame(width: 40, height: 40).cornerRadius(20).clip()'
        for text in [
            'Image(artwork)' + circle,
            'Image("avatarPattern:" + id)' + circle,
            'Image(avatar).contentMode("fit")' + circle,
            'Image(avatar)' + circle + '.onTap { emit("open") }',
            'Image(avatar)' + circle + '.frame(width: 60)',
            'Image(avatar).frame(width: 40, height: 41).cornerRadius(20).clip()',
            'Image(avatar).frame(width: 40, height: 40).cornerRadius(999).clip()',
            'Image(avatar).frame(width: 40, height: 40).cornerRadius(20, curve: "continuous").clip()',
            'Image(avatar).frame(width: size, height: size).cornerRadius(side / 2).clip()',
            'Image(avatar).frame(width: 40, height: 40).cornerRadius(20)',
            'Image(avatar).frame(width: 40, height: 40).cornerRadius(20).clip(enabled)',
        ]:
            with self.subTest(text=text):
                self.assertEqual(rewrite(text), text)

    def test_skip_non_equivalent_and_ambiguous_calls(self):
        for text in [
            'Text(spans: runs).font(.body).color(.text)',
            'Text(value).font(.body).color(dynamic)',
            'Text(value).font(.body).color(.text).color(.secondary)',
            'Text(value).font(.body).color(.text).accessibility(role: "none")',
            'Text(value).font(.body).color(.text).markdown()',
            'Text(value).font(.body).color(.text).onTap { emit("open") }',
            'Text(value).font(size: 13).color(.text)',
            'Text(value).font(.body).fontWeight(weight).color(.text)',
            'Text(value).font(.body).color(.text).frame(width: 4).bold()',
            'Text(value) /* keep */ .font(.body).color(.text)',
            'Divider().background(.accent)',
            'Divider().color(palette.ink)',
            'Image("icon.foo").tint(.accent)',
            'Text("Divider()") // Divider()',
        ]:
            with self.subTest(text=text):
                self.assertEqual(rewrite(text), text)

    def test_shadows_and_parse_failure(self):
        text = 'component Label(text) { Text(text).font(.body).color(.text) }'
        self.assertEqual(rewrite(text), text)
        self.assertEqual(rewrite('Divider()', {'Separator'}), 'Divider()')
        doc = lint["Document"]("broken.loom", "Divider() {", None, ValueError())
        self.assertEqual(tool["convert"](doc), (doc.text, []))

    def test_contract_roles_match_prelude(self):
        prelude = lint["read_prelude"](tool["ROOT"])
        contracts = lint["load_contracts"](tool["ROOT"])
        self.assertIn("circle", contracts["Avatar"]["allowedValues"]["shape"])
        self.assertIn('Image(image).frame(width: size, height: size).cornerRadius(shape == "circle" ? size / 2 : 0).clip()', prelude)
        allowed = contracts["Label"]["allowedValues"]
        for (font, weight), inks in tool["LABELS"].items():
            for ink, role in inks.items():
                self.assertIn(role, allowed["role"])
                extra = f', "weight": "{weight}"' if weight else ''
                self.assertIn(f'"{role}": ["font": "{font}"{extra}, "ink": "{ink}"]', prelude)
        for table, values in [(tool["TONES"], allowed["tone"]),
                              (tool["SEPARATORS"], contracts["Separator"]["allowedValues"]["role"])]:
            for ink, token in table.items():
                self.assertIn(token, values)
                self.assertIn(f'"{token}": "{ink}"', prelude)
