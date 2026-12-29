# Copyright 2026 Anthropic PBC
# SPDX-License-Identifier: Apache-2.0

# Steps that run antt, each in a process of its own. The folder is a project named Build, and each module
# begins with the file that `imports` names.

export LC_ALL=C ANTT=${ANTT:-antt} JOBS=${JOBS:-8}

# define NAME TYPE [MODULE...]: makes the term on the standard input the value of a module.
define() {
  local name=$1 type=$2
  shift 2
  { cat "$imports"
    for module; do echo "from Build.$module use value as $module"; done
    printf 'abbrev pub value : %s\nvalue = ' "$type"; tr -d '\n'; echo
  } > "$name.new"
  mv "$name.new" "src/$name.antt"
  grep -qx "pub mod $name" src/Lib.antt || echo "pub mod $name" >> src/Lib.antt
}

# evaluate NAME TYPE [MODULE...]: prints the value of the term on the standard input to NAME.
evaluate() {
  if [ -e "$1" ]; then cat > /dev/null; return; fi
  define "Step$1" "${@:2}"
  ${TIME:-} "$ANTT" nf --whole --step-limit 400000000000 --memory-limit 256GiB \
    ${room:+--process-memory $room} "src/Step$1.antt" value > "$1.out" 2> "$1.log" || { cat "$1.log" >&2; exit 255; }
  if grep -o '^record {failures = [^[][^;]*' "$1.out" >&2; then exit 255; fi
  mv "$1.out" "$1"
}

# each FUNCTION: calls it on every line of the standard input. A call that fails is made again, by half
# as many jobs with twice the memory, and at last alone.
each() {
  local jobs=$JOBS gibibytes=${JOB_MEMORY:-4}
  cat > calls
  for (( ; jobs > 1; jobs /= 2, gibibytes *= 2)); do
    room=${gibibytes}GiB xargs -a calls -P $jobs -I {} \
      bash -c "bash -euo pipefail -c '$1 {}' 2>> errors || echo '{}'" > again
    mv again calls
  done
  xargs -a calls -I {} bash -euo pipefail -c "$1 {}"
}

list() { for term; do printf '%s ∷ ' "$term"; done; echo '[]'; }

export -f define evaluate

# AnTT consumes bounded rows of little-endian words.
image_words() {
  if (( $(wc -c < "$1") % 8 )); then
    echo "incomplete Mach-O word" >&2
    return 1
  fi
  od -An -v -tu8 < "$1" | word_rows
}

word_rows() {
  awk '
    { for (i = 1; i <= NF; i++) {
        if (n % 64 == 0) printf "  [ "
        printf "%s, ", $i
        if (++n % 64 == 0) print "],"
      }
    }
    END { if (n % 64) print "]," }
  '
}

# apple_image DEST FILE: prints the module that applies `Compiled.antt` to a signed Mach-O file. The
# standard input has a row for each piece that the linker's jobs made, so that `Built` is about those.
apple_image() {
  cat <<SOURCE
from Prim.Native.Nat use ℕ
from Build.Compiled use compiled, contents
from Build.Layout use value as hints
from Build.Statics use value as ids
from Build.Whole use value as source
from RattleDarwinProcess.Executable use IsCompiledFrom
from RattleDarwinProcess.MachO use $1, is_valid_executable, matches_executable_bytes
from RattleMiniArm64.Directory use offset_of
from RattleMiniArm64.Linker use bytes_from_pieces
from RattleMiniArm64.MachO use linkedit_layout
from RattleMiniArm64.Program use program_of, usual_config
from RattleMiniArm64Proof.Linker use Built, executable
from native.List use replicate
from std.Bool use true
from std.List use List, [], ◌∷◌
from std.Path use refl, ◌≡◌

abbrev pieces : List (List ℕ)
pieces = [
$(cat)
]

abbrev signed : List ℕ
signed = bytes_from_pieces [
$(image_words "$2")
]

pub valid : is_valid_executable $1 (executable hints $1 signed) ≡ true
unfolding matches_executable_bytes linkedit_layout replicate offset_of
    RattleMini.Linker.Directory.places RattleMini.Linker.Directory.look_up
    RattleMini.Linker.Directory.same_item RattleMini.Linker.Directory.hash
    RattleMini.Linker.Directory.compare_items Rattle.base.specs.Item.child_id
valid = refl

pub preserved : contents (bytes_from_pieces pieces) ≡ contents signed
preserved = refl

pub checked : Built source ids hints $1 pieces
    → IsCompiledFrom usual_config (program_of source ids) source.main $1 (executable hints $1 signed)
checked built = compiled $1 pieces signed built preserved valid
SOURCE
}
