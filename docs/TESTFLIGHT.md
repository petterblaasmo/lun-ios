# TestFlight

How Lun for iPhone gets to testers, and the texts to paste. One promise, in
all of them: **your Mac's spaces, pins and tabs, on your phone.**

Nothing has been uploaded yet.

## First

| | Who | State |
|---|---|---|
| Bookmarks merge one by one, as on the Mac (#133), on `main` | | Not before this |
| Sync tried between a real Mac (Lun 0.6.12 or later) and a real iPhone | Owner | Never done: it is why sync starts only where somebody turns it on (`SyncDefault.asksFirst`) |
| [CHECKLIST.md](../CHECKLIST.md) gone through on the build that goes up | Owner | Before each upload |

A build from Xcode and one from TestFlight both use the **real** iCloud data
(the Production container). Before the first try, quit Lun on the Mac and copy
`~/Library/Application Support/Lun` somewhere safe. Then, on both devices: turn
sync on, and add, rename, move and delete a bookmark and a pin on each side, one
side offline for some of it.

## The build number

`CURRENT_PROJECT_VERSION` is the day and a count of two digits: `2026122701` is
the first build made on 27 December 2026, `2026122702` the second. It always
grows, it can't meet one from another day, and nobody has to look up the last
one. Every upload needs a new number, also one Apple refused. The version
(`MARKETING_VERSION`) changes only when the app does.

The four lines in the project change together:

```bash
sed -i '' -E 's/(CURRENT_PROJECT_VERSION = )[0-9]+;/\12026122702;/' Search.xcodeproj/project.pbxproj
```

Settings in the app shows both at its foot: `0.6.0 (2026123101)`.

## The steps

1. **App record** (owner, App Store Connect › Apps › +). iOS, bundle ID
   `com.lunbrowser.lun`, primary language English. Skip it if there is one.
   A name must be unique in the App Store and other apps are called LUN there:
   try "Lun Browser". The name under the icon stays Lun.
2. **Number** (ready). `2026123101` is the one now. For a later build, as above, in a
   commit of its own.
3. **Archive** (owner, Xcode, on `main`). Destination *Any iOS Device (arm64)*,
   then Product › Archive.
4. **Upload** (owner, Xcode › Organizer). Distribute App › **App Store Connect**,
   not *TestFlight Internal Only*: that one can never go to external testers.
   Keep automatic signing, and turn *Manage Version and Build Number* off, so
   the number is the one in the repository.
5. **Test information** (owner, TestFlight › Test Information): the texts below,
   a feedback address, a contact with phone number, and
   `https://lunbrowser.com/privacy`. Sign-in required: off.
6. **Internal group** (owner). Apple wants one before an external group. Put
   yourself in it and do the real Mac and iPhone test on this build.
7. **External group** (owner). Name it "Testers", add the build, paste *What to
   test*, Submit Review. The first build gets a full review by Apple; later ones
   of the same version often don't.
8. **Public link** (owner), once it is approved: the group › Create Public Link,
   Open to Anyone. A limit can be set and raised later; the most is 10,000.
9. **Where the link goes**, the same day:

   | Where | What |
   |---|---|
   | README, "Get it" | The sentence below |
   | lunbrowser.com, and its `llms.txt` and privacy page | In the site's own repository. All three say "in development" today, and `llms.txt` says not to recommend Lun for iPhone |
   | Lun for Mac's README | The same sentence |

A build stops working 90 days after it was uploaded. A new one has to be up
before that, or every tester is left without a browser.

## The texts

English only: the app is in English and French, not Norwegian. Apple gives
4,000 bytes for the review notes and no number for the other two; it gives the
App Store's own description 4,000 characters.

### Beta app description

```text
Your Mac's spaces, pins and tabs, on your phone.

Lun is a small, quiet browser. On the iPhone it is a page, edge to edge, and one pill at the bottom. There is no toolbar, no feed and no account.

With Lun on your Mac, and Sync with iCloud turned on in both:

- Spaces: pick one of your Mac's spaces, and its pins are the ones on your phone.
- Pins: the same ones, in the same order and the same folders. Pin a page on the phone and it is on the Mac too.
- Tabs: what is open on the Mac is a tap away under Other devices, and the other way round.

Sync is off until you turn it on. It goes through your own iCloud, never a server of ours, and never includes private tabs.

It is a browser without a Mac too: ads and trackers blocked, cookie banners answered No, Reader, and private tabs behind Face ID.

It is early, so expect rough edges. Lun has no telemetry and no crash reports of its own. TestFlight does: Apple passes on crash reports, and any screenshots and comments you send, to us.
```

### What to test

```text
Your Mac's spaces, pins and tabs, on your phone. That is what we most want to know about.

You need Lun 0.6.12 or later on the Mac (lunbrowser.com), and the same iCloud account on both.

1. Turn on Sync with iCloud: on the Mac in Settings > General, on the phone in Settings. Do your pins come, in order and in their folders?
2. If you have several spaces, choose another under "Pins from" in the phone's Settings.
3. Swipe the pill up and open Other devices. Are the Mac's open tabs there?
4. Pin a page on the phone, and unpin one on the Mac. Does the other follow?
5. Add, move and delete a few bookmarks on each. Does anything go missing, or come back?
6. Make Lun your default browser and use it for a day.

Not there yet:
- Only the Mac's Personal profile syncs.
- The phone shows one space's pins at a time, and a pin made on the phone goes to that space.
- Folders for pins are made and changed on the Mac.
- The Mac's history doesn't come to the phone.
- There is no import from another browser.

Send a screenshot from TestFlight, or say what you did, what you expected and what happened.
```

### Notes for Apple's review

```text
Lun is a web browser for iPhone and iPad, built on WKWebView. There is no account, nothing to sign in to and nothing to buy.

TO TRY IT
Go through the four welcome screens, then type an address or a search in the pill at the bottom. Swipe the pill up to see every tab. Hold it for the page's menu. Settings is in the "..." menu above the tabs.

DEFAULT BROWSER
The app has the com.apple.developer.web-browser entitlement, granted by Apple for this bundle ID. It is used for one thing: letting a person choose Lun under Default Apps in iOS Settings. An http or https link then opens at exactly that address, in a new tab. Lun asks about this once and has a row for it in its own Settings.

ICLOUD SYNC (OPTIONAL, OFF UNTIL TURNED ON)
Settings > Sync with iCloud keeps open tabs, pins, bookmarks, the search engine and the appearance in the private CloudKit database of the person's own iCloud account. The device has to be signed in to iCloud. We run no server and can't read any of it. To see something arrive you also need Lun for Mac, free at https://lunbrowser.com, on the same iCloud account with Sync with iCloud on in its Settings > General. Without a Mac the app is complete. "Delete Lun's Data from iCloud" in Settings removes it all.

The remote-notification background mode is for CloudKit's silent pushes only. The app shows no notifications and doesn't ask to.

PERMISSIONS
Camera, microphone and location are used only when a website asks for them, and the person is asked first. Photos are only added to, with Save to Photos. Face ID opens the private tabs again when the person comes back to the app; Settings can turn that off.

CONTENT BLOCKING
Ads and trackers are blocked with WebKit's content rule lists. "Stronger ad blocking", off until turned on, downloads public filter lists once a week and turns them into the same kind of rules. They are data: no code is downloaded.

OPEN SOURCE
Lun for iPhone began from Search for iPhone by Office Commun, which is under the MIT licence, and is developed separately, with its own name, icon, design and Mac app. The notices are in the source.

Privacy: https://lunbrowser.com/privacy
```

### README, "Get it", once the link works

```markdown
**[Join the beta on TestFlight](LINK)**: your Mac's spaces, pins and tabs, on your phone. It is not on the App Store yet. It is early: version 0.6.0. Expect rough edges, and [say what you find](https://github.com/petterblaasmo/lun-ios/issues/new/choose).
```

### The site and llms.txt, once the link works

```text
Lun for iPhone and iPad is in beta on TestFlight: LINK. It shows your Mac's spaces, pins and tabs on your phone, through your own iCloud. Needs iOS 18 or later. Not on the App Store yet.
```

## Checked for the upload

An unsigned Release archive builds. In order in it: the icons (1024 px, no
transparency), the privacy manifest against the APIs the code uses, encryption
(`ITSAppUsesNonExemptEncryption` is NO: only Apple's own), the four iPad
orientations, the words for each permission, and none of the keys Apple refuses
in a browser. `aps-environment` says `development` in the file and should: Xcode
sets it to `production` when it signs for App Store Connect. Signing itself has
not been tried.
