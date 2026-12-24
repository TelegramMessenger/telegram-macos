//
//  Created by Mike Griebling on 2022-12-31.
//  Translated from an Objective-C implementation by Kostub Deshmukh.
//
//  This software may be modified and distributed under the terms of the
//  MIT license. See the LICENSE file for details.
//

import Foundation

/** `MTMathListBuilder` is a class for parsing LaTeX into an `MTMathList` that
 can be rendered and processed mathematically.
 */
struct MTEnvProperties {
    var envName: String?
    var ended: Bool
    var numRows: Int
    var alignment: MTColumnAlignment?  // Optional alignment for starred matrix environments

    init(name: String?, alignment: MTColumnAlignment? = nil) {
        self.envName = name
        self.numRows = 0
        self.ended = false
        self.alignment = alignment
    }
}

/**
 The error encountered when parsing a LaTeX string.
 
 The `code` in the `NSError` is one of the following indicating why the LaTeX string
 could not be parsed.
 */
enum MTParseErrors:Int {
    /// The braces { } do not match.
    case mismatchBraces = 1
    /// A command in the string is not recognized.
    case invalidCommand
    /// An expected character such as ] was not found.
    case characterNotFound
    /// The \left or \right command was not followed by a delimiter.
    case missingDelimiter
    /// The delimiter following \left or \right was not a valid delimiter.
    case invalidDelimiter
    /// There is no \right corresponding to the \left command.
    case missingRight
    /// There is no \left corresponding to the \right command.
    case missingLeft
    /// The environment given to the \begin command is not recognized
    case invalidEnv
    /// A command is used which is only valid inside a \begin,\end environment
    case missingEnv
    /// There is no \begin corresponding to the \end command.
    case missingBegin
    /// There is no \end corresponding to the \begin command.
    case missingEnd
    /// The number of columns do not match the environment
    case invalidNumColumns
    /// Internal error, due to a programming mistake.
    case internalError
    /// Limit control applied incorrectly
    case invalidLimits
    /// The formula exceeds the parser's maximum supported nesting depth.
    case nestingTooDeep
    case invalidTableState
    case tableTooLarge
}

let MTParseError = "ParseError"

/** `MTMathListBuilder` is a class for parsing LaTeX into an `MTMathList` that
 can be rendered and processed mathematically.
 */
struct MTMathListBuilder {
    enum MathMode {
        case display
        case inline
    }

    var string: String
    var currentCharIndex: String.Index
    var currentInnerAtom: MTInner?
    var currentEnv: MTEnvProperties?
    var currentFontStyle:MTFontStyle
    var spacesAllowed:Bool
    static let maximumParseDepth = 64
    static let maximumTableRows = 100_000
    static let maximumTableColumns = 100_000
    static let maximumTableCells = 100_000
    var currentParseDepth = 0
    var encounteredUnsupportedLineBreak = false

    /** Contains any error that occurred during parsing. */
    var error:NSError?
    
    // MARK: - Character-handling routines
    
    var hasCharacters: Bool { currentCharIndex < string.endIndex }
    
    // gets the next character and increments the index
    mutating func getNextCharacter() -> Character {
        assert(self.hasCharacters, "Retrieving character at index \(self.currentCharIndex) beyond length \(self.string.count)")
        let ch = string[currentCharIndex]
        currentCharIndex = string.index(after: currentCharIndex)
        return ch
    }
    
    mutating func unlookCharacter() {
        assert(currentCharIndex > string.startIndex, "Unlooking when at the first character.")
        if currentCharIndex > string.startIndex {
            currentCharIndex = string.index(before: currentCharIndex)
        }
    }

    mutating func expectCharacter(_ ch: Character) -> Bool {
        MTAssertNotSpace(ch)
        self.skipSpaces()
        
        if self.hasCharacters {
            let nextChar = self.getNextCharacter()
            MTAssertNotSpace(nextChar)
            if nextChar == ch {
                return true
            } else {
                self.unlookCharacter()
                return false
            }
        }
        return false
    }

    // Comprehensive mapping of \not command combinations to Unicode negated symbols
    static let notCombinations: [String: String] = [
        // Primary targets (user requested)
        "equiv": "\u{2262}",    // ≢ Not equivalent
        "subset": "\u{2284}",   // ⊄ Not subset
        "in": "\u{2209}",       // ∉ Not element of
        "approx": "\u{2249}",   // ≉ Not approximately equal
        "supset": "\u{2285}",   // ⊅ Not superset
        "=": "\u{2260}",        // ≠ Not equal (alternative to \neq)
        "<": "\u{226E}",
        ">": "\u{226F}",
    ]

    /// Delimiter sizing commands with their size multipliers (relative to font size).
    /// Values based on standard TeX: at 10pt, \big=8.5pt, \Big=11.5pt, \bigg=14.5pt, \Bigg=17.5pt
    /// These translate to approximately 0.85x, 1.15x, 1.45x, 1.75x of font size.
    /// We use slightly larger values to ensure visible size differences.
    static let delimiterSizeCommands: [String: CGFloat] = [
        // Basic sizing commands
        "big": 1.0,
        "Big": 1.4,
        "bigg": 1.8,
        "Bigg": 2.2,
        // Left variants (same sizes, just semantic distinction in LaTeX)
        "bigl": 1.0,
        "Bigl": 1.4,
        "biggl": 1.8,
        "Biggl": 2.2,
        // Right variants
        "bigr": 1.0,
        "Bigr": 1.4,
        "biggr": 1.8,
        "Biggr": 2.2,
        // Middle variants (used between delimiters)
        "bigm": 1.0,
        "Bigm": 1.4,
        "biggm": 1.8,
        "Biggm": 2.2,
    ]

    init(string: String) {
        self.error = nil
        self.string = string
        self.currentCharIndex = string.startIndex
        self.currentFontStyle = .defaultStyle
        self.spacesAllowed = false
    }

    // MARK: - Delimiter Detection

    /// Detects and strips LaTeX math delimiters from the input string.
    /// Returns the cleaned content and the detected math mode.
    /// Supports: $...$ \(...\) $$...$$ \[...\] and environments
    func detectAndStripDelimiters(from str: String) -> (String, MathMode) {
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)

        // Check display delimiters first (more specific patterns)

        // \[...\] - LaTeX display math
        if trimmed.hasPrefix("\\[") && trimmed.hasSuffix("\\]") && trimmed.count > 4 {
            let content = String(trimmed.dropFirst(2).dropLast(2))
            return (content, .display)
        }

        // $$...$$ - TeX display math (check before single $)
        if trimmed.hasPrefix("$$") && trimmed.hasSuffix("$$") && trimmed.count > 4 {
            let content = String(trimmed.dropFirst(2).dropLast(2))
            return (content, .display)
        }

        // Check inline delimiters

        // \(...\) - LaTeX inline math
        if trimmed.hasPrefix("\\(") && trimmed.hasSuffix("\\)") && trimmed.count > 4 {
            let content = String(trimmed.dropFirst(2).dropLast(2))
            return (content, .inline)
        }

        // $...$ - TeX inline math (must check after $$)
        if trimmed.hasPrefix("$") && trimmed.hasSuffix("$") && trimmed.count > 2 && !trimmed.hasPrefix("$$") {
            let content = String(trimmed.dropFirst(1).dropLast(1))
            return (content, .inline)
        }

        // Check if it's an environment (\begin{...}\end{...})
        // These are handled by existing logic and are display mode by default
        if trimmed.hasPrefix("\\begin{") {
            return (str, .display)
        }

        // No delimiters found - default to display mode (current behavior for backward compatibility)
        return (str, .display)
    }

    // MARK: - MTMathList builder functions

    /// Builds a mathlist from the internal `string`. Returns nil if there is an error.
    mutating func build() -> MTMathList? {
        let (cleanedString, mode) = detectAndStripDelimiters(from: self.string)
        self.string = cleanedString
        self.currentCharIndex = cleanedString.startIndex

        // If inline mode, we could optionally prepend a \textstyle command
        // to force inline rendering of operators. For now, just track the mode.

        let list = self.buildInternal(false)
        if self.hasCharacters && error == nil {
            self.setError(.mismatchBraces, message: "Mismatched braces: \(self.string)")
            return nil
        }
        if error != nil {
            return nil
        }

        // Note: For inline mode, we insert \textstyle to match LaTeX behavior.
        // However, fractionStyle() has been modified to keep fractions at the
        // same font size in both display and text modes (not one level smaller).
        // Large operators show limits above/below in text style due to the updated
        // condition in makeLargeOp() that checks both .display and .text styles.
        if mode == .inline && list != nil && !list!.atoms.isEmpty {
            // Prepend \textstyle to force inline rendering
            let styleAtom = MTMathStyle(style: .text)
            list!.atoms.insert(styleAtom, at: 0)
        }

        return list
    }
    
    static func build(fromString string: String, error:inout NSError?) -> MTMathList? {
        var builder = MTMathListBuilder(string: string)
        let output = builder.build()
        if builder.error != nil {
            error = builder.error
            return nil
        }
        return output
    }

    static func buildForAuthoring(fromString string: String) -> MTMathList? {
        var builder = MTMathListBuilder(string: string)
        guard let output = builder.build(),
              builder.error == nil,
              !builder.encounteredUnsupportedLineBreak else {
            return nil
        }
        return output
    }
    
    mutating func buildInternal(_ oneCharOnly: Bool) -> MTMathList? {
        self.buildInternal(oneCharOnly, stopChar: nil)
    }
    
    mutating func buildInternal(_ oneCharOnly: Bool, stopChar stop: Character?) -> MTMathList? {
        guard self.currentParseDepth < Self.maximumParseDepth else {
            self.setError(
                .nestingTooDeep,
                message: "Formula nesting exceeds maximum depth of \(Self.maximumParseDepth)."
            )
            return nil
        }
        self.currentParseDepth += 1
        defer {
            self.currentParseDepth -= 1
        }

        return self.buildInternalBody(oneCharOnly, stopChar: stop)
    }

    @inline(never)
    private mutating func buildInternalBody(_ oneCharOnly: Bool, stopChar stop: Character?) -> MTMathList? {
        let list = MTMathList()
        assert(!(oneCharOnly && stop != nil), "Cannot set both oneCharOnly and stopChar.")
        var prevAtom: MTMathAtom? = nil
        while self.hasCharacters {
            if error != nil { return nil } // If there is an error thus far then bail out.
            
            var atom: MTMathAtom? = nil
            let char = self.getNextCharacter()
            
            if oneCharOnly {
                if char == "^" || char == "}" || char == "_" || char == "&" {
                    // this is not the character we are looking for.
                    // They are meant for the caller to look at.
                    self.unlookCharacter()
                    return list
                }
            }
            // If there is a stop character, keep scanning 'til we find it
            if stop != nil && char == stop! {
                return list
            }
            
            if char == "^" {
                assert(!oneCharOnly, "This should have been handled before")
                if (prevAtom == nil || prevAtom!.superScript != nil || !prevAtom!.isScriptAllowed()) {
                    // If there is no previous atom, or if it already has a superscript
                    // or if scripts are not allowed for it, then add an empty node.
                    prevAtom = MTMathAtom(type: .ordinary, value: "")
                    list.add(prevAtom!)
                }
                // this is a superscript for the previous atom
                // note: if the next char is the stopChar it will be consumed by the ^ and so it doesn't count as stop
                prevAtom!.superScript = self.buildInternal(true)
                continue
            } else if char == "_" {
                assert(!oneCharOnly, "This should have been handled before")
                if (prevAtom == nil || prevAtom!.subScript != nil || !prevAtom!.isScriptAllowed()) {
                    // If there is no previous atom, or if it already has a subcript
                    // or if scripts are not allowed for it, then add an empty node.
                    prevAtom = MTMathAtom(type: .ordinary, value: "")
                    list.add(prevAtom!)
                }
                // this is a subscript for the previous atom
                // note: if the next char is the stopChar it will be consumed by the _ and so it doesn't count as stop
                prevAtom!.subScript = self.buildInternal(true)
                continue
            } else if char == "{" {
                // this puts us in a recursive routine, and sets oneCharOnly to false and no stop character
                if let subList = self.buildInternal(false, stopChar: "}") {
                    prevAtom = subList.atoms.last
                    list.append(subList)
                    if oneCharOnly {
                        return list
                    }
                }
                continue
            } else if char == "}" {
                // \ means a command
                assert(!oneCharOnly, "This should have been handled before")
                // Special case: } terminates implicit table (envName == nil) created by \\
                // This happens when \\ is used inside braces: \substack{a \\ b}
                if self.currentEnv != nil && self.currentEnv!.envName == nil {
                    // Mark environment as ended, don't consume the }
                    self.currentEnv!.ended = true
                    return list
                }
                // We encountered a closing brace when there is no stop set, that means there was no
                // corresponding opening brace.
                self.setError(.mismatchBraces, message:"Mismatched braces.")
                return nil
            } else if char == "\\" {
                let command = readCommand()
                if command == "\\" {
                    _ = self.readOption("[-+]?[0-9.]+ *[a-z]{2}")
                }
                let done = stopCommand(command, list:list, stopChar:stop)
                if done != nil {
                    return done
                } else if error != nil {
                    return nil
                }
                if self.applyModifier(command, atom:prevAtom) {
                    continue
                }
                
                let isColor = command == "color" || command == "textcolor" || command == "colorbox"
                if isColor && self.readColor() == nil {
                    return nil
                }
                if let fontStyle = isColor ? currentFontStyle : MTMathAtomFactory.fontStyleWithName(command) {
                    self.skipWhitespace()
                    let oldSpacesAllowed = spacesAllowed
                    // Text has special consideration where it allows spaces without escaping.
                    spacesAllowed = isColor ? spacesAllowed : command.hasPrefix("text")
                    let oldFontStyle = currentFontStyle
                    currentFontStyle = fontStyle
                    if let sublist = self.buildInternal(true) {
                        // Restore the font style.
                        currentFontStyle = oldFontStyle
                        spacesAllowed = oldSpacesAllowed
                        
                        prevAtom = sublist.atoms.last
                        list.append(sublist)
                        if oneCharOnly {
                            return list
                        }
                    }
                    continue
                }
                atom = self.atomForCommand(command)
                if atom == nil {
                    // this was an unknown command,
                    // we flag an error and return
                    // (note setError will not set the error if there is already one, so we flag internal error
                    // in the odd case that an _error is not set.
                    self.setError(.internalError, message:"Internal error")
                    return nil
                }
            } else if char == "&" {
                // used for column separation in tables
                assert(!oneCharOnly, "This should have been handled before")
                if self.currentEnv != nil {
                    return list
                } else {
                    // Create a new table with the current list and a default env
                    if let table = self.buildTable(env: nil, firstList: list, isRow: false) {
                        return MTMathList(atom: table)
                    } else {
                        return nil
                    }
                }
            } else if char == "~" || (spacesAllowed && char.isWhitespace) {
                // If spaces are allowed then spaces do not need escaping with a \ before being used.
                atom = MTMathAtomFactory.atom(forLatexSymbol: " ")
            } else {
                let isTextMark = spacesAllowed && char.isASCII && (char.isPunctuation || char.isSymbol)
                atom = isTextMark ? nil : MTMathAtomFactory.atom(forCharacter: char)
                if atom == nil {
                    // Not a recognized character in standard math mode
                    // This enables Chinese, Japanese, Korean, emoji, etc. in \text{} commands
                    if spacesAllowed {
                        atom = MTMathAtom(type: .ordinary, value: String(char))
                    } else {
                        // In math mode or non-text commands, skip unrecognized characters
                        continue
                    }
                }
            }
            
            assert(atom != nil, "Atom shouldn't be nil")
            atom?.fontStyle = currentFontStyle
            // If this is an accent atom (e.g., from an accented character like "é"),
            // propagate the font style to the inner list atoms that don't already have
            // an explicit font style. This handles Unicode accented characters which are
            // converted to accents by atom(fromAccentedCharacter:) without font style context.
            // We only set font style on atoms with .defaultStyle to avoid overriding
            // explicit font style commands like \textbf inside accents.
            if let accent = atom as? MTAccent, let innerList = accent.innerList {
                for innerAtom in innerList.atoms {
                    if innerAtom.fontStyle == .defaultStyle {
                        innerAtom.fontStyle = currentFontStyle
                    }
                }
            }
            list.add(atom)
            prevAtom = atom
            
            if oneCharOnly {
                return list
            }
        }
        if stop != nil {
            if stop == "}" {
                // We did not find a corresponding closing brace.
                self.setError(.mismatchBraces, message:"Missing closing brace")
            } else {
                // we never found our stop character
                let errorMessage = "Expected character not found: \(stop!)"
                self.setError(.characterNotFound, message:errorMessage)
            }
        }
        return list
    }

    mutating func atomForCommand(_ command:String) -> MTMathAtom? {
        if command == "\\" {
            encounteredUnsupportedLineBreak = true
            return MTMathAtom(type: .relation, value: "")
        }
        if let atom = MTMathAtomFactory.atom(forLatexSymbol: command) {
            return atom
        }
        if let accent = MTMathAtomFactory.accent(withName: command) {
            // The command is an accent
            accent.innerList = self.buildInternal(true)
            return accent;
        } else if command == "frac" {
            // A fraction command has 2 arguments
            let frac = MTFraction()
            frac.numerator = self.buildInternal(true)
            frac.denominator = self.buildInternal(true)
            return frac;
        } else if command == "cfrac" {
            // A continued fraction command with optional alignment and 2 arguments
            let frac = MTFraction()
            frac.isContinuedFraction = true

            // Parse optional alignment parameter [l], [r], [c]
            skipSpaces()
            if hasCharacters && string[currentCharIndex] == "[" {
                _ = getNextCharacter() // consume '['
                if hasCharacters {
                    let alignmentChar = getNextCharacter()
                    if alignmentChar == "l" || alignmentChar == "r" || alignmentChar == "c" {
                        frac.alignment = String(alignmentChar)
                    }
                }
                // Consume closing ']'
                if hasCharacters && string[currentCharIndex] == "]" {
                    _ = getNextCharacter()
                }
            }

            frac.numerator = self.buildInternal(true)
            frac.denominator = self.buildInternal(true)
            return frac;
        } else if command == "dfrac" {
            // Display-style fraction command has 2 arguments
            let frac = MTFraction()
            let numerator = self.buildInternal(true)
            let denominator = self.buildInternal(true)

            // Prepend \displaystyle to force display mode rendering
            let displayStyle = MTMathStyle(style: .display)
            numerator?.insert(displayStyle, at: 0)
            denominator?.insert(displayStyle, at: 0)

            frac.numerator = numerator
            frac.denominator = denominator
            return frac;
        } else if command == "tfrac" {
            // Text-style fraction command has 2 arguments
            let frac = MTFraction()
            let numerator = self.buildInternal(true)
            let denominator = self.buildInternal(true)

            // Prepend \textstyle to force text mode rendering
            let textStyle = MTMathStyle(style: .text)
            numerator?.insert(textStyle, at: 0)
            denominator?.insert(textStyle, at: 0)

            frac.numerator = numerator
            frac.denominator = denominator
            return frac;
        } else if command == "binom" || command == "dbinom" || command == "tbinom" {
            // A binom command has 2 arguments
            let frac = MTFraction(hasRule: false)
            frac.numerator = self.buildInternal(true)
            frac.denominator = self.buildInternal(true)
            frac.leftDelimiter = "(";
            frac.rightDelimiter = ")";
            return frac;
        } else if command == "bra" {
            // Dirac bra notation: \bra{psi} -> ⟨psi|
            let inner = MTInner()
            inner.leftBoundary = MTMathAtomFactory.boundary(forDelimiter: "langle")
            inner.rightBoundary = MTMathAtomFactory.boundary(forDelimiter: "|")
            inner.innerList = self.buildInternal(true)
            return inner
        } else if command == "ket" {
            // Dirac ket notation: \ket{psi} -> |psi⟩
            let inner = MTInner()
            inner.leftBoundary = MTMathAtomFactory.boundary(forDelimiter: "|")
            inner.rightBoundary = MTMathAtomFactory.boundary(forDelimiter: "rangle")
            inner.innerList = self.buildInternal(true)
            return inner
        } else if command == "braket" {
            // Dirac braket notation: \braket{phi}{psi} -> ⟨phi|psi⟩
            let inner = MTInner()
            inner.leftBoundary = MTMathAtomFactory.boundary(forDelimiter: "langle")
            inner.rightBoundary = MTMathAtomFactory.boundary(forDelimiter: "rangle")
            // Build the inner content: phi | psi
            let phi = self.buildInternal(true)
            let psi = self.buildInternal(true)
            let content = MTMathList()
            if let phiList = phi {
                for atom in phiList.atoms {
                    content.add(atom)
                }
            }
            // Add the | separator
            content.add(MTMathAtom(type: .ordinary, value: "|"))
            if let psiList = psi {
                for atom in psiList.atoms {
                    content.add(atom)
                }
            }
            inner.innerList = content
            return inner
        } else if command == "operatorname" || command == "operatorname*" {
            // \operatorname{name} creates a custom operator with proper spacing
            // \operatorname*{name} creates an operator with limits above/below
            let hasLimits = command.hasSuffix("*")

            // Parse the operator name
            let content = self.buildInternal(true)

            // Convert the parsed content to a string
            var operatorName = ""
            if let atoms = content?.atoms {
                for atom in atoms {
                    operatorName += (atom as? MTMathSpace).map { $0.space > 0 ? " " : "" } ?? atom.nucleus
                }
            }

            if operatorName.isEmpty {
                let errorMessage = "Missing operator name for \\operatorname"
                self.setError(.invalidCommand, message: errorMessage)
                return nil
            }

            return MTLargeOperator(value: operatorName, limits: hasLimits)
        } else if command == "sqrt" {
            // A sqrt command with one argument
            let rad = MTRadical()
            self.skipWhitespace()
            if self.hasCharacters && string[currentCharIndex] == "[" {
                // special handling for sqrt[degree]{radicand}
                _ = self.getNextCharacter()
                rad.degree = self.buildInternal(false, stopChar:"]")
            }
            rad.radicand = self.buildInternal(true)
            return rad;
        } else if command == "left" {
            // Save the current inner while a new one gets built.
            let oldInner = currentInnerAtom
            currentInnerAtom = MTInner()
            currentInnerAtom!.leftBoundary = self.getBoundaryAtom("left")
            if currentInnerAtom!.leftBoundary == nil {
                return nil;
            }
            currentInnerAtom!.innerList = self.buildInternal(false)
            if currentInnerAtom!.rightBoundary == nil {
                // A right node would have set the right boundary so we must be missing the right node.
                let errorMessage = "Missing \\right"
                self.setError(.missingRight, message:errorMessage)
                return nil
            }
            // reinstate the old inner atom.
            let newInner = currentInnerAtom;
            currentInnerAtom = oldInner;
            return newInner;
        } else if command == "overline" {
            // The overline command has 1 arguments
            let over = MTOverLine()
            over.innerList = self.buildInternal(true)
            return over
        } else if command == "underline" {
            // The underline command has 1 arguments
            let under = MTUnderLine()
            under.innerList = self.buildInternal(true)
            return under
        } else if command == "substack" {
            guard self.expectCharacter("{") else {
                self.setError(.characterNotFound, message: "Missing {")
                return nil
            }
            return self.buildTable(env: nil, firstList: nil, isRow: false)
        } else if command == "begin" {
            guard let env = self.readEnvironment() else {
                return nil
            }
            if env == "array" { return self.buildArray() }
            let column = env.hasSuffix("matrix*") ? self.readOption("[lcr]") : nil
            let alignments: [String: MTColumnAlignment] = ["l": .left, "c": .center, "r": .right]
            return self.buildTable(env: env, alignment: column.flatMap { alignments[$0] }, firstList: nil, isRow: false)
        } else if command == "overset" || command == "stackrel" || command == "underset" {
            let limit = self.buildInternal(true)
            guard let base = self.buildInternal(true) else { return nil }
            let op = MTLargeOperator(base: base, spacing: base.atoms.count == 1 ? Self.spacings[base.atoms[0].type] ?? 0 : 0)
            if command == "underset" { op.subScript = limit } else { op.superScript = limit }
            return op
        } else if command == "xrightarrow" || command == "xleftarrow" {
            let arrow = MTMathAtomFactory.atom(forLatexSymbol: command == "xrightarrow" ? "longrightarrow" : "longleftarrow")!
            let op = MTLargeOperator(base: MTMathList(atoms: [arrow]), spacing: Self.spacings[.relation]!)
            if self.hasCharacters && string[currentCharIndex] == "[" {
                _ = self.getNextCharacter()
                op.subScript = self.buildInternal(false, stopChar: "]")
            }
            op.superScript = self.buildInternal(true)
            return op
        } else if command == "bmod" {
            let name = MTMathAtomFactory.atom(forLatexSymbol: "mod")!
            return MTLargeOperator(base: MTMathList(atoms: [name]), spacing: Self.spacings[.binaryOperator]!)
        } else if command == "boxed" {
            let boxed = MTUnderLine()
            boxed.isBoxed = true
            boxed.innerList = self.buildInternal(true)
            return boxed
        } else if command == "pmod" {
            // A pmod command has 1 argument - creates (mod n)
            let inner = MTInner()
            inner.leftBoundary = MTMathAtomFactory.boundary(forDelimiter: "(")
            inner.rightBoundary = MTMathAtomFactory.boundary(forDelimiter: ")")

            let innerList = MTMathList()

            // Add the "mod" operator (upright text)
            let modOperator = MTMathAtomFactory.atom(forLatexSymbol: "mod")!
            innerList.add(modOperator)

            // Add medium space between "mod" and argument (6mu)
            let space = MTMathSpace(space: 6.0)
            innerList.add(space)

            // Parse the argument from braces
            let argument = self.buildInternal(true)
            if let argList = argument {
                innerList.append(argList)
            }

            inner.innerList = innerList
            return inner
        } else if command == "not" {
            self.skipSpaces()
            var relation = self.hasCharacters ? String(self.getNextCharacter()) : ""
            if relation == "\\" {
                relation = self.readCommand()
            }
            if let negatedUnicode = Self.notCombinations[relation] {
                return MTMathAtom(type: .relation, value: negatedUnicode)
            }
            if MTMathAtomFactory.atom(forLatexSymbol: relation) != nil,
               let negated = MTMathAtomFactory.atom(forLatexSymbol: "n" + (MTMathAtomFactory.aliases[relation] ?? relation)) {
                return negated
            }
            self.setError(.invalidCommand, message: "Unsupported \\not combination: \(relation)")
            return nil
        } else if let sizeMultiplier = Self.delimiterSizeCommands[command] {
            // Handle \big, \Big, \bigg, \Bigg and their variants
            let delim = self.readDelimiter()
            if delim == nil {
                let errorMessage = "Missing delimiter for \\\(command)"
                self.setError(.missingDelimiter, message: errorMessage)
                return nil
            }
            let boundary = MTMathAtomFactory.boundary(forDelimiter: delim!)
            if boundary == nil {
                let errorMessage = "Invalid delimiter for \\\(command): \(delim!)"
                self.setError(.invalidDelimiter, message: errorMessage)
                return nil
            }

            // Create MTInner with explicit delimiter height
            let inner = MTInner()

            // Determine if this is a left, right, or middle delimiter based on command suffix
            let isLeft = command.hasSuffix("l")
            let isRight = command.hasSuffix("r")
            // let isMiddle = command.hasSuffix("m")  // For future use

            if isLeft {
                inner.leftBoundary = boundary
                inner.rightBoundary = MTMathAtomFactory.boundary(forDelimiter: ".")
            } else if isRight {
                inner.leftBoundary = MTMathAtomFactory.boundary(forDelimiter: ".")
                inner.rightBoundary = boundary
            } else {
                // For \big, \Big, \bigg, \Bigg and \bigm variants, use the delimiter on both sides
                // but with empty inner content - it's just a sized delimiter
                inner.leftBoundary = boundary
                inner.rightBoundary = MTMathAtomFactory.boundary(forDelimiter: ".")
            }

            inner.innerList = MTMathList()
            inner.delimiterHeight = sizeMultiplier  // Store multiplier, typesetter will compute actual height

            return inner
        } else {
            let errorMessage = "Invalid command \\\(command)"
            self.setError(.invalidCommand, message:errorMessage)
            return nil;
        }
    }

    mutating func readColor() -> String? {
        if !self.expectCharacter("{") {
            // We didn't find an opening brace, so no env found.
            self.setError(.characterNotFound, message:"Missing {")
            return nil;
        }
        
        // Ignore spaces and nonascii.
        self.skipSpaces()
        
        // a string of all upper and lower case characters.
        var mutable = ""
        while self.hasCharacters {
            let ch = self.getNextCharacter()
            if ch == "#" || (ch >= "A" && ch <= "Z") || (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") {
                mutable.append(ch)  // appendString:[NSString stringWithCharacters:&ch length:1]];
            } else {
                // we went too far
                self.unlookCharacter()
                break;
            }
        }
        
        if !self.expectCharacter("}") {
            // We didn't find an closing brace, so invalid format.
            self.setError(.characterNotFound, message:"Missing }")
            return nil;
        }
        return mutable;
    }

    mutating func skipSpaces() {
        while self.hasCharacters {
            let ch = self.getNextCharacter().utf32Char
            if ch < 0x21 || ch > 0x7E {
                // skip non ascii characters and spaces
                continue;
            } else {
                self.unlookCharacter()
                return;
            }
        }
    }
    
    mutating func skipWhitespace() {
        while self.hasCharacters && string[currentCharIndex].isWhitespace {
            currentCharIndex = string.index(after: currentCharIndex)
        }
    }

    mutating func readOption(_ pattern: String) -> String? {
        guard string[currentCharIndex...].hasPrefix("["),
              let range = string.range(of: "\\[ *" + pattern + " *\\]", options: [.regularExpression, .anchored],
                                       range: currentCharIndex..<string.endIndex),
              range.lowerBound == currentCharIndex, !range.isEmpty else { return nil }
        currentCharIndex = range.upperBound
        return string[range].trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
    }

    static var fractionCommands: [String:[Character]] {
        [
            "over": [],
            "atop" : [],
            "choose" : [ "(", ")"],
            "brack" : [ "[", "]"],
            "brace" : [ "{", "}"]
        ]
    }
    
    mutating func stopCommand(_ command: String, list:MTMathList, stopChar:Character?) -> MTMathList? {
        if command == "right" {
            if currentInnerAtom == nil {
                let errorMessage = "Missing \\left";
                self.setError(.missingLeft, message:errorMessage)
                return nil;
            }
            currentInnerAtom!.rightBoundary = self.getBoundaryAtom("right")
            if currentInnerAtom!.rightBoundary == nil {
                return nil;
            }
            // return the list read so far.
            return list
        } else if let delims = Self.fractionCommands[command] {
            var frac:MTFraction! = nil;
            if command == "over" {
                frac = MTFraction()
            } else {
                frac = MTFraction(hasRule: false)
            }
            if delims.count == 2 {
                frac.leftDelimiter = String(delims[0])
                frac.rightDelimiter = String(delims[1])
            }
            frac.numerator = list;
            frac.denominator = self.buildInternal(false, stopChar: stopChar)
            if error != nil {
                return nil;
            }
            let fracList = MTMathList()
            fracList.add(frac)
            return fracList
        } else if command == "\\" {
            if currentEnv != nil {
                currentEnv!.numRows += 1
                return list
            }
        } else if command == "cr" {
            if currentEnv != nil {
                currentEnv!.numRows += 1
                return list
            } else if let table = self.buildTable(env: nil, firstList:list, isRow:true) {
                return MTMathList(atom: table)
            }
        } else if command == "end" {
            if currentEnv == nil {
                let errorMessage = "Missing \\begin";
                self.setError(.missingBegin, message:errorMessage)
                return nil
            }
            let env = self.readEnvironment()
            if env == nil {
                return nil
            }
            if env! != currentEnv!.envName {
                let errorMessage = "Begin environment name \(currentEnv!.envName ?? "(none)") does not match end name: \(env!)"
                self.setError(.invalidEnv, message:errorMessage)
                return nil
            }
            // Finish the current environment.
            currentEnv!.ended = true
            return list
        }
        return nil
    }

    // Applies the modifier to the atom. Returns true if modifier applied.
    mutating func applyModifier(_ modifier:String, atom:MTMathAtom?) -> Bool {
        if modifier == "limits" {
            if atom?.type != .largeOperator {
                let errorMessage = "Limits can only be applied to an operator."
                self.setError(.invalidLimits, message:errorMessage)
            } else {
                let op = atom as! MTLargeOperator
                op.limits = true
            }
            return true
        } else if modifier == "nolimits" {
            if atom?.type != .largeOperator {
                let errorMessage = "No limits can only be applied to an operator."
                self.setError(.invalidLimits, message:errorMessage)
            } else {
                let op = atom as! MTLargeOperator
                op.limits = false
            }
            return true
        }
        return false
    }

    mutating func setError(_ code:MTParseErrors, message:String) {
        if error == nil {
            error = NSError(domain: MTParseError, code: code.rawValue, userInfo: [ NSLocalizedDescriptionKey : message ])
        }
    }
    
    mutating func readEnvironment() -> String? {
        if !self.expectCharacter("{") {
            // We didn't find an opening brace, so no env found.
            self.setError(.characterNotFound, message: "Missing {")
            return nil
        }

        self.skipSpaces()
        let env = self.readString() + (self.readStar() ? "*" : "")

        if !self.expectCharacter("}") {
            // We didn"t find an closing brace, so invalid format.
            self.setError(.characterNotFound, message: "Missing }")
            return nil;
        }
        return env
    }
    
    func MTAssertNotSpace(_ ch: Character) {
        assert(ch >= "\u{21}" && ch <= "\u{7E}", "Expected non-space character \(ch)")
    }

    static func tableDimensionsAreWithinLimits(rowCount: Int, columnCount: Int) -> Bool {
        guard rowCount >= 0, columnCount >= 0,
              rowCount <= maximumTableRows,
              columnCount <= maximumTableColumns else {
            return false
        }
        guard rowCount == 0 || columnCount <= maximumTableCells / rowCount else {
            return false
        }
        return true
    }
    
    mutating func buildTable(env: String?, alignment: MTColumnAlignment? = nil, firstList: MTMathList?, isRow: Bool) -> MTMathAtom? {
        // Save the current env till an new one gets built.
        let oldEnv = self.currentEnv
        defer {
            self.currentEnv = oldEnv
        }

        currentEnv = MTEnvProperties(name: env, alignment: alignment)
        
        var currentRow = 0
        var maximumColumnCount = 0
        var rows = [[MTMathList]()]

        if let firstList {
            guard rows.indices.contains(currentRow) else {
                self.setError(.invalidTableState, message: "Invalid initial table row")
                return nil
            }
            let nextColumnCount = rows[currentRow].count + 1
            guard Self.tableDimensionsAreWithinLimits(
                rowCount: rows.count,
                columnCount: nextColumnCount
            ) else {
                self.setError(.tableTooLarge, message: "Table exceeds supported dimensions")
                return nil
            }
            rows[currentRow].append(firstList)
            maximumColumnCount = nextColumnCount

            if isRow {
                guard var tableEnv = currentEnv else {
                    self.setError(.invalidTableState, message: "Missing table environment")
                    return nil
                }
                tableEnv.numRows += 1
                guard tableEnv.numRows == currentRow + 1,
                      rows.count == tableEnv.numRows else {
                    self.setError(.invalidTableState, message: "Invalid initial table row transition")
                    return nil
                }
                guard Self.tableDimensionsAreWithinLimits(
                        rowCount: rows.count + 1,
                        columnCount: maximumColumnCount
                ) else {
                    self.setError(.tableTooLarge, message: "Table exceeds supported dimensions")
                    return nil
                }
                currentEnv = tableEnv
                rows.append([MTMathList]())
                currentRow = tableEnv.numRows
            }
        }

        while let tableEnv = currentEnv, !tableEnv.ended && self.hasCharacters {
            guard let list = self.buildInternal(false) else {
                // If there is an error building the list, bail out early.
                return nil
            }

            guard let updatedEnv = currentEnv else {
                self.setError(.invalidTableState, message: "Missing table environment")
                return nil
            }
            guard updatedEnv.numRows >= currentRow,
                  updatedEnv.numRows <= currentRow + 1,
                  rows.indices.contains(currentRow) else {
                self.setError(.invalidTableState, message: "Invalid table row transition")
                return nil
            }

            let nextColumnCount = rows[currentRow].count + 1
            let nextMaximumColumnCount = max(maximumColumnCount, nextColumnCount)
            guard Self.tableDimensionsAreWithinLimits(
                rowCount: rows.count,
                columnCount: nextMaximumColumnCount
            ) else {
                self.setError(.tableTooLarge, message: "Table exceeds supported dimensions")
                return nil
            }
            rows[currentRow].append(list)
            maximumColumnCount = nextMaximumColumnCount

            if updatedEnv.numRows == currentRow + 1 {
                guard rows.count == updatedEnv.numRows else {
                    self.setError(.invalidTableState, message: "Missing table row storage")
                    return nil
                }
                guard Self.tableDimensionsAreWithinLimits(
                    rowCount: rows.count + 1,
                    columnCount: maximumColumnCount
                ) else {
                    self.setError(.tableTooLarge, message: "Table exceeds supported dimensions")
                    return nil
                }
                rows.append([MTMathList]())
                currentRow = updatedEnv.numRows
            }
        }
        
        guard let finalEnv = currentEnv else {
            self.setError(.invalidTableState, message: "Missing table environment")
            return nil
        }
        if !finalEnv.ended && finalEnv.envName != nil {
            self.setError(.missingEnd, message: "Missing \\end")
            return nil
        }
        
        var error:NSError? = self.error
        let table = MTMathAtomFactory.table(
            withEnvironment: finalEnv.envName,
            alignment: finalEnv.alignment,
            rows: rows,
            error: &error
        )
        if table == nil && self.error == nil {
            self.error = error
            return nil
        }
        return table
    }
    
    private static let spacings: [MTMathAtomType: CGFloat] = [.relation: 5, .binaryOperator: 4]

    mutating func buildArray() -> MTMathAtom? {
        guard self.expectCharacter("{") else {
            self.setError(.characterNotFound, message: "Missing {")
            return nil
        }
        let columns = string[currentCharIndex...].prefix { $0 != "}" }
        currentCharIndex = columns.endIndex
        guard self.expectCharacter("}"), columns.allSatisfy({ "lcr| ".contains($0) }) else {
            self.setError(.invalidEnv, message: "Unsupported columns of an array: \(columns)")
            return nil
        }
        let alignments: [Character: MTColumnAlignment] = ["l": .left, "c": .center, "r": .right]
        let table = self.buildTable(env: "array", firstList: nil, isRow: false)
        for (column, alignment) in columns.compactMap({ alignments[$0] }).enumerated() {
            (table as? MTMathTable)?.set(alignment: alignment, forColumn: column)
        }
        return table
    }

    mutating func getBoundaryAtom(_ delimiterType: String) -> MTMathAtom? {
        let delim = self.readDelimiter()
        if delim == nil {
            let errorMessage = "Missing delimiter for \\\(delimiterType)"
            self.setError(.missingDelimiter, message:errorMessage)
            return nil
        }
        let boundary = MTMathAtomFactory.boundary(forDelimiter: delim!)
        if boundary == nil {
            let errorMessage = "Invalid delimiter for \(delimiterType): \(delim!)"
            self.setError(.invalidDelimiter, message:errorMessage)
            return nil
        }
        return boundary
    }
    
    mutating func readDelimiter() -> String? {
        self.skipSpaces()
        while self.hasCharacters {
            let char = self.getNextCharacter()
            MTAssertNotSpace(char)
            if char == "\\" {
                let command = self.readCommand()
                if command == "|" {
                    return "||"
                }
                return command
            } else {
                return String(char)
            }
        }
        return nil
    }
    
    mutating func readCommand() -> String {
        let singleChars = "{}$#%&_| ,>:;!\\"
        if self.hasCharacters {
            let char = self.getNextCharacter()
            if let _ = singleChars.firstIndex(of: char)  {
                return String(char)
            } else {
                self.unlookCharacter()
            }
        }
        let name = self.readString()
        return name == "operatorname" && self.readStar() ? "operatorname*" : name
    }

    mutating func readStar() -> Bool {
        guard self.hasCharacters && string[currentCharIndex] == "*" else { return false }
        currentCharIndex = string.index(after: currentCharIndex)
        return true
    }

    mutating func readString() -> String {
        let name = string[currentCharIndex...].prefix { $0.isASCII && $0.isLetter }
        currentCharIndex = name.endIndex
        return String(name)
    }
}
