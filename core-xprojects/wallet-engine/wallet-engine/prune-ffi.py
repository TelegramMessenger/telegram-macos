import re
import sys
from collections import defaultdict
from pathlib import Path


COMMENTS_AND_STRINGS = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\])*"', re.DOTALL)
IDENTIFIER = re.compile(r'[A-Za-z_]\w*', re.ASCII)
DECLARATION = re.compile(
    r'(?:(public|open|private|fileprivate) )?(?:final |indirect )?'
    r'(class|enum|extension|func|let|protocol|struct|typealias) (\w+)\b'
)
WRAPPER = re.compile(r'(?:open func (\w+)|public static func (\w+)|public convenience (init))\(')
NATIVE_CALL = re.compile(r'\buniffi_wallet_engine_fn_((?:func|method|constructor)_\w+)(?<!_uniffi_trait_display)\(')
CALLBACK_INIT = re.compile(r'\buniffi_wallet_engine_fn_init_callback_vtable_(\w+)\(')
CHECKSUM = re.compile(
    r'^    if \(uniffi_wallet_engine_checksum_(\w+)\(\) != \d+\) \{\n'
    r'        return InitializationResult\.apiChecksumMismatch\n'
    r'    \}\n',
    re.MULTILINE,
)


def code_lines(source):
    masked = COMMENTS_AND_STRINGS.sub(lambda match: re.sub(r'[^\n]', ' ', match[0]), source)
    return masked.splitlines()


def brace_depths(code):
    depths = [0]
    for line in code:
        depth = depths[-1] + line.count('{') - line.count('}')
        if depth < 0:
            raise ValueError('unexpected closing brace in generated Swift')
        depths.append(depth)
    if depths[-1] != 0:
        raise ValueError('unbalanced braces in generated Swift')
    return depths


def declaration_start(lines, index):
    while index:
        previous = lines[index - 1].strip()
        if previous.startswith(('//', '@')):
            index -= 1
        elif (
            previous == '#endif'
            and index >= 3
            and lines[index - 2].strip() == '@_documentation(visibility: private)'
            and lines[index - 3].strip() == '#if swift(>=5.8)'
        ):
            index -= 3
        elif previous == '*/':
            index -= 1
            while index and lines[index - 1].lstrip().startswith('*'):
                index -= 1
            if not index or lines[index - 1].strip() != '/**':
                raise ValueError('unexpected documentation in generated Swift')
            index -= 1
        else:
            break
    return index


def declaration_end(code, depths, index):
    level = depths[index]
    for end in range(index, len(code)):
        if '{' in code[end] and depths[end] == level:
            for closing in range(end + 1, len(depths)):
                if depths[closing] == level:
                    return closing
    raise ValueError(f'expected a declaration body at line {index + 1}')


def delete_ranges(lines, ranges):
    result = []
    previous = 0
    for start, end in sorted(ranges):
        if start < previous:
            raise ValueError('overlapping generated Swift declarations')
        result.extend(lines[previous:start])
        previous = end
    result.extend(lines[previous:])
    return ''.join(result)


def select_wrappers(source, allowed):
    lines = source.splitlines(keepends=True)
    code = code_lines(source)
    depths = brace_depths(code)
    callbacks = set(CALLBACK_INIT.findall('\n'.join(code)))
    found = set()
    kept = set()
    ranges = []
    requirements = defaultdict(list)
    owner = None

    for index, line in enumerate(code):
        depth = depths[index]
        top_level = DECLARATION.match(line) if depth == 0 else None
        if top_level and top_level[2] in {'class', 'protocol'}:
            owner = top_level[3]
        if depth == 1:
            requirement = re.match(r'    func (\w+)\(', line)
            if requirement:
                requirements[owner, requirement[1]].append(index)
        if top_level and top_level.groups()[:2] == ('public', 'func'):
            name = top_level[3]
        elif depth == 1 and (method := WRAPPER.match(line)):
            name = next(group for group in method.groups() if group)
        else:
            continue

        end = declaration_end(code, depths, index)
        calls = NATIVE_CALL.findall('\n'.join(code[index:end]))
        if not calls:
            continue
        if len(calls) != 1 or calls[0] in found:
            raise ValueError(f'expected one unique native call for {name}')
        call = calls[0]
        found.add(call)

        if call in allowed or any(call.startswith(f'method_{host}_') for host in callbacks):
            kept.add(call)
            continue
        ranges.append((declaration_start(lines, index), end))
        if depth == 1 and call.startswith('method_'):
            matches = requirements[owner + 'Protocol', name]
            if len(matches) != 1:
                raise ValueError(f'expected one protocol requirement for {owner}.{name}')
            requirement = matches[0]
            ranges.append((declaration_start(lines, requirement), requirement + 1))

    expected = set(NATIVE_CALL.findall('\n'.join(code)))
    if found != expected or not allowed <= found:
        raise ValueError(f'native wrapper inventory mismatch: {sorted((expected - found) | (allowed - found))}')
    checksums = CHECKSUM.findall(source)
    if len(checksums) != len(found) or set(checksums) != found:
        raise ValueError('generated checksums do not match the native wrapper inventory')
    selected = delete_ranges(lines, ranges)
    return CHECKSUM.sub(lambda match: match[0] if match[1] in kept else '', selected)


def select_declarations(source, external_types):
    lines = source.splitlines(keepends=True)
    code = code_lines(source)
    depths = brace_depths(code)
    declarations = defaultdict(list)
    roots = set(external_types)

    for index, line in enumerate(code):
        declaration = DECLARATION.match(line) if depths[index] == 0 else None
        if not declaration:
            continue
        access, kind, name = declaration.groups()
        start = declaration_start(lines, index)
        if access is None and start > 0 and code[start - 1] == 'public':
            access = 'public'
            start = declaration_start(lines, start - 1)
        end = index + 1
        if kind != 'typealias' and (kind != 'let' or '{' in line):
            end = declaration_end(code, depths, index)
        if kind == 'extension' and start > 0 and code[start - 1] == '#if compiler(>=6)':
            if end == len(code) or code[end] != '#endif':
                raise ValueError(f'expected a conditional Sendable extension for {name}')
            start -= 1
            end += 1
        body = '\n'.join(code[index:end])
        declarations[name].append((start, end, set(IDENTIFIER.findall(body))))
        is_nested_converter = name.startswith(('FfiConverterOption', 'FfiConverterSequence', 'FfiConverterDictionary'))
        if (
            (access not in {'public', 'open'} and kind != 'extension' and not is_nested_converter)
            or name.startswith('uniffi')
            or NATIVE_CALL.search(body)
        ):
            roots.add(name)

    if not external_types <= declarations.keys():
        raise ValueError(f'missing generated types: {sorted(external_types - declarations.keys())}')

    reachable = set()
    pending = list(roots)
    while pending:
        name = pending.pop()
        if name in reachable:
            continue
        reachable.add(name)
        for _, _, references in declarations[name]:
            pending.extend((references & declarations.keys()) - reachable)

    return delete_ranges(lines, (
        (start, end)
        for name, blocks in declarations.items()
        if name not in reachable
        for start, end, _ in blocks
    ))


def main():
    if len(sys.argv) != 3:
        sys.exit('Usage: prune-ffi.py ALLOW_LIST GENERATED_SWIFT')
    manifest_path, source_path = map(Path, sys.argv[1:])
    entries = manifest_path.read_text(encoding='utf-8').splitlines()
    if not entries or len(entries) != len(set(entries)) or any(not IDENTIFIER.fullmatch(entry) for entry in entries):
        raise ValueError('expected a unique list of declarations in the wallet binding allow-list')
    native = {name for name in entries if name.startswith(('func_', 'method_', 'constructor_'))}
    external_types = set(entries) - native
    source = source_path.read_bytes().decode('utf-8')
    pruned = select_declarations(select_wrappers(source, native), external_types)
    code = '\n'.join(code_lines(pruned))
    checksums = CHECKSUM.findall(pruned)
    if len(checksums) != len(set(checksums)) or set(checksums) != set(NATIVE_CALL.findall(code)):
        raise ValueError('pruned checksums do not match the retained native wrappers')
    sys.stdout.buffer.write(pruned.encode('utf-8'))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError) as error:
        sys.exit(f'prune-ffi: {error}')
