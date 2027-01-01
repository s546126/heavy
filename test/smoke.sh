#!/bin/bash
# Runs heavy and rgo for real against a temporary lock and a local stand-in for ssh and go.
# Usage: test/smoke.sh
set -u
bin=$(cd "$(dirname "$0")/../bin" && pwd)
tmp=$(mktemp -d); tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
export HEAVY_LOCK="$tmp/heavy.lock"
unset HEAVY_HELD RGO_HOST RGO_EXCLUDE
pass=0 fail=0
check() { # check NAME EXPECTED ACTUAL
  if [ "$2" = "$3" ]; then pass=$((pass + 1)); echo "ok    $1"
  else fail=$((fail + 1)); printf 'FAIL  %s\n      expected: %s\n      actual:   %s\n' "$1" "$2" "$3"; fi
}
# Run a command, kill it after N seconds, report "timeout" if it had to be killed.
limit() {
  local seconds=$1; shift
  perl -e 'my $s = shift; my $p = fork // die; if (!$p) { setpgrp; exec @ARGV or exit 127 }
    $SIG{ALRM} = sub { kill "KILL", -$p; print "timeout\n"; exit 124 }; alarm $s; waitpid $p, 0; exit($? >> 8)' "$seconds" "$@"
}

# heavy
"$bin/heavy" sh -c 'exit 7'; check "heavy returns the command's exit status" 7 $?
"$bin/heavy" 2>/dev/null; check "heavy without a command is a usage error" 64 $?
check "heavy keeps arguments intact" "a b|c" "$("$bin/heavy" printf '%s|%s' 'a b' c)"
check "heavy inside heavy does not deadlock" nested "$(limit 5 "$bin/heavy" "$bin/heavy" echo nested 2>/dev/null)"

cat > "$tmp/critical.sh" <<'EOF'
mkdir "$1/inside" 2>/dev/null || echo overlap >> "$1/overlap"
sleep 0.05
rmdir "$1/inside" 2>/dev/null
echo done >> "$1/done"
EOF
for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do "$bin/heavy" bash "$tmp/critical.sh" "$tmp" 2>> "$tmp/wait" & done
wait
check "12 parallel heavy jobs all ran" 12 "$(grep -c "done" "$tmp/done")"
check "no two heavy jobs overlapped" no "$([ -e "$tmp/overlap" ] && echo yes || echo no)"
check "waiting jobs say so" yes "$(grep -q 'another heavy job is running' "$tmp/wait" && echo yes || echo no)"

# rgo: ssh runs the remote command here with its own HOME; go reports where and how it was called
mkdir -p "$tmp/fake" "$tmp/remote"
cat > "$tmp/fake/ssh" <<EOF
#!/bin/bash
while [ "\$1" = -o ]; do shift 2; done
echo "\$1" > "$tmp/host"; shift
cd "$tmp/remote" && HOME="$tmp/remote" exec bash -c "\$*"
EOF
cat > "$tmp/fake/go" <<'EOF'
#!/bin/bash
echo "${PWD#"$HOME"/}"
printf '[%s]' "$@"; echo
[ "$1" != fail ] || exit 3
EOF
chmod +x "$tmp/fake/ssh" "$tmp/fake/go"
export PATH="$tmp/fake:$PATH" RGO_HOST=builder

repo() { # repo DIR : a git repo with files that must and must not be sent
  mkdir -p "$1/sub dir" "$1/node_modules" "$1/docs" "$1/apple"
  git -C "$1" init -q
  echo secret.txt > "$1/.gitignore"; echo docs > "$1/.rgoignore"
  touch "$1/go.mod" "$1/secret.txt" "$1/node_modules/x" "$1/docs/x" "$1/apple/x" "$1/sub dir/a.go"
}
repo "$tmp/plain"
cd "$tmp/plain" || exit 1
out=$(RGO_EXCLUDE=apple "$bin/rgo" test -run 'A|B c' ./...)
check "rgo runs go in the synced repo with its arguments" $'rgo/plain\n[test][-run][A|B c][./...]' "$out"
check "rgo uses RGO_HOST" builder "$(cat "$tmp/host")"
check "rgo leaves out ignored files" "./.gitignore ./.rgoignore ./go.mod ./sub dir/a.go" \
  "$(cd "$tmp/remote/rgo/plain" && find . -type f | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
"$bin/rgo" fail >/dev/null; check "rgo returns go's exit status" 3 $?
rm "sub dir/a.go"; touch new.go; "$bin/rgo" vet >/dev/null
check "rgo mirrors added and deleted files" "no yes" \
  "$([ -e "$tmp/remote/rgo/plain/sub dir/a.go" ] && echo yes || echo no) $([ -e "$tmp/remote/rgo/plain/new.go" ] && echo yes || echo no)"
cd "sub dir" || exit 1
check "rgo keeps a subdirectory with a space" "rgo/plain/sub dir" "$("$bin/rgo" vet 2>&1 | head -1)"
ln -s "$tmp/plain" "$tmp/link"; cd "$tmp/link" || exit 1
check "rgo works through a symlinked path" rgo/plain "$("$bin/rgo" vet 2>&1 | head -1)"

# shellcheck disable=SC2016 # the $( ) must stay literal
odd='odd $(touch PWNED) name'
repo "$tmp/$odd"; cd "$tmp/$odd" || exit 1
check "rgo handles an odd repo name" "[vet]" "$("$bin/rgo" vet 2>&1 | tail -1)"
check "rgo does not run code from a repo name" "" "$(find "$tmp/remote" -name PWNED)"
printf '#!/bin/bash\nexit 255\n' > "$tmp/fake/ssh"
check "rgo names RGO_HOST when the host is unreachable" yes "$("$bin/rgo" vet 2>&1 | grep -q RGO_HOST && echo yes || echo no)"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
