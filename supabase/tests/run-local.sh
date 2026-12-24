#!/bin/sh
# Disposable cluster only. Ignore the caller's PG* variables, service and password files.
set -eu
umask 077
cd "$(dirname "$0")"
work=$(mktemp -d "$PWD/.postgres.XXXXXXXX")
run_postgres_tool() {
  env -i PATH="$PATH" HOME="$work" TMPDIR="$work" LC_ALL=C "$@"
}
remove_test_cluster() {
  if [ -f "$work/data/postmaster.pid" ]; then
    run_postgres_tool pg_ctl -D "$work/data" -m fast -w stop || {
      echo "Could not stop the test cluster in $work. Leaving its files in place." >&2
      exit 1
    }
  fi
  rm -rf -- "$work"
}
trap remove_test_cluster EXIT
trap 'exit 1' HUP INT TERM

run_postgres_tool initdb -D "$work/data" -U postgres --encoding=UTF8 --locale=C \
  --auth-local=trust --auth-host=reject --no-sync --no-instructions
cat >> "$work/data/postgresql.conf" <<EOF
listen_addresses = ''
unix_socket_directories = '$(printf '%s' "$work" | sed "s/'/''/g")'
unix_socket_permissions = 0700
port = 55432
EOF
run_postgres_tool pg_ctl -D "$work/data" -l "$work/postgres.log" -w start || {
  cat "$work/postgres.log" >&2
  exit 1
}
run_postgres_tool psql -X -w -h "$work" -p 55432 -U postgres -d postgres -v socket_dir="$work" -qAt -f local.sql
if [ "${1:-}" = "--with-api" ]; then
  node ../../tests/local-stack.mjs "$work" "${2:-}"
fi
