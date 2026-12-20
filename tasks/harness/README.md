# Harness
Run from a folder with `playwright-core` installed (`npm i playwright-core`); uses system Chrome. Screenshots go to `$SHOTS` (default /tmp).
- `e2e.mjs <port> <MACKL_HOME>`: video plays, tap -> click, drag -> moveBy (dry agent)
- `gestures.mjs <port> <MACKL_HOME>`: every gesture in trackpad and touch mode, by the exact messages sent (dry agent)
- `live.mjs [https://mackl.palashlalwani.com]`: installed agent: picture, cursor, sound. A filter drops clicks, keys and terminal;
  refuses to run while a phone is connected
- `clip.mjs <port> <MACKL_HOME>`: shared clipboard round trip against a dry agent
- `rotate.mjs <port> <MACKL_HOME>`: landscape/portrait flips; handle must never leave the viewport (rotation shake bug)
- `sound.mjs <port> <MACKL_HOME>`: fake 440 Hz audio toggle, decode, analyser, stop, and reconnect
- `resume.mjs <port> <MACKL_HOME>`: a paused stream video resumes on a tap (iOS play-button bug)
- `dark-screen.mjs`: installed agent, lid open: connecting wakes a dark screen, and a live session survives one. Locks the Mac; only moves the cursor
- `scan.mjs <port> <MACKL_HOME>`: add a Mac with the camera: a real pairing code, another QR code, camera not allowed
