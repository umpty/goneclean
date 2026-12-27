<img src=".github/logo.svg" width="72" height="72" alt="">

# goneclean

Removes applications from a Mac with everything that belongs to them, and puts them back when you change your mind.

Not released yet. What works today is a command for the terminal.

## Install and update

Needs macOS 15 or newer. Until the first release it is built from the source, with Xcode 27.3:

```sh
git clone https://github.com/umpty/goneclean
cd goneclean
make build
dist/bin/goneclean --help
```

To update: `git pull` and `make build`.

## Usage

```sh
goneclean list
goneclean list --sort size
goneclean list --sort used
goneclean show TextTool
goneclean remove TextTool --dry-run
goneclean remove TextTool
goneclean history
goneclean put-back
```

`remove` shows the list, asks, and moves everything to the Trash in one folder. `put-back` brings all of it back to its old place, or nothing when something else is there now. When something fails halfway, everything moves back. An application that runs has to be quit first, or with `--quit`. What belongs to an administrator is refused.

An application is given by its whole name, its identifier or its path. `show` sorts what it finds:

- **Belongs to it**: it has the identifier of the application, and no other application uses it.
- **May belong to it**: its name only begins with the identifier.
- **Stays**: another application uses it, it syncs with iCloud, it is a link, or it needs an administrator. It says which.
- **Has only the same name**: a folder that is called like the application. A name proves nothing.
- **Not looked at**: what macOS did not allow to read.

It looks for settings, data, containers, caches, web data, logs, open windows, recent documents, scripts, background agents, and what Homebrew keeps about it. It does not look at documents, the keychain, and temporary files, which macOS clears by itself.

With `--json` the answer is JSON: one object for `show`, one on each line for `list`. Each item of `show` has a `path`, a `kind`, its size in `bytes`, how many folders were `unread`, the `evidence` it was found by, and a `standing`: `chosen`, `offered` or `kept`, with a `reason`.

Without Full Disk Access for the terminal, the size of containers is not known and some folders cannot be read.

Exit codes: 0 success, 1 failure, 2 wrong usage.

## Development

```sh
make check
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
