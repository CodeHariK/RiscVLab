#!/bin/sh
# Downloads stock xv6 (MIT's xv6-riscv) into src/, at the commit this
# project was checked against. src/ is not committed (see .gitignore);
# run this once before build.sh. xv6 itself is not changed: build.sh
# only passes options to its Makefile.

set -e
cd "$(dirname "$0")"

XV6_URL=https://github.com/mit-pdos/xv6-riscv.git
XV6_COMMIT=fa2ddcb7ca87a77af579380a6eafd5aff163b44f

if [ ! -d src/.git ]; then
    git clone "$XV6_URL" src
fi
cd src
git checkout --quiet "$XV6_COMMIT"
echo "xv6 ready at $(pwd) ($(git rev-parse --short HEAD))"
