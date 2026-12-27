<img src=".github/logo.svg" width="72" height="72" alt="">

# goneclean

Removes applications from a Mac with everything that belongs to them, and puts them back when you change your mind.

Not released yet.

## Install and update

Needs macOS 15 or newer. Open the disk image and drag goneclean to Applications. To update, do the same.

The application is not signed with an Apple certificate. When the disk image was downloaded with a browser, macOS refuses the first start: open System Settings, Privacy & Security, and click Open Anyway.

## Usage

Choose an application on the left. On the right is everything that was found, in groups:

- **Belongs to it**: it has the identifier of the application, and no other application uses it. This goes.
- **May belong to it**: its name only begins with the identifier, or it is a container with documents in it. This goes only when you check it.
- **Stays**: another application uses it, it syncs with iCloud, it is a link, or it needs an administrator. It says which.
- **Has only the same name**: a folder that is called like the application. A name proves nothing, so it stays.
- **Not looked at**: what macOS did not allow to read.

**Move to Trash** moves what is checked, and nothing is ever deleted. **Put Back** under Removed brings everything to its old place, as long as it is in the Trash. It puts back all of it or nothing, and never replaces what is there now. When something fails halfway, everything moves back.

**Leftovers** lists what has the identifier of an application that is nowhere on this Mac. An application on a disk that is not connected looks as if it is gone, so look before you remove.

It looks for settings, data, containers, caches, web data, logs, open windows, recent documents, scripts, background agents, and what Homebrew keeps about it. It never looks in Documents, the keychain and iCloud Drive.

### What it cannot remove

- Parts of macOS.
- An application with a system extension, such as some VPN programs. Use its own uninstaller, or move it to the Trash in the Finder.
- What belongs to an administrator, such as services in `/Library`. It is listed.

### In a terminal

The application is its own command. This gives it a short name:

```sh
sudo mkdir -p /usr/local/bin
sudo ln -sf /Applications/goneclean.app/Contents/MacOS/goneclean /usr/local/bin/goneclean
```

```sh
goneclean list --sort size
goneclean show TextTool
goneclean remove TextTool --dry-run
goneclean remove TextTool
goneclean history
goneclean put-back
goneclean leftovers
goneclean leftovers --remove org.example.texttool
```

An application is given by its whole name, its identifier or its path. `remove` shows the list and asks first. `--keep` leaves a path of the list alone, and `--with` takes one along that only may belong to it.

`show`, `list`, `history` and `leftovers` have `--json`: one object for `show`, one on each line for the others. Each item of `show` has a `path`, a `kind`, its size in `bytes`, how many folders were `unread`, the `evidence` it was found by, whether it `hasDocuments`, and a `standing`: `chosen`, `offered` or `kept`, with a `reason`.

Exit codes: 0 success, 1 failure, 2 wrong usage.

## Development

```sh
make check
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
