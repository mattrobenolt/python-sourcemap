# Development

## Setup with Nix (recommended)
If you have [Nix](https://nixos.org/) and [direnv](https://direnv.net/) installed:
```
git clone https://github.com/mattrobenolt/python-sourcemap.git
cd python-sourcemap
direnv allow
```

This provides all dependencies: uv, just, pinact, and zizmor.

## Setup without Nix
Prerequisites:
- Python 3.9+
- [uv](https://docs.astral.sh/uv/)
- [just](https://github.com/casey/just) (optional, for task running)

```
git clone https://github.com/mattrobenolt/python-sourcemap.git
cd python-sourcemap
uv sync --all-groups
```

## Running tests
```
just test
```

Or without just:
```
uv run pytest -v
```

## Linting
```
just lint
```

Or:
```
uv run ruff check
uv run ty check
```

## Formatting
```
just fmt
```

## Building
```
just build
```

This creates a wheel and a source distribution in `dist/`.

## Linting GitHub Actions workflows
```
just lint-ci
```
