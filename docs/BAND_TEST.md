# First day with the band: test checklist

Do these in order; each one depends on the previous. If a step fails, note its number. Send a screenshot of **Settings › Lab** (scroll to Diagnostics and the log). That's usually enough to find the cause.

## At home (15 minutes)

1. **Install** RunWatch (see README) and open it once.
2. **Pair the band with Huawei Health** as usual. In Huawei Health › your band › Notifications, turn notifications on and make sure RunWatch is allowed. If RunWatch isn't listed yet, do step 3 first and come back.
3. **Notifications:** Today › Quick start › Easy run opens the checklist and asks for notification, location and motion permission. Allow all three, then Cancel.
4. **Buzz test:** Settings › Lab › *Buzz now*.
   - [ ] the band vibrates and shows `> TEST`
5. **Locked-phone buzz:** *Buzz in 10 s*, then lock the phone right away.
   - [ ] the band vibrates while the phone is locked
6. **Symbols:** *Buzz with symbols*.
   - [ ] the band shows ▶ ▲ ■ properly. If they show as boxes or `?`, leave "Use symbols" off. It's off by default.
7. **Heart-rate broadcast:** on the band, turn on heart-rate broadcast (on Huawei bands it's usually called *HR data broadcast* and sits in the band's settings or workout settings). In RunWatch go to Settings › *Connect band*.
   - [ ] Status says "Connected to …" and Heart rate shows your bpm
   - [ ] Lab › Diagnostics › *HR packets last minute* is around 60
   - If it never connects: check whether the band only broadcasts while a workout is running on the band, or only for a few minutes. Note what you see.
8. **Reconnect:** turn Bluetooth off and on in Control Center.
   - [ ] heart rate comes back by itself within a few seconds
9. **Music + alerts together:** start Spotify. Then go to Lab › Simulate, pick any interval workout, Outdoor, 10×, and tap *Play simulated run*. Lock the phone.
   - [ ] Spotify never pauses and never gets quieter
   - [ ] the band buzzes at each step change and once for `HR … > …` around minute 4 (24 s at 10×)
   - [ ] the band's music buttons still pause/skip Spotify
10. **Siri:** during the simulated run, say "Hey Siri, skip step in RunWatch".
    - [ ] the step skips and the band confirms. Siri may lower the music for a moment; that's iOS, not RunWatch.

## First real run (20 minutes, easy)

11. Pick **Easy run** or the plan's session. On the checklist, wait for GPS "Locked" and HR, then tap Start. Lock the phone and put it away. Spotify on.
    - [ ] band buzzes at step changes
    - [ ] if you push HR over the Zone 2 ceiling for ~15 s, the band shows `HR … > …`
    - [ ] music never interrupted
12. End the run and look at the summary.
    - [ ] heart rate has no long gaps (the zone bars add up to roughly the run time)
    - [ ] distance looks right
    - [ ] *Create TCX file* → *Share* works (or *Upload to Strava* if you set it up)

## Later

13. **Treadmill:** pick the treadmill mode, run 20+ minutes with the phone locked, then type the treadmill's distance into the summary.
    - [ ] the app kept running the whole time (step changes buzzed on time)
14. **Crash recovery:** during a short test run, swipe RunWatch away in the app switcher, then open it again.
    - [ ] it offers *Resume*, and resuming continues the same run

## Things only the real band can tell us

- Whether Huawei Health forwards RunWatch's notifications at all, and how much text the band shows (we keep titles under ~16 characters).
- Whether HR broadcast runs in the background with the band's normal Huawei Health connection active at the same time.
- How fast the band vibrates after a notification is sent (normally 1–2 s).
