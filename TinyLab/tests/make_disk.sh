#!/bin/sh
# A disk image for the disk tests: each line of the text file becomes a
# 1024-byte block, the line's text first and zeros after it.
#
#   make_disk.sh <text file> <image>
text=$1
image=$2
: > "$image"
while IFS= read -r line; do
    printf '%s' "$line" | dd bs=1024 count=1 conv=sync 2>/dev/null >> "$image"
done < "$text"
