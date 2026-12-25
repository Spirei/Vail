"""Package an already verified local build and publish the app and zip together."""
import fcntl
import os
from pathlib import Path
import shutil
import sys
import tempfile
import zipfile


def publish(stage, output):
    app = output / "Vail.app"
    archive = output / "Vail.zip"
    # Keep the backup outside stage. The build script cleans stage on exit.
    fd = os.open(output, os.O_RDONLY)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        if (app.is_symlink() or archive.is_symlink() or
                (app.exists() and not app.is_dir()) or
                (archive.exists() and not archive.is_file())):
            raise ValueError("Unexpected destination in dist")
        backup = Path(tempfile.mkdtemp(prefix=".previous-", dir=output))
        previous = backup / app.name
        try:
            if app.exists():
                os.replace(app, previous)
            try:
                os.replace(stage / app.name, app)
                try:
                    os.replace(stage / archive.name, archive)
                except BaseException:
                    os.replace(app, stage / app.name)
                    raise
            except BaseException:
                if previous.exists():
                    os.replace(previous, app)
                raise
        except BaseException:
            if previous.exists():
                print("Previous release retained at", previous, file=sys.stderr)
            else:
                backup.rmdir()
            raise
        shutil.rmtree(backup)
    finally:
        os.close(fd)


def package(stage, output):
    # Python marks the Chinese resource names as UTF-8, including for
    # extractors which do not assume UTF-8 when the flag is absent.
    bundle = stage / "Vail.app"
    archive = shutil.make_archive(str(stage / "Vail"), "zip", stage, bundle.name)
    with zipfile.ZipFile(archive) as z:
        if z.testzip() is not None:
            raise ValueError("Invalid ZIP checksum")
        executable = z.getinfo("Vail.app/Contents/MacOS/Vail")
        if not ((executable.external_attr >> 16) & 0o111):
            raise ValueError("Missing executable permissions")
        for resource in bundle.rglob("*"):
            if resource.is_file():
                z.getinfo(resource.relative_to(stage).as_posix())
    publish(stage, output)


if __name__ == "__main__":
    package(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
