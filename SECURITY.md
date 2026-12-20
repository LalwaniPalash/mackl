# Security policy

Mackl gives a paired phone full control of a Mac: screen, keyboard and mouse, a shell, files and the clipboard.
Please report anything that weakens that boundary.

## Reporting a vulnerability

Use GitHub's private vulnerability reporting on this repository ("Security" tab, "Report a vulnerability").
Please do not open a public issue. Expect a reply within 7 days.

## How Mackl is meant to be exposed

- The Mac agent listens on 127.0.0.1:47800 only. `tailscale serve` makes it reachable over HTTPS from your
  own tailnet. Never use `tailscale funnel` or port forwarding: that puts a remote-control endpoint on the internet.
- Every request and session needs the pairing token (256 bits, stored `0600` in
  `~/Library/Application Support/Mackl/token`). Anyone holding the pairing link or its QR code can control the Mac.
- Lost a phone? Click "Unpair all phones…" in the menu bar panel, or run
  `/Applications/Mackl.app/Contents/MacOS/Mackl unpair`. Every phone then has to scan the new code.
- An update installs only after you click it. The update list must carry a valid Ed25519 signature, the download must match its SHA-256, and the new app
  must be signed with the same certificate as the running one. Anything else leaves the installed app as it is.

## Supported versions

Only the latest release gets fixes.
