"""Exercise Hub's legacy installer with an empty, container-local editor cache."""

import os
import subprocess
import tempfile
from pathlib import Path

windows = os.name == "nt"
cli = Path(r"C:\Program Files\Unity Hub\resources\unity.exe" if windows
           else "/usr/lib/unityhub/resources/unity")
assert cli.is_file(), "Hub 3.22.6 with its bundled CLI is required for this installation contract"
hub = ([r"C:\Program Files\Unity Hub\Unity Hub.exe", "--", "--headless"]
       if windows else ["xvfb-run", "-a", "unityhub", "--no-sandbox", "--headless"])
version = "2022.3.62f3"


def run(*arguments):
    command = hub + [*arguments, "--errors"]
    print("Running:", command, flush=True)
    subprocess.run(command, check=True, timeout=3600)


root = Path(tempfile.mkdtemp(prefix="hub-editors-"))
run("install-path", "--set", str(root))
run("install", "--version", version, "--changeset", "96770f904ca7")
editor = root / version / "Editor"
assert (editor / ("Unity.exe" if windows else "Unity")).is_file(), editor
module = editor / "Data" / "PlaybackEngines" / "WebGLSupport"
assert not module.exists(), "WebGL must be absent before install-modules"
run("install-modules", "--version", version, "--module", "webgl")
assert module.is_dir(), module
print("Fresh Editor and WebGL module installation passed", flush=True)
