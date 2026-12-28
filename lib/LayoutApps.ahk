; 布局补开程序。普通窗口只保存可执行文件路径，不重放参数或终端命令。
class LayoutApps {
    static IsProgram(e) {
        return e.cls != "ConsoleWindowClass" && e.exe != "WindowsTerminal.exe"
            && RegExMatch(e.exe, 'i)^[^\\/:"<>|?*\r\n]+\.exe$')
    }

    static ValidPath(exe, path) {
        if !RegExMatch(path, "i)^[a-z]:\\") || InStr(path, "\WindowsApps\")
            return false
        SplitPath(path, &name)
        return name = exe && FileExist(path) && !DirExist(path)
    }

    static SavedPath(w) {
        if this.IsProgram(w) {
            try {
                path := WinGetProcessPath(w.hwnd)
                if this.ValidPath(w.exe, path)
                    return path
            }
        }
        return ""
    }

    ; 旧布局可能只有 exe 名。同名快捷方式指向不同目录时不猜测。
    static Shortcuts() {
        paths := Map()
        for dir in [A_Desktop, A_DesktopCommon, A_Programs, A_ProgramsCommon] {
            mode := (dir = A_Programs || dir = A_ProgramsCommon) ? "FR" : "F"
            loop files dir "\*.lnk", mode {
                try {
                    FileGetShortcut(A_LoopFileFullPath, &path, , &args)
                    if args != "" || !RegExMatch(path, "i)\.exe$")
                        continue
                    SplitPath(path, &name)
                    key := StrLower(name)
                    paths[key] := paths.Get(key, path) = path ? path : ""
                }
            }
        }
        return paths
    }

    static Resolve(e, cache) {
        if !this.IsProgram(e)
            return ""
        key := StrLower(e.exe)
        if Config.Layout.programs.Has(key)
            return Config.Layout.programs[key]
        if this.ValidPath(e.exe, e.program)
            return e.program
        for hive in ["HKCU", "HKLM"] {
            path := Trim(RegRead(hive "\Software\Microsoft\Windows\CurrentVersion\App Paths\" key, , ""), '"')
            if this.ValidPath(e.exe, path)
                return path
        }
        if !cache.HasOwnProp("shortcuts")
            cache.shortcuts := this.Shortcuts()
        path := cache.shortcuts.Get(key, "")
        return this.ValidPath(e.exe, path) ? path : ""
    }

    static Launch(e, cache) {
        if e.exe = "WindowsTerminal.exe" {
            ; 只运行配置中明确绑定的面板。保留 bat 自己设置的标题和菜单快捷键。
            script := Config.Layout.terminalScripts.Get(e.title, "")
            wt := XPipe.ResolveWT()
            if !FileExist(script) || !RegExMatch(script, "i)\.(bat|cmd)$") || !FileExist(wt)
                return false
            SplitPath(script, &name, &dir)
            Run('"' wt '" -w new new-tab --useApplicationTitle -d "' dir '" "'
                . A_ComSpec '" /d /c "' name '"', dir)
            return true
        }
        path := this.Resolve(e, cache)
        if !path
            return false
        ; 通过桌面外壳启动普通程序，避免 Chrome 等继承 ye 的管理员权限。
        if !cache.HasOwnProp("shell") {
            id := Buffer(4, 0)
            desktop := ComObject("Shell.Application").Windows.FindWindowSW(0, 0, 8, ComValue(0x4003, id.Ptr), 1)
            cache.shell := desktop.Document.Application
        }
        if InStr(path, "shell:AppsFolder\") = 1
            cache.shell.ShellExecute(A_WinDir "\explorer.exe", path)
        else {
            if !FileExist(path)
                return false
            SplitPath(path, , &dir)
            cache.shell.ShellExecute(path, "", dir, "open", 1)
        }
        return true
    }

    static StartMissing(entries, matches, avail) {
        pending := Map(), cache := {}
        for i, e in entries {
            if matches.Has(i)
                continue
            if e.exe = "WindowsTerminal.exe" {
                if !Config.Layout.terminalScripts.Has(e.title)
                    continue
                ; 同标题有多个候选时复用一个，避免越恢复越多。
                for w in avail {
                    if !w.used && w.exe = e.exe && (w.title = e.title || Layout.FindTab(e, w)) {
                        matches[i] := w
                        w.used := true
                        break
                    }
                }
                if matches.Has(i)
                    continue
            }
            ; 每个程序独立启动，找不到、被拒绝或启动异常都不影响下一项。
            try {
                if this.Launch(e, cache)
                    pending[i] := e
            }
        }
        return pending
    }

    static Candidates(pending, claimed) {
        windows := []
        searched := Map()
        self := DllCall("GetCurrentProcessId")
        for i, e in pending {
            if searched.Has(e.exe)
                continue
            searched[e.exe] := true
            for hwnd in WinGetList("ahk_exe " e.exe) {
                if claimed.Has(hwnd) || !Layout.IsUserWindow(hwnd, self)
                    continue
                try {
                    w := Layout.WindowInfo(hwnd)
                    w.used := false
                    windows.Push(w)
                }
            }
        }
        return windows
    }

    static Wait(pending, matches, avail, deadline) {
        if !pending.Count
            return
        claimed := Map()
        for i, w in matches
            claimed[w.hwnd] := true
        ; 只补未匹配的位置，保留 XPipe 已经创建或选中的窗口。
        loop {
            windows := this.Candidates(pending, claimed)
            for i, e in pending.Clone() {
                w := Layout.PickMatchingWindow(windows, e)
                if !w
                    continue
                w.used := true
                matches[i] := w
                claimed[w.hwnd] := true
                pending.Delete(i)
            }
            if !pending.Count || A_TickCount >= deadline
                break
            Sleep 120
        }
        for w in avail
            if claimed.Has(w.hwnd)
                w.used := true
    }
}
