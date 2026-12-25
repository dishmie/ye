; 可选离线 RapidOCR：使用轻量 C++ 版 RapidOCR-json（tools\ocr\cpp\，零环境依赖），
; 缺失、异常或无结果时由 SnipOcr 自动回退 Windows OCR。
class RapidOcr {
    static root := A_ScriptDir "\tools\ocr\cpp"
    static idleMs := 300000
    static worker := ""
    static busy := false
    static retryAt := 0
    static idleTimer := () => RapidOcr.Shutdown()
    static exitBound := false

    static HasCpp() {
        return FileExist(this.root "\RapidOCR-json.exe")
            && FileExist(this.root "\models\ch_PP-OCRv4_det_infer.onnx")
            && FileExist(this.root "\models\rec_ch_PP-OCRv4_infer.onnx")
            && FileExist(this.root "\models\dict_chinese.txt")
    }

    static EnsureWorker() {
        if IsObject(this.worker) && this.worker.IsAlive()
            return this.worker
        this.worker := ""
        if !this.HasCpp()
            return ""
        if !this.exitBound {
            this.exitBound := true
            OnExit((*) => RapidOcr.Shutdown())
        }
        this.worker := RapidOcrCpp(this.root)
        return this.worker
    }

    static TouchIdle() {
        if (this.idleMs > 0)
            SetTimer(this.idleTimer, -this.idleMs)
    }

    static Shutdown() {
        SetTimer(this.idleTimer, 0)
        if IsObject(this.worker) {
            try this.worker.Close()
            this.worker := ""
        }
    }

    ; 提前拉起后台 worker（非阻塞），借框选耗时并行完成进程与模型加载。
    static Prewarm() {
        if this.busy || A_TickCount < this.retryAt
            return
        if IsObject(this.worker) && this.worker.IsAlive() {
            this.TouchIdle()
            return
        }
        if !this.HasCpp()
            return
        try {
            if this.EnsureWorker()
                this.TouchIdle()
        } catch as e {
            OutputDebug("RapidOCR 预热失败: " e.Message)
            this.Shutdown()
            this.retryAt := A_TickCount + 30000
        }
    }

    static Recognize(pBmp, w, h) {
        if this.busy || A_TickCount < this.retryAt || !this.HasCpp()
            return ""
        this.busy := true
        try {
            worker := this.EnsureWorker()
            if !IsObject(worker)
                return ""
            txt := worker.Request(pBmp, w, h)
            this.TouchIdle()
            return txt
        } catch as e {
            OutputDebug("RapidOCR 回退 Windows OCR: " e.Message)
            this.Shutdown()
            this.retryAt := A_TickCount + 30000
            return ""
        } finally this.busy := false
    }
}

; ==============================================================================
; C++ 原生 RapidOCR-json.exe 管道客户端 (stdin/stdout JSON, 纯内存 PNG Base64)
; ==============================================================================
class RapidOcrCpp {
    hProc := 0
    hJob := 0
    hInWrite := 0
    hOutRead := 0
    pid := 0
    ready := false
    raw := ""
    rawLen := 0

    __New(dir) {
        sa := Buffer(A_PtrSize = 8 ? 24 : 12, 0)
        NumPut("UInt", sa.Size, sa, 0)
        NumPut("Int", 1, sa, A_PtrSize * 2) ; bInheritHandle = TRUE

        hInRead := 0, hInWrite := 0, hOutRead := 0, hOutWrite := 0
        if !DllCall("CreatePipe", "Ptr*", &hInRead, "Ptr*", &hInWrite, "Ptr", sa, "UInt", 0)
            throw OSError()
        if !DllCall("CreatePipe", "Ptr*", &hOutRead, "Ptr*", &hOutWrite, "Ptr", sa, "UInt", 0) {
            DllCall("CloseHandle", "Ptr", hInRead), DllCall("CloseHandle", "Ptr", hInWrite)
            throw OSError()
        }
        ; 父进程持有端禁止继承，否则父进程关闭写端时子进程收不到 EOF
        DllCall("SetHandleInformation", "Ptr", hInWrite, "UInt", 1, "UInt", 0)
        DllCall("SetHandleInformation", "Ptr", hOutRead, "UInt", 1, "UInt", 0)

        si := Buffer(A_PtrSize = 8 ? 104 : 68, 0)
        NumPut("UInt", si.Size, si, 0)
        NumPut("UInt", 0x100, si, A_PtrSize = 8 ? 60 : 44) ; STARTF_USESTDHANDLES
        NumPut("Ptr", hInRead,   si, A_PtrSize = 8 ? 80 : 56)
        NumPut("Ptr", hOutWrite, si, A_PtrSize = 8 ? 88 : 60)
        NumPut("Ptr", hOutWrite, si, A_PtrSize = 8 ? 96 : 64)

        pi := Buffer(A_PtrSize * 2 + 8, 0)
        exe := dir "\RapidOCR-json.exe"
        cmd := '"' exe '" --models=models'
            . ' --det=ch_PP-OCRv4_det_infer.onnx'
            . ' --cls=ch_ppocr_mobile_v2.0_cls_infer.onnx'
            . ' --rec=rec_ch_PP-OCRv4_infer.onnx'
            . ' --keys=dict_chinese.txt'
            . ' --doAngle=0 --maxSideLen=1600 --ensureAscii=0'
        cmdBuf := Buffer((StrLen(cmd) + 1) * 2)
        StrPut(cmd, cmdBuf, "UTF-16")

        ok := DllCall("CreateProcessW"
            , "Ptr", 0, "Ptr", cmdBuf, "Ptr", 0, "Ptr", 0
            , "Int", 1, "UInt", 0x08000000 ; CREATE_NO_WINDOW
            , "Ptr", 0, "Str", dir
            , "Ptr", si, "Ptr", pi)

        DllCall("CloseHandle", "Ptr", hInRead)
        DllCall("CloseHandle", "Ptr", hOutWrite)

        if !ok {
            DllCall("CloseHandle", "Ptr", hInWrite)
            DllCall("CloseHandle", "Ptr", hOutRead)
            throw OSError()
        }

        this.hProc    := NumGet(pi, 0, "Ptr")
        hThread       := NumGet(pi, A_PtrSize, "Ptr")
        this.pid      := NumGet(pi, A_PtrSize * 2, "UInt")
        this.hInWrite := hInWrite
        this.hOutRead := hOutRead
        DllCall("CloseHandle", "Ptr", hThread)

        ; 绑定 Job Object，即使 ye.ahk 异常强杀，系统内核也会同步回收子进程
        if (hJob := DllCall("CreateJobObjectW", "Ptr", 0, "Ptr", 0, "Ptr")) {
            jeli := Buffer(A_PtrSize = 8 ? 144 : 112, 0)
            NumPut("UInt", 0x2000, jeli, 16) ; JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            if DllCall("SetInformationJobObject", "Ptr", hJob, "Int", 9, "Ptr", jeli, "UInt", jeli.Size)
                && DllCall("AssignProcessToJobObject", "Ptr", hJob, "Ptr", this.hProc)
                this.hJob := hJob
            else
                DllCall("CloseHandle", "Ptr", hJob)
        }
    }

    IsAlive() {
        return this.pid && ProcessExist(this.pid)
    }

    Close() {
        if this.hInWrite {
            DllCall("CloseHandle", "Ptr", this.hInWrite)
            this.hInWrite := 0
        }
        if this.hOutRead {
            DllCall("CloseHandle", "Ptr", this.hOutRead)
            this.hOutRead := 0
        }
        if this.hProc {
            ; 等 300ms 让进程收到 EOF 自然退出，超时则直接结束
            if (DllCall("WaitForSingleObject", "Ptr", this.hProc, "UInt", 300) != 0)
                DllCall("TerminateProcess", "Ptr", this.hProc, "UInt", 0)
            DllCall("CloseHandle", "Ptr", this.hProc)
            this.hProc := 0
        }
        if this.hJob {
            DllCall("CloseHandle", "Ptr", this.hJob)
            this.hJob := 0
        }
        this.pid := 0
        this.ready := false
        this.raw := ""
        this.rawLen := 0
    }

    __Delete() {
        this.Close()
    }

    WaitReady(timeoutMs := 10000) {
        if this.ready
            return
        deadline := A_TickCount + timeoutMs
        while (A_TickCount < deadline) {
            line := this.ReadLine(Max(50, deadline - A_TickCount))
            if InStr(line, "OCR init completed") {
                this.ready := true
                return
            }
        }
        throw Error("RapidOCR-json 初始化超时")
    }

    Request(pBmp, w, h) {
        this.WaitReady(10000)
        b64 := this.BitmapToPngBase64(pBmp, w, h)
        payload := '{"image_base64":"' b64 '"}' "`n"
        bytes := Buffer(StrPut(payload, "UTF-8") - 1)
        StrPut(payload, bytes, "UTF-8")
        this.WriteAll(bytes)

        deadline := A_TickCount + 10000
        while (A_TickCount < deadline) {
            line := Trim(this.ReadLine(Max(50, deadline - A_TickCount)), " `t`r`n")
            if (SubStr(line, 1, 1) = "{")
                return this.ParseResponse(line)
        }
        throw Error("RapidOCR-json 识别超时")
    }

    WriteAll(buf) {
        offset := 0
        total := buf.Size
        while (offset < total) {
            written := 0
            if !DllCall("WriteFile", "Ptr", this.hInWrite, "Ptr", buf.Ptr + offset
                      , "UInt", total - offset, "UInt*", &written, "Ptr", 0)
                throw OSError()
            if (written = 0)
                throw Error("写入 RapidOCR-json 管道失败")
            offset += written
        }
    }

    ReadLine(timeoutMs := 10000) {
        if !IsObject(this.raw)
            this.raw := Buffer(65536, 0)
        deadline := A_TickCount + timeoutMs
        scanFrom := 0
        loop {
            ; 仅在原始字节层面按 0x0A 切行，避免多字节 UTF-8 跨块被截断
            nl := -1
            i := scanFrom
            while (i < this.rawLen) {
                if (NumGet(this.raw, i, "UChar") = 10) {
                    nl := i
                    break
                }
                i += 1
            }
            if (nl >= 0) {
                lineLen := (nl > 0 && NumGet(this.raw, nl - 1, "UChar") = 13) ? nl - 1 : nl
                line := (lineLen > 0) ? StrGet(this.raw.Ptr, lineLen, "UTF-8") : ""
                rem := this.rawLen - (nl + 1)
                if (rem > 0)
                    DllCall("RtlMoveMemory", "Ptr", this.raw.Ptr, "Ptr", this.raw.Ptr + nl + 1, "UPtr", rem)
                this.rawLen := rem
                return line
            }
            scanFrom := this.rawLen

            avail := 0
            if !DllCall("PeekNamedPipe", "Ptr", this.hOutRead, "Ptr", 0, "UInt", 0
                      , "Ptr", 0, "UInt*", &avail, "Ptr", 0)
                throw Error("RapidOCR-json 进程已退出")
            if (avail > 0) {
                need := this.rawLen + avail
                if (need > this.raw.Size) {
                    newBuf := Buffer(Max(need, this.raw.Size * 2), 0)
                    if (this.rawLen > 0)
                        DllCall("RtlMoveMemory", "Ptr", newBuf.Ptr, "Ptr", this.raw.Ptr, "UPtr", this.rawLen)
                    this.raw := newBuf
                }
                got := 0
                if !DllCall("ReadFile", "Ptr", this.hOutRead, "Ptr", this.raw.Ptr + this.rawLen
                          , "UInt", avail, "UInt*", &got, "Ptr", 0) || got = 0
                    throw Error("读取 RapidOCR-json 输出失败")
                this.rawLen += got
                continue
            }
            if (!this.IsAlive() || A_TickCount >= deadline)
                throw Error("RapidOCR-json 退出或超时")
            Sleep 10
        }
    }

    ; 小图 2x 放大后编码为内存 PNG 并转 Base64，全程零磁盘临时文件
    BitmapToPngBase64(pBmp, w, h) {
        static clsidPng := ""
        if !IsObject(clsidPng) {
            clsidPng := Buffer(16, 0)
            DllCall("ole32\CLSIDFromString", "WStr", "{557CF406-1A04-11D3-9A73-0000F81EF32E}", "Ptr", clsidPng)
        }

        scaled := ""
        srcBmp := pBmp
        if (w < 900 && h < 500) {
            scaled := Gdip.CreateLayered(w * 2, h * 2)
            Gdip.DrawImage(scaled, pBmp, 0, 0, w * 2, h * 2)
            srcBmp := scaled.pBmp
        }

        pStream := 0
        try {
            if (DllCall("ole32\CreateStreamOnHGlobal", "Ptr", 0, "Int", 1, "Ptr*", &pStream) != 0 || !pStream)
                throw Error("创建内存流失败")
            if (DllCall("gdiplus\GdipSaveImageToStream", "Ptr", srcBmp, "Ptr", pStream
                      , "Ptr", clsidPng, "Ptr", 0) != 0)
                throw Error("PNG 编码失败")

            ; IStream::Seek(0, STREAM_SEEK_CUR=1, &size) 获取精确字节数
            size := 0
            ComCall(5, pStream, "Int64", 0, "UInt", 1, "UInt64*", &size)
            if (size <= 0)
                throw Error("PNG 输出为空")

            hMem := 0
            if (DllCall("ole32\GetHGlobalFromStream", "Ptr", pStream, "Ptr*", &hMem) != 0 || !hMem)
                throw Error("获取流内存句柄失败")

            pMem := DllCall("GlobalLock", "Ptr", hMem, "Ptr")
            if !pMem
                throw Error("锁定内存流失败")
            try {
                ; CRYPT_STRING_BASE64 (1) | CRYPT_STRING_NOCRLF (0x40000000)
                cch := 0
                DllCall("Crypt32\CryptBinaryToStringW", "Ptr", pMem, "UInt", size
                      , "UInt", 0x40000001, "Ptr", 0, "UInt*", &cch)
                out := Buffer(cch * 2, 0)
                if !DllCall("Crypt32\CryptBinaryToStringW", "Ptr", pMem, "UInt", size
                          , "UInt", 0x40000001, "Ptr", out, "UInt*", &cch)
                    throw OSError()
                return StrGet(out, "UTF-16")
            } finally DllCall("GlobalUnlock", "Ptr", hMem)
        } finally {
            if pStream
                ObjRelease(pStream)
            if IsObject(scaled)
                Gdip.FreeLayered(scaled)
        }
    }

    ParseResponse(json) {
        if !RegExMatch(json, '"code"\s*:\s*(\d+)', &cm)
            throw Error("RapidOCR-json 返回格式异常")
        code := Integer(cm[1])
        if (code = 101)
            return ""
        if (code != 100)
            throw Error("RapidOCR-json 错误码 " code)

        out := ""
        pos := 1
        while RegExMatch(json, '"text"\s*:\s*"((?:\\.|[^"\\])*)"', &m, pos) {
            t := this.UnescapeJson(m[1])
            if (t != "")
                out .= (out = "" ? "" : "`n") t
            pos := m.Pos + m.Len
        }
        return Trim(out, " `t`r`n")
    }

    UnescapeJson(s) {
        if !InStr(s, "\")
            return s
        out := ""
        i := 1
        len := StrLen(s)
        while (i <= len) {
            ch := SubStr(s, i, 1)
            if (ch != "\" || i = len) {
                out .= ch
                i += 1
                continue
            }
            nxt := SubStr(s, i + 1, 1)
            switch nxt {
                case '"': out .= '"'
                case "\": out .= "\"
                case "/": out .= "/"
                case "b": out .= "`b"
                case "f": out .= "`f"
                case "n": out .= "`n"
                case "r": out .= "`r"
                case "t": out .= "`t"
                case "u":
                    if (i + 5 <= len) {
                        code := Integer("0x" SubStr(s, i + 2, 4))
                        ; 处理 UTF-16 代理对 (如 emoji)
                        if (code >= 0xD800 && code <= 0xDBFF && i + 11 <= len && SubStr(s, i + 6, 2) = "\u") {
                            low := Integer("0x" SubStr(s, i + 8, 4))
                            if (low >= 0xDC00 && low <= 0xDFFF) {
                                cp := 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                                out .= Chr(cp)
                                i += 12
                                continue
                            }
                        }
                        out .= Chr(code)
                        i += 6
                        continue
                    }
                    out .= "\u"
                default:
                    out .= nxt
            }
            i += 2
        }
        return out
    }
}
