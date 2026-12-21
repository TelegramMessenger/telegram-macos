#include "CodeHighlightNative.h"
#include "../../../../submodules/libprisma/libprisma/SyntaxHighlighter.h"
#include <algorithm>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <array>
#include <limits>
#include <string_view>

namespace {
constexpr size_t maximumCodeBytes = 65536;
constexpr size_t maximumGrammarBytes = 16 * 1024 * 1024;
constexpr size_t maximumNodes = 65536;
constexpr uint32_t missingOffset = std::numeric_limits<uint32_t>::max();
constexpr std::array<std::string_view, 31> kinds = {
    "comment", "block-comment", "prolog", "doctype", "cdata", "punctuation",
    "property", "tag", "boolean", "number", "constant", "symbol", "deleted",
    "selector", "attr-name", "string", "char", "builtin", "inserted", "operator",
    "entity", "url", "atrule", "attr-value", "keyword", "function-definition", "class-name",
    "function", "regex", "important", "variable"
};

uint32_t kindFor(std::string_view name) {
    const auto found = std::find(kinds.begin(), kinds.end(), name);
    return found == kinds.end() ? 0 : uint32_t(found - kinds.begin() + 1);
}

bool makeOffsets(std::string_view code, std::vector<uint32_t>& offsets) {
    offsets.assign(code.size() + 1, missingOffset);
    uint32_t utf16 = 0;
    for (size_t offset = 0; offset < code.size();) {
        const auto first = uint8_t(code[offset]);
        const size_t length = first < 0x80 ? 1 : first >= 0xc2 && first <= 0xdf ? 2 : first >= 0xe0 && first <= 0xef ? 3 : first >= 0xf0 && first <= 0xf4 ? 4 : 0;
        if (length == 0 || length > code.size() - offset) return false;
        uint32_t scalar = first & (length == 1 ? 0x7f : length == 2 ? 0x1f : length == 3 ? 0x0f : 0x07);
        for (size_t i = 1; i < length; ++i) {
            const auto byte = uint8_t(code[offset + i]);
            if ((byte & 0xc0) != 0x80) return false;
            scalar = (scalar << 6) | (byte & 0x3f);
        }
        if ((length == 2 && scalar < 0x80) || (length == 3 && scalar < 0x800) || (length == 4 && scalar < 0x10000) || scalar > 0x10ffff || (scalar >= 0xd800 && scalar <= 0xdfff)) return false;
        offsets[offset] = utf16;
        utf16 += scalar > 0xffff ? 2 : 1;
        offset += length;
    }
    offsets[code.size()] = utf16;
    return true;
}

struct Flattener {
    std::string_view code;
    const std::vector<uint32_t>& offsets;
    uint32_t *output;
    size_t capacity;
    size_t count = 0;
    size_t byteOffset = 0;
    size_t nodes = 0;

    bool visit(const TokenListNode& node, uint32_t inherited, size_t depth) {
        if (++nodes > maximumNodes || depth > 64) return false;
        if (node.isSyntax()) {
            const auto& syntax = dynamic_cast<const Syntax&>(node);
            uint32_t kind = kindFor(syntax.alias());
            if (kind == 0) kind = kindFor(syntax.type());
            if (kind == 0) kind = inherited;
            for (const auto& child : syntax) {
                if (!visit(child, kind, depth + 1)) return false;
            }
            return true;
        }
        const auto& text = dynamic_cast<const Text&>(node).value();
        if (byteOffset > code.size() || text.size() > code.size() - byteOffset || code.substr(byteOffset, text.size()) != text) return false;
        const auto start = offsets[byteOffset];
        byteOffset += text.size();
        const auto end = offsets[byteOffset];
        if (start == missingOffset || end == missingOffset) return false;
        if (inherited == 0 || start == end) return true;
        if (count > 0 && output[(count - 1) * 3 + 2] == inherited && output[(count - 1) * 3] + output[(count - 1) * 3 + 1] == start) {
            output[(count - 1) * 3 + 1] += end - start;
            return true;
        }
        if (count >= capacity) return false;
        output[count * 3] = start;
        output[count * 3 + 1] = end - start;
        output[count * 3 + 2] = inherited;
        ++count;
        return true;
    }
};
}

namespace {
std::mutex tokenizersLock;
std::unordered_map<uint64_t, std::shared_ptr<SyntaxHighlighter>> tokenizers;
uint64_t nextTokenizer = 0;

std::shared_ptr<SyntaxHighlighter> findTokenizer(uint64_t tokenizer) {
    std::lock_guard<std::mutex> guard(tokenizersLock);
    auto found = tokenizers.find(tokenizer);
    return found == tokenizers.end() ? nullptr : found->second;
}
}

uint64_t CHCreate(const uint8_t *grammar, size_t count) {
    if (grammar == nullptr || count == 0 || count > maximumGrammarBytes) return 0;
    try {
        auto highlighter = std::make_shared<SyntaxHighlighter>(std::string(reinterpret_cast<const char *>(grammar), count));
        std::lock_guard<std::mutex> guard(tokenizersLock);
        const uint64_t tokenizer = ++nextTokenizer;
        tokenizers.emplace(tokenizer, std::move(highlighter));
        return tokenizer;
    } catch (...) {
        return 0;
    }
}

void CHDestroy(uint64_t tokenizer) {
    std::shared_ptr<SyntaxHighlighter> removed;
    {
        std::lock_guard<std::mutex> guard(tokenizersLock);
        auto found = tokenizers.find(tokenizer);
        if (found == tokenizers.end()) return;
        removed = std::move(found->second);
        tokenizers.erase(found);
    }
}

int32_t CHTokenize(uint64_t tokenizer, const uint8_t *code, size_t count, const char *language, uint32_t *output, size_t maximumSpans) {
    if (code == nullptr || language == nullptr || output == nullptr || count > maximumCodeBytes || maximumSpans > 16384) return -1;
    try {
        const auto highlighter = findTokenizer(tokenizer);
        if (!highlighter) return -1;
        const std::string text(reinterpret_cast<const char *>(code), count);
        std::vector<uint32_t> offsets;
        if (!makeOffsets(text, offsets)) return -1;
        const auto started = std::chrono::steady_clock::now();
        auto tokens = highlighter->tokenize(text, language);
        if (std::chrono::steady_clock::now() - started >= std::chrono::milliseconds(500)) return -1;
        Flattener flattener{text, offsets, output, maximumSpans};
        for (const auto& token : tokens) {
            if (!flattener.visit(token, 0, 0)) return -1;
        }
        return flattener.byteOffset == text.size() ? int32_t(flattener.count) : -1;
    } catch (...) {
        return -1;
    }
}
