# Architecture

## Context

goneclean reads the folders for applications and the libraries of one user and of the Mac. It asks the Security framework about signatures and Spotlight about applications in other places. It opens no network connection.

## Components

| Component | Responsible for | May depend on |
|---|---|---|
| `GonecleanFiles` | Folders that are held open, identities and sizes. The only part with unsafe calls of the system | Foundation |
| `GonecleanCore` | `Identifier`, `Application`, `Inventory`, `Finder`, and the words of every message. It decides what belongs to whom | `GonecleanFiles` |
| `GonecleanSystem` | Signatures, Spotlight and other answers of macOS | `GonecleanCore` |
| `GonecleanApp` | The command | All |

## Concurrency

Applications are read at the same time in a task group, one task each. Everything else is one after the other.

## Data

Every removal is a file in `~/Library/Application Support/goneclean/removals`: JSON with a `format` number. One of a newer version is refused.

## Flows

**Finding.**

1. `Inventory` reads all applications: those in the folders for applications, those of macOS, those that a link leads to, and those that Spotlight knows in other places. The Trash does not count.
2. `Application` takes the identifier from the bundle and believes it when the signature does not say otherwise. Its parts are the extensions, services and login items inside. Another library inside, such as an updater, is not its own.
3. `Finder` goes through a fixed list of folders. Each folder has a rule how a name is made from an identifier. Nothing outside of these folders is looked at.
4. Each match gets one of three answers. `chosen`: it has the identifier, and nobody else does. `offered`: it only begins with it, or it is a group that no signature proves. `kept`: it is shared, syncs with iCloud, is a link, or needs an administrator.

A name belongs to the application with the longest identifier that fits. A group container stays while another application has it in its signature, or while an application cannot be read.

A job of launchd belongs to the application when the program that it starts lies inside of it, or when it has its label and starts nothing of another application.

## Threats

| Asset | Entry point | Trust boundary | Threat | Defence |
|---|---|---|---|---|
| Data of other programs | `Info.plist` and signature of an application | Whoever made it writes what he wants | An identifier or a group of somebody else | Strict form, the signature has to agree, a group without a valid signature is only offered |
| Everything of the user | Names in the libraries | Every program can write there | Links and steps up that lead elsewhere | `O_NOFOLLOW_ANY`, single names only, a fixed list of folders |
| The person who reads the list | Names of files | Every program chooses its own | Line breaks, escape codes, invisible or reversing characters | `Words.plain` writes them out |
| The program | Property lists | Every program can write there | Endless files, pipes | A limit, and only plain files |

Out of scope: a program that already runs as the same user, which can remove files by itself.

## Constraints

macOS 15, 26 and 27, on Apple silicon and Intel.

| Budget | Target | Measured by |
|---|---|---|
| Everything of one application, with 150 applications installed | under 3 s | `time goneclean show` |
