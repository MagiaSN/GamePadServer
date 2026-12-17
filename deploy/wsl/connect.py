"""Verify a real Bluetooth connection using the running GamePadServer API."""
import json
import sys
import time
from urllib.request import ProxyHandler, Request, build_opener

BASE = "http://127.0.0.1:8080/api/v1"
client = build_opener(ProxyHandler({}))


def api(path, body=None):
    request = Request(
        BASE + path,
        data=json.dumps(body).encode() if body else None,
        headers={"Content-Type": "application/json"},
    )
    with client.open(request, timeout=5) as response:
        return json.load(response)


def connect(lan_host: str = ""):
    adapters = api("/system/adapters")["adapters"]
    if not any(a["name"] == "hci0" and a["status"] == "up" for a in adapters):
        raise RuntimeError(f"No active hci0: {adapters}")
    print("For first pairing, open Controllers > Change Grip/Order on the Switch.", flush=True)
    controller = api("/controllers", {"platform": "switch", "transport": "bluetooth"})
    path = f"/controllers/{controller['id']}"
    deadline = time.monotonic() + 130
    while time.monotonic() < deadline:
        state = api(path)
        if state["state"] == "connected":
            # A neutral report exercises the send path without navigating the menu.
            api(path + "/stick", {"stick": "left", "x": 0, "y": 0})
            time.sleep(10)
            state = api(path)
            if state["state"] == "connected":
                print("Controller still connected 10 seconds after neutral input.")
                print(f"http://127.0.0.1:8080/?controller={controller['id']}")
                if lan_host:
                    print(f"http://{lan_host}:8080/?controller={controller['id']}")
                return
        if state["state"] != "connecting":
            raise RuntimeError(state.get("error") or state["state"])
        time.sleep(1)
    raise TimeoutError("Switch did not complete the controller handshake")


if __name__ == "__main__":
    connect(*sys.argv[1:])
