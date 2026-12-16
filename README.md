# Sound Control

A menu-bar-only macOS app for switching the sound output from the keyboard.

Press **⌥⌘O** anywhere to open a Spotlight-style list of outputs:

| Key | Action |
| --- | --- |
| Type a name | Highlight the best match (start of name, then start of a word, then anywhere) |
| ↑ ↓ / Tab / ⌃N ⌃P | Move selection |
| ↩ | Switch to the selected output |
| Space | Switch to the selected output (once you've started typing, it's part of the name) |
| 1–9, 0 | Switch to that output immediately (once you've started typing, digits are part of the name) |
| ⌫ | Delete the last typed character |
| ⌥⌘O again | Move to the next output (⌘-Tab style) |
| Esc | Clear what you typed, or close |

You can also click a row, or pick an output from the menu-bar icon. To change the shortcut or turn on launch at login, open **Settings…** from the menu-bar icon.

## Build

Open `SoundControl.xcodeproj` in Xcode and run the **SoundControl** scheme. Requires Xcode with Swift 6; the app
runs on macOS 14+.

To sign the app, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your `DEVELOPMENT_TEAM`.
Git ignores that file, so your team ID stays out of the repo. Signed builds keep their permissions across rebuilds.

```bash
xcodebuild -project SoundControl.xcodeproj -scheme SoundControl build
```

Debug builds are named **Sound Control-Dev** with the bundle ID `com.seanking.SoundControl.dev`, so macOS keeps their
permissions and settings separate from the release app (**Sound Control**, `com.seanking.SoundControl`) and both can
run at once. The dev build defaults to **⌃⌥⌘O** so it doesn't collide with the release app's ⌥⌘O. Grant
Accessibility (Device Control and Data Access) and Local Network access to each one.

Archive (Product › Archive) to build the release app.

To print the detected outputs in the terminal, run the built executable with `--list`, e.g.
`"Sound Control-Dev.app/Contents/MacOS/Sound Control-Dev" --list`.

## Notes

- The global shortcut uses Carbon `RegisterEventHotKey`, so it needs no Accessibility permission.
- Icons are SF Symbols picked from transport type and device name (laptop, display, AirPods, Beats, TV, …).
  AirPlay devices are matched to their Bonjour `model` record to tell HomePod, HomePod mini and Apple TV apart,
  which triggers a one-time Local Network prompt.
- **AirPlay speakers (HomePods, Apple TVs…)** are switched through Control Center. macOS reserves starting an
  AirPlay session for Apple-entitled processes (`com.apple.avfoundation.allows-set-output-device` and friends,
  which AMFI refuses for non-Apple signatures), so Sound Control uses the Accessibility API instead: it opens
  Control Center, presses the Sound output button and the speaker's `sound-device-<name>` toggle, then closes it.
  Elements are found by accessibility identifier, never by screen position.
  - Needs **Accessibility** permission (prompted on first use). See *Build* for keeping it across rebuilds.
  - Speakers are listed straight away from Bonjour (`_airplay._tcp`), with stereo pairs merged. After the first
    switch, Sound Control caches Control Center's own list instead (which also includes devices in standby, like
    some TVs) and refreshes it on every switch, or via **Refresh AirPlay Speakers** in the menu-bar menu.
  - Control Center can't tell same-named speakers apart, so they show as "1 of 3", "2 of 3"… Give them distinct
    names in the Home app to fix that.
  - Local outputs (speakers, displays, Bluetooth) still switch instantly through CoreAudio.
