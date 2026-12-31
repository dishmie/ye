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

    static ValidAppsFolder(path) {
        return RegExMatch(path, "^shell:AppsFolder\\[\w.-]+![\w.-]+$")
    }

    static ProcessAumid(pid) {
        if !pid
            return ""
        h := DllCall("OpenProcess", "UInt", 0x1000, "Int", 0, "UInt", pid, "Ptr")
        if !h
            return ""
        try {
            len := 0
            if DllCall("kernel32\GetApplicationUserModelId", "Ptr", h, "UInt*", &len, "Ptr", 0, "Int") != 122 || !len
                return ""
            buf := Buffer(len * 2, 0)
            if DllCall("kernel32\GetApplicationUserModelId", "Ptr", h, "UInt*", &len, "Ptr", buf, "Int") != 0
                return ""
            return StrGet(buf, "UTF-16")
        } finally {
            DllCall("CloseHandle", "Ptr", h)
        }
    }

    static SavedPath(w) {
        if this.IsProgram(w) {
            try {
                path := WinGetProcessPath(w.hwnd)
                if this.ValidPath(w.exe, path)
                    return path
                aumid := this.ProcessAumid(WinGetPID(w.hwnd))
                if aumid != "" && this.ValidAppsFolder("shell:AppsFolder\" aumid)
                    return "shell:AppsFolder\" aumid
            }
        }
        return ""
    }

    static PackagedApps() {
        paths := Map()
        loop reg "HKCU\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages", "K" {
            pkg := A_LoopRegName
            if !RegExMatch(pkg, "^([^_]+)_[^_]+_[^_]+_[^_]*_([^_]+)$", &pm)
                continue
            family := pm[1] "_" pm[2]
            root := RegRead(A_LoopRegKey "\" pkg, "PackageRootFolder", "")
            if !root || !FileExist(root "\AppxManifest.xml")
                continue
            try xml := FileRead(root "\AppxManifest.xml", "UTF-8")
            catch
                continue
            pos := 1
            while RegExMatch(xml, "is)<Application\b([^>]+)>", &m, pos) {
                pos := m.Pos + m.Len
                attrs := m[1]
                if InStr(attrs, "Parameters=") || InStr(attrs, 'AppListEntry="none"')
                    continue
                if RegExMatch(attrs, 'i)\bExecutable="([^"]+)"', &ex) && RegExMatch(attrs, 'i)\bId="([^"]+)"', &id) {
                    SplitPath(StrReplace(ex[1], "/", "\"), &name)
                    aumid := "shell:AppsFolder\" family "!" id[1]
                    if !this.ValidAppsFolder(aumid)
                        continue
                    key := StrLower(name)
                    paths[key] := paths.Get(key, aumid) = aumid ? aumid : ""
                }
            }
        }
        return paths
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
        if this.ValidPath(e.exe, e.program) || this.ValidAppsFolder(e.program)
            return e.program
        for hive in ["HKCU", "HKLM"] {
            path := Trim(RegRead(hive "\Software\Microsoft\Windows\CurrentVersion\App Paths\" key, , ""), '"')
            if this.ValidPath(e.exe, path)
                return path
        }
        if !cache.HasOwnProp("shortcuts")
            cache.shortcuts := this.Shortcuts()
        path := cache.shortcuts.Get(key, "")
        if this.ValidPath(e.exe, path)
            return path
        if !cache.HasOwnProp("packaged")
            cache.packaged := this.PackagedApps()
        path := cache.packaged.Get(key, "")
        return this.ValidAppsFolder(path) ? path : ""
    }

    static ValidScript(path) {
        return RegExMatch(path, "i)^[a-z]:\\")
            && RegExMatch(path, "i)\.(bat|cmd|ps1)$")
            && !InStr(path, '"') && !InStr(path, ";")
            && FileExist(path) && !DirExist(path)
    }

    static ReadScript(path) {
        try {
            text := FileRead(path, "UTF-8")
            if InStr(text, Chr(0xFFFD))
                text := FileRead(path, "CP0")
            return text
        }
        return ""
    }

    static NodeTitle(path) {
        text := this.ReadScript(path)
        if text = ""
            return ""
        if RegExMatch(text, "s)enableShortcuts\s*\(\s*\{[^}]*?\btitle\s*:\s*([\x22\x27])([^\r\n\x22\x27]+)\1(?=\s*[,}])", &m)
            return Trim(m[2])
        if RegExMatch(text, "process\.title\s*=\s*([\x22\x27])([^\r\n\x22\x27]+)\1(?=\s*(?:;|$))", &m)
            return Trim(m[2])
        return ""
    }

    static ScriptTitle(path) {
        text := this.ReadScript(path)
        if text = ""
            return ""
        SplitPath(path, , &dir, &ext)
        if ext = "ps1" {
            Loop Parse text, "`n", "`r" {
                line := A_LoopField
                if RegExMatch(line, "i)^\s*#\s*@title\s+(.+)$", &m)
                    return Layout.TerminalTitle(m[1])
            }
            Loop Parse text, "`n", "`r" {
                line := A_LoopField
                if RegExMatch(line, "i)^\s*function\s+")
                    break
                if RegExMatch(line, "i)^(?:\$Host\.UI\.RawUI\.WindowTitle|\[(?:System\.)?Console\]::Title)\s*=\s*([\x22\x27])([^\r\n\x22\x27]+)\1\s*;?\s*(?:#.*)?$", &m) {
                    if m[1] = '"' && (InStr(m[2], "$") || InStr(m[2], "``"))
                        continue
                    return Layout.TerminalTitle(m[2])
                }
                if RegExMatch(line, "i)^(?:&\s*)?node(?:\.exe)?\s+[\x22\x27]?(?:\$PSScriptRoot[\\/]|\.[\\/])([^\x22\x27\r\n]+\.(?:mjs|cjs|js))[\x22\x27]?", &m) {
                    target := dir "\" StrReplace(m[1], "/", "\")
                    if FileExist(target)
                        return Layout.TerminalTitle(this.NodeTitle(target))
                }
            }
            return ""
        }
        Loop Parse text, "`n", "`r" {
            line := A_LoopField
            if RegExMatch(line, "i)^(?:rem\b|::)\s*@title\s+(.+)$", &m)
                return Layout.TerminalTitle(m[1])
        }
        Loop Parse text, "`n", "`r" {
            line := A_LoopField
            if RegExMatch(line, "^:[^:\s]") || RegExMatch(line, "i)^\s*exit\b")
                break
            if RegExMatch(line, "i)^title\s+(.+)$", &m) {
                val := Trim(m[1])
                if val != "" && !InStr(val, "%") && !InStr(val, "!")
                    return Layout.TerminalTitle(val)
            }
            if RegExMatch(line, "i)^@?(?:call\s+)?node(?:\.exe)?\s+\x22?(?:%~dp0|\.[\\/])([^\x22\r\n]+\.(?:mjs|cjs|js))\x22?", &m) {
                target := dir "\" StrReplace(m[1], "/", "\")
                if FileExist(target)
                    return Layout.TerminalTitle(this.NodeTitle(target))
            }
        }
        return ""
    }

    ; 目录扫描不跟随链接。启动前重新检查从文件到白名单根目录的每一级。
    static WithinRoot(path, root) {
        if InStr(path, "\..\") || InStr(path, root "\") != 1
            return false
        if InStr(FileExist(root "\"), "L") || InStr(FileExist(root), "L")
            return false
        while path != root {
            attrs := FileExist(path)
            if !attrs || InStr(attrs, "L")
                return false
            pos := InStr(path, "\", , -1)
            if !pos
                return false
            path := SubStr(path, 1, pos - 1)
        }
        return true
    }

    static ScanDir(dir, scripts, roots, root) {
        loop files dir "\*", "FD" {
            if InStr(A_LoopFileAttrib, "L")
                continue
            path := A_LoopFileFullPath
            if InStr(A_LoopFileAttrib, "D") {
                if A_LoopFileName != "node_modules" && A_LoopFileName != ".git"
                    this.ScanDir(path, scripts, roots, root)
                continue
            }
            if !this.ValidScript(path)
                continue
            title := this.ScriptTitle(path)
            if title = ""
                continue
            roots[title] := root
            scripts[title] := scripts.Has(title) && scripts[title] != path ? "" : path
        }
    }

    static ScanTerminalScripts(entries, roots := unset, fixed := unset) {
        if !IsSet(roots)
            roots := Map()
        if !IsSet(fixed)
            fixed := Map()
        roots.CaseSense := false
        fixed.CaseSense := false
        scripts := Map()
        scripts.CaseSense := false
        explicit := Map()
        explicit.CaseSense := false
        for item in entries {
            item := Trim(item, ' "')
            if item = ""
                continue
            if DirExist(item) {
                root := RTrim(item, "\")
                if !InStr(FileExist(root), "L")
                    this.ScanDir(root, scripts, roots, root)
            } else if this.ValidScript(item) {
                title := this.ScriptTitle(item)
                if title != "" {
                    explicit[title] := item
                    fixed[title] := false
                }
            } else if RegExMatch(item, "^(.+)=([a-zA-Z]:\\.+)$", &m) {
                title := Layout.TerminalTitle(m[1])
                path := Trim(m[2], ' "')
                if this.SafeTitle(title) && this.ValidScript(path) {
                    explicit[title] := path
                    fixed[title] := true
                }
            }
        }
        for title, path in explicit {
            scripts[title] := path
            roots[title] := ""
        }
        return scripts
    }

    static SafeTitle(title) {
        return title != "" && !RegExMatch(title, '[\x00-\x1f";\\]|^-')
    }

    static SaveScriptDirs(dirs) {
        raw := "v2|"
        for i, entry in dirs
            raw .= (i > 1 ? "|" : "") StrReplace(StrReplace(entry, "%", "%25"), "|", "%7C")
        IniWrite(raw, Features.path, "Layout", "ScriptDirs")
    }

    static ScriptDirs() {
        raw := IsSet(Features) ? IniRead(Features.path, "Layout", "ScriptDirs", "__DEFAULT__") : "__DEFAULT__"
        if raw == "__DEFAULT__"
            return Config.Layout.HasOwnProp("terminalScriptDirs") ? Config.Layout.terminalScriptDirs : []
        dirs := []
        encoded := SubStr(raw, 1, 3) == "v2|"
        for dir in StrSplit(encoded ? SubStr(raw, 4) : raw, "|") {
            if encoded
                dir := StrReplace(StrReplace(dir, "%7C", "|"), "%25", "%", true)
            dir := Trim(dir, ' "')
            if dir != ""
                dirs.Push(dir)
        }
        return dirs
    }

    static ResolveTerminalScript(title, cache) {
        if title = ""
            return ""
        cache.fixedTitle := ""
        cache.scriptRoot := ""
        for key, script in Config.Layout.terminalScripts {
            if key = title {
                if !this.ValidScript(script)
                    return ""
                if this.ScriptTitle(script) != title || this.Annotated(script) {
                    if !this.SafeTitle(title)
                        return ""
                    cache.fixedTitle := title
                }
                return script
            }
        }
        if !cache.HasOwnProp("terminalScripts") {
            cache.roots := Map()
            cache.fixed := Map()
            cache.terminalScripts := this.ScanTerminalScripts(this.ScriptDirs(), cache.roots, cache.fixed)
        }
        script := cache.terminalScripts.Get(title, "")
        if !this.ValidScript(script)
            return ""
        cache.scriptRoot := cache.roots.Get(title, "")
        if cache.fixed.Get(title, false) || this.Annotated(script) {
            if !this.SafeTitle(title)
                return ""
            cache.fixedTitle := title
        }
        return script
    }

    static Annotated(script) {
        return RegExMatch(this.ReadScript(script), "im)^\h*(?:#|rem\b|::)\h*@title\h+")
    }

    static ResolvePowerShell(cache) {
        if cache.HasOwnProp("powershell")
            return cache.powershell
        candidates := XPipe.PathCandidates("pwsh.exe")
        candidates.Push(
            A_ProgramFiles "\PowerShell\7\pwsh.exe",
            A_WinDir "\System32\WindowsPowerShell\v1.0\powershell.exe"
        )
        for path in candidates {
            if FileExist(path) && !DirExist(path) {
                cache.powershell := path
                return path
            }
        }
        cache.powershell := ""
        return ""
    }

    static TerminalCommand(wt, script, cache) {
        title := cache.HasOwnProp("fixedTitle") ? cache.fixedTitle : ""
        if title != "" && !this.SafeTitle(title)
            return ""
        option := title = "" ? "--useApplicationTitle" : '--suppressApplicationTitle --title "' title '"'
        SplitPath(script, &name, &dir, &ext)
        if ext = "ps1" {
            ps := this.ResolvePowerShell(cache)
            if !ps
                return ""
            return '"' wt '" -w new new-tab ' option ' -d "' dir '" "'
                . ps '" -NoLogo -ExecutionPolicy Bypass -File "' script '"'
        }
        return '"' wt '" -w new new-tab ' option ' -d "' dir '" "'
            . A_ComSpec '" /d /c "' name '"'
    }

    static Launch(e, cache) {
        if e.exe = "WindowsTerminal.exe" {
            ; 只运行手动绑定或白名单目录下有固定标题的脚本。保留脚本自己设置的标题和快捷键。
            script := this.ResolveTerminalScript(e.title, cache)
            wt := XPipe.ResolveWT()
            if !script || !FileExist(wt)
                return false
            cmd := this.TerminalCommand(wt, script, cache)
            if !cmd
                return false
            SplitPath(script, , &dir)
            if cache.scriptRoot != "" && !this.WithinRoot(script, cache.scriptRoot)
                return false
            Run(cmd, dir)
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

    static StartMissing(entries, matches, avail, skipSSH := false) {
        pending := Map(), cache := {}, startedWeixin := false
        for i, e in entries {
            if matches.Has(i) || (skipSSH && XPipe.Titles(e).Length)
                continue
            if e.exe = "WindowsTerminal.exe" {
                if !this.ResolveTerminalScript(e.title, cache)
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
            ; 运行微信不能打开朋友圈，重复运行还可能弹出新登录框。
            if e.exe = "Weixin.exe" {
                pending[i] := e
                if e.title != "朋友圈" && !startedWeixin && !ProcessExist(e.exe) {
                    startedWeixin := true
                    try this.Launch(e, cache)
                }
                continue
            }
            ; 微信内置浏览器只能由微信打开，等用户点击链接。
            if e.exe = "WeChatAppEx.exe" {
                pending[i] := e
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

    static Poll(pending, matches, avail) {
        claimed := Map()
        for i, w in matches
            claimed[w.hwnd] := true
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
        for w in avail
            if claimed.Has(w.hwnd)
                w.used := true
    }
}
