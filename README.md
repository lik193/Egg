<p align="center">
  <img src="Resources/Onboarding/comic-upright.png" width="220" alt="AirPoise mascot wearing AirPods">
</p>

<h1 align="center">AirPoise</h1>

<p align="center">
  A tiny Mac menu-bar app. Control your Mac with AirPods gestures and voice.
</p>

<p align="center">
  <a href="#what-you-need"><img src="https://img.shields.io/badge/macOS-14%2B-black?style=flat-square" alt="macOS 14+"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-e31b23?style=flat-square" alt="MIT"></a>
</p>

AirPoise uses AirPods motion sensors to run shortcuts when you nod, shake, glance, or tilt. Use voice to run saved actions or dictate into another app.

No camera. No account. No internet. It lives in the menu bar, not the Dock.

This is the **Mac app**. It is not the sitting cushion sold at airpoise.com.

---

## Quick start

1. Build and open the app using the instructions below.
2. Put on **AirPods Pro / 3 / 4 / Max** or **Beats Fit Pro**, and set them as the Mac’s sound output.
3. Allow **Motion & Fitness** when asked.
4. In **Settings → Gestures**, face forward and click **Calibrate upright** to save your current position. While calibration is open, you can raise your chin slightly with your ears level to help AirPoise distinguish looking up from ear tilt.
5. Right-click the menu-bar icon for **Settings**, or use **Voice commands** or **Dictate** in the AirPoise popover.

If macOS blocks the app: right-click AirPoise → **Open**.

---

## How to control it (shortcuts and more)

### Changes in this version

- Record custom head gestures and assign actions to them.
- Run saved voice commands and dictate text into other apps, with configurable stop conditions.
- Calibrate an upright position and optionally use a chin-up sample to improve direction detection.
- Use expanded actions, including recorded keyboard shortcuts, media controls, text, and voice.
- Navigate a simplified menu bar and Settings interface. The earlier posture coach and onboarding screens have been removed.

Everything is in **Settings** (right-click the menu-bar icon → Settings).

### Actions — pick what each head move does

Open **Settings → Actions**, choose a gesture, then choose what it should do. Click **Detect a gesture** to select it by moving your head. Actions stay paused while you try movements.

| You can bind a gesture to… | Examples |
|---|---|
| Keyboard shortcut | Record a key or key combination. Press Escape to cancel recording. |
| Apple Shortcuts app | Run a Shortcut by name |
| Open a link or an app | URL, or pick an `.app` |
| Media / volume / brightness | Play-pause, next, mute, brighter |
| Mac system stuff | Mission Control, Spaces, screenshot, lock, Spotlight, sleep |
| Notification, speak, or paste text | A ping, a spoken line, clipboard paste |
| Start voice | Listen for a saved command |
| Dictate | Insert spoken text into the focused field |
| Activate Siri | Open Siri on the Mac |
| Shell or AppleScript | Only if you write that command yourself |
| Nothing | Leave it unassigned |

**Out of the box**

| Head move | What it does |
|---|---|
| Nod | Play / Pause |
| Look left / look right | Switch Space (desktop) |
| Hold left tilt | Mission Control |
| Shake | Start voice |
| Everything else | Off until you assign it |

Turn a gesture off by setting its action to **Do nothing**. The menu bar’s **Gestures** switch keeps **Start voice**, **Dictate**, and **Activate Siri** available. **Pause motion** suspends all head gestures.

Keyboard shortcuts and Space switching need **Accessibility** (Settings → General → Open System Settings). Space switching also needs the corresponding shortcuts enabled under **System Settings → Keyboard → Keyboard Shortcuts → Mission Control** and a desktop in that direction.

Click **Record** to capture a shortcut. If macOS intercepts it first, use **Set keys…** to pick the base key and modifiers directly.

For play/pause and track changes, **Media** can target Apple Music, Spotify, or system media keys. macOS may ask for **Automation** permission to control the player. Mute and unmute use the current audio output's mute control.

### Gestures — how sensitive the moves feel

**Settings → Gestures**

- **Gesture shortcuts** — toggle regular gesture shortcuts
- **Pause motion shortcut** — record a global key combination that pauses or resumes motion from any app
- **Toggle gestures shortcut** — record a separate key combination for the Gestures switch
- **Sensitivity** — easier or harder to trigger
- **Cooldown** — wait between triggers so you don’t double-fire
- **Hold duration** — how long to hold a tilt
- A list of moves with a short how-to for each

For a **nod**, dip your chin and quickly return to center. For **look up** or **look down**, briefly hold the direction. For a **shake**, turn across center once. A left or right glance returns directly to center.

The menu-bar icon shows motion on the upper dot and the Gestures switch on the lower dot. Green means on, an outline means off, and amber means motion is waiting for AirPods data or permission.

### Custom gestures

Open **Settings → Custom Gestures**, add a gesture, and record three matching examples. Hold still before and after each example. Use a short movement that tilts or turns the earbuds, then pick an action. A facial expression alone may produce too little earbud motion. When an example matches a custom gesture, its action takes precedence over built-in gestures for that movement.

### Voice

Open **Settings → Voice Commands** to bind a phrase to an action. Click **Voice commands** in the menu bar or use a gesture assigned to **Start voice**. Say the saved phrase on its own, then pause for about a second to submit it. The menu bar's Voice commands button works with Gestures off and while motion is paused. Speech and microphone permissions are requested the first time you start listening.

Use **Speak** as an action to read a line aloud with macOS text to speech.

### Dictation

Place the cursor in a text field and choose **Dictate** from the AirPoise menu. Say “end dictation,” pause for 2.5 seconds, or click **Insert now** to insert what you said. Set your own stop phrase and pause length under **Settings → Dictation**. Leave the phrase blank or set the pause to **Off** to disable that trigger.

Pauses shorter than the selected time keep what you’ve said and let you continue speaking.

To start dictating hands-free, assign **Dictate** in **Actions** or **Custom Gestures** and perform the gesture with the cursor in a text field.

Allow Accessibility so AirPoise can paste into the field you started from. If focus changes or paste is unavailable, use **Copy text** on the dictation card.

Dictation submits after about a minute if you keep speaking. You can start another dictation in the same field.

### Switch AirPods to the Mac

Choose **Use AirPods on Mac** in the AirPoise menu. This plays a short chime to prompt automatic switching and selects the AirPods output when macOS makes one pair available. If macOS asks you to confirm the switch, click **Connect**.

### General

Launch at login, check Motion and Accessibility status, or invert an axis if a direction feels backwards on your buds.

---

## What you need

- **macOS 14 Sonoma** or later
- AirPods with **head tracking**: Pro, 3, 4, Max, or Beats Fit Pro, worn and selected as Mac audio output
- Original AirPods / AirPods 2 will not work (no motion sensor). The menu bar will say “No head-tracking buds”

---

## Honest limits

- About 25 samples a second. Fine for sitting and discrete gestures, not a VR headset.
- Intel Macs on Sonoma may run. Apple Silicon is what we test.

---

## Privacy

Voice uses on-device recognition for the current system language when available. AirPoise does not save recordings or transcripts. Settings stay in `~/Library/Application Support/AirPoise/`. See [SECURITY.md](SECURITY.md).

---

## Build from source

Always run the **`.app`**, not the raw `swift build` binary. macOS needs `NSMotionUsageDescription` in the app bundle.

```bash
./scripts/build-app.sh
open dist/AirPoise.app
```

```bash
./scripts/make-dmg.sh          # disk image
swift test --package-path .    # tests
```

---

## How the sensors work (for developers)

Apple already fuses the AirPods accelerometer + gyro for Spatial Audio. AirPoise does not invent a second compass. It reads `CMDeviceMotion` (~25 Hz).

The default headphone frame uses **x = right ear, y = nose, z = crown**. Upright calibration learns a gravity and forward reference from the wearer's upright and chin-up samples. Yaw is measured relative to the current motion stream and re-centers on reconnect. Invert an axis in Settings → General if it reads backwards.

| Field | Used for |
|---|---|
| `attitude` | Relative yaw for turns |
| `gravity` | Pitch, roll, and lean relative to upright |
| `rotationRate` | Flick energy, hold-still, walk rejection |
| `userAcceleration` | Ignore tracking while you walk |
| `sensorLocation` | Which bud is the motion source |

Smoothing is a 1€ filter. A watchdog re-subscribes after idle/wake. Ear detection connect/disconnects as you put buds in or take them out.

| Path | What |
|---|---|
| `Sources/AirPoiseCore` | Math, pose, gestures, settings. No AppKit |
| `Sources/AirPoise` | Menu bar, voice capture, overlays, Settings |
| `Tests/AirPoiseTests` | Unit tests |
| `scripts/build-app.sh` | Build the `.app` |

## Uninstall

Quit AirPoise, delete the app, and optionally:

```bash
rm -rf ~/Library/Application\ Support/AirPoise
```

Turn off Login Items if you enabled launch-at-login.

## License

[MIT](LICENSE) © 2026 Jaskirat Singh
