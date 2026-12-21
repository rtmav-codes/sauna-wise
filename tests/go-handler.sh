#!/bin/sh
# Vercel compiles api/ in a separate module. Regular go test ./... alone
# cannot catch imports that become inaccessible in that layout.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
testdir=$(mktemp -d "${TMPDIR:-/tmp}/saunawise-handler.XXXXXXXX")
trap 'rm -rf -- "$testdir"' EXIT
mkdir "$testdir/api"
cp api/summary.go "$testdir/api/"
cd "$testdir"
go mod init handler
go mod edit -require=saunawise@v0.0.0 -replace="saunawise=$root"
GOPROXY=off go build ./api
echo "Passed separate-module Go handler build."
