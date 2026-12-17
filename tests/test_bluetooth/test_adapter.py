import asyncio
import errno
import subprocess
from unittest.mock import Mock, patch

import pytest

from gamepadserver.api.system import list_adapters
from gamepadserver.backends.switch import SwitchBackend
from gamepadserver.bluetooth.adapter import BluetoothAdapter
from gamepadserver.bluetooth.l2cap import L2CAPConnection
from gamepadserver.core.models import ControllerState


def test_adapter_list_preserves_indented_fields(monkeypatch):
    output = """hci0:   Type: Primary  Bus: USB
        BD Address: 12:34:56:78:9A:BC  ACL MTU: 820:8  SCO MTU: 255:12
        UP RUNNING PSCAN ISCAN
        RX bytes:996 acl:0 sco:0 events:52 errors:0

hci1:   Type: Primary  Bus: USB
        BD Address: 11:22:33:44:55:66  ACL MTU: 820:8
        DOWN
"""
    monkeypatch.setattr(subprocess, "run", Mock(return_value=Mock(stdout=output)))
    assert asyncio.run(list_adapters())["adapters"] == [
        {"name": "hci0", "address": "12:34:56:78:9A:BC", "status": "up"},
        {"name": "hci1", "address": "11:22:33:44:55:66", "status": "down"},
    ]


def test_missing_wsl_adapter_stops_setup(monkeypatch):
    run = Mock(return_value=Mock(returncode=1, stderr="No such device"))
    monkeypatch.setattr(subprocess, "run", run)
    monkeypatch.setattr("platform.release", lambda: "mock-microsoft-WSL2")
    with pytest.raises(RuntimeError, match="hci0.*No such device.*usbipd"):
        BluetoothAdapter().setup()
    assert run.call_count == 1


def test_missing_bluez(monkeypatch):
    monkeypatch.setattr(subprocess, "run", Mock(side_effect=FileNotFoundError()))
    with pytest.raises(RuntimeError, match="Install the BlueZ tools"):
        BluetoothAdapter().setup()


def test_interrupt_channel_reports_original_error():
    interrupt = Mock()
    conn = L2CAPConnection(Mock(), interrupt)
    interrupt.recv.side_effect = [BlockingIOError(), TimeoutError(errno.ETIMEDOUT, "timeout"), b""]
    assert conn.recv() is None
    with pytest.raises(TimeoutError) as exc:
        conn.recv()
    assert exc.value.errno == errno.ETIMEDOUT
    with pytest.raises(ConnectionResetError):
        conn.recv()


@pytest.mark.asyncio
async def test_failed_handshake_releases_channels():
    backend = SwitchBackend()
    conn = Mock()
    backend._conn = conn
    with patch.object(backend, "_connect_sync", side_effect=TimeoutError("handshake")):
        with pytest.raises(TimeoutError, match="handshake"):
            await backend.connect()
    conn.close.assert_called_once()
    assert backend._conn is None
    assert await backend.get_state() == ControllerState.ERROR


def test_interrupt_timeout_closes_control_channel():
    from gamepadserver.bluetooth.sdp import SDPService

    ctrl_server, itr_server, accepted = Mock(), Mock(), Mock()
    ctrl_server.accept.return_value = (accepted, ("11:22:33:44:55:66", 17))
    itr_server.accept.side_effect = TimeoutError()
    with patch("gamepadserver.bluetooth.sdp.socket.socket", side_effect=[ctrl_server, itr_server]):
        with pytest.raises(RuntimeError, match="Timeout waiting"):
            SDPService().wait_for_connection()
    accepted.close.assert_called_once()
    ctrl_server.close.assert_called_once()
    itr_server.close.assert_called_once()
