"""Build the optional offline Windows x64 package with 64-bit Python 3.12."""
import hashlib
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
PYTHON = "https://www.python.org/ftp/python/3.12.10/python-3.12.10-embed-amd64.zip"
SHA256 = "4acbed6dd1c744b0376e3b1cf57ce906f9dc9e95e68824584c8099a63025a3c3"


def build(folder):
    archive = folder / "python.zip"
    urllib.request.urlretrieve(PYTHON, archive)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != SHA256:
        raise ValueError("Unexpected embedded Python archive")
    runtime = folder / "runtime"
    with zipfile.ZipFile(archive) as source:
        source.extractall(runtime)
    with (runtime / "python312._pth").open("a", encoding="ascii") as paths:
        paths.write("\npackages\n")
    pip = [sys.executable, "-m", "pip", "install", "--no-compile",
           "--only-binary=:all:", "--ignore-installed", "--target"]
    subprocess.run([*pip, runtime / "packages", "-r", ROOT / "requirements.txt"], check=True)
    vc = folder / "vc"
    subprocess.run([*pip, vc, "msvc-runtime==14.44.35112"], check=True)
    for dll in vc.glob("msvcp140*.dll"):
        shutil.copy2(dll, runtime)
    for info in vc.glob("*.dist-info"):
        shutil.copytree(info, runtime / info.name)
    return runtime


def pack(runtime, folder):
    test = ("import runpy, numpy as np; w=runpy.run_path('worker.py'); "
            "w['create_engine']()(np.full((64,320,3),255,dtype=np.uint8))")
    subprocess.run([runtime / "python.exe", "-B", "-c", test], cwd=ROOT, check=True)
    archive = folder / "RapidOCR-win-x64.zip"
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED, compresslevel=4) as out:
        out.write(ROOT / "worker.py", "tools/ocr/worker.py")
        for path in sorted(runtime.rglob("*")):
            rel = path.relative_to(runtime)
            if not path.is_file() or "__pycache__" in rel.parts or rel.parts[:2] == ("packages", "bin"):
                continue
            out.write(path, Path("tools/ocr/runtime") / rel)
    archive.replace(ROOT.parents[1] / archive.name)


if __name__ == "__main__":
    if sys.platform != "win32" or sys.maxsize < 2**32 or sys.version_info[:2] != (3, 12):
        raise SystemExit("Build with Python 3.12 x64 on Windows")
    with tempfile.TemporaryDirectory(dir=ROOT.parent) as temp:
        folder = Path(temp)
        pack(ROOT / "runtime" if "--pack-only" in sys.argv else build(folder), folder)
