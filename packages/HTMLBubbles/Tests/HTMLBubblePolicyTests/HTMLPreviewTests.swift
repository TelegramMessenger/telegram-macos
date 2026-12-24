import HTMLBubblePolicy
import XCTest

final class HTMLPreviewTests: XCTestCase {
    func testPreviewUsesBoundedMarkupHints() {
        let html = "<!--prelude--><style>.sample { display: none }</style><div CLASS='open widget' data-width=320 data-height='210' data-morph>First &amp; <b>second</b></div>"
        XCTAssertTrue(HTMLPreview(html).isWidget)
        XCTAssertEqual(HTMLPreview(html).plainText, "First & second")
        XCTAssertTrue(HTMLPreview("<!DOCTYPE html><div class='widget'>").isWidget)
        XCTAssertTrue(HTMLPreview("<!doctype html><style>.x{}</style><div CLASS='open widget'>").isWidget)
        XCTAssertFalse(HTMLPreview("<div class=widget>").isWidget)
        XCTAssertFalse(HTMLPreview("<div title='class=widget'>").isWidget)
        XCTAssertFalse(HTMLPreview("<!--unfinished").hasMarkup)
    }

    func testMarkupIsFoundOnlyInCompleteTags() {
        for text in ["", "<", "plain", "a < b > c", "<3>", "<div", "<div class='widget'", "</p", "<!--", "<!-->", "&lt;b&gt;"] {
            XCTAssertFalse(HTMLPreview(text).hasMarkup, text)
        }
        for text in ["<b>", "</b>", "<br/>", "<!doctype html>", "<!---->", "<!--a-->", "1 < 2 <i>", "<div <b>"] {
            XCTAssertTrue(HTMLPreview(text).hasMarkup, text)
        }
    }

    func testUnclosedMarkupStaysText() {
        XCTAssertEqual(HTMLPreview("one <b>two</b> <i three").plainText, "one two <i three")
        XCTAssertEqual(HTMLPreview("one <b <i>two").plainText, "one <b two")
        XCTAssertEqual(HTMLPreview("one <a title='two>three").plainText, "one <a title='two>three")
        XCTAssertEqual(HTMLPreview("one <a title=\"it's > two\">three").plainText, "one three")
        XCTAssertEqual(HTMLPreview("one <!-- two <b>three</b>").plainText, "one <!-- two <b>three</b>")
        XCTAssertEqual(HTMLPreview("one <!-- > ' -- <b> -->two").plainText, "one two")
        XCTAssertFalse(HTMLPreview("<div class='widget>").isWidget)
        XCTAssertFalse(HTMLPreview("<!-- <div class='widget'>").isWidget)
    }

    func testScriptAndStyleTextIsSkipped() {
        XCTAssertEqual(HTMLPreview("one<SCRIPT>if (a < b) '</b>'</Script >two<style>p{}</style>three").plainText, "one two three")
        XCTAssertEqual(HTMLPreview("one<script>a</scripts>b</script x>c</script\n>two").plainText, "one two")
        XCTAssertEqual(HTMLPreview("one<script>two").plainText, "one")
        XCTAssertEqual(HTMLPreview("one<style>two</style").plainText, "one")
    }

    func testTextKeepsUnicodeAndDecodesEntitiesOnce() {
        XCTAssertEqual(HTMLPreview("  <p>\u{1F600}&nbsp;Բարև</p>\n\t<p>&lt;b&gt; &quot;&#39;&copy;</p>").plainText, "\u{1F600} Բարև <b> \"'&copy;")
        XCTAssertEqual(HTMLPreview("&amp;lt;b&amp;gt;").plainText, "&lt;b&gt;")
        XCTAssertEqual(HTMLPreview(" \n<p> </p>").plainText, "")
    }

    func testWidgetNeedsAQuotedClassOnTheFirstElement() {
        for html in [" \n<section class=\"widget\">", "<div id=a class = 'x\nWIDGET y'>", "<script>x</script><div class='widget'>", "<p class='widget'/>"] {
            XCTAssertTrue(HTMLPreview(html).isWidget, html)
        }
        for html in ["", "text<div class='widget'>", "</p><div class='widget'>", "<div><p class='widget'>", "<div class='widgets my-widget'>",
                     "<div class='a' class='widget'>", "<div id=a/class='widget'>", "<div class>", "<div class=>", "<style class='widget'></style>"] {
            XCTAssertFalse(HTMLPreview(html).isWidget, html)
        }
        XCTAssertTrue(HTMLPreview("<div class='widget" + String(repeating: " ", count: 4090) + "'>").isWidget)
        XCTAssertFalse(HTMLPreview("<div class='widget" + String(repeating: " ", count: 4091) + "'>").isWidget)
    }

    func testOnlyTheFirstFourMegabytesAreRead() {
        let limit = 4 * 1024 * 1024
        XCTAssertTrue(HTMLPreview(String(repeating: "x", count: limit - 3) + "<b>").hasMarkup)
        XCTAssertFalse(HTMLPreview(String(repeating: "x", count: limit - 2) + "<b>").hasMarkup)
        let comment = "<!--" + String(repeating: "x", count: limit - 11) + "-->"
        XCTAssertEqual(HTMLPreview(comment + "text and more").plainText, "text")
    }
}
