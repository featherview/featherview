#!/usr/bin/env python3
"""Uploads the App Store package that scripts/store.sh built, and shows how far it is.

Usage: scripts/upload.py <Apple ID> [--check]
Asks for an app-specific password (account.apple.com) and stores it nowhere. --check only has Apple validate the
package; a plain upload does the same analysis first, but warnings don't stop it. A build number uploads only once.
"""
import getpass, glob, os, re, subprocess, sys, tempfile, time

LOGS = os.path.expanduser("~/Library/Logs/ContentDelivery/com.apple.itunes.altool/*_Upload_*.txt")


def progress(log):
    """altool's log as one line: what is being sent and how much of it, else Apple's last message."""
    sent = re.findall(r"PROGRESS - PART (\d+) .*?“(.*?)” [\d.]+% \((\d+)/(\d+)\)", log)
    steps = re.findall(r"Show Progress: (\S.*)", log)
    step = re.sub(r"“DTAppAnalyzer.*?”", "analysis", steps[-1]) if steps else "Starting…"
    if not sent or not re.search("^(Sending|Uploading to)", step):
        return step
    name = sent[-1][1]
    parts = {part: (int(done), int(size)) for part, file, done, size in sent if file == name}
    done, size = (sum(p[i] for p in parts.values()) for i in (0, 1))
    return f"{'Package' if name.endswith('.pkg') else 'Analysis'} {done / 1e6:.1f} of {size / 1e6:.1f} MB"


def main():
    args = [a for a in sys.argv[1:] if a != "--check"]
    if len(args) != 1:
        sys.exit(__doc__)
    os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
    packages = glob.glob("build/store/Featherview-*.pkg")
    if not packages:
        sys.exit("No package in build/store: run scripts/store.sh first")
    package = max(packages, key=os.path.getmtime)
    print(package)
    env = dict(os.environ, ASC_PW=getpass.getpass("App-specific password: "))
    action = "--validate-app" if "--check" in sys.argv else "--upload-package"
    start = time.time()
    with tempfile.TemporaryFile("w+") as out:
        altool = subprocess.Popen(["xcrun", "altool", action, package, "-t", "macos", "-u", args[0], "-p", "@env:ASC_PW"],
                                  env=env, stdout=out, stderr=subprocess.STDOUT)
        while altool.poll() is None:
            logs = [f for f in glob.glob(LOGS) if os.path.getmtime(f) >= start]
            text = open(max(logs, key=os.path.getmtime), errors="replace").read() if logs else ""
            print(f"\r\033[K{time.strftime('%H:%M:%S')}  {progress(text)[:100]}", end="", flush=True)
            time.sleep(1)
        out.seek(0)
        print("\n" + out.read())
    sys.exit(altool.returncode)


if __name__ == "__main__":
    main()
