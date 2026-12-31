; ==============================================================================
; lib/Util.ahk - 跨模块共用的小工具
; ==============================================================================

; 统一提示 (优先走现代 GDI+ 浮层 Osd, 禁开或异常时自动回退原生 ToolTip)
ShowTip(text, duration := 2000, accentHex := "") {
    if Config.Osd.enabled {
        try {
            Osd.ShowText(text, duration, accentHex)
            return
        }
    }
    Osd.RaiseOverlays()
    ToolTip text
    SetTimer () => ToolTip(), -duration
}

; 进度条浮层 (亮度 / 音量 / 透明度)
ShowMeter(label, pct, accentHex := "", duration := 1100) {
    if Config.Osd.enabled {
        try {
            Osd.ShowMeter(label, pct, accentHex, duration)
            return
        }
    }
    ShowTip(label ": " Round(pct) "%", duration)
}

; 仅让当前控件直收按键，不切换系统键盘布局，也不改变共享输入法的中英文状态。
UseDirectInput(ctrl) {
    DllCall("imm32\ImmAssociateContext", "Ptr", ctrl.Hwnd, "Ptr", 0, "Ptr")
}

; Ctrl+空格只在搜索框内切换。IACE_DEFAULT 重新关联本线程的默认输入法上下文。
ToggleSearchIme(ctrl) {
    ctx := DllCall("imm32\ImmGetContext", "Ptr", ctrl.Hwnd, "Ptr")
    if ctx {
        DllCall("imm32\ImmReleaseContext", "Ptr", ctrl.Hwnd, "Ptr", ctx)
        UseDirectInput(ctrl)
    } else
        DllCall("imm32\ImmAssociateContextEx", "Ptr", ctrl.Hwnd, "Ptr", 0, "UInt", 0x10)
}

; 两点间距离
Distance(x1, y1, x2, y2) {
    return ((x2 - x1) ** 2 + (y2 - y1) ** 2) ** 0.5
}

; 切换窗口: 已激活则最小化, 存在则激活, 否则启动
ToggleOrRun(targetWin, targetExe) {
    Send "{LWin up}"        ; 防止 Win 键卡住导致后续按键变成系统快捷键
    if WinActive(targetWin)
        WinMinimize(targetWin)
    else if WinExist(targetWin)
        WinActivate(targetWin)
    else
        try Run(targetExe)
}

; 各模块共享脚本窗口的注册，分别管理自己的消息回调。
ShellEventMessage() {
    static msg := 0
    if !msg {
        id := DllCall("RegisterWindowMessage", "Str", "SHELLHOOK", "UInt")
        if id && DllCall("RegisterShellHookWindow", "Ptr", A_ScriptHwnd) {
            msg := id
            OnExit((*) => (DllCall("DeregisterShellHookWindow", "Ptr", A_ScriptHwnd), 0))
        }
    }
    return msg
}
