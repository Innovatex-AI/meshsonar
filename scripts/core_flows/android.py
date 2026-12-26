#!/usr/bin/env python3
"""The core flows on an Android emulator, from the outside: the installed app is read with uiautomator and tapped with adb.
Run by scripts/core_flows.sh. Prints "FLOW <kind> <name> PASS" or "... FAIL <why>" and keeps the same lines in result.txt."""
import atexit, os, re, subprocess, sys, time
import xml.etree.ElementTree as ET

ADB = [os.path.expanduser("~/Library/Android/sdk/platform-tools/adb"), "-s", os.environ["SERIAL"]]
OUT, APP = os.environ["OUT"], "com.meshsonar.app"
RADIO = f"{os.environ['RADIO_HOST']}:{os.environ['PORT']}"
_, _, NEW, OLD = sys.argv


class Miss(Exception):
    pass


def adb(*a, raw=False):
    r = subprocess.run(ADB + list(a), capture_output=True, timeout=300)
    return r.stdout if raw else r.stdout.decode(errors="replace")


def nodes():
    """What is on the screen. A system question other than location (nearby devices, notifications) is answered with Allow
    whenever it comes up: it covers the app, and a slow emulator shows it seconds late."""
    for _ in range(3):
        all_ = read_screen()
        allow = [n for n in all_ if (n[3] or "").endswith("permission_allow_button")]
        if not allow:
            break
        press(allow[0][1])
    return all_


def read_screen():
    for _ in range(4):
        adb("shell", "uiautomator", "dump", "/sdcard/u.xml")
        x = adb("exec-out", "cat", "/sdcard/u.xml")
        try:
            out = []
            for n in ET.fromstring(x[x.index("<"):]).iter("node"):
                words = " ".join(filter(None, (n.get("text"), n.get("content-desc"), n.get("hint"))))
                b = [int(v) for v in re.findall(r"-?\d+", n.get("bounds"))]
                out.append((words, b, n.get("class"), n.get("resource-id")))
            return out
        except (ValueError, ET.ParseError):
            time.sleep(1)
    return []


def find(words):
    return [n for n in nodes() if words.lower() in n[0].lower()]


def seen(words, seconds=0):
    end = time.time() + seconds
    while True:
        if find(words):
            return True
        if time.time() > end:
            return False
        time.sleep(0.5)


def gone(words, seconds):
    end = time.time() + seconds
    while find(words):
        if time.time() > end:
            return False
        time.sleep(0.5)
    return True


def press(b, wait=1.0):
    adb("shell", "input", "tap", str((b[0] + b[2]) // 2), str((b[1] + b[3]) // 2))
    time.sleep(wait)


def tap(words, seconds=15):
    if not seen(words, seconds):
        raise Miss(f'"{words}" is not on the screen')
    small = [n for n in find(words) if n[1][3] - n[1][1] < 700]
    if not small:
        raise Miss(f'"{words}" cannot be tapped')
    press(small[-1][1])


def close_questions():
    """Questions the app asks once: how the antenna is set up (closed with Back, as people do), and alerts."""
    if seen("Get an alert when a message arrives?"):
        tap("Not now")
    for _ in range(3):
        if not seen("antenna set up?"):
            return
        back()


def tab(name):
    end = time.time() + 20
    while time.time() < end:  # a question can come up a few seconds after the app opened, over the tabs
        close_questions()
        all_ = nodes()
        h = max((n[1][3] for n in all_), default=0)
        for n in reversed([n for n in all_ if f"{name}\nTab ".lower() in n[0].lower()]):  # unread messages are counted in front
            if n[1][1] > h * 0.85:
                return press(n[1], 2)
        time.sleep(0.5)
    raise Miss(f"no {name} tab")


def shot(name):
    open(f"{OUT}/{name}.png", "wb").write(adb("exec-out", "screencap", "-p", raw=True))


def location_question(seconds):
    end = time.time() + seconds
    while time.time() < end:
        for n in nodes():
            if n[3] and n[3].endswith("permission_allow_foreground_only_button"):
                return n[1]
        time.sleep(0.5)
    return None


def text(words):
    """Types and reads it back: a slow emulator can double or drop a key."""
    for _ in range(4):
        adb("shell", "input", "text", words.replace(" ", "%s"))
        time.sleep(2)
        typed = [n[0] for n in nodes() if n[2] == "android.widget.EditText"]
        if any(re.search(rf"(^|\s){re.escape(words)}(\s|$)", t) for t in typed):
            return
        adb("shell", "input", "keyevent", "KEYCODE_MOVE_END", *["KEYCODE_DEL"] * (len(words) + 10))
        time.sleep(1)
    raise Miss(f'typed "{words}", the field holds {typed}')


def field():
    f = [n for n in nodes() if n[2] == "android.widget.EditText"]
    if not f:
        raise Miss("no text field")
    press(f[-1][1])


def past_intro():
    if seen("Skip", 40):
        tap("Skip")
    for c in ("Keep sharing", "Got it", "Not now"):
        if seen(c, 2):
            tap(c)


def the_map():
    tab("Map")
    if not seen("OpenStreetMap", 40):
        raise Miss("no map")
    time.sleep(12)


def location_works():
    if not gone("Location is off", 20):
        raise Miss("still says Location is off after it was allowed")
    if not gone("GPS off", 5):
        raise Miss("still says GPS off")


def location():
    tab("Map")
    tap("Allow location")
    b = location_question(12)
    if not b:
        raise Miss("the phone did not ask")
    shot("location-question")
    press(b)
    location_works()


def kept():
    if location_question(2):
        raise Miss("asked again although it was allowed")
    location_works()


def connect():
    tab("Map")
    if not (seen("Not connected") or seen("Connect radio") or seen("No radio")):
        return
    tap("Connect radio")
    b = location_question(1)
    if b:
        press(b)
    if not seen("Connect over Wi-Fi", 8):
        adb("shell", "input", "swipe", "500", "1600", "500", "500", "300")
    tap("Connect over Wi-Fi")
    field()
    text(RADIO)
    adb("shell", "input", "keyevent", "66")
    if not (gone("Connect over Wi-Fi", 40) or seen("Disconnect", 5)):
        raise Miss("did not connect")
    # A new install is asked for a name and an antenna now. "Not now": a test run must not make an account on the server.
    if seen("Name on the map", 8):
        tap("Not now")
    seen("antenna set up?", 3)
    close_questions()


def open_chat(name):
    tab("Chats")
    tap(name, 20)
    time.sleep(2)


def back():
    adb("shell", "input", "keyevent", "4")
    time.sleep(1)


def leave_chat():
    """Back to the tabs: the first Back may only close the keyboard."""
    for _ in range(4):
        back()
        if seen("Chats\nTab ", 2):
            return
    raise Miss("cannot leave the chat")


def messages(kind, live):
    open_chat("Core Friend")
    if not seen("Waiting direct message", 20):
        raise Miss("the radio's waiting direct message is not in the chat")
    if live and not seen("Live direct message", 40):
        raise Miss("a direct message that arrived while connected is not in the chat")
    shot(f"{kind}-messages-direct")
    leave_chat()
    open_chat("Public")
    if not seen("Waiting on the channel", 20):
        raise Miss("the radio's waiting channel message is not in the chat")
    field()
    text(f"From the phone {kind}")
    tap("Send")
    adb("shell", "input", "keyevent", "111")
    seen("Get an alert when a message arrives?", 4)
    close_questions()
    if not seen(f"From the phone {kind}", 10):
        raise Miss("the sent message is not in the chat")
    shot(f"{kind}-messages-channel")
    leave_chat()


def stop_button():
    """The Stop button of a running drive ("Press Stop when you are done" of the first-drive page does not count)."""
    all_ = nodes()
    if any("Your first drive" in n[0] for n in all_):
        return None
    b = [n for n in all_ if n[0].strip() == "Stop"]
    return b[-1][1] if b else None


def start_drive():
    tab("Map")
    tap("New drive" if seen("New drive", 2) else "Start drive", 25)  # after a drive the button says New drive
    if seen("Your first drive", 3):
        tap("Start drive")
    for _ in range(4):
        if stop_button():
            break
        time.sleep(3)
    if not stop_button():
        raise Miss("the drive did not start")


def drive(kind):
    start_drive()
    time.sleep(25)
    if not stop_button():
        raise Miss("the drive ended by itself")
    for bad in ("GPS off", "GPS lost", "Location is off"):
        if seen(bad):
            raise Miss(f"driving with {bad}")
    shot(f"{kind}-driving")
    stop_drive()


def stop_drive():
    b = stop_button()
    for _ in range(20):  # a busy emulator can miss it in one reading of the screen
        if b:
            break
        time.sleep(0.5)
        b = stop_button()
    if not b:
        raise Miss("no Stop button on a running drive")
    press(b)
    if not seen("Stop this drive?", 8):
        raise Miss("Stop does not ask")
    tap("Stop drive")
    time.sleep(8)
    if stop_button():
        raise Miss("the drive did not stop")


def sent():
    with open(f"{OUT}/radio.txt") as f:
        return sum(1 for x in f if x.startswith(("COMMAND", "SENT channel MS:")))


def screen_off():
    """The car stands for more than three minutes with the screen off, then drives on: checks have to go on."""
    start_drive()
    time.sleep(10)
    adb("shell", "input", "keyevent", "KEYCODE_SLEEP")
    time.sleep(200)
    counts = []
    for i in range(70):
        adb("emu", "geo", "fix", "-83.0007", f"{39.9612 + i * 0.00018:.5f}")
        if i in (20, 69):
            counts.append(sent())
        time.sleep(1)
    adb("shell", "input", "keyevent", "KEYCODE_WAKEUP")
    adb("shell", "wm", "dismiss-keyguard")
    for _ in range(20):  # just after waking, a busy emulator gives an empty reading of the screen
        time.sleep(1)
        if stop_button():
            break
    else:
        raise Miss("the drive ended by itself")
    stop_drive()
    print(f"NOTE screen off: {counts[1] - counts[0]} sends in 50 s", flush=True)
    if counts[1] <= counts[0]:
        raise Miss("nothing was sent any more after the car stood for three minutes")


def flow(kind, name, body):
    try:
        body()
        line = f"FLOW {kind} {name} PASS"
        shot(f"{kind}-{name}")
    except Miss as e:
        line = f"FLOW {kind} {name} FAIL {e}\nONSCREEN " + " | ".join(n[0].replace("\n", " / ") for n in nodes() if n[0])[:1500]
        shot(f"{kind}-{name}-failed")
    print(line, flush=True)
    open(f"{OUT}/result.txt", "a").write(line + "\n")


def start():
    adb("shell", "am", "force-stop", APP)
    adb("shell", "am", "start", "-n", f"{APP}/.MainActivity")
    time.sleep(6)


def install(apk):
    r = adb("install", "-r", "-d", apk)
    if "Success" not in r:
        sys.exit(f"install failed: {r}")


radio = None


def fresh_radio():
    """The pretend radio with its messages still waiting, for a phone that has not read them."""
    global radio
    if radio:
        radio.kill()
        radio.wait()
    radio = subprocess.Popen(["dart", f"{OUT}/radio.dill", os.environ["PORT"]], stdout=open(f"{OUT}/radio.txt", "a"), stderr=subprocess.STDOUT)
    atexit.register(radio.kill)
    time.sleep(3)


def take_location_back():
    """The phone took the location answer back (Android does that to apps that were not used for months)."""
    for perm in ("ACCESS_FINE_LOCATION", "ACCESS_COARSE_LOCATION"):
        adb("shell", "pm", "revoke", APP, f"android.permission.{perm}")
    start()


if os.environ.get("ONLY") == "screen-off":  # again on the app that a full run left installed
    fresh_radio()
    adb("emu", "geo", "fix", "-83.0007", "39.9612")
    start()
    flow("new", "screen-off", screen_off)
    adb("shell", "am", "force-stop", APP)
    sys.exit()

for kind, apk in (("new", NEW), ("old", OLD), ("update", NEW)):
    if kind != "update":
        fresh_radio()
        adb("uninstall", APP)
    install(apk)
    if kind == "old":
        print("old version installed", flush=True)
    adb("emu", "geo", "fix", "-83.0007", "39.9612")
    start()
    if kind != "update":
        past_intro()
    if kind != "old":
        flow(kind, "map", the_map)
    flow(kind, "location-kept" if kind == "update" else "location", kept if kind == "update" else location)
    flow(kind, "connect", connect)
    flow(kind, "messages", lambda: messages(kind, kind == "new"))
    if kind != "old":
        flow(kind, "drive", lambda: drive(kind))
        if kind == "new":
            flow(kind, "screen-off", screen_off)
    else:  # does the version people have now recover from it? Only a record, nothing to pass
        take_location_back()
        flow(kind, "location-dropped", location)
take_location_back()
flow("dropped", "location", location)
flow("dropped", "drive", lambda: drive("dropped"))
adb("shell", "am", "force-stop", APP)
