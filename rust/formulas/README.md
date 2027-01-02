# telegram-formulas

Reads formulas written as in TeX and lays them out. A string goes in, one flat list of glyphs, texts and lines comes out, with the same numbers as in Swift.

`read` is the reader of messages, `read_for_authoring` refuses a line break that would not be drawn. Every list of atoms lives in one arena, the names and signs in one string.

`Font::read` takes the file of the font once and keeps the sizes of its glyphs and its table of mathematics. `Font::read_with_control_boxes` measures as CoreText does: the box of a glyph also holds the control points of its curves, and widths are added in points. The app uses it on the Mac, where the letters are drawn by CoreText. `render` reads a formula and places it in one size:

- `drawing` has the width, ascent and descent, the size of the picture in points and the shapes in the order of drawing. It is missing when there is nothing to draw or the picture would be too large.
- A shape is a line, a text or a sign, such as a bracket. A text is a range in `text` and in `letters`, each letter is as far to the right as the letters before it are wide. A sign is a range in `pieces`, a tall one has several above each other. So the whole answer is a few buffers without a tree.
- `text_places` has one entry for each text: the place of its list and its place in this list. Their sum is the place of the text.
- Letters give their width in units of the font, everything else is in points, with `y` upwards from the lower edge.
- `foreign` lists the texts with letters that the font lacks. A system that draws them in another font measures them and calls `render` again with these sizes, in the same order. Without them, the empty box of the font is used.

The app calls the crate through `rust/app/src/formulas.rs`. The limits are the ones of the Swift version: 64 levels of nesting, 100,000 cells in a table, a picture of 8,192 points in width and height and 4 million square points. The reader allows up to 16 MiB of text, 262,144 atoms and 262,144 cells across all tables. The font is limited to 1 MiB. The app accepts at most 65,536 marks and 16 MiB per drawing.

## Commands that Swift lacks

These were refused before, so a formula with one of them was shown as its source. Every formula that Swift reads keeps its atoms and its layout, with the differences below.

- `\underbrace` and `\overbrace`, with a note as `_{..}` or `^{..}`.
- `\middle` between `\left` and `\right`, as tall as both.
- Plain TeX `\matrix{..}` and `\pmatrix{..}` with `&` between columns and `\cr` or `\\` between rows. An empty row after the last `\cr` is not drawn.
- `\not` before a letter, a sign without a negated form or a group draws a slash over it. Narrow spaces and `~` between them are skipped, as in `\not\!\!D`. A relation in braces, as in `\not{=}`, becomes its negated sign.
- `\hline` at the start of a row of an environment and after its last row. `\toprule`, `\midrule` and `\bottomrule` of booktabs draw the same rule.
- A `\\` or `\cr` before `\end{..}` ends the last row and adds no empty one, as in TeX and KaTeX. Swift drew the empty row, and `compare.py` counts these formulas apart.
- `dcases`, `rcases` and `drcases`.
- The bars in the column letters of an `array`, such as `{cc|c}` or `{|c||c|}`, draw vertical rules. Swift read them and drew nothing.
- `\llbracket`, `\rrbracket` and the corners such as `\ulcorner` also stand without `\left` and `\right`. `\vcentcolon` is a colon, `\Bbb` reads like `\mathbb` and `\pod` is `\pmod` without the word mod. The bars and these names change 74 of the 42,595 entries in `tests/layout.hashes` and 173 of the 30,753 in `tests/reading.hashes`.
- `\mbox` reads like `\text`, and `\pmb` like `\boldsymbol`. `\mathord`, `\mathbin`, `\mathrel`, `\mathopen`, `\mathclose`, `\mathpunct` and `\mathinner` give their argument that spacing class. As in TeX, a `\mathbin` at the start, after a relation or before one is spaced as an ordinary sign. `\mathstrut` is as tall as a parenthesis and has no width. `\checkmark`, `\digamma` and the Greek capitals that look like Latin letters, such as `\Alpha` and `\Chi`, draw their letter.
- The music signs `\flat`, `\natural` and `\sharp` and the card signs `\clubsuit`, `\diamondsuit`, `\heartsuit` and `\spadesuit`. A sign that the font lacks is drawn by the system, as a pasted one is.
- `\enskip` is as wide as `\enspace`. `\negmedspace` and `\negthickspace` step back like a negative `\mkern` of 4 and 5 mu.
- In a definition, `:=`, `\vcentcolon=` and `=:` have relation spacing around the pair, not between its signs. `\pmod` and `\pod` leave 18 mu before the parenthesis in display style and 8 mu otherwise. Before a binary sign or a relation, `\dots` uses centred dots; commas keep the low dots.
- Names used in formulas copied from MediaWiki, such as `\N`, `\isin`, `\rarr`, `\sdot`, `\lang`, `\real`, `\infin` and `\alef`, follow the texvc aliases in KaTeX. The new names and spacing change 78 readings and 118 layouts in the recorded tests.
- `\hbox` reads like `\mbox`. A size such as `to 2em` is not read, as in KaTeX.
- `gathered` centers successive equations in one column. Rows use display style even inside an inline formula and get the same extra spacing as `gather`. `compare.py` gives the old Swift reference the same rule.
- `\argmin`, `\argmax`, `\injlim` and `\projlim` use upright words separated by one sixth of an em. `\mathop` keeps the formula in its argument, and `\operatornamewithlimits` reads like `\operatorname*`. Named operators such as `\lim` stack their default limits in display style. An explicit `\limits` stacks scripts in inline style too. `\plim` has explicit limits by default, and `\varlimsup` and `\varliminf` draw the bar above or below `lim`.
- Text commands such as `\textsterling`, `\textdegree`, `\textbackslash` and `\textemdash` and letter accents such as `\'{e}` are read inside `\text`. A control word consumes its following separator space. `\(...\)` inside text switches back to inline math for the delimited part.
- Size declarations from `\tiny` to `\Huge` use the KaTeX multipliers, from 0.5 to 2.488 of the formula size. A group restores the preceding size and font after its closing brace. The old font declarations `\it`, `\sf` and `\tt` also apply to the remainder of their group.
- The labeled arrows and long equals sign draw the matching Latin Modern Math glyph. They stretch the font's horizontal extender when a label is long, while keeping the glyph ends at their original scale. Optional labels go below the shaft and the required labels go above it.
- `displaymath`, `math`, `subequations` and `multlined` hold one column of lines like `equation` and `multline`. A `subequations` block can wrap `align` and the other environments. The position letter of an array, as in `\begin{array}[t]{cc}`, is read and not drawn.
- `\newcommand`, `\renewcommand`, `\providecommand`, `\def`, `\gdef`, `\let` and `\DeclareMathOperator` define commands of the formula. They are expanded in the text before it is read, within limits: 64 definitions, 4,096 bytes per body, 4,096 uses, 16 levels of macros in macros, 1 MiB of expanded text and 8 MiB of bytes looked at. `\def` parameters must be `#1` to `#9` in order, and a definition holds until the end of the formula, whatever groups surround it.
- `\celsius`, `\ohm`, `\micro`, `\perthousand` and `\euro` draw their sign, as `\degree` does.
- `\href`, `\class`, `\cssId`, `\style` and `\htmlClass` of MathJax and KaTeX draw only their last group. The first argument, a link or a style, is skipped up to its closing brace.
- Commands of the physics package that only stand for other commands are written out before the formula is read: `\abs`, `\norm`, `\qty` with `()`, `[]` or `||`, `\order`, `\expval`, `\comm`, `\acomm`, `\ketbra`, `\mel`, `\grad`, `\curl`, `\laplacian`, `\divergence`, and `\tr`, `\Tr`, `\rank`, `\erf`, `\Res` and `\PV` as operator names. A star after `\abs`, `\norm` and `\order` keeps the plain size. The rewriting is limited to 4,096 uses, 16 levels of nesting and 1 MiB of text.
- `\ev` and `\vev` of physics, and a second argument of `\expval`: `\ev{A}{\psi}` is the mean of `A` in the state `\psi`, `\vev{A}` the one in the vacuum. A star keeps the plain size.
- `\Bra`, `\Ket`, `\Braket`, `\set` and `\Set` of the braket package are written out the same way, as KaTeX defines them. In `\set` and `\Set` the first bar that is in no braces of its own separates the two parts, in `\Braket` every such bar does.
- `\nicefrac` and `\sfrac` draw a slanted fraction: the first part raised, a slash, the second part lowered.
- `\cancel`, `\bcancel` and `\xcancel`.
- `\phantom`, `\hphantom` and `\vphantom`.
- `\hspace`, `\mspace`, `\hskip`, `\mskip`, `\kern` and `\mkern` in `em`, `ex`, `mu`, `pt`, `bp`, `pc`, `mm`, `cm` and `in`. A point is a tenth of the size of the text, 100 em are the longest space.
- `\genfrac` with an empty rule thickness, which draws the ordinary rule, or a thickness of zero. Another thickness is still refused.
- `\allowbreak` permits a line break in TeX. The renderer skips the hint without adding space or ending the current line. `compare.py` applies the same rule to the old Swift reader.
- `\tag` stands two quads behind the formula. `\label`, `\nonumber` and `\notag` are read and draw nothing.
- `\mathscr` with the letters of `\mathcal`, and signs of the font such as `\varGamma`, `\coloneq`, `\oiint` and `\mapsfrom`.
- `\bold` selects the same upright bold letters and digits as `\mathbf`, as in KaTeX. `compare.py` adds the alias to the old Swift reference, and the recorded tests include vector formulas that used to be shown as source.

## Exponents and indices without a base

Swift counted the shift of an exponent or index twice when no letter stood before it. So the picture of `_2`, as in `CO$_2$`, ended in the middle of the digit, and the picture of `^2` was taller than the digit needs. The crate counts it once, and `compare.py` makes the same change in the old Swift. This changes 654 of the 42,515 entries in `tests/layout.hashes`, all with such an exponent or index.

## Greek letters

Swift dropped a Greek letter that was typed or pasted as itself, so `A=πr^2` lost its `π`. The crate reads `Α` to `Ω` and `α` to `ω` as variables, like `\pi`, and `compare.py` makes the same change in the old Swift. This changes 491 of the 42,515 entries in `tests/layout.hashes` and 1 of `tests/reading.hashes`, all with such a letter.

## Words in other letters

Swift placed each letter of `\text` on its own. So a system that shapes text saw single letters: Arabic was not joined, and Arabic and Hebrew stood from left to right. The crate places the whole text as one piece when the font lacks one of its letters. A text with only letters of the font is placed as before. `compare.py` makes the same change in the old Swift, as it does for the wide accents below.

## Exponents beside tall parts

Swift raised an exponent and lowered an index only beside a single large sign. Beside a bracket, a fraction, a root, a bar or a box they stayed at the height for a letter, so an exponent stood at the middle of a tall bracket. The crate follows `SuperscriptBaselineDropMax` and `SubscriptBaselineDropMin` of the font for every base that is not a text. The line of a root, a box and a crossing line keep the size of their own content and do not reach over the exponent. `compare.py` makes the same change in the old Swift. This changes 2,586 of the 42,515 entries in `tests/layout.hashes`.

## Wide accents

Swift looked up `circumflex` and `tilde` by name. Neither name is in Latin Modern Math, so both commands stretched an empty glyph. For `\widehat` and `\widetilde`, the crate and the Swift reference in `compare.py` now choose a horizontal variant of U+0302 or U+0303 from the MATH table by the width of the base. The combining glyph has no advance, so a narrow base gets the first variant with a width. The mark fits the base exactly, so the bitmap keeps both ends. This changes 595 of the 42,515 entries in `tests/layout.hashes`, all with one of these commands.

## Arrows above letters

Swift gave `\overrightarrow{v}` the width of the `v`, so the picture cut off both ends of a wider arrow, and in `u\overrightarrow{v}w` the arrow reached over the neighbours. Over a long base it stretched the whole arrow, with its head. As in amsmath, the crate takes the wider of the arrow and the base, centers the base and lengthens only the shaft of a long arrow. An exponent stands beside both, as high as beside a letter. The shaft is one stretched sign: made of repeated pieces, an arrow 2,000 points wide took more than 600 of them. Braces and labeled arrows are drawn the same way. A short one is built from parts too when that is narrower than the next ready sign, so `\xhookrightarrow{i}` at 20 points is 33 points wide instead of 41. This changes 1,387 of the 42,595 entries in `tests/layout.hashes`, all with one of the three arrows or a labeled one. `compare.py` leaves the three arrows out, and `tests/arrows_above.rs` checks them instead.

## Accents over accents

Swift placed an accent over another accent by the combining sign instead of the letter, so the dots of `\ddot{\vec{r}}` and the hat of `\hat{\bar{x}}` stood left of the letter, mostly outside the picture. The crate places them above the letter, and above the middle of several letters or an arrow. `compare.py` makes the same change in the old Swift. This changes 381 of the 42,595 entries in `tests/layout.hashes`, all with an accent in an accent.

## Signs past the edge

Swift made the picture as wide as the letters advance. A hat over a narrow letter, the tail of a `p` and the index of an integral reach further, so at the edge of a formula they were cut off: `\vec{i}` lost 2 points on each side at a size of 20 points. The crate adds the missing room to the picture, and only when a letter or a sign is cut by more than 0.05 points. Lines, such as a fraction bar or a frame, are not counted. Nothing moves inside the formula. `compare.py` makes the same change in the old Swift. This changes 592 of the 42,595 entries in `tests/layout.hashes`.

## Degrees of roots

Swift kept the place of a degree without the place of its root. So in `y=\sqrt[3]{x}` the 3 stood on the y, and only a root at the start of its list was right. The crate places the degree at its root, and `compare.py` makes the same change in the old Swift. This changes 73 of the 42,515 entries in `tests/layout.hashes`, all with a degree in a root that does not start its list.

Swift also drew a degree as large as the text under the root, and did not count its height, so the picture cut off the 3 of `\sqrt[3]{8}`. The crate draws a degree at half the size of the text around the root, which is the size TeX takes in the main line, and makes room for a tall one. `compare.py` makes the same change in the old Swift. This changes 422 of the 42,595 entries in `tests/layout.hashes`, all with a degree.

## Pasted maths signs

Swift left out a pasted character outside ASCII, so `x−1` was drawn as `x1` and `a×b` as `ab`. The crate draws a character that a command names (`×`, `≤`, `→`, `∑`), the minus sign `−`, superscript and subscript digits and `¼½¾`. A pasted `·` is read as `\cdot` and `∂` as `\partial`. `compare.py` makes the same change in the old Swift. This changes 89 of the 42,531 entries in `tests/layout.hashes` and 79 of the 30,689 entries in `tests/reading.hashes`.

## Other pasted characters

Swift left out a character outside ASCII that no rule names, so `x⁻¹` was drawn as `x¹`, `x ∈ ℝ` lost its `ℝ` and Chinese words disappeared. The crate draws every single visible character as an ordinary one, and `compare.py` makes the same change in the old Swift. Spaces and invisible marks stay out. This changes 3,223 of the 42,595 entries in `tests/layout.hashes` and 3,145 of the 30,753 entries in `tests/reading.hashes`.

## Letters with a combining mark

A Latin or Greek letter with one combining mark that has no composed form in the Swift table is drawn with the accent of the matching command, so `x` with U+0304 is `\bar{x}`. Swift dropped the letter and the mark. This is an intended difference, and `compare.py` applies the same rule. This changes 74 of the 42,595 entries in `tests/layout.hashes` and 74 of the 30,753 entries in `tests/reading.hashes`.

## Comments

Swift dropped `%` and drew the rest of the line, so `x = 1 % note` showed the letters of the note. As in TeX, the crate skips a `%` and the rest of its line. Two cases differ from TeX, so that users do not lose text: a `%` directly after a digit, as in `50% of x`, and a `%` in `\text` are read as before. `compare.py` makes the same change in the old Swift. This changes 42 of the 42,595 entries in `tests/layout.hashes` and 51 of the 30,753 entries in `tests/reading.hashes`, all with a `%`.

## Spaces after a command in text

In `\text` a space after a command with a name was drawn, so `\text{a\quad b}` had a space after the quad and `\text{\o re}` showed a gap inside the word. As in TeX, such a space now only ends the name, also for the names that are math signs. A space after a command without letters, as in `\, `, is drawn as before. This changes 575 of the 42,667 entries in `tests/layout.hashes` and 575 of the 30,825 entries in `tests/reading.hashes`.

## Sizes of `\dbinom` and `\tbinom`

Both were read as `\binom`, so `\dbinom` was small inside a line of text and `\tbinom` was large on its own line. As in amsmath, `\dbinom` now keeps the display size and `\tbinom` the text size. This changes 25 of the entries in `tests/layout.hashes` and 25 in `tests/reading.hashes`.

## A sign at the start

Swift spaced the first minus of a matrix cell like a subtraction, so `\begin{pmatrix}-1&0\\0&-1\end{pmatrix}` showed `− 1`, and so did `\dfrac{-1}{2}`. As in TeX, a space or a style in front of a sign does not count as a part of the formula, so this minus stands at its number. `compare.py` makes the same change in the old Swift. This changes 15 of the 42,667 entries in `tests/layout.hashes`, all with a sign at the start of a cell or behind a style.

## Signs in an index

Swift gave a relation or a binary sign in an index the side space it has in the line, so `x_{i=1}` and `a_{n+1}` stretched to `i = 1` and `n + 1`. As in TeX, such a sign has no side space in an index, in an exponent, under a sum and in other small parts. `compare.py` makes the same change in the old Swift. This changes 989 of the 42,667 entries in `tests/layout.hashes`, all with such a part.

## Other names of KaTeX

Names such as `\Dagger`, `\And`, `\newline`, `\space`, `\nleqq`, `\underbar`, `\LaTeX` and `\left\lt` were shown as source. Swift refuses them too. This changes 5 of the 42,667 entries in `tests/layout.hashes` and 5 of the 30,825 entries in `tests/reading.hashes`.

## Tests

`cargo test --release` compares 30,000 formulas with the trees and 42,000 with the layouts of Swift recorded in `tests`.

`python3 compare.py OUT` builds the last Swift module, which is gone from the app, and the crate into the folder `OUT` and compares them on the same formulas and on 100,000 random ones. `--seed` and `--count` choose others, `--time` measures both, `--revision` takes the Swift module from another commit.

The characters follow the tables of `../characters`, the ones of Unicode 17, as in Swift 6.4. An older Swift may split newer letters differently.

## Origin

Translated from [SwiftMath](https://github.com/mgriebling/SwiftMath) by Mike Griebling, which was translated from [iosMath](https://github.com/kostub/iosMath) by Kostub Deshmukh, with the changes made in Telegram. Both are under the MIT licence, see `LICENSE`.
