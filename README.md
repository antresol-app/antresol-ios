# Antresol for iPhone and iPad

The native app of [Antresol](https://github.com/antresol-app/antresol), the self-hosted home media server: films,
series, TV channels, music, audiobooks, books and comics from your own server. «Vault» in the code is the
project's code name. SwiftUI, one app target
(iOS 26) built from `project.yml` with XcodeGen, plus
the local Swift package `VaultKit`.

«Семья»: a film's, series', book's, audiobook's or comic series' page has one quiet line under its
actions when another profile has progress there (the profiles' avatars in progress rings, a check when
finished, and who is where: «Alex · С1 Э2 · 17 мин, ещё 2»; `GET /api/items/{id}/family`, nothing for a kid,
nothing when nobody else has progress, nothing on an older server). A tap opens a sheet with everyone's place
and when they were there; «Продолжить с их места» takes that place as this profile's own
(`POST /api/progress/{id}/adopt`: the server copies it, the other profile's progress is never written) and
then plays or reads from it. A next episode or volume nobody started just starts. The video player's «…» menu
has the same profiles under «Семья»: a tap goes to their place, the profile's own saved position stays where it
was until playback goes on from there for five seconds (`FamilyHold`), and «Вернуться к 12:40» goes back.
Demo screens: `-VaultFamily 1` with `detail-movie`, `detail-series`, `book-detail`, `audiobook`,
`comic-series`, `player` (`UITests/FamilyUITests`).

What the server's addons offer is the one thing the app takes from the server
as it comes: the neutral `x/app` protocol
(`VaultCore/Models/AddonWays.swift`, `VaultCore/API/Endpoints+Ways.swift`). The app asks `GET /api/addons/web` which
addons the profile has, asks each one `GET x/app`, and shows its «ways»
(buttons on a title's page and on an episode, a step-by-step choice, a
progress ring, a section in search) in the words the server sends. It knows no
addon by name or id, has no code for any one addon, and shows nothing for a
kid's profile, on a server without addons, or in the demo (but for the
`search-cards` screen).

An addon that searches may also answer the search text with «cards» (`cards`
beside `titles` in `GET x/app/search`): a picture, a title, a line under it and
one button, in the addon's words, after the library's results under the
addon's search heading, in every search scope. The button opens the same
step-by-step choice (`step`, `run` and `cancel` carry the card's `way` and a
`ref`, no title); `GET x/app/state?ref=` is asked while the search page shows
the cards, every 5 seconds while a transfer is under way (a ring and
«Отменить»), and «Открыть» opens the library item the card or its state names.
Cards are for iPhone and iPad only (the macOS build keeps none). Demo screen:
`search-cards` (`UITests/SearchCardsUITests`).

A kid profile gets none of that, and asks instead: while the server has
requests open (`canRequest` of `GET /api/me`), Search shows a «Попросить»
section under the library's results (`GET /api/requests/search`, one kind per
scope: movies and series, music, books), a title the library lacks has
«Попросить у родителя» and where the request stands (waiting, approved,
declined with the reason, in the library), and «Мои запросы» in the profile
menu lists them (`POST /api/requests`, `GET /api/requests/mine`; the list
follows the server's `request.changed` events). The parents answer in the web
app. Demo screens: `kid-search`, `kid-title`, `kid-title-asked`,
`kid-requests`, `kid-menu` with `-VaultKid 1` (`UITests/KidRequestsUITests`).

## Prerequisites

- Xcode 27 (Swift 6.4) and `brew install xcodegen` (2.46 or newer).
- `ffmpeg`, `curl`, `python3` for the fixture server; Go and Node for `make build`.
- Optional: an iOS simulator runtime and two simulators named
  `Vault iPhone` and `Vault iPad`:
  ```sh
  xcodebuild -downloadPlatform iOS -architectureVariant arm64
  xcrun simctl create "Vault iPhone" com.apple.CoreSimulator.SimDeviceType.iPhone-17 <runtime id>
  xcrun simctl create "Vault iPad" com.apple.CoreSimulator.SimDeviceType.iPad-Pro-11-inch-M5-12GB <runtime id>
  ```
  `xcrun simctl list runtimes` shows the runtime ids; a device-specific runtime
  (one that only lists a single device type) cannot create these.
- `Local.xcconfig` (git-ignored) holds `DEVELOPMENT_TEAM` and,
  optionally, `VAULT_BUNDLE_ID`, the policy / support / install URLs and the
  name; every value overrides the default in `project.yml`, for Debug and
  Release alike. `make apple-gen` copies it from `Local.xcconfig.example`
  when missing. The bundle id defaults to
  `app.antresol.ios`; a Personal Team needs a globally unique one of its
  own. An empty team is fine for compile checks; a device needs your team id.
- The app's name, «Antresol» (final), is set in one place:
  `VAULT_DISPLAY_NAME` in `project.yml` (the home screen, the
  `.app` and executable name; the Swift module stays `Vault`).

The server's repository is expected in `../antresol` (the reader bundle, the
fixture server); `make ANTRESOL=…` takes it from elsewhere.

Xcode builds go to `.build/dd`.

## Commands

| Command | What it does |
|---|---|
| `make apple-gen` | Writes `Vault.xcodeproj` from `project.yml` |
| `make apple-reader` | Builds the reader bundle (`web/src/reader/native`, foliate) into `VaultReaderWeb/Resources/reader` (generated, not committed; needs `web/node_modules`) |
| `make apple-test` | `swift test` for VaultKit (core, UI models, snapshot checks, vocabulary, the WKWebView reader tests, so a logged-in desktop is needed); builds the reader bundle first |
| `make apple-snapshots` | Same snapshot tests with `SNAPSHOTS=1`: writes `docs/screenshots/app-c-<component>.png` |
| `make apple-ios-check` | Builds for the generic iOS Simulator and generic iOS, unsigned |
| `make apple-sim-test [VAULT_FIXTURE_URL=…]` | Runs `VaultAppTests` on the `Vault iPhone` simulator (skips when it does not exist) |
| `make apple-layout-test` | The controls' real sizes under the system's glass (`AppTests/LayoutTests`), on a simulator it makes and deletes; runs before every store build |
| `make apple-ui-test [ONLY=<class>]` | Runs the UI tests on the same simulator: all of them (long), or one class |
| `make apple-shots-sim SCREENS="…"` | Demo-mode simulator screenshots → `app-<screen>-phone.png`, `app-<screen>-pad.png` |
| `make apple-fixtures` | Re-captures the API fixtures (see below) |
| `make apple-device DEVICE=<udid>` | Builds, installs and launches on a device (`xcrun devicectl list devices`) |
| `make apple-device-test DEVICE=<udid>` | Runs `VaultAppTests` on a device |

Every screenshot is checked by `scripts/check-png.swift`: expected width,
under 1 % placeholder yellow (#FFCC00), and some content in the top 20 %.

## CI

- `.github/workflows/checks.yml`: every push to `main` and every pull request, on
  Linux (no Mac minutes): Swift syntax and the design-system guard. The same on any machine with Docker:
  `docker run --rm -v "$PWD":/repo swift:6.2-noble /repo/scripts/linux-checks.sh`.

The App Store and TestFlight builds are made from this repository by a separate, closed workflow that holds the
signing keys.

## Fixture server

`scripts/fixture-server.sh` builds `bin/vault`, generates a tiny library
with ffmpeg (three films, a two-episode series, an album, a two-part audiobook,
and the books in `scripts/fixtures/`) in a temp dir, starts the server on a free
port with every internet source off, creates «Админ» (password `fixture-admin`)
and the passwordless kid «Ребёнок», scans, and prints `VAULT_FIXTURE_URL=<url>`.
`--lan` listens on all interfaces (for a phone on the same Wi-Fi); `--stop`
kills it and deletes the temp dir.

```sh
scripts/fixture-server.sh                  # prints VAULT_FIXTURE_URL=http://127.0.0.1:<port>
make apple-sim-test VAULT_FIXTURE_URL=http://127.0.0.1:<port>
scripts/fixture-server.sh --stop
```

### Captured fixtures

Test fixtures (`VaultKit/Tests/VaultCoreTests/Fixtures`) and demo data
(`VaultKit/Sources/VaultUI/Resources/Demo`) are real server answers, but for the
ones listed below. `scripts/capture-fixtures.sh` (`make apple-fixtures`) uses a
running fixture server or starts one, signs in as both profiles with
`POST /api/auth/token`, and saves these responses (each `token` value is
replaced with `"tok"` before writing):

```sh
curl $URL/api/health                                    # health.json
curl $URL/api/setup                                     # setup.json
curl $URL/api/profiles                                  # profiles.json
curl -X POST -H 'Content-Type: application/json' $URL/api/auth/token \
  --data '{"userId":1,"password":"fixture-admin","device":{…}}'   # auth-token.json (kid: auth-token-kid.json)
curl -H "Authorization: Bearer $ADMIN" $URL/api/me      # me.json
curl -H "Authorization: Bearer $KID" $URL/api/me        # me-kid.json
```

File names follow the API path: drop `/api/`, `/` becomes `-`. Demo mode serves
them by the same rule.

Not captured, and left alone by the script:

- demo answers captured once and then edited for the screens (longer texts, a
  cast, more to continue): `auth-token`, `me`, `profiles`, `home`, `items-movie`,
  `items-series`, `items-1`, `items-4`, `books-15`. The list is `edited` in the script;
- demo answers written by hand, for what the fixture server has not: `demo-*`,
  `channels*`, `items`, `items-6`, `items-7`, `items-*-trailers`, `trailers-demo-*`,
  `requests-*`, `search-paddington`, `title-movie-*`, `offline-entries`,
  `me-playback-prefs`, `auth-media-key`, `device-copies-options`, and the pictures
  they name;
- test fixtures written by hand: `together-*`, `sse-together.txt`, `channels*`,
  `cards-search`, `diag-rtp-streams-ios`, `sample.vtt`, `store3.zip`, `deflate1.zip`.

When such an answer changes on the server, change these files by hand.

## Demo mode

Debug builds only (VaultUI/Demo and the component catalogue are `#if DEBUG`; a Release build drops
the fixtures from its bundle in the «Drop demo fixtures (Release)» step).
Launch arguments `-VaultDemo 1 -VaultScreen <route>` run the app on the
captured JSON in `Resources/Demo` (no server, an in-memory token, the account
«Демо»). Routes: `address`, `profiles`, `password`, `home`, …,
`album-playing` (the album with the mini player), `components` (the
component catalogue) — see `DemoMode.routes`. Extra flags: `-VaultMini 1`
loads the album (paused) on any route so the mini player shows over the
page, `-VaultLandscape 1` turns the window to landscape (UI tests use
`XCUIDevice.orientation`, which is more reliable on iPad), `-VaultCaption 1`
shows a subtitle cue in the `player` route, `-VaultVolume <0…1>` fixes the
volume track and speaker at that level (the simulator has no system volume
to read or set).

The `player` route opens the video player on the bundled 2-second clip
(`Resources/Demo/video/demo.mp4`, served as a saved copy: AVPlayer cannot go
through the demo URL protocol), paused so the controls stay up.

## Installing on devices

Needs a free Apple ID added in Xcode (Settings > Accounts) and, in
`Local.xcconfig`, `DEVELOPMENT_TEAM` (your Personal Team id) and a
globally unique `VAULT_BUNDLE_ID`.

### iPhone and iPad

1. Connect the device by cable, tap Trust, and turn on Developer Mode
   (Settings > Privacy & Security > Developer Mode; the device restarts).
2. `xcrun devicectl list devices` shows the UDID.
3. `make apple-device DEVICE=<udid>` builds with `-allowProvisioningUpdates`,
   installs with `devicectl` and launches the app. The same command works for
   the iPad; the app uses the sidebar layout there.
4. First launch: Settings > General > VPN & Device Management > your Apple ID >
   Trust.
5. `make apple-device-test DEVICE=<udid> VAULT_FIXTURE_URL=<url>` runs
   `VaultAppTests` on the device against a `--lan` fixture server.

A Personal Team profile lasts 7 days. After that the app no longer opens. Connect
the device (cable or the same Wi-Fi) and run `make apple-device` again (or
Product > Run in Xcode). Downloads and settings live in the app container and
survive the reinstall; deleting the app removes them. Limits of the free team:
3 devices and 10 App IDs per week.

## Design system

Every screen takes its parts from one palette, so the look is the same
everywhere (HIG, iOS 26):

- `VaultUI/Theme/Tokens.swift` — colours, spacing (4-pt grid), radii,
  strokes, shadows, typography roles, control and card sizes, the artwork
  placeholder formula. Every size, font, radius and colour on
  a screen is one of these.
- `VaultUI/Theme/Glass.swift` — `.glass(in:)` is the system Liquid Glass
  (`glassEffect`, always `Glass.regular`) for the control layer that is not
  a button (the mini player, toasts, chrome); content surfaces take
  `.surface()`. Regular glass is what the system's Liquid Glass setting
  (Clear … Tinted, iOS 27 Settings › Appearance) applies to, so there is no
  `.clear` glass and no darkening tint of our own; a tint is only colour
  (the reader's page). Reduce Transparency gets a solid fill.
- `VaultUI/Components/` — `ActionButton` (primary / accent / secondary),
  `IconButton`, `ChipButton`, `ActionTile` and the `.actionButtonStyle`,
  `.iconButtonStyle`, `.menuButtonStyle` modifiers are the system iOS 26
  `.glass` / `.glassProminent` button styles with the app's shape, size and
  tint; `.mediaButtonStyle(.circle / .capsule)` is the player's controls over
  the picture, glass at the full 44 pt (the TV app's size); `SegmentedControl` is the system segmented picker; `EmptyStateView`
  wraps `ContentUnavailableView`. Also `ActionRow`, `ListRow`, `MenuRow`,
  `SectionHeader`, `MetaLine`, `Badge`, `PageTitleBlock`, `Toast`,
  `SheetChrome`, `TextButton` and `GlyphButton` (words and glyphs that act
  without glass), the download, request, way and highlight rows, cards,
  shelves (widths from the container, `Tokens.Card`)
  and `RemoteImage` (downsampled off the main actor, `ArtworkPipeline`).
  Cards lift and rows highlight under the iPad pointer.
- The demo route `components` shows the whole palette
  (`docs/screenshots/app-components-phone.png`, and the full-height
  `app-c-components.png` and `app-c-components-rows.png` from
  `make apple-snapshots`).
- The widgets cannot link VaultUI: the values both draw with are numbers in
  `VaultCore` (`SharedPalette`), and `Widgets/WidgetLook.swift` is the
  widgets' own token file.
- `DesignSystemGuardTests` (VaultUI, and `App/`, `Widgets/` and the rest of
  the package) fails on materials, raw `glassEffect`, literal
  colours, literal padding/spacing, raw text styles, fixed font sizes,
  literal frame sizes, radii, shadows, line widths and grid minimums, and
  hand-made buttons (a `ButtonStyle` of its own, interactive glass behind a
  label, the pre-glass `.bordered` styles) outside the token files; Components/
  is held to the colour, font, size, spacing and button rules too (a
  short, documented allow-list).
- `DesignShotsUITests` saves demo screens in portrait and iPad landscape
  when `TEST_RUNNER_SHOTS_DIR` is set (see the test's header).
- `LiveTVShotsUITests` signs in to a server with channels and films «ТВ»:
  the page with «Продолжить», the banner, the mini-guide, a zap frame by
  frame (the held picture), PiP; set `TEST_RUNNER_TV_SERVER`,
  `TEST_RUNNER_TV_PROFILE`, `TEST_RUNNER_TV_PASSWORD` and
  `TEST_RUNNER_TV_SHOTS_DIR` (see the test's header). It signs out at the end.

## Layout

```
.
  project.yml              XcodeGen spec (Vault.xcodeproj is generated, git-ignored)
  Local.xcconfig.example   team and bundle id template
  App/                     @main, the delegate adaptors, Info.plist, entitlements, assets
  Widgets/                 the home screen widgets' extension
  AppTests/                VaultAppTests, hosted by the app (Keychain, launch, fixture sign-in)
  UITests/                 VaultUITests, the tests that drive the app by touch
  VaultKit/
    Sources/VaultCore/     API client, models, tokens, accounts, clock (Foundation only, no UI)
    Sources/VaultUI/       SwiftUI screens, theme tokens, L10n (Russian and English), demo mode
    Sources/VaultVoice/    the voice of «Смотреть вместе» (LiveKit)
    Sources/VaultReaderWeb/ foliate-js reader bundle and its WKWebView bridge
    Tests/                 VaultCoreTests, VaultUITests
  scripts/                 fixture server, capture, screenshots, Linux checks
```

## Security notes

- Device tokens live in the Keychain (`<bundle id>.token`). (An ad-hoc Mac build has no
  data-protection keychain and used a 0600 `tokens.json` in its Application
  Support container instead; the code for it is still in `VaultCore`.)
- `Authorization: Bearer` goes only to this server's own configured addresses (same
  scheme, host and port). A plain-http address gets it only after it has answered
  as this server (`/api/health` with the stored server id) and while the server is
  reachable; an https one is known by its certificate. Downloads start by the same rule; one
  already under way when the device leaves home stays at its address until another one
  answers. Other hosts (TMDB, Cover Art Archive) get a credential-less session. The API
  sessions store and send no cookies.
- ATS allows plain HTTP (home servers on the LAN); prefer https for the address
  outside home. The address screen and «Адрес вне дома» warn about a plain-http
  address outside the home network (`AppModel.isInsecureRemote`).
- **A media key is a 12-hour credential in URLs; never paste keyed URLs into logs.**

## Licence

`AGPL-3.0-or-later` ([LICENSE](LICENSE)), with an additional permission to distribute the app through app
stores and to combine it with the platform's libraries ([APP-STORE-EXCEPTION.md](APP-STORE-EXCEPTION.md)).
Contributions are made on the same terms. The e-book reader's page, built from the server's repository, keeps its
own licences (MPL-2.0, MIT and BSD), and third-party libraries keep theirs.

The name "Antresol", its logo and the app icon are not covered: a fork must use its own name and artwork
([TRADEMARKS.md](https://github.com/antresol-app/antresol/blob/main/TRADEMARKS.md)).
