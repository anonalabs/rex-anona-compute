#!/usr/bin/env bash
# Tests the plugin in a throwaway Rex server. Your own Rex server, its
# configuration and your Anona account are not touched.
#
#   tests/run.sh              needs rex on PATH
#   REX=/path/to/rex tests/run.sh
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
rex=${REX:-rex}
tmp=$(mktemp -d)
export FAKE_LOG=$tmp/calls.log
unset REX_SESSION REX_BLOCK REX_CLIENT REX_CONFIG
# Panes start a login shell. Keep your own startup files out of the result.
mkdir "$tmp/home"
echo "PATH=\$PATH:$root/tests" | tee "$tmp/home/.profile" > "$tmp/home/.zshrc"
export HOME=$tmp/home SHELL=/bin/sh

cleanup() {
  "$rex" -S "$tmp/s.sock" server stop --force >/dev/null 2>&1 ||
    "$rex" -S "$tmp/s.sock" server stop >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT

# 1. It loads the way people install it, and defines what it should.
mkdir -p "$tmp/config/plugins"
ln -s "$root" "$tmp/config/plugins/anona-compute"
echo 'require("plugins.anona-compute").setup{ keys = { anona_new = "ctrl+shift+a" } }' > "$tmp/config/init.lua"
check=$("$rex" config check "$tmp/config/init.lua" 2>&1) || { echo "$check"; exit 1; }
grep -E "^(actions|bindings):" <<<"$check"
if grep -iE '^ *(error|warning)' <<<"$check"; then exit 1; fi

# 2. The actions behave.
"$rex" -S "$tmp/s.sock" server start --state-dir "$tmp/state" --config "$tmp/config/init.lua" \
  --env "FAKE_LOG=$FAKE_LOG" >/dev/null
session=$("$rex" -S "$tmp/s.sock" new tests)
# The tests call setup() again to change options, which redefines the actions.
"$rex" -S "$tmp/s.sock" do -s "$session" "$root/tests/test.lua" root="$root" log="$FAKE_LOG" \
  2> >(grep -v 'is already defined at' >&2)
