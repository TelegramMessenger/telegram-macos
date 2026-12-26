//
//  Created by Mike Griebling on 2022-12-31.
//  Translated from an Objective-C implementation by Kostub Deshmukh.
//
//  This software may be modified and distributed under the terms of the
//  MIT license. See the LICENSE file for details.
//

import Foundation

private struct TableEnvironment {
    let name: String?
    var ended = false
    var rowBreaks = 0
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
    private var currentEnv: TableEnvironment?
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
        let start = str.unicodeScalars.drop { CharacterSet.whitespacesAndNewlines.contains($0) }.prefix(2)
        guard start.first == "$" || start.elementsEqual("\\[".unicodeScalars) || start.elementsEqual("\\(".unicodeScalars) else {
            return (str, .display)
        }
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
                if let env = currentEnv, env.name == nil {
                    currentEnv?.ended = true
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
                if currentEnv != nil { return list }
                return buildTable(firstList: list).map(MTMathList.init(atom:))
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

    private mutating func buildFraction(_ fraction: MTFraction, style: MTLineStyle? = nil) -> MTFraction {
        fraction.numerator = buildInternal(true)
        fraction.denominator = buildInternal(true)
        if let style = style {
            fraction.numerator?.insert(MTMathStyle(style: style), at: 0)
            fraction.denominator?.insert(MTMathStyle(style: style), at: 0)
        }
        return fraction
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
            return buildFraction(MTFraction())
        } else if command == "dfrac" {
            return buildFraction(MTFraction(), style: .display)
        } else if command == "tfrac" {
            return buildFraction(MTFraction(), style: .text)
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

            return buildFraction(frac)
        } else if command == "binom" || command == "dbinom" || command == "tbinom" {
            let frac = MTFraction(hasRule: false)
            frac.leftDelimiter = "("
            frac.rightDelimiter = ")"
            return buildFraction(frac)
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
            return buildTable()
        } else if command == "begin" {
            guard let env = self.readEnvironment() else {
                return nil
            }
            if env == "array" { return self.buildArray() }
            let column = env.hasSuffix("matrix*") ? readOption("[lcr]")?.first : nil
            return buildTable(env: env, alignment: column.flatMap(MTColumnAlignment.init(rawValue:)))
        } else if command == "overset" || command == "stackrel" || command == "underset" {
            let limit = self.buildInternal(true)
            guard let base = self.buildInternal(true) else { return nil }
            let op = MTLargeOperator(base: base, spacing: base.atoms.count == 1 ? base.atoms[0].type.operatorSpacingMu : 0)
            if command == "underset" { op.subScript = limit } else { op.superScript = limit }
            return op
        } else if command == "xrightarrow" || command == "xleftarrow" {
            let arrow = MTMathAtomFactory.atom(forLatexSymbol: command == "xrightarrow" ? "longrightarrow" : "longleftarrow")!
            let op = MTLargeOperator(base: MTMathList(atoms: [arrow]), spacing: MTMathAtomType.relation.operatorSpacingMu)
            if self.hasCharacters && string[currentCharIndex] == "[" {
                _ = self.getNextCharacter()
                op.subScript = self.buildInternal(false, stopChar: "]")
            }
            op.superScript = self.buildInternal(true)
            return op
        } else if command == "bmod" {
            let name = MTMathAtomFactory.atom(forLatexSymbol: "mod")!
            return MTLargeOperator(base: MTMathList(atoms: [name]), spacing: MTMathAtomType.binaryOperator.operatorSpacingMu)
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
            guard let boundary = getBoundaryAtom(command, sized: true) else { return nil }
            let inner = MTInner()
            let invisible = MTMathAtomFactory.boundary(forDelimiter: ".")
            let isRight = command.hasSuffix("r")
            inner.leftBoundary = isRight ? invisible : boundary
            inner.rightBoundary = isRight ? boundary : invisible
            inner.innerList = MTMathList()
            inner.delimiterHeight = sizeMultiplier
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

    static let fractionCommands: [String: [Character]] = [
        "over": [],
        "atop": [],
        "choose": ["(", ")"],
        "brack": ["[", "]"],
        "brace": ["{", "}"],
    ]
    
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
        } else if command == "\\" || command == "cr" {
            if currentEnv != nil {
                currentEnv?.rowBreaks += 1
                return list
            }
            if command == "cr" {
                return buildTable(firstList: list, startsNewRow: true).map(MTMathList.init(atom:))
            }
        } else if command == "end" {
            guard let env = currentEnv else {
                setError(.missingBegin, message: "Missing \\begin")
                return nil
            }
            guard let name = readEnvironment() else { return nil }
            guard name == env.name else {
                setError(.invalidEnv, message: "Begin environment name \(env.name ?? "(none)") does not match end name: \(name)")
                return nil
            }
            currentEnv?.ended = true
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
    
    private mutating func readTableCells(firstList: MTMathList?) -> MTMathTable? {
        var rows: [[MTMathList]] = []
        var width = 0
        var first = firstList
        var row: [MTMathList] = []
        while first != nil || (hasCharacters && currentEnv?.ended == false) {
            guard let cell = first ?? buildInternal(false), let state = currentEnv else { return nil }
            first = nil
            guard state.rowBreaks <= 1 else {
                setError(.invalidTableState, message: "Invalid table row transition")
                return nil
            }
            width = max(width, row.count + 1)
            guard Self.tableDimensionsAreWithinLimits(rowCount: rows.count + 1 + state.rowBreaks, columnCount: width) else {
                setError(.tableTooLarge, message: "Table exceeds supported dimensions")
                return nil
            }
            row.append(cell)
            if state.rowBreaks == 1 {
                rows.append(row)
                row = []
                currentEnv?.rowBreaks = 0
            }
        }
        if !row.isEmpty { rows.append(row) }
        return MTMathTable(cells: rows, numColumns: width)
    }

    private mutating func buildTable(
        env: String? = nil, alignment: MTColumnAlignment? = nil,
        firstList: MTMathList? = nil, startsNewRow: Bool = false
    ) -> MTMathAtom? {
        let outer = currentEnv
        currentEnv = TableEnvironment(name: env, rowBreaks: startsNewRow ? 1 : 0)
        defer { currentEnv = outer }

        guard let table = readTableCells(firstList: firstList) else { return nil }
        guard let env else {
            table.interRowAdditionalSpacing = 1
            table.alignments = Array(repeating: .left, count: table.numColumns)
            return table
        }
        guard currentEnv?.ended == true else {
            setError(.missingEnd, message: "Missing \\end")
            return nil
        }

        if let delimiters = MTMathAtomFactory.matrixEnvs[env] {
            table.cellStyle = env == "smallmatrix" ? .script : .text
            table.interColumnSpacing = env == "smallmatrix" ? 6 : 18
            if let alignment {
                table.alignments = Array(repeating: alignment, count: table.numColumns)
            }
            guard delimiters.count == 2 else { return table }
            return MTMathAtomFactory.delimitedTable([table], left: delimiters[0], right: delimiters[1])
        }
        switch env {
        case "eqalign", "split", "aligned", "align", "align*":
            guard env != "split" || table.numColumns <= 2 else {
                setError(.invalidNumColumns, message: "split environment can have at most 2 columns")
                return nil
            }
            table.interRowAdditionalSpacing = 1
            table.alignments = (0..<table.numColumns).map { $0.isMultiple(of: 2) ? .right : .left }
            for row in table.cells {
                for column in stride(from: 1, to: row.count, by: 2) {
                    row[column].insert(MTMathAtom(type: .ordinary, value: ""), at: 0)
                }
            }
        case "displaylines", "gather", "gather*", "equation", "equation*":
            guard table.numColumns == 1 else {
                setError(.invalidNumColumns, message: "\(env) environment can only have 1 column")
                return nil
            }
            table.interRowAdditionalSpacing = 1
        case "eqnarray":
            guard table.numColumns == 3 else {
                setError(.invalidNumColumns, message: "\(env) environment can only have 3 columns")
                return nil
            }
            table.interRowAdditionalSpacing = 1
            table.interColumnSpacing = 18
            table.alignments = [.right, .center, .left]
        case "cases":
            guard table.numColumns == 1 || table.numColumns == 2 else {
                setError(.invalidNumColumns, message: "cases environment can have 1 or 2 columns")
                return nil
            }
            table.interColumnSpacing = 18
            table.cellStyle = .text
            table.alignments = Array(repeating: .left, count: table.numColumns)
            guard let space = MTMathAtomFactory.atom(forLatexSymbol: ",") else { return nil }
            return MTMathAtomFactory.delimitedTable([space, table], left: "{", right: ".")
        default:
            setError(.invalidEnv, message: "Unknown environment \(env)")
            return nil
        }
        return table
    }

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
        let table = buildTable(env: "array") as? MTMathTable
        table?.alignments = columns.compactMap(MTColumnAlignment.init(rawValue:))
        return table
    }

    mutating func getBoundaryAtom(_ command: String, sized: Bool = false) -> MTMathAtom? {
        guard let delimiter = readDelimiter() else {
            setError(.missingDelimiter, message: "Missing delimiter for \\\(command)")
            return nil
        }
        guard let boundary = MTMathAtomFactory.boundary(forDelimiter: delimiter) else {
            let name = sized ? "\\\(command)" : command
            setError(.invalidDelimiter, message: "Invalid delimiter for \(name): \(delimiter)")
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
        let name = self.readString()
        if name.isEmpty, self.hasCharacters, "{}$#%&_| ,>:;!\\".contains(string[currentCharIndex]) {
            return String(self.getNextCharacter())
        }
        return name == "operatorname" && self.readStar() ? "operatorname*" : name
    }

    mutating func readStar() -> Bool {
        guard self.hasCharacters && string[currentCharIndex] == "*" else { return false }
        currentCharIndex = string.index(after: currentCharIndex)
        return true
    }

    mutating func readString() -> String {
        let name = string[currentCharIndex...].prefix { character in
            character.asciiValue.map { ($0 | 0x20) &- 0x61 < 26 } ?? false
        }
        currentCharIndex = name.endIndex
        return String(name)
    }
}
