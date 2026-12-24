; ==============================================================================
; modules/PortCheck.ahk - 端口占用查询工具
;
; 一步完成 netstat -ano + WMI 进程详情查询, 直接展示端口对应的
; 进程名、完整路径与启动命令行, 支持一键强杀 / 打开目录 / 复制信息。
;
; 热键:
;   Alt+Shift+P    打开查询窗口 (剪贴板为端口号时自动预填并查询)
;
; 用法:
;   输入端口号 (如 8080 或 :8080)  -> 精确查询该端口的 TCP/UDP 占用
;   输入关键字 (如 node / java)    -> 按进程名或命令行过滤端口
;   留空直接回车                   -> 列出本机全部 LISTENING 监听端口
; ==============================================================================

class PortCheck {
    static gui      := ""
    static edQuery  := ""
    static lv       := ""
    static edDetail := ""
    static txtStat  := ""
    static procMap  := Map()
    static rowMap   := Map()
    static wmi      := ""

    static Start() {
        Features.Bind("PortCheck.Open", "!+p", (*) => this.Open())
    }

    static Open() {
        this.Close()

        g := Gui("+AlwaysOnTop +Resize -MinimizeBox -MaximizeBox", "端口占用查询")
        g.SetFont("s9.5", "Microsoft YaHei")

        g.Add("Text", "xm ym+4", "端口 / 进程:")
        edQ := g.Add("Edit", "x+8 ym w220")
        g.Add("Button", "x+8 ym-1 w95 Default", "查询 (Enter)").OnEvent("Click", (*) => this.Query())
        g.Add("Button", "x+6 ym-1 w85", "全部监听").OnEvent("Click", (*) => this.QueryAll())
        stat := g.Add("Text", "x+14 ym+4 w210 Right", "留空回车 = 全部监听端口")

        lv := g.Add("ListView", "xm y+10 w760 r12 Grid -Multi"
                  , ["协议", "本地地址", "状态", "PID", "进程名", "命令行 / 路径"])
        lv.ModifyCol(1, 48)
        lv.ModifyCol(2, 155)
        lv.ModifyCol(3, 95)
        lv.ModifyCol(4, 65)
        lv.ModifyCol(5, 130)
        lv.ModifyCol(6, 245)
        lv.OnEvent("ItemSelect",  (*) => this.UpdateDetail())
        lv.OnEvent("DoubleClick", (*) => this.CopyPid())

        detail := g.Add("Edit", "xm y+8 w760 r3 ReadOnly -Wrap HScroll")

        g.Add("Button", "xm y+8 w110", "强杀进程 (PID)").OnEvent("Click", (*) => this.KillSelected())
        g.Add("Button", "x+8 yp w90",  "复制 PID").OnEvent("Click", (*) => this.CopyPid())
        g.Add("Button", "x+8 yp w100", "复制命令行").OnEvent("Click", (*) => this.CopyCmd())
        g.Add("Button", "x+8 yp w115", "打开所在目录").OnEvent("Click", (*) => this.OpenDir())

        g.OnEvent("Escape", (*) => this.Close())
        g.OnEvent("Close",  (*) => this.Close())

        this.gui      := g
        this.edQuery  := edQ
        this.lv       := lv
        this.edDetail := detail
        this.txtStat  := stat

        ; 剪贴板里正好是合法端口号 (1~65535) 时自动预填并查询
        clip := Trim(A_Clipboard)
        clip := LTrim(clip, ":")
        autoRun := false
        if RegExMatch(clip, "^\d{1,5}$") {
            pNum := Integer(clip)
            if (pNum >= 1 && pNum <= 65535) {
                edQ.Value := String(pNum)
                autoRun := true
            }
        }

        ; 以初始控件位置为基准，避免反复缩放时累积舍入误差。
        g.Show("Hide")
        g.GetClientPos(, , &baseW, &baseH)
        lv.GetPos(, , &listW, &listH)
        detail.GetPos(, &detailY)
        stat.GetPos(&statX)
        buttons := []
        for ctrl in g {
            if ctrl.Type = "Button" {
                ctrl.GetPos(, &y)
                if y > detailY
                    buttons.Push({ctrl: ctrl, y: y})
            }
        }
        g.Opt("+MinSize" Ceil(statX + 180 + g.MarginX) "x" Ceil(baseH - listH + 120))
        g.OnEvent("Size", ResizeControls)
        ResizeControls(win, state, width, height) {
            if state = -1
                return
            dx := width - baseW
            dy := height - baseH
            stat.Move(, , width - statX - win.MarginX)
            stat.Redraw() ; 右对齐文字随宽度变化，需重绘整个标签以清除旧字形
            lv.Move(, , listW + dx, listH + dy)
            lv.ModifyCol(6, Max(150, 245 + dx))
            detail.Move(, detailY + dy, listW + dx)
            for btn in buttons
                btn.ctrl.Move(, btn.y + dy)
        }
        g.Show()
        edQ.Focus()
        if autoRun
            this.Query()
    }

    static Close(*) {
        if !IsObject(this.gui)
            return
        try this.gui.Destroy()
        this.gui      := ""
        this.edQuery  := ""
        this.lv       := ""
        this.edDetail := ""
        this.txtStat  := ""
    }

    static QueryAll() {
        if !IsObject(this.edQuery)
            return
        this.edQuery.Value := ""
        this.Query()
    }

    static Query() {
        if !IsObject(this.lv)
            return

        q := Trim(this.edQuery.Value)
        qNoColon := LTrim(q, ":")
        mode := "all"
        if (q = "")
            mode := "all"
        else if RegExMatch(qNoColon, "^\d{1,5}$")
            mode := "port"
        else
            mode := "keyword"

        this.txtStat.Value := "查询中..."
        this.lv.Delete()
        this.edDetail.Value := ""
        this.procMap := Map()
        this.rowMap  := Map()

        raw := this.RunNetstat()
        if (raw = "") {
            this.txtStat.Value := "netstat 执行失败"
            return
        }

        candidates := []
        pids := Map()

        Loop Parse raw, "`n", "`r" {
            line := A_LoopField
            proto := "", localAddr := "", portStr := "", foreign := "", state := "", pid := 0

            if RegExMatch(line, "^\s*(TCP)\s+(\S+):(\d+)\s+(\S+)\s+(\S+)\s+(\d+)\s*$", &m) {
                proto     := m[1]
                localAddr := m[2] ":" m[3]
                portStr   := m[3]
                foreign   := m[4]
                state     := m[5]
                pid       := Integer(m[6])
            } else if RegExMatch(line, "^\s*(UDP)\s+(\S+):(\d+)\s+(\S+)\s+(\d+)\s*$", &m) {
                proto     := m[1]
                localAddr := m[2] ":" m[3]
                portStr   := m[3]
                foreign   := m[4]
                state     := "-"
                pid       := Integer(m[5])
            } else {
                continue
            }

            if (mode = "all" && state != "LISTENING")
                continue
            if (mode = "port" && portStr != qNoColon)
                continue

            candidates.Push({
                proto:   proto,
                local:   localAddr,
                port:    Integer(portStr),
                foreign: foreign,
                state:   state,
                pid:     pid
            })
            pids[pid] := true
        }

        this.procMap := this.FetchProcesses(pids)

        ; 关键字模式下按进程名或命令行二次过滤
        rows := []
        if (mode = "keyword") {
            needle := StrLower(q)
            for r in candidates {
                info := this.GetProcInfo(r.pid)
                if (InStr(StrLower(info.name), needle) || InStr(StrLower(info.cmd), needle))
                    rows.Push(r)
            }
        } else {
            rows := candidates
        }

        ; 排序: LISTENING 优先, 其次按端口号升序
        this.SortRows(rows)

        this.lv.Opt("-Redraw")
        for r in rows {
            info := this.GetProcInfo(r.pid)
            preview := info.cmd != "" ? info.cmd : info.path
            this.lv.Add(, r.proto, r.local, r.state, r.pid, info.name, preview)
            key := r.proto "|" r.local "|" r.state "|" r.pid
            this.rowMap[key] := r
        }
        this.lv.Opt("+Redraw")

        this.txtStat.Value := "共 " rows.Length " 条结果"
        if (rows.Length > 0) {
            this.lv.Modify(1, "Select Focus")
            this.UpdateDetail()
        } else {
            this.edDetail.Value := (mode = "port")
                ? "未找到端口 " qNoColon " 的占用记录。"
                : "未找到匹配记录。"
        }
    }

    static RunNetstat() {
        tmp := A_Temp "\ye_portcheck_" A_TickCount ".txt"
        try {
            RunWait(A_ComSpec ' /c netstat -ano > "' tmp '"', , "Hide")
            if !FileExist(tmp)
                return ""
            raw := FileRead(tmp)
            FileDelete(tmp)
            return raw
        } catch {
            try FileDelete(tmp)
            return ""
        }
    }

    static FetchProcesses(pids) {
        out := Map()
        if (pids.Count = 0)
            return out
        try {
            if !IsObject(this.wmi)
                this.wmi := ComObjGet("winmgmts:\\.\root\cimv2")

            if (pids.Count <= 25) {
                cond := ""
                for pid, _ in pids
                    cond .= (cond != "" ? " OR " : "") "ProcessId=" pid
                sql := "SELECT ProcessId, Name, ExecutablePath, CommandLine FROM Win32_Process WHERE " cond
            } else {
                sql := "SELECT ProcessId, Name, ExecutablePath, CommandLine FROM Win32_Process"
            }

            for p in this.wmi.ExecQuery(sql) {
                pid := Integer(p.ProcessId)
                if pids.Has(pid) {
                    out[pid] := {
                        name: p.Name           ? p.Name           : "",
                        path: p.ExecutablePath ? p.ExecutablePath : "",
                        cmd:  p.CommandLine    ? p.CommandLine    : ""
                    }
                }
            }
        } catch {
            this.wmi := ""
        }
        return out
    }

    static GetProcInfo(pid) {
        if this.procMap.Has(pid)
            return this.procMap[pid]
        if (pid = 0)
            return { name: "System Idle Process", path: "", cmd: "" }
        if (pid = 4)
            return { name: "System", path: "", cmd: "" }
        return { name: "(进程已退出或无权限)", path: "", cmd: "" }
    }

    ; 简单插入排序: LISTENING 置前, 同优先级按端口号升序
    static SortRows(rows) {
        n := rows.Length
        loop n - 1 {
            i := A_Index + 1
            cur := rows[i]
            j := i - 1
            while (j >= 1 && this.CompareRow(rows[j], cur) > 0) {
                rows[j + 1] := rows[j]
                j--
            }
            rows[j + 1] := cur
        }
    }

    static CompareRow(a, b) {
        pa := (a.state = "LISTENING") ? 0 : 1
        pb := (b.state = "LISTENING") ? 0 : 1
        if (pa != pb)
            return pa - pb
        return a.port - b.port
    }

    static GetSelectedRow() {
        if !IsObject(this.lv)
            return ""
        idx := this.lv.GetNext(0, "F")
        if !idx
            idx := this.lv.GetNext(0)
        if !idx
            return ""
        proto     := this.lv.GetText(idx, 1)
        localAddr := this.lv.GetText(idx, 2)
        state     := this.lv.GetText(idx, 3)
        pid       := Integer(this.lv.GetText(idx, 4))
        key       := proto "|" localAddr "|" state "|" pid
        row       := this.rowMap.Has(key) ? this.rowMap[key]
                   : { proto: proto, local: localAddr, state: state, foreign: "", pid: pid }
        return { row: row, info: this.GetProcInfo(pid) }
    }

    static UpdateDetail() {
        sel := this.GetSelectedRow()
        if !sel
            return
        r := sel.row
        info := sel.info
        txt := "进程: " info.name " (PID " r.pid ")  |  " r.proto " " r.state
             . "  |  " r.local (r.foreign != "" ? " -> " r.foreign : "") "`r`n"
             . "路径: " (info.path != "" ? info.path : "(无)") "`r`n"
             . "命令: " (info.cmd  != "" ? info.cmd  : "(无)")
        this.edDetail.Value := txt
    }

    static CopyPid() {
        sel := this.GetSelectedRow()
        if !sel
            return
        A_Clipboard := String(sel.row.pid)
        ShowTip("已复制 PID: " sel.row.pid, 1200)
    }

    static CopyCmd() {
        sel := this.GetSelectedRow()
        if !sel
            return
        val := sel.info.cmd != "" ? sel.info.cmd : sel.info.path
        if (val = "") {
            ShowTip("该进程无命令行或路径信息", 1500)
            return
        }
        A_Clipboard := val
        ShowTip("已复制命令行", 1200)
    }

    static OpenDir() {
        sel := this.GetSelectedRow()
        if !sel
            return
        path := sel.info.path
        if (path = "" || !FileExist(path)) {
            ShowTip("无法定位程序目录", 1500)
            return
        }
        Run('explorer.exe /select,"' path '"')
    }

    static KillSelected() {
        sel := this.GetSelectedRow()
        if !sel
            return
        pid  := sel.row.pid
        name := sel.info.name
        selfPid := DllCall("kernel32\GetCurrentProcessId", "UInt")
        if (pid <= 4 || pid = selfPid) {
            ShowTip("系统核心或脚本自身进程，拒绝强杀", 1800)
            return
        }
        ans := MsgBox("确认强杀以下进程？`n`n进程: " name "`nPID: " pid "`n端口: " sel.row.local
                    , "强杀进程确认", "YesNo Icon! Owner" this.gui.Hwnd)
        if (ans != "Yes")
            return
        try {
            if !ProcessClose(pid)
                RunWait('taskkill /F /PID ' pid, , "Hide")
            ShowTip("已强杀: " name " (PID " pid ")", 1800)
            Sleep 250
            this.Query()
        } catch as e {
            ShowTip("强杀失败: " e.Message, 2000)
        }
    }
}
