# Mackl wire protocol (agent <-> phone). Both builders follow this file exactly.

## Network
- Agent listens on `127.0.0.1:47800` only (never 0.0.0.0).
- `tailscale serve --bg 47800` exposes it as `https://<mac>.<tailnet>.ts.net` inside the tailnet.
- HTTP `GET /` and static files: the agent serves `web/dist` (path passed by `MACKL_WEB_DIR` env, default `<app>/Contents/Resources/web`).
- HTTP `GET /healthz` -> `200 {"ok":true,"version":"<x>"}` (no auth; no secrets).
- WebSocket `GET /ws` -> signalling. Max 1 active session; a new authed session replaces the old one.

## Auth
- Token: 32 random bytes, hex, created on first launch at `~/Library/Application Support/Mackl/token` (mode 0600).
- Pairing link: `https://<host>/#t=<token>`. Phone stores the token in `localStorage["mackl.token"]` and strips the fragment.
- First WS message from the phone MUST be `hello`. Wrong/missing token -> agent sends `{"type":"error","code":"auth"}` and closes. 5 failed attempts in 60 s -> refuse all for 60 s.
- Compare tokens in constant time.

## Signalling (JSON text frames over /ws)
phone -> agent
- `{"type":"hello","token":"<hex>","client":{"w":390,"h":844,"dpr":3,"ua":"..."}}`
- `{"type":"answer","sdp":"..."}`
- `{"type":"ice","candidate":"...","sdpMid":"0","sdpMLineIndex":0}`
- `{"type":"ping","t":<ms>}`

agent -> phone
- `{"type":"welcome","mac":{"name":"My MacBook Pro"},"screen":{"w":1440,"h":900,"scale":2},"version":"<x>"}`
- `{"type":"offer","sdp":"..."}` (agent creates the offer; it owns the tracks and the data channel)
- `{"type":"ice",...}` same shape as above
- `{"type":"pong","t":<ms echoed>}`
- `{"type":"error","code":"auth|busy|capture|permission","message":"..."}` `permission` carries `"missing":["screen","accessibility"]`

ICE: no STUN/TURN servers. Host candidates over the tailnet are enough.

## Media
- Video track id `screen`: H.264 preferred (phones decode it in hardware), VP8 fallback. Main display, cursor shown.
- Quality presets (set by `quality` message, default `auto`):
  - `sharp`: 1920x1200, 30 fps, up to 10 Mbps
  - `auto`: 1440x900, 30 fps, up to 6 Mbps
  - `smooth`: 1280x800, 60 fps, up to 6 Mbps
  - `saver`: 1024x640, 20 fps, up to 1.5 Mbps
- Sound: not a WebRTC track (the macOS WebRTC build can only record a microphone). See "Sound" below.

## Input (WebRTC data channel label `input`, ordered, created by the agent)
JSON text messages. Coordinates `x,y` are normalised 0..1 of the captured display. Mouse buttons: 0 left, 1 right, 2 middle.
- `{"t":"move","x":0.5,"y":0.5}` absolute (direct-touch mode)
- `{"t":"moveBy","dx":3.2,"dy":-1.0}` relative in Mac points (trackpad mode); agent clamps to the display
- `{"t":"down","b":0}` / `{"t":"up","b":0}` at the current cursor position (drag = down, moves, up)
- `{"t":"click","b":0,"n":1}` n = click count (2 = double click)
- `{"t":"scroll","dx":0,"dy":-12}` pixels, phone sign convention: positive dy = content moves up (agent converts to natural scrolling)
- `{"t":"key","code":"KeyA","down":true,"mods":["meta","shift"]}` `code` = DOM `KeyboardEvent.code`; mods in `meta|ctrl|alt|shift`
- `{"t":"text","s":"hello"}` types a Unicode string
- `{"t":"zoom","scale":1.1}` reserved, ignore for now

## Control (same `input` channel)
phone -> agent
- `{"t":"quality","preset":"auto|sharp|smooth|saver"}`
- `{"t":"power","a":"lock"}` lock screen
- `{"t":"power","a":"displaySleep"}`
- `{"t":"power","a":"keepAwake","on":true}` (agent holds a no-idle-sleep assertion while true; released on disconnect unless `"sticky":true`)

agent -> phone
- `{"t":"status","battery":82,"charging":true,"keepAwake":false,"cursor":{"x":0.41,"y":0.62},"fps":30,"preset":"auto"}` every 2 s and on change

## Clipboard (same `input` channel, both directions)
- `{"t":"clip","s":"text"}` plain text, max 60 KiB UTF-8 (agent rejects larger).
- phone -> agent: sets the Mac clipboard. The agent does not echo it back.
- agent -> phone: the Mac clipboard changed (checked every 2 s; the current clipboard is sent once per new connection). Items marked `org.nspasteboard.ConcealedType` or `TransientType` (password managers) are never sent.
- `MACKL_DRY_INPUT=1` uses a private pasteboard `com.palashlalwani.mackl.test` instead of the real one.

## Terminal (WebRTC data channel label `term`, ordered, created by the agent next to `input`)
phone -> agent, JSON text frames
- `{"t":"open","cols":80,"rows":24}` start the PTY (or re-attach after a reconnect). Sent once per session, when the phone first shows the terminal.
- `{"t":"in","s":"ls\r"}` keystrokes as a UTF-8 string, written to the PTY as is. Max 64 KiB.
- `{"t":"size","cols":100,"rows":30}` resize (TIOCSWINSZ). cols and rows are clamped to 2..500.

agent -> phone
- Binary frames: raw PTY output bytes. A frame may split a UTF-8 character; the phone feeds bytes straight to xterm.js.
- `{"t":"opened","tmux":true}` JSON text after `open`; `tmux` says whether the shell runs inside the `mackl` tmux session.
- `{"t":"exit","code":0}` JSON text when the shell process ends. The phone shows "Session ended, tap to restart"; a new `open` starts a fresh PTY.

Lifecycle: the PTY belongs to the WebRTC session. When the session ends the agent closes the PTY (child gets SIGHUP). With tmux the `mackl` tmux session keeps running and the next `open` re-attaches to it.

## Sound (WebRTC data channel label `audio`, created by the agent next to `input`; ordered: false, maxRetransmits: 0)
Mac system sound (ScreenCaptureKit, `excludesCurrentProcessAudio`), Opus 48 kHz stereo, 20 ms packets, ~96 kbps.
- phone -> agent on `input`: `{"t":"audio","on":true|false}`. The agent encodes and sends only while on; off on disconnect.
- agent -> phone on `audio`: binary frames, `uint32 seq` big-endian (starts at 0 per `on`, +1 per packet) then one raw Opus packet.
- Phone decodes with WebCodecs `AudioDecoder` (iOS 26+; check `AudioDecoder.isConfigSupported`), plays through Web Audio with a ~80 ms jitter buffer; a lost packet is a gap, never a wait.
- `MACKL_FAKE_CAPTURE=1`: the agent sends a 440 Hz sine instead of captured sound.

## Push
- agent -> phone on `input` right after the channel opens: `{"t":"vapid","key":"<base64url uncompressed P256>"}`.
- phone -> agent: `{"t":"push","sub":{"endpoint":"...","keys":{"p256dh":"...","auth":"..."}}}`.

## Quick actions
The controls sheet sends these existing `key` messages on the `input` channel, each as a down followed by an up:
- Spotlight: `{"t":"key","code":"Space","down":true|false,"mods":["meta"]}`
- Mission Control: `{"t":"key","code":"ArrowUp","down":true|false,"mods":["ctrl"]}`
- Last app: `{"t":"key","code":"Tab","down":true|false,"mods":["meta"]}`
- Show desktop: `{"t":"key","code":"F11","down":true|false,"mods":[]}`

## Window

On the `input` channel, `{"t":"windows"}` requests a `{"t":"windows","list":[...]}` response. The list contains on-screen, titled or named, layer-0 windows at least 200x150 points, excluding Mackl, with at most 40 entries in front-most order.

`{"t":"source","window":123}` selects a window; `{"t":"source","window":null}` selects the whole display. Status adds `source:{"window":123,"app":"Safari","title":"..."}` or `source:null`. Every 2 s the agent re-reads the window: moved -> taps follow it, resized -> capture restarts, closed/minimised/unavailable -> whole display and `source:null`. While a window is selected, normalized `move` coordinates are relative to its frame; `moveBy` remains display-relative.

## Files
- Authenticated HTTP routes use `Authorization: Bearer <token>`.
- `POST /api/upload?name=<file name>` accepts raw bytes, saves to Downloads, and returns `{"saved":"<name>"}`.
- `GET /api/files` returns the top-level Downloads/Desktop file listing.
- `GET /api/file?dir=downloads|desktop&name=<name>` streams one listed file as an attachment.

## Hosted app and many Macs
- The phone stores `{name,url,token,id,nickname}` entries in `localStorage["mackl.macs"]`; the serving Mac is seeded from the pairing URL fragment.
- Welcome and `/healthz` include stable `mac.id`/`id`, integer `protocol: 2`, and welcome may include `alerts: "rejected"`.
- `/healthz` and `/api/*` except `/api/notify` allow only origins in `MACKL_APP_ORIGINS` (default `https://mackl.palashlalwani.com`), return `Vary: Origin`, and answer OPTIONS with GET, POST and Authorization, Content-Type. They never use `*`.
- The app loaded from one Mac may open `ws(s)://<another-mac>/ws` using that Mac's token. Push subscriptions carry `{sub,vapid:{pub,priv}}`; each subscription is signed with its own key. Payloads are `{title,body,mac:{id,name},ts}` and a 404/410 marks alerts rejected.

## Virtual display
- The agent streams the main display if active, else the first active one. Lid closed with no screen, macOS supplies its own headless display (vendor `unkn`, model `virt`); welcome and status then carry `headless: true`. The agent never creates displays (app-made virtual displays are not drawn with the lid closed). When the display set changes, capture restarts on the new pick. Input maps against the captured display's bounds, origin included.

## Public pairing configuration

The agent's `pair` command prints a QR whose payload is the hosted app origin
with an encoded `#add=<pairing link>` fragment. The web app keeps that fragment
in the URL and idempotently stores the decoded Mac pairing.

## Remote access pause

The menu bar and `Mackl on` / `Mackl off` commands persist the Mac's paused state. While paused, authenticated WebSocket hellos receive `{"type":"error","code":"paused","message":"Mackl is off on this Mac"}` and the connection closes; authentication is checked first. File routes return HTTP 403 with the same `code` and `message`, while push notifications remain available. The status file contains `"paused": true|false` and uses state `"off"` while paused.
