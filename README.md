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
- **Stays**: another application or macOS uses it, it syncs with iCloud, it is a link, or only a program with Full Disk Access may move it. It says which.
- **Has only the same name**: a folder that is called like the application. A name proves nothing, so it stays.
- **Not looked at**: what macOS did not allow to read.

**Move to Trash** moves what is checked, and nothing is ever deleted. **Put Back** under Removed brings everything to its old place, as long as it is in the Trash. It puts back all of it or nothing, and never replaces what is there now. When something fails halfway, everything moves back. Settings come back before the application, and macOS is made to forget what it remembers of them first. When it cannot be sure of that, or an agent does not start again, it says so at the end.

**Leftovers** lists what has the identifier of an application that is nowhere on this Mac. An application on a disk that is not connected looks as if it is gone, so look before you remove.

It looks for settings, data, containers, caches, web data, logs, open windows, recent documents, scripts, background agents, and what Homebrew keeps about it. It never looks in Documents, the keychain and iCloud Drive.

**macOS** lists the applications that are a part of macOS. macOS keeps them on a sealed disk, so they cannot be removed and take the same space for ever. **Hide** does what works and lasts after a restart: it takes one out of the Dock and switches its widgets off. It stays in Apps and in Spotlight. **Show Again** brings back what was hidden.

### Permissions

- **Full Disk Access** is not needed, but without it macOS does not let goneclean move or measure containers, where applications from the App Store keep everything. They then stay, and the list says so. Turn it on for goneclean in System Settings, Privacy & Security, Full Disk Access. For the command it is the terminal that needs it.
- **The password of an administrator** is asked for when something in the list belongs to one, such as an application that an installer put there, or a service. macOS asks for it, for exactly the paths in the list. Without it nothing is removed at all.

### What it cannot remove

- Parts of macOS.
- An application with a system extension, such as some VPN programs. Use its own uninstaller, or move it to the Trash in the Finder.
- An application that is not in `/Applications` or `~/Applications`, or on another disk.
- What an application keeps in a folder with only its name, such as `~/Library/Application Support/TextTool`. It is listed, and you decide in the Finder.

### What was not tried

goneclean was tried on macOS 27.3 with System Integrity Protection on and off, and on macOS 15.7 with it on, each time with applications that were made up for it, with a signed one, and with Homebrew. Moving containers was only tried with System Integrity Protection off, because nobody can give Full Disk Access to a program in a test. An update of macOS, a Mac with an Apple account, and an application on a second disk were not tried.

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
goneclean hide Chess
goneclean hide Chess --undo
```

An application is given by its whole name, its identifier or its path. `remove` shows the list and asks first. `--keep` leaves a path of the list alone, `--with` takes one along that only may belong to it, `--quit` asks a running application to quit first, and `--yes` skips the question, which is needed without a terminal.

`show`, `list`, `history` and `leftovers` have `--json`: one object for `show`, one on each line for the others. Each item of `show` has a `path`, a `kind`, its size in `bytes`, how many folders were `unread`, the `evidence` it was found by, whether it `hasDocuments` or `needsAdministrator`, and a `standing`: `chosen`, `offered` or `kept`, with a `reason`.

Exit codes: 0 success, 1 failure, 2 wrong usage.

## Development

```sh
make check
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
