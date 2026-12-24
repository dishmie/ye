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
    static search := ""
    static lastG := 0
    static rowCountPrefix := 0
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
    static minimizeOthers := Config.Layout.minimizeOthersOnSwitch

    static Start() {
        OnExit((*) => this.RememberSelection())
        ; 大写键先按时 Alt 被 Nav 拦截，反过来时系统仍能看到 Alt。
        for key in ["o", "!o"]
            Features.Bind("Layout.Manager", key, (*) => this.OpenFromChord(), (*) => Nav.HasAltChord())

        HotIf (*) => !Nav.capsDown && IsObject(this.lbNames) && WinActive(this.gui.Hwnd)
            && DllCall("GetFocus", "Ptr") = this.lbNames.Hwnd
        loop 10 {
            digit := String(A_Index - 1)
            Hotkey digit, (key) => this.AppendDigit(key)
            Hotkey "Numpad" digit, (key) => this.AppendDigit(SubStr(key, -1))
        }
        Hotkey "!Up", (*) => this.Reorder(-1)
        Hotkey "!Down", (*) => this.Reorder(1)
        Hotkey "j", (*) => this.MoveRow(1)
        Hotkey "k", (*) => this.MoveRow(-1)
        Hotkey "g", (*) => this.JumpRow()
        Hotkey "/", (*) => this.FocusSearch()
        for key in ["Enter", "NumpadEnter", "l"]
            Hotkey key, (*) => this.RestoreSelected(this.SelectedName())
        Hotkey "c", (*) => this.CreatePrompt()
        Hotkey "r", (*) => this.BeginRename()
        Hotkey "x", (*) => this.ConfirmDelete(this.SelectedName())

        HotIf (*) => Nav.capsDown && IsObject(this.gui) && WinActive(this.gui.Hwnd)
            && !SendMessage(0x1018, 0, 0, this.lbNames.Hwnd) && !Palette.IsImeComposing(this.search)
        for key in ["Enter", "NumpadEnter"]
            Hotkey key, (*) => this.OverwriteSelected()

        ; 搜索和预览时也可直接切换，原地改名和输入法选词时放行。
        HotIf (*) => !Nav.capsDown && IsObject(this.gui) && WinActive(this.gui.Hwnd)
            && !SendMessage(0x1018, 0, 0, this.lbNames.Hwnd) && !Palette.IsImeComposing(this.search)
        loop 12
            Hotkey "F" A_Index, (key) => this.QuickLayout(StrLower(key))


        HotIf (*) => IsObject(this.search) && WinActive(this.gui.Hwnd)
            && DllCall("GetFocus", "Ptr") = this.search.Hwnd && !Palette.IsImeComposing(this.search)
        Hotkey "^Space", (*) => ToggleSearchIme(this.search)
        Hotkey "Down", (*) => this.lbNames.Focus()
        for key in ["Enter", "NumpadEnter"]
            Hotkey key, (*) => this.RestoreSelected(this.SelectedName())
        HotIf()

        this.minimizeOthers := IniRead(Features.path, "Layout", "MinimizeOthers", Config.Layout.minimizeOthersOnSwitch) = 1
        this.restoreOnSwitch := IniRead(Features.path, "Layout", "RestoreOnSwitch", Config.Layout.autoOnModeSwitch) = 1
    }

    static SetMinimizeOthers(value) {
        this.minimizeOthers := value
        try IniWrite(value, Features.path, "Layout", "MinimizeOthers")
        catch as e
            ShowTip("无法保存布局偏好：" e.Message, 2000, "FF4D4F")
    }

    static RestoreOrSave(name) {
        if this.HasLayout(name)
            return this.Restore(name, this.minimizeOthers)
        return this.Save(name)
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
            this.Restore(mode, this.minimizeOthers)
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
        cnt := IniRead(this.iniPath, name, "count", "")
        return IsInteger(cnt) && Integer(cnt) >= 0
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

    static CreatePrompt() {
        dialog := Gui("+Owner" this.gui.Hwnd " +AlwaysOnTop -MinimizeBox -MaximizeBox", "新建布局")
        dialog.SetFont("s10", "Microsoft YaHei")
        input := dialog.AddEdit("w280")
        empty := dialog.AddCheckbox("xm y+10 Checked", "空布局")
        dialog.AddButton("x+112 yp-4 w84 Default", "创建").OnEvent("Click", Create)
        dialog.OnEvent("Escape", (*) => dialog.Destroy())
        dialog.OnEvent("Close", (*) => dialog.Destroy())
        dialog.Show()

        Create(*) {
            name := Trim(input.Value)
            if name = "" || InStr(name, "[") || InStr(name, "]") {
                ShowTip("名称不能为空或包含方括号", 1500, "FF4D4F")
                return
            }
            for existing in this.ListNames() {
                if name = existing {
                    ShowTip("已有同名布局", 1500, "FF4D4F")
                    return
                }
            }
            try this.Save(name, empty.Value)
            catch as e {
                ShowTip("创建失败：" e.Message, 2000, "FF4D4F")
                return
            }
            dialog.Destroy()
            this.search.Value := ""
            this.search.Visible := false
            this.RefreshManager()
            for row, saved in this.names {
                if saved = name
                    this.SelectRow(row)
            }
            this.lbNames.Focus()
        }
    }

    static Save(name, empty := false, allowEmptyOverwrite := false) {
        name := Trim(name)
        if (name = "")
            return 0
        wins := empty ? [] : this.CaptureVisibleWindows()
        if !wins.Length && !allowEmptyOverwrite && this.HasLayout(name) {
            ShowTip("未检测到窗口，已保留原布局", 1800, "FF4D4F")
            return 0
        }

        section := "count=" wins.Length
        for i, w in wins {
            val := w.exe "|" w.cls "|" w.mon "|" w.rx "|" w.ry "|" w.rw "|" w.rh "|" w.minmax "|" w.topmost "|" w.alpha
            section .= "`nw" i "=" val
        }
        IniWrite(section, this.iniPath, name)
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
        if !entries.Length && !(IniRead(this.iniPath, name, "count", "") == "0") {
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

        if !entries.Length {
            ShowTip("空布局 [" name "] " (minimizeOthers ? "已最小化无关窗口" : "保持当前窗口"), 1800)
            return 0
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
        IniDelete(this.iniPath, name)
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
    static OpenFromChord() {
        ; Alt 先按时系统已收到 Alt，防止松开后激活新窗口的系统菜单。
        if GetKeyState("Alt")
            SendEvent "{Blind}{vkE8}"
        this.OpenManager()
        KeyWait "o"
    }

    static OpenManager() {
        this.CloseManager()

        g := Gui("+AlwaysOnTop -MinimizeBox -MaximizeBox", "工作区窗口布局管理")
        g.SetFont("s9.5", "Microsoft YaHei")

        lb := g.Add("ListView", "xm ym w180 r10 -Multi -Hdr -ReadOnly", ["布局", "删除"])
        lb.ModifyCol(1, 130)
        lb.ModifyCol(2, "30 Center")
        lb.OnEvent("LoseFocus", (*) => this.rowCountPrefix := 0)
        lb.OnEvent("ItemEdit", (ctrl, row) => this.FinishRename(ctrl, row))
        lb.OnEvent("ItemSelect", (*) => this.UpdatePreview())
        lb.OnNotify(-2, (ctrl, info) => this.OnRowClick(ctrl, info, false)) ; NM_CLICK
        lb.OnNotify(-3, (ctrl, info) => this.OnRowClick(ctrl, info, true))  ; NM_DBLCLK

        ed := g.Add("Edit", "x+12 yp w380 r10 ReadOnly -Wrap HScroll")

        chk := g.Add("Checkbox", "xm y+10", "恢复时最小化无关窗口 (一键换场)")
        chk.Value := this.minimizeOthers
        chk.OnEvent("Click", (ctrl, *) => this.SetMinimizeOthers(ctrl.Value))

        ; ListView 和 Edit 的行高不同，按预览框实际高度对齐，避免遮住下方控件。
        ed.GetPos(&previewX, , &previewW, &previewH)
        lb.Move(, , , previewH)
        chk.GetPos(&checkX, , &checkW)
        searchW := previewX + previewW - checkX - checkW - 12
        search := g.Add("Edit", "Hidden x+12 yp-4 w" searchW)
        UseDirectInput(search)
        search.OnEvent("Change", (*) => this.RefreshManager())

        g.OnEvent("Escape", (*) => this.OnEscape())
        g.OnEvent("Close",  (*) => this.CloseManager())

        this.gui       := g
        this.search := search
        this.lastG := 0
        this.rowCountPrefix := 0
        this.lbNames   := lb
        this.edPreview := ed
        this.chkMin    := chk

        this.RefreshManager(IniRead(Features.path, "Layout", "LastSelected", ""))
        g.Show()
        lb.Focus()
    }

    static RememberSelection() {
        name := this.SelectedName()
        if name != ""
            try IniWrite('"' name '"', Features.path, "Layout", "LastSelected")
    }

    static CloseManager(*) {
        if !IsObject(this.gui)
            return
        this.RememberSelection()
        try this.gui.Destroy()
        this.gui       := ""
        this.search := ""
        this.lbNames   := ""
        this.edPreview := ""
        this.chkMin    := ""
    }

    static RefreshManager(preferred := "") {
        if !IsObject(this.lbNames)
            return
        query := Trim(this.search.Value)
        names := []
        for name in this.ListNames()
            if query = "" || InStr(name, query)
                names.Push(name)
        this.names := names
        this.lbNames.Delete()
        if (names.Length > 0) {
            selected := 1
            for row, name in names {
                this.lbNames.Add("", name, "×")
                if name == preferred
                    selected := row
            }
            this.lbNames.Modify(selected, "Select Focus Vis")
        }
        this.UpdatePreview()
    }

    static TakePrefix() {
        steps := this.rowCountPrefix
        this.rowCountPrefix := 0
        return RegExMatch(A_PriorHotkey, "^(Numpad)?[0-9]$") ? steps : 0
    }

    static AppendDigit(digit) {
        this.rowCountPrefix := Min(this.lbNames.GetCount(), this.TakePrefix() * 10 + Integer(digit))
    }

    static SelectRow(row) {
        count := this.lbNames.GetCount()
        if !count
            return
        ; Modify 不触发 ItemSelect，键盘选行后同步刷新预览。
        this.lbNames.Modify(Max(1, Min(count, row)), "Select Focus Vis")
        this.UpdatePreview()
    }

    static Reorder(delta) {
        row := this.lbNames.GetNext()
        dest := row + delta
        if !row || dest < 1 || dest > this.names.Length
            return
        first := this.names[Min(row, dest)]
        second := this.names[Max(row, dest)]
        try {
            ; 交换两个可见布局的完整 INI 节，筛选隐藏的布局留在原位置。
            source := FileRead(this.iniPath, "CP0")
            if SubStr(source, -1) != "`n"
                source .= "`r`n"
            a := this.SectionRange(source, first)
            b := this.SectionRange(source, second)
            if a.stop > b.start
                throw Error("布局顺序已变化，请重新打开布局管理")
            updated := SubStr(source, 1, a.start - 1) b.text
                . SubStr(source, a.stop, b.start - a.stop) a.text SubStr(source, b.stop)
            this.WriteVerified(updated, Map(first, first, second, second))
        } catch as e {
            ShowTip("排序失败：" e.Message, 2000, "FF4D4F")
            return
        }
        this.names[Min(row, dest)] := second
        this.names[Max(row, dest)] := first
        this.lbNames.Modify(row, "", this.names[row])
        this.lbNames.Modify(dest, "", this.names[dest])
        this.SelectRow(dest)
    }

    static SectionRange(source, name) {
        pos := 1
        while RegExMatch(source, "m)^\[([^\r\n]+)\]\r?$", &header, pos) {
            pos := header.Pos + header.Len
            if header[1] == name {
                stop := RegExMatch(source, "m)^\[", , pos)
                if !stop
                    stop := StrLen(source) + 1
                return {start: header.Pos, stop: stop, text: SubStr(source, header.Pos, stop - header.Pos)}
            }
        }
        throw Error("找不到布局 " name)
    }

    static MoveRow(delta) {
        delta *= Max(1, this.TakePrefix())
        this.SelectRow(this.lbNames.GetNext() + delta)
    }

    static JumpRow() {
        twice := A_PriorKey = "g" && A_TickCount - this.lastG < Config.Nav.doubleTapMs
        this.lastG := twice ? 0 : A_TickCount
        this.SelectRow(twice ? 1 : this.lbNames.GetCount())
    }

    static FocusSearch() {
        this.search.Visible := true
        this.search.Focus()
        SendMessage(0xB1, 0, -1, this.search.Hwnd)
    }

    static OnEscape() {
        if this.search.Visible {
            selected := this.SelectedName()
            this.search.Visible := false
            this.search.Value := ""
            this.RefreshManager(selected)
            this.lbNames.Focus()
        } else
            this.CloseManager()
    }

    static BeginRename() {
        row := this.lbNames.GetNext()
        if row
            SendMessage(0x1076, row - 1, 0, this.lbNames.Hwnd) ; LVM_EDITLABELW
    }

    static FinishRename(ctrl, row) {
        old := this.names[row]
        name := Trim(ctrl.GetText(row))
        try {
            if !(name == old)
                this.RenameLayout(old, name)
            this.names[row] := name
        } catch as e {
            ShowTip("重命名失败：" e.Message, 2200, "FF4D4F")
        }
        ctrl.Modify(row, "Select Focus", this.names[row])
        this.UpdatePreview()
    }

    static RenameLayout(old, name) {
        if name = "" || InStr(name, "[") || InStr(name, "]")
            throw Error("名称不能为空或包含方括号")
        for existing in this.ListNames()
            if existing = name && existing != old
                throw Error("已有同名布局")

        ; 只替换节标题，保留布局顺序与快照内容。旧版 ANSI 文件转为 Unicode 以支持中文名称。
        source := FileRead(this.iniPath, "CP0")
        header := "[" old "]"
        pos := InStr("`n" source "`n", "`n" header "`r`n", true)
        if !pos
            pos := InStr("`n" source "`n", "`n" header "`n", true)
        if !pos
            throw Error("原布局不存在，请重新打开布局管理")
        updated := SubStr(source, 1, pos - 1) "[" name "]" SubStr(source, pos + StrLen(header))
        this.WriteVerified(updated, Map(old, name))
    }

    static WriteVerified(updated, renamed) {
        tmp := this.iniPath "." DllCall("GetCurrentProcessId") ".tmp"
        try {
            file := FileOpen(tmp, "w", "UTF-16")
            try file.Write(updated)
            finally file.Close()
            if !(FileRead(tmp) == updated)
                throw Error("快照校验失败")
            for old, name in renamed
                if !(IniRead(tmp, name) == IniRead(this.iniPath, old))
                    throw Error("快照校验失败")
            FileMove(tmp, this.iniPath, true)
        } finally {
            try FileDelete(tmp)
        }
    }

    static SelectedName() {
        row := IsObject(this.lbNames) ? this.lbNames.GetNext() : 0
        return row ? this.lbNames.GetText(row) : ""
    }

    static OnRowClick(ctrl, info, doubleClick) {
        ; NMITEMACTIVATE 的行列索引紧跟 NMHDR，均从 0 开始。
        row := NumGet(info, 3 * A_PtrSize, "Int") + 1
        col := NumGet(info, 3 * A_PtrSize + 4, "Int")
        if row < 1
            return
        name := ctrl.GetText(row)
        ; 等列表通知返回后再弹确认框或销毁窗口。
        if col = 1 && !doubleClick
            SetTimer () => this.ConfirmDelete(name), -1
        else if col = 0 && doubleClick
            SetTimer () => this.RestoreSelected(name), -1
    }

    static UpdatePreview() {
        this.rowCountPrefix := 0
        if !IsObject(this.edPreview)
            return
        name := this.SelectedName()
        if (name = "") {
            this.edPreview.Value := Trim(this.search.Value) != "" ? "没有匹配的布局。" : "暂无已保存的布局。"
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

    static QuickLayout(name) {
        this.CloseManager()
        try this.RestoreOrSave(name)
        catch as e
            ShowTip("布局操作失败：" e.Message, 2200, "FF4D4F")
    }

    static RestoreSelected(name) {
        if name = ""
            return
        minOthers := IsObject(this.chkMin) && this.chkMin.Value
        this.CloseManager()
        this.Restore(name, minOthers)
    }

    static OverwriteSelected() {
        Nav.capsUsed := true
        name := this.SelectedName()
        if name = ""
            return
        try {
            this.Save(name, , true)
            this.UpdatePreview()
        } catch as e
            ShowTip("更新失败：" e.Message, 2000, "FF4D4F")
    }

    static ConfirmDelete(name) {
        if name = ""
            return
        ans := MsgBox("确定删除布局 [" name "] ？", "删除布局", "YesNo Icon? Owner" this.gui.Hwnd)
        if (ans != "Yes")
            return
        try this.DeleteLayout(name)
        catch as e {
            ShowTip("删除失败：" e.Message, 2000, "FF4D4F")
            return
        }
        ; 只移除目标行，保留筛选与滚动位置。
        for row, saved in this.names {
            if saved = name {
                this.names.RemoveAt(row)
                this.lbNames.Delete(row)
                if this.names.Length
                    this.SelectRow(row)
                else
                    this.UpdatePreview()
                this.lbNames.Focus()
                break
            }
        }
    }
}
