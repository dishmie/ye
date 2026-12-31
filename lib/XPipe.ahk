; 只允许本机明确绑定的 XPipe 连接。布局标题不能作为命令或连接名执行。
class XPipe {
    static IsSSH(title) => RegExMatch(title, "^[\w.][\w.-]*@[\w.-]+$")

    static ValidName(name) {
        ; 不接受 CLI 选项、通配符、引号或 Windows Terminal 的命令分隔符。
        return RegExMatch(name, "^[\p{L}\p{N}_][\p{L}\p{N} _./(),，@+-]*$")
    }

    static Titles(e) {
        titles := []
        if e.exe = "WindowsTerminal.exe" {
            for tab in e.tabs
                if this.IsSSH(tab.title)
                    titles.Push(tab.title)
            if !titles.Length && this.IsSSH(e.title)
                titles.Push(e.title)
        }
        return titles
    }

    static Missing(titles, w) {
        ; 每个已打开的标签只能抵扣一次。两个 A 不能抵扣一个 A 和一个 B。
        counts := Map()
        counts.CaseSense := false
        if w {
            for tab in w.tabs
                counts[tab.title] := counts.Get(tab.title, 0) + 1
            if !w.tabs.Length
                counts[w.title] := 1
        }
        missing := []
        for title in titles {
            if counts.Get(title, 0)
                counts[title] -= 1
            else
                missing.Push(title)
        }
        return missing
    }

    static Target(e, titles, current, avail) {
        ; 原窗口优先。重开后若活动主机缺失，也能从其它保存的标签认出窗口。
        if current && current.instance = e.instance
            return current
        best := current
        fewest := this.Missing(titles, current).Length
        for w in avail {
            if !fewest
                break
            if w.used || w.exe != e.exe || w.cls != e.cls
                continue
            n := this.Missing(titles, w).Length
            if n < fewest {
                best := w
                fewest := n
            }
        }
        return best
    }

    static Complete(entries, avail, matches, path, power := false) {
        if power
            this.WatchUpdate(!this.SavedMain(entries))
        opened := 0, unbound := 0, failure := ""
        for i, e in entries {
            titles := this.Titles(e)
            if !titles.Length
                continue
            current := matches.Get(i, "")
            w := this.Target(e, titles, current, avail)
            if w && w != current {
                if current
                    current.used := false
                w.used := true
                matches[i] := w
            }
            jobs := []
            for title in this.Missing(titles, w) {
                name := IniRead(path, "XPipe", title, "")
                if this.ValidName(name)
                    jobs.Push({title: title, name: name})
                else
                    unbound++
            }
            if !jobs.Length
                continue
            try fresh := this.Launch(w, jobs, power)
            catch as err {
                failure := "，SSH 补齐失败：" err.Message
                continue
            }
            fresh.used := true
            matches[i] := fresh
            opened += jobs.Length
        }
        return (opened ? "，已启动 " opened " 个 SSH 标签" : "")
             . (unbound ? "，" unbound " 个 SSH 标签未绑定" : "")
             . failure
    }

    static Command(wt, cli, existing, jobs) {
        cmd := '"' wt '" -w ' (existing ? "0" : "new")
        for index, job in jobs {
            if !this.IsSSH(job.title) || !this.ValidName(job.name)
                throw Error("SSH 绑定格式无效")
            cmd .= " " (index > 1 ? "; " : "") 'new-tab --suppressApplicationTitle --title "' job.title '" '
                . '"' cli '" launch "' job.name '"'
        }
        return cmd
    }

    ; Scoop 的 current 目录是联接，WinGetProcessPath 可能返回带版本号的实际路径。
    static RealPath(path) {
        file := FileOpen(path, "r")
        buf := Buffer(65536)
        n := DllCall("GetFinalPathNameByHandleW", "Ptr", file.Handle, "Ptr", buf, "UInt", buf.Size // 2, "UInt", 0, "UInt")
        if !n || n >= buf.Size // 2
            throw Error("无法确认终端路径")
        return StrGet(buf, n)
    }

    static PathCandidates(exe) {
        ; 仅在 PATH 的绝对目录中查找，不从脚本工作目录启动同名程序。
        candidates := []
        for dir in StrSplit(EnvGet("PATH"), ";") {
            dir := Trim(dir, ' "')
            if RegExMatch(dir, "i)^[a-z]:\\")
                candidates.Push(RTrim(dir, "\") "\" exe)
        }
        return candidates
    }

    static ResolveWT() {
        configured := Config.Path("wt")
        paths := configured != "" ? [configured] : this.PathCandidates("wt.exe")
        if configured = "" {
            if pid := ProcessExist("WindowsTerminal.exe") {
                try {
                    SplitPath(ProcessGetPath(pid), , &folder)
                    paths.Push(folder "\wt.exe")
                }
            }
            paths.Push(EnvGet("LOCALAPPDATA") "\Microsoft\WindowsApps\wt.exe")
        }
        for path in paths {
            if !FileExist(path) || DirExist(path)
                continue
            ; Scoop 的 wt.exe 是转发器，追加标签前需用真实路径核对终端版本。
            shim := RegExReplace(path, "i)\.exe$", ".shim")
            if shim != path && FileExist(shim) {
                try {
                    if RegExMatch(FileRead(shim, "UTF-8"), 'im)^path\s*=\s*"([a-z]:\\[^"\r\n]+\\wt\.exe)"', &m)
                        && FileExist(m[1])
                        return m[1]
                }
                continue
            }
            return path
        }
        return ""
    }

    static ResolveCli() {
        configured := Config.Path("xpipe")
        if configured != ""
            return configured
        candidates := this.PathCandidates("xpipe.exe")
        if pid := ProcessExist("xpiped.exe") {
            try {
                SplitPath(ProcessGetPath(pid), , &home)
                candidates.Push(home "\bin\xpipe.exe")
            }
        }
        cached := IniRead(Features.path, "XPipeSettings", "LastCli", "")
        candidates.Push(A_ProgramFiles "\XPipe\bin\xpipe.exe", EnvGet("LOCALAPPDATA") "\XPipe\bin\xpipe.exe")
        if RegExMatch(cached, "i)^[a-z]:\\.*\\xpipe\.exe$")
            candidates.Push(cached)
        for path in candidates {
            if FileExist(path) && !DirExist(path) {
                if path != cached
                    try IniWrite(path, Features.path, "XPipeSettings", "LastCli")
                return path
            }
        }
        return ""
    }

    static Buttons(hwnd) {
        static uia := ComObject("{FF48DBA4-60EF-4201-AA87-54103EEF594E}", "{30CBE57D-D9D0-452A-AB13-7AC5AC4825EE}")
        static condition := TerminalTabs.TypeCondition(uia, 50000)
        ComCall(6, uia, "Ptr", hwnd, "Ptr*", &ptr := 0)
        root := ComValue(13, ptr)
        ComCall(6, root, "Int", 4, "Ptr", ComObjValue(condition), "Ptr*", &ptr := 0)
        items := ComValue(13, ptr)
        ComCall(3, items, "Int*", &count := 0)
        buttons := Map()
        loop count {
            ComCall(4, items, "Int", A_Index - 1, "Ptr*", &ptr := 0)
            item := ComValue(13, ptr)
            ComCall(23, item, "Ptr*", &name := 0)
            try label := name ? StrGet(name) : ""
            finally DllCall("oleaut32\SysFreeString", "Ptr", name)
            if label != ""
                buttons[label] := buttons.Has(label) ? 0 : item
        }
        return buttons
    }

    static UpdateButton(buttons) {
        if buttons.Has("查看更新")
            return buttons.Get("忽略", 0)
        if buttons.Has("View update") || buttons.Has("View Update")
            return buttons.Get("Ignore", 0)
        return 0
    }

    static SavedMain(entries) {
        for e in entries
            if e.exe = "xpiped.exe"
                return true
        return false
    }

    static MainReady(buttons) {
        return (buttons.Has("连接") && buttons.Has("设置"))
            || (buttons.Has("Connections") && buttons.Has("Settings"))
    }

    static HandleStartup(state) {
        ; 标题中的可更新版本在关闭弹窗后仍然存在，只认同窗的两个按钮。
        old := A_DetectHiddenWindows
        DetectHiddenWindows true
        try {
            for hwnd in WinGetList("ahk_exe xpiped.exe") {
                title := WinGetTitle(hwnd)
                if !RegExMatch(title, "i)^(XPipe\b|更新可安装|Update available)")
                    continue
                buttons := this.Buttons(hwnd)
                if !state.ignored && (button := this.UpdateButton(buttons)) {
                    ComCall(16, button, "Int", 10000, "Ptr*", &ptr := 0)
                    if !ptr
                        return false
                    ComCall(3, ComValue(13, ptr)) ; Invoke，不切焦点、不发送按键
                    state.ignored := true
                    ; 更新关闭后 JavaFX 仍可能重新显示主窗口，下一轮再收起。
                    return false
                }
                if !RegExMatch(title, "i)^XPipe\b") || !this.MainReady(buttons)
                    continue
                if state.background && (WinGetStyle(hwnd) & 0x10000000) && WinGetMinMax(hwnd) != -1 {
                    if this.updateTimer != state.timer
                        return true
                    ; SW_SHOWMINNOACTIVE：不关闭后台服务，不激活别的窗口。
                    DllCall("user32\ShowWindowAsync", "Ptr", hwnd, "Int", 7)
                }
                return true
            }
        } finally DetectHiddenWindows old
        return false
    }

    static updateTimer := 0
    static StopWatch() {
        if this.updateTimer
            SetTimer(this.updateTimer, 0)
        this.updateTimer := 0
    }

    static WatchUpdate(background := true) {
        this.StopWatch()
        state := {deadline: A_TickCount + 30000, ignored: false, background: background}
        this.updateTimer := ObjBindMethod(this, "CheckUpdate", state)
        SetTimer(this.updateTimer, 600)
    }

    static CheckUpdate(state) {
        timer := this.updateTimer
        state.timer := timer
        done := A_TickCount >= state.deadline
        if !done
            try done := this.HandleStartup(state)
        state.timer := 0
        if done && timer && timer = this.updateTimer
            this.StopWatch()
    }

    static Launch(w, jobs, power := false) {
        cli := this.ResolveCli()
        wt := this.ResolveWT()
        if !FileExist(cli) || !FileExist(wt)
            throw Error("请检查 config.ahk 中的 xpipe 和 wt 路径")
        ; power 由 xpipe launch 自行冷启动，避免与 daemon start 争用数据目录。
        if !power && !ProcessExist("xpiped.exe") {
            Run('"' cli '" daemon start', , "Hide")
            if !ProcessWait("xpiped.exe", 8)
                throw Error("XPipe 启动超时")
        }
        before := Map()
        for hwnd in WinGetList("ahk_exe WindowsTerminal.exe")
            before[hwnd] := true
        expected := []
        if w {
            ; -w 0 指向最近激活的终端，核对路径以免发给另一版本。
            SplitPath(WinGetProcessPath(w.hwnd), , &folder)
            if (this.RealPath(folder "\wt.exe") != this.RealPath(wt) || WinGetPID(w.hwnd) ":" w.hwnd != w.instance)
                throw Error("目标终端与配置的 wt.exe 不匹配")
            if !w.tabs.Length
                throw Error("未能读取现有标签，请展开终端后重试")
            for tab in w.tabs
                if this.IsSSH(tab.title)
                    expected.Push(tab.title)
            WinActivate(w.hwnd)
            if !WinWaitActive(w.hwnd, , 1)
                throw Error("无法激活目标终端")
        }
        for job in jobs
            expected.Push(job.title)
        Run(this.Command(wt, cli, !!w, jobs))
        ; 等待标签创建后再归位和切回保存项。登录及交互式认证由 XPipe 处理。
        deadline := A_TickCount + 6000
        loop {
            Sleep 100
            for hwnd in (w ? [w.hwnd] : WinGetList("ahk_exe WindowsTerminal.exe")) {
                if !w && before.Has(hwnd)
                    continue
                try {
                    fresh := Layout.WindowInfo(hwnd)
                    if !this.Missing(expected, fresh).Length
                        return fresh
                }
            }
        } until A_TickCount >= deadline
        throw Error("未检测到新标签，请查看终端")
    }
}
