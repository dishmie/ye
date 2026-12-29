#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Warn VarUnset, Off
#Include ..\config.ahk
#Include ..\lib\Gdip.ahk
#Include ..\lib\Osd.ahk
#Include ..\lib\Util.ahk
#Include ..\modules\Indicator.ahk

; 只置顶测试自己的窗口，不注册热键、不改用户设置。
Check(ok, label) {
    if !ok
        throw Error(label)
}

ZIndex(hwnd) {
    for i, id in WinGetList()
        if id = hwnd
            return i
    throw Error("窗口不可见",, hwnd)
}

try {
    Indicator.gui := Gui("+AlwaysOnTop -Caption +ToolWindow +Disabled +E0x20 +E0x80000 +E0x8000000")
    Indicator.gui.Show("NA x0 y0 w1 h1")
    target := Gui("-Caption +ToolWindow")
    target.Show("NA x0 y0 w1 h1")
    focus := WinExist("A")
    loop 2 {
        WinSetAlwaysOnTop(1, target.Hwnd)
        ShowTip("已置顶", 300)
        Check(ZIndex(Indicator.gui.Hwnd) < ZIndex(target.Hwnd), "状态栏被遮挡")
        Check(ZIndex(Osd.gui.Hwnd) < ZIndex(Indicator.gui.Hwnd), "提示被遮挡")
        Check(WinActive(focus), "浮层抢占焦点")
        WinSetAlwaysOnTop(0, target.Hwnd)
    }
    Indicator.WatchActivation()
    Osd.Hide()
    WinSetAlwaysOnTop(1, target.Hwnd)
    PostMessage(DllCall("RegisterWindowMessage", "Str", "SHELLHOOK", "UInt"), 0x8004, target.Hwnd, , A_ScriptHwnd)
    Sleep 100
    Check(ZIndex(Indicator.gui.Hwnd) < ZIndex(target.Hwnd), "切回置顶窗口后状态栏被遮挡")
    Check(!DllCall("IsWindowVisible", "Ptr", Osd.gui.Hwnd), "过期提示被重新显示")
    Indicator.gui.Hide()
    WinSetAlwaysOnTop(1, target.Hwnd)
    ShowMeter("测试", 50, , 300)
    Check(!DllCall("IsWindowVisible", "Ptr", Indicator.gui.Hwnd), "隐藏状态栏被重新显示")
    Check(ZIndex(Osd.gui.Hwnd) < ZIndex(target.Hwnd), "进度条被遮挡")
    Sleep 700
    Check(!DllCall("IsWindowVisible", "Ptr", Osd.gui.Hwnd), "提示未正常淡出")
    FileAppend("PASS OverlayOrder`n", "*")
    ExitApp 0
} catch as err {
    FileAppend(err.Message " " err.Stack "`n", "**")
    ExitApp 1
}
