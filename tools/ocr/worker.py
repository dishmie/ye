"""Offline RapidOCR worker for ye. One private Win32 mapping per script."""
import ctypes as ct
import mmap
import os
from pathlib import Path
import struct
import sys

# Match lib/RapidOcr.ahk. Request: width, height, status=-1, then BGRA.
# Reply: status=UTF-8 byte count and text in place of the pixels.
CAPACITY = 64 * 1024 * 1024
HEADER = struct.Struct("<IIi")
MODELS = Path(sys.executable).parent / "packages/rapidocr/models"


def create_engine():
    os.environ["OPENBLAS_NUM_THREADS"] = "1"
    import cv2
    from rapidocr import RapidOCR

    cv2.setNumThreads(1)
    # Explicit model paths bypass automatic downloads, even on a broken install.
    return RapidOCR(params={
        "Det.model_path": str(MODELS / "PP-OCRv6_det_small.onnx"),
        "Rec.model_path": str(MODELS / "PP-OCRv6_rec_small.onnx"),
        "Global.use_cls": False,
        "Global.log_level": "error",
        "Det.limit_type": "max",
        "Det.limit_side_len": 1600,
        "EngineConfig.onnxruntime.intra_op_num_threads": min(4, os.cpu_count() or 1),
        "EngineConfig.onnxruntime.inter_op_num_threads": 1,
    })


def recognize(engine, shared, width, height):
    import cv2
    import numpy as np

    pixels = np.ndarray((height, width, 4), np.uint8, buffer=shared, offset=HEADER.size)
    image = cv2.cvtColor(pixels, cv2.COLOR_BGRA2BGR)
    if width < 900 and height < 500:
        image = cv2.resize(image, None, fx=2, fy=2, interpolation=cv2.INTER_CUBIC)
    image = cv2.copyMakeBorder(image, 12, 12, 12, 12, cv2.BORDER_REPLICATE)
    result = engine(image)
    return "\n".join(result.txts or ()).strip().encode("utf-8")


def main(tag, parent_id):
    kernel = ct.WinDLL("kernel32", use_last_error=True)
    kernel.SetErrorMode(0x0001 | 0x0002)
    kernel.OpenEventW.restype = kernel.OpenProcess.restype = ct.c_void_p
    sync = 0x100000
    parent = kernel.OpenProcess(sync, False, int(parent_id))
    event = kernel.OpenEventW(sync, False, tag + "-request")
    if not parent or not event:
        return
    handles = (ct.c_void_p * 2)(parent, event)
    with mmap.mmap(-1, CAPACITY, tagname=tag) as shared:
        engine = create_engine()
        # Parent exit or five minutes of inactivity releases all model memory.
        while kernel.WaitForMultipleObjects(2, handles, False, 300000) == 1:
            width, height, status = HEADER.unpack_from(shared)
            size = width * height * 4
            if status != -1 or not 0 < size <= CAPACITY - HEADER.size:
                return
            try:
                text = recognize(engine, shared, width, height)
            finally:
                ct.memset(ct.addressof(ct.c_char.from_buffer(shared, HEADER.size)), 0, size)
            shared[HEADER.size:HEADER.size + len(text)] = text
            struct.pack_into("<i", shared, 8, len(text))


if __name__ == "__main__":
    main(*sys.argv[1:])
