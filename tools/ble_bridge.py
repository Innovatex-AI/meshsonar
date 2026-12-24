#!/usr/bin/env python3
"""Lets the app in a simulator or emulator, which has no Bluetooth, use a real radio over this computer's Bluetooth.

Listens on 127.0.0.1:PORT and speaks the radio's Wi-Fi framing there ('<' or '>', u16 length, frame). Each connection of the
app is one Bluetooth connection to the radio, frame for frame. Prints the first byte of each frame and counts, never content.

usage: ble_bridge.py NAME [--port 5001]
"""
import argparse, asyncio, collections, time

NUS, RX, TX = ("6e40000%d-b5a3-f393-e0a9-e50e24dcca9e" % i for i in (1, 2, 3))


def log(*a): print(time.strftime("%H:%M:%S"), *a, flush=True)


async def session(name, reader, writer):
    from bleak import BleakClient, BleakScanner
    dev = await BleakScanner.find_device_by_filter(
        lambda d, ad: NUS in [u.lower() for u in ad.service_uuids] and name.lower() in (ad.local_name or d.name or "").lower(), timeout=20)
    if dev is None:
        log("no radio named like", name); writer.close(); return
    down, up = collections.Counter(), collections.Counter()

    def notify(_, f):
        down[f[0]] += 1
        writer.write(b">" + len(f).to_bytes(2, "little") + bytes(f))

    lost = asyncio.Event()
    async with BleakClient(dev, timeout=20, disconnected_callback=lambda _: lost.set()) as ble:
        await ble.start_notify(TX, notify)
        log("Bluetooth connected, MTU", ble.mtu_size)

        async def app_to_radio():
            while True:
                h = await reader.readexactly(3)
                f = await reader.readexactly(int.from_bytes(h[1:], "little"))
                up[f[0]] += 1
                await ble.write_gatt_char(RX, f, response=True)

        tasks = [asyncio.create_task(app_to_radio()), asyncio.create_task(lost.wait())]
        await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
        for t in tasks: t.cancel()
    writer.close()
    show = lambda c: " ".join(f"{k:02X}x{n}" for k, n in sorted(c.items()))
    log("Bluetooth closed. App to radio:", show(up), "| radio to app:", show(down))


async def main():
    p = argparse.ArgumentParser(); p.add_argument("name"); p.add_argument("--port", type=int, default=5001)
    a = p.parse_args()

    async def serve(r, w):
        try: await session(a.name, r, w)
        except Exception as e: log("ended:", type(e).__name__, str(e)[:200]); w.close()

    s = await asyncio.start_server(serve, "127.0.0.1", a.port)
    log("listening on", a.port)
    async with s: await s.serve_forever()


asyncio.run(main())
