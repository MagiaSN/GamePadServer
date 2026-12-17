from unittest.mock import Mock, call

import pytest

from deploy.wsl import connect


def simulate(monkeypatch, *responses):
    api = Mock(side_effect=responses)
    monkeypatch.setattr(connect, "api", api)
    monkeypatch.setattr(connect.time, "sleep", Mock())
    return api


HCI = {"adapters": [{"name": "hci0", "status": "up"}]}
CREATED = {"id": 7, "state": "connecting"}
CONNECTED = {"id": 7, "state": "connected"}


def test_absent_adapter_never_starts_pairing(monkeypatch):
    api = simulate(monkeypatch, {"adapters": []})
    with pytest.raises(RuntimeError, match="hci0"):
        connect.connect()
    api.assert_called_once_with("/system/adapters")


def test_wait_for_handshake_and_check_again_after_neutral_input(monkeypatch, capsys):
    api = simulate(monkeypatch, HCI, CREATED, CREATED, CONNECTED, {}, CONNECTED)
    connect.connect()
    assert api.call_args_list == [
        call("/system/adapters"),
        call("/controllers", {"platform": "switch", "transport": "bluetooth"}),
        call("/controllers/7"),
        call("/controllers/7"),
        call("/controllers/7/stick", {"stick": "left", "x": 0, "y": 0}),
        call("/controllers/7"),
    ]
    assert "?controller=7" in capsys.readouterr().out


def test_early_disconnect_is_not_success(monkeypatch, capsys):
    simulate(monkeypatch, HCI, CREATED, CONNECTED, {}, {"state": "error", "error": "link lost"})
    with pytest.raises(RuntimeError, match="link lost"):
        connect.connect()
    assert "?controller" not in capsys.readouterr().out


def test_lan_link_uses_assigned_controller_id(monkeypatch, capsys):
    simulate(monkeypatch, HCI, CREATED, CONNECTED, {}, CONNECTED)
    connect.connect("console.example")
    assert "http://console.example:8080/?controller=7" in capsys.readouterr().out
