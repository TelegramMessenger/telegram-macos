//
//  Created by Mike Griebling on 2022-12-31.
//  Translated from an Objective-C implementation by Kostub Deshmukh.
//
//  This software may be modified and distributed under the terms of the
//  MIT license. See the LICENSE file for details.
//

import Foundation

/**
 The type of atom in a `MTMathList`.
 
 The type of the atom determines how it is rendered, and spacing between the atoms.
 */
enum MTMathAtomType: Int, CustomStringConvertible, Comparable {
    /// A number or text in ordinary format - Ord in TeX
    case ordinary = 1
    /// A number - Does not exist in TeX
    case number
    /// A variable (i.e. text in italic format) - Does not exist in TeX
    case variable
    /// A large operator such as (sin/cos, integral etc.) - Op in TeX
    case largeOperator
    /// A binary operator - Bin in TeX
    case binaryOperator
    /// A unary operator - Does not exist in TeX.
    case unaryOperator
    /// A relation, e.g. = > < etc. - Rel in TeX
    case relation
    /// Open brackets - Open in TeX
    case open
    /// Close brackets - Close in TeX
    case close
    /// A fraction e.g 1/2 - generalized fraction node in TeX
    case fraction
    /// A radical operator e.g. sqrt(2)
    case radical
    /// Punctuation such as , - Punct in TeX
    case punctuation
    /// A placeholder square for future input. Does not exist in TeX
    case placeholder
    /// An inner atom, i.e. an embedded math list - Inner in TeX
    case inner
    /// An underlined atom - Under in TeX
    case underline
    /// An overlined atom - Over in TeX
    case overline
    /// An accented atom - Accent in TeX
    case accent
    
    // Atoms after this point do not support subscripts or superscripts
    
    /// A left atom - Left & Right in TeX. We don't need two since we track boundaries separately.
    case boundary = 101
    
    // Atoms after this are non-math TeX nodes that are still useful in math mode. They do not have
    // the usual structure.
    
    /// Spacing between math atoms. This denotes both glue and kern for TeX. We do not
    /// distinguish between glue and kern.
    case space = 201
    
    /// Denotes style changes during rendering.
    case style
    
    // Atoms after this point are not part of TeX and do not have the usual structure.
    
    /// An table atom. This atom does not exist in TeX. It is equivalent to the TeX command
    /// halign which is handled outside of the TeX math rendering engine. We bring it into our
    /// math typesetting to handle matrices and other tables.
    case table = 1001
    
    var operatorSpacingMu: CGFloat {
        switch self {
        case .relation: return 5
        case .binaryOperator: return 4
        default: return 0
        }
    }

    func isUnary(after previous: MTMathAtomType?) -> Bool {
        guard self == .binaryOperator else { return self == .unaryOperator }
        switch previous {
        case nil, .binaryOperator, .relation, .open, .punctuation, .largeOperator: return true
        default: return false
        }
    }
    
    func isScriptAllowed() -> Bool { self < .boundary }
    
    // we want string representations to be capitalized
    var description: String {
        switch self {
            case .ordinary:       return "Ordinary"
            case .number:         return "Number"
            case .variable:       return "Variable"
            case .largeOperator:  return "Large Operator"
            case .binaryOperator: return "Binary Operator"
            case .unaryOperator:  return "Unary Operator"
            case .relation:       return "Relation"
            case .open:           return "Open"
            case .close:          return "Close"
            case .fraction:       return "Fraction"
            case .radical:        return "Radical"
            case .punctuation:    return "Punctuation"
            case .placeholder:    return "Placeholder"
            case .inner:          return "Inner"
            case .underline:      return "Underline"
            case .overline:       return "Overline"
            case .accent:         return "Accent"
            case .boundary:       return "Boundary"
            case .space:          return "Space"
            case .style:          return "Style"
            case .table:          return "Table"
        }
    }
    
    // comparable support
    static func < (lhs: MTMathAtomType, rhs: MTMathAtomType) -> Bool { lhs.rawValue < rhs.rawValue }
}

/**
 The font style of a character.

 The fontstyle of the atom determines what style the character is rendered in. This only applies to atoms
 of type kMTMathAtomVariable and kMTMathAtomNumber. None of the other atom types change their font style.
 */
enum MTFontStyle:Int {
    /// The default latex rendering style. i.e. variables are italic and numbers are roman.
    case defaultStyle = 0,
    /// Roman font style i.e. \mathrm
    roman,
    /// Bold font style i.e. \mathbf
    bold,
    /// Caligraphic font style i.e. \mathcal
    caligraphic,
    /// Typewriter (monospace) style i.e. \mathtt
    typewriter,
    /// Italic style i.e. \mathit
    italic,
    /// San-serif font i.e. \mathss
    sansSerif,
    /// Fractur font i.e \mathfrak
    fraktur,
    /// Blackboard font i.e. \mathbb
    blackboard,
    /// Bold italic
    boldItalic
}

// MARK: - MTMathAtom

/** A `MTMathAtom` is the basic unit of a math list. Each atom represents a single character
 or mathematical operator in a list. However certain atoms can represent more complex structures
 such as fractions and radicals. Each atom has a type which determines how the atom is rendered and
 a nucleus. The nucleus contains the character(s) that need to be rendered. However the nucleus may
 be empty for certain types of atoms. An atom has an optional subscript or superscript which represents
 the subscript or superscript that is to be rendered.
 
 Certain types of atoms inherit from `MTMathAtom` and may have additional fields.
 */
class MTMathAtom: CustomStringConvertible {
    /** The type of the atom. */
    var type = MTMathAtomType.ordinary
    /** An optional subscript. */
    var subScript: MTMathList? {
        didSet {
            precondition(subScript == nil || self.isScriptAllowed(), "Subscripts not allowed for atom of type \(self.type)")
        }
    }
    /** An optional superscript. */
    var superScript: MTMathList? {
        didSet {
            precondition(superScript == nil || self.isScriptAllowed(), "Superscripts not allowed for atom of type \(self.type)")
        }
    }
    
    /** The nucleus of the atom. */
    var nucleus: String = ""
    
    /// The index range in the MTMathList this MTMathAtom tracks. This is used by the finalizing and preprocessing steps
    /// which fuse MTMathAtoms to track the position of the current MTMathAtom in the original list.
    var indexRange = NSRange(location: 0, length: 0)
    
    /** The font style to be used for the atom. */
    var fontStyle: MTFontStyle = .defaultStyle
    
    fileprivate func finalizeChildren() {
        subScript?.finalize()
        superScript?.finalize()
    }

    init() { }
    
    /// Factory function to create an atom with a given type and value.
    /// - parameter type: The type of the atom to instantiate.
    /// - parameter value: The value of the atoms nucleus. The value is ignored for fractions and radicals.
    init(type:MTMathAtomType, value:String) {
        self.type = type
        self.nucleus = type == .radical ? "" : value
    }
    
    fileprivate var baseDescription: String { nucleus }

    final var description: String {
        var string = baseDescription
        if let superScript {
            string += "^{\(superScript.description)}"
        }
        if let subScript {
            string += "_{\(subScript.description)}"
        }
        return string
    }
    
    // Fuse the given atom with this one by combining their nucleii.
    func fuse(with atom: MTMathAtom) {
        assert(self.subScript == nil, "Cannot fuse into an atom which has a subscript: \(self)");
        assert(self.superScript == nil, "Cannot fuse into an atom which has a superscript: \(self)");
        assert(atom.type == self.type, "Only atoms of the same type can be fused. \(self), \(atom)");
        guard self.subScript == nil, self.superScript == nil, self.type == atom.type
        else { return }
        
        // Update nucleus:
        self.nucleus += atom.nucleus
        
        // Update range:
        self.indexRange.length += atom.indexRange.length
        
        // Update super/subscript:
        self.superScript = atom.superScript
        self.subScript = atom.subScript
    }
    
    /** Returns true if this atom allows scripts (sub or super). */
    func isScriptAllowed() -> Bool { self.type.isScriptAllowed() }
    
}

// MARK: - MTFraction

class MTFraction: MTMathAtom {
    var hasRule: Bool = true
    var leftDelimiter = ""
    var rightDelimiter = ""
    var numerator: MTMathList?
    var denominator: MTMathList?

    var isContinuedFraction: Bool = false
    var alignment: String = "c"
    
    fileprivate override func finalizeChildren() {
        super.finalizeChildren()
        numerator?.finalize()
        denominator?.finalize()
    }

    init(hasRule rule:Bool = true) {
        super.init()
        self.type = .fraction
        self.hasRule = rule
    }
    
    fileprivate override var baseDescription: String {
        var string = self.hasRule ? "\\frac" : "\\atop"
        if !self.leftDelimiter.isEmpty {
            string += "[\(self.leftDelimiter)]"
        }
        if !self.rightDelimiter.isEmpty {
            string += "[\(self.rightDelimiter)]"
        }
        string += "{\(self.numerator?.description ?? "placeholder")}{\(self.denominator?.description ?? "placeholder")}"
        return string
    }
    
}

// MARK: - MTRadical
/** An atom of type radical (square root). */
class MTRadical: MTMathAtom {
    var radicand:  MTMathList?
    
    var degree: MTMathList?
    private var renderedDegree: MTMathListDisplay?

    func degreeDisplay(font: MTFont) -> MTMathListDisplay? {
        if let degree {
            renderedDegree = MTTypesetter.createLineForMathList(degree, font: font, style: .script)
            self.degree = nil
        }
        return renderedDegree
    }
    
    fileprivate override func finalizeChildren() {
        super.finalizeChildren()
        radicand?.finalize()
    }

    override init() {
        super.init()
        self.type = .radical
        self.nucleus = ""
    }
    
    fileprivate override var baseDescription: String {
        var string = "\\sqrt"
        if self.degree != nil {
            string += "[\(self.degree!.description)]"
        }
        if self.radicand != nil {
            string += "{\(self.radicand?.description ?? "placeholder")}"
        }
        return string
    }
}

// MARK: - MTLargeOperator
/** A `MTMathAtom` of type `kMTMathAtom.largeOperator`. */
class MTLargeOperator: MTMathAtom {
    
    /** Indicates whether the limits (if present) should be displayed
     above and below the operator in display mode.  If limits is false
     then the limits (if present) are displayed like a regular subscript/superscript.
     */
    var limits: Bool = false
    var base: MTMathList?
    var spacing: CGFloat = 0
    
    fileprivate override func finalizeChildren() {
        super.finalizeChildren()
        base?.finalize()
    }

    init(base: MTMathList, spacing: CGFloat) {
        super.init(type: .largeOperator, value: "")
        self.limits = true
        if spacing > 0 {
            base.atoms.forEach { $0.type = .ordinary }
            base.insert(MTMathSpace(space: spacing), at: 0)
        }
        self.base = base
        self.spacing = spacing
    }

    func placesLimits(in style: MTLineStyle) -> Bool {
        limits && (base != nil || style == .display || style == .text)
    }
    
    init(value: String, limits: Bool) {
        super.init(type: .largeOperator, value: value)
        self.limits = limits
    }
}

// MARK: - MTInner
/** An inner atom. This denotes an atom which contains a math list inside it. An inner atom
 has optional boundaries. Note: Only one boundary may be present, it is not required to have
 both. */
class MTInner: MTMathAtom {
    var innerList: MTMathList?
    var leftBoundary: MTMathAtom? {
        didSet {
            precondition(leftBoundary == nil || leftBoundary!.type == .boundary, "Left boundary must be of type .boundary")
        }
    }
    var rightBoundary: MTMathAtom? {
        didSet {
            precondition(rightBoundary == nil || rightBoundary!.type == .boundary, "Right boundary must be of type .boundary")
        }
    }

    var delimiterHeight: CGFloat?

    fileprivate override func finalizeChildren() {
        super.finalizeChildren()
        innerList?.finalize()
    }

    override init() {
        super.init()
        self.type = .inner
    }
    
    fileprivate override var baseDescription: String {
        var string = "\\inner"
        if self.leftBoundary != nil {
            string += "[\(self.leftBoundary!.nucleus)]"
        }
        string += "{\(self.innerList!.description)}"
        if self.rightBoundary != nil {
            string += "[\(self.rightBoundary!.nucleus)]"
        }
        return string
    }
}

// MARK: - MTOverLIne
/** An atom with a line over the contained math list. */
class MTOverLine: MTMathAtom {
    var innerList:  MTMathList?
    
    fileprivate override func finalizeChildren() {
        innerList?.finalize()
    }

    override init() {
        super.init()
        self.type = .overline
    }
}

// MARK: - MTUnderLine
/** An atom with a line under the contained math list. */
class MTUnderLine: MTMathAtom {
    var innerList:  MTMathList?
    var isBoxed = false
    
    fileprivate override func finalizeChildren() {
        super.finalizeChildren()
        innerList?.finalize()
    }

    override init() {
        super.init()
        self.type = .underline
    }
}

// MARK: - MTAccent

class MTAccent: MTMathAtom {
    var innerList:  MTMathList?
    /// Indicates if this accent should use stretchy arrow behavior (for \overrightarrow, etc.)
    /// vs short accent behavior (for \vec). Only applies to arrow accents.
    var isStretchy: Bool = false
    /// Indicates if this accent should use wide stretching behavior (for \widehat, \widetilde)
    /// vs regular fixed-size accent behavior (for \hat, \tilde).
    var isWide: Bool = false

    fileprivate override func finalizeChildren() {
        super.finalizeChildren()
        innerList?.finalize()
    }

    init(value: String) {
        super.init()
        self.type = .accent
        self.nucleus = value
    }
}

// MARK: - MTMathSpace
/** An atom representing space.
 Note: None of the usual fields of the `MTMathAtom` apply even though this
 class inherits from `MTMathAtom`. i.e. it is meaningless to have a value
 in the nucleus, subscript or superscript fields. */
class MTMathSpace: MTMathAtom {
    var space: CGFloat = 0
    
    /// Creates a new `MTMathSpace` with the given spacing.
    /// - parameter space: The amount of space in mu units.
    init(space:CGFloat) {
        super.init()
        self.type = .space
        self.space = space
    }
}

/**
 Styling of a line of math
 */
enum MTLineStyle:Int, Comparable {
    /// Display style
    case display
    /// Text style (inline)
    case text
    /// Script style (for sub/super scripts)
    case script
    /// Script script style (for scripts of scripts)
    case scriptOfScript
    
    static func < (lhs: MTLineStyle, rhs: MTLineStyle) -> Bool { lhs.rawValue < rhs.rawValue }
}

// MARK: - MTMathStyle
/** An atom representing a style change.
 Note: None of the usual fields of the `MTMathAtom` apply even though this
 class inherits from `MTMathAtom`. i.e. it is meaningless to have a value
 in the nucleus, subscript or superscript fields. */
class MTMathStyle: MTMathAtom {
    var style: MTLineStyle = .display
    
    init(style:MTLineStyle) {
        super.init()
        self.type = .style
        self.style = style
    }
}

/**
    Alignment for a column of MTMathTable
 */
enum MTColumnAlignment {
    case left
    case center
    case right
}

// MARK: - MTMathTable
/** An atom representing an table element. This atom is not like other
 atoms and is not present in TeX. We use it to represent the `\halign` command
 in TeX with some simplifications. This is used for matrices, equation
 alignments and other uses of multiline environments.
 
 The cells in the table are represented as a two dimensional array of
 `MTMathList` objects. The `MTMathList`s could be empty to denote a missing
 value in the cell. Additionally an array of alignments indicates how each
 column will be aligned.
 */
class MTMathTable: MTMathAtom {
    var alignments = [MTColumnAlignment]()
    var cells = [[MTMathList]]()
    var environment = ""
    var interColumnSpacing: CGFloat = 0
    var interRowAdditionalSpacing: CGFloat = 0
    
    init(environment: String?) {
        super.init()
        self.type = .table
        self.environment = environment ?? ""
    }
    
    override init() {
        super.init()
        self.type = .table
    }
    
    /// Set the alignment of a particular column. The table is automatically resized to
    /// contain this column and any new columns added have their alignment set to center.
    func set(alignment: MTColumnAlignment, forColumn col: Int) {
        if self.alignments.count <= col {
            for _ in self.alignments.count...col {
                self.alignments.append(MTColumnAlignment.center)
            }
        }
        
        self.alignments[col] = alignment
    }
    
    /// Gets the alignment for a given column. If the alignment is not specified it defaults
    /// to center.
    func get(alignmentForColumn col: Int) -> MTColumnAlignment {
        if self.alignments.count <= col {
            return MTColumnAlignment.center
        } else {
            return self.alignments[col]
        }
    }
    
    var numColumns: Int {
        var numberOfCols = 0
        for row in self.cells {
            numberOfCols = max(numberOfCols, row.count)
        }
        return numberOfCols
    }
    
    var numRows: Int { self.cells.count }
}

// MARK: - MTMathList

class MTMathList: CustomStringConvertible {

    var description: String { self.atoms.description }
    
    var atoms = [MTMathAtom]()

    func finalize() {
        var previous: MTMathAtom?
        var count = 0
        for index in atoms.indices {
            let atom = atoms[index]
            atom.finalizeChildren()
            atom.indexRange = NSRange(location: index, length: 1)

            switch atom.type {
            case .binaryOperator:
                if atom.type.isUnary(after: previous?.type) {
                    atom.type = .unaryOperator
                }
            case .relation, .punctuation, .close:
                if previous?.type == .binaryOperator {
                    previous?.type = .unaryOperator
                }
            case .number:
                if let previous, previous.type == .number, previous.subScript == nil, previous.superScript == nil {
                    previous.fuse(with: atom)
                    continue
                }
            default: break
            }
            if count != index {
                atoms[count] = atom
            }
            count += 1
            previous = atom
        }
        atoms.removeLast(atoms.count - count)
        if previous?.type == .binaryOperator {
            previous?.type = .unaryOperator
        }
    }

    init(atoms: [MTMathAtom]) {
        self.atoms.append(contentsOf: atoms)
    }
    
    init(atom: MTMathAtom) {
        self.atoms.append(atom)
    }
    
    init() { }
    
    /// Add an atom to the end of the list.
    /// - parameter atom: The atom to be inserted. This cannot be `nil` and cannot have the type `kMTMathAtomBoundary`.
    /// - precondition: The atom is not of type `kMTMathAtomBoundary`
    func add(_ atom: MTMathAtom?) {
        guard let atom = atom else { return }
        precondition(self.isAtomAllowed(atom), "Cannot add atom of type \(atom.type.rawValue) into mathlist")
        self.atoms.append(atom)
    }
    
    /// Inserts an atom at the given index. If index is already occupied, the objects at index and beyond are
    /// shifted by adding 1 to their indices to make room. An insert to an `index` greater than the number of atoms
    /// is ignored.  Insertions of nil atoms is ignored.
    /// - parameter atom: The atom to be inserted. This cannot be `nil` and cannot have the type `kMTMathAtom.boundary`.
    /// - parameter index: The index where the atom is to be inserted. The index should be less than or equal to the
    ///  number of elements in the math list.
    /// - precondition: The atom is not of type kMTMathAtomBoundary
    func insert(_ atom: MTMathAtom?, at index: Int) {
        guard let atom = atom else { return }
        guard self.atoms.indices.contains(index) || index == self.atoms.endIndex else { return }
        precondition(self.isAtomAllowed(atom), "Cannot add atom of type \(atom.type.rawValue) into mathlist")
        self.atoms.insert(atom, at: index)
    }
    
    /// Append the given list to the end of the current list.
    /// - parameter list: The list to append.
    func append(_ list: MTMathList?) {
        guard let list = list else { return }
        self.atoms += list.atoms
    }
    
    func isAtomAllowed(_ atom: MTMathAtom?) -> Bool { atom?.type != .boundary }
}
