; ==============================================================================
; modules/Nav.ahk - F13 导航块 (原 CapsLock 逻辑)
;
; == 为什么不用 <!j 这种写法 ==
; 原版 <!j::Send "+{Down}" 在本机直接操作时正常, 但经 Barrier 从主机操作客户端时
; 匹配失败 -> 落到裸 j::Send "{Down}", 而此时 Alt 仍按着, Barrier 把 Alt 一并转发
; -> 客户端收到 Alt+Down, 表现为光标移动而非选中文本。
;
; == 为什么不能"放掉 Alt 再补回来" ==
; 试过 {LAlt up} -> 发送 -> {LAlt down}, 并用掩码键填补 Alt 空敲窗口:
;   无掩码       -> Alt 空敲激活 Windows 菜单栏
;   掩码 vk07    -> Barrier 不转发未定义虚拟键, 客户端侧空窗仍在, 照样跳菜单
;   掩码 LCtrl   -> Barrier 会转发, 但与按住的 Alt 组成 Ctrl+Alt, 串成方向键操作
; 只要 Alt 还在 OS 层被按着, 这个矛盾无解。
;
; == 当前方案: F13 期间吞掉 Alt ==
; #HotIf 块内 *LAlt:: 不带 ~, Alt 不放行给 OS
;   -> Barrier 学不到 Alt 状态, 不会同步给客户端
;   -> 用 Nav.altHeld 自行记账, 发送时只发干净的 +{Down}
;   -> 无需掩码, 无需重按, 无菜单栏, 无 Alt+方向键
; 代价: F13 按住期间 Alt 被吞, 此时 Alt+Tab 等系统组合键不可用;
;       松开 F13 后 Alt 一切如常。
;
; 热键 (均需按住 F13):
;   hjkl / 0 / 4 / g   导航    (叠加 Alt=选中, Ctrl=按词跳)
;   Alt+o              打开布局管理
;   f / e              鼠标左 / 右键单击
;   v                  连点 (移动鼠标即停)
;   m                  设置连点间隔
;   r                  鼠标归中
;   , / .              上一标签 / 下一标签，叠加 Alt 插入时间 / 日期
;   y / p              复制 / 粘贴
;   Alt+/ 或 \ 或 i    选区优先，否则转换剪贴板的斜杠方向
;   t                  置顶 / 取消置顶当前窗口
;   Alt+滚轮 / Alt+中键 调节当前窗口透明度 / 还原 100%
;   ; / '              降低 / 提高屏幕亮度 (内置屏 WMI + 外接屏 DDC/CI)
;   [ / ]              降低 / 提高系统音量
;   s                  Windows 自带截图 (Win+Shift+S)
;   q                  切换麦克风静音 (系统默认录音设备)
;   a                  切换防休眠 (保持亮屏)
;   x                  双击强杀当前窗口进程 (支持卡死未响应窗口)
; ==============================================================================

class Nav {
    static tapMenuLabel := "单键大写"
    static capsDown := false
    static capsUsed := false
    static slashKey := ""
    static pressedAt := 0
    static altHeld := 0          ; 被拦截的 Alt，左键为 1，右键为 2
    static clickInterval := 0
    static lastG := 0
    static awake := false
    static wmi   := ""
    static lastKillPid  := 0
    static lastKillTick := 0

    static ProtectedProcesses := Map(
        "explorer.exe", true,
        "dwm.exe", true,
        "csrss.exe", true,
        "winlogon.exe", true,
        "lsass.exe", true,
        "services.exe", true,
        "smss.exe", true,
        "svchost.exe", true,
        "searchhost.exe", true,
        "startmenuexperiencehost.exe", true,
        "shellexperiencehost.exe", true,
        "lockapp.exe", true
    )

    static Start() {
        this.clickInterval := Config.Nav.clickInterval

        Hotkey "*F13",    (*) => this.PressF13()
        Hotkey "*F13 up", (*) => this.ReleaseF13()

        ; 先按 Alt 再按 F13 时，系统已收到 Alt 按下，须让松开事件也通过。
        HotIf (*) => Nav.capsDown
        Hotkey "*LAlt",    (*) => this.SetAlt(1, true)
        Hotkey "*RAlt",    (*) => this.SetAlt(2, true)
        HotIf (*) => Nav.altHeld & 1
        Hotkey "*LAlt up", (*) => this.SetAlt(1, false)
        HotIf (*) => Nav.altHeld & 2
        Hotkey "*RAlt up", (*) => this.SetAlt(2, false)

        ; 没有 Alt 时滚轮和中键保持原功能，但仍算组合操作。
        HotIf (*) => Nav.capsDown && !Nav.HasAltChord()
        for key in ["WheelUp", "WheelDown", "MButton"]
            Hotkey "~" key, (*) => Nav.capsUsed := true
        HotIf()

        held := (*) => Nav.capsDown
        for key, dir in Map("k","Up", "j","Down", "h","Left", "l","Right"
                          , "0","Home", "4","End")
            Features.Bind("Nav.Move", "*" key, this.MoveHandler(dir), held)
        Features.Bind("Nav.Jump", "*g", (*) => this.MoveG(), held)

        ; 鼠标
        Features.Bind("Nav.LeftClick", "f", (*) => Click("Left"), held)
        Features.Bind("Nav.RightClick", "e", (*) => Click("Right"), held)
        Features.Bind("Nav.AutoClick", "v", (*) => this.AutoClick(), held)
        Features.Bind("Nav.Interval", "m", (*) => this.SetClickInterval(), held)
        Features.Bind("Nav.Center", "r", (*) => MouseMove(A_ScreenWidth / 2, A_ScreenHeight / 2), held)

        ; 文本
        tabs := (*) => Nav.capsDown && !Nav.HasAltChord()
        Features.Bind("Nav.Tabs", ",", (*) => Send("^+{Tab}"), tabs)
        Features.Bind("Nav.Tabs", ".", (*) => Send("^{Tab}"), tabs)
        Features.Bind("Nav.Copy", "y", (*) => Send("^c"), held)
        Features.Bind("Nav.Paste", "p", (*) => Send("^v"), held)

        ; 窗口 & 系统
        Features.Bind("Nav.Top", "t", (*) => this.ToggleAlwaysOnTop(), held)
        Features.Bind("Nav.Brightness", ";", (*) => this.AdjustBrightness(-Config.Nav.brightnessStep), held)
        Features.Bind("Nav.Brightness", "'", (*) => this.AdjustBrightness(Config.Nav.brightnessStep), held)
        Features.Bind("Nav.Volume", "[", (*) => this.AdjustVolume(-Config.Nav.volumeStep), held)
        Features.Bind("Nav.Volume", "]", (*) => this.AdjustVolume(Config.Nav.volumeStep), held)
        Features.Bind("Nav.Clip", "s", (*) => this.ScreenClip(), held)
        Features.Bind("Nav.Mic", "q", (*) => this.ToggleMicMute(), held)
        Features.Bind("Nav.Awake", "a", (*) => this.ToggleAwake(), held)
        Features.Bind("Nav.Kill", "x", (*) => this.KillActiveWindow(), held)

        ; F13 先按时 Alt 已被吞，Alt 先按时匹配 ! 前缀。
        chord := (*) => Nav.HasAltChord()
        for prefix in ["", "!"] {
            Features.Bind("Nav.Date", prefix ".", (*) => SendText(FormatTime(, "yyyy/MM/dd")), chord)
            Features.Bind("Nav.Time", prefix ",", (*) => SendText(FormatTime(, "HH:mm:ss")), chord)
            Features.Bind("Nav.Alpha", prefix "WheelUp", (*) => this.AdjustAlpha(Config.Nav.alphaStep), chord)
            Features.Bind("Nav.Alpha", prefix "WheelDown", (*) => this.AdjustAlpha(-Config.Nav.alphaStep), chord)
            Features.Bind("Nav.ResetAlpha", prefix "MButton", (*) => this.ResetAlpha(), chord)
        }

        ; 连发按下事件只转换一次，避免替换选区后又改到剪贴板。
        for key, id in Map("/", "Nav.Slash", "\", "Nav.Backslash", "i", "Nav.InvertSlash") {
            action := ObjBindMethod(this, "ConvertSlash", key)
            Features.Bind(id, key, action, chord)
            Features.Bind(id, "!" key, action, chord)
            Features.Bind(id, "~*" key " up", (*) => Nav.slashKey := "", ObjBindMethod(this, "IsSlashHeld", key))
        }

        this.InitTapMenu()
        this.RestoreState()
    }

    static InitTapMenu() {
        A_TrayMenu.Insert("1&", this.tapMenuLabel, (*) => this.ToggleTap())
        A_TrayMenu.Insert("2&")
        this.SyncTapMenu()
    }

    static SyncTapMenu() {
        if Features.Enabled("Nav.Tap")
            A_TrayMenu.Check(this.tapMenuLabel)
        else
            A_TrayMenu.Uncheck(this.tapMenuLabel)
    }

    static ToggleTap() {
        try Features.Toggle("Nav.Tap")
        catch as e
            ShowTip("单键大写设置失败：" e.Message, 2500, "FF4D4F")
    }

    static RestoreState() {
        if Features.Enabled("Nav.Awake") && IniRead(Features.path, "Nav", "Awake", "0") = "1"
            this.SetAwake(true, false)
        ; 无物理麦克风时恢复预览态（有麦克风时由 Indicator.SyncMic 同步真实硬件状态）
        if Features.Enabled("Nav.Mic") && this.GetMicMuted() = -1
            && IniRead(Features.path, "Nav", "MicPreview", "0") = "1"
            Indicator.SetStatus("mic", true)
    }

    static PressF13() {
        if this.capsDown     ; 忽略键盘自动重复，不重置计时
            return
        this.pressedAt := A_TickCount
        this.capsUsed := GetKeyState("Alt") || GetKeyState("Ctrl") || GetKeyState("Shift")
                      || GetKeyState("LWin") || GetKeyState("RWin")
        this.capsDown := true
    }

    static ReleaseF13() {
        tap := this.capsDown && !this.capsUsed && A_PriorKey = "F13"
            && (A_TickCount - this.pressedAt <= Config.Nav.tapMs)
        this.capsDown := false
        this.altHeld := 0
        this.slashKey := ""
        if tap && Features.Enabled("Nav.Tap")
            SetCapsLockState(GetKeyState("CapsLock", "T") ? "Off" : "On")
    }

    static SetAlt(mask, down) {
        this.capsUsed := true
        this.altHeld := down ? (this.altHeld | mask) : (this.altHeld & ~mask)
    }

    static HasAltChord() => this.capsDown && (this.altHeld || GetKeyState("Alt"))

    static IsSlashHeld(key, *) => this.slashKey = key

    static ConvertSlash(key, *) {
        if this.slashKey = key
            return
        this.slashKey := key
        this.capsUsed := true
        SlashText.Run(key = "i" ? "invert" : key)
    }

    ; 闭包工厂: 避免在 for 循环里直接捕获变量导致全部指向最后一项
    static MoveHandler(dir) {
        return (*) => this.Move(dir)
    }

    static Move(key) {
        ; 命令面板或布局管理激活且非输入法组合态时, 大写+j/k 直接驱动列表上下选行
        ; (AHK 钩子热键不会捕获本脚本自己 SendInput 发出的 {Up}/{Down}, 因此在这里直连)
        if Palette.IsNavReady() {
            if (key = "Down") {
                Palette.MoveSelection(1)
                return
            }
            if (key = "Up") {
                Palette.MoveSelection(-1)
                return
            }
        }
        if Layout.IsListNavReady() {
            if (key = "Down") {
                Layout.MoveRow(1)
                return
            }
            if (key = "Up") {
                Layout.MoveRow(-1)
                return
            }
        }

        ; Ctrl 始终放行，按系统当前状态判断。
        alt  := this.HasAltChord()
        ctrl := GetKeyState("LCtrl") || GetKeyState("RCtrl")

        ; 裸键={Down}  Alt=+{Down}  Ctrl=^{Down}  Ctrl+Alt=^+{Down}
        mods := (ctrl ? "^" : "") (alt ? "+" : "")
        SendInput mods "{" key "}"
    }

    ; g = 到文末, gg (双击) = 到文首; 配合 Alt 则为选中; 命令面板/布局管理内跳转列表末/首行
    static MoveG() {
        dbl := (A_TickCount - this.lastG < Config.Nav.doubleTapMs)
        this.lastG := dbl ? 0 : A_TickCount
        if Palette.IsNavReady() {
            if (Palette.items.Length > 0)
                Palette.SetSelected(dbl ? 1 : Palette.items.Length)
            return
        }
        if Layout.IsListNavReady() {
            Layout.JumpList(dbl)
            return
        }
        alt := this.HasAltChord()
        SendInput (alt ? "+" : "") (dbl ? "^{Home}" : "^{End}")
    }

    ; 连点: 鼠标移动超过阈值即停
    static AutoClick() {
        MouseGetPos &x0, &y0
        while Features.Enabled("Nav.AutoClick") {
            Click
            MouseGetPos &x1, &y1
            if (Distance(x0, y0, x1, y1) > Config.Nav.clickEscape)
                break
            Sleep this.clickInterval
        }
    }

    static SetClickInterval() {
        res := InputBox("", "鼠标点击间隔(ms)", "w210 h120", this.clickInterval)
        if (res.Result = "OK" && IsNumber(res.Value) && res.Value > 9)
            this.clickInterval := res.Value + 0
    }

    static IsProtectedWindow(hwnd) {
        cls := WinGetClass(hwnd)
        return (cls = "Progman" || cls = "WorkerW"
             || cls = "Shell_TrayWnd" || cls = "Shell_SecondaryTrayWnd")
    }

    ; 置顶 / 取消置顶当前活动窗口
    static ToggleAlwaysOnTop() {
        hwnd := WinExist("A")
        if !hwnd
            return
        try {
            if this.IsProtectedWindow(hwnd)
                return
            WinSetAlwaysOnTop(-1, hwnd)
            isTop := (WinGetExStyle(hwnd) & 0x8) != 0
            title := WinGetTitle(hwnd)
            if (StrLen(title) > 40)
                title := SubStr(title, 1, 40) "..."
            label := isTop ? "已置顶" : "已取消置顶"
            accent := isTop ? "39C5BB" : "94A3B8"
            ShowTip(title != "" ? label ": " title : label, 1500, accent)
        } catch as e {
            ShowTip("置顶切换失败: " e.Message, 2000)
        }
    }

    ; 调节当前活动窗口透明度 (滚动滚轮)
    static AdjustAlpha(delta) {
        this.capsUsed := true
        hwnd := WinExist("A")
        if !hwnd
            return
        try {
            if this.IsProtectedWindow(hwnd)
                return
            cur := WinGetTransparent(hwnd)
            cur := (cur = "") ? 255 : cur
            next := Min(255, Max(Config.Nav.minAlpha, cur + delta))
            if (next >= 255) {
                WinSetTransparent("Off", hwnd)
                ShowMeter("透明度", 100, "38BDF8", 1000)
            } else {
                WinSetTransparent(next, hwnd)
                ShowMeter("透明度", Round(next * 100 / 255), "38BDF8", 1000)
            }
        } catch as e {
            ShowTip("透明度调节失败: " e.Message, 1500)
        }
    }

    ; 还原当前活动窗口透明度为 100%
    static ResetAlpha() {
        this.capsUsed := true
        hwnd := WinExist("A")
        if !hwnd
            return
        try {
            if this.IsProtectedWindow(hwnd)
                return
            WinSetTransparent("Off", hwnd)
            ShowMeter("透明度", 100, "38BDF8", 1000)
        } catch as e {
            ShowTip("透明度还原失败: " e.Message, 1500)
        }
    }

    ; 调节屏幕亮度: 优先对鼠标所在屏尝试 DDC/CI (外接屏), 失败则回落 WMI (笔记本内置屏)
    static AdjustBrightness(delta) {
        if this.AdjustBrightnessDDC(delta, &pct) {
            ShowMeter("亮度", pct, "FFD166", 1000)
            return
        }
        if this.AdjustBrightnessWMI(delta, &pct) {
            ShowMeter("亮度", pct, "FFD166", 1000)
            return
        }
        ShowTip("当前屏幕不支持调节亮度", 1500, "FF4D4F")
    }

    static AdjustBrightnessDDC(delta, &pctOut) {
        pctOut := 0
        pt := Buffer(8, 0)
        DllCall("user32\GetCursorPos", "Ptr", pt)
        hMon := DllCall("user32\MonitorFromPoint", "Int64", NumGet(pt, 0, "Int64"), "UInt", 2, "Ptr")
        if !hMon
            return false

        cnt := 0
        if (!DllCall("dxva2\GetNumberOfPhysicalMonitorsFromHMONITOR", "Ptr", hMon, "UInt*", &cnt) || cnt = 0)
            return false

        buf := Buffer((A_PtrSize + 256) * cnt, 0)
        if !DllCall("dxva2\GetPhysicalMonitorsFromHMONITOR", "Ptr", hMon, "UInt", cnt, "Ptr", buf)
            return false

        ok := false
        try {
            hPhys := NumGet(buf, 0, "Ptr")
            mn := 0, cur := 0, mx := 0
            if DllCall("dxva2\GetMonitorBrightness", "Ptr", hPhys, "UInt*", &mn, "UInt*", &cur, "UInt*", &mx) {
                step := Max(1, Round((mx - mn) * Abs(delta) / 100))
                next := Min(mx, Max(mn, cur + (delta > 0 ? step : -step)))
                if DllCall("dxva2\SetMonitorBrightness", "Ptr", hPhys, "UInt", next) {
                    pctOut := (mx > mn) ? Round((next - mn) * 100 / (mx - mn)) : next
                    ok := true
                }
            }
        } finally {
            DllCall("dxva2\DestroyPhysicalMonitors", "UInt", cnt, "Ptr", buf)
        }
        return ok
    }

    static AdjustBrightnessWMI(delta, &pctOut) {
        pctOut := 0
        try {
            if !IsObject(this.wmi)
                this.wmi := ComObjGet("winmgmts:\\.\root\wmi")

            cur := -1
            for item in this.wmi.ExecQuery("SELECT CurrentBrightness FROM WmiMonitorBrightness") {
                cur := item.CurrentBrightness
                break
            }
            if (cur < 0)
                return false

            next := Min(100, Max(0, cur + delta))
            for m in this.wmi.ExecQuery("SELECT * FROM WmiMonitorBrightnessMethods") {
                m.WmiSetBrightness(0, next)
                pctOut := next
                return true
            }
        } catch {
            this.wmi := ""
        }
        return false
    }

    ; 调节系统主音量 (调高时若处于静音状态则自动取消静音)
    static AdjustVolume(delta) {
        try {
            cur  := Round(SoundGetVolume())
            next := Min(100, Max(0, cur + delta))
            SoundSetVolume(next)
            if (delta > 0 && SoundGetMute())
                SoundSetMute(0)
            muted := SoundGetMute()
            ShowMeter(muted ? "音量 (静音)" : "音量", next, muted ? "FF4D4F" : "39C5BB", 1000)
        } catch as e {
            ShowTip("音量调节失败: " e.Message, 1500)
        }
    }

    ; 调起 Windows 自带截图工具 (经 explorer.exe 启动, 避免提权脚本拉起 UWP 协议受限, 也不碰修饰键)
    static ScreenClip() {
        try {
            Run('explorer.exe "ms-screenclip:"')
        } catch {
            Send("#+s")
        }
    }

    ; 切换默认麦克风静音 (通过 Core Audio COM 同时操作 Console 与 Communications 端点)
    static ToggleMicMute() {
        static CLSID_MMDeviceEnumerator := "{BCDE0395-E52F-467C-8E3D-C4579291692E}"
        static IID_IMMDeviceEnumerator  := "{A95664D2-9614-4F35-A746-DE8DB63617E6}"
        static IID_IAudioEndpointVolume := "{5CDF2C82-841E-4546-9722-0CF74078229A}"

        try {
            mmEnum := ComObject(CLSID_MMDeviceEnumerator, IID_IMMDeviceEnumerator)
            guid := Buffer(16)
            DllCall("ole32\CLSIDFromString", "WStr", IID_IAudioEndpointVolume, "Ptr", guid)

            epvConsole := this.GetCaptureEndpointVolume(mmEnum, 0, guid)
            if !epvConsole {
                this.ToggleMicPreview()
                return
            }

            muted := 0
            ComCall(15, epvConsole, "Int*", &muted)          ; IAudioEndpointVolume::GetMute
            newState := muted ? 0 : 1
            ComCall(14, epvConsole, "Int", newState, "Ptr", 0) ; IAudioEndpointVolume::SetMute

            ; 同步静音默认通信麦克风 (蓝牙耳机/会议场景下可能与 Console 端点不同)
            try {
                if (epvComm := this.GetCaptureEndpointVolume(mmEnum, 2, guid))
                    ComCall(14, epvComm, "Int", newState, "Ptr", 0)
            }

            Indicator.SetStatus("mic", newState != 0)
            ShowTip(newState ? Indicator.BadgeEmoji("mic") " 麦克风: 已静音" : "麦克风: 已开启"
                  , 1500, newState ? Indicator.BadgeColor("mic") : "39C5BB")
        } catch as e {
            ; 0x80070490 (ERROR_NOT_FOUND) 表示系统无录音端点，自动回退预览模式
            if InStr(e.Message, "0x80070490") || InStr(e.Message, "找不到元素") {
                this.ToggleMicPreview()
                return
            }
            ShowTip("麦克风静音切换失败: " e.Message, 2000)
        }
    }

    ; 本机无物理麦克风时回退为指示灯预览切换，并写入 features.ini 供重载恢复
    static ToggleMicPreview() {
        next := !Indicator.Status.Get("mic", false)
        try IniWrite(next ? "1" : "0", Features.path, "Nav", "MicPreview")
        Indicator.SetStatus("mic", next)
        ShowTip(next ? Indicator.BadgeEmoji("mic") " 无麦克风设备 (预览: 闭麦耳机开启)"
                     : "无麦克风设备 (预览: 闭麦耳机关闭)"
              , 1600, next ? Indicator.BadgeColor("mic") : "94A3B8")
    }

    ; 读取默认麦克风静音态: 1=静音, 0=未静音, -1=无设备/失败 (供 Indicator 定期同步硬件 F4)
    static GetMicMuted() {
        static CLSID_MMDeviceEnumerator := "{BCDE0395-E52F-467C-8E3D-C4579291692E}"
        static IID_IMMDeviceEnumerator  := "{A95664D2-9614-4F35-A746-DE8DB63617E6}"
        static IID_IAudioEndpointVolume := "{5CDF2C82-841E-4546-9722-0CF74078229A}"
        try {
            mmEnum := ComObject(CLSID_MMDeviceEnumerator, IID_IMMDeviceEnumerator)
            guid := Buffer(16)
            DllCall("ole32\CLSIDFromString", "WStr", IID_IAudioEndpointVolume, "Ptr", guid)
            epv := this.GetCaptureEndpointVolume(mmEnum, 0, guid)
            if !epv
                return -1
            muted := 0
            ComCall(15, epv, "Int*", &muted)
            return muted ? 1 : 0
        }
        return -1
    }

    static GetCaptureEndpointVolume(mmEnum, role, guid) {
        dev := 0
        ; IMMDeviceEnumerator::GetDefaultAudioEndpoint (eCapture=1)
        if (ComCall(4, mmEnum, "UInt", 1, "UInt", role, "Ptr*", &dev) != 0 || !dev)
            return ""
        devObj := ComValue(13, dev)
        epv := 0
        ; IMMDevice::Activate (CLSCTX_ALL=23)
        if (ComCall(3, devObj, "Ptr", guid, "UInt", 23, "Ptr", 0, "Ptr*", &epv) != 0 || !epv)
            return ""
        return ComValue(13, epv)
    }

    ; 防休眠开关 (保持系统唤醒 + 屏幕常亮)
    static ToggleAwake() {
        this.SetAwake(!this.awake, true)
    }

    static SetAwake(enable, notify := true) {
        ; ES_CONTINUOUS=0x80000000, ES_SYSTEM_REQUIRED=0x1, ES_DISPLAY_REQUIRED=0x2
        enable := !!enable
        flags := enable ? 0x80000003 : 0x80000000
        res := DllCall("kernel32\SetThreadExecutionState", "UInt", flags, "UInt")
        if !res {
            if notify
                ShowTip("防休眠切换失败", 1500)
            return
        }
        this.awake := enable
        try IniWrite(enable ? "1" : "0", Features.path, "Nav", "Awake")
        Indicator.SetStatus("awake", enable)
        if notify {
            ShowTip(enable ? Indicator.BadgeEmoji("awake") " 防休眠: 已开启 (保持亮屏)" : "防休眠: 已关闭"
                  , 1800, enable ? Indicator.BadgeColor("awake") : "94A3B8")
        }
    }

    ; 双击强杀当前活动窗口进程 (兼容 DWM 卡死"未响应"幽灵窗口)
    static KillActiveWindow() {
        hwnd := WinExist("A")
        if !hwnd
            return
        try {
            ; 窗口卡死 >5 秒时 DWM 会接管为 Ghost 窗口, 需还原真实的未响应窗口句柄
            realHwnd := DllCall("user32\HungWindowFromGhostWindow", "Ptr", hwnd, "Ptr")
            if realHwnd
                hwnd := realHwnd

            if this.IsProtectedWindow(hwnd)
                return

            pid := WinGetPID(hwnd)
            exe := WinGetProcessName(hwnd)
            if !pid
                return

            selfPid := DllCall("kernel32\GetCurrentProcessId", "UInt")
            if (pid = selfPid || this.ProtectedProcesses.Has(StrLower(exe))) {
                ShowTip("受保护进程，拒绝强杀: " exe, 1800)
                return
            }

            now := A_TickCount
            if (this.lastKillPid = pid && (now - this.lastKillTick) <= Config.Nav.killConfirmMs) {
                this.lastKillPid  := 0
                this.lastKillTick := 0
                if !ProcessClose(pid)
                    RunWait('taskkill /F /PID ' pid, , "Hide")
                ShowTip("已强杀: " exe " (PID " pid ")", 1800)
            } else {
                this.lastKillPid  := pid
                this.lastKillTick := now
                ShowTip("再按一次强杀: " exe " (PID " pid ")", Config.Nav.killConfirmMs)
            }
        } catch as e {
            ShowTip("强杀失败: " e.Message, 2000)
        }
    }
}
