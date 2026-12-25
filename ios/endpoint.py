"""Build-time hostname only. The client resolves the current address at connect time."""
import json
from pathlib import Path
import re


def endpoint(path=Path(__file__).with_name("dc.json")):
    with path.open("rb") as stream:
        raw = stream.read(513)
    if len(raw) > 512:
        raise ValueError("Oversized DC config")
    config = json.loads(raw)
    if not isinstance(config, dict) or set(config) != {"host", "port"}:
        raise ValueError("Expected DC host and port")
    host, port = config["host"], config["port"]
    if not isinstance(host, str) or not re.fullmatch(r"[a-z][a-z0-9-]{0,61}[a-z0-9]\.xerogram\.me", host):
        raise ValueError("Invalid DC host")
    if type(port) is not int or port != 12463:
        raise ValueError("Invalid DC port")
    return host, port
