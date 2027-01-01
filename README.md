# heavy

Two small scripts for one laptop shared by many coding agents (Claude Code, Codex, Antigravity, ...).

A 16 GB Mac can run a dozen agent sessions. It cannot run their builds at the same time. Four sessions each starting `xcodebuild`, `vitest` or `go test -race` push swap past 8 GB and the whole machine lags. These scripts stop that.

## `heavy`: one heavy job at a time

```sh
heavy xcodebuild -scheme App -jobs 2 test
heavy npx vitest run --maxWorkers=2
heavy npm run build
```

`heavy` runs its command under a machine-wide lock (`lockf` or `flock` on `/tmp/heavy-job.lock`). Every session on the machine shares that lock, so heavy jobs queue up and run one after another. A job that has to wait prints one line to stderr and then starts as soon as the lock is free. The exit status is the command's own, except that `lockf` reports 70 when a signal killed the command.

A `heavy` inside a `heavy` job (say, an npm script that uses it too) runs straight away instead of waiting for itself. Set `HEAVY_LOCK` to use another lock file.

## `rgo`: run Go on another machine

```sh
rgo test -race -count=1 ./...
rgo vet ./...
```

`rgo` takes the same arguments as `go`. It works like this:

1. It rsyncs the current git repo to `~/rgo/<repo>` on the build host.
2. It runs `go <args>` there, in the same subdirectory you ran it from.
3. Output and the exit status come back to you.

The compiler, the test binaries and the build cache all live on the build host. `go test -race ./...` on a large module can use 9 GB or more.

- `RGO_HOST` sets the ssh host. The default is `gcp`, an alias from the author's ssh config, so you will want `export RGO_HOST=you@your-host` in your shell profile. The host must have Go and rsync installed.
- `RGO_EXCLUDE="android apple"` adds rsync excludes. A `.rgoignore` file at the repo root is read as rsync excludes too.
- `.git`, `node_modules`, `.build`, `DerivedData` and anything in `.gitignore` are never sent. `.gitignore` is read as plain excludes: a `!keep.json` line does not bring the file back, and a tracked file that matches a pattern is not sent either.
- A repo directory name with spaces or other special characters gets a cleaned-up name on the host.

## Install

```sh
git clone https://github.com/s546126/heavy ~/code/heavy
ln -s ~/code/heavy/bin/heavy ~/code/heavy/bin/rgo /opt/homebrew/bin/
```

Any directory on your `PATH` works in place of `/opt/homebrew/bin/` (on an Intel Mac or Linux, `/usr/local/bin/`). To uninstall, delete the two links.

Agents follow these only when their instructions say so. Add rules like these to `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md` and `~/.gemini/GEMINI.md`:

```md
- Prefix every memory-heavy local command (xcodebuild, vitest, vite build, tsc, swift build) with `heavy`.
- Do not run `go test`, `go build` or `go vet` locally; run them with `rgo` and the same arguments.
```

## Requirements

- bash, and `lockf(1)` (macOS, FreeBSD) or `flock(1)` (Linux). `heavy` picks whichever is there.
- `rgo` also needs git, rsync and ssh with key login to the build host.

## Test

```sh
test/smoke.sh
```

It uses a temporary lock file, and a local stand-in for ssh and Go, so it needs no build host.

## License

MIT
