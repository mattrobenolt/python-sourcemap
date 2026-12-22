# Development

## Setup with Nix (recommended)
If you have [Nix](https://nixos.org/) and [direnv](https://direnv.net/) installed:
```
git clone https://github.com/mattrobenolt/python-sourcemap.git
cd python-sourcemap
direnv allow
```

This provides all dependencies: uv, just, Zig 0.17, zls, ziglint, pinact, and zizmor.

## Setup without Nix
Prerequisites:
- Python 3.11+
- [uv](https://docs.astral.sh/uv/)
- [Zig 0.17](https://ziglang.org/)
- [just](https://github.com/casey/just) (optional, for task running)

```
git clone https://github.com/mattrobenolt/python-sourcemap.git
cd python-sourcemap
uv sync --all-groups
```

The native extension builds through the `alloconda` build backend. `just test`
rebuilds it first.

## Running tests
```
just test
```

Or without just:
```
uv run pytest -v
```

## Benchmarking
```
just bench
```

Or:
```
uv run pytest benchmarks --benchmark-only
```

Use `--benchmark-save` and `--benchmark-compare` to compare runs.

## Linting
```
just lint
```

Or:
```
uv check
uv format --check
```

## Formatting
```
just fmt
```

Or:
```
uv format
```

## Building
```
just build
```

This creates a wheel and a source distribution in `dist/`.

Zig sources live in `src/`. The Python bindings are in `src/root.zig` and the
core decoder is in `src/Parser.zig` and `src/Decoder.zig`.

## Linting GitHub Actions workflows
```
just lint-ci
```
