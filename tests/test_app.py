import importlib.util
import json
import socket
import threading
import urllib.request
from http.server import ThreadingHTTPServer
from pathlib import Path

APP = Path(__file__).parent.parent / "instance" / "lantern_app.py"


def load(tmp_path, monkeypatch):
    monkeypatch.setenv("LANTERN_DATA", str(tmp_path / "data"))
    monkeypatch.setenv("LANTERN_LOG", str(tmp_path / "app.log"))
    spec = importlib.util.spec_from_file_location("lantern_app", APP)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def test_health_records_and_404(tmp_path, monkeypatch):
    app = load(tmp_path, monkeypatch)
    app.DATA.mkdir(parents=True)
    (app.DATA / "records.json").write_text(json.dumps([{"id": 1}, {"id": 2}]))
    port = free_port()
    srv = ThreadingHTTPServer(("127.0.0.1", port), app.Handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    try:
        health = json.load(urllib.request.urlopen(f"http://127.0.0.1:{port}/health"))
        assert health == {"status": "ok", "records": 2}
        assert len(json.load(urllib.request.urlopen(f"http://127.0.0.1:{port}/records"))["records"]) == 2
        try:
            urllib.request.urlopen(f"http://127.0.0.1:{port}/admin")
            raise AssertionError("expected 404")
        except urllib.error.HTTPError as exc:
            assert exc.code == 404
    finally:
        srv.shutdown()
    assert "GET /health" in (tmp_path / "app.log").read_text()


def test_default_bind_is_the_tunnel_address(tmp_path, monkeypatch):
    monkeypatch.delenv("LANTERN_BIND", raising=False)
    assert load(tmp_path, monkeypatch).BIND == "10.66.0.1"


def test_cloud_init_never_creates_ssh_access():
    tpl = (Path(__file__).parent.parent / "instance" / "cloud-init.yaml.tftpl").read_text()
    assert (
        "ssh_authorized_keys" not in tpl
        and "key_name" not in (Path(__file__).parent.parent / "terraform" / "ec2.tf").read_text()
    )
