# Logic Velocity Fader 0.24

This prototype maps a fader from a selectable MIDI input to the Velocity
slider for the selected MIDI note(s) in Logic Pro's Piano Roll. Choose the MIDI
input, channel (1–16), and CC number (0–127) in the app before starting. The
defaults are the first available input, channel 1, and CC 85. It edits the
stored note velocity; it does not add MIDI CC automation to the region.

## Build

From this folder, run:

```sh
mkdir -p VelocityFader.app/Contents/MacOS
swiftc VelocityFaderApp.swift -o VelocityFader.app/Contents/MacOS/VelocityFader \
  -framework AppKit -framework ApplicationServices -framework CoreMIDI
```

Then open `VelocityFader.app`. In **System Settings > Privacy & Security >
Accessibility**, add **Velocity Fader.app**, enable it, and quit/reopen the
helper. Select note(s) in Logic's Piano Roll, choose the MIDI input, channel,
and CC number, then click **Start**. Use **Refresh** after connecting or
disconnecting a MIDI device. The selections are locked while listening. The
app does not read or display Logic's current velocity. The first received CC
is only used as the controller's starting position; the app waits for a
changed CC before sending a value. MIDI CC 0 and CC 1 both map to Logic
velocity 1, since a stored MIDI note cannot have velocity 0. The value is
normalized using the Accessibility range exposed by Logic's Velocity slider
and rounded to Logic's 0–127 slider steps. After movement is detected, every
subsequent CC value is sent to Logic once, in arrival order, with no delay or
coalescing. Click **Stop** to pause input, or close the window/use **Quit
Velocity Fader** to stop the listener and exit the app. **Hide Velocity Fader**
or **Command-H** hides the app without stopping MIDI input; click the app in
the Dock to show it again.

The app does not read the slider back or retry writes based on readback. A
successful result means the Accessibility write request was accepted; it does
not verify Logic's displayed value. The status line reports Accessibility
write errors.
