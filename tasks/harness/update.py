#!/usr/bin/env python3
"""In-app update tests: real downloads and swaps in temp folders, no certificate and no keychain.
usage: update.py [shots_dir]   (build Debug first; uses port $MACKL_UPDATE_PORT, default 47895)
Test apps are ad-hoc signed with an explicit requirement on an Info.plist key, so "signed by someone else" is
MacklTestSigner=b. Every refused update must print its own error and leave the old app byte-identical."""
import base64, hashlib, http.server, json, os, pathlib, plistlib, shutil, subprocess, sys, tempfile, threading, time, zipfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
BUILT = ROOT / "agent/build/Build/Products/Debug/Mackl.app"
PORT = int(os.environ.get("MACKL_UPDATE_PORT", "47895"))
BASE = f"http://127.0.0.1:{PORT}/"
OUT = pathlib.Path(tempfile.mkdtemp(prefix="mackl-update-"))
ID = "com.palashlalwani.mackl"
failed = []


def sh(*args, **kw):
    return subprocess.run([str(a) for a in args], check=True, capture_output=True, text=True, **kw).stdout


def report(ok, name, detail=""):
    print(("PASS " if ok else "FAIL ") + name + (f": {detail}" if detail else ""), flush=True)
    if not ok:
        failed.append(name)


def make_app(where, version, signer="a", bundle_id=ID, release=True, key=""):
    app = where / "Mackl.app"
    where.mkdir(parents=True, exist_ok=True)
    sh("ditto", BUILT, app)
    plist = app / "Contents/Info.plist"
    info = plistlib.loads(plist.read_bytes())
    info.update(CFBundleShortVersionString=version, CFBundleVersion=version, CFBundleIdentifier=bundle_id,
                MacklRelease=release, MacklUpdatePublicKey=key, MacklTestSigner=signer)
    plist.write_bytes(plistlib.dumps(info))
    sh("codesign", "--force", "-s", "-",
       f'-r=designated => identifier "{bundle_id}" and info[MacklTestSigner] = "{signer}"', app)
    return app


def tree_hash(app):
    h = hashlib.sha256()
    for p in sorted(app.rglob("*")):
        h.update(str(p.relative_to(app)).encode())
        h.update(os.readlink(p).encode() if p.is_symlink() else p.read_bytes() if p.is_file() else b"dir")
    return h.hexdigest()


def requirement(app):
    r = subprocess.run(["codesign", "-d", "-r-", str(app)], capture_output=True, text=True)
    return next(line for line in (r.stdout + r.stderr).splitlines() if "designated =>" in line)


class Handler(http.server.BaseHTTPRequestHandler):
    files, mode = {}, ""
    hits = []

    def log_message(self, *args): pass

    def do_GET(self):
        name = self.path.lstrip("/")
        Handler.hits.append(name)
        body = Handler.files.get(name)
        is_zip = name.endswith(".zip")
        if body is None:
            return self.send_error(404)
        if Handler.mode == "redirect" and is_zip:
            self.send_response(302)
            self.send_header("Location", f"http://localhost:{PORT}/other.bin")
            self.send_header("Content-Length", "0")
            return self.end_headers()
        self.send_response(200)
        if not (is_zip and Handler.mode == "endless"):
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            if is_zip and Handler.mode in ("cut", "stall"):
                self.wfile.write(body[: len(body) // 2])
                self.wfile.flush()
                if Handler.mode == "stall":
                    time.sleep(6)
                self.close_connection = True
                return
            self.wfile.write(body)
            if is_zip and Handler.mode == "endless":
                Handler.sent_extra = 0
                for _ in range(400):
                    self.wfile.write(b"x" * 1048576)
                    Handler.sent_extra += 1
        except (BrokenPipeError, ConnectionResetError):
            pass


def sign(data):
    f = OUT / "to-sign"
    f.write_bytes(data)
    sh("swift", ROOT / "agent/script/sign-update.swift", f, KEYFILE)
    return pathlib.Path(str(f) + ".sig").read_bytes()


def manifest(zip_bytes, **over):
    value = {"version": "0.1.1", "zip": "Mackl-0.1.1.zip", "sha256": hashlib.sha256(zip_bytes).hexdigest(),
             "size": len(zip_bytes), "minimumSystemVersion": "15.0"}
    value.update(over)
    return json.dumps(value).encode()


def serve(zip_bytes, mode="", signature=None, data=None, zip_name=None, **over):
    data = data or manifest(zip_bytes, **over)
    version = json.loads(data)["version"]
    Handler.files = {"update.json": data, "update.json.sig": signature or sign(data),
                     zip_name or f"Mackl-{version}.zip": zip_bytes, "other.bin": zip_bytes}
    Handler.mode = mode


def zip_app(app, name):
    target = OUT / name
    sh("ditto", "-c", "-k", "--norsrc", "--keepParent", app, target)
    return target


def run(app, action, home=None, **extra):
    home = home or pathlib.Path(tempfile.mkdtemp(dir=OUT))
    env = {"PATH": "/usr/bin:/bin", "HOME": os.environ["HOME"], "MACKL_HOME": str(home), "MACKL_UPDATE_RUN": action,
           "MACKL_UPDATE_BASE_URL": BASE, "MACKL_UPDATE_TIMEOUT": "2", **extra}
    r = subprocess.run([app / "Contents/MacOS/Mackl"], env=env, capture_output=True, text=True, timeout=90)
    return r, home


def result_line(r):
    """The answer is the last stdout line; the log goes to stdout or stderr before it."""
    lines = r.stdout.strip().splitlines()
    return lines[-1] if lines else ""


def leftovers(app, home):
    return [p.name for p in home.iterdir() if p.name.startswith("update-")] + \
           [p.name for p in app.parent.iterdir() if p.name != "Mackl.app"]


def refused(name, expected, app=None, fresh=True, prepare=None, after=None, **extra):
    app = app or make_app(OUT / ("old-" + name.replace(" ", "-").replace("/", "_")), "0.1.0", key=PUBLIC)
    before = tree_hash(app)
    if prepare:
        prepare(app)
    r, home = run(app, "install", **extra)
    if after:
        after(app)
    line, left = result_line(r), leftovers(app, home)
    ok = r.returncode == 1 and line == "error: " + expected and tree_hash(app) == before and not left
    report(ok, name, line if ok else f"rc={r.returncode} got={line!r} want={expected!r} same={tree_hash(app) == before} left={left} {r.stderr[-300:]}")


def snapshots(shots):
    for kind in ("release", "source"):
        app = make_app(OUT / ("shot-" + kind), "0.1.0", release=kind == "release", key=PUBLIC)
        heights, pictures = set(), {}
        for state in ("idle", "checking", "upToDate", "available", "downloading", "installing", "error"):
            target = shots / f"{kind}-{state}.png"
            out = sh(app / "Contents/MacOS/Mackl", env={
                "PATH": "/usr/bin:/bin", "HOME": os.environ["HOME"], "MACKL_HOME": tempfile.mkdtemp(dir=OUT),
                "MACKL_SETUP_SNAPSHOT": str(target), "MACKL_UPDATE_SNAPSHOT_STATE": state})
            heights.add(out.strip().splitlines()[-1])
            pictures[state] = hashlib.sha256(target.read_bytes()).hexdigest()
        report(len(heights) == 1, f"{kind} panel has one height in every state", str(heights))
        if kind == "release":  # equal heights of identical pictures would prove nothing
            report(len(set(pictures.values())) == 7, "release panel looks different in every state")
    sh(app / "Contents/MacOS/Mackl", env={"PATH": "/usr/bin:/bin", "HOME": os.environ["HOME"],
       "MACKL_HOME": tempfile.mkdtemp(dir=OUT), "MACKL_ICON_SNAPSHOT_DIR": str(shots / "icons")})
    icons = {p.name: p.read_bytes() for p in (shots / "icons").glob("*.png")}
    report(len(set(icons.values())) == 3, "menu bar icon: idle, badged and paused differ")


def main():
    good_app = make_app(OUT / "new", "0.1.1", key=PUBLIC)
    good = zip_app(good_app, "good.zip").read_bytes()
    report(all(n.startswith("Mackl.app/") for n in zipfile.ZipFile(OUT / "good.zip").namelist()), "zip holds only Mackl.app/")

    old = make_app(OUT / "green", "0.1.0", key=PUBLIC)
    before_req = requirement(old)
    serve(good)
    report(result_line(run(old, "check")[0]) == "update 0.1.1", "check finds 0.1.1")
    r, home = run(old, "install")
    version = plistlib.loads((old / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]
    report(r.returncode == 0 and result_line(r) == "installed 0.1.1" and version == "0.1.1" and tree_hash(old) == tree_hash(good_app),
           "install swaps the app", result_line(r) + r.stderr[-300:])
    report(requirement(old) == before_req, "signing requirement unchanged", before_req)
    report(leftovers(old, home) == [], "no leftovers after install", str(leftovers(old, home)))
    report(result_line(run(old, "check")[0]) == "update none", "same version: check says none")
    refused("same version: install refuses", "update is not newer than 0.1.1", app=old)
    serve(good, version="0.1.0", zip="Mackl-0.1.0.zip")
    report(result_line(run(old, "check")[0]) == "update none", "older version: check says none")
    refused("older version: install refuses", "update is not newer than 0.1.1", app=old)

    serve(good, signature=base64.b64encode(b"x" * 64))
    refused("wrong signature", "The update signature is invalid")
    data = manifest(good)
    serve(good, data=data.replace(b"15.0", b"14.0"), signature=sign(data))
    refused("tampered update.json", "The update signature is invalid")
    flipped = bytearray(good)
    flipped[len(good) // 2] ^= 1
    serve(good)
    Handler.files["Mackl-0.1.1.zip"] = bytes(flipped)
    refused("tampered zip", "download checksum does not match")
    serve(good, mode="endless")
    refused("more bytes than size", "update response is too large")
    report(Handler.sent_extra < 100, "oversized download is cut early", f"{Handler.sent_extra} of 400 MB sent")

    for name, kw, error in (
        ("other signer", {"signer": "b"}, "the update was signed by a different certificate"),
        ("wrong bundle id", {"bundle_id": "com.example.other"}, "the downloaded app is not Mackl 0.1.1"),
        ("app version differs", {"version": "0.1.2"}, "the downloaded app is not Mackl 0.1.1")):
        slug = name.replace(" ", "-")
        app = make_app(OUT / ("bad-" + slug), kw.pop("version", "0.1.1"), key=PUBLIC, **kw)
        serve(zip_app(app, slug + ".zip").read_bytes())
        refused(name, error)
    edited = make_app(OUT / "bad-edited", "0.1.1", key=PUBLIC)
    (edited / "Contents/Resources/extra.txt").write_text("added after signing")
    serve(zip_app(edited, "edited.zip").read_bytes())
    refused("file added after signing", "the update was signed by a different certificate")

    def crafted(name, build):
        target = OUT / name
        shutil.copy(OUT / "good.zip", target)
        with zipfile.ZipFile(target, "a") as z:
            build(z)
        return target.read_bytes()
    serve(crafted("dotdot.zip", lambda z: z.writestr("Mackl.app/../../escaped.txt", "x")))
    refused("../ entry in the zip", "archive contains an unsafe path")
    serve(crafted("hidden.zip", lambda z: z.writestr(".hidden", "x")))
    refused("hidden extra top-level file", "archive contains an unsafe path")
    link = OUT / "link.zip"
    with zipfile.ZipFile(link, "w") as z:
        entry = zipfile.ZipInfo("Mackl.app")
        entry.create_system, entry.external_attr = 3, 0o120755 << 16
        z.writestr(entry, str(good_app))
    serve(link.read_bytes())
    refused("Mackl.app is a symlink", "archive contains an unsafe path")
    serve(b"not a zip at all")
    refused("zip is not a zip", "invalid zip")

    serve(good, zip_name="elsewhere.zip")
    refused("server 404", "update server returned an unexpected status")
    serve(good, mode="cut")
    refused("connection cut halfway", "The network connection was lost.")
    serve(good, mode="stall")
    refused("stalled server", "The request timed out.")
    serve(good, mode="redirect")
    Handler.hits.clear()
    refused("redirect to plain http", "redirects must use HTTPS")
    report("other.bin" not in Handler.hits, "redirect target never requested")
    serve(good, minimumSystemVersion="99.0")
    refused("needs a newer macOS", "macOS 99.0 is required")

    serve(good)
    refused("folder not writable", "Download the new version from GitHub",
            prepare=lambda a: a.parent.chmod(0o555), after=lambda a: a.parent.chmod(0o755))
    refused("built from source", "Updates are unavailable", app=make_app(OUT / "source", "0.1.0", release=False, key=PUBLIC))
    for label, key in (("empty", ""), ("malformed", "abc")):
        refused(label + " public key", "Updates are unavailable", app=make_app(OUT / ("key-" + label), "0.1.0", key=key))
    other = make_app(OUT / "seam", "0.1.0", key=PUBLIC)
    runner = make_app(OUT / "runner", "0.1.0", key=PUBLIC)
    run(runner, "install", MACKL_UPDATE_APP=str(other))
    report(tree_hash(other) == tree_hash(good_app) and tree_hash(runner) != tree_hash(good_app), "MACKL_UPDATE_APP picks the app to replace")


if __name__ == "__main__":
    KEYFILE = OUT / "private.key"
    KEYFILE.write_bytes(base64.b64encode(os.urandom(32)))
    PUBLIC = sh("swift", ROOT / "agent/script/update-public-key.swift", KEYFILE).strip()
    shots = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else OUT / "shots"
    shots.mkdir(parents=True, exist_ok=True)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    server.daemon_threads = True
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        snapshots(shots)
        main()
    finally:
        server.shutdown()
        shutil.rmtree(OUT, ignore_errors=True)
    print("RESULT: " + (f"{len(failed)} failed: {failed}" if failed else "all passed"))
    sys.exit(bool(failed))
