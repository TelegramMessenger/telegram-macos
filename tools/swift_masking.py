#!/usr/bin/env python3
import re


CODE_MARKER = re.compile(r'[/#"]')
BARE_REGEX = re.compile(r"/(?![\s*/])(?:\\[^\n]|[^/\\\n])+(?<!\s)/")


class Masker:
    def __init__(self, mask_comments=True):
        self.mask_comments = mask_comments
        self.stack = []

    def feed(self, text):
        chars = list(text)
        index = 0
        while index < len(text):
            if not self.stack:
                marker = CODE_MARKER.search(text, index)
                if marker is None:
                    break
                index = marker.start()
            kind = self.stack[-1][0] if self.stack else "code"
            if kind == "string":
                index = self._string(text, index, chars)
            elif kind == "regex":
                index = self._regex(text, index, chars)
            elif kind == "block":
                index = self._block(text, index, chars)
            elif kind == "line":
                index = self._line(text, index, chars)
            else:
                index = self._code(text, index, chars)
        if self.stack and self.stack[-1][0] == "line":
            self.stack.pop()
        return "".join(chars)

    def _code(self, text, index, chars):
        if text.startswith("//", index):
            self.stack.append(["line", self._comments_masked()])
            self._comment(chars, index, index + 2, self.stack[-1][1])
            return index + 2
        if text.startswith("/*", index):
            self.stack.append(["block", 1, self._comments_masked()])
            self._comment(chars, index, index + 2, self.stack[-1][2])
            return index + 2
        char = text[index]
        if char == "/":
            before = index
            while before and text[before - 1] in " \t":
                before -= 1
            return_start = before - len("return")
            after_return = return_start >= 0 and text.startswith("return", return_start) and (
                return_start == 0 or text[return_start - 1] in " \t\n{;:"
            )
            after_ternary = before >= 2 and text[before - 1] == "?" and text[before - 2].isspace()
            if not before or text[before - 1] in "\n=(:,[{" or after_return or after_ternary:
                literal = BARE_REGEX.match(text, index)
                if literal:
                    self._blank(chars, index, literal.end())
                    return literal.end()
        if char == '"':
            return self._open_string(text, index, chars, 0)
        if char == "#":
            hashes = self._hashes(text, index)
            following = index + hashes
            if following < len(text) and text[following] == '"':
                return self._open_string(text, index, chars, hashes)
            if following < len(text) and text[following] == "/":
                self._blank(chars, index, following + 1)
                self.stack.append(["regex", hashes])
                return following + 1
            return following
        if self.stack and self.stack[-1][0] == "interpolation":
            if char == "(":
                self.stack[-1][1] += 1
            elif char == ")" and self.stack[-1][1]:
                self.stack[-1][1] -= 1
            elif char == ")":
                self.stack.pop()
        return index + 1

    def _open_string(self, text, index, chars, hashes):
        quote = index + hashes
        multiline = text.startswith('"""', quote)
        length = 3 if multiline else 1
        self._blank(chars, index, quote + length)
        self.stack.append(["string", hashes, multiline])
        return quote + length

    def _string(self, text, index, chars):
        frame = self.stack[-1]
        hashes, multiline = frame[1], frame[2]
        if text[index] == "\\":
            escape = index + 1
            marks = self._hashes(text, escape)
            if marks == hashes:
                closing = escape + marks
                if closing < len(text) and text[closing] == "(":
                    self._blank(chars, index, closing + 1)
                    self.stack.append(["interpolation", 0])
                    return closing + 1
                self._blank(chars, index, closing + 1)
                return closing + 1
            self._blank(chars, index, index + 1)
            return index + 1
        if multiline and text.startswith('"""', index):
            closing = index + 3
            if text[closing:closing + hashes] == "#" * hashes:
                self._blank(chars, index, closing + hashes)
                self.stack.pop()
                return closing + hashes
        elif not multiline and text[index] == '"':
            closing = index + 1
            if text[closing:closing + hashes] == "#" * hashes:
                self._blank(chars, index, closing + hashes)
                self.stack.pop()
                return closing + hashes
        self._blank(chars, index, index + 1)
        return index + 1

    def _regex(self, text, index, chars):
        hashes = self.stack[-1][1]
        if text[index] == "\\":
            self._blank(chars, index, index + 2)
            return index + 2
        if text[index] == "/" and text[index + 1:index + 1 + hashes] == "#" * hashes:
            self._blank(chars, index, index + 1 + hashes)
            self.stack.pop()
            return index + 1 + hashes
        self._blank(chars, index, index + 1)
        return index + 1

    def _block(self, text, index, chars):
        masked = self.stack[-1][2]
        if text.startswith("/*", index):
            self.stack[-1][1] += 1
            self._comment(chars, index, index + 2, masked)
            return index + 2
        if text.startswith("*/", index):
            self._comment(chars, index, index + 2, masked)
            self.stack[-1][1] -= 1
            if not self.stack[-1][1]:
                self.stack.pop()
            return index + 2
        if masked and text[index] != "\n":
            chars[index] = " "
        return index + 1

    def _line(self, text, index, chars):
        if text[index] == "\n":
            self.stack.pop()
            return index + 1
        if self.stack[-1][1]:
            chars[index] = " "
        return index + 1

    def _comments_masked(self):
        return self.mask_comments or bool(self.stack and self.stack[-1][0] == "interpolation")

    def _comment(self, chars, start, end, masked):
        if masked:
            self._blank(chars, start, end)

    @staticmethod
    def _hashes(text, index):
        start = index
        while index < len(text) and text[index] == "#":
            index += 1
        return index - start

    @staticmethod
    def _blank(chars, start, end):
        for position in range(start, min(end, len(chars))):
            if chars[position] != "\n":
                chars[position] = " "


def mask_source(text, mask_comments=True):
    return Masker(mask_comments).feed(text)
