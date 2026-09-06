; ==============================================================================
; lib/Util.ahk - 跨模块共用的小工具
; ==============================================================================

; 统一的 ToolTip 提示 (自动消失)
ShowTip(text, duration := 2000) {
    ToolTip text
    SetTimer () => ToolTip(), -duration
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
