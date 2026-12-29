# Hark

Dictation for the Mac and iPhone, in the style of Wispr Flow. Hold a key, speak, let go, and the text is pasted into whatever app you are in.
It uses the British English speech model Apple already put on this Mac. Nothing leaves your devices: the apps have no internet code, and the Mac build stops if any appears. The one exception is your choice: say “search for…” in command mode and your browser opens Google.

## Use it
| Do this | What happens |
|---|---|
| Hold **Fn** and speak, then let go | The text is pasted |
| Double-tap Fn, or press Space while holding | It keeps listening. Press Fn to finish |
| Esc | Cancel |
| ⌃⌘V or ⌃⌘C | Paste, or copy, the last one again |
| Click the small bar at the edge of the screen | Start without the keyboard. Drag it to another edge |
| ⌃⌥S | Scratchpad: a small window for notes |
| Tap Shift while holding | Tidy up what you said * |
| Select text, hold Fn, tap Control, and speak | “Make this shorter”, “turn this into a list” * |
| Select text and press ⌃⌥1 to ⌃⌥9 | Run one of your rewrites * |

\* Needs Apple Intelligence switched on in System Settings. It runs on the Mac.

Say “new line”, “new paragraph” or “scratch that” as you go. Cancelled by accident? Press Undo on the bar.

- **Dictionary:** names and brands. Hark offers to remember a name when you correct one.
- **Snippets:** say “my sign off”, get the whole thing.
- **Style:** formal, casual, very casual or excited, for each kind of app.
- **Notes and Meetings:** meeting notes come from your microphone and the Mac's own sound. Nothing joins the call. Tell people first.
- **Figures:** words, streaks, and where you use it.
- **Settings:** the talk key, a mouse button, shortcuts, how long to keep history, and moving your words to the iPhone.

## On the iPhone
The app and its keyboard are in `ios/`. In any app, switch to the Hark keyboard and tap Speak. The first time, it opens Hark, because iOS does not let a keyboard record. Swipe back and keep talking. After that it stays ready for as long as you choose, and an orange dot shows the microphone is open. Sound is thrown away unless you are dictating.

The keyboard has British English autocorrect, which knows your dictionary, and an emoji page with skin tones. Tap delete straight after a correction to get back what you typed. The emoji list comes from Unicode (`ios/Support/Unicode-License.txt`).

It also has history, notes, dictionary, snippets and figures, plus buttons for Control Centre, the Lock Screen and Shortcuts.

To put it on your phone, make `ios/Local.xcconfig` as described in `ios/Config.xcconfig`, open `ios/Hark.xcodeproj` in Xcode and press Run. Then switch on the keyboard and Allow Full Access in Settings.

## Where things are
- App: `/Applications/Hark.app`
- History, notes and dictionary: `~/Library/Application Support/Hark/hark.sqlite`
- Recordings, only if you switch them on, for 14 days: `Sound` in the same folder
- Timings and errors, never your words: `hark.log` in the same folder
- To remove it: quit Hark, then delete those.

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
| `HarkCore/Recogniser.swift`, `Hark/Mic.swift` | Apple's speech model and the microphone |
| `HarkCore/Style.swift`, `Writer.swift` | Styles; rewriting with Apple's model on the device |
| `HarkCore/Meeting.swift`, `Hark/Meetings.swift` | Meeting notes |
| `Hark/Keys.swift`, `Paster.swift` | Watching the talk key; pasting and putting your clipboard back |
| `Hark/Model.swift` | Joins it all up |
| `Hark/Check.swift` | `--check clip.wav`, `--check-paste`, `--check-live`, `--check-meeting me.wav them.wav`, `--shots folder` |

All of the code was written for this app. Hark is not connected to Wispr Flow or Apple.
