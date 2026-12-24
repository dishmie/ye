; ==============================================================================
; ye.ahk - 入口
;
; 只负责: 提权 -> 加载模块 -> 按 config.ahk 的开关启动。
; 业务逻辑一律在 modules/ 下, 这里不写任何热键。
;
; 目录结构:
;   ye.ahk              入口 (本文件)
;   config.ahk          模块开关 + 全部可调参数
;   lib/Util.ahk        跨模块共用函数
;   lib/Gdip.ahk        最小化 GDI+ 封装
;   modules/*.ahk       各功能模块, 每个暴露一个 static Start()
;
; 托盘热键:
;   Ctrl+Alt+R          重新加载脚本
; ==============================================================================

#Requires AutoHotkey v2.0
#SingleInstance Force
#UseHook True

; --- 自动提权 (必须最先执行, 否则热键对管理员窗口无效) ---
if !A_IsAdmin {
    try Run '*RunAs "' A_ScriptFullPath '"'
    ExitApp
}

InstallKeybdHook
DllCall("SetThreadDpiAwarenessContext", "ptr", -3, "ptr")
SendMode "Input"
SetWorkingDir A_ScriptDir

#Include config.ahk

; --- 热键速率告警阈值 (必须在注册热键之前设置) ---
; 滚轮倾斜类鼠标会连续发大量事件, 正常操作就会撞到默认的 70/2000ms 而弹窗。
; 阈值在 config.ahk 里调。
A_HotkeyInterval        := Config.HotkeyRate.interval
A_MaxHotkeysPerInterval := Config.HotkeyRate.maxPerInterval

#Include lib\Gdip.ahk
#Include lib\IndicatorArt.ahk
#Include lib\Osd.ahk
#Include lib\Util.ahk
#Include lib\Features.ahk
#Include lib\RapidOcr.ahk
#Include modules\Indicator.ahk
#Include modules\Nav.ahk
#Include modules\AppSwitch.ahk
#Include modules\Sms.ahk
#Include modules\RegexGen.ahk
#Include modules\PortCheck.ahk
#Include modules\ShutdownTimer.ahk
#Include modules\SnipOcr.ahk
#Include modules\Layout.ahk
#Include modules\Palette.ahk
#Include modules\Basic.ahk

; --- 托盘 ---
if Config.Paths.trayIcon && FileExist(Config.Paths.trayIcon)
    try TraySetIcon(Config.Paths.trayIcon)
Features.Load()
Features.Bind("Palette.Reload", "^!r", (*) => Reload())

; --- 按开关启动模块 ---
; 名字 -> 类的映射; 加新模块时在这里和 config.ahk 各加一行即可
Registry := Map(
    "Indicator", Indicator,
    "Nav",       Nav,
    "AppSwitch", AppSwitch,
    "Sms",       Sms,
    "RegexGen",  RegexGen,
    "PortCheck",     PortCheck,
    "ShutdownTimer", ShutdownTimer,
    "SnipOcr",       SnipOcr,
    "Layout",        Layout,
    "Palette",       Palette,
    "Basic",         Basic
)

failed := []
for name, cls in Registry {
    if !Config.Modules.Get(name, false)
        continue
    ; 单个模块出错不影响其他模块
    try cls.Start()
    catch as e
        failed.Push(name ": " e.Message)
}

if failed.Length
    ShowTip("以下模块启动失败:`n" . Join(failed, "`n"), 5000)

Join(arr, sep) {
    out := ""
    for i, v in arr
        out .= (i > 1 ? sep : "") v
    return out
}
