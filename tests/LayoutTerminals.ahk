#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; 合成快照和候选窗口，不移动桌面窗口或修改用户布局。
#Warn VarUnset, Off
#Include ..\config.ahk
#Include ..\lib\TerminalTabs.ahk
#Include ..\lib\XPipe.ahk
#Include ..\lib\NavicatQuery.ahk
#Include ..\lib\LayoutApps.ahk
#Include ..\modules\Layout.ahk

class Features {
    static path := A_Temp "\ye-features-test-" DllCall("GetCurrentProcessId") ".ini"
}

class TestLayout extends Layout {
    static iniPath := A_Temp "\ye-layout-" DllCall("GetCurrentProcessId") ".ini"
    static windows := []
    static CaptureVisibleWindows() => this.windows
}

#Include ..\lib\Util.ahk
class Osd {
    static ShowText(*) => 0
    static RaiseOverlays() => 0
}

class WatchTest extends Layout {
    static events := 0
    static ticks := 0
    static OnBrowserEvent(event, hwnd, *) {
        if event = 12345
            this.events++
    }
    static ApplyReady(job, launching) => 0
    static ResumeRestore() {
        this.ticks++
    }
}

TestWatch() {
    msg := ShellEventMessage()
    Check(msg != 0, "register shell events")
    wx := {exe:"WeChatAppEx.exe", cls:"Chrome_WidgetWin_0", instance:""}
    loop 100 {
        job := {pending:Map(1,wx)}
        WatchTest.BeginRestore(job)
        if A_Index < 100
            SetTimer(job.timer, -500)
    }
    wx.cls := "NoSuchBrowserClass"
    job.matches := Map(), job.avail := [], job.deadline := A_TickCount - 1
    job.pending[2] := {exe:"ye-no-such-app.exe", cls:"missing", instance:""}
    WatchTest.UpdateRestore(job)
    Check(job.pending.Count = 1 && job.pending.Has(1), "expired app removed while waiting for link")
    PostMessage(msg, 12345, 0,, A_ScriptHwnd)
    Sleep 600
    Check(WatchTest.events = 1 && !WatchTest.ticks, "single listener, old timers cancelled")
    WatchTest.StopRestore()
    PostMessage(msg, 12345, 0,, A_ScriptHwnd)
    Sleep 50
    Check(WatchTest.events = 1 && !WatchTest.activeRestore, "listener removed")
}

class MockLayoutApps extends LayoutApps {
    static calls := []
    static windows := []
    static Launch(e, cache) {
        this.calls.Push(e)
        if e.exe = "failed.exe"
            throw Error("mock launch failure")
        return true
    }
    static Candidates(pending, claimed) {
        windows := []
        for w in this.windows
            if !claimed.Has(w.hwnd)
                windows.Push(w)
        return windows
    }
}

TestApps() {
    tmpBat := A_Temp "\ye-menu-" DllCall("GetCurrentProcessId") ".bat"
    FileAppend("@echo off`ntitle 本地服务`n", tmpBat, "UTF-8")
    origScripts := Config.Layout.terminalScripts
    Config.Layout.terminalScripts := Map("本地服务", tmpBat)
    try {
        chrome := {exe: "chrome.exe", cls: "Chrome_WidgetWin_1", instance: "", program: ""}
        failed := chrome.Clone(), failed.exe := "failed.exe"
        slow := chrome.Clone(), slow.exe := "slow.exe"
        menu := Terminal("10:11", "本地服务")
        ssh := Terminal("20:21", "root@vm-a")
        db := Terminal("30:31", "MariaDB-3306")
        nav := {exe: "navicat.exe"}
        early := MockLayoutApps.StartMissing([ssh, nav], Map(), [], true)
        Check(early.Count = 1 && early[2] = nav && MockLayoutApps.calls.Length = 1, "start Navicat independently, reserve SSH for XPipe")
        MockLayoutApps.calls := []
        entries := [failed, slow, menu, chrome, ssh, db]
        remote := ssh.Clone(), remote.hwnd := 100
        avail := [remote]
        matches := Layout.MatchWindows(entries, avail)
        pending := MockLayoutApps.StartMissing(entries, matches, avail)
        Check(MockLayoutApps.calls.Length = 4 && pending.Count = 3, "continue after throw, skip unbound terminals")
        browser := chrome.Clone(), browser.hwnd := 101, browser.used := false
        dashboard := Terminal("40:41", "本地服务 [menu-234]")
        dashboard.hwnd := 102, dashboard.used := false
        MockLayoutApps.windows := [browser, dashboard]
        MockLayoutApps.Poll(pending, matches, avail)
        Check(pending.Count = 1 && pending.Has(2), "fast windows ready while slow app pending")
        Check(matches[3] = dashboard && matches[4] = browser && matches[5] = remote, "preserve other slots")
        Check(!MockLayoutApps.StartMissing([menu, chrome], Map(1, dashboard, 2, browser), []).Count, "do not relaunch")
        Check(MockLayoutApps.calls.Length = 4, "no duplicate launches")
        wx := chrome.Clone(), wx.exe := "WeChatAppEx.exe", wx.cls := "Chrome_WidgetWin_0"
        pending := MockLayoutApps.StartMissing([wx], Map(), [])
        Check(pending.Count = 1 && MockLayoutApps.calls.Length = 4, "wait for WeChat link without running helper")
        main := {exe:"Weixin.exe", cls:"Qt", instance:"", title:"微信", hwnd:105}
        moments := main.Clone(), moments.title := "朋友圈", moments.hwnd := 106
        login := main.Clone(), login.title := ""
        pair := [moments, main]
        found := Layout.MatchWindows(pair, [login, main])
        Check(found.Count = 1 && found[2] = main, "reserve WeChat main window")
        waiting := MockLayoutApps.StartMissing(pair, found, [main])
        Check(waiting.Has(1) && MockLayoutApps.calls.Length = 4, "never launch WeChat for Moments")
        moments.used := false
        MockLayoutApps.windows := [moments]
        MockLayoutApps.Poll(waiting, found, [])
        Check(!waiting.Count && found[1] = moments, "late Moments window")
        other := wx.Clone(), other.hwnd := 103, other.used := false, other.cls := "other"
        MockLayoutApps.windows := [other]
        links := Map()
        MockLayoutApps.Poll(pending, links, [])
        Check(pending.Count = 1, "ignore unrelated helper window")
        link := wx.Clone(), link.hwnd := 104, link.used := false
        MockLayoutApps.windows.Push(link)
        MockLayoutApps.Poll(pending, links, [])
        Check(!pending.Count && links[1] = link, "match later WeChat browser")
        Check(!LayoutApps.ValidPath("other.exe", A_AhkPath), "snapshot executable must match")
        Check(LayoutApps.SavedPath(ssh) = "", "never relaunch a generic terminal")
        if !A_IsCompiled {
            SplitPath(A_AhkPath, &exe)
            app := Terminal("", "")
            app.exe := exe, app.cls := "AutoHotkey", app.hwnd := A_ScriptHwnd
            TestLayout.windows := [app]
            DetectHiddenWindows(true)
            try TestLayout.Save("app")
            finally DetectHiddenWindows(false)
            saved := TestLayout.ReadEntries("app")[1]
            Check(saved.program = A_AhkPath && LayoutApps.Resolve(saved, {}) = A_AhkPath, "executable path round trip")
        }
    } finally {
        Config.Layout.terminalScripts := origScripts
        try FileDelete(tmpBat)
    }
    TestScriptDiscovery()
}

TestScriptDiscovery() {
    root := A_Temp "\ye-scripts-" DllCall("GetCurrentProcessId")
    DirCreate(root "\sub")
    origDirs := Config.Layout.terminalScriptDirs
    origMap := Config.Layout.terminalScripts
    try {
        FileAppend("@echo off`ntitle Alpha Panel`n", root "\alpha.bat", "UTF-8")
        FileAppend("@echo off`nif /i `"%~1`"==`"managed`" goto m`nexit /b`n:m`ntitle SubOnly`n", root "\subonly.bat", "UTF-8")
        FileAppend("@echo off`ntitle !DYNAMIC!`n", root "\dyn.cmd", "UTF-8")
        FileAppend("@echo off`nnode `"%~dp0sub\app.mjs`" %*`n", root "\panel.bat", "UTF-8")
        FileAppend("enableShortcuts({ title: '节点面板', keys: 'jk' })`n", root "\sub\app.mjs", "UTF-8")
        FileAppend("$Host.UI.RawUI.WindowTitle = 'PS面板'`n", root "\ps_panel.ps1", "UTF-8")
        FileAppend("[Console]::Title = `"PS控制台`"`n", root "\ps_console.ps1", "UTF-8")
        FileAppend("$Host.UI.RawUI.WindowTitle = `"$dyn`"`n", root "\ps_dyn.ps1", "UTF-8")
        FileAppend("# @title 注解PS`nWrite-Host hi`n", root "\ps_annot.ps1", "UTF-8")
        FileAppend(":: @title 注解BAT`necho hi`n", root "\bat_annot.bat", "UTF-8")
        FileAppend("@echo off`ntitle DupTitle`n", root "\dup1.bat", "UTF-8")
        FileAppend("@echo off`ntitle DupTitle`n", root "\sub\dup2.bat", "UTF-8")
        FileAppend("@echo off`necho no title`n", root "\notitle.bat", "UTF-8")

        Config.Layout.terminalScriptDirs := [root]
        Config.Layout.terminalScripts := Map("Alpha Panel", "", "手动覆盖", root "\bat_annot.bat")
        cache := {}
        Check(LayoutApps.ResolveTerminalScript("Alpha Panel", cache) = "", "manual empty disables scan")
        Check(LayoutApps.ResolveTerminalScript("手动覆盖", cache) = root "\bat_annot.bat", "manual override wins")
        Check(LayoutApps.ResolveTerminalScript("节点面板", cache) = root "\panel.bat", "node enableShortcuts discovery")
        Check(LayoutApps.ResolveTerminalScript("PS面板", cache) = root "\ps_panel.ps1", "ps1 WindowTitle discovery")
        Check(LayoutApps.ResolveTerminalScript("PS控制台", cache) = root "\ps_console.ps1", "ps1 Console::Title discovery")
        Check(LayoutApps.ResolveTerminalScript("注解PS", cache) = root "\ps_annot.ps1", "ps1 @title comment discovery")
        Check(LayoutApps.ResolveTerminalScript("注解BAT", cache) = root "\bat_annot.bat", "bat @title comment discovery")
        Check(LayoutApps.ResolveTerminalScript("SubOnly", cache) = "", "skip title after exit/label")
        Check(LayoutApps.ResolveTerminalScript("DupTitle", cache) = "", "skip conflicting duplicate titles")
        Check(LayoutApps.ResolveTerminalScript("!DYNAMIC!", cache) = "", "skip dynamic cmd title")
        Check(LayoutApps.ResolveTerminalScript("$dyn", cache) = "", "skip dynamic ps1 title")

        Check(LayoutApps.ResolveTerminalScript("ALPHA PANEL", cache) = "", "case insensitive block")
        Check(LayoutApps.WithinRoot(root "\sub\dup2.bat", root), "normal child accepted")
        Check(!LayoutApps.WithinRoot(root "\alpha.bat", root "\sub"), "reject outside directory")
        FileAppend("$Host.UI.RawUI.WindowTitle = 'Dev' + $env:COMPUTERNAME", root "\concat.ps1", "UTF-8")
        Check(LayoutApps.ScriptTitle(root "\concat.ps1") = "", "reject concatenated PowerShell title")
        FileAppend("process.title = 'Dev' + suffix", root "\concat.js", "UTF-8")
        Check(LayoutApps.NodeTitle(root "\concat.js") = "", "reject concatenated Node title")
        IniWrite(root "|" root "\sub", Features.path, "Layout", "ScriptDirs")
        Check(LayoutApps.ScriptDirs().Length = 2, "legacy settings")
        alias := "build | test=%7C"
        item := alias "=" root "\notitle.bat"
        LayoutApps.SaveScriptDirs([root, item])
        dirs := LayoutApps.ScriptDirs()
        Check(dirs.Length = 2 && dirs[2] == item, "settings round trip")
        cache := {}
        script := LayoutApps.ResolveTerminalScript(alias, cache)
        Check(script = root "\notitle.bat", "manual title binding")
        Check(InStr(LayoutApps.TerminalCommand("wt.exe", script, cache), '--suppressApplicationTitle --title "' alias '"'), "force alias")
        script := LayoutApps.ResolveTerminalScript("节点面板", cache)
        Check(InStr(LayoutApps.TerminalCommand("wt.exe", script, cache), "--useApplicationTitle"), "no stale alias")
        Check(!LayoutApps.SafeTitle('bad"title') && !LayoutApps.SafeTitle("bad;title"), "reject invalid title")
        LayoutApps.SaveScriptDirs([])
        Check(!LayoutApps.ScriptDirs().Length, "empty settings override defaults")

        direct := LayoutApps.ScanTerminalScripts([root, root "\dup1.bat", "自定义=标题=" root "\notitle.bat"])
        Check(direct["DupTitle"] = root "\dup1.bat", "direct script file overrides directory conflict")
        Check(direct["自定义=标题"] = root "\notitle.bat", "explicit title=path supports equals in title")

        psCmd := LayoutApps.TerminalCommand("wt.exe", root "\ps_panel.ps1", {powershell: "C:\pwsh.exe"})
        Check(InStr(psCmd, '-ExecutionPolicy Bypass -File "' root '\ps_panel.ps1"') && InStr(psCmd, '"C:\pwsh.exe"'), "ps1 launch command")
        batCmd := LayoutApps.TerminalCommand("wt.exe", root "\panel.bat", {})
        Check(InStr(batCmd, '/d /c "panel.bat"'), "bat launch command")

        Check(LayoutApps.ValidAppsFolder("shell:AppsFolder\OpenAI.Codex_2p2nqsd0c76g0!App"), "valid AppsFolder AUMID")
        Check(!LayoutApps.ValidAppsFolder("shell:AppsFolder\bad;cmd!App"), "reject unsafe AppsFolder")
        uwp := {exe: "ChatGPT.exe", cls: "Chrome_WidgetWin_1", program: "shell:AppsFolder\OpenAI.Codex_2p2nqsd0c76g0!App"}
        Check(LayoutApps.Resolve(uwp, {}) = uwp.program, "saved AppsFolder round trip")
    } finally {
        Config.Layout.terminalScriptDirs := origDirs
        Config.Layout.terminalScripts := origMap
        try FileDelete(Features.path)
        try DirDelete(root, true)
    }
}

class StartupTest extends XPipe {
    static probes := 0
    static HandleStartup(state) => ++this.probes >= 2
}

TestStartup() {
    Check(!XPipe.UpdateButton(Map("忽略", 1)), "do not touch unrelated dialogs")
    Check(XPipe.UpdateButton(Map("忽略", 2, "查看更新", 3)) = 2, "only invoke ignore")
    Check(!XPipe.UpdateButton(Map("忽略", 0, "查看更新", 3)), "skip ambiguous ignore")
    Check(!XPipe.SavedMain([{exe:"WindowsTerminal.exe"}, {exe:"navicat.exe"}]), "power excludes XPipe")
    Check(XPipe.SavedMain([{exe:"xpiped.exe"}]), "preserve saved XPipe main")
    Check(!XPipe.MainReady(Map("忽略", 1, "查看更新", 1)), "leave dialog alone")
    Check(XPipe.MainReady(Map("连接", 1, "设置", 1)), "recognize loaded main window")
    StartupTest.WatchUpdate()
    first := StartupTest.updateTimer
    StartupTest.WatchUpdate()
    Check(first != StartupTest.updateTimer && !StartupTest.probes, "replace watcher without waiting")
    StartupTest.updateTimer.Call()
    Check(!!StartupTest.updateTimer, "keep watching until popup appears")
    StartupTest.updateTimer.Call()
    Check(!StartupTest.updateTimer && StartupTest.probes = 2, "stop after ignore")
    StartupTest.WatchUpdate()
    StartupTest.CheckUpdate({deadline: 0})
    Check(!StartupTest.updateTimer && StartupTest.probes = 2, "stop on timeout")
}

class MockXPipe extends XPipe {
    static calls := []
    static watches := 0
    static WatchUpdate(background) => this.watches++
    static Launch(w, jobs, power := false) {
        this.calls.Push({target: w, jobs: jobs, power: power})
        result := w ? w.Clone() : Terminal("80:81", jobs[1].title)
        result.tabs := w ? w.tabs.Clone() : []
        for job in jobs
            result.tabs.Push({title: job.title, selected: false, id: "new"})
        return result
    }
}

TestReconnect(saved, path) {
    IniWrite("group/alpha", path, "XPipe", "root@vm-a")
    IniWrite("beta prod", path, "XPipe", "root@vm-b")
    for name in ["--help", "wild*", "bad`; new-tab cmd", 'a"b', "a`nb"]
        Check(!XPipe.ValidName(name), "reject unsafe connection names")
    Check(XPipe.ValidName("分组/服务器 1"), "Unicode connection name")
    Check(XPipe.Titles(saved).Length = 2, "skip non SSH tabs")
    a := saved.tabs[1], b := saved.tabs[2]
    db := Terminal("81:82", "MariaDB-3306")
    m := Layout.MatchWindows([saved], [db])
    MockXPipe.Complete([saved], [db], m, path, true)
    call := MockXPipe.calls[1]
    Check(call.power && MockXPipe.watches = 1, "launch power with background watcher")
    Check(!call.target && call.jobs.Length = 2 && !db.used, "create separate window")
    Check(call.jobs[1].name = "group/alpha" && call.jobs[2].name = "beta prod", "saved tab order")
    cmd := XPipe.Command("wt.exe", "C:\Program Files\xpipe.exe", false, call.jobs)
    Check(InStr(cmd, "-w new") && InStr(cmd, '; new-tab ') && InStr(cmd, 'launch "beta prod"'), "quoted batch")
    window := m[1]
    MockXPipe.Complete([saved], [window], m, path, true)
    Check(MockXPipe.watches = 2, "watch even with existing SSH tabs")
    Check(MockXPipe.calls.Length = 1, "idempotent restore")
    window.tabs := [a, a]
    MockXPipe.Complete([saved], [window], m, path)
    call := MockXPipe.calls[2]
    Check(call.target = window && call.jobs.Length = 1 && call.jobs[1].title = b.title, "two A only need B")
    Check(InStr(XPipe.Command("wt.exe", "xpipe.exe", true, call.jobs), "-w 0 new-tab"), "append to existing")
    window := Terminal("82:83", b.title)
    window.tabs := [b]
    m := Layout.MatchWindows([saved], [window])
    MockXPipe.Complete([saved], [window], m, path)
    call := MockXPipe.calls[3]
    Check(call.target = window && call.jobs.Length = 1 && call.jobs[1].title = a.title, "only B open")
    Check(XPipe.Missing([b.title, b.title], window).Length = 1, "saved duplicates counted")
    IniDelete(path, "XPipe", b.title)
    IniWrite("bad*", path, "XPipe", a.title)
    result := MockXPipe.Complete([saved], [], Map(), path)
    Check(MockXPipe.calls.Length = 3 && InStr(result, "未绑定"), "skip invalid and missing bindings")
}

Terminal(id, title) {
    return {exe: "WindowsTerminal.exe", cls: "CASCADIA_HOSTING_WINDOW_CLASS",
        instance: id, title: Layout.TerminalTitle(title), tabs: [],
        mon: 1, rx: 0, ry: 0, rw: 0.5, rh: 1, minmax: 0, topmost: 0, alpha: 255}
}

checks := 0
Check(ok, label) {
    global checks
    checks++
    if !ok
        throw Error(label)
}

try {
    cap := "故障重启 @power (power_prod) - 查询"
    Check(NavicatQuery.Caption(cap " - Navicat Premium") == cap, "query caption")
    Check(!NavicatQuery.Caption("Navicat Premium"), "objects page")
    Check(!NavicatQuery.Caption("表 @power (power_prod) - 表 - Navicat Premium"), "ignore tables")
    nav := Terminal("", cap)
    nav.exe := "navicat.exe", nav.cls := "TNavicatMainForm"
    TestLayout.windows := [nav]
    TestLayout.Save("nav")
    savedNav := TestLayout.ReadEntries("nav")[1]
    Check(savedNav.title == cap && savedNav.instance = "", "Navicat query round trip")
    Check(!Layout.PickMatchingWindow([{exe:nav.exe,cls:"dialog",used:false}],savedNav), "ignore Navicat dialogs")
    TestStartup()
    TestApps()
    TestWatch()
    localMenu := Terminal("10:11", "本地服务 [menu-25136]")
    ssh := Terminal("20:21", "root@vm-a:~")
    db := Terminal("10:12", "MariaDB-3306")
    TestLayout.windows := [localMenu, ssh]
    TestLayout.Save("d")
    entries := TestLayout.ReadEntries("d")
    Check(entries[1].title == "本地服务" && entries[2].title == "root@vm-a", "stable titles")
    Check(entries[1].instance == "10:11" && entries[2].instance == "20:21", "saved identities")

    otherTab := Terminal("20:21", "root@vm-b:/tmp")
    for order in [[db, otherTab, localMenu], [otherTab, db, localMenu], [localMenu, db, otherTab]] {
        m := Layout.MatchWindows(entries, order)
        Check(m[1] = localMenu && m[2] = otherTab && !db.used, "z-order / changed tab")
    }
    reopened := Terminal("30:31", "管理员:  本地服务 [menu-9000]")
    remote := Terminal("40:41", "root@vm-a:/srv")
    m := Layout.MatchWindows(entries, [db, remote, reopened])
    Check(m[1] = reopened && m[2] = remote, "reopened menu and SSH")
    m := Layout.MatchWindows(entries, [db, remote])
    Check(m.Count = 1 && m[2] = remote && !db.used, "missing menu")
    m := Layout.MatchWindows(entries, [db, reopened, Terminal("50:51", "本地服务"), Terminal("20:99", "root@vm-b:~")])
    Check(!m.Count, "ambiguous title and different host")
    m := Layout.MatchWindows([remote, ssh], [ssh, Terminal("70:71", "root@vm-a:~")])
    Check(m[2] = ssh && m[1].instance = "70:71", "reserve existing instances first")

    tabA := {id: "42.1", title: "root@vm-a", selected: true}
    tabB := {id: "42.2", title: "root@vm-b", selected: false}
    tabC := {id: "42.3", title: "build | test", selected: false}
    ssh.tabs := [tabA, tabB, tabC]
    TestLayout.windows := [localMenu, ssh]
    TestLayout.Save("tabs")
    saved := TestLayout.ReadEntries("tabs")[2]
    TestReconnect(saved, TestLayout.iniPath)
    Check(saved.tabs.Length = 3 && saved.tabs[1].selected && !saved.tabs[2].selected, "selected tab stored")
    Check(saved.tabs[3].title == tabC.title && saved.tabs[1].id == tabA.id, "tab names and IDs")
    otherTab.tabs := [tabB, tabA]
    Check(Layout.FindTab(saved, otherTab) = tabA, "reordered tabs")
    Check(Layout.FindTab(entries[2], otherTab) = tabA, "previous layout with title only")
    recreated := Terminal("60:61", "root@vm-b:~")
    recreated.tabs := [tabB, {id: "42.4", title: "root@vm-a", selected: false}]
    Check(Layout.MatchWindows([saved], [db, recreated])[1] = recreated, "inactive tab after reopen")
    Check(Layout.FindTab(saved, recreated) = recreated.tabs[2], "match by host after reopen")
    Check(Layout.MatchWindows([saved], [recreated, remote])[1] = remote, "prefer window already showing host")
    otherTab.tabs := [tabB]
    Check(!Layout.RestoreTab(saved, otherTab), "missing tab")
    active := {id: "42.5", title: "root@vm-a", selected: true}
    original := {id: tabA.id, title: "root@vm-a", selected: false}
    otherTab.tabs := [active, original]
    Check(Layout.FindTab(saved, otherTab) = original, "saved ID beats active duplicate")
    recreated.tabs := [original, active]
    recreated.title := active.title
    Check(Layout.FindTab(saved, recreated) = active, "keep active duplicate after reopen")
    Check(Layout.MatchWindows([saved], [db, recreated])[1] = recreated, "duplicate tabs still restore window")
    recreated.title := tabB.title
    recreated.tabs := [{id: tabB.id, title: tabB.title, selected: true}, original,
        {id: "42.6", title: original.title, selected: false}]
    Check(Layout.FindTab(saved, recreated) = original, "first matching inactive duplicate")
    background := Terminal("80:81", "root@vm-b:~")
    background.tabs := recreated.tabs
    Check(Layout.MatchWindows([saved], [recreated, background])[1] = recreated, "first window with inactive host")
    TestLayout.windows := [localMenu]
    TestLayout.Save("tabs")
    Check(IniRead(TestLayout.iniPath, "tabs", "tab2_1", "") = "", "overwrite clears old tabs")

    TestLayout.windows := [Terminal("10:15", "build | test`r`nline")]
    TestLayout.Save("pipes")
    Check(TestLayout.ReadEntries("pipes")[1].title == "build | test line", "INI separators")
    IniWrite("count=1`nw1=WindowsTerminal.exe|CASCADIA_HOSTING_WINDOW_CLASS|1|0|0|1|1|0|0|255", TestLayout.iniPath, "old")
    legacy := TestLayout.ReadEntries("old")
    Check(Layout.MatchWindows(legacy, [db, ssh])[1] = db, "legacy snapshot")
    TestLayout.Save("空布局", true, , "pipes")
    TestLayout.Save("snapshot", false, , "空布局")
    Check(InStr(IniRead(TestLayout.iniPath), "pipes`n空布局`nsnapshot`nold"), "insert directly below selected layout")
    Check(TestLayout.ReadEntries("空布局").Length = 0 && TestLayout.ReadEntries("snapshot")[1].title == "build | test line", "insert empty and captured layouts")
    TestLayout.Save("last", true, , "old")
    Check(TestLayout.ListNames()[-1] == "last" && TestLayout.ReadEntries("old").Length = 1, "insert after last preserves previous layout")
    app := {exe: "Code.exe", cls: "old", instance: ""}
    candidate := {exe: "code.exe", cls: "new", instance: ""}
    Check(Layout.MatchWindows([app], [candidate])[1] = candidate, "ordinary exe fallback")
    FileAppend("PASS " checks " checks`n", "*")
} catch as e {
    FileAppend("FAIL " e.Message "`n" e.Stack "`n", "**", "UTF-8")
    ExitApp 1
} finally {
    if FileExist(TestLayout.iniPath)
        FileDelete(TestLayout.iniPath)
}
