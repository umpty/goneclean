<img src=".github/logo.svg" width="72" height="72" alt="">

# goneclean

Removes applications from a Mac with everything that belongs to them, and puts them back when you change your mind.

## Install and update

Needs macOS 15 or newer. Open the disk image of the [latest release](https://github.com/umpty/goneclean/releases/latest) and drag goneclean to Applications. To update, quit goneclean first and do the same.

The application is not signed with an Apple certificate. When the disk image was downloaded with a browser, macOS refuses the first start: open System Settings, Privacy & Security, and click Open Anyway.

## Usage

Choose an application on the left. On the right is everything that was found, in groups:

- **Belongs to it**: it has the identifier of the application, and no other copy or application uses it. goneclean looks for copies in the folders for applications, inside other applications (at most 3000 folders in each, and it says when there were more), where Spotlight or LaunchServices knows one, and by looking itself: in your home folder, `/Users/Shared`, `/opt` and on other disks that can be written to, four folders deep, without `Library`, `Music`, `Movies`, `Pictures` and hidden folders. macOS asks once whether it may look into Downloads, Desktop and Documents. When you say no, or do not answer within 30 seconds, shared settings and data stay. Shared settings and data only go when this is the last copy. When Spotlight cannot be asked, nothing but the application itself goes, and the list says so. This goes.
- **May belong to it**: its name only begins with the identifier, or it is a container with documents in it. This goes only when you check it.
- **Stays**: another application or macOS uses it, it syncs with iCloud, it is a link, or only a program with Full Disk Access may move it, or no other copy could be looked for. It says which.
- **Has only the same name**: a folder that is called like the application, or like the name inside it. A name proves nothing, so it stays.
- **Not looked at**: what macOS did not allow to read.

**Move to Trash** moves what is checked, and nothing is ever deleted. **Put Back** under Removed brings everything to its old place, as long as it is in the Trash. After a restart macOS lets a program into the Trash only with Full Disk Access: without it goneclean says that the Trash cannot be read, and never "not found". It says so already when you remove, and the window has a button to the setting. With the access it finds the folder again, also when the Trash gave it another name, and says "not found" only when it is not there. A folder that was removed in the meantime comes back with the rights and attributes that it had, hidden when it was, and with its owner when an administrator makes it. It puts back all of it or nothing, and never replaces what is there now. When something fails halfway, everything moves back. Settings come back before the application, and macOS is made to forget what it remembers of them first. A service or an agent runs again only when it ran before, also one inside the application that was ended so that it could quit. When it cannot be sure of that, or an agent does not start again, it says so at the end.

**Leftovers** lists what has the identifier of an application that is nowhere on this Mac. An application on a disk that is not connected looks as if it is gone, so look before you remove.

It looks for settings, data, containers, caches, web data, logs, open windows, recent documents, scripts, background agents, and what Homebrew keeps about it. It never takes anything from Documents, the keychain or iCloud Drive. In Documents it only looks for copies of applications.

**macOS** lists the applications that are a part of macOS. macOS keeps them on a sealed disk, so they cannot be removed and take the same space for ever. **Hide** does what works and lasts after a restart: it takes one out of the Dock and switches its widgets off. It stays in Apps and in Spotlight. **Show Again** brings back what was hidden, to the place in the Dock where it was, also when several were hidden.

### Permissions

- **Full Disk Access** is needed to put something back after a restart, and for containers, where applications from the App Store keep everything. Without it containers stay, and the list says so. Turn it on for goneclean in System Settings, Privacy & Security, Full Disk Access. For the command it is the terminal that needs it.
- **The password of an administrator** is asked for when something in the list belongs to one, such as an application that an installer put there, or a service. macOS asks for it, for exactly the paths in the list. Without it nothing is removed at all.

### What it cannot remove

- Parts of macOS.
- A login item that somebody added in System Settings: it stays there as an item without a path, and works again when the application is back. goneclean says so after each removal, and the window has a button to Login Items.
- An application with a system extension, such as some VPN programs. Use its own uninstaller, or move it to the Trash in the Finder.
- An application that is not in `/Applications` or `~/Applications`, or on another disk.
- What an application keeps in a folder with only its name, such as `~/Library/Application Support/TextTool`. It is listed, and you decide in the Finder.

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

An application is given by its whole name, its identifier or its path. `remove` shows the list and asks first. `--keep` leaves a path of the list alone, `--with` takes one along that only may belong to it, `--quit` asks a running application to quit, after you said yes, and `--yes` skips the question, which is needed without a terminal.

`show`, `list`, `history` and `leftovers` have `--json`: one object for `show`, one on each line for the others. Each item of `show` has a `path`, a `kind`, its size in `bytes`, how many folders were `unread`, the `evidence` it was found by, whether it `hasDocuments` or `needsAdministrator`, and a `standing`: `chosen`, `offered` or `kept`, with a `reason`.

Exit codes: 0 success, 1 failure, 2 wrong usage.

## Development

```sh
make check
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
