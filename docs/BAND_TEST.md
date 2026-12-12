# Band test checklist

## Why there are two modes

The Huawei Band 10 holds one connection at a time. It's either linked to **Huawei Health** (it shows notifications, and its music buttons control Spotify) or it **broadcasts heart rate** (HR Data Broadcasts). Huawei's support page says so: bands that only support a single connection disconnect from Huawei Health during a broadcast. So RunWatch can't get live heart rate *and* buzz the band in the same run. You pick one on the pre-run screen:

| | **Band buzzes** (default) | **Live heart rate** |
|---|---|---|
| Band | Linked to Huawei Health, running its own workout | Broadcasting heart rate to RunWatch |
| RunWatch alerts (step changes, pace, gels) | Band vibrates and shows the text | Phone vibrates (no sound) |
| Heart-rate alert | The band's own "High heart rate" limit | RunWatch's per-step ceiling, on the phone |
| Heart rate on the phone | After the run, from Apple Health | Live |
| Band music buttons | Work | Don't work (use headphones or the lock screen) |

RunWatch now stays off Bluetooth unless a Live heart rate run (or Settings › Live heart rate) needs it. It also lets go of the band when the run ends, so the band can go back to Huawei Health.

If a step fails, note its number and send a screenshot of **Settings › Lab** (Diagnostics).

## Set up once (10 minutes)

1. **Install** the latest build (Sideloadly, same as before).
2. **Stop broadcasting:** on the band, leave HR Data Broadcasts. Open Huawei Health and wait until the band shows as connected.
3. **Huawei Health › Devices › your band › Notifications:** turn Notifications on. RunWatch has no switch of its own there; it counts under **Other** apps, so turn that on.
4. **iPhone Settings › Notifications:**
   - Set Show Previews to **Always**.
   - Under RunWatch, allow notifications, turn Lock Screen, Notification Center and Banners on, and set Show Previews to **Always**.
5. **Keep these on/off:**
   - Focus and Do Not Disturb off.
   - Background App Refresh on for Huawei Health.
   - In iPhone Settings › Bluetooth › ⓘ next to the band, turn on **Share System Notifications** if you see it.
6. **Buzz test** (band not broadcasting): RunWatch › Settings › Lab › *Buzz now*, then *Buzz in 10 s* and lock the phone.
   - [ ] the band vibrates and shows `> TEST`
   - If it doesn't: try *Test A*, *Test B* and *Test C* (each in 10 s, phone locked) and note which ones buzz. Test C makes a sound.
7. **The band's own HR alert:** Huawei Health › Me › Settings › Workout settings › Exercise heart rate settings. Turn on **High heart rate** and set the limit to your Zone 2 top. The RunWatch pre-run checklist shows the number, for example 152. It's one limit for every workout, so raise it (or turn it off) on interval days.
8. **Apple Health:** in Huawei Health, find the Health app sharing setting (Me › Settings › Data sharing, or similar) and allow it to write heart rate and workouts.

Optional: the Developer › Bluetooth logging switch you turned on isn't needed. You can turn it off.

## First run: Band buzzes

9. Spotify on. In RunWatch, pick Easy run and keep **Band buzzes**. Tap Start. Then on the band, start Workout › Outdoor run. Lock the phone.
   - [ ] the band shows your heart rate and buzzes with RunWatch's step changes (`> E 10:00`, …)
   - [ ] the band's music buttons still control Spotify
   - [ ] Spotify never pauses and never gets quieter
   - [ ] if your HR goes over the limit from step 7, the band warns you
10. End the workout on the band, end the run in RunWatch, then open Huawei Health so the band syncs. Back in RunWatch, open the run and tap **Add heart rate from Apple Health**. (RunWatch also tries this by itself when you open the summary.)
    - [ ] iOS asks whether RunWatch may read heart rate. Allow it.
    - [ ] Heart-rate zones appear, and laps show heart rate
    - If it says Apple Health "isn't available to this install", your free Apple ID didn't get HealthKit. Tell me; everything else still works.
    - If it says "no heart rate yet", wait a minute after opening Huawei Health and tap again.

## Live heart rate (optional)

11. On the band, open HR Data Broadcasts. In RunWatch's pre-run screen pick **Live heart rate**. The checklist shows your bpm. Tap Start, and lock the phone.
    - [ ] the phone vibrates (twice) at each step change. Keep it against your body.
    - [ ] after the run, the summary has heart rate with no long gaps
    - [ ] Spotify keeps playing (the vibration has no sound)
12. End the run, then leave HR Data Broadcasts on the band.
    - [ ] Huawei Health reconnects to the band

## Later

13. **Treadmill:** use Treadmill mode and run 20+ minutes with the phone locked. Then type the treadmill's distance into the summary.
    - [ ] step changes buzzed on time the whole run
14. **Crash recovery:** during a short test run, swipe RunWatch away in the app switcher and open it again.
    - [ ] it offers *Resume*, and resuming continues the same run

## Still unknown until tested

- ~~Whether the band shows RunWatch's silent notifications~~ Confirmed 2026-12-12: *Buzz now* vibrates the band once broadcast is off. Locked phone works too. Still to check: how much text fits.
- Whether Huawei Health writes heart rate to Apple Health every few seconds or only a workout average. Only every-few-seconds samples give useful zones.
- Whether Sideloadly enables HealthKit with a free Apple ID. If installing `RunWatch.ipa` fails, `RunWatch-basic.ipa` from the same release has no HealthKit and installs like before.
- Whether the phone vibrates for alerts while it's locked in Live heart rate mode (iOS may skip vibrations from apps in the background).
