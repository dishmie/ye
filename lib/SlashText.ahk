; 三种斜杠转换共用同一套选区和剪贴板处理。
class SlashText {
    static Convert(text, mode) {
        if mode = "/"
            return StrReplace(text, "\", "/")
        if mode = "\"
            return StrReplace(text, "/", "\")
        out := ""
        loop parse text
            out .= A_LoopField = "/" ? "\" : A_LoopField = "\" ? "/" : A_LoopField
        return out
    }

    static Run(mode) {
        static busy := false
        if busy
            return
        busy := true
        try {
            hwnd := WinExist("A")
            focus := hwnd ? ControlGetFocus(hwnd) : 0
            ; 标准输入框可直接读写选区，完全不占用剪贴板。
            if focus && WinGetClass(focus) = "Edit" {
                selected := EditGetSelectedText(focus)
                if selected != "" {
                    converted := this.Convert(selected, mode)
                    if converted != selected {
                        start := Buffer(4), finish := Buffer(4)
                        SendMessage(0xB0, start.Ptr, finish.Ptr, focus) ; EM_GETSEL
                        EditPaste(converted, focus)
                        SendMessage(0xB1, NumGet(start, "UInt"), NumGet(finish, "UInt"), focus)
                    }
                    return
                }
            } else if hwnd && this.ProcessSelection(hwnd, focus, mode)
                return

            if !this.HasText() {
                ShowTip("剪贴板没有可转换的文本", 1300)
                return
            }
            original := A_Clipboard
            converted := this.Convert(original, mode)
            if converted == original {
                ShowTip("剪贴板文本无需转换", 1200)
                return
            }
            A_Clipboard := converted
            ShowTip("已转换剪贴板中的斜杠", 1200)
        } catch as e
            ShowTip("斜杠转换失败：" e.Message, 2000, "FF4D4F")
        finally
            busy := false
    }

    static HasText() {
        ; 文件列表也能读成路径，不能把复制的文件替换成纯文本。
        return !DllCall("IsClipboardFormatAvailable", "UInt", 15)  ; CF_HDROP
            && DllCall("IsClipboardFormatAvailable", "UInt", 13)   ; CF_UNICODETEXT
    }

    ; UI Automation 能区分插入光标和非空选区，避免编辑器无选区时 Ctrl+C 复制整行。
    ; 不提供 TextPattern 的应用返回 -1，交给复制探测。
    static SelectionState(&selectedRange) {
        try {
            static uia := ComObject("{FF48DBA4-60EF-4201-AA87-54103EEF594E}", "{30CBE57D-D9D0-452A-AB13-7AC5AC4825EE}")
            ComCall(8, uia, "Ptr*", &ptr := 0) ; GetFocusedElement
            element := ComValue(13, ptr)
            ComCall(16, element, "Int", 10014, "Ptr*", &ptr := 0) ; TextPattern
            if !ptr
                return -1
            pattern := ComValue(13, ptr)
            ComCall(5, pattern, "Ptr*", &ptr := 0) ; GetSelection
            ranges := ComValue(13, ptr)
            ComCall(3, ranges, "Int*", &count := 0)
            loop count {
                ComCall(4, ranges, "Int", A_Index - 1, "Ptr*", &ptr := 0)
                range := ComValue(13, ptr)
                ComCall(5, range, "Int", 0, "Ptr", ptr, "Int", 1, "Int*", &diff := 0) ; CompareEndpoints
                if diff {
                    selectedRange := range
                    return 1
                }
            }
            return 0
        }
        return -1
    }

    ; VS Code 的 UIA 可能把非空选区报告为光标。复制时编辑器会明确标注是否自动复制了整行。
    static CodeSelectionState() {
        static fmt := DllCall("RegisterClipboardFormatW", "Str", "Chromium Web Custom MIME Data Format", "UInt")
        if !fmt || !DllCall("OpenClipboard", "Ptr", A_ScriptHwnd)
            return -1
        try {
            handle := DllCall("GetClipboardData", "UInt", fmt, "Ptr")
            if !handle
                return -1
            ptr := DllCall("GlobalLock", "Ptr", handle, "Ptr")
            if !ptr
                return -1
            try return this.CodeMetadata(ptr, DllCall("GlobalSize", "Ptr", handle, "UPtr"))
            finally DllCall("GlobalUnlock", "Ptr", handle)
        } finally DllCall("CloseClipboard")
    }

    static CodeMetadata(ptr, bytes) {
        ; Chromium 把多个 UTF-16 字段和二进制长度写在一起，逐段跳过空字符。
        limit := Min(bytes // 2, 8192)
        pos := 0
        while pos < limit {
            part := StrGet(ptr + 2 * pos, limit - pos, "UTF-16")
            if RegExMatch(part, '"isFromEmptySelection"\s*:\s*(true|false)', &m)
                return m[1] = "true" ? 0 : 1
            pos += StrLen(part) + 1
        }
        return -1
    }

    static CursorSteps(text) {
        ; CRLF、组合字符和代理对各算一次光标移动。
        RegExReplace(StrReplace(text, "`r`n", "`n"), "\X", "", &steps)
        return steps
    }

    static ProcessSelection(hwnd, focus, mode) {
        isCode := RegExMatch(WinGetProcessName(hwnd), "i)^Code( - Insiders)?\.exe$")
        state := isCode ? -1 : this.SelectionState(&selectedRange)
        if state = 0
            return false
        ; 终端选区不可原地编辑。直接读取并复制结果，避免 Ctrl+C 中断进程。
        if RegExMatch(WinGetClass(hwnd), "i)^(ConsoleWindowClass|CASCADIA_HOSTING_WINDOW_CLASS|mintty|PuTTY)$") {
            if state = -1
                return false
            ComCall(12, selectedRange, "Int", -1, "Ptr*", &ptr := 0) ; GetText
            try text := ptr ? StrGet(ptr) : ""
            finally DllCall("oleaut32\SysFreeString", "Ptr", ptr)
            if text != "" {
                A_Clipboard := this.Convert(text, mode)
                ShowTip("已复制转换后的终端选区", 1200)
            }
            return true
        }
        if !WinActive(hwnd) || ControlGetFocus(hwnd) != focus
            return true
        saved := ClipboardAll()
        pasteSeq := 0
        try {
            A_Clipboard := ""
            ; VS Code 支持 Ctrl+Insert 复制，也避免 Ctrl+C 中断集成终端。
            Send(isCode ? "^{Insert}" : "^c")
            if !ClipWait(isCode ? 0.8 : 0.4) || !this.HasText() {
                if state = 1
                    ShowTip("未能复制选中文本", 1300)
                return state = 1
            }
            text := A_Clipboard
            if isCode {
                state := this.CodeSelectionState()
                if state = 0
                    return false
            }
            ; 不支持 UIA 的代码编辑器可能自动复制光标所在行，不能再粘贴到光标处。
            if state = -1 && RegExMatch(text, "^[^\r\n]*\R\z")
                return false
            result := this.Convert(text, mode)
            if result != text && WinActive(hwnd) && ControlGetFocus(hwnd) = focus {
                A_Clipboard := result
                pasteSeq := DllCall("GetClipboardSequenceNumber", "UInt")
                Send "^v"
                Sleep 150
                if WinActive(hwnd) && ControlGetFocus(hwnd) = focus
                    && DllCall("GetClipboardSequenceNumber", "UInt") = pasteSeq {
                    steps := this.CursorSteps(result)
                    if steps {
                        SetKeyDelay(-1)
                        SendInput("+{Left " steps "}")
                    }
                }
            }
            return true
        } finally {
            ; 粘贴等待期间用户若又复制了内容，保留新内容。
            if !pasteSeq || DllCall("GetClipboardSequenceNumber", "UInt") = pasteSeq
                A_Clipboard := saved
        }
    }
}
