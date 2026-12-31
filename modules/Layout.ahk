; ==============================================================================
; modules/Layout.ahk - 工作区窗口排版引擎 (布局快照 + 单窗精准分屏)
;
; 功能:
;   1. 布局快照 (存放在项目目录 layouts.ini, 按显示器工作区相对比例存储):
;      - 自动过滤隐藏/系统/DWM Cloaked/自身工具窗口, 只抓真实应用窗口
;      - 记录每个窗口的: 进程名、类名、所在屏序号、相对坐标宽高、最大化、置顶、透明度
;      - 终端按窗口实例、稳定标题归位，其它同名进程多窗口按顺序归位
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

    static activeRestore := 0
    static restoreOnSwitch := false
    static reconnectSSH := false
    static openMissingApps := Config.Layout.openMissingApps
    static minimizeOthers := Config.Layout.minimizeOthersOnSwitch

    static Start() {
        OnExit((*) => (this.StopRestore(), this.RememberSelection()))
        ; 大写键先按时 Alt 被 Nav 拦截，反过来时系统仍能看到 Alt。
        for key in ["o", "!o"]
            Features.Bind("Layout.Manager", key, (*) => this.OpenFromChord(), (*) => Nav.HasAltChord())

        ; 两个面板共用覆盖键，兼容 Alt 被 Nav 拦截和 Alt 先按两种顺序。
        HotIf (*) => Nav.HasAltChord() && ((IsObject(this.gui) && WinActive(this.gui.Hwnd))
            || (IsObject(Palette.gui) && WinActive(Palette.gui.Hwnd)))
        loop 12 {
            saveSlot := ObjBindMethod(this, "OverwriteSlot", "f" A_Index)
            Hotkey "F" A_Index, saveSlot
            Hotkey "!F" A_Index, saveSlot
        }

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

        HotIf (*) => Nav.capsDown && this.ManagerReady()
        for key in ["Enter", "NumpadEnter", "!Enter", "!NumpadEnter"]
            Hotkey key, (*) => this.OverwriteSelected()

        ; 搜索和预览时也可直接切换，原地改名和输入法选词时放行。
        HotIf (*) => !Nav.capsDown && this.ManagerReady()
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
        this.reconnectSSH := IniRead(Features.path, "Layout", "ReconnectSSH", 0) = 1
        this.openMissingApps := IniRead(Features.path, "Layout", "OpenMissingApps", Config.Layout.openMissingApps) = 1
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
            ; 旧快照只有 10 项。终端标题放在最后，允许标题本身含有 |。
            p := StrSplit(line, "|", , 12)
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
                alpha:   Integer(p[10]),
                program: IniRead(this.iniPath, name, "app" A_Index, ""),
                instance: p.Length >= 11 ? p[11] : "",
                title:    p.Length >= 12 ? p[12] : "",
                tabs:     p[1] = "WindowsTerminal.exe" ? this.ReadTabs(name, A_Index) : []
            })
        }
        return entries
    }

    static ReadTabs(name, index) {
        tabs := []
        loop {
            line := IniRead(this.iniPath, name, "tab" index "_" A_Index, "")
            if line = ""
                break
            parts := StrSplit(line, "|", , 3)
            if parts.Length = 3
                tabs.Push({selected: parts[1] = "1", id: parts[2], title: parts[3]})
        }
        return tabs
    }

    static TerminalTitle(title) {
        title := Trim(RegExReplace(title, "[\r\n]+", " "))
        title := RegExReplace(title, "i)^(?:管理员|Administrator)[:：]\s*", "")
        title := RegExReplace(title, "i)\s+\[menu-\d+\]$", "")
        ; SSH 提示符的当前目录会变，保留用户和主机。
        if RegExMatch(title, "^([\w.-]+@[\w.-]+):[~/]", &ssh)
            return ssh[1]
        return title
    }

    static WindowInfo(hwnd, readTabs := true) {
        w := {hwnd: hwnd, exe: WinGetProcessName(hwnd), cls: WinGetClass(hwnd), instance: "", title: "", tabs: []}
        if w.exe = "WindowsTerminal.exe" || w.cls = "ConsoleWindowClass" {
            w.instance := WinGetPID(hwnd) ":" hwnd
            w.title := this.TerminalTitle(WinGetTitle(hwnd))
        }
        if w.exe = "navicat.exe" && w.cls = "TNavicatMainForm"
            w.title := NavicatQuery.Caption(WinGetTitle(hwnd))
        if w.exe = "Weixin.exe" {
            title := WinGetTitle(hwnd)
            ; 登录框也叫“微信”，但没有可调整大小的边框。
            if title = "朋友圈" || (title = "微信" && (WinGetStyle(hwnd) & 0x40000))
                w.title := title
        }
        ; UIA 不可用时仍能保存和恢复窗口。
        if readTabs && w.exe = "WindowsTerminal.exe" {
            try {
                w.tabs := TerminalTabs.Read(hwnd)
                for tab in w.tabs {
                    tab.title := this.TerminalTitle(tab.title)
                    if tab.selected && tab.title != ""
                        w.title := tab.title
                }
            }
        }
        return w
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

                w := this.WindowInfo(hwnd)
                topmost := (WinGetExStyle(hwnd) & 0x8) ? 1 : 0
                tr      := WinGetTransparent(hwnd)
                alpha   := (tr = "") ? 255 : Integer(tr)

                w.mon := mon
                w.rx := Round((wx - waL) / waW, 4)
                w.ry := Round((wy - waT) / waH, 4)
                w.rw := Round(ww / waW, 4)
                w.rh := Round(wh / waH, 4)
                w.minmax := mm
                w.topmost := topmost
                w.alpha := alpha
                wins.Push(w)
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
        after := this.SelectedName()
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
            try this.Save(name, empty.Value, , after)
            catch as e {
                ShowTip("创建失败：" e.Message, 2000, "FF4D4F")
                return
            }
            dialog.Destroy()
            this.search.Value := ""
            this.search.Visible := false
            this.RefreshManager(name)
            this.lbNames.Focus()
        }
    }

    static Save(name, empty := false, allowEmptyOverwrite := false, after := "") {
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
            if w.instance != "" || ((w.exe = "Weixin.exe" || w.exe = "navicat.exe") && w.title != "")
                val .= "|" w.instance "|" w.title
            section .= "`nw" i "=" val
            program := LayoutApps.SavedPath(w)
            if program != ""
                section .= "`napp" i "=" program
            for j, tab in w.tabs
                section .= "`ntab" i "_" j "=" tab.selected "|" tab.id "|" tab.title
        }
        if after = ""
            IniWrite(section, this.iniPath, name)
        else {
            ; 按布局名定位，避免筛选后的行号与文件顺序不一致。
            source := FileRead(this.iniPath, "CP0")
            if SubStr(source, -1) != "`n"
                source .= "`r`n"
            pos := this.SectionRange(source, after).stop
            block := "[" name "]`r`n" StrReplace(section, "`n", "`r`n") "`r`n"
            this.WriteVerified(SubStr(source, 1, pos - 1) block SubStr(source, pos), Map(after, after))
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
        ; 等待终端创建时热键仍可触发，不要重复发起连接。
        static busy := false
        if busy
            return 0
        busy := true
        try return this.ApplyLayout(name, minimizeOthers)
        finally busy := false
    }

    static ApplyLayout(name, minimizeOthers) {
        SetWinDelay(-1)
        entries := this.ReadEntries(name)
        if !entries.Length && !(IniRead(this.iniPath, name, "count", "") == "0") {
            ShowTip("未找到布局: " name, 1800, "FF4D4F")
            return 0
        }

        this.StopRestore()
        XPipe.StopWatch()
        readTabs := false
        for e in entries
            if e.exe = "WindowsTerminal.exe" && e.title != ""
                readTabs := true
        selfPid := DllCall("kernel32\GetCurrentProcessId", "UInt")
        avail := []
        for hwnd in WinGetList() {
            if !this.IsUserWindow(hwnd, selfPid)
                continue
            try avail.Push(this.WindowInfo(hwnd, readTabs))
        }

        matches := this.MatchWindows(entries, avail)
        sshNote := ""
        power := name = "power" && readTabs && this.reconnectSSH
        pending := Map()
        ; 先异步发起普通程序，终端创建和标签检测期间 Navicat 已在启动。
        if power && this.openMissingApps
            pending := LayoutApps.StartMissing(entries, matches, avail, true)
        if readTabs && this.reconnectSSH {
            try sshNote := XPipe.Complete(entries, avail, matches, Features.path, power)
            catch as err
                sshNote := "，SSH 补齐失败：" err.Message
        }
        if !power && this.openMissingApps && matches.Count < entries.Length
            pending := LayoutApps.StartMissing(entries, matches, avail)
        job := {name: name, entries: entries, matches: matches, pending: pending, avail: avail,
            minimize: minimizeOthers, ssh: sshNote, deadline: A_TickCount + Config.Layout.launchTimeoutMs,
            placed: -1, missedTabs: 0, missedQuery: "", processed: Map()}
        this.BeginRestore(job)
        return this.UpdateRestore(job)
    }

    static WaitForWeChat(e) => e.exe = "WeChatAppEx.exe" || e.exe = "Weixin.exe"

    static WeChatHint(pending) {
        targets := ""
        for i, e in pending {
            label := e.exe = "WeChatAppEx.exe" ? "微信链接" : (e.title = "" ? "微信" : e.title)
            if !InStr(targets, label)
                targets .= (targets = "" ? "" : "、") label
        }
        return "打开" targets "后自动归位"
    }

    static BeginRestore(job) {
        this.StopRestore()
        ; 回调不捕获 job，避免循环引用。
        job.timer := ObjBindMethod(this, "ResumeRestore")
        job.listener := 0
        job.retries := 0
        this.activeRestore := job
        for i, e in job.pending.Clone() {
            if !this.WaitForWeChat(e)
                continue
            if !(msg := ShellEventMessage()) {
                job.pending.Delete(i)
                continue
            }
            job.listener := ObjBindMethod(this, "OnBrowserEvent")
            OnMessage(msg, job.listener)
            break
        }
    }

    static StopRestore() {
        if job := this.activeRestore {
            this.activeRestore := 0
            SetTimer(job.timer, 0)
            if job.listener
                OnMessage(ShellEventMessage(), job.listener, 0)
        }
    }

    static OnBrowserEvent(event, hwnd, *) {
        ; 创建或激活时窗口标题可能尚未就绪，只做有限次补查。
        if !hwnd || !(event = 1 || event = 4 || event = 0x8004)
            return
        job := this.activeRestore
        if !job || !job.listener
            return
        try {
            exe := WinGetProcessName(hwnd)
            if exe != "WeChatAppEx.exe" && exe != "Weixin.exe"
                return
            if this.activeRestore = job {
                job.retries := 4
                SetTimer(job.timer, -80)
            }
        }
    }

    static ResumeRestore() {
        if job := this.activeRestore
            this.UpdateRestore(job)
    }

    ; 新布局取代旧布局。微信链接可能在普通程序超时后才打开。
    static UpdateRestore(job) {
        if this.activeRestore != job
            return 0
        SetWinDelay(-1)
        if job.pending.Count
            LayoutApps.Poll(job.pending, job.matches, job.avail)
        if this.activeRestore != job
            return 0
        launching := 0
        for i, e in job.pending.Clone() {
            if this.WaitForWeChat(e)
                continue
            if A_TickCount >= job.deadline
                job.pending.Delete(i)
            else
                launching++
        }
        result := this.ApplyReady(job, launching)
        if this.activeRestore = job {
            if !job.pending.Count
                this.StopRestore()
            else if launching
                SetTimer(job.timer, -120)
            else if job.retries > 0 {
                job.retries--
                SetTimer(job.timer, -200)
            }
        }
        return result
    }

    static ApplyReady(job, launching) {
        if job.placed = job.matches.Count && job.launching = launching
            return job.placed
        lateLink := job.placed >= 0 && !job.launching
        job.launching := launching
        name := job.name, entries := job.entries, matches := job.matches
        minimizeOthers := job.minimize, sshNote := job.ssh
        monCount := MonitorGetCount()
        plan := []
        missing := ""
        for i, e in entries {
            if !matches.Has(i) || !WinExist(matches[i].hwnd) {
                if job.pending.Has(i) && this.WaitForWeChat(e)
                    continue
                missing .= (missing = "" ? "" : "、") (e.title != "" ? e.title : e.exe)
                continue
            }
            hwnd := matches[i].hwnd
            if lateLink && job.processed.Has(i)
                continue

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

        if job.placed != matches.Count && (plan.Length || !entries.Length) {
            if lateLink
                job.minimize := false
            this.PlaceWindows(job, plan)
            if lateLink
                return matches.Count
            job.minimize := false
        }
        job.placed := matches.Count
        if launching {
            ShowTip("正在打开 " launching " 个程序…", 1200)
            return plan.Length
        }
        if entries.Length && !plan.Length {
            if job.pending.Count && missing = "" {
                ShowTip(this.WeChatHint(job.pending), 1800)
                return 0
            }
            ShowTip("未能恢复：" missing sshNote, 3500, "FF4D4F")
            return 0
        }
        missedTabs := job.missedTabs
        if !entries.Length {
            ShowTip("空布局 [" name "] " (minimizeOthers ? "已最小化无关窗口" : "保持当前窗口"), 1800)
            return 0
        }
        note := missedTabs ? "，" missedTabs " 个终端未能切回标签页" : ""
        if job.missedQuery != ""
            note .= "，未切回 " job.missedQuery "，请检查 Navicat 收藏夹"
        if job.pending.Count
            note .= "，" this.WeChatHint(job.pending)
        if missing != ""
            note .= "，未恢复：" missing
        ShowTip("已恢复布局 [" name "] (" plan.Length "/" entries.Length " 个窗口)" note sshNote, note || sshNote ? 3500 : 1800, "39C5BB")
        return plan.Length
    }

    static PlaceWindows(job, plan) {
        entries := job.entries, matches := job.matches
        minimizeOthers := job.minimize, avail := job.avail
        ; 1. 异步批量最小化无关窗口 (ShowWindowAsync 并行触发, 不逐个阻塞等动画)
        if minimizeOthers {
            for w in avail {
                if !w.used {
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

        ; 窗口已还原，再选中保存的标签。最后统一处理窗口层级和焦点。
        for i, w in matches {
            if job.processed.Has(i) || !WinExist(w.hwnd)
                continue
            job.processed[i] := true
            if w.exe = "navicat.exe" && entries[i].title != "" && !NavicatQuery.Restore(w.hwnd, entries[i].title)
                job.missedQuery := entries[i].title
            if w.exe = "WindowsTerminal.exe" && entries[i].title != "" && !this.RestoreTab(entries[i], w)
                job.missedTabs++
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
            if !hdwp || !DllCall("user32\EndDeferWindowPos", "Ptr", hdwp) {
                ; 某个新窗口提前关闭会使整批定位失败，其余窗口逐个重试。
                loop plan.Length {
                    p := plan[plan.Length - A_Index + 1]
                    DllCall("user32\SetWindowPos", "Ptr", p.hwnd, "Ptr", -1,
                        "Int", p.x, "Int", p.y, "Int", p.w, "Int", p.h, "UInt", SWP_NOACTIVATE)
                }
            }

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
    }

    static FindTab(e, w) {
        ; 原标签 ID 优先，其次保留已选中的同名标签，最后取第一个同名标签。
        savedId := ""
        if e.instance = w.instance {
            for tab in e.tabs
                if tab.selected
                    savedId := tab.id
        }
        found := ""
        for tab in w.tabs {
            if tab.title != e.title
                continue
            if savedId != "" && tab.id = savedId
                return tab
            if !found || tab.selected
                found := tab
        }
        return found
    }

    static RestoreTab(e, w) {
        try {
            ; 某些最小化窗口在还原后才能枚举标签。
            if !w.tabs.Length
                w := this.WindowInfo(w.hwnd)
            if !w.tabs.Length
                return w.title = e.title
            tab := this.FindTab(e, w)
            return tab && TerminalTabs.Select(tab)
        }
        return false
    }

    static MatchWindows(entries, avail) {
        matches := Map()
        for w in avail
            w.used := false
        ; 先为所有仍在的终端保留原窗口，切换标签页不影响归位。
        for i, e in entries {
            if e.instance = ""
                continue
            for w in avail {
                if !w.used && w.exe = e.exe && w.cls = e.cls && w.instance = e.instance {
                    matches[i] := w
                    w.used := true
                    break
                }
            }
        }
        for i, e in entries {
            if matches.Has(i)
                continue
            target := this.PickMatchingWindow(avail, e)
            if target {
                matches[i] := target
                target.used := true
            }
        }
        return matches
    }

    static PickMatchingWindow(avail, e) {
        if e.instance != "" {
            ; 同一 SSH 主机可能在多个窗口里，优先使用已选中该主机的窗口。
            isSsh := e.exe = "WindowsTerminal.exe" && XPipe.IsSSH(e.title)
            candidate := ""
            for w in avail {
                if w.used || w.exe != e.exe || w.cls != e.cls || e.title = ""
                    continue
                if (w.tabs.Length ? !this.FindTab(e, w) : w.title != e.title)
                    continue
                if isSsh && w.title = e.title
                    return w
                if candidate && !isSsh
                    return ""
                if !candidate
                    candidate := w
            }
            return candidate
        }
        if e.exe = "Weixin.exe" && e.title != "" {
            for w in avail
                if !w.used && w.exe = e.exe && w.title = e.title
                    return w
            return ""
        }
        ; 普通应用和旧快照沿用原有顺序，优先同类名。
        for w in avail
            if !w.used && w.exe = e.exe && w.cls = e.cls
                return w
        if e.exe = "WeChatAppEx.exe" || e.exe = "navicat.exe"
            return ""
        for w in avail
            if !w.used && w.exe = e.exe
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

        ssh := g.AddCheckbox("xm y+10", "恢复时自动补齐缺失的 SSH 连接")
        ssh.Value := this.reconnectSSH
        ssh.OnEvent("Click", (ctrl, *) => this.SetReconnectSSH(ctrl))
        btnSsh := g.AddButton("x+16 yp-4 w110", "XPipe 绑定…")
        btnSsh.OnEvent("Click", (*) => this.EditSSH())
        btnSsh.GetPos(&btnX)
        apps := g.AddCheckbox("xm y+10", "自动打开缺失的程序")
        apps.Value := this.openMissingApps
        apps.OnEvent("Click", (ctrl, *) => this.SetOpenMissingApps(ctrl))
        g.AddButton("x" btnX " yp-4 w110", "终端脚本…").OnEvent("Click", (*) => this.EditScriptDirs())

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

    static SetOpenMissingApps(ctrl) {
        try {
            IniWrite(ctrl.Value, Features.path, "Layout", "OpenMissingApps")
            this.openMissingApps := ctrl.Value
        } catch as err {
            ctrl.Value := this.openMissingApps
            ShowTip("保存布局偏好失败：" err.Message, 2000, "FF4D4F")
        }
    }

    static SetReconnectSSH(ctrl) {
        try {
            IniWrite(ctrl.Value, Features.path, "Layout", "ReconnectSSH")
            this.reconnectSSH := ctrl.Value
        } catch as err {
            ctrl.Value := this.reconnectSSH
            ShowTip("保存 SSH 偏好失败：" err.Message, 2000, "FF4D4F")
        }
    }

    static EditSSH() {
        name := this.SelectedName()
        hosts := Map()
        hosts.CaseSense := false
        for e in this.ReadEntries(name)
            for title in XPipe.Titles(e)
                hosts[title] := IniRead(Features.path, "XPipe", title, "")
        if !hosts.Count {
            ShowTip("请先选择包含 SSH 标签页的布局", 2000)
            return
        }
        dialog := Gui("+Owner" this.gui.Hwnd " +AlwaysOnTop -MinimizeBox -MaximizeBox", "XPipe 连接绑定")
        dialog.SetFont("s10", "Microsoft YaHei")
        dialog.AddText("w440", "填写 XPipe 中的完整连接名，留空则不自动连接。绑定适用于所有布局。")
        fields := Map()
        for title, value in hosts {
            dialog.AddText("xm y+12 w440", title)
            fields[title] := dialog.AddEdit("xm y+3 w440", value)
        }
        dialog.AddButton("xm y+14 w96 Default", "保存").OnEvent("Click", SaveBindings)
        dialog.OnEvent("Escape", (*) => dialog.Destroy())
        dialog.Show()

        SaveBindings(*) {
            for title, field in fields {
                value := Trim(field.Value)
                if value != "" && !XPipe.ValidName(value) {
                    field.Focus()
                    ShowTip("请填写连接名，不要包含命令、引号或通配符", 2500, "FF4D4F")
                    return
                }
            }
            try {
                for title, field in fields
                    IniWrite(Trim(field.Value), Features.path, "XPipe", title)
            } catch as err {
                ShowTip("保存绑定失败：" err.Message, 2500, "FF4D4F")
                return
            }
            dialog.Destroy()
            ShowTip("已保存 XPipe 连接绑定", 1500)
        }
    }

    static EditScriptDirs() => ScriptDirsDialog.Open(this.gui)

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

    static JumpList(toTop) {
        count := this.lbNames.GetCount()
        if count
            this.SelectRow(toTop ? 1 : count)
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
            label := e.title != "" ? "终端 · " e.title : e.exe
            if e.tabs.Length > 1
                label := "终端 · " e.tabs.Length " 个标签页"
            txt .= i ". " label "  (屏#" e.mon "  " pos ")" flags "`r`n"
            if e.tabs.Length > 1 {
                for tab in e.tabs
                    txt .= "    " (tab.selected ? "▶ " : "    ") tab.title "`r`n"
            }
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

    static ManagerReady() {
        return IsObject(this.gui) && WinActive(this.gui.Hwnd)
            && !SendMessage(0x1018, 0, 0, this.lbNames.Hwnd) && !Palette.IsImeComposing(this.search)
    }

    static IsListNavReady() {
        if !this.ManagerReady()
            return false
        focus := DllCall("GetFocus", "Ptr")
        return focus = this.search.Hwnd || focus = this.lbNames.Hwnd
    }

    static OverwriteSlot(name, *) {
        Nav.capsUsed := true
        ; 松开功能键再关闭面板，避免长按连发落到下一个窗口。
        if Palette.IsNavReady() {
            KeyWait name
            if Palette.IsNavReady()
                Palette.QuickLayout(name, true)
        } else if this.ManagerReady() {
            this.OverwriteSelected(name)
            KeyWait name
        }
    }

    static OverwriteSelected(slot := "") {
        Nav.capsUsed := true
        name := slot != "" ? slot : this.SelectedName()
        if name = ""
            return
        try {
            this.Save(name, , true)
            if slot != ""
                this.RefreshManager(name)
            else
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

class ScriptDirsDialog {
    static Open(owner) {
        dirs := []
        for d in LayoutApps.ScriptDirs()
            dirs.Push(d)

        dialog := Gui("+Owner" owner.Hwnd " +AlwaysOnTop -MinimizeBox -MaximizeBox", "终端脚本配置")
        dialog.Opt("+OwnDialogs")
        dialog.SetFont("s9.5", "Microsoft YaHei")
        dialog.AddText("w520", "粘贴或拖入目录 / .bat / .cmd / .ps1 路径，将自动按类型适配：")
        edPath := dialog.AddEdit("xm y+6 w432")
        cue := "粘贴目录或脚本路径（支持直接拖入文件或文件夹）"
        SendMessage(0x1501, true, StrPtr(cue), edPath.Hwnd)
        dialog.AddButton("x+8 yp-1 w80", "添加").OnEvent("Click", AddFromInput)
        lb := dialog.AddListBox("xm y+8 w520 r5")
        btnBrowse := dialog.AddButton("xm y+8 w96", "浏览… ▾")
        btnBrowse.OnEvent("Click", ShowBrowseMenu)
        dialog.AddButton("x+8 yp w84", "移除选中").OnEvent("Click", RemoveDir)
        dialog.AddButton("x+8 yp w68", "清空").OnEvent("Click", ClearDirs)
        lblScan := dialog.AddText("xm y+12 w520", "")
        edScan := dialog.AddEdit("xm y+4 w520 r7 ReadOnly -Wrap HScroll VScroll")
        dialog.AddButton("xm y+12 w96 Default", "保存").OnEvent("Click", OnSaveOrAdd)
        dialog.AddButton("x+8 yp w80", "取消").OnEvent("Click", (*) => dialog.Destroy())
        dialog.OnEvent("DropFiles", OnDropFiles)
        dialog.OnEvent("Escape", (*) => dialog.Destroy())
        dialog.OnEvent("Close", (*) => dialog.Destroy())
        ; 脚本提权运行时需放行拖放消息，普通资源管理器才能把文件或目录拖进来。
        for msg in [0x0233, 0x004A, 0x0049]
            DllCall("user32\ChangeWindowMessageFilterEx", "Ptr", dialog.Hwnd, "UInt", msg, "UInt", 1, "Ptr", 0)

        RefreshDirs() {
            lb.Delete()
            for d in dirs
                lb.Add([d])
            if dirs.Length
                lb.Choose(1)
            found := LayoutApps.ScanTerminalScripts(dirs)
            lines := []
            for title, path in found {
                if path != ""
                    lines.Push(title "  →  " path)
            }
            lblScan.Value := "当前可自动恢复 " lines.Length " 个脚本："
            txt := ""
            for line in lines
                txt .= (txt = "" ? "" : "`r`n") line
            edScan.Value := txt != "" ? txt : "（暂无可识别的脚本）"
        }

        WithNativeDialog(fn) {
            dialog.Opt("+OwnDialogs")
            dialog.Opt("-AlwaysOnTop")
            if IsObject(owner)
                owner.Opt("-AlwaysOnTop")
            try return fn()
            finally {
                if IsObject(owner)
                    owner.Opt("+AlwaysOnTop")
                dialog.Opt("+AlwaysOnTop")
            }
        }

        AddEntry(entry) {
            for existing in dirs {
                if existing = entry {
                    ShowTip("该项已在列表中", 1500)
                    return false
                }
            }
            dirs.Push(entry)
            RefreshDirs()
            lb.Choose(dirs.Length)
            return true
        }

        AddPath(raw) {
            item := Trim(raw, ' "')
            if item = ""
                return false
            if DirExist(item)
                return AddEntry(RTrim(item, "\"))
            if LayoutApps.ValidScript(item) {
                if LayoutApps.ScriptTitle(item) != ""
                    return AddEntry(item)
                res := WithNativeDialog(() => InputBox(
                    "未从该脚本中检测到固定标题，请输入布局预览里显示的终端标题：",
                    "指定脚本标题", "w380 h135"))
                if res.Result != "OK"
                    return false
                title := Layout.TerminalTitle(res.Value)
                if !LayoutApps.SafeTitle(title) {
                    ShowTip("标题不能为空、以 - 开头或包含引号、分号、反斜杠", 1500, "FF4D4F")
                    return false
                }
                return AddEntry(title "=" item)
            }
            if RegExMatch(item, "^(.+)=([a-zA-Z]:\\.+)$", &m) {
                title := Layout.TerminalTitle(m[1])
                path := Trim(m[2], ' "')
                if LayoutApps.SafeTitle(title) && LayoutApps.ValidScript(path)
                    return AddEntry(title "=" path)
            }
            ShowTip("路径无效：请填写存在的目录或 .bat / .cmd / .ps1 文件", 2200, "FF4D4F")
            return false
        }

        AddFromInput(*) {
            if AddPath(edPath.Value)
                edPath.Value := ""
            edPath.Focus()
        }

        OnSaveOrAdd(*) {
            if DllCall("GetFocus", "Ptr") = edPath.Hwnd && Trim(edPath.Value) != "" {
                AddFromInput()
                return
            }
            if Trim(edPath.Value) != "" && !AddPath(edPath.Value)
                return
            SaveDirs()
        }

        OnDropFiles(guiObj, ctrlObj, files, x, y) {
            for file in files
                AddPath(file)
        }

        PickDir() {
            picked := WithNativeDialog(() => DirSelect("", 1, "选择终端脚本目录"))
            if picked != ""
                AddPath(picked)
        }

        PickFile() {
            picked := WithNativeDialog(() => FileSelect(3, "", "选择终端脚本", "终端脚本 (*.bat; *.cmd; *.ps1)"))
            if picked != ""
                AddPath(picked)
        }

        ShowBrowseMenu(*) {
            browseMenu := Menu()
            browseMenu.Add("选择目录…", (*) => PickDir())
            browseMenu.Add("选择脚本文件…", (*) => PickFile())
            btnBrowse.GetPos(&bx, &by, , &bh)
            browseMenu.Show(bx, by + bh)
        }

        RemoveDir(*) {
            idx := lb.Value
            if !idx
                return
            dirs.RemoveAt(idx)
            RefreshDirs()
        }

        ClearDirs(*) {
            dirs := []
            RefreshDirs()
        }

        SaveDirs(*) {
            try LayoutApps.SaveScriptDirs(dirs)
            catch as err {
                ShowTip("保存终端脚本配置失败：" err.Message, 2500, "FF4D4F")
                return
            }
            dialog.Destroy()
            ShowTip("已保存终端脚本配置 (" dirs.Length " 项)", 1500, "39C5BB")
        }

        RefreshDirs()
        dialog.Show()
    }
}
