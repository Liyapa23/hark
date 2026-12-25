# Hark

Dictation for the Mac, in the style of Wispr Flow. Hold a key, speak, let go, and the text is pasted into whatever app you are in.
It uses the British English speech model Apple already put on this Mac. Nothing leaves the Mac: the app has no internet code, and the build stops if any appears.

## Use it
| Do this | What happens |
|---|---|
| Hold **Fn** and speak, then let go | The text is pasted |
| Double-tap Fn, or press Space while holding | It keeps listening. Press Fn to finish |
| Esc | Cancel |
| ⌃⌘V or ⌃⌘C | Paste, or copy, the last one again |
| Tap Shift while holding | Tidy up what you said (needs Apple Intelligence switched on) |

Say “new line”, “new paragraph” or “scratch that” as you go. The key, microphone and the rest are in Settings.

**Names it gets wrong:** open History, press the pencil, fix the word, press Save, then “Always”. Dictionary also takes shortcuts, such as your booking link for “my booking link”.

## Where things are
- App: `/Applications/Hark.app`
- History and dictionary: `~/Library/Application Support/Hark/hark.sqlite`. Sound is never saved.
- Timings and errors, never your words: `hark.log` in the same folder
- To remove it: quit Hark, then delete those two.

## Change it
```bash
./build.sh
```
Builds from this folder, checks, signs and installs. `swift test` runs the tests.

It needs macOS 26, Xcode, and an “Apple Development” signing certificate, which Xcode makes for free under Settings, Accounts. To give the app your own identifier, put `HARK_ID=com.yourname.hark` in a file called `local.env`. Keep the same one, or macOS asks for the permissions again.

| File | What it does |
|---|---|
| `HarkCore/HoldMachine.swift` | What each key press means |
| `HarkCore/Cleaner.swift` | Ums, spoken commands, names, spacing |
| `HarkCore/Learn.swift`, `Store.swift` | Learning from fixes; history and dictionary |
| `Hark/Recogniser.swift`, `Mic.swift` | Apple's speech model and the microphone |
| `Hark/Keys.swift`, `Paster.swift` | Watching the talk key; pasting and putting your clipboard back |
| `Hark/Model.swift` | Joins it all up |
| `Hark/Check.swift` | `--check clip.wav`, `--check-paste`, `--check-live`, `--shots folder` |

All of the code was written for this app. Hark is not connected to Wispr Flow or Apple.
