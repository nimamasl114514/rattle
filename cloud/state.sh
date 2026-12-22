#!/usr/bin/env bash
# Cloud-build state helper: carry the bootstrap build tree between GitHub Actions jobs.
#
#   cloud/state.sh restore <stage>      download the newest state artifact and unpack it
#   cloud/state.sh save    <stage> <rc> prune what later stages no longer need, tar it
#
# Artifacts are called state-p<S>. `restore <S>` prefers a partial state-p<S> left by an
# earlier attempt of the same stage (so a "re-run failed jobs" resumes where it stopped),
# and falls back to the finished state-p<S-1> of the previous stage.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

restore() {
  local stage=$1 name run file runs=()
  if [ "${STATE_RUN_ID:-}" = fresh ]; then echo "fresh start: no state restored"; return 0; fi
  # this run first (an earlier attempt's partial state, or the previous stage just uploaded),
  # then the run named by state_run_id (continue a build in a fresh run).
  [ -n "${GITHUB_RUN_ID:-}" ] && runs+=("$GITHUB_RUN_ID")
  [ -n "${STATE_RUN_ID:-}" ] && [ "$STATE_RUN_ID" != "$GITHUB_RUN_ID" ] && runs+=("$STATE_RUN_ID")
  for run in "${runs[@]}"; do
    for name in "state-p${stage}" "state-p$((stage - 1))"; do
      if gh run download "$run" -R "${GITHUB_REPOSITORY:?}" -n "$name" >/dev/null 2>&1; then
        file=$(find "$root" -maxdepth 2 -name state.tar.zst -print -quit || true)
        if [ -z "$file" ]; then echo "downloaded $name but state.tar.zst is missing" >&2; continue; fi
        echo "restored artifact $name from run $run"
        tar -I zstd -xf "$file" -C "$root/rattle"
        rm -f "$file"
        return 0
      fi
    done
  done
  echo "::error::no state artifact found (state-p${stage} / state-p$((stage - 1)))" >&2
  return 1
}

save() {
  local stage=$1 rc=${2:-1}
  cd "$root"
  if [ ! -d rattle/build ]; then echo "no rattle/build to save"; exit 0; fi

  if [ "$rc" = 0 ]; then
    case "$stage" in
      1)
        rm -rf rattle/build/stage1.work rattle/build/stage1/antt-cache
        ;;
      2)
        rm -rf rattle/build/stage1.work rattle/build/stage1/antt-cache
        img=rattle/build/cargo/x86_64-unknown-linux-musl/release/image
        if [ -f "$img" ]; then
          cp "$img" /tmp/rattle-image
          rm -rf rattle/build/cargo
          mkdir -p "$(dirname "$img")"
          mv /tmp/rattle-image "$img"
        fi
        ;;
      3)
        find rattle/build/stage2 -mindepth 1 -maxdepth 1 ! -name rattle -exec rm -rf {} +
        ;;
      4)
        find rattle/build/stage3 -mindepth 1 -maxdepth 1 ! -name rattle -exec rm -rf {} +
        ;;
      5)
        find rattle/build/stage4 -mindepth 1 -maxdepth 1 ! -name rattle -exec rm -rf {} +
        ;;
    esac
  fi

  {
    echo "### State after stage $stage (rc=$rc)"
    echo '```'
    du -sh rattle/build 2>/dev/null || true
    du -sh rattle/build/* 2>/dev/null | sort -h | tail -25 || true
    echo '```'
  } | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"

  tar -C rattle -I 'zstd -1 -T0 -q' -cf state.tar.zst build
  ls -l state.tar.zst
  du -h state.tar.zst
}

case "${1:-}" in
  restore) restore "${2:?}" ;;
  save)    save "${2:?}" "${3:-1}" ;;
  *) echo "usage: state.sh restore <stage> | save <stage> <rc>" >&2; exit 2 ;;
esac
