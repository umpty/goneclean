<img src=".github/logo.svg" width="72" height="72" alt="">

# goneclean

Removes applications from a Mac with everything that belongs to them, and puts them back when you change your mind.

Not released yet.

## Install and update

```sh
curl -fsSL https://raw.githubusercontent.com/umpty/install/main/install.sh | sh -s -- goneclean
```

Run the same command again to update. With Homebrew: `brew install umpty/tap/goneclean` and `brew upgrade`.

## Usage

```sh
goneclean
goneclean umpty
```

```swift
import Goneclean

print(greet("umpty"))
```

## Development

```sh
make check
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
