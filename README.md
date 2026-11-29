# Lun for iPhone

A small, fast, quiet web browser for the iPhone. The Mac's [Lun](https://github.com/petterblaasmo/lun), for a thumb.

> In development. Nothing is on the App Store yet.

## What it is

A page, edge to edge, and one pill at the bottom: where you are, and how many pages are open. There is no toolbar, no feed and no account. Everything else is a gesture on that pill.

It runs on WebKit, the engine every iPhone already has.

## How it works

| | |
|---|---|
| Tap the pill | Type. An address takes you there, words search. It finishes addresses from your own history and sends nothing anywhere until you press Go. |
| Drag the pill sideways | Walk your tabs. The page follows your finger. |
| Swipe the pill up | Every tab: pinned pages at the top, one line for each of the others. Swipe a line away to close it. |
| Hold the pill | The rest: back and forward, reload, share, find on page, reading mode, ads on or off for the site, pin. |

Ads and trackers are blocked before they load: on by default, off per site if something breaks. Private tabs keep their own cookies and leave nothing behind.

## Where your data is

Tabs, history and bookmarks are small files on your iPhone. Lun has no server of its own: no account, no telemetry, no analytics and no crash reports.

Sync with iCloud is off until you turn it on. With it on, open tabs, pins, spaces and bookmarks are kept in your own iCloud and shared with Lun on your Mac; [SYNC.md](SYNC.md) is the format both follow.

## Building

Open `Search.xcodeproj` in Xcode 26 or later and run the `Search` scheme. iOS 18 or later.

```bash
xcodebuild -project Search.xcodeproj -scheme Search -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO build
```

[CHECKLIST.md](CHECKLIST.md) is what is looked at before a build goes onto a phone.

### Tests

`./test.sh` runs the unit tests in `Tests/LunTests/` on an iPhone 17 simulator, or on the one whose UDID is in `LUN_SIM`. `./test.sh AddressTests` runs one class. A new file in that folder is picked up without touching the project. The tests run inside the app, with iCloud sync off.

## Where it comes from

Lun for iPhone starts from [Search for iPhone](https://github.com/driceroland/Search-iOS) by Office Commun, MIT.

## License

[MIT](LICENSE).
