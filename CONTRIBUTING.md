# Contributing

This project follows the [umpty handbook](https://github.com/umpty/handbook). Read `process.md` there before the first change.

```sh
make check
```

runs the lint, tests and audit of CI. `make fmt` formats. A change is ready when `make check` passes.

## Requirements

- macOS with Xcode, for the version of Swift in `.swift-version` or newer
- make, curl, git, jq and openssl
- `make setup` installs the remaining tools

## A Mac in a folder

The tests never touch the applications of this Mac. With `GONECLEAN_ROOT` the program does not either:

```sh
GONECLEAN_ROOT=/tmp/mac dist/bin/goneclean list
```

uses `/tmp/mac/Applications`, `/tmp/mac/Library`, `/tmp/mac/home` and `/tmp/mac/Caskroom` instead of the real ones, and says so.

## Deviations

- Coverage is 85 percent. What asks macOS about the real Mac, such as Spotlight, does not run in `make check`.
- There is no Xcode project and no App Sandbox. The reasons are in [docs/brief.md](docs/brief.md#deviations).
- `.github/platforms` has macOS only, because everything here is about macOS.
