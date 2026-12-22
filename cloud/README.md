# Rattle cloud build

Builds the [Rattle](https://github.com/anthropics/rattle) compiler from source on
GitHub-hosted runners (`.github/workflows/rattle-cloud-build.yml`).

## Why it is split into jobs

Upstream `rattle/bootstrap.sh` takes 4-6 hours on 12 cores / 32 GiB RAM. A free
GitHub-hosted runner has 4 vCPU / 16 GiB RAM and any job is killed at 6 hours.
So the bootstrap is cut at its own stage boundaries; every stage is one job and
the build tree is passed on as the `state-p<N>` artifact:

| job | what it runs | notes |
|---|---|---|
| stage0 | `build_antt`, `generate_sources`, `bootstrap/mounts/generate.sh` | Cargo builds AnTT |
| stage1 | `compile_with_antt build/stage1/bootstrap` | AnTT builds the first compiler |
| stage2 | `compile_with_prover`, `build_image`, `link` | the compiler checks its own proofs |
| stage3 | `optimize` (dev), `link` | |
| stage4 | `optimize -O3 --profile`, `link` | the O3 compiler binary |
| stage5 | `optimize -O3 --profile`, `link`, `diff` | optional (`verify_repro`), byte-for-byte check |

## Speed tricks

* **Resumable watchdog** - each stage runs under `timeout` at 5 h. Whatever it
  finished is saved and uploaded, the job then fails on purpose; *Re-run failed
  jobs* starts the next attempt, which restores the partial artifact and
  continues where it stopped (stage 1's `WORK` directory makes it resumable).
* **Swap** - `prepare` adds a 24 GiB swap file (stage 1 peaks at ~17 GiB for
  resolving std's names, more than the 16 GiB of RAM).
* **Caches** - the pinned nightly toolchain + cargo registry live in
  `actions/cache` (keyed by `antt/rust-toolchain.toml`); the build tree itself
  goes through artifacts (not the 10 GB cache quota).
* **Pruning** - once a stage succeeds the state drops what later stages no
  longer need (WORK dir, stage1 antt cache, cargo target dir except `image`,
  old stages except their `rattle`).
* **zstd -1** - state archives are compressed at the fastest level (`-T0`).
* **All 4 cores** - `JOBS=4` for stage 1 (its own heuristic would pick 3).

## Inputs (`workflow_dispatch`)

* `verify_repro` - also run stage 5 (the byte-for-byte reproducibility check).
* `state_run_id` - restore state from another run id (`fresh` = start clean).
