struct HighlightTokens {
    struct Node {
        var previous = 0
        var next = 0
        var length = 0
        var name = -1
        var kind: UInt32 = 0
        var bytes: Int32 = -1
        var children = -1

        var isToken: Bool { children >= 0 }
    }

    private(set) var nodes: [Node] = []
    private var bytes: [ByteSet] = []

    subscript(index: Int) -> Node { nodes[index] }

    func length(of list: Int) -> Int { nodes[list].length }

    func first(in list: Int) -> Int { nodes[list].next }

    mutating func makeList() -> Int {
        nodes.append(Node(previous: nodes.count, next: nodes.count))
        return nodes.count - 1
    }

    mutating func makeList(text length: Int) -> Int {
        let list = makeList()
        insert(Node(length: length), after: list, in: list)
        return list
    }

    mutating func bytes(of index: Int, _ text: [UInt8], from start: Int) -> ByteSet {
        if nodes[index].bytes < 0 {
            nodes[index].bytes = Int32(bytes.count)
            bytes.append(ByteSet(of: text[start ..< (start + nodes[index].length)]))
        }
        return bytes[Int(nodes[index].bytes)]
    }

    @discardableResult mutating func insert(_ node: Node, after previous: Int, in list: Int) -> Int {
        var node = node
        (node.previous, node.next) = (previous, nodes[previous].next)
        nodes.append(node)
        let index = nodes.count - 1
        nodes[node.next].previous = index
        nodes[previous].next = index
        nodes[list].length += 1
        return index
    }

    mutating func remove(_ count: Int, after previous: Int, in list: Int) {
        for _ in 0 ..< count {
            let next = nodes[nodes[previous].next].next
            nodes[previous].next = next
            nodes[next].previous = previous
            nodes[list].length -= 1
        }
    }

    mutating func replaceChildren(of index: Int, with list: Int) { nodes[index].children = list }
}
