; ==============================================================================
; ye.ahk - AutoHotkey v2 版 (整合 F13 导航与所有业务功能)
;
; F13 导航块采用 "Caps 期间吞掉 Alt" 方案, 解决 Barrier 转发时的三个问题:
;   1. Caps+Alt+hjkl 被当作 Alt+方向键 (无法选中文本)
;   2. Alt 空敲激活 Windows 菜单栏
;   3. 掩码键方案的副作用 (vk07 不被转发 / LCtrl 串成 Ctrl+Alt)
; 原理见下方 "F13 导航控制核心" 一节的注释。
; ==============================================================================

#Requires AutoHotkey v2.0
#SingleInstance Force
#UseHook True

; --- 1. 自动提权 ---
if !A_IsAdmin {
    try Run '*RunAs "' A_ScriptFullPath '"'
    ExitApp
}

InstallKeybdHook
DllCall("SetThreadDpiAwarenessContext", "ptr", -3, "ptr")
SendMode "Input"

TraySetIcon("d:\yangbalu\ico\eden\ye.ico")


; --- 状态灯初始化 ---
; 左上四分之一圆指示灯: Life=苍绿 / Work=琥珀橙, 两色在深浅背景上都可见
IndicatorSize := 30
ColorLife := "39C5BB"    ; 苍绿 (初音色)
ColorWork := "FF6B35"    ; 琥珀橙, 与苍绿在色相环上接近对角, 一眼可辨

; 用工作区(不含任务栏)的下边界定位, 灯正好嵌在任务栏上方的右下角。
; 直接读系统值而非硬编码任务栏高度, 可自适应 DPI / 任务栏尺寸 / 任务栏位置。
MonitorGetWorkArea(, &waLeft, &waTop, &waRight, &waBottom)
IndicatorX := waRight  - IndicatorSize   ; 完全贴右边缘
IndicatorY := waBottom - IndicatorSize   ; 完全贴任务栏上沿

; E0x20      = WS_EX_TRANSPARENT  鼠标穿透
; E0x80      = WS_EX_TOOLWINDOW   不进 Alt+Tab
; E0x8000000 = WS_EX_NOACTIVATE   不参与激活竞争 (防止被 Win+D / 切窗口顶掉)
ModeIndicator := Gui("+AlwaysOnTop -Caption +ToolWindow +Disabled +E0x20 +E0x8000000")
ModeIndicator.BackColor := ColorLife
ModeIndicator.Show("x" IndicatorX " y" IndicatorY " w" IndicatorSize " h" IndicatorSize " NoActivate")
SetIndicatorStyle(ColorLife)

; 裁成左上四分之一圆(扇形圆心在左上角), 并设置整体半透明
SetIndicatorStyle(color) {
    global ModeIndicator, IndicatorSize
    ModeIndicator.BackColor := color
    ; 画一个 2 倍直径的椭圆, 圆心落在窗口左上角 (0,0):
    ; 与窗口矩形 (0,0)-(Size,Size) 相交后只剩左上象限,
    ; 该象限的圆弧凸向右下 —— 即直角在左上, 圆弧朝屏幕内侧。
    D := IndicatorSize + 1
    hRgn := DllCall("CreateEllipticRgn", "Int", 0, "Int", 0
                  , "Int", D * 2, "Int", D * 2, "Ptr")
    DllCall("SetWindowRgn", "Ptr", ModeIndicator.Hwnd, "Ptr", hRgn, "Int", true)
    ; 半透明, 不喧宾夺主
    WinSetTransparent(200, ModeIndicator.Hwnd)
}

; --- 2. 基础快捷键 (无需 CapsDown 状态) ---
!WheelUp::Send "{WheelLeft}"
!WheelDown::Send "{WheelRight}"
!Backspace::Send "^z"
!y::Send "^y"


!;::Click(2850, 904)
!'::Click(2850, 904)
!u::Send "#x"
!4::Send "!{F4}"

; Hugo 博文快捷键
^+n:: {
    PostName := InputBox("请输入 posts 下的子文件夹名称：", "新建 Hugo 博文")
    if (PostName.Result = "OK" && PostName.Value != "")
        Run 'cmd.exe /c "hugo new posts/' PostName.Value '/index.md && pause"', "D:\emacs-30.1\Org\blog"
}

; 网络修复
^+F8:: {
    BatPath := "D:\yangbalu\cao\shell\fix_wifi.bat"
    try Run '*RunAs "' BatPath '"', , "Hide"
    TrayTip("正在尝试重置 AX211 网卡...", "网络修复", 1)
}

; 正则修复
^!F7:: {
    clipSaved := ClipboardAll()
    A_Clipboard := ""
    Send "^c"
    if !ClipWait(2) {
        A_Clipboard := clipSaved
        return
    }
    txt := A_Clipboard
    needle := "s)(?:\>\s*)?\|``{3,}[^|]*\|-+\|[\s\S]+?``{3,}\|(\w+)[ \t\r\n\>]*(``{3,}\1[\s\S]+?``{3,})\|"
    fixed := RegExReplace(txt, needle, "$2")
    if (fixed != txt) {
        A_Clipboard := fixed
        Send "^v"
        Sleep 150
    }
    A_Clipboard := clipSaved
}

; --- 短信监听与 WLB 模式 (保持原逻辑) ---
Listening := false
LastSms := ""

^!F9::FetchSms(true)

^+F9:: {
    global Listening
    Listening := !Listening
    if (Listening) {
        ShowCustomToolTip("短信监听已开启，监控中...", 2000)
        SetTimer(WatchSmsTimer, 3000)
    } else {
        SetTimer(WatchSmsTimer, 0)
        ShowCustomToolTip("短信监听已关闭", 2000)
    }
}

WatchSmsTimer() {
    FetchSms(false)
}

FetchSms(IsManual) {
    global LastSms
    tempSms := A_Temp "\sms_res.txt"
    q := Chr(39)   ; 单引号, 供内层 PowerShell 包裹路径
    psCmd := 'powershell -WindowStyle Hidden -Command "adb shell content query --uri content://sms/inbox --projection body | Select-Object -First 1 > ' q tempSms q '"'
    RunWait psCmd, , "Hide"
    if FileExist(tempSms) {
        currentSms := FileRead(tempSms)
        FileDelete tempSms
        if (!IsManual && currentSms == LastSms)
            return
        foundCode := ""
        if RegExMatch(currentSms, "\b\d{6}\b", &m)
            foundCode := m[0]
        else if RegExMatch(currentSms, "i)(验证码|码|code|验证).*?(\d{4,5})", &m)
            foundCode := m[2]
        if (foundCode != "") {
            A_Clipboard := foundCode
            LastSms := currentSms
            ShowCustomToolTip("验证码已复制: " foundCode, 3000)
        } else if (IsManual) {
            ShowCustomToolTip("获取失败: 未能识别验证码", 2000)
        }
    }
}

currentMode := "life"

^!F11:: {
    global currentMode
    if (currentMode = "work") {
        currentMode := "life"
        SetIndicatorStyle(ColorLife)
        ShowCustomToolTip("模式: Life  ", 1500)
    } else {
        currentMode := "work"
        SetIndicatorStyle(ColorWork)
        ShowCustomToolTip("模式: Work  ", 1500)
    }
}

$#2:: {
    if (currentMode = "work")
        ToggleOrRun("ahk_exe Code.exe", A_Desktop "\Code.lnk")
    else
        ToggleOrRun("ahk_exe EmEditor.exe", A_Desktop "\EmEditor.lnk")
}

; --- 快捷键：Win + 3 ---
$#3:: {
    if (currentMode = "work")
        ToggleOrRun("ahk_exe idea64.exe", A_Desktop "\idea.lnk")
    else
        ToggleOrRun("ahk_exe emacs.exe", A_Desktop "\emacs.lnk")
}


ToggleOrRun(TargetWin, TargetExe) {
    Send "{LWin up}"
    if WinActive(TargetWin)
        WinMinimize(TargetWin)
    else if WinExist(TargetWin)
        WinActivate(TargetWin)
    else
        try Run(TargetExe)
}

; 正则生成器
!+r:: {
    static regexGui := ""
    if IsObject(regexGui) {
        try regexGui.Destroy()
        regexGui := ""
    }

    regexGui := Gui("+AlwaysOnTop -MinimizeBox -MaximizeBox", "正则生成器")
    regexGui.SetFont("s10", "Microsoft YaHei")
    regexGui.Add("Text", , "请粘贴内容 (空格/逗号/换行分隔):")
    edtInput := regexGui.Add("Edit", "vUserInput w400 r5")
    radAnd := regexGui.Add("Radio", "vLogicType Checked", "逻辑：同时包含 (AND) -> (?=.*A)(?=.*B)")
    regexGui.Add("Radio", , "逻辑：任意匹配 (OR)  -> (A|B|C)")
    regexGui.Add("Button", "w160 Default", "生成  (Ctrl+Enter)").OnEvent("Click", SubmitGen)
    regexGui.OnEvent("Escape", (*) => CleanUp())
    regexGui.OnEvent("Close",  (*) => CleanUp())
    regexGui.Show()

    ; Ctrl+Enter 仅在本窗口激活时生效
    HotIfWinActive("正则生成器 ahk_class AutoHotkeyGUI")
    Hotkey "^Enter", SubmitGen, "On"
    HotIf()

    SubmitGen(*) {
        saved := regexGui.Submit(false)
        if (saved.UserInput = "")
            return
        s := saved.UserInput
        s := StrReplace(s, "`r`n", " ")
        s := StrReplace(s, "`n", " ")
        s := StrReplace(s, "`r", " ")
        s := StrReplace(s, A_Tab, " ")
        s := StrReplace(s, ",", " ")
        s := RegExReplace(s, "\s+", " ")
        s := Trim(s)

        FinalRegex := ""
        if (saved.LogicType = 1) {
            FinalRegex := "^"
            Loop Parse s, A_Space
                if (A_LoopField != "")
                    FinalRegex .= "(?=.*" A_LoopField ")"
            FinalRegex .= ".+$"
        } else {
            FinalRegex := "(" StrReplace(s, " ", "|") ")"
        }

        A_Clipboard := FinalRegex
        ToolTip "正则已生成并复制!`n------------------`n" FinalRegex
        SetTimer () => ToolTip(), -2000
        CleanUp()
    }

    CleanUp(*) {
        HotIfWinActive("正则生成器 ahk_class AutoHotkeyGUI")
        try Hotkey "^Enter", "Off"
        HotIf()
        try regexGui.Destroy()
        regexGui := ""
    }
}

; ==============================================================================
; F13 导航控制核心 (原 CapsLock 逻辑)
;
; == 为什么不用 <!j 这种写法 ==
; 原版 <!j::Send "+{down}" 在本机直接操作时正常, 但经 Barrier 从主机操作客户端时
; 匹配失败 -> 落到裸 j::Send "{down}", 而此时 Alt 仍按着, Barrier 把 Alt 一并转发
; -> 客户端收到 Alt+Down, 表现为光标移动而非选中文本。
;
; == 为什么不能"放掉 Alt 再补回来" ==
; 试过 {LAlt up} -> 发送 -> {LAlt down}, 并用掩码键填补 Alt 空敲窗口:
;   无掩码       -> Alt 空敲激活 Windows 菜单栏
;   掩码 vk07    -> Barrier 不转发未定义虚拟键, 客户端侧空窗仍在, 照样跳菜单
;   掩码 LCtrl   -> Barrier 会转发, 但与按住的 Alt 组成 Ctrl+Alt, 串成方向键操作
; 只要 Alt 还在 OS 层被按着, 这个矛盾无解。
;
; == 当前方案: Caps 期间吞掉 Alt ==
; #HotIf CapsDown 块内 *LAlt:: 不带 ~, Alt 不放行给 OS
;   -> Barrier 学不到 Alt 状态, 不会同步给客户端
;   -> AHK 用 AltHeld 自行记账, 发送时只发干净的 +{Down}
;   -> 无需掩码, 无需重按, 无菜单栏, 无 Alt+方向键
; 代价: Caps 按住期间 Alt 被吞, 此时 Alt+Tab 等系统组合键不可用;
;       松开 Caps 后 Alt 一切如常。
; ==============================================================================

CapsDown := false
AltHeld  := false     ; Caps 期间 Alt 的唯一真相来源 (OS 层已被吞掉)
AltSide  := "L"
CtrlHeld := false

*F13:: {
    global CapsDown, AltHeld
    CapsDown := true
    KeyWait "F13"
    CapsDown := false
    AltHeld  := false        ; 松开 Caps 时清账, 避免状态残留
    if (A_PriorKey = "F13")
        SetCapsLockState(GetKeyState("CapsLock", "T") ? "Off" : "On")
}

#HotIf CapsDown

; --- Alt 吞噬 (注意: 没有 ~, 这是整个方案的关键) ---
*LAlt:: {
    global AltHeld, AltSide
    AltHeld := true
    AltSide := "L"
}
*LAlt up::AltHeld := false
*RAlt:: {
    global AltHeld, AltSide
    AltHeld := true
    AltSide := "R"
}
*RAlt up::AltHeld := false

; --- 1. 导航 (裸键移动 / Alt 选中 / Ctrl 跳词 / Ctrl+Alt 逐词选中) ---
; 四种组合统一由 Nav() 在运行时判定, 不再依赖 <! ^ 等前缀匹配
*k::Nav("Up")
*j::Nav("Down")
*h::Nav("Left")
*l::Nav("Right")
*0::Nav("Home")
*4::Nav("End")
*g::NavG()

; --- 2. 鼠标与辅助宏 ---
; 按一下 f/e = 单击鼠标左/右键
f::Click "Left"
e::Click "Right"

v:: {
    MouseGetPos &xpos, &ypos
    Loop {
        Click
        MouseGetPos &xpos2, &ypos2
        if (calcDistance(xpos, ypos, xpos2, ypos2) > 50)
            break
        Sleep clickInterval
    }
}

clickInterval := 50   ; 连点默认间隔(ms)

m:: {
    global clickInterval
    res := InputBox("", "鼠标点击间隔(ms)", "w210 h120")
    if (res.Result = "OK" && IsNumber(res.Value) && res.Value > 9)
        clickInterval := res.Value + 0
}

r::MouseMove(A_ScreenWidth / 2, A_ScreenHeight / 2)
.::SendInput A_YYYY "/" A_MM "/" A_DD
i::SendInput A_Hour ":" A_Min ":" A_Sec

; --- 3. 复制粘贴 ---
y::Send "^c"
p::Send "^v"

#HotIf

; --- Ctrl 自跟踪 (Ctrl 无菜单副作用, 保持 ~ 放行) ---
~*LCtrl::CtrlHeld := true
~*LCtrl up:: {
    global CtrlHeld
    if !GetKeyState("RCtrl")
        CtrlHeld := false
}
~*RCtrl::CtrlHeld := true
~*RCtrl up:: {
    global CtrlHeld
    if !GetKeyState("LCtrl")
        CtrlHeld := false
}

; Caps 之外误留的 Alt 状态兜底清理
; (例: 先按 Alt 再按 Caps, 然后先松 Caps 再松 Alt)
~*LAlt up:: {
    global AltHeld
    if !CapsDown
        AltHeld := false
}
~*RAlt up:: {
    global AltHeld
    if !CapsDown
        AltHeld := false
}


; --- 导航核心 ---
Nav(key) {
    ; Alt 已被吞, OS 层读不到, AltHeld 就是唯一依据
    alt  := AltHeld
    ctrl := GetKeyState("LCtrl") || GetKeyState("RCtrl") || CtrlHeld

    ; 裸键={Down}  Alt=+{Down}  Ctrl=^{Down}  Ctrl+Alt=^+{Down}
    mods := (ctrl ? "^" : "") (alt ? "+" : "")

    SendInput mods "{" key "}"
}

; g = 到文末, gg (300ms 内双击) = 到文首; 配合 Alt 则为选中
NavG() {
    static lastG := 0
    alt := AltHeld
    dbl := (A_TickCount - lastG < 300)
    lastG := A_TickCount

    SendInput (alt ? "+" : "") (dbl ? "^{Home}" : "^{End}")
}


calcDistance(x1, y1, x2, y2) {
    return ((x2 - x1) ** 2 + (y2 - y1) ** 2) ** 0.5
}


; --- 统一的 ToolTip 显示函数 ---
ShowCustomToolTip(text, duration) {
    ToolTip text
    SetTimer () => ToolTip(), -duration
}
