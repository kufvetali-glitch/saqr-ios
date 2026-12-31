#!/bin/bash
# Makes the files that Tools/server.py serves in the tests.
HERE=$(cd "$(dirname "$0")" && pwd); set -e; mkdir -p "$1"; cd "$1"
head -c 41943040 /dev/urandom > big.zip; head -c 6291456 /dev/urandom > slow.iso
echo '<html><meta name=viewport content="width=device-width"><h1><a href="/private.zip">private file</a></h1></html>' > page.html
cp "$HERE"/clip/* .
