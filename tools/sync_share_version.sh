#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
    echo "usage: $0 app-plist-file share-plist-file" >&2
    exit 1
fi

for key in CFBundleShortVersionString CFBundleVersion; do
    version=$(/usr/libexec/PlistBuddy -c "Print :$key" "$1")
    if [ -z "$version" ]; then
        echo "Empty $key in $1" >&2
        exit 2
    fi
    current=$(/usr/libexec/PlistBuddy -c "Print :$key" "$2")
    if [ "$current" != "$version" ]; then
        /usr/libexec/PlistBuddy -c "Set :$key $version" "$2"
    fi
done
