<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/wordmark-dark.svg">
    <img src="docs/images/wordmark-light.svg" alt="lun" width="120">
  </picture>
</p>

<p align="center">
  <strong>A small, fast, quiet browser for the iPhone.</strong><br>
  <em>Lun</em> is Norwegian for warm and sheltered.
</p>

<p align="center">
  <a href="https://lunbrowser.com">lunbrowser.com</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/petterblaasmo/lun">Lun for Mac</a>
  &nbsp;·&nbsp;
  <a href="#building-it">Build it yourself</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/petterblaasmo/lun-ios/issues/new/choose">Say what you find</a>
</p>

<p align="center"><sub>iPhone · iOS 18 or later · version 0.2.0 · MIT</sub></p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
    <img src="docs/images/hero-light.png" alt="Lun on an iPhone three times: a page with the pill at the foot, a new tab with the field and the sites visited most, and every tab as cards" width="100%">
  </picture>
</p>

## A quieter way to browse

A page, edge to edge, and one pill at the bottom: where you are, and how many pages are open. There is no toolbar, no feed and no account. Everything else is a gesture on that pill. Lun runs on WebKit, the engine every iPhone already has, and has no telemetry.

<table>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/menu-dark.png">
        <img src="docs/images/menu-light.png" alt="The page's menu: the site between the arrows, four tiles for Reader, Find, Copy and Share, and the rest below">
      </picture>
      <p><strong>Hold the pill for the rest.</strong><br>Back and forward, Reader, find on page, copy, share, text size, pin. The four used most are tiles under your thumb.</p>
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/reader-dark.png">
        <img src="docs/images/reader-light.png" alt="An article in Reader: the text alone, in a serif, with its title and site">
      </picture>
      <p><strong>Reading mode.</strong><br>The article, and nothing that was arranged around it.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-dark.png">
        <img src="docs/images/settings-light.png" alt="Settings: the search engine, New tab, closing tabs, private tabs and blocking">
      </picture>
      <p><strong>Settings you can read in a minute.</strong><br>The search engine, what a new tab shows, when tabs close, and the blocking. There is not much more.</p>
    </td>
    <td width="50%" valign="top">
      <p><strong>And the rest</strong></p>
      <ul>
        <li>Ads and trackers blocked before they load, YouTube's included; off per site if something breaks. <em>Stronger ad blocking</em> adds uBlock Origin's lists and EasyList, off until you turn it on</li>
        <li>Cookie banners answered No, with DuckDuckGo's autoconsent</li>
        <li>Private tabs with their own cookies, locked behind Face ID if you like</li>
        <li>Pinned sites, and bookmarks in folders</li>
        <li>Peek at a link without leaving the page</li>
        <li>Hide what's in the way on a page, and keep it hidden</li>
        <li>Tracking tags taken off links</li>
        <li>Google, DuckDuckGo, Bing, Ecosia, Startpage, Kagi, Brave Search, Qwant, or your own</li>
        <li>Handoff with your Mac, and tabs, pins and bookmarks kept in sync with Lun for Mac through your own iCloud</li>
        <li>Light and dark, following the iPhone</li>
      </ul>
    </td>
  </tr>
</table>

## Get it

Lun for iPhone is in development and not on the App Store yet. Until it is, [build it yourself](#building-it).

It is early: version 0.2.0. Expect rough edges, and [say what you find](https://github.com/petterblaasmo/lun-ios/issues/new/choose).

## A few gestures

| | |
|---|---|
| Tap the pill | Type. An address takes you there, words search. It finishes addresses from your own history and sends nothing anywhere until you press Go. |
| Drag the pill sideways | Walk your tabs. The page follows your finger; past the last one is a new tab. |
| Swipe the pill up | Every tab: pinned pages at the foot, the others above. Swipe one away to close it. |
| Hold the pill | The page's menu. |
| Hold a link | Peek at its page. |

## Building it

Xcode 26 or later. Lun runs on iOS 18 or later.

| | |
|---|---|
| Open `Search.xcodeproj`, run the `Search` scheme | Debug build on a simulator or your iPhone |
| `./test.sh` | Unit tests, on an iPhone 17 simulator or the one in `LUN_SIM` |
| `./test.sh AddressTests` | One test class |
| `tools/rec.sh start NAME` | Records the simulator frame by frame, for [CHECKLIST.md](CHECKLIST.md) |

From the shell:

```bash
xcodebuild -project Search.xcodeproj -scheme Search -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO build
```

On your own iPhone, pick your own team and bundle ID under Signing & Capabilities. iCloud sync needs Lun's iCloud container, so it stays off in a build of your own.

## Where your data is

| What | Where |
|---|---|
| History, bookmarks, tabs | The app's own folder on your iPhone |
| Cookies and site data | WebKit's store for the app; a private tab's are gone when it closes |
| Downloads | The app's Downloads folder, in the Files app |

Lun has no server of its own: no account, no telemetry, no analytics and no crash reports. Search suggestions, when they are on, send what you type to your search engine; never from a private tab. Stronger ad blocking, when it is on, downloads its lists once a week; nothing about you is sent. Sync with iCloud is off until you turn it on, and then keeps open tabs, pins, spaces and bookmarks in your own iCloud, shared with Lun on your Mac. [SYNC.md](SYNC.md) is the format both follow.

## Contributing

Bugs, ideas and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md). For a security problem, see [SECURITY.md](SECURITY.md) instead of opening an issue.

## License

MIT, see [LICENSE](LICENSE). Lun for iPhone starts from [Search for iPhone](https://github.com/driceroland/Search-iOS) by Office Commun, MIT. Third-party parts are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
