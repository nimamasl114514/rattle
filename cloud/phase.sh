#!/usr/bin/env bash
# Run one stage of rattle/bootstrap.sh on a fresh runner.
#
#   cloud/phase.sh 0   Stage 0: Cargo builds AnTT; generated sources + mounts
#   cloud/phase.sh 1   Stage 1: AnTT builds the first (slow, prover-less) compiler
#   cloud/phase.sh 2   Stage 2: the full compiler + the Rust image + link
#   cloud/phase.sh 3   Stage 3: dev build + link
#   cloud/phase.sh 4   Stage 4: O3 build + link
#   cloud/phase.sh 5   Stage 5: another O3 build, compared with stage 4 byte for byte
#
# This mirrors rattle/bootstrap.sh, one stage at a time, so each GitHub Actions job
# (which may run at most 6 hours) stays below the limit. The build tree is carried
# between jobs by cloud/state.sh.
set -euo pipefail

stage=${1:?usage: cloud/phase.sh <0..5>}
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root/rattle"

export ANTT_CACHE_DIR=$PWD/build/stage1/antt-cache
# shellcheck disable=SC1091
source bootstrap/steps.sh

echo "[cloud] stage $stage start: $(date -u +%FT%TZ)"
mkdir -p build/stage{1..5}

case "$stage" in
  0)
    build_antt
    generate_sources
    bootstrap/mounts/generate.sh
    ;;
  1)
    compile_with_antt build/stage1/bootstrap
    ;;
  2)
    compile_with_prover build/stage1/bootstrap build/stage2
    build_image
    link build/stage1/bootstrap build/stage2 rattle --image "$image"
    ;;
  3)
    optimize build/stage2/rattle build/stage3
    link build/stage2/rattle build/stage3 rattle --image "$image"
    ;;
  4)
    optimize build/stage3/rattle build/stage4 -O3 --profile compiler/cli/rattle/profile.txt
    link build/stage3/rattle build/stage4 rattle --image "$image"
    ;;
  5)
    optimize build/stage4/rattle build/stage5 -O3 --profile compiler/cli/rattle/profile.txt
    link build/stage4/rattle build/stage5 rattle --image "$image"
    diff --recursive --brief build/stage4 build/stage5
    install build/stage5/rattle build/rattle
    ;;
  *)
    echo "unknown stage: $stage" >&2
    exit 2
    ;;
esac

echo "[cloud] stage $stage done: $(date -u +%FT%TZ)"
