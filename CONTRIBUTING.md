# Contributing to Lun for iPhone

Thank you for looking. Lun is small on purpose, and most of the work is in keeping it that way.

## Reporting a bug or an idea

Open an [issue](https://github.com/petterblaasmo/lun-ios/issues/new/choose). For a bug, say what you did, what you expected and what happened, with the version from the foot of Settings.

A question (how to do something, or whether Lun can) goes in [Discussions](https://github.com/petterblaasmo/lun/discussions/categories/q-a), shared with Lun for Mac.

Security problems go through [SECURITY.md](SECURITY.md), not an issue.

Everyone here keeps to the [code of conduct](CODE_OF_CONDUCT.md).

## Building and running

Xcode 26 or later; Lun runs on iOS 18 or later.

| | |
|---|---|
| Open `Search.xcodeproj`, run the `Search` scheme | Debug build |
| `./test.sh` | Unit tests, on an iPhone 17 simulator or the one in `LUN_SIM` |
| `./test.sh AddressTests` | One test class |

On a device, pick your own team and bundle ID under Signing & Capabilities. iCloud sync needs Lun's iCloud container and stays off in a build of your own.

## Tests

- Unit tests are in `Tests/LunTests/` and run inside the app, with iCloud sync off. A new file there is picked up without touching the project.
- `Sources/BookmarkMerge.swift` and its tests are the Mac's, unchanged: change them in [Lun for Mac](https://github.com/petterblaasmo/lun) first. `Tests/sync_with_mac.py` runs the iPhone's bookmark sync against a real Mac build over a folder, never iCloud.
- `gh workflow run tests.yml --ref <branch>` runs them on GitHub, all of them or one class with `-f class=AddressTests`. It is started by hand only, never by a push, and GitHub offers it only once `tests.yml` is on `main`.
- Anything that moves is checked frame by frame on the simulator, as [CHECKLIST.md](CHECKLIST.md) says, not judged from a still.

## Pull requests

- One change per pull request, on a branch of its own, from `main`.
- Small commits, in the form `feat:`, `fix:`, `refactor:`, `docs:`, `test:` or `chore:`, saying what changed and why.
- If something visible changes, add a picture, before and after, light and dark.
- Say how you checked it. "Not tried by hand" is a fine thing to say when it is true.

## How the code wants to be written

- Colours, sizes and motion come from `Sources/Design.swift`: `Palette`, `Metrics`, `Motion`. The palette is the Mac's, by the same numbers; change one there and here together.
- Nothing appears or disappears in one frame: it moves or fades with the rest.
- Comments say why, not what.

## Licence

By contributing you agree that your contribution is under the [MIT licence](LICENSE), as the rest of Lun is.
