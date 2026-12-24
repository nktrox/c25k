# Hello 5K — a 9-week walk-to-run plan for Apple Watch + iPhone

Built for running with **just the watch and headphones**: the watch app is standalone
(no phone needed on the run). It keeps itself alive with a HealthKit workout session, so
cues keep firing when the screen is off or your wrist is down.

## What's here

| Folder | What |
|---|---|
| `Shared/` | 9-week plan (27 runs, 5-min warm-up and cool-down), interval timeline and cue logic, progress store that syncs between phone and watch |
| `Watch/` | Workout engine (HKWorkoutSession, heart rate, GPS distance and route, saves to Health), voice and haptic cues, watch screens |
| `iOS/` | Plan overview, run history, settings |
| `Tests/` | Unit tests for the plan and timing |

## Starting a run: phone or watch

- **Watch only (phone at home):** press Start on the watch. Everything runs on the watch.
- **Phone with you:** press **Start on Apple Watch** on the phone. The phone opens the watch
  app into the run (it uses HealthKit's `startWatchApp`). The watch still does the timing,
  heart rate, GPS and saving. The phone shows a live screen (countdown ring, next segment,
  heart rate, distance) with its own Pause, Skip and End buttons.
- A run you start on the watch also appears live on the phone if the phone is nearby.

**Which device speaks the cues:** set in Settings › Speak cues on. The default,
*Automatic*, uses the device you started on. For a run started from the iPhone, the watch
takes the cues over for the rest of the run if music is playing on it, or if the iPhone has
no headphones connected. *Watch* or *iPhone* forces one. (The watch simulator never reports
other apps' audio, so check the music part on a real watch: the cue log says what it saw.) If the phone loses its connection mid-run, the watch speaks the cues.
Haptics always play on the watch.

**During a run (watch):** swipe left for Pause / Skip / End. The main screen shows the current
segment, a countdown ring, heart rate, distance, what's next and how long is left.

**Cues:** spoken at each segment start, plus "Get ready to run" (10 s before a run),
"Halfway" (runs of 8 min or longer), "One minute left" (runs of 3 min or longer), "Ten seconds",
and "Workout complete". Each cue also gives a distinct haptic (run = up, walk = down); the run
one is the longest, to stand out among notifications.

**Voice cues** (Settings): *On* says all of the above, *Reduced* only the start of each
segment and "Workout complete", *Off* nothing (haptics still play).

## Install on your devices

1. Open the project in Xcode:
   ```bash
   open C25K.xcodeproj
   ```
   (After editing `project.yml`, regenerate it with `xcodegen generate`.)
2. Select each target (**C25K**, **C25KWatch**) › Signing & Capabilities › choose your Team.
   If the bundle ID is taken, change `dev.c25k.app` in `project.yml` (keep the watch ID as
   `<app id>.watchkitapp` and update `WKCompanionAppBundleIdentifier`), then regenerate.
3. Run the **C25K** scheme on your iPhone. The watch app installs with it. Or run the
   **C25KWatch** scheme straight onto the Ultra.
4. On the watch, open Hello 5K once and allow Health and Location.

A free Apple ID works, but apps installed with one expire after 7 days. A paid developer
account ($99 a year) lasts a year and lets you use TestFlight.

## How the watch plays cues

watchOS is inconsistent about sending short speech to Bluetooth headphones, so the watch
chooses between two modes itself (`CueSpeaker`, `CueRouting`):

- **Prompts** (default): your music keeps playing and is lowered while a cue speaks.
- **Long-form audio**: reliably reaches Bluetooth headphones, but pauses other audio for the
  rest of the run.

If a cue comes out of the watch speaker while music is playing (so headphones must be
connected), the watch switches to long-form audio and replays the cue, and remembers to
start in that mode next time music is playing. Without music it can't tell whether
headphones are connected, so it stays with prompts. Verify this on a real watch with
headphones: the simulator has no Bluetooth. Haptics fire either way.

**When a cue can't be heard:** a cue that can't start, or that something cuts off (a
notification, Siri, a call), is tried again (`CueDelivery`): for up to 10 s when it says to
run or walk, 3 s for the rest. If headphones mode stops working, the watch goes back to
prompts. When the iPhone speaks the cues it answers each one, and the watch says it itself if
there's no answer within 2.5 s. Settings › Cue log on the watch lists what happened to each
recent cue (`CueLog`); it stays on the watch.

## If the app goes away mid-run

The watch and the iPhone each write their run to disk every few seconds (`RunRecovery`).
Opened again within 10 minutes, the app carries the run on, with the time that passed
counted and the same Apple Health workout. After longer, the run is saved to History as it
stood, as ended early. The GPS route in Health only covers the part after the app came back.

## Next Run widget

`NextRunWidget/` is shared by the iPhone (Home and Lock Screens) and the watch (faces and
Smart Stack). The app writes the next day to the app group `group.<bundle ID>` when progress
changes, and the widget reads it.

## iCloud

The iPhone keeps a copy of the synced state (runs, erased-run IDs, settings) in the user's
iCloud key-value storage (`CloudSync`), merged the same way as with the watch, so a new
iPhone gets its progress back and two iPhones combine rather than overwrite. Each run, and
each erased run, is its own key, and each iPhone's settings are another: iCloud keeps the
newest write per key, so a fresh install that uploads before its download arrives can't
wipe runs it hasn't seen. The watch
syncs through the iPhone. Settings › Sync with iCloud turns it off on that iPhone.

## Rating prompt and coffee link

Apple's rating prompt appears once a week of the plan is done, at most once every 60 days
(`RatingPrompt`). Watch runs reach the iPhone only when its app opens, so any week finished
in the last 14 days counts, unless the latest run was ended early. It asks 2 s after a run's
summary is closed, or after the app has sat open for 10 s, so it doesn't land on someone who
opened the app to start a run. "Buy me a coffee" in Settings › About opens the page in
`CoffeeLink.page`, and shows only to people on the US App Store (Guideline 3.1.1(a)).

## Ideas for later

- Run reminders
- Route maps in History (the GPS route is already saved to Apple Health)
- A plan for after week 9

## Things only a real phone and watch can verify

None of these can run in the simulator. Check them on your first runs:
1. Phone **Start on Apple Watch** opens the run on the watch, with the day you picked.
2. The phone's live screen stays current, and its Pause, Skip and End buttons control the watch.
3. With the phone locked in your pocket, cues still speak through your headphones.
   (The iPhone app has the background audio mode for this.)
4. Walk out of range of the phone mid-run: the watch should start speaking the cues itself.
