# Brief

| Field | Value |
|---|---|
| Size | application |
| Blueprint | [desktop-app.md](https://github.com/umpty/handbook/blob/main/blueprints/desktop-app.md) |
| Stack | swift |
| Owner | ssl |

## Problem

An application that goes to the Trash leaves its settings, caches, containers and background agents behind. Programs that take those along guess by the name, and then take the data of somebody else, or delete what cannot be brought back.

## Users

People who try many applications on their Mac, and want each of them gone completely afterwards. Some of them work in a terminal.

## Prior art

Read are their pages and reports, not their code. Pearcleaner ran on macOS 27.3 with three applications that were made up: Draft (`org.example.draft`), Draftsman (`org.example.draftsman`) and Draft Pro (`org.example.draft.pro`).

| Tool | Used or read | Gets right | Gets wrong | We take |
|---|---|---|---|---|
| The Finder | Used | Everything goes to the Trash | Leaves everything but the application | The Trash |
| PureMac 3.6 (MIT) | Read | Free, many places, containers and teams, the Trash | Its page calls the matching heuristic, with names of companies and parts of paths | Nothing |
| Pearcleaner 5.4.3 | Used, its command | Finds much, also leftovers | For Draft it also lists the settings and the cache of Draftsman and the settings of Draft Pro. By its help, `uninstall-all` takes all related files. That was not tried | Leftovers |
| AppCleaner | Read | Small, shows a list first | Matches names too | The list before the removal |

## What makes this one worth using

1. Only an identifier counts. What has merely the same name is shown and stays.
2. It reads what every other application uses, so what is shared stays, and says who shares it.
3. It says what it did not look at.
4. Everything comes back in one step, byte for byte, with rights and attributes, or not at all.

## Stack

Swift, because it runs on macOS only and is about how macOS keeps applications ([stack.md](https://github.com/umpty/handbook/blob/main/stack.md), step 1). One dependency: `swift-argument-parser` for the command.

## Scope

In this order, each a slice that works by itself:

1. Finding what belongs to an application, as a command that changes nothing.
2. Removing it to the Trash, and putting it back.
3. The window.
4. Leftovers of applications that are gone.
5. The applications of macOS, with what is [proven to work](architecture.md#applications-of-macos).

## The worst faults

| Fault | Held back by |
|---|---|
| Data of another program goes along | Identifiers only, the longest one wins, copies and shared groups are counted |
| An application claims the identifier of another one | The signature has to agree, and `com.apple` needs the signature of Apple |
| A link leads out of the folder | No part of a path may be a link, checked by the kernel when it is opened |
| Data that is in iCloud disappears on other devices | `Mobile Documents` and `CloudStorage` are never a place that is searched, and the data of an application that syncs stays |
| Something could not be read, and it looks as if nothing was there | It is named |

## Non goals

- Cleaning caches of applications that stay, finding large files, and other tidying.
- Finding things by their name.
- Documents, passwords in the keychain, and what is in iCloud.
- Network of any kind.

## Updates

Not released yet. See the README.

## Budgets

In [architecture.md](architecture.md#constraints).

## Entry points

In [architecture.md](architecture.md#threats).

## Deviations

- **No Xcode project.** Swift Package Manager builds the program.
- **No App Sandbox.** A program in it cannot see the files of others.
- **Coverage of 85 percent** instead of 90. What asks macOS about the real Mac does not run in `make check`.
- **Unsigned.** There is no Apple developer membership.

## Done

- The commands and the window say the same, and what they say was compared with the disk before and after.
- Removing and putting back was proven on a fresh Mac with System Integrity Protection on, with every file, right and attribute the same as before.
- Each fault in the table has a test that fails without what holds it back.
