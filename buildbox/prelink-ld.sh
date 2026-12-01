#!/bin/sh
case "$(basename "$0")" in
    *++*) driver=clang++ ;;
    *) driver=clang ;;
esac
output=
previous=
for arg in "$@"; do
    case "$arg" in
        -emit-library|-emit-executable) driver=swiftc ;;
    esac
    [ "$previous" = "-o" ] && output="$arg"
    previous="$arg"
done
real="$(xcrun -f "$driver")" || exit 1
for arg in "$@"; do
    if [ "$arg" = "-r" ]; then
        exec "$real" "$@" -Xlinker -keep_private_externs
    fi
done
case "$output" in
    *.framework/*) ;;
    */SharedCore)
        "$real" "$@" || exit $?
        record="$output.link-record"
        { printf '%s\0' "$PWD" "$0"; printf '%s\0' "$@"; } > "$record.tmp" && mv -f "$record.tmp" "$record" || exit 1
        exit 0
        ;;
esac
exec "$real" "$@"
