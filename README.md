# RunWatch

A running coach for iPhone that buzzes your Huawei Band with coaching alerts and reads heart rate from it (live, or from Apple Health after the run). It's built for an 18-week half-marathon plan, and it's built and installed without a Mac and without paying for anything.

- **Structured workouts** written as one line of text: `15min wu E, 6x(800m I / 400m jog), 10min cd E`. Paces come from your VDOT and heart-rate zones from your threshold HR, so the whole plan adjusts when you get fitter.
- **The band buzzes** on every step change, when your HR goes over the step's ceiling (for example Zone 2 > 152), when an interval is too fast or too slow, and for gel and drink reminders.
- **Two heart-rate modes**, because the Band 10 can't show notifications while it broadcasts heart rate. *Band buzzes* (default): the band stays linked to Huawei Health, shows RunWatch's alerts and runs its own workout; RunWatch adds that heart rate from Apple Health afterwards. *Live heart rate*: the band broadcasts to RunWatch and the phone vibrates for alerts. Any Bluetooth chest strap works in live mode too. See [docs/BAND_TEST.md](docs/BAND_TEST.md).
- **Spotify keeps playing.** RunWatch never makes a sound and never touches the audio session (details below).
- **Locked phone works.** Time-based alerts are handed to iOS in advance, so they arrive even if iOS suspends the app. Bluetooth and GPS keep it running.
- **Treadmill mode**: GPS off, distance from the step counter. It learns your stride from the treadmill's distance readout.
- **After the run**: laps, time in each zone, how well you hit each target, cardiac drift and easy-run efficiency over time. Export to TCX, or upload straight to Strava.
- **Lab**: play a simulated or recorded run through the real coaching engine at 10–60× speed. Your band buzzes as it would on the road, and the Lab shows why each alert fired or was held back.

## Music: how Spotify keeps playing

| What could interrupt music | What RunWatch does |
|---|---|
| Voice prompts or sounds | None. Alerts are notifications with no sound. The band vibrates and shows short text such as `> I 2/6 800m` or `HR 158 > 152`. In Live heart rate mode the phone vibrates instead, with no sound. |
| The app claiming the audio session | RunWatch never creates an audio session and has no `audio` background mode. Spotify stays the "Now Playing" app. |
| The band's music controls | They keep controlling Spotify, because RunWatch never takes over Now Playing. (Not while the band broadcasts heart rate: then it's cut off from Huawei Health.) |
| Pausing or skipping without the phone | Say "Hey Siri, skip step in RunWatch" or "Pause RunWatch", or put either on the Action Button or Back Tap. Siri may lower the music for a moment while it listens. |

## Install (no Mac, free Apple ID)

Every push to `main` is built by GitHub Actions on a macOS machine. The app is published to the [nightly release](https://github.com/ardapkr/RunWatch/releases/tag/nightly) as `RunWatch.ipa`.

You need to sign it with your own free Apple ID. Pick one way:

- **SideStore (recommended, refreshes on the phone):** add this source in SideStore:
  `https://github.com/ardapkr/RunWatch/releases/download/nightly/apps.json`
  New builds then show up as updates.
- **Sideloadly or AltServer on Windows:** download `RunWatch.ipa` from the nightly release and sideload it with your Apple ID.

`RunWatch.ipa` asks for Apple Health access (to read the band's heart rate after a run). If your sideloading tool refuses it, use `RunWatch-basic.ipa` from the same release: everything else works the same.

Free Apple ID apps expire after 7 days. Refresh before then: SideStore can do it on the phone, Sideloadly and AltServer need the PC. Your runs and settings survive refreshes and updates. Don't delete the app, because that deletes its data.

On the iPhone, turn on **Settings › Privacy & Security › Developer Mode** (iOS asks for this after the first sideload).

## First-time setup

1. **Notifications:** open RunWatch and allow notifications. In **Huawei Health** › your band › Notifications, turn notifications on, and turn on **Other** apps (RunWatch counts as one). Set iPhone Settings › Notifications › Show Previews to Always.
2. **Test:** with the band *not* broadcasting, open Settings › Lab and tap *Buzz now*, then *Buzz in 10 s* and lock the phone. Both should vibrate the band.
3. **Heart rate:** in Huawei Health set the band's High heart rate limit (Workout settings) and let it share heart rate with Apple Health. For live heart rate instead, open HR Data Broadcasts on the band and pick it in Settings › Live heart rate.
4. **Plan:** go to the Plan tab and pick the Monday of week 1. Week 1 starts with a 5K time trial and week 2 with a 30-minute threshold test. Afterwards, open each run in History and tap *Use as…*, which sets your paces and zones.

[docs/BAND_TEST.md](docs/BAND_TEST.md) is the full first-day checklist.

## Writing workouts

```
15min wu E, 6x(800m I / 400m jog), 10min cd E
10min wu E, 3x(10min T / 2min jog), 10min cd E
90min E
21.1k H
```

| | |
|---|---|
| Amounts | `90s` `10min` `1h` `800m` `5k` `1.5km` `2mi` `open` |
| Paces | `E` easy, `M` marathon, `H` half marathon, `T` threshold, `I` interval, `R` repetition, or a fixed pace `@4:30` / `@4:30-4:40` |
| Heart rate | `Z1`–`Z5`, `<152`, `hr140-152`. `E` adds a Zone 2 ceiling automatically. |
| Step kind | `wu` warm-up, `cd` cool-down, `jog` / `rest` / `walk` recovery |
| Repeats | `6x(800m I / 400m jog)`, `4x200m R` |

You can import a custom plan as JSON from the Plan tab (⋯ › Import). The format is the same as the [built-in plan](RunCore/Sources/RunCore/Plan.swift).

## Strava (optional, free)

1. Go to [strava.com/settings/api](https://www.strava.com/settings/api) and create an app. Use any name and website. Set **Authorization Callback Domain** to `localhost`.
2. In RunWatch, open Settings › Strava, paste the Client ID and Client Secret, then tap Connect.
3. Each run's summary now has an *Upload to Strava* button. Treadmill runs are marked as indoor.

The keys stay in the iPhone's Keychain. Without Strava you can still share a TCX file and upload it on strava.com.

## Your data

Everything stays on the phone. Each run is a folder in **Files › On My iPhone › RunWatch › Runs**. It holds:

- `log.ndjson`: every sensor reading and app event, append-only, so a crash loses at most a second
- `meta.json`: the summary

If the app is killed mid-run, it offers to resume or save the run when you open it again.

## How it's built

```
RunCore/        Pure Swift package: workout parser, engine, alert policy, analysis, TCX, plan, simulator.
                Foundation only, so it's tested on Linux in CI (swift test --package-path RunCore).
App/            SwiftUI app: CoreBluetooth HR, CoreLocation, CoreMotion, notifications, Strava, UI.
AppTests/       Renders every screen in the simulator (uploaded as the "screens" CI artifact) and tests app glue.
project.yml     XcodeGen spec; the Xcode project is generated in CI, never committed.
.github/        core.yml: RunCore tests on Linux. app.yml: unsigned IPA, nightly release, SideStore source, screenshots.
```

All the coaching logic is in `RunCore` and is deterministic, which is why it can be tested on Linux and replayed in the Lab. The app layer only moves data between the sensors, the log file, the engine and notifications.

Without a Mac, edit the code, push, and read the Actions results. To run the core tests locally, use Docker: `docker run --rm -v "$PWD":/src -w /src swift:latest swift test --package-path RunCore`.
