; ==============================================================================
; modules/Layout.ahk - 工作区窗口排版引擎 (布局快照 + 单窗精准分屏)
;
; 功能:
;   1. 布局快照 (存放在项目目录 layouts.ini, 按显示器工作区相对比例存储):
;      - 自动过滤隐藏/系统/DWM Cloaked/自身工具窗口, 只抓真实应用窗口
;      - 记录每个窗口的: 进程名、类名、所在屏序号、相对坐标宽高、最大化、置顶、透明度
;      - 支持同名进程多窗口 (如两个 VS Code / 两个浏览器) 按顺序分别归位
;      - 切换 Life / Work 模式时, 若存在同名布局且开启 autoOnModeSwitch 自动联动还原
;   2. 当前窗口快速分屏 (带 DWM 不可见边框补偿, 左右拼接严丝合缝):
;      - 左半屏 / 右半屏 / 居中大窗 (76%×84%) / 最大化切换 / 移到下一块显示器
;
; 入口:
;   命令面板 (大写键+Alt+Space) 搜「布局 / 分屏 / 左半屏 / 右半屏 / 居中 / 跨屏」即可调用
; ==============================================================================

class Layout {
    static gui       := ""
    static lbNames   := ""
    static edPreview := ""
    static chkMin    := ""
    static iniPath   := A_ScriptDir "\layouts.ini"

    static SkipClasses := Map(
        "Progman", true,
        "WorkerW", true,
        "Shell_TrayWnd", true,
        "Shell_SecondaryTrayWnd", true,
        "Windows.UI.Core.CoreWindow", true,
        "DV2ControlHost", true,
        "MsgrIMEWindowClass", true,
        "SysShadow", true
    )

    static restoreOnSwitch := false

    static Start() {
        this.restoreOnSwitch := IniRead(Features.path, "Layout", "RestoreOnSwitch", Config.Layout.autoOnModeSwitch) = 1
    }

    static ToggleRestoreOnSwitch() {
        IniWrite(!this.restoreOnSwitch, Features.path, "Layout", "RestoreOnSwitch")
        this.restoreOnSwitch := !this.restoreOnSwitch
    }

    ; 供 Indicator.Toggle() 在切换 Life/Work 时联动调用
    static OnModeChanged(mode) {
        ; 异步调用时再核对模式及开关，避免快速切换时恢复过期布局。
        if !this.restoreOnSwitch || mode != Indicator.Mode
            return
        if this.HasLayout(mode)
            this.Restore(mode, Config.Layout.minimizeOthersOnSwitch)
    }

    ; ==========================================================================
    ; 1. 布局快照: 采集 / 保存 / 读取 / 恢复 / 删除
    ; ==========================================================================
    static ListNames() {
        names := []
        if !FileExist(this.iniPath)
            return names
        try {
            raw := IniRead(this.iniPath)
            Loop Parse raw, "`n", "`r" {
                s := Trim(A_LoopField)
                if (s != "")
                    names.Push(s)
            }
        }
        return names
    }

    static HasLayout(name) {
        if (!FileExist(this.iniPath) || name = "")
            return false
        cnt := IniRead(this.iniPath, name, "count", "0")
        return (IsNumber(cnt) && Integer(cnt) > 0)
    }

    static ReadEntries(name) {
        entries := []
        if !this.HasLayout(name)
            return entries
        cnt := Integer(IniRead(this.iniPath, name, "count", "0"))
        loop cnt {
            line := IniRead(this.iniPath, name, "w" A_Index, "")
            if (line = "")
                continue
            p := StrSplit(line, "|")
            if (p.Length < 10)
                continue
            entries.Push({
                exe:     p[1],
                cls:     p[2],
                mon:     Integer(p[3]),
                rx:      Number(p[4]),
                ry:      Number(p[5]),
                rw:      Number(p[6]),
                rh:      Number(p[7]),
                minmax:  Integer(p[8]),
                topmost: Integer(p[9]),
                alpha:   Integer(p[10])
            })
        }
        return entries
    }

    static CaptureVisibleWindows() {
        selfPid := DllCall("kernel32\GetCurrentProcessId", "UInt")
        wins := []
        for hwnd in WinGetList() {
            if !this.IsUserWindow(hwnd, selfPid)
                continue
            try {
                mm := WinGetMinMax(hwnd)
                if (mm = -1) ; 忽略已最小化窗口
                    continue
                WinGetPos(&wx, &wy, &ww, &wh, hwnd)
                if (ww < 120 || wh < 80)
                    continue

                mon := this.GetWindowMonitorIndex(wx + ww // 2, wy + wh // 2)
                MonitorGetWorkArea(mon, &waL, &waT, &waR, &waB)
                waW := Max(1, waR - waL)
                waH := Max(1, waB - waT)

                exe     := WinGetProcessName(hwnd)
                cls     := WinGetClass(hwnd)
                topmost := (WinGetExStyle(hwnd) & 0x8) ? 1 : 0
                tr      := WinGetTransparent(hwnd)
                alpha   := (tr = "") ? 255 : Integer(tr)

                wins.Push({
                    hwnd:    hwnd,
                    exe:     exe,
                    cls:     cls,
                    mon:     mon,
                    rx:      Round((wx - waL) / waW, 4),
                    ry:      Round((wy - waT) / waH, 4),
                    rw:      Round(ww / waW, 4),
                    rh:      Round(wh / waH, 4),
                    minmax:  mm,
                    topmost: topmost,
                    alpha:   alpha
                })
            }
        }
        return wins
    }

    static IsUserWindow(hwnd, selfPid) {
        try {
            if !WinExist(hwnd)
                return false
            if (WinGetPID(hwnd) = selfPid)
                return false
            style := WinGetStyle(hwnd)
            if !(style & 0x10000000) ; WS_VISIBLE
                return false
            exStyle := WinGetExStyle(hwnd)
            if (exStyle & 0x80)      ; WS_EX_TOOLWINDOW
                return false
            cls := WinGetClass(hwnd)
            if this.SkipClasses.Has(cls)
                return false
            if (WinGetTitle(hwnd) = "")
                return false
            ; 过滤 Win10/11 后台挂起或其它虚拟桌面的 DWM Cloaked 窗口
            cloaked := 0
            DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "UInt*", &cloaked, "UInt", 4)
            if cloaked
                return false
            return true
        }
        return false
    }

    static GetWindowMonitorIndex(cx, cy) {
        cnt := MonitorGetCount()
        loop cnt {
            MonitorGet(A_Index, &mL, &mT, &mR, &mB)
            if (cx >= mL && cx < mR && cy >= mT && cy < mB)
                return A_Index
        }
        return MonitorGetPrimary()
    }

    static Save(name) {
        name := Trim(name)
        if (name = "")
            return 0
        wins := this.CaptureVisibleWindows()
        if (wins.Length = 0) {
            ShowTip("未检测到可保存的可见窗口", 1800, "FF4D4F")
            return 0
        }

        try IniDelete(this.iniPath, name)
        IniWrite(wins.Length, this.iniPath, name, "count")
        for i, w in wins {
            val := w.exe "|" w.cls "|" w.mon "|" w.rx "|" w.ry "|" w.rw "|" w.rh "|" w.minmax "|" w.topmost "|" w.alpha
            IniWrite(val, this.iniPath, name, "w" i)
        }
        ShowTip("已保存布局 [" name "] (" wins.Length " 个窗口)", 2000, "39C5BB")
        return wins.Length
    }

    static SavePrompt(defaultName := "") {
        if (defaultName = "")
            defaultName := Indicator.Mode
        res := InputBox("请输入布局名称 (保存为 life 或 work 可在切模式时自动联动):", "保存窗口布局", "w340 h135", defaultName)
        if (res.Result != "OK" || Trim(res.Value) = "")
            return
        this.Save(Trim(res.Value))
        this.RefreshManager()
    }

    static Restore(name, minimizeOthers := false) {
        SetWinDelay(-1)
        entries := this.ReadEntries(name)
        if (entries.Length = 0) {
            ShowTip("未找到布局: " name, 1800, "FF4D4F")
            return 0
        }

        selfPid := DllCall("kernel32\GetCurrentProcessId", "UInt")
        avail := []
        for hwnd in WinGetList() {
            if !this.IsUserWindow(hwnd, selfPid)
                continue
            try avail.Push({
                hwnd: hwnd,
                exe:  StrLower(WinGetProcessName(hwnd)),
                cls:  WinGetClass(hwnd),
                used: false
            })
        }

        monCount := MonitorGetCount()
        plan := []
        matchedHwnds := Map()

        for e in entries {
            target := this.PickMatchingWindow(avail, StrLower(e.exe), e.cls)
            if !target
                continue
            target.used := true
            hwnd := target.hwnd
            matchedHwnds[hwnd] := true

            mon := Min(Max(1, e.mon), monCount)
            MonitorGetWorkArea(mon, &waL, &waT, &waR, &waB)
            waW := waR - waL
            waH := waB - waT
            plan.Push({
                hwnd:    hwnd,
                x:       waL + Round(e.rx * waW),
                y:       waT + Round(e.ry * waH),
                w:       Max(160, Round(e.rw * waW)),
                h:       Max(100, Round(e.rh * waH)),
                minmax:  e.minmax,
                topmost: e.topmost,
                alpha:   e.alpha
            })
        }

        ; 1. 异步批量最小化无关窗口 (ShowWindowAsync 并行触发, 不逐个阻塞等动画)
        if minimizeOthers {
            for w in avail {
                if !matchedHwnds.Has(w.hwnd) {
                    if !DllCall("user32\IsIconic", "Ptr", w.hwnd)
                        DllCall("user32\ShowWindowAsync", "Ptr", w.hwnd, "Int", 6) ; SW_MINIMIZE
                }
            }
        }

        ; 2. 还原已最小化 / 需取消最大化的目标窗口
        for p in plan {
            if DllCall("user32\IsIconic", "Ptr", p.hwnd)
                DllCall("user32\ShowWindow", "Ptr", p.hwnd, "Int", 9) ; SW_RESTORE
            else if (DllCall("user32\IsZoomed", "Ptr", p.hwnd) && p.minmax != 1)
                DllCall("user32\ShowWindow", "Ptr", p.hwnd, "Int", 1) ; SW_SHOWNORMAL
        }

        ; 3. 用 DeferWindowPos 原子批量移位 + 排 Z-order (一帧内同时就位, 不逐个闪烁)
        ; 倒序设 HWND_TOPMOST (-1) 再设 HWND_NOTOPMOST (-2):
        ; 既突破 Windows 前台 Z-order 锁, 又让 plan[1] 稳居 plan[2..N] 之上
        SWP_NOACTIVATE := 0x0010
        SWP_NOSIZE     := 0x0001
        SWP_NOMOVE     := 0x0002

        if (plan.Length > 0) {
            hdwp := DllCall("user32\BeginDeferWindowPos", "Int", plan.Length, "Ptr")
            i := plan.Length
            while (i >= 1 && hdwp) {
                p := plan[i]
                hdwp := DllCall("user32\DeferWindowPos", "Ptr", hdwp, "Ptr", p.hwnd
                              , "Ptr", -1, "Int", p.x, "Int", p.y, "Int", p.w, "Int", p.h
                              , "UInt", SWP_NOACTIVATE, "Ptr")
                i--
            }
            if hdwp
                DllCall("user32\EndDeferWindowPos", "Ptr", hdwp)

            ; 仅在需要时解除 TOPMOST / 最大化 / 调整透明度 (避免无谓触发 DWM 重绘闪屏)
            i := plan.Length
            while (i >= 1) {
                p := plan[i]
                if !p.topmost
                    DllCall("user32\SetWindowPos", "Ptr", p.hwnd, "Ptr", -2
                          , "Int", 0, "Int", 0, "Int", 0, "Int", 0
                          , "UInt", SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE)
                if (p.minmax = 1 && !DllCall("user32\IsZoomed", "Ptr", p.hwnd))
                    DllCall("user32\ShowWindowAsync", "Ptr", p.hwnd, "Int", 3) ; SW_MAXIMIZE
                try {
                    curTr := WinGetTransparent(p.hwnd)
                    curA  := (curTr = "") ? 255 : Integer(curTr)
                    if (p.alpha >= 255 && curA < 255)
                        WinSetTransparent("Off", p.hwnd)
                    else if (p.alpha < 255 && curA != p.alpha)
                        WinSetTransparent(Max(55, p.alpha), p.hwnd)
                }
                i--
            }

            ; 激活主窗 (w1)
            try WinActivate(plan[1].hwnd)
        }

        ShowTip("已恢复布局 [" name "] (" plan.Length "/" entries.Length " 个窗口)", 1800, "39C5BB")
        return plan.Length
    }

    static PickMatchingWindow(avail, exeLower, cls) {
        ; 优先精确匹配同 exe + 同 class
        for w in avail
            if (!w.used && w.exe = exeLower && w.cls = cls)
                return w
        ; 退而匹配同 exe
        for w in avail
            if (!w.used && w.exe = exeLower)
                return w
        return ""
    }

    static DeleteLayout(name) {
        if (name = "" || !FileExist(this.iniPath))
            return
        try IniDelete(this.iniPath, name)
        ShowTip("已删除布局: " name, 1500, "94A3B8")
    }

    ; ==========================================================================
    ; 2. 单窗口快速分屏 (带 DWM 不可见阴影边框补偿, 拼接严丝合缝)
    ; ==========================================================================
    static SnapActive(rx, ry, rw, rh, label := "") {
        hwnd := WinExist("A")
        if (!hwnd || Nav.IsProtectedWindow(hwnd))
            return
        try {
            if (WinGetMinMax(hwnd) != 0)
                WinRestore(hwnd)
            WinGetPos(&wx, &wy, &ww, &wh, hwnd)
            mon := this.GetWindowMonitorIndex(wx + ww // 2, wy + wh // 2)
            MonitorGetWorkArea(mon, &waL, &waT, &waR, &waB)
            waW := waR - waL
            waH := waB - waT
            tx := waL + Round(rx * waW)
            ty := waT + Round(ry * waH)
            tw := Round(rw * waW)
            th := Round(rh * waH)
            this.MoveVisual(hwnd, tx, ty, tw, th)
            if (label != "")
                ShowTip("窗口分屏: " label, 1100, "39C5BB")
        } catch as e {
            ShowTip("分屏失败: " e.Message, 1600, "FF4D4F")
        }
    }

    static ToggleMaximizeActive() {
        hwnd := WinExist("A")
        if (!hwnd || Nav.IsProtectedWindow(hwnd))
            return
        try {
            if (WinGetMinMax(hwnd) = 1) {
                WinRestore(hwnd)
                ShowTip("窗口: 已还原", 1000, "94A3B8")
            } else {
                WinMaximize(hwnd)
                ShowTip("窗口: 已最大化", 1000, "39C5BB")
            }
        }
    }

    static MoveActiveToNextMonitor() {
        cnt := MonitorGetCount()
        if (cnt <= 1) {
            ShowTip("当前仅检测到 1 块显示器", 1400, "94A3B8")
            return
        }
        hwnd := WinExist("A")
        if (!hwnd || Nav.IsProtectedWindow(hwnd))
            return
        try {
            wasMax := (WinGetMinMax(hwnd) = 1)
            if wasMax
                WinRestore(hwnd)
            WinGetPos(&wx, &wy, &ww, &wh, hwnd)
            curMon := this.GetWindowMonitorIndex(wx + ww // 2, wy + wh // 2)
            nxtMon := (curMon >= cnt) ? 1 : (curMon + 1)

            MonitorGetWorkArea(curMon, &cL, &cT, &cR, &cB)
            MonitorGetWorkArea(nxtMon, &nL, &nT, &nR, &nB)
            rx := (wx - cL) / Max(1, cR - cL)
            ry := (wy - cT) / Max(1, cB - cT)
            rw := ww / Max(1, cR - cL)
            rh := wh / Max(1, cB - cT)

            WinMove(nL + Round(rx * (nR - nL)), nT + Round(ry * (nB - nT))
                  , Max(160, Round(rw * (nR - nL))), Max(100, Round(rh * (nB - nT))), hwnd)
            if wasMax
                WinMaximize(hwnd)
            ShowTip("窗口已移至屏幕 #" nxtMon, 1200, "39C5BB")
        } catch as e {
            ShowTip("跨屏移动失败: " e.Message, 1600, "FF4D4F")
        }
    }

    ; 用 DWMWA_EXTENDED_FRAME_BOUNDS 补偿 Win10/11 不可见阴影边框
    static MoveVisual(hwnd, x, y, w, h) {
        WinGetPos(&wx, &wy, &ww, &wh, hwnd)
        rc := Buffer(16, 0)
        hr := DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 9, "Ptr", rc, "UInt", 16, "Int")
        if (hr = 0) {
            fL := NumGet(rc, 0, "Int"), fT := NumGet(rc, 4, "Int")
            fR := NumGet(rc, 8, "Int"), fB := NumGet(rc, 12, "Int")
            bL := fL - wx
            bT := fT - wy
            bR := (wx + ww) - fR
            bB := (wy + wh) - fB
            if (bL >= 0 && bL <= 24 && bR >= 0 && bR <= 24 && bB >= 0 && bB <= 24) {
                WinMove(x - bL, y - bT, w + bL + bR, h + bT + bB, hwnd)
                return
            }
        }
        WinMove(x, y, w, h, hwnd)
    }

    ; ==========================================================================
    ; 3. 布局管理器 GUI
    ; ==========================================================================
    static OpenManager() {
        this.CloseManager()

        g := Gui("+AlwaysOnTop -MinimizeBox -MaximizeBox", "工作区窗口布局管理")
        g.SetFont("s9.5", "Microsoft YaHei")

        g.Add("Text", "xm ym", "已保存布局 (命名 life / work 可随模式切换自动恢复):")
        lb := g.Add("ListBox", "xm y+6 w180 r10")
        lb.OnEvent("Change",      (*) => this.UpdatePreview())
        lb.OnEvent("DoubleClick", (*) => this.RestoreSelected())

        ed := g.Add("Edit", "x+12 yp w380 r10 ReadOnly -Wrap HScroll")

        chk := g.Add("Checkbox", "xm y+10", "恢复时最小化无关窗口 (一键换场)")
        chk.Value := Config.Layout.minimizeOthersOnSwitch ? 1 : 0

        g.Add("Button", "xm y+10 w110 Default", "恢复选中布局").OnEvent("Click", (*) => this.RestoreSelected())
        g.Add("Button", "x+8 yp w130",          "保存当前桌面为...").OnEvent("Click", (*) => this.SavePrompt(this.SelectedName()))
        g.Add("Button", "x+8 yp w95",           "覆盖更新").OnEvent("Click", (*) => this.OverwriteSelected())
        g.Add("Button", "x+8 yp w80",           "删除").OnEvent("Click", (*) => this.DeleteSelected())
        g.Add("Button", "x+8 yp w75",           "关闭").OnEvent("Click", (*) => this.CloseManager())

        g.OnEvent("Escape", (*) => this.CloseManager())
        g.OnEvent("Close",  (*) => this.CloseManager())

        this.gui       := g
        this.lbNames   := lb
        this.edPreview := ed
        this.chkMin    := chk

        this.RefreshManager()
        g.Show()
    }

    static CloseManager(*) {
        if !IsObject(this.gui)
            return
        try this.gui.Destroy()
        this.gui       := ""
        this.lbNames   := ""
        this.edPreview := ""
        this.chkMin    := ""
    }

    static RefreshManager() {
        if !IsObject(this.lbNames)
            return
        names := this.ListNames()
        this.lbNames.Delete()
        if (names.Length > 0) {
            this.lbNames.Add(names)
            this.lbNames.Choose(1)
        }
        this.UpdatePreview()
    }

    static SelectedName() {
        return IsObject(this.lbNames) ? this.lbNames.Text : ""
    }

    static UpdatePreview() {
        if !IsObject(this.edPreview)
            return
        name := this.SelectedName()
        if (name = "") {
            this.edPreview.Value := "暂无已保存的布局。`r`n`r`n把窗口摆好后，点击下方「保存当前桌面为...」即可拍摄快照。"
            return
        }
        entries := this.ReadEntries(name)
        txt := "布局 [" name "] 共 " entries.Length " 个窗口:`r`n"
        for i, e in entries {
            pos := Round(e.rx * 100) "%," Round(e.ry * 100) "%  " Round(e.rw * 100) "%×" Round(e.rh * 100) "%"
            flags := (e.minmax = 1 ? " [最大化]" : "")
                   . (e.topmost ? " [置顶]" : "")
                   . (e.alpha < 255 ? " [透明 " Round(e.alpha * 100 / 255) "%]" : "")
            txt .= i ". " e.exe "  (屏#" e.mon "  " pos ")" flags "`r`n"
        }
        this.edPreview.Value := txt
    }

    static RestoreSelected() {
        name := this.SelectedName()
        if (name = "")
            return
        minOthers := IsObject(this.chkMin) && this.chkMin.Value
        this.CloseManager()
        this.Restore(name, minOthers)
    }

    static OverwriteSelected() {
        name := this.SelectedName()
        if (name = "") {
            this.SavePrompt()
            return
        }
        this.CloseManager()
        this.Save(name)
    }

    static DeleteSelected() {
        name := this.SelectedName()
        if (name = "")
            return
        ans := MsgBox("确定删除布局 [" name "] ？", "删除布局", "YesNo Icon? Owner" this.gui.Hwnd)
        if (ans != "Yes")
            return
        this.DeleteLayout(name)
        this.RefreshManager()
    }
}
