#!/usr/bin/env bash
# Copyright 2026 Anthropic PBC
# SPDX-License-Identifier: Apache-2.0

# Usage: smoke.sh [ANTT] [--check-layout] [macos|ios|ios-simulator FILE]
# Needs build/mounts from bootstrap/mounts/generate.sh. The default runs
# on this Mac. Device builds still need a provisioned app and developer signature.

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
source "$here/../modules.sh"
antt=$here/../../../antt/target/release/antt
case ${1-} in
  ""|macos|ios|ios-simulator|--check-layout) ;;
  *) antt=$1; shift ;;
esac
check_only=false
if [[ ${1-} == --check-layout ]]; then check_only=true; shift; fi
if (( $# != 2 )) && { (( $# != 0 )) || "$check_only"; }; then
  echo "usage: $0 [ANTT] [--check-layout] [macos|ios|ios-simulator FILE]" >&2
  exit 2
fi
case ${1-macos} in
  macos) dest=mac ;;
  ios) dest=device ;;
  ios-simulator) dest=simulator ;;
  *) echo "unknown destination: $1" >&2; exit 2 ;;
esac
work=$(mktemp -d "$here/backend/smoke.XXXXXX")
trap 'rm -rf "$work"' EXIT

mkdir "$work/src"
jq '.name = "Build" | .mounts.RattleMiniArm64Tests = "../tests"
    | .mounts.RattleMiniArm64Proof = "../../proof"' \
  "$here/backend/tests/antt-project.json" > "$work/antt-project.json"

# Evaluates the test library's NAME, of type TYPE, and prints its normal form.
smoke_value() {
  local module=$1 type=$2 value=$3
  printf 'pub mod %s\n' "$module" >> "$work/src/Lib.antt"
  cat > "$work/src/$module.antt" <<SOURCE
from Prim.Native.Nat use ℕ
from RattleDarwinProcess.MachO use $dest
from RattleMiniArm64Tests.Smoke use smoke_hints, smoke_layout, smoke_piece, smoke_piece_count
from std.List use List
from std.Option use Option

pub value : $type
value = $value
SOURCE
  "$antt" nf --no-cache --whole "$work/src/$module.antt" value 2> "$work/$module.log" || {
    cat "$work/$module.log" >&2
    "$antt" check --no-cache "$work/src/$module.antt" >&2
    exit 1
  }
}

# Applies the backend's theorem to a signed file, and runs it in the model. Signing changes the
# header, so each image must pass its own check.
check_image() {
  local rows scenario wrap launch stack check image=$1
  apple_image "$dest" "$image" < "$work/pieces" > "$work/src/Image.antt"
  rows=$(image_words "$image")
  printf 'pub mod Image\npub mod Runs\n' >> "$work/src/Lib.antt"
  cat > "$work/src/Runs.antt" <<SOURCE
from Prim.Native.Nat use ℕ
from RattleDarwinProcess.Launch use is_valid_launch, with_inputs
from RattleDarwinProcess.Launchable use sample_table
from RattleDarwinProcess.MachO use $dest, MachOFile, matches_executable_bytes
from RattleDarwinProcess.Process use DarwinProcess, init_process, traps
from RattleDarwinProcessTests.Running use Reached, run_calls
from RattleMiniArm64.MachO use linkedit_layout
from RattleMiniArm64Tests.Runs use
    MatchesMIR, Overflowed, actions, closed_stdout, constrained_stack, interrupted_dup, match_run,
    other_fd, query_stack, run_guard, run_to_overflow, short_stack, short_write, smoke_launch,
    startup, success, valid_dup
from RattleMiniArm64Tests.Smoke use smoke_image
from native.List use replicate
from std.Bool use false, true
from std.List use List, [], ◌∷◌
from std.Option use get
from std.Path use refl, ◌≡◌

abbrev layout : ℕ × ℕ × ℕ × ℕ
layout = get ($layout) tt

abbrev file : MachOFile
file = smoke_image $dest layout [
$rows
]

abbrev queried : Reached short_stack (init_process file short_stack)
unfolding sample_table with_inputs linkedit_layout replicate Rattle.base.specs.Item.child_id
queried = get (query_stack file short_stack) tt
SOURCE
  for scenario in success short_write closed_stdout other_fd interrupted_dup valid_dup; do
    cat >> "$work/src/Runs.antt" <<SOURCE

pub launch_$scenario : is_valid_launch $dest file (smoke_launch $scenario) ≡ true
unfolding sample_table matches_executable_bytes linkedit_layout replicate Rattle.base.specs.Item.child_id
launch_$scenario = refl

abbrev entry_$scenario : Reached (smoke_launch $scenario) (init_process file (smoke_launch $scenario))
unfolding sample_table with_inputs linkedit_layout replicate Rattle.base.specs.Item.child_id
entry_$scenario = get (startup file layout.2 $scenario) tt

abbrev path_$scenario : Reached (smoke_launch $scenario) entry_$scenario.0
unfolding sample_table with_inputs linkedit_layout replicate Rattle.base.specs.Item.child_id
path_$scenario = get (run_calls (smoke_launch $scenario) (actions $scenario) entry_$scenario.0) tt

pub run_$scenario : MatchesMIR file layout.2 $scenario
unfolding sample_table with_inputs linkedit_layout replicate Rattle.base.specs.Item.child_id
run_$scenario = match_run file layout.2 $scenario entry_$scenario path_$scenario refl refl refl refl
SOURCE
  done
  for wrap in startup false true; do
    if [[ $wrap == startup ]]; then
      launch=short_stack
      stack=queried.0
      check="run_to_overflow stack_$wrap"
    else
      launch='(smoke_launch success)'
      stack="constrained_stack $wrap entry_success.0"
      check="run_guard file layout.3 stack_$wrap"
    fi
    cat >> "$work/src/Runs.antt" <<SOURCE

abbrev stack_$wrap : DarwinProcess
stack_$wrap = $stack

abbrev guard_$wrap : Reached $launch stack_$wrap
unfolding sample_table with_inputs linkedit_layout replicate Rattle.base.specs.Item.child_id
guard_$wrap = get ($check) tt

overflow_$wrap : Overflowed $launch stack_$wrap guard_$wrap
unfolding sample_table with_inputs linkedit_layout replicate Rattle.base.specs.Item.child_id
overflow_$wrap = record {
  no_writes = refl;
  no_calls = refl;
  trapped = traps 0 _ _ 1 refl refl refl;
}
SOURCE
  done
  "$antt" check --no-cache -j 4 "$work/src/Image.antt"
  "$antt" check --no-cache -j 4 "$work/src/Runs.antt"
}

layout=$(smoke_value Places 'Option (ℕ × ℕ × ℕ × ℕ)' smoke_layout)
count=$(smoke_value Count 'ℕ' smoke_piece_count)
for ((index = 0; index < count; index++)); do
  piece=$(smoke_value "Piece$index" 'Option (List ℕ)' "smoke_piece $dest $index")
  case $piece in
    std.Option.some*) ;;
    *) echo "piece $index has no value: $piece" >&2; exit 1 ;;
  esac
  words=$({ grep -oE '[0-9]+' || [ $? = 1 ]; } <<< "${piece#std.Option.some}")
  if [[ -n $words ]]; then printf '%s\n' "$words" >> "$work/words"; fi
  if [[ -n $words ]]; then words=" ${words//$'\n'/, } "; fi
  printf '  [%s],\n' "$words" >> "$work/pieces"
done

for input in Whole:source Statics:ids; do
  printf 'pub from RattleMiniArm64Tests.Smoke use smoke_%s as value\n' "${input#*:}" > "$work/src/${input%:*}.antt"
done
# The theorem is about the hints' value, as `assemble.sh` gives it.
hints=$(smoke_value Hints RattleMiniArm64.Directory.Hints smoke_hints)
cat > "$work/src/Layout.antt" <<SOURCE
abbrev pub value : RattleMiniArm64.Directory.Hints
value = $hints
SOURCE
cp "$here/Compiled.antt" "$work/src"
printf 'pub mod %s\n' Whole Statics Layout Compiled >> "$work/src/Lib.antt"
if "$check_only"; then
  check_image "$2"
  exit 0
fi

# Each word is 8 bytes, least significant first.
{ echo 'obase=16'; cat "$work/words"; } | bc \
  | awk '{ h = sprintf("%016s", $0); gsub(/ /, "0", h); for (i = 15; i >= 1; i -= 2) printf "%s", substr(h, i, 2) }' \
  | xxd -r -p > "$work/smoke"
chmod +x "$work/smoke"

codesign -s - "$work/smoke"
codesign --verify --strict "$work/smoke"
check_image "$work/smoke"
if (( $# == 2 )); then
  mv -- "$work/smoke" "$2"
  echo "checked $1 layout in $2"
  exit 0
fi

expect_exit() {
  local status=0
  "$work/smoke" || status=$?
  if (( status != $1 )); then
    echo "expected exit $1, got $status" >&2
    exit 1
  fi
}

# Occupying fd 100 changes F_DUPFD's result. Opening fd 9999 makes dup succeed.
limit=$(ulimit -Sn)
if [[ $limit != unlimited ]] && (( limit < 10000 )); then ulimit -Sn 10000; fi
printf 'ARM64_STAGE0_OK\n' > "$work/expected"
expect_exit 42 > "$work/normal"
expect_exit 1 >&-
expect_exit 2 100</dev/null > "$work/fcntl"
expect_exit 3 9999</dev/null > "$work/dup"
# Nobody reads this pipe once `true` has ended. SIGPIPE would give 141.
{ sleep 1; expect_exit 1; } | true
for output in normal fcntl dup; do cmp "$work/expected" "$work/$output"; done
echo "smoke: ARM64_STAGE0_OK, status 42. Closed stdout and an unread pipe exited 1. Busy fd 100 and open fd 9999 exited 2 and 3."
