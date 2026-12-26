; ==============================================================================
; modules/ShutdownTimer.ahk - 定时关机 / 重启弹窗 (封装 shutdown -s/-r/-a)
;
; 支持两种输入 (多数情况自动识别, 无需手动切模式):
;   1) 倒计时:
;      y/year  m/month  w/week  d/day  h/hour  min  s  (纯数字默认按秒)
;      示例: 30min / 1h30min / 1.5h / 2d 12h / 1m / 1y / 3600
;   2) 指定时间:
;      日期 (yy/mm/dd 或 yyyy/mm/dd, 省略按今年/今月/今日, 过时自动顺延):
;        2026/12/13  /  26/12/13  /  12/15  /  /15  /  //15
;      时间 (hh:mm:ss, 省略部分按 00 处理):
;        (留空)=00:00:00  12=12:00:00  12:13=12:13:00
;        :13=00:13:00     :13:=00:13:00  ::14=00:00:14
;      组合示例: 2026/12/13 12:13:14 / 2026/12/13 12 / 23:30 / :13 / ::14
;
; 热键:
;   大写键(F13)+F4      打开定时关机弹窗
; ==============================================================================

class ShutdownTimer {
    static gui        := ""
    static edInput    := ""
    static rbDuration := ""
    static rbAtTime   := ""
    static rbShut     := ""
    static rbReboot   := ""
    static txtStatus  := ""
    static txtPrev    := ""
    static txtCmd     := ""
    static clearTimer := ""
    static statusTimer := ""
    static scheduled  := ""
    static lastStatusStyle := ""

    static MAX_SECONDS := 315360000   ; Windows shutdown -t 上限 (10年)

    static Units := Map(
        "y", 31536000, "yr", 31536000, "yrs", 31536000, "year", 31536000, "years", 31536000,
        "m", 2592000,  "mo", 2592000,  "mos", 2592000,  "month", 2592000, "months", 2592000,
        "w", 604800,   "wk", 604800,   "wks", 604800,   "week", 604800,   "weeks", 604800,
        "d", 86400,    "day", 86400,   "days", 86400,
        "h", 3600,     "hr", 3600,     "hrs", 3600,     "hour", 3600,     "hours", 3600,
        "min", 60,     "mins", 60,     "minute", 60,    "minutes", 60,
        "s", 1,        "sec", 1,       "secs", 1,       "second", 1,      "seconds", 1
    )

    static Start() {
        Features.Bind("ShutdownTimer.Open", "F4", (*) => this.Open(), (*) => Nav.capsDown)
        this.SyncScheduled()
    }

    static BootEpoch() {
        return DateDiff(A_Now, "19700101000000", "Seconds") - (A_TickCount // 1000)
    }

    ; 直接通过 Windows Event Log (wevtapi.dll) 查询系统真实定时任务状态:
    ; 返回 { active, err, action("-s"|"-r"|""), recordId, createdTs }
    static QuerySystemShutdownInfo() {
        static wevt := DllCall("LoadLibrary", "Str", "wevtapi.dll", "Ptr")
        if !wevt
            return { active: false, err: true, action: "", recordId: "", createdTs: "" }
        query := "*[System[(EventID=1074 or EventID=1075 or EventID=6005)]]"
        ; 0x201 = EvtQueryChannelPath (0x1) | EvtQueryReverseDirection (0x200)
        hQuery := DllCall("wevtapi\EvtQuery", "Ptr", 0, "WStr", "System", "WStr", query, "UInt", 0x201, "Ptr")
        if !hQuery
            return { active: false, err: true, action: "", recordId: "", createdTs: "" }
        hEvt := 0, returned := 0
        ok := DllCall("wevtapi\EvtNext", "Ptr", hQuery, "UInt", 1, "Ptr*", &hEvt, "UInt", 300, "UInt", 0, "UInt*", &returned)
        DllCall("wevtapi\EvtClose", "Ptr", hQuery)
        if (!ok || returned < 1 || !hEvt)
            return { active: false, err: false, action: "", recordId: "", createdTs: "" }
        bufSize := 8192
        buf := Buffer(bufSize, 0)
        used := 0, propCnt := 0
        rendered := DllCall("wevtapi\EvtRender", "Ptr", 0, "Ptr", hEvt, "UInt", 1
                          , "UInt", bufSize, "Ptr", buf, "UInt*", &used, "UInt*", &propCnt)
        DllCall("wevtapi\EvtClose", "Ptr", hEvt)
        if !rendered
            return { active: false, err: true, action: "", recordId: "", createdTs: "" }
        xml := StrGet(buf, "UTF-16")
        if !RegExMatch(xml, "<EventID[^>]*>(\d+)</EventID>", &m)
            return { active: false, err: true, action: "", recordId: "", createdTs: "" }
        if (Integer(m[1]) != 1074)
            return { active: false, err: false, action: "", recordId: "", createdTs: "" }

        action := "-s"
        if RegExMatch(xml, "i)<Data[^>]*Name=['`"]param5['`"][^>]*>([^<]*)</Data>", &pm) {
            if (InStr(pm[1], "重新启动") || InStr(pm[1], "重启") || InStr(pm[1], "restart"))
                action := "-r"
        }
        recordId := RegExMatch(xml, "<EventRecordID>(\d+)</EventRecordID>", &rm) ? rm[1] : ""
        createdTs := ""
        if RegExMatch(xml, "SystemTime=['`"](\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})", &tm) {
            utcTs := tm[1] tm[2] tm[3] tm[4] tm[5] tm[6]
            tzOff := DateDiff(A_Now, A_NowUTC, "Seconds")
            createdTs := DateAdd(utcTs, tzOff, "Seconds")
        }
        return { active: true, err: false, action: action, recordId: recordId, createdTs: createdTs }
    }

    static QuerySystemShutdownMode() {
        info := this.QuerySystemShutdownInfo()
        if info.err
            return "err"
        return info.active ? info.action : ""
    }

    static RestoreScheduled() {
        return this.SyncScheduled()
    }

    static SyncScheduled() {
        sys := this.QuerySystemShutdownInfo()
        if (!sys.err && !sys.active) {
            this.ClearScheduled()
            return ""
        }

        targetTs   := IniRead(Features.path, "ShutdownTimer", "TargetTs", "")
        savedBoot  := IniRead(Features.path, "ShutdownTimer", "BootEpoch", "")
        savedAct   := IniRead(Features.path, "ShutdownTimer", "Action", "-s")
        savedRecId := IniRead(Features.path, "ShutdownTimer", "EventRecordID", "")
        actFlag    := (!sys.err && sys.active) ? sys.action : savedAct

        bootMatch := (savedBoot != "" && Abs(this.BootEpoch() - Integer(savedBoot)) <= 30)
        recMatch  := (sys.err || savedRecId = "" || sys.recordId = "" || savedRecId = sys.recordId)
        actMatch  := (sys.err || savedAct = sys.action)

        if (targetTs != "" && bootMatch && recMatch && actMatch) {
            rem := DateDiff(targetTs, A_Now, "Seconds")
            if (rem > 0) {
                recId := (savedRecId != "") ? savedRecId : sys.recordId
                this.MarkScheduled(rem, targetTs, false, actFlag, recId, sys.createdTs)
                return this.scheduled
            }
        }

        if (!sys.err && sys.active) {
            if (targetTs != "")
                this.ClearPersistedTask()
            this.scheduled := {
                active:    true,
                action:    actFlag,
                targetTs:  "",
                createdTs: sys.createdTs,
                recordId:  sys.recordId,
                source:    "external"
            }
            wasOn := Indicator.Status.Get("shutdown", false)
            Indicator.ShutdownAction := actFlag
            Indicator.SetStatus("shutdown", true)
            if (wasOn && IsObject(Indicator.layered))
                Indicator.Tick()
            return this.scheduled
        }

        this.scheduled := ""
        return ""
    }

    static GetScheduledInfo(sync := false) {
        if sync
            return this.SyncScheduled()
        if !IsObject(this.scheduled)
            return ""
        if (this.scheduled.targetTs != "" && DateDiff(this.scheduled.targetTs, A_Now, "Seconds") <= 0)
            return this.SyncScheduled()
        return this.scheduled
    }

    static ActionText(flag) => (flag = "-r") ? "重启" : "关机"

    static FormatTargetShort(targetTs) {
        if (SubStr(targetTs, 1, 8) = SubStr(A_Now, 1, 8))
            return "今天 " FormatTime(targetTs, "HH:mm:ss")
        if (SubStr(targetTs, 1, 4) = A_YYYY)
            return FormatTime(targetTs, "MM-dd HH:mm:ss")
        return FormatTime(targetTs, "yyyy-MM-dd HH:mm:ss")
    }

    ; 返回给弹窗 / 命令面板展示的状态对象 { active, action, text, shortText, color, hasCountdown }
    static GetStatusDisplay(sync := false) {
        info := this.GetScheduledInfo(sync)
        if !IsObject(info) {
            return {
                active:       false,
                action:       "",
                text:         "当前无已计划的定时关机 / 重启任务",
                shortText:    "",
                color:        "64748B",
                hasCountdown: false
            }
        }

        act := this.ActionText(info.action)
        col := (info.action = "-r") ? "D97706" : "DC2626"
        if (info.targetTs != "") {
            rem       := Max(0, DateDiff(info.targetTs, A_Now, "Seconds"))
            fullTime  := FormatTime(info.targetTs, "yyyy-MM-dd HH:mm:ss")
            shortTime := this.FormatTargetShort(info.targetTs)
            remStr    := this.FormatDuration(rem)
            return {
                active:       true,
                action:       act,
                text:         "当前已计划" act ": " fullTime " (剩余 " remStr ")",
                shortText:    "已计划" act ": " shortTime " (剩余 " remStr ")",
                color:        col,
                hasCountdown: true
            }
        }

        if (info.createdTs != "") {
            at := this.FormatTargetShort(info.createdTs)
            return {
                active:       true,
                action:       act,
                text:         "当前已有外部计划的" act "任务 (设定于 " at "，系统未提供预计时间)",
                shortText:    "已计划" act " (外部设定于 " at "，预计时间未知)",
                color:        col,
                hasCountdown: false
            }
        }
        return {
            active:       true,
            action:       act,
            text:         "当前已有外部计划的" act "任务 (系统未提供预计时间)",
            shortText:    "已计划" act " (外部设定，预计时间未知)",
            color:        col,
            hasCountdown: false
        }
    }

    static SaveInputPrefs(raw, flag, bareAsHour) {
        try {
            IniWrite('"' raw '"', Features.path, "ShutdownTimer", "LastInput")
            IniWrite(flag, Features.path, "ShutdownTimer", "LastAction")
            IniWrite(bareAsHour ? 1 : 0, Features.path, "ShutdownTimer", "LastBareAsHour")
        }
    }

    static SavePersistedTask(targetTs, flag := "-s", recordId := "") {
        try {
            IniWrite(targetTs, Features.path, "ShutdownTimer", "TargetTs")
            IniWrite(this.BootEpoch(), Features.path, "ShutdownTimer", "BootEpoch")
            IniWrite(flag, Features.path, "ShutdownTimer", "Action")
            if (recordId != "")
                IniWrite(recordId, Features.path, "ShutdownTimer", "EventRecordID")
            else
                IniDelete(Features.path, "ShutdownTimer", "EventRecordID")
        }
    }

    static ClearPersistedTask() {
        try {
            IniDelete(Features.path, "ShutdownTimer", "TargetTs")
            IniDelete(Features.path, "ShutdownTimer", "BootEpoch")
            IniDelete(Features.path, "ShutdownTimer", "Action")
            IniDelete(Features.path, "ShutdownTimer", "EventRecordID")
        }
    }

    static Open() {
        this.Close()

        g := Gui("+AlwaysOnTop -MinimizeBox -MaximizeBox", "定时关机 / 重启")
        g.SetFont("s9.5", "Microsoft YaHei")

        st := g.Add("Text", "xm ym w480 c64748B", "当前无已计划的定时关机 / 重启任务")

        g.Add("Text", "xm y+10", "输入倒计时 (30min / 1h30min) 或指定时间 (2026/12/13 23:30 / 12:13 / :13 / ::14):")
        ed := g.Add("Edit", "xm y+6 w480")
        ed.OnEvent("Change", (*) => this.UpdatePreview())

        ; 动作组
        rbS := g.Add("Radio", "xm y+10 Group Checked", "关机 (-s)")
        rbR := g.Add("Radio", "x+14 yp",               "重启 (-r)")
        ; 纯数字默认解释方式 (带单位或带 / : 时始终自动识别)
        rbD := g.Add("Radio", "x+36 yp Group Checked", "纯数字=倒计时(秒)")
        rbT := g.Add("Radio", "x+14 yp",               "纯数字=指定小时")

        for rb in [rbS, rbR, rbD, rbT]
            rb.OnEvent("Click", (*) => this.UpdatePreview())

        prev := g.Add("Text", "xm y+10 w480 r2"
                    , "倒计时: y/year m/month w/week d/day h/hour min s`n指定时间: [yy/mm/dd] [hh:mm:ss] (时间缺省 00, 日期缺省今天且过时顺延)")
        cmd  := g.Add("Text", "xm y+4 w480 c666666", "命令预览: shutdown -s -t <秒>")

        g.Add("Button", "xm y+12 w135 Default", "执行定时 (Enter)").OnEvent("Click", (*) => this.Execute())
        g.Add("Button", "x+10 yp w155",         "取消定时 (shutdown -a)").OnEvent("Click", (*) => this.CancelTask())
        g.Add("Button", "x+10 yp w80",          "关闭").OnEvent("Click", (*) => this.Close())

        g.OnEvent("Escape", (*) => this.Close())
        g.OnEvent("Close",  (*) => this.Close())

        this.gui             := g
        this.txtStatus       := st
        this.lastStatusStyle := ""
        this.edInput         := ed
        this.rbShut          := rbS
        this.rbReboot        := rbR
        this.rbDuration      := rbD
        this.rbAtTime        := rbT
        this.txtPrev         := prev
        this.txtCmd          := cmd

        this.RefreshStatusBar(true)
        g.Show()
        ; 记忆上次输入的字符与选项，并全选方便直接回车复用或直接覆盖输入
        lastInput  := IniRead(Features.path, "ShutdownTimer", "LastInput", "")
        lastAction := IniRead(Features.path, "ShutdownTimer", "LastAction", "-s")
        lastBare   := IniRead(Features.path, "ShutdownTimer", "LastBareAsHour", "0") = "1"
        if (lastAction = "-r")
            rbR.Value := 1
        if lastBare
            rbT.Value := 1
        if (lastInput != "") {
            ed.Value := lastInput
            this.UpdatePreview()
        }
        ed.Focus()
        SendMessage(0x00B1, 0, -1, ed.Hwnd)  ; EM_SETSEL 全选
    }

    static RefreshStatusBar(sync := false) {
        if !IsObject(this.txtStatus)
            return
        st := this.GetStatusDisplay(sync)
        styleKey := (st.active ? "1:" : "0:") st.color
        if (styleKey != this.lastStatusStyle) {
            this.lastStatusStyle := styleKey
            this.txtStatus.SetFont("s9.5 " (st.active ? "Bold" : "Norm") " c" st.color, "Microsoft YaHei")
        }
        if (this.txtStatus.Value != st.text)
            this.txtStatus.Value := st.text

        if IsObject(this.statusTimer) {
            SetTimer this.statusTimer, 0
            this.statusTimer := ""
        }
        if st.hasCountdown {
            this.statusTimer := () => this.RefreshStatusBar(false)
            SetTimer this.statusTimer, -(1000 - A_MSec)
        }
    }

    static Close(*) {
        if IsObject(this.statusTimer) {
            SetTimer this.statusTimer, 0
            this.statusTimer := ""
        }
        if !IsObject(this.gui)
            return
        if IsObject(this.edInput) {
            raw := Trim(this.edInput.Value)
            if (raw != "")
                this.SaveInputPrefs(raw, this.GetActionFlag(), this.BareAsHour())
        }
        try this.gui.Destroy()
        this.gui             := ""
        this.txtStatus       := ""
        this.lastStatusStyle := ""
        this.edInput         := ""
        this.rbDuration      := ""
        this.rbAtTime        := ""
        this.rbShut          := ""
        this.rbReboot        := ""
        this.txtPrev         := ""
        this.txtCmd          := ""
    }

    static GetActionFlag() {
        return (IsObject(this.rbReboot) && this.rbReboot.Value) ? "-r" : "-s"
    }

    static GetActionLabel() {
        return (IsObject(this.rbReboot) && this.rbReboot.Value) ? "重启" : "关机"
    }

    static BareAsHour() {
        return (IsObject(this.rbAtTime) && this.rbAtTime.Value) ? true : false
    }

    static UpdatePreview() {
        if !IsObject(this.edInput)
            return
        raw  := Trim(this.edInput.Value)
        flag := this.GetActionFlag()
        act  := this.GetActionLabel()

        if (raw = "") {
            this.txtPrev.Value := "倒计时: y/year m/month w/week d/day h/hour min s`n指定时间: [yy/mm/dd] [hh:mm:ss] (时间缺省 00, 日期缺省今天且过时顺延)"
            this.txtCmd.Value  := "命令预览: shutdown " flag " -t <秒>"
            return
        }

        parsed := this.ParseInput(raw, A_Now, this.BareAsHour())
        if !parsed.ok {
            this.txtPrev.Value := "输入无效: " parsed.err
            this.txtCmd.Value  := "命令预览: -"
            return
        }

        secs   := parsed.seconds
        target := FormatTime(parsed.targetTs, "yyyy-MM-dd HH:mm:ss")
        tag    := (parsed.kind = "at") ? "指定时间" : "倒计时"
        rolled := parsed.rolled ? " (过时已顺延)" : ""
        this.txtPrev.Value := "[" tag "] 预计" act ": " target rolled "`n倒计时: " this.FormatDuration(secs) " (" secs " 秒)"
        this.txtCmd.Value  := "命令预览: shutdown " flag " -t " secs
    }

    static Execute() {
        if !IsObject(this.edInput)
            return
        raw := Trim(this.edInput.Value)
        if (raw = "") {
            ShowTip("请输入倒计时或指定时间", 1500)
            return
        }

        parsed := this.ParseInput(raw, A_Now, this.BareAsHour())
        if !parsed.ok {
            ShowTip("输入无效: " parsed.err, 2200)
            return
        }

        secs := parsed.seconds
        flag := this.GetActionFlag()
        act  := this.GetActionLabel()
        this.SaveInputPrefs(raw, flag, this.BareAsHour())

        code := this.RunShutdown(flag " -t " secs)
        if (code = 1190) {
            cur := this.GetStatusDisplay(true)
            this.RefreshStatusBar(false)
            prompt := cur.active
                ? cur.text "`n`n是否取消旧任务并覆盖为新的定时？"
                : "当前已有已计划的关机/重启任务，是否取消旧任务并覆盖为新的定时？"
            ans := MsgBox(prompt, "覆盖已有定时", "YesNo Icon? Owner" this.gui.Hwnd)
            if (ans != "Yes")
                return
            this.RunShutdown("-a")
            code := this.RunShutdown(flag " -t " secs)
        }

        if (code = 0) {
            target := FormatTime(parsed.targetTs, "yyyy-MM-dd HH:mm:ss")
            sys := this.QuerySystemShutdownInfo()
            recId := (!sys.err && sys.active && sys.action = flag
                      && (sys.createdTs = "" || Abs(DateDiff(A_Now, sys.createdTs, "Seconds")) <= 10))
                   ? sys.recordId : ""
            this.MarkScheduled(secs, parsed.targetTs, true, flag, recId, A_Now)
            ShowTip(Indicator.BadgeEmoji("shutdown") " 已设定" act ": " this.FormatDuration(secs) "后 (" target ")"
                  , 3000, Indicator.BadgeColor("shutdown"))
            this.Close()
        } else {
            ShowTip("shutdown 执行失败 (退出码 " code ")", 2500, "FF4D4F")
        }
    }

    static CancelTask() {
        code := this.RunShutdown("-a")
        if (code = 0) {
            this.ClearScheduled()
            this.RefreshStatusBar(false)
            ShowTip("已取消定时关机 / 重启任务", 2000, "94A3B8")
        } else if (code = 1116) {
            this.ClearScheduled()
            this.RefreshStatusBar(false)
            ShowTip("当前没有进行中的定时关机任务", 1800, "94A3B8")
        } else {
            ShowTip("取消失败 (退出码 " code ")", 2000, "FF4D4F")
        }
    }

    static RunShutdown(args) {
        ; shutdown.exe 内部会调用 GetEnvironmentVariableW("COMPUTERNAME")；
        ; 在部分 UAC 提权 / 自启 / 重载链路下该环境变量可能缺失，导致退出码 203 (ERROR_ENVVAR_NOT_FOUND)。
        if (EnvGet("COMPUTERNAME") = "" && A_ComputerName != "")
            EnvSet("COMPUTERNAME", A_ComputerName)
        exe := FileExist(A_WinDir "\System32\shutdown.exe") ? '"' A_WinDir '\System32\shutdown.exe"' : "shutdown"
        return RunWait(exe " " args, , "Hide")
    }

    static MarkScheduled(secs, targetTs := "", persist := true, flag := "-s", recordId := "", createdTs := "") {
        if IsObject(this.clearTimer) {
            SetTimer this.clearTimer, 0
            this.clearTimer := ""
        }
        actFlag := (flag = "-r") ? "-r" : "-s"
        this.scheduled := {
            active:    true,
            action:    actFlag,
            targetTs:  targetTs,
            createdTs: createdTs,
            recordId:  recordId,
            source:    "ye"
        }
        Indicator.ShutdownAction := actFlag
        if (persist && targetTs != "")
            this.SavePersistedTask(targetTs, actFlag, recordId)
        ; 若原本已是 true 但关机/重启类型切换了，也主动重绘以即时切换红/黄点
        wasOn := Indicator.Status.Get("shutdown", false)
        Indicator.SetStatus("shutdown", true)
        if (wasOn && IsObject(Indicator.layered))
            Indicator.Tick()
        ; SetTimer 上限约 24.8 天 (2147483 秒), 超出时不挂到期清理定时器
        if (secs > 0 && secs <= 2147483) {
            this.clearTimer := () => this.ClearScheduled()
            SetTimer this.clearTimer, -secs * 1000
        }
    }

    static ClearScheduled() {
        if IsObject(this.clearTimer) {
            SetTimer this.clearTimer, 0
            this.clearTimer := ""
        }
        this.scheduled := ""
        this.ClearPersistedTask()
        Indicator.SetStatus("shutdown", false)
    }

    ; ==========================================================================
    ; 统一入口: 自动分流 倒计时 vs 指定时间
    ; 返回 { ok, kind("duration"|"at"), seconds, targetTs, rolled, err }
    ; ==========================================================================
    static ParseInput(input, nowTs := "", bareAsHour := false) {
        if (nowTs = "")
            nowTs := A_Now

        ; 兼容中文全角符号
        s := Trim(input)
        s := StrReplace(s, "：", ":")
        s := StrReplace(s, "／", "/")
        if (s = "")
            return { ok: false, kind: "", seconds: 0, targetTs: "", rolled: false, err: "内容为空" }

        ; 含 / 或 : -> 必为指定时间
        if (InStr(s, "/") || InStr(s, ":"))
            return this.ParseDateTime(s, nowTs)

        ; 含字母 -> 必为倒计时单位
        if RegExMatch(s, "[A-Za-z]")
            return this.ParseDuration(s, nowTs)

        ; 含连字符且形如日期 (2026-12-13 或 12-13) -> 转成 / 按指定时间解析
        if RegExMatch(s, "^\d{0,4}-\d{0,2}(?:-\d{0,2})?(?:\s+[\d:]+)?$")
            return this.ParseDateTime(StrReplace(s, "-", "/"), nowTs)

        ; 纯数字: 由模式单选决定按「小时」还是「秒」
        if (bareAsHour && RegExMatch(s, "^\d{1,2}$"))
            return this.ParseDateTime(s, nowTs)

        return this.ParseDuration(s, nowTs)
    }

    ; --- 1. 倒计时解析 ---
    static ParseDuration(input, nowTs := "") {
        if (nowTs = "")
            nowTs := A_Now
        s := Trim(input)
        if (s = "")
            return { ok: false, kind: "duration", seconds: 0, targetTs: "", rolled: false, err: "内容为空" }

        if RegExMatch(s, "^\d+(?:\.\d+)?$") {
            return this.WrapDuration(Round(Number(s)), nowTs)
        }

        rest := s
        total := 0.0
        matchedAny := false

        while (rest != "") {
            if RegExMatch(rest, "i)^\s*[\+,]?\s*(\d+(?:\.\d+)?)\s*([a-z]+)", &m) {
                val  := Number(m[1])
                unit := StrLower(m[2])
                if !this.Units.Has(unit)
                    return { ok: false, kind: "duration", seconds: 0, targetTs: "", rolled: false, err: "未知单位 '" m[2] "'" }
                total += val * this.Units[unit]
                matchedAny := true
                rest := SubStr(rest, StrLen(m[0]) + 1)
            } else {
                return { ok: false, kind: "duration", seconds: 0, targetTs: "", rolled: false, err: "无法解析 '" Trim(rest) "'" }
            }
        }

        if !matchedAny
            return { ok: false, kind: "duration", seconds: 0, targetTs: "", rolled: false, err: "格式不正确" }

        return this.WrapDuration(Round(total), nowTs)
    }

    static WrapDuration(secs, nowTs) {
        chk := this.ValidateRange(secs)
        if !chk.ok
            return { ok: false, kind: "duration", seconds: 0, targetTs: "", rolled: false, err: chk.err }
        return {
            ok:       true,
            kind:     "duration",
            seconds:  secs,
            targetTs: DateAdd(nowTs, secs, "Seconds"),
            rolled:   false,
            err:      ""
        }
    }

    ; --- 2. 指定日期 / 时间解析 ---
    static ParseDateTime(s, nowTs) {
        norm := RegExReplace(Trim(s), "\s+", " ")
        tokens := StrSplit(norm, " ")
        if (tokens.Length > 2)
            return { ok: false, kind: "at", seconds: 0, targetTs: "", rolled: false, err: "最多包含日期与时间两段" }

        dateStr := ""
        timeStr := ""
        if (tokens.Length = 2) {
            if !InStr(tokens[1], "/")
                return { ok: false, kind: "at", seconds: 0, targetTs: "", rolled: false, err: "日期段需使用 / 分隔" }
            dateStr := tokens[1]
            timeStr := tokens[2]
        } else {
            if InStr(tokens[1], "/")
                dateStr := tokens[1]
            else
                timeStr := tokens[1]
        }

        ; 解析时间 hh:mm:ss (省略部分补 00)
        tRes := this.ParseTimePart(timeStr)
        if !tRes.ok
            return { ok: false, kind: "at", seconds: 0, targetTs: "", rolled: false, err: tRes.err }

        ; 解析日期 yy/mm/dd (省略部分补今年/今月/今日)
        nowY := Integer(SubStr(nowTs, 1, 4))
        nowM := Integer(SubStr(nowTs, 5, 2))
        nowD := Integer(SubStr(nowTs, 7, 2))

        dRes := this.ParseDatePart(dateStr, nowY, nowM, nowD)
        if !dRes.ok
            return { ok: false, kind: "at", seconds: 0, targetTs: "", rolled: false, err: dRes.err }

        y := dRes.y, m := dRes.m, d := dRes.d
        hh := tRes.hh, mm := tRes.mm, ss := tRes.ss

        ; 先校验给定日期本身的合法性 (仅当明确给了年月日或具体月份+日期时)
        if (m < 1 || m > 12 || d < 1 || d > 31)
            return { ok: false, kind: "at", seconds: 0, targetTs: "", rolled: false, err: "日期超出范围: " y "/" m "/" d }
        if (dRes.hasY && d > this.DaysInMonth(y, m))
            return { ok: false, kind: "at", seconds: 0, targetTs: "", rolled: false, err: "无效日期: " y "/" m "/" d }
        if (dRes.hasM && !dRes.hasY && d > this.MaxDaysInMonth(m))
            return { ok: false, kind: "at", seconds: 0, targetTs: "", rolled: false, err: "无效日期: " m "/" d }

        ; 构造候选时间并处理过时顺延
        rolled := false
        targetTs := this.BuildTimestamp(y, m, d, hh, mm, ss)

        if (targetTs = "" || DateDiff(targetTs, nowTs, "Seconds") <= 0) {
            if (!dRes.hasY && !dRes.hasM && !dRes.hasD) {
                ; 未指定日期 -> 顺延到明天
                targetTs := DateAdd(targetTs, 1, "Days")
                rolled := true
            } else if (!dRes.hasY && !dRes.hasM && dRes.hasD) {
                ; 仅指定了「日」(/15 或 //15) -> 按月顺延 (跳过没有该日的月份)
                loop 24 {
                    m++
                    if (m > 12) {
                        m := 1
                        y++
                    }
                    if (d <= this.DaysInMonth(y, m)) {
                        cand := this.BuildTimestamp(y, m, d, hh, mm, ss)
                        if (DateDiff(cand, nowTs, "Seconds") > 0) {
                            targetTs := cand
                            rolled := true
                            break
                        }
                    }
                }
            } else if (!dRes.hasY && dRes.hasM) {
                ; 省略了「年」(12/13 或 /12/13) -> 按年顺延 (兼容 2/29 闰年)
                loop 8 {
                    y++
                    if (d <= this.DaysInMonth(y, m)) {
                        cand := this.BuildTimestamp(y, m, d, hh, mm, ss)
                        if (DateDiff(cand, nowTs, "Seconds") > 0) {
                            targetTs := cand
                            rolled := true
                            break
                        }
                    }
                }
            } else if (dRes.hasY && !dRes.hasM && dRes.hasD) {
                ; 指定了年+日、省略月 -> 在该年内按月顺延
                while (m < 12) {
                    m++
                    if (d <= this.DaysInMonth(y, m)) {
                        cand := this.BuildTimestamp(y, m, d, hh, mm, ss)
                        if (DateDiff(cand, nowTs, "Seconds") > 0) {
                            targetTs := cand
                            rolled := true
                            break
                        }
                    }
                }
            } else if (dRes.hasY && dRes.hasM && !dRes.hasD) {
                ; 指定了年+月、省略日 -> 在该月内顺延 1 天
                if (d < this.DaysInMonth(y, m)) {
                    cand := this.BuildTimestamp(y, m, d + 1, hh, mm, ss)
                    if (DateDiff(cand, nowTs, "Seconds") > 0) {
                        targetTs := cand
                        rolled := true
                    }
                }
            }
        }

        if (targetTs = "")
            return { ok: false, kind: "at", seconds: 0, targetTs: "", rolled: false, err: "无效日期" }

        secs := DateDiff(targetTs, nowTs, "Seconds")
        if (secs <= 0) {
            return {
                ok: false, kind: "at", seconds: 0, targetTs: "", rolled: false,
                err: "指定时间已过 (" FormatTime(targetTs, "yyyy-MM-dd HH:mm:ss") ")"
            }
        }

        chk := this.ValidateRange(secs)
        if !chk.ok
            return { ok: false, kind: "at", seconds: 0, targetTs: "", rolled: false, err: chk.err }

        return {
            ok:       true,
            kind:     "at",
            seconds:  secs,
            targetTs: targetTs,
            rolled:   rolled,
            err:      ""
        }
    }

    static ParseTimePart(tStr) {
        if (tStr = "")
            return { ok: true, hh: 0, mm: 0, ss: 0, err: "" }

        parts := StrSplit(tStr, ":")
        if (parts.Length > 3)
            return { ok: false, hh: 0, mm: 0, ss: 0, err: "时间格式过多冒号: '" tStr "'" }

        vals := [0, 0, 0]
        loop parts.Length {
            p := parts[A_Index]
            if (p = "")
                continue
            if !RegExMatch(p, "^\d{1,2}$")
                return { ok: false, hh: 0, mm: 0, ss: 0, err: "无效时间段: '" p "'" }
            vals[A_Index] := Integer(p)
        }

        if (vals[1] > 23)
            return { ok: false, hh: 0, mm: 0, ss: 0, err: "小时须在 0~23 之间" }
        if (vals[2] > 59)
            return { ok: false, hh: 0, mm: 0, ss: 0, err: "分钟须在 0~59 之间" }
        if (vals[3] > 59)
            return { ok: false, hh: 0, mm: 0, ss: 0, err: "秒数须在 0~59 之间" }

        return { ok: true, hh: vals[1], mm: vals[2], ss: vals[3], err: "" }
    }

    static ParseDatePart(dStr, nowY, nowM, nowD) {
        if (dStr = "")
            return { ok: true, y: nowY, m: nowM, d: nowD, hasY: false, hasM: false, hasD: false, err: "" }

        parts := StrSplit(dStr, "/")
        if (parts.Length < 2 || parts.Length > 3)
            return { ok: false, y: 0, m: 0, d: 0, hasY: false, hasM: false, hasD: false, err: "日期格式应为 yy/mm/dd 或 mm/dd" }

        yStr := "", mStr := "", dayStr := ""
        if (parts.Length = 3) {
            yStr   := parts[1]
            mStr   := parts[2]
            dayStr := parts[3]
        } else {
            ; 两段视为 mm/dd (如 12/15, /15, 12/)
            mStr   := parts[1]
            dayStr := parts[2]
        }

        hasY := (yStr != "")
        hasM := (mStr != "")
        hasD := (dayStr != "")

        y := nowY
        if hasY {
            if !RegExMatch(yStr, "^\d{2}(\d{2})?$")
                return { ok: false, y: 0, m: 0, d: 0, hasY: false, hasM: false, hasD: false, err: "无效年份: '" yStr "'" }
            y := Integer(yStr)
            if (StrLen(yStr) = 2)
                y += (nowY // 100) * 100
        }

        m := nowM
        if hasM {
            if !RegExMatch(mStr, "^\d{1,2}$")
                return { ok: false, y: 0, m: 0, d: 0, hasY: false, hasM: false, hasD: false, err: "无效月份: '" mStr "'" }
            m := Integer(mStr)
        }

        d := nowD
        if hasD {
            if !RegExMatch(dayStr, "^\d{1,2}$")
                return { ok: false, y: 0, m: 0, d: 0, hasY: false, hasM: false, hasD: false, err: "无效日期: '" dayStr "'" }
            d := Integer(dayStr)
        }

        return { ok: true, y: y, m: m, d: d, hasY: hasY, hasM: hasM, hasD: hasD, err: "" }
    }

    static BuildTimestamp(y, m, d, hh, mm, ss) {
        if (m < 1 || m > 12 || d < 1 || d > this.DaysInMonth(y, m))
            return ""
        return Format("{:04d}{:02d}{:02d}{:02d}{:02d}{:02d}", y, m, d, hh, mm, ss)
    }

    static DaysInMonth(y, m) {
        static days := [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        if (m = 2 && (Mod(y, 400) = 0 || (Mod(y, 4) = 0 && Mod(y, 100) != 0)))
            return 29
        return days[m]
    }

    static MaxDaysInMonth(m) {
        static days := [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return days[m]
    }

    static ValidateRange(secs) {
        if (secs < 0)
            return { ok: false, err: "时间不能为负数" }
        if (secs > this.MAX_SECONDS)
            return { ok: false, err: "超出 Windows shutdown -t 上限 (最大 10 年 / 315360000 秒)" }
        return { ok: true, err: "" }
    }

    static FormatDuration(secs) {
        if (secs = 0)
            return "立即"
        rem := secs
        parts := []
        for item in [
            { u: "年", v: 31536000 },
            { u: "月", v: 2592000 },
            { u: "周", v: 604800 },
            { u: "天", v: 86400 },
            { u: "小时", v: 3600 },
            { u: "分", v: 60 },
            { u: "秒", v: 1 }
        ] {
            if (rem >= item.v) {
                cnt := rem // item.v
                rem := Mod(rem, item.v)
                parts.Push(cnt item.u)
            }
        }
        out := ""
        for i, p in parts
            out .= (i > 1 ? " " : "") p
        return out
    }
}
