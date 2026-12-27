"""Standalone Foundation checks. No application, device or network required."""
import json
from pathlib import Path
import re
import shutil
import subprocess

import pytest


SOURCE = Path(__file__).resolve().parents[1] / "ios/assets/XGDeviceLanguage.swift"


def test_helper_is_independent_of_ui_and_device_state():
    code = SOURCE.read_text(encoding="utf-8")
    assert re.findall(r"^import (\S+)", code, re.M) == ["Foundation"]
    assert "enum XGDeviceLanguage" in code
    assert "static func select(preferred: [String], available: [String]) -> String" in code
    assert not re.search(r"\b(?:Locale|UserDefaults|UIApplication|Bundle)\b", code)


def test_language_selection_in_swift(tmp_path):
    swift = shutil.which("swift")
    if not swift:
        pytest.skip("Swift toolchain required for the Foundation language tests")

    cases = [
        ([], [], "en"),
        (["ru"], [], "en"),
        (["ja-JP"], ["fr", "de"], "en"),
        (["ru-RU", "en"], ["en", "ru"], "ru"),
        (["AR_sa"], ["ar", "en"], "ar"),
        (["en-US", "ru"], ["ru", "en"], "en"),
        (["xx", "fr-CA", "en"], ["fr", "en"], "fr"),
        (["fr_CA"], ["fr", "fr-CA"], "fr-CA"),
        (["es-419"], ["ES"], "ES"),
        (["sr-Latn-RS"], ["sr", "sr-latn"], "sr-latn"),
        (["zh-Hant"], ["zh-cn", "zh-tw"], "zh-tw"),
        (["zh-TW"], ["zh-Hans", "zh-Hant"], "zh-Hant"),
        (["zh_HK"], ["zh", "zh-cn", "zh-tw"], "zh-tw"),
        (["zh-Hans"], ["zh-tw", "zh-cn"], "zh-cn"),
        (["zh-CN"], ["zh_Hant", "zh_Hans"], "zh_Hans"),
        (["zh-Hant-CN"], ["zh-cn", "zh-tw"], "zh-tw"),
        (["zh-Hans-TW"], ["zh-TW", "zh-CN"], "zh-CN"),
        (["zh"], ["zh-hant", "zh-hans"], "zh-hans"),
        (["zh-TW", "ru"], ["zh-cn", "ru"], "ru"),
        (["pt"], ["en", "pt-br"], "pt-br"),
        (["pt-PT"], ["pt-br", "pt-PT"], "pt-PT"),
        (["pt_BR"], ["pt", "pt-br", "pt-BR"], "pt-br"),
        (["pt-BR"], ["pt_BR", "pt"], "pt_BR"),
        (["en", "ar"], ["ar", "en"], "en"),
    ]
    for bad in ("", " ru", "ru ", "ru\n", "ru\u0000", "ru-", "ru--RU", "ru-RU-more",
                "ru-fake", "ru<script>", 'ru" onload="a', "rս", "ru\u202e", "Kk", "ru" * 50000):
        cases.append(([bad, "fr"], [bad, "kk", "ru", "fr"], "fr"))
    inputs = []
    expected = []
    for preferred, available, result in cases:
        inputs.extend([[preferred, available], [preferred, available[::-1]]])
        expected.extend([result, result])

    driver = tmp_path / "main.swift"
    driver.write_text(SOURCE.read_text(encoding="utf-8") + """
let data = FileHandle.standardInput.readDataToEndOfFile()
let cases = try JSONDecoder().decode([[[String]]].self, from: data)
let results = cases.map { XGDeviceLanguage.select(preferred: $0[0], available: $0[1]) }
FileHandle.standardOutput.write(try JSONEncoder().encode(results))
""", encoding="utf-8")
    run = subprocess.run([swift, "-module-cache-path", str(tmp_path / "cache"), str(driver)],
                         input=json.dumps(inputs).encode(), capture_output=True, timeout=90)
    assert run.returncode == 0, run.stderr.decode(errors="replace")
    assert json.loads(run.stdout) == expected
