# Architecture

## Context

goneclean reads the folders for applications and the libraries of one user and of the Mac, and moves things from there to the Trash and back. It asks the Security framework about signatures, Spotlight about applications in other places, and launchd about jobs. It opens no network connection.

## Components

| Component | Responsible for | May depend on |
|---|---|---|
| `GonecleanFiles` | Folders that are held open, identities and sizes. The only part with unsafe calls of the system | Foundation |
| `GonecleanCore` | `Identifier`, `Application`, `Inventory`, `Finder` and `LeftoverFinder` decide what belongs to whom. `Remover` moves it and puts it back. `Words` has every message | `GonecleanFiles` |
| `GonecleanInterface` | The window. `Model` holds what is shown and chosen, and reaches the Mac only through the protocol `Desk` | `GonecleanCore`, SwiftUI |
| `GonecleanSystem` | Signatures, Spotlight, launchd, the Trash, and `SystemDesk` | `GonecleanCore`, `GonecleanInterface` |
| `GonecleanApp` | The command, and the start of the window when the Finder opened it | All |

## Concurrency

The main actor owns what the window shows. Reading, measuring and moving run beside it, and only one removal or return at a time. Applications are read at the same time in a task group, one task each.

## Data

| What | Where | Format |
|---|---|---|
| Every removal | `~/Library/Application Support/goneclean/removals/<UUID>.json` | JSON with a `format` number. One of a newer version is refused |
| What was hidden of macOS | `~/Library/Application Support/goneclean/hidden.json` | JSON, one entry for each application |
| The same record | `goneclean.json` in the folder in the Trash | To understand the folder without goneclean |
| What is moving at this moment | `~/Library/Application Support/goneclean/removing/<UUID>` | Empty after each removal |

## Flows

**Finding.**

1. `Inventory` reads all applications: those in the folders for applications, those of macOS, those that a link leads to, and those that Spotlight knows in other places. The Trash does not count.
2. `Application` takes the identifier from the bundle and believes it when the signature does not say otherwise. Its parts are the extensions, services and login items inside. Another library inside, such as an updater, is not its own.
3. `Finder` goes through a fixed list of folders. Each folder has a rule how a name is made from an identifier. Nothing outside of these folders is looked at.
4. Each match gets one of three answers. `chosen`: it has the identifier, and nobody else does. `offered`: it only begins with it, or it is a group that no signature proves. `kept`: it is shared, syncs with iCloud, is a link, or is closed without Full Disk Access. A container with documents in it is only offered.

A name belongs to the application with the longest identifier that fits. A group container stays while another application has it in its signature, or while an application cannot be read.

A job of launchd belongs to the application when the program that it starts lies inside of it, or when it has its label and starts nothing of another application.

**Removing.** Everything that can be known is checked before the first change, and a dry run checks the same: the obstacle, the running programs, the disk, the rights, and that each thing is still the one that was shown, by its number on the disk and the moment it was made.

1. The record is written with the state `moving`.
2. Agents of launchd are ended. Each thing is renamed into one folder, under its whole old path, the application last. What belongs to an administrator comes after everything else, in one errand. A rename on the same disk keeps rights, attributes and times, and never copies.
3. After each rename it is checked that the right thing arrived.
4. The folder goes to the Trash with the call of macOS for that, and the record gets the state `removed`.

When a step fails, everything goes back. When that fails too, or the Mac loses its power, the record says what was meant, and putting back finishes it.

**Putting back.** The folder is found by its number on the disk. Everything has to be in it, and every old place has to be free, before the first thing moves. Then settings are read again by macOS, the application is registered and agents are started.

**The administrator.** macOS asks for the password, and runs `goneclean as-administrator` with a list of moves. That process believes nothing: each move has to go between a place where applications keep things and the own folder or the Trash, under the same whole path, and the thing has to be the one that was shown. What goes back into `/Library` has to belong to root. It moves all or nothing, ends services before and starts them after, and the program that asked looks at the result itself.

**Hiding.** `Shelf` remembers the entry of the Dock and the widgets in `hidden.json`, takes them away, and reads what became of it. Only what was taken away comes back.

**Leftovers.** The same places, but only names of at least three words that no application claims, that macOS knows no program for, and that are not of Apple. They are never removed all at once.

## Applications of macOS

Tried on macOS 27.3 with System Integrity Protection on, before and after a restart:

| What | Result |
|---|---|
| Deleting, moving, renaming, or the flag `hidden`, also as root | Refused, the disk is sealed |
| Out of the Dock | Works, and stays |
| Widgets off with `pluginkit -e ignore` | Works, and stays |
| Background services off with `launchctl disable` | They run on, and after a restart the wish is forgotten |
| Ending them with `launchctl bootout` | Refused |
| Out of Apps by taking it from LaunchServices | Gone until the restart, then back |
| The list of what Spotlight leaves out | Closed, also for root |

An update of macOS was not tried. Local data of these applications is left alone, because most of them sync with iCloud.

## Threats

| Asset | Entry point | Trust boundary | Threat | Defence |
|---|---|---|---|---|
| Data of other programs | `Info.plist` and signature of an application | Whoever made it writes what he wants | An identifier or a group of somebody else | Strict form, the signature has to agree, a group without a valid signature is only offered |
| Everything of the user | Names in the libraries | Every program can write there | Links and steps up that lead elsewhere | `O_NOFOLLOW_ANY`, single names only, a fixed list of folders |
| Everything of the user | The moment between the list and the removal | Other programs run on | Something else, or a link, is in the place now | Folders are held open, identity is compared before and after, `RENAME_EXCL` and `RENAME_NOFOLLOW_ANY` |
| Everything of the user | The record of a removal | Every program of the user can change it | Things are put where they do not belong | Whole paths only, identity, and nothing is ever replaced |
| The Mac | The errand of the administrator | Every program of the user can start it, and only somebody with the password can let it run | Files are put into the system, or taken from it | The list of places, the mirrored path, identity, and the owner |
| The person who reads the list | Names of files | Every program chooses its own | Line breaks, escape codes, invisible or reversing characters | `Words.plain` writes them out |
| The program | Property lists | Every program can write there | Endless files, pipes | A limit, and only plain files |

Out of scope: a program that already runs as the same user, which can remove files by itself.

## Constraints

macOS 15, 26 and 27, on Apple silicon and Intel.

| Budget | Target | Measured by |
|---|---|---|
| Everything of one application, with 150 applications installed | under 3 s | `time goneclean show` |
| Processor of the window when idle for 30 s | under 0.1 s | `live/run.sh` |
| Memory of the window | under 150 MB | `live/run.sh` |
| Disk image | under 5 MB | `make bundle` |

## Design tokens

`Sources/GonecleanInterface/Theme.swift`. Colours and controls are those of the system.
