<p align="center"><img src="docs/icon.png" width="128" alt="Purrsture icon: a cat sitting tall on a spirit level"></p>

<h1 align="center">Purrsture</h1>

<p align="center"><b>A tiny cat in your Mac's menu bar that nags you to sit up straight.</b><br>
Free, open source, and fully private: your camera never leaves your Mac.</p>

<p align="center">
<img src="docs/popover.png" width="300" alt="Popover: the cat sits on a spirit level, posture readings below">
&nbsp;
<img src="docs/nudge.png" width="380" alt="The slumped cat pops up in the corner: 'You're melting! Sit up before you turn into a puddle.'">
</p>

Purrsture watches your posture through the built-in camera a few times a second. When you slouch, poke your head at the screen, lean sideways, or creep too close for too long, a cat slides up from the corner of your screen and tells you about it, out loud and in its own way:

> *"I see a croissant. It's you. Uncurl, please."*
> *"Turtle mode detected. Retract the head, please."*
> *"You're leaning like the Tower of Pisa. Level out."*

Sit up and it purrs. Click it and it goes away.

## Install

You need a Mac with **Apple Silicon** and **macOS 14 or later**, plus Apple's free command-line tools (`xcode-select --install`, if you don't have Xcode).

```bash
git clone https://github.com/mihirvasudev/purrsture.git
cd purrsture
./run.sh
```

`run.sh` builds `Purrsture.app` on your Mac in about 20 seconds and opens it. To keep it, copy it to `~/Applications` with `./build.sh --install`, then switch on **At login** in its settings. macOS asks for camera access once. If you rebuild, macOS may ask again.

## Calibrate (about 30 seconds)

<img src="docs/calibration.png" width="560" alt="Calibration: a live mirror with tracked eyes and shoulders, and a checklist">

1. **Sit tall.** A live mirror shows what the cat sees: green dots for your pupils and a brass line for your shoulders. Fix anything the checklist flags, such as lighting, distance, framing, a tilted head, or shoulders out of view. Then click **I'm sitting tall** and hold still for 5 seconds.
2. **Show your slouch** (optional, but recommended). Slump the way you really do at 4 pm. Purrsture learns what *your* slouch looks like and sets its trigger about two-thirds of the way into it. If you skip this step, it uses standard levels.
3. **Done.** It tells you what it learned, for example "Your slouch shows up as: head ~8 cm lower, 12% closer".

Recalibrate from the menu if you move your laptop or change chairs.

## What it checks

Every check compares you with your own calibrated posture, never with a generic ideal.

| Nudge | What it measures |
|---|---|
| **Slouching:** "Sit tall" | Your eyes are physically lower than when you calibrated. The drop is measured in units of your own eye spacing, from the camera's centre, so sitting nearer or further doesn't fake it. |
| **Head forward:** "Chin back" | Your head has sunk towards your shoulders, or your head has nodded forward while moving down or towards the screen. |
| **Leaning:** "Level out" | Your shoulder line is tilted, or your head is off-centre over your shoulders. With your shoulders out of view, your head must tilt *and* move sideways. Tilting your head while you think doesn't count. |
| **Too close:** "Lean back" | Your eye spacing has grown, which means your face is nearer the screen. |

How it avoids nagging:
- **Smoothing.** A median over the last few frames, then light smoothing, so one bad frame does nothing.
- **Hysteresis.** A warning turns on at the trigger level and turns off only below 55% of it, so it doesn't flicker.
- **Leaky timer.** Bad-posture seconds add up, and good posture drains them twice as fast. A quick stretch doesn't reset the countdown, and a quick glance down doesn't trigger it.
- **Looking away doesn't count.** While you look at a second monitor or your phone, it pauses judging instead of guessing.
- **Your natural wobble is measured.** Calibration measures how much you move while sitting still and never triggers inside that range.

**Tuning** (in the popover): nudge after 10 s to 2 min (default 15 s); Fussiness Strict, Normal or Chill; voice on or off; optional macOS banners; an optional local CSV of per-minute stats; open at login.

## Privacy

- **No network, enforced by macOS.** The app runs in the App Sandbox with exactly one permission, the camera. It has no network permission, so it *can't* connect anywhere. To check:
  ```bash
  codesign -d --entitlements - Purrsture.app
  ```
  It lists only `app-sandbox` and `device.camera`.
- **Nothing recorded.** Frames are analysed in memory by Apple's built-in Vision framework (face landmarks and body pose, on the Neural Engine) and then discarded. The only things saved are your settings and your calibration numbers, plus the stats CSV if you switch it on.
- **No downloads at runtime.** The cat's art and voice lines ship inside the app.

## How it works

| File | What it does |
|---|---|
| `Sources/Engine.swift` | Vision measurement (pupils, nose, shoulders, head pose), personal calibration profile, signals and judging, tracker, camera, and offline test tools |
| `Sources/Model.swift` | App state: calibration flow, live framing checks, nudges, voice |
| `Sources/Views.swift`, `Vial.swift`, `Theme.swift` | SwiftUI interface: popover, cat pop-up, calibration window, spirit level, menu-bar glyph |
| `Design/` | Art direction (`STYLE.md`), plus the scripts that made the art and voice |

It analyses 3 frames per second at 640×480, at about 20 ms per frame on Apple Silicon.

### Testing without a camera

```bash
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 Sources/*.swift -o /tmp/purr
/tmp/purr --selftest photo.jpg                    # fake a slouch, moving closer and a lean on a photo; each must be flagged
/tmp/purr --replay video.mov --synth slouch --demo # run the real pipeline over a video, calibrating on its first seconds
/tmp/purr --res Resources --snapshots /tmp/snaps  # render every screen, light and dark, to PNGs
```

`--replay` reports false nudges on a video of someone sitting well. With `--synth slouch|forward|lean|close`, it fakes bad posture from the middle of the video onwards and reports how quickly it was caught. When tuning, the aim is zero false nudges on real footage of people sitting and talking, and a nudge within about 20 s of a faked slouch.

## Making your own cat

- **Art.** `Design/art/gen-cat.sh` generates an 8-pose sprite sheet, then the icon, with Codex image generation. `swift Design/art/slice.swift` keys out the magenta background and cuts the sheet into poses. `swift Design/art/make-icon.swift` builds the `.icns`.
- **Voice.** `Design/voice/make-voice.sh` designs a voice with the [ElevenLabs CLI](https://www.npmjs.com/package/@elevenlabs/cli), renders every line in `Design/voice/lines.json`, and levels them to -18 LUFS. To use it, set `ELEVENLABS_API_KEY`, delete `Resources/voice/*.m4a`, edit the lines and run the script. Only the line text is sent to ElevenLabs.

Pull requests are welcome: new cat lines, more languages, Intel support, or smarter posture signals.

## Credits

The cat's voice was generated with [ElevenLabs](https://elevenlabs.io). The cat art was generated with OpenAI image generation via Codex, then art-directed and cut up by hand. Pose detection uses Apple's Vision framework.

## License

[MIT](LICENSE). Use it, fork it, give the cat a different personality.
