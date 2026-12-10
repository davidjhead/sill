#!/usr/bin/env python3
"""TEST ONLY: Sill Viewer's harness against David's own virtual machine (David, 2026-12-10: "Yes, build it").

    Scripts/vm-rig.py check                    the VM found, SSH and its screen capture working, Sill's log readable
    Scripts/vm-rig.py run [OUT] [--cases ...]  the matrix; a report in OUT (.build/vm-rig/<time>) and on stdout
    Scripts/vm-rig.py watch [OUT] [--every S] [--minutes M]   watch only, while David drives the real Viewer: every
                                               S seconds (5) each VM display pictured and Sill.log's new lines kept, for
                                               M minutes (15) or until stopped; OUT/index.md lists them in order

The one exception to the harness's loopback rule (CLAUDE.md, "Build and run"; AgentHarness `vmAllowed`): the debug
Viewer dials the Sill of the virtual machine "David's Virtual Machine" on this Mac, found by Bonjour here and named to the
harness twice (`-SillAgentVM` and `SILL_AGENT_VM`). It drives nothing else: no other Mac, no saved Mac, no host of this
Mac's. The VM is reached over SSH with ~/.ssh/sill-vm, as SILL_VM_USER (default david), to read its Sill.log and to take
pictures of its screen (`screencapture`, which needs Screen Recording for sshd-keygen-wrapper in the VM).

A case: the VM's Virtual Display setting, and the most frames a second an app window asks (`appfps`). In each, the app
(Google Chrome) is opened from the launcher, its window resized large, closed and opened again; after each step the
picture is measured (`picture`: decoder green, flatness) and the VM's screen captured. The report gives each step's
picture, the VM's screenshots, and the Sill.log lines about its displays. Is the VM's screen broken? Look at the
screenshots: no check here reads them.

Leaves the VM's Virtual Display as it found it. Needs `swift build` (debug). The real Sill Viewer may stay open; the
harness is a second device, with its own defaults domain (`SillClient`, wiped).
"""
import json, os, re, subprocess, sys, time

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
sys.path.insert(0, os.path.join(ROOT, "Scripts"))
import importlib.util
spec = importlib.util.spec_from_file_location("viewer_agent", os.path.join(ROOT, "Scripts/viewer_agent.py"))
agent = importlib.util.module_from_spec(spec); spec.loader.exec_module(agent)

VM_NAME = "David’s Virtual Machine"
KEY = os.path.expanduser("~/.ssh/sill-vm")
USER = os.environ.get("SILL_VM_USER", "david")
APP = os.environ.get("SILL_VM_APP", "Google Chrome")
VM_LOG = "~/Library/Logs/Sill/Sill.log"
PAIRING = os.path.join(ROOT, ".build/vm-rig/pairing.plist")   # the harness's saved VM, after one pairing (its code typed)
CASES = {   # name: (virtual display, app window fps)
    "vd-off-60": (False, 60), "vd-on-60": (True, 60), "vd-on-120": (True, 120), "vd-off-120": (False, 120),
}


def resolve():
    """The VM's Sill, host and port, from Bonjour on this Mac."""
    p = subprocess.Popen(["dns-sd", "-L", VM_NAME, "_sill._tcp", "local."], stdout=subprocess.PIPE, text=True)
    end = time.time() + 6
    found = None
    while time.time() < end and found is None:
        line = p.stdout.readline()
        m = re.search(r"can be reached at (\S+?)\.?:(\d+)", line)
        if m: found = (m.group(1).rstrip("."), m.group(2))
    p.kill()
    if not found: raise SystemExit(f"no Sill found as “{VM_NAME}”: is the VM running Sill?")
    return found


def ssh(host, command, timeout=30):
    r = subprocess.run(["ssh", "-i", KEY, "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "-o", "StrictHostKeyChecking=accept-new",
                        f"{USER}@{host}", command], capture_output=True, text=True, timeout=timeout)
    return r.returncode, r.stdout, r.stderr


def screenshot(host, path):
    """Every display of the VM, one PNG each (`screencapture` takes one file a display): the main one as `path`, Sill's stage
    display (where a streamed window is, Virtual Display on) as `path` with -2 before .png. Returns the paths, joined."""
    code, listed, err = ssh(host, "rm -f /tmp/sill-rig-*.png; screencapture -x -t png /tmp/sill-rig-1.png /tmp/sill-rig-2.png /tmp/sill-rig-3.png; ls /tmp/sill-rig-*.png")
    if code != 0: return f"screencapture failed: {err.strip()[:200]}"
    got = []
    for i, remote in enumerate(sorted(listed.split()), start=1):
        local = path if i == 1 else path.replace(".png", f"-{i}.png")
        r = subprocess.run(["scp", "-i", KEY, "-o", "BatchMode=yes", f"{USER}@{host}:{remote}", local], capture_output=True, text=True)
        if r.returncode != 0: return f"scp failed: {r.stderr.strip()[:200]}"
        subprocess.run(["sips", "-Z", "1400", local], capture_output=True)   # small enough to read
        got.append(local)
    return " ".join(got)


def log_lines(host):
    code, out, _ = ssh(host, f"wc -l < {VM_LOG}")
    return int(out.strip()) if code == 0 and out.strip().isdigit() else 0


def log_since(host, start):
    pattern = "Virtual display|virtual display|fallback|Encoder|encoder|Streaming |insists|Restored|Removed|Locked|Settings:|not at"
    _, out, _ = ssh(host, f"tail -n +{start + 1} {VM_LOG} | grep -E '{pattern}' | cut -c1-220")
    return out.strip().splitlines()


def check():
    host, port = resolve()
    print(f"Sill on the VM: {host}:{port}")
    code, out, err = ssh(host, "sw_vers -productVersion; whoami")
    if code != 0:
        raise SystemExit(f"SSH to {USER}@{host} failed: {err.strip()}\n  In the VM: System Settings › General › Sharing › Remote Login on, and\n"
                         f"  {open(KEY + '.pub').read().strip()}\n  in ~/.ssh/authorized_keys (or SILL_VM_USER=<name> if not {USER}).")
    print(f"SSH: macOS {out.split()[0]} as {out.split()[1]}")
    n = log_lines(host)
    print(f"Sill.log: {n} lines" if n else f"Sill.log: not found at {VM_LOG}")
    os.makedirs(os.path.join(ROOT, ".build/vm-rig"), exist_ok=True)
    shot = screenshot(host, os.path.join(ROOT, ".build/vm-rig/check.png"))
    print(f"Screen capture: {shot}")
    return host, port


def send(out, line, timeout=60):
    r = agent.send(out, line, timeout)
    return r


def stream_window(state):
    ws = state.get("streamWindows") or []
    return next((w for w in ws if not w.get("desktop")), None)


def run(out, names):
    host, port = check()
    os.makedirs(out, exist_ok=True)
    if not os.path.exists(agent.VIEWER): raise SystemExit("missing the debug Viewer: swift build first")
    # This Mac's display awake while the rig runs: a layer on a sleeping display shows no frame, and `picture` reads the
    # frame shown (run 4, 2026-12-10: "frame": false throughout, the display asleep). Held awake until we exit, never woken:
    # a sleeping display at the start means no pictures, and the report says so.
    subprocess.Popen(["caffeinate", "-d", "-w", str(os.getpid())])
    report = [f"# VM rig, {time.strftime('%Y-%m-%d %H:%M')}", f"Sill on {host}:{port}, app {APP}", ""]
    session = os.path.join(out, "session")
    os.makedirs(session, exist_ok=True)
    agent_dir = os.path.join(session, "agent")
    env = dict(os.environ); env["SILL_AGENT_VM"] = host
    # The harness's pairing with the VM, kept between runs (viewer_agent.py wipes the domain for every flow run): the
    # saved Mac and its pin go back in first; the key is the rig's own (DeviceIdentity.vmRigTag), in the Keychain.
    subprocess.run(["defaults", "delete", "SillClient"], capture_output=True)
    if os.path.exists(PAIRING): subprocess.run(["defaults", "import", "SillClient", PAIRING], capture_output=True)
    viewer = subprocess.Popen([agent.VIEWER, "-SillConnect", f"{host}:{port}", "-SillAgent", agent_dir, "-SillAgentVM", host,
                               "-SillHomeDoor", "paired"],
                              stdout=open(os.path.join(session, "viewer.log"), "w"), stderr=subprocess.STDOUT, env=env, start_new_session=True)
    with open(os.path.join(session, "session.json"), "w") as f:
        json.dump({"host": viewer.pid, "viewer": viewer.pid, "port": port, "agent": agent_dir, "lock": "/dev/null"}, f)
    try:
        for _ in range(150):
            if os.path.exists(os.path.join(agent_dir, "ready")): break
            if viewer.poll() is not None: raise SystemExit(f"the Viewer quit ({session}/viewer.log)")
            time.sleep(0.1)
        r = send(session, "wait apps 40")
        if not r.get("ok", True) or not r.get("counts", {}).get("apps"):
            raise SystemExit(f"no apps from the VM (not paired? the harness's screen: send {session} snap … launcher): {json.dumps(r)[:300]}")
        found_vd = (r.get("stream") or {}).get("virtualDisplay")
        for name in names:
            vd, fps = CASES[name]
            report += [f"## {name}: Virtual Display {'on' if vd else 'off'}, app windows at most {fps} fps", ""]
            print(f"== {name}", flush=True)
            start = log_lines(host)
            send(session, f"hostsetting virtualdisplay {'on' if vd else 'off'}")
            send(session, f"appfps {fps}")
            time.sleep(2)
            # Opened from its window's tile, found by a search (an app's own tile below the fold has no frame to click,
            # and a running app's tile does not stream it): the first open window the search leaves, at its top left.
            steps = [("open", "OPEN"), ("large", "view size 1800 1300"), ("close", "close"), ("reopen", "OPEN"),
                     ("soak 20s", "SOAK"), ("soak 40s", "SOAK"), ("soak 60s", "SOAK"), ("close again", "close")]
            for i, (label, command) in enumerate(steps):
                if command == "OPEN":
                    if send(session, "state").get("query") != APP:   # the search keeps its text after a close
                        send(session, "click 770 34 launcher"); send(session, f"type {APP}")
                    time.sleep(1)
                    r = send(session, "click 338 165 launcher")
                    send(session, "wait stream 20")
                elif command == "SOAK":
                    r = {"ok": True}; time.sleep(14)
                else:
                    r = send(session, command)
                time.sleep(6)
                w = stream_window(send(session, "state"))
                pic = send(session, "picture") if w else {"window": False}
                shot = screenshot(host, os.path.join(out, f"{name}-{i}-{label.replace(' ', '-')}.png"))
                line = (f"- {label}: window {w.get('points') if w else 'none'}, picture "
                        + (f"{pic.get('width')}×{pic.get('height')} green {pic.get('green')} spread {pic.get('lumaSpread')}"
                           + (" **BROKEN (green)**" if pic.get("broken") else "") + (" (flat)" if pic.get("flat") else "")
                           if pic.get("frame") else "none")
                        + f"; VM screen: {shot}" + ("" if r.get("ok", True) else f"; command failed: {r.get('error')}"))
                print(line, flush=True); report.append(line)
            report += ["", "VM log:", "```"] + log_since(host, start)[-40:] + ["```", ""]
        if found_vd is not None: send(session, f"hostsetting virtualdisplay {'on' if found_vd else 'off'}")
    finally:
        try: send(session, "quit", 5)
        except Exception: pass
        time.sleep(1)
        if viewer.poll() is None: viewer.terminate()
        subprocess.run(["defaults", "export", "SillClient", PAIRING], capture_output=True)
        subprocess.run(["defaults", "delete", "SillClient"], capture_output=True)
    with open(os.path.join(out, "report.md"), "w") as f: f.write("\n".join(report) + "\n")
    print(f"report: {out}/report.md")


def watch(out, every, minutes):
    """Pictures and log lines only: no harness, nothing sent to the VM's Sill, nothing changed on either Mac. For the
    break David sees in the real Viewer and the rig's harness never made (runs 3 to 6, 2026-12-10)."""
    host, port = check()
    os.makedirs(out, exist_ok=True)
    index = open(os.path.join(out, "index.md"), "a")
    index.write(f"# VM watch from {time.strftime('%Y-%m-%d %H:%M:%S')}, every {every} s\n\n"); index.flush()
    seen = log_lines(host)
    end = time.time() + minutes * 60
    n = 0
    while time.time() < end:
        t0 = time.time(); n += 1
        stamp = time.strftime("%H%M%S")
        shot = screenshot(host, os.path.join(out, f"{n:04d}-{stamp}.png"))
        now = log_lines(host)
        lines = log_since(host, seen) if now > seen else []
        seen = max(seen, now)
        index.write(f"## {n:04d} at {time.strftime('%H:%M:%S')}\n{shot}\n" + "".join(f"    {l}\n" for l in lines) + "\n"); index.flush()
        print(f"{n:04d} {time.strftime('%H:%M:%S')}: {len(shot.split())} display(s), {len(lines)} log line(s)", flush=True)
        time.sleep(max(0, every - (time.time() - t0)))
    print(f"watched: {out}/index.md", flush=True)


if __name__ == "__main__":
    a = sys.argv[1:]
    if not a or a[0] not in ("check", "run", "watch"): raise SystemExit(__doc__)
    if a[0] == "check": check()
    elif a[0] == "watch":
        def opt(name, default):
            return float(a[a.index(name) + 1]) if name in a else default
        rest = [x for i, x in enumerate(a[1:], 1) if not x.startswith("--") and not (i > 1 and a[i - 1].startswith("--"))]
        watch(rest[0] if rest else os.path.join(ROOT, ".build/vm-rig", "watch-" + time.strftime("%Y%m%d-%H%M%S")),
              opt("--every", 5), opt("--minutes", 15))
    else:
        names = list(CASES)
        if "--cases" in a: names = a[a.index("--cases") + 1:]; a = a[:a.index("--cases")]
        bad = [n for n in names if n not in CASES]
        if bad: raise SystemExit(f"unknown cases {bad}; known: {list(CASES)}")
        run(a[1] if len(a) > 1 else os.path.join(ROOT, ".build/vm-rig", time.strftime("%Y%m%d-%H%M%S")), names)
