[default]
[private]
default:
    @just --list

[doc('Install all dependencies')]
[group('dev')]
sync:
    uv sync --all-groups

[doc('Format code')]
[group('dev')]
fmt:
    uv format

[doc('Remove build artifacts')]
[group('dev')]
clean:
    rm -rf dist .pytest_cache .ruff_cache

[doc('Run pytest tests')]
[group('test')]
test:
    uv run pytest -v

[doc('Run pytest benchmarks')]
[group('test')]
bench:
    uv run pytest benchmarks --benchmark-only

[doc('Run linters')]
[group('test')]
lint:
    uv check
    uv format --check

[doc('Lint GitHub Actions workflows')]
[group('test')]
lint-ci:
    pinact run --check --verify
    zizmor .github/workflows/

[doc('Build distribution packages')]
[group('release')]
build: clean
    uv build

[doc('Publish to PyPI')]
[group('release')]
publish: build
    uv publish

[doc('Bump version, commit, tag, and push')]
[group('release')]
bump kind:
    git diff --quiet --exit-code
    uv version --bump {{ kind }}
    git commit -am "bump $(uv version --short)"
    git tag -a "v$(uv version --short)" -m "v$(uv version --short)"
    git push
    git push origin "v$(uv version --short)"
