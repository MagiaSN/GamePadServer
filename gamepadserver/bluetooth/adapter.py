"""BlueZ Bluetooth adapter management via subprocess.

Uses BlueZ utilities to configure the adapter and verify its state.
"""

from __future__ import annotations

import logging
import platform
import subprocess

from .constants import DEVICE_CLASS, DEVICE_NAME
from . import mgmt

log = logging.getLogger(__name__)


class BluetoothAdapter:
    """Configure a local Bluetooth adapter for Pro Controller emulation."""

    def __init__(self, device: str = "hci0") -> None:
        self.device = device
        self._original_class: str | None = None
        self._original_name: str | None = None

    # ------------------------------------------------------------------
    # Public API
    # ------------------------------------------------------------------

    def setup(self) -> None:
        """Prepare the adapter: power on, set class/name, make discoverable."""
        self._save_original_state()

        # Power on
        self._hci("up")

        # Discoverable + pairable first (BlueZ may reset class on these)
        self._hci("piscan")
        self._hci("class", DEVICE_CLASS)
        self._hci("name", DEVICE_NAME)

        # Verify class stuck
        current = self._read_class()
        if current and current != DEVICE_CLASS:
            log.warning("Device class reset to %s, retrying…", current)
            self._hci("class", DEVICE_CLASS)

        # Some BlueZ versions do not propagate the agent capability to
        # incoming pairing requests. Set it explicitly to enable encryption.
        self._set_kernel_io_cap_no_io()

        log.info("Configured adapter %s  class=%s  name=%s",
                 self.device, DEVICE_CLASS, DEVICE_NAME)

    def reapply_device_class(self) -> None:
        """BlueZ may reset the class while registering the HID profile."""
        self._hci("class", DEVICE_CLASS)
        self._hci("piscan")
        self._hci("class", DEVICE_CLASS)

    def teardown(self) -> None:
        """Restore adapter to its pre-setup state."""
        self._hci("noscan")
        if self._original_class:
            self._hci("class", self._original_class)
        if self._original_name:
            self._hci("name", self._original_name)
        log.info("Adapter %s restored", self.device)

    def get_address(self) -> str:
        """Return the Bluetooth address of the adapter."""
        out = self._hci_output()
        for line in out.splitlines():
            if "BD Address:" in line:
                return line.split("BD Address:")[1].strip().split()[0]
        raise RuntimeError(f"Cannot determine BD address for {self.device}")

    # ------------------------------------------------------------------
    # Internals
    # ------------------------------------------------------------------

    def _save_original_state(self) -> None:
        out = self._hci_output("-a")
        for line in out.splitlines():
            if "Class:" in line:
                for tok in line.split():
                    if tok.startswith("0x"):
                        self._original_class = tok
                        break
            if "Name:" in line and "'" in line:
                self._original_name = line.split("'")[1]

    def _read_class(self) -> str | None:
        out = self._hci_output("-a")
        for line in out.splitlines():
            if line.strip().startswith("Class:"):
                return line.partition(":")[2].strip()
        return None

    def _hci(self, *args: str) -> None:
        self._hci_output(*args)

    def _hci_output(self, *extra: str) -> str:
        cmd = ["hciconfig", self.device, *extra]
        log.debug("run: %s", " ".join(cmd))
        try:
            r = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
        except FileNotFoundError as exc:
            raise RuntimeError("hciconfig not found. Install the BlueZ tools for your distribution.") from exc
        if r.returncode:
            detail = r.stderr.strip() or r.stdout.strip() or f"exit {r.returncode}"
            if "No such device" in detail and "microsoft" in platform.release().lower():
                detail += ". Attach the Bluetooth adapter to WSL with usbipd."
            raise RuntimeError(f"{' '.join(cmd)} failed: {detail}")
        return r.stdout

    def _set_kernel_io_cap_no_io(self) -> None:
        """Set kernel IO Capability to NoInputNoOutput for this adapter.

        Fall back to the BlueZ agent when the management command fails.
        """
        if self.device.startswith("hci") and self.device[3:].isdigit():
            index = int(self.device[3:])
        else:
            log.warning("Cannot derive adapter index from %r; skipping io-cap",
                        self.device)
            return
        try:
            mgmt.set_io_capability(index, mgmt.IO_CAP_NO_INPUT_NO_OUTPUT)
        except (OSError, mgmt.MgmtError) as exc:
            log.warning("mgmt set io-cap failed: %s — relying on Agent1 only",
                        exc)
