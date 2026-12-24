; 可选 RapidOCR 便携包。进程按需启动，截图与返回文字仅通过共享内存传递。
class RapidOcr {
    static root := A_ScriptDir "\tools\ocr"
    static capacity := 64 * 1024 * 1024
    static worker := ""
    static busy := false
    static retryAt := 0

    static Recognize(pBmp, w, h) {
        if this.busy || A_TickCount < this.retryAt || w * h * 4 > this.capacity - 12
            return ""
        exe := this.root "\runtime\pythonw.exe"
        script := this.root "\worker.py"
        if !FileExist(exe) || !FileExist(script)
            return ""
        this.busy := true
        try {
            if !IsObject(this.worker) || !ProcessExist(this.worker.pid)
                this.worker := RapidOcr(exe, script)
            return this.worker.Request(pBmp, w, h)
        } catch as e {
            OutputDebug("RapidOCR 回退 Windows OCR: " e.Message)
            this.worker := ""
            this.retryAt := A_TickCount + 30000
            return ""
        } finally this.busy := false
    }

    mapping := 0
    view := 0
    event := 0

    __New(exe, script) {
        guid := Buffer(16)
        name := Buffer(80)
        if DllCall("ole32\CoCreateGuid", "Ptr", guid)
            throw Error("无法创建 OCR 会话")
        DllCall("ole32\StringFromGUID2", "Ptr", guid, "Ptr", name, "Int", 40)
        tag := "Local\ye-ocr-" StrGet(name, "UTF-16")
        this.mapping := DllCall("CreateFileMappingW", "Ptr", -1, "Ptr", 0, "UInt", 4,
            "UInt", 0, "UInt", RapidOcr.capacity, "Str", tag, "Ptr")
        this.view := DllCall("MapViewOfFile", "Ptr", this.mapping, "UInt", 6,
            "UInt", 0, "UInt", 0, "UPtr", 0, "Ptr")
        this.event := DllCall("CreateEventW", "Ptr", 0, "Int", 0, "Int", 0, "Str", tag "-request", "Ptr")
        if !this.view || !this.event
            throw OSError()
        parent := DllCall("GetCurrentProcessId")
        Run('"' exe '" -B "' script '" ' tag ' ' parent, RapidOcr.root, "Hide", &pid)
        this.pid := pid
    }

    __Delete() {
        if this.view {
            NumPut("UInt", 0, this.view)
            if this.event
                DllCall("SetEvent", "Ptr", this.event)
            DllCall("UnmapViewOfFile", "Ptr", this.view)
        }
        for handle in [this.event, this.mapping]
            if handle
                DllCall("CloseHandle", "Ptr", handle)
    }

    Request(pBmp, w, h) {
        ; BitmapData 使用调用方缓冲区，直接写入 12 字节头之后的 BGRA 区域。
        rect := Buffer(16, 0)
        NumPut("Int", w, "Int", h, rect, 8)
        data := Buffer(A_PtrSize = 8 ? 32 : 24, 0)
        NumPut("Int", w, "Int", h, "Int", w * 4, "Int", 0x26200A, "Ptr", this.view + 12, data)
        if DllCall("gdiplus\GdipBitmapLockBits", "Ptr", pBmp, "Ptr", rect, "UInt", 5, "Int", 0x26200A, "Ptr", data)
            throw Error("读取截图失败")
        DllCall("gdiplus\GdipBitmapUnlockBits", "Ptr", pBmp, "Ptr", data)
        NumPut("UInt", w, "UInt", h, "Int", -1, this.view)
        if !DllCall("SetEvent", "Ptr", this.event)
            throw OSError()
        start := A_TickCount
        while (size := NumGet(this.view, 8, "Int")) = -1 {
            if !ProcessExist(this.pid) || A_TickCount - start > 10000
                throw Error("识别进程退出或超时")
            Sleep 15
        }
        if size < 0 || size > RapidOcr.capacity - 12
            throw Error("识别结果长度异常")
        if !size
            return ""
        text := StrGet(this.view + 12, size, "UTF-8")
        DllCall("ntdll\RtlZeroMemory", "Ptr", this.view + 12, "UPtr", size)
        return text
    }
}
