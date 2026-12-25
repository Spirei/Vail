"""No writes to dist. Fail both moves independently, including on first install."""
from pathlib import Path
import os
import sys
import tempfile
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Scripts"))
from package import package


def test(existing, fail):
    with tempfile.TemporaryDirectory() as root:
        stage = Path(root) / "stage"
        target = Path(root) / "output"
        target.mkdir()
        if existing:
            (target / "Vail.app").mkdir()
            (target / "Vail.app"/"version").write_text("old")
            (target / "Vail.zip").write_bytes(b"old")
        contents = stage / "Vail.app"/"Contents"
        exe = contents / "MacOS"/"Vail"
        exe.parent.mkdir(parents=True)
        exe.write_text("new")
        exe.chmod(0o755)
        (contents / "断网.png").write_bytes(b"icon")
        replace = os.replace

        def checked_replace(source, destination):
            if fail and source == stage / fail:
                raise OSError("Simulated publish failure")
            replace(source, destination)

        with patch("package.os.replace", side_effect=checked_replace):
            try:
                package(stage, target)
                assert not fail
            except OSError as error:
                assert fail and str(error) == "Simulated publish failure"

        if not fail:
            with zipfile.ZipFile(target / "Vail.zip") as archive:
                assert archive.read("Vail.app/Contents/断网.png") == b"icon"
            assert (target / "Vail.app/Contents/MacOS/Vail").read_text() == "new"
        elif existing:
            assert (target / "Vail.app/version").read_text() == "old"
            assert (target / "Vail.zip").read_bytes() == b"old"
        else:
            assert not list(target.iterdir())
        assert not list(target.glob(".previous-*"))


for exists in (False, True):
    for failed_move in (None, "Vail.app", "Vail.zip"):
        test(exists, failed_move)
print("PASS archive checks and rollback on both first install and replacement")
